// Chọn địa điểm khi thêm / sửa giao dịch (plan §4, §8): từ chối GPS vẫn đặt ghim tay được, GPS về muộn không ghi đè ghim tay,
// huỷ giữ nguyên, tìm trong địa điểm đã lưu, chỉ nhập tên; form: chọn → lưu đủ 3 trường, bỏ → cả 3 trường rỗng;
// nhập lùi ngày không tự lấy GPS. GPS và tile giả lập — không gọi dịch vụ thật, không dùng dữ liệu cá nhân thật.
import 'dart:async';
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
import 'package:lht_money/data/map/map_tiles.dart';
import 'package:lht_money/features/map/location_picker.dart';
import 'package:lht_money/features/map/map_base.dart';
import 'package:lht_money/features/transactions.dart';
import 'package:lht_money/providers.dart';

final png = base64Decode('iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mNkYPhfDwAChwGA60e6kgAAAABJRU5ErkJggg==');

void main() {
  late LocalStore store;
  late Directory dir;
  late String acc, food;
  final gpsCalls = <String>[];
  final now = DateTime.now();

  setUpAll(() async {
    await initializeDateFormatting('vi');
    dir = await Directory.systemTemp.createTemp('lht_loc_picker');
    Hive.init(dir.path);
  });

  setUp(() async {
    store = LocalStore();
    await store.initForTest(filesDir: '${dir.path}/f');
    services = Services.forTest(store);
    for (final t in store.all(E.transactions).toList()) {
      store.remove(E.transactions, t['id'] as String, notify: false);
    }
    if (store.all(E.accounts).isEmpty) {
      store.put(E.appSettings, {'id': 's', 'baseCurrencyCode': 'VND', 'financeMonthStartDay': 1, 'firstDayOfWeek': 1});
      store.put(E.currencies, {'code': 'VND', 'name': 'VND', 'symbol': '₫', 'decimals': 0, 'symbolPosition': 1, 'isBase': true});
      final cash = store.put(E.accounts, {'name': 'Ví thử', 'type': 1, 'currencyCode': 'VND', 'openingBalance': 0})['id'];
      store.put(E.appSettings, {'id': 's', 'defaultAccountId': cash});
      store.put(E.categories, {'name': 'Ăn uống', 'type': 1, 'icon': 'restaurant'});
    }
    acc = store.all(E.accounts).first['id'] as String;
    food = store.all(E.categories).firstWhere((c) => c['type'] == 1)['id'] as String;
    store.setMeta('txAutoLocation', 'off');
    store.setMeta('txLocAsked', null);
    store.commit();

    TileClient.debugShared = TileClient(inner: MockClient((r) async => http.Response.bytes(png, 200, headers: {'content-type': 'image/png'})));
    MapTiles.providerFactory = () =>
        NetworkTileProvider(httpClient: TileClient.shared, silenceExceptions: true, cachingProvider: const DisabledMapCachingProvider());

    gpsCalls.clear();
    for (final ch in ['flutter.baseflow.com/geolocator', 'flutter.baseflow.com/geolocator_android']) {
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(MethodChannel(ch), (call) async {
        gpsCalls.add(call.method);
        return switch (call.method) {
          'isLocationServiceEnabled' => true,
          'checkPermission' => 0, // denied
          'requestPermission' => 1, // deniedForever: người dùng từ chối
          _ => null,
        };
      });
    }
  });

  tearDown(() {
    TileClient.debugShared = null;
    MapTiles.reset();
  });

  Widget app(Widget home) => ProviderScope(
    child: MaterialApp(
      theme: buildTheme(Brightness.light, AppColors.seeds.first),
      locale: const Locale('vi'),
      supportedLocales: const [Locale('vi')],
      localizationsDelegates: const [GlobalMaterialLocalizations.delegate, GlobalWidgetsLocalizations.delegate, GlobalCupertinoLocalizations.delegate],
      home: home,
    ),
  );

  Future<void> frames(WidgetTester t, [int n = 40]) async {
    for (var i = 0; i < n; i++) {
      await t.pump(const Duration(milliseconds: 16));
    }
  }

  void setSize(WidgetTester t) {
    t.view.physicalSize = const Size(390 * 3, 844 * 3);
    t.view.devicePixelRatio = 3;
    addTearDown(t.view.reset);
  }

  /// Màn có nút mở bộ chọn; kết quả ghi vào [out].
  Widget host(List<PickedLocation?> out, {CurrentLocationFetcher? fetch, String? name, double? lat, double? lng}) => Builder(
    builder: (ctx) => Scaffold(
      body: Center(
        child: FilledButton(
          onPressed: () async => out.add(await showLocationPicker(ctx, name: name, lat: lat, lng: lng, fetchCurrent: fetch)),
          child: const Text('mở'),
        ),
      ),
    ),
  );

  Future<void> tapMap(WidgetTester t, Offset delta) async {
    final c = t.getCenter(find.byType(FlutterMap));
    await t.tapAt(c + delta);
    await frames(t, 20);
  }

  testWidgets('từ chối GPS: mở màn không xin quyền; bấm "Vị trí hiện tại" bị từ chối → không ghim; vẫn đặt ghim tay được', (t) async {
    setSize(t);
    final out = <PickedLocation?>[];
    await t.pumpWidget(app(host(out)));
    await t.tap(find.text('mở'));
    await frames(t, 40);
    expect(find.byType(LocationPickerPage), findsOneWidget);
    expect(gpsCalls, isEmpty, reason: 'mở màn chọn / xem bản đồ không xin GPS');
    expect(find.text('© OpenStreetMap contributors'), findsOneWidget);

    await t.tap(find.byKey(const ValueKey('picker-gps')));
    await frames(t, 40);
    expect(gpsCalls, contains('requestPermission'));
    expect(find.byKey(const ValueKey('picker-pin')), findsNothing);

    await tapMap(t, const Offset(30, -20));
    expect(find.byKey(const ValueKey('picker-pin')), findsOneWidget);
    await t.tap(find.byKey(const ValueKey('picker-done')));
    await frames(t, 40);
    expect(out.single, isNotNull);
    expect(out.single!.lat, isNotNull);
    expect(out.single!.name, matches(RegExp(r'^-?\d+\.\d{5}, -?\d+\.\d{5}$')), reason: 'không có tên → nhãn toạ độ');
  });

  testWidgets('GPS trả về muộn sau khi người dùng đã chạm chọn điểm → giữ điểm chọn tay', (t) async {
    setSize(t);
    final out = <PickedLocation?>[];
    final gps = Completer<LocationResult?>();
    await t.pumpWidget(app(host(out, fetch: (_) => gps.future)));
    await t.tap(find.text('mở'));
    await frames(t, 40);
    await t.tap(find.byKey(const ValueKey('picker-gps')));
    await frames(t, 5);
    await tapMap(t, const Offset(-40, 25));
    final manual = t.widget<MarkerLayer>(find.byType(MarkerLayer)).markers.single.point;
    gps.complete(const LocationResult(address: 'Chỗ GPS', latitude: 10.5, longitude: 106.5));
    await frames(t, 30);
    expect(t.widget<MarkerLayer>(find.byType(MarkerLayer)).markers.single.point, manual);
    expect(find.text('Chỗ GPS'), findsNothing, reason: 'tên địa chỉ GPS muộn cũng không ghi đè');
    await t.tap(find.byKey(const ValueKey('picker-done')));
    await frames(t, 40);
    expect(out.single!.lat, manual.latitude);
    expect(out.single!.lng, manual.longitude);
  });

  testWidgets('huỷ → null (giữ nguyên trạng thái cũ); chỉ nhập tên → không có toạ độ', (t) async {
    setSize(t);
    final out = <PickedLocation?>[];
    await t.pumpWidget(app(host(out, name: 'Cũ', lat: 21, lng: 105)));
    await t.tap(find.text('mở'));
    await frames(t, 40);
    await t.tap(find.byTooltip('Huỷ'));
    await frames(t, 40);
    expect(out, [null]);

    await t.pumpWidget(app(host(out)));
    await t.tap(find.text('mở'));
    await frames(t, 40);
    await t.enterText(find.byKey(const ValueKey('place-name')), 'Quán nhập tay');
    FocusManager.instance.primaryFocus?.unfocus();
    await frames(t, 30);
    await t.tap(find.byKey(const ValueKey('picker-done')));
    await frames(t, 40);
    expect(out.last!.name, 'Quán nhập tay');
    expect(out.last!.lat, isNull);
  });

  testWidgets('tìm trong địa điểm đã lưu trên máy (không gọi dịch vụ tìm kiếm) → dùng toạ độ đã lưu', (t) async {
    setSize(t);
    store.put(E.transactions, {
      'type': 1,
      'amount': 30000,
      'currencyCode': 'VND',
      'accountId': acc,
      'categoryId': food,
      'occurredAt': now.toIso8601String(),
      'location': 'Phở thử nghiệm',
      'latitude': 21.031,
      'longitude': 105.852,
    });
    final out = <PickedLocation?>[];
    await t.pumpWidget(app(host(out)));
    await t.tap(find.text('mở'));
    await frames(t, 40);
    await t.tap(find.byKey(const ValueKey('place-name')));
    await t.enterText(find.byKey(const ValueKey('place-name')), 'pho thu');
    await frames(t, 20);
    await t.tap(find.widgetWithText(ListTile, 'Phở thử nghiệm'));
    await frames(t, 40);
    await t.tap(find.byKey(const ValueKey('picker-done')));
    await frames(t, 40);
    expect(out.single!.name, 'Phở thử nghiệm');
    expect(out.single!.lat, 21.031);
    expect(out.single!.lng, 105.852);
  });

  group('form giao dịch', () {
    String seed({String? location, double? lat, double? lng}) =>
        store.put(E.transactions, {
              'type': 1,
              'amount': 45000,
              'currencyCode': 'VND',
              'accountId': acc,
              'categoryId': food,
              'categoryName': 'Ăn uống',
              'occurredAt': now.subtract(const Duration(days: 3)).toIso8601String(),
              'location': location,
              'latitude': lat,
              'longitude': lng,
            })['id']
            as String;

    Future<void> save(WidgetTester t) async {
      await t.tap(find.descendant(of: find.byType(TransactionEditPage), matching: find.byIcon(Icons.check_rounded)).last, warnIfMissed: false);
      await frames(t, 90);
    }

    testWidgets('sửa giao dịch cũ: chọn điểm trên bản đồ → lưu đủ tên + vĩ độ + kinh độ; không xin GPS', (t) async {
      setSize(t);
      final id = seed();
      await t.pumpWidget(app(TransactionEditPage(id: id)));
      await frames(t, 40);
      await t.ensureVisible(find.byKey(const ValueKey('tx-location')));
      await t.tap(find.byKey(const ValueKey('tx-location')));
      await frames(t, 40);
      await tapMap(t, const Offset(10, 10));
      await t.tap(find.byKey(const ValueKey('picker-done')));
      await frames(t, 40);
      expect(find.byType(LocationPickerPage), findsNothing);
      await save(t);
      final rec = store.get(E.transactions, id)!;
      expect(rec['latitude'], isA<double>());
      expect(rec['longitude'], isA<double>());
      expect(rec['location'], isNotEmpty);
      expect(gpsCalls, isEmpty, reason: 'giao dịch cũ không tự lấy vị trí hiện tại');
    });

    testWidgets('bỏ vị trí → cả ba trường rỗng khi lưu', (t) async {
      setSize(t);
      final id = seed(location: 'Quán cũ', lat: 21.0, lng: 105.0);
      await t.pumpWidget(app(TransactionEditPage(id: id)));
      await frames(t, 40);
      await t.ensureVisible(find.byTooltip('Bỏ vị trí'));
      await t.tap(find.byTooltip('Bỏ vị trí'));
      await frames(t, 20);
      await save(t);
      final rec = store.get(E.transactions, id)!;
      expect(rec['location'], isNull);
      expect(rec['latitude'], isNull);
      expect(rec['longitude'], isNull);
    });

    for (final keep in [false, true]) {
      testWidgets('mẫu định kỳ mới: ${keep ? 'bật "Gắn địa điểm cho các kỳ sau" → mẫu có địa điểm' : 'mặc định không sao chép vị trí vào mẫu'}', (t) async {
        setSize(t);
        for (final r in store.all(E.recurringRules).toList()) {
          store.remove(E.recurringRules, r['id'] as String, notify: false);
        }
        await t.pumpWidget(
          app(
            TransactionEditPage(
              preset: {'amount': 52000, 'categoryName': 'Ăn uống', 'location': 'Quán thử', 'latitude': 21.0, 'longitude': 105.0, 'noCamera': true},
            ),
          ),
        );
        await frames(t, 40);
        await t.scrollUntilVisible(
          find.text('Không lặp'),
          200,
          scrollable: find
              .descendant(
                of: find.byType(TransactionEditPage),
                matching: find.byWidgetPredicate((w) => w is Scrollable && w.axisDirection == AxisDirection.down),
              )
              .first,
        );
        final chips = Scrollable.of(t.element(find.text('Không lặp'))).position;
        chips.jumpTo(chips.maxScrollExtent);
        await frames(t, 10);
        await t.tap(find.text('Hằng tháng'));
        await frames(t, 20);
        if (keep) {
          await t.ensureVisible(find.text('Gắn địa điểm này cho các kỳ sau'));
          await t.tap(find.text('Gắn địa điểm này cho các kỳ sau'));
          await frames(t, 20);
        }
        await save(t);
        final saved = store.all(E.transactions).where((m) => m['amount'] == 52000 && m['deletedAt'] == null).single;
        expect(saved['latitude'], 21.0, reason: 'bản thân giao dịch vẫn giữ địa điểm');
        final rule = store.all(E.recurringRules).where((r) => r['deletedAt'] == null).single;
        final tpl = jsonDecode(rule['templateJson'] as String) as Map;
        expect(tpl.containsKey('location'), keep);
        expect(tpl.containsKey('latitude'), keep);
      });
    }

    testWidgets('giao dịch mới nhập lùi ngày: không tự lấy GPS; giao dịch mới hôm nay thì có thử (bị từ chối → không gắn)', (t) async {
      setSize(t);
      store.setMeta('txAutoLocation', null); // bật tự gắn
      final yesterday = DateTime(now.year, now.month, now.day - 1);
      await t.pumpWidget(app(TransactionEditPage(preset: {'date': yesterday})));
      await frames(t, 80);
      expect(gpsCalls, isEmpty, reason: 'khoản nhập lùi ngày không gắn vị trí hiện tại');

      await t.pumpWidget(app(const TransactionEditPage(key: ValueKey('today'))));
      await frames(t, 80);
      expect(gpsCalls, isNotEmpty, reason: 'đối chứng: kênh GPS giả có được gọi');
      expect(find.text('Thêm địa điểm (chọn trên bản đồ)'), findsOneWidget, reason: 'từ chối quyền → không gắn vị trí');
    });
  });
}
