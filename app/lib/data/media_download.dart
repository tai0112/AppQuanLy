import 'dart:convert';
import 'dart:typed_data';

import 'package:dio/dio.dart';

import 'api.dart';
import 'media_saver.dart';

/// Lỗi tải / lưu ảnh đã dịch sang tiếng Việt. [cancelled]: người dùng tự huỷ (không báo lỗi).
class MediaDownloadException implements Exception {
  const MediaDownloadException(this.message, {this.cancelled = false, this.denied = false});
  final String message;
  final bool cancelled;

  /// Hệ điều hành từ chối quyền lưu vào Thư viện ảnh → gợi ý lưu vào Tệp.
  final bool denied;
  @override
  String toString() => message;
}

/// Giới hạn kích thước ảnh tải về (máy chủ giới hạn 15MB lúc tải lên; chừa biên).
const maxImageDownloadBytes = 20 * 1024 * 1024;

/// Nhận diện ảnh theo chữ ký đầu file — không tin Content-Type / đuôi file. null = không phải ảnh hỗ trợ.
String? sniffImageMime(List<int> b) {
  bool at(int i, List<int> sig) {
    if (b.length < i + sig.length) return false;
    for (var k = 0; k < sig.length; k++) {
      if (b[i + k] != sig[k]) return false;
    }
    return true;
  }

  if (at(0, const [0xFF, 0xD8, 0xFF])) return 'image/jpeg';
  if (at(0, const [0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A])) return 'image/png';
  if (at(0, ascii.encode('GIF8'))) return 'image/gif';
  if (at(0, ascii.encode('RIFF')) && at(8, ascii.encode('WEBP'))) return 'image/webp';
  if (at(4, ascii.encode('ftyp')) && b.length >= 12) {
    final brand = ascii.decode(b.sublist(8, 12), allowInvalid: true);
    if (const {'heic', 'heix', 'hevc', 'hevx', 'mif1', 'msf1', 'heim', 'heis'}.contains(brand)) return 'image/heic';
  }
  return null;
}

String imageExtension(String mime) => switch (mime) {
  'image/png' => 'png',
  'image/gif' => 'gif',
  'image/webp' => 'webp',
  'image/heic' => 'heic',
  _ => 'jpg',
};

/// Tên file trung tính: không chứa nội dung chat, tên người, vị trí hay mã file. VD LinTin_20261206_142501.jpg
String safeImageFileName(DateTime now, String mime) {
  String two(int v) => v.toString().padLeft(2, '0');
  return 'LinTin_${now.year}${two(now.month)}${two(now.day)}_${two(now.hour)}${two(now.minute)}${two(now.second)}.${imageExtension(mime)}';
}

/// Tải ảnh gốc đang lưu trên máy chủ qua kênh đã xác thực (máy chủ kiểm tra quyền xem theo tin nhắn / bài viết / chặn).
/// Ảnh trên máy chủ là bản app đã nén lúc tải lên — không có "ảnh gốc trước nén".
Future<({Uint8List bytes, String mime})> fetchImageForSave(
  ApiClient api,
  String fileId, {
  CancelToken? cancel,
  void Function(double progress)? onProgress,
  Duration timeout = const Duration(seconds: 60),
}) async {
  if (!RegExp(r'^[0-9a-fA-F-]{36}$').hasMatch(fileId)) throw const MediaDownloadException('Ảnh không hợp lệ');
  try {
    final r = await api.getBytes(
      '/files/$fileId/download',
      cancelToken: cancel,
      timeout: timeout,
      onReceiveProgress: (got, total) {
        if (total > maxImageDownloadBytes || got > maxImageDownloadBytes) {
          cancel?.cancel('too-large');
          return;
        }
        if (total > 0) onProgress?.call(got / total);
      },
    );
    final data = r.data ?? const <int>[];
    if (data.length > maxImageDownloadBytes) throw const MediaDownloadException('Ảnh quá lớn để tải về');
    if (data.isEmpty) throw const MediaDownloadException('File ảnh trống hoặc bị hỏng');
    final mime = sniffImageMime(data);
    if (mime == null) throw const MediaDownloadException('File ảnh bị hỏng hoặc không đúng định dạng');
    return (bytes: data is Uint8List ? data : Uint8List.fromList(data), mime: mime);
  } on DioException catch (e) {
    throw describeDownloadError(e);
  }
}

/// Phân loại lỗi tải → thông điệp rõ ràng (không chứa URL / token).
MediaDownloadException describeDownloadError(DioException e) {
  if (e.type == DioExceptionType.cancel) {
    return e.error == 'too-large' ? const MediaDownloadException('Ảnh quá lớn để tải về') : const MediaDownloadException('Đã huỷ tải ảnh', cancelled: true);
  }
  if (e.type == DioExceptionType.receiveTimeout || e.type == DioExceptionType.connectionTimeout || e.type == DioExceptionType.sendTimeout) {
    return const MediaDownloadException('Tải ảnh quá lâu · kiểm tra mạng rồi thử lại');
  }
  final res = e.response;
  if (res == null) return const MediaDownloadException('Không kết nối được máy chủ · thử lại khi có mạng');
  switch (res.statusCode) {
    case 401:
      return const MediaDownloadException('Phiên đăng nhập đã hết hạn · đăng nhập lại để tải ảnh');
    case 403:
    case 404:
      return const MediaDownloadException('Ảnh không còn tồn tại hoặc bạn không có quyền tải');
  }
  // Lỗi nghiệp vụ dạng {error:{message}} trong thân trả về (bytes)
  try {
    final raw = res.data;
    final body = jsonDecode(utf8.decode(raw is List<int> ? raw : const <int>[]));
    final msg = body is Map && body['error'] is Map ? (body['error'] as Map)['message'] as String? : null;
    if (msg != null && msg.isNotEmpty) return MediaDownloadException(msg);
  } catch (_) {}
  return MediaDownloadException('Lỗi máy chủ (${res.statusCode}) · thử lại sau');
}

/// Tải + lưu một ảnh. Thành công chỉ khi hệ điều hành / trình duyệt xác nhận đã ghi. Trả về câu báo thành công.
Future<String> downloadAndSaveImage(
  ApiClient api,
  String fileId, {
  CancelToken? cancel,
  void Function(double progress)? onProgress,
  DateTime Function() now = DateTime.now,
  Future<Uint8List?> Function(String fileId)? pendingLocal,
}) async {
  // Ảnh của chính mình chưa kịp tải lên máy chủ: lưu từ bản trên máy (không có trên máy chủ để tải)
  final local = await pendingLocal?.call(fileId);
  final localMime = local == null ? null : sniffImageMime(local);
  final f = local != null && localMime != null ? (bytes: local, mime: localMime) : await fetchImageForSave(api, fileId, cancel: cancel, onProgress: onProgress);
  if (cancel?.isCancelled == true) throw const MediaDownloadException('Đã huỷ tải ảnh', cancelled: true);
  return MediaSaver.instance.saveImage(f.bytes, safeImageFileName(now(), f.mime), f.mime);
}
