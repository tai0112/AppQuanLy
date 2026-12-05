// Thị trường: Tỷ giá / Vàng / Xăng dầu — chỉ đọc dữ liệu máy chủ công bố (danh sách, thứ tự, nguồn, loại giá do máy chủ quyết định).
// Tìm kiếm, chuyển tab, chọn khoảng biểu đồ chỉ là thao tác xem tạm thời, không lưu cấu hình.
import 'dart:async';

import 'package:fl_chart/fl_chart.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_animate/flutter_animate.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/legacy.dart';
import 'package:go_router/go_router.dart';

import '../core/format.dart';
import '../core/motion.dart';
import '../core/theme.dart';
import '../core/ui.dart';
import '../data/market.dart';
import '../data/session.dart';
import '../providers.dart';

final marketProvider = ChangeNotifierProvider<MarketRepository>((ref) => MarketRepository(services.api, services.store));

/// Tab đang xem (chỉ trong phiên, để quay lại vẫn đúng tab — không phải cấu hình).
String _lastKind = MarketKinds.fx;

IconData _kindIcon(String kind) => switch (kind) {
  MarketKinds.gold => Icons.diamond_rounded,
  MarketKinds.fuel => Icons.local_gas_station_rounded,
  _ => Icons.currency_exchange_rounded,
};

String _asOfText(MarketQuote q) => '${q.hasPublishedTime ? 'Nguồn công bố' : 'Máy chủ ghi nhận'} ${Fmt.dateTime(q.asOf)}';

/// "Vùng 1" (xăng dầu) / "Khu vực HCM" (vàng).
String _regionText(MarketInstrument i) => i.kind == MarketKinds.fuel ? 'Vùng ${i.region}' : 'Khu vực ${i.region}';

/// Đơn vị giá: "VND/lượng", "VND/lít", "VND/kg".
String _unitText(MarketInstrument i) => '${i.currency}/${marketUnitLabel(i.unit)}';

class MarketPage extends ConsumerStatefulWidget {
  const MarketPage({super.key});

  @override
  ConsumerState<MarketPage> createState() => _MarketPageState();
}

class _MarketPageState extends ConsumerState<MarketPage> {
  late String _kind = _lastKind;
  final _search = TextEditingController();
  String _query = '';
  Timer? _debounce;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) ref.read(marketProvider).refresh();
    });
  }

  @override
  void dispose() {
    _debounce?.cancel();
    _search.dispose();
    super.dispose();
  }

  void _onSearch(String v) {
    _debounce?.cancel();
    _debounce = Timer(const Duration(milliseconds: 200), () {
      if (mounted) setState(() => _query = Fmt.fold(v.trim()));
    });
  }

  @override
  Widget build(BuildContext context) {
    final m = ref.watch(marketProvider);
    final scheme = Theme.of(context).colorScheme;
    final cfg = m.config;
    final group = cfg?.group(_kind);
    final list = group == null ? const <MarketInstrument>[] : group.instruments.where((i) => i.matches(_query)).toList();

    return Scaffold(
      appBar: AppBar(
        title: const Text('Thị trường'),
        actions: [
          // Chỉ nhóm có nguồn tự động (tỷ giá) mới có gì để lấy; vàng / xăng do quản trị viên nhập
          if (group != null && group.instruments.any((i) => !i.manual) && services.api.isLoggedIn)
            Padding(
              padding: const EdgeInsets.only(right: 8),
              child: AnimatedSwitcher(
                duration: Motion.d(context, const Duration(milliseconds: 200)),
                child: m.fetchingNow
                    ? const Padding(
                        key: ValueKey('busy'),
                        padding: EdgeInsets.all(14),
                        child: SizedBox(width: 20, height: 20, child: CircularProgressIndicator(strokeWidth: 2.2)),
                      )
                    : TextButton.icon(
                        key: const ValueKey('btn'),
                        onPressed: () async {
                          Haptic.lightImpact();
                          final messenger = ScaffoldMessenger.of(context);
                          final msg = await ref.read(marketProvider).fetchNow();
                          messenger.showSnackBar(SnackBar(content: Text(msg)));
                        },
                        icon: const Icon(Icons.cloud_sync_rounded, size: 20),
                        label: const Text('Lấy giá ngay'),
                      ),
              ),
            ),
          // Vàng / xăng: không có nguồn tự động hợp lệ — người có quyền nhập bảng giá theo công bố chính thức
          if (group != null && group.instruments.any((i) => i.manual) && ref.watch(sessionProvider).can(Perm.qtGiaThiTruong))
            Padding(
              padding: const EdgeInsets.only(right: 8),
              child: TextButton.icon(
                onPressed: () async {
                  Haptic.lightImpact();
                  await context.push('/admin/market');
                  if (mounted) ref.read(marketProvider).refresh(force: true);
                },
                icon: const Icon(Icons.price_change_rounded, size: 20),
                label: const Text('Nhập giá'),
              ),
            ),
        ],
        bottom: m.loading ? const PreferredSize(preferredSize: Size.fromHeight(2), child: LinearProgressIndicator(minHeight: 2)) : null,
      ),
      body: RefreshIndicator(
        onRefresh: () => ref.read(marketProvider).refresh(force: true),
        child: CustomScrollView(
          physics: const AlwaysScrollableScrollPhysics(),
          slivers: [
            SliverPadding(
              padding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
              sliver: SliverList.list(
                children: [
                  SegmentTabs<String>(
                    value: _kind,
                    values: MarketKinds.all,
                    labels: [for (final k in MarketKinds.all) MarketKinds.labels[k]!],
                    icons: [for (final k in MarketKinds.all) _kindIcon(k)],
                    height: 46,
                    onChanged: (k) {
                      Haptic.selectionClick();
                      setState(() => _kind = _lastKind = k);
                    },
                  ),
                  const SizedBox(height: 10),
                  _StatusLine(repo: m, kind: _kind),
                  if (group != null && group.instruments.length > 6) ...[
                    const SizedBox(height: 8),
                    TextField(
                      controller: _search,
                      onChanged: _onSearch,
                      textInputAction: TextInputAction.search,
                      decoration: InputDecoration(
                        isDense: true,
                        prefixIcon: const Icon(Icons.search_rounded),
                        hintText: _kind == MarketKinds.fx ? 'Tìm mã hoặc tên (USD, yên, won…)' : 'Tìm sản phẩm',
                        suffixIcon: _search.text.isEmpty
                            ? null
                            : IconButton(
                                tooltip: 'Xoá',
                                icon: const Icon(Icons.close_rounded),
                                onPressed: () {
                                  _search.clear();
                                  setState(() => _query = '');
                                },
                              ),
                      ),
                    ),
                  ],
                  const SizedBox(height: 8),
                ],
              ),
            ),
            if (cfg == null)
              SliverFillRemaining(hasScrollBody: false, child: _NoData(repo: m))
            else if (group == null || !group.available)
              SliverFillRemaining(
                hasScrollBody: false,
                child: _Unavailable(group: group, kind: _kind),
              )
            else if (list.isEmpty)
              const SliverFillRemaining(
                hasScrollBody: false,
                child: EmptyState(icon: Icons.search_off_rounded, title: 'Không tìm thấy', subtitle: 'Thử mã khác, vd USD hoặc "yen"'),
              )
            else ...[
              SliverPadding(
                padding: const EdgeInsets.symmetric(horizontal: 16),
                sliver: SliverToBoxAdapter(
                  child: _ListHeader(kind: _kind, baseCode: cfg.baseCode, group: group),
                ),
              ),
              SliverPadding(
                padding: const EdgeInsets.symmetric(horizontal: 16),
                sliver: SliverList.builder(
                  itemCount: list.length,
                  itemBuilder: (_, i) => Padding(
                    padding: const EdgeInsets.only(bottom: 8),
                    child: _InstrumentRow(
                      key: ValueKey(list[i].id),
                      inst: list[i],
                      quotes: m.latest?.of(list[i].id) ?? const {},
                      upcoming: m.latest?.upcomingOf(list[i].id) ?? const {},
                      preferred: group.preferredSide,
                      baseCode: cfg.baseCode,
                      onTap: () => context.push('/market/${Uri.encodeComponent(list[i].id)}'),
                    ).stagger(i),
                  ),
                ),
              ),
            ],
            SliverPadding(
              padding: const EdgeInsets.fromLTRB(16, 4, 16, 32),
              sliver: SliverToBoxAdapter(
                child: _Footer(config: cfg, group: group),
              ),
            ),
          ],
        ),
      ),
      backgroundColor: scheme.surface,
    );
  }
}

/// "Cập nhật lúc …" + trạng thái (dữ liệu cũ / ngoại tuyến / nguồn lỗi) — bằng chữ, không chỉ bằng màu.
class _StatusLine extends StatelessWidget {
  const _StatusLine({required this.repo, required this.kind});
  final MarketRepository repo;
  final String kind;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final cfg = repo.config;
    final latest = repo.latest;
    final ids = cfg?.group(kind)?.instruments.map((i) => i.id).toSet() ?? const <String>{};
    final quotes = [for (final id in ids) ...?latest?.bySeries[id]?.values];
    final newest = quotes.isEmpty ? null : quotes.map((q) => q.fetchedAt ?? q.observedAt).reduce((a, b) => a.isAfter(b) ? a : b);
    final stale = quotes.any((q) => q.stale);
    final auto = cfg?.group(kind)?.instruments.any((i) => !i.manual) ?? false;
    final srcErr = latest?.sources.any((s) => s.error && quotes.any((q) => q.source == s.source)) ?? false;
    final (IconData icon, Color color, String text) = switch (repo.issue) {
      MarketIssue.offline => (
        Icons.cloud_off_rounded,
        scheme.onSurfaceVariant,
        'Ngoại tuyến · đang hiện bản lưu${repo.loadedAt == null ? '' : ' lúc ${Fmt.dateTime(repo.loadedAt!)}'}',
      ),
      MarketIssue.unsupported => (Icons.info_outline_rounded, scheme.onSurfaceVariant, 'Máy chủ chưa hỗ trợ Thị trường'),
      MarketIssue.needLogin => (Icons.lock_outline_rounded, scheme.onSurfaceVariant, 'Đăng nhập để cập nhật giá'),
      MarketIssue.error => (Icons.error_outline_rounded, AppColors.expense, 'Không tải được: ${repo.errorText ?? 'lỗi máy chủ'}'),
      MarketIssue.none when stale => (
        Icons.history_rounded,
        AppColors.warning,
        'Dữ liệu cũ${newest == null ? '' : ' · lấy được lần cuối ${Fmt.dateTime(newest)}'}',
      ),
      MarketIssue.none when srcErr => (
        Icons.sync_problem_rounded,
        AppColors.warning,
        'Nguồn đang lỗi · giá lấy lúc ${newest == null ? '—' : Fmt.dateTime(newest)}',
      ),
      _ => (
        Icons.check_circle_outline_rounded,
        scheme.onSurfaceVariant,
        newest == null
            ? (auto ? 'Chưa có dữ liệu' : 'Chưa có giá · quản trị viên nhập theo công bố chính thức (không tự lấy)')
            : 'Cập nhật lúc ${Fmt.dateTime(newest)}${auto && cfg != null ? ' · tự lấy lại mỗi ${cfg.intervalMinutes} phút' : ' · do quản trị viên nhập'}',
      ),
    };
    return AnimatedSwitcher(
      duration: Motion.d(context, const Duration(milliseconds: 220)),
      child: Row(
        key: ValueKey(text),
        children: [
          Icon(icon, size: 16, color: color),
          const SizedBox(width: 6),
          Expanded(
            child: Text(text, style: TextStyle(fontSize: 12.5, color: color)),
          ),
        ],
      ),
    );
  }
}

class _ListHeader extends StatelessWidget {
  const _ListHeader({required this.kind, required this.baseCode, required this.group});
  final String kind;
  final String baseCode;
  final MarketGroup group;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final text = kind == MarketKinds.fx
        ? (baseCode == 'VND' ? 'Giá 1 đơn vị ngoại tệ tính bằng VND' : 'Tỷ giá tham chiếu tính chéo theo $baseCode')
        : kind == MarketKinds.gold
        ? 'Giá VND/${marketUnitLabel(group.displayUnit ?? 'luong')} · Mua vào: doanh nghiệp mua của khách · Bán ra: doanh nghiệp bán cho khách'
        : 'Giá bán lẻ theo vùng của nguồn · VND/lít (mazut VND/kg)';
    return Padding(
      padding: const EdgeInsets.fromLTRB(4, 0, 4, 6),
      child: Text(text, style: TextStyle(fontSize: 12, color: scheme.onSurfaceVariant)),
    );
  }
}

/// Mũi tên + dấu + phần trăm: không chỉ dựa vào màu.
class MarketChange extends StatelessWidget {
  const MarketChange({super.key, required this.quote, this.compact = false});
  final MarketQuote? quote;
  final bool compact;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final c = quote?.change;
    final pct = quote?.changePct;
    if (c == null || pct == null) {
      return Semantics(
        label: 'Chưa có kỳ trước để so sánh',
        child: Text('—', style: TextStyle(fontSize: 12, color: scheme.onSurfaceVariant)),
      );
    }
    final flat = c.abs() < 1e-12;
    final up = c > 0;
    final color = flat ? scheme.onSurfaceVariant : (up ? AppColors.income : AppColors.expense);
    final arrow = flat ? '■' : (up ? '▲' : '▼');
    final sign = flat ? '' : (up ? '+' : '−');
    final p = Fmt.money(pct.abs(), symbol: '', decimals: 2).trim();
    final text = compact ? '$arrow $sign$p%' : '$arrow $sign${marketPrice(c.abs())} ($sign$p%)';
    return Semantics(
      label: flat ? 'Không đổi so với kỳ trước' : '${up ? 'Tăng' : 'Giảm'} $p phần trăm so với kỳ trước',
      child: ExcludeSemantics(
        child: Text(
          text,
          style: TextStyle(fontSize: 12, fontWeight: FontWeight.w600, color: color),
        ),
      ),
    );
  }
}

class _CodeBadge extends StatelessWidget {
  const _CodeBadge(this.text, {this.kind = MarketKinds.fx});
  final String text;
  final String kind;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Container(
      width: 48,
      padding: const EdgeInsets.symmetric(vertical: 7),
      alignment: Alignment.center,
      decoration: BoxDecoration(color: scheme.primary.withValues(alpha: 0.10), borderRadius: BorderRadius.circular(10)),
      child: kind == MarketKinds.fx
          ? FittedBox(
              child: Text(
                text,
                style: TextStyle(fontWeight: FontWeight.w800, fontSize: 12, color: scheme.primary),
              ),
            )
          : Icon(_kindIcon(kind), size: 18, color: scheme.primary),
    );
  }
}

class _InstrumentRow extends StatelessWidget {
  const _InstrumentRow({
    super.key,
    required this.inst,
    required this.quotes,
    this.upcoming = const {},
    required this.preferred,
    required this.baseCode,
    required this.onTap,
  });
  final MarketInstrument inst;
  final Map<String, MarketQuote> quotes;
  final Map<String, MarketQuote> upcoming;
  final String preferred;
  final String baseCode;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final wide = MediaQuery.sizeOf(context).width >= 420 && MediaQuery.textScalerOf(context).scale(1) < 1.4;
    // Màn rộng: hai cột Mua CK / Bán; màn hẹp hoặc chữ lớn: một cột (loại giá ưu tiên), bấm để xem đủ
    final cross = quotes.values.any((q) => q.cross);
    final sides = cross
        ? ['reference']
        : wide && inst.sides.length > 1
        ? [if (inst.sides.contains('buyTransfer')) 'buyTransfer' else inst.sides.first, if (inst.sides.contains('sell')) 'sell' else inst.sides.last]
        : [quotes.containsKey(preferred) ? preferred : (inst.sides.where(quotes.containsKey).firstOrNull ?? preferred)];
    return AppCard(
      onTap: onTap,
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
      child: Row(
        children: [
          _CodeBadge(inst.code, kind: inst.kind),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  inst.name,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(fontWeight: FontWeight.w600),
                ),
                const SizedBox(height: 2),
                Text(
                  [
                    inst.sourceName,
                    if (inst.region != null) _regionText(inst),
                    if (inst.kind != MarketKinds.fx) _unitText(inst),
                    if (!inst.active) 'ngừng niêm yết',
                  ].join(' · '),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(fontSize: 11.5, color: scheme.onSurfaceVariant),
                ),
                if (upcoming.values.firstOrNull case final u?)
                  Padding(
                    padding: const EdgeInsets.only(top: 2),
                    child: Text(
                      'Sắp áp dụng: ${marketPrice(u.value)} từ ${u.effectiveAt == null ? '—' : Fmt.dateTime(u.effectiveAt!)}',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(fontSize: 11.5, fontWeight: FontWeight.w600, color: AppColors.warning),
                    ),
                  ),
              ],
            ),
          ),
          for (final s in sides) ...[
            const SizedBox(width: 10),
            ConstrainedBox(
              constraints: const BoxConstraints(minWidth: 78),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.end,
                children: [
                  Text(cross ? 'Tham chiếu' : marketSideLabel(s, short: true), style: TextStyle(fontSize: 10.5, color: scheme.onSurfaceVariant)),
                  Text(
                    quotes[s] == null ? '—' : marketPrice(quotes[s]!.value),
                    style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 15, fontFeatures: [FontFeature.tabularFigures()]),
                  ),
                  MarketChange(quote: quotes[s], compact: true),
                ],
              ),
            ),
          ],
        ],
      ),
    );
  }
}

class _NoData extends StatelessWidget {
  const _NoData({required this.repo});
  final MarketRepository repo;

  @override
  Widget build(BuildContext context) {
    if (repo.loading) return const Center(child: CircularProgressIndicator());
    return switch (repo.issue) {
      MarketIssue.offline => const EmptyState(icon: Icons.cloud_off_rounded, title: 'Chưa có dữ liệu trên máy', subtitle: 'Kết nối mạng để tải giá lần đầu'),
      MarketIssue.unsupported => const EmptyState(
        icon: Icons.update_rounded,
        title: 'Máy chủ chưa có Thị trường',
        subtitle: 'Máy chủ đang chạy phiên bản cũ. Tính năng sẽ có khi máy chủ được cập nhật.',
      ),
      MarketIssue.needLogin => EmptyState(
        icon: Icons.lock_outline_rounded,
        title: 'Cần đăng nhập',
        subtitle: 'Giá thị trường được máy chủ cập nhật — đăng nhập để xem',
        action: FilledButton(onPressed: () => context.push('/login'), child: const Text('Đăng nhập')),
      ),
      _ => EmptyState(
        icon: Icons.error_outline_rounded,
        title: 'Chưa tải được dữ liệu',
        subtitle: repo.errorText,
        action: OutlinedButton(onPressed: () => repo.refresh(force: true), child: const Text('Thử lại')),
      ),
    };
  }
}

class _Unavailable extends StatelessWidget {
  const _Unavailable({required this.group, required this.kind});
  final MarketGroup? group;
  final String kind;

  @override
  Widget build(BuildContext context) {
    final url = group?.officialUrl;
    return EmptyState(
      icon: _kindIcon(kind),
      title: '${MarketKinds.labels[kind]} chưa khả dụng',
      subtitle: group?.note ?? 'Máy chủ chưa công bố nhóm này',
      action: url == null
          ? null
          : Column(
              children: [
                Text('Xem giá chính thức tại', style: TextStyle(fontSize: 12, color: Theme.of(context).colorScheme.onSurfaceVariant)),
                const SizedBox(height: 4),
                SelectableText(
                  url,
                  textAlign: TextAlign.center,
                  style: const TextStyle(fontWeight: FontWeight.w600),
                ),
                TextButton.icon(
                  onPressed: () {
                    Clipboard.setData(ClipboardData(text: url));
                    ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Đã chép địa chỉ')));
                  },
                  icon: const Icon(Icons.copy_rounded, size: 16),
                  label: const Text('Chép địa chỉ'),
                ),
              ],
            ),
    );
  }
}

class _Footer extends StatelessWidget {
  const _Footer({required this.config, required this.group});
  final MarketConfig? config;
  final MarketGroup? group;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final style = TextStyle(fontSize: 11.5, color: scheme.onSurfaceVariant);
    final used = {for (final i in group?.instruments ?? const <MarketInstrument>[]) i.source};
    final srcs = [for (final k in used) ?config?.source(k)];
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (group != null && group!.missing.isNotEmpty)
          Text(
            group!.kind == MarketKinds.fx ? 'Chưa có nguồn hợp lệ cho: ${group!.missing.join(', ')}' : 'Chưa có giá: ${group!.missing.join(', ')}',
            style: style,
          ),
        for (final s in srcs)
          Padding(
            padding: const EdgeInsets.only(top: 4),
            child: Text([s.name, if (s.attribution != null) s.attribution!, if (s.url != null) s.url!].join(' · '), style: style),
          ),
        Padding(
          padding: const EdgeInsets.only(top: 6),
          child: Text('Giá công khai để tham khảo, không phải khuyến nghị đầu tư. Không thay đổi tỷ giá hạch toán trong Tiền tệ.', style: style),
        ),
      ],
    );
  }
}

// ───────────────────────────── Chi tiết ─────────────────────────────

class MarketDetailPage extends ConsumerStatefulWidget {
  const MarketDetailPage({super.key, required this.id});
  final String id;

  @override
  ConsumerState<MarketDetailPage> createState() => _MarketDetailPageState();
}

class _MarketDetailPageState extends ConsumerState<MarketDetailPage> {
  String? _side;
  int _days = 30;
  MarketHistory? _history;
  String? _historyError;
  bool _loadingHistory = false;
  int _gen = 0;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => _load());
  }

  Future<void> _load() async {
    final repo = ref.read(marketProvider);
    final inst = repo.config?.instrument(widget.id);
    if (inst == null) return;
    final cross = repo.latest?.of(inst.id).values.any((q) => q.cross) ?? false;
    final side =
        _side ?? (inst.sides.contains(repo.config!.group(inst.kind)?.preferredSide) ? repo.config!.group(inst.kind)!.preferredSide : inst.sides.firstOrNull);
    if (side == null) return;
    final gen = ++_gen;
    setState(() {
      _side = side;
      _loadingHistory = true;
      _historyError = null;
    });
    try {
      // Tỷ giá chéo không có lịch sử riêng → biểu đồ dùng chuỗi gốc VND của nguồn (ghi rõ)
      final h = await repo.history(inst.id, cross && !inst.sides.contains(side) ? inst.sides.first : side, _days);
      if (!mounted || gen != _gen) return; // đã đổi loại giá / khoảng → bỏ kết quả cũ
      setState(() {
        _history = h;
        _loadingHistory = false;
      });
    } catch (e) {
      if (!mounted || gen != _gen) return;
      setState(() {
        _historyError = e.toString();
        _loadingHistory = false;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final repo = ref.watch(marketProvider);
    final inst = repo.config?.instrument(widget.id);
    if (inst == null) {
      return Scaffold(
        appBar: AppBar(title: const Text('Thị trường')),
        body: const EmptyState(icon: Icons.search_off_rounded, title: 'Mã này không còn được công bố'),
      );
    }
    final quotes = repo.latest?.of(inst.id) ?? const {};
    final src = repo.config!.source(inst.source);
    final scheme = Theme.of(context).colorScheme;
    final cross = quotes.values.any((q) => q.cross);
    final shownSides = cross ? ['reference'] : inst.sides;
    return Scaffold(
      appBar: AppBar(title: Text(inst.kind == MarketKinds.fx ? '${inst.code} · ${inst.name}' : inst.name)),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(16, 8, 16, 32),
        children: [
          AppCard(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Row(
                  children: [
                    _CodeBadge(inst.code, kind: inst.kind),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(inst.sourceName, style: const TextStyle(fontWeight: FontWeight.w700)),
                          Text(
                            [
                              if (inst.kind == MarketKinds.fx)
                                cross ? '1 ${inst.code} = ? ${repo.config!.baseCode}' : '1 ${inst.code} = ? VND'
                              else
                                _unitText(inst),
                              if (inst.region != null) _regionText(inst),
                              if (inst.nativeUnit != inst.unit) 'nguồn niêm yết theo ${marketUnitLabel(inst.nativeUnit)}, quy đổi 1 lượng = 10 chỉ = 37,5 g',
                              if (inst.unitFactor != 1) 'nguồn niêm yết theo ${inst.unitFactor.toStringAsFixed(0)} đơn vị',
                            ].join(' · '),
                            style: TextStyle(fontSize: 12, color: scheme.onSurfaceVariant),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 12),
                for (final s in shownSides)
                  Padding(
                    padding: const EdgeInsets.symmetric(vertical: 6),
                    child: Row(
                      children: [
                        Expanded(child: Text(cross ? 'Tham chiếu (tính chéo)' : marketSideLabel(s))),
                        Column(
                          crossAxisAlignment: CrossAxisAlignment.end,
                          children: [
                            Text(
                              quotes[s] == null ? '—' : marketPrice(quotes[s]!.value),
                              style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 17, fontFeatures: [FontFeature.tabularFigures()]),
                            ),
                            MarketChange(quote: quotes[s]),
                          ],
                        ),
                      ],
                    ),
                  ),
                if (inst.kind == MarketKinds.gold && quotes['buy'] != null && quotes['sell'] != null)
                  Padding(
                    padding: const EdgeInsets.symmetric(vertical: 6),
                    child: Row(
                      children: [
                        const Expanded(child: Text('Chênh lệch mua – bán')),
                        Text(
                          marketPrice(quotes['sell']!.value - quotes['buy']!.value),
                          style: const TextStyle(fontWeight: FontWeight.w700, fontFeatures: [FontFeature.tabularFigures()]),
                        ),
                      ],
                    ),
                  ),
                for (final u in (repo.latest?.upcomingOf(inst.id) ?? const <String, MarketQuote>{}).values)
                  Container(
                    margin: const EdgeInsets.only(top: 6),
                    padding: const EdgeInsets.all(10),
                    decoration: BoxDecoration(color: AppColors.warning.withValues(alpha: 0.12), borderRadius: BorderRadius.circular(12)),
                    child: Row(
                      children: [
                        const Icon(Icons.schedule_rounded, size: 18, color: AppColors.warning),
                        const SizedBox(width: 8),
                        Expanded(
                          child: Text(
                            'Sắp áp dụng (${marketSideLabel(u.side).toLowerCase()}): ${marketPrice(u.value)} ${_unitText(inst)} '
                            'từ ${u.effectiveAt == null ? '—' : Fmt.dateTime(u.effectiveAt!)}. Giá hiện hành giữ nguyên tới lúc đó.',
                            style: const TextStyle(fontSize: 12.5),
                          ),
                        ),
                      ],
                    ),
                  ),
                if (quotes.values.firstOrNull case final q?) ...[
                  const Divider(height: 18),
                  Text(_asOfText(q), style: TextStyle(fontSize: 12, color: scheme.onSurfaceVariant)),
                  if (q.previousAt != null)
                    Text(
                      'So với kỳ trước: ${Fmt.dateTime(q.previousAt!)} (cùng nguồn, cùng loại giá)',
                      style: TextStyle(fontSize: 12, color: scheme.onSurfaceVariant),
                    ),
                  if (q.stale) Text('Dữ liệu cũ — nguồn chưa cập nhật lại', style: const TextStyle(fontSize: 12, color: AppColors.warning)),
                  if (inst.isReference)
                    Text('Tỷ giá tham chiếu, không phải giá giao dịch ngân hàng', style: TextStyle(fontSize: 12, color: scheme.onSurfaceVariant)),
                  if (inst.manual)
                    Text(
                      'Quản trị viên nhập theo bảng công bố của ${inst.sourceName} — đối chiếu trang chính thức trước khi giao dịch',
                      style: TextStyle(fontSize: 12, color: scheme.onSurfaceVariant),
                    ),
                ],
              ],
            ),
          ).fx().fadeIn(duration: 300.ms).slideY(begin: 0.03, curve: Curves.easeOutCubic),
          const SizedBox(height: 12),
          _ChartCard(
            inst: inst,
            sides: inst.sides,
            side: _side,
            days: _days,
            history: _history,
            loading: _loadingHistory,
            error: _historyError,
            sourceName: inst.sourceName,
            crossNote: cross,
            onSide: (s) {
              _side = s;
              _load();
            },
            onDays: (d) {
              _days = d;
              _load();
            },
          ),
          if (inst.kind == MarketKinds.fx && quotes.isNotEmpty) ...[
            const SizedBox(height: 12),
            _Converter(inst: inst, quotes: quotes, baseCode: cross ? repo.config!.baseCode : 'VND'),
          ],
          if (inst.kind == MarketKinds.fuel && inst.unit == 'lit' && quotes['retail'] != null) ...[
            const SizedBox(height: 12),
            FuelCostCalculator(inst: inst, quote: quotes['retail']!),
          ],
          if (src?.attribution != null || src?.url != null) ...[
            const SizedBox(height: 12),
            Text(
              [if (src!.attribution != null) src.attribution!, if (src.url != null) src.url!].join(' · '),
              style: TextStyle(fontSize: 11.5, color: scheme.onSurfaceVariant),
            ),
          ],
        ],
      ),
    );
  }
}

class _ChartCard extends StatelessWidget {
  const _ChartCard({
    required this.inst,
    required this.sides,
    required this.side,
    required this.days,
    required this.history,
    required this.loading,
    required this.error,
    required this.sourceName,
    required this.crossNote,
    required this.onSide,
    required this.onDays,
  });
  final MarketInstrument inst;
  final List<String> sides;
  final String? side;
  final int days;
  final MarketHistory? history;
  final bool loading;
  final String? error;
  final String sourceName;
  final bool crossNote;
  final ValueChanged<String> onSide;
  final ValueChanged<int> onDays;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final pts = history?.points ?? const <MarketPoint>[];
    final color = scheme.primary;
    Widget body;
    if (loading && history == null) {
      body = const Center(child: CircularProgressIndicator());
    } else if (error != null && history == null) {
      body = Center(
        child: Text(
          'Không tải được lịch sử\n$error',
          textAlign: TextAlign.center,
          style: TextStyle(color: scheme.onSurfaceVariant, fontSize: 12.5),
        ),
      );
    } else if (pts.length < 2) {
      // 0 hoặc 1 điểm: không vẽ đường giả
      body = Center(
        child: Text(
          pts.isEmpty
              ? 'Chưa có lịch sử trong khoảng này.\nLịch sử chỉ gồm các lần giá thật thay đổi.'
              : 'Mới có 1 điểm giá (${marketPrice(pts.first.value)} lúc ${Fmt.dateTime(pts.first.at)}).\nCần ít nhất 2 điểm để vẽ biểu đồ.',
          textAlign: TextAlign.center,
          style: TextStyle(color: scheme.onSurfaceVariant, fontSize: 12.5),
        ),
      );
    } else {
      final t0 = pts.first.at.millisecondsSinceEpoch.toDouble();
      final spots = [for (final p in pts) FlSpot((p.at.millisecondsSinceEpoch - t0) / 3.6e6, p.value)];
      final minY = pts.map((p) => p.value).reduce((a, b) => a < b ? a : b);
      final maxY = pts.map((p) => p.value).reduce((a, b) => a > b ? a : b);
      final pad = (maxY - minY).abs() < 1e-9 ? (maxY.abs() * 0.01 + 1e-6) : (maxY - minY) * 0.12;
      body = LineChart(
        LineChartData(
          minY: minY - pad,
          maxY: maxY + pad,
          gridData: const FlGridData(show: false),
          borderData: FlBorderData(show: false),
          titlesData: const FlTitlesData(show: false),
          lineTouchData: LineTouchData(
            touchTooltipData: LineTouchTooltipData(
              fitInsideHorizontally: true,
              getTooltipItems: (spots) => [
                for (final s in spots)
                  LineTooltipItem(
                    '${Fmt.dateTime(pts[s.spotIndex].at)}${pts[s.spotIndex].baseline ? ' (đầu kỳ)' : ''}\n'
                    '${marketPrice(s.y)} ${history!.currency}/${marketUnitLabel(history!.unit)}\n$sourceName · ${marketSideLabel(history!.side)}',
                    const TextStyle(color: Colors.white, fontWeight: FontWeight.w700, fontSize: 11.5),
                  ),
              ],
            ),
          ),
          lineBarsData: [
            LineChartBarData(
              spots: spots,
              // Giá giữ nguyên cho tới lần đổi kế tiếp → bậc thang, không nội suy đường cong giữa hai lần công bố
              isStepLineChart: true,
              color: color,
              barWidth: 2.5,
              dotData: FlDotData(show: true, checkToShowDot: (spot, bar) => spots.length <= 40 || spot == bar.spots.last),
              belowBarData: BarAreaData(
                show: true,
                gradient: LinearGradient(
                  colors: [color.withValues(alpha: 0.18), color.withValues(alpha: 0)],
                  begin: Alignment.topCenter,
                  end: Alignment.bottomCenter,
                ),
              ),
            ),
          ],
        ),
        duration: Motion.d(context, const Duration(milliseconds: 420)),
        curve: Curves.easeOutCubic,
      );
    }
    return AppCard(
      padding: const EdgeInsets.fromLTRB(16, 14, 16, 12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              const Expanded(
                child: Text('Lịch sử', style: TextStyle(fontWeight: FontWeight.w800, fontSize: 16)),
              ),
              if (loading && history != null) const SizedBox(width: 14, height: 14, child: CircularProgressIndicator(strokeWidth: 2)),
            ],
          ),
          if (sides.length > 1) ...[
            const SizedBox(height: 8),
            Wrap(
              spacing: 6,
              runSpacing: 6,
              children: [
                for (final s in sides)
                  ChoiceChip(
                    label: Text(marketSideLabel(s, short: true)),
                    selected: s == side,
                    showCheckmark: false,
                    visualDensity: VisualDensity.compact,
                    onSelected: (_) {
                      Haptic.selectionClick();
                      onSide(s);
                    },
                  ),
              ],
            ),
          ],
          const SizedBox(height: 8),
          SizedBox(
            height: 170,
            child: AnimatedSwitcher(
              duration: Motion.d(context, const Duration(milliseconds: 250)),
              child: KeyedSubtree(key: ValueKey('$side$days${pts.length < 2}'), child: body),
            ),
          ),
          const SizedBox(height: 8),
          Wrap(
            spacing: 6,
            children: [
              for (final d in const [7, 30, 90, 365])
                ChoiceChip(
                  label: Text(d == 365 ? '1 năm' : '$d ngày'),
                  selected: d == days,
                  showCheckmark: false,
                  visualDensity: VisualDensity.compact,
                  onSelected: (_) {
                    Haptic.selectionClick();
                    onDays(d);
                  },
                ),
            ],
          ),
          const SizedBox(height: 4),
          Text(
            [
              'Chỉ điểm giá thật, không nội suy',
              if (history?.downsampled == true) 'đã rút gọn: điểm cuối mỗi ngày',
              if (crossNote) 'biểu đồ theo giá gốc VND của nguồn',
            ].join(' · '),
            style: TextStyle(fontSize: 11, color: scheme.onSurfaceVariant),
          ),
        ],
      ),
    );
  }
}

/// Máy tính quy đổi hai chiều — chỉ tính thử, không tạo giao dịch, không lưu gì.
class _Converter extends StatefulWidget {
  const _Converter({required this.inst, required this.quotes, required this.baseCode});
  final MarketInstrument inst;
  final Map<String, MarketQuote> quotes;
  final String baseCode;

  @override
  State<_Converter> createState() => _ConverterState();
}

class _ConverterState extends State<_Converter> {
  final _a = TextEditingController(text: '1');
  final _b = TextEditingController();
  late String _side = widget.quotes.containsKey('sell') ? 'sell' : widget.quotes.keys.first;
  bool _editingB = false;

  double? get _rate => widget.quotes[_side]?.value;

  static double? _parse(String s) => double.tryParse(s.replaceAll('.', '').replaceAll(' ', '').replaceAll(',', '.'));

  @override
  void initState() {
    super.initState();
    _recalc();
  }

  @override
  void dispose() {
    _a.dispose();
    _b.dispose();
    super.dispose();
  }

  void _recalc() {
    final r = _rate;
    if (r == null || r <= 0) return;
    if (_editingB) {
      final v = _parse(_b.text);
      _a.text = v == null ? '' : marketPrice(v / r);
    } else {
      final v = _parse(_a.text);
      _b.text = v == null ? '' : marketPrice(v * r);
    }
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final q = widget.quotes[_side];
    return AppCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          const Text('Quy đổi thử', style: TextStyle(fontWeight: FontWeight.w800, fontSize: 16)),
          if (widget.quotes.length > 1) ...[
            const SizedBox(height: 8),
            Wrap(
              spacing: 6,
              children: [
                for (final s in widget.quotes.keys)
                  ChoiceChip(
                    label: Text(marketSideLabel(s, short: true)),
                    selected: s == _side,
                    showCheckmark: false,
                    visualDensity: VisualDensity.compact,
                    onSelected: (_) => setState(() {
                      _side = s;
                      _recalc();
                    }),
                  ),
              ],
            ),
          ],
          const SizedBox(height: 10),
          Row(
            children: [
              Expanded(
                child: TextField(
                  controller: _a,
                  keyboardType: const TextInputType.numberWithOptions(decimal: true),
                  decoration: InputDecoration(isDense: true, suffixText: widget.inst.code, labelText: widget.inst.code),
                  onChanged: (_) => setState(() {
                    _editingB = false;
                    _recalc();
                  }),
                ),
              ),
              const Padding(padding: EdgeInsets.symmetric(horizontal: 8), child: Icon(Icons.swap_horiz_rounded)),
              Expanded(
                child: TextField(
                  controller: _b,
                  keyboardType: const TextInputType.numberWithOptions(decimal: true),
                  decoration: InputDecoration(isDense: true, suffixText: widget.baseCode, labelText: widget.baseCode),
                  onChanged: (_) => setState(() {
                    _editingB = true;
                    _recalc();
                  }),
                ),
              ),
            ],
          ),
          const SizedBox(height: 6),
          Text(
            q == null
                ? ''
                : 'Theo giá ${marketSideLabel(_side).toLowerCase()} của ${widget.inst.sourceName} · ${_asOfText(q)}. Chỉ tính thử, không tạo giao dịch.',
            style: TextStyle(fontSize: 11.5, color: scheme.onSurfaceVariant),
          ),
        ],
      ),
    );
  }
}

/// Máy tính chi phí nhiên liệu — chỉ tính thử: số lít × đơn giá, hoặc quãng đường × mức tiêu hao. Không tạo giao dịch, không lưu.
class FuelCostCalculator extends StatefulWidget {
  const FuelCostCalculator({super.key, required this.inst, required this.quote});
  final MarketInstrument inst;
  final MarketQuote quote;

  @override
  State<FuelCostCalculator> createState() => _FuelCostCalculatorState();
}

class _FuelCostCalculatorState extends State<FuelCostCalculator> {
  bool _byDistance = false;
  final _liters = TextEditingController(text: '20');
  final _km = TextEditingController(text: '100');
  final _per100 = TextEditingController(text: '6');

  static double? _parse(String s) => double.tryParse(s.replaceAll(' ', '').replaceAll(',', '.'));

  @override
  void dispose() {
    _liters.dispose();
    _km.dispose();
    _per100.dispose();
    super.dispose();
  }

  double? get _litersValue {
    if (!_byDistance) return _parse(_liters.text);
    final km = _parse(_km.text), per = _parse(_per100.text);
    return km == null || per == null ? null : FuelMath.litersFor(km, per);
  }

  Widget _field(TextEditingController c, String label, String suffix) => Expanded(
    child: TextField(
      controller: c,
      keyboardType: const TextInputType.numberWithOptions(decimal: true),
      decoration: InputDecoration(isDense: true, labelText: label, suffixText: suffix),
      onChanged: (_) => setState(() {}),
    ),
  );

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final l = _litersValue;
    final cost = l == null || l < 0 ? null : FuelMath.cost(l, widget.quote.value);
    return AppCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          const Text('Tính chi phí nhiên liệu', style: TextStyle(fontWeight: FontWeight.w800, fontSize: 16)),
          const SizedBox(height: 8),
          SegmentTabs<bool>(
            value: _byDistance,
            values: const [false, true],
            labels: const ['Theo số lít', 'Theo quãng đường'],
            icons: const [Icons.local_gas_station_rounded, Icons.route_rounded],
            height: 40,
            onChanged: (v) {
              Haptic.selectionClick();
              setState(() => _byDistance = v);
            },
          ),
          const SizedBox(height: 10),
          Row(
            children: _byDistance
                ? [_field(_km, 'Quãng đường', 'km'), const SizedBox(width: 10), _field(_per100, 'Tiêu hao', 'lít/100km')]
                : [_field(_liters, 'Số lít', 'lít')],
          ),
          const SizedBox(height: 12),
          Row(
            children: [
              Expanded(
                child: Text(
                  l == null ? '—' : '${marketPrice(l)} lít × ${marketPrice(widget.quote.value)}',
                  style: TextStyle(fontSize: 12.5, color: scheme.onSurfaceVariant),
                ),
              ),
              AnimatedSwitcher(
                duration: Motion.d(context, const Duration(milliseconds: 200)),
                child: Text(
                  cost == null ? '—' : '${marketPrice(cost)} ${widget.quote.currency}',
                  key: ValueKey(cost?.round()),
                  style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 18, fontFeatures: [FontFeature.tabularFigures()]),
                ),
              ),
            ],
          ),
          const SizedBox(height: 6),
          Text(
            'Theo giá bán lẻ ${widget.inst.name}${widget.inst.region == null ? '' : ' ${_regionText(widget.inst)}'} · ${_asOfText(widget.quote)}. '
            'Chỉ tính thử, không tạo giao dịch.',
            style: TextStyle(fontSize: 11.5, color: scheme.onSurfaceVariant),
          ),
        ],
      ),
    );
  }
}

// ───────────────────────────── Trang chủ ─────────────────────────────

/// Khối thị trường trên trang chủ: bật/tắt, thứ tự, số dòng theo cấu hình MÁY CHỦ (không có công tắc trong Cấu hình trang chủ).
/// [exclude]: mã ngoại tệ khối "Tỷ giá" (hạch toán) đang hiện → không nhân đôi.
class MarketHomeBlocks extends ConsumerStatefulWidget {
  const MarketHomeBlocks({super.key, required this.exclude, required this.interactive});
  final Set<String> exclude;
  final bool interactive;

  @override
  ConsumerState<MarketHomeBlocks> createState() => _MarketHomeBlocksState();
}

class _MarketHomeBlocksState extends ConsumerState<MarketHomeBlocks> {
  @override
  void initState() {
    super.initState();
    // Bản xem trước (Cấu hình trang chủ) không gọi mạng
    if (widget.interactive) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && services.api.isLoggedIn) ref.read(marketProvider).refresh();
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final m = ref.watch(marketProvider);
    final cfg = m.config;
    if (cfg == null || !cfg.enabled) return const SizedBox.shrink();
    final scheme = Theme.of(context).colorScheme;
    final out = <Widget>[];
    for (final b in cfg.home.where((b) => b.enabled && b.limit > 0)) {
      final g = cfg.group(b.kind);
      if (g == null || !g.available) continue;
      final items = g.instruments.where((i) => !(b.kind == MarketKinds.fx && widget.exclude.contains(i.code))).take(b.limit).toList();
      if (items.isEmpty) continue;
      out.add(
        SectionTitle(
          b.kind == MarketKinds.fx ? 'Tỷ giá thị trường' : (b.kind == MarketKinds.gold ? 'Giá vàng' : 'Giá xăng dầu'),
          trailing: TextButton(
            onPressed: widget.interactive
                ? () {
                    _lastKind = b.kind;
                    context.push('/market');
                  }
                : null,
            child: const Text('Chi tiết'),
          ),
        ),
      );
      out.add(
        AppCard(
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 4),
          child: Column(
            children: [
              for (final (i, inst) in items.indexed) ...[
                if (i > 0) Divider(height: 1, color: scheme.outlineVariant.withValues(alpha: 0.5)),
                InkWell(
                  onTap: widget.interactive ? () => context.push('/market/${Uri.encodeComponent(inst.id)}') : null,
                  child: Padding(
                    padding: const EdgeInsets.symmetric(vertical: 10),
                    child: Builder(
                      builder: (_) {
                        final q = m.latest?.primary(inst, g.preferredSide);
                        return Row(
                          children: [
                            _CodeBadge(inst.code, kind: inst.kind),
                            const SizedBox(width: 12),
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(
                                    inst.name,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: const TextStyle(fontWeight: FontWeight.w600),
                                  ),
                                  Text(
                                    [
                                      inst.sourceName,
                                      if (inst.region != null) _regionText(inst),
                                      if (q != null) (q.cross ? 'tham chiếu' : marketSideLabel(q.side, short: true).toLowerCase()),
                                      if (q?.stale ?? false) 'dữ liệu cũ',
                                    ].join(' · '),
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: TextStyle(fontSize: 11.5, color: scheme.onSurfaceVariant),
                                  ),
                                ],
                              ),
                            ),
                            Column(
                              crossAxisAlignment: CrossAxisAlignment.end,
                              children: [
                                Text(
                                  q == null ? '—' : marketPrice(q.value),
                                  style: const TextStyle(fontWeight: FontWeight.w800, fontFeatures: [FontFeature.tabularFigures()]),
                                ),
                                MarketChange(quote: q, compact: true),
                              ],
                            ),
                          ],
                        );
                      },
                    ),
                  ),
                ),
              ],
            ],
          ),
        ),
      );
    }
    if (out.isEmpty) return const SizedBox.shrink();
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: out);
  }
}
