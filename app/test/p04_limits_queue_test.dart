// P0.4 (kế hoạch bảo mật §3): giới hạn công khai dùng chung, bộ đếm ký tự hiển thị, phân loại lỗi (kể cả trang HTML của proxy),
// backoff có giới hạn, giữ bản nháp, một mục lỗi không chặn hàng đợi, tải ảnh ≤ 3 song song, nén ảnh đúng một lần.
import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hive_ce/hive.dart';
import 'package:lht_money/core/limit_counter.dart';
import 'package:lht_money/data/api.dart';
import 'package:lht_money/data/image_prep.dart';
import 'package:lht_money/data/limits.dart';
import 'package:lht_money/data/local_store.dart';
import 'package:lht_money/data/models.dart';
import 'package:lht_money/data/post_draft.dart';
import 'package:lht_money/data/realtime.dart';
import 'package:lht_money/data/sync.dart';

/// Máy chủ giả: lỗi theo id (bài / tin / ảnh), đếm số ảnh tải song song.
class _Api extends ApiClient {
  _Api(super.store);
  final failFor = <String, ApiException>{};
  ApiException? failAll;
  final sent = <String>[];
  final uploaded = <String, Uint8List>{};
  final uploadCalls = <String>[];
  int active = 0, peak = 0;
  Duration uploadDelay = Duration.zero;
  bool pulled = false;
  bool acceptPush = false;
  final pushed = <({String entity, Map<String, dynamic> data})>[];

  @override
  bool get isLoggedIn => true;

  @override
  Future<T> post<T>(String path, [Object? body]) async {
    if (path == '/sync/push') {
      final changes = [for (final c in ((body as Map)['changes'] as List)) (entity: c['entity'] as String, data: Map<String, dynamic>.from(c['data'] as Map))];
      pushed.addAll(changes);
      return <String, dynamic>{
        'accepted': acceptPush ? [for (final c in changes) c.data['id']] : <String>[],
        'rejected': <dynamic>[],
      } as T;
    }
    final id = (body as Map)['id'] as String;
    sent.add(id);
    final e = failFor[id] ?? failAll;
    if (e != null) throw e;
    return <String, dynamic>{'id': id, 'conversationId': body['conversationId']} as T;
  }

  @override
  Future<T> get<T>(String path, {Map<String, dynamic>? query, CancelToken? cancelToken}) async {
    if (path == '/sync/pull') pulled = true;
    if (path == '/limits') throw ApiException('Không tìm thấy', status: 404); // máy chủ cũ → giữ mặc định
    return <String, dynamic>{'changes': <String, dynamic>{}, 'serverTime': '2026-12-23T00:00:00Z'} as T;
  }

  @override
  Future<Map<String, dynamic>> upload(String id, Uint8List bytes, String mime, String name, {ProgressCallback? onProgress, CancelToken? cancelToken}) async {
    uploadCalls.add(id);
    active++;
    if (active > peak) peak = active;
    try {
      await Future<void>.delayed(uploadDelay);
      onProgress?.call(bytes.length, bytes.length);
      final e = failFor[id] ?? failAll;
      if (e != null) throw e;
      uploaded[id] = bytes;
      return {'id': id};
    } finally {
      active--;
    }
  }
}

/// Đường truyền HTTP giả cho ApiClient thật (kiểm tra dịch lỗi end-to-end).
class _Adapter implements HttpClientAdapter {
  _Adapter(this.status, this.body, {this.headers = const {}});
  final int status;
  final String body;
  final Map<String, List<String>> headers;
  @override
  Future<ResponseBody> fetch(RequestOptions options, Stream<Uint8List>? requestStream, Future<void>? cancelFuture) async =>
      ResponseBody.fromString(body, status, headers: headers);
  @override
  void close({bool force = false}) {}
}

DioException _dioError(int status, Object? data, {Map<String, List<String>> headers = const {}}) {
  final req = RequestOptions(path: '/x');
  return DioException(
    requestOptions: req,
    type: DioExceptionType.badResponse,
    response: Response(requestOptions: req, statusCode: status, data: data, headers: Headers.fromMap(headers)),
  );
}

void main() {
  // ============================================================ Hợp đồng giới hạn + đếm ký tự
  group('Giới hạn công khai', () {
    test('mặc định Dart khớp hợp đồng chung docs/security/public-limits.json (backend + web cũng test với tệp này)', () {
      final contract = jsonDecode(File('../docs/security/public-limits.json').readAsStringSync());
      expect(PublicLimits.defaults.toJson(), contract);
    });

    test('đọc bản máy chủ; trường thiếu / sai / ≤ 0 → giữ mặc định', () {
      final l = PublicLimits.fromJson({
        'post': {'maxChars': 3000, 'maxPhotos': -1},
        'search': {'maxChars': 'x'},
        'message': {'maxChars': 2500},
      });
      expect(l.postMaxChars, 3000);
      expect(l.postMaxPhotos, 10);
      expect(l.searchMaxChars, 200);
      expect(l.messageMaxChars, 2500);
      expect(l.uploadMaxImageBytes, 5 * 1024 * 1024);
    });

    test('đếm ký tự hiển thị (cùng bộ mẫu HANDOVER 9.10): tiếng Việt NFC / NFD, emoji ZWJ, cờ, màu da', () {
      expect(graphemeLength(''), 0);
      expect(graphemeLength('\u1EC7'), 1, reason: 'ệ dựng sẵn (NFC)');
      expect(graphemeLength('e\u0323\u0302'), 1, reason: 'ệ tổ hợp (NFD)');
      expect(graphemeLength('👨‍👩‍👧‍👦'), 1);
      expect(graphemeLength('🇻🇳'), 1);
      expect(graphemeLength('👍🏽'), 1);
      expect(graphemeLength('Tiếng Việt'), 10);
      expect(graphemeLength('Vi\u1EC7t e\u0323\u0302 👨‍👩‍👧‍👦🇻🇳👍🏽'), 10);
      // Đúng trần / vượt 1 với chuỗi trộn
      const unit = 'e\u0323\u0302👨‍👩‍👧‍👦'; // 2 ký tự hiển thị, 13 đơn vị UTF-16
      expect(graphemeLength(unit * 2500), 5000);
      expect(graphemeLength('${unit * 2500}🇻🇳'), 5001);
    });
  });

  testWidgets('bộ đếm cạnh ô nhập: đếm emoji / tiếng Việt, vượt trần → đỏ, KHÔNG cắt chữ', (t) async {
    final c = TextEditingController();
    await t.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Column(
            children: [
              TextField(controller: c),
              LimitCounter(controller: c, max: 1000),
            ],
          ),
        ),
      ),
    );
    expect(find.text('0/1.000'), findsOneWidget);
    await t.enterText(find.byType(TextField), 'Việt 👨‍👩‍👧‍👦🇻🇳');
    await t.pump();
    expect(find.text('7/1.000'), findsOneWidget);
    final long = '${'ệ' * 999}👍🏽🇻🇳';
    await t.enterText(find.byType(TextField), long);
    await t.pump();
    final txt = t.widget<Text>(find.text('1.001/1.000'));
    expect(txt.style!.color, Theme.of(t.element(find.byType(TextField))).colorScheme.error);
    expect(c.text, long, reason: 'không bao giờ cắt chữ của người dùng');
    expect(overLimitMessage('Bình luận', 1001, 1000), contains('1.001/1.000'));
  });

  testWidgets('bộ đếm ô chat chỉ hiện khi gần chạm trần', (t) async {
    final c = TextEditingController();
    await t.pumpWidget(
      MaterialApp(
        home: Scaffold(body: LimitCounter(controller: c, max: 4000, showFrom: 3200)),
      ),
    );
    c.text = 'x' * 3199;
    await t.pump();
    expect(find.byKey(const ValueKey('limitCounter')), findsNothing);
    c.text = '😀' * 4001;
    await t.pump();
    expect(find.text('4.001/4.000'), findsOneWidget);
  });

  // ============================================================ Phân loại lỗi
  group('Phân loại lỗi', () {
    test('bảng kế hoạch: 413 / 415 / 422 / 403 / 404 vĩnh viễn; 429 / 503 tạm thời', () {
      for (final s in [413, 415, 422, 403, 404, 400, 409]) {
        expect(ApiException.classify(status: s), ErrorKind.permanent, reason: '$s');
      }
      for (final s in [429, 503, 502, 504, 500, 408, 425]) {
        expect(ApiException.classify(status: s), ErrorKind.temporary, reason: '$s');
      }
      expect(ApiException.classify(offline: true), ErrorKind.offline);
      expect(ApiException.classify(canceled: true), ErrorKind.canceled);
    });

    test('413 HTML của NGINX (không phải JSON) → vĩnh viễn, câu báo rõ, mã ổn định', () {
      final e = ApiClient.toApiException(_dioError(413, '<html><head><title>413 Request Entity Too Large</title></head><body>nginx</body></html>'));
      expect(e.status, 413);
      expect(e.code, 'PAYLOAD_TOO_LARGE');
      expect(e.kind, ErrorKind.permanent);
      expect(e.message, isNot(contains('<')));
    });

    test('502 / 503 HTML của proxy → tạm thời, đọc Retry-After', () {
      final e502 = ApiClient.toApiException(_dioError(502, '<html>Bad Gateway</html>'));
      expect(e502.kind, ErrorKind.temporary);
      final e503 = ApiClient.toApiException(
        _dioError(
          503,
          '',
          headers: {
            'retry-after': ['17'],
          },
        ),
      );
      expect(e503.kind, ErrorKind.temporary);
      expect(e503.retryAfter, const Duration(seconds: 17));
    });

    test('429 JSON: câu báo = details khoá đầu; Retry-After dạng HTTP-date; thiếu header → details.retryAfterSeconds', () {
      final body = {
        'success': false,
        'error': {
          'code': 'RATE_LIMITED',
          'message': 'x',
          'details': {'request': 'Bạn thao tác quá nhanh', 'retryAfterSeconds': 42},
        },
      };
      final e = ApiClient.toApiException(_dioError(429, body));
      expect(e.message, 'Bạn thao tác quá nhanh');
      expect(e.code, 'RATE_LIMITED');
      expect(e.retryAfter, const Duration(seconds: 42));
      expect(parseRetryAfter('Wed, 23 Dec 2026 17:00:30 GMT', now: DateTime.utc(2026, 12, 23, 17)), const Duration(seconds: 30));
      expect(parseRetryAfter('Wed, 23 Dec 2026 16:00:00 GMT', now: DateTime.utc(2026, 12, 23, 17)), Duration.zero);
      expect(parseRetryAfter('-3'), isNull);
      expect(parseRetryAfter('soon'), isNull);
    });

    test('422 CONTENT_TOO_LONG → vĩnh viễn, giữ fieldErrors', () {
      final e = ApiClient.toApiException(
        _dioError(422, {
          'success': false,
          'error': {
            'code': 'CONTENT_TOO_LONG',
            'message': 'x',
            'details': {'content': 'Nội dung tối đa 5000 ký tự', 'limit': 5000},
          },
        }),
      );
      expect(e.kind, ErrorKind.permanent);
      expect(e.fieldErrors['content'], 'Nội dung tối đa 5000 ký tự');
    });

    test('qua ApiClient thật: 413 HTML và 200 HTML (cổng wifi) không làm vỡ luồng bằng TypeError', () async {
      await Hive.close();
      final dir = await Directory.systemTemp.createTemp('lht_p04_api');
      Hive.init(dir.path);
      final store = LocalStore();
      await store.initForTest(filesDir: '${dir.path}/f');
      final api = ApiClient(store)
        ..testAdapter = _Adapter(
          413,
          '<html>too large</html>',
          headers: {
            'content-type': ['text/html'],
          },
        );
      await expectLater(
        api.post<Map<String, dynamic>>('/posts', {'id': 'p'}),
        throwsA(isA<ApiException>().having((e) => e.code, 'code', 'PAYLOAD_TOO_LARGE').having((e) => e.transient, 'transient', isFalse)),
      );
      api.testAdapter = _Adapter(
        200,
        '<html>login</html>',
        headers: {
          'content-type': ['text/html'],
        },
      );
      await expectLater(api.get<Map<String, dynamic>>('/limits'), throwsA(isA<ApiException>().having((e) => e.transient, 'transient', isTrue)));
      await Hive.close();
    });
  });

  test('backoff: tăng gấp đôi, trần 5 phút, jitter ±20%, Retry-After không bị rút ngắn (tối đa 24 giờ)', () {
    expect(SyncEngine.retryDelay(1), const Duration(seconds: 2));
    expect(SyncEngine.retryDelay(9), const Duration(minutes: 5));
    expect(SyncEngine.retryDelay(50), const Duration(minutes: 5));
    expect(SyncEngine.retryDelay(9, jitter: 1).inMilliseconds, (300000 * 1.2).round());
    expect(SyncEngine.retryDelay(9, jitter: -1).inMilliseconds, (300000 * 0.8).round());
    expect(SyncEngine.retryDelay(1, retryAfter: const Duration(seconds: 90)), const Duration(seconds: 90));
    expect(SyncEngine.retryDelay(1, retryAfter: const Duration(days: 2)), const Duration(hours: 24));
  });

  test('RateGate: 5 / giây, suất thứ 6 chờ đúng tới khi lượt cũ nhất rời cửa sổ', () async {
    var now = DateTime(2026, 12, 23);
    final waits = <Duration>[];
    final g = RateGate(
      5,
      const Duration(seconds: 1),
      now: () => now,
      sleep: (d) async {
        waits.add(d);
        now = now.add(d);
      },
    );
    for (var i = 0; i < 5; i++) {
      await g.acquire();
    }
    expect(waits, isEmpty);
    await g.acquire();
    expect(waits, [const Duration(seconds: 1)]);
  });

  testWidgets('"đang gõ" ≤ 2 / giây, gộp phần dư và luôn gửi trạng thái cuối', (t) async {
    var now = DateTime(2026, 12, 23);
    final rt = Realtime()..typingGate = RateGate(2, const Duration(seconds: 1), now: () => now);
    final sent = <bool>[];
    rt.debugSendTyping = (_, v) async => sent.add(v);
    for (var i = 0; i < 10; i++) {
      await rt.typing('c1', i.isEven);
    }
    expect(sent, [true, false], reason: '2 sự kiện đầu đi ngay, phần dư bị gộp');
    now = now.add(const Duration(seconds: 1));
    await t.pump(const Duration(seconds: 1));
    expect(sent, [true, false, false], reason: 'chỉ trạng thái cuối (ngừng gõ) được gửi khi có suất');
  });

  // ============================================================ Hàng đợi / upload
  group('Hàng đợi và upload', () {
    late Directory dir;
    late LocalStore store;
    late _Api api;
    late SyncEngine engine;

    setUp(() async {
      await Hive.close();
      dir = await Directory.systemTemp.createTemp('lht_p04');
      Hive.init(dir.path);
      store = LocalStore();
      await store.initForTest(filesDir: '${dir.path}/f');
      api = _Api(store);
      engine = SyncEngine(store, api);
      store.setMeta('lastUserId', 'u1');
      store.put(E.accounts, {'name': 'Ví', 'type': 1, 'currencyCode': 'VND', 'openingBalance': 0});
    });

    tearDown(() async {
      engine.dispose();
      await Hive.close();
    });

    Future<String> addPhoto(int n) async {
      final id = store.addFile(Uint8List.fromList(List.filled(n, 7)), 'image/jpeg');
      await store.readUploadBytes(id); // đợi ghi xong
      return id;
    }

    void enqueuePost(String id, {List<String> photos = const []}) {
      PostDrafts.save(store, 'u1', PostDraft(content: 'Bài $id', photos: photos, pendingId: id));
      store.enqueue('post', {'id': id, 'content': 'Bài $id', 'photoFileIds': photos});
    }

    for (final (name, err) in [
      ('413 HTML', nonJsonError(413)),
      ('422 CONTENT_TOO_LONG', ApiException('Nội dung tối đa 5000 ký tự', status: 422, code: 'CONTENT_TOO_LONG')),
    ]) {
      test('bài bị từ chối $name: bỏ khỏi hàng gửi, bản nháp CÒN NGUYÊN để khôi phục, không gửi lại', () async {
        enqueuePost('p1');
        api.failFor['p1'] = err;
        await engine.sync();
        expect(store.outbox(), isEmpty);
        final d = PostDrafts.load(store, 'u1')!;
        expect(d.content, 'Bài p1');
        expect(PostDrafts.failed(store, d), isTrue);
        await engine.sync();
        expect(api.sent, ['p1'], reason: 'lỗi vĩnh viễn không tự gửi lại');
      });
    }

    test('bài gặp 429: giữ trong hàng đợi + bản nháp, hẹn đúng Retry-After, gửi lại cùng Id', () async {
      enqueuePost('p1');
      api.failFor['p1'] = ApiException('Quá nhanh', status: 429, code: 'RATE_LIMITED', retryAfter: const Duration(seconds: 30));
      await engine.sync();
      expect(store.outbox().single.id, 'p1');
      expect(PostDrafts.load(store, 'u1')!.content, 'Bài p1');
      expect(engine.outboxRetryAtFor('p1')!.difference(DateTime.now()).inSeconds, inInclusiveRange(28, 30));
      await engine.sync(manual: false);
      expect(api.sent, ['p1'], reason: 'chưa tới giờ thì không gửi');
      api.failFor.clear();
      await engine.sync();
      expect(api.sent, ['p1', 'p1']);
      expect(PostDrafts.load(store, 'u1'), isNull, reason: 'gửi xong mới xoá bản nháp');
    });

    test('tin nhắn: một mục lỗi tạm thời chỉ giữ chân tin sau nó cùng phòng; phòng khác và bài viết vẫn gửi', () async {
      store.enqueue('message', {'id': 'm1', 'conversationId': 'c1', 'content': 'a'});
      store.enqueue('message', {'id': 'm2', 'conversationId': 'c1', 'content': 'b'});
      store.enqueue('message', {'id': 'm3', 'conversationId': 'c2', 'content': 'c'});
      enqueuePost('p1');
      api.failFor['m1'] = ApiException('Bận', status: 503);
      await engine.sync();
      expect(api.sent, ['m1', 'm3', 'p1']);
      expect(store.outbox().map((o) => o.id), ['m1', 'm2'], reason: 'thứ tự trong phòng c1 giữ nguyên');
      expect(api.pulled, isTrue, reason: 'lượt đồng bộ vẫn chạy hết');
    });

    test('lỗi tạm thời mãi: dừng sau ${ClientLimits.maxAttempts} lần — tin thành "lỗi" (Gửi lại / Hủy, cùng Id), không thử vô hạn', () async {
      store.enqueue('message', {'id': 'm1', 'conversationId': 'c1', 'content': 'a'});
      api.failAll = ApiException('Bận', status: 503);
      for (var i = 0; i < ClientLimits.maxAttempts + 3; i++) {
        await engine.sync(); // bấm đồng bộ liên tục (bỏ qua thời gian chờ) — vẫn không vượt trần số lần
      }
      expect(api.sent.length, ClientLimits.maxAttempts);
      final failed = store.outbox().single;
      expect(failed.kind, 'message_failed');
      expect(failed.payload['id'], 'm1');
      expect(failed.payload['content'], 'a', reason: 'không mất dữ liệu');
      expect(engine.outboxRetryAt, isNull);
    });

    test('người dùng huỷ bài đang chờ gửi lại: bỏ khỏi hàng đợi, bản nháp vẫn còn', () async {
      enqueuePost('p1');
      api.failAll = ApiException('Bận', status: 503);
      await engine.sync();
      engine.cancelOutbox('p1');
      expect(store.outbox(), isEmpty);
      expect(engine.outboxRetryAt, isNull);
      expect(PostDrafts.load(store, 'u1')!.content, 'Bài p1');
      await engine.sync();
      expect(api.sent, ['p1']);
    });

    test('10 ảnh: tối đa 3 ảnh tải song song, tất cả lên đủ', () async {
      final ids = [for (var i = 0; i < 10; i++) await addPhoto(1000 + i)];
      api.uploadDelay = const Duration(milliseconds: 20);
      await engine.sync();
      expect(api.uploaded.keys.toSet(), ids.toSet());
      expect(api.peak, ClientLimits.uploadConcurrency);
      expect(engine.debugPeakUploads, lessThanOrEqualTo(3));
      expect(store.pendingUploads(), isEmpty);
    });

    test('ảnh lỗi không chặn ảnh khác: 413 HTML → lỗi riêng ảnh đó; 503 → hẹn lại riêng; lượt đồng bộ vẫn chạy hết', () async {
      final bad = await addPhoto(10);
      final busy = await addPhoto(11);
      final ok = await addPhoto(12);
      api.failFor[bad] = nonJsonError(413);
      api.failFor[busy] = ApiException('Bận', status: 503, retryAfter: const Duration(seconds: 20));
      await engine.sync();
      expect(api.uploaded.keys, [ok]);
      expect(store.uploadRejected(bad), isTrue);
      expect(store.uploadError(busy), isNull);
      expect(store.uploadRetry(busy).n, 1);
      expect(api.pulled, isTrue);
      expect(store.isPendingUpload(bad), isTrue, reason: 'ảnh vẫn giữ trên máy');
      // Lượt tự động: ảnh bị từ chối không gửi lại, ảnh 503 chưa tới giờ
      api.uploadCalls.clear();
      await engine.sync(manual: false);
      expect(api.uploadCalls, isEmpty);
    });

    test('ảnh giao dịch gặp 429: giao dịch khác vẫn đồng bộ, ảnh giữ nguyên Id, chỉ thử lại sau Retry-After, thành công không tạo file trùng', () async {
      api.acceptPush = true;
      final acc = store.all(E.accounts).first['id'] as String;
      Map<String, dynamic> tx(int amount) => store.put(E.transactions, {
        'type': 1,
        'amount': amount,
        'currencyCode': 'VND',
        'accountId': acc,
        'occurredAt': DateTime.now().toUtc().toIso8601String(),
      });
      final withPhoto = tx(50000)['id'] as String;
      final plain = tx(20000)['id'] as String;
      final photo = await addPhoto(30);
      final att = store.put(E.attachments, {'ownerType': AttachmentOwner.transaction, 'ownerId': withPhoto, 'fileId': photo})['id'] as String;
      api.failFor[photo] = ApiException('Bạn tải ảnh quá nhanh', status: 429, code: 'RATE_LIMITED', retryAfter: const Duration(seconds: 30));

      final before = DateTime.now();
      await engine.sync(manual: false);
      Set<String> pushedIds(String entity) => {
        for (final c in api.pushed)
          if (c.entity == entity) c.data['id'] as String,
      };
      // Lượt đồng bộ KHÔNG dừng: cả hai giao dịch (kể cả giao dịch có ảnh) đã lên, đã pull
      expect(pushedIds(E.transactions), containsAll([withPhoto, plain]));
      expect(api.pulled, isTrue);
      // Liên kết ảnh được giữ lại tới khi file lên máy chủ; ảnh vẫn chờ với ĐÚNG Id cũ
      expect(pushedIds(E.attachments), isNot(contains(att)));
      expect(api.uploadCalls, [photo]);
      expect(store.isPendingUpload(photo), isTrue);
      expect(store.uploadError(photo), isNull, reason: '429 là lỗi tạm thời, không phải lỗi hẳn');
      expect(store.uploadRejected(photo), isFalse);
      expect(store.uploadRetry(photo).n, 1);
      expect(store.uploadRetry(photo).at!.difference(before).inSeconds, greaterThanOrEqualTo(29), reason: 'không thử sớm hơn Retry-After');

      // Lượt tự động trước mốc hẹn: không gửi lại ảnh
      api.failFor.remove(photo);
      await engine.sync(manual: false);
      expect(api.uploadCalls, [photo]);

      // Hết thời gian chờ → gửi lại CÙNG Id, thành công một lần, rồi liên kết ảnh lên
      store.markUploadRetry(photo, store.uploadRetry(photo).n, DateTime.now().subtract(const Duration(seconds: 1)));
      await engine.sync(manual: false);
      expect(api.uploadCalls, [photo, photo]);
      expect(api.uploaded.keys.toList(), [photo], reason: 'chỉ một file trên máy chủ, cùng Id');
      expect(store.pendingUploads(), isEmpty);
      final sentAtt = api.pushed.where((c) => c.entity == E.attachments && c.data['id'] == att).toList();
      expect(sentAtt, hasLength(1));
      expect(sentAtt.single.data['fileId'], photo);
      expect(store.all(E.attachments).where((a) => a['ownerId'] == withPhoto), hasLength(1), reason: 'không tạo liên kết ảnh trùng');

      // Lượt sau: không gửi lại ảnh đã lên
      await engine.sync(manual: false);
      expect(api.uploadCalls, [photo, photo]);
    });

    test('ảnh 503 mãi: sau ${ClientLimits.maxAttempts} lần thì dừng (đánh dấu lỗi, bấm thử lại mới gửi tiếp)', () async {
      final id = await addPhoto(10);
      api.failAll = ApiException('Bận', status: 503);
      for (var i = 0; i < ClientLimits.maxAttempts + 2; i++) {
        await engine.sync(manual: false);
        // giả thời gian trôi qua mốc hẹn
        if (store.uploadRetry(id).at != null) store.markUploadRetry(id, store.uploadRetry(id).n, DateTime.now().subtract(const Duration(seconds: 1)));
      }
      expect(api.uploadCalls.length, ClientLimits.maxAttempts);
      expect(store.uploadError(id), contains('đã thử'));
      expect(store.uploadRejected(id), isFalse);
      expect(store.isPendingUpload(id), isTrue);
    });

    test('bài có ảnh bị từ chối 413 → bài không gửi, bản nháp còn; ảnh khác của bài vẫn lên', () async {
      final bad = await addPhoto(10);
      final ok = await addPhoto(11);
      api.failFor[bad] = nonJsonError(413);
      enqueuePost('p1', photos: [bad, ok]);
      await engine.sync();
      expect(api.sent, isEmpty, reason: 'không đăng bài thiếu ảnh');
      expect(api.uploaded.keys, [ok]);
      expect(store.outbox(), isEmpty);
      expect(PostDrafts.failed(store, PostDrafts.load(store, 'u1')!), isTrue);
    });

    test('ảnh > 5 MiB: nén ĐÚNG MỘT lần lúc chọn; gửi lại dùng bản nén đã lưu; ảnh gốc vẫn trên máy', () async {
      var calls = 0;
      final original = Uint8List.fromList([0xFF, 0xD8, 0xFF, ...List.filled(6 * 1024 * 1024, 1)]);
      final small = Uint8List.fromList([0xFF, 0xD8, 0xFF, ...List.filled(1000, 2)]);
      Future<Uint8List?> fake(Uint8List b, int max) async {
        calls++;
        return small;
      }

      final p = await prepareImageForUpload(original, mime: 'image/jpeg', reencode: fake);
      expect(p.compressed, isTrue);
      expect(calls, 1);
      final id = store.addFile(original, 'image/jpeg', uploadBytes: p.bytes, uploadMime: p.mime);
      expect(store.isCompressedUpload(id), isTrue);
      expect(store.uploadSize(id), small.length);
      api.failFor[id] = ApiException('Bận', status: 503);
      await engine.sync();
      api.failFor.clear();
      await engine.sync();
      expect(api.uploadCalls, [id, id]);
      expect(api.uploaded[id], small, reason: 'gửi lại đúng bản nén cũ');
      expect(calls, 1, reason: 'không nén lại khi gửi lại');
      expect((await store.readFile(id))!.length, original.length, reason: 'ảnh gốc giữ trên máy');
    });

    test('ảnh ≤ 5 MiB giữ nguyên byte (HEIC / GIF không bị đổi), định dạng theo chữ ký; quá lớn không nén được → không thêm', () async {
      var calls = 0;
      Future<Uint8List?> fake(Uint8List b, int max) async {
        calls++;
        return null;
      }

      final heic = Uint8List.fromList([0, 0, 0, 24, ...'ftypheic'.codeUnits, ...List.filled(500, 3)]);
      final gif = Uint8List.fromList([...'GIF89a'.codeUnits, ...List.filled(500, 4)]);
      final h = await prepareImageForUpload(heic, mime: 'image/jpeg', reencode: fake);
      expect((h.compressed, h.mime, identical(h.bytes, heic)), (false, 'image/heic', true));
      final g = await prepareImageForUpload(gif, reencode: fake);
      expect((g.compressed, g.mime), (false, 'image/gif'));
      expect(calls, 0);
      final huge = Uint8List.fromList([...'GIF89a'.codeUnits, ...List.filled(5 * 1024 * 1024, 4)]);
      final x = await prepareImageForUpload(huge, reencode: fake);
      expect(x.tooLarge, isTrue);
      expect(calls, 0, reason: 'GIF vượt trần bị từ chối trước khi nén (giữ chuyển động) — xem gif_prep_test.dart');
      final png = Uint8List.fromList([0x89, 0x50, 0x4E, 0x47, ...List.filled(5 * 1024 * 1024, 4)]);
      expect((await prepareImageForUpload(png, reencode: fake)).tooLarge, isTrue);
      expect(calls, 1, reason: 'ảnh tĩnh quá lớn vẫn thử nén như cũ');
    });
  });
}
