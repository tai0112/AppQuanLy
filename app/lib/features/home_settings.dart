import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import '../core/theme.dart';
import '../core/ui.dart';
import '../providers.dart';
import 'registry.dart';
import 'home.dart';
import 'home_style_view.dart';

class HomeSettingsPage extends ConsumerStatefulWidget {
  const HomeSettingsPage({super.key});
  @override
  ConsumerState<HomeSettingsPage> createState() => _HomeSettingsPageState();
}

class _HomeSettingsPageState extends ConsumerState<HomeSettingsPage> {
  late HomeLayout layout;
  late String original;
  bool saved = false;
  bool confirming = false;
  bool get dirty => layout.toJson().toString() != original;

  static const presets = <(String, IconData, List<String>)>[
    ('Tài chính', Icons.account_balance_wallet_outlined, ['balance', 'quick', 'chart', 'budgets', 'jars', 'recent', 'utilities']),
    ('Tối giản', Icons.dashboard_outlined, ['balance', 'quick', 'utilities']),
    ('Cuộc sống', Icons.calendar_today_outlined, ['today', 'quick', 'utilities', 'love', 'balance']),
    ('Cặp đôi', Icons.favorite_border_rounded, ['love', 'today', 'utilities', 'quick']),
  ];
  static const icons = <String, IconData>{
    'balance': Icons.account_balance_wallet_outlined,
    'quick': Icons.bolt_rounded,
    'utilities': Icons.grid_view_rounded,
    'budgets': Icons.donut_large_rounded,
    'chart': Icons.bar_chart_rounded,
    'jars': Icons.savings_outlined,
    'love': Icons.favorite_border_rounded,
    'today': Icons.calendar_today_outlined,
    'recent': Icons.receipt_long_rounded,
  };

  @override
  void initState() {
    super.initState();
    layout = HomeLayout.of(ref.read(storeProvider));
    original = layout.toJson().toString();
  }

  void change({List<String>? order, Set<String>? hidden, bool? compact, bool? detailed, bool? hideMoney, int? recentCount, String? Function()? heroColor}) {
    setState(() => layout = layout.copyWith(
      order: order,
      hidden: hidden,
      compact: compact,
      detailed: detailed,
      hideMoney: hideMoney,
      recentCount: recentCount,
      heroColor: heroColor,
    ));
  }

  void preset(List<String> visible) => change(
    order: [...visible, ...HomeLayout.labels.keys.where((id) => !visible.contains(id))],
    hidden: HomeLayout.labels.keys.where((id) => !visible.contains(id)).toSet(),
  );

  void preview() {
    // Xem trước luôn ẩn số tiền (cả với trình đọc màn hình); dùng đúng renderer của trang chủ.
    final snapshot = HomeLayout.fromJson({...layout.toJson(), 'hideMoney': true});
    Navigator.of(context).push(MaterialPageRoute<void>(
      builder: (_) => Scaffold(appBar: AppBar(title: const Text('Xem trước trang chủ')), body: HomePage(previewLayout: snapshot)),
    ));
  }

  void close() {
    setState(() => saved = true);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) Navigator.of(context).pop();
    });
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final visible = layout.order.where((id) => !layout.hidden.contains(id)).toList();
    final mode = layout.compact ? 'compact' : layout.detailed ? 'detail' : 'normal';

    Widget heading(String title, [String? subtitle]) => Padding(
      padding: const EdgeInsets.only(top: 20, bottom: 10),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Text(title, style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w800)),
        if (subtitle != null) ...[const SizedBox(height: 4), Text(subtitle, style: TextStyle(fontSize: 12, color: scheme.onSurfaceVariant))],
      ]),
    );

    Widget presetCard((String, IconData, List<String>) p) {
      final active = visible.join(',') == p.$3.join(',');
      return Expanded(child: InkWell(
        borderRadius: BorderRadius.circular(16),
        onTap: () => preset(p.$3),
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 180),
          padding: const EdgeInsets.all(12),
          decoration: BoxDecoration(
            color: active ? scheme.primaryContainer : scheme.surfaceContainer,
            borderRadius: BorderRadius.circular(16),
            border: Border.all(color: active ? scheme.primary : scheme.outlineVariant.withValues(alpha: .5)),
          ),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Row(children: [
              Icon(p.$2, size: 21, color: scheme.primary),
              const Spacer(),
              if (active) Icon(Icons.check_circle_rounded, color: scheme.primary, size: 18),
            ]),
            const SizedBox(height: 10),
            Container(
              padding: const EdgeInsets.all(7),
              decoration: BoxDecoration(color: scheme.surface, borderRadius: BorderRadius.circular(9)),
              child: Column(children: [
                for (final (i, id) in p.$3.take(3).indexed) ...[
                  Container(height: i == 0 ? 16 : 9, decoration: BoxDecoration(
                    color: i == 0 ? scheme.primary.withValues(alpha: .65) : scheme.primary.withValues(alpha: .13),
                    borderRadius: BorderRadius.circular(3),
                  ), child: Row(children: [
                    const SizedBox(width: 4),
                    Icon(icons[id], size: i == 0 ? 11 : 7, color: i == 0 ? scheme.onPrimary : scheme.primary),
                  ])),
                  if (i < 2) const SizedBox(height: 4),
                ],
              ]),
            ),
            const SizedBox(height: 8),
            Text(p.$1, style: const TextStyle(fontWeight: FontWeight.w700)),
          ]),
        ),
      ));
    }

    return PopScope(
      canPop: saved || !dirty,
      onPopInvokedWithResult: (didPop, result) async {
        if (didPop || confirming) return;
        confirming = true;
        try {
          final discard = await confirm(context, 'Bỏ thay đổi?', message: 'Cấu hình chưa được lưu.', ok: 'Bỏ thay đổi', danger: true);
          if (discard && mounted) close();
        } finally {
          confirming = false;
        }
      },
      child: Scaffold(
        appBar: AppBar(title: const Text('Cấu hình trang chủ'), actions: [
          IconButton(tooltip: 'Xem trước', icon: const Icon(Icons.visibility_outlined), onPressed: preview),
        ]),
        body: ReorderableListView(
          padding: const EdgeInsets.fromLTRB(16, 4, 16, 24),
          buildDefaultDragHandles: false,
          header: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            AppCard(
              color: scheme.primaryContainer,
              child: Row(children: [
                Icon(Icons.dashboard_customize_outlined, color: scheme.onPrimaryContainer, size: 30),
                const SizedBox(width: 12),
                Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Text('Trang chủ của bạn', style: TextStyle(color: scheme.onPrimaryContainer, fontWeight: FontWeight.w800, fontSize: 16)),
                  const SizedBox(height: 4),
                  Text('${visible.length}/${HomeLayout.labels.length} khối đang hiển thị', style: TextStyle(color: scheme.onPrimaryContainer, fontSize: 12)),
                ])),
                IconButton(tooltip: 'Xem trước', onPressed: preview, icon: Icon(Icons.arrow_forward_rounded, color: scheme.onPrimaryContainer)),
              ]),
            ),
            heading('Giao diện & phong cách', 'Bảng màu, nền, kiểu thẻ và lời chào cho toàn ứng dụng — chỉnh ở màn riêng, không ảnh hưởng bố cục.'),
            HomeStyleLinkCard(onTap: () => context.push('/settings/style')),
            heading('Mẫu bố cục', 'Chọn mẫu hoặc tự sắp xếp theo ý bạn.'),
            Row(children: [presetCard(presets[0]), const SizedBox(width: 10), presetCard(presets[1])]),
            const SizedBox(height: 10),
            Row(children: [presetCard(presets[2]), const SizedBox(width: 10), presetCard(presets[3])]),
            heading('Mật độ hiển thị'),
            AppCard(child: Wrap(spacing: 8, runSpacing: 4, children: [
              for (final (id, label) in const [('compact', 'Thu gọn'), ('normal', 'Tiêu chuẩn'), ('detail', 'Chi tiết')])
                ChoiceChip(label: Text(label), selected: mode == id, onSelected: (_) => change(compact: id == 'compact', detailed: id == 'detail')),
            ])),
            heading('Màu thẻ số dư', 'Màu được tự làm đậm để chữ trắng luôn đọc rõ.'),
            HeroColorPicker(value: layout.heroColor, onChanged: (hex) => change(heroColor: () => hex)),
            heading('Thành phần trang chủ', 'Giữ tay ở biểu tượng kéo để đổi thứ tự.'),
          ]),
          onReorder: (oldIndex, newIndex) {
            final order = [...layout.order];
            if (newIndex > oldIndex) newIndex--;
            order.insert(newIndex, order.removeAt(oldIndex));
            change(order: order);
          },
          children: [
            for (final (i, id) in layout.order.indexed)
              Padding(
                key: ValueKey(id),
                padding: const EdgeInsets.only(bottom: 8),
                child: AppCard(
                  padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
                  child: Row(children: [
                    Container(width: 38, height: 38,
                      decoration: BoxDecoration(color: scheme.primary.withValues(alpha: .10), borderRadius: BorderRadius.circular(12)),
                      child: Icon(icons[id] ?? Icons.widgets_outlined, color: scheme.primary, size: 21)),
                    const SizedBox(width: 10),
                    Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                      Text(HomeLayout.labels[id]!, style: const TextStyle(fontWeight: FontWeight.w700)),
                      Text(layout.hidden.contains(id) ? 'Đang ẩn' : 'Đang hiển thị', style: TextStyle(fontSize: 11, color: scheme.onSurfaceVariant)),
                    ])),
                    Switch(value: !layout.hidden.contains(id), onChanged: (v) {
                      final hidden = {...layout.hidden};
                      if (v) { hidden.remove(id); } else { hidden.add(id); }
                      change(hidden: hidden);
                    }),
                    ReorderableDragStartListener(index: i, child: Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 10),
                      child: Icon(Icons.drag_indicator_rounded, color: scheme.onSurfaceVariant),
                    )),
                  ]),
                ),
              ),
          ],
          footer: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            heading('Tùy chọn khác'),
            AppCard(padding: const EdgeInsets.symmetric(horizontal: 6), child: Column(children: [
              SwitchListTile(
                secondary: const Icon(Icons.visibility_off_outlined),
                title: const Text('Ẩn số tiền'),
                subtitle: const Text('Chỉ ẩn trên trang chủ'),
                value: layout.hideMoney, onChanged: (v) => change(hideMoney: v),
              ),
              const Divider(height: 1),
              ListTile(
                leading: const Icon(Icons.receipt_long_rounded),
                title: const Text('Giao dịch gần đây'),
                trailing: DropdownButton<int>(
                  value: layout.recentCount,
                  underline: const SizedBox.shrink(),
                  items: [for (final n in [3, 6, 10]) DropdownMenuItem(value: n, child: Text('$n'))],
                  onChanged: (n) { if (n != null) change(recentCount: n); },
                ),
              ),
            ])),
            const SizedBox(height: 12),
            TextButton.icon(onPressed: () => setState(() => layout = HomeLayout.defaults()), icon: const Icon(Icons.restart_alt), label: const Text('Khôi phục bố cục mặc định')),
          ]),
        ),
        bottomNavigationBar: SafeArea(child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 8, 16, 12),
          child: Row(children: [
            OutlinedButton.icon(onPressed: preview, icon: const Icon(Icons.visibility_outlined), label: const Text('Xem trước')),
            const SizedBox(width: 10),
            Expanded(child: FilledButton(onPressed: saved ? null : () {
              layout.save(ref.read(storeProvider));
              close();
            }, child: const Text('Lưu cấu hình'))),
          ]),
        )),
      ),
    );
  }
}

/// Chọn màu thẻ "Tổng số dư": xem trước trực tiếp + "Theo màu chủ đạo" + bảng màu (chấm hiện đúng màu sẽ dùng sau khi làm đậm).
class HeroColorPicker extends StatelessWidget {
  const HeroColorPicker({super.key, required this.value, required this.onChanged});
  final String? value;
  final ValueChanged<String?> onChanged;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    Color shown(String? hex) => HomeLayout(order: const [], hidden: const {}, heroColor: hex).heroGradient(scheme.primary).colors.first;
    final gradient = HomeLayout(order: const [], hidden: const {}, heroColor: value).heroGradient(scheme.primary);
    Widget dot({required Color color, required bool selected, required VoidCallback onTap, required String label, IconData? icon}) => Semantics(
      button: true,
      selected: selected,
      label: label,
      child: Pressable(
        onTap: onTap,
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 220),
          curve: Curves.easeOutCubic,
          width: 40,
          height: 40,
          decoration: BoxDecoration(
            shape: BoxShape.circle,
            color: color,
            border: Border.all(color: selected ? scheme.onSurface : Colors.transparent, width: 2.5),
            boxShadow: selected ? [BoxShadow(color: color.withValues(alpha: 0.5), blurRadius: 10)] : null,
          ),
          child: Icon(selected ? Icons.check_rounded : icon, color: Colors.white, size: 20),
        ),
      ),
    );
    return AppCard(
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        // Xem trước: đổi màu mượt (gradient nội suy)
        AnimatedContainer(
          duration: const Duration(milliseconds: 320),
          curve: Curves.easeOutCubic,
          height: 64,
          padding: const EdgeInsets.symmetric(horizontal: 16),
          alignment: Alignment.centerLeft,
          decoration: BoxDecoration(gradient: gradient, borderRadius: BorderRadius.circular(AppRadius.md)),
          child: Column(mainAxisAlignment: MainAxisAlignment.center, crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text('Tổng số dư', style: TextStyle(color: Colors.white.withValues(alpha: 0.8), fontSize: 12)),
            const Text('12.345.678 đ', style: TextStyle(color: Colors.white, fontWeight: FontWeight.w800, fontSize: 18)),
          ]),
        ),
        const SizedBox(height: 14),
        Wrap(spacing: 10, runSpacing: 10, children: [
          dot(
            color: shown(null),
            selected: value == null,
            onTap: () => onChanged(null),
            label: 'Theo màu chủ đạo',
            icon: Icons.auto_awesome_rounded,
          ),
          for (final c in AppColors.palette)
            dot(color: shown(colorHex(c)), selected: value == colorHex(c), onTap: () => onChanged(colorHex(c)), label: 'Màu ${colorHex(c)}'),
        ]),
        const SizedBox(height: 6),
        Text(
          value == null ? 'Đang theo màu chủ đạo (đổi trong Giao diện & phong cách)' : 'Màu riêng cho thẻ số dư',
          style: TextStyle(fontSize: 12, color: scheme.onSurfaceVariant),
        ),
      ]),
    );
  }
}
