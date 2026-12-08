import 'dart:convert';

import 'package:animations/animations.dart';
import 'package:flutter/cupertino.dart' show CupertinoPageTransitionsBuilder;
import 'package:flutter/material.dart';

import '../data/home_style.dart';
import 'app_style.dart';
import 'motion.dart';

/// Bảng màu & theme. Màu chủ đạo cấu hình được trong Cài đặt.
class AppColors {
  static const expense = Color(0xFFE5484D);
  static const income = Color(0xFF30A46C);
  static const transfer = Color(0xFF3E63DD);
  static const warning = Color(0xFFF5A524);
  static const love = Color(0xFFE93D82);
  static const cycle = Color(0xFFD6409F);

  static const seeds = <Color>[
    Color(0xFF12A594),
    Color(0xFF3E63DD),
    Color(0xFF8E4EC6),
    Color(0xFFE93D82),
    Color(0xFFF76B15),
    Color(0xFF30A46C),
    Color(0xFF0090FF),
    Color(0xFF6E56CF),
  ];

  /// Màu tự gán (avatar, cột thống kê). Giữ cố định để màu avatar của mọi người không đổi khi thêm màu chọn.
  static const autoPalette = <Color>[
    Color(0xFFE5484D),
    Color(0xFFF76B15),
    Color(0xFFFFC53D),
    Color(0xFF30A46C),
    Color(0xFF12A594),
    Color(0xFF0090FF),
    Color(0xFF3E63DD),
    Color(0xFF8E4EC6),
    Color(0xFFE93D82),
    Color(0xFF8D8D86),
    Color(0xFFAD7F58),
    Color(0xFF46A758),
  ];

  /// Bảng chọn màu (chủ đề, danh mục, tài khoản…) = màu tự gán + màu thêm.
  static const palette = <Color>[
    ...autoPalette,
    Color(0xFFF4A6C6), // hồng nhạt
    Color(0xFFF5C2D7), // hồng pastel
  ];
}

Color hexColor(String? hex, [Color fallback = const Color(0xFF8D8D86)]) {
  if (hex == null || hex.isEmpty) return fallback;
  final h = hex.replaceAll('#', '');
  final v = int.tryParse(h.length == 6 ? 'FF$h' : h, radix: 16);
  return v == null ? fallback : Color(v);
}

/// Làm đậm dần [c] tới khi chữ trắng trên nó đạt tương phản ≥ [min] (WCAG AA = 4.5) — màu sáng (vàng, cam, xám nhạt)
/// vẫn đọc rõ chữ trắng; màu đã đủ đậm giữ nguyên.
Color whiteReadable(Color c, {double min = 4.5}) {
  if (_readable.length > 256) _readable.clear();
  return _readable['${c.toARGB32()}|$min'] ??= _whiteReadable(c, min);
}

final _readable = <String, Color>{};

Color _whiteReadable(Color c, double min) {
  var h = HSLColor.fromColor(c);
  while (contrastRatio(Colors.white, h.toColor()) < min && h.lightness > 0.05) {
    h = h.withLightness(h.lightness - 0.02);
  }
  return h.toColor().withValues(alpha: c.a);
}

String colorHex(Color c) => '#${(c.toARGB32() & 0xFFFFFF).toRadixString(16).padLeft(6, '0').toUpperCase()}';

/// Màu "đồng hành" cho gradient: xoay nhẹ sắc độ và tối hơn chút (đẹp hơn trộn với tertiary).
Color accentOf(Color c, {double hue = 28, double light = -0.07}) {
  final h = HSLColor.fromColor(c);
  return h.withHue((h.hue + hue) % 360).withLightness((h.lightness + light).clamp(0.0, 1.0)).toColor();
}

/// Màu đậm cho thẻ "nổi bật" (thẻ số dư…): cùng sắc độ màu chủ đạo nhưng đủ đậm để chữ trắng rõ ở cả nền sáng lẫn tối.
Color heroOf(Color c) {
  final h = HSLColor.fromColor(c);
  return h.withLightness(0.36).withSaturation((h.saturation * 1.1).clamp(0.45, 0.9)).toColor();
}

/// Bo góc dùng chung toàn app (mềm, hiện đại).
class AppRadius {
  static const sm = 12.0, md = 16.0, lg = 22.0, xl = 28.0;
}

final _themeCache = <String, ThemeData>{};

/// Theme toàn app. [style] = phong cách đã áp dụng (Classic → y hệt trước đây). Midnight luôn dựng bản tối.
/// Kết quả được nhớ (đổi phong cách / màu hiếm khi xảy ra) → không dựng lại ThemeData mỗi lần app rebuild.
ThemeData buildTheme(Brightness brightness, Color seed, {HomeStyle style = HomeStyle.defaults}) {
  final key = '${brightness.name}|${seed.toARGB32()}|${jsonEncode(style.toJson())}';
  final hit = _themeCache[key];
  if (hit != null) return hit;
  if (_themeCache.length > 12) _themeCache.clear();
  return _themeCache[key] = _buildTheme(brightness, seed, style);
}

ThemeData _buildTheme(Brightness brightness, Color seed, HomeStyle style) {
  if (forcesDark(style)) brightness = Brightness.dark;
  final dark = brightness == Brightness.dark;
  final ColorScheme scheme;
  final Color bg;
  final presetBg = style.isClassic ? null : presetSurface(style.preset, dark);
  if (presetBg == null) {
    (scheme, bg) = _classicScheme(brightness, style.isClassic ? seed : (style.styleAccent ? presetAccent(style.preset, dark) ?? seed : seed));
  } else {
    (scheme, bg) = _presetScheme(brightness, style.styleAccent ? presetAccent(style.preset, dark) ?? seed : seed, presetBg);
  }
  return _themeFrom(scheme, bg, dark, tokensFor(style, scheme, dark, bg), styled: !style.isClassic);
}

/// Bảng màu Classic (giữ nguyên công thức cũ).
(ColorScheme, Color) _classicScheme(Brightness brightness, Color seed) {
  final dark = brightness == Brightness.dark;
  // "fidelity": giữ đúng sắc độ màu chủ đạo người dùng chọn (tươi hơn tonalSpot mặc định)
  final base = ColorScheme.fromSeed(seedColor: seed, brightness: brightness, dynamicSchemeVariant: DynamicSchemeVariant.fidelity);
  // Nền & bề mặt pha nhẹ màu chủ đạo cho có chiều sâu, không bị xám phẳng
  final bg = dark ? Color.lerp(const Color(0xFF0C0E12), seed, 0.035)! : Color.lerp(const Color(0xFFF4F6FA), seed, 0.02)!;
  final scheme = base.copyWith(
    surface: bg,
    surfaceContainerLowest: dark ? Color.lerp(const Color(0xFF14171C), seed, 0.03) : Colors.white,
    surfaceContainerLow: dark ? Color.lerp(const Color(0xFF171A20), seed, 0.04) : Color.lerp(const Color(0xFFF9FAFC), seed, 0.02),
    surfaceContainer: dark ? Color.lerp(const Color(0xFF1A1E24), seed, 0.05) : Color.lerp(const Color(0xFFF1F3F7), seed, 0.03),
    surfaceContainerHigh: dark ? Color.lerp(const Color(0xFF1E2229), seed, 0.06) : Color.lerp(const Color(0xFFEBEEF3), seed, 0.04),
    surfaceContainerHighest: dark ? Color.lerp(const Color(0xFF262B33), seed, 0.07) : Color.lerp(const Color(0xFFE3E7EE), seed, 0.05),
    outlineVariant: dark ? const Color(0xFF2E333B) : const Color(0xFFDDE2EA),
  );
  return (scheme, bg);
}

/// Bảng màu của preset: bề mặt pha theo nền preset, màu nhấn theo phong cách; chữ phụ / màu nhấn / chữ trên nút
/// được chỉnh độ sáng để đạt ≥ 4.5:1 trên mọi bề mặt (không hạ chuẩn tương phản).
(ColorScheme, Color) _presetScheme(Brightness brightness, Color accent, Color bg) {
  final dark = brightness == Brightness.dark;
  final base = ColorScheme.fromSeed(seedColor: accent, brightness: brightness, dynamicSchemeVariant: DynamicSchemeVariant.fidelity);
  Color mix(Color to, double t) => Color.lerp(bg, to, t)!;
  final lowest = dark ? mix(Colors.white, 0.045) : mix(Colors.white, 0.78);
  final low = dark ? mix(Colors.white, 0.06) : mix(Colors.white, 0.45);
  final cont = dark ? mix(Colors.white, 0.08) : mix(Colors.black, 0.025);
  final high = dark ? mix(Colors.white, 0.11) : mix(Colors.black, 0.05);
  final highest = dark ? mix(Colors.white, 0.15) : mix(Colors.black, 0.08);
  final surfaces = [bg, lowest, low, cont, high, highest];
  final primary = ensureContrast(base.primary, surfaces, 4.5);
  final onPrimary = contrastRatio(Colors.white, primary) >= contrastRatio(Colors.black, primary) ? Colors.white : Colors.black;
  final scheme = base.copyWith(
    surface: bg,
    surfaceContainerLowest: lowest,
    surfaceContainerLow: low,
    surfaceContainer: cont,
    surfaceContainerHigh: high,
    surfaceContainerHighest: highest,
    onSurface: ensureContrast(base.onSurface, surfaces, 7),
    onSurfaceVariant: ensureContrast(base.onSurfaceVariant, surfaces, 4.5),
    primary: primary,
    onPrimary: onPrimary,
    outlineVariant: dark ? mix(Colors.white, 0.16) : mix(Colors.black, 0.12),
    surfaceTint: Colors.transparent,
  );
  return (scheme, bg);
}

ThemeData _themeFrom(ColorScheme scheme, Color bg, bool dark, AppStyleTokens tokens, {required bool styled}) {
  final brightness = dark ? Brightness.dark : Brightness.light;
  final transitions = PageTransitionsTheme(
    builders: {
      TargetPlatform.android: SharedAxisPageTransitionsBuilder(transitionType: SharedAxisTransitionType.horizontal, fillColor: bg),
      TargetPlatform.iOS: const CupertinoPageTransitionsBuilder(),
      TargetPlatform.linux: SharedAxisPageTransitionsBuilder(transitionType: SharedAxisTransitionType.horizontal, fillColor: bg),
      TargetPlatform.macOS: const CupertinoPageTransitionsBuilder(),
      TargetPlatform.windows: SharedAxisPageTransitionsBuilder(transitionType: SharedAxisTransitionType.horizontal, fillColor: bg),
    },
  );
  RoundedRectangleBorder r(double v) => RoundedRectangleBorder(borderRadius: BorderRadius.circular(v));
  return ThemeData(
    useMaterial3: true,
    extensions: [tokens],
    fontFamily: 'BeVietnamPro',
    colorScheme: scheme,
    brightness: brightness,
    pageTransitionsTheme: transitions,
    scaffoldBackgroundColor: bg,
    // Không nháy sáng khi bấm: phản hồi bằng hiệu ứng thu nhỏ (Pressable) + rung nhẹ
    splashFactory: NoSplash.splashFactory,
    highlightColor: Colors.transparent,
    splashColor: Colors.transparent,
    hoverColor: Colors.transparent,
    appBarTheme: AppBarTheme(
      centerTitle: false,
      elevation: 0,
      scrolledUnderElevation: 0,
      backgroundColor: bg,
      surfaceTintColor: Colors.transparent,
      // Có phong cách: thanh trạng thái theo độ sáng nền thực tế (nền có thể trong suốt trên trang trí)
      systemOverlayStyle: styled ? overlayStyleFor(brightness) : null,
      titleTextStyle: TextStyle(fontFamily: 'BeVietnamPro', fontSize: 24, fontWeight: FontWeight.w800, letterSpacing: -0.3, color: scheme.onSurface),
    ),
    cardTheme: CardThemeData(elevation: 0, margin: EdgeInsets.zero, color: scheme.surfaceContainerLowest, shape: r(AppRadius.lg)),
    inputDecorationTheme: InputDecorationTheme(
      filled: true,
      fillColor: scheme.surfaceContainerHigh,
      border: OutlineInputBorder(borderRadius: BorderRadius.circular(AppRadius.md), borderSide: BorderSide.none),
      enabledBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(AppRadius.md), borderSide: BorderSide.none),
      focusedBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(AppRadius.md),
        borderSide: BorderSide(color: scheme.primary, width: 1.5),
      ),
      contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
    ),
    filledButtonTheme: FilledButtonThemeData(
      style: FilledButton.styleFrom(
        minimumSize: const Size(64, 50),
        shape: r(AppRadius.md),
        textStyle: const TextStyle(fontFamily: 'BeVietnamPro', fontWeight: FontWeight.w700, fontSize: 16),
      ),
    ),
    outlinedButtonTheme: OutlinedButtonThemeData(
      style: OutlinedButton.styleFrom(minimumSize: const Size(64, 48), shape: r(AppRadius.md)),
    ),
    textButtonTheme: TextButtonThemeData(style: TextButton.styleFrom(shape: r(AppRadius.sm))),
    floatingActionButtonTheme: FloatingActionButtonThemeData(shape: r(20), elevation: 3, highlightElevation: 6),
    segmentedButtonTheme: SegmentedButtonThemeData(style: SegmentedButton.styleFrom(shape: r(AppRadius.md))),
    chipTheme: ChipThemeData(
      shape: const StadiumBorder(),
      side: BorderSide(color: scheme.outlineVariant),
    ),
    dialogTheme: DialogThemeData(shape: r(AppRadius.xl)),
    popupMenuTheme: PopupMenuThemeData(shape: r(AppRadius.md)),
    snackBarTheme: SnackBarThemeData(behavior: SnackBarBehavior.floating, shape: r(AppRadius.md)),
    listTileTheme: ListTileThemeData(shape: r(AppRadius.md)),
    switchTheme: SwitchThemeData(
      thumbIcon: WidgetStateProperty.resolveWith((s) => s.contains(WidgetState.selected) ? const Icon(Icons.check_rounded, size: 14) : null),
    ),
    navigationBarTheme: NavigationBarThemeData(
      height: 68,
      elevation: 0,
      backgroundColor: Colors.transparent,
      surfaceTintColor: Colors.transparent,
      indicatorColor: scheme.primary.withValues(alpha: dark ? 0.22 : 0.14),
      indicatorShape: const StadiumBorder(),
      iconTheme: WidgetStateProperty.resolveWith((s) => IconThemeData(color: s.contains(WidgetState.selected) ? scheme.primary : scheme.onSurfaceVariant)),
      labelTextStyle: WidgetStateProperty.resolveWith(
        (s) => TextStyle(
          fontSize: 11.5,
          fontWeight: s.contains(WidgetState.selected) ? FontWeight.w700 : FontWeight.w500,
          color: s.contains(WidgetState.selected) ? scheme.primary : scheme.onSurfaceVariant,
        ),
      ),
    ),
    bottomSheetTheme: BottomSheetThemeData(
      showDragHandle: true,
      backgroundColor: scheme.surfaceContainerLow,
      shape: const RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(AppRadius.xl))),
    ),
  );
}

/// Bảng trượt từ dưới lên: mở chậm, mềm; đóng nhanh gọn. Giảm chuyển động → mở / đóng nhanh.
AnimationStyle get kSheetAnim => Motion.reduced ? _kSheetAnimReduced : _kSheetAnim;
const _kSheetAnimReduced = AnimationStyle(duration: Duration(milliseconds: 160), reverseDuration: Duration(milliseconds: 120));
const _kSheetAnim = AnimationStyle(
  duration: Duration(milliseconds: 460),
  reverseDuration: Duration(milliseconds: 280),
  curve: Curves.easeOutCubic,
  reverseCurve: Curves.easeInCubic,
);
