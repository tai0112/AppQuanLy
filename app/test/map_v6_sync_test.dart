// Map V6 — thứ tự bất đồng bộ của chia sẻ vị trí trực tiếp (T01–T12 của kế hoạch sửa lỗi V6).
// API, GPS, đồng hồ và SignalR đều giả; Completer điều khiển thứ tự phản hồi. Không mạng, không toạ độ / tài khoản thật.
import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:geolocator/geolocator.dart';
import 'package:hive_ce/hive.dart';
import 'package:lht_money/core/theme.dart';
import 'package:lht_money/data/local_store.dart';
import 'package:lht_money/data/map/live_share.dart';
import 'package:lht_money/data/map/map_tiles.dart';
import 'package:lht_money/data/realtime.dart';
import 'package:lht_money/features/map/live_share_ui.dart';
import 'package:lht_money/providers.dart';

DateTime _now = DateTime(2026, 12, 24, 9);

/// Một phản hồi bị giữ lại: test quyết định lúc nào trả và trả gì.
class _Held {
  final _c = Completer<(int, Object?)>();
  RequestOptions? req;
  bool get reached => req != null;
  void ok(Object? data) => _c.complete((200, data));
  void fail(int status) => _c.complete((status, null));

  /// Máy chủ có thể đã xử lý nhưng máy không nhận được phản hồi.
  void timeout() => _c.completeError(DioException(requestOptions: RequestOptions(), type: DioExceptionType.receiveTimeout));
}

class _Api implements HttpClientAdapter {
  final calls = <String>[];
  final bodies = <Map<String, dynamic>>[];
  final auth = <String?>[];
  final holds = <String, List<_Held>>{};
  final status = <String, int>{};
  final active = <String, int>{};
  final peak = <String, int>{};
  bool offline = false;
  bool backgroundGranted = true;
  bool backgroundAllowed = true;
  Object? pointResult = {'accepted': true};
  List<Map<String, dynamic>> mine = [];
  List<Map<String, dynamic>> visible = [];
  Map<String, Map<String, dynamic>> single = {};

  /// Giữ phản hồi KẾ TIẾP của [key] ("METHOD /đường-dẫn").
  _Held hold(String key) {
    final h = _Held();
    (holds[key] ??= []).add(h);
    return h;
  }

  List<String> only(String end) => calls.where((c) => c.endsWith(end)).toList();
  List<String> get starts => calls.where((c) => c == 'POST /live-shares').toList();
  List<Map<String, dynamic>> bodiesOf(String key) => [
    for (var i = 0; i < calls.length; i++)
      if (calls[i] == key) bodies[i],
  ];
  List<String> get startIds => [for (final b in bodiesOf('POST /live-shares')) b['id'] as String];

  Map<String, dynamic> created(Map<String, dynamic> b, {DateTime? at}) => {
    'id': b['id'],
    'owner': {'id': 'me', 'displayName': 'Tôi'},
    'conversationId': b['conversationId'],
    'precision': b['precision'],
    'durationMinutes': b['durationMinutes'],
    'background': b['background'] == true && backgroundGranted,
    'expiresAt': (at ?? _now).toUtc().add(Duration(minutes: b['durationMinutes'] as int)).toIso8601String(),
    'serverNow': _now.toUtc().toIso8601String(),
    'recipientIds': b['recipientIds'],
  };

  @override
  Future<ResponseBody> fetch(RequestOptions o, Stream<Uint8List>? requestStream, Future<void>? cancelFuture) async {
    if (offline) throw DioException(requestOptions: o, type: DioExceptionType.connectionError);
    final path = o.uri.path.replaceFirst('/api/v1', '');
    final key = '${o.method} $path';
    final body = o.data is Map ? (o.data as Map).cast<String, dynamic>() : <String, dynamic>{};
    calls.add(key);
    bodies.add(body);
    auth.add(o.headers['Authorization'] as String?);
    active[key] = (active[key] ?? 0) + 1;
    if (active[key]! > (peak[key] ?? 0)) peak[key] = active[key]!;
    var code = status[path] ?? 200;
    Object? data = true;
    if (path == '/live-shares/config') {
      data = {
        'enabled': true,
        'backgroundAllowed': backgroundAllowed,
        'durationsMinutes': [15, 60, 480],
        'minIntervalSeconds': 15,
      };
    } else if (key == 'POST /live-shares') {
      data = created(body);
    } else if (path == '/live-shares/mine') {
      data = mine;
    } else if (path == '/live-shares/visible') {
      data = visible;
    } else if (path.endsWith('/point')) {
      data = pointResult;
    } else if (o.method == 'GET' && path.startsWith('/live-shares/')) {
      final s = single[path.split('/').last];
      if (s == null) code = 404;
      data = s;
    }
    try {
      final q = holds[key];
      if (q != null && q.isNotEmpty) {
        final h = q.removeAt(0)..req = o;
        final (c, d) = await h._c.future;
        code = c;
        data = d;
      }
    } finally {
      active[key] = active[key]! - 1;
    }
    return ResponseBody.fromString(
      jsonEncode({
        'success': code == 200,
        'data': code == 200 ? data : null,
        'error': code == 200 ? null : {'code': 'X', 'message': 'Lỗi $code'},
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

class _Src implements LiveLocationSource {
  bool service = true;
  LocationPermission perm = LocationPermission.whileInUse;
  int requests = 0, currentCalls = 0;
  final settings = <LocationSettings>[];
  final ctls = <StreamController<LiveFix>>[];
  bool holdCurrent = false;
  final currents = <Completer<LiveFix?>>[];
  Completer<void>? cancelGate;
  Completer<bool>? serviceGate;
  int serviceCalls = 0;

  StreamController<LiveFix> get ctl => ctls.last;
  int get listening => ctls.where((c) => c.hasListener).length;

  @override
  Future<bool> serviceEnabled() async {
    serviceCalls++;
    return serviceGate == null ? service : serviceGate!.future;
  }

  @override
  Future<LocationPermission> checkPermission() async => perm;
  @override
  Future<LocationPermission> requestPermission() async {
    requests++;
    return perm;
  }

  @override
  Stream<LiveFix> watch(LocationSettings s) {
    settings.add(s);
    final c = StreamController<LiveFix>(onCancel: () => cancelGate?.future);
    ctls.add(c);
    return c.stream;
  }

  @override
  Future<LiveFix?> current(LocationSettings s) {
    currentCalls++;
    if (!holdCurrent) return Future.value();
    final c = Completer<LiveFix?>();
    currents.add(c);
    return c.future;
  }
}

Future<void> _settle() async {
  for (var i = 0; i < 12; i++) {
    await Future<void>.delayed(Duration.zero);
  }
}

LiveFix _fix(double lat, [double lng = 105]) => LiveFix(lat, lng, accuracy: 8, at: _now);

Map<String, dynamic> _share(String id, {String owner = 'u2', String? conv = 'c1', int minutes = 60, double lat = 21, DateTime? pointAt, DateTime? pausedAt}) =>
    {
      'id': id,
      'owner': {'id': owner, 'displayName': 'Bạn $owner'},
      'conversationId': conv,
      'precision': 1,
      'durationMinutes': minutes,
      'expiresAt': _now.toUtc().add(Duration(minutes: minutes)).toIso8601String(),
      'latitude': lat,
      'longitude': 105.0,
      'pointAt': (pointAt ?? _now).toUtc().toIso8601String(),
      'pausedAt': pausedAt?.toUtc().toIso8601String(),
      'pauseReason': pausedAt == null ? null : 1,
      'serverNow': _now.toUtc().toIso8601String(),
    };

void main() {
  late LocalStore store;
  late _Api api;
  late _Src src;
  final made = <LiveShareController>[];
  final stores = <LiveSharesStore>[];

  setUp(() async {
    _now = DateTime(2026, 12, 24, 9);
    final dir = await Directory.systemTemp.createTemp('lht_map_v6_sync');
    Hive.init(dir.path);
    store = LocalStore();
    await store.initForTest(filesDir: '${dir.path}/f');
    services = Services.forTest(store);
    services.api.saveTokens({
      'accessToken': 'token-me',
      'refreshToken': 'r',
      'user': {'id': 'me', 'displayName': 'Tôi'},
    });
    services.session.updateUser({'id': 'me', 'displayName': 'Tôi'});
    MapTileConfig.setEnabled(store, false);
    api = _Api();
    services.api.testAdapter = api;
    src = _Src();
  });

  tearDown(() {
    for (final c in made) {
      c.dispose();
    }
    for (final s in stores) {
      s.dispose();
    }
    made.clear();
    stores.clear();
  });

  LiveShareController make() {
    final c = LiveShareController(
      services.api,
      services.session,
      services.realtime,
      store,
      source: src,
      clock: () => _now,
      platform: LivePlatform.android,
      observeLifecycle: false,
      autoTimers: false,
    );
    made.add(c);
    return c;
  }

  LiveSharesStore makeStore() {
    final s = LiveSharesStore(services.api, services.session, services.realtime, clock: () => _now);
    stores.add(s);
    return s;
  }

  Future<String?> begin(LiveShareController c, {int minutes = 60, bool background = false}) =>
      c.start(conversationId: 'c1', precision: 1, minutes: minutes, background: background);

  Future<LiveShareController> started({int minutes = 60, bool background = false}) async {
    final c = make();
    await c.loadConfig();
    expect(await begin(c, minutes: minutes, background: background), isNull);
    await _settle();
    return c;
  }

  void switchUser(String id) {
    services.api.saveTokens({
      'accessToken': 'token-$id',
      'refreshToken': 'r-$id',
      'user': {'id': id, 'displayName': id},
    });
    services.session.updateUser({'id': id, 'displayName': id});
  }

  group('T01 điểm / lỗi GPS của phiên A không tới phiên B', () {
    test('điểm của A về sau khi B chạy → không gửi vào B', () async {
      src.holdCurrent = true;
      final c = await started();
      final a = src.currents.single;
      await c.stop();
      expect(await begin(c), isNull);
      await _settle();
      final b = c.active!.id;
      a.complete(_fix(11));
      await _settle();
      expect(api.only('/point'), isEmpty, reason: 'điểm A không được gửi, kể cả gửi nhầm vào B');
      src.currents.last.complete(_fix(22));
      await _settle();
      expect(api.bodiesOf('PUT /live-shares/$b/point').map((x) => x['latitude']), [22.0]);
    });

    test('lỗi GPS của A về sau khi B chạy → B vẫn lấy vị trí, không báo tạm dừng', () async {
      src.holdCurrent = true;
      final c = await started();
      final a = src.currents.single;
      await c.stop();
      await begin(c);
      await _settle();
      a.completeError(const LocationServiceDisabledException());
      await _settle();
      expect(c.issue, LiveSendIssue.none);
      expect(c.collecting, isTrue);
      expect(src.listening, 1);
      expect(api.only('/pause'), isEmpty);
    });

    test('luồng cũ huỷ chậm: phiên mới chỉ mở luồng sau khi luồng cũ đã đóng', () async {
      final c = await started();
      src.cancelGate = Completer<void>();
      await c.stop();
      await begin(c);
      await _settle();
      expect(src.settings, hasLength(1), reason: 'plugin trả lại luồng cũ (thiết lập cũ) nếu mở khi chưa huỷ xong');
      src.cancelGate!.complete();
      await _settle();
      expect(src.settings, hasLength(2));
      expect(c.collecting, isTrue);
    });
  });

  group('T02 phản hồi HTTP của A không dừng B', () {
    for (final code in [410, 404]) {
      test('PUT của A trả $code sau khi B chạy', () async {
        final c = await started();
        final a = c.active!.id;
        final h = api.hold('PUT /live-shares/$a/point');
        src.ctl.add(_fix(11));
        await _settle();
        await c.stop();
        await begin(c);
        await _settle();
        final b = c.active!.id;
        h.fail(code);
        await _settle();
        expect(c.state, LiveSendState.sharing);
        expect(c.active?.id, b);
        expect(c.collecting, isTrue);
        expect(store.meta('live.active.v1.me'), b);
        expect(c.endedNote, isNull);
      });
    }

    test('pause của A trả 410 sau khi B chạy', () async {
      final c = await started();
      final a = c.active!.id;
      final h = api.hold('POST /live-shares/$a/pause');
      src.ctl.addError(const LocationServiceDisabledException());
      await _settle();
      await c.stop();
      await begin(c);
      await _settle();
      final b = c.active!.id;
      h.fail(410);
      await _settle();
      expect([c.state, c.active?.id, store.meta('live.active.v1.me')], [LiveSendState.sharing, b, b]);
    });

    test('PUT của A còn treo không khoá B; A xong không mở khoá gửi của B', () async {
      final c = await started();
      final ha = api.hold('PUT /live-shares/${c.active!.id}/point');
      src.ctl.add(_fix(11));
      await _settle();
      await c.stop();
      await begin(c);
      await _settle();
      final key = 'PUT /live-shares/${c.active!.id}/point';
      final hb = api.hold(key);
      src.ctl.add(_fix(22));
      await _settle();
      expect(api.bodiesOf(key), hasLength(1), reason: 'B gửi được dù A còn treo');
      ha.ok({'accepted': true});
      await _settle();
      _now = _now.add(const Duration(seconds: 20));
      src.ctl.add(_fix(23));
      await _settle();
      expect(api.peak[key], 1, reason: 'mỗi phiên tối đa một PUT đang chạy');
      hb.ok({'accepted': true});
      await _settle();
      expect(c.sentCount, 2, reason: 'hai điểm của B (điểm thứ hai chờ điểm đầu xong); lần gửi của A không tính cho B');
    });

    test('yêu cầu dừng A lỗi mạng / xong muộn không đổi trạng thái của B', () async {
      final c = await started();
      final a = c.active!.id;
      final h1 = api.hold('POST /live-shares/$a/stop');
      unawaited(c.stop());
      await _settle();
      await begin(c);
      await _settle();
      h1.timeout();
      await _settle();
      expect([c.state, c.issue], [LiveSendState.sharing, LiveSendIssue.none], reason: 'lỗi dừng A không phải lỗi mạng của B');
      src.ctl.addError(const LocationServiceDisabledException());
      await _settle();
      _now = _now.add(const Duration(minutes: 1));
      await c.flushPendingStop();
      await _settle();
      expect(c.issue, LiveSendIssue.gpsOff, reason: 'dừng A xong không xoá cảnh báo GPS của B');
    });
  });

  group('T03 phiên đã kết thúc không hiện lại', () {
    test('Ended tới trong lúc tải → danh sách cũ và Updated cũ đều bị bỏ', () async {
      final s = makeStore();
      s.onEvent(RtEvent('LiveShareUpdated', _share('a')));
      final h = api.hold('GET /live-shares/visible');
      final f = s.load();
      await _settle();
      s.onEvent(RtEvent('LiveShareEnded', {'id': 'a', 'reason': 1}));
      h.ok([_share('a')]);
      await f;
      expect(s.visible(), isEmpty);
      s.onEvent(RtEvent('LiveShareUpdated', _share('a', pointAt: _now.add(const Duration(seconds: 5)))));
      expect(s.visible(), isEmpty);
    });

    test('Ended của phiên chưa có trong kho cũng được nhớ; gói trùng vô hại', () async {
      final s = makeStore();
      final h = api.hold('GET /live-shares/visible');
      final f = s.load(conversationId: 'c1');
      await _settle();
      s.onEvent(RtEvent('LiveShareEnded', {'id': 'a', 'reason': 2}));
      s.onEvent(RtEvent('LiveShareEnded', {'id': 'a', 'reason': 2}));
      h.ok([_share('a'), _share('b')]);
      await f;
      expect(s.visible().map((x) => x.id), ['b']);
      services.realtime.debugReconnected();
      s.onEvent(RtEvent('LiveShareUpdated', _share('a')));
      expect(s.visible(), isEmpty, reason: 'kết nối lại không làm sống lại phiên đã kết thúc');
    });

    test('mất quyền (lý do trống) trong lúc tải → ẩn; được cấp lại thì hiện sau khi máy chủ xác nhận', () async {
      final s = makeStore();
      s.onEvent(RtEvent('LiveShareUpdated', _share('a')));
      final h = api.hold('GET /live-shares/visible');
      final f = s.load();
      await _settle();
      s.onEvent(RtEvent('LiveShareEnded', {'id': 'a', 'reason': null}));
      h.ok([_share('a')]);
      await f;
      expect(s.visible(), isEmpty);
      s.onEvent(RtEvent('LiveShareUpdated', _share('a')));
      await _settle();
      expect(s.visible(), isEmpty, reason: 'gói đến muộn: máy chủ trả 404 → vẫn ẩn');
      api.single['a'] = _share('a', lat: 22);
      s.onEvent(RtEvent('LiveShareUpdated', _share('a')));
      await _settle();
      expect(s.get('a')?.lat, 22.0);
    });

    test('rời phòng trong lúc tải → danh sách cũ không đưa phiên của phòng trở lại', () async {
      final s = makeStore();
      final h = api.hold('GET /live-shares/visible');
      final f = s.load();
      await _settle();
      s.onEvent(RtEvent('ConversationRemoved', {'conversationId': 'c1'}));
      h.ok([_share('a'), _share('b', conv: 'c2')]);
      await f;
      s.onEvent(RtEvent('LiveShareUpdated', _share('a')));
      await _settle();
      expect(s.visible().map((x) => x.id), ['b']);
    });

    test('đăng xuất trong lúc tải → danh sách của tài khoản cũ bị bỏ, lỗi 403 cũ không xoá gì', () async {
      final s = makeStore();
      final h = api.hold('GET /live-shares/visible');
      final h2 = api.hold('GET /live-shares/visible');
      final f = s.load();
      final f2 = expectLater(s.load(conversationId: 'c1'), throwsA(anything));
      await _settle();
      switchUser('other');
      s.onEvent(RtEvent('LiveShareUpdated', _share('z')));
      h.ok([_share('a')]);
      h2.fail(403);
      await f;
      await f2;
      expect(s.visible().map((x) => x.id), ['z']);
    });
  });

  group('T04 thứ tự tải và sự kiện', () {
    test('hai lần tải đảo thứ tự: lần tải cũ về sau không ghi đè', () async {
      final s = makeStore();
      final h1 = api.hold('GET /live-shares/visible'), h2 = api.hold('GET /live-shares/visible');
      final f1 = s.load();
      await _settle();
      final f2 = s.load();
      await _settle();
      final t2 = _now.add(const Duration(seconds: 30));
      h2.ok([_share('b', lat: 22, pointAt: t2)]);
      await f2;
      h1.ok([_share('a'), _share('b', lat: 21)]);
      await f1;
      expect(s.visible().map((x) => x.id), ['b'], reason: 'a đã hết ở lần tải mới hơn');
      expect(s.get('b')!.lat, 22.0);
    });

    test('tải toàn bộ (cũ) và tải phòng (mới) chồng nhau: không lẫn phạm vi', () async {
      final s = makeStore();
      final all = api.hold('GET /live-shares/visible'), room = api.hold('GET /live-shares/visible');
      final f1 = s.load();
      await _settle();
      final f2 = s.load(conversationId: 'c1');
      await _settle();
      room.ok([_share('a', lat: 22, pointAt: _now.add(const Duration(seconds: 9)))]);
      await f2;
      all.ok([_share('a'), _share('gone'), _share('c', conv: 'c2')]);
      await f1;
      expect(s.visible().map((x) => x.id).toSet(), {'a', 'c'}, reason: 'phòng c1 theo lần tải mới; c2 vẫn lấy từ lần tải toàn bộ');
      expect(s.get('a')!.lat, 22.0);
    });

    test('điểm mới / tạm dừng mới từ SignalR không bị danh sách HTTP cũ ghi đè; phiên mới tới trong lúc tải không bị xoá', () async {
      final s = makeStore();
      s.onEvent(RtEvent('LiveShareUpdated', _share('p')));
      s.onEvent(RtEvent('LiveShareUpdated', _share('q')));
      final h = api.hold('GET /live-shares/visible');
      final f = s.load();
      await _settle();
      s.onEvent(RtEvent('LiveShareUpdated', _share('p', lat: 23, pointAt: _now.add(const Duration(seconds: 5)))));
      s.onEvent(RtEvent('LiveShareUpdated', _share('q', pausedAt: _now.add(const Duration(seconds: 5)))));
      s.onEvent(RtEvent('LiveShareUpdated', _share('new')));
      h.ok([_share('p'), _share('q')]);
      await f;
      expect(s.get('p')!.lat, 23.0);
      expect(s.get('q')!.pausedAt, isNotNull, reason: 'pointAt bằng nhau, chỉ trạng thái tạm dừng đổi');
      expect(s.get('new'), isNotNull);
    });

    test('gói Updated trùng đến muộn (chưa tạm dừng, cùng pointAt) không xoá "Tạm dừng"; điểm mới hơn thì xoá', () {
      final s = makeStore();
      final t = _now;
      s.onEvent(RtEvent('LiveShareUpdated', _share('a', pointAt: t, pausedAt: t.add(const Duration(seconds: 5)))));
      s.onEvent(RtEvent('LiveShareUpdated', _share('a', pointAt: t)));
      expect(s.get('a')!.pausedAt, isNotNull);
      s.onEvent(RtEvent('LiveShareUpdated', _share('a', pointAt: t.add(const Duration(seconds: 20)))));
      expect(s.get('a')!.pausedAt, isNull);
    });
  });

  group('T05 không bật nền: Home', () {
    test('Home trong lúc start → không mở GPS, báo tạm dừng một lần; mở lại mới lấy vị trí', () async {
      final c = make();
      await c.loadConfig();
      final h = api.hold('POST /live-shares');
      final f = begin(c);
      await _settle();
      c.onLifecycle(AppLifecycleState.hidden);
      c.onLifecycle(AppLifecycleState.paused);
      h.ok(api.created(api.bodiesOf('POST /live-shares').single));
      expect(await f, isNull);
      await _settle();
      expect([src.settings.length, src.currentCalls, c.collecting], [0, 0, false]);
      expect(c.issue, LiveSendIssue.inBackground);
      expect(api.only('/pause'), hasLength(1));
      c.onLifecycle(AppLifecycleState.resumed);
      await _settle();
      expect([src.settings.length, src.currentCalls, c.collecting], [1, 1, true]);
      expect(c.issue, LiveSendIssue.none);
    });

    test('Home trong lúc đang đo → điểm về muộn bị bỏ, kể cả sau khi mở lại', () async {
      src.holdCurrent = true;
      final c = await started();
      final old = src.currents.single;
      c.onLifecycle(AppLifecycleState.hidden);
      old.complete(_fix(11));
      await _settle();
      expect(api.only('/point'), isEmpty, reason: 'không gửi điểm khi đã xuống nền');
      await c.sendFix(_fix(12));
      expect(api.only('/point'), isEmpty);
      await c.tick();
      expect(src.currentCalls, 1, reason: 'không đo mới trong nền');
      c.onLifecycle(AppLifecycleState.resumed);
      await _settle();
      src.currents.last.complete(_fix(22));
      await _settle();
      expect(api.bodiesOf('PUT /live-shares/${c.active!.id}/point').map((b) => b['latitude']), [22.0]);
    });

    test('lệnh tạm dừng còn treo khi mở lại → điểm mới chờ lệnh đó xong rồi mới gửi (không kẹt "Tạm dừng")', () async {
      final c = await started();
      final id = c.active!.id;
      final h = api.hold('POST /live-shares/$id/pause');
      c.onLifecycle(AppLifecycleState.hidden);
      await _settle();
      c.onLifecycle(AppLifecycleState.resumed);
      src.ctl.add(_fix(22));
      await _settle();
      expect(api.only('/point'), isEmpty, reason: 'gửi trước thì lệnh tạm dừng cũ tới sau sẽ phủ lên điểm mới');
      h.ok(true);
      await Future<void>.delayed(const Duration(milliseconds: 20));
      await _settle();
      expect(api.only('/point'), hasLength(1));
      expect(api.calls.last, 'PUT /live-shares/$id/point');
    });

    test('PUT đang chờ làm mới token mà bấm Dừng → không phát lại PUT', () async {
      final c = await started();
      final id = c.active!.id;
      final h = api.hold('PUT /live-shares/$id/point');
      src.ctl.add(_fix(11));
      await _settle();
      await c.stop();
      expect(h.req!.cancelToken?.isCancelled, isTrue, reason: 'huỷ PUT đang bay: interceptor 401 không gửi lại toạ độ sau khi Dừng');
      h.ok({'accepted': true});
      await _settle();
      expect(c.state, LiveSendState.idle);
    });
  });

  group('T06 chế độ chạy nền thực tế', () {
    test('máy chủ trả background=false → không service, Home là dừng, giao diện nói rõ', () async {
      api.backgroundGranted = false;
      final c = await started(background: true);
      expect((src.settings.single as AndroidSettings).foregroundNotificationConfig, isNull);
      expect(c.backgroundActive, isFalse);
      expect(c.issue, LiveSendIssue.backgroundUnavailable);
      c.onLifecycle(AppLifecycleState.paused);
      await _settle();
      expect([c.collecting, src.listening], [false, 0]);
      expect(api.only('/pause'), hasLength(1));
    });

    test('dịch vụ nền lỗi khi app ở nền → ngừng hẳn, báo tạm dừng, không đo trong nền; mở lại chạy chế độ thường', () async {
      final c = await started(background: true);
      c.onLifecycle(AppLifecycleState.paused);
      final before = src.currentCalls;
      src.ctl.addError(Exception('ForegroundServiceStartNotAllowedException'));
      await _settle();
      _now = _now.add(const Duration(minutes: 3));
      await c.tick();
      await _settle();
      expect(c.backgroundActive, isFalse);
      expect(src.currentCalls, before, reason: 'không đo khi dịch vụ nền đã hỏng');
      expect(api.only('/pause'), hasLength(1));
      c.onLifecycle(AppLifecycleState.resumed);
      await _settle();
      expect(c.collecting, isTrue);
      expect((src.settings.last as AndroidSettings).foregroundNotificationConfig, isNull, reason: 'không tự bật nền lại');
      expect(c.issue, LiveSendIssue.backgroundUnavailable);
    });

    test('một lần đo lẻ lỗi (không phải GPS / quyền) không hạ chế độ nền và không ngắt luồng', () async {
      src.holdCurrent = true;
      final c = await started(background: true);
      src.currents.single.completeError(Exception('không đo được lúc này'));
      await _settle();
      expect([c.backgroundActive, c.collecting, c.issue], [true, true, LiveSendIssue.none]);
    });

    test('mất quyền giữa phiên: nhịp kiểm tra không tự bật hộp xin quyền', () async {
      final c = await started();
      src.perm = LocationPermission.denied;
      src.ctl.addError(const PermissionDeniedException('x'));
      await _settle();
      for (var i = 0; i < 6; i++) {
        _now = _now.add(const Duration(seconds: 5));
        await c.tick();
      }
      expect(src.requests, 0);
      src.perm = LocationPermission.whileInUse;
      _now = _now.add(const Duration(minutes: 1));
      await c.tick();
      expect(c.collecting, isTrue, reason: 'cấp quyền lại trong Cài đặt thì tiếp tục');
    });
  });

  test('T07 accepted=false (stale / out_of_order / thiếu trường) không tính thành công, không gửi lại; accepted=true tính một lần', () async {
    final c = await started();
    final key = 'PUT /live-shares/${c.active!.id}/point';
    var n = 0;
    for (final r in <Object?>[
      {'accepted': false, 'reason': 'stale'},
      {'accepted': false, 'reason': 'out_of_order'},
      <String, dynamic>{},
      null,
    ]) {
      api.pointResult = r;
      src.ctl.add(_fix(21.0 + n++));
      await _settle();
      expect(api.bodiesOf(key), hasLength(n), reason: 'điểm bị từ chối không được phát lại');
      expect([c.sentCount, c.lastSentAt], [0, null], reason: '$r');
      src.ctl.add(_fix(50));
      await _settle();
      expect(api.bodiesOf(key), hasLength(n), reason: 'vẫn giữ nhịp 15 giây giữa hai lần thử');
      _now = _now.add(const Duration(seconds: 20));
    }
    api.pointResult = {'accepted': true};
    src.ctl.add(_fix(30));
    await _settle();
    expect(c.sentCount, 1);
    expect(c.lastSentAt, _now);
  });

  group('T08 một ý định bắt đầu = một phiên', () {
    test('mất phản hồi rồi bấm lại → cùng ID, không gia hạn', () async {
      final c = make();
      await c.loadConfig();
      final t0 = _now;
      final h = api.hold('POST /live-shares');
      final f = begin(c, minutes: 15);
      await _settle();
      h.timeout();
      expect(await f, isNotNull);
      _now = _now.add(const Duration(minutes: 2));
      final h2 = api.hold('POST /live-shares');
      final f2 = begin(c, minutes: 15);
      await _settle();
      expect(api.startIds.toSet(), hasLength(1));
      h2.ok(api.created(api.bodiesOf('POST /live-shares').last, at: t0)); // máy chủ trả phiên đã tạo lần đầu
      expect(await f2, isNull);
      expect(c.remaining, const Duration(minutes: 13));
    });

    test('đổi người nhận sau khi mất phản hồi → dừng phiên cũ trước, rồi mới tạo ID mới', () async {
      final c = make();
      await c.loadConfig();
      final h = api.hold('POST /live-shares');
      final f = c.start(recipientIds: ['u2'], precision: 1, minutes: 60);
      await _settle();
      h.timeout();
      await f;
      final old = api.startIds.single;
      expect(await c.start(recipientIds: ['u3'], precision: 1, minutes: 60), isNull);
      await _settle();
      final stop = api.calls.indexOf('POST /live-shares/$old/stop');
      expect(stop, greaterThan(0));
      expect(api.calls.lastIndexOf('POST /live-shares'), greaterThan(stop));
      expect(api.startIds.toSet(), hasLength(2));
      expect(api.bodiesOf('POST /live-shares').last['recipientIds'], ['u3']);
      expect(c.active!.id, api.startIds.last);
    });

    test('chưa đối soát được phiên cũ (mất mạng) → không tạo phiên mới với người nhận khác', () async {
      final c = make();
      await c.loadConfig();
      final h = api.hold('POST /live-shares');
      final f = c.start(recipientIds: ['u2'], precision: 1, minutes: 60);
      await _settle();
      h.timeout();
      await f;
      final s = api.hold('POST /live-shares/${api.startIds.single}/stop');
      final f2 = c.start(recipientIds: ['u3'], precision: 1, minutes: 60);
      await _settle();
      if (s.reached) s.timeout();
      expect(await f2, isNotNull);
      expect(api.startIds, hasLength(1));
      expect(c.active, isNull);
    });

    test('nhấn đúp / hai lệnh đồng thời → một yêu cầu', () async {
      final c = make();
      await c.loadConfig();
      final r = await Future.wait([begin(c), begin(c)]);
      await _settle();
      expect(r, [null, null]);
      expect(api.starts, hasLength(1));
      expect(src.listening, 1);
    });

    test('409 (phiên của lần trước đã kết thúc, vd. bị máy khác thay) → báo rõ, không tự tạo phiên thay thế', () async {
      final c = make();
      await c.loadConfig();
      final h = api.hold('POST /live-shares');
      final f = begin(c);
      await _settle();
      h.timeout();
      await f;
      api.status['/live-shares'] = 409;
      expect(await begin(c), isNotNull);
      expect(api.startIds.toSet(), hasLength(1));
      api.status.clear();
      expect(await begin(c), isNull);
      expect(api.startIds.toSet(), hasLength(2), reason: 'người dùng bấm lại lần nữa mới là ý định mới');
    });

    test('đăng xuất / đổi tài khoản khi start chưa trả lời → không tạo active cho tài khoản mới, không dùng token mới để dừng', () async {
      final c = make();
      await c.loadConfig();
      final h = api.hold('POST /live-shares');
      final f = begin(c);
      await _settle();
      final id = api.startIds.single;
      switchUser('other');
      h.ok(api.created(api.bodiesOf('POST /live-shares').single));
      await f;
      await _settle();
      expect([c.active, c.collecting, c.state], [null, false, LiveSendState.idle]);
      expect(store.meta('live.active.v1.other'), isNull);
      expect(api.only('/$id/stop'), isEmpty);
      switchUser('me');
      await _settle();
      expect(api.only('/$id/stop'), hasLength(1), reason: 'chủ cũ đăng nhập lại → dừng đúng ID');
      expect(api.auth.last, 'Bearer token-me');
    });

    test('đăng xuất đúng lúc start đang bay → chờ biết kết quả rồi dừng bằng phiên của chủ cũ', () async {
      final c = make();
      await c.loadConfig();
      final h = api.hold('POST /live-shares');
      final f = begin(c);
      await _settle();
      final out = Future.wait([for (final x in List.of(services.session.beforeSignOut)) x()]);
      await _settle();
      h.ok(api.created(api.bodiesOf('POST /live-shares').single));
      await out;
      await f;
      expect(api.only('/${api.startIds.single}/stop'), hasLength(1));
      expect([c.active, src.settings.length], [null, 0]);
    });
  });

  group('T09 giới hạn công việc đồng thời', () {
    test('current() mất 25 giây, nhịp 5 giây → một lượt đo; hết lượt mới đo tiếp', () async {
      src.holdCurrent = true;
      final c = await started();
      for (var i = 0; i < 5; i++) {
        _now = _now.add(const Duration(seconds: 5));
        await c.tick();
      }
      expect(src.currentCalls, 1);
      src.currents.single.complete(_fix(21));
      await _settle();
      expect(api.only('/point'), hasLength(1));
    });

    test('mất mạng 10 phút: thử lại thưa dần, không mỗi 5 giây một lần', () async {
      final c = await started();
      final base = src.currentCalls;
      api.offline = true;
      for (var i = 0; i < 120; i++) {
        _now = _now.add(const Duration(seconds: 5));
        await c.tick();
        await _settle();
      }
      expect(src.currentCalls - base, lessThan(12));
    });

    test('mạng treo khi Dừng: một yêu cầu dừng cho mỗi ID, có giãn cách', () async {
      final c = await started();
      final key = 'POST /live-shares/${c.active!.id}/stop';
      final h = api.hold(key);
      unawaited(c.stop());
      await _settle();
      for (var i = 0; i < 5; i++) {
        _now = _now.add(const Duration(seconds: 5));
        unawaited(c.tick());
        unawaited(c.flushPendingStop());
        await _settle();
      }
      expect(api.peak[key], 1);
      h.fail(503);
      await _settle();
      api.status[key.substring(5)] = 503;
      final n = api.bodiesOf(key).length;
      for (var i = 0; i < 60; i++) {
        _now = _now.add(const Duration(seconds: 5));
        unawaited(c.tick());
        await _settle();
      }
      expect(api.bodiesOf(key).length - n, inInclusiveRange(3, 12), reason: '5 phút: thử lại thưa dần');
      api.status.clear();
      _now = _now.add(const Duration(minutes: 2));
      await c.tick();
      await _settle();
      expect([c.state, c.pendingStopId], [LiveSendState.idle, null]);
    });

    test('yêu cầu dừng A treo không cản B hết hạn', () async {
      final c = await started();
      final stopKey = 'POST /live-shares/${c.active!.id}/stop';
      final h = api.hold(stopKey);
      final h2 = api.hold(stopKey); // mã cũ gửi thêm yêu cầu thứ hai từ nhịp 5 giây rồi chờ nó trước khi kiểm hạn
      unawaited(c.stop());
      await _settle();
      await begin(c, minutes: 15);
      await _settle();
      _now = _now.add(const Duration(minutes: 15));
      unawaited(c.tick());
      await _settle();
      expect([c.active, c.collecting, src.listening], [null, false, 0]);
      h.ok(true);
      expect(h2.reached, isFalse);
    });

    test('kiểm tra GPS / quyền treo → chỉ một lượt', () async {
      final c = await started();
      src.ctl.addError(const LocationServiceDisabledException());
      await _settle();
      final n = src.serviceCalls;
      src.serviceGate = Completer<bool>();
      for (var i = 0; i < 5; i++) {
        _now = _now.add(const Duration(seconds: 5));
        unawaited(c.tick());
        await _settle();
      }
      expect(src.serviceCalls - n, 1);
      src.serviceGate!.complete(true);
      await _settle();
      expect(c.collecting, isTrue);
    });
  });

  test('T10 dừng offline, đóng app, mở lại bằng tài khoản khác rồi về chủ cũ: chỉ gửi stop đúng chủ, không GPS, không toạ độ', () async {
    final c = await started();
    final id = c.active!.id;
    api.offline = true;
    src.ctl.add(_fix(11));
    await _settle();
    await c.stop();
    c.dispose();
    made.remove(c);
    api.offline = false;
    switchUser('other');
    final mark = api.calls.length;
    final c2 = make();
    services.realtime.debugReconnected();
    await _settle();
    expect(api.calls.sublist(mark), isEmpty, reason: 'tài khoản khác không gửi yêu cầu dừng hộ');
    switchUser('me');
    await _settle();
    expect(api.calls.sublist(mark), ['POST /live-shares/$id/stop']);
    expect(api.auth.last, 'Bearer token-me');
    expect([src.settings.length, c2.collecting, c2.state], [1, false, LiveSendState.idle]);
  });

  test('T10b rời tài khoản khi mất mạng: mã cần dừng được giữ cho chủ cũ', () async {
    final c = await started();
    final id = c.active!.id;
    api.offline = true;
    for (final f in List.of(services.session.beforeSignOut)) {
      await f();
    }
    expect([c.active, c.collecting], [null, false]);
    await store.wipe();
    services.api.clearTokens();
    services.session.user = null;
    switchUser('other');
    api.offline = false;
    await _settle();
    expect(api.only('/stop'), isEmpty);
    switchUser('me');
    await _settle();
    expect(api.only('/$id/stop'), hasLength(1));
  });

  group('T11 hết hạn theo giờ máy chủ', () {
    for (final m in [15, 60, 480]) {
      for (final skew in [const Duration(hours: 3), const Duration(hours: -3)]) {
        test('$m phút, máy lệch ${skew.inHours} giờ, mất mạng đúng lúc hết hạn', () async {
          final c = make();
          await c.loadConfig();
          final h = api.hold('POST /live-shares');
          final f = begin(c, minutes: m);
          await _settle();
          final server = _now.toUtc().add(skew);
          h.ok({
            ...api.created(api.bodiesOf('POST /live-shares').single),
            'serverNow': server.toIso8601String(),
            'expiresAt': server.add(Duration(minutes: m)).toIso8601String(),
          });
          expect(await f, isNull);
          final t0 = _now;
          _now = t0.add(Duration(minutes: m) - const Duration(seconds: 1));
          await c.tick();
          expect(c.isSharing, isTrue);
          api.offline = true;
          _now = t0.add(Duration(minutes: m));
          final n = src.currentCalls;
          src.ctl.add(_fix(33));
          await c.tick();
          await _settle();
          expect([c.state, src.listening], [LiveSendState.ended, 0]);
          api.offline = false;
          services.realtime.debugReconnected();
          await c.tick();
          await _settle();
          expect(api.only('/point'), isEmpty);
          expect(src.currentCalls, n);
        });
      }
    }

    test('phản hồi start chậm 20 giây không kéo dài phiên quá hạn của máy chủ', () async {
      final c = make();
      await c.loadConfig();
      final t0 = _now;
      final h = api.hold('POST /live-shares');
      final f = begin(c, minutes: 15);
      await _settle();
      final r = api.created(api.bodiesOf('POST /live-shares').single);
      _now = t0.add(const Duration(seconds: 20));
      h.ok(r);
      await f;
      _now = t0.add(const Duration(minutes: 15));
      await c.tick();
      expect(c.isSharing, isFalse);
    });

    test('người nhận mất SignalR: phiên quá hạn tự biến mất và báo cho giao diện (số đếm)', () async {
      final s = makeStore();
      final sh = _share('a')..['expiresAt'] = _now.toUtc().add(const Duration(milliseconds: 60)).toIso8601String();
      s.onEvent(RtEvent('LiveShareUpdated', sh));
      expect(s.visible(), hasLength(1));
      var notified = 0;
      s.addListener(() => notified++);
      _now = _now.add(const Duration(seconds: 1));
      await Future<void>.delayed(const Duration(milliseconds: 1300));
      expect(notified, 1);
      expect(s.get('a'), isNull);
    });
  });

  group('T12 phạm vi phòng / bạn bè', () {
    test('phòng 1-1 chỉ hiện phiên "bạn bè chọn riêng" của người kia, không hiện phiên họ chia sẻ vào nhóm khác', () async {
      final s = makeStore();
      api.visible = [_share('f', conv: null)];
      await s.load(conversationId: 'dm', directOwners: {'u2'});
      s.onEvent(RtEvent('LiveShareUpdated', _share('g', conv: 'nhom')));
      expect(s.visible(conversationId: 'dm').map((x) => x.id), ['f']);
      expect(s.visible(conversationId: 'nhom').map((x) => x.id), ['g']);
      api.visible = [];
      await s.load(conversationId: 'dm', directOwners: {'u2'});
      expect(s.visible(conversationId: 'dm'), isEmpty, reason: 'phiên bạn bè không còn trong phản hồi của phòng 1-1 → bỏ');
      expect(s.visible().map((x) => x.id), ['g'], reason: 'tải phòng này không xoá phiên của phòng khác');
    });

    test('huỷ kết bạn: phiên bạn bè mất, phiên trong nhóm chung còn quyền thì hiện lại ngay (máy chủ xác nhận)', () async {
      final s = makeStore();
      s.onEvent(RtEvent('LiveShareUpdated', _share('f', conv: null)));
      s.onEvent(RtEvent('LiveShareUpdated', _share('g', conv: 'nhom')));
      s.onEvent(RtEvent('LiveShareUpdated', _share('x', owner: 'u3', conv: 'nhom')));
      api.single['g'] = _share('g', conv: 'nhom');
      s.onEvent(RtEvent('RelationshipChanged', {'userId': 'u2'}));
      expect(s.visible().map((x) => x.id), ['x'], reason: 'ẩn ngay trong lúc chờ xác nhận');
      await _settle();
      expect(s.visible().map((x) => x.id).toSet(), {'x', 'g'});
    });

    test('bị xoá khỏi nhóm rồi vào lại: phiên của nhóm hiện lại sau khi tải', () async {
      final s = makeStore();
      s.onEvent(RtEvent('LiveShareUpdated', _share('a')));
      s.onEvent(RtEvent('ConversationRemoved', {'conversationId': 'c1'}));
      expect(s.visible(), isEmpty);
      api.visible = [_share('a')];
      await s.load(conversationId: 'c1');
      expect(s.visible(conversationId: 'c1'), hasLength(1));
      s.onEvent(RtEvent('LiveShareUpdated', _share('a', lat: 24, pointAt: _now.add(const Duration(seconds: 9)))));
      expect(s.get('a')!.lat, 24.0);
    });
  });

  group('Giao diện', () {
    late LiveShareController ctl;
    late LiveSharesStore viewer;

    Future<void> settleUi(WidgetTester t) async {
      for (var i = 0; i < 10; i++) {
        await t.pump(const Duration(milliseconds: 60));
      }
    }

    Future<void> pumpUi(WidgetTester t, Widget home) async {
      await t.pumpWidget(
        ProviderScope(
          overrides: [
            liveShareControllerProvider.overrideWith(
              (ref) => ctl = LiveShareController(
                services.api,
                services.session,
                services.realtime,
                store,
                source: src,
                clock: () => _now,
                platform: LivePlatform.android,
                observeLifecycle: false,
                autoTimers: false,
              ),
            ),
            liveSharesProvider.overrideWith((ref) => viewer = LiveSharesStore(services.api, services.session, services.realtime, clock: () => _now)),
          ],
          child: MaterialApp(
            theme: buildTheme(Brightness.light, AppColors.seeds.first),
            builder: (c, child) => LiveShareSenderShell(child: child!),
            home: home,
          ),
        ),
      );
      await settleUi(t);
    }

    Widget opener() => Consumer(
      builder: (context, ref, _) => Scaffold(
        body: Center(
          child: TextButton(
            key: const ValueKey('open'),
            onPressed: () => showLiveShareStartSheet(
              context,
              ref,
              conversation: {
                'id': 'c1',
                'type': 2,
                'name': 'Nhóm',
                'members': [
                  {'id': 'me'},
                  {'id': 'u2'},
                ],
              },
            ),
            child: const Text('Mở'),
          ),
        ),
      ),
    );

    testWidgets('T08 đóng bảng khi start chưa trả lời = huỷ: không chia sẻ, phiên máy chủ lỡ tạo bị dừng', (t) async {
      await pumpUi(t, opener());
      final h = api.hold('POST /live-shares');
      await t.tap(find.byKey(const ValueKey('open')));
      await settleUi(t);
      await t.ensureVisible(find.byKey(const ValueKey('live-start')));
      await t.tap(find.byKey(const ValueKey('live-start')));
      await settleUi(t);
      expect(h.reached, isTrue);
      Navigator.of(t.element(find.byKey(const ValueKey('live-start')))).pop();
      await settleUi(t);
      h.ok(api.created(api.bodiesOf('POST /live-shares').single));
      await settleUi(t);
      expect(ctl.active, isNull);
      expect(src.settings, isEmpty, reason: 'không mở GPS sau khi đã huỷ');
      expect(api.only('/${api.startIds.single}/stop'), hasLength(1));
      expect(find.byKey(const ValueKey('live-sender-bar')), findsNothing);
      expect(t.takeException(), isNull);
      await t.pumpWidget(const SizedBox());
    });

    testWidgets('T03 bản đồ: phiên đang chọn kết thúc → bỏ chọn, không nhảy sang người khác', (t) async {
      api.visible = [_share('a'), _share('b', owner: 'u3', lat: 22)];
      await pumpUi(t, const LiveMapPage(focus: 'a'));
      ListTile tile(String id) => t.widget<ListTile>(find.byKey(ValueKey('live-item:$id')));
      expect(tile('a').selected, isTrue);
      viewer.onEvent(RtEvent('LiveShareEnded', {'id': 'a', 'reason': 1}));
      await settleUi(t);
      expect(find.byKey(const ValueKey('live-item:a')), findsNothing);
      expect(tile('b').selected, isFalse);
      expect(t.takeException(), isNull);
      await t.pumpWidget(const SizedBox());
    });

    testWidgets('T10 mở lại app khi chưa có mạng: không nói "đã được dừng" trước khi máy chủ xác nhận', (t) async {
      store.setMeta('live.active.v1.me', 'phien-cu');
      api.offline = true;
      await pumpUi(t, opener());
      expect(find.text('Đã dừng lấy vị trí trên máy'), findsOneWidget);
      expect(find.textContaining('Máy chủ chưa xác nhận dừng'), findsOneWidget);
      expect(find.textContaining('đã được dừng'), findsNothing);
      await t.pumpWidget(const SizedBox());
    });
  });
}
