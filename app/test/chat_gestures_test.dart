// Cử chỉ nhanh trong phòng chat: vuốt phải để trả lời (đủ / thiếu ngưỡng, kéo ngược, cuộn dọc / chéo, tin thu hồi,
// giữ nháp + focus), giữ ~300 ms mở thanh cảm xúc (nhả tại chỗ → chạm chọn; giữ rồi rê → chọn; rê ra rồi nhả → huỷ;
// chạm lại emoji đang chọn → bỏ; chạm cụm cảm xúc → mở ngay; Back / chạm ngoài đóng; tin bị thu hồi lúc đang mở → đóng),
// đồng bộ cảm xúc (máy chủ chậm, đổi liên tiếp, lỗi, sự kiện người khác / sự kiện cũ của mình). Máy chủ giả, không mạng.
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
import 'package:lht_money/features/chat.dart';
import 'package:lht_money/features/chat_actions.dart';
import 'package:lht_money/features/chat_gestures.dart';
import 'package:lht_money/providers.dart';

/// Máy chủ giả: danh sách tin + PUT cảm xúc điều khiển được (trả ngay / chờ Completer / lỗi).
class _Api implements HttpClientAdapter {
  List<Map<String, dynamic>> messages = [];
  final calls = <String>[];
  final puts = <Object?>[]; // kind gửi lên theo thứ tự
  Future<Map<String, dynamic>> Function(String mid, int? kind)? onReact;
  Map<String, dynamic>? failWith;

  @override
  Future<ResponseBody> fetch(RequestOptions o, Stream<Uint8List>? requestStream, Future<void>? cancelFuture) async {
    calls.add('${o.method} ${o.uri.path}');
    ResponseBody ok(Object? data) => ResponseBody.fromString(
      jsonEncode({'success': true, 'data': data, 'error': null}),
      200,
      headers: {
        Headers.contentTypeHeader: ['application/json'],
      },
    );
    if (o.method == 'PUT' && o.uri.path.endsWith('/reaction')) {
      final kind = (o.data as Map)['kind'] as int?;
      puts.add(kind);
      if (failWith != null) {
        return ResponseBody.fromString(
          jsonEncode({'success': false, 'data': null, 'error': failWith}),
          400,
          headers: {
            Headers.contentTypeHeader: ['application/json'],
          },
        );
      }
      final mid = o.uri.pathSegments[o.uri.pathSegments.length - 2];
      return ok(await (onReact ?? _defaultReact)(mid, kind));
    }
    if (o.method == 'POST' && o.uri.path.endsWith('/messages')) {
      final body = Map<String, dynamic>.from(o.data as Map);
      return ok({...body, 'conversationId': 'c1', 'senderId': 'me', 'serverReceivedAt': DateTime.now().toUtc().toIso8601String()});
    }
    return ok(o.uri.path.contains('/messages') ? {'items': messages, 'nextCursor': null} : null);
  }

  Future<Map<String, dynamic>> _defaultReact(String mid, int? kind) async {
    final m = messages.firstWhere((x) => x['id'] == mid);
    return {'reactions': shiftMyReaction(m['reactions'] as List?, m['myReaction'] as int?, kind), 'myReaction': kind};
  }

  @override
  void close({bool force = false}) {}
}

Map<String, dynamic> _msg(String id, String sender, String content, {int minute = 0, List<Map<String, dynamic>>? reactions, int? my}) => {
  'id': id,
  'conversationId': 'c1',
  'senderId': sender,
  'type': 1,
  'content': content,
  'serverReceivedAt': DateTime.utc(2026, 12, 14, 3, minute).toIso8601String(),
  'reactions': ?reactions,
  'myReaction': ?my,
};

void main() {
  late _Api api;
  late LocalStore store;
  setUpAll(() => initializeDateFormatting('vi'));
  setUp(() async {
    final dir = await Directory.systemTemp.createTemp('lht_chat_gestures');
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
    api = _Api();
    services.api.testAdapter = api;
  });

  Map<String, dynamic> conv({bool group = false}) => {
    'id': 'c1',
    'type': group ? 2 : 1,
    'name': group ? 'Nhóm bạn' : null,
    'members': [
      {'id': 'me', 'displayName': 'Tôi'},
      {'id': 'u2', 'displayName': 'Bạn A'},
      if (group) {'id': 'u3', 'displayName': 'Bạn B'},
    ],
  };

  Future<void> pumpN(WidgetTester t, [int n = 10]) async {
    for (var i = 0; i < n; i++) {
      await t.pump(const Duration(milliseconds: 30));
    }
  }

  Future<void> open(WidgetTester t, {bool group = false, double width = 390, double scale = 1, Brightness b = Brightness.light, HomeStyle? style}) async {
    t.view.physicalSize = Size(width * 2, 800 * 2);
    t.view.devicePixelRatio = 2;
    addTearDown(t.view.reset);
    await t.pumpWidget(
      ProviderScope(
        child: MaterialApp(
          theme: buildTheme(b, AppColors.seeds.first, style: style ?? HomeStyle.defaults),
          builder: (c, child) => MediaQuery(
            data: MediaQuery.of(c).copyWith(textScaler: TextScaler.linear(scale)),
            child: child!,
          ),
          home: ChatRoomPage(conversation: conv(group: group)),
        ),
      ),
    );
    await pumpN(t);
  }

  Future<void> close(WidgetTester t) async {
    await t.pumpWidget(const SizedBox());
    await t.pump(const Duration(seconds: 5)); // hết hẹn giờ đồng bộ / dọn
  }

  /// Kéo ngang bong bóng theo từng bước (giống ngón tay), trả về khi đã nhả.
  Future<void> swipe(WidgetTester t, Finder f, List<double> xs, {double dy = 0}) async {
    final g = await t.startGesture(t.getCenter(f));
    for (final x in xs) {
      await g.moveBy(Offset(x, dy));
      await t.pump(const Duration(milliseconds: 16));
    }
    await g.up();
    await pumpN(t, 3);
  }

  /// Chỉ trong phòng chat (cụm cảm xúc dưới tin), không tính thanh nổi.
  Finder room(String text) => find.descendant(of: find.byType(ChatRoomPage), matching: find.text(text));
  Finder roomHas(String text) => find.descendant(of: find.byType(ChatRoomPage), matching: find.textContaining(text));

  bool composerFocused(WidgetTester t) => t.widget<EditableText>(find.byType(EditableText)).focusNode.hasFocus;

  group('Vuốt để trả lời', () {
    testWidgets('SW01 đủ ngưỡng → trích dẫn đúng tin + focus ô soạn ngay khi nhả; giữ nguyên nháp & vùng chọn; không gửi', (t) async {
      api.messages = [_msg('m2', 'me', 'Tin của tôi', minute: 2), _msg('m1', 'u2', 'Tin của bạn', minute: 1)];
      await open(t);
      await t.enterText(find.byType(TextField), 'nháp đang soạn');
      final ctl = t.widget<TextField>(find.byType(TextField)).controller!;
      ctl.selection = const TextSelection(baseOffset: 0, extentOffset: 4);
      FocusManager.instance.primaryFocus?.unfocus();
      await pumpN(t, 3);
      expect(composerFocused(t), isFalse);

      await swipe(t, find.text('Tin của bạn'), [10, 15, 15, 15, 15]); // 70 dp > 56
      expect(find.text('Trả lời Bạn A'), findsOneWidget);
      expect(composerFocused(t), isTrue);
      expect(ctl.text, 'nháp đang soạn');
      expect(ctl.selection, const TextSelection(baseOffset: 0, extentOffset: 4));
      expect(api.calls.where((c) => c.startsWith('POST') && c.endsWith('/messages')), isEmpty, reason: 'không tự gửi');
      await pumpN(t, 10); // bong bóng hồi vị
      expect(t.getTopLeft(find.text('Tin của bạn').first).dx, lessThan(80), reason: 'đã về chỗ cũ');

      // Tin của chính mình cũng vuốt cùng chiều
      await swipe(t, find.text('Tin của tôi'), [20, 20, 20, 10]);
      expect(find.text('Trả lời Bạn'), findsOneWidget);
      await close(t);
    });

    testWidgets('SW02 thiếu ngưỡng / kéo quá rồi kéo ngược về dưới ngưỡng / kéo sang trái → không trả lời', (t) async {
      api.messages = [_msg('m1', 'u2', 'Tin của bạn')];
      await open(t);
      await swipe(t, find.text('Tin của bạn'), [10, 15, 15]); // 40 dp
      expect(find.textContaining('Trả lời '), findsNothing);
      await swipe(t, find.text('Tin của bạn'), [20, 20, 30, -25, -15]); // qua ngưỡng rồi kéo lùi
      expect(find.textContaining('Trả lời '), findsNothing);
      await swipe(t, find.text('Tin của bạn'), [-20, -30, -30]);
      expect(find.textContaining('Trả lời '), findsNothing);
      await close(t);
    });

    testWidgets('SW03 kéo dọc / chéo nghiêng dọc → danh sách cuộn, không trả lời, không mở thanh', (t) async {
      api.messages = [for (var i = 40; i >= 1; i--) _msg('m$i', i.isEven ? 'me' : 'u2', 'Tin số $i', minute: i)];
      await open(t);
      final scroll = t.state<ScrollableState>(find.byType(Scrollable).first).position;
      final before = scroll.pixels;
      await swipe(t, find.text('Tin số 37'), [6, 6, 6, 6, 6, 6], dy: 40); // chéo, dọc chiếm ưu thế
      await pumpN(t, 20);
      expect(scroll.pixels, isNot(before), reason: 'đã cuộn');
      expect(find.textContaining('Trả lời '), findsNothing);
      expect(find.text('Thêm'), findsNothing);
      await close(t);
    });

    testWidgets('SW04 tin đã thu hồi: vuốt không trả lời; giữ → chỉ menu hợp lệ, không lộ nội dung', (t) async {
      api.messages = [
        {..._msg('r1', 'u2', 'Tin nhắn đã được thu hồi'), 'isRecalled': true},
      ];
      await open(t);
      await swipe(t, find.text('Tin nhắn đã được thu hồi'), [20, 20, 20, 20]);
      expect(find.textContaining('Trả lời '), findsNothing);
      await t.longPress(find.text('Tin nhắn đã được thu hồi'));
      await t.pumpAndSettle();
      expect(find.text('Xóa phía tôi'), findsOneWidget);
      expect(find.text('Trả lời'), findsNothing);
      expect(find.text('👍'), findsNothing);
      await close(t);
    });
  });

  group('Không cản chạm khác', () {
    testWidgets('SW05 chạm liên kết vẫn mở đúng URL; tin liên kết / tin ảnh vẫn vuốt trả lời được', (t) async {
      final opened = <Uri>[];
      final old = chatLinkLauncher;
      chatLinkLauncher = (u) async {
        opened.add(u);
        return true;
      };
      addTearDown(() => chatLinkLauncher = old);
      api.messages = [
        {..._msg('i1', 'u2', '0192f0a0-0000-7000-8000-0000000000aa', minute: 2), 'type': 2},
        _msg('l1', 'u2', 'https://a.com/x', minute: 1),
      ];
      await open(t);
      await t.tap(find.byType(LinkifiedText));
      await pumpN(t);
      expect(opened, [Uri.parse('https://a.com/x')]);
      expect(find.textContaining('Trả lời '), findsNothing, reason: 'chạm không phải vuốt');

      await swipe(t, find.byType(LinkifiedText), [20, 20, 20, 10]);
      expect(find.text('Trả lời Bạn A'), findsOneWidget);
      await t.tap(find.byTooltip('Bỏ trả lời'));
      await pumpN(t);
      await swipe(t, find.bySemanticsLabel('Ảnh · chạm để xem'), [20, 20, 20, 10]);
      expect(find.text('Trả lời Bạn A'), findsOneWidget);
      expect(opened, hasLength(1));
      await close(t);
    });
  });

  group('Thanh cảm xúc', () {
    Future<TestGesture> hold(WidgetTester t, Finder f) async {
      final g = await t.startGesture(t.getCenter(f));
      await t.pump(ChatGestures.holdDelay + const Duration(milliseconds: 20));
      await pumpN(t, 6); // thanh hiện (120 ms)
      return g;
    }

    testWidgets('RB01 giữ ~300 ms mở thanh sát tin; nhả tại chỗ → vẫn mở, không chọn; chạm ❤️ → thả ngay, gửi đúng kind', (t) async {
      api.messages = [_msg('m1', 'u2', 'Chào bạn')];
      await open(t);
      final g = await t.startGesture(t.getCenter(find.text('Chào bạn')));
      await t.pump(const Duration(milliseconds: 250));
      expect(find.text('👍'), findsNothing, reason: 'chưa đủ 300 ms');
      await t.pump(const Duration(milliseconds: 80));
      await pumpN(t, 6);
      expect(find.text('👍'), findsOneWidget);
      // thanh nằm phía trên tin, trong màn hình
      expect(t.getBottomLeft(find.text('👍')).dy, lessThan(t.getTopLeft(find.text('Chào bạn')).dy));
      await g.up();
      await pumpN(t);
      expect(find.text('👍'), findsOneWidget, reason: 'nhả tại chỗ → thanh vẫn mở');
      expect(api.puts, isEmpty);
      await t.tap(find.text('❤️'));
      await t.pump(); // cập nhật trên máy ngay, trước khi máy chủ trả lời
      expect(room('❤️'), findsOneWidget); // cụm cảm xúc dưới tin
      await pumpN(t);
      expect(api.puts, [2]);
      expect(find.text('👍'), findsNothing, reason: 'thanh đã đóng');
      await close(t);
    });

    testWidgets('RB02 giữ rồi rê tới 😆, nhả → chọn; rê vào rồi ra ngoài, nhả → huỷ, đóng thanh', (t) async {
      api.messages = [_msg('m1', 'u2', 'Chào bạn')];
      await open(t);
      var g = await hold(t, find.text('Chào bạn'));
      await g.moveTo(t.getCenter(find.text('😆')));
      await t.pump(const Duration(milliseconds: 100));
      await g.up();
      await pumpN(t);
      expect(api.puts, [3]);
      expect(room('😆'), findsOneWidget);

      g = await hold(t, find.text('Chào bạn'));
      await g.moveTo(t.getCenter(find.text('😮')));
      await t.pump(const Duration(milliseconds: 50));
      await g.moveTo(const Offset(200, 700)); // ra khỏi thanh
      await t.pump(const Duration(milliseconds: 50));
      await g.up();
      await pumpN(t);
      expect(find.text('😮'), findsNothing, reason: 'huỷ → thanh đóng, không thả');
      expect(api.puts, [3]);
      await close(t);
    });

    testWidgets('RB03 chạm cụm cảm xúc → mở thanh ngay; chạm lại emoji đang chọn → bỏ; Back / chạm ngoài đóng không đổi gì', (t) async {
      api.messages = [
        _msg(
          'm1',
          'u2',
          'Chào bạn',
          reactions: [
            {'kind': 2, 'count': 2},
          ],
          my: 2,
        ),
      ];
      await open(t);
      await t.tap(find.text('❤️ 2'));
      await pumpN(t);
      expect(find.text('👍'), findsOneWidget);
      expect(find.bySemanticsLabel('Bỏ cảm xúc Yêu thích'), findsOneWidget);
      // Back → đóng, không gửi
      await t.binding.handlePopRoute();
      await pumpN(t);
      expect(find.text('👍'), findsNothing);
      // chạm ngoài → đóng, không gửi
      await t.tap(find.text('❤️ 2'));
      await pumpN(t);
      await t.tapAt(const Offset(20, 300));
      await pumpN(t);
      expect(find.text('👍'), findsNothing);
      expect(api.puts, isEmpty);
      // chạm lại ❤️ đang chọn → bỏ của mình
      await t.tap(find.text('❤️ 2'));
      await pumpN(t);
      await t.tap(find.descendant(of: find.bySemanticsLabel('Bỏ cảm xúc Yêu thích'), matching: find.text('❤️')));
      await pumpN(t);
      expect(api.puts, [null]);
      expect(find.text('❤️'), findsOneWidget, reason: 'còn 1 của người khác');
      expect(find.text('❤️ 2'), findsNothing);
      await close(t);
    });

    testWidgets('RB04 tin bị thu hồi trong lúc thanh đang mở → thanh đóng, không thả được, không lộ nội dung', (t) async {
      api.messages = [_msg('m1', 'u2', 'Sắp thu hồi')];
      await open(t, group: true);
      final g = await hold(t, find.text('Sắp thu hồi'));
      await g.up();
      await pumpN(t);
      expect(find.text('👍'), findsOneWidget);
      services.realtime.debugEmit('MessageUpdated', {..._msg('m1', 'u2', 'Tin nhắn đã được thu hồi'), 'isRecalled': true});
      await pumpN(t);
      expect(find.text('👍'), findsNothing);
      expect(find.text('Sắp thu hồi'), findsNothing);
      expect(api.puts, isEmpty);
      await close(t);
    });

    testWidgets('RB05 bàn phím đang mở: mở thanh + Trả lời không làm mất focus ô soạn', (t) async {
      api.messages = [_msg('m1', 'u2', 'Chào bạn')];
      await open(t);
      await t.showKeyboard(find.byType(TextField));
      await t.enterText(find.byType(TextField), 'đang gõ');
      expect(composerFocused(t), isTrue);
      final g = await hold(t, find.text('Chào bạn'));
      await g.up();
      await pumpN(t);
      expect(composerFocused(t), isTrue, reason: 'thanh không lấy focus');
      await t.tap(find.text('Trả lời'));
      await pumpN(t);
      expect(find.text('Trả lời Bạn A'), findsOneWidget);
      expect(composerFocused(t), isTrue);
      expect(find.text('đang gõ'), findsOneWidget);
      await close(t);
    });

    for (final (name, w, s, b, style) in [
      ('320dp chữ 200% Midnight', 320.0, 2.0, Brightness.dark, const HomeStyle(preset: HomeStyle.midnight)),
      ('390dp sáng', 390.0, 1.0, Brightness.light, null),
      ('430dp chữ 200% tối', 430.0, 2.0, Brightness.dark, null),
    ]) {
      testWidgets('RB06 $name: thanh không tràn, nằm trong màn hình, ô chạm ≥ 44 dp', (t) async {
        api.messages = [_msg('m2', 'me', 'Tin của tôi dài một chút để xuống dòng ở màn hẹp', minute: 2), _msg('m1', 'u2', 'Chào', minute: 1)];
        await open(t, width: w, scale: s, b: b, style: style);
        for (final text in ['Chào', 'Tin của tôi dài một chút để xuống dòng ở màn hẹp']) {
          final g = await hold(t, find.text(text));
          await g.up();
          await pumpN(t);
          expect(t.takeException(), isNull);
          for (final e in ['👍', '😡']) {
            final r = t.getRect(find.text(e));
            expect(r.left, greaterThanOrEqualTo(0));
            expect(r.right, lessThanOrEqualTo(w));
          }
          final cell = t.getSize(find.ancestor(of: find.text('👍'), matching: find.byType(SizedBox)).first);
          expect(cell.width, greaterThanOrEqualTo(44));
          expect(find.text('Thêm'), findsOneWidget);
          await t.binding.handlePopRoute();
          await pumpN(t);
        }
        await close(t);
      });
    }
  });

  group('Đồng bộ cảm xúc', () {
    test('RS01 shiftMyReaction: đổi / bỏ / không âm', () {
      final base = [
        {'kind': 1, 'count': 1},
        {'kind': 2, 'count': 2},
      ];
      expect(shiftMyReaction(base, 2, 3), [
        {'kind': 1, 'count': 1},
        {'kind': 2, 'count': 1},
        {'kind': 3, 'count': 1},
      ]);
      expect(shiftMyReaction(base, 1, null), [
        {'kind': 2, 'count': 2},
      ]);
      expect(shiftMyReaction(const [], 5, null), isEmpty);
      expect(shiftMyReaction(base, 2, 2), base);
    });

    test('RS02 ReactionSync: một yêu cầu bay; đổi liên tiếp gộp ý định cuối; sự kiện cũ của mình không đè; lỗi chỉ hoàn tác phần mình', () {
      final s = ReactionSync(reactions: const [], kind: null);
      expect(s.choose(2), isTrue); // ❤️ gửi
      s.inFlight = true;
      expect(s.choose(3), isFalse); // 😆 chờ
      expect(s.choose(null), isFalse); // bỏ — chỉ giữ ý định cuối
      expect(s.display, isEmpty);
      // người khác thả 👍 trong lúc chờ
      expect(
        s.event(
          [
            {'kind': 1, 'count': 1},
          ],
          mine: false,
          k: 1,
        ),
        isFalse,
      );
      expect(s.display, [
        {'kind': 1, 'count': 1},
      ]);
      // máy chủ trả lời ❤️ → ý định đã khác → gửi tiếp ý định cuối
      expect(
        s.confirmed([
          {'kind': 1, 'count': 1},
          {'kind': 2, 'count': 1},
        ], 2),
        isTrue,
      );
      expect(s.display, [
        {'kind': 1, 'count': 1},
      ], reason: 'không cộng lặp: hiển thị đã trừ phần ❤️ của mình');
      s.inFlight = true;
      expect(
        s.confirmed([
          {'kind': 1, 'count': 1},
        ], null),
        isFalse,
      );
      expect(s.settled, isTrue);
      // sự kiện ❤️ cũ của mình đến muộn → lệch ý định → cần gửi lại (idempotent), hiển thị vẫn theo ý định
      expect(
        s.event(
          [
            {'kind': 1, 'count': 1},
            {'kind': 2, 'count': 1},
          ],
          mine: true,
          k: 2,
        ),
        isTrue,
      );
      expect(s.display, [
        {'kind': 1, 'count': 1},
      ]);
      // lỗi → quay về đã xác nhận (giữ 👍 của người khác)
      s.inFlight = true;
      s.failed();
      expect(s.desired, 2);
      expect(s.display, [
        {'kind': 1, 'count': 1},
        {'kind': 2, 'count': 1},
      ]);
    });

    testWidgets('RS03 máy chủ chậm, đổi ❤️ → 😆 → bỏ: hiện ngay mỗi lần; chỉ 2 yêu cầu tuần tự, kết quả cuối = bỏ', (t) async {
      api.messages = [_msg('m1', 'u2', 'Chào bạn')];
      final pending = <Completer<Map<String, dynamic>>>[];
      api.onReact = (mid, kind) {
        final c = Completer<Map<String, dynamic>>();
        pending.add(c);
        return c.future;
      };
      await open(t);
      Future<void> pick(String emoji, {bool selected = false}) async {
        final g = await t.startGesture(t.getCenter(find.text('Chào bạn')));
        await t.pump(const Duration(milliseconds: 320));
        await pumpN(t, 6);
        await g.up();
        await pumpN(t, 3);
        await t.tap(find.text(emoji).last);
        await pumpN(t, 3);
      }

      await pick('❤️');
      expect(room('❤️'), findsOneWidget);
      expect(api.puts, [2]);
      await pick('😆');
      expect(room('😆'), findsOneWidget);
      expect(room('❤️'), findsNothing);
      await pick('😆'); // chạm lại → bỏ
      expect(room('😆'), findsNothing);
      expect(api.puts, [2], reason: 'chưa có phản hồi → chưa gửi yêu cầu thứ hai');
      // Phản hồi ❤️ (đã cũ) về → không đè; gửi tiếp ý định cuối (bỏ)
      pending.removeAt(0).complete({
        'reactions': [
          {'kind': 2, 'count': 1},
        ],
        'myReaction': 2,
      });
      await pumpN(t);
      expect(room('❤️'), findsNothing, reason: 'phản hồi cũ không ghi đè lựa chọn mới');
      expect(api.puts, [2, null]);
      // Sự kiện realtime ❤️ của chính mình đến muộn → vẫn không hiện ❤️, không nhân đôi
      services.realtime.debugEmit('MessageReactions', {
        'conversationId': 'c1',
        'messageId': 'm1',
        'userId': 'me',
        'kind': 2,
        'reactions': [
          {'kind': 2, 'count': 1},
        ],
      });
      await pumpN(t);
      expect(room('❤️'), findsNothing);
      pending.removeAt(0).complete({'reactions': <Object>[], 'myReaction': null});
      await pumpN(t);
      expect(room('❤️'), findsNothing);
      expect(room('😆'), findsNothing);
      await close(t);
    });

    testWidgets('RS04 lỗi máy chủ → chỉ hoàn tác phần của mình, giữ cảm xúc người khác vừa thả, báo ngắn', (t) async {
      api.messages = [_msg('m1', 'u2', 'Chào bạn')];
      final gate = Completer<Map<String, dynamic>>();
      api.onReact = (_, _) => gate.future;
      await open(t, group: true);
      await t.longPress(find.text('Chào bạn'));
      await pumpN(t);
      await t.tap(find.text('😮'));
      await pumpN(t, 3);
      expect(room('😮'), findsOneWidget);
      // người khác thả 👍 trong lúc chờ
      services.realtime.debugEmit('MessageReactions', {
        'conversationId': 'c1',
        'messageId': 'm1',
        'userId': 'u3',
        'kind': 1,
        'reactions': [
          {'kind': 1, 'count': 1},
        ],
      });
      await pumpN(t, 3);
      expect(roomHas('👍'), findsOneWidget);
      expect(roomHas('😮'), findsOneWidget, reason: 'lựa chọn của mình vẫn hiện');
      gate.completeError(DioException(requestOptions: RequestOptions(), type: DioExceptionType.connectionError));
      await pumpN(t);
      expect(roomHas('😮'), findsNothing, reason: 'hoàn tác phần của mình');
      expect(roomHas('👍'), findsOneWidget, reason: 'giữ cảm xúc người khác');
      expect(find.textContaining('Cần kết nối mạng'), findsOneWidget);
      await pumpN(t, 100);
      await close(t);
    });

    testWidgets('RS05 sự kiện của người khác khi không thao tác → áp thẳng; hai người cùng thả không nhân đôi', (t) async {
      api.messages = [
        _msg(
          'm1',
          'u2',
          'Chào bạn',
          reactions: [
            {'kind': 2, 'count': 1},
          ],
        ),
      ];
      await open(t, group: true);
      await t.longPress(find.text('Chào bạn'));
      await pumpN(t);
      await t.tap(find.text('❤️').last);
      await pumpN(t);
      expect(room('❤️ 2'), findsOneWidget);
      // sự kiện của chính mình (khớp) + người khác cùng thả ❤️ → 3, không thành 4
      services.realtime.debugEmit('MessageReactions', {
        'conversationId': 'c1',
        'messageId': 'm1',
        'userId': 'me',
        'kind': 2,
        'reactions': [
          {'kind': 2, 'count': 2},
        ],
      });
      services.realtime.debugEmit('MessageReactions', {
        'conversationId': 'c1',
        'messageId': 'm1',
        'userId': 'u3',
        'kind': 2,
        'reactions': [
          {'kind': 2, 'count': 3},
        ],
      });
      await pumpN(t);
      expect(room('❤️ 3'), findsOneWidget);
      expect(api.puts, [2], reason: 'không gửi lại');
      await close(t);
    });
  });
}
