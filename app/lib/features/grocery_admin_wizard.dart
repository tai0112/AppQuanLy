// Thêm / sửa nguồn giá Đi chợ hoàn toàn qua giao diện (schema 2, bộ đọc chung "generic") — 6 bước:
// 1 Miền (duyệt) → 2 Khảo sát URL mẫu → 3 Cách tìm sản phẩm → 4 Ánh xạ trường → 5 Chạy thử → 6 Lịch & kích hoạt.
// Không cần nhập JSON; chế độ nâng cao cho sửa selector CSS / đường dẫn JSON. Mọi lần lưu = phiên bản nháp mới, không đụng bản đang chạy.
// API chỉ xếp lượt (khảo sát / xem thử / chạy thử) cho worker; màn hình chỉ hiển thị chữ đã làm sạch — không hiển thị HTML của website.
import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../core/theme.dart';
import '../core/ui.dart';
import '../data/api.dart';
import '../data/grocery.dart';
import '../data/session.dart';
import '../providers.dart';
import 'grocery.dart' show vnd;

const _fieldLabels = {
  'sku': 'Mã sản phẩm (SKU)',
  'name': 'Tên',
  'price': 'Giá bán',
  'listPrice': 'Giá niêm yết / giá gốc',
  'pack': 'Quy cách',
  'unit': 'Đơn vị',
  'stock': 'Tồn kho',
  'link': 'Liên kết chi tiết',
  'brand': 'Thương hiệu',
  'gtin': 'Mã vạch',
  'validUntil': 'Hạn khuyến mãi',
  'conditions': 'Điều kiện khuyến mãi',
};

const _steps = ['Miền', 'Khảo sát', 'Tìm sản phẩm', 'Ánh xạ trường', 'Chạy thử', 'Lịch & kích hoạt'];

Map<String, dynamic> _m(Object? v) => v is Map ? Map<String, dynamic>.from(v) : <String, dynamic>{};
List<Map<String, dynamic>> _l(Object? v) => [for (final x in (v as List? ?? const [])) _m(x)];
List<String> _s(Object? v) => [for (final x in (v as List? ?? const [])) '$x'];

/// Sao chép sâu thành Map/List kiểu dynamic (literal lồng nhau mặc định là `Map<String, Object>` — không gán null được).
Map<String, dynamic> groceryDeepCopy(Map<dynamic, dynamic> m) => <String, dynamic>{for (final e in m.entries) '${e.key}': _dcv(e.value)};

Object? _dcv(Object? v) => v is Map
    ? groceryDeepCopy(v)
    : v is List
    ? <dynamic>[for (final x in v) _dcv(x)]
    : v;

/// Cấu hình schema 2 mặc định cho một miền (giống GroceryTemplates.Base ở máy chủ).
Map<String, dynamic> groceryBaseConfig(String host) => groceryDeepCopy(_baseConfig(host));

Map<String, dynamic> _baseConfig(String host) => {
  'schema': 2,
  'host': host,
  'mode': 'catalog-and-prices',
  'stores': [
    {'code': 'web-default', 'name': 'Online', 'region': 'VN', 'channel': 'online', 'branchVerified': false},
  ],
  'discovery': {
    'type': 'list',
    'seeds': ['/'],
  },
  'extract': {'from': 'detail', 'type': 'jsonld', 'fields': <String, dynamic>{}},
  'normalize': {'currency': 'VND', 'locale': 'vi-VN', 'missingPrice': 'catalog-only', 'skuFallback': 'none'},
  'limits': {'minDelaySeconds': 5, 'maxDetailPagesPerRun': 200, 'maxRequestsPerDay': 600, 'maxItemsPerPage': 60},
  'schedule': {'timeZone': 'Asia/Ho_Chi_Minh', 'discoverAt': '02:00', 'refreshAt': '05:30', 'refreshRunsPerDay': 1, 'discoverEveryDays': 1},
  'quality': {'maxPriceAgeHours': 36, 'onMissingRequiredField': 'quarantine', 'minValidRatio': 0.5},
};

class GroceryWizardPage extends ConsumerStatefulWidget {
  const GroceryWizardPage({super.key, this.sourceId});
  final String? sourceId;

  @override
  ConsumerState<GroceryWizardPage> createState() => _GroceryWizardPageState();
}

class _GroceryWizardPageState extends ConsumerState<GroceryWizardPage> {
  late final GroceryAdminApi _api = GroceryAdminApi(ref.read(apiProvider));
  final _key = TextEditingController();
  final _name = TextEditingController();
  final _newHost = TextEditingController();
  final _samples = [TextEditingController(), TextEditingController(), TextEditingController()];

  int _step = 0;
  bool _busy = false;
  bool _advanced = false;
  bool _confirmPrices = false;
  Map<String, String> _errors = {};

  Map<String, dynamic>? _ov;
  List<Map<String, dynamic>> _hosts = [];
  List<Map<String, dynamic>> _templates = [];
  Map<String, dynamic>? _source; // nguồn đã lưu (nháp)
  Map<String, dynamic> _cfg = groceryBaseConfig('');
  String? _savedJson; // cấu hình của phiên bản đã lưu gần nhất (so để biết cần lưu / chạy thử lại)

  Map<String, dynamic>? _inspect, _discover, _preview;
  String? _waitingJob;
  Timer? _poll;

  bool get _isNew => widget.sourceId == null && _source == null;
  String get _host => '${_cfg['host'] ?? ''}';
  Map<String, dynamic> get _disc => _cfg['discovery'] as Map<String, dynamic>;
  Map<String, dynamic> get _ext => _cfg['extract'] as Map<String, dynamic>;
  Map<String, dynamic> get _fields => _ext['fields'] as Map<String, dynamic>;
  bool get _catalogOnly => _cfg['mode'] == 'catalog-only';
  int? get _latestVersion => (_source?['latest'] as Map?)?['version'] as int?;
  String? get _latestStatus => (_source?['latest'] as Map?)?['status'] as String?;
  bool get _dirty => _savedJson != _encode(_cfg);

  @override
  void initState() {
    super.initState();
    unawaited(_init());
  }

  @override
  void dispose() {
    _poll?.cancel();
    for (final c in [_key, _name, _newHost, ..._samples]) {
      c.dispose();
    }
    super.dispose();
  }

  static String _encode(Map<String, dynamic> m) => m.toString();

  Map<String, dynamic> _deepCopy(Map<String, dynamic> m) => groceryDeepCopy(m);

  Future<void> _init() async {
    try {
      final r = await Future.wait([_api.overview(), _api.hostPolicies(), _api.templates()]);
      _ov = r[0] as Map<String, dynamic>;
      _hosts = r[1] as List<Map<String, dynamic>>;
      _templates = r[2] as List<Map<String, dynamic>>;
      if (widget.sourceId != null) await _reloadSource(widget.sourceId!, adoptConfig: true);
      if (mounted) setState(() {});
    } on ApiException catch (e) {
      if (mounted) showToast(context, e.message, error: true);
    }
  }

  Future<void> _reloadSource(String id, {bool adoptConfig = false}) async {
    final s = await _api.source(id);
    _source = s;
    final cfg = _m((s['latest'] as Map?)?['config']);
    if (adoptConfig && cfg['schema'] == 2) {
      final base = groceryBaseConfig('${cfg['host']}');
      _cfg = _deepCopy({...base, ...cfg});
      _ext['fields'] = _m(_ext['fields']);
      _savedJson = _encode(_cfg);
      _key.text = '${s['key']}';
      _name.text = '${s['name']}';
      final seeds = _s(_disc['seeds']);
      if (_samples[0].text.isEmpty && seeds.isNotEmpty) _samples[0].text = 'https://$_host${seeds.first}';
    } else if (cfg['schema'] == 2) {
      _savedJson = _encode({..._cfg});
    }
  }

  // ───────────── lưu nháp / phiên bản ─────────────

  /// Lưu cấu hình hiện tại: nguồn mới → tạo nháp v1; đã có → phiên bản nháp mới (chỉ khi có thay đổi). Trả về số phiên bản.
  Future<int?> _save({String? note}) async {
    setState(() => (_busy = true, _errors = {}));
    try {
      if (_source == null) {
        final s = await _api.create({'key': _key.text.trim(), 'name': _name.text.trim(), 'config': _cfg, 'changeNote': note ?? 'Tạo nháp (quy trình 6 bước)'});
        _source = s;
      } else if (_dirty) {
        _source = await _api.patch(_source!['id'] as String, {'config': _cfg, 'baseVersion': _latestVersion, 'changeNote': note ?? 'Sửa qua quy trình 6 bước'});
      }
      _savedJson = _encode(_cfg);
      return _latestVersion;
    } on ApiException catch (e) {
      if (mounted) {
        setState(() => _errors = e.fieldErrors.isEmpty ? {'': e.message} : e.fieldErrors);
        showToast(context, e.fieldErrors.isEmpty ? e.message : 'Cấu hình chưa hợp lệ — xem lỗi theo từng trường', error: true);
      }
      return null;
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  /// Chờ worker xong một lượt (khảo sát / xem thử / chạy thử) — làm mới nhẹ mỗi 2 giây, dừng khi rời màn.
  Future<Map<String, dynamic>?> _wait(String jobId) async {
    _poll?.cancel();
    setState(() => _waitingJob = jobId);
    final done = Completer<Map<String, dynamic>?>();
    Future<void> tick() async {
      if (!mounted) return done.complete(null);
      try {
        final j = await _api.job(jobId);
        if (j['status'] == 'queued' || j['status'] == 'running') {
          _poll = Timer(const Duration(seconds: 2), tick);
          return;
        }
        done.complete(j);
      } on ApiException catch (e) {
        if (mounted) showToast(context, e.message, error: true);
        done.complete(null);
      }
    }

    unawaited(tick());
    final r = await done.future;
    if (mounted) setState(() => _waitingJob = null);
    return r;
  }

  Future<void> _cancelWait() async {
    final id = _waitingJob;
    if (id == null) return;
    _poll?.cancel();
    try {
      await _api.cancelJob(id, reason: 'Huỷ từ quy trình thêm nguồn');
    } on ApiException catch (e) {
      if (mounted) showToast(context, e.message, error: true);
    }
    if (mounted) setState(() => _waitingJob = null);
  }

  // ───────────── bước 1: miền ─────────────

  Future<void> _requestHost() async {
    final host = _newHost.text.trim().toLowerCase();
    if (host.isEmpty) return;
    setState(() => _busy = true);
    try {
      await _api.requestHost({'host': host, 'reason': 'Thêm nguồn qua quy trình 6 bước'});
      _hosts = await _api.hostPolicies();
      _newHost.clear();
      if (mounted) showToast(context, 'Đã gửi duyệt $host');
    } on ApiException catch (e) {
      if (mounted) showToast(context, e.fieldErrors.values.firstOrNull ?? e.message, error: true);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _approveHost(Map<String, dynamic> p) async {
    final ok = await groceryApproveHostDialog(context, _api, p);
    if (ok) {
      _hosts = await _api.hostPolicies();
      _ov = await _api.overview();
      if (mounted) setState(() {});
    }
  }

  void _pickHost(String host) {
    setState(() {
      _cfg['host'] = host;
      if (_samples[0].text.isEmpty || !_samples[0].text.contains(host)) _samples[0].text = 'https://$host/';
    });
  }

  // ───────────── bước 2: khảo sát ─────────────

  Future<void> _runInspect() async {
    final urls = [for (final c in _samples) c.text.trim()].where((u) => u.isNotEmpty).toList();
    if (urls.isEmpty) return showToast(context, 'Nhập ít nhất 1 URL mẫu', error: true);
    final first = Uri.tryParse(urls.first);
    if (first == null || first.host != _host) return showToast(context, 'URL mẫu phải thuộc miền $_host', error: true);
    // Nguồn mới: đường dẫn bắt đầu tạm = đường dẫn của URL mẫu (sửa được ở bước 3)
    if (_source == null) _disc['seeds'] = [first.path.isEmpty ? '/' : first.path + (first.hasQuery ? '?${first.query}' : '')];
    if (await _save(note: 'Nháp khảo sát') == null) return;
    setState(() => _busy = true);
    try {
      final r = await _api.inspect(_source!['id'] as String, urls);
      if (r['workerOnline'] != true && mounted) showToast(context, '${r['message']}', error: true);
      final job = await _wait((r['jobIds'] as List).first as String);
      if (mounted) setState(() => _inspect = job);
    } on ApiException catch (e) {
      if (mounted) showToast(context, e.fieldErrors.values.firstOrNull ?? e.message, error: true);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  void _applyRegion(Map<String, dynamic> r, {required bool list}) {
    setState(() {
      _ext
        ..['type'] = 'css'
        ..['from'] = list ? 'list' : 'detail'
        ..['item'] = (r['item'] as String?)?.isEmpty ?? true ? null : r['item']
        ..['script'] = null
        ..['root'] = null;
      _ext['fields'] = {for (final f in _l(r['fields'])) '${f['field']}': f['rule']};
      if (_fields.containsKey('stock')) {
        _ext['inStockText'] ??= 'Còn hàng';
        _ext['outOfStockText'] ??= 'Hết hàng';
      }
      if (list) _disc['productLink'] = null;
    });
    showToast(context, 'Đã áp dụng gợi ý — kiểm tra ở bước 4');
  }

  void _applyJsonLd() {
    setState(() {
      _ext
        ..['type'] = 'jsonld'
        ..['from'] = 'detail'
        ..['item'] = null
        ..['script'] = null
        ..['root'] = null;
      _ext['fields'] = <String, dynamic>{};
    });
    showToast(context, 'Đọc trang chi tiết bằng JSON-LD Product/Offer');
  }

  void _applyEmbedded(Map<String, dynamic> c) {
    setState(() {
      _ext
        ..['type'] = 'embedded-json'
        ..['from'] = (c['count'] as int? ?? 1) > 1 ? 'list' : 'detail'
        ..['item'] = null
        ..['script'] = c['script']
        ..['root'] = c['root'];
      _ext['fields'] = {for (final f in _l(c['fields'])) '${f['field']}': f['rule']};
    });
    showToast(context, 'Đã áp dụng JSON nhúng: ${c['root']}');
  }

  // ───────────── bước 3: xem thử tìm liên kết ─────────────

  Future<void> _runDiscover() async {
    final v = await _save(note: 'Nháp: cách tìm sản phẩm');
    if (v == null) return;
    setState(() => _busy = true);
    try {
      final r = await _api.discoverPreview(_source!['id'] as String, v);
      final job = await _wait((r['jobIds'] as List).first as String);
      if (mounted) setState(() => _discover = job);
    } on ApiException catch (e) {
      if (mounted) showToast(context, e.fieldErrors.values.firstOrNull ?? e.message, error: true);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  // ───────────── bước 5: chạy thử ─────────────

  Future<void> _runPreview() async {
    final v = await _save(note: 'Nháp chờ chạy thử');
    if (v == null) return;
    setState(() => _busy = true);
    try {
      final r = await _api.preview(_source!['id'] as String, v);
      if (r['workerOnline'] != true && mounted) showToast(context, '${r['message']}', error: true);
      final job = await _wait((r['jobIds'] as List).first as String);
      await _reloadSource(_source!['id'] as String);
      if (mounted) setState(() => (_preview = job, _confirmPrices = false));
    } on ApiException catch (e) {
      if (mounted) showToast(context, e.fieldErrors.values.firstOrNull ?? e.message, error: true);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  // ───────────── bước 6: kích hoạt ─────────────

  Future<void> _activate() async {
    final v = _latestVersion;
    if (v == null) return;
    setState(() => _busy = true);
    try {
      _source = await _api.activate(_source!['id'] as String, v, confirmPrices: _confirmPrices, reason: 'Kích hoạt qua quy trình 6 bước');
      if (mounted) showToast(context, 'Đã kích hoạt v$v');
    } on ApiException catch (e) {
      if (mounted) showToast(context, e.fieldErrors.values.firstOrNull ?? e.message, error: true);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _setCollect(bool on) async {
    setState(() => _busy = true);
    try {
      _source = await _api.patch(_source!['id'] as String, {'collectEnabled': on, 'scheduleEnabled': on});
    } on ApiException catch (e) {
      if (mounted) showToast(context, e.message, error: true);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  // ───────────── điều hướng ─────────────

  String? _blocker() => switch (_step) {
    0 when _host.isEmpty => 'Chọn miền đã duyệt',
    0 when _hostStatus(_host) != 'approved' => 'Miền chưa được duyệt',
    0 when _isNew && (_key.text.trim().isEmpty || _name.text.trim().isEmpty) => 'Nhập mã và tên nguồn',
    1 when _source == null => 'Khảo sát (lưu nháp) trước khi tiếp tục',
    2 when _s(_disc['seeds']).isEmpty => 'Cần ít nhất 1 đường dẫn bắt đầu',
    3 when _ext['type'] != 'jsonld' && !_fields.containsKey('name') => 'Chọn trường Tên',
    3 when _ext['type'] != 'jsonld' && !_catalogOnly && !_fields.containsKey('price') => 'Chọn trường Giá (hoặc chuyển sang chế độ chỉ danh mục)',
    4 when _latestStatus != 'passed' && _latestStatus != 'active' => 'Chạy thử cần ĐẠT trước khi kích hoạt',
    _ => null,
  };

  String? _hostStatus(String host) => _hosts.firstWhere((h) => h['host'] == host, orElse: () => const {})['status'] as String?;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final online = _ov?['workerOnline'] == true;
    final block = _blocker();
    return Scaffold(
      appBar: AppBar(title: Text(_isNew ? 'Thêm nguồn giá' : 'Sửa nguồn ${_source?['key'] ?? ''}')),
      bottomNavigationBar: KeyboardAvoidBottomBar(
        minimum: const EdgeInsets.fromLTRB(16, 8, 16, 12),
        child: Row(
          children: [
            if (_step > 0) ...[
              IconButton.outlined(tooltip: 'Quay lại', onPressed: _busy ? null : () => setState(() => _step--), icon: const Icon(Icons.arrow_back_rounded)),
              const SizedBox(width: 8),
            ],
            if (_step < _steps.length - 1)
              Expanded(
                child: Align(
                  alignment: Alignment.centerRight,
                  heightFactor: 1,
                  child: FilledButton.icon(
                    onPressed: _busy || block != null
                        ? null
                        : () async {
                            // Lưu nháp khi rời bước có chỉnh cấu hình (không bao giờ đụng phiên bản đang chạy)
                            if (_step >= 2 && _dirty && await _save() == null) return;
                            if (mounted) setState(() => _step++);
                          },
                    icon: const Icon(Icons.arrow_forward_rounded),
                    label: Text(block ?? 'Tiếp', maxLines: 1, overflow: TextOverflow.ellipsis),
                  ),
                ),
              ),
          ],
        ),
      ),
      body: _ov == null
          ? const SkeletonList()
          : Column(
              children: [
                _StepHeader(step: _step, onTap: (i) => i < _step && !_busy ? setState(() => _step = i) : null),
                if (!online)
                  _Banner(
                    icon: Icons.cloud_off_rounded,
                    color: scheme.error,
                    text: 'Worker đang KHÔNG chạy: khảo sát / chạy thử sẽ nằm chờ tới khi dịch vụ LinTinGrocery hoạt động.',
                  ),
                if (_waitingJob != null)
                  _Banner(
                    icon: Icons.hourglass_top_rounded,
                    color: AppColors.warning,
                    text: 'Đang chờ worker xử lý…',
                    action: TextButton(onPressed: _cancelWait, child: const Text('Huỷ lượt')),
                  ),
                Expanded(
                  child: AnimatedSwitcher(
                    duration: const Duration(milliseconds: 260),
                    switchInCurve: Curves.easeOutCubic,
                    switchOutCurve: Curves.easeInCubic,
                    transitionBuilder: (child, a) => FadeTransition(
                      opacity: a,
                      child: SlideTransition(
                        position: Tween(begin: const Offset(.04, 0), end: Offset.zero).animate(a),
                        child: child,
                      ),
                    ),
                    child: KeyedSubtree(key: ValueKey(_step), child: _body(scheme)),
                  ),
                ),
              ],
            ),
    );
  }

  Widget _body(ColorScheme scheme) {
    final muted = TextStyle(fontSize: 12.5, color: scheme.onSurfaceVariant);
    final children = switch (_step) {
      0 => _stepHost(scheme, muted),
      1 => _stepInspect(scheme, muted),
      2 => _stepDiscovery(scheme, muted),
      3 => _stepFields(scheme, muted),
      4 => _stepPreview(scheme, muted),
      _ => _stepActivate(scheme, muted),
    };
    return ListView(
      padding: const EdgeInsets.fromLTRB(16, 8, 16, 24),
      children: [
        ...children,
        if (_errors.isNotEmpty) ...[
          const SizedBox(height: 12),
          for (final e in _errors.entries) Text(e.key.isEmpty ? e.value : '${e.key}: ${e.value}', style: TextStyle(color: scheme.error, fontSize: 12.5)),
        ],
      ],
    );
  }

  // ── Bước 1 ──
  List<Widget> _stepHost(ColorScheme scheme, TextStyle muted) {
    final session = ref.read(sessionProvider);
    final canApprove = session.can(Perm.qtDiChoDuyetMien);
    return [
      if (_isNew) ...[
        TextField(
          controller: _key,
          onChanged: (_) => setState(() {}),
          decoration: InputDecoration(labelText: 'Mã nguồn (chữ thường, số, -)', errorText: _errors['key']),
        ),
        TextField(
          controller: _name,
          onChanged: (_) => setState(() {}),
          decoration: InputDecoration(labelText: 'Tên hiển thị', errorText: _errors['name']),
        ),
        const SizedBox(height: 12),
      ],
      const SectionTitle('Miền website'),
      Text('Chỉ miền đã duyệt (căn cứ: robots, điều khoản, mục đích cá nhân) mới được tải. Danh sách cấm của máy chủ luôn thắng.', style: muted),
      const SizedBox(height: 8),
      for (final p in _hosts)
        ListTile(
          contentPadding: EdgeInsets.zero,
          enabled: _isNew && p['status'] == 'approved' || _host == p['host'],
          onTap: _isNew && p['status'] == 'approved' ? () => _pickHost('${p['host']}') : null,
          leading: AnimatedSwitcher(
            duration: const Duration(milliseconds: 180),
            child: Icon(
              _host == p['host'] ? Icons.radio_button_checked_rounded : Icons.radio_button_unchecked_rounded,
              key: ValueKey(_host == p['host']),
              color: _host == p['host'] ? scheme.primary : scheme.onSurfaceVariant,
            ),
          ),
          title: Text('${p['host']}'),
          subtitle: Text(
            [
              groceryHostStatusLabel(p),
              'giãn cách ${p['minDelaySeconds']}s · ${p['usedToday']}/${p['maxRequestsPerDay']} yêu cầu hôm nay',
              if (_s(p['pathPrefixes']).isNotEmpty) 'phạm vi ${_s(p['pathPrefixes']).join(', ')}',
            ].join(' · '),
            style: muted,
          ),
          trailing: p['status'] == 'pending' && canApprove ? TextButton(onPressed: _busy ? null : () => _approveHost(p), child: const Text('Duyệt')) : null,
        ),
      if (_isNew) ...[
        const SizedBox(height: 8),
        Row(
          children: [
            Expanded(
              child: TextField(
                controller: _newHost,
                decoration: const InputDecoration(labelText: 'Gửi duyệt miền mới (vd sieuthi.vn)'),
                keyboardType: TextInputType.url,
              ),
            ),
            const SizedBox(width: 8),
            OutlinedButton(onPressed: _busy ? null : _requestHost, child: const Text('Gửi duyệt')),
          ],
        ),
        if (!canApprove) Text('Bạn chưa có quyền duyệt miền — người có quyền "Đi chợ: duyệt miền website" sẽ duyệt.', style: muted),
      ],
      const SectionTitle('Mẫu cấu hình (tuỳ chọn)'),
      Wrap(
        spacing: 8,
        runSpacing: 8,
        children: [
          for (final t in _templates)
            ActionChip(
              label: Text('${t['name']}'),
              tooltip: '${t['description']}',
              onPressed: () => setState(() {
                final host = _host;
                _cfg = _deepCopy({...groceryBaseConfig(host), ..._m(t['config']), 'host': host});
                _ext['fields'] = _m(_ext['fields']);
                showToast(context, 'Đã chọn mẫu: ${t['name']}');
              }),
            ),
        ],
      ),
    ];
  }

  // ── Bước 2 ──
  List<Widget> _stepInspect(ColorScheme scheme, TextStyle muted) {
    final rep = _m(_inspect?['report']);
    final pages = _l(rep['pages']);
    return [
      Text('Dán 1–3 URL mẫu trên $_host (trang danh mục hoặc trang sản phẩm). Worker tải trang, phân tích HTML tĩnh và đề xuất vùng, trường.', style: muted),
      for (final (i, c) in _samples.indexed)
        TextField(
          controller: c,
          keyboardType: TextInputType.url,
          decoration: InputDecoration(labelText: 'URL mẫu ${i + 1}${i == 0 ? '' : ' (tuỳ chọn)'}'),
        ),
      const SizedBox(height: 12),
      FilledButton.tonalIcon(
        onPressed: _busy ? null : _runInspect,
        icon: const Icon(Icons.travel_explore_rounded),
        label: Text(_source == null ? 'Lưu nháp & khảo sát' : 'Khảo sát'),
      ),
      if (_inspect != null) ...[
        const SizedBox(height: 12),
        if (_inspect!['status'] != 'succeeded') Text('Khảo sát: ${_inspect!['status']} ${_inspect!['errorCode'] ?? ''}', style: TextStyle(color: scheme.error)),
        for (final s in _s(rep['suggestions'])) _Banner(icon: Icons.lightbulb_rounded, color: scheme.primary, text: s),
        for (final p in pages) _InspectPageView(page: p, onRegion: _applyRegion, onJsonLd: _applyJsonLd, onEmbedded: _applyEmbedded),
      ],
    ];
  }

  // ── Bước 3 ──
  List<Widget> _stepDiscovery(ColorScheme scheme, TextStyle muted) {
    final type = '${_disc['type']}';
    final pg = _m(_disc['pagination']);
    final links = [for (final p in _l(_m(_inspect?['report'])['pages'])) ..._l(p['links'])];
    final pages = [for (final p in _l(_m(_inspect?['report'])['pages'])) ..._l(p['pagination'])];
    final rep = _m(_discover?['report']);
    return [
      SegmentedButton<String>(
        segments: const [
          ButtonSegment(value: 'list', label: Text('URL cố định'), icon: Icon(Icons.list_rounded)),
          ButtonSegment(value: 'sitemap', label: Text('Sitemap'), icon: Icon(Icons.account_tree_rounded)),
          ButtonSegment(value: 'category', label: Text('Danh mục'), icon: Icon(Icons.category_rounded)),
        ],
        selected: {type},
        onSelectionChanged: (s) => setState(() => _disc['type'] = s.first),
      ),
      const SizedBox(height: 8),
      Text(switch (type) {
        'list' => 'Danh sách đường dẫn cố định (tối đa 200). Phù hợp khi chỉ theo dõi một số mặt hàng.',
        'sitemap' => 'Đọc sitemap XML (kể cả sitemap con, sâu tối đa 2 tầng). Không giới hạn 500 URL như schema 1.',
        _ => 'Mở trang danh mục, lấy liên kết sản phẩm (hoặc đọc thẳng thẻ sản phẩm), đi theo phân trang có giới hạn; dừng khi hết kết quả mới / gặp vòng lặp.',
      }, style: muted),
      _LinesField(
        label: type == 'sitemap' ? 'Đường dẫn sitemap' : 'Đường dẫn bắt đầu (mỗi dòng một đường dẫn)',
        value: _s(_disc['seeds']),
        error: _errors['discovery.seeds'] ?? _errors.entries.where((e) => e.key.startsWith('discovery.seeds[')).map((e) => e.value).firstOrNull,
        onChanged: (v) => _disc['seeds'] = v,
      ),
      if (type == 'category' && _ext['from'] != 'list') ...[
        _RuleField(
          label: 'Liên kết sản phẩm (selector@href)',
          value: _disc['productLink'] as String?,
          error: _errors['discovery.productLink'],
          options: [for (final l in links.where((l) => l['rule'] != null)) ('${l['rule']}', '${l['prefix']} · ${l['count']} liên kết')],
          onChanged: (v) => setState(() => _disc['productLink'] = v),
        ),
      ],
      if (type == 'category') ...[
        const SizedBox(height: 8),
        DropdownButtonFormField<String>(
          initialValue: '${pg['type'] ?? 'none'}',
          decoration: const InputDecoration(labelText: 'Phân trang'),
          items: const [
            DropdownMenuItem(value: 'none', child: Text('Không phân trang')),
            DropdownMenuItem(value: 'next-link', child: Text('Liên kết "trang sau"')),
            DropdownMenuItem(value: 'page-param', child: Text('Tham số số trang (?page=)')),
          ],
          onChanged: (v) => setState(
            () => _disc['pagination'] = {
              ...pg,
              'type': v,
              if (v == 'page-param') 'param': pg['param'] ?? 'page',
              'start': pg['start'] ?? 2,
              'max': pg['max'] ?? 20,
            },
          ),
        ),
        if (pg['type'] == 'next-link')
          _RuleField(
            label: 'Selector liên kết trang sau',
            value: pg['selector'] as String?,
            error: _errors['discovery.pagination.selector'],
            options: [for (final p in pages.where((p) => p['field'] == 'next-link')) ('${p['rule']}', _s(p['samples']).firstOrNull ?? '')],
            onChanged: (v) => setState(() => _disc['pagination'] = {...pg, 'selector': v}),
          ),
        if (pg['type'] == 'page-param')
          Row(
            children: [
              Expanded(
                child: _TextCell(
                  label: 'Tham số',
                  value: '${pg['param'] ?? 'page'}',
                  onChanged: (v) => _disc['pagination'] = {..._m(_disc['pagination']), 'param': v},
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: _IntCell(
                  label: 'Từ trang',
                  value: pg['start'] as int? ?? 2,
                  onChanged: (v) => _disc['pagination'] = {..._m(_disc['pagination']), 'start': v},
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: _IntCell(
                  label: 'Tới tối đa',
                  value: pg['max'] as int? ?? 20,
                  onChanged: (v) => _disc['pagination'] = {..._m(_disc['pagination']), 'max': v},
                ),
              ),
            ],
          ),
      ],
      if (type != 'list')
        _LinesField(
          label: 'Chỉ nhận đường dẫn bắt đầu bằng (tuỳ chọn)',
          value: _s(_disc['includePathPrefixes']),
          onChanged: (v) => _disc['includePathPrefixes'] = v,
        ),
      const SectionTitle('Phạm vi / chi nhánh'),
      Text(
        'Mỗi phạm vi có giá riêng. Tham số chi nhánh (vd store=123) được giữ khi tìm liên kết. Không xác minh chi nhánh → giá chỉ là giá web tham khảo.',
        style: muted,
      ),
      for (final (i, st) in _l(_cfg['stores']).indexed)
        _StoreTile(
          store: st,
          error: _errors.entries.where((e) => e.key.startsWith('stores[$i]')).map((e) => e.value).firstOrNull,
          onChanged: (v) => setState(() => (_cfg['stores'] as List)[i] = v),
          onDelete: _l(_cfg['stores']).length <= 1 ? null : () => setState(() => (_cfg['stores'] as List).removeAt(i)),
        ),
      TextButton.icon(
        onPressed: () => setState(
          () => (_cfg['stores'] as List).add({
            'code': 'cn-${_l(_cfg['stores']).length + 1}',
            'name': 'Chi nhánh ${_l(_cfg['stores']).length + 1}',
            'region': 'VN',
            'channel': 'online',
            'branchVerified': false,
            'query': <String, String>{},
          }),
        ),
        icon: const Icon(Icons.add_business_rounded),
        label: const Text('Thêm chi nhánh'),
      ),
      const SizedBox(height: 8),
      OutlinedButton.icon(onPressed: _busy ? null : _runDiscover, icon: const Icon(Icons.link_rounded), label: const Text('Xem thử tìm liên kết (≤ 5 trang)')),
      if (_discover != null) ...[
        const SizedBox(height: 8),
        Text(
          '${rep['uniqueTargets'] ?? 0} liên kết · ${rep['duplicates'] ?? 0} trùng · ${rep['pagesFetched'] ?? 0} trang đã đọc'
          '${rep['stopCode'] == null ? '' : ' · dừng: ${rep['stopCode']}'}',
          style: const TextStyle(fontWeight: FontWeight.w700),
        ),
        Text('${rep['note'] ?? ''}', style: muted),
        for (final u in _s(rep['samples']).take(10)) Text(u, style: muted, maxLines: 1, overflow: TextOverflow.ellipsis),
        for (final x in _l(rep['excluded']).take(10))
          Text(
            'Loại: ${x['url']} (${x['reason']})',
            style: TextStyle(fontSize: 12, color: scheme.error),
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
          ),
      ],
    ];
  }

  // ── Bước 4 ──
  List<Widget> _stepFields(ColorScheme scheme, TextStyle muted) {
    final type = '${_ext['type']}';
    final cands = <String, List<(String, String)>>{};
    for (final p in _l(_m(_inspect?['report'])['pages'])) {
      final groups = [for (final r in _l(p['regions'])) ..._l(r['fields']), for (final e in _l(p['embedded'])) ..._l(e['fields'])];
      for (final f in groups) {
        (cands['${f['field']}'] ??= []).add(('${f['rule']}', _s(f['samples']).take(2).join(' | ')));
      }
    }
    return [
      SwitchListTile(
        contentPadding: EdgeInsets.zero,
        title: const Text('Chỉ lấy danh mục (chưa thu giá)'),
        subtitle: Text('Website có tên / mã nhưng giá trống hoặc "Liên hệ": lưu danh mục, không sinh giá, không vào giỏ.', style: muted),
        value: _catalogOnly,
        onChanged: (v) => setState(() => _cfg['mode'] = v ? 'catalog-only' : 'catalog-and-prices'),
      ),
      Row(
        children: [
          Expanded(
            child: DropdownButtonFormField<String>(
              initialValue: '${_ext['from']}',
              decoration: const InputDecoration(labelText: 'Đọc từ'),
              items: const [
                DropdownMenuItem(value: 'detail', child: Text('Trang chi tiết')),
                DropdownMenuItem(value: 'list', child: Text('Trang danh sách')),
              ],
              onChanged: (v) => setState(() => _ext['from'] = v),
            ),
          ),
          const SizedBox(width: 8),
          Expanded(
            child: DropdownButtonFormField<String>(
              initialValue: type,
              decoration: const InputDecoration(labelText: 'Kỹ thuật'),
              items: const [
                DropdownMenuItem(value: 'jsonld', child: Text('JSON-LD')),
                DropdownMenuItem(value: 'css', child: Text('Vùng HTML (CSS)')),
                DropdownMenuItem(value: 'embedded-json', child: Text('JSON nhúng')),
              ],
              onChanged: (v) => setState(() => _ext['type'] = v),
            ),
          ),
        ],
      ),
      if (type == 'jsonld')
        Padding(
          padding: const EdgeInsets.only(top: 8),
          child: Text(
            'JSON-LD đọc sẵn tên, SKU, giá, tồn kho, hạn giá từ Product/Offer. Có thể bổ sung trường còn thiếu (vd quy cách) bằng CSS.',
            style: muted,
          ),
        ),
      if (type == 'css' || type == 'embedded-json')
        SwitchListTile(
          contentPadding: EdgeInsets.zero,
          title: const Text('Chế độ nâng cao'),
          subtitle: Text('Sửa trực tiếp selector CSS / đường dẫn JSON', style: muted),
          value: _advanced,
          onChanged: (v) => setState(() => _advanced = v),
        ),
      if (type == 'css' && (_advanced || _ext['item'] != null))
        _RuleField(
          label: 'Vùng mỗi mặt hàng',
          value: _ext['item'] as String?,
          error: _errors['extract.item'],
          onChanged: (v) => setState(() => _ext['item'] = v),
        ),
      if (type == 'embedded-json' && _advanced) ...[
        _RuleField(
          label: 'Thẻ script',
          value: _ext['script'] as String?,
          error: _errors['extract.script'],
          onChanged: (v) => setState(() => _ext['script'] = v),
        ),
        _RuleField(label: 'Gốc JSON', value: _ext['root'] as String?, error: _errors['extract.root'], onChanged: (v) => setState(() => _ext['root'] = v)),
      ],
      const SectionTitle('Trường'),
      for (final f in _fieldLabels.keys)
        if (type != 'jsonld' || _fields.containsKey(f) || f == 'pack' || f == 'unit')
          _FieldRow(
            label: _fieldLabels[f]!,
            required: f == 'name' || (f == 'price' && !_catalogOnly),
            rule: _fields[f] as String?,
            advanced: _advanced || type == 'jsonld',
            error: _errors['extract.fields.$f'],
            candidates: cands[f] ?? const [],
            allCandidates: [for (final e in cands.entries) ...e.value],
            onChanged: (v) => setState(() => v == null || v.isEmpty ? _fields.remove(f) : _fields[f] = v),
          ),
      if (_fields.containsKey('stock')) ...[
        _TextCell(label: 'Chữ nhận biết còn hàng', value: '${_ext['inStockText'] ?? ''}', onChanged: (v) => _ext['inStockText'] = v.isEmpty ? null : v),
        _TextCell(label: 'Chữ nhận biết hết hàng', value: '${_ext['outOfStockText'] ?? ''}', onChanged: (v) => _ext['outOfStockText'] = v.isEmpty ? null : v),
      ],
      const SizedBox(height: 8),
      DropdownButtonFormField<String>(
        initialValue: '${_m(_cfg['normalize'])['skuFallback'] ?? 'none'}',
        decoration: const InputDecoration(labelText: 'Không có SKU'),
        items: const [
          DropdownMenuItem(value: 'none', child: Text('Bỏ mặt hàng (báo lỗi)')),
          DropdownMenuItem(value: 'url', child: Text('Dùng mã băm của URL chi tiết')),
        ],
        onChanged: (v) => setState(() => _cfg['normalize'] = {..._m(_cfg['normalize']), 'skuFallback': v}),
      ),
      Text('Chuẩn hoá có sẵn: tiền VND, kg→g, l→ml, gói / hộp / lốc. Không dùng biểu thức hay mã do người dùng nhập.', style: muted),
    ];
  }

  // ── Bước 5 ──
  List<Widget> _stepPreview(ColorScheme scheme, TextStyle muted) {
    final rep = _m(_preview?['report']);
    final passed = rep['passed'] == true;
    return [
      Text(
        'Chạy thử lấy tối đa 10 mặt hàng rải từ nhiều trang trong phạm vi đầu tiên. Chỉ lưu báo cáo tạm — không ghi danh mục, giá hay lịch sử.',
        style: muted,
      ),
      const SizedBox(height: 8),
      FilledButton.tonalIcon(
        onPressed: _busy ? null : _runPreview,
        icon: const Icon(Icons.science_rounded),
        label: Text(_dirty || _latestStatus == 'draft' || _latestStatus == 'failed' ? 'Lưu phiên bản & chạy thử' : 'Chạy thử lại'),
      ),
      if (_latestVersion != null) Text('Phiên bản v$_latestVersion · ${_latestStatus ?? ''}${_dirty ? ' · có thay đổi chưa lưu' : ''}', style: muted),
      if (_preview != null) ...[
        const SizedBox(height: 12),
        _Banner(
          icon: passed ? Icons.check_circle_rounded : Icons.cancel_rounded,
          color: passed ? AppColors.income : scheme.error,
          text: rep.isEmpty
              ? 'Lượt ${_preview!['status']} ${_preview!['errorCode'] ?? ''}'
              : '${passed ? 'ĐẠT' : 'KHÔNG ĐẠT'} · ${rep['validItems']} mặt hàng đọc được · ${rep['validPrices']} có giá · tỷ lệ ${((rep['validRatio'] as num? ?? 0) * 100).round()}%'
                    ' · ${rep['catalogOnly']} chỉ danh mục · ${rep['itemErrors']} lỗi${rep['stopCode'] == null ? '' : ' · ${rep['stopCode']}'}',
        ),
        if (rep['note'] != null) Text('${rep['note']}', style: muted),
        for (final it in _l(rep['items'])) _PreviewItemTile(item: it),
        for (final d in _l(rep['differences']))
          Text(
            'Khác bản đang chạy: ${d['name']} ${d['activePrice'] == null ? '—' : vnd(d['activePrice'] as num)} → ${d['previewPrice'] == null ? 'không có giá' : vnd(d['previewPrice'] as num)}',
            style: TextStyle(fontSize: 12.5, color: AppColors.warning),
          ),
      ],
    ];
  }

  // ── Bước 6 ──
  List<Widget> _stepActivate(ColorScheme scheme, TextStyle muted) {
    final sched = _m(_cfg['schedule']);
    final limits = _m(_cfg['limits']);
    final quality = _m(_cfg['quality']);
    final session = ref.read(sessionProvider);
    final active = _source?['activeConfigVersion'] == _latestVersion && _latestStatus == 'active';
    final est = _m(_source?['estimate']);
    return [
      Text('Giờ Việt Nam. Đổi lịch / giới hạn tạo phiên bản mới → cần chạy thử lại trước khi kích hoạt.', style: muted),
      Row(
        children: [
          Expanded(
            child: _TextCell(label: 'Cập nhật giá lúc', value: '${sched['refreshAt'] ?? '05:30'}', onChanged: (v) => setState(() => sched['refreshAt'] = v)),
          ),
          const SizedBox(width: 8),
          Expanded(
            child: _IntCell(
              label: 'Số lượt / ngày',
              value: sched['refreshRunsPerDay'] as int? ?? 1,
              onChanged: (v) => setState(() => sched['refreshRunsPerDay'] = v),
            ),
          ),
        ],
      ),
      Row(
        children: [
          Expanded(
            child: _TextCell(label: 'Tìm URL mới lúc', value: '${sched['discoverAt'] ?? '02:00'}', onChanged: (v) => setState(() => sched['discoverAt'] = v)),
          ),
          const SizedBox(width: 8),
          Expanded(
            child: _IntCell(
              label: 'Mỗi (ngày)',
              value: sched['discoverEveryDays'] as int? ?? 1,
              onChanged: (v) => setState(() => sched['discoverEveryDays'] = v),
            ),
          ),
        ],
      ),
      Row(
        children: [
          Expanded(
            child: _IntCell(
              label: 'Trang / lượt',
              value: limits['maxDetailPagesPerRun'] as int? ?? 200,
              onChanged: (v) => setState(() => limits['maxDetailPagesPerRun'] = v),
            ),
          ),
          const SizedBox(width: 8),
          Expanded(
            child: _IntCell(
              label: 'Giãn cách (giây ≥ 5)',
              value: limits['minDelaySeconds'] as int? ?? 5,
              onChanged: (v) => setState(() => limits['minDelaySeconds'] = v),
            ),
          ),
        ],
      ),
      Row(
        children: [
          Expanded(
            child: _IntCell(
              label: 'Yêu cầu / ngày',
              value: limits['maxRequestsPerDay'] as int? ?? 600,
              onChanged: (v) => setState(() => limits['maxRequestsPerDay'] = v),
            ),
          ),
          const SizedBox(width: 8),
          Expanded(
            child: _IntCell(
              label: 'Giá hết hạn sau (giờ)',
              value: quality['maxPriceAgeHours'] as int? ?? 36,
              onChanged: (v) => setState(() => quality['maxPriceAgeHours'] = v),
            ),
          ),
        ],
      ),
      if (est.isNotEmpty)
        Padding(
          padding: const EdgeInsets.only(top: 8),
          child: Text(
            'Ước tính: ${est['targets']} mục tiêu · ${est['perRun']}/lượt × ${est['runsPerDay']} lượt/ngày → làm mới hết trong ${(est['daysToRefreshAll'] as num? ?? 0).toStringAsFixed(1)} ngày'
            ' · ${(est['hoursOfFetchingPerDay'] as num? ?? 0).toStringAsFixed(1)} giờ tải/ngày',
            style: muted,
          ),
        ),
      for (final w in _s(_source?['warnings'])) _Banner(icon: Icons.warning_amber_rounded, color: AppColors.warning, text: w),
      const SizedBox(height: 12),
      if (_dirty)
        FilledButton.tonalIcon(
          onPressed: _busy
              ? null
              : () async {
                  await _runPreview();
                  if (mounted) setState(() {});
                },
          icon: const Icon(Icons.science_rounded),
          label: const Text('Lưu lịch & chạy thử lại'),
        )
      else if (!active) ...[
        if (!_catalogOnly)
          CheckboxListTile(
            contentPadding: EdgeInsets.zero,
            value: _confirmPrices,
            onChanged: (v) => setState(() => _confirmPrices = v ?? false),
            title: const Text('Tôi đã đối chiếu giá mẫu trong báo cáo chạy thử với website'),
          ),
        FilledButton.icon(
          onPressed: _busy || _latestStatus != 'passed' || (!_catalogOnly && !_confirmPrices) || !session.can(Perm.qtDiChoCongBo) ? null : _activate,
          icon: const Icon(Icons.rocket_launch_rounded),
          label: Text(session.can(Perm.qtDiChoCongBo) ? 'Kích hoạt v${_latestVersion ?? ''}' : 'Cần quyền công bố để kích hoạt'),
        ),
      ] else
        _Banner(icon: Icons.check_circle_rounded, color: AppColors.income, text: 'v$_latestVersion đang chạy'),
      if (_source?['activeConfigVersion'] != null)
        SwitchListTile(
          contentPadding: EdgeInsets.zero,
          title: const Text('Bật thu thập theo lịch'),
          subtitle: Text(session.can(Perm.qtDiChoVanHanh) ? 'Hiển thị cho người dùng bật riêng ở trang nguồn' : 'Cần quyền vận hành', style: muted),
          value: _source?['collectEnabled'] == true,
          onChanged: _busy || !session.can(Perm.qtDiChoVanHanh) ? null : _setCollect,
        ),
    ];
  }
}

String groceryHostStatusLabel(Map<String, dynamic> p) => p['blockedByServer'] == true
    ? 'Bị máy chủ cấm'
    : switch (p['status']) {
        'approved' => 'Đã duyệt',
        'pending' => 'Chờ duyệt',
        'revoked' => 'Đã thu hồi',
        _ => '${p['status']}',
      };

/// Hộp thoại duyệt miền: bắt buộc ghi căn cứ; phạm vi đường dẫn, giãn cách, ngân sách ngày.
Future<bool> groceryApproveHostDialog(BuildContext context, GroceryAdminApi api, Map<String, dynamic> p) async {
  final basis = TextEditingController(text: p['basis'] as String? ?? '');
  final prefixes = TextEditingController(text: _s(p['pathPrefixes']).join('\n'));
  final delay = TextEditingController(text: '${p['minDelaySeconds'] ?? 5}');
  final perDay = TextEditingController(text: '${p['maxRequestsPerDay'] ?? 1000}');
  final terms = TextEditingController(text: p['termsUrl'] as String? ?? '');
  var ok = false;
  await showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    showDragHandle: true,
    builder: (c) {
      String? err;
      return StatefulBuilder(
        builder: (c, set) => FormSheetBody(
          action: FilledButton(
            onPressed: () async {
              try {
                await api.approveHost(p['id'] as String, {
                  'host': p['host'],
                  'basis': basis.text.trim(),
                  'pathPrefixes': prefixes.text.split('\n').map((x) => x.trim()).where((x) => x.isNotEmpty).toList(),
                  'minDelaySeconds': int.tryParse(delay.text),
                  'maxRequestsPerDay': int.tryParse(perDay.text),
                  'termsUrl': terms.text.trim(),
                });
                ok = true;
                if (c.mounted) Navigator.pop(c);
              } on ApiException catch (e) {
                set(() => err = e.fieldErrors.values.firstOrNull ?? e.message);
              }
            },
            child: const Text('Duyệt miền'),
          ),
          children: [
            Text('Duyệt ${p['host']}', style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w800)),
            TextField(
              controller: basis,
              maxLines: 3,
              decoration: const InputDecoration(labelText: 'Căn cứ (robots, điều khoản, mục đích cá nhân) *'),
            ),
            TextField(
              controller: terms,
              decoration: const InputDecoration(labelText: 'URL điều khoản (https, tuỳ chọn)'),
            ),
            TextField(
              controller: prefixes,
              maxLines: 3,
              decoration: const InputDecoration(labelText: 'Chỉ cho phép đường dẫn bắt đầu bằng (mỗi dòng một, tuỳ chọn)'),
            ),
            TextField(
              controller: delay,
              keyboardType: TextInputType.number,
              decoration: const InputDecoration(labelText: 'Giãn cách tối thiểu (giây, ≥ 5)'),
            ),
            TextField(
              controller: perDay,
              keyboardType: TextInputType.number,
              decoration: const InputDecoration(labelText: 'Ngân sách yêu cầu / ngày (mọi worker, kể cả chạy thử)'),
            ),
            if (err != null) Text(err!, style: TextStyle(color: Theme.of(c).colorScheme.error)),
          ],
        ),
      );
    },
  );
  for (final t in [basis, prefixes, delay, perDay, terms]) {
    t.dispose();
  }
  return ok;
}

// ───────────────────────────── widget phụ ─────────────────────────────

class _StepHeader extends StatelessWidget {
  const _StepHeader({required this.step, required this.onTap});
  final int step;
  final void Function(int) onTap;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return SizedBox(
      height: 56,
      child: ListView.separated(
        scrollDirection: Axis.horizontal,
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
        itemCount: _steps.length,
        separatorBuilder: (_, _) => const SizedBox(width: 6),
        itemBuilder: (c, i) {
          final on = i == step;
          final done = i < step;
          return GestureDetector(
            onTap: () => onTap(i),
            child: AnimatedContainer(
              duration: const Duration(milliseconds: 220),
              curve: Curves.easeOutCubic,
              padding: const EdgeInsets.symmetric(horizontal: 12),
              alignment: Alignment.center,
              decoration: BoxDecoration(
                color: on ? scheme.primary : (done ? scheme.primary.withValues(alpha: .14) : scheme.surfaceContainerHighest),
                borderRadius: BorderRadius.circular(99),
              ),
              child: Text(
                '${i + 1}. ${_steps[i]}',
                style: TextStyle(fontWeight: FontWeight.w700, fontSize: 12.5, color: on ? scheme.onPrimary : (done ? scheme.primary : scheme.onSurfaceVariant)),
              ),
            ),
          );
        },
      ),
    );
  }
}

class _Banner extends StatelessWidget {
  const _Banner({required this.icon, required this.color, required this.text, this.action});
  final IconData icon;
  final Color color;
  final String text;
  final Widget? action;

  @override
  Widget build(BuildContext context) => Container(
    margin: const EdgeInsets.fromLTRB(0, 6, 0, 0),
    padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
    decoration: BoxDecoration(color: color.withValues(alpha: .1), borderRadius: BorderRadius.circular(12)),
    child: Row(
      children: [
        Icon(icon, color: color, size: 20),
        const SizedBox(width: 8),
        Expanded(child: Text(text, style: const TextStyle(fontSize: 13))),
        ?action,
      ],
    ),
  );
}

/// Kết quả khảo sát một trang: kỹ thuật, vùng lặp + trường gợi ý (giá trị mẫu), JSON-LD, JSON nhúng, cây đã làm sạch (chỉ chữ).
class _InspectPageView extends StatelessWidget {
  const _InspectPageView({required this.page, required this.onRegion, required this.onJsonLd, required this.onEmbedded});
  final Map<String, dynamic> page;
  final void Function(Map<String, dynamic>, {required bool list}) onRegion;
  final VoidCallback onJsonLd;
  final void Function(Map<String, dynamic>) onEmbedded;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final muted = TextStyle(fontSize: 12, color: scheme.onSurfaceVariant);
    Widget fields(List<Map<String, dynamic>> fs) => Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        for (final f in fs)
          Text(
            '${_fieldLabels[f['field']] ?? f['field']}: ${_s(f['samples']).take(2).join(' | ')}${f['normalized'] == null ? '' : ' → ${f['normalized']}'}',
            style: muted,
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
          ),
      ],
    );
    return Card(
      margin: const EdgeInsets.only(top: 10),
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              '${page['url']}',
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(fontWeight: FontWeight.w700),
            ),
            Text(
              'HTTP ${page['httpStatus']}${page['errorCode'] == null ? '' : ' · ${page['errorCode']}'} · ${_s(page['techniques']).join(', ')}',
              style: muted,
            ),
            for (final n in _s(page['notes'])) Text(n, style: TextStyle(fontSize: 12, color: AppColors.warning)),
            if (_l(page['jsonLd']).isNotEmpty) ...[
              const Divider(),
              Row(
                children: [
                  const Expanded(
                    child: Text('JSON-LD Product/Offer', style: TextStyle(fontWeight: FontWeight.w600)),
                  ),
                  TextButton(onPressed: onJsonLd, child: const Text('Dùng')),
                ],
              ),
              fields(_l(page['jsonLd'])),
            ],
            for (final e in _l(page['embedded'])) ...[
              const Divider(),
              Row(
                children: [
                  Expanded(
                    child: Text('JSON nhúng ${e['root']} (${e['count']})', style: const TextStyle(fontWeight: FontWeight.w600)),
                  ),
                  TextButton(onPressed: () => onEmbedded(e), child: const Text('Dùng')),
                ],
              ),
              fields(_l(e['fields'])),
            ],
            for (final r in _l(page['regions'])) ...[
              const Divider(),
              Row(
                children: [
                  Expanded(
                    child: Text(
                      (r['item'] as String? ?? '').isEmpty ? 'Cả trang (1 mặt hàng)' : 'Vùng ${r['item']} × ${r['count']}',
                      style: const TextStyle(fontWeight: FontWeight.w600),
                    ),
                  ),
                  TextButton(
                    onPressed: () => onRegion(r, list: (r['count'] as int? ?? 1) > 1),
                    child: const Text('Dùng'),
                  ),
                ],
              ),
              fields(_l(r['fields'])),
            ],
            if (page['tree'] != null)
              ExpansionTile(
                tilePadding: EdgeInsets.zero,
                title: Text('Cây nội dung đã làm sạch', style: muted),
                children: [_TreeView(node: _m(page['tree']))],
              ),
          ],
        ),
      ),
    );
  }
}

class _TreeView extends StatelessWidget {
  const _TreeView({required this.node, this.depth = 0});
  final Map<String, dynamic> node;
  final int depth;

  @override
  Widget build(BuildContext context) {
    final muted = TextStyle(fontSize: 11.5, color: Theme.of(context).colorScheme.onSurfaceVariant, fontFamily: 'monospace');
    return Padding(
      padding: EdgeInsets.only(left: depth == 0 ? 0 : 10),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text('${node['rule'] ?? node['tag']}${node['text'] == null ? '' : ': ${node['text']}'}', style: muted, maxLines: 2, overflow: TextOverflow.ellipsis),
          if (depth < 6)
            for (final c in _l(node['children'])) _TreeView(node: c, depth: depth + 1),
        ],
      ),
    );
  }
}

class _FieldRow extends StatelessWidget {
  const _FieldRow({
    required this.label,
    required this.required,
    required this.rule,
    required this.advanced,
    required this.candidates,
    required this.allCandidates,
    required this.onChanged,
    this.error,
  });
  final String label;
  final bool required;
  final String? rule;
  final bool advanced;
  final String? error;
  final List<(String, String)> candidates;
  final List<(String, String)> allCandidates;
  final void Function(String?) onChanged;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final options = {
      for (final c in [...candidates, ...allCandidates]) c.$1: c.$2,
    };
    return Padding(
      padding: const EdgeInsets.only(bottom: 6),
      child: advanced
          ? _RuleField(
              label: '$label${required ? ' *' : ''}',
              value: rule,
              error: error,
              options: [for (final e in options.entries) (e.key, e.value)],
              onChanged: onChanged,
            )
          : InputDecorator(
              decoration: InputDecoration(labelText: '$label${required ? ' *' : ''}', errorText: error, isDense: true),
              child: DropdownButtonHideUnderline(
                child: DropdownButton<String?>(
                  isExpanded: true,
                  isDense: true,
                  value: rule == null || options.containsKey(rule) ? rule : null,
                  hint: Text(rule ?? 'Chọn giá trị mẫu', style: TextStyle(color: scheme.onSurfaceVariant)),
                  items: [
                    const DropdownMenuItem<String?>(value: null, child: Text('— Không dùng —')),
                    for (final e in options.entries)
                      DropdownMenuItem<String?>(
                        value: e.key,
                        child: Text('${e.value}  ·  ${e.key}', maxLines: 1, overflow: TextOverflow.ellipsis),
                      ),
                  ],
                  onChanged: onChanged,
                ),
              ),
            ),
    );
  }
}

class _RuleField extends StatefulWidget {
  const _RuleField({required this.label, required this.value, required this.onChanged, this.error, this.options = const []});
  final String label;
  final String? value;
  final String? error;
  final List<(String, String)> options;
  final void Function(String?) onChanged;

  @override
  State<_RuleField> createState() => _RuleFieldState();
}

class _RuleFieldState extends State<_RuleField> {
  late final _c = TextEditingController(text: widget.value ?? '');

  @override
  void didUpdateWidget(covariant _RuleField old) {
    super.didUpdateWidget(old);
    if (widget.value != old.value && (widget.value ?? '') != _c.text) _c.text = widget.value ?? '';
  }

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => TextField(
    controller: _c,
    style: const TextStyle(fontFamily: 'monospace', fontSize: 13),
    onChanged: (v) => widget.onChanged(v.trim().isEmpty ? null : v.trim()),
    decoration: InputDecoration(
      labelText: widget.label,
      errorText: widget.error,
      suffixIcon: widget.options.isEmpty
          ? null
          : PopupMenuButton<String>(
              icon: const Icon(Icons.auto_awesome_rounded),
              tooltip: 'Gợi ý từ khảo sát',
              onSelected: (v) {
                _c.text = v;
                widget.onChanged(v);
              },
              itemBuilder: (_) => [
                for (final o in widget.options)
                  PopupMenuItem(
                    value: o.$1,
                    child: Text('${o.$1}\n${o.$2}', maxLines: 2, overflow: TextOverflow.ellipsis),
                  ),
              ],
            ),
    ),
  );
}

class _LinesField extends StatefulWidget {
  const _LinesField({required this.label, required this.value, required this.onChanged, this.error});
  final String label;
  final List<String> value;
  final String? error;
  final void Function(List<String>) onChanged;

  @override
  State<_LinesField> createState() => _LinesFieldState();
}

class _LinesFieldState extends State<_LinesField> {
  late final _c = TextEditingController(text: widget.value.join('\n'));

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => TextField(
    controller: _c,
    minLines: 1,
    maxLines: 6,
    style: const TextStyle(fontFamily: 'monospace', fontSize: 13),
    onChanged: (v) => widget.onChanged(v.split('\n').map((x) => x.trim()).where((x) => x.isNotEmpty).toList()),
    decoration: InputDecoration(labelText: widget.label, errorText: widget.error),
  );
}

class _TextCell extends StatefulWidget {
  const _TextCell({required this.label, required this.value, required this.onChanged});
  final String label;
  final String value;
  final void Function(String) onChanged;

  @override
  State<_TextCell> createState() => _TextCellState();
}

class _TextCellState extends State<_TextCell> {
  late final _c = TextEditingController(text: widget.value);

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => TextField(
    controller: _c,
    onChanged: (v) => widget.onChanged(v.trim()),
    decoration: InputDecoration(labelText: widget.label),
  );
}

class _IntCell extends StatelessWidget {
  const _IntCell({required this.label, required this.value, required this.onChanged});
  final String label;
  final int value;
  final void Function(int) onChanged;

  @override
  Widget build(BuildContext context) => _TextCell(
    label: label,
    value: '$value',
    onChanged: (v) {
      final n = int.tryParse(v);
      if (n != null) onChanged(n);
    },
  );
}

class _StoreTile extends StatelessWidget {
  const _StoreTile({required this.store, required this.onChanged, this.onDelete, this.error});
  final Map<String, dynamic> store;
  final void Function(Map<String, dynamic>) onChanged;
  final VoidCallback? onDelete;
  final String? error;

  @override
  Widget build(BuildContext context) {
    final q = _m(store['query']);
    final scheme = Theme.of(context).colorScheme;
    return Card(
      margin: const EdgeInsets.only(top: 8),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(12, 4, 4, 8),
        child: Column(
          children: [
            Row(
              children: [
                Expanded(
                  child: _TextCell(label: 'Mã phạm vi', value: '${store['code']}', onChanged: (v) => onChanged({...store, 'code': v})),
                ),
                const SizedBox(width: 8),
                Expanded(
                  flex: 2,
                  child: _TextCell(label: 'Tên', value: '${store['name']}', onChanged: (v) => onChanged({...store, 'name': v})),
                ),
                if (onDelete != null) IconButton(onPressed: onDelete, icon: const Icon(Icons.delete_outline_rounded)),
              ],
            ),
            Row(
              children: [
                Expanded(
                  child: _TextCell(
                    label: 'Tham số chi nhánh (tên=giá trị)',
                    value: q.entries.map((e) => '${e.key}=${e.value}').join('&'),
                    onChanged: (v) => onChanged({
                      ...store,
                      'query': {for (final p in v.split('&').where((p) => p.contains('='))) p.split('=').first.trim(): p.split('=').skip(1).join('=').trim()},
                    }),
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: _TextCell(label: 'Khu vực', value: '${store['region'] ?? 'VN'}', onChanged: (v) => onChanged({...store, 'region': v})),
                ),
              ],
            ),
            CheckboxListTile(
              contentPadding: EdgeInsets.zero,
              dense: true,
              value: store['branchVerified'] == true,
              onChanged: (v) => onChanged({...store, 'branchVerified': v ?? false}),
              title: const Text('Đã xác minh giá đúng chi nhánh này'),
            ),
            if (error != null) Text(error!, style: TextStyle(color: scheme.error, fontSize: 12)),
          ],
        ),
      ),
    );
  }
}

class _PreviewItemTile extends StatelessWidget {
  const _PreviewItemTile({required this.item});
  final Map<String, dynamic> item;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final st = item['status'];
    final raw = _m(item['raw']);
    final color = st == 'ok'
        ? AppColors.income
        : st == 'catalog'
        ? AppColors.warning
        : scheme.error;
    return ListTile(
      dense: true,
      contentPadding: EdgeInsets.zero,
      leading: Icon(
        st == 'ok'
            ? Icons.check_circle_rounded
            : st == 'catalog'
            ? Icons.inventory_2_rounded
            : Icons.cancel_rounded,
        color: color,
      ),
      title: Text('${item['name'] ?? item['url'] ?? ''}', maxLines: 2, overflow: TextOverflow.ellipsis),
      subtitle: Text(
        [
          if (item['sku'] != null) 'SKU ${item['sku']}',
          if (raw['price'] != null) 'giá gốc "${raw['price']}"',
          item['priceVnd'] == null ? 'không có giá${item['priceIssue'] == null ? '' : ' (${item['priceIssue']})'}' : '→ ${vnd(item['priceVnd'] as num)}',
          if (item['listPriceVnd'] != null) 'niêm yết ${vnd(item['listPriceVnd'] as num)}',
          if (item['packQuantity'] != null) 'quy cách ${GroceryUnits.amount((item['packQuantity'] as num).toDouble(), item['packUnit'] as String? ?? '')}',
          if (item['availability'] != null) '${item['availability']}',
          if (item['conditions'] != null) 'điều kiện: ${item['conditions']}',
          '${item['storeCode']}',
          if (item['reason'] != null) '${item['reason']}',
        ].join(' · '),
      ),
    );
  }
}
