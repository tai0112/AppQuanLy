// Map V4 — chuyến đi, album riêng, ngân sách ngày, phát lại hành trình. Mở từ "Bản đồ chi tiêu" → ⋮ → "Chuyến đi" (không thêm
// menu cấp cao). Số liệu lấy từ lớp dữ liệu thuần (data/map/trips.dart): chỉ LIÊN KẾT ID giao dịch, không tạo / sao chép / xoá
// giao dịch. Ẩn số tiền (cài đặt chung) che tiền, ảnh và tên nơi nhạy cảm. Không gọi GPS, không gửi gì tới dịch vụ bản đồ.
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';
import 'package:latlong2/latlong.dart' show LatLng;

import '../../core/format.dart';
import '../../core/icons.dart';
import '../../core/motion.dart';
import '../../core/theme.dart';
import '../../core/ui.dart';
import '../../data/local_store.dart' show E, LocalStore, newId;
import '../../data/logic.dart';
import '../../data/map/favorite_places.dart';
import '../../data/map/map_tiles.dart';
import '../../data/map/replay.dart';
import '../../data/map/trips.dart';
import '../../data/models.dart';
import '../../providers.dart';
import '../common.dart' show StoredImage;
import '../date_range_sheet.dart';
import '../registry.dart';
import '../transactions.dart';
import 'favorite_places_ui.dart';
import 'map_base.dart';
import 'region_ui.dart';
import 'replay_ui.dart';
import 'trip_card_ui.dart';
import 'vietnam_map_ui.dart';

TripsRepo tripsRepoOf(WidgetRef ref) => TripsRepo(ref.read(storeProvider), ref.read(sessionProvider).userId);

/// Phạm vi lưu (hiện cho người dùng).
String tripsScope(String? uid) =>
    (uid ?? '').isEmpty ? 'Hồ sơ khách: chuyến đi chỉ lưu trên máy này, không tự chép sang tài khoản khi đăng nhập.' : 'Đồng bộ theo tài khoản giữa các máy.';

const tripsNote = 'Chuyến đi chỉ gom các khoản chi đã có (liên kết), không tạo khoản mới. Gỡ hay xoá chuyến đi không xoá giao dịch.';

String tripMoney(Finance f, double v, String cur, bool hide) => hide ? '••••••' : f.money(v, cur);

String _range(Trip t) => '${Fmt.date(t.start)} – ${Fmt.date(t.end)} · ${t.days} ngày';

/// Nhãn tên nơi (che tên nhạy cảm khi ẩn tiền / riêng tư).
String _placeName(String label, {required bool sensitive, required bool hide}) => hide && sensitive ? 'Nơi riêng tư' : label;

/// Danh sách chuyến đi.
class TripsPage extends ConsumerStatefulWidget {
  const TripsPage({super.key, this.hide});
  final bool? hide;

  @override
  ConsumerState<TripsPage> createState() => _TripsPageState();
}

class _TripsPageState extends ConsumerState<TripsPage> {
  late bool hide = widget.hide ?? HomeLayout.of(ref.read(storeProvider)).hideMoney;

  /// Hồ sơ khách lưu ở meta (không đổi phiên bản bảng) → tự dựng lại sau khi sửa.
  int _rev = 0;

  Future<void> _create() async {
    final t = await showTripEditor(context, ref);
    if (t == null || !mounted) return;
    setState(() => _rev++);
    await showTripSuggestions(context, ref, t.id, hide: hide, initial: true);
    if (!mounted) return;
    setState(() => _rev++);
    await Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => TripDetailPage(tripId: t.id, hide: hide),
      ),
    );
    if (mounted) setState(() => _rev++);
  }

  @override
  Widget build(BuildContext context) {
    final f = ref.watch(financeProvider);
    final store = ref.watchTables(const [E.trips]);
    final uid = ref.watch(sessionProvider.select((s) => s.userId));
    final repo = TripsRepo(store, uid);
    final trips = repo.all();
    final conflicts = repo.conflicts();
    final scheme = Theme.of(context).colorScheme;
    return Scaffold(
      appBar: AppBar(
        title: const Text('Chuyến đi'),
        actions: [
          IconButton(
            tooltip: hide ? 'Hiện số tiền' : 'Ẩn số tiền',
            onPressed: () {
              HomeLayout.of(store).copyWith(hideMoney: !hide).save(store);
              setState(() => hide = !hide);
            },
            icon: Icon(hide ? Icons.visibility_off_rounded : Icons.visibility_rounded),
          ),
          IconButton(
            key: const ValueKey('trips-vnmap'),
            tooltip: 'Bản đồ Việt Nam',
            onPressed: () => Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => VietnamMapPage(hide: hide))),
            icon: const Icon(Icons.map_rounded),
          ),
        ],
      ),
      floatingActionButton: FloatingActionButton.extended(
        key: const ValueKey('trip-new'),
        onPressed: _create,
        icon: const Icon(Icons.add_rounded),
        label: const Text('Chuyến đi mới'),
      ),
      body: ListView(
        key: ValueKey('trips-list:$_rev'),
        padding: const EdgeInsets.fromLTRB(12, 4, 12, 96),
        children: [
          Text('${tripsScope(uid)} $tripsNote', style: TextStyle(fontSize: 12, color: scheme.onSurfaceVariant)),
          if (conflicts.isNotEmpty)
            Card(
              key: const ValueKey('trip-conflicts'),
              color: scheme.tertiaryContainer,
              child: ListTile(
                leading: const Icon(Icons.sync_problem_rounded),
                title: Text('Đã lấy bản mới hơn từ máy khác cho: ${conflicts.toSet().join(', ')}'),
                trailing: TextButton(
                  onPressed: () => setState(() {
                    repo.clearConflicts();
                    _rev++;
                  }),
                  child: const Text('Đã hiểu'),
                ),
              ),
            ),
          if (trips.isEmpty)
            const Padding(
              padding: EdgeInsets.only(top: 24),
              child: EmptyState(
                icon: Icons.luggage_rounded,
                title: 'Chưa có chuyến đi',
                subtitle: 'Tạo chuyến đi để gom các khoản chi đã ghi trong những ngày đi chơi, kể cả vé đặt trước.',
              ),
            ),
          for (final (i, t) in trips.indexed)
            _TripTile(
              key: ValueKey('trip:${t.id}'),
              trip: t,
              s: summarizeTrip(f, t),
              f: f,
              hide: hide,
              onTap: () async {
                await Navigator.of(context).push(
                  MaterialPageRoute<void>(
                    builder: (_) => TripDetailPage(tripId: t.id, hide: hide),
                  ),
                );
                if (mounted) setState(() => _rev++);
              },
            ).stagger(i),
        ],
      ),
    );
  }
}

class _TripTile extends StatelessWidget {
  const _TripTile({super.key, required this.trip, required this.s, required this.f, required this.hide, required this.onTap});
  final Trip trip;
  final TripSummary s;
  final Finance f;
  final bool hide;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final ratio = s.budgetRatio;
    return Padding(
      padding: const EdgeInsets.only(top: 10),
      child: AppCard(
        onTap: onTap,
        padding: const EdgeInsets.fromLTRB(14, 12, 14, 12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Icon(Icons.luggage_rounded, color: scheme.primary),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    trip.name,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 16),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 4),
            Text(_range(trip), style: TextStyle(color: scheme.onSurfaceVariant, fontSize: 13)),
            const SizedBox(height: 4),
            Text(
              '${tripMoney(f, s.total, trip.currencyCode, hide)} · ${s.txns.length} khoản · ${s.places} địa điểm có giao dịch',
              style: const TextStyle(fontWeight: FontWeight.w700),
            ),
            if (ratio != null) ...[
              const SizedBox(height: 6),
              _Bar(
                ratio: ratio,
                label: hide ? 'Ngân sách: ${(ratio * 100).round()}%' : 'Ngân sách ${f.money(trip.budget!, trip.currencyCode)} · ${(ratio * 100).round()}%',
              ),
            ],
          ],
        ),
      ),
    );
  }
}

/// Thanh tiến độ ngân sách (xanh → vàng ≥ 80% → đỏ ≥ 100%). Đổi giá trị có chuyển động ngắn (tôn trọng giảm chuyển động).
class _Bar extends StatelessWidget {
  const _Bar({required this.ratio, required this.label});
  final double ratio;
  final String label;

  @override
  Widget build(BuildContext context) {
    final color = ratio >= 1
        ? AppColors.expense
        : ratio >= 0.8
        ? AppColors.warning
        : AppColors.income;
    return Semantics(
      label: label,
      excludeSemantics: true,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          TweenAnimationBuilder<double>(
            tween: Tween(end: ratio.clamp(0, 1).toDouble()),
            duration: Motion.d(context, const Duration(milliseconds: 400)),
            curve: Curves.easeOutCubic,
            builder: (_, v, _) => ClipRRect(
              borderRadius: BorderRadius.circular(6),
              child: LinearProgressIndicator(value: v, minHeight: 7, color: color, backgroundColor: color.withValues(alpha: 0.18)),
            ),
          ),
          const SizedBox(height: 2),
          Text(label, style: const TextStyle(fontSize: 12)),
        ],
      ),
    );
  }
}

// ───────────────────────────── Tạo / sửa ─────────────────────────────

/// Tạo (trip == null) hoặc sửa chuyến đi. Trả về bản đã lưu, null khi huỷ.
Future<Trip?> showTripEditor(BuildContext context, WidgetRef ref, {Trip? trip}) => showModalBottomSheet<Trip>(
  context: context,
  isScrollControlled: true,
  showDragHandle: true,
  useSafeArea: true,
  sheetAnimationStyle: kSheetAnim,
  builder: (_) => _TripEditor(trip: trip),
);

class _TripEditor extends ConsumerStatefulWidget {
  const _TripEditor({this.trip});
  final Trip? trip;

  @override
  ConsumerState<_TripEditor> createState() => _TripEditorState();
}

class _TripEditorState extends ConsumerState<_TripEditor> {
  late final name = TextEditingController(text: widget.trip?.name ?? '');
  late final budget = TextEditingController(text: widget.trip?.budget == null ? '' : _plain(widget.trip!.budget!));
  late final daily = TextEditingController(text: widget.trip?.dailyBudget == null ? '' : _plain(widget.trip!.dailyBudget!));
  late DateTimeRange range = widget.trip == null
      ? DateTimeRange(start: dateOnly(DateTime.now()).subtract(const Duration(days: 2)), end: dateOnly(DateTime.now()))
      : DateTimeRange(start: widget.trip!.start, end: widget.trip!.end);
  late String currency = widget.trip?.currencyCode ?? ref.read(financeProvider).baseCurrency;
  late String? regionId = widget.trip?.region?.id;
  String? error;

  @override
  void dispose() {
    name.dispose();
    budget.dispose();
    daily.dispose();
    super.dispose();
  }

  static String _plain(double v) => NumberFormat.decimalPattern('vi_VN').format(v);

  double? _amount(TextEditingController c) {
    final t = c.text.trim();
    if (t.isEmpty) return null;
    final v = parseAmount(t);
    return v.isFinite && v > 0 ? v : double.nan;
  }

  void _save() {
    final n = name.text.trim();
    final b = _amount(budget), d = _amount(daily);
    final days = range.end.difference(range.start).inDays + 1;
    final problem = n.isEmpty
        ? 'Nhập tên chuyến đi'
        : days > Trip.maxDays
        ? 'Chuyến đi tối đa ${Trip.maxDays} ngày'
        : (b?.isNaN ?? false) || (d?.isNaN ?? false)
        ? 'Ngân sách phải lớn hơn 0'
        : null;
    if (problem != null) {
      setState(() => error = problem);
      return;
    }
    final repo = tripsRepoOf(ref);
    final regions = regionsRepoOf(ref).all();
    final region = regionId == null ? null : (regions.where((r) => r.id == regionId).firstOrNull ?? widget.trip?.region);
    final Trip out;
    if (widget.trip == null) {
      out = repo.create(name: n, start: range.start, end: range.end, budget: b, dailyBudget: d, currencyCode: currency, region: region);
    } else {
      final cur = repo.byId(widget.trip!.id) ?? widget.trip!;
      out = repo.save(
        cur.copyWith(name: n, start: range.start, end: range.end, budget: () => b, dailyBudget: () => d, currencyCode: currency, region: () => region),
      );
    }
    Haptic.lightImpact();
    Navigator.pop(context, out);
  }

  @override
  Widget build(BuildContext context) {
    final f = ref.read(financeProvider);
    final scheme = Theme.of(context).colorScheme;
    final regions = regionsRepoOf(ref).all();
    final regionChoices = [...regions, if (widget.trip?.region != null && !regions.any((r) => r.id == widget.trip!.region!.id)) widget.trip!.region!];
    final codes = {f.baseCurrency, currency, ...f.currencies.map((c) => c.code)}.toList();
    return FormSheetBody(
      action: Row(
        children: [
          TextButton(onPressed: () => Navigator.pop(context), child: const Text('Huỷ')),
          const Spacer(),
          FilledButton(key: const ValueKey('trip-save'), onPressed: _save, child: Text(widget.trip == null ? 'Tạo chuyến đi' : 'Lưu')),
        ],
      ),
      children: [
        Text(widget.trip == null ? 'Chuyến đi mới' : 'Sửa chuyến đi', style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w800)),
        Text(tripsNote, style: TextStyle(fontSize: 12, color: scheme.onSurfaceVariant)),
        const SizedBox(height: 12),
        TextField(
          key: const ValueKey('trip-name'),
          controller: name,
          textCapitalization: TextCapitalization.sentences,
          maxLength: 150,
          decoration: const InputDecoration(labelText: 'Tên chuyến đi', hintText: 'VD: Đà Lạt cuối năm'),
        ),
        ListTile(
          key: const ValueKey('trip-range'),
          contentPadding: EdgeInsets.zero,
          leading: const Icon(Icons.date_range_rounded),
          title: Text('${Fmt.date(range.start)} – ${Fmt.date(range.end)}'),
          subtitle: Text('${range.end.difference(range.start).inDays + 1} ngày · gồm cả ngày cuối'),
          trailing: const Icon(Icons.edit_calendar_rounded),
          onTap: () async {
            final r = await showDateRangeSheet(context, ref, initial: range);
            if (r != null && mounted) setState(() => range = DateTimeRange(start: dateOnly(r.start), end: dateOnly(r.end)));
          },
        ),
        Row(
          children: [
            Expanded(
              child: TextField(
                key: const ValueKey('trip-budget'),
                controller: budget,
                keyboardType: const TextInputType.numberWithOptions(decimal: true),
                inputFormatters: [FilteringTextInputFormatter.allow(RegExp(r'[0-9.,]'))],
                decoration: const InputDecoration(labelText: 'Ngân sách cả chuyến', hintText: 'Bỏ trống = không đặt'),
              ),
            ),
            const SizedBox(width: 8),
            DropdownButton<String>(
              key: const ValueKey('trip-currency'),
              value: currency,
              items: [for (final c in codes) DropdownMenuItem(value: c, child: Text(c))],
              onChanged: (v) => setState(() => currency = v ?? currency),
            ),
          ],
        ),
        TextField(
          key: const ValueKey('trip-daily'),
          controller: daily,
          keyboardType: const TextInputType.numberWithOptions(decimal: true),
          inputFormatters: [FilteringTextInputFormatter.allow(RegExp(r'[0-9.,]'))],
          decoration: const InputDecoration(labelText: 'Ngân sách mỗi ngày', hintText: 'Bỏ trống = chia đều ngân sách cả chuyến'),
        ),
        const SizedBox(height: 8),
        if (regionChoices.isNotEmpty)
          DropdownButtonFormField<String?>(
            key: const ValueKey('trip-region'),
            initialValue: regionId,
            isExpanded: true,
            decoration: const InputDecoration(labelText: 'Gợi ý trong vùng (vùng đã lưu ở Phân tích vùng)'),
            items: [
              const DropdownMenuItem<String?>(value: null, child: Text('Không giới hạn vùng')),
              for (final r in regionChoices)
                DropdownMenuItem<String?>(
                  value: r.id,
                  child: Text(r.name, maxLines: 1, overflow: TextOverflow.ellipsis),
                ),
            ],
            onChanged: (v) => setState(() => regionId = v),
          )
        else
          Text('Có thể lưu vùng ở "Phân tích vùng" để chỉ gợi ý khoản trong vùng đó.', style: TextStyle(fontSize: 12, color: scheme.onSurfaceVariant)),
        if (error != null)
          Padding(
            padding: const EdgeInsets.only(top: 8),
            child: Text(
              error!,
              key: const ValueKey('trip-error'),
              style: const TextStyle(color: AppColors.expense),
            ),
          ),
      ],
    );
  }
}

// ───────────────────────────── Chi tiết ─────────────────────────────

class TripDetailPage extends ConsumerStatefulWidget {
  const TripDetailPage({super.key, required this.tripId, this.hide});
  final String tripId;
  final bool? hide;

  @override
  ConsumerState<TripDetailPage> createState() => _TripDetailPageState();
}

class _TripDetailPageState extends ConsumerState<TripDetailPage> {
  late bool hide = widget.hide ?? HomeLayout.of(ref.read(storeProvider)).hideMoney;
  int _rev = 0;
  String? _key;
  TripSummary? _s;
  List<AlbumDay>? _album;

  /// Ảnh đang hiện trong album — ảnh không còn (đã xoá / mất quyền) bị bỏ khỏi bộ đệm ảnh.
  final Set<String> _shownPhotos = {};

  void _changed() => setState(() => _rev++);

  void _save(Trip t) {
    tripsRepoOf(ref).save(t);
    _changed();
  }

  void _dropStalePhotos(List<AlbumDay> album) {
    final store = ref.read(storeProvider);
    final now = {
      for (final d in album)
        for (final p in d.places)
          for (final e in p.entries) ...e.photoIds.where(store.hasLocalFile),
    };
    for (final fid in _shownPhotos.difference(now)) {
      evictTripThumb(fid, store);
    }
    _shownPhotos
      ..clear()
      ..addAll(now);
  }

  @override
  Widget build(BuildContext context) {
    final f = ref.watch(financeProvider);
    final store = ref.watchTables(const [E.trips, E.favoritePlaces]);
    final uid = ref.watch(sessionProvider.select((s) => s.userId));
    final repo = TripsRepo(store, uid);
    final trip = repo.byId(widget.tripId);
    if (trip == null) {
      // Đã xoá ở máy khác / đổi tài khoản: không hiện dữ liệu cũ.
      return Scaffold(
        appBar: AppBar(title: const Text('Chuyến đi')),
        body: const EmptyState(
          icon: Icons.luggage_rounded,
          title: 'Không còn chuyến đi này',
          subtitle: 'Có thể đã bị xoá trên máy khác hoặc bạn đã đổi tài khoản.',
        ),
      );
    }
    final k = '$uid|${store.versionKey(const [E.trips, E.transactions, E.attachments, E.exchangeRates, E.categories, E.favoritePlaces])}|$_rev';
    if (k != _key) {
      _key = k;
      _s = summarizeTrip(f, trip);
      final favs = FavoritePlacesRepo(store, uid).all();
      _album = tripAlbum(f, _s!, favorites: favs);
      _dropStalePhotos(_album!);
    }
    final s = _s!;
    return DefaultTabController(
      length: 3,
      child: Scaffold(
        appBar: AppBar(
          title: Text(trip.name, maxLines: 1, overflow: TextOverflow.ellipsis),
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
              key: const ValueKey('trip-menu'),
              tooltip: 'Tuỳ chọn chuyến đi',
              onSelected: (v) async {
                switch (v) {
                  case 'edit':
                    if (await showTripEditor(context, ref, trip: trip) != null) _changed();
                  case 'replay':
                    await Navigator.of(context).push(
                      MaterialPageRoute<void>(
                        builder: (_) => TripReplayPage(tripId: trip.id, hide: hide),
                      ),
                    );
                  case 'card':
                    await Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => TripCardPage(tripId: trip.id)));
                  case 'vnmap':
                    await Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => VietnamMapPage(hide: hide)));
                  case 'delete':
                    await _delete(trip);
                }
              },
              itemBuilder: (_) => const [
                PopupMenuItem(value: 'edit', child: Text('Sửa chuyến đi')),
                PopupMenuItem(value: 'replay', child: Text('Phát lại hành trình')),
                PopupMenuItem(value: 'card', child: Text('Thẻ tổng kết (xem trước, chọn trường)')),
                PopupMenuItem(value: 'vnmap', child: Text('Bản đồ Việt Nam')),
                PopupMenuItem(value: 'delete', child: Text('Xoá chuyến đi')),
              ],
            ),
          ],
          bottom: const TabBar(
            tabs: [
              Tab(text: 'Tổng quan'),
              Tab(text: 'Album'),
              Tab(text: 'Khoản chi'),
            ],
          ),
        ),
        body: TabBarView(children: [_overview(f, s), _albumView(f, s, _album!), _txnsView(f, s)]),
      ),
    );
  }

  Future<void> _delete(Trip t) async {
    final ok = await confirm(
      context,
      'Xoá chuyến đi "${t.name}"?',
      message: 'Chỉ xoá chuyến đi (tên, ngân sách, danh sách liên kết, nơi đã ghé). ${t.txIds.length} giao dịch vẫn giữ nguyên trong sổ.',
      ok: 'Xoá chuyến đi',
      danger: true,
    );
    if (!ok || !mounted) return;
    tripsRepoOf(ref).remove(t.id);
    Navigator.of(context).pop();
    showToast(context, 'Đã xoá chuyến đi · giao dịch giữ nguyên');
  }

  // ── Tổng quan ──
  Widget _overview(Finance f, TripSummary s) {
    final t = s.trip;
    final scheme = Theme.of(context).colorScheme;
    final cur = t.currencyCode;
    final daily = t.effectiveDailyBudget;
    final cats = s.categories;
    final catTotal = cats.fold(0.0, (a, c) => a + c.total);
    String m(double v) => tripMoney(f, v, cur, hide);
    return ListView(
      key: const ValueKey('trip-overview'),
      padding: const EdgeInsets.fromLTRB(12, 8, 12, 32),
      children: [
        AppCard(
          padding: const EdgeInsets.all(14),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(_range(t), style: TextStyle(color: scheme.onSurfaceVariant)),
              const SizedBox(height: 4),
              Text(
                m(s.total),
                key: const ValueKey('trip-total'),
                style: const TextStyle(fontSize: 24, fontWeight: FontWeight.w800),
              ),
              Wrap(
                spacing: 12,
                runSpacing: 4,
                children: [
                  Text('${s.txns.length} khoản'),
                  Text('${s.places} địa điểm có giao dịch', key: const ValueKey('trip-places')),
                  Text('${t.visits.length} nơi đã ghé'),
                  if (s.averagePerDay != null) Text('TB ${m(s.averagePerDay!)}/ngày', key: const ValueKey('trip-avg')),
                ],
              ),
              if (s.budgetRatio != null) ...[
                const SizedBox(height: 8),
                _Bar(ratio: s.budgetRatio!, label: 'Đã chi ${m(s.total)} / ngân sách ${m(t.budget!)} · ${(s.budgetRatio! * 100).round()}%'),
              ],
              if (s.outside.count > 0)
                Padding(
                  padding: const EdgeInsets.only(top: 6),
                  child: Text('Gồm ${s.outside.count} khoản ngoài ngày đi (đặt trước): ${m(s.outside.total)}', style: const TextStyle(fontSize: 12)),
                ),
              if (!s.coverage.complete)
                Text('${s.coverage.missing} khoản thiếu tỷ giá sang $cur chưa được tính.', style: const TextStyle(fontSize: 12, color: AppColors.warning)),
              if (s.missing > 0)
                Text(
                  '${s.missing} liên kết không còn (giao dịch đã xoá / không phải khoản chi) — bỏ qua.',
                  style: TextStyle(fontSize: 12, color: scheme.onSurfaceVariant),
                ),
            ],
          ),
        ),
        const SizedBox(height: 8),
        Wrap(
          spacing: 8,
          runSpacing: 6,
          children: [
            ActionChip(
              key: const ValueKey('trip-replay'),
              avatar: const Icon(Icons.history_toggle_off_rounded, size: 18),
              label: const Text('Phát lại'),
              onPressed: () => Navigator.of(context).push(
                MaterialPageRoute<void>(
                  builder: (_) => TripReplayPage(tripId: t.id, hide: hide),
                ),
              ),
            ),
            ActionChip(
              key: const ValueKey('trip-card'),
              avatar: const Icon(Icons.ios_share_rounded, size: 18),
              label: const Text('Thẻ tổng kết'),
              onPressed: () => Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => TripCardPage(tripId: t.id))),
            ),
            ActionChip(
              avatar: const Icon(Icons.map_rounded, size: 18),
              label: const Text('Bản đồ Việt Nam'),
              onPressed: () => Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => VietnamMapPage(hide: hide))),
            ),
          ],
        ),
        SectionTitle(daily == null ? 'Chi theo ngày' : 'Ngân sách theo ngày'),
        if (daily == null)
          Text(
            'Chưa đặt ngân sách — "Sửa chuyến đi" để đặt ngân sách cả chuyến hoặc mỗi ngày.',
            style: TextStyle(fontSize: 12, color: scheme.onSurfaceVariant),
          ),
        for (final d in s.days)
          Padding(
            key: ValueKey('trip-day:${Fmt.isoDate(d.day)}'),
            padding: const EdgeInsets.symmetric(vertical: 4),
            child: daily == null
                ? Row(
                    children: [
                      Expanded(child: Text('${Fmt.weekdaysShort[d.day.weekday - 1]} ${Fmt.dateShort(d.day)}')),
                      Text('${m(d.total)} · ${d.count} khoản'),
                    ],
                  )
                : _Bar(
                    ratio: daily <= 0 ? 0 : d.total / daily,
                    label:
                        '${Fmt.weekdaysShort[d.day.weekday - 1]} ${Fmt.dateShort(d.day)}: ${m(d.total)} / ${m(daily)} · ${daily <= 0 ? 0 : (d.total / daily * 100).round()}%',
                  ),
          ),
        if (cats.isNotEmpty) const SectionTitle('Danh mục'),
        for (final c in cats.take(8))
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 3),
            child: Row(
              children: [
                Expanded(child: Text(c.label, maxLines: 1, overflow: TextOverflow.ellipsis)),
                Text('${catTotal <= 0 ? 0 : (c.total / catTotal * 100).round()}% · ${m(c.total)}'),
              ],
            ),
          ),
        SectionTitle(
          'Đã ghé (bạn tự đánh dấu)',
          trailing: TextButton.icon(
            key: const ValueKey('trip-visit-add'),
            onPressed: () => _addVisit(s),
            icon: const Icon(Icons.add_location_alt_rounded, size: 18),
            label: const Text('Đánh dấu'),
          ),
        ),
        Text(
          '"Đã ghé" chỉ do bạn đánh dấu — khoản chi (nhất là mua online / đặt trước) không được coi là bằng chứng đã đến.',
          style: TextStyle(fontSize: 12, color: scheme.onSurfaceVariant),
        ),
        for (final v in t.visits)
          ListTile(
            key: ValueKey('trip-visit:${v.id}'),
            contentPadding: EdgeInsets.zero,
            leading: const Icon(Icons.flag_rounded, color: AppColors.income),
            title: Text(v.name),
            subtitle: Text([if (v.day != null) Fmt.date(v.day!), if (!v.hasCoord) 'chưa có toạ độ'].join(' · ')),
            trailing: IconButton(
              tooltip: 'Bỏ đánh dấu',
              icon: const Icon(Icons.close_rounded),
              onPressed: () => _save(t.copyWith(visits: t.visits.where((x) => x.id != v.id).toList())),
            ),
          ),
      ],
    );
  }

  Future<void> _addVisit(TripSummary s) async {
    final v = await showVisitPicker(context, ref, s, hide: hide);
    if (v == null || !mounted) return;
    final t = tripsRepoOf(ref).byId(s.trip.id) ?? s.trip;
    if (t.visits.length >= Trip.maxVisits) {
      showToast(context, 'Tối đa ${Trip.maxVisits} nơi đã ghé', error: true);
      return;
    }
    _save(t.copyWith(visits: [...t.visits, v]));
  }

  // ── Album ──
  Widget _albumView(Finance f, TripSummary s, List<AlbumDay> album) {
    final scheme = Theme.of(context).colorScheme;
    final store = ref.read(storeProvider);
    if (album.isEmpty) {
      return const EmptyState(icon: Icons.photo_library_rounded, title: 'Album trống', subtitle: 'Thêm khoản chi vào chuyến đi ở tab "Khoản chi".');
    }
    return ListView.builder(
      key: const ValueKey('trip-album'),
      padding: const EdgeInsets.fromLTRB(12, 8, 12, 32),
      itemCount: album.length + 1,
      itemBuilder: (_, i) {
        if (i == 0) {
          return Text(
            'Album riêng: chỉ ảnh chứng từ đã có trên máy này (thu nhỏ). Ảnh đã xoá hoặc không đọc được thì không hiện.${hide ? ' Đang ẩn số tiền: ảnh và tên nơi riêng tư được che.' : ''}',
            style: TextStyle(fontSize: 12, color: scheme.onSurfaceVariant),
          );
        }
        final d = album[i - 1];
        return Padding(
          key: ValueKey('album-day:${d.day == null ? '_' : Fmt.isoDate(d.day!)}'),
          padding: const EdgeInsets.only(top: 12),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                d.day == null ? 'Đặt trước / ngoài ngày đi' : '${Fmt.weekdays[d.day!.weekday - 1]}, ${Fmt.date(d.day!)}',
                style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 16),
              ),
              Text(
                '${tripMoney(f, d.total, s.trip.currencyCode, hide)} · ${d.count} khoản · ${d.places.length} nơi',
                style: TextStyle(color: scheme.onSurfaceVariant),
              ),
              for (final p in d.places) ...[
                const SizedBox(height: 6),
                Row(
                  children: [
                    Icon(p.remote ? Icons.public_rounded : Icons.place_rounded, size: 16, color: scheme.primary),
                    const SizedBox(width: 4),
                    Expanded(
                      flex: 3,
                      child: Text(
                        _placeName(p.label, sensitive: p.sensitive, hide: hide),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(fontWeight: FontWeight.w700),
                      ),
                    ),
                    const SizedBox(width: 6),
                    Flexible(
                      flex: 2,
                      child: Text(tripMoney(f, p.total, s.trip.currencyCode, hide), maxLines: 1, overflow: TextOverflow.ellipsis, textAlign: TextAlign.end),
                    ),
                  ],
                ),
                SizedBox(
                  height: 76,
                  child: ListView.builder(
                    scrollDirection: Axis.horizontal,
                    itemCount: p.entries.length,
                    itemBuilder: (_, j) => _AlbumThumb(entry: p.entries[j], f: f, store: store, hide: hide, currency: s.trip.currencyCode),
                  ),
                ),
              ],
            ],
          ),
        );
      },
    );
  }

  // ── Khoản chi ──
  Widget _txnsView(Finance f, TripSummary s) {
    final t = s.trip;
    final scheme = Theme.of(context).colorScheme;
    return ListView.builder(
      key: const ValueKey('trip-txns'),
      padding: const EdgeInsets.fromLTRB(8, 8, 8, 32),
      itemCount: s.txns.length + 1,
      itemBuilder: (_, i) {
        if (i == 0) {
          return Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Wrap(
                spacing: 8,
                runSpacing: 6,
                children: [
                  FilledButton.tonalIcon(
                    key: const ValueKey('trip-suggest'),
                    onPressed: () async {
                      await showTripSuggestions(context, ref, t.id, hide: hide);
                      _changed();
                    },
                    icon: const Icon(Icons.auto_awesome_rounded, size: 18),
                    label: const Text('Gợi ý theo ngày / vùng'),
                  ),
                  FilledButton.tonalIcon(
                    key: const ValueKey('trip-booking'),
                    onPressed: () async {
                      await showBookingPicker(context, ref, t.id, hide: hide);
                      _changed();
                    },
                    icon: const Icon(Icons.confirmation_number_rounded, size: 18),
                    label: const Text('Thêm khoản đặt trước'),
                  ),
                ],
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(4, 6, 4, 4),
                child: Text(tripsNote, style: TextStyle(fontSize: 12, color: scheme.onSurfaceVariant)),
              ),
            ],
          );
        }
        final x = s.txns[i - 1];
        final remote = s.isRemote(x.id);
        final v = s.value[x.id];
        final cat = f.category(x.categoryId);
        return ListTile(
          key: ValueKey('trip-txn:${x.id}'),
          contentPadding: const EdgeInsets.symmetric(horizontal: 8),
          leading: CircleAvatar(
            backgroundColor: hexColor(cat?.color).withValues(alpha: 0.18),
            child: Icon(iconOf(cat?.icon), color: hexColor(cat?.color), size: 20),
          ),
          title: Text(x.note?.trim().isNotEmpty == true ? x.note! : (cat?.name ?? x.categoryName ?? 'Khoản chi'), maxLines: 1, overflow: TextOverflow.ellipsis),
          // Số tiền nằm ở dòng phụ (không ở trailing) để màn 320 dp chữ lớn không tràn.
          subtitle: Text.rich(
            TextSpan(
              children: [
                TextSpan(
                  text: hide ? '••••••' : (v == null ? f.money(x.amount, x.currencyCode) : f.money(v, t.currencyCode)),
                  style: const TextStyle(fontWeight: FontWeight.w700),
                ),
                TextSpan(text: ' · ${[Fmt.dateTime(f.at(x)), if (remote) 'Đặt trước / online', if ((x.location ?? '').isNotEmpty) x.location!].join(' · ')}'),
              ],
            ),
            maxLines: 3,
            overflow: TextOverflow.ellipsis,
          ),
          trailing: PopupMenuButton<String>(
            key: ValueKey('trip-txn-menu:${x.id}'),
            tooltip: 'Tuỳ chọn khoản',
            onSelected: (k) {
              final cur = tripsRepoOf(ref).byId(t.id) ?? t;
              if (k == 'remote') _save(cur.withRemote(x.id, !remote));
              if (k == 'remove') {
                _save(cur.withRemoved([x.id]));
                showToast(context, 'Đã gỡ khỏi chuyến đi · giao dịch giữ nguyên');
              }
            },
            itemBuilder: (_) => [
              CheckedPopupMenuItem(value: 'remote', checked: remote, child: const Text('Đặt trước / mua online (không phải nơi đã đến)')),
              const PopupMenuItem(value: 'remove', child: Text('Gỡ khỏi chuyến (không xoá giao dịch)')),
            ],
          ),
          onTap: () => Navigator.of(context).push(
            MaterialPageRoute<void>(
              builder: (_) => TransactionEditPage(id: x.id, type: x.type),
            ),
          ),
        );
      },
    );
  }
}

/// Kích thước giải mã thumbnail album (px) — không bao giờ giải mã ảnh gốc ở album.
const tripThumbPx = 144;

ImageProvider tripThumb(String fid, LocalStore store) => ResizeImage(StoredImage(fid, store), width: tripThumbPx, height: tripThumbPx);

/// Bỏ thumbnail khỏi bộ đệm ảnh (ảnh đã xoá / mất quyền đọc).
void evictTripThumb(String fid, LocalStore store) => tripThumb(fid, store).evict();

class _AlbumThumb extends StatelessWidget {
  const _AlbumThumb({required this.entry, required this.f, required this.store, required this.hide, required this.currency});
  final AlbumEntry entry;
  final Finance f;
  final LocalStore store;
  final bool hide;
  final String currency;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final t = entry.txn;
    final cat = f.category(t.categoryId);
    // Ẩn tiền / riêng tư → không hiện ảnh. Chỉ ảnh đã có trên máy; lỗi đọc (mất quyền / tệp hỏng) → icon và bỏ khỏi bộ đệm.
    final fid = hide ? null : entry.photoIds.where((id) => store.hasLocalFile(id)).firstOrNull;
    Widget icon() => ColoredBox(
      color: scheme.surfaceContainerHighest,
      child: Center(child: Icon(iconOf(cat?.icon), color: hexColor(cat?.color))),
    );
    final label = hide ? '••••••' : (entry.value == null ? f.money(t.amount, t.currencyCode) : Fmt.compact(entry.value!));
    return Padding(
      padding: const EdgeInsets.only(right: 6, top: 4),
      child: Semantics(
        button: true,
        label: '${cat?.name ?? 'Khoản chi'}, ${hide ? 'đã ẩn số tiền' : label}${fid != null ? ', có ảnh' : ''}',
        excludeSemantics: true,
        child: Pressable(
          onTap: () => Navigator.of(context).push(
            MaterialPageRoute<void>(
              builder: (_) => TransactionEditPage(id: t.id, type: t.type),
            ),
          ),
          child: ClipRRect(
            borderRadius: BorderRadius.circular(10),
            child: SizedBox(
              width: 68,
              height: 68,
              child: Stack(
                fit: StackFit.expand,
                children: [
                  if (fid != null)
                    Image(
                      key: ValueKey('album-photo:$fid'),
                      image: tripThumb(fid, store),
                      fit: BoxFit.cover,
                      gaplessPlayback: true,
                      errorBuilder: (_, _, _) {
                        evictTripThumb(fid, store);
                        return icon();
                      },
                    )
                  else
                    KeyedSubtree(key: ValueKey('album-icon:${t.id}'), child: icon()),
                  Positioned(
                    left: 0,
                    right: 0,
                    bottom: 0,
                    child: ColoredBox(
                      color: Colors.black54,
                      child: Text(
                        label,
                        textAlign: TextAlign.center,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(color: Colors.white, fontSize: 11, fontWeight: FontWeight.w700),
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

// ───────────────────────────── Gợi ý / đặt trước / đã ghé ─────────────────────────────

/// Gợi ý khoản chi theo khoảng ngày (+ vùng). Khoản được chọn → thêm vào chuyến; khoản gợi ý bị bỏ chọn → không gợi ý lại.
Future<void> showTripSuggestions(BuildContext context, WidgetRef ref, String tripId, {required bool hide, bool initial = false}) async {
  final repo = tripsRepoOf(ref);
  final trip = repo.byId(tripId);
  if (trip == null) return;
  final f = ref.read(financeProvider);
  final sug = suggestTripTxns(f, start: trip.start, end: trip.end, region: trip.region, skip: {...trip.txIds, ...trip.excludedIds});
  if (sug.picked.isEmpty && sug.noCoord.isEmpty) {
    if (!initial && context.mounted) showToast(context, 'Không còn khoản nào để gợi ý trong ${trip.days} ngày này');
    return;
  }
  final chosen = {for (final t in sug.picked) t.id};
  final res = await showModalBottomSheet<bool>(
    context: context,
    isScrollControlled: true,
    showDragHandle: true,
    useSafeArea: true,
    sheetAnimationStyle: kSheetAnim,
    builder: (ctx) => StatefulBuilder(
      builder: (ctx, set) {
        Widget row(Txn t) => CheckboxListTile(
          key: ValueKey('sug:${t.id}'),
          value: chosen.contains(t.id),
          onChanged: (v) => set(() => v == true ? chosen.add(t.id) : chosen.remove(t.id)),
          title: Text(
            t.note?.trim().isNotEmpty == true ? t.note! : (f.category(t.categoryId)?.name ?? 'Khoản chi'),
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
          ),
          subtitle: Text([Fmt.dateTime(f.at(t)), if ((t.location ?? '').isNotEmpty) t.location!].join(' · '), maxLines: 1, overflow: TextOverflow.ellipsis),
          secondary: Text(hide ? '••••••' : f.money(t.amount, t.currencyCode)),
        );
        return FormSheetBody(
          action: Row(
            children: [
              TextButton(onPressed: () => Navigator.pop(ctx, false), child: Text(initial ? 'Để sau' : 'Huỷ')),
              const Spacer(),
              FilledButton(key: const ValueKey('sug-apply'), onPressed: () => Navigator.pop(ctx, true), child: Text('Thêm ${chosen.length} khoản')),
            ],
          ),
          children: [
            Text('Gợi ý cho "${trip.name}"', style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w800)),
            Text(
              '${trip.region == null ? 'Khoản chi trong ${trip.days} ngày đi.' : 'Khoản chi trong ${trip.days} ngày đi, có toạ độ nằm trong vùng "${trip.region!.name}".'} '
              'Bỏ chọn khoản không liên quan — sẽ không gợi ý lại. Không tạo khoản mới.',
              style: const TextStyle(fontSize: 12),
            ),
            for (final t in sug.picked) row(t),
            if (sug.noCoord.isNotEmpty) ...[const SectionTitle('Không có toạ độ (không xác định vùng)'), for (final t in sug.noCoord) row(t)],
          ],
        );
      },
    ),
  );
  if (res != true) return;
  final cur = repo.byId(tripId) ?? trip;
  final dismissed = sug.picked.where((t) => !chosen.contains(t.id)).map((t) => t.id);
  repo.save(cur.withAdded(chosen).copyWith(excludedIds: [...cur.excludedIds, ...dismissed]));
}

/// Thêm khoản chi trước ngày đi (vé, phòng…) — mặc định đánh dấu "Đặt trước / online".
Future<void> showBookingPicker(BuildContext context, WidgetRef ref, String tripId, {required bool hide}) async {
  final repo = tripsRepoOf(ref);
  final trip = repo.byId(tripId);
  if (trip == null) return;
  final f = ref.read(financeProvider);
  final chosen = <String>{};
  var query = '';
  var remote = true;
  final res = await showModalBottomSheet<bool>(
    context: context,
    isScrollControlled: true,
    showDragHandle: true,
    useSafeArea: true,
    sheetAnimationStyle: kSheetAnim,
    builder: (ctx) => StatefulBuilder(
      builder: (ctx, set) {
        final items = bookingCandidates(f, trip, query: query);
        return FormSheetBody(
          action: Row(
            children: [
              TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Huỷ')),
              const Spacer(),
              FilledButton(
                key: const ValueKey('booking-apply'),
                onPressed: chosen.isEmpty ? null : () => Navigator.pop(ctx, true),
                child: Text('Thêm ${chosen.length} khoản'),
              ),
            ],
          ),
          children: [
            const Text('Khoản đặt trước', style: TextStyle(fontSize: 18, fontWeight: FontWeight.w800)),
            Text(
              'Khoản chi trong 120 ngày trước ${Fmt.date(trip.start)} (vé, phòng…). Chỉ liên kết, không tạo khoản mới.',
              style: const TextStyle(fontSize: 12),
            ),
            TextField(
              key: const ValueKey('booking-search'),
              decoration: const InputDecoration(prefixIcon: Icon(Icons.search_rounded), hintText: 'Tìm theo ghi chú, danh mục, địa điểm'),
              onChanged: (v) => set(() => query = v),
            ),
            SwitchListTile(
              key: const ValueKey('booking-remote'),
              contentPadding: EdgeInsets.zero,
              value: remote,
              onChanged: (v) => set(() => remote = v),
              title: const Text('Đặt trước / mua online'),
              subtitle: const Text('Không tính là nơi đã đến, không hiện trên bản đồ chuyến đi'),
            ),
            if (items.isEmpty) const Padding(padding: EdgeInsets.all(8), child: Text('Không có khoản phù hợp.')),
            for (final t in items.take(100))
              CheckboxListTile(
                key: ValueKey('booking:${t.id}'),
                value: chosen.contains(t.id),
                onChanged: (v) => set(() => v == true ? chosen.add(t.id) : chosen.remove(t.id)),
                title: Text(
                  t.note?.trim().isNotEmpty == true ? t.note! : (f.category(t.categoryId)?.name ?? 'Khoản chi'),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
                subtitle: Text(Fmt.dateTime(f.at(t))),
                secondary: Text(hide ? '••••••' : f.money(t.amount, t.currencyCode)),
              ),
          ],
        );
      },
    ),
  );
  if (res != true) return;
  final cur = repo.byId(tripId) ?? trip;
  repo.save(cur.withAdded(chosen, remote: remote));
}

/// Chọn nơi để đánh dấu "Đã ghé": nơi có giao dịch trong chuyến (không gồm đặt trước / online), nơi quen, hoặc gõ tên.
Future<TripVisit?> showVisitPicker(BuildContext context, WidgetRef ref, TripSummary s, {required bool hide}) {
  final f = ref.read(financeProvider);
  final favs = placesRepoOf(ref).all();
  final album = tripAlbum(f, s, favorites: favs);
  final seen = <String>{};
  final fromTrip = <({String name, double? lat, double? lng, DateTime? day, bool sensitive})>[];
  for (final d in album) {
    for (final p in d.places) {
      if (p.remote || p.key == '_none' || !seen.add(p.label)) continue;
      final c = p.entries.map((e) => (lat: e.txn.latitude, lng: e.txn.longitude)).where((c) => c.lat != null && c.lng != null).firstOrNull;
      fromTrip.add((name: p.label, lat: c?.lat, lng: c?.lng, day: d.day, sensitive: p.sensitive));
    }
  }
  final name = TextEditingController();
  return showModalBottomSheet<TripVisit>(
    context: context,
    isScrollControlled: true,
    showDragHandle: true,
    useSafeArea: true,
    sheetAnimationStyle: kSheetAnim,
    builder: (ctx) => FormSheetBody(
      action: Row(
        children: [
          TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Huỷ')),
          const Spacer(),
          FilledButton(
            key: const ValueKey('visit-save'),
            onPressed: () {
              final n = name.text.trim();
              if (n.isEmpty) return;
              Navigator.pop(ctx, TripVisit(id: newId(), name: n));
            },
            child: const Text('Đánh dấu tên này'),
          ),
        ],
      ),
      children: [
        const Text('Đánh dấu đã ghé', style: TextStyle(fontSize: 18, fontWeight: FontWeight.w800)),
        const Text('Chỉ bạn xác nhận nơi đã đến. Không lấy GPS, không tra địa chỉ.', style: TextStyle(fontSize: 12)),
        TextField(
          key: const ValueKey('visit-name'),
          controller: name,
          maxLength: 150,
          decoration: const InputDecoration(labelText: 'Tên nơi (VD: Hồ Xuân Hương)'),
        ),
        if (fromTrip.isNotEmpty) const SectionTitle('Nơi có giao dịch trong chuyến'),
        for (final p in fromTrip)
          ListTile(
            contentPadding: EdgeInsets.zero,
            leading: const Icon(Icons.place_rounded),
            title: Text(_placeName(p.name, sensitive: p.sensitive, hide: hide)),
            subtitle: Text([if (p.day != null) Fmt.date(p.day!), if (p.lat == null) 'chưa có toạ độ'].join(' · ')),
            onTap: () => Navigator.pop(ctx, TripVisit(id: newId(), name: p.name, lat: p.lat, lng: p.lng, day: p.day)),
          ),
        if (favs.isNotEmpty) const SectionTitle('Nơi quen'),
        for (final p in favs.take(30))
          ListTile(
            contentPadding: EdgeInsets.zero,
            leading: Icon(placeIconOf(p.icon)),
            title: Text(placeLabel(p, private: hide)),
            onTap: () => Navigator.pop(ctx, TripVisit(id: newId(), name: p.name, lat: p.lat, lng: p.lng)),
          ),
      ],
    ),
  );
}

// ───────────────────────────── Phát lại hành trình ─────────────────────────────

/// Phát lại chuyến đi (dùng lại thanh phát lại V3). Chỉ chấm theo thời điểm ghi; camera cố định (không kéo tile liên tục);
/// khoản đặt trước / online chỉ vào tổng. Nét nối tuỳ chọn ghi rõ "Thứ tự ghi nhận" — không phải đường đã đi.
class TripReplayPage extends ConsumerStatefulWidget {
  const TripReplayPage({super.key, required this.tripId, required this.hide});
  final String tripId;
  final bool hide;

  @override
  ConsumerState<TripReplayPage> createState() => _TripReplayPageState();
}

class _TripReplayPageState extends ConsumerState<TripReplayPage> {
  final ctrl = MapController();
  ReplayUnit unit = ReplayUnit.day;
  int step = 0;
  bool line = false;
  String? _key;
  ReplayModel? _m;

  @override
  void dispose() {
    ctrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final f = ref.watch(financeProvider);
    final store = ref.watchTables(const [E.trips]);
    final uid = ref.watch(sessionProvider.select((s) => s.userId));
    final trip = TripsRepo(store, uid).byId(widget.tripId);
    if (trip == null) {
      return Scaffold(
        appBar: AppBar(title: const Text('Phát lại')),
        body: const Center(child: Text('Không còn chuyến đi này')),
      );
    }
    final k = '$uid|${store.versionKey(const [E.trips, E.transactions, E.exchangeRates])}|${unit.name}';
    if (k != _key) {
      final first = _m == null || _m!.unit != unit;
      _key = k;
      _m = tripReplay(f, summarizeTrip(f, trip), unit: unit);
      if (first || step >= _m!.steps) step = _m!.lastActiveStep;
    }
    final m = _m!;
    final all = [
      for (final e in m.events)
        if (e.hasCoord) e,
    ];
    final pts = m.visibleThrough(step);
    final scheme = Theme.of(context).colorScheme;
    final tilesOn = MapTileConfig.enabled(store) && !TileClient.shared.tripped;
    CameraFit? fit;
    if (all.length == 1) {
      fit = CameraFit.coordinates(coordinates: [LatLng(all.first.lat!, all.first.lng!)], maxZoom: 15);
    } else if (all.length > 1) {
      fit = CameraFit.bounds(bounds: LatLngBounds.fromPoints([for (final e in all) LatLng(e.lat!, e.lng!)]), padding: const EdgeInsets.all(40), maxZoom: 16);
    }
    final ll = [for (final p in pts) LatLng(p.lat!, p.lng!)];
    return Scaffold(
      appBar: AppBar(title: Text('Phát lại · ${trip.name}', maxLines: 1, overflow: TextOverflow.ellipsis)),
      body: Column(
        children: [
          Expanded(
            child: all.isEmpty
                ? const EmptyState(icon: Icons.location_off_rounded, title: 'Chưa có khoản nào có toạ độ', subtitle: 'Tổng luỹ kế vẫn chạy ở thanh bên dưới.')
                : LhtMapView(
                    controller: ctrl,
                    tilesOn: tilesOn,
                    options: MapOptions(
                      initialCameraFit: fit,
                      initialCenter: const LatLng(16, 106),
                      initialZoom: 5,
                      minZoom: 2,
                      maxZoom: 18,
                      interactionOptions: const InteractionOptions(flags: InteractiveFlag.all & ~InteractiveFlag.rotate),
                    ),
                    children: [
                      if (line && ll.length >= 2)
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
                    ],
                  ),
          ),
          ReplayPanel(
            model: m,
            step: step,
            onStep: (i) => setState(() => step = i),
            f: f,
            hide: widget.hide,
            showLine: line,
            onLine: (v) => setState(() => line = v),
            onUnit: (u) => setState(() => unit = u),
            onClose: () => Navigator.of(context).maybePop(),
          ),
        ],
      ),
    );
  }
}

/// Mở danh sách chuyến đi (dùng từ bản đồ chi tiêu).
Future<void> openTrips(BuildContext context, {required bool hide}) =>
    Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => TripsPage(hide: hide)));
