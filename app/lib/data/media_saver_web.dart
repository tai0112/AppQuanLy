import 'dart:js_interop';
import 'dart:typed_data';

import 'package:web/web.dart' as web;

import 'media_download.dart';
import 'media_saver.dart';

MediaSaver createSaver() => _WebSaver();

/// Web: tạo Blob từ bytes đã tải qua kênh xác thực (không dùng URL công khai, không gắn token vào URL),
/// bấm thẻ <a download> rồi thu hồi object URL để giải phóng bộ nhớ.
class _WebSaver implements MediaSaver {
  @override
  Future<String> saveImage(Uint8List bytes, String fileName, String mime) async {
    String? url;
    try {
      final blob = web.Blob([bytes.toJS].toJS, web.BlobPropertyBag(type: mime));
      url = web.URL.createObjectURL(blob);
      final a = web.HTMLAnchorElement()
        ..href = url
        ..download = fileName
        ..style.display = 'none';
      web.document.body?.append(a);
      a.click();
      a.remove();
      // Trình duyệt tự quản lý việc ghi file; ta chỉ xác nhận đã chuyển ảnh cho trình duyệt tải xuống.
      return 'Đã chuyển ảnh cho trình duyệt tải xuống';
    } catch (_) {
      throw const MediaDownloadException('Trình duyệt không tải được ảnh · thử lại');
    } finally {
      final u = url;
      if (u != null) Future<void>.delayed(const Duration(seconds: 2), () => web.URL.revokeObjectURL(u));
    }
  }

  @override
  Future<String?> saveToFiles(Uint8List bytes, String fileName, String mime) => saveImage(bytes, fileName, mime);
}
