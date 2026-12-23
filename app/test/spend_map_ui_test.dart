// Màn "Bản đồ chi tiêu" (plan §3, §6, §8): ghim → bảng chi tiết → mở giao dịch, nhãn © OpenStreetMap luôn hiện, tile 429 →
// dừng tải và còn danh sách, không có toạ độ → danh sách và KHÔNG xin GPS, ẩn tiền, màn 320 dp chữ lớn, đổi tài khoản,
// điểm vào từ Thống kê. Tile và GPS đều giả lập — không gọi OSM / dịch vụ vị trí thật, không dùng dữ liệu cá nhân thật.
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
import 'package:lht_money/data/map/map_tiles.dart';
import 'package:lht_money/data/report/report_config.dart';
import 'package:lht_money/data/report/report_engine.dart';
import 'package:lht_money/features/map/heat_layer.dart';
import 'package:lht_money/features/map/map_base.dart';
import 'package:lht_money/features/map/spend_map_page.dart';
import 'package:lht_money/features/stats.dart';
import 'package:lht_money/features/transactions.dart';
import 'package:lht_money/providers.dart';

final png = base64Decode('iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mNkYPhfDwAChwGA60e6kgAAAABJRU5ErkJggg==');

void main() {
  late LocalStore store;
  late Directory dir;
  late String acc, food;
  final now = DateTime.now();
  // Ngày giữa kỳ hiện tại (không rơi vào tương lai)
  final day = DateTime(now.year, now.month, now.day, 9);

  /// Mọi yêu cầu tile đi qua đây (giả). [status] đổi được giữa chừng.
  final tileRequests = <http.BaseRequest>[];
  var tileStatus = 200;
  final gpsCalls = <String>[];

  setUpAll(() async {
    await initializeDateFormatting('vi');
    dir = await Directory.systemTemp.createTemp('lht_spend_map_ui');
    Hive.init(dir.path);
  });

  setUp(() async {
    store = LocalStore();
    await store.initForTest(filesDir: '${dir.path}/f');
    store.setMeta('user', null); // ca "đổi tài khoản" lưu người dùng giả — mỗi ca bắt đầu là khách
    services = Services.forTest(store);
    ReportEngine.clearCache();
    for (final t in store.all(E.transactions).toList()) {
      store.remove(E.transactions, t['id'] as String, notify: false);
    }
    store.setMeta('report.config.guest', null);
    store.setMeta(MapTileConfig.metaKey, null);
    if (store.all(E.accounts).isEmpty) {
      store.put(E.appSettings, {'baseCurrencyCode': 'VND', 'financeMonthStartDay': 1, 'firstDayOfWeek': 1});
      store.put(E.currencies, {'code': 'VND', 'name': 'VND', 'symbol': '₫', 'decimals': 0, 'symbolPosition': 1, 'isBase': true});
      store.put(E.accounts, {'name': 'Ví thử', 'type': 1, 'currencyCode': 'VND', 'openingBalance': 0, 'includeInTotal': true});
      store.put(E.categories, {'name': 'Ăn uống', 'type': 1, 'color': '#E5484D'});
    }
    acc = store.all(E.accounts).first['id'] as String;
    food = store.all(E.categories).first['id'] as String;
    store.commit();

    tileRequests.clear();
    tileStatus = 200;
    final client = TileClient(
      inner: MockClient((r) async {
        tileRequests.add(r);
        return tileStatus == 200
            ? http.Response.bytes(png, 200, headers: {'content-type': 'image/png', 'cache-control': 'max-age=604800'})
            : http.Response('', tileStatus, headers: {'retry-after': '300'});
      }),
    );
    TileClient.debugShared = client;
    MapTiles.providerFactory = () => NetworkTileProvider(
      httpClient: TileClient.shared,
      headers: {'User-Agent': MapTileConfig.userAgent()},
      silenceExceptions: true,
      attemptDecodeOfHttpErrorResponses: false,
      cachingProvider: const DisabledMapCachingProvider(),
    );

    gpsCalls.clear();
    for (final ch in ['flutter.baseflow.com/geolocator', 'flutter.baseflow.com/geolocator_android']) {
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(MethodChannel(ch), (call) async {
        gpsCalls.add(call.method);
        return switch (call.method) {
          'isLocationServiceEnabled' => true,
          'checkPermission' => 0, // denied
          'requestPermission' => 1, // deniedForever
          _ => null,
        };
      });
    }
  });

  tearDown(() {
    TileClient.debugShared = null;
    MapTiles.reset();
  });

  void tx(double amount, {double? lat, double? lng, String? name, int type = 1}) => store.put(E.transactions, {
    'type': type,
    'amount': amount,
    'currencyCode': 'VND',
    'accountId': acc,
    'categoryId': food,
    'categoryName': 'Ăn uống',
    'occurredAt': day.toIso8601String(),
    'location': name,
    'latitude': lat,
    'longitude': lng,
  }, notify: false);

  void fixture() {
    tx(80000, lat: 21.02850, lng: 105.85420, name: 'Quán thử A');
    tx(120000, lat: 21.02870, lng: 105.85440, name: 'Quán thử A');
    tx(50000, lat: 10.77600, lng: 106.70100, name: 'Quán thử B');
    tx(30000, name: 'Chợ thử');
    tx(20000);
    tx(9000000, type: 2, lat: 21.0285, lng: 105.8542, name: 'Thu nhập');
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

  void setSize(WidgetTester t, double w, double h) {
    t.view.physicalSize = Size(w * 3, h * 3);
    t.view.devicePixelRatio = 3;
    addTearDown(t.view.reset);
  }

  SpendMapPage page({bool hide = false}) => SpendMapPage(
    filter: ReportFilter(anchor: now),
    hide: hide,
  );

  testWidgets('ghim → bảng chi tiết → mở giao dịch; tổng 250k ghim + 50k chưa ghim; nhãn OSM hiện; không xin GPS', (t) async {
    setSize(t, 390, 844);
    fixture();
    await t.pumpWidget(app(page()));
    await frames(t, 60);

    expect(find.text('200k'), findsOneWidget);
    expect(find.text('50k'), findsOneWidget);
    expect(find.text('9tr'), findsNothing, reason: 'khoản thu không thành ghim');
    expect(find.text('© OpenStreetMap contributors'), findsOneWidget);
    final pinned = t.widget<Text>(find.byKey(const ValueKey('map-pinned-total'))).textSpan!.toPlainText();
    expect(pinned, contains('250.000'));
    expect(pinned, contains('3 khoản'));
    expect(find.textContaining('Chưa ghim 50.000'), findsOneWidget);

    await t.tap(find.text('200k'));
    await frames(t, 30);
    expect(find.byKey(const ValueKey('map-detail')), findsOneWidget);
    expect(find.descendant(of: find.byKey(const ValueKey('map-detail')), matching: find.byType(TxTile)), findsNWidgets(2));
    // Nhãn bản quyền vẫn thấy khi bảng chi tiết mở (bảng nằm dưới vùng bản đồ, không chồng lên).
    expect(find.text('© OpenStreetMap contributors').hitTestable(), findsOneWidget);

    await t.tap(find.descendant(of: find.byKey(const ValueKey('map-detail')), matching: find.byType(TxTile)).first);
    await frames(t, 60);
    expect(find.byType(TransactionEditPage), findsOneWidget);

    // Chỉ gọi tile giả, đúng máy chủ, có định danh LinTin, không mang JWT.
    expect(tileRequests, isNotEmpty);
    for (final r in tileRequests) {
      expect(r.url.host, 'tile.openstreetmap.org');
      expect(r.url.scheme, 'https');
      expect(r.headers['User-Agent'], startsWith('LinTin/'));
      expect(r.headers.keys.map((k) => k.toLowerCase()), isNot(contains('authorization')));
    }
    expect(gpsCalls, isEmpty, reason: 'xem bản đồ không xin GPS');
  });

  testWidgets('tile 429: banner, ngừng tải nền, không gọi lặp, chuyển sang danh sách vẫn dùng được', (t) async {
    setSize(t, 390, 844);
    fixture();
    tileStatus = 429;
    await t.pumpWidget(app(page()));
    await frames(t, 60);
    expect(find.textContaining('tạm từ chối phục vụ'), findsOneWidget);
    expect(TileClient.shared.health.value, TileHealth.blocked);
    final sent = tileRequests.length;
    // Kéo / phóng bản đồ: không gửi thêm yêu cầu nào.
    await t.drag(find.byType(FlutterMap), const Offset(20, 30));
    await frames(t, 30);
    expect(tileRequests.length, sent);
    // Số liệu và ghim vẫn còn
    expect(find.text('200k'), findsOneWidget);
    await t.tap(find.descendant(of: find.byType(TileStatusBanner), matching: find.widgetWithText(TextButton, 'Danh sách')));
    await frames(t, 30);
    expect(find.text('Quán thử A'), findsOneWidget);
    expect(find.text('Chợ thử'), findsOneWidget);
    // Thử lại trước Retry-After: không mở lại
    await t.tap(find.widgetWithText(TextButton, 'Thử lại'));
    await frames(t, 10);
    expect(TileClient.shared.health.value, TileHealth.blocked);
    expect(tileRequests.length, sent);
  });

  testWidgets('không có khoản nào có toạ độ → danh sách + hướng dẫn, không tải tile, không xin GPS', (t) async {
    setSize(t, 390, 844);
    tx(30000, name: 'Chợ thử');
    tx(20000);
    store.commit();
    await t.pumpWidget(app(page()));
    await frames(t, 40);
    expect(find.textContaining('Chưa có khoản chi nào có toạ độ'), findsOneWidget);
    expect(find.text('Chỉ có tên (1)'), findsOneWidget);
    expect(find.text('Chưa có vị trí'), findsWidgets);
    expect(find.byType(FlutterMap), findsNothing);
    expect(tileRequests, isEmpty);
    expect(gpsCalls, isEmpty);
    // Chạm nhóm "Chưa có vị trí" → danh sách giao dịch để bổ sung điểm
    await t.tap(find.byKey(const ValueKey('row:_none')));
    await frames(t, 30);
    expect(find.descendant(of: find.byKey(const ValueKey('map-detail')), matching: find.byType(TxTile)), findsOneWidget);
  });

  testWidgets('ẩn số tiền: ghim "•••", lớp nhiệt tắt; chế độ nhiệt có chú giải khi hiện tiền', (t) async {
    setSize(t, 390, 844);
    fixture();
    await t.pumpWidget(app(page(hide: true)));
    await frames(t, 40);
    expect(find.text('•••'), findsNWidgets(2));
    expect(find.text('200k'), findsNothing);
    final heat = t.widget<SegmentedButton<SpendMapMode>>(find.byType(SegmentedButton<SpendMapMode>));
    expect(heat.segments.firstWhere((s) => s.value == SpendMapMode.heat).enabled, isFalse);
    // Hiện tiền → bật được lớp nhiệt
    await t.tap(find.byTooltip('Hiện số tiền'));
    await frames(t, 20);
    await t.tap(find.text('Nhiệt'));
    await frames(t, 30);
    expect(find.text('Màu đậm hơn là tổng chi cao hơn'), findsOneWidget);
    expect(find.byType(HeatLayer), findsOneWidget);
    expect(find.text('© OpenStreetMap contributors'), findsOneWidget);
  });

  testWidgets('màn 320 dp, chữ 200%, theme tối: không tràn, nhãn OSM còn', (t) async {
    setSize(t, 320, 640);
    fixture();
    await t.pumpWidget(app(page(), textScale: 2, b: Brightness.dark));
    await frames(t, 60);
    expect(t.takeException(), isNull);
    expect(find.text('© OpenStreetMap contributors'), findsOneWidget);
    await t.tap(find.text('200k'));
    await frames(t, 30);
    expect(t.takeException(), isNull);
    expect(find.text('© OpenStreetMap contributors').hitTestable(), findsOneWidget);
  });

  testWidgets('đổi tài khoản khi đang mở: không còn dữ liệu / lựa chọn của phiên cũ', (t) async {
    setSize(t, 390, 844);
    fixture();
    await t.pumpWidget(app(page()));
    await frames(t, 40);
    await t.tap(find.text('200k'));
    await frames(t, 20);
    expect(find.byKey(const ValueKey('map-detail')), findsOneWidget);
    // Đăng nhập tài khoản khác: dữ liệu máy được thay bằng dữ liệu tài khoản mới.
    for (final r in store.all(E.transactions).toList()) {
      store.remove(E.transactions, r['id'] as String, notify: false);
    }
    tx(40000, lat: 16.0544, lng: 108.2022, name: 'Quán của U2');
    store.commit();
    services.session.updateUser({'id': 'u2', 'userName': 'u2'});
    await frames(t, 40);
    expect(find.text('200k'), findsNothing);
    expect(find.byKey(const ValueKey('map-detail')), findsNothing);
    expect(find.text('40k'), findsOneWidget);
  });

  testWidgets('tắt nền bản đồ (kill switch trên máy): không gọi tile, không hiện nhãn tile, ghim vẫn có', (t) async {
    setSize(t, 390, 844);
    fixture();
    MapTileConfig.setEnabled(store, false);
    await t.pumpWidget(app(page()));
    await frames(t, 40);
    expect(tileRequests, isEmpty);
    expect(find.byType(OsmAttribution), findsNothing);
    expect(find.text('200k'), findsOneWidget);
  });

  testWidgets('điểm vào: Thống kê → Danh mục → Chi theo địa điểm → Xem bản đồ; quay lại giữ bộ lọc', (t) async {
    setSize(t, 390, 844);
    fixture();
    ReportConfigRepo(store, '').save(ReportConfig({}).withLayout(hidden: {}));
    await t.pumpWidget(app(const StatsPage()));
    await frames(t, 30);
    await t.tap(find.text('Danh mục').first);
    await frames(t, 30);
    final btn = find.byKey(const ValueKey('open-spend-map'));
    await t.dragUntilVisible(btn, find.byType(SingleChildScrollView).last, const Offset(0, -300));
    await frames(t, 10);
    await t.tap(btn);
    await frames(t, 60);
    expect(find.byType(SpendMapPage), findsOneWidget);
    expect(find.text('Bản đồ chi tiêu'), findsOneWidget);
    await t.tap(find.text('Tuần này'));
    await frames(t, 20);
    Navigator.of(t.element(find.byType(SpendMapPage))).pop();
    await frames(t, 40);
    expect(find.byType(SpendMapPage), findsNothing);
    expect(find.textContaining('Tháng'), findsWidgets, reason: 'Thống kê vẫn ở kỳ tháng');
  });
}
