// Map V6 — chia sẻ vị trí trực tiếp (dữ liệu / điều khiển, đồng hồ giả): thiết lập geolocator theo công tắc chạy nền,
// hết hạn 15 phút / 1 giờ / 8 giờ, mất mạng rồi bấm Dừng (gửi lại yêu cầu dừng, không gửi bù toạ độ), GPS tắt / từ chối quyền,
// điểm cũ bị bỏ, 410 từ máy chủ, đăng xuất, kho người nhận (dọn khi kết nối lại / mất quyền / hết hạn), lớp tuỳ chọn cá nhân.
import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter/widgets.dart' show AppLifecycleState;
import 'package:flutter_test/flutter_test.dart';
import 'package:geolocator/geolocator.dart';
import 'package:hive_ce/hive.dart';
import 'package:lht_money/data/local_store.dart';
import 'package:lht_money/data/map/extra_layers.dart';
import 'package:lht_money/data/map/live_share.dart';
import 'package:lht_money/data/realtime.dart';
import 'package:lht_money/data/weather.dart';
import 'package:lht_money/data/weather_places.dart';
import 'package:lht_money/providers.dart';

/// Đồng hồ giả dùng chung (máy chủ giả cũng lấy giờ ở đây để tính hạn cuối).
DateTime _now = DateTime(2026, 12, 24, 9);

/// Máy chủ giả cho /live-shares: ghi lại request; [offline] → lỗi kết nối; [status] → mã lỗi theo đường dẫn.
class _Api implements HttpClientAdapter {
  final calls = <String>[];
  final bodies = <String, List<Object?>>{};
  final status = <String, int>{};
  bool offline = false;
  Map<String, dynamic> config = {
    'enabled': true,
    'backgroundAllowed': true,
    'durationsMinutes': [15, 60, 480],
    'minIntervalSeconds': 15,
  };
  List<Map<String, dynamic>> mine = [];
  List<Map<String, dynamic>> visible = [];

  List<String> get points => calls.where((c) => c.startsWith('PUT ') && c.endsWith('/point')).toList();

  @override
  Future<ResponseBody> fetch(RequestOptions o, Stream<Uint8List>? requestStream, Future<void>? cancelFuture) async {
    if (offline) throw DioException(requestOptions: o, type: DioExceptionType.connectionError);
    final path = o.uri.path.replaceFirst('/api/v1', '');
    final key = '${o.method} $path';
    calls.add(key);
    (bodies[key] ??= []).add(o.data);
    final code = status[path] ?? 200;
    Object? data = true;
    if (path == '/live-shares/config') {
      data = config;
    } else if (o.method == 'POST' && path == '/live-shares') {
      final b = (o.data as Map).cast<String, dynamic>();
      data = {
        'id': b['id'],
        'owner': {'id': 'me', 'displayName': 'Tôi'},
        'conversationId': b['conversationId'],
        'precision': b['precision'],
        'durationMinutes': b['durationMinutes'],
        'background': b['background'],
        'expiresAt': _now.toUtc().add(Duration(minutes: b['durationMinutes'] as int)).toIso8601String(),
        'serverNow': _now.toUtc().toIso8601String(),
      };
    } else if (path == '/live-shares/mine') {
      data = mine;
    } else if (path == '/live-shares/visible') {
      data = visible;
    } else if (path.endsWith('/point')) {
      data = {'accepted': true};
    }
    return ResponseBody.fromString(
      jsonEncode({
        'success': code == 200,
        'data': code == 200 ? data : null,
        'error': code == 200 ? null : {'code': code == 410 ? 'LIVE_SHARE_ENDED' : 'FORBIDDEN', 'message': 'Phiên chia sẻ đã kết thúc'},
      }),
      code,
      headers: {
        Headers.contentTypeHeader: ['application/json'],
      },
    );
  }

  @override
  void close({bool force = false}) {}
}

/// Nguồn vị trí giả: bật / tắt GPS, quyền, ghi lại thiết lập mỗi lần theo dõi.
class _Src implements LiveLocationSource {
  bool service = true;
  LocationPermission perm = LocationPermission.whileInUse;
  LocationPermission onRequest = LocationPermission.denied;
  int requests = 0;
  final settings = <LocationSettings>[];
  StreamController<LiveFix>? ctl;
  int cancels = 0;
  LiveFix? currentFix;

  bool get listening => ctl?.hasListener ?? false;

  @override
  Future<bool> serviceEnabled() async => service;
  @override
  Future<LocationPermission> checkPermission() async => perm;
  @override
  Future<LocationPermission> requestPermission() async {
    requests++;
    return perm = onRequest;
  }

  @override
  Stream<LiveFix> watch(LocationSettings s) {
    settings.add(s);
    final c = ctl = StreamController<LiveFix>(onCancel: () => cancels++);
    return c.stream;
  }

  @override
  Future<LiveFix?> current(LocationSettings s) async => currentFix;
}

Future<void> _settle() async {
  for (var i = 0; i < 8; i++) {
    await Future<void>.delayed(Duration.zero);
  }
}

LiveFix _fix(double lat, double lng, {Duration age = Duration.zero}) => LiveFix(lat, lng, accuracy: 8, at: _now.subtract(age));

Map<String, dynamic> _share(
  String id, {
  String owner = 'u2',
  String? conv = 'c1',
  int minutes = 60,
  DateTime? pointAt,
  DateTime? pausedAt,
  int? pauseReason,
  int precision = 1,
  DateTime? serverNow,
}) => {
  'id': id,
  'owner': {'id': owner, 'displayName': 'Bạn $owner'},
  'conversationId': conv,
  'precision': precision,
  'durationMinutes': minutes,
  'expiresAt': _now.toUtc().add(Duration(minutes: minutes)).toIso8601String(),
  'latitude': 21.0285,
  'longitude': 105.8542,
  'pointAt': pointAt?.toUtc().toIso8601String(),
  'pausedAt': pausedAt?.toUtc().toIso8601String(),
  'pauseReason': pauseReason,
  'serverNow': (serverNow ?? _now).toUtc().toIso8601String(),
};

void main() {
  late LocalStore store;
  late _Api api;
  late _Src src;
  final made = <LiveShareController>[];

  setUpAll(() async {
    final dir = await Directory.systemTemp.createTemp('lht_map_v6_live');
    Hive.init(dir.path);
  });

  setUp(() async {
    _now = DateTime(2026, 12, 24, 9);
    store = LocalStore();
    await store.initForTest(filesDir: '${Directory.systemTemp.path}/lht_map_v6_f');
    services = Services.forTest(store);
    services.api.saveTokens({
      'accessToken': 'a',
      'refreshToken': 'r',
      'user': {'id': 'me', 'displayName': 'Tôi'},
    });
    services.session.updateUser({'id': 'me', 'displayName': 'Tôi'});
    api = _Api();
    services.api.testAdapter = api;
    src = _Src();
  });

  tearDown(() {
    for (final c in made) {
      c.dispose();
    }
    made.clear();
  });

  LiveShareController make({LivePlatform platform = LivePlatform.android}) {
    final c = LiveShareController(
      services.api,
      services.session,
      services.realtime,
      store,
      source: src,
      clock: () => _now,
      platform: platform,
      observeLifecycle: false,
      autoTimers: false,
    );
    made.add(c);
    return c;
  }

  Future<LiveShareController> started({int minutes = 60, bool background = false, int precision = 1, LivePlatform platform = LivePlatform.android}) async {
    final c = make(platform: platform);
    await c.loadConfig();
    final err = await c.start(conversationId: 'c1', precision: precision, minutes: minutes, background: background);
    expect(err, isNull);
    await _settle();
    return c;
  }

  group('Thiết lập geolocator theo công tắc chạy nền (pin + nền tảng)', () {
    final end = DateTime(2026, 12, 24, 10, 5);

    test('L01 Android: bật nền → foreground service (thông báo cố định có giờ kết thúc); tắt → không service', () {
      final on = buildLiveLocationSettings(platform: LivePlatform.android, background: true, approximate: false, endsAtLocal: end) as AndroidSettings;
      expect(on.foregroundNotificationConfig, isNotNull);
      expect(on.foregroundNotificationConfig!.notificationTitle, 'LinTin đang chia sẻ vị trí');
      expect(on.foregroundNotificationConfig!.notificationText, contains('10:05'));
      expect(on.foregroundNotificationConfig!.setOngoing, isTrue);
      expect([on.accuracy, on.distanceFilter, on.intervalDuration], [LocationAccuracy.high, 50, const Duration(seconds: 15)]);

      final off = buildLiveLocationSettings(platform: LivePlatform.android, background: false, approximate: false, endsAtLocal: end) as AndroidSettings;
      expect(off.foregroundNotificationConfig, isNull);

      final approx = buildLiveLocationSettings(platform: LivePlatform.android, background: true, approximate: true, endsAtLocal: end) as AndroidSettings;
      expect([approx.accuracy, approx.distanceFilter, approx.intervalDuration], [LocationAccuracy.low, 500, const Duration(seconds: 60)]);
    });

    test('L02 iOS: bật nền → allowBackgroundLocationUpdates + chỉ báo xanh; tắt → TẮT rõ (mặc định plugin là bật)', () {
      final on = buildLiveLocationSettings(platform: LivePlatform.ios, background: true, approximate: false, endsAtLocal: end) as AppleSettings;
      expect([on.allowBackgroundLocationUpdates, on.showBackgroundLocationIndicator, on.pauseLocationUpdatesAutomatically], [true, true, false]);
      final off = buildLiveLocationSettings(platform: LivePlatform.ios, background: false, approximate: false, endsAtLocal: end) as AppleSettings;
      expect([off.allowBackgroundLocationUpdates, off.showBackgroundLocationIndicator, off.pauseLocationUpdatesAutomatically], [false, false, true]);
      expect(off.distanceFilter, 50);
    });

    test('L03 web / desktop: không có chạy nền dù có yêu cầu', () {
      final s = buildLiveLocationSettings(platform: LivePlatform.web, background: true, approximate: false, endsAtLocal: end);
      expect(s, isNot(isA<AndroidSettings>()));
      expect(s, isNot(isA<AppleSettings>()));
      expect(liveBackgroundSupported(LivePlatform.web), isFalse);
      expect(liveBackgroundSupported(LivePlatform.other), isFalse);
    });
  });

  group('Nhãn & trạng thái người nhận', () {
    test('L04 thời hạn / còn lại', () {
      expect([liveDurationLabel(15), liveDurationLabel(60), liveDurationLabel(480)], ['15 phút', '1 giờ', '8 giờ']);
      expect(liveRemainingLabel(const Duration(minutes: 14, seconds: 30)), 'còn 15 phút');
      expect(liveRemainingLabel(const Duration(seconds: 30)), 'còn dưới 1 phút');
      expect(liveRemainingLabel(const Duration(hours: 7, minutes: 59)), 'còn 7 giờ 59 phút');
      expect(liveRemainingLabel(Duration.zero), 'đã hết hạn');
    });

    test('L05 chờ điểm đầu / cập nhật lần cuối / tạm dừng (quá 5 phút, hoặc lý do) / hết hạn đúng ranh giới; bù lệch đồng hồ', () {
      final at = _now;
      LiveShare s(Map<String, dynamic> m) => LiveShare(m, receivedAt: _now);
      expect(liveViewerStatus(s(_share('a')), _now).state, LiveViewerState.waiting);
      final live = liveViewerStatus(s(_share('a', pointAt: at)), _now.add(const Duration(minutes: 4, seconds: 59)));
      expect([live.state, live.label], [LiveViewerState.live, 'Cập nhật lần cuối 09:00']);
      final stale = liveViewerStatus(s(_share('a', pointAt: at)), _now.add(const Duration(minutes: 5)));
      expect(stale.state, LiveViewerState.stale);
      expect(stale.label, 'Tạm dừng · Cập nhật lần cuối 09:00 (5 phút trước)');
      final paused = liveViewerStatus(s(_share('a', pointAt: at, pausedAt: at, pauseReason: LivePause.gpsOff)), _now);
      expect(paused.label, 'Tạm dừng (GPS đang tắt) · Cập nhật lần cuối 09:00');
      // Ranh giới hết hạn 15 phút: 1 giây trước còn, đúng hạn thì kết thúc — không cần sự kiện từ máy chủ (offline).
      final m15 = s(_share('a', minutes: 15, pointAt: at));
      expect(liveViewerStatus(m15, _now.add(const Duration(minutes: 14, seconds: 59))).state, isNot(LiveViewerState.ended));
      expect(liveViewerStatus(m15, _now.add(const Duration(minutes: 15))).state, LiveViewerState.ended);
      // Đồng hồ máy chậm 10 phút so với máy chủ: vẫn kết thúc đúng theo giờ máy chủ.
      final skewed = LiveShare(
        _share('a', minutes: 15, pointAt: at, serverNow: _now.add(const Duration(minutes: 10))),
        receivedAt: _now,
      );
      expect(liveViewerStatus(skewed, _now.add(const Duration(minutes: 5))).state, LiveViewerState.ended);
    });
  });

  group('Người chia sẻ', () {
    test('L06 GPS tắt / từ chối quyền / chặn vĩnh viễn → không tạo phiên trên máy chủ, báo lỗi rõ', () async {
      final c = make();
      src.service = false;
      expect(await c.start(conversationId: 'c1', precision: 1, minutes: 15), contains('GPS'));
      src.service = true;
      src.perm = LocationPermission.denied;
      expect(await c.start(conversationId: 'c1', precision: 1, minutes: 15), 'Chưa được cấp quyền vị trí.');
      expect(src.requests, 1, reason: 'chỉ xin quyền "khi dùng ứng dụng" khi người dùng bấm bắt đầu');
      src.perm = LocationPermission.deniedForever;
      expect(await c.start(conversationId: 'c1', precision: 1, minutes: 15), contains('Cài đặt'));
      expect(api.calls.where((x) => x == 'POST /live-shares'), isEmpty);
      expect(c.state, LiveSendState.idle);
      expect(src.settings, isEmpty, reason: 'không lấy vị trí khi chưa có phiên');
    });

    test('L07 bắt đầu → gửi điểm; điểm cũ (>120 giây) bị bỏ; trong 15 giây chỉ giữ điểm mới nhất; không bật nền theo mặc định', () async {
      final c = await started();
      expect((api.bodies['POST /live-shares']!.single as Map)['background'], false);
      expect((src.settings.single as AndroidSettings).foregroundNotificationConfig, isNull);
      expect(c.state, LiveSendState.sharing);
      src.ctl!.add(_fix(21.0285, 105.8542));
      await _settle();
      expect(api.points, hasLength(1));
      final body = api.bodies['PUT /live-shares/${c.active!.id}/point']!.single as Map;
      expect([body['seq'], body['latitude'], body['ageMs']], [1, 21.0285, 0]);

      _now = _now.add(const Duration(seconds: 5));
      src.ctl!.add(_fix(21.03, 105.85));
      await _settle();
      expect(api.points, hasLength(1), reason: 'chưa đủ 15 giây → chờ, không gửi');

      _now = _now.add(const Duration(seconds: 20));
      src.ctl!.add(_fix(21.04, 105.86, age: const Duration(minutes: 3)));
      await _settle();
      expect(api.points, hasLength(1), reason: 'điểm cũ hơn 120 giây → bỏ trên máy');
      src.ctl!.add(_fix(21.05, 105.87));
      await _settle();
      expect(api.points, hasLength(2));
      expect((api.bodies['PUT /live-shares/${c.active!.id}/point']!.last as Map)['seq'], 2);
    });

    for (final m in [15, 60, 480]) {
      test('L08 hết hạn $m phút (đồng hồ giả): 1 giây trước còn chạy; đúng hạn → dừng lấy vị trí, không gửi thêm', () async {
        final start = _now;
        final c = await started(minutes: m);
        _now = start.add(Duration(minutes: m) - const Duration(seconds: 1));
        await c.tick();
        expect(c.state, LiveSendState.sharing);
        expect(src.listening, isTrue);
        _now = start.add(Duration(minutes: m));
        await c.tick();
        expect(c.state, LiveSendState.ended);
        expect(c.collecting, isFalse);
        expect(src.listening, isFalse, reason: 'service / luồng vị trí dừng lúc hết hạn');
        expect(c.endedNote, 'Đã hết thời gian chia sẻ vị trí.');
        final before = api.calls.length;
        await c.sendFix(_fix(21, 105));
        expect(api.calls.length, before);
      });
    }

    test('L09 mất mạng: điểm bị bỏ (không xếp hàng); bấm Dừng → ngừng lấy vị trí NGAY, cảnh báo; có mạng lại → chỉ gửi yêu cầu dừng', () async {
      final c = await started();
      final id = c.active!.id;
      api.offline = true;
      src.ctl!.add(_fix(21.0285, 105.8542));
      await _settle();
      expect(c.issue, LiveSendIssue.offline);
      expect(api.points, isEmpty);

      await c.stop();
      expect(c.collecting, isFalse);
      expect(src.listening, isFalse);
      expect(c.state, LiveSendState.stopping, reason: 'chưa xác nhận dừng → cảnh báo trên thanh trạng thái');
      expect(c.pendingStopId, id);

      final mark = api.calls.length;
      api.offline = false;
      services.realtime.debugReconnected();
      await _settle();
      final after = api.calls.sublist(mark);
      expect(after, ['POST /live-shares/$id/stop']);
      expect(after.where((x) => x.contains('/point')), isEmpty, reason: 'không gửi bù toạ độ cũ');
      expect(c.state, LiveSendState.idle);
      expect(c.pendingStopId, isNull);
    });

    test('L10 hết hạn lúc offline rồi kết nối lại: máy tự dừng theo hạn, không gửi điểm nào sau hạn', () async {
      final start = _now;
      final c = await started(minutes: 15);
      api.offline = true;
      _now = start.add(const Duration(minutes: 20));
      await c.tick();
      expect(c.state, LiveSendState.ended);
      api.offline = false;
      final mark = api.calls.length;
      services.realtime.debugReconnected();
      await c.tick();
      await _settle();
      expect(api.calls.sublist(mark).where((x) => x.contains('/point')), isEmpty);
    });

    test('L11 yêu cầu dừng còn treo được nhớ qua lần mở lại app và gửi khi có mạng; phiên còn mở từ lần trước bị dừng', () async {
      final c = await started();
      final id = c.active!.id;
      api.offline = true;
      await c.stop();
      c.dispose();
      made.remove(c);
      api.offline = false;
      final mark = api.calls.length;
      final c2 = make();
      await _settle();
      expect(api.calls.sublist(mark), ['POST /live-shares/$id/stop']);
      expect(c2.state, LiveSendState.idle);

      // App bị tắt khi đang chia sẻ (không kịp bấm Dừng): mở lại KHÔNG tự chạy tiếp mà gửi yêu cầu dừng.
      store.setMeta('live.active.v1.me', 'old-session');
      final mark2 = api.calls.length;
      final c3 = make();
      await _settle();
      expect(api.calls.sublist(mark2), ['POST /live-shares/old-session/stop']);
      expect(c3.collecting, isFalse);
    });

    test('L12 máy chủ trả 410 (thu hồi / mất quyền) → dừng ngay; LiveShareEnded; kết nối lại mà phiên không còn → dừng', () async {
      var c = await started();
      api.status['/live-shares/${c.active!.id}/point'] = 410;
      src.ctl!.add(_fix(21, 105));
      await _settle();
      expect(c.state, LiveSendState.ended);
      expect(src.listening, isFalse);

      c = await started();
      c.onEvent(RtEvent('LiveShareEnded', {'id': c.active!.id, 'reason': 4}));
      expect(c.state, LiveSendState.ended);
      expect(c.endedNote, contains('không còn ở cuộc trò chuyện'));
      expect(src.listening, isFalse);

      c = await started();
      api.mine = [];
      services.realtime.debugReconnected();
      await _settle();
      expect(c.state, LiveSendState.ended);
    });

    test('L13 GPS tắt giữa phiên → báo "Tạm dừng" cho máy chủ; bật lại → tiếp tục; quyền bị thu hồi → tạm dừng lý do quyền', () async {
      final c = await started();
      final id = c.active!.id;
      src.ctl!.addError(const LocationServiceDisabledException());
      await _settle();
      expect(c.issue, LiveSendIssue.gpsOff);
      expect(api.bodies['POST /live-shares/$id/pause']!.last, {'reason': LivePause.gpsOff});
      src.service = false;
      await c.tick();
      expect(c.collecting, isFalse);
      src.service = true;
      await c.tick();
      expect(c.issue, LiveSendIssue.none);
      expect(c.collecting, isTrue);

      src.ctl!.addError(const PermissionDeniedException('denied'));
      await _settle();
      expect(c.issue, LiveSendIssue.permissionDenied);
      expect(api.bodies['POST /live-shares/$id/pause']!.last, {'reason': LivePause.permission});
    });

    test('L14 chạy nền (Android): bật → service; thoát app vẫn lấy vị trí; hệ thống chặn service → hạ về chỉ khi mở app', () async {
      final c = await started(background: true);
      expect((api.bodies['POST /live-shares']!.single as Map)['background'], true);
      expect((src.settings.single as AndroidSettings).foregroundNotificationConfig, isNotNull);
      expect(c.backgroundActive, isTrue);
      c.onLifecycle(AppLifecycleState.paused);
      expect(c.collecting, isTrue);
      expect(api.calls.where((x) => x.endsWith('/pause')), isEmpty);
      c.onLifecycle(AppLifecycleState.resumed);

      src.ctl!.addError(Exception('ForegroundServiceStartNotAllowedException'));
      await _settle();
      expect(c.issue, LiveSendIssue.backgroundUnavailable);
      expect(c.backgroundActive, isFalse);
      expect(c.collecting, isTrue);
      expect((src.settings.last as AndroidSettings).foregroundNotificationConfig, isNull, reason: 'chạy lại không service');
    });

    test('L15 không bật nền: thoát app → ngừng lấy vị trí + báo tạm dừng (đã thoát ứng dụng); mở lại → tiếp tục', () async {
      final c = await started();
      final id = c.active!.id;
      c.onLifecycle(AppLifecycleState.hidden);
      c.onLifecycle(AppLifecycleState.paused);
      expect(c.collecting, isFalse);
      expect(c.issue, LiveSendIssue.inBackground);
      await _settle();
      expect(api.bodies['POST /live-shares/$id/pause'], [
        {'reason': LivePause.background},
      ]);
      c.onLifecycle(AppLifecycleState.resumed);
      expect(c.collecting, isTrue);
      expect(c.issue, LiveSendIssue.none);
    });

    test('L16 nền tảng không hỗ trợ / máy chủ tắt chạy nền → gửi background=false, không service', () async {
      await started(background: true, platform: LivePlatform.web);
      expect((api.bodies['POST /live-shares']!.last as Map)['background'], false);
      api.config = {...api.config, 'backgroundAllowed': false};
      final c = await started(background: true);
      expect((api.bodies['POST /live-shares']!.last as Map)['background'], false);
      expect((src.settings.last as AndroidSettings).foregroundNotificationConfig, isNull);
      expect(c.backgroundActive, isFalse);
    });

    test('L17 đăng xuất / xoá tài khoản (beforeSignOut): dừng lấy vị trí, gửi stop, xoá dấu phiên trên máy', () async {
      final c = await started();
      final id = c.active!.id;
      for (final f in List.of(services.session.beforeSignOut)) {
        await f();
      }
      expect(c.collecting, isFalse);
      expect(api.calls.last, 'POST /live-shares/$id/stop');
      expect(store.meta('live.active.v1.me'), isNull);
      expect(store.meta('live.pendingStop.v1.me'), isNull);
    });
  });

  group('Kho người nhận (RAM)', () {
    late LiveSharesStore rs;
    setUp(() => rs = LiveSharesStore(services.api, services.session, services.realtime, clock: () => _now));
    tearDown(() => rs.dispose());

    test('L18 cập nhật / gói cũ bị bỏ / kết thúc / rời phòng / chặn / kết nối lại → dọn', () {
      rs.onEvent(RtEvent('LiveShareUpdated', _share('a', pointAt: _now)));
      rs.onEvent(RtEvent('LiveShareUpdated', _share('b', owner: 'u3', conv: 'c2', pointAt: _now)));
      rs.onEvent(RtEvent('LiveShareUpdated', _share('c', owner: 'u4', conv: null, pointAt: _now)));
      expect(rs.visible().map((s) => s.id), ['a', 'b', 'c']);
      rs.onEvent(RtEvent('LiveShareUpdated', {..._share('a', pointAt: _now.subtract(const Duration(minutes: 1))), 'latitude': 1.0}));
      expect(rs.get('a')!.lat, 21.0285, reason: 'gói đến trễ (cũ hơn) không đè điểm mới');
      rs.onEvent(RtEvent('LiveShareEnded', {'id': 'a', 'reason': 1}));
      rs.onEvent(RtEvent('ConversationRemoved', {'conversationId': 'c2'}));
      expect(rs.visible().map((s) => s.id), ['c']);
      rs.onEvent(RtEvent('RelationshipChanged', {'userId': 'u4', 'relation': 'blocked'}));
      expect(rs.visible(), isEmpty);

      rs.onEvent(RtEvent('LiveShareUpdated', _share('d', pointAt: _now)));
      final gen = rs.generation;
      services.realtime.debugReconnected();
      expect(rs.visible(), isEmpty, reason: 'kết nối lại → bỏ hết, tải lại qua API (máy chủ kiểm quyền)');
      expect(rs.generation, gen + 1);
    });

    test('L19 hết hạn khi chưa nhận sự kiện (offline) → không còn hiện; đổi tài khoản → dọn', () {
      rs.onEvent(RtEvent('LiveShareUpdated', _share('a', minutes: 15, pointAt: _now)));
      _now = _now.add(const Duration(minutes: 15));
      expect(rs.visible(), isEmpty);
      _now = DateTime(2026, 12, 24, 9);
      rs.onEvent(RtEvent('LiveShareUpdated', _share('b', pointAt: _now)));
      services.session.updateUser({'id': 'other', 'displayName': 'Khác'});
      expect(rs.visible(), isEmpty);
    });

    test('L20 tải theo phòng: đúng tuyến; phòng 1-1 thấy phiên "bạn bè" của người kia; 403 → bỏ phiên của phòng', () async {
      api.visible = [_share('a', pointAt: _now), _share('f', owner: 'u2', conv: null, pointAt: _now)];
      await rs.load(conversationId: 'c1', directOwners: {'u2'});
      expect(api.calls.last, 'GET /live-shares/visible');
      expect(rs.visible(conversationId: 'c1').map((s) => s.id), ['a', 'f']);
      api.status['/live-shares/visible'] = 403;
      await expectLater(rs.load(conversationId: 'c1'), throwsA(anything));
      expect(rs.visible(conversationId: 'c1').map((s) => s.id), ['f']);
    });
  });

  group('Lớp tuỳ chọn cá nhân (V6 §7)', () {
    test('L21 Lịch trình: chỉ lịch của mình, có toạ độ hợp lệ, chưa kết thúc, trong 30 ngày; sắp theo giờ', () {
      final now = DateTime(2026, 12, 24, 9);
      String iso(DateTime d) => d.toIso8601String();
      final evs = [
        {'id': 'e1', 'userId': 'me', 'title': 'Hẹn cà phê', 'startAt': iso(now.add(const Duration(days: 2))), 'latitude': 21.03, 'longitude': 105.85},
        {'id': 'e0', 'userId': 'me', 'title': 'Sớm hơn', 'startAt': iso(now.add(const Duration(hours: 2))), 'latitude': 21.01, 'longitude': 105.8},
        {'id': 'x1', 'userId': 'u2', 'title': 'Lịch người khác', 'startAt': iso(now.add(const Duration(days: 1))), 'latitude': 21, 'longitude': 105},
        {'id': 'x2', 'userId': 'me', 'title': 'Không toạ độ', 'startAt': iso(now.add(const Duration(days: 1)))},
        {'id': 'x3', 'userId': 'me', 'title': 'Đã qua', 'startAt': iso(now.subtract(const Duration(days: 1))), 'latitude': 21, 'longitude': 105},
        {'id': 'x4', 'userId': 'me', 'title': 'Xa quá', 'startAt': iso(now.add(const Duration(days: 40))), 'latitude': 21, 'longitude': 105},
        {
          'id': 'x5',
          'userId': 'me',
          'title': 'Đã xoá',
          'startAt': iso(now.add(const Duration(days: 1))),
          'latitude': 21,
          'longitude': 105,
          'deletedAt': iso(now),
        },
        {'id': 'x6', 'userId': 'me', 'title': 'Toạ độ hỏng', 'startAt': iso(now.add(const Duration(days: 1))), 'latitude': 200, 'longitude': 105},
      ];
      expect(upcomingEventPoints(evs, ownerId: 'me', now: now).map((e) => e.id), ['e0', 'e1']);
    });

    test('L22 Thời tiết: chỉ điểm tự chọn (thủ công); GPS không lưu toạ độ → không vẽ', () {
      expect(weatherSpotOf(const WeatherPrefs()), isNull);
      expect(weatherSpotOf(const WeatherPrefs(mode: WeatherMode.gps, consentVersion: weatherConsentVersion)), isNull);
      final first = weatherPlaces.first.code;
      final spot = weatherSpotOf(WeatherPrefs(mode: WeatherMode.manual, placeCode: first));
      expect(spot, isNotNull);
      expect(spot!.code, first);
    });
  });
}
