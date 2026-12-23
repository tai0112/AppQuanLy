// V5 — Bảng tin/cảm xúc (F05, F08–F11, F17, F22), đăng bài & bản nháp (P02, P06, P07), vị trí opt-in (P08–P15), bạn bè (FB02, FB04, FB05, FB16).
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
import 'package:lht_money/data/api.dart';
import 'package:lht_money/data/local_store.dart';
import 'package:lht_money/data/post_draft.dart';
import 'package:lht_money/data/post_location.dart';
import 'package:lht_money/data/reactions.dart';
import 'package:lht_money/features/reactions_ui.dart';
import 'package:lht_money/features/relationship_action.dart';
import 'package:lht_money/features/social.dart';
import 'package:lht_money/providers.dart';

/// Máy chủ giả: ghi lại request, trả dữ liệu theo đường dẫn.
class _Api implements HttpClientAdapter {
  final calls = <String>[];
  final bodies = <String, Object?>{};
  String relation = 'none';
  int postStatus = 200;
  Completer<void>? gate;

  @override
  Future<ResponseBody> fetch(RequestOptions o, Stream<Uint8List>? requestStream, Future<void>? cancelFuture) async {
    final path = o.uri.path.replaceFirst('/api/v1', '');
    calls.add('${o.method} $path');
    bodies['${o.method} $path'] = o.data;
    if (gate != null && o.method != 'GET') await gate!.future;
    Object? data;
    var status = 200;
    if (path == '/friends' || path == '/friends/requests') {
      data = <Object>[];
    } else if (o.method == 'PUT' && path.startsWith('/posts/')) {
      status = postStatus;
      // Máy chủ trả bài sau khi sửa (giữ cảm xúc / tác giả của bài gốc).
      final b = (o.data as Map).cast<String, dynamic>();
      data = {
        ..._post(),
        'author': {'id': 'me', 'displayName': 'Tôi', 'username': 'me'},
        'content': b['content'],
        'photoFileIds': b['photoFileIds'],
        'location': b['location'],
      };
    } else if (path.startsWith('/friends/relation/')) {
      data = {'userId': path.split('/').last, 'relation': relation, 'friendshipId': relation == 'none' ? null : 'f1'};
    } else {
      data = true;
    }
    if (path == '/friends/requests' && o.method == 'POST') {
      status = postStatus;
      if (status == 200) relation = 'outgoing';
      data = 'f1';
    }
    return ResponseBody.fromString(
      jsonEncode({
        'success': status == 200,
        'data': data,
        'error': status == 200
            ? null
            : {'code': 'FORBIDDEN', 'message': o.method == 'PUT' ? 'Bạn không có quyền sửa bài này' : 'Không thể gửi lời mời kết bạn cho người này'},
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

/// Bộ lấy vị trí giả: đếm số lần gọi, trả kết quả khi test cho phép.
class _Locator implements PlaceLocator {
  _Locator({this.perm = LocPerm.granted, this.result = const PlaceResult(['Phường Bến Nghé, Quận 1', 'Quận 1, TP Hồ Chí Minh'])});
  LocPerm perm;
  PlaceResult result;
  int statusCalls = 0, requestCalls = 0, lookupCalls = 0;
  Completer<void>? gate;

  @override
  Future<LocPerm> status() async {
    statusCalls++;
    return perm;
  }

  @override
  Future<LocPerm> request() async {
    requestCalls++;
    return perm = LocPerm.granted;
  }

  @override
  Future<PlaceResult> lookup({Duration timeout = const Duration(seconds: 10)}) async {
    lookupCalls++;
    if (gate != null) await gate!.future;
    return result;
  }

  @override
  Future<void> openSettings() async {}
}

Map<String, dynamic> _post({int count = 0, int? mine, List<Map<String, int>>? breakdown}) => {
  'id': 'p1',
  'author': {'id': 'u2', 'displayName': 'Bạn A', 'username': 'a'},
  'content': 'Xin chào',
  'visibility': 1,
  'photoFileIds': <String>[],
  'tagged': <Object>[],
  'reactionCount': count,
  'commentCount': 0,
  'myReaction': mine,
  'createdAt': DateTime.now().toUtc().toIso8601String(),
  'reactionBreakdown': ?breakdown,
};

void main() {
  // ============================================================ Kho cảm xúc (logic thuần)
  group('ReactionStore', () {
    test('F02/F03/F04 lạc quan: thêm +1 đúng loại, đổi loại giữ tổng, bỏ -1 không âm', () {
      final s = ReactionStore((id, k) => Completer<Map<String, dynamic>>().future);
      final p = _post(
        count: 3,
        breakdown: [
          {'kind': 2, 'count': 3},
        ],
      );
      s.seedAll([p]);
      s.set('p1', 1);
      expect(s.view(p), const ReactionView(mine: 1, total: 4, breakdown: {2: 3, 1: 1}, pending: true));
      s.set('p1', 2);
      expect(s.view(p).total, 4);
      expect(s.view(p).breakdown, {2: 4});
      s.set('p1', null);
      expect(s.view(p).total, 3);
      expect(s.view(p).mine, isNull);
    });

    test('F05/F09 bấm liên tục: chỉ gửi lựa chọn cuối sau khi request trước xong; response cũ không ghi đè lựa chọn mới', () async {
      final sent = <int?>[];
      final waits = <Completer<Map<String, dynamic>>>[];
      final s = ReactionStore((id, k) {
        sent.add(k);
        final c = Completer<Map<String, dynamic>>();
        waits.add(c);
        return c.future;
      });
      final p = _post();
      s.seedAll([p]);
      for (final k in [1, 2, 3, 4, 5, 6]) {
        unawaited(s.set('p1', k));
      }
      expect(sent, [1], reason: 'một request mỗi lúc');
      expect(s.view(p).mine, 6);
      // Response của lựa chọn đầu về: không làm giao diện nhảy về 1
      waits[0].complete(
        _post(
          count: 1,
          mine: 1,
          breakdown: [
            {'kind': 1, 'count': 1},
          ],
        ),
      );
      await Future<void>.delayed(Duration.zero);
      expect(s.view(p).mine, 6);
      expect(sent, [1, 6], reason: 'gộp các lần bấm giữa chừng, chỉ gửi lựa chọn cuối');
      waits[1].complete(
        _post(
          count: 1,
          mine: 6,
          breakdown: [
            {'kind': 6, 'count': 1},
          ],
        ),
      );
      await Future<void>.delayed(Duration.zero);
      expect(s.view(p), const ReactionView(mine: 6, total: 1, breakdown: {6: 1}));
      expect(s.isPending('p1'), isFalse);
    });

    test('F08 lỗi: hoàn tác chính xác về trạng thái máy chủ, Future báo lỗi', () async {
      final s = ReactionStore((id, k) async => throw ApiException('Lỗi mạng'));
      final p = _post(
        count: 2,
        mine: 2,
        breakdown: [
          {'kind': 2, 'count': 2},
        ],
      );
      s.seedAll([p]);
      final f = s.set('p1', 5);
      expect(s.view(p).mine, 5);
      await expectLater(f, throwsA(isA<ApiException>()));
      expect(s.view(p), const ReactionView(mine: 2, total: 2, breakdown: {2: 2}));
    });

    test('F11 realtime người khác: cập nhật thống kê, KHÔNG đổi cảm xúc của mình', () {
      final s = ReactionStore((id, k) => Completer<Map<String, dynamic>>().future);
      final p = _post(
        count: 1,
        mine: 1,
        breakdown: [
          {'kind': 1, 'count': 1},
        ],
      );
      s.seedAll([p]);
      s.applyRealtime({
        'postId': 'p1',
        'reactionCount': 2,
        'reactionBreakdown': [
          {'kind': 1, 'count': 1},
          {'kind': 3, 'count': 1},
        ],
      });
      expect(s.view(p), const ReactionView(mine: 1, total: 2, breakdown: {1: 1, 3: 1}));
    });

    test('F17/F22 máy chủ cũ không có thống kê → không đoán loại; 0 cảm xúc → không có top', () {
      expect(ReactionView.fromPost(_post(count: 5, mine: 2)).breakdown, isNull);
      expect(ReactionView.fromPost(_post(count: 5, mine: 2)).top(), isEmpty);
      expect(ReactionView.fromPost(_post(breakdown: [])).top(), isEmpty);
    });
  });

  // ============================================================ Widget
  late _Api api;
  late LocalStore store;
  setUpAll(() => initializeDateFormatting('vi'));
  setUp(() async {
    final dir = await Directory.systemTemp.createTemp('lht_v5_social');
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
    store.setMeta('lastUserId', 'me');
    for (final o in ['me', 'B']) {
      store.setMeta('postDraft.$o', null);
      store.setMeta('postAutoLocation.$o', null);
    }
    api = _Api();
    services.api.testAdapter = api;
  });

  Widget host(Widget child, {List overrides = const []}) => ProviderScope(
    overrides: [...overrides],
    child: MaterialApp(
      theme: buildTheme(Brightness.light, AppColors.seeds.first),
      home: Scaffold(body: child),
    ),
  );

  Future<void> settle(WidgetTester t) async {
    for (var i = 0; i < 15; i++) {
      await t.pump(const Duration(milliseconds: 50));
    }
  }

  testWidgets('F08/F10 PostCard: chạm Thích cập nhật ngay; lỗi → hoàn tác + báo lỗi', (t) async {
    final gate = Completer<Map<String, dynamic>>();
    final rs = ReactionStore((id, k) => gate.future);
    final p = _post(
      count: 2,
      breakdown: [
        {'kind': 2, 'count': 2},
      ],
    );
    await t.pumpWidget(
      host(
        SingleChildScrollView(
          child: PostCard(post: p, onChanged: (_) {}, onDeleted: () {}),
        ),
        overrides: [reactionStoreProvider.overrideWith((ref) => rs)],
      ),
    );
    expect(find.text('2'), findsOneWidget);
    await t.tap(find.text('Thích'));
    await t.pump();
    expect(find.text('3'), findsOneWidget, reason: 'lạc quan +1');
    gate.completeError(ApiException('Mất kết nối'));
    await settle(t);
    expect(find.text('2'), findsOneWidget, reason: 'hoàn tác');
    expect(find.text('Mất kết nối'), findsOneWidget);
  });

  Future<void> openComposer(WidgetTester t, {List overrides = const []}) async {
    await t.pumpWidget(
      ProviderScope(
        overrides: [...overrides],
        child: MaterialApp(
          theme: buildTheme(Brightness.light, AppColors.seeds.first),
          home: Builder(
            builder: (c) => Scaffold(
              body: Center(
                child: TextButton(
                  onPressed: () => Navigator.of(c).push(MaterialPageRoute<void>(builder: (_) => const ComposePostPage())),
                  child: const Text('mở'),
                ),
              ),
            ),
          ),
        ),
      ),
    );
    await t.tap(find.text('mở'));
    await settle(t);
  }

  testWidgets('P02 rỗng → nút Đăng không gửi gì', (t) async {
    await openComposer(t);
    await t.tap(find.byKey(const ValueKey('compose-submit')));
    await settle(t);
    expect(store.outbox(), isEmpty);
    expect(find.byType(ComposePostPage), findsOneWidget);
  });

  testWidgets('P06/P07 thoát → hỏi, lưu nháp; mở lại khôi phục; tài khoản khác không thấy', (t) async {
    await openComposer(t);
    await t.enterText(find.byType(TextField).first, 'Bản nháp của tôi');
    await t.pump();
    await t.tap(find.text('Hủy'));
    await settle(t);
    expect(find.text('Lưu bản nháp'), findsOneWidget);
    await t.tap(find.text('Lưu bản nháp'));
    await settle(t);
    expect(find.byType(ComposePostPage), findsNothing);
    expect(PostDrafts.load(store, 'me')?.content, 'Bản nháp của tôi');
    expect(PostDrafts.load(store, 'B'), isNull);

    await t.tap(find.text('mở'));
    await settle(t);
    expect(find.text('Bản nháp của tôi'), findsOneWidget);
    expect(find.text('Đã khôi phục bản nháp'), findsOneWidget);

    // Đăng: một bài trong hàng đợi, bản nháp còn giữ tới khi máy chủ nhận (để khôi phục nếu bị từ chối)
    await t.tap(find.byKey(const ValueKey('compose-submit')));
    await settle(t);
    final out = store.outbox().where((o) => o.kind == 'post').toList();
    expect(out, hasLength(1));
    expect(out.single.payload['content'], 'Bản nháp của tôi');
    expect(PostDrafts.load(store, 'me')?.pendingId, out.single.id);
    PostDrafts.onSent(store, out.single.id);
    expect(PostDrafts.load(store, 'me'), isNull);
  });

  testWidgets('P03 máy chủ từ chối bài → mở lại thấy nội dung + thứ tự ảnh để sửa', (t) async {
    PostDrafts.save(store, 'me', const PostDraft(content: 'Lỗi rồi', visibility: 2, location: 'Quận 1').withPending('gone'));
    await openComposer(t);
    expect(find.text('Lỗi rồi'), findsOneWidget);
    expect(find.textContaining('chưa đăng được'), findsOneWidget);
    expect(PostDrafts.load(store, 'me')?.pendingId, isNull);
  });

  testWidgets('P08 mặc định TẮT tự lấy vị trí → không gọi GPS / không xin quyền', (t) async {
    final loc = _Locator();
    await openComposer(t, overrides: [placeLocatorProvider.overrideWithValue(loc)]);
    expect(PostLocationPrefs.autoSuggest(store, 'me'), isFalse);
    expect(loc.statusCalls + loc.requestCalls + loc.lookupCalls, 0);
  });

  testWidgets('P09/P14 bật + có quyền → chỉ GỢI Ý, không tự điền; chữ người dùng nhập giữ nguyên', (t) async {
    PostLocationPrefs.setAutoSuggest(store, 'me', true);
    final loc = _Locator()..gate = Completer<void>();
    await openComposer(t, overrides: [placeLocatorProvider.overrideWithValue(loc)]);
    expect(loc.lookupCalls, 1);
    expect(loc.requestCalls, 0, reason: 'không tự xin quyền');
    await t.tap(find.text('Địa điểm'));
    await settle(t);
    await t.enterText(find.byKey(const ValueKey('compose-place')), 'Nhà bà ngoại');
    loc.gate!.complete();
    await settle(t);
    expect(find.text('Nhà bà ngoại'), findsWidgets);
    expect(find.text('Phường Bến Nghé, Quận 1'), findsOneWidget, reason: 'hiện như gợi ý');
    expect(t.widget<TextField>(find.byKey(const ValueKey('compose-place'))).controller!.text, 'Nhà bà ngoại');
    await t.ensureVisible(find.text('Phường Bến Nghé, Quận 1'));
    await t.pump();
    await t.tap(find.text('Phường Bến Nghé, Quận 1'));
    await settle(t);
    expect(
      t.widget<TextField>(find.byKey(const ValueKey('compose-place'))).controller!.text,
      'Phường Bến Nghé, Quận 1',
      reason: 'chỉ vào bài khi người dùng chọn',
    );
  });

  testWidgets('P10/P11 chưa có quyền + tự động → chỉ giải thích; bấm Cho phép mới xin quyền', (t) async {
    PostLocationPrefs.setAutoSuggest(store, 'me', true);
    final loc = _Locator(perm: LocPerm.denied);
    await openComposer(t, overrides: [placeLocatorProvider.overrideWithValue(loc)]);
    expect(loc.requestCalls, 0);
    expect(find.text('Cho phép'), findsOneWidget);
    await t.tap(find.text('Cho phép'));
    await settle(t);
    expect(loc.requestCalls, 1);
    expect(loc.lookupCalls, 1);
  });

  testWidgets('P13/P15 tra tên lỗi → không đưa toạ độ; xoá địa điểm lúc đang lấy → không tự điền lại', (t) async {
    final loc = _Locator(result: const PlaceResult.fail(PlaceFailure.noName))..gate = Completer<void>();
    await openComposer(t, overrides: [placeLocatorProvider.overrideWithValue(loc)]);
    await t.tap(find.text('Địa điểm'));
    await settle(t);
    await t.tap(find.text('Lấy vị trí hiện tại'));
    await t.pump();
    await t.enterText(find.byKey(const ValueKey('compose-place')), 'x');
    await t.pump();
    // Ô địa điểm có thêm bộ đếm ký tự (P0.4) → cuộn cho nút xoá vào vùng nhìn thấy trước khi bấm
    await t.ensureVisible(find.byTooltip('Xoá địa điểm').first);
    await t.pump();
    await t.tap(find.byTooltip('Xoá địa điểm').first);
    loc.gate!.complete();
    await settle(t);
    final field = t.widget<TextField>(find.byKey(const ValueKey('compose-place')));
    expect(field.controller!.text, isEmpty);
    expect(find.textContaining(RegExp(r'\d+\.\d+, \d+\.\d+')), findsNothing);
  });

  testWidgets('FB04/FB05 Kết bạn: bấm liên tục chỉ gửi một lần, hiện Đã gửi sau khi máy chủ xác nhận', (t) async {
    api.gate = Completer<void>();
    await t.pumpWidget(host(const RelationshipAction(user: {'id': 'u9', 'displayName': 'Bạn B', 'username': 'b'}, initial: 'none')));
    await t.pump();
    await t.tap(find.text('Kết bạn'));
    await t.pump();
    await t.tap(find.byType(FilledButton), warnIfMissed: false);
    await t.pump();
    expect(find.text('Đã gửi'), findsNothing, reason: 'chưa báo thành công khi máy chủ chưa xác nhận');
    api.gate!.complete();
    await settle(t);
    expect(api.calls.where((c) => c == 'POST /friends/requests'), hasLength(1));
    expect(find.text('Đã gửi'), findsOneWidget);
  });

  testWidgets('FB16/FB21 lỗi → báo lỗi, trạng thái lấy lại từ máy chủ (không giả thành công)', (t) async {
    api.postStatus = 403;
    await t.pumpWidget(host(const RelationshipAction(user: {'id': 'u9', 'displayName': 'Bạn B', 'username': 'b'}, initial: 'none')));
    await t.pump();
    await t.tap(find.text('Kết bạn'));
    await settle(t);
    expect(find.text('Kết bạn'), findsOneWidget);
    expect(find.text('Không thể gửi lời mời kết bạn cho người này'), findsOneWidget);
    expect(api.calls, contains('GET /friends/relation/u9'));
  });

  // ============================================================ Sửa bài đã đăng
  Future<List<Map<String, dynamic>>> openOwnPost(WidgetTester t) async {
    final changed = <Map<String, dynamic>>[];
    final mine = {
      ..._post(
        count: 1,
        breakdown: [
          {'kind': 1, 'count': 1},
        ],
      ),
      'author': {'id': 'me', 'displayName': 'Tôi', 'username': 'me'},
      'location': 'Hồ Tây',
    };
    await t.pumpWidget(
      ProviderScope(
        child: MaterialApp(
          theme: buildTheme(Brightness.light, AppColors.seeds.first),
          home: Scaffold(
            body: SingleChildScrollView(
              child: PostCard(post: mine, onChanged: changed.add, onDeleted: () {}),
            ),
          ),
        ),
      ),
    );
    await t.tap(find.byTooltip('Tuỳ chọn bài viết'));
    await settle(t);
    await t.tap(find.text('Sửa bài'));
    await settle(t);
    return changed;
  }

  testWidgets('Sửa bài: điền sẵn nội dung cũ, Lưu gửi PUT đúng dữ liệu, thẻ bài cập nhật ngay', (t) async {
    final outbox0 = store.outbox().length;
    final draft0 = store.meta('postDraft.me');
    final changed = await openOwnPost(t);
    expect(find.text('Sửa bài viết'), findsOneWidget);
    expect(find.text('Xin chào'), findsWidgets, reason: 'điền sẵn nội dung cũ');
    await t.enterText(find.byType(TextField).first, 'Nội dung đã sửa');
    await t.pump();
    await t.tap(find.byKey(const ValueKey('compose-submit')));
    await settle(t);
    expect(api.calls.where((c) => c == 'PUT /posts/p1'), hasLength(1));
    final body = (api.bodies['PUT /posts/p1'] as Map).cast<String, dynamic>();
    expect(body['content'], 'Nội dung đã sửa');
    expect(body['location'], 'Hồ Tây', reason: 'trường không sửa giữ nguyên');
    expect(find.byType(ComposePostPage), findsNothing);
    expect(changed.single['content'], 'Nội dung đã sửa');
    expect(store.outbox().length, outbox0, reason: 'sửa bài không đi qua hàng đợi đăng bài mới');
    expect(store.meta('postDraft.me'), draft0, reason: 'không đụng bản nháp bài mới');
  });

  testWidgets('Sửa bài: chưa đổi gì → Lưu chỉ đóng, không gọi máy chủ', (t) async {
    final changed = await openOwnPost(t);
    await t.tap(find.byKey(const ValueKey('compose-submit')));
    await settle(t);
    expect(api.calls.where((c) => c.startsWith('PUT')), isEmpty);
    expect(find.byType(ComposePostPage), findsNothing);
    expect(changed, isEmpty);
  });

  testWidgets('Sửa bài: máy chủ từ chối → ở lại trang, giữ chữ đã sửa, báo lỗi', (t) async {
    api.postStatus = 403;
    final changed = await openOwnPost(t);
    await t.enterText(find.byType(TextField).first, 'Bản sửa');
    await t.pump();
    await t.tap(find.byKey(const ValueKey('compose-submit')));
    await settle(t);
    expect(find.byType(ComposePostPage), findsOneWidget);
    expect(find.text('Bản sửa'), findsOneWidget);
    expect(find.text('Bạn không có quyền sửa bài này'), findsOneWidget);
    expect(changed, isEmpty);
  });
}
