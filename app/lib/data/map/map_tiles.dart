// Cấu hình nguồn ảnh nền bản đồ (tile) + HTTP client RIÊNG cho tile.
//
// Quy tắc (OSM Tile Usage Policy, xem docs/map/HANDOVER.md):
// - Một URL HTTPS duy nhất, không chia subdomain; định danh ứng dụng thật (application ID từng nền tảng) trong User-Agent.
// - Client tile KHÔNG dùng chung với client có JWT của LinTin: không gửi Authorization / Cookie / Referer, không gửi tên,
//   tiền, ghi chú hay danh sách toạ độ giao dịch. Máy chủ tile chỉ nhận IP, định danh ứng dụng và ô bản đồ đang xem.
// - 403 / 429: dừng gọi lặp (ngắt mạch), tôn trọng Retry-After, giao diện chuyển sang danh sách; thử lại chỉ khi người dùng bấm.
// - Công tắc tắt nền bản đồ: cài đặt trên máy (meta 'mapTiles' = 'off') hoặc lúc build `--dart-define=LHT_MAP_TILES=off`.
import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;

import '../local_store.dart';

class MapTileConfig {
  const MapTileConfig({
    required this.urlTemplate,
    required this.attribution,
    required this.copyrightUrl,
    this.maxNativeZoom = 19,
    this.minZoom = 2,
    this.maxZoom = 19,
  });

  /// Nguồn mặc định: máy chủ tile công cộng của OSM (một URL HTTPS, không subdomain). Đổi được lúc build không sửa xử lý tiền.
  static const osm = MapTileConfig(
    urlTemplate: String.fromEnvironment('LHT_MAP_TILE_URL', defaultValue: 'https://tile.openstreetmap.org/{z}/{x}/{y}.png'),
    attribution: String.fromEnvironment('LHT_MAP_ATTRIBUTION', defaultValue: '© OpenStreetMap contributors'),
    copyrightUrl: String.fromEnvironment('LHT_MAP_COPYRIGHT_URL', defaultValue: 'https://www.openstreetmap.org/copyright'),
  );

  final String urlTemplate;
  final String attribution;
  final String copyrightUrl;
  final int maxNativeZoom;
  final double minZoom, maxZoom;

  /// Tắt nền bản đồ lúc build (kill switch phát hành): `--dart-define=LHT_MAP_TILES=off`.
  static const buildEnabled = String.fromEnvironment('LHT_MAP_TILES', defaultValue: 'on') != 'off';

  /// Khoá meta trên máy: 'off' = người dùng tắt tải nền bản đồ (vẫn xem danh sách / ghim trên nền trống).
  static const metaKey = 'mapTiles';

  static bool enabled(LocalStore store) => buildEnabled && store.meta(metaKey) != 'off';
  static void setEnabled(LocalStore store, bool on) => store.setMeta(metaKey, on ? null : 'off');

  /// Application ID thật của từng nền tảng (Android applicationId / iOS bundle id) — dùng cho userAgentPackageName.
  static String packageName([TargetPlatform? platform]) => switch (platform ?? defaultTargetPlatform) {
    TargetPlatform.iOS || TargetPlatform.macOS => 'vn.lht.lintin',
    _ => 'vn.lht.lht_money',
  };

  /// User-Agent riêng của LinTin (không dùng tên thư viện mặc định, không có ID người dùng). Web: trình duyệt tự đặt, không đổi được.
  static String userAgent([TargetPlatform? platform]) => 'LinTin/1 (${packageName(platform)})';
}

/// Trạng thái nguồn tile: hoạt động / bị chặn tạm thời (403 / 429) / lỗi mạng.
enum TileHealth { ok, blocked, offline }

/// HTTP client RIÊNG cho tile, có ngắt mạch. Không bao giờ dùng chung với client API (JWT).
class TileClient extends http.BaseClient {
  TileClient({http.Client? inner, DateTime Function()? clock}) : _inner = inner ?? http.Client(), _now = clock ?? DateTime.now;

  /// Một client cho cả phiên app, tạo khi mở bản đồ lần đầu: trạng thái bị chặn giữ nguyên khi mở lại màn → không gọi dồn.
  static TileClient get shared => _shared ??= TileClient();
  static TileClient? _shared;
  @visibleForTesting
  static set debugShared(TileClient? c) => _shared = c;

  final http.Client _inner;
  final DateTime Function() _now;

  /// Trạng thái hiện tại; giao diện nghe để chuyển sang danh sách khi bị chặn.
  final health = ValueNotifier<TileHealth>(TileHealth.ok);

  /// Mã lỗi cuối cùng (403 / 429 / 0 = mạng) và thời điểm được thử lại sớm nhất (Retry-After, tối thiểu 60 giây).
  int? lastStatus;
  DateTime? retryAt;

  /// Số yêu cầu thực sự gửi ra mạng (để test / chẩn đoán; không ghi log phân tích).
  int sent = 0;

  /// Bị chặn và chưa tới giờ được thử lại.
  bool get tripped => health.value == TileHealth.blocked && (retryAt == null || _now().isBefore(retryAt!));

  /// Người dùng bấm "Thử lại": chỉ mở lại khi đã qua Retry-After. Trả về true nếu đã mở.
  bool tryReset() {
    if (health.value == TileHealth.blocked && retryAt != null && _now().isBefore(retryAt!)) return false;
    health.value = TileHealth.ok;
    lastStatus = null;
    retryAt = null;
    return true;
  }

  static const _stripped = {'authorization', 'cookie', 'referer', 'x-user-id', 'x-device-id'};

  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) async {
    if (health.value == TileHealth.blocked) {
      // Ngắt mạch: không gửi gì ra mạng (kể cả khi đã hết Retry-After — chờ người dùng bấm Thử lại).
      return http.StreamedResponse(const Stream.empty(), 503, request: request, reasonPhrase: 'tile circuit open');
    }
    request.headers.removeWhere((k, _) => _stripped.contains(k.toLowerCase()));
    if (!kIsWeb) request.headers['User-Agent'] = MapTileConfig.userAgent();
    sent++;
    final http.StreamedResponse res;
    try {
      res = await _inner.send(request);
    } catch (_) {
      if (health.value == TileHealth.ok) health.value = TileHealth.offline;
      rethrow;
    }
    if (res.statusCode == 403 || res.statusCode == 429) {
      lastStatus = res.statusCode;
      final ra = int.tryParse(res.headers['retry-after'] ?? '');
      final wait = Duration(seconds: ra == null ? 60 : ra.clamp(60, 86400));
      retryAt = _now().add(wait);
      health.value = TileHealth.blocked;
    } else if (res.statusCode < 400 && health.value == TileHealth.offline) {
      health.value = TileHealth.ok;
    }
    return res;
  }

  @override
  void close() {
    _inner.close();
    health.dispose();
  }
}
