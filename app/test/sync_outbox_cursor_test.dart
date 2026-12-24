// Mục 2–3 kế hoạch đồng bộ: cursor pull chỉ tiến sau khi dữ liệu đã lưu; hàng đợi bài viết / tin nhắn không mất khi lỗi tạm thời.
import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:dio/dio.dart' show CancelToken;
import 'package:flutter_test/flutter_test.dart';
import 'package:hive_ce/hive.dart';
import 'package:lht_money/data/api.dart';
import 'package:lht_money/data/local_store.dart';
import 'package:lht_money/data/sync.dart';

/// API giả: /posts và /messages trả theo [failWith] (null = thành công, idempotent theo id như máy chủ thật).
class _FakeApi extends ApiClient {
  _FakeApi(super.store);
  ApiException? failWith;
  final sent = <String>[]; // id mỗi lần gửi (kể cả gửi lại)
  final created = <String>{}; // máy chủ đã ghi (theo id)
  bool loseResponse = false; // máy chủ ghi xong nhưng phản hồi mất (timeout)
  final pulls = <Map<String, dynamic>?>[];
  Map<String, dynamic> pullResponse = {'changes': <String, dynamic>{}, 'serverTime': '2026-12-11T00:00:00Z', 'cursor': 'rv1:10'};

  @override
  bool get isLoggedIn => true;

  @override
  Future<T> post<T>(String path, [Object? body]) async {
    if (path == '/sync/push') return <String, dynamic>{'accepted': <String>[], 'rejected': <dynamic>[]} as T;
    final id = (body as Map)['id'] as String;
    sent.add(id);
    if (failWith != null) throw failWith!;
    created.add(id); // gửi lại cùng id → máy chủ trả bản đã có, không tạo thêm
    if (loseResponse) {
      loseResponse = false;
      throw ApiException('timeout', offline: true);
    }
    return <String, dynamic>{'id': id} as T;
  }

  @override
  Future<T> get<T>(String path, {Map<String, dynamic>? query, CancelToken? cancelToken}) async {
    if (path == '/sync/pull') {
      pulls.add(query);
      return pullResponse as T;
    }
    return <String, dynamic>{} as T;
  }
}

void main() {
  late Directory dir;
  late LocalStore store;
  late _FakeApi api;
  late SyncEngine engine;
  late DateTime clock; // giờ đứng yên trong mỗi ca: máy chậm không làm hết thời gian chờ thử lại

  Future<void> open() async {
    Hive.init(dir.path);
    store = LocalStore();
    await store.initForTest(filesDir: '${dir.path}/f');
    api = _FakeApi(store);
    engine = SyncEngine(store, api)
      ..now = (() => clock)
      // Các ca tự gọi sync(); hẹn giờ thật mà nổ giữa ca (hoặc sau khi đóng box) thì kết quả tuỳ tốc độ máy.
      ..newTimer = (_, run) => Timer(const Duration(days: 1), run);
  }

  setUp(() async {
    clock = DateTime.now();
    dir = await Directory.systemTemp.createTemp('lht_sync_outbox');
    await open();
    store.setMeta('lastUserId', 'u1');
    store.put(E.appSettings, {'baseCurrencyCode': 'VND', 'financeMonthStartDay': 1});
    // Máy đã có dữ liệu → pull theo cursor/since (máy trống luôn kéo toàn bộ)
    store.put(E.accounts, {'name': 'Ví', 'type': 1, 'currencyCode': 'VND', 'openingBalance': 0});
  });

  tearDown(() async {
    engine.dispose(); // huỷ hẹn giờ thử lại trước khi đóng box
    await Hive.close();
    await dir.delete(recursive: true);
  });

  void enqueueMessage(String id) => store.enqueue('message', {'id': id, 'conversationId': 'c1', 'content': 'hi $id'});

  group('Hàng đợi (mục 3)', () {
    for (final (name, err) in [
      ('503', ApiException('Lỗi máy chủ (503)', status: 503, retryAfter: const Duration(seconds: 7))),
      ('500', ApiException('Lỗi máy chủ (500)', status: 500)),
      ('429', ApiException('Thao tác quá nhanh', status: 429)),
      ('408', ApiException('timeout', status: 408)),
      ('mất mạng / timeout', ApiException('Không kết nối được máy chủ', offline: true)),
    ]) {
      test('$name: giữ tin nhắn, hẹn thử lại, gửi lại đúng id', () async {
        enqueueMessage('m1');
        enqueueMessage('m2');
        api.failWith = err;
        await engine.sync();
        expect(store.outbox().map((e) => e.id), ['m1', 'm2'], reason: 'không mất, không đảo thứ tự');
        expect(api.sent, ['m1'], reason: 'dừng ở mục đầu, không gửi vượt');
        expect(engine.outboxRetryAt, isNotNull);
        if (err.retryAfter != null) {
          final wait = engine.outboxRetryAt!.difference(clock);
          expect(wait.inSeconds, inInclusiveRange(5, 7), reason: 'theo Retry-After');
        }
        // Lượt tự động trong thời gian chờ không gửi
        api.failWith = null;
        await engine.sync(manual: false);
        expect(api.sent, ['m1']);
        // Bấm đồng bộ → gửi ngay, đủ, đúng id
        await engine.sync();
        expect(api.sent, ['m1', 'm1', 'm2']);
        expect(store.outbox(), isEmpty);
        expect(engine.outboxRetryAt, isNull);
      });
    }

    test('lỗi nghiệp vụ 4xx: tin nhắn thành message_failed, bài viết bỏ khỏi hàng gửi', () async {
      enqueueMessage('m1');
      api.failWith = ApiException('Bạn đã bị chặn', status: 400, code: 'BLOCKED');
      await engine.sync();
      expect(store.outbox().single.kind, 'message_failed');
      expect(engine.outboxRetryAt, isNull);
    });

    test('máy chủ đã ghi nhưng phản hồi mất: gửi lại cùng id, không tạo bản trùng', () async {
      enqueueMessage('m1');
      api.loseResponse = true;
      await engine.sync();
      expect(store.outbox().single.id, 'm1');
      expect(api.created, {'m1'});
      await engine.sync();
      expect(api.sent, ['m1', 'm1']);
      expect(api.created, {'m1'}, reason: 'máy chủ chỉ có 1 bản');
      expect(store.outbox(), isEmpty);
    });

    test('tắt app khi đang chờ thử lại: hàng đợi và lịch thử lại còn nguyên', () async {
      enqueueMessage('m1');
      store.enqueue('post', {'id': 'p1', 'content': 'bài', 'photoFileIds': <String>[]});
      api.failWith = ApiException('Lỗi máy chủ (502)', status: 502);
      await engine.sync();
      expect(store.outbox().map((e) => e.id), ['m1', 'p1']);
      expect(api.sent, ['m1', 'p1'], reason: 'bài viết là làn riêng: không bị tin nhắn lỗi giữ chân (P0.4)');
      engine.dispose();
      await Hive.close();
      await open(); // "mở lại app"
      expect(store.outbox().map((e) => e.id), ['m1', 'p1']);
      expect(engine.outboxRetryAt, isNotNull);
      await engine.sync();
      expect(api.sent, ['m1', 'p1']);
      expect(store.outbox(), isEmpty);
    });

    test('người dùng gửi tin mới trong lúc chờ backoff → thử ngay; lỗi tiếp thì backoff tăng', () async {
      enqueueMessage('m1');
      api.failWith = ApiException('Lỗi máy chủ (503)', status: 503);
      await engine.sync(manual: false);
      expect(engine.outboxRetryAt, isNotNull);
      enqueueMessage('m2');
      expect(engine.outboxRetryAt, isNull);
      await engine.sync(manual: false);
      expect(api.sent, ['m1', 'm1']);
      expect(jsonDecode(store.meta('outboxRetry')!)['items']['m1']['n'], 2);
    });

    test('đổi tài khoản: mục của tài khoản cũ không gửi dưới phiên mới', () async {
      enqueueMessage('m1'); // của u1
      store.setMeta('lastUserId', 'u2');
      enqueueMessage('m2'); // của u2
      await engine.sync();
      expect(api.sent, ['m2']);
      expect(store.outbox(), isEmpty);
    });

    test('backoff: 2s, 4s, 8s … tối đa 5 phút; Retry-After ưu tiên', () {
      expect(SyncEngine.retryDelay(1), const Duration(seconds: 2));
      expect(SyncEngine.retryDelay(3), const Duration(seconds: 8));
      expect(SyncEngine.retryDelay(20), const Duration(minutes: 5));
      expect(SyncEngine.retryDelay(1, retryAfter: const Duration(seconds: 30)), const Duration(seconds: 30));
      // P0.4: Retry-After được tôn trọng đúng giá trị (vd hết hạn mức ngày tới 0 giờ), chỉ chặn ở 24 giờ
      expect(SyncEngine.retryDelay(1, retryAfter: const Duration(hours: 1)), const Duration(hours: 1));
      expect(SyncEngine.retryDelay(1, retryAfter: const Duration(days: 3)), const Duration(hours: 24));
    });

    test('ApiException.transient', () {
      expect(ApiException('x', status: 503).transient, isTrue);
      expect(ApiException('x', status: 425).transient, isTrue);
      expect(ApiException('x', offline: true).transient, isTrue);
      expect(ApiException('x', status: 400).transient, isFalse);
      expect(ApiException('x', status: 403).transient, isFalse);
      expect(ApiException('x', status: 409).transient, isFalse);
    });
  });

  group('Cursor pull (mục 2)', () {
    test('gửi cursor + since, lưu cursor mới sau khi dữ liệu đã ghi', () async {
      await engine.sync();
      expect(store.meta('syncCursor'), 'rv1:10');
      api.pullResponse = {
        'changes': {
          E.accounts: [
            {'id': 'a1', 'name': 'Ví', 'type': 1, 'currencyCode': 'VND', 'openingBalance': 0, 'updatedAt': '2026-12-11T00:00:01Z'},
          ],
        },
        'serverTime': '2026-12-11T00:00:05Z',
        'cursor': 'rv1:20',
      };
      await engine.sync();
      expect(api.pulls.last, {'cursor': 'rv1:10', 'since': '2026-12-11T00:00:00Z', 'limit': SyncEngine.pullPageSize});
      // Mở lại từ đĩa: bản ghi và cursor đều còn
      engine.dispose();
      await Hive.close();
      await open();
      expect(store.get(E.accounts, 'a1'), isNotNull);
      expect(store.meta('syncCursor'), 'rv1:20');
      expect(store.meta('lastPulledAt'), '2026-12-11T00:00:05Z');
    });

    test('máy chủ cũ (không trả cursor) → chỉ dùng since', () async {
      store.setMeta('syncCursor', 'rv1:5');
      store.setMeta('lastPulledAt', '2026-12-10T00:00:00Z');
      api.pullResponse = {'changes': <String, dynamic>{}, 'serverTime': '2026-12-11T00:00:00Z'};
      await engine.sync();
      expect(store.meta('syncCursor'), isNull);
      await engine.sync();
      expect(api.pulls.last, {'since': '2026-12-11T00:00:00Z', 'limit': SyncEngine.pullPageSize});
    });

    test('lỗi giữa lượt pull → cursor không tiến', () async {
      store.setMeta('syncCursor', 'rv1:5');
      store.setMeta('lastPulledAt', '2026-12-10T00:00:00Z');
      api.pullResponse = {'changes': 'hỏng', 'serverTime': '2026-12-11T00:00:00Z', 'cursor': 'rv1:99'};
      await engine.sync();
      expect(store.meta('syncCursor'), 'rv1:5');
    });

    test('kéo lại toàn bộ xoá cursor', () async {
      store.setMeta('syncCursor', 'rv1:5');
      await engine.resetAndPullAll();
      expect(api.pulls.last, {'full': 'true', 'limit': SyncEngine.pullPageSize});
      expect(store.meta('syncCursor'), 'rv1:10');
    });
  });

  test('outbox entry giữ owner', () {
    enqueueMessage('m9');
    expect(store.outboxOwner('m9'), 'u1');
    expect(jsonDecode(jsonEncode({'ok': true})), isNotNull);
  });
}
