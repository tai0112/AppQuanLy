// Quản trị nguồn giá Đi chợ (quyền QUAN_TRI.DI_CHO): thêm nguồn mới không cần sửa code với website tương thích.
// Luồng: Tạo nháp → Chạy thử (worker, ≤ 10 mặt hàng, không ghi giá) → Xem trước → Kích hoạt. Sửa quy tắc = phiên bản mới, phải thử lại.
// API chỉ xếp việc; worker mới gọi website. Host phải nằm trong danh sách máy chủ đã duyệt.
import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../core/format.dart';
import '../core/theme.dart';
import '../core/ui.dart';
import '../data/api.dart';
import '../data/grocery.dart';
import '../data/session.dart';
import '../providers.dart';
import 'grocery.dart' show vnd;
import 'grocery_admin_images.dart';
import 'grocery_admin_wizard.dart';

String _t(Object? v) => v is String ? (DateTime.tryParse(v)?.toLocal()).let((d) => d == null ? '—' : Fmt.dateTime(d)) : '—';

extension _Let<T> on T {
  R let<R>(R Function(T) f) => f(this);
}

const _statusLabel = {
  'draft': 'Nháp',
  'testing': 'Đang chạy thử',
  'passed': 'Thử đạt',
  'failed': 'Thử lỗi',
  'active': 'Đang chạy',
  'retired': 'Đã thay',
  'queued': 'Chờ',
  'running': 'Đang chạy',
  'succeeded': 'Xong',
  'partial': 'Một phần',
  'deferred': 'Hoãn',
  'canceled': 'Đã huỷ',
};

const _kindLabel = {
  'crawl': 'Thu thập',
  'preview': 'Chạy thử',
  'inspect': 'Khảo sát',
  'discover': 'Tìm liên kết',
  'dpreview': 'Xem thử liên kết',
  'refresh': 'Cập nhật giá',
  'images': 'Tải ảnh',
};

Color _statusColor(String s, ColorScheme c) => switch (s) {
  'active' || 'passed' || 'succeeded' => AppColors.income,
  'failed' || 'canceled' => c.error,
  'testing' || 'running' || 'queued' || 'partial' || 'deferred' => AppColors.warning,
  _ => c.onSurfaceVariant,
};

Widget _chip(String text, Color color) => Container(
  padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
  decoration: BoxDecoration(color: color.withValues(alpha: .14), borderRadius: BorderRadius.circular(99)),
  child: Text(
    text,
    style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.w700, color: color),
  ),
);

/// Mẫu cấu hình bộ đọc CSS cho nguồn mới (sửa trước khi lưu).
const _cssTemplate = {
  'schema': 1,
  'host': 'example.vn',
  'paths': ['/danh-muc/rau-cu'],
  'stores': [
    {'code': 'web-default', 'name': 'Cửa hàng online', 'region': 'VN', 'channel': 'online', 'branchVerified': false},
  ],
  'maxPages': 10,
  'minDelaySeconds': 5,
  'maxItemsPerPage': 50,
  'scheduleTime': '05:30',
  'css': {
    'item': '.product-item',
    'sku': '@data-sku',
    'name': '.product-name',
    'price': '.price',
    'listPrice': '.old-price',
    'unit': null,
    'stock': '.stock',
    'inStockText': 'còn hàng',
    'outOfStockText': 'hết hàng',
    'link': 'a@href',
  },
};

class GroceryAdminPage extends ConsumerStatefulWidget {
  const GroceryAdminPage({super.key});

  @override
  ConsumerState<GroceryAdminPage> createState() => _GroceryAdminPageState();
}

class _GroceryAdminPageState extends ConsumerState<GroceryAdminPage> {
  late final GroceryAdminApi _api = GroceryAdminApi(ref.read(apiProvider));
  Map<String, dynamic>? _ov;
  String? _error;

  @override
  void initState() {
    super.initState();
    if (ref.read(sessionProvider).can(Perm.qtDiCho)) unawaited(_load()); // không quyền → không gọi API quản trị
  }

  Future<void> _load() async {
    try {
      final ov = await _api.overview();
      if (mounted) setState(() => (_ov = ov, _error = null));
    } on ApiException catch (e) {
      if (mounted) setState(() => _error = e.message);
    }
  }

  Future<void> _create() async {
    await context.push('/admin/grocery/new');
    await _load();
  }

  /// Cài đặt chung (lưu SQL): số giờ coi giá là cũ, ngưỡng lệch giá phải chờ duyệt. Sửa cần quyền vận hành.
  Future<void> _settings() async {
    final Map<String, dynamic> cur;
    try {
      cur = await _api.settings();
    } on ApiException catch (e) {
      if (mounted) showToast(context, e.message, error: true);
      return;
    }
    if (!mounted) return;
    String text(Object? v) {
      final n = v is num ? v : 0;
      return n % 1 == 0 ? '${n.toInt()}' : '$n';
    }

    final stale = TextEditingController(text: text(cur['staleHours']));
    final pct = TextEditingController(text: text(cur['maxChangePercent']));
    final canEdit = ref.read(sessionProvider).can(Perm.qtDiChoVanHanh);
    var saving = false;
    await showModalBottomSheet<void>(
      sheetAnimationStyle: kSheetAnim,
      context: context,
      isScrollControlled: true,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, set) => FormSheetBody(
          dirty: () => '${stale.text}|${pct.text}',
          listen: [stale, pct],
          dirtyMessage: 'Cài đặt chưa được lưu.',
          action: canEdit
              ? FormSaveButton(
                  label: 'Lưu cài đặt',
                  icon: Icons.check_rounded,
                  onPressed: saving
                      ? null
                      : () async {
                          final s = double.tryParse(stale.text.trim().replaceAll(',', '.'));
                          final p = double.tryParse(pct.text.trim().replaceAll(',', '.'));
                          if (s == null || p == null) return showToast(ctx, 'Nhập số hợp lệ', error: true);
                          set(() => saving = true);
                          try {
                            await _api.saveSettings(s, p);
                            if (ctx.mounted) Navigator.pop(ctx);
                            if (mounted) showToast(context, 'Đã lưu cài đặt — có hiệu lực ngay');
                          } on ApiException catch (e) {
                            if (ctx.mounted) showToast(ctx, e.fieldErrors.values.firstOrNull ?? e.message, error: true);
                          } finally {
                            if (ctx.mounted) set(() => saving = false);
                          }
                        },
                )
              : null,
          children: [
            const Text('Cài đặt chung', style: TextStyle(fontSize: 18, fontWeight: FontWeight.w800)),
            const SizedBox(height: 4),
            Text(
              cur['fromDatabase'] == true ? 'Đang dùng giá trị đã lưu trên app.' : 'Chưa lưu trên app — đang dùng giá trị mặc định của máy chủ.',
              style: TextStyle(color: Theme.of(ctx).colorScheme.onSurfaceVariant, fontSize: 13),
            ),
            const SizedBox(height: 12),
            TextField(
              controller: stale,
              enabled: canEdit,
              keyboardType: const TextInputType.numberWithOptions(decimal: true),
              decoration: const InputDecoration(
                labelText: 'Giá cũ sau (giờ)',
                helperText: 'Giá xác nhận lâu hơn số giờ này hiển thị là "tham khảo" (1–720)',
                prefixIcon: Icon(Icons.schedule_rounded),
                suffixText: 'giờ',
              ),
            ),
            const SizedBox(height: FormTokens.fieldGap),
            TextField(
              controller: pct,
              enabled: canEdit,
              keyboardType: const TextInputType.numberWithOptions(decimal: true),
              decoration: const InputDecoration(
                labelText: 'Ngưỡng lệch giá chờ duyệt',
                helperText: 'Giá mới lệch quá mức này so với giá cũ → giữ giá cũ, đưa vào "Chờ duyệt" (5–500)',
                prefixIcon: Icon(Icons.percent_rounded),
                suffixText: '%',
              ),
            ),
            if (!canEdit) ...[const SizedBox(height: 12), const Text('Cần quyền vận hành Đi chợ để sửa.', style: TextStyle(fontSize: 13))],
          ],
        ),
      ),
    );
  }

  Future<void> _createJson() async {
    final adapters = [for (final a in (_ov?['adapters'] as List? ?? const [])) a as String];
    final r = await Navigator.of(context).push<bool>(
      MaterialPageRoute(
        builder: (_) => _ConfigEditor(api: _api, adapters: adapters, hosts: _hosts),
      ),
    );
    if (r == true) await _load();
  }

  List<String> get _hosts => [for (final h in (_ov?['approvedHosts'] as List? ?? const [])) h as String];

  @override
  Widget build(BuildContext context) {
    final session = ref.watch(sessionProvider);
    if (!session.can(Perm.qtDiCho)) {
      return Scaffold(
        appBar: AppBar(title: const Text('Nguồn giá Đi chợ')),
        body: const EmptyState(icon: Icons.lock_rounded, title: 'Bạn không có quyền quản trị nguồn giá'),
      );
    }
    final scheme = Theme.of(context).colorScheme;
    return DefaultTabController(
      length: 5,
      child: Scaffold(
        appBar: AppBar(
          title: const Text('Nguồn giá Đi chợ'),
          actions: [
            IconButton(onPressed: _settings, tooltip: 'Cài đặt chung', icon: const Icon(Icons.tune_rounded)),
            PopupMenuButton<String>(
              onSelected: (v) => v == 'json' ? unawaited(_createJson()) : null,
              itemBuilder: (_) => [const PopupMenuItem(value: 'json', child: Text('Tạo nguồn bằng JSON (schema 1, nâng cao)'))],
            ),
          ],
          bottom: const TabBar(
            isScrollable: true,
            tabs: [
              Tab(text: 'Nguồn'),
              Tab(text: 'Miền'),
              Tab(text: 'Ghép sản phẩm'),
              Tab(text: 'Chờ duyệt'),
              Tab(text: 'Nhập CSV'),
            ],
          ),
        ),
        floatingActionButton: FloatingActionButton.extended(onPressed: _create, icon: const Icon(Icons.add_rounded), label: const Text('Thêm nguồn')),
        body: TabBarView(
          children: [
            _sourcesTab(scheme),
            _HostsTab(api: _api),
            _ListingsTab(api: _api),
            _PendingTab(api: _api),
            _CsvTab(api: _api),
          ],
        ),
      ),
    );
  }

  Widget _sourcesTab(ColorScheme scheme) {
    final ov = _ov;
    if (ov == null) {
      return _error == null
          ? const SkeletonList()
          : EmptyState(
              icon: Icons.error_outline_rounded,
              title: 'Không tải được',
              subtitle: _error,
              action: OutlinedButton(onPressed: _load, child: const Text('Thử lại')),
            );
    }
    final online = ov['workerOnline'] == true;
    final workers = (ov['workers'] as List? ?? const []).cast<Map>();
    final muted = TextStyle(fontSize: 12.5, color: scheme.onSurfaceVariant);
    return RefreshIndicator(
      onRefresh: _load,
      child: ListView(
        padding: const EdgeInsets.fromLTRB(16, 12, 16, 96),
        children: [
          AppCard(
            child: Row(
              children: [
                Icon(online ? Icons.check_circle_rounded : Icons.error_rounded, color: online ? AppColors.income : scheme.error),
                const SizedBox(width: 10),
                Expanded(
                  child: Text(
                    online
                        ? 'Worker đang chạy (${workers.where((w) => w['online'] == true).map((w) => w['hostName']).join(', ')})'
                        : 'Worker KHÔNG chạy — lượt chạy thử / chạy ngay sẽ nằm chờ tới khi dịch vụ LinTinGrocery chạy lại'
                              '${workers.isEmpty ? '' : '. Nhịp sống cuối: ${_t(workers.first['heartbeatAt'])}'}',
                  ),
                ),
              ],
            ),
          ),
          const SectionTitle('Nguồn'),
          for (final s in (ov['sources'] as List? ?? const []).cast<Map>())
            Card(
              margin: const EdgeInsets.only(bottom: 8),
              child: ListTile(
                title: Text('${s['name']} (${s['key']})'),
                subtitle: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const SizedBox(height: 4),
                    Wrap(
                      spacing: 6,
                      runSpacing: 4,
                      children: [
                        if (s['needsConfig'] == true) _chip('Cần cấu hình', scheme.error),
                        _chip('${s['adapterKey']} v${s['activeConfigVersion'] ?? '—'}', scheme.primary),
                        if (s['schema'] == 2) _chip(s['mode'] == 'catalog-only' ? 'Chỉ danh mục' : 'Danh mục + giá', scheme.tertiary),
                        if (s['hostStatus'] != null && s['hostStatus'] != 'approved') _chip('Miền: ${s['hostStatus']}', scheme.error),
                        if ((s['warnings'] as List? ?? const []).isNotEmpty) _chip('${(s['warnings'] as List).length} cảnh báo', AppColors.warning),
                        _chip(
                          s['collectEnabled'] == true ? 'Thu thập: bật' : 'Thu thập: tắt',
                          s['collectEnabled'] == true ? AppColors.income : scheme.onSurfaceVariant,
                        ),
                        _chip(
                          s['displayEnabled'] == true ? 'Hiển thị: bật' : 'Hiển thị: tắt',
                          s['displayEnabled'] == true ? AppColors.income : scheme.onSurfaceVariant,
                        ),
                        if (s['pausedUntil'] != null) _chip('Tạm dừng: ${s['pauseReason'] ?? ''}', AppColors.warning),
                      ],
                    ),
                    const SizedBox(height: 4),
                    Text(
                      '${s['usableOffers']} giá dùng được · ${s['matchedListings']}/${s['listings']} SP đã ghép · ${s['pendingOffers']} chờ duyệt · '
                      'lần chạy ${_t(s['lastRunAt'])}${s['lastErrorCode'] == null ? '' : ' · lỗi ${s['lastErrorCode']}'}',
                      style: muted,
                    ),
                  ],
                ),
                isThreeLine: true,
                trailing: const Icon(Icons.chevron_right_rounded),
                onTap: () => context.push('/admin/grocery/source/${s['id']}').then((_) => _load()),
              ),
            ),
          Text('Miền đã duyệt: ${_hosts.join(', ')}', style: muted),
        ],
      ),
    );
  }
}

/// Soạn cấu hình (tạo nguồn mới hoặc sửa → phiên bản nháp mới). Lỗi kiểm tra hiện theo từng trường.
class _ConfigEditor extends StatefulWidget {
  const _ConfigEditor({required this.api, required this.adapters, required this.hosts, this.source});
  final GroceryAdminApi api;
  final List<String> adapters;
  final List<String> hosts;
  final Map<String, dynamic>? source;

  @override
  State<_ConfigEditor> createState() => _ConfigEditorState();
}

class _ConfigEditorState extends State<_ConfigEditor> {
  final _key = TextEditingController();
  final _name = TextEditingController();
  final _note = TextEditingController();
  late final TextEditingController _json;
  late String _adapter;
  Map<String, String> _errors = {};
  bool _saving = false;

  bool _expandWinMart = false;
  bool get _isNew => widget.source == null;

  @override
  void initState() {
    super.initState();
    final src = widget.source;
    final latest = src?['latest'] as Map?;
    _adapter =
        (latest?['adapterKey'] as String?) ??
        (src?['adapterKey'] as String?) ??
        (widget.adapters.contains('css') ? 'css' : widget.adapters.firstOrNull ?? 'css');
    final cfg = latest?['config'] ?? {..._cssTemplate, 'host': widget.hosts.firstOrNull ?? 'example.vn'};
    _json = TextEditingController(text: const JsonEncoder.withIndent('  ').convert(cfg));
  }

  @override
  void dispose() {
    for (final c in [_key, _name, _note, _json]) {
      c.dispose();
    }
    super.dispose();
  }

  Future<void> _save() async {
    Object? cfg;
    try {
      cfg = jsonDecode(_json.text);
    } on FormatException catch (e) {
      setState(() => _errors = {'config': 'JSON sai: ${e.message}'});
      return;
    }
    setState(() {
      _saving = true;
      _errors = {};
    });
    try {
      if (_isNew) {
        await widget.api.create({'key': _key.text.trim(), 'name': _name.text.trim(), 'adapterKey': _adapter, 'config': cfg, 'changeNote': _note.text.trim()});
      } else {
        await widget.api.patch(widget.source!['id'] as String, {
          if (_expandWinMart && _adapter == 'winmart-next') 'expandWinMart': true,
          'adapterKey': _adapter,
          'config': cfg,
          'changeNote': _note.text.trim(),
        });
      }
      if (mounted) Navigator.pop(context, true);
    } on ApiException catch (e) {
      if (!mounted) return;
      setState(() {
        _saving = false;
        _errors = e.fieldErrors.isEmpty ? {'': e.message} : e.fieldErrors;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Scaffold(
      appBar: AppBar(title: Text(_isNew ? 'Nguồn mới (nháp)' : 'Sửa cấu hình → phiên bản nháp mới')),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          if (_isNew) ...[
            TextField(
              controller: _key,
              decoration: InputDecoration(labelText: 'Mã nguồn (chữ thường, số, -)', errorText: _errors['key']),
            ),
            TextField(
              controller: _name,
              decoration: InputDecoration(labelText: 'Tên hiển thị', errorText: _errors['name']),
            ),
          ],
          DropdownButtonFormField<String>(
            initialValue: widget.adapters.contains(_adapter) ? _adapter : null,
            decoration: InputDecoration(labelText: 'Bộ đọc', errorText: _errors['adapterKey']),
            items: [for (final a in widget.adapters) DropdownMenuItem(value: a, child: Text(a))],
            onChanged: (v) => setState(() => _adapter = v ?? _adapter),
          ),
          const SizedBox(height: 12),
          Text('Máy chủ được phép: ${widget.hosts.join(', ')}', style: TextStyle(fontSize: 12, color: scheme.onSurfaceVariant)),
          const SizedBox(height: 8),
          if (!_isNew && _adapter == 'winmart-next')
            CheckboxListTile(
              contentPadding: EdgeInsets.zero,
              title: const Text('Bổ sung danh sách sản phẩm WinMart'),
              subtitle: const Text('Giữ đường dẫn cũ, thêm mã chưa có và tăng số trang mỗi lượt theo danh sách mới (tối đa 500). Lưu nháp để chạy thử trước.'),
              value: _expandWinMart,
              onChanged: _saving ? null : (v) => setState(() => _expandWinMart = v ?? false),
            ),
          TextField(
            controller: _json,
            maxLines: 22,
            minLines: 12,
            style: const TextStyle(fontFamily: 'monospace', fontSize: 12.5),
            decoration: const InputDecoration(labelText: 'Cấu hình (JSON, schema 1)', alignLabelWithHint: true, border: OutlineInputBorder()),
          ),
          TextField(
            controller: _note,
            decoration: const InputDecoration(labelText: 'Ghi chú thay đổi'),
          ),
          if (_errors.isNotEmpty) ...[
            const SizedBox(height: 12),
            for (final e in _errors.entries.where((e) => !(_isNew && (e.key == 'key' || e.key == 'name'))))
              Padding(
                padding: const EdgeInsets.only(bottom: 4),
                child: Text(e.key.isEmpty ? e.value : '${e.key}: ${e.value}', style: TextStyle(color: scheme.error)),
              ),
          ],
          const SizedBox(height: 16),
          FilledButton(onPressed: _saving ? null : _save, child: Text(_isNew ? 'Tạo nháp' : 'Lưu phiên bản nháp')),
          const SizedBox(height: 8),
          Text(
            'Lưu không ảnh hưởng cấu hình đang chạy. Tiếp theo: Chạy thử → xem báo cáo → Kích hoạt.',
            style: TextStyle(fontSize: 12, color: scheme.onSurfaceVariant),
          ),
        ],
      ),
    );
  }
}

class GrocerySourceAdminPage extends ConsumerStatefulWidget {
  const GrocerySourceAdminPage({super.key, required this.id});
  final String id;

  @override
  ConsumerState<GrocerySourceAdminPage> createState() => _GrocerySourceAdminPageState();
}

class _GrocerySourceAdminPageState extends ConsumerState<GrocerySourceAdminPage> {
  late final GroceryAdminApi _api = GroceryAdminApi(ref.read(apiProvider));
  Map<String, dynamic>? _s;
  List<Map<String, dynamic>> _jobs = [], _issues = [], _audit = [];
  Map<String, dynamic>? _ov;
  bool _busy = false;
  Timer? _poll;

  @override
  void initState() {
    super.initState();
    unawaited(_load());
  }

  @override
  void dispose() {
    _poll?.cancel();
    super.dispose();
  }

  Future<void> _load() async {
    try {
      final r = await Future.wait([
        _api.source(widget.id),
        _api.jobs(sourceId: widget.id, take: 15),
        _api.issues(sourceId: widget.id, take: 30),
        _api.overview(),
        _api.audit(sourceId: widget.id, take: 20),
      ]);
      if (!mounted) return;
      setState(() {
        _s = r[0] as Map<String, dynamic>;
        _jobs = r[1] as List<Map<String, dynamic>>;
        _issues = r[2] as List<Map<String, dynamic>>;
        _ov = r[3] as Map<String, dynamic>;
        _audit = r[4] as List<Map<String, dynamic>>;
      });
      // Còn lượt chờ / đang chạy → tự làm mới nhẹ mỗi 4 giây (dừng khi xong hoặc rời màn)
      final active = _jobs.any((j) => j['status'] == 'queued' || j['status'] == 'running');
      _poll?.cancel();
      if (active) _poll = Timer(const Duration(seconds: 4), _load);
    } on ApiException catch (e) {
      if (mounted) showToast(context, e.message, error: true);
    }
  }

  Future<void> _do(Future<Object?> Function() f, {String? ok}) async {
    setState(() => _busy = true);
    try {
      final r = await f();
      if (!mounted) return;
      final msg = r is Map ? r['message'] as String? : null;
      if (msg != null || ok != null) showToast(context, msg ?? ok!);
      await _load();
    } on ApiException catch (e) {
      if (mounted) showToast(context, e.fieldErrors.values.firstOrNull ?? e.message, error: true);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _clone() async {
    final key = TextEditingController(text: '${_s!['key']}-2');
    final name = TextEditingController(text: '${_s!['name']} (bản sao)');
    final ok = await showDialog<bool>(
      context: context,
      builder: (c) => AlertDialog(
        title: const Text('Nhân bản nguồn'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            TextField(
              controller: key,
              decoration: const InputDecoration(labelText: 'Mã mới'),
            ),
            TextField(
              controller: name,
              decoration: const InputDecoration(labelText: 'Tên'),
            ),
            const SizedBox(height: 8),
            const Text('Bản sao ở trạng thái nháp, tắt thu thập + hiển thị, không chép lịch sử giá.'),
          ],
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(c), child: const Text('Huỷ')),
          FilledButton(onPressed: () => Navigator.pop(c, true), child: const Text('Nhân bản')),
        ],
      ),
    );
    if (ok == true) {
      await _do(() async {
        final r = await _api.clone(widget.id, key.text.trim(), name.text.trim());
        if (mounted) context.pushReplacement('/admin/grocery/source/${r['id']}');
        return null;
      });
    }
    key.dispose();
    name.dispose();
  }

  Future<void> _pause() async {
    final reason = TextEditingController();
    final ok = await showDialog<bool>(
      context: context,
      builder: (c) => AlertDialog(
        title: const Text('Tạm dừng nguồn'),
        content: TextField(
          controller: reason,
          decoration: const InputDecoration(labelText: 'Lý do'),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(c), child: const Text('Huỷ')),
          FilledButton(onPressed: () => Navigator.pop(c, true), child: const Text('Tạm dừng')),
        ],
      ),
    );
    if (ok == true) await _do(() => _api.patch(widget.id, {'pause': true, 'reason': reason.text.trim()}), ok: 'Đã tạm dừng — lượt chờ đã huỷ');
    reason.dispose();
  }

  Future<void> _showTargets() async {
    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      builder: (c) => _TargetsSheet(api: _api, sourceId: widget.id),
    );
  }

  Future<void> _scheduleTime() async {
    final cur = (_s!['scheduleTime'] as String? ?? '05:30').split(':');
    final t = await showTimePicker(
      context: context,
      initialTime: TimeOfDay(hour: int.parse(cur[0]), minute: int.parse(cur[1])),
      helpText: 'Giờ chạy hằng ngày (giờ Việt Nam)',
    );
    if (t == null) return;
    final hhmm = '${t.hour.toString().padLeft(2, '0')}:${t.minute.toString().padLeft(2, '0')}';
    await _do(() => _api.patch(widget.id, {'scheduleTime': hhmm}));
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final s = _s;
    final muted = TextStyle(fontSize: 12.5, color: scheme.onSurfaceVariant);
    return Scaffold(
      appBar: AppBar(
        title: Text(s == null ? 'Nguồn' : '${s['name']}'),
        actions: [
          if (s != null)
            PopupMenuButton<String>(
              onSelected: (v) {
                if (v == 'clone') unawaited(_clone());
                if (v == 'rollback') unawaited(_do(() => _api.rollback(widget.id), ok: 'Đã quay lại cấu hình trước'));
                if (v == 'resume') unawaited(_do(() => _api.patch(widget.id, {'resume': true}), ok: 'Đã bỏ tạm dừng — bấm Chạy ngay để chạy luôn'));
                if (v == 'pause') unawaited(_pause());
                if (v == 'targets') unawaited(_showTargets());
                if (v == 'discover') unawaited(_do(() => _api.runNow(widget.id, kind: 'discover')));
              },
              itemBuilder: (_) => [
                const PopupMenuItem(value: 'clone', child: Text('Nhân bản')),
                const PopupMenuItem(value: 'rollback', child: Text('Quay lại cấu hình trước')),
                if (s['pausedUntil'] != null)
                  const PopupMenuItem(value: 'resume', child: Text('Bỏ tạm dừng'))
                else
                  const PopupMenuItem(value: 'pause', child: Text('Tạm dừng')),
                if (s['schema'] == 2) ...[
                  const PopupMenuItem(value: 'targets', child: Text('Danh sách URL mục tiêu')),
                  const PopupMenuItem(value: 'discover', child: Text('Tìm liên kết mới ngay')),
                ],
              ],
            ),
        ],
      ),
      body: s == null
          ? const SkeletonList()
          : RefreshIndicator(
              onRefresh: _load,
              child: ListView(
                padding: const EdgeInsets.fromLTRB(16, 8, 16, 32),
                children: [
                  if (s['needsConfig'] == true)
                    Text(
                      'Nguồn chưa có cấu hình hợp lệ — tạo phiên bản nháp, chạy thử rồi kích hoạt.',
                      style: TextStyle(color: scheme.error, fontWeight: FontWeight.w600),
                    ),
                  for (final w in (s['warnings'] as List? ?? const []))
                    Container(
                      margin: const EdgeInsets.only(bottom: 6),
                      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                      decoration: BoxDecoration(color: AppColors.warning.withValues(alpha: .12), borderRadius: BorderRadius.circular(12)),
                      child: Row(
                        children: [
                          const Icon(Icons.warning_amber_rounded, color: AppColors.warning, size: 20),
                          const SizedBox(width: 8),
                          Expanded(child: Text('$w', style: const TextStyle(fontSize: 13))),
                        ],
                      ),
                    ),
                  if (s['schema'] == 2)
                    Text(
                      'Schema 2 · miền ${s['host']} (${s['hostStatus']}) · ${s['targets']} URL mục tiêu · giá hết hạn sau ${s['maxPriceAgeHours'] ?? '—'} giờ',
                      style: muted,
                    ),
                  Text(s['evidenceNote'] as String? ?? '', style: muted),
                  const SizedBox(height: 8),
                  if (s['adapterKey'] == 'csv-manual')
                    ListTile(
                      leading: const Icon(Icons.edit_note_rounded),
                      title: const Text('Nguồn nhập tay — không thu thập tự động'),
                      subtitle: Text('Nhập giá ở tab "Nhập CSV" của màn Nguồn giá Đi chợ.', style: muted),
                    )
                  else
                    SwitchListTile(
                      title: const Text('Thu thập (worker chạy)'),
                      subtitle: Text('Trạng thái: ${s['collectStatus']}', style: muted),
                      value: s['collectEnabled'] == true,
                      onChanged: _busy ? null : (v) => _do(() => _api.patch(widget.id, {'collectEnabled': v})),
                    ),
                  SwitchListTile(
                    title: const Text('Hiển thị cho người dùng'),
                    subtitle: Text('Quyền hiển thị: ${s['displayStatus']}', style: muted),
                    value: s['displayEnabled'] == true,
                    onChanged: _busy ? null : (v) => _do(() => _api.patch(widget.id, {'displayEnabled': v})),
                  ),
                  if (s['adapterKey'] != 'csv-manual') ...[
                    SwitchListTile(
                      title: const Text('Tải ảnh sản phẩm'),
                      subtitle: Text('Worker tải sau bước giá, qua miền đã duyệt · mặc định tắt', style: muted),
                      value: s['imagesCollect'] == true,
                      onChanged: _busy ? null : (v) => _do(() => _api.patch(widget.id, {'imagesCollect': v})),
                    ),
                    SwitchListTile(
                      title: const Text('Hiện ảnh cho người dùng'),
                      subtitle: Text('Chỉ ảnh đã duyệt · tắt là về hình minh họa ngay', style: muted),
                      value: s['imagesDisplay'] == true,
                      onChanged: _busy ? null : (v) => _do(() => _api.patch(widget.id, {'imagesDisplay': v})),
                    ),
                    ListTile(
                      leading: const Icon(Icons.photo_library_rounded),
                      title: const Text('Quản lý ảnh'),
                      subtitle: Text('Trường ảnh, xem trước, duyệt, ẩn, tải lên, thu hồi', style: muted),
                      trailing: const Icon(Icons.chevron_right_rounded),
                      onTap: () async {
                        await Navigator.of(context).push(
                          MaterialPageRoute<void>(
                            builder: (_) => GroceryImagesAdminPage(api: _api, source: s),
                          ),
                        );
                        await _load();
                      },
                    ),
                  ],
                  if (s['adapterKey'] != 'csv-manual')
                    SwitchListTile(
                      title: Text('Chạy theo lịch lúc ${s['scheduleTime']} (giờ VN)'),
                      subtitle: Text('Lần kế tiếp: ${_t(s['nextRunUtc'])} · chạm giờ để đổi', style: muted),
                      value: s['scheduleEnabled'] == true,
                      onChanged: _busy ? null : (v) => _do(() => _api.patch(widget.id, {'scheduleEnabled': v})),
                      secondary: IconButton(onPressed: _busy ? null : _scheduleTime, icon: const Icon(Icons.schedule_rounded)),
                    ),
                  if (s['pausedUntil'] != null)
                    ListTile(
                      leading: const Icon(Icons.pause_circle_rounded, color: AppColors.warning),
                      title: Text('Tạm dừng tới ${_t(s['pausedUntil'])}'),
                      subtitle: Text('${s['pauseReason']}'),
                      trailing: FilledButton.tonal(
                        onPressed: _busy ? null : () => _do(() => _api.patch(widget.id, {'resume': true}), ok: 'Đã bỏ tạm dừng — bấm Chạy ngay để chạy luôn'),
                        child: const Text('Bỏ tạm dừng'),
                      ),
                    ),
                  const SizedBox(height: 8),
                  Row(
                    children: [
                      if (s['adapterKey'] != 'csv-manual') ...[
                        Expanded(
                          child: FilledButton.icon(
                            // Tắt thu thập / chưa kích hoạt cấu hình → không bấm được (máy chủ cũng từ chối)
                            onPressed: _busy || s['activeConfigVersion'] == null || s['collectEnabled'] != true
                                ? null
                                : () => _do(() => _api.runNow(widget.id)),
                            icon: const Icon(Icons.play_arrow_rounded),
                            label: const Text('Chạy ngay'),
                          ),
                        ),
                        const SizedBox(width: 8),
                      ],
                      Expanded(
                        child: OutlinedButton.icon(
                          onPressed: _busy
                              ? null
                              : () async {
                                  if (s['schema'] == 2 || s['needsConfig'] == true && s['adapterKey'] == 'generic') {
                                    await context.push('/admin/grocery/source/${widget.id}/wizard');
                                    await _load();
                                    return;
                                  }
                                  final adapters = [for (final a in (_ov?['adapters'] as List? ?? const [])) a as String];
                                  final hosts = [for (final h in (_ov?['approvedHosts'] as List? ?? const [])) h as String];
                                  final r = await Navigator.of(context).push<bool>(
                                    MaterialPageRoute(
                                      builder: (_) => _ConfigEditor(api: _api, adapters: adapters, hosts: hosts, source: s),
                                    ),
                                  );
                                  if (r == true) await _load();
                                },
                          icon: const Icon(Icons.edit_rounded),
                          label: const Text('Sửa cấu hình'),
                        ),
                      ),
                    ],
                  ),
                  if (s['adapterKey'] != 'csv-manual' && s['collectEnabled'] != true)
                    Padding(
                      padding: const EdgeInsets.only(top: 6),
                      child: Text(
                        s['activeConfigVersion'] == null ? 'Kích hoạt một phiên bản cấu hình rồi bật "Thu thập" để chạy.' : 'Bật "Thu thập" để chạy ngay.',
                        style: muted,
                      ),
                    ),
                  const SectionTitle('Phiên bản cấu hình'),
                  for (final v in (s['versions'] as List? ?? const []).cast<Map>()) _versionTile(Map<String, dynamic>.from(v), s, scheme, muted),
                  const SectionTitle('Lượt chạy gần đây'),
                  if (_jobs.isEmpty) Text('Chưa có lượt nào', style: muted),
                  for (final j in _jobs)
                    ListTile(
                      dense: true,
                      contentPadding: EdgeInsets.zero,
                      leading: Icon(j['kind'] == 'preview' ? Icons.science_rounded : Icons.sync_rounded, color: _statusColor(j['status'] as String, scheme)),
                      title: Text(
                        '${_kindLabel[j['kind']] ?? j['kind']} v${j['configVersion'] ?? '—'} · ${j['scopeKey']} · ${_statusLabel[j['status']] ?? j['status']}'
                        '${j['cancelRequestedAt'] != null && j['status'] == 'running' ? ' · đang dừng' : ''}',
                      ),
                      trailing: j['status'] == 'queued' || j['status'] == 'running'
                          ? IconButton(
                              tooltip: 'Huỷ lượt',
                              icon: const Icon(Icons.stop_circle_outlined),
                              onPressed: _busy || j['cancelRequestedAt'] != null
                                  ? null
                                  : () => _do(() => _api.cancelJob(j['id'] as String, reason: 'Huỷ từ màn quản trị'), ok: 'Đã yêu cầu huỷ'),
                            )
                          : null,
                      subtitle: Text(
                        '${_t(j['createdAt'])} · ${j['okCount']}/${j['readCount']} trang đạt${j['errorCode'] == null ? '' : ' · ${j['errorCode']}'}',
                      ),
                      onTap: j['kind'] == 'preview' || j['kind'] == 'dpreview' || j['kind'] == 'inspect' || j['kind'] == 'discover'
                          ? () => _showReport(j['id'] as String)
                          : null,
                    ),
                  const SectionTitle('Lỗi gần đây'),
                  if (_issues.isEmpty) Text('Không có', style: muted),
                  for (final i in _issues.take(15))
                    Text(
                      '${_t(i['occurredAt'])} · ${i['code']} · ${i['url'] ?? ''} ${i['detail'] ?? ''}',
                      style: muted,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                    ),
                  const SectionTitle('Nhật ký quản trị'),
                  if (_audit.isEmpty) Text('Chưa có', style: muted),
                  for (final a in _audit)
                    Text(
                      '${_t(a['occurredAt'])} · ${a['action']}${a['configVersion'] == null ? '' : ' v${a['configVersion']}'}${a['reason'] == null ? '' : ' · ${a['reason']}'}',
                      style: muted,
                    ),
                ],
              ),
            ),
    );
  }

  Widget _versionTile(Map<String, dynamic> v, Map<String, dynamic> s, ColorScheme scheme, TextStyle muted) {
    final st = v['status'] as String;
    final n = v['version'] as int;
    return Card(
      margin: const EdgeInsets.only(bottom: 8),
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Text('v$n · ${v['adapterKey']}', style: const TextStyle(fontWeight: FontWeight.w700)),
                const SizedBox(width: 8),
                _chip(_statusLabel[st] ?? st, _statusColor(st, scheme)),
                const Spacer(),
                Text(_t(v['createdAt']), style: muted),
              ],
            ),
            if (v['changeNote'] != null) Text('${v['changeNote']}', style: muted),
            if (v['testSummary'] != null) Text('Chạy thử: ${v['testSummary']}', style: muted),
            if (v['activatedAt'] != null) Text('Kích hoạt ${_t(v['activatedAt'])}', style: muted),
            Wrap(
              spacing: 8,
              children: [
                if (st == 'draft' || st == 'failed' || st == 'passed')
                  TextButton.icon(
                    onPressed: _busy ? null : () => _do(() => _api.preview(widget.id, n)),
                    icon: const Icon(Icons.science_rounded),
                    label: const Text('Chạy thử'),
                  ),
                if (v['testJobId'] != null)
                  TextButton.icon(
                    onPressed: () => _showReport(v['testJobId'] as String),
                    icon: const Icon(Icons.table_view_rounded),
                    label: const Text('Xem trước'),
                  ),
                if (st == 'passed')
                  FilledButton.tonalIcon(
                    onPressed: _busy
                        ? null
                        : () async {
                            final prices = (v['config'] as Map?)?['schema'] == 2 && (v['config'] as Map?)?['mode'] != 'catalog-only';
                            if (!await confirm(
                              context,
                              'Kích hoạt v$n?',
                              message:
                                  'Lượt đang chờ của phiên bản cũ sẽ bị huỷ. Giá cũ được giữ nguyên.'
                                  '${prices ? '\n\nXác nhận bạn ĐÃ đối chiếu giá mẫu trong báo cáo chạy thử với website.' : ''}',
                              ok: prices ? 'Đã đối chiếu, kích hoạt' : 'Kích hoạt',
                            )) {
                              return;
                            }
                            await _do(() => _api.activate(widget.id, n, confirmPrices: prices), ok: 'Đã kích hoạt v$n');
                          },
                    icon: const Icon(Icons.rocket_launch_rounded),
                    label: const Text('Kích hoạt'),
                  ),
                if (st == 'retired' && v['activatedAt'] != null && s['activeConfigVersion'] != n)
                  TextButton.icon(
                    onPressed: _busy ? null : () => _do(() => _api.rollback(widget.id, toVersion: n), ok: 'Đã quay lại v$n'),
                    icon: const Icon(Icons.history_rounded),
                    label: const Text('Quay lại bản này'),
                  ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  Future<void> _showReport(String jobId) async {
    Map<String, dynamic> job;
    try {
      job = await _api.job(jobId);
    } on ApiException catch (e) {
      if (mounted) showToast(context, e.message, error: true);
      return;
    }
    if (!mounted) return;
    final rep = job['report'] as Map?;
    final scheme = Theme.of(context).colorScheme;
    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      builder: (c) => DraggableScrollableSheet(
        expand: false,
        initialChildSize: .8,
        builder: (c, ctl) => ListView(
          controller: ctl,
          padding: const EdgeInsets.fromLTRB(16, 0, 16, 24),
          children: [
            Text('Báo cáo chạy thử · ${_statusLabel[job['status']] ?? job['status']}', style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w800)),
            if (rep == null)
              const Padding(padding: EdgeInsets.only(top: 12), child: Text('Chưa có báo cáo — worker chưa chạy lượt này.'))
            else if (rep['items'] == null) ...[
              for (final e in rep.entries.where((e) => e.value is! List && e.value is! Map)) Text('${e.key}: ${e.value}'),
              for (final e in rep.entries.where((e) => e.value is List))
                for (final x in (e.value as List).take(15)) Text('${e.key}: ${x is Map ? (x['url'] ?? x) : x}', maxLines: 2, overflow: TextOverflow.ellipsis),
            ] else ...[
              Text(
                '${rep['validItems']} mặt hàng đạt · ${rep['itemErrors']} lỗi · ${rep['pages']} trang · ${rep['outcome']}${rep['stopCode'] == null ? '' : ' (${rep['stopCode']})'}',
              ),
              Text('${rep['note'] ?? ''}', style: TextStyle(color: scheme.onSurfaceVariant)),
              const Divider(),
              for (final it in (rep['items'] as List? ?? const []).cast<Map>())
                ListTile(
                  dense: true,
                  contentPadding: EdgeInsets.zero,
                  leading: Icon(
                    it['status'] == 'ok' ? Icons.check_circle_rounded : Icons.cancel_rounded,
                    color: it['status'] == 'ok' ? AppColors.income : scheme.error,
                  ),
                  title: Text(it['name'] as String? ?? it['url'] as String? ?? ''),
                  subtitle: Text(
                    [
                      if (it['priceVnd'] != null) 'giá ${vnd(it['priceVnd'] as num)}',
                      if (it['listPriceVnd'] != null) 'gốc ${vnd(it['listPriceVnd'] as num)}',
                      if (it['packQuantity'] != null)
                        'quy cách ${GroceryUnits.amount((it['packQuantity'] as num).toDouble(), it['packUnit'] as String? ?? '')}',
                      if (it['isWeighed'] == true) 'hàng cân',
                      if (it['availability'] != null) '${it['availability']}',
                      if (it['productKey'] != null) '→ ${it['productKey']}',
                      '${it['storeName']}${it['branchVerified'] == true ? '' : ' (chưa xác minh chi nhánh)'}',
                      if (it['reason'] != null) '${it['reason']}',
                    ].join(' · '),
                  ),
                ),
            ],
          ],
        ),
      ),
    );
  }
}

class _ListingsTab extends StatefulWidget {
  const _ListingsTab({required this.api});
  final GroceryAdminApi api;

  @override
  State<_ListingsTab> createState() => _ListingsTabState();
}

class _ListingsTabState extends State<_ListingsTab> with AutomaticKeepAliveClientMixin {
  List<Map<String, dynamic>>? _items;
  String _match = 'none';
  static const _products = {'egg': 'Trứng gà', 'tofu': 'Đậu hũ', 'leafy': 'Rau lá', 'pork': 'Thịt heo', 'chicken': 'Thịt gà', 'rice': 'Gạo'};

  @override
  bool get wantKeepAlive => true;

  @override
  void initState() {
    super.initState();
    unawaited(_load());
  }

  Future<void> _load() async {
    try {
      final r = await widget.api.listings(match: _match, take: 150);
      if (mounted) setState(() => _items = r);
    } on ApiException catch (e) {
      if (mounted) showToast(context, e.message, error: true);
    }
  }

  Future<void> _set(Map<String, dynamic> l, {String? product, bool reject = false}) async {
    try {
      await widget.api.match(l['id'] as String, productKey: product, reject: reject);
      await _load();
    } on ApiException catch (e) {
      if (mounted) showToast(context, e.message, error: true);
    }
  }

  @override
  Widget build(BuildContext context) {
    super.build(context);
    return Column(
      children: [
        Padding(
          padding: const EdgeInsets.all(12),
          child: SegmentedButton<String>(
            segments: const [
              ButtonSegment(value: 'none', label: Text('Chưa ghép')),
              ButtonSegment(value: 'auto', label: Text('Tự ghép')),
              ButtonSegment(value: 'confirmed', label: Text('Đã xác nhận')),
            ],
            selected: {_match},
            onSelectionChanged: (s) {
              setState(() => (_match = s.first, _items = null));
              unawaited(_load());
            },
          ),
        ),
        Expanded(
          child: _items == null
              ? const SkeletonList()
              : _items!.isEmpty
              ? const EmptyState(icon: Icons.inventory_2_rounded, title: 'Không có sản phẩm')
              : ListView(
                  children: [
                    for (final l in _items!)
                      ListTile(
                        title: Text('${l['name']}'),
                        subtitle: Text(
                          '${l['sourceKey']} · ${l['sourceSku']} · ${l['packQuantity'] ?? '?'} ${l['packUnit'] ?? ''}${l['productKey'] == null ? '' : ' → ${l['productKey']}'}',
                        ),
                        trailing: PopupMenuButton<String>(
                          onSelected: (v) => v == 'reject' ? _set(l, reject: true) : _set(l, product: v),
                          itemBuilder: (_) => [
                            for (final e in _products.entries) PopupMenuItem(value: e.key, child: Text('Là: ${e.value}')),
                            const PopupMenuItem(value: 'reject', child: Text('Không dùng cho Đi chợ')),
                          ],
                        ),
                      ),
                  ],
                ),
        ),
      ],
    );
  }
}

class _PendingTab extends StatefulWidget {
  const _PendingTab({required this.api});
  final GroceryAdminApi api;

  @override
  State<_PendingTab> createState() => _PendingTabState();
}

class _PendingTabState extends State<_PendingTab> with AutomaticKeepAliveClientMixin {
  List<Map<String, dynamic>>? _items;

  @override
  bool get wantKeepAlive => true;

  @override
  void initState() {
    super.initState();
    unawaited(_load());
  }

  Future<void> _load() async {
    try {
      final r = await widget.api.pending();
      if (mounted) setState(() => _items = r);
    } on ApiException catch (e) {
      if (mounted) showToast(context, e.message, error: true);
    }
  }

  @override
  Widget build(BuildContext context) {
    super.build(context);
    final items = _items;
    if (items == null) return const SkeletonList();
    if (items.isEmpty) return const EmptyState(icon: Icons.verified_rounded, title: 'Không có giá chờ duyệt');
    return RefreshIndicator(
      onRefresh: _load,
      child: ListView(
        children: [
          for (final o in items)
            ListTile(
              title: Text('${o['listingName']}'),
              subtitle: Text(
                '${o['sourceKey']} · ${o['storeName']} · ${vnd(o['priceVnd'] as num)} → ${vnd(o['pendingPriceVnd'] as num)}\n${o['pendingReason'] ?? ''}',
              ),
              isThreeLine: true,
              trailing: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  IconButton(
                    tooltip: 'Từ chối',
                    icon: const Icon(Icons.close_rounded),
                    onPressed: () async {
                      await widget.api.review(o['id'] as String, false);
                      await _load();
                    },
                  ),
                  IconButton(
                    tooltip: 'Áp dụng',
                    icon: const Icon(Icons.check_rounded),
                    onPressed: () async {
                      await widget.api.review(o['id'] as String, true);
                      await _load();
                    },
                  ),
                ],
              ),
            ),
        ],
      ),
    );
  }
}

class _CsvTab extends StatefulWidget {
  const _CsvTab({required this.api});
  final GroceryAdminApi api;

  @override
  State<_CsvTab> createState() => _CsvTabState();
}

class _CsvTabState extends State<_CsvTab> with AutomaticKeepAliveClientMixin {
  final _csv = TextEditingController(text: 'source,store,storeName,region,channel,sku,name,packQuantity,unit,priceVnd,observedAt,availability,product\n');
  Map<String, dynamic>? _result;
  bool _busy = false;

  @override
  bool get wantKeepAlive => true;

  @override
  void dispose() {
    _csv.dispose();
    super.dispose();
  }

  Future<void> _run(bool confirmImport) async {
    setState(() => _busy = true);
    try {
      final r = await widget.api.importCsv(_csv.text, confirm: confirmImport);
      if (!mounted) return;
      setState(() => _result = r);
      if (r['confirmed'] == true) showToast(context, 'Đã nhập: ${r['created']} mới, ${r['changed']} đổi giá, ${r['confirmed2']} không đổi');
    } on ApiException catch (e) {
      if (mounted) showToast(context, e.message, error: true);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    super.build(context);
    final scheme = Theme.of(context).colorScheme;
    final r = _result;
    final canImport = r != null && r['invalid'] == 0 && r['valid'] as int > 0 && r['confirmed'] != true;
    return ListView(
      padding: const EdgeInsets.all(16),
      children: [
        Text(
          'Dán CSV UTF-8 (chỉ nhập vào nguồn nhập tay, vd "csv" / "thanhlong"). Xem trước trước — còn dòng lỗi thì không ghi gì.',
          style: TextStyle(color: scheme.onSurfaceVariant),
        ),
        const SizedBox(height: 8),
        TextField(
          controller: _csv,
          maxLines: 10,
          minLines: 6,
          style: const TextStyle(fontFamily: 'monospace', fontSize: 12),
          decoration: const InputDecoration(border: OutlineInputBorder()),
        ),
        const SizedBox(height: 8),
        Row(
          children: [
            Expanded(
              child: OutlinedButton(onPressed: _busy ? null : () => _run(false), child: const Text('Xem trước')),
            ),
            const SizedBox(width: 8),
            Expanded(
              child: FilledButton(onPressed: _busy || !canImport ? null : () => _run(true), child: const Text('Nhập')),
            ),
          ],
        ),
        if (r != null) ...[
          const SizedBox(height: 12),
          Text('${r['valid']} dòng hợp lệ · ${r['invalid']} dòng lỗi', style: const TextStyle(fontWeight: FontWeight.w700)),
          for (final row in (r['rows'] as List? ?? const []).cast<Map>())
            ListTile(
              dense: true,
              contentPadding: EdgeInsets.zero,
              leading: Icon(
                row['status'] == 'ok' ? Icons.check_circle_rounded : Icons.error_rounded,
                color: row['status'] == 'ok' ? AppColors.income : scheme.error,
              ),
              title: Text('Dòng ${row['line']}: ${row['name'] ?? ''} ${row['priceVnd'] == null ? '' : vnd(row['priceVnd'] as num)}'),
              subtitle: (row['errors'] as Map).isEmpty
                  ? (row['action'] == null ? null : Text('${row['action']}'))
                  : Text((row['errors'] as Map).entries.map((e) => '${e.key}: ${e.value}').join(' · '), style: TextStyle(color: scheme.error)),
            ),
        ],
      ],
    );
  }
}

class _TargetsSheet extends StatefulWidget {
  const _TargetsSheet({required this.api, required this.sourceId});
  final GroceryAdminApi api;
  final String sourceId;

  @override
  State<_TargetsSheet> createState() => _TargetsSheetState();
}

class _TargetsSheetState extends State<_TargetsSheet> {
  Map<String, dynamic>? _page;
  int _n = 1;
  String? _status;

  @override
  void initState() {
    super.initState();
    unawaited(_load());
  }

  void _go(int n) {
    setState(() => _n = n);
    unawaited(_load());
  }

  Future<void> _load() async {
    try {
      final r = await widget.api.targets(widget.sourceId, status: _status, page: _n);
      if (mounted) setState(() => _page = r);
    } on ApiException catch (e) {
      if (mounted) showToast(context, e.message, error: true);
    }
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final p = _page;
    final total = p?['totalCount'] as int? ?? 0;
    final size = p?['pageSize'] as int? ?? 50;
    return DraggableScrollableSheet(
      expand: false,
      initialChildSize: .85,
      builder: (c, ctl) => Column(
        children: [
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16),
            child: Row(
              children: [
                Expanded(
                  child: Text('$total URL mục tiêu', style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w800)),
                ),
                DropdownButton<String?>(
                  value: _status,
                  items: const [
                    DropdownMenuItem(value: null, child: Text('Tất cả')),
                    DropdownMenuItem(value: 'active', child: Text('Đang theo dõi')),
                    DropdownMenuItem(value: 'duplicate', child: Text('Trùng mã')),
                    DropdownMenuItem(value: 'error', child: Text('Lỗi')),
                  ],
                  onChanged: (v) {
                    setState(() => (_status = v, _n = 1, _page = null));
                    unawaited(_load());
                  },
                ),
              ],
            ),
          ),
          Expanded(
            child: p == null
                ? const SkeletonList()
                : ListView(
                    controller: ctl,
                    children: [
                      for (final t in (p['items'] as List).cast<Map>())
                        ListTile(
                          dense: true,
                          title: Text('${t['url']}', maxLines: 1, overflow: TextOverflow.ellipsis),
                          subtitle: Text(
                            '${t['scopeKey']} · ${t['status']}${t['sku'] == null ? '' : ' · ${t['sku']}'} · thành công ${_t(t['lastSuccessAt'])} · đến hạn ${_t(t['nextDueAt'])}'
                            '${t['lastErrorCode'] == null ? '' : ' · lỗi ${t['lastErrorCode']} ×${t['errorCount']}'}',
                            style: TextStyle(color: scheme.onSurfaceVariant),
                          ),
                        ),
                      Row(
                        mainAxisAlignment: MainAxisAlignment.center,
                        children: [
                          IconButton(onPressed: _n > 1 ? () => _go(_n - 1) : null, icon: const Icon(Icons.chevron_left_rounded)),
                          Text('Trang $_n / ${(total / size).ceil().clamp(1, 1 << 30)}'),
                          IconButton(onPressed: _n * size < total ? () => _go(_n + 1) : null, icon: const Icon(Icons.chevron_right_rounded)),
                        ],
                      ),
                    ],
                  ),
          ),
        ],
      ),
    );
  }
}

/// Chính sách miền dùng chung: gửi duyệt, duyệt (quyền riêng), thu hồi (huỷ lượt chờ, dừng lượt đang chạy). Miền bị máy chủ cấm luôn bị chặn.
class _HostsTab extends ConsumerStatefulWidget {
  const _HostsTab({required this.api});
  final GroceryAdminApi api;

  @override
  ConsumerState<_HostsTab> createState() => _HostsTabState();
}

class _HostsTabState extends ConsumerState<_HostsTab> with AutomaticKeepAliveClientMixin {
  List<Map<String, dynamic>>? _items;
  final _host = TextEditingController();

  @override
  bool get wantKeepAlive => true;

  @override
  void initState() {
    super.initState();
    unawaited(_load());
  }

  @override
  void dispose() {
    _host.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    try {
      final r = await widget.api.hostPolicies();
      if (mounted) setState(() => _items = r);
    } on ApiException catch (e) {
      if (mounted) showToast(context, e.message, error: true);
    }
  }

  Future<void> _request() async {
    try {
      await widget.api.requestHost({'host': _host.text.trim().toLowerCase()});
      _host.clear();
      await _load();
    } on ApiException catch (e) {
      if (mounted) showToast(context, e.fieldErrors.values.firstOrNull ?? e.message, error: true);
    }
  }

  Future<void> _revoke(Map<String, dynamic> p) async {
    final reason = TextEditingController();
    final ok = await showDialog<bool>(
      context: context,
      builder: (c) => AlertDialog(
        title: Text('Thu hồi ${p['host']}?'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Text('Lượt đang chờ bị huỷ, lượt đang chạy dừng trước yêu cầu kế tiếp. Khởi động lại máy chủ KHÔNG tự duyệt lại.'),
            TextField(
              controller: reason,
              decoration: const InputDecoration(labelText: 'Lý do *'),
            ),
          ],
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(c), child: const Text('Huỷ')),
          FilledButton(onPressed: () => Navigator.pop(c, true), child: const Text('Thu hồi')),
        ],
      ),
    );
    if (ok == true) {
      try {
        await widget.api.revokeHost(p['id'] as String, reason.text.trim());
        await _load();
      } on ApiException catch (e) {
        if (mounted) showToast(context, e.fieldErrors.values.firstOrNull ?? e.message, error: true);
      }
    }
    reason.dispose();
  }

  @override
  Widget build(BuildContext context) {
    super.build(context);
    final scheme = Theme.of(context).colorScheme;
    final canApprove = ref.watch(sessionProvider).can(Perm.qtDiChoDuyetMien);
    final items = _items;
    if (items == null) return const SkeletonList();
    return RefreshIndicator(
      onRefresh: _load,
      child: ListView(
        padding: const EdgeInsets.fromLTRB(16, 12, 16, 96),
        children: [
          Row(
            children: [
              Expanded(
                child: TextField(
                  controller: _host,
                  keyboardType: TextInputType.url,
                  decoration: const InputDecoration(labelText: 'Gửi duyệt miền mới'),
                ),
              ),
              const SizedBox(width: 8),
              OutlinedButton(onPressed: _request, child: const Text('Gửi')),
            ],
          ),
          const SizedBox(height: 8),
          for (final p in items)
            Card(
              margin: const EdgeInsets.only(bottom: 8),
              child: ListTile(
                title: Text('${p['host']}'),
                subtitle: Text(
                  [
                    groceryHostStatusLabel(p),
                    'giãn cách ${p['minDelaySeconds']}s',
                    '${p['usedToday']}/${p['maxRequestsPerDay']} yêu cầu hôm nay',
                    if ((p['sources'] as List? ?? const []).isNotEmpty) 'nguồn: ${(p['sources'] as List).join(', ')}',
                    if (p['basis'] != null) 'căn cứ: ${p['basis']}',
                    if (p['reviewNote'] != null) '${p['reviewNote']}',
                  ].join(' · '),
                  style: TextStyle(color: scheme.onSurfaceVariant),
                ),
                trailing: !canApprove
                    ? null
                    : p['status'] == 'approved'
                    ? TextButton(onPressed: () => _revoke(p), child: const Text('Thu hồi'))
                    : TextButton(
                        onPressed: p['blockedByServer'] == true
                            ? null
                            : () async {
                                if (await groceryApproveHostDialog(context, widget.api, p)) await _load();
                              },
                        child: const Text('Duyệt'),
                      ),
              ),
            ),
        ],
      ),
    );
  }
}
