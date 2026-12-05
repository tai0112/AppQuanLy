// Biểu đồ Thị trường: chỉ điểm giá THẬT từ máy chủ (không nội suy, không điểm giả), trục thời gian theo mốc thực,
// trục giá có mốc đọc, chạm để xem giá tại mốc, thống kê kỳ, so sánh mua/bán, bảng lịch sử.
// Trạng thái tải giữ theo KHOÁ (loại giá × kỳ): đổi nhanh A→B→A không để kết quả cũ đè lựa chọn hiện tại, không gắn nhãn mới lên số liệu cũ.
import 'dart:math' as math;

import 'package:fl_chart/fl_chart.dart';
import 'package:flutter/material.dart';
import 'package:flutter_animate/flutter_animate.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../core/format.dart';
import '../core/motion.dart';
import '../core/theme.dart';
import '../core/ui.dart';
import '../data/api.dart';
import '../data/market.dart';
import 'market_cards.dart';

// ───────────────────────────── Phần tính toán (thuần, có test) ─────────────────────────────

/// Trục giá: 3–5 mốc "tròn", không chia cho 0 khi giá phẳng.
class MarketAxis {
  const MarketAxis(this.min, this.max, this.step);
  final double min, max, step;

  static double _nice(double raw) {
    if (raw <= 0 || !raw.isFinite) return 1;
    final e = math.pow(10, (math.log(raw) / math.ln10).floor()).toDouble();
    final f = raw / e;
    return (f <= 1 ? 1 : (f <= 2 ? 2 : (f <= 2.5 ? 2.5 : (f <= 5 ? 5 : 10)))) * e;
  }

  static MarketAxis of(double lo, double hi) {
    if (hi < lo) (lo, hi) = (hi, lo);
    if ((hi - lo).abs() <= hi.abs() * 1e-9) {
      // Giá phẳng: lấy biên ±1% (tối thiểu rất nhỏ cho tỷ giá chéo) để vẫn có trục đọc được
      final step = _nice(math.max(hi.abs() * 0.01, 1e-6));
      return MarketAxis(lo - step, hi + step, step);
    }
    final step = _nice((hi - lo) / 4);
    var min = (lo / step).floor() * step, max = (hi / step).ceil() * step;
    if (max - min < step * 2) max = min + step * 2;
    return MarketAxis(min, max, step);
  }
}

/// Nhãn trục giá gọn: giá vàng "151,5tr"; tỷ giá giữ số thường với số lẻ vừa đủ phân biệt các mốc.
String marketAxisLabel(double v, double step) {
  bool whole(double x) => (x - x.roundToDouble()).abs() <= 1e-6 * math.max(1, x.abs());
  int dec(double s) {
    var d = 0; // số lẻ ít nhất để bước trục thành số nguyên → các mốc không bị trùng nhãn
    while (d < 8 && !whole(s * math.pow(10, d))) {
      d++;
    }
    return d;
  }

  if (step >= 1e5 && v.abs() >= 1e6) return '${Fmt.money(v / 1e6, symbol: '', decimals: dec(step / 1e6)).trim()}tr';
  return Fmt.money(v, symbol: '', decimals: dec(step)).trim();
}

/// Thống kê kỳ đang xem. Đầu kỳ = giá đầu kỳ (điểm trước khoảng) nếu có, không thì điểm thật đầu tiên — có nhãn rõ.
class MarketPeriodStats {
  const MarketPeriodStats({
    required this.start,
    required this.startAt,
    required this.startIsBaseline,
    required this.end,
    required this.endAt,
    required this.high,
    required this.low,
    required this.realCount,
  });
  final double start, end, high, low;
  final DateTime startAt, endAt;
  final bool startIsBaseline;
  final int realCount;

  double get change => end - start;
  double? get pct => start > 0 ? change / start * 100 : null;

  /// null = không có điểm thật nào trong kỳ (không tính thống kê, không suy diễn).
  static MarketPeriodStats? of(MarketHistory h) {
    final real = h.real;
    if (real.isEmpty) return null;
    final b = h.baseline;
    final values = real.map((p) => p.value);
    return MarketPeriodStats(
      start: b?.value ?? real.first.value,
      startAt: b?.at ?? real.first.at,
      startIsBaseline: b != null,
      end: real.last.value,
      endAt: real.last.at,
      // Máy chủ tính cao/thấp trên toàn bộ điểm thật (cả khi đã rút gọn để vẽ); máy chủ cũ → tính trên các điểm đang có
      high: h.max ?? values.reduce(math.max),
      low: h.min ?? values.reduce(math.min),
      realCount: real.length,
    );
  }
}

/// Điểm vẽ: giá đầu kỳ được đặt ở biên trái của khoảng (không kéo trục ra ngoài), vẫn nhớ mốc thật để ghi trong tooltip.
class MarketDrawPoint {
  const MarketDrawPoint(this.x, this.at, this.value, this.baseline);
  final DateTime x, at;
  final double value;
  final bool baseline;
}

List<MarketDrawPoint> marketDrawPoints(MarketHistory h, DateTime from) => [
  for (final p in h.points) MarketDrawPoint(p.baseline && p.at.isBefore(from) ? from : p.at, p.at, p.value, p.baseline),
];

// ───────────────────────────── Biểu đồ ─────────────────────────────

class MarketSeries {
  const MarketSeries(this.side, this.history, this.color, {this.dashed = false});
  final String side;
  final MarketHistory history;
  final Color color;
  final bool dashed;
}

/// Biểu đồ bậc thang (giá giữ nguyên tới lần đổi kế tiếp) với trục thời gian thật, trục giá, tooltip theo từng chuỗi.
class MarketLineChart extends StatelessWidget {
  const MarketLineChart({super.key, required this.series, required this.from, required this.to, this.height = 220});
  final List<MarketSeries> series;
  final DateTime from, to;
  final double height;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final draws = [for (final s in series) marketDrawPoints(s.history, from)];
    final all = [for (final d in draws) ...d];
    final x0 = from.millisecondsSinceEpoch.toDouble();
    double xOf(DateTime t) => (t.millisecondsSinceEpoch - x0) / 3.6e6; // giờ kể từ đầu khoảng
    final maxX = math.max(xOf(to), all.isEmpty ? 1.0 : all.map((p) => xOf(p.x)).reduce(math.max));
    final axis = MarketAxis.of(all.map((p) => p.value).reduce(math.min), all.map((p) => p.value).reduce(math.max));
    final spanH = maxX;
    final labelStyle = TextStyle(fontSize: 10.5, color: scheme.onSurfaceVariant, fontFeatures: const [FontFeature.tabularFigures()]);
    final scaler = MediaQuery.textScalerOf(context);
    final yLabels = [for (var v = axis.min; v <= axis.max + axis.step / 2; v += axis.step) marketAxisLabel(v, axis.step)];
    final tp = TextPainter(textDirection: TextDirection.ltr, textScaler: scaler);
    var reserved = 0.0;
    for (final l in yLabels) {
      tp.text = TextSpan(text: l, style: labelStyle);
      tp.layout();
      reserved = math.max(reserved, tp.width);
    }
    tp.dispose();
    String xLabel(double h) {
      final t = DateTime.fromMillisecondsSinceEpoch((x0 + h * 3.6e6).round());
      if (spanH <= 48) return Fmt.time(t);
      if (spanH <= 24 * 120) return '${t.day.toString().padLeft(2, '0')}/${t.month.toString().padLeft(2, '0')}';
      return '${t.month.toString().padLeft(2, '0')}/${(t.year % 100).toString().padLeft(2, '0')}';
    }

    return LayoutBuilder(
      builder: (context, c) {
        // 3–5 nhãn thời gian tuỳ độ rộng và cỡ chữ
        final n = (c.maxWidth / (scaler.scale(1) * 90)).floor().clamp(2, 5);
        return SizedBox(
          height: height,
          child: LineChart(
            LineChartData(
              minX: 0,
              maxX: maxX <= 0 ? 1 : maxX,
              minY: axis.min,
              maxY: axis.max,
              clipData: const FlClipData.all(),
              gridData: FlGridData(
                drawVerticalLine: false,
                horizontalInterval: axis.step,
                getDrawingHorizontalLine: (_) => FlLine(color: scheme.outlineVariant.withValues(alpha: 0.45), strokeWidth: 1),
              ),
              borderData: FlBorderData(show: false),
              titlesData: FlTitlesData(
                topTitles: const AxisTitles(),
                rightTitles: const AxisTitles(),
                leftTitles: AxisTitles(
                  sideTitles: SideTitles(
                    showTitles: true,
                    interval: axis.step,
                    reservedSize: reserved + 8,
                    getTitlesWidget: (v, meta) => SideTitleWidget(
                      meta: meta,
                      space: 4,
                      child: Text(marketAxisLabel(v, axis.step), style: labelStyle),
                    ),
                  ),
                ),
                bottomTitles: AxisTitles(
                  sideTitles: SideTitles(
                    showTitles: true,
                    reservedSize: 22 * scaler.scale(1).clamp(1, 1.6),
                    interval: (maxX <= 0 ? 1 : maxX) / n,
                    getTitlesWidget: (v, meta) => SideTitleWidget(
                      meta: meta,
                      fitInside: SideTitleFitInsideData.fromTitleMeta(meta, distanceFromEdge: 0),
                      child: Text(xLabel(v), style: labelStyle),
                    ),
                  ),
                ),
              ),
              lineTouchData: LineTouchData(
                touchTooltipData: LineTouchTooltipData(
                  fitInsideHorizontally: true,
                  fitInsideVertically: true,
                  maxContentWidth: 220,
                  getTooltipColor: (_) => scheme.inverseSurface,
                  getTooltipItems: (spots) => [
                    for (final s in spots)
                      () {
                        // Ánh xạ theo TỪNG chuỗi (không dùng chỉ số chung) → mốc / loại giá / giá luôn khớp điểm được chạm
                        final p = draws[s.barIndex][s.spotIndex];
                        final se = series[s.barIndex];
                        return LineTooltipItem(
                          '${series.length > 1 ? '${marketSideLabel(se.side)}: ' : ''}${marketPrice(p.value)}\n'
                          '${p.baseline ? 'Giá đầu kỳ · từ mốc ${Fmt.dateTime(p.at)}' : Fmt.dateTime(p.at)}',
                          TextStyle(color: scheme.onInverseSurface, fontWeight: FontWeight.w700, fontSize: 11.5),
                        );
                      }(),
                  ],
                ),
              ),
              lineBarsData: [
                for (final (i, s) in series.indexed)
                  LineChartBarData(
                    spots: [for (final p in draws[i]) FlSpot(xOf(p.x), p.value)],
                    isStepLineChart: true, // giá niêm yết giữ nguyên tới lần công bố kế tiếp — không nội suy đường cong
                    color: s.color,
                    barWidth: 2.4,
                    dashArray: s.dashed ? const [6, 4] : null,
                    dotData: FlDotData(show: true, checkToShowDot: (spot, bar) => bar.spots.length <= 30 || spot == bar.spots.last),
                    belowBarData: BarAreaData(
                      show: series.length == 1,
                      gradient: LinearGradient(
                        colors: [s.color.withValues(alpha: 0.16), s.color.withValues(alpha: 0)],
                        begin: Alignment.topCenter,
                        end: Alignment.bottomCenter,
                      ),
                    ),
                  ),
              ],
            ),
            duration: Motion.d(context, const Duration(milliseconds: 380)),
            curve: Curves.easeOutCubic,
          ),
        );
      },
    );
  }
}

// ───────────────────────────── Khối lịch sử (chọn loại giá / kỳ, tải theo khoá) ─────────────────────────────

class _Slot {
  MarketHistory? h;
  bool loading = false;
  String? error;
}

/// Cặp loại giá so sánh được (cùng nguồn, cùng đơn vị): vàng mua/bán, tỷ giá mua CK/bán. Tham chiếu không so sánh.
List<String>? marketComparePair(MarketInstrument i) {
  if (i.sides.contains('buy') && i.sides.contains('sell')) return const ['buy', 'sell'];
  if (i.sides.contains('buyTransfer') && i.sides.contains('sell')) return const ['buyTransfer', 'sell'];
  return null;
}

class MarketHistoryPanel extends ConsumerStatefulWidget {
  const MarketHistoryPanel({
    super.key,
    required this.repo,
    required this.inst,
    required this.preferredSide,
    this.cross = false,
    this.baseCode = 'VND',
    this.compact = false,
    this.onOpenDetail,
  });
  final MarketRepository repo;
  final MarketInstrument inst;
  final String preferredSide;

  /// Giá đang hiện là tỷ giá chéo theo [baseCode] — lịch sử chỉ có chuỗi gốc VND của nguồn (ghi rõ).
  final bool cross;
  final String baseCode;

  /// Bản gọn cho trang danh sách: 7/30/90 ngày, không bảng lịch sử, có link "Xem chi tiết".
  final bool compact;
  final VoidCallback? onOpenDetail;

  @override
  ConsumerState<MarketHistoryPanel> createState() => _MarketHistoryPanelState();
}

class _MarketHistoryPanelState extends ConsumerState<MarketHistoryPanel> {
  static const compare = 'compare';
  late String _mode = widget.inst.sides.contains(widget.preferredSide) ? widget.preferredSide : (widget.inst.sides.firstOrNull ?? 'reference');
  int _days = 30;
  final Map<String, _Slot> _slots = {};
  DateTime? _dataAt;
  int _tableShown = 10;

  List<String> get _sides => _mode == compare ? (marketComparePair(widget.inst) ?? [widget.inst.sides.first]) : [_mode];
  String _key(String side) => '$side|$_days';

  @override
  void initState() {
    super.initState();
    _dataAt = widget.repo.loadedAt;
    WidgetsBinding.instance.addPostFrameCallback((_) => _ensure());
  }

  void _ensure() {
    if (!mounted || widget.inst.sides.isEmpty) return;
    for (final side in _sides) {
      final key = _key(side);
      final slot = _slots.putIfAbsent(key, _Slot.new);
      if (slot.loading || slot.h != null) continue;
      slot
        ..loading = true
        ..error = null;
      final days = _days;
      widget.repo
          .history(widget.inst.id, side, days)
          .then((h) {
            if (!mounted || _slots[key] != slot) return; // đã làm mới / huỷ → bỏ kết quả cũ
            setState(() {
              slot
                ..h = h
                ..loading = false;
            });
          })
          .catchError((Object e) {
            if (!mounted || _slots[key] != slot) return;
            setState(() {
              slot
                ..loading = false
                ..error = e is ApiException
                    ? (e.offline
                          ? 'Không có kết nối mạng và chưa có bản lưu cho lựa chọn này'
                          : (e.status == 404 ? 'Máy chủ chưa có lịch sử cho mã này' : 'Không tải được lịch sử'))
                    : 'Dữ liệu lịch sử không đọc được';
            });
          });
    }
    setState(() {});
  }

  void _select({String? mode, int? days}) {
    Haptic.selectionClick();
    setState(() {
      if (mode != null) _mode = mode;
      if (days != null) _days = days;
      _tableShown = 10;
    });
    _ensure();
  }

  void _retry() {
    _slots.removeWhere((_, s) => s.error != null);
    _ensure();
  }

  @override
  Widget build(BuildContext context) {
    // Có giá mới / cấu hình mới → bỏ lịch sử đang giữ và tải lại đúng lựa chọn hiện tại
    if (widget.repo.loadedAt != _dataAt) {
      _dataAt = widget.repo.loadedAt;
      _slots.clear();
      WidgetsBinding.instance.addPostFrameCallback((_) => _ensure());
    }
    final scheme = Theme.of(context).colorScheme;
    final inst = widget.inst;
    final pair = widget.cross ? null : marketComparePair(inst);
    final slots = [for (final s in _sides) _slots[_key(s)]];
    final ready = slots.every((s) => s?.h != null);
    final err = slots.where((s) => s?.h == null && s?.error != null).firstOrNull?.error;
    final selection = _mode == compare
        ? 'so sánh ${marketSideLabel(pair![0]).toLowerCase()} – ${marketSideLabel(pair[1]).toLowerCase()}'
        : marketSideLabel(_mode).toLowerCase();
    final daysLabel = _days == 365 ? '1 năm' : '$_days ngày';
    final h0 = ready ? slots.first!.h! : null;
    final unit = h0 == null ? marketUnitText(inst) : '${h0.currency}/${marketUnitLabel(h0.unit)}';

    Widget body;
    if (err != null) {
      body = _Message(
        icon: Icons.cloud_off_rounded,
        text: err,
        action: TextButton.icon(onPressed: _retry, icon: const Icon(Icons.refresh_rounded, size: 18), label: const Text('Thử lại')),
      );
    } else if (!ready) {
      body = _ChartSkeleton(height: widget.compact ? 200 : 240, caption: 'Đang tải $selection · $daysLabel');
    } else {
      body = _content(context, [for (final s in slots) s!.h!]);
    }

    return AppCard(
      padding: const EdgeInsets.fromLTRB(16, 14, 16, 12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(widget.compact ? 'Biểu đồ' : 'Biến động giá', style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 16)),
              ),
              if (slots.any((s) => s?.loading == true) && ready) const SizedBox(width: 14, height: 14, child: CircularProgressIndicator(strokeWidth: 2)),
              if (widget.onOpenDetail != null)
                marketTight(context)
                    ? IconButton(onPressed: widget.onOpenDetail, tooltip: 'Xem chi tiết', icon: const Icon(Icons.open_in_new_rounded, size: 20))
                    : TextButton(onPressed: widget.onOpenDetail, child: const Text('Xem chi tiết')),
            ],
          ),
          Text(
            [
              if (widget.cross)
                'Lịch sử ${inst.code}/VND (chưa có lịch sử cặp ${inst.code}/${widget.baseCode})'
              else
                selection[0].toUpperCase() + selection.substring(1),
              inst.sourceName,
              unit,
            ].join(' · '),
            style: TextStyle(fontSize: 12, color: scheme.onSurfaceVariant),
          ),
          if (inst.sides.length > 1 || pair != null) ...[
            const SizedBox(height: 8),
            Wrap(
              spacing: 6,
              runSpacing: 6,
              children: [
                for (final s in inst.sides)
                  ChoiceChip(
                    label: Text(marketSideLabel(s, short: true)),
                    tooltip: marketSideLabel(s),
                    selected: s == _mode,
                    showCheckmark: false,
                    visualDensity: VisualDensity.compact,
                    onSelected: (_) => _select(mode: s),
                  ),
                if (pair != null)
                  ChoiceChip(
                    avatar: const Icon(Icons.compare_arrows_rounded, size: 16),
                    label: const Text('So sánh'),
                    tooltip: 'So sánh ${marketSideLabel(pair[0]).toLowerCase()} và ${marketSideLabel(pair[1]).toLowerCase()}',
                    selected: _mode == compare,
                    showCheckmark: false,
                    visualDensity: VisualDensity.compact,
                    onSelected: (_) => _select(mode: compare),
                  ),
              ],
            ),
          ],
          const SizedBox(height: 10),
          AnimatedSwitcher(
            duration: Motion.d(context, const Duration(milliseconds: 220)),
            child: KeyedSubtree(key: ValueKey('$_mode|$_days|$ready|${err != null}'), child: body),
          ),
          const SizedBox(height: 8),
          Wrap(
            spacing: 6,
            runSpacing: 6,
            children: [
              for (final d in widget.compact ? const [7, 30, 90] : const [7, 30, 90, 365])
                Semantics(
                  label: d == 365 ? 'Xem 1 năm' : 'Xem $d ngày',
                  selected: d == _days,
                  child: ChoiceChip(
                    label: Text(d == 365 ? '1 năm' : '$d ngày'),
                    selected: d == _days,
                    showCheckmark: false,
                    visualDensity: VisualDensity.compact,
                    onSelected: (_) => _select(days: d),
                  ),
                ),
            ],
          ),
          if (ready) ...[
            const SizedBox(height: 6),
            Text(
              [
                'Chỉ điểm giá thật, không nội suy',
                if (h0!.downsampled) 'biểu đồ rút gọn còn điểm cuối mỗi ngày${h0.max != null ? ', cao/thấp tính trên toàn bộ điểm' : ''}',
                if (h0.cachedAt != null) 'ngoại tuyến · bản lưu lúc ${Fmt.dateTime(h0.cachedAt!)}',
              ].join(' · '),
              style: TextStyle(fontSize: 11, color: scheme.onSurfaceVariant),
            ),
          ],
          if (ready && !widget.compact && _mode != compare) _HistoryTable(history: h0!, shown: _tableShown, onMore: () => setState(() => _tableShown += 20)),
        ],
      ),
    );
  }

  Widget _content(BuildContext context, List<MarketHistory> hs) {
    final scheme = Theme.of(context).colorScheme;
    final h = hs.first;
    final real = h.real;
    final b = h.baseline;
    // 0 / chỉ giá đầu kỳ / 1 điểm: không vẽ đường xu hướng giả
    if (hs.every((x) => x.points.length < 2)) {
      final String text;
      if (real.isEmpty && b == null) {
        text = 'Chưa có lịch sử trong khoảng này.\nLịch sử chỉ gồm các lần giá thật thay đổi.';
      } else if (real.isEmpty) {
        text = 'Chưa có điểm giá mới trong kỳ.\nGiá đầu kỳ ${marketPrice(b!.value)} (từ mốc ${Fmt.dateTime(b.at)}).';
      } else {
        text = 'Mới có 1 điểm giá: ${marketPrice(real.first.value)} lúc ${Fmt.dateTime(real.first.at)}.\nChưa đủ dữ liệu để xem xu hướng.';
      }
      return _Message(icon: Icons.show_chart_rounded, text: text);
    }
    final now = DateTime.now();
    final from = h.from ?? hs.expand((x) => x.points).map((p) => p.at).reduce((a, c) => a.isBefore(c) ? a : c);
    final to = h.to ?? now;
    final colors = [scheme.primary, scheme.tertiary];
    final series = [for (final (i, x) in hs.indexed) MarketSeries(_sides[i], x, colors[i % 2], dashed: i == 1)];
    final stats = hs.length == 1 ? MarketPeriodStats.of(h) : null;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (series.length > 1)
          Padding(
            padding: const EdgeInsets.only(bottom: 6),
            child: Wrap(
              spacing: 14,
              children: [for (final s in series) _Legend(color: s.color, dashed: s.dashed, label: marketSideLabel(s.side))],
            ),
          ),
        Semantics(
          label: stats == null
              ? 'Biểu đồ so sánh ${series.map((s) => marketSideLabel(s.side)).join(' và ')}, xem bảng giá trong chi tiết'
              : 'Biểu đồ giá từ ${marketPrice(stats.start)} đến ${marketPrice(stats.end)}, cao nhất ${marketPrice(stats.high)}, thấp nhất ${marketPrice(stats.low)}',
          child: MarketLineChart(series: series, from: from, to: to, height: widget.compact ? 200 : 250),
        ),
        if (stats != null) ...[const SizedBox(height: 10), _StatsGrid(stats: stats)],
      ],
    );
  }
}

class _Legend extends StatelessWidget {
  const _Legend({required this.color, required this.dashed, required this.label});
  final Color color;
  final bool dashed;
  final String label;

  @override
  Widget build(BuildContext context) => Row(
    mainAxisSize: MainAxisSize.min,
    children: [
      SizedBox(width: 22, height: 10, child: CustomPaint(painter: _LegendLine(color, dashed))),
      const SizedBox(width: 6),
      Text(label, style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w600)),
    ],
  );
}

class _LegendLine extends CustomPainter {
  _LegendLine(this.color, this.dashed);
  final Color color;
  final bool dashed;

  @override
  void paint(Canvas canvas, Size size) {
    final p = Paint()
      ..color = color
      ..strokeWidth = 2.4;
    final y = size.height / 2;
    if (!dashed) {
      canvas.drawLine(Offset(0, y), Offset(size.width, y), p);
      return;
    }
    for (var x = 0.0; x < size.width; x += 9) {
      canvas.drawLine(Offset(x, y), Offset(math.min(x + 5, size.width), y), p);
    }
  }

  @override
  bool shouldRepaint(_LegendLine old) => old.color != color || old.dashed != dashed;
}

class _StatsGrid extends StatelessWidget {
  const _StatsGrid({required this.stats});
  final MarketPeriodStats stats;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final pct = stats.pct;
    final trend = stats.change == 0 ? MarketTrend.flat : (stats.change > 0 ? MarketTrend.up : MarketTrend.down);
    final changeView = MarketChangeView(trend, stats.change.abs(), pct, ref: stats.end);
    Widget tile(String label, String value, {String? caption, Color? color}) => SizedBox(
      width: 150,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(label, style: TextStyle(fontSize: 11.5, color: scheme.onSurfaceVariant)),
          Text(
            value,
            style: TextStyle(fontWeight: FontWeight.w700, fontSize: 14, color: color, fontFeatures: const [FontFeature.tabularFigures()]),
          ),
          if (caption != null) Text(caption, style: TextStyle(fontSize: 10.5, color: scheme.onSurfaceVariant)),
        ],
      ),
    );
    return Wrap(
      spacing: 8,
      runSpacing: 10,
      children: [
        tile(
          'Đầu kỳ',
          marketPrice(stats.start),
          caption: stats.startIsBaseline ? 'giá từ mốc ${Fmt.dateShort(stats.startAt)}' : 'điểm đầu ${Fmt.dateShort(stats.startAt)}',
        ),
        tile('Cuối kỳ', marketPrice(stats.end), caption: Fmt.dateShort(stats.endAt)),
        tile('Cao nhất', marketPrice(stats.high)),
        tile('Thấp nhất', marketPrice(stats.low)),
        tile(
          'Thay đổi trong kỳ',
          changeView.text,
          color: trend == MarketTrend.flat ? null : (trend == MarketTrend.up ? AppColors.income : AppColors.expense),
          caption: '${stats.realCount} lần giá thay đổi',
        ),
      ],
    );
  }
}

/// Bảng lịch sử: mới nhất trước, đủ chữ số, mức đổi so với điểm liền trước; hiện dần (không dựng hàng nghìn dòng một lúc).
class _HistoryTable extends StatelessWidget {
  const _HistoryTable({required this.history, required this.shown, required this.onMore});
  final MarketHistory history;
  final int shown;
  final VoidCallback onMore;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final pts = history.points; // tăng dần, giá đầu kỳ đứng đầu
    if (pts.isEmpty) return const SizedBox.shrink();
    final rows = pts.reversed.take(shown).toList();
    return Padding(
      padding: const EdgeInsets.only(top: 12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text('Lịch sử giá (${marketSideLabel(history.side).toLowerCase()})', style: const TextStyle(fontWeight: FontWeight.w700)),
          const SizedBox(height: 4),
          for (final p in rows)
            () {
              final i = pts.indexOf(p);
              final prev = i > 0 ? pts[i - 1] : null;
              final c = prev == null ? null : p.value - prev.value;
              return Padding(
                padding: const EdgeInsets.symmetric(vertical: 6),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Expanded(
                      child: Text(
                        p.baseline ? '${Fmt.dateTime(p.at)}\nGiá đầu kỳ (trước khoảng đang xem)' : Fmt.dateTime(p.at),
                        style: TextStyle(fontSize: 12.5, color: scheme.onSurfaceVariant),
                      ),
                    ),
                    Column(
                      crossAxisAlignment: CrossAxisAlignment.end,
                      children: [
                        Text(
                          marketPrice(p.value),
                          style: const TextStyle(fontWeight: FontWeight.w700, fontFeatures: [FontFeature.tabularFigures()]),
                        ),
                        if (c != null)
                          Text(
                            c == 0 ? 'Không đổi' : '${c > 0 ? '+' : '−'}${marketPrice(c.abs())}',
                            style: TextStyle(fontSize: 11.5, color: c == 0 ? scheme.onSurfaceVariant : (c > 0 ? AppColors.income : AppColors.expense)),
                          ),
                      ],
                    ),
                  ],
                ),
              );
            }(),
          if (pts.length > shown)
            Align(
              alignment: Alignment.centerLeft,
              child: TextButton(onPressed: onMore, child: Text('Xem thêm (${pts.length - shown})')),
            ),
        ],
      ),
    );
  }
}

class _Message extends StatelessWidget {
  const _Message({required this.icon, required this.text, this.action});
  final IconData icon;
  final String text;
  final Widget? action;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return ConstrainedBox(
      constraints: const BoxConstraints(minHeight: 140),
      child: Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(icon, color: scheme.onSurfaceVariant),
            const SizedBox(height: 6),
            Text(
              text,
              textAlign: TextAlign.center,
              style: TextStyle(color: scheme.onSurfaceVariant, fontSize: 12.5),
            ),
            ?action,
          ],
        ),
      ),
    );
  }
}

class _ChartSkeleton extends StatelessWidget {
  const _ChartSkeleton({required this.height, required this.caption});
  final double height;
  final String caption;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Container(
          height: height - 20,
          decoration: BoxDecoration(color: scheme.surfaceContainerHighest.withValues(alpha: 0.6), borderRadius: BorderRadius.circular(12)),
        ).animate(onPlay: (c) => Motion.reduced ? null : c.repeat()).shimmer(duration: 1300.ms, color: scheme.surface.withValues(alpha: 0.5)),
        const SizedBox(height: 4),
        Text(caption, style: TextStyle(fontSize: 11.5, color: scheme.onSurfaceVariant)),
      ],
    );
  }
}
