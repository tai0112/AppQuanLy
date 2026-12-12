import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/legacy.dart';
import 'package:go_router/go_router.dart';

import '../core/motion.dart';
import '../core/theme.dart';
import '../core/ui.dart';
import '../data/api.dart';
import '../data/friends_store.dart';
import '../data/relationships.dart';
import '../providers.dart';
import 'moderation.dart' show blockUser;

/// Kho quan hệ theo tài khoản (đổi tài khoản → kho mới, không lẫn).
/// Gom sự kiện realtime "RelationshipChanged" trong cửa sổ 300ms để tránh bão request.
final relationshipProvider = ChangeNotifierProvider<RelationshipStore>((ref) {
  ref.watch(sessionProvider.select((s) => s.userId));
  final store = RelationshipStore(ref.read(apiProvider));
  final pendingIds = <String>{};
  Timer? coalesce;
  final sub = ref.read(realtimeProvider).events.listen((e) {
    final id = e.data['userId'];
    if (e.method == 'RelationshipChanged' && id is String) {
      pendingIds.add(id);
      coalesce ??= Timer(const Duration(milliseconds: 300), () {
        coalesce = null;
        final batch = pendingIds.toList();
        pendingIds.clear();
        store.onRemoteBatch(batch);
      });
    }
  });
  ref.onDispose(() {
    coalesce?.cancel();
    sub.cancel();
  });
  return store;
});

/// Một nguồn dữ liệu Bạn bè & Lời mời duy nhất theo tài khoản (single-flight + TTL 45s).
final friendsProvider = ChangeNotifierProvider<FriendsStore>((ref) {
  final store = FriendsStore(ref.read(apiProvider), ref.read(sessionProvider), ref.read(relationshipProvider));
  final rel = ref.read(relationshipProvider);
  var lastRev = rel.revision;
  void onRel() {
    if (rel.revision != lastRev) {
      lastRev = rel.revision;
      store.invalidate(friends: true, requests: true);
    }
  }

  rel.addListener(onRel);
  ref.onDispose(() => rel.removeListener(onRel));
  return store;
});

String _errText(Object e) =>
    e is ApiException ? (e.offline ? 'Đang offline — chưa thực hiện được, máy chủ chưa xác nhận' : e.message) : 'Chưa thực hiện được, vui lòng thử lại';

/// Chạy một thao tác quan hệ và báo kết quả (chỉ báo thành công khi máy chủ đã xác nhận).
Future<bool> runRelationAction(BuildContext context, Future<void> Function() action, String ok) async {
  try {
    await action();
    Haptic.lightImpact();
    if (context.mounted) showToast(context, ok);
    return true;
  } catch (e) {
    if (context.mounted) showToast(context, _errText(e), error: true);
    return false;
  }
}

/// Hủy kết bạn có xác nhận (nêu rõ ảnh hưởng, dữ liệu được giữ).
Future<bool> confirmUnfriend(BuildContext context, WidgetRef ref, Map<String, dynamic> user) async {
  final name = user['displayName'] as String? ?? '';
  final ok = await confirm(
    context,
    'Hủy kết bạn với $name?',
    message:
        'Hai bạn sẽ không còn thấy bài viết chế độ "Bạn bè" của nhau. '
        'Lịch sử tin nhắn, ảnh và dữ liệu chung vẫn được giữ. $name không nhận được thông báo.',
    ok: 'Hủy kết bạn',
    danger: true,
  );
  if (!ok || !context.mounted) return false;
  return runRelationAction(context, () => ref.read(relationshipProvider).unfriend(user['id'] as String), 'Đã hủy kết bạn với $name');
}

/// Bỏ chặn có xác nhận. Không tự kết bạn lại, không khôi phục lời mời.
Future<bool> confirmUnblock(BuildContext context, WidgetRef ref, Map<String, dynamic> user) async {
  final name = user['displayName'] as String? ?? '';
  final ok = await confirm(
    context,
    'Bỏ chặn $name?',
    message: 'Hai bạn có thể tìm thấy và gửi lời mời kết bạn cho nhau. Quan hệ bạn bè cũ không tự khôi phục.',
    ok: 'Bỏ chặn',
  );
  if (!ok || !context.mounted) return false;
  return runRelationAction(context, () => ref.read(relationshipProvider).unblock(user['id'] as String), 'Đã bỏ chặn $name');
}

/// Kiểu nút trên nền gradient của hồ sơ: trắng đặc (hành động chính) hoặc trắng trong suốt viền mảnh.
ButtonStyle heroButtonStyle(Color color, {required bool solid}) => FilledButton.styleFrom(
  backgroundColor: solid ? Colors.white : Colors.white.withValues(alpha: 0.18),
  foregroundColor: solid ? color : Colors.white,
  disabledBackgroundColor: Colors.white.withValues(alpha: solid ? 0.7 : 0.12),
  disabledForegroundColor: solid ? color.withValues(alpha: 0.6) : Colors.white.withValues(alpha: 0.7),
  minimumSize: const Size.fromHeight(46),
  padding: const EdgeInsets.symmetric(horizontal: 12),
  side: solid ? null : BorderSide(color: Colors.white.withValues(alpha: 0.4)),
  textStyle: const TextStyle(fontWeight: FontWeight.w800),
);

Future<void> openDirectChat(BuildContext context, WidgetRef ref, Map<String, dynamic> user) async {
  final userId = user['id'] as String?;
  if (userId == null) return;
  Haptic.selectionClick();
  try {
    final c = await ref.read(friendsProvider).openDirect(userId);
    if (context.mounted) context.push('/chat/room', extra: c);
  } on ApiException catch (e) {
    if (!e.canceled && context.mounted) showToast(context, e.message, error: true);
  }
}

/// Nút quan hệ DÙNG CHUNG (tìm kiếm, hồ sơ, danh sách, lời mời):
/// Kết bạn · Đã gửi (Thu hồi) · Chấp nhận / Từ chối · Bạn bè (Nhắn tin / Hủy kết bạn / Chặn) · Bỏ chặn.
/// Đang xử lý → khoá nút người đó; trạng thái luôn lấy từ kho chuẩn.
class RelationshipAction extends ConsumerWidget {
  const RelationshipAction({super.key, required this.user, this.initial, this.initialFriendshipId, this.heroColor});
  final Map<String, dynamic> user;

  /// Đặt trên nền gradient của hồ sơ: nút cao 46, giãn hết chiều ngang ô chứa, màu trắng trong suốt
  /// (riêng "Kết bạn"/"Chấp nhận" là nút trắng đặc, chữ màu [heroColor]).
  final Color? heroColor;

  /// Quan hệ đã biết từ danh sách vừa tải (dùng khi kho chưa có).
  final String? initial;
  final String? initialFriendshipId;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final id = user['id'] as String;
    final name = user['displayName'] as String? ?? '';
    final (rel, busy) = ref.watch(relationshipProvider.select((s) => (s.of(id), s.isBusy(id))));
    final kind = rel?.kind ?? initial ?? 'none';
    final store = ref.read(relationshipProvider);
    if (rel == null && initial != null) {
      WidgetsBinding.instance.addPostFrameCallback((_) => store.seed(id, initial!, initialFriendshipId));
    }
    if (kind == 'self') return const SizedBox.shrink();

    Widget spinner(Color? c) => SizedBox.square(dimension: 16, child: CircularProgressIndicator(strokeWidth: 2, color: c));
    final scheme = Theme.of(context).colorScheme;
    final hero = heroColor;
    if (hero != null) return _hero(context, ref, kind: kind, busy: busy, store: store, id: id, name: name, color: hero, spinner: spinner);

    final Widget child = switch (kind) {
      'outgoing' => PopupMenuButton<String>(
        key: const ValueKey('outgoing'),
        enabled: !busy,
        tooltip: 'Lời mời đã gửi',
        onSelected: (_) => runRelationAction(context, () => store.cancelRequest(id), 'Đã thu hồi lời mời'),
        itemBuilder: (_) => [
          const PopupMenuItem(
            value: 'withdraw',
            child: ListTile(contentPadding: EdgeInsets.zero, leading: Icon(Icons.undo_rounded), title: Text('Thu hồi lời mời')),
          ),
        ],
        child: IgnorePointer(
          child: OutlinedButton.icon(
            onPressed: busy ? null : () {},
            icon: busy ? spinner(null) : const Icon(Icons.schedule_rounded, size: 18),
            label: const Text('Đã gửi'),
          ),
        ),
      ),
      'incoming' => Wrap(
        key: const ValueKey('incoming'),
        spacing: 6,
        runSpacing: 6,
        alignment: WrapAlignment.end,
        children: [
          FilledButton(
            onPressed: busy ? null : () => runRelationAction(context, () => store.accept(id), 'Hai bạn đã là bạn bè 🎉'),
            child: busy ? spinner(scheme.onPrimary) : const Text('Chấp nhận'),
          ),
          OutlinedButton(
            onPressed: busy ? null : () => runRelationAction(context, () => store.cancelRequest(id), 'Đã từ chối lời mời'),
            child: const Text('Từ chối'),
          ),
        ],
      ),
      'friend' => PopupMenuButton<String>(
        key: const ValueKey('friend'),
        enabled: !busy,
        tooltip: 'Tùy chọn bạn bè',
        onSelected: (v) async {
          switch (v) {
            case 'chat':
              await openDirectChat(context, ref, user);
            case 'unfriend':
              await confirmUnfriend(context, ref, user);
            case 'block':
              await blockUser(context, ref, userId: id, name: name);
          }
        },
        itemBuilder: (_) => const [
          PopupMenuItem(
            value: 'chat',
            child: ListTile(contentPadding: EdgeInsets.zero, leading: Icon(Icons.chat_bubble_rounded), title: Text('Nhắn tin')),
          ),
          PopupMenuItem(
            value: 'unfriend',
            child: ListTile(
              contentPadding: EdgeInsets.zero,
              leading: Icon(Icons.person_remove_rounded, color: AppColors.expense),
              title: Text('Hủy kết bạn'),
            ),
          ),
          PopupMenuItem(
            value: 'block',
            child: ListTile(
              contentPadding: EdgeInsets.zero,
              leading: Icon(Icons.block_rounded, color: AppColors.expense),
              title: Text('Chặn'),
            ),
          ),
        ],
        child: IgnorePointer(
          child: FilledButton.tonalIcon(
            onPressed: busy ? null : () {},
            icon: busy ? spinner(null) : const Icon(Icons.how_to_reg_rounded, size: 18),
            label: const Text('Bạn bè'),
          ),
        ),
      ),
      'blocked' => OutlinedButton(
        key: const ValueKey('blocked'),
        onPressed: busy ? null : () => confirmUnblock(context, ref, user),
        child: busy ? spinner(null) : const Text('Bỏ chặn'),
      ),
      _ => FilledButton.tonalIcon(
        key: const ValueKey('none'),
        onPressed: busy ? null : () => runRelationAction(context, () => store.sendRequest(id), 'Đã gửi lời mời kết bạn'),
        icon: busy ? spinner(null) : const Icon(Icons.person_add_alt_1_rounded, size: 18),
        label: const Text('Kết bạn'),
      ),
    };
    return AnimatedSwitcher(
      duration: const Duration(milliseconds: 220),
      transitionBuilder: (c, a) => FadeTransition(
        opacity: a,
        child: ScaleTransition(scale: Tween(begin: 0.92, end: 1.0).animate(a), child: c),
      ),
      child: child,
    );
  }

  /// Bố cục trên hồ sơ: mỗi nút lấp đầy ô; "Lời mời" chia đôi Chấp nhận / Từ chối.
  Widget _hero(
    BuildContext context,
    WidgetRef ref, {
    required String kind,
    required bool busy,
    required RelationshipStore store,
    required String id,
    required String name,
    required Color color,
    required Widget Function(Color?) spinner,
  }) {
    final solid = heroButtonStyle(color, solid: true);
    final ghost = heroButtonStyle(color, solid: false);
    Widget btn(ButtonStyle style, IconData icon, String label, VoidCallback? onPressed, {Key? key}) => SizedBox(
      key: key,
      width: double.infinity,
      child: FilledButton.icon(
        style: style,
        onPressed: busy ? null : onPressed,
        icon: busy ? spinner(style == solid ? color : Colors.white) : Icon(icon, size: 18),
        label: Text(label, maxLines: 1, overflow: TextOverflow.ellipsis),
      ),
    );
    Widget menu(Key key, String tooltip, Widget button, List<PopupMenuEntry<String>> items, void Function(String) onSelected) => PopupMenuButton<String>(
      key: key,
      enabled: !busy,
      tooltip: tooltip,
      position: PopupMenuPosition.under,
      onSelected: onSelected,
      itemBuilder: (_) => items,
      child: IgnorePointer(child: button),
    );

    final Widget child = switch (kind) {
      'outgoing' => menu(const ValueKey('outgoing'), 'Lời mời đã gửi', btn(ghost, Icons.schedule_rounded, 'Đã gửi lời mời', () {}), const [
        PopupMenuItem(
          value: 'withdraw',
          child: ListTile(contentPadding: EdgeInsets.zero, leading: Icon(Icons.undo_rounded), title: Text('Thu hồi lời mời')),
        ),
      ], (_) => runRelationAction(context, () => store.cancelRequest(id), 'Đã thu hồi lời mời')),
      'incoming' => Row(
        key: const ValueKey('incoming'),
        children: [
          Expanded(child: btn(solid, Icons.check_rounded, 'Chấp nhận', () => runRelationAction(context, () => store.accept(id), 'Hai bạn đã là bạn bè 🎉'))),
          const SizedBox(width: 10),
          Expanded(child: btn(ghost, Icons.close_rounded, 'Từ chối', () => runRelationAction(context, () => store.cancelRequest(id), 'Đã từ chối lời mời'))),
        ],
      ),
      'friend' => menu(
        const ValueKey('friend'),
        'Tùy chọn bạn bè',
        btn(ghost, Icons.how_to_reg_rounded, 'Bạn bè', () {}),
        const [
          PopupMenuItem(
            value: 'unfriend',
            child: ListTile(
              contentPadding: EdgeInsets.zero,
              leading: Icon(Icons.person_remove_rounded, color: AppColors.expense),
              title: Text('Hủy kết bạn'),
            ),
          ),
          PopupMenuItem(
            value: 'block',
            child: ListTile(
              contentPadding: EdgeInsets.zero,
              leading: Icon(Icons.block_rounded, color: AppColors.expense),
              title: Text('Chặn'),
            ),
          ),
        ],
        (v) async {
          if (v == 'unfriend') {
            await confirmUnfriend(context, ref, user);
          } else {
            await blockUser(context, ref, userId: id, name: name);
          }
        },
      ),
      'blocked' => btn(ghost, Icons.lock_open_rounded, 'Bỏ chặn', () => confirmUnblock(context, ref, user), key: const ValueKey('blocked')),
      _ => btn(
        solid,
        Icons.person_add_alt_1_rounded,
        'Kết bạn',
        () => runRelationAction(context, () => store.sendRequest(id), 'Đã gửi lời mời kết bạn'),
        key: const ValueKey('none'),
      ),
    };
    return AnimatedSwitcher(
      duration: const Duration(milliseconds: 220),
      switchInCurve: Curves.easeOutCubic,
      transitionBuilder: (c, a) => FadeTransition(
        opacity: a,
        child: ScaleTransition(scale: Tween(begin: 0.96, end: 1.0).animate(a), child: c),
      ),
      child: child,
    );
  }
}
