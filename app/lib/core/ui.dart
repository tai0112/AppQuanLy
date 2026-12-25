import 'dart:async';
import 'dart:typed_data';
import 'dart:ui' show PointerDeviceKind;

import 'package:animations/animations.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_animate/flutter_animate.dart';

import 'icons.dart';
import 'app_style.dart';
import 'theme.dart';
import 'motion.dart';
import 'open_drafts.dart';
import '../features/color_picker.dart' show CustomColorButton;

/// Khung bấm có hiệu ứng thu nhỏ + rung nhẹ, dùng cho mọi nút/thẻ để bấm "mượt".
class Pressable extends StatefulWidget {
  const Pressable({super.key, required this.child, this.onTap, this.onLongPress, this.scale = 0.92, this.haptic = true});
  final Widget child;
  final VoidCallback? onTap;
  final VoidCallback? onLongPress;
  final double scale;
  final bool haptic;

  @override
  State<Pressable> createState() => _PressableState();
}

class _PressableState extends State<Pressable> {
  bool _down = false;
  bool _hover = false;
  double _downScale = 1, _hoverScale = 1;

  /// Mức lún / nhô tính theo kích thước thật của khối (đo lúc bấm, không tốn thêm khi dựng):
  /// nút nhỏ lún rõ, khối lớn (ô thời gian, nút rộng cả màn) chỉ lún vài px → không còn cảm giác "giật".
  void _measure() {
    final size = context.size;
    final d = size == null ? 0.0 : (size.width > size.height ? size.width : size.height);
    _downScale = d <= 0 ? widget.scale : (1 - 7 / d).clamp(widget.scale, 0.985);
    _hoverScale = d <= 0 ? 1.03 : (1 + 3 / d).clamp(1.0, 1.03);
  }

  void _set(bool v) {
    if (v) _measure();
    if (_down != v) setState(() => _down = v);
  }

  @override
  Widget build(BuildContext context) {
    final enabled = widget.onTap != null || widget.onLongPress != null;
    // Trên trình duyệt/máy tính: rê chuột vào sẽ nhô lên nhẹ; bấm sẽ lún xuống.
    return MouseRegion(
      cursor: enabled ? SystemMouseCursors.click : MouseCursor.defer,
      onEnter: enabled
          ? (_) => setState(() {
              _measure();
              _hover = true;
            })
          : null,
      onExit: enabled ? (_) => setState(() => _hover = false) : null,
      child: _gesture(enabled),
    );
  }

  Widget _gesture(bool enabled) {
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTapDown: enabled ? (_) => _set(true) : null,
      onTapUp: enabled ? (_) => _set(false) : null,
      onTapCancel: enabled ? () => _set(false) : null,
      onTap: widget.onTap == null
          ? null
          : () {
              if (widget.haptic) Haptic.selectionClick();
              widget.onTap!();
            },
      onLongPress: widget.onLongPress == null
          ? null
          : () {
              Haptic.mediumImpact();
              widget.onLongPress!();
            },
      child: AnimatedScale(
        scale: _down ? _downScale : (_hover ? _hoverScale : 1),
        duration: Motion.d(context, Duration(milliseconds: _down ? 90 : 260)),
        curve: _down ? Curves.easeOut : Curves.easeOutBack,
        child: widget.child, // chỉ lún nhẹ, không làm mờ/nháy
      ),
    );
  }
}

/// Vai trò bề mặt của một thẻ.
/// - [auto]: tự nhận — nằm trong thẻ khác thì là phần nhúng, không thì là thẻ độc lập (mặc định, tương thích cũ).
/// - [standalone]: luôn là thẻ riêng (có nền / viền / bóng theo kiểu thẻ).
/// - [embedded]: phần nằm trong một bề mặt cha (dòng trong nhóm) — không vẽ thêm lớp nền, viền, bóng.
enum SurfaceRole { auto, standalone, embedded }

/// Đánh dấu "đang ở trong một bề mặt" (thẻ / nhóm) để thẻ con không vẽ chồng thêm một lớp nền nữa
/// (lớp nền mờ chồng lên lớp nền mờ = mảng bo góc nổi lên từng dòng, nhất là kiểu thẻ mềm / kính).
class SurfaceScope extends InheritedWidget {
  const SurfaceScope({super.key, required this.fill, required super.child});

  /// Màu ĐẶC tương đương bề mặt cha (đã trộn lên nền trang) — dùng làm màu chuyển cảnh khi dòng "biến hình",
  /// để không bao giờ lộ nền trong suốt / màn cũ giữa chừng.
  final Color fill;

  /// Hộp thoại / bảng / trang mở ra là route mới (nằm ngoài cây của thẻ) → tự là bề mặt mới, không bị coi là "nhúng".
  static SurfaceScope? maybeOf(BuildContext context) => context.dependOnInheritedWidgetOfExactType<SurfaceScope>();

  @override
  bool updateShouldNotify(SurfaceScope old) => old.fill != fill;
}

/// Vai trò hiệu lực: [SurfaceRole.auto] → nhúng nếu đang nằm trong một [SurfaceScope] (và màu không chỉ định riêng).
bool surfaceEmbedded(BuildContext context, SurfaceRole role, {bool explicitColor = false}) {
  if (role == SurfaceRole.embedded) return true;
  if (role == SurfaceRole.standalone || explicitColor) return false;
  return SurfaceScope.maybeOf(context) != null;
}

/// Thẻ bo góc có thể bấm. Trong một thẻ khác ([SurfaceRole.auto]) thì thành phần nhúng: không nền / viền / bóng riêng.
class AppCard extends StatelessWidget {
  const AppCard({super.key, required this.child, this.onTap, this.padding = const EdgeInsets.all(16), this.color, this.gradient, this.role = SurfaceRole.auto});
  final Widget child;
  final VoidCallback? onTap;
  final EdgeInsetsGeometry padding;
  final Color? color;
  final Gradient? gradient;
  final SurfaceRole role;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final dark = theme.brightness == Brightness.dark;
    final embedded = surfaceEmbedded(context, role, explicitColor: color != null || gradient != null);
    final Widget card;
    if (embedded) {
      // Thẻ lồng trong thẻ: bề mặt cha đã có nền — chỉ giữ bố cục / bo góc, không chồng thêm lớp nền mờ
      card = Padding(
        padding: padding,
        child: Material(type: MaterialType.transparency, child: child),
      );
    } else {
      // Trang đã cá nhân hóa: thẻ mềm / kính nhẹ (chỉ thẻ nền mặc định; thẻ có màu / gradient riêng giữ nguyên)
      final skin = gradient == null && color == null ? BackdropSkin.of(context) : null;
      final bg = gradient == null ? (color ?? skin?.cardColor ?? cardBaseOf(scheme, dark)) : null;
      final solid = AppStyleTokens.solidOf(context);
      card = Container(
        padding: padding,
        decoration: BoxDecoration(
          color: bg,
          gradient: gradient,
          borderRadius: BorderRadius.circular(AppRadius.lg),
          // Tối: viền sáng rất mảnh tạo chiều sâu; sáng: bóng mềm
          border: skin?.cardBorder ?? (dark ? Border.all(color: Colors.white.withValues(alpha: 0.05)) : null),
          boxShadow: dark || (skin?.flat ?? false)
              ? null
              : [BoxShadow(color: scheme.primary.withValues(alpha: 0.06), blurRadius: 24, offset: const Offset(0, 8))],
        ),
        child: Material(
          type: MaterialType.transparency,
          child: SurfaceScope(fill: Color.alphaBlend(bg ?? gradient!.colors.first, solid), child: child),
        ),
      );
    }
    return onTap == null ? card : Pressable(onTap: onTap, scale: 0.98, child: card);
  }
}

/// Icon tròn màu của danh mục / tài khoản.
class CircleIcon extends StatelessWidget {
  const CircleIcon({super.key, required this.icon, required this.color, this.size = 44});
  final String? icon;
  final Color color;
  final double size;

  @override
  Widget build(BuildContext context) => Container(
    width: size,
    height: size,
    decoration: BoxDecoration(color: color.withValues(alpha: 0.15), borderRadius: BorderRadius.circular(size * 0.34)),
    child: Icon(iconOf(icon), color: color, size: size * 0.52),
  );
}

/// Số tiền chạy (đếm lên) khi thay đổi.
/// Công tắc nhỏ dạng viên thuốc, nền trượt mượt sang lựa chọn đang bật. [labels] có thể bỏ trống để chỉ hiện icon.
class PillToggle<T> extends StatelessWidget {
  const PillToggle({
    super.key,
    required this.value,
    required this.values,
    required this.icons,
    this.labels,
    this.tips,
    this.colors,
    this.itemWidth,
    required this.onChanged,
  });
  final double? itemWidth;
  final T value;
  final List<T> values;
  final List<IconData> icons;
  final List<String>? labels;

  /// Chữ gợi ý khi nhấn giữ (dùng khi chỉ hiện biểu tượng).
  final List<String>? tips;
  final List<Color>? colors;
  final ValueChanged<T> onChanged;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final w = itemWidth ?? (labels == null ? 34.0 : 74.0);
    const h = 30.0;
    final idx = values.indexOf(value);
    final active = colors?[idx] ?? scheme.primary;
    return Container(
      padding: const EdgeInsets.all(3),
      decoration: BoxDecoration(color: scheme.surfaceContainerHighest, borderRadius: BorderRadius.circular(12)),
      child: Stack(
        children: [
          AnimatedPositioned(
            duration: const Duration(milliseconds: 260),
            curve: Curves.easeOutBack,
            left: idx * w,
            top: 0,
            width: w,
            height: h,
            child: AnimatedContainer(
              duration: const Duration(milliseconds: 260),
              decoration: BoxDecoration(color: active, borderRadius: BorderRadius.circular(9)),
            ),
          ),
          Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              for (final (i, v) in values.indexed)
                Tooltip(
                  message: tips?[i] ?? labels?[i] ?? '',
                  child: GestureDetector(
                    behavior: HitTestBehavior.opaque,
                    onTap: () {
                      if (v != value) Haptic.selectionClick();
                      onChanged(v);
                    },
                    child: SizedBox(
                      width: w,
                      height: h,
                      child: AnimatedScale(
                        scale: v == value ? 1 : 0.9,
                        duration: const Duration(milliseconds: 220),
                        child: FittedBox(
                          fit: BoxFit.scaleDown,
                          child: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Icon(icons[i], size: 16, color: v == value ? Colors.white : scheme.onSurfaceVariant),
                              if (labels != null) ...[
                                const SizedBox(width: 4),
                                Text(
                                  labels![i],
                                  style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700, color: v == value ? Colors.white : scheme.onSurfaceVariant),
                                ),
                              ],
                            ],
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
            ],
          ),
        ],
      ),
    );
  }
}

/// Thanh chọn chia đều toàn chiều ngang: nền trượt màu theo mục đang chọn (có bóng nhẹ), mỗi mục có biểu tượng + chữ,
/// tuỳ chọn số đếm nhỏ. Khoảng cách giữa các mục đều, chữ không bị ép sát nhau như [PillToggle].
class SegmentTabs<T> extends StatelessWidget {
  const SegmentTabs({
    super.key,
    required this.value,
    required this.values,
    required this.labels,
    required this.icons,
    required this.onChanged,
    this.colors,
    this.counts,
    this.height = 52,
    this.vertical = false,
  });
  final T value;
  final List<T> values;
  final List<String> labels;
  final List<IconData> icons;
  final List<Color>? colors;

  /// Số đếm hiện dưới / cạnh chữ (VD số danh mục).
  final List<int>? counts;
  final double height;

  /// true: biểu tượng trên, chữ dưới (hợp với 4 mục trên màn hẹp).
  final bool vertical;
  final ValueChanged<T> onChanged;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final dark = Theme.of(context).brightness == Brightness.dark;
    final idx = values.indexOf(value).clamp(0, values.length - 1);
    final active = colors?[idx] ?? scheme.primary;
    const pad = 4.0;
    return Container(
      height: height,
      padding: const EdgeInsets.all(pad),
      decoration: BoxDecoration(
        color: dark ? scheme.surfaceContainerHigh : scheme.surfaceContainerHighest.withValues(alpha: 0.7),
        borderRadius: BorderRadius.circular(16),
      ),
      child: LayoutBuilder(
        builder: (context, box) {
          final w = box.maxWidth / values.length;
          return Stack(
            children: [
              AnimatedPositioned(
                duration: const Duration(milliseconds: 320),
                curve: Curves.easeOutCubic,
                left: idx * w,
                top: 0,
                bottom: 0,
                width: w,
                child: AnimatedContainer(
                  duration: const Duration(milliseconds: 320),
                  curve: Curves.easeOutCubic,
                  decoration: BoxDecoration(
                    gradient: LinearGradient(begin: Alignment.topLeft, end: Alignment.bottomRight, colors: [Color.lerp(active, Colors.white, 0.12)!, active]),
                    borderRadius: BorderRadius.circular(12),
                    boxShadow: [BoxShadow(color: active.withValues(alpha: 0.35), blurRadius: 10, offset: const Offset(0, 3))],
                  ),
                ),
              ),
              Row(
                children: [
                  for (final (i, v) in values.indexed)
                    Expanded(
                      child: GestureDetector(
                        behavior: HitTestBehavior.opaque,
                        onTap: () {
                          if (v != value) Haptic.selectionClick();
                          onChanged(v);
                        },
                        child: _segment(context, i, v == value, colors?[i] ?? scheme.primary),
                      ),
                    ),
                ],
              ),
            ],
          );
        },
      ),
    );
  }

  Widget _segment(BuildContext context, int i, bool sel, Color color) {
    final scheme = Theme.of(context).colorScheme;
    final fg = sel ? Colors.white : scheme.onSurfaceVariant;
    final icon = AnimatedScale(
      scale: sel ? 1.08 : 1,
      duration: const Duration(milliseconds: 260),
      curve: Curves.easeOutBack,
      child: Icon(icons[i], size: vertical ? 18 : 17, color: sel ? Colors.white : color),
    );
    final label = AnimatedDefaultTextStyle(
      duration: const Duration(milliseconds: 220),
      style: TextStyle(
        fontSize: 12.5,
        fontWeight: sel ? FontWeight.w800 : FontWeight.w600,
        color: fg,
        fontFamily: DefaultTextStyle.of(context).style.fontFamily,
      ),
      child: Text(counts == null ? labels[i] : '${labels[i]} · ${counts![i]}', maxLines: 1),
    );
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 4),
      child: Center(
        child: FittedBox(
          fit: BoxFit.scaleDown,
          child: vertical
              ? Column(mainAxisSize: MainAxisSize.min, children: [icon, const SizedBox(height: 3), label])
              : Row(mainAxisSize: MainAxisSize.min, children: [icon, const SizedBox(width: 6), label]),
        ),
      ),
    );
  }
}

/// Số tiền chạy (đếm lên/xuống) khi thay đổi.
class AnimatedAmount extends StatelessWidget {
  const AnimatedAmount({super.key, required this.value, required this.format, this.style, this.textAlign});
  final double value;
  final String Function(double) format;
  final TextStyle? style;
  final TextAlign? textAlign;

  @override
  Widget build(BuildContext context) => CountText(values: [value], text: (v) => format(v[0]), style: style, textAlign: textAlign, countUp: true);
}

/// Chữ có chứa một hay nhiều con số: mỗi khi số đổi thì chạy mượt từ giá trị cũ sang giá trị mới
/// Lần đầu hiện: hiện ngay giá trị cuối (số trong danh sách không "nhảy" khi mở màn / cuộn);
/// chỉ các số tổng quan trọng bật [countUp] mới đếm từ 0 lên — và không đếm khi phần tử xuất hiện do đang cuộn.
class CountText extends StatefulWidget {
  const CountText({super.key, required this.values, required this.text, this.style, this.textAlign, this.maxLines, this.overflow, this.countUp = false});
  final bool countUp;
  final List<double> values;
  final String Function(List<double> v) text;
  final TextStyle? style;
  final TextAlign? textAlign;
  final int? maxLines;
  final TextOverflow? overflow;

  static const duration = Duration(milliseconds: 900);

  @override
  State<CountText> createState() => _CountTextState();
}

class _CountTextState extends State<CountText> with SingleTickerProviderStateMixin {
  late final _c = AnimationController(vsync: this, duration: CountText.duration);
  late final _anim = CurvedAnimation(parent: _c, curve: Curves.easeOutCubic);
  late List<double> _from = List.filled(widget.values.length, 0);
  late List<double> _to = widget.values;

  @override
  void initState() {
    super.initState();
    _c.value = 1; // mặc định: hiện ngay giá trị cuối
  }

  bool _decided = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_decided) return;
    _decided = true;
    final scrolling = Scrollable.maybeOf(context)?.position.isScrollingNotifier.value ?? false;
    if (widget.countUp && !scrolling && !Motion.of(context)) _c.forward(from: 0);
  }

  @override
  void didUpdateWidget(CountText old) {
    super.didUpdateWidget(old);
    if (!_same(widget.values, _to)) {
      final cur = _current();
      _from = List.generate(widget.values.length, (i) => i < cur.length ? cur[i] : 0);
      _to = widget.values;
      if (Motion.of(context)) {
        _c.value = 1; // giảm chuyển động: đổi số ngay
      } else {
        _c.forward(from: 0);
      }
    }
  }

  static bool _same(List<double> a, List<double> b) {
    if (a.length != b.length) return false;
    for (var i = 0; i < a.length; i++) {
      if (a[i] != b[i]) return false;
    }
    return true;
  }

  List<double> _current() {
    final t = _anim.value;
    return [for (var i = 0; i < _to.length; i++) _from[i] + (_to[i] - _from[i]) * t];
  }

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AnimatedBuilder(
    animation: _anim,
    builder: (context, _) => Text(
      widget.text(_c.isCompleted ? _to : _current()),
      // Chữ số cùng độ rộng → số chạy mượt, không bị rung ngang.
      style: (widget.style ?? const TextStyle()).copyWith(fontFeatures: const [FontFeature.tabularFigures()]),
      textAlign: widget.textAlign,
      maxLines: widget.maxLines,
      overflow: widget.overflow,
    ),
  );
}

class EmptyState extends StatelessWidget {
  const EmptyState({super.key, required this.icon, required this.title, this.subtitle, this.action, this.compact = false});
  final IconData icon;
  final String title;
  final String? subtitle;
  final Widget? action;

  /// Gọn (một hàng icon + chữ, ít khoảng trống) — dùng dưới lịch / trong danh sách ngắn.
  final bool compact;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    if (compact) {
      return Padding(
        padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 12),
        child: Row(
          children: [
            Container(
              padding: const EdgeInsets.all(10),
              decoration: BoxDecoration(color: scheme.primaryContainer.withValues(alpha: 0.5), shape: BoxShape.circle),
              child: Icon(icon, size: 22, color: scheme.primary),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(title, style: const TextStyle(fontWeight: FontWeight.w700)),
                  if (subtitle != null) Text(subtitle!, style: TextStyle(fontSize: 12, color: scheme.onSurfaceVariant)),
                ],
              ),
            ),
            ?action,
          ],
        ),
      );
    }
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(32),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Container(
              padding: const EdgeInsets.all(22),
              decoration: BoxDecoration(color: scheme.primaryContainer.withValues(alpha: 0.5), shape: BoxShape.circle),
              child: Icon(icon, size: 40, color: scheme.primary),
            ).fx().scale(duration: 400.ms, curve: Curves.easeOutBack),
            const SizedBox(height: 16),
            Text(title, style: Theme.of(context).textTheme.titleMedium, textAlign: TextAlign.center),
            if (subtitle != null) ...[
              const SizedBox(height: 6),
              Text(
                subtitle!,
                style: TextStyle(color: scheme.onSurfaceVariant),
                textAlign: TextAlign.center,
              ),
            ],
            if (action != null) ...[const SizedBox(height: 16), action!],
          ],
        ),
      ),
    );
  }
}

class SectionTitle extends StatelessWidget {
  const SectionTitle(this.title, {super.key, this.trailing, this.onTap});
  final String title;
  final Widget? trailing;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final row = Padding(
      padding: const EdgeInsets.fromLTRB(4, 14, 4, 6),
      child: Row(
        children: [
          Expanded(
            child: Text(title, style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w700)),
          ),
          if (trailing != null)
            if (BackdropSkin.decorated(context) && BackdropSkin.of(context) != null)
              DecoratedBox(
                decoration: ShapeDecoration(color: BackdropSkin.of(context)!.chipColor, shape: const StadiumBorder()),
                child: trailing!,
              )
            else
              trailing!,
        ],
      ),
    );
    if (onTap == null) return row;
    return Semantics(
      button: true,
      label: title,
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(10),
        child: row,
      ),
    );
  }
}

/// Hiệu ứng xuất hiện so le cho phần tử danh sách.
extension StaggerX on Widget {
  /// Cô lập vùng vẽ lại: hiệu ứng lặp liên tục chỉ vẽ lại đúng widget này, không kéo cả màn hình vẽ theo.
  Widget isolated() => RepaintBoundary(child: this);

  /// Gắn key ở lớp ngoài cùng (cần cho danh sách kéo-thả khi đã bọc hiệu ứng).
  Widget withKey(Key key) => KeyedSubtree(key: key, child: this);

  /// Hiệu ứng xuất hiện lần lượt. Phần tử được dựng do người dùng đang CUỘN thì hiện ngay (không chạy lại hiệu ứng)
  /// — tránh cảnh cuộn lên xuống mà các thẻ cứ nhảy lại, tốn khung hình.
  /// [slow] = nhịp chậm, nhẹ nhàng hơn (vd màn Giao dịch): mỗi phần tử trễ hơn, hiện lâu hơn, bắt đầu sau một nhịp ngắn.
  Widget stagger(int index, {bool slow = false}) => _Stagger(index: index, slow: slow, child: this);
}

class _Stagger extends StatefulWidget {
  const _Stagger({required this.index, required this.child, this.slow = false});
  final int index;
  final Widget child;
  final bool slow;

  @override
  State<_Stagger> createState() => _StaggerState();
}

class _StaggerState extends State<_Stagger> {
  bool? _play;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    // Quyết định MỘT lần khi gắn vào cây: bất kỳ vùng cuộn bao ngoài nào đang cuộn → không chạy hiệu ứng.
    // (Lưới/danh sách con không cuộn nằm trong trang cuộn: phải xét cả các Scrollable phía trên, không chỉ cái gần nhất.)
    _play ??= !_anyAncestorScrolling();
  }

  bool _anyAncestorScrolling() {
    var s = Scrollable.maybeOf(context);
    for (var depth = 0; s != null && depth < 8; depth++) {
      if (s.position.isScrollingNotifier.value) return true;
      s = Scrollable.maybeOf(s.context);
    }
    return false;
  }

  @override
  Widget build(BuildContext context) {
    if (_play != true || Motion.of(context)) return widget.child;
    final slow = widget.slow;
    final d = slow ? (120 + 90 * (widget.index % 12)).ms : (60 * (widget.index % 12)).ms;
    final fade = slow ? 600.ms : 450.ms;
    final move = slow ? 700.ms : 500.ms;
    return widget.child
        .fx()
        .fadeIn(duration: fade, delay: d)
        .slideY(begin: slow ? 0.18 : 0.25, end: 0, duration: move, delay: d, curve: Curves.easeOutCubic)
        .scaleXY(begin: 0.94, end: 1, duration: move, delay: d, curve: Curves.easeOutBack);
  }
}

/// Chọn màu: một hàng cuộn ngang, chấm nhỏ, màu đang chọn có dấu tích.
class ColorPickerRow extends StatelessWidget {
  const ColorPickerRow({super.key, required this.value, required this.onChanged, this.size = 30});
  final Color value;
  final ValueChanged<Color> onChanged;
  final double size;

  @override
  Widget build(BuildContext context) => SizedBox(
    height: size + 8,
    child: ListView(
      scrollDirection: Axis.horizontal,
      children: [
        for (final c in AppColors.palette)
          Padding(
            padding: const EdgeInsets.only(right: 10),
            child: Pressable(
              onTap: () => onChanged(c),
              child: AnimatedContainer(
                duration: const Duration(milliseconds: 220),
                curve: Curves.easeOutCubic,
                width: c.toARGB32() == value.toARGB32() ? size + 6 : size,
                height: c.toARGB32() == value.toARGB32() ? size + 6 : size,
                decoration: BoxDecoration(
                  color: c,
                  shape: BoxShape.circle,
                  boxShadow: c.toARGB32() == value.toARGB32() ? [BoxShadow(color: c.withValues(alpha: 0.5), blurRadius: 8)] : null,
                ),
                child: c.toARGB32() == value.toARGB32()
                    // Màu nhạt (vd hồng nhạt) → dấu ✓ tối để vẫn nhìn rõ
                    ? Icon(Icons.check_rounded, color: c.computeLuminance() > 0.5 ? Colors.black87 : Colors.white, size: 18)
                    : null,
              ),
            ),
          ),
        // Màu tuỳ chỉnh (bộ chọn nâng cao): đang chọn màu ngoài bảng → hiện ngay trong nút
        Padding(
          padding: const EdgeInsets.only(right: 10),
          child: Center(
            child: CustomColorButton(value: value, onChanged: onChanged, size: size, selected: !AppColors.palette.any((c) => c.toARGB32() == value.toARGB32())),
          ),
        ),
      ],
    ),
  );
}

/// Nhóm trường trong form: tiêu đề nhỏ + thẻ bo góc, các dòng ngăn bằng đường mảnh.
class FormSection extends StatelessWidget {
  const FormSection({super.key, this.title, required this.children, this.padding = const EdgeInsets.symmetric(horizontal: 14, vertical: 4)});
  final String? title;
  final List<Widget> children;
  final EdgeInsetsGeometry padding;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (title != null)
          Padding(
            padding: const EdgeInsets.fromLTRB(6, 18, 6, 8),
            child: Text(
              title!.toUpperCase(),
              style: TextStyle(fontSize: 12, letterSpacing: 0.8, fontWeight: FontWeight.w700, color: scheme.onSurfaceVariant),
            ),
          ),
        AppCard(
          padding: padding,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              for (final (i, c) in children.indexed) ...[if (i > 0) Divider(height: 1, color: scheme.outlineVariant.withValues(alpha: 0.5)), c],
            ],
          ),
        ),
      ],
    );
  }
}

/// Ô nhập không nền, dùng bên trong FormSection.
/// [label] (tuỳ chọn): nhãn nổi giữ nghĩa sau khi đã nhập (mặc định chỉ có gợi ý như trước).
/// Không viền ở mọi trạng thái (kể cả khi focus) — thẻ FormSection đã là bề mặt của trường, tránh viền kép.
class SectionField extends StatelessWidget {
  const SectionField({
    super.key,
    required this.controller,
    required this.hint,
    this.label,
    this.icon,
    this.keyboardType,
    this.maxLines = 1,
    this.style,
    this.inputFormatters,
    this.textInputAction,
    this.focusNode,
    this.onSubmitted,
  });
  final List<TextInputFormatter>? inputFormatters;
  final TextEditingController controller;
  final String hint;
  final String? label;
  final IconData? icon;
  final TextInputType? keyboardType;
  final int maxLines;
  final TextStyle? style;
  final TextInputAction? textInputAction;
  final FocusNode? focusNode;
  final ValueChanged<String>? onSubmitted;

  @override
  Widget build(BuildContext context) => TextField(
    controller: controller,
    focusNode: focusNode,
    keyboardType: keyboardType,
    inputFormatters: inputFormatters,
    textInputAction: textInputAction,
    onSubmitted: onSubmitted,
    maxLines: maxLines,
    minLines: 1,
    style: style,
    decoration: InputDecoration(
      hintText: hint,
      labelText: label,
      filled: false,
      border: InputBorder.none,
      enabledBorder: InputBorder.none,
      focusedBorder: InputBorder.none,
      contentPadding: const EdgeInsets.symmetric(vertical: 14),
      prefixIcon: icon == null ? null : Icon(icon, size: 22),
    ),
  );
}

/// Hỏi "Bỏ thay đổi?" khi rời form đang sửa dở (back / vuốt / nút đóng) — chỉ khi THẬT SỰ đã đổi (FM32/FM33).
/// [signature]: chuỗi tóm tắt giá trị form; khác lúc mở = đang sửa. [listen]: các controller ô nhập (gõ chữ không rebuild trang).
/// Chưa đổi gì → không chặn (vẫn vuốt về được). Lưu xong: `await key.currentState!.release()` rồi mới pop.
class DirtyGuard extends StatefulWidget {
  const DirtyGuard({super.key, required this.signature, required this.child, this.listen = const [], this.message = 'Thay đổi chưa được lưu.'});
  final String Function() signature;
  final List<Listenable> listen;
  final String message;
  final Widget child;

  @override
  State<DirtyGuard> createState() => DirtyGuardState();
}

class DirtyGuardState extends State<DirtyGuard> {
  late final String _initial = widget.signature();
  late bool _dirty = false;
  bool _released = false;

  bool get dirty => !_released && widget.signature() != _initial;

  void _recheck() {
    final d = dirty;
    if (d != _dirty && mounted) setState(() => _dirty = d);
  }

  /// Gỡ chặn (sau khi lưu / xoá) và đợi khung hình áp dụng — sau đó pop không bị hỏi.
  Future<void> release() async {
    if (!mounted) return;
    setState(() => _released = true);
    await WidgetsBinding.instance.endOfFrame;
  }

  @override
  void initState() {
    super.initState();
    OpenDrafts.add(this, () => dirty); // thao tác widget tới khi form đang mở → biết có nháp không
    for (final l in widget.listen) {
      l.addListener(_recheck);
    }
  }

  @override
  void dispose() {
    OpenDrafts.remove(this);
    for (final l in widget.listen) {
      l.removeListener(_recheck);
    }
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    _dirty = dirty; // trang cha rebuild (đổi chip / ngày…) → tính lại
    return PopScope(
      canPop: !_dirty,
      onPopInvokedWithResult: (didPop, _) async {
        if (didPop) return;
        final discard = await showDialog<bool>(
          context: context,
          builder: (ctx) => AlertDialog(
            title: const Text('Bỏ thay đổi?'),
            content: Text(widget.message),
            actions: [
              TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Ở lại')),
              FilledButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('Bỏ thay đổi')),
            ],
          ),
        );
        if (discard == true && mounted) {
          await release();
          if (mounted) Navigator.of(context).maybePop();
        }
      },
      // Bảng dưới: vuốt xuống đóng gọi thẳng Navigator.pop (bỏ qua PopScope) → khi đang có thay đổi, nhận cử chỉ kéo dọc
      // ở thân bảng (danh sách cuộn bên trong vẫn ưu tiên cuộn). Back / chạm nền vẫn hỏi như thường.
      // Luôn giữ GestureDetector (chỉ bật/tắt callback) để cây con không bị dựng lại khi đổi trạng thái.
      child: GestureDetector(
        behavior: HitTestBehavior.translucent,
        onVerticalDragStart: _dirty && ModalRoute.of(context) is ModalBottomSheetRoute ? (_) {} : null,
        child: widget.child,
      ),
    );
  }
}

/// Báo lỗi nhập tại chỗ (FM21/FM22): mở nhóm đang đóng chứa trường lỗi ([expand]), đợi khung hình, cuộn trường vào giữa màn
/// rồi đặt con trỏ ([focus]). Dùng cùng `GlobalKey` gắn trên trường (hoặc khối bao trường). Không đổi giá trị đang nhập.
Future<void> revealField(GlobalKey key, {FocusNode? focus, VoidCallback? expand}) async {
  if (expand != null) {
    expand();
    await WidgetsBinding.instance.endOfFrame;
    await Future<void>.delayed(const Duration(milliseconds: 220)); // đợi nhóm mở xong (AnimatedSize / ExpansionTile)
  }
  final ctx = key.currentContext;
  if (ctx == null || !ctx.mounted) return;
  await Scrollable.ensureVisible(ctx, duration: const Duration(milliseconds: 320), curve: Curves.easeOutCubic, alignment: 0.3);
  focus?.requestFocus();
}

/// Token khoảng cách / kích thước form dùng chung (UI 2.0, SE20). Là giá trị mặc định, không phải chiều cao cố định.
abstract final class FormTokens {
  /// Lề ngang của bảng / trang form.
  static const double hPad = 20;

  /// Nhãn → trường.
  static const double labelGap = 8;

  /// Khoảng cách giữa hai trường (bên ngoài ô nhập).
  static const double fieldGap = 16;

  /// Khoảng cách giữa hai nhóm thông tin.
  static const double sectionGap = 24;

  /// Chiều cao tối thiểu nút lưu.
  static const double ctaHeight = 52;

  /// Bo góc nút lưu / thẻ form.
  static const double radius = 16;

  /// Padding chuẩn của nội dung bảng có nút dính đáy.
  static const EdgeInsets sheetPadding = EdgeInsets.fromLTRB(hPad, 8, hPad, 24);
}

/// Hai trường cạnh nhau (vd. số tiền + tiền tệ). Màn hẹp hoặc chữ lớn → tự xếp dọc thay vì bóp nhỏ / tràn (SE29).
/// [flex]: tỉ lệ chiều ngang khi nằm cạnh nhau. [minWidth]: bề ngang (đã chia theo cỡ chữ) dưới mức này thì xếp dọc.
class FieldPair extends StatelessWidget {
  const FieldPair({
    super.key,
    required this.first,
    required this.second,
    this.flex = const (1, 1),
    this.gap = 12,
    this.minWidth = 260,
    this.crossAxisAlignment = CrossAxisAlignment.start,
    this.secondShrinkWrap = false,
  });
  final Widget first;
  final Widget second;
  final (int, int) flex;
  final double gap;
  final double minWidth;
  final CrossAxisAlignment crossAxisAlignment;

  /// Trường thứ hai giữ bề rộng tự nhiên (vd. nút chọn tiền tệ ngắn) thay vì chia theo [flex].
  final bool secondShrinkWrap;

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, c) {
      final scale = MediaQuery.textScalerOf(context).scale(1);
      if (c.maxWidth / scale < minWidth) {
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          mainAxisSize: MainAxisSize.min,
          children: [
            first,
            SizedBox(height: gap),
            second,
          ],
        );
      }
      return Row(
        crossAxisAlignment: crossAxisAlignment,
        children: [
          Expanded(flex: flex.$1, child: first),
          SizedBox(width: gap),
          if (secondShrinkWrap) second else Expanded(flex: flex.$2, child: second),
        ],
      );
    },
  );
}

/// Tiêu đề bảng nhập thống nhất: (biểu tượng) · tiêu đề tự xuống dòng · nút đóng. Dùng ở đầu `FormSheetBody.children`.
class FormSheetHeader extends StatelessWidget {
  const FormSheetHeader({super.key, required this.title, this.icon, this.subtitle, this.onClose, this.color});
  final String title;
  final IconData? icon;
  final String? subtitle;
  final Color? color;

  /// null → đóng bảng (Navigator.pop).
  final VoidCallback? onClose;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final tint = color ?? scheme.primary;
    return Padding(
      padding: const EdgeInsets.only(bottom: FormTokens.fieldGap),
      child: Row(
        children: [
          if (icon != null) ...[
            Container(
              padding: const EdgeInsets.all(10),
              decoration: BoxDecoration(color: tint.withValues(alpha: 0.12), shape: BoxShape.circle),
              child: Icon(icon, color: tint, size: 22),
            ),
            const SizedBox(width: 14),
          ],
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(title, style: const TextStyle(fontSize: 19, fontWeight: FontWeight.w800)),
                if (subtitle != null) Text(subtitle!, style: TextStyle(fontSize: 12.5, color: scheme.onSurfaceVariant)),
              ],
            ),
          ),
          IconButton(tooltip: 'Đóng', onPressed: onClose ?? () => Navigator.maybePop(context), icon: const Icon(Icons.close_rounded)),
        ],
      ),
    );
  }
}

/// Nút lưu chuẩn của form: cao 52, bo 16, chữ đậm. [onPressed] có thể async — trong lúc chạy nút bị khoá
/// (chống bấm liên tục tạo bản ghi trùng) và hiện vòng xoay nhỏ; lỗi → mở khoá để thử lại (SE27).
class FormSaveButton extends StatefulWidget {
  const FormSaveButton({super.key, required this.label, required this.onPressed, this.icon, this.danger = false, this.tonal = false, this.detail});
  final String label;

  /// Phần phụ sau nhãn (vd tổng tiền), nằm dưới nhãn.
  final String? detail;
  final FutureOr<void> Function()? onPressed;
  final IconData? icon;
  final bool danger;
  final bool tonal;

  @override
  State<FormSaveButton> createState() => _FormSaveButtonState();
}

class _FormSaveButtonState extends State<FormSaveButton> {
  bool _busy = false;

  Future<void> _run() async {
    if (_busy || widget.onPressed == null) return;
    final r = widget.onPressed!();
    if (r is! Future) return;
    setState(() => _busy = true);
    try {
      await r;
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final style = FilledButton.styleFrom(
      minimumSize: const Size.fromHeight(FormTokens.ctaHeight),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(FormTokens.radius)),
      backgroundColor: widget.danger ? AppColors.expense : null,
      foregroundColor: widget.danger ? Colors.white : null,
    ); // kiểu chữ theo filledButtonTheme của app (đậm 16)
    final child = AnimatedSwitcher(
      duration: const Duration(milliseconds: 180),
      child: _busy
          ? SizedBox(
              key: const ValueKey('busy'),
              width: 20,
              height: 20,
              child: CircularProgressIndicator(strokeWidth: 2.2, color: widget.tonal ? scheme.onSecondaryContainer : scheme.onPrimary),
            )
          : Row(
              key: const ValueKey('idle'),
              mainAxisSize: MainAxisSize.min,
              children: [
                if (widget.icon != null) ...[Icon(widget.icon, size: 20), const SizedBox(width: 8)],
                Flexible(
                  child: widget.detail == null
                      ? Text(widget.label, textAlign: TextAlign.center)
                      : Column(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Text(widget.label, textAlign: TextAlign.center, style: const TextStyle(height: 1.2)),
                            Text(widget.detail!, textAlign: TextAlign.center, style: const TextStyle(fontSize: 14, height: 1.2)),
                          ],
                        ),
                ),
              ],
            ),
    );
    final onPressed = widget.onPressed == null || _busy ? null : _run;
    return Semantics(
      button: true,
      label: widget.detail == null ? widget.label : '${widget.label}, ${widget.detail}',
      excludeSemantics: true,
      child: widget.tonal
          ? FilledButton.tonal(style: style, onPressed: onPressed, child: child)
          : FilledButton(style: style, onPressed: onPressed, child: child),
    );
  }
}

/// Chọn icon trong bộ icon.
class IconPickerGrid extends StatelessWidget {
  const IconPickerGrid({super.key, required this.value, required this.color, required this.onChanged});
  final String? value;
  final Color color;
  final ValueChanged<String> onChanged;

  @override
  Widget build(BuildContext context) => Wrap(
    spacing: 8,
    runSpacing: 8,
    children: [
      for (final e in appIcons.entries)
        Pressable(
          onTap: () => onChanged(e.key),
          child: AnimatedContainer(
            duration: const Duration(milliseconds: 200),
            width: 46,
            height: 46,
            decoration: BoxDecoration(
              color: e.key == value ? color.withValues(alpha: 0.2) : Theme.of(context).colorScheme.surfaceContainerHighest.withValues(alpha: 0.5),
              borderRadius: BorderRadius.circular(16),
              border: Border.all(color: e.key == value ? color : Colors.transparent, width: 2),
            ),
            child: Icon(e.value, color: e.key == value ? color : Theme.of(context).colorScheme.onSurfaceVariant),
          ),
        ),
    ],
  );
}

/// Ảnh: ưu tiên bytes local (chưa upload), sau đó tải từ server.
class AppImage extends StatelessWidget {
  const AppImage({super.key, this.bytes, this.url, this.headers, this.image, this.fit = BoxFit.cover, this.radius = 14});
  final Uint8List? bytes;
  final String? url;

  /// Header gửi kèm khi tải [url] (vd `Authorization` để máy chủ kiểm tra quyền xem ảnh).
  final Map<String, String>? headers;

  /// Ảnh từ nguồn tuỳ ý (vd ảnh lưu trên máy, đọc từ đĩa khi cần) — ưu tiên hơn [bytes]/[url].
  final ImageProvider? image;
  final BoxFit fit;
  final double radius;

  @override
  Widget build(BuildContext context) {
    final placeholder = Container(
      color: Theme.of(context).colorScheme.surfaceContainerHighest,
      child: const Center(child: Icon(Icons.image_outlined)),
    );
    // Giải mã ảnh đúng kích thước hiển thị → ít bộ nhớ, cuộn không giật.
    final img = LayoutBuilder(
      builder: (context, box) {
        final dpr = MediaQuery.devicePixelRatioOf(context);
        final w = box.maxWidth.isFinite ? (box.maxWidth * dpr).round().clamp(64, 2048) : null;
        if (image != null) {
          return Image(
            image: ResizeImage.resizeIfNeeded(w, null, image!),
            fit: fit,
            gaplessPlayback: true,
            width: double.infinity,
            height: double.infinity,
            errorBuilder: (_, __, ___) => placeholder,
          );
        }
        if (bytes != null) {
          return Image.memory(bytes!, fit: fit, gaplessPlayback: true, cacheWidth: w, width: double.infinity, height: double.infinity);
        }
        if (url != null) {
          return Image.network(
            url!,
            headers: headers,
            fit: fit,
            gaplessPlayback: true,
            cacheWidth: w,
            width: double.infinity,
            height: double.infinity,
            errorBuilder: (_, __, ___) => placeholder,
            frameBuilder: (c, child, frame, sync) => sync
                ? child
                : AnimatedOpacity(opacity: frame == null ? 0 : 1, duration: const Duration(milliseconds: 150), curve: Curves.easeOut, child: child),
          );
        }
        return placeholder;
      },
    );
    return ClipRRect(borderRadius: BorderRadius.circular(radius), child: img);
  }
}

void showToast(BuildContext context, String message, {bool error = false}) {
  final messenger = ScaffoldMessenger.maybeOf(context);
  messenger?.hideCurrentSnackBar();
  messenger?.showSnackBar(
    SnackBar(
      content: Text(message),
      behavior: SnackBarBehavior.floating,
      backgroundColor: error ? AppColors.expense : null,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
    ),
  );
}

Future<bool> confirm(BuildContext context, String title, {String? message, String ok = 'Đồng ý', bool danger = false}) async {
  final r = await showDialog<bool>(
    context: context,
    builder: (c) => AlertDialog(
      title: Text(title),
      content: message == null ? null : Text(message),
      actions: [
        TextButton(onPressed: () => Navigator.pop(c, false), child: const Text('Huỷ')),
        FilledButton(
          style: danger
              ? FilledButton.styleFrom(backgroundColor: AppColors.expense, minimumSize: const Size(64, 40))
              : FilledButton.styleFrom(minimumSize: const Size(64, 40)),
          onPressed: () => Navigator.pop(c, true),
          child: Text(ok),
        ),
      ],
    ),
  );
  return r ?? false;
}

/// Thẻ "biến hình" thành trang chi tiết khi bấm (container transform) — quay lại thì thu về đúng chỗ.
class OpenCard extends StatelessWidget {
  const OpenCard({
    super.key,
    required this.child,
    required this.page,
    this.padding = const EdgeInsets.all(16),
    this.color,
    this.radius = 10,
    this.onClosed,
    this.role = SurfaceRole.auto,
  });
  final Widget child;
  final Widget page;
  final EdgeInsetsGeometry padding;
  final Color? color;
  final double radius;
  final VoidCallback? onClosed;

  /// [SurfaceRole.auto]: trong một thẻ / nhóm (vd dòng giao dịch trong nhóm ngày) → dòng phẳng, không nền riêng.
  final SurfaceRole role;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final embedded = surfaceEmbedded(context, role, explicitColor: color != null);
    final solid = AppStyleTokens.solidOf(context);
    final scope = SurfaceScope.maybeOf(context);
    // Thẻ độc lập: nền theo kiểu thẻ. Dòng nhúng: trong suốt (bề mặt cha lo nền), nhưng màu chuyển cảnh là màu
    // ĐẶC của bề mặt cha → lúc biến hình không lộ nền trong suốt / màn cũ.
    final closed = embedded ? Colors.transparent : (color ?? BackdropSkin.of(context)?.cardColor ?? cardBaseOf(scheme, theme.brightness == Brightness.dark));
    final middle = embedded ? (scope?.fill ?? solid) : (closed.a < 1 ? Color.alphaBlend(closed, solid) : closed);
    // PHẢI ghi rõ kiểu: tham số kiểu chỉ xuất hiện ở vị trí nghịch biến nên Dart suy luận `OpenContainer<Never>`; khi đó mọi lệnh
    // pop(giá trị) trong [page] ném TypeError giữa chừng → màn không đóng và Navigator bị kẹt (lỗi form giao dịch bản 1.1.1–1.1.2).
    return OpenContainer<Object?>(
      transitionDuration: Motion.of(context) ? const Duration(milliseconds: 150) : const Duration(milliseconds: 520),
      transitionType: ContainerTransitionType.fadeThrough,
      closedElevation: 0,
      openElevation: 0,
      closedColor: closed,
      middleColor: middle,
      openColor: solid,
      closedShape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(radius)),
      onClosed: (_) => onClosed?.call(),
      openBuilder: (context, _) => page,
      closedBuilder: (context, open) => DefaultTextStyle(
        style: theme.textTheme.bodyMedium!.copyWith(color: scheme.onSurface),
        child: IconTheme(
          data: IconThemeData(color: scheme.onSurface),
          child: Pressable(
            scale: 0.97,
            onTap: () {
              Haptic.lightImpact();
              open();
            },
            child: Padding(padding: padding, child: child),
          ),
        ),
      ),
    );
  }
}

/// Khung xương lấp lánh khi đang tải (thay cho vòng xoay).
class SkeletonList extends StatelessWidget {
  const SkeletonList({super.key, this.count = 6, this.avatar = true});
  final int count;
  final bool avatar;

  @override
  Widget build(BuildContext context) {
    final base = Theme.of(context).colorScheme.surfaceContainerHighest;
    Widget bar(double w, double h) => Container(
      width: w,
      height: h,
      decoration: BoxDecoration(color: base, borderRadius: BorderRadius.circular(8)),
    );
    return ListView.builder(
      physics: const NeverScrollableScrollPhysics(),
      padding: const EdgeInsets.all(16),
      itemCount: count,
      itemBuilder: (c, i) =>
          Padding(
                padding: const EdgeInsets.only(bottom: 18),
                child: Row(
                  children: [
                    if (avatar) ...[
                      Container(
                        width: 44,
                        height: 44,
                        decoration: BoxDecoration(color: base, shape: BoxShape.circle),
                      ),
                      const SizedBox(width: 12),
                    ],
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [bar(double.infinity, 14), const SizedBox(height: 8), bar(140.0 + (i % 3) * 30, 12)],
                      ),
                    ),
                  ],
                ),
              )
              .animate(onPlay: (c) => Motion.reduced ? null : c.repeat())
              .shimmer(duration: 1300.ms, delay: (80 * i).ms, color: Theme.of(context).colorScheme.surface.withValues(alpha: 0.6))
              .isolated(),
    );
  }
}

/// Cuộn nảy đàn hồi kiểu iOS ở mọi nơi, kéo được bằng chuột / trackpad trên máy tính.
class SmoothScrollBehavior extends MaterialScrollBehavior {
  const SmoothScrollBehavior();

  @override
  ScrollPhysics getScrollPhysics(BuildContext context) => const BouncingScrollPhysics(parent: AlwaysScrollableScrollPhysics());

  @override
  Set<PointerDeviceKind> get dragDevices => PointerDeviceKind.values.toSet();
}

/// Hiệu ứng khi đang kéo-thả: thẻ nhấc lên, phóng nhẹ, có bóng đổ.
Widget liftOnDrag(Widget child, int index, Animation<double> animation) => AnimatedBuilder(
  animation: animation,
  builder: (context, c) {
    final t = Curves.easeOutCubic.transform(animation.value);
    return Transform.scale(
      scale: 1 + 0.04 * t,
      child: Material(
        color: Colors.transparent,
        elevation: 0,
        child: DecoratedBox(
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(16),
            boxShadow: [
              BoxShadow(
                color: Colors.black.withValues(alpha: 0.28 * t),
                blurRadius: 22 * t,
                offset: Offset(0, 8 * t),
              ),
            ],
          ),
          child: c,
        ),
      ),
    );
  },
  child: child,
);

/// Tay kéo duy nhất cho danh sách kéo-thả (tắt tay kéo mặc định của Flutter trên web/máy tính).
class DragHandle extends StatelessWidget {
  const DragHandle({super.key, required this.index});
  final int index;

  @override
  Widget build(BuildContext context) => ReorderableDragStartListener(
    index: index,
    child: MouseRegion(
      cursor: SystemMouseCursors.grab,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 10),
        child: Icon(Icons.drag_indicator_rounded, color: Theme.of(context).colorScheme.onSurfaceVariant),
      ),
    ),
  );
}

/// Dòng cài đặt: tiêu đề bên trái, giá trị đang chọn bên phải (viên nhỏ), chạm để chọn → không bị chèn chữ.
class ValueTile extends StatelessWidget {
  const ValueTile({super.key, required this.icon, required this.title, required this.value, this.subtitle, required this.onTap});
  final IconData icon;
  final String title;
  final String value;
  final String? subtitle;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Pressable(
      scale: 0.98,
      onTap: onTap,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
        child: Row(
          children: [
            Icon(icon, color: scheme.onSurfaceVariant),
            const SizedBox(width: 16),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(title, style: const TextStyle(fontSize: 16)),
                  if (subtitle != null) Text(subtitle!, style: TextStyle(fontSize: 13, color: scheme.onSurfaceVariant)),
                  const SizedBox(height: 6),
                  // Giá trị đang chọn nằm dưới tiêu đề → không chen ngang, không đẩy chữ xuống nhiều dòng
                  AnimatedSwitcher(
                    duration: const Duration(milliseconds: 250),
                    transitionBuilder: (c, a) => FadeTransition(
                      opacity: a,
                      child: SizeTransition(sizeFactor: a, axis: Axis.horizontal, child: c),
                    ),
                    child: Container(
                      key: ValueKey(value),
                      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                      decoration: BoxDecoration(color: scheme.primary.withValues(alpha: 0.12), borderRadius: BorderRadius.circular(12)),
                      child: Text(
                        value,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(fontWeight: FontWeight.w700, fontSize: 13, color: scheme.primary),
                      ),
                    ),
                  ),
                ],
              ),
            ),
            Icon(Icons.chevron_right_rounded, color: scheme.onSurfaceVariant),
          ],
        ),
      ),
    );
  }
}

/// Bảng chọn một giá trị trong danh sách (dấu tích động, mục chọn nổi bật).
Future<T?> pickFromList<T>(BuildContext context, {required String title, required List<(T, String, IconData?)> items, T? selected}) {
  return showModalBottomSheet<T>(
    context: context,
    sheetAnimationStyle: kSheetAnim,
    isScrollControlled: true,
    builder: (ctx) {
      final scheme = Theme.of(ctx).colorScheme;
      return ConstrainedBox(
        constraints: BoxConstraints(maxHeight: MediaQuery.sizeOf(ctx).height * 0.7),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 0, 20, 8),
              child: Text(title, style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w800)),
            ),
            Flexible(
              child: ListView(
                shrinkWrap: true,
                padding: const EdgeInsets.fromLTRB(12, 0, 12, 16),
                children: [
                  for (final (i, (v, label, icon)) in items.indexed)
                    Padding(
                      padding: const EdgeInsets.only(bottom: 6),
                      child: Pressable(
                        scale: 0.98,
                        onTap: () => Navigator.pop(ctx, v),
                        child: Container(
                          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
                          decoration: BoxDecoration(
                            color: v == selected ? scheme.primary.withValues(alpha: 0.14) : scheme.surfaceContainerHighest.withValues(alpha: 0.4),
                            borderRadius: BorderRadius.circular(8),
                            border: Border.all(color: v == selected ? scheme.primary : Colors.transparent),
                          ),
                          child: Row(
                            children: [
                              if (icon != null) ...[
                                Icon(icon, size: 20, color: v == selected ? scheme.primary : scheme.onSurfaceVariant),
                                const SizedBox(width: 12),
                              ],
                              Expanded(
                                child: Text(label, style: TextStyle(fontWeight: v == selected ? FontWeight.w700 : FontWeight.w500)),
                              ),
                              if (v == selected) Icon(Icons.check_circle_rounded, color: scheme.primary),
                            ],
                          ),
                        ),
                      ).stagger(i),
                    ),
                ],
              ),
            ),
          ],
        ),
      );
    },
  );
}

/// Vuốt từ mép màn hình vào trong để chuyển trang (vd đổi tháng): mép trái → [onPrev], mép phải → [onNext].
/// Dải mép hẹp, nhận trọn cử chỉ trong dải → không tranh với vuốt-xoá dòng hay lịch bên dưới.
/// Mũi tên tròn trượt theo ngón tay; vượt ngưỡng thì rung nhẹ, thả tay mới chuyển.
class EdgeSwipe extends StatefulWidget {
  const EdgeSwipe({super.key, required this.child, required this.onPrev, required this.onNext, this.edgeWidth = 22});
  final Widget child;
  final VoidCallback onPrev, onNext;
  final double edgeWidth;

  @override
  State<EdgeSwipe> createState() => _EdgeSwipeState();
}

class _EdgeSwipeState extends State<EdgeSwipe> with SingleTickerProviderStateMixin {
  static const _threshold = 70.0;
  late final _anim = AnimationController(vsync: this, duration: const Duration(milliseconds: 220));
  double _dx = 0; // quãng đã kéo vào trong (>= 0)
  bool _left = true, _armed = false;

  @override
  void dispose() {
    _anim.dispose();
    super.dispose();
  }

  void _start(bool left) {
    _left = left;
    _dx = 0;
    _armed = false;
    _anim.value = 0;
  }

  void _update(DragUpdateDetails d) {
    _dx = (_dx + (_left ? d.delta.dx : -d.delta.dx)).clamp(0, 160);
    final armed = _dx >= _threshold;
    if (armed && !_armed) Haptic.selectionClick();
    _armed = armed;
    _anim.value = (_dx / _threshold).clamp(0, 1.4) / 1.4;
  }

  void _end(DragEndDetails d) {
    final v = d.primaryVelocity ?? 0;
    final fling = _left ? v > 600 : v < -600;
    if (_armed || fling) {
      Haptic.lightImpact();
      _left ? widget.onPrev() : widget.onNext();
    }
    _anim.animateTo(0, curve: Curves.easeOutCubic);
  }

  Widget _strip(bool left) => Positioned(
    top: 0,
    bottom: 0,
    left: left ? 0 : null,
    right: left ? null : 0,
    width: widget.edgeWidth,
    child: GestureDetector(
      behavior: HitTestBehavior.opaque,
      onHorizontalDragStart: (_) => _start(left),
      onHorizontalDragUpdate: _update,
      onHorizontalDragEnd: _end,
      onHorizontalDragCancel: () => _anim.animateTo(0, curve: Curves.easeOutCubic),
    ),
  );

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Stack(
      children: [
        widget.child,
        _strip(true),
        _strip(false),
        // Mũi tên báo hiệu: chỉ vẽ lại phần này khi kéo
        Positioned.fill(
          child: IgnorePointer(
            child: AnimatedBuilder(
              animation: _anim,
              builder: (context, _) {
                final p = _anim.value;
                if (p == 0) return const SizedBox.shrink();
                final armed = _dx >= _threshold;
                return Align(
                  alignment: _left ? Alignment.centerLeft : Alignment.centerRight,
                  child: Transform.translate(
                    offset: Offset((_left ? 1 : -1) * (-44 + 60 * p), 0),
                    child: Opacity(
                      opacity: p.clamp(0, 1),
                      child: AnimatedContainer(
                        duration: const Duration(milliseconds: 160),
                        width: 44,
                        height: 44,
                        decoration: BoxDecoration(
                          color: armed ? scheme.primary : scheme.surfaceContainerHighest,
                          shape: BoxShape.circle,
                          boxShadow: [BoxShadow(color: Colors.black.withValues(alpha: 0.2), blurRadius: 10)],
                        ),
                        child: Icon(
                          _left ? Icons.chevron_left_rounded : Icons.chevron_right_rounded,
                          color: armed ? scheme.onPrimary : scheme.onSurfaceVariant,
                          size: 28,
                        ),
                      ),
                    ),
                  ),
                );
              },
            ),
          ),
        ),
      ],
    );
  }
}

/// Ẩn [child] (nút xác nhận) khi bàn phím đang mở để chừa chỗ cho ô nhập; bàn phím đóng hẳn mới hiện lại.
/// - Bàn phím bắt đầu mở → thu gọn nhanh (150 ms).
/// - Bàn phím đóng xong (insets về 0) → chờ một nhịp rồi mở dần chiều cao + hiện mờ + trượt nhẹ lên (280 ms).
/// Chỉ phụ thuộc `viewInsets` và tự chạy hiệu ứng bằng AnimationController riêng → không dựng lại màn hình cha.
class KeyboardHideable extends StatefulWidget {
  const KeyboardHideable({super.key, required this.child});
  final Widget child;

  @override
  State<KeyboardHideable> createState() => _KeyboardHideableState();
}

class _KeyboardHideableState extends State<KeyboardHideable> with SingleTickerProviderStateMixin {
  late final AnimationController _c = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 280),
    reverseDuration: const Duration(milliseconds: 150),
  );
  late final Animation<double> _curve = CurvedAnimation(parent: _c, curve: Curves.easeOutCubic, reverseCurve: Curves.easeInCubic);
  late final Animation<Offset> _slide = Tween(begin: const Offset(0, 0.3), end: Offset.zero).animate(_curve);
  Timer? _show;
  bool? _open;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final open = MediaQuery.viewInsetsOf(context).bottom > 0;
    if (open == _open) return; // bàn phím đang trượt: insets đổi từng khung hình nhưng trạng thái không đổi → bỏ qua
    final first = _open == null;
    _open = open;
    _show?.cancel();
    if (first) {
      _c.value = open ? 0 : 1; // mở màn: hiện đúng trạng thái, không chạy hiệu ứng
    } else if (open) {
      _c.reverse();
    } else {
      // Đợi bàn phím khuất hẳn rồi mới hiện nút → không chồng hiệu ứng, không giật.
      _show = Timer(const Duration(milliseconds: 90), () {
        if (mounted && _open == false) _c.forward();
      });
    }
  }

  @override
  void dispose() {
    _show?.cancel();
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => SizeTransition(
    sizeFactor: _curve,
    axisAlignment: -1,
    child: FadeTransition(
      opacity: _curve,
      child: SlideTransition(position: _slide, child: widget.child),
    ),
  );
}

/// Thanh nút lưu ở `bottomNavigationBar`: ẩn khi bàn phím mở, hiện nhẹ nhàng khi đóng (xem [KeyboardHideable]).
/// Nằm ngoài vùng cuộn nên luôn dính đáy màn hình và Scaffold tự chừa chỗ → không che ô nhập.
class KeyboardAvoidBottomBar extends StatelessWidget {
  const KeyboardAvoidBottomBar({super.key, required this.child, this.minimum = EdgeInsets.zero});
  final Widget child;
  final EdgeInsets minimum;

  @override
  Widget build(BuildContext context) => KeyboardHideable(
    child: SafeArea(minimum: minimum, child: child),
  );
}

/// Khung chung cho bảng nhập (bottom sheet): ô nhập cuộn được ở trên, nút xác nhận dính đáy bảng.
/// Nút chỉ hiện khi đã đóng bàn phím ([KeyboardHideable]) nên lúc gõ ô nhập có trọn chỗ và không bị che.
/// Dùng với `showModalBottomSheet(isScrollControlled: true, ...)`.
class FormSheetBody extends StatelessWidget {
  const FormSheetBody({
    super.key,
    required this.children,
    this.action,
    this.padding = const EdgeInsets.fromLTRB(20, 0, 20, 16),
    this.crossAxisAlignment = CrossAxisAlignment.stretch,
    this.dirty,
    this.listen = const [],
    this.dirtyMessage = 'Thay đổi chưa được lưu.',
  });

  final List<Widget> children;

  /// Tuỳ chọn: tóm tắt giá trị form — có thay đổi chưa lưu thì vuốt/back/chạm nền sẽ hỏi "Bỏ thay đổi?" ([DirtyGuard]).
  /// Nút lưu dùng `Navigator.pop` nên không bị hỏi. [listen]: các ô nhập để cập nhật trạng thái khi đang gõ.
  final String Function()? dirty;
  final List<Listenable> listen;
  final String dirtyMessage;

  /// Nút xác nhận (hoặc một Row nhiều nút) dính đáy bảng.
  final Widget? action;
  final EdgeInsets padding;
  final CrossAxisAlignment crossAxisAlignment;

  @override
  Widget build(BuildContext context) {
    final body = _body(context);
    final sig = dirty;
    return sig == null ? body : DirtyGuard(signature: sig, listen: listen, message: dirtyMessage, child: body);
  }

  Widget _body(BuildContext context) => Padding(
    padding: EdgeInsets.only(bottom: MediaQuery.viewInsetsOf(context).bottom),
    child: Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Flexible(
          child: SingleChildScrollView(
            padding: action == null ? padding : padding.copyWith(bottom: 8),
            child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: crossAxisAlignment, children: children),
          ),
        ),
        if (action != null)
          KeyboardHideable(
            child: SafeArea(top: false, minimum: EdgeInsets.fromLTRB(padding.left, 4, padding.right, padding.bottom), child: action!),
          ),
      ],
    ),
  );
}

/// Cấu hình thanh máy tính (+ − × ÷ =) gắn lên thanh bàn phím khi đang nhập số tiền.
class KeyboardCalcBar {
  const KeyboardCalcBar({required this.onOp, required this.onEval, this.activeOp, this.canEval = false});
  final ValueChanged<String> onOp;
  final VoidCallback onEval;
  final String? activeOp;
  final bool canEval;
}

/// Bộ điều khiển thanh máy tính trên bàn phím (gán từ màn hình đang focus ô số tiền).
final keyboardCalcNotifier = ValueNotifier<KeyboardCalcBar?>(null);

/// Ô soạn tin nhắn đang có focus → ẩn cả thanh phụ "Xong" lẫn 44dp cộng vào `viewInsets.bottom`.
final keyboardSuppressDoneForFocus = ValueNotifier<FocusNode?>(null);

/// Bọc toàn app để:
/// 1. Chạm ra ngoài ô nhập liệu sẽ tự ẩn bàn phím.
/// 2. Khi bàn phím mở trên điện thoại, hiển thị thanh nút tính toán (nếu có) + nút "Xong" ngay phía trên bàn phím
///    và cộng thêm chiều cao thanh này vào `viewInsets.bottom` để không che nội dung / nút lưu (trừ ô soạn chat).
class KeyboardDismissShell extends StatelessWidget {
  const KeyboardDismissShell({super.key, required this.child});
  final Widget? child;

  static const double _barHeight = 44;

  void _dismiss() => FocusManager.instance.primaryFocus?.unfocus();

  @override
  Widget build(BuildContext context) {
    final mq = MediaQuery.of(context);
    final kb = mq.viewInsets.bottom;
    final content = child ?? const SizedBox.shrink();
    final scheme = Theme.of(context).colorScheme;
    // Luôn giữ nguyên cấu trúc Stack -> MediaQuery -> content để KHÔNG reparent Navigator khi bàn phím đóng/mở.
    return GestureDetector(
      behavior: HitTestBehavior.translucent,
      onTap: _dismiss,
      child: ValueListenableBuilder<FocusNode?>(
        valueListenable: keyboardSuppressDoneForFocus,
        builder: (context, suppressedNode, _) {
          final showBar = kb > 0 && !(suppressedNode != null && suppressedNode.hasFocus);
          return Stack(
            children: [
              MediaQuery(
                data: showBar ? mq.copyWith(viewInsets: mq.viewInsets.copyWith(bottom: kb + _barHeight)) : mq,
                child: content,
              ),
              if (showBar)
                Positioned(
              left: 0,
              right: 0,
              bottom: kb,
              height: _barHeight,
              child: Material(
                color: scheme.surfaceContainerHigh,
                child: Container(
                  decoration: BoxDecoration(
                    border: Border(top: BorderSide(color: scheme.outlineVariant.withValues(alpha: 0.45))),
                  ),
                  padding: const EdgeInsets.symmetric(horizontal: 10),
                  child: ValueListenableBuilder<KeyboardCalcBar?>(
                    valueListenable: keyboardCalcNotifier,
                    builder: (context, calc, _) => Row(
                      children: [
                        if (calc != null)
                          Expanded(
                            child: Row(
                              children: [
                                for (final op in const ['+', '-', '×', '÷'])
                                  Padding(
                                    padding: const EdgeInsets.only(right: 6),
                                    child: InkWell(
                                      borderRadius: BorderRadius.circular(8),
                                      onTap: () => calc.onOp(op),
                                      child: Container(
                                        width: 36,
                                        height: 32,
                                        alignment: Alignment.center,
                                        decoration: BoxDecoration(
                                          color: calc.activeOp == op ? scheme.primary : scheme.surfaceContainerHighest,
                                          borderRadius: BorderRadius.circular(8),
                                        ),
                                        child: Text(
                                          op == '-' ? '−' : op,
                                          style: TextStyle(
                                            fontSize: 17,
                                            fontWeight: FontWeight.w800,
                                            color: calc.activeOp == op ? scheme.onPrimary : scheme.onSurface,
                                          ),
                                        ),
                                      ),
                                    ),
                                  ),
                                InkWell(
                                  borderRadius: BorderRadius.circular(8),
                                  onTap: calc.canEval ? calc.onEval : null,
                                  child: Container(
                                    width: 40,
                                    height: 32,
                                    alignment: Alignment.center,
                                    decoration: BoxDecoration(
                                      color: calc.canEval ? scheme.primary : scheme.surfaceContainerHighest.withValues(alpha: 0.55),
                                      borderRadius: BorderRadius.circular(8),
                                    ),
                                    child: Text(
                                      '=',
                                      style: TextStyle(
                                        fontSize: 17,
                                        fontWeight: FontWeight.w900,
                                        color: calc.canEval ? scheme.onPrimary : scheme.onSurfaceVariant.withValues(alpha: 0.5),
                                      ),
                                    ),
                                  ),
                                ),
                              ],
                            ),
                          )
                        else
                          const Spacer(),
                        TextButton.icon(
                          onPressed: _dismiss,
                          style: TextButton.styleFrom(
                            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                            minimumSize: const Size(0, 32),
                            tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                          ),
                          icon: const Icon(Icons.keyboard_hide_rounded, size: 18),
                          label: const Text('Xong', style: TextStyle(fontWeight: FontWeight.w700, fontSize: 14)),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
            ],
          );
        },
      ),
    );
  }
}
