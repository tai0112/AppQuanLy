import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../core/theme.dart';
import '../core/ui.dart';
import '../data/background.dart';
import '../data/local_store.dart';
import '../data/widget_config.dart';
import '../data/widget_layout.dart';
import 'widget_editor.dart';
import 'widget_preview.dart';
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

  /// Mở trình chỉnh sửa toàn màn hình. Trình chỉnh sửa tự lưu (một lần) khi bấm Lưu; huỷ → kho không đổi.
  Future<void> _editProfile(WidgetProfile initial, {required bool isNew}) async {
    final saved = await Navigator.of(context).push<WidgetProfile>(
      MaterialPageRoute(
        fullscreenDialog: true,
        builder: (_) => WidgetEditorPage(initial: initial, isNew: isNew, initialSize: _previewSize),
      ),
    );
    if (saved != null && mounted) {
      setState(() {});
      ScaffoldMessenger.of(context)
          .showSnackBar(const SnackBar(content: Text('Đã lưu cấu hình — đã gửi yêu cầu làm mới widget (iPhone có thể cập nhật sau vài giây)')));
    }
  }

  Future<void> _newFromTemplate() async {
    final pick = await showModalBottomSheet<Object>(
      context: context,
      showDragHandle: true,
      sheetAnimationStyle: kSheetAnim,
      builder: (c) => SafeArea(
        child: ListView(
          shrinkWrap: true,
          children: [
            const Padding(
              padding: EdgeInsets.fromLTRB(16, 0, 16, 8),
              child: Text('Tạo từ mẫu', style: TextStyle(fontSize: 17, fontWeight: FontWeight.w800)),
            ),
            ListTile(
              key: const Key('ws-new-voice'),
              title: const Text('Nhập nhanh'),
              subtitle: const Text('Nói để nhập, Gõ nhanh, Chụp đơn, Thêm chi · có cả màn hình khóa'),
              onTap: () => Navigator.pop(c, 'voice'),
            ),
            for (final k in WidgetKind.values)
              ListTile(
                key: Key('ws-new-${k.id}'),
                title: Text(k.title),
                subtitle: Text('${k.subtitle} · kèm thu/chi và 4 nút (đổi được)'),
                onTap: () => Navigator.pop(c, k),
              ),
          ],
        ),
      ),
    );
    if (pick == null || !mounted) return;
    final profile = pick is WidgetKind ? WidgetProfile.fresh(id: newId(), name: pick.title, kind: pick) : WidgetTemplate.quickEntryProfile(newId());
    await _editProfile(profile, isNew: true);
  }

  Future<void> _rename(List<WidgetProfile> profiles, WidgetProfile p) async {
    final ctrl = TextEditingController(text: p.name);
    final name = await showDialog<String>(
      context: context,
      builder: (c) => AlertDialog(
        title: const Text('Đổi tên cấu hình'),
        content: TextField(controller: ctrl, autofocus: true),
        actions: [
          TextButton(onPressed: () => Navigator.pop(c), child: const Text('Huỷ')),
          FilledButton(onPressed: () => Navigator.pop(c, ctrl.text.trim()), child: const Text('Lưu')),
        ],
      ),
    );
    ctrl.dispose();
    if (name == null || name.isEmpty) return;
    _saveProfiles([for (final x in profiles) x.id == p.id ? x.copyWith(name: name) : x]);
  }

  Future<void> _delete(List<WidgetProfile> profiles, WidgetProfile p, String defaultId) async {
    final next = profiles.where((x) => x.id != p.id).toList();
    final fallback = defaultId == p.id ? next.first : next.firstWhere((x) => x.id == defaultId, orElse: () => next.first);
    final ok = await showDialog<bool>(
      context: context,
      builder: (c) => AlertDialog(
        title: Text('Xoá "${p.name}"?'),
        content: Text('Widget đang dùng cấu hình này sẽ tự chuyển sang "${fallback.name}".'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(c, false), child: const Text('Huỷ')),
          FilledButton(onPressed: () => Navigator.pop(c, true), child: const Text('Xoá')),
        ],
      ),
    );
    if (ok != true) return;
    _saveProfiles(next, defaultId: fallback.id);
  }

  @override
  Widget build(BuildContext context) {
    final store = ref.watchTables(const [E.appSettings, E.savingsJars]);
    final profiles = WidgetConfigStore.load(store);
    final defaultId = WidgetConfigStore.defaultProfileId(store, profiles);
    final scheme = Theme.of(context).colorScheme;
    final activeProfile = profiles.firstWhere((p) => p.id == defaultId, orElse: () => profiles.first);
    final sampleData = WidgetData.sample(lunarPrefs: ref.watch(lunarPrefsProvider));

    return Scaffold(
      appBar: AppBar(title: const Text('Widget màn hình chính')),
      floatingActionButton: FloatingActionButton.extended(onPressed: _newFromTemplate, icon: const Icon(Icons.add_rounded), label: const Text('Thêm cấu hình')),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(16, 8, 16, 100),
        children: [
          const SectionTitle('Xem trước mẫu mặc định'),
          WidgetPreviewCard(
            profile: activeProfile,
            size: _previewSize,
            data: WidgetData.sample(lunarPrefs: ref.watch(lunarPrefsProvider)),
          ),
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
                    // Hình thu nhỏ: chính bản xem trước cỡ vừa của cấu hình (cùng nền, loại, số tiền và nút), không chạm được.
                    ExcludeSemantics(
                      child: IgnorePointer(
                        child: WidgetPreviewCard(profile: p, size: WidgetSize.medium, data: sampleData, scale: 0.3),
                      ),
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
                                  child: Text(
                                    'Mặc định',
                                    style: TextStyle(fontSize: 11, fontWeight: FontWeight.w700, color: scheme.onPrimaryContainer),
                                  ),
                                ),
                            ],
                          ),
                          Text(
                            '${{for (final s in WidgetSize.values) p.kindFor(s).title}.join(' / ')} · ${p.themeMode == WidgetThemeMode.auto ? 'Tự động Sáng/Tối' : p.theme.title}${p.hideMoney ? ' · Ẩn tiền' : ''}${p.privacyMode ? ' · Riêng tư' : ''}',
                            style: TextStyle(fontSize: 12, color: scheme.onSurfaceVariant),
                          ),
                        ],
                      ),
                    ),
                    PopupMenuButton<String>(
                      onSelected: (act) {
                        if (act == 'default') {
                          _saveProfiles(profiles, defaultId: p.id);
                        } else if (act == 'edit') {
                          _editProfile(p, isNew: false);
                        } else if (act == 'rename') {
                          _rename(profiles, p);
                        } else if (act == 'dup') {
                          // Bản sao độc lập (cùng cấu hình từng cỡ); sửa một bản không ảnh hưởng bản kia
                          final copy = p.copyWith(id: newId(), name: '${p.name} (bản sao)');
                          _saveProfiles([...profiles, copy]);
                        } else if (act == 'del' && profiles.length > 1) {
                          _delete(profiles, p, defaultId);
                        }
                      },
                      itemBuilder: (_) => [
                        const PopupMenuItem(value: 'edit', child: Text('Sửa')),
                        const PopupMenuItem(value: 'rename', child: Text('Đổi tên')),
                        if (p.id != defaultId) const PopupMenuItem(value: 'default', child: Text('Đặt làm mặc định')),
                        const PopupMenuItem(value: 'dup', child: Text('Nhân bản')),
                        if (profiles.length > 1)
                          const PopupMenuItem(
                            value: 'del',
                            child: Text('Xoá', style: TextStyle(color: AppColors.expense)),
                          ),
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
                  '• iPhone (iOS 17+): Giữ màn hình chính → + → tìm LinTin → chọn cỡ. Sau khi thêm, giữ widget → Sửa tiện ích để chọn Cấu hình và Thao tác chính riêng cho từng widget.\n'
                  '• Màn hình khóa iPhone: Giữ màn hình khóa → Tùy chỉnh → chạm vùng widget → LinTin. Thao tác chọn ở mục Màn hình khóa của cấu hình.\n'
                  '• Nút Nói để nhập mở LinTin với nút micro lớn, chạm thêm một lần để nói. iPhone không cho widget tự nghe.\n'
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
