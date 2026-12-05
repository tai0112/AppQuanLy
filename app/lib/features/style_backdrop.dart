import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../core/app_style.dart';
import '../core/motion.dart';
import '../core/theme.dart';
import '../data/home_style.dart';
import '../data/local_store.dart';
import '../providers.dart';

Color seedOf(LocalStore store) => hexColor(store.all(E.appSettings).firstOrNull?['primaryColor'] as String?, AppColors.seeds.first);

/// Độ sáng người dùng chọn (Cài đặt › Giao diện), không tính Midnight.
Brightness userBrightnessOf(BuildContext context, LocalStore store) => switch (store.all(E.appSettings).firstOrNull?['theme']) {
  'light' => Brightness.light,
  'dark' => Brightness.dark,
  _ => MediaQuery.platformBrightnessOf(context),
};

/// Theme của một phong cách NHÁP (xem trước) — cùng resolver với root, không đụng root / thanh trạng thái thật.
ThemeData appThemeFor(BuildContext context, LocalStore store, HomeStyle style) => buildTheme(userBrightnessOf(context, store), seedOf(store), style: style);

/// Lớp nền trang trí đứng yên (preset vẽ tĩnh hoặc ảnh + scrim) phía sau [child], kèm [BackdropSkin] cho thẻ.
/// Dùng chung: mọi route (phạm vi "toàn ứng dụng"), trang chủ (phạm vi trang chủ / vùng chào hỏi) và ô xem trước.
/// Mỗi vùng chỉ một lớp nền; nền đục (ColoredBox) → chuyển trang không lộ trang phía dưới.
class StyleBackdrop extends ConsumerWidget {
  const StyleBackdrop({super.key, required this.style, required this.child, this.strict = false, this.hero = false, this.heroHeight});
  final HomeStyle style;
  final Widget child;

  /// Nền phủ mọi trang → mọi chữ trên nền ≥ 4.5:1.
  final bool strict;

  /// Chỉ vẽ ở vùng chào hỏi (đầu trang), hòa dần vào nền đặc.
  final bool hero;
  final double? heroHeight;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final dark = theme.brightness == Brightness.dark;
    if (!style.decorated) return BackdropSkin(skin: null, child: child);
    Uint8List? bytes;
    if (style.isPersonal) {
      bytes = ref.watch(wallpaperBytesProvider((ref.watch(homeStyleOwnerProvider), style.wallpaperId!))).value;
    }
    final tone = toneFor(style, theme, strict: strict);
    final look = presetLook(style.preset, dark);
    final Widget layer = style.isPersonal
        // Đang đọc / ảnh mất / giải mã lỗi → nền trơn an toàn (không crash, không nháy)
        ? (bytes == null ? ColoredBox(color: scheme.surface) : _Wallpaper(bytes: bytes, style: style, fallback: scheme.surface))
        : (look == null ? ColoredBox(color: scheme.surface) : CustomPaint(painter: PresetPainter(look), child: const SizedBox.expand()));
    final visual = Stack(
      fit: StackFit.expand,
      children: [
        layer,
        if (tone.scrim > 0) ColoredBox(color: scheme.surface.withValues(alpha: tone.scrim)),
      ],
    );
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
    return BackdropSkin(
      skin: skinFor(style.cardStyle, scheme, dark, tone.cardAlpha),
      child: ColoredBox(
        color: scheme.surface,
        child: Stack(
          children: [
            // Một lớp nền, ranh giới vẽ lại riêng: cuộn / số liệu đổi không vẽ lại nền.
            Positioned.fill(
              child: RepaintBoundary(
                child: AnimatedSwitcher(
                  duration: Duration(milliseconds: reduced ? 0 : 420),
                  switchInCurve: Curves.easeOutCubic,
                  child: KeyedSubtree(key: ValueKey('${style.preset}|${style.scope}|${style.wallpaperId}|${bytes != null}|$dark|$hero'), child: backdrop),
                ),
              ),
            ),
            child,
          ],
        ),
      ),
    );
  }
}

/// Khung của MỖI route (router `_page`): phạm vi "toàn ứng dụng" → vẽ nền trang trí đục phía sau trang, Scaffold / AppBar
/// trong suốt (AppBar có nền khi nổi trên nội dung). Phạm vi khác / Classic → trả lại trang y nguyên (nền đặc theo bảng màu).
/// [decorate] = false cho màn cần nền đặc vì chức năng (văn bản pháp lý…).
class AppRouteFrame extends StatefulWidget {
  const AppRouteFrame({super.key, required this.child, this.decorate = true});
  final Widget child;
  final bool decorate;

  @override
  State<AppRouteFrame> createState() => _AppRouteFrameState();
}

class _AppRouteFrameState extends State<AppRouteFrame> {
  /// Bật / tắt lớp nền (đổi phong cách, đăng nhập / đăng xuất đổi tài khoản) làm đổi cấu trúc cây phía trên trang.
  /// GlobalKey giữ nguyên State của trang (ô nhập, cuộn, thao tác đang chờ như đăng nhập) thay vì dựng lại từ đầu.
  final _pageKey = GlobalKey();

  @override
  Widget build(BuildContext context) {
    final child = KeyedSubtree(key: _pageKey, child: widget.child);
    final style = AppStyleTokens.of(context)?.style;
    if (!widget.decorate || style == null || !style.decoratesApp) return child;
    final theme = Theme.of(context);
    final surface = theme.colorScheme.surface;
    final local = theme.copyWith(
      scaffoldBackgroundColor: Colors.transparent,
      appBarTheme: theme.appBarTheme.copyWith(
        backgroundColor: WidgetStateColor.resolveWith((s) => s.contains(WidgetState.scrolledUnder) ? surface.withValues(alpha: 0.94) : Colors.transparent),
      ),
    );
    return StyleBackdrop(
      style: style,
      strict: true,
      child: Theme(data: local, child: child),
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
