// Màu banner toàn ứng dụng (GB01–GB06) + tiện ích màu dùng chung cho bộ chọn màu nâng cao (PC04–PC10).
// Lưu trong AppSettings.menuLayoutJson['banner'] (đồng bộ giữa các máy), GIỮ khoá lạ của bản mới hơn.
import 'dart:convert';
import 'dart:math' as math;

import 'package:flutter/painting.dart';

import '../core/theme.dart';
import 'home_style.dart' show contrastRatio;
import 'local_store.dart';

// ───────────────────────────── Tiện ích màu ─────────────────────────────

/// Đọc HEX người dùng nhập: "#RGB", "RGB", "#RRGGBB", "RRGGBB" (hoa/thường, có khoảng trắng hai đầu). Sai → null.
Color? parseHex(String? input) {
  if (input == null) return null;
  var h = input.trim();
  if (h.startsWith('#')) h = h.substring(1);
  if (!RegExp(r'^([0-9a-fA-F]{3}|[0-9a-fA-F]{6})$').hasMatch(h)) return null;
  if (h.length == 3) h = h.split('').map((c) => '$c$c').join();
  return Color(0xFF000000 | int.parse(h, radix: 16));
}

/// HEX chuẩn hoá "#RRGGBB" (hoa) — null nếu không hợp lệ.
String? normalizeHex(String? input) {
  final c = parseHex(input);
  return c == null ? null : colorHex(c);
}

/// Kênh 0–255 của màu.
(int, int, int) rgbOf(Color c) => ((c.r * 255).round(), (c.g * 255).round(), (c.b * 255).round());

/// RGB (0–255, chặn biên) → màu.
Color colorFromRgb(int r, int g, int b) => Color.fromARGB(255, r.clamp(0, 255), g.clamp(0, 255), b.clamp(0, 255));

/// Độ chói tương đối WCAG 2.x.
double luminanceOf(Color c) => c.computeLuminance();

/// Màu chữ đậm cùng sắc độ (vd hồng pastel → #50283D) — đọc rõ trên nền sáng mà vẫn "ăn" tông.
Color tintedDark(Color c) {
  final h = HSLColor.fromColor(c);
  return h.withLightness(0.2).withSaturation(math.min(h.saturation, 0.35)).toColor();
}

/// Màu chữ phụ đậm cùng sắc độ (vd → #704055).
Color tintedDarkMuted(Color c) {
  final h = HSLColor.fromColor(c);
  return h.withLightness(0.34).withSaturation(math.min(h.saturation, 0.27)).toColor();
}

/// Chọn chữ sáng / tối cho một tập màu nền (các điểm của gradient): lấy ứng viên có tương phản NHỎ NHẤT lớn nhất.
/// Không đổi màu nền. [scrim] = true khi không ứng viên nào đạt [min] → cần lớp phủ mờ dưới chữ.
({Color fg, Color muted, bool dark, bool scrim, double ratio}) pickForeground(List<Color> bgs, {double min = 4.5}) {
  final base = bgs.reduce((a, b) => Color.lerp(a, b, 0.5)!);
  final light = (fg: const Color(0xFFFFFFFF), muted: const Color(0xD9FFFFFF));
  final dark = (fg: tintedDark(base), muted: tintedDarkMuted(base));
  double worst(Color fg) => bgs.map((b) => contrastRatio(fg, b)).reduce(math.min);
  final lr = worst(light.fg), dr = worst(dark.fg);
  final useDark = dr > lr;
  final r = useDark ? dr : lr;
  final pick = useDark ? dark : light;
  return (fg: pick.fg, muted: pick.muted, dark: useDark, scrim: r < min, ratio: r);
}

/// Góc CSS (0 = lên trên, 90 = sang phải, 135 = trái-trên → phải-dưới) → cặp Alignment, kéo giãn để chạm góc khung.
(Alignment, Alignment) angleAlignments(double deg) {
  final rad = deg * math.pi / 180;
  var dx = math.sin(rad), dy = -math.cos(rad);
  final m = math.max(dx.abs(), dy.abs());
  if (m > 0) {
    dx /= m;
    dy /= m;
  }
  return (Alignment(-dx, -dy), Alignment(dx, dy));
}

// ───────────────────────────── Mô hình ─────────────────────────────

/// Kiểu banner toàn app — phiên bản 1. Màu thô (raw) KHÔNG bao giờ bị ghi đè khi tính màu chữ.
class GlobalBannerStyle {
  const GlobalBannerStyle({
    this.mode = theme,
    this.solidHex,
    this.startHex,
    this.endHex,
    this.angleDeg = 135,
    this.contrastPolicy = policyAuto,
    this.extra = const {},
  });

  static const version = 1;
  static const theme = 'theme', solid = 'solid', gradient = 'gradient';
  static const modes = [theme, solid, gradient];

  /// auto = chọn chữ sáng/tối theo WCAG, phủ mờ nếu không đạt; light / dark = ép màu chữ (vẫn phủ mờ nếu thiếu tương phản).
  static const policyAuto = 'auto', policyLight = 'light', policyDark = 'dark';

  final String mode;
  final String? solidHex;
  final String? startHex;
  final String? endHex;
  final double angleDeg;
  final String contrastPolicy;

  /// Khoá lạ (bản mới hơn ghi) — giữ nguyên khi lưu.
  final Map<String, dynamic> extra;

  static const defaults = GlobalBannerStyle();

  /// Gợi ý hồng pastel (PC10).
  static const pastelPink = GlobalBannerStyle(mode: gradient, startHex: '#FADADD', endHex: '#F5B5D2');

  bool get isTheme => mode == theme;

  GlobalBannerStyle copyWith({String? mode, String? solidHex, String? startHex, String? endHex, double? angleDeg, String? contrastPolicy}) => GlobalBannerStyle(
    mode: mode ?? this.mode,
    solidHex: solidHex ?? this.solidHex,
    startHex: startHex ?? this.startHex,
    endHex: endHex ?? this.endHex,
    angleDeg: angleDeg ?? this.angleDeg,
    contrastPolicy: contrastPolicy ?? this.contrastPolicy,
    extra: extra,
  );

  /// Đọc JSON; giá trị sai → về mặc định từng trường (không làm hỏng cả cấu hình). Thiếu màu cần cho chế độ → theme.
  factory GlobalBannerStyle.fromJson(Object? raw) {
    if (raw is! Map) return defaults;
    final m = raw.cast<String, dynamic>();
    final mode = modes.contains(m['mode']) ? m['mode'] as String : theme;
    final solidHex = normalizeHex(m['solidHex'] as String?);
    final startHex = normalizeHex(m['startHex'] as String?);
    final endHex = normalizeHex(m['endHex'] as String?);
    final a = m['angleDeg'];
    final angle = a is num && a.isFinite ? (a.toDouble() % 360 + 360) % 360 : 135.0;
    final policy = [policyAuto, policyLight, policyDark].contains(m['contrastPolicy']) ? m['contrastPolicy'] as String : policyAuto;
    final known = {'v', 'mode', 'solidHex', 'startHex', 'endHex', 'angleDeg', 'contrastPolicy'};
    final valid = switch (mode) {
      solid => solidHex != null,
      gradient => startHex != null && endHex != null,
      _ => true,
    };
    return GlobalBannerStyle(
      mode: valid ? mode : theme,
      solidHex: solidHex,
      startHex: startHex,
      endHex: endHex,
      angleDeg: angle,
      contrastPolicy: policy,
      extra: {
        for (final e in m.entries)
          if (!known.contains(e.key)) e.key: e.value,
      },
    );
  }

  Map<String, dynamic> toJson() => {
    ...extra,
    'v': version,
    'mode': mode,
    if (solidHex != null) 'solidHex': solidHex,
    if (startHex != null) 'startHex': startHex,
    if (endHex != null) 'endHex': endHex,
    'angleDeg': angleDeg,
    'contrastPolicy': contrastPolicy,
  };

  /// Chuyển "Màu thẻ số dư" cũ (home.heroColor) → gradient tương đương heroGradient cũ; null / sai → theme.
  static GlobalBannerStyle fromLegacyHero(String? heroColor) {
    final c = parseHex(heroColor);
    if (c == null || heroColor!.trim().length != 7) return defaults;
    final base = whiteReadable(heroOf(c));
    return GlobalBannerStyle(mode: gradient, startHex: colorHex(base), endHex: colorHex(whiteReadable(accentOf(base, light: -0.08))));
  }

  @override
  bool operator ==(Object other) => other is GlobalBannerStyle && jsonEncode(toJson()) == jsonEncode(other.toJson());
  @override
  int get hashCode => jsonEncode(toJson()).hashCode;
}

// ───────────────────────────── Token ─────────────────────────────

/// Bộ màu đã tính cho mọi banner tổng quan (GB03). Màn hình chỉ dùng token, không tự tính.
class BannerTokens {
  const BannerTokens({
    required this.gradient,
    required this.raw,
    required this.foreground,
    required this.mutedForeground,
    required this.insetSurface,
    required this.icon,
    required this.border,
    required this.scrim,
    required this.darkText,
  });

  /// Gradient hiển thị (đã gồm lớp phủ nếu cần).
  final LinearGradient gradient;

  /// Màu thô người dùng chọn (không bị đổi).
  final List<Color> raw;
  final Color foreground;
  final Color mutedForeground;

  /// Nền ô / chip lồng trong banner.
  final Color insetSurface;
  final Color icon;
  final Color border;

  /// Lớp phủ đã trộn vào nền khi không màu chữ nào đạt tương phản; null = không cần.
  final Color? scrim;
  final bool darkText;

  Color get fill => gradient.colors.first;
  BoxDecoration decoration({BorderRadius? radius}) => BoxDecoration(gradient: gradient, borderRadius: radius);
}

/// Tính token banner (một nguồn duy nhất). Kết quả được nhớ — gọi mỗi khung hình không tốn.
class GlobalBannerResolver {
  static final _cache = <String, BannerTokens>{};

  static BannerTokens resolve(GlobalBannerStyle style, Color primary) {
    final key = '${jsonEncode(style.toJson())}|${primary.toARGB32()}';
    if (_cache.length > 64) _cache.clear();
    return _cache[key] ??= _resolve(style, primary);
  }

  static BannerTokens _resolve(GlobalBannerStyle s, Color primary) {
    final (begin, end) = angleAlignments(s.angleDeg);
    final List<Color> colors;
    switch (s.mode) {
      case GlobalBannerStyle.solid:
        final c = parseHex(s.solidHex)!;
        colors = [c, c];
      case GlobalBannerStyle.gradient:
        colors = [parseHex(s.startHex)!, parseHex(s.endHex)!];
      default:
        // Theo chủ đề: y hệt thẻ số dư trước đây (màu chủ đạo làm đậm → chữ trắng AA).
        final base = whiteReadable(heroOf(primary));
        colors = [base, whiteReadable(accentOf(base, light: -0.08))];
    }
    final samples = [colors.first, Color.lerp(colors.first, colors.last, 0.5)!, colors.last];
    var p = pickForeground(samples);
    if (s.contrastPolicy != GlobalBannerStyle.policyAuto) {
      final wantDark = s.contrastPolicy == GlobalBannerStyle.policyDark;
      if (wantDark != p.dark) {
        final base = samples[1];
        final fg = wantDark ? tintedDark(base) : const Color(0xFFFFFFFF);
        final r = samples.map((b) => contrastRatio(fg, b)).reduce(math.min);
        p = (fg: fg, muted: wantDark ? tintedDarkMuted(base) : const Color(0xD9FFFFFF), dark: wantDark, scrim: r < 4.5, ratio: r);
      }
    }
    final fg = p.fg;
    // Không màu chữ nào đạt: phủ một lớp mờ lên nền HIỂN THỊ (màu thô vẫn giữ nguyên trong cấu hình).
    final scrim = p.scrim ? (p.dark ? const Color(0x66FFFFFF) : const Color(0x59000000)) : null;
    final shown = scrim == null ? colors : [for (final c in colors) Color.alphaBlend(scrim, c)];
    return BannerTokens(
      gradient: LinearGradient(colors: shown, begin: begin, end: end),
      raw: colors,
      foreground: fg,
      mutedForeground: p.muted,
      insetSurface: fg.withValues(alpha: p.dark ? 0.10 : 0.16),
      icon: fg,
      border: fg.withValues(alpha: p.dark ? 0.16 : 0.22),
      scrim: scrim,
      darkText: p.dark,
    );
  }
}

// ───────────────────────────── Lưu trữ ─────────────────────────────

/// Đọc / ghi banner toàn app. Chưa có khoá 'banner' → suy từ heroColor cũ (thuần, lặp lại bao nhiêu lần cũng cùng kết quả).
class GlobalBannerRepo {
  static String? _rawKey;
  static GlobalBannerStyle _rawVal = GlobalBannerStyle.defaults;

  static Map<String, dynamic> _data(LocalStore store) {
    try {
      final v = jsonDecode(store.all(E.appSettings).firstOrNull?['menuLayoutJson'] as String? ?? '{}');
      return v is Map ? v.cast<String, dynamic>() : {};
    } catch (_) {
      return {};
    }
  }

  static GlobalBannerStyle fromData(Map<String, dynamic> data) {
    if (data['banner'] is Map) return GlobalBannerStyle.fromJson(data['banner']);
    final home = data['home'];
    return GlobalBannerStyle.fromLegacyHero(home is Map ? home['heroColor'] as String? : null);
  }

  /// Nhớ theo chuỗi JSON gốc → không giải mã lại mỗi lần dựng.
  static GlobalBannerStyle of(LocalStore store) {
    final raw = store.all(E.appSettings).firstOrNull?['menuLayoutJson'] as String?;
    if (raw == _rawKey && _rawKey != null) return _rawVal;
    _rawKey = raw;
    return _rawVal = fromData(_data(store));
  }

  /// Ghi một lần (gộp vào JSON hiện có, giữ mọi khoá khác).
  static void save(LocalStore store, GlobalBannerStyle style) {
    final s = store.all(E.appSettings).firstOrNull ?? {};
    final data = _data(store);
    store.put(E.appSettings, {
      ...s,
      'menuLayoutJson': jsonEncode({...data, 'banner': style.toJson()}),
    });
  }
}
