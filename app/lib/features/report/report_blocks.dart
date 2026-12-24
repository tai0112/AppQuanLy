// Các khối báo cáo theo id ổn định của [ReportBlocks]. Mỗi khối đọc số liệu từ ReportEngine (đã nhớ theo phiên bản dữ liệu)
// nên đổi tab / cuộn không tính lại. Biểu đồ nào cũng có chế độ bảng thay thế.
import 'dart:math' as math;

import 'package:fl_chart/fl_chart.dart';
import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import 'package:intl/intl.dart';

import '../../core/format.dart';
import '../../core/motion.dart';
import '../../core/theme.dart';
import '../../core/ui.dart';
import '../../data/home_plan.dart';
import '../../data/holidays.dart';
import '../../data/local_store.dart';
import '../../data/map/spend_map.dart';
import '../../data/models.dart';
import '../../data/report/report_engine.dart';
import '../../data/report/report_planning.dart';
import '../holidays_view.dart';
import '../map/spend_map_page.dart';
import 'report_pages.dart';
import 'report_widgets.dart';

String _pct(double v, {int digits = 0}) => pctVi(v, digits: digits);

/// Phần trăm kiểu Việt Nam, đủ dấu và số, không ép giới hạn: -48,4295 → "-4.842,95%".
String pctVi(double v, {int digits = 0}) {
  final f = NumberFormat.decimalPatternDigits(locale: 'vi', decimalDigits: digits);
  return '${f.format(v * 100)}%';
}

/// Dựng khối theo id. Khối lạ (bản mới hơn thêm) → không hiện.
Widget buildReportBlock(BuildContext context, String id, RCtx c) => switch (id) {
  'kpi' => _Kpi(c),
  'trend' => _Trend(c),
  'mix' => _Mix(c),
  'insights' => _Insights(c),
  'health' => _HealthCard(c),
  'wrapped' => _WrappedCard(c),
  'categories' => _Categories(c),
  'changes' => _Changes(c),
  'drivers' => _Drivers(c),
  'habits' => _Habits(c),
  'anomalies' => _Anomalies(c),
  'locations' => _Locations(c),
  'spendmap' => _SpendMapShortcut(c),
  'cashflow' => _Cashflow(c),
  'heatmap' => _Heatmap(c),
  'sankey' => _Sankey(c),
  'forecast' => _ForecastBlock(c),
  'fixed' => _Fixed(c),
  'accounts' => _Accounts(c),
  'emergency' => _Emergency(c),
  'goals' => _Goals(c),
  'debts' => _Debts(c),
  'networth' => _NetWorth(c),
  _ => const SizedBox.shrink(),
};

/// Nhãn kỳ so sánh cho người đọc.
String compareLabel(RCtx c) {
  final cp = c.e.comparePeriod(c.q);
  if (cp == null) return '';
  final range = '${Fmt.dateShort(cp.from)} – ${Fmt.dateShort(cp.actualTo.subtract(const Duration(days: 1)))}';
  return c.q.compare == CompareMode.yearAgo ? 'Cùng kỳ năm trước ($range)' : 'Kỳ trước ($range)';
}

// ───────────────────────────── Tổng quan ─────────────────────────────

class _Kpi extends StatelessWidget {
  const _Kpi(this.c);
  final RCtx c;

  @override
  Widget build(BuildContext context) {
    final s = c.e.summary(c.q);
    final scheme = Theme.of(context).colorScheme;
    final sr = s.current.savingsRate;
    final p = s.period;
    return ReportBlockCard(
      title: 'Chỉ số chính',
      coverage: s.current.coverage,
      subtitle: p.finished ? null : 'Đã qua ${p.elapsedDays}/${p.days} ngày của kỳ',
      table: DataTableLite(
        header: const ['Chỉ số', 'Kỳ này', 'So sánh'],
        rows: [
          ['Thu', c.m(s.current.income), s.previous == null ? '—' : c.m(s.previous!.income)],
          ['Chi', c.m(s.current.expense), s.previous == null ? '—' : c.m(s.previous!.expense)],
          ['Chênh lệch thu − chi', c.m(s.current.net), s.previous == null ? '—' : c.m(s.previous!.net)],
          [
            'Tỷ lệ tiết kiệm',
            sr == null ? 'Không áp dụng' : (c.hide ? '•••' : _pct(sr, digits: 2)),
            s.previous?.savingsRate == null ? '—' : (c.hide ? '•••' : _pct(s.previous!.savingsRate!, digits: 2)),
          ],
        ],
      ),
      // Đủ rộng → 3 ô một hàng; hẹp → Chênh lệch full-width, Thu / Chi hai ô. Tỷ lệ tiết kiệm luôn một dòng riêng, đủ dấu và số.
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          LayoutBuilder(
            builder: (context, box) {
              final income = KpiTile(label: 'Thu', value: s.current.income, color: AppColors.income, c: c, delta: s.incomeDelta);
              final expense = KpiTile(label: 'Chi', value: s.current.expense, color: AppColors.expense, c: c, delta: s.expenseDelta, upIsGood: false);
              final scale = MediaQuery.textScalerOf(context).scale(1);
              if (box.maxWidth >= 150 * 3 * scale) {
                return Row(
                  children: [
                    income,
                    const SizedBox(width: 8),
                    expense,
                    const SizedBox(width: 8),
                    KpiTile(label: 'Chênh lệch', value: s.current.net, color: scheme.primary, c: c, delta: s.netDelta),
                  ],
                );
              }
              return Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  KpiTile(label: 'Chênh lệch thu − chi', value: s.current.net, color: scheme.primary, c: c, delta: s.netDelta, expand: false),
                  const SizedBox(height: 8),
                  if (box.maxWidth >= 130 * 2 * scale)
                    Row(children: [income, const SizedBox(width: 8), expense])
                  else ...[
                    KpiTile(label: 'Thu', value: s.current.income, color: AppColors.income, c: c, delta: s.incomeDelta, expand: false),
                    const SizedBox(height: 8),
                    KpiTile(label: 'Chi', value: s.current.expense, color: AppColors.expense, c: c, delta: s.expenseDelta, upIsGood: false, expand: false),
                  ],
                ],
              );
            },
          ),
          const SizedBox(height: 8),
          Semantics(
            container: true,
            child: Text.rich(
              TextSpan(
                children: [
                  const TextSpan(text: 'Tỷ lệ tiết kiệm: '),
                  TextSpan(
                    text: sr == null ? 'không áp dụng (chưa có thu)' : (c.hide ? '•••' : pctVi(sr, digits: 2)),
                    style: TextStyle(
                      fontWeight: FontWeight.w800,
                      color: sr == null ? scheme.onSurfaceVariant : (sr < 0 ? AppColors.expense : scheme.onSurface),
                    ),
                  ),
                ],
              ),
              style: TextStyle(fontSize: 13, color: scheme.onSurfaceVariant),
            ),
          ),
          if (s.comparePeriod != null) ...[
            const SizedBox(height: 8),
            Text('So với ${compareLabel(c)}', style: TextStyle(fontSize: 12, color: scheme.onSurfaceVariant)),
          ],
        ],
      ),
    );
  }
}

/// Biểu đồ cột thu / chi theo khoảng thời gian; khoảng tương lai không vẽ.
class _Trend extends StatelessWidget {
  const _Trend(this.c);
  final RCtx c;

  @override
  Widget build(BuildContext context) {
    final cf = c.e.cashflow(c.q);
    final past = cf.buckets.where((b) => !b.future).toList();
    final scheme = Theme.of(context).colorScheme;
    String label(CashBucket b) => switch (cf.granularity) {
      Granularity.day => '${b.from.day}',
      Granularity.week => Fmt.dateShort(b.from),
      Granularity.month => 'T${b.from.month}',
    };
    final maxV = past.fold(0.0, (m, b) => math.max(m, math.max(b.income ?? 0, b.expense ?? 0)));
    return ReportBlockCard(
      title: 'Xu hướng thu chi',
      subtitle:
          'Theo ${switch (cf.granularity) {
            Granularity.day => 'ngày',
            Granularity.week => 'tuần',
            Granularity.month => 'tháng',
          }} · phần chưa diễn ra để trống',
      coverage: cf.coverage,
      table: DataTableLite(
        header: const ['Khoảng', 'Thu', 'Chi'],
        rows: [
          for (final b in past) [label(b), c.m(b.income ?? 0), c.m(b.expense ?? 0)],
        ],
      ),
      child: past.isEmpty || maxV == 0
          ? const EmptyBlock('Chưa có thu chi trong kỳ')
          : SizedBox(
              height: 180,
              child: Semantics(
                label: 'Biểu đồ cột thu chi ${past.length} khoảng. Chuyển sang dạng bảng để đọc từng số.',
                child: BarChart(
                  BarChartData(
                    maxY: maxV * 1.15,
                    alignment: BarChartAlignment.spaceAround,
                    gridData: FlGridData(
                      show: true,
                      drawVerticalLine: false,
                      horizontalInterval: maxV / 3,
                      getDrawingHorizontalLine: (_) => FlLine(color: scheme.outlineVariant.withValues(alpha: 0.4), strokeWidth: 1),
                    ),
                    borderData: FlBorderData(show: false),
                    titlesData: FlTitlesData(
                      topTitles: const AxisTitles(),
                      rightTitles: const AxisTitles(),
                      leftTitles: AxisTitles(
                        sideTitles: SideTitles(
                          showTitles: !c.hide,
                          reservedSize: 40,
                          interval: maxV / 3,
                          getTitlesWidget: (v, _) => Text(Fmt.compact(v), style: TextStyle(fontSize: 9, color: scheme.onSurfaceVariant)),
                        ),
                      ),
                      bottomTitles: AxisTitles(
                        sideTitles: SideTitles(
                          showTitles: true,
                          reservedSize: 20,
                          getTitlesWidget: (v, _) {
                            final i = v.toInt();
                            if (i < 0 || i >= past.length) return const SizedBox.shrink();
                            final step = (past.length / 7).ceil();
                            if (i % step != 0) return const SizedBox.shrink();
                            return Text(label(past[i]), style: TextStyle(fontSize: 9, color: scheme.onSurfaceVariant));
                          },
                        ),
                      ),
                    ),
                    barTouchData: BarTouchData(
                      touchTooltipData: BarTouchTooltipData(
                        getTooltipItem: (g, _, rod, ri) => BarTooltipItem(
                          '${label(past[g.x])}\n${ri == 0 ? 'Thu' : 'Chi'} ${c.m(rod.toY)}',
                          const TextStyle(color: Colors.white, fontSize: 11),
                        ),
                      ),
                    ),
                    barGroups: [
                      for (final (i, b) in past.indexed)
                        BarChartGroupData(
                          x: i,
                          barsSpace: 1,
                          barRods: [
                            BarChartRodData(
                              toY: b.income ?? 0,
                              color: AppColors.income,
                              width: past.length > 20 ? 3 : 7,
                              borderRadius: BorderRadius.circular(2),
                            ),
                            BarChartRodData(
                              toY: b.expense ?? 0,
                              color: AppColors.expense,
                              width: past.length > 20 ? 3 : 7,
                              borderRadius: BorderRadius.circular(2),
                            ),
                          ],
                        ),
                    ],
                  ),
                ),
              ),
            ),
    );
  }
}

/// Donut cơ cấu chi (top 6 + Khác).
class _Mix extends StatelessWidget {
  const _Mix(this.c);
  final RCtx c;

  @override
  Widget build(BuildContext context) => CategoryDonut(c: c, type: TxType.expense, title: 'Cơ cấu chi');
}

class CategoryDonut extends StatefulWidget {
  const CategoryDonut({super.key, required this.c, required this.type, required this.title, this.parentId, this.onOpen, this.header});
  final RCtx c;
  final int type;
  final String title;
  final String? parentId;

  /// Bấm một dòng: mặc định mở danh sách giao dịch.
  final void Function(CategoryRow row, Set<String> otherKeys)? onOpen;
  final Widget? header;

  @override
  State<CategoryDonut> createState() => _CategoryDonutState();
}

class _CategoryDonutState extends State<CategoryDonut> {
  int touched = -1;

  @override
  void didUpdateWidget(CategoryDonut o) {
    super.didUpdateWidget(o);
    if (o.type != widget.type || o.parentId != widget.parentId || o.c.q.key != widget.c.q.key) touched = -1;
  }

  void _open(CategoryRow r, Set<String> other) {
    final c = widget.c;
    if (widget.onOpen != null) return widget.onOpen!(r, other);
    final p = c.period;
    showDrillSheet(
      context,
      c,
      DrillSpec(from: p.from, to: p.actualTo, type: widget.type, categoryKey: r.key, parentId: widget.parentId, title: r.label),
      otherKeys: other,
    );
  }

  @override
  Widget build(BuildContext context) {
    final c = widget.c;
    final b = c.e.categories(c.q, widget.type, parentId: widget.parentId);
    final rows = b.rows;
    final colors = distinctColors(rows);
    // Kỳ không có dữ liệu → rows rỗng: không skip(-1) (RangeError)
    final other = rows.isEmpty ? <String>{} : b.allRows.skip(rows.length - 1).map((r) => r.key).toSet();
    final color = widget.type == TxType.expense ? AppColors.expense : AppColors.income;
    final scheme = Theme.of(context).colorScheme;
    return ReportBlockCard(
      title: widget.title,
      coverage: b.coverage,
      table: DataTableLite(
        header: const ['Danh mục', 'Số tiền', 'Tỷ trọng'],
        rows: [
          for (final r in b.allRows) [r.label, c.m(r.amount), _pct(r.share, digits: 1)],
        ],
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          ?widget.header,
          if (rows.isEmpty)
            const EmptyBlock('Chưa có dữ liệu trong kỳ')
          else ...[
            SizedBox(
              height: 200,
              child: Stack(
                alignment: Alignment.center,
                children: [
                  PieChart(
                    PieChartData(
                      sectionsSpace: 2,
                      centerSpaceRadius: 50,
                      pieTouchData: PieTouchData(
                        touchCallback: (e, r) {
                          if (e is! FlTapUpEvent) return;
                          final hit = r?.touchedSection?.touchedSectionIndex ?? -1;
                          if (hit < 0 || hit >= rows.length) return setState(() => touched = -1);
                          Haptic.selectionClick();
                          hit == touched ? _open(rows[hit], other) : setState(() => touched = hit);
                        },
                      ),
                      sections: [
                        for (final (i, r) in rows.indexed)
                          PieChartSectionData(
                            value: r.amount,
                            color: colors[i],
                            radius: touched == i ? 60 : 48,
                            title: r.share >= 0.06 ? _pct(r.share) : '',
                            titleStyle: const TextStyle(color: Colors.white, fontWeight: FontWeight.w700, fontSize: 11),
                          ),
                      ],
                    ),
                    duration: const Duration(milliseconds: 350),
                    curve: Curves.easeOutCubic,
                  ),
                  IgnorePointer(
                    child: SizedBox(
                      width: 96,
                      child: AnimatedSwitcher(
                        duration: const Duration(milliseconds: 200),
                        child: Column(
                          key: ValueKey(touched),
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Text(
                              touched >= 0 ? rows[touched].label : (widget.type == TxType.expense ? 'Tổng chi' : 'Tổng thu'),
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              textAlign: TextAlign.center,
                              style: TextStyle(fontSize: 11, color: scheme.onSurfaceVariant),
                            ),
                            FittedBox(
                              fit: BoxFit.scaleDown,
                              child: Text(
                                c.m(touched >= 0 ? rows[touched].amount : b.total),
                                style: TextStyle(fontWeight: FontWeight.w800, fontSize: 13, color: touched >= 0 ? colors[touched] : color),
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 8),
            for (final (i, r) in rows.indexed)
              Semantics(
                button: true,
                label: '${r.label}, ${c.m(r.amount)}, ${_pct(r.share)}',
                excludeSemantics: true,
                child: Pressable(
                  scale: 0.98,
                  onTap: () => touched == i ? _open(r, other) : setState(() => touched = i),
                  child: AnimatedContainer(
                    duration: const Duration(milliseconds: 200),
                    padding: const EdgeInsets.symmetric(vertical: 7, horizontal: 6),
                    decoration: BoxDecoration(
                      color: touched == i ? colors[i].withValues(alpha: 0.08) : Colors.transparent,
                      borderRadius: BorderRadius.circular(10),
                    ),
                    child: Column(
                      children: [
                        Row(
                          children: [
                            CircleIcon(icon: r.category?.icon, color: colors[i], size: 32),
                            const SizedBox(width: 10),
                            Expanded(
                              child: Text(
                                r.label,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: const TextStyle(fontWeight: FontWeight.w600),
                              ),
                            ),
                            Text(_pct(r.share), style: TextStyle(fontSize: 12, color: scheme.onSurfaceVariant)),
                            const SizedBox(width: 8),
                            Flexible(
                              child: FittedBox(
                                fit: BoxFit.scaleDown,
                                alignment: Alignment.centerRight,
                                child: Text(c.m(r.amount), style: const TextStyle(fontWeight: FontWeight.w700)),
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 5),
                        ShareBar(value: r.share, color: colors[i], height: 5),
                      ],
                    ),
                  ),
                ),
              ).stagger(i),
          ],
        ],
      ),
    );
  }
}

class _Insights extends StatelessWidget {
  const _Insights(this.c);
  final RCtx c;

  @override
  Widget build(BuildContext context) {
    final list = c.hide ? const <Insight>[] : c.e.insights(c.q);
    final scheme = Theme.of(context).colorScheme;
    return ReportBlockCard(
      title: 'Nhận xét nhanh',
      child: c.hide
          ? const EmptyBlock('Đang ẩn số tiền')
          : list.isEmpty
          ? const EmptyBlock('Chưa đủ dữ liệu để nhận xét')
          : Column(
              children: [
                for (final i in list)
                  Padding(
                    padding: const EdgeInsets.symmetric(vertical: 5),
                    child: Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Icon(
                          i.id == 'partial' ? Icons.info_outline_rounded : Icons.lightbulb_outline_rounded,
                          size: 18,
                          color: i.id == 'partial' ? AppColors.warning : scheme.primary,
                        ),
                        const SizedBox(width: 8),
                        Expanded(child: Text(i.text, style: const TextStyle(fontSize: 13))),
                      ],
                    ),
                  ),
              ],
            ),
    );
  }
}

class _HealthCard extends StatelessWidget {
  const _HealthCard(this.c);
  final RCtx c;

  @override
  Widget build(BuildContext context) {
    final h = healthScore(c.e, c.cfg);
    final t = h.total;
    final scheme = Theme.of(context).colorScheme;
    return ReportBlockCard(
      title: 'Sức khỏe tài chính',
      subtitle: 'Theo tiêu chí bạn thiết lập · không phải lời khuyên tài chính',
      onTap: () => Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => HealthPage(c: c))),
      trailing: const Icon(Icons.chevron_right_rounded),
      child: Row(
        children: [
          SizedBox(
            width: 64,
            height: 64,
            child: TweenAnimationBuilder<double>(
              tween: Tween(begin: 0, end: (t ?? 0) / 100),
              duration: const Duration(milliseconds: 800),
              curve: Curves.easeOutCubic,
              builder: (_, v, _) => Stack(
                alignment: Alignment.center,
                children: [
                  CircularProgressIndicator(value: t == null ? 0 : v, strokeWidth: 7, backgroundColor: scheme.surfaceContainerHighest, color: scheme.primary),
                  Text(t == null ? '—' : '${(v * 100).round()}', style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 18)),
                ],
              ),
            ),
          ),
          const SizedBox(width: 14),
          Expanded(
            child: Text(
              t == null
                  ? 'Chưa đủ dữ liệu (${_pct(h.coverage)} tiêu chí có số liệu, cần ≥ 80%). Bấm để xem còn thiếu gì.'
                  : '${h.band} · bấm để xem từng tiêu chí',
              style: const TextStyle(fontSize: 13),
            ),
          ),
        ],
      ),
    );
  }
}

class _WrappedCard extends StatelessWidget {
  const _WrappedCard(this.c);
  final RCtx c;

  @override
  Widget build(BuildContext context) {
    final w = wrapped(c.e, c.q);
    return ReportBlockCard(
      title: 'Tổng kết kỳ',
      subtitle: w.partialPeriod ? 'Kỳ chưa kết thúc — số liệu tạm tính' : null,
      onTap: w.empty ? null : () => Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => WrappedPage(c: c))),
      trailing: w.empty ? null : const Icon(Icons.chevron_right_rounded),
      child: w.empty
          ? const EmptyBlock('Chưa có giao dịch trong kỳ')
          : Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                _chip(context, Icons.receipt_long_rounded, '${w.totals.count} giao dịch'),
                if (w.topCategory != null) _chip(context, Icons.local_fire_department_rounded, 'Chi nhiều nhất: ${w.topCategory!.label}'),
                _chip(context, Icons.spa_rounded, '${w.noSpendDays} ngày không chi'),
                if (w.goalsCompleted.isNotEmpty) _chip(context, Icons.emoji_events_rounded, '${w.goalsCompleted.length} mục tiêu hoàn thành'),
              ],
            ),
    );
  }
}

Widget _chip(BuildContext context, IconData icon, String text) {
  final scheme = Theme.of(context).colorScheme;
  return Container(
    padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
    decoration: BoxDecoration(color: scheme.primary.withValues(alpha: 0.08), borderRadius: BorderRadius.circular(20)),
    child: Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Icon(icon, size: 15, color: scheme.primary),
        const SizedBox(width: 6),
        Flexible(
          child: Text(text, style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w600)),
        ),
      ],
    ),
  );
}

// ───────────────────────────── Danh mục ─────────────────────────────

/// Cơ cấu danh mục: chọn Chi / Thu, bấm danh mục cha có con → đi sâu; còn lại mở giao dịch.
class _Categories extends StatefulWidget {
  const _Categories(this.c);
  final RCtx c;

  @override
  State<_Categories> createState() => _CategoriesState();
}

class _CategoriesState extends State<_Categories> {
  late int type = widget.c.preferType ?? (widget.c.q.types.length == 1 ? widget.c.q.types.first : TxType.expense);
  String? parent;

  @override
  Widget build(BuildContext context) {
    final c = widget.c;
    final f = c.f;
    return CategoryDonut(
      c: c,
      type: type,
      parentId: parent,
      title: parent == null ? 'Cơ cấu danh mục' : 'Chi tiết: ${f.category(parent!)?.name ?? ''}',
      header: Padding(
        padding: const EdgeInsets.only(bottom: 8),
        child: Row(
          children: [
            if (parent != null) IconButton(tooltip: 'Quay lại', onPressed: () => setState(() => parent = null), icon: const Icon(Icons.arrow_back_rounded)),
            const Spacer(),
            PillToggle<int>(
              value: type,
              values: const [TxType.expense, TxType.income],
              icons: const [Icons.north_east_rounded, Icons.south_west_rounded],
              labels: const ['Chi', 'Thu'],
              colors: const [AppColors.expense, AppColors.income],
              onChanged: (v) => setState(() {
                type = v;
                parent = null;
              }),
            ),
          ],
        ),
      ),
      onOpen: (r, other) {
        final hasChildren = parent == null && r.category != null && f.categories.any((x) => x.parentId == r.key);
        if (hasChildren) return setState(() => parent = r.key);
        final p = c.period;
        showDrillSheet(
          context,
          c,
          DrillSpec(from: p.from, to: p.actualTo, type: type, categoryKey: r.key, parentId: parent, title: r.label),
          otherKeys: other,
        );
      },
    );
  }
}

class _Changes extends StatelessWidget {
  const _Changes(this.c);
  final RCtx c;

  @override
  Widget build(BuildContext context) {
    final list = c.e.categoryChanges(c.q, TxType.expense);
    final scheme = Theme.of(context).colorScheme;
    final maxAmt = list.fold(0.0, (m, x) => math.max(m, math.max(x.now, x.then)));
    final shown = list.take(8).toList();
    return ReportBlockCard(
      title: 'So sánh danh mục chi',
      subtitle: list.isEmpty ? null : 'Kỳ này so với ${compareLabel(c)}',
      table: DataTableLite(
        header: const ['Danh mục', 'Kỳ này', 'So sánh', 'Chênh'],
        rows: [
          for (final x in list) [x.row.label, c.m(x.now), c.m(x.then), '${x.delta.abs >= 0 ? '+' : '−'}${c.mc(x.delta.abs.abs())}'],
        ],
      ),
      child: list.isEmpty
          ? const EmptyBlock('Chưa có kỳ so sánh')
          : Column(
              children: [
                for (final x in shown)
                  Padding(
                    padding: const EdgeInsets.symmetric(vertical: 6),
                    child: Row(
                      children: [
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Row(
                                children: [
                                  Expanded(
                                    child: Text(
                                      x.row.label,
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: const TextStyle(fontWeight: FontWeight.w600, fontSize: 13),
                                    ),
                                  ),
                                  const SizedBox(width: 6),
                                  Flexible(
                                    child: Text(
                                      '${c.mc(x.now)} / ${c.mc(x.then)}',
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: TextStyle(fontSize: 12, color: scheme.onSurfaceVariant),
                                    ),
                                  ),
                                ],
                              ),
                              const SizedBox(height: 4),
                              ShareBar(value: maxAmt == 0 ? 0 : x.now / maxAmt, color: AppColors.expense, height: 5),
                              const SizedBox(height: 3),
                              ShareBar(value: maxAmt == 0 ? 0 : x.then / maxAmt, color: scheme.outline, height: 5),
                            ],
                          ),
                        ),
                        const SizedBox(width: 10),
                        SizedBox(
                          width: 60,
                          child: Text(
                            x.delta.abs == 0 ? '—' : '${x.delta.abs > 0 ? '+' : '−'}${c.mc(x.delta.abs.abs())}',
                            textAlign: TextAlign.end,
                            style: TextStyle(
                              color: x.delta.abs > 0 ? AppColors.expense : (x.delta.abs < 0 ? AppColors.income : scheme.onSurfaceVariant),
                              fontWeight: FontWeight.w700,
                              fontSize: 12,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
              ],
            ),
    );
  }
}

class _Drivers extends StatelessWidget {
  const _Drivers(this.c);
  final RCtx c;

  @override
  Widget build(BuildContext context) {
    final d = c.e.drivers(c.q);
    final scheme = Theme.of(context).colorScheme;
    if (!d.available) return const ReportBlockCard(title: 'Nguyên nhân tăng giảm', child: EmptyBlock('Chưa có kỳ so sánh'));
    final r = d.ranked;
    String why(DriverItem i) {
      if (i.isNew) return 'mới phát sinh';
      if (i.now == 0) return 'không còn phát sinh';
      final fe = i.frequencyEffect, ve = i.valueEffect;
      if (fe == null || ve == null) return '';
      return 'số lần ${i.countThen}→${i.countNow} (${fe >= 0 ? '+' : '−'}${c.mc(fe.abs())}), giá trị TB (${ve >= 0 ? '+' : '−'}${c.mc(ve.abs())})';
    }

    Widget item(DriverItem i) => Padding(
      padding: const EdgeInsets.symmetric(vertical: 5),
      child: Row(
        children: [
          Icon(i.delta > 0 ? Icons.trending_up_rounded : Icons.trending_down_rounded, size: 18, color: i.delta > 0 ? AppColors.expense : AppColors.income),
          const SizedBox(width: 8),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(i.label, style: const TextStyle(fontWeight: FontWeight.w600, fontSize: 13)),
                if (why(i).isNotEmpty) Text(why(i), style: TextStyle(fontSize: 11, color: scheme.onSurfaceVariant)),
              ],
            ),
          ),
          Text(
            '${i.delta > 0 ? '+' : '−'}${c.m(i.delta.abs())}',
            style: TextStyle(fontWeight: FontWeight.w700, fontSize: 12, color: i.delta > 0 ? AppColors.expense : AppColors.income),
          ),
        ],
      ),
    );
    return ReportBlockCard(
      title: 'Nguyên nhân tăng giảm',
      subtitle: 'Chi ${d.total >= 0 ? 'tăng' : 'giảm'} ${c.m(d.total.abs())} so với ${compareLabel(c)}',
      coverage: d.coverage,
      table: DataTableLite(
        header: const ['Danh mục', 'Kỳ này', 'So sánh', 'Chênh'],
        rows: [
          for (final i in d.items) [i.label, c.m(i.now), c.m(i.then), c.m(i.delta)],
        ],
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (r.up.isEmpty && r.down.isEmpty) const EmptyBlock('Không có thay đổi'),
          for (final i in r.up) item(i),
          if (r.up.isNotEmpty && r.down.isNotEmpty) const Divider(height: 14),
          for (final i in r.down) item(i),
          if (r.other.abs() > 0.5)
            Padding(
              padding: const EdgeInsets.only(top: 6),
              child: Text(
                'Các danh mục khác: ${r.other >= 0 ? '+' : '−'}${c.m(r.other.abs())}',
                style: TextStyle(fontSize: 12, color: scheme.onSurfaceVariant),
              ),
            ),
        ],
      ),
    );
  }
}

class _Habits extends StatelessWidget {
  const _Habits(this.c);
  final RCtx c;

  @override
  Widget build(BuildContext context) {
    final h = c.e.habits(c.q, smallThreshold: c.cfg.smallThreshold);
    final scheme = Theme.of(context).colorScheme;
    if (h.count == 0) return const ReportBlockCard(title: 'Thói quen chi tiêu', child: EmptyBlock('Chưa có khoản chi trong kỳ'));
    final avg = h.weekdayAverage;
    final maxA = avg.fold(0.0, (m, v) => math.max(m, v ?? 0));
    const hours = ['0–6h', '6–12h', '12–18h', '18–24h'];
    final hTotal = h.hourBuckets.fold(0.0, (s, v) => s + v) + h.unknownHour;
    return ReportBlockCard(
      title: 'Thói quen chi tiêu',
      subtitle: 'Bình quân theo thứ = tổng chi thứ đó / số lần thứ đó đã qua trong kỳ',
      table: DataTableLite(
        header: const ['Thứ', 'Tổng', 'Bình quân'],
        rows: [
          for (var i = 0; i < 7; i++) [Fmt.weekdaysShort[i], c.m(h.byWeekday[i]), avg[i] == null ? '—' : c.m(avg[i]!)],
        ],
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          SizedBox(
            height: 90,
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.end,
              children: [
                for (var i = 0; i < 7; i++)
                  Expanded(
                    child: Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 3),
                      child: Column(
                        mainAxisAlignment: MainAxisAlignment.end,
                        children: [
                          TweenAnimationBuilder<double>(
                            tween: Tween(begin: 0, end: maxA == 0 ? 0 : (avg[i] ?? 0) / maxA),
                            duration: const Duration(milliseconds: 600),
                            curve: Curves.easeOutCubic,
                            builder: (_, v, _) => Container(
                              height: 4 + 60 * v,
                              decoration: BoxDecoration(
                                color: (i >= 5 ? AppColors.warning : AppColors.expense).withValues(alpha: 0.75),
                                borderRadius: BorderRadius.circular(4),
                              ),
                            ),
                          ),
                          const SizedBox(height: 4),
                          Text(Fmt.weekdaysShort[i], style: TextStyle(fontSize: 11, color: scheme.onSurfaceVariant)),
                        ],
                      ),
                    ),
                  ),
              ],
            ),
          ),
          const SizedBox(height: 10),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              _chip(context, Icons.functions_rounded, 'Trung vị mỗi khoản ${c.m(h.median ?? 0)}'),
              _chip(context, Icons.spa_rounded, '${h.noSpendDays}/${h.elapsedDays} ngày không chi'),
              if (h.weekendShare != null) _chip(context, Icons.weekend_rounded, 'Cuối tuần ${_pct(h.weekendShare!)}'),
            ],
          ),
          const SizedBox(height: 10),
          for (final (i, label) in hours.indexed)
            if (h.hourBuckets[i] > 0)
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 3),
                child: Row(
                  children: [
                    SizedBox(width: 56, child: Text(label, style: const TextStyle(fontSize: 12))),
                    Expanded(
                      child: ShareBar(value: hTotal == 0 ? 0 : h.hourBuckets[i] / hTotal, color: scheme.primary, height: 6),
                    ),
                    const SizedBox(width: 8),
                    Text(c.mc(h.hourBuckets[i]), style: const TextStyle(fontSize: 12)),
                  ],
                ),
              ),
          if (h.unknownHour > 0) Text('Chưa rõ giờ (chỉ nhập ngày): ${c.m(h.unknownHour)}', style: TextStyle(fontSize: 11, color: scheme.onSurfaceVariant)),
          if (h.smallRepeated.isNotEmpty) ...[
            const Divider(height: 18),
            Text('Khoản nhỏ lặp lại (≤ ${c.m(h.smallThreshold)})', style: const TextStyle(fontWeight: FontWeight.w600, fontSize: 13)),
            for (final s in h.smallRepeated.take(4))
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 3),
                child: Row(
                  children: [
                    Expanded(child: Text('${s.label} · ${s.count} lần', style: const TextStyle(fontSize: 12))),
                    Text(c.m(s.sum), style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w700)),
                  ],
                ),
              ),
          ],
        ],
      ),
    );
  }
}

class _Anomalies extends StatelessWidget {
  const _Anomalies(this.c);
  final RCtx c;

  @override
  Widget build(BuildContext context) {
    final list = c.e.anomalies(c.q, dismissed: c.cfg.dismissed);
    final scheme = Theme.of(context).colorScheme;
    return ReportBlockCard(
      title: 'Chi tiêu bất thường',
      subtitle: 'Gợi ý xem lại: cao bất thường so với ≥ 10 khoản cùng danh mục trong 90 ngày trước',
      child: list.isEmpty
          ? const EmptyBlock('Không có khoản nào cần xem lại')
          : Column(
              children: [
                for (final a in list.take(6))
                  Padding(
                    padding: const EdgeInsets.symmetric(vertical: 4),
                    child: Row(
                      children: [
                        const Icon(Icons.priority_high_rounded, size: 18, color: AppColors.warning),
                        const SizedBox(width: 8),
                        Expanded(
                          child: InkWell(
                            onTap: () => showTxnListSheet(context, c, a.txn.categoryName ?? 'Giao dịch', [a.txn]),
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  '${a.txn.categoryName ?? 'Giao dịch'} · ${Fmt.dateShort(c.f.at(a.txn))}',
                                  style: const TextStyle(fontWeight: FontWeight.w600, fontSize: 13),
                                ),
                                Text(
                                  '${c.m(a.value)} — mức thường ${c.m(a.median)} (${a.samples} khoản)',
                                  style: TextStyle(fontSize: 11, color: scheme.onSurfaceVariant),
                                ),
                              ],
                            ),
                          ),
                        ),
                        TextButton(onPressed: () => c.saveCfg(c.cfg.dismiss(a.dismissKey)), child: const Text('Bỏ qua')),
                      ],
                    ),
                  ),
              ],
            ),
    );
  }
}

class _Locations extends StatelessWidget {
  const _Locations(this.c);
  final RCtx c;

  @override
  Widget build(BuildContext context) {
    final r = c.e.locations(c.q);
    final byId = {for (final t in c.e.select(c.q, c.period.from, c.period.actualTo)) t.id: t};
    final muted = TextStyle(fontSize: 12, color: Theme.of(context).colorScheme.onSurfaceVariant);
    return ReportBlockCard(
      title: 'Chi theo địa điểm',
      subtitle: 'Theo vị trí đã lưu trong giao dịch (gộp trong 100 m hoặc cùng tên) · không dùng GPS',
      coverage: r.coverage,
      // Màn hẹp / chữ lớn: chỉ còn nút icon (có tooltip) để tiêu đề không bị tràn.
      trailing: MediaQuery.sizeOf(context).width < 360 || MediaQuery.textScalerOf(context).scale(14) > 16
          ? IconButton(
              key: const ValueKey('open-spend-map'),
              tooltip: 'Xem bản đồ',
              visualDensity: VisualDensity.compact,
              onPressed: () => openSpendMap(context, c.q, hide: c.hide),
              icon: const Icon(Icons.map_rounded, size: 20),
            )
          : TextButton.icon(
              key: const ValueKey('open-spend-map'),
              onPressed: () => openSpendMap(context, c.q, hide: c.hide),
              icon: const Icon(Icons.map_rounded, size: 18),
              label: const Text('Xem bản đồ'),
            ),
      table: DataTableLite(
        header: const ['Địa điểm', 'Số lần', 'Tổng'],
        rows: [
          for (final g in r.groups) [g.label, '${g.count}', c.m(g.total)],
        ],
      ),
      child: r.groups.isEmpty
          ? EmptyBlock(r.unlocated.count > 0 ? '${r.unlocated.count} khoản chi chưa có vị trí' : 'Chưa có dữ liệu')
          : Column(
              children: [
                for (final g in r.groups.take(6))
                  ListTile(
                    contentPadding: EdgeInsets.zero,
                    dense: true,
                    leading: Icon(g.hasCoord ? Icons.place_rounded : Icons.label_outline_rounded),
                    title: Text(g.label, maxLines: 1, overflow: TextOverflow.ellipsis),
                    subtitle: Text('${g.count} lần · ${_pct(g.share)}${g.hasCoord ? '' : ' · chỉ có tên'}'),
                    trailing: Text(c.m(g.total), style: const TextStyle(fontWeight: FontWeight.w700)),
                    onTap: () => showTxnListSheet(context, c, g.label, [for (final id in g.txnIds) ?byId[id]]),
                  ),
                if (r.groups.length > 6) Text('+ ${r.groups.length - 6} địa điểm khác — xem đủ trên bản đồ hoặc dạng bảng', style: muted),
                if (r.unlocated.count > 0)
                  Text(
                    'Chưa có vị trí: ${r.unlocated.count} khoản · ${c.m(r.unlocated.total)}'
                    '${r.invalidCoords > 0 ? ' (gồm ${r.invalidCoords} khoản toạ độ lỗi)' : ''}',
                    style: muted,
                  ),
              ],
            ),
    );
  }
}

/// Lối tắt Tổng quan (tuỳ chọn, mặc định ẩn): chỉ số liệu, KHÔNG tải ảnh nền bản đồ cho thẻ thu nhỏ.
class _SpendMapShortcut extends StatelessWidget {
  const _SpendMapShortcut(this.c);
  final RCtx c;

  @override
  Widget build(BuildContext context) {
    final m = SpendMapModel.from(c.e.locations(c.q));
    final scheme = Theme.of(context).colorScheme;
    return ReportBlockCard(
      title: 'Bản đồ chi tiêu',
      subtitle: 'Mở bản đồ các khoản chi có vị trí trong kỳ',
      onTap: () => openSpendMap(context, c.q, hide: c.hide),
      child: Row(
        children: [
          CircleAvatar(
            backgroundColor: scheme.primaryContainer,
            child: Icon(Icons.map_rounded, color: scheme.primary),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Text(
              m.isEmpty
                  ? 'Chưa có khoản chi nào có toạ độ'
                  : '${m.pins.length} địa điểm · đã ghim ${c.m(m.pinnedTotal)}${m.unpinnedCount > 0 ? ' · chưa ghim ${m.unpinnedCount} khoản' : ''}',
              style: const TextStyle(fontSize: 13),
            ),
          ),
          Icon(Icons.chevron_right_rounded, color: scheme.onSurfaceVariant),
        ],
      ),
    );
  }
}

// ───────────────────────────── Dòng tiền ─────────────────────────────

class _Cashflow extends StatelessWidget {
  const _Cashflow(this.c);
  final RCtx c;

  @override
  Widget build(BuildContext context) {
    final cf = c.e.cashflow(c.q);
    final past = cf.buckets.where((b) => !b.future).toList();
    final scheme = Theme.of(context).colorScheme;
    final values = [for (final b in past) b.cumulative ?? 0];
    final minY = values.fold(0.0, math.min), maxY = values.fold(0.0, math.max);
    final span = (maxY - minY).abs() < 1 ? 1.0 : maxY - minY;
    final last = values.isEmpty ? 0.0 : values.last;
    return ReportBlockCard(
      title: 'Dòng tiền theo thời gian',
      subtitle: 'Lũy kế (thu − chi) từ đầu kỳ — không phải số dư tài khoản',
      coverage: cf.coverage,
      table: DataTableLite(
        header: const ['Từ ngày', 'Thu', 'Chi', 'Lũy kế'],
        rows: [
          for (final b in past) [Fmt.dateShort(b.from), c.m(b.income ?? 0), c.m(b.expense ?? 0), c.m(b.cumulative ?? 0)],
        ],
      ),
      child: past.isEmpty
          ? const EmptyBlock('Kỳ chưa bắt đầu')
          : SizedBox(
              height: 170,
              child: Semantics(
                label: 'Lũy kế thu trừ chi cuối phần đã qua: ${c.m(last)}',
                child: LineChart(
                  LineChartData(
                    minX: 0,
                    maxX: (cf.buckets.length - 1).toDouble().clamp(1, double.infinity),
                    minY: minY - span * 0.1,
                    maxY: maxY + span * 0.1,
                    gridData: FlGridData(
                      show: true,
                      drawVerticalLine: false,
                      getDrawingHorizontalLine: (v) => FlLine(color: scheme.outlineVariant.withValues(alpha: v == 0 ? 1 : 0.3), strokeWidth: 1),
                    ),
                    borderData: FlBorderData(show: false),
                    titlesData: FlTitlesData(
                      topTitles: const AxisTitles(),
                      rightTitles: const AxisTitles(),
                      bottomTitles: const AxisTitles(),
                      leftTitles: AxisTitles(
                        sideTitles: SideTitles(
                          showTitles: !c.hide,
                          reservedSize: 40,
                          getTitlesWidget: (v, meta) => v == meta.min || v == meta.max
                              ? const SizedBox.shrink()
                              : Text(Fmt.compact(v), style: TextStyle(fontSize: 9, color: scheme.onSurfaceVariant)),
                        ),
                      ),
                    ),
                    lineTouchData: LineTouchData(
                      touchTooltipData: LineTouchTooltipData(
                        getTooltipItems: (spots) => [
                          for (final s in spots)
                            LineTooltipItem('${Fmt.dateShort(cf.buckets[s.x.toInt()].from)}\n${c.m(s.y)}', const TextStyle(color: Colors.white, fontSize: 11)),
                        ],
                      ),
                    ),
                    lineBarsData: [
                      LineChartBarData(
                        spots: [for (final (i, v) in values.indexed) FlSpot(i.toDouble(), v)],
                        isCurved: true,
                        preventCurveOverShooting: true,
                        color: last >= 0 ? scheme.primary : AppColors.expense,
                        barWidth: 2.5,
                        dotData: const FlDotData(show: false),
                        belowBarData: BarAreaData(show: true, color: (last >= 0 ? scheme.primary : AppColors.expense).withValues(alpha: 0.10)),
                      ),
                    ],
                  ),
                ),
              ),
            ),
    );
  }
}

class _Heatmap extends StatelessWidget {
  const _Heatmap(this.c);
  final RCtx c;

  @override
  Widget build(BuildContext context) {
    final p = c.period;
    final today = DateTime(c.e.asOf.year, c.e.asOf.month, c.e.asOf.day);
    if (p.days > 124) {
      final cf = c.e.cashflow(c.q, granularity: Granularity.month);
      return ReportBlockCard(
        title: 'Lịch chi tiêu',
        subtitle: 'Bấm một tháng để xem chi tiết tháng đó',
        child: MonthGrid(
          buckets: cf.buckets,
          today: today,
          hide: c.hide,
          onTap: (d) =>
              c.setFilter(c.q.copyWith(kind: PeriodKind.month, anchor: DateTime(d.year, d.month, math.max(d.day, 15)), from: () => null, to: () => null)),
        ),
      );
    }
    final d = c.e.daily(c.q);
    return ReportBlockCard(
      title: 'Lịch chi tiêu',
      subtitle: d.averagePerDay == null ? null : 'Bình quân ${c.m(d.averagePerDay!)}/ngày trên ${d.elapsedDays} ngày đã qua',
      table: DataTableLite(
        header: const ['Ngày', 'Chi'],
        rows: [
          for (final e in (d.byDay.entries.toList()..sort((a, b) => a.key.compareTo(b.key)))) [Fmt.dateShort(e.key), c.m(e.value)],
        ],
      ),
      child: MonthHeatCalendar(
        holidays: c.holidays.showStats ? HolidayResolver.range(c.holidays.activeRules, p.from, p.from.add(Duration(days: p.days + 1))) : HolidayRange.empty,
        holidayColor: holidayColor(c.holidays, Theme.of(context).colorScheme),
        from: p.from,
        days: p.days,
        byDay: d.byDay,
        color: AppColors.expense,
        today: today,
        hide: c.hide,
        onTapDay: (day) => showDrillSheet(context, c, DrillSpec(from: day, to: day.add(const Duration(days: 1)), title: Fmt.dayHeader(day))),
      ),
    );
  }
}

class _Sankey extends StatelessWidget {
  const _Sankey(this.c);
  final RCtx c;

  @override
  Widget build(BuildContext context) {
    final s = c.e.sankey(c.q);
    return ReportBlockCard(
      title: 'Phân bổ thu nhập',
      subtitle: s.deficit > 0 ? 'Chi vượt thu ${c.m(s.deficit)} trong kỳ (phần "Thiếu hụt")' : null,
      coverage: s.coverage,
      table: DataTableLite(
        header: const ['Nút', 'Số tiền'],
        rows: [
          for (final n in s.sources) ['Thu · ${n.label}', c.m(n.value)],
          if (s.deficit > 0) ['Thiếu hụt', c.m(s.deficit)],
          for (final n in s.sinks) ['Chi · ${n.label}', c.m(n.value)],
          if (s.surplus > 0) ['Còn dư', c.m(s.surplus)],
        ],
      ),
      child: s.isEmpty ? const EmptyBlock('Chưa có thu chi trong kỳ') : SankeyChart(data: s, money: c.mc),
    );
  }
}

class _ForecastBlock extends StatelessWidget {
  const _ForecastBlock(this.c);
  final RCtx c;

  @override
  Widget build(BuildContext context) {
    final fc = forecastCached(c, days: 30);
    return ReportBlockCard(
      title: 'Dự báo số dư 30 ngày',
      subtitle: 'Từ số dư thực hôm nay + khoản đã có lịch${fc.dailyFlexible == null ? '' : ' + chi linh hoạt ước tính'}',
      trailing: TextButton(
        onPressed: () => Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => ScenarioPage(c: c))),
        child: const Text('Mô phỏng'),
      ),
      table: DataTableLite(
        header: const ['Ngày', 'Số tiền', 'Khoản'],
        rows: [
          for (final i in fc.items) [Fmt.dateShort(i.date), c.m(i.amount), i.label],
        ],
      ),
      child: ForecastChart(fc: fc, c: c),
    );
  }
}

/// Biểu đồ dự báo: đường cơ sở + dải thấp / cao (nếu đủ lịch sử), cảnh báo ngày đầu tiên âm.
class ForecastChart extends StatelessWidget {
  const ForecastChart({super.key, required this.fc, required this.c, this.compare});
  final Forecast fc;
  final Forecast? compare;
  final RCtx c;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final pts = fc.points;
    final all = [
      fc.startBalance,
      for (final p in pts) ...[p.base, ?p.low, ?p.high],
      for (final p in compare?.points ?? const <ForecastPoint>[]) p.base,
    ];
    final minY = all.fold(double.infinity, math.min), maxY = all.fold(-double.infinity, math.max);
    final span = (maxY - minY).abs() < 1 ? 1.0 : maxY - minY;
    final neg = fc.firstNegative;
    FlSpot s(int i, double v) => FlSpot(i.toDouble(), v);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          children: [
            Expanded(child: Text('Hôm nay ${c.m(fc.startBalance)}', style: const TextStyle(fontSize: 12))),
            Text(
              'Hết ${pts.isEmpty ? 'hôm nay' : Fmt.dateShort(pts.last.date)} ${c.m(fc.endBalance)}',
              style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700, color: fc.endBalance < 0 ? AppColors.expense : scheme.primary),
            ),
          ],
        ),
        if (!fc.complete) Text('Thiếu tỷ giá: ${fc.missing.join(', ')} — dự báo chưa đầy đủ', style: const TextStyle(fontSize: 11, color: AppColors.warning)),
        if (fc.flexibleIssue == FlexibleIssue.missingRate)
          Align(
            alignment: Alignment.centerLeft,
            child: TextButton(
              onPressed: () => context.push('/currencies'),
              child: Text('${ForecastEngine(c.f, asOf: c.e.asOf).flexibleNote(fc.history)} Bổ sung tỷ giá', style: const TextStyle(fontSize: 12)),
            ),
          ),
        if (neg != null)
          Padding(
            padding: const EdgeInsets.only(top: 4),
            child: Text(
              'Có thể âm từ ${Fmt.dateShort(neg.date)} (thiếu tối đa ${c.m(fc.shortfall)})',
              style: const TextStyle(fontSize: 12, color: AppColors.expense, fontWeight: FontWeight.w600),
            ),
          ),
        const SizedBox(height: 8),
        // Ẩn tiền: không vẽ đường vì hình dạng cũng lộ biến động
        if (c.hide)
          const SizedBox(height: 60, child: Center(child: Text('Biểu đồ đang ẩn cùng số tiền')))
        else
          SizedBox(
            height: 160,
            child: Semantics(
              label: 'Dự báo số dư: hôm nay ${c.m(fc.startBalance)}, cuối kỳ ${c.m(fc.endBalance)}',
              child: LineChart(
                LineChartData(
                  minY: minY - span * 0.1,
                  maxY: maxY + span * 0.1,
                  gridData: FlGridData(
                    show: true,
                    drawVerticalLine: false,
                    getDrawingHorizontalLine: (v) => FlLine(color: scheme.outlineVariant.withValues(alpha: 0.3), strokeWidth: 1),
                  ),
                  borderData: FlBorderData(show: false),
                  titlesData: FlTitlesData(
                    topTitles: const AxisTitles(),
                    rightTitles: const AxisTitles(),
                    leftTitles: AxisTitles(
                      sideTitles: SideTitles(
                        showTitles: !c.hide,
                        reservedSize: 40,
                        getTitlesWidget: (v, meta) => v == meta.min || v == meta.max
                            ? const SizedBox.shrink()
                            : Text(Fmt.compact(v), style: TextStyle(fontSize: 9, color: scheme.onSurfaceVariant)),
                      ),
                    ),
                    bottomTitles: AxisTitles(
                      sideTitles: SideTitles(
                        showTitles: true,
                        reservedSize: 18,
                        interval: 7,
                        getTitlesWidget: (v, _) {
                          final i = v.toInt();
                          if (i <= 0 || i > pts.length) return const SizedBox.shrink();
                          return Text(Fmt.dateShort(pts[i - 1].date), style: TextStyle(fontSize: 9, color: scheme.onSurfaceVariant));
                        },
                      ),
                    ),
                  ),
                  lineTouchData: const LineTouchData(enabled: false),
                  extraLinesData: ExtraLinesData(
                    horizontalLines: [
                      if (minY < 0) HorizontalLine(y: 0, color: AppColors.expense.withValues(alpha: 0.5), strokeWidth: 1, dashArray: [4, 4]),
                    ],
                  ),
                  lineBarsData: [
                    if (pts.isNotEmpty && pts.first.low != null) ...[
                      LineChartBarData(
                        spots: [s(0, fc.startBalance), for (final (i, p) in pts.indexed) s(i + 1, p.high!)],
                        color: Colors.transparent,
                        dotData: const FlDotData(show: false),
                      ),
                      LineChartBarData(
                        spots: [s(0, fc.startBalance), for (final (i, p) in pts.indexed) s(i + 1, p.low!)],
                        color: Colors.transparent,
                        dotData: const FlDotData(show: false),
                      ),
                    ],
                    if (compare != null)
                      LineChartBarData(
                        spots: [s(0, compare!.startBalance), for (final (i, p) in compare!.points.indexed) s(i + 1, p.base)],
                        color: scheme.outline,
                        barWidth: 1.5,
                        dashArray: [5, 4],
                        dotData: const FlDotData(show: false),
                      ),
                    LineChartBarData(
                      spots: [s(0, fc.startBalance), for (final (i, p) in pts.indexed) s(i + 1, p.base)],
                      color: scheme.primary,
                      barWidth: 2.5,
                      dotData: const FlDotData(show: false),
                    ),
                  ],
                  betweenBarsData: [
                    if (pts.isNotEmpty && pts.first.low != null) BetweenBarsData(fromIndex: 0, toIndex: 1, color: scheme.primary.withValues(alpha: 0.10)),
                  ],
                ),
              ),
            ),
          ),
        if (fc.items.isNotEmpty) ...[
          const SizedBox(height: 8),
          for (final i in fc.items.take(5))
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 2),
              child: Row(
                children: [
                  SizedBox(
                    width: 48,
                    child: Text(Fmt.dateShort(i.date), style: TextStyle(fontSize: 11, color: scheme.onSurfaceVariant)),
                  ),
                  Expanded(
                    child: Text(
                      i.label + (i.overdue ? ' · quá hạn' : '') + (i.needsConfirm ? ' · cần xác nhận' : ''),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(fontSize: 12),
                    ),
                  ),
                  Text(
                    '${i.amount >= 0 ? '+' : '−'}${c.m(i.amount.abs())}',
                    style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700, color: i.amount >= 0 ? AppColors.income : AppColors.expense),
                  ),
                ],
              ),
            ),
        ],
      ],
    );
  }
}

final _fcCache = <String, Forecast>{};

/// Dự báo cơ sở nhớ theo phiên bản dữ liệu + ngày (mô phỏng không nhớ). Cùng ví và giả định với Tổng quan ([PlanConfig]).
Forecast forecastCached(RCtx c, {int days = 30}) {
  final k =
      '${c.e.owner}|${c.f.store.versionKey(const [E.transactions, E.accounts, E.recurringRules, E.debts, E.debtPayments, E.savingsJars, E.jarTransactions, E.exchangeRates, E.appSettings])}|${c.e.asOf.year}-${c.e.asOf.month}-${c.e.asOf.day}|$days';
  if (_fcCache.length > 20) _fcCache.clear();
  return _fcCache[k] ??= ForecastEngine(c.f, asOf: c.e.asOf).run(days: days, assume: PlanConfig.of(c.f.store).assumptions(c.f));
}

class _Fixed extends StatelessWidget {
  const _Fixed(this.c);
  final RCtx c;

  @override
  Widget build(BuildContext context) {
    final r = fixedCosts(c.e, c.q, c.cfg);
    final scheme = Theme.of(context).colorScheme;
    final g = r.groups;
    final total = r.total;
    Widget seg(String label, double v, Color col) => Padding(
      padding: const EdgeInsets.symmetric(vertical: 3),
      child: Row(
        children: [
          SizedBox(width: 92, child: Text(label, style: const TextStyle(fontSize: 12))),
          Expanded(
            child: ShareBar(value: total == 0 ? 0 : v / total, color: col, height: 7),
          ),
          const SizedBox(width: 8),
          SizedBox(
            width: 70,
            child: Text(
              c.mc(v),
              textAlign: TextAlign.end,
              style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w600),
            ),
          ),
        ],
      ),
    );
    return ReportBlockCard(
      title: 'Chi phí cố định & định kỳ',
      subtitle: 'Phân loại do bạn xác nhận cho từng danh mục',
      trailing: TextButton(
        onPressed: () => Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => CostClassPage(c: c))),
        child: const Text('Phân loại'),
      ),
      table: DataTableLite(
        header: const ['Nhóm', 'Số tiền'],
        rows: [
          ['Cố định', c.m(g['fixed']!)],
          ['Linh hoạt', c.m(g['flexible']!)],
          ['Chưa phân loại', c.m(g['unclassified']!)],
          ['Thiết yếu', c.m(g['essential']!)],
          ['Không thiết yếu', c.m(g['nonEssential']!)],
        ],
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (total == 0) const EmptyBlock('Chưa có khoản chi trong kỳ'),
          if (total > 0) ...[
            seg('Cố định', g['fixed']!, scheme.primary),
            seg('Linh hoạt', g['flexible']!, AppColors.warning),
            if (g['unclassified']! > 0) seg('Chưa phân loại', g['unclassified']!, scheme.outline),
          ],
          if (r.recurring.isNotEmpty) ...[
            const Divider(height: 18),
            const Text('Khoản định kỳ', style: TextStyle(fontWeight: FontWeight.w600, fontSize: 13)),
            for (final x in r.recurring.take(6))
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 3),
                child: Row(
                  children: [
                    Icon(
                      x.paidThisPeriod ? Icons.check_circle_rounded : (x.overdue ? Icons.error_outline_rounded : Icons.schedule_rounded),
                      size: 16,
                      color: x.paidThisPeriod ? AppColors.income : (x.overdue ? AppColors.expense : scheme.onSurfaceVariant),
                    ),
                    const SizedBox(width: 6),
                    Expanded(
                      child: Text(
                        x.rule.name.isEmpty ? (x.rule.note ?? 'Định kỳ') : x.rule.name,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(fontSize: 12),
                      ),
                    ),
                    Text(x.paidThisPeriod ? 'Đã trả' : 'Kỳ tới ${Fmt.dateShort(x.next)}', style: TextStyle(fontSize: 11, color: scheme.onSurfaceVariant)),
                    const SizedBox(width: 8),
                    Text(x.amountBase == null ? '—' : c.mc(x.amountBase!), style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w700)),
                  ],
                ),
              ),
          ],
          if (r.suggestions.isNotEmpty) ...[
            const Divider(height: 18),
            const Text('Có thể là khoản định kỳ', style: TextStyle(fontWeight: FontWeight.w600, fontSize: 13)),
            for (final s in r.suggestions.take(3))
              Text(
                '${s.label}: ${s.count} lần, ~${c.m(s.average)} mỗi ~${s.intervalDays} ngày',
                style: TextStyle(fontSize: 12, color: scheme.onSurfaceVariant),
              ),
          ],
        ],
      ),
    );
  }
}

// ───────────────────────────── Tài khoản ─────────────────────────────

class _Accounts extends StatelessWidget {
  const _Accounts(this.c);
  final RCtx c;

  @override
  Widget build(BuildContext context) {
    final rows = c.e.accounts(c.q);
    final scheme = Theme.of(context).colorScheme;
    final p = c.period;
    return ReportBlockCard(
      title: 'Theo tài khoản',
      subtitle: 'Thu / chi trong kỳ (chuyển khoản tách riêng) · số dư hiện tại',
      table: DataTableLite(
        header: const ['Tài khoản', 'Thu', 'Chi', 'Số dư'],
        rows: [
          for (final r in rows) [r.account.name, c.m(r.income), c.m(r.expense), c.hide ? '••••••' : c.f.money(r.balance, r.account.currencyCode)],
        ],
      ),
      child: rows.isEmpty
          ? const EmptyBlock('Chưa có tài khoản')
          : Column(
              children: [
                for (final (i, r) in rows.indexed)
                  Pressable(
                    scale: 0.98,
                    onTap: () => showDrillSheet(context, c, DrillSpec(from: p.from, to: p.actualTo, accountId: r.account.id, title: r.account.name)),
                    child: Padding(
                      padding: const EdgeInsets.symmetric(vertical: 7),
                      child: Row(
                        children: [
                          CircleIcon(icon: r.account.icon, color: hexColor(r.account.color), size: 36),
                          const SizedBox(width: 10),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(r.account.name + (r.account.isArchived ? ' (lưu trữ)' : ''), style: const TextStyle(fontWeight: FontWeight.w600)),
                                Text(
                                  'Thu ${c.mc(r.income)} · Chi ${c.mc(r.expense)}${r.transferIn + r.transferOut > 0 ? ' · CK vào ${c.mc(r.transferIn)} / ra ${c.mc(r.transferOut)}' : ''}',
                                  style: TextStyle(fontSize: 11, color: scheme.onSurfaceVariant),
                                ),
                              ],
                            ),
                          ),
                          Text(c.hide ? '••••••' : c.f.money(r.balance, r.account.currencyCode), style: const TextStyle(fontWeight: FontWeight.w700)),
                        ],
                      ),
                    ),
                  ).stagger(i),
              ],
            ),
    );
  }
}

class _Emergency extends StatelessWidget {
  const _Emergency(this.c);
  final RCtx c;

  @override
  Widget build(BuildContext context) {
    final r = emergencyFund(c.e, c.cfg);
    final scheme = Theme.of(context).colorScheme;
    return ReportBlockCard(
      title: 'Quỹ dự phòng',
      subtitle: 'Số tháng = quỹ / chi thiết yếu bình quân 3 tháng hoàn chỉnh · mục tiêu ${r.targetMonths} tháng do bạn chọn',
      trailing: TextButton(onPressed: () => showEmergencySetup(context, c), child: const Text('Thiết lập')),
      child: r.months == null
          ? EmptyBlock(
              r.reason ?? 'Chưa xác định',
              action: FilledButton.tonal(onPressed: () => showEmergencySetup(context, c), child: const Text('Thiết lập quỹ')),
            )
          : Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Row(
                  children: [
                    Text(
                      '${r.months!.toStringAsFixed(1)} tháng',
                      style: TextStyle(fontSize: 22, fontWeight: FontWeight.w800, color: scheme.primary),
                    ),
                    const Spacer(),
                    Text('Quỹ ${c.m(r.fund)}', style: const TextStyle(fontWeight: FontWeight.w600)),
                  ],
                ),
                const SizedBox(height: 8),
                ShareBar(value: r.progress ?? 0, color: scheme.primary, height: 8),
                const SizedBox(height: 6),
                Text(
                  r.gap! <= 0
                      ? 'Đã đạt mục tiêu ${r.targetMonths} tháng'
                      : 'Còn thiếu ${c.m(r.gap!)} để đủ ${r.targetMonths} tháng (chi thiết yếu ~${c.m(r.essentialMonthly!)}/tháng)',
                  style: TextStyle(fontSize: 12, color: scheme.onSurfaceVariant),
                ),
                if (r.missing.isNotEmpty) Text('Thiếu tỷ giá: ${r.missing.join(', ')}', style: const TextStyle(fontSize: 11, color: AppColors.warning)),
              ],
            ),
    );
  }
}

class _Goals extends StatelessWidget {
  const _Goals(this.c);
  final RCtx c;

  @override
  Widget build(BuildContext context) {
    final list = goals(c.e);
    final scheme = Theme.of(context).colorScheme;
    return ReportBlockCard(
      title: 'Mục tiêu tiết kiệm',
      subtitle: 'Dự kiến = phần còn thiếu / đóng góp bình quân (3 tháng gần nhất hoặc kế hoạch bạn đặt)',
      table: DataTableLite(
        header: const ['Mục tiêu', 'Đã có', 'Mục tiêu', 'Dự kiến'],
        rows: [
          for (final g in list) [g.jar.name, c.m(g.saved), c.m(g.jar.target), g.etaMonths == null ? '—' : '${g.etaMonths} tháng'],
        ],
      ),
      child: list.isEmpty
          ? const EmptyBlock('Chưa có hũ tiết kiệm')
          : Column(
              children: [
                for (final (i, g) in list.take(6).indexed)
                  Padding(
                    padding: const EdgeInsets.symmetric(vertical: 6),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        Row(
                          children: [
                            Expanded(
                              child: Text(g.jar.name, style: const TextStyle(fontWeight: FontWeight.w600)),
                            ),
                            Text('${c.mc(g.saved)} / ${g.jar.target > 0 ? c.mc(g.jar.target) : '—'}', style: const TextStyle(fontSize: 12)),
                          ],
                        ),
                        const SizedBox(height: 4),
                        ShareBar(value: g.progress ?? 0, color: hexColor(g.jar.color, scheme.primary), height: 6),
                        const SizedBox(height: 3),
                        Text(
                          g.funded || g.fulfilled
                              ? 'Đã đủ mục tiêu'
                              : g.etaMonths == null
                              ? 'Chưa thể dự kiến (chưa có đóng góp đều)'
                              : 'Dự kiến đủ sau ${g.etaMonths} tháng${g.fromPlan ? ' (theo kế hoạch)' : ''}${g.neededPerMonth == null ? '' : ' · cần ${c.mc(g.neededPerMonth!)}/tháng để kịp hạn'}',
                          style: TextStyle(fontSize: 11, color: scheme.onSurfaceVariant),
                        ),
                      ],
                    ),
                  ).stagger(i),
              ],
            ),
    );
  }
}

class _Debts extends StatelessWidget {
  const _Debts(this.c);
  final RCtx c;

  @override
  Widget build(BuildContext context) {
    final r = debtReport(c.e);
    final scheme = Theme.of(context).colorScheme;
    final rows = [
      for (final b in DebtReport.buckets)
        if (r.aging[b]!.count > 0) [DebtReport.labels[b]!, c.m(r.aging[b]!.receivable), c.m(r.aging[b]!.payable)],
    ];
    return ReportBlockCard(
      title: 'Công nợ',
      subtitle: 'Nhóm theo hạn trả',
      table: DataTableLite(header: const ['Nhóm', 'Phải thu', 'Phải trả'], rows: rows),
      child: r.receivable == 0 && r.payable == 0
          ? const EmptyBlock('Không có khoản nợ còn lại')
          : Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Row(
                  children: [
                    Expanded(child: _mini(context, 'Phải thu', c.m(r.receivable), AppColors.income)),
                    const SizedBox(width: 8),
                    Expanded(child: _mini(context, 'Phải trả', c.m(r.payable), AppColors.expense)),
                  ],
                ),
                const SizedBox(height: 8),
                for (final row in rows)
                  Padding(
                    padding: const EdgeInsets.symmetric(vertical: 2),
                    child: Row(
                      children: [
                        Expanded(child: Text(row[0], style: const TextStyle(fontSize: 12))),
                        Text('${row[1]} / ${row[2]}', style: TextStyle(fontSize: 12, color: scheme.onSurfaceVariant)),
                      ],
                    ),
                  ),
                if (r.upcoming.isNotEmpty) ...[
                  const Divider(height: 16),
                  for (final u in r.upcoming.take(4))
                    Text(
                      '${Fmt.dateShort(u.due)} · ${u.debt.isLend ? 'Thu' : 'Trả'} ${u.debt.person}: ${c.hide ? '••••••' : c.f.money(u.remaining, u.debt.currencyCode)}',
                      style: const TextStyle(fontSize: 12),
                    ),
                ],
              ],
            ),
    );
  }
}

Widget _mini(BuildContext context, String label, String value, Color color) => Container(
  padding: const EdgeInsets.all(10),
  decoration: BoxDecoration(color: color.withValues(alpha: 0.1), borderRadius: BorderRadius.circular(12)),
  child: Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      Text(
        label,
        style: TextStyle(fontSize: 12, color: color, fontWeight: FontWeight.w600),
      ),
      FittedBox(
        fit: BoxFit.scaleDown,
        child: Text(
          value,
          style: TextStyle(fontWeight: FontWeight.w800, color: color),
        ),
      ),
    ],
  ),
);

class _NetWorth extends StatelessWidget {
  const _NetWorth(this.c);
  final RCtx c;

  @override
  Widget build(BuildContext context) {
    final p = c.period;
    final ch = netWorthChange(c.f, from: p.from, to: p.actualTo);
    final scheme = Theme.of(context).colorScheme;
    return ReportBlockCard(
      title: 'Tài sản ròng',
      subtitle: 'Giữa hai mốc ghi nhận thật gần nhất',
      child: !ch.available
          ? const EmptyBlock('Cần ít nhất hai mốc tài sản ròng đầy đủ (ghi tự động mỗi ngày mở ứng dụng)')
          : Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Row(
                  children: [
                    Expanded(child: Text('${Fmt.dateShort(ch.from!.date)}: ${c.m(ch.from!.netWorth)}', style: const TextStyle(fontSize: 12))),
                    Text('${Fmt.dateShort(ch.to!.date)}: ${c.m(ch.to!.netWorth)}', style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w700)),
                  ],
                ),
                const SizedBox(height: 6),
                Text(
                  '${ch.delta! >= 0 ? 'Tăng' : 'Giảm'} ${c.m(ch.delta!.abs())}',
                  style: TextStyle(fontSize: 18, fontWeight: FontWeight.w800, color: ch.delta! >= 0 ? AppColors.income : AppColors.expense),
                ),
                Text('Chưa tách được phần do thu chi, định giá hay tỷ giá.', style: TextStyle(fontSize: 11, color: scheme.onSurfaceVariant)),
              ],
            ),
    );
  }
}
