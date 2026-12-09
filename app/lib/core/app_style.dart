import 'dart:math' as math;

import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../data/home_style.dart';

/// Phong cách toàn ứng dụng: MỘT nguồn dữ liệu ([HomeStyle] trong HomeStyleRepo) → bảng màu root (theme.dart),
/// token dùng chung ([AppStyleTokens]: thanh điều hướng, nền đặc, kiểu thẻ) và lớp nền trang trí tĩnh.
/// Thuần (không BuildContext khi tính), không đọc mạng, không animation nền.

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

// ---------------------------------------------------------------- Bảng màu theo phong cách

/// Màu nhấn mặc định của phong cách (null = dùng màu chủ đạo của người dùng).
Color? presetAccent(String preset, bool dark) => switch (preset) {
  HomeStyle.aurora => dark ? const Color(0xFFB7A8FF) : const Color(0xFF5A48C8),
  HomeStyle.nature => dark ? const Color(0xFF8FCC9C) : const Color(0xFF2E7748),
  HomeStyle.midnight => const Color(0xFFE3C27C), // vàng champagne trên navy
  HomeStyle.sunset => dark ? const Color(0xFFFFA18C) : const Color(0xFFC0435A),
  _ => null,
};

/// Midnight luôn tối (toàn app) — KHÔNG sửa AppSettings.theme; rời Midnight thì về chế độ cũ.
bool forcesDark(HomeStyle style) => style.preset == HomeStyle.midnight;

/// Màu nền đặc của phong cách (null = nền mặc định theo màu chủ đạo, vd Classic / Ảnh của bạn).
Color? presetSurface(String preset, bool dark) {
  final look = presetLook(preset, dark);
  if (look == null) return null;
  return Color.lerp(look.stops.first, look.stops.last, 0.5);
}

/// Đẩy độ sáng của [fg] ra xa nền cho tới khi đạt [target] với MỌI màu trong [bgs] (giữ sắc độ).
Color ensureContrast(Color fg, List<Color> bgs, double target) {
  double worst(Color c) => bgs.map((b) => contrastRatio(c, b)).reduce(math.min);
  if (worst(fg) >= target) return fg;
  final avgL = bgs.map((b) => b.computeLuminance()).reduce((a, b) => a + b) / bgs.length;
  final darker = avgL > 0.18;
  var h = HSLColor.fromColor(fg);
  for (var i = 0; i < 60 && worst(h.toColor()) < target; i++) {
    h = h.withLightness((h.lightness + (darker ? -0.015 : 0.015)).clamp(0.0, 1.0));
  }
  return h.toColor();
}

double cardAlphaFor(String cardStyle) => switch (cardStyle) {
  HomeStyle.cardSoft => 0.86,
  HomeStyle.cardGlass => 0.64,
  _ => 1.0,
};

/// Nền thẻ mặc định (giống AppCard cũ): tối → surfaceContainerHigh, sáng → surfaceContainerLowest.
Color cardBaseOf(ColorScheme s, bool dark) => dark ? s.surfaceContainerHigh : s.surfaceContainerLowest;

// ---------------------------------------------------------------- Kiểu thẻ

/// Kiểu nền thẻ (mềm / kính nhẹ) — dùng alpha/tint, không blur.
@immutable
class CardSkin {
  const CardSkin({required this.cardColor, required this.cardBorder, required this.flat, required this.chipColor});
  final Color? cardColor;
  final BoxBorder? cardBorder;
  final bool flat;

  /// Nền viên thuốc cho nút chữ nằm trên nền trang trí (vd "Xem tất cả") — để chữ luôn đọc rõ.
  final Color chipColor;

  @override
  bool operator ==(Object other) =>
      other is CardSkin && other.cardColor == cardColor && other.cardBorder == cardBorder && other.flat == flat && other.chipColor == chipColor;
  @override
  int get hashCode => Object.hash(cardColor, cardBorder, flat, chipColor);
}

CardSkin skinFor(String cardStyle, ColorScheme s, bool dark, double alpha) {
  final glass = cardStyle == HomeStyle.cardGlass, soft = cardStyle == HomeStyle.cardSoft;
  final base = cardBaseOf(s, dark);
  return CardSkin(
    cardColor: alpha >= 1 && !soft && !glass ? null : base.withValues(alpha: alpha),
    cardBorder: glass
        ? Border.all(color: Colors.white.withValues(alpha: dark ? 0.10 : 0.55))
        : soft
        ? Border.all(color: s.outlineVariant.withValues(alpha: 0.45))
        : null,
    flat: soft || glass,
    chipColor: base.withValues(alpha: math.max(alpha, 0.86)),
  );
}

/// Vùng đang có nền trang trí phía sau (route / trang chủ) + kiểu thẻ tương ứng. [skin] null = "không có nền trang trí ở đây"
/// (dùng để chặn kiểu thẻ của vùng cha, vd ô xem trước nằm trong trang đã trang trí).
class BackdropSkin extends InheritedWidget {
  const BackdropSkin({super.key, required this.skin, required super.child});
  final CardSkin? skin;

  /// Có nền trang trí ngay phía sau không.
  static bool decorated(BuildContext context) => context.dependOnInheritedWidgetOfExactType<BackdropSkin>()?.skin != null;

  /// Kiểu thẻ hiệu lực: của nền trang trí gần nhất, nếu không thì mặc định của phong cách (Classic → null = thẻ đặc như cũ).
  static CardSkin? of(BuildContext context) {
    final w = context.dependOnInheritedWidgetOfExactType<BackdropSkin>();
    return w?.skin ?? AppStyleTokens.of(context)?.cardSkin;
  }

  @override
  bool updateShouldNotify(BackdropSkin old) => old.skin != skin;
}

// ---------------------------------------------------------------- Token dùng chung (ThemeExtension)

/// Token của phong cách, gắn vào ThemeData → mọi màn đọc qua Theme.of(context). Classic = giá trị y như trước.
@immutable
class AppStyleTokens extends ThemeExtension<AppStyleTokens> {
  const AppStyleTokens({
    required this.style,
    required this.surfaceSolid,
    required this.navBackground,
    required this.navBorder,
    required this.navSelected,
    required this.navUnselected,
    required this.navIndicator,
    required this.navBlur,
    required this.cardSkin,
  });

  /// Phong cách đã áp dụng (để vẽ nền trang trí đúng phạm vi).
  final HomeStyle style;

  /// Nền ĐẶC của trang (dùng cho màu lấp khi chuyển cảnh / mở thẻ, không bao giờ trong suốt).
  final Color surfaceSolid;
  final Color navBackground, navBorder, navSelected, navUnselected, navIndicator;

  /// Độ mờ kính của thanh điều hướng (0 = nền đặc, không BackdropFilter).
  final double navBlur;

  /// Kiểu thẻ mặc định ở nơi không có nền trang trí (null = thẻ đặc như cũ).
  final CardSkin? cardSkin;

  bool get classic => style.isClassic;

  static AppStyleTokens? of(BuildContext context) => Theme.of(context).extension<AppStyleTokens>();

  /// Nền đặc an toàn cho màu lấp (fillColor / openColor).
  static Color solidOf(BuildContext context) => of(context)?.surfaceSolid ?? Theme.of(context).colorScheme.surface;

  @override
  AppStyleTokens copyWith({HomeStyle? style, Color? surfaceSolid, Color? navBackground, double? navBlur}) => AppStyleTokens(
    style: style ?? this.style,
    surfaceSolid: surfaceSolid ?? this.surfaceSolid,
    navBackground: navBackground ?? this.navBackground,
    navBorder: navBorder,
    navSelected: navSelected,
    navUnselected: navUnselected,
    navIndicator: navIndicator,
    navBlur: navBlur ?? this.navBlur,
    cardSkin: cardSkin,
  );

  @override
  AppStyleTokens lerp(AppStyleTokens? other, double t) {
    if (other == null) return this;
    final o = other;
    final pick = t < 0.5 ? this : o;
    return AppStyleTokens(
      style: pick.style,
      surfaceSolid: Color.lerp(surfaceSolid, o.surfaceSolid, t)!,
      navBackground: Color.lerp(navBackground, o.navBackground, t)!,
      navBorder: Color.lerp(navBorder, o.navBorder, t)!,
      navSelected: Color.lerp(navSelected, o.navSelected, t)!,
      navUnselected: Color.lerp(navUnselected, o.navUnselected, t)!,
      navIndicator: Color.lerp(navIndicator, o.navIndicator, t)!,
      navBlur: navBlur + (o.navBlur - navBlur) * t,
      cardSkin: pick.cardSkin,
    );
  }
}

/// Token thanh điều hướng & thẻ cho [style] trên bảng màu [s]. Classic tái tạo đúng thanh điều hướng cũ.
AppStyleTokens tokensFor(HomeStyle style, ColorScheme s, bool dark, Color bg) {
  if (style.isClassic) {
    return AppStyleTokens(
      style: style,
      surfaceSolid: bg,
      navBackground: s.surfaceContainer.withValues(alpha: kIsWeb ? 0.97 : 0.82),
      navBorder: s.outlineVariant.withValues(alpha: 0.5),
      navSelected: s.primary,
      navUnselected: s.onSurfaceVariant,
      navIndicator: s.primary,
      navBlur: kIsWeb ? 0 : 18,
      cardSkin: null,
    );
  }
  // Nền thanh điều hướng theo phong cách. Chỉ Aurora dùng kính nhẹ (app gốc); còn lại nền đặc / gần đặc → luôn đọc rõ trên ảnh rối.
  final (Color navBg, double alpha, double blur) = switch (style.preset) {
    HomeStyle.minimal => (s.surfaceContainerLowest, 1.0, 0.0),
    HomeStyle.aurora => (Color.lerp(s.surfaceContainer, s.primary, dark ? 0.10 : 0.06)!, kIsWeb ? 0.97 : 0.86, kIsWeb ? 0.0 : 12.0),
    HomeStyle.nature => (Color.lerp(s.surfaceContainer, s.primary, dark ? 0.08 : 0.07)!, 0.96, 0.0),
    HomeStyle.midnight => (const Color(0xFF121C3D), 0.97, 0.0),
    HomeStyle.sunset => (Color.lerp(s.surfaceContainer, s.primary, dark ? 0.08 : 0.05)!, 0.96, 0.0),
    _ => (s.surfaceContainer, 0.96, 0.0), // Ảnh của bạn: nền ổn định, không lấy màu theo ảnh
  };
  // Nhãn 11px cần ≥ 4.5:1 trên nền thanh (tính như nền đặc — alpha cao)
  final opaque = navBg.withValues(alpha: 1);
  final selected = ensureContrast(s.primary, [opaque], 4.5);
  final unselected = ensureContrast(s.onSurfaceVariant, [opaque], 4.5);
  final samples = style.isPersonal ? [grayOf(style.toneLo ?? 0), grayOf(style.toneHi ?? 1)] : (presetLook(style.preset, dark)?.samples ?? [bg]);
  final tone = computeTone(
    samples: samples,
    scrimColor: bg,
    onBackground: [(s.onSurface, 4.5), (s.onSurfaceVariant, 4.5), (s.primary, 4.5)],
    cardColor: cardBaseOf(s, dark),
    onCard: [(s.onSurface, 4.5), (s.onSurfaceVariant, 4.5), (s.primary, 4.5)],
    userScrim: style.isPersonal ? style.overlay : 0,
    cardAlpha: cardAlphaFor(style.cardStyle),
  );
  return AppStyleTokens(
    style: style,
    surfaceSolid: bg,
    navBackground: navBg.withValues(alpha: alpha),
    navBorder: style.preset == HomeStyle.midnight
        ? const Color(0xFFE3C27C).withValues(alpha: 0.22)
        : Color.lerp(s.outlineVariant, s.primary, 0.15)!.withValues(alpha: 0.6),
    navSelected: selected,
    navUnselected: unselected,
    navIndicator: selected,
    navBlur: blur,
    cardSkin: style.cardStyle == HomeStyle.cardSolid ? null : skinFor(style.cardStyle, s, dark, tone.cardAlpha),
  );
}

// ---------------------------------------------------------------- Tông nền trang trí

(Object, HomeTone)? _toneMemo;

/// Scrim & độ đặc thẻ thực tế cho nền trang trí của [style] trên [theme] (nhớ kết quả gần nhất — không tính lại khi số dư đổi).
/// [strict]: nền phủ MỌI trang (chữ phụ, nút chữ màu chủ đạo nằm thẳng trên nền) → mọi chữ ≥ 4.5:1.
/// Không strict (chỉ trang chủ): chữ chính ≥ 4.5, icon ≥ 3; nút chữ nằm trên viên thuốc màu thẻ.
HomeTone toneFor(HomeStyle style, ThemeData theme, {bool strict = false}) {
  final scheme = theme.colorScheme;
  final dark = theme.brightness == Brightness.dark;
  final samples = style.isPersonal ? [grayOf(style.toneLo ?? 0), grayOf(style.toneHi ?? 1)] : (presetLook(style.preset, dark)?.samples ?? [scheme.surface]);
  final cardBase = cardBaseOf(scheme, dark);
  final baseCardAlpha = style.isPersonal ? (style.cardOpacity ?? HomeStyle.personalDefaultCardAlpha) : cardAlphaFor(style.cardStyle);
  final key = Object.hashAll([
    ...samples,
    scheme.surface,
    scheme.onSurface,
    scheme.onSurfaceVariant,
    scheme.primary,
    cardBase,
    style.isPersonal ? style.overlay : 0.0,
    style.cardStyle,
    baseCardAlpha,
    strict,
  ]);
  final memo = _toneMemo;
  if (memo != null && memo.$1 == key) return memo.$2;

  final HomeTone tone;
  if (style.isPersonal) {
    // Ảnh cá nhân: tôn trọng độ phủ nền người dùng chọn, chỉ tăng độ đục thẻ nếu cần để bảo vệ tương phản chữ trong thẻ (CV09).
    final userScrim = style.overlay.clamp(0.0, HomeStyle.maxOverlay);
    final cardCheck = computeTone(
      samples: samples,
      scrimColor: scheme.surface,
      onBackground: const [],
      cardColor: cardBase,
      onCard: [(scheme.onSurface, 4.5), (scheme.onSurfaceVariant, 4.5), (scheme.primary, 4.5)],
      userScrim: userScrim,
      cardAlpha: baseCardAlpha,
    );
    tone = HomeTone(double.parse(userScrim.toStringAsFixed(2)), cardCheck.cardAlpha);
  } else {
    tone = computeTone(
      samples: samples,
      scrimColor: scheme.surface,
      onBackground: strict
          ? [(scheme.onSurface, 4.5), (scheme.onSurfaceVariant, 4.5), (scheme.primary, 4.5)]
          : [(scheme.onSurface, 4.5), (scheme.onSurfaceVariant, 3.0)],
      cardColor: cardBase,
      onCard: [(scheme.onSurface, 4.5), (scheme.onSurfaceVariant, 4.5), (scheme.primary, 4.5)],
      userScrim: 0,
      cardAlpha: baseCardAlpha,
    );
  }
  _toneMemo = (key, tone);
  return tone;
}

/// Kiểu thanh trạng thái (giờ, pin) đọc rõ trên nền.
/// Chữ / icon đọc được trên nền màu tuỳ ý (màu sự kiện, danh mục — kể cả pastel): trắng nếu đạt ≥ 4.5:1,
/// không thì màu gần đen (luôn chọn bên tương phản cao hơn). Không ép chữ trắng trên nền sáng.
Color onColor(Color bg) {
  const ink = Color(0xFF14161A);
  final w = contrastRatio(Colors.white, bg), b = contrastRatio(ink, bg);
  return w >= 4.5 || w >= b ? Colors.white : ink;
}

SystemUiOverlayStyle overlayStyleFor(Brightness b) =>
    (b == Brightness.dark ? SystemUiOverlayStyle.light : SystemUiOverlayStyle.dark).copyWith(statusBarColor: Colors.transparent);
