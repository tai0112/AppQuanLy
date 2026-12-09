import 'package:flutter/material.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../core/app_style.dart';
import '../core/motion.dart';
import '../core/theme.dart';
import '../core/ui.dart';
import '../data/home_style.dart';
import '../data/local_store.dart';
import 'registry.dart';
import 'banner_settings.dart';
import '../providers.dart';
import 'nav_bar.dart';
import 'style_backdrop.dart';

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

/// Thẻ dẫn sang màn "Giao diện & phong cách" (từ Cấu hình trang chủ).
class HomeStyleLinkCard extends ConsumerWidget {
  const HomeStyleLinkCard({super.key, required this.onTap});
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final scheme = Theme.of(context).colorScheme;
    final style = ref.watch(homeStyleProvider);
    final info = HomePresetInfo.all.firstWhere((i) => i.id == style.preset, orElse: () => HomePresetInfo.all.first);
    final scope = switch (style.scope) {
      HomeStyle.scopeHome => 'chỉ trang chủ',
      HomeStyle.scopeHero => 'vùng chào hỏi',
      _ => 'toàn ứng dụng',
    };
    return AppCard(
      onTap: onTap,
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
      child: Row(
        children: [
          Icon(Icons.palette_outlined, color: scheme.primary),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text('Phong cách: ${info.label}', style: const TextStyle(fontWeight: FontWeight.w700)),
                Text(style.isClassic ? 'Giao diện gốc' : '${info.mood} · $scope', style: TextStyle(fontSize: 12, color: scheme.onSurfaceVariant)),
              ],
            ),
          ),
          Icon(Icons.chevron_right_rounded, color: scheme.onSurfaceVariant),
        ],
      ),
    );
  }
}

/// Các màn trong ô xem trước nhiều màn.
enum PreviewScreen {
  home('Trang chủ', Icons.home_rounded),
  transactions('Giao dịch', Icons.receipt_long_rounded),
  stats('Thống kê', Icons.pie_chart_rounded),
  calendar('Lịch', Icons.calendar_month_rounded),
  menu('Menu', Icons.grid_view_rounded);

  const PreviewScreen(this.label, this.icon);
  final String label;
  final IconData icon;
}

/// Ô xem trước phong cách NHÁP trên nhiều màn: dùng đúng resolver theme ([appThemeFor]), [StyleBackdrop], AppCard,
/// [StyledNavBar] như app thật; dữ liệu giả, số tiền đã ẩn. Không đụng theme gốc / thanh trạng thái thật.
/// Ảnh cá nhân: kéo trong ô để chọn vùng hiển thị.
class AppStylePreview extends ConsumerWidget {
  const AppStylePreview({
    super.key,
    required this.style,
    this.screen = PreviewScreen.home,
    this.onScreen,
    this.onAlign,
    this.height = 340,
    this.cleanView = false,
  });
  final HomeStyle style;
  final PreviewScreen screen;
  final ValueChanged<PreviewScreen>? onScreen;
  final void Function(double x, double y)? onAlign;
  final double height;
  final bool cleanView;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final store = ref.watchTables(const [E.appSettings]);
    final theme = appThemeFor(context, store, style);
    final name = ref.watch(sessionProvider.select((s) => s.user?['displayName'] as String?));
    final content = cleanView
        ? const SizedBox.expand()
        : Builder(
            builder: (context) => _PreviewContent(style: style, screen: screen, name: name, layout: HomeLayout.of(store)),
          );
    final onHome = screen == PreviewScreen.home;
    final decorate = style.decorated && (style.scope == HomeStyle.scopeApp || onHome);
    final page = decorate
        ? StyleBackdrop(style: style, strict: style.scope == HomeStyle.scopeApp, hero: style.scope == HomeStyle.scopeHero, heroHeight: 150, child: content)
        : BackdropSkin(
            skin: null,
            child: ColoredBox(color: theme.colorScheme.surface, child: content),
          );
    final frame = Theme(
      data: theme,
      child: MediaQuery.removePadding(
        context: context,
        removeTop: true,
        removeBottom: true,
        child: Stack(
          children: [
            Positioned.fill(child: page),
            if (!cleanView)
              Positioned(
                left: 10,
                right: 10,
                bottom: 8,
                child: Builder(
                  builder: (context) => StyledNavBar(
                    safeArea: false,
                    items: [for (final s in PreviewScreen.values) (s.icon, s.label, 0)],
                    selected: screen.index,
                    onSelect: (i) => onScreen?.call(PreviewScreen.values[i]),
                  ),
                ),
              ),
          ],
        ),
      ),
    );
    final draggable = onAlign != null && style.isPersonal && style.wallpaperId != null && decorate;
    return Semantics(
      label: 'Xem trước phong cách, màn ${screen.label}, số tiền đã ẩn',
      child: ClipRRect(
        borderRadius: BorderRadius.circular(AppRadius.lg),
        child: Container(
          height: height,
          foregroundDecoration: BoxDecoration(
            borderRadius: BorderRadius.circular(AppRadius.lg),
            border: Border.all(color: Theme.of(context).colorScheme.outlineVariant),
          ),
          child: !draggable
              ? frame
              : LayoutBuilder(
                  builder: (context, box) => GestureDetector(
                    behavior: HitTestBehavior.opaque,
                    onPanUpdate: (d) => onAlign!(
                      (style.alignX - d.delta.dx / (box.maxWidth / 2)).clamp(-1.0, 1.0),
                      (style.alignY - d.delta.dy / (box.maxHeight / 2)).clamp(-1.0, 1.0),
                    ),
                    child: frame,
                  ),
                ),
        ),
      ),
    );
  }
}

class _PreviewContent extends StatelessWidget {
  const _PreviewContent({required this.style, required this.screen, required this.name, required this.layout});
  final HomeStyle style;
  final HomeLayout layout;
  final PreviewScreen screen;
  final String? name;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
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
    Widget title(String text) => Text(
      text,
      maxLines: 1,
      overflow: TextOverflow.ellipsis,
      style: TextStyle(fontSize: 17, fontWeight: FontWeight.w800, color: scheme.onSurface),
    );
    Widget row(IconData icon, Color color, String label) => Padding(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
      child: Row(
        children: [
          CircleAvatar(
            radius: 14,
            backgroundColor: color.withValues(alpha: 0.15),
            child: Icon(icon, size: 15, color: color),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Text(
              label,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(color: scheme.onSurface, fontWeight: FontWeight.w600),
            ),
          ),
          Text(
            '••••••',
            style: TextStyle(color: scheme.onSurface, fontWeight: FontWeight.w700),
          ),
        ],
      ),
    );
    // Banner toàn ứng dụng (cùng token với trang chủ), theo bảng màu đang xem trước
    final hero = BannerBuilder(
      builder: (context, t) => AppCard(
        padding: const EdgeInsets.all(14),
        gradient: t.gradient,
        child: masked('Tổng số dư', color: t.foreground, size: 20),
      ),
    );
    final List<Widget> children = switch (screen) {
      PreviewScreen.home => [
        title(style.greeting ? greetingText(DateTime.now(), name) : (name == null ? 'Xin chào 👋' : 'Chào $name 👋')),
        Text('Xem trước · số tiền đã ẩn', style: TextStyle(fontSize: 11, color: scheme.onSurfaceVariant)),
        const SizedBox(height: 10),
        hero,
        const SizedBox(height: 8),
        Row(
          children: [
            Expanded(
              child: AppCard(padding: const EdgeInsets.all(12), child: masked('Thu tháng này')),
            ),
            const SizedBox(width: 8),
            Expanded(
              child: AppCard(padding: const EdgeInsets.all(12), child: masked('Chi tháng này')),
            ),
          ],
        ),
        const SectionTitle('Gần đây'),
        AppCard(padding: const EdgeInsets.symmetric(vertical: 2), child: row(Icons.restaurant, AppColors.expense, 'Ăn uống')),
      ],
      PreviewScreen.transactions => [
        title('Giao dịch'),
        const SizedBox(height: 8),
        AppCard(
          padding: const EdgeInsets.symmetric(vertical: 4),
          child: Column(
            children: [
              row(Icons.restaurant, AppColors.expense, 'Ăn uống'),
              row(Icons.payments_rounded, AppColors.income, 'Lương'),
              row(Icons.local_gas_station_rounded, AppColors.expense, 'Xăng xe'),
              row(Icons.shopping_bag_rounded, AppColors.expense, 'Mua sắm'),
            ],
          ),
        ),
      ],
      PreviewScreen.stats => [
        title('Thống kê'),
        const SizedBox(height: 8),
        AppCard(
          padding: const EdgeInsets.all(14),
          child: SizedBox(
            height: 92,
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.end,
              children: [
                for (final (i, h) in const [0.4, 0.7, 0.55, 0.9, 0.35, 0.65].indexed) ...[
                  if (i > 0) const SizedBox(width: 8),
                  Expanded(
                    child: FractionallySizedBox(
                      heightFactor: h,
                      child: DecoratedBox(
                        decoration: BoxDecoration(
                          color: (i.isEven ? AppColors.expense : AppColors.income).withValues(alpha: 0.85),
                          borderRadius: BorderRadius.circular(6),
                        ),
                      ),
                    ),
                  ),
                ],
              ],
            ),
          ),
        ),
        const SizedBox(height: 8),
        Row(
          children: [
            Expanded(
              child: AppCard(padding: const EdgeInsets.all(12), child: masked('Thu')),
            ),
            const SizedBox(width: 8),
            Expanded(
              child: AppCard(padding: const EdgeInsets.all(12), child: masked('Chi')),
            ),
          ],
        ),
      ],
      PreviewScreen.calendar => [
        title('Lịch'),
        const SizedBox(height: 8),
        AppCard(
          padding: const EdgeInsets.all(10),
          child: Column(
            children: [
              for (var w = 0; w < 4; w++)
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: 4),
                  child: Row(
                    children: [
                      for (var d = 1; d <= 7; d++)
                        Expanded(
                          child: Center(
                            child: Container(
                              width: 26,
                              height: 26,
                              alignment: Alignment.center,
                              decoration: w * 7 + d == 12 ? BoxDecoration(color: scheme.primary, shape: BoxShape.circle) : null,
                              child: Text(
                                '${w * 7 + d}',
                                style: TextStyle(fontSize: 12, fontWeight: FontWeight.w600, color: w * 7 + d == 12 ? scheme.onPrimary : scheme.onSurface),
                              ),
                            ),
                          ),
                        ),
                    ],
                  ),
                ),
            ],
          ),
        ),
      ],
      PreviewScreen.menu => [
        title('Menu'),
        const SizedBox(height: 8),
        AppCard(
          padding: const EdgeInsets.all(12),
          child: Wrap(
            spacing: 12,
            runSpacing: 12,
            children: [
              for (final (icon, label) in const [
                (Icons.account_balance_wallet_outlined, 'Tài khoản'),
                (Icons.donut_large_rounded, 'Ngân sách'),
                (Icons.savings_outlined, 'Hũ'),
                (Icons.favorite_border_rounded, 'Tình yêu'),
                (Icons.settings_outlined, 'Cài đặt'),
                (Icons.trending_up_rounded, 'Thị trường'),
              ])
                SizedBox(
                  width: 64,
                  child: Column(
                    children: [
                      Icon(icon, color: scheme.primary),
                      const SizedBox(height: 4),
                      Text(
                        label,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(fontSize: 11, color: scheme.onSurface),
                      ),
                    ],
                  ),
                ),
            ],
          ),
        ),
      ],
    };
    // Như màn hình điện thoại: phần dưới bị cắt thay vì tràn (ô thấp / chữ lớn)
    return IgnorePointer(
      child: SingleChildScrollView(
        physics: const NeverScrollableScrollPhysics(),
        padding: const EdgeInsets.fromLTRB(14, 14, 14, 0),
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: children),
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
