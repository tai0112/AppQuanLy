// Thẻ giá Thị trường: phân tầng (tên / thông tin nguồn → các mức giá → biến động), không dồn mọi thứ trên một hàng.
// Giá luôn đủ chữ số, không cắt; thiếu chỗ (màn hẹp, chữ lớn, số dài) thì xếp dọc. Thiếu dữ liệu nói bằng chữ, không dùng dấu gạch.
import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../core/format.dart';
import '../core/theme.dart';
import '../core/ui.dart';
import '../data/market.dart';

IconData marketKindIcon(String kind) => switch (kind) {
  MarketKinds.gold => Icons.diamond_rounded,
  MarketKinds.fuel => Icons.local_gas_station_rounded,
  _ => Icons.currency_exchange_rounded,
};

/// "Vùng 1" (xăng dầu) / "Khu vực HCM" (vàng).
String marketRegionText(MarketInstrument i) => i.kind == MarketKinds.fuel ? 'Vùng ${i.region}' : 'Khu vực ${i.region}';

/// Đơn vị giá: "VND/lượng", "VND/lít", "VND/kg"; ngoại tệ "VND/1 USD".
String marketUnitText(MarketInstrument i) => '${i.currency}/${marketUnitLabel(i.unit)}';

/// Nhãn loại giá trên thẻ (tham chiếu / tính chéo ghi rõ).
String marketCellLabel(String side, {bool cross = false, bool short = false}) => cross ? 'Tham chiếu (tính chéo)' : marketSideLabel(side, short: short);

/// Chỗ hẹp (màn nhỏ hoặc chữ phóng to): nút có chữ → nút biểu tượng (vẫn có tooltip / nhãn đọc màn hình).
bool marketTight(BuildContext context) => MediaQuery.sizeOf(context).width / MediaQuery.textScalerOf(context).scale(1) < 330;

class MarketCodeBadge extends StatelessWidget {
  const MarketCodeBadge(this.text, {super.key, this.kind = MarketKinds.fx});
  final String text;
  final String kind;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return ExcludeSemantics(
      child: Container(
        width: 44,
        height: 40,
        alignment: Alignment.center,
        decoration: BoxDecoration(color: scheme.primary.withValues(alpha: 0.10), borderRadius: BorderRadius.circular(12)),
        child: kind == MarketKinds.fx
            ? Padding(
                padding: const EdgeInsets.symmetric(horizontal: 4),
                child: FittedBox(
                  child: Text(
                    text,
                    style: TextStyle(fontWeight: FontWeight.w800, fontSize: 12, color: scheme.primary),
                  ),
                ),
              )
            : Icon(marketKindIcon(kind), size: 20, color: scheme.primary),
      ),
    );
  }
}

/// Biến động của MỘT loại giá: biểu tượng + dấu + số (không chỉ dựa vào màu). Không có kỳ trước → không hiện gì.
class MarketChangeLine extends StatelessWidget {
  const MarketChangeLine({super.key, required this.quote, required this.sideLabel, this.showSide = false, this.fontSize = 12});
  final MarketQuote? quote;
  final String sideLabel;

  /// Ghi rõ biến động thuộc loại giá nào (khi chỉ hiện một loại giá).
  final bool showSide;
  final double fontSize;

  @override
  Widget build(BuildContext context) {
    final v = MarketChangeView.of(quote);
    if (v == null) return const SizedBox.shrink();
    final scheme = Theme.of(context).colorScheme;
    final color = switch (v.trend) {
      MarketTrend.up => AppColors.income,
      MarketTrend.down => AppColors.expense,
      MarketTrend.flat => scheme.onSurfaceVariant,
    };
    return Semantics(
      label: v.semantics(sideLabel),
      child: ExcludeSemantics(
        child: Text.rich(
          TextSpan(
            children: [
              if (v.trend != MarketTrend.flat)
                WidgetSpan(
                  alignment: PlaceholderAlignment.middle,
                  child: Padding(
                    padding: const EdgeInsets.only(right: 3),
                    child: Icon(v.trend == MarketTrend.up ? Icons.trending_up_rounded : Icons.trending_down_rounded, size: fontSize + 3, color: color),
                  ),
                ),
              TextSpan(text: v.text),
              if (showSide) TextSpan(text: ' · ${sideLabel.toLowerCase()}'),
            ],
          ),
          style: TextStyle(fontSize: fontSize, fontWeight: FontWeight.w600, color: color, fontFeatures: const [FontFeature.tabularFigures()]),
        ),
      ),
    );
  }
}

/// Các ô giá: nhãn trên – số dưới. Đủ chỗ thì hai ô cạnh nhau, thiếu chỗ thì mỗi ô một hàng (đo theo chỗ thật, không theo cả màn hình).
class MarketPriceGrid extends StatelessWidget {
  const MarketPriceGrid({super.key, required this.sides, required this.quotes, this.cross = false, this.big = false});
  final List<String> sides;
  final Map<String, MarketQuote> quotes;
  final bool cross;
  final bool big;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final priceStyle = TextStyle(fontWeight: FontWeight.w800, fontSize: big ? 24 : 21, height: 1.15, fontFeatures: const [FontFeature.tabularFigures()]);
    final missingStyle = TextStyle(fontSize: big ? 16 : 15, fontWeight: FontWeight.w600, color: scheme.onSurfaceVariant, height: 1.35);
    final labelStyle = TextStyle(fontSize: 12.5, color: scheme.onSurfaceVariant);
    final scaler = MediaQuery.textScalerOf(context);
    String priceText(String s) => quotes[s] == null ? 'Chưa có giá' : marketPrice(quotes[s]!.value);
    String label(String s) => marketCellLabel(s, cross: cross);

    Widget cell(String s) => Semantics(
      label: '${label(s)}: ${priceText(s)}',
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          ExcludeSemantics(child: Text(label(s), style: labelStyle)),
          const SizedBox(height: 2),
          ExcludeSemantics(child: Text(priceText(s), style: quotes[s] == null ? missingStyle : priceStyle)),
          if (quotes[s] != null) ...[
            const SizedBox(height: 2),
            MarketChangeLine(quote: quotes[s], sideLabel: label(s), showSide: sides.length == 1 && sides.first != 'retail' && sides.first != 'reference'),
          ],
        ],
      ),
    );

    return LayoutBuilder(
      builder: (context, c) {
        const gap = 14.0;
        var fits = sides.length <= 1;
        if (!fits) {
          // Đo độ rộng thật của số giá / nhãn ở cỡ chữ người dùng chọn
          final tp = TextPainter(textDirection: TextDirection.ltr, textScaler: scaler, maxLines: 1);
          var need = 0.0;
          for (final s in sides) {
            tp.text = TextSpan(text: priceText(s), style: quotes[s] == null ? missingStyle : priceStyle);
            tp.layout();
            need = math.max(need, tp.width);
            tp.text = TextSpan(text: label(s), style: labelStyle);
            tp.layout();
            need = math.max(need, tp.width);
          }
          tp.dispose();
          fits = need <= (c.maxWidth - gap) / 2;
        }
        if (fits && sides.length > 1) {
          // Hai ô một hàng (3 loại giá → hàng thứ hai một ô, vẫn cùng cột)
          return Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              for (var i = 0; i < sides.length; i += 2) ...[
                if (i > 0) const SizedBox(height: 12),
                Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Expanded(child: cell(sides[i])),
                    const SizedBox(width: gap),
                    Expanded(child: i + 1 < sides.length ? cell(sides[i + 1]) : const SizedBox.shrink()),
                  ],
                ),
              ],
            ],
          );
        }
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            for (final (i, s) in sides.indexed) ...[if (i > 0) const SizedBox(height: 10), cell(s)],
          ],
        );
      },
    );
  }
}

/// Khối "Sắp áp dụng": giá đã công bố nhưng chưa tới giờ hiệu lực — tách riêng, không thay giá hiện hành.
class MarketUpcomingNote extends StatelessWidget {
  const MarketUpcomingNote({super.key, required this.quote, required this.inst, this.detail = false});
  final MarketQuote quote;
  final MarketInstrument inst;
  final bool detail;

  @override
  Widget build(BuildContext context) {
    final when = quote.effectiveAt == null ? 'chưa rõ giờ áp dụng' : 'từ ${Fmt.dateTime(quote.effectiveAt!)}';
    return Container(
      margin: const EdgeInsets.only(top: 10),
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
      decoration: BoxDecoration(color: AppColors.warning.withValues(alpha: 0.12), borderRadius: BorderRadius.circular(12)),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Padding(
            padding: EdgeInsets.only(top: 1),
            child: Icon(Icons.schedule_rounded, size: 17, color: AppColors.warning),
          ),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              detail
                  ? 'Sắp áp dụng (${marketSideLabel(quote.side).toLowerCase()}): ${marketPrice(quote.value)} ${marketUnitText(inst)} $when. Giá hiện hành giữ nguyên tới lúc đó.'
                  : 'Sắp áp dụng: ${marketPrice(quote.value)} · $when',
              style: const TextStyle(fontSize: 12.5, fontWeight: FontWeight.w600),
            ),
          ),
        ],
      ),
    );
  }
}

/// Thẻ một mã giá trong danh sách: tên đầy đủ (tối đa 2 dòng) + nguồn/vùng/đơn vị, rồi các mức giá lớn, biến động đúng loại giá.
class MarketPriceCard extends StatelessWidget {
  const MarketPriceCard({super.key, required this.inst, required this.quotes, this.upcoming = const {}, required this.onTap});
  final MarketInstrument inst;
  final Map<String, MarketQuote> quotes;
  final Map<String, MarketQuote> upcoming;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final cross = quotes.values.any((q) => q.cross);
    final sides = marketCardSides(inst, quotes);
    final more = cross ? 0 : inst.sides.where((s) => !sides.contains(s)).length;
    final stale = quotes.values.any((q) => q.stale);
    final meta = [
      inst.sourceName,
      if (inst.region != null) marketRegionText(inst),
      if (inst.kind != MarketKinds.fx) marketUnitText(inst),
      if (!inst.active) 'ngừng niêm yết',
    ].join(' · ');
    return Semantics(
      button: true,
      label: '${inst.kind == MarketKinds.fx ? '${inst.code} ' : ''}${inst.name}, $meta',
      child: AppCard(
        onTap: onTap,
        padding: const EdgeInsets.fromLTRB(14, 14, 10, 14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                MarketCodeBadge(inst.code, kind: inst.kind),
                const SizedBox(width: 12),
                Expanded(
                  child: ExcludeSemantics(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          inst.name,
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 15),
                        ),
                        const SizedBox(height: 2),
                        Text(meta, style: TextStyle(fontSize: 12, color: scheme.onSurfaceVariant)),
                        if (stale)
                          const Padding(
                            padding: EdgeInsets.only(top: 2),
                            child: Text(
                              'Dữ liệu cũ, nguồn chưa cập nhật lại',
                              style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.w600, color: AppColors.warning),
                            ),
                          ),
                      ],
                    ),
                  ),
                ),
                Icon(Icons.chevron_right_rounded, color: scheme.onSurfaceVariant),
              ],
            ),
            const SizedBox(height: 12),
            Padding(
              padding: const EdgeInsets.only(right: 4),
              child: MarketPriceGrid(sides: sides, quotes: quotes, cross: cross),
            ),
            if (upcoming.values.firstOrNull case final u?) MarketUpcomingNote(quote: u, inst: inst),
            if (more > 0)
              Padding(
                padding: const EdgeInsets.only(top: 8),
                child: Text(
                  'Xem đầy đủ: còn ${inst.sides.where((s) => !sides.contains(s)).map((s) => marketSideLabel(s).toLowerCase()).join(', ')}',
                  style: TextStyle(fontSize: 11.5, color: scheme.primary, fontWeight: FontWeight.w600),
                ),
              ),
          ],
        ),
      ),
    );
  }
}

/// Khung chờ lần tải đầu: hình thẻ giá (không dùng chuỗi gạch làm số giả).
class MarketCardSkeleton extends StatelessWidget {
  const MarketCardSkeleton({super.key});

  @override
  Widget build(BuildContext context) {
    final base = Theme.of(context).colorScheme.surfaceContainerHighest;
    Widget bar(double w, double h) => Container(
      width: w,
      height: h,
      decoration: BoxDecoration(color: base, borderRadius: BorderRadius.circular(8)),
    );
    return AppCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              bar(44, 40),
              const SizedBox(width: 12),
              Expanded(
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [bar(160, 14), const SizedBox(height: 6), bar(110, 11)]),
              ),
            ],
          ),
          const SizedBox(height: 14),
          Row(
            children: [
              Expanded(
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [bar(60, 11), const SizedBox(height: 6), bar(120, 20)]),
              ),
              Expanded(
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [bar(60, 11), const SizedBox(height: 6), bar(120, 20)]),
              ),
            ],
          ),
        ],
      ),
    );
  }
}
