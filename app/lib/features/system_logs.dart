import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';

import '../core/theme.dart';
import '../core/ui.dart';
import '../data/api.dart';
import '../data/session.dart';
import '../providers.dart';

/// Đọc file log hệ thống trên máy chủ (logs/errors-*.log, logs/app-*.log): lỗi khởi động, tác vụ nền, kết nối CSDL…
/// — những lỗi không gắn với một yêu cầu API nào nên không có trong "Nhật ký API".
/// Chỉ tải khi mở màn / đổi file, mỗi lần tối đa 500 bản ghi mới nhất.
class SystemLogsPage extends ConsumerStatefulWidget {
  const SystemLogsPage({super.key});

  @override
  ConsumerState<SystemLogsPage> createState() => _SystemLogsPageState();
}

class _SystemLogsPageState extends ConsumerState<SystemLogsPage> {
  List<Map<String, dynamic>> files = [];
  String kind = 'errors';
  String? file;
  String level = '';
  final search = TextEditingController();

  bool loadingFiles = true, loading = false;
  String? error;
  List<Map<String, dynamic>> entries = [];
  int total = 0, size = 0;
  bool truncated = false;

  static const _levels = ['', 'WRN', 'ERR'];

  @override
  void initState() {
    super.initState();
    _loadFiles();
  }

  @override
  void dispose() {
    search.dispose();
    super.dispose();
  }

  List<Map<String, dynamic>> get _ofKind => files.where((f) => f['kind'] == kind).toList();

  Future<void> _loadFiles() async {
    setState(() => loadingFiles = true);
    try {
      final list = await ref.read(apiProvider).get<List<dynamic>>('/admin/system-logs/files');
      if (!mounted) return;
      files = list.cast<Map<String, dynamic>>();
      final names = _ofKind.map((f) => f['name'] as String).toList();
      file = names.contains(file) ? file : names.firstOrNull;
      setState(() => loadingFiles = false);
      await _load();
    } on ApiException catch (e) {
      if (!mounted) return;
      setState(() {
        loadingFiles = false;
        error = e.message;
      });
    }
  }

  Future<void> _load() async {
    final name = file;
    if (name == null) {
      setState(() => entries = []);
      return;
    }
    setState(() {
      loading = true;
      error = null;
    });
    try {
      final q = search.text.trim();
      final data = await ref
          .read(apiProvider)
          .get<Map<String, dynamic>>(
            '/admin/system-logs/files/$name',
            query: {if (kind == 'app' && level.isNotEmpty) 'level': level, if (q.isNotEmpty) 'search': q},
          );
      if (!mounted || file != name) return;
      setState(() {
        entries = (data['items'] as List).cast<Map<String, dynamic>>();
        total = (data['total'] as num).toInt();
        size = (data['size'] as num).toInt();
        truncated = data['truncated'] == true;
        loading = false;
      });
    } on ApiException catch (e) {
      if (!mounted) return;
      setState(() {
        loading = false;
        error = e.message;
      });
    }
  }

  void _setKind(String k) {
    if (k == kind) return;
    setState(() {
      kind = k;
      file = _ofKind.map((f) => f['name'] as String).firstOrNull;
    });
    _load();
  }

  static Color levelColor(String l) => switch (l) {
    'FTL' => const Color(0xFF9F1239),
    'ERR' => const Color(0xFFDC2626),
    'WRN' => const Color(0xFFF59E0B),
    'INF' => const Color(0xFF2563EB),
    _ => const Color(0xFF6B7280),
  };

  static String levelName(String l) => switch (l) {
    'FTL' => 'Nghiêm trọng',
    'ERR' => 'Lỗi',
    'WRN' => 'Cảnh báo',
    'INF' => 'Thông tin',
    'DBG' => 'Gỡ lỗi',
    _ => l,
  };

  static String fileSize(int b) => b >= 1 << 20
      ? '${(b / (1 << 20)).toStringAsFixed(1)} MB'
      : b >= 1024
      ? '${(b / 1024).toStringAsFixed(0)} KB'
      : '$b B';

  @override
  Widget build(BuildContext context) {
    final session = ref.watch(sessionProvider);
    if (!session.can(Perm.qtNhatKy) && !session.isAdmin) {
      return Scaffold(
        appBar: AppBar(title: const Text('Log hệ thống')),
        body: const EmptyState(icon: Icons.lock_rounded, title: 'Bạn không có quyền xem log hệ thống'),
      );
    }
    final scheme = Theme.of(context).colorScheme;
    final errorCount = files.where((f) => f['kind'] == 'errors').length, appCount = files.where((f) => f['kind'] == 'app').length;

    return Scaffold(
      appBar: AppBar(
        title: const Text('Log hệ thống'),
        actions: [IconButton(tooltip: 'Tải lại', icon: const Icon(Icons.refresh_rounded), onPressed: _loadFiles)],
      ),
      body: Column(
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 4, 16, 8),
            child: SegmentTabs<String>(
              value: kind,
              values: const ['errors', 'app'],
              labels: const ['Chỉ lỗi', 'Toàn bộ'],
              icons: const [Icons.error_outline_rounded, Icons.article_outlined],
              colors: const [Color(0xFFDC2626), Color(0xFF2563EB)],
              counts: [errorCount, appCount],
              onChanged: _setKind,
            ),
          ),
          // Chọn ngày (mỗi ngày một file; file quá 50 MB tách thành nhiều phần)
          SizedBox(
            height: 40,
            child: ListView(
              scrollDirection: Axis.horizontal,
              padding: const EdgeInsets.symmetric(horizontal: 16),
              children: [
                for (final f in _ofKind)
                  Padding(
                    padding: const EdgeInsets.only(right: 8),
                    child: ChoiceChip(
                      label: Text(_fileLabel(f)),
                      selected: file == f['name'],
                      onSelected: (_) {
                        setState(() => file = f['name'] as String);
                        _load();
                      },
                    ),
                  ),
              ],
            ),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 8, 16, 4),
            child: Row(
              children: [
                Expanded(
                  child: TextField(
                    controller: search,
                    textInputAction: TextInputAction.search,
                    onSubmitted: (_) => _load(),
                    decoration: InputDecoration(
                      isDense: true,
                      hintText: 'Tìm trong log (VD: SqlException, /api/v1/sync)',
                      prefixIcon: const Icon(Icons.search_rounded, size: 20),
                      suffixIcon: search.text.isEmpty
                          ? null
                          : IconButton(
                              tooltip: 'Xoá',
                              icon: const Icon(Icons.close_rounded, size: 18),
                              onPressed: () {
                                search.clear();
                                _load();
                              },
                            ),
                    ),
                    onChanged: (_) => setState(() {}),
                  ),
                ),
              ],
            ),
          ),
          AnimatedSize(
            duration: const Duration(milliseconds: 260),
            curve: Curves.easeOutCubic,
            child: kind != 'app'
                ? const SizedBox(width: double.infinity)
                : SizedBox(
                    height: 44,
                    child: ListView(
                      scrollDirection: Axis.horizontal,
                      padding: const EdgeInsets.fromLTRB(16, 4, 16, 0),
                      children: [
                        for (final l in _levels)
                          Padding(
                            padding: const EdgeInsets.only(right: 8),
                            child: ChoiceChip(
                              avatar: l.isEmpty ? null : Icon(Icons.circle, size: 10, color: levelColor(l)),
                              label: Text(switch (l) {
                                'WRN' => 'Cảnh báo +',
                                'ERR' => 'Lỗi',
                                _ => 'Tất cả',
                              }),
                              selected: level == l,
                              onSelected: (_) {
                                setState(() => level = l);
                                _load();
                              },
                            ),
                          ),
                      ],
                    ),
                  ),
          ),
          if (file != null && !loading && error == null)
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 6, 16, 2),
              child: Row(
                children: [
                  Expanded(
                    child: Text(
                      '${NumberFormat.decimalPattern('vi').format(total)} bản ghi · file ${fileSize(size)}'
                      '${total > entries.length ? ' · hiện ${entries.length} mới nhất' : ''}'
                      '${truncated ? ' · chỉ đọc 4 MB cuối' : ''}',
                      style: TextStyle(fontSize: 12, color: scheme.onSurfaceVariant),
                    ),
                  ),
                ],
              ),
            ),
          Expanded(
            child: AnimatedSwitcher(
              duration: const Duration(milliseconds: 220),
              child: KeyedSubtree(key: ValueKey((loadingFiles || loading, file, error)), child: _body(scheme)),
            ),
          ),
        ],
      ),
    );
  }

  String _fileLabel(Map<String, dynamic> f) {
    final name = f['name'] as String;
    final d = DateTime.parse(f['date'] as String);
    final today = DateTime.now();
    final isToday = d.year == today.year && d.month == today.month && d.day == today.day;
    final part = RegExp(r'_(\d{3})\.log$').firstMatch(name)?.group(1);
    return '${isToday ? 'Hôm nay' : DateFormat('dd/MM/yyyy').format(d)}${part != null ? ' (phần ${int.parse(part) + 1})' : ''}';
  }

  Widget _body(ColorScheme scheme) {
    if (loadingFiles || loading) return const Center(child: CircularProgressIndicator());
    if (error != null) {
      return EmptyState(
        icon: Icons.cloud_off_rounded,
        title: 'Không tải được log',
        subtitle: error,
        action: FilledButton.tonal(onPressed: _loadFiles, child: const Text('Thử lại')),
      );
    }
    if (file == null) {
      return EmptyState(
        icon: kind == 'errors' ? Icons.verified_rounded : Icons.description_outlined,
        title: kind == 'errors' ? 'Chưa có lỗi nào được ghi' : 'Chưa có file log',
        subtitle: kind == 'errors' ? 'Máy chủ chưa ghi nhận lỗi nào trong thời gian lưu log' : null,
      );
    }
    if (entries.isEmpty) {
      return EmptyState(icon: Icons.search_off_rounded, title: search.text.trim().isEmpty ? 'File log trống' : 'Không có bản ghi khớp');
    }
    return RefreshIndicator(
      onRefresh: _load,
      child: ListView.builder(
        padding: const EdgeInsets.fromLTRB(16, 6, 16, 24),
        itemCount: entries.length,
        itemBuilder: (_, i) => _EntryTile(entry: entries[i], onTap: () => _showDetail(entries[i])),
      ),
    );
  }

  void _showDetail(Map<String, dynamic> e) {
    final lvl = e['level'] as String;
    final time = DateTime.parse(e['time'] as String).toLocal();
    final source = e['source'] as String? ?? '';
    final message = e['message'] as String? ?? '';
    final detail = e['detail'] as String?;
    final all = ['[${DateFormat('yyyy-MM-dd HH:mm:ss.SSS').format(time)} $lvl] $source', message, if (detail != null) detail].join('\n');
    final color = levelColor(lvl);

    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      builder: (ctx) => DraggableScrollableSheet(
        initialChildSize: detail == null ? 0.45 : 0.85,
        minChildSize: 0.3,
        maxChildSize: 0.95,
        expand: false,
        builder: (_, controller) => ListView(
          controller: controller,
          padding: const EdgeInsets.fromLTRB(16, 8, 16, 24),
          children: [
            Center(
              child: Container(
                width: 40,
                height: 4,
                decoration: BoxDecoration(color: Theme.of(ctx).colorScheme.outlineVariant, borderRadius: BorderRadius.circular(2)),
              ),
            ),
            const SizedBox(height: 12),
            Row(
              children: [
                _LevelBadge(level: lvl),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(DateFormat('HH:mm:ss.SSS · dd/MM/yyyy').format(time), style: const TextStyle(fontWeight: FontWeight.w600)),
                ),
                IconButton(
                  tooltip: 'Sao chép toàn bộ',
                  icon: const Icon(Icons.copy_rounded, size: 20),
                  onPressed: () {
                    Clipboard.setData(ClipboardData(text: all));
                    showToast(context, 'Đã sao chép');
                  },
                ),
              ],
            ),
            if (source.isNotEmpty) ...[
              const SizedBox(height: 4),
              SelectableText(source, style: TextStyle(fontSize: 12, color: Theme.of(ctx).colorScheme.onSurfaceVariant)),
            ],
            const SizedBox(height: 12),
            SelectableText(message, style: const TextStyle(fontSize: 14, height: 1.4)),
            if (detail != null) ...[
              const SizedBox(height: 16),
              Text(
                'Chi tiết',
                style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700, color: color),
              ),
              const SizedBox(height: 6),
              Container(
                padding: const EdgeInsets.all(12),
                decoration: BoxDecoration(
                  color: color.withValues(alpha: 0.06),
                  borderRadius: BorderRadius.circular(AppRadius.sm),
                  border: Border.all(color: color.withValues(alpha: 0.25)),
                ),
                child: SingleChildScrollView(
                  scrollDirection: Axis.horizontal,
                  child: SelectableText(detail, style: const TextStyle(fontFamily: 'monospace', fontSize: 11, height: 1.45)),
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }
}

class _LevelBadge extends StatelessWidget {
  const _LevelBadge({required this.level});
  final String level;

  @override
  Widget build(BuildContext context) {
    final c = _SystemLogsPageState.levelColor(level);
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
      decoration: BoxDecoration(color: c.withValues(alpha: 0.14), borderRadius: BorderRadius.circular(6)),
      child: Text(
        _SystemLogsPageState.levelName(level),
        style: TextStyle(color: c, fontWeight: FontWeight.w800, fontSize: 11),
      ),
    );
  }
}

class _EntryTile extends StatelessWidget {
  const _EntryTile({required this.entry, required this.onTap});
  final Map<String, dynamic> entry;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final lvl = entry['level'] as String;
    final c = _SystemLogsPageState.levelColor(lvl);
    final time = DateTime.parse(entry['time'] as String).toLocal();
    final source = (entry['source'] as String? ?? '').split('.').last;
    final hasDetail = entry['detail'] != null;
    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: Material(
        color: scheme.surfaceContainerLow,
        borderRadius: BorderRadius.circular(AppRadius.md),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: onTap,
          child: IntrinsicHeight(
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Container(width: 4, color: c),
                Expanded(
                  child: Padding(
                    padding: const EdgeInsets.fromLTRB(12, 10, 12, 10),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          children: [
                            _LevelBadge(level: lvl),
                            const SizedBox(width: 8),
                            Text(DateFormat('HH:mm:ss').format(time), style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w700)),
                            const SizedBox(width: 8),
                            Expanded(
                              child: Text(
                                source,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(fontSize: 11, color: scheme.onSurfaceVariant),
                              ),
                            ),
                            if (hasDetail) Icon(Icons.subject_rounded, size: 16, color: scheme.onSurfaceVariant),
                          ],
                        ),
                        const SizedBox(height: 6),
                        Text(
                          entry['message'] as String? ?? '',
                          maxLines: 3,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(fontSize: 13, height: 1.35),
                        ),
                      ],
                    ),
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
