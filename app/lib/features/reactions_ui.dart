import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart' show CustomSemanticsAction;
import 'package:flutter_riverpod/legacy.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../core/theme.dart';
import '../core/motion.dart';
import '../core/ui.dart';
import '../data/api.dart';
import '../data/reactions.dart';
import '../providers.dart';
import 'social.dart' show UserAvatar, openProfile, reactionEmoji;

/// Kho cảm xúc theo tài khoản: đổi tài khoản → kho mới (không lẫn dữ liệu). Nghe realtime "PostReactions".
final reactionStoreProvider = ChangeNotifierProvider<ReactionStore>((ref) {
  ref.watch(sessionProvider.select((s) => s.userId));
  final api = ref.read(apiProvider);
  final store = ReactionStore(
    (id, kind) =>
        kind == null ? api.delete<Map<String, dynamic>>('/posts/$id/reactions') : api.post<Map<String, dynamic>>('/posts/$id/reactions', {'kind': kind}),
  );
  final sub = ref.read(realtimeProvider).events.listen((e) {
    if (e.method == 'PostReactions') store.applyRealtime(e.data);
  });
  ref.onDispose(sub.cancel);
  return store;
});

/// Hàng tổng cảm xúc: tối đa 3 loại nhiều nhất + tổng. Bấm → bảng chi tiết. Không có cảm xúc → không hiện gì (không emoji giả).
class ReactionSummary extends StatelessWidget {
  const ReactionSummary({super.key, required this.view, required this.onTap});
  final ReactionView view;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    if (view.total <= 0) return const SizedBox.shrink();
    final top = view.top();
    final scheme = Theme.of(context).colorScheme;
    final label = top.isEmpty ? '${view.total} cảm xúc' : '${view.total}';
    return Semantics(
      button: true,
      label: '${view.total} lượt cảm xúc${top.isEmpty ? '' : ', nhiều nhất: ${top.map((k) => reactionNames[k]).join(', ')}'}. Xem ai đã bày tỏ',
      excludeSemantics: true,
      child: InkWell(
        borderRadius: BorderRadius.circular(99),
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 4, horizontal: 2),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              for (final k in top)
                Padding(
                  padding: const EdgeInsets.only(right: 1),
                  child: Text(reactionEmoji[k] ?? '', style: const TextStyle(fontSize: 14)),
                ),
              if (top.isNotEmpty) const SizedBox(width: 4),
              Flexible(
                child: Text(
                  label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(fontSize: 13, color: scheme.onSurfaceVariant),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Nút Cảm xúc: chạm = Thích / bỏ; nhấn giữ hoặc chuột phải = chọn 1 trong 6 loại.
class ReactionButton extends StatelessWidget {
  const ReactionButton({super.key, required this.mine, required this.onSet});
  final int? mine;
  final ValueChanged<int?> onSet;

  Future<void> _pick(BuildContext context) async {
    final k = await pickReaction(context, mine);
    if (k != null) onSet(k == mine ? null : k);
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final name = mine == null ? 'Thích' : reactionNames[mine] ?? 'Thích';
    return Semantics(
      button: true,
      label: mine == null ? 'Thích' : 'Đã bày tỏ: $name. Chạm để bỏ',
      hint: 'Nhấn giữ để chọn cảm xúc khác',
      customSemanticsActions: {CustomSemanticsAction(label: 'Chọn cảm xúc'): () => _pick(context)},
      excludeSemantics: true,
      child: GestureDetector(
        onSecondaryTap: () => _pick(context),
        child: Pressable(
          onTap: () {
            Haptic.lightImpact();
            onSet(mine == null ? 1 : null);
          },
          onLongPress: () {
            Haptic.selectionClick();
            _pick(context);
          },
          child: Padding(
            padding: const EdgeInsets.symmetric(vertical: 8),
            child: Row(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                AnimatedSwitcher(
                  duration: const Duration(milliseconds: 220),
                  transitionBuilder: (c, a) => ScaleTransition(scale: a, child: c),
                  child: mine == null
                      ? const Icon(Icons.thumb_up_outlined, key: ValueKey('none'), size: 20)
                      : Text(reactionEmoji[mine] ?? '👍', key: ValueKey(mine), style: const TextStyle(fontSize: 18)),
                ),
                const SizedBox(width: 6),
                Flexible(
                  child: Text(
                    name,
                    maxLines: 1,
                    overflow: TextOverflow.fade,
                    softWrap: false,
                    style: TextStyle(fontWeight: FontWeight.w600, color: mine == null ? null : scheme.primary),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// Bảng chọn 6 cảm xúc (có chữ dưới mỗi biểu tượng). Trả về loại đã chọn.
Future<int?> pickReaction(BuildContext context, int? mine) => showModalBottomSheet<int>(
  sheetAnimationStyle: kSheetAnim,
  context: context,
  builder: (c) {
    final scheme = Theme.of(c).colorScheme;
    return SafeArea(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(8, 16, 8, 12),
        child: Wrap(
          alignment: WrapAlignment.spaceEvenly,
          runSpacing: 8,
          children: [
            for (final e in reactionEmoji.entries)
              Semantics(
                button: true,
                selected: e.key == mine,
                label: reactionNames[e.key],
                excludeSemantics: true,
                child: Pressable(
                  onTap: () => Navigator.pop(c, e.key),
                  child: Container(
                    width: 58,
                    padding: const EdgeInsets.symmetric(vertical: 6),
                    decoration: BoxDecoration(
                      color: e.key == mine ? scheme.primary.withValues(alpha: 0.14) : null,
                      borderRadius: BorderRadius.circular(AppRadius.md),
                    ),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Text(e.value, style: const TextStyle(fontSize: 32)),
                        const SizedBox(height: 2),
                        Text(
                          reactionNames[e.key]!,
                          textAlign: TextAlign.center,
                          style: TextStyle(fontSize: 11, fontWeight: FontWeight.w600, color: scheme.onSurfaceVariant),
                        ),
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

/// Mở bảng "Ai đã bày tỏ cảm xúc": chip theo loại (đủ chữ) + danh sách phân trang.
Future<void> showReactors(BuildContext context, {required String postId, required ReactionView view}) => showModalBottomSheet<void>(
  context: context,
  isScrollControlled: true,
  showDragHandle: true,
  useSafeArea: true,
  sheetAnimationStyle: kSheetAnim,
  builder: (_) => ReactorsSheet(postId: postId, view: view),
);

class ReactorsSheet extends ConsumerStatefulWidget {
  const ReactorsSheet({super.key, required this.postId, required this.view});
  final String postId;
  final ReactionView view;

  @override
  ConsumerState<ReactorsSheet> createState() => _ReactorsSheetState();
}

class _ReactorsSheetState extends ConsumerState<ReactorsSheet> {
  /// null = tất cả.
  int? kind;
  final _pages = <int?, ({List<Map<String, dynamic>> items, String? cursor, bool done})>{};
  bool loading = false;
  String? error;
  bool gone = false;
  int _gen = 0;

  /// Hướng chuyển tab (1 = sang phải theo thứ tự chip, -1 = sang trái) cho hiệu ứng trượt nhẹ của vùng danh sách.
  int _dir = 1;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load({bool more = false}) async {
    final k = kind;
    final cur = _pages[k];
    if (loading || (more && (cur == null || cur.done))) return;
    final gen = ++_gen;
    setState(() {
      loading = true;
      error = null;
    });
    try {
      final r = await ref
          .read(apiProvider)
          .get<Map<String, dynamic>>(
            '/posts/${widget.postId}/reactions',
            query: {'kind': ?k, if (more && cur?.cursor != null) 'cursor': cur!.cursor, 'limit': 20},
          );
      if (!mounted || gen != _gen) return; // đã đổi bộ lọc → bỏ kết quả cũ
      final items = (r['items'] as List).cast<Map<String, dynamic>>();
      final next = r['nextCursor'] as String?;
      setState(() {
        final seen = {for (final i in more ? cur!.items : const <Map<String, dynamic>>[]) (i['user'] as Map)['id']};
        _pages[k] = (
          items: [...?(more ? cur?.items : null), ...items.where((i) => !seen.contains((i['user'] as Map)['id']))],
          cursor: next,
          done: next == null,
        );
      });
    } on ApiException catch (e) {
      if (!mounted || gen != _gen) return;
      setState(() {
        if (e.status == 404) {
          gone = true; // mất quyền xem bài / bài đã xoá → không giữ danh sách cũ
          _pages.clear();
        } else {
          error = e.offline ? 'Đang offline, chưa tải được danh sách' : e.message;
        }
      });
    } finally {
      if (mounted && gen == _gen) setState(() => loading = false);
    }
  }

  void _select(int? k, List<int?> order) {
    if (k == kind) return;
    Haptic.selectionClick();
    _gen++; // huỷ kết quả đang chờ của bộ lọc cũ
    setState(() {
      _dir = order.indexOf(k) >= order.indexOf(kind) ? 1 : -1;
      kind = k;
      loading = false;
      error = null;
    });
    if (_pages[k] == null) _load();
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final v = ref.watch(reactionStoreProvider.select((s) => s.knows(widget.postId) ? s.viewOf(widget.postId) : null)) ?? widget.view;
    final page = _pages[kind];
    final order = <int?>[null, for (final e in v.sorted) e.key];
    final reduced = Motion.of(context);
    final shownKind = kind;

    // Vùng danh sách: chỉ phần này đổi khi chuyển tab (tiêu đề + chip đứng yên). Khoá theo (tab, trạng thái) → tải thêm nối
    // tại chỗ, không chạy lại hiệu ứng. Danh sách mỗi tab nhớ vị trí cuộn riêng (PageStorageKey).
    final Widget body;
    final String state;
    if (gone) {
      state = 'gone';
      body = const EmptyState(icon: Icons.lock_outline_rounded, title: 'Không còn xem được', subtitle: 'Bài viết đã bị xoá hoặc bạn không còn quyền xem');
    } else if (error != null && (page == null || page.items.isEmpty)) {
      state = 'error';
      body = EmptyState(
        icon: Icons.cloud_off_rounded,
        title: 'Chưa tải được danh sách',
        subtitle: error,
        action: FilledButton.tonalIcon(onPressed: _load, icon: const Icon(Icons.refresh_rounded), label: const Text('Thử lại')),
      );
    } else if (page == null) {
      state = 'loading';
      body = const SkeletonList(count: 5);
    } else if (page.items.isEmpty) {
      state = 'empty';
      body = const EmptyState(icon: Icons.sentiment_neutral_rounded, title: 'Chưa có ai', compact: true);
    } else {
      state = 'list';
      body = NotificationListener<ScrollNotification>(
        onNotification: (n) {
          // Danh sách tab cũ đang mờ dần cũng phát cuộn → chỉ tab đang chọn mới được tải thêm
          if (shownKind == kind && n.metrics.extentAfter < 200) _load(more: true);
          return false;
        },
        child: ListView.builder(
          key: PageStorageKey('reactors:$shownKind'),
          padding: const EdgeInsets.fromLTRB(8, 4, 8, 24),
          itemCount: page.items.length + 1,
          itemBuilder: (c, i) {
            if (i == page.items.length) {
              if (loading) {
                return const Padding(
                  padding: EdgeInsets.all(16),
                  child: Center(child: CircularProgressIndicator(strokeWidth: 2)),
                );
              }
              if (error != null) {
                return Center(
                  child: TextButton.icon(onPressed: () => _load(more: true), icon: const Icon(Icons.refresh_rounded), label: const Text('Thử lại')),
                );
              }
              return const SizedBox(height: 8);
            }
            final it = page.items[i];
            final u = (it['user'] as Map).cast<String, dynamic>();
            final k = (it['kind'] as num?)?.toInt();
            return ListTile(
              key: ValueKey(u['id']),
              onTap: () {
                Navigator.of(context).pop();
                openProfile(context, u);
              },
              leading: Stack(
                clipBehavior: Clip.none,
                children: [
                  UserAvatar(u, radius: 20),
                  Positioned(right: -4, bottom: -4, child: Text(reactionEmoji[k] ?? '', style: const TextStyle(fontSize: 15))),
                ],
              ),
              title: Text(u['displayName'] as String? ?? '', style: const TextStyle(fontWeight: FontWeight.w700)),
              subtitle: Text(reactionNames[k] ?? '', style: TextStyle(color: scheme.onSurfaceVariant)),
            );
          },
        ),
      );
    }
    final dir = _dir;

    return SizedBox(
      height: MediaQuery.sizeOf(context).height * 0.7,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          const Padding(
            padding: EdgeInsets.fromLTRB(16, 0, 16, 8),
            child: Text('Cảm xúc', style: TextStyle(fontSize: 18, fontWeight: FontWeight.w800)),
          ),
          SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            padding: const EdgeInsets.symmetric(horizontal: 12),
            child: Row(
              children: [
                Padding(
                  padding: const EdgeInsets.only(right: 6),
                  child: ChoiceChip(label: Text('Tất cả · ${v.total}'), selected: kind == null, onSelected: (_) => _select(null, order)),
                ),
                for (final e in v.sorted)
                  Padding(
                    padding: const EdgeInsets.only(right: 6),
                    child: ChoiceChip(
                      label: Text('${reactionEmoji[e.key]} ${reactionNames[e.key]} · ${e.value}'),
                      selected: kind == e.key,
                      onSelected: (_) => _select(e.key, order),
                    ),
                  ),
              ],
            ),
          ),
          const SizedBox(height: 4),
          Expanded(
            child: AnimatedSwitcher(
              // Mất quyền / bài bị xoá → thay ngay, không để danh sách cũ mờ dần
              duration: gone ? Duration.zero : (reduced ? const Duration(milliseconds: 120) : const Duration(milliseconds: 200)),
              switchInCurve: Curves.easeOutCubic,
              switchOutCurve: Curves.easeInCubic,
              layoutBuilder: (cur, prev) => Stack(fit: StackFit.expand, children: [if (!gone) ...prev, ?cur]),
              transitionBuilder: (c, a) {
                final incoming = c.key == ValueKey((shownKind, state));
                return FadeTransition(
                  opacity: a,
                  child: reduced
                      ? c
                      : SlideTransition(
                          position: Tween(begin: Offset((incoming ? dir : -dir) * 0.06, 0), end: Offset.zero).animate(a),
                          child: c,
                        ),
                );
              },
              child: KeyedSubtree(key: ValueKey((shownKind, state)), child: body),
            ),
          ),
        ],
      ),
    );
  }
}
