// Map V6 — MAP-02: đăng xuất khi máy chủ chưa xác nhận dừng chia sẻ vị trí trực tiếp.
// Đi qua Session.logout / Session.login thật (kho bị xoá khi đăng xuất và khi đăng nhập tài khoản khác), API / GPS / đồng hồ giả.
// Không mạng thật (trừ máy chủ giả trên loopback ở ca 401), không toạ độ / tài khoản thật.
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
import 'package:lht_money/features/map/live_share_ui.dart';
import 'package:lht_money/providers.dart';

DateTime _now = DateTime(2026, 12, 24, 9);

const _warnTitle = 'Máy này đã ngừng gửi vị trí.';
const _warnBody = 'Máy chủ chưa xác nhận dừng chia sẻ. Người nhận có thể vẫn thấy vị trí cuối đến khi phiên hết hạn.';

class _Held {
  final _c = Completer<(int, Object?)>();
  void ok() => _c.complete((200, true));
  void fail(int status) => _c.complete((status, null));
  void timeout() => _c.completeError(DioException(requestOptions: RequestOptions(), type: DioExceptionType.receiveTimeout));
}

/// Máy chủ giả: ghi lại đường dẫn + token của mọi yêu cầu.
class _Api implements HttpClientAdapter {
  final calls = <String>[];
  final auth = <String?>[];
  final holds = <String, List<_Held>>{};
  bool offline = false;

  _Held hold(String key) {
    final h = _Held();
    (holds[key] ??= []).add(h);
    return h;
  }

  List<int> _idx(bool Function(String) f) => [
    for (var i = 0; i < calls.length; i++)
      if (f(calls[i])) i,
  ];
  List<String> get stops => [for (final i in _idx((c) => c.endsWith('/stop'))) calls[i]];
  List<String?> get stopAuth => [for (final i in _idx((c) => c.endsWith('/stop'))) auth[i]];
  List<String> get points => calls.where((c) => c.endsWith('/point') || c.endsWith('/pause')).toList();

  @override
  Future<ResponseBody> fetch(RequestOptions o, Stream<Uint8List>? requestStream, Future<void>? cancelFuture) async {
    if (offline) throw DioException(requestOptions: o, type: DioExceptionType.connectionError);
    final path = o.uri.path.replaceFirst('/api/v1', '');
    final key = '${o.method} $path';
    final body = o.data is Map ? (o.data as Map).cast<String, dynamic>() : <String, dynamic>{};
    calls.add(key);
    auth.add(o.headers['Authorization'] as String?);
    var code = 200;
    Object? data = true;
    if (path == '/live-shares/config') {
      data = {
        'enabled': true,
        'backgroundAllowed': true,
        'durationsMinutes': [15, 60, 480],
        'minIntervalSeconds': 15,
      };
    } else if (key == 'POST /live-shares') {
      data = {
        'id': body['id'],
        'owner': {'id': 'me', 'displayName': 'Tôi'},
        'conversationId': body['conversationId'],
        'precision': body['precision'],
        'durationMinutes': body['durationMinutes'],
        'background': false,
        'expiresAt': _now.toUtc().add(Duration(minutes: body['durationMinutes'] as int)).toIso8601String(),
        'serverNow': _now.toUtc().toIso8601String(),
      };
    } else if (path == '/live-shares/mine') {
      data = <Object>[];
    } else if (path == '/auth/login') {
      final id = body['login'] as String;
      data = {
        'accessToken': 'token-$id',
        'refreshToken': 'r-$id',
        'user': {'id': id, 'displayName': id},
      };
    } else if (path == '/me/permissions') {
      data = {'codes': <String>[], 'roles': <String>[], 'menu': <Object>[]};
    } else if (path.startsWith('/sync') || path == '/me') {
      code = 503;
    } else if (path.endsWith('/point')) {
      data = {'accepted': true};
    }
    final q = holds[key];
    if (q != null && q.isNotEmpty) {
      final (c, d) = await q.removeAt(0)._c.future;
      code = c;
      data = d;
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
  final ctls = <StreamController<LiveFix>>[];
  int get listening => ctls.where((c) => c.hasListener).length;

  @override
  Future<bool> serviceEnabled() async => true;
  @override
  Future<LocationPermission> checkPermission() async => LocationPermission.whileInUse;
  @override
  Future<LocationPermission> requestPermission() async => LocationPermission.whileInUse;
  @override
  Stream<LiveFix> watch(LocationSettings s) {
    final c = StreamController<LiveFix>();
    ctls.add(c);
    return c.stream;
  }

  @override
  Future<LiveFix?> current(LocationSettings s) async => null;
}

Future<void> _settle() async {
  for (var i = 0; i < 20; i++) {
    await Future<void>.delayed(Duration.zero);
  }
}

void main() {
  late LocalStore store;
  late _Api api;
  late _Src src;
  final made = <LiveShareController>[];

  setUp(() async {
    _now = DateTime(2026, 12, 24, 9);
    final dir = await Directory.systemTemp.createTemp('lht_map_v6_signout');
    Hive.init(dir.path);
    store = LocalStore();
    await store.initForTest(filesDir: '${dir.path}/f');
    await store.wipe(); // hộp Hive dùng lại giữa các ca: không để mã chờ của ca trước rò sang ca sau
    services = Services.forTest(store);
    // SignalR không kết nối được (cổng đóng) → bỏ qua nhanh; mọi lệnh REST đi qua adapter giả.
    services.api.baseUrl = 'http://127.0.0.1:9';
    services.api.saveTokens({
      'accessToken': 'token-me',
      'refreshToken': 'r-me',
      'user': {'id': 'me', 'displayName': 'Tôi'},
    });
    services.session.updateUser({'id': 'me', 'displayName': 'Tôi'});
    store.setMeta('lastUserId', 'me');
    MapTileConfig.setEnabled(store, false);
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

  LiveShareController make({Duration wait = const Duration(seconds: 8)}) {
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
      signOutWait: wait,
    );
    made.add(c);
    return c;
  }

  Future<LiveShareController> started({int minutes = 60, Duration wait = const Duration(seconds: 8)}) async {
    final c = make(wait: wait);
    await c.loadConfig();
    expect(await c.start(conversationId: 'c1', precision: 1, minutes: minutes), isNull);
    await _settle();
    expect(src.listening, 1);
    return c;
  }

  Future<void> logout() async {
    expect(await services.session.logout(discardPending: true), 0);
    await _settle();
    expect(services.session.isLoggedIn, isFalse);
  }

  Future<void> login(String id) async {
    await services.session.login(id, 'mat-khau-gia');
    await _settle();
  }

  test('S01 đăng xuất khi mất mạng: dừng GPS ngay, không gửi toạ độ, mã dừng giữ cho đúng chủ', () async {
    final c = await started();
    final id = c.active!.id;
    api.offline = true;
    final out = logout();
    await Future<void>.delayed(Duration.zero);
    expect([src.listening, c.collecting, c.active], [0, false, null], reason: 'dừng lấy vị trí ngay, trước khi đăng xuất xong');
    await out;
    expect(store.meta('live.pendingStop.v1.me'), contains(id));
    expect(api.points, isEmpty, reason: 'không xếp hàng / gửi toạ độ');
    expect(c.stopUnconfirmedAfterSignOut, isTrue);
    expect(c.state, LiveSendState.idle);
  });

  test('S02 yêu cầu dừng treo (timeout): đăng xuất không bị chặn quá thời gian chờ, vẫn cảnh báo; phản hồi lỗi về sau không đổi gì', () async {
    final c = await started(wait: const Duration(milliseconds: 50));
    final id = c.active!.id;
    final h = api.hold('POST /live-shares/$id/stop');
    final sw = Stopwatch()..start();
    await logout();
    expect(sw.elapsed, lessThan(const Duration(seconds: 5)));
    expect([src.listening, c.collecting], [0, false]);
    expect(c.stopUnconfirmedAfterSignOut, isTrue);
    h.timeout();
    await _settle();
    expect(c.stopUnconfirmedAfterSignOut, isTrue);
    expect(store.meta('live.pendingStop.v1.me'), contains(id));
  });

  for (final code in [200, 404]) {
    test('S07 phản hồi đến muộn ($code) sau khi đã đăng xuất = máy chủ xác nhận: hết cảnh báo, bỏ mã của chủ cũ, A quay lại không gửi nữa', () async {
      final c = await started(wait: const Duration(milliseconds: 50));
      final id = c.active!.id;
      final h = api.hold('POST /live-shares/$id/stop');
      await logout();
      expect(c.stopUnconfirmedAfterSignOut, isTrue);
      code == 200 ? h.ok() : h.fail(code);
      await _settle();
      expect(c.stopUnconfirmedAfterSignOut, isFalse);
      expect(store.meta('live.pendingStop.v1.me'), isNull);
      await login('me');
      expect(api.stops, hasLength(1));
      expect(c.state, LiveSendState.idle);
    });
  }

  test('S08 mở lại app khi đang đăng xuất: cảnh báo vẫn còn; B đăng nhập (xoá kho) rồi A quay lại vẫn dừng đúng mã bằng token A', () async {
    final c = await started();
    final id = c.active!.id;
    api.offline = true;
    await logout();
    c.dispose();
    made.remove(c);
    final c2 = make();
    expect(c2.stopUnconfirmedAfterSignOut, isTrue, reason: 'cảnh báo lưu trên máy, đọc được sau khi mở lại');
    api.offline = false;
    await login('b');
    expect(c2.stopUnconfirmedAfterSignOut, isFalse);
    expect(api.stops, isEmpty);
    await services.session.logout(discardPending: true);
    await _settle();
    expect(c2.stopUnconfirmedAfterSignOut, isFalse, reason: 'B không có phiên nào chưa dừng');
    await login('me');
    expect(api.stops, ['POST /live-shares/$id/stop']);
    expect(api.stopAuth, ['Bearer token-me']);
  });

  test('S04 A đăng xuất offline → B đăng nhập (kho bị xoá) → không dừng hộ bằng B; A đăng nhập lại → gửi stop bằng token A, không gửi toạ độ cũ', () async {
    final c = await started();
    final id = c.active!.id;
    api.offline = true;
    await logout();
    api.offline = false;
    await login('b');
    expect(api.stops, isEmpty, reason: 'không dùng tài khoản B để dừng phiên của A');
    await services.session.logout(discardPending: true);
    await _settle();
    await login('me');
    expect(api.stops, ['POST /live-shares/$id/stop'], reason: 'chủ cũ đăng nhập lại → gửi đúng mã');
    expect(api.stopAuth, ['Bearer token-me']);
    expect(api.points, isEmpty);
    expect([src.listening, c.collecting], [0, false]);
    expect(store.meta('live.pendingStop.v1.me'), isNull, reason: 'máy chủ xác nhận → bỏ mã');
  });

  test('S05 phiên hết hạn trong lúc đã đăng xuất: bỏ mã theo hạn cuối của máy chủ, không gửi stop khi A quay lại', () async {
    final c = await started(minutes: 15);
    api.offline = true;
    await logout();
    expect(c.stopUnconfirmedAfterSignOut, isTrue);
    _now = _now.add(const Duration(minutes: 16));
    await c.tick();
    expect(c.stopUnconfirmedAfterSignOut, isFalse, reason: 'phiên chắc chắn đã hết hạn → thôi cảnh báo');
    api.offline = false;
    await login('me');
    expect(api.stops, isEmpty);
    expect(store.meta('live.pendingStop.v1.me'), isNull);
  });

  test('S06 đăng xuất có mạng: máy chủ xác nhận dừng → không giữ mã', () async {
    final c = await started();
    final id = c.active!.id;
    await logout();
    expect(api.stops, ['POST /live-shares/$id/stop']);
    expect(api.stopAuth, ['Bearer token-me']);
    expect(store.meta('live.pendingStop.v1.me'), isNull);
    expect(c.stopUnconfirmedAfterSignOut, isFalse);
    await login('me');
    expect(api.stops, hasLength(1), reason: 'không gửi lại');
  });

  test('S03 mất phản hồi dù máy chủ đã dừng: giữ mã; A đăng nhập lại → gửi lại (idempotent) → bỏ mã', () async {
    final c = await started();
    final id = c.active!.id;
    final h = api.hold('POST /live-shares/$id/stop');
    final out = logout();
    await _settle();
    h.timeout();
    await out;
    expect(store.meta('live.pendingStop.v1.me'), contains(id));
    expect(c.stopUnconfirmedAfterSignOut, isTrue);
    await login('me');
    expect(c.stopUnconfirmedAfterSignOut, isFalse);
    expect(api.stops, hasLength(2));
    expect(api.stopAuth.last, 'Bearer token-me');
    expect(store.meta('live.pendingStop.v1.me'), isNull);
  });

  testWidgets('S09 cảnh báo đọc được sau khi rời tài khoản (thanh ngoài Navigator, ở màn đăng nhập); Đóng thì ẩn', (t) async {
    late LiveShareController ctl;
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
          liveSharesProvider.overrideWith((ref) => LiveSharesStore(services.api, services.session, services.realtime, clock: () => _now)),
        ],
        child: MaterialApp(
          theme: buildTheme(Brightness.light, AppColors.seeds.first),
          builder: (c, child) => LiveShareSenderShell(child: child!),
          home: const Scaffold(body: Center(child: Text('Màn chính'))),
        ),
      ),
    );
    await t.runAsync(() async {
      await ctl.loadConfig();
      await ctl.start(conversationId: 'c1', precision: 1, minutes: 60);
      api.offline = true;
      await services.session.logout(discardPending: true);
      await _settle();
    });
    await t.pump();
    // Sang màn đăng nhập (route khác): thanh vẫn ở trên cùng.
    final nav = t.state<NavigatorState>(find.byType(Navigator));
    unawaited(
      nav.push(
        MaterialPageRoute<void>(
          builder: (_) => const Scaffold(body: Center(child: Text('Đăng nhập'))),
        ),
      ),
    );
    for (var i = 0; i < 10; i++) {
      await t.pump(const Duration(milliseconds: 60));
    }
    expect(find.text('Đăng nhập'), findsOneWidget);
    expect(find.text(_warnTitle), findsOneWidget);
    expect(find.text(_warnBody), findsOneWidget);
    await t.tap(find.byKey(const ValueKey('live-dismiss')));
    await t.pump();
    expect(find.text(_warnTitle), findsNothing);
    await t.pumpWidget(const SizedBox());
  });
}
