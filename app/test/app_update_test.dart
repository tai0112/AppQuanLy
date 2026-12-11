import 'dart:io';
import 'dart:math';

import 'package:flutter_test/flutter_test.dart';
import 'package:lht_money/data/app_update.dart';
import 'package:lht_money/data/app_update_net_io.dart' as net;

/// Cập nhật APK: đọc manifest, xác minh tệp, tải theo luồng (tải tiếp, redirect, lỗi, huỷ).
void main() {
  final manifest = Uri.parse('https://api.lehuutai.xyz/api/v1/app-updates/android/latest');
  const hosts = {'api.lehuutai.xyz'};
  final sha = 'a' * 64;

  Map<String, dynamic> body(Map<String, dynamic> data) => {
    'success': true,
    'data': {
      'versionCode': 2014,
      'versionName': '1.0.8',
      'downloadUrl': '/downloads/android/2014/LinTin-1.0.8-2014.apk',
      'sizeBytes': 5000,
      'sha256': sha,
      ...data,
    },
    'error': null,
  };

  group('manifest', () {
    test('đường dẫn tương đối ghép với máy chủ phát hành', () {
      final r = parseRelease(body({'releaseNotes': ' Sửa lỗi ', 'publishedAt': '2026-12-11T01:00:00Z'}), manifest, hosts: hosts, allowHttp: false)!;
      expect(r.downloadUrl.toString(), 'https://api.lehuutai.xyz/downloads/android/2014/LinTin-1.0.8-2014.apk');
      expect(r.versionCode, 2014);
      expect(r.releaseNotes, 'Sửa lỗi');
      expect(r.publishedAt, isNotNull);
    });

    test('chọn APK theo ABI đầu tiên máy hỗ trợ, cùng versionCode', () {
      final arts = [
        {'abi': 'armeabi-v7a', 'downloadUrl': '/downloads/android/2014/a32.apk', 'sizeBytes': 2000, 'sha256': 'c' * 64},
        {'abi': 'arm64-v8a', 'downloadUrl': '/downloads/android/2014/a64.apk', 'sizeBytes': 2100, 'sha256': 'D' * 64},
      ];
      final r64 = parseRelease(body({'artifacts': arts}), manifest, abis: ['arm64-v8a', 'armeabi-v7a', 'armeabi'], hosts: hosts)!;
      expect(r64.abi, 'arm64-v8a');
      expect(r64.downloadUrl.path, '/downloads/android/2014/a64.apk');
      expect(r64.sizeBytes, 2100);
      expect(r64.sha256, 'd' * 64);
      expect(r64.versionCode, 2014);
      final r32 = parseRelease(body({'artifacts': arts}), manifest, abis: ['armeabi-v7a', 'armeabi'], hosts: hosts)!;
      expect(r32.abi, 'armeabi-v7a');
      // Máy ảo x86_64 có lớp dịch ARM: không có APK x86_64 → dùng arm64
      expect(parseRelease(body({'artifacts': arts}), manifest, abis: ['x86_64', 'arm64-v8a'], hosts: hosts)!.abi, 'arm64-v8a');
      // Không biết ABI / không có ABI phù hợp → universal
      final uni = parseRelease(body({'artifacts': arts}), manifest, hosts: hosts)!;
      expect(uni.abi, isNull);
      expect(uni.sizeBytes, 5000);
      expect(parseRelease(body({'artifacts': arts}), manifest, abis: ['x86'], hosts: hosts)!.abi, isNull);
    });

    test('artifact lỗi (host lạ, hash sai, thiếu trường) → bỏ qua, dùng universal', () {
      final arts = [
        {'abi': 'arm64-v8a', 'downloadUrl': 'https://evil.example/a64.apk', 'sizeBytes': 2100, 'sha256': 'd' * 64},
        {'abi': 'armeabi-v7a', 'downloadUrl': '/a32.apk', 'sizeBytes': 2000, 'sha256': 'xyz'},
        {'abi': 'x86_64', 'downloadUrl': '/x.apk'},
        'rác',
      ];
      final r = parseRelease(body({'artifacts': arts}), manifest, abis: ['arm64-v8a', 'armeabi-v7a', 'x86_64'], hosts: hosts)!;
      expect(r.abi, isNull);
      expect(r.downloadUrl.path, '/downloads/android/2014/LinTin-1.0.8-2014.apk');
    });

    test('chưa có bản phát → null', () {
      expect(parseRelease({'success': true, 'data': null}, manifest, hosts: hosts), isNull);
    });

    test('host lạ / http / sai kiểu / hash sai → lỗi', () {
      expect(() => parseRelease(body({'downloadUrl': 'https://evil.example/x.apk'}), manifest, hosts: hosts), throwsA(isA<UpdateException>()));
      expect(
        () => parseRelease(body({'downloadUrl': 'http://api.lehuutai.xyz/x.apk'}), manifest, hosts: hosts, allowHttp: false),
        throwsA(isA<UpdateException>()),
      );
      expect(() => parseRelease(body({'versionCode': '2014'}), manifest, hosts: hosts), throwsA(isA<UpdateException>()));
      expect(() => parseRelease(body({'sha256': 'xyz'}), manifest, hosts: hosts), throwsA(isA<UpdateException>()));
      expect(() => parseRelease({'success': false}, manifest, hosts: hosts), throwsA(isA<UpdateException>()));
      expect(isTrustedUpdateUrl(Uri.parse('https://user@api.lehuutai.xyz/x'), hosts: hosts), isFalse);
    });
  });

  group('xác minh APK', () {
    final release = AndroidRelease(
      versionCode: 2014,
      versionName: '1.0.8',
      downloadUrl: Uri.parse('https://api.lehuutai.xyz/x.apk'),
      sizeBytes: 5000,
      sha256: sha,
      publishedAt: null,
    );
    const installed = InstalledApp(packageName: 'vn.lht.lht_money', versionCode: 2013, versionName: '1.0.7', certSha256: ['c1']);
    ApkInfo apk({String? hash, int size = 5000, String? pkg = 'vn.lht.lht_money', int? vc = 2014, List<String> certs = const ['c1']}) =>
        ApkInfo(sha256: hash ?? sha, size: size, packageName: pkg, versionCode: vc, certSha256: certs);

    test('đạt', () => expect(verifyApk(apk(), release, installed), isNull));
    test('khoá xoay (lịch sử chứa khoá cũ) vẫn đạt', () => expect(verifyApk(apk(certs: ['c1', 'c2']), release, installed), isNull));
    test('không đọc được chứng chỉ → để Android kiểm', () => expect(verifyApk(apk(certs: []), release, installed), isNull));
    test('sai hash', () => expect(verifyApk(apk(hash: 'b' * 64), release, installed), contains('SHA-256')));
    test('sai dung lượng', () => expect(verifyApk(apk(size: 4999), release, installed), isNotNull));
    test('sai package', () => expect(verifyApk(apk(pkg: 'com.other'), release, installed), contains('ứng dụng khác')));
    test('APK hỏng', () => expect(verifyApk(apk(pkg: null), release, installed), isNotNull));
    test('versionCode khác manifest', () => expect(verifyApk(apk(vc: 2015), release, installed), isNotNull));
    test('không mới hơn bản cài', () {
      const newer = InstalledApp(packageName: 'vn.lht.lht_money', versionCode: 2014, versionName: '1.0.8', certSha256: ['c1']);
      expect(verifyApk(apk(), release, newer), contains('không mới hơn'));
    });
    test('khác chữ ký', () => expect(verifyApk(apk(certs: ['zz']), release, installed), contains('khoá khác')));
  });

  group('tải APK', () {
    late HttpServer server;
    late Directory dir;
    late List<int> payload;
    var failAfter = -1; // ngắt kết nối sau N byte (một lần)
    var supportRange = true;
    var badRange = false; // 206 với Content-Range lệch phần đã có
    final seenRanges = <String?>[];

    bool trusted(Uri u) => u.host == '127.0.0.1';
    final shaX = '0123456789abcdef' * 4;

    setUp(() async {
      dir = await Directory.systemTemp.createTemp('lht-update-');
      net.updateDirOverride = dir;
      payload = List.generate(300 * 1024, (i) => Random(i).nextInt(256));
      failAfter = -1;
      supportRange = true;
      badRange = false;
      seenRanges.clear();
      server = await HttpServer.bind('127.0.0.1', 0);
      server.listen((req) async {
        final res = req.response;
        switch (req.uri.path) {
          case '/apk':
            final range = req.headers.value('range');
            seenRanges.add(range);
            var start = 0;
            if (range != null && supportRange) {
              start = int.parse(RegExp(r'bytes=(\d+)-').firstMatch(range)!.group(1)!);
              res.statusCode = 206;
              final from = badRange ? start + 1 : start;
              res.headers.set('content-range', 'bytes $from-${payload.length - 1}/${payload.length}');
            }
            final bytes = payload.sublist(start);
            res.contentLength = bytes.length;
            if (failAfter >= 0) {
              final cut = failAfter;
              failAfter = -1;
              res.add(bytes.sublist(0, cut));
              await res.flush();
              await res.close().catchError((_) {}); // thiếu byte so với Content-Length → kết nối bị cắt
              return;
            }
            res.add(bytes);
          case '/slow':
            res.contentLength = payload.length;
            res.add(payload.sublist(0, 1024));
            await res.flush();
            await Future<void>.delayed(const Duration(seconds: 5));
            res.add(payload.sublist(1024));
          case '/redirect-ok':
            res.statusCode = 302;
            res.headers.set('location', '/apk');
          case '/redirect-evil':
            res.statusCode = 302;
            res.headers.set('location', 'https://evil.example/apk');
          default:
            res.statusCode = 404;
        }
        await res.close().catchError((_) {});
      });
    });

    tearDown(() async {
      await server.close(force: true);
      net.updateDirOverride = null;
      await dir.delete(recursive: true);
    });

    Uri url(String p) => Uri.parse('http://127.0.0.1:${server.port}$p');

    test('tải đủ, đổi tên .part → .apk, tiến độ tăng dần', () async {
      final progress = <int>[];
      final path = await net.ApkDownload(url('/apk'), 2014, payload.length, shaX, trusted: trusted).run(progress.add);
      expect(await File(path).readAsBytes(), payload);
      expect(path.endsWith('LinTin-2014-0123456789abcdef.apk'), isTrue);
      expect(progress.last, payload.length);
      expect(dir.listSync().length, 1);
    });

    test('mất kết nối giữa chừng → giữ phần dở, lần sau tải tiếp bằng Range', () async {
      failAfter = 100 * 1024;
      final d = net.ApkDownload(url('/apk'), 2014, payload.length, shaX, trusted: trusted);
      await expectLater(d.run((_) {}), throwsA(anything));
      final kept = await net.ApkDownload(url('/apk'), 2014, payload.length, shaX, trusted: trusted).existingBytes();
      expect(kept, greaterThan(0));
      final path = await net.ApkDownload(url('/apk'), 2014, payload.length, shaX, trusted: trusted).run((_) {});
      expect(seenRanges.last, 'bytes=$kept-');
      expect(await File(path).readAsBytes(), payload);
    });

    test('206 nhưng Content-Range lệch → bỏ phần dở, tải lại cả tệp, vẫn đúng', () async {
      failAfter = 80 * 1024;
      await expectLater(net.ApkDownload(url('/apk'), 2014, payload.length, shaX, trusted: trusted).run((_) {}), throwsA(anything));
      badRange = true;
      final path = await net.ApkDownload(url('/apk'), 2014, payload.length, shaX, trusted: trusted).run((_) {});
      expect(seenRanges.last, isNull); // lượt cuối không gửi Range
      expect(await File(path).readAsBytes(), payload);
    });

    test('phần tải dở gắn với đúng tệp: SHA khác → không nối tiếp', () async {
      failAfter = 60 * 1024;
      await expectLater(net.ApkDownload(url('/apk'), 2014, payload.length, shaX, trusted: trusted).run((_) {}), throwsA(anything));
      expect(await net.ApkDownload(url('/apk'), 2014, payload.length, 'f' * 64, trusted: trusted).existingBytes(), 0);
      expect(await net.ApkDownload(url('/apk'), 2014, payload.length, shaX, trusted: trusted).existingBytes(), greaterThan(0));
    });

    test('máy chủ không hỗ trợ Range → tải lại từ đầu, vẫn đúng', () async {
      failAfter = 50 * 1024;
      await expectLater(net.ApkDownload(url('/apk'), 2014, payload.length, shaX, trusted: trusted).run((_) {}), throwsA(anything));
      supportRange = false;
      final path = await net.ApkDownload(url('/apk'), 2014, payload.length, shaX, trusted: trusted).run((_) {});
      expect(await File(path).readAsBytes(), payload);
    });

    test('redirect cùng host được phép, sang host lạ bị chặn', () async {
      final ok = await net.ApkDownload(url('/redirect-ok'), 1, payload.length, shaX, trusted: trusted).run((_) {});
      expect(await File(ok).length(), payload.length);
      await expectLater(
        net.ApkDownload(url('/redirect-evil'), 2, payload.length, shaX, trusted: trusted).run((_) {}),
        throwsA(isA<UpdateException>().having((e) => e.retryable, 'retryable', false)),
      );
    });

    test('404 và sai dung lượng báo lỗi rõ; sai dung lượng không giữ tệp dở', () async {
      await expectLater(net.ApkDownload(url('/none'), 3, 10, shaX, trusted: trusted).run((_) {}), throwsA(isA<UpdateException>()));
      await expectLater(net.ApkDownload(url('/apk'), 4, payload.length - 1, shaX, trusted: trusted).run((_) {}), throwsA(isA<UpdateException>()));
      expect(dir.listSync().where((f) => f.path.contains('LinTin-4-')), isEmpty);
    });

    test('huỷ → xoá tệp dở', () async {
      final d = net.ApkDownload(url('/slow'), 5, payload.length, shaX, trusted: trusted);
      final f = d.run((_) {});
      await Future<void>.delayed(const Duration(milliseconds: 300));
      d.cancel();
      await expectLater(f, throwsA(isA<net.DownloadCancelled>()));
      expect(dir.listSync(), isEmpty);
    });

    test('dọn thư mục: giữ bản đang cần, xoá bản đã cài / tệp lạ', () async {
      const h = '0123456789abcdef';
      for (final n in ['LinTin-10-$h.apk', 'LinTin-11-$h.apk.part', 'LinTin-12-$h.apk', 'LinTin-12.apk', 'rac.tmp']) {
        File('${dir.path}/$n').writeAsStringSync('x');
      }
      await net.cleanUpdateDir(installedVersionCode: 11);
      expect(dir.listSync().map((f) => f.uri.pathSegments.last), ['LinTin-12-$h.apk']);
      // Cùng versionCode nhưng tệp khác (đổi sang APK ABI khác) → xoá
      await net.cleanUpdateDir(keepVersionCode: 12, keepSha256: 'f' * 64);
      expect(dir.listSync(), isEmpty);
    });
  });
}
