// Map V3 — giao diện (plan §4): vùng quanh ghim + lưu vùng + ngân sách vùng, vẽ đa giác (tự cắt bị từ chối, hoàn tác, đóng; chạm
// ghim khi vẽ không mở giao dịch), số còn lại trước khi lưu + nhắc 80% một lần + nhắc bất thường (Bỏ qua), dọn bản đồ (xem trước,
// xác nhận, hoàn tác), phát lại (tổng không đổi, không tải thêm tile khi phát, nét "Thứ tự ghi nhận"), giải thích biến động
// (110.000 ₫ = 80.000 + 30.000, "Xem 6 khoản"), ẩn tiền, đổi tài khoản, màn 320 dp chữ lớn theme tối.
// Tile, GPS đều giả lập — không gọi OSM / dịch vụ vị trí thật; dữ liệu giả hoàn toàn.
import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hive_ce/hive.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'package:lht_money/core/theme.dart';
import 'package:lht_money/data/local_store.dart';
import 'package:lht_money/data/location.dart';
import 'package:lht_money/data/map/anomaly_hint.dart';
import 'package:lht_money/data/map/favorite_places.dart';
import 'package:lht_money/data/map/map_tiles.dart';
import 'package:lht_money/data/map/region_budget.dart';
import 'package:lht_money/data/map/regions.dart';
import 'package:lht_money/data/report/report_engine.dart';
import 'package:lht_money/features/map/map_base.dart';
import 'package:lht_money/features/map/spend_map_page.dart';
import 'package:lht_money/features/registry.dart';
import 'package:lht_money/features/transactions.dart';
import 'package:lht_money/providers.dart';

final png = base64Decode('iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mNkYPhfDwAChwGA60e6kgAAAABJRU5ErkJggg==');

void main() {
  late LocalStore store;
  late Directory dir;
  late String acc, food;
  final now = DateTime.now();
  final day = DateTime(now.year, now.month, now.day, 9);
  final today = DateTime(now.year, now.month, now.day);
  final tileRequests = <http.BaseRequest>[];
  final gpsCalls = <String>[];

  const shopA = (lat: 21.03000, lng: 105.80000);

  setUpAll(() async {
    await initializeDateFormatting('vi');
    dir = await Directory.systemTemp.createTemp('lht_map_v3_ui');
    Hive.init(dir.path);
  });

  setUp(() async {
    store = LocalStore();
    await store.initForTest(filesDir: '${dir.path}/f');
    store.setMeta('user', null);
    services = Services.forTest(store);
    ReportEngine.clearCache();
    for (final t in store.all(E.transactions).toList()) {
      store.remove(E.transactions, t['id'] as String, notify: false);
    }
    for (final k in ['guest', 'u2']) {
      for (final key in [
        FavoritePlacesRepo.keyOf(k),
        RegionsRepo.keyOf(k),
        RegionBudgetsRepo.keyOf(k),
        RegionBudgetsRepo.firedKeyOf(k),
        AnomalySettings.keyOf(k),
      ]) {
        store.setMeta(key, null);
      }
    }
    store.setMeta(MapTileConfig.metaKey, null);
    store.setMeta('txAutoLocation', 'off');
    store.setMeta('txLocAsked', '1');
    store.setMeta('homeLayout', null);
    if (store.all(E.accounts).isEmpty) {
      store.put(E.appSettings, {'id': 's', 'baseCurrencyCode': 'VND', 'financeMonthStartDay': 1, 'firstDayOfWeek': 1});
      store.put(E.currencies, {'code': 'VND', 'name': 'VND', 'symbol': '₫', 'decimals': 0, 'symbolPosition': 1, 'isBase': true});
      final cash = store.put(E.accounts, {'name': 'Ví thử', 'type': 1, 'currencyCode': 'VND', 'openingBalance': 0, 'includeInTotal': true})['id'];
      store.put(E.appSettings, {'id': 's', 'defaultAccountId': cash});
      store.put(E.categories, {'name': 'Ăn uống', 'type': 1, 'icon': 'restaurant', 'color': '#E5484D'});
    }
    HomeLayout.of(store).copyWith(hideMoney: false).save(store);
    acc = store.all(E.accounts).first['id'] as String;
    food = store.all(E.categories).firstWhere((c) => c['name'] == 'Ăn uống')['id'] as String;
    store.commit();

    tileRequests.clear();
    TileClient.debugShared = TileClient(
      inner: MockClient((r) async {
        tileRequests.add(r);
        return http.Response.bytes(png, 200, headers: {'content-type': 'image/png'});
      }),
    );
    MapTiles.providerFactory = () =>
        NetworkTileProvider(httpClient: TileClient.shared, silenceExceptions: true, cachingProvider: const DisabledMapCachingProvider());
    gpsCalls.clear();
    debugSilentLocation = null;
    for (final ch in ['flutter.baseflow.com/geolocator', 'flutter.baseflow.com/geolocator_android']) {
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(MethodChannel(ch), (call) async {
        gpsCalls.add(call.method);
        return null;
      });
    }
  });

  tearDown(() {
    TileClient.debugShared = null;
    MapTiles.reset();
  });

  String tx(double amount, {double? lat, double? lng, String? name, DateTime? at}) =>
      store.put(E.transactions, {
            'type': 1,
            'amount': amount,
            'currencyCode': 'VND',
            'accountId': acc,
            'categoryId': food,
            'categoryName': 'Ăn uống',
            'occurredAt': (at ?? day).toIso8601String(),
            'location': name,
            'latitude': lat,
            'longitude': lng,
          }, notify: false)['id']
          as String;

  /// Mốc plan §8: 80k + 120k cùng nhóm, 50k ở xa, 30k chỉ có tên, 20k chưa có vị trí.
  void fixture300() {
    tx(80000, lat: 21.02850, lng: 105.85420, name: 'Quán phở', at: day);
    tx(120000, lat: 21.02870, lng: 105.85440, name: 'Quán phở', at: day.add(const Duration(minutes: 30)));
    tx(50000, lat: 10.77600, lng: 106.70100, name: 'Cà phê', at: day.add(const Duration(hours: 1)));
    tx(30000, name: 'Chợ', at: day.add(const Duration(hours: 2)));
    tx(20000, at: day.add(const Duration(hours: 3)));
    store.commit();
  }

  Widget app(Widget home, {double textScale = 1, Brightness b = Brightness.light}) => ProviderScope(
    child: MaterialApp(
      theme: buildTheme(b, AppColors.seeds.first),
      locale: const Locale('vi'),
      supportedLocales: const [Locale('vi')],
      localizationsDelegates: const [GlobalMaterialLocalizations.delegate, GlobalWidgetsLocalizations.delegate, GlobalCupertinoLocalizations.delegate],
      builder: (c, child) => MediaQuery(
        data: MediaQuery.of(c).copyWith(textScaler: TextScaler.linear(textScale)),
        child: child!,
      ),
      home: home,
    ),
  );

  Future<void> frames(WidgetTester t, [int n = 40]) async {
    for (var i = 0; i < n; i++) {
      await t.pump(const Duration(milliseconds: 16));
    }
  }

  void setSize(WidgetTester t, [double w = 390, double h = 844]) {
    t.view.physicalSize = Size(w * 3, h * 3);
    t.view.devicePixelRatio = 3;
    addTearDown(t.view.reset);
  }

  SpendMapPage page({bool hide = false, ReportFilter? filter}) => SpendMapPage(
    filter: filter ?? ReportFilter(anchor: now),
    hide: hide,
  );

  Future<void> menu(WidgetTester t, String item) async {
    await t.tap(find.byTooltip('Tuỳ chọn bản đồ'));
    await frames(t, 20);
    await t.tap(find.text(item));
    await frames(t, 40);
  }

  String textOf(WidgetTester t, Key k) {
    final w = t.widget(find.byKey(k));
    return w is Text ? (w.data ?? w.textSpan!.toPlainText()) : '';
  }

  testWidgets('quanh ghim 500 m → bảng vùng; lưu vùng (khách: chỉ trên máy); đặt ngân sách; ẩn tiền; đổi tài khoản bỏ vùng', (t) async {
    setSize(t);
    fixture300();
    await t.pumpWidget(app(page()));
    await frames(t, 60);
    await t.tap(find.text('200k'));
    await frames(t, 30);
    await t.tap(find.byKey(const ValueKey('detail-region')));
    await frames(t, 30);
    await t.tap(find.byKey(const ValueKey('radius-500')));
    await frames(t, 60);
    expect(find.byKey(const ValueKey('region-chip')), findsOneWidget);
    expect(find.byKey(const ValueKey('map-region')), findsOneWidget);
    expect(textOf(t, const ValueKey('region-total')), '200.000 ₫');
    final pinned = t.widget<Text>(find.byKey(const ValueKey('map-pinned-total'))).textSpan!.toPlainText();
    expect(pinned, 'Trong vùng 200.000 ₫ · 2 khoản');
    expect(find.textContaining('Chưa có toạ độ 50.000 ₫ · 2 khoản'), findsOneWidget, reason: 'khoản không toạ độ ở mục riêng');
    expect(find.text('50k'), findsNothing, reason: 'ghim ngoài vùng bị lọc trước khi gom cụm');

    await t.ensureVisible(find.byKey(const ValueKey('region-save')));
    await frames(t, 10);
    await t.tap(find.byKey(const ValueKey('region-save')));
    await frames(t, 30);
    await t.enterText(find.byKey(const ValueKey('region-name')), 'Quanh công ty');
    await t.tap(find.byKey(const ValueKey('region-name-save')));
    await frames(t, 40);
    final saved = RegionsRepo(store, null).all().single;
    expect(saved.name, 'Quanh công ty');
    expect(RegionsRepo(store, 'u2').all(), isEmpty);

    await t.ensureVisible(find.byKey(const ValueKey('region-budget-edit')));
    await frames(t, 10);
    await t.tap(find.byKey(const ValueKey('region-budget-edit')));
    await frames(t, 40);
    expect(find.textContaining('không cộng thêm vào định mức chung'), findsOneWidget);
    await t.enterText(find.byKey(const ValueKey('rb-amount')), '1500000');
    await t.tap(find.byKey(const ValueKey('rb-save')));
    await frames(t, 40);
    final b = RegionBudgetsRepo(store, null).all().single;
    expect(b.limit, 1500000);
    expect(b.regionId, saved.id);
    expect(store.all(E.budgets), isEmpty, reason: 'không tạo định mức chung');
    await t.ensureVisible(find.byKey(const ValueKey('region-budget-left'), skipOffstage: false));
    await frames(t, 10);
    expect(textOf(t, const ValueKey('region-budget-left')), contains('còn 1.300.000'));

    await t.tap(find.byTooltip('Ẩn số tiền'));
    await frames(t, 30);
    await t.ensureVisible(find.byKey(const ValueKey('region-total'), skipOffstage: false));
    await frames(t, 10);
    expect(textOf(t, const ValueKey('region-total')), '••••••');
    expect(find.textContaining('200.000'), findsNothing);

    services.session.updateUser({'id': 'u2', 'userName': 'u2'});
    await frames(t, 40);
    expect(find.byKey(const ValueKey('region-chip')), findsNothing, reason: 'vùng của hồ sơ cũ không mang sang tài khoản mới');
    expect(find.byKey(const ValueKey('map-region')), findsNothing);
    services.session.updateUser({'id': '', 'userName': ''});
    expect(gpsCalls, isEmpty);
    for (final r in tileRequests) {
      expect(r.url.query, isEmpty, reason: 'không gửi gì về vùng / giao dịch tới máy chủ tile');
    }
  });

  testWidgets('vẽ đa giác: tự cắt bị từ chối (giữ chế độ vẽ), hoàn tác, đóng vùng; chạm ghim khi vẽ không mở giao dịch', (t) async {
    setSize(t);
    tx(80000, lat: shopA.lat, lng: shopA.lng, name: 'Quán A');
    tx(50000, lat: shopA.lat + 0.002, lng: shopA.lng, name: 'Quán B');
    store.commit();
    await t.pumpWidget(app(page()));
    await frames(t, 60);
    // Toạ độ ghim = đáy giữa của ghim (ghim vẽ phía trên điểm).
    final pinA = t.getRect(find.ancestor(of: find.text('80k'), matching: find.byType(Column)).first).bottomCenter;
    await menu(t, 'Phân tích vùng…');
    await t.tap(find.byKey(const ValueKey('region-draw')));
    await frames(t, 40);
    expect(find.byKey(const ValueKey('draw-toolbar')), findsOneWidget);
    const d = 35.0;
    final tl = pinA + const Offset(-d, -d), tr = pinA + const Offset(d, -d), br = pinA + const Offset(d, d), bl = pinA + const Offset(-d, d);
    // Chạm vào ghim "50k" lúc đang vẽ: chỉ thêm đỉnh, không mở bảng / form
    await t.tapAt(t.getCenter(find.text('50k')));
    await frames(t, 20);
    expect(find.byKey(const ValueKey('map-detail')), findsNothing);
    expect(find.byType(TransactionEditPage), findsNothing);
    expect(find.byKey(const ValueKey('draw-pt:0')), findsOneWidget);
    await t.tap(find.byKey(const ValueKey('draw-undo')));
    await frames(t, 10);
    expect(find.byKey(const ValueKey('draw-pt:0')), findsNothing);
    // Nơ bướm → từ chối
    for (final p in [tl, br, tr, bl]) {
      await t.tapAt(p);
      await frames(t, 10);
    }
    await t.tap(find.byKey(const ValueKey('draw-close')));
    await frames(t, 20);
    expect(find.textContaining('Vùng tự cắt nhau'), findsOneWidget);
    expect(find.byKey(const ValueKey('draw-toolbar')), findsOneWidget, reason: 'vẫn ở chế độ vẽ');
    for (var i = 0; i < 3; i++) {
      await t.tap(find.byKey(const ValueKey('draw-undo')));
      await frames(t, 5);
    }
    for (final p in [tr, br, bl]) {
      await t.tapAt(p);
      await frames(t, 10);
    }
    await t.tap(find.byKey(const ValueKey('draw-close')));
    await frames(t, 60);
    expect(find.byKey(const ValueKey('draw-toolbar')), findsNothing);
    expect(find.byKey(const ValueKey('map-region')), findsOneWidget);
    expect(textOf(t, const ValueKey('region-total')), '80.000 ₫', reason: 'chỉ khoản có toạ độ trong vùng');
    expect(find.byKey(const ValueKey('region-edit')), findsOneWidget, reason: 'đa giác sửa được');
    expect(find.byType(PolygonLayer), findsOneWidget);
    expect(store.all(E.transactions), hasLength(2), reason: 'chế độ vẽ không tạo giao dịch');
  });

  testWidgets('form: ngân sách vùng còn lại trước khi lưu; nhắc 80% sau khi lưu một lần; nhắc bất thường có "Bỏ qua"', (t) async {
    setSize(t);
    final region = RegionsRepo(store, null).save(MapRegion.circle(name: 'Quanh công ty', lat: shopA.lat, lng: shopA.lng, radiusM: 1000));
    RegionBudgetsRepo(store, null).save(RegionBudget(id: 'rb', regionId: region.id, limit: 2000000, currencyCode: 'VND', categoryIds: {food}));
    tx(1000000, lat: shopA.lat, lng: shopA.lng, name: 'Cơm', at: day);
    for (var i = 1; i <= 5; i++) {
      // Mẫu so sánh: 5 khoản 40.000 ₫ cùng nơi / danh mục / tiền tệ những ngày trước (có thể sang tháng trước).
      tx(
        40000,
        lat: shopA.lat,
        lng: shopA.lng,
        name: 'Cơm',
        at: day.subtract(Duration(days: i)),
      );
    }
    store.commit();
    await t.pumpWidget(app(page()));
    await frames(t, 60);
    await t.tap(find.textContaining(RegExp(r'^1(\.\d)?tr$')).first);
    await frames(t, 30);
    await t.tap(find.byKey(const ValueKey('quick-other')));
    await frames(t, 60);
    final form = find.byType(TransactionEditPage);
    expect(form, findsOneWidget);
    await t.enterText(find.descendant(of: form, matching: find.byType(TextField)).first, '650000');
    await frames(t, 30);
    final spentBefore = store
        .all(E.transactions)
        .where((m) => DateTime.parse(m['occurredAt'] as String).month == now.month && DateTime.parse(m['occurredAt'] as String).year == now.year)
        .fold<double>(0, (s, m) => s + (m['amount'] as num));
    final left = 2000000 - spentBefore;
    String vnd(num v) => '${v.toInt().toString().replaceAllMapped(RegExp(r'\B(?=(\d{3})+(?!\d))'), (_) => '.')} ₫';
    final rb = find.byKey(const ValueKey('form-rb:rb'));
    expect(rb, findsOneWidget);
    final rbText = t.widget<Text>(find.descendant(of: rb, matching: find.byType(Text))).data!;
    expect(rbText, contains('còn ${vnd(left)} tháng này'));
    expect(rbText, contains('sau khoản này còn ${vnd(left - 650000)}'));
    expect(find.byKey(const ValueKey('form-anomaly')), findsOneWidget);
    expect(find.textContaining('không phải cảnh báo gian lận'), findsOneWidget);
    await t.ensureVisible(find.byKey(const ValueKey('anomaly-dismiss')));
    await frames(t, 10);
    await t.tap(find.byKey(const ValueKey('anomaly-dismiss')));
    await frames(t, 30);
    expect(find.byKey(const ValueKey('form-anomaly')), findsNothing);
    expect(AnomalySettings.of(store, null).dismissed, hasLength(1));
    await t.tap(find.descendant(of: form, matching: find.byIcon(Icons.check_rounded)).last, warnIfMissed: false);
    await frames(t, 90);
    final pct = ((spentBefore + 650000) / 2000000 * 100).floor();
    expect(find.textContaining('đã dùng $pct%'), findsOneWidget, reason: 'vượt 80% bởi chính lần lưu này (1,0–1,2 triệu + 650.000)');
    expect(store.meta(RegionBudgetsRepo.firedKeyOf('guest')), contains('|80'));
    expect(store.all(E.budgets), isEmpty);
  });

  testWidgets('dọn bản đồ: chọn → xem trước số khoản + tổng → gắn điểm sau xác nhận → hoàn tác', (t) async {
    setSize(t);
    tx(80000, lat: shopA.lat, lng: shopA.lng, name: 'Quán A');
    final miss = tx(20000);
    final fav = FavoritePlacesRepo(store, null).create(name: 'Chợ', lat: 21.04, lng: 105.81);
    store.commit();
    await t.pumpWidget(app(page()));
    await frames(t, 60);
    await menu(t, 'Dọn bản đồ');
    expect(find.byKey(const ValueKey('cleanup-sheet')), findsOneWidget);
    expect(store.get(E.transactions, miss)!['latitude'], isNull, reason: 'mở danh sách không sửa gì');
    await t.tap(find.byKey(const ValueKey('cleanup-all')));
    await frames(t, 10);
    expect(textOf(t, const ValueKey('cleanup-preview')), 'Đã chọn 1 khoản · 20.000 ₫');
    await t.tap(find.byKey(const ValueKey('cleanup-attach')));
    await frames(t, 40);
    await t.tap(find.byKey(ValueKey('cleanup-fav:${fav.id}')));
    await frames(t, 40);
    expect(find.textContaining('cho 1 khoản?'), findsOneWidget);
    expect(store.get(E.transactions, miss)!['latitude'], isNull, reason: 'chưa xác nhận → chưa ghi');
    await t.tap(find.text('Xác nhận'));
    await frames(t, 60);
    expect(store.get(E.transactions, miss)!['latitude'], 21.04);
    expect(store.get(E.transactions, miss)!['location'], 'Chợ');
    expect(find.textContaining('Đã cập nhật địa điểm cho 1 khoản'), findsOneWidget);
    await t.tap(find.text('Hoàn tác'));
    await frames(t, 40);
    expect(store.get(E.transactions, miss)!['latitude'], isNull);
    expect(store.get(E.transactions, miss)!['location'], isNull);
  });

  testWidgets('phát lại: tổng luỹ kế = tổng bản đồ, ẩn ghim, không tải thêm tile khi phát, nét "Thứ tự ghi nhận", đóng giữ tổng', (t) async {
    setSize(t);
    fixture300();
    await t.pumpWidget(app(page()));
    await frames(t, 60);
    final pinnedBefore = t.widget<Text>(find.byKey(const ValueKey('map-pinned-total'))).textSpan!.toPlainText();
    await menu(t, 'Phát lại theo thời gian');
    expect(find.byKey(const ValueKey('replay-panel')), findsOneWidget);
    expect(textOf(t, const ValueKey('replay-total')), allOf(contains('300.000 ₫'), contains('5 khoản'), contains('2 khoản không có ghim')));
    expect(find.text('200k'), findsNothing, reason: 'ghim / cụm ẩn khi phát lại');
    expect(find.byType(CircleLayer), findsOneWidget);
    await t.tap(find.byKey(const ValueKey('replay-line')));
    await frames(t, 10);
    expect(find.byType(PolylineLayer), findsOneWidget);
    expect(find.textContaining('không phải đường bạn đã đi'), findsOneWidget);
    // Theo giờ của ngày cuối: tua về 9h → 80k + 120k? (120k lúc 9:30 cũng trong 9h)
    await t.tap(find.byKey(const ValueKey('replay-unit-hour')));
    await frames(t, 20);
    final requests = tileRequests.length;
    await t.tap(find.byKey(const ValueKey('replay-play')));
    for (var i = 0; i < 40; i++) {
      await t.pump(const Duration(milliseconds: 500));
    }
    expect(tileRequests.length, requests, reason: 'camera đứng yên khi phát → không xin thêm tile');
    expect(textOf(t, const ValueKey('replay-total')), contains('300.000 ₫'), reason: 'hết ngày → đủ tổng');
    await t.tap(find.byTooltip('Đóng phát lại'));
    await frames(t, 30);
    expect(find.text('200k'), findsOneWidget);
    expect(t.widget<Text>(find.byKey(const ValueKey('map-pinned-total'))).textSpan!.toPlainText(), pinnedBefore);
  });

  testWidgets('giải thích biến động: +110.000 ₫ = +80.000 do số khoản + +30.000 do bình quân; "Xem 6 khoản" mở đúng 6 khoản', (t) async {
    setSize(t);
    for (var i = 0; i < 4; i++) {
      tx(
        40000,
        lat: shopA.lat,
        lng: shopA.lng,
        name: 'Cơm',
        at: today.subtract(Duration(days: 13 - i, hours: -12)),
      );
    }
    for (var i = 0; i < 6; i++) {
      tx(
        45000,
        lat: shopA.lat,
        lng: shopA.lng,
        name: 'Cơm',
        at: today.subtract(Duration(days: 6 - i, hours: -12)),
      );
    }
    store.commit();
    final from = today.subtract(const Duration(days: 7));
    await t.pumpWidget(
      app(
        page(
          filter: ReportFilter(kind: PeriodKind.custom, anchor: from, from: from, to: today),
        ),
      ),
    );
    await frames(t, 60);
    await t.tap(find.byKey(const ValueKey('map-change')));
    await frames(t, 40);
    expect(find.byKey(const ValueKey('change-sheet')), findsOneWidget);
    expect(textOf(t, const ValueKey('change-delta')), 'Tăng 110.000 ₫ so với kỳ trước');
    expect(textOf(t, const ValueKey('change-count')), contains('(4 → 6): +80.000 ₫'));
    expect(textOf(t, const ValueKey('change-avg')), contains('(40.000 ₫ → 45.000 ₫): +30.000 ₫'));
    expect(textOf(t, const ValueKey('change-ranges')), contains('cùng 7 ngày'));
    expect(find.textContaining('không có nghĩa giá tăng'), findsOneWidget);
    await t.tap(find.byKey(const ValueKey('change-open')));
    await frames(t, 40);
    expect(find.byKey(const ValueKey('txn-ids-sheet')), findsOneWidget);
    expect(find.byWidgetPredicate((w) => w.key is ValueKey && '${(w.key as ValueKey).value}'.startsWith('ids-row:')), findsNWidgets(6));
  });

  testWidgets('"Mới phát sinh" khi kỳ trước không có chi', (t) async {
    setSize(t);
    tx(45000, lat: shopA.lat, lng: shopA.lng, name: 'Cơm', at: today.subtract(const Duration(days: 2, hours: -12)));
    store.commit();
    final from = today.subtract(const Duration(days: 7));
    await t.pumpWidget(
      app(
        page(
          filter: ReportFilter(kind: PeriodKind.custom, anchor: from, from: from, to: today),
        ),
      ),
    );
    await frames(t, 60);
    await t.tap(find.byKey(const ValueKey('map-change')));
    await frames(t, 40);
    expect(find.byKey(const ValueKey('change-new')), findsOneWidget);
    expect(find.textContaining('Mới phát sinh'), findsOneWidget);
  });

  testWidgets('màn 320 dp, chữ 200%, theme tối: vùng đang nhìn + bảng vùng + phát lại không tràn', (t) async {
    setSize(t, 320, 640);
    fixture300();
    await t.pumpWidget(app(page(), textScale: 2, b: Brightness.dark));
    await frames(t, 60);
    await menu(t, 'Phân tích vùng…');
    // Chữ 200%: tiêu đề chiếm chỗ, lựa chọn nằm dưới — cuộn tới (bảng cuộn được, không tràn).
    await t.ensureVisible(find.byKey(const ValueKey('region-viewport'), skipOffstage: false));
    await frames(t, 10);
    await t.tap(find.byKey(const ValueKey('region-viewport')));
    await frames(t, 60);
    expect(find.byKey(const ValueKey('map-region')), findsOneWidget);
    expect(t.takeException(), isNull);
    await t.tap(find.byKey(const ValueKey('map-sheet-level')));
    await frames(t, 30);
    expect(t.takeException(), isNull);
    await menu(t, 'Phát lại theo thời gian');
    expect(find.byKey(const ValueKey('replay-panel')), findsOneWidget);
    expect(t.takeException(), isNull);
    expect(find.text('© OpenStreetMap contributors'), findsOneWidget);
  });
}
