// Thị trường: Tỷ giá / Vàng / Xăng dầu — chỉ đọc dữ liệu máy chủ công bố (danh sách, thứ tự, nguồn, loại giá do máy chủ quyết định).
// Tìm kiếm, chuyển tab, chọn khoảng biểu đồ chỉ là thao tác xem tạm thời, không lưu cấu hình.
import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_animate/flutter_animate.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/legacy.dart';
import 'package:go_router/go_router.dart';

import '../core/format.dart';
import '../core/motion.dart';
import '../core/theme.dart';
import '../core/app_style.dart';
import '../core/ui.dart';
import '../data/market.dart';
import '../data/session.dart';
import '../providers.dart';
import 'market_cards.dart';
import 'market_chart.dart';

final marketProvider = ChangeNotifierProvider<MarketRepository>((ref) => MarketRepository(services.api, services.store));

/// Tab đang xem (chỉ trong phiên, để quay lại vẫn đúng tab — không phải cấu hình).
String _lastKind = MarketKinds.fx;

/// Biểu đồ tổng quan: mã đang chọn theo tab, đang mở / thu gọn — chỉ trong phiên, không phải cấu hình.
final Map<String, String> _overviewPick = {};
bool _overviewOpen = true;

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

  Future<void> _fetchNow() async {
    Haptic.lightImpact();
    final messenger = ScaffoldMessenger.of(context);
    final msg = await ref.read(marketProvider).fetchNow();
    messenger.showSnackBar(SnackBar(content: Text(msg)));
  }

  Future<void> _openEntry() async {
    Haptic.lightImpact();
    await context.push('/admin/market');
    if (mounted) ref.read(marketProvider).refresh(force: true);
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
          // Chỉ nhóm có nguồn tự động mới có gì để lấy (nguồn nhập tay thì không)
          if (group != null && group.auto && services.api.isLoggedIn)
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
                    : marketTight(context)
                    ? IconButton(key: const ValueKey('btn'), onPressed: _fetchNow, tooltip: 'Lấy giá ngay', icon: const Icon(Icons.cloud_sync_rounded))
                    : TextButton.icon(
                        key: const ValueKey('btn'),
                        onPressed: _fetchNow,
                        icon: const Icon(Icons.cloud_sync_rounded, size: 20),
                        label: const Text('Lấy giá ngay'),
                      ),
              ),
            ),
          // Vàng / xăng: không có nguồn tự động hợp lệ — người có quyền nhập bảng giá theo công bố chính thức
          if (group != null && group.instruments.any((i) => i.manual) && ref.watch(sessionProvider).can(Perm.qtGiaThiTruong))
            Padding(
              padding: const EdgeInsets.only(right: 8),
              child: marketTight(context)
                  ? IconButton(onPressed: _openEntry, tooltip: 'Nhập giá', icon: const Icon(Icons.price_change_rounded))
                  : TextButton.icon(onPressed: _openEntry, icon: const Icon(Icons.price_change_rounded, size: 20), label: const Text('Nhập giá')),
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
                    icons: [for (final k in MarketKinds.all) marketKindIcon(k)],
                    height: 46,
                    onChanged: (k) {
                      Haptic.selectionClick();
                      // Tìm kiếm thuộc tab cũ → xoá có chủ đích, tab mới không bị trống bất ngờ
                      _debounce?.cancel();
                      _search.clear();
                      setState(() {
                        _kind = _lastKind = k;
                        _query = '';
                      });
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
            if (cfg == null && m.loading)
              SliverPadding(
                padding: const EdgeInsets.symmetric(horizontal: 16),
                sliver: SliverList.builder(
                  itemCount: 4,
                  itemBuilder: (_, i) => const Padding(padding: EdgeInsets.only(bottom: 12), child: MarketCardSkeleton()),
                ),
              )
            else if (cfg == null)
              SliverFillRemaining(hasScrollBody: false, child: _NoData(repo: m))
            else if (group == null || !group.available)
              SliverFillRemaining(
                hasScrollBody: false,
                child: _Unavailable(group: group, kind: _kind),
              )
            else ...[
              if (_query.isEmpty)
                SliverPadding(
                  padding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
                  sliver: SliverToBoxAdapter(
                    child: _Overview(repo: m, group: group, kind: _kind),
                  ),
                ),
              if (list.isEmpty)
                const SliverToBoxAdapter(
                  child: Padding(
                    padding: EdgeInsets.symmetric(vertical: 24),
                    child: EmptyState(icon: Icons.search_off_rounded, title: 'Không tìm thấy', subtitle: 'Thử mã khác, vd USD hoặc "yen"'),
                  ),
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
                    itemBuilder: (_, i) {
                      final card = MarketPriceCard(
                        key: ValueKey(list[i].id),
                        inst: list[i],
                        quotes: m.latest?.of(list[i].id) ?? const {},
                        upcoming: m.latest?.upcomingOf(list[i].id) ?? const {},
                        onTap: () => context.push('/market/${Uri.encodeComponent(list[i].id)}'),
                      );
                      // Chỉ vài thẻ đầu có hiệu ứng vào (danh sách dài không chờ hiệu ứng)
                      return Padding(padding: const EdgeInsets.only(bottom: 12), child: i < 6 ? card.stagger(i) : card);
                    },
                  ),
                ),
              ],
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
      // Nền trang trí toàn app phía sau → để Scaffold trong suốt theo khung route
      backgroundColor: BackdropSkin.decorated(context) ? null : scheme.surface,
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
    final auto = cfg?.group(kind)?.auto ?? false;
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
        newest == null ? 'Nguồn đang lỗi · chưa lấy được giá' : 'Nguồn đang lỗi · đang hiện giá lấy lúc ${Fmt.dateTime(newest)}',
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
      icon: marketKindIcon(kind),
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

class MarketDetailPage extends ConsumerWidget {
  const MarketDetailPage({super.key, required this.id});
  final String id;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final repo = ref.watch(marketProvider);
    final cfg = repo.config;
    final inst = cfg?.instrument(id);
    if (inst == null) {
      return Scaffold(
        appBar: AppBar(title: const Text('Thị trường')),
        body: const EmptyState(icon: Icons.search_off_rounded, title: 'Mã này không còn được công bố'),
      );
    }
    final quotes = repo.latest?.of(inst.id) ?? const {};
    final src = cfg!.source(inst.source);
    final scheme = Theme.of(context).colorScheme;
    final cross = quotes.values.any((q) => q.cross);
    final shownSides = cross ? const ['reference'] : inst.sides;
    final note = TextStyle(fontSize: 12, color: scheme.onSurfaceVariant);
    final q = [for (final s in shownSides) ?quotes[s]].firstOrNull ?? quotes.values.firstOrNull;
    return Scaffold(
      appBar: AppBar(title: Text(inst.kind == MarketKinds.fx ? '${inst.code} · ${inst.name}' : inst.name)),
      body: RefreshIndicator(
        onRefresh: () => ref.read(marketProvider).refresh(force: true),
        child: ListView(
          physics: const AlwaysScrollableScrollPhysics(),
          padding: const EdgeInsets.fromLTRB(16, 8, 16, 32),
          children: [
            AppCard(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      MarketCodeBadge(inst.code, kind: inst.kind),
                      const SizedBox(width: 12),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(inst.sourceName, style: const TextStyle(fontWeight: FontWeight.w700)),
                            Text(
                              [
                                if (inst.kind == MarketKinds.fx)
                                  cross ? 'Giá 1 ${inst.code} tính bằng ${cfg.baseCode}' : 'Giá 1 ${inst.code} tính bằng VND'
                                else
                                  marketUnitText(inst),
                                if (inst.region != null) marketRegionText(inst),
                                if (inst.nativeUnit != inst.unit) 'nguồn niêm yết theo ${marketUnitLabel(inst.nativeUnit)}, quy đổi 1 lượng = 10 chỉ = 37,5 g',
                                if (inst.unitFactor != 1) 'nguồn niêm yết theo ${inst.unitFactor.toStringAsFixed(0)} đơn vị',
                                if (!inst.active) 'ngừng niêm yết',
                              ].join(' · '),
                              style: note,
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 14),
                  MarketPriceGrid(sides: shownSides, quotes: quotes, cross: cross, big: true),
                  if (inst.kind == MarketKinds.gold && quotes['buy'] != null && quotes['sell'] != null) ...[
                    const SizedBox(height: 12),
                    Row(
                      children: [
                        const Expanded(child: Text('Chênh lệch mua – bán')),
                        Text(
                          marketPrice(quotes['sell']!.value - quotes['buy']!.value),
                          style: const TextStyle(fontWeight: FontWeight.w700, fontFeatures: [FontFeature.tabularFigures()]),
                        ),
                      ],
                    ),
                    Text('Chênh lệch giữa giá bán ra và mua vào cùng lúc, không phải lợi nhuận.', style: note),
                  ],
                  for (final u in repo.latest?.upcomingOf(inst.id).values ?? const <MarketQuote>[]) MarketUpcomingNote(quote: u, inst: inst, detail: true),
                  if (q != null) ...[
                    const Divider(height: 22),
                    Text(marketAsOfText(q), style: note),
                    if (q.previousAt != null) Text('Biến động so với kỳ trước: ${Fmt.dateTime(q.previousAt!)} (cùng nguồn, cùng loại giá)', style: note),
                    if (q.stale) const Text('Dữ liệu cũ, nguồn chưa cập nhật lại', style: TextStyle(fontSize: 12, color: AppColors.warning)),
                    if (inst.isReference) Text('Tỷ giá tham chiếu, không phải giá giao dịch ngân hàng', style: note),
                    if (inst.manual)
                      Text('Quản trị viên nhập theo bảng công bố của ${inst.sourceName}, đối chiếu trang chính thức trước khi giao dịch', style: note),
                  ] else ...[
                    const Divider(height: 22),
                    Text('Máy chủ chưa có giá cho mã này', style: note),
                  ],
                ],
              ),
            ).fx().fadeIn(duration: 300.ms).slideY(begin: 0.03, curve: Curves.easeOutCubic),
            const SizedBox(height: 12),
            if (inst.sides.isNotEmpty)
              MarketHistoryPanel(
                key: ValueKey('history:${inst.id}'),
                repo: repo,
                inst: inst,
                preferredSide: cfg.group(inst.kind)?.preferredSide ?? 'sell',
                cross: cross,
                baseCode: cfg.baseCode,
              ),
            if (inst.kind == MarketKinds.fx && quotes.isNotEmpty) ...[
              const SizedBox(height: 12),
              _Converter(inst: inst, quotes: quotes, baseCode: cross ? cfg.baseCode : 'VND'),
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
      ),
    );
  }
}

/// Biểu đồ tổng quan của tab: MỘT mã do người dùng chọn tạm (mặc định mã đầu tiên có giá theo thứ tự máy chủ), thu gọn được.
/// Chỉ tải lịch sử khi đang mở; không vẽ biểu đồ cho từng thẻ.
class _Overview extends StatefulWidget {
  const _Overview({required this.repo, required this.group, required this.kind});
  final MarketRepository repo;
  final MarketGroup group;
  final String kind;

  @override
  State<_Overview> createState() => _OverviewState();
}

class _OverviewState extends State<_Overview> {
  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final items = widget.group.instruments.where((i) => i.sides.isNotEmpty).toList();
    if (items.isEmpty) return const SizedBox.shrink();
    final latest = widget.repo.latest;
    final picked =
        items.where((i) => i.id == _overviewPick[widget.kind]).firstOrNull ??
        items.where((i) => latest?.of(i.id).isNotEmpty ?? false).firstOrNull ??
        items.first;
    final cross = latest?.of(picked.id).values.any((q) => q.cross) ?? false;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          children: [
            Expanded(
              child: Semantics(
                label: 'Chọn mã cho biểu đồ tổng quan',
                child: DropdownButtonHideUnderline(
                  child: DropdownButton<String>(
                    value: picked.id,
                    isExpanded: true,
                    borderRadius: BorderRadius.circular(14),
                    items: [
                      for (final i in items)
                        DropdownMenuItem(
                          value: i.id,
                          child: Text(
                            [if (i.kind == MarketKinds.fx) i.code, i.name, if (i.region != null) marketRegionText(i)].join(' · '),
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(fontWeight: FontWeight.w600),
                          ),
                        ),
                    ],
                    onChanged: (v) {
                      if (v == null) return;
                      Haptic.selectionClick();
                      setState(() => _overviewPick[widget.kind] = v);
                    },
                  ),
                ),
              ),
            ),
            IconButton(
              tooltip: _overviewOpen ? 'Thu gọn biểu đồ' : 'Mở biểu đồ',
              icon: AnimatedRotation(
                turns: _overviewOpen ? 0 : 0.5,
                duration: Motion.d(context, const Duration(milliseconds: 200)),
                child: Icon(Icons.expand_less_rounded, color: scheme.onSurfaceVariant),
              ),
              onPressed: () => setState(() => _overviewOpen = !_overviewOpen),
            ),
          ],
        ),
        AnimatedSize(
          duration: Motion.d(context, const Duration(milliseconds: 240)),
          curve: Curves.easeOutCubic,
          alignment: Alignment.topCenter,
          child: _overviewOpen
              ? MarketHistoryPanel(
                  key: ValueKey('overview:${picked.id}'),
                  repo: widget.repo,
                  inst: picked,
                  preferredSide: widget.group.preferredSide,
                  cross: cross,
                  baseCode: widget.repo.config?.baseCode ?? 'VND',
                  compact: true,
                  onOpenDetail: () => context.push('/market/${Uri.encodeComponent(picked.id)}'),
                )
              : const SizedBox(width: double.infinity),
        ),
      ],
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
                  decoration: InputDecoration(isDense: true, suffixText: widget.inst.code, labelText: widget.inst.code, hintText: 'Nhập số tiền'),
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
                  decoration: InputDecoration(isDense: true, suffixText: widget.baseCode, labelText: widget.baseCode, hintText: 'Nhập số tiền'),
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
                ? 'Loại giá này chưa có giá để quy đổi.'
                : 'Theo giá ${marketSideLabel(_side).toLowerCase()} của ${widget.inst.sourceName} · ${marketAsOfText(q)}. Chỉ tính thử, không tạo giao dịch.',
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
                  l == null ? (_byDistance ? 'Nhập quãng đường và mức tiêu hao' : 'Nhập số lít') : '${marketPrice(l)} lít × ${marketPrice(widget.quote.value)}',
                  style: TextStyle(fontSize: 12.5, color: scheme.onSurfaceVariant),
                ),
              ),
              AnimatedSwitcher(
                duration: Motion.d(context, const Duration(milliseconds: 200)),
                child: Text(
                  cost == null ? '' : '${marketPrice(cost)} ${widget.quote.currency}',
                  key: ValueKey(cost?.round()),
                  style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 18, fontFeatures: [FontFeature.tabularFigures()]),
                ),
              ),
            ],
          ),
          const SizedBox(height: 6),
          Text(
            'Theo giá bán lẻ ${widget.inst.name}${widget.inst.region == null ? '' : ' ${marketRegionText(widget.inst)}'} · ${marketAsOfText(widget.quote)}. '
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
/// [kind]: chỉ dựng một loại (fx / gold / fuel) — mỗi loại là một khối riêng trong Cấu hình trang chủ; null = mọi loại.
/// [gap]: khoảng cách phía trên, CHỈ thêm khi có nội dung (ẩn / máy chủ tắt → không để lại khoảng trống).
class MarketHomeBlocks extends ConsumerStatefulWidget {
  const MarketHomeBlocks({super.key, required this.exclude, required this.interactive, this.kind, this.gap = 0});
  final Set<String> exclude;
  final bool interactive;
  final String? kind;
  final double gap;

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
    for (final b in cfg.home.where((b) => b.enabled && b.limit > 0 && (widget.kind == null || b.kind == widget.kind))) {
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
                            MarketCodeBadge(inst.code, kind: inst.kind),
                            const SizedBox(width: 12),
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(
                                    inst.name,
                                    maxLines: 2,
                                    overflow: TextOverflow.ellipsis,
                                    style: const TextStyle(fontWeight: FontWeight.w600),
                                  ),
                                  Text(
                                    [
                                      inst.sourceName,
                                      if (inst.region != null) marketRegionText(inst),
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
                                q == null
                                    ? Text('Chưa có giá', style: TextStyle(fontSize: 13, color: scheme.onSurfaceVariant))
                                    : Text(
                                        marketPrice(q.value),
                                        style: const TextStyle(fontWeight: FontWeight.w800, fontFeatures: [FontFeature.tabularFigures()]),
                                      ),
                                MarketChangeLine(
                                  quote: q,
                                  sideLabel: q == null ? '' : marketCellLabel(q.side, cross: q.cross),
                                  fontSize: 11.5,
                                ),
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
    return Padding(
      padding: EdgeInsets.only(top: widget.gap),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: out),
    );
  }
}

/// Máy chủ có bật khối thị trường [kind] trên trang chủ không (máy chủ tắt luôn thắng công tắc người dùng).
bool marketHomeAvailable(MarketConfig? cfg, String kind) =>
    cfg != null && cfg.enabled && cfg.home.any((b) => b.kind == kind && b.enabled && b.limit > 0) && (cfg.group(kind)?.available ?? false);
