// Map V5 — hồi quy đồng bộ (M5-01…M5-05): mất phản hồi rồi gửi lại, phản hồi về sai thứ tự, bản đồ bạn bè / địa điểm chung đang mở
// tự cập nhật theo sự kiện, trần 500 điểm. Máy chủ giả giữ dữ liệu + chống trùng theo Id như SharedPlaceService; không mạng thật.
import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hive_ce/hive.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'package:latlong2/latlong.dart';
import 'package:lht_money/core/theme.dart';
import 'package:lht_money/data/local_store.dart';
import 'package:lht_money/data/map/map_tiles.dart';
import 'package:lht_money/data/map/shared_places.dart';
import 'package:lht_money/features/chat.dart';
import 'package:lht_money/features/map/social_places_ui.dart';
import 'package:lht_money/providers.dart';

const _friends = '/shared-places/friends-map';
String _roomPath(String c) => '/shared-places/conversations/$c';

/// Máy chủ giả: phản hồi được chụp LÚC NHẬN yêu cầu rồi mới chờ cổng → trả sai thứ tự được đúng như mạng thật.
class _Server implements HttpClientAdapter {
  final places = <String, Map<String, dynamic>>{};
  final revoked = <String>{};
  List<Map<String, dynamic>> friendMap = [];
  List<Map<String, dynamic>> messages = [];
  final calls = <String>[];
  final sentIds = <String>[]; // Id trong từng yêu cầu tạo (kể cả gửi lại)
  int created = 0, pushes = 0; // bản ghi / thông báo đẩy thật sự sinh ra

  /// Lưu xong rồi mất phản hồi cho n yêu cầu tạo kế tiếp.
  int loseReplies = 0;
  final status = <String, int>{};
  final messageOf = <int, String>{409: 'Mã địa điểm đã được dùng'};
  final gates = <String, List<Completer<void>>>{};

  Completer<void> hold(String path) {
    final c = Completer<void>();
    (gates[path] ??= []).add(c);
    return c;
  }

  int count(String call) => calls.where((c) => c == call).length;

  @override
  Future<ResponseBody> fetch(RequestOptions o, Stream<Uint8List>? requestStream, Future<void>? cancelFuture) async {
    final path = o.uri.path.replaceFirst('/api/v1', '');
    calls.add('${o.method} $path');
    var code = status[path] ?? 200;
    Object? data;
    final seg = path.split('/');
    final create = o.method == 'POST' && path.startsWith('/shared-places/conversations/') && seg.length == 5;
    if (code == 200) {
      if (path == _friends) {
        data = [...friendMap];
      } else if (path.contains('/messages')) {
        data = {'items': messages, 'nextCursor': null};
      } else if (create) {
        final b = (o.data as Map).cast<String, dynamic>();
        final id = b['id'] as String;
        sentIds.add(id);
        final kind = switch (seg[4]) {
          'meeting' => SharedKind.meeting,
          'vote' => SharedKind.vote,
          'places' => SharedKind.groupPlace,
          _ => SharedKind.pin,
        };
        if (revoked.contains(id)) {
          code = 409;
        } else {
          if (!places.containsKey(id)) {
            created++;
            if (kind != SharedKind.groupPlace) pushes++;
            places[id] = _sp(id, conv: seg[3], owner: 'me', kind: kind)..addAll({...b, 'kind': kind, 'canManage': true});
          }
          final sp = places[id]!;
          data = kind == SharedKind.groupPlace
              ? sp
              : {
                  'id': 'm-$id',
                  'conversationId': seg[3],
                  'senderId': 'me',
                  'type': 4,
                  'content': 'x',
                  'sharedPlace': sp,
                  'serverReceivedAt': '2026-12-24T01:00:00Z',
                };
        }
      } else if (o.method == 'PUT' && path.endsWith('/checkin')) {
        final b = (o.data as Map).cast<String, dynamic>();
        sentIds.add(b['id'] as String);
        final cur = places.values.where((p) => p['postId'] == seg[3]).firstOrNull;
        if (cur == null) created++;
        final id = cur?['id'] as String? ?? b['id'] as String;
        data = places[id] = {..._sp(id, conv: '', kind: SharedKind.checkIn, owner: 'me'), ...b, 'id': id, 'postId': seg[3], 'conversationId': null};
      } else if (o.method == 'GET' && path.startsWith('/shared-places/conversations/')) {
        data = [
          for (final p in places.values)
            if (p['conversationId'] == seg[3] && (o.queryParameters['kind'] == null || p['kind'] == o.queryParameters['kind'])) p,
        ];
      } else if (o.method == 'GET' && seg.length == 3 && seg[1] == 'shared-places') {
        data = places[seg[2]];
        if (data == null) code = 404;
      }
    }
    final body = jsonEncode({
      'success': code == 200,
      'data': data,
      'error': code == 200 ? null : {'code': 'E$code', 'message': messageOf[code] ?? 'Không có quyền'},
    });
    final q = gates[path];
    if (q != null && q.isNotEmpty) await q.removeAt(0).future;
    if (create || (o.method == 'PUT' && path.endsWith('/checkin'))) {
      if (loseReplies > 0) {
        loseReplies--;
        throw DioException.receiveTimeout(timeout: const Duration(seconds: 20), requestOptions: o);
      }
    }
    return ResponseBody.fromString(
      body,
      code,
      headers: {
        Headers.contentTypeHeader: ['application/json'],
      },
    );
  }

  @override
  void close({bool force = false}) {}
}

Map<String, dynamic> _sp(
  String id, {
  int kind = SharedKind.groupPlace,
  String conv = 'g',
  String owner = 'u2',
  String? name,
  String at = '2026-12-24T01:00:00Z',
  String? updated,
}) => {
  'id': id,
  'kind': kind,
  'ownerId': owner,
  'conversationId': conv,
  'messageId': kind == SharedKind.groupPlace || kind == SharedKind.checkIn ? null : 'm-$id',
  'name': name ?? 'Nơi $id',
  'latitude': 21.02851,
  'longitude': 105.85421,
  'precision': 1,
  'createdAt': at,
  'updatedAt': updated ?? at,
};

Map<String, dynamic> _fm(String id, {int kind = SharedKind.pin, String owner = 'u2', String? name, String at = '2026-12-24T01:00:00Z', String? meetAt}) => {
  'id': id,
  'kind': kind,
  'owner': {'id': owner, 'displayName': 'Bạn $owner'},
  'name': name ?? 'Nơi $id',
  'latitude': 21.02851,
  'longitude': 105.85421,
  'precision': 1,
  'createdAt': at,
  'meetAt': meetAt,
  'conversationId': kind == SharedKind.checkIn ? null : 'g',
  'postId': kind == SharedKind.checkIn ? 'p-$id' : null,
};

Map<String, dynamic> _conv([String id = 'g']) => {
  'id': id,
  'type': 2,
  'name': 'Nhóm $id',
  'members': [
    {'id': 'me', 'displayName': 'Tôi'},
    {'id': 'u2', 'displayName': 'B'},
    {'id': 'u3', 'displayName': 'C'},
  ],
};

void main() {
  late _Server api;
  late LocalStore store;

  setUpAll(() => initializeDateFormatting('vi'));

  setUp(() async {
    final dir = await Directory.systemTemp.createTemp('lht_map_v5_sync');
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
    api = _Server();
    services.api.testAdapter = api;
  });

  void emit(String method, Map<String, dynamic> data) => services.realtime.debugEmit(method, data);

  Future<void> settle(WidgetTester t, [int ms = 600]) async {
    for (var i = 0; i < ms ~/ 50; i++) {
      await t.pump(const Duration(milliseconds: 50));
    }
  }

  Future<void> pump(WidgetTester t, Widget home) async {
    await t.pumpWidget(
      ProviderScope(
        child: MaterialApp(theme: buildTheme(Brightness.light, AppColors.seeds.first), home: home),
      ),
    );
    await settle(t, 300);
  }

  // ───────────────────────────── M5-01

  group('M5-01 gửi lại', () {
    Object? popped;

    Future<void> openCompose(WidgetTester t, int kind) async {
      popped = null;
      await pump(
        t,
        Builder(
          builder: (c) => Scaffold(
            body: TextButton(
              onPressed: () async => popped = await Navigator.of(c).push<Map<String, dynamic>>(
                MaterialPageRoute(
                  builder: (_) => SharePlaceComposePage(
                    kind: kind,
                    conversation: kind == SharedKind.checkIn ? null : _conv(),
                    postId: kind == SharedKind.checkIn ? 'p1' : null,
                    initial: const PlaceDraft(name: 'Phở Thìn', lat: 21.0187654, lng: 105.8551234),
                  ),
                ),
              ),
              child: const Text('mở'),
            ),
          ),
        ),
      );
      await t.tap(find.text('mở'));
      await t.pumpAndSettle();
      if (kind == SharedKind.meeting || kind == SharedKind.vote) await t.enterText(find.byKey(const ValueKey('share-title')), 'Cuối tuần');
      if (kind == SharedKind.vote) {
        // Bỏ qua bộ chọn bản đồ: thêm thẳng hai lựa chọn vào danh sách của màn soạn
        final s = t.state(find.byType(SharePlaceComposePage)) as dynamic;
        (s.options as List<PlaceDraft>).addAll(const [PlaceDraft(name: 'A'), PlaceDraft(name: 'B')]);
      }
      FocusManager.instance.primaryFocus?.unfocus();
      await settle(t, 300);
    }

    Future<void> submit(WidgetTester t) async {
      await t.tap(find.byKey(const ValueKey('share-submit')));
      await settle(t);
    }

    for (final kind in [SharedKind.pin, SharedKind.meeting, SharedKind.vote, SharedKind.groupPlace]) {
      testWidgets('${SharedKind.label(kind)}: máy chủ đã lưu nhưng mất phản hồi, bấm lại → cùng Id, một bản ghi', (t) async {
        api.loseReplies = 1;
        await openCompose(t, kind);
        await submit(t);
        expect(find.byType(SharePlaceComposePage), findsOneWidget, reason: 'lần đầu lỗi: vẫn ở màn soạn');
        final shown = find.byKey(const ValueKey('share-error')).evaluate().length;
        await submit(t);
        expect(api.sentIds, hasLength(2));
        expect(api.sentIds.toSet(), hasLength(1));
        expect(shown, 1, reason: 'lỗi phải thấy được mà không cần cuộn');
        expect((api.created, api.pushes), (1, kind == SharedKind.groupPlace ? 0 : 1));
        expect(popped, isNotNull);
      });
    }

    testWidgets('chạm đúp trong cùng một khung hình → một yêu cầu', (t) async {
      await openCompose(t, SharedKind.pin);
      final b = find.byKey(const ValueKey('share-submit'));
      await t.tap(b);
      await t.tap(b, warnIfMissed: false);
      await settle(t);
      expect(api.sentIds, hasLength(1));
    });

    testWidgets('hai lần gửi chủ ý cùng nội dung → hai bản ghi', (t) async {
      await openCompose(t, SharedKind.pin);
      await submit(t);
      await t.tap(find.text('mở'));
      await t.pumpAndSettle();
      await submit(t);
      expect((api.created, api.sentIds.toSet().length), (2, 2));
    });

    testWidgets('sửa nội dung sau khi mất phản hồi: báo bản cũ đã gửi, không nhận vơ nội dung mới', (t) async {
      api.loseReplies = 1;
      await openCompose(t, SharedKind.meeting);
      await submit(t);
      await t.enterText(find.byKey(const ValueKey('share-title')), 'Tên đã sửa');
      FocusManager.instance.primaryFocus?.unfocus();
      await settle(t, 300);
      await submit(t);
      expect(api.created, 1, reason: 'chưa hỏi người dùng thì chưa được tạo bản thứ hai');
      expect(api.places.values.single['name'], 'Cuối tuần');
      expect(popped, isNull);
      expect(find.byKey(const ValueKey('share-old-delivered')), findsOneWidget);
      await t.tap(find.text('Gửi thêm bản mới'));
      await settle(t);
      expect(api.places.values.map((p) => p['name']), ['Cuối tuần', 'Tên đã sửa']);
      expect((popped as Map)['sharedPlace']['name'], 'Tên đã sửa');
    });

    testWidgets('lần đầu đã tới nơi rồi bị thu hồi: gửi lại được báo rõ, chỉ tạo bản mới khi bấm tiếp', (t) async {
      api.loseReplies = 1;
      await openCompose(t, SharedKind.pin);
      await submit(t);
      api.revoked.add(api.sentIds.single);
      api.places.clear();
      await submit(t);
      expect(find.textContaining('đã bị thu hồi'), findsOneWidget);
      expect((api.created, popped), (1, null));
      await submit(t);
      expect(api.created, 2);
      expect(popped, isNotNull);
    });

    testWidgets('nút Giữ bản đã gửi trả về đúng bản cũ; 320 dp, chữ 200%, nền tối không tràn', (t) async {
      t.view.physicalSize = const Size(320, 700);
      t.view.devicePixelRatio = 1;
      t.platformDispatcher.textScaleFactorTestValue = 2;
      t.platformDispatcher.platformBrightnessTestValue = Brightness.dark;
      addTearDown(t.view.reset);
      addTearDown(t.platformDispatcher.clearAllTestValues);
      api.loseReplies = 1;
      await openCompose(t, SharedKind.meeting);
      await submit(t);
      await t.enterText(find.byKey(const ValueKey('share-title')), 'Tên đã sửa');
      FocusManager.instance.primaryFocus?.unfocus();
      await settle(t, 300);
      await submit(t);
      await t.tap(find.text('Giữ bản đã gửi'));
      await settle(t);
      expect((api.created, (popped as Map)['sharedPlace']['name']), (1, 'Cuối tuần'));
      expect(t.takeException(), isNull);
    });

    testWidgets('check-in (PUT theo bài): gửi lại cập nhật bản hiện có, không thêm bản ghi', (t) async {
      api.loseReplies = 1;
      await openCompose(t, SharedKind.checkIn);
      await submit(t);
      await submit(t);
      expect((api.created, api.places.length), (1, 1));
      expect(popped, isNotNull);
    });
  });

  // ───────────────────────────── M5-02

  group('M5-02 thứ tự phản hồi (kho)', () {
    late SharedPlacesStore sp;
    setUp(() => sp = SharedPlacesStore(services.api, services.session, services.realtime));
    tearDown(() => sp.dispose());
    Future<void> tick() => Future<void>.delayed(const Duration(milliseconds: 5));

    test('hai lượt danh sách: lượt mới về trước, lượt cũ về sau không đưa lại mục đã mất', () async {
      api.places['x'] = _sp('x');
      final g1 = api.hold(_roomPath('g'));
      final a1 = sp.listRoom('g', kind: SharedKind.groupPlace);
      await tick();
      api.places
        ..remove('x')
        ..['y'] = _sp('y');
      await sp.listRoom('g', kind: SharedKind.groupPlace);
      g1.complete();
      await a1;
      expect(sp.all.map((p) => p.id), ['y']);
    });

    test('danh sách cũ không ghi đè bản realtime mới hơn (kể cả phiếu bầu không đổi updatedAt)', () async {
      api.places['v'] = {..._sp('v', kind: SharedKind.vote), 'totalVotes': 0};
      final g = api.hold(_roomPath('g'));
      final a = sp.listRoom('g');
      await tick();
      emit('SharedPlaceUpdated', {..._sp('v', kind: SharedKind.vote), 'totalVotes': 2});
      await tick();
      g.complete();
      await a;
      expect(sp.get('v')!.totalVotes, 2);
    });

    test('thu hồi trong lúc tải → phản hồi cũ và sự kiện cập nhật đến muộn không xoá dấu thu hồi', () async {
      api.places['x'] = _sp('x');
      final g = api.hold(_roomPath('g')), f = api.hold('/shared-places/x');
      final a = sp.listRoom('g'), b = sp.fetch('x');
      await tick();
      emit('SharedPlaceRemoved', {'id': 'x', 'conversationId': 'g'});
      await tick();
      g.complete();
      f.complete();
      await Future.wait([a, b]);
      emit('SharedPlaceUpdated', _sp('x', updated: '2026-12-24T09:00:00Z'));
      await tick();
      expect((sp.get('x'), sp.isGone('x')), (null, true));
    });

    test('kết nối lại / đổi tài khoản khi đang tải: danh sách, 404 cũ không ghi vào phiên mới', () async {
      for (final change in <void Function()>[
        services.realtime.debugReconnected,
        () => services.session.updateUser({'id': 'other', 'displayName': 'Khác'}),
      ]) {
        api.places['x'] = _sp('x');
        final g = api.hold(_roomPath('g')), n = api.hold('/shared-places/none');
        final a = sp.listRoom('g'), b = sp.fetch('none');
        await tick();
        change();
        g.complete();
        n.complete();
        await Future.wait([a, b]);
        expect(sp.all, isEmpty);
        expect(sp.isGone('none'), isFalse, reason: 'lỗi của phiên trước');
      }
    });

    test('404 cũ về sau bản realtime mới → không đánh dấu mất', () async {
      final g = api.hold('/shared-places/x');
      final a = sp.fetch('x');
      await tick();
      emit('SharedPlaceUpdated', _sp('x'));
      await tick();
      g.complete();
      await a;
      expect((sp.get('x')?.id, sp.isGone('x')), ('x', false));
    });

    test('_inFlight: tác vụ cũ kết thúc không dọn tác vụ mới', () async {
      api.places['x'] = _sp('x');
      const path = '/shared-places/x';
      final g1 = api.hold(path), g2 = api.hold(path);
      final a = sp.fetch('x');
      await tick();
      services.realtime.debugReconnected();
      final b = sp.fetch('x');
      await tick();
      g1.complete();
      await a;
      await tick();
      final c = sp.fetch('x');
      await tick();
      expect(api.count('GET $path'), 2, reason: 'lượt 3 phải gộp vào lượt 2 đang chạy');
      g2.complete();
      await Future.wait([b, c]);
      expect(sp.get('x'), isNotNull);
    });

    test('rời phòng khi đang tải một địa điểm → không đưa lại', () async {
      api.places['x'] = _sp('x');
      final g = api.hold(_roomPath('g'));
      final a = sp.listRoom('g');
      await tick();
      emit('ConversationRemoved', {'conversationId': 'g'});
      await tick();
      g.complete();
      await a;
      expect(sp.all, isEmpty);
    });
  });

  group('M5-02 thứ tự phản hồi (màn hình)', () {
    testWidgets('bản đồ bạn bè: lượt mới về trước, lượt cũ (thành công / lỗi) về sau bị bỏ', (t) async {
      for (final oldFails in [false, true]) {
        api.friendMap = [_fm('cũ')];
        await pump(t, FriendMapPage(key: ValueKey(oldFails)));
        if (oldFails) api.status[_friends] = 403;
        final g = api.hold(_friends);
        await t.tap(find.byTooltip('Tải lại'));
        await settle(t, 100);
        api.status.clear();
        api.friendMap = [_fm('mới')];
        await t.tap(find.byTooltip('Tải lại'));
        await settle(t);
        expect(find.byKey(const ValueKey('fm-item:mới')), findsOneWidget);
        g.complete();
        await settle(t);
        expect(find.byKey(const ValueKey('fm-item:mới')), findsOneWidget, reason: 'oldFails=$oldFails');
        expect(find.byKey(const ValueKey('fm-item:cũ')), findsNothing);
      }
    });

    testWidgets('bản đồ bạn bè: đã thu hồi rồi kết nối lại → không hiện lại trong lúc chờ tải', (t) async {
      api.friendMap = [_fm('a'), _fm('b')];
      await pump(t, const FriendMapPage());
      emit('SharedPlaceRemoved', {'id': 'a'});
      await settle(t, 100);
      expect(find.byKey(const ValueKey('fm-item:a')), findsNothing);
      final g = api.hold(_friends);
      services.realtime.debugReconnected();
      await settle(t, 200);
      expect(find.byKey(const ValueKey('fm-item:a')), findsNothing);
      api.friendMap = [_fm('b')];
      g.complete();
      await settle(t);
    });

    testWidgets('bản đồ bạn bè: đổi tài khoản khi lượt đầu còn chạy → chỉ hiện dữ liệu tài khoản mới', (t) async {
      final g = api.hold(_friends);
      api.friendMap = [_fm('của-A')];
      await pump(t, const FriendMapPage());
      api.friendMap = [_fm('của-B')];
      services.session.updateUser({'id': 'other', 'displayName': 'Khác'});
      await settle(t);
      g.complete();
      await t.pump();
      await t.pump(const Duration(milliseconds: 1));
      expect(find.byKey(const ValueKey('fm-item:của-A')), findsNothing);
      await settle(t);
      expect(find.byKey(const ValueKey('fm-item:của-A')), findsNothing);
      expect(find.byKey(const ValueKey('fm-item:của-B')), findsOneWidget);
    });

    testWidgets('bản đồ bạn bè: đổi tài khoản → bỏ ngay dữ liệu cũ', (t) async {
      api.friendMap = [_fm('của-A')];
      await pump(t, const FriendMapPage());
      final g = api.hold(_friends);
      services.session.updateUser({'id': 'other', 'displayName': 'Khác'});
      await settle(t, 100);
      expect(find.byKey(const ValueKey('fm-item:của-A')), findsNothing);
      g.complete();
      await settle(t);
    });

    testWidgets('lượt đầu lỗi mạng, kết nối lại → tự tải, không kẹt ở màn lỗi', (t) async {
      api.status[_friends] = 503;
      await pump(t, const FriendMapPage());
      expect(find.text('Không tải được bản đồ bạn bè'), findsOneWidget);
      api.status.clear();
      api.friendMap = [_fm('a')];
      services.realtime.debugReconnected();
      await settle(t);
      expect(find.byKey(const ValueKey('fm-item:a')), findsOneWidget);
    });

    testWidgets('thẻ trong chat: hỏi lại máy chủ lỗi mạng → có nút thử lại, không quay mãi', (t) async {
      final v = _sp('v', kind: SharedKind.pin, name: 'Hồ Gươm');
      api.places['v'] = v;
      api.messages = [
        {'id': 'm-v', 'conversationId': 'g', 'senderId': 'u2', 'type': 4, 'content': 'x', 'sharedPlace': v, 'serverReceivedAt': '2026-12-24T01:00:00Z'},
      ];
      await pump(t, ChatRoomPage(conversation: _conv()));
      api.status['/shared-places/v'] = 503;
      services.realtime.debugReconnected();
      await settle(t);
      expect(find.byKey(const ValueKey('place-loading')), findsNothing);
      api.status.clear();
      await t.tap(find.byKey(const ValueKey('place-retry')));
      await settle(t);
      expect(find.text('Hồ Gươm'), findsOneWidget);
      await t.pumpWidget(const SizedBox());
    });

    testWidgets('chat: thẻ ngoài màn hình cuộn tới sau khi kết nối lại không dùng ảnh chụp cũ', (t) async {
      final v = _sp('v', kind: SharedKind.pin, name: 'Đã thu hồi lúc rớt mạng');
      api.places['v'] = v;
      api.messages = [
        for (var i = 0; i < 28; i++)
          {'id': 't$i', 'conversationId': 'g', 'senderId': 'u2', 'type': 1, 'content': 'Tin $i\nhai\nba', 'serverReceivedAt': '2026-12-24T01:30:00Z'},
        {'id': 'm-v', 'conversationId': 'g', 'senderId': 'u2', 'type': 4, 'content': 'x', 'sharedPlace': v, 'serverReceivedAt': '2026-12-24T01:00:00Z'},
      ];
      await pump(t, ChatRoomPage(conversation: _conv()));
      expect(find.text('Đã thu hồi lúc rớt mạng'), findsNothing, reason: 'thẻ phải đang nằm ngoài màn hình');
      api.places.remove('v');
      services.realtime.debugReconnected();
      await settle(t, 200);
      for (var i = 0; i < 12; i++) {
        await t.drag(find.byType(CustomScrollView).first, const Offset(0, 400));
        await settle(t, 100);
        expect(find.text('Đã thu hồi lúc rớt mạng'), findsNothing);
      }
      expect(find.text('Địa điểm không còn được chia sẻ'), findsOneWidget);
      await t.pumpWidget(const SizedBox());
    });
  });

  // ───────────────────────────── M5-03

  group('M5-03 bản đồ bạn bè đang mở', () {
    testWidgets('ghim mới, đổi hẹn, check-in → tự cập nhật; gom sự kiện; giữ bộ lọc + zoom', (t) async {
      api.friendMap = [_fm('a'), _fm('h', kind: SharedKind.meeting, meetAt: '2026-12-27T12:00:00Z')];
      await pump(t, const FriendMapPage());
      final cam = t.widget<FlutterMap>(find.byType(FlutterMap)).mapController!;
      cam.move(const LatLng(21.1, 105.9), 9);
      await t.pump();
      final base = api.count('GET $_friends');

      api.friendMap = [_fm('b'), ...api.friendMap];
      emit('MessageReceived', {'id': 'm-b', 'conversationId': 'g', 'type': 4, 'sharedPlace': _sp('b', kind: SharedKind.pin)});
      await settle(t);
      expect(find.byKey(const ValueKey('fm-item:b')), findsOneWidget);

      api.friendMap = [
        _fm('ci', kind: SharedKind.checkIn),
        _fm('b'),
        _fm('a'),
        _fm('h', kind: SharedKind.meeting, name: 'Hẹn đã đổi', meetAt: '2026-12-28T12:00:00Z'),
      ];
      emit('SharedPlaceUpdated', {
        ..._sp('h', kind: SharedKind.meeting, name: 'Hẹn đã đổi', updated: '2026-12-24T03:00:00Z'),
        'meetAt': '2026-12-28T12:00:00Z',
      });
      emit('SharedPlaceUpdated', {..._sp('ci', kind: SharedKind.checkIn), 'conversationId': null, 'postId': 'p-ci'});
      await settle(t);
      expect(find.byKey(const ValueKey('fm-item:ci')), findsOneWidget);
      expect(find.text('Hẹn đã đổi'), findsOneWidget);
      expect(api.count('GET $_friends') - base, 2, reason: 'hai sự kiện sát nhau gom một lượt; không tự lặp');
      await settle(t, 2000);
      expect(api.count('GET $_friends') - base, 2);
      expect(cam.camera.zoom, 9);
      expect(cam.camera.center.latitude, closeTo(21.1, 1e-6));

      await t.tap(find.byKey(const ValueKey('fm-filter:${SharedKind.pin}')));
      await t.pump();
      api.friendMap = [_fm('c'), ...api.friendMap];
      emit('MessageReceived', {'id': 'm-c', 'conversationId': 'g', 'type': 4, 'sharedPlace': _sp('c', kind: SharedKind.pin)});
      await settle(t);
      expect(find.byKey(const ValueKey('fm-item:c')), findsOneWidget);
      expect(find.byKey(const ValueKey('fm-item:h')), findsNothing, reason: 'bộ lọc Ghim còn giữ');
      expect(cam.camera.zoom, 9);
    });

    testWidgets('bỏ phiếu / trả lời điểm hẹn phát lại bản không đổi → không tải lại bản đồ mỗi lần', (t) async {
      api.friendMap = [_fm('h', kind: SharedKind.meeting, meetAt: '2026-12-27T12:00:00Z')];
      await pump(t, const FriendMapPage());
      final base = api.count('GET $_friends');
      for (var i = 0; i < 4; i++) {
        emit('SharedPlaceUpdated', {..._sp('h', kind: SharedKind.meeting), 'myRsvp': i % 3});
        emit('SharedPlaceUpdated', {..._sp('v', kind: SharedKind.vote), 'totalVotes': i});
        await settle(t);
      }
      expect(api.count('GET $_friends') - base, lessThanOrEqualTo(1));
    });

    testWidgets('đang chọn một điểm, điểm bị thu hồi → bỏ chọn; làm mới lỗi mạng thì giữ danh sách', (t) async {
      api.friendMap = [_fm('a'), _fm('b')];
      await pump(t, const FriendMapPage());
      await t.tap(find.byKey(const ValueKey('fm-item:a')));
      await settle(t, 100);
      expect((t.state(find.byType(FriendMapPage)) as dynamic).selected, 'a');
      emit('SharedPlaceRemoved', {'id': 'a'});
      await settle(t, 100);
      expect((t.state(find.byType(FriendMapPage)) as dynamic).selected, isNull);
      api.status[_friends] = 503;
      emit('MessageReceived', {'id': 'm-n', 'conversationId': 'g', 'type': 4, 'sharedPlace': _sp('n', kind: SharedKind.pin)});
      await settle(t);
      expect(find.byKey(const ValueKey('fm-item:b')), findsOneWidget);
    });

    testWidgets('tác giả thu hẹp người xem bài → check-in ẩn ngay; mở lại → hiện lại', (t) async {
      api.friendMap = [_fm('ci', kind: SharedKind.checkIn)];
      await pump(t, const FriendMapPage());
      emit('SharedPlaceRemoved', {'id': 'ci', 'postId': 'p-ci', 'accessLost': true});
      await settle(t, 100);
      expect(find.byKey(const ValueKey('fm-item:ci')), findsNothing);
      emit('PostUpdated', {
        'id': 'p-ci',
        'checkIn': {..._sp('ci', kind: SharedKind.checkIn), 'conversationId': null, 'postId': 'p-ci', 'canManage': true},
      });
      await settle(t);
      expect(find.byKey(const ValueKey('fm-item:ci')), findsOneWidget);
    });

    testWidgets('sự kiện đến khi đang tải → đúng một lượt kế tiếp; thu hồi ẩn ngay; không phải bạn thì không hiện', (t) async {
      api.friendMap = [_fm('a')];
      await pump(t, const FriendMapPage());
      final base = api.count('GET $_friends');
      final g = api.hold(_friends);
      await t.tap(find.byTooltip('Tải lại'));
      await settle(t, 100);
      for (final id in ['x', 'y', 'z']) {
        emit('MessageReceived', {'id': 'm-$id', 'conversationId': 'g', 'type': 4, 'sharedPlace': _sp(id, kind: SharedKind.pin)});
      }
      await settle(t);
      api.friendMap = [_fm('x'), _fm('y'), _fm('z'), _fm('a')];
      g.complete();
      await settle(t, 1500);
      expect(api.count('GET $_friends') - base, 2);
      expect(find.byKey(const ValueKey('fm-item:x')), findsOneWidget);

      emit('SharedPlaceRemoved', {'id': 'x', 'conversationId': 'g'});
      await t.pump();
      await t.pump();
      expect(find.byKey(const ValueKey('fm-item:x')), findsNothing, reason: 'không đợi hẹn giờ gom');

      // C (u3) cùng nhóm nhưng không phải bạn: máy chủ không trả → app không tự ghép từ tin nhắn
      emit('MessageReceived', {'id': 'm-cc', 'conversationId': 'g', 'type': 4, 'sharedPlace': _sp('cc', kind: SharedKind.pin, owner: 'u3')});
      await settle(t);
      expect(find.byKey(const ValueKey('fm-item:cc')), findsNothing);
    });
  });

  // ───────────────────────────── M5-04

  group('M5-04 địa điểm chung đang mở', () {
    Finder tile(String id) => find.byKey(ValueKey('group-place:$id'));

    testWidgets('B thêm hai nơi: hiện ngay, sự kiện lặp / phòng H / danh sách cũ không làm sai', (t) async {
      api.places['cũ'] = _sp('cũ', at: '2026-12-24T01:00:00Z');
      await pump(t, GroupPlacesPage(conversation: _conv()));
      expect(tile('cũ'), findsOneWidget);
      for (var i = 0; i < 2; i++) {
        emit('SharedPlaceUpdated', _sp('n1', name: 'Trùng tên', at: '2026-12-24T02:00:00Z'));
      }
      emit('SharedPlaceUpdated', _sp('n2', name: 'Trùng tên', at: '2026-12-24T03:00:00Z'));
      emit('SharedPlaceUpdated', _sp('h1', conv: 'h', at: '2026-12-24T04:00:00Z'));
      await settle(t, 100);
      expect(find.text('Trùng tên'), findsNWidgets(2));
      expect(tile('h1'), findsNothing);
      final y = [
        for (final id in ['n2', 'n1', 'cũ']) t.getTopLeft(tile(id)).dy,
      ];
      expect(y, [...y]..sort(), reason: 'mới nhất trước');

      emit('SharedPlaceRemoved', {'id': 'n1', 'conversationId': 'g'});
      await settle(t, 100);
      expect(tile('n1'), findsNothing);
      expect(tile('n2'), findsOneWidget);
    });

    testWidgets('tự thêm: phản hồi API + sự kiện của chính mình → một dòng', (t) async {
      await pump(t, GroupPlacesPage(conversation: _conv()));
      await t.tap(find.byKey(const ValueKey('group-place-add')));
      await t.pumpAndSettle();
      final s = t.state(find.byType(SharePlaceComposePage)) as dynamic;
      s.place = const PlaceDraft(name: 'Quán mới', lat: 21.01, lng: 105.8);
      await t.tap(find.byKey(const ValueKey('share-submit')));
      await t.pump(const Duration(milliseconds: 20));
      emit('SharedPlaceUpdated', api.places.values.single);
      await t.pumpAndSettle();
      expect(find.text('Quán mới'), findsOneWidget);
    });

    testWidgets('bỏ lỡ sự kiện lúc mất mạng → kết nối lại thấy đủ; rời nhóm → báo không có quyền, không còn điểm', (t) async {
      api.places['a'] = _sp('a');
      await pump(t, GroupPlacesPage(conversation: _conv()));
      api.places
        ..remove('a')
        ..['b'] = _sp('b');
      services.realtime.debugReconnected();
      await settle(t);
      expect(tile('a'), findsNothing);
      expect(tile('b'), findsOneWidget);
      api.status[_roomPath('g')] = 403;
      emit('ConversationRemoved', {'conversationId': 'g'});
      await settle(t);
      expect(tile('b'), findsNothing);
      expect(find.text('Không có quyền'), findsOneWidget);
    });

    testWidgets('đổi thành viên trong lúc lượt tải đầu đang chạy → vẫn ra đủ danh sách, không báo trống nhầm', (t) async {
      api.places['a'] = _sp('a');
      final g = api.hold(_roomPath('g'));
      await pump(t, GroupPlacesPage(conversation: _conv()));
      emit('ConversationMembersChanged', {'id': 'g'});
      await settle(t, 100);
      g.complete();
      await settle(t);
      expect(tile('a'), findsOneWidget);
    });

    testWidgets('chạm trần 200: báo lỗi nghiệp vụ rõ ràng, không hiện điểm chưa lưu', (t) async {
      await pump(t, GroupPlacesPage(conversation: _conv()));
      await t.tap(find.byKey(const ValueKey('group-place-add')));
      await t.pumpAndSettle();
      (t.state(find.byType(SharePlaceComposePage)) as dynamic).place = const PlaceDraft(name: 'Quá trần', lat: 21.01, lng: 105.8);
      api.status['${_roomPath('g')}/places'] = 422;
      api.messageOf[422] = 'Mỗi nhóm tối đa 200 địa điểm chung';
      await t.tap(find.byKey(const ValueKey('share-submit')));
      await settle(t);
      expect(find.text('Mỗi nhóm tối đa 200 địa điểm chung'), findsOneWidget);
      await t.tap(find.byTooltip('Huỷ'));
      await t.pumpAndSettle();
      expect(find.text('Quá trần'), findsNothing);
      expect(find.text('Chưa có địa điểm chung'), findsOneWidget);
    });

    testWidgets('đang mở chi tiết trên bản đồ thì B xoá → chi tiết báo không còn', (t) async {
      api.places['a'] = _sp('a');
      await pump(t, GroupPlacesPage(conversation: _conv()));
      await t.tap(find.text('Nơi a'));
      await t.pumpAndSettle();
      expect(find.byType(PlaceMapPage), findsOneWidget);
      emit('SharedPlaceRemoved', {'id': 'a', 'conversationId': 'g'});
      await settle(t, 200);
      expect(find.text('Địa điểm không còn được chia sẻ'), findsOneWidget);
      expect(find.textContaining('21.02851'), findsNothing);
    });
  });

  // ───────────────────────────── M5-05

  testWidgets('M5-05 499 điểm: không nhãn; 500 điểm: ghi rõ chỉ hiện tối đa 500', (t) async {
    for (final n in [499, 500]) {
      api.friendMap = [for (var i = 0; i < n; i++) _fm('i$i')];
      await pump(t, FriendMapPage(key: ValueKey(n)));
      // JSON lớn được dio giải mã ở isolate riêng → cần thời gian thật
      for (var i = 0; i < 40 && find.byKey(const ValueKey('fm-list')).evaluate().isEmpty; i++) {
        await t.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 50)));
        await t.pump(const Duration(milliseconds: 50));
      }
      expect(find.byKey(const ValueKey('fm-list')), findsOneWidget);
      expect(find.text('Hiển thị tối đa 500 địa điểm gần nhất'), n == 500 ? findsOneWidget : findsNothing);
    }
  });
}
