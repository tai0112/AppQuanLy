// Map V3 — "Dọn bản đồ": bảng liệt kê khoản cần xem lại vị trí trong kỳ đang xem. Chọn nhiều → xem trước số khoản + tổng →
// chọn điểm → xác nhận → ghi; thanh thông báo có "Hoàn tác". Khoản vừa bị sửa ở máy khác (bản chụp lúc liệt kê không còn khớp)
// bị bỏ qua và báo lại. Không tự sửa giao dịch nào.
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/format.dart';
import '../../core/theme.dart';
import '../../core/ui.dart';
import '../../data/logic.dart';
import '../../data/map/map_cleanup.dart';
import '../../data/map/spend_map.dart';
import '../../data/report/report_engine.dart';
import '../../providers.dart';
import 'favorite_places_ui.dart';
import 'location_picker.dart';

/// Điểm sẽ gắn: tên + toạ độ (null = bỏ toạ độ, giữ tên cũ).
typedef CleanupTarget = ({String? name, double? lat, double? lng});

Future<void> showMapCleanup(BuildContext context, WidgetRef ref, {required ReportEngine e, required ReportFilter q, required bool hide}) async {
  final messenger = ScaffoldMessenger.maybeOf(context);
  final store = ref.read(storeProvider);
  final f = ref.read(financeProvider);
  final report = buildCleanup(e, q);
  final res = await showModalBottomSheet<CleanupResult>(
    context: context,
    isScrollControlled: true,
    showDragHandle: true,
    sheetAnimationStyle: kSheetAnim,
    builder: (ctx) => _CleanupSheet(report: report, f: f, hide: hide),
  );
  if (res == null || messenger == null) return;
  String msg(CleanupResult r, String done) =>
      '$done ${r.applied} khoản${r.conflicts.isEmpty ? '' : ' · bỏ qua ${r.conflicts.length} khoản vừa được sửa ở nơi khác (không ghi đè)'}';
  messenger.hideCurrentSnackBar();
  messenger.showSnackBar(
    SnackBar(
      behavior: SnackBarBehavior.floating,
      duration: const Duration(seconds: 8),
      content: Text(msg(res, 'Đã cập nhật địa điểm cho')),
      action: res.applied == 0
          ? null
          : SnackBarAction(
              label: 'Hoàn tác',
              onPressed: () {
                final u = undoCleanup(store, res);
                messenger.showSnackBar(SnackBar(behavior: SnackBarBehavior.floating, content: Text(msg(u, 'Đã hoàn tác'))));
              },
            ),
    ),
  );
}

class _CleanupSheet extends ConsumerStatefulWidget {
  const _CleanupSheet({required this.report, required this.f, required this.hide});
  final CleanupReport report;
  final Finance f;
  final bool hide;

  @override
  ConsumerState<_CleanupSheet> createState() => _CleanupSheetState();
}

class _CleanupSheetState extends ConsumerState<_CleanupSheet> {
  late CleanupKind kind = CleanupKind.values.firstWhere((k) => widget.report.items[k]!.isNotEmpty, orElse: () => CleanupKind.missing);
  final picked = <String, CleanupItem>{}; // theo id giao dịch (một khoản có thể ở hai nhóm)

  String _m(double v) => widget.hide ? '••••••' : widget.f.money(v);

  List<CleanupItem> get _items => widget.report.items[kind]!;

  Future<void> _attach() async {
    final items = picked.values.toList();
    final known = items.map((i) => i.knownPoint).nonNulls.firstOrNull;
    final label = items.map((i) => i.groupLabel).nonNulls.firstOrNull;
    final places = placesRepoOf(ref).all().where((p) => p.hasCoord).toList();
    final target = await showModalBottomSheet<CleanupTarget>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      sheetAnimationStyle: kSheetAnim,
      builder: (ctx) => DraggableScrollableSheet(
        expand: false,
        initialChildSize: 0.55,
        maxChildSize: 0.9,
        builder: (ctx, s) => ListView(
          controller: s,
          padding: const EdgeInsets.fromLTRB(8, 0, 8, 16),
          children: [
            const Padding(
              padding: EdgeInsets.fromLTRB(8, 0, 8, 4),
              child: Text('Gắn điểm nào?', style: TextStyle(fontSize: 17, fontWeight: FontWeight.w800)),
            ),
            if (known != null)
              ListTile(
                key: const ValueKey('cleanup-known'),
                leading: const Icon(Icons.history_rounded),
                title: Text('Điểm đã biết của "${label ?? 'tên này'}"'),
                subtitle: Text(coordLabel(known.lat, known.lng)),
                onTap: () => Navigator.pop(ctx, (name: label, lat: known.lat, lng: known.lng)),
              ),
            ListTile(
              key: const ValueKey('cleanup-pick-map'),
              leading: const Icon(Icons.map_rounded),
              title: const Text('Chọn trên bản đồ'),
              onTap: () async {
                final p = await showLocationPicker(ctx, name: label);
                if (p == null || !ctx.mounted) return;
                Navigator.pop(ctx, (name: p.name, lat: p.lat, lng: p.lng));
              },
            ),
            if (places.isNotEmpty)
              const Padding(
                padding: EdgeInsets.fromLTRB(16, 8, 16, 0),
                child: Text('Nơi quen', style: TextStyle(fontWeight: FontWeight.w700)),
              ),
            for (final p in places)
              ListTile(
                key: ValueKey('cleanup-fav:${p.id}'),
                leading: const Icon(Icons.bookmark_rounded),
                title: Text(placeLabel(p, private: widget.hide)),
                onTap: () => Navigator.pop(ctx, (name: p.name, lat: p.lat, lng: p.lng)),
              ),
          ],
        ),
      ),
    );
    if (target == null || !mounted) return;
    await _confirmAndApply(target, 'Gắn "${target.name ?? coordLabel(target.lat!, target.lng!)}"');
  }

  Future<void> _confirmAndApply(CleanupTarget t, String action) async {
    final pv = cleanupPreview(picked.values);
    final ok = await confirm(
      context,
      '$action cho ${pv.count} khoản?',
      message:
          'Tổng ${_m(pv.total)}${pv.missingRate > 0 ? ' (+${pv.missingRate} khoản thiếu tỷ giá)' : ''}. Chỉ đổi địa điểm, không đổi số tiền / ngày. '
          'Có thể hoàn tác ngay sau khi lưu. Khoản vừa được sửa ở máy khác sẽ được bỏ qua.',
      ok: 'Xác nhận',
    );
    if (!ok || !mounted) return;
    final res = applyCleanup(ref.read(storeProvider), [for (final i in picked.values) i.snap], name: t.name, lat: t.lat, lng: t.lng);
    Navigator.of(context).pop(res);
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final pv = cleanupPreview(picked.values);
    final items = _items;
    final allOn = items.isNotEmpty && items.every((i) => picked.containsKey(i.txn.id));
    final canClear = picked.values.any((i) => i.kind == CleanupKind.suspicious || i.kind == CleanupKind.template);
    final rows = <Widget>[];
    String? lastGroup;
    for (final i in items) {
      if (i.groupKey != null && i.groupKey != lastGroup) {
        lastGroup = i.groupKey;
        rows.add(
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 10, 16, 0),
            child: Text('${i.groupLabel} · ${i.reason}', style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 13)),
          ),
        );
      }
      rows.add(
        CheckboxListTile(
          key: ValueKey('cleanup-row:${i.txn.id}'),
          dense: true,
          value: picked.containsKey(i.txn.id),
          onChanged: (v) => setState(() => v == true ? picked[i.txn.id] = i : picked.remove(i.txn.id)),
          title: Text(
            '${i.txn.categoryName ?? 'Khoản chi'} · ${Fmt.dateShort(i.txn.occurredAt)}${i.txn.location?.trim().isNotEmpty == true ? ' · ${i.txn.location!.trim()}' : ''}',
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
          ),
          subtitle: i.groupKey == null ? Text(i.reason, maxLines: 2, overflow: TextOverflow.ellipsis) : null,
          secondary: Text(i.value == null ? 'thiếu tỷ giá' : _m(i.value!), style: const TextStyle(fontWeight: FontWeight.w700)),
        ),
      );
    }
    return DraggableScrollableSheet(
      expand: false,
      initialChildSize: 0.85,
      maxChildSize: 0.95,
      builder: (ctx, s) => Column(
        children: [
          Expanded(
            child: ListView(
              key: const ValueKey('cleanup-sheet'),
              controller: s,
              padding: const EdgeInsets.fromLTRB(8, 0, 8, 8),
              children: [
                Padding(
                  padding: const EdgeInsets.fromLTRB(8, 0, 8, 2),
                  child: Text('Dọn bản đồ', style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w800)),
                ),
                Padding(
                  padding: const EdgeInsets.fromLTRB(8, 0, 8, 6),
                  child: Text(
                    'Trong kỳ đang xem. Không có gì bị sửa cho tới khi bạn chọn khoản và xác nhận.',
                    style: TextStyle(fontSize: 12, color: scheme.onSurfaceVariant),
                  ),
                ),
                SingleChildScrollView(
                  scrollDirection: Axis.horizontal,
                  padding: const EdgeInsets.symmetric(horizontal: 8),
                  child: Row(
                    children: [
                      for (final k in CleanupKind.values)
                        Padding(
                          padding: const EdgeInsets.only(right: 6),
                          child: ChoiceChip(
                            key: ValueKey('cleanup-tab:${k.name}'),
                            label: Text('${cleanupKindLabels[k]} (${widget.report.items[k]!.length})'),
                            selected: kind == k,
                            onSelected: (_) => setState(() => kind = k),
                          ),
                        ),
                    ],
                  ),
                ),
                if (items.isEmpty)
                  const Padding(
                    padding: EdgeInsets.all(8),
                    child: EmptyState(compact: true, icon: Icons.task_alt_rounded, title: 'Không có khoản nào cần xem lại'),
                  )
                else
                  CheckboxListTile(
                    key: const ValueKey('cleanup-all'),
                    value: allOn,
                    title: Text('Chọn tất cả (${items.length})', style: const TextStyle(fontWeight: FontWeight.w700)),
                    onChanged: (v) => setState(() {
                      for (final i in items) {
                        v == true ? picked[i.txn.id] = i : picked.remove(i.txn.id);
                      }
                    }),
                  ),
                ...rows,
              ],
            ),
          ),
          Material(
            elevation: 6,
            color: scheme.surfaceContainerLow,
            child: SafeArea(
              top: false,
              child: Padding(
                padding: const EdgeInsets.fromLTRB(16, 8, 16, 8),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Text(
                      key: const ValueKey('cleanup-preview'),
                      picked.isEmpty
                          ? 'Chưa chọn khoản nào'
                          : 'Đã chọn ${pv.count} khoản · ${_m(pv.total)}${pv.missingRate > 0 ? ' · ${pv.missingRate} khoản thiếu tỷ giá' : ''}',
                      style: const TextStyle(fontWeight: FontWeight.w700),
                    ),
                    const SizedBox(height: 6),
                    Wrap(
                      alignment: WrapAlignment.end,
                      spacing: 8,
                      runSpacing: 4,
                      children: [
                        if (canClear)
                          OutlinedButton(
                            key: const ValueKey('cleanup-clear'),
                            onPressed: () => _confirmAndApply((name: null, lat: null, lng: null), 'Bỏ toạ độ'),
                            child: const Text('Bỏ toạ độ'),
                          ),
                        FilledButton.icon(
                          key: const ValueKey('cleanup-attach'),
                          onPressed: picked.isEmpty ? null : _attach,
                          icon: const Icon(Icons.add_location_alt_rounded, size: 18),
                          label: const Text('Gắn điểm…'),
                        ),
                      ],
                    ),
                    if (canClear && picked.values.any((i) => i.kind != CleanupKind.suspicious && i.kind != CleanupKind.template))
                      Text('"Bỏ toạ độ" áp dụng cho mọi khoản đã chọn.', style: TextStyle(fontSize: 11.5, color: AppColors.warning)),
                  ],
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}
