import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../core/ui.dart';
import '../data/app_update.dart';
import '../providers.dart';

/// Thanh "Có bản cập nhật mới" ở Tổng quan (Android phân phối trực tiếp). Tự theo dõi bộ cập nhật — trang chủ không dựng lại.
/// Không có bản mới → không chiếm chỗ. Hiện / ẩn bằng co giãn + mờ dần.
class AppUpdateBanner extends ConsumerWidget {
  const AppUpdateBanner({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    if (!AppUpdater.supported) return const SizedBox.shrink();
    final u = ref.watch(appUpdaterProvider);
    final show = u.showBanner;
    final r = u.release;
    final scheme = Theme.of(context).colorScheme;
    final text = switch (u.phase) {
      UpdatePhase.downloading => 'Đang tải bản ${r?.versionName ?? ''} · ${(u.progress * 100).round()}%',
      UpdatePhase.verifying => 'Đang kiểm tra bản ${r?.versionName ?? ''}...',
      UpdatePhase.ready => 'Bản ${r?.versionName ?? ''} đã tải xong · bấm để cài',
      _ => 'Có bản cập nhật mới ${r?.versionName ?? ''}',
    };
    return AnimatedSize(
      duration: const Duration(milliseconds: 280),
      curve: Curves.easeOutCubic,
      alignment: Alignment.topCenter,
      child: AnimatedSwitcher(
        duration: const Duration(milliseconds: 220),
        child: !show
            ? const SizedBox(width: double.infinity)
            : Padding(
                key: const ValueKey('update'),
                padding: const EdgeInsets.only(bottom: 10),
                child: Pressable(
                  onTap: () => GoRouter.of(context).push('/settings/app-update'),
                  child: Container(
                    padding: const EdgeInsets.fromLTRB(14, 6, 4, 6),
                    decoration: BoxDecoration(color: scheme.primary.withValues(alpha: 0.12), borderRadius: BorderRadius.circular(16)),
                    child: Row(
                      children: [
                        Icon(Icons.system_update_rounded, color: scheme.primary, size: 20),
                        const SizedBox(width: 10),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Text(
                                text,
                                style: TextStyle(color: scheme.primary, fontWeight: FontWeight.w700),
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                              ),
                              if (u.phase == UpdatePhase.available)
                                Text(
                                  'Bấm để xem và cập nhật',
                                  style: TextStyle(color: scheme.onSurfaceVariant, fontSize: 12),
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                ),
                            ],
                          ),
                        ),
                        if (u.phase == UpdatePhase.available)
                          IconButton(
                            tooltip: 'Ẩn thông báo bản này',
                            visualDensity: VisualDensity.compact,
                            onPressed: u.hideBanner,
                            icon: Icon(Icons.close_rounded, size: 18, color: scheme.onSurfaceVariant),
                          )
                        else
                          const SizedBox(width: 10),
                      ],
                    ),
                  ),
                ),
              ),
      ),
    );
  }
}
