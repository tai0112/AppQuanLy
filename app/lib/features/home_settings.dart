import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import '../core/ui.dart';
import '../providers.dart';
import 'registry.dart';
import '../data/local_store.dart' show E;
import 'balance_card.dart' show showBalanceCardSettings;
import 'home.dart';
import 'home_plan.dart' show showPlanSettings;
import 'home_style_view.dart';
import 'banner_settings.dart';
import 'market.dart' show marketHomeAvailable, marketProvider;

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
  /// Mẫu có dự báo: bật thêm bốn dòng dự báo trên thẻ số dư. Chỉ vào bản nháp, bấm Lưu mới áp dụng.
  static const smartPreset = ('Tài chính thông minh', Icons.insights_rounded, [
    'balance', 'alert', 'quick', 'entry', 'spendtoday', 'upcoming', 'budgets', 'chart', 'recent', 'utilities',
  ]);
  static const icons = <String, IconData>{
    'alert': Icons.warning_amber_rounded,
    'spendtoday': Icons.today_rounded,
    'upcoming': Icons.upcoming_outlined,
    'entry': Icons.edit_note_rounded,
    'balance': Icons.account_balance_wallet_outlined,
    'quick': Icons.bolt_rounded,
    'utilities': Icons.grid_view_rounded,
    'budgets': Icons.donut_large_rounded,
    'chart': Icons.bar_chart_rounded,
    'jars': Icons.savings_outlined,
    'love': Icons.favorite_border_rounded,
    'today': Icons.calendar_today_outlined,
    'recent': Icons.receipt_long_rounded,
    'debts': Icons.handshake_outlined,
    'rental': Icons.home_work_outlined,
    'rates': Icons.currency_exchange_rounded,
    'gold': Icons.diamond_outlined,
    'fuel': Icons.local_gas_station_outlined,
    'networth': Icons.account_balance_outlined,
    'important': Icons.event_note_outlined,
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

  void smart() {
    preset(smartPreset.$3);
    setState(() => layout = layout.copyWith(
      balanceCard: layout.balanceCard.copyWith(forecast: true, forecastDelta: true, forecastLow: true, forecastChart: true),
    ));
  }

  /// Bảng tuỳ chỉnh thẻ số dư tự lưu → nhập lại phần đó vào bản nháp, giữ các thay đổi bố cục chưa lưu.
  Future<void> balanceCard() async {
    final store = ref.read(storeProvider);
    final before = HomeLayout.of(store).toJson().toString();
    await showBalanceCardSettings(context);
    if (!mounted) return;
    final now = HomeLayout.of(store);
    if (now.toJson().toString() == before) return;
    setState(() {
      final hidden = {...layout.hidden};
      now.hidden.contains('networth') ? hidden.add('networth') : hidden.remove('networth');
      layout = layout.copyWith(balanceCard: now.balanceCard, hideMoney: now.hideMoney, hidden: hidden);
      original = now.toJson().toString();
    });
  }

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
    final market = ref.watch(marketProvider).config;
    // Khối Nhà cho thuê không hiện gì khi chưa có nhà → ghi rõ để khỏi tưởng bật mà lỗi
    final noHouse = !ref.read(storeProvider).all(E.rentalProperties).any((p) => p['isArchived'] != true);
    final visible = layout.order.where((id) => !layout.hidden.contains(id)).toList();
    final mode = layout.compact ? 'compact' : layout.detailed ? 'detail' : 'normal';

    Widget heading(String title, [String? subtitle]) => Padding(
      padding: const EdgeInsets.only(top: 20, bottom: 10),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Text(title, style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w800)),
        if (subtitle != null) ...[const SizedBox(height: 4), Text(subtitle, style: TextStyle(fontSize: 12, color: scheme.onSurfaceVariant))],
      ]),
    );

    Widget presetCard((String, IconData, List<String>) p, {VoidCallback? onTap}) {
      final active = visible.join(',') == p.$3.join(',');
      return Expanded(child: InkWell(
        borderRadius: BorderRadius.circular(16),
        onTap: onTap ?? () => preset(p.$3),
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
            const SizedBox(height: 10),
            Row(children: [presetCard(smartPreset, onTap: smart)]),
            heading('Dự báo và mức chi', 'Mỗi dòng trên thẻ số dư có công tắc riêng. Ẩn cả thẻ vẫn giữ các lựa chọn này.'),
            AppCard(padding: const EdgeInsets.symmetric(horizontal: 6), child: Column(children: [
              ListTile(
                leading: const Icon(Icons.account_balance_wallet_outlined),
                title: const Text('Tuỳ chỉnh thẻ số dư'),
                trailing: const Icon(Icons.chevron_right_rounded),
                onTap: balanceCard,
              ),
              const Divider(height: 1),
              ListTile(
                leading: const Icon(Icons.event_available_outlined),
                title: const Text('Mốc, ví và mức giữ lại'),
                trailing: const Icon(Icons.chevron_right_rounded),
                onTap: () => showPlanSettings(context),
              ),
            ])),
            heading('Mật độ hiển thị'),
            AppCard(child: Wrap(spacing: 8, runSpacing: 4, children: [
              for (final (id, label) in const [('compact', 'Thu gọn'), ('normal', 'Tiêu chuẩn'), ('detail', 'Chi tiết')])
                ChoiceChip(label: Text(label), selected: mode == id, onSelected: (_) => change(compact: id == 'compact', detailed: id == 'detail')),
            ])),
            heading('Màu banner', 'Một màu cho mọi thẻ tổng quan (trang chủ, tài khoản, hũ, công nợ…). Chữ tự đổi sáng / tối để luôn đọc rõ.'),
            BannerLinkCard(onTap: () => context.push('/settings/banner')),
            heading('Thành phần trang chủ', 'Giữ tay ở biểu tượng kéo để đổi thứ tự.'),
            // Số khối đang bật theo nhóm
            Wrap(spacing: 8, runSpacing: 8, children: [
              for (final MapEntry(key: g, value: (on, total)) in layout.groupCounts.entries)
                Chip(
                  visualDensity: VisualDensity.compact,
                  label: Text('$g $on/$total'),
                  backgroundColor: on > 0 ? scheme.primaryContainer : null,
                  side: BorderSide(color: scheme.outlineVariant.withValues(alpha: .5)),
                ),
            ]),
            const SizedBox(height: 10),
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
                      Text(
                        [
                          HomeLayout.byId[id]!.group,
                          layout.hidden.contains(id) ? 'Đang ẩn' : 'Đang hiển thị',
                          // Máy chủ tắt luôn thắng công tắc người dùng
                          if (HomeLayout.byId[id]!.marketKind != null && market != null && !marketHomeAvailable(market, HomeLayout.byId[id]!.marketKind!))
                            id == 'rates' ? 'giá thị trường đang tắt' : 'máy chủ đang tắt',
                          if (id == 'rental' && noHouse) 'chưa có nhà nên không hiện',
                        ].join(' · '),
                        style: TextStyle(fontSize: 11, color: scheme.onSurfaceVariant),
                      ),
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
