import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:image_picker/image_picker.dart';
import '../core/ui.dart';
import '../data/home_style.dart';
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

  /// Phong cách trang chủ đang chỉnh (lưu trên máy, tách khỏi bố cục đồng bộ).
  late HomeStyle style;
  late HomeStyle originalStyle;
  late String owner;
  bool saved = false;
  bool saving = false;
  bool picking = false;
  bool confirming = false;
  bool get dirty => layout.toJson().toString() != original || style != originalStyle;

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
    style = originalStyle = ref.read(homeStyleProvider);
    owner = ref.read(homeStyleOwnerProvider);
  }

  @override
  void dispose() {
    // Huỷ / đóng: xoá ảnh nền tạm đã chọn mà chưa áp dụng (chỉ kho ảnh nền, không đụng ảnh giao dịch)
    if (!saved) HomeStyleRepo.instance?.cleanup(owner);
    super.dispose();
  }

  void restyle(HomeStyle s) => setState(() => style = s);

  /// Chọn ảnh từ thư viện (người dùng chủ động, quyền sẵn có). Huỷ chọn → không đổi gì.
  Future<void> pickWallpaper() async {
    final repo = HomeStyleRepo.instance;
    if (repo == null || picking) return;
    setState(() => picking = true);
    try {
      XFile? file;
      try {
        file = await ImagePicker().pickImage(source: ImageSource.gallery, requestFullMetadata: false);
      } on PlatformException catch (e) {
        if (mounted) {
          showToast(
            context,
            e.code.contains('access_denied') ? 'Chưa có quyền truy cập ảnh. Bật trong Cài đặt của máy.' : 'Không mở được ảnh: ${e.message ?? e.code}',
            error: true,
          );
        }
        return;
      }
      if (file == null || !mounted) return;
      final raw = await file.readAsBytes();
      // Tạo bản nền riêng: xoay theo EXIF, ≤1920px, ≤2MB, bỏ metadata vị trí (ảnh gốc giữ nguyên)
      final processed = await compute(processWallpaper, raw);
      if (!mounted) return;
      if (processed == null) {
        showToast(context, 'Không đọc được ảnh này, hãy chọn ảnh khác', error: true);
        return;
      }
      final id = await repo.addWallpaper(owner, processed.bytes);
      if (!mounted) return;
      restyle(style.withWallpaper(id, processed));
      if (processed.busy) showToast(context, 'Ảnh nhiều chi tiết: đã chọn phạm vi "Vùng chào hỏi" cho dễ đọc');
    } catch (e) {
      if (mounted) showToast(context, 'Không dùng được ảnh: $e', error: true);
    } finally {
      if (mounted) setState(() => picking = false);
    }
  }

  void change({List<String>? order, Set<String>? hidden, bool? compact, bool? detailed, bool? hideMoney, int? recentCount}) {
    setState(() => layout = HomeLayout(
      order: order ?? [...layout.order],
      hidden: hidden ?? {...layout.hidden},
      compact: compact ?? layout.compact,
      detailed: detailed ?? layout.detailed,
      hideMoney: hideMoney ?? layout.hideMoney,
      recentCount: recentCount ?? layout.recentCount,
    ));
  }

  void preset(List<String> visible) => change(
    order: [...visible, ...HomeLayout.labels.keys.where((id) => !visible.contains(id))],
    hidden: HomeLayout.labels.keys.where((id) => !visible.contains(id)).toSet(),
  );

  void preview() {
    // Xem trước luôn ẩn số tiền (cả với trình đọc màn hình); dùng đúng renderer của trang chủ.
    final snapshot = HomeLayout.fromJson({...layout.toJson(), 'hideMoney': true});
    final s = style;
    Navigator.of(context).push(MaterialPageRoute<void>(
      builder: (_) => Scaffold(appBar: AppBar(title: const Text('Xem trước trang chủ')), body: HomePage(previewLayout: snapshot, previewStyle: s)),
    ));
  }

  void close() {
    setState(() => saved = true);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) Navigator.of(context).pop();
    });
  }

  Widget styleSection(ColorScheme scheme) {
    final seed = seedOf(ref.read(storeProvider));
    final tone = style.isClassic ? null : toneFor(style, homeThemeFor(context, style, seed));
    Widget label(String text) => Padding(
      padding: const EdgeInsets.only(top: 12, bottom: 6),
      child: Text(text, style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w700, color: scheme.onSurfaceVariant)),
    );
    Widget chips(List<(String, String)> items, String value, ValueChanged<String> onSelected) => Wrap(spacing: 8, runSpacing: 4, children: [
      for (final (id, text) in items) ChoiceChip(label: Text(text), selected: value == id, onSelected: (_) => onSelected(id)),
    ]);
    return AppCard(
      padding: const EdgeInsets.fromLTRB(12, 14, 12, 8),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        SingleChildScrollView(
          scrollDirection: Axis.horizontal,
          child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
            for (final info in HomePresetInfo.all)
              Padding(
                padding: const EdgeInsets.only(right: 4),
                child: HomePresetTile(
                  info: info,
                  style: style,
                  selected: style.preset == info.id,
                  onTap: () {
                    if (info.id == HomeStyle.personal && style.wallpaperId == null) {
                      pickWallpaper();
                    } else {
                      restyle(style.copyWith(preset: info.id));
                    }
                  },
                ),
              ),
          ]),
        ),
        const SizedBox(height: 8),
        HomeStylePreview(
          style: style,
          onAlign: (x, y) => restyle(style.copyWith(alignX: x, alignY: y)),
        ),
        if (picking) const Padding(padding: EdgeInsets.only(top: 8), child: LinearProgressIndicator()),
        if (style.isPersonal) ...[
          const SizedBox(height: 8),
          Text('Kéo trong ô xem trước để chọn vùng ảnh hiển thị.', style: TextStyle(fontSize: 12, color: scheme.onSurfaceVariant)),
          Wrap(spacing: 8, children: [
            TextButton.icon(onPressed: picking ? null : pickWallpaper, icon: const Icon(Icons.photo_library_outlined), label: const Text('Đổi ảnh')),
            TextButton.icon(
              onPressed: style.alignX == 0 && style.alignY == 0 ? null : () => restyle(style.copyWith(alignX: 0, alignY: 0)),
              icon: const Icon(Icons.center_focus_strong_outlined),
              label: const Text('Căn giữa'),
            ),
            TextButton.icon(
              onPressed: () => restyle(style.withoutWallpaper()),
              icon: const Icon(Icons.delete_outline_rounded),
              label: const Text('Xóa ảnh'),
            ),
          ]),
          label('Vị trí ảnh'),
          Row(children: [
            const Icon(Icons.swap_horiz_rounded, size: 18),
            Expanded(child: Slider(value: style.alignX, min: -1, max: 1, label: 'Ngang', onChanged: (v) => restyle(style.copyWith(alignX: v)))),
            const Icon(Icons.swap_vert_rounded, size: 18),
            Expanded(child: Slider(value: style.alignY, min: -1, max: 1, label: 'Dọc', onChanged: (v) => restyle(style.copyWith(alignY: v)))),
          ]),
          label('Độ phủ nền: ${(style.overlay * 100).round()}%'),
          Slider(
            value: style.overlay,
            max: HomeStyle.maxOverlay,
            divisions: 16,
            label: '${(style.overlay * 100).round()}%',
            onChanged: (v) => restyle(style.copyWith(overlay: v)),
          ),
          if (tone != null && tone.scrim > style.overlay + 0.005)
            Text(
              'Tự tăng lên ${(tone.scrim * 100).round()}% để chữ và số luôn đủ tương phản.',
              style: TextStyle(fontSize: 12, color: scheme.onSurfaceVariant),
            ),
        ],
        if (!style.isClassic) ...[
          label('Phạm vi nền'),
          chips(const [(HomeStyle.scopeFull, 'Toàn trang'), (HomeStyle.scopeHero, 'Vùng chào hỏi')], style.scope, (v) => restyle(style.copyWith(scope: v))),
          label('Kiểu thẻ'),
          chips(
            const [(HomeStyle.cardSolid, 'Đặc'), (HomeStyle.cardSoft, 'Mềm'), (HomeStyle.cardGlass, 'Kính nhẹ')],
            style.cardStyle,
            (v) => restyle(style.copyWith(cardStyle: v)),
          ),
        ],
        const SizedBox(height: 4),
        SwitchListTile(
          contentPadding: const EdgeInsets.symmetric(horizontal: 4),
          title: const Text('Lời chào theo buổi'),
          subtitle: const Text('Chào buổi sáng / trưa / chiều / tối'),
          value: style.greeting,
          onChanged: (v) => restyle(style.copyWith(greeting: v)),
        ),
        Align(
          alignment: Alignment.centerLeft,
          child: TextButton.icon(
            onPressed: style == HomeStyle.defaults ? null : () => restyle(HomeStyle.defaults),
            icon: const Icon(Icons.format_color_reset_outlined),
            label: const Text('Khôi phục phong cách mặc định'),
          ),
        ),
      ]),
    );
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
            heading('Phong cách trang chủ', 'Nền, kiểu thẻ và lời chào. Chỉ lưu trên máy này, không đổi bố cục hay dữ liệu.'),
            styleSection(scheme),
            heading('Mẫu bố cục', 'Chọn mẫu hoặc tự sắp xếp theo ý bạn.'),
            Row(children: [presetCard(presets[0]), const SizedBox(width: 10), presetCard(presets[1])]),
            const SizedBox(height: 10),
            Row(children: [presetCard(presets[2]), const SizedBox(width: 10), presetCard(presets[3])]),
            heading('Mật độ hiển thị'),
            AppCard(child: Wrap(spacing: 8, runSpacing: 4, children: [
              for (final (id, label) in const [('compact', 'Thu gọn'), ('normal', 'Tiêu chuẩn'), ('detail', 'Chi tiết')])
                ChoiceChip(label: Text(label), selected: mode == id, onSelected: (_) => change(compact: id == 'compact', detailed: id == 'detail')),
            ])),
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
            Expanded(child: FilledButton(onPressed: saved || saving || picking ? null : () async {
              setState(() => saving = true);
              layout.save(ref.read(storeProvider));
              try {
                await ref.read(homeStyleProvider.notifier).apply(style);
              } catch (e) {
                if (mounted) showToast(context, 'Không lưu được phong cách: $e', error: true);
              }
              if (!mounted) return;
              setState(() => saving = false);
              close();
            }, child: const Text('Lưu cấu hình'))),
          ]),
        )),
      ),
    );
  }
}
