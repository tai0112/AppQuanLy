// Màu banner toàn ứng dụng: token dùng chung cho mọi thẻ tổng quan + màn chỉnh (Cài đặt › Giao diện & phong cách › Màu banner toàn ứng dụng).
// Bản nháp chỉ ghi khi bấm "Lưu" (một lần, gộp vào cấu hình); Huỷ / quay lại không ghi; "Đặt lại" chỉ đụng tới banner.
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../core/theme.dart';
import '../core/ui.dart';
import '../data/banner_style.dart';
import '../data/home_style.dart' show contrastRatio;
import '../data/local_store.dart';
import '../providers.dart';
import 'color_picker.dart';

/// Token banner hiện tại (theo dõi AppSettings → đổi màu là mọi thẻ cập nhật). [style] = bản nháp đang xem trước.
BannerTokens bannerTokensOf(WidgetRef ref, BuildContext context, {GlobalBannerStyle? style}) {
  final store = ref.watchTables(const [E.appSettings]);
  return GlobalBannerResolver.resolve(style ?? GlobalBannerRepo.of(store), Theme.of(context).colorScheme.primary);
}

/// Mẫu thẻ tổng quan dùng token — xem trước trong màn chỉnh và Cấu hình trang chủ.
class BannerPreview extends StatelessWidget {
  const BannerPreview({super.key, required this.tokens});
  final BannerTokens tokens;

  @override
  Widget build(BuildContext context) {
    final t = tokens;
    return AnimatedContainer(
      duration: const Duration(milliseconds: 320),
      curve: Curves.easeOutCubic,
      padding: const EdgeInsets.all(16),
      decoration: t.decoration(radius: BorderRadius.circular(AppRadius.lg)),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          Text('Tổng số dư', style: TextStyle(color: t.mutedForeground, fontSize: 12)),
          Text(
            '12.345.678 đ',
            style: TextStyle(color: t.foreground, fontWeight: FontWeight.w800, fontSize: 22),
          ),
          const SizedBox(height: 8),
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
            decoration: BoxDecoration(color: t.insetSurface, borderRadius: BorderRadius.circular(10)),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(Icons.south_west_rounded, size: 14, color: t.icon),
                const SizedBox(width: 6),
                Text('Thu tháng này', style: TextStyle(color: t.mutedForeground, fontSize: 11)),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

/// Thẻ liên kết tới màn chỉnh banner (dùng ở Cài đặt và Cấu hình trang chủ).
class BannerLinkCard extends ConsumerWidget {
  const BannerLinkCard({super.key, required this.onTap});
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final t = bannerTokensOf(ref, context);
    final style = GlobalBannerRepo.of(ref.read(storeProvider));
    final scheme = Theme.of(context).colorScheme;
    return AppCard(
      onTap: onTap,
      padding: const EdgeInsets.all(12),
      child: Row(
        children: [
          Container(
            width: 52,
            height: 36,
            decoration: t.decoration(radius: BorderRadius.circular(10)),
            alignment: Alignment.center,
            child: Text(
              'Aa',
              style: TextStyle(color: t.foreground, fontWeight: FontWeight.w800),
            ),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Text('Màu banner toàn ứng dụng', style: TextStyle(fontWeight: FontWeight.w700)),
                Text(bannerModeLabel(style), style: TextStyle(fontSize: 12, color: scheme.onSurfaceVariant)),
              ],
            ),
          ),
          Icon(Icons.chevron_right_rounded, color: scheme.onSurfaceVariant),
        ],
      ),
    );
  }
}

String bannerModeLabel(GlobalBannerStyle s) => switch (s.mode) {
  GlobalBannerStyle.solid => 'Một màu · ${s.solidHex}',
  GlobalBannerStyle.gradient => 'Chuyển sắc · ${s.startHex} → ${s.endHex} · ${s.angleDeg.round()}°',
  _ => 'Theo chủ đề',
};

class GlobalBannerPage extends ConsumerStatefulWidget {
  const GlobalBannerPage({super.key});
  @override
  ConsumerState<GlobalBannerPage> createState() => _GlobalBannerPageState();
}

class _GlobalBannerPageState extends ConsumerState<GlobalBannerPage> {
  late final GlobalBannerStyle original = GlobalBannerRepo.of(ref.read(storeProvider));
  late GlobalBannerStyle draft = original;
  bool leaving = false;
  bool get dirty => draft != original;

  void set(GlobalBannerStyle s) => setState(() => draft = s);

  /// Chuyển chế độ: điền sẵn màu hợp lý từ trạng thái đang thấy (không để trống).
  void setMode(String mode, BannerTokens shown) {
    final first = colorHex(shown.raw.first), last = colorHex(shown.raw.last);
    set(switch (mode) {
      GlobalBannerStyle.solid => draft.copyWith(mode: mode, solidHex: draft.solidHex ?? first),
      GlobalBannerStyle.gradient => draft.copyWith(mode: mode, startHex: draft.startHex ?? first, endHex: draft.endHex ?? last),
      _ => draft.copyWith(mode: mode),
    });
  }

  Future<void> pick(String which) async {
    final current = switch (which) {
      'solid' => draft.solidHex,
      'start' => draft.startHex,
      _ => draft.endHex,
    };
    final c = await showAdvancedColorPicker(context, initial: parseHex(current) ?? Theme.of(context).colorScheme.primary, title: 'Màu banner');
    if (c == null) return;
    final h = colorHex(c);
    set(switch (which) {
      'solid' => draft.copyWith(solidHex: h),
      'start' => draft.copyWith(startHex: h),
      _ => draft.copyWith(endHex: h),
    });
  }

  void save() {
    GlobalBannerRepo.save(ref.read(storeProvider), draft);
    leave();
  }

  void leave() {
    setState(() => leaving = true);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) Navigator.of(context).pop();
    });
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final t = bannerTokensOf(ref, context, style: draft);
    final ratio = [for (final c in t.gradient.colors) contrastRatio(t.foreground, c)].reduce((a, b) => a < b ? a : b);

    Widget swatch(String label, String? hex, VoidCallback onTap) => Expanded(
      child: Semantics(
        button: true,
        label: '$label ${hex ?? ''}',
        child: AppCard(
          onTap: onTap,
          padding: const EdgeInsets.all(10),
          child: Row(
            children: [
              AnimatedContainer(
                duration: const Duration(milliseconds: 220),
                width: 32,
                height: 32,
                decoration: BoxDecoration(
                  color: parseHex(hex) ?? scheme.primary,
                  shape: BoxShape.circle,
                  border: Border.all(color: scheme.outlineVariant),
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(label, style: TextStyle(fontSize: 11, color: scheme.onSurfaceVariant)),
                    Text(hex ?? '—', style: const TextStyle(fontWeight: FontWeight.w700)),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );

    Widget heading(String s) => Padding(
      padding: const EdgeInsets.only(top: 18, bottom: 8),
      child: Text(s, style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w800)),
    );

    return PopScope(
      canPop: leaving || !dirty,
      onPopInvokedWithResult: (didPop, _) async {
        if (didPop) return;
        final discard = await confirm(context, 'Bỏ thay đổi?', message: 'Màu banner chưa được lưu.', ok: 'Bỏ thay đổi', danger: true);
        if (discard && mounted) leave();
      },
      child: Scaffold(
        appBar: AppBar(
          title: const Text('Màu banner toàn ứng dụng'),
          actions: [TextButton(onPressed: draft == GlobalBannerStyle.defaults ? null : () => set(GlobalBannerStyle.defaults), child: const Text('Đặt lại'))],
        ),
        body: ListView(
          padding: const EdgeInsets.fromLTRB(16, 8, 16, 24),
          children: [
            BannerPreview(tokens: t),
            const SizedBox(height: 8),
            Text(
              'Chữ ${t.darkText ? 'tối' : 'sáng'} · tương phản ${ratio.toStringAsFixed(1)}:1${t.scrim != null ? ' · đã thêm lớp phủ để chữ đọc rõ' : ''}',
              style: TextStyle(fontSize: 12, color: scheme.onSurfaceVariant),
            ),
            Text(
              'Áp dụng cho thẻ tổng quan: Trang chủ, Tài khoản, Hũ, Công nợ, Tài sản ròng, Nhắc nhở, Lịch trình, Cài đặt.',
              style: TextStyle(fontSize: 12, color: scheme.onSurfaceVariant),
            ),
            heading('Kiểu màu'),
            SegmentedButton<String>(
              segments: const [
                ButtonSegment(value: GlobalBannerStyle.theme, label: Text('Theo chủ đề'), icon: Icon(Icons.auto_awesome_rounded)),
                ButtonSegment(value: GlobalBannerStyle.solid, label: Text('Một màu')),
                ButtonSegment(value: GlobalBannerStyle.gradient, label: Text('Chuyển sắc')),
              ],
              selected: {draft.mode},
              showSelectedIcon: false,
              onSelectionChanged: (s) => setMode(s.first, t),
            ),
            AnimatedSize(
              duration: const Duration(milliseconds: 240),
              curve: Curves.easeOutCubic,
              alignment: Alignment.topCenter,
              child: switch (draft.mode) {
                GlobalBannerStyle.solid => Padding(
                  padding: const EdgeInsets.only(top: 12),
                  child: Row(children: [swatch('Màu nền', draft.solidHex, () => pick('solid'))]),
                ),
                GlobalBannerStyle.gradient => Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    const SizedBox(height: 12),
                    Row(
                      children: [
                        swatch('Màu đầu', draft.startHex, () => pick('start')),
                        IconButton(
                          tooltip: 'Đảo màu',
                          onPressed: () => set(draft.copyWith(startHex: draft.endHex, endHex: draft.startHex)),
                          icon: const Icon(Icons.swap_horiz_rounded),
                        ),
                        swatch('Màu cuối', draft.endHex, () => pick('end')),
                      ],
                    ),
                    const SizedBox(height: 8),
                    Row(
                      children: [
                        const Text('Góc'),
                        Expanded(
                          child: Slider(
                            value: draft.angleDeg,
                            min: 0,
                            max: 345,
                            divisions: 23,
                            label: '${draft.angleDeg.round()}°',
                            onChanged: (v) => set(draft.copyWith(angleDeg: v)),
                          ),
                        ),
                        SizedBox(width: 44, child: Text('${draft.angleDeg.round()}°', textAlign: TextAlign.end)),
                      ],
                    ),
                  ],
                ),
                _ => Padding(
                  padding: const EdgeInsets.only(top: 10),
                  child: Text('Dùng màu chủ đạo của phong cách đang áp dụng.', style: TextStyle(fontSize: 12, color: scheme.onSurfaceVariant)),
                ),
              },
            ),
            heading('Gợi ý'),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                ActionChip(
                  avatar: Container(
                    width: 18,
                    height: 18,
                    decoration: const BoxDecoration(
                      shape: BoxShape.circle,
                      gradient: LinearGradient(colors: [Color(0xFFFADADD), Color(0xFFF5B5D2)]),
                    ),
                  ),
                  label: const Text('Hồng pastel'),
                  onPressed: () => set(GlobalBannerStyle.pastelPink),
                ),
                for (final c in AppColors.seeds.take(5))
                  ActionChip(
                    avatar: CircleAvatar(backgroundColor: c, radius: 9),
                    label: Text(colorHex(c)),
                    onPressed: () => set(draft.copyWith(mode: GlobalBannerStyle.solid, solidHex: colorHex(c))),
                  ),
              ],
            ),
            heading('Màu chữ'),
            Wrap(
              spacing: 8,
              children: [
                for (final (id, label) in const [
                  (GlobalBannerStyle.policyAuto, 'Tự động (WCAG)'),
                  (GlobalBannerStyle.policyLight, 'Chữ sáng'),
                  (GlobalBannerStyle.policyDark, 'Chữ tối'),
                ])
                  ChoiceChip(
                    label: Text(label),
                    selected: draft.contrastPolicy == id,
                    onSelected: (_) => set(draft.copyWith(contrastPolicy: id)),
                  ),
              ],
            ),
          ],
        ),
        bottomNavigationBar: SafeArea(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(16, 8, 16, 12),
            child: Row(
              children: [
                Expanded(
                  child: OutlinedButton(onPressed: () => Navigator.of(context).maybePop(), child: const Text('Huỷ')),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: FilledButton(onPressed: dirty && !leaving ? save : null, child: const Text('Lưu')),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// Dựng phần tử với token banner hiện tại (không cần WidgetRef ở màn gọi).
class BannerBuilder extends ConsumerWidget {
  const BannerBuilder({super.key, required this.builder});
  final Widget Function(BuildContext context, BannerTokens t) builder;

  @override
  Widget build(BuildContext context, WidgetRef ref) => builder(context, bannerTokensOf(ref, context));
}
