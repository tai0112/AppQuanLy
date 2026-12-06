import 'dart:io';
import 'dart:typed_data';

import 'package:file_picker/file_picker.dart';
import 'package:gal/gal.dart';
import 'package:path_provider/path_provider.dart';

import 'media_download.dart';
import 'media_saver.dart';

MediaSaver createSaver() => _IoSaver();

class _IoSaver implements MediaSaver {
  @override
  Future<String> saveImage(Uint8List bytes, String fileName, String mime) async {
    if (Platform.isAndroid || Platform.isIOS) {
      try {
        // iOS: chỉ xin quyền "thêm ảnh" (toAlbum=false); Android 10+: không cần quyền
        if (!await Gal.hasPermission() && !await Gal.requestPermission()) {
          throw const MediaDownloadException('Chưa được phép lưu vào Thư viện ảnh', denied: true);
        }
        final dot = fileName.lastIndexOf('.');
        await Gal.putImageBytes(bytes, name: dot > 0 ? fileName.substring(0, dot) : fileName);
        return 'Đã lưu ảnh vào Thư viện ảnh';
      } on GalException catch (e) {
        throw switch (e.type) {
          GalExceptionType.permissionDenied => const MediaDownloadException('Chưa được phép lưu vào Thư viện ảnh', denied: true),
          GalExceptionType.notEnoughSpace => const MediaDownloadException('Máy không đủ dung lượng để lưu ảnh'),
          GalExceptionType.notSupportedFormat => const MediaDownloadException('Thiết bị không hỗ trợ định dạng ảnh này'),
          GalExceptionType.unexpected => const MediaDownloadException('Không lưu được ảnh · thử lại'),
        };
      }
    }
    // Desktop: thư mục Tải xuống (không ghi đè file sẵn có)
    try {
      final dir = await getDownloadsDirectory() ?? await getApplicationDocumentsDirectory();
      var file = File('${dir.path}/$fileName');
      for (var i = 1; await file.exists(); i++) {
        final dot = fileName.lastIndexOf('.');
        file = File('${dir.path}/${fileName.substring(0, dot)}_$i${fileName.substring(dot)}');
      }
      await file.writeAsBytes(bytes, flush: true);
      return 'Đã lưu ảnh vào thư mục Tải xuống';
    } on FileSystemException catch (e) {
      final full = e.osError?.errorCode == 28; // ENOSPC
      throw MediaDownloadException(full ? 'Máy không đủ dung lượng để lưu ảnh' : 'Không lưu được ảnh · thử lại');
    }
  }

  @override
  Future<String?> saveToFiles(Uint8List bytes, String fileName, String mime) async {
    try {
      final uri = await FilePicker.saveFile(fileName: fileName, bytes: bytes, mimeType: mime, dialogTitle: 'Lưu ảnh');
      return uri == null ? null : 'Đã lưu ảnh vào Tệp';
    } catch (_) {
      throw const MediaDownloadException('Không lưu được ảnh vào Tệp · thử lại');
    }
  }
}
