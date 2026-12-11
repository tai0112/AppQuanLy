// V5 — bất biến số dư hũ phía app (ER02/ER03): lệnh dùng chung JarLedger, chi mục tiêu nguyên tử, đối soát hũ âm, từ chối từ máy chủ.
// Mã kịch bản theo bảng nghiệm thu J01–J25 của kế hoạch V5.
import 'dart:convert';
import 'dart:io';

import 'package:dio/dio.dart' show CancelToken;
import 'package:flutter_test/flutter_test.dart';
import 'package:hive_ce/hive.dart';
import 'package:lht_money/data/api.dart';
import 'package:lht_money/data/jar_ledger.dart';
import 'package:lht_money/data/local_store.dart';
import 'package:lht_money/data/logic.dart';
import 'package:lht_money/data/models.dart';
import 'package:lht_money/data/savings_goals.dart';
import 'package:lht_money/data/sync.dart';

/// API giả: ghi lại các lần đẩy, trả kết quả theo [onPush].
class _FakeApi extends ApiClient {
  _FakeApi(super.store, this.onPush);
  final Map<String, dynamic> Function(List<Map<String, dynamic>> changes) onPush;
  final pushes = <List<Map<String, dynamic>>>[];

  /// Bản ghi máy chủ đã nhận (trả lại khi pull).
  final server = <String, Map<String, Map<String, dynamic>>>{};

  @override
  bool get isLoggedIn => true;

  @override
  Future<T> post<T>(String path, [Object? body]) async {
    if (path == '/sync/push') {
      final changes = ((body as Map)['changes'] as List).cast<Map<String, dynamic>>();
      pushes.add(changes);
      final res = onPush(changes);
      final ok = (res['accepted'] as List).toSet();
      for (final c in changes) {
        final d = Map<String, dynamic>.from(c['data'] as Map);
        if (ok.contains(d['id'])) (server[c['entity'] as String] ??= {})[d['id'] as String] = d;
      }
      return res as T;
    }
    return <String, dynamic>{} as T;
  }

  @override
  Future<T> get<T>(String path, {Map<String, dynamic>? query, CancelToken? cancelToken}) async => <String, dynamic>{
    'changes': <String, dynamic>{for (final e in server.entries) e.key: e.value.values.toList()},
    'serverTime': DateTime.now().toUtc().toIso8601String(),
  } as T;
}

void main() {
  late LocalStore store;
  late String acc, usdAcc, oldAcc, jarId;

  setUp(() async {
    final dir = await Directory.systemTemp.createTemp('lht_v5jar');
    Hive.init(dir.path);
    for (final b in ['records', 'meta', 'file_meta', 'local_files', 'outbox']) {
      if (Hive.isBoxOpen(b)) await Hive.box<String>(b).clear();
    }
    if (Hive.isBoxOpen('dirty')) await Hive.box<int>('dirty').clear();
    store = LocalStore();
    await store.initForTest(filesDir: '${dir.path}/f');
    JarLedger.resetLocks();
    GoalActions.debugFailAt = null;
    store.put(E.appSettings, {'baseCurrencyCode': 'VND', 'financeMonthStartDay': 1});
    store.put(E.currencies, {'code': 'VND', 'name': 'VND', 'symbol': '₫', 'decimals': 0, 'isBase': true});
    store.put(E.currencies, {'code': 'USD', 'name': 'USD', 'symbol': r'$', 'decimals': 2});
    acc = store.put(E.accounts, {'name': 'Ví', 'type': 1, 'currencyCode': 'VND', 'openingBalance': 50000000})['id'] as String;
    usdAcc = store.put(E.accounts, {'name': 'USD', 'type': 1, 'currencyCode': 'USD', 'openingBalance': 100})['id'] as String;
    oldAcc = store.put(E.accounts, {'name': 'Cũ', 'type': 1, 'currencyCode': 'VND', 'openingBalance': 0, 'isArchived': true})['id'] as String;
    jarId = store.put(E.savingsJars, {'name': 'Quỹ', 'targetAmount': 0, 'currencyCode': 'VND', 'hasSpendingGoal': true})['id'] as String;
  });

  Finance f() => Finance(store);
  Jar jar() => Jar(store.get(E.savingsJars, jarId)!);
  double accBal([String? id]) => f().balance(f().accounts.firstWhere((a) => a.id == (id ?? acc)));
  BigInt bal() => JarLedger.balanceUnits(store, jarId);
  BigInt vnd(int v) => BigInt.from(v) * JarLedger.one;
  String newMoveId() => GoalActions.idFor(GoalActions.newOperationId(), 'move');
  JarError move(num amount, {bool deposit = false, String? account, String? id}) =>
      JarLedger.move(store, id: id ?? newMoveId(), jarId: jarId, deposit: deposit, amount: amount, accountId: account ?? acc);
  int ledgerCount() => store.all(E.jarTransactions).where((r) => r['jarId'] == jarId).length;

  group('J03/J04 số tiền & độ chính xác', () {
    test('units chính xác theo chuỗi thập phân (không sai số double)', () {
      expect(JarLedger.units(5000000), vnd(5000000));
      expect(JarLedger.units(5000000.0), vnd(5000000));
      expect(JarLedger.units(0.1), BigInt.from(1000));
      expect(JarLedger.units(10.01), BigInt.from(100100));
      expect(JarLedger.units(-3e6), -vnd(3000000));
      expect(JarLedger.units(1e-7), BigInt.zero);
      expect(JarLedger.units(double.nan), isNull);
      expect(JarLedger.units(double.infinity), isNull);
      expect(JarLedger.units(0.1)! + JarLedger.units(0.2)!, JarLedger.units(0.3), reason: '0.1 + 0.2 = 0.3 tuyệt đối');
    });

    test('J03: 0 / âm / rỗng / NaN / vô cực → không ghi', () {
      for (final v in [0, -5, null, double.nan, double.infinity, double.negativeInfinity]) {
        expect(JarLedger.checkAmount(v, decimals: 0), isNotNull, reason: '$v');
        expect(
          JarLedger.move(store, id: newMoveId(), jarId: jarId, deposit: true, amount: v, accountId: acc),
          isNotNull,
          reason: '$v',
        );
      }
      expect(ledgerCount(), 0);
    });

    test('J04: VND không có số lẻ, USD 2 số lẻ, vượt giới hạn bị chặn', () {
      expect(JarLedger.checkAmount(1000.5, decimals: 0, currency: 'VND'), 'VND không có phần lẻ');
      expect(JarLedger.checkAmount(0.01, decimals: 2), isNull);
      expect(JarLedger.checkAmount(0.001, decimals: 2), isNotNull);
      expect(JarLedger.checkAmount(999999999999999, decimals: 0), isNull);
      expect(JarLedger.checkAmount(1e16, decimals: 0), 'Số tiền vượt giới hạn cho phép');
      expect(move(1000.5, deposit: true), 'VND không có phần lẻ');
      expect(ledgerCount(), 0);
    });
  });

  group('nạp / rút', () {
    test('J01: rút 5.000.001 khi còn 5.000.000 → chặn, sổ không đổi', () {
      expect(move(5000000, deposit: true), isNull);
      expect(move(5000001), contains('Vượt số dư'));
      expect(bal(), vnd(5000000));
      expect(ledgerCount(), 1);
    });

    test('J02/J24: rút đúng 5.000.000 → về 0, tài khoản tăng đúng một lần, không thành thu chi', () {
      final before = accBal();
      expect(move(5000000, deposit: true), isNull);
      expect(accBal(), before - 5000000);
      expect(move(5000000), isNull);
      expect(bal(), BigInt.zero);
      expect(accBal(), before);
      final t = f().totals(f().transactions);
      expect(t.income, 0);
      expect(t.expense, 0);
    });

    test('J05: số dư đổi sau khi mở form (thiết bị khác rút) → kiểm tra lại lúc lưu theo sổ mới', () {
      expect(move(5000000, deposit: true), isNull);
      final staleFinance = f();
      expect(staleFinance.jarSaved(jarId), 5000000); // ảnh chụp lúc mở form
      store.applyRemote(E.jarTransactions, {
        'id': 'remote-1',
        'jarId': jarId,
        'accountId': acc,
        'amount': -4000000,
        'occurredAt': DateTime.now().toIso8601String(),
      });
      expect(staleFinance.jarSaved(jarId), 5000000, reason: 'Finance cũ vẫn giữ số cũ — đây là lỗi gốc của sheet cũ');
      expect(move(2000000), contains('hũ chỉ còn'));
      expect(GoalActions.checkWithdraw(staleFinance, jar(), 2000000), isNotNull, reason: 'checkWithdraw đọc lại sổ, không dùng ảnh chụp');
      expect(bal(), vnd(1000000));
    });

    test('J06/J09: bấm lưu 2 lần / gửi lại cùng Id → đúng một bản ghi', () {
      expect(move(5000000, deposit: true), isNull);
      final id = newMoveId();
      expect(move(3000000, id: id), isNull);
      expect(move(3000000, id: id), isNull);
      expect(move(3000000, id: id), isNull);
      expect(ledgerCount(), 2);
      expect(bal(), vnd(2000000));
    });

    test('khoá: đang có thao tác async trên hũ → lệnh khác bị từ chối, không chen', () async {
      expect(move(5000000, deposit: true), isNull);
      final err = await JarLedger.guard(jarId, () async {
        expect(move(1000), 'Đang xử lý thao tác trước đó');
        return null;
      });
      expect(err, isNull);
      expect(move(1000), isNull);
    });

    test('J13/J14: xoá / sửa giảm lần nạp làm hũ âm → chặn; sửa vừa đủ → được', () {
      final dep = newMoveId();
      expect(move(5000000, deposit: true, id: dep), isNull);
      expect(move(3000000), isNull);
      expect(JarLedger.delete(store, dep), contains('Không xoá được'));
      expect(JarLedger.edit(store, dep, amount: 2999999, accountId: acc), contains('Không sửa được'));
      expect(bal(), vnd(2000000));
      expect(JarLedger.edit(store, dep, amount: 3000000, accountId: acc), isNull);
      expect(bal(), BigInt.zero);
      expect(JarLedger.edit(store, dep, amount: 4000000, accountId: acc), isNull, reason: 'tăng lần nạp luôn được');
    });

    test('J19: tài khoản khác tiền tệ / đã lưu trữ → chặn; hũ lưu trữ không nạp thêm', () {
      expect(move(100, deposit: true, account: usdAcc), contains('cùng tiền tệ'));
      expect(move(100, deposit: true, account: oldAcc), contains('đã lưu trữ'));
      store.put(E.savingsJars, {...jar().m, 'isClosed': true});
      expect(move(100, deposit: true), contains('lưu trữ'));
      expect(ledgerCount(), 0);
    });

    test('J20: đăng xuất trong lúc mở form (phiên kho đổi) → không ghi', () async {
      final epoch = store.epoch;
      await store.wipe();
      store.put(E.currencies, {'code': 'VND', 'name': 'VND', 'symbol': '₫', 'decimals': 0, 'isBase': true});
      final err = JarLedger.move(store, id: newMoveId(), jarId: jarId, deposit: true, amount: 1000, accountId: acc, epoch: epoch);
      expect(err, contains('Phiên đăng nhập'));
      expect(store.all(E.jarTransactions), isEmpty);
    });

    test('J21: 25/50/75% làm tròn xuống theo tiền tệ, Rút tất cả = đúng số dư', () {
      final b = vnd(1000001);
      expect(JarLedger.portion(b, 0, 25), vnd(250000));
      expect(JarLedger.portion(b, 0, 50), vnd(500000));
      expect(JarLedger.portion(b, 0, 75), vnd(750000));
      expect(JarLedger.portion(b, 0, 100), b);
      expect(JarLedger.textOf(b, 0), '1.000.001');
      final usd = JarLedger.units(10.01)!;
      expect(JarLedger.portion(usd, 2, 25), JarLedger.units(2.5));
      expect(JarLedger.textOf(JarLedger.portion(usd, 2, 75), 2), '7,5');
      expect(JarLedger.portion(-vnd(5), 0, 50), BigInt.zero);
    });
  });

  group('chi mục tiêu', () {
    test('J10/J11: chi vượt / chi kèm rút phần dư vượt số dư → chặn, không ghi gì', () {
      expect(move(5000000, deposit: true), isNull);
      final op = GoalActions.newOperationId();
      expect(GoalActions.spend(store, f(), jar(), operationId: op, amount: 5000001, accountId: acc), isNotNull);
      expect(GoalActions.spend(store, f(), jar(), operationId: op, amount: 4000000, withdrawRemainder: 1000001, accountId: acc), isNotNull);
      expect(store.all(E.transactions), isEmpty);
      expect(bal(), vnd(5000000));
      expect(GoalActions.spend(store, f(), jar(), operationId: op, amount: 4000000, withdrawRemainder: 1000000, accountId: acc), isNull);
      expect(bal(), BigInt.zero);
      expect(f().totals(f().transactions).expense, 4000000, reason: 'J24: chi đúng một lần');
    });

    test('J12: lỗi ghi giữa nhóm → rollback cả nhóm (không nửa vời)', () {
      expect(move(5000000, deposit: true), isNull);
      store.markSynced(E.savingsJars, jarId);
      final jarBefore = Map<String, dynamic>.from(store.get(E.savingsJars, jarId)!);
      GoalActions.debugFailAt = 2; // ghi xong lần rút hũ + giao dịch chi rồi lỗi ở bản ghi hũ
      final op = GoalActions.newOperationId();
      final err = GoalActions.spend(store, f(), jar(), operationId: op, amount: 2000000, accountId: acc);
      GoalActions.debugFailAt = null;
      expect(err, contains('đã huỷ toàn bộ'));
      expect(store.get(E.jarTransactions, GoalActions.idFor(op, 'jar')), isNull);
      expect(store.get(E.transactions, GoalActions.idFor(op, 'txn')), isNull);
      expect(store.isDirty(E.jarTransactions, GoalActions.idFor(op, 'jar')), isFalse);
      expect(store.get(E.savingsJars, jarId)!['completedAt'], isNull);
      expect(store.get(E.savingsJars, jarId)!['name'], jarBefore['name']);
      expect(store.isDirty(E.savingsJars, jarId), isFalse, reason: 'trạng thái đồng bộ cũng trả về như trước');
      expect(store.meta('jarOpJournal'), isNull);
      expect(bal(), vnd(5000000));
    });

    test('J06/J15: bấm chi 2 lần cùng nghiệp vụ → một khoản chi; hoàn tác 2 lần → đúng như trước', () {
      expect(move(5000000, deposit: true), isNull);
      final op = GoalActions.newOperationId();
      expect(GoalActions.spend(store, f(), jar(), operationId: op, amount: 3000000, accountId: acc), isNull);
      expect(GoalActions.spend(store, f(), jar(), operationId: op, amount: 3000000, accountId: acc), isNull);
      expect(store.all(E.transactions).length, 1);
      expect(bal(), vnd(2000000));
      GoalActions.undo(store, jar());
      GoalActions.undo(store, jar());
      expect(bal(), vnd(5000000));
      expect(store.all(E.transactions), isEmpty);
      expect(f().totals(f().transactions).expense, 0);
    });
  });

  group('hũ âm lịch sử & từ chối đồng bộ', () {
    test('J16/J17: hũ âm → khoá rút / chi, nạp bù ghi đúng, không tự reset; đối soát chỉ ra dòng làm âm', () {
      expect(move(1000000, deposit: true), isNull);
      // Dữ liệu cũ từ máy chủ: rút quá (trước khi có kiểm tra)
      store.applyRemote(E.jarTransactions, {
        'id': 'legacy-overdraw',
        'jarId': jarId,
        'accountId': acc,
        'amount': -3000000,
        'occurredAt': DateTime.now().add(const Duration(minutes: 1)).toIso8601String(),
      });
      expect(JarLedger.isNegative(store, jarId), isTrue);
      expect(move(1), contains('đang âm'));
      expect(GoalActions.checkSpend(f(), jar(), amount: 1, accountId: acc), contains('đang âm'));
      expect(move(500000, deposit: true), isNull);
      expect(bal(), -vnd(1500000), reason: 'không tự ép về 0, không tạo tiền');
      final audit = JarLedger.audit(store, jarId);
      expect(audit.where((e) => e.firstNegative).single.rec.id, 'legacy-overdraw');
      expect(audit.where((e) => e.pending).length, 2, reason: 'hai lần nạp chưa đồng bộ');
      expect(store.all(E.jarTransactions).length, 3, reason: 'đối soát không xoá dữ liệu');
    });

    test('J23/J08: máy chủ từ chối jar_insufficient → huỷ bản local, giữ thông tin, không tự gửi lại', () {
      expect(move(5000000, deposit: true), isNull);
      final id = newMoveId();
      expect(move(3000000, id: id), isNull);
      store.markRejected(E.jarTransactions, id, 'jar_insufficient');
      expect(store.get(E.jarTransactions, id), isNull);
      expect(store.isDirty(E.jarTransactions, id), isFalse, reason: 'không tự retry');
      expect(store.meta('needFullPull'), '1', reason: 'kéo lại số dư authoritative');
      final rej = JarLedger.rejections(store, jarId);
      expect(rej.single['amount'], -3000000);
      expect(rej.single['reason'], 'jar_insufficient');
      JarLedger.dismissRejections(store, jarId);
      expect(JarLedger.rejections(store, jarId), isEmpty);
    });

    test('đồng bộ: hũ tạo offline + chi ngay, nhóm bị từ chối → hũ & lần nạp vẫn còn, chỉ phần chi bị huỷ', () async {
      expect(move(5000000, deposit: true), isNull);
      final op = GoalActions.newOperationId();
      expect(GoalActions.spend(store, f(), jar(), operationId: op, amount: 2000000, accountId: acc), isNull);
      final api = _FakeApi(store, (changes) {
        final grouped = changes.any((c) => (c['data'] as Map)['operationId'] != null);
        final ids = [for (final c in changes) (c['data'] as Map)['id']];
        return grouped
            ? {
                'accepted': <String>[],
                'rejected': [
                  for (final c in changes) {'entity': c['entity'], 'id': (c['data'] as Map)['id'], 'reason': 'jar_insufficient'},
                ],
              }
            : {'accepted': ids, 'rejected': <Object>[]};
      });
      final sync = SyncEngine(store, api);
      await sync.sync();
      // Lô thường gửi trước bản hũ KHÔNG kèm trường nghiệp vụ (hũ có trên server trước lần nạp)
      final first = api.pushes.first;
      final preJar = first.firstWhere((c) => c['entity'] == E.savingsJars)['data'] as Map;
      expect(preJar.containsKey('operationId'), isFalse);
      expect(preJar.containsKey('completedAt'), isFalse);
      expect(first.indexWhere((c) => c['entity'] == E.savingsJars) < first.indexWhere((c) => c['entity'] == E.jarTransactions), isTrue);
      // Nhóm chi bị từ chối → huỷ phần chi, giữ thông tin; lần nạp đã lên server
      expect(store.get(E.transactions, GoalActions.idFor(op, 'txn')), isNull);
      expect(store.get(E.jarTransactions, GoalActions.idFor(op, 'jar')), isNull);
      expect(JarLedger.rejections(store, jarId), isNotEmpty);
      expect(store.all(E.jarTransactions).where((r) => (r['amount'] as num) > 0).length, 1);
      expect(jsonEncode(api.pushes.last).contains(op), isTrue, reason: 'nhóm gửi riêng, cùng operationId');
      // Sau khi kéo lại toàn bộ: hũ vẫn còn (bản máy chủ, chưa hoàn thành), số dư = lần nạp
      expect(store.get(E.savingsJars, jarId), isNotNull);
      expect(store.get(E.savingsJars, jarId)!['completedAt'], isNull);
      expect(bal(), vnd(5000000));
      expect(
        store.dirtyRecords().where((r) => r.entity == E.jarTransactions || r.entity == E.transactions || r.entity == E.savingsJars),
        isEmpty,
        reason: 'không còn thao tác tiền nào tự gửi lại',
      );
    });
  });
}
