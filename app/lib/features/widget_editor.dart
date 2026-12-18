import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../data/background.dart';
import '../data/local_store.dart';
import '../data/lunar.dart';
import '../data/models.dart';
import '../data/widget_actions.dart';
import '../data/widget_config.dart';
import '../data/widget_layout.dart';
import '../data/widget_lunar.dart';
import '../providers.dart';
import 'widget_preview.dart';

/// Mẫu bắt đầu nhanh cho một cỡ (áp vào bản nháp, hoàn tác được).
class WidgetTemplate {
  const WidgetTemplate(this.id, this.title, this.subtitle, this.apply);
  final String id;
  final String title;
  final String subtitle;
  final WidgetSizeConfig Function(WidgetSizeConfig c, WidgetSize size) apply;

  static final all = <WidgetTemplate>[
    WidgetTemplate('balanced', 'Cân bằng', 'Thu/chi + 4 nút', (c, s) => c.copyWith(showMoneyBlock: true, showQuickActions: true, moneyMetric: _metric(s))),
    WidgetTemplate(
      'finance',
      'Ưu tiên tài chính',
      'Số dư + thu/chi + nút',
      (c, s) => c.copyWith(showMoneyBlock: true, showBalance: s != WidgetSize.small, showQuickActions: true, moneyMetric: _metric(s)),
    ),
    WidgetTemplate('calendar', 'Ưu tiên lịch', 'Ẩn số tiền, giữ nút', (c, s) => c.copyWith(showMoneyBlock: false, showBalance: false, showQuickActions: true)),
    WidgetTemplate(
      'quick',
      'Nhập nhanh',
      'Chi · Thu · Chụp · Từ ảnh',
      (c, s) => c.copyWith(showQuickActions: true, quickActionIds: const ['expense', 'income', 'camera', 'scan']),
    ),
    WidgetTemplate(
      'daily',
      'Hằng ngày',
      'Chi · Chụp · Thêm lịch · Đi chợ',
      (c, s) => c.copyWith(showQuickActions: true, quickActionIds: const ['expense', 'camera', 'event', 'grocery']),
    ),
  ];

  static String _metric(WidgetSize s) => s == WidgetSize.small ? MoneyMetric.expense : MoneyMetric.both;
}

/// Trình chỉnh sửa widget toàn màn hình (mục 5 kế hoạch V3): bản nháp + xem trước cập nhật ngay, cấu hình riêng từng cỡ,
/// hoàn tác, Thử chạm (báo đích, không điều hướng), Mẫu / Dữ liệu của tôi. CHỈ ghi kho + App Group khi bấm Lưu.
class WidgetEditorPage extends ConsumerStatefulWidget {
  const WidgetEditorPage({super.key, required this.initial, this.isNew = false, this.initialSize = WidgetSize.medium});
  final WidgetProfile initial;
  final bool isNew;
  final WidgetSize initialSize;

  @override
  ConsumerState<WidgetEditorPage> createState() => WidgetEditorPageState();
}

@visibleForTesting
class WidgetEditorPageState extends ConsumerState<WidgetEditorPage> {
  late WidgetProfile _saved = widget.initial.materialized();
  late WidgetProfile draft = _saved;
  final _undo = <WidgetProfile>[];
  late WidgetSize size = widget.initialSize;
  WidgetPreviewMode mode = WidgetPreviewMode.edit;
  bool sampleData = true;
  int scenario = 0;
  bool compare = false;
  bool collapsed = false;
  String? hint;
  String? highlight;
  late final _name = TextEditingController(text: widget.initial.name);
  final _keys = {
    for (final k in ['layout', 'money', 'quick', 'tap', 'look', 'content']) k: GlobalKey(),
  };

  bool get dirty => widget.isNew || _name.text.trim() != _saved.name || !_same(draft, _saved);
  bool get canUndo => _undo.isNotEmpty;
  WidgetSizeConfig get cfg => draft.sizeConfig(size);

  static bool _same(WidgetProfile a, WidgetProfile b) => a.toJson().toString() == b.toJson().toString();

  @override
  void dispose() {
    _name.dispose();
    super.dispose();
  }

  /// Mọi thay đổi đi qua đây: lưu bước hoàn tác, cập nhật bản nháp (KHÔNG ghi kho / App Group).
  void update(WidgetProfile next) {
    if (_same(next, draft)) return;
    setState(() {
      _undo.add(draft);
      if (_undo.length > 60) _undo.removeAt(0);
      draft = next;
    });
  }

  void updateSize(WidgetSizeConfig c) => update(draft.withSize(size, c));

  void undo() {
    if (_undo.isEmpty) return;
    setState(() => draft = _undo.removeLast());
  }

  void setSize(WidgetSize s) => setState(() {
    size = s;
    highlight = null;
    hint = null;
  });

  void setKind(WidgetKind k) => update(draft.copyWith(kind: k)); // chỉ thay vùng chính; hai khối giữ nguyên

  /// Đổi nút thứ [i]: chọn một nút đã có → hoán đổi vị trí (không trùng).
  void setButton(int i, String id) {
    final ids = List<String>.of(cfg.quickActionIds);
    if (i >= ids.length) return;
    final j = ids.indexOf(id);
    if (j >= 0) ids[j] = ids[i];
    ids[i] = id;
    updateSize(cfg.copyWith(quickActionIds: ids));
  }

  void moveButton(int from, int to) {
    final ids = List<String>.of(cfg.quickActionIds);
    if (from < 0 || from >= ids.length) return;
    final v = ids.removeAt(from);
    ids.insert(to.clamp(0, ids.length), v);
    updateSize(cfg.copyWith(quickActionIds: ids));
  }

  void removeButton(int i) {
    final ids = List<String>.of(cfg.quickActionIds);
    if (ids.length <= 1) return;
    ids.removeAt(i);
    updateSize(cfg.copyWith(quickActionIds: ids));
  }

  void addButton([String? id]) {
    final ids = List<String>.of(cfg.quickActionIds);
    if (ids.length >= size.maxButtons) return;
    final pick = id ?? WidgetActions.buttons.map((a) => a.id).firstWhere((x) => !ids.contains(x), orElse: () => '');
    if (pick.isEmpty || ids.contains(pick)) return;
    updateSize(cfg.copyWith(quickActionIds: [...ids, pick], showQuickActions: true));
  }

  WidgetData dataFor() {
    if (sampleData) return WidgetData.sample(scenario: scenario, lunarPrefs: LunarPrefs.of(ref.read(storeProvider)));
    final store = ref.read(storeProvider);
    return WidgetData.fromStore(store, weather: WidgetRuntimeCache.weather, weatherLabel: WidgetRuntimeCache.weatherLabel, streak: WidgetRuntimeCache.streak);
  }

  /// Chạm vùng trên preview. Thử chạm: tô vùng + báo màn sẽ mở. Chỉnh sửa: cuộn tới tuỳ chọn của vùng.
  void onRegion(String region, ResolvedTap tap) {
    if (mode == WidgetPreviewMode.tryTap) {
      final target = WidgetActions.target(WidgetIntent(tap.action, jarId: tap.jarId), DateTime.now());
      setState(() {
        highlight = region;
        hint = 'Sẽ mở → ${tap.action.a11y} (${target.route})';
      });
      return;
    }
    setState(() => highlight = region);
    final section = switch (region) {
      'balance' || 'expense' || 'income' => 'money',
      'main' => 'content',
      'background' => 'tap',
      _ => region.startsWith('button') || region.startsWith('builtin') ? 'quick' : 'layout',
    };
    final ctx = _keys[section]?.currentContext;
    if (ctx != null) unawaited(Scrollable.ensureVisible(ctx, duration: const Duration(milliseconds: 280), curve: Curves.easeOutCubic));
  }

  Future<bool> _confirm(String title, String body, String ok) async =>
      await showDialog<bool>(
        context: context,
        builder: (c) => AlertDialog(
          title: Text(title),
          content: Text(body),
          actions: [
            TextButton(onPressed: () => Navigator.pop(c, false), child: const Text('Huỷ')),
            FilledButton(onPressed: () => Navigator.pop(c, true), child: Text(ok)),
          ],
        ),
      ) ==
      true;

  Future<void> copyToOtherSize(WidgetSize target) async {
    final src = cfg;
    final dropped = src.showQuickActions && src.quickActionIds.length > target.maxButtons ? src.quickActionIds.length - target.maxButtons : 0;
    final ok = await _confirm(
      'Sao chép sang cỡ ${target.title}?',
      'Thay toàn bộ hàng nút, số tiền và đích chạm của cỡ ${target.title} bằng cỡ ${size.title}.'
          '${dropped > 0 ? ' Cỡ ${target.title} chỉ chứa ${target.maxButtons} nút — $dropped nút cuối sẽ không hiển thị.' : ''}',
      'Thay thế',
    );
    if (!ok || !mounted) return;
    var c = src;
    if (target == WidgetSize.small) {
      c = c.copyWith(showBalance: false, moneyMetric: src.moneyMetric == MoneyMetric.both ? MoneyMetric.expense : src.moneyMetric);
    } else if (src.moneyMetric == MoneyMetric.balance) {
      c = c.copyWith(showBalance: true, moneyMetric: MoneyMetric.both);
    }
    update(draft.withSize(target, c));
  }

  void resetSize() => updateSize(WidgetSizeConfig.fresh(size));

  void restoreDefaults() => update(
    draft.copyWith(
      sizes: {for (final s in WidgetSize.values) s: WidgetSizeConfig.fresh(s)},
      hideMoney: false,
      privacyMode: false,
      showWeatherOnOverview: true,
      showLoveOnOverview: true,
      showLunar: () => null,
    ),
  );

  /// Lưu toàn profile MỘT lần; lỗi → giữ nháp + Thử lại. Chỉ khi lưu xong mới yêu cầu iOS/Android làm mới widget.
  Future<bool> save() async {
    final n = _name.text.trim();
    final out = draft.copyWith(name: n.isEmpty ? '${draft.kind.title} · ${draft.resolveTheme(isDark: false).title}' : n);
    try {
      final store = ref.read(storeProvider);
      final list = WidgetConfigStore.load(store);
      final idx = list.indexWhere((x) => x.id == out.id);
      if (idx >= 0) {
        list[idx] = out;
      } else {
        list.add(out);
      }
      WidgetConfigStore.save(store, list);
      // Lưu cấu hình xong mới gửi yêu cầu làm mới (iOS có thể áp dụng sau vài giây — không báo "đã đổi" ngay).
      unawaited(refreshHomeWidgetNow(services));
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: const Text('Chưa lưu được cấu hình — bản nháp vẫn giữ nguyên'),
            action: SnackBarAction(label: 'Thử lại', onPressed: () => unawaited(save())),
          ),
        );
      }
      return false;
    }
    _saved = out;
    if (mounted) Navigator.of(context).pop(out);
    return true;
  }

  Future<void> _close() async {
    if (!dirty) {
      Navigator.of(context).pop();
      return;
    }
    final discard = await showDialog<bool>(
      context: context,
      builder: (c) => AlertDialog(
        title: const Text('Bỏ thay đổi?'),
        content: const Text('Bản nháp widget chưa được lưu.'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(c, false), child: const Text('Tiếp tục chỉnh')),
          FilledButton(onPressed: () => Navigator.pop(c, true), child: const Text('Bỏ thay đổi')),
        ],
      ),
    );
    if (discard == true && mounted) Navigator.of(context).pop();
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final data = dataFor();
    final shown = compare ? _saved : draft;
    final layout = resolveWidgetLayout(shown, size, data: data, isDark: Theme.of(context).brightness == Brightness.dark);
    final scale = collapsed ? 0.55 : (size == WidgetSize.large ? 0.78 : 1.0);

    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) unawaited(_close());
      },
      child: Scaffold(
        appBar: AppBar(
          leading: IconButton(key: const Key('we-close'), tooltip: 'Đóng', icon: const Icon(Icons.close_rounded), onPressed: _close),
          title: Text(_name.text.isEmpty ? 'Widget' : _name.text, maxLines: 1, overflow: TextOverflow.ellipsis),
          actions: [
            IconButton(key: const Key('we-undo'), tooltip: 'Hoàn tác', onPressed: canUndo ? undo : null, icon: const Icon(Icons.undo_rounded)),
            TextButton(key: const Key('we-save'), onPressed: () => unawaited(save()), child: const Text('Lưu')),
          ],
        ),
        body: SafeArea(
          top: false,
          child: Column(
            children: [
              // Vùng xem trước luôn thấy khi chỉnh
              Material(
                color: scheme.surfaceContainerLowest,
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(12, 8, 12, 6),
                  child: Column(
                    children: [
                      Row(
                        children: [
                          Expanded(
                            child: SegmentedButton<WidgetSize>(
                              showSelectedIcon: false,
                              segments: [
                                for (final s in WidgetSize.values)
                                  ButtonSegment(
                                    value: s,
                                    label: Text(s.title, key: Key('we-size-${s.id}')),
                                  ),
                              ],
                              selected: {size},
                              onSelectionChanged: (s) => setSize(s.first),
                            ),
                          ),
                          IconButton(
                            tooltip: collapsed ? 'Phóng lớn' : 'Thu gọn',
                            onPressed: () => setState(() => collapsed = !collapsed),
                            icon: Icon(collapsed ? Icons.unfold_more_rounded : Icons.unfold_less_rounded),
                          ),
                        ],
                      ),
                      const SizedBox(height: 8),
                      WidgetPreviewCard(
                        key: const Key('we-preview'),
                        profile: shown,
                        size: size,
                        data: data,
                        mode: mode,
                        highlight: highlight,
                        scale: scale,
                        onRegionTap: onRegion,
                      ),
                      const SizedBox(height: 6),
                      Wrap(
                        spacing: 6,
                        runSpacing: 4,
                        alignment: WrapAlignment.center,
                        children: [
                          ChoiceChip(
                            key: const Key('we-mode-edit'),
                            label: const Text('Chỉnh sửa'),
                            selected: mode == WidgetPreviewMode.edit,
                            onSelected: (_) => setState(() {
                              mode = WidgetPreviewMode.edit;
                              hint = null;
                            }),
                          ),
                          ChoiceChip(
                            key: const Key('we-mode-try'),
                            label: const Text('Thử chạm'),
                            selected: mode == WidgetPreviewMode.tryTap,
                            onSelected: (_) => setState(() {
                              mode = WidgetPreviewMode.tryTap;
                              hint = 'Chạm một vùng để xem màn sẽ mở';
                            }),
                          ),
                          ChoiceChip(
                            key: const Key('we-data'),
                            label: Text(sampleData ? 'Dữ liệu mẫu' : 'Dữ liệu của tôi'),
                            selected: !sampleData,
                            onSelected: (_) => setState(() => sampleData = !sampleData),
                          ),
                          FilterChip(
                            key: const Key('we-compare'),
                            label: Text(compare ? 'Đang xem: Trước' : 'Trước / Sau'),
                            selected: compare,
                            onSelected: (v) => setState(() => compare = v),
                          ),
                        ],
                      ),
                      if (hint != null)
                        Padding(
                          padding: const EdgeInsets.only(top: 4),
                          child: Text(
                            hint!,
                            key: const Key('we-hint'),
                            textAlign: TextAlign.center,
                            style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w600, color: scheme.primary),
                          ),
                        ),
                      for (final n in layout.notices)
                        Padding(
                          padding: const EdgeInsets.only(top: 3),
                          child: Text(
                            n,
                            textAlign: TextAlign.center,
                            style: TextStyle(fontSize: 11.5, color: scheme.tertiary),
                          ),
                        ),
                      if (!sampleData)
                        Text(
                          data.updatedAt == null ? 'Dữ liệu cục bộ' : 'Dữ liệu cục bộ đã lọc riêng tư · không gửi lên mạng',
                          style: TextStyle(fontSize: 11, color: scheme.onSurfaceVariant),
                        ),
                    ],
                  ),
                ),
              ),
              const Divider(height: 1),
              Expanded(
                child: ListView(
                  key: const Key('we-list'),
                  padding: const EdgeInsets.fromLTRB(16, 8, 16, 32),
                  children: [
                    _section('layout', 'Bố cục', _layoutSection()),
                    _section('money', 'Số tiền', _moneySection()),
                    _section('quick', 'Thao tác nhanh', _quickSection()),
                    _section('tap', 'Khi chạm', _tapSection()),
                    _section('content', 'Nội dung', _contentSection()),
                    _section('look', 'Giao diện', _lookSection()),
                    const SizedBox(height: 8),
                    Wrap(
                      spacing: 8,
                      runSpacing: 8,
                      children: [
                        OutlinedButton.icon(
                          key: const Key('we-reset-size'),
                          onPressed: resetSize,
                          icon: const Icon(Icons.restart_alt_rounded),
                          label: Text('Đặt lại cỡ ${size.title.toLowerCase()}'),
                        ),
                        OutlinedButton.icon(
                          onPressed: () async {
                            if (await _confirm('Khôi phục mặc định?', 'Đặt lại cả 3 cỡ và tuỳ chọn riêng tư của cấu hình này.', 'Khôi phục')) {
                              restoreDefaults();
                            }
                          },
                          icon: const Icon(Icons.settings_backup_restore_rounded),
                          label: const Text('Khôi phục mặc định'),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _section(String key, String title, List<Widget> children) => Container(
    key: _keys[key],
    margin: const EdgeInsets.only(top: 12),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(title, style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w800)),
        const SizedBox(height: 4),
        ...children,
      ],
    ),
  );

  Widget _label(String t) => Padding(
    padding: const EdgeInsets.only(top: 8, bottom: 4),
    child: Text(
      t,
      style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w700, color: Theme.of(context).colorScheme.onSurfaceVariant),
    ),
  );

  Widget _switch(String key, String title, bool value, ValueChanged<bool> onChanged, {String? subtitle}) => SwitchListTile(
    key: Key(key),
    contentPadding: EdgeInsets.zero,
    dense: true,
    value: value,
    onChanged: onChanged,
    title: Text(title),
    subtitle: subtitle == null ? null : Text(subtitle),
  );

  List<Widget> _layoutSection() => [
    TextField(
      key: const Key('we-name'),
      controller: _name,
      onChanged: (_) => setState(() {}),
      decoration: const InputDecoration(labelText: 'Tên cấu hình', hintText: 'VD: Đi làm'),
    ),
    _label('Nội dung chính'),
    Wrap(
      spacing: 6,
      runSpacing: 6,
      children: [
        for (final k in WidgetKind.values)
          ChoiceChip(key: Key('we-kind-${k.id}'), label: Text(k.title), selected: draft.kind == k, onSelected: (_) => setKind(k)),
      ],
    ),
    _label('Mẫu cho cỡ ${size.title.toLowerCase()}'),
    Wrap(
      spacing: 6,
      runSpacing: 6,
      children: [
        for (final t in WidgetTemplate.all)
          ActionChip(key: Key('we-tpl-${t.id}'), label: Text(t.title), tooltip: t.subtitle, onPressed: () => updateSize(t.apply(cfg, size))),
      ],
    ),
    _label('Sao chép cấu hình cỡ này sang'),
    Wrap(
      spacing: 6,
      children: [
        for (final s in WidgetSize.values.where((s) => s != size))
          OutlinedButton(key: Key('we-copy-${s.id}'), onPressed: () => copyToOtherSize(s), child: Text('Cỡ ${s.title.toLowerCase()}')),
      ],
    ),
  ];

  List<Widget> _moneySection() {
    final c = cfg;
    if (size == WidgetSize.small) {
      return [
        _switch('we-money', 'Hiện số tiền', c.showMoneyBlock, (v) => updateSize(c.copyWith(showMoneyBlock: v))),
        if (c.showMoneyBlock)
          SegmentedButton<String>(
            segments: [for (final m in MoneyMetric.small) ButtonSegment(value: m, label: Text(m == MoneyMetric.balance ? 'Số dư' : MoneyMetric.label(m)))],
            selected: {c.moneyMetric},
            onSelectionChanged: (s) => updateSize(c.copyWith(moneyMetric: s.first)),
          ),
        _switch('we-hide', 'Ẩn giá trị', draft.hideMoney, (v) => update(draft.copyWith(hideMoney: v)), subtitle: 'Che số trên widget, xem trước và VoiceOver'),
      ];
    }
    return [
      if (draft.kind == WidgetKind.finance)
        Text(
          'Tài chính dùng số dư và thu/chi làm nội dung chính — công tắc dưới đây chọn phần hiển thị, không vẽ thêm thẻ.',
          style: TextStyle(fontSize: 12, color: Theme.of(context).colorScheme.onSurfaceVariant),
        ),
      _switch(
        'we-balance',
        'Hiện số dư hiện tại',
        c.showBalance,
        (v) => updateSize(c.copyWith(showBalance: v)),
        subtitle: 'Tổng số dư như Tổng quan · chạm mở Tài khoản',
      ),
      _switch('we-money', 'Hiện thu chi', c.showMoneyBlock, (v) => updateSize(c.copyWith(showMoneyBlock: v))),
      if (c.showMoneyBlock)
        SegmentedButton<String>(
          segments: [for (final m in MoneyMetric.wide) ButtonSegment(value: m, label: Text(MoneyMetric.label(m)))],
          selected: {c.moneyMetric},
          onSelectionChanged: (s) => updateSize(c.copyWith(moneyMetric: s.first)),
        ),
      _switch('we-hide', 'Ẩn giá trị', draft.hideMoney, (v) => update(draft.copyWith(hideMoney: v)), subtitle: 'Che số trên widget, xem trước và VoiceOver'),
    ];
  }

  List<Widget> _quickSection() {
    final c = cfg;
    if (size == WidgetSize.small) {
      return [
        Text(
          'Cỡ nhỏ dùng một hành động cho cả widget — mọi phần đều mở cùng một đích.',
          style: TextStyle(fontSize: 12, color: Theme.of(context).colorScheme.onSurfaceVariant),
        ),
        _switch('we-quick', 'Hiện nhãn hành động', c.showQuickActions, (v) => updateSize(c.copyWith(showQuickActions: v))),
        _actionDropdown(
          'we-small-action',
          'Khi chạm widget',
          c.defaultAction,
          widgetKindPrimary(draft, size),
          (v) => updateSize(c.copyWith(defaultAction: () => v)),
        ),
      ];
    }
    final ids = c.quickActionIds;
    final over = ids.length > size.maxButtons;
    return [
      _switch('we-quick', 'Hiện hàng nút', c.showQuickActions, (v) => updateSize(c.copyWith(showQuickActions: v)), subtitle: 'Tắt vẫn giữ danh sách nút'),
      _label('Vị trí hàng nút'),
      SegmentedButton<QuickPlacement>(
        key: const Key('we-placement'),
        segments: [for (final q in QuickPlacement.values) ButtonSegment(value: q, label: Text(q.label))],
        selected: {c.quickPlacement},
        onSelectionChanged: (s) => updateSize(c.copyWith(quickPlacement: s.first)),
      ),
      _label('Nút · ${ids.length}/${size.maxButtons}${size == WidgetSize.large ? ' (tối đa 4 cột × 2 hàng)' : ''}'),
      if (over)
        Text(
          'Cỡ ${size.title.toLowerCase()} chỉ hiện ${size.maxButtons} nút đầu — bớt nút hoặc đổi sang cỡ lớn.',
          style: TextStyle(fontSize: 12, color: Theme.of(context).colorScheme.error),
        ),
      ReorderableListView(
        key: const Key('we-buttons'),
        shrinkWrap: true,
        physics: const NeverScrollableScrollPhysics(),
        buildDefaultDragHandles: false,
        onReorder: (a, b) => moveButton(a, b > a ? b - 1 : b),
        children: [
          for (var i = 0; i < ids.length; i++)
            ListTile(
              key: ValueKey('we-btn-$i-${ids[i]}'),
              contentPadding: EdgeInsets.zero,
              dense: true,
              selected: highlight == 'button${i + 1}',
              leading: ReorderableDragStartListener(index: i, child: const Icon(Icons.drag_indicator_rounded)),
              title: DropdownButton<String>(
                key: Key('we-btn-$i'),
                isExpanded: true,
                value: WidgetActions.byId(ids[i]) == null ? null : ids[i],
                items: [
                  for (final a in WidgetActions.buttons)
                    DropdownMenuItem(
                      value: a.id,
                      child: Row(
                        children: [
                          Icon(widgetActionIcon(a.id), size: 18),
                          const SizedBox(width: 8),
                          Flexible(child: Text('${a.label} · ${a.group.label}', overflow: TextOverflow.ellipsis)),
                        ],
                      ),
                    ),
                ],
                onChanged: (v) => v == null ? null : setButton(i, v),
              ),
              trailing: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  IconButton(tooltip: 'Lên', onPressed: i == 0 ? null : () => moveButton(i, i - 1), icon: const Icon(Icons.arrow_upward_rounded, size: 18)),
                  IconButton(tooltip: 'Bỏ nút', onPressed: ids.length <= 1 ? null : () => removeButton(i), icon: const Icon(Icons.close_rounded, size: 18)),
                ],
              ),
            ),
        ],
      ),
      if (ids.length < size.maxButtons)
        TextButton.icon(key: const Key('we-add-btn'), onPressed: addButton, icon: const Icon(Icons.add_rounded), label: const Text('Thêm nút')),
    ];
  }

  Widget _actionDropdown(String key, String label, String? value, ResolvedTap fallback, ValueChanged<String?> onChanged) {
    final options = [...WidgetActions.buttons, WidgetActions.byId('home')!].fold(<WidgetAction>[], (l, a) => l.any((x) => x.id == a.id) ? l : (l..add(a)));
    return DropdownButtonFormField<String?>(
      key: Key(key),
      initialValue: value,
      isExpanded: true,
      decoration: InputDecoration(labelText: label),
      items: [
        DropdownMenuItem<String?>(value: null, child: Text('Mặc định · ${fallback.action.label}')),
        for (final a in options) DropdownMenuItem<String?>(value: a.id, child: Text(a.label)),
      ],
      onChanged: onChanged,
    );
  }

  List<Widget> _tapSection() {
    final c = cfg;
    if (size == WidgetSize.small) {
      return [
        Text(
          'Cỡ nhỏ chỉ có một đích chạm chung (chỉnh ở Thao tác nhanh).',
          style: TextStyle(fontSize: 12, color: Theme.of(context).colorScheme.onSurfaceVariant),
        ),
      ];
    }
    final bg = widgetKindPrimary(draft, size);
    final resolvedBg = c.defaultAction == null ? bg : ResolvedTap(c.defaultAction!);
    return [
      _actionDropdown('we-tap-bg', 'Phần nền', c.defaultAction, bg, (v) => updateSize(c.copyWith(defaultAction: () => v))),
      const SizedBox(height: 6),
      _actionDropdown('we-tap-main', 'Nội dung chính', c.tapActionBySlot['main'], resolvedBg, (v) => updateSize(c.withSlot(WidgetSlot.main, v))),
      if (c.showBalance) ...[
        const SizedBox(height: 6),
        _actionDropdown(
          'we-tap-balance',
          'Dòng số dư',
          c.tapActionBySlot['balance'],
          draft.kind == WidgetKind.finance ? resolvedBg : const ResolvedTap('accounts'),
          (v) => updateSize(c.withSlot(WidgetSlot.balance, v)),
        ),
      ],
      if (c.showMoneyBlock && c.moneyMetric != MoneyMetric.income) ...[
        const SizedBox(height: 6),
        _actionDropdown('we-tap-expense', 'Thẻ chi', c.tapActionBySlot['expense'], resolvedBg, (v) => updateSize(c.withSlot(WidgetSlot.expense, v))),
      ],
      if (c.showMoneyBlock && c.moneyMetric != MoneyMetric.expense) ...[
        const SizedBox(height: 6),
        _actionDropdown('we-tap-income', 'Thẻ thu', c.tapActionBySlot['income'], resolvedBg, (v) => updateSize(c.withSlot(WidgetSlot.income, v))),
      ],
    ];
  }

  List<Widget> _contentSection() {
    final store = ref.read(storeProvider);
    final jars = store.all(E.savingsJars).map(Jar.new).where((j) => !j.isClosed).toList();
    final jarMissing = draft.jarId != null && !jars.any((j) => j.id == draft.jarId);
    return [
      if (widgetKindHasLunar(draft.kind)) ..._lunarControls(store),
      if (draft.kind == WidgetKind.overview) ...[
        _switch('we-love', 'Ngày yêu', draft.showLoveOnOverview, (v) => update(draft.copyWith(showLoveOnOverview: v))),
        _switch('we-weather', 'Thời tiết', draft.showWeatherOnOverview, (v) => update(draft.copyWith(showWeatherOnOverview: v))),
      ],
      if (draft.kind == WidgetKind.jars) ...[
        if (jarMissing) Text('Hũ đã chọn không còn — chọn lại.', style: TextStyle(fontSize: 12, color: Theme.of(context).colorScheme.error)),
        if (jars.isEmpty)
          const Text('Chưa có hũ tiết kiệm.')
        else
          DropdownButtonFormField<String?>(
            initialValue: jars.any((j) => j.id == draft.jarId) ? draft.jarId : null,
            decoration: const InputDecoration(labelText: 'Hũ chính'),
            items: [
              const DropdownMenuItem<String?>(value: null, child: Text('Hũ đầu tiên')),
              for (final j in jars) DropdownMenuItem<String?>(value: j.id, child: Text(j.name)),
            ],
            onChanged: (v) => update(draft.copyWith(jarId: () => v)),
          ),
      ],
      _switch(
        'we-privacy',
        'Chế độ riêng tư',
        draft.privacyMode,
        (v) => update(draft.copyWith(privacyMode: v)),
        subtitle: 'Che tên, ảnh đôi, nội dung lịch, địa điểm và số tiền',
      ),
      if (sampleData) ...[
        _label('Dữ liệu mẫu'),
        Wrap(
          spacing: 6,
          children: [
            for (final (i, t) in const ['Nhiều lịch', 'Trống lịch', 'Số tiền dài', 'Thiếu dữ liệu'].indexed)
              ChoiceChip(key: Key('we-scenario-$i'), label: Text(t), selected: scenario == i, onSelected: (_) => setState(() => scenario = i)),
          ],
        ),
      ],
    ];
  }

  /// Lịch âm theo profile: công tắc hiển thị giá trị HIỆU LỰC; chưa đặt riêng → kế thừa Cài đặt → Lịch âm của app.
  List<Widget> _lunarControls(LocalStore store) {
    final prefs = LunarPrefs.of(store);
    final inherited = widgetLunarInherited(draft.kind, prefs);
    final where = draft.kind == WidgetKind.schedule ? 'Lịch trình' : 'Trang chủ';
    return [
      _switch(
        'we-lunar',
        'Ngày âm lịch',
        draft.showLunar ?? inherited,
        (v) => update(draft.copyWith(showLunar: () => v)),
        subtitle: draft.showLunar == null ? 'Theo cài đặt Lịch âm của app ($where: ${inherited ? 'bật' : 'tắt'})' : 'Đặt riêng cho cấu hình này',
      ),
      if (draft.showLunar != null)
        Align(
          alignment: Alignment.centerLeft,
          child: TextButton(
            key: const Key('we-lunar-inherit'),
            onPressed: () => update(draft.copyWith(showLunar: () => null)),
            child: const Text('Theo cài đặt Lịch âm của app'),
          ),
        ),
    ];
  }

  List<Widget> _lookSection() => [
    Wrap(
      spacing: 8,
      children: [
        for (final m in WidgetThemeMode.values)
          ChoiceChip(
            label: Text(m.label),
            selected: draft.themeMode == m,
            onSelected: (_) => update(draft.copyWith(themeMode: m)),
          ),
      ],
    ),
    const SizedBox(height: 8),
    if (draft.themeMode == WidgetThemeMode.fixed)
      Row(
        children: [
          for (final th in WidgetThemeId.values)
            Expanded(
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 3),
                child: Tooltip(
                  message: th.title,
                  child: InkWell(
                    key: Key('we-theme-${th.id}'),
                    borderRadius: BorderRadius.circular(12),
                    onTap: () => update(draft.copyWith(theme: th)),
                    child: Container(
                      height: 46,
                      clipBehavior: Clip.antiAlias,
                      decoration: BoxDecoration(
                        borderRadius: BorderRadius.circular(12),
                        border: Border.all(color: draft.theme == th ? Theme.of(context).colorScheme.primary : Colors.transparent, width: 2.5),
                      ),
                      child: Image.asset('assets/widget_art/${th.id}.jpg', fit: BoxFit.cover),
                    ),
                  ),
                ),
              ),
            ),
        ],
      )
    else ...[
      DropdownButtonFormField<WidgetThemeId>(
        initialValue: draft.lightTheme,
        decoration: const InputDecoration(labelText: 'Nền ban ngày'),
        items: [for (final th in WidgetThemeId.values) DropdownMenuItem(value: th, child: Text('${th.code} · ${th.title}'))],
        onChanged: (v) => update(draft.copyWith(lightTheme: v ?? draft.lightTheme)),
      ),
      const SizedBox(height: 8),
      DropdownButtonFormField<WidgetThemeId>(
        initialValue: draft.darkTheme,
        decoration: const InputDecoration(labelText: 'Nền ban đêm'),
        items: [for (final th in WidgetThemeId.values) DropdownMenuItem(value: th, child: Text('${th.code} · ${th.title}'))],
        onChanged: (v) => update(draft.copyWith(darkTheme: v ?? draft.darkTheme)),
      ),
    ],
  ];
}
