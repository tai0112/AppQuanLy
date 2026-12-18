import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../core/format.dart';
import '../core/ui.dart';
import '../data/local_store.dart';
import '../providers.dart';

/// Thông báo giao dịch sửa trên máy này bị thay bằng bản đã sửa trên web (revision_conflict).
/// Bản nháp không mất: người dùng xem lại, áp dụng lại bản của mình hoặc giữ bản web. Ẩn hoàn toàn khi không có xung đột.
class TxnConflictBanner extends ConsumerWidget {
  const TxnConflictBanner({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final store = ref.watch(storeProvider);
    final list = store.txnConflicts();
    return AnimatedSize(
      duration: const Duration(milliseconds: 260),
      curve: Curves.easeOutCubic,
      child: list.isEmpty
          ? const SizedBox(width: double.infinity)
          : Padding(
              padding: const EdgeInsets.fromLTRB(16, 10, 16, 0),
              child: AppCard(
                padding: const EdgeInsets.fromLTRB(14, 10, 8, 10),
                onTap: () => _open(context, store),
                child: Row(
                  children: [
                    Icon(Icons.sync_problem_rounded, color: Theme.of(context).colorScheme.tertiary),
                    const SizedBox(width: 10),
                    Expanded(child: Text('${list.length} giao dịch bạn sửa trên máy này đã được sửa trên web trước đó. Chạm để đối chiếu.')),
                    const Icon(Icons.chevron_right_rounded),
                  ],
                ),
              ),
            ),
    );
  }

  static Future<void> _open(BuildContext context, LocalStore store) => showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    showDragHandle: true,
    builder: (ctx) => ListenableBuilder(
      listenable: store,
      builder: (ctx, _) {
        final list = store.txnConflicts();
        if (list.isEmpty) return const SizedBox(height: 120, child: Center(child: Text('Đã xử lý xong')));
        return SafeArea(
          child: ListView(
            shrinkWrap: true,
            padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
            children: [
              Text('Bản nháp trên máy này', style: Theme.of(ctx).textTheme.titleMedium),
              const SizedBox(height: 4),
              const Text('Máy chủ giữ bản đã sửa trên web. Áp dụng lại nếu bản của bạn đúng hơn, hoặc bỏ bản nháp.'),
              const SizedBox(height: 12),
              for (final d in list) _row(ctx, store, d),
            ],
          ),
        );
      },
    ),
  );

  static Widget _row(BuildContext ctx, LocalStore store, Map<String, dynamic> d) {
    final server = store.get(E.transactions, d['id'] as String);
    final amount = (d['amount'] as num?)?.toDouble() ?? 0;
    final serverAmount = (server?['amount'] as num?)?.toDouble();
    final deleted = d['deletedAt'] != null;
    return Card(
      margin: const EdgeInsets.only(bottom: 8),
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              deleted ? 'Bạn đã xoá giao dịch này' : 'Bản của bạn: ${Fmt.money(amount)}${(d['note'] as String?)?.isNotEmpty == true ? ' · ${d['note']}' : ''}',
            ),
            Text(server == null ? 'Đang tải bản máy chủ…' : 'Bản trên máy chủ: ${Fmt.money(serverAmount ?? 0)}', style: Theme.of(ctx).textTheme.bodySmall),
            const SizedBox(height: 8),
            Row(
              mainAxisAlignment: MainAxisAlignment.end,
              children: [
                TextButton(onPressed: () => store.dismissTxnConflict(d['id'] as String), child: const Text('Giữ bản web')),
                const SizedBox(width: 8),
                FilledButton.tonal(
                  onPressed: server == null ? null : () => store.reapplyTxnConflict(d['id'] as String),
                  child: const Text('Áp dụng lại bản của tôi'),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}
