// Lớp bản đồ dùng chung cho "Bản đồ chi tiêu" và "Chọn địa điểm": lớp ảnh nền (tile) theo [MapTileConfig], nhãn bản quyền
// OSM luôn nhìn thấy, trạng thái nguồn tile (bị chặn / mất mạng) để giao diện chuyển sang danh sách.
// Chỉ tạo khi màn bản đồ được mở; không tải trước, không lưu bản đồ offline (chỉ bộ đệm HTTP theo Cache-Control / ETag).
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:latlong2/latlong.dart' show LatLng;
import 'package:url_launcher/url_launcher.dart';

import '../../data/map/map_tiles.dart';

/// Tạo tile provider cho một màn bản đồ. Test thay bằng provider dùng client giả (không gọi OSM thật).
class MapTiles {
  static TileProvider Function() providerFactory = _defaultProvider;

  @visibleForTesting
  static void reset() => providerFactory = _defaultProvider;

  static TileProvider _defaultProvider() => NetworkTileProvider(
    // Client riêng (không JWT), có ngắt mạch 403 / 429 và KHÔNG tự thử lại.
    httpClient: TileClient.shared,
    headers: {if (!kIsWeb) 'User-Agent': MapTileConfig.userAgent()},
    silenceExceptions: true,
    attemptDecodeOfHttpErrorResponses: false,
    // Bộ đệm có sẵn của flutter_map (≥ 8.2): đọc Cache-Control / Expires / ETag, thiếu header thì giữ 7 ngày.
    // Web: trình duyệt tự đệm. Giới hạn 100 MB trong thư mục cache của hệ điều hành (hệ điều hành có thể dọn bất cứ lúc nào).
    cachingProvider: kIsWeb ? null : BuiltInMapCachingProvider.getOrCreateInstance(maxCacheSize: 100000000),
  );

  /// Lớp ảnh nền; null khi nền bản đồ đang tắt / bị chặn (màn vẫn vẽ ghim trên nền trống và giữ danh sách).
  static Widget layer(MapTileConfig cfg, TileProvider provider) => TileLayer(
    urlTemplate: cfg.urlTemplate,
    userAgentPackageName: MapTileConfig.packageName(),
    tileProvider: provider,
    maxNativeZoom: cfg.maxNativeZoom,
    // Không tải dư quanh vùng nhìn (mặc định 1 ô) và không mô phỏng retina (gấp 4 lần số ô).
    panBuffer: 1,
    keepBuffer: 2,
  );
}

/// Nhãn "© OpenStreetMap contributors" có liên kết — đặt ở lớp trên cùng của vùng bản đồ, không bị bảng / nút che.
class OsmAttribution extends StatelessWidget {
  const OsmAttribution({super.key, this.config = MapTileConfig.osm});
  final MapTileConfig config;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Semantics(
      link: true,
      label: '${config.attribution}, mở trang bản quyền',
      excludeSemantics: true,
      child: Material(
        color: scheme.surface.withValues(alpha: 0.88),
        borderRadius: const BorderRadius.only(topLeft: Radius.circular(8)),
        child: InkWell(
          key: const ValueKey('osm-attribution'),
          borderRadius: const BorderRadius.only(topLeft: Radius.circular(8)),
          onTap: () => launchUrl(Uri.parse(config.copyrightUrl), mode: LaunchMode.externalApplication),
          child: ConstrainedBox(
            constraints: const BoxConstraints(minHeight: 24),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
              child: Text(
                config.attribution,
                maxLines: 1,
                overflow: TextOverflow.visible,
                softWrap: false,
                style: TextStyle(fontSize: 11, color: scheme.onSurface, decoration: TextDecoration.underline),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// Vùng bản đồ có nhãn bản quyền cố định góc dưới phải. [children] = các lớp vẽ phía trên ảnh nền.
class LhtMapView extends StatefulWidget {
  const LhtMapView({super.key, required this.controller, required this.options, required this.children, required this.tilesOn, this.overlays = const []});
  final MapController controller;
  final MapOptions options;
  final List<Widget> children;

  /// Có tải ảnh nền không (công tắc + trạng thái nguồn tile).
  final bool tilesOn;

  /// Widget nổi trên bản đồ (nút, chú giải) — nhãn bản quyền luôn vẽ SAU CÙNG nên không bị che.
  final List<Widget> overlays;

  @override
  State<LhtMapView> createState() => _LhtMapViewState();
}

class _LhtMapViewState extends State<LhtMapView> {
  // Provider tạo một lần cho màn (client và bộ đệm dùng chung cả phiên).
  late final provider = MapTiles.providerFactory();

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return ClipRect(
      child: Stack(
        children: [
          Positioned.fill(
            child: FlutterMap(
              mapController: widget.controller,
              options: widget.options,
              children: [
                if (widget.tilesOn) MapTiles.layer(MapTileConfig.osm, provider) else ColoredBox(color: scheme.surfaceContainerHighest),
                ...widget.children,
              ],
            ),
          ),
          ...widget.overlays,
          if (widget.tilesOn) const Positioned(right: 0, bottom: 0, child: OsmAttribution()),
        ],
      ),
    );
  }
}

/// Banner khi nguồn tile bị chặn / mất mạng: không gọi lặp; người dùng tự bấm "Thử lại" (chỉ mở khi đã qua Retry-After).
class TileStatusBanner extends StatelessWidget {
  const TileStatusBanner({super.key, required this.health, required this.onRetry, this.onList});
  final TileHealth health;
  final VoidCallback onRetry;
  final VoidCallback? onList;

  @override
  Widget build(BuildContext context) {
    if (health == TileHealth.ok) return const SizedBox.shrink();
    final scheme = Theme.of(context).colorScheme;
    final text = health == TileHealth.blocked
        ? 'Nguồn bản đồ đang tạm từ chối phục vụ — đã dừng tải nền. Số liệu và danh sách vẫn dùng được.'
        : 'Không tải được nền bản đồ (mất mạng?). Danh sách vẫn dùng được.';
    return Material(
      color: scheme.errorContainer,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(12, 6, 4, 6),
        child: Row(
          children: [
            Icon(Icons.cloud_off_rounded, size: 18, color: scheme.onErrorContainer),
            const SizedBox(width: 8),
            Expanded(
              child: Text(
                text,
                maxLines: 3,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(fontSize: 12, color: scheme.onErrorContainer),
              ),
            ),
            if (onList != null) TextButton(onPressed: onList, child: const Text('Danh sách')),
            TextButton(onPressed: onRetry, child: const Text('Thử lại')),
          ],
        ),
      ),
    );
  }
}

LatLng ll(double lat, double lng) => LatLng(lat, lng);
