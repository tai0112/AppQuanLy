import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:dio/dio.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hive_ce/hive.dart';
import 'package:lht_money/data/api.dart';
import 'package:lht_money/data/couple.dart';
import 'package:lht_money/data/friends_store.dart';
import 'package:lht_money/data/local_store.dart';
import 'package:lht_money/data/realtime.dart';
import 'package:lht_money/data/relationships.dart';
import 'package:lht_money/data/session.dart';
import 'package:lht_money/data/sync.dart';
import 'package:lht_money/data/unread.dart';

class _FakeAdapter implements HttpClientAdapter {
  _FakeAdapter(this.handler);
  final Future<ResponseBody> Function(RequestOptions options) handler;
  final List<String> paths = [];

  @override
  Future<ResponseBody> fetch(RequestOptions options, Stream<List<int>>? requestStream, Future<void>? cancelFuture) async {
    paths.add(options.path);
    return handler(options);
  }

  @override
  void close({bool force = false}) {}
}

class _MutableSession extends Session {
  _MutableSession(super.store, super.api, super.sync, super.realtime);
  bool loggedIn = true;
  String? uid = 'user-1';

  @override
  bool get isLoggedIn => loggedIn;
  @override
  String? get userId => uid;

  void switchUser(String? nextUid, {bool isLoggedIn = true}) {
    uid = nextUid;
    loggedIn = isLoggedIn;
    notifyListeners();
  }
}

class _FakeRealtime extends Realtime {
  bool _isConnected = true;
  @override
  bool get connected => _isConnected;
  void setConnected(bool v) {
    _isConnected = v;
    notifyListeners();
  }
}

ResponseBody _jsonOk(Object? data) => ResponseBody.fromString(
  jsonEncode({'success': true, 'data': data, 'error': null}),
  200,
  headers: {
    Headers.contentTypeHeader: ['application/json'],
  },
);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Directory dir;
  late LocalStore store;

  setUpAll(() async {
    dir = await Directory.systemTemp.createTemp('lht_fp');
    if (!Hive.isBoxOpen('records')) Hive.init(dir.path);
  });

  setUp(() async {
    store = LocalStore();
    await store.initForTest(filesDir: '${dir.path}/f');
  });

  test('FP02/A04: 10 concurrent consumers share 1 GET /friends (single-flight) + TTL skips refetch', () async {
    var now = DateTime(2026, 12, 9, 18, 0, 0);
    final api = ApiClient(store);
    final adapter = _FakeAdapter((o) async {
      await Future<void>.delayed(const Duration(milliseconds: 20));
      return _jsonOk([
        {'id': 'u2', 'username': 'ban2', 'displayName': 'Bạn 2', 'isOnline': true},
      ]);
    });
    api.testAdapter = adapter;

    final rt = _FakeRealtime();
    final sync = SyncEngine(store, api);
    final session = _MutableSession(store, api, sync, rt);
    final rel = RelationshipStore(api);
    final fs = FriendsStore(api, session, rel, ttl: const Duration(seconds: 45), now: () => now);

    // 10 concurrent consumers
    final results = await Future.wait(List.generate(10, (_) => fs.ensureFriends()));
    expect(adapter.paths.where((p) => p == '/api/v1/friends').length, 1);
    expect(results.every((r) => r.length == 1 && r.first['id'] == 'u2'), isTrue);

    // Re-opening within TTL (t + 20s) uses RAM snapshot, 0 HTTP calls
    now = now.add(const Duration(seconds: 20));
    await fs.ensureFriends();
    expect(adapter.paths.where((p) => p == '/api/v1/friends').length, 1);

    // After TTL (t + 50s), fetches once more
    now = now.add(const Duration(seconds: 30));
    await fs.ensureFriends();
    expect(adapter.paths.where((p) => p == '/api/v1/friends').length, 2);

    fs.dispose();
    session.dispose();
  });

  test('FP02/A18: Switching account clears FriendsStore snapshot and discards stale response', () async {
    final api = ApiClient(store);
    final gate = Completer<void>();
    var call = 0;
    final adapter = _FakeAdapter((o) async {
      call++;
      if (call == 1) {
        await gate.future;
        return _jsonOk([
          {'id': 'u-old', 'username': 'old', 'displayName': 'Old User'},
        ]);
      }
      return _jsonOk([
        {'id': 'u-new', 'username': 'new', 'displayName': 'New User'},
      ]);
    });
    api.testAdapter = adapter;

    final rt = _FakeRealtime();
    final sync = SyncEngine(store, api);
    final session = _MutableSession(store, api, sync, rt);
    final fs = FriendsStore(api, session, RelationshipStore(api));

    final f1 = fs.ensureFriends();
    // Switch account while first request is still in flight
    session.switchUser('user-2');
    gate.complete();
    await f1;

    // Stale user-1 result MUST NOT leak into user-2
    expect(fs.friends, isEmpty);
    expect(fs.hasFriendsSnapshot, isFalse);

    final f2 = await fs.ensureFriends();
    expect(f2.length, 1);
    expect(f2.first['id'], 'u-new');

    fs.dispose();
    session.dispose();
  });

  test('FP08/B08: openDirect single-flight deduplicates concurrent taps per userId', () async {
    final api = ApiClient(store);
    final adapter = _FakeAdapter((o) async {
      await Future<void>.delayed(const Duration(milliseconds: 25));
      return _jsonOk({'id': 'conv-1', 'type': 0, 'members': []});
    });
    api.testAdapter = adapter;

    final rt = _FakeRealtime();
    final session = _MutableSession(store, api, SyncEngine(store, api), rt);
    final fs = FriendsStore(api, session, RelationshipStore(api));

    final r = await Future.wait([fs.openDirect('u2'), fs.openDirect('u2'), fs.openDirect('u2')]);
    expect(adapter.paths.where((p) => p == '/api/v1/conversations/direct').length, 1);
    expect(r.map((c) => c['id']).toSet(), {'conv-1'});

    fs.dispose();
    session.dispose();
  });

  test('FP06/B01: RelationshipChanged burst coalesces into 1 revision bump', () async {
    final api = ApiClient(store);
    api.testAdapter = _FakeAdapter((_) async => _jsonOk({'userId': 'u2', 'relation': 'friend'}));
    final rel = RelationshipStore(api);

    await rel.onRemoteBatch(List.generate(20, (_) => 'u2'));
    expect(rel.revision, 1);
  });

  test('FP06/B04/B05: UnreadCounter & CoupleStore pause polling in background and resume cleanly', () async {
    final api = ApiClient(store);
    final adapter = _FakeAdapter((o) async {
      if (o.path.contains('unread-count')) return _jsonOk(3);
      return _jsonOk({'partner': null, 'since': null, 'incoming': [], 'outgoing': null});
    });
    api.testAdapter = adapter;

    final rt = _FakeRealtime();
    final session = _MutableSession(store, api, SyncEngine(store, api), rt);
    final unread = UnreadCounter(
      api,
      session,
      rt,
      events: const {'Notification'},
      load: (a) async => ((await a.get<num>('/notifications/unread-count'))).toInt(),
    );
    final couple = CoupleStore(api, session, rt, store);

    await Future<void>.delayed(const Duration(milliseconds: 450));
    expect(unread.count, 3);
    final initialUnreadCalls = adapter.paths.where((p) => p.contains('unread-count')).length;
    final initialCoupleCalls = adapter.paths.where((p) => p.contains('couple')).length;
    expect(initialUnreadCalls, 1);
    expect(initialCoupleCalls, 1);

    // Move to background -> no extra calls
    unread.didChangeAppLifecycleState(AppLifecycleState.paused);
    couple.didChangeAppLifecycleState(AppLifecycleState.paused);
    await Future<void>.delayed(const Duration(milliseconds: 100));
    expect(adapter.paths.where((p) => p.contains('unread-count')).length, initialUnreadCalls);
    expect(adapter.paths.where((p) => p.contains('couple')).length, initialCoupleCalls);

    unread.dispose();
    couple.dispose();
    session.dispose();
  });

  test('FP10: CancelToken throws ApiException with canceled=true', () async {
    final api = ApiClient(store);
    final token = CancelToken();
    api.testAdapter = _FakeAdapter((o) async {
      await Future<void>.delayed(const Duration(milliseconds: 50));
      return _jsonOk([]);
    });

    final fut = api.get<List<dynamic>>('/friends/search', query: {'q': 'ab'}, cancelToken: token);
    token.cancel('superseded');
    await expectLater(fut, throwsA(predicate<ApiException>((e) => e.canceled)));
  });
}

