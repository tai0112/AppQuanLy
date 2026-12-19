import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../core/format.dart';
import '../core/motion.dart';
import '../core/theme.dart';
import '../core/ui.dart';
import '../data/gold_holdings.dart';
import '../data/market.dart';
import '../data/net_worth.dart';
import '../providers.dart';
import 'common.dart';
import 'registry.dart';

const _mask = '••••••';

/// Tài sản ròng → Cài đặt → Vàng, trang sức. Công tắc "Tính vàng vào tài sản ròng" (xem trước trước / sau, chỉ áp dụng khi Lưu)
/// và "Hiện vàng trên Tổng quan" (độc lập — chỉ trình bày).
Future<void> showGoldNetWorthSettings(BuildContext context) => showModalBottomSheet<void>(
  context: context,
  isScrollControlled: true,
  useSafeArea: true,
  sheetAnimationStyle: kSheetAnim,
  builder: (_) => const _GoldSettingsSheet(),
);

class _GoldSettingsSheet extends ConsumerStatefulWidget {
  const _GoldSettingsSheet();

  @override
  ConsumerState<_GoldSettingsSheet> createState() => _GoldSettingsSheetState();
}

class _GoldSettingsSheetState extends ConsumerState<_GoldSettingsSheet> {
  late final NetWorthOptions _orig = NetWorthOptions.of(ref.read(storeProvider));
  late bool _include = _orig.includeGoldInNetWorth;
  late bool _show = HomeLayout.of(ref.read(storeProvider)).balanceCard.gold;

  void _save() {
    final store = ref.read(storeProvider);
    // Đọc lại lúc lưu để không đè thay đổi khác vừa đồng bộ về.
    final o = NetWorthOptions.of(store);
    if (o.includeGoldInNetWorth != _include) o.copyWith(includeGoldInNetWorth: _include).save(store);
    final home = HomeLayout.of(store);
    if (home.balanceCard.gold != _show) home.copyWith(balanceCard: home.balanceCard.copyWith(gold: _show)).save(store);
    Haptic.mediumImpact();
    Navigator.pop(context);
  }

  @override
  Widget build(BuildContext context) {
    final f = ref.watch(financeProvider);
    final store = ref.watch(storeProvider);
    final hide = HomeLayout.of(store).hideMoney;
    final scheme = Theme.of(context).colorScheme;
    final before = f.netWorth;
    final draft = NetWorthOptions.of(store).copyWith(includeGoldInNetWorth: _include);
    final after = draft.includeGoldInNetWorth == NetWorthOptions.of(store).includeGoldInNetWorth ? before : NetWorthCalculator.compute(f, options: draft);
    final gold = GoldHoldings.of(f, result: after, options: draft);
    final deselected = gold.lots.where((l) => !l.item.includeInTotal).length;
    String money(double v) => hide ? _mask : f.money(v);
    final muted = TextStyle(color: scheme.onSurfaceVariant, fontSize: 12.5);

    return FormSheetBody(
      dirty: () => '$_include|$_show',
      dirtyMessage: 'Cài đặt vàng chưa được lưu.',
      padding: const EdgeInsets.fromLTRB(20, 8, 20, 24),
      action: FormSaveButton(label: 'Lưu', onPressed: _save),
      children: [
        Row(
          children: [
            const Expanded(
              child: Text('Vàng, trang sức', style: TextStyle(fontSize: 20, fontWeight: FontWeight.w800)),
            ),
            IconButton(tooltip: 'Huỷ', onPressed: () => Navigator.maybePop(context), icon: const Icon(Icons.close_rounded)),
          ],
        ),
        Text('Cài đặt tài sản ròng', style: muted),
        const SizedBox(height: 8),
        SwitchListTile(
          contentPadding: EdgeInsets.zero,
          title: const Text('Tính vàng vào tài sản ròng'),
          subtitle: Text(
            _include
                ? 'Chỉ tính các món đang chọn "Tính vào tài sản ròng", theo lần định giá mới nhất.'
                : 'Loại cả nhóm Vàng, trang sức (kể cả lô mới) khỏi tổng. Giá vốn, giá trị và lãi/lỗ vẫn được theo dõi riêng.',
            style: const TextStyle(fontSize: 12),
          ),
          value: _include,
          onChanged: (v) => setState(() => _include = v),
        ),
        if (!_include && deselected > 0)
          Text('$deselected món đang bỏ chọn riêng — lựa chọn đó vẫn có hiệu lực khi bật lại.', style: muted)
        else if (_include && deselected > 0)
          Text('$deselected món đang bỏ chọn riêng nên vẫn không tính.', style: muted),
        const SizedBox(height: 10),
        AppCard(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text('Xem trước', style: muted),
              const SizedBox(height: 6),
              _kv('Tài sản ròng hiện tại', money(before.netWorth)),
              _kv('Sau khi lưu', money(after.netWorth), bold: true),
              _kv('Vàng được tính', money(gold.counted)),
              if (gold.trackedLots.isNotEmpty) _kv('Vàng theo dõi riêng', money(gold.tracked)),
              const SizedBox(height: 4),
              Text('Đổi chế độ không sửa số dư, giao dịch, giá vốn hay lịch sử định giá, và không được ghi thành lãi/lỗ.', style: muted),
            ],
          ),
        ),
        const SizedBox(height: 8),
        SwitchListTile(
          contentPadding: EdgeInsets.zero,
          title: const Text('Hiện vàng trên Tổng quan'),
          subtitle: Text(
            !_include && _show ? 'Hiện ở phần "Theo dõi riêng" với giá trị, lãi/lỗ và lịch sử.' : 'Chỉ ẩn / hiện dòng trên thẻ số dư, không đổi tổng.',
            style: const TextStyle(fontSize: 12),
          ),
          value: _show,
          onChanged: (v) => setState(() => _show = v),
        ),
      ],
    );
  }

  Widget _kv(String k, String v, {bool bold = false}) => Padding(
    padding: const EdgeInsets.symmetric(vertical: 3),
    child: Row(
      children: [
        Expanded(child: Text(k)),
        Flexible(
          child: Text(
            v,
            textAlign: TextAlign.right,
            style: TextStyle(fontWeight: bold ? FontWeight.w800 : FontWeight.w600),
          ),
        ),
      ],
    ),
  );
}

/// Bản nháp giá vốn (form tạo vàng mới / bổ sung / sửa vốn): nhập tổng hoá đơn (đã gồm phí) hoặc đơn giá + phí chưa gồm trong giá.
class GoldCostDraft {
  GoldCostDraft({GoldCost? initial, required this.currency})
    : quantity = TextEditingController(text: initial == null ? '' : _qtyText(initial.quantity)),
      total = TextEditingController(text: initial == null || initial.mode == GoldCost.modeUnit ? '' : amountText(initial.total)),
      unitPrice = TextEditingController(text: initial?.unitPrice == null ? '' : amountText(initial!.unitPrice)),
      fee = TextEditingController(text: initial?.fee == null ? '' : amountText(initial!.fee)),
      unit = initial?.unit ?? 'chi',
      priceUnit = initial?.priceUnit ?? initial?.unit ?? 'chi',
      mode = initial?.mode ?? GoldCost.modeTotal,
      purchaseDate = initial?.purchaseDate;

  final TextEditingController quantity, total, unitPrice, fee;
  String unit, priceUnit, mode;
  DateTime? purchaseDate;
  String currency;

  static String _qtyText(double v) => v == v.roundToDouble() ? v.toStringAsFixed(0) : v.toString().replaceAll('.', ',');

  List<TextEditingController> get controllers => [quantity, total, unitPrice, fee];
  String get signature => [quantity.text, total.text, unitPrice.text, fee.text, unit, priceUnit, mode, purchaseDate].join('|');

  double? get qty => double.tryParse(quantity.text.trim().replaceAll(',', '.'));
  double? _amount(TextEditingController c) => c.text.trim().isEmpty ? null : parseAmount(c.text);

  /// Tổng vốn đang nhập (xem trước ngay). null = chưa đủ / sai.
  double? get computedTotal {
    if (mode == GoldCost.modeTotal) return _amount(total);
    final p = _amount(unitPrice), q = qty;
    if (p == null || q == null || p <= 0 || q <= 0) return null;
    return GoldCost.totalFromUnit(unitPrice: p, priceUnit: priceUnit, quantity: q, qtyUnit: unit, fee: _amount(fee) ?? 0);
  }

  String? validate() {
    if (mode == GoldCost.modeUnit && (_amount(unitPrice) ?? 0) <= 0) return 'Nhập đơn giá mua lớn hơn 0';
    if (mode == GoldCost.modeUnit && (_amount(fee) ?? 0) < 0) return 'Phí không được âm';
    return GoldCost.validate(total: computedTotal, quantity: qty, unit: unit, purchaseDate: purchaseDate);
  }

  GoldCost build() => GoldCost(
    total: computedTotal!,
    quantity: qty!,
    unit: unit,
    mode: mode,
    unitPrice: mode == GoldCost.modeUnit ? _amount(unitPrice) : null,
    priceUnit: mode == GoldCost.modeUnit ? priceUnit : null,
    fee: mode == GoldCost.modeUnit ? (_amount(fee) ?? 0) : null,
    currency: currency,
    purchaseDate: purchaseDate,
  );

  void dispose() {
    for (final c in controllers) {
      c.dispose();
    }
  }
}

/// Các ô nhập giá vốn — "Giá bạn đã mua" (không bao giờ tự điền giá cửa hàng mua lại).
class GoldCostEditor extends StatelessWidget {
  const GoldCostEditor({super.key, required this.draft, required this.onChanged, required this.money});
  final GoldCostDraft draft;
  final VoidCallback onChanged;
  final String Function(double) money;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final d = draft;
    final total = d.computedTotal;
    final unitSeg = SegmentTabs<String>(
      value: d.unit,
      values: GoldMath.units,
      labels: [for (final u in GoldMath.units) marketUnitLabel(u)],
      icons: const [Icons.scale_rounded, Icons.scale_outlined, Icons.grain_rounded],
      height: 44,
      onChanged: (u) {
        d.unit = u;
        onChanged();
      },
    );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        FieldPair(
          crossAxisAlignment: CrossAxisAlignment.center,
          minWidth: 300,
          first: TextField(
            controller: d.quantity,
            keyboardType: const TextInputType.numberWithOptions(decimal: true),
            decoration: const InputDecoration(labelText: 'Khối lượng đã mua'),
            onChanged: (_) => onChanged(),
          ),
          second: unitSeg,
        ),
        const SizedBox(height: FormTokens.fieldGap),
        SegmentedButton<String>(
          segments: const [
            ButtonSegment(value: GoldCost.modeTotal, label: Text('Tổng hoá đơn')),
            ButtonSegment(value: GoldCost.modeUnit, label: Text('Đơn giá + phí')),
          ],
          selected: {d.mode},
          onSelectionChanged: (s) {
            d.mode = s.first;
            onChanged();
          },
        ),
        const SizedBox(height: FormTokens.fieldGap),
        if (d.mode == GoldCost.modeTotal)
          AmountField(controller: d.total, suffix: d.currency, label: 'Giá bạn đã mua (tổng đã trả, gồm phí)')
        else ...[
          FieldPair(
            crossAxisAlignment: CrossAxisAlignment.center,
            minWidth: 300,
            first: AmountField(controller: d.unitPrice, suffix: d.currency, label: 'Đơn giá mua / ${marketUnitLabel(d.priceUnit)}'),
            second: SegmentTabs<String>(
              value: d.priceUnit,
              values: GoldMath.units,
              labels: [for (final u in GoldMath.units) '/${marketUnitLabel(u)}'],
              icons: const [Icons.sell_rounded, Icons.sell_outlined, Icons.grain_rounded],
              height: 44,
              onChanged: (u) {
                d.priceUnit = u;
                onChanged();
              },
            ),
          ),
          const SizedBox(height: FormTokens.fieldGap),
          AmountField(controller: d.fee, suffix: d.currency, label: 'Tiền công / phí chưa gồm trong giá (tuỳ chọn)'),
        ],
        const SizedBox(height: 8),
        ListTile(
          contentPadding: EdgeInsets.zero,
          leading: const Icon(Icons.event_rounded),
          title: const Text('Ngày mua (nếu biết)'),
          trailing: Text(d.purchaseDate == null ? 'Chưa chọn' : Fmt.date(d.purchaseDate!), style: const TextStyle(fontWeight: FontWeight.w700)),
          onTap: () async {
            final v = await pickDateTime(context, d.purchaseDate ?? DateTime.now(), withTime: false, lastDate: DateTime.now(), title: 'Ngày mua');
            if (v != null) {
              d.purchaseDate = v;
              onChanged();
            }
          },
        ),
        AnimatedSwitcher(
          duration: const Duration(milliseconds: 200),
          child: Text(
            total == null ? 'Tổng vốn: chưa đủ thông tin' : 'Tổng vốn: ${money(total)}',
            key: ValueKey(total),
            style: TextStyle(fontWeight: FontWeight.w800, color: total == null ? scheme.onSurfaceVariant : scheme.onSurface),
          ),
        ),
        Text(
          d.mode == GoldCost.modeTotal ? 'Tổng hoá đơn đã gồm tiền công và phí.' : 'Đơn giá × khối lượng + phí chưa gồm trong giá (cộng một lần).',
          style: TextStyle(fontSize: 12, color: scheme.onSurfaceVariant),
        ),
      ],
    );
  }
}

/// Bổ sung / sửa giá vốn một lô — thao tác riêng, hỏi xác nhận, không đổi định giá hay lịch sử.
Future<void> showGoldCostSheet(BuildContext context, WidgetRef ref, NwItem item) {
  final existing = item.cost;
  final draft = GoldCostDraft(initial: existing, currency: item.currencyCode);
  final hide = HomeLayout.of(ref.read(storeProvider)).hideMoney;
  final f = ref.read(financeProvider);
  String money(double v) => hide ? _mask : f.money(v, item.currencyCode);
  return showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    sheetAnimationStyle: kSheetAnim,
    builder: (ctx) => StatefulBuilder(
      builder: (ctx, set) => FormSheetBody(
        dirty: () => draft.signature,
        listen: draft.controllers,
        dirtyMessage: 'Giá mua chưa được lưu.',
        padding: const EdgeInsets.fromLTRB(20, 8, 20, 24),
        action: FormSaveButton(
          label: existing == null ? 'Lưu giá mua' : 'Sửa giá mua',
          onPressed: () async {
            final err = draft.validate();
            if (err != null) return showToast(ctx, err, error: true);
            final cost = draft.build();
            if (existing != null &&
                !await confirm(
                  ctx,
                  'Sửa giá bạn đã mua?',
                  message: 'Từ ${money(existing.total)} thành ${money(cost.total)}. Lịch sử định giá giữ nguyên; lãi/lỗ sẽ tính lại theo vốn mới.',
                  ok: 'Sửa',
                )) {
              return;
            }
            NetWorthActions.setGoldCost(ref.read(storeProvider), item.id, cost);
            Haptic.mediumImpact();
            if (ctx.mounted) Navigator.pop(ctx);
          },
        ),
        children: [
          Row(
            children: [
              Expanded(
                child: Text(existing == null ? 'Bổ sung giá mua' : 'Sửa giá mua', style: const TextStyle(fontSize: 20, fontWeight: FontWeight.w800)),
              ),
              IconButton(tooltip: 'Đóng', onPressed: () => Navigator.maybePop(ctx), icon: const Icon(Icons.close_rounded)),
            ],
          ),
          Text(item.name, style: TextStyle(color: Theme.of(ctx).colorScheme.onSurfaceVariant)),
          const SizedBox(height: 12),
          GoldCostEditor(draft: draft, onChanged: () => set(() {}), money: money),
        ],
      ),
    ),
  ).whenComplete(draft.dispose);
}

/// Khối giá vốn / lãi lỗ trên màn chi tiết một lô vàng.
class GoldLotSection extends ConsumerWidget {
  const GoldLotSection({super.key, required this.item, required this.canEdit, required this.hide});
  final NwItem item;
  final bool canEdit;
  final bool hide;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final f = ref.watch(financeProvider);
    final scheme = Theme.of(context).colorScheme;
    final lot = GoldHoldings.of(f).lots.where((l) => l.item.id == item.id).firstOrNull;
    if (lot == null) return const SizedBox.shrink();
    final c = item.cost;
    String money(double v) => hide ? _mask : f.money(v, item.currencyCode);
    final muted = TextStyle(color: scheme.onSurfaceVariant, fontSize: 12.5);
    final pnl = lot.pnl;
    final pnlColor = pnl == null
        ? null
        : switch (pnl.kind) {
            GoldPnlKind.profit => AppColors.income,
            GoldPnlKind.loss => AppColors.expense,
            GoldPnlKind.breakEven => scheme.onSurface,
          };
    Widget kv(String k, String v, {Color? color, bool bold = false}) => Padding(
      padding: const EdgeInsets.symmetric(vertical: 4),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Expanded(child: Text(k)),
          const SizedBox(width: 8),
          Flexible(
            child: Text(
              v,
              textAlign: TextAlign.right,
              style: TextStyle(fontWeight: bold ? FontWeight.w800 : FontWeight.w600, color: color),
            ),
          ),
        ],
      ),
    );
    final last = lot.lastValuation;
    return AppCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              const Expanded(
                child: Text('Giá vốn & lãi/lỗ ước tính', style: TextStyle(fontWeight: FontWeight.w800)),
              ),
              if (canEdit) TextButton(onPressed: () => showGoldCostSheet(context, ref, item), child: Text(c == null ? 'Bổ sung giá mua' : 'Sửa giá mua')),
            ],
          ),
          if (c == null) ...[
            kv('Giá bạn đã mua', 'Chưa có giá mua'),
            Text('Thêm giá mua để xem lãi/lỗ. Không coi vốn bằng 0.', style: muted),
          ] else ...[
            kv('Khối lượng', '${GoldCostDraft._qtyText(c.quantity)} ${marketUnitLabel(c.unit)}'),
            kv('Giá bạn đã mua', money(c.total)),
            if (c.mode == GoldCost.modeUnit && c.unitPrice != null)
              Text(
                '${hide ? _mask : f.money(c.unitPrice!, item.currencyCode)}/${marketUnitLabel(c.priceUnit ?? c.unit)}'
                '${(c.fee ?? 0) > 0 ? ' + phí ${money(c.fee!)}' : ''}',
                style: muted,
              ),
            if (c.purchaseDate != null) kv('Ngày mua', Fmt.date(c.purchaseDate!)),
          ],
          const Divider(height: 18),
          if (lot.provisional) ...[
            kv('Giá trị ghi nhận', money(lot.value)),
            Text('Tạm tính theo giá mua — chưa có định giá bán lại nên chưa tính lãi/lỗ.', style: muted),
          ] else ...[
            kv('Giá cửa hàng mua lại', last == null ? 'Chưa có định giá bán lại' : money(lot.value)),
            if (last != null) Text([Fmt.date(last.date), if (last.note != null) last.note!].join(' · '), style: muted),
            if (pnl != null)
              kv(
                'Lãi/lỗ ước tính',
                hide
                    ? _mask
                    : '${pnl.label} ${pnl.amount > 0 ? '+' : (pnl.amount < 0 ? '−' : '')}${f.money(pnl.amount.abs(), item.currencyCode)} (${goldPercentText(pnl.percent)})',
                color: hide ? null : pnlColor,
                bold: true,
              ),
            if (lot.change != null)
              kv(
                'Biến động so với lần định giá trước',
                hide ? _mask : '${lot.change! > 0 ? '+' : (lot.change! < 0 ? '−' : '')}${f.money(lot.change!.abs(), item.currencyCode)}',
              ),
          ],
          if (!lot.counted) Text('Món này đang theo dõi riêng, không tính vào tài sản ròng.', style: muted),
        ],
      ),
    );
  }
}
