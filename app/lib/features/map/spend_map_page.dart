// Bản đồ chi tiêu: Thống kê → Chi theo địa điểm → "Xem bản đồ".
// Số liệu lấy nguyên từ ReportEngine.locations (cùng bộ lọc, quy đổi, nhóm 100 m, txnIds) — bản đồ chỉ là cách hiển thị.
// Không xin GPS, không gửi tiền / tên / toạ độ giao dịch tới dịch vụ bản đồ: ghim, số tiền và lớp nhiệt vẽ trên máy.
// Map V2a: lớp ghim tiền / icon danh mục / ảnh hoá đơn (chỉ ảnh đã có trên máy, thu nhỏ), nơi quen (V2b: đồng bộ theo tài khoản), tìm kiếm nổi,
// nhấn giữ để ghi tại điểm (có mục menu tương đương), bảng dưới ba mức, chế độ riêng tư (ẩn số tiền → che tiền, nhiệt, ảnh,
// tên nhạy cảm và nhãn trợ năng).
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:latlong2/latlong.dart' show LatLng;

import '../../core/format.dart';
import '../../core/icons.dart';
import '../../core/motion.dart';
import '../../core/theme.dart';
import '../../core/ui.dart';
import '../../data/local_store.dart' show E;
import '../../data/map/map_tiles.dart';
import '../../data/logic.dart';
import '../../data/map/favorite_places.dart';
import '../../data/map/place_suggest.dart';
import '../../data/map/spend_map.dart';
import '../../data/models.dart';
import '../../data/report/report_engine.dart';
import '../../providers.dart';
import '../common.dart' show StoredImage;
import '../date_range_sheet.dart';
import '../registry.dart';
import '../transactions.dart';
import 'favorite_places_ui.dart';
import 'heat_layer.dart';
import 'map_base.dart';

enum SpendMapMode { pins, heat, list }

/// Nội dung trên ghim: số tiền, icon danh mục chính, ảnh hoá đơn (ảnh tắt mặc định).
enum PinLayer { money, icon, photo }

/// Ba mức của bảng dưới bản đồ.
enum MapSheetLevel { collapsed, summary, list }

/// Hình ghim của một nhóm (tính một lần cho mỗi tập ghim + lớp).
class _PinLook {
  const _PinLook(this.icon, this.fileId);
  final String? icon;
  final String? fileId;
}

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

  /// Nơi quen đang xem (V2a; V2b đồng bộ theo tài khoản).
  String? selectedPlaceId;
  MapSheetLevel level = MapSheetLevel.summary;
  PinLayer layer = PinLayer.money;
  bool showPlaces = true;
  late List<FavoritePlace> places = placesRepoOf(ref).all();

  /// Phiên bản bảng nơi quen lúc đọc — đổi (kéo đồng bộ từ máy khác) thì đọc lại danh bạ, không đọc lại mỗi khung hình.
  int? _placesVer;

  // Hình ghim theo (model, lớp) — không tính lại khi kéo / phóng.
  SpendMapModel? _lookModel;
  PinLayer? _lookLayer;
  Map<String, _PinLook> _looks = const {};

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
      selectedPlaceId = null;
    });
  }

  void _select({String? key, List<String>? cluster, String? place}) => setState(() {
    selectedKey = key;
    selectedCluster = cluster;
    selectedPlaceId = place;
    level = MapSheetLevel.summary;
  });

  void _reloadPlaces() => setState(() => places = placesRepoOf(ref).all());

  void _moveTo(double lat, double lng) {
    if (!_mapReady) return;
    ctrl.move(LatLng(lat, lng), math.max(ctrl.camera.zoom, 16));
    _onZoom(ctrl.camera.zoom);
  }

  Map<String, _PinLook> _looksFor(ReportEngine e, SpendMapModel m) {
    if (layer == PinLayer.money) return const {};
    if (identical(m, _lookModel) && layer == _lookLayer) return _looks;
    final p = e.period(q);
    final byId = {for (final t in e.select(q, p.from, p.actualTo)) t.id: t};
    final photoOf = <String, String>{};
    if (layer == PinLayer.photo) {
      for (final a in ref.read(storeProvider).all(E.attachments).map(Attachment.new)) {
        if (a.ownerType == AttachmentOwner.transaction) photoOf.putIfAbsent(a.ownerId, () => a.fileId);
      }
    }
    final f = ref.read(financeProvider);
    final out = <String, _PinLook>{};
    for (final g in m.pins) {
      final txns = [for (final id in g.txnIds) ?byId[id]]..sort((a, b) => b.occurredAt.compareTo(a.occurredAt));
      final byCat = <String, double>{};
      for (final t in txns) {
        if (t.categoryId != null) byCat[t.categoryId!] = (byCat[t.categoryId!] ?? 0) + t.amount;
      }
      final top = byCat.entries.fold<MapEntry<String, double>?>(null, (b, x) => b == null || x.value > b.value ? x : b)?.key;
      final cat = f.category(top);
      final parent = cat?.icon == null ? f.category(cat?.parentId) : null;
      out[g.key] = _PinLook(cat?.icon ?? parent?.icon, txns.map((t) => photoOf[t.id]).nonNulls.firstOrNull);
    }
    _lookModel = m;
    _lookLayer = layer;
    return _looks = out;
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

  /// Nơi quen vẽ được trên nền bản đồ.
  List<FavoritePlace> get _placePts => [
    for (final p in places)
      if (showPlaces && p.hasCoord && p.lat!.abs() <= mercatorMaxLat) p,
  ];

  CameraFit? _fit(SpendMapModel m) {
    var b = m.bounds;
    var single = m.pins.length == 1;
    // Không có ghim chi tiêu trong kỳ nhưng có nơi quen → căn theo nơi quen.
    if (b == null && _placePts.isNotEmpty) {
      final pts = _placePts;
      b = (
        south: pts.map((p) => p.lat!).reduce(math.min),
        west: pts.map((p) => p.lng!).reduce(math.min),
        north: pts.map((p) => p.lat!).reduce(math.max),
        east: pts.map((p) => p.lng!).reduce(math.max),
      );
      single = pts.length == 1;
    }
    if (b == null) return null;
    if (single || (b.north - b.south).abs() < 1e-4 && (b.east - b.west).abs() < 1e-4) {
      return CameraFit.coordinates(coordinates: [LatLng(b.south, b.west)], maxZoom: 16, padding: const EdgeInsets.fromLTRB(48, 104, 48, 48));
    }
    // Lề trên chừa chỗ cho ô tìm kiếm nổi + thân ghim (ghim vẽ phía trên toạ độ).
    return CameraFit.bounds(
      bounds: LatLngBounds(LatLng(b.south, b.west), LatLng(b.north, b.east)),
      padding: const EdgeInsets.fromLTRB(48, 104, 48, 48),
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
      selectedPlaceId = null;
      places = placesRepoOf(ref).all();
      _fitSig = null;
      _clusterModel = null;
      _lookModel = null;
    }
    final e = ReportEngine(f, owner: owner);
    final model = SpendMapModel.from(e.locations(q));
    final store = ref.read(storeProvider);
    final placesVer = store.entityVersion(E.favoritePlaces);
    if (_placesVer != placesVer) {
      if (_placesVer != null) places = placesRepoOf(ref).all();
      _placesVer = placesVer;
    }
    final tilesWanted = MapTileConfig.enabled(store);
    if (hide && mode == SpendMapMode.heat) mode = SpendMapMode.pins;
    final hasMap = !model.isEmpty || _placePts.isNotEmpty;
    final effectiveMode = hasMap ? mode : SpendMapMode.list;

    // Chỉ căn lại vùng nhìn khi đổi bộ lọc (hoặc lần đầu có ghim). Thêm / sửa giao dịch rồi quay lại thì GIỮ tâm, zoom.
    final sig = '${q.key}|${model.isEmpty}|$hasMap';
    if (sig != _fitSig) {
      _fitSig = sig;
      if (_mapReady) WidgetsBinding.instance.addPostFrameCallback((_) => mounted ? _fitAll(model) : null);
    }

    LocationGroup? selected;
    if (selectedKey != null) {
      selected = [...model.report.groups, model.unlocated].where((g) => g.key == selectedKey).firstOrNull;
    }
    final place = selectedPlaceId == null ? null : places.where((p) => p.id == selectedPlaceId).firstOrNull;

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
            key: const ValueKey('map-layers'),
            tooltip: 'Lớp hiển thị',
            icon: const Icon(Icons.layers_rounded),
            onSelected: (v) => setState(() {
              if (v == 'places') {
                showPlaces = !showPlaces;
              } else {
                layer = PinLayer.values.byName(v);
              }
            }),
            itemBuilder: (_) => [
              CheckedPopupMenuItem(value: PinLayer.money.name, checked: layer == PinLayer.money, child: const Text('Ghim: số tiền')),
              CheckedPopupMenuItem(value: PinLayer.icon.name, checked: layer == PinLayer.icon, child: const Text('Ghim: biểu tượng danh mục')),
              CheckedPopupMenuItem(
                value: PinLayer.photo.name,
                checked: layer == PinLayer.photo,
                enabled: !hide,
                child: Text(hide ? 'Ghim: ảnh hoá đơn (tắt khi ẩn số tiền)' : 'Ghim: ảnh hoá đơn (ảnh đã có trên máy)'),
              ),
              const PopupMenuDivider(),
              CheckedPopupMenuItem(value: 'places', checked: showPlaces, child: const Text('Nơi quen')),
            ],
          ),
          PopupMenuButton<String>(
            tooltip: 'Tuỳ chọn bản đồ',
            onSelected: (v) {
              switch (v) {
                case 'tiles':
                  MapTileConfig.setEnabled(store, !tilesWanted);
                  setState(() {});
                case 'places':
                  _openDirectory();
                case 'addCenter' when _mapReady:
                  _addAt(ctrl.camera.center);
                case 'saveCenter' when _mapReady:
                  _savePlaceAt(ctrl.camera.center);
              }
            },
            itemBuilder: (_) => [
              const PopupMenuItem(value: 'places', child: Text('Nơi quen')),
              if (_mapReady && effectiveMode != SpendMapMode.list) ...[
                const PopupMenuItem(value: 'addCenter', child: Text('Thêm khoản chi tại tâm bản đồ')),
                const PopupMenuItem(value: 'saveCenter', child: Text('Lưu tâm bản đồ làm nơi quen')),
              ],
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
                child: Column(mainAxisSize: MainAxisSize.min, children: [_filterBar(e, f), _summary(model, f), if (hasMap) _modeBar()]),
              ),
            ),
            // Trạng thái nguồn bản đồ luôn ngay trên vùng bản đồ (không bị cuộn khuất).
            if (tilesWanted && hasMap)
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
                    : KeyedSubtree(key: const ValueKey('map'), child: _mapView(e, model, f, tilesWanted, effectiveMode)),
              ),
            ),
            AnimatedSize(
              duration: Motion.d(context, const Duration(milliseconds: 300)),
              curve: Curves.easeOutCubic,
              alignment: Alignment.topCenter,
              child: selected != null
                  ? _detailPanel(e, model, selected, f, box.maxHeight)
                  : selectedCluster != null
                  ? _clusterPanel(model, f, box.maxHeight)
                  : place != null
                  ? _placePanel(e, place, f, box.maxHeight)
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
                    selectedPlaceId = null;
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
  Widget _mapView(ReportEngine e, SpendMapModel m, Finance f, bool tilesWanted, SpendMapMode mode) {
    final fit = _fit(m);
    final scheme = Theme.of(context).colorScheme;
    final looks = _looksFor(e, m);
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
              if (selectedKey != null || selectedCluster != null || selectedPlaceId != null) {
                setState(() {
                  selectedKey = null;
                  selectedCluster = null;
                  selectedPlaceId = null;
                });
              }
            },
            // Nhấn giữ: ghi khoản chi / lưu nơi quen tại điểm (menu ⋮ có mục tương đương cho người không dùng cử chỉ).
            onLongPress: (_, p) {
              Haptic.mediumImpact();
              _pointMenu(p);
            },
          ),
          overlays: [
            Positioned(
              top: 8,
              left: 8,
              right: 64,
              child: Align(
                alignment: Alignment.centerLeft,
                child: Material(
                  color: scheme.surface.withValues(alpha: 0.94),
                  elevation: 2,
                  borderRadius: BorderRadius.circular(22),
                  child: InkWell(
                    key: const ValueKey('map-search'),
                    borderRadius: BorderRadius.circular(22),
                    onTap: () => _openSearch(m, f),
                    child: Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 9),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Icon(Icons.search_rounded, size: 18, color: scheme.onSurfaceVariant),
                          const SizedBox(width: 6),
                          Flexible(
                            child: Text(
                              'Tìm địa điểm',
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(fontSize: 13, color: scheme.onSurfaceVariant),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
            ),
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
                top: 56,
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
            if (mode == SpendMapMode.pins && showPlaces)
              MarkerLayer(
                markers: [
                  for (final p in places)
                    if (p.hasCoord && p.lat!.abs() <= mercatorMaxLat)
                      Marker(key: ValueKey('fav:${p.id}'), point: LatLng(p.lat!, p.lng!), width: 36, height: 36, child: _placePin(p)),
                ],
              ),
            if (mode == SpendMapMode.pins)
              MarkerLayer(
                markers: [
                  for (final c in clusters)
                    Marker(
                      key: ValueKey('pin:${c.groups.first.key}:${c.groups.length}'),
                      point: LatLng(c.lat, c.lng),
                      width: c.single ? _pinSize.width : 64,
                      height: c.single ? _pinSize.height : 64,
                      alignment: c.single ? Alignment.topCenter : Alignment.center,
                      child: c.single ? _pin(c.groups.first, f, m, looks[c.groups.first.key]) : _clusterPin(c, f),
                    ),
                ],
              ),
          ],
        );
      },
    );
  }

  /// Ảnh chỉ khi đang chọn lớp ảnh và KHÔNG ở chế độ riêng tư.
  PinLayer get _effLayer => hide && layer == PinLayer.photo ? PinLayer.icon : layer;

  Size get _pinSize => switch (_effLayer) {
    PinLayer.money => const Size(84, 40),
    PinLayer.icon => const Size(40, 46),
    PinLayer.photo => const Size(50, 56),
  };

  Widget _placePin(FavoritePlace p) {
    final scheme = Theme.of(context).colorScheme;
    final sel = selectedPlaceId == p.id;
    return Semantics(
      button: true,
      label: 'Nơi quen: ${placeLabel(p, private: hide)}',
      excludeSemantics: true,
      child: Pressable(
        onTap: () => _select(place: p.id),
        child: AnimatedContainer(
          duration: Motion.d(context, const Duration(milliseconds: 200)),
          decoration: BoxDecoration(
            color: placeColorOf(p, scheme),
            shape: BoxShape.circle,
            border: Border.all(color: Colors.white, width: sel ? 3 : 2),
            boxShadow: const [BoxShadow(color: Color(0x40000000), blurRadius: 4, offset: Offset(0, 1))],
          ),
          child: Icon(placeIconOf(p.icon), color: Colors.white, size: 18),
        ),
      ),
    );
  }

  Widget _pin(LocationGroup g, Finance f, SpendMapModel m, _PinLook? look) {
    final scheme = Theme.of(context).colorScheme;
    final color = switch (pinTier(g.total, f.baseCurrency)) {
      PinTier.low => const Color(0xFF1B8A3A),
      PinTier.mid => const Color(0xFF1565C0),
      PinTier.high => const Color(0xFFC25E00),
      PinTier.top => const Color(0xFFC62828),
      PinTier.neutral => scheme.primary,
    };
    final sel = selectedKey == g.key;
    final eff = _effLayer;
    Widget iconBody() => Icon(look?.icon == null ? Icons.place_rounded : iconOf(look!.icon), color: Colors.white, size: 20);
    final store = ref.read(storeProvider);
    final fid = eff == PinLayer.photo ? look?.fileId : null;
    return Semantics(
      button: true,
      label: '${g.label}: ${hide ? 'đã ẩn số tiền' : f.money(g.total)}, ${g.count} khoản',
      excludeSemantics: true,
      child: Pressable(
        onTap: () => _select(key: g.key),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (eff != PinLayer.money)
              AnimatedContainer(
                // Khoá theo lớp: đổi lớp là dựng mới (không nội suy hình tròn ↔ chữ nhật).
                key: ValueKey('pin-body:${eff.name}'),
                duration: Motion.d(context, const Duration(milliseconds: 250)),
                curve: Curves.easeOutCubic,
                width: eff == PinLayer.photo ? 44 : 34,
                height: eff == PinLayer.photo ? 44 : 34,
                decoration: BoxDecoration(
                  color: color,
                  shape: eff == PinLayer.photo ? BoxShape.rectangle : BoxShape.circle,
                  borderRadius: eff == PinLayer.photo ? BorderRadius.circular(10) : null,
                  border: Border.all(color: Colors.white, width: sel ? 2.5 : 1.5),
                  boxShadow: const [BoxShadow(color: Color(0x40000000), blurRadius: 4, offset: Offset(0, 1))],
                ),
                clipBehavior: Clip.antiAlias,
                // Ảnh: chỉ ảnh đã có trên máy, giải mã thu nhỏ 96 px — không tải ảnh gốc / ảnh từ máy chủ khi kéo bản đồ.
                child: fid != null && store.hasLocalFile(fid)
                    ? Image(
                        key: ValueKey('pin-photo:${g.key}'),
                        image: ResizeImage(StoredImage(fid, store), width: 96, height: 96),
                        fit: BoxFit.cover,
                        gaplessPlayback: true,
                        errorBuilder: (_, _, _) => iconBody(),
                      )
                    : iconBody(),
              )
            else
              AnimatedContainer(
                key: const ValueKey('pin-body:money'),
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
            _select(cluster: [for (final g in c.groups) g.key]);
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

  // ── Tìm kiếm, nhấn giữ, nơi quen ──
  void _openSearch(SpendMapModel m, Finance f) {
    var query = '';
    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      sheetAnimationStyle: kSheetAnim,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setSheet) {
          final fq = Fmt.fold(query.trim());
          final favs = searchFavorites(places, query, limit: 10);
          final groups = [
            for (final g in m.report.groups)
              if (fq.isEmpty || Fmt.fold(g.label).contains(fq)) g,
          ].take(20).toList();
          final scheme = Theme.of(ctx).colorScheme;
          return DraggableScrollableSheet(
            expand: false,
            initialChildSize: 0.7,
            maxChildSize: 0.95,
            builder: (ctx, s) => Padding(
              padding: EdgeInsets.only(bottom: MediaQuery.viewInsetsOf(ctx).bottom),
              child: ListView(
                controller: s,
                padding: const EdgeInsets.fromLTRB(16, 0, 16, 24),
                children: [
                  TextField(
                    key: const ValueKey('map-search-field'),
                    autofocus: true,
                    decoration: const InputDecoration(prefixIcon: Icon(Icons.search_rounded), hintText: 'Nơi quen hoặc địa điểm trong kỳ (không cần dấu)'),
                    onChanged: (v) => setSheet(() => query = v),
                  ),
                  Padding(
                    padding: const EdgeInsets.only(top: 6),
                    child: Text('Chỉ tìm trong dữ liệu trên máy — không gửi từ khoá đi đâu.', style: TextStyle(fontSize: 12, color: scheme.onSurfaceVariant)),
                  ),
                  if (favs.isNotEmpty)
                    const Padding(
                      padding: EdgeInsets.only(top: 10),
                      child: Text('Nơi quen', style: TextStyle(fontWeight: FontWeight.w800)),
                    ),
                  for (final p in favs)
                    ListTile(
                      key: ValueKey('search-fav:${p.id}'),
                      contentPadding: EdgeInsets.zero,
                      leading: Icon(placeIconOf(p.icon), color: placeColorOf(p, scheme)),
                      title: Text(placeLabel(p, private: hide), maxLines: 1, overflow: TextOverflow.ellipsis),
                      onTap: () {
                        Navigator.of(ctx).pop();
                        _select(place: p.id);
                        if (p.hasCoord) _moveTo(p.lat!, p.lng!);
                      },
                    ),
                  if (groups.isNotEmpty)
                    const Padding(
                      padding: EdgeInsets.only(top: 10),
                      child: Text('Trong kỳ đang xem', style: TextStyle(fontWeight: FontWeight.w800)),
                    ),
                  for (final g in groups)
                    ListTile(
                      key: ValueKey('search-group:${g.key}'),
                      contentPadding: EdgeInsets.zero,
                      leading: Icon(g.hasCoord ? Icons.place_rounded : Icons.label_outline_rounded),
                      title: Text(g.label, maxLines: 1, overflow: TextOverflow.ellipsis),
                      trailing: Text(_m(f, g.total)),
                      onTap: () {
                        Navigator.of(ctx).pop();
                        _select(key: g.key);
                        if (g.hasCoord && g.lat!.abs() <= mercatorMaxLat) _moveTo(g.lat!, g.lng!);
                      },
                    ),
                  if (favs.isEmpty && groups.isEmpty)
                    const Padding(
                      padding: EdgeInsets.only(top: 16),
                      child: EmptyState(compact: true, icon: Icons.search_off_rounded, title: 'Không tìm thấy'),
                    ),
                ],
              ),
            ),
          );
        },
      ),
    );
  }

  /// Nơi quen có bán kính chứa điểm (gần nhất).
  FavoritePlace? _placeAt(LatLng p) {
    FavoritePlace? best;
    var d0 = double.infinity;
    for (final x in places) {
      final d = x.distanceTo(p.latitude, p.longitude);
      if (d != null && d <= x.radiusM && d < d0) {
        d0 = d;
        best = x;
      }
    }
    return best;
  }

  /// Ghi khoản chi tại điểm: mở form có sẵn bằng bản nháp mới (chưa ghi gì cho tới khi bấm Lưu).
  void _addAt(LatLng p) {
    final fav = _placeAt(p);
    openQuickDraft(
      context,
      ref,
      QuickChoice(QuickKind.other, 'Số khác', categoryId: fav?.categoryId),
      locationName: fav?.name ?? coordLabel(p.latitude, p.longitude),
      lat: fav?.lat ?? p.latitude,
      lng: fav?.lng ?? p.longitude,
      placeId: fav?.id,
    );
  }

  Future<void> _savePlaceAt(LatLng p, {String? name, String? categoryId}) async {
    final saved = await showFavoriteEditor(context, ref, name: name, lat: p.latitude, lng: p.longitude, alias: name, categoryId: categoryId);
    if (saved == null || !mounted) return;
    _reloadPlaces();
    showToast(context, 'Đã lưu nơi quen "${saved.name}"');
    _select(place: saved.id);
  }

  void _openDirectory() => showFavoritesDirectory(
    context,
    ref,
    hide: hide,
    near: _mapReady ? (lat: ctrl.camera.center.latitude, lng: ctrl.camera.center.longitude) : null,
  ).whenComplete(() => mounted ? _reloadPlaces() : null);

  void _pointMenu(LatLng p) {
    final fav = _placeAt(p);
    showModalBottomSheet<void>(
      context: context,
      showDragHandle: true,
      sheetAnimationStyle: kSheetAnim,
      builder: (ctx) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 0, 16, 4),
              child: Text(
                fav != null ? 'Trong nơi quen: ${placeLabel(fav, private: hide)}' : 'Điểm ${coordLabel(p.latitude, p.longitude)}',
                style: const TextStyle(fontWeight: FontWeight.w800),
              ),
            ),
            ListTile(
              key: const ValueKey('lp-add'),
              leading: const Icon(Icons.add_card_rounded),
              title: const Text('Thêm khoản chi tại đây'),
              subtitle: const Text('Mở form với địa điểm này — chỉ ghi khi bấm Lưu'),
              onTap: () {
                Navigator.of(ctx).pop();
                _addAt(p);
              },
            ),
            if (fav == null)
              ListTile(
                key: const ValueKey('lp-save'),
                leading: const Icon(Icons.bookmark_add_rounded),
                title: const Text('Lưu nơi quen tại đây'),
                subtitle: Text(placesScope(ref)),
                onTap: () {
                  Navigator.of(ctx).pop();
                  _savePlaceAt(p);
                },
              )
            else
              ListTile(
                leading: const Icon(Icons.bookmark_rounded),
                title: const Text('Xem nơi quen'),
                onTap: () {
                  Navigator.of(ctx).pop();
                  _select(place: fav.id);
                },
              ),
          ],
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
      onTap: () => _select(key: g.key),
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
  void _setLevel(MapSheetLevel l) {
    Haptic.selectionClick();
    setState(() => level = l);
  }

  void _closePanel() => setState(() {
    selectedKey = null;
    selectedCluster = null;
    selectedPlaceId = null;
  });

  /// Bảng dưới ba mức: thu gọn (chỉ tiêu đề) · tóm tắt ([summary]) · danh sách ([summary] + [more]).
  /// Kéo tay nắm lên / xuống, hoặc chạm tay nắm / nút để đổi mức (có nhãn trợ năng). Giảm chuyển động → đổi ngay.
  Widget _panelFrame({required Widget header, required List<Widget> summary, List<Widget> more = const [], required double boxHeight, Key? key}) {
    final scheme = Theme.of(context).colorScheme;
    final maxHeight = switch (level) {
      MapSheetLevel.collapsed => boxHeight * 0.3,
      MapSheetLevel.summary => boxHeight * 0.42,
      MapSheetLevel.list => boxHeight * 0.72,
    };
    void up() => _setLevel(level == MapSheetLevel.collapsed ? MapSheetLevel.summary : MapSheetLevel.list);
    void down() => level == MapSheetLevel.collapsed ? _closePanel() : _setLevel(level == MapSheetLevel.list ? MapSheetLevel.summary : MapSheetLevel.collapsed);
    final handle = Semantics(
      button: true,
      label: switch (level) {
        MapSheetLevel.collapsed => 'Bảng đang thu gọn, chạm để mở tóm tắt',
        MapSheetLevel.summary => 'Bảng tóm tắt, chạm để xem danh sách',
        MapSheetLevel.list => 'Bảng danh sách, chạm để thu gọn',
      },
      excludeSemantics: true,
      child: GestureDetector(
        key: const ValueKey('map-sheet-handle'),
        behavior: HitTestBehavior.opaque,
        onTap: () => level == MapSheetLevel.list ? _setLevel(MapSheetLevel.collapsed) : up(),
        onVerticalDragEnd: (d) {
          final v = d.primaryVelocity ?? 0;
          if (v < -120) up();
          if (v > 120) down();
        },
        child: SizedBox(
          height: 20,
          child: Center(
            child: Container(
              width: 36,
              height: 4,
              decoration: BoxDecoration(color: scheme.onSurfaceVariant.withValues(alpha: 0.4), borderRadius: BorderRadius.circular(2)),
            ),
          ),
        ),
      ),
    );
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
              handle,
              Padding(
                padding: const EdgeInsets.fromLTRB(8, 0, 0, 4),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Expanded(child: header),
                    IconButton(
                      key: const ValueKey('map-sheet-level'),
                      tooltip: level == MapSheetLevel.list ? 'Thu gọn' : 'Mở rộng',
                      onPressed: level == MapSheetLevel.list ? () => _setLevel(MapSheetLevel.collapsed) : up,
                      icon: Icon(level == MapSheetLevel.list ? Icons.expand_more_rounded : Icons.expand_less_rounded),
                    ),
                    IconButton(tooltip: 'Đóng', onPressed: _closePanel, icon: const Icon(Icons.close_rounded)),
                  ],
                ),
              ),
              if (level != MapSheetLevel.collapsed) ...summary,
              if (level == MapSheetLevel.list) ...more,
            ],
          ),
        ),
      ),
    );
  }

  Widget _txRow(Txn t, int i) => hide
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
      : TxTile(txn: t, showDate: true).stagger(i);

  /// Giao dịch trong kỳ, mới nhất trước.
  List<Txn> _txnsOf(ReportEngine e, Iterable<String> ids) {
    final p = e.period(q);
    final byId = {for (final t in e.select(q, p.from, p.actualTo)) t.id: t};
    return [for (final id in ids) ?byId[id]]..sort((a, b) => b.occurredAt.compareTo(a.occurredAt));
  }

  static const _summaryRows = 3;

  List<Widget> _moreButton(int total) => [
    if (level == MapSheetLevel.summary && total > _summaryRows)
      Align(
        alignment: Alignment.centerLeft,
        child: TextButton(onPressed: () => _setLevel(MapSheetLevel.list), child: Text('Xem tất cả $total khoản')),
      ),
  ];

  Widget _detailPanel(ReportEngine e, SpendMapModel m, LocationGroup g, Finance f, double boxHeight) {
    final scheme = Theme.of(context).colorScheme;
    final items = _txnsOf(e, g.txnIds);
    final hint = g.key == '_none'
        ? 'Các khoản chưa có vị trí — mở từng khoản để chọn điểm trên bản đồ.'
        : !g.hasCoord
        ? 'Chỉ có tên — mở từng khoản để chọn điểm trên bản đồ.'
        : null;
    // Nơi quen trùng nhóm này (tên khớp + trong bán kính, hoặc chỉ tên khi nhóm không có toạ độ).
    final fav = g.key == '_none'
        ? null
        : places.where((p) => p.matchesName(g.label) && (!g.hasCoord || (p.distanceTo(g.lat!, g.lng!) ?? double.infinity) <= p.radiusM)).firstOrNull;
    final topCat = items.map((t) => t.categoryId).nonNulls.firstOrNull;
    return _panelFrame(
      key: const ValueKey('map-detail'),
      boxHeight: boxHeight,
      header: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            fav != null ? placeLabel(fav, private: hide) : g.label,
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
      summary: [
        if (g.key != '_none') ...[
          Padding(
            padding: const EdgeInsets.fromLTRB(8, 2, 8, 2),
            child: QuickChips(
              hide: hide,
              choices: quickChoices(f, place: fav, history: items),
              onPick: (c) =>
                  openQuickDraft(context, ref, c, locationName: fav?.name ?? g.label, lat: fav?.lat ?? g.lat, lng: fav?.lng ?? g.lng, placeId: fav?.id),
            ),
          ),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 4),
            child: fav != null
                ? TextButton.icon(
                    onPressed: () => _select(place: fav.id),
                    icon: const Icon(Icons.bookmark_rounded, size: 18),
                    label: const Text('Xem nơi quen'),
                  )
                : TextButton.icon(
                    key: const ValueKey('save-place'),
                    onPressed: () async {
                      final saved = await showFavoriteEditor(
                        context,
                        ref,
                        name: g.label.startsWith('Vị trí ') ? null : g.label,
                        lat: g.lat,
                        lng: g.lng,
                        alias: g.label,
                        categoryId: topCat,
                      );
                      if (saved == null || !mounted) return;
                      _reloadPlaces();
                      showToast(context, 'Đã lưu nơi quen "${saved.name}"');
                      _select(place: saved.id);
                    },
                    icon: const Icon(Icons.bookmark_add_outlined, size: 18),
                    label: const Text('Lưu địa điểm'),
                  ),
          ),
        ],
        for (final (i, t) in items.take(_summaryRows).indexed) _txRow(t, i),
        ..._moreButton(items.length),
      ],
      more: [for (final (i, t) in items.skip(_summaryRows).take(200).indexed) _txRow(t, i)],
    );
  }

  Widget _clusterPanel(SpendMapModel m, Finance f, double boxHeight) {
    final keys = selectedCluster!.toSet();
    final groups = m.pins.where((g) => keys.contains(g.key)).toList();
    final total = groups.fold(0.0, (s, g) => s + g.total);
    Widget row(LocationGroup g) => ListTile(
      dense: true,
      leading: const Icon(Icons.place_rounded),
      title: Text(g.label, maxLines: 1, overflow: TextOverflow.ellipsis),
      subtitle: Text('${g.count} lần'),
      trailing: Text(_m(f, g.total), style: const TextStyle(fontWeight: FontWeight.w700)),
      onTap: () => _select(key: g.key),
    );
    return _panelFrame(
      key: const ValueKey('map-cluster'),
      boxHeight: boxHeight,
      header: Text('Cụm ${groups.length} điểm · ${_m(f, total)}', style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 16)),
      summary: [for (final g in groups.take(_summaryRows)) row(g), ..._moreButton(groups.length)],
      more: [for (final g in groups.skip(_summaryRows)) row(g)],
    );
  }

  /// Bảng nơi quen: tổng tháng, mức thường chi, ghi nhanh, sửa / xoá; mức danh sách = các khoản trong kỳ tại nơi này.
  Widget _placePanel(ReportEngine e, FavoritePlace place, Finance f, double boxHeight) {
    final scheme = Theme.of(context).colorScheme;
    final p = e.period(q);
    final inPeriod = assignToPlaces(e.select(q, p.from, p.actualTo), places)[place.id] ?? const <Txn>[];
    final items = [...inPeriod]..sort((a, b) => b.occurredAt.compareTo(a.occurredAt));
    return _panelFrame(
      key: const ValueKey('map-place'),
      boxHeight: boxHeight,
      header: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(placeIconOf(place.icon), size: 18, color: placeColorOf(place, scheme)),
              const SizedBox(width: 6),
              Expanded(
                child: Text(
                  placeLabel(place, private: hide),
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 16),
                ),
              ),
            ],
          ),
          Text(
            'Nơi quen · ${place.hasCoord ? 'bán kính ${place.radiusM} m' : 'chỉ có tên'} · ${items.length} khoản trong kỳ',
            style: TextStyle(fontSize: 12.5, color: scheme.onSurfaceVariant),
          ),
        ],
      ),
      summary: [
        Padding(
          padding: const EdgeInsets.fromLTRB(8, 0, 8, 4),
          child: PlaceQuickPanel(
            place: place,
            hide: hide,
            onChanged: (n) {
              _reloadPlaces();
              if (n == null) {
                setState(() => selectedPlaceId = null);
                showToast(context, 'Đã xoá nơi quen — giao dịch vẫn giữ nguyên');
              }
            },
          ),
        ),
        if (level == MapSheetLevel.summary && items.isNotEmpty)
          Align(
            alignment: Alignment.centerLeft,
            child: TextButton(onPressed: () => _setLevel(MapSheetLevel.list), child: Text('Xem ${items.length} khoản trong kỳ')),
          ),
      ],
      more: [for (final (i, t) in items.take(200).indexed) _txRow(t, i)],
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
