// Test C (LinTin_Sync_Fixes_Plan mục 3): GIF động không bao giờ bị đổi thành JPEG tĩnh. Trong trần → giữ nguyên byte + MIME;
// vượt trần → từ chối TRƯỚC đường mã hoá JPEG, báo rõ, không vào hàng đợi, bản nháp và các ảnh hợp lệ khác giữ nguyên.
// Fixture GIF hai khung dựng tại chỗ (package:image), ngưỡng giả nhỏ, máy chủ giả.
import 'dart:io';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hive_ce/hive.dart';
import 'package:image/image.dart' as img;
import 'package:lht_money/data/api.dart';
import 'package:lht_money/data/image_prep.dart';
import 'package:lht_money/data/limits.dart';
import 'package:lht_money/data/local_store.dart';
import 'package:lht_money/data/post_draft.dart';
import 'package:lht_money/data/sync.dart';
import 'package:lht_money/features/common.dart';

/// GIF động hai khung (đỏ → xanh).
Uint8List twoFrameGif() {
  final a = img.Image(width: 8, height: 8);
  img.fill(a, color: img.ColorRgb8(255, 0, 0));
  final b = img.Image(width: 8, height: 8);
  img.fill(b, color: img.ColorRgb8(0, 0, 255));
  a.addFrame(b);
  return img.encodeGif(a);
}

class _Api extends ApiClient {
  _Api(super.store);
  final uploadCalls = <String>[];

  @override
  bool get isLoggedIn => true;

  @override
  Future<T> post<T>(String path, [Object? body]) async => <String, dynamic>{'accepted': <String>[], 'rejected': <dynamic>[]} as T;

  @override
  Future<T> get<T>(String path, {Map<String, dynamic>? query, CancelToken? cancelToken}) async =>
      <String, dynamic>{'changes': <String, dynamic>{}, 'serverTime': '2026-12-23T00:00:00Z'} as T;

  @override
  Future<Map<String, dynamic>> upload(String id, Uint8List bytes, String mime, String name, {ProgressCallback? onProgress, CancelToken? cancelToken}) async {
    uploadCalls.add(id);
    return {'id': id};
  }
}

void main() {
  final gif = twoFrameGif();
  var encodes = 0;
  Future<Uint8List?> fakeJpeg(Uint8List b, int max) async {
    encodes++;
    return Uint8List.fromList([0xFF, 0xD8, 0xFF, 1, 2, 3]);
  }

  setUp(() => encodes = 0);

  test('fixture: GIF thật có 2 khung', () {
    expect(img.decodeGif(gif)!.numFrames, 2);
    expect(sniffImageMime(gif), 'image/gif');
  });

  test('C1: GIF đúng trần → giữ nguyên byte và MIME, không nén', () async {
    final p = await prepareImageForUpload(gif, mime: 'image/gif', maxBytes: gif.length, reencode: fakeJpeg);
    expect(identical(p.bytes, gif), isTrue);
    expect((p.mime, p.compressed, p.tooLarge), ('image/gif', false, false));
    expect(encodes, 0);
  });

  test('C2: GIF vượt trần 1 byte → từ chối, KHÔNG gọi bộ mã hoá JPEG', () async {
    final p = await prepareImageForUpload(gif, mime: 'image/gif', maxBytes: gif.length - 1, reencode: fakeJpeg);
    expect(encodes, 0, reason: 'không bao giờ đổi GIF thành JPEG tĩnh');
    expect(p.tooLarge, isTrue);
    expect(p.mime, 'image/gif');
    expect(identical(p.bytes, gif), isTrue, reason: 'không đổi byte gốc');
    expect(p.reason, gifTooLargeMessage(gif.length - 1));
    expect(p.reason, startsWith('GIF vượt giới hạn 1,6 KB.'));
  });

  test('C2b: câu báo lấy dung lượng từ cấu hình HIỆN HÀNH (máy chủ hạ trần 5 → 3 MiB)', () async {
    final old = PublicLimits.current;
    addTearDown(() => PublicLimits.current = old);
    PublicLimits.current = PublicLimits.fromJson({
      'upload': {'maxImageBytes': 3 * 1024 * 1024},
    });
    final big = Uint8List.fromList([...gif, ...List.filled(3 * 1024 * 1024, 0)]);
    final p = await prepareImageForUpload(big, mime: 'image/gif', reencode: fakeJpeg);
    expect((p.tooLarge, encodes), (true, 0));
    expect(p.reason, 'GIF vượt giới hạn 3 MB. Hãy chọn GIF nhỏ hơn để giữ chuyển động.');
    expect(formatLimitBytes(5 * 1024 * 1024), '5 MB');
    expect(formatLimitBytes(2621440), '2,5 MB');
    expect(formatLimitBytes(512 * 1024), '512 KB');
  });

  test('C3: MIME khai báo sai (image/jpeg) vẫn nhận ra GIF theo chữ ký', () async {
    final ok = await prepareImageForUpload(gif, mime: 'image/jpeg', maxBytes: gif.length, reencode: fakeJpeg);
    expect((ok.mime, identical(ok.bytes, gif)), ('image/gif', true));
    final over = await prepareImageForUpload(gif, mime: 'image/jpeg', maxBytes: gif.length - 1, reencode: fakeJpeg);
    expect((over.tooLarge, encodes), (true, 0));
  });

  test('C4: JPEG lớn vẫn được nén một lần như cũ', () async {
    final big = Uint8List.fromList([0xFF, 0xD8, 0xFF, ...List.filled(200, 1)]);
    final p = await prepareImageForUpload(big, mime: 'image/jpeg', maxBytes: 100, reencode: fakeJpeg);
    expect((p.compressed, p.mime, encodes), (true, 'image/jpeg', 1));
  });

  group('qua hàng đợi ảnh', () {
    late Directory dir;
    late LocalStore store;

    setUp(() async {
      await Hive.close();
      dir = await Directory.systemTemp.createTemp('lht_gif');
      Hive.init(dir.path);
      store = LocalStore();
      await store.initForTest(filesDir: '${dir.path}/f');
    });

    tearDown(() async => Hive.close());

    test('C5: GIF trong trần vào hàng đợi giữ nguyên byte + MIME; tải lên đúng byte gốc', () async {
      final added = await addPreparedPhoto(store, gif, 'image/jpeg', 'a.jpg', maxBytes: gif.length, reencode: fakeJpeg);
      final id = added.id!;
      expect(await store.readUploadBytes(id), gif);
      expect(store.pendingUploads().single.mime, 'image/gif');
      expect(store.isCompressedUpload(id), isFalse);
      expect(encodes, 0);
    });

    test('C6: chọn nhiều ảnh: GIF vượt trần bị từ chối (không vào hàng đợi, không request), ảnh hợp lệ khác giữ; bản nháp còn nguyên', () async {
      store.setMeta('lastUserId', 'u1');
      final api = _Api(store);
      final engine = SyncEngine(store, api);
      addTearDown(engine.dispose);
      // Bản nháp đang soạn với một ảnh đã thêm trước đó
      final earlier = (await addPreparedPhoto(store, gif, 'image/gif', 'x.gif', maxBytes: 1 << 20, reencode: fakeJpeg)).id!;
      PostDrafts.save(store, 'u1', PostDraft(content: 'Nháp có GIF', photos: [earlier]));
      final limit = gif.length - 1;
      final smallJpeg = Uint8List.fromList([0xFF, 0xD8, 0xFF, 9, 9]);
      final bigJpeg = Uint8List.fromList([0xFF, 0xD8, 0xFF, ...List.filled(limit + 50, 1)]);
      final smallGif = Uint8List.fromList(gif.sublist(0, limit)); // byte đầu "GIF8", đúng trần
      final picked = [(smallJpeg, 'image/jpeg'), (gif, 'image/gif'), (bigJpeg, 'image/jpeg'), (smallGif, 'image/gif')];
      final results = [for (final (b, m) in picked) await addPreparedPhoto(store, b, m, 'p', maxBytes: limit, reencode: fakeJpeg)];
      expect(results.map((r) => r.id != null), [true, false, true, true]);
      expect(results[1].reason, gifTooLargeMessage(limit));
      expect(encodes, 1, reason: 'chỉ JPEG lớn được nén; GIF lớn không bao giờ vào bộ mã hoá');
      expect(store.pendingUploads().length, 4, reason: 'ảnh nháp cũ + 3 ảnh hợp lệ; GIF quá trần không vào hàng đợi');
      for (final r in results.where((r) => r.id != null)) {
        await store.readUploadBytes(r.id!);
      }
      await engine.sync(manual: false);
      expect(api.uploadCalls.toSet(), {earlier, results[0].id, results[2].id, results[3].id}, reason: 'không request cho GIF bị từ chối');
      final draft = PostDrafts.load(store, 'u1')!;
      expect(draft.content, 'Nháp có GIF');
      expect(draft.photos, [earlier]);
    });
  });
}
