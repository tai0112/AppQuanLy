import 'package:flutter/material.dart';

import '../data/widget_actions.dart';
import '../data/widget_config.dart';
import '../data/widget_icons.dart';
import '../data/widget_layout.dart';

/// Chế độ của bản xem trước: Chỉnh sửa (chạm vùng → cuộn tới tuỳ chọn) / Thử chạm (tô vùng, báo đích, KHÔNG điều hướng).
enum WidgetPreviewMode { edit, tryTap }

/// Bản xem trước widget màn hình chính — phát triển từ `_WidgetPreviewCard` cũ: cùng 5 ảnh nền, crop, lớp phủ, màu nhấn,
/// thẻ kính thu/chi; nay vẽ từ [resolveWidgetLayout] (cùng quy tắc với SwiftUI) gồm vùng chính + cụm tiền + hàng nút.
/// Không gọi mạng, không ghi App Group, không mở camera / điều hướng.
class WidgetPreviewCard extends StatelessWidget {
  const WidgetPreviewCard({
    super.key,
    required this.profile,
    required this.size,
    required this.data,
    this.mode = WidgetPreviewMode.edit,
    this.onRegionTap,
    this.highlight,
    this.scale = 1,
    this.dark,
  });

  final WidgetProfile profile;
  final WidgetSize size;
  final WidgetData data;
  final WidgetPreviewMode mode;

  /// Chạm một vùng: (mã vùng, đích). null = chỉ xem.
  final void Function(String region, ResolvedTap tap)? onRegionTap;

  /// Vùng đang được tô (Thử chạm / vừa chọn).
  final String? highlight;
  final double scale;

  /// Xem thử nền Sáng / Tối của chế độ Tự động (null = theo giao diện app).
  final bool? dark;

  static Size sizeOf(WidgetSize s) => switch (s) {
    WidgetSize.small => const Size(160, 160),
    WidgetSize.medium => const Size(330, 160),
    WidgetSize.large => const Size(330, 345),
  };

  @override
  Widget build(BuildContext context) {
    final isDark = dark ?? Theme.of(context).brightness == Brightness.dark;
    final layout = resolveWidgetLayout(profile, size, data: data, isDark: isDark);
    final th = layout.theme;
    final dim = sizeOf(size);
    final fg = Color(th.fgHex);
    final pal = _Palette.of(th, accent: layout.style.accent);
    final style = layout.style;
    final pad = (size == WidgetSize.medium ? 12.0 : 14.0) + style.density.extraPadding;

    // Cỡ chữ: nhân toàn bộ chữ của widget (Swift: fs * cỡ gốc + dynamicTypeSize) — "Vừa" giữ nguyên giao diện.
    Widget body = MediaQuery.withClampedTextScaling(
      minScaleFactor: style.font.factor,
      maxScaleFactor: style.font.factor,
      child: _Body(layout: layout, profile: profile, data: data, pal: pal, region: _region),
    );
    return Center(
      child: Semantics(
        label: 'Xem trước widget ${layout.kind.title} cỡ ${size.title}',
        container: true,
        child: SizedBox(
          width: dim.width * scale,
          height: dim.height * scale,
          child: FittedBox(
            child: AnimatedContainer(
              key: ValueKey(size), // không nội suy kích thước giữa các cỡ (tránh tràn chữ trong lúc chuyển)
              duration: const Duration(milliseconds: 220),
              width: dim.width,
              height: dim.height,
              clipBehavior: Clip.antiAlias,
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(24),
                gradient: LinearGradient(begin: Alignment.topLeft, end: Alignment.bottomRight, colors: [Color(th.bgHex), Color(th.bg2Hex)]),
                boxShadow: [BoxShadow(color: Colors.black.withValues(alpha: 0.14), blurRadius: 16, offset: const Offset(0, 6))],
              ),
              // Phần nền bọc ngoài cùng: chạm chỗ không có vùng riêng → đích chung (cỡ nhỏ: đích DUY NHẤT).
              // Vùng con (thẻ tiền, nút) nằm sâu hơn nên thắng khi chạm trúng.
              child: _region(
                'background',
                layout.background,
                Stack(
                  fit: StackFit.expand,
                  children: [
                    _art(th, layout),
                    Padding(
                      padding: EdgeInsets.all(pad),
                      child: DefaultTextStyle.merge(
                        style: TextStyle(color: fg, fontSize: 12, height: 1.2),
                        child: body,
                      ),
                    ),
                  ],
                ),
                fill: true,
              ),
            ),
          ),
        ),
      ),
    );
  }

  /// Vùng chạm: Thử chạm tô viền; cỡ nhỏ mọi phần trỏ về cùng một đích (chỉ vùng nền nhận chạm).
  Widget _region(String id, ResolvedTap tap, Widget child, {bool fill = false}) {
    if (size == WidgetSize.small && id != 'background') return child;
    final cb = onRegionTap;
    final on = highlight == id;
    final outline = mode == WidgetPreviewMode.tryTap && id != 'background';
    return Semantics(
      button: cb != null,
      label: cb == null ? null : '${tap.action.a11y} (vùng $id)',
      child: GestureDetector(
        key: ValueKey('wp-$id'),
        behavior: HitTestBehavior.opaque,
        onTap: cb == null ? null : () => cb(id, tap),
        child: DecoratedBox(
          position: DecorationPosition.foreground,
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(fill ? 24 : 10),
            border: on ? Border.all(color: const Color(0xffffc857), width: 2) : (outline ? Border.all(color: const Color(0x99ffc857), width: 1) : null),
            color: on ? const Color(0x22ffc857) : null,
          ),
          child: child,
        ),
      ),
    );
  }

  Widget _art(WidgetThemeId theme, ResolvedWidgetLayout layout) {
    final path = 'assets/widget_art/${theme.id}.jpg';
    final dark = theme == WidgetThemeId.midnight || theme == WidgetThemeId.nightCat;
    final cat = theme == WidgetThemeId.nightCat;
    return Stack(
      fit: StackFit.expand,
      children: [
        Image.asset(path, fit: BoxFit.cover, alignment: size == WidgetSize.medium ? Alignment.topCenter : Alignment.center),
        if (size == WidgetSize.medium)
          ShaderMask(
            blendMode: BlendMode.dstIn,
            shaderCallback: (bounds) =>
                (cat
                        ? const LinearGradient(colors: [Colors.transparent, Colors.black], stops: [0.5, 0.68])
                        : const LinearGradient(
                            begin: Alignment.topCenter,
                            end: Alignment.bottomCenter,
                            colors: [Colors.transparent, Colors.black38, Colors.black],
                            stops: [0.30, 0.60, 0.86],
                          ))
                    .createShader(bounds),
            child: Image.asset(path, fit: cat ? BoxFit.contain : BoxFit.cover, alignment: Alignment.bottomRight),
          ),
        // Độ phủ nền: mặc định Tổng hợp 0, loại khác 32% (như trước); chỉnh trong Giao diện, giới hạn 0–60% để chữ luôn đọc được.
        if (layout.style.overlayFor(layout.kind) > 0)
          ColoredBox(color: (dark ? Colors.black : Colors.white).withValues(alpha: layout.style.overlayFor(layout.kind))),
        if (theme == WidgetThemeId.sakura)
          const DecoratedBox(
            decoration: BoxDecoration(
              gradient: LinearGradient(begin: Alignment.topCenter, end: Alignment.center, colors: [Color(0x9EFDE8EE), Colors.transparent]),
            ),
          ),
      ],
    );
  }
}

class _Palette {
  const _Palette(this.fg, this.muted, this.accent, this.tint, this.base, this.mint, this.peach, this.dark);
  final Color fg, muted, accent, tint, base, mint, peach;
  final bool dark;

  static _Palette of(WidgetThemeId th, {WidgetAccent? accent}) {
    final fg = Color(th.fgHex);
    final dark = th == WidgetThemeId.midnight || th == WidgetThemeId.nightCat;
    final themeAccent = switch (th) {
      WidgetThemeId.morning => const Color(0xff96401a),
      WidgetThemeId.minimal => const Color(0xff146e42),
      WidgetThemeId.sakura => const Color(0xffa31f52),
      _ => Color(th.accentHex),
    };
    return _Palette(
      fg,
      fg.withValues(alpha: 0.72),
      accent == null ? themeAccent : Color(accent.hexFor(darkTheme: dark)),
      Colors.white.withValues(alpha: dark ? 0.13 : 0.56),
      dark ? const Color(0xd10a1930) : const Color(0xd9ffffff),
      dark ? const Color(0xff61fae8) : const Color(0xff035452),
      dark ? const Color(0xffffcf91) : const Color(0xff8f3314),
      dark,
    );
  }
}

typedef _RegionFn = Widget Function(String id, ResolvedTap tap, Widget child, {bool fill});

class _Body extends StatelessWidget {
  const _Body({required this.layout, required this.profile, required this.data, required this.pal, required this.region});
  final ResolvedWidgetLayout layout;
  final WidgetProfile profile;
  final WidgetData data;
  final _Palette pal;
  final _RegionFn region;

  bool get small => layout.size == WidgetSize.small;
  bool get large => layout.size == WidgetSize.large;

  /// Mật độ: hệ số khoảng cách giữa các khối (Swift `dn`).
  double get dn => layout.style.density.spacing;

  Widget _fit(String value, double font, Color color, {FontWeight weight = FontWeight.w800}) => FittedBox(
    fit: BoxFit.scaleDown,
    alignment: Alignment.centerLeft,
    child: Text(
      value,
      maxLines: 1,
      style: TextStyle(fontSize: font, fontWeight: weight, color: color),
    ),
  );

  @override
  Widget build(BuildContext context) {
    if (small) return _small();
    if (layout.customOrder) return _ordered();
    final main = _main();
    final bundle = _bundle();
    // Vùng chính co lại (cắt gọn) trước; cụm tiền và nút luôn đủ chỗ.
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Expanded(
          child: ClipRect(
            child: OverflowBox(alignment: Alignment.topLeft, minHeight: 0, maxHeight: double.infinity, child: main),
          ),
        ),
        if (bundle != null) ...[SizedBox(height: (large ? 8 : 4) * dn), bundle],
      ],
    );
  }

  // ───────── Cỡ nhỏ: một chỉ số + một đích chung ─────────
  Widget _small() {
    final metric = layout.balance ?? layout.cards.firstOrNull;
    // Thao tác nhanh cỡ nhỏ: iPhone vẽ một biểu tượng lớn, cả thẻ là nút (khớp quickActionsView của Swift).
    if (layout.kind == WidgetKind.quickActions && metric == null) {
      final tap = layout.background;
      return Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(widgetButtonIcon(tap.actionId, layout.config.buttonIcon(tap.actionId)), size: 44, color: pal.accent),
            const SizedBox(height: 6),
            Text(
              tap.action.label,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(fontWeight: FontWeight.w700),
            ),
          ],
        ),
      );
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          layout.headline,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: TextStyle(fontWeight: FontWeight.w800, fontSize: 13, color: pal.fg),
        ),
        if (layout.lunar != null) _lunarLine(10.5),
        if (layout.mainPlaceholder != null)
          Text(layout.mainPlaceholder!, maxLines: 2, style: TextStyle(fontSize: 10.5, color: pal.muted))
        else if (layout.kind == WidgetKind.overview && profile.showLoveOnOverview && data.loveDays != null) ...[
          const SizedBox(height: 6),
          _love(),
        ],
        const Spacer(),
        if (metric != null) ...[
          Text(metric.label, maxLines: 1, style: TextStyle(fontSize: 11, color: pal.muted)),
          Semantics(label: metric.a11y, excludeSemantics: true, child: _fit(metric.value, 20, metric.slot == WidgetSlot.income ? pal.accent : pal.fg)),
        ],
        if (layout.config.showQuickActions || layout.kind == WidgetKind.quickActions) ...[const SizedBox(height: 6), _pill(layout.background)],
      ],
    );
  }

  /// Dòng âm lịch riêng: thu nhỏ chữ khi hẹp (như minimumScaleFactor bên Swift) — không cắt ngày thành "Mùn…".
  Widget _lunarLine(double font) => FittedBox(
    key: const Key('wp-lunar'),
    fit: BoxFit.scaleDown,
    alignment: Alignment.centerLeft,
    child: Text(
      layout.lunar!,
      maxLines: 1,
      style: TextStyle(fontSize: font, fontWeight: FontWeight.w600, color: pal.muted),
    ),
  );

  /// Một dòng nối âm lịch gọn (cỡ vừa): thu nhỏ khi hẹp thay vì cắt.
  Widget _scaleLine(String text, {TextStyle? style}) => FittedBox(
    fit: BoxFit.scaleDown,
    alignment: Alignment.centerLeft,
    child: Text(text, maxLines: 1, style: style),
  );

  Widget _pill(ResolvedTap tap) => Container(
    padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 5),
    decoration: BoxDecoration(color: pal.tint, borderRadius: BorderRadius.circular(20)),
    child: Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Icon(widgetButtonIcon(tap.actionId, layout.config.buttonIcon(tap.actionId)), size: 14, color: pal.accent),
        const SizedBox(width: 5),
        Flexible(
          child: Text(
            tap.action.label,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: const TextStyle(fontWeight: FontWeight.w700),
          ),
        ),
      ],
    ),
  );

  Widget _love() => Container(
    padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 4),
    decoration: BoxDecoration(color: pal.tint, borderRadius: BorderRadius.circular(20)),
    child: Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        const Icon(Icons.favorite, size: 14, color: Color(0xffff6088)),
        const SizedBox(width: 5),
        Flexible(
          child: Text(
            '${data.loveDays} ngày',
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: const TextStyle(fontWeight: FontWeight.bold),
          ),
        ),
      ],
    ),
  );

  // ───────── Vùng chính ─────────
  /// Vùng con có đích RIÊNG đã gán (ngày / thời tiết / ngày yêu / lịch hẹn). Chưa gán → thuộc vùng chính, bố cục giữ nguyên;
  /// khớp Swift: chỉ tách Link khi có gán riêng.
  bool _own(WidgetSlot s) => layout.config.tapActionBySlot.containsKey(s.id) && layout.subTaps.containsKey(s);

  Widget _sub(WidgetSlot slot, Widget child) => _own(slot) ? region(slot.id, layout.subTaps[slot]!, child, fill: false) : child;

  Widget _main() {
    final head = large ? 17.0 : (layout.compactMain ? 13.0 : 15.0);
    final children = <Widget>[];
    if (layout.kind == WidgetKind.overview && !layout.compactMain) {
      // Mẫu C: số ngày lớn + thứ/tháng + huy hiệu
      final n = data.now;
      final dateBlock = <Widget>[
        Text(
          '${n.day}',
          style: TextStyle(fontSize: large ? 40 : 28, fontWeight: FontWeight.w800, color: pal.fg, height: 1),
        ),
        Container(width: 1, height: large ? 32 : 22, margin: const EdgeInsets.symmetric(horizontal: 7), color: pal.fg.withValues(alpha: 0.35)),
        Flexible(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(layout.headline.split(' · ').first, style: const TextStyle(fontWeight: FontWeight.w800)),
              // Vừa: âm lịch cùng dòng tháng; lớn: dòng riêng (khớp overviewHeader bên Swift)
              if (!large && layout.lunarShort != null) _scaleLine('Tháng ${n.month} · ${layout.lunarShort}') else Text('Tháng ${n.month}'),
              if (large && layout.lunar != null) _lunarLine(12),
            ],
          ),
        ),
      ];
      children.add(
        Row(
          children: [
            if (_own(WidgetSlot.date))
              Flexible(
                flex: 2,
                child: _sub(WidgetSlot.date, Row(mainAxisSize: MainAxisSize.min, children: dateBlock)),
              )
            else
              ...dateBlock,
            const Spacer(),
            Flexible(child: _badgeRow()),
          ],
        ),
      );
    } else {
      final dated = layout.kind == WidgetKind.overview || layout.kind == WidgetKind.schedule;
      final title = layout.compactMain && layout.lunarShort != null
          ? _scaleLine(
              '${layout.headline} · ${layout.lunarShort}',
              style: TextStyle(fontSize: head, fontWeight: FontWeight.w800, color: pal.fg),
            )
          : Text(
              layout.headline,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(fontSize: head, fontWeight: FontWeight.w800, color: pal.fg),
            );
      children.add(
        Row(
          children: [
            // Cỡ vừa chật: âm lịch gọn nối cùng dòng ngày (khớp Swift); còn lại là dòng riêng bên dưới.
            Expanded(child: dated ? _sub(WidgetSlot.date, title) : title),
            if (layout.kind == WidgetKind.overview) Flexible(child: _badgeRow()),
          ],
        ),
      );
    }
    if (layout.lunar != null && !layout.compactMain && layout.kind != WidgetKind.overview) children.add(_sub(WidgetSlot.date, _lunarLine(large ? 12 : 11)));
    if (layout.mainPlaceholder != null) {
      children.add(Text(layout.mainPlaceholder!, maxLines: 2, style: TextStyle(fontSize: 11, color: pal.muted)));
    } else {
      if (layout.detail != null) {
        children.add(
          Text(
            layout.detail!,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(color: pal.muted),
          ),
        );
      }
      if (layout.agenda.isNotEmpty) {
        final lines = <Widget>[
          if (large && layout.kind == WidgetKind.overview)
            Text(
              'LỊCH HÔM NAY',
              style: TextStyle(fontSize: 10, letterSpacing: 1.4, fontWeight: FontWeight.w800, color: pal.mint),
            ),
          for (var i = 0; i < layout.agenda.length; i++)
            Row(
              children: [
                Container(width: 3, height: 12, margin: const EdgeInsets.only(right: 6), color: i.isEven ? pal.mint : pal.peach),
                Expanded(
                  child: Text(
                    layout.agenda[i],
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(fontSize: large ? 13 : 12),
                  ),
                ),
              ],
            ),
        ];
        children.add(_sub(WidgetSlot.agenda, Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: lines)));
      }
      for (final e in layout.extras) {
        children.add(
          Text(
            e,
            key: const Key('wp-extra'),
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.w600, color: pal.accent),
          ),
        );
      }
      if (layout.kind == WidgetKind.finance) children.addAll(_financeMain());
      if (layout.showChart) children.add(_chart());
      if (layout.kind == WidgetKind.jars && layout.showProgress && !layout.compactMain && data.jars.isNotEmpty) {
        final j = data.jars.where((x) => x.id == profile.jarId).firstOrNull ?? data.jars.first;
        children.add(
          Padding(
            padding: const EdgeInsets.only(top: 6),
            child: ClipRRect(
              borderRadius: BorderRadius.circular(6),
              child: LinearProgressIndicator(value: j.pct / 100, minHeight: 7, color: pal.accent, backgroundColor: pal.fg.withValues(alpha: 0.16)),
            ),
          ),
        );
      }
      if (layout.kind == WidgetKind.quickActions && layout.buttons.isEmpty && !layout.hasMoney) {
        children.add(Text('Bật hàng nút trong mục Thao tác nhanh', style: TextStyle(fontSize: 11, color: pal.muted)));
      }
    }
    final content = Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: children);
    final quickFill = layout.kind == WidgetKind.quickActions && !layout.hasMoney && layout.buttons.isNotEmpty;
    if (quickFill) return const SizedBox.shrink(); // Thao tác nhanh: lưới nút lấp khung (vẽ ở _bundle)
    final main = region('main', layout.mainTap, content, fill: false);
    if (!layout.builtInButtons) return main;
    // Nút có sẵn của mẫu chuyên biệt (chỉ khi hàng nút tắt — không vẽ hai lần); tách khỏi vùng chính như Swift (không lồng Link).
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        main,
        const SizedBox(height: 6),
        Row(
          children: [
            for (final b in layout.builtIns)
              Expanded(
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 3),
                  child: region(
                    'builtin-${b.actionId}',
                    b,
                    Container(
                      padding: const EdgeInsets.symmetric(vertical: 5),
                      alignment: Alignment.center,
                      decoration: BoxDecoration(color: pal.accent.withValues(alpha: 0.22), borderRadius: BorderRadius.circular(20)),
                      child: Text(switch (b.actionId) {
                        'income' => '+ Thu',
                        'expense' => '− Chi',
                        'compose' => '✎ Soạn bài',
                        _ => '+ Nạp tiền',
                      }, style: const TextStyle(fontWeight: FontWeight.w700)),
                    ),
                    fill: false,
                  ),
                ),
              ),
          ],
        ),
      ],
    );
  }

  /// Biểu đồ chi 7 ngày (Tài chính lớn) — dữ liệu minh hoạ cố định trong preview, Swift vẽ từ `finance.daily7`.
  Widget _chart() {
    const bars = [0.35, 0.6, 0.2, 0.8, 0.45, 1.0, 0.3];
    return Padding(
      key: const Key('wp-chart'),
      padding: const EdgeInsets.only(top: 6),
      child: SizedBox(
        height: 40,
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.end,
          children: [
            for (final v in bars)
              Expanded(
                child: Container(
                  height: 40 * v,
                  margin: const EdgeInsets.symmetric(horizontal: 3),
                  decoration: BoxDecoration(color: pal.accent, borderRadius: BorderRadius.circular(3)),
                ),
              ),
          ],
        ),
      ),
    );
  }

  Widget _badgeRow() => FittedBox(
    fit: BoxFit.scaleDown,
    alignment: Alignment.centerRight,
    child: Row(mainAxisSize: MainAxisSize.min, children: _badges()),
  );

  List<Widget> _badges() => [
    if (profile.showWeatherOnOverview && data.weatherTemp != null) ...[
      _sub(
        WidgetSlot.weather,
        Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(Icons.cloud_rounded, size: 13, color: pal.fg),
            const SizedBox(width: 3),
            Text(data.weatherTemp!, style: const TextStyle(fontWeight: FontWeight.w700)),
          ],
        ),
      ),
      const SizedBox(width: 6),
    ],
    if (profile.showLoveOnOverview && data.loveDays != null)
      _sub(
        WidgetSlot.love,
        Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Icon(Icons.favorite, size: 13, color: Color(0xffff5a82)),
            const SizedBox(width: 3),
            Text('${data.loveDays} ngày', style: const TextStyle(fontWeight: FontWeight.w700)),
          ],
        ),
      ),
  ];

  /// Tài chính: tiền LÀ nội dung chính (dùng lại thẻ có sẵn, không vẽ thêm cụm tiền).
  List<Widget> _financeMain() {
    final out = <Widget>[];
    final b = layout.balance;
    if (b != null) {
      out.add(
        region(
          'balance',
          b.tap,
          Semantics(
            label: b.a11y,
            excludeSemantics: true,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text('Số dư', style: TextStyle(fontSize: 11, color: pal.muted)),
                _fit(b.value, large ? 22 : 18, pal.fg),
              ],
            ),
          ),
          fill: false,
        ),
      );
    }
    if (layout.cards.isNotEmpty) {
      out.add(
        Row(
          children: [
            for (final c in layout.cards.reversed) // Thu trước Chi như mẫu Tài chính cũ
              Expanded(
                child: region(
                  c.slot.id,
                  c.tap,
                  Semantics(
                    label: c.a11y,
                    excludeSemantics: true,
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(c.slot == WidgetSlot.income ? 'Thu' : 'Chi', style: TextStyle(fontSize: 11, color: pal.muted)),
                        _fit(c.value, 13, c.slot == WidgetSlot.income ? pal.accent : Colors.redAccent),
                      ],
                    ),
                  ),
                  fill: false,
                ),
              ),
          ],
        ),
      );
    }
    return out;
  }

  // ───────── Tổng hợp theo thứ tự nhóm tuỳ chỉnh (khớp Swift overviewOrderedView) ─────────
  Widget _ordered() {
    final blocks = widgetOverviewBlocks(layout.sections);
    final spacerAt = widgetOverviewSpacerAt(blocks);
    final gap = (large ? 8.0 : 4.0) * dn;
    Widget? build(({String id, List<String> badges}) b) => switch (b.id) {
      OverviewSection.date => _orderedHeader(b.badges),
      OverviewSection.weather || OverviewSection.love => _badgeLine(b.id),
      OverviewSection.agenda => layout.agenda.isEmpty || layout.mainPlaceholder != null ? null : _agenda(),
      OverviewSection.money => layout.hasMoney ? _money() : null,
      _ => layout.buttons.isEmpty ? null : _dock(fillTiles: false),
    };
    List<Widget> column(Iterable<({String id, List<String> badges})> list) {
      final out = <Widget>[];
      for (final b in list) {
        final w = build(b);
        if (w == null) continue;
        if (out.isNotEmpty) out.add(SizedBox(height: gap));
        out.add(w);
      }
      return out;
    }

    final top = column(blocks.take(spacerAt));
    final bottom = column(blocks.skip(spacerAt));
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Expanded(
          child: ClipRect(
            child: OverflowBox(
              alignment: Alignment.topLeft,
              minHeight: 0,
              maxHeight: double.infinity,
              // Phần trên là vùng chính (một vùng chạm); tiền / nút lẫn trong đó có vùng riêng nằm sâu hơn nên thắng khi chạm.
              child: region(
                'main',
                layout.mainTap,
                Column(crossAxisAlignment: CrossAxisAlignment.stretch, mainAxisSize: MainAxisSize.min, children: top),
                fill: false,
              ),
            ),
          ),
        ),
        if (bottom.isNotEmpty) ...[
          SizedBox(height: gap),
          Column(crossAxisAlignment: CrossAxisAlignment.stretch, mainAxisSize: MainAxisSize.min, children: bottom),
        ],
      ],
    );
  }

  /// Dòng ngày (dương + âm) kèm huy hiệu đứng ngay sau nó, theo thứ tự đã chọn.
  Widget _orderedHeader(List<String> badges) {
    final n = data.now;
    final head = large ? 17.0 : 13.0;
    final shown = [for (final id in badges) ?_badge(id)];
    final title = layout.compactMain
        ? _scaleLine(
            layout.lunarShort != null ? '${layout.headline} · ${layout.lunarShort}' : layout.headline,
            style: TextStyle(fontSize: head, fontWeight: FontWeight.w800, color: pal.fg),
          )
        : Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                '${n.day}',
                style: TextStyle(fontSize: large ? 40 : 28, fontWeight: FontWeight.w800, color: pal.fg, height: 1),
              ),
              Container(width: 1, height: large ? 32 : 22, margin: const EdgeInsets.symmetric(horizontal: 7), color: pal.fg.withValues(alpha: 0.35)),
              Flexible(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(layout.headline.split(' · ').first, style: const TextStyle(fontWeight: FontWeight.w800)),
                    if (!large && layout.lunarShort != null) _scaleLine('Tháng ${n.month} · ${layout.lunarShort}') else Text('Tháng ${n.month}'),
                    if (large && layout.lunar != null) _lunarLine(12),
                  ],
                ),
              ),
            ],
          );
    return Row(
      children: [
        Flexible(flex: 2, child: _sub(WidgetSlot.date, title)),
        const Spacer(),
        if (shown.isNotEmpty)
          Flexible(
            child: FittedBox(
              fit: BoxFit.scaleDown,
              alignment: Alignment.centerRight,
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  for (var i = 0; i < shown.length; i++) ...[if (i > 0) const SizedBox(width: 6), shown[i]],
                ],
              ),
            ),
          ),
      ],
    );
  }

  /// Huy hiệu thời tiết / ngày yêu (null khi tắt / thiếu dữ liệu — không vẽ ô trống).
  Widget? _badge(String id) {
    if (id == OverviewSection.weather) {
      if (!profile.showWeatherOnOverview || data.weatherTemp == null) return null;
      return _sub(
        WidgetSlot.weather,
        Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(Icons.cloud_rounded, size: 13, color: pal.fg),
            const SizedBox(width: 3),
            Text(data.weatherTemp!, style: const TextStyle(fontWeight: FontWeight.w700)),
          ],
        ),
      );
    }
    if (!profile.showLoveOnOverview || data.loveDays == null) return null;
    return _sub(
      WidgetSlot.love,
      Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          const Icon(Icons.favorite, size: 13, color: Color(0xffff5a82)),
          const SizedBox(width: 3),
          Text('${data.loveDays} ngày', style: const TextStyle(fontWeight: FontWeight.w700)),
        ],
      ),
    );
  }

  /// Thời tiết / ngày yêu đứng riêng một dòng (không ngay sau dòng ngày).
  Widget? _badgeLine(String id) {
    final b = _badge(id);
    if (b == null) return null;
    return Align(
      alignment: Alignment.centerLeft,
      child: Container(
        key: Key('wp-line-$id'),
        padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 3),
        decoration: BoxDecoration(color: pal.tint, borderRadius: BorderRadius.circular(20)),
        child: b,
      ),
    );
  }

  Widget _agenda() => _sub(
    WidgetSlot.agenda,
    Column(
      key: const Key('wp-agenda'),
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        if (large)
          Text(
            'LỊCH HÔM NAY',
            style: TextStyle(fontSize: 10, letterSpacing: 1.4, fontWeight: FontWeight.w800, color: pal.mint),
          ),
        for (var i = 0; i < layout.agenda.length; i++)
          Row(
            children: [
              Container(width: 3, height: 12, margin: const EdgeInsets.only(right: 6), color: i.isEven ? pal.mint : pal.peach),
              Expanded(
                child: Text(
                  layout.agenda[i],
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(fontSize: large ? 13 : 12),
                ),
              ),
            ],
          ),
      ],
    ),
  );

  // ───────── Cụm tiền + hàng nút ─────────
  Widget? _bundle() {
    final money = layout.hasMoney && !layout.moneyInMain ? _money() : null;
    final quickFill = layout.kind == WidgetKind.quickActions && !layout.hasMoney && layout.buttons.isNotEmpty;
    final dock = layout.buttons.isEmpty ? null : _dock(fillTiles: quickFill);
    if (money == null && dock == null) return null;
    final parts = layout.buttonsAbove ? [?dock, ?money] : [?money, ?dock];
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        for (var i = 0; i < parts.length; i++) ...[if (i > 0) SizedBox(height: (large ? 8 : 4) * dn), parts[i]],
      ],
    );
  }

  Widget _money() {
    final rows = <Widget>[];
    final b = layout.balance;
    if (b != null) {
      rows.add(
        region(
          'balance',
          b.tap,
          Semantics(
            label: b.a11y,
            excludeSemantics: true,
            child: Container(
              padding: EdgeInsets.symmetric(horizontal: large ? 11 : 9, vertical: large ? 6 : 3),
              decoration: BoxDecoration(
                color: pal.base,
                borderRadius: BorderRadius.circular(large ? 13 : 10),
                border: Border.all(color: Colors.white.withValues(alpha: 0.3), width: 0.8),
              ),
              child: Row(
                children: [
                  Text(
                    b.label,
                    style: TextStyle(fontSize: large ? 12.5 : 11, fontWeight: FontWeight.w600),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Align(alignment: Alignment.centerRight, child: _fit(b.value, large ? 17 : 14, pal.peach)),
                  ),
                ],
              ),
            ),
          ),
          fill: false,
        ),
      );
    }
    if (layout.cards.isNotEmpty) {
      if (rows.isNotEmpty) rows.add(SizedBox(height: (large ? 6 : 3) * dn));
      rows.add(
        Row(
          children: [
            for (var i = 0; i < layout.cards.length; i++) ...[
              if (i > 0) SizedBox(width: large ? 8 : 6),
              Expanded(child: region(layout.cards[i].slot.id, layout.cards[i].tap, _glass(layout.cards[i]), fill: false)),
            ],
          ],
        ),
      );
    }
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, mainAxisSize: MainAxisSize.min, children: rows);
  }

  /// Thẻ kính thu/chi của mẫu B (giữ nguyên kiểu).
  Widget _glass(ResolvedAmount a) {
    final income = a.slot == WidgetSlot.income;
    final tint = income ? const Color(0xff42f5d9) : const Color(0xffff8f6e);
    final compact = layout.compactMain || !large;
    return Semantics(
      label: a.a11y,
      excludeSemantics: true,
      child: Container(
        padding: EdgeInsets.symmetric(horizontal: large ? 11 : 8, vertical: large ? 9 : (compact ? 4 : 6)),
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(large ? 15 : 12),
          gradient: LinearGradient(
            begin: Alignment.topLeft,
            end: Alignment.bottomRight,
            colors: [Color.alphaBlend(tint.withValues(alpha: 0.31), pal.base), pal.base, Color.alphaBlend(tint.withValues(alpha: 0.13), pal.base)],
          ),
          border: Border.all(color: Colors.white.withValues(alpha: 0.45), width: 0.8),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: [
            Row(
              children: [
                Icon(income ? Icons.south_west : Icons.north_east, size: 12, color: pal.dark ? tint : pal.fg),
                const SizedBox(width: 4),
                Flexible(
                  child: Text(
                    a.label,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(fontSize: large ? 12.5 : 10.5),
                  ),
                ),
              ],
            ),
            _fit(a.value, large ? 19 : 16, pal.fg),
          ],
        ),
      ),
    );
  }

  Widget _dock({required bool fillTiles}) {
    final cols = layout.columns;
    final rows = <List<int>>[];
    for (var i = 0; i < layout.buttons.length; i += cols) {
      rows.add([for (var j = i; j < i + cols && j < layout.buttons.length; j++) j]);
    }
    final tall = fillTiles ? (large ? (rows.length == 1 || cols == 2 ? 120.0 : 64.0) : 100.0) : null;
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        for (var r = 0; r < rows.length; r++) ...[
          if (r > 0) SizedBox(height: (large ? 6 : 4) * dn),
          Row(
            children: [
              for (var k = 0; k < cols; k++) ...[
                if (k > 0) SizedBox(width: large ? 6 : 4),
                Expanded(child: k < rows[r].length ? _tile(rows[r][k], tall) : const SizedBox()),
              ],
            ],
          ),
        ],
      ],
    );
  }

  Widget _tile(int index, double? height) {
    final tap = layout.buttons[index];
    final a = tap.action;
    final label = layout.buttonLabel(index);
    return region(
      'button${index + 1}',
      tap,
      Container(
        height: height,
        padding: EdgeInsets.symmetric(vertical: large ? 6 : 4),
        decoration: BoxDecoration(
          color: pal.tint,
          borderRadius: BorderRadius.circular(large ? 12 : 10),
          border: Border.all(color: pal.fg.withValues(alpha: 0.14), width: 0.6),
        ),
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          mainAxisSize: MainAxisSize.min,
          children: [
            Semantics(
              label: a.a11y,
              child: Icon(
                widgetButtonIcon(a.id, layout.buttonIcon(index)),
                size: height != null ? 24 : (large ? 16 : 14) * (layout.showButtonLabels ? 1 : 1.4),
                color: pal.accent,
              ),
            ),
            if (layout.showButtonLabels) ...[
              const SizedBox(height: 2),
              FittedBox(
                fit: BoxFit.scaleDown,
                child: Text(
                  label,
                  maxLines: 1,
                  style: TextStyle(fontSize: large ? 11 : 9.5, fontWeight: FontWeight.w700),
                ),
              ),
            ],
          ],
        ),
      ),
      fill: false,
    );
  }
}

/// Biểu tượng Material tương ứng SF Symbol của Swift `WidgetActionCode.symbol`.
IconData widgetActionIcon(String id) => switch (id) {
  'expense' => Icons.remove_circle_rounded,
  'income' => Icons.add_circle_rounded,
  'camera' => Icons.photo_camera_rounded,
  'scan' => Icons.document_scanner_rounded,
  'quickVoice' => Icons.mic_rounded,
  'quickText' => Icons.keyboard_rounded,
  'transactions' => Icons.receipt_long_rounded,
  'stats' => Icons.pie_chart_rounded,
  'accounts' => Icons.credit_card_rounded,
  'budgets' => Icons.speed_rounded,
  'jars' || 'jarDetail' => Icons.savings_rounded,
  'jarDeposit' => Icons.move_to_inbox_rounded,
  'debts' => Icons.swap_horiz_rounded,
  'rental' => Icons.house_rounded,
  'event' => Icons.event_available_rounded,
  'schedule' => Icons.calendar_month_rounded,
  'important' => Icons.star_rounded,
  'love' => Icons.favorite_rounded,
  'weather' => Icons.wb_cloudy_rounded,
  'grocery' => Icons.shopping_cart_rounded,
  'reminders' => Icons.notifications_rounded,
  'chat' => Icons.forum_rounded,
  'notifications' => Icons.notifications_active_rounded,
  'feed' => Icons.newspaper_rounded,
  'compose' => Icons.edit_square,
  _ => Icons.home_rounded,
};

/// Biểu tượng nút: biểu tượng tuỳ chỉnh (WidgetIcons) nếu có, không thì biểu tượng mặc định của thao tác.
IconData widgetButtonIcon(String actionId, String? iconId) => WidgetIcons.byId(iconId)?.material ?? widgetActionIcon(actionId);

/// Mô tả đích cho "Thử chạm": nhãn trợ năng + URI chuẩn (không điều hướng).
String describeWidgetTap(ResolvedTap tap) {
  final a = WidgetActions.byId(tap.actionId)!;
  return '${a.a11y} · ${tap.uri}';
}
