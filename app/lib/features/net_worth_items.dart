import 'package:fl_chart/fl_chart.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../core/format.dart';
import '../core/theme.dart';
import '../core/ui.dart';
import '../data/market.dart';
import '../data/net_worth.dart';
import '../data/session.dart';
import '../providers.dart';
import 'common.dart';
import 'market.dart';
import 'registry.dart';
import '../core/motion.dart';

/// Biểu tượng theo nhóm tài sản / nghĩa vụ nhập tay (hằng số để không phá tree-shake icon).
const nwItemIcons = <int, IconData>{
  1: Icons.diamond_rounded,
  2: Icons.directions_car_rounded,
  3: Icons.home_work_rounded,
  4: Icons.show_chart_rounded,
  5: Icons.payments_rounded,
  9: Icons.category_rounded,
  11: Icons.event_repeat_rounded,
  12: Icons.request_quote_rounded,
  19: Icons.receipt_long_rounded,
};

IconData nwItemIcon(int group) => nwItemIcons[group] ?? Icons.category_rounded;

/// Form thêm / sửa tài sản hoặc nghĩa vụ nhập tay. Trả Id đã lưu (null = huỷ).
Future<String?> showNetWorthItemForm(BuildContext context, WidgetRef ref, {NwItem? item, int kind = NwItemKind.asset}) {
  return showModalBottomSheet<String>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    sheetAnimationStyle: kSheetAnim,
    builder: (_) => _ItemForm(item: item, kind: item?.kind ?? kind),
  );
}

class _ItemForm extends ConsumerStatefulWidget {
  const _ItemForm({required this.item, required this.kind});
  final NwItem? item;
  final int kind;

  @override
  ConsumerState<_ItemForm> createState() => _ItemFormState();
}

class _ItemFormState extends ConsumerState<_ItemForm> {
  late int _kind = widget.kind;
  late int _group = widget.item?.group ?? NwItemGroup.forKind(widget.kind).first.code;
  late final _name = TextEditingController(text: widget.item?.name ?? '');
  late final _value = TextEditingController(text: widget.item == null ? '' : amountText(widget.item!.initialValue));
  late final _note = TextEditingController(text: widget.item?.note ?? '');
  late String _currency = widget.item?.currencyCode ?? ref.read(financeProvider).baseCurrency;
  late bool _include = widget.item?.includeInTotal ?? true;
  List<String> _similar = const [];

  @override
  void initState() {
    super.initState();
    _name.addListener(_checkSimilar);
  }

  @override
  void dispose() {
    _name.dispose();
    _value.dispose();
    _note.dispose();
    super.dispose();
  }

  void _checkSimilar() {
    final s = NetWorthActions.similarNames(ref.read(financeProvider), _name.text, exceptId: widget.item?.id);
    if (s.join() != _similar.join()) setState(() => _similar = s);
  }

  void _save() {
    final store = ref.read(storeProvider);
    final value = _value.text.trim().isEmpty ? null : parseAmount(_value.text);
    final err = NetWorthActions.validateItem(kind: _kind, group: _group, name: _name.text, currencyCode: _currency, initialValue: value);
    if (err != null) return showToast(context, err, error: true);
    final rec = NetWorthActions.saveItem(
      store,
      id: widget.item?.id,
      kind: _kind,
      group: _group,
      name: _name.text,
      currencyCode: _currency,
      initialValue: value,
      includeInTotal: _include,
      note: _note.text,
    );
    Haptic.mediumImpact();
    Navigator.pop(context, rec['id'] as String);
  }

  @override
  Widget build(BuildContext context) {
    final f = ref.watch(financeProvider);
    final scheme = Theme.of(context).colorScheme;
    final editing = widget.item != null;
    final isAsset = _kind == NwItemKind.asset;
    return FormSheetBody(
      padding: const EdgeInsets.fromLTRB(20, 8, 20, 24),
      action: FilledButton(
        style: FilledButton.styleFrom(
          minimumSize: const Size.fromHeight(52),
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
        ),
        onPressed: _save,
        child: Text(editing ? 'Lưu thay đổi' : (isAsset ? 'Thêm tài sản' : 'Thêm nghĩa vụ'), style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 16)),
      ),
      children: [
        Row(
          children: [
            Expanded(
              child: Text(
                editing ? 'Sửa ${isAsset ? 'tài sản' : 'nghĩa vụ'}' : 'Thêm tài sản / nghĩa vụ',
                style: const TextStyle(fontSize: 20, fontWeight: FontWeight.w800),
              ),
            ),
            IconButton(tooltip: 'Đóng', onPressed: () => Navigator.pop(context), icon: const Icon(Icons.close_rounded)),
          ],
        ),
        const SizedBox(height: 12),
        if (!editing) ...[
          SegmentedButton<int>(
            segments: const [
              ButtonSegment(value: NwItemKind.asset, label: Text('Tài sản'), icon: Icon(Icons.trending_up_rounded)),
              ButtonSegment(value: NwItemKind.liability, label: Text('Nghĩa vụ (nợ)'), icon: Icon(Icons.trending_down_rounded)),
            ],
            selected: {_kind},
            onSelectionChanged: (s) => setState(() {
              _kind = s.first;
              _group = NwItemGroup.forKind(_kind).first.code;
            }),
          ),
          const SizedBox(height: 16),
        ],
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            for (final g in NwItemGroup.forKind(_kind))
              ChoiceChip(
                avatar: Icon(nwItemIcon(g.code), size: 18),
                label: Text(g.label),
                selected: _group == g.code,
                onSelected: (_) => setState(() => _group = g.code),
              ),
          ],
        ),
        const SizedBox(height: 16),
        TextField(
          controller: _name,
          textCapitalization: TextCapitalization.sentences,
          maxLength: 200,
          decoration: InputDecoration(labelText: 'Tên', hintText: isAsset ? 'VD: Vàng SJC 2 chỉ, Xe máy Vision' : 'VD: Trả góp điện thoại'),
        ),
        AnimatedSize(
          duration: const Duration(milliseconds: 220),
          curve: Curves.easeOutCubic,
          child: _similar.isEmpty
              ? const SizedBox(width: double.infinity)
              : Container(
                  width: double.infinity,
                  margin: const EdgeInsets.only(bottom: 12),
                  padding: const EdgeInsets.all(12),
                  decoration: BoxDecoration(color: AppColors.warning.withValues(alpha: 0.12), borderRadius: BorderRadius.circular(12)),
                  child: Text(
                    'Có thể trùng với ${_similar.take(3).join(', ')}. Nếu đã có ở đó thì đừng thêm lại để không tính hai lần.',
                    style: const TextStyle(fontSize: 12.5),
                  ),
                ),
        ),
        Row(
          crossAxisAlignment: CrossAxisAlignment.end,
          children: [
            Expanded(
              child: AmountField(controller: _value, label: editing ? 'Giá trị ban đầu' : 'Giá trị hiện tại'),
            ),
            const SizedBox(width: 12),
            DropdownButton<String>(
              value: f.currencies.any((c) => c.code == _currency) ? _currency : null,
              hint: Text(_currency),
              underline: const SizedBox(),
              items: [for (final c in f.currencies) DropdownMenuItem(value: c.code, child: Text(c.code))],
              onChanged: editing && NetWorthItems(f.store).valuationsOf(widget.item!.id).isNotEmpty ? null : (v) => setState(() => _currency = v!),
            ),
          ],
        ),
        if (editing)
          Padding(
            padding: const EdgeInsets.only(top: 6),
            child: Text('Muốn đổi giá trị hiện tại? Dùng "Cập nhật giá trị" để giữ lịch sử.', style: TextStyle(fontSize: 12, color: scheme.onSurfaceVariant)),
          ),
        const SizedBox(height: 12),
        SwitchListTile(
          contentPadding: EdgeInsets.zero,
          value: _include,
          onChanged: (v) => setState(() => _include = v),
          title: const Text('Tính vào tài sản ròng'),
        ),
        TextField(
          controller: _note,
          maxLines: 2,
          decoration: const InputDecoration(labelText: 'Ghi chú (tuỳ chọn)'),
        ),
      ],
    );
  }
}

/// Form "Cập nhật giá trị": mỗi lần là một bản ghi định giá mới (không ghi đè) để giữ lịch sử.
Future<void> showValuationForm(BuildContext context, WidgetRef ref, NwItem item) {
  final value = TextEditingController(text: amountText(NetWorthItems(ref.read(storeProvider)).currentValue(item)));
  final note = TextEditingController();
  var date = DateTime.now();
  return showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    sheetAnimationStyle: kSheetAnim,
    builder: (ctx) => StatefulBuilder(
      builder: (ctx, set) => FormSheetBody(
        padding: const EdgeInsets.fromLTRB(20, 8, 20, 24),
        action: FilledButton(
          style: FilledButton.styleFrom(
            minimumSize: const Size.fromHeight(52),
            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
          ),
          onPressed: () {
            final v = parseAmount(value.text);
            final err = NetWorthActions.validateValuation(value: v, date: date);
            if (err != null) return showToast(ctx, err, error: true);
            NetWorthActions.addValuation(ref.read(storeProvider), itemId: item.id, value: v, date: date, note: note.text);
            Haptic.mediumImpact();
            Navigator.pop(ctx);
          },
          child: const Text('Lưu giá trị', style: TextStyle(fontWeight: FontWeight.w700, fontSize: 16)),
        ),
        children: [
          Row(
            children: [
              Expanded(
                child: Text('Cập nhật giá trị', style: const TextStyle(fontSize: 20, fontWeight: FontWeight.w800)),
              ),
              IconButton(tooltip: 'Đóng', onPressed: () => Navigator.pop(ctx), icon: const Icon(Icons.close_rounded)),
            ],
          ),
          Text(item.name, style: TextStyle(color: Theme.of(ctx).colorScheme.onSurfaceVariant)),
          const SizedBox(height: 16),
          AmountField(controller: value, autofocus: true, suffix: item.currencyCode, label: 'Giá trị'),
          const SizedBox(height: 8),
          ListTile(
            contentPadding: EdgeInsets.zero,
            leading: const Icon(Icons.event_rounded),
            title: const Text('Ngày định giá'),
            trailing: Text(Fmt.date(date), style: const TextStyle(fontWeight: FontWeight.w700)),
            onTap: () async {
              final d = await pickDateTime(ctx, date, withTime: false, lastDate: DateTime.now(), title: 'Ngày định giá');
              if (d != null) set(() => date = d);
            },
          ),
          TextField(
            controller: note,
            decoration: const InputDecoration(labelText: 'Ghi chú (tuỳ chọn)', hintText: 'VD: Giá vàng SJC hôm nay'),
          ),
        ],
      ),
    ),
  ).whenComplete(() {
    value.dispose();
    note.dispose();
  });
}

/// Định giá tài sản vàng theo giá MUA VÀO của doanh nghiệp (ước tính giá bán lại) — chỉ khi máy chủ bật khả năng này.
/// Người dùng chọn sản phẩm, nhập khối lượng và xác nhận: mỗi lần thêm MỘT bản định giá mới (giữ lịch sử, mốc cũ không đổi),
/// không tạo giao dịch, không tự cập nhật về sau. Thiếu giá → không cho lưu (không bao giờ ghi 0).
Future<void> showGoldValuationSheet(BuildContext context, WidgetRef ref, NwItem item) {
  final repo = ref.read(marketProvider);
  final insts = repo.config?.group(MarketKinds.gold)?.instruments.where((i) => i.active).toList() ?? const <MarketInstrument>[];
  var id = insts.firstOrNull?.id;
  final qty = TextEditingController(text: '1');
  var unit = 'chi';
  final hide = HomeLayout.of(ref.read(storeProvider)).hideMoney;
  return showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    sheetAnimationStyle: kSheetAnim,
    builder: (ctx) => StatefulBuilder(
      builder: (ctx, set) {
        final scheme = Theme.of(ctx).colorScheme;
        final muted = TextStyle(fontSize: 12.5, color: scheme.onSurfaceVariant);
        final inst = insts.where((i) => i.id == id).firstOrNull;
        final q = inst == null ? null : repo.latest?.of(inst.id)['buy'];
        final n = double.tryParse(qty.text.trim().replaceAll(',', '.'));
        final currencyOk = inst == null || inst.currency == item.currencyCode;
        final value = q == null || n == null || !currencyOk ? null : GoldMath.value(pricePerUnit: q.value, priceUnit: inst!.unit, quantity: n, qtyUnit: unit);
        String? problem;
        if (insts.isEmpty) {
          problem = 'Chưa có sản phẩm vàng nào có giá trên máy chủ.';
        } else if (!currencyOk) {
          problem = 'Tài sản tính bằng ${item.currencyCode}, giá vàng tính bằng ${inst.currency} — hãy cập nhật giá trị thủ công.';
        } else if (q == null) {
          problem = 'Sản phẩm này chưa có giá mua vào — không thể định giá. Có thể cập nhật giá trị thủ công.';
        } else if (n == null || n <= 0) {
          problem = 'Nhập khối lượng lớn hơn 0.';
        }
        return FormSheetBody(
          padding: const EdgeInsets.fromLTRB(20, 8, 20, 24),
          action: FilledButton(
            style: FilledButton.styleFrom(
              minimumSize: const Size.fromHeight(52),
              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
            ),
            onPressed: value == null
                ? null
                : () {
                    final v = value.roundToDouble();
                    final err = NetWorthActions.validateValuation(value: v, date: DateTime.now());
                    if (err != null) return showToast(ctx, err, error: true);
                    NetWorthActions.addValuation(
                      ref.read(storeProvider),
                      itemId: item.id,
                      value: v,
                      date: DateTime.now(),
                      note:
                          'Theo giá mua vào ${inst!.name} (${inst.sourceName}${inst.region == null ? '' : ', ${inst.region}'}) '
                          '${marketPrice(q!.value)} VND/${marketUnitLabel(inst.unit)} lúc ${Fmt.dateTime(q.asOf)} × ${qty.text.trim()} ${marketUnitLabel(unit)}',
                    );
                    Haptic.mediumImpact();
                    Navigator.pop(ctx);
                  },
            child: const Text('Thêm lần định giá này', style: TextStyle(fontWeight: FontWeight.w700, fontSize: 16)),
          ),
          children: [
            Row(
              children: [
                const Expanded(
                  child: Text('Định giá theo giá vàng', style: TextStyle(fontSize: 20, fontWeight: FontWeight.w800)),
                ),
                IconButton(tooltip: 'Đóng', onPressed: () => Navigator.pop(ctx), icon: const Icon(Icons.close_rounded)),
              ],
            ),
            Text(
              'Dùng giá MUA VÀO (doanh nghiệp mua lại của khách) để ước tính giá trị nếu bán. '
              'Chỉ thêm một lần định giá mới cho "${item.name}"; không tạo giao dịch và không tự cập nhật về sau.',
              style: muted,
            ),
            const SizedBox(height: 14),
            if (insts.isNotEmpty)
              DropdownButtonFormField<String>(
                initialValue: id,
                isExpanded: true,
                decoration: const InputDecoration(labelText: 'Sản phẩm vàng'),
                items: [
                  for (final i in insts)
                    DropdownMenuItem(
                      value: i.id,
                      child: Text('${i.name} · ${i.sourceName}${i.region == null ? '' : ' · ${i.region}'}', overflow: TextOverflow.ellipsis),
                    ),
                ],
                onChanged: (v) => set(() => id = v),
              ),
            const SizedBox(height: 12),
            Row(
              children: [
                Expanded(
                  child: TextField(
                    controller: qty,
                    keyboardType: const TextInputType.numberWithOptions(decimal: true),
                    decoration: const InputDecoration(labelText: 'Khối lượng'),
                    onChanged: (_) => set(() {}),
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: SegmentTabs<String>(
                    value: unit,
                    values: GoldMath.units,
                    labels: [for (final u in GoldMath.units) marketUnitLabel(u)],
                    icons: const [Icons.scale_rounded, Icons.scale_outlined, Icons.grain_rounded],
                    height: 44,
                    onChanged: (u) => set(() => unit = u),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 14),
            AnimatedSwitcher(
              duration: const Duration(milliseconds: 220),
              child: problem != null
                  ? Text(
                      problem,
                      key: ValueKey(problem),
                      style: const TextStyle(color: AppColors.warning, fontWeight: FontWeight.w600),
                    )
                  : Column(
                      key: const ValueKey('ok'),
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        Text(
                          'Giá mua vào: ${marketPrice(q!.value)} VND/${marketUnitLabel(inst!.unit)} · ${inst.sourceName} · ${Fmt.dateTime(q.asOf)}',
                          style: muted,
                        ),
                        if (q.stale) const Text('Giá này đã cũ — nguồn chưa cập nhật lại', style: TextStyle(fontSize: 12.5, color: AppColors.warning)),
                        const SizedBox(height: 6),
                        Text(
                          hide ? '••••••' : '${marketPrice(value!.roundToDouble())} ${item.currencyCode}',
                          style: const TextStyle(fontSize: 26, fontWeight: FontWeight.w800, fontFeatures: [FontFeature.tabularFigures()]),
                        ),
                      ],
                    ),
            ),
          ],
        );
      },
    ),
  ).whenComplete(qty.dispose);
}

/// Chi tiết một tài sản / nghĩa vụ nhập tay: giá trị hiện tại, biểu đồ & lịch sử định giá.
class NetWorthItemPage extends ConsumerWidget {
  const NetWorthItemPage({super.key, required this.id});
  final String id;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    ref.watch(financeProvider); // dựng lại khi tài sản / định giá đổi
    final store = ref.watch(storeProvider);
    final nw = NetWorthItems(store);
    final item = nw.item(id);
    final f = ref.read(financeProvider);
    final hide = HomeLayout.of(store).hideMoney;
    final canEdit = ref.watch(sessionProvider).can(Perm.taiSanRong);
    // Định giá theo giá vàng: chỉ tài sản nhóm Vàng và khi máy chủ bật khả năng này
    final goldValuation = canEdit && ref.watch(marketProvider.select((m) => m.config?.goldValuation ?? false));
    if (item == null) {
      return Scaffold(
        appBar: AppBar(),
        body: const EmptyState(icon: Icons.search_off_rounded, title: 'Không tìm thấy', subtitle: 'Tài sản này đã bị xoá'),
      );
    }
    final scheme = Theme.of(context).colorScheme;
    final vals = nw.valuationsOf(id);
    final value = nw.currentValue(item);
    final color = item.isAsset ? const Color(0xFF8E4EC6) : AppColors.expense;
    String money(double v) => hide ? '••••••' : f.money(v, item.currencyCode);

    return Scaffold(
      appBar: AppBar(
        title: Text(item.name, maxLines: 1, overflow: TextOverflow.ellipsis),
        actions: [
          if (goldValuation && item.isAsset && item.group == 1 && !item.isArchived)
            IconButton(tooltip: 'Định giá theo giá vàng', icon: const Icon(Icons.diamond_rounded), onPressed: () => showGoldValuationSheet(context, ref, item)),
          if (canEdit) ...[
            IconButton(
              tooltip: 'Sửa',
              icon: const Icon(Icons.edit_rounded),
              onPressed: () => showNetWorthItemForm(context, ref, item: item),
            ),
            PopupMenuButton<String>(
              tooltip: 'Tuỳ chọn',
              onSelected: (v) => _menu(context, ref, item, v),
              itemBuilder: (_) => [
                PopupMenuItem(value: 'archive', child: Text(item.isArchived ? 'Bỏ lưu trữ' : 'Lưu trữ')),
                PopupMenuItem(value: 'include', child: Text(item.includeInTotal ? 'Không tính vào tài sản ròng' : 'Tính vào tài sản ròng')),
                const PopupMenuItem(
                  value: 'delete',
                  child: Text('Xoá', style: TextStyle(color: AppColors.expense)),
                ),
              ],
            ),
          ],
        ],
      ),
      floatingActionButton: canEdit
          ? FloatingActionButton.extended(
              onPressed: () => showValuationForm(context, ref, item),
              icon: const Icon(Icons.price_change_rounded),
              label: const Text('Cập nhật giá trị'),
            )
          : null,
      body: ListView(
        padding: const EdgeInsets.fromLTRB(16, 8, 16, 96),
        children: [
          AppCard(
            gradient: LinearGradient(colors: [color, accentOf(color, light: -0.1)], begin: Alignment.topLeft, end: Alignment.bottomRight),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Icon(nwItemIcon(item.group), color: Colors.white),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        '${item.isAsset ? 'Tài sản' : 'Nghĩa vụ'} · ${NwItemGroup.of(item.group).label}',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(color: Colors.white.withValues(alpha: 0.9), fontWeight: FontWeight.w600),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 10),
                FittedBox(
                  fit: BoxFit.scaleDown,
                  alignment: Alignment.centerLeft,
                  child: AnimatedAmount(
                    value: value,
                    format: money,
                    style: const TextStyle(color: Colors.white, fontSize: 30, fontWeight: FontWeight.w800),
                  ),
                ),
                const SizedBox(height: 6),
                Wrap(
                  spacing: 6,
                  runSpacing: 6,
                  children: [
                    _Pill(vals.isEmpty ? 'Chưa định giá — dùng giá trị ban đầu' : 'Định giá ${Fmt.date(vals.last.date)}'),
                    if (!item.includeInTotal) const _Pill('Không tính vào tài sản ròng'),
                    if (item.isArchived) const _Pill('Đã lưu trữ'),
                  ],
                ),
              ],
            ),
          ),
          if (vals.length >= 2) ...[
            const SizedBox(height: 12),
            AppCard(
              padding: const EdgeInsets.fromLTRB(8, 16, 16, 8),
              child: SizedBox(
                height: 160,
                child: _ValuationChart(vals: vals, color: color, hide: hide),
              ),
            ),
          ],
          if (item.note != null) ...[
            const SizedBox(height: 12),
            AppCard(
              child: Text(item.note!, style: TextStyle(color: scheme.onSurfaceVariant)),
            ),
          ],
          SectionTitle('Lịch sử định giá (${vals.length})'),
          if (vals.isEmpty)
            AppCard(
              child: Text('Chưa có lần định giá nào. Bấm "Cập nhật giá trị" khi giá thay đổi.', style: TextStyle(color: scheme.onSurfaceVariant)),
            )
          else
            AppCard(
              padding: EdgeInsets.zero,
              child: Column(
                children: [
                  for (final (i, v) in vals.reversed.indexed) ...[
                    if (i > 0) Divider(height: 1, indent: 16, color: scheme.outlineVariant.withValues(alpha: 0.5)),
                    ListTile(
                      title: Text(money(v.value), style: const TextStyle(fontWeight: FontWeight.w700)),
                      subtitle: Text([Fmt.date(v.date), if (v.note != null) v.note!].join(' · ')),
                      trailing: canEdit
                          ? IconButton(
                              tooltip: 'Xoá lần định giá',
                              icon: Icon(Icons.delete_outline_rounded, color: scheme.onSurfaceVariant),
                              onPressed: () async {
                                if (await confirm(context, 'Xoá lần định giá này?', ok: 'Xoá', danger: true)) {
                                  NetWorthActions.deleteValuation(ref.read(storeProvider), v.id);
                                }
                              },
                            )
                          : null,
                    ),
                  ],
                ],
              ),
            ),
        ],
      ),
    );
  }

  Future<void> _menu(BuildContext context, WidgetRef ref, NwItem item, String v) async {
    final store = ref.read(storeProvider);
    switch (v) {
      case 'archive':
        if (item.isArchived) {
          NetWorthActions.setArchived(store, item.id, archived: false, includeInTotal: item.includeInTotal);
          return;
        }
        final keep = await showDialog<bool>(
          context: context,
          builder: (c) => AlertDialog(
            title: const Text('Lưu trữ tài sản'),
            content: const Text('Vẫn tính giá trị này vào tài sản ròng?'),
            actions: [
              TextButton(onPressed: () => Navigator.pop(c, false), child: const Text('Không tính')),
              FilledButton(onPressed: () => Navigator.pop(c, true), child: const Text('Vẫn tính')),
            ],
          ),
        );
        if (keep == null) return;
        NetWorthActions.setArchived(store, item.id, archived: true, includeInTotal: keep);
      case 'include':
        NetWorthActions.setIncluded(store, item.id, !item.includeInTotal);
      case 'delete':
        if (!context.mounted) return;
        if (await confirm(
          context,
          'Xoá "${item.name}"?',
          message: 'Lịch sử định giá cũng bị xoá. Các mốc tài sản ròng đã ghi vẫn giữ nguyên.',
          ok: 'Xoá',
          danger: true,
        )) {
          NetWorthActions.deleteItem(store, item.id);
          if (context.mounted) Navigator.of(context).maybePop();
        }
    }
  }
}

class _Pill extends StatelessWidget {
  const _Pill(this.text);
  final String text;

  @override
  Widget build(BuildContext context) => Container(
    padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
    decoration: BoxDecoration(color: Colors.white.withValues(alpha: 0.2), borderRadius: BorderRadius.circular(999)),
    child: Text(
      text,
      style: const TextStyle(color: Colors.white, fontSize: 11.5, fontWeight: FontWeight.w600),
    ),
  );
}

class _ValuationChart extends StatelessWidget {
  const _ValuationChart({required this.vals, required this.color, required this.hide});
  final List<NwValuation> vals;
  final Color color;
  final bool hide;

  @override
  Widget build(BuildContext context) {
    final first = vals.first.date;
    final spots = [for (final v in vals) FlSpot(v.date.difference(first).inDays.toDouble(), v.value)];
    return LineChart(
      LineChartData(
        gridData: const FlGridData(show: false),
        borderData: FlBorderData(show: false),
        titlesData: const FlTitlesData(show: false),
        lineTouchData: LineTouchData(
          touchTooltipData: LineTouchTooltipData(
            getTooltipItems: (spots) => [
              for (final s in spots)
                LineTooltipItem(
                  '${Fmt.date(first.add(Duration(days: s.x.round())))}\n${hide ? '••••••' : Fmt.money(s.y, symbol: '')}',
                  const TextStyle(color: Colors.white, fontWeight: FontWeight.w700, fontSize: 12),
                ),
            ],
          ),
        ),
        lineBarsData: [
          LineChartBarData(
            spots: spots,
            isCurved: true,
            preventCurveOverShooting: true,
            color: color,
            barWidth: 3,
            dotData: FlDotData(show: spots.length <= 12),
            belowBarData: BarAreaData(
              show: true,
              gradient: LinearGradient(
                colors: [color.withValues(alpha: 0.25), color.withValues(alpha: 0)],
                begin: Alignment.topCenter,
                end: Alignment.bottomCenter,
              ),
            ),
          ),
        ],
      ),
      duration: const Duration(milliseconds: 450),
      curve: Curves.easeOutCubic,
    );
  }
}
