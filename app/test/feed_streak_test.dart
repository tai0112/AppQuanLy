// PostCard (nút Bình luận kèm số, menu ⋯ theo bài của mình / người khác, xác nhận xoá / chặn) và thẻ Chuỗi đăng bài
// (ẩn khi máy chủ cũ, khôi phục qua xác nhận, cập nhật ngay theo phản hồi API).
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
import 'package:lht_money/data/local_store.dart';
import 'package:lht_money/features/post_streak_ui.dart';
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

Map<String, dynamic> _user(String id, String name) => {'id': id, 'displayName': name, 'username': id};

Map<String, dynamic> _post({String id = 'p1', String author = 'u2', int comments = 0, int reactions = 0}) => {
  'id': id,
  'author': _user(author, author == 'me' ? 'Tôi' : 'Bạn A'),
  'content': 'Nội dung bài viết',
  'visibility': 1,
  'photoFileIds': <String>[],
  'tagged': <Object>[],
  'reactionCount': reactions,
  'commentCount': comments,
  'myReaction': null,
  'createdAt': DateTime.now().toUtc().toIso8601String(),
  'reactionBreakdown': [
    if (reactions > 0) {'kind': 1, 'count': reactions},
  ],
};

Map<String, dynamic> _streak({int current = 2, bool postedToday = true, String? missed, int left = 5, List<Map<String, dynamic>> recoveries = const []}) => {
  'currentDays': current,
  'longestDays': current,
  'lastPostDay': '2026-12-12',
  'postDays': current,
  'postedToday': postedToday,
  'today': '2026-12-12',
  'recoveriesUsedThisMonth': 5 - left,
  'recoveriesLeft': left,
  'monthlyRecoveries': 5,
  'recoverableMissedDay': missed,
  'recoverDeadline': missed == null ? null : '2026-12-12T16:59:59Z',
  'recoveries': recoveries,
};

void main() {
  late _Api api;
  late LocalStore store;

  setUpAll(() async {
    await initializeDateFormatting('vi');
    final dir = await Directory.systemTemp.createTemp('lht_feed_streak');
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

  Widget app(Widget home, {double width = 390}) => ProviderScope(
    child: MaterialApp(
      theme: buildTheme(Brightness.light, AppColors.seeds.first),
      home: Scaffold(
        body: Center(
          child: SizedBox(
            width: width,
            child: SingleChildScrollView(child: home),
          ),
        ),
      ),
    ),
  );

  group('PostCard', () {
    testWidgets('PC01 số bình luận nằm trong nút: 0 → chỉ nhãn, N → "Bình luận · N"; không có hàng cảm xúc khi 0', (t) async {
      var post = _post();
      await t.pumpWidget(
        app(
          StatefulBuilder(
            builder: (c, set) => PostCard(post: post, onChanged: (p) => set(() => post = p), onDeleted: () {}),
          ),
        ),
      );
      await settle(t);
      expect(find.text('Bình luận'), findsOneWidget);
      expect(find.textContaining('Bình luận ·'), findsNothing);
      expect(find.textContaining('bình luận'), findsNothing, reason: 'không còn dòng đếm riêng');
      await t.pumpWidget(app(PostCard(key: const ValueKey('b'), post: _post(comments: 3), onChanged: (_) {}, onDeleted: () {})));
      await settle(t);
      expect(find.text('Bình luận · 3'), findsOneWidget);
      expect(t.takeException(), isNull);
    });

    testWidgets('PC02 menu ⋯ bài người khác: Báo cáo / Chặn người này; chặn cần xác nhận', (t) async {
      await t.pumpWidget(app(PostCard(post: _post(), onChanged: (_) {}, onDeleted: () {})));
      await settle(t);
      await t.tap(find.byKey(const ValueKey('postMenu:p1')));
      await settle(t);
      expect(find.text('Báo cáo'), findsOneWidget);
      expect(find.text('Chặn người này'), findsOneWidget);
      expect(find.text('Sửa bài'), findsNothing);
      expect(find.text('Xoá bài'), findsNothing);
      await t.tap(find.text('Chặn người này'));
      await settle(t);
      expect(find.byType(AlertDialog), findsOneWidget, reason: 'xác nhận trước khi chặn');
      await t.tap(find.text('Huỷ'));
      await settle(t);
      expect(api.calls.where((c) => c.contains('block')), isEmpty);
    });

    testWidgets('PC03 menu ⋯ bài của mình: Sửa bài / Xoá bài; huỷ xác nhận → không xoá, đồng ý → gọi DELETE', (t) async {
      var deleted = 0;
      await t.pumpWidget(
        app(
          PostCard(
            post: _post(author: 'me'),
            onChanged: (_) {},
            onDeleted: () => deleted++,
          ),
        ),
      );
      await settle(t);
      await t.tap(find.byKey(const ValueKey('postMenu:p1')));
      await settle(t);
      expect(find.text('Sửa bài'), findsOneWidget);
      expect(find.text('Xoá bài'), findsOneWidget);
      expect(find.text('Báo cáo'), findsNothing);
      await t.tap(find.text('Xoá bài'));
      await settle(t);
      expect(find.byType(AlertDialog), findsOneWidget);
      await t.tap(find.text('Huỷ'));
      await settle(t);
      expect(api.calls.where((c) => c.startsWith('DELETE')), isEmpty);
      expect(deleted, 0);

      await t.tap(find.byKey(const ValueKey('postMenu:p1')));
      await settle(t);
      await t.tap(find.text('Xoá bài'));
      await settle(t);
      await t.tap(find.descendant(of: find.byType(AlertDialog), matching: find.byType(FilledButton)));
      await settle(t);
      expect(api.calls, contains('DELETE /posts/p1'));
      expect(deleted, 1);
    });

    testWidgets('PC04 màn hẹp 320dp, chữ 1.5: thẻ bài không tràn', (t) async {
      await t.pumpWidget(
        MediaQuery(
          data: const MediaQueryData(textScaler: TextScaler.linear(1.5), size: Size(320, 800)),
          child: app(PostCard(post: _post(comments: 12, reactions: 4), onChanged: (_) {}, onDeleted: () {}), width: 320),
        ),
      );
      await settle(t);
      expect(t.takeException(), isNull);
    });
  });

  group('Chuỗi đăng bài', () {
    testWidgets('SU01 máy chủ cũ chưa có API → thẻ ẩn, không lỗi', (t) async {
      api.handler = (m, p, q, b) => (status: 404, data: null, code: 'NOT_FOUND');
      await t.pumpWidget(app(const PostStreakCard()));
      await settle(t);
      expect(find.byKey(const ValueKey('postStreakCard')), findsNothing);
      expect(t.takeException(), isNull);
    });

    testWidgets('SU02 hiện số ngày; bỏ lỡ 1 ngày → khôi phục qua xác nhận, một requestId, cập nhật ngay từ phản hồi', (t) async {
      final bodies = <Object?>[];
      api.handler = (m, p, q, b) {
        if (p == '/posts/streak') return (status: 200, data: _streak(current: 1, missed: '2026-12-11'), code: null);
        if (p == '/posts/streak/recover') {
          bodies.add(b);
          return (
            status: 200,
            data: _streak(
              current: 3,
              left: 4,
              recoveries: [
                {'missedDay': '2026-12-11', 'claimDay': '2026-12-12', 'monthKey': 202612},
              ],
            ),
            code: null,
          );
        }
        return (status: 200, data: null, code: null);
      };
      await t.pumpWidget(app(const PostStreakCard()));
      await settle(t);
      expect(find.text('1 ngày đăng liên tiếp'), findsOneWidget);
      expect(find.textContaining('có thể khôi phục'), findsOneWidget);
      await t.tap(find.byKey(const ValueKey('postStreakCard')));
      await settle(t);
      expect(find.byKey(const ValueKey('recoverStreak')), findsOneWidget);
      await t.tap(find.byKey(const ValueKey('recoverStreak')));
      await settle(t);
      expect(find.text('Khôi phục chuỗi?'), findsOneWidget);
      await t.tap(find.descendant(of: find.byType(AlertDialog), matching: find.byType(FilledButton)));
      await settle(t);
      expect(bodies, hasLength(1));
      final body = (bodies.single is String ? jsonDecode(bodies.single! as String) : bodies.single) as Map;
      expect(body['missedDay'], '2026-12-11');
      expect(body['requestId'], isNotEmpty);
      expect(find.text('3 ngày đăng liên tiếp'), findsOneWidget, reason: 'cập nhật ngay theo phản hồi API');
      expect(find.byKey(const ValueKey('recoverStreak')), findsNothing);
      expect(t.takeException(), isNull);
    });
  });
}
