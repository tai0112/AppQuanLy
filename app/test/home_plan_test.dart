// Tổng quan V1–V2, phần tính: năm ca nghiệm thu ở mục 4C của kế hoạch + các ca biên (mục 6).
// Mốc thời gian cố định, kho Hive riêng từng test, dữ liệu giả, không mạng.
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:hive_ce/hive.dart';
import 'package:lht_money/data/balance_overview.dart';
import 'package:lht_money/data/debt_actions.dart';
import 'package:lht_money/data/home_plan.dart';
import 'package:lht_money/data/local_store.dart';
import 'package:lht_money/data/logic.dart';
import 'package:lht_money/data/models.dart';
import 'package:lht_money/data/report/report_planning.dart';
import 'package:lht_money/features/registry.dart';

void main() {
  late LocalStore store;
  late String dir;
  final asOf = DateTime(2026, 12, 24, 8);
  String iso(DateTime d) => d.toIso8601String();

  setUp(() async {
    dir = (await Directory.systemTemp.createTemp('lht_plan')).path;
    Hive.init(dir);
    store = LocalStore();
    await store.initForTest(filesDir: '$dir/f');
    store.put(E.appSettings, {'baseCurrencyCode': 'VND', 'financeMonthStartDay': 1});
    store.put(E.currencies, {'code': 'VND', 'name': 'VND', 'symbol': '₫', 'decimals': 0, 'isBase': true});
    store.put(E.currencies, {'code': 'USD', 'name': 'USD', 'symbol': r'$', 'decimals': 2});
  });
  tearDown(() => Hive.close());

  String account(String name, double opening, {String cur = 'VND', bool total = true, bool archived = false}) =>
      store.put(E.accounts, {
            'name': name,
            'type': AccType.bank,
            'currencyCode': cur,
            'openingBalance': opening,
            'includeInTotal': total,
            'isArchived': archived,
          })['id']
          as String;
  String tx(int type, double amount, String acc, DateTime at, {String? to, String cur = 'VND', String? id, String? rule}) =>
      store.put(E.transactions, {
            'id': ?id,
            'type': type,
            'amount': amount,
            'currencyCode': cur,
            'accountId': acc,
            'toAccountId': to,
            'occurredAt': iso(at),
            'recurringRuleId': ?rule,
          })['id']
          as String;
  String rule(String name, int type, double amount, String acc, DateTime next, {String? to, String cur = 'VND', String freq = 'FREQ=MONTHLY'}) =>
      store.put(E.recurringRules, {
            'name': name,
            'rRule': freq,
            'nextRunAt': iso(next),
            'isActive': true,
            'templateJson': jsonEncode({'type': type, 'amount': amount, 'currencyCode': cur, 'accountId': acc, 'toAccountId': ?to}),
          })['id']
          as String;
  String debt(double amount, DateTime? due, {bool lend = false, String cur = 'VND', DateTime? at}) =>
      store.put(E.debts, {
            'kind': lend ? DebtKind.lend : DebtKind.borrow,
            'person': 'Người A',
            'amount': amount,
            'currencyCode': cur,
            'occurredAt': iso(at ?? DateTime(2026, 12, 1)),
            'dueDate': due == null ? null : iso(due),
          })['id']
          as String;

  void config(PlanConfig c) => c.save(store);
  HomePlan plan({DateTime? at, PlanHorizon? horizon}) => HomePlan(Finance(store), PlanConfig.of(store), at ?? asOf, horizon: horizon);

  /// Chi linh hoạt đúng [perDay] mỗi ngày trong [days] ngày trước [today]; số dư hiện tại của ví sau đó = [balance].
  String walletWithHistory(double balance, {double perDay = 150000, int days = 40, DateTime? today}) {
    final t = today ?? asOf;
    final a = account('Ví chính', balance + perDay * days);
    for (var i = 1; i <= days; i++) {
      tx(TxType.expense, perDay, a, DateTime(t.year, t.month, t.day - i, 12));
    }
    return a;
  }

  // P = 250.000 (Internet 25/12) + 950.000 (tiền nhà 28/12); R = 5.700.000; D = 8
  late String wallet, internet;
  void fixture4C() {
    wallet = walletWithHistory(8500000);
    internet = rule('Internet', TxType.expense, 250000, wallet, DateTime(2026, 12, 25, 9));
    rule('Tiền nhà', TxType.expense, 950000, wallet, DateTime(2026, 12, 28, 9));
    config(const PlanConfig(reserve: 5700000, reserveCurrency: 'VND'));
  }

  group('Bộ số liệu nghiệm thu 4C', () {
    test('Ca 1 · đầu ngày 24/12: mức ngày 200.000, cuối 31/12 còn 6.100.000', () {
      fixture4C();
      final p = plan();
      expect(p.forecast.dailyFlexible, 150000);
      expect(p.horizon.until, DateTime(2026, 12, 31));
      expect(p.spend.days, 8);
      expect(p.spend.obligations, 1200000);
      expect(p.spend.dayLevel, 200000);
      expect(p.spend.left, 200000);
      expect(p.forecast.endBalance, 6100000, reason: 'mức giữ lại không trừ khỏi dự báo số dư');
      expect(p.delta, -2400000);
    });

    test('Ca 2 · chi 100.000 trong ngày: còn 100.000, dự báo vẫn 6.100.000', () {
      fixture4C();
      tx(TxType.expense, 100000, wallet, DateTime(2026, 12, 24, 7));
      final p = plan();
      expect(p.spend.balance, 8400000);
      expect(p.spend.spent, 100000);
      expect(p.spend.left, 100000);
      expect(p.forecast.endBalance, 6100000);
    });

    test('Ca 3 · trả Internet 250.000 qua lịch: mức chi không đổi, khoản đã trả không xuất hiện lần hai', () {
      fixture4C();
      final r = Finance(store).recurringRules.firstWhere((r) => r.id == internet);
      expect(runRecurringNow(store, r, now: asOf).error, isNull);
      final p = plan();
      expect(p.spend.balance, 8250000);
      expect(p.spend.obligations, 950000);
      expect(p.spend.spent, 0);
      expect(p.spend.left, 200000);
      expect(p.forecast.endBalance, 6100000);
      expect(p.upcoming(14).where((i) => i.sourceId == internet), isEmpty);
    });

    test('Ca 4 · thiếu trước lương: cảnh báo thiếu 300.000 ngày 27, cuối kỳ 4.700.000', () {
      final a = account('Ví', 1000000);
      rule('Hoá đơn', TxType.expense, 1300000, a, DateTime(2026, 12, 27, 9));
      final salary = rule('Lương', TxType.income, 5000000, a, DateTime(2026, 12, 30, 9));
      config(PlanConfig(salaryRuleId: salary));
      final p = plan();
      expect(p.forecast.endBalance, 4700000);
      expect(p.alert!.kind, PlanAlertKind.negative);
      expect(p.alert!.date, DateTime(2026, 12, 27));
      expect(p.alert!.amount, 300000);
      expect(p.alert!.before, DateTime(2026, 12, 30));
      expect(p.alert!.beforeIsSalary, isTrue);
      expect(p.forecast.lowest!.date, DateTime(2026, 12, 27));
      expect(p.biggestDrop!.label, 'Hoá đơn');
    });

    test('Ca 5 · mua thử 1.800.000 bằng Scenario: cuối kỳ 4.300.000, thiếu kế hoạch 200.000, không ghi sổ', () {
      fixture4C();
      final p = plan(), before = store.versionKey(const [E.transactions, E.accounts]);
      final sc = p.engine.run(
        until: p.horizon.until,
        assume: p.assume,
        scenario: Scenario(extra: [(date: p.today, amount: -1800000.0, label: 'Mua thử')]),
      );
      expect(sc.endBalance, 4300000);
      final s = DailySpend.compute(
        balance: 8500000 - 1800000,
        obligations: p.spend.obligations,
        reserve: 5700000,
        spent: 0,
        days: 8,
        until: p.horizon.until,
        decimals: 0,
      );
      expect(s.shortfall, 200000);
      expect(s.left, 0);
      expect(store.versionKey(const [E.transactions, E.accounts]), before);
      expect(Finance(store).balance(Finance(store).accounts.first), 8500000);
    });
  });

  group('Ngày và kỳ', () {
    test('Điểm dự báo mang đúng ngày vừa kết thúc; khoản ngày cuối kỳ được tính, ngày sau thì không', () {
      final a = account('Ví', 1000000);
      rule('Cuối kỳ', TxType.expense, 100000, a, DateTime(2026, 12, 31, 23));
      rule('Kỳ sau', TxType.expense, 500000, a, DateTime(2027, 1, 1, 0));
      final fc = plan().forecast;
      expect(fc.points.first.date, DateTime(2026, 12, 24));
      expect(fc.points.last.date, DateTime(2026, 12, 31));
      expect(fc.points.length, 8);
      expect(fc.points[6].base, 1000000);
      expect(fc.points.last.base, 900000);
    });

    test('Ngày cuối kỳ: D = 1, toàn bộ phần còn phân bổ dùng được trong ngày', () {
      account('Ví', 1000000);
      final p = plan(at: DateTime(2026, 12, 31, 22));
      expect(p.spend.days, 1);
      expect(p.spend.left, 1000000);
      expect(p.forecast.points.single.date, DateTime(2026, 12, 31));
    });

    test('Qua 0 giờ: sang ngày và sang kỳ mới, chi hôm qua không còn tính cho hôm nay', () {
      final a = account('Ví', 3100000);
      tx(TxType.expense, 100000, a, DateTime(2026, 12, 31, 23, 50));
      final x = plan(at: DateTime(2026, 12, 31, 23, 55)), y = plan(at: DateTime(2027, 1, 1, 0, 5));
      expect(x.spend.spent, 100000);
      expect(y.spend.spent, 0);
      expect(y.horizon.until, DateTime(2027, 1, 31));
      expect(y.spend.days, 31);
    });

    test('Tháng 2 nhuận và kỳ bắt đầu giữa tháng', () {
      account('Ví', 1000000);
      expect(plan(at: DateTime(2028, 2, 10)).horizon.until, DateTime(2028, 2, 29));
      final s = store.all(E.appSettings).first;
      store.put(E.appSettings, {...s, 'financeMonthStartDay': 25});
      final p = plan();
      expect(p.horizon.until, DateTime(2026, 12, 24), reason: 'kỳ 25/11 đến 24/12');
      expect(p.options.map((o) => o.until), containsAllInOrder([DateTime(2026, 12, 24), DateTime(2026, 12, 31)]));
    });

    test('Các mốc trùng ngày được gộp; mốc lương chỉ có khi đã xác nhận và loại ngày nhận lương', () {
      final a = account('Ví', 1000000);
      expect(plan().options.first.kinds, [PlanHorizon.period, PlanHorizon.monthEnd]);
      expect(plan().options.any((o) => o.kinds.contains(PlanHorizon.salary)), isFalse);
      final r = rule('Lương', TxType.income, 5000000, a, DateTime(2026, 12, 30, 9));
      expect(plan().options.any((o) => o.kinds.contains(PlanHorizon.salary)), isFalse, reason: 'có lịch thu nhưng chưa xác nhận là lương');
      config(PlanConfig(salaryRuleId: r, horizon: PlanHorizon.salary));
      final p = plan();
      expect(p.horizon.until, DateTime(2026, 12, 29));
      expect(p.forecast.endBalance, 1000000, reason: 'không tính lương của ngày 30');
      expect(p.spend.days, 6);
    });

    test('Ngày lương tự chọn: 31 ở tháng thiếu ngày → ngày cuối tháng; đúng ngày lương → kỳ sau', () {
      account('Ví', 1);
      final f = Finance(store);
      expect(const PlanConfig(salaryDay: 31).nextPayday(f, DateTime(2027, 2, 10)), DateTime(2027, 2, 28));
      expect(const PlanConfig(salaryDay: 24).nextPayday(f, DateTime(2026, 12, 24)), DateTime(2027, 1, 24));
      expect(const PlanConfig().nextPayday(f, asOf), isNull);
    });

    test('30 / 90 ngày: đúng số ngày gồm hôm nay; mức chi vẫn chia đến cuối kỳ', () {
      account('Ví', 800000);
      config(const PlanConfig(horizon: PlanHorizon.d90));
      final p = plan();
      expect(p.forecast.points.length, 90);
      expect(p.spend.until, DateTime(2026, 12, 31));
      expect(p.spend.left, 100000);
    });
  });

  group('Nghĩa vụ và công nợ', () {
    test('Nợ trả một phần: chỉ tính phần còn lại; nợ chưa có hạn không vào dự báo nhưng được đếm', () {
      final a = account('Ví', 2000000);
      final d = debt(1000000, DateTime(2026, 12, 28));
      store.put(E.debtPayments, {'debtId': d, 'amount': 400000, 'accountId': a, 'occurredAt': iso(DateTime(2026, 12, 20))});
      debt(700000, null);
      final p = plan();
      expect(p.spend.balance, 1600000);
      expect(p.spend.obligations, 600000);
      expect(p.debtsWithoutDue, 1);
    });

    test('Nợ quá hạn chưa trả: hiện riêng, chỉ trừ một lần', () {
      account('Ví', 2000000);
      final d = debt(500000, DateTime(2026, 12, 10));
      final p = plan();
      final it = p.forecast.items.where((i) => i.sourceId == d).toList();
      expect(it.length, 1);
      expect(it.single.overdue, isTrue);
      expect(it.single.dueDate, DateTime(2026, 12, 10));
      expect(p.forecast.endBalance, 1500000);
      expect(p.upcoming(1).first.sourceId, d);
    });

    test('Nợ phải thu mặc định không tính; bật thì tính', () {
      account('Ví', 1000000);
      debt(300000, DateTime(2026, 12, 26), lend: true);
      expect(plan().forecast.endBalance, 1000000);
      config(const PlanConfig(includeDebtCollect: true));
      expect(plan().forecast.endBalance, 1300000);
      expect(plan().spend.left, 125000, reason: 'mức chi không chia tiền chưa nhận');
    });

    test('Tắt khoản cần xác nhận: bỏ nợ chưa chọn ví; chọn ví thì tính lại', () {
      final a = account('Ví', 1000000);
      final d = debt(300000, DateTime(2026, 12, 26));
      config(const PlanConfig(includeUnconfirmed: false));
      expect(plan().forecast.endBalance, 1000000);
      config(PlanConfig(includeUnconfirmed: false, payFrom: {d: a}));
      expect(plan().forecast.endBalance, 700000);
      expect(Finance(store).debt(d)!.accountId, isNull, reason: 'không sửa khoản nợ');
    });

    test('Hũ: tháng này chỉ còn phần chưa nạp, tiền đã nạp không trừ lần hai, không vượt mục tiêu', () {
      final a = account('Ví', 3000000);
      final j = store.put(E.savingsJars, {'name': 'Xe', 'targetAmount': 1500000, 'currencyCode': 'VND', 'plannedMonthlyAmount': 1000000})['id'] as String;
      store.put(E.jarTransactions, {'jarId': j, 'accountId': a, 'amount': 400000, 'occurredAt': iso(DateTime(2026, 12, 5))});
      final p = plan();
      expect(p.spend.balance, 2600000);
      expect(p.spend.obligations, 600000);
      final far = plan(horizon: PlanHorizon.d90).forecast.items.where((i) => i.kind == ForecastItemKind.jarPlan);
      expect(far.fold(0.0, (s, i) => s - i.amount), 1100000, reason: 'mục tiêu còn thiếu 1.100.000');
    });
  });

  group('Phạm vi ví và tiền tệ', () {
    test('Chuyển trong phạm vi triệt tiêu, chuyển ra ngoài thì trừ', () {
      final a = account('A', 1000000), b = account('B', 0), out = account('Ngoài', 0, total: false);
      rule('Nội bộ', TxType.transfer, 200000, a, DateTime(2026, 12, 26), to: b);
      expect(plan().forecast.endBalance, 1000000);
      rule('Ra ngoài', TxType.transfer, 300000, a, DateTime(2026, 12, 26), to: out);
      expect(plan().forecast.endBalance, 700000);
      config(PlanConfig(accountIds: {a}));
      expect(plan().forecast.endBalance, 500000);
      expect(plan().customScope, isTrue);
    });

    test('Ví lưu trữ hoặc đã xoá trong cấu hình bị bỏ', () {
      final a = account('A', 100000);
      final old = account('Cũ', 900000, archived: true);
      config(PlanConfig(accountIds: {a, old, 'khong-con'}));
      expect(plan().accounts, {a});
      expect(plan().forecast.startBalance, 100000);
    });

    test('Thiếu tỷ giá: không kết luận an toàn; thêm tỷ giá thì tính lại', () {
      account('Ví', 1000000);
      account('USD', 10, cur: 'USD');
      final p = plan();
      expect(p.blocked, contains('USD'));
      expect(p.spend.complete, isFalse);
      expect(p.alert!.kind, PlanAlertKind.incomplete);
      expect(p.history(30), isEmpty);
      store.put(E.exchangeRates, {'fromCode': 'USD', 'toCode': 'VND', 'rate': 25000, 'effectiveDate': '2026-11-01'});
      expect(plan().blocked, isNull);
      expect(plan().forecast.startBalance, 1250000);
    });

    test('Tổng đủ nhưng ví trả tiền thiếu → cảnh báo ví; ví đang âm sẵn không bị báo', () {
      final a = account('Trả hoá đơn', 100000);
      account('Dự trữ', 5000000);
      rule('Điện', TxType.expense, 400000, a, DateTime(2026, 12, 27));
      final p = plan();
      expect(p.forecast.firstNegative, isNull);
      expect(p.alert!.kind, PlanAlertKind.wallet);
      expect(p.alert!.wallet, 'Trả hoá đơn');
      expect(p.alert!.amount, 300000);
      expect(p.alert!.date, DateTime(2026, 12, 27));
      final neg = account('Thẻ', -500000);
      rule('Phí', TxType.expense, 10000, neg, DateTime(2026, 12, 26));
      expect(plan().wallets.firstWhere((w) => w.account.id == neg).short, isFalse);
    });

    test('Sắp tới: danh sách và mã thiếu tỷ giá cùng một khung ngày, cùng ví (TQ-02)', () {
      final a = account('Ví', 9000000), b = account('Ví khác', 1000000);
      rule('Máy chủ', TxType.expense, 10, a, DateTime(2026, 12, 31), cur: 'USD', freq: 'FREQ=YEARLY');
      rule('Sát biên trong', TxType.expense, 1000, a, DateTime(2026, 12, 30, 23, 59), freq: 'FREQ=YEARLY');
      for (final (days, usd, n) in [(1, false, 0), (7, false, 1), (8, true, 1), (14, true, 1), (30, true, 1)]) {
        final due = plan().dueWithin(days);
        expect((due.missing.contains('USD'), due.items.length), (usd, n), reason: '$days ngày');
        expect(plan().upcoming(days).map((i) => i.id), due.items.map((i) => i.id));
      }
      // Đổi tập ví: khoản của ví ngoài phạm vi không còn, cả trong danh sách lẫn cảnh báo
      config(PlanConfig(accountIds: {b}));
      expect(plan().dueWithin(30).items, isEmpty);
      expect(plan().dueWithin(30).missing, isEmpty);
      config(const PlanConfig());
      // Quá hạn: vẫn tính vào hôm nay ở mọi khung
      rule('Quá hạn', TxType.expense, 5, a, DateTime(2026, 12, 20), cur: 'USD', freq: 'FREQ=YEARLY');
      expect(plan().dueWithin(1).missing, {'USD'});
      store.put(E.exchangeRates, {'fromCode': 'USD', 'toCode': 'VND', 'rate': 25000, 'effectiveDate': '2026-11-01'});
      expect(plan().dueWithin(1).missing, isEmpty);
      expect(plan().dueWithin(1).items.single.overdue, isTrue);
    });

    group('Mỗi số tiền đi với đúng ngày của nó (TQ-01)', () {
      late String bidv;
      WalletCheck check([String? id]) => plan().wallets.firstWhere((w) => w.account.id == (id ?? bidv));
      void fixture() {
        bidv = account('BIDV', 1000000);
        account('Dự trữ', 3000000);
        rule('Tiền nhà', TxType.expense, 1100000, bidv, DateTime(2026, 12, 25, 9));
        rule('Học phí', TxType.expense, 700000, bidv, DateTime(2026, 12, 28, 9));
        rule('Lương', TxType.income, 1000000, bidv, DateTime(2026, 12, 30, 9));
      }

      test('BIDV: báo 100.000 ngày 25/12, không ghép với 800.000 của ngày 28/12', () {
        fixture();
        final p = plan();
        expect(p.forecast.firstNegative, isNull, reason: 'tổng các ví không âm');
        expect((p.alert!.kind, p.alert!.wallet, p.alert!.date, p.alert!.amount), (PlanAlertKind.wallet, 'BIDV', DateTime(2026, 12, 25), 100000.0));
      });

      test('lần đầu và lần thiếu nhiều nhất giữ riêng ngày của mình', () {
        fixture();
        expect(check().first, (date: DateTime(2026, 12, 25), amount: 100000.0));
        expect(check().worst, (date: DateTime(2026, 12, 28), amount: 800000.0));
        expect(check().deepens, isTrue);
      });

      test('chỉ thiếu một lần, hoặc các ngày sau thiếu bằng: một cặp, ngày sớm nhất', () {
        bidv = account('BIDV', 1000000);
        account('Dự trữ', 3000000);
        rule('Tiền nhà', TxType.expense, 1100000, bidv, DateTime(2026, 12, 25, 9));
        expect((check().first, check().deepens), ((date: DateTime(2026, 12, 25), amount: 100000.0), false));
        rule('Thu', TxType.income, 50000, bidv, DateTime(2026, 12, 27, 9));
        rule('Chi', TxType.expense, 50000, bidv, DateTime(2026, 12, 29, 9));
        expect((check().worst, check().deepens), ((date: DateTime(2026, 12, 25), amount: 100000.0), false));
      });

      test('hết âm rồi âm lại sâu hơn; thu và chi cùng ngày bù nhau', () {
        bidv = account('BIDV', 1000000);
        account('Dự trữ', 9000000);
        rule('A', TxType.expense, 1100000, bidv, DateTime(2026, 12, 25, 9)); // −100.000
        rule('B', TxType.income, 500000, bidv, DateTime(2026, 12, 26, 9)); // 400.000
        rule('C', TxType.expense, 2000000, bidv, DateTime(2026, 12, 27, 9)); // cùng ngày với D: không thiếu
        rule('D', TxType.income, 2000000, bidv, DateTime(2026, 12, 27, 18));
        rule('E', TxType.expense, 700000, bidv, DateTime(2026, 12, 29, 9)); // −300.000
        expect(check().first, (date: DateTime(2026, 12, 25), amount: 100000.0));
        expect(check().worst, (date: DateTime(2026, 12, 29), amount: 300000.0));
      });

      test('nhiều ví: báo ví thiếu sớm nhất; ví đủ và ví âm sẵn không có cặp nào', () {
        final late = account('Vietcombank', 100000);
        fixture();
        final neg = account('Thẻ', -500000);
        rule('Điện', TxType.expense, 900000, late, DateTime(2026, 12, 26, 9));
        rule('Phí', TxType.expense, 10000, neg, DateTime(2026, 12, 24, 20));
        final p = plan();
        expect((p.alert!.kind, p.alert!.wallet, p.alert!.amount), (PlanAlertKind.wallet, 'BIDV', 100000.0));
        expect(p.firstShort!.account.id, bidv);
        for (final w in p.wallets.where((w) => w.account.name == 'Dự trữ' || w.account.id == neg)) {
          expect((w.short, w.first, w.worst), (false, null, null));
        }
      });

      test('ngày trong tương lai không theo thứ tự nhập', () {
        bidv = account('BIDV', 1000000);
        account('Dự trữ', 3000000);
        rule('Sau', TxType.expense, 700000, bidv, DateTime(2026, 12, 28, 9));
        rule('Trước', TxType.expense, 1100000, bidv, DateTime(2026, 12, 25, 9));
        expect((check().first!.date.day, check().worst!.date.day), (25, 28));
      });

      test('âm tổng và dưới mức giữ lại vẫn đứng trước ví thiếu', () {
        fixture();
        config(const PlanConfig(reserve: 3500000, reserveCurrency: 'VND'));
        expect(plan().alert!.kind, PlanAlertKind.belowReserve);
        rule('Lớn', TxType.expense, 9000000, bidv, DateTime(2026, 12, 29, 9));
        expect(plan().alert!.kind, PlanAlertKind.negative);
      });
    });

    test('Tài khoản âm: thiếu ngay hôm nay; mức chi là 0 và nêu số thiếu', () {
      account('Ví', -200000);
      final p = plan();
      expect(p.alert!.date, DateTime(2026, 12, 24));
      expect(p.alert!.amount, 200000);
      expect(p.spend.left, 0);
      expect(p.spend.shortfall, 200000);
    });

    test('Dưới mức giữ lại tách khỏi âm tiền', () {
      final a = account('Ví', 1000000);
      rule('Hoá đơn', TxType.expense, 600000, a, DateTime(2026, 12, 26));
      config(const PlanConfig(reserve: 500000, reserveCurrency: 'VND'));
      final al = plan().alert!;
      expect(al.kind, PlanAlertKind.belowReserve);
      expect(al.amount, 100000);
    });
  });

  group('Chi linh hoạt', () {
    for (final (days, flex, band) in const [(29, false, false), (30, true, false), (59, true, false), (60, true, true)]) {
      test('Lịch sử $days ngày: ${flex ? 'có' : 'không'} ước tính, ${band ? 'có' : 'không'} dải', () {
        walletWithHistory(5000000, days: days);
        final fc = plan().forecast;
        expect(fc.historyDays, days);
        expect(fc.dailyFlexible != null, flex);
        expect(fc.points.last.low != null, band);
      });
    }

    test('Chi vượt mức thường ngày: hôm nay không trừ thêm', () {
      final a = walletWithHistory(8500000);
      tx(TxType.expense, 400000, a, DateTime(2026, 12, 24, 7));
      final fc = plan().forecast;
      expect(fc.points.first.base, 8100000);
      expect(fc.endBalance, 8100000 - 7 * 150000);
    });

    test('Khoản thu hôm nay không tự coi là hoàn tiền', () {
      final a = account('Ví', 800000);
      tx(TxType.expense, 80000, a, DateTime(2026, 12, 24, 7));
      tx(TxType.income, 80000, a, DateTime(2026, 12, 24, 7, 30));
      expect(plan().spend.spent, 80000);
    });

    test('Ghi, sửa, xoá giao dịch → mức chi đổi theo', () {
      final a = account('Ví', 800000);
      expect(plan().spend.left, 100000);
      final id = tx(TxType.expense, 40000, a, DateTime(2026, 12, 24, 7));
      expect(plan().spend.left, 60000);
      store.put(E.transactions, {...store.get(E.transactions, id)!, 'amount': 90000});
      expect(plan().spend.left, 10000);
      store.remove(E.transactions, id);
      expect(plan().spend.left, 100000);
    });

    test('Làm tròn xuống theo số lẻ của tiền tệ', () {
      expect(DailySpend.split(Finance.toDebtUnits(100000), 0, 3, 0).$1, Finance.toDebtUnits(33333));
      expect(DailySpend.split(Finance.toDebtUnits(10), 0, 3, 2).$1, Finance.toDebtUnits(3.33));
    });
  });

  group('Định mức tổng', () {
    void budget(double limit, {int scope = 1, int period = 3, String? ref}) =>
        store.put(E.budgets, {'name': 'DM', 'scope': scope, 'refId': ref, 'period': period, 'limitAmount': limit, 'currencyCode': 'VND', 'isActive': true});

    test('Thấp hơn → làm trần, đã chừa khoản chi có lịch; cao hơn → bỏ qua', () {
      final a = account('Ví', 8000000);
      rule('Điện', TxType.expense, 400000, a, DateTime(2026, 12, 27));
      budget(1200000);
      final s = plan().spend;
      expect(s.cap, isNotNull);
      expect(s.left, 100000, reason: '(1.200.000 − 400.000) / 8');
      expect(s.dayLevel, 950000);
      budget(100000000);
      expect(plan().spend.left, 100000);
    });

    test('Định mức danh mục / tài khoản không làm trần và không cộng chồng', () {
      final a = account('Ví', 800000);
      budget(1000, scope: 3, ref: a);
      budget(1000, scope: 2, ref: 'x');
      expect(plan().spend.cap, isNull);
      expect(plan().spend.left, 100000);
    });

    test('Có khoản chi ngoài tập ví → định mức không tương thích', () {
      final a = account('Ví', 800000), b = account('Khác', 0, total: false);
      tx(TxType.expense, 1000, b, DateTime(2026, 12, 3));
      budget(1000);
      expect(plan().spend.cap, isNull);
      expect(plan().accounts, {a});
    });
  });

  group('Lịch sử thực tế', () {
    test('Suy ngược từ bút toán, dừng ở ngày có bút toán đầu tiên', () {
      final a = account('Ví', 1000000);
      tx(TxType.expense, 100000, a, DateTime(2026, 12, 21, 9));
      tx(TxType.expense, 50000, a, DateTime(2026, 12, 23, 9));
      tx(TxType.expense, 30000, a, DateTime(2026, 12, 24, 7));
      final h = plan().history(30);
      expect(h.map((x) => (x.date.day, x.balance)), [(21, 900000.0), (22, 900000.0), (23, 850000.0)]);
    });
    test('Bút toán cũ hơn khoảng xem: đủ số ngày, đúng số dư', () {
      final a = account('Ví', 1000000);
      tx(TxType.expense, 100000, a, DateTime(2026, 11, 1));
      tx(TxType.expense, 50000, a, DateTime(2026, 12, 20));
      expect(plan().history(7).map((x) => x.balance), [900000, 900000, 900000, 850000, 850000, 850000, 850000]);
    });
    test('Chưa có bút toán → không có lịch sử', () {
      account('Ví', 1000000);
      expect(plan().history(30), isEmpty);
    });
    test('Khớp Finance.balance với công nợ, hũ, chuyển khoản', () {
      final a = account('A', 1000000), b = account('B', 0);
      tx(TxType.transfer, 200000, a, DateTime(2026, 12, 20), to: b);
      DebtActions.saveDebt(store, kind: DebtKind.lend, person: 'X', amount: 100000, currencyCode: 'VND', accountId: a, occurredAt: DateTime(2026, 12, 21));
      final j = store.put(E.savingsJars, {'name': 'J', 'targetAmount': 0, 'currencyCode': 'VND'})['id'];
      store.put(E.jarTransactions, {'jarId': j, 'accountId': a, 'amount': 50000, 'occurredAt': iso(DateTime(2026, 12, 22))});
      final f = Finance(store);
      final moved = f.dailyMoves({a}, DateTime(2026, 1, 1))!.byDay.values.fold(0.0, (s, v) => s + v);
      expect(1000000 + moved, f.balance(f.account(a)!));
    });
  });

  group('Cấu hình', () {
    test('Thiếu khoá → mặc định; giữ khoá lạ; lưu không đụng bố cục và ngược lại', () {
      expect(PlanConfig.of(store).toJson(), const PlanConfig().toJson());
      HomeLayout.defaults().copyWith(compact: false, hidden: {'love'}).save(store);
      PlanConfig.fromJson({'reserve': 5, 'reserveCurrency': 'VND', 'moiHon': 1}).save(store);
      expect(HomeLayout.of(store).compact, isFalse);
      expect(HomeLayout.of(store).hidden, contains('love'));
      HomeLayout.of(store).copyWith(compact: true).save(store);
      final c = PlanConfig.of(store);
      expect(c.reserve, 5);
      expect(c.toJson()['moiHon'], 1);
    });
    test('Lưu xuống đĩa, đóng và mở lại: còn nguyên bố cục, công tắc trên thẻ và kế hoạch', () async {
      const card = BalanceCardOptions(forecast: true, forecastLow: true, lend: false);
      HomeLayout.defaults().copyWith(balanceCard: card, hidden: {'balance', 'love'}).save(store);
      config(const PlanConfig(reserve: 5700000, reserveCurrency: 'VND', upcomingDays: 14));
      await store.persistRecords();
      await Hive.close();
      final again = LocalStore();
      await again.initForTest(filesDir: '$dir/f');
      expect(HomeLayout.of(again).balanceCard, card);
      expect(HomeLayout.of(again).hidden, {'balance', 'love'});
      expect(PlanConfig.of(again).reserve, 5700000);
      expect(PlanConfig.of(again).upcomingDays, 14);
    });
    test('Mức giữ lại theo tiền tệ khác: quy đổi; thiếu tỷ giá → chưa kết luận', () {
      account('Ví', 1000000);
      config(const PlanConfig(reserve: 10, reserveCurrency: 'USD'));
      expect(plan().spend.complete, isFalse);
      store.put(E.exchangeRates, {'fromCode': 'USD', 'toCode': 'VND', 'rate': 25000, 'effectiveDate': '2026-11-01'});
      expect(plan().spend.reserve, 250000);
    });
    test('Cùng giả định → Thống kê / Mô phỏng ra cùng kết quả với Tổng quan', () {
      fixture4C();
      final p = plan();
      final other = ForecastEngine(Finance(store), asOf: asOf).run(until: p.horizon.until, assume: PlanConfig.of(store).assumptions(Finance(store)));
      expect([for (final x in other.points) x.base], [for (final x in p.forecast.points) x.base]);
    });
  });
}
