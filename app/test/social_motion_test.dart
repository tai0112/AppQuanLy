// Làm mượt Tin bài / Cảm xúc / Bình luận và mở hồ sơ từ avatar chat:
// RX* bảng Cảm xúc (chuyển tab, phản hồi trả ngược thứ tự, cache + tải thêm, rỗng / offline / mất quyền),
// CM* bảng Bình luận (skeleton → danh sách dựng theo vùng nhìn, không trùng, đếm đúng), PD* trang bài (hiện ngay, mở bình luận đúng một lần),
// AV* avatar trong chat → hồ sơ → xem ảnh lớn, Back giữ phòng + nháp.
import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:hive_ce/hive.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'package:lht_money/data/home_style.dart';
import 'package:lht_money/core/motion.dart';
import 'package:lht_money/core/theme.dart';
import 'package:lht_money/core/ui.dart' show SkeletonList;
import 'package:lht_money/data/local_store.dart';
import 'package:lht_money/data/reactions.dart';
import 'package:lht_money/features/chat.dart';
import 'package:lht_money/features/chat_room.dart';
import 'package:lht_money/features/media_viewer.dart';
import 'package:lht_money/features/reactions_ui.dart';
import 'package:lht_money/features/social.dart';
import 'package:lht_money/providers.dart';

typedef _Reply = ({int status, Object? data, String? code});

/// Máy chủ giả điều khiển được: mỗi request chờ [Completer] riêng nếu test muốn giữ (để trả ngược thứ tự).
class _Api implements HttpClientAdapter {
  final calls = <String>[];
  final held = <String, List<Completer<_Reply>>>{};
  bool hold = false;
  _Reply Function(String method, String path, Map<String, dynamic> q, Object? body) handler = (_, _, _, _) => (status: 200, data: null, code: null);

  /// Trả lời request đang giữ đầu tiên có [key] (vd 'GET /posts/p1/reactions?kind=2').
  void release(String key, [_Reply? r]) => held[key]!.removeAt(0).complete(r ?? (status: -1, data: null, code: null));

  @override
  Future<ResponseBody> fetch(RequestOptions o, Stream<Uint8List>? requestStream, Future<void>? cancelFuture) async {
    final path = o.uri.path.replaceFirst('/api/v1', '');
    final q = o.uri.queryParameters;
    final key = '${o.method} $path${q['kind'] != null ? '?kind=${q['kind']}' : ''}${q['cursor'] != null ? '&cursor=${q['cursor']}' : ''}';
    calls.add(key);
    var r = handler(o.method, path, q, o.data);
    if (hold && o.method == 'GET') {
      final c = Completer<_Reply>();
      held.putIfAbsent(key, () => []).add(c);
      final got = await c.future;
      if (got.status != -1) r = got;
    }
    if (r.status == 0) throw DioException.connectionError(requestOptions: o, reason: 'offline');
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

Map<String, dynamic> _user(String id, String name, {String? avatar}) => {'id': id, 'displayName': name, 'username': id, 'avatarFileId': ?avatar};

Map<String, dynamic> _post({String id = 'p1', int comments = 0}) => {
  'id': id,
  'author': _user('u2', 'Bạn A'),
  'content': 'Nội dung bài viết',
  'visibility': 1,
  'photoFileIds': <String>[],
  'tagged': <Object>[],
  'reactionCount': 6,
  'commentCount': comments,
  'myReaction': null,
  'createdAt': DateTime.now().toUtc().toIso8601String(),
  'reactionBreakdown': [
    {'kind': 1, 'count': 3},
    {'kind': 2, 'count': 3},
  ],
};

Map<String, dynamic> _comment(String id, {String author = 'u3'}) => {
  'id': id,
  'author': _user(author, 'Người $author'),
  'content': 'Bình luận $id',
  'createdAt': DateTime.now().toUtc().toIso8601String(),
};

List<Map<String, dynamic>> _reactors(String prefix, int n, int kind) => [
  for (var i = 0; i < n; i++) {'user': _user('$prefix$i', '$prefix người $i'), 'kind': kind},
];

void main() {
  late _Api api;
  late LocalStore store;

  setUpAll(() async {
    await initializeDateFormatting('vi');
    final dir = await Directory.systemTemp.createTemp('lht_social_motion');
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
    store.setMeta('lastUserId', 'me');
    api = _Api();
    services.api.testAdapter = api;
  });

  Future<void> settle(WidgetTester t, [int n = 20]) async {
    for (var i = 0; i < n; i++) {
      await t.pump(const Duration(milliseconds: 50));
    }
  }

  Widget app(Widget home) => ProviderScope(
    child: MaterialApp(theme: buildTheme(Brightness.light, AppColors.seeds.first), home: home),
  );

  // ─────────────────────────────────────────── Cảm xúc
  group('Bảng Cảm xúc', () {
    final view = ReactionView.fromPost(_post());

    Future<void> openSheet(WidgetTester t) async {
      await t.pumpWidget(
        app(
          Builder(
            builder: (c) => Scaffold(
              body: TextButton(
                onPressed: () => showReactors(c, postId: 'p1', view: view),
                child: const Text('mở'),
              ),
            ),
          ),
        ),
      );
      await t.tap(find.text('mở'));
      await t.pump();
    }

    Finder chip(String s) => find.byWidgetPredicate((w) => w is ChoiceChip && (w.label as Text).data!.startsWith(s));

    testWidgets('RX01 bấm nhanh Tất cả → Thích → Tim → Tất cả, phản hồi trả NGƯỢC thứ tự: chỉ hiện kết quả đúng tab', (t) async {
      api.hold = true;
      await openSheet(t);
      await settle(t, 12);
      final title = t.getTopLeft(find.text('Cảm xúc'));
      expect(find.byType(SkeletonList), findsOneWidget, reason: 'tab mới hiện skeleton trong cùng vùng');
      await t.tap(chip('👍'));
      await t.pump(const Duration(milliseconds: 100));
      await t.tap(chip('❤️'));
      await t.pump(const Duration(milliseconds: 100));
      await t.tap(chip('Tất cả'));
      await t.pump(const Duration(milliseconds: 100));
      expect(t.getTopLeft(find.text('Cảm xúc')), title, reason: 'tiêu đề đứng yên khi đổi tab');
      // Trả ngược: Tim, Thích, rồi Tất cả (lần 1 đã bị huỷ → lần 2)
      api.release('GET /posts/p1/reactions?kind=2', (status: 200, data: {'items': _reactors('tim', 3, 2), 'nextCursor': null}, code: null));
      api.release('GET /posts/p1/reactions?kind=1', (status: 200, data: {'items': _reactors('thich', 3, 1), 'nextCursor': null}, code: null));
      api.release('GET /posts/p1/reactions', (status: 200, data: {'items': _reactors('cu', 2, 1), 'nextCursor': null}, code: null));
      await settle(t, 6);
      expect(find.textContaining('cu người'), findsNothing, reason: 'phản hồi của lần chọn cũ không chèn vào');
      expect(find.textContaining('tim người'), findsNothing);
      expect(find.textContaining('thich người'), findsNothing);
      api.release('GET /posts/p1/reactions', (
        status: 200,
        data: {
          'items': [..._reactors('tim', 3, 2), ..._reactors('thich', 3, 1)],
          'nextCursor': null,
        },
        code: null,
      ));
      await settle(t);
      expect(find.text('tim người 0'), findsOneWidget, reason: 'đúng dữ liệu của tab đang chọn (Tất cả, lần gọi cuối)');
      expect(find.textContaining('cu người'), findsNothing);
      expect(t.takeException(), isNull);
    });

    testWidgets('RX02 tải thêm nối tại chỗ; quay lại tab đã xem hiện cache ngay (không gọi lại), giữ vị trí cuộn theo tab', (t) async {
      api.handler = (m, p, q, b) {
        final kind = q['kind'];
        final cursor = q['cursor'];
        if (kind == '1') return (status: 200, data: {'items': _reactors('thich', 3, 1), 'nextCursor': null}, code: null);
        return (status: 200, data: {'items': _reactors(cursor == null ? 'a' : 'b', 20, 1), 'nextCursor': cursor == null ? 'c2' : null}, code: null);
      };
      await openSheet(t);
      await settle(t);
      expect(find.text('a người 0'), findsOneWidget);
      // Cuộn xuống cuối → tải trang 2, nối tại chỗ
      await t.drag(find.byType(ListView).last, const Offset(0, -2000));
      await settle(t);
      expect(api.calls.where((c) => c.contains('cursor=c2')).length, 1);
      await t.drag(find.byType(ListView).last, const Offset(0, -3000));
      await settle(t);
      expect(find.text('b người 19'), findsOneWidget, reason: 'trang 2 nối vào cuối');
      final offAll = t.widget<ListView>(find.byType(ListView).last).controller?.offset;
      final allCalls = api.calls.length;

      await t.tap(chip('👍'));
      await settle(t);
      expect(find.text('thich người 0'), findsOneWidget);
      await t.tap(chip('Tất cả'));
      await t.pump();
      expect(find.text('b người 19'), findsOneWidget, reason: 'tab đã tải hiện ngay từ cache');
      await settle(t);
      expect(api.calls.length, allCalls + 1, reason: 'chỉ tab Thích gọi mạng; quay lại Tất cả không gọi lại');
      expect(offAll, isNull); // ListView không có controller riêng: vị trí nằm trong PageStorage
      expect(find.text('a người 0'), findsNothing, reason: 'vẫn ở vị trí cuộn cũ của tab Tất cả (không về đầu)');
    });

    testWidgets('RX03 tab rỗng, mất mạng có Thử lại, mất quyền → bỏ danh sách ngay', (t) async {
      var offline = false;
      var gone = false;
      api.handler = (m, p, q, b) {
        if (gone) return (status: 404, data: null, code: 'NOT_FOUND');
        if (offline) return (status: 0, data: null, code: null);
        if (q['kind'] == '2') return (status: 200, data: {'items': <Object>[], 'nextCursor': null}, code: null);
        if (q['kind'] == '1') return (status: 200, data: {'items': _reactors('a', 20, 1), 'nextCursor': 'x'}, code: null);
        return (status: 200, data: {'items': _reactors('t', 3, 1), 'nextCursor': null}, code: null);
      };
      await openSheet(t);
      await settle(t);
      await t.tap(chip('❤️'));
      await settle(t);
      expect(find.text('Chưa có ai'), findsOneWidget);
      offline = true;
      await t.tap(chip('👍'));
      await settle(t);
      expect(find.text('Chưa tải được danh sách'), findsOneWidget);
      offline = false;
      await t.tap(find.text('Thử lại'));
      await settle(t);
      expect(find.text('a người 0'), findsOneWidget);
      // Mất quyền khi đang tải thêm: danh sách cũ biến mất NGAY (không mờ dần)
      gone = true;
      await t.drag(find.byType(ListView).last, const Offset(0, -2000));
      for (var i = 0; i < 4; i++) {
        await t.pump(const Duration(milliseconds: 30));
      }
      expect(find.text('Không còn xem được'), findsOneWidget);
      expect(find.textContaining('a người'), findsNothing);
      expect(t.takeException(), isNull);
    });
  });

  // ─────────────────────────────────────────── Bình luận
  group('Bình luận', () {
    testWidgets('CM01 mở bảng ngay với skeleton, danh sách dài dựng theo vùng nhìn; gửi trùng Id với dữ liệu tải về chỉ hiện một lần; đếm đúng', (t) async {
      api.hold = true;
      api.handler = (m, p, q, b) {
        if (m == 'POST')
          return (
            status: 200,
            data: {
              ..._comment((b as Map)['id'] as String, author: 'me'),
              'content': b['content'],
            },
            code: null,
          );
        return (status: 200, data: [for (var i = 0; i < 300; i++) _comment('c$i')], code: null);
      };
      var post = _post(comments: 300);
      await t.pumpWidget(
        app(
          Scaffold(
            body: StatefulBuilder(
              builder: (c, set) => SingleChildScrollView(
                child: PostCard(post: post, onChanged: (p) => set(() => post = p), onDeleted: () {}),
              ),
            ),
          ),
        ),
      );
      await t.tap(find.byIcon(Icons.chat_bubble_outline_rounded).first);
      await t.pump();
      await t.pump(const Duration(milliseconds: 100));
      expect(find.byType(SkeletonList), findsOneWidget, reason: 'skeleton hiện ngay khi bảng đang trượt lên');
      await settle(t, 12);
      expect(find.byType(SkeletonList), findsOneWidget, reason: 'bảng mở ngay, skeleton trong khung cố định');
      final inputTop = t.getTopLeft(find.byKey(const ValueKey('commentInput')));

      api.release('GET /posts/p1/comments');
      await settle(t);
      expect(find.text('Bình luận c0'), findsOneWidget);
      expect(find.text('Bình luận c299'), findsNothing, reason: 'không dựng hết 300 dòng');
      expect(find.byType(ListTile).evaluate().length, lessThan(40));
      expect(t.getTopLeft(find.byKey(const ValueKey('commentInput'))), inputTop, reason: 'ô nhập đứng yên khi dữ liệu về');

      // Gửi 2 bình luận → số đếm +2 (không +1 hai lần từ cùng bản cũ)
      await t.enterText(find.byKey(const ValueKey('commentInput')), 'một');
      await t.tap(find.byTooltip('Gửi'));
      await settle(t);
      await t.enterText(find.byKey(const ValueKey('commentInput')), 'hai');
      await t.tap(find.byTooltip('Gửi'));
      await settle(t);
      expect(post['commentCount'], 302);
      await t.pumpWidget(const SizedBox());
    });

    testWidgets('CM02 gửi lỗi → Thử lại cùng Id, hiện đúng một lần, đếm +1; bàn phím mở không tràn, ô gửi vẫn bấm được', (t) async {
      var fail = true;
      final ids = <String>[];
      api.handler = (m, p, q, b) {
        if (m == 'POST') {
          ids.add((b as Map)['id'] as String);
          if (fail) return (status: 0, data: null, code: null);
          return (
            status: 200,
            data: {
              ..._comment(b['id'] as String, author: 'me'),
              'content': b['content'],
            },
            code: null,
          );
        }
        return (status: 200, data: [_comment('c0')], code: null);
      };
      var post = _post(comments: 1);
      await t.pumpWidget(
        app(
          Scaffold(
            body: StatefulBuilder(
              builder: (c, set) => SingleChildScrollView(
                child: PostCard(post: post, onChanged: (p) => set(() => post = p), onDeleted: () {}),
              ),
            ),
          ),
        ),
      );
      await t.tap(find.byIcon(Icons.chat_bubble_outline_rounded).first);
      await settle(t);
      await t.enterText(find.byKey(const ValueKey('commentInput')), 'mới');
      await t.tap(find.byTooltip('Gửi'));
      await settle(t);
      expect(find.text('Chưa gửi được'), findsOneWidget);
      fail = false;
      await t.tap(find.text('Thử lại'));
      await settle(t);
      expect(ids.length, 2);
      expect(ids.toSet().length, 1, reason: 'thử lại cùng Id → máy chủ không tạo trùng');
      expect(find.text('mới'), findsOneWidget);
      expect(find.text('Chưa gửi được'), findsNothing);
      expect(post['commentCount'], 2);

      // Bàn phím chiếm gần nửa màn hình → bảng co lại vừa chỗ trống, ô gửi vẫn thấy
      t.view.viewInsets = FakeViewPadding(bottom: t.view.physicalSize.height * 0.45);
      addTearDown(t.view.resetViewInsets);
      await settle(t, 5);
      expect(t.takeException(), isNull, reason: 'không tràn bố cục khi bàn phím mở');
      expect(find.byTooltip('Gửi').hitTestable(), findsOneWidget);
      await t.pumpWidget(const SizedBox());
    });
  });

  testWidgets('A11Y Giảm chuyển động + Midnight + chữ 200% trên màn 360dp: bảng Bình luận và Cảm xúc không tràn, chuyển ngay', (t) async {
    Motion.reducedSetting.value = true;
    addTearDown(() => Motion.reducedSetting.value = false);
    t.view.physicalSize = const Size(360 * 3, 640 * 3);
    t.view.devicePixelRatio = 3;
    addTearDown(t.view.reset);
    api.handler = (m, p, q, b) => p.endsWith('/comments')
        ? (status: 200, data: [for (var i = 0; i < 30; i++) _comment('c$i')], code: null)
        : (status: 200, data: {'items': _reactors('a', 5, 1), 'nextCursor': null}, code: null);
    final post = _post(comments: 30);
    await t.pumpWidget(
      ProviderScope(
        child: MaterialApp(
          theme: buildTheme(
            Brightness.dark,
            AppColors.seeds.first,
            style: const HomeStyle(preset: HomeStyle.midnight, scope: HomeStyle.scopeApp),
          ),
          builder: (c, child) => MediaQuery(
            data: MediaQuery.of(c).copyWith(textScaler: const TextScaler.linear(2)),
            child: child!,
          ),
          home: Scaffold(
            body: SingleChildScrollView(
              child: PostCard(post: post, onChanged: (_) {}, onDeleted: () {}),
            ),
          ),
        ),
      ),
    );
    await t.tap(find.byIcon(Icons.chat_bubble_outline_rounded).first);
    await settle(t, 8);
    expect(find.text('Bình luận c0'), findsOneWidget);
    expect(t.takeException(), isNull);
    t.view.viewInsets = const FakeViewPadding(bottom: 300 * 3);
    addTearDown(t.view.resetViewInsets);
    await settle(t, 4);
    expect(t.takeException(), isNull, reason: 'bàn phím + chữ lớn không tràn');
    expect(find.byTooltip('Gửi').hitTestable(), findsOneWidget);
    t.view.resetViewInsets();
    await t.binding.handlePopRoute();
    await settle(t, 6);

    await t.tap(find.textContaining('6').first); // hàng tổng cảm xúc
    await settle(t, 8);
    expect(find.text('a người 0'), findsOneWidget);
    final like = find.byWidgetPredicate((w) => w is ChoiceChip && (w.label as Text).data!.startsWith('👍'));
    await t.ensureVisible(like); // dải chip cuộn ngang khi chữ lớn
    await t.pump();
    await t.tap(like);
    await t.pump(const Duration(milliseconds: 200));
    await settle(t, 4);
    expect(t.widget<ChoiceChip>(like).selected, isTrue);
    expect(find.text('a người 0'), findsOneWidget);
    expect(t.takeException(), isNull);
    await t.pumpWidget(const SizedBox());
  });

  // ─────────────────────────────────────────── Trang bài
  group('Trang bài', () {
    Future<GoRouter> openRouter(WidgetTester t, {Widget? home}) async {
      final router = GoRouter(
        routes: [
          GoRoute(
            path: '/',
            builder: (_, _) =>
                home ??
                Scaffold(
                  body: ListView(
                    children: [
                      for (var i = 0; i < 6; i++)
                        PostCard(
                          post: _post(id: 'p$i'),
                          onChanged: (_) {},
                          onDeleted: () {},
                        ),
                    ],
                  ),
                ),
          ),
          GoRoute(
            path: '/post',
            builder: (_, s) {
              final x = s.extra as Map;
              return PostDetailPage(id: x['id'] as String, comments: x['comments'] == true, initial: (x['post'] as Map?)?.cast<String, dynamic>());
            },
          ),
        ],
      );
      await t.pumpWidget(
        ProviderScope(
          child: MaterialApp.router(theme: buildTheme(Brightness.light, AppColors.seeds.first), routerConfig: router),
        ),
      );
      await settle(t, 4);
      return router;
    }

    testWidgets('PD01 chạm nội dung bài trên bảng tin → trang bài hiện NGAY nội dung đang có; Back về đúng vị trí bảng tin', (t) async {
      api.hold = true;
      api.handler = (m, p, q, b) => (
        status: 200,
        data: {
          ..._post(id: p.split('/').last),
          'content': 'Nội dung đã làm mới',
        },
        code: null,
      );
      await openRouter(t);
      final list = find.byType(ListView).first;
      await t.drag(list, const Offset(0, -500));
      await settle(t, 4);
      final offset = t.state<ScrollableState>(find.byType(Scrollable).first).position.pixels;
      expect(offset, greaterThan(0));
      final target = find.text('Nội dung bài viết').hitTestable().first;
      await t.tap(target);
      await t.pump();
      await t.pump(const Duration(milliseconds: 100));
      expect(find.byType(PostDetailPage), findsOneWidget);
      await settle(t);
      expect(
        find.descendant(of: find.byType(PostDetailPage), matching: find.text('Nội dung bài viết')),
        findsOneWidget,
        reason: 'hiện bài sẵn có ngay lúc mở, không chờ tải',
      );
      final id = api.held.keys.firstWhere((k) => k.startsWith('GET /posts/p'));
      api.release(id);
      await settle(t);
      expect(
        find.descendant(of: find.byType(PostDetailPage), matching: find.text('Nội dung đã làm mới')),
        findsOneWidget,
        reason: 'làm mới ngầm',
      );

      await t.pageBack();
      await settle(t);
      expect(find.byType(PostDetailPage), findsNothing);
      expect(t.state<ScrollableState>(find.byType(Scrollable).first).position.pixels, offset, reason: 'Back giữ vị trí bảng tin');
    });

    testWidgets('PD02 chạm "Xem thêm" chỉ mở rộng, không mở trang bài', (t) async {
      final long = {..._post(), 'content': List.generate(30, (i) => 'Dòng $i').join('\n')};
      await t.pumpWidget(
        app(
          Scaffold(
            body: SingleChildScrollView(
              child: PostCard(post: long, onChanged: (_) {}, onDeleted: () {}),
            ),
          ),
        ),
      );
      await t.tap(find.text('Xem thêm'));
      await settle(t, 6);
      expect(find.text('Thu gọn'), findsOneWidget);
      expect(t.takeException(), isNull, reason: 'không điều hướng (không có GoRouter → sẽ lỗi nếu mở trang)');
    });

    testWidgets('PD03 từ thông báo bình luận: bảng mở đúng MỘT lần sau khi chuyển trang xong; làm mới không mở lại', (t) async {
      api.handler = (m, p, q, b) => p.endsWith('/comments') ? (status: 200, data: <Object>[], code: null) : (status: 200, data: _post(), code: null);
      final router = await openRouter(t, home: const Scaffold(body: Text('nhà')));
      router.push('/post', extra: {'id': 'p1', 'comments': true});
      await settle(t, 30);
      expect(find.text('Viết bình luận...'), findsOneWidget);
      // Đóng bảng, kéo làm mới → không mở lại
      await t.tapAt(const Offset(10, 10));
      await settle(t, 20);
      expect(find.text('Viết bình luận...'), findsNothing);
      await t.fling(find.byType(ListView).first, const Offset(0, 400), 1000);
      await settle(t, 40);
      expect(api.calls.where((c) => c == 'GET /posts/p1').length, 2, reason: 'đã làm mới');
      expect(find.text('Viết bình luận...'), findsNothing, reason: 'làm mới không mở lại bảng');
    });

    testWidgets('PD04 Back trước khi bài về → không mở bảng ở màn khác', (t) async {
      api.hold = true;
      api.handler = (m, p, q, b) => (status: 200, data: _post(), code: null);
      final router = await openRouter(t, home: const Scaffold(body: Text('nhà')));
      router.push('/post', extra: {'id': 'p1', 'comments': true});
      await settle(t, 4);
      router.pop();
      await settle(t, 20);
      api.release('GET /posts/p1');
      await settle(t, 20);
      expect(find.text('nhà'), findsOneWidget);
      expect(find.text('Viết bình luận...'), findsNothing);
      expect(t.takeException(), isNull);
    });
  });

  // ─────────────────────────────────────────── Avatar trong chat
  group('Avatar chat', () {
    Map<String, dynamic> conv({bool group = false, String? avatar}) => {
      'id': 'c1',
      'type': group ? 2 : 1,
      'name': group ? 'Nhóm vui' : null,
      'members': [_user('me', 'Tôi'), _user('u2', 'Bạn A', avatar: avatar), if (group) _user('u3', 'Bạn B')],
    };

    Future<void> openChat(WidgetTester t, Map<String, dynamic> c, {List<Map<String, dynamic>> messages = const []}) async {
      api.handler = (m, p, q, b) {
        if (p.contains('/messages')) return (status: 200, data: {'items': messages, 'nextCursor': null}, code: null);
        if (p.startsWith('/posts/user/')) return (status: 200, data: {'items': <Object>[], 'nextCursor': null}, code: null);
        if (p.startsWith('/friends/relation/'))
          return (status: 200, data: {'userId': p.split('/').last, 'relation': 'friend', 'friendshipId': 'f'}, code: null);
        return (status: 200, data: null, code: null);
      };
      final router = GoRouter(
        routes: [
          GoRoute(
            path: '/',
            builder: (_, _) => ChatRoomPage(conversation: c),
          ),
          GoRoute(
            path: '/profile',
            builder: (_, s) => ProfilePage(user: ((s.extra as Map)['user'] as Map).cast<String, dynamic>()),
          ),
        ],
      );
      await t.pumpWidget(
        ProviderScope(
          child: MaterialApp.router(theme: buildTheme(Brightness.light, AppColors.seeds.first), routerConfig: router),
        ),
      );
      await settle(t, 10);
    }

    Map<String, dynamic> msg(String id, String sender, String text) => {
      'id': id,
      'conversationId': 'c1',
      'senderId': sender,
      'type': 1,
      'content': text,
      'serverReceivedAt': '2026-12-06T03:00:0${id.substring(1)}Z',
    };

    testWidgets('AV01 chat riêng: header và avatar chat trống → hồ sơ; Back giữ phòng + nháp', (t) async {
      await openChat(t, conv(avatar: 'f-av'));
      await t.enterText(find.byType(TextField), 'nháp đang gõ');
      await t.pump(const Duration(milliseconds: 300));
      await t.tap(find.byKey(const ValueKey('emptyChatAvatar')));
      await settle(t);
      expect(find.byType(ProfilePage), findsOneWidget);
      expect(t.widget<ProfilePage>(find.byType(ProfilePage)).user['id'], 'u2');
      // Trên hồ sơ: chạm ảnh → trình xem đúng file đang hiển thị
      await t.tap(find.byKey(const ValueKey('profileAvatar')));
      await settle(t);
      expect(find.byType(MediaViewerPage), findsOneWidget);
      expect(t.widget<MediaViewerPage>(find.byType(MediaViewerPage)).ids, ['f-av']);
      await t.binding.handlePopRoute(); // nút Back hệ thống
      await settle(t);
      expect(find.byType(MediaViewerPage), findsNothing);
      await t.binding.handlePopRoute(); // nút Back hệ thống
      await settle(t);
      expect(find.byType(ChatRoomPage), findsOneWidget);
      expect(find.text('nháp đang gõ'), findsOneWidget, reason: 'giữ bản nháp khi quay lại');

      await t.tap(find.descendant(of: find.byType(AppBar), matching: find.text('Bạn A'))); // header
      await settle(t);
      expect(find.byType(ProfilePage), findsOneWidget);
      await t.pumpWidget(const SizedBox());
    });

    testWidgets('AV02 nhóm: avatar cạnh tin mở đúng người gửi; header nhóm vẫn mở thông tin nhóm', (t) async {
      await openChat(t, conv(group: true), messages: [msg('m2', 'u3', 'từ B'), msg('m1', 'u2', 'từ A')]);
      expect(find.byKey(const ValueKey('senderAvatar:u2')), findsOneWidget);
      await t.tap(find.byKey(const ValueKey('senderAvatar:u3')));
      await settle(t);
      expect(t.widget<ProfilePage>(find.byType(ProfilePage)).user['id'], 'u3');
      await t.pageBack();
      await settle(t);
      expect(find.byType(ProfilePage), findsNothing);
      // Nhấn giữ bong bóng vẫn ra thanh thao tác tin (avatar không giành cử chỉ) → Thêm → menu đầy đủ
      await t.longPress(find.text('từ A'));
      await settle(t);
      await t.tap(find.text('Thêm'));
      await settle(t);
      expect(find.text('Sao chép'), findsOneWidget);
      await t.pumpWidget(const SizedBox());
    });

    testWidgets('AV03 hồ sơ người không có ảnh / vừa gỡ ảnh (realtime) → chạm ảnh không mở trình xem', (t) async {
      await openChat(t, conv(avatar: 'f-av'));
      await t.tap(find.byKey(const ValueKey('emptyChatAvatar')));
      await settle(t);
      expect(find.byKey(const ValueKey('profileAvatar')), findsOneWidget);
      services.realtime.avatarUpdates['u2'] = null; // gỡ ảnh qua realtime
      services.realtime.notifyListeners();
      await settle(t, 4);
      expect(find.byKey(const ValueKey('profileAvatar')), findsNothing, reason: 'không còn ảnh → không là nút xem ảnh');
      await t.pumpWidget(const SizedBox());
    });
  });
}
