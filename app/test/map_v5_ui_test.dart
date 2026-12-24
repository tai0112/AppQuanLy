// Map V5 — giao diện: thẻ địa điểm trong phòng chat (bình chọn, trả lời điểm hẹn, thu hồi realtime), loại tin chưa biết,
// màn soạn (vùng riêng tư, gần đúng), bản đồ bạn bè; 320 dp, chữ lớn, nền tối, giảm chuyển động.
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
import 'package:lht_money/data/local_store.dart';
import 'package:lht_money/data/map/favorite_places.dart';
import 'package:lht_money/data/map/map_tiles.dart';
import 'package:lht_money/data/map/shared_places.dart';
import 'package:lht_money/features/chat.dart';
import 'package:lht_money/features/map/social_places_ui.dart';
import 'package:lht_money/providers.dart';

class _Api implements HttpClientAdapter {
  List<Map<String, dynamic>> messages = [];
  final calls = <String>[];
  final bodies = <String, Object?>{};
  final places = <String, Map<String, dynamic>>{};
  List<Map<String, dynamic>> friendMap = [];

  @override
  Future<ResponseBody> fetch(RequestOptions o, Stream<Uint8List>? requestStream, Future<void>? cancelFuture) async {
    final path = o.uri.path.replaceFirst('/api/v1', '');
    calls.add('${o.method} $path');
    bodies['${o.method} $path'] = o.data;
    final seg = path.split('/');
    Object? data;
    if (o.method == 'GET' && path.startsWith('/shared-places/') && seg.length == 3 && seg[2] != 'friends-map') {
      final p = places[seg[2]];
      return ResponseBody.fromString(
        jsonEncode({
          'success': p != null,
          'data': p,
          'error': p != null ? null : {'code': 'NOT_FOUND', 'message': 'Không tìm thấy'},
        }),
        p != null ? 200 : 404,
        headers: {
          Headers.contentTypeHeader: ['application/json'],
        },
      );
    }
    if (path.contains('/messages')) {
      data = {'items': messages, 'nextCursor': null};
    } else if (path == '/shared-places/friends-map') {
      data = friendMap;
    } else if (path.startsWith('/shared-places/conversations/') && o.method == 'POST') {
      final b = (o.data as Map).cast<String, dynamic>();
      final sp = {...b, 'kind': SharedKind.pin, 'ownerId': 'me', 'conversationId': seg[3], 'messageId': 'm-${b['id']}', 'canManage': true};
      data = {
        'id': 'm-${b['id']}',
        'conversationId': seg[3],
        'senderId': 'me',
        'type': 4,
        'content': 'fallback',
        'sharedPlace': sp,
        'serverReceivedAt': DateTime.now().toUtc().toIso8601String(),
      };
    } else if (path.startsWith('/shared-places/') && seg.length == 4 && (seg[3] == 'vote' || seg[3] == 'rsvp')) {
      final p = Map<String, dynamic>.from(places[seg[2]]!);
      final b = (o.data as Map).cast<String, dynamic>();
      p['updatedAt'] = DateTime.now().toUtc().toIso8601String();
      if (seg[3] == 'vote') {
        p['myVoteOptionId'] = b['optionId'];
        p['totalVotes'] = b['optionId'] == null ? 0 : 1;
        p['options'] = [
          for (final x in (p['options'] as List).cast<Map<String, dynamic>>()) {...x, 'votes': x['id'] == b['optionId'] ? 1 : 0},
        ];
      } else {
        p['myRsvp'] = b['status'];
        p['rsvps'] = [
          if (b['status'] != null) {'userId': 'me', 'status': b['status']},
        ];
      }
      places[seg[2]] = p;
      data = p;
    } else {
      data = null;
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

Map<String, dynamic> _conv() => {
  'id': 'c1',
  'type': 2,
  'name': 'Nhóm bạn',
  'myRole': 2,
  'members': [
    {'id': 'me', 'displayName': 'Tôi'},
    {'id': 'u2', 'displayName': 'Bạn A'},
    {'id': 'u3', 'displayName': 'Bạn B'},
  ],
};

Map<String, dynamic> _vote() => {
  'id': 'v1',
  'kind': SharedKind.vote,
  'ownerId': 'u2',
  'conversationId': 'c1',
  'messageId': 'mv',
  'name': 'Tối thứ 7 đi đâu?',
  'precision': 1,
  'canManage': false,
  'totalVotes': 0,
  'options': [
    {'id': 'o1', 'name': 'Phở Thìn', 'latitude': 21.01, 'longitude': 105.85, 'precision': 1, 'votes': 0},
    {'id': 'o2', 'name': 'Bún chả Hương Liên với tên rất dài để thử xuống dòng ở màn hình hẹp', 'precision': 1, 'votes': 0},
  ],
  'updatedAt': '2026-12-24T01:00:00Z',
};

Map<String, dynamic> _meeting() => {
  'id': 'mt1',
  'kind': SharedKind.meeting,
  'ownerId': 'u2',
  'conversationId': 'c1',
  'messageId': 'mm',
  'name': 'Cà phê cuối tuần',
  'address': 'Hồ Gươm',
  'latitude': 21.0288,
  'longitude': 105.8525,
  'precision': 2,
  'meetAt': '2026-12-27T12:00:00Z',
  'canManage': false,
  'rsvps': <Object>[],
  'updatedAt': '2026-12-24T01:00:00Z',
};

Map<String, dynamic> _msg(
  String id,
  int type, {
  Map<String, dynamic>? sp,
  String content = '📍 Đã chia sẻ một địa điểm · cập nhật LinTin để xem',
  String at = '2026-12-24T01:00:00Z',
}) => {'id': id, 'conversationId': 'c1', 'senderId': 'u2', 'type': type, 'content': content, 'sharedPlace': ?sp, 'serverReceivedAt': at};

void main() {
  late _Api api;
  late LocalStore store;

  setUpAll(() => initializeDateFormatting('vi'));

  setUp(() async {
    final dir = await Directory.systemTemp.createTemp('lht_map_v5_ui');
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
    MapTileConfig.setEnabled(store, false); // không tải nền bản đồ trong test
    api = _Api();
    services.api.testAdapter = api;
  });

  /// Bọc ứng dụng: [small] = 320 dp + chữ 2.0 + nền tối + giảm chuyển động.
  Future<void> pump(WidgetTester t, Widget home, {bool small = false}) async {
    if (small) {
      t.view.physicalSize = const Size(320, 720);
      t.view.devicePixelRatio = 1;
      addTearDown(t.view.reset);
    }
    await t.pumpWidget(
      ProviderScope(
        child: MaterialApp(
          theme: buildTheme(Brightness.light, AppColors.seeds.first),
          darkTheme: buildTheme(Brightness.dark, AppColors.seeds.first),
          themeMode: small ? ThemeMode.dark : ThemeMode.light,
          builder: (c, child) => small
              ? MediaQuery(
                  data: MediaQuery.of(c).copyWith(textScaler: const TextScaler.linear(2), disableAnimations: true),
                  child: child!,
                )
              : child!,
          home: home,
        ),
      ),
    );
    for (var i = 0; i < 10; i++) {
      await t.pump(const Duration(milliseconds: 50));
    }
  }

  testWidgets('U01 bình chọn trong chat: chọn → đổi → bỏ phiếu; thu hồi realtime → thẻ báo "không còn được chia sẻ"', (t) async {
    api.places['v1'] = _vote();
    api.messages = [_msg('mv', 4, sp: _vote())];
    await pump(t, ChatRoomPage(conversation: _conv()));
    expect(find.text('Tối thứ 7 đi đâu?'), findsOneWidget);
    expect(find.text('fallback'), findsNothing);

    await t.tap(find.byKey(const ValueKey('vote-opt:v1:o1')));
    await t.pump(const Duration(milliseconds: 100));
    expect(api.bodies['PUT /shared-places/v1/vote'], {'optionId': 'o1'});
    expect(find.textContaining('1 phiếu'), findsOneWidget);

    await t.tap(find.byKey(const ValueKey('vote-opt:v1:o2')));
    await t.pump(const Duration(milliseconds: 100));
    expect(api.bodies['PUT /shared-places/v1/vote'], {'optionId': 'o2'}, reason: 'đổi phiếu: vẫn một phiếu');
    await t.tap(find.byKey(const ValueKey('vote-opt:v1:o2')));
    await t.pump(const Duration(milliseconds: 100));
    expect(api.bodies['PUT /shared-places/v1/vote'], {'optionId': null}, reason: 'chạm lại lựa chọn của mình → bỏ phiếu');

    services.realtime.debugEmit('SharedPlaceRemoved', {'id': 'v1', 'kind': 3, 'conversationId': 'c1', 'messageId': 'mv'});
    await t.pump(const Duration(milliseconds: 50));
    expect(find.text('Địa điểm không còn được chia sẻ'), findsOneWidget);
    expect(find.text('Tối thứ 7 đi đâu?'), findsNothing);
    await t.pumpWidget(const SizedBox());
  });

  testWidgets('U02 app gặp loại tin chưa biết (99) hoặc tin địa điểm thiếu dữ liệu → hiện câu dự phòng, không lỗi', (t) async {
    api.messages = [
      _msg('x1', 99, content: 'Tin loại mới · cập nhật LinTin để xem', at: '2026-12-24T01:00:01Z'),
      _msg('x2', 4, content: '📍 Đã chia sẻ một địa điểm · cập nhật LinTin để xem'),
    ];
    await pump(t, ChatRoomPage(conversation: _conv()));
    expect(find.text('Tin loại mới · cập nhật LinTin để xem'), findsOneWidget);
    expect(find.text('📍 Đã chia sẻ một địa điểm · cập nhật LinTin để xem'), findsOneWidget);
    expect(t.takeException(), isNull);
    await t.pumpWidget(const SizedBox());
  });

  testWidgets('U03 điểm hẹn: trả lời "Đi" gửi đúng trạng thái; vị trí gần đúng được ghi rõ; 320 dp chữ lớn nền tối', (t) async {
    api.places['mt1'] = _meeting();
    api.messages = [_msg('mm', 4, sp: _meeting())];
    await pump(t, ChatRoomPage(conversation: _conv()), small: true);
    expect(find.text('Cà phê cuối tuần'), findsOneWidget);
    expect(find.text('Vị trí gần đúng (~1 km)'), findsOneWidget);
    await t.ensureVisible(find.byKey(const ValueKey('rsvp:mt1:1')));
    await t.tap(find.byKey(const ValueKey('rsvp:mt1:1')));
    await t.pump(const Duration(milliseconds: 100));
    expect(api.bodies['PUT /shared-places/mt1/rsvp'], {'status': Rsvp.going});
    expect(find.text('Đi 1'), findsOneWidget);
    await t.pumpWidget(const SizedBox());
  });

  testWidgets('U04 soạn ghim: điểm trong vùng riêng tư bị chặn (không gửi); điểm khác gửi gần đúng 2 chữ số', (t) async {
    FavoritePlacesRepo(store, 'me').create(name: 'Nhà riêng', lat: 21.0285, lng: 105.8542, sensitive: true);
    Map<String, dynamic>? result;
    Future<void> open(PlaceDraft initial) async {
      // Đóng màn soạn trước (không tháo ProviderScope: provider sẽ huỷ kho dùng chung)
      if (find.byTooltip('Huỷ').evaluate().isNotEmpty) {
        await t.tap(find.byTooltip('Huỷ'));
        await t.pumpAndSettle();
      }
      await pump(
        t,
        Builder(
          builder: (c) => Scaffold(
            body: Center(
              child: TextButton(
                onPressed: () async => result = await Navigator.of(c).push<Map<String, dynamic>>(
                  MaterialPageRoute(
                    builder: (_) => SharePlaceComposePage(kind: SharedKind.pin, conversation: _conv(), initial: initial),
                  ),
                ),
                child: const Text('mở'),
              ),
            ),
          ),
        ),
      );
      await t.tap(find.text('mở'));
      await t.pumpAndSettle();
    }

    await open(const PlaceDraft(name: 'Gần nhà', lat: 21.02852, lng: 105.85423));
    expect(find.textContaining('Nhóm bạn · 3 thành viên'), findsOneWidget, reason: 'xem trước người nhận');
    await t.tap(find.byKey(const ValueKey('share-submit')));
    await t.pump(const Duration(milliseconds: 100));
    expect(find.byKey(const ValueKey('share-error')), findsOneWidget);
    expect(api.calls.where((c) => c.startsWith('POST /shared-places')), isEmpty);

    await open(const PlaceDraft(name: 'Phở Thìn', lat: 21.0187654, lng: 105.8551234));
    await t.tap(find.text('Gần đúng ~1 km'));
    await t.pump();
    await t.tap(find.byKey(const ValueKey('share-submit')));
    await t.pumpAndSettle();
    final body = (api.bodies['POST /shared-places/conversations/c1/pin'] as Map).cast<String, dynamic>();
    expect([body['name'], body['latitude'], body['longitude'], body['precision']], ['Phở Thìn', 21.02, 105.86, 2]);
    expect(result?['type'], 4);
    expect(find.byType(SharePlaceComposePage), findsNothing);
  });

  testWidgets('U05 bản đồ bạn bè: chỉ mục máy chủ trả, ghi chú phạm vi; 320 dp, chữ 2.0, nền tối, giảm chuyển động', (t) async {
    api.friendMap = [
      {
        'id': 'f1',
        'kind': SharedKind.checkIn,
        'owner': {'id': 'u2', 'displayName': 'Bạn A'},
        'name': 'Cà phê sáng',
        'latitude': 21.03,
        'longitude': 105.85,
        'precision': 2,
        'createdAt': '2026-12-24T01:00:00Z',
      },
      {
        'id': 'f2',
        'kind': SharedKind.meeting,
        'owner': {'id': 'u3', 'displayName': 'Bạn B'},
        'name': 'Sinh nhật',
        'latitude': 21.0,
        'longitude': 105.8,
        'precision': 1,
        'meetAt': '2026-12-27T12:00:00Z',
        'createdAt': '2026-12-24T01:00:00Z',
      },
    ];
    await pump(t, const FriendMapPage(), small: true);
    expect(find.byKey(const ValueKey('fm-note')), findsOneWidget);
    expect(find.byKey(const ValueKey('fm-item:f1')), findsOneWidget);
    final list = find.descendant(of: find.byKey(const ValueKey('fm-list')), matching: find.byType(Scrollable)).first;
    await t.scrollUntilVisible(find.byKey(const ValueKey('fm-item:f2')), 80, scrollable: list);
    expect(find.byKey(const ValueKey('fm-item:f2')), findsOneWidget);
    expect(api.calls, ['GET /shared-places/friends-map']);

    await t.ensureVisible(find.byKey(const ValueKey('fm-filter:${SharedKind.checkIn}')));
    await t.pump();
    await t.tap(find.byKey(const ValueKey('fm-filter:${SharedKind.checkIn}')));
    await t.pump();
    expect(find.byKey(const ValueKey('fm-item:f2')), findsNothing);

    // Chặn / huỷ kết bạn → tải lại (máy chủ không còn trả mục của người đó)
    api.friendMap = [api.friendMap.first];
    services.realtime.debugEmit('RelationshipChanged', {'userId': 'u3', 'relation': 'blocked'});
    for (var i = 0; i < 5; i++) {
      await t.pump(const Duration(milliseconds: 50));
    }
    expect(api.calls.where((c) => c == 'GET /shared-places/friends-map').length, 2);
    services.realtime.debugReconnected();
    for (var i = 0; i < 5; i++) {
      await t.pump(const Duration(milliseconds: 50));
    }
    expect(api.calls.where((c) => c == 'GET /shared-places/friends-map').length, 3, reason: 'kết nối lại → tải lại có kiểm quyền');
    await t.ensureVisible(find.byKey(const ValueKey('fm-filter:0')));
    await t.pump();
    await t.tap(find.byKey(const ValueKey('fm-filter:0')));
    await t.pump();
    expect(find.byKey(const ValueKey('fm-item:f2')), findsNothing);
    expect(t.takeException(), isNull);
  });

  testWidgets('U07 kết nối lại: thẻ không dùng ảnh chụp cũ mà hỏi lại máy chủ; đã mất quyền / thu hồi → báo không còn', (t) async {
    api.places['v1'] = _vote();
    api.messages = [_msg('mv', 4, sp: _vote())];
    await pump(t, ChatRoomPage(conversation: _conv()));
    expect(find.text('Tối thứ 7 đi đâu?'), findsOneWidget);
    api.places.remove('v1'); // trong lúc rớt mạng: bị xoá khỏi nhóm / người gửi thu hồi
    services.realtime.debugReconnected();
    for (var i = 0; i < 5; i++) {
      await t.pump(const Duration(milliseconds: 50));
    }
    expect(api.calls, contains('GET /shared-places/v1'));
    expect(find.text('Tối thứ 7 đi đâu?'), findsNothing);
    expect(find.text('Địa điểm không còn được chia sẻ'), findsOneWidget);
    await t.pumpWidget(const SizedBox());
  });

  testWidgets('U06 nút chia sẻ địa điểm trong ô soạn mở bảng lựa chọn (V6 thêm vị trí trực tiếp), ghi rõ địa điểm tĩnh / trực tiếp', (t) async {
    await pump(t, ChatRoomPage(conversation: _conv()), small: true);
    await t.tap(find.byKey(const ValueKey('chat-share-place')));
    await t.pumpAndSettle();
    final sheet = find.descendant(of: find.byType(BottomSheet), matching: find.byType(Scrollable)).first;
    for (final k in ['pin', 'live', 'meeting', 'vote', 'places', 'friends']) {
      await t.scrollUntilVisible(find.byKey(ValueKey('share-menu:$k')), 60, scrollable: sheet);
      expect(find.byKey(ValueKey('share-menu:$k')), findsOneWidget);
    }
    await t.scrollUntilVisible(find.textContaining('Vị trí trực tiếp chỉ chạy khi'), 60, scrollable: sheet);
    expect(find.textContaining('Vị trí trực tiếp chỉ chạy khi'), findsOneWidget);
    expect(t.takeException(), isNull);
    await t.pumpWidget(const SizedBox());
  });
}
