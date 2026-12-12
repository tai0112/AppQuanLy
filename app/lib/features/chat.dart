import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../core/format.dart';
import '../core/theme.dart';
import '../core/ui.dart';
import '../data/api.dart';
import '../data/local_store.dart';
import '../providers.dart';
import 'post_streak_badge.dart';
import 'relationship_action.dart';
import 'social.dart';
import 'chat_room.dart';

export 'chat_room.dart' show ChatRoomPage, messagePreview;

/// Danh sách cuộc trò chuyện (cập nhật realtime qua SignalR).
class ChatListPage extends ConsumerStatefulWidget {
  const ChatListPage({super.key});

  @override
  ConsumerState<ChatListPage> createState() => _ChatListPageState();
}

class _ChatListPageState extends ConsumerState<ChatListPage> {
  List<Map<String, dynamic>>? items;
  StreamSubscription? _sub;
  Timer? _rtDebounce;
  bool _loadingConvs = false;
  bool _dirtyConvs = false;

  @override
  void initState() {
    super.initState();
    _load();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _loadFriends();
    });
    _sub = ref.read(realtimeProvider).events.listen((e) {
      if (const {
        'MessageReceived',
        'ConversationCreated',
        'ConversationUpdated',
        'ConversationMembersChanged',
        'ConversationRemoved',
        'MessageRead',
        'MessageUpdated',
        'MessageHidden',
      }.contains(e.method)) {
        _rtDebounce?.cancel();
        _rtDebounce = Timer(const Duration(milliseconds: 300), _load);
      }
    });
  }

  @override
  void dispose() {
    _rtDebounce?.cancel();
    _sub?.cancel();
    super.dispose();
  }

  Future<void> _load() async {
    if (!ref.read(sessionProvider).isLoggedIn) return;
    if (_loadingConvs) {
      _dirtyConvs = true;
      return;
    }
    _loadingConvs = true;
    try {
      final r = await ref.read(apiProvider).get<List<dynamic>>('/conversations');
      final list = r.cast<Map<String, dynamic>>();
      saveConversationCache(ref.read(storeProvider), ref.read(sessionProvider).userId, list);
      if (mounted) {
        setState(() => items = list);
        _wantBadges(list);
      }
    } catch (_) {
      if (mounted) setState(() => items ??= []);
    } finally {
      _loadingConvs = false;
      if (_dirtyConvs && mounted) {
        _dirtyConvs = false;
        unawaited(_load());
      }
    }
  }

  /// Huy hiệu chuỗi của người còn lại trong các phòng RIÊNG (bỏ nhóm, phòng thiếu đối phương) — một lô.
  void _wantBadges(List<Map<String, dynamic>> list) {
    final me = ref.read(sessionProvider).userId;
    wantStreakBadges(ref, [
      for (final c in list)
        if (c['type'] != 2) ((c['members'] as List?) ?? const []).cast<Map>().where((m) => m['id'] != me).firstOrNull?['id'] as String?,
    ]);
  }

  Future<void> _newGroup() async {
    final conv = await showModalBottomSheet<Map<String, dynamic>>(
      sheetAnimationStyle: kSheetAnim,
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      builder: (_) => const _CreateGroupSheet(),
    );
    if (conv == null || !mounted) return;
    final list = [conv, ...(items ?? const []).where((x) => x['id'] != conv['id'])];
    saveConversationCache(ref.read(storeProvider), ref.read(sessionProvider).userId, list);
    setState(() => items = list);
    await context.push('/chat/room', extra: conv);
  }

  String filter = '';
  List<Map<String, dynamic>> friends = [];

  Future<void> _loadFriends() async {
    final list = await ref.read(friendsProvider).ensureFriends();
    if (mounted) setState(() => friends = list);
  }

  Future<void> _openDirect(Map<String, dynamic> user) async {
    await openDirectChat(context, ref, user);
    if (mounted) _load();
  }

  /// Bảng chọn người để nhắn tin mới (hoặc tạo nhóm).
  Future<void> _newMessage() async {
    if (friends.isEmpty) await _loadFriends();
    if (!mounted) return;
    final scheme = Theme.of(context).colorScheme;
    await showModalBottomSheet(
      context: context,
      showDragHandle: true,
      isScrollControlled: true,
      builder: (ctx) => DraggableScrollableSheet(
        expand: false,
        initialChildSize: 0.6,
        maxChildSize: 0.92,
        builder: (ctx, sc) => ListView(
          controller: sc,
          padding: const EdgeInsets.fromLTRB(16, 0, 16, 24),
          children: [
            const Text('Tin nhắn mới', style: TextStyle(fontSize: 18, fontWeight: FontWeight.w800)),
            const SizedBox(height: 12),
            AppCard(
              padding: const EdgeInsets.all(12),
              onTap: () {
                Navigator.pop(ctx);
                _newGroup();
              },
              child: Row(
                children: [
                  Container(
                    width: 44,
                    height: 44,
                    decoration: BoxDecoration(color: scheme.primary.withValues(alpha: 0.15), shape: BoxShape.circle),
                    child: Icon(Icons.group_add_rounded, color: scheme.primary),
                  ),
                  const SizedBox(width: 12),
                  const Expanded(
                    child: Text('Tạo nhóm chat', style: TextStyle(fontWeight: FontWeight.w700)),
                  ),
                  const Icon(Icons.chevron_right_rounded),
                ],
              ),
            ),
            const SectionTitle('Bạn bè'),
            if (friends.isEmpty)
              Padding(
                padding: const EdgeInsets.all(16),
                child: Center(
                  child: TextButton(
                    onPressed: () {
                      Navigator.pop(ctx);
                      context.push('/friends');
                    },
                    child: const Text('Chưa có bạn bè — tìm bạn'),
                  ),
                ),
              ),
            for (final (i, f) in friends.indexed)
              ListTile(
                contentPadding: const EdgeInsets.symmetric(horizontal: 4),
                leading: UserAvatar(f, radius: 22),
                title: Text(f['displayName'] as String, style: const TextStyle(fontWeight: FontWeight.w600)),
                subtitle: Text('@${f['username']}'),
                onTap: () {
                  Navigator.pop(ctx);
                  _openDirect(f);
                },
              ).stagger(i),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final session = ref.watch(sessionProvider);
    if (!session.isLoggedIn) {
      return Scaffold(
        appBar: AppBar(title: const Text('Tin nhắn')),
        body: loginRequired(context),
      );
    }
    final rt = ref.watch(realtimeProvider);
    final me = session.userId;
    final online = friends.where((f) => f['isOnline'] == true || rt.online.contains(f['id'])).toList();
    final key = Fmt.fold(filter);
    final list = [
      for (final c in items ?? const <Map<String, dynamic>>[])
        if (key.isEmpty || Fmt.fold(_title(c, me)).contains(key)) c,
    ];
    return Scaffold(
      appBar: AppBar(
        title: const Text('Tin nhắn'),
        actions: [
          IconButton(tooltip: 'Bạn bè', onPressed: () => context.push('/friends'), icon: const Icon(Icons.people_alt_rounded)),
          const SizedBox(width: 4),
        ],
      ),
      floatingActionButton: FloatingActionButton.extended(
        heroTag: 'new-msg',
        onPressed: _newMessage,
        icon: const Icon(Icons.edit_rounded),
        label: const Text('Tin nhắn mới'),
      ),
      body: items == null
          ? const SkeletonList()
          : RefreshIndicator(
              onRefresh: () async {
                ref.read(postStreakBadgesProvider).refreshVisible();
                await Future.wait([_load(), _loadFriends()]);
              },
              child: ListView(
                padding: const EdgeInsets.fromLTRB(16, 4, 16, 100),
                children: [
                  PillSearchField(hint: 'Tìm cuộc trò chuyện', onChanged: (v) => setState(() => filter = v)),
                  if (online.isNotEmpty && filter.isEmpty) ...[
                    const SizedBox(height: 14),
                    Text(
                      'Đang hoạt động (${online.length})',
                      style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700, color: Theme.of(context).colorScheme.onSurfaceVariant),
                    ),
                    const SizedBox(height: 8),
                    SizedBox(
                      height: 84,
                      child: ListView(
                        scrollDirection: Axis.horizontal,
                        children: [
                          for (final (i, f) in online.indexed)
                            Padding(
                              padding: const EdgeInsets.only(right: 14),
                              child: Pressable(
                                onTap: () => _openDirect(f),
                                child: SizedBox(
                                  width: 62,
                                  child: Column(
                                    children: [
                                      UserAvatar(f, radius: 25, ring: true),
                                      const SizedBox(height: 5),
                                      Text(
                                        (f['displayName'] as String).split(' ').first,
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                        style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w600),
                                      ),
                                    ],
                                  ),
                                ),
                              ),
                            ).stagger(i),
                        ],
                      ),
                    ),
                  ],
                  const SizedBox(height: 12),
                  if (list.isNotEmpty)
                    Padding(
                      padding: const EdgeInsets.only(bottom: 8, left: 2),
                      child: Text(
                        'Cuộc trò chuyện (${list.length})',
                        style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700, color: Theme.of(context).colorScheme.onSurfaceVariant),
                      ),
                    ),
                  if (list.isEmpty)
                    EmptyState(
                      icon: Icons.forum_rounded,
                      title: filter.isEmpty ? 'Chưa có cuộc trò chuyện' : 'Không tìm thấy',
                      subtitle: filter.isEmpty ? 'Bấm "Tin nhắn mới" để bắt đầu' : null,
                    ),
                  for (final (i, c) in list.indexed) _tile(c).stagger(i),
                ],
              ),
            ),
    );
  }

  String _title(Map<String, dynamic> c, String? me) {
    final others = (c['members'] as List).cast<Map<String, dynamic>>().where((m) => m['id'] != me);
    return c['type'] == 2 ? (c['name'] as String? ?? 'Nhóm') : (others.firstOrNull?['displayName'] as String? ?? '');
  }

  Widget _tile(Map<String, dynamic> c) {
    final me = ref.read(sessionProvider).userId;
    final rt = ref.read(realtimeProvider);
    final scheme = Theme.of(context).colorScheme;
    final members = (c['members'] as List).cast<Map<String, dynamic>>();
    final others = members.where((m) => m['id'] != me).toList();
    final isGroup = c['type'] == 2;
    final other = others.firstOrNull;
    final isOnline = !isGroup && other != null && (other['isOnline'] == true || rt.online.contains(other['id']));
    final title = _title(c, me);
    final last = c['lastMessage'] as Map<String, dynamic>?;
    final unread = c['unreadCount'] as int? ?? 0;
    final preview = last == null ? 'Bắt đầu trò chuyện 👋' : '${last['senderId'] == me ? 'Bạn: ' : ''}${messagePreview(last)}';
    return Padding(
      padding: const EdgeInsets.only(bottom: 10),
      child: Pressable(
        scale: 0.98,
        onTap: () async {
          await context.push('/chat/room', extra: c);
          _load();
        },
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 250),
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
          decoration: BoxDecoration(
            color: unread > 0 ? scheme.primaryContainer.withValues(alpha: 0.3) : scheme.surfaceContainerLow,
            borderRadius: BorderRadius.circular(18),
            border: Border.all(color: unread > 0 ? scheme.primary.withValues(alpha: 0.3) : scheme.outlineVariant.withValues(alpha: 0.28)),
            boxShadow: [BoxShadow(color: Colors.black.withValues(alpha: 0.025), blurRadius: 8, offset: const Offset(0, 2))],
          ),
          child: Row(
            children: [
              Stack(
                children: [
                  isGroup
                      ? Container(
                          width: 52,
                          height: 52,
                          decoration: BoxDecoration(
                            shape: BoxShape.circle,
                            gradient: LinearGradient(
                              colors: [whiteReadable(avatarColor(title)), Color.lerp(whiteReadable(avatarColor(title)), Colors.black, 0.35)!],
                            ),
                          ),
                          child: const Icon(Icons.groups_rounded, color: Colors.white),
                        )
                      : UserAvatar(other ?? {'displayName': '?'}, radius: 26),
                  if (isOnline)
                    Positioned(
                      right: 1,
                      bottom: 1,
                      child: Container(
                        width: 13,
                        height: 13,
                        decoration: BoxDecoration(
                          color: const Color(0xFF22C55E),
                          shape: BoxShape.circle,
                          border: Border.all(color: scheme.surface, width: 2),
                        ),
                      ),
                    ),
                ],
              ),
              const SizedBox(width: 14),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Expanded(
                          child: Row(
                            children: [
                              Flexible(
                                // Chat riêng: tên + huy hiệu chuỗi của đối phương (nhóm không có huy hiệu)
                                child: StreakName(
                                  userId: isGroup ? null : other?['id'] as String?,
                                  name: title,
                                  style: TextStyle(fontSize: 15.5, fontWeight: unread > 0 ? FontWeight.w800 : FontWeight.w700),
                                ),
                              ),
                              if (!isGroup && others.isNotEmpty && others.first['id'] == myPartnerId(ref))
                                const Padding(
                                  padding: EdgeInsets.only(left: 5),
                                  child: Icon(Icons.favorite_rounded, size: 14, color: AppColors.love),
                                ),
                            ],
                          ),
                        ),
                        if (c['lastMessageAt'] != null) ...[
                          const SizedBox(width: 8),
                          Text(
                            _when(DateTime.parse(c['lastMessageAt'] as String).toLocal()),
                            style: TextStyle(
                              fontSize: 11.5,
                              color: unread > 0 ? scheme.primary : scheme.onSurfaceVariant,
                              fontWeight: unread > 0 ? FontWeight.w700 : FontWeight.w500,
                            ),
                          ),
                        ],
                      ],
                    ),
                    const SizedBox(height: 4),
                    Row(
                      children: [
                        Expanded(
                          child: Text(
                            preview,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              fontSize: 13.5,
                              color: unread > 0 ? scheme.onSurface : scheme.onSurfaceVariant,
                              fontWeight: unread > 0 ? FontWeight.w600 : FontWeight.w400,
                            ),
                          ),
                        ),
                        AnimatedScale(
                          scale: unread > 0 ? 1 : 0,
                          duration: const Duration(milliseconds: 250),
                          curve: Curves.easeOutBack,
                          child: Container(
                            margin: const EdgeInsets.only(left: 8),
                            padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
                            decoration: BoxDecoration(color: scheme.primary, borderRadius: BorderRadius.circular(16)),
                            child: Text(
                              '${unread > 99 ? '99+' : unread}',
                              style: TextStyle(fontSize: 11, fontWeight: FontWeight.w800, color: scheme.onPrimary),
                            ),
                          ),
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
}

/// Giờ ngắn gọn kiểu ứng dụng chat: 14:05 · Hôm qua · T3 · 12/11.
String _when(DateTime d) {
  final now = DateTime.now();
  final days = dateOnly(now).difference(dateOnly(d)).inDays;
  if (days == 0) return Fmt.time(d);
  if (days == 1) return 'Hôm qua';
  if (days < 7) return Fmt.weekdaysShort[d.weekday - 1];
  return Fmt.dateShort(d);
}

// ───────────────────────── Mở phòng theo mã (từ thông báo) ─────────────────────────

String _convCacheKey(String uid) => 'chat.conversations.$uid';

/// Lưu danh sách phòng (chỉ thông tin cần để mở phòng — không lưu nội dung tin) theo ĐÚNG tài khoản.
void saveConversationCache(LocalStore store, String? uid, List<Map<String, dynamic>> list) {
  if (uid == null) return;
  final slim = [
    for (final c in list.take(200))
      {
        'id': c['id'],
        'type': c['type'],
        'name': c['name'],
        'members': [
          for (final m in (c['members'] as List? ?? const []))
            if (m is Map) {'id': m['id'], 'displayName': m['displayName'], 'avatarFileId': m['avatarFileId'], 'lastSeenAt': m['lastSeenAt']},
        ],
      },
  ];
  store.setMeta(_convCacheKey(uid), jsonEncode(slim));
}

Map<String, dynamic>? cachedConversation(LocalStore store, String? uid, String id) {
  if (uid == null) return null;
  try {
    final raw = store.meta(_convCacheKey(uid));
    if (raw == null) return null;
    for (final c in jsonDecode(raw) as List) {
      if (c is Map && c['id'] == id) return c.cast<String, dynamic>();
    }
  } catch (_) {
    store.setMeta(_convCacheKey(uid), null); // bản lưu hỏng → bỏ
  }
  return null;
}

/// Mở phòng chat chỉ từ mã phòng: tải từ máy chủ (danh sách phòng chỉ gồm phòng mình là thành viên) → kiểm tra quyền;
/// mất mạng → dùng bản lưu của đúng tài khoản; không có / không còn quyền → báo, không lộ nội dung.
class ChatRoomResolver extends ConsumerStatefulWidget {
  const ChatRoomResolver({super.key, required this.id, this.messageId});
  final String id;
  final String? messageId;

  @override
  ConsumerState<ChatRoomResolver> createState() => _ChatRoomResolverState();
}

enum _Resolve { loading, ok, gone, offline }

class _ChatRoomResolverState extends ConsumerState<ChatRoomResolver> {
  _Resolve state = _Resolve.loading;
  Map<String, dynamic>? conv;
  bool fromCache = false;

  @override
  void initState() {
    super.initState();
    _resolve();
  }

  Future<void> _resolve() async {
    setState(() => state = _Resolve.loading);
    final session = ref.read(sessionProvider);
    final store = ref.read(storeProvider);
    final uid = session.userId;
    if (!session.isLoggedIn || widget.id.isEmpty) {
      setState(() => state = _Resolve.gone);
      return;
    }
    try {
      final list = (await ref.read(apiProvider).get<List<dynamic>>('/conversations')).cast<Map<String, dynamic>>();
      if (!mounted || ref.read(sessionProvider).userId != uid) return; // đã đổi tài khoản giữa chừng
      saveConversationCache(store, uid, list);
      final c = list.where((x) => x['id'] == widget.id).firstOrNull;
      setState(() {
        conv = c;
        fromCache = false;
        state = c == null ? _Resolve.gone : _Resolve.ok;
      });
    } on ApiException catch (e) {
      if (!mounted) return;
      final cached = e.offline ? cachedConversation(store, uid, widget.id) : null;
      setState(() {
        conv = cached;
        fromCache = cached != null;
        state = cached != null ? _Resolve.ok : (e.offline ? _Resolve.offline : _Resolve.gone);
      });
    } catch (_) {
      if (mounted) setState(() => state = _Resolve.gone);
    }
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    if (state == _Resolve.ok && conv != null) {
      return ChatRoomPage(conversation: conv!, highlightMessageId: widget.messageId, offline: fromCache);
    }
    Widget body;
    if (state == _Resolve.loading) {
      body = const Center(child: CircularProgressIndicator());
    } else {
      final gone = state == _Resolve.gone;
      body = Center(
        child: Padding(
          padding: const EdgeInsets.all(32),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(gone ? Icons.lock_outline_rounded : Icons.cloud_off_rounded, size: 48, color: scheme.onSurfaceVariant),
              const SizedBox(height: 12),
              Text(
                gone ? 'Bạn không còn truy cập cuộc trò chuyện này' : 'Chưa tải được cuộc trò chuyện',
                textAlign: TextAlign.center,
                style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 16),
              ),
              const SizedBox(height: 6),
              Text(
                gone ? 'Cuộc trò chuyện có thể đã bị xoá hoặc bạn đã rời nhóm.' : 'Kiểm tra kết nối rồi thử lại.',
                textAlign: TextAlign.center,
                style: TextStyle(color: scheme.onSurfaceVariant),
              ),
              const SizedBox(height: 16),
              Wrap(
                spacing: 8,
                alignment: WrapAlignment.center,
                children: [
                  if (!gone) FilledButton.icon(onPressed: _resolve, icon: const Icon(Icons.refresh_rounded), label: const Text('Thử lại')),
                  OutlinedButton(onPressed: () => context.pushReplacement('/chat'), child: const Text('Danh sách trò chuyện')),
                ],
              ),
            ],
          ),
        ),
      );
    }
    return Scaffold(
      appBar: AppBar(title: const Text('Trò chuyện')),
      body: body,
    );
  }
}

/// Sheet tạo nhóm chat (GC01–GC04): tên không bắt buộc, tự động là Trưởng nhóm, lọc bạn bè tại chỗ, giữ form khi lỗi.
class _CreateGroupSheet extends ConsumerStatefulWidget {
  const _CreateGroupSheet();

  @override
  ConsumerState<_CreateGroupSheet> createState() => _CreateGroupSheetState();
}

class _CreateGroupSheetState extends ConsumerState<_CreateGroupSheet> {
  static const int _maxNameLen = 100;
  final _nameCtrl = TextEditingController();
  final _searchCtrl = TextEditingController();
  final Set<String> _selected = {};
  List<Map<String, dynamic>>? _friends;
  String? _loadError;
  String? _nameError;
  String? _membersError;
  String? _submitError;
  bool _loading = true;
  bool _submitting = false;

  @override
  void initState() {
    super.initState();
    _loadFriends();
  }

  @override
  void dispose() {
    _nameCtrl.dispose();
    _searchCtrl.dispose();
    super.dispose();
  }

  Future<void> _loadFriends() async {
    setState(() {
      _loading = true;
      _loadError = null;
    });
    try {
      final me = ref.read(sessionProvider).userId;
      final list = await ref.read(friendsProvider).ensureFriends();
      if (!mounted) return;
      setState(() {
        _friends = list.where((f) => f['id'] != me).toList();
        _loading = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _loadError = e.toString();
        _loading = false;
      });
    }
  }

  Future<void> _submit() async {
    if (_submitting) return;
    final trimmed = _nameCtrl.text.trim();
    String? nextNameErr;
    String? nextMembersErr;
    if (trimmed.length > _maxNameLen) nextNameErr = 'Tên nhóm tối đa $_maxNameLen ký tự';
    if (_selected.isEmpty) nextMembersErr = 'Chọn thêm bạn bè để tạo nhóm';
    if (nextNameErr != null || nextMembersErr != null) {
      setState(() {
        _nameError = nextNameErr;
        _membersError = nextMembersErr;
        _submitError = null;
      });
      return;
    }

    setState(() {
      _submitting = true;
      _nameError = null;
      _membersError = null;
      _submitError = null;
    });
    final ownerAtStart = ref.read(sessionProvider).userId;
    try {
      final conv = await ref.read(apiProvider).post<Map<String, dynamic>>(
        '/conversations/group',
        {'name': trimmed.isEmpty ? null : trimmed, 'memberIds': _selected.toList()},
      );
      if (!mounted || ref.read(sessionProvider).userId != ownerAtStart) return;
      Navigator.pop(context, conv);
    } on ApiException catch (e) {
      if (!mounted) return;
      setState(() {
        _submitting = false;
        _nameError = e.fieldErrors['name'];
        _membersError = e.fieldErrors['memberIds'];
        _submitError = (_nameError == null && _membersError == null) ? e.message : null;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _submitting = false;
        _submitError = e.toString();
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final all = _friends ?? const <Map<String, dynamic>>[];
    final q = _searchCtrl.text.trim().toLowerCase();
    final filtered = q.isEmpty
        ? all
        : all.where((f) {
            final dn = (f['displayName'] as String? ?? '').toLowerCase();
            final un = (f['username'] as String? ?? '').toLowerCase();
            return dn.contains(q) || un.contains(q);
          }).toList();
    final byId = {for (final f in all) f['id'] as String: f};

    return FormSheetBody(
      padding: FormTokens.sheetPadding,
      action: FormSaveButton(
        label: _submitting ? 'Đang tạo nhóm...' : 'Tạo nhóm (${_selected.length + 1} người)',
        onPressed: _submitting ? null : _submit,
      ),
      children: [
        Center(
          child: Container(
            width: 36,
            height: 4,
            margin: const EdgeInsets.only(bottom: 12),
            decoration: BoxDecoration(color: scheme.outlineVariant, borderRadius: BorderRadius.circular(2)),
          ),
        ),
        FormSheetHeader(title: 'Tạo nhóm chat', icon: Icons.group_add_rounded, onClose: _submitting ? null : () => Navigator.pop(context)),
        TextField(
          controller: _nameCtrl,
          enabled: !_submitting,
          maxLength: _maxNameLen,
          onChanged: (_) {
            if (_nameError != null) setState(() => _nameError = null);
          },
          decoration: InputDecoration(
            labelText: 'Tên nhóm (không bắt buộc)',
            hintText: 'VD: Gia đình, Nhóm đi chơi…',
            helperText: 'Bỏ trống hệ thống tự đặt tên theo thành viên',
            errorText: _nameError,
            prefixIcon: const Icon(Icons.groups_outlined),
          ),
        ),
        const SizedBox(height: FormTokens.fieldGap),
        Container(
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
          decoration: BoxDecoration(
            color: scheme.primaryContainer.withValues(alpha: 0.35),
            borderRadius: BorderRadius.circular(10),
          ),
          child: Row(
            children: [
              Icon(Icons.verified_user_rounded, size: 18, color: scheme.primary),
              const SizedBox(width: 8),
              const Expanded(
                child: Text('Bạn — Trưởng nhóm (tự động tham gia)', style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w600)),
              ),
            ],
          ),
        ),
        const SizedBox(height: FormTokens.fieldGap),
        Row(
          children: [
            Expanded(
              child: Text(
                'Chọn bạn bè (${_selected.length} bạn · Tổng ${_selected.length + 1} người)',
                style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 13),
              ),
            ),
          ],
        ),
        if (_membersError != null)
          Padding(
            padding: const EdgeInsets.only(top: 4),
            child: Text(_membersError!, style: TextStyle(color: scheme.error, fontSize: 12, fontWeight: FontWeight.w600)),
          ),
        if (_submitError != null)
          Padding(
            padding: const EdgeInsets.only(top: 6),
            child: Container(
              padding: const EdgeInsets.all(10),
              decoration: BoxDecoration(color: scheme.errorContainer, borderRadius: BorderRadius.circular(10)),
              child: Text(_submitError!, style: TextStyle(color: scheme.onErrorContainer, fontSize: 12.5)),
            ),
          ),
        if (_selected.isNotEmpty) ...[
          const SizedBox(height: 8),
          Wrap(
            spacing: 6,
            runSpacing: 4,
            children: [
              for (final id in _selected)
                if (byId[id] case final f?)
                  InputChip(
                    visualDensity: VisualDensity.compact,
                    avatar: UserAvatar(f, radius: 10),
                    label: Text(f['displayName'] as String? ?? '?', style: const TextStyle(fontSize: 12)),
                    onDeleted: _submitting ? null : () => setState(() => _selected.remove(id)),
                  ),
            ],
          ),
        ],
        const SizedBox(height: 8),
        TextField(
          controller: _searchCtrl,
          enabled: !_submitting,
          onChanged: (_) => setState(() {}),
          decoration: InputDecoration(
            isDense: true,
            hintText: 'Tìm bạn theo tên hoặc @username…',
            prefixIcon: const Icon(Icons.search_rounded, size: 18),
            suffixIcon: q.isEmpty
                ? null
                : IconButton(
                    icon: const Icon(Icons.close_rounded, size: 18),
                    onPressed: () => setState(() => _searchCtrl.clear()),
                  ),
          ),
        ),
        const SizedBox(height: 6),
        ConstrainedBox(
          constraints: const BoxConstraints(maxHeight: 240),
          child: _loading
              ? const Center(child: Padding(padding: EdgeInsets.all(24), child: CircularProgressIndicator()))
              : _loadError != null
                  ? Center(
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Text(_loadError!, textAlign: TextAlign.center, style: TextStyle(color: scheme.error, fontSize: 12.5)),
                          TextButton.icon(onPressed: _loadFriends, icon: const Icon(Icons.refresh_rounded), label: const Text('Thử lại')),
                        ],
                      ),
                    )
                  : filtered.isEmpty
                      ? Center(
                          child: Padding(
                            padding: const EdgeInsets.all(16),
                            child: Text(
                              all.isEmpty ? 'Chưa có bạn bè để thêm vào nhóm' : 'Không tìm thấy bạn bè phù hợp',
                              style: TextStyle(color: scheme.onSurfaceVariant, fontSize: 13),
                            ),
                          ),
                        )
                      : ListView.builder(
                          shrinkWrap: true,
                          itemCount: filtered.length,
                          itemBuilder: (_, idx) {
                            final f = filtered[idx];
                            final id = f['id'] as String;
                            return CheckboxListTile(
                              contentPadding: const EdgeInsets.symmetric(horizontal: 4),
                              secondary: UserAvatar(f, radius: 18),
                              value: _selected.contains(id),
                              onChanged: _submitting
                                  ? null
                                  : (v) => setState(() {
                                        if (v == true) {
                                          _selected.add(id);
                                        } else {
                                          _selected.remove(id);
                                        }
                                        if (_membersError != null && _selected.isNotEmpty) _membersError = null;
                                      }),
                              title: Text(f['displayName'] as String? ?? '?', style: const TextStyle(fontWeight: FontWeight.w600)),
                              subtitle: Text('@${f['username'] ?? ''}', style: const TextStyle(fontSize: 12)),
                            );
                          },
                        ),
        ),
      ],
    );
  }
}
