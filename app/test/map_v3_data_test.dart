// Map V3 — phần dữ liệu thuần (plan §4, §8): vùng (khung nhìn / bán kính / đa giác, biên, tự cắt), lọc từng giao dịch trước khi
// gom nhóm, vùng chồng lấn, ngoại tệ, khoản không toạ độ ở mục riêng, giải thích biến động (110.000 ₫ = 80.000 + 30.000, tháng
// ngắn, kỳ trước không chi), ngân sách vùng (ngưỡng nhắc một lần, sửa / xoá / đồng bộ, không cộng đôi vào định mức chung), dọn
// bản đồ (xem trước, hoàn tác, chặn ghi đè khi máy khác vừa sửa), phát lại không đổi tổng, nhắc bất thường, đối chiếu 300.000 ₫,
// đổi tài khoản. Dữ liệu giả hoàn toàn; không gọi mạng / GPS / OSM.
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:hive_ce/hive.dart';
import 'package:lht_money/data/local_store.dart';
import 'package:lht_money/data/logic.dart';
import 'package:lht_money/data/map/anomaly_hint.dart';
import 'package:lht_money/data/map/map_cleanup.dart';
import 'package:lht_money/data/map/region_budget.dart';
import 'package:lht_money/data/map/regions.dart';
import 'package:lht_money/data/map/replay.dart';
import 'package:lht_money/data/map/spend_change.dart';
import 'package:lht_money/data/map/spend_map.dart';
import 'package:lht_money/data/models.dart';
import 'package:lht_money/data/report/report_engine.dart';

void main() {
  late LocalStore store;
  late String acc, food, cafe;
  final asOf = DateTime(2026, 12, 20, 22);

  setUp(() async {
    final dir = await Directory.systemTemp.createTemp('lht_map_v3');
    Hive.init(dir.path);
    store = LocalStore();
    await store.initForTest(filesDir: '${dir.path}/f');
    store.put(E.appSettings, {'baseCurrencyCode': 'VND', 'financeMonthStartDay': 1});
    store.put(E.currencies, {'code': 'VND', 'name': 'VND', 'symbol': '₫', 'decimals': 0, 'isBase': true});
    store.put(E.currencies, {'code': 'USD', 'name': 'USD', 'symbol': r'$', 'decimals': 2});
    acc = store.put(E.accounts, {'name': 'Ví', 'type': AccType.cash, 'currencyCode': 'VND', 'openingBalance': 0, 'includeInTotal': true})['id'] as String;
    food = store.put(E.categories, {'name': 'Ăn uống', 'type': TxType.expense})['id'] as String;
    cafe = store.put(E.categories, {'name': 'Cà phê', 'type': TxType.expense})['id'] as String;
    ReportEngine.clearCache();
  });
  tearDown(() => Hive.close());

  Txn tx(double amount, {int type = TxType.expense, double? lat, double? lng, String? name, DateTime? at, String cur = 'VND', String? cat, String? to}) => Txn(
    store.put(E.transactions, {
      'type': type,
      'amount': amount,
      'currencyCode': cur,
      'accountId': acc,
      'toAccountId': to,
      'categoryId': type == TxType.transfer ? null : (cat ?? food),
      'occurredAt': (at ?? DateTime(2026, 12, 10, 12)).toIso8601String(),
      'location': name,
      'latitude': lat,
      'longitude': lng,
    }),
  );

  ReportEngine engine([DateTime? when]) => ReportEngine(Finance(store), asOf: when ?? asOf, owner: 'u1');
  final month = ReportFilter(anchor: asOf);

  group('Vùng: hình học', () {
    test('đa giác tự cắt / gai / trùng điểm / thẳng hàng bị từ chối; hình hợp lệ nhận', () {
      const sq = [(lat: 21.0, lng: 105.0), (lat: 21.0, lng: 105.01), (lat: 21.01, lng: 105.01), (lat: 21.01, lng: 105.0)];
      expect(polygonProblem(sq), isNull);
      // Nơ bướm: hai cạnh chéo cắt nhau
      expect(polygonProblem([sq[0], sq[2], sq[1], sq[3]]), 'Vùng tự cắt nhau');
      // Gai: quay ngược lại trên cạnh trước
      expect(polygonProblem([sq[0], sq[1], (lat: 21.0, lng: 105.005), sq[2]]), 'Vùng tự cắt nhau');
      expect(polygonProblem([sq[0], sq[1], sq[1], sq[2]]), 'Có hai điểm trùng nhau');
      expect(polygonProblem([sq[0], sq[1]]), isNotNull);
      expect(polygonProblem([(lat: 21.0, lng: 105.0), (lat: 21.0, lng: 105.01), (lat: 21.0, lng: 105.02)]), isNotNull, reason: 'thẳng hàng');
      // Đỉnh chạm vào cạnh không liền kề cũng là tự cắt
      expect(polygonProblem([sq[0], sq[1], sq[2], (lat: 21.0, lng: 105.005)]), 'Vùng tự cắt nhau');
      expect(MapRegion.fromJson(MapRegion.polygon(points: [sq[0], sq[2], sq[1], sq[3]]).toJson()), isNull, reason: 'dữ liệu lưu hỏng không được dùng');
    });

    test('điểm trên biên tính là trong (một lần); tròn theo mét; khung vắt 180°', () {
      final poly = MapRegion.polygon(points: const [(lat: 21.0, lng: 105.0), (lat: 21.0, lng: 105.01), (lat: 21.01, lng: 105.01), (lat: 21.01, lng: 105.0)]);
      expect(poly.contains(21.0, 105.005), isTrue, reason: 'trên cạnh dưới');
      expect(poly.contains(21.005, 105.01), isTrue, reason: 'trên cạnh phải');
      expect(poly.contains(21.01, 105.0), isTrue, reason: 'đỉnh');
      expect(poly.contains(21.005, 105.005), isTrue);
      expect(poly.contains(21.0101, 105.005), isFalse);
      final c = MapRegion.circle(lat: 21.0, lng: 105.0, radiusM: 500);
      expect(c.contains(21.0 + 499 / 111195, 105.0), isTrue);
      expect(c.contains(21.0 + 501 / 111195, 105.0), isFalse);
      final v = MapRegion.viewport(south: -10, west: 170, north: 10, east: -170);
      expect(v.contains(0, 179), isTrue);
      expect(v.contains(0, -175), isTrue);
      expect(v.contains(0, 0), isFalse);
    });

    test('vùng đã lưu theo tài khoản / khách, giữ khoá lạ, JSON hỏng → sao lưu', () {
      final a = RegionsRepo(store, 'u1').save(MapRegion.circle(name: 'Quanh công ty', lat: 21.03, lng: 105.8, radiusM: 1000));
      RegionsRepo(store, null).save(MapRegion.circle(name: 'Gần nhà', lat: 10.7, lng: 106.6, radiusM: 500));
      expect(RegionsRepo(store, 'u1').all().map((r) => r.name), ['Quanh công ty']);
      expect(RegionsRepo(store, '').all().map((r) => r.name), ['Gần nhà']);
      expect(RegionsRepo(store, 'u2').all(), isEmpty, reason: 'đổi tài khoản không thấy vùng của người khác');
      final j = {...a.toJson(), 'future': 1};
      expect(MapRegion.fromJson(j)!.toJson()['future'], 1);
      store.setMeta(RegionsRepo.keyOf('u1'), '{hỏng');
      expect(RegionsRepo(store, 'u1').all(), isEmpty);
      expect(store.meta('${RegionsRepo.keyOf('u1')}.bak'), '{hỏng');
    });
  });

  group('Phân tích vùng: lọc TỪNG giao dịch trước khi gom nhóm', () {
    test('hai khoản sát nhau (cách ~3 m) nằm hai phía đường biên: chỉ khoản trong vùng được tính; zoom không đổi tổng', () {
      final inside = tx(40000, lat: 21.02999, lng: 105.8, name: 'Quán A');
      tx(60000, lat: 21.03002, lng: 105.8, name: 'Quán B');
      tx(10000, lat: 21.0200, lng: 105.8, name: 'Quán C');
      final e = engine();
      // Không có vùng: hai khoản sát nhau gộp một nhóm 100 m
      final all = e.locations(month);
      expect(all.groups.where((g) => g.count == 2), hasLength(1));
      final r = MapRegion.viewport(south: 21.0, west: 105.79, north: 21.03, east: 105.81);
      final rep = e.locations(month, within: r.test);
      expect(rep.total, 50000, reason: 'quyết định theo toạ độ từng khoản, không theo tâm nhóm');
      expect([for (final g in rep.groups) ...g.txnIds], containsAll([inside.id]));
      expect([for (final g in rep.groups) ...g.txnIds], hasLength(2));
      final m = SpendMapModel.from(rep);
      for (var z = 2; z <= 18; z++) {
        expect(clusterPins(m.pins, z).fold(0.0, (s, c) => s + c.total), 50000, reason: 'zoom $z');
      }
      final a = analyzeRegion(e, month, r);
      expect(a.inside.total, 50000);
      expect(a.inside.count, 2);
      // Điểm đúng trên biên (vĩ độ 21.03) → trong vùng, tính một lần
      tx(5000, lat: 21.03, lng: 105.80, name: 'Trên biên');
      ReportEngine.clearCache();
      expect(analyzeRegion(engine(), month, r).inside.total, 55000);
    });

    test('khoản không toạ độ ở mục riêng; ngoại tệ quy đổi; thiếu tỷ giá không cộng; tổng, bình quân, danh mục, khung giờ', () {
      store.put(E.exchangeRates, {'fromCode': 'USD', 'toCode': 'VND', 'rate': 25000, 'effectiveDate': '2026-12-01'});
      store.put(E.currencies, {'code': 'JPY', 'name': 'JPY', 'symbol': '¥', 'decimals': 0});
      tx(50000, lat: 21.03, lng: 105.8, name: 'Phở', at: DateTime(2026, 12, 3, 12, 15));
      tx(2, cur: 'USD', lat: 21.0301, lng: 105.8, name: 'Cà phê', cat: cafe, at: DateTime(2026, 12, 4, 8, 30));
      tx(300, cur: 'JPY', lat: 21.0302, lng: 105.8, name: 'Lạ');
      tx(30000, name: 'Chỉ có tên');
      tx(20000);
      tx(10000, lat: 21.03, lng: 105.8, at: DateTime(2026, 12, 5)); // 00:00 → chưa rõ giờ
      final r = MapRegion.circle(lat: 21.03, lng: 105.8, radiusM: 500);
      final a = analyzeRegion(engine(), month, r);
      expect(a.inside.total, 110000);
      expect(a.inside.count, 3);
      expect(a.inside.average, closeTo(110000 / 3, 1e-6));
      expect(a.coverage.missing, 1, reason: 'JPY thiếu tỷ giá → không coi 1:1');
      expect(a.noCoord.total, 50000);
      expect(a.noCoord.count, 2, reason: 'không phân bổ theo tên / phỏng đoán');
      expect(a.topCategory!.label, 'Ăn uống');
      expect(a.topCategory!.total, 60000);
      expect(a.hours[12], 50000);
      expect(a.hours[8], 50000);
      expect(a.unknownHour, 10000);
    });

    test('vùng chồng lấn: mỗi ID một lần; phần giao tách riêng', () {
      tx(10000, lat: 21.0300, lng: 105.8000); // chỉ A
      tx(20000, lat: 21.0300, lng: 105.8060); // cả hai
      tx(40000, lat: 21.0300, lng: 105.8120); // chỉ B
      tx(80000, lat: 21.0900, lng: 105.9000); // ngoài
      final a = MapRegion.circle(name: 'A', lat: 21.03, lng: 105.80, radiusM: 700);
      final b = MapRegion.circle(name: 'B', lat: 21.03, lng: 105.812, radiusM: 700);
      final c = compareRegions(engine(), month, a, b);
      expect(c.onlyA.total, 10000);
      expect(c.both.total, 20000);
      expect(c.onlyB.total, 40000);
      expect(c.totalA, 30000);
      expect(c.totalB, 60000);
      expect(c.unionTotal, 70000, reason: 'không đếm trùng phần giao');
      final ids = [...c.onlyA.ids, ...c.onlyB.ids, ...c.both.ids];
      expect(ids.toSet().length, ids.length);
    });

    test('đối chiếu 300.000 ₫ vẫn đúng: trong vùng + ngoài vùng + không toạ độ = báo cáo', () {
      tx(80000, lat: 21.02850, lng: 105.85420, name: 'Quán phở');
      tx(120000, lat: 21.02870, lng: 105.85440, name: 'Quán phở');
      tx(50000, lat: 10.77600, lng: 106.70100, name: 'Cà phê');
      tx(30000, name: 'Chợ');
      tx(20000);
      tx(9000000, type: TxType.income, lat: 21.0285, lng: 105.8542, name: 'Quán phở');
      final acc2 = store.put(E.accounts, {'name': 'Ví 2', 'type': AccType.cash, 'currencyCode': 'VND', 'openingBalance': 0})['id'] as String;
      tx(70000, type: TxType.transfer, to: acc2, lat: 21.0285, lng: 105.8542, name: 'Quán phở');
      store.remove(E.transactions, tx(60000, lat: 21.0285, lng: 105.8542, name: 'Quán phở').id);
      final e = engine();
      final m = SpendMapModel.from(e.locations(month));
      expect(m.pinnedTotal, 250000);
      expect(m.unpinnedTotal, 50000);
      expect(m.total, 300000);
      final r = MapRegion.circle(lat: 21.0286, lng: 105.8543, radiusM: 500);
      final a = analyzeRegion(e, month, r);
      final outside = m.pinnedTotal - a.inside.total;
      expect(a.inside.total, 200000);
      expect(outside, 50000);
      expect(a.inside.total + outside + a.noCoord.total, 300000);
    });
  });

  group('Giải thích biến động', () {
    test('ví dụ plan: 4 × 40.000 → 6 × 45.000 = +110.000 (80.000 do số khoản + 30.000 do bình quân), đúng tới đồng', () {
      for (var i = 0; i < 4; i++) {
        tx(40000, lat: 21.03, lng: 105.8, at: DateTime(2026, 12, 2 + i, 12));
      }
      for (var i = 0; i < 6; i++) {
        tx(45000, lat: 21.03, lng: 105.8, at: DateTime(2026, 12, 9 + i, 12));
      }
      tx(999000, lat: 22.5, lng: 106.0, at: DateTime(2026, 12, 10, 12)); // ngoài vùng
      final q = ReportFilter(kind: PeriodKind.custom, anchor: DateTime(2026, 12, 8), from: DateTime(2026, 12, 8), to: DateTime(2026, 12, 15));
      final x = explainChange(engine(), q, region: MapRegion.circle(lat: 21.03, lng: 105.8, radiusM: 500))!;
      expect(x.kind, ChangeKind.changed);
      expect(x.then.count, 4);
      expect(x.now.count, 6);
      expect(x.delta, 110000);
      expect(x.countEffect, 80000);
      expect(x.averageEffect, 30000);
      expect(x.countEffect! + x.averageEffect!, x.delta);
      expect(x.lengthsDiffer, isFalse);
      expect(x.currentIds, hasLength(6), reason: '"Xem 6 khoản" mở đúng 6 khoản');
      expect(x.previous.from, DateTime(2026, 12, 1));
    });

    test('kỳ trước không có chi → "Mới phát sinh" (không phân rã); kỳ này 0 → giảm hết', () {
      tx(45000, lat: 21.03, lng: 105.8, at: DateTime(2026, 12, 10, 12));
      final x = explainChange(engine(), month)!;
      expect(x.kind, ChangeKind.isNew);
      expect(x.countEffect, isNull);
      expect(x.averageEffect, isNull);
      final y = explainChange(engine(DateTime(2027, 1, 31, 12)), ReportFilter(anchor: DateTime(2027, 1, 15)))!;
      expect(y.kind, ChangeKind.stopped);
      expect(y.delta, -45000);
    });

    test('tháng ngắn: tháng 2 (28 ngày) so với tháng 1 (31 ngày) → ghi rõ hai khoảng ngày', () {
      tx(10000, at: DateTime(2026, 1, 10, 12));
      tx(10000, at: DateTime(2026, 2, 10, 12));
      final x = explainChange(engine(DateTime(2026, 3, 5)), ReportFilter(anchor: DateTime(2026, 2, 10)))!;
      expect(x.daysNow, 28);
      expect(x.daysThen, 31);
      expect(x.lengthsDiffer, isTrue);
      expect(x.delta, 0);
      expect(x.countEffect, 0);
      expect(x.averageEffect, 0);
    });

    test('ngoại tệ: phân rã trên số đã quy đổi; thiếu tỷ giá báo riêng', () {
      store.put(E.exchangeRates, {'fromCode': 'USD', 'toCode': 'VND', 'rate': 25000, 'effectiveDate': '2026-11-01'});
      tx(2, cur: 'USD', at: DateTime(2026, 11, 10, 12));
      tx(3, cur: 'USD', at: DateTime(2026, 12, 10, 12));
      tx(3, cur: 'USD', at: DateTime(2026, 12, 11, 12));
      store.put(E.currencies, {'code': 'JPY', 'name': 'JPY', 'symbol': '¥', 'decimals': 0});
      tx(500, cur: 'JPY', at: DateTime(2026, 12, 12, 12));
      final x = explainChange(engine(DateTime(2027, 1, 2)), month)!;
      expect(x.then.total, 50000);
      expect(x.now.total, 150000);
      expect(x.countEffect, 50000);
      expect(x.averageEffect, 50000);
      expect(x.coverage.missing, 1);
    });
  });

  group('Ngân sách vùng', () {
    test('nhắc một lần ở 80% và 100%; sửa / xoá / đồng bộ cập nhật; tắt nhắc; không cộng đôi định mức chung', () {
      final region = RegionsRepo(store, 'u1').save(MapRegion.circle(name: 'Quanh công ty', lat: 21.03, lng: 105.8, radiusM: 1000));
      final repo = RegionBudgetsRepo(store, 'u1');
      final b = repo.save(RegionBudget(id: 'rb1', regionId: region.id, limit: 1500000, currencyCode: 'VND', categoryIds: {food}));
      store.put(E.budgets, {'name': 'Chung', 'scope': 1, 'period': 3, 'limit': 5000000, 'currencyCode': 'VND', 'warnPercent': 80, 'isActive': true});
      final regions = [region];
      final at = DateTime(2026, 12, 10, 12);
      List<String> save(Map<String, dynamic> data, {Map<String, dynamic>? before}) {
        final after = store.put(E.transactions, data);
        return repo.afterSave(Finance(store), regions, before: before, after: after);
      }

      Map<String, dynamic> d(double amount, {String? id, String? cat, double lat = 21.03}) => {
        'id': ?id,
        'type': TxType.expense,
        'amount': amount,
        'currencyCode': 'VND',
        'accountId': acc,
        'categoryId': cat ?? food,
        'occurredAt': at.toIso8601String(),
        'latitude': lat,
        'longitude': 105.8,
        'location': 'Cơm',
      };

      expect(save(d(1000000)), isEmpty, reason: '67%');
      expect(save(d(900000, cat: cafe)), isEmpty, reason: 'khác danh mục không tính');
      expect(save(d(500000, lat: 22.0)), isEmpty, reason: 'ngoài vùng không tính');
      final n80 = save(d(250000));
      expect(n80, hasLength(1));
      expect(n80.single, contains('83%'));
      final last = d(50000);
      final rec = store.put(E.transactions, last);
      expect(repo.afterSave(Finance(store), regions, after: rec), isEmpty, reason: 'đã nhắc 80% → không nhắc lại');
      // Lưu lại đúng bản đó (retry) → không nhắc
      expect(repo.afterSave(Finance(store), regions, before: rec, after: store.get(E.transactions, rec['id'] as String)), isEmpty);
      final big = save(d(300000));
      expect(big.single, contains('Đã dùng hết'));
      final f = Finance(store);
      final st = RegionBudgetsRepo.status(f, b, region, at);
      expect(st.spent, 1600000);
      expect(st.remaining, -100000);
      // Định mức chung vẫn tính mỗi khoản đúng một lần (không cộng thêm phần ngân sách vùng)
      final general = f.budgets.single;
      expect(f.budgetStatus(general, at).spent, 1000000 + 900000 + 500000 + 250000 + 50000 + 300000);

      // Sửa khoản 300k xuống 100k → dưới 100% → mở lại lần nhắc 100%
      final bigId = store.all(E.transactions).firstWhere((m) => m['amount'] == 300000)['id'] as String;
      final before = Map<String, dynamic>.from(store.get(E.transactions, bigId)!);
      expect(save({'id': bigId, 'amount': 100000}, before: before), isEmpty);
      expect(RegionBudgetsRepo.status(Finance(store), b, region, at).spent, 1400000);
      // Xoá một khoản → cập nhật số đã chi
      final del = Map<String, dynamic>.from(store.get(E.transactions, rec['id'] as String)!);
      store.remove(E.transactions, rec['id'] as String);
      expect(repo.afterSave(Finance(store), regions, before: del, after: store.getAny(E.transactions, rec['id'] as String)), isEmpty);
      expect(RegionBudgetsRepo.status(Finance(store), b, region, at).spent, 1350000);
      // Đồng bộ (khoản từ máy khác) → số liệu đổi ngay, KHÔNG nhắc vì đồng bộ
      store.applyRemote(E.transactions, {...d(200000), 'id': 'remote-1', 'userId': 'u1'});
      expect(RegionBudgetsRepo.status(Finance(store), b, region, at).spent, 1550000);
      // Lưu tiếp trên máy này: đã ≥ 100% từ trước → không nhắc lại vì lần vượt không do lần lưu này
      expect(save(d(10000)), isEmpty);
      // Tắt nhắc
      repo.save(b.copyWith(notify: false));
      store.remove(E.transactions, 'remote-1');
      final b2 = repo.all().single;
      expect(RegionBudgetsRepo.status(Finance(store), b2, region, at).spent, 1360000);
      expect(save(d(200000)), isEmpty, reason: 'đã tắt nhắc');
    });

    test('trước khi lưu: khớp ngân sách theo toạ độ + danh mục; theo tài khoản / khách', () {
      final region = RegionsRepo(store, 'u1').save(MapRegion.circle(lat: 21.03, lng: 105.8, radiusM: 1000));
      RegionBudgetsRepo(store, 'u1').save(RegionBudget(id: 'rb', regionId: region.id, limit: 1500000, currencyCode: 'VND'));
      final f = Finance(store);
      expect(RegionBudgetsRepo(store, 'u1').matching(f, [region], lat: 21.031, lng: 105.8, categoryId: food), hasLength(1));
      expect(RegionBudgetsRepo(store, 'u1').matching(f, [region], lat: null, lng: null, categoryId: food), isEmpty);
      expect(RegionBudgetsRepo(store, 'u2').matching(f, [region], lat: 21.031, lng: 105.8, categoryId: food), isEmpty);
      expect(RegionBudgetsRepo(store, null).all(), isEmpty);
    });
  });

  group('Dọn bản đồ', () {
    test('liệt kê bốn nhóm; xem trước số khoản + tổng; gắn điểm, hoàn tác; không tự đổi gì', () {
      final miss = tx(20000);
      final bad = tx(15000, name: 'Lỗi');
      store.put(E.transactions, {'id': bad.id, 'latitude': 0, 'longitude': 0});
      final a = tx(30000, name: 'Phở Thìn', lat: 21.03, lng: 105.8, at: DateTime(2026, 12, 11, 12));
      final b = tx(40000, name: 'pho thin', at: DateTime(2026, 12, 9, 12));
      final rule = store.put(E.recurringRules, {
        'name': 'Gửi xe',
        'templateJson': '{"type":1,"amount":5000,"currencyCode":"VND","accountId":"$acc","location":"Bãi xe","latitude":21.1,"longitude":105.9}',
        'rRule': 'FREQ=MONTHLY',
        'nextRunAt': '2027-01-01T00:00:00',
      });
      final tpl = Txn(store.put(E.transactions, {...tx(5000, name: 'Bãi xe', lat: 21.1, lng: 105.9).m, 'recurringRuleId': rule['id']}));
      final before = {for (final t in store.all(E.transactions)) t['id']: Map.of(t)};
      final r = buildCleanup(engine(), month);
      expect(r.items[CleanupKind.missing]!.map((i) => i.txn.id), [miss.id]);
      expect(r.items[CleanupKind.suspicious]!.map((i) => i.txn.id), [bad.id]);
      expect(r.items[CleanupKind.duplicateName]!.map((i) => i.txn.id).toSet(), {a.id, b.id});
      expect(r.items[CleanupKind.duplicateName]!.first.knownPoint, (lat: 21.03, lng: 105.8));
      expect(r.items[CleanupKind.template]!.map((i) => i.txn.id), [tpl.id]);
      for (final t in store.all(E.transactions)) {
        expect(t, before[t['id']], reason: 'liệt kê không sửa giao dịch nào');
      }
      final picked = [...r.items[CleanupKind.missing]!, ...r.items[CleanupKind.duplicateName]!.where((i) => i.txn.id == b.id)];
      final pv = cleanupPreview([...picked, picked.first]);
      expect(pv.count, 2);
      expect(pv.total, 60000);
      final res = applyCleanup(store, [for (final i in picked) i.snap], name: 'Phở Thìn', lat: 21.03, lng: 105.8);
      expect(res.applied, 2);
      expect(res.conflicts, isEmpty);
      expect(store.get(E.transactions, miss.id)!['latitude'], 21.03);
      expect(store.get(E.transactions, b.id)!['location'], 'Phở Thìn');
      expect(store.get(E.transactions, b.id)!['amount'], 40000, reason: 'chỉ đổi địa điểm');
      final undo = undoCleanup(store, res);
      expect(undo.applied, 2);
      expect(store.get(E.transactions, miss.id)!['latitude'], isNull);
      expect(store.get(E.transactions, b.id)!['location'], 'pho thin');
    });

    test('chặn ghi đè: khoản vừa được sửa ở máy khác (revision / bản đồng bộ mới) bị bỏ qua, cả khi hoàn tác', () {
      final x = tx(20000), y = tx(25000);
      store.markSynced(E.transactions, x.id);
      store.markSynced(E.transactions, y.id);
      final items = buildCleanup(engine(), month).items[CleanupKind.missing]!;
      expect(items, hasLength(2));
      // Máy khác sửa x (web tăng revision) → kéo về sau khi đã xem trước
      store.applyRemote(E.transactions, {...store.get(E.transactions, x.id)!, 'note': 'sửa ở máy khác', 'revision': 3, 'updatedAt': '2026-12-20T15:00:00Z'});
      final res = applyCleanup(store, [for (final i in items) i.snap], name: 'Chợ', lat: 21.0, lng: 105.0);
      expect(res.conflicts, [x.id]);
      expect(res.applied, 1);
      expect(store.get(E.transactions, x.id)!['location'], isNull, reason: 'không ghi đè bản máy khác vừa sửa');
      // Sau khi gắn (đã đẩy lên), máy khác sửa tiếp y → hoàn tác bỏ qua y
      store.markSynced(E.transactions, y.id);
      store.applyRemote(E.transactions, {...store.get(E.transactions, y.id)!, 'location': 'Tên mới', 'revision': 1, 'updatedAt': '2026-12-20T16:00:00Z'});
      final u = undoCleanup(store, res);
      expect(u.conflicts, [y.id]);
      expect(store.get(E.transactions, y.id)!['location'], 'Tên mới');
      // Khoản đã xoá → không hồi sinh
      final z = tx(9000);
      final snap = buildCleanup(engine(), month).items[CleanupKind.missing]!.firstWhere((i) => i.txn.id == z.id).snap;
      store.remove(E.transactions, z.id);
      expect(applyCleanup(store, [snap], name: 'X').conflicts, [z.id]);
      expect(store.get(E.transactions, z.id), isNull);
    });
  });

  group('Phát lại', () {
    test('tổng luỹ kế ở bước cuối = tổng bản đồ; tăng dần; vùng / theo giờ; khoản không toạ độ chỉ vào tổng', () {
      tx(80000, lat: 21.0285, lng: 105.8542, at: DateTime(2026, 12, 2, 9));
      tx(120000, lat: 21.0287, lng: 105.8544, at: DateTime(2026, 12, 2, 18));
      tx(50000, lat: 10.776, lng: 106.701, at: DateTime(2026, 12, 5, 12));
      tx(30000, name: 'Chợ', at: DateTime(2026, 12, 7, 7));
      tx(20000, at: DateTime(2026, 12, 9, 10));
      final e = engine();
      final total = e.locations(month).total;
      final m = ReplayModel.build(e, month);
      expect(m.steps, 20, reason: '1/12 → hết 20/12 (hôm nay)');
      var prev = -1.0;
      for (var i = 0; i < m.steps; i++) {
        final s = m.through(i);
        expect(s.total, greaterThanOrEqualTo(prev));
        prev = s.total;
      }
      expect(m.through(m.steps - 1).total, total);
      expect(m.through(m.steps - 1).noCoord, 2);
      expect(m.visibleThrough(1).map((v) => v.value), [80000, 120000], reason: 'thứ tự ghi nhận');
      expect(e.locations(month).total, total, reason: 'phát lại không đổi số liệu bản đồ');
      final h = ReplayModel.build(e, month, unit: ReplayUnit.hour, day: DateTime(2026, 12, 2));
      expect(h.steps, 24);
      expect(h.through(9).total, 80000);
      expect(h.through(23).total, 200000);
      final reg = ReplayModel.build(e, month, region: MapRegion.circle(lat: 21.0286, lng: 105.8543, radiusM: 500));
      expect(reg.through(reg.steps - 1).total, 200000);
      expect(m.lastActiveStep, 8);
    });
  });

  group('Nhắc bất thường', () {
    test('> 2 × trung vị của ≥ 5 khoản cùng nơi / danh mục / tiền tệ; biên; đổi ngưỡng; bỏ qua; tắt', () {
      final when = DateTime(2026, 12, 20, 12);
      for (final (i, v) in <double>[40000, 38000, 42000, 40000, 45000].indexed) {
        tx(v, lat: 21.03, lng: 105.8, name: 'Phở', at: DateTime(2026, 12, 1 + i, 12));
      }
      tx(500000, lat: 21.03, lng: 105.8, cat: cafe, at: DateTime(2026, 12, 15)); // khác danh mục
      tx(10, cur: 'USD', lat: 21.03, lng: 105.8, at: DateTime(2026, 12, 15)); // khác tiền tệ
      tx(900000, lat: 21.05, lng: 105.8, at: DateTime(2026, 12, 15)); // khác nơi (~2 km)
      final txns = Finance(store).transactions;
      List<Txn> samples({double? lat = 21.03, String? name}) =>
          comparableSamples(txns, currency: 'VND', categoryId: food, lat: lat, lng: lat == null ? null : 105.8, name: name, at: when);
      final s = samples();
      expect(s, hasLength(5));
      const on = AnomalySettings();
      expect(anomalyHint(s, 80000, on), isNull, reason: 'đúng 2 × trung vị 40.000 → chưa vượt');
      final h = anomalyHint(s, 80001, on)!;
      expect(h.median, 40000);
      expect(h.samples, 5);
      expect(anomalyHint(s.take(4).toList(), 1e9, on), isNull, reason: 'dưới 5 mẫu');
      expect(anomalyHint(s, 100000, on.copyWith(factor: 3)), isNull);
      expect(anomalyHint(s, 130000, on.copyWith(factor: 3)), isNotNull);
      expect(anomalyHint(s, 1e9, on.copyWith(enabled: false)), isNull);
      expect(samples(lat: null, name: 'Phở'), isEmpty, reason: 'khoản không toạ độ không so với khoản có toạ độ');
      // Lưu theo chủ sở hữu, bỏ qua từng khoản
      on.copyWith(factor: 3).dismiss('t1').save(store, 'u1');
      expect(AnomalySettings.of(store, 'u1').factor, 3);
      expect(AnomalySettings.of(store, 'u1').dismissed, ['t1']);
      expect(AnomalySettings.of(store, 'u2').factor, AnomalySettings.defaultFactor);
      expect(AnomalySettings.of(store, null).enabled, isTrue);
    });
  });
}
