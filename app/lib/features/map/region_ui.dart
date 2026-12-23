// Map V3 — giao diện phân tích vùng (bảng / hộp thoại gắn vào màn "Bản đồ chi tiêu", không thêm menu cấp cao):
// chọn vùng, đặt tên, biểu đồ khung giờ, giải thích biến động, ngân sách vùng, đối chiếu hai vùng, danh sách đúng các khoản,
// cài đặt nhắc bất thường. Số liệu lấy từ lớp dữ liệu thuần (regions / spend_change / region_budget / anomaly_hint).
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';

import '../../core/format.dart';
import '../../core/theme.dart';
import '../../core/ui.dart';
import '../../data/local_store.dart' show newId;
import '../../data/logic.dart';
import '../../data/map/anomaly_hint.dart';
import '../../data/map/region_budget.dart';
import '../../data/map/regions.dart';
import '../../data/map/spend_change.dart';
import '../../data/models.dart';
import '../../data/report/report_engine.dart';
import '../../providers.dart';
import '../transactions.dart';

/// Phạm vi lưu của vùng / ngân sách vùng / cài đặt nhắc (hiện cho người dùng).
String regionsScope(WidgetRef ref) => (ref.read(sessionProvider).userId ?? '').isEmpty
    ? 'Hồ sơ khách: vùng đã lưu chỉ ở trên máy này.'
    : 'Vùng đã lưu chỉ ở trên máy này (chưa đồng bộ giữa các máy); đăng xuất sẽ xoá.';

RegionsRepo regionsRepoOf(WidgetRef ref) => RegionsRepo(ref.read(storeProvider), ref.read(sessionProvider).userId);
RegionBudgetsRepo regionBudgetsOf(WidgetRef ref) => RegionBudgetsRepo(ref.read(storeProvider), ref.read(sessionProvider).userId);

/// Lựa chọn trong bảng "Phân tích vùng".
sealed class RegionPick {
  const RegionPick();
}

class PickViewport extends RegionPick {
  const PickViewport();
}

class PickRadius extends RegionPick {
  const PickRadius(this.meters);
  final int meters;
}

class PickDraw extends RegionPick {
  const PickDraw();
}

class PickSaved extends RegionPick {
  const PickSaved(this.region);
  final MapRegion region;
}

Future<RegionPick?> showRegionChooser(BuildContext context, WidgetRef ref, {required List<MapRegion> saved, required bool canUseMap}) {
  final scheme = Theme.of(context).colorScheme;
  return showModalBottomSheet<RegionPick>(
    context: context,
    isScrollControlled: true,
    showDragHandle: true,
    sheetAnimationStyle: kSheetAnim,
    builder: (ctx) => DraggableScrollableSheet(
      expand: false,
      initialChildSize: 0.6,
      maxChildSize: 0.92,
      builder: (ctx, s) => ListView(
        controller: s,
        padding: const EdgeInsets.fromLTRB(16, 0, 16, 24),
        children: [
          const Text('Phân tích vùng', style: TextStyle(fontSize: 18, fontWeight: FontWeight.w800)),
          Padding(
            padding: const EdgeInsets.only(top: 4, bottom: 8),
            child: Text(
              'Chỉ tính khoản có toạ độ nằm trong vùng; khoản chưa có toạ độ được liệt kê riêng. Tính trên máy, không gửi đi đâu.',
              style: TextStyle(fontSize: 12, color: scheme.onSurfaceVariant),
            ),
          ),
          if (canUseMap) ...[
            ListTile(
              key: const ValueKey('region-viewport'),
              contentPadding: EdgeInsets.zero,
              leading: const Icon(Icons.crop_free_rounded),
              title: const Text('Vùng đang nhìn'),
              subtitle: const Text('Khung bản đồ hiện tại (giữ cố định khi phóng to / thu nhỏ)'),
              onTap: () => Navigator.pop(ctx, const PickViewport()),
            ),
            ListTile(
              contentPadding: EdgeInsets.zero,
              leading: const Icon(Icons.radar_rounded),
              title: const Text('Quanh tâm bản đồ'),
              subtitle: Wrap(
                spacing: 6,
                children: [
                  for (final m in regionRadiusPresets)
                    ActionChip(
                      key: ValueKey('region-radius-$m'),
                      label: Text(radiusLabel(m)),
                      visualDensity: VisualDensity.compact,
                      onPressed: () => Navigator.pop(ctx, PickRadius(m)),
                    ),
                ],
              ),
            ),
            ListTile(
              key: const ValueKey('region-draw'),
              contentPadding: EdgeInsets.zero,
              leading: const Icon(Icons.polyline_rounded),
              title: const Text('Vẽ vùng'),
              subtitle: const Text('Chạm bản đồ để thêm điểm · Hoàn tác · Đóng vùng'),
              onTap: () => Navigator.pop(ctx, const PickDraw()),
            ),
          ],
          const Divider(),
          Text('Vùng đã lưu (${saved.length})', style: const TextStyle(fontWeight: FontWeight.w800)),
          Text(regionsScope(ref), style: TextStyle(fontSize: 12, color: scheme.onSurfaceVariant)),
          if (saved.isEmpty)
            const Padding(
              padding: EdgeInsets.only(top: 8),
              child: EmptyState(compact: true, icon: Icons.bookmark_border_rounded, title: 'Chưa lưu vùng nào', subtitle: 'Chọn một vùng rồi bấm "Lưu vùng".'),
            ),
          for (final r in saved)
            ListTile(
              key: ValueKey('region-saved:${r.id}'),
              contentPadding: EdgeInsets.zero,
              leading: Icon(_kindIcon(r.kind)),
              title: Text(r.name, maxLines: 1, overflow: TextOverflow.ellipsis),
              subtitle: Text(r.shapeLabel),
              onTap: () => Navigator.pop(ctx, PickSaved(r)),
            ),
        ],
      ),
    ),
  );
}

IconData _kindIcon(RegionKind k) => switch (k) {
  RegionKind.viewport => Icons.crop_free_rounded,
  RegionKind.circle => Icons.radar_rounded,
  RegionKind.polygon => Icons.polyline_rounded,
};

Future<int?> showRadiusPicker(BuildContext context) => showModalBottomSheet<int>(
  context: context,
  showDragHandle: true,
  sheetAnimationStyle: kSheetAnim,
  builder: (ctx) => SafeArea(
    child: Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const Padding(
          padding: EdgeInsets.fromLTRB(16, 0, 16, 4),
          child: Text('Phân tích quanh điểm này', style: TextStyle(fontWeight: FontWeight.w800)),
        ),
        for (final m in regionRadiusPresets)
          ListTile(
            key: ValueKey('radius-$m'),
            leading: const Icon(Icons.radar_rounded),
            title: Text('Bán kính ${radiusLabel(m)}'),
            onTap: () => Navigator.pop(ctx, m),
          ),
      ],
    ),
  ),
);

/// Giữ một TextEditingController theo vòng đời của hộp thoại / bảng (không huỷ khi hiệu ứng đóng còn dùng).
class _CtlHost extends StatefulWidget {
  const _CtlHost({required this.initial, required this.builder});
  final String initial;
  final Widget Function(TextEditingController ctl) builder;
  @override
  State<_CtlHost> createState() => _CtlHostState();
}

class _CtlHostState extends State<_CtlHost> {
  late final ctl = TextEditingController(text: widget.initial);
  @override
  void dispose() {
    ctl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => widget.builder(ctl);
}

Future<String?> showRegionNameDialog(BuildContext context, {String? initial}) async {
  final r = await showDialog<String>(
    context: context,
    builder: (c) => _CtlHost(
      initial: initial ?? '',
      builder: (ctl) => AlertDialog(
        title: const Text('Lưu vùng'),
        content: TextField(
          key: const ValueKey('region-name'),
          controller: ctl,
          autofocus: true,
          maxLength: 60,
          decoration: const InputDecoration(hintText: 'Ví dụ: Quanh công ty, Gần nhà'),
          onSubmitted: (v) => Navigator.pop(c, v),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(c), child: const Text('Huỷ')),
          FilledButton(key: const ValueKey('region-name-save'), onPressed: () => Navigator.pop(c, ctl.text), child: const Text('Lưu')),
        ],
      ),
    ),
  );
  final name = r?.trim();
  return name == null || name.isEmpty ? null : name;
}

// ───────────────────────────── Thống kê vùng ─────────────────────────────

/// Tổng, số khoản, bình quân, danh mục nhiều nhất của vùng.
class RegionStatsView extends StatelessWidget {
  const RegionStatsView({super.key, required this.a, required this.f, required this.hide, this.onNoCoord});
  final RegionAnalysis a;
  final Finance f;
  final bool hide;
  final VoidCallback? onNoCoord;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    String m(double v) => hide ? '••••••' : f.money(v);
    final muted = TextStyle(fontSize: 12, color: scheme.onSurfaceVariant);
    Widget stat(String label, String value, {Key? key}) => Expanded(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(label, style: muted, maxLines: 1, overflow: TextOverflow.ellipsis),
          FittedBox(
            fit: BoxFit.scaleDown,
            alignment: Alignment.centerLeft,
            child: Text(
              value,
              key: key,
              style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 15),
            ),
          ),
        ],
      ),
    );
    return Padding(
      padding: const EdgeInsets.fromLTRB(8, 0, 8, 4),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              stat('Tổng chi', m(a.inside.total), key: const ValueKey('region-total')),
              stat('Số khoản', '${a.inside.count}'),
              stat('Bình quân', a.inside.average == null ? '—' : m(a.inside.average!)),
            ],
          ),
          if (a.topCategory != null)
            Padding(
              padding: const EdgeInsets.only(top: 4),
              child: Text(
                'Nhiều nhất: ${a.topCategory!.label} · ${a.topCategory!.count} khoản${hide ? '' : ' · ${f.money(a.topCategory!.total)}'}',
                style: muted,
              ),
            ),
          if (!a.coverage.complete) Text('${a.coverage.missing} khoản thiếu tỷ giá chưa được tính.', style: muted.copyWith(color: AppColors.warning)),
          if (a.noCoord.count > 0)
            InkWell(
              key: const ValueKey('region-nocoord'),
              onTap: onNoCoord,
              borderRadius: BorderRadius.circular(8),
              child: Padding(
                padding: const EdgeInsets.symmetric(vertical: 4),
                child: Text(
                  'Không xác định được vùng: ${a.noCoord.count} khoản chưa có toạ độ${hide ? '' : ' (${f.money(a.noCoord.total)})'} — không tính vào vùng ›',
                  style: muted.copyWith(color: scheme.primary),
                ),
              ),
            ),
        ],
      ),
    );
  }
}

/// Biểu đồ khung giờ 0–23 (cột đơn giản, không thư viện). Ẩn số tiền → vẽ theo SỐ KHOẢN.
class HourChart extends StatelessWidget {
  const HourChart({super.key, required this.a, required this.hide});
  final RegionAnalysis a;
  final bool hide;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final values = hide ? [for (final c in a.hourCounts) c.toDouble()] : a.hours;
    final maxV = values.fold(0.0, math.max);
    final unknown = hide ? a.unknownHourCount.toDouble() : a.unknownHour;
    final peak = maxV <= 0 ? null : values.indexOf(maxV);
    return Semantics(
      label: peak == null ? 'Chưa có khoản chi rõ giờ trong vùng' : 'Khung giờ chi nhiều nhất: $peak giờ đến ${peak + 1} giờ',
      excludeSemantics: true,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(8, 6, 8, 4),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(hide ? 'Số khoản theo giờ' : 'Chi theo giờ trong ngày', style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 13)),
            const SizedBox(height: 6),
            SizedBox(
              height: 56,
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.end,
                children: [
                  for (var h = 0; h < 24; h++)
                    Expanded(
                      child: Padding(
                        padding: const EdgeInsets.symmetric(horizontal: 0.5),
                        child: FractionallySizedBox(
                          heightFactor: maxV <= 0 ? 0.02 : math.max(0.02, values[h] / maxV),
                          alignment: Alignment.bottomCenter,
                          child: DecoratedBox(
                            decoration: BoxDecoration(
                              color: h == peak ? scheme.primary : scheme.primary.withValues(alpha: 0.35),
                              borderRadius: const BorderRadius.vertical(top: Radius.circular(2)),
                            ),
                          ),
                        ),
                      ),
                    ),
                ],
              ),
            ),
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                for (final l in ['0h', '6h', '12h', '18h', '23h']) Text(l, style: TextStyle(fontSize: 10, color: scheme.onSurfaceVariant)),
              ],
            ),
            if (unknown > 0)
              Text(
                hide ? '${a.unknownHourCount} khoản chỉ có ngày (chưa rõ giờ)' : 'Chưa rõ giờ (chỉ có ngày): ${a.unknownHourCount} khoản',
                style: TextStyle(fontSize: 11.5, color: scheme.onSurfaceVariant),
              ),
          ],
        ),
      ),
    );
  }
}

String _range(ReportPeriod p) => '${Fmt.dateShort(p.from)} – ${Fmt.dateShort(p.actualTo.subtract(const Duration(days: 1)))}';

/// Giải thích biến động so với kỳ trước (cùng bộ lọc, cùng vùng). Không kết luận "tăng giá".
class ChangeExplanationView extends StatelessWidget {
  const ChangeExplanationView({super.key, required this.x, required this.f, required this.hide, required this.onOpen});
  final ChangeExplanation x;
  final Finance f;
  final bool hide;

  /// Mở đúng danh sách khoản của kỳ này.
  final void Function(List<String> ids) onOpen;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final muted = TextStyle(fontSize: 12, color: scheme.onSurfaceVariant);
    String m(double v, {bool sign = false}) => hide ? '••••••' : f.money(v, null, sign);
    final lines = <Widget>[];
    switch (x.kind) {
      case ChangeKind.none:
        lines.add(Text('Cả hai kỳ đều không có khoản chi.', style: muted));
      case ChangeKind.isNew:
        lines.add(
          Text.rich(
            key: const ValueKey('change-new'),
            TextSpan(
              children: [
                const TextSpan(
                  text: 'Mới phát sinh',
                  style: TextStyle(fontWeight: FontWeight.w800),
                ),
                TextSpan(text: ' — kỳ trước không có khoản chi. Kỳ này ${x.now.count} khoản, ${m(x.now.total)}.'),
              ],
            ),
            style: const TextStyle(fontSize: 13),
          ),
        );
      case ChangeKind.stopped:
        lines.add(Text('Kỳ này chưa có khoản chi (kỳ trước ${x.then.count} khoản, ${m(x.then.total)}).', style: const TextStyle(fontSize: 13)));
      case ChangeKind.changed:
        final up = x.delta >= 0;
        lines.add(
          Text(
            key: const ValueKey('change-delta'),
            '${up ? 'Tăng' : 'Giảm'} ${m(x.delta.abs())} so với kỳ trước',
            style: TextStyle(fontWeight: FontWeight.w800, fontSize: 14, color: up ? AppColors.expense : AppColors.income),
          ),
        );
        lines.add(
          Text(
            key: const ValueKey('change-count'),
            '• Do số khoản (${x.then.count} → ${x.now.count}): ${m(x.countEffect!, sign: true)}',
            style: const TextStyle(fontSize: 13),
          ),
        );
        lines.add(
          Text(
            key: const ValueKey('change-avg'),
            '• Do mức chi bình quân mỗi khoản (${hide ? '•••' : f.money(x.then.average!)} → ${hide ? '•••' : f.money(x.now.average!)}): ${m(x.averageEffect!, sign: true)}',
            style: const TextStyle(fontSize: 13),
          ),
        );
        lines.add(Text('Bình quân mỗi khoản đổi không có nghĩa giá tăng — chưa có dữ liệu từng mặt hàng.', style: muted));
    }
    return Padding(
      padding: const EdgeInsets.fromLTRB(8, 6, 8, 4),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Text('So với kỳ trước', style: TextStyle(fontWeight: FontWeight.w700, fontSize: 13)),
          Text(
            key: const ValueKey('change-ranges'),
            x.lengthsDiffer
                ? 'Kỳ này ${_range(x.period)} (${x.daysNow} ngày) · kỳ trước ${_range(x.previous)} (${x.daysThen} ngày) — độ dài khác nhau'
                : '${_range(x.period)} so với ${_range(x.previous)} (cùng ${x.daysNow} ngày, cùng bộ lọc)',
            style: muted,
          ),
          const SizedBox(height: 2),
          ...lines,
          if (!x.coverage.complete) Text('${x.coverage.missing} khoản thiếu tỷ giá chưa được tính.', style: muted.copyWith(color: AppColors.warning)),
          if (x.now.count > 0)
            Align(
              alignment: Alignment.centerLeft,
              child: TextButton(key: const ValueKey('change-open'), onPressed: () => onOpen(x.currentIds), child: Text('Xem ${x.now.count} khoản')),
            ),
        ],
      ),
    );
  }
}

// ───────────────────────────── Danh sách đúng các khoản ─────────────────────────────

/// Bảng liệt kê ĐÚNG các giao dịch [ids] (mới nhất trước); chạm một khoản để mở form sửa.
Future<void> showTxnIdsSheet(BuildContext context, WidgetRef ref, {required String title, required List<String> ids, required bool hide}) {
  final f = ref.read(financeProvider);
  final byId = {for (final t in f.transactions) t.id: t};
  final items = [for (final id in ids) ?byId[id]]..sort((a, b) => b.occurredAt.compareTo(a.occurredAt));
  return showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    showDragHandle: true,
    sheetAnimationStyle: kSheetAnim,
    builder: (ctx) => DraggableScrollableSheet(
      expand: false,
      initialChildSize: 0.7,
      maxChildSize: 0.95,
      builder: (ctx, s) => ListView(
        key: const ValueKey('txn-ids-sheet'),
        controller: s,
        padding: const EdgeInsets.fromLTRB(8, 0, 8, 24),
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(8, 0, 8, 6),
            child: Text('$title · ${items.length} khoản', style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w800)),
          ),
          for (final t in items.take(500))
            hide
                ? ListTile(
                    key: ValueKey('ids-row:${t.id}'),
                    title: Text(t.categoryName ?? 'Giao dịch'),
                    subtitle: Text(Fmt.dateShort(t.occurredAt)),
                    trailing: const Text('••••••'),
                    onTap: () => Navigator.of(ctx).push(
                      MaterialPageRoute<void>(
                        builder: (_) => TransactionEditPage(id: t.id, type: t.type),
                      ),
                    ),
                  )
                : KeyedSubtree(
                    key: ValueKey('ids-row:${t.id}'),
                    child: TxTile(txn: t, showDate: true),
                  ),
        ],
      ),
    ),
  );
}

// ───────────────────────────── Ngân sách vùng ─────────────────────────────

/// Dòng trạng thái ngân sách vùng (thanh tiến độ + còn lại).
class RegionBudgetTile extends StatelessWidget {
  const RegionBudgetTile({super.key, required this.st, required this.f, required this.hide, this.onTap});
  final RegionBudgetStatus st;
  final Finance f;
  final bool hide;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final b = st.budget;
    final color = st.ratio >= 1
        ? AppColors.expense
        : st.ratio * 100 >= b.warnPercent || !st.complete
        ? AppColors.warning
        : AppColors.income;
    String m(double v) => hide ? '••••••' : f.money(v, b.currencyCode);
    return InkWell(
      key: const ValueKey('region-budget'),
      onTap: onTap,
      borderRadius: BorderRadius.circular(10),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(8, 6, 8, 6),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                const Icon(Icons.savings_rounded, size: 16),
                const SizedBox(width: 6),
                Expanded(
                  child: Text(
                    'Ngân sách vùng tháng này',
                    style: TextStyle(fontWeight: FontWeight.w700, fontSize: 13, color: scheme.onSurface),
                  ),
                ),
                Text(
                  '${(st.ratio * 100).round()}%',
                  style: TextStyle(fontWeight: FontWeight.w800, color: color),
                ),
              ],
            ),
            const SizedBox(height: 4),
            ClipRRect(
              borderRadius: BorderRadius.circular(4),
              child: LinearProgressIndicator(
                value: st.ratio.clamp(0, 1).toDouble(),
                minHeight: 6,
                color: color,
                backgroundColor: color.withValues(alpha: 0.15),
              ),
            ),
            const SizedBox(height: 4),
            Text(
              key: const ValueKey('region-budget-left'),
              st.remaining >= 0
                  ? 'Đã chi ${m(st.spent)} / ${m(b.limit)} · còn ${m(st.remaining)}'
                  : 'Đã chi ${m(st.spent)} / ${m(b.limit)} · vượt ${m(-st.remaining)}',
              style: TextStyle(fontSize: 12, color: scheme.onSurfaceVariant),
            ),
            if (!st.complete) Text('Còn ${st.missing} khoản thiếu tỷ giá chưa được tính.', style: const TextStyle(fontSize: 12, color: AppColors.warning)),
            if (!b.notify) Text('Đã tắt nhắc', style: TextStyle(fontSize: 11.5, color: scheme.onSurfaceVariant)),
          ],
        ),
      ),
    );
  }
}

/// Đặt / sửa / xoá ngân sách cho vùng đã lưu [region]. Trả về true khi có thay đổi.
Future<bool> showRegionBudgetEditor(BuildContext context, WidgetRef ref, MapRegion region) async {
  final f = ref.read(financeProvider);
  final repo = regionBudgetsOf(ref);
  final cur = repo.forRegion(region.id);
  var cats = {...?cur?.categoryIds};
  var warn = cur?.warnPercent ?? 80;
  var notify = cur?.notify ?? true;
  final roots = f.categories.where((c) => c.parentId == null && c.type == TxType.expense).toList();
  final res = await showModalBottomSheet<(String, String)>(
    context: context,
    isScrollControlled: true,
    showDragHandle: true,
    sheetAnimationStyle: kSheetAnim,
    builder: (ctx) => _CtlHost(
      initial: cur == null ? '' : _plain(cur.limit),
      builder: (amount) => StatefulBuilder(
        builder: (ctx, setSheet) {
          final scheme = Theme.of(ctx).colorScheme;
          final kb = MediaQuery.viewInsetsOf(ctx).bottom;
          return Padding(
            padding: EdgeInsets.only(bottom: kb),
            child: DraggableScrollableSheet(
              expand: false,
              initialChildSize: 0.75,
              maxChildSize: 0.95,
              builder: (ctx, s) => Column(
                children: [
                  Expanded(
                    child: ListView(
                      controller: s,
                      padding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
                      children: [
                        Text('Ngân sách vùng "${region.name}"', style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w800)),
                        Text(
                          'Mỗi tháng · tính các khoản chi có toạ độ trong vùng. Là cách xem riêng — không cộng thêm vào định mức chung. '
                          'Không theo dõi việc bạn đi vào khu vực.',
                          style: TextStyle(fontSize: 12, color: scheme.onSurfaceVariant),
                        ),
                        const SizedBox(height: 10),
                        TextField(
                          key: const ValueKey('rb-amount'),
                          controller: amount,
                          keyboardType: const TextInputType.numberWithOptions(decimal: true),
                          inputFormatters: [FilteringTextInputFormatter.allow(RegExp(r'[0-9.,]'))],
                          decoration: InputDecoration(labelText: 'Hạn mức mỗi tháng', suffixText: f.baseCurrency),
                        ),
                        const SizedBox(height: 10),
                        const Text('Danh mục (bỏ trống = mọi khoản chi)', style: TextStyle(fontWeight: FontWeight.w700)),
                        Wrap(
                          spacing: 6,
                          runSpacing: 4,
                          children: [
                            for (final c in roots)
                              FilterChip(
                                key: ValueKey('rb-cat:${c.id}'),
                                label: Text(c.name),
                                selected: cats.contains(c.id),
                                onSelected: (v) => setSheet(() => v ? cats.add(c.id) : cats.remove(c.id)),
                              ),
                          ],
                        ),
                        const SizedBox(height: 10),
                        Text('Nhắc khi đạt $warn% và 100%', style: const TextStyle(fontWeight: FontWeight.w700)),
                        Slider(value: warn.toDouble(), min: 50, max: 95, divisions: 9, label: '$warn%', onChanged: (v) => setSheet(() => warn = v.round())),
                        SwitchListTile(
                          key: const ValueKey('rb-notify'),
                          contentPadding: EdgeInsets.zero,
                          value: notify,
                          onChanged: (v) => setSheet(() => notify = v),
                          title: const Text('Nhắc sau khi ghi khoản chi'),
                          subtitle: const Text('Mỗi ngưỡng nhắc một lần trong tháng'),
                        ),
                      ],
                    ),
                  ),
                  SafeArea(
                    top: false,
                    child: Padding(
                      padding: const EdgeInsets.fromLTRB(16, 4, 16, 8),
                      child: Row(
                        children: [
                          if (cur != null)
                            TextButton(
                              onPressed: () => Navigator.pop(ctx, ('delete', '')),
                              style: TextButton.styleFrom(foregroundColor: AppColors.expense),
                              child: const Text('Xoá'),
                            ),
                          const Spacer(),
                          TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Huỷ')),
                          const SizedBox(width: 6),
                          FilledButton(key: const ValueKey('rb-save'), onPressed: () => Navigator.pop(ctx, ('save', amount.text)), child: const Text('Lưu')),
                        ],
                      ),
                    ),
                  ),
                ],
              ),
            ),
          );
        },
      ),
    ),
  );
  if (res?.$1 == 'delete' && cur != null) {
    repo.remove(cur.id);
    return true;
  }
  if (res?.$1 != 'save') return false;
  final limit = parseAmount(res!.$2);
  if (!limit.isFinite || limit <= 0) {
    if (context.mounted) showToast(context, 'Nhập hạn mức lớn hơn 0', error: true);
    return false;
  }
  repo.save(
    RegionBudget(
      id: cur?.id ?? newId(),
      regionId: region.id,
      limit: limit,
      currencyCode: cur?.currencyCode ?? f.baseCurrency,
      categoryIds: cats,
      warnPercent: warn,
      notify: notify,
      extra: cur?.extra ?? const {},
    ),
  );
  return true;
}

String _plain(double v) => NumberFormat.decimalPattern('vi_VN').format(v);
String _factor(double x) => x == x.roundToDouble() ? x.toInt().toString() : x.toString().replaceAll('.', ',');

// ───────────────────────────── Đối chiếu hai vùng ─────────────────────────────

Future<void> showRegionCompare(
  BuildContext context,
  WidgetRef ref, {
  required ReportEngine e,
  required ReportFilter q,
  required MapRegion a,
  required List<MapRegion> others,
  required bool hide,
}) async {
  final b = others.length == 1
      ? others.single
      : await showModalBottomSheet<MapRegion>(
          context: context,
          showDragHandle: true,
          sheetAnimationStyle: kSheetAnim,
          builder: (ctx) => SafeArea(
            child: ListView(
              shrinkWrap: true,
              children: [
                const Padding(
                  padding: EdgeInsets.fromLTRB(16, 0, 16, 4),
                  child: Text('Đối chiếu với vùng', style: TextStyle(fontWeight: FontWeight.w800)),
                ),
                for (final r in others)
                  ListTile(
                    key: ValueKey('compare-pick:${r.id}'),
                    leading: Icon(_kindIcon(r.kind)),
                    title: Text(r.name),
                    subtitle: Text(r.shapeLabel),
                    onTap: () => Navigator.pop(ctx, r),
                  ),
              ],
            ),
          ),
        );
  if (b == null || !context.mounted) return;
  final c = compareRegions(e, q, a, b);
  final f = e.f;
  String m(double v) => hide ? '••••••' : f.money(v);
  Widget row(String label, TxnBucket x, {Key? key}) => ListTile(
    key: key,
    dense: true,
    title: Text(label),
    subtitle: Text('${x.count} khoản'),
    trailing: Text(m(x.total), style: const TextStyle(fontWeight: FontWeight.w700)),
    onTap: x.count == 0 ? null : () => showTxnIdsSheet(context, ref, title: label, ids: x.ids, hide: hide),
  );
  await showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    showDragHandle: true,
    sheetAnimationStyle: kSheetAnim,
    builder: (ctx) => SafeArea(
      child: ListView(
        key: const ValueKey('region-compare'),
        shrinkWrap: true,
        padding: const EdgeInsets.fromLTRB(8, 0, 8, 16),
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(8, 0, 8, 4),
            child: Text('${a.name} ↔ ${b.name}', style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w800)),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(8, 0, 8, 4),
            child: Text(
              '${a.name}: ${m(c.totalA)} · ${c.countA} khoản  |  ${b.name}: ${m(c.totalB)} · ${c.countB} khoản',
              style: TextStyle(fontSize: 12.5, color: Theme.of(ctx).colorScheme.onSurfaceVariant),
            ),
          ),
          row('Chỉ trong "${a.name}"', c.onlyA, key: const ValueKey('cmp-a')),
          row('Chỉ trong "${b.name}"', c.onlyB, key: const ValueKey('cmp-b')),
          row('Phần giao nhau (thuộc cả hai)', c.both, key: const ValueKey('cmp-both')),
          const Divider(),
          ListTile(
            key: const ValueKey('cmp-union'),
            dense: true,
            title: const Text('Tổng hai vùng (mỗi khoản tính một lần)', style: TextStyle(fontWeight: FontWeight.w700)),
            subtitle: Text('${c.unionCount} khoản'),
            trailing: Text(m(c.unionTotal), style: const TextStyle(fontWeight: FontWeight.w800)),
          ),
          if (!c.coverage.complete)
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16),
              child: Text('${c.coverage.missing} khoản thiếu tỷ giá chưa được tính.', style: const TextStyle(fontSize: 12, color: AppColors.warning)),
            ),
        ],
      ),
    ),
  );
}

// ───────────────────────────── Nhắc bất thường ─────────────────────────────

Future<void> showAnomalySettings(BuildContext context, WidgetRef ref) {
  final store = ref.read(storeProvider);
  final owner = ref.read(sessionProvider).userId;
  var s = AnomalySettings.of(store, owner);
  return showModalBottomSheet<void>(
    context: context,
    showDragHandle: true,
    sheetAnimationStyle: kSheetAnim,
    builder: (ctx) => StatefulBuilder(
      builder: (ctx, setSheet) {
        void apply(AnomalySettings n) {
          s = n;
          n.save(store, owner);
          setSheet(() {});
        }

        return SafeArea(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Text('Nhắc khoản cao bất thường', style: TextStyle(fontSize: 18, fontWeight: FontWeight.w800)),
                Text(
                  'Khi ghi một khoản cao hơn ${_factor(s.factor)} lần mức trung vị của ít nhất 5 khoản gần nhất cùng nơi, cùng danh mục, '
                  'cùng tiền tệ. Chỉ để bạn kiểm tra lại số tiền — không phải cảnh báo gian lận.',
                  style: TextStyle(fontSize: 12.5, color: Theme.of(ctx).colorScheme.onSurfaceVariant),
                ),
                SwitchListTile(
                  key: const ValueKey('anomaly-enabled'),
                  contentPadding: EdgeInsets.zero,
                  value: s.enabled,
                  onChanged: (v) => apply(s.copyWith(enabled: v)),
                  title: const Text('Bật nhắc'),
                ),
                Wrap(
                  spacing: 6,
                  children: [
                    for (final x in AnomalySettings.factorChoices)
                      ChoiceChip(
                        key: ValueKey('anomaly-factor-$x'),
                        label: Text('${_factor(x)}×'),
                        selected: s.factor == x,
                        onSelected: s.enabled ? (_) => apply(s.copyWith(factor: x)) : null,
                      ),
                  ],
                ),
              ],
            ),
          ),
        );
      },
    ),
  );
}
