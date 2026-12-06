import 'dart:typed_data';

import 'media_saver_web.dart' if (dart.library.io) 'media_saver_io.dart' as impl;

/// Lưu ảnh ra ngoài app theo khả năng nền tảng, quyền tối thiểu:
///  - Android: MediaStore (gal) — không cần quyền trên Android 10+, không xin quyền đọc / toàn bộ bộ nhớ.
///  - iOS: Thư viện ảnh chế độ "chỉ thêm" (NSPhotoLibraryAddUsageDescription); bị từ chối → gợi ý lưu vào Tệp.
///  - Web: tải xuống qua trình duyệt từ bytes đã xác thực, thu hồi object URL ngay sau đó.
///  - Desktop: thư mục Tải xuống.
/// Ném [MediaDownloadException] khi lỗi; chỉ trả về khi nền tảng xác nhận đã ghi.
abstract class MediaSaver {
  /// Thay bằng bản giả trong test.
  static MediaSaver instance = impl.createSaver();

  /// Trả về câu báo thành công (vd "Đã lưu vào Thư viện ảnh").
  Future<String> saveImage(Uint8List bytes, String fileName, String mime);

  /// Lưu vào Tệp (hộp thoại chọn nơi lưu của hệ điều hành) — dự phòng khi không được phép ghi Thư viện ảnh.
  /// null nếu người dùng huỷ.
  Future<String?> saveToFiles(Uint8List bytes, String fileName, String mime);
}
