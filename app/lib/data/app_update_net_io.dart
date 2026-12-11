import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:path_provider/path_provider.dart';

import 'app_update.dart' show UpdateException;

/// Mạng + tệp cho cập nhật APK (dart:io). Không gửi token đăng nhập: manifest và APK là công khai.
/// Tự xử lý redirect để kiểm từng chặng (HTTPS + host tin cậy) — kể cả host cuối.

class DownloadCancelled implements Exception {}

const _connectTimeout = Duration(seconds: 15);
const _idleTimeout = Duration(seconds: 30);
const _maxRedirects = 5;

HttpClient _newClient() => HttpClient()
  ..connectionTimeout = _connectTimeout
  ..idleTimeout = const Duration(seconds: 5)
  ..userAgent = 'LinTin-Android-Updater';

/// Mở request theo redirect thủ công; mỗi chặng phải được [trusted] chấp nhận.
Future<HttpClientResponse> _open(HttpClient c, Uri url, bool Function(Uri) trusted, {Map<String, String> headers = const {}}) async {
  var u = url;
  for (var hop = 0; hop <= _maxRedirects; hop++) {
    if (!trusted(u)) throw const UpdateException('Địa chỉ tải không thuộc máy chủ phát hành tin cậy', retryable: false);
    final req = await c.getUrl(u).timeout(_connectTimeout);
    req.followRedirects = false;
    headers.forEach(req.headers.set);
    final res = await req.close().timeout(_idleTimeout);
    if (res.isRedirect) {
      final loc = res.headers.value(HttpHeaders.locationHeader);
      await res.drain<void>().catchError((_) {});
      if (loc == null) throw const UpdateException('Máy chủ chuyển hướng không hợp lệ');
      u = u.resolve(loc);
      continue;
    }
    return res;
  }
  throw const UpdateException('Máy chủ chuyển hướng quá nhiều lần');
}

Future<Object?> fetchJson(Uri url, {required bool Function(Uri) trusted}) async {
  final c = _newClient();
  try {
    final res = await _open(c, url, trusted, headers: {'accept': 'application/json'});
    if (res.statusCode == 404) {
      await res.drain<void>();
      throw const UpdateException('Máy chủ chưa hỗ trợ cập nhật ứng dụng');
    }
    if (res.statusCode != 200) {
      await res.drain<void>();
      throw UpdateException('Máy chủ cập nhật đang lỗi (${res.statusCode}). Thử lại sau.');
    }
    final text = await res.transform(utf8.decoder).join().timeout(_idleTimeout);
    if (text.length > 64 * 1024) throw const UpdateException('Máy chủ trả dữ liệu cập nhật không hợp lệ');
    try {
      return jsonDecode(text);
    } on FormatException {
      throw const UpdateException('Máy chủ trả dữ liệu cập nhật không hợp lệ');
    }
  } finally {
    c.close(force: true);
  }
}

String describeError(Object e) => switch (e) {
  UpdateException(:final message) => message,
  TimeoutException() => 'Kết nối quá chậm hoặc bị gián đoạn.',
  SocketException() => 'Không kết nối được máy chủ — kiểm tra mạng rồi thử lại.',
  HandshakeException() || TlsException() => 'Kết nối bảo mật tới máy chủ cập nhật thất bại.',
  HttpException() => 'Kết nối bị gián đoạn.',
  FileSystemException(:final osError) when osError?.errorCode == 28 => 'Máy đã hết dung lượng trống.',
  FileSystemException() => 'Không ghi được tệp cập nhật trên máy.',
  _ => 'Có lỗi khi cập nhật: $e',
};

/// Chỉ dùng trong test: thư mục thay cho thư mục riêng của app.
Directory? updateDirOverride;

Future<Directory> _dir() async {
  final d = updateDirOverride ?? Directory('${(await getApplicationSupportDirectory()).path}/app_update');
  if (!await d.exists()) await d.create(recursive: true);
  return d;
}

/// Tệp tải gắn với đúng artifact: LinTin-{versionCode}-{16 ký tự đầu SHA-256}.apk(.part) — phần tải dở chỉ được nối tiếp
/// khi cùng tệp trên máy chủ (đổi sang APK ABI khác / bản phát khác → tên khác → tải lại từ đầu).
final _nameRx = RegExp(r'^LinTin-(\d+)-([0-9a-f]{16})\.apk(\.part)?$');

String _fileBase(int versionCode, String sha256) => 'LinTin-$versionCode-${sha256.substring(0, 16)}';

/// Dọn thư mục tải:
///  - [keepVersionCode] (+ [keepSha256]): giữ tệp của bản/tệp này, xoá mọi tệp khác;
///  - [installedVersionCode]: xoá tệp của bản đã cài (≤), giữ bản mới hơn đang tải dở (trừ khi quá 7 ngày);
///  - không truyền gì: xoá hết.
Future<void> cleanUpdateDir({int? keepVersionCode, String? keepSha256, int? installedVersionCode}) async {
  try {
    final d = await _dir();
    final now = DateTime.now();
    await for (final f in d.list()) {
      if (f is! File) continue;
      final m = _nameRx.firstMatch(f.uri.pathSegments.last);
      final vc = m == null ? null : int.parse(m.group(1)!);
      final bool keep;
      if (vc == null) {
        keep = false;
      } else if (keepVersionCode != null) {
        keep = vc == keepVersionCode && (keepSha256 == null || keepSha256.startsWith(m!.group(2)!));
      } else if (installedVersionCode != null) {
        keep = vc > installedVersionCode && now.difference(await f.lastModified()).inDays < 7;
      } else {
        keep = false;
      }
      if (!keep) await f.delete().catchError((_) => f);
    }
  } catch (_) {}
}

Future<void> deleteFile(String path) async {
  try {
    await File(path).delete();
  } catch (_) {}
}

Future<bool> fileExists(String path) => File(path).exists();

/// Một lượt tải APK: ghi vào `.part`, tải tiếp bằng Range nếu có phần dở, xong thì đổi tên thành `.apk`.
class ApkDownload {
  ApkDownload(this.url, this.versionCode, this.size, this.sha256, {required this.trusted});
  final Uri url;
  final int versionCode;
  final int size;
  final String sha256;
  final bool Function(Uri) trusted;

  HttpClient? _client;
  StreamSubscription<List<int>>? _sub;
  Completer<void>? _done;
  bool _cancelled = false;

  Future<File> _part() async => File('${(await _dir()).path}/${_fileBase(versionCode, sha256)}.apk.part');
  Future<File> _final() async => File('${(await _dir()).path}/${_fileBase(versionCode, sha256)}.apk');

  /// Số byte đã có (tải dở lần trước) để hiện tiến độ ngay.
  Future<int> existingBytes() async {
    final f = await _final();
    if (await f.exists() && await f.length() == size) return size;
    final p = await _part();
    if (!await p.exists()) return 0;
    final n = await p.length();
    if (n > size) {
      await p.delete();
      return 0;
    }
    return n;
  }

  Future<String> run(void Function(int received) onProgress) async {
    if (_cancelled) throw DownloadCancelled(); // huỷ trước khi bắt đầu → không mở kết nối
    final target = await _final();
    if (await target.exists() && await target.length() == size) return target.path;
    final part = await _part();
    var have = await existingBytes();
    final c = _client = _newClient();
    IOSink? sink;
    try {
      var res = await _open(c, url, trusted, headers: {if (have > 0) 'range': 'bytes=$have-'});
      if (_cancelled) throw DownloadCancelled();
      if (have > 0 && res.statusCode == 200) {
        have = 0; // máy chủ không hỗ trợ tải tiếp → tải lại từ đầu
      } else if (have > 0 && res.statusCode == 206 && !_rangeMatches(res.headers.value(HttpHeaders.contentRangeHeader), have, size)) {
        // Phạm vi trả về không khớp phần đã có (CDN/proxy lệch) → bỏ phần dở, tải lại cả tệp
        await res.drain<void>().catchError((_) {});
        await part.delete().catchError((_) => part);
        have = 0;
        res = await _open(c, url, trusted);
      } else if (have > 0 && res.statusCode == 416) {
        await res.drain<void>();
        await part.delete().catchError((_) => part);
        have = 0;
        res = await _open(c, url, trusted);
      }
      if (res.statusCode == 404) throw const UpdateException('Không tìm thấy tệp cập nhật trên máy chủ (404). Thử kiểm tra lại sau.');
      if (res.statusCode != 200 && res.statusCode != 206) throw UpdateException('Máy chủ trả lỗi ${res.statusCode} khi tải.');
      final expectRest = size - have;
      if (res.contentLength >= 0 && res.contentLength != expectRest) {
        throw const UpdateException('Dung lượng tệp trên máy chủ khác thông tin bản phát.', retryable: false);
      }
      sink = part.openWrite(mode: have > 0 ? FileMode.append : FileMode.write);
      var got = have;
      onProgress(got);
      final done = _done = Completer<void>();
      _sub = res
          .timeout(_idleTimeout)
          .listen(
            (chunk) {
              got += chunk.length;
              if (got > size) {
                _sub?.cancel();
                if (!done.isCompleted) done.completeError(const UpdateException('Tệp tải về lớn hơn thông tin bản phát.'));
                return;
              }
              sink!.add(chunk);
              onProgress(got);
            },
            onError: (Object e) {
              if (!done.isCompleted) done.completeError(e);
            },
            onDone: () {
              if (!done.isCompleted) done.complete();
            },
            cancelOnError: true,
          );
      await done.future;
      await sink.flush();
      await sink.close();
      sink = null;
      if (_cancelled) throw DownloadCancelled();
      if (got != size) throw const UpdateException('Tải chưa đủ tệp — kết nối bị ngắt. Bấm thử lại để tải tiếp.');
      await part.rename(target.path);
      return target.path;
    } catch (e) {
      await sink?.close().catchError((_) {});
      if (_cancelled || e is DownloadCancelled) {
        await part.delete().catchError((_) => part);
        throw DownloadCancelled();
      }
      // Tệp lớn hơn / sai dung lượng → không giữ phần dở
      if (e is UpdateException && !e.retryable) await part.delete().catchError((_) => part);
      rethrow;
    } finally {
      _sub = null;
      c.close(force: true);
      _client = null;
    }
  }

  /// `Content-Range: bytes {have}-{size-1}/{size}` — đúng điểm nối tiếp và đúng tổng dung lượng.
  static bool _rangeMatches(String? header, int have, int size) {
    final m = RegExp(r'^bytes (\d+)-(\d+)/(\d+|\*)$').firstMatch(header?.trim() ?? '');
    if (m == null) return false;
    return int.parse(m.group(1)!) == have && int.parse(m.group(2)!) == size - 1 && (m.group(3) == '*' || int.parse(m.group(3)!) == size);
  }

  void cancel() {
    _cancelled = true;
    _sub?.cancel();
    final d = _done;
    if (d != null && !d.isCompleted) d.completeError(DownloadCancelled());
    _client?.close(force: true);
  }
}
