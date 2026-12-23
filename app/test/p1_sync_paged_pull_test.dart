// P1: /sync/pull chia trang (limit + hasMore) — mỗi trang lưu cursor rồi mới kéo trang sau; tắt app giữa chừng thì lượt sau
// tiếp tục từ cursor đã lưu; máy chủ cũ (không có hasMore) kéo một lượt như trước.
import 'dart:io';

import 'package:dio/dio.dart' show CancelToken;
import 'package:flutter_test/flutter_test.dart';
import 'package:hive_ce/hive.dart';
import 'package:lht_money/data/api.dart';
import 'package:lht_money/data/local_store.dart';
import 'package:lht_money/data/sync.dart';

class _PagedApi extends ApiClient {
  _PagedApi(super.store);
  final pulls = <Map<String, dynamic>?>[];
  bool legacy = false;
  int? failOnPage; // ném lỗi mạng khi được hỏi trang này (1-based)

  @override
  bool get isLoggedIn => true;

  @override
  Future<T> post<T>(String path, [Object? body]) async => <String, dynamic>{'accepted': <String>[], 'rejected': <dynamic>[]} as T;

  Map<String, dynamic> _page(int n, bool more) => {
    'changes': {
      'categories': [
        {'id': 'cat-$n', 'name': 'Danh mục $n', 'type': 1, 'updatedAt': '2026-12-23T00:00:0${n}Z'},
      ],
    },
    'serverTime': '2026-12-23T00:00:00Z',
    'cursor': 'rv1:${n * 100}',
    if (!legacy) 'hasMore': more,
  };

  @override
  Future<T> get<T>(String path, {Map<String, dynamic>? query, CancelToken? cancelToken}) async {
    if (path != '/sync/pull') return <String, dynamic>{} as T;
    pulls.add(query);
    final cursor = query?['cursor'] as String?;
    final page = cursor == null ? 1 : int.parse(cursor.split(':').last) ~/ 100 + 1;
    if (failOnPage == page) {
      failOnPage = null;
      throw ApiException('Không kết nối được máy chủ', offline: true);
    }
    if (legacy) return _page(1, false) as T;
    return _page(page, page < 3) as T;
  }
}

void main() {
  late Directory dir;
  late LocalStore store;
  late _PagedApi api;
  late SyncEngine engine;

  setUp(() async {
    await Hive.close();
    dir = await Directory.systemTemp.createTemp('lht_p1_paged');
    Hive.init(dir.path);
    store = LocalStore();
    await store.initForTest(filesDir: '${dir.path}/f');
    api = _PagedApi(store);
    engine = SyncEngine(store, api);
    store.setMeta('lastUserId', 'u1');
    store.put(E.accounts, {'name': 'Ví', 'type': 1, 'currencyCode': 'VND', 'openingBalance': 0});
  });

  tearDown(() async {
    await Hive.close();
    try {
      dir.deleteSync(recursive: true);
    } catch (_) {}
  });

  test('kéo đủ 3 trang, gửi limit, cursor trang sau = cursor trang trước', () async {
    await engine.sync();
    expect(api.pulls.length, 3);
    expect(api.pulls.every((q) => q?['limit'] == SyncEngine.pullPageSize), isTrue);
    expect(api.pulls[1]?['cursor'], 'rv1:100');
    expect(api.pulls[2]?['cursor'], 'rv1:200');
    expect(store.meta('syncCursor'), 'rv1:300');
    for (final n in [1, 2, 3]) {
      expect(store.all(E.categories).any((c) => c['id'] == 'cat-$n'), isTrue);
    }
  });

  test('mất mạng ở trang 2: trang 1 đã lưu, lượt sau tiếp tục từ cursor đã lưu', () async {
    api.failOnPage = 2;
    await engine.sync();
    expect(store.all(E.categories).any((c) => c['id'] == 'cat-1'), isTrue);
    api.pulls.clear();
    await engine.sync();
    expect(api.pulls.first?['cursor'], 'rv1:100', reason: 'không kéo lại từ đầu');
    expect(store.all(E.categories).where((c) => (c['id'] as String).startsWith('cat-')).length, 3);
  });

  test('máy chủ cũ không trả hasMore: một lượt', () async {
    api.legacy = true;
    await engine.sync();
    expect(api.pulls.length, 1);
  });
}
