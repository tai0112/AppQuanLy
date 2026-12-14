// Đi chợ theo ngân sách: nhập tiền + khu vực → gợi ý giỏ theo TỪNG cửa hàng (không ghép chi nhánh), giá tham khảo kèm nguồn + thời điểm.
// Màn chính gọn: tiền đi chợ (to, chạm sửa) + chọn nhanh, "Có thể chi · Để dành" (dự phòng làm tròn LÊN như máy chủ), xem trước món
// (chạm mở trình sửa: món, người, bữa, khu vực, dự phòng, bắt buộc, đồ có sẵn), nút Gợi ý dính đáy.
// Mọi thay đổi đầu vào làm kết quả cũ mất hiệu lực (không lưu được giỏ cũ); phản hồi đến muộn của lượt cũ bị bỏ qua.
// Giỏ thu gọn được; mặc định mở giỏ đầu tiên đủ món + vừa ngân sách (theo thứ tự máy chủ). Giỏ thiếu món chỉ hiện "tổng đã biết" —
// phần còn lại là tạm tính, không bao giờ được gắn "rẻ nhất". Đổi sản phẩm qua bảng dưới có chênh lệch giá rồi tính lại.
// Kế hoạch: chạm hàng = đã mua / chưa; nút giá riêng (không đổi trạng thái mua); tạo đúng MỘT giao dịch chi qua form giao dịch sẵn có.
import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../core/format.dart';
import '../core/motion.dart';
import '../core/theme.dart';
import '../core/ui.dart';
import '../data/api.dart';
import '../data/grocery.dart';
import '../data/local_store.dart';
import '../data/models.dart';
import '../providers.dart';
import 'common.dart';
import 'grocery_art.dart';

String vnd(num v) => Fmt.money(v, symbol: 'đ');

/// Dự phòng = làm tròn LÊN budget × % / 100 — đúng quy tắc BasketOptimizer.ReserveOf ở máy chủ.
int groceryReserve(int budget, int percent) => budget <= 0 || percent <= 0 ? 0 : (budget * percent + 99) ~/ 100;

/// "10 quả/cái" → "10 quả" cho trứng / trái cây, "10 cái" cho món khác.
String groceryAmount(double v, String unit, String? group) =>
    GroceryUnits.amount(v, unit).replaceAll('quả/cái', group == 'egg' || group == 'fruit' ? 'quả' : 'cái');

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
  int _lastBudget = 150000;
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
  final Set<String> _expanded = {};
  bool _loading = true, _suggesting = false;
  String? _error;
  SuggestResult? _result;
  int _gen = 0;

  /// Tăng mỗi lần đầu vào đổi → trình sửa (bảng dưới) vẽ lại theo.
  final _rev = ValueNotifier<int>(0);
  final _resultsKey = GlobalKey();

  @override
  void initState() {
    super.initState();
    _budget.addListener(_onBudget);
    unawaited(_load());
  }

  @override
  void dispose() {
    _budget.dispose();
    _rev.dispose();
    super.dispose();
  }

  int get _budgetVnd => parseAmount(_budget.text).round();

  void _onBudget() {
    final v = _budgetVnd;
    if (v == _lastBudget) return;
    _lastBudget = v;
    setState(_invalidate); // vẽ lại: bề rộng số, "Có thể chi", chip đang chọn
  }

  /// Kết quả cũ hết hiệu lực: ẩn giỏ, lượt gợi ý đang chạy (nếu có) bị bỏ qua khi về.
  void _invalidate() {
    if (_result == null && !_suggesting) return;
    _result = null;
    _suggesting = false;
    _gen++;
  }

  /// Đổi một đầu vào (người, bữa, món, khu vực, dự phòng…) → vẽ lại + kết quả cũ mất hiệu lực.
  void _change(VoidCallback fn) {
    setState(() {
      fn();
      _invalidate();
    });
    _rev.value++;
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

  /// Món thật sự cần mua: lượng > 0 và không có sẵn ở nhà.
  List<TemplateItem> get _activeItems => _items.where((i) => !_pantry.contains(i.productKey) && i.perPersonMeal > 0).toList();

  /// [keep] = tính lại sau khi đổi / khoá / bỏ sản phẩm: giữ giỏ đang xem (mờ, không bấm được) tới khi có kết quả mới.
  Future<void> _suggest({bool keep = false}) async {
    FocusScope.of(context).unfocus();
    final budget = _budgetVnd;
    if (budget < 1000) return showToast(context, 'Nhập số tiền định đi chợ', error: true);
    final items = _activeItems;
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
      if (!mounted || gen != _gen) return; // đầu vào đã đổi trong lúc chờ → bỏ phản hồi cũ
      Haptic.lightImpact();
      setState(() {
        _result = r;
        _suggesting = false;
        if (!keep) {
          _expanded
            ..clear()
            ..addAll(r.stores.where((b) => b.complete && b.withinBudget).take(1).map((b) => b.storeId));
        }
      });
    } on ApiException catch (e) {
      if (!mounted || gen != _gen) return;
      setState(() {
        _suggesting = false;
        if (keep) _result = null; // giỏ đang xem đã cũ (vừa đổi / khoá món) → không để lưu nhầm
      });
      showToast(context, e.fieldErrors.values.firstOrNull ?? e.message, error: true);
    }
  }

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

  Future<void> _swap(StoreBasket b, BasketLine line) async {
    final alts = line.alternatives;
    if (alts.isEmpty) return showToast(context, 'Không có lựa chọn khác ở cửa hàng này');
    final pick = await showModalBottomSheet<PackPick>(
      context: context,
      sheetAnimationStyle: kSheetAnim,
      isScrollControlled: true,
      useSafeArea: true,
      builder: (c) => _SwapSheet(line: line, group: _config?.product(line.productKey)?.group),
    );
    if (pick == null || !mounted) return;
    setState(() => _locked[line.productKey] = pick.listingId);
    await _suggest(keep: true);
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
    await _suggest(keep: true);
  }

  Future<void> _save(StoreBasket b) async {
    final r = _result;
    // Chặn lưu giỏ cũ: đang tính lại, hoặc số tiền trên màn đã khác số tiền của kết quả
    if (r == null || _suggesting || r.budget != _budgetVnd) return showToast(context, 'Kết quả đã cũ — bấm Gợi ý để tính lại', error: true);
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
    final idx = r.stores.indexOf(b);
    try {
      final plan = await _api.createPlan({
        'name': 'Đi chợ ${b.storeName}',
        'budgetVnd': r.budget,
        'reservePercent': _reserve,
        'storeId': b.storeId,
        'input': {'people': _people, 'meals': _meals, 'templateKey': _templateKey, 'region': _region},
        'result': (r.raw['stores'] as List)[idx],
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
      title: 'Thêm món',
      items: [for (final p in cfg.products.where((p) => !have.contains(p.key))) (p, p.name, Icons.add_shopping_cart_rounded)],
    );
    if (p == null) return;
    _change(() => _items.add(TemplateItem(productKey: p.key, perPersonMeal: p.baseUnit == GroceryUnits.piece ? 1 : 100, unit: p.baseUnit)));
  }

  String _amount(double v, String unit, String key) => groceryAmount(v, unit, _config?.product(key)?.group ?? groceryGroupOf(key));

  /// Bước tăng / giảm lượng theo đơn vị: cái / bó 1, gam / ml 50.
  static double _step(String unit) => unit == GroceryUnits.gram || unit == GroceryUnits.ml ? 50 : 1;

  bool get _bigText => MediaQuery.textScalerOf(context).scale(14) > 18;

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
            _previewCard(scheme),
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
      // Nút Gợi ý dính đáy: luôn trong tầm tay, chừa vùng an toàn, ẩn khi đang gõ (bàn phím mở)
      bottomNavigationBar: ready ? KeyboardHideable(child: _suggestBar(scheme)) : null,
    );
  }

  Widget _suggestBar(ColorScheme scheme) => Material(
    color: scheme.surface,
    child: SafeArea(
      top: false,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 8, 16, 10),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
              '$_people người · $_meals bữa · ${_activeItems.length} món cần mua',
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

  /// Bề rộng vừa khít số đang nhập (để "đ" đứng ngay sau số); Flexible chặn không vượt khung.
  double _fieldWidth(TextStyle style) {
    final tp = TextPainter(
      text: TextSpan(text: _budget.text.isEmpty ? '0' : _budget.text, style: Theme.of(context).textTheme.bodyLarge!.merge(style)),
      textDirection: TextDirection.ltr,
      textScaler: MediaQuery.textScalerOf(context),
      maxLines: 1,
    )..layout();
    final w = tp.width + 8; // chừa con trỏ
    tp.dispose();
    return w;
  }

  // ---- 1. Tiền đi chợ: số to (chạm để sửa), chọn nhanh, Có thể chi · Để dành ----
  Widget _budgetCard(ColorScheme scheme) {
    final budget = _budgetVnd;
    final reserve = groceryReserve(budget, _reserve);
    final showArt = !_bigText && MediaQuery.sizeOf(context).width >= 340;
    final muted = TextStyle(fontSize: 13, color: scheme.onSurfaceVariant);
    // Chữ phóng to: số tiền vẫn to nhưng tối đa ~56 px hiệu dụng để 9 chữ số còn vừa màn 320 dp
    final amountStyle = TextStyle(
      fontSize: math.min(34, 56 / MediaQuery.textScalerOf(context).scale(1)),
      fontWeight: FontWeight.w800,
      color: scheme.onSurface,
      height: 1.2,
    );
    return AppCard(
      padding: const EdgeInsets.fromLTRB(16, 14, 16, 14),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text('Tiền đi chợ', style: muted.copyWith(fontWeight: FontWeight.w700)),
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              // Số tiền to, "đ" đứng sát ngay sau số; chạm vào số để sửa
              Flexible(
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Flexible(
                      child: SizedBox(
                        width: _fieldWidth(amountStyle),
                        child: TextField(
                          controller: _budget,
                          keyboardType: const TextInputType.numberWithOptions(decimal: true),
                          inputFormatters: const [ThousandsInputFormatter()],
                          style: amountStyle,
                          decoration: const InputDecoration(
                            hintText: '0',
                            filled: false,
                            border: InputBorder.none,
                            enabledBorder: InputBorder.none,
                            focusedBorder: InputBorder.none,
                            isDense: true,
                            contentPadding: EdgeInsets.symmetric(vertical: 6),
                          ),
                        ),
                      ),
                    ),
                    const SizedBox(width: 6),
                    Text(
                      'đ',
                      style: TextStyle(fontSize: 24, fontWeight: FontWeight.w700, color: scheme.onSurfaceVariant),
                    ),
                  ],
                ),
              ),
              if (showArt) ...[const SizedBox(width: 8), const ExcludeSemantics(child: GroceryArt(size: 60))],
            ],
          ),
          const SizedBox(height: 8),
          Wrap(
            spacing: 6,
            runSpacing: 6,
            children: [
              for (final v in const [100000, 150000, 200000, 300000])
                _quickChip(scheme, Fmt.compact(v.toDouble()), budget == v, () => _budget.text = amountText(v)),
            ],
          ),
          const SizedBox(height: 12),
          AnimatedSwitcher(
            duration: Motion.d(context, const Duration(milliseconds: 180)),
            child: Text.rich(
              key: ValueKey('$budget/$_reserve'),
              TextSpan(
                style: muted,
                children: [
                  const TextSpan(text: 'Có thể chi '),
                  TextSpan(
                    text: vnd(budget - reserve),
                    style: TextStyle(fontWeight: FontWeight.w800, color: scheme.onSurface),
                  ),
                  TextSpan(text: ' · Để dành ${vnd(reserve)}'),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _quickChip(ColorScheme scheme, String label, bool selected, VoidCallback onTap, {IconData? icon}) => Pressable(
    onTap: onTap,
    child: AnimatedContainer(
      duration: Motion.d(context, const Duration(milliseconds: 200)),
      curve: Curves.easeOutCubic,
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 7),
      constraints: const BoxConstraints(minHeight: 34),
      decoration: BoxDecoration(color: selected ? scheme.primary : scheme.primary.withValues(alpha: 0.08), borderRadius: BorderRadius.circular(999)),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (icon != null) ...[Icon(icon, size: 15, color: selected ? scheme.onPrimary : scheme.primary), const SizedBox(width: 4)],
          Flexible(
            child: Text(
              label,
              style: TextStyle(fontSize: 13, fontWeight: FontWeight.w700, color: selected ? scheme.onPrimary : scheme.primary),
            ),
          ),
        ],
      ),
    ),
  );

  // ---- 2. Xem trước món: 3 món đầu + "+N"; chạm → trình sửa ----
  Widget _previewCard(ColorScheme scheme) {
    final cfg = _config!;
    final active = _activeItems;
    final muted = TextStyle(fontSize: 12.5, color: scheme.onSurfaceVariant);
    final extra = active.length - 3;
    final pantryNames = _pantry.map((k) => cfg.product(k)?.name ?? k).toList();
    final summary = [
      '$_people người · $_meals bữa',
      _region ?? 'Mọi khu vực',
      'dự phòng $_reserve%',
      if (pantryNames.isNotEmpty) 'đã có: ${pantryNames.join(', ')}',
    ].join(' · ');
    return AppCard(
      onTap: _openEditor,
      padding: const EdgeInsets.fromLTRB(16, 12, 12, 14),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              const Expanded(
                child: Text('Món cần mua', style: TextStyle(fontSize: 16, fontWeight: FontWeight.w800)),
              ),
              Text(
                'Sửa',
                style: TextStyle(color: scheme.primary, fontWeight: FontWeight.w700),
              ),
              Icon(Icons.chevron_right_rounded, color: scheme.primary),
            ],
          ),
          const SizedBox(height: 10),
          if (active.isEmpty)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 6),
              child: Text('Chưa có món nào — chạm để thêm', style: muted),
            )
          else
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                for (final it in active.take(3))
                  Expanded(
                    child: Column(
                      children: [
                        GroceryThumb(productKey: it.productKey, group: cfg.product(it.productKey)?.group, size: 48, label: cfg.product(it.productKey)?.name),
                        const SizedBox(height: 4),
                        Text(
                          cfg.product(it.productKey)?.name ?? it.productKey,
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          textAlign: TextAlign.center,
                          style: const TextStyle(fontSize: 12.5, fontWeight: FontWeight.w600),
                        ),
                      ],
                    ),
                  ),
                if (extra > 0)
                  Expanded(
                    child: Column(
                      children: [
                        Container(
                          width: 48,
                          height: 48,
                          alignment: Alignment.center,
                          decoration: BoxDecoration(color: scheme.primary.withValues(alpha: 0.10), borderRadius: BorderRadius.circular(12.5)),
                          child: Text(
                            '+$extra',
                            style: TextStyle(fontWeight: FontWeight.w800, color: scheme.primary),
                          ),
                        ),
                        const SizedBox(height: 4),
                        Text('món khác', maxLines: 1, overflow: TextOverflow.ellipsis, style: muted),
                      ],
                    ),
                  ),
              ],
            ),
          const SizedBox(height: 10),
          Text(summary, style: muted),
        ],
      ),
    );
  }

  // ---- Trình sửa nhu cầu (bảng dưới): người, bữa, khu vực, mẫu, món, bắt buộc, dự phòng, đồ có sẵn ----
  Future<void> _openEditor() async {
    final cfg = _config;
    if (cfg == null) return;
    await showModalBottomSheet<void>(
      context: context,
      sheetAnimationStyle: kSheetAnim,
      isScrollControlled: true,
      useSafeArea: true,
      builder: (c) => DraggableScrollableSheet(
        expand: false,
        initialChildSize: 0.85,
        minChildSize: 0.4,
        maxChildSize: 0.95,
        builder: (c, scroll) => ValueListenableBuilder<int>(valueListenable: _rev, builder: (c, _, _) => _editorBody(c, cfg, scroll)),
      ),
    );
  }

  Widget _editorBody(BuildContext sheet, GroceryConfig cfg, ScrollController scroll) {
    final scheme = Theme.of(sheet).colorScheme;
    final muted = TextStyle(fontSize: 12.5, color: scheme.onSurfaceVariant);
    final label = TextStyle(fontSize: 13, fontWeight: FontWeight.w800, color: scheme.onSurfaceVariant);
    final note = cfg.templates.where((t) => t.key == _templateKey).firstOrNull?.note;
    final listed = {for (final i in _items) i.productKey};
    final narrow = _bigText || MediaQuery.sizeOf(sheet).width < 360;
    final people = _pillStepper(
      scheme,
      Icons.groups_rounded,
      '$_people người',
      _people > 1 ? () => _change(() => _people--) : null,
      _people < 20 ? () => _change(() => _people++) : null,
    );
    final meals = _pillStepper(
      scheme,
      Icons.restaurant_rounded,
      '$_meals bữa',
      _meals > 1 ? () => _change(() => _meals--) : null,
      _meals < 21 ? () => _change(() => _meals++) : null,
    );
    return ListView(
      controller: scroll,
      padding: EdgeInsets.fromLTRB(16, 4, 16, 24 + MediaQuery.viewInsetsOf(sheet).bottom),
      children: [
        Row(
          children: [
            const Expanded(
              child: Text('Sửa nhu cầu', style: TextStyle(fontSize: 18, fontWeight: FontWeight.w800)),
            ),
            FilledButton.tonal(onPressed: () => Navigator.pop(sheet), child: const Text('Xong')),
          ],
        ),
        const SizedBox(height: 12),
        if (narrow) ...[
          people,
          const SizedBox(height: 8),
          meals,
        ] else
          Row(
            children: [
              Expanded(child: people),
              const SizedBox(width: 10),
              Expanded(child: meals),
            ],
          ),
        if (_regions.isNotEmpty) ...[
          const SizedBox(height: 16),
          Text('Khu vực', style: label),
          const SizedBox(height: 6),
          Wrap(
            spacing: 6,
            runSpacing: 6,
            children: [
              _quickChip(scheme, 'Mọi khu vực', _region == null, () => _change(() => _region = null), icon: Icons.place_rounded),
              for (final r in _regions) _quickChip(scheme, r, _region == r, () => _change(() => _region = r)),
            ],
          ),
        ],
        if (cfg.templates.length > 1) ...[
          const SizedBox(height: 16),
          Text('Mẫu bữa ăn', style: label),
          const SizedBox(height: 6),
          Wrap(
            spacing: 6,
            runSpacing: 6,
            children: [for (final t in cfg.templates) _quickChip(scheme, t.name, _templateKey == t.key, () => _change(() => _useTemplate(t)))],
          ),
        ],
        const SizedBox(height: 16),
        Wrap(
          spacing: 8,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            Text('Món cần mua', style: label),
            Text('mỗi người · mỗi bữa', style: muted),
          ],
        ),
        if (note != null)
          Padding(
            padding: const EdgeInsets.only(top: 4),
            child: Text(note, style: muted),
          ),
        const SizedBox(height: 4),
        if (_items.isEmpty)
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 12),
            child: Text('Chưa có món nào — bấm "Thêm món"', style: muted),
          ),
        for (final (i, it) in _items.indexed) _itemRow(cfg, i, it, scheme),
        Align(
          alignment: Alignment.centerLeft,
          child: TextButton.icon(onPressed: _addItem, icon: const Icon(Icons.add_rounded), label: const Text('Thêm món')),
        ),
        const SizedBox(height: 8),
        Row(
          children: [
            Expanded(child: Text('Dự phòng', style: label)),
            Text('$_reserve% · ${vnd(groceryReserve(_budgetVnd, _reserve))}', style: const TextStyle(fontWeight: FontWeight.w700)),
          ],
        ),
        Slider(value: _reserve.toDouble(), max: 30, divisions: 30, label: '$_reserve%', onChanged: (v) => _change(() => _reserve = v.round())),
        Text('Đã có ở nhà (không mua)', style: label),
        const SizedBox(height: 6),
        Wrap(
          spacing: 6,
          runSpacing: 6,
          children: [
            for (final p in cfg.products.where((p) => !listed.contains(p.key)))
              _quickChip(scheme, p.name, _pantry.contains(p.key), () => _change(() => _pantry.contains(p.key) ? _pantry.remove(p.key) : _pantry.add(p.key))),
          ],
        ),
      ],
    );
  }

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
    padding: const EdgeInsets.all(4),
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
                child: Text(
                  text,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(fontWeight: FontWeight.w800),
                ),
              ),
            ],
          ),
        ),
        _roundButton(scheme, Icons.add_rounded, inc, 'Tăng'),
      ],
    ),
  );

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

  Widget _itemRow(GroceryConfig cfg, int index, TemplateItem it, ColorScheme scheme) {
    final p = cfg.product(it.productKey);
    final req = !it.optional || _required.contains(it.productKey);
    final have = _pantry.contains(it.productKey);
    final step = _step(it.unit);
    // Chữ lớn / màn hẹp → ô chỉnh lượng xuống dòng riêng (không ép tên món)
    final stacked = _bigText || MediaQuery.sizeOf(context).width < 360;
    final qty = Container(
      padding: const EdgeInsets.all(3),
      decoration: BoxDecoration(color: scheme.primary.withValues(alpha: 0.08), borderRadius: BorderRadius.circular(999)),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          _roundButton(scheme, Icons.remove_rounded, it.perPersonMeal > step ? () => _change(() => it.perPersonMeal -= step) : null, 'Giảm'),
          ConstrainedBox(
            constraints: const BoxConstraints(minWidth: 58),
            child: Text(
              _amount(it.perPersonMeal, it.unit, it.productKey),
              textAlign: TextAlign.center,
              maxLines: 1,
              style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 13),
            ),
          ),
          _roundButton(scheme, Icons.add_rounded, () => _change(() => it.perPersonMeal += step), 'Tăng'),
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
                GroceryThumb(productKey: it.productKey, group: p?.group, size: 44, label: p?.name),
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
                            it.optional ? () => _change(() => req ? _required.remove(it.productKey) : _required.add(it.productKey)) : null,
                          ),
                          _tag(
                            scheme,
                            have ? 'Đã có ở nhà' : 'Có ở nhà?',
                            have,
                            AppColors.income,
                            () => _change(() => have ? _pantry.remove(it.productKey) : _pantry.add(it.productKey)),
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
                  onPressed: () => _change(() {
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

  // ---- 3. Kết quả theo cửa hàng ----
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
    // "Rẻ nhất" chỉ dành cho giỏ ĐỦ món (giỏ thiếu món rẻ vì thiếu, không so được)
    final complete = r.stores.where((b) => b.complete).toList();
    final cheapest = complete.length > 1 ? complete.reduce((a, b) => b.estimateTotal < a.estimateTotal ? b : a).storeId : null;
    return AnimatedOpacity(
      key: ValueKey(r.computedAt),
      duration: Motion.d(context, const Duration(milliseconds: 180)),
      opacity: _suggesting ? 0.5 : 1,
      child: IgnorePointer(
        ignoring: _suggesting,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            const SizedBox(height: 16),
            Text(
              'Giới hạn chi ${vnd(r.budget - r.reserve)} (để dành ${vnd(r.reserve)}) · ${r.people} người × ${r.meals} bữa'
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
            for (final b in r.stores) Padding(padding: const EdgeInsets.only(top: 12), child: _storeCard(r, b, b.storeId == cheapest, scheme, muted)),
          ],
        ),
      ),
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

  Widget _storeCard(SuggestResult r, StoreBasket b, bool cheapest, ColorScheme scheme, TextStyle muted) {
    final open = _expanded.contains(b.storeId);
    final limit = r.budget - r.reserve;
    final over = b.remaining < 0;
    final priced = b.lines.where((l) => !l.missing).length;
    final missingNames = b.lines.where((l) => l.missing && l.required).map((l) => l.name).toList();
    // Giỏ thiếu món: số "còn" chỉ là tạm tính (chưa gồm món thiếu) → màu trung tính, không xanh "còn dư"
    final headline = b.complete
        ? Text.rich(
            TextSpan(
              children: [
                TextSpan(
                  text: vnd(b.estimateTotal),
                  style: const TextStyle(fontWeight: FontWeight.w800),
                ),
                TextSpan(
                  text: over ? ' · vượt ${vnd(-b.remaining)}' : ' · còn ${vnd(b.remaining)}',
                  style: TextStyle(fontWeight: FontWeight.w700, color: over ? scheme.error : AppColors.income),
                ),
              ],
            ),
          )
        : Text.rich(
            TextSpan(
              children: [
                const TextSpan(text: 'Tổng đã biết '),
                TextSpan(
                  text: vnd(b.estimateTotal),
                  style: const TextStyle(fontWeight: FontWeight.w800),
                ),
              ],
            ),
          );
    return AppCard(
      padding: EdgeInsets.zero,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          InkWell(
            borderRadius: BorderRadius.circular(16),
            onTap: () => setState(() => open ? _expanded.remove(b.storeId) : _expanded.add(b.storeId)),
            child: Padding(
              padding: const EdgeInsets.fromLTRB(16, 14, 8, 12),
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
                            const SizedBox(height: 2),
                            headline,
                          ],
                        ),
                      ),
                      AnimatedRotation(
                        turns: open ? .5 : 0,
                        duration: Motion.d(context, const Duration(milliseconds: 220)),
                        child: Icon(Icons.expand_more_rounded, color: scheme.onSurfaceVariant),
                      ),
                    ],
                  ),
                  const SizedBox(height: 8),
                  Wrap(
                    spacing: 6,
                    runSpacing: 4,
                    children: [
                      b.complete ? _badge('Đủ món', AppColors.income) : _badge('Thiếu ${b.requiredMissing} món', scheme.error),
                      if (cheapest) _badge('Rẻ nhất', scheme.primary),
                      if (b.isReference) _badge('Giá tham khảo', AppColors.warning),
                      if (!b.branchVerified) _badge('Chưa xác minh chi nhánh', AppColors.warning),
                      if (b.maxMeals > 0) _badge('Đủ tối đa ${b.maxMeals} bữa', scheme.primary),
                    ],
                  ),
                ],
              ),
            ),
          ),
          AnimatedSize(
            duration: Motion.d(context, const Duration(milliseconds: 260)),
            curve: Curves.easeOutCubic,
            alignment: Alignment.topCenter,
            child: !open
                ? const SizedBox(width: double.infinity)
                : Padding(
                    padding: const EdgeInsets.fromLTRB(16, 0, 16, 14),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        Text(
                          '${b.branchVerified ? 'Giá tại chi nhánh này' : 'Giá chung của nguồn, chưa xác minh tại chi nhánh'} · $priced/${b.lines.length} món có giá',
                          style: muted,
                        ),
                        const SizedBox(height: 10),
                        if (b.complete)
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
                          )
                        else ...[
                          Text(
                            'Thiếu giá: ${missingNames.join(', ')}',
                            style: TextStyle(color: scheme.error, fontWeight: FontWeight.w700),
                          ),
                          const SizedBox(height: 2),
                          Text('Còn tạm tính ${vnd(b.remaining)} — chưa gồm món thiếu, chưa phải tiền dư thật.', style: muted),
                        ],
                        const SizedBox(height: 8),
                        // Thanh so với GIỚI HẠN CHI (ngân sách − dự phòng); chạy một lần khi mở giỏ
                        ClipRRect(
                          borderRadius: BorderRadius.circular(999),
                          child: TweenAnimationBuilder<double>(
                            tween: Tween(begin: 0, end: (limit <= 0 ? 1 : b.estimateTotal / limit).clamp(0, 1).toDouble()),
                            duration: Motion.d(context, const Duration(milliseconds: 600)),
                            curve: Curves.easeOutCubic,
                            builder: (_, v, _) => LinearProgressIndicator(
                              value: v,
                              minHeight: 8,
                              backgroundColor: scheme.primary.withValues(alpha: 0.10),
                              color: !b.complete
                                  ? scheme.outline
                                  : over
                                  ? scheme.error
                                  : (v > 0.9 ? AppColors.warning : AppColors.income),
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
                          child: FilledButton.tonalIcon(
                            onPressed: _suggesting ? null : () => _save(b),
                            icon: const Icon(Icons.playlist_add_check_rounded),
                            label: const Text('Lưu kế hoạch'),
                          ),
                        ),
                      ],
                    ),
                  ),
          ),
        ],
      ),
    );
  }

  Widget _lineRow(StoreBasket b, BasketLine l, ColorScheme scheme, TextStyle muted) {
    final locked = _locked.containsKey(l.productKey);
    final picks = l.picks.map((p) => '${p.packs}× ${p.name}').join(' + ');
    // Chữ phóng to / màn hẹp → giá xuống dưới tên món (không ép cột tên còn vài ký tự)
    final stacked = MediaQuery.textScalerOf(context).scale(14) > 20 || MediaQuery.sizeOf(context).width < 340;
    final cost = Text(vnd(l.cost), style: const TextStyle(fontWeight: FontWeight.w800));
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 6),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          GroceryThumb(
            productKey: l.productKey,
            group: _config?.product(l.productKey)?.group,
            imageUrl: l.picks.length == 1 ? l.picks.first.imageUrl : null, // dòng gộp nhiều gói → minh họa chung
            size: stacked ? 48 : 52,
            label: l.name,
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text('${l.name} · cần ${_amount(l.need, l.unit, l.productKey)}', style: const TextStyle(fontWeight: FontWeight.w700)),
                if (l.missing)
                  Text(l.required ? 'Thiếu giá phù hợp — chưa tính' : 'Không có — bỏ qua (không bắt buộc)', style: muted.copyWith(color: scheme.error))
                else
                  Text(picks, style: muted),
                if (l.estimate) Text('Hàng cân ký — tạm tính, giá thật theo cân', style: muted.copyWith(color: AppColors.warning)),
                for (final n in l.notes.take(2)) Text(n, style: muted),
                if (stacked && !l.missing) Padding(padding: const EdgeInsets.only(top: 2), child: cost),
              ],
            ),
          ),
          if (!l.missing) ...[
            if (!stacked) Padding(padding: const EdgeInsets.only(top: 2), child: cost),
            PopupMenuButton<String>(
              tooltip: 'Tuỳ chọn món',
              icon: Icon(locked ? Icons.lock_rounded : Icons.more_vert_rounded, size: 20),
              onSelected: (v) {
                if (v == 'swap') unawaited(_swap(b, l));
                if (v == 'lock') unawaited(_toggleLock(l));
                if (v == 'skip') {
                  setState(() => _excludedListings.addAll(l.picks.map((p) => p.listingId)));
                  unawaited(_suggest(keep: true));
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

/// Bảng đổi sản phẩm: món đang chọn + các lựa chọn khác ở CÙNG cửa hàng, kèm chênh lệch so với hiện tại.
class _SwapSheet extends StatelessWidget {
  const _SwapSheet({required this.line, this.group});
  final BasketLine line;
  final String? group;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final muted = TextStyle(fontSize: 12.5, color: scheme.onSurfaceVariant);
    final current = line.picks.map((p) => '${p.packs}× ${p.name}').join(' + ');
    Widget row(PackPick? p, {required bool selected}) {
      final diff = p == null ? 0 : p.cost - line.cost;
      return ListTile(
        contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 2),
        leading: GroceryThumb(productKey: line.productKey, group: group, imageUrl: p?.imageUrl, size: 48, label: p?.name ?? line.name),
        title: Text(p == null ? current : '${p.packs}× ${p.name}', maxLines: 2, overflow: TextOverflow.ellipsis),
        subtitle: Text(
          p == null
              ? 'Đang chọn · ${vnd(line.cost)}'
              : '${groceryAmount(p.packQuantity * p.packs, p.unit, group ?? groceryGroupOf(line.productKey))} · ${vnd(p.cost)}',
          style: muted,
        ),
        trailing: selected
            ? Icon(Icons.check_circle_rounded, color: scheme.primary)
            : Text(
                diff == 0 ? 'Bằng giá' : '${diff > 0 ? '+' : '−'}${vnd(diff.abs())}',
                style: TextStyle(fontWeight: FontWeight.w800, color: diff > 0 ? scheme.error : AppColors.income),
              ),
        onTap: p == null ? () => Navigator.pop(context) : () => Navigator.pop(context, p),
      );
    }

    return SafeArea(
      child: ConstrainedBox(
        constraints: BoxConstraints(maxHeight: MediaQuery.sizeOf(context).height * 0.8),
        child: ListView(
          shrinkWrap: true,
          padding: const EdgeInsets.only(bottom: 12),
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 4, 16, 4),
              child: Text('Đổi ${line.name}', style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w800)),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
              child: Text('Cùng cửa hàng · chọn xong sẽ tính lại cả giỏ', style: muted),
            ),
            row(null, selected: true),
            const Divider(height: 1),
            for (final a in line.alternatives) row(a, selected: false),
          ],
        ),
      ),
    );
  }
}

/// Một kế hoạch đã lưu: chạm hàng = đã mua / chưa, nút giá riêng để nhập giá thật, cảnh báo vượt ngân sách, tạo MỘT giao dịch chi.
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

  /// NV03: đang tạo / liên kết giao dịch chi (khoá nút, chống bấm hai lần).
  bool _linking = false;
  bool _autoRetried = false;

  Future<void> _load() async {
    try {
      final p = await _api.plan(widget.id);
      if (mounted) setState(() => _plan = p);
      // Giao dịch đã lưu trên máy nhưng chưa gắn (mất mạng / app bị tắt / mất phản hồi) → tự thử gắn lại MỘT lần.
      if (mounted && !_autoRetried && planTxState(ref.read(storeProvider), p).state == PlanTxState.pendingLink) {
        _autoRetried = true;
        unawaited(_createTransaction(silent: true));
      }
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

  Future<void> _toggle(PlanItem it, bool bought) {
    Haptic.selectionClick();
    return _patch({
      'items': [
        {'id': it.id, 'isBought': bought},
      ],
    });
  }

  Future<void> _editActual(PlanItem it) async {
    final v = await showDialog<int?>(
      context: context,
      builder: (_) => _ActualPriceDialog(item: it),
    );
    if (v == null) return;
    await _patch({
      'items': [
        v < 0 ? {'id': it.id, 'clearActual': true} : {'id': it.id, 'actualVnd': v, 'isBought': true},
      ],
    });
  }

  /// NV03: kế hoạch tạo tối đa MỘT khoản chi. Id giao dịch tất định theo kế hoạch, lưu trên máy trước rồi mới gắn;
  /// gắn lại chỉ gửi đúng id đã lưu. Không tự khớp giao dịch cũ theo tên / số tiền, không xoá giao dịch.
  Future<void> _createTransaction({bool silent = false}) async {
    if (_linking || _plan == null) return;
    setState(() => _linking = true);
    try {
      final store = ref.read(storeProvider);
      var p = _plan!;
      final st = planTxState(store, p);
      if (st.state == PlanTxState.linked) return showToast(context, 'Kế hoạch này đã tạo giao dịch chi');
      if (st.state == PlanTxState.conflict) {
        if (!silent) showToast(context, 'Kế hoạch đã gắn với giao dịch chi khác — kiểm tra để tránh chi trùng', error: true);
        return;
      }
      var txId = st.txId;
      if (txId == null) {
        if (p.transactionId != null) return;
        final amount = p.spent > 0 ? p.spent : p.planned;
        final newId = planNewTxId(store, p.id);
        // NV04: giỏ đi chợ là VND → truyền rõ tiền tệ + ngữ cảnh kế hoạch; form chỉ cho tài khoản VND đang dùng.
        await context.push<Object?>(
          '/tx/edit',
          extra: {
            'type': TxType.expense,
            'amount': amount,
            'note': p.name,
            'categoryName': 'Đi chợ',
            'newId': newId,
            'requireCurrency': 'VND',
            'groceryPlanId': p.id,
          },
        );
        if (!mounted) return;
        // Đã lưu hay chưa xét theo kho trên máy (kể cả "Lưu và nhập tiếp" — form không trả id): huỷ form → không gắn gì.
        if (store.get(E.transactions, newId) == null) return;
        txId = newId;
        p = _plan ?? p;
      }
      final r = await linkPlanTransaction(p, txId, patch: _api.patchPlan, reload: _api.plan);
      if (!mounted) return;
      setState(() => _plan = r.plan);
      if (!silent || r.state != PlanTxState.pendingLink) showToast(context, r.message, error: r.state != PlanTxState.linked);
    } finally {
      if (mounted) setState(() => _linking = false);
    }
  }

  Widget _header(ShoppingPlan p, ColorScheme scheme, TextStyle muted) {
    final bought = p.items.where((i) => i.bought).length;
    // Còn dự chi = giá dự kiến của các món CHƯA mua
    final left = p.items.where((i) => !i.bought).fold<int>(0, (s, i) => s + (i.actual ?? i.estimated ?? 0));
    return AppCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Wrap(
            alignment: WrapAlignment.spaceBetween,
            crossAxisAlignment: WrapCrossAlignment.center,
            spacing: 12,
            runSpacing: 4,
            children: [
              Text('Đã mua $bought/${p.items.length} món', style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w800)),
              Text('Ngân sách ${vnd(p.budget)}', style: muted),
            ],
          ),
          const SizedBox(height: 10),
          ClipRRect(
            borderRadius: BorderRadius.circular(99),
            child: TweenAnimationBuilder<double>(
              tween: Tween(end: p.budget == 0 ? 0 : (p.spent / p.budget).clamp(0, 1).toDouble()),
              duration: Motion.d(context, const Duration(milliseconds: 350)),
              curve: Curves.easeOutCubic,
              builder: (_, v, _) => LinearProgressIndicator(
                value: v,
                minHeight: 8,
                backgroundColor: scheme.primary.withValues(alpha: 0.10),
                color: p.overBudget ? scheme.error : AppColors.income,
              ),
            ),
          ),
          const SizedBox(height: 8),
          Wrap(
            alignment: WrapAlignment.spaceBetween,
            spacing: 12,
            runSpacing: 2,
            children: [
              Text('Đã chi ${vnd(p.spent)}', style: const TextStyle(fontWeight: FontWeight.w800)),
              Text('Còn dự chi ${vnd(left)}', style: const TextStyle(fontWeight: FontWeight.w600)),
            ],
          ),
          const SizedBox(height: 4),
          Text(
            'Dự chi cả giỏ ${vnd(p.planned)}${p.storeName == null ? '' : ' · ${p.storeName}'}'
            '${p.priceSnapshotAt == null ? '' : ' · giá tham khảo lúc ${Fmt.dateTime(p.priceSnapshotAt!)}'}',
            style: muted,
          ),
          if (p.overBudget)
            Padding(
              padding: const EdgeInsets.only(top: 8),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Icon(Icons.warning_amber_rounded, size: 18, color: scheme.error),
                  const SizedBox(width: 6),
                  Expanded(
                    child: Text(
                      'Đã chi + phần còn lại sẽ vượt ngân sách',
                      style: TextStyle(color: scheme.error, fontWeight: FontWeight.w700),
                    ),
                  ),
                ],
              ),
            ),
        ],
      ),
    );
  }

  Widget _itemRow(ShoppingPlan p, PlanItem it, ColorScheme scheme, TextStyle muted) {
    final enabled = !_busy && !p.done;
    final stacked = MediaQuery.textScalerOf(context).scale(14) > 20 || MediaQuery.sizeOf(context).width < 360;
    final price = TextButton.icon(
      onPressed: p.done ? null : () => _editActual(it), // chỉ sửa giá, KHÔNG đổi trạng thái đã mua
      icon: const Icon(Icons.edit_rounded, size: 16),
      label: Text(
        it.actual != null ? vnd(it.actual!) : (it.estimated == null ? 'Nhập giá' : vnd(it.estimated!)),
        style: TextStyle(fontWeight: it.actual != null ? FontWeight.w800 : FontWeight.w500),
      ),
    );
    return Material(
      key: ValueKey(it.id),
      color: Colors.transparent,
      child: InkWell(
        borderRadius: BorderRadius.circular(14),
        onTap: enabled ? () => _toggle(it, !it.bought) : null,
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 6),
          child: Row(
            children: [
              Checkbox(value: it.bought, onChanged: enabled ? (v) => _toggle(it, v == true) : null),
              AnimatedOpacity(
                duration: Motion.d(context, const Duration(milliseconds: 200)),
                opacity: it.bought ? 0.75 : 1,
                child: GroceryThumb(productKey: it.productKey, imageUrl: it.imageUrl, size: 48, label: it.name),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: AnimatedOpacity(
                  duration: Motion.d(context, const Duration(milliseconds: 200)),
                  opacity: it.bought ? 0.6 : 1,
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        it.name,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontWeight: FontWeight.w600,
                          decoration: it.bought ? TextDecoration.lineThrough : null,
                          decorationColor: scheme.onSurfaceVariant.withValues(alpha: 0.6),
                        ),
                      ),
                      Text([?it.packLabel, if (it.isEstimate) 'tạm tính, giá thật theo cân'].join(' · '), style: muted),
                      if (stacked) Align(alignment: Alignment.centerLeft, child: price),
                    ],
                  ),
                ),
              ),
              if (!stacked) price,
            ],
          ),
        ),
      ),
    );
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
                _header(p, scheme, muted),
                const SectionTitle('Danh sách mua'),
                Text('Chạm một món để đánh dấu đã mua · bấm giá để nhập giá thật', style: muted),
                const SizedBox(height: 4),
                for (final it in p.items) _itemRow(p, it, scheme, muted),
                const SizedBox(height: 16),
                ...switch (planTxState(ref.read(storeProvider), p).state) {
                  PlanTxState.linked => [
                    ListTile(
                      leading: const Icon(Icons.receipt_long_rounded, color: AppColors.income),
                      title: const Text('Đã tạo giao dịch chi'),
                      subtitle: Text('Mỗi kế hoạch chỉ tạo một giao dịch', style: muted),
                    ),
                  ],
                  PlanTxState.conflict => [
                    ListTile(
                      leading: const Icon(Icons.warning_amber_rounded, color: AppColors.warning),
                      title: const Text('Kế hoạch đã gắn với giao dịch chi khác'),
                      subtitle: Text('Giao dịch lưu ở máy này vẫn được giữ — kiểm tra trong danh sách giao dịch và xoá bản thừa nếu bị trùng.', style: muted),
                    ),
                  ],
                  PlanTxState.pendingLink => [
                    ListTile(
                      leading: const Icon(Icons.sync_problem_rounded, color: AppColors.warning),
                      title: const Text('Đã lưu giao dịch chi, chưa liên kết'),
                      subtitle: Text('Không tạo thêm khoản chi — chỉ liên kết lại giao dịch đã lưu.', style: muted),
                    ),
                    SizedBox(
                      height: 52,
                      child: FilledButton.tonalIcon(
                        onPressed: _busy || _linking ? null : _createTransaction,
                        icon: const Icon(Icons.link_rounded),
                        label: Text(_linking ? 'Đang liên kết…' : 'Liên kết lại'),
                      ),
                    ),
                  ],
                  PlanTxState.unsaved => [
                    SizedBox(
                      height: 52,
                      child: FilledButton.icon(
                        onPressed: _busy || _linking ? null : _createTransaction,
                        icon: const Icon(Icons.north_east_rounded),
                        label: Text(_linking ? 'Đang xử lý…' : 'Tạo giao dịch chi ${vnd(p.spent > 0 ? p.spent : p.planned)}'),
                      ),
                    ),
                  ],
                },
              ],
            ),
    );
  }
}

/// Hộp nhập giá thật — tự giữ controller (huỷ khi hộp đã đóng hẳn, không phải lúc hiệu ứng đóng còn chạy).
class _ActualPriceDialog extends StatefulWidget {
  const _ActualPriceDialog({required this.item});
  final PlanItem item;

  @override
  State<_ActualPriceDialog> createState() => _ActualPriceDialogState();
}

class _ActualPriceDialogState extends State<_ActualPriceDialog> {
  late final _c = TextEditingController(text: widget.item.actual == null ? '' : amountText(widget.item.actual!));

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: Text(widget.item.name, maxLines: 2, overflow: TextOverflow.ellipsis),
    content: AmountField(controller: _c, label: 'Giá thật đã trả', suffix: 'đ', autofocus: true),
    actions: [
      if (widget.item.actual != null) TextButton(onPressed: () => Navigator.pop(context, -1), child: const Text('Xoá giá thật')),
      TextButton(onPressed: () => Navigator.pop(context), child: const Text('Huỷ')),
      FilledButton(onPressed: () => Navigator.pop(context, parseAmount(_c.text).round()), child: const Text('Lưu')),
    ],
  );
}
