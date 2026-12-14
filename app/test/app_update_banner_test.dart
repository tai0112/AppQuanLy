// Thanh "Có bản cập nhật mới" ở Tổng quan: kiểm tra ngầm tối đa 1 lần / 6 giờ, lỗi mạng không báo, ẩn theo từng bản.
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hive_ce/hive.dart';
import 'package:lht_money/data/app_update.dart';
import 'package:lht_money/data/local_store.dart';

void main() {
  final binding = TestWidgetsFlutterBinding.ensureInitialized();
  const channel = MethodChannel('vn.lht.lht_money/app_update');
  late int installedCalls;
  late LocalStore store;

  setUpAll(() async => Hive.init((await Directory.systemTemp.createTemp('lht_update_banner')).path));

  setUp(() async {
    store = LocalStore();
    await store.initForTest();
    installedCalls = 0;
    binding.defaultBinaryMessenger.setMockMethodCallHandler(channel, (call) async {
      if (call.method == 'installed') installedCalls++;
      return null; // không đọc được bản cài → check() lỗi
    });
  });
  tearDown(() => binding.defaultBinaryMessenger.setMockMethodCallHandler(channel, null));

  AndroidRelease release(int vc) => AndroidRelease(
    versionCode: vc,
    versionName: '1.0.$vc',
    downloadUrl: Uri.parse('https://api.lehuutai.xyz/x.apk'),
    sizeBytes: 1000,
    sha256: 'a' * 64,
    publishedAt: null,
  );

  test('kiểm tra ngầm: lỗi → im lặng (idle), gọi lại trong 6 giờ không kiểm tra lần nữa', () async {
    final u = AppUpdater(store);
    await u.checkInBackground();
    expect(installedCalls, 1);
    expect(u.phase, UpdatePhase.idle);
    expect(u.error, isNull);
    await u.checkInBackground();
    expect(installedCalls, 1);
    await u.checkInBackground(every: Duration.zero);
    expect(installedCalls, 2);
  });

  test('có bản mới → hiện thanh; ẩn bản này → bản mới hơn báo lại; đang tải vẫn hiện', () {
    final u = AppUpdater(store)
      ..release = release(2020)
      ..phase = UpdatePhase.available;
    expect(u.showBanner, isTrue);
    u.hideBanner();
    expect(u.showBanner, isFalse);
    u.phase = UpdatePhase.downloading;
    expect(u.showBanner, isTrue);
    u
      ..phase = UpdatePhase.available
      ..release = release(2021);
    expect(u.showBanner, isTrue);
    u.phase = UpdatePhase.upToDate;
    expect(u.showBanner, isFalse);
  });
}
