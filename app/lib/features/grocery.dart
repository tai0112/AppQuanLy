// Đi chợ theo ngân sách: nhập tiền + khu vực → gợi ý giỏ theo TỪNG cửa hàng (không ghép chi nhánh), giá tham khảo kèm nguồn + thời điểm.
// Sửa mẫu nhu cầu, món bắt buộc / bỏ qua / đã có ở nhà, dự phòng; đổi / khoá món; lưu kế hoạch → đánh dấu đã mua, sửa giá thật →
// tạo đúng MỘT giao dịch chi qua form giao dịch sẵn có.
import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../core/format.dart';
import '../core/motion.dart';
import '../core/theme.dart';
import '../core/ui.dart';
import '../data/api.dart';
import '../data/grocery.dart';
import '../data/models.dart';
import '../providers.dart';
import 'common.dart';

String vnd(num v) => Fmt.money(v, symbol: 'đ');

String _ago(DateTime? t) {
  if (t == null) return 'chưa rõ thời điểm';
  final d = DateTime.now().difference(t);
  if (d.inMinutes < 60) return '${d.inMinutes.clamp(1, 59)} phút trước';
  if (d.inHours < 24) return '${d.inHours} giờ trước';
  return Fmt.dateTime(t);
}

class GroceryPage extends ConsumerStatefulWidget {
  const GroceryPage({super.key});

  @override
  ConsumerState<GroceryPage> createState() => _GroceryPageState();
}

class _GroceryPageState extends ConsumerState<GroceryPage> {
  late final GroceryApi _api = GroceryApi(ref.read(apiProvider));
  final _budget = TextEditingController(text: amountText(150000));
  GroceryConfig? _config;
  List<GroceryStore> _stores = [];
  List<ShoppingPlan> _plans = [];
  String? _region;
  int _people = 2, _meals = 1, _reserve = 10;
  String? _templateKey;
  List<TemplateItem> _items = [];
  final Set<String> _pantry = {};
  final Set<String> _required = {};
  final Map<String, String> _locked = {};
  final Set<String> _excludedListings = {};
  bool _options = false, _loading = true, _suggesting = false;
  String? _error;
  SuggestResult? _result;
  int _gen = 0;

  @override
  void initState() {
    super.initState();
    unawaited(_load());
  }

  @override
  void dispose() {
    _budget.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final r = await Future.wait([_api.config(), _api.stores(), _api.plans()]);
      if (!mounted) return;
      final cfg = r[0] as GroceryConfig;
      setState(() {
        _config = cfg;
        _stores = r[1] as List<GroceryStore>;
        _plans = r[2] as List<ShoppingPlan>;
        if (cfg.templates.isNotEmpty && _items.isEmpty) _useTemplate(cfg.templates.first);
        _reserve = cfg.defaultReserve;
        _loading = false;
      });
    } on ApiException catch (e) {
      if (!mounted) return;
      setState(() {
        _error = e.message;
        _loading = false;
      });
    }
  }

  void _useTemplate(MealTemplate t) {
    _templateKey = t.key;
    _items = [for (final i in t.items) i.copy()];
    _pantry
      ..clear()
      ..addAll(t.pantry);
  }

  List<String> get _regions => {for (final s in _stores) s.region}.where((r) => r != 'VN').toList()..sort();

  Future<void> _suggest() async {
    FocusScope.of(context).unfocus();
    final budget = parseAmount(_budget.text).round();
    if (budget < 1000) return showToast(context, 'Nhập số tiền định đi chợ', error: true);
    final items = _items.where((i) => !_pantry.contains(i.productKey) && i.perPersonMeal > 0).toList();
    if (items.isEmpty) return showToast(context, 'Mẫu nhu cầu đang trống — thêm ít nhất một món', error: true);
    final gen = ++_gen;
    setState(() => _suggesting = true);
    try {
      final r = await _api.suggest({
        'budgetVnd': budget,
        'reservePercent': _reserve,
        'people': _people,
        'meals': _meals,
        'templateKey': _templateKey,
        'region': _region,
        'pantry': _pantry.toList(),
        'required': _required.toList(),
        'excludedListings': _excludedListings.toList(),
        'locked': _locked,
        'items': [
          for (final i in items) {...i.toJson(), 'optional': i.optional && !_required.contains(i.productKey)},
        ],
      });
      if (!mounted || gen != _gen) return;
      Haptic.lightImpact();
      setState(() {
        _result = r;
        _suggesting = false;
      });
    } on ApiException catch (e) {
      if (!mounted || gen != _gen) return;
      setState(() => _suggesting = false);
      showToast(context, e.fieldErrors.values.firstOrNull ?? e.message, error: true);
    }
  }

  Future<void> _swap(StoreBasket b, BasketLine line) async {
    final alts = line.alternatives;
    if (alts.isEmpty) return showToast(context, 'Không có lựa chọn khác ở cửa hàng này');
    final pick = await pickFromList<PackPick>(
      context,
      title: 'Đổi ${line.name}',
      items: [for (final a in alts) (a, '${a.packs}× ${a.name} · ${vnd(a.cost)}', Icons.swap_horiz_rounded)],
    );
    if (pick == null || !mounted) return;
    setState(() => _locked[line.productKey] = pick.listingId);
    await _suggest();
  }

  Future<void> _toggleLock(BasketLine line) async {
    final cur = line.picks.firstOrNull;
    setState(() {
      if (_locked.containsKey(line.productKey)) {
        _locked.remove(line.productKey);
      } else if (cur != null) {
        _locked[line.productKey] = cur.listingId;
      }
    });
    await _suggest();
  }

  Future<void> _save(StoreBasket b) async {
    final items = <Map<String, dynamic>>[];
    for (final l in b.lines) {
      if (l.missing) continue;
      for (final p in l.picks) {
        items.add({
          'productKey': l.productKey,
          'name': p.name,
          'offerId': p.offerId,
          'packs': p.packs,
          'packLabel': '${p.packs}× ${GroceryUnits.amount(p.packQuantity, p.unit)}',
          'estimatedVnd': p.cost,
          'isEstimate': l.estimate,
        });
      }
    }
    if (items.isEmpty) return showToast(context, 'Giỏ trống', error: true);
    final idx = _result!.stores.indexOf(b);
    try {
      final plan = await _api.createPlan({
        'name': 'Đi chợ ${b.storeName}',
        'budgetVnd': _result!.budget,
        'reservePercent': _reserve,
        'storeId': b.storeId,
        'input': {'people': _people, 'meals': _meals, 'templateKey': _templateKey, 'region': _region},
        'result': (_result!.raw['stores'] as List)[idx],
        'items': items,
      });
      if (!mounted) return;
      Haptic.mediumImpact();
      setState(() => _plans = [plan, ..._plans]);
      unawaited(context.push('/grocery/plan/${plan.id}').then((_) => _reloadPlans()));
    } on ApiException catch (e) {
      if (mounted) showToast(context, e.message, error: true);
    }
  }

  Future<void> _reloadPlans() async {
    try {
      final p = await _api.plans();
      if (mounted) setState(() => _plans = p);
    } on ApiException catch (_) {}
  }

  Future<void> _addItem() async {
    final cfg = _config;
    if (cfg == null) return;
    final have = {for (final i in _items) i.productKey};
    final p = await pickFromList<GroceryProduct>(
      context,
      title: 'Thêm món vào mẫu',
      items: [for (final p in cfg.products.where((p) => !have.contains(p.key))) (p, p.name, Icons.add_shopping_cart_rounded)],
    );
    if (p == null) return;
    setState(() => _items.add(TemplateItem(productKey: p.key, perPersonMeal: p.baseUnit == GroceryUnits.piece ? 1 : 100, unit: p.baseUnit)));
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    Widget body;
    if (_loading && _config == null) {
      body = const SkeletonList();
    } else if (_error != null && _config == null) {
      body = EmptyState(
        icon: Icons.cloud_off_rounded,
        title: 'Không tải được dữ liệu Đi chợ',
        subtitle: _error,
        action: OutlinedButton(onPressed: _load, child: const Text('Thử lại')),
      );
    } else {
      body = RefreshIndicator(
        onRefresh: _load,
        child: ListView(
          padding: const EdgeInsets.fromLTRB(16, 8, 16, 32),
          children: [
            _inputCard(scheme),
            const SizedBox(height: 12),
            SizedBox(
              height: 52,
              child: FilledButton.icon(
                onPressed: _suggesting ? null : _suggest,
                icon: _suggesting
                    ? const SizedBox.square(dimension: 18, child: CircularProgressIndicator(strokeWidth: 2))
                    : const Icon(Icons.auto_awesome_rounded),
                label: const Text('Gợi ý'),
              ),
            ),
            if (_stores.isEmpty)
              const Padding(
                padding: EdgeInsets.only(top: 16),
                child: EmptyState(
                  compact: true,
                  icon: Icons.storefront_rounded,
                  title: 'Chưa có cửa hàng nào có giá để gợi ý',
                  subtitle: 'Quản trị cần bật hiển thị một nguồn giá đã kiểm chứng.',
                ),
              ),
            AnimatedSwitcher(
              duration: Motion.d(context, const Duration(milliseconds: 260)),
              switchInCurve: Curves.easeOutCubic,
              child: _result == null ? const SizedBox.shrink() : _results(_result!, scheme),
            ),
            if (_plans.isNotEmpty) ...[const SectionTitle('Kế hoạch đã lưu'), for (final p in _plans.take(10)) _planTile(p, scheme)],
          ],
        ),
      );
    }
    return Scaffold(
      appBar: AppBar(title: const Text('Đi chợ')),
      body: body,
    );
  }

  Widget _inputCard(ColorScheme scheme) {
    final cfg = _config!;
    final muted = TextStyle(fontSize: 13, color: scheme.onSurfaceVariant);
    return AppCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          AmountField(controller: _budget, label: 'Số tiền định đi chợ', suffix: 'đ'),
          const SizedBox(height: 12),
          Wrap(
            spacing: 8,
            runSpacing: 6,
            children: [
              ChoiceChip(label: const Text('Mọi khu vực'), selected: _region == null, onSelected: (_) => setState(() => _region = null)),
              for (final r in _regions) ChoiceChip(label: Text(r), selected: _region == r, onSelected: (_) => setState(() => _region = r)),
            ],
          ),
          const SizedBox(height: 8),
          InkWell(
            borderRadius: BorderRadius.circular(12),
            onTap: () => setState(() => _options = !_options),
            child: Padding(
              padding: const EdgeInsets.symmetric(vertical: 8),
              child: Row(
                children: [
                  Icon(Icons.tune_rounded, size: 18, color: scheme.primary),
                  const SizedBox(width: 8),
                  Expanded(child: Text('$_people người · $_meals bữa · dự phòng $_reserve% · ${_items.length} món', style: muted)),
                  AnimatedRotation(
                    turns: _options ? .5 : 0,
                    duration: Motion.d(context, const Duration(milliseconds: 220)),
                    child: const Icon(Icons.expand_more_rounded),
                  ),
                ],
              ),
            ),
          ),
          AnimatedSize(
            duration: Motion.d(context, const Duration(milliseconds: 240)),
            curve: Curves.easeOutCubic,
            alignment: Alignment.topCenter,
            child: _options ? _optionsBody(cfg, scheme, muted) : const SizedBox(width: double.infinity),
          ),
        ],
      ),
    );
  }

  Widget _stepper(String label, int value, int min, int max, ValueChanged<int> onChanged) => Row(
    children: [
      Expanded(child: Text(label)),
      IconButton(onPressed: value > min ? () => onChanged(value - 1) : null, icon: const Icon(Icons.remove_circle_outline_rounded)),
      SizedBox(
        width: 32,
        child: Text(
          '$value',
          textAlign: TextAlign.center,
          style: const TextStyle(fontWeight: FontWeight.w700),
        ),
      ),
      IconButton(onPressed: value < max ? () => onChanged(value + 1) : null, icon: const Icon(Icons.add_circle_outline_rounded)),
    ],
  );

  Widget _optionsBody(GroceryConfig cfg, ColorScheme scheme, TextStyle muted) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      _stepper('Số người', _people, 1, 20, (v) => setState(() => _people = v)),
      _stepper('Số bữa', _meals, 1, 21, (v) => setState(() => _meals = v)),
      Row(
        children: [
          const Expanded(child: Text('Dự phòng')),
          Text('$_reserve%', style: const TextStyle(fontWeight: FontWeight.w700)),
        ],
      ),
      Slider(value: _reserve.toDouble(), max: 30, divisions: 30, label: '$_reserve%', onChanged: (v) => setState(() => _reserve = v.round())),
      if (cfg.templates.length > 1)
        Wrap(
          spacing: 8,
          children: [
            for (final t in cfg.templates) ChoiceChip(label: Text(t.name), selected: _templateKey == t.key, onSelected: (_) => setState(() => _useTemplate(t))),
          ],
        ),
      if (cfg.templates.where((t) => t.key == _templateKey).firstOrNull?.note case final note?)
        Padding(
          padding: const EdgeInsets.only(top: 4, bottom: 8),
          child: Text(note, style: muted),
        ),
      const SectionTitle('Mẫu nhu cầu (mỗi người, mỗi bữa)'),
      for (final (i, it) in _items.indexed) _itemRow(cfg, i, it, scheme, muted),
      Align(
        alignment: Alignment.centerLeft,
        child: TextButton.icon(onPressed: _addItem, icon: const Icon(Icons.add_rounded), label: const Text('Thêm món')),
      ),
      const SectionTitle('Đã có ở nhà (không mua)'),
      Wrap(
        spacing: 8,
        runSpacing: 6,
        children: [
          for (final p in cfg.products)
            FilterChip(
              label: Text(p.name),
              selected: _pantry.contains(p.key),
              onSelected: (v) => setState(() => v ? _pantry.add(p.key) : _pantry.remove(p.key)),
            ),
        ],
      ),
    ],
  );

  Widget _itemRow(GroceryConfig cfg, int index, TemplateItem it, ColorScheme scheme, TextStyle muted) {
    final p = cfg.product(it.productKey);
    final req = _required.contains(it.productKey);
    return Padding(
      key: ValueKey('tpl-${it.productKey}'),
      padding: const EdgeInsets.symmetric(vertical: 2),
      child: Row(
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(p?.name ?? it.productKey, style: const TextStyle(fontWeight: FontWeight.w600)),
                Text(it.optional && !req ? 'Không bắt buộc' : 'Bắt buộc', style: muted),
              ],
            ),
          ),
          SizedBox(
            width: 86,
            child: TextFormField(
              initialValue: amountText(it.perPersonMeal),
              keyboardType: const TextInputType.numberWithOptions(decimal: true),
              textAlign: TextAlign.end,
              decoration: InputDecoration(isDense: true, suffixText: GroceryUnits.label(it.unit)),
              onChanged: (v) => it.perPersonMeal = parseAmount(v),
            ),
          ),
          IconButton(
            tooltip: req ? 'Bỏ bắt buộc' : 'Bắt buộc mua',
            onPressed: () => setState(() => req ? _required.remove(it.productKey) : _required.add(it.productKey)),
            icon: Icon(req ? Icons.star_rounded : Icons.star_outline_rounded, color: req ? AppColors.warning : null),
          ),
          IconButton(
            tooltip: 'Bỏ món',
            onPressed: () => setState(() {
              _items.removeAt(index);
              _required.remove(it.productKey);
              _locked.remove(it.productKey);
            }),
            icon: const Icon(Icons.close_rounded),
          ),
        ],
      ),
    );
  }

  Widget _results(SuggestResult r, ColorScheme scheme) {
    final muted = TextStyle(fontSize: 13, color: scheme.onSurfaceVariant);
    final verdict = switch (r.verdict) {
      'ok' => null,
      'empty' => 'Mẫu nhu cầu trống.',
      'over_budget' => 'Không cửa hàng nào vừa ngân sách${r.minShortfall == null ? '' : ' — thiếu ít nhất ${vnd(r.minShortfall!)}'}.',
      'insufficient_data' =>
        r.stores.isEmpty ? 'Chưa có cửa hàng nào có giá cho khu vực này.' : 'Không cửa hàng nào đủ mọi món bắt buộc — các giỏ thiếu món chỉ để tham khảo.',
      _ => null,
    };
    return Column(
      key: ValueKey(r.computedAt),
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const SizedBox(height: 16),
        Text(
          'Dự phòng ${vnd(r.reserve)} · ${r.people} người × ${r.meals} bữa'
          '${r.pantry.isEmpty ? '' : ' · đã có: ${r.pantry.map((k) => _config?.product(k)?.name ?? k).join(', ')}'}',
          style: muted,
        ),
        if (r.includesHidden)
          Padding(
            padding: const EdgeInsets.only(top: 6),
            child: Text('Có dữ liệu nguồn CHƯA bật hiển thị (chỉ quản trị thấy).', style: muted.copyWith(color: AppColors.warning)),
          ),
        if (verdict != null)
          Padding(
            padding: const EdgeInsets.only(top: 8),
            child: Text(
              verdict,
              style: TextStyle(color: scheme.error, fontWeight: FontWeight.w600),
            ),
          ),
        for (final b in r.stores) Padding(padding: const EdgeInsets.only(top: 12), child: _storeCard(b, scheme, muted)),
      ],
    );
  }

  Widget _badge(String text, Color color) => Container(
    padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
    decoration: BoxDecoration(color: color.withValues(alpha: .14), borderRadius: BorderRadius.circular(999)),
    child: Text(
      text,
      style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.w700, color: color),
    ),
  );

  Widget _storeCard(StoreBasket b, ColorScheme scheme, TextStyle muted) {
    final over = b.remaining < 0;
    return AppCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(b.storeName, style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w800)),
          const SizedBox(height: 6),
          Wrap(
            spacing: 6,
            runSpacing: 4,
            children: [
              b.complete ? _badge('Đủ món', AppColors.income) : _badge('Thiếu ${b.requiredMissing} món', scheme.error),
              if (b.isReference) _badge('Giá tham khảo', AppColors.warning),
              if (!b.branchVerified) _badge('Chưa xác minh chi nhánh', AppColors.warning),
              if (b.maxMeals > 0) _badge('Đủ tối đa ${b.maxMeals} bữa', scheme.primary),
            ],
          ),
          const SizedBox(height: 10),
          // Wrap: chữ lớn / màn hẹp thì "Còn …" xuống dòng thay vì tràn
          Wrap(
            alignment: WrapAlignment.spaceBetween,
            spacing: 12,
            runSpacing: 2,
            children: [
              Text.rich(
                TextSpan(
                  children: [
                    const TextSpan(text: 'Dự chi '),
                    TextSpan(
                      text: vnd(b.estimateTotal),
                      style: const TextStyle(fontWeight: FontWeight.w800),
                    ),
                    if (b.certainTotal != b.estimateTotal) TextSpan(text: ' (chắc chắn ${vnd(b.certainTotal)})', style: muted),
                  ],
                ),
              ),
              Text(
                over ? 'Vượt ${vnd(-b.remaining)}' : 'Còn ${vnd(b.remaining)}',
                style: TextStyle(fontWeight: FontWeight.w700, color: over ? scheme.error : AppColors.income),
              ),
            ],
          ),
          Text('Nguồn: ${b.sourceName} · giá cập nhật ${_ago(b.oldestPriceAt)}', style: muted),
          for (final reason in b.referenceReasons) Text('• $reason', style: muted),
          const Divider(height: 20),
          for (final l in b.lines) _lineRow(b, l, scheme, muted),
          const SizedBox(height: 8),
          Align(
            alignment: Alignment.centerRight,
            child: FilledButton.tonalIcon(onPressed: () => _save(b), icon: const Icon(Icons.playlist_add_check_rounded), label: const Text('Lưu kế hoạch')),
          ),
        ],
      ),
    );
  }

  Widget _lineRow(StoreBasket b, BasketLine l, ColorScheme scheme, TextStyle muted) {
    final locked = _locked.containsKey(l.productKey);
    final picks = l.picks.map((p) => '${p.packs}× ${p.name}').join(' + ');
    // Chữ phóng to → giá xuống dưới tên món (không ép cột tên còn vài ký tự)
    final stacked = MediaQuery.textScalerOf(context).scale(14) > 20;
    final cost = Text(vnd(l.cost), style: const TextStyle(fontWeight: FontWeight.w700));
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 4),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text('${l.name} · cần ${GroceryUnits.amount(l.need, l.unit)}', style: const TextStyle(fontWeight: FontWeight.w600)),
                if (l.missing)
                  Text(l.required ? 'Không có giá phù hợp — chưa tính' : 'Không có — bỏ qua (không bắt buộc)', style: muted.copyWith(color: scheme.error))
                else
                  Text(picks, style: muted),
                if (l.estimate) Text('Hàng cân ký — tạm tính, giá thật theo cân', style: muted.copyWith(color: AppColors.warning)),
                for (final n in l.notes.take(2)) Text(n, style: muted),
                if (stacked && !l.missing) cost,
              ],
            ),
          ),
          if (!l.missing) ...[
            if (!stacked) cost,
            PopupMenuButton<String>(
              tooltip: 'Tuỳ chọn món',
              icon: Icon(locked ? Icons.lock_rounded : Icons.more_vert_rounded, size: 20),
              onSelected: (v) {
                if (v == 'swap') unawaited(_swap(b, l));
                if (v == 'lock') unawaited(_toggleLock(l));
                if (v == 'skip') {
                  setState(() => _excludedListings.addAll(l.picks.map((p) => p.listingId)));
                  unawaited(_suggest());
                }
              },
              itemBuilder: (_) => [
                if (l.alternatives.isNotEmpty) const PopupMenuItem(value: 'swap', child: Text('Đổi sản phẩm khác')),
                PopupMenuItem(value: 'lock', child: Text(locked ? 'Bỏ khoá' : 'Khoá lựa chọn này')),
                const PopupMenuItem(value: 'skip', child: Text('Không mua sản phẩm này')),
              ],
            ),
          ],
        ],
      ),
    );
  }

  Widget _planTile(ShoppingPlan p, ColorScheme scheme) => Card(
    margin: const EdgeInsets.only(bottom: 8),
    child: ListTile(
      leading: Icon(p.done ? Icons.check_circle_rounded : Icons.shopping_basket_rounded, color: p.done ? AppColors.income : scheme.primary),
      title: Text(p.name, maxLines: 1, overflow: TextOverflow.ellipsis),
      subtitle: Text('${Fmt.dateShort(p.createdAt)} · dự chi ${vnd(p.planned)}${p.spent > 0 ? ' · đã chi ${vnd(p.spent)}' : ''}'),
      trailing: const Icon(Icons.chevron_right_rounded),
      onTap: () => context.push('/grocery/plan/${p.id}').then((_) => _reloadPlans()),
    ),
  );
}

/// Một kế hoạch đã lưu: đánh dấu đã mua, sửa giá thật, cảnh báo vượt ngân sách, tạo MỘT giao dịch chi.
class GroceryPlanPage extends ConsumerStatefulWidget {
  const GroceryPlanPage({super.key, required this.id});
  final String id;

  @override
  ConsumerState<GroceryPlanPage> createState() => _GroceryPlanPageState();
}

class _GroceryPlanPageState extends ConsumerState<GroceryPlanPage> {
  late final GroceryApi _api = GroceryApi(ref.read(apiProvider));
  ShoppingPlan? _plan;
  String? _error;
  bool _busy = false;

  @override
  void initState() {
    super.initState();
    unawaited(_load());
  }

  Future<void> _load() async {
    try {
      final p = await _api.plan(widget.id);
      if (mounted) setState(() => _plan = p);
    } on ApiException catch (e) {
      if (mounted) setState(() => _error = e.message);
    }
  }

  Future<void> _patch(Map<String, dynamic> body) async {
    final p = _plan!;
    setState(() => _busy = true);
    try {
      final next = await _api.patchPlan(p.id, {'revision': p.revision, ...body});
      if (mounted) setState(() => _plan = next);
    } on ApiException catch (e) {
      if (!mounted) return;
      showToast(context, e.message, error: true);
      if (e.status == 409) await _load(); // sửa ở thiết bị khác → tải bản mới
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _editActual(PlanItem it) async {
    final c = TextEditingController(text: it.actual == null ? '' : amountText(it.actual!));
    final v = await showDialog<int?>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(it.name, maxLines: 2, overflow: TextOverflow.ellipsis),
        content: AmountField(controller: c, label: 'Giá thật đã trả', suffix: 'đ', autofocus: true),
        actions: [
          if (it.actual != null) TextButton(onPressed: () => Navigator.pop(ctx, -1), child: const Text('Xoá giá thật')),
          TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Huỷ')),
          FilledButton(onPressed: () => Navigator.pop(ctx, parseAmount(c.text).round()), child: const Text('Lưu')),
        ],
      ),
    );
    c.dispose();
    if (v == null) return;
    await _patch({
      'items': [
        v < 0 ? {'id': it.id, 'clearActual': true} : {'id': it.id, 'actualVnd': v, 'isBought': true},
      ],
    });
  }

  Future<void> _createTransaction() async {
    final p = _plan!;
    if (p.transactionId != null) return showToast(context, 'Kế hoạch này đã tạo giao dịch chi');
    final amount = p.spent > 0 ? p.spent : p.planned;
    final id = await context.push<Object?>('/tx/edit', extra: {'type': TxType.expense, 'amount': amount, 'note': p.name, 'categoryName': 'Đi chợ'});
    if (id is! String || !mounted) return; // người dùng huỷ form → không gắn gì
    await _patch({'transactionId': id});
    if (mounted) showToast(context, 'Đã tạo giao dịch chi ${vnd(amount)}');
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final p = _plan;
    final muted = TextStyle(fontSize: 13, color: scheme.onSurfaceVariant);
    return Scaffold(
      appBar: AppBar(
        title: Text(p?.name ?? 'Kế hoạch đi chợ', maxLines: 1, overflow: TextOverflow.ellipsis),
        actions: [
          if (p != null)
            IconButton(
              tooltip: 'Xoá kế hoạch',
              icon: const Icon(Icons.delete_outline_rounded),
              onPressed: () async {
                if (!await confirm(context, 'Xoá kế hoạch?', message: 'Giao dịch đã tạo (nếu có) không bị xoá.', ok: 'Xoá', danger: true)) return;
                try {
                  await _api.deletePlan(p.id);
                  if (context.mounted) context.pop();
                } on ApiException catch (e) {
                  if (context.mounted) showToast(context, e.message, error: true);
                }
              },
            ),
        ],
      ),
      body: p == null
          ? (_error == null
                ? const SkeletonList()
                : EmptyState(
                    icon: Icons.error_outline_rounded,
                    title: 'Không mở được kế hoạch',
                    subtitle: _error,
                    action: OutlinedButton(onPressed: _load, child: const Text('Thử lại')),
                  ))
          : ListView(
              padding: const EdgeInsets.fromLTRB(16, 8, 16, 32),
              children: [
                AppCard(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Wrap(
                        alignment: WrapAlignment.spaceBetween,
                        spacing: 12,
                        children: [
                          Text('Ngân sách ${vnd(p.budget)}', style: const TextStyle(fontWeight: FontWeight.w700)),
                          Text('Đã chi ${vnd(p.spent)}', style: const TextStyle(fontWeight: FontWeight.w800)),
                        ],
                      ),
                      const SizedBox(height: 6),
                      ClipRRect(
                        borderRadius: BorderRadius.circular(99),
                        child: TweenAnimationBuilder<double>(
                          tween: Tween(end: p.budget == 0 ? 0 : (p.spent / p.budget).clamp(0, 1).toDouble()),
                          duration: Motion.d(context, const Duration(milliseconds: 350)),
                          curve: Curves.easeOutCubic,
                          builder: (_, v, _) => LinearProgressIndicator(value: v, minHeight: 8, color: p.overBudget ? scheme.error : AppColors.income),
                        ),
                      ),
                      const SizedBox(height: 6),
                      Text(
                        'Dự chi ${vnd(p.planned)}${p.storeName == null ? '' : ' · ${p.storeName}'}'
                        '${p.priceSnapshotAt == null ? '' : ' · giá tham khảo lúc ${Fmt.dateTime(p.priceSnapshotAt!)}'}',
                        style: muted,
                      ),
                      if (p.overBudget)
                        Padding(
                          padding: const EdgeInsets.only(top: 6),
                          child: Text(
                            'Đã chi + phần còn lại sẽ vượt ngân sách',
                            style: TextStyle(color: scheme.error, fontWeight: FontWeight.w700),
                          ),
                        ),
                    ],
                  ),
                ),
                const SectionTitle('Danh sách mua'),
                for (final it in p.items)
                  CheckboxListTile(
                    key: ValueKey(it.id),
                    value: it.bought,
                    onChanged: _busy || p.done
                        ? null
                        : (v) => _patch({
                            'items': [
                              {'id': it.id, 'isBought': v == true},
                            ],
                          }),
                    title: Text(it.name, maxLines: 2, overflow: TextOverflow.ellipsis),
                    subtitle: Text([?it.packLabel, if (it.isEstimate) 'tạm tính'].join(' · '), style: muted),
                    secondary: TextButton(
                      onPressed: p.done ? null : () => _editActual(it),
                      child: Text(
                        it.actual != null ? vnd(it.actual!) : (it.estimated == null ? 'Nhập giá' : vnd(it.estimated!)),
                        style: TextStyle(fontWeight: it.actual != null ? FontWeight.w800 : FontWeight.w500),
                      ),
                    ),
                    controlAffinity: ListTileControlAffinity.leading,
                  ),
                const SizedBox(height: 16),
                if (p.transactionId != null)
                  ListTile(
                    leading: const Icon(Icons.receipt_long_rounded, color: AppColors.income),
                    title: const Text('Đã tạo giao dịch chi'),
                    subtitle: Text('Mỗi kế hoạch chỉ tạo một giao dịch', style: muted),
                  )
                else
                  SizedBox(
                    height: 52,
                    child: FilledButton.icon(
                      onPressed: _busy ? null : _createTransaction,
                      icon: const Icon(Icons.north_east_rounded),
                      label: Text('Tạo giao dịch chi ${vnd(p.spent > 0 ? p.spent : p.planned)}'),
                    ),
                  ),
              ],
            ),
    );
  }
}
