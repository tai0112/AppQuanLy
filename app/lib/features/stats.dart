import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../core/format.dart';
import '../core/motion.dart';
import '../core/theme.dart';
import '../core/ui.dart';
import '../data/models.dart';
import '../data/report/report_config.dart';
import '../data/report/report_engine.dart';
import '../providers.dart';
import 'date_range_sheet.dart';
import 'registry.dart';
import 'report/report_blocks.dart';
import 'report/report_pages.dart';
import 'report/report_widgets.dart';

/// Báo cáo & phân tích: 4 tab (Tổng quan / Danh mục / Dòng tiền / Tài khoản) dùng chung một bộ lọc.
/// Mỗi tab là danh sách khối có thể ẩn / hiện / sắp xếp (lưu trên máy theo tài khoản). Số liệu từ ReportEngine — nhớ kết quả
/// theo phiên bản dữ liệu nên đổi tab / cuộn không tính lại; chỉ tab đang mở được dựng.
class StatsPage extends ConsumerStatefulWidget {
  const StatsPage({super.key, this.initialMonth, this.initialType});
  final DateTime? initialMonth;

  /// Bấm cột Thu / Chi trên biểu đồ trang chủ → mở tab Danh mục với loại đó.
  final int? initialType;

  @override
  ConsumerState<StatsPage> createState() => _StatsPageState();
}

class _StatsPageState extends ConsumerState<StatsPage> with SingleTickerProviderStateMixin {
  late final tabs = TabController(length: 4, vsync: this, initialIndex: widget.initialType != null ? 1 : 0);
  late ReportFilter q = ReportFilter(anchor: widget.initialMonth ?? DateTime.now());
  late String owner = ref.read(sessionProvider).userId ?? '';
  late final repo = ReportConfigRepo(ref.read(storeProvider), owner);
  late ReportConfig cfg = repo.load();
  late bool hide = HomeLayout.of(ref.read(storeProvider)).hideMoney;

  @override
  void dispose() {
    tabs.dispose();
    super.dispose();
  }

  void _setFilter(ReportFilter n) {
    Haptic.selectionClick();
    setState(() => q = n);
  }

  void _saveCfg(ReportConfig c) {
    repo.save(c);
    if (mounted) setState(() => cfg = c);
  }

  void _toggleHide() {
    final store = ref.read(storeProvider);
    HomeLayout.of(store).copyWith(hideMoney: !hide).save(store);
    setState(() => hide = !hide);
  }

  // ── Kỳ ──
  String _label(ReportEngine e) {
    final p = e.period(q);
    String range() => '${Fmt.dateShort(p.from)} – ${Fmt.dateShort(p.to.subtract(const Duration(days: 1)))}';
    return switch (q.kind) {
      PeriodKind.month => 'Tháng ${Fmt.month(p.from)}',
      PeriodKind.week => 'Tuần ${range()}',
      PeriodKind.quarter => 'Quý ${(p.from.month - 1) ~/ 3 + 1}/${p.from.year}',
      PeriodKind.year => 'Năm ${p.from.year}',
      PeriodKind.custom => range(),
    };
  }

  void _shift(ReportEngine e, int d) {
    final p = e.period(q);
    switch (q.kind) {
      case PeriodKind.month:
        _setFilter(q.copyWith(anchor: d < 0 ? p.from.subtract(const Duration(days: 1)) : p.to));
      case PeriodKind.week:
        _setFilter(q.copyWith(anchor: DateTime(p.from.year, p.from.month, p.from.day + 7 * d)));
      case PeriodKind.quarter:
        _setFilter(q.copyWith(anchor: DateTime(p.from.year, p.from.month + 3 * d, 1)));
      case PeriodKind.year:
        _setFilter(q.copyWith(anchor: DateTime(p.from.year + d, 6, 1)));
      case PeriodKind.custom:
        final n = p.days * d;
        _setFilter(q.copyWith(from: () => DateTime(p.from.year, p.from.month, p.from.day + n), to: () => DateTime(p.to.year, p.to.month, p.to.day + n)));
    }
  }

  Future<void> _pickRange(ReportEngine e) async {
    final p = e.period(q);
    final r = await showDateRangeSheet(
      context,
      ref,
      initial: DateTimeRange(start: p.from, end: p.to.subtract(const Duration(days: 1))),
    );
    if (r == null || !mounted) return;
    final from = DateTime(r.start.year, r.start.month, r.start.day);
    _setFilter(q.copyWith(kind: PeriodKind.custom, anchor: from, from: () => from, to: () => DateTime(r.end.year, r.end.month, r.end.day + 1)));
  }

  // ── Bộ lọc phụ ──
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

  void _applySaved(Map json) {
    final f = ref.read(financeProvider);
    final v = validateFilter(
      ReportFilter.fromJson(json, today: DateTime.now()),
      accountIds: {for (final a in f.accounts) a.id},
      categoryIds: {for (final c in f.categories) c.id},
    );
    _setFilter(v.filter);
    if (v.dropped > 0) showToast(context, 'Đã bỏ ${v.dropped} tài khoản / danh mục không còn tồn tại');
  }

  Widget _filterBar(ReportEngine e) {
    final f = e.f;
    final scheme = Theme.of(context).colorScheme;
    final p = e.period(q);
    Widget kind(String label, PeriodKind k) => Padding(
      padding: const EdgeInsets.only(right: 6),
      child: ChoiceChip(
        label: Text(label),
        selected: q.kind == k,
        visualDensity: VisualDensity.compact,
        onSelected: (_) => _setFilter(
          q.copyWith(kind: k, anchor: q.kind == PeriodKind.custom ? p.actualTo.subtract(const Duration(days: 1)) : q.anchor, from: () => null, to: () => null),
        ),
      ),
    );
    final typeLabel = q.types.length == 2 ? 'Thu & chi' : (q.types.first == TxType.income ? 'Chỉ thu' : 'Chỉ chi');
    return Padding(
      padding: const EdgeInsets.fromLTRB(8, 4, 8, 0),
      child: Column(
        children: [
          Row(
            children: [
              IconButton(tooltip: 'Kỳ trước', onPressed: () => _shift(e, -1), icon: const Icon(Icons.chevron_left_rounded)),
              Expanded(
                child: InkWell(
                  borderRadius: BorderRadius.circular(12),
                  onTap: () => _pickRange(e),
                  child: Padding(
                    padding: const EdgeInsets.symmetric(vertical: 4),
                    child: Column(
                      children: [
                        FittedBox(
                          fit: BoxFit.scaleDown,
                          child: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Icon(q.kind == PeriodKind.custom ? Icons.date_range_rounded : Icons.event_note_rounded, size: 16, color: scheme.primary),
                              const SizedBox(width: 4),
                              AnimatedSwitcher(
                                duration: const Duration(milliseconds: 200),
                                child: Text(
                                  _label(e),
                                  key: ValueKey(_label(e)),
                                  style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 16),
                                ),
                              ),
                              Icon(Icons.arrow_drop_down_rounded, size: 20, color: scheme.onSurfaceVariant),
                            ],
                          ),
                        ),
                        if (q.kind == PeriodKind.custom) Text('${p.days} ngày', style: TextStyle(fontSize: 11, color: scheme.onSurfaceVariant)),
                      ],
                    ),
                  ),
                ),
              ),
              IconButton(tooltip: 'Kỳ sau', onPressed: () => _shift(e, 1), icon: const Icon(Icons.chevron_right_rounded)),
              if (q.kind == PeriodKind.custom)
                ActionChip(
                  visualDensity: VisualDensity.compact,
                  avatar: const Icon(Icons.close_rounded, size: 16),
                  label: const Text('Theo tháng'),
                  onPressed: () =>
                      _setFilter(q.copyWith(kind: PeriodKind.month, anchor: p.actualTo.subtract(const Duration(days: 1)), from: () => null, to: () => null)),
                ),
            ],
          ),
          SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 4),
            child: Row(
              children: [
                kind('Tuần', PeriodKind.week),
                kind('Tháng', PeriodKind.month),
                kind('Quý', PeriodKind.quarter),
                kind('Năm', PeriodKind.year),
                const SizedBox(width: 4),
                _chip(
                  icon: Icons.compare_arrows_rounded,
                  label: q.compare == CompareMode.previous ? 'So với kỳ liền trước' : 'So với cùng kỳ năm trước',
                  active: q.compare == CompareMode.yearAgo,
                  onTap: () => _setFilter(q.copyWith(compare: q.compare == CompareMode.previous ? CompareMode.yearAgo : CompareMode.previous)),
                ),
                _chip(
                  icon: Icons.account_balance_wallet_rounded,
                  label: q.accountIds.isEmpty ? 'Mọi tài khoản' : '${q.accountIds.length} tài khoản',
                  active: q.accountIds.isNotEmpty,
                  onTap: () => _pickSet(
                    'Tài khoản',
                    [for (final a in f.accounts) (a.id, a.name + (a.isArchived ? ' (lưu trữ)' : ''))],
                    q.accountIds,
                    (s) => _setFilter(q.copyWith(accountIds: s)),
                  ),
                ),
                _chip(
                  icon: Icons.category_rounded,
                  label: q.categoryIds.isEmpty ? 'Mọi danh mục' : '${q.categoryIds.length} danh mục',
                  active: q.categoryIds.isNotEmpty,
                  onTap: () => _pickSet(
                    'Danh mục',
                    [
                      for (final c in f.categories.where((c) => c.parentId == null)) (c.id, '${c.type == TxType.income ? 'Thu' : 'Chi'} · ${c.name}'),
                      (CategoryRow.noneKey, 'Chưa phân loại'),
                    ],
                    q.categoryIds,
                    (s) => _setFilter(q.copyWith(categoryIds: s)),
                  ),
                ),
                _chip(
                  icon: Icons.swap_vert_rounded,
                  label: typeLabel,
                  active: q.types.length < 2,
                  onTap: () => _setFilter(
                    q.copyWith(
                      types: q.types.length == 2 ? {TxType.expense} : (q.types.first == TxType.expense ? {TxType.income} : {TxType.income, TxType.expense}),
                    ),
                  ),
                ),
                if (q.hasNarrowing || q.compare != CompareMode.previous)
                  TextButton.icon(
                    onPressed: () => _setFilter(ReportFilter(kind: q.kind, anchor: q.anchor, from: q.from, to: q.to)),
                    icon: const Icon(Icons.restart_alt_rounded, size: 18),
                    label: const Text('Đặt lại'),
                  ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _chip({required IconData icon, required String label, required bool active, required VoidCallback onTap}) => Padding(
    padding: const EdgeInsets.only(right: 6),
    child: FilterChip(
      avatar: Icon(icon, size: 16),
      label: Text(label),
      selected: active,
      showCheckmark: false,
      visualDensity: VisualDensity.compact,
      onSelected: (_) => onTap(),
    ),
  );

  @override
  Widget build(BuildContext context) {
    final f = ref.watch(financeProvider);
    // Đổi tài khoản trong lúc đang mở → nạp cấu hình của tài khoản mới
    final uid = ref.watch(sessionProvider.select((s) => s.userId)) ?? '';
    if (uid != owner) {
      owner = uid;
      cfg = ReportConfigRepo(ref.read(storeProvider), owner).load();
    }
    final e = ReportEngine(f, owner: owner);
    final c = RCtx(e: e, q: q, cfg: cfg, hide: hide, saveCfg: _saveCfg, setFilter: _setFilter, preferType: widget.initialType);
    return Scaffold(
      appBar: AppBar(
        title: const Text('Thống kê'),
        actions: [
          IconButton(
            tooltip: hide ? 'Hiện số tiền' : 'Ẩn số tiền',
            onPressed: _toggleHide,
            icon: Icon(hide ? Icons.visibility_off_rounded : Icons.visibility_rounded),
          ),
          IconButton(
            tooltip: 'Bộ lọc đã lưu',
            onPressed: () => showSavedFilters(context, cfg, q, _saveCfg, _applySaved),
            icon: const Icon(Icons.bookmark_border_rounded),
          ),
          IconButton(tooltip: 'Tuỳ chỉnh báo cáo', onPressed: () => showLayoutSheet(context, cfg, _saveCfg), icon: const Icon(Icons.tune_rounded)),
        ],
        bottom: TabBar(
          controller: tabs,
          // Luôn cuộn được: nhãn tab giữ nguyên chữ (không cắt) ở màn hẹp / chữ lớn; tab đang chọn tự cuộn vào vùng thấy.
          isScrollable: true,
          tabAlignment: TabAlignment.start,
          tabs: [for (final t in reportTabs) Tab(text: t)],
        ),
      ),
      body: Column(
        children: [
          _filterBar(e),
          Expanded(
            // Builder: TabBarView chỉ dựng trang đang hiện → tab khác không tính
            child: TabBarView(
              controller: tabs,
              children: [for (var t = 0; t < reportTabs.length; t++) Builder(builder: (ctx) => _tab(ctx, t, c))],
            ),
          ),
        ],
      ),
    );
  }

  /// Trang một tab: dựng một lần (không huỷ khi cuộn → biểu đồ không chạy lại hiệu ứng), mỗi khối có ranh giới vẽ lại riêng.
  Widget _tab(BuildContext context, int tab, RCtx c) {
    final blocks = cfg.blocksOf(tab);
    if (blocks.isEmpty) {
      return EmptyState(
        icon: Icons.dashboard_customize_rounded,
        title: 'Tab này đang ẩn mọi khối',
        action: FilledButton.tonal(onPressed: () => showLayoutSheet(context, cfg, _saveCfg), child: const Text('Tuỳ chỉnh')),
      );
    }
    return SingleChildScrollView(
      padding: const EdgeInsets.fromLTRB(16, 8, 16, 100),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          for (final b in blocks)
            Padding(
              key: ValueKey(b.id),
              padding: const EdgeInsets.only(bottom: 12),
              child: RepaintBoundary(child: buildReportBlock(context, b.id, c)),
            ),
        ],
      ),
    );
  }
}
