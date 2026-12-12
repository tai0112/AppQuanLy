import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../core/motion.dart';
import '../core/theme.dart';
import '../core/ui.dart';
import '../data/post_streak.dart';

String _dm(String? ymd) {
  final d = DateTime.tryParse(ymd ?? '');
  return d == null ? '' : '${d.day}/${d.month}';
}

/// Thẻ gọn "Chuỗi đăng bài" (bảng tin / hồ sơ của chính mình): số ngày + trạng thái hôm nay; chạm → chi tiết.
/// Chỉ hiện lời mời khôi phục khi thật sự khôi phục được (máy chủ quyết định).
class PostStreakCard extends ConsumerStatefulWidget {
  const PostStreakCard({super.key});

  @override
  ConsumerState<PostStreakCard> createState() => _PostStreakCardState();
}

class _PostStreakCardState extends ConsumerState<PostStreakCard> {
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) ref.read(postStreakProvider).refresh();
    });
  }

  @override
  Widget build(BuildContext context) {
    final c = ref.watch(postStreakProvider);
    final st = c.state;
    final scheme = Theme.of(context).colorScheme;
    if (st == null) return const SizedBox.shrink(); // chưa có số liệu → không chiếm chỗ (không hiện số giả)
    final canRecover = st.recoverableMissedDay != null;
    final label = st.currentDays > 0 ? '${st.currentDays} ngày đăng liên tiếp' : 'Bắt đầu chuỗi đăng bài';
    final sub = canRecover
        ? 'Bỏ lỡ ngày ${_dm(st.recoverableMissedDay)} · có thể khôi phục'
        : st.postedToday
        ? 'Hôm nay đã đăng'
        : (st.currentDays > 0 ? 'Đăng hôm nay để giữ chuỗi' : 'Đăng một bài để bắt đầu');
    return Padding(
      padding: const EdgeInsets.only(bottom: 10),
      child: Semantics(
        button: true,
        label: 'Chuỗi đăng bài: $label. $sub. Xem chi tiết',
        excludeSemantics: true,
        child: Pressable(
          key: const ValueKey('postStreakCard'),
          onTap: () => showPostStreakSheet(context),
          child: AppCard(
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
            child: Row(
              children: [
                Text(st.currentDays > 0 ? '🔥' : '✨', style: const TextStyle(fontSize: 22)),
                const SizedBox(width: 10),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      AnimatedSwitcher(
                        duration: Motion.d(context, const Duration(milliseconds: 200)),
                        child: Text(
                          label,
                          key: ValueKey(label),
                          style: const TextStyle(fontWeight: FontWeight.w800),
                        ),
                      ),
                      Text(sub, style: TextStyle(fontSize: 12, color: canRecover ? AppColors.warning : scheme.onSurfaceVariant)),
                    ],
                  ),
                ),
                Icon(Icons.chevron_right_rounded, color: scheme.onSurfaceVariant),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

Future<void> showPostStreakSheet(BuildContext context) => showModalBottomSheet<void>(
  context: context,
  isScrollControlled: true,
  showDragHandle: true,
  useSafeArea: true,
  sheetAnimationStyle: kSheetAnim,
  builder: (_) => const _PostStreakSheet(),
);

class _PostStreakSheet extends ConsumerWidget {
  const _PostStreakSheet();

  Future<void> _recover(BuildContext context, WidgetRef ref, PostStreakState st) async {
    final missed = st.recoverableMissedDay!;
    final deadline = st.recoverDeadline;
    final ok = await confirm(
      context,
      'Khôi phục chuỗi?',
      message:
          'Nối chuỗi qua ngày ${_dm(missed)} (ngày bỏ lỡ không được cộng vào số ngày đăng).\n'
          'Dùng 1 lượt — tháng này còn ${st.recoveriesLeft}/${st.monthly} lượt'
          '${deadline == null ? '' : ', hạn đến ${deadline.hour.toString().padLeft(2, '0')}:${deadline.minute.toString().padLeft(2, '0')} hôm nay'}.',
      ok: 'Khôi phục',
    );
    if (!ok || !context.mounted) return;
    final err = await ref.read(postStreakProvider).recover(missed);
    if (!context.mounted) return;
    showToast(context, err ?? 'Đã khôi phục chuỗi', error: err != null);
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final c = ref.watch(postStreakProvider);
    final st = c.state;
    final scheme = Theme.of(context).colorScheme;
    Widget stat(String value, String label) => Expanded(
      child: Column(
        children: [
          Text(value, style: const TextStyle(fontSize: 24, fontWeight: FontWeight.w800)),
          Text(
            label,
            textAlign: TextAlign.center,
            style: TextStyle(fontSize: 12, color: scheme.onSurfaceVariant),
          ),
        ],
      ),
    );
    return SingleChildScrollView(
      padding: const EdgeInsets.fromLTRB(16, 0, 16, 24),
      child: st == null
          ? Padding(
              padding: const EdgeInsets.all(24),
              child: Center(child: c.error != null ? Text(c.error!) : const CircularProgressIndicator()),
            )
          : Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                const Text('Chuỗi đăng bài', style: TextStyle(fontSize: 18, fontWeight: FontWeight.w800)),
                const SizedBox(height: 12),
                Row(
                  children: [
                    stat('${st.currentDays}', 'Chuỗi hiện tại'),
                    stat('${st.longestDays}', 'Dài nhất'),
                    stat('${st.recoveriesLeft}/${st.monthly}', 'Lượt khôi phục\ncòn tháng này'),
                  ],
                ),
                const SizedBox(height: 14),
                ListTile(
                  contentPadding: EdgeInsets.zero,
                  leading: Icon(
                    st.postedToday ? Icons.check_circle_rounded : Icons.schedule_rounded,
                    color: st.postedToday ? AppColors.income : scheme.onSurfaceVariant,
                  ),
                  title: Text(st.postedToday ? 'Hôm nay đã đăng' : 'Hôm nay chưa đăng'),
                  subtitle: const Text('Mỗi ngày (giờ Việt Nam) có ít nhất một bài là đủ; nhiều bài trong ngày tính một lần.'),
                ),
                if (st.recoverableMissedDay != null) ...[
                  const SizedBox(height: 6),
                  Container(
                    padding: const EdgeInsets.all(12),
                    decoration: BoxDecoration(color: AppColors.warning.withValues(alpha: 0.12), borderRadius: BorderRadius.circular(AppRadius.md)),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        Text('Bạn bỏ lỡ ngày ${_dm(st.recoverableMissedDay)}', style: const TextStyle(fontWeight: FontWeight.w700)),
                        const SizedBox(height: 4),
                        const Text('Hôm nay bạn đã đăng lại — có thể dùng một lượt để nối chuỗi trước khi hết ngày.'),
                        const SizedBox(height: 8),
                        FilledButton.icon(
                          key: const ValueKey('recoverStreak'),
                          onPressed: c.recovering ? null : () => _recover(context, ref, st),
                          icon: c.recovering
                              ? const SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2))
                              : const Icon(Icons.restore_rounded),
                          label: const Text('Khôi phục chuỗi'),
                        ),
                      ],
                    ),
                  ),
                ],
                if (st.recoveries.isNotEmpty) ...[
                  const SizedBox(height: 14),
                  Text(
                    'Đã khôi phục',
                    style: TextStyle(fontWeight: FontWeight.w700, color: scheme.onSurfaceVariant),
                  ),
                  for (final r in st.recoveries.take(5))
                    Padding(
                      padding: const EdgeInsets.only(top: 4),
                      child: Text('• Nối qua ngày ${_dm(r['missedDay'] as String?)} (bấm ngày ${_dm(r['claimDay'] as String?)})'),
                    ),
                ],
                const SizedBox(height: 10),
                Text(
                  'Mỗi tháng có ${st.monthly} lượt khôi phục. Chỉ nối được khi bỏ lỡ đúng một ngày, đã đăng lại hôm sau và bấm trong ngày đó.',
                  style: TextStyle(fontSize: 12, color: scheme.onSurfaceVariant),
                ),
                const SizedBox(height: 6),
                Text(
                  'Bạn bè thấy số ngày hiện tại (🔥) cạnh tên bạn. Số này tính cả những ngày bạn chỉ đăng bài riêng tư, '
                  'nhưng bạn bè không thấy nội dung, ngày đăng hay lượt khôi phục của bạn.',
                  key: const ValueKey('streakPrivacyNote'),
                  style: TextStyle(fontSize: 12, color: scheme.onSurfaceVariant),
                ),
              ],
            ),
    );
  }
}
