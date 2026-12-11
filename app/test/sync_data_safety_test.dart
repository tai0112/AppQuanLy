import 'dart:convert';
import 'dart:io';

import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hive_ce/hive.dart';
import 'package:lht_money/data/api.dart';
import 'package:lht_money/data/local_store.dart';
import 'package:lht_money/data/realtime.dart';
import 'package:lht_money/data/session.dart';
import 'package:lht_money/data/sync.dart';

class _FakeAdapter implements HttpClientAdapter {
  _FakeAdapter(this.handler);
  final Future<ResponseBody> Function(RequestOptions options) handler;
  @override
  Future<ResponseBody> fetch(RequestOptions options, Stream<List<int>>? requestStream, Future<void>? cancelFuture) => handler(options);
  @override
  void close({bool force = false}) {}
}

ResponseBody _ok(Object data) => ResponseBody.fromString(
  jsonEncode({'success': true, 'data': data}),
  200,
  headers: {
    Headers.contentTypeHeader: ['application/json'],
  },
);

/// Máy chủ giả: nhận push (upsert theo id), trả pull = toàn bộ bản đang có.
class _FakeServer {
  final rows = <String, Map<String, dynamic>>{};
  void Function()? duringPush;
  String? rejectReason;

  Future<ResponseBody> handle(RequestOptions o) async {
    if (o.path.endsWith('/sync/push')) {
      final changes = ((o.data as Map)['changes'] as List).cast<Map>();
      final ids = <String>[];
      for (final c in changes) {
        final d = Map<String, dynamic>.from(c['data'] as Map);
        if (rejectReason == null) rows[d['id'] as String] = d;
        ids.add(d['id'] as String);
      }
      duringPush?.call();
      duringPush = null;
      if (rejectReason != null) {
        return _ok({
          'accepted': [],
          'rejected': [
            for (final c in changes) {'entity': c['entity'], 'id': (c['data'] as Map)['id'], 'reason': rejectReason},
          ],
          'serverTime': '2026-12-11T00:00:00Z',
        });
      }
      return _ok({'accepted': ids, 'rejected': [], 'serverTime': '2026-12-11T00:00:00Z'});
    }
    if (o.path.endsWith('/sync/pull')) {
      return _ok({
        'changes': {'transactions': rows.values.toList()},
        'serverTime': '2026-12-11T00:00:01Z',
      });
    }
    return _ok({});
  }
}

void main() {
  late Directory tempDir;
  late LocalStore store;
  late ApiClient api;
  late SyncEngine sync;

  setUp(() async {
    tempDir = await Directory.systemTemp.createTemp('lht_sync_safety_');
    Hive.init(tempDir.path);
    store = LocalStore();
    await store.initForTest(filesDir: '${tempDir.path}/files');
    api = ApiClient(store);
    store.setMeta('accessToken', 'a');
    store.setMeta('refreshToken', 'r');
    sync = SyncEngine(store, api);
  });

  tearDown(() async {
    await Hive.close();
    await tempDir.delete(recursive: true);
  });

  Map<String, dynamic> tx(String id, int amount) => {'id': id, 'type': 1, 'amount': amount, 'currencyCode': 'VND', 'accountId': 'acc-x'};

  test('Sửa bản ghi trong lúc push đang bay: thay đổi mới được giữ và đẩy lên ở lượt sau (không bị pull ghi đè)', () async {
    store.put(E.transactions, tx('tx-1', 100000));
    final server = _FakeServer()..duringPush = () => store.put(E.transactions, {'id': 'tx-1', 'amount': 80000});
    api.testAdapter = _FakeAdapter(server.handle);

    await sync.sync();
    expect(store.get(E.transactions, 'tx-1')?['amount'], 80000, reason: 'không được quay về giá trị cũ');
    expect(store.isDirty(E.transactions, 'tx-1'), isTrue, reason: 'bản mới vẫn chờ đồng bộ');

    await sync.sync();
    expect(server.rows['tx-1']?['amount'], 80000, reason: 'lượt sau đẩy bản mới lên máy chủ');
    expect(store.isDirty(E.transactions, 'tx-1'), isFalse);
  });

  test('Bị từ chối bản cũ trong lúc người dùng đã sửa tiếp: không áp lỗi lên bản mới', () async {
    store.put(E.transactions, tx('tx-r', 100000));
    final server = _FakeServer()
      ..rejectReason = 'conflict'
      ..duringPush = () => store.put(E.transactions, {'id': 'tx-r', 'amount': 90000});
    api.testAdapter = _FakeAdapter(server.handle);

    await sync.sync();
    expect(store.get(E.transactions, 'tx-r')?['amount'], 90000);
    expect(store.isDirty(E.transactions, 'tx-r'), isTrue);
  });

  test('Không sửa gì trong lúc push: bỏ cờ chờ đồng bộ như cũ', () async {
    store.put(E.transactions, tx('tx-2', 50000));
    final server = _FakeServer();
    api.testAdapter = _FakeAdapter(server.handle);
    await sync.sync();
    expect(store.isDirty(E.transactions, 'tx-2'), isFalse);
    expect(server.rows['tx-2']?['amount'], 50000);
  });

  test('Đăng xuất khi mất mạng: không xoá dữ liệu chưa đồng bộ, trả về số thay đổi còn chờ', () async {
    store.put(E.transactions, tx('tx-3', 123000));
    api.testAdapter = _FakeAdapter((o) async => throw DioException.connectionError(requestOptions: o, reason: 'offline'));
    final session = Session(store, api, sync, Realtime());

    final left = await session.logout();
    expect(left, greaterThan(0));
    expect(store.get(E.transactions, 'tx-3'), isNotNull);
    expect(api.isLoggedIn, isTrue, reason: 'chưa đăng xuất');
  });

  test('Đăng xuất khi mất mạng + người dùng đồng ý bỏ thay đổi: xoá máy', () async {
    store.put(E.transactions, tx('tx-4', 1000));
    api.testAdapter = _FakeAdapter((o) async => throw DioException.connectionError(requestOptions: o, reason: 'offline'));
    final session = Session(store, api, sync, Realtime());

    expect(await session.logout(discardPending: true), 0);
    expect(store.get(E.transactions, 'tx-4'), isNull);
    expect(api.isLoggedIn, isFalse);
  });

  test('Đăng xuất khi có mạng: đẩy hết rồi xoá máy', () async {
    store.put(E.transactions, tx('tx-5', 7000));
    final server = _FakeServer();
    api.testAdapter = _FakeAdapter(server.handle);
    final session = Session(store, api, sync, Realtime());

    expect(await session.logout(), 0);
    expect(server.rows['tx-5']?['amount'], 7000);
    expect(store.get(E.transactions, 'tx-5'), isNull);
  });
}
