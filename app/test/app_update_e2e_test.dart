import 'dart:async';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:lht_money/data/app_update.dart';
import 'package:lht_money/data/app_update_net_io.dart' as net;

/// Kiểm thử đầu-cuối với máy chủ thật (tuỳ chọn, mặc định bỏ qua):
///   LINTIN_UPDATE_E2E=http://127.0.0.1:5055 [LINTIN_UPDATE_ABIS=arm64-v8a,armeabi-v7a] flutter test test/app_update_e2e_test.dart
/// Đọc manifest (chọn APK theo ABI giả lập như Build.SUPPORTED_ABIS) → tải APK (huỷ giữa chừng rồi tải lại)
/// → đối chiếu SHA-256 với manifest, in thời gian tải.
void main() {
  final server = Platform.environment['LINTIN_UPDATE_E2E'];
  final abis = (Platform.environment['LINTIN_UPDATE_ABIS'] ?? '').split(',').where((a) => a.isNotEmpty).toList();

  test(
    'manifest + huỷ tải + tải đủ + SHA-256',
    () async {
      final base = Uri.parse(server!);
      final hosts = {base.host};
      bool trusted(Uri u) => isTrustedUpdateUrl(u, hosts: hosts, allowHttp: true);
      final manifest = base.resolve('/api/v1/app-updates/android/latest');

      final r = parseRelease(
        await net.fetchJson(manifest, trusted: trusted),
        manifest,
        abis: abis,
        hosts: hosts,
        allowHttp: true,
      );
      expect(r, isNotNull, reason: 'máy chủ chưa có bản phát');

      final dir = await Directory.systemTemp.createTemp('lht-e2e-');
      net.updateDirOverride = dir;
      try {
        // Lượt 1: người dùng huỷ ở khoảng 30% → dừng kết nối, xoá tệp dở (mất mạng thì giữ phần dở — xem app_update_test.dart).
        final first = net.ApkDownload(r!.downloadUrl, r.versionCode, r.sizeBytes, r.sha256, trusted: trusted);
        final stop = Completer<void>();
        final run1 = first.run((got) {
          if (got > r.sizeBytes * 0.3 && !stop.isCompleted) stop.complete();
        });
        await stop.future;
        first.cancel();
        await expectLater(run1, throwsA(isA<net.DownloadCancelled>()));
        expect(dir.listSync(), isEmpty, reason: 'huỷ phải xoá tệp dở');

        // Lượt 2: tải đầy đủ, đo tiến độ
        var last = 0;
        final sw = Stopwatch()..start();
        final path = await net.ApkDownload(r.downloadUrl, r.versionCode, r.sizeBytes, r.sha256, trusted: trusted).run((g) => last = g);
        sw.stop();
        expect(last, r.sizeBytes);
        final sha = (await Process.run('sha256sum', [path])).stdout.toString().split(' ').first;
        expect(sha, r.sha256);
        // ignore: avoid_print
        print('OK ${r.versionName} (${r.versionCode}) APK ${r.abi ?? 'universal'} ${formatBytes(r.sizeBytes)} tải ${sw.elapsedMilliseconds} ms sha256=$sha');
      } finally {
        net.updateDirOverride = null;
        await dir.delete(recursive: true);
      }
    },
    skip: server == null ? 'đặt LINTIN_UPDATE_E2E để chạy' : false,
    timeout: const Timeout(Duration(minutes: 3)),
  );
}
