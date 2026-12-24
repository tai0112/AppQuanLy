// Map V6 — giao diện chia sẻ vị trí trực tiếp: bảng bắt đầu (chọn người nhận / độ chính xác / thời hạn / chạy nền rồi mới xác nhận),
// thanh "Đang chia sẻ" (còn lại + Dừng; Dừng lúc mất mạng → cảnh báo chưa xác nhận), dải người nhận trong phòng chat
// ("Cập nhật lần cuối …" / "Tạm dừng"); 320 dp, chữ lớn, nền tối, giảm chuyển động.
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
import 'package:intl/date_symbol_data_local.dart';
import 'package:lht_money/core/theme.dart';
import 'package:lht_money/data/local_store.dart';
import 'package:lht_money/data/map/live_share.dart';
import 'package:lht_money/data/map/map_tiles.dart';
import 'package:lht_money/features/map/live_share_ui.dart';
import 'package:lht_money/providers.dart';

DateTime _now = DateTime(2026, 12, 24, 9);

class _Api implements HttpClientAdapter {
  final calls = <String>[];
  final bodies = <String, Object?>{};
  bool offline = false;
  List<Map<String, dynamic>> visible = [];

  @override
  Future<ResponseBody> fetch(RequestOptions o, Stream<Uint8List>? requestStream, Future<void>? cancelFuture) async {
    if (offline) throw DioException(requestOptions: o, type: DioExceptionType.connectionError);
    final path = o.uri.path.replaceFirst('/api/v1', '');
    calls.add('${o.method} $path');
    bodies['${o.method} $path'] = o.data;
    Object? data = true;
    if (path == '/live-shares/config') {
      data = {
        'enabled': true,
        'backgroundAllowed': true,
        'durationsMinutes': [15, 60, 480],
      };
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
    } else if (path == '/live-shares/visible') {
      data = visible;
    }
    return ResponseBody.fromString(
      jsonEncode({'success': true, 'data': data, 'error': null}),
      200,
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
  final ctl = <StreamController<LiveFix>>[];
  @override
  Future<bool> serviceEnabled() async => service;
  @override
  Future<LocationPermission> checkPermission() async => LocationPermission.whileInUse;
  @override
  Future<LocationPermission> requestPermission() async => LocationPermission.whileInUse;
  @override
  Stream<LiveFix> watch(LocationSettings settings) => (ctl..add(StreamController<LiveFix>())).last.stream;
  @override
  Future<LiveFix?> current(LocationSettings settings) async => null;
}

Map<String, dynamic> _share(String id, {DateTime? pointAt, DateTime? pausedAt, int? pauseReason}) => {
  'id': id,
  'owner': {'id': 'u2', 'displayName': 'Bạn A'},
  'conversationId': 'c1',
  'precision': 1,
  'durationMinutes': 60,
  'expiresAt': _now.toUtc().add(const Duration(minutes: 60)).toIso8601String(),
  'latitude': 21.0285,
  'longitude': 105.8542,
  'pointAt': pointAt?.toUtc().toIso8601String(),
  'pausedAt': pausedAt?.toUtc().toIso8601String(),
  'pauseReason': pauseReason,
  'serverNow': _now.toUtc().toIso8601String(),
};

const _friends = [
  {'id': 'u2', 'displayName': 'Bạn A'},
  {'id': 'u3', 'displayName': 'Bạn B có tên rất dài để thử xuống dòng trên màn hình hẹp'},
];

Map<String, dynamic> _conv() => {
  'id': 'c1',
  'type': 2,
  'name': 'Nhóm bạn',
  'members': [
    {'id': 'me', 'displayName': 'Tôi'},
    {'id': 'u2', 'displayName': 'Bạn A'},
    {'id': 'u3', 'displayName': 'Bạn B'},
  ],
};

/// Màn thử: nút mở bảng bắt đầu (bạn bè hoặc phòng) + dải người nhận của phòng c1.
class _Host extends ConsumerWidget {
  const _Host({this.room = false});
  final bool room;
  @override
  Widget build(BuildContext context, WidgetRef ref) => Scaffold(
    appBar: AppBar(title: const Text('Phòng')),
    body: Column(
      children: [
        const LiveShareRoomStrip(conversationId: 'c1'),
        TextButton(
          key: const ValueKey('open'),
          onPressed: () => showLiveShareStartSheet(context, ref, conversation: room ? _conv() : null, friends: room ? null : _friends),
          child: const Text('Mở'),
        ),
      ],
    ),
  );
}

void main() {
  late _Api api;
  late _Src src;
  late LocalStore store;

  setUpAll(() => initializeDateFormatting('vi'));

  setUp(() async {
    _now = DateTime(2026, 12, 24, 9);
    final dir = await Directory.systemTemp.createTemp('lht_map_v6_ui');
    Hive.init(dir.path);
    store = LocalStore();
    await store.initForTest(filesDir: '${dir.path}/f');
    services = Services.forTest(store);
    services.api.saveTokens({
      'accessToken': 'a',
      'refreshToken': 'r',
      'user': {'id': 'me', 'displayName': 'Tôi'},
    });
    services.session.updateUser({'id': 'me', 'displayName': 'Tôi'});
    MapTileConfig.setEnabled(store, false);
    api = _Api();
    services.api.testAdapter = api;
    src = _Src();
  });

  Future<void> pump(WidgetTester t, Widget home, {bool small = false}) async {
    if (small) {
      t.view.physicalSize = const Size(320, 720);
      t.view.devicePixelRatio = 1;
      addTearDown(t.view.reset);
    }
    await t.pumpWidget(
      ProviderScope(
        overrides: [
          liveShareControllerProvider.overrideWith(
            (ref) => LiveShareController(
              services.api,
              services.session,
              services.realtime,
              services.store,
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
          darkTheme: buildTheme(Brightness.dark, AppColors.seeds.first),
          themeMode: small ? ThemeMode.dark : ThemeMode.light,
          builder: (c, child) {
            final shell = LiveShareSenderShell(child: child!);
            return small
                ? MediaQuery(
                    data: MediaQuery.of(c).copyWith(textScaler: const TextScaler.linear(2), disableAnimations: true),
                    child: shell,
                  )
                : shell;
          },
          home: home,
        ),
      ),
    );
    await settle(t);
  }

  Future<void> tapKey(WidgetTester t, String key) async {
    await t.ensureVisible(find.byKey(ValueKey(key)));
    await t.tap(find.byKey(ValueKey(key)));
    await settle(t);
  }

  testWidgets('UI01 bảng bắt đầu (bạn bè): phải chọn người nhận; chọn gần đúng / 8 giờ / chạy nền rồi mới gửi; thanh "Đang chia sẻ" + Dừng', (t) async {
    await pump(t, const _Host());
    expect(find.byKey(const ValueKey('live-sender-bar')), findsNothing, reason: 'mặc định tắt');
    await tapKey(t, 'open');
    expect(find.text('Chia sẻ vị trí trực tiếp'), findsOneWidget);
    expect(api.calls.where((c) => c == 'POST /live-shares'), isEmpty, reason: 'mở bảng chưa tạo phiên');
    final sw = t.widget<SwitchListTile>(find.byKey(const ValueKey('live-bg')));
    expect(sw.value, isFalse, reason: '"Tiếp tục cập nhật khi thoát app" tắt mặc định');
    expect(find.text('Tiếp tục cập nhật khi thoát app'), findsOneWidget);

    await tapKey(t, 'live-start');
    expect(find.byKey(const ValueKey('live-error')), findsOneWidget);
    expect(find.text('Chọn ít nhất một người bạn'), findsOneWidget);
    expect(api.calls.where((c) => c == 'POST /live-shares'), isEmpty);

    await tapKey(t, 'live-friend:u2');
    await tapKey(t, 'live-prec:2');
    await tapKey(t, 'live-dur:480');
    await tapKey(t, 'live-bg');
    await tapKey(t, 'live-start');
    final body = (api.bodies['POST /live-shares'] as Map).cast<String, dynamic>();
    expect(body['recipientIds'], ['u2']);
    expect(body.containsKey('conversationId'), isFalse);
    expect([body['precision'], body['durationMinutes'], body['background']], [2, 480, true]);
    expect(src.ctl, hasLength(1), reason: 'bắt đầu lấy vị trí sau khi máy chủ tạo phiên');

    expect(find.byKey(const ValueKey('live-sender-bar')), findsOneWidget);
    expect(find.text('Đang chia sẻ vị trí · còn 8 giờ'), findsOneWidget);
    expect(find.textContaining('Tiếp tục cập nhật khi thoát app · gần đúng ~1 km'), findsOneWidget);
    await tapKey(t, 'live-stop');
    expect(api.calls.last, endsWith('/stop'));
    expect(find.byKey(const ValueKey('live-sender-bar')), findsNothing);
    expect(src.ctl.single.hasListener, isFalse);
    await t.pumpWidget(const SizedBox());
  });

  testWidgets('UI02 phòng nhóm ở 320 dp chữ lớn nền tối; Dừng lúc mất mạng → cảnh báo chưa xác nhận, có mạng lại → gửi dừng', (t) async {
    await pump(t, const _Host(room: true), small: true);
    await tapKey(t, 'open');
    expect(find.byKey(const ValueKey('live-recipient-room')), findsOneWidget);
    expect(find.text('Nhóm bạn'), findsOneWidget);
    await tapKey(t, 'live-start');
    final body = (api.bodies['POST /live-shares'] as Map).cast<String, dynamic>();
    expect([body['conversationId'], body['durationMinutes'], body['background'], body['precision']], ['c1', 15, false, 1]);
    expect(find.text('Đang chia sẻ vị trí · còn 15 phút'), findsOneWidget);
    expect(find.text('Chỉ cập nhật khi đang mở LinTin'), findsOneWidget);
    expect(t.takeException(), isNull);

    api.offline = true;
    await tapKey(t, 'live-stop');
    expect(find.text('Đã dừng lấy vị trí trên máy'), findsOneWidget);
    expect(find.text('Máy chủ chưa xác nhận dừng — sẽ tự gửi lại yêu cầu dừng khi có mạng.'), findsOneWidget);
    expect(src.ctl.single.hasListener, isFalse, reason: 'ngừng lấy vị trí ngay dù chưa gửi được');

    api.offline = false;
    await tapKey(t, 'live-retry-stop');
    expect(api.calls.last, endsWith('/stop'));
    expect(find.byKey(const ValueKey('live-sender-bar')), findsNothing);
    expect(t.takeException(), isNull);
    await t.pumpWidget(const SizedBox());
  });

  testWidgets('UI03 GPS tắt khi bắt đầu → báo lỗi trong bảng, không tạo phiên', (t) async {
    src.service = false;
    await pump(t, const _Host(room: true));
    await tapKey(t, 'open');
    await tapKey(t, 'live-start');
    expect(t.widget<Text>(find.byKey(const ValueKey('live-error'))).data, contains('GPS'));
    expect(api.calls.where((c) => c == 'POST /live-shares'), isEmpty);
    expect(src.ctl, isEmpty);
    await t.pumpWidget(const SizedBox());
  });

  testWidgets('UI04 người nhận trong phòng: "Cập nhật lần cuối" → "Tạm dừng"; kết thúc / mất quyền → dải biến mất', (t) async {
    api.visible = [_share('s1', pointAt: _now)];
    await pump(t, const _Host(), small: true);
    expect(api.calls, contains('GET /live-shares/visible'));
    expect(find.byKey(const ValueKey('live-room-strip')), findsOneWidget);
    expect(find.text('Bạn A đang chia sẻ vị trí'), findsOneWidget);
    expect(find.text('Cập nhật lần cuối 09:00'), findsOneWidget);

    _now = _now.add(const Duration(minutes: 1));
    services.realtime.debugEmit('LiveShareUpdated', _share('s1', pointAt: _now.subtract(const Duration(minutes: 1)), pausedAt: _now, pauseReason: 1));
    await settle(t);
    expect(find.text('Tạm dừng (đã thoát ứng dụng) · Cập nhật lần cuối 09:00'), findsOneWidget);

    // Không còn gói mới quá 5 phút (người gửi mất sóng) → tự hiện "Tạm dừng · … phút trước".
    // (Máy chủ chỉ xoá "Tạm dừng" khi có điểm MỚI hơn; cùng một điểm mà hết tạm dừng là gói cũ đến muộn.)
    services.realtime.debugEmit('LiveShareUpdated', _share('s1', pointAt: _now.subtract(const Duration(seconds: 30))));
    await settle(t);
    expect(find.text('Cập nhật lần cuối 09:00'), findsOneWidget);
    _now = _now.add(const Duration(minutes: 6));
    await t.pump(const Duration(seconds: 31));
    expect(find.textContaining('Tạm dừng · Cập nhật lần cuối 09:00'), findsOneWidget);

    services.realtime.debugEmit('LiveShareEnded', {'id': 's1', 'reason': 1});
    await settle(t);
    expect(find.byKey(const ValueKey('live-room-strip')), findsNothing);
    expect(t.takeException(), isNull);
    await t.pumpWidget(const SizedBox());
  });
}

Future<void> settle(WidgetTester t) async {
  for (var i = 0; i < 10; i++) {
    await t.pump(const Duration(milliseconds: 50));
  }
}
