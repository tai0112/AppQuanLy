// Khối giao diện dùng chung cho màn Báo cáo: khung khối (có chế độ bảng thay biểu đồ), ô KPI, danh sách drill-down,
// lịch nhiệt ngày / năm, biểu đồ Sankey vẽ tay. Tất cả nhận [RCtx] — bối cảnh chung (engine, bộ lọc, cấu hình, ẩn số tiền).
import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../../core/format.dart';
import '../../core/motion.dart';
import '../../core/theme.dart';
import '../../core/ui.dart';
import '../../data/holidays.dart';
import '../../data/logic.dart';
import '../../data/models.dart';
import '../../data/report/report_config.dart';
import '../../data/report/report_engine.dart';
import '../holidays_view.dart';
import '../transactions.dart';

/// Bối cảnh dựng khối báo cáo.
class RCtx {
  RCtx({required this.e, required this.q, required this.cfg, required this.hide, required this.saveCfg, required this.setFilter, this.preferType});
  final ReportEngine e;
  final ReportFilter q;
  final ReportConfig cfg;

  /// Ẩn số tiền (dùng chung công tắc riêng tư của trang chủ).
  final bool hide;
  final void Function(ReportConfig) saveCfg;
  final void Function(ReportFilter) setFilter;

  /// Loại mở sẵn ở khối danh mục (vd bấm cột Chi trên biểu đồ trang chủ).
  final int? preferType;

  Finance get f => e.f;
  ReportPeriod get period => e.period(q);
  String m(double v) => hide ? '••••••' : f.money(v);
  String mc(double v) => hide ? '•••' : Fmt.compact(v);

  /// Cấu hình lớp ngày lễ (chỉ đánh dấu trên lịch chi tiêu, không đổi số liệu).
  HolidayPrefs get holidays => HolidayPrefs.of(f.store);
}

/// Khung một khối báo cáo: tiêu đề, phụ đề (mẫu số / giả định), nút xem dạng bảng (thay biểu đồ cho trình đọc màn hình),
/// cảnh báo "chưa đầy đủ" khi thiếu tỷ giá.
class ReportBlockCard extends StatefulWidget {
  const ReportBlockCard({super.key, required this.title, required this.child, this.subtitle, this.table, this.coverage, this.trailing, this.onTap});
  final String title;
  final String? subtitle;
  final Widget child;
  final Widget? table;
  final Coverage? coverage;
  final Widget? trailing;
  final VoidCallback? onTap;

  @override
  State<ReportBlockCard> createState() => _ReportBlockCardState();
}

class _ReportBlockCardState extends State<ReportBlockCard> {
  bool table = false;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final cov = widget.coverage;
    return AppCard(
      onTap: widget.onTap,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Expanded(
                child: Semantics(
                  header: true,
                  child: Text(widget.title, style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 15)),
                ),
              ),
              ?widget.trailing,
              if (widget.table != null)
                IconButton(
                  visualDensity: VisualDensity.compact,
                  tooltip: table ? 'Xem biểu đồ' : 'Xem dạng bảng',
                  onPressed: () => setState(() => table = !table),
                  icon: Icon(table ? Icons.bar_chart_rounded : Icons.table_rows_rounded, size: 20),
                ),
            ],
          ),
          if (widget.subtitle != null) Text(widget.subtitle!, style: TextStyle(fontSize: 12, color: scheme.onSurfaceVariant)),
          if (cov != null && !cov.complete) Padding(padding: const EdgeInsets.only(top: 6), child: PartialBadge(cov)),
          const SizedBox(height: 10),
          AnimatedSwitcher(
            duration: const Duration(milliseconds: 250),
            switchInCurve: Curves.easeOutCubic,
            child: KeyedSubtree(key: ValueKey(table), child: table && widget.table != null ? widget.table! : widget.child),
          ),
        ],
      ),
    );
  }
}

/// Nhãn "Chưa đầy đủ": số giao dịch chưa quy đổi được + mã tiền thiếu tỷ giá.
class PartialBadge extends StatelessWidget {
  const PartialBadge(this.c, {super.key});
  final Coverage c;

  @override
  Widget build(BuildContext context) {
    final codes = c.unconverted.keys.join(', ');
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
      decoration: BoxDecoration(color: AppColors.warning.withValues(alpha: 0.12), borderRadius: BorderRadius.circular(10)),
      child: Row(
        children: [
          const Icon(Icons.info_outline_rounded, size: 16, color: AppColors.warning),
          const SizedBox(width: 6),
          Expanded(
            child: Text('Chưa đầy đủ · ${c.missing} giao dịch thiếu tỷ giá ($codes)', style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w600)),
          ),
        ],
      ),
    );
  }
}

/// Ô chỉ số: nhãn, giá trị (đếm mượt), dòng thay đổi so với kỳ so sánh.
class KpiTile extends StatelessWidget {
  const KpiTile({
    super.key,
    required this.label,
    required this.value,
    required this.color,
    required this.c,
    this.delta,
    this.upIsGood = true,
    this.extra,
    this.expand = true,
  });

  /// Bọc Expanded (nằm trong Row). false = tự chiếm chiều ngang của cha (ô full-width trong Column).
  final bool expand;
  final String label;
  final double value;
  final Color color;
  final RCtx c;
  final Delta? delta;
  final bool upIsGood;
  final String? extra;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final d = delta;
    String? dt;
    Color dc = scheme.onSurfaceVariant;
    if (d != null) {
      if (d.abs == 0) {
        dt = '= không đổi';
      } else {
        dc = (d.abs > 0) == upIsGood ? AppColors.income : AppColors.expense;
        dt = '${d.abs > 0 ? '▲' : '▼'} ${d.pct == null ? c.mc(d.abs.abs()) : '${d.pct!.abs().toStringAsFixed(d.pct!.abs() >= 10 ? 0 : 1)}%'}';
      }
    }
    final tile = Semantics(
      label: '$label ${c.m(value)}${dt == null ? '' : ', $dt'}${extra == null ? '' : ', $extra'}',
      excludeSemantics: true,
      child: Container(
        padding: const EdgeInsets.all(12),
        decoration: BoxDecoration(color: color.withValues(alpha: 0.1), borderRadius: BorderRadius.circular(16)),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              label,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(color: color, fontSize: 12, fontWeight: FontWeight.w600),
            ),
            const SizedBox(height: 4),
            SizedBox(
              height: 24,
              width: double.infinity,
              child: FittedBox(
                fit: BoxFit.scaleDown,
                alignment: Alignment.centerLeft,
                child: c.hide
                    ? Text(
                        '••••••',
                        style: TextStyle(color: color, fontWeight: FontWeight.w800, fontSize: 16),
                      )
                    : AnimatedAmount(
                        value: value,
                        format: (v) => c.f.money(v),
                        style: TextStyle(color: color, fontWeight: FontWeight.w800, fontSize: 16),
                      ),
              ),
            ),
            if (dt != null)
              AnimatedSwitcher(
                duration: const Duration(milliseconds: 200),
                child: Text(
                  dt,
                  key: ValueKey(dt),
                  maxLines: 1,
                  style: TextStyle(color: dc, fontSize: 11, fontWeight: FontWeight.w700),
                ),
              ),
            if (extra != null) Text(extra!, style: TextStyle(fontSize: 11, color: scheme.onSurfaceVariant)),
          ],
        ),
      ),
    );
    return expand ? Expanded(child: tile) : tile;
  }
}

/// Bảng thay biểu đồ: hàng (nhãn, giá trị…) — đọc được bằng trình đọc màn hình.
class DataTableLite extends StatelessWidget {
  const DataTableLite({super.key, required this.header, required this.rows});
  final List<String> header;
  final List<List<String>> rows;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    TextStyle hs = TextStyle(fontSize: 12, fontWeight: FontWeight.w700, color: scheme.onSurfaceVariant);
    Widget cell(String s, int i, TextStyle st) => Expanded(
      flex: i == 0 ? 3 : 2,
      child: Text(s, textAlign: i == 0 ? TextAlign.start : TextAlign.end, style: st, maxLines: 2, overflow: TextOverflow.ellipsis),
    );
    if (rows.isEmpty) return const EmptyBlock('Chưa có dữ liệu trong kỳ');
    return Column(
      children: [
        Row(children: [for (final (i, h) in header.indexed) cell(h, i, hs)]),
        const Divider(height: 12),
        for (final r in rows)
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 4),
            child: Row(children: [for (final (i, v) in r.indexed) cell(v, i, const TextStyle(fontSize: 13))]),
          ),
      ],
    );
  }
}

class EmptyBlock extends StatelessWidget {
  const EmptyBlock(this.text, {super.key, this.action});
  final String text;
  final Widget? action;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.symmetric(vertical: 18),
    child: Column(
      children: [
        Text(
          text,
          textAlign: TextAlign.center,
          style: TextStyle(color: Theme.of(context).colorScheme.onSurfaceVariant, fontSize: 13),
        ),
        if (action != null) ...[const SizedBox(height: 8), action!],
      ],
    ),
  );
}

/// Thanh tỉ lệ có hiệu ứng chạy một lần khi giá trị đổi.
class ShareBar extends StatelessWidget {
  const ShareBar({super.key, required this.value, required this.color, this.height = 6});
  final double value;
  final Color color;
  final double height;

  @override
  Widget build(BuildContext context) => ClipRRect(
    borderRadius: BorderRadius.circular(height / 2),
    child: TweenAnimationBuilder<double>(
      tween: Tween(begin: 0, end: value.clamp(0.0, 1.0)),
      duration: const Duration(milliseconds: 600),
      curve: Curves.easeOutCubic,
      builder: (_, v, _) => LinearProgressIndicator(value: v, minHeight: height, color: color, backgroundColor: color.withValues(alpha: 0.15)),
    ),
  );
}

/// Danh sách giao dịch khớp một con số trên biểu đồ (tổng danh sách = con số đó).
void showDrillSheet(BuildContext context, RCtx c, DrillSpec d, {Set<String> otherKeys = const {}}) {
  final items = c.e.drill(c.q, d, otherKeys: otherKeys)..sort((a, b) => c.f.at(b).compareTo(c.f.at(a)));
  showTxnListSheet(context, c, d.title, items, subtitle: '${Fmt.dateShort(d.from)} – ${Fmt.dateShort(d.to.subtract(const Duration(days: 1)))}');
}

void showTxnListSheet(BuildContext context, RCtx c, String title, List<Txn> items, {String? subtitle}) {
  var sum = 0.0;
  for (final t in items) {
    final v = c.e.baseOf(t);
    if (v != null) sum += t.type == TxType.income ? v : (t.type == TxType.expense ? -v : 0);
  }
  Haptic.selectionClick();
  showModalBottomSheet<void>(
    sheetAnimationStyle: kSheetAnim,
    context: context,
    isScrollControlled: true,
    builder: (ctx) => DraggableScrollableSheet(
      expand: false,
      initialChildSize: 0.6,
      maxChildSize: 0.92,
      builder: (ctx, s) => ListView(
        controller: s,
        padding: const EdgeInsets.fromLTRB(16, 4, 16, 24),
        children: [
          Row(
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(title, style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 18)),
                    Text(
                      '${items.length} giao dịch${subtitle == null ? '' : ' · $subtitle'}',
                      style: TextStyle(fontSize: 12, color: Theme.of(ctx).colorScheme.onSurfaceVariant),
                    ),
                  ],
                ),
              ),
              Text(
                c.m(sum.abs()),
                style: TextStyle(fontWeight: FontWeight.w800, fontSize: 16, color: sum >= 0 ? AppColors.income : AppColors.expense),
              ),
            ],
          ),
          const SizedBox(height: 12),
          if (items.isEmpty) const EmptyBlock('Không có giao dịch'),
          for (final (i, t) in items.take(300).indexed)
            c.hide ? ListTile(title: Text(t.categoryName ?? 'Giao dịch'), trailing: const Text('••••••')) : TxTile(txn: t, showDate: true).stagger(i),
        ],
      ),
    ),
  );
}

/// Lịch nhiệt theo ngày: hàng tiêu đề T2..CN, ô ngày tô đậm theo số tiền; ngày tương lai mờ, không có số.
class MonthHeatCalendar extends StatelessWidget {
  const MonthHeatCalendar({
    super.key,
    required this.from,
    required this.days,
    required this.byDay,
    required this.color,
    required this.today,
    this.onTapDay,
    this.hide = false,
    this.holidays = HolidayRange.empty,
    this.holidayColor = Colors.transparent,
  });
  final DateTime from;
  final int days;
  final Map<DateTime, double> byDay;

  /// Lớp ngày lễ: chỉ đánh dấu + nhãn đọc màn hình; màu nhiệt và tổng không đổi.
  final HolidayRange holidays;
  final Color holidayColor;
  final Color color;
  final DateTime today;
  final ValueChanged<DateTime>? onTapDay;
  final bool hide;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final lead = from.weekday - 1;
    final cells = ((lead + days + 6) ~/ 7) * 7;
    final max = byDay.values.fold(0.0, math.max);
    return Column(
      children: [
        Row(
          children: [
            for (final (i, w) in Fmt.weekdaysShort.indexed)
              Expanded(
                child: Center(
                  child: Text(
                    w,
                    style: TextStyle(
                      fontSize: 11,
                      fontWeight: FontWeight.w600,
                      color: i == 6 ? AppColors.expense.withValues(alpha: 0.8) : scheme.onSurfaceVariant,
                    ),
                  ),
                ),
              ),
          ],
        ),
        const SizedBox(height: 6),
        GridView.builder(
          shrinkWrap: true,
          physics: const NeverScrollableScrollPhysics(),
          itemCount: cells,
          gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(crossAxisCount: 7, mainAxisSpacing: 4, crossAxisSpacing: 4, childAspectRatio: 0.82),
          itemBuilder: (_, i) {
            final idx = i - lead;
            if (idx < 0 || idx >= days) return const SizedBox.shrink();
            final d = DateTime(from.year, from.month, from.day + idx);
            final future = d.isAfter(today);
            final v = byDay[d] ?? 0;
            final isToday = d == today;
            final intensity = max == 0 ? 0.0 : v / max;
            final hol = holidays.on(d);
            return Semantics(
              label: '${Fmt.dateShort(d)}: ${future ? 'chưa diễn ra' : (hide ? 'ẩn' : Fmt.compact(v))}${hol.isEmpty ? '' : '. ${holidaySemantics(hol)}'}',
              button: !future,
              excludeSemantics: true,
              child: Pressable(
                scale: 0.92,
                onTap: future || onTapDay == null ? null : () => onTapDay!(d),
                child: Container(
                  decoration: BoxDecoration(
                    color: v > 0 ? color.withValues(alpha: 0.10 + 0.40 * intensity) : scheme.surfaceContainerHighest.withValues(alpha: future ? 0.15 : 0.35),
                    borderRadius: BorderRadius.circular(12),
                    border: isToday ? Border.all(color: scheme.primary, width: 1.5) : null,
                  ),
                  padding: const EdgeInsets.symmetric(vertical: 4, horizontal: 2),
                  child: Column(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      Flexible(
                        child: FittedBox(
                          fit: BoxFit.scaleDown,
                          child: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Text(
                                (idx == 0 && d.day != 1 && days > 31) || (d.day == 1 && idx > 0) ? '${d.day}/${d.month}' : '${d.day}',
                                maxLines: 1,
                                style: TextStyle(
                                  fontSize: 13,
                                  fontWeight: isToday ? FontWeight.w800 : FontWeight.w600,
                                  color: future
                                      ? scheme.onSurfaceVariant.withValues(alpha: 0.5)
                                      : (isToday ? scheme.primary : (d.weekday == 7 ? AppColors.expense.withValues(alpha: 0.85) : scheme.onSurface)),
                                ),
                              ),
                              if (hol.isNotEmpty) ...[const SizedBox(width: 2), HolidayMarker(count: hol.length, color: holidayColor, size: 5)],
                            ],
                          ),
                        ),
                      ),
                      Flexible(
                        child: FittedBox(
                          fit: BoxFit.scaleDown,
                          child: Text(
                            v > 0 ? (hide ? '•••' : Fmt.compact(v)) : '',
                            style: TextStyle(fontSize: 10, fontWeight: FontWeight.w700, color: intensity > 0.6 ? Colors.white : color),
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            );
          },
        ),
      ],
    );
  }
}

/// Lưới tháng (kỳ dài): mỗi ô một tháng với thu / chi / chênh lệch; bấm để mở tháng đó.
class MonthGrid extends StatelessWidget {
  const MonthGrid({super.key, required this.buckets, required this.today, required this.onTap, this.hide = false});
  final List<CashBucket> buckets;
  final DateTime today;
  final ValueChanged<DateTime> onTap;
  final bool hide;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final maxExp = buckets.fold(0.0, (m, b) => math.max(m, b.expense ?? 0));
    String fmt(double v) => hide ? '•••' : Fmt.compact(v);
    return GridView.builder(
      shrinkWrap: true,
      physics: const NeverScrollableScrollPhysics(),
      itemCount: buckets.length,
      gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(crossAxisCount: 3, mainAxisSpacing: 8, crossAxisSpacing: 8, childAspectRatio: 1.05),
      itemBuilder: (_, i) {
        final b = buckets[i];
        final isCur = !today.isBefore(b.from) && today.isBefore(b.to);
        final intensity = maxExp == 0 ? 0.0 : (b.expense ?? 0) / maxExp;
        final empty = b.future || ((b.income ?? 0) == 0 && (b.expense ?? 0) == 0);
        return Pressable(
          scale: 0.95,
          onTap: b.future ? null : () => onTap(b.from),
          child: Container(
            decoration: BoxDecoration(
              color: scheme.surfaceContainerHigh,
              borderRadius: BorderRadius.circular(16),
              border: isCur ? Border.all(color: scheme.primary, width: 1.5) : null,
            ),
            clipBehavior: Clip.antiAlias,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Container(
                  padding: const EdgeInsets.symmetric(vertical: 5),
                  color: isCur ? scheme.primary : (b.future ? scheme.surfaceContainerHighest : AppColors.expense.withValues(alpha: 0.25 + 0.55 * intensity)),
                  child: Text(
                    'Tháng ${b.from.month}',
                    textAlign: TextAlign.center,
                    style: TextStyle(
                      fontSize: 12,
                      fontWeight: FontWeight.w700,
                      color: isCur ? scheme.onPrimary : (b.future ? scheme.onSurfaceVariant : Colors.white),
                    ),
                  ),
                ),
                Expanded(
                  child: Padding(
                    padding: const EdgeInsets.all(6),
                    child: empty
                        ? Center(
                            child: Text('—', style: TextStyle(color: scheme.onSurfaceVariant)),
                          )
                        : FittedBox(
                            fit: BoxFit.scaleDown,
                            child: Column(
                              children: [
                                Text(
                                  '+${fmt(b.income ?? 0)}',
                                  style: const TextStyle(fontSize: 11, color: AppColors.income, fontWeight: FontWeight.w600),
                                ),
                                Text(
                                  '-${fmt(b.expense ?? 0)}',
                                  style: const TextStyle(fontSize: 11, color: AppColors.expense, fontWeight: FontWeight.w600),
                                ),
                                Text(
                                  fmt(b.net ?? 0),
                                  style: TextStyle(fontSize: 14, fontWeight: FontWeight.w800, color: (b.net ?? 0) >= 0 ? scheme.primary : AppColors.expense),
                                ),
                              ],
                            ),
                          ),
                  ),
                ),
              ],
            ),
          ),
        );
      },
    );
  }
}

/// Sankey nguồn thu → nhóm chi (+ phần dư / thiếu hụt). Vẽ tay — nhẹ, không thêm thư viện.
class SankeyChart extends StatelessWidget {
  const SankeyChart({super.key, required this.data, required this.money, this.height = 260});
  final SankeyData data;
  final String Function(double) money;
  final double height;

  static const _palette = [
    Color(0xFF0090FF),
    Color(0xFF30A46C),
    Color(0xFFF76B15),
    Color(0xFF8E4EC6),
    Color(0xFF12A594),
    Color(0xFFFFC53D),
    Color(0xFFE93D82),
    Color(0xFF8D8D86),
  ];

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    Color col(SankeyNode n, int i) => n.color != null ? hexColor(n.color) : _palette[i % _palette.length];
    final left = <(String, double, Color)>[
      for (final (i, n) in data.sources.indexed) (n.label, n.value, col(n, i)),
      if (data.deficit > 0) ('Thiếu hụt', data.deficit, AppColors.warning),
    ];
    final right = <(String, double, Color)>[
      for (final (i, n) in data.sinks.indexed) (n.label, n.value, col(n, i + 3)),
      if (data.surplus > 0) ('Còn dư', data.surplus, scheme.primary),
    ];
    final desc = [
      'Thu ${money(data.income)}, chi ${money(data.expense)}',
      if (data.surplus > 0) 'còn dư ${money(data.surplus)}',
      if (data.deficit > 0) 'thiếu hụt ${money(data.deficit)} (chi vượt thu)',
    ].join(', ');
    return Semantics(
      label: 'Biểu đồ phân bổ thu nhập. $desc',
      excludeSemantics: true,
      child: TweenAnimationBuilder<double>(
        tween: Tween(begin: 0, end: 1),
        duration: Motion.reduced ? Duration.zero : const Duration(milliseconds: 700),
        curve: Curves.easeOutCubic,
        builder: (_, t, _) =>
            CustomPaint(size: Size(double.infinity, height), painter: _SankeyPainter(left, right, t, scheme.onSurface, scheme.onSurfaceVariant, money)),
      ),
    );
  }
}

class _SankeyPainter extends CustomPainter {
  _SankeyPainter(this.left, this.right, this.t, this.text, this.sub, this.money);
  final List<(String, double, Color)> left, right;
  final double t;
  final Color text, sub;
  final String Function(double) money;

  @override
  void paint(Canvas canvas, Size size) {
    final total = math.max(left.fold(0.0, (s, e) => s + e.$2), right.fold(0.0, (s, e) => s + e.$2));
    if (total <= 0) return;
    const nodeW = 10.0, gap = 6.0, labelW = 0.30;
    final lx = size.width * labelW, rx = size.width * (1 - labelW) - nodeW;
    double usable(int n) => size.height - gap * math.max(0, n - 1);
    final ul = usable(left.length), ur = usable(right.length);
    final k = math.min(ul, ur) / total;
    final lRects = <Rect>[], rRects = <Rect>[];
    var y = 0.0;
    for (final e in left) {
      final h = math.max(2.0, e.$2 * k);
      lRects.add(Rect.fromLTWH(lx, y, nodeW, h));
      y += h + gap;
    }
    y = 0;
    for (final e in right) {
      final h = math.max(2.0, e.$2 * k);
      rRects.add(Rect.fromLTWH(rx, y, nodeW, h));
      y += h + gap;
    }
    // Dòng chảy: chia mỗi nút trái theo tỉ lệ sang các nút phải (tổng hai phía bằng nhau)
    final lOff = List<double>.filled(left.length, 0), rOff = List<double>.filled(right.length, 0);
    final rTotal = right.fold(0.0, (s, e) => s + e.$2);
    for (var i = 0; i < left.length; i++) {
      for (var j = 0; j < right.length; j++) {
        final v = left[i].$2 * right[j].$2 / rTotal;
        final h = v * k;
        if (h < 0.3) continue;
        final a = lRects[i], b = rRects[j];
        final y0 = a.top + lOff[i], y1 = b.top + rOff[j];
        lOff[i] += h;
        rOff[j] += h;
        final x0 = a.right, x1 = x0 + (b.left - x0) * t;
        final mx = (x0 + x1) / 2;
        final p = Path()
          ..moveTo(x0, y0)
          ..cubicTo(mx, y0, mx, y1, x1, y1)
          ..lineTo(x1, y1 + h)
          ..cubicTo(mx, y1 + h, mx, y0 + h, x0, y0 + h)
          ..close();
        canvas.drawPath(p, Paint()..color = left[i].$3.withValues(alpha: 0.22 * t));
      }
    }
    for (final (i, r) in lRects.indexed) {
      canvas.drawRRect(RRect.fromRectAndRadius(r, const Radius.circular(3)), Paint()..color = left[i].$3);
      _label(canvas, left[i].$1, money(left[i].$2), Offset(lx - 6, r.center.dy), size.width * labelW - 8, TextAlign.right);
    }
    for (final (i, r) in rRects.indexed) {
      canvas.drawRRect(RRect.fromRectAndRadius(r, const Radius.circular(3)), Paint()..color = right[i].$3.withValues(alpha: t));
      _label(canvas, right[i].$1, money(right[i].$2), Offset(r.right + 6, r.center.dy), size.width * labelW - 8, TextAlign.left);
    }
  }

  void _label(Canvas canvas, String a, String b, Offset at, double w, TextAlign align) {
    final tp = TextPainter(
      text: TextSpan(
        children: [
          TextSpan(
            text: '$a\n',
            style: TextStyle(color: text, fontSize: 11, fontWeight: FontWeight.w600),
          ),
          TextSpan(
            text: b,
            style: TextStyle(color: sub, fontSize: 10),
          ),
        ],
      ),
      textAlign: align,
      textDirection: TextDirection.ltr,
      maxLines: 2,
      ellipsis: '…',
    )..layout(maxWidth: math.max(10, w));
    final dx = align == TextAlign.right ? at.dx - tp.width : at.dx;
    tp.paint(canvas, Offset(dx, at.dy - tp.height / 2));
  }

  @override
  bool shouldRepaint(_SankeyPainter o) => o.t != t || o.left != left || o.right != right || o.text != text;
}

/// Bảng màu phân biệt cao cho danh mục không có màu riêng / trùng màu.
List<Color> distinctColors(List<CategoryRow> rows) {
  const palette = <Color>[
    Color(0xFF0090FF),
    Color(0xFF30A46C),
    Color(0xFFF76B15),
    Color(0xFF8E4EC6),
    Color(0xFF12A594),
    Color(0xFFFFC53D),
    Color(0xFFE5484D),
    Color(0xFF3E63DD),
    Color(0xFFE93D82),
    Color(0xFF46A758),
    Color(0xFFAD7F58),
    Color(0xFF8D8D86),
  ];
  final used = <String>{};
  final out = <Color>[];
  for (final (i, r) in rows.indexed) {
    final raw = r.color?.toUpperCase();
    Color c;
    if (r.isOther) {
      c = const Color(0xFF8D8D86);
    } else if (raw != null && !used.contains(raw)) {
      c = hexColor(raw);
    } else {
      c = palette.firstWhere((p) => !used.contains(colorHex(p).toUpperCase()), orElse: () => AppColors.autoPalette[i % AppColors.autoPalette.length]);
    }
    used.add(colorHex(c).toUpperCase());
    out.add(c);
  }
  return out;
}
