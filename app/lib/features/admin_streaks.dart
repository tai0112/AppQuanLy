// Quản trị › Chuỗi đăng bài: xem / tìm chuỗi của người dùng, lượt khôi phục, lịch sử thao tác; tính lại một người (có lý do,
// ghi nhật ký) và tính lại toàn bộ theo lô (chạy thử trước). Chỉ số liệu — không hiển thị nội dung bài (kể cả bài riêng tư).
import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../core/theme.dart';
import '../core/ui.dart';
import '../data/api.dart';
import '../providers.dart';

String _day(Object? ymd) {
  final d = DateTime.tryParse(ymd as String? ?? '');
  return d == null ? '—' : '${d.day}/${d.month}/${d.year}';
}

String _at(Object? iso) {
  final d = DateTime.tryParse(iso as String? ?? '')?.toLocal();
  return d == null ? '' : '${d.day}/${d.month} ${d.hour.toString().padLeft(2, '0')}:${d.minute.toString().padLeft(2, '0')}';
}

class AdminStreaksPage extends ConsumerStatefulWidget {
  const AdminStreaksPage({super.key});

  @override
  ConsumerState<AdminStreaksPage> createState() => _AdminStreaksPageState();
}

class _AdminStreaksPageState extends ConsumerState<AdminStreaksPage> {
  final _search = TextEditingController();
  Timer? _debounce;
  List<Map<String, dynamic>> items = [];
  int page = 0, total = 0;
  bool loading = false;
  String? error;
  int _gen = 0;

  @override
  void initState() {
    super.initState();
    _load(reset: true);
  }

  @override
  void dispose() {
    _debounce?.cancel();
    _search.dispose();
    super.dispose();
  }

  Future<void> _load({bool reset = false}) async {
    if (loading && !reset) return;
    final gen = ++_gen;
    final next = reset ? 1 : page + 1;
    setState(() {
      loading = true;
      error = null;
    });
    try {
      final r = await ref.read(apiProvider).get<Map<String, dynamic>>('/admin/streaks', query: {'q': _search.text.trim(), 'page': next, 'pageSize': 30});
      if (!mounted || gen != _gen) return;
      final got = (r['items'] as List).cast<Map<String, dynamic>>();
      setState(() {
        items = reset ? got : [...items, ...got];
        page = next;
        total = (r['totalCount'] as num?)?.toInt() ?? items.length;
      });
    } on ApiException catch (e) {
      if (mounted && gen == _gen) setState(() => error = e.message);
    } finally {
      if (mounted && gen == _gen) setState(() => loading = false);
    }
  }

  Future<void> _backfill() async {
    final dry = await showDialog<bool>(
      context: context,
      builder: (c) => AlertDialog(
        title: const Text('Tính lại toàn bộ'),
        content: const Text(
          'Tính lại chuỗi của mọi người dùng từ bài viết thực tế, theo lô 200 người (có điểm dừng, chạy lại an toàn).\n\n'
          'Nên "Chạy thử" trước để xem số người sẽ thay đổi.',
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(c), child: const Text('Huỷ')),
          OutlinedButton(onPressed: () => Navigator.pop(c, true), child: const Text('Chạy thử')),
          FilledButton(onPressed: () => Navigator.pop(c, false), child: const Text('Chạy thật')),
        ],
      ),
    );
    if (dry == null || !mounted) return;
    final progress = ValueNotifier<String>('Đang bắt đầu...');
    unawaited(
      showDialog<void>(
        context: context,
        barrierDismissible: false,
        builder: (c) => AlertDialog(
          content: ValueListenableBuilder(
            valueListenable: progress,
            builder: (_, v, _) => Row(
              children: [
                const SizedBox(width: 22, height: 22, child: CircularProgressIndicator(strokeWidth: 2)),
                const SizedBox(width: 16),
                Expanded(child: Text(v)),
              ],
            ),
          ),
        ),
      ),
    );
    Map<String, dynamic>? r;
    String? err;
    try {
      String? runId;
      do {
        r = await ref.read(apiProvider).post<Map<String, dynamic>>('/admin/streaks/backfill', {'dryRun': dry, 'batchSize': 200, 'runId': runId});
        runId = r['runId'] as String?;
        progress.value = 'Đã xử lý ${r['processed']} người · ${r['changed']} người khác bản đang lưu';
      } while (r['finished'] != true && mounted);
    } on ApiException catch (e) {
      err = e.message;
    }
    if (!mounted) return;
    Navigator.of(context, rootNavigator: true).pop();
    progress.dispose();
    if (err != null) {
      showToast(context, err, error: true);
      return;
    }
    await showDialog<void>(
      context: context,
      builder: (c) => AlertDialog(
        title: Text(dry ? 'Kết quả chạy thử' : 'Đã tính lại'),
        content: Text(
          '${r!['processed']} người đã xử lý, ${r['changed']} người ${dry ? 'sẽ' : 'đã'} thay đổi.'
          '${(r['samples'] as List).isEmpty ? '' : '\n\nVí dụ (hiện tại / dài nhất):\n${(r['samples'] as List).take(5).map((s) => '• ${s['oldCurrent'] ?? '—'}/${s['oldLongest'] ?? '—'} → ${s['newCurrent']}/${s['newLongest']}').join('\n')}'}',
        ),
        actions: [FilledButton(onPressed: () => Navigator.pop(c), child: const Text('Đóng'))],
      ),
    );
    if (!dry) await _load(reset: true);
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Scaffold(
      appBar: AppBar(
        title: const Text('Chuỗi đăng bài'),
        actions: [IconButton(tooltip: 'Tính lại toàn bộ', onPressed: _backfill, icon: const Icon(Icons.sync_rounded))],
      ),
      body: Column(
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(12, 8, 12, 4),
            child: TextField(
              controller: _search,
              decoration: const InputDecoration(prefixIcon: Icon(Icons.search_rounded), hintText: 'Tìm tên, tên đăng nhập, email'),
              onChanged: (_) {
                _debounce?.cancel();
                _debounce = Timer(const Duration(milliseconds: 350), () => _load(reset: true));
              },
            ),
          ),
          Expanded(
            child: error != null && items.isEmpty
                ? EmptyState(
                    icon: Icons.cloud_off_rounded,
                    title: 'Chưa tải được',
                    subtitle: error,
                    action: FilledButton.tonal(onPressed: () => _load(reset: true), child: const Text('Thử lại')),
                  )
                : items.isEmpty && loading
                ? const SkeletonList()
                : items.isEmpty
                ? const EmptyState(icon: Icons.person_search_rounded, title: 'Không có người dùng phù hợp', compact: true)
                : NotificationListener<ScrollNotification>(
                    onNotification: (n) {
                      if (n.metrics.extentAfter < 300 && items.length < total) _load();
                      return false;
                    },
                    child: RefreshIndicator(
                      onRefresh: () => _load(reset: true),
                      child: ListView.builder(
                        padding: const EdgeInsets.fromLTRB(8, 4, 8, 96),
                        itemCount: items.length,
                        itemBuilder: (c, i) {
                          final u = items[i];
                          return ListTile(
                            key: ValueKey(u['userId']),
                            onTap: () => showModalBottomSheet<void>(
                              context: context,
                              isScrollControlled: true,
                              showDragHandle: true,
                              useSafeArea: true,
                              sheetAnimationStyle: kSheetAnim,
                              builder: (_) => _StreakDetail(userId: u['userId'] as String, name: u['displayName'] as String? ?? ''),
                            ).then((_) => _load(reset: true)),
                            title: Text(u['displayName'] as String? ?? '', style: const TextStyle(fontWeight: FontWeight.w700)),
                            subtitle: Text(
                              '@${u['username'] ?? ''} · đăng cuối ${_day(u['lastPostDay'])} · khôi phục tháng này ${u['recoveriesUsedThisMonth']}',
                              maxLines: 2,
                              overflow: TextOverflow.ellipsis,
                            ),
                            trailing: Column(
                              mainAxisAlignment: MainAxisAlignment.center,
                              crossAxisAlignment: CrossAxisAlignment.end,
                              children: [
                                Text('🔥 ${u['currentDays']}', style: const TextStyle(fontWeight: FontWeight.w800)),
                                Text('dài nhất ${u['longestDays']}', style: TextStyle(fontSize: 11, color: scheme.onSurfaceVariant)),
                              ],
                            ),
                          );
                        },
                      ),
                    ),
                  ),
          ),
        ],
      ),
    );
  }
}

class _StreakDetail extends ConsumerStatefulWidget {
  const _StreakDetail({required this.userId, required this.name});
  final String userId;
  final String name;

  @override
  ConsumerState<_StreakDetail> createState() => _StreakDetailState();
}

class _StreakDetailState extends ConsumerState<_StreakDetail> {
  Map<String, dynamic>? d;
  String? error;
  bool busy = false;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    try {
      final r = await ref.read(apiProvider).get<Map<String, dynamic>>('/admin/streaks/${widget.userId}');
      if (mounted) setState(() => d = r);
    } on ApiException catch (e) {
      if (mounted) setState(() => error = e.message);
    }
  }

  Future<void> _recompute() async {
    final reason = TextEditingController();
    final ok = await showDialog<bool>(
      context: context,
      builder: (c) => AlertDialog(
        title: Text('Tính lại chuỗi của ${widget.name}?'),
        content: TextField(
          controller: reason,
          autofocus: true,
          maxLength: 500,
          decoration: const InputDecoration(labelText: 'Lý do (bắt buộc, ghi vào nhật ký)'),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(c, false), child: const Text('Huỷ')),
          FilledButton(onPressed: () => Navigator.pop(c, true), child: const Text('Tính lại')),
        ],
      ),
    );
    final text = reason.text.trim();
    reason.dispose();
    if (ok != true || !mounted) return;
    if (text.isEmpty) {
      showToast(context, 'Cần nhập lý do', error: true);
      return;
    }
    setState(() => busy = true);
    try {
      final r = await ref.read(apiProvider).post<Map<String, dynamic>>('/admin/streaks/${widget.userId}/recompute', {'reason': text});
      if (!mounted) return;
      setState(() => d = r);
      showToast(context, 'Đã tính lại');
    } on ApiException catch (e) {
      if (mounted) showToast(context, e.message, error: true);
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final row = d?['row'] as Map<String, dynamic>?;
    final st = d?['state'] as Map<String, dynamic>?;
    return SingleChildScrollView(
      padding: const EdgeInsets.fromLTRB(16, 0, 16, 24),
      child: d == null
          ? Padding(
              padding: const EdgeInsets.all(24),
              child: Center(child: error != null ? Text(error!) : const CircularProgressIndicator()),
            )
          : Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Text(widget.name, style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w800)),
                const SizedBox(height: 8),
                Text('Tính từ dữ liệu nguồn: hiện tại ${st!['currentDays']} · dài nhất ${st['longestDays']} · ${st['postDays']} ngày có bài'),
                Text(
                  'Bản đang lưu: hiện tại ${row!['currentDays']} · dài nhất ${row['longestDays']} (tính lúc ${_at(row['computedAt'])})',
                  style: TextStyle(color: scheme.onSurfaceVariant, fontSize: 12),
                ),
                Text('Đăng cuối: ${_day(st['lastPostDay'])} · khôi phục tháng này ${st['recoveriesUsedThisMonth']}/${st['monthlyRecoveries']}'),
                const SizedBox(height: 10),
                FilledButton.tonalIcon(
                  key: const ValueKey('adminRecompute'),
                  onPressed: busy ? null : _recompute,
                  icon: const Icon(Icons.sync_rounded),
                  label: const Text('Tính lại cho người này'),
                ),
                const SizedBox(height: 14),
                const Text('Lịch sử khôi phục', style: TextStyle(fontWeight: FontWeight.w700)),
                if ((st['recoveries'] as List).isEmpty) Text('Chưa dùng lượt nào', style: TextStyle(color: scheme.onSurfaceVariant)),
                for (final r in (st['recoveries'] as List).cast<Map<String, dynamic>>())
                  Text('• Nối ngày ${_day(r['missedDay'])} — bấm ngày ${_day(r['claimDay'])} (tháng ${r['monthKey']})'),
                const SizedBox(height: 14),
                const Text('Nhật ký thao tác', style: TextStyle(fontWeight: FontWeight.w700)),
                if ((d!['audits'] as List).isEmpty) Text('Chưa có', style: TextStyle(color: scheme.onSurfaceVariant)),
                for (final a in (d!['audits'] as List).cast<Map<String, dynamic>>())
                  Padding(
                    padding: const EdgeInsets.only(top: 4),
                    child: Text('• ${_at(a['createdAt'])} · ${a['actorName'] ?? '?'} · ${a['action']}${a['reason'] == null ? '' : ' · "${a['reason']}"'}'),
                  ),
              ],
            ),
    );
  }
}
