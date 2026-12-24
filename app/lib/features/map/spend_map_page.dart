// Bản đồ chi tiêu: Thống kê → Chi theo địa điểm → "Xem bản đồ".
// Số liệu lấy nguyên từ ReportEngine.locations (cùng bộ lọc, quy đổi, nhóm 100 m, txnIds) — bản đồ chỉ là cách hiển thị.
// Không xin GPS, không gửi tiền / tên / toạ độ giao dịch tới dịch vụ bản đồ: ghim, số tiền và lớp nhiệt vẽ trên máy.
// Map V2a: lớp ghim tiền / icon danh mục / ảnh hoá đơn (chỉ ảnh đã có trên máy, thu nhỏ), nơi quen (V2b: đồng bộ theo tài khoản), tìm kiếm nổi,
// nhấn giữ để ghi tại điểm (có mục menu tương đương), bảng dưới ba mức, chế độ riêng tư (ẩn số tiền → che tiền, nhiệt, ảnh,
// tên nhạy cảm và nhãn trợ năng).
// Map V3: vùng phân tích (khung đang nhìn / bán kính / đa giác tự vẽ / vùng đã lưu) — lọc TỪNG giao dịch theo toạ độ của chính
// nó trước khi gom ghim; giải thích biến động so với kỳ trước; ngân sách vùng; dọn bản đồ; phát lại; nhắc bất thường (cài đặt).
// Mọi chức năng nằm trong màn này (menu ⋮, nhấn giữ, bảng dưới) — không thêm menu cấp cao.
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
import '../../data/map/extra_layers.dart';
import '../../data/map/favorite_places.dart';
import '../../data/map/place_suggest.dart';
import '../../data/map/region_budget.dart';
import '../../data/map/regions.dart';
import '../../data/map/replay.dart';
import '../../data/map/spend_change.dart';
import '../../data/map/spend_map.dart';
import '../../data/models.dart';
import '../../data/weather.dart' show WeatherPrefs;
import '../../data/report/report_engine.dart';
import '../../providers.dart';
import '../common.dart' show StoredImage;
import '../date_range_sheet.dart';
import '../registry.dart';
import '../transactions.dart';
import 'cleanup_ui.dart';
import 'favorite_places_ui.dart';
import 'heat_layer.dart';
import 'map_base.dart';
import 'region_ui.dart';
import 'replay_ui.dart';
import 'social_places_ui.dart' show openFriendMap;
import 'trips_ui.dart';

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

  /// Lớp tuỳ chọn V6 (cá nhân, tắt mặc định): lịch có toạ độ sắp tới, điểm thời tiết đã chọn.
  bool showEvents = false;
  bool showWeather = false;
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

  // ── Map V3 ──
  /// Vùng phân tích đang áp dụng (null = toàn bộ). Hình vùng cố định — phóng to / thu nhỏ không đổi tổng.
  MapRegion? region;

  /// Bảng phân tích vùng đang mở.
  bool regionOpen = false;
  late List<MapRegion> savedRegions = regionsRepoOf(ref).all();

  /// Đang vẽ đa giác: các đỉnh, lịch sử hoàn tác, đỉnh đang chọn để dời, vùng đang sửa (giữ id / tên).
  List<GeoPt>? drawing;
  final List<List<GeoPt>> _drawUndo = [];
  int? _moveVertex;
  MapRegion? _editing;

  /// Phát lại.
  bool replayOn = false;
  int replayStep = 0;
  bool replayLine = false;
  ReplayUnit replayUnit = ReplayUnit.day;
  String? _replayKey;
  ReplayModel? _replay;

  String? _anaKey;
  RegionAnalysis? _ana;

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
      // Vùng / phát lại / bản vẽ của tài khoản cũ không mang sang tài khoản mới.
      region = null;
      regionOpen = false;
      drawing = null;
      _editing = null;
      replayOn = false;
      _replay = null;
      _ana = null;
      _anaKey = null;
      savedRegions = regionsRepoOf(ref).all();
    }
    final e = ReportEngine(f, owner: owner);
    // Có vùng: lọc từng giao dịch theo toạ độ của nó TRƯỚC khi gom nhóm / cụm (không theo tâm nhóm).
    final model = SpendMapModel.from(e.locations(q, within: region?.test));
    final ana = _analysisFor(e);
    final replay = replayOn ? _replayFor(e) : null;
    final store = ref.read(storeProvider);
    final placesVer = store.entityVersion(E.favoritePlaces);
    if (_placesVer != placesVer) {
      if (_placesVer != null) places = placesRepoOf(ref).all();
      _placesVer = placesVer;
    }
    final tilesWanted = MapTileConfig.enabled(store);
    if (hide && mode == SpendMapMode.heat) mode = SpendMapMode.pins;
    // Đang có vùng / đang vẽ / phát lại: luôn giữ bản đồ (vùng có thể chưa có ghim nào).
    final hasMap = !model.isEmpty || _placePts.isNotEmpty || region != null || drawing != null || replay != null;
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
              } else if (v == 'events') {
                showEvents = !showEvents;
              } else if (v == 'weather') {
                showWeather = !showWeather;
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
              CheckedPopupMenuItem(
                key: const ValueKey('layer-events'),
                value: 'events',
                checked: showEvents,
                child: const Text('Lịch trình sắp tới (có địa điểm)'),
              ),
              CheckedPopupMenuItem(key: const ValueKey('layer-weather'), value: 'weather', checked: showWeather, child: const Text('Điểm thời tiết đã chọn')),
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
                case 'region':
                  _chooseRegion();
                case 'cleanup':
                  showMapCleanup(context, ref, e: e, q: q, hide: hide);
                case 'replay':
                  _startReplay(e);
                case 'anomaly':
                  showAnomalySettings(context, ref);
                case 'trips':
                  openTrips(context, hide: hide);
                case 'friends':
                  openFriendMap(context);
              }
            },
            itemBuilder: (_) => [
              const PopupMenuItem(value: 'places', child: Text('Nơi quen')),
              const PopupMenuItem(value: 'region', child: Text('Phân tích vùng…')),
              const PopupMenuItem(value: 'replay', child: Text('Phát lại theo thời gian')),
              const PopupMenuItem(value: 'trips', child: Text('Chuyến đi')),
              const PopupMenuItem(value: 'friends', child: Text('Bản đồ bạn bè')),
              const PopupMenuItem(value: 'cleanup', child: Text('Dọn bản đồ')),
              const PopupMenuItem(value: 'anomaly', child: Text('Nhắc khoản cao bất thường')),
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
        builder: (ctx, box) {
          // Bảng dưới mở mức "danh sách" (72%): phần đầu nhường chỗ (vẫn cuộn được). Bảng dưới (kể cả lúc đang co giãn
          // chuyển cảnh) không bao giờ lấn quá phần còn lại trừ một dải bản đồ tối thiểu → tổng không vượt màn hình.
          final headerCap = box.maxHeight * (_panelOpen(selected, place, ana) && level == MapSheetLevel.list ? 0.16 : 0.4);
          final bottomCap = math.max(0.0, box.maxHeight - headerCap - 72);
          return Column(
            children: [
              ConstrainedBox(
                constraints: BoxConstraints(maxHeight: headerCap),
                child: SingleChildScrollView(
                  child: Column(mainAxisSize: MainAxisSize.min, children: [_filterBar(e, f), _summary(e, model, f, ana), if (hasMap) _modeBar()]),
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
                      ? KeyedSubtree(key: const ValueKey('list'), child: _listView(model, f, ana))
                      : KeyedSubtree(key: const ValueKey('map'), child: _mapView(e, model, f, tilesWanted, effectiveMode, replay)),
                ),
              ),
              ConstrainedBox(
                constraints: BoxConstraints(maxHeight: bottomCap),
                child: AnimatedSize(
                  duration: Motion.d(context, const Duration(milliseconds: 300)),
                  curve: Curves.easeOutCubic,
                  alignment: Alignment.topCenter,
                  child: replay != null
                      ? ConstrainedBox(
                          constraints: BoxConstraints(maxHeight: box.maxHeight * 0.5),
                          child: SingleChildScrollView(
                            child: ReplayPanel(
                              model: replay,
                              step: replayStep,
                              onStep: (i) => setState(() => replayStep = i),
                              f: f,
                              hide: hide,
                              showLine: replayLine,
                              onLine: (v) => setState(() => replayLine = v),
                              onUnit: (u) => setState(() {
                                replayUnit = u;
                                _replayKey = null;
                              }),
                              onClose: () => setState(() {
                                replayOn = false;
                                _replay = null;
                                _replayKey = null;
                              }),
                            ),
                          ),
                        )
                      : drawing != null
                      ? const SizedBox(width: double.infinity)
                      : selected != null
                      ? _detailPanel(e, model, selected, f, box.maxHeight)
                      : selectedCluster != null
                      ? _clusterPanel(model, f, box.maxHeight)
                      : place != null
                      ? _placePanel(e, place, f, box.maxHeight)
                      : regionOpen && ana != null
                      ? _regionPanel(e, ana, f, box.maxHeight)
                      : const SizedBox(width: double.infinity),
                ),
              ),
            ],
          );
        },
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
  Widget _summary(ReportEngine e, SpendMapModel m, Finance f, RegionAnalysis? ana) {
    final scheme = Theme.of(context).colorScheme;
    final muted = TextStyle(fontSize: 12, color: scheme.onSurfaceVariant);
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 4, 16, 4),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (region != null)
            Padding(
              padding: const EdgeInsets.only(bottom: 2),
              child: Wrap(
                spacing: 6,
                runSpacing: 2,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  InputChip(
                    key: const ValueKey('region-chip'),
                    avatar: const Icon(Icons.radar_rounded, size: 16),
                    label: Text('Vùng: ${region!.name}', maxLines: 1, overflow: TextOverflow.ellipsis),
                    visualDensity: VisualDensity.compact,
                    onPressed: () => setState(() {
                      regionOpen = true;
                      selectedKey = null;
                      selectedCluster = null;
                      selectedPlaceId = null;
                      level = MapSheetLevel.summary;
                    }),
                    onDeleted: _clearRegion,
                    deleteButtonTooltipMessage: 'Bỏ vùng',
                  ),
                ],
              ),
            ),
          Wrap(
            spacing: 12,
            runSpacing: 2,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              Text.rich(
                key: const ValueKey('map-pinned-total'),
                TextSpan(
                  children: [
                    TextSpan(text: region != null ? 'Trong vùng ' : 'Đã ghim '),
                    TextSpan(
                      text: _m(f, m.pinnedTotal),
                      style: const TextStyle(fontWeight: FontWeight.w800),
                    ),
                    TextSpan(text: ' · ${m.pinnedCount} khoản'),
                  ],
                ),
                style: const TextStyle(fontSize: 13),
              ),
              if (ana != null && ana.noCoord.count > 0)
                InkWell(
                  key: const ValueKey('map-region-nocoord'),
                  borderRadius: BorderRadius.circular(8),
                  onTap: () => showTxnIdsSheet(context, ref, title: 'Chưa có toạ độ (không xác định vùng)', ids: ana.noCoord.ids, hide: hide),
                  child: Padding(
                    padding: const EdgeInsets.symmetric(vertical: 2),
                    child: Text(
                      'Chưa có toạ độ ${_m(f, ana.noCoord.total)} · ${ana.noCoord.count} khoản ›',
                      style: TextStyle(fontSize: 13, color: scheme.primary, fontWeight: FontWeight.w600),
                    ),
                  ),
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
          if (m.partial && region == null) Text('Chỉ một phần chi tiêu có toạ độ — phần còn lại nằm ở "Chưa ghim".', style: muted),
          if (!m.coverage.complete) Text('${m.coverage.missing} khoản thiếu tỷ giá chưa được tính.', style: muted.copyWith(color: AppColors.warning)),
          Align(
            alignment: Alignment.centerLeft,
            child: InkWell(
              key: const ValueKey('map-change'),
              borderRadius: BorderRadius.circular(8),
              onTap: () => _openChange(e, f),
              child: Padding(
                padding: const EdgeInsets.symmetric(vertical: 2),
                child: Text('Vì sao thay đổi so với kỳ trước? ›', style: TextStyle(fontSize: 12.5, color: scheme.primary)),
              ),
            ),
          ),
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
  Widget _mapView(ReportEngine e, SpendMapModel m, Finance f, bool tilesWanted, SpendMapMode mode, ReplayModel? replay) {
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
            onTap: (_, p) {
              // Chế độ vẽ: chạm chỉ thêm / dời đỉnh — không mở ghim hay thêm giao dịch.
              if (drawing != null) {
                _drawTap(p);
                return;
              }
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
              if (drawing != null || replay != null) return;
              Haptic.mediumImpact();
              _pointMenu(p);
            },
          ),
          overlays: [
            if (drawing != null)
              Positioned(top: 8, left: 8, right: 8, child: _drawToolbar())
            else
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
            if (drawing == null)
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
            if (region != null && drawing == null) _regionLayer(region!, scheme),
            if (replay != null)
              ..._replayLayers(replay, scheme)
            else ...[
              if (mode == SpendMapMode.heat) HeatLayer(points: heatPoints(m.pins), color: AppColors.expense),
              if (mode == SpendMapMode.pins && (showEvents || showWeather)) _extraLayer(),
              if (mode == SpendMapMode.pins && showPlaces)
                MarkerLayer(
                  markers: [
                    for (final p in places)
                      if (p.hasCoord && p.lat!.abs() <= mercatorMaxLat)
                        Marker(
                          key: ValueKey('fav:${p.id}'),
                          point: LatLng(p.lat!, p.lng!),
                          width: 36,
                          height: 36,
                          child: IgnorePointer(ignoring: drawing != null, child: _placePin(p)),
                        ),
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
                        // Đang vẽ vùng: ghim không nhận chạm (chạm là thêm đỉnh, không mở / thêm giao dịch).
                        child: IgnorePointer(
                          ignoring: drawing != null,
                          child: c.single ? _pin(c.groups.first, f, m, looks[c.groups.first.key]) : _clusterPin(c, f),
                        ),
                      ),
                  ],
                ),
            ],
            if (drawing != null) ..._drawLayers(scheme),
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

  /// Lớp cá nhân V6: chỉ đọc dữ liệu trên máy (không gọi mạng, không định vị). Không có số tiền → không cần ẩn khi ẩn số tiền.
  Widget _extraLayer() {
    final store = ref.read(storeProvider);
    final scheme = Theme.of(context).colorScheme;
    final events = showEvents ? upcomingEventPointsOf(store, owner, DateTime.now()) : const <MapEventPoint>[];
    final spot = showWeather ? weatherSpotOf(WeatherPrefs.load(store, owner.isEmpty ? null : owner)) : null;
    Widget dot(IconData icon, Color color, String label, VoidCallback onTap) => Semantics(
      button: true,
      label: label,
      excludeSemantics: true,
      child: IgnorePointer(
        ignoring: drawing != null,
        child: Pressable(
          onTap: onTap,
          child: Container(
            decoration: BoxDecoration(
              color: color,
              shape: BoxShape.circle,
              border: Border.all(color: Colors.white, width: 2),
              boxShadow: const [BoxShadow(color: Color(0x40000000), blurRadius: 4, offset: Offset(0, 1))],
            ),
            child: Icon(icon, color: Colors.white, size: 18),
          ),
        ),
      ),
    );
    return MarkerLayer(
      markers: [
        for (final e in events)
          if (e.lat.abs() <= mercatorMaxLat)
            Marker(
              key: ValueKey('evt:${e.id}'),
              point: LatLng(e.lat, e.lng),
              width: 34,
              height: 34,
              child: dot(
                Icons.event_rounded,
                scheme.tertiary,
                'Lịch trình: ${e.title}, ${Fmt.dateTime(e.startAt)}',
                () => showToast(context, '${e.title} · ${Fmt.dateTime(e.startAt)}${e.location == null ? '' : ' · ${e.location}'}'),
              ),
            ),
        if (spot != null)
          Marker(
            key: const ValueKey('weather-spot'),
            point: LatLng(spot.lat, spot.lng),
            width: 34,
            height: 34,
            child: dot(
              Icons.wb_cloudy_rounded,
              scheme.secondary,
              'Điểm thời tiết: ${spot.name}',
              () => showToast(context, 'Điểm thời tiết đã chọn: ${spot.name} (trung tâm hành chính)'),
            ),
          ),
      ],
    );
  }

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
            ListTile(
              key: const ValueKey('lp-region'),
              leading: const Icon(Icons.radar_rounded),
              title: const Text('Phân tích quanh điểm này'),
              subtitle: const Text('Bán kính 500 m / 1 km / 5 km'),
              onTap: () async {
                Navigator.of(ctx).pop();
                final r = await showRadiusPicker(context);
                if (r == null || !mounted) return;
                _applyRegion(MapRegion.circle(lat: p.latitude, lng: p.longitude, radiusM: r), fit: true);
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
  Widget _listView(SpendMapModel m, Finance f, RegionAnalysis? ana) {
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
        // Có vùng: khoản không có toạ độ không thuộc vùng nào — mục riêng, không phân bổ theo phỏng đoán.
        if (ana != null && ana.noCoord.count > 0) ...[
          header('Chưa có toạ độ (không xác định vùng)', sub: 'Không tính vào vùng; mở từng khoản để chọn điểm.'),
          ListTile(
            key: const ValueKey('row:region-nocoord'),
            dense: true,
            leading: const Icon(Icons.location_off_rounded),
            title: Text('${ana.noCoord.count} khoản'),
            trailing: Text(_m(f, ana.noCoord.total), style: const TextStyle(fontWeight: FontWeight.w700)),
            onTap: () => showTxnIdsSheet(context, ref, title: 'Chưa có toạ độ (không xác định vùng)', ids: ana.noCoord.ids, hide: hide),
          ),
        ],
      ],
    );
  }

  // ── Chi tiết ──
  void _setLevel(MapSheetLevel l) {
    Haptic.selectionClick();
    setState(() => level = l);
  }

  /// Đóng bảng đang hiện: bảng ghim / cụm / nơi quen trước (bảng vùng hiện lại nếu đang mở), rồi tới bảng vùng (vùng vẫn áp dụng).
  void _closePanel() => setState(() {
    if (selectedKey == null && selectedCluster == null && selectedPlaceId == null) regionOpen = false;
    selectedKey = null;
    selectedCluster = null;
    selectedPlaceId = null;
  });

  /// Bảng dưới ba mức: thu gọn (chỉ tiêu đề) · tóm tắt ([summary]) · danh sách ([summary] + [more]).
  /// Kéo tay nắm lên / xuống, hoặc chạm tay nắm / nút để đổi mức (có nhãn trợ năng). Giảm chuyển động → đổi ngay.
  bool _panelOpen(Object? selected, Object? place, RegionAnalysis? ana) =>
      !replayOn && drawing == null && (selected != null || selectedCluster != null || place != null || (regionOpen && ana != null));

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
          // Lưu / xem nơi quen + phân tích quanh đây chung một hàng (không đẩy danh sách khoản xuống).
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 4),
            child: Wrap(
              children: [
                if (fav != null)
                  TextButton.icon(
                    onPressed: () => _select(place: fav.id),
                    icon: const Icon(Icons.bookmark_rounded, size: 18),
                    label: const Text('Xem nơi quen'),
                  )
                else
                  TextButton.icon(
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
                if (g.hasCoord)
                  IconButton(
                    key: const ValueKey('detail-region'),
                    tooltip: 'Phân tích quanh đây',
                    onPressed: () async {
                      final r = await showRadiusPicker(context);
                      if (r == null || !mounted) return;
                      _applyRegion(MapRegion.circle(name: 'Quanh ${g.label}', lat: g.lat!, lng: g.lng!, radiusM: r), fit: true);
                    },
                    icon: const Icon(Icons.radar_rounded, size: 20),
                  ),
              ],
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

  // ───────────────────────────── Map V3: vùng ─────────────────────────────

  /// Phân tích vùng — tính lại chỉ khi bộ lọc / hình vùng / dữ liệu đổi (không theo khung hình).
  RegionAnalysis? _analysisFor(ReportEngine e) {
    final r = region;
    if (r == null) return null;
    final k = '$owner|${q.key}|${r.shapeKey}|${e.f.store.versionKey(ReportEngine.tables)}';
    if (k != _anaKey) {
      _anaKey = k;
      _ana = analyzeRegion(e, q, r);
    }
    return _ana;
  }

  ReplayModel _replayFor(ReportEngine e) {
    final k = '$owner|${q.key}|${region?.shapeKey}|${replayUnit.name}|${e.f.store.versionKey(ReportEngine.tables)}';
    if (k != _replayKey || _replay == null) {
      final changedShape = _replay == null || _replay!.unit != replayUnit;
      _replayKey = k;
      _replay = ReplayModel.build(e, q, region: region, unit: replayUnit);
      if (changedShape || replayStep >= _replay!.steps) replayStep = _replay!.lastActiveStep;
    }
    return _replay!;
  }

  void _startReplay(ReportEngine e) {
    Haptic.selectionClick();
    setState(() {
      replayOn = true;
      _replay = null;
      _replayKey = null;
      selectedKey = null;
      selectedCluster = null;
      selectedPlaceId = null;
      regionOpen = false;
      if (mode == SpendMapMode.list) mode = SpendMapMode.pins;
    });
  }

  bool get _regionSaved => region != null && savedRegions.any((r) => r.id == region!.id);

  void _applyRegion(MapRegion r, {bool fit = false}) {
    Haptic.selectionClick();
    setState(() {
      region = r;
      regionOpen = true;
      level = MapSheetLevel.summary;
      selectedKey = null;
      selectedCluster = null;
      selectedPlaceId = null;
      _anaKey = null;
      _replayKey = null;
    });
    if (fit && _mapReady) {
      final b = r.box;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted || !_mapReady) return;
        ctrl.fitCamera(
          CameraFit.bounds(
            bounds: LatLngBounds(LatLng(b.south, b.west), LatLng(b.north, b.east)),
            padding: const EdgeInsets.fromLTRB(32, 64, 32, 32),
            maxZoom: 17,
          ),
        );
        _onZoom(ctrl.camera.zoom);
      });
    }
  }

  void _clearRegion() => setState(() {
    region = null;
    regionOpen = false;
    _ana = null;
    _anaKey = null;
    _replayKey = null;
  });

  Future<void> _chooseRegion() async {
    final pick = await showRegionChooser(context, ref, saved: savedRegions, canUseMap: _mapReady);
    if (pick == null || !mounted) return;
    switch (pick) {
      case PickViewport() when _mapReady:
        final b = ctrl.camera.visibleBounds;
        _applyRegion(MapRegion.viewport(south: b.south, west: b.west, north: b.north, east: b.east));
      case PickRadius(:final meters) when _mapReady:
        final c = ctrl.camera.center;
        _applyRegion(MapRegion.circle(name: 'Quanh tâm bản đồ ${radiusLabel(meters)}', lat: c.latitude, lng: c.longitude, radiusM: meters), fit: true);
      case PickDraw():
        _startDrawing();
      case PickSaved(:final region):
        _applyRegion(region, fit: true);
      default:
        break;
    }
  }

  void _startDrawing({MapRegion? edit}) {
    Haptic.selectionClick();
    setState(() {
      drawing = edit == null ? <GeoPt>[] : [...edit.points];
      _editing = edit;
      _drawUndo.clear();
      _moveVertex = null;
      selectedKey = null;
      selectedCluster = null;
      selectedPlaceId = null;
      replayOn = false;
      if (mode != SpendMapMode.pins) mode = SpendMapMode.pins;
    });
  }

  void _drawTap(LatLng p) {
    final pts = drawing!;
    final pt = (lat: p.latitude, lng: p.longitude);
    setState(() {
      _drawUndo.add([...pts]);
      if (_moveVertex != null && _moveVertex! < pts.length) {
        drawing = [...pts]..[_moveVertex!] = pt;
        _moveVertex = null;
      } else {
        drawing = [...pts, pt];
      }
    });
  }

  void _drawUndoLast() {
    if (_drawUndo.isEmpty) return;
    setState(() {
      drawing = _drawUndo.removeLast();
      _moveVertex = null;
    });
  }

  void _drawCancel() => setState(() {
    drawing = null;
    _editing = null;
    _drawUndo.clear();
    _moveVertex = null;
  });

  void _drawClose() {
    final pts = drawing!;
    final problem = polygonProblem(pts);
    if (problem != null) {
      // Từ chối hình tự cắt / chưa đủ điểm: giữ chế độ vẽ để người dùng hoàn tác / dời đỉnh.
      Haptic.heavyImpact();
      showToast(context, problem == 'Vùng tự cắt nhau' ? 'Vùng tự cắt nhau — hoàn tác hoặc dời đỉnh rồi đóng lại' : problem, error: true);
      return;
    }
    final edit = _editing;
    var r = MapRegion.polygon(id: edit?.id, name: edit?.name ?? 'Vùng tự vẽ', points: pts);
    final wasSaved = edit != null && savedRegions.any((x) => x.id == edit.id);
    if (wasSaved) {
      r = regionsRepoOf(ref).save(r);
      savedRegions = regionsRepoOf(ref).all();
      showToast(context, 'Đã cập nhật vùng "${r.name}"');
    }
    setState(() {
      drawing = null;
      _editing = null;
      _drawUndo.clear();
      _moveVertex = null;
    });
    _applyRegion(r);
  }

  Widget _drawToolbar() {
    final scheme = Theme.of(context).colorScheme;
    final n = drawing!.length;
    return Material(
      key: const ValueKey('draw-toolbar'),
      color: scheme.surface.withValues(alpha: 0.96),
      elevation: 3,
      borderRadius: BorderRadius.circular(16),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(12, 6, 6, 4),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
              _moveVertex != null
                  ? 'Chạm bản đồ để dời điểm ${_moveVertex! + 1}'
                  : n < 3
                  ? 'Chạm bản đồ để thêm điểm ($n/3+). Chạm một điểm để dời.'
                  : '$n điểm — chạm thêm, hoặc "Đóng vùng"',
              style: const TextStyle(fontSize: 12.5, fontWeight: FontWeight.w600),
            ),
            Wrap(
              alignment: WrapAlignment.end,
              spacing: 2,
              children: [
                TextButton.icon(
                  key: const ValueKey('draw-undo'),
                  onPressed: _drawUndo.isEmpty ? null : _drawUndoLast,
                  icon: const Icon(Icons.undo_rounded, size: 18),
                  label: const Text('Hoàn tác'),
                ),
                TextButton(key: const ValueKey('draw-cancel'), onPressed: _drawCancel, child: const Text('Huỷ')),
                FilledButton(key: const ValueKey('draw-close'), onPressed: n >= 3 ? _drawClose : null, child: const Text('Đóng vùng')),
              ],
            ),
          ],
        ),
      ),
    );
  }

  List<Widget> _drawLayers(ColorScheme scheme) {
    final pts = [for (final p in drawing!) LatLng(p.lat, p.lng)];
    return [
      if (pts.length >= 2)
        PolylineLayer(
          polylines: [
            Polyline(points: [...pts, if (pts.length >= 3) pts.first], color: scheme.primary, strokeWidth: 3),
          ],
        ),
      MarkerLayer(
        markers: [
          for (final (i, p) in pts.indexed)
            Marker(
              key: ValueKey('draw-pt:$i'),
              point: p,
              width: 28,
              height: 28,
              child: Semantics(
                button: true,
                label: 'Điểm ${i + 1} của vùng, chạm để dời',
                excludeSemantics: true,
                child: GestureDetector(
                  onTap: () => setState(() => _moveVertex = _moveVertex == i ? null : i),
                  child: Container(
                    decoration: BoxDecoration(
                      color: _moveVertex == i ? scheme.tertiary : scheme.primary,
                      shape: BoxShape.circle,
                      border: Border.all(color: Colors.white, width: 2),
                    ),
                    alignment: Alignment.center,
                    child: Text(
                      '${i + 1}',
                      style: const TextStyle(color: Colors.white, fontSize: 11, fontWeight: FontWeight.w800),
                    ),
                  ),
                ),
              ),
            ),
        ],
      ),
    ];
  }

  /// Hình vùng đang áp dụng (vẽ trên máy, không gửi đi đâu).
  Widget _regionLayer(MapRegion r, ColorScheme scheme) {
    final fill = scheme.primary.withValues(alpha: 0.10);
    if (r.kind == RegionKind.circle) {
      return CircleLayer(
        circles: [
          CircleMarker(
            point: LatLng(r.center!.lat, r.center!.lng),
            radius: r.radiusM.toDouble(),
            useRadiusInMeter: true,
            color: fill,
            borderColor: scheme.primary,
            borderStrokeWidth: 2,
          ),
        ],
      );
    }
    final pts = r.kind == RegionKind.polygon
        ? [for (final p in r.points) LatLng(p.lat, p.lng)]
        : [
            LatLng(r.bounds!.south, r.bounds!.west),
            LatLng(r.bounds!.south, r.bounds!.east),
            LatLng(r.bounds!.north, r.bounds!.east),
            LatLng(r.bounds!.north, r.bounds!.west),
          ];
    return PolygonLayer(
      polygons: [Polygon(points: pts, color: fill, borderColor: scheme.primary, borderStrokeWidth: 2)],
    );
  }

  /// Phát lại: chỉ các điểm đã tới bước hiện tại (không gom cụm lại); nét đứt tuỳ chọn "Thứ tự ghi nhận".
  List<Widget> _replayLayers(ReplayModel m, ColorScheme scheme) {
    final pts = m.visibleThrough(replayStep);
    final ll = [for (final p in pts) LatLng(p.lat!, p.lng!)];
    return [
      if (replayLine && ll.length >= 2)
        PolylineLayer(
          polylines: [
            Polyline(
              points: ll,
              color: scheme.tertiary,
              strokeWidth: 2.5,
              pattern: StrokePattern.dashed(segments: const [8, 6]),
            ),
          ],
        ),
      CircleLayer(
        circles: [
          for (final (i, p) in ll.indexed)
            CircleMarker(
              point: p,
              radius: i == ll.length - 1 ? 9 : 6,
              color: (i == ll.length - 1 ? scheme.tertiary : AppColors.expense).withValues(alpha: 0.85),
              borderColor: Colors.white,
              borderStrokeWidth: 1.5,
            ),
        ],
      ),
    ];
  }

  void _openChange(ReportEngine e, Finance f) {
    final x = explainChange(e, q, region: region);
    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      sheetAnimationStyle: kSheetAnim,
      builder: (ctx) => SafeArea(
        child: SingleChildScrollView(
          key: const ValueKey('change-sheet'),
          padding: const EdgeInsets.fromLTRB(8, 0, 8, 16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(8, 0, 8, 4),
                child: Text(
                  region == null ? 'Chi tiêu theo bộ lọc hiện tại' : 'Vùng: ${region!.name}',
                  style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w800),
                ),
              ),
              if (x == null)
                const Padding(padding: EdgeInsets.all(8), child: Text('Kỳ này chưa bắt đầu — chưa có gì để so sánh.'))
              else
                ChangeExplanationView(
                  x: x,
                  f: f,
                  hide: hide,
                  onOpen: (ids) => showTxnIdsSheet(ctx, ref, title: 'Kỳ này', ids: ids, hide: hide),
                ),
            ],
          ),
        ),
      ),
    );
  }

  Future<void> _saveRegion() async {
    final r = region;
    if (r == null) return;
    final name = await showRegionNameDialog(context, initial: _regionSaved ? r.name : null);
    if (name == null || !mounted) return;
    try {
      final saved = regionsRepoOf(ref).save(r.copyWith(name: name));
      setState(() {
        savedRegions = regionsRepoOf(ref).all();
        region = saved;
      });
      showToast(context, 'Đã lưu vùng "$name"');
    } on StateError catch (err) {
      showToast(context, err.message, error: true);
    }
  }

  Future<void> _deleteRegion() async {
    final r = region;
    if (r == null || !_regionSaved) return;
    if (!await confirm(
      context,
      'Xoá vùng "${r.name}"?',
      message: 'Ngân sách vùng (nếu có) cũng bị xoá. Giao dịch không bị đụng tới.',
      ok: 'Xoá',
      danger: true,
    )) {
      return;
    }
    if (!mounted) return;
    regionsRepoOf(ref).remove(r.id);
    regionBudgetsOf(ref).removeForRegion(r.id);
    setState(() => savedRegions = regionsRepoOf(ref).all());
    _clearRegion();
  }

  Widget _regionPanel(ReportEngine e, RegionAnalysis a, Finance f, double boxHeight) {
    final scheme = Theme.of(context).colorScheme;
    final r = a.region;
    final saved = _regionSaved;
    final budget = saved ? regionBudgetsOf(ref).forRegion(r.id) : null;
    final budgetSt = budget == null ? null : RegionBudgetsRepo.status(f, budget, r, DateTime.now());
    final x = explainChange(e, q, region: r);
    final others = savedRegions.where((o) => o.id != r.id).toList();
    final items = _txnsOf(e, a.inside.ids);
    return _panelFrame(
      key: const ValueKey('map-region'),
      boxHeight: boxHeight,
      header: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(Icons.radar_rounded, size: 18, color: scheme.primary),
              const SizedBox(width: 6),
              Expanded(
                child: Text(
                  r.name,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 16),
                ),
              ),
            ],
          ),
          Text(
            '${r.shapeLabel} · ${saved ? 'đã lưu trên máy' : 'chưa lưu'} · ${_m(f, a.inside.total)} · ${a.inside.count} khoản',
            style: TextStyle(fontSize: 12.5, color: scheme.onSurfaceVariant),
          ),
        ],
      ),
      summary: [
        RegionStatsView(
          a: a,
          f: f,
          hide: hide,
          onNoCoord: () => showTxnIdsSheet(context, ref, title: 'Chưa có toạ độ (không xác định vùng)', ids: a.noCoord.ids, hide: hide),
        ),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 4),
          child: Wrap(
            spacing: 2,
            children: [
              TextButton.icon(
                key: const ValueKey('region-save'),
                onPressed: _saveRegion,
                icon: Icon(saved ? Icons.drive_file_rename_outline_rounded : Icons.bookmark_add_outlined, size: 18),
                label: Text(saved ? 'Đổi tên' : 'Lưu vùng'),
              ),
              if (saved)
                TextButton.icon(
                  key: const ValueKey('region-budget-edit'),
                  onPressed: () async {
                    if (await showRegionBudgetEditor(context, ref, r) && mounted) setState(() {});
                  },
                  icon: const Icon(Icons.savings_outlined, size: 18),
                  label: Text(budget == null ? 'Đặt ngân sách' : 'Sửa ngân sách'),
                ),
              if (others.isNotEmpty)
                TextButton.icon(
                  key: const ValueKey('region-compare-btn'),
                  onPressed: () => showRegionCompare(context, ref, e: e, q: q, a: r, others: others, hide: hide),
                  icon: const Icon(Icons.compare_arrows_rounded, size: 18),
                  label: const Text('Đối chiếu'),
                ),
              if (r.kind == RegionKind.polygon)
                TextButton.icon(
                  key: const ValueKey('region-edit'),
                  onPressed: () => _startDrawing(edit: r),
                  icon: const Icon(Icons.edit_location_alt_outlined, size: 18),
                  label: const Text('Sửa hình'),
                ),
              if (saved)
                TextButton.icon(
                  key: const ValueKey('region-delete'),
                  onPressed: _deleteRegion,
                  icon: const Icon(Icons.delete_outline_rounded, size: 18),
                  label: const Text('Xoá vùng'),
                ),
            ],
          ),
        ),
        if (!saved)
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 8),
            child: Text('Lưu vùng để đặt ngân sách. ${regionsScope(ref)}', style: TextStyle(fontSize: 11.5, color: scheme.onSurfaceVariant)),
          ),
        if (budgetSt != null)
          RegionBudgetTile(
            st: budgetSt,
            f: f,
            hide: hide,
            onTap: () async {
              if (await showRegionBudgetEditor(context, ref, r) && mounted) setState(() {});
            },
          ),
        if (x != null)
          ChangeExplanationView(
            x: x,
            f: f,
            hide: hide,
            onOpen: (ids) => showTxnIdsSheet(context, ref, title: 'Kỳ này trong "${r.name}"', ids: ids, hide: hide),
          ),
        if (level == MapSheetLevel.summary)
          Align(
            alignment: Alignment.centerLeft,
            child: TextButton(
              key: const ValueKey('region-more'),
              onPressed: () => _setLevel(MapSheetLevel.list),
              child: const Text('Khung giờ, nơi thường chi, chứng từ'),
            ),
          ),
      ],
      more: [
        HourChart(a: a, hide: hide),
        if (a.places.isNotEmpty)
          const Padding(
            padding: EdgeInsets.fromLTRB(8, 8, 8, 0),
            child: Text('Nơi thường chi', style: TextStyle(fontWeight: FontWeight.w700, fontSize: 13)),
          ),
        for (final g in a.places)
          ListTile(
            key: ValueKey('region-place:${g.key}'),
            dense: true,
            leading: Icon(g.hasCoord ? Icons.place_rounded : Icons.label_outline_rounded),
            title: Text(g.label, maxLines: 1, overflow: TextOverflow.ellipsis),
            subtitle: Text('${g.count} lần'),
            trailing: Text(_m(f, g.total), style: const TextStyle(fontWeight: FontWeight.w700)),
            onTap: () => _select(key: g.key),
          ),
        Padding(
          padding: const EdgeInsets.fromLTRB(8, 8, 8, 0),
          child: Text('Chứng từ trong vùng (${items.length})', style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 13)),
        ),
        for (final (i, t) in items.take(200).indexed) _txRow(t, i),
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
