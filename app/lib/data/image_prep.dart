import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:image/image.dart' as img;

import 'limits.dart';

/// Định dạng thật theo chữ ký tệp (không tin đuôi tên / MIME của bộ chọn ảnh). Không nhận ra → [fallback].
String sniffImageMime(Uint8List b, {String fallback = 'image/jpeg'}) {
  bool at(int o, List<int> sig) => b.length >= o + sig.length && List.generate(sig.length, (i) => b[o + i] == sig[i]).every((x) => x);
  if (at(0, const [0xFF, 0xD8, 0xFF])) return 'image/jpeg';
  if (at(0, const [0x89, 0x50, 0x4E, 0x47])) return 'image/png';
  if (at(0, 'GIF8'.codeUnits)) return 'image/gif';
  if (at(0, 'RIFF'.codeUnits) && at(8, 'WEBP'.codeUnits)) return 'image/webp';
  if (at(4, 'ftyp'.codeUnits) && b.length >= 12) {
    final brand = String.fromCharCodes(b.sublist(8, 12));
    if (const {'heic', 'heix', 'heim', 'heis', 'hevc', 'hevx'}.contains(brand)) return 'image/heic';
    if (const {'mif1', 'msf1', 'heif'}.contains(brand)) return 'image/heif';
  }
  return fallback;
}

/// Kết quả chuẩn bị một ảnh để tải lên.
///  - [compressed] = false: [bytes] là ảnh GỐC (giữ nguyên HEIC / GIF động / PNG…), không nén.
///  - [compressed] = true: ảnh gốc vượt trần → đã mã hoá lại MỘT lần thành JPEG ≤ trần; ảnh gốc vẫn giữ trên máy.
///  - [tooLarge] = true: vượt trần và không nén được xuống dưới trần → không thêm, báo người dùng ([reason] = câu báo riêng nếu có).
///    GIF vượt trần luôn rơi vào đây (chưa có bộ nén giữ chuyển động — không bao giờ đổi thành JPEG tĩnh).
class PreparedImage {
  const PreparedImage(this.bytes, this.mime, {this.compressed = false, this.tooLarge = false, this.reason, required this.originalLength});
  final Uint8List bytes;
  final String mime;
  final bool compressed;
  final bool tooLarge;
  final String? reason;
  final int originalLength;
}

/// Dung lượng trần dễ đọc: 5 MB, 2,5 MB, 512 KB.
String formatLimitBytes(int bytes) {
  String num(double v) => (v == v.roundToDouble() ? v.toStringAsFixed(0) : v.toStringAsFixed(1)).replaceAll('.', ',');
  if (bytes >= 1024 * 1024) return '${num(bytes / (1024 * 1024))} MB';
  if (bytes >= 1024) return '${num(bytes / 1024)} KB';
  return '$bytes byte';
}

/// Câu báo khi GIF vượt trần tải lên (trần lấy từ cấu hình hiện hành).
String gifTooLargeMessage(int limit) => 'GIF vượt giới hạn ${formatLimitBytes(limit)}. Hãy chọn GIF nhỏ hơn để giữ chuyển động.';

/// Mã hoá lại ảnh xuống ≤ [maxBytes] (null = không làm được). Tách ra để test đếm số lần nén.
typedef ImageReencoder = Future<Uint8List?> Function(Uint8List bytes, int maxBytes);

/// Đếm số lần nén thật (chỉ để test khẳng định "không nén lặp").
@visibleForTesting
int debugReencodeCount = 0;

/// Chuẩn bị ảnh vừa chọn: ≤ trần → giữ nguyên byte; > trần → nén một lần. Gọi đúng MỘT lần lúc chọn ảnh — bản nén được lưu riêng
/// và dùng lại cho mọi lần gửi lại (xem [LocalStore.addFile] `uploadBytes`), nên không bao giờ nén chồng.
Future<PreparedImage> prepareImageForUpload(Uint8List bytes, {String? mime, int? maxBytes, ImageReencoder? reencode}) async {
  final limit = maxBytes ?? ClientLimits.compressAboveBytes;
  final real = sniffImageMime(bytes, fallback: mime ?? 'image/jpeg');
  if (bytes.length <= limit) return PreparedImage(bytes, real, originalLength: bytes.length);
  // GIF (động hay tĩnh đều không phân biệt chắc chắn được) vượt trần → từ chối TRƯỚC đường mã hoá JPEG: giữ chuyển động, báo rõ.
  if (real == 'image/gif') return PreparedImage(bytes, real, tooLarge: true, reason: gifTooLargeMessage(limit), originalLength: bytes.length);
  debugReencodeCount++;
  Uint8List? out;
  try {
    out = await (reencode ?? _reencodeJpeg)(bytes, limit);
  } catch (_) {
    out = null;
  }
  if (out == null || out.length > limit) return PreparedImage(bytes, real, tooLarge: true, originalLength: bytes.length);
  return PreparedImage(out, 'image/jpeg', compressed: true, originalLength: bytes.length);
}

/// Giải mã bằng bộ giải mã của nền tảng (đọc được HEIC trên iOS / Android, mọi định dạng trình duyệt hỗ trợ), thu nhỏ cạnh dài
/// dần (4096 → 1600 px) rồi mã hoá JPEG trong isolate cho tới khi ≤ trần. Không dùng cho GIF (bị chặn trước ở [prepareImageForUpload]).
Future<Uint8List?> _reencodeJpeg(Uint8List bytes, int maxBytes) async {
  final buffer = await ui.ImmutableBuffer.fromUint8List(bytes);
  final desc = await ui.ImageDescriptor.encoded(buffer);
  try {
    final w = desc.width, h = desc.height;
    for (final (edge, quality) in const [(4096, 85), (3072, 82), (2560, 80), (2048, 78), (1600, 75)]) {
      final scale = (w > h ? w : h) > edge ? edge / (w > h ? w : h) : 1.0;
      final tw = (w * scale).round().clamp(1, w), th = (h * scale).round().clamp(1, h);
      final codec = await desc.instantiateCodec(targetWidth: tw, targetHeight: th);
      final frame = await codec.getNextFrame();
      final rgba = await frame.image.toByteData(format: ui.ImageByteFormat.rawRgba);
      frame.image.dispose();
      codec.dispose();
      if (rgba == null) return null;
      final jpg = await compute(_encodeJpg, (rgba.buffer.asUint8List(), tw, th, quality));
      if (jpg.length <= maxBytes) return jpg;
    }
    return null;
  } finally {
    desc.dispose();
    buffer.dispose();
  }
}

Uint8List _encodeJpg((Uint8List, int, int, int) a) {
  final image = img.Image.fromBytes(width: a.$2, height: a.$3, bytes: a.$1.buffer, numChannels: 4, order: img.ChannelOrder.rgba);
  return img.encodeJpg(image, quality: a.$4);
}
