// Điều hướng từ thông báo (P0): payload có phiên bản, bộ điều phối, mở phòng theo mã, quyền / ngoại tuyến.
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
import 'package:lht_money/data/background.dart';
import 'package:lht_money/data/local_store.dart';
import 'package:lht_money/data/notify_intent.dart';
import 'package:lht_money/features/chat.dart';
import 'package:lht_money/providers.dart';

class _Api implements HttpClientAdapter {
  List<Map<String, dynamic>> conversations = [];
  bool offline = false;
  int status = 200;
  final calls = <String>[];

  @override
  Future<ResponseBody> fetch(RequestOptions o, Stream<Uint8List>? requestStream, Future<void>? cancelFuture) async {
    calls.add('${o.method} ${o.uri.path}');
    if (offline) throw DioException(requestOptions: o, type: DioExceptionType.connectionError);
    final path = o.uri.path;
    final Object? data = path.endsWith('/conversations')
        ? conversations
        : path.contains('/messages')
        ? {'items': <Object>[], 'nextCursor': null}
        : null;
    return ResponseBody.fromString(
      jsonEncode({
        'success': status == 200,
        'data': data,
        'error': status == 200 ? null : {'code': 'FORBIDDEN', 'message': 'x'},
      }),
      status,
      headers: {
        Headers.contentTypeHeader: ['application/json'],
      },
    );
  }

  @override
  void close({bool force = false}) {}
}

Map<String, dynamic> _conv(String id) => {
  'id': id,
  'type': 1,
  'name': null,
  'members': [
    {'id': 'me', 'displayName': 'Tôi'},
    {'id': 'u2', 'displayName': 'Bạn A'},
  ],
};

void main() {
  group('Payload', () {
    test('N01 payload chat có phiên bản, chỉ chứa mã (không nội dung tin / token)', () {
      final p = const ChatIntent('c1', messageId: 'm1', recipientUserId: 'me').encode();
      final m = jsonDecode(p) as Map;
      expect(m, {'v': 1, 'kind': 'chat', 'conversationId': 'c1', 'messageId': 'm1', 'recipientUserId': 'me'});
      expect(NotifyIntent.parse(p), const ChatIntent('c1', messageId: 'm1', recipientUserId: 'me'));
    });

    test('N18 payload hỏng / loại lạ / phiên bản lạ → bỏ qua an toàn; chat thiếu mã phòng → danh sách', () {
      for (final bad in [
        null,
        '',
        '{',
        '{"v":2,"kind":"chat","conversationId":"c1"}',
        '{"v":1,"kind":"lạ"}',
        'xyz',
        '[1,2]',
        'jar:',
        'event:|2026-01-01',
        'a' * 5000,
      ]) {
        expect(NotifyIntent.parse(bad), isA<UnknownIntent>(), reason: '$bad');
      }
      expect(NotifyIntent.parse('{"v":1,"kind":"chat"}'), const ChatIntent(null));
      expect(NotifyIntent.parse('{"v":1,"kind":"chat","conversationId":"../../x"}'), const ChatIntent(null));
      // messageId sai định dạng bị bỏ, phòng vẫn mở
      expect(NotifyIntent.parse('{"v":1,"kind":"chat","conversationId":"c1","messageId":"<script>"}'), const ChatIntent('c1'));
    });

    test('N19 payload cũ hũ / lịch trình vẫn hiểu như trước', () {
      expect(NotifyIntent.parse('jar:abc-1'), isA<JarIntent>().having((j) => j.id, 'id', 'abc-1'));
      final e = NotifyIntent.parse('event:ev1|2026-12-24') as EventIntent;
      expect(e.id, 'ev1');
      expect(e.occurrence, DateTime(2026, 12, 24));
      expect((NotifyIntent.parse('event:ev1') as EventIntent).occurrence, isNull);
    });
  });

  group('Tạo thông báo tin nhắn', () {
    test('N01/N02/N03 tin người khác → có payload; tin của mình / phòng đang mở / tin đã báo → không', () {
      final shown = <String>{};
      final n = chatNoticeFor({'conversationId': 'c1', 'id': 'm1', 'senderId': 'u2', 'content': 'Chào'}, me: 'me', activeConversation: null, shown: shown)!;
      expect(n.body, 'Chào');
      expect(NotifyIntent.parse(n.payload), const ChatIntent('c1', messageId: 'm1', recipientUserId: 'me'));
      expect(n.payload, isNot(contains('Chào')), reason: 'payload không chứa nội dung tin');
      expect(chatNoticeFor({'conversationId': 'c1', 'id': 'm2', 'senderId': 'me'}, me: 'me', activeConversation: null, shown: shown), isNull);
      expect(chatNoticeFor({'conversationId': 'c1', 'id': 'm3', 'senderId': 'u2'}, me: 'me', activeConversation: 'c1', shown: shown), isNull);
      // realtime gửi lại cùng tin → không báo lần hai
      expect(chatNoticeFor({'conversationId': 'c1', 'id': 'm1', 'senderId': 'u2'}, me: 'me', activeConversation: null, shown: shown), isNull);
      expect(
        chatNoticeFor({'conversationId': 'c2', 'id': 'm9', 'senderId': 'u2', 'type': 2}, me: 'me', activeConversation: 'c1', shown: shown)!.body,
        'Đã gửi một ảnh', // cùng câu với push của máy chủ (ChatPushDispatcher)
      );
    });

    test('mã thông báo cố định theo phòng, khác phòng khác mã, nằm ngoài dải nhắc lịch / hũ', () {
      expect(chatNotificationId('c1'), chatNotificationId('c1'));
      expect(chatNotificationId('c1'), isNot(chatNotificationId('c2')));
      for (final id in ['a', 'c1', '6f9619ff-8b86-d011-b42d-00cf4fc964ff']) {
        expect(chatNotificationId(id), inInclusiveRange(200000, 299999));
      }
    });
  });

  group('Bộ điều phối', () {
    late List<String> nav;
    late bool loggedIn;
    late String? uid, active;
    late DateTime now;
    late int readyCalls;
    NotifyDispatcher make() => NotifyDispatcher(
      isLoggedIn: () => loggedIn,
      userId: () => uid,
      activeConversation: () => active,
      navigate: (l, e) => nav.add(e == null ? l : '$l $e'),
      ready: () async => readyCalls++,
      now: () => now,
    );
    setUp(() {
      nav = [];
      loggedIn = true;
      uid = 'me';
      active = null;
      now = DateTime(2026, 12, 6, 10);
      readyCalls = 0;
    });
    String chat(String c, {String? m, String? to = 'me'}) => ChatIntent(c, messageId: m, recipientUserId: to).encode();

    test('N04/N05/N07 bấm → chờ router sẵn sàng rồi mở đúng phòng (kèm tin)', () async {
      await make().handle(chat('c1', m: 'm1'));
      expect(readyCalls, 1);
      expect(nav, ['/chat/room {id: c1, messageId: m1}']);
    });

    test('N06/N08 khởi động nguội + sự kiện bấm cùng payload / bấm lặp → chỉ mở một lần', () async {
      final d = make();
      await d.handle(chat('c1'));
      await d.handle(chat('c1'));
      now = now.add(const Duration(milliseconds: 500));
      await d.handle(chat('c1'));
      expect(nav.length, 1);
      now = now.add(const Duration(seconds: 3)); // bấm lại sau đó (thông báo khác thời điểm) → mở được
      await d.handle(chat('c1'));
      expect(nav.length, 2);
    });

    test('N09/N10 đang ở phòng khác → mở phòng đích; đang ở đúng phòng → không mở trùng', () async {
      active = 'c2';
      await make().handle(chat('c1'));
      expect(nav.single, startsWith('/chat/room'));
      nav.clear();
      active = 'c1';
      await make().handle(chat('c1'));
      expect(nav, isEmpty);
    });

    test('N13 thông báo của tài khoản khác → không mở (không lộ phòng)', () async {
      await make().handle(chat('c1', to: 'u-khac'));
      await make().handle(chat('c2', to: 'người-khác')); // mã người nhận sai định dạng → bỏ qua
      expect(nav, isEmpty);
    });

    test('N14 chưa đăng nhập → mở đăng nhập, đăng nhập ĐÚNG tài khoản thì tiếp tục mở phòng', () async {
      loggedIn = false;
      uid = null;
      final d = make();
      await d.handle(chat('c1'));
      expect(nav.single, '/login');
      expect(d.pending, isNotNull);
      loggedIn = true;
      uid = 'me';
      d.onSessionChanged();
      await Future<void>.delayed(Duration.zero);
      expect(nav.last, '/chat/room {id: c1}');
      expect(d.pending, isNull);
    });

    test('N13/N14 đăng nhập tài khoản KHÁC → huỷ ý định; đăng xuất → xoá ý định đang chờ', () async {
      loggedIn = false;
      uid = null;
      final d = make();
      await d.handle(chat('c1'));
      loggedIn = true;
      uid = 'u-khác';
      d.onSessionChanged();
      await Future<void>.delayed(Duration.zero);
      expect(nav.where((n) => n.startsWith('/chat/room')), isEmpty);

      loggedIn = false;
      await d.handle(chat('c3', m: 'x'));
      d.clear();
      expect(d.pending, isNull);
    });

    test('N12/N18 chat thiếu mã phòng → danh sách trò chuyện; payload rác → không điều hướng', () async {
      final d = make();
      await d.handle('{"v":1,"kind":"chat"}');
      expect(nav.single, '/chat');
      nav.clear();
      await d.handle('rác');
      await d.handle(null);
      expect(nav, isEmpty);
    });

    test('N19 hũ / lịch trình qua cùng bộ điều phối', () async {
      final d = make();
      await d.handle('jar:j1');
      await d.handle('event:e1|2026-12-24');
      expect(nav[0], '/jars/detail {id: j1}');
      expect(nav[1], startsWith('/schedule/detail'));
    });
  });

  group('Mở phòng theo mã', () {
    late _Api api;
    late LocalStore store;
    setUpAll(() => initializeDateFormatting('vi'));
    setUp(() async {
      final dir = await Directory.systemTemp.createTemp('lht_notify_nav');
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
      store.setMeta('chat.conversations.me', null); // Hive giữ box giữa các test
      api = _Api();
      services.api.testAdapter = api;
    });

    Future<void> open(WidgetTester t, String id) async {
      await t.pumpWidget(
        ProviderScope(
          child: MaterialApp(
            theme: buildTheme(Brightness.light, AppColors.seeds.first),
            home: ChatRoomResolver(id: id, messageId: 'm1'),
          ),
        ),
      );
      for (var i = 0; i < 20; i++) {
        await t.pump(const Duration(milliseconds: 50));
      }
    }

    testWidgets('N04 phòng mình là thành viên → mở phòng; lưu danh sách theo tài khoản (không nội dung tin)', (t) async {
      api.conversations = [
        _conv('c1')..['lastMessage'] = {'content': 'bí mật'},
      ];
      await open(t, 'c1');
      expect(find.byType(ChatRoomPage), findsOneWidget);
      expect(find.text('Bạn A'), findsWidgets);
      final cached = store.meta('chat.conversations.me')!;
      expect(cached, isNot(contains('bí mật')));
      expect(cachedConversation(store, 'người-khác', 'c1'), isNull, reason: 'bản lưu theo đúng tài khoản');
      // N21: không đánh dấu đã đọc khi chưa có tin nào hiển thị
      expect(api.calls.where((c) => c.endsWith('/read')), isEmpty);
    });

    testWidgets('N17 không còn là thành viên / phòng đã xoá → báo không còn truy cập, không lộ nội dung', (t) async {
      api.conversations = [_conv('khác')];
      await open(t, 'c1');
      expect(find.byType(ChatRoomPage), findsNothing);
      expect(find.text('Bạn không còn truy cập cuộc trò chuyện này'), findsOneWidget);
      expect(find.text('Bạn A'), findsNothing);
    });

    testWidgets('N15 ngoại tuyến có bản lưu đúng tài khoản → mở từ bản lưu', (t) async {
      saveConversationCache(store, 'me', [_conv('c1')]);
      api.offline = true;
      await open(t, 'c1');
      expect(find.byType(ChatRoomPage), findsOneWidget);
      expect(t.widget<ChatRoomPage>(find.byType(ChatRoomPage)).offline, isTrue);
    });

    testWidgets('N16 ngoại tuyến không có bản lưu → báo + Thử lại, không crash', (t) async {
      api.offline = true;
      await open(t, 'c1');
      expect(find.text('Chưa tải được cuộc trò chuyện'), findsOneWidget);
      api.offline = false;
      api.conversations = [_conv('c1')];
      await t.tap(find.text('Thử lại'));
      for (var i = 0; i < 20; i++) {
        await t.pump(const Duration(milliseconds: 50));
      }
      expect(find.byType(ChatRoomPage), findsOneWidget);
      expect(t.takeException(), isNull);
    });
  });
}
