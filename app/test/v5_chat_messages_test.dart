// Thao tác tin nhắn & tải ảnh (ER09–ER11, ER29–ER33): nhận diện liên kết, menu theo trạng thái, sao chép,
// nháp theo phòng + tài khoản, hàng đợi gửi không trùng, kiểm tra ảnh tải về, phòng chat thật với API giả.
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hive_ce/hive.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'package:lht_money/core/linkify.dart';
import 'package:lht_money/core/theme.dart';
import 'package:lht_money/data/api.dart';
import 'package:lht_money/data/local_store.dart';
import 'package:lht_money/data/media_download.dart';
import 'package:lht_money/features/chat.dart';
import 'package:lht_money/features/chat_actions.dart';
import 'package:lht_money/providers.dart';

List<String> _links(String s) => [
  for (final x in parseLinks(s))
    if (x.href != null) x.href!,
];

class _Api implements HttpClientAdapter {
  List<Map<String, dynamic>> messages = [];
  final calls = <String>[];
  final headers = <String, String?>{};
  Uint8List? fileBytes;
  int fileStatus = 200;

  @override
  Future<ResponseBody> fetch(RequestOptions o, Stream<Uint8List>? requestStream, Future<void>? cancelFuture) async {
    calls.add('${o.method} ${o.uri.path}');
    headers[o.uri.path] = o.headers['Authorization'] as String?;
    if (o.uri.path.endsWith('/download')) {
      return ResponseBody.fromBytes(
        fileBytes ?? Uint8List(0),
        fileStatus,
        headers: {
          Headers.contentTypeHeader: ['image/jpeg'],
        },
      );
    }
    Object? data = o.uri.path.contains('/messages') ? {'items': messages, 'nextCursor': null} : null;
    if (o.method == 'POST' && o.uri.path.endsWith('/messages')) {
      // Máy chủ giả: trả lại đúng tin (ack) với mốc giờ máy chủ
      final body = Map<String, dynamic>.from(o.data as Map);
      data = {...body, 'conversationId': o.uri.pathSegments[3], 'senderId': 'me', 'serverReceivedAt': DateTime.now().toUtc().toIso8601String()};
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

void main() {
  // ─────────────────────────────────────────── Liên kết
  group('Nhận diện liên kết', () {
    test('MI09 http/https nhận diện đúng; văn bản ghép lại không đổi', () {
      const s = 'Xem https://a.com/x và http://b.vn nhé';
      expect(_links(s), ['https://a.com/x', 'http://b.vn']);
      expect(parseLinks(s).map((e) => e.text).join(), s);
    });

    test('MI10 nhiều URL độc lập, kể cả xuống dòng', () {
      expect(_links('1) https://a.com\n2) https://b.com/p,https://c.com'), ['https://a.com', 'https://b.com/p,https://c.com']);
      expect(_links('https://a.com https://b.com'), ['https://a.com', 'https://b.com']);
    });

    test('MI11 www. chuẩn hoá https, giữ chữ gốc hiển thị', () {
      final seg = parseLinks('vào www.example.com nhé').firstWhere((e) => e.isLink);
      expect(seg.text, 'www.example.com');
      expect(seg.href, 'https://www.example.com');
      expect(_links('abc.www.x.com'), isEmpty, reason: 'www giữa chữ không phải liên kết');
    });

    test('MI12 không ăn dấu câu cuối; ngoặc cân bằng giữ, ngoặc thừa bỏ', () {
      expect(_links('Link: https://a.com/x.'), ['https://a.com/x']);
      expect(_links('Hả https://a.com?!'), ['https://a.com']);
      expect(_links('(xem https://a.com/b)'), ['https://a.com/b']);
      expect(_links('https://en.wikipedia.org/wiki/Foo_(bar)'), ['https://en.wikipedia.org/wiki/Foo_(bar)']);
      expect(_links('(https://en.wikipedia.org/wiki/Foo_(bar))'), ['https://en.wikipedia.org/wiki/Foo_(bar)']);
      expect(_links('"https://a.com/q"'), ['https://a.com/q']);
    });

    test('MI13 Unicode / query / fragment giữ nguyên', () {
      const u = 'https://vi.wikipedia.org/wiki/Hà_Nội?q=phở&x=1#mục-2';
      expect(_links('Đọc $u nha'), [u]);
    });

    test('MI15 javascript/data/file/intent/tel không bao giờ là liên kết mở được', () {
      for (final bad in ['javascript:alert(1)', 'data:text/html,<b>x</b>', 'file:///etc/passwd', 'intent://scan/#Intent;scheme=zxing;end', 'tel:123']) {
        expect(_links('x $bad y'), isEmpty, reason: bad);
        expect(safeLinkUri(bad), isNull, reason: bad);
      }
      expect(safeLinkUri('https://'), isNull);
      expect(_links('http:// rỗng'), isEmpty);
      expect(_links('xhttp://a.com'), isEmpty);
      expect(safeLinkUri('HTTPS://A.com/x'), isNotNull);
    });

    test('liên kết đáng ngờ được đánh dấu (userinfo / punycode / IP trần)', () {
      expect(isSuspiciousLink(Uri.parse('https://nganhang.vn@evil.com')), isTrue);
      expect(isSuspiciousLink(Uri.parse('https://xn--80ak6aa92e.com')), isTrue);
      expect(isSuspiciousLink(Uri.parse('http://192.168.1.1/login')), isTrue);
      expect(isSuspiciousLink(Uri.parse('https://example.com')), isFalse);
    });

    testWidgets('MI14/MI16/MI17 URL dài xuống dòng ở 320dp; chạm mở đúng URL; trình duyệt lỗi → báo', (t) async {
      t.view.physicalSize = const Size(320, 640);
      t.view.devicePixelRatio = 1;
      addTearDown(t.view.reset);
      final opened = <Uri>[];
      var ok = true;
      chatLinkLauncher = (u) async {
        opened.add(u);
        return ok;
      };
      const long = 'https://example.com/a/very/long/path/that/never/ends/and/keeps/going/on/and/on?query=1234567890abcdef#fragment';
      await t.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Center(child: SizedBox(width: 230, child: LinkifiedText('Mở $long nhé'))),
          ),
        ),
      );
      expect(t.takeException(), isNull);
      expect(t.getSize(find.byType(LinkifiedText)).width, lessThanOrEqualTo(230));
      await t.tapAt(t.getTopLeft(find.byType(LinkifiedText)) + const Offset(60, 8));
      await t.pump();
      expect(opened.single.toString(), long);
      ok = false;
      await t.tapAt(t.getTopLeft(find.byType(LinkifiedText)) + const Offset(60, 8));
      await t.pump();
      expect(find.textContaining('Không mở được liên kết'), findsOneWidget);
    });
  });

  // ─────────────────────────────────────────── Menu theo trạng thái
  group('Menu thao tác', () {
    test('MI01 tin chữ của mình đã gửi: sao chép, chọn, trả lời, chuyển tiếp, xoá phía tôi, thu hồi', () {
      final a = messageActionsFor(mine: true, isImage: false, state: MsgState.sent);
      expect(a, containsAll([MsgAction.copy, MsgAction.selectText, MsgAction.reply, MsgAction.forward, MsgAction.hideForMe, MsgAction.recall]));
      expect(a, isNot(contains(MsgAction.report)));
      final other = messageActionsFor(mine: false, isImage: false, state: MsgState.sent);
      expect(other, isNot(contains(MsgAction.recall)), reason: 'không thu hồi tin người khác');
      expect(other, contains(MsgAction.report));
      expect(messageActionsFor(mine: false, isImage: false, state: MsgState.sent, hasLinks: true), containsAll([MsgAction.openLink, MsgAction.copyLink]));
    });

    test('MI02 tin ảnh: có Lưu ảnh, không có Sao chép (không chép mã file)', () {
      final a = messageActionsFor(mine: false, isImage: true, state: MsgState.sent);
      expect(a, contains(MsgAction.saveImage));
      expect(a, isNot(contains(MsgAction.copy)));
      expect(a, isNot(contains(MsgAction.selectText)));
    });

    test('MI03 đang gửi → hủy gửi; lỗi → gửi lại / hủy; không có thu hồi / cảm xúc', () {
      expect(messageActionsFor(mine: true, isImage: false, state: MsgState.pending), [MsgAction.copy, MsgAction.cancelSend]);
      expect(messageActionsFor(mine: true, isImage: true, state: MsgState.failed), [MsgAction.retry, MsgAction.cancelSend]);
      expect(canReact(MsgState.pending), isFalse);
      expect(canReact(MsgState.failed), isFalse);
    });

    test('MI08/MI42 tin đã thu hồi: chỉ xoá phía tôi — không sao chép, trả lời, chuyển tiếp, cảm xúc', () {
      expect(messageActionsFor(mine: true, isImage: false, state: MsgState.recalled), [MsgAction.hideForMe]);
      expect(canReact(MsgState.recalled), isFalse);
      expect(msgStateOf({'isRecalled': true, '_pending': true}), MsgState.recalled);
      expect(messagePreview({'isRecalled': true, 'content': 'bí mật'}), 'Tin nhắn đã được thu hồi');
    });
  });

  // ─────────────────────────────────────────── Sao chép
  group('Sao chép', () {
    testWidgets('MI04/MI06 chép nguyên văn Unicode, emoji, xuống dòng; báo sau khi clipboard nhận', (t) async {
      String? clip;
      t.binding.defaultBinaryMessenger.setMockMethodCallHandler(SystemChannels.platform, (c) async {
        if (c.method == 'Clipboard.setData') clip = (c.arguments as Map)['text'] as String;
        return null;
      });
      late BuildContext ctx;
      await t.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Builder(
              builder: (c) {
                ctx = c;
                return const SizedBox();
              },
            ),
          ),
        ),
      );
      const s = 'Chào bạn 👋🏽\nGiá: 1.000₫ — https://a.com/x?y=1#z';
      expect(await copyToClipboard(ctx, s), isTrue);
      await t.pump();
      expect(clip, s);
      expect(find.text('Đã sao chép'), findsOneWidget);
      expect(await copyToClipboard(ctx, 'https://a.com/x?y=1#z', done: 'Đã sao chép liên kết'), isTrue);
      expect(clip, 'https://a.com/x?y=1#z');
    });

    testWidgets('MI07 clipboard lỗi → không báo thành công', (t) async {
      t.binding.defaultBinaryMessenger.setMockMethodCallHandler(SystemChannels.platform, (c) async {
        if (c.method == 'Clipboard.setData') throw PlatformException(code: 'denied');
        return null;
      });
      late BuildContext ctx;
      await t.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Builder(
              builder: (c) {
                ctx = c;
                return const SizedBox();
              },
            ),
          ),
        ),
      );
      expect(await copyToClipboard(ctx, 'x'), isFalse);
      await t.pump();
      expect(find.text('Đã sao chép'), findsNothing);
      expect(find.textContaining('Không sao chép được'), findsOneWidget);
    });
  });

  // ─────────────────────────────────────────── Hàng đợi gửi
  group('Hàng đợi gửi', () {
    test('M03 ack thay bản chờ cùng Id, không thêm bản sao; MI28 phản hồi cũ không hồi sinh tin đã thu hồi', () {
      final list = <Map<String, dynamic>>[
        {'id': 'm1', 'content': 'a', '_pending': true},
      ];
      expect(replaceMessage(list, {'id': 'm1', 'content': 'a', 'serverReceivedAt': 'x'}), isTrue);
      expect(list, hasLength(1));
      expect(list.single['_pending'], isNull);
      expect(replaceMessage(list, {'id': 'm2'}), isFalse, reason: 'tin mới → bên gọi tự thêm một lần');
      list[0] = {'id': 'm1', 'isRecalled': true};
      expect(replaceMessage(list, {'id': 'm1', 'content': 'nội dung cũ'}), isTrue);
      expect(list.single['isRecalled'], isTrue);
      expect(list.single['content'], isNull);
    });

    test('M02/M05 gộp hàng đợi: chỉ phòng này, bỏ bản máy chủ đã có, lỗi giữ trạng thái lỗi', () {
      final outbox = [
        (
          id: 'p1',
          kind: 'message',
          payload: <String, dynamic>{'id': 'p1', 'conversationId': 'c1', 'content': 'đang gửi', 'clientSentAt': '2026-12-06T10:00:02Z'},
        ),
        (
          id: 'p2',
          kind: 'message_failed',
          payload: <String, dynamic>{'id': 'p2', 'conversationId': 'c1', 'content': 'lỗi', 'clientSentAt': '2026-12-06T10:00:01Z'},
        ),
        (id: 's1', kind: 'message', payload: <String, dynamic>{'id': 's1', 'conversationId': 'c1', 'content': 'đã tới máy chủ'}),
        (id: 'x', kind: 'message', payload: <String, dynamic>{'id': 'x', 'conversationId': 'c2', 'content': 'phòng khác'}),
        (id: 'post', kind: 'post', payload: <String, dynamic>{'id': 'post', 'conversationId': 'c1'}),
      ];
      final merged = mergeOutbox(
        [
          {'id': 's1', 'content': 'đã tới máy chủ'},
        ],
        outbox,
        conversationId: 'c1',
        me: 'me',
      );
      expect(merged.map((m) => m['id']), ['p1', 'p2', 's1']);
      expect(msgStateOf(merged[0]), MsgState.pending);
      expect(msgStateOf(merged[1]), MsgState.failed);
      expect(merged[0]['senderId'], 'me');
    });
  });

  // ─────────────────────────────────────────── Ảnh tải về
  group('Tải ảnh', () {
    test('M23 nhận diện ảnh theo chữ ký đầu file, không tin đuôi / content-type', () {
      expect(sniffImageMime([0xFF, 0xD8, 0xFF, 0xE0]), 'image/jpeg');
      expect(sniffImageMime([0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A]), 'image/png');
      expect(sniffImageMime([...ascii.encode('RIFF'), 0, 0, 0, 0, ...ascii.encode('WEBP')]), 'image/webp');
      expect(sniffImageMime([0, 0, 0, 0x18, ...ascii.encode('ftypheic')]), 'image/heic');
      expect(sniffImageMime(utf8.encode('<html>')), isNull);
      expect(sniffImageMime([]), isNull);
    });

    test('M27 tên file trung tính, an toàn', () {
      expect(safeImageFileName(DateTime(2026, 1, 2, 3, 4, 5), 'image/png'), 'LinTin_20260102_030405.png');
      expect(safeImageFileName(DateTime(2026, 12, 6), 'application/x-evil'), endsWith('.jpg'));
    });

    test('M22/M25 lỗi 401/403/404/timeout/huỷ/offline → thông điệp rõ, huỷ không phải lỗi', () {
      DioException e(int? code, [DioExceptionType type = DioExceptionType.badResponse]) => DioException(
        requestOptions: RequestOptions(),
        type: type,
        response: code == null ? null : Response(requestOptions: RequestOptions(), statusCode: code),
      );
      expect(describeDownloadError(e(401)).message, contains('đăng nhập'));
      expect(describeDownloadError(e(403)).message, contains('không có quyền'));
      expect(describeDownloadError(e(404)).message, contains('không còn tồn tại'));
      expect(describeDownloadError(e(null, DioExceptionType.receiveTimeout)).message, contains('quá lâu'));
      expect(describeDownloadError(e(null, DioExceptionType.connectionError)).message, contains('Không kết nối'));
      expect(describeDownloadError(e(null, DioExceptionType.cancel)).cancelled, isTrue);
    });

    test('M18/M20/M23 tải qua kênh xác thực (token ở header, không ở URL); file hỏng bị từ chối', () async {
      final dir = await Directory.systemTemp.createTemp('lht_v5chat_dl');
      Hive.init(dir.path);
      final store = LocalStore();
      await store.initForTest(filesDir: '${dir.path}/f');
      final api = ApiClient(store);
      api.saveTokens({
        'accessToken': 'tok',
        'refreshToken': 'r',
        'user': {'id': 'me'},
      });
      final fake = _Api();
      api.testAdapter = fake;
      const fid = '0192f0a0-0000-7000-8000-000000000001';
      fake.fileBytes = Uint8List.fromList([0xFF, 0xD8, 0xFF, 0xE0, 1, 2, 3]);
      final ok = await fetchImageForSave(api, fid);
      expect(ok.mime, 'image/jpeg');
      expect(ok.bytes.length, 7);
      expect(fake.calls.last, 'GET /api/v1/files/$fid/download');
      expect(fake.headers['/api/v1/files/$fid/download'], 'Bearer tok');

      fake.fileBytes = Uint8List.fromList(utf8.encode('<html>login</html>'));
      await expectLater(fetchImageForSave(api, fid), throwsA(isA<MediaDownloadException>()));
      fake.fileStatus = 404;
      await expectLater(fetchImageForSave(api, fid), throwsA(isA<MediaDownloadException>().having((e) => e.message, 'message', contains('không có quyền'))));
      await expectLater(fetchImageForSave(api, '../../etc/passwd'), throwsA(isA<MediaDownloadException>()));
    });
  });

  // ─────────────────────────────────────────── Phòng chat với API giả
  group('Phòng chat', () {
    late _Api api;
    late LocalStore store;
    setUpAll(() => initializeDateFormatting('vi'));
    setUp(() async {
      final dir = await Directory.systemTemp.createTemp('lht_v5chat_room');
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

    Map<String, dynamic> conv(String id) => {
      'id': id,
      'type': 1,
      'name': null,
      'members': [
        {'id': 'me', 'displayName': 'Tôi'},
        {'id': 'u2', 'displayName': 'Bạn A'},
      ],
    };

    Future<void> open(WidgetTester t, String id) async {
      await t.pumpWidget(
        ProviderScope(
          child: MaterialApp(
            theme: buildTheme(Brightness.light, AppColors.seeds.first),
            // Khoá theo phòng: app mở phòng bằng router.push nên mỗi phòng là một màn mới, không tái dùng trạng thái
            home: ChatRoomPage(key: ValueKey(id), conversation: conv(id)),
          ),
        ),
      );
      for (var i = 0; i < 10; i++) {
        await t.pump(const Duration(milliseconds: 50));
      }
    }

    testWidgets('M01 nháp riêng theo phòng và tài khoản, không trộn', (t) async {
      ChatDrafts.write(store, 'me', 'c1', 'nháp phòng 1');
      ChatDrafts.write(store, 'người-khác', 'c2', 'nháp của tài khoản khác');
      await open(t, 'c1');
      expect(find.text('nháp phòng 1'), findsOneWidget);
      await open(t, 'c2');
      expect(find.text('nháp của tài khoản khác'), findsNothing);
      expect(ChatDrafts.read(store, 'me', 'c2'), '');
      await t.enterText(find.byType(TextField), 'đang gõ c2');
      await t.pump(const Duration(milliseconds: 500));
      expect(ChatDrafts.read(store, 'me', 'c2'), 'đang gõ c2');
      expect(ChatDrafts.read(store, 'me', 'c1'), 'nháp phòng 1');
      await t.pumpWidget(const SizedBox());
    });

    testWidgets('MI01/MI19 menu nhấn giữ theo quyền; tin thu hồi hiện placeholder, không lộ nội dung', (t) async {
      api.messages = [
        {
          'id': 'r1',
          'conversationId': 'c1',
          'senderId': 'u2',
          'type': 1,
          'content': 'Tin nhắn đã được thu hồi',
          'isRecalled': true,
          'serverReceivedAt': '2026-12-06T03:00:02Z',
        },
        {'id': 'm1', 'conversationId': 'c1', 'senderId': 'me', 'type': 1, 'content': 'Xem https://a.com', 'serverReceivedAt': '2026-12-06T03:00:01Z'},
      ];
      await open(t, 'c1');
      expect(find.text('Tin nhắn đã được thu hồi'), findsOneWidget);

      // Giữ → thanh cảm xúc sát tin (Trả lời / Thêm); "Thêm" mở các lệnh hợp lệ còn lại theo quyền
      await t.longPress(find.byType(LinkifiedText));
      await t.pumpAndSettle();
      expect(find.text('Trả lời'), findsOneWidget);
      await t.tap(find.text('Thêm'));
      await t.pumpAndSettle();
      for (final l in ['Sao chép', 'Chuyển tiếp', 'Xóa phía tôi', 'Thu hồi', 'Mở liên kết', 'Sao chép liên kết']) {
        expect(find.text(l), findsOneWidget, reason: l);
      }
      expect(find.text('Báo cáo / chặn'), findsNothing);
      expect(find.text('Trả lời'), findsNothing, reason: 'đã có sẵn trên thanh');
      await t.tapAt(const Offset(10, 10)); // đóng bảng
      await t.pumpAndSettle();
      // Chọn "Trả lời" trên thanh → khung trích dẫn trên ô soạn
      await t.longPress(find.byType(LinkifiedText));
      await t.pumpAndSettle();
      await t.tap(find.text('Trả lời'));
      await t.pumpAndSettle();
      expect(find.text('Trả lời Bạn'), findsOneWidget);
      await t.tap(find.byTooltip('Bỏ trả lời'));
      await t.pumpAndSettle();

      await t.longPress(find.text('Tin nhắn đã được thu hồi'));
      await t.pumpAndSettle();
      expect(find.text('Xóa phía tôi'), findsOneWidget);
      expect(find.text('Sao chép'), findsNothing);
      expect(find.text('Trả lời'), findsNothing);
      await t.pumpWidget(const SizedBox());
    });

    Map<String, dynamic> msg(int i, {String sender = 'u2'}) => {
      'id': 'm$i',
      'conversationId': 'c1',
      'senderId': sender,
      'type': 1,
      'content': 'Tin số $i',
      'serverReceivedAt': DateTime.utc(2026, 12, 6, 3).add(Duration(minutes: i * 10)).toIso8601String(),
    };

    testWidgets('M06/M07 đang đọc tin cũ: tin mới không đẩy lệch, hiện nút Tin mới; ở cuối: tin mới hiện ngay', (t) async {
      api.messages = [for (var i = 40; i >= 1; i--) msg(i)];
      await open(t, 'c1');
      expect(find.text('Tin số 40'), findsOneWidget);

      // Ở đáy → tin mới hiện ngay ở đáy
      services.realtime.debugEmit('MessageReceived', msg(41));
      await t.pump(const Duration(milliseconds: 500));
      expect(find.text('Tin số 41'), findsOneWidget);

      // Cuộn lên đọc tin cũ
      await t.drag(find.byType(CustomScrollView), const Offset(0, 900));
      await t.pumpAndSettle();
      final anchor = find.text('Tin số 25');
      expect(anchor, findsOneWidget);
      final before = t.getTopLeft(anchor);
      services.realtime.debugEmit('MessageReceived', msg(42));
      services.realtime.debugEmit('MessageReceived', msg(43));
      await t.pump(const Duration(milliseconds: 500));
      expect(t.getTopLeft(anchor), before, reason: 'chỗ đang đọc giữ nguyên');
      expect(find.text('2 tin mới'), findsOneWidget);

      // Ack / sự kiện lặp cùng Id không nhân đôi
      services.realtime.debugEmit('MessageReceived', msg(43));
      await t.pump(const Duration(milliseconds: 300));
      await t.tap(find.text('2 tin mới'));
      await t.pumpAndSettle();
      expect(find.text('Tin số 43'), findsOneWidget);
      expect(find.text('2 tin mới'), findsNothing);

      // Thu hồi realtime → placeholder; xoá phía tôi trên thiết bị khác → biến mất
      services.realtime.debugEmit('MessageUpdated', {...msg(43), 'type': 1, 'content': 'Tin nhắn đã được thu hồi', 'isRecalled': true});
      services.realtime.debugEmit('MessageHidden', {'conversationId': 'c1', 'messageId': 'm42'});
      await t.pump(const Duration(milliseconds: 300));
      expect(find.text('Tin số 43'), findsNothing);
      expect(find.text('Tin nhắn đã được thu hồi'), findsOneWidget);
      expect(find.text('Tin số 42'), findsNothing);
      await t.pumpWidget(const SizedBox());
      await t.pump(const Duration(seconds: 5));
    });

    testWidgets('M02/M03 gửi: một bản chờ trong hàng đợi; ack thay bản chờ, không nhân đôi', (t) async {
      await open(t, 'c1');
      await t.enterText(find.byType(TextField), 'xin chào');
      await t.pump();
      await t.tap(find.byTooltip('Gửi'));
      await t.pump(const Duration(milliseconds: 400));
      // Đúng một yêu cầu gửi; ack từ máy chủ thay bản chờ → chỉ một bong bóng, hàng đợi trống
      expect(api.calls.where((c) => c == 'POST /api/v1/conversations/c1/messages'), hasLength(1));
      expect(store.outbox().where((o) => o.kind == 'message'), isEmpty);
      expect(find.text('xin chào'), findsOneWidget);
      expect(find.bySemanticsLabel('Đang gửi'), findsNothing);
      expect(ChatDrafts.read(store, 'me', 'c1'), '', reason: 'gửi xong xoá nháp');
      await t.pumpWidget(const SizedBox());
      await t.pump(const Duration(seconds: 5)); // hết các hẹn giờ đồng bộ
    });
  });
}
