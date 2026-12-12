// Huy hiệu chuỗi đăng bài 🔥N cạnh tên:
// BS* kho theo lô (gộp 50ms, loại trùng, ≤100 ID/lô, cache 5 phút kể cả rỗng, thiếu ID = gỡ, phản hồi về muộn sau invalidate bị bỏ,
//     PostCreated → đọc lại tác giả, 404 / mất mạng, qua 0 giờ VN, đổi tài khoản, số của chính mình từ trạng thái đã xác nhận);
// BW* widget (ẩn khi 0, rút gọn 999+, ẩn khi quá hẹp, Semantics, PostCard không tăng dòng ở 320/360/390dp × chữ 1.0/1.3/2.0,
//     hàng chat giữ tim / giờ / số chưa đọc, nhóm không có huy hiệu);
// BE* đầu-cuối (bảng tin 50 bài / 8 tác giả → một lô; A đăng bài 11 → 12 khi B đang xem).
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
import 'package:lht_money/data/post_streak_badges.dart';
import 'package:lht_money/features/chat.dart';
import 'package:lht_money/features/post_streak_badge.dart';
import 'package:lht_money/features/social.dart';
import 'package:lht_money/providers.dart';

typedef _Reply = ({int status, Object? data});

class _Api implements HttpClientAdapter {
  final calls = <String>[];

  /// Thân các request huy hiệu (danh sách userIds từng lô).
  final badgeBatches = <List<String>>[];
  final days = <String, int>{};
  final held = <Completer<void>>[];
  bool holdBadges = false;
  int badgeStatus = 200;
  _Reply Function(String method, String path, Object? body)? other;

  @override
  Future<ResponseBody> fetch(RequestOptions o, Stream<Uint8List>? requestStream, Future<void>? cancelFuture) async {
    final path = o.uri.path.replaceFirst('/api/v1', '');
    calls.add('${o.method} $path');
    _Reply r;
    if (path == '/posts/streak/badges') {
      final body = (o.data is String ? jsonDecode(o.data as String) : o.data) as Map;
      final ids = (body['userIds'] as List).cast<String>();
      badgeBatches.add(ids);
      if (holdBadges) {
        final c = Completer<void>();
        held.add(c);
        await c.future;
      }
      if (badgeStatus == 0) throw DioException.connectionError(requestOptions: o, reason: 'offline');
      r = (
        status: badgeStatus,
        data: {
          'asOfVnDay': '2026-12-12',
          'items': [
            for (final id in ids)
              if ((days[id] ?? 0) > 0) {'userId': id, 'currentDays': days[id]},
          ],
        },
      );
    } else {
      r = other?.call(o.method, path, o.data) ?? (status: 200, data: null);
    }
    return ResponseBody.fromString(
      jsonEncode({
        'success': r.status == 200,
        'data': r.data,
        'error': r.status == 200 ? null : {'code': 'ERR', 'message': 'Lỗi ${r.status}'},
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

Map<String, dynamic> _user(String id, String name) => {'id': id, 'displayName': name, 'username': id};

Map<String, dynamic> _post(String id, String author, {String? name, String? feeling, List<String> tagged = const []}) => {
  'id': id,
  'author': _user(author, name ?? 'Người $author'),
  'content': 'Nội dung $id',
  'visibility': 1,
  'feeling': feeling,
  'photoFileIds': <String>[],
  'tagged': [for (final t in tagged) _user(t, t)],
  'reactionCount': 0,
  'commentCount': 0,
  'myReaction': null,
  'createdAt': DateTime.now().toUtc().toIso8601String(),
  'reactionBreakdown': <Object>[],
};

void main() {
  late _Api api;
  late LocalStore store;

  setUpAll(() async {
    await initializeDateFormatting('vi');
    final dir = await Directory.systemTemp.createTemp('lht_streak_badge');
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

  Future<void> settle(WidgetTester t, [int n = 10]) async {
    for (var i = 0; i < n; i++) {
      await t.pump(const Duration(milliseconds: 30));
    }
  }

  // ─────────────────────────────────────────── Kho theo lô
  group('Kho huy hiệu', () {
    late DateTime now;
    PostStreakBadges make([String user = 'me']) {
      now = DateTime.utc(2026, 12, 12, 3); // 10:00 giờ VN
      return PostStreakBadges(services.api, userId: user, clock: () => now, observeLifecycle: false);
    }

    testWidgets('BS01 gộp trong 50ms, loại trùng, một lô; còn hạn không hỏi lại; hết 5 phút hỏi lại', (t) async {
      final b = make();
      addTearDown(b.dispose);
      api.days.addAll({'a': 12, 'b': 3});
      b.want(['a', 'b', 'a', null, 'c']);
      b.want(['b', 'c']);
      await settle(t);
      expect(api.badgeBatches, [
        ['a', 'b', 'c'],
      ]);
      expect(b.daysOf('a'), 12);
      expect(b.daysOf('c'), isNull);
      b.want(['a', 'b', 'c']); // còn hạn, kể cả kết quả rỗng của c
      await settle(t);
      expect(api.badgeBatches, hasLength(1));
      now = now.add(PostStreakBadges.ttl);
      b.want(['c']);
      await settle(t);
      expect(api.badgeBatches.last, ['c']);
    });

    testWidgets('BS02 > 100 ID → chia lô ≤ 100', (t) async {
      final b = make();
      addTearDown(b.dispose);
      b.want([for (var i = 0; i < 230; i++) 'u$i']);
      await settle(t);
      expect(api.badgeBatches.map((x) => x.length).toList(), [100, 100, 30]);
    });

    testWidgets('BS03 thiếu ID trong kết quả thành công → gỡ số cũ; đổi số → chỉ báo khi khác', (t) async {
      final b = make();
      addTearDown(b.dispose);
      api.days['a'] = 5;
      b.want(['a']);
      await settle(t);
      expect(b.daysOf('a'), 5);
      api.days.remove('a');
      b.want(['a'], force: true);
      await settle(t);
      expect(b.daysOf('a'), isNull);
    });

    testWidgets('BS04 phản hồi về muộn sau invalidate bị bỏ qua, đọc lại lấy số mới', (t) async {
      final b = make();
      addTearDown(b.dispose);
      api.days['a'] = 11;
      api.holdBadges = true;
      b.want(['a']);
      await settle(t);
      expect(api.held, hasLength(1));
      // A đăng bài mới khi lô đầu đang bay → số cũ (11) không được ghi
      api.days['a'] = 12;
      b.invalidate('a');
      api.holdBadges = false;
      api.held.first.complete();
      await settle(t);
      expect(api.badgeBatches, hasLength(2));
      expect(b.daysOf('a'), 12);
    });

    testWidgets('BS05 máy chủ cũ 404 → ẩn, không hỏi lại tới hết hạn; mất mạng → giữ số còn hạn', (t) async {
      final b = make();
      addTearDown(b.dispose);
      api.days['a'] = 7;
      b.want(['a']);
      await settle(t);
      api.badgeStatus = 0;
      b.want(['a'], force: true);
      await settle(t, 20);
      expect(b.daysOf('a'), 7, reason: 'mất mạng: số vừa đọc còn hạn vẫn giữ');
      expect(t.takeException(), isNull);

      final c = make('me2');
      addTearDown(c.dispose);
      api.badgeStatus = 404;
      c.want(['a']);
      await settle(t);
      final sent = api.badgeBatches.length;
      c.want(['b']);
      await settle(t);
      expect(api.badgeBatches.length, sent, reason: 'không hỏi liên tục khi máy chủ chưa có API');
      expect(c.daysOf('a'), isNull);
    });

    testWidgets('BS06 qua 0 giờ VN → ẩn số hôm trước, hỏi lại các ID đang xem', (t) async {
      final b = make();
      addTearDown(b.dispose);
      api.days['a'] = 4;
      b.want(['a']);
      await settle(t);
      expect(b.daysOf('a'), 4);
      now = DateTime.utc(2026, 12, 12, 17); // 00:00 ngày 13 giờ VN
      api.days.remove('a');
      b.debugCheckDay();
      expect(b.daysOf('a'), isNull);
      await settle(t);
      expect(api.badgeBatches.last, ['a']);
    });

    testWidgets('BS07 số của chính mình lấy từ trạng thái đã xác nhận; lô cũ đang bay không ghi đè', (t) async {
      final b = make();
      addTearDown(b.dispose);
      api.days['me'] = 2;
      api.holdBadges = true;
      b.want(['me']);
      await settle(t);
      b.setSelf(3);
      expect(b.daysOf('me'), 3);
      api.held.first.complete();
      await settle(t);
      expect(b.daysOf('me'), 3);
      b.setSelf(0);
      expect(b.daysOf('me'), isNull);
    });

    testWidgets('BS08 phản hồi về sau khi đổi tài khoản (kho cũ đã huỷ) bị bỏ, không lỗi', (t) async {
      final b = make();
      api.days['a'] = 9;
      api.holdBadges = true;
      b.want(['a']);
      await settle(t);
      b.dispose();
      api.held.first.complete();
      await settle(t);
      expect(t.takeException(), isNull);
      expect(b.daysOf('a'), isNull);
    });
  });

  // ─────────────────────────────────────────── Widget
  Widget app(Widget child, {double width = 390, double scale = 1, Brightness brightness = Brightness.light, HomeStyle? style}) => ProviderScope(
    child: MaterialApp(
      theme: buildTheme(brightness, AppColors.seeds.first, style: style ?? HomeStyle.defaults),
      home: Builder(
        builder: (c) => MediaQuery(
          data: MediaQuery.of(c).copyWith(textScaler: TextScaler.linear(scale)),
          child: Scaffold(
            body: Align(
              alignment: Alignment.topLeft,
              child: SizedBox(
                width: width,
                child: SingleChildScrollView(child: child),
              ),
            ),
          ),
        ),
      ),
    ),
  );

  /// Các span con của dòng tiêu đề (Text.rich bọc thêm một TextSpan ngoài cùng).
  List<InlineSpan> headSpans(WidgetTester t) {
    final rich = t.widget<RichText>(find.descendant(of: find.byType(PostHeadline), matching: find.byType(RichText)).first);
    var span = rich.text as TextSpan;
    while (span.children != null && span.children!.length == 1 && span.children!.single is TextSpan && (span.children!.single as TextSpan).text == null) {
      span = span.children!.single as TextSpan;
    }
    return span.children!;
  }

  PostStreakBadges badges(WidgetTester t) => ProviderScope.containerOf(t.element(find.byType(Scaffold).first)).read(postStreakBadgesProvider);

  group('Widget', () {
    testWidgets('BW01 StreakName: 0 → đúng Text cũ; 12 → huy hiệu sát tên, đọc "Minh Anh, chuỗi đăng bài 12 ngày"', (t) async {
      final h = t.ensureSemantics();
      await t.pumpWidget(
        app(
          const StreakName(
            userId: 'a',
            name: 'Minh Anh',
            style: TextStyle(fontWeight: FontWeight.w700),
          ),
        ),
      );
      expect(find.byKey(const ValueKey('streakBadge:a')), findsNothing);
      badges(t).debugSet('a', 12);
      await t.pump();
      expect(find.byKey(const ValueKey('streakBadge:a')), findsOneWidget);
      expect(find.text('12'), findsOneWidget);
      expect(find.bySemanticsLabel('Minh Anh, chuỗi đăng bài 12 ngày'), findsOneWidget);
      final name = t.getRect(find.text('Minh Anh'));
      final badge = t.getRect(find.byKey(const ValueKey('streakBadge:a')));
      expect(badge.left - name.right, closeTo(4, 0.5), reason: 'cách tên 4dp');
      badges(t).debugSet('a', 0);
      await t.pump();
      expect(find.byKey(const ValueKey('streakBadge:a')), findsNothing);
      h.dispose();
    });

    testWidgets('BW02 0/1/9/10/99/100/999/1.024 ngày: số thật khi vừa, 999+ khi chật (Tooltip), ẩn khi quá hẹp', (t) async {
      final h = t.ensureSemantics();
      for (final d in [1, 9, 10, 99, 100, 999, 1024]) {
        await t.pumpWidget(app(const StreakName(userId: 'a', name: 'Minh Anh'), width: 300));
        badges(t).debugSet('a', d);
        await t.pump();
        expect(find.text('$d'), findsOneWidget, reason: '$d đủ chỗ → số thật');
      }
      // Tên dài + chỗ hẹp: bỏ nền trước, ưu tiên số thật; không đủ cho số thật → 999+ (nhấn giữ xem đủ số), tên vẫn ≥ 64dp.
      // (Font thử nghiệm: mọi ký tự rộng bằng nhau → dùng 10.240 ngày để số thật dài hơn "999+".)
      await t.pumpWidget(app(const StreakName(userId: 'a', name: 'Nguyễn Thị Minh Anh Rất Dài Tên'), width: 132));
      badges(t).debugSet('a', 10240);
      await t.pump();
      expect(find.text('999+'), findsOneWidget);
      expect(find.byType(Tooltip), findsOneWidget);
      expect(t.widget<Tooltip>(find.byType(Tooltip)).message, 'Chuỗi đăng bài 10.240 ngày');
      expect(t.getRect(find.byType(Text).first).width, greaterThanOrEqualTo(63));
      expect(find.bySemanticsLabel('Nguyễn Thị Minh Anh Rất Dài Tên, chuỗi đăng bài 10.240 ngày'), findsOneWidget);
      // Rộng hơn một chút → số thật dạng gọn
      await t.pumpWidget(app(const StreakName(userId: 'a', name: 'Nguyễn Thị Minh Anh Rất Dài Tên'), width: 150));
      await t.pump();
      expect(find.text('10240'), findsOneWidget);
      expect(find.byType(Tooltip), findsNothing);
      // Quá hẹp → ẩn cả huy hiệu và khoảng cách, vẫn đọc được số ngày
      await t.pumpWidget(app(const StreakName(userId: 'a', name: 'Nguyễn Thị Minh Anh'), width: 80));
      badges(t).debugSet('a', 1024);
      await t.pump();
      expect(find.byKey(const ValueKey('streakBadge:a')), findsNothing);
      expect(find.bySemanticsLabel('Nguyễn Thị Minh Anh, chuỗi đăng bài 1.024 ngày'), findsOneWidget);
      expect(t.takeException(), isNull);
      h.dispose();
    });

    testWidgets('BW03 PostCard: huy hiệu không làm tiêu đề tăng dòng ở 320/360/390dp × chữ 1.0/1.3/2.0, sáng/tối/Midnight', (t) async {
      final post = _post('p1', 'a', name: 'Nguyễn Thị Minh Anh', feeling: 'vui', tagged: ['Hà', 'Lan Phương', 'Trần Văn Bình']);
      double headH() => t.getSize(find.byType(PostHeadline)).height;
      for (final (b, style) in [(Brightness.light, null), (Brightness.dark, null), (Brightness.dark, const HomeStyle(preset: HomeStyle.midnight))]) {
        for (final w in [320.0, 360.0, 390.0]) {
          for (final s in [1.0, 1.3, 2.0]) {
            await t.pumpWidget(
              app(
                PostCard(post: post, onChanged: (_) {}, onDeleted: () {}),
                width: w,
                scale: s,
                brightness: b,
                style: style,
              ),
            );
            await t.pump();
            final off = headH();
            badges(t).debugSet('a', 1024);
            await t.pump();
            expect(headH(), off, reason: '$w dp × $s: không tăng dòng');
            expect(t.takeException(), isNull);
            // Chạm tên vẫn mở hồ sơ (recognizer giữ nguyên trên TextSpan tên)
            final nameSpan = headSpans(t).whereType<TextSpan>().firstWhere((x) => x.text == 'Nguyễn Thị Minh Anh');
            expect(nameSpan.recognizer, isNotNull);
          }
        }
      }
    });

    testWidgets('BW04 PostCard đủ chỗ: huy hiệu ngay sau tên, trước "đang cảm thấy"', (t) async {
      await t.pumpWidget(
        app(
          PostCard(
            post: _post('p1', 'a', name: 'Minh Anh', feeling: 'vui'),
            onChanged: (_) {},
            onDeleted: () {},
          ),
        ),
      );
      badges(t).debugSet('a', 12);
      await t.pump();
      expect(find.byKey(const ValueKey('streakBadge:a')), findsOneWidget);
      final kids = headSpans(t);
      expect((kids[0] as TextSpan).text, 'Minh Anh');
      expect(kids[1], isA<WidgetSpan>());
      expect((kids[2] as TextSpan).text, ' đang cảm thấy vui');
    });
  });

  // ─────────────────────────────────────────── Đầu-cuối
  group('Đầu-cuối', () {
    testWidgets('BE01 bảng tin 50 bài / 8 tác giả (cache lạnh) → một lô 8 ID; cuộn lại trong hạn không gọi lại', (t) async {
      final posts = [for (var i = 0; i < 50; i++) _post('p$i', 'u${i % 8}')];
      for (var i = 0; i < 8; i++) {
        api.days['u$i'] = i + 1;
      }
      api.other = (m, p, b) => p == '/posts/feed' ? (status: 200, data: {'items': posts, 'nextCursor': null}) : (status: 200, data: null);
      t.view.physicalSize = const Size(390 * 3, 844 * 3);
      t.view.devicePixelRatio = 3;
      addTearDown(t.view.reset);
      await t.pumpWidget(
        ProviderScope(
          child: MaterialApp(theme: buildTheme(Brightness.light, AppColors.seeds.first), home: const FeedPage()),
        ),
      );
      await settle(t, 20);
      final batches = api.badgeBatches.where((x) => !(x.length == 1 && x.single == 'me')).toList();
      expect(batches, hasLength(1));
      expect(batches.single.toSet(), {for (var i = 0; i < 8; i++) 'u$i'});
      expect(find.byKey(const ValueKey('streakBadge:u0')), findsWidgets);
      await t.drag(find.byType(Scrollable).first, const Offset(0, -3000));
      await settle(t);
      await t.drag(find.byType(Scrollable).first, const Offset(0, 3000));
      await settle(t);
      expect(api.badgeBatches.where((x) => !(x.length == 1 && x.single == 'me')), hasLength(1));
      expect(t.takeException(), isNull);
    });

    testWidgets('BE02 A 11 → 12 ngày khi B đang xem: PostCreated → đọc lại A, bài cũ và bài mới cùng hiện 12', (t) async {
      api.days['a'] = 11;
      api.other = (m, p, b) => p == '/posts/feed'
          ? (
              status: 200,
              data: {
                'items': [_post('old', 'a', name: 'Minh Anh')],
                'nextCursor': null,
              },
            )
          : (status: 200, data: null);
      await t.pumpWidget(
        ProviderScope(
          child: MaterialApp(theme: buildTheme(Brightness.light, AppColors.seeds.first), home: const FeedPage()),
        ),
      );
      await settle(t, 20);
      expect(find.text('11'), findsOneWidget);
      api.days['a'] = 12; // máy chủ đã tính lại chuỗi trước khi phát PostCreated
      services.realtime.debugEmit('PostCreated', _post('new', 'a', name: 'Minh Anh'));
      await settle(t, 20);
      expect(find.text('12'), findsNWidgets(2));
      expect(find.text('11'), findsNothing);
    });

    testWidgets('BE03 danh sách chat: chỉ phòng riêng có huy hiệu; tim, giờ, số chưa đọc vẫn hiện ở 320dp × chữ 2.0', (t) async {
      services.session.updateUser({'id': 'me', 'displayName': 'Tôi'});
      api.days.addAll({'a': 12, 'g1': 30, 'g2': 40});
      final at = DateTime.now().toUtc().toIso8601String();
      api.other = (m, p, b) {
        if (p == '/conversations') {
          return (
            status: 200,
            data: [
              {
                'id': 'c1',
                'type': 1,
                'members': [_user('me', 'Tôi'), _user('a', 'Nguyễn Thị Minh Anh Tên Rất Dài')],
                'lastMessage': {'id': 'm1', 'senderId': 'a', 'content': 'Chào bạn', 'type': 1, 'createdAt': at},
                'lastMessageAt': at,
                'unreadCount': 3,
              },
              {
                'id': 'c2',
                'type': 2,
                'name': 'Nhóm bạn',
                'members': [_user('me', 'Tôi'), _user('g1', 'G1'), _user('g2', 'G2')],
                'lastMessage': null,
                'lastMessageAt': at,
                'unreadCount': 0,
              },
            ],
          );
        }
        if (p == '/friends') return (status: 200, data: <Object>[]);
        return (status: 200, data: null);
      };
      for (final (w, s) in [(390.0, 1.0), (320.0, 2.0)]) {
        t.view.physicalSize = Size(w * 3, 844 * 3);
        t.view.devicePixelRatio = 3;
        addTearDown(t.view.reset);
        await t.pumpWidget(
          ProviderScope(
            child: MaterialApp(
              theme: buildTheme(Brightness.light, AppColors.seeds.first),
              home: Builder(
                builder: (c) => MediaQuery(
                  data: MediaQuery.of(c).copyWith(textScaler: TextScaler.linear(s)),
                  child: const ChatListPage(),
                ),
              ),
            ),
          ),
        );
        await settle(t, 20);
        expect(t.takeException(), isNull, reason: '$w × $s');
        expect(api.badgeBatches.expand((x) => x), isNot(contains('g1')), reason: 'nhóm không hỏi huy hiệu');
        expect(find.byKey(const ValueKey('streakBadge:g1')), findsNothing);
        expect(find.text('3'), findsOneWidget, reason: 'số chưa đọc');
        if (w == 390) expect(find.byKey(const ValueKey('streakBadge:a')), findsOneWidget);
        expect(find.bySemanticsLabel(RegExp('chuỗi đăng bài 12 ngày')), findsOneWidget);
      }
    });
  });
}
