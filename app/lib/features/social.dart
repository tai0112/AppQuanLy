import 'dart:async';
import 'dart:convert';
import 'dart:math' as math;

import 'package:flutter/foundation.dart' show listEquals;
import 'package:flutter/gestures.dart';
import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_animate/flutter_animate.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../core/format.dart';
import '../core/theme.dart';
import '../core/ui.dart';
import '../data/api.dart';
import '../data/local_store.dart';
import '../data/logic.dart';
import '../data/models.dart';
import '../providers.dart';
import 'common.dart';
import 'avatar_editor.dart';
import 'media_viewer.dart' show openMediaViewer;
import 'map/social_places_ui.dart' show CheckInChip, editPostCheckIn;
import 'moderation.dart';
import 'post_photo_layout.dart';
import 'post_streak_badge.dart';
import 'post_streak_ui.dart';
import 'reactions_ui.dart';
import 'relationship_action.dart';
import '../data/relationships.dart' show Relation;
import '../data/post_draft.dart';
import '../data/limits.dart';
import '../core/limit_counter.dart';
import '../data/post_location.dart';
import '../core/motion.dart';

/// Màu đại diện cố định theo tên (để mỗi người một màu, lần nào cũng giống nhau).
Color avatarColor(String name) => AppColors.autoPalette[name.hashCode.abs() % AppColors.autoPalette.length];

/// Mã ảnh đại diện ĐANG HIỆU LỰC của [user] (đúng cái [UserAvatar] đang vẽ): của mình → theo phiên; người khác → bản cập nhật
/// realtime nếu có (kể cả đã gỡ ảnh = null), không thì theo dữ liệu đang có. Gọi trong build (dùng ref.watch).
String? effectiveAvatarId(WidgetRef ref, Map<String, dynamic> user) {
  final session = ref.watch(sessionProvider);
  final current = user['id'] != null && user['id'] == session.userId ? (session.user ?? user) : user;
  final id = current['id'] as String?;
  final update = ref.watch(realtimeProvider.select((r) => (r.avatarUpdates.containsKey(id), r.avatarUpdates[id])));
  return id == session.userId || !update.$1 ? current['avatarFileId'] as String? : update.$2;
}

/// Ảnh đại diện người dùng: nền gradient theo tên + chấm online.
class UserAvatar extends ConsumerWidget {
  const UserAvatar(this.user, {super.key, this.radius = 20, this.ring = false});
  final Map<String, dynamic> user;
  final double radius;

  /// Viền gradient quanh ảnh (dùng cho dải "đang hoạt động").
  final bool ring;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final online = user['isOnline'] == true || ref.watch(realtimeProvider).online.contains(user['id']);
    final name = (user['displayName'] as String?) ?? '?';
    final isPartner = user['id'] != null && user['id'] == myPartnerId(ref);
    final fid = effectiveAvatarId(ref, user);
    final scheme = Theme.of(context).colorScheme;
    // Màu tự gán theo tên có thể sáng (vàng, xám) → làm đậm để chữ cái trắng luôn đọc rõ (≥ 4.5:1)
    final c = whiteReadable(avatarColor(name));
    Widget avatar = Container(
      width: radius * 2,
      height: radius * 2,
      decoration: BoxDecoration(
        shape: BoxShape.circle,
        gradient: LinearGradient(begin: Alignment.topLeft, end: Alignment.bottomRight, colors: [c, Color.lerp(c, Colors.black, 0.35)!]),
      ),
      alignment: Alignment.center,
      child: fid == null
          ? Text(
              name.characters.isEmpty ? '?' : name.characters.first.toUpperCase(),
              style: TextStyle(fontWeight: FontWeight.w800, fontSize: radius * 0.85, color: Colors.white),
            )
          : ClipOval(
              child: SizedBox(width: radius * 2, height: radius * 2, child: FileImage2(fid, radius: 0)),
            ),
    );
    if (ring) {
      avatar = Container(
        padding: const EdgeInsets.all(2.5),
        decoration: BoxDecoration(
          shape: BoxShape.circle,
          gradient: LinearGradient(colors: online ? [AppColors.income, scheme.primary] : [scheme.outlineVariant, scheme.outlineVariant]),
        ),
        child: Container(
          padding: const EdgeInsets.all(2),
          decoration: BoxDecoration(shape: BoxShape.circle, color: scheme.surface),
          child: avatar,
        ),
      );
    }
    return Stack(
      clipBehavior: Clip.none,
      children: [
        avatar,
        if (isPartner)
          Positioned(
            right: ring ? 2 : -3,
            top: ring ? 2 : -3,
            child: Container(
              padding: EdgeInsets.all(radius * 0.08),
              decoration: BoxDecoration(color: scheme.surface, shape: BoxShape.circle),
              child: Icon(Icons.favorite_rounded, size: (radius * 0.55).clamp(10, 20), color: AppColors.love),
            ).animate(onPlay: (c) => Motion.reduced ? null : c.repeat(reverse: true)).scaleXY(begin: 0.9, end: 1.1, duration: 900.ms, curve: Curves.easeInOut),
          ),
        Positioned(
          right: ring ? 4 : 0,
          bottom: ring ? 4 : 0,
          child: AnimatedScale(
            scale: online ? 1 : 0,
            duration: const Duration(milliseconds: 300),
            curve: Curves.easeOutBack,
            child: Container(
              width: radius * 0.55,
              height: radius * 0.55,
              decoration: BoxDecoration(
                color: AppColors.income,
                shape: BoxShape.circle,
                border: Border.all(color: scheme.surface, width: 2),
              ),
            ),
          ),
        ),
      ],
    );
  }
}

/// Ô tìm kiếm bo tròn dùng chung cho tin nhắn / bạn bè.
class PillSearchField extends StatelessWidget {
  const PillSearchField({super.key, required this.hint, required this.onChanged, this.controller});
  final String hint;
  final ValueChanged<String> onChanged;
  final TextEditingController? controller;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final border = OutlineInputBorder(borderRadius: BorderRadius.circular(24), borderSide: BorderSide.none);
    return TextField(
      controller: controller,
      onChanged: onChanged,
      decoration: InputDecoration(
        hintText: hint,
        prefixIcon: const Icon(Icons.search_rounded, size: 20),
        isDense: true,
        filled: true,
        fillColor: scheme.surfaceContainerHigh,
        contentPadding: const EdgeInsets.symmetric(vertical: 11),
        border: border,
        enabledBorder: border,
        focusedBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(24),
          borderSide: BorderSide(color: scheme.primary, width: 1.2),
        ),
      ),
    );
  }
}

/// Thanh tab dạng viên thuốc (thay cho TabBar gạch chân).
PreferredSizeWidget pillTabBar(BuildContext context, List<Widget> tabs) {
  final scheme = Theme.of(context).colorScheme;
  return PreferredSize(
    preferredSize: const Size.fromHeight(56),
    child: Container(
      margin: const EdgeInsets.fromLTRB(16, 4, 16, 8),
      padding: const EdgeInsets.all(4),
      decoration: BoxDecoration(color: scheme.surfaceContainerHigh, borderRadius: BorderRadius.circular(14)),
      child: TabBar(
        tabs: tabs,
        dividerColor: Colors.transparent,
        indicatorSize: TabBarIndicatorSize.tab,
        indicator: BoxDecoration(color: scheme.primary, borderRadius: BorderRadius.circular(16)),
        labelColor: scheme.onPrimary,
        unselectedLabelColor: scheme.onSurfaceVariant,
        labelStyle: const TextStyle(fontWeight: FontWeight.w700, fontSize: 13),
        splashBorderRadius: BorderRadius.circular(16),
        labelPadding: EdgeInsets.zero,
      ),
    ),
  );
}

Widget loginRequired(BuildContext context) => EmptyState(
  icon: Icons.lock_outline_rounded,
  title: 'Cần đăng nhập',
  subtitle: 'Đăng nhập để dùng bảng tin, bạn bè và tin nhắn',
  action: FilledButton(onPressed: () => context.push('/login'), child: const Text('Đăng nhập')),
);

/// Id tài khoản người yêu (đã xác nhận hai chiều), null nếu chưa có.
String? myPartnerId(WidgetRef ref) => ref.watch(coupleProvider).partnerId;

Future<void> _coupleCall(BuildContext context, Future<void> Function() f, String ok) async {
  try {
    await f();
    Haptic.mediumImpact();
    if (context.mounted) showToast(context, ok);
  } on ApiException catch (e) {
    if (context.mounted) showToast(context, e.message, error: true);
  }
}

/// Mời một người bạn làm người yêu (cần người đó xác nhận), hoặc [user] = null để huỷ liên kết / huỷ lời mời hiện tại.
Future<void> setPartner(BuildContext context, WidgetRef ref, Map<String, dynamic>? user) async {
  final couple = ref.read(coupleProvider);
  if (user == null) {
    final other = couple.partner ?? (couple.outgoing?['user'] as Map?)?.cast<String, dynamic>();
    if (other == null) return;
    final isPartner = couple.partner != null;
    final ok = await showDialog<bool>(
      context: context,
      builder: (d) => AlertDialog(
        icon: Icon(isPartner ? Icons.heart_broken_rounded : Icons.close_rounded, color: AppColors.love, size: 36),
        title: Text(isPartner ? 'Huỷ liên kết với ${other['displayName']}?' : 'Huỷ lời mời gửi ${other['displayName']}?'),
        content: Text(isPartner ? 'Cả hai sẽ không còn thấy nhau là người yêu. Dữ liệu "Ngày yêu" vẫn được giữ.' : 'Người ấy sẽ không thấy lời mời nữa.'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(d, false), child: const Text('Không')),
          FilledButton(
            style: FilledButton.styleFrom(backgroundColor: AppColors.expense, foregroundColor: Colors.white),
            onPressed: () => Navigator.pop(d, true),
            child: Text(isPartner ? 'Huỷ liên kết' : 'Huỷ lời mời'),
          ),
        ],
      ),
    );
    if (ok == true && context.mounted)
      await _coupleCall(context, () => couple.end(other['id'] as String), isPartner ? 'Đã huỷ liên kết người yêu' : 'Đã huỷ lời mời');
    return;
  }
  final name = user['displayName'] as String? ?? '';
  final ok = await showDialog<bool>(
    context: context,
    builder: (d) => AlertDialog(
      icon: const Icon(Icons.favorite_rounded, color: AppColors.love, size: 36),
      title: Text('Mời $name làm người yêu?'),
      content: Text('$name sẽ nhận được lời mời. Khi $name đồng ý, cả hai sẽ thấy nhau là người yêu ❤️ và "Ngày yêu" được liên kết tự động.'),
      actions: [
        TextButton(onPressed: () => Navigator.pop(d, false), child: const Text('Huỷ')),
        FilledButton(
          style: FilledButton.styleFrom(backgroundColor: AppColors.love, foregroundColor: Colors.white),
          onPressed: () => Navigator.pop(d, true),
          child: const Text('Gửi lời mời'),
        ),
      ],
    ),
  );
  if (ok == true && context.mounted) await _coupleCall(context, () => couple.request(user['id'] as String), 'Đã gửi lời mời, chờ $name xác nhận ❤️');
}

/// Chấp nhận / từ chối lời mời làm người yêu.
Future<void> answerCouple(BuildContext context, WidgetRef ref, Map<String, dynamic> user, bool accept) => _coupleCall(
  context,
  () => accept ? ref.read(coupleProvider).accept(user['id'] as String) : ref.read(coupleProvider).end(user['id'] as String),
  accept ? 'Hai bạn đã chính thức là một đôi ❤️' : 'Đã từ chối lời mời',
);

/// Thẻ lời mời làm người yêu (dùng ở tab Lời mời và màn Ngày yêu).
class CoupleInviteCard extends StatelessWidget {
  const CoupleInviteCard({super.key, required this.user, required this.onAnswer});
  final Map<String, dynamic> user;
  final void Function(bool accept) onAnswer;

  @override
  Widget build(BuildContext context) => AppCard(
    padding: const EdgeInsets.all(14),
    gradient: LinearGradient(colors: [AppColors.love.withValues(alpha: 0.25), AppColors.love.withValues(alpha: 0.06)]),
    child: Column(
      children: [
        Row(
          children: [
            UserAvatar(user, radius: 26),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(user['displayName'] as String, style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 15)),
                  const Text('muốn xác nhận hai bạn là người yêu ❤️', style: TextStyle(fontSize: 12)),
                ],
              ),
            ),
          ],
        ),
        const SizedBox(height: 12),
        Row(
          children: [
            Expanded(
              child: OutlinedButton(onPressed: () => onAnswer(false), child: const Text('Từ chối')),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: FilledButton.icon(
                style: FilledButton.styleFrom(backgroundColor: AppColors.love, foregroundColor: Colors.white),
                onPressed: () => onAnswer(true),
                icon: const Icon(Icons.favorite_rounded, size: 18),
                label: const Text('Đồng ý'),
              ),
            ),
          ],
        ),
      ],
    ),
  ).fx().fadeIn(duration: 300.ms).scale(begin: const Offset(0.97, 0.97));
}

/// Bảng chọn người yêu trong danh sách bạn bè.
Future<Map<String, dynamic>?> pickFriend(BuildContext context, WidgetRef ref, {String title = 'Chọn người yêu trong bạn bè'}) async {
  final store = ref.read(friendsProvider);
  final friends = await store.ensureFriends();
  if (store.friendsError != null && friends.isEmpty) {
    if (context.mounted) showToast(context, store.friendsError!, error: true);
    return null;
  }
  if (!context.mounted) return null;
  return showModalBottomSheet<Map<String, dynamic>>(
    context: context,
    showDragHandle: true,
    isScrollControlled: true,
    builder: (ctx) => DraggableScrollableSheet(
      expand: false,
      initialChildSize: 0.55,
      maxChildSize: 0.9,
      builder: (ctx, sc) => ListView(
        controller: sc,
        padding: const EdgeInsets.fromLTRB(16, 0, 16, 24),
        children: [
          Text(title, style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w800)),
          const SizedBox(height: 12),
          if (friends.isEmpty) const EmptyState(icon: Icons.group_rounded, title: 'Chưa có bạn bè', subtitle: 'Kết bạn với người ấy trước nhé'),
          for (final (i, f) in friends.indexed)
            ListTile(
              contentPadding: const EdgeInsets.symmetric(horizontal: 4),
              leading: UserAvatar(f, radius: 22),
              title: Text(f['displayName'] as String, style: const TextStyle(fontWeight: FontWeight.w600)),
              subtitle: Text('@${f['username']}'),
              trailing: const Icon(Icons.favorite_border_rounded, color: AppColors.love),
              onTap: () => Navigator.pop(ctx, f),
            ).stagger(i),
        ],
      ),
    ),
  );
}

const reactionEmoji = {1: '👍', 2: '❤️', 3: '😆', 4: '😮', 5: '😢', 6: '😡'};

// ========================================================================= Bảng tin

class FeedPage extends ConsumerStatefulWidget {
  const FeedPage({super.key});

  @override
  ConsumerState<FeedPage> createState() => _FeedPageState();
}

class _FeedPageState extends ConsumerState<FeedPage> with PagedPosts<FeedPage> {
  StreamSubscription? _sub;
  StreamSubscription? _sentSub;
  StreamSubscription? _failSub;

  @override
  String get postsPath => '/posts/feed';

  @override
  void initState() {
    super.initState();
    final cached = ref.read(storeProvider).meta('feedCache');
    if (cached != null) {
      posts = (jsonDecode(cached) as List).cast<Map<String, dynamic>>();
      ref.read(reactionStoreProvider).seedAll(posts, notify: false);
      final authors = [for (final p in posts) (p['author'] as Map?)?['id'] as String?];
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) wantStreakBadges(ref, authors); // bài từ cache: số đọc mới (không lưu số vào cache)
      });
    }
    loadPosts(reset: true);
    _sub = ref.read(realtimeProvider).events.listen((e) {
      if (e.method == 'PostCreated' && mounted) prependPost(e.data as Map<String, dynamic>);
      // Bạn bè sửa bài: thay tại chỗ nếu đang hiện (không chèn bài mới, không nhảy vị trí cuộn).
      if (e.method == 'PostUpdated' && mounted) {
        final np = e.data;
        final at = posts.indexWhere((x) => x['id'] == np['id']);
        if (at >= 0) setState(() => posts[at] = {...np, if (posts[at]['audienceIds'] != null) 'audienceIds': posts[at]['audienceIds']});
      }
    });
    _sentSub = ref.read(syncProvider).outboxSent.listen((s) {
      if (s.kind == 'post' && mounted) prependPost(s.result as Map<String, dynamic>);
    });
    // Bài bị máy chủ từ chối / hết lượt thử lại: báo lý do; nội dung còn nguyên trong bản nháp.
    _failSub = ref.read(syncProvider).outboxFailed.listen((f) {
      if (f.conversationId == null && mounted) showToast(context, 'Bài viết chưa đăng được: ${f.message}. Mở Soạn bài để sửa và đăng lại.', error: true);
    });
  }

  @override
  void onFirstPage(List<Map<String, dynamic>> items) => ref.read(storeProvider).setMeta('feedCache', jsonEncode(items));

  @override
  void dispose() {
    _sub?.cancel();
    _sentSub?.cancel();
    _failSub?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final session = ref.watch(sessionProvider);
    if (!session.isLoggedIn)
      return Scaffold(
        appBar: AppBar(title: const Text('Bảng tin')),
        body: loginRequired(context),
      );
    final pending = ref.watch(storeProvider).outbox().where((o) => o.kind == 'post').toList();
    // Danh sách dựng LƯỜI: chỉ bài đang thấy (± vùng đệm) mới được dựng → cuộn mượt dù có hàng trăm bài.
    final head = <Widget>[
      const PostStreakCard(), // chuỗi đăng bài của chính mình (gọn, chạm xem chi tiết)
      if (offline)
        const Padding(
          padding: EdgeInsets.only(bottom: 8),
          child: Text('⚠️ Đang offline — hiển thị bài viết đã lưu', textAlign: TextAlign.center),
        ),
      for (final p in pending)
        Padding(
          padding: const EdgeInsets.only(bottom: 10),
          child: AppCard(
            child: Row(
              children: [
                const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2)),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text('Đang chờ đăng: ${p.payload['content'] ?? '(ảnh)'}', maxLines: 2, overflow: TextOverflow.ellipsis),
                      if (ref.read(syncProvider).outboxRetryAtFor(p.id) case final at?)
                        Text(
                          'Máy chủ bận — tự thử lại lúc ${Fmt.time(at)}',
                          style: TextStyle(fontSize: 12, color: Theme.of(context).colorScheme.onSurfaceVariant),
                        ),
                    ],
                  ),
                ),
                // Huỷ gửi: bài bỏ khỏi hàng đợi nhưng nội dung vẫn còn trong bản nháp (mở Soạn bài để sửa / đăng lại).
                IconButton(
                  tooltip: 'Huỷ đăng (giữ bản nháp)',
                  onPressed: () {
                    ref.read(syncProvider).cancelOutbox(p.id);
                    showToast(context, 'Đã huỷ đăng — nội dung vẫn còn trong bản nháp');
                  },
                  icon: const Icon(Icons.close_rounded),
                ),
              ],
            ),
          ),
        ),
      if (posts.isEmpty && !loading && loadedOnce)
        const EmptyState(icon: Icons.dynamic_feed_rounded, title: 'Chưa có bài viết', subtitle: 'Kết bạn và chia sẻ khoảnh khắc đầu tiên'),
    ];
    return Scaffold(
      appBar: AppBar(
        title: const Text('Bảng tin'),
        actions: [
          IconButton(tooltip: 'Thêm bạn', onPressed: () => context.push('/friends'), icon: const Icon(Icons.group_add_rounded)),
          Padding(
            padding: const EdgeInsets.only(right: 12, left: 4),
            child: Pressable(onTap: () => openProfile(context, session.user ?? {}), child: UserAvatar(session.user ?? {}, radius: 17)),
          ),
        ],
      ),
      floatingActionButton: FloatingActionButton(onPressed: () => context.push('/feed/compose'), child: const Icon(Icons.edit_rounded)),
      body: RefreshIndicator(onRefresh: () => loadPosts(reset: true), child: postList(context, head)),
    );
  }
}

/// Danh sách bài viết tải theo trang: kéo gần cuối → tự tải trang tiếp. Dựng lười nên cuộn mượt.
mixin PagedPosts<W extends ConsumerStatefulWidget> on ConsumerState<W> {
  static const pageSize = 10;
  List<Map<String, dynamic>> posts = [];
  String? cursor;

  /// Con trỏ ổn định (thời điểm + Id) từ máy chủ mới — không bỏ sót bài trùng thời điểm; máy chủ cũ không trả thì chỉ dùng before.
  String? cursorKey;
  bool loading = false;
  bool offline = false;
  bool error = false;

  /// Đã tải ít nhất 1 trang từ server (phân biệt "đang hiện cache" với "hết bài").
  bool loadedOnce = false;

  String get postsPath;
  void onFirstPage(List<Map<String, dynamic>> items) {}
  bool get hasMore => cursor != null;

  /// Cuộn danh sách bài (giữ vị trí khi có bài mới đến lúc đang đọc giữa chừng).
  final scroll = ScrollController();

  /// Bài mới đến (realtime) khi đang cuộn xuống dưới: chưa chèn để nội dung không nhảy; hiện nút "Có N bài mới".
  final List<Map<String, dynamic>> incoming = [];

  void prependPost(Map<String, dynamic> p) {
    if (posts.any((x) => x['id'] == p['id']) || incoming.any((x) => x['id'] == p['id'])) return;
    ref.read(reactionStoreProvider).seedAll([p]);
    wantStreakBadges(ref, [(p['author'] as Map?)?['id'] as String?]);
    final reading = scroll.hasClients && scroll.offset > 200;
    setState(() => reading ? incoming.insert(0, p) : posts.insert(0, p));
  }

  @override
  void dispose() {
    scroll.dispose();
    super.dispose();
  }

  /// Chèn các bài mới đang chờ và cuộn lên đầu.
  void showIncoming() {
    setState(() {
      final seen = {for (final p in posts) p['id']};
      posts = [...incoming.where((p) => !seen.contains(p['id'])), ...posts];
      incoming.clear();
    });
    if (scroll.hasClients) scroll.animateTo(0, duration: const Duration(milliseconds: 380), curve: Curves.easeOutCubic);
  }

  Future<void> loadPosts({bool reset = false}) async {
    if (!ref.read(sessionProvider).isLoggedIn || loading) return;
    if (!reset && !hasMore) return;
    setState(() {
      loading = true;
      error = false;
    });
    try {
      final r = await ref.read(apiProvider).get<Map<String, dynamic>>(postsPath, query: {
        if (!reset && cursor != null) 'before': cursor,
        if (!reset && cursor != null && cursorKey != null) 'cursor': cursorKey,
        'limit': pageSize,
      });
      // Trùng Id trong cùng trang (hiếm, khi bài mới chen giữa hai lần tải) → chỉ giữ một.
      final ids = <Object?>{};
      final items = (r['items'] as List).cast<Map<String, dynamic>>().where((p) => ids.add(p['id'])).toList();
      if (!mounted) return;
      ref.read(reactionStoreProvider).seedAll(items);
      // Huy hiệu chuỗi của các tác giả trong trang (một lô); tải lại từ đầu sau lần đầu = kéo làm mới → hỏi lại
      wantStreakBadges(ref, [for (final p in items) (p['author'] as Map?)?['id'] as String?], force: reset && loadedOnce);
      setState(() {
        if (reset) {
          posts = items;
          incoming.removeWhere((p) => ids.contains(p['id']));
        } else {
          final seen = {for (final p in posts) p['id']};
          posts = [...posts, ...items.where((p) => !seen.contains(p['id']))];
        }
        cursor = r['nextCursor'] as String?;
        cursorKey = cursor == null ? null : r['nextKey'] as String?;
        offline = false;
        loadedOnce = true;
      });
      if (reset) onFirstPage(items);
    } on ApiException catch (e) {
      if (mounted) {
        setState(() {
          offline = e.offline;
          error = !e.offline;
        });
      }
    } finally {
      if (mounted) setState(() => loading = false);
    }
  }

  /// Gần tới cuối danh sách → tải trang tiếp (sau frame để không setState khi đang dựng).
  void _maybeLoadMore() {
    if (loading || !hasMore || error) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) loadPosts();
    });
  }

  Widget _footer(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    if (loading) {
      return Column(
        children: [for (var i = 0; i < (posts.isEmpty ? 3 : 1); i++) const Padding(padding: EdgeInsets.only(bottom: 12), child: _PostSkeleton())],
      );
    }
    if (error) {
      return Padding(
        padding: const EdgeInsets.symmetric(vertical: 16),
        child: Center(
          child: FilledButton.tonalIcon(onPressed: loadPosts, icon: const Icon(Icons.refresh_rounded), label: const Text('Tải lại')),
        ),
      );
    }
    if (loadedOnce && !hasMore && posts.isNotEmpty) {
      return Padding(
        padding: const EdgeInsets.symmetric(vertical: 20),
        child: Row(
          children: [
            Expanded(child: Divider(color: scheme.outlineVariant.withValues(alpha: 0.5))),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 12),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(Icons.check_circle_rounded, size: 16, color: scheme.primary),
                  const SizedBox(width: 6),
                  Text('Đã xem hết bài viết', style: TextStyle(fontSize: 12, color: scheme.onSurfaceVariant)),
                ],
              ),
            ),
            Expanded(child: Divider(color: scheme.outlineVariant.withValues(alpha: 0.5))),
          ],
        ),
      );
    }
    return const SizedBox.shrink();
  }

  /// [head]: các khối phía trên danh sách bài (banner, thẻ hồ sơ...).
  Widget postList(BuildContext context, List<Widget> head) => Stack(
    children: [
      _postListView(context, head),
      Positioned(
        top: 8,
        left: 0,
        right: 0,
        child: Center(
          child: AnimatedSwitcher(
            duration: const Duration(milliseconds: 250),
            transitionBuilder: (c, a) => FadeTransition(
              opacity: a,
              child: SlideTransition(position: Tween(begin: const Offset(0, -0.4), end: Offset.zero).animate(a), child: c),
            ),
            child: incoming.isEmpty
                ? const SizedBox.shrink()
                : FilledButton.icon(
                    key: const ValueKey('new'),
                    onPressed: showIncoming,
                    icon: const Icon(Icons.arrow_upward_rounded, size: 18),
                    label: Text('Có ${incoming.length} bài mới'),
                  ),
          ),
        ),
      ),
    ],
  );

  Widget _postListView(BuildContext context, List<Widget> head) => ListView.builder(
    controller: scroll,
    padding: const EdgeInsets.fromLTRB(12, 4, 12, 100),
    physics: const AlwaysScrollableScrollPhysics(),
    cacheExtent: 800,
    itemCount: head.length + posts.length + 1,
    itemBuilder: (context, i) {
      if (i < head.length) return head[i];
      final k = i - head.length;
      if (k == posts.length) return _footer(context);
      // Còn ~3 bài nữa là hết → tải trước trang sau, gần như không phải chờ.
      if (k >= posts.length - 3) _maybeLoadMore();
      final p = posts[k];
      return PostCard(
        key: ValueKey(p['id']),
        post: p,
        onChanged: (np) => setState(() {
          final at = posts.indexWhere((x) => x['id'] == np['id']);
          if (at >= 0) posts[at] = np;
        }),
        onDeleted: () {
          ref.read(reactionStoreProvider).forget(p['id'] as String);
          // Vừa chặn tác giả → ẩn ngay mọi bài của người đó, không chỉ bài đang bấm.
          final author = (p['author'] as Map?)?['id'];
          final blocked = author is String && ref.read(relationshipProvider).of(author)?.kind == 'blocked';
          setState(() => posts.removeWhere((x) => x['id'] == p['id'] || (blocked && (x['author'] as Map?)?['id'] == author)));
        },
      ).stagger(k % pageSize);
    },
  );
}

void openProfile(BuildContext context, Map<String, dynamic> user) {
  if (user['id'] == null) return;
  Haptic.selectionClick();
  context.push('/profile', extra: {'user': user});
}

/// Trang cá nhân: thông tin người dùng + các bài họ đã đăng (tải theo trang).
class ProfilePage extends ConsumerStatefulWidget {
  const ProfilePage({super.key, required this.user});
  final Map<String, dynamic> user;

  @override
  ConsumerState<ProfilePage> createState() => _ProfilePageState();
}

class _ProfilePageState extends ConsumerState<ProfilePage> with PagedPosts<ProfilePage> {
  @override
  String get postsPath => '/posts/user/${widget.user['id']}';

  @override
  void initState() {
    super.initState();
    loadPosts(reset: true);
    final id = widget.user['id'] as String?;
    // Trạng thái quan hệ chuẩn của người này (một request, không theo từng bài).
    if (id != null && id != ref.read(sessionProvider).userId) ref.read(relationshipProvider).refresh(id).catchError((_) => Relation.none);
  }

  Future<void> _chat() async {
    try {
      final c = await ref.read(apiProvider).post<Map<String, dynamic>>('/conversations/direct', {'userId': widget.user['id']});
      if (mounted) context.push('/chat/room', extra: c);
    } on ApiException catch (e) {
      if (mounted) showToast(context, e.message, error: true);
    }
  }

  @override
  Widget build(BuildContext context) {
    final session = ref.watch(sessionProvider);
    final u = widget.user['id'] == session.userId ? (session.user ?? widget.user) : widget.user;
    final scheme = Theme.of(context).colorScheme;
    final isMe = u['id'] == ref.watch(sessionProvider).userId;
    final isPartner = u['id'] == myPartnerId(ref);
    final online = u['isOnline'] == true || ref.watch(realtimeProvider).online.contains(u['id']);
    final name = u['displayName'] as String? ?? '';
    final base = isPartner ? AppColors.love : avatarColor(name);
    final photos = posts.fold(0, (s, p) => s + ((p['photoFileIds'] as List?)?.length ?? 0));
    final likes = posts.fold(0, (s, p) => s + ((p['reactionCount'] as num?)?.toInt() ?? 0));

    Widget stat(String value, String label) => Expanded(
      child: Column(
        children: [
          Text(
            value,
            style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w800, color: Colors.white),
          ),
          Text(label, style: TextStyle(fontSize: 12, color: Colors.white.withValues(alpha: 0.8))),
        ],
      ),
    );

    final header = Padding(
      padding: const EdgeInsets.only(bottom: 14),
      child: Container(
        padding: const EdgeInsets.fromLTRB(16, 20, 16, 16),
        decoration: BoxDecoration(
          gradient: LinearGradient(begin: Alignment.topLeft, end: Alignment.bottomRight, colors: [heroOf(base), heroOf(accentOf(base, hue: 30))]),
          borderRadius: BorderRadius.circular(AppRadius.xl),
          boxShadow: [BoxShadow(color: base.withValues(alpha: 0.3), blurRadius: 20, offset: const Offset(0, 8))],
        ),
        child: Column(
          children: [
            Container(
              padding: const EdgeInsets.all(3),
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                border: Border.all(color: Colors.white.withValues(alpha: 0.85), width: 2.5),
              ),
              child: isMe
                  ? InkWell(
                      onTap: () => editAvatar(context, ref),
                      child: Stack(
                        clipBehavior: Clip.none,
                        children: [
                          UserAvatar(u, radius: 44),
                          const Positioned(right: -2, bottom: -2, child: CircleAvatar(radius: 13, child: Icon(Icons.camera_alt, size: 15))),
                        ],
                      ),
                    )
                  : _ProfileAvatar(user: u),
            ).fx().scaleXY(begin: 0.8, end: 1, duration: 450.ms, curve: Curves.easeOutBack),
            const SizedBox(height: 10),
            Text(
              name,
              textAlign: TextAlign.center,
              style: const TextStyle(fontSize: 22, fontWeight: FontWeight.w800, color: Colors.white),
            ),
            const SizedBox(height: 4),
            Wrap(
              alignment: WrapAlignment.center,
              spacing: 6,
              runSpacing: 6,
              children: [
                if (u['username'] != null) _ProfileChip(text: '@${u['username']}'),
                if (isPartner) const _ProfileChip(text: '❤️ Người yêu'),
                if (online) const _ProfileChip(text: '● Đang hoạt động', color: Color(0xFF7CF0B0)),
              ],
            ),
            const SizedBox(height: 16),
            Container(
              padding: const EdgeInsets.symmetric(vertical: 10),
              decoration: BoxDecoration(color: Colors.white.withValues(alpha: 0.14), borderRadius: BorderRadius.circular(AppRadius.md)),
              child: Row(
                children: [
                  stat('${posts.length}${hasMore ? '+' : ''}', 'Bài viết'),
                  stat('$photos${hasMore ? '+' : ''}', 'Ảnh'),
                  stat('$likes${hasMore ? '+' : ''}', 'Lượt thích'),
                ],
              ),
            ),
            const SizedBox(height: 12),
            _ProfileActions(user: u, isMe: isMe, color: heroOf(base), onChat: _chat),
          ],
        ),
      ),
    );

    return Scaffold(
      appBar: AppBar(
        title: Text(isMe ? 'Trang của tôi' : name),
        actions: [
          if (!isMe && u['id'] != null)
            PopupMenuButton<String>(
              tooltip: 'Tùy chọn',
              onSelected: (v) async {
                if (v == 'report') {
                  await reportContent(context, type: ReportTarget.user, id: u['id'] as String, userName: name);
                } else if (await blockUser(context, ref, userId: u['id'] as String, name: name)) {
                  if (mounted) setState(() => posts = []); // không còn xem được bài của nhau
                }
              },
              itemBuilder: (_) => [
                const PopupMenuItem(
                  value: 'report',
                  child: ListTile(contentPadding: EdgeInsets.zero, leading: Icon(Icons.flag_rounded, color: AppColors.warning), title: Text('Báo cáo')),
                ),
                PopupMenuItem(
                  value: 'block',
                  child: ListTile(contentPadding: EdgeInsets.zero, leading: const Icon(Icons.block_rounded, color: AppColors.expense), title: Text('Chặn $name')),
                ),
              ],
            ),
        ],
      ),
      body: RefreshIndicator(
        onRefresh: () => loadPosts(reset: true),
        child: postList(context, [
          header,
          if (isMe) const PostStreakCard(),
          Padding(
            padding: const EdgeInsets.fromLTRB(4, 0, 4, 10),
            child: Text(
              'Bài viết',
              style: TextStyle(fontWeight: FontWeight.w800, fontSize: 16, color: scheme.onSurface),
            ),
          ),
          if (offline)
            const Padding(
              padding: EdgeInsets.only(bottom: 8),
              child: Text('⚠️ Đang offline', textAlign: TextAlign.center),
            ),
          if (posts.isEmpty && !loading && loadedOnce)
            EmptyState(
              icon: Icons.article_outlined,
              title: 'Chưa có bài viết',
              subtitle: isMe ? 'Chia sẻ khoảnh khắc đầu tiên của bạn' : '$name chưa đăng bài nào bạn xem được',
            ),
        ]),
      ),
    );
  }
}

/// Hàng nút trên hồ sơ: hai nút cân đối cao 46 nằm ngay trong thẻ gradient.
/// Hành động chính (trắng đặc) đứng trái: Nhắn tin với bạn bè, Kết bạn với người lạ; có lời mời → Chấp nhận / Từ chối
/// lên trên, Nhắn tin xuống dưới; đã chặn → chỉ Bỏ chặn.
class _ProfileActions extends ConsumerWidget {
  const _ProfileActions({required this.user, required this.isMe, required this.color, required this.onChat});
  final Map<String, dynamic> user;
  final bool isMe;
  final Color color;
  final VoidCallback onChat;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    Widget main(IconData icon, String label, VoidCallback onPressed, {required bool solid}) => SizedBox(
      width: double.infinity,
      child: FilledButton.icon(
        style: heroButtonStyle(color, solid: solid),
        onPressed: onPressed,
        icon: Icon(icon, size: 18),
        label: Text(label, maxLines: 1, overflow: TextOverflow.ellipsis),
      ),
    );
    final id = user['id'] as String?;
    if (isMe) return main(Icons.edit_rounded, 'Viết bài mới', () => context.push('/feed/compose'), solid: true);
    if (id == null) return main(Icons.chat_bubble_rounded, 'Nhắn tin', onChat, solid: true);

    final kind = ref.watch(relationshipProvider.select((s) => s.of(id)?.kind)) ?? 'none';
    final relation = RelationshipAction(user: user, heroColor: color);
    final Widget child = switch (kind) {
      'blocked' => relation,
      'incoming' => Column(children: [relation, const SizedBox(height: 10), main(Icons.chat_bubble_rounded, 'Nhắn tin', onChat, solid: false)]),
      'none' => Row(
        children: [
          Expanded(child: relation),
          const SizedBox(width: 10),
          Expanded(child: main(Icons.chat_bubble_rounded, 'Nhắn tin', onChat, solid: false)),
        ],
      ),
      _ => Row(
        children: [
          Expanded(child: main(Icons.chat_bubble_rounded, 'Nhắn tin', onChat, solid: true)),
          const SizedBox(width: 10),
          Expanded(child: relation),
        ],
      ),
    };
    return AnimatedSize(duration: const Duration(milliseconds: 220), curve: Curves.easeOutCubic, alignment: Alignment.topCenter, child: child);
  }
}

/// Ảnh đại diện trên hồ sơ người khác: chạm → xem lớn (thu phóng) đúng ảnh đang hiển thị (theo cả cập nhật realtime).
/// Chưa có ảnh / đã gỡ → không phải nút (chỉ chữ cái đầu). Ảnh không còn quyền đọc → trình xem tự báo lỗi ảnh, hồ sơ vẫn dùng bình thường.
class _ProfileAvatar extends ConsumerWidget {
  const _ProfileAvatar({required this.user});
  final Map<String, dynamic> user;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final fid = effectiveAvatarId(ref, user);
    final avatar = UserAvatar(user, radius: 44);
    if (fid == null) return avatar;
    return Semantics(
      button: true,
      label: 'Xem ảnh đại diện của ${user['displayName'] ?? ''}',
      excludeSemantics: true,
      child: Pressable(
        key: const ValueKey('profileAvatar'),
        onTap: () {
          Haptic.selectionClick();
          openMediaViewer(context, [fid], 0);
        },
        child: avatar,
      ),
    );
  }
}

class _ProfileChip extends StatelessWidget {
  const _ProfileChip({required this.text, this.color = Colors.white});
  final String text;
  final Color color;

  @override
  Widget build(BuildContext context) => Container(
    padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
    decoration: BoxDecoration(color: Colors.white.withValues(alpha: 0.16), borderRadius: BorderRadius.circular(99)),
    child: Text(
      text,
      style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700, color: color),
    ),
  );
}

/// Khung xương của một bài viết khi đang tải trang (nhấp nháy nhẹ).
class _PostSkeleton extends StatelessWidget {
  const _PostSkeleton();

  @override
  Widget build(BuildContext context) {
    final c = Theme.of(context).colorScheme.onSurface.withValues(alpha: 0.08);
    Widget bar(double w, double h) => Container(
      width: w,
      height: h,
      decoration: BoxDecoration(color: c, borderRadius: BorderRadius.circular(8)),
    );
    return AppCard(
      padding: const EdgeInsets.all(14),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Container(
                width: 40,
                height: 40,
                decoration: BoxDecoration(color: c, shape: BoxShape.circle),
              ),
              const SizedBox(width: 10),
              Column(crossAxisAlignment: CrossAxisAlignment.start, children: [bar(140, 12), const SizedBox(height: 6), bar(90, 10)]),
            ],
          ),
          const SizedBox(height: 14),
          bar(double.infinity, 12),
          const SizedBox(height: 8),
          bar(220, 12),
          const SizedBox(height: 12),
          AspectRatio(
            aspectRatio: 16 / 9,
            child: Container(
              decoration: BoxDecoration(color: c, borderRadius: BorderRadius.circular(14)),
            ),
          ),
        ],
      ),
    ).animate(onPlay: (a) => Motion.reduced ? null : a.repeat(reverse: true)).fade(begin: 0.55, end: 1, duration: 800.ms);
  }
}

/// Mở trang chi tiết bài (cùng chuyển trang của app). Truyền sẵn bài đang có → trang hiện nội dung ngay, làm mới ngầm.
void openPost(BuildContext context, Map<String, dynamic> post) {
  final id = post['id'] as String?;
  if (id == null) return;
  Haptic.selectionClick();
  context.push('/post', extra: {'id': id, 'post': post});
}

class PostCard extends ConsumerWidget {
  const PostCard({super.key, required this.post, required this.onChanged, required this.onDeleted, this.detail = false});
  final Map<String, dynamic> post;
  final ValueChanged<Map<String, dynamic>> onChanged;
  final VoidCallback onDeleted;

  /// Đang ở trang chi tiết → chạm thời gian / nội dung không mở lại chính nó.
  final bool detail;

  /// Cập nhật lạc quan qua kho dùng chung (Feed/Profile/Detail cùng thấy); lỗi → kho tự hoàn tác, ở đây chỉ báo.
  void _react(BuildContext context, WidgetRef ref, int? kind) {
    ref.read(reactionStoreProvider).set(post['id'] as String, kind, post: post).catchError((Object e) {
      if (context.mounted) {
        showToast(context, e is ApiException && e.offline ? 'Đang offline, chưa bày tỏ cảm xúc được' : (e is ApiException ? e.message : 'Chưa bày tỏ cảm xúc được'), error: true);
      }
    });
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final author = (post['author'] as Map).cast<String, dynamic>();
    final photos = (post['photoFileIds'] as List).cast<String>();
    final event = post['event'] as Map<String, dynamic>?;
    final rv = ref.watch(reactionStoreProvider.select((s) => s.view(post)));
    final mine = rv.mine;
    final isMe = author['id'] == ref.read(sessionProvider).userId;
    final tagged = (post['tagged'] as List).cast<Map<String, dynamic>>();
    final scheme = Theme.of(context).colorScheme;
    return Padding(
      padding: const EdgeInsets.only(bottom: 12),
      child: AppCard(
        padding: const EdgeInsets.fromLTRB(14, 12, 14, 6),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Pressable(onTap: () => openProfile(context, author), child: UserAvatar(author)),
                const SizedBox(width: 10),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      // Tên tác giả + huy hiệu chuỗi 🔥N (đo để không tăng dòng) + cảm xúc + gắn thẻ
                      PostHeadline(
                        authorId: author['id'] as String?,
                        name: author['displayName'] as String,
                        onNameTap: () => openProfile(context, author),
                        feeling: post['feeling'] as String?,
                        tagged: [for (final t in tagged) '${t['displayName']}'],
                      ),
                      // Chạm dòng thời gian → mở bài (như các mạng xã hội quen dùng)
                      GestureDetector(
                        key: ValueKey('postTime:${post['id']}'),
                        behavior: HitTestBehavior.opaque,
                        onTap: detail ? null : () => openPost(context, post),
                        child: Text(
                          '${Fmt.relative(DateTime.parse(post['createdAt'] as String).toLocal())}'
                          '${post['location'] != null ? ' · 📍 ${post['location']}' : ''} · ${switch (post['visibility']) {
                            2 => '🔒',
                            3 => '👥',
                            _ => '🌐',
                          }}',
                          style: TextStyle(fontSize: 12, color: scheme.onSurfaceVariant),
                        ),
                      ),
                    ],
                  ),
                ),
                _PostMenu(post: post, isMe: isMe, author: author, onChanged: onChanged, onDeleted: onDeleted),
              ],
            ),
            if ((post['content'] as String?)?.isNotEmpty == true)
              Padding(
                padding: const EdgeInsets.only(top: 10),
                // Chạm phần chữ → mở bài; "Xem thêm" / "Thu gọn" là nút riêng nên luôn được ưu tiên
                child: ExpandableText(post['content'] as String, style: const TextStyle(fontSize: 15), onTap: detail ? null : () => openPost(context, post)),
              ),
            if (post['checkIn'] is Map) CheckInChip(key: ValueKey('checkInChip:${post['id']}'), checkIn: (post['checkIn'] as Map).cast<String, dynamic>()),
            if (photos.isNotEmpty) ...[
              const SizedBox(height: 10),
              PostPhotoGallery(key: ValueKey('gallery:${post['id']}'), ids: photos, heroScope: post['id'] as String? ?? 'feed'),
            ],
            if (event != null)
              Padding(
                padding: const EdgeInsets.only(top: 10),
                child: Container(
                  padding: const EdgeInsets.all(10),
                  decoration: BoxDecoration(color: scheme.primaryContainer.withValues(alpha: 0.4), borderRadius: BorderRadius.circular(12)),
                  child: Row(
                    children: [
                      const Icon(Icons.event_rounded),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Text(
                          '${event['title']} · ${Fmt.date(DateTime.parse(event['startAt'] as String).toLocal())}',
                          style: const TextStyle(fontWeight: FontWeight.w600),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            // Hàng cảm xúc: chỉ khi có cảm xúc (cao theo nội dung); chạm → ai đã bày tỏ. Số bình luận nằm ở nút Bình luận bên dưới.
            AnimatedSize(
              duration: Motion.d(context, const Duration(milliseconds: 200)),
              curve: Curves.easeOutCubic,
              alignment: Alignment.topLeft,
              child: rv.total > 0
                  ? Padding(
                      padding: const EdgeInsets.only(top: 6),
                      child: Align(
                        alignment: Alignment.centerLeft,
                        child: ReactionSummary(view: rv, onTap: () => showReactors(context, postId: post['id'] as String, view: rv)),
                      ),
                    )
                  : const SizedBox(width: double.infinity),
            ),
            const Divider(height: 12),
            Row(
              children: [
                Expanded(
                  child: ReactionButton(mine: mine, onSet: (k) => _react(context, ref, k)),
                ),
                Expanded(
                  child: _CommentButton(count: post['commentCount'] as int? ?? 0, onTap: () => _comments(context, ref)),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  Future<void> openComments(BuildContext context, WidgetRef ref) => _comments(context, ref);

  Future<void> _comments(BuildContext context, WidgetRef ref) {
    // Bảng giữ hàm của LẦN MỞ này: đếm số bình luận đã thêm để gửi nhiều lần vẫn đúng tổng (không +1 từ cùng bản cũ)
    final base = post['commentCount'] as int? ?? 0;
    var added = 0;
    return showModalBottomSheet<void>(
      sheetAnimationStyle: kSheetAnim,
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      builder: (c) => _CommentsSheet(postId: post['id'] as String, onAdded: () => onChanged({...post, 'commentCount': base + ++added})),
    );
  }
}

/// Nút Bình luận kèm số: "Bình luận · 12"; 0 → chỉ "Bình luận". Cả nút là vùng chạm mở bảng bình luận.
class _CommentButton extends StatelessWidget {
  const _CommentButton({required this.count, required this.onTap});
  final int count;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final label = count > 0 ? 'Bình luận · $count' : 'Bình luận';
    return Semantics(
      button: true,
      label: count > 0 ? '$count bình luận. Mở bình luận' : 'Bình luận',
      excludeSemantics: true,
      child: Pressable(
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 8),
          child: Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              const Icon(Icons.chat_bubble_outline_rounded, size: 20),
              const SizedBox(width: 6),
              Flexible(
                child: AnimatedSwitcher(
                  duration: Motion.d(context, const Duration(milliseconds: 180)),
                  child: Text(
                    label,
                    key: ValueKey(label),
                    maxLines: 1,
                    overflow: TextOverflow.fade,
                    softWrap: false,
                    style: const TextStyle(fontWeight: FontWeight.w600),
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Menu ⋯ của bài: một kiểu cho mọi bài, mục theo quyền. Bài của mình: Sửa bài · Xoá bài (xác nhận).
/// Bài người khác: Báo cáo · (nhóm quản lý người dùng) Chặn người này (xác nhận trong [blockUser]).
class _PostMenu extends ConsumerWidget {
  const _PostMenu({required this.post, required this.isMe, required this.author, required this.onChanged, required this.onDeleted});
  final Map<String, dynamic> post;
  final bool isMe;
  final Map<String, dynamic> author;
  final ValueChanged<Map<String, dynamic>> onChanged;
  final VoidCallback onDeleted;

  PopupMenuItem<String> _item(String value, IconData icon, String label, {Color? color}) => PopupMenuItem(
    value: value,
    child: Row(
      children: [
        Icon(icon, size: 20, color: color),
        const SizedBox(width: 12),
        Flexible(child: Text(label, style: TextStyle(color: color))),
      ],
    ),
  );

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final scheme = Theme.of(context).colorScheme;
    final name = author['displayName'] as String? ?? '';
    return PopupMenuButton<String>(
      key: ValueKey('postMenu:${post['id']}'),
      tooltip: 'Tuỳ chọn bài viết',
      icon: Icon(Icons.more_horiz_rounded, color: scheme.onSurfaceVariant),
      itemBuilder: (_) => isMe
          ? [
              _item('edit', Icons.edit_rounded, 'Sửa bài'),
              _item('checkIn', Icons.where_to_vote_rounded, post['checkIn'] is Map ? 'Đổi check-in' : 'Gắn check-in'),
              if (post['checkIn'] is Map) _item('unCheckIn', Icons.location_off_rounded, 'Gỡ check-in'),
              _item('del', Icons.delete_outline_rounded, 'Xoá bài', color: AppColors.expense),
            ]
          : [
              _item('report', Icons.flag_rounded, 'Báo cáo'),
              const PopupMenuDivider(),
              _item('block', Icons.block_rounded, 'Chặn người này', color: AppColors.expense),
            ],
      onSelected: (v) async {
        switch (v) {
          case 'edit':
            final updated = await Navigator.of(context).push<Map<String, dynamic>>(
              MaterialPageRoute(fullscreenDialog: true, builder: (_) => ComposePostPage(editing: post)),
            );
            if (updated != null) {
              ref.read(reactionStoreProvider).seedAll([updated]);
              onChanged(updated);
            }
          case 'checkIn':
            final c = await editPostCheckIn(context, post['id'] as String, (post['checkIn'] as Map?)?.cast<String, dynamic>());
            if (c != null) onChanged({...post, 'checkIn': c});
          case 'unCheckIn':
            if (!await confirm(context, 'Gỡ check-in khỏi bài?', message: 'Người xem bài sẽ không còn thấy địa điểm này.', ok: 'Gỡ', danger: true)) return;
            try {
              await ref.read(sharedPlacesProvider).removeCheckIn(post['id'] as String);
              onChanged({...post, 'checkIn': null});
            } catch (e) {
              if (context.mounted) showToast(context, e is ApiException ? e.message : 'Chưa gỡ được check-in', error: true);
            }
          case 'del':
            if (await confirm(context, 'Xoá bài viết?', danger: true, ok: 'Xoá')) {
              await ref.read(apiProvider).delete('/posts/${post['id']}');
              onDeleted();
            }
          case 'report':
            if (await reportContent(context, type: ReportTarget.post, id: post['id'] as String, userName: name)) onDeleted();
          case 'block':
            if (await blockUser(context, ref, userId: author['id'] as String, name: name)) onDeleted();
        }
      },
    );
  }
}

/// Nội dung dài: thu gọn còn [maxLines] dòng, nút "Xem thêm" / "Thu gọn" (chỉ hiện khi thực sự bị cắt).
class ExpandableText extends StatefulWidget {
  const ExpandableText(this.text, {super.key, this.style, this.maxLines = 8, this.onTap});
  final String text;
  final TextStyle? style;
  final int maxLines;

  /// Chạm vào đoạn chữ (không gồm nút Xem thêm).
  final VoidCallback? onTap;

  @override
  State<ExpandableText> createState() => _ExpandableTextState();
}

class _ExpandableTextState extends State<ExpandableText> {
  bool open = false;

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, box) {
      final style = DefaultTextStyle.of(context).style.merge(widget.style);
      final tp = TextPainter(
        text: TextSpan(text: widget.text, style: style),
        maxLines: widget.maxLines,
        textDirection: Directionality.of(context),
        textScaler: MediaQuery.textScalerOf(context),
      )..layout(maxWidth: box.maxWidth);
      final overflow = tp.didExceedMaxLines;
      tp.dispose();
      return Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          AnimatedSize(
            duration: const Duration(milliseconds: 220),
            curve: Curves.easeOutCubic,
            alignment: Alignment.topLeft,
            child: GestureDetector(
              behavior: HitTestBehavior.opaque,
              onTap: widget.onTap,
              child: Text(widget.text, style: widget.style, maxLines: open ? null : widget.maxLines, overflow: open ? null : TextOverflow.fade),
            ),
          ),
          if (overflow)
            TextButton(
              style: TextButton.styleFrom(padding: const EdgeInsets.symmetric(horizontal: 0, vertical: 4), minimumSize: const Size(48, 36)),
              onPressed: () => setState(() => open = !open),
              child: Text(open ? 'Thu gọn' : 'Xem thêm'),
            ),
        ],
      );
    },
  );
}

/// Hiển thị ảnh bài viết:
/// - 1 ảnh: khung theo tỷ lệ thật (không crop, không nền đen).
/// - ≥ 2 ảnh: collage lấp bề rộng card (2 chia đôi · 3 một lớn hai nhỏ · 4 lưới 2×2 · 5+ lưới 2×2 có nhãn +N), khe 3 dp,
///   ô cắt vừa (cover) và có kích thước cố định ngay từ đầu (ảnh tải xong không làm nhảy chiều cao).
/// - Chạm ảnh → trình xem đúng ảnh đó (tỷ lệ gốc, đúng thứ tự); chạm ô +N / "Xem tất cả" → mở rộng tại chỗ.
class PostPhotoGallery extends ConsumerStatefulWidget {
  const PostPhotoGallery({super.key, required this.ids, this.heroScope = 'feed', this.onTap});
  final List<String> ids;
  final String heroScope;
  final void Function(int index)? onTap;

  @override
  ConsumerState<PostPhotoGallery> createState() => _PostPhotoGalleryState();
}

class _PostPhotoGalleryState extends ConsumerState<PostPhotoGallery> {
  static final Map<String, double> _aspectCache = {};
  static const double _gap = 3.0;
  final Map<String, (ImageStream, ImageStreamListener)> _activeStreams = {};
  bool _expanded = false;

  @override
  void didUpdateWidget(PostPhotoGallery oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.heroScope != widget.heroScope) {
      _expanded = false;
    }
    if (!listEquals(oldWidget.ids, widget.ids)) {
      _disposeStreams();
    }
  }

  @override
  void dispose() {
    _disposeStreams();
    super.dispose();
  }

  void _disposeStreams() {
    for (final (stream, listener) in _activeStreams.values) {
      stream.removeListener(listener);
    }
    _activeStreams.clear();
  }

  String _cacheKey(String? uid, String fid) => '${uid ?? 'guest'}|$fid';

  void _measureAspect(String? uid, String fid, LocalStore store, ApiClient api) {
    final key = _cacheKey(uid, fid);
    if (_aspectCache.containsKey(key) || _activeStreams.containsKey(key)) return;
    final ImageProvider provider = store.hasLocalFile(fid) ? StoredImage(fid, store) : NetworkImage(api.fileUrl(fid), headers: api.fileHeaders);
    final stream = provider.resolve(ImageConfiguration.empty);
    late final ImageStreamListener listener;
    listener = ImageStreamListener(
      (info, _) {
        final w = info.image.width, h = info.image.height;
        if (w > 0 && h > 0) {
          if (_aspectCache.length >= 400) _aspectCache.remove(_aspectCache.keys.first);
          _aspectCache[key] = w / h;
          if (mounted) setState(() {});
        }
        _activeStreams.remove(key);
        stream.removeListener(listener);
      },
      onError: (_, _) {
        _activeStreams.remove(key);
        stream.removeListener(listener);
      },
    );
    _activeStreams[key] = (stream, listener);
    stream.addListener(listener);
  }

  @override
  Widget build(BuildContext context) {
    final ids = widget.ids;
    if (ids.isEmpty) return const SizedBox.shrink();
    final scheme = Theme.of(context).colorScheme;
    final store = ref.read(storeProvider);
    final api = ref.read(apiProvider);
    final uid = ref.watch(sessionProvider.select((s) => s.userId));
    // Màu nền ô trung tính theo theme/card — không dùng nền đen cố định.
    final cellBg = scheme.surfaceContainerLow.withValues(alpha: 0.7);
    final vpH = MediaQuery.sizeOf(context).height;

    final visibleLimit = _expanded ? ids.length : PostPhotoLayoutResolver.defaultPreviewLimit.clamp(1, ids.length);
    for (var i = 0; i < visibleLimit; i++) {
      final fid = ids[i];
      ref.watch(storeProvider.select((s) => s.hasLocalFile(fid)));
    }
    // Chỉ bài MỘT ảnh cần tỷ lệ thật; collage có ô cố định → không đo (nhẹ hơn, không dựng lại khi ảnh tải xong)
    if (ids.length == 1) _measureAspect(uid, ids.first, store, api);

    final ratios = [for (final fid in ids) _aspectCache[_cacheKey(uid, fid)]];

    void open(int i) {
      if (widget.onTap != null) {
        widget.onTap!(i);
      } else {
        openGallery(context, ids, i);
      }
    }

    final collage = ids.length >= 2;
    final radius = collage ? 6.0 : 10.0;

    Widget buildSlot(PostPhotoSlot slot, int hiddenCount) {
      final fid = ids[slot.index];
      final showMore = slot.isLastPreview && hiddenCount > 0;
      return SizedBox(
        key: ValueKey('photoSlot:${slot.index}'),
        width: slot.width,
        height: slot.height,
        child: Semantics(
          button: true,
          label: showMore ? 'Ảnh ${slot.index + 1}, còn $hiddenCount ảnh nữa. Xem tất cả' : 'Ảnh ${slot.index + 1} trên ${ids.length}',
          excludeSemantics: true,
          child: Pressable(
            // Ô +N: mở rộng xem tất cả tại chỗ; ô thường: trình xem đúng ảnh
            onTap: showMore ? () => setState(() => _expanded = true) : () => open(slot.index),
            child: ClipRRect(
              borderRadius: BorderRadius.circular(radius),
              child: Container(
                color: cellBg, // placeholder cùng kích thước ô trong lúc tải / khi lỗi
                child: Stack(
                  fit: StackFit.expand,
                  children: [
                    Hero(
                      tag: 'post-photo-${widget.heroScope}-$fid-${slot.index}',
                      child: FileImage2(fid, fit: collage ? BoxFit.cover : BoxFit.contain, radius: radius),
                    ),
                    if (showMore)
                      ColoredBox(
                        color: Colors.black.withValues(alpha: 0.45),
                        child: Center(
                          child: Text(
                            '+$hiddenCount',
                            style: const TextStyle(fontSize: 26, fontWeight: FontWeight.w800, color: Colors.white),
                          ),
                        ),
                      ),
                  ],
                ),
              ),
            ),
          ),
        ),
      );
    }

    return LayoutBuilder(
      builder: (context, box) {
        final w = box.maxWidth.isFinite ? box.maxWidth : 340.0;
        final plan = PostPhotoLayoutResolver.resolve(
          availableWidth: w,
          viewportHeight: vpH,
          ratios: ratios,
          gap: _gap,
          expanded: _expanded,
        );

        return Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            for (var bi = 0; bi < plan.bands.length; bi++) ...[
              if (bi > 0) const SizedBox(height: _gap),
              (() {
                final band = plan.bands[bi];
                if (band.isSplit) {
                  return Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      buildSlot(band.slots.first, 0),
                      const SizedBox(width: _gap),
                      Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          buildSlot(band.splitRight[0], 0),
                          const SizedBox(height: _gap),
                          buildSlot(band.splitRight[1], 0),
                        ],
                      ),
                    ],
                  );
                }
                if (band.slots.length == 1) {
                  return Align(
                    alignment: Alignment.center,
                    child: buildSlot(band.slots.first, plan.hiddenCount),
                  );
                }
                return Row(
                  children: [
                    for (var si = 0; si < band.slots.length; si++) ...[
                      if (si > 0) const SizedBox(width: _gap),
                      buildSlot(band.slots[si], plan.hiddenCount),
                    ],
                  ],
                );
              })(),
            ],
            if (ids.length > PostPhotoLayoutResolver.defaultPreviewLimit) ...[
              const SizedBox(height: 6),
              Align(
                alignment: Alignment.centerLeft,
                child: TextButton.icon(
                  style: TextButton.styleFrom(
                    visualDensity: VisualDensity.compact,
                    padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                  ),
                  onPressed: () => setState(() => _expanded = !_expanded),
                  icon: Icon(_expanded ? Icons.expand_less_rounded : Icons.expand_more_rounded, size: 18),
                  label: Text(_expanded ? 'Thu gọn' : 'Xem tất cả ${ids.length} ảnh'),
                ),
              ),
            ],
          ],
        );
      },
    );
  }
}

class _CommentsSheet extends ConsumerStatefulWidget {
  const _CommentsSheet({required this.postId, required this.onAdded});
  final String postId;
  final VoidCallback onAdded;

  @override
  ConsumerState<_CommentsSheet> createState() => _CommentsSheetState();
}

class _CommentsSheetState extends ConsumerState<_CommentsSheet> {
  // Giải phóng tài nguyên khi đóng màn (tránh tích tụ khi mở/đóng nhiều lần)
  @override
  void dispose() {
    text.dispose();
    super.dispose();
  }

  List<Map<String, dynamic>>? items;
  String? loadError;

  /// Bình luận đang gửi / gửi lỗi (giữ nguyên nội dung, thử lại cùng Id → máy chủ không tạo trùng).
  final List<({String id, String content, bool failed})> pending = [];
  final text = TextEditingController();

  @override
  void initState() {
    super.initState();
    _load();
  }

  /// Bình luận đã gửi thành công trong lần mở bảng này — danh sách tải về (bắt đầu trước khi gửi xong) thiếu chúng thì vẫn giữ.
  final _sent = <String, Map<String, dynamic>>{};

  Future<void> _load() async {
    setState(() => loadError = null);
    try {
      final r = await ref.read(apiProvider).get<List<dynamic>>('/posts/${widget.postId}/comments');
      if (!mounted) return;
      final server = r.cast<Map<String, dynamic>>();
      final ids = {for (final c in server) c['id']};
      setState(() {
        // Mỗi bình luận chỉ một lần: bản máy chủ thắng; bản vừa gửi chưa có trong danh sách → nối cuối
        items = [...server, ..._sent.values.where((c) => !ids.contains(c['id']))];
        // Đang gửi mà máy chủ đã có (gửi lại cùng Id) → bỏ dòng "đang gửi"; dòng lỗi giữ để người dùng quyết định
        pending.removeWhere((p) => !p.failed && ids.contains(p.id));
      });
    } on ApiException catch (e) {
      if (mounted) setState(() => loadError = e.offline ? 'Đang offline, chưa tải được bình luận' : e.message);
    }
  }

  void _submit() {
    final content = text.text.trim();
    if (content.isEmpty) return;
    final n = graphemeLength(content);
    if (n > PublicLimits.current.commentMaxChars) {
      showToast(context, overLimitMessage('Bình luận', n, PublicLimits.current.commentMaxChars), error: true); // giữ nguyên chữ trong ô
      return;
    }
    Haptic.lightImpact();
    text.clear();
    _send((id: newId(), content: content, failed: false));
  }

  Future<void> _send(({String id, String content, bool failed}) c) async {
    setState(() {
      pending.removeWhere((p) => p.id == c.id);
      pending.add((id: c.id, content: c.content, failed: false));
    });
    try {
      final r = await ref.read(apiProvider).post<Map<String, dynamic>>('/posts/${widget.postId}/comments', {'id': c.id, 'content': c.content});
      if (!mounted) return;
      final isNew = !_sent.containsKey(r['id']);
      _sent[r['id'] as String] = r;
      setState(() {
        pending.removeWhere((p) => p.id == c.id);
        if (!(items ?? const []).any((x) => x['id'] == r['id'])) items = [...?items, r];
      });
      if (isNew) widget.onAdded();
    } on ApiException catch (e) {
      if (!mounted) return;
      setState(() {
        final i = pending.indexWhere((p) => p.id == c.id);
        if (i >= 0) pending[i] = (id: c.id, content: c.content, failed: true);
      });
      showToast(context, e.offline ? 'Đang offline — bình luận chưa gửi, bấm Thử lại' : e.message, error: true);
    }
  }

  Widget _commentTile(Map<String, dynamic> c, String? me) {
    final a = (c['author'] as Map).cast<String, dynamic>();
    return ListTile(
      key: ValueKey(c['id']),
      onLongPress: a['id'] == me
          ? null
          : () async {
              final hide = await showContentActions(
                context,
                ref,
                type: ReportTarget.comment,
                id: c['id'] as String,
                userId: a['id'] as String,
                userName: a['displayName'] as String,
              );
              if (hide && mounted) setState(() => items = [...?items]..removeWhere((x) => x['id'] == c['id']));
            },
      leading: UserAvatar(a, radius: 16),
      title: Text(a['displayName'] as String? ?? '', style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 13)),
      subtitle: Text(c['content'] as String),
      trailing: Text(Fmt.relative(DateTime.parse(c['createdAt'] as String).toLocal()), style: const TextStyle(fontSize: 11)),
    );
  }

  Widget _pendingTile(({String id, String content, bool failed}) p, Map<String, dynamic>? me, ColorScheme scheme) => ListTile(
    key: ValueKey('pending-${p.id}'),
    leading: UserAvatar(me ?? const {}, radius: 16),
    title: Text(p.content),
    subtitle: p.failed
        ? Wrap(
            crossAxisAlignment: WrapCrossAlignment.center,
            spacing: 4,
            children: [
              const Text('Chưa gửi được', style: TextStyle(color: AppColors.expense, fontSize: 12)),
              TextButton(onPressed: () => _send(p), child: const Text('Thử lại')),
              TextButton(
                onPressed: () => setState(() {
                  pending.removeWhere((x) => x.id == p.id);
                  text.text = p.content;
                }),
                child: const Text('Sửa'),
              ),
            ],
          )
        : Text('Đang gửi...', style: TextStyle(fontSize: 12, color: scheme.onSurfaceVariant)),
  );

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final session = ref.read(sessionProvider);
    final mq = MediaQuery.of(context);
    final inset = mq.viewInsets.bottom;
    // Khung cố định 70% màn; bàn phím mở thì co lại vừa phần còn trống (không tràn, ô gửi luôn ngay trên bàn phím)
    final height = math.min(mq.size.height * 0.7, math.max(160.0, mq.size.height - inset - mq.padding.top - 12));
    final reduced = Motion.of(context);
    final list = items;
    final shownPending = [
      for (final p in pending)
        if (!(list ?? const []).any((c) => c['id'] == p.id)) p,
    ];

    // Vùng nội dung: skeleton → danh sách / trống / lỗi chuyển nhẹ ở MỨC VÙNG (không chạy từng dòng, không phát lại khi cuộn)
    final Widget body;
    final String bodyKey;
    if (loadError != null && list == null) {
      bodyKey = 'error';
      body = EmptyState(
        icon: Icons.cloud_off_rounded,
        title: 'Chưa tải được bình luận',
        subtitle: loadError,
        action: FilledButton.tonalIcon(onPressed: _load, icon: const Icon(Icons.refresh_rounded), label: const Text('Thử lại')),
      );
    } else if (list == null) {
      bodyKey = 'loading';
      body = const SkeletonList();
    } else if (list.isEmpty && shownPending.isEmpty) {
      bodyKey = 'empty';
      body = const EmptyState(icon: Icons.chat_bubble_outline_rounded, title: 'Chưa có bình luận', subtitle: 'Hãy là người đầu tiên bình luận');
    } else {
      bodyKey = 'list';
      // Dựng theo vùng nhìn thấy: bài nhiều bình luận vẫn mở nhanh
      body = ListView.builder(
        key: const PageStorageKey('comments'),
        keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
        itemCount: list.length + shownPending.length,
        itemBuilder: (c, i) => i < list.length ? _commentTile(list[i], session.userId) : _pendingTile(shownPending[i - list.length], session.user, scheme),
      );
    }

    return Padding(
      padding: EdgeInsets.only(bottom: inset),
      child: SizedBox(
        height: height,
        child: Column(
          children: [
            const Padding(
              padding: EdgeInsets.only(top: 12, bottom: 4),
              child: Text('Bình luận', style: TextStyle(fontWeight: FontWeight.w700, fontSize: 17)),
            ),
            Expanded(
              child: AnimatedSwitcher(
                duration: reduced ? const Duration(milliseconds: 120) : const Duration(milliseconds: 200),
                switchInCurve: Curves.easeOutCubic,
                switchOutCurve: Curves.easeInCubic,
                layoutBuilder: (cur, prev) => Stack(fit: StackFit.expand, children: [...prev, ?cur]),
                transitionBuilder: (c, a) => FadeTransition(
                  opacity: a,
                  child: reduced
                      ? c
                      : SlideTransition(
                          position: Tween(begin: const Offset(0, 0.02), end: Offset.zero).animate(a),
                          child: c,
                        ),
                ),
                child: KeyedSubtree(key: ValueKey(bodyKey), child: body),
              ),
            ),
            SafeArea(
              top: false,
              minimum: const EdgeInsets.only(bottom: 4),
              child: Padding(
                padding: const EdgeInsets.fromLTRB(12, 8, 12, 8),
                child: Row(
                  children: [
                    Expanded(
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          TextField(
                            key: const ValueKey('commentInput'),
                            controller: text,
                            minLines: 1,
                            maxLines: 4,
                            textInputAction: TextInputAction.newline,
                            decoration: const InputDecoration(hintText: 'Viết bình luận...'),
                          ),
                          LimitCounter(controller: text, maxOf: (l) => l.commentMaxChars, showFrom: 1, padding: const EdgeInsets.only(top: 2, right: 6)),
                        ],
                      ),
                    ),
                    const SizedBox(width: 6),
                    IconButton.filled(tooltip: 'Gửi', onPressed: list == null ? null : _submit, icon: const Icon(Icons.send_rounded)),
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// Soạn bài viết: chữ + ảnh, quyền xem, gắn lịch trình / hũ, tag bạn. Offline → xếp hàng đăng sau.
class ComposePostPage extends ConsumerStatefulWidget {
  const ComposePostPage({super.key, this.eventId, this.jarId, this.editing});
  final String? eventId;
  final String? jarId;

  /// Bài đã đăng cần sửa (PostDto). Có → chế độ sửa: điền sẵn, không dùng bản nháp, "Lưu" gửi PUT, trả bài mới khi đóng.
  final Map<String, dynamic>? editing;

  @override
  ConsumerState<ComposePostPage> createState() => _ComposePostPageState();
}

class _ComposePostPageState extends ConsumerState<ComposePostPage> {
  // Giải phóng tài nguyên khi đóng màn (tránh tích tụ khi mở/đóng nhiều lần)
  @override
  void dispose() {
    _locGen++; // bỏ mọi kết quả vị trí đang chờ
    content.dispose();
    location.dispose();
    super.dispose();
  }

  final content = TextEditingController();
  final location = TextEditingController();
  String? feeling;
  int visibility = 1;
  List<String> photos = [];
  Set<String> audience = {};
  Set<String> tags = {};
  List<Map<String, dynamic>> friends = [];

  /// Tài khoản mở màn này (bản nháp / cài đặt theo tài khoản).
  late final String? _owner = ref.read(sessionProvider).userId;

  /// Đã bấm Đăng (khoá nút, chống bấm hai lần).
  bool _sending = false;

  /// Thông báo bản nháp vừa được khôi phục (null = không có).
  String? _restored;

  // ---- Vị trí: chỉ gợi ý tên khu vực; người dùng phải bấm chọn mới vào bài. Không bao giờ tự điền / ghi đè chữ đã nhập.
  int _locGen = 0;
  bool _locBusy = false;
  String? _locMessage;
  bool _locNeedsPermission = false;
  bool _locBlocked = false;
  List<String> _placeSuggestions = const [];

  bool get _hasPrefill => widget.eventId != null || widget.jarId != null;

  PostDraft get _draft => PostDraft(
    content: content.text,
    photos: photos,
    visibility: visibility,
    audience: audience.toList(),
    tags: tags.toList(),
    location: location.text.trim().isEmpty ? null : location.text.trim(),
    feeling: feeling,
  );

  bool get _isEdit => widget.editing != null;

  /// Chế độ sửa: tóm tắt giá trị ban đầu để biết đã đổi gì chưa.
  String? _editSig0;
  String get _editSig => jsonEncode([content.text.trim(), photos, visibility, audience.toList()..sort(), tags.toList()..sort(), location.text.trim(), feeling]);

  bool get _dirty => _isEdit ? _editSig != _editSig0 : !_draft.isEmpty;

  void _applyDraft(PostDraft d) {
    content.text = d.content;
    photos = [...d.photos];
    visibility = d.visibility;
    audience = {...d.audience};
    tags = {...d.tags};
    location.text = d.location ?? '';
    feeling = d.feeling;
  }

  @override
  void initState() {
    super.initState();
    final store = ref.read(storeProvider);
    final ed = widget.editing;
    if (ed != null) {
      content.text = ed['content'] as String? ?? '';
      photos = ((ed['photoFileIds'] as List?) ?? const []).cast<String>().toList();
      visibility = (ed['visibility'] as num?)?.toInt() ?? 1;
      audience = ((ed['audienceIds'] as List?) ?? const []).cast<String>().toSet();
      tags = {for (final t in (ed['tagged'] as List?) ?? const []) (t as Map)['id'] as String};
      location.text = ed['location'] as String? ?? '';
      feeling = ed['feeling'] as String?;
      _editSig0 = _editSig;
      WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _loadFriends();
    });
      return;
    }
    // Bản nháp của đúng tài khoản này (bài tạo từ lịch trình / hũ có nội dung sẵn thì không đè).
    final draft = _hasPrefill ? null : PostDrafts.load(store, _owner);
    if (draft != null) {
      final failed = PostDrafts.failed(store, draft);
      if (draft.pendingId == null || failed) {
        _applyDraft(draft);
        _restored = failed ? 'Bài trước chưa đăng được — đã khôi phục để bạn sửa và đăng lại' : 'Đã khôi phục bản nháp';
        if (failed) PostDrafts.save(store, _owner, draft.withPending(null));
      }
    }
    final ev = store.get(E.events, widget.eventId);
    if (ev != null) {
      final e = EventRec(ev);
      content.text = '${e.title} ✨';
      location.text = e.location ?? '';
      photos = store.all(E.eventPhotos).map(EventPhoto.new).where((p) => p.eventId == e.id).map((p) => p.fileId).take(10).toList();
    }
    final jar = store.get(E.savingsJars, widget.jarId);
    if (jar != null) {
      final f = ref.read(financeProvider);
      final j = Jar(jar);
      content.text = 'Hũ "${j.name}" đã được ${f.money(f.jarSaved(j.id), j.currencyCode)} / ${f.money(j.target, j.currencyCode)} 💪';
    }
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _loadFriends();
    });
    // Tự gợi ý vị trí: chỉ khi người dùng đã BẬT trong cài đặt, bài MỚI, chưa có địa điểm, và quyền đã cấp sẵn (không tự xin quyền).
    if (location.text.trim().isEmpty && PostLocationPrefs.autoSuggest(store, _owner)) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _locate(auto: true);
      });
    }
  }

  void _loadFriends() {
    ref.read(friendsProvider).ensureFriends().then((list) {
      if (mounted) setState(() => friends = list);
    });
  }

  /// Lấy gợi ý vị trí. [auto] = tự chạy khi mở màn: chưa có quyền thì chỉ giải thích, không bật hộp thoại xin quyền.
  Future<void> _locate({bool auto = false}) async {
    final locator = ref.read(placeLocatorProvider);
    final gen = ++_locGen;
    setState(() {
      _locBusy = true;
      _locMessage = null;
      _locNeedsPermission = false;
      _locBlocked = false;
    });
    bool stale() => !mounted || gen != _locGen;
    var perm = await locator.status();
    if (stale()) return;
    if (perm == LocPerm.denied && !auto) {
      perm = await locator.request(); // người dùng vừa bấm "Lấy vị trí hiện tại" = đồng ý được hỏi quyền
      if (stale()) return;
    }
    if (perm != LocPerm.granted) {
      setState(() {
        _locBusy = false;
        _locNeedsPermission = perm == LocPerm.denied;
        _locBlocked = perm == LocPerm.deniedForever;
        _locMessage = switch (perm) {
          LocPerm.serviceOff => placeFailureText(PlaceFailure.serviceOff),
          LocPerm.deniedForever => placeFailureText(PlaceFailure.deniedForever),
          _ => 'Cho phép truy cập vị trí khi dùng app để gợi ý tên khu vực. Bạn vẫn có thể nhập tay.',
        };
      });
      return;
    }
    final r = await locator.lookup();
    if (stale()) return; // đã đóng màn / đổi tài khoản / xoá địa điểm → bỏ kết quả cũ
    setState(() {
      _locBusy = false;
      _placeSuggestions = r.suggestions;
      _locMessage = r.failure == null ? null : placeFailureText(r.failure!);
    });
  }

  /// Người dùng chọn một gợi ý → mới đưa vào bài.
  void _usePlace(String s) {
    Haptic.selectionClick();
    _locGen++;
    setState(() {
      location.text = s;
      _placeSuggestions = const [];
      _locBusy = false;
      _locMessage = null;
    });
  }

  void _clearPlace() {
    _locGen++; // đang lấy vị trí thì bỏ, không tự điền lại
    setState(() {
      location.clear();
      _placeSuggestions = const [];
      _locBusy = false;
      _locMessage = null;
    });
  }

  /// Thoát: có nội dung → hỏi Lưu nháp / Bỏ bài / Tiếp tục viết.
  Future<void> _close() async {
    if (_sending) return;
    final store = ref.read(storeProvider);
    if (_isEdit) {
      // Sửa bài: không có bản nháp — chưa đổi thì đóng, đã đổi thì hỏi bỏ thay đổi.
      if (_dirty && !await confirm(context, 'Bỏ thay đổi?', message: 'Bài viết giữ nguyên như trước khi sửa.', ok: 'Bỏ thay đổi', danger: true)) return;
      _editSig0 = _editSig; // cho phép rời trang (PopScope)
      if (mounted) Navigator.of(context).pop();
      return;
    }
    if (!_dirty) {
      PostDrafts.clear(store, _owner);
      if (mounted) Navigator.of(context).pop();
      return;
    }
    final choice = await showModalBottomSheet<String>(
      context: context,
      showDragHandle: true,
      sheetAnimationStyle: kSheetAnim,
      builder: (c) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            const Padding(
              padding: EdgeInsets.fromLTRB(20, 0, 20, 8),
              child: Text('Bạn muốn làm gì với bài đang viết?', style: TextStyle(fontSize: 17, fontWeight: FontWeight.w800)),
            ),
            ListTile(
              leading: const Icon(Icons.save_outlined),
              title: const Text('Lưu bản nháp'),
              subtitle: const Text('Mở lại lần sau để viết tiếp. Chỉ lưu trên máy này.'),
              onTap: () => Navigator.pop(c, 'save'),
            ),
            ListTile(
              leading: const Icon(Icons.delete_outline_rounded, color: AppColors.expense),
              title: const Text('Bỏ bài viết', style: TextStyle(color: AppColors.expense)),
              onTap: () => Navigator.pop(c, 'discard'),
            ),
            ListTile(leading: const Icon(Icons.edit_rounded), title: const Text('Tiếp tục viết'), onTap: () => Navigator.pop(c)),
            const SizedBox(height: 8),
          ],
        ),
      ),
    );
    if (!mounted || choice == null) return;
    if (choice == 'save') {
      PostDrafts.save(store, _owner, _draft);
      showToast(context, 'Đã lưu bản nháp');
    } else {
      PostDrafts.clear(store, _owner);
    }
    Navigator.of(context).pop();
  }

  Future<void> _discardDraft() async {
    if (!await confirm(context, 'Bỏ bản nháp?', message: 'Nội dung, ảnh và địa điểm đang soạn sẽ bị xoá khỏi máy này.', ok: 'Bỏ nháp', danger: true)) return;
    PostDrafts.clear(ref.read(storeProvider), _owner);
    _locGen++;
    setState(() {
      _applyDraft(const PostDraft());
      _restored = null;
      _placeSuggestions = const [];
    });
  }

  static const _feelings = [
    ('😄', 'vui vẻ'),
    ('🥰', 'hạnh phúc'),
    ('🤩', 'hào hứng'),
    ('😌', 'thư giãn'),
    ('🙏', 'biết ơn'),
    ('😋', 'ngon miệng'),
    ('😪', 'mệt mỏi'),
    ('😢', 'buồn'),
  ];
  static const _audiences = [
    (1, Icons.public_rounded, 'Bạn bè', 'Tất cả bạn bè của bạn'),
    (2, Icons.lock_rounded, 'Chỉ mình tôi', 'Không ai khác thấy bài này'),
    (3, Icons.group_rounded, 'Chọn người', 'Chỉ những người bạn chọn'),
  ];

  /// Khối đang mở trong phần "Thêm vào bài viết": 'feel' / 'place' / null.
  String? panel;

  bool get _canPost => content.text.trim().isNotEmpty || photos.isNotEmpty;

  /// Tổng byte các ảnh MỚI (còn chờ tải lên) của bài — ảnh đã có trên máy chủ do máy chủ tự cộng.
  int get _newPhotoBytes => photos.fold(0, (s, id) => s + (ref.read(storeProvider).uploadSize(id) ?? 0));

  /// Lý do chưa gửi được theo giới hạn công khai (null = hợp lệ). Không cắt chữ / bỏ ảnh thay người dùng.
  String? get _limitProblem {
    final l = PublicLimits.current;
    final n = graphemeLength(content.text.trim());
    if (n > l.postMaxChars) return overLimitMessage('Bài viết', n, l.postMaxChars);
    final loc = graphemeLength(location.text.trim());
    if (loc > l.postLocationMaxChars) return overLimitMessage('Địa điểm', loc, l.postLocationMaxChars);
    if (photos.length > l.postMaxPhotos) return 'Bài viết tối đa ${l.postMaxPhotos} ảnh — hãy bỏ bớt ${photos.length - l.postMaxPhotos} ảnh';
    if (_newPhotoBytes > l.postMaxPhotoBytes) return 'Tổng dung lượng ảnh vượt ${l.postMaxPhotoBytes ~/ (1024 * 1024)} MB — hãy bỏ bớt ảnh';
    return null;
  }

  bool _blockedByLimits() {
    final p = _limitProblem;
    if (p == null) return false;
    showToast(context, p, error: true);
    return true;
  }

  Future<Set<String>> _pickFriends(String title, Set<String> initial) async {
    final selected = {...initial};
    await showModalBottomSheet(
      sheetAnimationStyle: kSheetAnim,
      context: context,
      isScrollControlled: true,
      builder: (c) => StatefulBuilder(
        builder: (c, set) => DraggableScrollableSheet(
          expand: false,
          initialChildSize: 0.55,
          maxChildSize: 0.9,
          builder: (c, sc) => Column(
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(20, 4, 12, 8),
                child: Row(
                  children: [
                    Expanded(
                      child: Text(title, style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w800)),
                    ),
                    FilledButton(onPressed: () => Navigator.pop(c), child: Text(selected.isEmpty ? 'Xong' : 'Xong · ${selected.length}')),
                  ],
                ),
              ),
              Expanded(
                child: friends.isEmpty
                    ? const EmptyState(icon: Icons.group_off_rounded, title: 'Chưa có bạn bè', subtitle: 'Hoặc đang offline')
                    : ListView(
                        controller: sc,
                        padding: const EdgeInsets.fromLTRB(12, 0, 12, 24),
                        children: [
                          for (final (i, f) in friends.indexed)
                            Pressable(
                              scale: 0.98,
                              onTap: () {
                                Haptic.selectionClick();
                                set(() => selected.contains(f['id']) ? selected.remove(f['id']) : selected.add(f['id'] as String));
                              },
                              child: AnimatedContainer(
                                duration: const Duration(milliseconds: 220),
                                curve: Curves.easeOutCubic,
                                margin: const EdgeInsets.only(bottom: 6),
                                padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
                                decoration: BoxDecoration(
                                  color: selected.contains(f['id']) ? Theme.of(c).colorScheme.primary.withValues(alpha: 0.12) : Colors.transparent,
                                  borderRadius: BorderRadius.circular(AppRadius.md),
                                ),
                                child: Row(
                                  children: [
                                    UserAvatar(f),
                                    const SizedBox(width: 12),
                                    Expanded(
                                      child: Text(f['displayName'] as String? ?? '', style: const TextStyle(fontWeight: FontWeight.w700)),
                                    ),
                                    AnimatedSwitcher(
                                      duration: const Duration(milliseconds: 200),
                                      transitionBuilder: (w, a) => ScaleTransition(scale: a, child: w),
                                      child: Icon(
                                        selected.contains(f['id']) ? Icons.check_circle_rounded : Icons.radio_button_unchecked_rounded,
                                        key: ValueKey(selected.contains(f['id'])),
                                        color: selected.contains(f['id']) ? Theme.of(c).colorScheme.primary : Theme.of(c).colorScheme.outline,
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                            ).stagger(i),
                        ],
                      ),
              ),
            ],
          ),
        ),
      ),
    );
    return selected;
  }

  Future<void> _pickAudience() async {
    final v = await showModalBottomSheet<int>(
      sheetAnimationStyle: kSheetAnim,
      context: context,
      builder: (c) {
        final scheme = Theme.of(c).colorScheme;
        return SafeArea(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(16, 4, 16, 16),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                const Text('Ai có thể xem bài viết?', style: TextStyle(fontSize: 18, fontWeight: FontWeight.w800)),
                const SizedBox(height: 12),
                for (final (val, icon, title, sub) in _audiences)
                  Padding(
                    padding: const EdgeInsets.only(bottom: 8),
                    child: Pressable(
                      scale: 0.98,
                      onTap: () => Navigator.pop(c, val),
                      child: Container(
                        padding: const EdgeInsets.all(12),
                        decoration: BoxDecoration(
                          color: visibility == val ? scheme.primary.withValues(alpha: 0.12) : scheme.surfaceContainerHighest.withValues(alpha: 0.4),
                          borderRadius: BorderRadius.circular(AppRadius.md),
                          border: Border.all(color: visibility == val ? scheme.primary : Colors.transparent, width: 1.5),
                        ),
                        child: Row(
                          children: [
                            Container(
                              width: 42,
                              height: 42,
                              decoration: BoxDecoration(color: scheme.primary.withValues(alpha: 0.16), borderRadius: BorderRadius.circular(14)),
                              child: Icon(icon, color: scheme.primary),
                            ),
                            const SizedBox(width: 12),
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(title, style: const TextStyle(fontWeight: FontWeight.w800)),
                                  Text(sub, style: TextStyle(fontSize: 12, color: scheme.onSurfaceVariant)),
                                ],
                              ),
                            ),
                            if (visibility == val) Icon(Icons.check_circle_rounded, color: scheme.primary),
                          ],
                        ),
                      ),
                    ),
                  ),
              ],
            ),
          ),
        );
      },
    );
    if (v == null) return;
    if (v == 3) {
      final sel = await _pickFriends('Ai được xem?', audience);
      if (sel.isEmpty) return;
      setState(() => audience = sel);
    }
    setState(() => visibility = v);
  }

  /// Lưu bài đang sửa: đẩy ảnh mới lên trước rồi PUT; thành công → đóng và trả bài mới. Lỗi / offline → ở lại, giữ nội dung.
  Future<void> _saveEdit() async {
    if (!_canPost || _sending || _blockedByLimits()) return;
    if (!_dirty) {
      Navigator.of(context).pop();
      return;
    }
    setState(() => _sending = true);
    try {
      await ref.read(syncProvider).uploadOnly(photos.toSet());
      final res = await ref.read(apiProvider).put<Map<String, dynamic>>('/posts/${widget.editing!['id']}', {
        'content': content.text.trim(),
        'visibility': visibility,
        'audienceIds': visibility == 3 ? audience.toList() : <String>[],
        'tagIds': tags.toList(),
        'photoFileIds': photos,
        'location': location.text.trim().isEmpty ? null : location.text.trim(),
        'feeling': feeling,
      });
      if (!mounted) return;
      Haptic.lightImpact();
      showToast(context, 'Đã cập nhật bài viết');
      Navigator.of(context).pop(res);
    } catch (e) {
      if (!mounted) return;
      setState(() => _sending = false);
      showToast(
        context,
        e is ApiException ? (e.offline ? 'Đang offline — kết nối mạng rồi lưu lại' : e.message) : 'Chưa lưu được bài viết',
        error: true,
      );
    }
  }

  void _submit() {
    if (_isEdit) {
      _saveEdit();
      return;
    }
    if (!_canPost || _sending || _blockedByLimits()) return;
    setState(() => _sending = true);
    final store = ref.read(storeProvider);
    final id = newId(); // Id do máy sinh: gửi lại / retry không tạo bài trùng (máy chủ idempotent theo Id)
    // Giữ bản nháp kèm mã bài cho tới khi gửi xong: máy chủ từ chối (vd ảnh lỗi) → mở lại vẫn còn nội dung, ảnh, thứ tự.
    PostDrafts.save(store, _owner, _draft.withPending(id));
    store.enqueue('post', {
      'id': id,
      'content': content.text.trim(),
      'visibility': visibility,
      'audienceIds': audience.toList(),
      'tagIds': tags.toList(),
      'photoFileIds': photos,
      'eventId': widget.eventId,
      'jarId': widget.jarId,
      'location': location.text.trim().isEmpty ? null : location.text.trim(),
      'feeling': feeling,
    });
    ref.read(syncProvider).schedule(const Duration(milliseconds: 100));
    Haptic.lightImpact();
    showToast(context, 'Đang đăng bài...');
    Navigator.of(context).pop();
  }

  Future<void> _addPhotos() async {
    final ids = await pickPhotos(context, ref, limit: PublicLimits.current.postMaxPhotos - photos.length);
    if (ids.isNotEmpty) setState(() => photos = [...photos, ...ids.where((i) => !photos.contains(i))]);
  }

  /// Dải ảnh xem trước: nhấn giữ kéo để đổi thứ tự, nút × để bỏ, nút + để thêm. Thứ tự ở đây = thứ tự đăng.
  Widget _photoStrip(ColorScheme scheme) => SizedBox(
    height: 104,
    child: ReorderableListView.builder(
      scrollDirection: Axis.horizontal,
      buildDefaultDragHandles: false,
      padding: const EdgeInsets.only(top: 4),
      itemCount: photos.length,
      onReorder: (from, to) => setState(() {
        if (to > from) to--;
        final p = photos.removeAt(from);
        photos.insert(to, p);
      }),
      footer: Padding(
        padding: const EdgeInsets.only(left: 4),
        child: Semantics(
          button: true,
          label: 'Thêm ảnh',
          child: Pressable(
            onTap: _addPhotos,
            child: Container(
              width: 96,
              height: 96,
              decoration: BoxDecoration(color: scheme.surfaceContainerHighest.withValues(alpha: 0.6), borderRadius: BorderRadius.circular(12)),
              child: Icon(Icons.add_photo_alternate_rounded, color: scheme.primary),
            ),
          ),
        ),
      ),
      itemBuilder: (c, i) {
        final id = photos[i];
        return ReorderableDelayedDragStartListener(
          key: ValueKey(id),
          index: i,
          child: Semantics(
            label: 'Ảnh ${i + 1} trên ${photos.length}. Nhấn giữ rồi kéo để đổi thứ tự',
            child: Padding(
              padding: const EdgeInsets.only(right: 8),
              child: Stack(
                children: [
                  Pressable(
                    onTap: () => openGallery(context, photos, i),
                    child: SizedBox(width: 96, height: 96, child: FileImage2(id)),
                  ),
                  Positioned(left: 4, top: 4, child: UploadStatusBadge(id)),
                  Positioned(
                    left: 4,
                    bottom: 4,
                    child: Container(
                      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 1),
                      decoration: BoxDecoration(color: Colors.black54, borderRadius: BorderRadius.circular(99)),
                      child: Text('${i + 1}', style: const TextStyle(color: Colors.white, fontSize: 11, fontWeight: FontWeight.w700)),
                    ),
                  ),
                  Positioned(
                    right: 2,
                    top: 2,
                    child: IconButton(
                      tooltip: 'Bỏ ảnh ${i + 1}',
                      visualDensity: VisualDensity.compact,
                      style: IconButton.styleFrom(backgroundColor: Colors.black54, foregroundColor: Colors.white, minimumSize: const Size(28, 28)),
                      onPressed: () => setState(() => photos.removeAt(i)),
                      icon: const Icon(Icons.close_rounded, size: 16),
                    ),
                  ),
                ],
              ),
            ),
          ),
        );
      },
    ),
  );

  Widget _composePhotoPreview(ColorScheme scheme) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      _photoStrip(scheme),
      Padding(
        padding: const EdgeInsets.only(top: 4),
        // Máy chủ đổi trần lúc đang soạn → bộ đếm cập nhật ngay (bản nháp, ảnh giữ nguyên; nút Đăng tự kiểm tra lại).
        child: ValueListenableBuilder<PublicLimits>(
          valueListenable: PublicLimits.listenable,
          builder: (_, l, _) {
            final mb = _newPhotoBytes / (1024 * 1024);
            final over = photos.length > l.postMaxPhotos || _newPhotoBytes > l.postMaxPhotoBytes;
            return Text(
              '${photos.length}/${l.postMaxPhotos} ảnh · ${mb.toStringAsFixed(1).replaceAll('.', ',')}/${l.postMaxPhotoBytes ~/ (1024 * 1024)} MB',
              key: const ValueKey('photoLimitCounter'),
              textAlign: TextAlign.right,
              style: TextStyle(fontSize: 11.5, fontWeight: over ? FontWeight.w800 : FontWeight.w500, color: over ? scheme.error : scheme.onSurfaceVariant),
            );
          },
        ),
      ),
      const SizedBox(height: 10),
      Text(
        'Xem trước hiển thị trên bảng tin',
        style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700, color: scheme.onSurfaceVariant),
      ),
      const SizedBox(height: 6),
      PostPhotoGallery(ids: photos, heroScope: 'compose'),
    ],
  );

  @override
  Widget build(BuildContext context) {
    final user = ref.watch(sessionProvider).user ?? {};
    final scheme = Theme.of(context).colorScheme;
    final aud = _audiences.firstWhere((a) => a.$1 == visibility);
    final tagged = friends.where((f) => tags.contains(f['id'])).toList();
    final place = location.text.trim();

    // Dòng phụ dưới tên: "đang cảm thấy 😄 vui vẻ · tại Hồ Tây · cùng Minh"
    final extras = <InlineSpan>[
      if (feeling != null) ...[
        const TextSpan(text: 'đang cảm thấy '),
        TextSpan(
          text: feeling,
          style: const TextStyle(fontWeight: FontWeight.w800),
        ),
      ],
      if (place.isNotEmpty) ...[
        TextSpan(text: feeling != null ? ' · tại ' : 'tại '),
        TextSpan(
          text: place,
          style: const TextStyle(fontWeight: FontWeight.w800),
        ),
      ],
      if (tagged.isNotEmpty) ...[
        TextSpan(text: feeling != null || place.isNotEmpty ? ' · cùng ' : 'cùng '),
        TextSpan(
          text: tagged.length == 1 ? tagged.first['displayName'] as String? : '${tagged.first['displayName']} và ${tagged.length - 1} người khác',
          style: const TextStyle(fontWeight: FontWeight.w800),
        ),
      ],
    ];

    // Đổi / đăng xuất tài khoản khi đang soạn → bỏ mọi kết quả vị trí đang chờ, không lưu nháp sang tài khoản khác.
    ref.listen(sessionProvider.select((s) => s.userId), (_, next) {
      if (next != _owner) {
        _locGen++;
        if (mounted) Navigator.of(context).pop();
      }
    });
    final canPost = _canPost && !_sending;
    final suggest = _placeSuggestions.where((s) => s != place).toList();
    return PopScope(
      canPop: !_dirty || _sending,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) _close();
      },
      child: Scaffold(
      appBar: AppBar(
        leadingWidth: 76,
        leading: TextButton(onPressed: _close, child: const Text('Hủy')),
        title: Text(_isEdit ? 'Sửa bài viết' : 'Tạo bài viết'),
        actions: [
          Padding(
            padding: const EdgeInsets.only(right: 12),
            child: Semantics(
              button: true,
              enabled: canPost,
              label: _isEdit ? 'Lưu' : 'Đăng',
              excludeSemantics: true,
              child: Pressable(
              key: const ValueKey('compose-submit'),
              onTap: canPost ? _submit : null,
              child: AnimatedContainer(
                duration: const Duration(milliseconds: 260),
                curve: Curves.easeOutCubic,
                padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 9),
                decoration: BoxDecoration(
                  gradient: canPost ? LinearGradient(colors: [scheme.primary, accentOf(scheme.primary, hue: 24)]) : null,
                  color: canPost ? null : scheme.surfaceContainerHighest,
                  borderRadius: BorderRadius.circular(99),
                  boxShadow: canPost ? [BoxShadow(color: scheme.primary.withValues(alpha: 0.35), blurRadius: 12, offset: const Offset(0, 4))] : null,
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    _sending
                        ? SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2, color: scheme.onSurfaceVariant))
                        : Icon(_isEdit ? Icons.check_rounded : Icons.send_rounded, size: 16, color: canPost ? scheme.onPrimary : scheme.onSurfaceVariant),
                    const SizedBox(width: 6),
                    Text(
                      _isEdit ? 'Lưu' : 'Đăng',
                      style: TextStyle(fontWeight: FontWeight.w800, color: canPost ? scheme.onPrimary : scheme.onSurfaceVariant),
                    ),
                  ],
                ),
              ),
            ),
            ),
          ),
        ],
      ),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(16, 4, 16, 32),
        children: [
          if (_restored != null)
            Padding(
              padding: const EdgeInsets.only(bottom: 10),
              child: AppCard(
                padding: const EdgeInsets.fromLTRB(14, 10, 6, 10),
                color: scheme.primary.withValues(alpha: 0.10),
                child: Row(
                  children: [
                    Icon(Icons.restore_rounded, color: scheme.primary),
                    const SizedBox(width: 10),
                    Expanded(child: Text(_restored!, style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w600))),
                    TextButton(onPressed: _discardDraft, child: const Text('Bỏ nháp')),
                  ],
                ),
              ),
            ),
          AppCard(
            padding: const EdgeInsets.fromLTRB(16, 16, 16, 12),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    UserAvatar(user, radius: 24),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(user['displayName'] as String? ?? '', style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 16)),
                          AnimatedSize(
                            duration: const Duration(milliseconds: 250),
                            curve: Curves.easeOutCubic,
                            alignment: Alignment.topLeft,
                            child: extras.isEmpty
                                ? const SizedBox(width: double.infinity)
                                : Padding(
                                    padding: const EdgeInsets.only(top: 2),
                                    child: Text.rich(
                                      TextSpan(children: extras),
                                      style: TextStyle(fontSize: 12.5, color: scheme.onSurfaceVariant, height: 1.3),
                                    ),
                                  ),
                          ),
                          const SizedBox(height: 6),
                          Pressable(
                            onTap: _pickAudience,
                            child: Container(
                              padding: const EdgeInsets.fromLTRB(10, 5, 6, 5),
                              decoration: BoxDecoration(color: scheme.primary.withValues(alpha: 0.14), borderRadius: BorderRadius.circular(99)),
                              child: Row(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  Icon(aud.$2, size: 14, color: scheme.primary),
                                  const SizedBox(width: 5),
                                  Text(
                                    visibility == 3 ? '${aud.$3} · ${audience.length}' : aud.$3,
                                    style: TextStyle(fontSize: 12, fontWeight: FontWeight.w800, color: scheme.primary),
                                  ),
                                  Icon(Icons.expand_more_rounded, size: 18, color: scheme.primary),
                                ],
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
                TextField(
                  controller: content,
                  maxLines: null,
                  minLines: 5,
                  autofocus: true,
                  onChanged: (_) => setState(() {}),
                  style: TextStyle(fontSize: content.text.length < 80 && photos.isEmpty ? 21 : 16, height: 1.4, fontWeight: FontWeight.w500),
                  decoration: InputDecoration(
                    hintText: 'Bạn đang nghĩ gì?',
                    hintStyle: TextStyle(color: scheme.onSurfaceVariant.withValues(alpha: 0.6)),
                    filled: false,
                    border: InputBorder.none,
                    enabledBorder: InputBorder.none,
                    focusedBorder: InputBorder.none,
                    contentPadding: const EdgeInsets.symmetric(vertical: 14),
                  ),
                ),
                LimitCounter(controller: content, maxOf: (l) => l.postMaxChars, padding: const EdgeInsets.only(bottom: 6)),
                AnimatedSize(
                  duration: const Duration(milliseconds: 300),
                  curve: Curves.easeOutCubic,
                  alignment: Alignment.topCenter,
                  child: photos.isEmpty ? const SizedBox(width: double.infinity) : _composePhotoPreview(scheme),
                ),
                if (place.isNotEmpty)
                  Padding(
                    padding: const EdgeInsets.only(top: 8),
                    child: InputChip(
                      avatar: const Icon(Icons.place_rounded, size: 18, color: Color(0xFFF0605D)),
                      label: Text(place),
                      tooltip: 'Địa điểm hiển thị trong bài',
                      onPressed: () => setState(() => panel = 'place'),
                      onDeleted: _clearPlace,
                      deleteButtonTooltipMessage: 'Xoá địa điểm',
                    ),
                  ),
              ],
            ),
          ),
          const SizedBox(height: 14),
          AppCard(
            padding: const EdgeInsets.all(14),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Text(
                  'Thêm vào bài viết',
                  style: TextStyle(fontWeight: FontWeight.w800, color: scheme.onSurfaceVariant),
                ),
                const SizedBox(height: 12),
                Row(
                  children: [
                    _ComposeAction(
                      icon: Icons.photo_library_rounded,
                      label: 'Ảnh',
                      color: const Color(0xFF34C77B),
                      active: photos.isNotEmpty,
                      onTap: _addPhotos,
                    ),
                    _ComposeAction(
                      icon: Icons.emoji_emotions_rounded,
                      label: 'Cảm xúc',
                      color: const Color(0xFFF5B83D),
                      active: feeling != null || panel == 'feel',
                      onTap: () => setState(() => panel = panel == 'feel' ? null : 'feel'),
                    ),
                    _ComposeAction(
                      icon: Icons.place_rounded,
                      label: 'Địa điểm',
                      color: const Color(0xFFF0605D),
                      active: place.isNotEmpty || panel == 'place',
                      onTap: () => setState(() => panel = panel == 'place' ? null : 'place'),
                    ),
                    _ComposeAction(
                      icon: Icons.sell_rounded,
                      label: tags.isEmpty ? 'Gắn thẻ' : 'Thẻ · ${tags.length}',
                      color: const Color(0xFF4C8DF6),
                      active: tags.isNotEmpty,
                      onTap: () async {
                        final sel = await _pickFriends('Gắn thẻ bạn bè', tags);
                        setState(() => tags = sel);
                      },
                    ),
                  ],
                ),
                AnimatedSize(
                  duration: const Duration(milliseconds: 300),
                  curve: Curves.easeOutCubic,
                  alignment: Alignment.topCenter,
                  child: AnimatedSwitcher(
                    duration: const Duration(milliseconds: 220),
                    child: switch (panel) {
                      'feel' => Padding(
                        key: const ValueKey('feel'),
                        padding: const EdgeInsets.only(top: 14),
                        child: GridView.count(
                          crossAxisCount: 4,
                          shrinkWrap: true,
                          physics: const NeverScrollableScrollPhysics(),
                          mainAxisSpacing: 8,
                          crossAxisSpacing: 8,
                          childAspectRatio: 0.95,
                          children: [
                            for (final (i, (emo, name)) in _feelings.indexed)
                              (() {
                                final v = '$name $emo';
                                final on = feeling == v;
                                return Pressable(
                                  onTap: () {
                                    Haptic.selectionClick();
                                    setState(() => feeling = on ? null : v);
                                  },
                                  child: AnimatedContainer(
                                    duration: const Duration(milliseconds: 220),
                                    curve: Curves.easeOutCubic,
                                    decoration: BoxDecoration(
                                      color: on ? const Color(0xFFF5B83D).withValues(alpha: 0.2) : scheme.surfaceContainerHighest.withValues(alpha: 0.45),
                                      borderRadius: BorderRadius.circular(AppRadius.md),
                                      border: Border.all(color: on ? const Color(0xFFF5B83D) : Colors.transparent, width: 1.5),
                                    ),
                                    child: Column(
                                      mainAxisAlignment: MainAxisAlignment.center,
                                      children: [
                                        AnimatedScale(
                                          scale: on ? 1.2 : 1,
                                          duration: const Duration(milliseconds: 220),
                                          child: Text(emo, style: const TextStyle(fontSize: 26)),
                                        ),
                                        const SizedBox(height: 4),
                                        Text(name, style: const TextStyle(fontSize: 11.5, fontWeight: FontWeight.w700)),
                                      ],
                                    ),
                                  ),
                                ).stagger(i);
                              })(),
                          ],
                        ),
                      ),
                      'place' => Padding(
                        key: const ValueKey('place'),
                        padding: const EdgeInsets.only(top: 14),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            TextField(
                              key: const ValueKey('compose-place'),
                              controller: location,
                              autofocus: true,
                              onChanged: (_) => setState(() {}),
                              decoration: InputDecoration(
                                hintText: 'Tên địa điểm, khu vực...',
                                prefixIcon: const Icon(Icons.place_rounded, color: Color(0xFFF0605D)),
                                suffixIcon: place.isEmpty ? null : IconButton(tooltip: 'Xoá địa điểm', onPressed: _clearPlace, icon: const Icon(Icons.close_rounded)),
                              ),
                            ),
                            LimitCounter(
                              controller: location,
                              maxOf: (l) => l.postLocationMaxChars,
                              showFrom: 1,
                              padding: const EdgeInsets.only(top: 4),
                            ),
                            const SizedBox(height: 8),
                            Wrap(
                              spacing: 8,
                              runSpacing: 4,
                              crossAxisAlignment: WrapCrossAlignment.center,
                              children: [
                                OutlinedButton.icon(
                                  onPressed: _locBusy ? null : () => _locate(),
                                  icon: _locBusy
                                      ? const SizedBox.square(dimension: 16, child: CircularProgressIndicator(strokeWidth: 2))
                                      : const Icon(Icons.my_location_rounded, size: 18),
                                  label: Text(_locBusy ? 'Đang lấy vị trí...' : 'Lấy vị trí hiện tại'),
                                ),
                                if (_locBlocked)
                                  TextButton(onPressed: () => ref.read(placeLocatorProvider).openSettings(), child: const Text('Mở Cài đặt')),
                              ],
                            ),
                            SwitchListTile(
                              contentPadding: EdgeInsets.zero,
                              dense: true,
                              value: PostLocationPrefs.autoSuggest(ref.read(storeProvider), _owner),
                              onChanged: (v) => setState(() => PostLocationPrefs.setAutoSuggest(ref.read(storeProvider), _owner, v)),
                              title: const Text('Tự lấy vị trí khi tạo bài'),
                              subtitle: const Text('Chỉ gợi ý tên khu vực, bạn chọn mới thêm vào bài'),
                            ),
                          ],
                        ),
                      ),
                      _ => const SizedBox(key: ValueKey('none'), width: double.infinity),
                    },
                  ),
                ),
                AnimatedSize(
                  duration: const Duration(milliseconds: 250),
                  curve: Curves.easeOutCubic,
                  alignment: Alignment.topCenter,
                  child: suggest.isEmpty && _locMessage == null
                      ? const SizedBox(width: double.infinity)
                      : Padding(
                          padding: const EdgeInsets.only(top: 10),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              if (suggest.isNotEmpty) ...[
                                Text('Gợi ý địa điểm (bấm để thêm)', style: TextStyle(fontSize: 12, color: scheme.onSurfaceVariant)),
                                const SizedBox(height: 4),
                                Wrap(
                                  spacing: 6,
                                  runSpacing: 6,
                                  children: [
                                    for (final s in suggest)
                                      ActionChip(avatar: const Icon(Icons.place_outlined, size: 16), label: Text(s), onPressed: () => _usePlace(s)),
                                  ],
                                ),
                              ],
                              if (_locMessage != null)
                                Padding(
                                  padding: const EdgeInsets.only(top: 6),
                                  child: Wrap(
                                    crossAxisAlignment: WrapCrossAlignment.center,
                                    spacing: 6,
                                    children: [
                                      Text(_locMessage!, style: TextStyle(fontSize: 12.5, color: scheme.onSurfaceVariant)),
                                      if (_locNeedsPermission) TextButton(onPressed: () => _locate(), child: const Text('Cho phép')),
                                    ],
                                  ),
                                ),
                            ],
                          ),
                        ),
                ),
                if (tagged.isNotEmpty) ...[
                  const SizedBox(height: 12),
                  Wrap(
                    spacing: 6,
                    runSpacing: 6,
                    children: [
                      for (final f in tagged)
                        Container(
                          padding: const EdgeInsets.fromLTRB(4, 4, 6, 4),
                          decoration: BoxDecoration(color: const Color(0xFF4C8DF6).withValues(alpha: 0.14), borderRadius: BorderRadius.circular(99)),
                          child: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              UserAvatar(f, radius: 11),
                              const SizedBox(width: 6),
                              Text(f['displayName'] as String? ?? '', style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w700)),
                              const SizedBox(width: 2),
                              Pressable(onTap: () => setState(() => tags.remove(f['id'])), child: const Icon(Icons.close_rounded, size: 16)),
                            ],
                          ),
                        ),
                    ],
                  ),
                ],
              ],
            ),
          ),
        ],
      ),
      ),
    );
  }
}

class _ComposeAction extends StatelessWidget {
  const _ComposeAction({required this.icon, required this.label, required this.color, required this.active, required this.onTap});
  final IconData icon;
  final String label;
  final Color color;
  final bool active;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Expanded(
      child: Pressable(
        onTap: onTap,
        child: Column(
          children: [
            AnimatedContainer(
              duration: const Duration(milliseconds: 240),
              curve: Curves.easeOutCubic,
              width: 50,
              height: 50,
              decoration: BoxDecoration(
                gradient: active ? LinearGradient(begin: Alignment.topLeft, end: Alignment.bottomRight, colors: [color, accentOf(color, hue: 18)]) : null,
                color: active ? null : color.withValues(alpha: 0.15),
                borderRadius: BorderRadius.circular(17),
                boxShadow: active ? [BoxShadow(color: color.withValues(alpha: 0.4), blurRadius: 12, offset: const Offset(0, 4))] : null,
              ),
              child: Icon(icon, color: active ? Colors.white : color),
            ),
            const SizedBox(height: 6),
            Text(
              label,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w700),
            ),
          ],
        ),
      ),
    );
  }
}

// ========================================================================= Bạn bè

class FriendsPage extends ConsumerStatefulWidget {
  const FriendsPage({super.key, this.tab = 0});

  /// Tab mở sẵn: 0 bạn bè, 1 lời mời, 2 tìm bạn.
  final int tab;

  @override
  ConsumerState<FriendsPage> createState() => _FriendsPageState();
}

class _FriendsPageState extends ConsumerState<FriendsPage> {
  // Giải phóng tài nguyên khi đóng màn (tránh tích tụ khi mở/đóng nhiều lần)
  @override
  void dispose() {
    _debounce?.cancel();
    _searchCancel?.cancel();
    _relSub?.close();
    _badgeSub?.close();
    searchText.dispose();
    super.dispose();
  }

  static const _searchPage = 30;
  List<Map<String, dynamic>> results = [];
  Timer? _debounce;
  CancelToken? _searchCancel;
  ProviderSubscription<int>? _relSub;
  ProviderSubscription<List<Map<String, dynamic>>>? _badgeSub;

  // ---- Tìm bạn: giữ chữ đang tìm, kết quả và vị trí khi mở hồ sơ rồi quay lại (trang vẫn sống trong ngăn xếp).
  final searchText = TextEditingController();
  int _searchGen = 0;
  String? _lastSearchQuery;
  bool searching = false, loadingMore = false, searchMore = false;
  String? searchError;

  /// 0 = lời mời đến, 1 = đã gửi.
  int requestTab = 0;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) ref.read(friendsProvider).refreshAll(force: false);
    });
    // Quan hệ đổi (ở bất kỳ màn nào hoặc realtime) → tải lại từ nguồn dùng chung (single-flight).
    _relSub = ref.listenManual(relationshipProvider.select((s) => s.revision), (_, _) {
      if (mounted) ref.read(friendsProvider).refreshAll(force: true);
    });
    // Danh sách bạn đổi (tải xong / từ cache) → hỏi huy hiệu chuỗi một lô; không tải lại danh sách bạn chỉ để cập nhật số
    _badgeSub = ref.listenManual(friendsProvider.select((s) => s.friends), (_, list) {
      if (mounted) wantStreakBadges(ref, [for (final f in list) f['id'] as String?]);
    }, fireImmediately: true);
  }

  Future<void> _loadFriendsOnly() {
    ref.read(postStreakBadgesProvider).refreshVisible(); // kéo làm mới → hỏi lại cả huy hiệu chuỗi
    return ref.read(friendsProvider).ensureFriends(force: true);
  }
  Future<void> _loadRequestsOnly() => ref.read(friendsProvider).ensureRequests(force: true);

  /// Gõ tìm: chờ 300ms mới gọi; huỷ request cũ bằng CancelToken riêng + latest-wins sequence ID.
  void _search(String q) {
    _debounce?.cancel();
    _searchGen++;
    final norm = q.trim().replaceFirst('@', '').toLowerCase();
    if (norm.length < 2) {
      _searchCancel?.cancel();
      _searchCancel = null;
      _lastSearchQuery = null;
      setState(() {
        results = [];
        searching = false;
        loadingMore = false;
        searchError = null;
        searchMore = false;
      });
      return;
    }
    if (norm == _lastSearchQuery && searchError == null && !searching) {
      return;
    }
    _searchCancel?.cancel();
    setState(() => searching = true);
    _debounce = Timer(const Duration(milliseconds: 300), () => _runSearch());
  }

  Future<void> _runSearch({bool next = false}) async {
    if (next && (loadingMore || searching || !searchMore)) return;
    final gen = next ? _searchGen : ++_searchGen;
    final q = searchText.text.trim();
    final norm = q.replaceFirst('@', '').toLowerCase();
    if (norm.length < 2) return;
    if (!next) {
      _searchCancel?.cancel();
      _searchCancel = CancelToken();
    }
    final token = _searchCancel ??= CancelToken();
    setState(() {
      if (next) {
        loadingMore = true;
      } else {
        searching = true;
      }
      searchError = null;
    });
    try {
      final r = await ref
          .read(apiProvider)
          .get<List<dynamic>>('/friends/search', query: {'q': q, 'skip': next ? results.length : 0, 'take': _searchPage}, cancelToken: token);
      if (!mounted || gen != _searchGen) return;
      final items = r.cast<Map<String, dynamic>>();
      final rels = ref.read(relationshipProvider);
      for (final x in items) {
        rels.seed((x['user'] as Map)['id'] as String, x['relation'] as String? ?? 'none', x['friendshipId'] as String?);
      }
      setState(() {
        final base = next ? results : const <Map<String, dynamic>>[];
        final seen = {for (final x in base) (x['user'] as Map)['id']};
        results = [...base, ...items.where((x) => !seen.contains((x['user'] as Map)['id']))];
        _lastSearchQuery = norm;
        searchMore = items.length == _searchPage;
        searching = false;
        loadingMore = false;
      });
    } on ApiException catch (e) {
      if (e.canceled || !mounted || gen != _searchGen) return;
      setState(() {
        searching = false;
        loadingMore = false;
        searchError = e.offline ? 'Đang offline, chưa tìm được' : e.message;
      });
    }
  }

  String filter = '';

  Future<void> _openChat(Map<String, dynamic> user) => openDirectChat(context, ref, user);

  /// Một dòng người dùng dùng chung cho tìm kiếm / lời mời: avatar, tên, @username, nút quan hệ.
  Widget _personRow(Map<String, dynamic> u, {String? sub, String? relation, String? friendshipId}) {
    final scheme = Theme.of(context).colorScheme;
    return AppCard(
      padding: const EdgeInsets.fromLTRB(12, 10, 10, 10),
      onTap: () => openProfile(context, u),
      child: Wrap(
        alignment: WrapAlignment.spaceBetween,
        crossAxisAlignment: WrapCrossAlignment.center,
        runSpacing: 8,
        children: [
          Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              UserAvatar(u, radius: 22),
              const SizedBox(width: 12),
              ConstrainedBox(
                constraints: BoxConstraints(maxWidth: MediaQuery.sizeOf(context).width * 0.42),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(u['displayName'] as String? ?? '', style: const TextStyle(fontWeight: FontWeight.w700)),
                    Text(sub ?? '@${u['username']}', style: TextStyle(fontSize: 12, color: scheme.onSurfaceVariant)),
                  ],
                ),
              ),
            ],
          ),
          RelationshipAction(user: u, initial: relation, initialFriendshipId: friendshipId),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    if (!ref.watch(sessionProvider).isLoggedIn) {
      return Scaffold(
        appBar: AppBar(title: const Text('Bạn bè')),
        body: loginRequired(context),
      );
    }
    final rt = ref.watch(realtimeProvider);
    final fs = ref.watch(friendsProvider);
    final friends = fs.friends;
    final requests = fs.requests;
    final scheme = Theme.of(context).colorScheme;
    bool isOnline(Map<String, dynamic> u) => u['isOnline'] == true || rt.online.contains(u['id']);
    final incoming = requests.where((r) => r['isIncoming'] == true).toList();
    final outgoing = requests.where((r) => r['isIncoming'] != true).toList();
    final partnerId = myPartnerId(ref);
    final couple = ref.watch(coupleProvider);
    final pendingId = couple.outgoingUserId;
    final key = Fmt.fold(filter);
    final shown =
        [
          for (final f in friends)
            if (key.isEmpty || Fmt.fold('${f['displayName']} ${f['username']}').contains(key)) f,
        ]..sort((a, b) {
          int rank(Map<String, dynamic> u) => (u['id'] == partnerId ? 2 : 0) + (isOnline(u) ? 1 : 0);
          return rank(b) - rank(a);
        });
    final partner = friends.where((f) => f['id'] == partnerId).firstOrNull;
    final online = friends.where(isOnline).toList();

    Widget tabLabel(String text, int count, {bool alert = false}) => Tab(
      height: 36,
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(text),
          if (count > 0) ...[
            const SizedBox(width: 6),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 1),
              decoration: BoxDecoration(color: alert ? AppColors.expense : scheme.onSurface.withValues(alpha: 0.12), borderRadius: BorderRadius.circular(16)),
              child: Text(
                '$count',
                style: TextStyle(fontSize: 11, fontWeight: FontWeight.w800, color: alert ? Colors.white : null),
              ),
            ),
          ],
        ],
      ),
    );

    return DefaultTabController(
      length: 3,
      initialIndex: widget.tab,
      child: Scaffold(
        appBar: AppBar(
          title: const Text('Bạn bè'),
          bottom: pillTabBar(context, [
            tabLabel('Bạn bè', friends.length),
            tabLabel('Lời mời', incoming.length + couple.incoming.length, alert: true),
            const Tab(height: 36, text: 'Tìm bạn'),
          ]),
        ),
        body: TabBarView(
          children: [
            // ---------------- Bạn bè
            RefreshIndicator(
              onRefresh: _loadFriendsOnly,
              child: CustomScrollView(
                key: const PageStorageKey('friends-list'),
                slivers: [
                  SliverPadding(
                    padding: const EdgeInsets.fromLTRB(16, 4, 16, 0),
                    sliver: SliverList.list(
                      children: [
                        if (fs.loadingFriends && friends.isEmpty && !fs.hasFriendsSnapshot)
                          const SizedBox(height: 380, child: SkeletonList(count: 5))
                        else if (fs.friendsError != null && friends.isEmpty)
                          EmptyState(
                            icon: Icons.cloud_off_rounded,
                            title: 'Chưa tải được danh sách bạn bè',
                            subtitle: fs.friendsError,
                            action: FilledButton.tonalIcon(onPressed: _loadFriendsOnly, icon: const Icon(Icons.refresh_rounded), label: const Text('Thử lại')),
                          )
                        else if (friends.isEmpty)
                          EmptyState(
                            icon: Icons.group_rounded,
                            title: 'Chưa có bạn bè',
                            subtitle: 'Tìm theo tên hoặc tên đăng nhập',
                            action: Builder(
                              builder: (c) => FilledButton.icon(
                                onPressed: () => DefaultTabController.of(c).animateTo(2),
                                icon: const Icon(Icons.person_search_rounded),
                                label: const Text('Tìm bạn'),
                              ),
                            ),
                          )
                        else ...[
                          PillSearchField(hint: 'Tìm trong ${friends.length} bạn bè', onChanged: (v) => setState(() => filter = v)),
                          if (partner != null && filter.isEmpty) ...[
                            const SizedBox(height: 14),
                            _PartnerCard(user: partner, online: isOnline(partner), onChat: () => _openChat(partner)),
                          ],
                          if (partner == null && couple.outgoing != null && filter.isEmpty) ...[
                            const SizedBox(height: 14),
                            AppCard(
                              padding: const EdgeInsets.fromLTRB(14, 10, 8, 10),
                              color: AppColors.love.withValues(alpha: 0.10),
                              child: Row(
                                children: [
                                  UserAvatar((couple.outgoing!['user'] as Map).cast<String, dynamic>(), radius: 20),
                                  const SizedBox(width: 12),
                                  Expanded(
                                    child: Text(
                                      '⏳ Đang chờ ${(couple.outgoing!['user'] as Map)['displayName']} xác nhận làm người yêu',
                                      style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w600),
                                    ),
                                  ),
                                  TextButton(onPressed: () => setPartner(context, ref, null), child: const Text('Huỷ')),
                                ],
                              ),
                            ),
                          ],
                          if (online.isNotEmpty && filter.isEmpty) ...[
                            const SectionTitle('Đang hoạt động'),
                            SizedBox(
                              height: 92,
                              child: ListView.builder(
                                scrollDirection: Axis.horizontal,
                                itemCount: online.length,
                                itemBuilder: (_, i) {
                                  final f = online[i];
                                  return Padding(
                                    key: ValueKey('on:${f['id']}'),
                                    padding: const EdgeInsets.only(right: 14),
                                    child: Pressable(
                                      onTap: () => openProfile(context, f),
                                      child: SizedBox(
                                        width: 64,
                                        child: Column(
                                          children: [
                                            UserAvatar(f, radius: 26, ring: true),
                                            const SizedBox(height: 6),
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
                                  );
                                },
                              ),
                            ),
                          ],
                          SectionTitle(filter.isEmpty ? 'Tất cả bạn bè' : 'Kết quả (${shown.length})'),
                        ],
                      ],
                    ),
                  ),
                  if (friends.isNotEmpty)
                    SliverPadding(
                      padding: const EdgeInsets.fromLTRB(16, 0, 16, 100),
                      sliver: SliverList.builder(
                        itemCount: shown.length,
                        itemBuilder: (_, i) {
                          final f = shown[i];
                          return Padding(
                            key: ValueKey(f['id']),
                            padding: const EdgeInsets.only(bottom: 8),
                            child: AppCard(
                              padding: const EdgeInsets.fromLTRB(12, 10, 6, 10),
                              onTap: () => openProfile(context, f),
                              child: Row(
                                children: [
                                  UserAvatar(f, radius: 24),
                                  const SizedBox(width: 12),
                                  Expanded(
                                    child: Column(
                                      crossAxisAlignment: CrossAxisAlignment.start,
                                      children: [
                                        StreakName(
                                          userId: f['id'] as String?,
                                          name: f['displayName'] as String,
                                          maxLines: null,
                                          style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 15),
                                        ),
                                        const SizedBox(height: 2),
                                        Text(
                                          [
                                            if (f['id'] == partnerId) '❤️ Người yêu',
                                            if (f['id'] == pendingId) '⏳ Đã mời làm người yêu',
                                            isOnline(f) ? '● Đang hoạt động' : '@${f['username']}',
                                          ].join(' · '),
                                          style: TextStyle(fontSize: 12, color: isOnline(f) ? AppColors.income : scheme.onSurfaceVariant),
                                        ),
                                      ],
                                    ),
                                  ),
                                  IconButton.filledTonal(tooltip: 'Nhắn tin', onPressed: () => _openChat(f), icon: const Icon(Icons.chat_bubble_rounded, size: 20)),
                                  PopupMenuButton(
                                    icon: Icon(Icons.more_horiz_rounded, color: scheme.onSurfaceVariant),
                                    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
                                    itemBuilder: (_) => [
                                      PopupMenuItem(
                                        value: 2,
                                        child: Row(
                                          children: [
                                            Icon(
                                              f['id'] == partnerId || f['id'] == pendingId ? Icons.heart_broken_rounded : Icons.favorite_rounded,
                                              size: 20,
                                              color: AppColors.love,
                                            ),
                                            const SizedBox(width: 10),
                                            Text(
                                              f['id'] == partnerId
                                                  ? 'Huỷ liên kết người yêu'
                                                  : f['id'] == pendingId
                                                  ? 'Huỷ lời mời người yêu'
                                                  : 'Mời làm người yêu',
                                            ),
                                          ],
                                        ),
                                      ),
                                      const PopupMenuItem(
                                        value: 1,
                                        child: Row(
                                          children: [
                                            Icon(Icons.person_remove_rounded, size: 20, color: AppColors.expense),
                                            SizedBox(width: 10),
                                            Text('Huỷ kết bạn'),
                                          ],
                                        ),
                                      ),
                                      const PopupMenuItem(
                                        value: 3,
                                        child: Row(
                                          children: [
                                            Icon(Icons.flag_rounded, size: 20, color: AppColors.warning),
                                            SizedBox(width: 10),
                                            Text('Báo cáo'),
                                          ],
                                        ),
                                      ),
                                      const PopupMenuItem(
                                        value: 4,
                                        child: Row(
                                          children: [
                                            Icon(Icons.block_rounded, size: 20, color: AppColors.expense),
                                            SizedBox(width: 10),
                                            Text('Chặn'),
                                          ],
                                        ),
                                      ),
                                    ],
                                    onSelected: (v) async {
                                      switch (v) {
                                        case 2:
                                          setPartner(context, ref, f['id'] == partnerId || f['id'] == pendingId ? null : f);
                                        case 3:
                                          await reportContent(context, type: ReportTarget.user, id: f['id'] as String, userName: f['displayName'] as String);
                                        case 4:
                                          await blockUser(context, ref, userId: f['id'] as String, name: f['displayName'] as String);
                                        default:
                                          await confirmUnfriend(context, ref, f);
                                      }
                                    },
                                  ),
                                ],
                              ),
                            ),
                          );
                        },
                      ),
                    ),
                ],
              ),
            ),
            // ---------------- Lời mời: Đến / Đã gửi
            RefreshIndicator(
              onRefresh: _loadRequestsOnly,
              child: ListView(
                key: const PageStorageKey('friends-requests'),
                padding: const EdgeInsets.fromLTRB(16, 8, 16, 100),
                children: [
                  if (couple.incoming.isNotEmpty) const SectionTitle('Lời mời làm người yêu'),
                  for (final c in couple.incoming)
                    Padding(
                      padding: const EdgeInsets.only(bottom: 10),
                      child: CoupleInviteCard(
                        user: (c['user'] as Map).cast<String, dynamic>(),
                        onAnswer: (ok) => answerCouple(context, ref, (c['user'] as Map).cast<String, dynamic>(), ok),
                      ),
                    ),
                  SegmentedButton<int>(
                    showSelectedIcon: false,
                    segments: [
                      ButtonSegment(value: 0, label: Text('Đến · ${incoming.length}')),
                      ButtonSegment(value: 1, label: Text('Đã gửi · ${outgoing.length}')),
                    ],
                    selected: {requestTab},
                    onSelectionChanged: (s) => setState(() => requestTab = s.first),
                  ),
                  const SizedBox(height: 12),
                  if (fs.loadingRequests && requests.isEmpty && !fs.hasRequestsSnapshot)
                    const SizedBox(height: 240, child: SkeletonList(count: 3))
                  else if (fs.requestsError != null && requests.isEmpty)
                    EmptyState(
                      icon: Icons.cloud_off_rounded,
                      title: 'Chưa tải được lời mời',
                      subtitle: fs.requestsError,
                      action: FilledButton.tonalIcon(onPressed: _loadRequestsOnly, icon: const Icon(Icons.refresh_rounded), label: const Text('Thử lại')),
                    )
                  else if ((requestTab == 0 ? incoming : outgoing).isEmpty)
                    EmptyState(
                      icon: Icons.mark_email_read_rounded,
                      title: requestTab == 0 ? 'Không có lời mời nào' : 'Chưa gửi lời mời nào',
                      compact: true,
                    ),
                  for (final r in requestTab == 0 ? incoming : outgoing)
                    Padding(
                      key: ValueKey(r['id']),
                      padding: const EdgeInsets.only(bottom: 8),
                      child: _personRow(
                        (r['user'] as Map).cast<String, dynamic>(),
                        sub: requestTab == 0
                            ? '@${(r['user'] as Map)['username']} · ${Fmt.relative(DateTime.parse(r['createdAt'] as String).toLocal())}'
                            : 'Đang chờ chấp nhận',
                        relation: requestTab == 0 ? 'incoming' : 'outgoing',
                        friendshipId: r['id'] as String?,
                      ),
                    ),
                ],
              ),
            ),
            // ---------------- Tìm bạn
            NotificationListener<ScrollNotification>(
              onNotification: (n) {
                if (n.metrics.extentAfter < 300 && searchMore && !searching && !loadingMore) _runSearch(next: true);
                return false;
              },
              child: ListView(
                key: const PageStorageKey('friend-search'),
                padding: const EdgeInsets.fromLTRB(16, 8, 16, 100),
                children: [
                  PillSearchField(hint: 'Tìm theo tên hoặc tên đăng nhập', controller: searchText, onChanged: _search),
                  const SizedBox(height: 12),
                  if (searching && results.isEmpty)
                    const SizedBox(height: 320, child: SkeletonList(count: 4))
                  else if (searchError != null && results.isEmpty)
                    EmptyState(
                      icon: Icons.cloud_off_rounded,
                      title: 'Chưa tìm được',
                      subtitle: searchError,
                      action: FilledButton.tonalIcon(onPressed: _runSearch, icon: const Icon(Icons.refresh_rounded), label: const Text('Thử lại')),
                    )
                  else if (results.isEmpty)
                    Padding(
                      padding: const EdgeInsets.only(top: 40),
                      child: Column(
                        children: [
                          Container(
                            width: 84,
                            height: 84,
                            decoration: BoxDecoration(color: scheme.primary.withValues(alpha: 0.12), shape: BoxShape.circle),
                            child: Icon(Icons.person_search_rounded, size: 40, color: scheme.primary),
                          ),
                          const SizedBox(height: 12),
                          Text(
                            searchText.text.trim().length >= 2 ? 'Không tìm thấy ai' : 'Tìm bạn bè',
                            style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 16),
                          ),
                          const SizedBox(height: 4),
                          Text(
                            searchText.text.trim().length >= 2 ? 'Thử tên khác hoặc tên đăng nhập chính xác' : 'Nhập ít nhất 2 ký tự để tìm',
                            textAlign: TextAlign.center,
                            style: TextStyle(color: scheme.onSurfaceVariant),
                          ),
                        ],
                      ),
                    )
                  else
                    for (final r in results)
                      Padding(
                        key: ValueKey((r['user'] as Map)['id']),
                        padding: const EdgeInsets.only(bottom: 8),
                        child: _personRow(
                          (r['user'] as Map).cast<String, dynamic>(),
                          relation: r['relation'] as String?,
                          friendshipId: r['friendshipId'] as String?,
                        ),
                      ),
                  if (results.isNotEmpty && (searching || loadingMore))
                    const Padding(padding: EdgeInsets.all(16), child: Center(child: CircularProgressIndicator(strokeWidth: 2))),
                  if (results.isNotEmpty && searchError != null)
                    Center(
                      child: TextButton.icon(onPressed: () => _runSearch(next: true), icon: const Icon(Icons.refresh_rounded), label: const Text('Thử lại')),
                    ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// Thẻ nổi bật "Người yêu" ở đầu danh sách bạn bè.
class _PartnerCard extends ConsumerWidget {
  const _PartnerCard({required this.user, required this.online, required this.onChat});
  final Map<String, dynamic> user;
  final bool online;
  final VoidCallback onChat;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final love = ref.watchTables(const [E.loveCounters]).all(E.loveCounters).map(LoveCounter.new).firstOrNull;
    final days = love == null ? null : Love.days(love.startDate);
    return AppCard(
      onTap: () => context.push('/love'),
      padding: const EdgeInsets.all(14),
      gradient: const LinearGradient(begin: Alignment.topLeft, end: Alignment.bottomRight, colors: [Color(0xFFFF8FAB), Color(0xFFE93D82)]),
      child: Row(
        children: [
          Container(
            padding: const EdgeInsets.all(3),
            decoration: const BoxDecoration(shape: BoxShape.circle, color: Colors.white),
            child: UserAvatar(user, radius: 26),
          ),
          const SizedBox(width: 14),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Text(
                  '❤️ Người yêu của bạn',
                  style: TextStyle(color: Colors.white70, fontSize: 12, fontWeight: FontWeight.w600),
                ),
                Text(
                  user['displayName'] as String,
                  style: const TextStyle(color: Colors.white, fontSize: 18, fontWeight: FontWeight.w800),
                ),
                Text(
                  [if (days != null) 'Bên nhau $days ngày', online ? 'Đang hoạt động' : '@${user['username']}'].join(' · '),
                  style: const TextStyle(color: Colors.white, fontSize: 12),
                ),
              ],
            ),
          ),
          IconButton.filled(
            style: IconButton.styleFrom(backgroundColor: Colors.white, foregroundColor: AppColors.love),
            tooltip: 'Nhắn tin',
            onPressed: onChat,
            icon: const Icon(Icons.chat_bubble_rounded, size: 20),
          ),
        ],
      ),
    ).fx().fadeIn(duration: 350.ms).slideY(begin: 0.08, curve: Curves.easeOutCubic);
  }
}

// ========================================================================= Thông báo

/// Bấm thông báo → mở đúng nơi liên quan (bài viết, lời mời, trang cá nhân, lịch trình, tin nhắn).
Future<void> openNotification(BuildContext context, WidgetRef ref, Map<String, dynamic> n) async {
  Haptic.selectionClick();
  Map<String, dynamic> payload = const {};
  final raw = n['payloadJson'];
  if (raw is String && raw.isNotEmpty) {
    try {
      payload = (jsonDecode(raw) as Map).cast<String, dynamic>();
    } catch (_) {}
  }
  final actor = (n['actor'] as Map?)?.cast<String, dynamic>();
  final t = n['type'] as int?;
  final router = GoRouter.of(context);
  switch (t) {
    case 1: // lời mời kết bạn
    case 10: // lời mời làm người yêu
      router.push('/friends', extra: {'tab': 1});
    case 2: // đã chấp nhận kết bạn
    case 12: // huỷ / từ chối người yêu
      if (actor != null) {
        router.push('/profile', extra: {'user': actor});
      } else {
        router.push('/friends');
      }
    case 11: // đã thành đôi
      router.push('/love');
    case 3: // tin nhắn: có mã phòng → mở đúng phòng (kiểm tra quyền khi mở), không thì danh sách
      final cid = payload['conversationId'];
      if (cid is String && cid.isNotEmpty) {
        router.push('/chat/room', extra: {'id': cid});
      } else {
        router.push('/chat');
      }
    case 4: // mời tham gia lịch trình
    case 5: // thay đổi lịch trình
      final id = payload['eventId'] as String?;
      if (id == null) {
        router.push('/schedule');
        return;
      }
      // Lịch trình được mời có thể chưa về máy → đồng bộ trước khi mở.
      if (ref.read(storeProvider).get(E.events, id) == null) {
        showToast(context, 'Đang tải lịch trình...');
        try {
          await ref.read(syncProvider).sync().timeout(const Duration(seconds: 8));
        } catch (_) {}
      }
      if (ref.read(storeProvider).get(E.events, id) == null) {
        router.push('/schedule');
      } else {
        router.push('/schedule/detail', extra: {'id': id});
      }
    case 6:
    case 7:
    case 8:
    case 9: // bài viết / bình luận / cảm xúc / gắn thẻ
      final id = payload['postId'] as String?;
      if (id == null) {
        router.push('/feed');
      } else {
        router.push('/post', extra: {'id': id, 'comments': t == 7});
      }
    default:
      break;
  }
}

/// Một bài viết riêng lẻ (mở từ bảng tin / hồ sơ / thông báo). [initial] = bài đã có sẵn → hiện ngay, làm mới ngầm.
/// [comments] = mở bảng bình luận MỘT lần cho lần điều hướng này, sau khi chuyển trang xong (làm mới không mở lại).
class PostDetailPage extends ConsumerStatefulWidget {
  const PostDetailPage({super.key, required this.id, this.comments = false, this.initial});
  final String id;
  final bool comments;
  final Map<String, dynamic>? initial;

  @override
  ConsumerState<PostDetailPage> createState() => _PostDetailPageState();
}

class _PostDetailPageState extends ConsumerState<PostDetailPage> {
  late Map<String, dynamic>? post = widget.initial?['id'] == widget.id ? widget.initial : null;
  String? error;
  final _cardKey = GlobalKey();

  /// Đã xử lý yêu cầu "mở bình luận" của lần điều hướng này (mở rồi, hoặc người dùng đã rời trang).
  bool _commentsHandled = false;

  @override
  void initState() {
    super.initState();
    final initialAuthor = (post?['author'] as Map?)?['id'] as String?;
    if (initialAuthor != null) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) wantStreakBadges(ref, [initialAuthor]);
      });
    }
    _load();
  }

  Future<void> _load() async {
    try {
      final p = await ref.read(apiProvider).get<Map<String, dynamic>>('/posts/${widget.id}');
      if (!mounted) return;
      ref.read(reactionStoreProvider).seedAll([p]);
      wantStreakBadges(ref, [(p['author'] as Map?)?['id'] as String?]);
      setState(() {
        post = p;
        error = null;
      });
      _maybeOpenComments();
    } on ApiException catch (e) {
      if (!mounted) return;
      final msg = e.offline ? 'Đang offline, thử lại sau' : e.message;
      if (post == null || e.status == 404 || e.status == 403) {
        // Bài bị xoá / mất quyền → không giữ nội dung cũ
        setState(() {
          post = null;
          error = msg;
        });
      } else {
        showToast(context, msg, error: true); // đang có bài → giữ nguyên, chỉ báo
      }
    }
  }

  /// Chờ chuyển trang vào xong rồi mới mở bảng (không chồng hai chuyển động lớn); trang không còn trên cùng → bỏ.
  Future<void> _maybeOpenComments() async {
    if (!widget.comments || _commentsHandled) return;
    _commentsHandled = true;
    final route = ModalRoute.of(context);
    final anim = route?.animation;
    if (anim != null && anim.status != AnimationStatus.completed) {
      final done = Completer<void>();
      void l(AnimationStatus s) {
        if (s == AnimationStatus.completed || s == AnimationStatus.dismissed || s == AnimationStatus.reverse) {
          if (!done.isCompleted) done.complete();
        }
      }

      anim.addStatusListener(l);
      await done.future;
      anim.removeStatusListener(l);
    }
    if (!mounted || post == null || route?.isCurrent != true) return;
    PostCard(post: post!, onChanged: _changed, onDeleted: _deleted, detail: true).openComments(context, ref);
  }

  void _changed(Map<String, dynamic> p) => setState(() => post = p);
  void _deleted() => Navigator.of(context).maybePop();

  @override
  Widget build(BuildContext context) {
    final reduced = Motion.of(context);
    final Widget body;
    if (error != null) {
      body = EmptyState(
        key: const ValueKey('error'),
        icon: Icons.article_outlined,
        title: error!,
        subtitle: 'Bài có thể đã bị xoá hoặc bạn không có quyền xem',
      );
    } else if (post == null) {
      // Không cuộn được, chỉ để khung xương không tràn ở màn thấp / chữ lớn
      body = const SingleChildScrollView(
        key: ValueKey('loading'),
        physics: NeverScrollableScrollPhysics(),
        padding: EdgeInsets.all(12),
        child: _PostSkeleton(),
      );
    } else {
      body = RefreshIndicator(
        key: const ValueKey('post'),
        onRefresh: _load,
        child: ListView(
          padding: const EdgeInsets.fromLTRB(12, 4, 12, 40),
          children: [PostCard(key: _cardKey, post: post!, onChanged: _changed, onDeleted: _deleted, detail: true)],
        ),
      );
    }
    return Scaffold(
      appBar: AppBar(title: const Text('Bài viết')),
      // Khung trang hiện ngay cùng chuyển trang; nội dung tải sau chỉ mờ dần nhẹ thay skeleton (một lần, đổi số tương tác không phát lại)
      body: AnimatedSwitcher(
        duration: reduced ? const Duration(milliseconds: 120) : const Duration(milliseconds: 220),
        switchInCurve: Curves.easeOutCubic,
        layoutBuilder: (cur, prev) => Stack(alignment: Alignment.topCenter, children: [...prev, ?cur]),
        transitionBuilder: (c, a) => FadeTransition(
          opacity: a,
          child: reduced
              ? c
              : SlideTransition(
                  position: Tween(begin: const Offset(0, 0.015), end: Offset.zero).animate(a),
                  child: c,
                ),
        ),
        child: body,
      ),
    );
  }
}

class NotificationsPage extends ConsumerStatefulWidget {
  const NotificationsPage({super.key});

  @override
  ConsumerState<NotificationsPage> createState() => _NotificationsPageState();
}

class _NotificationsPageState extends ConsumerState<NotificationsPage> {
  List<Map<String, dynamic>>? items;
  StreamSubscription? _sub;

  @override
  void initState() {
    super.initState();
    _load();
    _sub = ref.read(realtimeProvider).events.listen((e) {
      if (e.method == 'Notification' && mounted) setState(() => items = [e.data, ...?items]);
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
      final r = await ref.read(apiProvider).get<List<dynamic>>('/notifications');
      if (mounted) setState(() => items = r.cast<Map<String, dynamic>>());
      await ref.read(apiProvider).post('/notifications/read-all');
      if (mounted) ref.read(unreadNotificationsProvider).set(0);
    } catch (_) {
      if (mounted) setState(() => items ??= []);
    }
  }

  @override
  Widget build(BuildContext context) {
    if (!ref.watch(sessionProvider).isLoggedIn)
      return Scaffold(
        appBar: AppBar(title: const Text('Thông báo')),
        body: loginRequired(context),
      );
    const icons = {
      1: Icons.person_add_rounded,
      2: Icons.how_to_reg_rounded,
      3: Icons.chat_rounded,
      4: Icons.event_rounded,
      5: Icons.event_note_rounded,
      6: Icons.dynamic_feed_rounded,
      7: Icons.mode_comment_rounded,
      8: Icons.favorite_rounded,
      9: Icons.sell_rounded,
    };
    return Scaffold(
      appBar: AppBar(title: const Text('Thông báo')),
      body: items == null
          ? const SkeletonList()
          : items!.isEmpty
          ? const EmptyState(icon: Icons.notifications_none_rounded, title: 'Chưa có thông báo')
          : RefreshIndicator(
              onRefresh: _load,
              child: ListView(
                children: [
                  for (final (i, n) in items!.indexed)
                    ListTile(
                      leading: CircleAvatar(child: Icon(icons[n['type']] ?? Icons.notifications_rounded)),
                      title: Text(n['title'] as String? ?? '', style: TextStyle(fontWeight: n['readAt'] == null ? FontWeight.w700 : FontWeight.normal)),
                      subtitle: Text(n['body'] as String? ?? ''),
                      trailing: Text(Fmt.relative(DateTime.parse(n['createdAt'] as String).toLocal()), style: const TextStyle(fontSize: 11)),
                      onTap: () => openNotification(context, ref, n),
                    ).stagger(i),
                ],
              ),
            ),
    );
  }
}
