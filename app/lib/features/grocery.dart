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

  /// Bước tăng / giảm lượng theo đơn vị: cái / bó 1, gam / ml 50.
  static double _step(String unit) => unit == GroceryUnits.gram || unit == GroceryUnits.ml ? 50 : 1;

  static (IconData, Color) _groupStyle(String? group) => switch (group) {
    'egg' => (Icons.egg_alt_rounded, const Color(0xFFE8A33D)),
    'tofu' => (Icons.crop_square_rounded, const Color(0xFFB59B6D)),
    'veg' => (Icons.eco_rounded, const Color(0xFF2E9E5B)),
    'meat' => (Icons.kebab_dining_rounded, const Color(0xFFD9534F)),
    'fish' => (Icons.set_meal_rounded, const Color(0xFF2F80C8)),
    'fruit' => (Icons.spa_rounded, const Color(0xFFE0688A)),
    'dairy' => (Icons.local_drink_rounded, const Color(0xFF5B8DEF)),
    'rice' => (Icons.rice_bowl_rounded, const Color(0xFF9C7C4B)),
    'pantry' => (Icons.kitchen_rounded, const Color(0xFF8E7CC3)),
    _ => (Icons.shopping_basket_rounded, const Color(0xFF12A594)),
  };

  final _resultsKey = GlobalKey();

  Future<void> _suggestAndReveal() async {
    await _suggest();
    if (!mounted || _result == null) return;
    // Có kết quả → cuộn mượt tới giỏ đầu tiên (không bắt người dùng tự tìm)
    WidgetsBinding.instance.addPostFrameCallback((_) {
      final ctx = _resultsKey.currentContext;
      if (ctx != null) {
        unawaited(Scrollable.ensureVisible(ctx, duration: Motion.d(context, const Duration(milliseconds: 420)), curve: Curves.easeOutCubic));
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final ready = !(_loading && _config == null) && !(_error != null && _config == null);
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
          padding: const EdgeInsets.fromLTRB(16, 4, 16, 24),
          children: [
            if (_stores.isEmpty)
              const Padding(
                padding: EdgeInsets.only(bottom: 12),
                child: EmptyState(
                  compact: true,
                  icon: Icons.storefront_rounded,
                  title: 'Chưa có cửa hàng nào có giá để gợi ý',
                  subtitle: 'Quản trị cần bật hiển thị một nguồn giá đã kiểm chứng.',
                ),
              ),
            _budgetCard(scheme),
            const SizedBox(height: 12),
            _itemsCard(scheme),
            const SizedBox(height: 12),
            _moreCard(scheme),
            AnimatedSwitcher(
              duration: Motion.d(context, const Duration(milliseconds: 260)),
              switchInCurve: Curves.easeOutCubic,
              child: _result == null ? const SizedBox.shrink() : KeyedSubtree(key: _resultsKey, child: _results(_result!, scheme)),
            ),
            if (_plans.isNotEmpty) ...[const SectionTitle('Kế hoạch đã lưu'), for (final p in _plans.take(10)) _planTile(p, scheme)],
          ],
        ),
      );
    }
    return Scaffold(
      appBar: AppBar(title: const Text('Đi chợ')),
      body: body,
      // Nút Gợi ý dính đáy: luôn trong tầm tay, ẩn khi đang gõ (bàn phím mở)
      bottomNavigationBar: ready ? KeyboardHideable(child: _suggestBar(scheme)) : null,
    );
  }

  Widget _suggestBar(ColorScheme scheme) {
    final active = _items.where((i) => !_pantry.contains(i.productKey)).length;
    return Material(
      color: scheme.surface,
      elevation: 0,
      child: SafeArea(
        top: false,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 8, 16, 10),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(
                '$_people người · $_meals bữa · $active món cần mua',
                textAlign: TextAlign.center,
                style: TextStyle(fontSize: 12.5, color: scheme.onSurfaceVariant),
              ),
              const SizedBox(height: 6),
              SizedBox(
                height: 52,
                child: FilledButton.icon(
                  onPressed: _suggesting ? null : _suggestAndReveal,
                  icon: AnimatedSwitcher(
                    duration: Motion.d(context, const Duration(milliseconds: 180)),
                    child: _suggesting
                        ? const SizedBox.square(key: ValueKey('busy'), dimension: 18, child: CircularProgressIndicator(strokeWidth: 2))
                        : const Icon(Icons.auto_awesome_rounded, key: ValueKey('idle')),
                  ),
                  label: const Text('Gợi ý'),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  // ---- 1. Ngân sách + số người / bữa + khu vực ----
  Widget _budgetCard(ColorScheme scheme) {
    final current = parseAmount(_budget.text).round();
    return AppCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          AmountField(controller: _budget, label: 'Số tiền định đi chợ', suffix: 'đ'),
          const SizedBox(height: 10),
          SizedBox(
            height: 34,
            child: ListView(
              scrollDirection: Axis.horizontal,
              children: [
                for (final v in const [100000, 150000, 200000, 300000, 500000])
                  Padding(
                    padding: const EdgeInsets.only(right: 6),
                    child: _quickChip(scheme, Fmt.compact(v.toDouble()), current == v, () => setState(() => _budget.text = amountText(v))),
                  ),
              ],
            ),
          ),
          const SizedBox(height: 14),
          Row(
            children: [
              Expanded(
                child: _pillStepper(
                  scheme,
                  Icons.groups_rounded,
                  '$_people người',
                  _people > 1 ? () => setState(() => _people--) : null,
                  _people < 20 ? () => setState(() => _people++) : null,
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: _pillStepper(
                  scheme,
                  Icons.restaurant_rounded,
                  '$_meals bữa',
                  _meals > 1 ? () => setState(() => _meals--) : null,
                  _meals < 21 ? () => setState(() => _meals++) : null,
                ),
              ),
            ],
          ),
          if (_regions.isNotEmpty) ...[
            const SizedBox(height: 12),
            SizedBox(
              height: 34,
              child: ListView(
                scrollDirection: Axis.horizontal,
                children: [
                  Padding(
                    padding: const EdgeInsets.only(right: 6),
                    child: _quickChip(scheme, 'Mọi khu vực', _region == null, () => setState(() => _region = null), icon: Icons.place_rounded),
                  ),
                  for (final r in _regions)
                    Padding(padding: const EdgeInsets.only(right: 6), child: _quickChip(scheme, r, _region == r, () => setState(() => _region = r))),
                ],
              ),
            ),
          ],
        ],
      ),
    );
  }

  Widget _quickChip(ColorScheme scheme, String label, bool selected, VoidCallback onTap, {IconData? icon}) => Pressable(
    onTap: onTap,
    child: AnimatedContainer(
      duration: Motion.d(context, const Duration(milliseconds: 200)),
      curve: Curves.easeOutCubic,
      padding: const EdgeInsets.symmetric(horizontal: 12),
      constraints: const BoxConstraints(minHeight: 34),
      decoration: BoxDecoration(color: selected ? scheme.primary : scheme.primary.withValues(alpha: 0.08), borderRadius: BorderRadius.circular(999)),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (icon != null) ...[Icon(icon, size: 15, color: selected ? scheme.onPrimary : scheme.primary), const SizedBox(width: 4)],
          Text(
            label,
            style: TextStyle(fontSize: 13, fontWeight: FontWeight.w700, color: selected ? scheme.onPrimary : scheme.primary),
          ),
        ],
      ),
    ),
  );

  Widget _roundButton(ColorScheme scheme, IconData icon, VoidCallback? onTap, String tooltip) => Tooltip(
    message: tooltip,
    child: Pressable(
      onTap: onTap,
      child: AnimatedOpacity(
        duration: Motion.d(context, const Duration(milliseconds: 160)),
        opacity: onTap == null ? 0.35 : 1,
        child: Container(
          width: 32,
          height: 32,
          decoration: BoxDecoration(color: scheme.surface, shape: BoxShape.circle),
          child: Icon(icon, size: 18, color: scheme.primary),
        ),
      ),
    ),
  );

  Widget _pillStepper(ColorScheme scheme, IconData icon, String text, VoidCallback? dec, VoidCallback? inc) => Container(
    padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 4),
    decoration: BoxDecoration(color: scheme.primary.withValues(alpha: 0.08), borderRadius: BorderRadius.circular(999)),
    child: Row(
      children: [
        _roundButton(scheme, Icons.remove_rounded, dec, 'Giảm'),
        Expanded(
          child: Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Icon(icon, size: 16, color: scheme.primary),
              const SizedBox(width: 4),
              Flexible(
                child: AnimatedSwitcher(
                  duration: Motion.d(context, const Duration(milliseconds: 160)),
                  child: Text(
                    text,
                    key: ValueKey(text),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(fontWeight: FontWeight.w800),
                  ),
                ),
              ),
            ],
          ),
        ),
        _roundButton(scheme, Icons.add_rounded, inc, 'Tăng'),
      ],
    ),
  );

  // ---- 2. Món cần mua ----
  Widget _itemsCard(ColorScheme scheme) {
    final cfg = _config!;
    final muted = TextStyle(fontSize: 12.5, color: scheme.onSurfaceVariant);
    final note = cfg.templates.where((t) => t.key == _templateKey).firstOrNull?.note;
    return AppCard(
      padding: const EdgeInsets.fromLTRB(16, 14, 16, 8),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Wrap(
            alignment: WrapAlignment.spaceBetween,
            crossAxisAlignment: WrapCrossAlignment.center,
            spacing: 8,
            children: [
              const Text('Món cần mua', style: TextStyle(fontSize: 16, fontWeight: FontWeight.w800)),
              Text('mỗi người · mỗi bữa', style: muted),
            ],
          ),
          if (cfg.templates.length > 1) ...[
            const SizedBox(height: 10),
            SizedBox(
              height: 34,
              child: ListView(
                scrollDirection: Axis.horizontal,
                children: [
                  for (final t in cfg.templates)
                    Padding(
                      padding: const EdgeInsets.only(right: 6),
                      child: _quickChip(scheme, t.name, _templateKey == t.key, () => setState(() => _useTemplate(t))),
                    ),
                ],
              ),
            ),
          ],
          if (note != null)
            Padding(
              padding: const EdgeInsets.only(top: 6),
              child: Text(note, style: muted),
            ),
          const SizedBox(height: 6),
          AnimatedSize(
            duration: Motion.d(context, const Duration(milliseconds: 240)),
            curve: Curves.easeOutCubic,
            alignment: Alignment.topCenter,
            child: Column(
              children: [
                if (_items.isEmpty)
                  Padding(
                    padding: const EdgeInsets.symmetric(vertical: 12),
                    child: Text('Chưa có món nào — bấm "Thêm món"', style: muted),
                  ),
                for (final (i, it) in _items.indexed) _itemRow(cfg, i, it, scheme, muted),
              ],
            ),
          ),
          Align(
            alignment: Alignment.centerLeft,
            child: TextButton.icon(onPressed: _addItem, icon: const Icon(Icons.add_rounded), label: const Text('Thêm món')),
          ),
        ],
      ),
    );
  }

  Widget _tag(ColorScheme scheme, String text, bool on, Color color, VoidCallback? onTap) => Pressable(
    onTap: onTap,
    child: AnimatedContainer(
      duration: Motion.d(context, const Duration(milliseconds: 180)),
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
      decoration: BoxDecoration(
        color: on ? color.withValues(alpha: 0.16) : Colors.transparent,
        border: Border.all(color: on ? Colors.transparent : scheme.outlineVariant),
        borderRadius: BorderRadius.circular(999),
      ),
      child: Text(
        text,
        style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.w700, color: on ? color : scheme.onSurfaceVariant),
      ),
    ),
  );

  Widget _itemRow(GroceryConfig cfg, int index, TemplateItem it, ColorScheme scheme, TextStyle muted) {
    final p = cfg.product(it.productKey);
    final req = !it.optional || _required.contains(it.productKey);
    final have = _pantry.contains(it.productKey);
    final (icon, color) = _groupStyle(p?.group);
    final step = _step(it.unit);
    // Chữ lớn / màn hẹp → ô chỉnh lượng xuống dòng riêng (không ép tên món)
    final stacked = MediaQuery.textScalerOf(context).scale(14) > 18 || MediaQuery.sizeOf(context).width < 360;
    final qty = Container(
      padding: const EdgeInsets.all(3),
      decoration: BoxDecoration(color: scheme.primary.withValues(alpha: 0.08), borderRadius: BorderRadius.circular(999)),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          _roundButton(scheme, Icons.remove_rounded, it.perPersonMeal > step ? () => setState(() => it.perPersonMeal -= step) : null, 'Giảm'),
          ConstrainedBox(
            constraints: const BoxConstraints(minWidth: 58),
            child: Text(
              GroceryUnits.amount(it.perPersonMeal, it.unit).replaceAll('quả/cái', p?.group == 'egg' ? 'quả' : 'cái'),
              textAlign: TextAlign.center,
              maxLines: 1,
              style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 13),
            ),
          ),
          _roundButton(scheme, Icons.add_rounded, () => setState(() => it.perPersonMeal += step), 'Tăng'),
        ],
      ),
    );
    return Padding(
      key: ValueKey('tpl-${it.productKey}'),
      padding: const EdgeInsets.symmetric(vertical: 6),
      child: AnimatedOpacity(
        duration: Motion.d(context, const Duration(milliseconds: 200)),
        opacity: have ? 0.55 : 1,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.end,
          children: [
            Row(
              children: [
                Container(
                  width: 40,
                  height: 40,
                  decoration: BoxDecoration(color: color.withValues(alpha: 0.14), borderRadius: BorderRadius.circular(12)),
                  child: Icon(icon, color: color, size: 22),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        p?.name ?? it.productKey,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(fontWeight: FontWeight.w700, decoration: have ? TextDecoration.lineThrough : null),
                      ),
                      const SizedBox(height: 4),
                      Wrap(
                        spacing: 4,
                        runSpacing: 4,
                        children: [
                          _tag(
                            scheme,
                            req ? 'Bắt buộc' : 'Không bắt buộc',
                            req,
                            AppColors.warning,
                            // Món mặc định bắt buộc thì luôn bắt buộc; món tuỳ chọn chạm để chuyển
                            it.optional ? () => setState(() => req ? _required.remove(it.productKey) : _required.add(it.productKey)) : null,
                          ),
                          _tag(
                            scheme,
                            have ? 'Đã có ở nhà' : 'Có ở nhà?',
                            have,
                            AppColors.income,
                            () => setState(() => have ? _pantry.remove(it.productKey) : _pantry.add(it.productKey)),
                          ),
                        ],
                      ),
                    ],
                  ),
                ),
                const SizedBox(width: 6),
                if (!have && !stacked) qty,
                IconButton(
                  tooltip: 'Bỏ món',
                  visualDensity: VisualDensity.compact,
                  onPressed: () => setState(() {
                    _items.removeAt(index);
                    _required.remove(it.productKey);
                    _locked.remove(it.productKey);
                  }),
                  icon: Icon(Icons.close_rounded, size: 18, color: scheme.onSurfaceVariant),
                ),
              ],
            ),
            if (!have && stacked) Padding(padding: const EdgeInsets.only(top: 6), child: qty),
          ],
        ),
      ),
    );
  }

  // ---- 3. Tuỳ chọn thêm: dự phòng + đồ đã có ở nhà (ngoài danh sách món) ----
  Widget _moreCard(ColorScheme scheme) {
    final cfg = _config!;
    final muted = TextStyle(fontSize: 12.5, color: scheme.onSurfaceVariant);
    final listed = {for (final i in _items) i.productKey};
    final extraPantry = _pantry.where((k) => !listed.contains(k)).map((k) => cfg.product(k)?.name ?? k).toList();
    return AppCard(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 4),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          InkWell(
            borderRadius: BorderRadius.circular(12),
            onTap: () => setState(() => _options = !_options),
            child: Padding(
              padding: const EdgeInsets.symmetric(vertical: 10),
              child: Row(
                children: [
                  Icon(Icons.tune_rounded, size: 20, color: scheme.primary),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        const Text('Tuỳ chọn thêm', style: TextStyle(fontWeight: FontWeight.w700)),
                        Text(
                          'Dự phòng $_reserve%${extraPantry.isEmpty ? '' : ' · đã có: ${extraPantry.join(', ')}'}',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: muted,
                        ),
                      ],
                    ),
                  ),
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
            child: !_options
                ? const SizedBox(width: double.infinity)
                : Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Row(
                        children: [
                          const Expanded(child: Text('Dự phòng')),
                          Text('$_reserve% · ${vnd(parseAmount(_budget.text) * _reserve / 100)}', style: const TextStyle(fontWeight: FontWeight.w700)),
                        ],
                      ),
                      Slider(value: _reserve.toDouble(), max: 30, divisions: 30, label: '$_reserve%', onChanged: (v) => setState(() => _reserve = v.round())),
                      Text('Đã có ở nhà (không mua)', style: muted.copyWith(fontWeight: FontWeight.w700)),
                      const SizedBox(height: 6),
                      Wrap(
                        spacing: 6,
                        runSpacing: 6,
                        children: [
                          for (final p in cfg.products)
                            _quickChip(
                              scheme,
                              p.name,
                              _pantry.contains(p.key),
                              () => setState(() => _pantry.contains(p.key) ? _pantry.remove(p.key) : _pantry.add(p.key)),
                            ),
                        ],
                      ),
                      const SizedBox(height: 12),
                    ],
                  ),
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
          Row(
            children: [
              Container(
                width: 40,
                height: 40,
                decoration: BoxDecoration(color: scheme.primary.withValues(alpha: 0.12), borderRadius: BorderRadius.circular(12)),
                child: Icon(Icons.storefront_rounded, color: scheme.primary, size: 22),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(b.storeName, style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w800)),
                    Text(b.sourceName, style: muted),
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: 8),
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
          const SizedBox(height: 8),
          // Thanh dùng ngân sách: chạy một lần khi giỏ hiện (không lặp lại khi cuộn)
          ClipRRect(
            borderRadius: BorderRadius.circular(999),
            child: TweenAnimationBuilder<double>(
              tween: Tween(begin: 0, end: (_result == null || _result!.budget <= 0 ? 0 : b.estimateTotal / _result!.budget).clamp(0, 1).toDouble()),
              duration: Motion.d(context, const Duration(milliseconds: 600)),
              curve: Curves.easeOutCubic,
              builder: (_, v, _) => LinearProgressIndicator(
                value: v,
                minHeight: 8,
                backgroundColor: scheme.primary.withValues(alpha: 0.10),
                color: over ? scheme.error : (v > 0.9 ? AppColors.warning : AppColors.income),
              ),
            ),
          ),
          const SizedBox(height: 6),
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
