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
import 'social.dart';
import 'chat_room.dart';

export 'chat_room.dart' show ChatRoomPage, messagePreview;
import '../core/motion.dart';

/// Danh sách cuộc trò chuyện (cập nhật realtime qua SignalR).
class ChatListPage extends ConsumerStatefulWidget {
  const ChatListPage({super.key});

  @override
  ConsumerState<ChatListPage> createState() => _ChatListPageState();
}

class _ChatListPageState extends ConsumerState<ChatListPage> {
  List<Map<String, dynamic>>? items;
  StreamSubscription? _sub;

  @override
  void initState() {
    super.initState();
    _load();
    _loadFriends();
    _sub = ref.read(realtimeProvider).events.listen((e) {
      if (const {'MessageReceived', 'ConversationCreated', 'MessageRead', 'MessageUpdated', 'MessageHidden'}.contains(e.method)) _load();
    });
  }

  @override
  void dispose() {
    _sub?.cancel();
    super.dispose();
  }

  Future<void> _load() async {
    if (!ref.read(sessionProvider).isLoggedIn) return;
    try {
      final r = await ref.read(apiProvider).get<List<dynamic>>('/conversations');
      final list = r.cast<Map<String, dynamic>>();
      saveConversationCache(ref.read(storeProvider), ref.read(sessionProvider).userId, list);
      if (mounted) setState(() => items = list);
    } catch (_) {
      if (mounted) setState(() => items ??= []);
    }
  }

  Future<void> _newGroup() async {
    final api = ref.read(apiProvider);
    final friends = (await api.get<List<dynamic>>('/friends')).cast<Map<String, dynamic>>();
    if (!mounted) return;
    final name = TextEditingController();
    final selected = <String>{};
    final ok = await showModalBottomSheet<bool>(
      sheetAnimationStyle: kSheetAnim,
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      builder: (c) => StatefulBuilder(
        builder: (c, set) {
          final scheme = Theme.of(c).colorScheme;
          return FormSheetBody(
            padding: const EdgeInsets.fromLTRB(20, 8, 20, 24),
            action: FilledButton(
              style: FilledButton.styleFrom(
                minimumSize: const Size.fromHeight(50),
                shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
              ),
              onPressed: () => Navigator.pop(c, true),
              child: const Text('Tạo nhóm', style: TextStyle(fontWeight: FontWeight.w700, fontSize: 15)),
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
              Row(
                children: [
                  Container(
                    padding: const EdgeInsets.all(10),
                    decoration: BoxDecoration(color: scheme.primary.withValues(alpha: 0.12), borderRadius: BorderRadius.circular(14)),
                    child: Icon(Icons.group_add_rounded, color: scheme.primary),
                  ),
                  const SizedBox(width: 12),
                  const Expanded(
                    child: Text('Tạo nhóm chat', style: TextStyle(fontSize: 18, fontWeight: FontWeight.w800)),
                  ),
                  IconButton(tooltip: 'Đóng', onPressed: () => Navigator.pop(c, false), icon: const Icon(Icons.close_rounded)),
                ],
              ),
              const SizedBox(height: 14),
              TextField(
                controller: name,
                decoration: InputDecoration(
                  labelText: 'Tên nhóm',
                  prefixIcon: const Icon(Icons.groups_outlined),
                  border: OutlineInputBorder(borderRadius: BorderRadius.circular(14)),
                ),
              ),
              const SizedBox(height: 14),
              Text('Chọn thành viên (${selected.length})', style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 13)),
              const SizedBox(height: 6),
              ConstrainedBox(
                constraints: const BoxConstraints(maxHeight: 260),
                child: ListView(
                  shrinkWrap: true,
                  children: [
                    for (final f in friends)
                      CheckboxListTile(
                        contentPadding: const EdgeInsets.symmetric(horizontal: 4),
                        secondary: UserAvatar(f, radius: 18),
                        value: selected.contains(f['id']),
                        onChanged: (v) => set(() => v == true ? selected.add(f['id'] as String) : selected.remove(f['id'])),
                        title: Text(f['displayName'] as String, style: const TextStyle(fontWeight: FontWeight.w600)),
                      ),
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
      final conv = await api.post<Map<String, dynamic>>('/conversations/group', {'name': name.text, 'memberIds': selected.toList()});
      if (mounted) context.push('/chat/room', extra: conv);
    } on ApiException catch (e) {
      if (mounted) showToast(context, e.message, error: true);
    }
  }

  String filter = '';
  List<Map<String, dynamic>> friends = [];

  Future<void> _loadFriends() async {
    try {
      final r = await ref.read(apiProvider).get<List<dynamic>>('/friends');
      if (mounted) setState(() => friends = r.cast<Map<String, dynamic>>());
    } catch (_) {}
  }

  Future<void> _openDirect(Map<String, dynamic> user) async {
    Haptic.selectionClick();
    try {
      final c = await ref.read(apiProvider).post<Map<String, dynamic>>('/conversations/direct', {'userId': user['id']});
      if (!mounted) return;
      await context.push('/chat/room', extra: c);
      _load();
    } on ApiException catch (e) {
      if (mounted) showToast(context, e.message, error: true);
    }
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
                            gradient: LinearGradient(colors: [whiteReadable(avatarColor(title)), Color.lerp(whiteReadable(avatarColor(title)), Colors.black, 0.35)!]),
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
                                child: Text(
                                  title,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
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
    return Scaffold(appBar: AppBar(title: const Text('Trò chuyện')), body: body);
  }
}
