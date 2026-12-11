// Web / nền tảng không có dart:io: mục cập nhật APK không hiển thị, các hàm này không bao giờ được gọi.

class DownloadCancelled implements Exception {}

Future<Object?> fetchJson(Uri url, {required bool Function(Uri) trusted}) => throw UnsupportedError('app update');

String describeError(Object e) => 'Không cập nhật được trên nền tảng này.';

Future<void> cleanUpdateDir({int? keepVersionCode, String? keepSha256, int? installedVersionCode}) async {}

Future<void> deleteFile(String path) async {}

Future<bool> fileExists(String path) async => false;

class ApkDownload {
  ApkDownload(Uri url, int versionCode, int size, String sha256, {required bool Function(Uri) trusted});
  Future<int> existingBytes() async => 0;
  Future<String> run(void Function(int received) onProgress) => throw UnsupportedError('app update');
  void cancel() {}
}
