// Nhập nhanh — lớp ghi sổ: đúng một lần, khôi phục sau khi đóng app, thử lại đúng dòng lỗi, đổi tài khoản, đối soát sau đồng bộ.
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

/// Kho ném lỗi khi ghi giao dịch thứ [failAt] (đếm từ 1) — mô phỏng đĩa đầy.
class _Store extends LocalStore {
  int? failAt;
  int writes = 0;
  @override
  Map<String, dynamic> put(String entity, Map<String, dynamic> data, {bool notify = true, bool localOnly = false}) {
    if (entity == E.transactions && ++writes == failAt) throw const FileSystemException('đầy');
    return super.put(entity, data, notify: notify, localOnly: localOnly);
  }
}

/// Máy chủ giả: upsert theo id như SyncService; [reject] = id bị từ chối.
class _Api extends ApiClient {
  _Api(super.store);
  final db = <String, Map<String, dynamic>>{};
  final reject = <String>{};
  bool offline = false;
  int pushes = 0;
  @override
  bool get isLoggedIn => true;
  @override
  Future<T> post<T>(String path, [Object? body]) async {
    if (offline) throw ApiException('mất mạng', offline: true);
    if (path != '/sync/push') return <String, dynamic>{} as T;
    pushes++;
    final rejected = <Map<String, dynamic>>[], accepted = <String>[];
    for (final c in ((body as Map)['changes'] as List).cast<Map>()) {
      final r = (c['data'] as Map).cast<String, dynamic>(), id = r['id'] as String;
      if (reject.contains(id)) {
        rejected.add({'entity': c['entity'], 'id': id, 'reason': 'forbidden'});
      } else {
        accepted.add(id);
        if (c['entity'] == E.transactions) db[id] = {...r, 'revision': 1};
      }
    }
    return <String, dynamic>{'accepted': accepted, 'rejected': rejected} as T;
  }

  @override
  Future<T> get<T>(String path, {Map<String, dynamic>? query, CancelToken? cancelToken}) async {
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
      final w = Stopwatch()..start();
      await c.save();
      expect(w.elapsed, lessThan(const Duration(seconds: 2)), reason: 'không chờ mạng');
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
      final c2 = make()..recoverMissing();
      expect((c2.lines.single.id, c2.lines.single.note, c2.lines.single.amount), (bad, 'Cà phê', 30000));
      api.reject.clear();
      await c2.save();
      await sync.sync();
      expect(api.db, hasLength(3));
      expect(txns(), hasLength(3));
      sync.dispose();
    });
  });
}
