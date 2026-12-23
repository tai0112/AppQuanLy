// Bản đồ chi tiêu: Thống kê → Chi theo địa điểm → "Xem bản đồ".
// Số liệu lấy nguyên từ ReportEngine.locations (cùng bộ lọc, quy đổi, nhóm 100 m, txnIds) — bản đồ chỉ là cách hiển thị.
// Không xin GPS, không gửi tiền / tên / toạ độ giao dịch tới dịch vụ bản đồ: ghim, số tiền và lớp nhiệt vẽ trên máy.
import 'package:flutter/material.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:latlong2/latlong.dart' show LatLng;

import '../../core/format.dart';
import '../../core/motion.dart';
import '../../core/theme.dart';
import '../../core/ui.dart';
import '../../data/map/map_tiles.dart';
import '../../data/logic.dart';
import '../../data/map/spend_map.dart';
import '../../data/models.dart';
import '../../data/report/report_engine.dart';
import '../../providers.dart';
import '../date_range_sheet.dart';
import '../registry.dart';
import '../transactions.dart';
import 'heat_layer.dart';
import 'map_base.dart';

enum SpendMapMode { pins, heat, list }

final _alwaysOk = ValueNotifier(TileHealth.ok);

class SpendMapPage extends ConsumerStatefulWidget {
  const SpendMapPage({super.key, required this.filter, this.hide});

  /// Bộ lọc kế thừa từ Thống kê (màn này giữ bản sao riêng → quay lại Thống kê vẫn giữ bộ lọc cũ).
  final ReportFilter filter;

  /// Ẩn số tiền (null = theo cài đặt trang chủ).
  final bool? hide;

  @override
  ConsumerState<SpendMapPage> createState() => _SpendMapPageState();
}

class _SpendMapPageState extends ConsumerState<SpendMapPage> {
  late ReportFilter q = widget.filter;
  late bool hide = widget.hide ?? HomeLayout.of(ref.read(storeProvider)).hideMoney;
  late String owner = ref.read(sessionProvider).userId ?? '';
  final ctrl = MapController();
  SpendMapMode mode = SpendMapMode.pins;
  bool byCount = false;
  int? zoomLevel;
  bool _mapReady = false;

  /// Nhóm / cụm đang xem chi tiết (giữ theo key để dữ liệu mới vẫn trỏ đúng).
  String? selectedKey;
  List<String>? selectedCluster;

  // Bộ nhớ cụm theo (model, zoom nguyên) — không gom lại theo từng khung hình khi kéo.
  SpendMapModel? _clusterModel;
  int? _clusterZoom;
  List<MapCluster> _clusters = const [];
  String? _fitSig;

  static const _maxZoom = 18;

  @override
  void dispose() {
    ctrl.dispose();
    super.dispose();
  }

  void _setFilter(ReportFilter n) {
    Haptic.selectionClick();
    setState(() {
      q = n;
      selectedKey = null;
      selectedCluster = null;
    });
  }

  List<MapCluster> _clustersFor(SpendMapModel m, int zoom) {
    if (!identical(m, _clusterModel) || zoom != _clusterZoom) {
      _clusterModel = m;
      _clusterZoom = zoom;
      // Zoom tối đa: không gộp — mỗi nhóm kế toán một ghim.
      _clusters = zoom >= _maxZoom
          ? [
              for (final g in m.pins) MapCluster([g]),
            ]
          : clusterPins(m.pins, zoom);
    }
    return _clusters;
  }

  CameraFit? _fit(SpendMapModel m) {
    final b = m.bounds;
    if (b == null) return null;
    if (m.pins.length == 1 || (b.north - b.south).abs() < 1e-4 && (b.east - b.west).abs() < 1e-4) {
      return CameraFit.coordinates(coordinates: [LatLng(b.south, b.west)], maxZoom: 16, padding: const EdgeInsets.all(48));
    }
    return CameraFit.bounds(
      bounds: LatLngBounds(LatLng(b.south, b.west), LatLng(b.north, b.east)),
      padding: const EdgeInsets.fromLTRB(48, 56, 48, 48),
      maxZoom: 16,
    );
  }

  void _fitAll(SpendMapModel m) {
    final fit = _fit(m);
    if (fit == null || !_mapReady) return;
    ctrl.fitCamera(fit);
    _onZoom(ctrl.camera.zoom);
  }

  void _onZoom(double z) {
    final lvl = z.floor();
    if (lvl == zoomLevel) return;
    // Có thể được gọi trong lúc bản đồ dựng → đổi ở khung hình sau.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && lvl != zoomLevel) setState(() => zoomLevel = lvl);
    });
  }

  @override
  Widget build(BuildContext context) {
    final f = ref.watch(financeProvider);
    final uid = ref.watch(sessionProvider.select((s) => s.userId)) ?? '';
    if (uid != owner) {
      // Đổi tài khoản: bỏ mọi lựa chọn / bộ lọc riêng của phiên cũ, không giữ kết quả cũ.
      owner = uid;
      q = ReportFilter(kind: q.kind, anchor: q.anchor, from: q.from, to: q.to);
      selectedKey = null;
      selectedCluster = null;
      _fitSig = null;
      _clusterModel = null;
    }
    final e = ReportEngine(f, owner: owner);
    final model = SpendMapModel.from(e.locations(q));
    final store = ref.read(storeProvider);
    final tilesWanted = MapTileConfig.enabled(store);
    if (hide && mode == SpendMapMode.heat) mode = SpendMapMode.pins;
    final effectiveMode = model.isEmpty ? SpendMapMode.list : mode;

    // Bộ lọc / dữ liệu đổi làm tập ghim đổi → căn lại vùng nhìn (giữ nguyên khi chỉ đóng / mở chi tiết).
    final sig = '${q.key}|${model.pins.map((g) => g.key).join(',')}';
    if (sig != _fitSig) {
      _fitSig = sig;
      if (_mapReady) WidgetsBinding.instance.addPostFrameCallback((_) => mounted ? _fitAll(model) : null);
    }

    LocationGroup? selected;
    if (selectedKey != null) {
      selected = [...model.report.groups, model.unlocated].where((g) => g.key == selectedKey).firstOrNull;
    }

    return Scaffold(
      appBar: AppBar(
        title: const Text('Bản đồ chi tiêu'),
        actions: [
          IconButton(
            tooltip: hide ? 'Hiện số tiền' : 'Ẩn số tiền',
            onPressed: () {
              HomeLayout.of(store).copyWith(hideMoney: !hide).save(store);
              setState(() => hide = !hide);
            },
            icon: Icon(hide ? Icons.visibility_off_rounded : Icons.visibility_rounded),
          ),
          PopupMenuButton<String>(
            tooltip: 'Tuỳ chọn bản đồ',
            onSelected: (v) {
              if (v == 'tiles') {
                MapTileConfig.setEnabled(store, !tilesWanted);
                setState(() {});
              }
            },
            itemBuilder: (_) => [
              if (MapTileConfig.buildEnabled) CheckedPopupMenuItem(value: 'tiles', checked: tilesWanted, child: const Text('Tải nền bản đồ (OpenStreetMap)')),
              if (!MapTileConfig.buildEnabled) const PopupMenuItem(enabled: false, child: Text('Nền bản đồ đã tắt trong bản phát hành này')),
            ],
          ),
        ],
      ),
      // Màn thấp / chữ lớn: phần đầu (lọc, tổng, chế độ) tối đa 40% chiều cao và cuộn được; bảng chi tiết tối đa 42% —
      // vùng bản đồ luôn còn chỗ, không tràn.
      body: LayoutBuilder(
        builder: (ctx, box) => Column(
          children: [
            ConstrainedBox(
              constraints: BoxConstraints(maxHeight: box.maxHeight * 0.4),
              child: SingleChildScrollView(
                child: Column(mainAxisSize: MainAxisSize.min, children: [_filterBar(e, f), _summary(model, f), if (!model.isEmpty) _modeBar()]),
              ),
            ),
            // Trạng thái nguồn bản đồ luôn ngay trên vùng bản đồ (không bị cuộn khuất).
            if (tilesWanted && !model.isEmpty)
              ValueListenableBuilder<TileHealth>(
                valueListenable: TileClient.shared.health,
                builder: (ctx, h, _) => AnimatedSize(
                  duration: const Duration(milliseconds: 250),
                  curve: Curves.easeOutCubic,
                  child: TileStatusBanner(
                    health: h,
                    onList: () => setState(() => mode = SpendMapMode.list),
                    onRetry: () {
                      if (!TileClient.shared.tryReset()) {
                        final at = TileClient.shared.retryAt;
                        showToast(context, at == null ? 'Thử lại sau ít phút' : 'Nguồn bản đồ yêu cầu chờ tới ${Fmt.time(at)}', error: true);
                      }
                      setState(() {});
                    },
                  ),
                ),
              ),
            Expanded(
              child: AnimatedSwitcher(
                duration: const Duration(milliseconds: 300),
                switchInCurve: Curves.easeOutCubic,
                child: effectiveMode == SpendMapMode.list
                    ? KeyedSubtree(key: const ValueKey('list'), child: _listView(model, f))
                    : KeyedSubtree(key: const ValueKey('map'), child: _mapView(model, f, tilesWanted, effectiveMode)),
              ),
            ),
            AnimatedSize(
              duration: const Duration(milliseconds: 300),
              curve: Curves.easeOutCubic,
              alignment: Alignment.topCenter,
              child: selected != null
                  ? _detailPanel(e, model, selected, f, box.maxHeight * 0.42)
                  : selectedCluster != null
                  ? _clusterPanel(model, f, box.maxHeight * 0.42)
                  : const SizedBox(width: double.infinity),
            ),
          ],
        ),
      ),
    );
  }

  String _m(Finance f, double v) => hide ? '••••••' : f.money(v);

  // ── Thanh lọc ──
  Widget _filterBar(ReportEngine e, Finance f) {
    final p = e.period(q);
    final now = DateTime.now();
    final today = DateTime(now.year, now.month, now.day);
    final isToday = q.kind == PeriodKind.custom && q.from == today && q.to == DateTime(today.year, today.month, today.day + 1);
    final isWeek = q.kind == PeriodKind.week && !p.from.isAfter(now) && p.to.isAfter(now);
    final isMonth = q.kind == PeriodKind.month && !p.from.isAfter(now) && p.to.isAfter(now);
    final range = '${Fmt.dateShort(p.from)} – ${Fmt.dateShort(p.to.subtract(const Duration(days: 1)))}';
    Widget chip(String label, bool on, VoidCallback tap) => Padding(
      padding: const EdgeInsets.only(right: 6),
      child: ChoiceChip(label: Text(label), selected: on, visualDensity: VisualDensity.compact, onSelected: (_) => tap()),
    );
    return SingleChildScrollView(
      scrollDirection: Axis.horizontal,
      padding: const EdgeInsets.fromLTRB(12, 6, 12, 2),
      child: Row(
        children: [
          chip(
            'Hôm nay',
            isToday,
            () => _setFilter(q.copyWith(kind: PeriodKind.custom, anchor: today, from: () => today, to: () => DateTime(today.year, today.month, today.day + 1))),
          ),
          chip('Tuần này', isWeek, () => _setFilter(q.copyWith(kind: PeriodKind.week, anchor: now, from: () => null, to: () => null))),
          chip('Tháng này', isMonth, () => _setFilter(q.copyWith(kind: PeriodKind.month, anchor: now, from: () => null, to: () => null))),
          chip(isToday || isWeek || isMonth ? 'Tuỳ chỉnh' : range, !(isToday || isWeek || isMonth), () async {
            final r = await showDateRangeSheet(
              context,
              ref,
              initial: DateTimeRange(start: p.from, end: p.to.subtract(const Duration(days: 1))),
            );
            if (r == null || !mounted) return;
            final from = DateTime(r.start.year, r.start.month, r.start.day);
            _setFilter(q.copyWith(kind: PeriodKind.custom, anchor: from, from: () => from, to: () => DateTime(r.end.year, r.end.month, r.end.day + 1)));
          }),
          const SizedBox(width: 4),
          FilterChip(
            avatar: const Icon(Icons.account_balance_wallet_rounded, size: 16),
            label: Text(q.accountIds.isEmpty ? 'Mọi tài khoản' : '${q.accountIds.length} tài khoản'),
            selected: q.accountIds.isNotEmpty,
            showCheckmark: false,
            visualDensity: VisualDensity.compact,
            onSelected: (_) => _pickSet('Tài khoản', [for (final a in f.accounts) (a.id, a.name)], q.accountIds, (s) => _setFilter(q.copyWith(accountIds: s))),
          ),
          const SizedBox(width: 6),
          FilterChip(
            avatar: const Icon(Icons.category_rounded, size: 16),
            label: Text(q.categoryIds.isEmpty ? 'Mọi danh mục' : '${q.categoryIds.length} danh mục'),
            selected: q.categoryIds.isNotEmpty,
            showCheckmark: false,
            visualDensity: VisualDensity.compact,
            onSelected: (_) => _pickSet(
              'Danh mục chi',
              [for (final c in f.categories.where((c) => c.parentId == null && c.type == TxType.expense)) (c.id, c.name)],
              q.categoryIds,
              (s) => _setFilter(q.copyWith(categoryIds: s)),
            ),
          ),
        ],
      ),
    );
  }

  Future<void> _pickSet(String title, List<(String, String)> items, Set<String> current, void Function(Set<String>) apply) async {
    var sel = {...current};
    final res = await showModalBottomSheet<Set<String>>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      sheetAnimationStyle: kSheetAnim,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setSheet) => DraggableScrollableSheet(
          expand: false,
          initialChildSize: 0.6,
          maxChildSize: 0.92,
          builder: (ctx, s) => Column(
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 0, 8, 0),
                child: Row(
                  children: [
                    Expanded(
                      child: Text(title, style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w800)),
                    ),
                    TextButton(onPressed: () => setSheet(() => sel = {}), child: const Text('Tất cả')),
                    FilledButton(onPressed: () => Navigator.pop(ctx, sel), child: const Text('Áp dụng')),
                  ],
                ),
              ),
              Expanded(
                child: ListView(
                  controller: s,
                  children: [
                    for (final (id, name) in items)
                      CheckboxListTile(value: sel.contains(id), title: Text(name), onChanged: (v) => setSheet(() => v == true ? sel.add(id) : sel.remove(id))),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
    if (res != null && mounted) apply(res);
  }

  // ── Tổng ghim / chưa ghim ──
  Widget _summary(SpendMapModel m, Finance f) {
    final scheme = Theme.of(context).colorScheme;
    final muted = TextStyle(fontSize: 12, color: scheme.onSurfaceVariant);
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 4, 16, 4),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Wrap(
            spacing: 12,
            runSpacing: 2,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              Text.rich(
                key: const ValueKey('map-pinned-total'),
                TextSpan(
                  children: [
                    const TextSpan(text: 'Đã ghim '),
                    TextSpan(
                      text: _m(f, m.pinnedTotal),
                      style: const TextStyle(fontWeight: FontWeight.w800),
                    ),
                    TextSpan(text: ' · ${m.pinnedCount} khoản'),
                  ],
                ),
                style: const TextStyle(fontSize: 13),
              ),
              if (m.unpinnedCount > 0)
                InkWell(
                  key: const ValueKey('map-unpinned'),
                  borderRadius: BorderRadius.circular(8),
                  onTap: () => setState(() {
                    mode = SpendMapMode.list;
                    selectedKey = null;
                    selectedCluster = null;
                  }),
                  child: Padding(
                    padding: const EdgeInsets.symmetric(vertical: 2),
                    child: Text(
                      'Chưa ghim ${_m(f, m.unpinnedTotal)} · ${m.unpinnedCount} khoản ›',
                      style: TextStyle(fontSize: 13, color: scheme.primary, fontWeight: FontWeight.w600),
                    ),
                  ),
                ),
            ],
          ),
          if (m.partial) Text('Chỉ một phần chi tiêu có toạ độ — phần còn lại nằm ở "Chưa ghim".', style: muted),
          if (!m.coverage.complete) Text('${m.coverage.missing} khoản thiếu tỷ giá chưa được tính.', style: muted.copyWith(color: AppColors.warning)),
        ],
      ),
    );
  }

  Widget _modeBar() => Padding(
    padding: const EdgeInsets.fromLTRB(12, 2, 12, 6),
    child: SegmentedButton<SpendMapMode>(
      showSelectedIcon: false,
      segments: [
        const ButtonSegment(value: SpendMapMode.pins, icon: Icon(Icons.place_rounded, size: 18), label: Text('Ghim')),
        ButtonSegment(
          value: SpendMapMode.heat,
          icon: const Icon(Icons.blur_on_rounded, size: 18),
          label: const Text('Nhiệt'),
          enabled: !hide,
          tooltip: hide ? 'Tắt khi đang ẩn số tiền' : null,
        ),
        const ButtonSegment(value: SpendMapMode.list, icon: Icon(Icons.list_rounded, size: 18), label: Text('Danh sách')),
      ],
      selected: {mode},
      onSelectionChanged: (s) {
        Haptic.selectionClick();
        setState(() => mode = s.first);
      },
    ),
  );

  // ── Bản đồ ──
  Widget _mapView(SpendMapModel m, Finance f, bool tilesWanted, SpendMapMode mode) {
    final fit = _fit(m);
    final scheme = Theme.of(context).colorScheme;
    return ValueListenableBuilder<TileHealth>(
      valueListenable: tilesWanted ? TileClient.shared.health : _alwaysOk,
      builder: (ctx, h, _) {
        final tilesOn = tilesWanted && h != TileHealth.blocked;
        final zoom = zoomLevel ?? 12;
        final clusters = _clustersFor(m, zoom);
        return LhtMapView(
          controller: ctrl,
          tilesOn: tilesOn,
          options: MapOptions(
            initialCameraFit: fit,
            initialCenter: const LatLng(16, 106),
            initialZoom: 5,
            minZoom: 2,
            maxZoom: _maxZoom.toDouble(),
            interactionOptions: const InteractionOptions(flags: InteractiveFlag.all & ~InteractiveFlag.rotate),
            backgroundColor: scheme.surfaceContainerHighest,
            onMapReady: () {
              _mapReady = true;
              _onZoom(ctrl.camera.zoom);
            },
            onPositionChanged: (cam, _) => _onZoom(cam.zoom),
            onTap: (_, _) {
              if (selectedKey != null || selectedCluster != null) {
                setState(() {
                  selectedKey = null;
                  selectedCluster = null;
                });
              }
            },
          ),
          overlays: [
            Positioned(
              top: 8,
              right: 8,
              child: FloatingActionButton.small(
                heroTag: 'map-fit',
                tooltip: 'Xem tất cả',
                onPressed: () => _fitAll(m),
                child: const Icon(Icons.fit_screen_rounded),
              ),
            ),
            if (mode == SpendMapMode.heat)
              Positioned(
                left: 8,
                top: 8,
                child: Material(
                  color: scheme.surface.withValues(alpha: 0.9),
                  borderRadius: BorderRadius.circular(8),
                  child: const Padding(
                    padding: EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                    child: Text('Màu đậm hơn là tổng chi cao hơn', style: TextStyle(fontSize: 11)),
                  ),
                ),
              ),
          ],
          children: [
            if (mode == SpendMapMode.heat) HeatLayer(points: heatPoints(m.pins), color: AppColors.expense),
            if (mode == SpendMapMode.pins)
              MarkerLayer(
                markers: [
                  for (final c in clusters)
                    Marker(
                      key: ValueKey('pin:${c.groups.first.key}:${c.groups.length}'),
                      point: LatLng(c.lat, c.lng),
                      width: c.single ? 84 : 64,
                      height: c.single ? 40 : 64,
                      alignment: c.single ? Alignment.topCenter : Alignment.center,
                      child: c.single ? _pin(c.groups.first, f, m) : _clusterPin(c, f),
                    ),
                ],
              ),
          ],
        );
      },
    );
  }

  Widget _pin(LocationGroup g, Finance f, SpendMapModel m) {
    final scheme = Theme.of(context).colorScheme;
    final color = switch (pinTier(g.total, f.baseCurrency)) {
      PinTier.low => const Color(0xFF1B8A3A),
      PinTier.mid => const Color(0xFF1565C0),
      PinTier.high => const Color(0xFFC25E00),
      PinTier.top => const Color(0xFFC62828),
      PinTier.neutral => scheme.primary,
    };
    final sel = selectedKey == g.key;
    return Semantics(
      button: true,
      label: '${g.label}: ${hide ? 'đã ẩn số tiền' : f.money(g.total)}, ${g.count} khoản',
      excludeSemantics: true,
      child: Pressable(
        onTap: () => setState(() {
          selectedKey = g.key;
          selectedCluster = null;
        }),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            AnimatedContainer(
              duration: const Duration(milliseconds: 250),
              curve: Curves.easeOutCubic,
              padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 3),
              decoration: BoxDecoration(
                color: color,
                borderRadius: BorderRadius.circular(10),
                border: Border.all(color: Colors.white, width: sel ? 2.5 : 1.5),
                boxShadow: const [BoxShadow(color: Color(0x40000000), blurRadius: 4, offset: Offset(0, 1))],
              ),
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 70, maxHeight: 22),
                child: FittedBox(
                  child: Text(
                    pinLabel(g.total, hide: hide),
                    style: const TextStyle(color: Colors.white, fontWeight: FontWeight.w800, fontSize: 12),
                  ),
                ),
              ),
            ),
            CustomPaint(size: const Size(10, 6), painter: _TipPainter(color)),
          ],
        ),
      ),
    );
  }

  Widget _clusterPin(MapCluster c, Finance f) {
    const purple = Color(0xFF6A3FB5);
    return Semantics(
      button: true,
      label: 'Cụm ${c.groups.length} điểm: ${hide ? 'đã ẩn số tiền' : f.money(c.total)}, ${c.count} khoản',
      excludeSemantics: true,
      child: Pressable(
        onTap: () {
          final z = ctrl.camera.zoom;
          if (z < _maxZoom - 0.5 && !c.inseparableAt(_maxZoom)) {
            ctrl.fitCamera(
              CameraFit.coordinates(
                coordinates: [for (final g in c.groups) LatLng(g.lat!, g.lng!)],
                padding: const EdgeInsets.all(64),
                maxZoom: _maxZoom.toDouble(),
              ),
            );
            _onZoom(ctrl.camera.zoom);
          } else {
            setState(() {
              selectedCluster = [for (final g in c.groups) g.key];
              selectedKey = null;
            });
          }
        },
        child: Container(
          decoration: BoxDecoration(
            color: purple,
            shape: BoxShape.circle,
            border: Border.all(color: Colors.white, width: 2),
            boxShadow: const [BoxShadow(color: Color(0x40000000), blurRadius: 4, offset: Offset(0, 1))],
          ),
          padding: const EdgeInsets.all(6),
          child: FittedBox(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  '${c.groups.length} điểm',
                  style: const TextStyle(color: Colors.white, fontSize: 10, fontWeight: FontWeight.w600),
                ),
                Text(
                  pinLabel(c.total, hide: hide),
                  style: const TextStyle(color: Colors.white, fontSize: 13, fontWeight: FontWeight.w800),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  // ── Danh sách (dự phòng khi không có ghim / mất nền bản đồ) ──
  Widget _listView(SpendMapModel m, Finance f) {
    final scheme = Theme.of(context).colorScheme;
    List<LocationGroup> sorted(List<LocationGroup> l) => [...l]..sort((a, b) => byCount ? b.count.compareTo(a.count) : b.total.compareTo(a.total));
    Widget header(String t, {String? sub}) => Padding(
      padding: const EdgeInsets.fromLTRB(16, 14, 16, 4),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(t, style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 14)),
          if (sub != null) Text(sub, style: TextStyle(fontSize: 12, color: scheme.onSurfaceVariant)),
        ],
      ),
    );
    Widget row(LocationGroup g, IconData icon, int i) => ListTile(
      key: ValueKey('row:${g.key}'),
      dense: true,
      leading: Icon(icon),
      title: Text(g.label, maxLines: 2, overflow: TextOverflow.ellipsis),
      subtitle: Text('${g.count} lần · ${(g.share * 100).toStringAsFixed(g.share < 0.1 ? 1 : 0)}%'),
      trailing: Text(_m(f, g.total), style: const TextStyle(fontWeight: FontWeight.w700)),
      selected: selectedKey == g.key,
      onTap: () => setState(() {
        selectedKey = g.key;
        selectedCluster = null;
      }),
    ).stagger(i);
    var i = 0;
    return ListView(
      padding: const EdgeInsets.only(bottom: 24),
      children: [
        if (m.isEmpty)
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 12, 16, 0),
            child: EmptyState(
              compact: true,
              icon: Icons.wrong_location_rounded,
              title: m.total == 0 ? 'Chưa có khoản chi trong kỳ này' : 'Chưa có khoản chi nào có toạ độ trong kỳ này',
              subtitle: m.total == 0 ? null : 'Mở một giao dịch bên dưới và chọn "Chọn trên bản đồ" để thêm điểm. Không cần bật GPS.',
            ),
          ),
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 4, 16, 0),
          child: Wrap(
            alignment: WrapAlignment.end,
            spacing: 6,
            runSpacing: 4,
            children: [
              ChoiceChip(label: const Text('Theo tổng chi'), selected: !byCount, onSelected: (_) => setState(() => byCount = false)),
              ChoiceChip(label: const Text('Theo số lần'), selected: byCount, onSelected: (_) => setState(() => byCount = true)),
            ],
          ),
        ),
        if (m.pins.isNotEmpty) header('Có toạ độ (${m.pins.length})'),
        for (final g in sorted(m.pins)) row(g, Icons.place_rounded, i++),
        if (m.nameOnly.isNotEmpty) header('Chỉ có tên (${m.nameOnly.length})', sub: 'Có tên địa điểm nhưng không có toạ độ dùng được — không tự đoán vị trí.'),
        for (final g in sorted(m.nameOnly)) row(g, Icons.label_outline_rounded, i++),
        if (m.offMap.isNotEmpty) header('Ngoài vùng bản đồ (${m.offMap.length})', sub: 'Toạ độ gần cực, nền bản đồ không vẽ được.'),
        for (final g in sorted(m.offMap)) row(g, Icons.public_off_rounded, i++),
        if (m.unlocated.count > 0) header('Chưa có vị trí', sub: m.report.invalidCoords > 0 ? 'Gồm ${m.report.invalidCoords} khoản có toạ độ lỗi.' : null),
        if (m.unlocated.count > 0) row(m.unlocated, Icons.location_off_rounded, i++),
      ],
    );
  }

  // ── Chi tiết ──
  Widget _panelFrame({required Widget header, required List<Widget> children, required double maxHeight, Key? key}) {
    final scheme = Theme.of(context).colorScheme;
    return Material(
      key: key,
      elevation: 6,
      color: scheme.surfaceContainerLow,
      borderRadius: const BorderRadius.vertical(top: Radius.circular(18)),
      child: SafeArea(
        top: false,
        child: ConstrainedBox(
          constraints: BoxConstraints(maxHeight: maxHeight),
          // Tiêu đề cuộn cùng danh sách → màn thấp / chữ lớn không tràn.
          child: ListView(
            shrinkWrap: true,
            padding: const EdgeInsets.fromLTRB(8, 0, 8, 12),
            children: [
              Padding(padding: const EdgeInsets.fromLTRB(8, 10, 0, 4), child: header),
              ...children,
            ],
          ),
        ),
      ),
    );
  }

  Widget _detailPanel(ReportEngine e, SpendMapModel m, LocationGroup g, Finance f, double maxHeight) {
    final scheme = Theme.of(context).colorScheme;
    final p = e.period(q);
    final byId = {for (final t in e.select(q, p.from, p.actualTo)) t.id: t};
    final items = [for (final id in g.txnIds) ?byId[id]]..sort((a, b) => b.occurredAt.compareTo(a.occurredAt));
    final hint = g.key == '_none'
        ? 'Các khoản chưa có vị trí — mở từng khoản để chọn điểm trên bản đồ.'
        : !g.hasCoord
        ? 'Chỉ có tên — mở từng khoản để chọn điểm trên bản đồ.'
        : null;
    return _panelFrame(
      key: const ValueKey('map-detail'),
      maxHeight: maxHeight,
      header: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  g.label,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 16),
                ),
                const SizedBox(height: 2),
                Text(
                  '${_m(f, g.total)} · ${g.count} lần · ${(g.share * 100).toStringAsFixed(1)}% tổng chi',
                  style: TextStyle(fontSize: 12.5, color: scheme.onSurfaceVariant),
                ),
                if (hint != null) Text(hint, style: TextStyle(fontSize: 12, color: scheme.onSurfaceVariant)),
              ],
            ),
          ),
          IconButton(tooltip: 'Đóng', onPressed: () => setState(() => selectedKey = null), icon: const Icon(Icons.close_rounded)),
        ],
      ),
      children: [
        for (final (i, t) in items.take(200).indexed)
          hide
              ? ListTile(
                  title: Text(t.categoryName ?? 'Giao dịch'),
                  subtitle: Text(Fmt.dateShort(t.occurredAt)),
                  trailing: const Text('••••••'),
                  onTap: () => Navigator.of(context).push(
                    MaterialPageRoute<void>(
                      builder: (_) => TransactionEditPage(id: t.id, type: t.type),
                    ),
                  ),
                )
              : TxTile(txn: t, showDate: true).stagger(i),
      ],
    );
  }

  Widget _clusterPanel(SpendMapModel m, Finance f, double maxHeight) {
    final keys = selectedCluster!.toSet();
    final groups = m.pins.where((g) => keys.contains(g.key)).toList();
    final total = groups.fold(0.0, (s, g) => s + g.total);
    return _panelFrame(
      key: const ValueKey('map-cluster'),
      maxHeight: maxHeight,
      header: Row(
        children: [
          Expanded(
            child: Text('Cụm ${groups.length} điểm · ${_m(f, total)}', style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 16)),
          ),
          IconButton(tooltip: 'Đóng', onPressed: () => setState(() => selectedCluster = null), icon: const Icon(Icons.close_rounded)),
        ],
      ),
      children: [
        for (final g in groups)
          ListTile(
            dense: true,
            leading: const Icon(Icons.place_rounded),
            title: Text(g.label, maxLines: 1, overflow: TextOverflow.ellipsis),
            subtitle: Text('${g.count} lần'),
            trailing: Text(_m(f, g.total), style: const TextStyle(fontWeight: FontWeight.w700)),
            onTap: () => setState(() {
              selectedKey = g.key;
              selectedCluster = null;
            }),
          ),
      ],
    );
  }
}

class _TipPainter extends CustomPainter {
  _TipPainter(this.color);
  final Color color;
  @override
  void paint(Canvas canvas, Size size) {
    final path = Path()
      ..moveTo(0, 0)
      ..lineTo(size.width, 0)
      ..lineTo(size.width / 2, size.height)
      ..close();
    canvas.drawPath(path, Paint()..color = color);
  }

  @override
  bool shouldRepaint(_TipPainter old) => old.color != color;
}

/// Mở bản đồ chi tiêu (dùng ở khối "Chi theo địa điểm" và lối tắt Tổng quan).
void openSpendMap(BuildContext context, ReportFilter q, {bool? hide}) {
  Haptic.selectionClick();
  Navigator.of(context).push(
    MaterialPageRoute<void>(
      builder: (_) => SpendMapPage(filter: q, hide: hide),
    ),
  );
}
