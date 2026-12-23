// Bản đồ chi tiêu — phần số liệu (plan §8): đối chiếu tổng 300.000 ₫, > 6 nhóm, toạ độ thiếu / lỗi / (0,0) / ngoài Web Mercator,
// ngoại tệ thiếu tỷ giá, cùng tên khác khu vực, gộp theo zoom không đổi tổng, đổi tài khoản, benchmark 1.000 / 10.000 bản ghi.
// Dữ liệu giả hoàn toàn (không dùng dữ liệu cá nhân thật), không gọi mạng / GPS / OSM.
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:hive_ce/hive.dart';
import 'package:lht_money/data/local_store.dart';
import 'package:lht_money/data/logic.dart';
import 'package:lht_money/data/map/spend_map.dart';
import 'package:lht_money/data/models.dart';
import 'package:lht_money/data/report/report_config.dart';
import 'package:lht_money/data/report/report_engine.dart';

void main() {
  late LocalStore store;
  late String acc, food;
  final asOf = DateTime(2026, 12, 20, 10);

  setUp(() async {
    final dir = await Directory.systemTemp.createTemp('lht_spend_map');
    Hive.init(dir.path);
    store = LocalStore();
    await store.initForTest(filesDir: '${dir.path}/f');
    store.put(E.appSettings, {'baseCurrencyCode': 'VND', 'financeMonthStartDay': 1});
    store.put(E.currencies, {'code': 'VND', 'name': 'VND', 'symbol': '₫', 'decimals': 0, 'isBase': true});
    store.put(E.currencies, {'code': 'USD', 'name': 'USD', 'symbol': r'$', 'decimals': 2});
    store.put(E.currencies, {'code': 'JPY', 'name': 'JPY', 'symbol': '¥', 'decimals': 0});
    acc = store.put(E.accounts, {'name': 'Ví', 'type': AccType.cash, 'currencyCode': 'VND', 'openingBalance': 0, 'includeInTotal': true})['id'] as String;
    food = store.put(E.categories, {'name': 'Ăn uống', 'type': TxType.expense})['id'] as String;
    ReportEngine.clearCache();
  });
  tearDown(() => Hive.close());

  String tx(double amount, {int type = TxType.expense, Object? lat, Object? lng, String? name, String cur = 'VND', int day = 10, String? to}) =>
      store.put(E.transactions, {
            'type': type,
            'amount': amount,
            'currencyCode': cur,
            'accountId': acc,
            'toAccountId': to,
            'categoryId': type == TxType.transfer ? null : food,
            'occurredAt': DateTime(2026, 12, day, 12).toIso8601String(),
            'location': name,
            'latitude': lat,
            'longitude': lng,
          })['id']
          as String;

  ReportEngine engine({String owner = 'u1'}) => ReportEngine(Finance(store), asOf: asOf, owner: owner);
  final q = ReportFilter(anchor: asOf);
  SpendMapModel model({String owner = 'u1'}) => SpendMapModel.from(engine(owner: owner).locations(q));

  test('đối chiếu 300.000 ₫: hai ghim 200k + 50k, chưa ghim 50k; thu / chuyển khoản / đã xoá không cộng', () {
    // 80k và 120k cách nhau ~30 m (cùng nhóm 100 m); 50k ở xa; 30k chỉ có tên; 20k chưa có vị trí.
    tx(80000, lat: 21.02850, lng: 105.85420, name: 'Quán phở');
    tx(120000, lat: 21.02870, lng: 105.85440, name: 'Quán phở');
    tx(50000, lat: 10.77600, lng: 106.70100, name: 'Cà phê');
    tx(30000, name: 'Chợ');
    tx(20000);
    tx(5000000, type: TxType.income, lat: 21.0285, lng: 105.8542, name: 'Lương');
    final acc2 = store.put(E.accounts, {'name': 'NH', 'type': AccType.bank, 'currencyCode': 'VND', 'openingBalance': 0})['id'] as String;
    tx(1000000, type: TxType.transfer, to: acc2, lat: 21.0285, lng: 105.8542);
    store.remove(E.transactions, tx(999000, lat: 21.0285, lng: 105.8542, name: 'Đã xoá'));

    final m = model();
    expect(m.pins.map((g) => g.total).toList(), [200000, 50000]);
    expect(m.pins.first.count, 2);
    expect(m.pinnedTotal, 250000);
    expect(m.unpinnedTotal, 50000);
    expect(m.total, 300000);
    expect(m.pinnedTotal + m.unpinnedTotal, m.total);
    expect(m.nameOnly.single.total, 30000);
    expect(m.unlocated.total, 20000);
    expect(m.partial, isTrue);
    // Khớp tổng chi của báo cáo
    expect(engine().summary(q).current.expense, 300000);
    // Mỗi giao dịch thuộc đúng một nhóm
    final ids = [
      for (final g in [...m.report.groups, m.unlocated]) ...g.txnIds,
    ];
    expect(ids.length, ids.toSet().length);
    expect(ids.length, 5);
  });

  test('> 6 nhóm: không mất nhóm thứ 7 trở đi, không cắt take(6)', () {
    for (var i = 0; i < 9; i++) {
      tx(10000.0 * (i + 1), lat: 21.0 + i * 0.01, lng: 105.8, name: 'Điểm $i');
    }
    final m = model();
    expect(m.pins.length, 9);
    expect(m.pinnedTotal, 450000);
    expect(m.total, 450000);
  });

  test('toạ độ thiếu / chuỗi lỗi / ngoài phạm vi / (0,0) không thành ghim giả, không thành 0', () {
    tx(10000, lat: 'abc', lng: 105.8, name: 'Chuỗi lỗi'); // có tên → chỉ có tên
    tx(11000, lat: 95, lng: 105.8); // ngoài phạm vi, không tên → chưa có vị trí
    tx(12000, lat: 21, lng: 200);
    tx(13000, lat: 0, lng: 0); // (0,0) mặc định lỗi
    tx(14000, lat: 21.0, lng: null, name: 'Thiếu một trục');
    tx(15000, lat: 0, lng: 105.0); // một trục bằng 0 vẫn hợp lệ
    tx(16000, lat: 89.5, lng: 10.0, name: 'Gần cực'); // hợp lệ nhưng ngoài Web Mercator
    tx(17000, lat: '21.5', lng: '105.5'); // chuỗi số hợp lệ
    final m = model();
    expect(m.pins.map((g) => g.total).toSet(), {15000, 17000});
    expect(m.offMap.single.total, 16000);
    expect(m.nameOnly.map((g) => g.total).toSet(), {10000, 14000});
    expect(m.unlocated.total, 11000 + 12000 + 13000);
    expect(m.report.invalidCoords, 5);
    expect(m.pinnedTotal + m.unpinnedTotal, m.total);
    for (final g in m.pins) {
      expect(g.lat == 0 && g.lng == 0, isFalse);
    }
  });

  test('normalizeCoord: NaN / vô cực / null / chuỗi', () {
    expect(normalizeCoord(null, null).issue, CoordIssue.missing);
    expect(normalizeCoord(double.nan, 1).issue, CoordIssue.invalid);
    expect(normalizeCoord(1, double.infinity).issue, CoordIssue.invalid);
    expect(normalizeCoord(1, null).issue, CoordIssue.invalid);
    expect(normalizeCoord('', '').issue, CoordIssue.missing);
    expect(normalizeCoord(0.0, 0.0).issue, CoordIssue.nullIsland);
    expect(normalizeCoord(-90, -180).issue, CoordIssue.ok);
    expect(normalizeCoord(' 21.1 ', '105').lat, 21.1);
  });

  test('ngoại tệ: có tỷ giá thì quy đổi, thiếu tỷ giá thì loại và báo rõ (coverage)', () {
    store.put(E.exchangeRates, {'fromCode': 'USD', 'toCode': 'VND', 'rate': 25000, 'effectiveDate': '2026-12-01'});
    tx(2, cur: 'USD', lat: 21.03, lng: 105.85, name: 'Sân bay');
    tx(500, cur: 'JPY', lat: 21.03, lng: 105.85, name: 'Sân bay');
    final m = model();
    expect(m.total, 50000);
    expect(m.pinnedTotal, 50000);
    expect(m.coverage.missing, 1);
    expect(m.coverage.unconverted['JPY'], 500);
  });

  test('cùng tên khác khu vực → hai ghim riêng; gần nhau khác tên → một nhóm 100 m', () {
    tx(10000, lat: 21.0285, lng: 105.8542, name: 'Highlands');
    tx(20000, lat: 10.7760, lng: 106.7010, name: 'Highlands');
    tx(30000, lat: 10.77605, lng: 106.70105, name: 'Quán khác');
    final m = model();
    expect(m.pins.length, 2);
    expect(m.pins.map((g) => g.total).toSet(), {10000, 50000});
  });

  test('gộp theo zoom chỉ là hiển thị: Σ cụm = Σ ghim ở mọi zoom, mỗi nhóm thuộc đúng một cụm', () {
    for (var i = 0; i < 40; i++) {
      tx(1000.0 + i, lat: 21.0 + (i % 8) * 0.003, lng: 105.8 + (i ~/ 8) * 0.004, name: 'P$i');
    }
    final m = model();
    for (var z = 2; z <= 18; z++) {
      final cs = clusterPins(m.pins, z);
      expect(cs.fold(0.0, (s, c) => s + c.total), closeTo(m.pinnedTotal, 1e-6), reason: 'zoom $z');
      final keys = [for (final c in cs) ...c.groups.map((g) => g.key)];
      expect(keys.length, m.pins.length);
      expect(keys.toSet().length, m.pins.length);
    }
    expect(clusterPins(m.pins, 3).length, lessThan(clusterPins(m.pins, 17).length));
  });

  test('cụm trùng toạ độ không tách được ở zoom tối đa', () {
    final a = LocationGroup('a', 'A')
      ..lat = 21
      ..lng = 105;
    final b = LocationGroup('b', 'B')
      ..lat = 21.00001
      ..lng = 105.00001;
    expect(MapCluster([a, b]).inseparableAt(18), isTrue);
    final c = LocationGroup('c', 'C')
      ..lat = 21.01
      ..lng = 105;
    expect(MapCluster([a, c]).inseparableAt(18), isFalse);
  });

  test('màu ghim theo ngưỡng VND, tiền khác dùng màu theme; nhãn rút gọn và ẩn tiền', () {
    expect(pinTier(85000, 'VND'), PinTier.low);
    expect(pinTier(100000, 'VND'), PinTier.mid);
    expect(pinTier(999999, 'VND'), PinTier.high);
    expect(pinTier(1000000, 'VND'), PinTier.top);
    expect(pinTier(5, 'USD'), PinTier.neutral);
    expect(pinLabel(85000, hide: false), '85k');
    expect(pinLabel(1200000, hide: false), '1.2tr');
    expect(pinLabel(85000, hide: true), '•••');
  });

  test('lớp nhiệt: cường độ tương đối theo tổng chi, 0–1', () {
    tx(100000, lat: 21, lng: 105, name: 'A');
    tx(25000, lat: 22, lng: 106, name: 'B');
    final h = heatPoints(model().pins);
    expect(h.map((p) => p.weight).toList(), [1.0, 0.5]);
  });

  test('địa điểm đã lưu: không phân biệt hoa thường, toạ độ gần nhất hợp lệ, tìm bỏ dấu', () {
    tx(1000, name: 'Phở Thìn', lat: 21.01, lng: 105.85, day: 1);
    tx(1000, name: 'phở thìn', lat: 'x', lng: 'y', day: 5);
    tx(1000, name: 'Bún chả', day: 3);
    final places = savedPlaces(Finance(store).transactions);
    expect(places.length, 2);
    final pho = places.firstWhere((p) => p.name.toLowerCase() == 'phở thìn');
    expect(pho.count, 2);
    expect(pho.lat, 21.01);
    expect(searchPlaces(places, 'pho thin').single.name, 'phở thìn');
    expect(places.firstWhere((p) => p.name == 'Bún chả').hasCoord, isFalse);
  });

  test('đổi tài khoản: kết quả theo người dùng mới, không dùng lại kết quả nhớ của người trước', () {
    tx(70000, lat: 21, lng: 105, name: 'Của U1');
    expect(model(owner: 'u1').pinnedTotal, 70000);
    // Đăng xuất / đăng nhập tài khoản khác: dữ liệu máy bị thay (mô phỏng bằng xoá cứng + dữ liệu mới).
    for (final t in store.all(E.transactions).toList()) {
      store.remove(E.transactions, t['id'] as String);
    }
    tx(10000, lat: 10, lng: 106, name: 'Của U2');
    final m2 = model(owner: 'u2');
    expect(m2.pins.single.label, 'Của U2');
    expect(m2.total, 10000);
  });

  test('lối tắt Tổng quan: mặc định ẩn, kể cả với bố cục đã lưu trước khi có khối; bật được qua tuỳ chỉnh', () {
    expect(ReportConfig({}).visible('spendmap'), isFalse);
    final saved = ReportConfig({
      'order': [for (final b in ReportBlocks.all.where((b) => b.id != 'spendmap')) b.id],
      'hidden': <String>[],
    });
    expect(saved.visible('spendmap'), isFalse, reason: 'bố cục cũ chưa từng thấy khối này');
    final on = saved.withLayout(hidden: {...saved.hidden}..remove('spendmap'));
    expect(on.visible('spendmap'), isTrue);
    expect(on.visible('kpi'), isTrue);
    final off = on.withLayout(hidden: {...on.hidden, 'spendmap'});
    expect(off.visible('spendmap'), isFalse);
  });

  test('benchmark gom nhóm 1.000 và 10.000 bản ghi giả (không gọi OSM)', () {
    for (final n in [1000, 10000]) {
      ReportEngine.clearCache();
      for (final t in store.all(E.transactions).toList()) {
        store.remove(E.transactions, t['id'] as String, notify: false);
      }
      // ~300 điểm quen + rải ngẫu nhiên tất định trong khu vực đô thị
      for (var i = 0; i < n; i++) {
        final spot = i % 300;
        store.put(E.transactions, {
          'type': TxType.expense,
          'amount': 10000 + (i % 50) * 1000,
          'currencyCode': 'VND',
          'accountId': acc,
          'categoryId': food,
          'occurredAt': DateTime(2026, 12, 1 + i % 19, 8 + i % 12).toIso8601String(),
          'location': i % 10 == 0 ? null : 'Điểm $spot',
          'latitude': i % 7 == 0 ? null : 21.0 + (spot % 20) * 0.004 + (i % 3) * 0.00005,
          'longitude': i % 7 == 0 ? null : 105.8 + (spot ~/ 20) * 0.004,
        }, notify: false);
      }
      store.commit();
      final sw = Stopwatch()..start();
      final m = model();
      final tGroup = sw.elapsedMilliseconds;
      sw.reset();
      var clusters = 0;
      for (var z = 2; z <= 18; z++) {
        clusters += clusterPins(m.pins, z).length;
      }
      final tCluster = sw.elapsedMilliseconds;
      sw.reset();
      model(); // lần hai: kết quả nhớ theo phiên bản dữ liệu
      final tMemo = sw.elapsedMilliseconds;
      // ignore: avoid_print
      print('BENCH $n bản ghi: gom nhóm ${tGroup}ms (${m.pins.length} ghim), gộp 17 mức zoom ${tCluster}ms ($clusters cụm), đọc lại ${tMemo}ms');
      expect(m.pinnedTotal + m.unpinnedTotal, closeTo(m.total, 1e-6));
      expect(tGroup, lessThan(n == 1000 ? 2000 : 15000));
      expect(tMemo, lessThan(50));
    }
  });
}
