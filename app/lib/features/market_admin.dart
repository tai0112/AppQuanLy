// Quản trị: nhập bảng giá vàng / xăng dầu theo công bố chính thức (nguồn chưa có API được phép tích hợp).
// Danh mục sản phẩm, vùng, đơn vị, loại giá do MÁY CHỦ cấu hình — màn này chỉ nhập giá, không sửa cấu hình.
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../core/format.dart';
import '../core/motion.dart';
import '../core/ui.dart';
import '../data/api.dart';
import '../data/market.dart';
import '../data/session.dart';
import '../providers.dart';
import 'common.dart';
import 'market.dart';

class _Product {
  _Product(Map<String, dynamic> j)
    : source = j['source'] as String,
      code = j['code'] as String,
      name = j['name'] as String? ?? '',
      region = j['region'] as String?,
      unit = j['unit'] as String? ?? '',
      sides = [for (final s in (j['sides'] as List? ?? const [])) s as String],
      active = j['active'] != false,
      last = {
        for (final e in ((j['last'] as Map?) ?? const {}).entries)
          e.key as String: (value: (e.value['value'] as num).toDouble(), at: DateTime.tryParse(e.value['at'] as String? ?? '')?.toLocal()),
      };
  final String source, code, name, unit;
  final String? region;
  final List<String> sides;
  final bool active;
  final Map<String, ({double value, DateTime? at})> last;
  String key(String side) => '$code|${region ?? ''}|$side';
}

class MarketAdminPage extends ConsumerStatefulWidget {
  const MarketAdminPage({super.key});

  @override
  ConsumerState<MarketAdminPage> createState() => _MarketAdminPageState();
}

class _MarketAdminPageState extends ConsumerState<MarketAdminPage> {
  String _kind = MarketKinds.gold;
  String? _source;
  bool _loading = false;
  bool _saving = false;
  String? _error;
  bool _enabled = true;
  double _maxDev = 15;
  List<({String key, String name, String? url})> _sources = [];
  List<_Product> _products = [];
  final Map<String, TextEditingController> _ctl = {};
  DateTime _publishedAt = DateTime.now();
  DateTime? _effectiveAt;
  int _gen = 0;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => _load());
  }

  @override
  void dispose() {
    for (final c in _ctl.values) {
      c.dispose();
    }
    super.dispose();
  }

  Future<void> _load() async {
    final gen = ++_gen;
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final j = await services.api.get<Map<String, dynamic>>('/market/admin/entry', query: {'kind': _kind});
      if (!mounted || gen != _gen) return;
      for (final c in _ctl.values) {
        c.dispose();
      }
      _ctl.clear();
      setState(() {
        _enabled = j['enabled'] == true;
        _maxDev = (j['maxDeviationPct'] as num?)?.toDouble() ?? 15;
        _sources = [
          for (final s in (j['sources'] as List? ?? const []))
            (key: s['key'] as String, name: s['name'] as String? ?? s['key'] as String, url: s['url'] as String?),
        ];
        _products = [for (final p in (j['products'] as List? ?? const [])) _Product(Map<String, dynamic>.from(p as Map))];
        if (!_sources.any((s) => s.key == _source)) _source = _sources.firstOrNull?.key;
        _publishedAt = DateTime.now();
        _effectiveAt = null;
        _loading = false;
      });
    } on ApiException catch (e) {
      if (!mounted || gen != _gen) return;
      setState(() {
        _error = e.message;
        _loading = false;
      });
    }
  }

  TextEditingController _c(_Product p, String side) => _ctl.putIfAbsent(p.key(side), TextEditingController.new);

  List<_Product> get _shown => _products.where((p) => p.source == _source).toList();

  /// Chép giá lần trước vào các ô còn trống (để chỉ sửa dòng đổi).
  void _copyLast() {
    setState(() {
      for (final p in _shown.where((p) => p.active)) {
        for (final s in p.sides) {
          final c = _c(p, s);
          final l = p.last[s];
          if (c.text.isEmpty && l != null) c.text = amountText(l.value);
        }
      }
    });
  }

  Future<void> _submit({bool confirmDeviation = false}) async {
    final items = <Map<String, dynamic>>[];
    for (final p in _shown.where((p) => p.active)) {
      for (final s in p.sides) {
        final t = _c(p, s).text.trim();
        if (t.isEmpty) continue;
        final v = parseAmount(t);
        if (v <= 0) return showToast(context, '${p.name}: giá phải lớn hơn 0', error: true);
        items.add({'code': p.code, 'region': p.region, 'side': s, 'value': v});
      }
    }
    if (items.isEmpty) return showToast(context, 'Chưa nhập giá nào', error: true);
    setState(() => _saving = true);
    try {
      final r = await services.api.post<Map<String, dynamic>>('/market/admin/quotes', {
        'kind': _kind,
        'source': _source,
        'publishedAt': _publishedAt.toUtc().toIso8601String(),
        'effectiveAt': _effectiveAt?.toUtc().toIso8601String(),
        'items': items,
        'confirmDeviation': confirmDeviation,
      });
      if (!mounted) return;
      setState(() => _saving = false);
      if (r['saved'] != true) {
        final devs = (r['deviations'] as List? ?? const []).cast<Map>();
        final lines = [
          for (final d in devs)
            '${_products.where((p) => p.code == d['code'] && p.region == d['region']).firstOrNull?.name ?? d['code']}'
                '${d['region'] == null ? '' : ' (${d['region']})'}: ${amountText(d['previous'] as num)} → ${amountText(d['value'] as num)} '
                '(${(d['pct'] as num) > 0 ? '+' : ''}${d['pct']}%)',
        ];
        final ok = await confirm(
          context,
          'Giá lệch nhiều so với lần trước',
          message: 'Lệch quá ${_maxDev.toStringAsFixed(0)}% — kiểm tra lại có gõ nhầm số không:\n\n${lines.join('\n')}',
          ok: 'Vẫn lưu',
          danger: true,
        );
        if (ok && mounted) await _submit(confirmDeviation: true);
        return;
      }
      Haptic.mediumImpact();
      showToast(context, 'Đã lưu: ${r['inserted']} giá mới${(r['unchanged'] as num? ?? 0) > 0 ? ', ${r['unchanged']} giá không đổi' : ''}');
      ref.read(marketProvider).refresh(force: true);
      await _load();
    } on ApiException catch (e) {
      if (!mounted) return;
      setState(() => _saving = false);
      showToast(context, e.message, error: true);
    }
  }

  @override
  Widget build(BuildContext context) {
    final session = ref.watch(sessionProvider);
    if (!session.can(Perm.qtGiaThiTruong)) {
      return Scaffold(
        appBar: AppBar(title: const Text('Nhập giá vàng, xăng dầu')),
        body: const EmptyState(icon: Icons.lock_rounded, title: 'Bạn không có quyền nhập giá thị trường'),
      );
    }
    final scheme = Theme.of(context).colorScheme;
    final src = _sources.where((s) => s.key == _source).firstOrNull;
    final shown = _shown;
    final muted = TextStyle(fontSize: 12, color: scheme.onSurfaceVariant);

    Widget body;
    if (_loading && _products.isEmpty) {
      body = const Center(child: CircularProgressIndicator());
    } else if (_error != null) {
      body = EmptyState(
        icon: Icons.error_outline_rounded,
        title: 'Không tải được danh mục',
        subtitle: _error,
        action: OutlinedButton(onPressed: _load, child: const Text('Thử lại')),
      );
    } else if (!_enabled || _sources.isEmpty) {
      body = EmptyState(
        icon: Icons.settings_suggest_rounded,
        title: 'Nhóm ${MarketKinds.labels[_kind]} chưa bật',
        subtitle: 'Bật nhóm và khai báo danh mục sản phẩm trong cấu hình máy chủ (MarketPrices).',
      );
    } else {
      body = ListView(
        padding: const EdgeInsets.fromLTRB(16, 0, 16, 24),
        children: [
          if (_sources.length > 1)
            Wrap(
              spacing: 6,
              children: [
                for (final s in _sources)
                  ChoiceChip(label: Text(s.name), selected: s.key == _source, showCheckmark: false, onSelected: (_) => setState(() => _source = s.key)),
              ],
            ),
          if (src?.url != null)
            Padding(
              padding: const EdgeInsets.only(top: 6),
              child: Text('Đối chiếu bảng giá tại: ${src!.url}', style: muted),
            ),
          const SizedBox(height: 6),
          ListTile(
            contentPadding: EdgeInsets.zero,
            leading: const Icon(Icons.campaign_rounded),
            title: const Text('Giờ nguồn công bố'),
            trailing: Text(Fmt.dateTime(_publishedAt), style: const TextStyle(fontWeight: FontWeight.w700)),
            onTap: () async {
              final d = await pickDateTime(context, _publishedAt, lastDate: DateTime.now(), title: 'Giờ nguồn công bố');
              if (d != null) setState(() => _publishedAt = d);
            },
          ),
          if (_kind == MarketKinds.fuel)
            SwitchListTile(
              contentPadding: EdgeInsets.zero,
              secondary: const Icon(Icons.schedule_rounded),
              title: const Text('Áp dụng từ thời điểm khác'),
              subtitle: Text(
                _effectiveAt == null ? 'Áp dụng ngay khi lưu' : 'Từ ${Fmt.dateTime(_effectiveAt!)} — trước đó vẫn giữ giá hiện hành',
                style: muted,
              ),
              value: _effectiveAt != null,
              onChanged: (v) async {
                if (!v) return setState(() => _effectiveAt = null);
                final d = await pickDateTime(context, DateTime.now().add(const Duration(hours: 1)), title: 'Giờ bắt đầu áp dụng');
                if (d != null) setState(() => _effectiveAt = d);
              },
            ),
          Row(
            children: [
              Expanded(child: Text('Bỏ trống ô nào thì giữ nguyên giá đó.', style: muted)),
              TextButton.icon(onPressed: _copyLast, icon: const Icon(Icons.content_copy_rounded, size: 16), label: const Text('Chép giá lần trước')),
            ],
          ),
          for (final (i, p) in shown.indexed)
            Padding(
              padding: const EdgeInsets.only(bottom: 8),
              child: AppCard(
                padding: const EdgeInsets.fromLTRB(14, 12, 14, 12),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Text(p.name, style: const TextStyle(fontWeight: FontWeight.w700)),
                    Text(
                      [
                        if (p.region != null) _kind == MarketKinds.fuel ? 'Vùng ${p.region}' : 'Khu vực ${p.region}',
                        'VND/${marketUnitLabel(p.unit)}',
                        if (!p.active) 'ngừng niêm yết — không nhận giá mới',
                      ].join(' · '),
                      style: muted,
                    ),
                    if (p.active) ...[
                      const SizedBox(height: 8),
                      // Hai giá (mua / bán) cạnh nhau; màn hẹp hoặc chữ lớn → xếp dọc thay vì bóp ô.
                      Builder(
                        builder: (_) {
                          Widget field(String s) => TextField(
                            controller: _c(p, s),
                            keyboardType: const TextInputType.numberWithOptions(decimal: true),
                            inputFormatters: const [ThousandsInputFormatter()],
                            decoration: InputDecoration(
                              isDense: true,
                              labelText: marketSideLabel(s),
                              helperText: p.last[s] == null
                                  ? 'Chưa có giá'
                                  : 'Trước: ${amountText(p.last[s]!.value)}${p.last[s]!.at == null ? '' : ' · ${Fmt.date(p.last[s]!.at!)}'}',
                              helperMaxLines: 2,
                            ),
                          );
                          final sides = p.sides.toList();
                          if (sides.length == 2) return FieldPair(gap: 10, first: field(sides[0]), second: field(sides[1]));
                          return Row(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              for (final (k, s) in sides.indexed) ...[if (k > 0) const SizedBox(width: 10), Expanded(child: field(s))],
                            ],
                          );
                        },
                      ),
                    ],
                  ],
                ),
              ).stagger(i),
            ),
        ],
      );
    }

    return Scaffold(
      appBar: AppBar(
        title: const Text('Nhập giá vàng, xăng dầu'),
        actions: [IconButton(tooltip: 'Tải lại', onPressed: _loading ? null : _load, icon: const Icon(Icons.refresh_rounded))],
        bottom: PreferredSize(
          preferredSize: const Size.fromHeight(56),
          child: Padding(
            padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
            child: SegmentTabs<String>(
              value: _kind,
              values: const [MarketKinds.gold, MarketKinds.fuel],
              labels: const ['Vàng', 'Xăng dầu'],
              icons: const [Icons.diamond_rounded, Icons.local_gas_station_rounded],
              height: 44,
              onChanged: (k) {
                Haptic.selectionClick();
                setState(() {
                  _kind = k;
                  _products = [];
                });
                _load();
              },
            ),
          ),
        ),
      ),
      body: AnimatedSwitcher(
        duration: const Duration(milliseconds: 250),
        child: KeyedSubtree(key: ValueKey('$_kind$_source${_error != null}'), child: body),
      ),
      bottomNavigationBar: _enabled && _sources.isNotEmpty && _error == null && shown.isNotEmpty
          ? KeyboardAvoidBottomBar(
              minimum: const EdgeInsets.fromLTRB(16, 8, 16, 12),
              child: FilledButton(
                style: FilledButton.styleFrom(
                  minimumSize: const Size.fromHeight(52),
                  shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
                ),
                onPressed: _saving ? null : _submit,
                child: _saving
                    ? const SizedBox(width: 22, height: 22, child: CircularProgressIndicator(strokeWidth: 2.4))
                    : Text('Lưu bảng giá ${src?.name ?? ''}', style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 16)),
              ),
            )
          : null,
    );
  }
}
