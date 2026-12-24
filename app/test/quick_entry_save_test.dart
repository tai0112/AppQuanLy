// Nhập nhanh — lớp ghi sổ: đúng một lần, khôi phục sau khi đóng app, thử lại đúng dòng lỗi, đổi tài khoản, đối soát sau đồng bộ.
// QE-01: chỉ tính đã lưu khi Hive xác nhận ghi (lỗi bất đồng bộ của put / flush / nháp / biên nhận, quá 2 giây, lỗi giữa lô).
// QE-02: biên nhận phân biệt khoản đã xoá với khoản bị thiếu, xung đột, bị từ chối.
import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:dio/dio.dart' show CancelToken;
import 'package:flutter_test/flutter_test.dart';
import 'package:hive_ce/hive.dart';
import 'package:lht_money/data/api.dart';
import 'package:lht_money/data/local_store.dart';
import 'package:lht_money/data/logic.dart';
import 'package:lht_money/data/models.dart';
import 'package:lht_money/data/quick_entry/entry_draft.dart';
import 'package:lht_money/data/quick_entry/quick_entry_controller.dart';
import 'package:lht_money/data/quick_entry/quick_entry_repo.dart';
import 'package:lht_money/data/sync.dart';

const sentence = 'Sáng nay ăn phở 45k, cà phê 30k, đổ xăng 100k bằng BIDV';

/// Lỗi / chậm của một lần ghi Hive: chờ [delay] rồi ghi thật, hoặc (fail) KHÔNG ghi gì và trả Future lỗi — đúng như Hive khi ghi
/// tệp lỗi (box tự quay về giá trị cũ, tệp không có bản ghi, nhưng bộ đệm của kho vẫn có).
typedef _Fault = ({Duration delay, bool fail});

/// Một lần ghi bị giữ lại cho tới khi test gọi [release] — "đĩa chậm" mà không phải canh giờ, máy nhanh hay chậm đều như nhau.
class _Gate {
  final _open = Completer<void>(), _done = Completer<void>();
  bool fail = false;
  bool get finished => _done.isCompleted;

  /// Cho ghi tiếp và chờ ghi xong.
  Future<void> release() {
    _open.complete();
    return _done.future;
  }
}

/// Kho ném lỗi khi ghi giao dịch thứ [failAt] (đếm từ 1) — mô phỏng lỗi đồng bộ; [faults] — lỗi / chậm bất đồng bộ theo "box|khoá".
class _Store extends LocalStore {
  int? failAt;
  int writes = 0;
  final faults = <String, _Fault>{};
  final gates = <String, _Gate>{}; // lần ghi bị giữ lại, theo "box|khoá"
  Object? flushError;
  @override
  Map<String, dynamic> put(String entity, Map<String, dynamic> data, {bool notify = true, bool localOnly = false}) {
    if (entity == E.transactions && ++writes == failAt) throw const FileSystemException('đầy');
    return super.put(entity, data, notify: notify, localOnly: localOnly);
  }

  @override
  Future<void> boxPut<T>(Box<T> box, String key, T? value) async {
    final g = gates.remove('${box.name}|$key');
    if (g != null) {
      try {
        await g._open.future;
        if (g.fail) throw const FileSystemException('ghi tệp lỗi');
        return await super.boxPut(box, key, value);
      } finally {
        g._done.complete();
      }
    }
    final f = faults.remove('${box.name}|$key');
    if (f == null) return super.boxPut(box, key, value);
    await Future<void>.delayed(f.delay);
    if (f.fail) throw const FileSystemException('ghi tệp lỗi');
    return super.boxPut(box, key, value);
  }

  @override
  Future<void> persistRecords() => flushError == null ? super.persistRecords() : Future.error(flushError!);
}

/// Máy chủ giả: upsert theo id như SyncService; [reject] = id bị từ chối.
class _Api extends ApiClient {
  _Api(super.store);
  final db = <String, Map<String, dynamic>>{};
  final reject = <String>{};
  bool offline = false;
  int pushes = 0;
  int calls = 0; // mọi lần gọi máy chủ, kể cả khi mất mạng
  String rejectReason = 'forbidden';
  @override
  bool get isLoggedIn => true;
  @override
  Future<T> post<T>(String path, [Object? body]) async {
    calls++;
    if (offline) throw ApiException('mất mạng', offline: true);
    if (path != '/sync/push') return <String, dynamic>{} as T;
    pushes++;
    final rejected = <Map<String, dynamic>>[], accepted = <String>[];
    for (final c in ((body as Map)['changes'] as List).cast<Map>()) {
      final r = (c['data'] as Map).cast<String, dynamic>(), id = r['id'] as String;
      if (reject.contains(id)) {
        rejected.add({'entity': c['entity'], 'id': id, 'reason': rejectReason});
      } else {
        accepted.add(id);
        if (c['entity'] == E.transactions) db[id] = {...r, 'revision': ((db[id]?['revision'] as num?)?.toInt() ?? 0) + 1};
      }
    }
    return <String, dynamic>{'accepted': accepted, 'rejected': rejected} as T;
  }

  @override
  Future<T> get<T>(String path, {Map<String, dynamic>? query, CancelToken? cancelToken}) async {
    calls++;
    if (offline) throw ApiException('mất mạng', offline: true);
    if (path != '/sync/pull') return <String, dynamic>{} as T;
    return <String, dynamic>{
      'changes': <String, dynamic>{E.transactions: db.values.toList()},
      'serverTime': '2026-12-24T00:00:00Z',
      'cursor': 'rv1:1',
    } as T;
  }
}

void main() {
  late Directory dir;
  late _Store store;
  String? user = 'u1';
  final now = DateTime(2026, 12, 24, 20, 15);

  Future<void> open() async {
    Hive.init(dir.path);
    store = _Store();
    await store.initForTest(filesDir: '${dir.path}/f');
  }

  setUp(() async {
    await Hive.close();
    dir = await Directory.systemTemp.createTemp('lht_quick');
    user = 'u1';
    await open();
    store.put(E.appSettings, {'id': 's', 'baseCurrencyCode': 'VND', 'financeMonthStartDay': 1, 'defaultAccountId': 'cash'});
    store.put(E.currencies, {'id': 'vnd', 'code': 'VND', 'symbol': '₫', 'decimals': 0, 'isBase': true});
    store.put(E.currencies, {'id': 'usd', 'code': 'USD', 'symbol': r'$', 'decimals': 2});
    store.put(E.accounts, {'id': 'cash', 'name': 'Tiền mặt', 'type': 1, 'currencyCode': 'VND', 'openingBalance': 1000000, 'sortOrder': 1});
    store.put(E.accounts, {'id': 'bidv', 'name': 'BIDV', 'type': 2, 'currencyCode': 'VND', 'openingBalance': 1000000, 'sortOrder': 2});
    store.put(E.accounts, {'id': 'wusd', 'name': 'Ví USD', 'type': 2, 'currencyCode': 'USD', 'openingBalance': 0, 'sortOrder': 3});
    for (final (id, name, type) in [('an', 'Ăn uống', 1), ('cf', 'Cà phê', 1), ('xang', 'Xăng xe', 1), ('khac', 'Khác', 1), ('luong', 'Lương', 2)]) {
      store.put(E.categories, {'id': id, 'name': name, 'type': type});
    }
    store.writes = 0;
  });
  tearDown(() async {
    await Hive.close(); // đóng trước khi xoá thư mục, không thì ca sau vướng tệp khoá
    await dir.delete(recursive: true);
  });

  QuickEntryController make({DraftPlace? place}) => QuickEntryController(store: store, userId: () => user, now: () => now, place: place);
  List<Txn> txns() => Finance(store).transactions;
  void approve(QuickEntryController c) => c.answerHint(c.openHints.single, accountId: 'bidv');

  test('chưa xác nhận phạm vi BIDV thì hai khoản đầu chưa ghi được; xác nhận xong ghi đủ ba, tổng 175.000', () async {
    final c = make()..setText(sentence);
    expect(txns(), isEmpty, reason: 'chưa bấm Lưu thì chưa ghi gì');
    expect(c.lines.where((l) => c.problems(l).isEmpty), hasLength(1));
    approve(c);
    expect(c.openHints, isEmpty);
    expect(c.lines.every((l) => c.problems(l).isEmpty), isTrue);
    final r = await c.save();
    expect(r.saved, hasLength(3));
    expect(txns().fold<double>(0, (s, t) => s + t.amount), 175000);
    expect(txns().every((t) => t.accountId == 'bidv' && t.type == 1 && t.location == null && t.latitude == null), isTrue);
    expect(Finance(store).balance(Finance(store).account('bidv')!), 825000);
    expect(QuickEntryRepo(store, 'u1').draft(), isNull);
  });

  test('chỉ khoản được nhắc dùng BIDV, còn lại ví mặc định', () async {
    final c = make()..setText(sentence);
    c.answerHint(c.openHints.single, all: false);
    await c.save();
    expect({for (final t in txns()) t.note: t.accountId}, {'Ăn phở': 'cash', 'Cà phê': 'cash', 'Đổ xăng': 'bidv'});
  });

  test('bấm Lưu hai lần liền → ba bản ghi', () async {
    final c = make()..setText(sentence);
    approve(c);
    final both = await Future.wait([c.save(), c.save()]);
    expect(both.last.busy, isTrue);
    await c.save();
    expect(txns(), hasLength(3));
    expect(store.writes, 3);
  });

  test('dòng thứ ba lỗi: báo 2/3, bấm lại chỉ ghi dòng thiếu với cùng ID', () async {
    final c = make()..setText(sentence);
    approve(c);
    final ids = c.lines.map((l) => l.id).toList();
    store.failAt = 3;
    final r = await c.save();
    expect((r.saved.length, r.failed), (2, 1));
    expect(c.lines.map((l) => l.status), [DraftStatus.saved, DraftStatus.saved, DraftStatus.failed]);
    store.failAt = null;
    final again = await c.save();
    expect(again.saved, hasLength(1));
    expect(txns().map((t) => t.id).toSet(), ids.toSet());
  });

  test('đóng app sau dòng thứ hai rồi mở lại: hai dòng xong, một dòng còn, không ghi trùng', () async {
    final c = make()..setText(sentence);
    approve(c);
    store.failAt = 3;
    await c.save();
    // Bản nháp trên đĩa cũ hơn thực tế: app chết ngay sau khi ghi dòng hai mà chưa kịp đánh dấu.
    final repo = QuickEntryRepo(store, 'u1');
    final d = repo.draft()!;
    d.lines[1].status = DraftStatus.draft;
    repo.saveDraft(d);
    await store.persistRecords();
    await store.persistMeta();
    await Hive.close();
    await open();

    final c2 = make();
    expect(c2.draft.text, sentence);
    expect(c2.lines.map((l) => l.status.done), [true, true, false]);
    await c2.save();
    expect(txns(), hasLength(3));
    expect(txns().map((t) => t.id).toSet(), hasLength(3));
  });

  test('app đóng khi đang gõ: mở lại còn nguyên câu và phần đã sửa', () async {
    final c = make()..setText(sentence);
    c.setCategory(c.lines[0], 'khac');
    c.dispose();
    final c2 = make();
    expect(c2.lines, hasLength(3));
    expect(c2.lines[0].categoryId, 'khac');
    expect(c2.openHints.single.lineIds, c2.lines.map((l) => l.id));
    // Phân tích lại câu đang có không làm mất phần sửa, câu hỏi phạm vi vẫn trỏ đúng dòng.
    c2.setText('$sentence.');
    expect(c2.lines[0].categoryId, 'khac');
    expect(c2.openHints.single.lineIds, c2.lines.map((l) => l.id));
  });

  test('dòng thiếu tiền không được lưu, vẫn giữ lại', () async {
    final c = make()..setText('xăng 100k, cà phê');
    final r = await c.save();
    expect(r.saved, hasLength(1));
    expect(c.draft.pending.single.amount, isNull);
    expect(QuickEntryRepo(store, 'u1').pendingCount(), 1);
    expect(txns().where((t) => t.amount == 0), isEmpty);
  });

  test('nháp riêng từng tài khoản; đổi tài khoản khi đang mở thì không ghi, không lộ', () async {
    final c = make()..setText(sentence);
    approve(c);
    user = 'u2';
    final other = make();
    expect(other.draft.isEmpty, isTrue);
    expect((await c.save()).sessionChanged, isTrue);
    c.setText('phở 1k');
    expect(txns(), isEmpty);
    expect(QuickEntryRepo(store, 'u1').draft()!.text, sentence);
    expect(QuickEntryRepo(store, 'u2').draft(), isNull);
  });

  test('đăng xuất (xoá kho) khi đang mở: không ghi vào phiên mới', () async {
    final c = make()..setText(sentence);
    approve(c);
    await store.wipe();
    expect((await c.save()).sessionChanged, isTrue);
    expect(store.all(E.transactions), isEmpty);
    expect(QuickEntryRepo(store, 'u1').draft(), isNull);
  });

  test('huỷ bản nháp: xoá nháp, giao dịch đã ghi còn nguyên', () async {
    final c = make()..setText('xăng 100k, cà phê');
    await c.save();
    c.discard();
    expect(make().draft.isEmpty, isTrue);
    expect(txns(), hasLength(1));
  });

  test('chuyển nội bộ: một bản ghi, tổng chi không tăng', () async {
    final c = make()..setText('Chuyển 500k từ BIDV sang ví tiền mặt');
    await c.save();
    final f = Finance(store), t = txns().single;
    expect((t.type, t.accountId, t.toAccountId, t.categoryId), (3, 'bidv', 'cash', null));
    expect(f.totals(f.transactions).expense, 0);
    expect(f.balance(f.account('bidv')!), 500000);
    expect(f.balance(f.account('cash')!), 1500000);
  });

  test('chuyển khác tiền tệ chưa có tỷ giá → chặn với lý do, như form', () {
    final c = make()..setText('Chuyển 500k từ BIDV sang ví USD');
    expect(c.problems(c.lines.single)[DraftNeed.toAccount], contains('Chưa có tỷ giá'));
  });

  group('Nghi trùng', () {
    setUp(
      () => store.put(E.transactions, {
        'id': 'old',
        'type': 1,
        'amount': 60000,
        'currencyCode': 'VND',
        'accountId': 'cash',
        'categoryId': 'cf',
        'note': 'Highlands',
        'occurredAt': now.subtract(const Duration(minutes: 5)).toIso8601String(),
      }),
    );
    test('chỉ cảnh báo, vẫn lưu được cả hai', () async {
      final c = make()..setText('cà phê 60k');
      expect(c.duplicateOf(c.lines.single)?.id, 'old');
      expect(c.problems(c.lines.single), isEmpty);
      await c.save();
      expect(txns(), hasLength(2));
    });
    test('"Dùng khoản đã có" không ghi thêm', () async {
      final c = make()..setText('cà phê 60k, xăng 100k');
      c.useExisting(c.lines.first, 'old');
      await c.save();
      expect(txns().map((t) => t.amount).toList()..sort(), [60000, 100000]);
    });
    test('khác giờ hoặc khác ví thì không báo; hai ly giống nhau trong một câu không báo', () {
      final c = make()..setText('hôm qua cà phê 60k, cà phê 60k');
      expect(c.lines.map(c.duplicateOf), [null, null]);
      expect(c.lines, hasLength(2));
    });
  });

  test('tách dòng giữ nguyên tổng; áp ví cho cả loạt bỏ qua khoản khác tiền tệ', () {
    final c = make()..setText('siêu thị 300k, sách 20 usd');
    final n = c.splitLine(c.lines[0], 120000)!;
    expect(c.lines.map((l) => l.amount), [180000, 120000, 20]);
    expect(n.id, isNot(c.lines[0].id));
    expect(c.splitLine(n, 120000), isNull);
    expect(c.applyAccount('bidv'), 1);
    expect(c.lines.map((l) => l.accountId), ['bidv', 'bidv', null]);
  });

  test('quy tắc phân loại: chỉ nhớ khi người dùng chọn, riêng từng tài khoản, quên được', () {
    final repo = QuickEntryRepo(store, 'u1');
    expect((make()..setText('bún chả 50k')).lines.single.categoryId, 'an');
    repo.remember('Bún chả', 'khac');
    expect((make()..setText('ăn bún chả 60k')).lines.single.categoryId, 'khac');
    expect(QuickEntryRepo(store, 'u2').rules(), isEmpty);
    repo.forget('bun cha');
    expect(repo.rules(), isEmpty);
  });

  test('địa điểm chỉ gắn khi mở từ nơi quen, bỏ được', () async {
    final c = make(place: (name: 'Quán A', lat: 21.0, lng: 105.8))..setText('phở 45k');
    await c.save();
    expect((txns().single.location, txns().single.latitude), ('Quán A', 21.0));
    final d = make(place: (name: 'Quán A', lat: 21.0, lng: 105.8))
      ..setPlace(null)
      ..setText('cà phê 30k');
    await d.save();
    expect(txns().where((t) => t.location == null), hasLength(1));
  });

  test('nháp trên đĩa không vào danh sách đồng bộ', () {
    make().setText(sentence);
    expect(jsonEncode([for (final r in store.dirtyRecords()) r.data]), isNot(contains('phở')));
  });

  group('Đối soát sau đồng bộ', () {
    test('lưu khi mất mạng, có mạng gửi hai lượt: máy chủ đúng ba ID, trạng thái đọc từ kho', () async {
      final api = _Api(store)..offline = true;
      final sync = SyncEngine(store, api);
      final c = make()..setText(sentence);
      approve(c);
      await c.save();
      expect(api.calls, 0, reason: 'không chờ mạng');
      final ids = make().repo.last()!.lines.map((l) => l.id).toList();
      TxnSyncState st(String id) => txnSyncState(store, id, loggedIn: true);
      await sync.sync();
      expect(ids.map(st), everyElement(TxnSyncState.waiting));
      expect(txnSyncState(store, ids.first, loggedIn: false), TxnSyncState.localOnly);
      api.offline = false;
      await sync.sync();
      await sync.sync();
      expect(api.db.keys.toSet(), ids.toSet());
      expect(ids.map(st), everyElement(TxnSyncState.synced));
      expect(txns(), hasLength(3));
      sync.dispose();
    });

    test('máy chủ từ chối một khoản → báo không còn trong sổ, đưa lại vào nháp cùng ID', () async {
      final api = _Api(store);
      final sync = SyncEngine(store, api);
      final c = make()..setText(sentence);
      approve(c);
      final bad = c.lines[1].id;
      api.reject.add(bad);
      await c.save();
      await sync.sync();
      expect(txnSyncState(store, bad, loggedIn: true), TxnSyncState.missing);
      final c2 = make();
      expect((await c2.recoverMissing()).moved, 1);
      expect((c2.lines.single.id, c2.lines.single.note, c2.lines.single.amount), (bad, 'Cà phê', 30000));
      api.reject.clear();
      await c2.save();
      await sync.sync();
      expect(api.db, hasLength(3));
      expect(txns(), hasLength(3));
      sync.dispose();
    });
  });

  // ------------------------------------------------------------------ QE-01

  group('QE-01 chỉ tính đã lưu khi ghi đĩa được xác nhận', () {
    String draftKey(String owner) => 'meta|quickEntry.draft.$owner';
    String lastKey(String owner) => 'meta|quickEntry.last.$owner';
    String rec(String id) => 'records|${E.transactions}|$id';

    /// Ba khoản chi 10.000 / 20.000 / 30.000 cùng loại "Ăn uống", ví tiền mặt.
    QuickEntryController batch() {
      final c = make()..setText('phở 10k, bún 20k, cơm 30k');
      for (final l in c.lines) {
        c
          ..setCategory(l, 'an')
          ..setAccount(l, 'cash');
      }
      expect(c.lines.map((l) => l.amount), [10000, 20000, 30000]);
      expect(c.lines.every((l) => c.problems(l).isEmpty), isTrue);
      return c;
    }

    /// Chờ tới khi [ok] đúng (IO thật của Hive: ghi, flush), tối đa 15 giây — không dựa vào một khoảng chờ cố định.
    Future<void> until(bool Function() ok) async {
      final w = Stopwatch()..start();
      while (!ok() && w.elapsed < const Duration(seconds: 15)) {
        await Future<void>.delayed(const Duration(milliseconds: 20));
      }
    }

    /// Giữ lần ghi kế tiếp của khoản [id]: đĩa chậm quá hạn chờ cho tới khi [_Gate.release].
    _Gate hold(String id, {bool fail = false}) => store.gates[rec(id)] = _Gate()..fail = fail;

    /// Chạy [body], đếm số lần chờ HẾT hạn [QuickEntryController.confirmWithin] trước khi nó trả về.
    Future<(T, int)> countingTimeouts<T>(Future<T> Function() body) async {
      var fired = 0;
      final result = await runZoned(
        body,
        zoneSpecification: ZoneSpecification(
          createTimer: (self, parent, zone, d, f) => parent.createTimer(zone, d, () {
            if (d == QuickEntryController.confirmWithin) fired++;
            f();
          }),
        ),
      );
      return (result, fired);
    }

    double spent() => txns().where((t) => t.type == 1).fold<double>(0, (s, t) => s + t.amount);
    double cash() => Finance(store).balance(Finance(store).account('cash')!);

    test('ghi nháp lỗi bất đồng bộ: chưa ghi khoản nào, giữ nguyên màn để thử lại', () async {
      final c = batch();
      final ids = c.lines.map((l) => l.id).toList();
      store.faults[draftKey('u1')] = (delay: Duration.zero, fail: true);
      final r = await c.save();
      expect((r.draftFailed, r.saved.length, r.failed, r.waiting), (true, 0, 0, 0));
      expect(txns(), isEmpty, reason: 'không ghi giao dịch khi ID chưa nằm trên đĩa');
      expect(c.lines.map((l) => (l.id, l.status)), [for (final id in ids) (id, DraftStatus.draft)]);
      expect(c.draft.text, 'phở 10k, bún 20k, cơm 30k');
      final again = await c.save();
      expect(again.saved, hasLength(3));
      expect(txns().map((t) => t.id).toSet(), ids.toSet());
    });

    test('put dòng 2 lỗi bất đồng bộ: dòng 1 đã lưu, dòng 2 chưa lưu được, dừng lô, số dư không tính khoản lỗi', () async {
      final c = batch();
      final ids = c.lines.map((l) => l.id).toList();
      store.faults[rec(ids[1])] = (delay: Duration.zero, fail: true);
      final r = await c.save();
      expect([for (final x in r.saved) x['id'] as String], [ids[0]]);
      expect((r.failed, r.waiting), (1, 0));
      expect(c.lines.map((l) => l.status), [DraftStatus.saved, DraftStatus.failed, DraftStatus.draft]);
      expect(txns().map((t) => t.id), [ids[0]], reason: 'bản trong bộ nhớ của dòng lỗi được trả về như trước');
      expect(cash(), 1000000 - 10000);
      expect(QuickEntryRepo(store, 'u1').draft()!.pending, hasLength(2), reason: 'nháp còn nguyên hai dòng chưa xong');
    });

    test('ghi cờ chờ đồng bộ lỗi cũng là chưa lưu (không để bản ghi nằm trên đĩa mà không bao giờ được gửi)', () async {
      final c = make()..setText('phở 10k');
      final id = c.lines.single.id;
      store.faults['dirty|${E.transactions}|$id'] = (delay: Duration.zero, fail: true);
      final r = await c.save();
      expect((r.saved.length, r.failed), (0, 1));
      expect(c.lines.single.status, DraftStatus.failed);
      expect(store.isDirty(E.transactions, id), isFalse);
      expect(txns(), isEmpty);
      expect((await c.save()).saved, hasLength(1));
      expect(store.isDirty(E.transactions, id), isTrue);
    });

    test('flush lỗi: không báo đã lưu, nháp còn; thử lại xác nhận đúng bản ghi cũ, không ghi thêm', () async {
      final c = make()..setText('phở 10k');
      store.flushError = const FileSystemException('flush');
      final r = await c.save();
      expect((r.saved.length, r.failed), (0, 1));
      expect(QuickEntryRepo(store, 'u1').draft(), isNotNull);
      store.flushError = null;
      final before = store.writes;
      await c.save();
      expect(c.lines.single.status, DraftStatus.saved);
      expect(store.writes, before, reason: 'bản ghi đã nằm trên đĩa → chỉ xác nhận, không ghi lại');
      expect(txns(), hasLength(1));
      expect(QuickEntryRepo(store, 'u1').draft(), isNull);
    });

    test('ghi biên nhận lỗi: các khoản đã lưu nhưng KHÔNG dọn nháp; bấm Lưu lần nữa ghi biên nhận rồi mới dọn', () async {
      final c = batch();
      store.faults[lastKey('u1')] = (delay: Duration.zero, fail: true);
      final r = await c.save();
      expect(r.saved, hasLength(3));
      expect(QuickEntryRepo(store, 'u1').last(), isNull);
      expect(QuickEntryRepo(store, 'u1').draft(), isNotNull, reason: 'biên nhận chưa nằm trên đĩa thì chưa dọn nháp');
      final again = await c.save();
      expect(again.saved, isEmpty);
      expect(QuickEntryRepo(store, 'u1').last()!.lines, hasLength(3));
      expect(QuickEntryRepo(store, 'u1').draft(), isNull);
      expect(txns(), hasLength(3));
    });

    test('mở lại khi biên nhận chưa ghi được: đối chiếu theo ID, ghi biên nhận rồi dọn nháp, không ghi lại khoản nào', () async {
      final c = batch();
      store.faults[lastKey('u1')] = (delay: Duration.zero, fail: true);
      await c.save();
      final writes = store.writes;
      final c2 = make();
      expect(c2.lines, isEmpty);
      await until(() => QuickEntryRepo(store, 'u1').draft() == null); // ghi biên nhận + flush là IO thật
      expect(QuickEntryRepo(store, 'u1').last()!.lines, hasLength(3));
      expect(QuickEntryRepo(store, 'u1').draft(), isNull);
      expect(store.writes, writes);
    });

    test('ghi quá 2 giây rồi thành công: "Đang xác nhận lưu", không tính đã lưu; xong thì đã lưu, dọn nháp sau biên nhận', () async {
      final c = make()..setText('phở 10k');
      final id = c.lines.single.id;
      final disk = hold(id);
      final (r, timeouts) = await countingTimeouts(c.save);
      expect(QuickEntryController.confirmWithin, const Duration(seconds: 2));
      expect((disk.finished, timeouts), (false, 1), reason: 'trả về khi đĩa chưa ghi xong, chỉ chờ đúng một lần tối đa 2 giây');
      expect((r.saved.length, r.failed, r.waiting), (0, 0, 1));
      expect(c.lines.single.status, DraftStatus.pending);
      expect(QuickEntryRepo(store, 'u1').draft(), isNotNull);
      expect(c.selected, isEmpty, reason: 'dòng đang xác nhận không được ghi chồng');
      await disk.release();
      await until(() => QuickEntryRepo(store, 'u1').draft() == null);
      await pumpEventQueue();
      expect(c.lines.single.status, DraftStatus.saved);
      expect(QuickEntryRepo(store, 'u1').draft(), isNull);
      expect(QuickEntryRepo(store, 'u1').last()!.lines.single.id, id);
      expect(txns().single.id, id);
    });

    test('ghi quá 2 giây rồi lỗi: "Đang xác nhận lưu" → "Chưa lưu được"; thử lại cùng ID, một bản ghi', () async {
      final c = make()..setText('phở 10k');
      final id = c.lines.single.id;
      final disk = hold(id, fail: true);
      final r = await c.save();
      expect((r.saved.length, r.waiting), (0, 1));
      expect(c.lines.single.status, DraftStatus.pending);
      await disk.release();
      await until(() => c.lines.single.status != DraftStatus.pending);
      await pumpEventQueue();
      expect(c.lines.single.status, DraftStatus.failed);
      expect(txns(), isEmpty, reason: 'lỗi thì số dư không tính khoản đó');
      expect(QuickEntryRepo(store, 'u1').draft()!.lines.single.id, id);
      final again = await c.save();
      expect(again.saved.single['id'], id);
      expect(txns().single.id, id);
      expect(cash(), 1000000 - 10000);
    });

    test('bấm Lưu hai lần khi đĩa chậm: lần hai bận; bấm lại khi đang xác nhận không ghi chồng', () async {
      final c = make()..setText('phở 10k');
      final disk = hold(c.lines.single.id);
      final both = await Future.wait([c.save(), c.save()]);
      expect(both.last.busy, isTrue);
      expect(both.first.waiting, 1);
      final third = await c.save();
      expect((third.saved.length, third.waiting, third.failed), (0, 0, 0));
      expect(store.writes, 1);
      await disk.release();
      await until(() => QuickEntryRepo(store, 'u1').draft() == null);
      expect(c.lines.single.status, DraftStatus.saved);
      expect(txns(), hasLength(1));
      expect(store.writes, 1);
    });

    test('đổi tài khoản khi đang chờ ghi nháp: không ghi giao dịch nào vào phiên mới', () async {
      final c = make()..setText('phở 10k');
      store.faults[draftKey('u1')] = (delay: const Duration(milliseconds: 200), fail: false);
      final pending = c.save();
      user = 'u2';
      expect((await pending).sessionChanged, isTrue);
      expect(txns(), isEmpty);
      expect(QuickEntryRepo(store, 'u2').draft(), isNull);
    });

    test('đổi tài khoản khi đang xác nhận ghi: không đụng nháp / biên nhận của ai sau khi ghi xong', () async {
      final c = make()..setText('phở 10k');
      final disk = hold(c.lines.single.id);
      final r = await c.save();
      expect(r.waiting, 1);
      final draftU1 = store.meta('quickEntry.draft.u1'), lastU1 = store.meta('quickEntry.last.u1');
      user = 'u2';
      await disk.release();
      await store.written(E.transactions, c.lines.single.id);
      await store.persistRecords();
      await pumpEventQueue();
      expect(c.lines.single.status, DraftStatus.pending, reason: 'phiên đã đổi: không cập nhật giao diện');
      expect(store.meta('quickEntry.draft.u1'), draftU1);
      expect(QuickEntryRepo(store, 'u2').draft(), isNull);
      expect(QuickEntryRepo(store, 'u2').last(), isNull);
      expect(store.meta('quickEntry.last.u1'), lastU1);
    });

    test('đăng xuất (xoá kho) khi đang xác nhận ghi: phiên mới không có giao dịch, nháp hay biên nhận cũ', () async {
      final c = make()..setText('phở 10k');
      final disk = hold(c.lines.single.id);
      expect((await c.save()).waiting, 1);
      await store.wipe();
      await disk.release(); // lượt ghi cũ xong SAU khi đã xoá kho
      await store.persistRecords();
      await pumpEventQueue();
      expect(store.all(E.transactions, includeDeleted: true), isEmpty);
      expect(QuickEntryRepo(store, 'u1').draft(), isNull);
      expect(QuickEntryRepo(store, 'u1').last(), isNull);
    });

    test('rời màn khi đang xác nhận rồi mở lại: theo dõi tiếp đúng thao tác cũ, không tạo ID mới, không ghi lại', () async {
      final c = make()..setText('phở 10k');
      final id = c.lines.single.id;
      final disk = hold(id);
      expect((await c.save()).waiting, 1);
      c.dispose();
      final c2 = make();
      expect((c2.lines.single.id, c2.lines.single.status), (id, DraftStatus.pending));
      await disk.release();
      await until(() => QuickEntryRepo(store, 'u1').draft() == null);
      await pumpEventQueue();
      expect(c2.lines.single.status, DraftStatus.saved);
      expect(QuickEntryRepo(store, 'u1').draft(), isNull);
      expect(store.writes, 1);
      expect(txns().single.id, id);
    });

    test('lô 3 khoản 10k/20k/30k, dòng 2 lỗi, đóng app, mở lại thử lại: đúng 3 ID, tổng chi 60.000, đồng bộ không nhân bản', () async {
      final api = _Api(store)..offline = true;
      final c = batch();
      final ids = c.lines.map((l) => l.id).toList();
      store.faults[rec(ids[1])] = (delay: Duration.zero, fail: true);
      final r = await c.save();
      expect((r.saved.length, r.failed), (1, 1));
      // Đóng app: Hive đóng hẳn, mở lại từ tệp.
      c.dispose();
      await Hive.close();
      await open();
      expect(store.getAny(E.transactions, ids[1]), isNull, reason: 'dòng lỗi không nằm trên đĩa');
      final c2 = make();
      expect(c2.lines.map((l) => l.id), ids, reason: 'mở lại dùng đúng ID cũ');
      expect(c2.lines.map((l) => l.status), [DraftStatus.saved, DraftStatus.failed, DraftStatus.draft], reason: 'lô đã dừng ở dòng lỗi');
      final again = await c2.save();
      expect(again.saved.map((s) => s['id']), [ids[1], ids[2]]);
      expect(QuickEntryRepo(store, 'u1').draft(), isNull);
      expect(QuickEntryRepo(store, 'u1').last()!.lines.map((l) => l.id), ids);
      // Đóng mở lần nữa: số liệu đọc từ đĩa.
      await Hive.close();
      await open();
      expect(txns().map((t) => t.id).toSet(), ids.toSet());
      expect(spent(), 60000);
      expect(cash(), 1000000 - 60000);
      // Đồng bộ (cả gửi lại lần hai) không tạo bản sao.
      final api2 = _Api(store);
      final sync = SyncEngine(store, api2);
      await sync.sync();
      await sync.sync();
      expect(api2.db.keys.toSet(), ids.toSet());
      expect(txns(), hasLength(3));
      expect(spent(), 60000);
      sync.dispose();
      expect(api.pushes, 0);
    });

    test('kho thật (Hive): put trả Future, flush vẫn thành công khi put trước đó lỗi — vì vậy không dùng flush làm bằng chứng', () async {
      store.faults[rec('x')] = (delay: Duration.zero, fail: true);
      store.put(E.transactions, {'id': 'x', 'type': 1, 'amount': 1, 'currencyCode': 'VND', 'accountId': 'cash', 'categoryId': 'an'}, notify: false);
      expect(store.exists(E.transactions, 'x'), isTrue, reason: 'bộ đệm có ngay');
      await store.persistRecords(); // flush không lỗi
      expect(await store.written(E.transactions, 'x'), isFalse);
      expect(store.writeFailed(E.transactions, 'x'), isTrue);
      store.put(E.transactions, {'id': 'y', 'type': 1, 'amount': 1, 'currencyCode': 'VND', 'accountId': 'cash', 'categoryId': 'an'}, notify: false);
      expect(store.writePending(E.transactions, 'y'), isTrue);
      expect(await store.written(E.transactions, 'y'), isTrue);
      await Hive.close();
      await open();
      expect((store.exists(E.transactions, 'x'), store.exists(E.transactions, 'y')), (false, true));
    });
  });

  // ------------------------------------------------------------------ QE-02

  group('QE-02 biên nhận: đã xoá khác thiếu / xung đột / bị từ chối', () {
    Future<(QuickEntryController, List<String>)> saved() async {
      final c = make()..setText(sentence);
      approve(c);
      await c.save();
      return (c, make().repo.last()!.lines.map((l) => l.id).toList());
    }

    TxnSyncState st(String id) => txnSyncState(store, id, loggedIn: true, deleted: QuickEntryRepo(store, 'u1').last()?.deletedIds ?? const {});
    Future<List<String>> recovered() async {
      final c = make();
      await c.recoverMissing();
      return c.lines.map((l) => l.id).toList();
    }

    test('xoá khi offline: "Đã xóa" (trước nhánh chờ đồng bộ), không đề nghị khôi phục', () async {
      final api = _Api(store)..offline = true;
      final sync = SyncEngine(store, api);
      final (_, ids) = await saved();
      store.remove(E.transactions, ids[0]);
      await sync.sync();
      expect(store.isDirty(E.transactions, ids[0]), isTrue);
      expect(st(ids[0]), TxnSyncState.deleted);
      expect(st(ids[0]).label, 'Đã xóa');
      expect(st(ids[1]), TxnSyncState.waiting);
      expect(await recovered(), isEmpty);
      sync.dispose();
    });

    test('đồng bộ sau khi xoá: máy chủ trả bản có revision + deletedAt → vẫn "Đã xóa", không phải "Đã đồng bộ"', () async {
      final api = _Api(store);
      final sync = SyncEngine(store, api);
      final (_, ids) = await saved();
      await sync.sync();
      store.remove(E.transactions, ids[0]);
      await sync.sync();
      await sync.sync();
      expect(api.db[ids[0]]!['deletedAt'], isNotNull);
      expect(store.getAny(E.transactions, ids[0])!['revision'], isNotNull);
      expect(st(ids[0]), TxnSyncState.deleted);
      expect(st(ids[1]), TxnSyncState.synced);
      expect(await recovered(), isEmpty);
      sync.dispose();
    });

    test('mở lại app sau khi xoá: vẫn "Đã xóa"', () async {
      final (c, ids) = await saved();
      store.remove(E.transactions, ids[2]);
      c.dispose();
      await store.persistRecords();
      await Hive.close();
      await open();
      expect(st(ids[2]), TxnSyncState.deleted);
      expect(await recovered(), isEmpty);
    });

    test('xoá từ thiết bị khác: kéo về bản có deletedAt → "Đã xóa", không khôi phục', () async {
      final api = _Api(store);
      final sync = SyncEngine(store, api);
      final (_, ids) = await saved();
      await sync.sync();
      api.db[ids[1]] = {...api.db[ids[1]]!, 'deletedAt': '2026-12-24T13:00:00Z', 'revision': 2};
      await sync.sync(forceFull: true);
      expect(st(ids[1]), TxnSyncState.deleted);
      expect(await recovered(), isEmpty);
      sync.dispose();
    });

    test('kho bỏ bản ghi đã xoá (máy chủ từ chối lệnh xoá khoản chưa từng lên máy chủ): dấu xoá trong biên nhận, không khôi phục', () async {
      store.onDeletedDropped = QuickEntryRepo.deletionHook(store, () => user);
      final api = _Api(store)..offline = true;
      final sync = SyncEngine(store, api);
      final (_, ids) = await saved();
      store.remove(E.transactions, ids[0]);
      api
        ..offline = false
        ..reject.add(ids[0]);
      await sync.sync();
      expect(store.getAny(E.transactions, ids[0]), isNull, reason: 'kho đã bỏ bản ghi, mất dấu deletedAt');
      expect(QuickEntryRepo(store, 'u1').last()!.deletedIds, {ids[0]});
      expect(st(ids[0]), TxnSyncState.deleted);
      expect(await recovered(), isEmpty);
      // Tài khoản khác không bị ghi dấu.
      expect(QuickEntryRepo(store, 'u2').last(), isNull);
      sync.dispose();
    });

    test('dấu xoá ghi khi mở màn (kho chưa có móc): bị bỏ bản ghi sau đó vẫn là "Đã xóa"; mở lại vẫn giữ', () async {
      final (_, ids) = await saved();
      store.remove(E.transactions, ids[1]);
      make(); // mở màn: thấy deletedAt → ghi dấu xoá
      store.discardLocal(E.transactions, ids[1]);
      expect(st(ids[1]), TxnSyncState.deleted);
      await store.persistMeta();
      await Hive.close();
      await open();
      expect(st(ids[1]), TxnSyncState.deleted);
      expect(await recovered(), isEmpty);
    });

    test('khoản thiếu thật (bị bỏ, không xoá) vẫn "Không còn trong sổ" và đưa lại được cùng ID', () async {
      final (_, ids) = await saved();
      store.discardLocal(E.transactions, ids[2]);
      expect(st(ids[2]), TxnSyncState.missing);
      expect(await recovered(), [ids[2]]);
    });

    test('xung đột (máy chủ có bản mới hơn) vẫn đi luồng xung đột, không khôi phục, kể cả khi bản nháp là lệnh xoá', () async {
      final api = _Api(store)..rejectReason = 'revision_conflict';
      final sync = SyncEngine(store, api);
      final (_, ids) = await saved();
      store.remove(E.transactions, ids[0]);
      api.reject.addAll([ids[0], ids[1]]);
      await sync.sync();
      expect(st(ids[0]), TxnSyncState.conflict);
      expect(st(ids[1]), TxnSyncState.conflict);
      expect(await recovered(), isEmpty);
      sync.dispose();
    });

    test('khoản bị máy chủ từ chối (không xoá) vẫn "Không còn trong sổ" khi đã có dấu xoá của khoản khác', () async {
      store.onDeletedDropped = QuickEntryRepo.deletionHook(store, () => user);
      final api = _Api(store)..offline = true;
      final sync = SyncEngine(store, api);
      final (_, ids) = await saved();
      store.remove(E.transactions, ids[0]);
      api
        ..offline = false
        ..reject.addAll([ids[0], ids[2]]);
      await sync.sync();
      expect((st(ids[0]), st(ids[2])), (TxnSyncState.deleted, TxnSyncState.missing));
      expect(await recovered(), [ids[2]]);
      sync.dispose();
    });
  });
}
