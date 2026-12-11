// Mục 6 kế hoạch ổn định: download() khoá ngay trước await đầu tiên (bấm nhanh nhiều lần chỉ mở 1 lượt), huỷ khi đang chuẩn bị.
import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:lht_money/data/app_update.dart';
import 'package:lht_money/data/local_store.dart';

void main() {
  final binding = TestWidgetsFlutterBinding.ensureInitialized();
  const channel = MethodChannel('vn.lht.lht_money/app_update');
  final messenger = binding.defaultBinaryMessenger;
  late Completer<num> free;
  late int freeCalls;

  setUp(() {
    free = Completer<num>();
    freeCalls = 0;
    messenger.setMockMethodCallHandler(channel, (call) async {
      if (call.method == 'freeBytes') {
        freeCalls++;
        return free.future;
      }
      return null;
    });
  });
  tearDown(() => messenger.setMockMethodCallHandler(channel, null));

  AppUpdater updater() => AppUpdater(LocalStore())
    ..release = AndroidRelease(
      versionCode: 2017,
      versionName: '1.0.11',
      downloadUrl: Uri.parse('https://api.lehuutai.xyz/x.apk'),
      sizeBytes: 100 * 1024 * 1024,
      sha256: 'a' * 64,
      publishedAt: null,
    )
    ..phase = UpdatePhase.available;

  test('bấm Tải 3 lần liên tiếp → chỉ 1 lượt chạy', () async {
    final u = updater();
    final f1 = u.download();
    final f2 = u.download();
    final f3 = u.download();
    expect(u.downloadActive, isTrue);
    await pumpEventQueue();
    expect(freeCalls, 1);
    free.complete(1); // thiếu dung lượng → kết thúc lượt, mở khoá
    await Future.wait([f1, f2, f3]);
    expect(u.phase, UpdatePhase.error);
    expect(u.downloadActive, isFalse);
    // Thử lại sau lỗi: được chạy lượt mới
    free = Completer<num>()..complete(1);
    await u.download();
    expect(freeCalls, 2);
  });

  test('huỷ khi đang chuẩn bị (chưa mở kết nối) → về "có bản mới", không tải', () async {
    final u = updater();
    final f = u.download();
    await pumpEventQueue();
    u.cancelDownload();
    free.complete(10 * 1024 * 1024 * 1024);
    await f;
    expect(u.phase, UpdatePhase.available);
    expect(u.note, 'Đã huỷ tải.');
    expect(u.downloadActive, isFalse);
  });

  test('lỗi kênh nền tảng → mở khoá, thử lại được', () async {
    messenger.setMockMethodCallHandler(channel, (call) async {
      freeCalls++;
      throw PlatformException(code: 'x');
    });
    final u = updater();
    await u.download();
    expect(u.phase, UpdatePhase.error);
    expect(u.downloadActive, isFalse);
    await u.download();
    expect(freeCalls, 2);
  });
}
