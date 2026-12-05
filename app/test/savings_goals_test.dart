// Hũ tiết kiệm & mục tiêu: kế hoạch / dự báo (PLAN-01..05), trạng thái (JAR-01..06), chi từ hũ đúng một lần (BUY-01..05, 08, 10, 11),
// tài sản ròng & thu chi (STAT-04, 05), journal khôi phục, khoá giao dịch liên kết, danh mục gợi ý không trùng (CAT-05),
// server từ chối thao tác tiền → bỏ bản local + kéo lại (SYNC-03), nhắc ổn định (REM-01).
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:hive_ce/hive.dart';
import 'package:lht_money/data/local_store.dart';
import 'package:lht_money/data/logic.dart';
import 'package:lht_money/data/models.dart';
import 'package:lht_money/data/savings_goals.dart';

void main() {
  late LocalStore store;
  late String acc, usdAcc, jarId;
  setUp(() async {
    final dir = await Directory.systemTemp.createTemp('lht_goals');
    Hive.init(dir.path);
    for (final b in ['records', 'meta', 'file_meta', 'local_files', 'outbox']) {
      if (Hive.isBoxOpen(b)) await Hive.box<String>(b).clear();
    }
    if (Hive.isBoxOpen('dirty')) await Hive.box<int>('dirty').clear();
    store = LocalStore();
    await store.initForTest(filesDir: '${dir.path}/f');
    store.put(E.appSettings, {'baseCurrencyCode': 'VND', 'financeMonthStartDay': 1});
    store.put(E.currencies, {'code': 'VND', 'name': 'VND', 'symbol': '₫', 'decimals': 0, 'isBase': true});
    store.put(E.currencies, {'code': 'USD', 'name': 'USD', 'symbol': r'$', 'decimals': 2});
    acc = store.put(E.accounts, {'name': 'Ví', 'type': 1, 'currencyCode': 'VND', 'openingBalance': 50000000})['id'] as String;
    usdAcc = store.put(E.accounts, {'name': 'USD', 'type': 1, 'currencyCode': 'USD', 'openingBalance': 100})['id'] as String;
    jarId = store.put(E.savingsJars, {'name': 'Laptop', 'targetAmount': 30000000, 'currencyCode': 'VND', 'hasSpendingGoal': true})['id'] as String;
  });

  Finance f() => Finance(store);
  Jar jar() => Jar(store.get(E.savingsJars, jarId)!);
  double accBal() => f().balance(f().accounts.firstWhere((a) => a.id == acc));
  double spent() => f().totals(f().transactions.where((t) => t.accountId == acc).toList()).expense;
  double income() => f().totals(f().transactions.where((t) => t.accountId == acc).toList()).income;
  void deposit(double v) => store.put(E.jarTransactions, {'jarId': jarId, 'accountId': acc, 'amount': v, 'occurredAt': DateTime.now().toIso8601String()});

  group('kế hoạch & dự báo', () {
    Jar j(double t, {double? m, DateTime? deadline}) => Jar({'id': 'x', 'targetAmount': t, 'plannedMonthlyAmount': m, 'deadline': deadline?.toIso8601String()});

    test('PLAN-01: T=30tr, S=12tr, M=3tr → thiếu 18tr, 40%, 6 kỳ', () {
      final p = SavingsGoals.plan(j(30e6, m: 3e6), 12e6);
      expect(p.remaining, 18e6);
      expect(p.percent, closeTo(40, 1e-9));
      expect(p.periodsByPlan, 6);
      expect(p.status, JarStatus.saving);
    });

    test('PLAN-02: không M / không T / S ≥ T → không NaN, không chia 0', () {
      final a = SavingsGoals.plan(j(30e6), 12e6);
      expect(a.periodsByPlan, isNull);
      final b = SavingsGoals.plan(j(0, m: 1e6), 5e6);
      expect(b.progress, isNull, reason: 'không mục tiêu → không hiện %');
      expect(b.remaining, 0);
      expect(b.periodsByPlan, isNull);
      final c = SavingsGoals.plan(j(10e6, m: 3e6), 12e6);
      expect(c.remaining, 0);
      expect(c.progress, 1.0);
      expect(c.surplus, 2e6);
      expect(c.status, JarStatus.reached);
      expect(c.periodsByPlan, isNull);
      final d = SavingsGoals.plan(j(30e6, m: 0), 0);
      expect(d.periodsByPlan, isNull);
      expect(d.status, JarStatus.wish);
    });

    test('PLAN-03: hạn đã qua → cần bổ sung ngay R (0 kỳ); hạn hôm nay → 1 kỳ; quá hạn nhưng đủ tiền → không cảnh báo', () {
      final today = DateTime(2026, 12, 5);
      final past = SavingsGoals.plan(j(30e6, deadline: DateTime(2026, 11, 1)), 12e6, today: today);
      expect(past.periodsToDeadline, 0);
      expect(past.perPeriodForDeadline, 18e6);
      expect(past.overdue, isTrue);
      final now = SavingsGoals.plan(j(30e6, deadline: today), 12e6, today: today);
      expect(now.periodsToDeadline, 1);
      expect(now.overdue, isFalse);
      final ok = SavingsGoals.plan(j(10e6, deadline: DateTime(2026, 1, 1)), 12e6, today: today);
      expect(ok.overdue, isFalse);
      expect(ok.status, JarStatus.reached);
    });

    test('PLAN-04: kỳ cuối tháng / 29-2 kẹp ngày cuối, không trôi', () {
      final s = DateTime(2027, 1, 31);
      expect(SavingsGoals.periodDate(s, 1), DateTime(2027, 2, 28));
      expect(SavingsGoals.periodDate(s, 2), DateTime(2027, 3, 31));
      expect(SavingsGoals.periodDate(DateTime(2028, 1, 31), 1), DateTime(2028, 2, 29));
      expect(SavingsGoals.periodsUntil(DateTime(2027, 1, 31), DateTime(2027, 2, 28)), 2);
      expect(SavingsGoals.periodsUntil(DateTime(2027, 1, 31), DateTime(2027, 2, 27)), 1);
      expect(SavingsGoals.periodsUntil(DateTime(2026, 12, 5), DateTime(2027, 6, 5)), 7);
    });

    test('PLAN-05: làm tròn lên theo số lẻ tiền tệ, tổng các kỳ không hụt mục tiêu', () {
      expect(SavingsGoals.ceilTo(10e6 / 3, 0), 3333334);
      expect(SavingsGoals.ceilTo(100 / 3, 2), 33.34);
      expect(SavingsGoals.ceilTo(1 / 3, 4), 0.3334);
      expect(SavingsGoals.ceilTo(6e6, 0), 6e6, reason: 'chia hết không bị +1');
      final p = SavingsGoals.plan(j(10e6, deadline: DateTime(2027, 2, 5)), 0, today: DateTime(2026, 12, 5));
      expect(p.periodsToDeadline, 3);
      expect(p.perPeriodForDeadline! * 3, greaterThanOrEqualTo(10e6));
    });
  });

  test('JAR-01..06: tạo mục tiêu không đổi tiền; nạp / rút / đạt / tăng mục tiêu tính lại trạng thái', () {
    expect(accBal(), 50e6);
    expect(f().jarSaved(jarId), 0);
    expect(SavingsGoals.status(jar(), 0), JarStatus.wish);
    deposit(12e6);
    expect(accBal(), 38e6);
    expect(spent(), 0);
    store.put(E.jarTransactions, {'jarId': jarId, 'accountId': acc, 'amount': -2e6, 'occurredAt': DateTime.now().toIso8601String()});
    expect(accBal(), 40e6);
    expect(income(), 0, reason: 'rút hũ không phải thu nhập');
    expect(f().jarSaved(jarId), 10e6);
    // JAR-04: sửa thông tin không liên quan tiền
    store.put(E.savingsJars, {...jar().m, 'name': 'Laptop mới', 'priority': 3, 'productUrl': 'https://a.vn'});
    expect(f().jarSaved(jarId), 10e6);
    expect(accBal(), 40e6);
    // JAR-05: đạt mục tiêu, không tự chi
    deposit(25e6);
    expect(SavingsGoals.status(jar(), f().jarSaved(jarId)), JarStatus.reached);
    expect(SavingsGoals.plan(jar(), f().jarSaved(jarId)).progress, 1.0);
    expect(spent(), 0);
    // JAR-06: tăng mục tiêu → quay lại đang tích luỹ
    store.put(E.savingsJars, {...jar().m, 'targetAmount': 40e6});
    expect(SavingsGoals.status(jar(), f().jarSaved(jarId)), JarStatus.saving);
    // JAR-07: rút quá số dư bị chặn
    expect(GoalActions.checkWithdraw(f(), jar(), 35e6 + 1), isNotNull);
    expect(GoalActions.checkWithdraw(f(), jar(), 35e6), isNull);
  });

  test('BUY-01/02/05/STAT-04/05: chi 28tr từ hũ 30tr đúng một lần; lưu lại cùng nghiệp vụ không nhân bản; rút phần dư', () {
    final before = f().netWorth.netWorth;
    deposit(30e6);
    final nw0 = f().netWorth.netWorth;
    expect(accBal(), 20e6);
    expect(nw0, closeTo(before, 1), reason: 'STAT-04: nạp hũ không đổi tài sản ròng');
    final op = GoalActions.newOperationId();
    expect(GoalActions.spend(store, f(), jar(), operationId: op, amount: 28e6, accountId: acc), isNull);
    expect(accBal(), 20e6, reason: 'không trừ tài khoản hai lần');
    expect(f().jarSaved(jarId), 2e6);
    expect(spent(), 28e6);
    expect(income(), 0);
    expect(f().netWorth.netWorth, closeTo(nw0 - 28e6, 1), reason: 'STAT-05: tài sản ròng giảm đúng số chi');
    expect(SavingsGoals.status(jar(), f().jarSaved(jarId)), JarStatus.completed);
    // BUY-05: gửi lại cùng operationId (bấm 2 lần sau khi mở lại màn) → cùng Id → không thêm
    store.put(E.savingsJars, {...jar().m, 'completedAt': null, 'completionOperationId': null});
    GoalActions.spend(store, f(), jar(), operationId: op, amount: 28e6, accountId: acc);
    expect(f().transactions.where((t) => t.operationId == op).length, 1);
    expect(store.all(E.jarTransactions).where((t) => t['operationId'] == op).length, 1);
    expect(spent(), 28e6);
    // BUY-02
    store.put(E.jarTransactions, {'jarId': jarId, 'accountId': acc, 'amount': -2e6, 'occurredAt': DateTime.now().toIso8601String()});
    expect(accBal(), 22e6);
    expect(f().jarSaved(jarId), 0);
    expect(spent(), 28e6);
    // Hũ đã hoàn thành vẫn còn trong tài sản ròng nếu còn tiền (ở đây đã rút hết)
  });

  test('BUY-03/04: chi toàn bộ + rút dư trong cùng nghiệp vụ; chi quá số dư bị chặn, không ghi gì', () {
    deposit(30e6);
    expect(GoalActions.spend(store, f(), jar(), operationId: GoalActions.newOperationId(), amount: 31e6, accountId: acc), contains('thiếu'));
    expect(spent(), 0);
    expect(f().jarSaved(jarId), 30e6);
    expect(GoalActions.spend(store, f(), jar(), operationId: GoalActions.newOperationId(), amount: 28e6, accountId: acc, withdrawRemainder: 2e6), isNull);
    expect(accBal(), 22e6);
    expect(f().jarSaved(jarId), 0);
    expect(spent(), 28e6);
  });

  test('FX-02: tài khoản khác tiền tệ với hũ → chặn (không quy đổi giả)', () {
    deposit(30e6);
    expect(GoalActions.spend(store, f(), jar(), operationId: GoalActions.newOperationId(), amount: 1e6, accountId: usdAcc), contains('cùng tiền tệ'));
    expect(spent(), 0);
  });

  test('BUY-08/09: hoàn tác khôi phục hũ / tài khoản / chi tiêu; giao dịch liên kết bị khoá sửa ở màn giao dịch', () {
    deposit(30e6);
    final op = GoalActions.newOperationId();
    GoalActions.spend(store, f(), jar(), operationId: op, amount: 28e6, accountId: acc);
    final t = f().transactions.firstWhere((t) => t.operationId == op);
    expect(isJarLinked(store, t), isTrue);
    GoalActions.undo(store, jar());
    expect(f().jarSaved(jarId), 30e6);
    expect(accBal(), 20e6);
    expect(spent(), 0);
    expect(jar().completedAt, isNull);
    // Bản ghi hoàn tác gửi cùng operationId → server xử lý chung một nghiệp vụ
    expect(store.dirtyRecords().where((r) => r.data['operationId'] == op).length, 3);
  });

  test('BUY-10/11: chỉ đánh dấu không trừ tiền; liên kết chi đã có không nhân bản và không trừ hũ', () {
    deposit(30e6);
    GoalActions.markCompleted(store, jar());
    expect(SavingsGoals.status(jar(), f().jarSaved(jarId)), JarStatus.completed);
    expect(f().jarSaved(jarId), 30e6);
    expect(spent(), 0);
    GoalActions.undo(store, jar());
    final txn =
        store.put(E.transactions, {'type': 1, 'amount': 27e6, 'currencyCode': 'VND', 'accountId': acc, 'occurredAt': DateTime.now().toIso8601String()})['id']
            as String;
    expect(GoalActions.linkExisting(store, f(), jar(), txn), isNull);
    expect(f().transactions.length, 1);
    expect(spent(), 27e6);
    expect(f().jarSaved(jarId), 30e6, reason: 'liên kết không tự trừ hũ');
    expect(isJarLinked(store, Txn(store.get(E.transactions, txn)!)), isFalse, reason: 'chi thường (không nghiệp vụ) vẫn sửa được');
    final other = store.put(E.savingsJars, {'name': 'Khác', 'targetAmount': 1, 'currencyCode': 'VND'})['id'] as String;
    expect(GoalActions.linkExisting(store, f(), Jar(store.get(E.savingsJars, other)!), txn), contains('hũ khác'));
    GoalActions.undo(store, jar());
    expect(Txn(store.get(E.transactions, txn)!).jarId, isNull);
  });

  test('journal: nghiệp vụ bị ngắt giữa chừng được ghi lại khi mở app (idempotent)', () {
    final op = GoalActions.newOperationId();
    store.setMeta(
      'jarOpJournal',
      jsonEncode([
        {
          'e': E.jarTransactions,
          'd': {
            'id': GoalActions.idFor(op, 'jar'),
            'jarId': jarId,
            'accountId': acc,
            'amount': -1e6,
            'occurredAt': DateTime.now().toIso8601String(),
            'operationId': op,
          },
        },
        {
          'e': E.transactions,
          'd': {
            'id': GoalActions.idFor(op, 'txn'),
            'type': 1,
            'amount': 1e6,
            'currencyCode': 'VND',
            'accountId': acc,
            'occurredAt': DateTime.now().toIso8601String(),
            'jarId': jarId,
            'operationId': op,
          },
        },
      ]),
    );
    // Giả lập: đã ghi được bản rút hũ trước khi tắt app
    store.put(E.jarTransactions, {
      'id': GoalActions.idFor(op, 'jar'),
      'jarId': jarId,
      'accountId': acc,
      'amount': -1e6,
      'occurredAt': DateTime.now().toIso8601String(),
      'operationId': op,
    });
    expect(GoalActions.recover(store), isTrue);
    expect(store.meta('jarOpJournal'), isNull);
    expect(store.all(E.jarTransactions).where((t) => t['operationId'] == op).length, 1);
    expect(f().transactions.where((t) => t.operationId == op).length, 1);
    expect(GoalActions.recover(store), isFalse);
  });

  test('CAT-05: tạo danh mục gợi ý nhiều lần không trùng, không đụng danh mục khác loại', () {
    store.put(E.categories, {'name': 'Du lịch', 'type': CatType.expense});
    expect(SavingsGoals.createSuggested(store), 8);
    expect(SavingsGoals.createSuggested(store), 0);
    final jarCats = store.all(E.categories).map(Category.new).where((c) => c.type == CatType.jar).toList();
    expect(jarCats.length, 8);
    expect(store.all(E.categories).map(Category.new).where((c) => c.type == CatType.expense).length, 1);
  });

  test('SYNC-03: server từ chối thao tác tiền → bỏ bản local, báo lỗi theo hũ, kéo lại toàn bộ', () {
    deposit(30e6);
    final op = GoalActions.newOperationId();
    GoalActions.spend(store, f(), jar(), operationId: op, amount: 28e6, accountId: acc);
    final jtId = GoalActions.idFor(op, 'jar'), txId = GoalActions.idFor(op, 'txn');
    store.markRejected(E.jarTransactions, jtId, 'jar_insufficient');
    store.markRejected(E.transactions, txId, 'operation_rejected');
    expect(store.get(E.jarTransactions, jtId), isNull);
    expect(store.get(E.transactions, txId), isNull);
    expect(store.isDirty(E.transactions, txId), isFalse);
    expect(store.meta('needFullPull'), '1');
    expect((jsonDecode(store.meta('jarSyncError')!) as Map)['jarId'], jarId);
    expect(spent(), 0);
    expect(f().jarSaved(jarId), 30e6);
  });

  test('REM-01: nhắc chỉ khi bật, Id ổn định, tắt / hoàn thành thì không còn', () {
    final now = DateTime(2026, 12, 5, 8);
    store.put(E.savingsJars, {...jar().m, 'deadline': '2026-12-20', 'plannedMonthlyAmount': 1e6});
    expect(JarReminders.plan(f(), now), isEmpty, reason: 'chưa bật nhắc');
    store.put(E.savingsJars, {...jar().m, 'remindEnabled': true});
    final a = JarReminders.plan(f(), now);
    expect(a.map((r) => r.at).toSet().length, a.length);
    expect(a.where((r) => r.at == DateTime(2026, 12, 13, 9)).length, 1, reason: 'trước hạn 7 ngày');
    expect(a.where((r) => r.at == DateTime(2026, 12, 20, 9)).length, 1);
    expect(a.every((r) => !r.body.contains('₫')), isTrue, reason: 'không lộ số tiền');
    final b = JarReminders.plan(f(), now);
    expect(b.map((r) => r.id).toList(), a.map((r) => r.id).toList());
    GoalActions.markCompleted(store, jar());
    expect(JarReminders.plan(f(), now), isEmpty);
  });
}
