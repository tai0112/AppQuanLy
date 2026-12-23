// Map V4 — "Bản đồ Việt Nam" ở CHẾ ĐỘ ĐIỂM: chỉ tô những điểm có dữ liệu đã xác nhận. "Có giao dịch" (khoản chi có toạ độ, không
// gồm đặt trước / mua online) tách riêng "Đã ghé" (người dùng tự đánh dấu trong chuyến đi). Không có lớp ranh giới tỉnh / xã:
// chưa có bộ địa giới đóng gói được xác minh nguồn, giấy phép, phiên bản, ngày hiệu lực (HANDOVER §12). Không geocode lịch sử,
// không gửi giao dịch / toạ độ tới dịch vụ bản đồ; nền OSM giữ nguyên attribution, bộ đệm, user-agent, công tắc tắt nền.
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:latlong2/latlong.dart' show LatLng;

import '../../core/format.dart';
import '../../core/motion.dart';
import '../../core/theme.dart';
import '../../core/ui.dart';
import '../../data/local_store.dart' show E;
import '../../data/map/coords.dart';
import '../../data/map/favorite_places.dart';
import '../../data/map/map_tiles.dart';
import '../../data/map/trip_share.dart';
import '../../data/map/trips.dart';
import '../../providers.dart';
import 'map_base.dart';

class VietnamMapPage extends ConsumerStatefulWidget {
  const VietnamMapPage({super.key, required this.hide});
  final bool hide;

  @override
  ConsumerState<VietnamMapPage> createState() => _VietnamMapPageState();
}

class _VietnamMapPageState extends ConsumerState<VietnamMapPage> {
  final ctrl = MapController();
  bool showTxns = true, showVisited = true, tripsOnly = false, listMode = false;

  @override
  void dispose() {
    ctrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final f = ref.watch(financeProvider);
    final store = ref.watchTables(const [E.trips, E.favoritePlaces]);
    final uid = ref.watch(sessionProvider.select((s) => s.userId));
    final trips = TripsRepo(store, uid).all();
    final favs = FavoritePlacesRepo(store, uid).all();
    final data = vietnamMap(f, trips, tripsOnly: tripsOnly);
    final scheme = Theme.of(context).colorScheme;
    final tilesOn = MapTileConfig.enabled(store) && !TileClient.shared.tripped;
    final visited = [
      for (final v in data.visits)
        if (v.visit.hasCoord && v.visit.lat!.abs() <= mercatorMaxLat) v,
    ];
    String spotName(VnSpot s) {
      final n = s.label;
      if (n == null) return 'Vị trí ${s.lat.toStringAsFixed(2)}, ${s.lng.toStringAsFixed(2)}';
      return widget.hide && favs.any((p) => p.sensitive && p.matchesName(n)) ? 'Nơi riêng tư' : n;
    }

    final header = Padding(
      padding: const EdgeInsets.fromLTRB(12, 4, 12, 6),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Wrap(
            spacing: 6,
            runSpacing: 4,
            children: [
              FilterChip(
                key: const ValueKey('vn-txns'),
                avatar: Icon(Icons.circle, size: 14, color: scheme.primary),
                label: Text('Có giao dịch (${data.spots.length})'),
                selected: showTxns,
                onSelected: (v) => setState(() => showTxns = v),
              ),
              FilterChip(
                key: const ValueKey('vn-visited'),
                avatar: const Icon(Icons.flag_rounded, size: 16, color: AppColors.income),
                label: Text('Đã ghé (${data.visits.length})'),
                selected: showVisited,
                onSelected: (v) => setState(() => showVisited = v),
              ),
              ChoiceChip(
                key: const ValueKey('vn-scope'),
                label: Text(tripsOnly ? 'Chỉ trong chuyến đi' : 'Mọi khoản chi'),
                selected: tripsOnly,
                onSelected: (v) => setState(() => tripsOnly = v),
              ),
            ],
          ),
          const SizedBox(height: 4),
          Text(
            'Chỉ tô điểm có dữ liệu đã xác nhận. Chưa có dữ liệu địa giới tỉnh / xã được xác minh nên không tô theo tỉnh. '
            '"Đã ghé" do bạn tự đánh dấu trong chuyến đi; khoản đặt trước / mua online không được coi là đã đến'
            '${data.remoteSkipped > 0 ? ' (${data.remoteSkipped} khoản bỏ qua)' : ''}.'
            '${data.noCoord > 0 ? ' ${data.noCoord} khoản chi không có toạ độ — không tô.' : ''}',
            key: const ValueKey('vn-note'),
            style: TextStyle(fontSize: 12, color: scheme.onSurfaceVariant),
          ),
        ],
      ),
    );

    final list = ListView(
      key: const ValueKey('vn-list'),
      padding: const EdgeInsets.fromLTRB(8, 0, 8, 24),
      children: [
        if (showVisited) ...[
          const SectionTitle('Đã ghé'),
          if (data.visits.isEmpty) const Padding(padding: EdgeInsets.all(8), child: Text('Chưa đánh dấu nơi nào. Mở một chuyến đi → "Đánh dấu" ở mục Đã ghé.')),
          for (final v in data.visits)
            ListTile(
              key: ValueKey('vn-visit:${v.trip.id}:${v.visit.id}'),
              leading: const Icon(Icons.flag_rounded, color: AppColors.income),
              title: Text(v.visit.name),
              subtitle: Text([v.trip.name, if (v.visit.day != null) Fmt.date(v.visit.day!), if (!v.visit.hasCoord) 'không có toạ độ'].join(' · ')),
            ),
        ],
        if (showTxns) ...[
          const SectionTitle('Có giao dịch'),
          if (data.spots.isEmpty) const Padding(padding: EdgeInsets.all(8), child: Text('Chưa có khoản chi nào có toạ độ.')),
          for (final s in data.spots.take(300))
            ListTile(
              key: ValueKey('vn-spot:${s.key}'),
              leading: Icon(Icons.circle, size: 16, color: scheme.primary),
              title: Text(spotName(s), maxLines: 1, overflow: TextOverflow.ellipsis),
              subtitle: Text('${s.count} khoản · không có nghĩa là đã ghé'),
            ),
        ],
      ],
    );

    final maxCount = data.spots.fold(1, (m, s) => math.max(m, s.count));
    final map = LhtMapView(
      controller: ctrl,
      tilesOn: tilesOn,
      options: MapOptions(
        initialCameraFit: CameraFit.bounds(
          bounds: LatLngBounds(LatLng(vietnamView.south, vietnamView.west), LatLng(vietnamView.north, vietnamView.east)),
          padding: const EdgeInsets.all(12),
        ),
        minZoom: 3,
        maxZoom: 17,
        interactionOptions: const InteractionOptions(flags: InteractiveFlag.all & ~InteractiveFlag.rotate),
      ),
      overlays: [
        Positioned(
          left: 8,
          top: 8,
          child: Material(
            color: scheme.surface.withValues(alpha: 0.9),
            borderRadius: BorderRadius.circular(10),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(Icons.circle, size: 12, color: scheme.primary),
                      const Text(' Có giao dịch', style: TextStyle(fontSize: 12)),
                    ],
                  ),
                  const Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(Icons.flag_rounded, size: 14, color: AppColors.income),
                      Text(' Đã ghé', style: TextStyle(fontSize: 12)),
                    ],
                  ),
                ],
              ),
            ),
          ),
        ),
      ],
      children: [
        if (showTxns)
          CircleLayer(
            circles: [
              for (final s in data.spots)
                if (s.lat.abs() <= mercatorMaxLat)
                  CircleMarker(
                    point: LatLng(s.lat, s.lng),
                    radius: 5 + 9 * math.sqrt(s.count / maxCount),
                    color: scheme.primary.withValues(alpha: 0.45),
                    borderColor: scheme.primary,
                    borderStrokeWidth: 1,
                  ),
            ],
          ),
        if (showVisited)
          MarkerLayer(
            markers: [
              for (final v in visited)
                Marker(
                  point: LatLng(v.visit.lat!, v.visit.lng!),
                  width: 30,
                  height: 30,
                  child: Semantics(
                    label: 'Đã ghé: ${v.visit.name}',
                    child: Tooltip(
                      message: '${v.visit.name} · ${v.trip.name}',
                      child: const DecoratedBox(
                        decoration: BoxDecoration(
                          color: AppColors.income,
                          shape: BoxShape.circle,
                          boxShadow: [BoxShadow(color: Color(0x40000000), blurRadius: 3)],
                        ),
                        child: Icon(Icons.flag_rounded, size: 18, color: Colors.white),
                      ),
                    ),
                  ),
                ),
            ],
          ),
      ],
    );

    return Scaffold(
      appBar: AppBar(
        title: const Text('Bản đồ Việt Nam'),
        actions: [
          IconButton(
            key: const ValueKey('vn-mode'),
            tooltip: listMode ? 'Xem bản đồ' : 'Xem danh sách',
            onPressed: () {
              Haptic.selectionClick();
              setState(() => listMode = !listMode);
            },
            icon: Icon(listMode ? Icons.map_rounded : Icons.list_rounded),
          ),
        ],
      ),
      body: LayoutBuilder(
        builder: (ctx, box) => Column(
          children: [
            ConstrainedBox(
              constraints: BoxConstraints(maxHeight: box.maxHeight * 0.4),
              child: SingleChildScrollView(child: header),
            ),
            Expanded(
              child: AnimatedSwitcher(
                duration: Motion.d(context, const Duration(milliseconds: 300)),
                child: KeyedSubtree(key: ValueKey(listMode), child: listMode ? list : map),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
