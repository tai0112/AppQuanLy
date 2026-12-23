// Engine báo cáo (Master plan Phase 3 — R/FA): đối soát số liệu trên các fixture A–I.
// Mỗi test một kho Hive riêng; engine dùng asOf cố định nên kết quả không phụ thuộc ngày chạy.
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:hive_ce/hive.dart';
import 'package:lht_money/data/local_store.dart';
import 'package:lht_money/data/logic.dart';
import 'package:lht_money/data/models.dart';
import 'package:lht_money/data/net_worth.dart';
import 'package:lht_money/data/report/report_config.dart';
import 'package:lht_money/data/report/report_engine.dart';
import 'package:lht_money/data/report/report_planning.dart';

void main() {
  late LocalStore store;
  final asOf = DateTime(2026, 12, 20, 10);
  String iso(DateTime d) => d.toIso8601String();

  setUp(() async {
    final dir = await Directory.systemTemp.createTemp('lht_report');
    Hive.init(dir.path);
    store = LocalStore();
    await store.initForTest(filesDir: '${dir.path}/f');
    store.put(E.appSettings, {'baseCurrencyCode': 'VND', 'financeMonthStartDay': 1});
    store.put(E.currencies, {'code': 'VND', 'name': 'VND', 'symbol': '₫', 'decimals': 0, 'isBase': true});
    store.put(E.currencies, {'code': 'USD', 'name': 'USD', 'symbol': r'$', 'decimals': 2});
    ReportEngine.clearCache();
  });
  tearDown(() => Hive.close());

  String account(String name, double opening, {String cur = 'VND'}) =>
      store.put(E.accounts, {'name': name, 'type': AccType.bank, 'currencyCode': cur, 'openingBalance': opening, 'includeInTotal': true})['id'] as String;
  String cat(String name, int type, {String? parent}) => store.put(E.categories, {'name': name, 'type': type, 'parentId': parent})['id'] as String;
  String tx(int type, double amount, String acc, DateTime at, {String? category, String? to, String cur = 'VND', String? id}) =>
      store.put(E.transactions, {
            'id': ?id,
            'type': type,
            'amount': amount,
            'currencyCode': cur,
            'accountId': acc,
            'toAccountId': to,
            'categoryId': category,
            'occurredAt': iso(at),
          })['id']
          as String;

  ReportEngine engine({String owner = 'me', DateTime? at}) => ReportEngine(Finance(store), asOf: at ?? asOf, owner: owner);
  ReportFilter month({DateTime? anchor}) => ReportFilter(anchor: anchor ?? asOf);
  double sum(Iterable<Txn> l) => l.fold(0.0, (s, t) => s + t.amount);

  // Fixture A: thu 10tr; chi ăn uống 3tr + nhà ở 2tr; chuyển khoản 1tr; 1 khoản đã xoá 500k. Kỳ trước: ăn 2tr + nhà 2tr.
  late String acc, acc2, food, house, salary;
  void fixtureA() {
    acc = account('Ví', 50000000);
    acc2 = account('Ngân hàng', 0);
    food = cat('Ăn uống', TxType.expense);
    house = cat('Nhà ở', TxType.expense);
    salary = cat('Lương', TxType.income);
    tx(TxType.income, 10000000, acc, DateTime(2026, 12, 2), category: salary);
    tx(TxType.expense, 1000000, acc, DateTime(2026, 12, 3), category: food);
    tx(TxType.expense, 2000000, acc, DateTime(2026, 12, 10), category: food);
    tx(TxType.expense, 2000000, acc, DateTime(2026, 12, 5), category: house);
    tx(TxType.transfer, 1000000, acc, DateTime(2026, 12, 6), to: acc2);
    final del = tx(TxType.expense, 500000, acc, DateTime(2026, 12, 7), category: food);
    store.remove(E.transactions, del);
    tx(TxType.expense, 2000000, acc, DateTime(2026, 11, 5), category: food);
    tx(TxType.expense, 2000000, acc, DateTime(2026, 11, 6), category: house);
  }

  group('Fixture A — tổng quan / danh mục', () {
    test('Net 5tr, tỷ lệ tiết kiệm 50%, chuyển khoản & khoản đã xoá không tính', () {
      fixtureA();
      final s = engine().summary(month());
      expect(s.current.income, 10000000);
      expect(s.current.expense, 5000000);
      expect(s.current.net, 5000000);
      expect(s.current.savingsRate, closeTo(0.5, 1e-9));
      expect(s.status, ResultStatus.complete);
    });

    test('Ăn uống chiếm 60%, tổng danh mục = KPI chi', () {
      fixtureA();
      final e = engine();
      final c = e.categories(month(), TxType.expense);
      expect(c.total, e.summary(month()).current.expense);
      expect(c.rows.first.key, food);
      expect(c.rows.first.share, closeTo(0.6, 1e-9));
    });

    test('So với kỳ trước: chi tăng 1tr (+25%), ăn uống +1tr, nhà ở 0', () {
      fixtureA();
      final e = engine();
      final s = e.summary(month());
      expect(s.previous!.expense, 4000000);
      expect(s.expenseDelta!.abs, 1000000);
      expect(s.expenseDelta!.pct, closeTo(25, 1e-9));
      expect(s.incomeDelta!.pct, isNull, reason: 'kỳ trước thu = 0 → không có %');
      final ch = e.categoryChanges(month(), TxType.expense);
      expect(ch.firstWhere((x) => x.row.key == food).delta.abs, 1000000);
      expect(ch.firstWhere((x) => x.row.key == house).delta.abs, 0);
    });

    test('Kỳ chưa hết → kỳ so sánh cắt cùng số ngày đã qua; chọn trọn kỳ thì không cắt', () {
      fixtureA();
      tx(TxType.expense, 7000000, acc, DateTime(2026, 11, 25), category: food); // sau ngày 20/11 → ngoài phần so sánh
      final e = engine();
      final cp = e.comparePeriod(month())!;
      expect(cp.from, DateTime(2026, 11, 1));
      expect(cp.actualTo, DateTime(2026, 11, 21));
      expect(e.summary(month()).previous!.expense, 4000000);
      expect(e.summary(month().copyWith(fullPeriod: true)).previous!.expense, 11000000);
    });

    test('Drill: tổng danh sách = con số trên biểu đồ (danh mục và Khác)', () {
      fixtureA();
      final e = engine();
      final p = e.period(month());
      final d = e.drill(month(), DrillSpec(from: p.from, to: p.actualTo, type: TxType.expense, categoryKey: food));
      expect(sum(d), 3000000);
      expect(sum(e.drill(month(), DrillSpec(from: p.from, to: p.actualTo, type: TxType.expense))), e.summary(month()).current.expense);
    });

    test('Bộ lọc tài khoản / danh mục con gộp vào cha', () {
      fixtureA();
      final sub = cat('Cà phê', TxType.expense, parent: food);
      tx(TxType.expense, 100000, acc2, DateTime(2026, 12, 11), category: sub);
      final e = engine();
      final c = e.categories(month(), TxType.expense);
      expect(c.rows.firstWhere((r) => r.key == food).amount, 3100000, reason: 'con gộp vào gốc, không đếm trùng');
      expect(e.summary(month().copyWith(accountIds: {acc2})).current.expense, 100000);
      expect(e.summary(month().copyWith(categoryIds: {food})).current.expense, 3100000);
      final child = e.categories(month(), TxType.expense, parentId: food);
      expect(child.total, 3100000);
    });
  });

  group('Kỳ / biên', () {
    test('Tháng tài chính bắt đầu ngày 25', () {
      store.put(E.appSettings, {...store.all(E.appSettings).first, 'financeMonthStartDay': 25});
      final p = engine().period(month(anchor: DateTime(2026, 12, 6)));
      expect(p.from, DateTime(2026, 11, 25));
      expect(p.to, DateTime(2026, 12, 25));
    });

    test('Năm nhuận: tháng 2/2028 có 29 ngày và gồm giao dịch 29/2', () {
      final a = account('Ví', 0);
      tx(TxType.expense, 123000, a, DateTime(2028, 2, 29, 12));
      final e = engine(at: DateTime(2028, 3, 10));
      final q = month(anchor: DateTime(2028, 2, 10));
      expect(e.period(q).days, 29);
      expect(e.summary(q).current.expense, 123000);
    });

    test('Top N + Khác: tổng các dòng = tổng', () {
      final a = account('Ví', 0);
      for (var i = 0; i < 9; i++) {
        tx(TxType.expense, 100000.0 * (i + 1), a, DateTime(2026, 12, 3), category: cat('C$i', TxType.expense));
      }
      final e = engine();
      final c = e.categories(month(), TxType.expense, topN: 6);
      expect(c.rows.length, 7);
      expect(c.rows.last.isOther, isTrue);
      expect(c.rows.fold(0.0, (s, r) => s + r.amount), closeTo(c.total, 1e-6));
      final p = e.period(month());
      final otherKeys = c.allRows.skip(6).map((r) => r.key).toSet();
      final d = e.drill(
        month(),
        DrillSpec(from: p.from, to: p.actualTo, type: TxType.expense, categoryKey: CategoryRow.otherKey),
        otherKeys: otherKeys,
      );
      expect(sum(d), c.rows.last.amount);
    });

    test('Dòng tiền: khoảng tương lai không có số (null, không phải 0)', () {
      fixtureA();
      final cf = engine().cashflow(month());
      expect(cf.granularity, Granularity.day);
      final fut = cf.buckets.where((b) => b.future).toList();
      expect(fut.first.from, DateTime(2026, 12, 21));
      expect(fut.every((b) => b.income == null && b.expense == null && b.cumulative == null), isTrue);
      expect(cf.buckets.where((b) => !b.future).last.cumulative, 5000000);
    });

    test('Chi bình quân / ngày chia theo số ngày đã qua', () {
      fixtureA();
      final d = engine().daily(month());
      expect(d.elapsedDays, 20);
      expect(d.averagePerDay, closeTo(5000000 / 20, 1e-6));
    });

    test('Lưu / mở lại bộ lọc tương đối giữ loại kỳ, neo theo hôm nay', () {
      final q = month().copyWith(kind: PeriodKind.quarter, accountIds: {'x'});
      final back = ReportFilter.fromJson(q.toJson(), today: DateTime(2027, 5, 1));
      expect(back.kind, PeriodKind.quarter);
      expect(back.anchor, DateTime(2027, 5, 1));
      expect(back.accountIds, {'x'});
    });
  });

  group('Fixture F — thiếu tỷ giá', () {
    test('Thiếu tỷ giá → partial, không quy đổi 1:1; thêm tỷ giá → tính lại đầy đủ', () {
      final a = account('Ví', 0);
      tx(TxType.expense, 1000000, a, DateTime(2026, 12, 3));
      tx(TxType.expense, 10, a, DateTime(2026, 12, 4), cur: 'USD');
      final s1 = engine().summary(month());
      expect(s1.status, ResultStatus.partial);
      expect(s1.current.expense, 1000000);
      expect(s1.current.coverage.unconverted['USD'], 10);
      store.put(E.exchangeRates, {'fromCode': 'USD', 'toCode': 'VND', 'rate': 25000, 'effectiveDate': '2026-11-01'});
      final s2 = engine().summary(month());
      expect(s2.status, ResultStatus.complete);
      expect(s2.current.expense, 1250000);
    });
  });

  group('Fixture B — dự báo', () {
    test('12,5tr + 3tr − 8,7tr = 6,8tr; kịch bản −2tr → 4,8tr', () {
      final a = account('Ví', 12500000);
      final next = DateTime(2026, 12, 25);
      String rule(int type, double amount) =>
          store.put(E.recurringRules, {
                'name': 'R$type',
                'rRule': 'FREQ=MONTHLY',
                'nextRunAt': iso(next),
                'isActive': true,
                'templateJson': '{"type":$type,"amount":$amount,"currencyCode":"VND","accountId":"$a"}',
              })['id']
              as String;
      rule(TxType.income, 3000000);
      rule(TxType.expense, 8700000);
      final fe = ForecastEngine(Finance(store), asOf: asOf);
      final base = fe.run(days: 30);
      expect(base.startBalance, 12500000);
      expect(base.dailyFlexible, isNull, reason: 'chưa đủ 30 ngày lịch sử');
      expect(base.endBalance, closeTo(6800000, 1e-6));
      final sc = fe.run(days: 30, scenario: Scenario(extra: [(date: DateTime(2026, 12, 28), amount: -2000000.0, label: 'Sửa xe')]));
      expect(sc.endBalance, closeTo(4800000, 1e-6));
      expect(ScenarioComparison(base, sc).endDiff, closeTo(-2000000, 1e-6));
      expect(Finance(store).balance(Finance(store).accounts.first), 12500000, reason: 'mô phỏng không ghi sổ cái');
    });

    test('Lần định kỳ đã thực hiện (id tất định) không tính lại', () {
      final a = account('Ví', 1000000);
      final next = DateTime(2026, 12, 25);
      final rid =
          store.put(E.recurringRules, {
                'name': 'Nhà',
                'rRule': 'FREQ=MONTHLY',
                'nextRunAt': iso(next),
                'templateJson': '{"type":${TxType.expense},"amount":500000,"currencyCode":"VND","accountId":"$a"}',
              })['id']
              as String;
      tx(TxType.expense, 500000, a, next, id: recurringOccurrenceId(rid, next));
      final f = ForecastEngine(Finance(store), asOf: asOf).run(days: 30);
      expect(f.items.where((i) => i.kind == ForecastItemKind.recurring), isEmpty);
    });
  });

  group('Fixture C — quỹ dự phòng', () {
    test('Quỹ 12tr, chi thiết yếu 4tr/tháng → 3 tháng; mục tiêu 6 → thiếu 12tr', () {
      final fund = account('Quỹ', 12000000);
      final spend = account('Chi tiêu', 100000000);
      final ess = cat('Thiết yếu', TxType.expense);
      for (final m in [9, 10, 11]) {
        tx(TxType.expense, 4000000, spend, DateTime(2026, m, 10), category: ess);
      }
      final cfg = ReportConfig({}).withEmergency(accountIds: {fund}, targetMonths: 6).withCostClass(ess, const CostClass(essential: true));
      final r = emergencyFund(engine(), cfg);
      expect(r.reason, isNull);
      expect(r.fund, 12000000);
      expect(r.essentialMonthly, 4000000);
      expect(r.months, closeTo(3, 1e-9));
      expect(r.gap, 12000000);
    });

    test('Chưa phân loại thiết yếu → không bịa số tháng', () {
      final fund = account('Quỹ', 12000000);
      final r = emergencyFund(engine(), ReportConfig({}).withEmergency(accountIds: {fund}));
      expect(r.months, isNull);
      expect(r.reason, isNotNull);
    });
  });

  group('Fixture D — mục tiêu', () {
    test('Mục tiêu 10tr, đã có 6tr, kế hoạch 1tr/tháng → 4 tháng; không đóng góp → null', () {
      final j = store.put(E.savingsJars, {'name': 'Xe', 'targetAmount': 10000000, 'currencyCode': 'VND', 'plannedMonthlyAmount': 1000000})['id'];
      store.put(E.jarTransactions, {'jarId': j, 'amount': 6000000, 'occurredAt': iso(DateTime(2026, 12, 1))});
      final j2 = store.put(E.savingsJars, {'name': 'Du lịch', 'targetAmount': 5000000, 'currencyCode': 'VND'})['id'];
      final g = goals(engine());
      final a = g.firstWhere((x) => x.jar.id == j), b = g.firstWhere((x) => x.jar.id == j2);
      expect(a.etaMonths, 4);
      expect(a.fromPlan, isTrue);
      expect(b.etaMonths, isNull);
    });
  });

  group('Fixture E — Sankey', () {
    test('Thu 3tr, chi 5tr → thiếu hụt 2tr; hai phía cân bằng', () {
      final a = account('Ví', 0);
      tx(TxType.income, 3000000, a, DateTime(2026, 12, 2), category: cat('Lương', TxType.income));
      tx(TxType.expense, 5000000, a, DateTime(2026, 12, 3), category: cat('Nhà', TxType.expense));
      final s = engine().sankey(month());
      expect(s.deficit, 2000000);
      expect(s.surplus, 0);
      expect(s.leftTotal, s.rightTotal);
    });
  });

  group('Fixture G — tài sản ròng', () {
    test('100tr → 110tr giữa hai mốc thật', () {
      final a = account('Ví', 100000000);
      NetWorthSnapshots.writeToday(Finance(store), userKey: 'me', now: DateTime(2026, 11, 1));
      tx(TxType.income, 10000000, a, DateTime(2026, 11, 15));
      NetWorthSnapshots.writeToday(Finance(store), userKey: 'me', now: DateTime(2026, 12, 1));
      final c = netWorthChange(Finance(store));
      expect(c.available, isTrue);
      expect(c.from!.netWorth, 100000000);
      expect(c.to!.netWorth, 110000000);
      expect(c.delta, 10000000);
    });

    test('Chỉ một mốc → không có biến động (không dựng lịch sử giả)', () {
      account('Ví', 100000000);
      NetWorthSnapshots.writeToday(Finance(store), userKey: 'me', now: DateTime(2026, 12, 1));
      expect(netWorthChange(Finance(store)).available, isFalse);
    });
  });

  group('Fixture H — chi tiêu bất thường (MAD)', () {
    test('1tr giữa các bữa ~100k bị gợi ý; khoản thường không; bỏ qua thì ẩn', () {
      final a = account('Ví', 0);
      final c = cat('Ăn', TxType.expense);
      final base = [90000, 95000, 100000, 105000, 110000, 100000, 98000, 102000, 97000, 103000, 100000, 99000];
      for (final (i, v) in base.indexed) {
        tx(TxType.expense, v.toDouble(), a, DateTime(2026, 10, 1 + i * 4), category: c);
      }
      final big = tx(TxType.expense, 1000000, a, DateTime(2026, 12, 15), category: c);
      tx(TxType.expense, 120000, a, DateTime(2026, 12, 16), category: c);
      final e = engine();
      final an = e.anomalies(month());
      expect(an.map((x) => x.txn.id), [big]);
      expect(an.single.rule, 'mad');
      expect(e.anomalies(month(), dismissed: {'$big|${ReportEngine.anomalyRuleVersion}'}), isEmpty);
    });

    test('Dưới 10 mẫu → không gợi ý', () {
      final a = account('Ví', 0);
      final c = cat('Ăn', TxType.expense);
      for (var i = 0; i < 5; i++) {
        tx(TxType.expense, 100000, a, DateTime(2026, 11, 1 + i), category: c);
      }
      tx(TxType.expense, 5000000, a, DateTime(2026, 12, 15), category: c);
      expect(engine().anomalies(month()), isEmpty);
    });
  });

  group('Fixture I — cache theo chủ sở hữu', () {
    test('Đổi dữ liệu → tính lại; chủ sở hữu khác không dùng chung kết quả; clearCache xoá', () {
      final a = account('Ví', 0);
      tx(TxType.expense, 100000, a, DateTime(2026, 12, 3));
      final s1 = engine(owner: 'a').summary(month());
      expect(identical(engine(owner: 'a').summary(month()), s1), isTrue, reason: 'cùng phiên bản dữ liệu → dùng lại');
      expect(identical(engine(owner: 'b').summary(month()), s1), isFalse);
      tx(TxType.expense, 50000, a, DateTime(2026, 12, 4));
      expect(engine(owner: 'a').summary(month()).current.expense, 150000);
      final s3 = engine(owner: 'a').summary(month());
      ReportEngine.clearCache();
      expect(identical(engine(owner: 'a').summary(month()), s3), isFalse);
    });
  });

  group('Cấu hình báo cáo', () {
    test('Giữ khoá lạ, bố cục / mẫu / đặt lại không đụng phân loại', () {
      final c = ReportConfig({'future': 1}).withCostClass('x', const CostClass(fixed: true)).withPreset(ReportBlocks.presets['Cơ bản']!);
      expect(c.raw['future'], 1);
      expect(c.visible('sankey'), isFalse);
      final r = c.resetLayout();
      expect(r.visible('sankey'), isTrue);
      expect(r.visible('locations'), isTrue, reason: 'Địa điểm mặc định hiện (12/2026)');
      expect(r.costClasses['x']!.fixed, isTrue);
    });

    test('Repo theo chủ sở hữu; JSON hỏng → mặc định', () {
      final repo = ReportConfigRepo(store, 'u1');
      repo.save(ReportConfig({}).withEmergency(targetMonths: 3));
      expect(ReportConfigRepo(store, 'u1').load().emergencyTargetMonths, 3);
      expect(ReportConfigRepo(store, 'u2').load().emergencyTargetMonths, 6);
      store.setMeta('report.config.u1', '{bad');
      expect(ReportConfigRepo(store, 'u1').load().emergencyTargetMonths, 6);
    });

    test('Bộ lọc đã lưu trỏ tới tài khoản đã xoá → bỏ id, báo số đã bỏ', () {
      final v = validateFilter(
        month().copyWith(accountIds: {'a', 'gone'}),
        accountIds: {'a'},
        categoryIds: {},
      );
      expect(v.filter.accountIds, {'a'});
      expect(v.dropped, 1);
    });
  });

  group('FA02 / FA14', () {
    test('Sức khỏe: thiếu dữ liệu → không công bố tổng điểm', () {
      account('Ví', 1000000);
      final h = healthScore(engine(), ReportConfig({}));
      expect(h.total, isNull);
    });

    test('Wrapped có số liệu kỳ', () {
      fixtureA();
      final w = wrapped(engine(), month());
      expect(w.totals.expense, 5000000);
      expect(w.topCategory!.key, food);
    });
  });
}
