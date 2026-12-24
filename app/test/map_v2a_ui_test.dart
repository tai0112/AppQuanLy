// Map V2a — giao diện (plan §3): lưu nơi quen từ ghim, bảng nơi quen + mẫu ghi nhanh mở form bằng bản nháp mới, lưu đúp →
// "Xem khoản vừa ghi" / "Vẫn lưu", retry dùng lại ID, nhấn giữ ghi tại điểm, lớp ghim icon / ảnh, bảng ba mức, chế độ riêng tư,
// gợi ý nơi quen trong form (hai quán sát nhau → chọn; GPS yếu → không gợi ý; đã có địa điểm → không lấy GPS), đổi tài khoản.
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
import 'package:lht_money/data/map/favorite_places.dart';
import 'package:lht_money/data/map/map_tiles.dart';
import 'package:lht_money/data/report/report_engine.dart';
import 'package:lht_money/features/map/map_base.dart';
import 'package:lht_money/features/map/spend_map_page.dart';
import 'package:lht_money/features/transactions.dart';
import 'package:lht_money/providers.dart';

final png = base64Decode('iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mNkYPhfDwAChwGA60e6kgAAAABJRU5ErkJggg==');

/// Kho thật, chen được lỗi ngay trước khi ghi một bảng (giả lập mất ghi / retry).
class FaultyStore extends LocalStore {
  void Function(String entity)? beforePut;
  @override
  Map<String, dynamic> put(String entity, Map<String, dynamic> data, {bool notify = true, bool localOnly = false}) {
    beforePut?.call(entity);
    return super.put(entity, data, notify: notify, localOnly: localOnly);
  }
}

void main() {
  late FaultyStore store;
  late Directory dir;
  late String acc, food, drink;
  final now = DateTime.now();
  final day = DateTime(now.year, now.month, now.day, 9);
  final tileRequests = <http.BaseRequest>[];
  final gpsCalls = <String>[];
  var silentCalls = 0;

  // Hai quán khác tên cách nhau ~30 m.
  const shopA = (lat: 21.03000, lng: 105.80000), shopB = (lat: 21.03027, lng: 105.80000);

  setUpAll(() async {
    await initializeDateFormatting('vi');
    dir = await Directory.systemTemp.createTemp('lht_map_v2a_ui');
    Hive.init(dir.path);
  });

  setUp(() async {
    store = FaultyStore();
    await store.initForTest(filesDir: '${dir.path}/f');
    store.setMeta('user', null);
    services = Services.forTest(store);
    ReportEngine.clearCache();
    for (final t in store.all(E.transactions).toList()) {
      store.remove(E.transactions, t['id'] as String, notify: false);
    }
    for (final k in ['guest', 'u2']) {
      store.setMeta(FavoritePlacesRepo.keyOf(k), null);
    }
    store.setMeta('report.config.guest', null);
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
      store.put(E.categories, {'name': 'Cà phê', 'type': 1, 'icon': 'local_cafe', 'color': '#8D5524'});
    }
    acc = store.all(E.accounts).first['id'] as String;
    food = store.all(E.categories).firstWhere((c) => c['name'] == 'Ăn uống')['id'] as String;
    drink = store.all(E.categories).firstWhere((c) => c['name'] == 'Cà phê')['id'] as String;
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
    silentCalls = 0;
    debugSilentLocation = null;
    for (final ch in ['flutter.baseflow.com/geolocator', 'flutter.baseflow.com/geolocator_android']) {
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(MethodChannel(ch), (call) async {
        gpsCalls.add(call.method);
        return switch (call.method) {
          'isLocationServiceEnabled' => true,
          'checkPermission' => 0,
          'requestPermission' => 1,
          _ => null,
        };
      });
    }
  });

  tearDown(() {
    TileClient.debugShared = null;
    MapTiles.reset();
    debugSilentLocation = null;
    store.beforePut = null;
  });

  String tx(double amount, {double? lat, double? lng, String? name, String? cat, DateTime? at}) =>
      store.put(E.transactions, {
            'type': 1,
            'amount': amount,
            'currencyCode': 'VND',
            'accountId': acc,
            'categoryId': cat ?? food,
            'categoryName': cat == drink ? 'Cà phê' : 'Ăn uống',
            'occurredAt': (at ?? day).toIso8601String(),
            'location': name,
            'latitude': lat,
            'longitude': lng,
          }, notify: false)['id']
          as String;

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

  SpendMapPage page({bool hide = false}) => SpendMapPage(
    filter: ReportFilter(anchor: now),
    hide: hide,
  );
  final form = find.byType(TransactionEditPage);
  Finder inForm(Finder f) => find.descendant(of: form.last, matching: f);
  Future<void> save(WidgetTester t) async {
    await t.tap(inForm(find.byIcon(Icons.check_rounded)).last, warnIfMissed: false);
    await frames(t, 90);
  }

  List<Map<String, dynamic>> withAmount(num v) => store.all(E.transactions).where((m) => m['amount'] == v).toList();

  FavoritePlace place(String name, ({double lat, double lng}) p, {String owner = 'guest', List<QuickTemplate> templates = const [], bool sensitive = false}) {
    final repo = FavoritePlacesRepo(store, owner);
    final x = repo.create(name: name, lat: p.lat, lng: p.lng, categoryId: drink, sensitive: sensitive);
    return templates.isEmpty ? x : repo.save(x.copyWith(templates: templates));
  }

  testWidgets('ghim → "Lưu địa điểm" → nơi quen của khách chỉ trên máy; ghim nơi quen hiện, danh bạ tìm bỏ dấu', (t) async {
    setSize(t);
    tx(35000, lat: shopA.lat, lng: shopA.lng, name: 'Cà phê Thử', cat: drink);
    store.commit();
    await t.pumpWidget(app(page()));
    await frames(t, 60);
    await t.tap(find.text('35k'));
    await frames(t, 30);
    expect(find.byKey(const ValueKey('map-detail')), findsOneWidget);
    expect(find.byKey(const ValueKey('quick-last')), findsOneWidget, reason: '"Như lần trước" từ lịch sử ghim');
    await t.tap(find.byKey(const ValueKey('save-place')));
    await frames(t, 40);
    expect(find.textContaining('Hồ sơ khách: chỉ lưu trên máy này'), findsWidgets, reason: 'khách: vẫn chỉ trên máy (V2b chỉ đồng bộ tài khoản)');
    expect(t.widget<TextField>(find.byKey(const ValueKey('place-name-field'))).controller!.text, 'Cà phê Thử');
    await t.tap(find.byKey(const ValueKey('place-save')));
    await frames(t, 60);
    final saved = FavoritePlacesRepo(store, null).all().single;
    expect(saved.name, 'Cà phê Thử');
    expect(saved.lat, closeTo(shopA.lat, 1e-6));
    expect(saved.categoryId, drink, reason: 'danh mục chính của nhóm làm mặc định');
    expect(FavoritePlacesRepo(store, 'u2').all(), isEmpty);
    expect(find.byKey(ValueKey('fav:${saved.id}')), findsOneWidget);
    expect(find.byKey(const ValueKey('map-place')), findsOneWidget);
    // Danh bạ (menu ⋮) → tìm không dấu
    await t.tap(find.byTooltip('Tuỳ chọn bản đồ'));
    await frames(t, 20);
    await t.tap(find.text('Nơi quen'));
    await frames(t, 40);
    await t.enterText(find.byKey(const ValueKey('places-search')), 'ca phe thu');
    await frames(t, 20);
    expect(find.byKey(ValueKey('place-row:${saved.id}')), findsOneWidget);
    expect(gpsCalls, isEmpty);
    for (final r in tileRequests) {
      expect(r.url.host, 'tile.openstreetmap.org');
      expect(r.url.query, isEmpty, reason: 'không gửi tên / số tiền / toạ độ giao dịch tới máy chủ tile');
    }
  });

  testWidgets('mẫu ghi nhanh → form bản nháp mới; lưu đúp hỏi "Xem khoản vừa ghi" / "Vẫn lưu"; không sao chép ghi chú / ảnh', (t) async {
    setSize(t);
    final old = tx(35000, lat: shopA.lat, lng: shopA.lng, name: 'Cà phê Thử', cat: drink, at: day.subtract(const Duration(days: 2)));
    store.put(E.transactions, {'id': old, 'note': 'ghi chú riêng'});
    store.put(E.attachments, {'ownerType': 1, 'ownerId': old, 'fileId': 'f-old', 'sortOrder': 0});
    final p = place(
      'Cà phê Thử',
      shopA,
      templates: [const QuickTemplate(id: 'tpl1', amount: 45000, currencyCode: 'VND', label: 'Bạc xỉu')],
    );
    store.commit();
    await t.pumpWidget(app(page()));
    await frames(t, 60);
    await t.tap(find.byKey(ValueKey('fav:${p.id}')));
    await frames(t, 30);
    expect(find.byKey(const ValueKey('map-place')), findsOneWidget);

    for (var round = 0; round < 2; round++) {
      await t.tap(find.byKey(const ValueKey('quick-tpl-tpl1')));
      await frames(t, 60);
      expect(form, findsOneWidget);
      expect(withAmount(45000), hasLength(round), reason: 'chỉ ghi khi bấm Lưu');
      expect(find.textContaining('45.000'), findsWidgets);
      expect(find.textContaining('Cà phê Thử'), findsWidgets);
      await save(t);
      if (round == 1) {
        expect(find.text('Giao dịch có thể bị trùng'), findsOneWidget);
        expect(find.text('Xem khoản vừa ghi'), findsOneWidget);
        await t.tap(find.text('Xem khoản vừa ghi'));
        await frames(t, 60);
        expect(find.byType(TransactionEditPage, skipOffstage: false), findsNWidgets(2), reason: 'mở khoản đã ghi, bản nháp vẫn còn bên dưới');
        expect(t.widget<TransactionEditPage>(form.last).id, withAmount(45000).single['id']);
        expect(withAmount(45000), hasLength(1));
        Navigator.of(t.element(form.last)).pop();
        await frames(t, 40);
        await save(t);
        await t.tap(find.text('Vẫn lưu'));
        await frames(t, 90);
      }
      expect(form, findsNothing);
    }
    final saved = withAmount(45000);
    expect(saved, hasLength(2), reason: 'hai lần mua thật vẫn lưu được');
    expect(saved.map((m) => m['id']).toSet(), hasLength(2));
    for (final m in saved) {
      expect(m['location'], 'Cà phê Thử');
      expect(m['latitude'], closeTo(shopA.lat, 1e-6));
      expect(m['categoryId'], drink);
      expect(m['note'], isNull, reason: 'không sao chép ghi chú riêng');
      expect(store.all(E.attachments).where((a) => a['ownerId'] == m['id']), isEmpty, reason: 'không sao chép ảnh');
    }
  });

  testWidgets('retry: lần lưu đầu lỗi → giữ bản nháp; lưu lại dùng đúng ID cũ, chỉ một giao dịch', (t) async {
    setSize(t);
    final p = place(
      'Quán thử',
      shopA,
      templates: [const QuickTemplate(id: 'tpl', amount: 52000, currencyCode: 'VND')],
    );
    store.commit();
    await t.pumpWidget(app(page()));
    await frames(t, 60);
    await t.tap(find.byKey(ValueKey('fav:${p.id}')));
    await frames(t, 30);
    await t.tap(find.byKey(const ValueKey('quick-tpl-tpl')));
    await frames(t, 60);
    final ids = <String>[];
    store.beforePut = (e) => e == E.transactions ? throw const SocketException('mất kết nối') : null;
    await save(t);
    expect(form, findsOneWidget);
    expect(withAmount(52000), isEmpty);
    store.beforePut = (e) {
      if (e == E.transactions) ids.add('x');
    };
    await save(t);
    expect(form, findsNothing);
    expect(withAmount(52000), hasLength(1));
    expect(ids, hasLength(1));
  });

  testWidgets('nhấn giữ bản đồ → "Thêm khoản chi tại đây" mở form có toạ độ; chưa ghi gì khi chưa bấm Lưu', (t) async {
    setSize(t);
    tx(35000, lat: shopA.lat, lng: shopA.lng, name: 'Quán A');
    store.commit();
    await t.pumpWidget(app(page()));
    await frames(t, 60);
    final before = store.all(E.transactions).length;
    await t.longPressAt(t.getCenter(find.byType(FlutterMap)) + const Offset(0, 60));
    await frames(t, 40);
    expect(find.byKey(const ValueKey('lp-add')), findsOneWidget);
    expect(find.byKey(const ValueKey('lp-save')), findsOneWidget);
    await t.tap(find.byKey(const ValueKey('lp-add')));
    await frames(t, 60);
    expect(form, findsOneWidget);
    expect(store.all(E.transactions).length, before);
    expect(find.textContaining('· chưa ghim'), findsNothing, reason: 'địa điểm có toạ độ');
    expect(gpsCalls, isEmpty, reason: 'không xin GPS');
  });

  testWidgets('V6 lớp tuỳ chọn "Lịch trình sắp tới": tắt mặc định, bật mới vẽ lịch có toạ độ; không trộn lớp bạn bè', (t) async {
    setSize(t);
    tx(25000, lat: shopA.lat, lng: shopA.lng, name: 'Quán A');
    final ev =
        store.put(E.events, {
              'title': 'Hẹn cà phê',
              'startAt': day.add(const Duration(days: 1)).toIso8601String(),
              'isAllDay': false,
              'latitude': shopB.lat,
              'longitude': shopB.lng,
            })['id']
            as String;
    store.commit();
    await t.pumpWidget(app(page()));
    await frames(t, 60);
    expect(find.byKey(ValueKey('evt:$ev')), findsNothing, reason: 'lớp tuỳ chọn tắt mặc định');
    await t.tap(find.byKey(const ValueKey('map-layers')));
    await frames(t, 20);
    expect(find.text('Điểm thời tiết đã chọn'), findsOneWidget);
    await t.tap(find.byKey(const ValueKey('layer-events')));
    await frames(t, 30);
    expect(find.byKey(ValueKey('evt:$ev')), findsOneWidget);
    expect(find.byKey(const ValueKey('weather-spot')), findsNothing, reason: 'chưa chọn tỉnh / thành thủ công');
    expect(find.byIcon(Icons.share_location_rounded), findsNothing, reason: 'vị trí trực tiếp của bạn bè không vào bản đồ chi tiêu');
    expect(t.takeException(), isNull);
    store.remove(E.events, ev, notify: false);
    store.commit();
    await t.pumpWidget(const SizedBox());
  });

  testWidgets('lớp icon / ảnh, chế độ riêng tư (tên nhạy cảm, ảnh → icon), bảng ba mức', (t) async {
    setSize(t);
    for (var i = 0; i < 5; i++) {
      tx(
        10000.0 + i,
        lat: shopA.lat,
        lng: shopA.lng,
        name: 'Nhà thử',
        at: day.subtract(Duration(hours: i)),
      );
    }
    place('Nhà thử', shopB, sensitive: true);
    store.commit();
    await t.pumpWidget(app(page(hide: true)));
    await frames(t, 60);
    // Ẩn tiền: lớp ảnh bị khoá trong menu
    await t.tap(find.byKey(const ValueKey('map-layers')));
    await frames(t, 20);
    expect(find.text('Ghim: ảnh hoá đơn (tắt khi ẩn số tiền)'), findsOneWidget);
    await t.tap(find.text('Ghim: biểu tượng danh mục'), warnIfMissed: false);
    await frames(t, 30);
    expect(find.text('•••'), findsNothing, reason: 'lớp icon không vẽ số tiền');
    expect(find.byIcon(Icons.restaurant_rounded), findsWidgets);
    // Bảng tóm tắt: 3 khoản; danh sách: đủ 5; thu gọn: không còn dòng nào
    await t.tap(find.byIcon(Icons.restaurant_rounded).first);
    await frames(t, 30);
    final detail = find.byKey(const ValueKey('map-detail'));
    final rows = find.descendant(of: detail, matching: find.text('••••••'));
    expect(rows.evaluate().length, inInclusiveRange(1, 3), reason: 'tóm tắt: tối đa 3 khoản');
    await t.tap(find.byKey(const ValueKey('map-sheet-handle')));
    await frames(t, 30);
    expect(rows, findsNWidgets(5), reason: 'danh sách: đủ các khoản');
    await t.tap(find.byKey(const ValueKey('map-sheet-handle')));
    await frames(t, 30);
    expect(rows, findsNothing, reason: 'thu gọn: chỉ còn tiêu đề');
    expect(detail, findsOneWidget);
    // Nơi quen nhạy cảm: tên bị che khi ẩn tiền
    await t.tap(find.byKey(const ValueKey('map-search')));
    await frames(t, 30);
    expect(find.text('Nơi riêng tư'), findsWidgets);
    expect(
      find.descendant(of: find.byType(BottomSheet), matching: find.text('Nhà thử')),
      findsWidgets,
      reason: 'nhóm giao dịch vẫn hiện tên đã ghi',
    );
  });

  testWidgets('màn 320 dp, chữ 200%, theme tối: bảng nơi quen không tràn, nhãn OSM còn', (t) async {
    setSize(t, 320, 640);
    final p = place(
      'Cà phê có tên rất dài để thử tràn chữ',
      shopA,
      templates: [const QuickTemplate(id: 'a', amount: 35000, currencyCode: 'VND')],
    );
    tx(35000, lat: shopA.lat, lng: shopA.lng, name: 'Cà phê có tên rất dài để thử tràn chữ', cat: drink);
    store.commit();
    await t.pumpWidget(app(page(), textScale: 2, b: Brightness.dark));
    await frames(t, 60);
    await t.tap(find.byKey(ValueKey('fav:${p.id}')), warnIfMissed: false);
    await frames(t, 30);
    expect(t.takeException(), isNull);
    expect(find.text('© OpenStreetMap contributors'), findsOneWidget);
  });

  testWidgets('đổi tài khoản: nơi quen của khách không hiện cho tài khoản mới', (t) async {
    setSize(t);
    final p = place('Quán của khách', shopA);
    tx(35000, lat: shopA.lat, lng: shopA.lng, name: 'Quán của khách');
    store.commit();
    await t.pumpWidget(app(page()));
    await frames(t, 60);
    expect(find.byKey(ValueKey('fav:${p.id}')), findsOneWidget);
    services.session.updateUser({'id': 'u2', 'userName': 'u2'});
    await frames(t, 40);
    expect(find.byKey(ValueKey('fav:${p.id}')), findsNothing);
    expect(FavoritePlacesRepo(store, 'u2').all(), isEmpty, reason: 'không tự chép danh bạ khách sang tài khoản');
    services.session.updateUser({'id': '', 'userName': ''});
  });

  testWidgets('V2b — tài khoản: danh bạ ghi "Đồng bộ theo tài khoản", báo nơi quen bị thay bằng bản máy khác, "Đã hiểu" xoá thông báo', (t) async {
    setSize(t);
    services.session.updateUser({'id': 'u2', 'userName': 'u2'});
    store.setMeta('lastUserId', 'u2');
    store.setMeta(
      LocalStore.placeConflictsKey,
      jsonEncode([
        {'id': 'x', 'name': 'Quán A (Hồ Gươm)', 'at': '2026-12-23T00:00:00Z'},
      ]),
    );
    await t.pumpWidget(app(page()));
    await frames(t, 60);
    await t.tap(find.byTooltip('Tuỳ chọn bản đồ'));
    await frames(t, 20);
    await t.tap(find.text('Nơi quen'));
    await frames(t, 40);
    expect(find.textContaining('Đồng bộ theo tài khoản'), findsWidgets);
    expect(find.textContaining('chỉ lưu trên máy này'), findsNothing);
    expect(find.byKey(const ValueKey('places-conflicts')), findsOneWidget);
    expect(find.textContaining('Quán A (Hồ Gươm)'), findsOneWidget);
    await t.tap(find.text('Đã hiểu'));
    await frames(t, 20);
    expect(find.byKey(const ValueKey('places-conflicts')), findsNothing);
    expect(store.meta(LocalStore.placeConflictsKey), isNull);
    store.setMeta('lastUserId', null);
    services.session.updateUser({'id': '', 'userName': ''});
  });

  testWidgets('mất GPS vẫn tìm được nơi quen trong "Chọn địa điểm" (bỏ dấu) → form hiện mẫu ghi nhanh của nơi đó', (t) async {
    setSize(t);
    final p = place(
      'Quán A',
      shopA,
      templates: [const QuickTemplate(id: 'ta', amount: 30000, currencyCode: 'VND', label: 'Trà đá')],
    );
    store.commit();
    await t.pumpWidget(app(const TransactionEditPage(preset: {'noCamera': true})));
    await frames(t, 60);
    await t.ensureVisible(find.byKey(const ValueKey('tx-location')));
    await t.tap(find.byKey(const ValueKey('tx-location')));
    await frames(t, 40);
    await t.tap(find.byKey(const ValueKey('place-name')));
    await t.enterText(find.byKey(const ValueKey('place-name')), 'quan a');
    await frames(t, 20);
    await t.tap(find.byKey(ValueKey('picker-fav:${p.id}')));
    await frames(t, 40);
    await t.tap(find.byKey(const ValueKey('picker-done')));
    await frames(t, 40);
    expect(find.byKey(const ValueKey('place-quick')), findsOneWidget);
    expect(find.byKey(const ValueKey('quick-tpl-ta')), findsOneWidget);
    expect(gpsCalls, isEmpty, reason: 'không cần GPS');
  });

  group('gợi ý nơi quen trong form', () {
    Future<void> openForm(WidgetTester t, LocationResult? fix) async {
      store.setMeta('txAutoLocation', null);
      debugSilentLocation = () async {
        silentCalls++;
        return fix;
      };
      await t.pumpWidget(app(const TransactionEditPage(preset: {'noCamera': true})));
      await frames(t, 80);
    }

    testWidgets('hai quán sát nhau → hiện cả hai để chọn, không tự chọn; chạm → dùng nơi quen + mẫu', (t) async {
      setSize(t);
      place(
        'Quán A',
        shopA,
        templates: [const QuickTemplate(id: 'ta', amount: 30000, currencyCode: 'VND', label: 'Trà đá')],
      );
      place('Quán B', shopB);
      store.commit();
      await openForm(t, LocationResult(address: 'Đường thử', latitude: shopA.lat + 0.00013, longitude: shopA.lng, accuracy: 15, at: DateTime.now()));
      expect(silentCalls, 1);
      expect(find.byKey(const ValueKey('place-suggest')), findsOneWidget);
      expect(find.textContaining('Quán A ·'), findsOneWidget);
      expect(find.textContaining('Quán B ·'), findsOneWidget);
      expect(find.textContaining('Đường thử'), findsWidgets, reason: 'chưa tự thay bằng nơi quen');
      await t.ensureVisible(find.textContaining('Quán A ·'));
      await t.tap(find.textContaining('Quán A ·'));
      await frames(t, 40);
      expect(find.byKey(const ValueKey('place-suggest')), findsNothing);
      expect(find.byKey(const ValueKey('place-quick')), findsOneWidget);
      await t.ensureVisible(find.byKey(const ValueKey('quick-tpl-ta')));
      await t.tap(find.byKey(const ValueKey('quick-tpl-ta')));
      await frames(t, 30);
      expect(t.widget<TextField>(inForm(find.byType(TextField)).first).controller!.text, contains('30'));
      await save(t);
      final m = withAmount(30000).single;
      expect(m['location'], 'Quán A');
      expect(m['latitude'], shopA.lat);
      expect(m['categoryId'], drink);
    });

    testWidgets('GPS yếu → không gợi ý (vẫn tìm tay được qua "Chọn địa điểm")', (t) async {
      setSize(t);
      place('Quán A', shopA);
      store.commit();
      await openForm(t, LocationResult(address: 'Đường thử', latitude: shopA.lat, longitude: shopA.lng, accuracy: 400, at: DateTime.now()));
      expect(silentCalls, 1);
      expect(find.byKey(const ValueKey('place-suggest')), findsNothing);
    });

    testWidgets('OCR / số người dùng đã nhập được giữ khi chạm mẫu', (t) async {
      setSize(t);
      place(
        'Quán A',
        shopA,
        templates: [const QuickTemplate(id: 'ta', amount: 30000, currencyCode: 'VND')],
      );
      store.commit();
      await openForm(t, LocationResult(address: 'Đường thử', latitude: shopA.lat, longitude: shopA.lng, accuracy: 10, at: DateTime.now()));
      await t.enterText(inForm(find.byType(TextField)).first, '77000');
      FocusManager.instance.primaryFocus?.unfocus();
      await frames(t, 20);
      await t.ensureVisible(find.textContaining('Quán A ·'));
      await t.tap(find.textContaining('Quán A ·'));
      await frames(t, 30);
      await t.ensureVisible(find.byKey(const ValueKey('quick-tpl-ta')));
      await t.tap(find.byKey(const ValueKey('quick-tpl-ta')));
      await frames(t, 30);
      expect(t.widget<TextField>(inForm(find.byType(TextField)).first).controller!.text, contains('77'));
    });

    testWidgets('bản nháp ghi nhanh đã có địa điểm → không lấy GPS, không gợi ý', (t) async {
      setSize(t);
      place('Quán A', shopA);
      store.setMeta('txAutoLocation', null);
      debugSilentLocation = () async {
        silentCalls++;
        return null;
      };
      await t.pumpWidget(
        app(const TransactionEditPage(preset: {'noCamera': true, 'quick': 'other', 'location': 'Quán A', 'latitude': 21.03, 'longitude': 105.8})),
      );
      await frames(t, 80);
      expect(silentCalls, 0);
      expect(find.byKey(const ValueKey('place-suggest')), findsNothing);
    });
  });
}
