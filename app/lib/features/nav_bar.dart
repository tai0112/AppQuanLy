import 'dart:ui' show ImageFilter;

import 'package:flutter/material.dart';

import '../core/app_style.dart';
import '../core/motion.dart';

/// Thanh điều hướng dưới nổi, bo tròn của app. Màu nền / viền / kính / chỉ báo lấy từ [AppStyleTokens] (Classic = như cũ).
/// Dùng chung cho khung chính (AppShell) và ô xem trước phong cách.
class StyledNavBar extends StatelessWidget {
  const StyledNavBar({super.key, required this.items, required this.selected, required this.onSelect, this.safeArea = true});

  /// (icon, nhãn, số huy hiệu)
  final List<(IconData, String, int)> items;
  final int selected;
  final ValueChanged<int> onSelect;
  final bool safeArea;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final tk = AppStyleTokens.of(context);
    final bg = tk?.navBackground ?? scheme.surfaceContainer.withValues(alpha: 0.82);
    // Giảm chuyển động / hiệu ứng → bỏ kính mờ ở các phong cách mới (Classic giữ như cũ)
    final blur = tk == null ? 18.0 : (!tk.classic && Motion.of(context) ? 0.0 : tk.navBlur);
    Widget bar = DecoratedBox(
      decoration: BoxDecoration(
        color: bg,
        borderRadius: BorderRadius.circular(30),
        border: Border.all(color: tk?.navBorder ?? scheme.outlineVariant.withValues(alpha: 0.5)),
      ),
      child: _NavBar(
        items: items,
        selected: selected,
        onSelect: onSelect,
        selectedColor: tk?.navSelected ?? scheme.primary,
        unselectedColor: tk?.navUnselected ?? scheme.onSurfaceVariant,
        indicator: tk?.navIndicator ?? scheme.primary,
      ),
    );
    if (blur > 0) {
      bar = BackdropFilter(
        filter: ImageFilter.blur(sigmaX: blur, sigmaY: blur),
        child: bar,
      );
    }
    final body = Container(
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(30),
        boxShadow: [BoxShadow(color: Colors.black.withValues(alpha: 0.18), blurRadius: 24, offset: const Offset(0, 8))],
      ),
      child: ClipRRect(borderRadius: BorderRadius.circular(30), child: bar),
    );
    return safeArea ? SafeArea(minimum: const EdgeInsets.fromLTRB(12, 0, 12, 10), child: body) : body;
  }
}

class _NavBar extends StatelessWidget {
  const _NavBar({
    required this.items,
    required this.selected,
    required this.onSelect,
    required this.selectedColor,
    required this.unselectedColor,
    required this.indicator,
  });
  final List<(IconData, String, int)> items;
  final int selected;
  final ValueChanged<int> onSelect;
  final Color selectedColor, unselectedColor, indicator;

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      height: 68,
      child: Padding(
        padding: const EdgeInsets.all(6),
        child: LayoutBuilder(
          builder: (context, box) {
            final w = box.maxWidth / items.length;
            return Stack(
              children: [
                // Khối nền của tab đang chọn (trượt theo tab)
                AnimatedPositioned(
                  duration: const Duration(milliseconds: 380),
                  curve: Curves.easeOutBack,
                  left: selected * w,
                  top: 0,
                  bottom: 0,
                  width: w,
                  child: Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 2),
                    child: DecoratedBox(
                      decoration: BoxDecoration(
                        borderRadius: BorderRadius.circular(24),
                        gradient: LinearGradient(
                          begin: Alignment.topLeft,
                          end: Alignment.bottomRight,
                          colors: [indicator.withValues(alpha: 0.30), indicator.withValues(alpha: 0.16)],
                        ),
                        border: Border.all(color: indicator.withValues(alpha: 0.35)),
                      ),
                    ),
                  ),
                ),
                Row(
                  children: [
                    for (final (i, (icon, label, count)) in items.indexed)
                      Expanded(
                        // Trình đọc màn hình: tên tab, trạng thái đang chọn, số thông báo
                        child: Semantics(
                          button: true,
                          selected: i == selected,
                          label: count > 0 ? '$label, ${count > 99 ? 'hơn 99' : count} mục mới' : label,
                          excludeSemantics: true,
                          child: GestureDetector(
                            behavior: HitTestBehavior.opaque,
                            onTap: () => onSelect(i),
                            child: Column(
                              mainAxisAlignment: MainAxisAlignment.center,
                              children: [
                                AnimatedScale(
                                  scale: i == selected ? 1.12 : 1,
                                  duration: const Duration(milliseconds: 260),
                                  curve: Curves.easeOutBack,
                                  child: Badge(
                                    isLabelVisible: count > 0,
                                    label: Text(count > 99 ? '99+' : '$count'),
                                    child: Icon(icon, size: 24, color: i == selected ? selectedColor : unselectedColor),
                                  ),
                                ),
                                const SizedBox(height: 3),
                                AnimatedDefaultTextStyle(
                                  duration: const Duration(milliseconds: 200),
                                  style: TextStyle(
                                    fontSize: 11,
                                    fontWeight: i == selected ? FontWeight.w800 : FontWeight.w500,
                                    color: i == selected ? selectedColor : unselectedColor,
                                  ),
                                  child: Text(label, maxLines: 1, overflow: TextOverflow.ellipsis),
                                ),
                              ],
                            ),
                          ),
                        ),
                      ),
                  ],
                ),
              ],
            );
          },
        ),
      ),
    );
  }
}
