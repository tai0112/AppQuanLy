// LinTin — Group Chat Experience 2.1 (GC01–GC15) & Top Banner / Dedup / Token tests.
import 'dart:io';

import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hive_ce/hive.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'package:lht_money/core/theme.dart';
import 'package:lht_money/data/background.dart';
import 'package:lht_money/data/local_store.dart';
import 'package:lht_money/data/notify_intent.dart';
import 'package:lht_money/features/chat.dart';
import 'package:lht_money/features/group_info.dart';
import 'package:lht_money/providers.dart';

void main() {
  late Directory dir;
  late LocalStore store;

  setUpAll(() async {
    await initializeDateFormatting('vi');
    dir = await Directory.systemTemp.createTemp('lht_gc2');
    if (!Hive.isBoxOpen('records')) Hive.init(dir.path);
  });

  setUp(() async {
    store = LocalStore();
    await store.initForTest(filesDir: '${dir.path}/f');
    services = Services.forTest(store);
  });

  test('PUSH06–PUSH09: tryClaimMessageNotice deduplicates SignalR + FCM and NotifyDispatcher guards account', () async {
    final id1 = 'msg-${DateTime.now().microsecondsSinceEpoch}-1';
    expect(tryClaimMessageNotice(id1), isTrue);
    expect(tryClaimMessageNotice(id1), isFalse); // duplicate blocked

    final navs = <(String, Object?)>[];
    final dispatcher = NotifyDispatcher(
      isLoggedIn: () => true,
      userId: () => 'user-a',
      activeConversation: () => 'conv-open',
      ready: () async {},
      navigate: (path, extra) => navs.add((path, extra)),
    );

    // Active conversation -> suppressed
    await dispatcher.handle(ChatIntent('conv-open', messageId: id1, recipientUserId: 'user-a').encode());
    expect(navs, isEmpty);

    // Wrong account -> ignored (PUSH12)
    await dispatcher.handle(ChatIntent('conv-other', messageId: id1, recipientUserId: 'user-b').encode());
    expect(navs, isEmpty);

    // Correct account & different conversation -> opens room (PUSH08)
    await dispatcher.handle(ChatIntent('conv-2', messageId: id1, recipientUserId: 'user-a').encode());
    expect(navs.length, 1);
    expect(navs.first.$1, '/chat/room');
    expect((navs.first.$2 as Map)['id'], 'conv-2');
  });

  testWidgets('PUSH06: LocalNotifier.show renders Top Overlay Banner under SafeArea (NOT bottom SnackBar)', (tester) async {
    String? tappedPayload;
    services.notifier.onTap = (p) => tappedPayload = p;

    await tester.pumpWidget(
      ProviderScope(
        child: MaterialApp(
          navigatorKey: services.notifier.navigatorKey,
          scaffoldMessengerKey: services.notifier.messengerKey,
          locale: const Locale('vi'),
          supportedLocales: const [Locale('vi')],
          localizationsDelegates: const [
            GlobalMaterialLocalizations.delegate,
            GlobalWidgetsLocalizations.delegate,
            GlobalCupertinoLocalizations.delegate,
          ],
          theme: buildTheme(Brightness.light, AppColors.seeds.first),
          home: const Scaffold(body: Center(child: Text('Home'))),
        ),
      ),
    );
    await tester.pumpAndSettle();

    final payload = const ChatIntent('conv-1', messageId: 'm-1').encode();
    await services.notifier.show('Nhóm Dev', 'An: Chào mọi người', inApp: true, payload: payload);
    await tester.pump();

    expect(find.byType(SnackBar), findsNothing);
    expect(find.text('Nhóm Dev'), findsOneWidget);
    expect(find.text('An: Chào mọi người'), findsOneWidget);

    // Banner is positioned at the top half of screen (< 200dp), not bottom.
    final rect = tester.getRect(find.text('Nhóm Dev'));
    expect(rect.top, lessThan(150));

    await tester.tap(find.text('Nhóm Dev'));
    await tester.pumpAndSettle();
    expect(tappedPayload, payload);
  });

  testWidgets('T34: GroupInfoPage renders cleanly on 320dp phone and dark mode with zero overflow', (tester) async {
    services.api.testAdapter = _StubAdapter();
    final conv = {
      'id': 'c1',
      'type': 2,
      'name': 'Nhóm Du Lịch Đà Lạt Cuối Tuần',
      'myRole': 1,
      'isMuted': false,
      'members': [
        {'id': 'u1', 'username': 'an', 'displayName': 'Nguyễn Văn An', 'role': 1},
        {'id': 'u2', 'username': 'binh', 'displayName': 'Trần Bình', 'role': 4},
        {'id': 'u3', 'username': 'chi', 'displayName': 'Lê Chi', 'role': 2},
      ],
      'groupMembers': [
        {'id': 'u1', 'username': 'an', 'displayName': 'Nguyễn Văn An', 'role': 1},
        {'id': 'u2', 'username': 'binh', 'displayName': 'Trần Bình', 'role': 4},
        {'id': 'u3', 'username': 'chi', 'displayName': 'Lê Chi', 'role': 2},
      ],
    };

    tester.view.physicalSize = const Size(320, 640);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(() {
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
    });

    await tester.pumpWidget(
      ProviderScope(
        child: MaterialApp(
          locale: const Locale('vi'),
          supportedLocales: const [Locale('vi')],
          localizationsDelegates: const [
            GlobalMaterialLocalizations.delegate,
            GlobalWidgetsLocalizations.delegate,
            GlobalCupertinoLocalizations.delegate,
          ],
          theme: buildTheme(Brightness.dark, AppColors.seeds.first),
          home: GroupInfoPage(conversation: conv),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('Nhóm Du Lịch Đà Lạt Cuối Tuần'), findsOneWidget);
    expect(find.text('Trưởng nhóm'), findsOneWidget);
    expect(find.text('Quản trị viên'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('GC01–GC04: CreateGroupSheet validates empty selection, preserves selections on search/error, optional name', (tester) async {
    services.api.testAdapter = _CreateGroupStubAdapter();
    services.api.saveTokens({
      'accessToken': 'tok',
      'refreshToken': 'ref',
      'user': {'id': 'me-1', 'username': 'me', 'displayName': 'Tôi'},
    });
    await services.session.boot();

    await tester.pumpWidget(
      ProviderScope(
        child: MaterialApp(
          locale: const Locale('vi'),
          supportedLocales: const [Locale('vi')],
          localizationsDelegates: const [
            GlobalMaterialLocalizations.delegate,
            GlobalWidgetsLocalizations.delegate,
            GlobalCupertinoLocalizations.delegate,
          ],
          theme: buildTheme(Brightness.light, AppColors.seeds.first),
          home: const ChatListPage(),
        ),
      ),
    );
    await tester.pumpAndSettle();

    // Open "Tin nhắn mới" -> "Tạo nhóm chat"
    await tester.tap(find.byType(FloatingActionButton).first);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Tạo nhóm chat'));
    await tester.pumpAndSettle();

    // Self is shown as Owner automatically, not in checkbox list
    expect(find.text('Bạn — Trưởng nhóm (tự động tham gia)'), findsOneWidget);
    expect(find.text('Tên nhóm (không bắt buộc)'), findsOneWidget);

    // T05: Submitting with 0 selected friends shows inline error and keeps sheet open
    await tester.tap(find.text('Tạo nhóm (1 người)'));
    await tester.pumpAndSettle();
    expect(find.text('Chọn thêm bạn bè để tạo nhóm'), findsOneWidget);
    expect(find.text('Tạo nhóm chat'), findsOneWidget);

    // Select Bình, filter by "Chi" -> Bình remains selected!
    await tester.tap(find.text('Trần Bình'));
    await tester.pumpAndSettle();
    expect(find.text('Tạo nhóm (2 người)'), findsOneWidget);

    await tester.enterText(find.byType(TextField).last, 'Chi');
    await tester.pumpAndSettle();
    expect(find.text('Lê Chi'), findsOneWidget);
    expect(find.text('Tạo nhóm (2 người)'), findsOneWidget);

    // Clear search and submit -> API 500 keeps sheet & selections intact (T11)
    await tester.enterText(find.byType(TextField).last, '');
    await tester.pumpAndSettle();
    await tester.tap(find.text('Tạo nhóm (2 người)'));
    await tester.pumpAndSettle();
    expect(find.text('Lỗi máy chủ tạm thời'), findsOneWidget);
    expect(find.text('Tạo nhóm (2 người)'), findsOneWidget);
  });
}

class _CreateGroupStubAdapter implements HttpClientAdapter {
  @override
  void close({bool force = false}) {}

  @override
  Future<ResponseBody> fetch(RequestOptions options, Stream<List<int>>? requestStream, Future<void>? cancelFuture) async {
    final p = options.path;
    if (p.endsWith('/me/permissions')) {
      return ResponseBody.fromString('{"success":true,"data":{"codes":["TinNhan"],"roles":[],"menu":[]}}', 200, headers: {
        Headers.contentTypeHeader: [Headers.jsonContentType],
      });
    }
    if (p.endsWith('/conversations')) {
      return ResponseBody.fromString('{"success":true,"data":[]}', 200, headers: {
        Headers.contentTypeHeader: [Headers.jsonContentType],
      });
    }
    if (p.endsWith('/friends')) {
      return ResponseBody.fromString(
        '{"success":true,"data":[{"id":"me-1","username":"me","displayName":"Tôi"},{"id":"u2","username":"binh","displayName":"Trần Bình"},{"id":"u3","username":"chi","displayName":"Lê Chi"}]}',
        200,
        headers: {Headers.contentTypeHeader: [Headers.jsonContentType]},
      );
    }
    if (p.endsWith('/conversations/group')) {
      return ResponseBody.fromString(
        '{"success":false,"error":{"code":"ERR","message":"Lỗi máy chủ tạm thời"}}',
        500,
        headers: {Headers.contentTypeHeader: [Headers.jsonContentType]},
      );
    }
    return ResponseBody.fromString('{"success":true,"data":{}}', 200, headers: {
      Headers.contentTypeHeader: [Headers.jsonContentType],
    });
  }
}

class _StubAdapter implements HttpClientAdapter {
  @override
  void close({bool force = false}) {}

  @override
  Future<ResponseBody> fetch(RequestOptions options, Stream<List<int>>? requestStream, Future<void>? cancelFuture) async {
    return ResponseBody.fromString('{"success":false,"error":{"message":"offline"}}', 503, headers: {
      Headers.contentTypeHeader: [Headers.jsonContentType],
    });
  }
}
