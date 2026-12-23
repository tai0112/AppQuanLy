// Ảnh luôn được đưa lên SERVER khi đã đăng nhập, đồng thời giữ lại trong tệp trên máy; đồng bộ tải về ảnh còn thiếu.
import 'dart:io';
import 'dart:typed_data';

import 'package:dio/dio.dart' show CancelToken, ProgressCallback;
import 'package:flutter_test/flutter_test.dart';
import 'package:hive_ce/hive.dart';
import 'package:lht_money/data/api.dart';
import 'package:lht_money/data/local_store.dart';
import 'package:lht_money/data/sync.dart';

/// Giả lập server: ghi lại ảnh nhận được; có thể giả mất mạng.
class FakeApi extends ApiClient {
  FakeApi(super.store);
  bool loggedIn = false;
  bool offline = false;
  final uploaded = <String, int>{}; // id → số byte server nhận
  final serverFiles = <String, Uint8List>{}; // ảnh có trên server (tải về được)
  Map<String, dynamic> changes = {};

  @override
  bool get isLoggedIn => loggedIn;

  @override
  Future<Map<String, dynamic>> upload(String id, Uint8List bytes, String mime, String name, {ProgressCallback? onProgress, CancelToken? cancelToken}) async {
    if (offline) throw ApiException('Mất kết nối', offline: true);
    uploaded[id] = bytes.length;
    return {'id': id};
  }

  @override
  Future<({Uint8List bytes, String mime})?> download(String fileId) async {
    if (offline) throw ApiException('Mất kết nối', offline: true);
    final b = serverFiles[fileId];
    return b == null ? null : (bytes: b, mime: 'image/jpeg');
  }

  @override
  Future<T> get<T>(String path, {Map<String, dynamic>? query, CancelToken? cancelToken}) async {
    final c = changes;
    changes = {};
    return {'changes': c, 'serverTime': DateTime.now().toUtc().toIso8601String()} as T;
  }

  @override
  Future<T> post<T>(String path, [Object? body]) async => {'accepted': <String>[], 'rejected': <Map<String, dynamic>>[]} as T;
}

void main() {
  late Directory dir;
  late String filesDir;
  late LocalStore store;
  late FakeApi api;
  late SyncEngine sync;

  setUp(() async {
    dir = await Directory.systemTemp.createTemp('lht_upload');
    filesDir = '${dir.path}/files';
    Hive.init(dir.path);
    store = LocalStore();
    await store.initForTest(filesDir: filesDir);
    api = FakeApi(store);
    sync = SyncEngine(store, api);
  });

  tearDown(() async {
    sync.dispose();
    await Hive.close();
    await dir.delete(recursive: true);
  });

  Uint8List img(int n) => Uint8List.fromList(List.filled(n, 9));
  List<FileSystemEntity> filesOnDisk() => Directory(filesDir).listSync();

  test('chưa đăng nhập: ảnh giữ trên máy; đăng nhập xong: tải lên server, tệp vẫn giữ trên máy', () async {
    final id = store.addFile(img(250 * 1024), 'image/jpeg');
    await Future<void>.delayed(const Duration(milliseconds: 100));

    await sync.sync();
    expect(sync.state, SyncState.localOnly);
    expect(api.uploaded, isEmpty);
    expect(store.hasLocalFile(id), isTrue);

    api.loggedIn = true;
    await sync.sync();
    expect(api.uploaded[id], 250 * 1024, reason: 'server phải nhận đủ ảnh');
    expect(store.hasLocalFile(id), isTrue, reason: 'ảnh giữ trong tệp để xem khi không có mạng');
    expect(filesOnDisk(), hasLength(1));
    expect(store.pendingUploads(), isEmpty);
  });

  test('mất mạng: ảnh KHÔNG bị xoá, có mạng lại thì tải lên tiếp', () async {
    api.loggedIn = true;
    api.offline = true;
    final id = store.addFile(img(1000), 'image/png');
    await Future<void>.delayed(const Duration(milliseconds: 100));

    await sync.sync();
    expect(sync.state, SyncState.offline);
    expect(store.hasLocalFile(id), isTrue);
    expect(filesOnDisk(), hasLength(1));

    api.offline = false;
    await sync.sync();
    expect(api.uploaded.keys, contains(id));
    expect(store.pendingUploads(), isEmpty);
    expect(filesOnDisk(), hasLength(1));
  });

  test('đồng bộ chạy ngay lúc ảnh còn đang ghi xuống đĩa: vẫn tải lên đủ, không để lại file tạm', () async {
    api.loggedIn = true;
    final ids = [for (var i = 0; i < 5; i++) store.addFile(img(400 * 1024), 'image/jpeg')];
    await sync.sync(); // không chờ ghi xong
    await Future<void>.delayed(const Duration(milliseconds: 300));

    expect(api.uploaded.keys.toSet(), ids.toSet());
    expect(api.uploaded.values.every((n) => n == 400 * 1024), isTrue);
    expect(filesOnDisk().where((f) => f.path.endsWith('.tmp')), isEmpty, reason: 'không được còn file ghi dở');
    expect(filesOnDisk(), hasLength(5));
  });

  test('đồng bộ tải về ảnh còn thiếu (thêm từ máy khác) và lưu vào tệp', () async {
    api.loggedIn = true;
    api.serverFiles['f-remote'] = img(5000);
    // Ảnh chỉ được tải về khi giao dịch sở hữu nó có trên máy (ảnh của giao dịch không tồn tại thì bỏ qua).
    api.changes = {
      E.transactions: [
        {
          'id': 't1',
          'type': 1,
          'amount': 1000,
          'currencyCode': 'VND',
          'accountId': 'acc',
          'occurredAt': DateTime.now().toUtc().toIso8601String(),
          'updatedAt': '2026-11-22T00:00:00Z',
        },
      ],
      E.attachments: [
        {'id': 'a1', 'fileId': 'f-remote', 'ownerType': 1, 'ownerId': 't1', 'updatedAt': '2026-11-22T00:00:00Z'},
      ],
    };
    await sync.sync();
    // Ảnh được tải ở nền (không chặn đồng bộ dữ liệu) → chờ tối đa 2 giây.
    for (var i = 0; i < 40 && !store.hasLocalFile('f-remote'); i++) {
      await Future<void>.delayed(const Duration(milliseconds: 50));
    }
    expect(store.hasLocalFile('f-remote'), isTrue);
    expect((await store.readFile('f-remote'))!.length, 5000);
    expect(store.missingFiles(), isEmpty);
  });

  test('tắt tự động đồng bộ: sửa dữ liệu không tự đẩy lên, bấm Đồng bộ mới đẩy', () async {
    api.loggedIn = true;
    sync.autoSync = false;
    store.onLocalChange = sync.schedule; // như start(), bỏ phần theo dõi mạng (cần plugin)
    store.addFile(img(100), 'image/jpeg');
    await Future<void>.delayed(const Duration(milliseconds: 2000));
    expect(api.uploaded, isEmpty, reason: 'không tự đồng bộ khi đã tắt');

    await sync.sync();
    expect(api.uploaded, hasLength(1));
  });
}
