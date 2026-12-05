import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../core/motion.dart';
import '../core/theme.dart';
import '../core/ui.dart';
import '../data/home_style.dart';
import '../data/local_store.dart';
import '../providers.dart';

/// Thông tin hiển thị của từng mẫu phong cách.
class HomePresetInfo {
  const HomePresetInfo(this.id, this.label, this.mood, this.icon);
  final String id, label, mood;
  final IconData icon;

  static const all = [
    HomePresetInfo(HomeStyle.classic, 'Classic', 'Giữ nguyên như cũ', Icons.history_rounded),
    HomePresetInfo(HomeStyle.minimal, 'Minimal', 'Gọn, ưu tiên dữ liệu', Icons.crop_square_rounded),
    HomePresetInfo(HomeStyle.aurora, 'Aurora', 'Hiện đại', Icons.auto_awesome_rounded),
    HomePresetInfo(HomeStyle.nature, 'Nature', 'Thư giãn', Icons.landscape_rounded),
    HomePresetInfo(HomeStyle.midnight, 'Midnight', 'Sang trọng', Icons.nightlight_round),
    HomePresetInfo(HomeStyle.sunset, 'Sunset', 'Ấm áp', Icons.wb_twilight_rounded),
    HomePresetInfo(HomeStyle.personal, 'Ảnh của bạn', 'Cá nhân hóa', Icons.add_photo_alternate_outlined),
  ];
}

Color seedOf(LocalStore store) => hexColor(store.all(E.appSettings).firstOrNull?['primaryColor'] as String?, AppColors.seeds.first);

final _darkThemes = <int, ThemeData>{};

/// Theme của riêng trang chủ: Midnight luôn tối (chỉ phần Home), các mẫu khác theo theme của app / hệ thống.
ThemeData homeThemeFor(BuildContext context, HomeStyle style, Color seed) {
  final theme = Theme.of(context);
  if (style.preset != HomeStyle.midnight || theme.brightness == Brightness.dark) return theme;
  return _darkThemes.putIfAbsent(seed.toARGB32(), () => buildTheme(Brightness.dark, seed));
}

// ---------------------------------------------------------------- Mẫu nền vẽ tĩnh

class PresetBlob {
  const PresetBlob(this.at, this.radius, this.color, this.alpha);
  final Alignment at;
  final double radius; // theo cạnh dài
  final Color color;
  final double alpha;
}

/// Màu & hình khối tĩnh của một mẫu (một biến thể sáng / tối). Không ảnh tải mạng, không chuyển động.
class PresetLook {
  const PresetLook(this.stops, {this.blobs = const [], this.hills = const [], this.stars = false});
  final List<Color> stops;
  final List<PresetBlob> blobs;
  final List<(Color, double)> hills;
  final bool stars;

  /// Mọi màu nền có thể nằm dưới chữ (để kiểm tra / tự tăng tương phản). Chấm sao 1–2px không tính.
  List<Color> get samples => [
    ...stops,
    for (final b in blobs)
      for (final s in stops) Color.lerp(s, b.color, b.alpha)!,
    ...() {
      final out = <Color>[];
      var c = stops.last;
      for (final (h, a) in hills) {
        c = Color.lerp(c, h, a)!;
        out.add(c);
      }
      return out;
    }(),
  ];
}

PresetLook? presetLook(String preset, bool dark) => switch (preset) {
  HomeStyle.minimal => dark ? const PresetLook([Color(0xFF111316), Color(0xFF16191D)]) : const PresetLook([Color(0xFFF7F8FA), Color(0xFFEDEFF2)]),
  HomeStyle.aurora =>
    dark
        ? const PresetLook(
            [Color(0xFF0F1224), Color(0xFF181331)],
            blobs: [
              PresetBlob(Alignment(-1.1, -0.95), 0.62, Color(0xFF3B4DB8), 0.40),
              PresetBlob(Alignment(1.15, -0.4), 0.55, Color(0xFF6B3FA0), 0.34),
              PresetBlob(Alignment(-0.6, 0.75), 0.6, Color(0xFF1F6F6A), 0.24),
            ],
          )
        : const PresetLook(
            [Color(0xFFEEF1FF), Color(0xFFF6EFFF)],
            blobs: [
              PresetBlob(Alignment(-1.1, -0.95), 0.62, Color(0xFFA9BCFF), 0.55),
              PresetBlob(Alignment(1.15, -0.4), 0.55, Color(0xFFD9C2FF), 0.55),
              PresetBlob(Alignment(-0.6, 0.75), 0.6, Color(0xFFB8EEE8), 0.45),
            ],
          ),
  HomeStyle.nature =>
    dark
        ? const PresetLook([Color(0xFF0F1712), Color(0xFF131D17)], hills: [(Color(0xFF1E3326), 0.9), (Color(0xFF24402E), 0.85), (Color(0xFF2B4C36), 0.8)])
        : const PresetLook([Color(0xFFF1F6EF), Color(0xFFE6EFE2)], hills: [(Color(0xFFCADCC3), 0.75), (Color(0xFFB9D1B0), 0.7), (Color(0xFFA9C69F), 0.65)]),
  HomeStyle.midnight => const PresetLook(
    [Color(0xFF0B1530), Color(0xFF0D1736), Color(0xFF090F24)],
    blobs: [PresetBlob(Alignment(1.1, -1.0), 0.6, Color(0xFF3A5BD9), 0.22)],
    stars: true,
  ),
  HomeStyle.sunset =>
    dark
        ? const PresetLook(
            [Color(0xFF1E1415), Color(0xFF261816)],
            blobs: [PresetBlob(Alignment(0.95, -0.9), 0.5, Color(0xFF8A4B32), 0.38), PresetBlob(Alignment(-1.0, 0.6), 0.55, Color(0xFF6B2F45), 0.28)],
          )
        : const PresetLook(
            [Color(0xFFFFF3EC), Color(0xFFFFEADF)],
            blobs: [PresetBlob(Alignment(0.95, -0.9), 0.5, Color(0xFFFFC7A6), 0.6), PresetBlob(Alignment(-1.0, 0.6), 0.55, Color(0xFFFFD3DD), 0.5)],
          ),
  _ => null,
};

class PresetPainter extends CustomPainter {
  const PresetPainter(this.look);
  final PresetLook look;

  @override
  void paint(Canvas canvas, Size size) {
    final rect = Offset.zero & size;
    canvas.drawRect(rect, Paint()..shader = LinearGradient(begin: Alignment.topCenter, end: Alignment.bottomCenter, colors: look.stops).createShader(rect));
    final long = math.max(size.width, size.height);
    for (final b in look.blobs) {
      final c = b.at.withinRect(rect);
      final r = b.radius * long;
      final circle = Rect.fromCircle(center: c, radius: r);
      canvas.drawCircle(
        c,
        r,
        Paint()
          ..shader = RadialGradient(
            colors: [
              b.color.withValues(alpha: b.alpha),
              b.color.withValues(alpha: 0),
            ],
          ).createShader(circle),
      );
    }
    for (final (i, (color, alpha)) in look.hills.indexed) {
      final w = size.width, h = size.height;
      final base = h * (0.80 + i * 0.065);
      final p = Path()
        ..moveTo(0, base)
        ..cubicTo(w * (0.25 + i * 0.1), base - h * 0.07, w * (0.55 - i * 0.08), base + h * 0.05, w, base - h * (0.035 + i * 0.01))
        ..lineTo(w, h)
        ..lineTo(0, h)
        ..close();
      canvas.drawPath(p, Paint()..color = color.withValues(alpha: alpha));
    }
    if (look.stars) {
      final rnd = math.Random(7);
      final paint = Paint();
      for (var i = 0; i < 46; i++) {
        paint.color = Colors.white.withValues(alpha: 0.22 + rnd.nextDouble() * 0.38);
        canvas.drawCircle(Offset(rnd.nextDouble() * size.width, rnd.nextDouble() * size.height * 0.75), 0.6 + rnd.nextDouble() * 0.8, paint);
      }
    }
  }

  @override
  bool shouldRepaint(PresetPainter old) => !identical(old.look, look);
}

// ---------------------------------------------------------------- Khung dùng chung (Home + xem trước)

double _cardAlphaFor(String cardStyle) => switch (cardStyle) {
  HomeStyle.cardSoft => 0.86,
  HomeStyle.cardGlass => 0.64,
  _ => 1.0,
};

(Object, HomeTone)? _toneMemo;

/// Scrim & độ đặc thẻ thực tế cho phong cách [style] trên theme [theme] (nhớ kết quả lần gần nhất — không tính lại khi số dư đổi).
HomeTone toneFor(HomeStyle style, ThemeData theme) {
  final scheme = theme.colorScheme;
  final dark = theme.brightness == Brightness.dark;
  final samples = style.isPersonal ? [grayOf(style.toneLo ?? 0), grayOf(style.toneHi ?? 1)] : (presetLook(style.preset, dark)?.samples ?? [scheme.surface]);
  final cardBase = dark ? scheme.surfaceContainerHigh : scheme.surfaceContainerLowest;
  final key = Object.hashAll([
    ...samples,
    scheme.surface,
    scheme.onSurface,
    scheme.onSurfaceVariant,
    cardBase,
    style.isPersonal ? style.overlay : 0.0,
    style.cardStyle,
  ]);
  final memo = _toneMemo;
  if (memo != null && memo.$1 == key) return memo.$2;
  final tone = computeTone(
    samples: samples,
    scrimColor: scheme.surface,
    // Thẳng trên nền: chữ chính (tiêu đề mục, lời chào, ngày, nhãn tiện ích) và icon thanh tiêu đề.
    // Nút chữ màu chủ đạo nằm trên viên thuốc màu thẻ (SectionTitle + HomeSkin) → tính cùng nhóm "trong thẻ".
    onBackground: [(scheme.onSurface, 4.5), (scheme.onSurfaceVariant, 3.0)],
    cardColor: cardBase,
    onCard: [(scheme.onSurface, 4.5), (scheme.onSurfaceVariant, 4.5), (scheme.primary, 4.5)],
    userScrim: style.isPersonal ? style.overlay : 0,
    cardAlpha: _cardAlphaFor(style.cardStyle),
  );
  _toneMemo = (key, tone);
  return tone;
}

/// Kiểu thanh trạng thái (giờ, pin) đọc rõ trên nền trang chủ.
SystemUiOverlayStyle homeOverlayStyle(ThemeData theme) =>
    (theme.brightness == Brightness.dark ? SystemUiOverlayStyle.light : SystemUiOverlayStyle.dark).copyWith(statusBarColor: Colors.transparent);

/// Vẽ nền đứng yên phía sau nội dung trang chủ + cung cấp [HomeSkin] cho thẻ. Classic → trả lại [child] y nguyên.
/// Dùng chung cho trang chủ thật, trang xem trước và ô xem trước trong cài đặt.
class HomeStyleFrame extends ConsumerWidget {
  const HomeStyleFrame({super.key, required this.style, required this.theme, required this.child, this.heroHeight});
  final HomeStyle style;
  final ThemeData theme;
  final Widget child;

  /// Chiều cao vùng chào hỏi khi phạm vi = hero (mặc định: thanh trạng thái + tiêu đề + ~150px).
  final double? heroHeight;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    if (style.isClassic) return child;
    final scheme = theme.colorScheme;
    final dark = theme.brightness == Brightness.dark;
    Uint8List? bytes;
    if (style.isPersonal && style.wallpaperId != null) {
      bytes = ref.watch(wallpaperBytesProvider((ref.watch(homeStyleOwnerProvider), style.wallpaperId!))).value;
    }
    final tone = toneFor(style, theme);
    final cardBase = dark ? scheme.surfaceContainerHigh : scheme.surfaceContainerLowest;
    final glass = style.cardStyle == HomeStyle.cardGlass;
    final soft = style.cardStyle == HomeStyle.cardSoft;

    Widget layer;
    final look = presetLook(style.preset, dark);
    if (style.isPersonal) {
      // Đang đọc / ảnh mất / giải mã lỗi → nền trơn an toàn (không crash, không nháy)
      layer = bytes == null ? ColoredBox(color: scheme.surface) : _Wallpaper(bytes: bytes, style: style, fallback: scheme.surface);
    } else {
      layer = look == null ? ColoredBox(color: scheme.surface) : CustomPaint(painter: PresetPainter(look), child: const SizedBox.expand());
    }
    final visual = Stack(
      fit: StackFit.expand,
      children: [
        layer,
        if (tone.scrim > 0) ColoredBox(color: scheme.surface.withValues(alpha: tone.scrim)),
      ],
    );
    final hero = style.scope == HomeStyle.scopeHero;
    final heroH = heroHeight ?? MediaQuery.paddingOf(context).top + kToolbarHeight + 150;
    final backdrop = hero
        ? Stack(
            children: [
              Positioned.fill(child: ColoredBox(color: scheme.surface)),
              Positioned(
                top: 0,
                left: 0,
                right: 0,
                height: heroH,
                child: Stack(
                  fit: StackFit.expand,
                  children: [
                    visual,
                    // Hòa dần vào nền ở mép dưới vùng chào hỏi
                    DecoratedBox(
                      decoration: BoxDecoration(
                        gradient: LinearGradient(
                          begin: Alignment.topCenter,
                          end: Alignment.bottomCenter,
                          stops: const [0.55, 1],
                          colors: [scheme.surface.withValues(alpha: 0), scheme.surface],
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ],
          )
        : visual;
    final reduced = Motion.of(context);
    return Theme(
      data: theme,
      child: HomeSkin(
        chipColor: cardBase.withValues(alpha: tone.cardAlpha),
        cardColor: tone.cardAlpha >= 1 && !soft && !glass ? null : cardBase.withValues(alpha: tone.cardAlpha),
        cardBorder: glass
            ? Border.all(color: Colors.white.withValues(alpha: dark ? 0.10 : 0.55))
            : soft
            ? Border.all(color: scheme.outlineVariant.withValues(alpha: 0.45))
            : null,
        flat: soft || glass,
        child: ColoredBox(
          color: scheme.surface,
          child: Stack(
            children: [
              // Một lớp nền duy nhất, có ranh giới vẽ lại riêng: cuộn / số dư đổi không vẽ lại nền.
              Positioned.fill(
                child: RepaintBoundary(
                  child: AnimatedSwitcher(
                    duration: Duration(milliseconds: reduced ? 0 : 420),
                    switchInCurve: Curves.easeOutCubic,
                    child: KeyedSubtree(key: ValueKey('${style.preset}|${style.scope}|${style.wallpaperId}|${bytes != null}|$dark'), child: backdrop),
                  ),
                ),
              ),
              child,
            ],
          ),
        ),
      ),
    );
  }
}

class _Wallpaper extends StatelessWidget {
  const _Wallpaper({required this.bytes, required this.style, required this.fallback});
  final Uint8List bytes;
  final HomeStyle style;
  final Color fallback;

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, box) {
      // Giải mã đúng kích thước hiển thị (BoxFit.cover), không lớn hơn ảnh gốc → ít RAM.
      final iw = (style.wallpaperW ?? 1440).toDouble(), ih = (style.wallpaperH ?? 1920).toDouble();
      final w = box.maxWidth.isFinite ? box.maxWidth : 400.0, h = box.maxHeight.isFinite ? box.maxHeight : 800.0;
      final scale = math.max(w / iw, h / ih);
      final dpr = MediaQuery.devicePixelRatioOf(context);
      final decodeW = (iw * scale * dpr).round().clamp(64, iw.round());
      return Image(
        image: ResizeImage(MemoryImage(bytes), width: decodeW),
        fit: BoxFit.cover,
        alignment: Alignment(style.alignX, style.alignY),
        gaplessPlayback: true,
        filterQuality: FilterQuality.medium,
        excludeFromSemantics: true,
        errorBuilder: (_, _, _) => ColoredBox(color: fallback),
      );
    },
  );
}

// ---------------------------------------------------------------- Cài đặt: nhóm "Phong cách trang chủ"

/// Ô xem trước nhỏ: cùng khung [HomeStyleFrame] + AppCard với trang chủ, dữ liệu giả đã ẩn số tiền.
/// Ảnh cá nhân: kéo trong ô để chọn vùng hiển thị.
class HomeStylePreview extends ConsumerWidget {
  const HomeStylePreview({super.key, required this.style, this.onAlign, this.height = 300});
  final HomeStyle style;
  final void Function(double x, double y)? onAlign;
  final double height;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final store = ref.watchTables(const [E.appSettings]);
    final theme = homeThemeFor(context, style, seedOf(store));
    final name = ref.watch(sessionProvider.select((s) => s.user?['displayName'] as String?));
    final scheme = theme.colorScheme;
    Widget masked(String label, {Color? color, double size = 15}) => Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(label, style: TextStyle(fontSize: 11, color: color?.withValues(alpha: 0.85) ?? scheme.onSurfaceVariant)),
        Text(
          '••••••',
          style: TextStyle(fontSize: size, fontWeight: FontWeight.w800, color: color ?? scheme.onSurface),
        ),
      ],
    );
    final content = Padding(
      padding: const EdgeInsets.fromLTRB(14, 14, 14, 0),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            style.greeting ? greetingText(DateTime.now(), name) : (name == null ? 'Xin chào 👋' : 'Chào $name 👋'),
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(fontSize: 17, fontWeight: FontWeight.w800, color: scheme.onSurface),
          ),
          Text('Xem trước · số tiền đã ẩn', style: TextStyle(fontSize: 11, color: style.isClassic ? scheme.onSurfaceVariant : scheme.onSurface)),
          const SizedBox(height: 10),
          AppCard(
            padding: const EdgeInsets.all(14),
            gradient: LinearGradient(colors: [heroOf(scheme.primary), accentOf(heroOf(scheme.primary), light: -0.08)]),
            child: masked('Tổng số dư', color: Colors.white, size: 20),
          ),
          const SizedBox(height: 8),
          Row(
            children: [
              Expanded(
                child: AppCard(padding: const EdgeInsets.all(12), child: masked('Thu tháng này', color: null)),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: AppCard(padding: const EdgeInsets.all(12), child: masked('Chi tháng này')),
              ),
            ],
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(4, 10, 4, 6),
            child: Text(
              'Gần đây',
              style: TextStyle(fontSize: 14, fontWeight: FontWeight.w700, color: scheme.onSurface),
            ),
          ),
          AppCard(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
            child: Row(
              children: [
                CircleAvatar(
                  radius: 14,
                  backgroundColor: AppColors.expense.withValues(alpha: 0.15),
                  child: const Icon(Icons.restaurant, size: 15, color: AppColors.expense),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: Text(
                    'Ăn uống',
                    style: TextStyle(color: scheme.onSurface, fontWeight: FontWeight.w600),
                  ),
                ),
                Text(
                  '••••••',
                  style: TextStyle(color: scheme.onSurface, fontWeight: FontWeight.w700),
                ),
              ],
            ),
          ),
        ],
      ),
    );
    final frame = MediaQuery.removePadding(
      context: context,
      removeTop: true,
      removeBottom: true,
      child: HomeStyleFrame(
        style: style,
        theme: theme,
        heroHeight: 150,
        // Như màn hình điện thoại: phần dưới bị cắt thay vì tràn (ô thấp / chữ lớn)
        child: style.isClassic
            ? Theme(
                data: theme,
                child: ColoredBox(
                  color: scheme.surface,
                  child: SingleChildScrollView(physics: const NeverScrollableScrollPhysics(), child: content),
                ),
              )
            : SingleChildScrollView(physics: const NeverScrollableScrollPhysics(), child: content),
      ),
    );
    return Semantics(
      label: 'Xem trước phong cách trang chủ, số tiền đã ẩn',
      child: ClipRRect(
        borderRadius: BorderRadius.circular(AppRadius.lg),
        child: Container(
          height: height,
          foregroundDecoration: BoxDecoration(
            borderRadius: BorderRadius.circular(AppRadius.lg),
            border: Border.all(color: Theme.of(context).colorScheme.outlineVariant),
          ),
          child: onAlign == null || !style.isPersonal
              ? IgnorePointer(child: frame)
              : LayoutBuilder(
                  builder: (context, box) => GestureDetector(
                    behavior: HitTestBehavior.opaque,
                    onPanUpdate: (d) => onAlign!(
                      (style.alignX - d.delta.dx / (box.maxWidth / 2)).clamp(-1.0, 1.0),
                      (style.alignY - d.delta.dy / (box.maxHeight / 2)).clamp(-1.0, 1.0),
                    ),
                    child: IgnorePointer(child: frame),
                  ),
                ),
        ),
      ),
    );
  }
}

/// Ô chọn mẫu (hình thu nhỏ vẽ bằng cùng painter với trang chủ).
class HomePresetTile extends ConsumerWidget {
  const HomePresetTile({super.key, required this.info, required this.selected, required this.onTap, this.style});
  final HomePresetInfo info;
  final bool selected;
  final VoidCallback onTap;

  /// Phong cách đang chỉnh (để hiện ảnh cá nhân trong ô "Ảnh của bạn").
  final HomeStyle? style;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final scheme = Theme.of(context).colorScheme;
    final dark = info.id == HomeStyle.midnight || Theme.of(context).brightness == Brightness.dark;
    final look = presetLook(info.id, dark);
    Uint8List? bytes;
    final wid = style?.wallpaperId;
    if (info.id == HomeStyle.personal && wid != null) {
      bytes = ref.watch(wallpaperBytesProvider((ref.watch(homeStyleOwnerProvider), wid))).value;
    }
    final bar = dark ? Colors.white.withValues(alpha: 0.85) : Colors.white;
    Widget thumb;
    if (bytes != null) {
      thumb = Image(image: ResizeImage(MemoryImage(bytes), width: 160), fit: BoxFit.cover, gaplessPlayback: true, excludeFromSemantics: true);
    } else if (look != null) {
      thumb = CustomPaint(painter: PresetPainter(look));
    } else if (info.id == HomeStyle.personal) {
      thumb = ColoredBox(
        color: scheme.surfaceContainerHigh,
        child: Icon(info.icon, color: scheme.primary),
      );
    } else {
      thumb = ColoredBox(color: scheme.surface);
    }
    return Semantics(
      button: true,
      selected: selected,
      label: 'Phong cách ${info.label}, ${info.mood}',
      child: Pressable(
        onTap: onTap,
        child: SizedBox(
          width: 84,
          child: Column(
            children: [
              AnimatedContainer(
                duration: Duration(milliseconds: Motion.of(context) ? 0 : 220),
                curve: Curves.easeOutCubic,
                width: 76,
                height: 104,
                padding: const EdgeInsets.all(2.5),
                decoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(18),
                  border: Border.all(color: selected ? scheme.primary : scheme.outlineVariant, width: selected ? 2.5 : 1),
                ),
                child: ClipRRect(
                  borderRadius: BorderRadius.circular(14),
                  child: Stack(
                    fit: StackFit.expand,
                    children: [
                      thumb,
                      if (info.id != HomeStyle.personal || bytes != null)
                        Padding(
                          padding: const EdgeInsets.fromLTRB(8, 12, 8, 8),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.stretch,
                            children: [
                              Container(
                                height: 18,
                                decoration: BoxDecoration(color: heroOf(scheme.primary), borderRadius: BorderRadius.circular(5)),
                              ),
                              const SizedBox(height: 5),
                              for (var i = 0; i < 3; i++) ...[
                                Container(
                                  height: 10,
                                  decoration: BoxDecoration(
                                    color: (info.id == HomeStyle.classic ? (dark ? scheme.surfaceContainerHigh : Colors.white) : bar).withValues(alpha: 0.9),
                                    borderRadius: BorderRadius.circular(4),
                                  ),
                                ),
                                const SizedBox(height: 4),
                              ],
                            ],
                          ),
                        ),
                      if (selected)
                        Align(
                          alignment: Alignment.topRight,
                          child: Padding(
                            padding: const EdgeInsets.all(4),
                            child: Icon(Icons.check_circle_rounded, size: 18, color: scheme.primary),
                          ),
                        ),
                    ],
                  ),
                ),
              ),
              const SizedBox(height: 6),
              Text(
                info.label,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                textAlign: TextAlign.center,
                style: TextStyle(fontSize: 12, fontWeight: selected ? FontWeight.w800 : FontWeight.w600),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
