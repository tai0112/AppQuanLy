// Hàng nút trên hồ sơ người khác (PA*): hai nút cân đối trong thẻ gradient theo từng trạng thái quan hệ, không tràn ở 320–390dp × chữ 1.0–2.0.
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
import 'package:lht_money/features/relationship_action.dart';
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

void main() {
  late _Api api;
  late LocalStore store;

  setUpAll(() async {
    await initializeDateFormatting('vi');
    final dir = await Directory.systemTemp.createTemp('lht_profile_actions');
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

  Future<void> open(WidgetTester t, String relation, {double width = 390, double scale = 1, Brightness b = Brightness.light, String? name}) async {
    t.view.physicalSize = Size(width * 3, 2400);
    t.view.devicePixelRatio = 3;
    addTearDown(t.view.reset);
    api.other = (m, p, body) {
      if (p.startsWith('/posts/user/')) return (status: 200, data: {'items': <Object>[], 'nextCursor': null});
      if (p.startsWith('/friends/relation/')) return (status: 200, data: {'userId': 'u2', 'relation': relation, 'friendshipId': 'f1'});
      return (status: 200, data: null);
    };
    await t.pumpWidget(
      ProviderScope(
        child: MaterialApp(
          theme: buildTheme(b, AppColors.seeds.first, style: HomeStyle.defaults),
          home: Builder(
            builder: (c) => MediaQuery(
              data: MediaQuery.of(c).copyWith(textScaler: TextScaler.linear(scale)),
              child: ProfilePage(user: {'id': 'u2', 'displayName': name ?? 'Minh Anh', 'username': 'minhanh'}),
            ),
          ),
        ),
      ),
    );
    await settle(t, 20);
  }

  Future<void> relate(WidgetTester t, String kind) async {
    ProviderScope.containerOf(t.element(find.byType(ProfilePage))).read(relationshipProvider).seed('u2', kind, 'f1');
    await settle(t, 15);
  }

  Rect rectOf(WidgetTester t, String label) => t.getRect(find.ancestor(of: find.text(label), matching: find.byType(FilledButton)).first);

  group('Nút hồ sơ', () {
    testWidgets('PA01 bạn bè: Nhắn tin (trái, trắng đặc) + Bạn bè (phải) cùng hàng, chia đôi, cao 46, không còn hộp trắng ở giữa', (t) async {
      await open(t, 'friend');
      final chat = rectOf(t, 'Nhắn tin'), rel = rectOf(t, 'Bạn bè');
      expect(chat.top, rel.top);
      expect(chat.height, 48); // nút 46 + vùng chạm tối thiểu 48
      expect(rel.height, 48);
      expect(chat.width, moreOrLessEquals(rel.width, epsilon: 0.5));
      expect(chat.right, lessThan(rel.left));
      expect(rel.left - chat.right, 10);
      final chatStyle = t.widget<FilledButton>(find.ancestor(of: find.text('Nhắn tin'), matching: find.byType(FilledButton)).first).style!;
      expect(chatStyle.backgroundColor!.resolve({}), Colors.white);
      // Menu bạn bè: Hủy kết bạn / Chặn (Nhắn tin đã có nút riêng).
      await t.tap(find.text('Bạn bè'));
      await settle(t);
      expect(find.text('Hủy kết bạn'), findsOneWidget);
      expect(find.text('Chặn'), findsOneWidget);
      expect(find.widgetWithText(ListTile, 'Nhắn tin'), findsNothing);
    });

    testWidgets('PA02 người lạ: Kết bạn (trái, trắng đặc) + Nhắn tin (phải, trong suốt)', (t) async {
      await open(t, 'none');
      final add = rectOf(t, 'Kết bạn'), chat = rectOf(t, 'Nhắn tin');
      expect(add.top, chat.top);
      expect(add.right, lessThan(chat.left));
      final addStyle = t.widget<FilledButton>(find.ancestor(of: find.text('Kết bạn'), matching: find.byType(FilledButton)).first).style!;
      expect(addStyle.backgroundColor!.resolve({}), Colors.white);
      final chatStyle = t.widget<FilledButton>(find.ancestor(of: find.text('Nhắn tin'), matching: find.byType(FilledButton)).first).style!;
      expect(chatStyle.backgroundColor!.resolve({}), isNot(Colors.white));
    });

    testWidgets('PA03 có lời mời: Chấp nhận / Từ chối chia đôi ở trên, Nhắn tin rộng hết ở dưới', (t) async {
      await open(t, 'incoming');
      final ok = rectOf(t, 'Chấp nhận'), no = rectOf(t, 'Từ chối'), chat = rectOf(t, 'Nhắn tin');
      expect(ok.top, no.top);
      expect(chat.top, greaterThan(ok.bottom));
      expect(chat.width, greaterThan(ok.width + no.width));
    });

    testWidgets('PA04 đã gửi / đã chặn', (t) async {
      await open(t, 'outgoing');
      expect(rectOf(t, 'Đã gửi lời mời').top, rectOf(t, 'Nhắn tin').top);
      await relate(t, 'blocked');
      expect(find.text('Bỏ chặn'), findsOneWidget);
      expect(find.text('Nhắn tin'), findsNothing);
    });

    for (final w in [320.0, 360.0, 390.0]) {
      for (final s in [1.0, 1.3, 2.0]) {
        for (final b in Brightness.values) {
          testWidgets('PA05 ${w.toInt()}dp × chữ $s × ${b.name}: không tràn', (t) async {
            await open(t, 'friend', width: w, scale: s, b: b, name: 'Nguyễn Thị Minh Anh Rất Dài');
            for (final r in ['friend', 'none', 'incoming', 'outgoing', 'blocked']) {
              await relate(t, r);
              expect(t.takeException(), isNull, reason: r);
            }
          });
        }
      }
    }
  });
}
