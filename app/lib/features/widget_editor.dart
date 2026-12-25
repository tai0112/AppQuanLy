import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../core/format.dart';
import '../data/background.dart';
import '../data/local_store.dart';
import '../data/lunar.dart';
import '../data/models.dart';
import '../data/widget_actions.dart';
import '../data/widget_config.dart';
import '../data/widget_icons.dart';
import '../data/widget_layout.dart';
import '../data/widget_lunar.dart';
import '../providers.dart';
import 'registry.dart' show featureById;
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
      'Thu chi nhanh',
      'Chi · Thu · Chụp · Từ ảnh',
      (c, s) => c.copyWith(showQuickActions: true, quickActionIds: const ['expense', 'income', 'camera', 'scan']),
    ),
    // Nhỏ: cả thẻ là nút nói. Vừa: bốn nút lấp khung. Lớn: hàng nút lên trên, nội dung cũ giữ phía dưới.
    WidgetTemplate('voice', 'Nhập nhanh', 'Nói · Gõ nhanh · Chụp · Thêm chi', (c, s) => quickEntrySize(c, s)),
    WidgetTemplate(
      'daily',
      'Hằng ngày',
      'Chi · Chụp · Thêm lịch · Đi chợ',
      (c, s) => c.copyWith(showQuickActions: true, quickActionIds: const ['expense', 'camera', 'event', 'grocery']),
    ),
  ];

  static WidgetSizeConfig quickEntrySize(WidgetSizeConfig c, WidgetSize s) => switch (s) {
    WidgetSize.small => c.copyWith(kind: () => WidgetKind.quickActions, defaultAction: () => 'quickVoice', showMoneyBlock: false),
    WidgetSize.medium => c.copyWith(
      kind: () => WidgetKind.quickActions,
      showQuickActions: true,
      quickActionIds: quickEntryIds,
      showMoneyBlock: false,
      showBalance: false,
    ),
    WidgetSize.large =>
      c
          .copyWith(kind: () => c.kind == WidgetKind.quickActions ? WidgetKind.overview : c.kind, showQuickActions: true, quickActionIds: quickEntryIds)
          .withQuickPlacement(QuickPlacement.above),
  };
  static const quickEntryIds = ['quickVoice', 'quickText', 'camera', 'expense'];

  /// Cấu hình mới "Nhập nhanh" đủ ba cỡ và màn hình khóa.
  static WidgetProfile quickEntryProfile(String id) {
    var p = WidgetProfile.fresh(id: id, name: 'Nhập nhanh').withKind(WidgetSize.large, WidgetKind.overview);
    for (final s in WidgetSize.values) {
      p = p.withSize(s, quickEntrySize(p.sizeConfig(s), s).copyWith(templateId: () => 'voice'));
    }
    return p.copyWith(kind: p.kindFor(WidgetSize.medium), lockAction: () => 'quickVoice');
  }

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

  /// Xem thử nền Sáng / Tối khi chủ đề Tự động (null = theo app).
  bool? previewDark;
  bool sampleData = true;
  int scenario = 0;
  bool compare = false;
  bool collapsed = false;
  String? hint;
  String? highlight;
  late final _name = TextEditingController(text: widget.initial.name);
  final _keys = {
    for (final k in ['layout', 'money', 'quick', 'tap', 'look', 'content', 'lock']) k: GlobalKey(),
  };

  bool get dirty => widget.isNew || _name.text.trim() != _saved.name || !_same(draft, _saved);
  bool get canUndo => _undo.isNotEmpty;
  WidgetSizeConfig get cfg => draft.sizeConfig(size);

  /// Loại nội dung của cỡ đang sửa.
  WidgetKind get kind => draft.kindFor(size);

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

  /// Đổi loại nội dung CHỈ cho cỡ đang sửa: chỉ thay vùng chính; hai khối, giao diện và tuỳ chọn của loại cũ giữ nguyên
  /// (đổi lại loại cũ → khôi phục). Cỡ khác giữ loại của nó.
  void setKind(WidgetKind k) => update(draft.withKind(size, k));

  void setOption(String key, Object value) => updateSize(cfg.withOption(key, value));

  void setStyle(WidgetStyle st) => updateSize(cfg.copyWith(style: st));

  /// `kind` chung của cấu hình luôn là loại của cỡ vừa (xem [WidgetProfile.withKind]).
  void applyTemplate(WidgetTemplate t) {
    final c = t.apply(cfg, size).copyWith(templateId: () => t.id);
    update(draft.withSize(size, c).copyWith(kind: size == WidgetSize.medium ? c.kind : null));
  }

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
    final off = disabledActions;
    final pick = id ?? WidgetActions.buttons.map((a) => a.id).firstWhere((x) => !ids.contains(x) && !off.contains(x), orElse: () => '');
    if (pick.isEmpty || ids.contains(pick)) return;
    updateSize(cfg.copyWith(quickActionIds: [...ids, pick], showQuickActions: true));
  }

  /// Thao tác của chức năng đang tắt / không có quyền với tài khoản hiện tại (cùng quy tắc với payload widget).
  Set<String> get disabledActions {
    final session = ref.read(sessionProvider);
    return WidgetActions.disabledIds((fid) => featureById(fid)?.allowed(session) ?? true);
  }

  /// Dữ liệu xem trước. "Mẫu" minh hoạ đủ mọi nút; "Dữ liệu của tôi" áp dụng đúng quyền như widget thật (bỏ nút không chạy được).
  WidgetData dataFor() {
    if (sampleData) return WidgetData.sample(scenario: scenario, lunarPrefs: LunarPrefs.of(ref.read(storeProvider)));
    final store = ref.read(storeProvider);
    return WidgetData.fromStore(
      store,
      weather: WidgetRuntimeCache.weather,
      weatherLabel: WidgetRuntimeCache.weatherLabel,
      streak: WidgetRuntimeCache.streak,
      disabledActions: disabledActions,
    );
  }

  /// Đổi thứ tự nhóm Tổng hợp (kéo thả / mũi tên).
  void moveSection(int from, int to) {
    final o = List<String>.of(cfg.effectiveSectionOrder);
    if (from < 0 || from >= o.length) return;
    final v = o.removeAt(from);
    o.insert(to.clamp(0, o.length), v);
    updateSize(cfg.withSectionOrder(o));
  }

  void setButtonIcon(String id, String? iconId) => updateSize(cfg.withButtonIcon(id, iconId));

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
      lockAction: () => null,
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
    final dark = previewDark ?? Theme.of(context).brightness == Brightness.dark;
    final layout = resolveWidgetLayout(shown, size, data: data, isDark: dark);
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
                        dark: dark,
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
                          if (draft.themeMode == WidgetThemeMode.auto)
                            ChoiceChip(
                              key: const Key('we-preview-dark'),
                              label: Text(dark ? 'Xem: Tối' : 'Xem: Sáng'),
                              selected: dark,
                              onSelected: (_) => setState(() => previewDark = !dark),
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
                  // Dựng sẵn thêm một đoạn ngoài màn để "chạm vùng → cuộn tới tuỳ chọn" (ensureVisible) tìm được mục ở cuối danh sách.
                  cacheExtent: 1200,
                  padding: const EdgeInsets.fromLTRB(16, 8, 16, 32),
                  children: [
                    _section('layout', 'Bố cục', _layoutSection()),
                    _section('money', 'Số tiền', _moneySection()),
                    _section('quick', 'Thao tác nhanh', _quickSection()),
                    _section('tap', 'Khi chạm', _tapSection()),
                    _section('content', 'Nội dung', _contentSection()),
                    _section('look', 'Giao diện', _lookSection()),
                    _section('lock', 'Màn hình khóa (iPhone)', _lockSection()),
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
        for (final k in WidgetKind.values) ChoiceChip(key: Key('we-kind-${k.id}'), label: Text(k.title), selected: kind == k, onSelected: (_) => setKind(k)),
      ],
    ),
    Padding(
      padding: const EdgeInsets.only(top: 4),
      child: Text(
        'Loại nội dung riêng cho cỡ ${size.title.toLowerCase()} — cỡ khác giữ loại của nó. '
        '${WidgetSize.values.map((s) => '${s.title}: ${draft.kindFor(s).title}').join(' · ')}',
        style: TextStyle(fontSize: 11.5, color: Theme.of(context).colorScheme.onSurfaceVariant),
      ),
    ),
    _label('Mẫu cho cỡ ${size.title.toLowerCase()}'),
    Wrap(
      spacing: 6,
      runSpacing: 6,
      children: [
        for (final t in WidgetTemplate.all)
          ChoiceChip(
            key: Key('we-tpl-${t.id}'),
            label: Text(t.title),
            tooltip: t.subtitle,
            selected: cfg.templateId == t.id,
            onSelected: (_) => applyTemplate(t),
          ),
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

  /// Màn hình khóa dùng chung cho ba kiểu tròn, chữ nhật, một dòng; không theo cỡ. Chỉ có biểu tượng và nhãn, không có số tiền hay nháp.
  List<Widget> _lockSection() {
    final scheme = Theme.of(context).colorScheme;
    final a = draft.lockAction == null ? null : WidgetActions.byId(draft.lockAction!);
    final icon = a == null ? Icons.account_balance_wallet_rounded : widgetButtonIcon(a.id, null);
    final shape = BoxDecoration(color: scheme.inverseSurface, borderRadius: BorderRadius.circular(16));
    final ink = scheme.onInverseSurface;
    return [
      Text(
        'Bấm widget ở màn hình khóa sẽ mở thao tác này. Trên iPhone, từng widget còn đổi riêng được trong Sửa tiện ích → Thao tác chính.',
        style: TextStyle(fontSize: 12.5, color: scheme.onSurfaceVariant),
      ),
      const SizedBox(height: 8),
      Wrap(
        spacing: 6,
        runSpacing: 6,
        children: [
          ChoiceChip(
            key: const Key('we-lock-none'),
            label: const Text('Thông tin tóm tắt'),
            selected: a == null,
            onSelected: (_) => update(draft.copyWith(lockAction: () => null)),
          ),
          for (final id in WidgetActions.lockIds)
            ChoiceChip(
              key: Key('we-lock-$id'),
              label: Text(WidgetActions.byId(id)!.label),
              selected: draft.lockAction == id,
              onSelected: (_) => update(draft.copyWith(lockAction: () => id)),
            ),
        ],
      ),
      const SizedBox(height: 10),
      ExcludeSemantics(
        child: Wrap(
          spacing: 10,
          runSpacing: 10,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            Container(
              width: 56,
              height: 56,
              decoration: BoxDecoration(color: scheme.inverseSurface, shape: BoxShape.circle),
              child: Icon(icon, color: ink),
            ),
            Container(
              height: 56,
              padding: const EdgeInsets.symmetric(horizontal: 14),
              decoration: shape,
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(icon, color: ink),
                  const SizedBox(width: 8),
                  Text(
                    a?.label ?? 'LinTin',
                    style: TextStyle(color: ink, fontWeight: FontWeight.w700),
                  ),
                ],
              ),
            ),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
              decoration: shape,
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(icon, color: ink, size: 15),
                  const SizedBox(width: 5),
                  Text(a?.label ?? 'LinTin', style: TextStyle(color: ink, fontSize: 13)),
                ],
              ),
            ),
          ],
        ),
      ),
    ];
  }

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
        if (c.showMoneyBlock && c.moneyMetric != MoneyMetric.balance) _periodPicker(c),
        _compactMoneySwitch(c),
        _switch('we-hide', 'Ẩn giá trị', draft.hideMoney, (v) => update(draft.copyWith(hideMoney: v)), subtitle: 'Che số trên widget, xem trước và VoiceOver'),
      ];
    }
    return [
      if (kind == WidgetKind.finance)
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
      if (c.showMoneyBlock || kind == WidgetKind.finance) _periodPicker(c),
      if (c.showMoneyBlock && c.moneyMetric == MoneyMetric.both)
        _switch('we-income-first', 'Đổi vị trí thu/chi', c.incomeFirst, (v) => updateSize(c.copyWith(incomeFirst: v)), subtitle: 'Thẻ thu đứng trước thẻ chi'),
      _compactMoneySwitch(c),
      _switch('we-hide', 'Ẩn giá trị', draft.hideMoney, (v) => update(draft.copyWith(hideMoney: v)), subtitle: 'Che số trên widget, xem trước và VoiceOver'),
    ];
  }

  /// Kỳ của thu/chi: tháng / tuần / hôm nay / năm — cùng cách tính với Tổng quan; số dư không theo kỳ.
  Widget _periodPicker(WidgetSizeConfig c) => Padding(
    padding: const EdgeInsets.only(top: 6),
    child: SegmentedButton<String>(
      key: const Key('we-period'),
      showSelectedIcon: false,
      segments: [for (final m in MoneyPeriod.all) ButtonSegment(value: m, label: Text(MoneyPeriod.label(m)))],
      selected: {c.moneyPeriod},
      onSelectionChanged: (v) => updateSize(c.copyWith(moneyPeriod: v.first)),
    ),
  );

  Widget _compactMoneySwitch(WidgetSizeConfig c) => _switch(
    'we-compact-money',
    'Số rút gọn',
    c.compactMoney,
    (v) => updateSize(c.copyWith(compactMoney: v)),
    subtitle: c.compactMoney ? 'VD 17.6tr — VoiceOver vẫn đọc số đầy đủ' : 'Số đầy đủ, VD 17.552.778 ₫',
  );

  /// Chọn thao tác từ danh mục có tìm kiếm (theo nhóm). Trả ID hoặc null.
  Future<String?> pickAction({String? current, String title = 'Chọn thao tác'}) async {
    final result = await _showActions(title, current);
    return result?.$1;
  }

  // Đóng bảng trả null. Chọn mặc định trả bản ghi (null,).
  Future<(String?,)?> _showActions(String title, String? current, {String? fallback}) => showModalBottomSheet<(String?,)>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    builder: (context) => Padding(
      padding: EdgeInsets.only(bottom: MediaQuery.viewInsetsOf(context).bottom),
      child: FractionallySizedBox(
        heightFactor: 0.88,
        widthFactor: 1,
        child: _ActionPicker(title: title, current: current, disabled: disabledActions, fallback: fallback),
      ),
    ),
  );

  /// Chọn biểu tượng cho nút [id] từ bộ tuyển chọn (khớp SF Symbol trên iPhone). "Mặc định" = biểu tượng của thao tác.
  Future<void> editButtonIcon(String id) async {
    final a = WidgetActions.byId(id)!;
    final cur = cfg.buttonIcon(id);
    final picked = await showDialog<(String?,)>(
      context: context,
      builder: (c) => AlertDialog(
        title: Text('Biểu tượng · ${cfg.buttonLabel(id)}'),
        content: SizedBox(
          width: 340,
          child: Wrap(
            spacing: 6,
            runSpacing: 6,
            children: [
              ChoiceChip(
                key: const Key('we-icon-default'),
                avatar: Icon(widgetActionIcon(id), size: 18),
                label: const Text('Mặc định'),
                selected: cur == null,
                onSelected: (_) => Navigator.pop(c, (null,)),
              ),
              for (final i in WidgetIcons.all)
                ChoiceChip(
                  key: Key('we-icon-${i.id}'),
                  avatar: Icon(i.material, size: 18),
                  label: Text(i.label),
                  tooltip: '${i.label} · ${a.label}',
                  selected: cur == i.id,
                  onSelected: (_) => Navigator.pop(c, (i.id,)),
                ),
            ],
          ),
        ),
        actions: [TextButton(onPressed: () => Navigator.pop(c), child: const Text('Huỷ'))],
      ),
    );
    if (picked == null || !mounted) return;
    setButtonIcon(id, picked.$1);
  }

  Future<void> editButtonLabel(String id) async {
    final ctrl = TextEditingController(text: cfg.buttonLabels[id] ?? '');
    final a = WidgetActions.byId(id)!;
    final v = await showDialog<String>(
      context: context,
      builder: (c) => AlertDialog(
        title: Text('Nhãn ngắn · ${a.label}'),
        content: TextField(
          key: const Key('we-label-field'),
          controller: ctrl,
          autofocus: true,
          maxLength: 12,
          decoration: InputDecoration(hintText: a.label, helperText: 'Để trống = nhãn mặc định'),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(c), child: const Text('Huỷ')),
          FilledButton(key: const Key('we-label-ok'), onPressed: () => Navigator.pop(c, ctrl.text), child: const Text('Xong')),
        ],
      ),
    );
    ctrl.dispose();
    if (v == null || !mounted) return;
    updateSize(cfg.withButtonLabel(id, v));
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
        _actionField(
          'we-small-action',
          'Khi chạm widget',
          c.defaultAction,
          widgetKindPrimary(draft, size, kind: kind),
          (v) => updateSize(c.copyWith(defaultAction: () => v)),
        ),
      ];
    }
    final ids = c.quickActionIds;
    final over = ids.length > size.maxButtons;
    final off = disabledActions;
    final offShown = [
      for (final id in ids.take(size.maxButtons))
        if (off.contains(id)) WidgetActions.byId(id)?.label ?? id,
    ];
    return [
      _switch('we-quick', 'Hiện hàng nút', c.showQuickActions, (v) => updateSize(c.copyWith(showQuickActions: v)), subtitle: 'Tắt vẫn giữ danh sách nút'),
      _label('Vị trí hàng nút'),
      SegmentedButton<QuickPlacement>(
        key: const Key('we-placement'),
        segments: [for (final q in QuickPlacement.values) ButtonSegment(value: q, label: Text(q.label))],
        selected: {c.quickPlacement},
        onSelectionChanged: (s) => updateSize(c.withQuickPlacement(s.first)),
      ),
      _label('Nút · ${ids.length}/${size.maxButtons}${size == WidgetSize.large ? ' (tối đa 4 cột × 2 hàng)' : ''}'),
      if (over)
        Text(
          'Cỡ ${size.title.toLowerCase()} chỉ hiện ${size.maxButtons} nút đầu — bớt nút hoặc đổi sang cỡ lớn.',
          style: TextStyle(fontSize: 12, color: Theme.of(context).colorScheme.error),
        ),
      if (offShown.isNotEmpty)
        Text(
          '${offShown.join(', ')}: chức năng đang tắt hoặc chưa có quyền — widget sẽ bỏ nút này (không mở màn trống).',
          key: const Key('we-btn-off'),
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
            Column(
              key: ValueKey('we-btn-$i-${ids[i]}'),
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Row(
                  children: [
                    ReorderableDragStartListener(
                      index: i,
                      child: const SizedBox.square(dimension: 48, child: Icon(Icons.drag_indicator_rounded)),
                    ),
                    Expanded(
                      child: ListTile(
                        key: Key('we-btn-$i'),
                        contentPadding: const EdgeInsets.symmetric(horizontal: 8),
                        selected: highlight == 'button${i + 1}',
                        title: Text(c.buttonLabel(ids[i])),
                        subtitle: Text(off.contains(ids[i]) ? 'Không khả dụng' : WidgetActions.byId(ids[i])?.group.label ?? ids[i]),
                        trailing: const Icon(Icons.expand_more_rounded),
                        onTap: () async {
                          final id = await pickAction(current: ids[i], title: 'Chọn thao tác · Nút ${i + 1}');
                          if (mounted && id != null && id != ids[i]) setButton(i, id);
                        },
                      ),
                    ),
                  ],
                ),
                Wrap(
                  alignment: WrapAlignment.end,
                  children: [
                    IconButton(
                      key: Key('we-btn-icon-$i'),
                      tooltip: 'Biểu tượng',
                      onPressed: () => editButtonIcon(ids[i]),
                      icon: Icon(widgetButtonIcon(ids[i], c.buttonIcon(ids[i])), size: 18),
                    ),
                    IconButton(
                      key: Key('we-btn-label-$i'),
                      tooltip: 'Nhãn ngắn',
                      onPressed: () => editButtonLabel(ids[i]),
                      icon: Icon(c.buttonLabels.containsKey(ids[i]) ? Icons.label_rounded : Icons.label_outline_rounded, size: 18),
                    ),
                    IconButton(tooltip: 'Lên', onPressed: i == 0 ? null : () => moveButton(i, i - 1), icon: const Icon(Icons.arrow_upward_rounded, size: 18)),
                    IconButton(tooltip: 'Bỏ nút', onPressed: ids.length <= 1 ? null : () => removeButton(i), icon: const Icon(Icons.close_rounded, size: 18)),
                  ],
                ),
                const Divider(height: 1),
              ],
            ),
        ],
      ),
      if (ids.length < size.maxButtons)
        Wrap(
          spacing: 6,
          children: [
            TextButton.icon(key: const Key('we-add-btn'), onPressed: addButton, icon: const Icon(Icons.add_rounded), label: const Text('Thêm nút')),
            TextButton.icon(
              key: const Key('we-add-search'),
              onPressed: () async {
                final id = await pickAction(title: 'Thêm nút');
                if (mounted && id != null) addButton(id);
              },
              icon: const Icon(Icons.search_rounded),
              label: const Text('Tìm & thêm'),
            ),
          ],
        ),
    ];
  }

  Widget _actionField(String key, String label, String? value, ResolvedTap fallback, ValueChanged<String?> onChanged) {
    final unavailable = disabledActions.contains(value);
    final name = value == null ? 'Mặc định · ${fallback.action.label}' : WidgetActions.byId(value)?.label ?? value;
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 4),
      child: ListTile(
        key: Key(key),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
        tileColor: Theme.of(context).colorScheme.surfaceContainerHigh,
        title: Text(label, style: Theme.of(context).textTheme.bodyMedium),
        subtitle: Text(unavailable ? '$name\nChức năng đang tắt — widget dùng đích mặc định' : name, style: Theme.of(context).textTheme.titleMedium),
        trailing: const Icon(Icons.expand_more_rounded),
        onTap: () async {
          final result = await _showActions(label, value, fallback: fallback.action.label);
          if (mounted && result != null && result.$1 != value) onChanged(result.$1);
        },
      ),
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
    final bg = widgetKindPrimary(draft, size, kind: kind);
    final resolvedBg = c.defaultAction == null ? bg : ResolvedTap(c.defaultAction!);
    return [
      _actionField('we-tap-bg', 'Phần nền', c.defaultAction, bg, (v) => updateSize(c.copyWith(defaultAction: () => v))),
      const SizedBox(height: 6),
      _actionField('we-tap-main', 'Nội dung chính', c.tapActionBySlot['main'], resolvedBg, (v) => updateSize(c.withSlot(WidgetSlot.main, v))),
      if (c.showBalance) ...[
        const SizedBox(height: 6),
        _actionField(
          'we-tap-balance',
          'Dòng số dư',
          c.tapActionBySlot['balance'],
          kind == WidgetKind.finance ? resolvedBg : const ResolvedTap('accounts'),
          (v) => updateSize(c.withSlot(WidgetSlot.balance, v)),
        ),
      ],
      if (c.showMoneyBlock && c.moneyMetric != MoneyMetric.income) ...[
        const SizedBox(height: 6),
        _actionField('we-tap-expense', 'Thẻ chi', c.tapActionBySlot['expense'], resolvedBg, (v) => updateSize(c.withSlot(WidgetSlot.expense, v))),
      ],
      if (c.showMoneyBlock && c.moneyMetric != MoneyMetric.expense) ...[
        const SizedBox(height: 6),
        _actionField('we-tap-income', 'Thẻ thu', c.tapActionBySlot['income'], resolvedBg, (v) => updateSize(c.withSlot(WidgetSlot.income, v))),
      ],
      // Vùng con trong nội dung chính — thiếu → theo đích "Nội dung chính" (giữ đích cũ)
      for (final sub in widgetSubSlots(kind)) ...[
        const SizedBox(height: 6),
        _actionField(
          'we-tap-${sub.id}',
          sub.label,
          c.tapActionBySlot[sub.id],
          c.tapActionBySlot['main'] != null ? ResolvedTap(c.tapActionBySlot['main']!) : resolvedBg,
          (v) => updateSize(c.withSlot(sub, v)),
        ),
      ],
      if (widgetSubSlots(kind).isEmpty)
        Padding(
          padding: const EdgeInsets.only(top: 6),
          child: Text(
            '${kind.title}: nội dung chính là một vùng chạm (không tách ngày / thời tiết riêng).',
            style: TextStyle(fontSize: 12, color: Theme.of(context).colorScheme.onSurfaceVariant),
          ),
        ),
    ];
  }

  List<Widget> _contentSection() {
    final store = ref.read(storeProvider);
    final jars = store.all(E.savingsJars).map(Jar.new).where((j) => !j.isClosed).toList();
    final jarMissing = draft.jarId != null && !jars.any((j) => j.id == draft.jarId);
    return [
      if (widgetKindHasLunar(kind)) ..._lunarControls(store),
      if (kind == WidgetKind.overview && size != WidgetSize.small) ...[
        _switch('we-love', 'Ngày yêu', draft.showLoveOnOverview, (v) => update(draft.copyWith(showLoveOnOverview: v))),
        _switch('we-weather', 'Thời tiết', draft.showWeatherOnOverview, (v) => update(draft.copyWith(showWeatherOnOverview: v))),
        ..._orderControls(),
      ],
      ..._kindOptions(),
      if (kind == WidgetKind.jars) ...[
        if (jarMissing) Text('Hũ đã chọn không còn — chọn lại.', style: TextStyle(fontSize: 12, color: Theme.of(context).colorScheme.error)),
        if (jars.isEmpty)
          const Text('Chưa có hũ tiết kiệm.')
        else
          DropdownButtonFormField<String?>(
            isExpanded: true,
            isDense: false,
            itemHeight: null,
            menuMaxHeight: MediaQuery.sizeOf(context).height * 0.6,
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
            for (final (i, t) in WidgetData.sampleScenarios.indexed)
              ChoiceChip(key: Key('we-scenario-$i'), label: Text(t), selected: scenario == i, onSelected: (_) => setState(() => scenario = i)),
          ],
        ),
      ],
    ];
  }

  /// Thứ tự nhóm Tổng hợp của cỡ đang sửa: kéo thả hoặc mũi tên; bật/tắt từng nhóm ở công tắc tương ứng.
  List<Widget> _orderControls() {
    final c = cfg;
    final order = c.effectiveSectionOrder;
    bool shown(String id) => switch (id) {
      OverviewSection.weather => draft.showWeatherOnOverview,
      OverviewSection.love => draft.showLoveOnOverview,
      OverviewSection.agenda => c.flag('overview.agenda'),
      OverviewSection.money => c.showMoneyBlock || c.showBalance,
      OverviewSection.quick => c.showQuickActions,
      _ => true,
    };
    return [
      ExpansionTile(
        key: const Key('we-order-tile'),
        tilePadding: EdgeInsets.zero,
        childrenPadding: EdgeInsets.zero,
        initiallyExpanded: c.sectionOrder != null,
        title: Text('Thứ tự nhóm · cỡ ${size.title.toLowerCase()}', style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 14)),
        subtitle: Text(c.customSectionOrder ? 'Đã đổi thứ tự' : 'Mặc định', style: const TextStyle(fontSize: 12)),
        children: _orderList(c, order, shown),
      ),
    ];
  }

  List<Widget> _orderList(WidgetSizeConfig c, List<String> order, bool Function(String) shown) {
    return [
      Text(
        'Thời tiết / ngày yêu đứng ngay sau dòng ngày → nằm cùng hàng ngày; đặt chỗ khác → thành dòng riêng.',
        style: TextStyle(fontSize: 11.5, color: Theme.of(context).colorScheme.onSurfaceVariant),
      ),
      ReorderableListView(
        key: const Key('we-order'),
        shrinkWrap: true,
        physics: const NeverScrollableScrollPhysics(),
        buildDefaultDragHandles: false,
        onReorder: (a, b) => moveSection(a, b > a ? b - 1 : b),
        children: [
          for (var i = 0; i < order.length; i++)
            ListTile(
              key: ValueKey('we-order-${order[i]}'),
              contentPadding: EdgeInsets.zero,
              dense: true,
              leading: ReorderableDragStartListener(index: i, child: const Icon(Icons.drag_indicator_rounded)),
              title: Text(OverviewSection.label(order[i])),
              subtitle: shown(order[i]) ? null : const Text('Đang tắt'),
              trailing: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  IconButton(
                    key: Key('we-order-up-${order[i]}'),
                    tooltip: 'Lên',
                    onPressed: i == 0 ? null : () => moveSection(i, i - 1),
                    icon: const Icon(Icons.arrow_upward_rounded, size: 18),
                  ),
                  IconButton(
                    key: Key('we-order-down-${order[i]}'),
                    tooltip: 'Xuống',
                    onPressed: i == order.length - 1 ? null : () => moveSection(i, i + 1),
                    icon: const Icon(Icons.arrow_downward_rounded, size: 18),
                  ),
                ],
              ),
            ),
        ],
      ),
      if (c.sectionOrder != null)
        Align(
          alignment: Alignment.centerLeft,
          child: TextButton(key: const Key('we-order-reset'), onPressed: () => updateSize(c.withSectionOrder(null)), child: const Text('Thứ tự mặc định')),
        ),
    ];
  }

  /// Lịch âm theo profile: công tắc hiển thị giá trị HIỆU LỰC; chưa đặt riêng → kế thừa Cài đặt → Lịch âm của app.
  List<Widget> _lunarControls(LocalStore store) {
    final prefs = LunarPrefs.of(store);
    final inherited = widgetLunarInherited(kind, prefs);
    final where = kind == WidgetKind.schedule ? 'Lịch trình' : 'Trang chủ';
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

  /// Tuỳ chọn riêng của loại đang chọn (bảng 5.2) — lưu theo cỡ, khoá có tiền tố loại nên đổi loại rồi đổi lại vẫn giữ.
  List<Widget> _kindOptions() {
    final c = cfg;
    final specs = WidgetOptions.forKind(kind, size);
    return [
      for (final o in specs)
        if (o.isBool)
          _switch('we-opt-${o.key}', o.label, c.flag(o.key), (v) => setOption(o.key, v))
        else ...[
          _label(o.label),
          SegmentedButton<String>(
            key: Key('we-opt-${o.key}'),
            showSelectedIcon: false,
            segments: [for (var i = 0; i < o.choices!.length; i++) ButtonSegment(value: o.choices![i], label: Text(o.choiceLabels![i]))],
            selected: {c.option(o.key) as String},
            onSelectionChanged: (v) => setOption(o.key, v.first),
          ),
        ],
    ];
  }

  List<Widget> _styleControls() {
    final st = cfg.style;
    final scheme = Theme.of(context).colorScheme;
    return [
      _label('Cỡ chữ · cỡ ${size.title.toLowerCase()}'),
      SegmentedButton<WidgetFontScale>(
        key: const Key('we-font'),
        showSelectedIcon: false,
        segments: [for (final f in WidgetFontScale.values) ButtonSegment(value: f, label: Text(f.label))],
        selected: {st.font},
        onSelectionChanged: (v) => setStyle(st.copyWith(font: v.first)),
      ),
      _label('Mật độ'),
      SegmentedButton<WidgetDensity>(
        key: const Key('we-density'),
        showSelectedIcon: false,
        segments: [for (final d in WidgetDensity.values) ButtonSegment(value: d, label: Text(d.label))],
        selected: {st.density},
        onSelectionChanged: (v) => setStyle(st.copyWith(density: v.first)),
      ),
      _label('Màu nhấn'),
      Wrap(
        spacing: 8,
        runSpacing: 6,
        children: [
          ChoiceChip(
            key: const Key('we-accent-theme'),
            label: const Text('Theo nền'),
            selected: st.accent == null,
            onSelected: (_) => setStyle(st.copyWith(accent: () => null)),
          ),
          for (final a in WidgetAccent.values)
            ChoiceChip(
              key: Key('we-accent-${a.id}'),
              avatar: CircleAvatar(backgroundColor: Color(a.hexFor(darkTheme: scheme.brightness == Brightness.dark))),
              label: Text(a.label),
              selected: st.accent == a,
              onSelected: (_) => setStyle(st.copyWith(accent: () => a)),
            ),
        ],
      ),
      _label('Độ phủ nền'),
      Wrap(
        spacing: 8,
        runSpacing: 6,
        children: [
          ChoiceChip(
            key: const Key('we-overlay-default'),
            label: Text('Mặc định (${(st.copyWith(overlay: () => null).overlayFor(kind) * 100).round()}%)'),
            selected: st.overlay == null,
            onSelected: (_) => setStyle(st.copyWith(overlay: () => null)),
          ),
          for (final o in WidgetStyle.overlayChoices)
            ChoiceChip(
              key: Key('we-overlay-$o'),
              label: Text('$o%'),
              selected: st.overlay == o,
              onSelected: (_) => setStyle(st.copyWith(overlay: () => o)),
            ),
        ],
      ),
      if (!st.isDefault)
        Align(
          alignment: Alignment.centerLeft,
          child: TextButton(key: const Key('we-style-reset'), onPressed: () => setStyle(const WidgetStyle()), child: const Text('Giao diện mặc định')),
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
        isExpanded: true,
        isDense: false,
        itemHeight: null,
        menuMaxHeight: MediaQuery.sizeOf(context).height * 0.6,
        initialValue: draft.lightTheme,
        decoration: const InputDecoration(labelText: 'Nền ban ngày'),
        items: [for (final th in WidgetThemeId.values) DropdownMenuItem(value: th, child: Text('${th.code} · ${th.title}'))],
        onChanged: (v) => update(draft.copyWith(lightTheme: v ?? draft.lightTheme)),
      ),
      const SizedBox(height: 8),
      DropdownButtonFormField<WidgetThemeId>(
        isExpanded: true,
        isDense: false,
        itemHeight: null,
        menuMaxHeight: MediaQuery.sizeOf(context).height * 0.6,
        initialValue: draft.darkTheme,
        decoration: const InputDecoration(labelText: 'Nền ban đêm'),
        items: [for (final th in WidgetThemeId.values) DropdownMenuItem(value: th, child: Text('${th.code} · ${th.title}'))],
        onChanged: (v) => update(draft.copyWith(darkTheme: v ?? draft.darkTheme)),
      ),
    ],
    ..._styleControls(),
  ];
}

/// Danh mục thao tác có tìm kiếm (bỏ dấu), theo nhóm Tài chính / Đời sống / Kết nối / Chung.
class _ActionPicker extends StatefulWidget {
  const _ActionPicker({required this.title, this.current, this.disabled = const {}, this.fallback});
  final String? fallback;
  final String title;
  final String? current;

  /// Chức năng tắt / không có quyền: hiện mờ kèm lý do, không chọn được.
  final Set<String> disabled;

  @override
  State<_ActionPicker> createState() => _ActionPickerState();
}

class _ActionPickerState extends State<_ActionPicker> {
  String q = '';

  @override
  Widget build(BuildContext context) {
    final needle = Fmt.fold(q.trim());
    final options = WidgetActions.buttons;
    if (widget.fallback != null && !options.any((a) => a.id == 'home')) {
      options.add(WidgetActions.byId('home')!);
    }
    final items = [
      for (final a in options)
        if ((widget.fallback == null || !widget.disabled.contains(a.id) || a.id == widget.current) &&
            Fmt.fold('${a.label} ${a.a11y} ${a.group.label}').contains(needle))
          a,
    ];
    final showDefault = widget.fallback != null && Fmt.fold('Mặc định · ${widget.fallback}').contains(needle);
    return SafeArea(
      top: false,
      child: ListView(
        padding: const EdgeInsets.fromLTRB(16, 8, 16, 16),
        keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
        children: [
          Row(
            children: [
              Expanded(child: Text(widget.title, style: Theme.of(context).textTheme.titleLarge)),
              IconButton(tooltip: 'Đóng', onPressed: () => Navigator.pop(context), icon: const Icon(Icons.close_rounded)),
            ],
          ),
          TextField(
            key: const Key('we-pick-search'),
            decoration: const InputDecoration(prefixIcon: Icon(Icons.search_rounded), hintText: 'Tìm thao tác'),
            onChanged: (v) => setState(() => q = v),
          ),
          if (showDefault)
            ListTile(
              key: const Key('we-pick-default'),
              contentPadding: EdgeInsets.zero,
              leading: const Icon(Icons.restore_rounded),
              title: Text('Mặc định · ${widget.fallback}'),
              selected: widget.current == null,
              trailing: widget.current == null ? const Icon(Icons.check_rounded) : null,
              onTap: () => Navigator.pop<(String?,)>(context, (null,)),
            ),
          if (items.isEmpty && !showDefault) const Padding(padding: EdgeInsets.all(16), child: Text('Không có thao tác phù hợp')),
          for (final g in WidgetActionGroup.values)
            if (items.any((a) => a.group == g)) ...[
              Padding(
                padding: const EdgeInsets.only(top: 12, bottom: 4),
                child: Text(g.label, style: const TextStyle(fontWeight: FontWeight.w800)),
              ),
              for (final a in items.where((a) => a.group == g))
                ListTile(
                  key: Key('we-pick-${a.id}'),
                  contentPadding: EdgeInsets.zero,
                  selected: a.id == widget.current,
                  enabled: !widget.disabled.contains(a.id),
                  leading: Icon(widgetActionIcon(a.id)),
                  title: Text(a.label),
                  subtitle: Text(widget.disabled.contains(a.id) ? 'Chức năng đang tắt hoặc chưa có quyền' : a.a11y),
                  trailing: a.id == widget.current ? const Icon(Icons.check_rounded) : null,
                  onTap: widget.disabled.contains(a.id) ? null : () => Navigator.pop<(String?,)>(context, (a.id,)),
                ),
            ],
        ],
      ),
    );
  }
}
