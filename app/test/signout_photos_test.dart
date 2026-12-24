// Đăng xuất / đổi tài khoản (LocalStore.wipe): ảnh đang ghi, đang tải về hoặc đang tải lên dở không được sót lại trên máy.
import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:dio/dio.dart' show CancelToken, ProgressCallback;
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hive_ce/hive.dart';
import 'package:lht_money/data/api.dart';
import 'package:lht_money/data/local_store.dart';
import 'package:lht_money/data/sync.dart';
import 'package:lht_money/features/common.dart';
import 'package:lht_money/providers.dart';

/// Máy chủ giả: tải lên / tải về chỉ xong khi test cho phép.
class _Api extends ApiClient {
  _Api(super.store);
  final gate = Completer<void>();
  final started = <String>[];
  Map<String, dynamic> changes = {};

  @override
  bool get isLoggedIn => true;

  @override
  Future<Map<String, dynamic>> upload(String id, Uint8List bytes, String mime, String name, {ProgressCallback? onProgress, CancelToken? cancelToken}) async {
    started.add(id);
    await gate.future;
    return {'id': id};
  }

  @override
  Future<({Uint8List bytes, String mime})?> download(String fileId) async {
    started.add(fileId);
    await gate.future;
    return fileId == 'mat' ? null : (bytes: _img(5000), mime: 'image/jpeg');
  }

  @override
  Future<T> get<T>(String path, {Map<String, dynamic>? query, CancelToken? cancelToken}) async {
    final c = changes;
    changes = {};
    return {'changes': c, 'serverTime': '2026-12-24T00:00:00Z'} as T;
  }

  @override
  Future<T> post<T>(String path, [Object? body]) async => {'accepted': <String>[], 'rejected': <Map<String, dynamic>>[]} as T;
}

Uint8List _img(int n) => Uint8List.fromList(List.filled(n, 9));

void main() {
  late Directory dir;
  late String filesDir;
  late LocalStore store;
  late _Api api;
  late SyncEngine sync;

  Future<void> open() async {
    dir = await Directory.systemTemp.createTemp('lht_signout');
    filesDir = '${dir.path}/files';
    Hive.init(dir.path);
    store = LocalStore();
    await store.initForTest(filesDir: filesDir);
    api = _Api(store);
    sync = SyncEngine(store, api);
  }

  Future<void> close() async {
    sync.dispose();
    await Hive.close();
    await dir.delete(recursive: true);
  }

  List<String> onDisk() => [for (final f in Directory(filesDir).listSync()) f.uri.pathSegments.last];

  /// Chờ tới khi [done]; quá 10 giây thì hỏng (không đoán số mili giây).
  Future<void> until(bool Function() done) async {
    final sw = Stopwatch()..start();
    while (!done()) {
      if (sw.elapsed > const Duration(seconds: 10)) fail('chờ quá 10 giây');
      await Future<void>.delayed(const Duration(milliseconds: 5));
    }
  }

  group('ảnh đang dở lúc đăng xuất', () {
    setUp(open);
    tearDown(close);

    test('vừa thêm, còn đang ghi xuống đĩa: đăng xuất xong là không còn tệp nào', () async {
      final ids = [for (var i = 0; i < 30; i++) store.addFile(_img(1 << 20), 'image/jpeg', uploadBytes: _img(1 << 18))];
      final writes = [for (final id in ids) store.readUploadBytes(id).then((_) {}, onError: (_) {})];
      await store.wipe();
      expect(onDisk(), isEmpty, reason: 'ngay khi đăng xuất xong');
      await Future.wait(writes);
      expect(onDisk(), isEmpty, reason: 'lượt ghi dở không được đặt tệp trở lại');
      expect(ids.any(store.hasLocalFile), isFalse);
    });

    test('tải về đang ghi xuống đĩa: không còn tệp, không còn mã ảnh', () async {
      final writes = [for (var i = 0; i < 40; i++) store.saveDownloadedFile('f$i', _img(1 << 20), 'image/jpeg').catchError((_) {})];
      await store.wipe();
      expect(onDisk(), isEmpty);
      await Future.wait(writes);
      expect(onDisk(), isEmpty);
      expect(store.localFileCount, 0);
    });

    test('đồng bộ đang tải ảnh về ở nền: không lưu ảnh, không tải tiếp ảnh khác, không ghi lại danh sách ảnh mất của người cũ', () async {
      api.changes = {
        E.transactions: [
          {
            'id': 't1',
            'type': 1,
            'amount': 1000,
            'currencyCode': 'VND',
            'accountId': 'a',
            'occurredAt': '2026-12-20T00:00:00Z',
            'updatedAt': '2026-12-20T00:00:00Z',
          },
        ],
        E.attachments: [
          for (final f in ['mat', 'f1', 'f2', 'f3', 'f4', 'f5'])
            {'id': 'a-$f', 'fileId': f, 'ownerType': 1, 'ownerId': 't1', 'updatedAt': '2026-12-20T00:00:00Z'},
        ],
      };
      await sync.sync();
      await until(() => api.started.length == 3);
      sync.resetSession();
      await store.wipe();
      api.gate.complete();
      await until(() => sync.fileProgress == null);
      expect(api.started, hasLength(3), reason: 'không tải tiếp ảnh của người cũ dưới phiên mới');
      expect(onDisk(), isEmpty);
      expect(store.localFileCount, 0);
      expect(store.meta('goneFiles'), isNull);
    });

    test('đang tải lên: tải xong sau khi đăng xuất không ghi ảnh thành "có trên máy"', () async {
      final id = store.addFile(_img(1000), 'image/jpeg');
      final run = sync.sync();
      await until(() => api.started.isNotEmpty);
      sync.resetSession();
      await store.wipe();
      api.gate.complete();
      await run;
      expect(store.hasLocalFile(id), isFalse);
      expect(onDisk(), isEmpty);
    });

    test('sau khi xoá, người dùng mới thêm và tải ảnh bình thường', () async {
      store.addFile(_img(1 << 20), 'image/jpeg');
      await store.wipe();
      final id = store.addFile(_img(100), 'image/jpeg');
      await store.saveDownloadedFile('moi', _img(200), 'image/jpeg');
      expect((await store.readUploadBytes(id))!.length, 100);
      expect(onDisk().toSet(), {id, 'moi'});
      expect(store.hasLocalFile('moi'), isTrue);
      expect(store.pendingUploads().single.id, id);
    });
  });

  testWidgets('ảnh tải về khi xem bài / tin nhắn: về muộn sau khi đăng xuất thì bỏ', (t) async {
    await t.runAsync(open);
    late WidgetRef ref;
    await t.pumpWidget(
      ProviderScope(
        overrides: [storeProvider.overrideWith((_) => store), apiProvider.overrideWithValue(api)],
        child: Consumer(
          builder: (_, r, _) {
            ref = r;
            return const SizedBox();
          },
        ),
      ),
    );
    await t.runAsync(() async {
      FileImage2.prefetch(ref, 'cu');
      await until(() => api.started.isNotEmpty);
      await store.wipe();
      api.gate.complete();
      FileImage2.prefetch(ref, 'moi'); // phiên mới vẫn tải được
      await until(() => store.hasLocalFile('moi'));
      // Ảnh cũ về trước ảnh mới; ghi thêm một ảnh rồi mới xem để chắc nó đã có cơ hội ghi.
      await store.saveDownloadedFile('sau', _img(5000), 'image/jpeg');
      expect(store.hasLocalFile('cu'), isFalse);
      expect(onDisk().toSet(), {'moi', 'sau'});
    });
    await t.pumpWidget(const SizedBox());
    await t.runAsync(() async {
      sync.dispose();
    });
  });
}
