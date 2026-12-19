import 'package:flutter/foundation.dart';

/// Cấu hình chung. Địa chỉ server có thể đổi trong Cài đặt (lưu ở máy).
class AppConfig {
  /// Máy chủ chính thức (bản phát hành iOS / Android dùng mặc định).
  static const prodApiUrl = 'https://api.lehuutai.xyz';

  /// Ghi đè khi build: --dart-define=API_URL=http://192.168.1.10:5000
  static const _envUrl = String.fromEnvironment('API_URL');

  static String defaultApiUrl() {
    if (_envUrl.isNotEmpty) return _envUrl;
    // Bản web được phục vụ chung cổng với API → dùng luôn origin hiện tại.
    if (kIsWeb) {
      final origin = Uri.base.origin;
      return origin.contains(':5000') || !origin.contains('localhost') ? origin : 'http://localhost:5000';
    }
    // Bản phát hành (App Store, APK release) → máy chủ chính thức.
    if (kReleaseMode) return prodApiUrl;
    // Chạy debug: Android emulator truy cập máy host qua 10.0.2.2; iOS simulator dùng localhost.
    if (defaultTargetPlatform == TargetPlatform.android) return 'http://10.0.2.2:5000';
    return 'http://localhost:5000';
  }

  // ── Cập nhật APK (Android phân phối trực tiếp) ─────────────────────────────────────────────────────────────
  // Máy chủ phát hành CHỐT lúc build — đổi "Máy chủ" trong Cài đặt KHÔNG đổi nơi lấy APK.
  //   --dart-define=UPDATE_URL=https://...        máy chủ phát hành khác (mặc định = prodApiUrl)
  //   --dart-define=UPDATE_HOSTS=cdn.example.com  thêm host tải APK tin cậy (phân cách dấu phẩy, kiểm cả sau redirect)
  //   --dart-define=DIRECT_APK=false              tắt mục Cập nhật ứng dụng (VD bản phát qua cửa hàng)
  static const _updateUrl = String.fromEnvironment('UPDATE_URL');
  static const _updateHosts = String.fromEnvironment('UPDATE_HOSTS');
  static const directApkChannel = bool.fromEnvironment('DIRECT_APK', defaultValue: true);

  /// Gốc máy chủ phát hành. Bản debug (chưa đặt UPDATE_URL) dùng máy chủ dev để thử nghiệm.
  static String updateBaseUrl() => _updateUrl.isNotEmpty ? _updateUrl : (kReleaseMode ? prodApiUrl : defaultApiUrl());

  /// Host được phép phục vụ manifest / APK.
  static Set<String> trustedUpdateHosts() => {
    Uri.parse(updateBaseUrl()).host.toLowerCase(),
    for (final h in _updateHosts.split(','))
      if (h.trim().isNotEmpty) h.trim().toLowerCase(),
  };

  /// Chỉ bản debug mới cho phép http (máy chủ dev trong LAN); bản phát hành bắt buộc HTTPS.
  static bool get updateAllowsHttp => !kReleaseMode;

  static const syncInterval = Duration(seconds: 60);

  /// Ảnh chứng từ gợi ý tối đa cho mỗi bản ghi (khoản nợ / lần thu trả).
  static const maxPhotosPerRecord = 10;

  /// Giới hạn mỗi ảnh — khớp FileService.MaxSize phía server (15 MiB).
  static const maxPhotoBytes = 15 * 1024 * 1024;
  static const appName = 'LinTin';
}
