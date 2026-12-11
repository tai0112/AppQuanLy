import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../core/format.dart';
import '../core/theme.dart';
import '../core/ui.dart';
import '../data/app_update.dart';
import '../providers.dart';

/// Cài đặt › Giới thiệu › Cập nhật ứng dụng (Android phân phối APK trực tiếp).
/// Chỉ kiểm tra khi người dùng bấm. Mọi bước có thể huỷ / thử lại; LinTin vẫn dùng bình thường nếu không cập nhật.
class AppUpdatePage extends ConsumerStatefulWidget {
  const AppUpdatePage({super.key});

  @override
  ConsumerState<AppUpdatePage> createState() => _AppUpdatePageState();
}

class _AppUpdatePageState extends ConsumerState<AppUpdatePage> {
  late final AppLifecycleListener _life;

  @override
  void initState() {
    super.initState();
    final u = ref.read(appUpdaterProvider);
    WidgetsBinding.instance.addPostFrameCallback((_) => u.load());
    // Quay lại từ cài đặt hệ thống (cấp quyền cài) / trình cài → xem lại quyền
    _life = AppLifecycleListener(onResume: () => ref.read(appUpdaterProvider).onResume());
  }

  @override
  void dispose() {
    _life.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final u = ref.watch(appUpdaterProvider);
    final scheme = Theme.of(context).colorScheme;
    final app = u.installed;
    final store = ref.read(storeProvider);
    final pendingSync = store.dirtyRecords().length + store.outbox().length + store.pendingUploads().length;
    final done = u.lastSuccess?.split('|');

    return Scaffold(
      appBar: AppBar(title: const Text('Cập nhật ứng dụng')),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(16, 8, 16, 32),
        children: [
          AppCard(
            child: Row(
              children: [
                Container(
                  width: 48,
                  height: 48,
                  decoration: BoxDecoration(color: scheme.primary.withValues(alpha: 0.12), borderRadius: BorderRadius.circular(14)),
                  child: Icon(Icons.system_update_rounded, color: scheme.primary),
                ),
                const SizedBox(width: 14),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text('Phiên bản hiện tại', style: TextStyle(fontSize: 12.5, color: scheme.onSurfaceVariant)),
                      const SizedBox(height: 2),
                      Text(app == null ? '—' : 'LinTin ${app.versionName}', style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w700)),
                      if (app != null) Text('Mã bản dựng ${app.versionCode}', style: TextStyle(fontSize: 12.5, color: scheme.onSurfaceVariant)),
                    ],
                  ),
                ),
              ],
            ),
          ),
          if (done != null && done.length >= 3 && app != null && int.tryParse(done[1]) == app.versionCode) ...[
            const SizedBox(height: 10),
            _Banner(
              icon: Icons.check_circle_rounded,
              color: AppColors.income,
              text: 'Đã cập nhật lên ${done[0]}${DateTime.tryParse(done[2]) == null ? '' : ' lúc ${Fmt.dateTime(DateTime.parse(done[2]))}'}.',
            ),
          ],
          const SizedBox(height: 12),
          AnimatedSize(
            duration: const Duration(milliseconds: 260),
            curve: Curves.easeOutCubic,
            alignment: Alignment.topCenter,
            child: AnimatedSwitcher(
              duration: const Duration(milliseconds: 260),
              switchInCurve: Curves.easeOutCubic,
              switchOutCurve: Curves.easeInCubic,
              transitionBuilder: (child, a) => FadeTransition(
                opacity: a,
                child: SlideTransition(
                  position: Tween(begin: const Offset(0, 0.04), end: Offset.zero).animate(a),
                  child: child,
                ),
              ),
              child: KeyedSubtree(key: ValueKey((u.phase, u.needsPermission)), child: _status(context, u)),
            ),
          ),
          AnimatedSwitcher(
            duration: const Duration(milliseconds: 220),
            child: u.note == null
                ? const SizedBox.shrink()
                : Padding(
                    key: ValueKey(u.note),
                    padding: const EdgeInsets.only(top: 10),
                    child: _Banner(icon: Icons.info_rounded, color: scheme.primary, text: u.note!),
                  ),
          ),
          const SizedBox(height: 16),
          if (pendingSync > 0)
            Padding(
              padding: const EdgeInsets.only(bottom: 10),
              child: _Banner(
                icon: Icons.cloud_upload_rounded,
                color: AppColors.warning,
                text: 'Còn $pendingSync thay đổi chờ đồng bộ. Cài đè giữ nguyên dữ liệu trên máy, nhưng nên mở mạng để đồng bộ trước khi cập nhật.',
              ),
            ),
          Text(
            'Bản cập nhật được tải từ máy chủ phát hành của LinTin qua HTTPS, kiểm tra mã SHA-256, gói và chữ ký trước khi mở trình cài đặt của Android. '
            'Android sẽ hỏi bạn xác nhận; dữ liệu, đăng nhập và mục chờ đồng bộ được giữ nguyên.',
            style: TextStyle(fontSize: 12.5, height: 1.4, color: scheme.onSurfaceVariant),
          ),
        ],
      ),
    );
  }

  Widget _status(BuildContext context, AppUpdater u) {
    final scheme = Theme.of(context).colorScheme;
    final r = u.release;
    switch (u.phase) {
      case UpdatePhase.idle:
        return _StatusCard(
          icon: Icons.travel_explore_rounded,
          color: scheme.primary,
          title: 'Kiểm tra bản mới',
          subtitle: 'LinTin chỉ kiểm tra khi bạn bấm.',
          actions: [FilledButton.icon(onPressed: u.check, icon: const Icon(Icons.refresh_rounded), label: const Text('Kiểm tra cập nhật'))],
        );
      case UpdatePhase.checking:
        return _StatusCard(icon: null, color: scheme.primary, title: 'Đang kiểm tra…', subtitle: 'Đang hỏi máy chủ phát hành');
      case UpdatePhase.upToDate:
        return _StatusCard(
          icon: Icons.verified_rounded,
          color: AppColors.income,
          title: 'Bạn đang dùng bản mới nhất',
          actions: [OutlinedButton.icon(onPressed: u.check, icon: const Icon(Icons.refresh_rounded), label: const Text('Kiểm tra lại'))],
        );
      case UpdatePhase.available:
        return _StatusCard(
          icon: Icons.new_releases_rounded,
          color: scheme.primary,
          title: 'Có bản mới: ${r!.versionName}',
          subtitle: [
            'Dung lượng ${formatBytes(r.sizeBytes)}',
            if (r.publishedAt != null) 'phát hành ${Fmt.date(r.publishedAt!)}',
            if (u.received > 0) 'đã tải ${formatBytes(u.received)}',
          ].join(' · '),
          body: r.releaseNotes == null ? null : _Notes(r.releaseNotes!),
          actions: [
            FilledButton.icon(onPressed: u.download, icon: const Icon(Icons.download_rounded), label: Text(u.received > 0 ? 'Tải tiếp' : 'Tải bản cập nhật')),
            TextButton(onPressed: u.dismiss, child: const Text('Để sau')),
          ],
        );
      case UpdatePhase.downloading:
        return _StatusCard(
          icon: Icons.downloading_rounded,
          color: scheme.primary,
          title: 'Đang tải ${r?.versionName ?? ''}',
          subtitle: '${formatBytes(u.received)} / ${formatBytes(r?.sizeBytes ?? 0)} · ${(u.progress * 100).floor()}%',
          body: TweenAnimationBuilder<double>(
            tween: Tween(end: u.progress),
            duration: const Duration(milliseconds: 220),
            curve: Curves.easeOut,
            builder: (_, v, _) => ClipRRect(
              borderRadius: BorderRadius.circular(6),
              child: LinearProgressIndicator(value: v, minHeight: 8),
            ),
          ),
          actions: [OutlinedButton.icon(onPressed: u.cancelDownload, icon: const Icon(Icons.close_rounded), label: const Text('Huỷ tải'))],
        );
      case UpdatePhase.verifying:
        return _StatusCard(icon: null, color: scheme.primary, title: 'Đang kiểm tra tệp…', subtitle: 'Đối chiếu SHA-256, gói, phiên bản và chữ ký');
      case UpdatePhase.ready:
        if (u.needsPermission) {
          return _StatusCard(
            icon: Icons.admin_panel_settings_rounded,
            color: AppColors.warning,
            title: 'Cần cho phép cài từ LinTin',
            subtitle:
                'Android yêu cầu bạn cho phép LinTin cài ứng dụng (chỉ dùng để cài bản cập nhật của chính LinTin). '
                'Bật "Cho phép từ nguồn này" rồi quay lại đây.',
            actions: [
              FilledButton.icon(onPressed: u.openInstallSettings, icon: const Icon(Icons.settings_rounded), label: const Text('Mở cài đặt')),
              TextButton(onPressed: u.install, child: const Text('Tôi đã cho phép')),
            ],
          );
        }
        return _StatusCard(
          icon: Icons.task_alt_rounded,
          color: AppColors.income,
          title: 'Sẵn sàng cài ${r?.versionName ?? ''}',
          subtitle: 'Tệp đã được kiểm tra.',
          actions: [
            FilledButton.icon(onPressed: u.install, icon: const Icon(Icons.install_mobile_rounded), label: const Text('Cài đặt')),
            TextButton(onPressed: u.dismiss, child: const Text('Để sau')),
          ],
        );
      case UpdatePhase.installing:
        return _StatusCard(
          icon: Icons.install_mobile_rounded,
          color: scheme.primary,
          title: 'Xác nhận trong trình cài đặt Android',
          subtitle: 'Bấm "Cập nhật" trong cửa sổ của Android. LinTin sẽ tự đóng và mở lại ở bản mới.',
          actions: [OutlinedButton(onPressed: u.install, child: const Text('Mở lại trình cài'))],
        );
      case UpdatePhase.error:
        return _StatusCard(
          icon: Icons.error_outline_rounded,
          color: AppColors.expense,
          title: 'Chưa cập nhật được',
          subtitle: u.error,
          actions: [
            if (u.errorRetryable && r != null)
              FilledButton.icon(onPressed: u.download, icon: const Icon(Icons.refresh_rounded), label: const Text('Thử lại'))
            else
              FilledButton.icon(onPressed: u.check, icon: const Icon(Icons.refresh_rounded), label: const Text('Kiểm tra lại')),
            if (r != null) TextButton(onPressed: u.dismiss, child: const Text('Để sau')),
          ],
        );
    }
  }
}

class _StatusCard extends StatelessWidget {
  const _StatusCard({required this.icon, required this.color, required this.title, this.subtitle, this.body, this.actions = const []});
  final IconData? icon;
  final Color color;
  final String title;
  final String? subtitle;
  final Widget? body;
  final List<Widget> actions;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return AppCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              SizedBox(
                width: 34,
                height: 34,
                child: icon == null
                    ? Padding(
                        padding: const EdgeInsets.all(7),
                        child: CircularProgressIndicator(strokeWidth: 2.4, color: color),
                      )
                    : DecoratedBox(
                        decoration: BoxDecoration(color: color.withValues(alpha: 0.14), borderRadius: BorderRadius.circular(10)),
                        child: Icon(icon, size: 19, color: color),
                      ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(title, style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w700)),
                    if (subtitle != null) ...[
                      const SizedBox(height: 3),
                      Text(subtitle!, style: TextStyle(fontSize: 13, height: 1.35, color: scheme.onSurfaceVariant)),
                    ],
                  ],
                ),
              ),
            ],
          ),
          if (body != null) ...[const SizedBox(height: 14), body!],
          if (actions.isNotEmpty) ...[const SizedBox(height: 14), Wrap(spacing: 8, runSpacing: 8, children: actions)],
        ],
      ),
    );
  }
}

class _Notes extends StatelessWidget {
  const _Notes(this.text);
  final String text;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(color: scheme.surfaceContainerHighest.withValues(alpha: 0.5), borderRadius: BorderRadius.circular(12)),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            'Nội dung cập nhật',
            style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w700, color: scheme.onSurfaceVariant),
          ),
          const SizedBox(height: 6),
          Text(text, style: const TextStyle(fontSize: 13.5, height: 1.4)),
        ],
      ),
    );
  }
}

class _Banner extends StatelessWidget {
  const _Banner({required this.icon, required this.color, required this.text});
  final IconData icon;
  final Color color;
  final String text;

  @override
  Widget build(BuildContext context) => Container(
    padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
    decoration: BoxDecoration(color: color.withValues(alpha: 0.10), borderRadius: BorderRadius.circular(12)),
    child: Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Icon(icon, size: 18, color: color),
        const SizedBox(width: 8),
        Expanded(child: Text(text, style: const TextStyle(fontSize: 13, height: 1.35))),
      ],
    ),
  );
}
