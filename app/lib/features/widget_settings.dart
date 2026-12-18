import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../core/theme.dart';
import '../core/ui.dart';
import '../data/background.dart';
import '../data/local_store.dart';
import '../data/models.dart';
import '../data/widget_config.dart';
import '../providers.dart';

/// Màn Cài đặt → Widget: quản lý nhiều cấu hình có tên, xem trước 3 cỡ × 5 chủ đề,
/// tuỳ chọn riêng tư / ẩn tiền và hướng dẫn thêm widget lên màn hình chính.
class WidgetSettingsPage extends ConsumerStatefulWidget {
  const WidgetSettingsPage({super.key});

  @override
  ConsumerState<WidgetSettingsPage> createState() => _WidgetSettingsPageState();
}

class _WidgetSettingsPageState extends ConsumerState<WidgetSettingsPage> {
  WidgetSize _previewSize = WidgetSize.medium;

  void _saveProfiles(List<WidgetProfile> list, {String? defaultId}) {
    final store = ref.read(storeProvider);
    WidgetConfigStore.save(store, list, defaultId: defaultId);
    unawaited(refreshHomeWidgetNow(services));
    setState(() {});
  }

  Future<void> _editProfile(WidgetProfile initial, {required bool isNew}) async {
    final store = ref.read(storeProvider);
    final jars = store.all(E.savingsJars).map(Jar.new).where((j) => !j.isClosed).toList();
    final nameCtrl = TextEditingController(text: initial.name);
    var draft = initial;

    final saved = await showModalBottomSheet<WidgetProfile>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      showDragHandle: true,
      sheetAnimationStyle: kSheetAnim,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setSheet) {
          final scheme = Theme.of(ctx).colorScheme;
          final activeTheme = draft.resolveTheme(isDark: Theme.of(ctx).brightness == Brightness.dark);
          return FormSheetBody(
            padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
            action: FormSaveButton(
              label: isNew ? 'Tạo cấu hình' : 'Lưu cấu hình',
              onPressed: () {
                final n = nameCtrl.text.trim();
                Navigator.pop(ctx, draft.copyWith(name: n.isEmpty ? '${draft.kind.title} · ${activeTheme.title}' : n));
              },
            ),
            children: [
              Text(isNew ? 'Tạo cấu hình widget' : 'Sửa cấu hình widget', style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w800)),
              const SizedBox(height: 12),
              _WidgetPreviewCard(profile: draft, size: _previewSize),
              const SizedBox(height: 8),
              Center(
                child: SegmentedButton<WidgetSize>(
                  segments: const [
                    ButtonSegment(value: WidgetSize.small, label: Text('Nhỏ')),
                    ButtonSegment(value: WidgetSize.medium, label: Text('Vừa')),
                    ButtonSegment(value: WidgetSize.large, label: Text('Lớn')),
                  ],
                  selected: {_previewSize},
                  onSelectionChanged: (s) => setSheet(() => _previewSize = s.first),
                ),
              ),
              const SizedBox(height: 14),
              TextField(
                controller: nameCtrl,
                decoration: const InputDecoration(labelText: 'Tên cấu hình', hintText: 'VD: Tổng hợp ban đêm'),
              ),
              const SizedBox(height: 12),
              Text('Loại widget', style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w700, color: scheme.onSurfaceVariant)),
              const SizedBox(height: 6),
              Wrap(
                spacing: 6,
                runSpacing: 6,
                children: [
                  for (final k in WidgetKind.values)
                    ChoiceChip(
                      label: Text(k.title),
                      selected: draft.kind == k,
                      onSelected: (_) => setSheet(() {
                        draft = draft.copyWith(kind: k, theme: WidgetThemeId.defaultFor(k));
                      }),
                    ),
                ],
              ),
              const SizedBox(height: 12),
              Text('Chế độ chủ đề', style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w700, color: scheme.onSurfaceVariant)),
              const SizedBox(height: 6),
              Wrap(
                spacing: 8,
                children: [
                  for (final m in WidgetThemeMode.values)
                    ChoiceChip(
                      label: Text(m.label),
                      selected: draft.themeMode == m,
                      onSelected: (_) => setSheet(() => draft = draft.copyWith(themeMode: m)),
                    ),
                ],
              ),
              const SizedBox(height: 10),
              if (draft.themeMode == WidgetThemeMode.fixed) ...[
                Text('Chủ đề', style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w700, color: scheme.onSurfaceVariant)),
                const SizedBox(height: 6),
                Wrap(
                  spacing: 6,
                  runSpacing: 6,
                  children: [
                    for (final th in WidgetThemeId.values)
                      ChoiceChip(
                        avatar: CircleAvatar(backgroundColor: Color(th.bgHex), radius: 8),
                        label: Text('${th.code} · ${th.title}'),
                        selected: draft.theme == th,
                        onSelected: (_) => setSheet(() => draft = draft.copyWith(theme: th)),
                      ),
                  ],
                ),
              ] else ...[
                DropdownButtonFormField<WidgetThemeId>(
                  initialValue: draft.lightTheme,
                  decoration: const InputDecoration(labelText: 'Chủ đề ban ngày'),
                  items: [for (final th in WidgetThemeId.values) DropdownMenuItem(value: th, child: Text('${th.code} · ${th.title}'))],
                  onChanged: (v) => setSheet(() => draft = draft.copyWith(lightTheme: v ?? draft.lightTheme)),
                ),
                const SizedBox(height: 8),
                DropdownButtonFormField<WidgetThemeId>(
                  initialValue: draft.darkTheme,
                  decoration: const InputDecoration(labelText: 'Chủ đề ban đêm'),
                  items: [for (final th in WidgetThemeId.values) DropdownMenuItem(value: th, child: Text('${th.code} · ${th.title}'))],
                  onChanged: (v) => setSheet(() => draft = draft.copyWith(darkTheme: v ?? draft.darkTheme)),
                ),
              ],
              if (draft.kind == WidgetKind.jars && jars.isNotEmpty) ...[
                const SizedBox(height: 10),
                DropdownButtonFormField<String?>(
                  initialValue: jars.any((j) => j.id == draft.jarId) ? draft.jarId : jars.first.id,
                  decoration: const InputDecoration(labelText: 'Hũ chính'),
                  items: [for (final j in jars) DropdownMenuItem<String?>(value: j.id, child: Text(j.name))],
                  onChanged: (v) => setSheet(() => draft = draft.copyWith(jarId: () => v)),
                ),
              ],
              if (draft.kind == WidgetKind.quickActions) ...[
                const SizedBox(height: 10),
                DropdownButtonFormField<String>(
                  initialValue: draft.quickAction,
                  decoration: const InputDecoration(labelText: 'Thao tác mặc định (cỡ nhỏ)'),
                  items: const [
                    DropdownMenuItem(value: 'expense', child: Text('Thêm chi')),
                    DropdownMenuItem(value: 'income', child: Text('Thêm thu')),
                    DropdownMenuItem(value: 'scan', child: Text('Quét hoá đơn')),
                    DropdownMenuItem(value: 'event', child: Text('Thêm lịch')),
                  ],
                  onChanged: (v) => setSheet(() => draft = draft.copyWith(quickAction: v ?? 'expense')),
                ),
              ],
              if (draft.kind == WidgetKind.overview) ...[
                SwitchListTile(
                  contentPadding: EdgeInsets.zero,
                  value: draft.showLoveOnOverview,
                  onChanged: (v) => setSheet(() => draft = draft.copyWith(showLoveOnOverview: v)),
                  title: const Text('Hiện ngày yêu trên Tổng hợp'),
                ),
                SwitchListTile(
                  contentPadding: EdgeInsets.zero,
                  value: draft.showWeatherOnOverview,
                  onChanged: (v) => setSheet(() => draft = draft.copyWith(showWeatherOnOverview: v)),
                  title: const Text('Hiện thời tiết trên Tổng hợp (cỡ lớn)'),
                ),
              ],
              SwitchListTile(
                contentPadding: EdgeInsets.zero,
                value: draft.hideMoney,
                onChanged: (v) => setSheet(() => draft = draft.copyWith(hideMoney: v)),
                title: const Text('Ẩn số tiền trên widget'),
                subtitle: const Text('Che số dư, thu/chi, hũ và biểu đồ'),
              ),
              SwitchListTile(
                contentPadding: EdgeInsets.zero,
                value: draft.privacyMode,
                onChanged: (v) => setSheet(() => draft = draft.copyWith(privacyMode: v)),
                title: const Text('Chế độ riêng tư'),
                subtitle: const Text('Che tên, ảnh đôi, nội dung lịch và địa điểm'),
              ),
            ],
          );
        },
      ),
    );

    if (saved == null) return;
    final list = WidgetConfigStore.load(store);
    final idx = list.indexWhere((x) => x.id == saved.id);
    if (idx >= 0) {
      list[idx] = saved;
    } else {
      list.add(saved);
    }
    _saveProfiles(list);
  }

  @override
  Widget build(BuildContext context) {
    final store = ref.watchTables(const [E.appSettings, E.savingsJars]);
    final profiles = WidgetConfigStore.load(store);
    final defaultId = WidgetConfigStore.defaultProfileId(store, profiles);
    final scheme = Theme.of(context).colorScheme;
    final activeProfile = profiles.firstWhere((p) => p.id == defaultId, orElse: () => profiles.first);

    return Scaffold(
      appBar: AppBar(title: const Text('Widget màn hình chính')),
      floatingActionButton: FloatingActionButton.extended(
        onPressed: () {
          final id = newId();
          _editProfile(
            WidgetProfile(id: id, name: 'Widget mới', kind: WidgetKind.overview, theme: WidgetThemeId.midnight),
            isNew: true,
          );
        },
        icon: const Icon(Icons.add_rounded),
        label: const Text('Thêm cấu hình'),
      ),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(16, 8, 16, 100),
        children: [
          const SectionTitle('Xem trước mẫu mặc định'),
          _WidgetPreviewCard(profile: activeProfile, size: _previewSize),
          const SizedBox(height: 8),
          Center(
            child: SegmentedButton<WidgetSize>(
              segments: const [
                ButtonSegment(value: WidgetSize.small, label: Text('Nhỏ')),
                ButtonSegment(value: WidgetSize.medium, label: Text('Vừa')),
                ButtonSegment(value: WidgetSize.large, label: Text('Lớn')),
              ],
              selected: {_previewSize},
              onSelectionChanged: (s) => setState(() => _previewSize = s.first),
            ),
          ),
          const SizedBox(height: 16),
          const SectionTitle('Cấu hình đã lưu'),
          for (final p in profiles)
            Padding(
              padding: const EdgeInsets.only(bottom: 10),
              child: AppCard(
                onTap: () => _editProfile(p, isNew: false),
                child: Row(
                  children: [
                    Container(
                      width: 40,
                      height: 40,
                      decoration: BoxDecoration(
                        gradient: LinearGradient(colors: [Color(p.theme.bgHex), Color(p.theme.bg2Hex)]),
                        borderRadius: BorderRadius.circular(12),
                        border: Border.all(color: scheme.outlineVariant),
                      ),
                      alignment: Alignment.center,
                      child: Text(p.theme.code, style: TextStyle(color: Color(p.theme.fgHex), fontWeight: FontWeight.w800)),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Row(
                            children: [
                              Expanded(
                                child: Text(p.name, style: const TextStyle(fontWeight: FontWeight.w700)),
                              ),
                              if (p.id == defaultId)
                                Container(
                                  padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
                                  decoration: BoxDecoration(color: scheme.primaryContainer, borderRadius: BorderRadius.circular(999)),
                                  child: Text('Mặc định', style: TextStyle(fontSize: 11, fontWeight: FontWeight.w700, color: scheme.onPrimaryContainer)),
                                ),
                            ],
                          ),
                          Text(
                            '${p.kind.title} · ${p.themeMode == WidgetThemeMode.auto ? 'Tự động Sáng/Tối' : p.theme.title}${p.hideMoney ? ' · Ẩn tiền' : ''}${p.privacyMode ? ' · Riêng tư' : ''}',
                            style: TextStyle(fontSize: 12, color: scheme.onSurfaceVariant),
                          ),
                        ],
                      ),
                    ),
                    PopupMenuButton<String>(
                      onSelected: (act) {
                        if (act == 'default') {
                          _saveProfiles(profiles, defaultId: p.id);
                        } else if (act == 'dup') {
                          final copy = p.copyWith(id: newId(), name: '${p.name} (bản sao)');
                          _saveProfiles([...profiles, copy]);
                        } else if (act == 'del' && profiles.length > 1) {
                          final next = profiles.where((x) => x.id != p.id).toList();
                          _saveProfiles(next, defaultId: defaultId == p.id ? next.first.id : defaultId);
                        }
                      },
                      itemBuilder: (_) => [
                        if (p.id != defaultId) const PopupMenuItem(value: 'default', child: Text('Đặt làm mặc định')),
                        const PopupMenuItem(value: 'dup', child: Text('Sao chép')),
                        if (profiles.length > 1)
                          const PopupMenuItem(value: 'del', child: Text('Xoá', style: TextStyle(color: AppColors.expense))),
                      ],
                    ),
                  ],
                ),
              ),
            ),
          const SizedBox(height: 12),
          AppCard(
            color: scheme.surfaceContainerLow,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Text('Cách thêm & đổi widget trên màn hình chính', style: TextStyle(fontWeight: FontWeight.w800)),
                const SizedBox(height: 6),
                Text(
                  '• iPhone (iOS 17+): Giữ màn hình chính → + → tìm LinTin → chọn cỡ. Sau khi thêm, giữ widget → Sửa tiện ích để chọn cấu hình riêng.\n'
                  '• iPhone (iOS 15.5–16): Widget dùng cấu hình "Mặc định" ở trên.\n'
                  '• Android: Giữ màn hình chính → Tiện ích → LinTin → chọn cấu hình khi đặt widget (hoặc nhấn giữ/sửa widget để đổi lại).',
                  style: TextStyle(fontSize: 12.5, color: scheme.onSurfaceVariant, height: 1.45),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

enum WidgetSize { small, medium, large }

class _WidgetPreviewCard extends StatelessWidget {
  const _WidgetPreviewCard({required this.profile, required this.size});
  final WidgetProfile profile;
  final WidgetSize size;

  @override
  Widget build(BuildContext context) {
    final th = profile.resolveTheme(isDark: Theme.of(context).brightness == Brightness.dark);
    final bg = Color(th.bgHex);
    final bg2 = Color(th.bg2Hex);
    final fg = Color(th.fgHex);
    final accent = switch (th) {
      WidgetThemeId.morning => const Color(0xff96401a),
      WidgetThemeId.minimal => const Color(0xff146e42),
      WidgetThemeId.sakura => const Color(0xffa31f52),
      _ => Color(th.accentHex),
    };
    final w = switch (size) {
      WidgetSize.small => 160.0,
      WidgetSize.medium => 330.0,
      WidgetSize.large => 330.0,
    };
    final h = switch (size) {
      WidgetSize.small => 160.0,
      WidgetSize.medium => 160.0,
      WidgetSize.large => 345.0,
    };
    final moneySample = profile.hideMoney ? '••••••' : '15.000.000 ₫';
    final expenseSample = profile.hideMoney ? '••••••' : '4.680.000 ₫';
    final eventSample = profile.privacyMode ? 'Lịch trình hôm nay' : '09:00 Họp nhóm';

    return Center(
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 220),
        width: w,
        height: h,
        clipBehavior: Clip.antiAlias,
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(24),
          gradient: LinearGradient(begin: Alignment.topLeft, end: Alignment.bottomRight, colors: [bg, bg2]),

          boxShadow: [BoxShadow(color: Colors.black.withValues(alpha: 0.14), blurRadius: 16, offset: const Offset(0, 6))],
        ),
        child: Stack(fit: StackFit.expand, children: [
          _art(th),
          Padding(padding: const EdgeInsets.all(14), child: DefaultTextStyle(
          style: TextStyle(color: fg, fontSize: 12),
          child: profile.kind == WidgetKind.overview
              ? _overview(fg, accent, expenseSample, moneySample, eventSample)
              : Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Expanded(
                    child: Text(profile.kind.title, style: TextStyle(color: fg.withValues(alpha: 0.75), fontWeight: FontWeight.w700, fontSize: 11.5)),
                  ),
                  Text('${th.code} · ${th.title}', style: TextStyle(color: accent, fontWeight: FontWeight.w700, fontSize: 10.5)),
                ],
              ),
              const SizedBox(height: 8),
              if (profile.kind == WidgetKind.overview || profile.kind == WidgetKind.finance) ...[
                Text(expenseSample, style: TextStyle(color: fg, fontSize: 18, fontWeight: FontWeight.w900)),
                if (size != WidgetSize.small) Text('Thu: $moneySample', style: TextStyle(color: accent, fontWeight: FontWeight.w700)),
                const Spacer(),
                if (profile.kind == WidgetKind.overview && profile.showLoveOnOverview)
                  Text(profile.privacyMode ? '♥ Đếm ngày' : '♥ 628 ngày', style: TextStyle(color: accent, fontWeight: FontWeight.w700))
                else if (profile.kind == WidgetKind.overview)
                  Text(eventSample, maxLines: 1, overflow: TextOverflow.ellipsis),
              ] else if (profile.kind == WidgetKind.schedule) ...[
                Text('Hôm nay', style: TextStyle(color: accent, fontWeight: FontWeight.w800, fontSize: 16)),
                const SizedBox(height: 4),
                Text(eventSample),
              ] else if (profile.kind == WidgetKind.love) ...[
                const Spacer(),
                Text(profile.privacyMode ? 'Bên nhau' : '628 ngày bên nhau', style: TextStyle(color: fg, fontSize: 16, fontWeight: FontWeight.w900)),
                const Spacer(),
              ] else if (profile.kind == WidgetKind.weather) ...[
                Text(profile.privacyMode ? 'Thời tiết' : '24° · Hà Nội', style: TextStyle(color: fg, fontSize: 18, fontWeight: FontWeight.w900)),
                Text('Ít mây', style: TextStyle(color: fg.withValues(alpha: 0.75))),
              ] else if (profile.kind == WidgetKind.streak) ...[
                Text('🔥 27 ngày', style: TextStyle(color: accent, fontSize: 18, fontWeight: FontWeight.w900)),
                Text('Chuỗi đăng bài', style: TextStyle(color: fg.withValues(alpha: 0.8))),
              ] else if (profile.kind == WidgetKind.jars) ...[
                Text(profile.privacyMode ? 'Hũ tiết kiệm' : 'Du lịch · 65%', style: TextStyle(color: fg, fontSize: 15, fontWeight: FontWeight.w800)),
                const SizedBox(height: 8),
                ClipRRect(
                  borderRadius: BorderRadius.circular(6),
                  child: LinearProgressIndicator(value: 0.65, minHeight: 8, color: accent, backgroundColor: fg.withValues(alpha: 0.16)),
                ),
              ] else ...[
                const Spacer(),
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceAround,
                  children: [
                    Icon(Icons.add_circle_outline_rounded, color: accent, size: 26),
                    if (size != WidgetSize.small) Icon(Icons.remove_circle_outline_rounded, color: fg, size: 26),
                    if (size != WidgetSize.small) Icon(Icons.document_scanner_rounded, color: fg, size: 24),
                    if (size != WidgetSize.small) Icon(Icons.event_available_rounded, color: fg, size: 24),
                  ],
                ),
                const Spacer(),
              ],
            ],
          ),
        )),
        ]),
      ),
    );
  }

  Widget _art(WidgetThemeId theme) {
    final path = 'assets/widget_art/${theme.id}.jpg';
    final dark = theme == WidgetThemeId.midnight || theme == WidgetThemeId.nightCat;
    final cat = theme == WidgetThemeId.nightCat;
    return Stack(fit: StackFit.expand, children: [
      Image.asset(path, fit: BoxFit.cover, alignment: size == WidgetSize.medium ? Alignment.topCenter : Alignment.center),
      if (size == WidgetSize.medium)
        ShaderMask(
          blendMode: BlendMode.dstIn,
          shaderCallback: (bounds) => (cat
              ? const LinearGradient(colors: [Colors.transparent, Colors.black], stops: [0.5, 0.68])
              : const LinearGradient(begin: Alignment.topCenter, end: Alignment.bottomCenter,
                  colors: [Colors.transparent, Colors.black38, Colors.black], stops: [0.30, 0.60, 0.86]))
              .createShader(bounds),
          child: Image.asset(path, fit: cat ? BoxFit.contain : BoxFit.cover, alignment: Alignment.bottomRight),
        ),
      if (profile.kind != WidgetKind.overview)
        ColoredBox(color: (dark ? Colors.black : Colors.white).withValues(alpha: 0.32)),
      if (theme == WidgetThemeId.sakura)
        const DecoratedBox(decoration: BoxDecoration(gradient: LinearGradient(
          begin: Alignment.topCenter, end: Alignment.center, colors: [Color(0x9EFDE8EE), Colors.transparent],
        ))),
    ]);
  }

  Widget _overview(Color fg, Color accent, String expense, String income, String event) {
    final large = size == WidgetSize.large;
    final now = DateTime.now();
    final dark = fg.computeLuminance() > 0.5;
    final tint = Colors.white.withValues(alpha: dark ? 0.13 : 0.56);
    Widget fit(String value, double font, Color color) => FittedBox(
      fit: BoxFit.scaleDown, alignment: Alignment.centerLeft,
      child: Text(value, maxLines: 1, style: TextStyle(fontSize: font, fontWeight: FontWeight.w800, color: color)),
    );
    Widget cash(bool incoming) => Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      Row(children: [
        Flexible(child: Text('${incoming ? 'Thu' : 'Chi'} tháng ${now.month}', maxLines: 1)),
        const SizedBox(width: 4),
        Icon(incoming ? Icons.south_west : Icons.north_east, size: 13, color: incoming ? accent : Colors.redAccent),
      ]),
      const SizedBox(height: 3),
      fit(incoming ? income : expense, large ? 22 : 19, incoming ? accent : fg),
    ]);
    final love = Container(
      padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 4),
      decoration: BoxDecoration(color: tint, borderRadius: BorderRadius.circular(20)),
      child: Row(mainAxisSize: MainAxisSize.min, children: [
        const Icon(Icons.favorite, size: 14, color: Color(0xffff6088)),
        const SizedBox(width: 5),
        Text(profile.privacyMode ? 'Bên nhau' : '628 ngày', style: const TextStyle(fontWeight: FontWeight.bold)),
      ]),
    );
    final showLove = profile.showLoveOnOverview;
    final calendar = Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      Row(children: [
        if (!large) Icon(Icons.calendar_today_rounded, color: fg, size: 14),
        if (!large) const SizedBox(width: 5),
        Expanded(child: fit('Hôm nay', large ? 16 : 14, fg)),
        if (large && showLove) Flexible(child: FittedBox(fit: BoxFit.scaleDown, child: love)),
      ]),
      const SizedBox(height: 5),
      Text(event, maxLines: 1, overflow: TextOverflow.ellipsis),
      if (!large && showLove) ...[const SizedBox(height: 6), love],
    ]);
    if (size == WidgetSize.small) {
      return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        cash(false), if (showLove) ...[const SizedBox(height: 8), love],
      ]);
    }
    if (!large) {
      return Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          cash(false), const SizedBox(height: 9), cash(true),
        ])),
        const SizedBox(width: 11),
        Expanded(child: calendar),
      ]);
    }
    return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      Row(children: [Expanded(child: cash(false)), const SizedBox(width: 12), Expanded(child: cash(true))]),
      const SizedBox(height: 13),
      Container(
        padding: const EdgeInsets.all(11),
        decoration: BoxDecoration(color: tint, borderRadius: BorderRadius.circular(19)),
        child: Row(children: [
          Container(
            width: 51, height: 54, alignment: Alignment.center,
            decoration: BoxDecoration(color: tint, borderRadius: BorderRadius.circular(14)),
            child: Column(mainAxisSize: MainAxisSize.min, children: [
              Text(now.weekday == 7 ? 'CN' : 'T${now.weekday + 1}'),
              fit('${now.day}', 24, fg),
            ]),
          ),
          const SizedBox(width: 12), Expanded(child: calendar),
        ]),
      ),
      if (profile.showWeatherOnOverview) ...[
        const SizedBox(height: 13),
        Container(
          padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 7),
          decoration: BoxDecoration(color: dark ? Colors.black26 : Colors.white60, borderRadius: BorderRadius.circular(16)),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(profile.privacyMode ? 'Thời tiết' : 'Gần Hà Nội'),
            fit('24° · Ít mây', 16, fg),
          ]),
        ),
      ],
    ]);
  }
}
