// Thời tiết theo vị trí (WT* kho, WW* giao diện). Toàn bộ dùng máy chủ giả + bộ định vị giả — không vị trí thật, không mạng thật.
// WT01 chưa chọn → không GPS, không mạng · WT02 đã cấp quyền GPS cho giao dịch nhưng chưa đồng ý → không lấy vị trí
// WT03 đồng ý → xin quyền một lần, payload chỉ có tọa độ làm tròn, nhãn "Gần …", không ghi tọa độ vào Hive
// WT04 chọn tay → không quyền, không tự quay lại GPS · WT05 đổi A → B khi A về muộn · WT06 từ chối vĩnh viễn không hỏi lại
// WT07 GPS tắt / quá hạn · WT08 mất mạng / máy chủ cũ / tắt / 429 / lỗi giữ bản cùng nơi · WT09 ngừng dùng vị trí
// WT10 đổi tài khoản / đăng xuất · WT11 quyền bị thu hồi khi mở lại · WT12 mẫu GPS 15 phút
// WW01 màn chưa chọn · WW02 hộp đồng ý trước quyền · WW03 dữ liệu ở 320/360/390 × chữ 1.0/1.3/2.0 × sáng/tối/Midnight
// WW04 Trang chủ: mặc định tắt, bố cục cũ giữ thứ tự, xem trước không gọi mạng · WW05 Menu · WW06 thẻ Trang chủ bật
import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hive_ce/hive.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'package:lht_money/core/theme.dart';
import 'package:lht_money/data/home_style.dart';
import 'package:lht_money/data/local_store.dart';
import 'package:lht_money/data/session.dart';
import 'package:lht_money/data/weather.dart';
import 'package:lht_money/data/weather_places.dart';
import 'package:lht_money/features/home.dart';
import 'package:lht_money/features/registry.dart';
import 'package:lht_money/features/weather.dart';
import 'package:lht_money/providers.dart';

typedef _Reply = ({int status, Object? data, String? code});

class _Api implements HttpClientAdapter {
  final calls = <String>[];
  final weatherBodies = <Map<String, dynamic>>[];

  /// Giữ phản hồi thời tiết theo vĩ độ (để trả ngược thứ tự).
  final held = <double, Completer<void>>{};
  _Reply Function(double lat, double lon) weather = (lat, lon) => (status: 200, data: forecastJson(temp: lat), code: null);
  bool offline = false;

  @override
  Future<ResponseBody> fetch(RequestOptions o, Stream<Uint8List>? requestStream, Future<void>? cancelFuture) async {
    final path = o.uri.path.replaceFirst('/api/v1', '');
    calls.add('${o.method} $path');
    _Reply r = (status: 200, data: null, code: null);
    if (path == '/weather/forecast') {
      final body = (o.data is String ? jsonDecode(o.data as String) : o.data) as Map;
      weatherBodies.add(body.cast<String, dynamic>());
      final lat = (body['latitude'] as num).toDouble(), lon = (body['longitude'] as num).toDouble();
      if (held[lat] case final c?) await c.future;
      if (offline) throw DioException.connectionError(requestOptions: o, reason: 'offline');
      r = weather(lat, lon);
    }
    return ResponseBody.fromString(
      jsonEncode({
        'success': r.status == 200,
        'data': r.data,
        'error': r.status == 200 ? null : {'code': r.code ?? 'ERR', 'message': 'Lỗi ${r.status}'},
      }),
      r.status,
      headers: {
        Headers.contentTypeHeader: ['application/json'],
      },
    );
  }

  @override
  void close({bool force = false}) {}
}

class _Loc implements WeatherLocator {
  bool enabled = true;
  WeatherPermission perm = WeatherPermission.granted;
  WeatherPermission onRequest = WeatherPermission.granted;
  ({double lat, double lon}) pos = (lat: 21.0349, lon: 105.8512);
  bool fail = false;
  int checks = 0, asks = 0, locates = 0, settings = 0, serviceChecks = 0;

  @override
  Future<bool> serviceEnabled() async {
    serviceChecks++;
    return enabled;
  }

  @override
  Future<WeatherPermission> check() async {
    checks++;
    return perm;
  }

  @override
  Future<WeatherPermission> request() async {
    asks++;
    perm = onRequest;
    return perm;
  }

  @override
  Future<({double lat, double lon})> current(Duration timeout) async {
    locates++;
    if (fail) throw TimeoutException('gps');
    return pos;
  }

  @override
  Future<void> openAppSettings() async => settings++;
  @override
  Future<void> openLocationSettings() async => settings++;

  int get touches => checks + asks + locates + serviceChecks;
}

/// Dữ liệu (phần data) như máy chủ trả: 24 giờ từ giờ tròn kế tiếp, 7 ngày, giờ Hà Nội.
Map<String, dynamic> forecastJson({double temp = 26, bool stale = false, int hours = 24}) {
  final now = DateTime.now().toUtc();
  final first = DateTime.utc(now.year, now.month, now.day, now.hour + 1);
  final local = now.add(const Duration(hours: 7));
  return {
    'timezone': 'Asia/Bangkok',
    'utcOffsetSeconds': 25200,
    'fetchedAtUtc': now.toIso8601String(),
    'isStale': stale,
    'source': {'name': 'Open-Meteo', 'url': 'https://open-meteo.com/'},
    'current': {
      'timeUtc': now.toIso8601String(),
      'temperatureC': temp,
      'feelsLikeC': 28.1,
      'humidityPct': 75,
      'windKmh': 11,
      'precipitationMm': 0.2,
      'condition': 'partly_cloudy',
      'descriptionVi': 'Có mây',
      'isDay': true,
    },
    'hourly': [
      for (var i = 0; i < hours; i++)
        {
          'timeUtc': first.add(Duration(hours: i)).toIso8601String(),
          'temperatureC': 20 + i,
          'rainChancePct': i == 0 ? 65 : null,
          'condition': i.isEven ? 'showers' : 'unknown',
          'descriptionVi': i.isEven ? 'Mưa rào' : 'Chưa rõ',
          'isDay': i < 6,
        },
    ],
    'daily': [
      for (var i = 0; i < 7; i++)
        {
          'dateLocal': DateTime.utc(local.year, local.month, local.day + i).toIso8601String().substring(0, 10),
          'minC': i == 3 ? null : 19,
          'maxC': 28,
          'rainChanceMaxPct': 70,
          'uvMax': 5,
          'sunriseUtc': DateTime.utc(local.year, local.month, local.day + i - 1, 23, 20).toIso8601String(),
          'sunsetUtc': DateTime.utc(local.year, local.month, local.day + i, 10, 15).toIso8601String(),
          'condition': 'thunderstorm',
          'descriptionVi': 'Dông',
        },
    ],
  };
}

void main() {
  late _Api api;
  late LocalStore store;
  late _Loc loc;

  setUpAll(() async {
    await initializeDateFormatting('vi');
    final dir = await Directory.systemTemp.createTemp('lht_weather');
    Hive.init(dir.path);
  });

  setUp(() async {
    store = LocalStore();
    await store.initForTest();
    services = Services.forTest(store);
    services.api.saveTokens({
      'accessToken': 'a',
      'refreshToken': 'r',
      'user': {'id': 'me', 'displayName': 'Tôi'},
    });
    services.session.updateUser({'id': 'me', 'displayName': 'Tôi'});
    store.setMeta(WeatherPrefs.keyOf('me'), null);
    store.setMeta(WeatherPrefs.keyOf('other'), null);
    api = _Api();
    services.api.testAdapter = api;
    loc = _Loc();
    weatherLocatorFactory = () => loc;
  });

  WeatherStore make([String? user = 'me']) => WeatherStore(services.api, store, userId: user, locator: loc, observeLifecycle: false);

  Future<void> idle() async {
    for (var i = 0; i < 10; i++) {
      await Future<void>.delayed(Duration.zero);
    }
  }

  // ─────────────────────────────────────────── Kho
  group('Kho thời tiết', () {
    test('WT01 chưa chọn nơi: ensure không lấy vị trí, không gọi mạng', () async {
      final w = make();
      expect(w.needsSetup, isTrue);
      await w.ensure();
      await w.ensure(force: true);
      expect(loc.touches, 0);
      expect(api.weatherBodies, isEmpty);
    });

    test('WT02 đã cấp quyền GPS cho giao dịch nhưng chưa đồng ý thời tiết / đồng ý bản cũ → không lấy vị trí', () async {
      loc.perm = WeatherPermission.granted;
      WeatherPrefs(mode: WeatherMode.gps, consentVersion: weatherConsentVersion - 1).save(store, 'me');
      final w = make();
      await w.ensure();
      expect(w.issue, WeatherIssue.needConsent);
      expect(loc.touches, 0);
      expect(api.weatherBodies, isEmpty);
    });

    test('WT03 đồng ý → xin quyền một lần → payload chỉ có tọa độ làm tròn; không lưu tọa độ trong Hive', () async {
      loc.perm = WeatherPermission.denied;
      final w = make();
      await w.useGps();
      expect(loc.asks, 1);
      expect(api.weatherBodies.single, {'latitude': 21.03, 'longitude': 105.85});
      expect(w.spot!.label, 'Gần Hà Nội');
      expect(w.forecast!.current!.temperature, 21.03);
      expect(w.prefs.mode, WeatherMode.gps);
      expect(w.prefs.consented, isTrue);
      final saved = store.meta(WeatherPrefs.keyOf('me'))!;
      expect(saved, isNot(contains('21.0')));
      expect(saved, isNot(contains('105.8')));
      // Xa mọi trung tâm trong danh mục → "Khu vực hiện tại"
      loc.pos = (lat: 15.0, lon: 112.0);
      await w.ensure(force: true);
      expect(w.spot!.label, 'Khu vực hiện tại');
      expect(api.weatherBodies.last, {'latitude': 15.0, 'longitude': 112.0});
    });

    test('WT04 chọn tay: không quyền / GPS; mở lại vẫn chọn tay, không tự về GPS', () async {
      final w = make();
      await w.chooseManual('vn-hcm');
      expect(api.weatherBodies.single, {'latitude': 10.78, 'longitude': 106.7});
      expect(loc.touches, 0);
      expect(w.forecast, isNotNull);
      final again = make();
      expect(again.prefs.mode, WeatherMode.manual);
      await again.ensure();
      expect(loc.touches, 0);
      expect(again.spot!.place!.code, 'vn-hcm');
    });

    test('WT05 đổi nhanh A → B, A về sau B: không đè B', () async {
      final w = make();
      final a = weatherPlaceByCode('vn-hanoi')!, b = weatherPlaceByCode('vn-danang')!;
      api.held[a.lat] = Completer<void>();
      final fa = w.chooseManual(a.code);
      await idle();
      await w.chooseManual(b.code);
      expect(w.forecast!.current!.temperature, b.lat);
      api.held[a.lat]!.complete();
      await fa;
      await idle();
      expect(w.spot!.place!.code, b.code);
      expect(w.forecast!.current!.temperature, b.lat);
      expect(w.loading, isFalse);
    });

    test('WT06 từ chối vĩnh viễn: báo chặn, không hỏi lại khi mở lại', () async {
      loc.perm = WeatherPermission.denied;
      loc.onRequest = WeatherPermission.deniedForever;
      final w = make();
      await w.useGps();
      expect(w.issue, WeatherIssue.deniedForever);
      expect(loc.asks, 1);
      expect(api.weatherBodies, isEmpty);
      await w.ensure();
      await w.ensure(force: true);
      expect(loc.asks, 1, reason: 'không lặp hộp thoại quyền');
      await w.openAppSettings();
      expect(loc.settings, 1);
      expect(w.prefs.mode, WeatherMode.gps, reason: 'không tự đổi chế độ người dùng chọn');
    });

    test('WT07 GPS tắt → gpsOff; quá hạn lấy vị trí → locateFailed; cả hai không gọi mạng', () async {
      loc.enabled = false;
      final w = make();
      await w.useGps();
      expect(w.issue, WeatherIssue.gpsOff);
      expect(loc.asks, 0);
      loc.enabled = true;
      loc.fail = true;
      await w.ensure(force: true);
      expect(w.issue, WeatherIssue.locateFailed);
      expect(api.weatherBodies, isEmpty);
    });

    test('WT08 mất mạng / máy chủ cũ / tắt / 429: không crash; lỗi khi đã có bản cùng nơi thì giữ bản đó', () async {
      final w = make();
      api.offline = true;
      await w.chooseManual('vn-hanoi');
      expect(w.issue, WeatherIssue.offline);
      expect(w.forecast, isNull);
      api.offline = false;
      api.weather = (_, _) => (status: 404, data: null, code: 'NOT_FOUND');
      await w.ensure(force: true);
      expect(w.issue, WeatherIssue.oldServer);
      api.weather = (_, _) => (status: 503, data: null, code: 'WEATHER_DISABLED');
      await w.ensure(force: true);
      expect(w.issue, WeatherIssue.disabled);
      api.weather = (lat, _) => (status: 200, data: forecastJson(temp: lat), code: null);
      await w.ensure(force: true);
      expect(w.forecast, isNotNull);
      api.weather = (_, _) => (status: 429, data: null, code: 'RATE_LIMITED');
      await w.ensure(force: true);
      expect(w.issue, WeatherIssue.rateLimited);
      expect(w.forecast, isNotNull, reason: 'vẫn là đúng nơi đang xem');
      api.weather = (_, _) => (status: 503, data: null, code: 'WEATHER_UNAVAILABLE');
      await w.chooseManual('vn-camau');
      expect(w.issue, WeatherIssue.unavailable);
      expect(w.forecast, isNull, reason: 'không hiện dự báo Hà Nội cho Cà Mau');
    });

    test('WT09 ngừng dùng vị trí: xoá mẫu + dự báo GPS, kết quả đến muộn bị bỏ, về địa điểm chọn tay', () async {
      final w = make();
      await w.chooseManual('vn-hue');
      await w.useGps();
      expect(w.spot!.gps, isTrue);
      api.held[21.03] = Completer<void>();
      final late = w.ensure(force: true);
      await idle();
      await w.stopUsingLocation();
      api.held[21.03]!.complete();
      await late;
      await idle();
      expect(w.prefs.consented, isFalse);
      expect(w.prefs.mode, WeatherMode.manual);
      expect(w.spot!.gps, isFalse);
      expect(w.forecast!.current!.temperature, weatherPlaceByCode('vn-hue')!.lat);
      // Chưa từng chọn tay → về màn chọn
      store.setMeta(WeatherPrefs.keyOf('me'), null);
      final g = make();
      await g.useGps();
      await g.stopUsingLocation();
      expect(g.needsSetup, isTrue);
      expect(g.forecast, isNull);
    });

    test('WT10 đổi tài khoản: kho mới theo tài khoản, phản hồi của kho cũ bị bỏ; đăng xuất → không gọi gì', () async {
      final c = ProviderContainer();
      addTearDown(c.dispose);
      final first = c.read(weatherProvider);
      await first.chooseManual('vn-hanoi');
      api.held[weatherPlaceByCode('vn-danang')!.lat] = Completer<void>();
      final pending = first.chooseManual('vn-danang');
      await idle();
      services.session.updateUser({'id': 'other', 'displayName': 'B'});
      await idle();
      final second = c.read(weatherProvider);
      expect(identical(first, second), isFalse);
      expect(second.userId, 'other');
      expect(second.needsSetup, isTrue, reason: 'lựa chọn theo tài khoản');
      expect(second.forecast, isNull);
      api.held.values.first.complete();
      await pending;
      expect(second.forecast, isNull);
      final out = make(null);
      await out.ensure(force: true);
      await out.useGps();
      expect(out.forecast, isNull);
      expect(api.weatherBodies.length, 2);
    });

    test('WT11 quyền bị thu hồi khi mở lại: không hỏi, ngừng GPS, xoá dự báo theo GPS, giữ chế độ', () async {
      final w = make();
      await w.useGps();
      expect(w.forecast, isNotNull);
      loc.perm = WeatherPermission.denied;
      await w.ensure();
      expect(w.issue, WeatherIssue.denied);
      expect(loc.asks, 0);
      expect(w.forecast, isNull);
      expect(w.spot, isNull);
      expect(w.prefs.mode, WeatherMode.gps);
    });

    test('WT12 mẫu GPS dùng lại trong 15 phút; quá 15 phút hoặc bấm cập nhật → lấy lại', () async {
      var now = DateTime(2026, 12, 12, 10);
      final w = WeatherStore(services.api, store, userId: 'me', locator: loc, clock: () => now, observeLifecycle: false);
      await w.useGps();
      expect(loc.locates, 1);
      now = now.add(const Duration(minutes: 10));
      await w.ensure();
      expect(loc.locates, 1);
      expect(api.weatherBodies.length, 1);
      now = now.add(const Duration(minutes: 6));
      loc.pos = (lat: 10.776, lon: 106.701);
      await w.ensure();
      expect(loc.locates, 2);
      expect(api.weatherBodies.last, {'latitude': 10.78, 'longitude': 106.7});
      expect(w.spot!.label, 'Gần TP. Hồ Chí Minh');
      await w.ensure(force: true);
      expect(loc.locates, 3);
    });

    test('danh mục: 34 tỉnh, mã không trùng, tìm không dấu theo tên mới / cũ / trung tâm, tọa độ trong lãnh thổ VN', () {
      expect(weatherPlaces.length, 34);
      expect(weatherPlaces.map((p) => p.code).toSet().length, 34);
      for (final p in weatherPlaces) {
        expect(p.lat, inInclusiveRange(8.4, 23.4), reason: p.name);
        expect(p.lon, inInclusiveRange(102.1, 109.5), reason: p.name);
        expect(weatherRound(p.lat), p.lat);
      }
      expect(searchWeatherPlaces('ho chi minh').single.code, 'vn-hcm');
      expect(searchWeatherPlaces('vung tau').single.code, 'vn-hcm');
      expect(searchWeatherPlaces('da lat').single.code, 'vn-lamdong');
      expect(searchWeatherPlaces('THANH HOA').single.code, 'vn-thanhhoa');
      expect(weatherRound(-0.001), 0);
      expect(weatherRound(-0.001).isNegative, isFalse);
    });
  });

  // ─────────────────────────────────────────── Giao diện
  Widget app(Widget child, {double width = 390, double scale = 1, Brightness brightness = Brightness.light, HomeStyle? style}) => ProviderScope(
    child: MaterialApp(
      theme: buildTheme(brightness, AppColors.seeds.first, style: style ?? HomeStyle.defaults),
      home: Builder(
        builder: (c) => MediaQuery(
          data: MediaQuery.of(c).copyWith(textScaler: TextScaler.linear(scale), size: Size(width, 900)),
          child: Align(
            alignment: Alignment.topLeft,
            child: SizedBox(width: width, height: 900, child: child),
          ),
        ),
      ),
    ),
  );

  Future<void> settle(WidgetTester t, [int n = 20]) async {
    for (var i = 0; i < n; i++) {
      await t.pump(const Duration(milliseconds: 30));
    }
  }

  group('Giao diện', () {
    testWidgets('WW01 màn chưa chọn nơi: hai lựa chọn, không GPS, không mạng', (t) async {
      await t.pumpWidget(app(const WeatherPage()));
      await settle(t);
      expect(find.byKey(const ValueKey('setupGps')), findsOneWidget);
      expect(find.byKey(const ValueKey('setupManual')), findsOneWidget);
      expect(loc.touches, 0);
      expect(api.weatherBodies, isEmpty);
    });

    testWidgets('WW02 bấm "Dùng vị trí hiện tại": hộp giải thích hiện TRƯỚC (dù đã có quyền); Quay lại → không gì; Đồng ý → lấy vị trí', (t) async {
      loc.perm = WeatherPermission.granted;
      await t.pumpWidget(app(const WeatherPage()));
      await settle(t);
      await t.tap(find.byKey(const ValueKey('setupGps')));
      await settle(t);
      expect(find.byKey(const ValueKey('weatherConsent')), findsOneWidget);
      expect(find.textContaining('Open-Meteo có thể lưu tọa độ trong nhật ký kỹ thuật đến 90 ngày'), findsOneWidget);
      expect(loc.touches, 0);
      await t.tap(find.text('Quay lại'));
      await settle(t);
      expect(loc.touches, 0);
      expect(api.weatherBodies, isEmpty);

      await t.tap(find.byKey(const ValueKey('setupGps')));
      await settle(t);
      await t.tap(find.text('Đồng ý và dùng vị trí'));
      await settle(t, 30);
      expect(loc.locates, 1);
      expect(api.weatherBodies.single, {'latitude': 21.03, 'longitude': 105.85});
      expect(find.text('Gần Hà Nội'), findsOneWidget);
    });

    testWidgets('WW02b "Chọn địa điểm" trong hộp đồng ý → danh mục, tìm không dấu, chọn → dự báo điểm đại diện', (t) async {
      await t.pumpWidget(app(const WeatherPage()));
      await settle(t);
      await t.tap(find.byKey(const ValueKey('setupManual')));
      await settle(t);
      await t.enterText(find.byKey(const ValueKey('weatherPlaceSearch')), 'da nang');
      await settle(t);
      await t.tap(find.byKey(const ValueKey('place:vn-danang')));
      await settle(t, 30);
      expect(loc.touches, 0);
      expect(find.text('Dự báo cho điểm đại diện: Đà Nẵng'), findsOneWidget);
    });

    for (final w in [320.0, 360.0, 390.0]) {
      for (final s in [1.0, 1.3, 2.0]) {
        for (final (name, b, style) in [
          ('sáng', Brightness.light, null),
          ('tối', Brightness.dark, null),
          ('Midnight', Brightness.dark, const HomeStyle(preset: HomeStyle.midnight)),
        ]) {
          testWidgets('WW03 ${w.toInt()}dp × chữ $s × $name: đủ hiện tại / 24 giờ / 7 ngày / nguồn, không tràn', (t) async {
            t.view.physicalSize = Size(w * 3, 900 * 3);
            t.view.devicePixelRatio = 3;
            addTearDown(t.view.reset);
            WeatherPrefs(mode: WeatherMode.manual, placeCode: 'vn-thanhhoa').save(store, 'me');
            api.weather = (lat, _) => (status: 200, data: forecastJson(temp: 26.4, stale: true), code: null);
            await t.pumpWidget(app(const WeatherPage(), width: w, scale: s, brightness: b, style: style));
            await settle(t, 30);
            expect(t.takeException(), isNull);
            expect(find.text('Thanh Hóa'), findsOneWidget);
            expect(find.text('26°'), findsWidgets);
            expect(find.textContaining('Dữ liệu cũ'), findsWidgets);
            await t.scrollUntilVisible(find.byKey(const ValueKey('weatherHours')), 200, scrollable: find.byType(Scrollable).first);
            await settle(t, 5);
            final hours = find.descendant(of: find.byKey(const ValueKey('weatherHours')), matching: find.byType(Semantics));
            expect(hours, findsAtLeastNWidgets(24));
            await t.scrollUntilVisible(find.byKey(const ValueKey('weatherSource')), 300, scrollable: find.byType(Scrollable).first);
            await settle(t, 5);
            expect(find.text('Hôm nay'), findsOneWidget);
            expect(find.text('Weather data by Open-Meteo'), findsOneWidget);
            expect(t.takeException(), isNull);
          });
        }
      }
    }

    testWidgets('WW03b giá trị thiếu hiện "—", mã lạ hiện "Chưa rõ" (không thành 0 / trời nắng)', (t) async {
      WeatherPrefs(mode: WeatherMode.manual, placeCode: 'vn-hanoi').save(store, 'me');
      api.weather = (_, _) {
        final f = jsonDecode(jsonEncode(forecastJson())) as Map<String, dynamic>;
        (f['current'] as Map)['temperatureC'] = null;
        (f['current'] as Map)['condition'] = 'unknown';
        (f['current'] as Map)['descriptionVi'] = 'Chưa rõ';
        return (status: 200, data: f, code: null);
      };
      await t.pumpWidget(app(const WeatherPage()));
      await settle(t, 30);
      expect(find.text('—'), findsWidgets);
      expect(find.text('Chưa rõ'), findsWidgets);
      expect(find.text('0°'), findsNothing);
    });

    test('WW04 Trang chủ: khối Thời tiết mặc định tắt; bố cục cũ giữ thứ tự, thêm ngay sau Tiện ích và vẫn tắt', () {
      expect(HomeLayout.defaults().hidden, contains('weather'));
      expect(HomeLayout.byId['weather']!.group, 'Tiện ích');
      final old = HomeLayout.fromJson({
        'order': ['recent', 'utilities', 'balance', 'quick'],
        'hidden': <String>[],
      });
      expect(old.order.where(const {'recent', 'utilities', 'weather', 'balance', 'quick'}.contains).toList(), ['recent', 'utilities', 'weather', 'balance', 'quick']);
      expect(old.hidden, containsAll(['alert', 'spendtoday', 'upcoming']), reason: 'khối mới không tự hiện');
      expect(old.hidden, contains('weather'));
      final on = old.copyWith(hidden: {...old.hidden}..remove('weather'));
      expect(HomeLayout.fromJson(on.toJson()).hidden, isNot(contains('weather')));
    });

    testWidgets('WW04b xem trước bố cục có khối Thời tiết: mẫu tĩnh, không GPS, không mạng', (t) async {
      t.view.physicalSize = const Size(360 * 3, 1400 * 3);
      t.view.devicePixelRatio = 3;
      addTearDown(t.view.reset);
      WeatherPrefs(mode: WeatherMode.gps, consentVersion: weatherConsentVersion).save(store, 'me');
      final layout = HomeLayout(
        order: ['weather', ...HomeLayout.labels.keys.where((k) => k != 'weather')],
        hidden: HomeLayout.labels.keys.where((k) => k != 'weather').toSet(),
      );
      await t.pumpWidget(app(HomePage(previewLayout: layout)));
      await settle(t, 30);
      expect(find.text('Thời tiết'), findsOneWidget);
      expect(find.text('Có mây'), findsOneWidget);
      expect(loc.touches, 0);
      expect(api.weatherBodies, isEmpty);
    });

    testWidgets('WW06 thẻ Trang chủ bật + đã chọn tay: hiện nhiệt độ, cao/thấp, mưa giờ kế tiếp; chưa chọn → chỉ nút thiết lập', (t) async {
      t.view.physicalSize = const Size(320 * 3, 900 * 3);
      t.view.devicePixelRatio = 3;
      addTearDown(t.view.reset);
      await t.pumpWidget(app(const Material(child: SingleChildScrollView(child: WeatherHomeBlock())), width: 320, scale: 2));
      await settle(t);
      expect(find.byKey(const ValueKey('weatherHomeSetup')), findsOneWidget);
      expect(api.weatherBodies, isEmpty);
      expect(t.takeException(), isNull);

      // Chọn nơi ở màn chi tiết (cùng kho) → thẻ đổi ngay sang dữ liệu
      unawaited(ProviderScope.containerOf(t.element(find.byType(WeatherHomeBlock))).read(weatherProvider).chooseManual('vn-hanoi'));
      await settle(t, 30);
      expect(find.byKey(const ValueKey('weatherHomeData')), findsOneWidget);
      expect(find.textContaining('Mưa 65% lúc'), findsOneWidget);
      expect(api.weatherBodies.length, 1);
      expect(t.takeException(), isNull);
    });

    test('WW05 Menu: mục Thời tiết ở nhóm Cuộc sống, cần đăng nhập, tìm "thoi tiet" ra; 4 tab dưới + Menu không đổi', () {
      final f = featureById('weather')!;
      expect(f.group, FeatureGroup.life);
      expect(f.route, '/weather');
      expect(f.loginOnly, isTrue);
      expect(f.perm, isNull, reason: 'không gắn quyền quản trị thị trường / quyền riêng');
      expect(searchFeatures(features, 'thoi tiet').first.id, 'weather');
      expect(MenuLayout.defaultTabs, ['home', 'transactions', 'stats', 'schedule']);
      expect(MenuLayout.defaultShortcuts, isNot(contains('weather')));
      expect(Perm.offline, isNotEmpty);
    });
  });
}
