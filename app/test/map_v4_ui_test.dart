// Map V4 — giao diện: mở "Chuyến đi" từ menu bản đồ chi tiêu, tạo chuyến (gợi ý theo ngày, bỏ chọn khoản không liên quan),
// thêm vé đặt trước, album (ảnh đã xoá → biểu tượng), ẩn tiền, xoá chuyến giữ giao dịch; thẻ tổng kết (mặc định ẩn tiền / tên /
// vị trí chính xác, chọn trường, vùng riêng tư, ảnh xuất đã bỏ metadata, chỉ lưu khi bấm); bản đồ Việt Nam ("Có giao dịch" khác
// "Đã ghé", mua online không tính); đổi tài khoản; màn 320 dp chữ 200% theme tối. Tile / GPS / lưu ảnh đều giả lập; dữ liệu giả.
import 'dart:convert';
import 'dart:io';

import 'package:archive/archive.dart' show getCrc32;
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
import 'package:lht_money/data/map/regions.dart';
import 'package:lht_money/data/map/trip_share.dart';
import 'package:lht_money/data/map/trips.dart';
import 'package:lht_money/data/media_saver.dart';
import 'package:lht_money/data/models.dart';
import 'package:lht_money/data/report/report_engine.dart';
import 'package:lht_money/features/map/map_base.dart';
import 'package:lht_money/features/map/spend_map_page.dart';
import 'package:lht_money/features/map/trip_card_ui.dart';
import 'package:lht_money/features/map/trips_ui.dart';
import 'package:lht_money/features/map/vietnam_map_ui.dart';
import 'package:lht_money/features/registry.dart';
import 'package:lht_money/providers.dart';

final png = base64Decode('iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mNkYPhfDwAChwGA60e6kgAAAABJRU5ErkJggg==');

class _FakeSaver implements MediaSaver {
  final saved = <({Uint8List bytes, String name, String mime})>[];
  @override
  Future<String> saveImage(Uint8List bytes, String fileName, String mime) async {
    saved.add((bytes: bytes, name: fileName, mime: mime));
    return 'Đã lưu vào Thư viện ảnh';
  }

  @override
  Future<String?> saveToFiles(Uint8List bytes, String fileName, String mime) async => null;
}

/// Ảnh "chụp" giả có metadata (tEXt toạ độ + tIME) — kiểm tra ảnh lưu ra đã bị bỏ hết.
Uint8List _pngWithMetadata() {
  Uint8List insert(Uint8List p, String type, List<int> data) {
    const ihdrEnd = 8 + 12 + 13;
    final typeBytes = type.codeUnits;
    final len = ByteData(4)..setUint32(0, data.length);
    final crc = ByteData(4)..setUint32(0, getCrc32([...typeBytes, ...data]));
    return Uint8List.fromList([
      ...p.sublist(0, ihdrEnd),
      ...len.buffer.asUint8List(),
      ...typeBytes,
      ...data,
      ...crc.buffer.asUint8List(),
      ...p.sublist(ihdrEnd),
    ]);
  }

  return insert(insert(png, 'tEXt', utf8.encode('Comment\u0000GPS 11.94,108.44')), 'tIME', [7, 234, 12, 23, 10, 0, 0]);
}

void main() {
  late LocalStore store;
  late Directory dir;
  late String acc, food;
  late _FakeSaver saver;
  final now = DateTime.now();
  final today = DateTime(now.year, now.month, now.day);
  final day = today.add(const Duration(hours: 9));
  final tileRequests = <http.BaseRequest>[];
  final gpsCalls = <String>[];
  final defaultSaver = MediaSaver.instance;
  final defaultCapture = tripCardCapture;

  const daLat = (lat: 11.94040, lng: 108.45830);
  const home = (lat: 21.02850, lng: 105.85420);

  setUpAll(() async {
    await initializeDateFormatting('vi');
    dir = await Directory.systemTemp.createTemp('lht_map_v4_ui');
    Hive.init(dir.path);
  });

  setUp(() async {
    store = LocalStore();
    await store.initForTest(filesDir: '${dir.path}/f');
    store.setMeta('user', null);
    services = Services.forTest(store);
    ReportEngine.clearCache();
    for (final t in [E.transactions, E.attachments, E.trips, E.favoritePlaces]) {
      for (final r in store.all(t, includeDeleted: true).toList()) {
        store.remove(t, r['id'] as String, notify: false);
      }
    }
    for (final k in ['guest', 'u2']) {
      for (final key in [TripsRepo.keyOf(k), PrivateZonesRepo.keyOf(k), FavoritePlacesRepo.keyOf(k), RegionsRepo.keyOf(k)]) {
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

    saver = _FakeSaver();
    MediaSaver.instance = saver;
    tripCardCapture = (_) async => _pngWithMetadata();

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
    MediaSaver.instance = defaultSaver;
    tripCardCapture = defaultCapture;
  });

  String tx(double amount, {double? lat, double? lng, String? name, String? note, DateTime? at}) =>
      store.put(E.transactions, {
            'type': 1,
            'amount': amount,
            'currencyCode': 'VND',
            'accountId': acc,
            'categoryId': food,
            'categoryName': 'Ăn uống',
            'occurredAt': (at ?? day).toIso8601String(),
            'location': name,
            'note': note,
            'latitude': lat,
            'longitude': lng,
          }, notify: false)['id']
          as String;

  /// Ảnh đính kèm có fileId nhưng tệp không còn trên máy (đã xoá / mất quyền đọc).
  void deadPhoto(String txnId) =>
      store.put(E.attachments, {'ownerType': AttachmentOwner.transaction, 'ownerId': txnId, 'fileId': 'file-gone', 'sortOrder': 0}, notify: false);

  /// 80k + 120k ở Đà Lạt (120k có ảnh đã xoá), 50k siêu thị gần nhà (không liên quan), vé máy bay mua online 10 ngày trước.
  ({String pho, String hotel, String market, String ticket}) fixture() {
    final pho = tx(80000, lat: daLat.lat, lng: daLat.lng, name: 'Quán phở', note: 'Phở sáng', at: day);
    final hotel = tx(120000, lat: daLat.lat + 0.0004, lng: daLat.lng, name: 'Quán phở', note: 'Cà phê', at: day.add(const Duration(minutes: 40)));
    deadPhoto(hotel);
    final market = tx(50000, lat: home.lat, lng: home.lng, name: 'Siêu thị nhà', note: 'Siêu thị', at: day.add(const Duration(hours: 3)));
    final ticket = tx(1000000, note: 'Vé máy bay', at: today.subtract(const Duration(days: 10)).add(const Duration(hours: 21)));
    store.commit();
    return (pho: pho, hotel: hotel, market: market, ticket: ticket);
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

  String textOf(WidgetTester t, Key k) {
    final w = t.widget(find.byKey(k));
    return w is Text ? (w.data ?? w.textSpan!.toPlainText()) : '';
  }

  Future<void> tapKey(WidgetTester t, String k, [int n = 40]) async {
    final f = find.byKey(ValueKey(k));
    await t.ensureVisible(f);
    await frames(t, 5);
    await t.tap(f);
    await frames(t, n);
  }

  testWidgets('menu bản đồ → Chuyến đi → tạo, gợi ý (bỏ khoản không liên quan), vé đặt trước, album ảnh đã xoá, ẩn tiền, xoá giữ giao dịch', (t) async {
    setSize(t);
    final x = fixture();
    final txCount = store.all(E.transactions).length;
    await t.pumpWidget(app(SpendMapPage(filter: ReportFilter(anchor: now), hide: false)));
    await frames(t, 60);
    await t.tap(find.byTooltip('Tuỳ chọn bản đồ'));
    await frames(t, 20);
    await t.tap(find.text('Chuyến đi'));
    await frames(t, 40);
    expect(find.text('Chưa có chuyến đi'), findsOneWidget);
    expect(find.textContaining('Hồ sơ khách'), findsWidgets, reason: 'khách: chỉ lưu trên máy');

    await tapKey(t, 'trip-new');
    await t.enterText(find.byKey(const ValueKey('trip-name')), 'Đà Lạt');
    await tapKey(t, 'trip-save', 60);
    // Gợi ý theo khoảng ngày: 3 khoản trong ngày đi, vé đặt trước (ngoài khoảng) không có.
    expect(find.byKey(ValueKey('sug:${x.pho}')), findsOneWidget);
    expect(find.byKey(ValueKey('sug:${x.market}')), findsOneWidget);
    expect(find.byKey(ValueKey('sug:${x.ticket}')), findsNothing);
    await tapKey(t, 'sug:${x.market}', 10);
    await tapKey(t, 'sug-apply', 60);

    final trip = TripsRepo(store, null).all().single;
    expect(trip.txIds.toSet(), {x.pho, x.hotel});
    expect(trip.excludedIds, [x.market], reason: 'khoản bị bỏ chọn không gợi ý lại');
    expect(textOf(t, const ValueKey('trip-total')), '200.000 ₫');
    expect(textOf(t, const ValueKey('trip-places')), '1 địa điểm có giao dịch');

    await t.tap(find.text('Khoản chi'));
    await frames(t, 40);
    await tapKey(t, 'trip-booking');
    expect(find.byKey(ValueKey('booking:${x.ticket}')), findsOneWidget);
    await tapKey(t, 'booking:${x.ticket}', 10);
    await tapKey(t, 'booking-apply', 60);
    final withTicket = TripsRepo(store, null).byId(trip.id)!;
    expect(withTicket.remoteIds, [x.ticket], reason: 'mặc định đánh dấu đặt trước / online');
    expect(find.byKey(ValueKey('trip-txn:${x.ticket}')), findsOneWidget);

    await t.tap(find.text('Album'));
    await frames(t, 40);
    expect(find.byKey(ValueKey('album-icon:${x.hotel}')), findsOneWidget, reason: 'ảnh đã xoá → biểu tượng danh mục, không lỗi');
    expect(find.byKey(const ValueKey('album-photo:file-gone')), findsNothing);
    expect(find.textContaining('Đặt trước / mua online'), findsOneWidget);

    await t.tap(find.text('Tổng quan'));
    await frames(t, 40);
    expect(textOf(t, const ValueKey('trip-total')), '1.200.000 ₫');
    expect(textOf(t, const ValueKey('trip-places')), '1 địa điểm có giao dịch', reason: 'vé mua online không phải địa điểm đã đến');
    await t.tap(find.byTooltip('Ẩn số tiền'));
    await frames(t, 30);
    expect(textOf(t, const ValueKey('trip-total')), '••••••');
    expect(find.textContaining('1.200.000'), findsNothing);
    await t.tap(find.byTooltip('Hiện số tiền'));
    await frames(t, 30);

    await t.tap(find.byKey(const ValueKey('trip-menu')));
    await frames(t, 20);
    await t.tap(find.text('Xoá chuyến đi'));
    await frames(t, 30);
    expect(find.textContaining('3 giao dịch vẫn giữ nguyên'), findsOneWidget);
    await t.tap(find.widgetWithText(FilledButton, 'Xoá chuyến đi'));
    await frames(t, 60);
    expect(TripsRepo(store, null).all(), isEmpty);
    expect(store.all(E.transactions).length, txCount, reason: 'xoá chuyến đi không xoá giao dịch');
    expect(find.text('Chưa có chuyến đi'), findsOneWidget);
    expect(gpsCalls, isEmpty);
    for (final r in tileRequests) {
      expect(r.url.query, isEmpty, reason: 'không gửi gì về chuyến đi / giao dịch tới máy chủ tile');
    }
  });

  testWidgets('thẻ tổng kết: mặc định không tiền / tên / vị trí chính xác; chọn trường; vùng riêng tư; ảnh xuất đã bỏ metadata', (t) async {
    setSize(t, 390, 2400);
    final x = fixture();
    final favs = FavoritePlacesRepo(store, null);
    favs.create(name: 'Siêu thị nhà', lat: home.lat, lng: home.lng, sensitive: true);
    final repo = TripsRepo(store, null);
    final trip = repo.save(
      repo
          .create(name: 'Đà Lạt', start: today.subtract(const Duration(days: 2)), end: today, currencyCode: 'VND', txIds: [x.pho, x.hotel, x.market])
          .copyWith(
            visits: [TripVisit(id: 'v1', name: 'Hồ Xuân Hương', lat: daLat.lat + 0.01, lng: daLat.lng)],
          ),
    );
    final region = RegionsRepo(store, null).save(MapRegion.circle(name: 'Quanh khách sạn', lat: daLat.lat, lng: daLat.lng, radiusM: 300));
    store.commit();

    await t.pumpWidget(app(TripCardPage(tripId: trip.id)));
    await frames(t, 40);
    expect(find.byKey(const ValueKey('trip-card-view')), findsOneWidget);
    expect(find.byKey(const ValueKey('card-total')), findsNothing, reason: 'mặc định không có số tiền');
    expect(find.byKey(const ValueKey('card-names')), findsNothing, reason: 'mặc định không có tên địa điểm');
    expect(find.byKey(const ValueKey('card-diagram')), findsOneWidget);
    expect(find.byKey(const ValueKey('card-dates')), findsOneWidget);
    expect(textOf(t, const ValueKey('card-hidden')), contains('Đã loại 1'), reason: 'siêu thị gần nhà (Tên nhạy cảm) bị loại');
    expect(find.descendant(of: find.byKey(const ValueKey('trip-card-view')), matching: find.textContaining('Siêu thị')), findsNothing);

    await tapKey(t, 'card-opt:amounts', 20);
    await tapKey(t, 'card-opt:names', 20);
    expect(textOf(t, const ValueKey('card-total')), startsWith('Tổng 250.000 ₫'));
    final names = textOf(t, const ValueKey('card-names'));
    expect(names, contains('Quán phở'));
    expect(names, isNot(contains('Siêu thị')), reason: 'tên trong vùng riêng tư không bao giờ lên thẻ');

    await tapKey(t, 'card-zone:${region.id}', 20);
    expect(PrivateZonesRepo(store, null).regionIds(), {region.id});
    expect(textOf(t, const ValueKey('card-names')), isNot(contains('Quán phở')));
    final hiddenNow = int.parse(RegExp(r'Đã loại (\d+)').firstMatch(textOf(t, const ValueKey('card-hidden')))!.group(1)!);
    expect(hiddenNow, greaterThan(1), reason: 'vùng đã lưu được đánh dấu riêng tư → loại thêm điểm / tên trong vùng');

    expect(saver.saved, isEmpty, reason: 'không tự lưu / chia sẻ');
    await tapKey(t, 'card-export', 40);
    expect(saver.saved, hasLength(1));
    final out = saver.saved.single;
    expect(out.mime, 'image/png');
    expect(out.name, isNot(contains('Lạt')));
    expect(pngChunkTypes(out.bytes).toSet().difference(keptPngChunks), isEmpty, reason: 'ảnh xuất không còn tEXt / tIME');
    expect(pngChunkTypes(out.bytes), isNot(contains('tEXt')));

    // Ẩn số tiền → công tắc "Số tiền" bị khoá, thẻ không có tiền.
    HomeLayout.of(store).copyWith(hideMoney: true).save(store);
    await t.pumpWidget(app(TripCardPage(key: const ValueKey('again'), tripId: trip.id)));
    await frames(t, 40);
    expect(t.widget<SwitchListTile>(find.byKey(const ValueKey('card-opt:amounts'))).onChanged, isNull);
    expect(find.byKey(const ValueKey('card-total')), findsNothing);
  });

  testWidgets('bản đồ Việt Nam: "Có giao dịch" khác "Đã ghé"; vé mua online không tô; đổi tài khoản không thấy chuyến cũ', (t) async {
    setSize(t);
    final x = fixture();
    // Vé online CÓ toạ độ (nơi bấm mua ở nhà) — vẫn không được tô vì là khoản đặt trước / online.
    store.put(E.transactions, {...store.get(E.transactions, x.ticket)!, 'latitude': 16.0544, 'longitude': 108.2022}, notify: false);
    final repo = TripsRepo(store, null);
    final trip = repo.save(
      repo
          .create(name: 'Đà Lạt', start: today.subtract(const Duration(days: 2)), end: today, currencyCode: 'VND', txIds: [x.pho, x.hotel])
          .withAdded([x.ticket], remote: true)
          .copyWith(
            visits: [TripVisit(id: 'v1', name: 'Hồ Xuân Hương', lat: 11.9416, lng: 108.4400)],
          ),
    );
    store.commit();
    await t.pumpWidget(app(const VietnamMapPage(hide: false)));
    await frames(t, 60);
    await t.tap(find.byKey(const ValueKey('vn-scope')));
    await frames(t, 30);
    expect(find.text('Có giao dịch (1)'), findsOneWidget, reason: 'hai khoản Đà Lạt cùng ô; vé online bỏ qua');
    expect(find.text('Đã ghé (1)'), findsOneWidget);
    expect(textOf(t, const ValueKey('vn-note')), contains('1 khoản bỏ qua'));
    await t.tap(find.byKey(const ValueKey('vn-mode')));
    await frames(t, 40);
    expect(find.byKey(ValueKey('vn-visit:${trip.id}:v1')), findsOneWidget);
    expect(find.text('2 khoản · không có nghĩa là đã ghé'), findsOneWidget);
    expect(find.textContaining('Đà Nẵng'), findsNothing);

    services.session.updateUser({'id': 'u2', 'userName': 'u2'});
    await frames(t, 40);
    expect(find.byKey(ValueKey('vn-visit:${trip.id}:v1')), findsNothing, reason: 'chuyến đi của hồ sơ cũ không mang sang tài khoản mới');
    expect(find.text('Đã ghé (0)'), findsOneWidget);
    await t.pumpWidget(app(TripDetailPage(key: const ValueKey('u2'), tripId: trip.id)));
    await frames(t, 40);
    expect(find.text('Không còn chuyến đi này'), findsOneWidget);
    services.session.updateUser({'id': '', 'userName': ''});
    expect(gpsCalls, isEmpty);
  });

  testWidgets('màn 320 dp, chữ 200%, theme tối: danh sách, chi tiết (3 tab), thẻ tổng kết, bản đồ Việt Nam không tràn', (t) async {
    setSize(t, 320, 640);
    final x = fixture();
    final repo = TripsRepo(store, null);
    final trip = repo.save(
      repo
          .create(
            name: 'Chuyến đi Đà Lạt cuối năm cùng gia đình',
            start: today.subtract(const Duration(days: 2)),
            end: today,
            budget: 3000000,
            dailyBudget: 500000,
            currencyCode: 'VND',
            txIds: [x.pho, x.hotel],
          )
          .withAdded([x.ticket], remote: true)
          .copyWith(
            visits: [TripVisit(id: 'v1', name: 'Hồ Xuân Hương', lat: 11.9416, lng: 108.4400)],
          ),
    );
    store.commit();
    await t.pumpWidget(app(const TripsPage(hide: false), textScale: 2, b: Brightness.dark));
    await frames(t, 60);
    await t.scrollUntilVisible(find.byKey(ValueKey('trip:${trip.id}')), 200, scrollable: find.byType(Scrollable).first);
    await frames(t, 20);
    await t.tap(find.byKey(ValueKey('trip:${trip.id}')));
    await frames(t, 60);
    expect(find.byKey(const ValueKey('trip-total')), findsOneWidget);
    for (final tab in ['Album', 'Khoản chi', 'Tổng quan']) {
      await t.tap(find.text(tab));
      await frames(t, 40);
    }
    await t.tap(find.byKey(const ValueKey('trip-menu')));
    await frames(t, 20);
    await t.tap(find.text('Thẻ tổng kết (xem trước, chọn trường)'));
    await frames(t, 60);
    expect(find.text('Thẻ tổng kết'), findsOneWidget);
    await t.scrollUntilVisible(find.byKey(const ValueKey('trip-card-view')), 200, scrollable: find.byType(Scrollable).first);
    await t.scrollUntilVisible(find.byKey(const ValueKey('card-opt:names')), 300, scrollable: find.byType(Scrollable).first);
    await frames(t, 20);
    t.state<NavigatorState>(find.byType(Navigator).first).pop();
    await frames(t, 40);
    await t.tap(find.byKey(const ValueKey('trip-menu')));
    await frames(t, 20);
    await t.tap(find.text('Bản đồ Việt Nam'));
    await frames(t, 60);
    expect(find.byKey(const ValueKey('vn-note')), findsOneWidget);
    await t.tap(find.byKey(const ValueKey('vn-mode')));
    await frames(t, 40);
    expect(find.byKey(const ValueKey('vn-list')), findsOneWidget);
    expect(t.takeException(), isNull);
  });
}
