// Dự báo trước TestFlight (TQ-03 … TQ-06): khoản quá hạn, lịch sử theo ví, thiếu tỷ giá.
// Chỉ dùng phần giao diện có ở cả mã trước và sau khi sửa, để chạy được trên mã cũ làm bằng chứng tái hiện.
// Đồng hồ cố định, kho Hive riêng từng test, dữ liệu giả, không mạng.
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:hive_ce/hive.dart';
import 'package:lht_money/data/home_plan.dart';
import 'package:lht_money/data/local_store.dart';
import 'package:lht_money/data/logic.dart';
import 'package:lht_money/data/models.dart';
import 'package:lht_money/data/report/report_planning.dart';

void main() {
  late LocalStore store;
  final asOf = DateTime(2026, 12, 24, 8);
  String iso(DateTime d) => d.toIso8601String();
  DateTime ago(int days, [int hour = 12]) => DateTime(2026, 12, 24 - days, hour);

  setUp(() async {
    final dir = (await Directory.systemTemp.createTemp('lht_fc')).path;
    Hive.init(dir);
    store = LocalStore();
    await store.initForTest(filesDir: '$dir/f');
    store.put(E.appSettings, {'baseCurrencyCode': 'VND', 'financeMonthStartDay': 1});
    store.put(E.currencies, {'code': 'VND', 'name': 'VND', 'symbol': '₫', 'decimals': 0, 'isBase': true});
    store.put(E.currencies, {'code': 'USD', 'name': 'USD', 'symbol': r'$', 'decimals': 2});
  });
  tearDown(() => Hive.close());

  String account(String name, double opening, {String cur = 'VND', DateTime? created}) =>
      store.put(E.accounts, {
            'name': name,
            'type': AccType.bank,
            'currencyCode': cur,
            'openingBalance': opening,
            'includeInTotal': true,
            'isArchived': false,
            'createdAt': created == null ? null : iso(created),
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
  String debt(double amount, DateTime? due, {bool lend = false, String cur = 'VND'}) =>
      store.put(E.debts, {
            'kind': lend ? DebtKind.lend : DebtKind.borrow,
            'person': 'Người A',
            'amount': amount,
            'currencyCode': cur,
            'occurredAt': iso(DateTime(2026, 12, 1)),
            'dueDate': due == null ? null : iso(due),
          })['id']
          as String;
  String jar(String name, double monthly, {String cur = 'VND'}) =>
      store.put(E.savingsJars, {'name': name, 'targetAmount': 0, 'currencyCode': cur, 'plannedMonthlyAmount': monthly})['id'] as String;
  void rate(double v, String from, {String cur = 'USD'}) => store.put(E.exchangeRates, {'fromCode': cur, 'toCode': 'VND', 'rate': v, 'effectiveDate': from});

  HomePlan plan({DateTime? at, PlanHorizon? horizon}) => HomePlan(Finance(store), PlanConfig.of(store), at ?? asOf, horizon: horizon);
  void config(PlanConfig c) => c.save(store);

  /// Chi đều mỗi ngày trong [days] ngày trước hôm nay.
  void daily(String acc, int days, {double amount = 100000}) {
    for (var i = 1; i <= days; i++) {
      tx(TxType.expense, amount, acc, ago(i));
    }
  }

  group('TQ-03 · quá hạn vẫn là nghĩa vụ', () {
    for (final unconfirmed in [true, false]) {
      test('Ví 5.000.000, tiền nhà quá hạn 3.000.000 → 2.000.000 (tính khoản chưa xác nhận: $unconfirmed); trả rồi không trừ lại', () {
        final a = account('Ví', 5000000);
        final r = rule('Tiền nhà', TxType.expense, 3000000, a, ago(4, 9));
        config(PlanConfig(includeUnconfirmed: unconfirmed));
        var p = plan();
        expect(p.forecast.endBalance, 2000000);
        expect(p.spend.obligations, 3000000);
        final i = p.forecast.items.single;
        expect((i.dueDate, i.date), (DateTime(2026, 12, 20), DateTime(2026, 12, 24)), reason: 'giữ hạn gốc, tính một lần vào hôm nay');
        expect(p.upcoming().single.dueDate, DateTime(2026, 12, 20));
        expect(store.all(E.transactions), isEmpty, reason: 'xem dự báo không sinh giao dịch');

        expect(runRecurringNow(store, Finance(store).recurringRules.single, now: asOf).error, isNull);
        expect(store.all(E.transactions).single['recurringRuleId'], r);
        p = plan();
        expect(p.forecast.startBalance, 2000000);
        expect(p.forecast.endBalance, 2000000);
        expect(p.forecast.items, isEmpty);
        expect(p.upcoming(), isEmpty);
      });
    }

    test('Hai kỳ khác nhau chưa trả: mỗi kỳ tính một lần; trả một kỳ thì còn một', () {
      final a = account('Ví', 5000000);
      final r = rule('Tiền nhà', TxType.expense, 1000000, a, DateTime(2026, 11, 20, 9));
      config(const PlanConfig(includeUnconfirmed: false));
      expect(plan().forecast.endBalance, 3000000);
      expect([for (final i in plan().forecast.items) i.dueDate], [DateTime(2026, 11, 20), DateTime(2026, 12, 20)]);
      // Ghi kỳ SAU trước (không theo thứ tự): đối chiếu theo ID từng kỳ, kỳ cũ vẫn còn nợ
      tx(TxType.expense, 1000000, a, ago(1), id: recurringOccurrenceId(r, DateTime(2026, 12, 20)), rule: r);
      expect(plan().forecast.startBalance, 4000000);
      expect(plan().forecast.endBalance, 3000000);
      expect(plan().forecast.items.single.dueDate, DateTime(2026, 11, 20));
    });

    test('Ghi sớm kỳ sắp tới: không tính lại', () {
      final a = account('Ví', 5000000);
      rule('Internet', TxType.expense, 500000, a, DateTime(2026, 12, 28, 9));
      runRecurringNow(store, Finance(store).recurringRules.single, now: asOf);
      final p = plan();
      expect((p.forecast.startBalance, p.forecast.endBalance), (4500000, 4500000));
    });

    test('Kỳ đã ghi rồi xoá: theo lịch của quy tắc (lịch đã qua kỳ đó → không đòi lại); quy tắc đã dừng → không tính', () {
      final a = account('Ví', 5000000);
      rule('Tiền nhà', TxType.expense, 3000000, a, ago(4, 9));
      final id = runRecurringNow(store, Finance(store).recurringRules.single, now: asOf).txId!;
      store.remove(E.transactions, id);
      expect(plan().forecast.endBalance, 5000000);

      final b = account('Ví hai', 1000000);
      final r = rule('Đã dừng', TxType.expense, 700000, b, ago(3, 9));
      store.put(E.recurringRules, {...store.get(E.recurringRules, r)!, 'isActive': false});
      expect(plan().forecast.endBalance, 6000000);
    });

    test('Khoản thu quá hạn chưa nhận không được cộng; khoản thu sắp tới vẫn là dự kiến', () {
      final a = account('Ví', 1000000);
      rule('Lương cũ', TxType.income, 9000000, a, ago(2, 9), freq: 'FREQ=YEARLY');
      expect(plan().forecast.endBalance, 1000000);
      expect(plan().spend.left, 125000);
      rule('Thưởng', TxType.income, 2000000, a, DateTime(2026, 12, 28, 9), freq: 'FREQ=YEARLY');
      expect(plan().forecast.endBalance, 3000000);
      expect(plan().spend.left, 125000);
    });

    test('Chuyển định kỳ quá hạn: trong phạm vi thì triệt tiêu, ra ngoài thì trừ, từ ngoài vào thì chưa cộng', () {
      final a = account('A', 1000000), b = account('B', 1000000), out = account('Ngoài', 9000000);
      config(PlanConfig(accountIds: {a, b}));
      rule('Nội bộ', TxType.transfer, 100000, a, ago(2, 9), to: b);
      expect(plan().forecast.endBalance, 2000000);
      rule('Ra', TxType.transfer, 200000, a, ago(2, 9), to: out);
      expect(plan().forecast.endBalance, 1800000);
      rule('Vào', TxType.transfer, 400000, out, ago(2, 9), to: b);
      expect(plan().forecast.endBalance, 1800000);
    });
  });

  group('TQ-04 · lịch sử đúng phạm vi ví', () {
    test('A có 2 năm, BIDV 5 ngày: chọn BIDV → 5; chọn A → 90; cả hai → khoảng chung 5', () {
      final a = account('A', 900000000), b = account('BIDV', 5000000);
      tx(TxType.expense, 1000, a, DateTime(2024, 12, 24, 9));
      daily(a, 100);
      daily(b, 5, amount: 40000);
      config(PlanConfig(accountIds: {b}));
      expect(plan().forecast.historyDays, 5);
      expect(plan().forecast.dailyFlexible, isNull);
      expect(plan().forecast.endBalance, 4800000);
      config(PlanConfig(accountIds: {a}));
      expect(plan().forecast.historyDays, 90);
      expect(plan().forecast.dailyFlexible, 100000);
      config(PlanConfig(accountIds: {a, b}));
      expect(plan().forecast.historyDays, 5);
      expect(plan().forecast.dailyFlexible, isNull);
    });

    for (final (days, seen) in const [(0, 0), (29, 29), (30, 30), (59, 59), (60, 60), (90, 90), (91, 90)]) {
      test('Ví có $days ngày (sổ có ví khác 2 năm) → dùng $seen ngày, đúng mốc ước tính và dải', () {
        final old = account('Cũ', 0), a = account('Ví', 900000000);
        tx(TxType.expense, 1000, old, DateTime(2024, 12, 24, 9));
        days == 0 ? tx(TxType.expense, 5000, a, DateTime(2026, 12, 24, 7)) : daily(a, days);
        config(PlanConfig(accountIds: {a}));
        final fc = plan().forecast;
        expect(fc.historyDays, seen);
        expect(fc.dailyFlexible, days >= 30 ? 100000 : null);
        expect(fc.points.last.low != null, days >= 60);
      });
    }

    test('Ngày thật sự không chi trong khoảng hợp lệ vẫn được giữ', () {
      final a = account('Ví', 9000000);
      tx(TxType.income, 1000, a, ago(40));
      for (var i = 1; i <= 15; i++) {
        tx(TxType.expense, 100000, a, ago(i));
      }
      final fc = plan().forecast;
      expect((fc.historyDays, fc.dailyFlexible), (40, 0));
    });

    test('Hai ví 40 và 70 ngày → 40 ngày chung; ví chưa có giao dịch → chỉ tính khoản có lịch', () {
      final a = account('A', 900000000), b = account('B', 900000000);
      daily(a, 70);
      daily(b, 40, amount: 50000);
      expect(plan().forecast.historyDays, 40);
      expect(plan().forecast.dailyFlexible, 150000);
      account('Mới tạo', 100000);
      expect(plan().forecast.dailyFlexible, isNull);
    });

    test('Nhập lùi ngày dùng ngày giao dịch, không dùng ngày tạo ví; xoá, đổi ví, qua ngày thì tính lại', () {
      final a = account('Ví', 900000000, created: ago(1)), b = account('Khác', 900000000);
      daily(b, 80);
      config(PlanConfig(accountIds: {a}));
      daily(a, 10);
      expect(plan().forecast.historyDays, 10);
      final back = tx(TxType.expense, 100000, a, ago(35));
      expect(plan().forecast.historyDays, 35);
      store.remove(E.transactions, back);
      expect(plan().forecast.historyDays, 10);
      expect(plan(at: DateTime(2026, 12, 25, 0, 1)).forecast.historyDays, 11);
      config(PlanConfig(accountIds: {b}));
      expect(plan().forecast.historyDays, 80);
    });

    test('Ví chỉ mới nhận tiền chuyển đến: mốc là lần nhận đó', () {
      final a = account('A', 900000000), b = account('B', 0);
      daily(a, 60);
      tx(TxType.transfer, 500000, a, ago(33), to: b);
      config(PlanConfig(accountIds: {b}));
      expect(plan().forecast.historyDays, 33);
      expect(plan().forecast.dailyFlexible, 0);
    });
  });

  group('TQ-05 · lịch sử thiếu tỷ giá', () {
    late String a;
    setUp(() {
      a = account('Ví', 5000000);
      daily(a, 40);
    });

    test('Một khoản chưa quy đổi được → bỏ ước tính, giữ số dư và khoản có lịch, không chặn mức chi; thêm tỷ giá thì tính lại ngay', () {
      rule('Nhà', TxType.expense, 1000000, a, DateTime(2026, 12, 28, 9));
      final before = plan().forecast.startBalance;
      tx(TxType.expense, 10, a, ago(3), cur: 'USD');
      final p = plan();
      expect(p.forecast.dailyFlexible, isNull);
      expect(p.forecast.points.last.low, isNull);
      expect(p.forecast.complete, isTrue, reason: 'số dư hiện tại không thiếu tỷ giá');
      expect(p.spend.complete, isTrue);
      expect(p.forecast.endBalance, p.forecast.startBalance - 1000000);
      expect(p.forecast.startBalance, lessThanOrEqualTo(before));
      rate(25000, '2026-12-01');
      expect(plan().forecast.dailyFlexible, 100000);
    });

    test('Tỷ giá chỉ có hiệu lực sau ngày chi: vẫn chưa ước tính', () {
      tx(TxType.expense, 10, a, ago(3), cur: 'USD');
      rate(25000, '2026-12-23');
      expect(plan().forecast.dailyFlexible, isNull);
    });

    test('Khoản ở ví ngoài phạm vi, khoản định kỳ, khoản thu, ngày ngoài cửa sổ → không ảnh hưởng', () {
      final other = account('Ngoài', 0);
      config(PlanConfig(accountIds: {a}));
      tx(TxType.expense, 10, other, ago(3), cur: 'USD');
      tx(TxType.income, 10, a, ago(3), cur: 'USD');
      tx(TxType.expense, 10, a, ago(4), cur: 'USD', rule: 'r');
      daily(a, 95);
      tx(TxType.expense, 10, a, ago(95), cur: 'USD');
      expect(plan().forecast.historyDays, 90);
      expect(plan().forecast.dailyFlexible, isNotNull);
    });

    test('Chi hôm nay hoặc nghĩa vụ thiếu tỷ giá: vẫn chặn kết luận như cũ', () {
      final t = tx(TxType.expense, 10, a, DateTime(2026, 12, 24, 7), cur: 'USD');
      expect(plan().spend.complete, isFalse);
      store.remove(E.transactions, t);
      expect(plan().spend.complete, isTrue);
      rule('Phí', TxType.expense, 10, a, DateTime(2026, 12, 26, 9), cur: 'USD');
      expect(plan().spend.complete, isFalse);
    });
  });

  group('TQ-06 · lọc trước khi gom mã thiếu tỷ giá', () {
    test('Nợ USD chưa chọn ví, tắt khoản chưa xác nhận → không báo; bật lại hoặc chọn ví → báo', () {
      final a = account('Ví', 1000000);
      final d = debt(100, DateTime(2026, 12, 26), cur: 'USD');
      config(const PlanConfig(includeUnconfirmed: false));
      var p = plan();
      expect([...p.forecast.missing, ...p.dueWithin().missing, ...p.spend.missing], isEmpty);
      expect(p.blocked, isNull);
      config(const PlanConfig());
      expect(plan().forecast.missing, {'USD'});
      config(PlanConfig(includeUnconfirmed: false, payFrom: {d: a}));
      p = plan();
      expect(p.forecast.missing, {'USD'});
      expect(p.dueWithin().missing, {'USD'});
      rate(25000, '2026-12-01');
      expect(plan().forecast.endBalance, 1000000 - 2500000);
    });

    test('Hũ USD đã góp đủ tháng này: khung hết trước kỳ sau không báo; khung qua mùng 1 thì báo', () {
      account('Ví', 1000000);
      final j = jar('Du lịch', 100, cur: 'USD');
      expect(plan().forecast.missing, {'USD'});
      store.put(E.jarTransactions, {'jarId': j, 'amount': 100, 'occurredAt': iso(DateTime(2026, 12, 5))});
      expect(plan().forecast.missing, isEmpty);
      expect(plan().dueWithin(7).missing, isEmpty);
      expect(plan().dueWithin(14).missing, {'USD'});
      expect(plan(horizon: PlanHorizon.d30).forecast.missing, {'USD'});
    });

    test('Hai khoản cùng USD, một được tính một bị loại: vẫn báo USD; khoản thu USD quá hạn không báo', () {
      final a = account('Ví', 1000000);
      debt(100, DateTime(2026, 12, 26), cur: 'USD');
      config(const PlanConfig(includeUnconfirmed: false));
      rule('Thu cũ', TxType.income, 50, a, ago(3, 9), cur: 'USD', freq: 'FREQ=YEARLY');
      expect(plan().forecast.missing, isEmpty);
      rule('Phí', TxType.expense, 10, a, DateTime(2026, 12, 30, 9), cur: 'USD');
      final p = plan();
      expect(p.forecast.missing, {'USD'});
      expect(p.dueWithin(1).missing, isEmpty);
      expect(p.dueWithin(7).missing, {'USD'});
      expect(p.engine.run(until: p.horizon.until, assume: p.assume).missing, {'USD'}, reason: 'Thống kê dùng cùng bộ giả định');
    });
  });

  test('Tổng quan, Thống kê và Mô phỏng cho cùng kết quả với dữ liệu có đủ bốn trường hợp', () {
    final a = account('A', 9000000), b = account('BIDV', 5000000);
    daily(a, 100);
    daily(b, 45, amount: 20000);
    rule('Nhà', TxType.expense, 3000000, b, ago(4, 9));
    debt(100, DateTime(2026, 12, 26), cur: 'USD');
    config(const PlanConfig(includeUnconfirmed: false));
    final p = plan(horizon: PlanHorizon.d30);
    final other = ForecastEngine(Finance(store), asOf: asOf).run(days: 30, assume: PlanConfig.of(store).assumptions(Finance(store)));
    expect([for (final x in other.points) x.base], [for (final x in p.forecast.points) x.base]);
    expect((other.historyDays, other.dailyFlexible), (45, 120000));
    expect([...p.forecast.missing, ...other.missing], isEmpty);
  });
}
