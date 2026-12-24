import 'package:flutter/material.dart';
import 'package:flutter_animate/flutter_animate.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../core/config.dart';
import '../core/format.dart';
import '../core/theme.dart';
import '../core/ui.dart';
import '../data/api.dart';
import '../data/app_update.dart' show AppUpdater;
import '../data/local_store.dart';
import '../data/models.dart';
import '../data/session.dart';
import '../data/sync.dart';
import '../data/calendar_look.dart';
import '../data/holidays.dart';
import '../data/recent_photo.dart';
import '../data/quick_entry/quick_entry_repo.dart';
import '../data/post_location.dart' show PostLocationPrefs;
import '../data/time_config.dart';
import '../data/tx_entry.dart';
import '../providers.dart';
import 'common.dart';
import 'avatar_editor.dart';
import 'registry.dart';
import 'shell.dart';
import 'social.dart';
import '../core/motion.dart';
import 'banner_settings.dart';
import 'color_picker.dart';
import 'quick_entry_voice.dart' show speechEngineProvider;
import '../data/banner_style.dart' show parseHex;
import '../core/app_style.dart' show presetAccent;
import 'schedule.dart' show ScheduleRangeToggle;

part 'settings_groups.dart';

/// Một mục cài đặt (dữ liệu registry). [id] ổn định — không đổi theo nhãn hiển thị.
/// Biến thể: điều hướng (onTap), công tắc (switchValue/onSwitch), giá trị (value), nguy hiểm (danger), khối tuỳ biến (builder).
class _S {
  const _S({
    required this.id,
    required this.icon,
    required this.color,
    required this.title,
    this.subtitle,
    this.value,
    this.onTap,
    this.switchValue,
    this.onSwitch,
    this.danger = false,
    this.keywords = '',
    this.section,
    this.builder,
    this.route,
    this.anchor,
    this.searchable = true,
    this.searchOnly = false,
  });
  final String id;
  final IconData icon;
  final Color color;
  final String title;
  final String? subtitle;
  final String? value;
  final VoidCallback? onTap;
  final bool? switchValue;
  final ValueChanged<bool>? onSwitch;
  final bool danger;

  /// Từ khoá tìm kiếm (không dấu) — gồm cả TÊN CŨ của mục để người quen tên cũ vẫn tìm được.
  final String keywords;

  /// Tiểu mục trong trang nhóm (vd. "Quét hoá đơn").
  final String? section;

  /// Khối tuỳ biến thay cho dòng (vd. thẻ Sáng / Tối).
  final WidgetBuilder? builder;

  /// Màn con chứa mục (mục chỉ để tìm kiếm trỏ vào màn sẵn có).
  final String? route;

  /// Mục khác để cuộn tới khi mở từ tìm kiếm (vd. "Màu nhấn" nằm trong thẻ Sáng / Tối).
  final String? anchor;
  final bool searchable;

  /// Chỉ xuất hiện trong kết quả tìm kiếm, không vẽ trong trang nhóm.
  final bool searchOnly;
}

class SettingsPage extends ConsumerStatefulWidget {
  const SettingsPage({super.key});

  @override
  ConsumerState<SettingsPage> createState() => _SettingsPageState();
}

class _SettingsPageState extends ConsumerState<SettingsPage> {
  final search = TextEditingController();
  String q = '';

  @override
  void dispose() {
    search.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    // Trang chính chỉ phụ thuộc phiên đăng nhập (nhóm theo quyền); chi tiết từng mục nằm ở trang con.
    final session = ref.watch(sessionProvider);
    final scheme = Theme.of(context).colorScheme;
    final groups = _settingGroups(context, ref, () {
      if (mounted) setState(() {});
    });
    final hits = q.trim().isEmpty ? null : _searchSettings(groups, q);
    final version = appVersionLabel;

    return Scaffold(
      appBar: AppBar(title: const Text('Cài đặt')),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(16, 4, 16, 32),
        children: [
          _ProfileCard(onOpen: () => context.push('/settings/g/account')),
          const SizedBox(height: 12),
          const _CompactSync(),
          // Tìm nhanh một cài đặt (mọi trang con, không dấu, nhiều từ)
          TextField(
            controller: search,
            onChanged: (v) => setState(() => q = v),
            textInputAction: TextInputAction.search,
            decoration: InputDecoration(
              hintText: 'Tìm cài đặt',
              prefixIcon: const Icon(Icons.search_rounded, size: 20),
              suffixIcon: q.isEmpty
                  ? null
                  : IconButton(
                      tooltip: 'Xoá tìm kiếm',
                      icon: const Icon(Icons.close_rounded, size: 18),
                      onPressed: () => setState(() {
                        search.clear();
                        q = '';
                      }),
                    ),
              isDense: true,
              filled: true,
              contentPadding: const EdgeInsets.symmetric(vertical: 12),
              border: OutlineInputBorder(borderRadius: BorderRadius.circular(12), borderSide: BorderSide.none),
              enabledBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(12), borderSide: BorderSide.none),
            ),
          ),
          const SizedBox(height: 16),
          AnimatedSize(
            duration: const Duration(milliseconds: 280),
            curve: Curves.easeOutCubic,
            alignment: Alignment.topCenter,
            child: AnimatedSwitcher(
              duration: const Duration(milliseconds: 200),
              transitionBuilder: (c, a) => FadeTransition(opacity: a, child: c),
              child: hits == null
                  ? _SettingsBlock(
                      key: const ValueKey('groups'),
                      rows: [
                        for (final g in groups)
                          if (g.id != 'account' && (g.items.isNotEmpty || g.route != null)) _GroupRow(g),
                      ],
                    )
                  : hits.isEmpty
                  ? const Padding(
                      key: ValueKey('empty'),
                      padding: EdgeInsets.only(top: 12),
                      child: EmptyState(
                        icon: Icons.search_off_rounded,
                        title: 'Không tìm thấy cài đặt',
                        subtitle: 'Thử từ khác, ví dụ "ảnh", "ngày lễ", "màu"',
                        compact: true,
                      ),
                    )
                  : _SettingsBlock(key: const ValueKey('hits'), rows: [for (final h in hits) _HitRow(h)]),
            ),
          ),
          const SizedBox(height: 24),
          Center(
            child: Column(
              children: [
                Text(
                  AppConfig.appName,
                  style: TextStyle(fontWeight: FontWeight.w800, color: scheme.onSurfaceVariant),
                ),
                Text(
                  [if (version != null) 'Phiên bản $version', session.isLoggedIn ? 'Lưu trên máy · đồng bộ khi có mạng' : 'Lưu trên máy'].join(' · '),
                  textAlign: TextAlign.center,
                  style: TextStyle(fontSize: 12, color: scheme.onSurfaceVariant),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

Future<void> _changePassword(BuildContext context, WidgetRef ref) async {
  final current = TextEditingController(), next = TextEditingController(), again = TextEditingController();
  var hideCurrent = true, hideNext = true, hideAgain = true;
  String? error;

  final ok = await showModalBottomSheet<bool>(
    sheetAnimationStyle: kSheetAnim,
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    builder: (ctx) => StatefulBuilder(
      builder: (ctx, set) {
        return FormSheetBody(
          padding: FormTokens.sheetPadding,
          action: FormSaveButton(
            label: 'Xác nhận đổi mật khẩu',
            onPressed: () {
              if (current.text.isEmpty) {
                return set(() => error = 'Vui lòng nhập mật khẩu hiện tại');
              }
              if (next.text.length < 6) {
                return set(() => error = 'Mật khẩu mới tối thiểu 6 ký tự');
              }
              if (next.text != again.text) {
                return set(() => error = 'Mật khẩu nhập lại không khớp');
              }
              Navigator.pop(ctx, true);
            },
          ),
          children: [
            FormSheetHeader(title: 'Đổi mật khẩu', icon: Icons.lock_reset_rounded, onClose: () => Navigator.pop(ctx, false)),
            TextField(
              controller: current,
              obscureText: hideCurrent,
              decoration: InputDecoration(
                labelText: 'Mật khẩu hiện tại',
                prefixIcon: const Icon(Icons.lock_outline_rounded),
                suffixIcon: IconButton(
                  tooltip: 'Hiện / ẩn mật khẩu',
                  icon: Icon(hideCurrent ? Icons.visibility_off_rounded : Icons.visibility_rounded),
                  onPressed: () => set(() => hideCurrent = !hideCurrent),
                ),
              ),
            ),
            const SizedBox(height: FormTokens.fieldGap),
            TextField(
              controller: next,
              obscureText: hideNext,
              decoration: InputDecoration(
                labelText: 'Mật khẩu mới (tối thiểu 6 ký tự)',
                prefixIcon: const Icon(Icons.key_rounded),
                suffixIcon: IconButton(
                  tooltip: 'Hiện / ẩn mật khẩu',
                  icon: Icon(hideNext ? Icons.visibility_off_rounded : Icons.visibility_rounded),
                  onPressed: () => set(() => hideNext = !hideNext),
                ),
              ),
            ),
            const SizedBox(height: FormTokens.fieldGap),
            TextField(
              controller: again,
              obscureText: hideAgain,
              decoration: InputDecoration(
                labelText: 'Nhập lại mật khẩu mới',
                errorText: error,
                prefixIcon: const Icon(Icons.check_circle_outline_rounded),
                suffixIcon: IconButton(
                  tooltip: 'Hiện / ẩn mật khẩu',
                  icon: Icon(hideAgain ? Icons.visibility_off_rounded : Icons.visibility_rounded),
                  onPressed: () => set(() => hideAgain = !hideAgain),
                ),
              ),
            ),
          ],
        );
      },
    ),
  );
  if (ok == true) {
    final api = ref.read(apiProvider);
    try {
      await api.post('/me/password', {'currentPassword': current.text, 'newPassword': next.text, 'refreshToken': api.refreshToken});
      if (context.mounted) showToast(context, 'Đã đổi mật khẩu');
    } on ApiException catch (e) {
      if (context.mounted) showToast(context, e.message, error: true);
    }
  }
  for (final c in [current, next, again]) {
    c.dispose();
  }
}

Future<void> _editProfile(BuildContext context, WidgetRef ref) async {
  final session = ref.read(sessionProvider);
  final user = session.user ?? {};
  final name = TextEditingController(text: user['displayName'] as String?);
  final bio = TextEditingController(text: user['bio'] as String?);

  final ok = await showModalBottomSheet<bool>(
    sheetAnimationStyle: kSheetAnim,
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    builder: (ctx) => StatefulBuilder(
      builder: (ctx, set) {
        final scheme = Theme.of(ctx).colorScheme;
        return FormSheetBody(
          padding: FormTokens.sheetPadding,
          action: FormSaveButton(label: 'Lưu thay đổi', onPressed: () => Navigator.pop(ctx, true)),
          children: [
            FormSheetHeader(title: 'Hồ sơ cá nhân', icon: Icons.person_rounded, onClose: () => Navigator.pop(ctx, false)),
            const SizedBox(height: 4),
            // Avatar đổi ảnh
            Center(
              child: Stack(
                children: [
                  Container(
                    padding: const EdgeInsets.all(3),
                    decoration: BoxDecoration(
                      shape: BoxShape.circle,
                      border: Border.all(color: scheme.primary.withValues(alpha: 0.3), width: 2),
                    ),
                    child: UserAvatar(session.user ?? user, radius: 40),
                  ),
                  Positioned(
                    right: 0,
                    bottom: 0,
                    child: GestureDetector(
                      onTap: () async {
                        await editAvatar(ctx, ref);
                        if (ctx.mounted) set(() {});
                      },
                      child: Container(
                        padding: const EdgeInsets.all(8),
                        decoration: BoxDecoration(
                          color: scheme.primary,
                          shape: BoxShape.circle,
                          boxShadow: [BoxShadow(color: Colors.black.withValues(alpha: 0.2), blurRadius: 6, offset: const Offset(0, 2))],
                        ),
                        child: const Icon(Icons.camera_alt_rounded, size: 18, color: Colors.white),
                      ),
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 20),
            TextField(
              controller: name,
              decoration: const InputDecoration(labelText: 'Tên hiển thị', prefixIcon: Icon(Icons.badge_outlined)),
            ),
            const SizedBox(height: FormTokens.fieldGap),
            TextField(
              controller: bio,
              maxLines: 3,
              minLines: 1,
              decoration: const InputDecoration(labelText: 'Giới thiệu bản thân', prefixIcon: Icon(Icons.edit_note_rounded)),
            ),
            const SizedBox(height: FormTokens.fieldGap),
            AppCard(
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
              child: Row(
                children: [
                  const Icon(Icons.alternate_email_rounded, size: 20),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Text('${user['username']} · ${user['email']}', style: TextStyle(fontSize: 13, color: scheme.onSurfaceVariant)),
                  ),
                  Icon(Icons.verified_user_rounded, size: 18, color: scheme.primary),
                ],
              ),
            ),
          ],
        );
      },
    ),
  );

  if (ok != true) return;
  try {
    final u = await ref.read(apiProvider).put<Map<String, dynamic>>('/me', {
      'displayName': name.text.trim().isEmpty ? user['displayName'] : name.text.trim(),
      'bio': bio.text.trim(),
      'avatarFileId': session.user?['avatarFileId'],
      'birthday': session.user?['birthday'],
    });
    session.updateUser(u);
    if (context.mounted) showToast(context, 'Đã cập nhật hồ sơ');
  } on ApiException catch (e) {
    if (context.mounted) showToast(context, e.message, error: true);
  }
}

/// Thẻ hồ sơ đầu trang: đã đăng nhập → tên, tài khoản, mở nhóm Tài khoản; chưa → lời mời đăng nhập.
class _ProfileCard extends ConsumerWidget {
  const _ProfileCard({required this.onOpen});
  final VoidCallback onOpen;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final session = ref.watch(sessionProvider);
    // Màu banner toàn ứng dụng (một nguồn); chữ sáng / tối theo tương phản
    final t = bannerTokensOf(ref, context);
    final hero = t.fill;
    final gradient = t.gradient;
    if (!session.isLoggedIn) {
      return AppCard(
        gradient: gradient,
        padding: const EdgeInsets.all(16),
        child: Column(
          children: [
            Row(
              children: [
                Container(
                  width: 48,
                  height: 48,
                  decoration: BoxDecoration(color: t.insetSurface, borderRadius: BorderRadius.circular(10)),
                  child: Icon(Icons.cloud_off_rounded, color: t.foreground),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        'Đang dùng offline',
                        style: TextStyle(color: t.foreground, fontSize: 16, fontWeight: FontWeight.w800),
                      ),
                      Text('Đăng nhập để sao lưu, đồng bộ nhiều máy và kết nối bạn bè', style: TextStyle(color: t.mutedForeground, fontSize: 12)),
                    ],
                  ),
                ),
              ],
            ),
            const SizedBox(height: 12),
            Row(
              children: [
                Expanded(
                  child: OutlinedButton(
                    style: OutlinedButton.styleFrom(
                      foregroundColor: t.foreground,
                      side: BorderSide(color: t.mutedForeground),
                      minimumSize: const Size(64, 42),
                    ),
                    onPressed: () => context.push('/register'),
                    child: const Text('Tạo tài khoản', style: TextStyle(fontWeight: FontWeight.w700)),
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: FilledButton(
                    style: FilledButton.styleFrom(backgroundColor: t.foreground, foregroundColor: hero, minimumSize: const Size(64, 42)),
                    onPressed: () => context.push('/login'),
                    child: const Text('Đăng nhập', style: TextStyle(fontWeight: FontWeight.w800)),
                  ),
                ),
              ],
            ),
          ],
        ),
      );
    }
    final u = session.user ?? {};
    return AppCard(
      gradient: gradient,
      padding: const EdgeInsets.all(16),
      onTap: onOpen,
      child: Row(
        children: [
          Container(
            padding: const EdgeInsets.all(2),
            decoration: BoxDecoration(color: t.foreground, shape: BoxShape.circle),
            child: UserAvatar(u, radius: 26),
          ),
          const SizedBox(width: 14),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  u['displayName'] as String? ?? '',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(color: t.foreground, fontSize: 18, fontWeight: FontWeight.w800),
                ),
                Text(
                  '@${u['username']} · ${u['email']}',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(color: t.mutedForeground, fontSize: 12),
                ),
                if (session.roles.isNotEmpty) ...[
                  const SizedBox(height: 6),
                  Wrap(
                    spacing: 6,
                    children: [
                      for (final r in session.roles)
                        Container(
                          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
                          decoration: BoxDecoration(color: t.insetSurface, borderRadius: BorderRadius.circular(6)),
                          child: Text(
                            r,
                            style: TextStyle(color: t.foreground, fontSize: 11, fontWeight: FontWeight.w700),
                          ),
                        ),
                    ],
                  ),
                ],
              ],
            ),
          ),
          Container(
            width: 36,
            height: 36,
            decoration: BoxDecoration(color: t.insetSurface, borderRadius: BorderRadius.circular(10)),
            child: Icon(Icons.chevron_right_rounded, color: t.foreground, size: 22),
          ),
        ],
      ),
    );
  }
}

class _GroupTitle extends StatelessWidget {
  const _GroupTitle(this.title);
  final String title;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.fromLTRB(6, 20, 6, 8),
    child: Text(
      title.toUpperCase(),
      style: TextStyle(fontSize: 12, fontWeight: FontWeight.w800, letterSpacing: 0.8, color: Theme.of(context).colorScheme.onSurfaceVariant),
    ),
  );
}

/// Dòng cài đặt: ô icon màu · tiêu đề (+ mô tả) · giá trị / công tắc / mũi tên.
/// Cao tối thiểu 48dp, tự giãn theo chữ; tiêu đề / mô tả xuống dòng (không cắt); giá trị dài hoặc màn hẹp / chữ lớn
/// → giá trị xuống dưới tiêu đề thay vì ép bên phải đè công tắc.
class _SettingRow extends StatelessWidget {
  const _SettingRow(this.s);
  final _S s;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final isSwitch = s.switchValue != null;
    final navigable = s.onTap != null;
    final valueStyle = TextStyle(fontSize: 13, fontWeight: FontWeight.w700, color: scheme.primary);
    Widget valueText(int? lines) => AnimatedSwitcher(
      duration: const Duration(milliseconds: 250),
      transitionBuilder: (c, a) => FadeTransition(opacity: a, child: c),
      layoutBuilder: (cur, prev) => Stack(alignment: AlignmentDirectional.centerStart, children: [...prev, ?cur]),
      child: Text(s.value!, key: ValueKey(s.value), maxLines: lines, overflow: lines == null ? null : TextOverflow.ellipsis, style: valueStyle),
    );
    final row = LayoutBuilder(
      builder: (context, c) {
        final scale = MediaQuery.textScalerOf(context).scale(1);
        // Giá trị bên phải chỉ khi dòng không có mô tả và tên + giá trị vừa một hàng; còn lại → dưới tiêu đề (đọc đủ, không ép tên)
        final avail = c.maxWidth - 62 - 40;
        final inline = s.value != null && s.subtitle == null && (s.title.length * 8.2 + s.value!.length * 7.5 + 16) * scale <= avail;
        return ConstrainedBox(
          constraints: const BoxConstraints(minHeight: 48),
          child: Padding(
            padding: const EdgeInsets.fromLTRB(12, 10, 10, 10),
            child: Row(
              children: [
                Container(
                  width: 36,
                  height: 36,
                  decoration: BoxDecoration(
                    gradient: LinearGradient(
                      colors: [Color.lerp(s.color, Colors.white, 0.1)!, Color.lerp(s.color, Colors.black, 0.15)!],
                      begin: Alignment.topLeft,
                      end: Alignment.bottomRight,
                    ),
                    borderRadius: BorderRadius.circular(9),
                  ),
                  child: Icon(s.icon, size: 19, color: Colors.white),
                ),
                const SizedBox(width: 14),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        s.title,
                        style: TextStyle(fontSize: 15, fontWeight: s.danger ? FontWeight.w800 : FontWeight.w600, color: s.danger ? AppColors.expense : null),
                      ),
                      if (s.value != null && !inline) Padding(padding: const EdgeInsets.only(top: 1), child: valueText(null)),
                      if (s.subtitle != null) Text(s.subtitle!, style: TextStyle(fontSize: 12, color: scheme.onSurfaceVariant)),
                    ],
                  ),
                ),
                if (s.value != null && inline) ...[
                  const SizedBox(width: 8),
                  ConstrainedBox(
                    constraints: BoxConstraints(maxWidth: avail * 0.5),
                    child: valueText(1),
                  ),
                ],
                if (isSwitch)
                  Switch(value: s.switchValue!, onChanged: s.onSwitch)
                else if (navigable)
                  Icon(Icons.chevron_right_rounded, color: scheme.onSurfaceVariant.withValues(alpha: 0.7))
                else
                  const SizedBox(width: 8),
              ],
            ),
          ),
        );
      },
    );
    if (isSwitch) {
      return Semantics(
        toggled: s.switchValue,
        label: s.title,
        child: GestureDetector(behavior: HitTestBehavior.opaque, onTap: () => s.onSwitch?.call(!s.switchValue!), child: row),
      );
    }
    if (!navigable) return row;
    return Pressable(scale: 0.98, onTap: s.onTap, child: row);
  }
}

/// Thẻ chọn giao diện có hình xem trước (sáng / tối / tự động).
class _ThemeOption extends StatelessWidget {
  const _ThemeOption({required this.mode, required this.label, required this.selected, required this.accent, required this.onTap});
  final String mode;
  final String label;
  final bool selected;
  final Color accent;
  final VoidCallback onTap;

  Widget _mock(bool dark) {
    final bg = dark ? const Color(0xFF15181C) : const Color(0xFFF4F5F7);
    final card = dark ? const Color(0xFF262A30) : Colors.white;
    final line = dark ? const Color(0xFF3A3F46) : const Color(0xFFDDE0E4);
    return Container(
      color: bg,
      padding: const EdgeInsets.all(6),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Container(
            height: 14,
            decoration: BoxDecoration(color: accent, borderRadius: BorderRadius.circular(3)),
          ),
          const SizedBox(height: 4),
          Container(
            height: 18,
            decoration: BoxDecoration(color: card, borderRadius: BorderRadius.circular(3)),
            padding: const EdgeInsets.all(4),
            child: Container(color: line),
          ),
          const SizedBox(height: 4),
          Row(
            children: [
              Expanded(
                child: Container(
                  height: 8,
                  decoration: BoxDecoration(color: line, borderRadius: BorderRadius.circular(2)),
                ),
              ),
              const SizedBox(width: 4),
              Container(
                width: 8,
                height: 8,
                decoration: BoxDecoration(color: accent, shape: BoxShape.circle),
              ),
            ],
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final preview = switch (mode) {
      'light' => _mock(false),
      'dark' => _mock(true),
      _ => Row(
        children: [
          Expanded(child: ClipRect(child: _mock(false))),
          Expanded(child: ClipRect(child: _mock(true))),
        ],
      ),
    };
    return Pressable(
      scale: 0.95,
      onTap: () {
        Haptic.selectionClick();
        onTap();
      },
      child: Column(
        children: [
          AnimatedContainer(
            duration: const Duration(milliseconds: 250),
            curve: Curves.easeOutCubic,
            height: 72,
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(10),
              border: Border.all(color: selected ? scheme.primary : scheme.outlineVariant.withValues(alpha: 0.5), width: selected ? 2.5 : 1),
              boxShadow: selected ? [BoxShadow(color: scheme.primary.withValues(alpha: 0.3), blurRadius: 10, offset: const Offset(0, 3))] : null,
            ),
            child: ClipRRect(
              borderRadius: BorderRadius.circular(8),
              child: Stack(
                fit: StackFit.expand,
                children: [
                  preview,
                  Positioned(
                    right: 4,
                    bottom: 4,
                    child: AnimatedScale(
                      scale: selected ? 1 : 0,
                      duration: const Duration(milliseconds: 250),
                      curve: Curves.easeOutBack,
                      child: Container(
                        width: 18,
                        height: 18,
                        decoration: BoxDecoration(color: scheme.primary, shape: BoxShape.circle),
                        child: Icon(Icons.check_rounded, size: 13, color: scheme.onPrimary),
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
          const SizedBox(height: 6),
          Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Icon(
                switch (mode) {
                  'light' => Icons.light_mode_rounded,
                  'dark' => Icons.dark_mode_rounded,
                  _ => Icons.brightness_auto_rounded,
                },
                size: 14,
                color: selected ? scheme.primary : scheme.onSurfaceVariant,
              ),
              const SizedBox(width: 4),
              Flexible(
                child: Text(
                  label,
                  textAlign: TextAlign.center,
                  style: TextStyle(fontSize: 13, fontWeight: selected ? FontWeight.w800 : FontWeight.w600, color: selected ? scheme.primary : null),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

/// Đăng nhập / đăng ký.
class AuthPage extends ConsumerStatefulWidget {
  const AuthPage({super.key, this.startWithRegister = false});

  /// Mở thẳng vào form đăng ký (nút "Tạo tài khoản").
  final bool startWithRegister;

  @override
  ConsumerState<AuthPage> createState() => _AuthPageState();
}

class _AuthPageState extends ConsumerState<AuthPage> {
  late bool register = widget.startWithRegister;
  bool busy = false;
  bool hide = true;
  bool agree = false;
  final login = TextEditingController();
  final email = TextEditingController();
  final username = TextEditingController();
  final name = TextEditingController();
  final password = TextEditingController();

  @override
  void dispose() {
    for (final controller in [login, email, username, name, password]) {
      controller.dispose();
    }
    super.dispose();
  }

  Future<void> _submit() async {
    if (busy || (register && !agree)) return;
    FocusScope.of(context).unfocus();
    setState(() => busy = true);
    // Lấy trước khi chờ: trong lúc đăng nhập, theme / khung trang có thể đổi theo tài khoản mới.
    final router = GoRouter.of(context);
    try {
      final s = ref.read(sessionProvider);
      if (register) {
        await s.register(email.text.trim(), username.text.trim(), password.text, name.text.trim(), acceptTerms: agree);
      } else {
        await s.login(login.text.trim(), password.text);
      }
      // Đăng nhập thành công thì luôn về trang chủ, kể cả khi màn này đã được dựng lại
      final ctx = mounted ? context : router.routerDelegate.navigatorKey.currentContext;
      if (ctx != null && ctx.mounted) showToast(ctx, 'Xin chào ${s.user?['displayName']} 👋');
      router.go('/');
    } on ApiException catch (e) {
      if (mounted) showToast(context, e.message, error: true);
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Scaffold(
      appBar: AppBar(backgroundColor: Colors.transparent, elevation: 0),
      body: SafeArea(
        top: false,
        child: Center(
          child: SingleChildScrollView(
            keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
            padding: const EdgeInsets.fromLTRB(16, 12, 16, 28),
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 420),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Row(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      Container(
                        width: 46,
                        height: 46,
                        decoration: BoxDecoration(
                          color: scheme.primary,
                          borderRadius: BorderRadius.circular(15),
                        ),
                        child: Icon(Icons.account_balance_wallet_rounded, color: scheme.onPrimary, size: 26),
                      ).fx().scale(duration: 360.ms, curve: Curves.easeOutBack),
                      const SizedBox(width: 12),
                      Flexible(
                        child: Text(
                          AppConfig.appName,
                          style: TextStyle(fontSize: 26, fontWeight: FontWeight.w800, color: scheme.primary),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 24),
                  Container(
                    padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 24),
                    decoration: BoxDecoration(
                      color: scheme.surface,
                      borderRadius: BorderRadius.circular(26),
                      border: Border.all(color: scheme.outlineVariant),
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        Text(
                          register ? 'Tạo tài khoản' : 'Chào mừng trở lại',
                          style: TextStyle(color: scheme.onSurface, fontSize: 23, fontWeight: FontWeight.w800),
                        ),
                        const SizedBox(height: 6),
                        Text(
                          register ? 'Điền thông tin để bắt đầu dùng LinTin.' : 'Đăng nhập để đồng bộ dữ liệu trên các thiết bị.',
                          style: TextStyle(color: scheme.onSurfaceVariant, fontSize: 14, height: 1.5),
                        ),
                        const SizedBox(height: 24),
                        AnimatedSize(
                          duration: const Duration(milliseconds: 300),
                          curve: Curves.easeOutCubic,
                          child: Column(
                            children: [
                              if (register) ...[
                                TextField(
                                  controller: name,
                                  textInputAction: TextInputAction.next,
                                  decoration: const InputDecoration(labelText: 'Tên hiển thị', prefixIcon: Icon(Icons.badge_rounded)),
                                ),
                                const SizedBox(height: 12),
                                TextField(
                                  controller: email,
                                  textInputAction: TextInputAction.next,
                                  keyboardType: TextInputType.emailAddress,
                                  decoration: const InputDecoration(labelText: 'Email', prefixIcon: Icon(Icons.email_rounded)),
                                ),
                                const SizedBox(height: 12),
                                TextField(
                                  controller: username,
                                  textInputAction: TextInputAction.next,
                                  decoration: const InputDecoration(
                                    labelText: 'Tên đăng nhập',
                                    helperText: 'Chữ thường, số, dấu _ hoặc .',
                                    prefixIcon: Icon(Icons.alternate_email_rounded),
                                  ),
                                ),
                              ] else
                                TextField(
                                  controller: login,
                                  textInputAction: TextInputAction.next,
                                  decoration: const InputDecoration(labelText: 'Email hoặc tên đăng nhập', prefixIcon: Icon(Icons.person_rounded)),
                                ),
                            ],
                          ),
                        ),
                        const SizedBox(height: 12),
                        TextField(
                          controller: password,
                          obscureText: hide,
                          autocorrect: false,
                          enableSuggestions: false,
                          textInputAction: TextInputAction.done,
                          onSubmitted: (_) => _submit(),
                          decoration: InputDecoration(
                            labelText: 'Mật khẩu',
                            prefixIcon: const Icon(Icons.lock_rounded),
                            suffixIcon: IconButton(
                              tooltip: 'Hiện / ẩn mật khẩu',
                              onPressed: () => setState(() => hide = !hide),
                              icon: Icon(hide ? Icons.visibility_rounded : Icons.visibility_off_rounded),
                            ),
                          ),
                        ),
                        // Bắt buộc đồng ý điều khoản khi đăng ký (App Store 1.2: không dung thứ nội dung phản cảm)
                        AnimatedSize(
                          duration: const Duration(milliseconds: 250),
                          curve: Curves.easeOutCubic,
                          child: !register
                              ? const SizedBox(width: double.infinity)
                              : Padding(
                                  padding: const EdgeInsets.only(top: 12),
                                  child: Row(
                                    crossAxisAlignment: CrossAxisAlignment.start,
                                    children: [
                                      Checkbox(value: agree, onChanged: (v) => setState(() => agree = v ?? false)),
                                      Expanded(
                                        child: Padding(
                                          padding: const EdgeInsets.only(top: 12),
                                          child: Wrap(
                                            children: [
                                              const Text('Tôi đồng ý '),
                                              GestureDetector(
                                                onTap: () => context.push('/legal/terms'),
                                                child: Text(
                                                  'Điều khoản sử dụng',
                                                  style: TextStyle(color: Theme.of(context).colorScheme.primary, fontWeight: FontWeight.w700),
                                                ),
                                              ),
                                              const Text(' và '),
                                              GestureDetector(
                                                onTap: () => context.push('/legal/privacy'),
                                                child: Text(
                                                  'Chính sách quyền riêng tư',
                                                  style: TextStyle(color: Theme.of(context).colorScheme.primary, fontWeight: FontWeight.w700),
                                                ),
                                              ),
                                              const Text('. Không đăng nội dung phản cảm hay lạm dụng người khác.'),
                                            ],
                                          ),
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                        ),
                        const SizedBox(height: 20),
                        FilledButton(
                          style: FilledButton.styleFrom(
                            minimumSize: const Size(0, 52),
                            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
                            textStyle: const TextStyle(fontSize: 16, fontWeight: FontWeight.w700),
                          ),
                          onPressed: busy || (register && !agree) ? null : _submit,
                          child: busy
                              ? const SizedBox.square(dimension: 22, child: CircularProgressIndicator(strokeWidth: 2.5))
                              : Text(register ? 'Đăng ký' : 'Đăng nhập'),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(height: 8),
                  TextButton(
                    onPressed: busy
                        ? null
                        : () {
                            FocusScope.of(context).unfocus();
                            setState(() => register = !register);
                          },
                    child: Text(register ? 'Đã có tài khoản? Đăng nhập' : 'Chưa có tài khoản? Đăng ký', textAlign: TextAlign.center),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// Tuỳ chỉnh menu: tab dưới cùng (tối đa 4) và tiện ích trang chủ, kéo thả để sắp xếp.
class MenuConfigPage extends ConsumerStatefulWidget {
  const MenuConfigPage({super.key});

  @override
  ConsumerState<MenuConfigPage> createState() => _MenuConfigPageState();
}

class _MenuConfigPageState extends ConsumerState<MenuConfigPage> {
  late MenuLayout layout = MenuLayout.of(ref.read(storeProvider));
  late List<String> tabs = [...layout.tabs];
  late List<String> shortcuts = [...layout.shortcuts];

  @override
  Widget build(BuildContext context) {
    final session = ref.watch(sessionProvider);
    final available = features.where((f) => f.visible(session)).toList();
    return Scaffold(
      appBar: AppBar(
        title: const Text('Tuỳ chỉnh menu'),
        actions: [
          TextButton(
            onPressed: () {
              MenuLayout(tabs, shortcuts).save(ref.read(storeProvider));
              showToast(context, 'Đã lưu menu');
              Navigator.of(context).maybePop();
            },
            child: const Text('Lưu'),
          ),
        ],
      ),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          const SectionTitle('Thanh điều hướng (tối đa 4 + Menu)'),
          ReorderableListView(
            shrinkWrap: true,
            buildDefaultDragHandles: false,
            proxyDecorator: liftOnDrag,
            physics: const NeverScrollableScrollPhysics(),
            onReorder: (o, n) => setState(() {
              final x = tabs.removeAt(o);
              tabs.insert(n > o ? n - 1 : n, x);
            }),
            children: [
              for (final (i, id) in tabs.indexed)
                ListTile(
                  key: ValueKey('tab-$id'),
                  leading: Icon(featureById(id)?.icon),
                  title: Text(featureById(id)?.title ?? id),
                  trailing: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      IconButton(tooltip: 'Xoá', onPressed: () => setState(() => tabs.remove(id)), icon: const Icon(Icons.remove_circle_outline_rounded)),
                      DragHandle(index: i),
                    ],
                  ),
                ),
            ],
          ),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              for (final f in available.where((f) => !tabs.contains(f.id) && f.id != 'settings'))
                ActionChip(avatar: Icon(f.icon, size: 18), label: Text(f.title), onPressed: tabs.length >= 4 ? null : () => setState(() => tabs.add(f.id))),
            ],
          ),
          SectionTitle(
            'Tiện ích trang chủ',
            trailing: TextButton(
              onPressed: () => setState(() => shortcuts.addAll(available.where((f) => f.id != 'home' && !shortcuts.contains(f.id)).map((f) => f.id))),
              child: const Text('Thêm tất cả'),
            ),
          ),
          AnimatedSize(
            duration: const Duration(milliseconds: 250),
            curve: Curves.easeOutCubic,
            child: shortcuts.isEmpty
                ? Padding(
                    padding: const EdgeInsets.fromLTRB(4, 0, 4, 10),
                    child: Text(
                      'Chưa ghim tiện ích nào — trang chủ sẽ tự hiện các chức năng chưa có trên thanh điều hướng. Mọi chức năng luôn mở được qua ô "Tất cả".',
                      style: TextStyle(color: Theme.of(context).colorScheme.onSurfaceVariant, fontSize: 13),
                    ),
                  )
                : const SizedBox(width: double.infinity),
          ),
          ReorderableListView(
            shrinkWrap: true,
            buildDefaultDragHandles: false,
            proxyDecorator: liftOnDrag,
            physics: const NeverScrollableScrollPhysics(),
            onReorder: (o, n) => setState(() {
              final x = shortcuts.removeAt(o);
              shortcuts.insert(n > o ? n - 1 : n, x);
            }),
            children: [
              for (final (i, id) in shortcuts.indexed)
                ListTile(
                  key: ValueKey('sc-$id'),
                  leading: Icon(featureById(id)?.icon),
                  title: Text(featureById(id)?.title ?? id),
                  trailing: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      IconButton(tooltip: 'Xoá', onPressed: () => setState(() => shortcuts.remove(id)), icon: const Icon(Icons.remove_circle_outline_rounded)),
                      DragHandle(index: i),
                    ],
                  ),
                ),
            ],
          ),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              for (final f in available.where((f) => !shortcuts.contains(f.id) && f.id != 'home'))
                ActionChip(avatar: Icon(f.icon, size: 18), label: Text(f.title), onPressed: () => setState(() => shortcuts.add(f.id))),
            ],
          ),
          const SizedBox(height: 12),
          TextButton(
            onPressed: () => setState(() {
              tabs = [...MenuLayout.defaultTabs];
              shortcuts = [...MenuLayout.defaultShortcuts];
            }),
            child: const Text('Khôi phục mặc định'),
          ),
        ],
      ),
    );
  }
}

/// Trạng thái đồng bộ, hàng đợi offline, dọn bộ nhớ đệm.
class SyncStatusPage extends ConsumerWidget {
  const SyncStatusPage({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final sync = ref.watch(syncProvider);
    final store = ref.watch(storeProvider);
    final rt = ref.watch(realtimeProvider);
    final scheme = Theme.of(context).colorScheme;
    final dirty = store.dirtyRecords();
    final uploads = store.pendingUploads();
    final outbox = store.outbox();

    final (statusColor, statusIcon, statusTitle, statusSub) = switch (sync.state) {
      SyncState.syncing => (scheme.primary, Icons.sync_rounded, 'Đang đồng bộ...', 'Đang trao đổi dữ liệu với máy chủ'),
      SyncState.error => (AppColors.expense, Icons.cloud_off_rounded, 'Đồng bộ gặp lỗi', sync.lastError ?? 'Chưa kết nối được máy chủ'),
      _ => (
        AppColors.income,
        Icons.cloud_done_rounded,
        dirty.isEmpty && uploads.isEmpty && outbox.isEmpty ? 'Đã đồng bộ' : 'Có thay đổi chờ đồng bộ',
        sync.lastSyncedAt == null ? 'Chưa đồng bộ lần nào' : 'Lần cuối lúc ${Fmt.time(sync.lastSyncedAt!)}',
      ),
    };

    Future<void> clearCache() async {
      final confirm = await showDialog<bool>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: const Text('Dọn sạch bộ nhớ đệm ảnh?'),
          content: const Text(
            'Toàn bộ ảnh lưu tạm trong phiên này sẽ được dọn sạch để giải phóng dung lượng. '
            'Khi đăng xuất, hệ thống cũng tự động dọn sạch hoàn toàn các ảnh này. '
            'Dữ liệu thu chi không bị ảnh hưởng.',
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Huỷ')),
            FilledButton(
              style: FilledButton.styleFrom(backgroundColor: Theme.of(context).colorScheme.error),
              onPressed: () => Navigator.pop(ctx, true),
              child: const Text('Dọn sạch'),
            ),
          ],
        ),
      );
      if (confirm == true) {
        await store.clearDownloadedFiles();
        if (context.mounted) {
          ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Đã dọn sạch ảnh trên máy, giải phóng dung lượng')));
        }
      }
    }

    Widget statTile(IconData icon, Color color, String label, int count, {Widget? trailing}) => AppCard(
      padding: const EdgeInsets.all(14),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Container(
                width: 34,
                height: 34,
                decoration: BoxDecoration(color: color.withValues(alpha: 0.14), borderRadius: BorderRadius.circular(10)),
                child: Icon(icon, size: 18, color: color),
              ),
              const Spacer(),
              ?trailing,
            ],
          ),
          const SizedBox(height: 10),
          Text(
            '$count',
            style: TextStyle(fontSize: 22, fontWeight: FontWeight.w800, color: count > 0 ? color : scheme.onSurface),
          ),
          const SizedBox(height: 2),
          Text(
            label,
            style: TextStyle(fontSize: 12.5, color: scheme.onSurfaceVariant, fontWeight: FontWeight.w500),
          ),
        ],
      ),
    );

    return Scaffold(
      appBar: AppBar(title: const Text('Đồng bộ')),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(16, 8, 16, 28),
        children: [
          // Thẻ trạng thái tổng quan nổi bật
          Container(
            padding: const EdgeInsets.all(18),
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(22),
              gradient: LinearGradient(
                begin: Alignment.topLeft,
                end: Alignment.bottomRight,
                colors: [statusColor.withValues(alpha: 0.16), statusColor.withValues(alpha: 0.05)],
              ),
              border: Border.all(color: statusColor.withValues(alpha: 0.28)),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Container(
                      width: 48,
                      height: 48,
                      decoration: BoxDecoration(color: statusColor.withValues(alpha: 0.18), shape: BoxShape.circle),
                      child: Icon(statusIcon, color: statusColor, size: 26),
                    ),
                    const SizedBox(width: 14),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            statusTitle,
                            style: TextStyle(fontSize: 17, fontWeight: FontWeight.w800, color: statusColor),
                          ),
                          const SizedBox(height: 2),
                          Text(statusSub, style: TextStyle(fontSize: 12.5, color: scheme.onSurfaceVariant)),
                        ],
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 14),
                Wrap(
                  spacing: 8,
                  runSpacing: 6,
                  children: [
                    Container(
                      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
                      decoration: BoxDecoration(color: scheme.surface.withValues(alpha: 0.85), borderRadius: BorderRadius.circular(999)),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Icon(Icons.circle, size: 8, color: rt.connected ? AppColors.income : scheme.outline),
                          const SizedBox(width: 6),
                          Text(
                            rt.connected ? 'Realtime: Đã kết nối' : 'Realtime: Chưa kết nối',
                            style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w600),
                          ),
                        ],
                      ),
                    ),
                    Container(
                      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
                      decoration: BoxDecoration(color: scheme.surface.withValues(alpha: 0.85), borderRadius: BorderRadius.circular(999)),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Icon(Icons.history_rounded, size: 14, color: scheme.primary),
                          const SizedBox(width: 5),
                          Text(
                            sync.lastSyncedAt == null ? 'Chưa đồng bộ' : 'Gần nhất: ${Fmt.time(sync.lastSyncedAt!)}',
                            style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w600),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),
          const SizedBox(height: 12),
          // Bật/tắt tự động đồng bộ
          AppCard(
            padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 6),
            child: SwitchListTile(
              value: sync.autoSync,
              onChanged: (v) => sync.autoSync = v,
              secondary: Container(
                width: 40,
                height: 40,
                decoration: BoxDecoration(color: scheme.primary.withValues(alpha: 0.12), borderRadius: BorderRadius.circular(12)),
                child: Icon(sync.autoSync ? Icons.cloud_sync_rounded : Icons.phone_iphone_rounded, color: scheme.primary),
              ),
              title: const Text('Tự động đồng bộ', style: TextStyle(fontWeight: FontWeight.w700)),
              subtitle: AnimatedSwitcher(
                duration: const Duration(milliseconds: 250),
                child: Text(
                  sync.autoSync
                      ? 'Mọi thay đổi tự đẩy lên máy chủ và tải về từ các máy khác.'
                      : 'Dữ liệu và ảnh chỉ lưu trên máy này. Bấm "Đồng bộ ngay" khi muốn đồng bộ.',
                  key: ValueKey(sync.autoSync),
                  style: TextStyle(fontSize: 12.5, color: scheme.onSurfaceVariant),
                ),
              ),
            ),
          ),
          const SizedBox(height: 12),
          // Lưới 2x2 hàng đợi & bộ nhớ đệm
          Row(
            children: [
              Expanded(child: statTile(Icons.edit_note_rounded, scheme.primary, 'Bản ghi chờ đẩy', dirty.length)),
              const SizedBox(width: 10),
              Expanded(child: statTile(Icons.cloud_upload_rounded, AppColors.transfer, 'Ảnh chờ tải lên', uploads.length)),
            ],
          ),
          const SizedBox(height: 10),
          Row(
            children: [
              Expanded(child: statTile(Icons.outbox_rounded, AppColors.income, 'Bài / tin chờ gửi', outbox.length)),
              const SizedBox(width: 10),
              Expanded(
                child: statTile(
                  Icons.photo_library_rounded,
                  const Color(0xFFF59E0B),
                  'Ảnh đệm phiên này',
                  store.localFileCount,
                  trailing: store.localFileCount > 0
                      ? InkWell(
                          borderRadius: BorderRadius.circular(8),
                          onTap: clearCache,
                          child: Container(
                            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                            decoration: BoxDecoration(color: AppColors.expense.withValues(alpha: 0.12), borderRadius: BorderRadius.circular(8)),
                            child: const Text(
                              'Dọn',
                              style: TextStyle(color: AppColors.expense, fontSize: 11.5, fontWeight: FontWeight.w700),
                            ),
                          ),
                        )
                      : null,
                ),
              ),
            ],
          ),
          const SizedBox(height: 16),
          // Nút thao tác chính
          Row(
            children: [
              Expanded(
                child: FilledButton.icon(
                  style: FilledButton.styleFrom(
                    minimumSize: const Size(0, 48),
                    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
                  ),
                  onPressed: sync.state == SyncState.syncing ? null : () => sync.sync(),
                  icon: const Icon(Icons.sync_rounded),
                  label: const Text('Đồng bộ ngay', style: TextStyle(fontWeight: FontWeight.w700)),
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: OutlinedButton.icon(
                  style: OutlinedButton.styleFrom(
                    minimumSize: const Size(0, 48),
                    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
                  ),
                  onPressed: sync.state == SyncState.syncing
                      ? null
                      : () async {
                          final confirm = await showDialog<bool>(
                            context: context,
                            builder: (ctx) => AlertDialog(
                              title: const Text('Đồng bộ lại toàn bộ?'),
                              content: const Text(
                                'App sẽ đặt lại mốc thời gian và kéo lại toàn bộ dữ liệu từ máy chủ về máy này. Các dữ liệu chưa đẩy lên vẫn được bảo lưu.',
                              ),
                              actions: [
                                TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Huỷ')),
                                FilledButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('Đồng ý')),
                              ],
                            ),
                          );
                          if (confirm == true) {
                            await sync.resetAndPullAll();
                            if (context.mounted) {
                              ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Đã đồng bộ lại toàn bộ dữ liệu')));
                            }
                          }
                        },
                  icon: const Icon(Icons.cloud_download_rounded),
                  label: const Text('Tải lại toàn bộ', style: TextStyle(fontWeight: FontWeight.w700)),
                ),
              ),
            ],
          ),
          const SizedBox(height: 10),
          Center(
            child: TextButton.icon(
              style: TextButton.styleFrom(foregroundColor: AppColors.expense),
              onPressed: sync.state == SyncState.syncing
                  ? null
                  : () async {
                      final confirm = await showDialog<bool>(
                        context: context,
                        builder: (ctx) => AlertDialog(
                          title: const Text('Làm sạch máy & tải lại?'),
                          content: const Text(
                            'Toàn bộ bộ nhớ đệm trên máy sẽ được dọn sạch và tải lại dữ liệu mới nhất từ máy chủ. '
                            'Dùng khi dữ liệu máy bị lệch hoặc bạn vừa xoá dữ liệu trên máy chủ.',
                          ),
                          actions: [
                            TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Huỷ')),
                            FilledButton(
                              style: FilledButton.styleFrom(backgroundColor: Theme.of(context).colorScheme.error),
                              onPressed: () => Navigator.pop(ctx, true),
                              child: const Text('Xoá & Tải lại'),
                            ),
                          ],
                        ),
                      );
                      if (confirm == true) {
                        await sync.wipeAndResync();
                        if (context.mounted) {
                          ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Đã làm sạch máy và tải lại dữ liệu từ máy chủ')));
                        }
                      }
                    },
              icon: const Icon(Icons.cleaning_services_rounded, size: 18),
              label: const Text('Làm sạch máy & tải lại từ máy chủ'),
            ),
          ),
          if (dirty.isNotEmpty) ...[
            const SizedBox(height: 12),
            const SectionTitle('Chi tiết chờ đồng bộ'),
            AppCard(
              padding: const EdgeInsets.symmetric(vertical: 4),
              child: Column(
                children: [
                  for (final d in dirty.take(50))
                    ListTile(
                      dense: true,
                      leading: Icon(Icons.pending_actions_rounded, size: 18, color: scheme.primary),
                      title: Text(d.entity, style: const TextStyle(fontWeight: FontWeight.w600)),
                      subtitle: Text(d.data['id'] as String, style: const TextStyle(fontSize: 11.5)),
                    ),
                ],
              ),
            ),
          ],
          const SizedBox(height: 12),
          Container(
            padding: const EdgeInsets.all(14),
            decoration: BoxDecoration(color: scheme.surfaceContainerHighest.withValues(alpha: 0.45), borderRadius: BorderRadius.circular(14)),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Icon(Icons.info_outline_rounded, size: 18, color: scheme.onSurfaceVariant),
                const SizedBox(width: 10),
                Expanded(
                  child: Text(
                    'Dữ liệu và ảnh luôn được lưu trong máy nên dùng được cả khi không có mạng. Khi đồng bộ, app đẩy thay đổi và ảnh mới lên máy chủ, '
                    'đồng thời tải về dữ liệu và ảnh còn thiếu (vd ảnh thêm từ máy khác). Ảnh của bản ghi đã xoá sẽ được dọn khỏi máy.',
                    style: TextStyle(fontSize: 12.5, height: 1.45, color: scheme.onSurfaceVariant),
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

/// Cấu hình mọi giá trị thời gian (không cố định trong code): mốc nhắc, nhắc mặc định, khung giờ timeline...
class TimeSettingsPage extends ConsumerWidget {
  const TimeSettingsPage({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final store = ref.watchTables(const [E.appSettings]);
    final lp = ref.watch(lunarPrefsProvider);
    final cfg = TimeConfig.of(store);
    final scheme = Theme.of(context).colorScheme;
    void save(TimeConfig c) => c.save(store);

    Future<void> addRemind() async {
      final value = TextEditingController();
      var unit = 1; // 1 phút, 60 giờ, 1440 ngày
      final r = await showDialog<int>(
        context: context,
        builder: (c) => StatefulBuilder(
          builder: (c, set) => AlertDialog(
            title: const Text('Thêm mốc nhắc'),
            // Xếp dọc (ô số + đơn vị có nhãn): không tràn ở màn 320dp / chữ lớn. AlertDialog đo bề rộng nội tại nên không dùng FieldPair (LayoutBuilder).
            content: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                TextField(
                  controller: value,
                  autofocus: true,
                  keyboardType: TextInputType.number,
                  decoration: const InputDecoration(labelText: 'Trước'),
                ),
                const SizedBox(height: FormTokens.fieldGap),
                DropdownButtonFormField<int>(
                  initialValue: unit,
                  isExpanded: true,
                  decoration: const InputDecoration(labelText: 'Đơn vị'),
                  items: const [
                    DropdownMenuItem(value: 1, child: Text('phút')),
                    DropdownMenuItem(value: 60, child: Text('giờ')),
                    DropdownMenuItem(value: 1440, child: Text('ngày')),
                  ],
                  onChanged: (v) => set(() => unit = v!),
                ),
              ],
            ),
            actions: [
              TextButton(onPressed: () => Navigator.pop(c), child: const Text('Huỷ')),
              FilledButton(onPressed: () => Navigator.pop(c, (int.tryParse(value.text) ?? -1) * unit), child: const Text('Thêm')),
            ],
          ),
        ),
      );
      if (r != null && r >= 0 && !cfg.remindOptions.contains(r)) save(cfg.copyWith(remindOptions: [...cfg.remindOptions, r]..sort()));
    }

    Widget remindPicker(String label, int? value, ValueChanged<int?> onChanged) => ValueTile(
      icon: Icons.notifications_active_rounded,
      title: label,
      value: TimeConfig.remindLabel(value),
      onTap: () async {
        final v = await pickFromList<int>(
          context,
          title: label,
          selected: value ?? -1,
          items: [
            (-1, 'Không nhắc', Icons.notifications_off_rounded),
            for (final m in {...cfg.remindOptions, ?value}) (m, TimeConfig.remindLabel(m), Icons.alarm_rounded),
          ],
        );
        if (v != null) onChanged(v == -1 ? null : v);
      },
    );

    return Scaffold(
      appBar: AppBar(title: const Text('Thời gian & nhắc nhở')),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(16, 0, 16, 40),
        children: [
          FormSection(
            title: 'Các mốc nhắc trước',
            padding: const EdgeInsets.all(14),
            children: [
              SizedBox(
                width: double.infinity,
                child: Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    for (final m in cfg.remindOptions)
                      InputChip(
                        label: Text(TimeConfig.remindLabel(m)),
                        onDeleted: cfg.remindOptions.length <= 1
                            ? null
                            : () => save(cfg.copyWith(remindOptions: cfg.remindOptions.where((x) => x != m).toList())),
                      ),
                    ActionChip(avatar: const Icon(Icons.add_rounded, size: 18), label: const Text('Thêm mốc'), onPressed: addRemind),
                  ],
                ),
              ),
            ],
          ),
          FormSection(
            title: 'Nhắc nhở mặc định',
            children: [
              remindPicker('Lịch trình mới', cfg.defaultRemind, (v) => save(cfg.copyWith(defaultRemind: v))),
              remindPicker('Từng hoạt động theo giờ', cfg.itemRemindMinutes, (v) => save(cfg.copyWith(itemRemindMinutes: v))),
            ],
          ),
          FormSection(
            title: 'Timeline trong ngày',
            padding: const EdgeInsets.all(14),
            children: [
              Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text('Giờ ưu tiên: ${cfg.priorityStartHour}:00 → ${cfg.priorityEndHour}:00'),
                  Text(
                    'Chỉ là khung hiển thị gọn trên lịch ngày/tuần — vẫn tạo, sửa, kéo lịch ở mọi giờ 00:00–24:00 và nhắc nhở không bị tắt ngoài khung.',
                    style: TextStyle(fontSize: 12, color: Theme.of(context).colorScheme.onSurfaceVariant),
                  ),
                  if (!cfg.priorityValid)
                    Text(
                      'Cấu hình đã lưu không hợp lệ (${cfg.dayStartHour}–${cfg.dayEndHour}) — đang dùng khung mặc định. Kéo thanh dưới để đặt lại.',
                      style: TextStyle(fontSize: 12, color: Theme.of(context).colorScheme.error),
                    ),
                  RangeSlider(
                    values: RangeValues(cfg.priorityStartHour.toDouble(), cfg.priorityEndHour.toDouble()),
                    min: 0,
                    max: 24,
                    divisions: 24,
                    labels: RangeLabels('${cfg.priorityStartHour}:00', '${cfg.priorityEndHour}:00'),
                    onChanged: (v) {
                      if (v.end - v.start >= 3) save(cfg.copyWith(dayStartHour: v.start.round(), dayEndHour: v.end.round()));
                    },
                  ),
                  const Padding(padding: EdgeInsets.only(top: 4, bottom: 6), child: Text('Trục giờ trên lịch')),
                  const ScheduleRangeToggle(),
                ],
              ),
              Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Padding(padding: EdgeInsets.only(top: 8, bottom: 6), child: Text('Chạm vào trục giờ sẽ làm tròn theo')),
                  Wrap(
                    spacing: 8,
                    children: [
                      for (final m in [5, 10, 15, 30, 60])
                        ChoiceChip(
                          label: Text('$m phút'),
                          selected: cfg.snapMinutes == m,
                          onSelected: (_) => save(cfg.copyWith(snapMinutes: m)),
                        ),
                    ],
                  ),
                ],
              ),
              Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Padding(padding: const EdgeInsets.only(top: 12), child: Text('Thời lượng mặc định của hoạt động mới: ${cfg.defaultActivityMinutes} phút')),
                  Slider(
                    value: cfg.defaultActivityMinutes.toDouble(),
                    min: 15,
                    max: 240,
                    divisions: 15,
                    label: '${cfg.defaultActivityMinutes} phút',
                    onChanged: (v) => save(cfg.copyWith(defaultActivityMinutes: v.round())),
                  ),
                ],
              ),
            ],
          ),
          const CalendarLookSection(),
          FormSection(
            title: 'Âm lịch Việt Nam',
            children: [
              SwitchListTile(
                title: const Text('Hiện trên Lịch trình'),
                subtitle: const Text('Hiển thị ngày âm cạnh ngày dương ở lịch tháng, tuần và ngày'),
                value: lp.showSchedule,
                onChanged: (v) => ref.read(lunarPrefsProvider.notifier).setShowSchedule(v),
              ),
              SwitchListTile(
                title: const Text('Hiện trên Lịch giao dịch'),
                subtitle: const Text('Hiển thị ngày âm trên lịch giao dịch (không đổi tổng thu chi)'),
                value: lp.showTx,
                onChanged: (v) => ref.read(lunarPrefsProvider.notifier).setShowTx(v),
              ),
              SwitchListTile(
                title: const Text('Hiện ở Trang chủ'),
                subtitle: const Text('Hiển thị ngày âm lịch hôm nay ở phần đầu trang chủ'),
                value: lp.showHome,
                onChanged: (v) => ref.read(lunarPrefsProvider.notifier).setShowHome(v),
              ),
            ],
          ),
          FormSection(
            title: 'Ngày nghỉ lễ',
            children: [
              ValueTile(
                icon: Icons.celebration_rounded,
                title: 'Ngày lễ trên lịch',
                value: HolidayPrefs.of(store).anyActive ? 'Đang bật' : 'Tắt',
                subtitle: 'Bộ ngày lễ Việt Nam, ngày nghỉ riêng, màu đánh dấu',
                onTap: () => context.push('/settings/holidays'),
              ),
            ],
          ),
          FormSection(
            title: 'Lịch',
            children: [
              const Padding(
                padding: EdgeInsets.fromLTRB(16, 12, 16, 14),
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [Text('Ngày đầu tuần'), SizedBox(height: 10), FirstDayPicker()]),
              ),
            ],
          ),
          const SizedBox(height: 16),
          Text('Mọi thay đổi được lưu ngay và đồng bộ sang các máy khác của bạn.', style: TextStyle(color: scheme.onSurfaceVariant, fontSize: 13)),
          TextButton(onPressed: () => save(TimeConfig.defaults()), child: const Text('Khôi phục mặc định')),
        ],
      ),
    );
  }
}

/// Cấu hình giao diện ô lịch: màu viền ô thường / hôm nay / đang chọn, độ dày viền, màu Thứ 7 & Chủ nhật. Có xem trước.
class CalendarLookSection extends ConsumerWidget {
  const CalendarLookSection({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final store = ref.watchTables(const [E.appSettings]);
    final look = CalendarLook.of(store);
    final scheme = Theme.of(context).colorScheme;
    void save(CalendarLook l) => l.save(store);

    Widget colorRow(String label, String value, ValueChanged<String> onChanged, {bool allowNone = false}) {
      Widget dot({required bool selected, Color? color, required VoidCallback onTap, Widget? child}) => Pressable(
        onTap: onTap,
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 220),
          curve: Curves.easeOutCubic,
          width: selected ? 32 : 28,
          height: selected ? 32 : 28,
          margin: const EdgeInsets.only(right: 8),
          decoration: BoxDecoration(
            color: color,
            borderRadius: BorderRadius.circular(12),
            border: Border.all(color: selected ? scheme.onSurface : scheme.outlineVariant, width: selected ? 2.5 : 1),
          ),
          child: child,
        ),
      );
      return Padding(
        padding: const EdgeInsets.symmetric(vertical: 8),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(label, style: const TextStyle(fontWeight: FontWeight.w600)),
            const SizedBox(height: 8),
            SizedBox(
              height: 34,
              child: ListView(
                scrollDirection: Axis.horizontal,
                children: [
                  dot(
                    selected: value == 'auto',
                    onTap: () => onChanged('auto'),
                    child: const Center(
                      child: Text('A', style: TextStyle(fontWeight: FontWeight.w800, fontSize: 12)),
                    ),
                  ),
                  if (allowNone)
                    dot(
                      selected: value == 'none',
                      onTap: () => onChanged('none'),
                      child: Icon(Icons.block_rounded, size: 16, color: scheme.onSurfaceVariant),
                    ),
                  for (final c in AppColors.palette) dot(selected: value.toUpperCase() == colorHex(c), color: c, onTap: () => onChanged(colorHex(c))),
                  dot(selected: value.toUpperCase() == '#FFFFFF', color: Colors.white, onTap: () => onChanged('#FFFFFF')),
                  // Màu tuỳ chỉnh (bộ chọn nâng cao)
                  Center(
                    child: CustomColorButton(
                      value: parseHex(value) ?? scheme.primary,
                      size: 28,
                      selected:
                          parseHex(value) != null && value.toUpperCase() != '#FFFFFF' && !AppColors.palette.any((c) => colorHex(c) == value.toUpperCase()),
                      onChanged: (c) => onChanged(colorHex(c)),
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      );
    }

    // Xem trước 1 tuần
    final now = DateTime.now();
    final monday = DateTime(now.year, now.month, now.day).subtract(Duration(days: now.weekday - 1));
    final preview = Column(
      children: [
        Row(
          children: [
            for (var i = 0; i < 7; i++)
              Expanded(
                child: SizedBox(height: 28, child: calendarDow(context, monday.add(Duration(days: i)), look)),
              ),
          ],
        ),
        const SizedBox(height: 4),
        Row(
          children: [
            for (var i = 0; i < 7; i++)
              Expanded(
                child: AspectRatio(
                  aspectRatio: 1,
                  child: Builder(
                    builder: (c) {
                      final d = monday.add(Duration(days: i));
                      final isToday = d.day == now.day;
                      final selected = i == (now.weekday % 7); // ô kế bên hôm nay làm ví dụ "đang chọn"
                      return AnimatedContainer(
                        duration: const Duration(milliseconds: 250),
                        margin: const EdgeInsets.all(1.5),
                        decoration: BoxDecoration(
                          color: selected ? scheme.primary.withValues(alpha: 0.18) : scheme.surfaceContainerHighest.withValues(alpha: 0.3),
                          borderRadius: BorderRadius.circular(6),
                          border: Border.all(
                            color: selected
                                ? look.selectedBorderColor(scheme)
                                : isToday
                                ? look.todayBorderColor(scheme)
                                : (look.cellBorderColor(scheme) ?? Colors.transparent),
                            width: selected || isToday ? look.borderWidth + 0.6 : look.borderWidth,
                          ),
                        ),
                        alignment: Alignment.center,
                        child: Text(
                          '${d.day}',
                          style: TextStyle(fontWeight: FontWeight.w700, color: look.weekdayColor(d.weekday, scheme) ?? scheme.onSurface),
                        ),
                      );
                    },
                  ),
                ),
              ),
          ],
        ),
      ],
    );

    return FormSection(
      title: 'Giao diện lịch',
      padding: const EdgeInsets.all(14),
      children: [
        preview,
        colorRow('Viền ô ngày', look.cellBorder, (v) => save(look.copyWith(cellBorder: v)), allowNone: true),
        colorRow('Viền ô hôm nay', look.todayBorder, (v) => save(look.copyWith(todayBorder: v)), allowNone: true),
        colorRow('Viền ô đang chọn', look.selectedBorder, (v) => save(look.copyWith(selectedBorder: v)), allowNone: true),
        Padding(
          padding: const EdgeInsets.only(top: 8),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text('Độ dày viền: ${look.borderWidth.toStringAsFixed(1)}', style: const TextStyle(fontWeight: FontWeight.w600)),
              Slider(
                value: look.borderWidth,
                min: 0.5,
                max: 3,
                divisions: 5,
                onChanged: (v) => save(look.copyWith(borderWidth: v)),
              ),
            ],
          ),
        ),
        colorRow('Màu chữ Thứ 7', look.saturdayColor, (v) => save(look.copyWith(saturdayColor: v)), allowNone: true),
        colorRow('Màu chữ Chủ nhật', look.sundayColor, (v) => save(look.copyWith(sundayColor: v)), allowNone: true),
        Padding(
          padding: const EdgeInsets.only(top: 6),
          child: Text('A = theo giao diện · ⦸ = không viền / màu chữ thường', style: TextStyle(fontSize: 12, color: scheme.onSurfaceVariant)),
        ),
      ],
    );
  }
}
