import 'dart:math' as math;
import 'dart:ui' show ImageFilter;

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
        // Bảo vệ tương phản cục bộ ở vùng thanh trạng thái / AppBar khi dùng ảnh cá nhân rõ nét
        if (style.isPersonal && bytes != null)
          Positioned(
            top: 0,
            left: 0,
            right: 0,
            height: MediaQuery.paddingOf(context).top + kToolbarHeight + 20,
            child: DecoratedBox(
              decoration: BoxDecoration(
                gradient: LinearGradient(
                  begin: Alignment.topCenter,
                  end: Alignment.bottomCenter,
                  colors: [scheme.surface.withValues(alpha: 0.65), scheme.surface.withValues(alpha: 0.0)],
                ),
              ),
            ),
          ),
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
    // AppBar luôn trong suốt (kể cả khi cuộn): thân Scaffold đã cắt nội dung ở mép dưới AppBar nên chữ không chồng nhau —
    // trước đây nền gần đặc khi cuộn làm đầu trang đen đi, che mất nền trang trí.
    final local = theme.copyWith(
      scaffoldBackgroundColor: Colors.transparent,
      appBarTheme: theme.appBarTheme.copyWith(backgroundColor: Colors.transparent),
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
      // Giải mã sắc nét theo kích thước màn hình × DPR × zoom, không vượt quá kích thước ảnh gốc.
      final iw = (style.wallpaperW ?? 1440).toDouble(), ih = (style.wallpaperH ?? 1920).toDouble();
      final w = box.maxWidth.isFinite ? box.maxWidth : 400.0, h = box.maxHeight.isFinite ? box.maxHeight : 800.0;
      final contain = style.wallpaperFit == HomeStyle.fitContain;
      final scale = contain ? math.min(w / iw, h / ih) : math.max(w / iw, h / ih);
      final dpr = MediaQuery.devicePixelRatioOf(context);
      final decodeW = (iw * scale * dpr * style.zoom).round().clamp(64, iw.round());
      final align = Alignment(style.alignX, style.alignY);
      Widget imgWidget = Image(
        image: ResizeImage(MemoryImage(bytes), width: decodeW),
        fit: contain ? BoxFit.contain : BoxFit.cover,
        alignment: align,
        gaplessPlayback: true,
        filterQuality: FilterQuality.high,
        excludeFromSemantics: true,
        errorBuilder: (_, _, _) => ColoredBox(color: fallback),
      );
      if (style.zoom > 1.001) {
        imgWidget = Transform.scale(scale: style.zoom, alignment: align, child: imgWidget);
      }
      if (style.blur > 0.1) {
        imgWidget = ImageFiltered(
          imageFilter: ImageFilter.blur(sigmaX: style.blur, sigmaY: style.blur, tileMode: TileMode.mirror),
          child: imgWidget,
        );
      }
      return ColoredBox(
        color: fallback,
        child: ClipRect(child: imgWidget),
      );
    },
  );
}

/// Lớp kính mờ cho AppBar NỔI trên nội dung (SliverAppBar): chỉ hiện khi có nội dung cuộn bên dưới, nền trang trí vẫn thấy
/// qua lớp mờ (thay cho nền gần đặc). Không cuộn → độ mờ 0 → không vẽ BackdropFilter (không tốn GPU).
class ScrolledGlass extends StatefulWidget {
  const ScrolledGlass({super.key});

  @override
  State<ScrolledGlass> createState() => _ScrolledGlassState();
}

class _ScrolledGlassState extends State<ScrolledGlass> {
  ScrollNotificationObserverState? _obs;
  bool under = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _obs?.removeListener(_on);
    _obs = ScrollNotificationObserver.maybeOf(context);
    _obs?.addListener(_on);
  }

  @override
  void dispose() {
    _obs?.removeListener(_on);
    super.dispose();
  }

  void _on(ScrollNotification n) {
    if (n is! ScrollUpdateNotification || !defaultScrollNotificationPredicate(n)) return;
    final u = n.metrics.extentBefore > 0;
    if (u != under && mounted) setState(() => under = u);
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return IgnorePointer(
      child: AnimatedOpacity(
        opacity: under ? 1 : 0,
        duration: const Duration(milliseconds: 220),
        curve: Curves.easeOutCubic,
        child: ClipRect(
          child: BackdropFilter(
            filter: ImageFilter.blur(sigmaX: 18, sigmaY: 18),
            child: ColoredBox(color: scheme.surface.withValues(alpha: 0.45)),
          ),
        ),
      ),
    );
  }
}
