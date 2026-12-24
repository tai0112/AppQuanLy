import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:image_picker/image_picker.dart';
import 'package:uuid/uuid.dart';

import '../core/limit_counter.dart';
import '../data/limits.dart';
import '../core/theme.dart';
import '../core/ui.dart';
import '../data/api.dart';
import '../data/image_prep.dart';
import '../providers.dart';
import 'common.dart';
import 'map/social_places_ui.dart' show GroupPlacesPage;
import 'moderation.dart';
import 'relationship_action.dart';
import 'social.dart';

/// Trang thông tin & quản lý nhóm chat (GC05–GC08, GC10, GC13).
class GroupInfoPage extends ConsumerStatefulWidget {
  const GroupInfoPage({super.key, required this.conversation});
  final Map<String, dynamic> conversation;

  @override
  ConsumerState<GroupInfoPage> createState() => _GroupInfoPageState();
}

class _GroupInfoPageState extends ConsumerState<GroupInfoPage> {
  late Map<String, dynamic> _conv = Map<String, dynamic>.from(widget.conversation);
  bool _busy = false;
  bool _removed = false;

  String get _id => _conv['id'] as String;
  String? get _me => ref.read(sessionProvider).userId;
  int get _myRole => (_conv['myRole'] as num?)?.toInt() ?? 2;
  bool get _isOwner => _myRole == 1;
  bool get _isAdmin => _myRole == 4;
  bool get _canManage => _isOwner || _isAdmin;
  bool get _isMuted => _conv['isMuted'] == true;

  List<Map<String, dynamic>> get _members {
    final gm = _conv['groupMembers'];
    if (gm is List && gm.isNotEmpty) return gm.cast<Map<String, dynamic>>();
    return (_conv['members'] as List? ?? const []).cast<Map<String, dynamic>>();
  }

  @override
  void initState() {
    super.initState();
    _refresh();
  }

  Future<void> _refresh() async {
    try {
      final fresh = await ref.read(apiProvider).get<Map<String, dynamic>>('/conversations/$_id');
      if (mounted) setState(() => _conv = fresh);
    } catch (_) {}
  }

  Future<void> _toggleMute() async {
    if (_busy) return;
    final prev = _isMuted;
    setState(() {
      _busy = true;
      _conv = {..._conv, 'isMuted': !prev};
    });
    try {
      await ref.read(apiProvider).patch('/conversations/$_id/my-notification-settings', {'isMuted': !prev});
      if (mounted) showToast(context, !prev ? 'Đã tắt thông báo nhóm' : 'Đã bật thông báo nhóm');
    } catch (e) {
      if (mounted) {
        setState(() => _conv = {..._conv, 'isMuted': prev});
        showToast(context, e.toString(), error: true);
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _rename() async {
    final ctrl = TextEditingController(text: _conv['name'] as String? ?? '');
    String? err;
    var saving = false;
    final updated = await showDialog<Map<String, dynamic>>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setD) {
          return AlertDialog(
            title: const Text('Đổi tên nhóm'),
            content: TextField(
              controller: ctrl,
              maxLength: 100,
              autofocus: true,
              decoration: InputDecoration(labelText: 'Tên nhóm', errorText: err),
            ),
            actions: [
              TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Huỷ')),
              FilledButton(
                onPressed: saving
                    ? null
                    : () async {
                        final trimmed = ctrl.text.trim();
                        if (trimmed.isEmpty) {
                          setD(() => err = 'Vui lòng nhập tên nhóm');
                          return;
                        }
                        setD(() {
                          saving = true;
                          err = null;
                        });
                        try {
                          final next = await ref.read(apiProvider).patch<Map<String, dynamic>>('/conversations/$_id', {'name': trimmed});
                          if (ctx.mounted) Navigator.pop(ctx, next);
                        } on ApiException catch (e) {
                          if (ctx.mounted) {
                            setD(() {
                              saving = false;
                              err = e.fieldErrors['name'] ?? e.message;
                            });
                          }
                        }
                      },
                child: const Text('Lưu'),
              ),
            ],
          );
        },
      ),
    );
    ctrl.dispose();
    if (updated != null && mounted) {
      setState(() => _conv = updated);
      showToast(context, 'Đã đổi tên nhóm');
    }
  }

  Future<void> _pickAvatar() async {
    if (_busy) return;
    final picked = await ImagePicker().pickImage(source: ImageSource.gallery, maxWidth: 1024, imageQuality: 85);
    if (picked == null || !mounted) return;
    setState(() => _busy = true);
    try {
      final bytes = await picked.readAsBytes();
      final mime = picked.mimeType ?? 'image/jpeg';
      // GIF vượt trần: báo rõ, không gửi (không đổi thành ảnh tĩnh).
      final limit = PublicLimits.current.uploadMaxImageBytes;
      if (sniffImageMime(bytes, fallback: mime) == 'image/gif' && bytes.length > limit) {
        if (mounted) showToast(context, gifTooLargeMessage(limit), error: true);
        return;
      }
      final fid = const Uuid().v4();
      await ref.read(apiProvider).upload(fid, bytes, mime, picked.name);
      final next = await ref.read(apiProvider).patch<Map<String, dynamic>>('/conversations/$_id', {'avatarFileId': fid});
      if (mounted) {
        setState(() => _conv = next);
        showToast(context, 'Đã cập nhật ảnh nhóm');
      }
    } catch (e) {
      if (mounted) showToast(context, e.toString(), error: true);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _addMembers() async {
    final existingIds = _members.map((m) => m['id'] as String).toSet();
    final updated = await showModalBottomSheet<Map<String, dynamic>>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      sheetAnimationStyle: kSheetAnim,
      builder: (_) => _AddGroupMembersSheet(conversationId: _id, existingIds: existingIds),
    );
    if (updated != null && mounted) {
      setState(() => _conv = updated);
      showToast(context, 'Đã thêm thành viên');
    }
  }

  Future<void> _memberMenu(Map<String, dynamic> m) async {
    final uid = m['id'] as String;
    final role = (m['role'] as num?)?.toInt() ?? 2;
    if (uid == _me) return;
    final canAdmin = _canManage && role != 1 && !(_isAdmin && role == 4);

    final action = await showModalBottomSheet<String>(
      context: context,
      showDragHandle: true,
      sheetAnimationStyle: kSheetAnim,
      builder: (c) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            ListTile(
              leading: UserAvatar(m, radius: 18),
              title: Text(m['displayName'] as String? ?? '?', style: const TextStyle(fontWeight: FontWeight.w700)),
              subtitle: Text('@${m['username'] ?? ''}'),
            ),
            if (canAdmin && _isOwner) ...[
              ListTile(
                leading: Icon(role == 4 ? Icons.remove_moderator_rounded : Icons.admin_panel_settings_rounded),
                title: Text(role == 4 ? 'Gỡ quyền Quản trị viên' : 'Cấp quyền Quản trị viên'),
                onTap: () => Navigator.pop(c, role == 4 ? 'demote' : 'promote'),
              ),
              ListTile(
                leading: const Icon(Icons.workspace_premium_rounded, color: AppColors.warning),
                title: const Text('Chuyển quyền Trưởng nhóm'),
                onTap: () => Navigator.pop(c, 'transfer'),
              ),
            ],
            if (canAdmin)
              ListTile(
                leading: const Icon(Icons.person_remove_rounded, color: AppColors.expense),
                title: const Text('Xoá khỏi nhóm', style: TextStyle(color: AppColors.expense, fontWeight: FontWeight.w700)),
                onTap: () => Navigator.pop(c, 'remove'),
              ),
            ListTile(
              leading: const Icon(Icons.flag_rounded, color: AppColors.warning),
              title: const Text('Báo cáo người dùng'),
              onTap: () => Navigator.pop(c, 'report'),
            ),
            ListTile(
              leading: const Icon(Icons.block_rounded, color: AppColors.expense),
              title: const Text('Chặn người dùng', style: TextStyle(color: AppColors.expense)),
              onTap: () => Navigator.pop(c, 'block'),
            ),
            const SizedBox(height: 8),
          ],
        ),
      ),
    );
    if (action == null || !mounted) return;
    if (action == 'report') {
      await reportContent(context, type: ReportTarget.user, id: uid, userName: m['displayName'] as String?);
      return;
    }
    if (action == 'block') {
      await blockUser(context, ref, userId: uid, name: m['displayName'] as String? ?? 'người dùng');
      return;
    }
    final api = ref.read(apiProvider);
    setState(() => _busy = true);
    try {
      Map<String, dynamic>? next;
      switch (action) {
        case 'promote':
          next = await api.patch<Map<String, dynamic>>('/conversations/$_id/members/$uid/role', {'role': 4});
        case 'demote':
          next = await api.patch<Map<String, dynamic>>('/conversations/$_id/members/$uid/role', {'role': 2});
        case 'transfer':
          if (!await confirm(context, 'Chuyển quyền Trưởng nhóm?', message: '${m['displayName']} sẽ trở thành Trưởng nhóm mới.', ok: 'Chuyển quyền')) {
            return;
          }
          next = await api.post<Map<String, dynamic>>('/conversations/$_id/transfer-owner', {'newOwnerUserId': uid});
        case 'remove':
          if (!await confirm(context, 'Xoá ${m['displayName']} khỏi nhóm?', ok: 'Xoá', danger: true)) return;
          next = await api.delete('/conversations/$_id/members/$uid') as Map<String, dynamic>?;
      }
      if (next != null && mounted) setState(() => _conv = next!);
    } catch (e) {
      if (mounted) showToast(context, e.toString(), error: true);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _searchMessages() async {
    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      sheetAnimationStyle: kSheetAnim,
      builder: (_) => _GroupSearchSheet(conversationId: _id),
    );
  }

  Future<void> _openMedia() async {
    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      sheetAnimationStyle: kSheetAnim,
      builder: (_) => _GroupMediaSheet(conversationId: _id),
    );
  }

  Future<void> _leaveGroup() async {
    if (_busy) return;
    if (_isOwner && _members.length > 1) {
      showToast(context, 'Vui lòng chuyển quyền Trưởng nhóm cho thành viên khác trước khi rời nhóm', error: true);
      return;
    }
    if (!await confirm(context, 'Rời nhóm chat?', message: 'Bạn sẽ không còn nhận tin nhắn từ nhóm này.', ok: 'Rời nhóm', danger: true)) return;
    if (!mounted) return;
    setState(() => _busy = true);
    try {
      await ref.read(apiProvider).post('/conversations/$_id/leave');
      _removed = true;
      if (mounted) Navigator.pop(context, {'removed': true});
    } catch (e) {
      if (mounted) showToast(context, e.toString(), error: true);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _disbandGroup() async {
    if (_busy || !_isOwner) return;
    if (!await confirm(
      context,
      'Giải tán nhóm?',
      message: 'Nhóm sẽ bị đóng với tất cả thành viên. Thao tác này không thể hoàn tác.',
      ok: 'Giải tán',
      danger: true,
    )) {
      return;
    }
    if (!mounted) return;
    setState(() => _busy = true);
    try {
      await ref.read(apiProvider).delete('/conversations/$_id');
      _removed = true;
      if (mounted) Navigator.pop(context, {'removed': true});
    } catch (e) {
      if (mounted) showToast(context, e.toString(), error: true);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final title = _conv['name'] as String? ?? 'Nhóm chat';
    final avatarId = _conv['avatarFileId'] as String?;
    final members = _members;

    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, _) {
        if (didPop) return;
        Navigator.pop(context, _removed ? {'removed': true} : _conv);
      },
      child: Scaffold(
        appBar: AppBar(title: const Text('Thông tin nhóm')),
        body: SafeArea(
          child: ListView(
            padding: const EdgeInsets.fromLTRB(16, 12, 16, 32),
            children: [
              Center(
                child: Column(
                  children: [
                    GestureDetector(
                      onTap: _canManage ? _pickAvatar : null,
                      child: Stack(
                        children: [
                          avatarId != null
                              ? ClipOval(child: SizedBox.square(dimension: 84, child: FileImage2(avatarId, radius: 42)))
                              : CircleAvatar(
                                  radius: 42,
                                  backgroundColor: whiteReadable(avatarColor(title)),
                                  child: const Icon(Icons.groups_rounded, color: Colors.white, size: 40),
                                ),
                          if (_canManage)
                            Positioned(
                              right: 0,
                              bottom: 0,
                              child: CircleAvatar(
                                radius: 14,
                                backgroundColor: scheme.primary,
                                child: Icon(Icons.camera_alt_rounded, size: 15, color: scheme.onPrimary),
                              ),
                            ),
                        ],
                      ),
                    ),
                    const SizedBox(height: 12),
                    Row(
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        Flexible(
                          child: Text(
                            title,
                            textAlign: TextAlign.center,
                            style: const TextStyle(fontSize: 20, fontWeight: FontWeight.w800),
                          ),
                        ),
                        if (_canManage)
                          IconButton(
                            tooltip: 'Đổi tên nhóm',
                            onPressed: _rename,
                            icon: const Icon(Icons.edit_rounded, size: 18),
                          ),
                      ],
                    ),
                    Text('${members.length} thành viên', style: TextStyle(color: scheme.onSurfaceVariant, fontSize: 13)),
                  ],
                ),
              ),
              const SizedBox(height: 16),
              Wrap(
                alignment: WrapAlignment.center,
                spacing: 12,
                runSpacing: 8,
                children: [
                  if (_canManage)
                    _ShortcutBtn(icon: Icons.person_add_rounded, label: 'Thêm người', onTap: _addMembers),
                  _ShortcutBtn(
                    icon: _isMuted ? Icons.notifications_off_rounded : Icons.notifications_active_rounded,
                    label: _isMuted ? 'Đang tắt' : 'Thông báo',
                    active: _isMuted,
                    onTap: _toggleMute,
                  ),
                  _ShortcutBtn(
                    icon: Icons.search_rounded,
                    label: 'Tìm tin',
                    onTap: _searchMessages,
                  ),
                  _ShortcutBtn(
                    icon: Icons.photo_library_rounded,
                    label: 'Kho ảnh',
                    onTap: _openMedia,
                  ),
                  _ShortcutBtn(
                    icon: Icons.bookmarks_rounded,
                    label: 'Địa điểm',
                    onTap: () => Navigator.of(context).push(MaterialPageRoute(builder: (_) => GroupPlacesPage(conversation: _conv))),
                  ),
                ],
              ),
              const SizedBox(height: 20),
              Text('Thành viên (${members.length})', style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 14)),
              const SizedBox(height: 8),
              AppCard(
                padding: const EdgeInsets.symmetric(vertical: 4),
                child: Column(
                  children: [
                    for (final (i, m) in members.indexed) ...[
                      if (i > 0) Divider(height: 1, indent: 64, endIndent: 12, color: scheme.outlineVariant.withValues(alpha: 0.35)),
                      ListTile(
                        leading: UserAvatar(m, radius: 20),
                        title: Wrap(
                          spacing: 6,
                          runSpacing: 4,
                          crossAxisAlignment: WrapCrossAlignment.center,
                          children: [
                            Text(
                              '${m['displayName'] ?? '?'}${m['id'] == _me ? ' (Bạn)' : ''}',
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(fontWeight: FontWeight.w600),
                            ),
                            if ((m['role'] as num?)?.toInt() == 1) _RolePill('Trưởng nhóm', scheme.primary),
                            if ((m['role'] as num?)?.toInt() == 4) _RolePill('Quản trị viên', AppColors.warning),
                          ],
                        ),
                        subtitle: Text('@${m['username'] ?? ''}'),
                        trailing: _canManage && m['id'] != _me && (m['role'] as num?)?.toInt() != 1 && !(_isAdmin && (m['role'] as num?)?.toInt() == 4)
                            ? const Icon(Icons.more_horiz_rounded)
                            : null,
                        onTap: () => _memberMenu(m),
                      ),
                    ],
                  ],
                ),
              ),
              const SizedBox(height: 20),
              AppCard(
                padding: EdgeInsets.zero,
                child: Column(
                  children: [
                    ListTile(
                      leading: const Icon(Icons.exit_to_app_rounded, color: AppColors.expense),
                      title: const Text('Rời nhóm', style: TextStyle(color: AppColors.expense, fontWeight: FontWeight.w700)),
                      onTap: _leaveGroup,
                    ),
                    if (_isOwner) ...[
                      Divider(height: 1, color: scheme.outlineVariant.withValues(alpha: 0.35)),
                      ListTile(
                        leading: const Icon(Icons.delete_forever_rounded, color: AppColors.expense),
                        title: const Text('Giải tán nhóm', style: TextStyle(color: AppColors.expense, fontWeight: FontWeight.w700)),
                        onTap: _disbandGroup,
                      ),
                    ],
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _ShortcutBtn extends StatelessWidget {
  const _ShortcutBtn({required this.icon, required this.label, required this.onTap, this.active = false});
  final IconData icon;
  final String label;
  final VoidCallback onTap;
  final bool active;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return InkWell(
      borderRadius: BorderRadius.circular(14),
      onTap: onTap,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
        decoration: BoxDecoration(
          color: active ? scheme.primaryContainer : scheme.surfaceContainerHigh,
          borderRadius: BorderRadius.circular(14),
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(icon, size: 20, color: active ? scheme.primary : scheme.onSurface),
            const SizedBox(height: 4),
            Text(label, style: TextStyle(fontSize: 12, fontWeight: FontWeight.w600, color: active ? scheme.primary : scheme.onSurface)),
          ],
        ),
      ),
    );
  }
}

class _RolePill extends StatelessWidget {
  const _RolePill(this.label, this.color);
  final String label;
  final Color color;

  @override
  Widget build(BuildContext context) => Container(
        padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
        decoration: BoxDecoration(color: color.withValues(alpha: 0.14), borderRadius: BorderRadius.circular(6)),
        child: Text(label, style: TextStyle(fontSize: 10.5, fontWeight: FontWeight.w700, color: color)),
      );
}

class _AddGroupMembersSheet extends ConsumerStatefulWidget {
  const _AddGroupMembersSheet({required this.conversationId, required this.existingIds});
  final String conversationId;
  final Set<String> existingIds;

  @override
  ConsumerState<_AddGroupMembersSheet> createState() => _AddGroupMembersSheetState();
}

class _AddGroupMembersSheetState extends ConsumerState<_AddGroupMembersSheet> {
  final _searchCtrl = TextEditingController();
  final Set<String> _selected = {};
  List<Map<String, dynamic>>? _candidates;
  String? _error;
  bool _loading = true;
  bool _submitting = false;

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    _searchCtrl.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    try {
      final friends = await ref.read(friendsProvider).ensureFriends();
      if (!mounted) return;
      setState(() {
        _candidates = friends.where((f) => !widget.existingIds.contains(f['id'])).toList();
        _loading = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _error = e.toString();
        _loading = false;
      });
    }
  }

  Future<void> _submit() async {
    if (_submitting || _selected.isEmpty) return;
    setState(() {
      _submitting = true;
      _error = null;
    });
    try {
      final conv = await ref.read(apiProvider).post<Map<String, dynamic>>(
        '/conversations/${widget.conversationId}/members',
        {'memberIds': _selected.toList()},
      );
      if (mounted) Navigator.pop(context, conv);
    } on ApiException catch (e) {
      if (mounted) {
        setState(() {
          _submitting = false;
          _error = e.message;
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final all = _candidates ?? const <Map<String, dynamic>>[];
    final q = _searchCtrl.text.trim().toLowerCase();
    final filtered = q.isEmpty
        ? all
        : all.where((f) {
            final dn = (f['displayName'] as String? ?? '').toLowerCase();
            final un = (f['username'] as String? ?? '').toLowerCase();
            return dn.contains(q) || un.contains(q);
          }).toList();

    return FormSheetBody(
      padding: FormTokens.sheetPadding,
      action: FormSaveButton(
        label: _submitting ? 'Đang thêm...' : 'Thêm (${_selected.length})',
        onPressed: _submitting || _selected.isEmpty ? null : _submit,
      ),
      children: [
        FormSheetHeader(title: 'Thêm thành viên', icon: Icons.person_add_rounded, onClose: _submitting ? null : () => Navigator.pop(context)),
        if (_error != null)
          Padding(
            padding: const EdgeInsets.only(bottom: 8),
            child: Text(_error!, style: TextStyle(color: scheme.error, fontSize: 12.5, fontWeight: FontWeight.w600)),
          ),
        TextField(
          controller: _searchCtrl,
          onChanged: (_) => setState(() {}),
          decoration: const InputDecoration(isDense: true, hintText: 'Tìm bạn bè…', prefixIcon: Icon(Icons.search_rounded, size: 18)),
        ),
        const SizedBox(height: 8),
        ConstrainedBox(
          constraints: const BoxConstraints(maxHeight: 280),
          child: _loading
              ? const Center(child: Padding(padding: EdgeInsets.all(24), child: CircularProgressIndicator()))
              : filtered.isEmpty
                  ? Center(
                      child: Padding(
                        padding: const EdgeInsets.all(16),
                        child: Text(
                          all.isEmpty ? 'Tất cả bạn bè đều đã ở trong nhóm' : 'Không tìm thấy bạn bè phù hợp',
                          style: TextStyle(color: scheme.onSurfaceVariant),
                        ),
                      ),
                    )
                  : ListView.builder(
                      shrinkWrap: true,
                      itemCount: filtered.length,
                      itemBuilder: (_, i) {
                        final f = filtered[i];
                        final id = f['id'] as String;
                        return CheckboxListTile(
                          secondary: UserAvatar(f, radius: 18),
                          value: _selected.contains(id),
                          onChanged: _submitting
                              ? null
                              : (v) => setState(() => v == true ? _selected.add(id) : _selected.remove(id)),
                          title: Text(f['displayName'] as String? ?? '?'),
                          subtitle: Text('@${f['username'] ?? ''}'),
                        );
                      },
                    ),
        ),
      ],
    );
  }
}

class _GroupSearchSheet extends ConsumerStatefulWidget {
  const _GroupSearchSheet({required this.conversationId});
  final String conversationId;

  @override
  ConsumerState<_GroupSearchSheet> createState() => _GroupSearchSheetState();
}

class _GroupSearchSheetState extends ConsumerState<_GroupSearchSheet> {
  final _ctrl = TextEditingController();
  List<Map<String, dynamic>> _results = [];
  bool _loading = false;

  @override
  void dispose() {
    _ctrl.dispose();
    super.dispose();
  }

  Future<void> _search() async {
    final q = _ctrl.text.trim();
    if (q.isEmpty) {
      setState(() => _results = []);
      return;
    }
    final n = graphemeLength(q);
    if (n > PublicLimits.current.searchMaxChars) {
      showToast(context, overLimitMessage('Từ khoá', n, PublicLimits.current.searchMaxChars), error: true);
      return;
    }
    setState(() => _loading = true);
    try {
      final res = await ref.read(apiProvider).get<Map<String, dynamic>>(
        '/conversations/${widget.conversationId}/messages/search',
        query: {'q': q, 'limit': 30},
      );
      if (!mounted) return;
      setState(() {
        _results = (res['items'] as List? ?? const []).cast<Map<String, dynamic>>();
        _loading = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() => _loading = false);
      if (e is ApiException) showToast(context, e.offline ? 'Đang offline — chưa tìm được' : e.message, error: true);
    }
  }

  @override
  Widget build(BuildContext context) {
    return FormSheetBody(
      padding: FormTokens.sheetPadding,
      children: [
        FormSheetHeader(title: 'Tìm tin nhắn trong nhóm', icon: Icons.search_rounded, onClose: () => Navigator.pop(context)),
        TextField(
          controller: _ctrl,
          autofocus: true,
          textInputAction: TextInputAction.search,
          onSubmitted: (_) => _search(),
          decoration: InputDecoration(
            hintText: 'Nhập từ khoá cần tìm…',
            suffixIcon: IconButton(icon: const Icon(Icons.search_rounded), onPressed: _search),
          ),
        ),
        LimitCounter(controller: _ctrl, maxOf: (l) => l.searchMaxChars, showFrom: 1, padding: const EdgeInsets.only(top: 4, right: 4)),
        const SizedBox(height: 12),
        ConstrainedBox(
          constraints: const BoxConstraints(maxHeight: 320),
          child: _loading
              ? const Center(child: Padding(padding: EdgeInsets.all(24), child: CircularProgressIndicator()))
              : _results.isEmpty
                  ? const Center(child: Padding(padding: EdgeInsets.all(16), child: Text('Không có kết quả')))
                  : ListView.separated(
                      shrinkWrap: true,
                      itemCount: _results.length,
                      separatorBuilder: (_, _) => const Divider(height: 1),
                      itemBuilder: (_, i) {
                        final m = _results[i];
                        return ListTile(
                          title: Text(m['content'] as String? ?? '', maxLines: 2, overflow: TextOverflow.ellipsis),
                          subtitle: Text((m['serverReceivedAt'] as String? ?? '').split('T').first),
                        );
                      },
                    ),
        ),
      ],
    );
  }
}

class _GroupMediaSheet extends ConsumerStatefulWidget {
  const _GroupMediaSheet({required this.conversationId});
  final String conversationId;

  @override
  ConsumerState<_GroupMediaSheet> createState() => _GroupMediaSheetState();
}

class _GroupMediaSheetState extends ConsumerState<_GroupMediaSheet> {
  List<String> _fileIds = [];
  bool _loading = true;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    try {
      final res = await ref.read(apiProvider).get<Map<String, dynamic>>(
        '/conversations/${widget.conversationId}/media',
        query: {'limit': 30},
      );
      if (!mounted) return;
      final items = (res['items'] as List? ?? const []).cast<Map<String, dynamic>>();
      setState(() {
        _fileIds = items.map((m) => m['content'] as String? ?? '').where((id) => id.isNotEmpty).toList();
        _loading = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() => _loading = false);
      if (e is ApiException) showToast(context, e.offline ? 'Đang offline — chưa tìm được' : e.message, error: true);
    }
  }

  @override
  Widget build(BuildContext context) {
    return FormSheetBody(
      padding: FormTokens.sheetPadding,
      children: [
        FormSheetHeader(title: 'Kho ảnh nhóm', icon: Icons.photo_library_rounded, onClose: () => Navigator.pop(context)),
        ConstrainedBox(
          constraints: const BoxConstraints(maxHeight: 360),
          child: _loading
              ? const Center(child: Padding(padding: EdgeInsets.all(24), child: CircularProgressIndicator()))
              : _fileIds.isEmpty
                  ? const Center(child: Padding(padding: EdgeInsets.all(16), child: Text('Chưa có ảnh nào trong nhóm')))
                  : GridView.builder(
                      shrinkWrap: true,
                      gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(crossAxisCount: 3, crossAxisSpacing: 6, mainAxisSpacing: 6),
                      itemCount: _fileIds.length,
                      itemBuilder: (_, i) => GestureDetector(
                        onTap: () => openGallery(context, _fileIds, i),
                        child: ClipRRect(
                          borderRadius: BorderRadius.circular(8),
                          child: FileImage2(_fileIds[i], fit: BoxFit.cover, radius: 8),
                        ),
                      ),
                    ),
        ),
      ],
    );
  }
}