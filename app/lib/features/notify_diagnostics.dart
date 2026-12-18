import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../core/format.dart';
import '../core/ui.dart';
import '../data/local_store.dart';
import '../data/notifications.dart';
import '../data/notify_prefs.dart';
import '../data/push_service.dart';
import '../data/reminder_coordinator.dart';
import '../data/reminder_engine.dart';
import '../providers.dart';

/// Cài đặt > Thông báo > Kiểm tra thông báo: quyền, công tắc, múi giờ, lịch chờ THỰC TẾ trên máy, mốc hoãn, lỗi gần nhất,
/// cập nhật lịch, thông báo thử. Không hiện tiêu đề / nội dung nhắc (riêng tư) — chỉ nhóm + thời điểm + trạng thái.
class NotifyDiagnosticsPage extends ConsumerStatefulWidget {
  const NotifyDiagnosticsPage({super.key});

  @override
  ConsumerState<NotifyDiagnosticsPage> createState() => _NotifyDiagnosticsPageState();
}

class _NotifyDiagnosticsPageState extends ConsumerState<NotifyDiagnosticsPage> {
  bool _busy = false;

  @override
  void initState() {
    super.initState();
    // Mở màn → làm mới (quyền có thể vừa đổi trong cài đặt máy).
    WidgetsBinding.instance.addPostFrameCallback((_) => _refresh());
  }

  Future<void> _refresh() async {
    final c = ReminderCoordinator.instance;
    if (c == null || _busy) return;
    setState(() => _busy = true);
    await c.runNow();
    if (mounted) setState(() => _busy = false);
  }

  static String permissionText(NotifyPermission p) => switch (p) {
    NotifyPermission.granted => 'Đã cấp',
    NotifyPermission.denied => 'Bị từ chối — bật trong Cài đặt máy › Ứng dụng › LinTin › Thông báo',
    NotifyPermission.unknown => kIsWeb ? 'Trình duyệt quyết định (chỉ khi tab đang mở)' : 'Không đọc được',
  };

  static String _offset(Duration d) {
    final m = d.inMinutes.abs();
    return 'UTC${d.isNegative ? '−' : '+'}${(m ~/ 60).toString().padLeft(2, '0')}:${(m % 60).toString().padLeft(2, '0')}';
  }

  /// Báo cáo đã lọc (không tiêu đề, nội dung, email, token, số tiền) — chỉ sao chép khi người dùng bấm.
  static String report(ReminderCoordinator c, NotifyPrefs p) {
    final now = DateTime.now();
    final b = StringBuffer()
      ..writeln('LinTin · kiểm tra thông báo · ${now.toIso8601String()}')
      ..writeln('Nền tảng: ${kIsWeb ? 'web' : defaultTargetPlatform.name}')
      ..writeln(
        'Quyền: ${c.permission.name} · Tổng: ${p.enabled} · Nhắc nhở: ${p.kindEnabled(NotifyKind.reminder)} · Tài chính: ${p.kindEnabled(NotifyKind.finance)}',
      )
      ..writeln('Múi giờ: ${now.timeZoneName} ${_offset(now.timeZoneOffset)}')
      ..writeln('Đang chờ (OS): ${c.pendingReadable ? c.pendingTotal : 'không đọc được'} / giới hạn ${c.cap} · ngoài nhóm: ${c.externalPending}')
      ..writeln('Lần chạy: ${c.lastRunAt?.toIso8601String()} · thành công: ${c.lastSuccessAt?.toIso8601String()} · lỗi: ${c.lastError ?? '-'}');
    for (final s in c.statuses) {
      b.writeln('${s.at.toIso8601String()} · ${ReminderFeature.labels[s.feature] ?? s.feature} · ${s.result.name}${s.reason == null ? '' : ' (${s.reason})'}');
    }
    return b.toString();
  }

  @override
  Widget build(BuildContext context) {
    final store = ref.watchTables(const [E.appSettings]);
    final p = NotifyPrefs.of(store);
    final c = ReminderCoordinator.instance;
    final scheme = Theme.of(context).colorScheme;
    if (c == null) {
      return Scaffold(
        appBar: AppBar(title: const Text('Kiểm tra thông báo')),
        body: const Center(child: Text('Bộ nhắc chưa khởi động')),
      );
    }
    return Scaffold(
      appBar: AppBar(
        title: const Text('Kiểm tra thông báo'),
        actions: [
          IconButton(
            tooltip: 'Sao chép báo cáo (đã ẩn nội dung riêng tư)',
            icon: const Icon(Icons.copy_rounded),
            onPressed: () {
              Clipboard.setData(ClipboardData(text: report(c, p)));
              showToast(context, 'Đã sao chép báo cáo chẩn đoán');
            },
          ),
        ],
      ),
      body: ListenableBuilder(
        listenable: c,
        builder: (context, _) {
          final all = c.statuses;
          final scheduled = all.where((s) => s.result == ScheduleResult.pendingVerified || s.result == ScheduleResult.accepted).toList();
          final other = all.where((s) => !scheduled.contains(s)).toList();
          final now = DateTime.now();
          Widget row(String label, String value, {Color? color}) => Padding(
            padding: const EdgeInsets.symmetric(vertical: 5),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                SizedBox(
                  width: 120,
                  child: Text(label, style: TextStyle(fontSize: 13, color: scheme.onSurfaceVariant)),
                ),
                Expanded(
                  child: Text(
                    value,
                    style: TextStyle(fontSize: 13, fontWeight: FontWeight.w600, color: color),
                  ),
                ),
              ],
            ),
          );
          Widget item(ReminderStatus s) => ListTile(
            dense: true,
            contentPadding: EdgeInsets.zero,
            leading: Icon(
              s.result == ScheduleResult.pendingVerified
                  ? Icons.check_circle_rounded
                  : (s.result == ScheduleResult.accepted ? Icons.schedule_send_rounded : Icons.pending_rounded),
              color: s.result == ScheduleResult.pendingVerified
                  ? Colors.green.shade600
                  : (s.result == ScheduleResult.failed ? scheme.error : scheme.onSurfaceVariant),
            ),
            title: Text('${ReminderFeature.labels[s.feature] ?? s.feature} · ${Fmt.time(s.at)} ${Fmt.date(s.at)}'),
            subtitle: Text(s.label),
          );
          return RefreshIndicator(
            onRefresh: _refresh,
            child: ListView(
              padding: const EdgeInsets.fromLTRB(16, 8, 16, 100),
              children: [
                if (!kIsWeb) ...[
                  AppCard(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text('Thông báo đẩy tin nhắn', style: Theme.of(context).textTheme.titleMedium),
                        const SizedBox(height: 8),
                        ValueListenableBuilder<String>(
                          valueListenable: PushService.status,
                          builder: (context, value, _) => Text(value),
                        ),
                        TextButton.icon(
                          onPressed: PushService.retryRegistration,
                          icon: const Icon(Icons.refresh),
                          label: const Text('Đăng ký lại thiết bị'),
                        ),
                        const Text('Để thử nhận tin, hãy khóa màn hình và nhờ tài khoản khác gửi tin nhắn mới.'),
                      ],
                    ),
                  ),
                  const SizedBox(height: 12),
                ],
                AppCard(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      row('Quyền hệ thống', permissionText(c.permission), color: c.permission == NotifyPermission.denied ? scheme.error : null),
                      row('Thông báo', p.enabled ? 'Đang bật' : 'Đang tắt toàn bộ', color: p.enabled ? null : scheme.error),
                      row('Nhóm Nhắc nhở', p.kindEnabled(NotifyKind.reminder) ? 'Bật' : 'Tắt', color: p.kindEnabled(NotifyKind.reminder) ? null : scheme.error),
                      row('Nhóm Tài chính', p.kindEnabled(NotifyKind.finance) ? 'Bật' : 'Tắt'),
                      row('Múi giờ máy', '${now.timeZoneName} (${_offset(now.timeZoneOffset)}) · giờ nhắc theo đồng hồ máy'),
                      row(
                        'Lịch đang chờ',
                        kIsWeb
                            ? 'Web không hẹn được thông báo khi tab đóng'
                            : (c.pendingReadable ? '${c.pendingTotal ?? 0} / giới hạn ${c.cap}' : 'Không đọc được từ hệ điều hành'),
                      ),
                      row(
                        'Cập nhật lịch',
                        c.lastSuccessAt == null ? 'Chưa thành công lần nào' : 'Thành công lúc ${Fmt.time(c.lastSuccessAt!)} ${Fmt.date(c.lastSuccessAt!)}',
                      ),
                      if (c.lastError != null) row('Lỗi gần nhất', c.lastError!, color: scheme.error),
                    ],
                  ),
                ),
                const SizedBox(height: 12),
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    FilledButton.icon(
                      onPressed: _busy ? null : _refresh,
                      icon: _busy ? const SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2)) : const Icon(Icons.sync_rounded),
                      label: const Text('Cập nhật lịch'),
                    ),
                    if (!kIsWeb)
                      OutlinedButton.icon(
                        onPressed: () async {
                          final r = await c.sendTest();
                          if (!context.mounted) return;
                          showToast(context, switch (r) {
                            ScheduleResult.accepted => 'Đã hẹn thông báo thử sau ~${c.config.testDelaySeconds} giây (Android có thể trễ thêm)',
                            ScheduleResult.disabled => 'Nhóm Nhắc nhở hoặc thông báo đang tắt',
                            _ => 'Không hẹn được thông báo thử',
                          }, error: r != ScheduleResult.accepted);
                        },
                        icon: const Icon(Icons.notifications_active_outlined),
                        label: const Text('Thông báo thử'),
                      ),
                    if (!kIsWeb && c.permission != NotifyPermission.granted)
                      OutlinedButton.icon(
                        onPressed: () async {
                          await ref.read(notifierProvider).requestPermission();
                          await _refresh();
                        },
                        icon: const Icon(Icons.lock_open_rounded),
                        label: const Text('Xin quyền'),
                      ),
                  ],
                ),
                if (!kIsWeb)
                  Padding(
                    padding: const EdgeInsets.only(top: 10),
                    child: Text(
                      'Hệ điều hành không bảo đảm giờ giao tuyệt đối: Android có thể trễ khi tiết kiệm pin, '
                      'buộc dừng app thì không nhận thông báo đến khi mở lại; iOS giữ tối đa 64 lịch chờ. '
                      'Mốc mặc định, giới hạn lịch chờ… là cấu hình chung của hệ thống (bản ${c.config.version.isEmpty ? 'mặc định' : c.config.version}).',
                      style: TextStyle(fontSize: 12, color: scheme.onSurfaceVariant),
                    ),
                  ),
                SectionTitle('Đã hẹn trên máy (${scheduled.length})'),
                if (scheduled.isEmpty) Text('Chưa có lịch nào', style: TextStyle(color: scheme.onSurfaceVariant)),
                for (final s in scheduled) item(s),
                if (other.isNotEmpty) ...[SectionTitle('Chưa lập (${other.length})'), for (final s in other.take(100)) item(s)],
              ],
            ),
          );
        },
      ),
    );
  }
}
