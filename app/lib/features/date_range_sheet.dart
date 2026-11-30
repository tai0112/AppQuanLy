import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../core/format.dart';
import '../core/theme.dart';
import '../core/ui.dart';
import '../data/time_config.dart';
import '../providers.dart';
import 'cycle_range_picker.dart';
import 'pickers.dart';

/// Bảng chọn khoảng ngày (từ ngày → đến ngày, tính cả hai đầu) dùng chung cho Giao dịch và Thống kê:
/// - chọn nhanh: Hôm nay, 7 / 30 ngày qua, Tháng này, Tháng trước, 3 tháng qua, Năm nay;
/// - hai ô "Từ ngày" / "Đến ngày" (bấm để chọn chính xác);
/// - lịch: bấm ngày đầu rồi kéo tới ngày cuối, hoặc chạm ngày đầu rồi chạm ngày cuối (sang tháng khác vẫn được).
Future<DateTimeRange?> showDateRangeSheet(BuildContext context, WidgetRef ref, {DateTimeRange? initial}) {
  HapticFeedback.selectionClick();
  return showModalBottomSheet<DateTimeRange>(
    context: context,
    isScrollControlled: true,
    showDragHandle: true,
    useSafeArea: true,
    sheetAnimationStyle: kSheetAnim,
    builder: (_) => _DateRangeSheet(initial: initial, firstDayOfWeek: TimeConfig.of(ref.read(storeProvider)).firstDayOfWeek),
  );
}

class _DateRangeSheet extends StatefulWidget {
  const _DateRangeSheet({required this.initial, required this.firstDayOfWeek});
  final DateTimeRange? initial;
  final int firstDayOfWeek;

  @override
  State<_DateRangeSheet> createState() => _DateRangeSheetState();
}

class _DateRangeSheetState extends State<_DateRangeSheet> {
  static final _today = dateOnly(DateTime.now());
  late DateTime start = dateOnly(widget.initial?.start ?? _today.subtract(const Duration(days: 6)));
  late DateTime? end = widget.initial == null ? _today : dateOnly(widget.initial!.end);

  /// Đổi lịch về tháng mới khi chọn nhanh / chọn ngày chính xác (lịch nhớ tháng theo key).
  int _calKey = 0;

  List<(String, DateTime, DateTime)> get _presets {
    final t = _today;
    return [
      ('Hôm nay', t, t),
      ('7 ngày qua', t.subtract(const Duration(days: 6)), t),
      ('30 ngày qua', t.subtract(const Duration(days: 29)), t),
      ('Tháng này', DateTime(t.year, t.month), DateTime(t.year, t.month + 1, 0)),
      ('Tháng trước', DateTime(t.year, t.month - 1), DateTime(t.year, t.month, 0)),
      ('3 tháng qua', DateTime(t.year, t.month - 2), t),
      ('Năm nay', DateTime(t.year), DateTime(t.year, 12, 31)),
    ];
  }

  void _set(DateTime a, DateTime? b, {bool jump = false}) => setState(() {
    var s = dateOnly(a);
    var e = b == null ? null : dateOnly(b);
    if (e != null && e.isBefore(s)) (s, e) = (e, s);
    start = s;
    end = e;
    if (jump) _calKey++;
  });

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final days = end == null ? null : end!.difference(start).inDays + 1;
    return Padding(
      padding: EdgeInsets.fromLTRB(16, 0, 16, 12 + MediaQuery.paddingOf(context).bottom),
      child: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                const Expanded(
                  child: Text('Chọn khoảng ngày', style: TextStyle(fontSize: 18, fontWeight: FontWeight.w800)),
                ),
                IconButton(tooltip: 'Đóng', onPressed: () => Navigator.pop(context), icon: const Icon(Icons.close_rounded)),
              ],
            ),
            const SizedBox(height: 4),
            SizedBox(
              height: 36,
              child: ListView(
                scrollDirection: Axis.horizontal,
                children: [
                  for (final (label, a, b) in _presets)
                    Padding(
                      padding: const EdgeInsets.only(right: 8),
                      child: ChoiceChip(
                        label: Text(label),
                        visualDensity: VisualDensity.compact,
                        selected: start == a && end == b,
                        onSelected: (_) {
                          HapticFeedback.selectionClick();
                          _set(a, b, jump: true);
                        },
                      ),
                    ),
                ],
              ),
            ),
            const SizedBox(height: 12),
            Row(
              children: [
                Expanded(child: _dateBox('Từ ngày', start, () => _pick(true))),
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 8),
                  child: Icon(Icons.arrow_forward_rounded, size: 18, color: scheme.onSurfaceVariant),
                ),
                Expanded(child: _dateBox('Đến ngày', end, () => _pick(false))),
              ],
            ),
            const SizedBox(height: 12),
            CycleRangePicker(
              key: ValueKey(_calKey),
              start: start,
              end: end,
              color: scheme.primary,
              firstDayOfWeek: widget.firstDayOfWeek,
              expectedDays: 1,
              onChanged: (a, b) => _set(a, b),
            ),
            const SizedBox(height: 6),
            Center(
              child: AnimatedSwitcher(
                duration: const Duration(milliseconds: 200),
                child: Text(
                  days == null ? 'Chạm ngày kết thúc (có thể sang tháng khác)' : '$days ngày',
                  key: ValueKey(days),
                  style: TextStyle(fontSize: 12.5, color: scheme.onSurfaceVariant, fontWeight: FontWeight.w600),
                ),
              ),
            ),
            const SizedBox(height: 12),
            FilledButton.icon(
              style: FilledButton.styleFrom(
                minimumSize: const Size.fromHeight(50),
                shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
              ),
              onPressed: end == null
                  ? null
                  : () {
                      HapticFeedback.lightImpact();
                      Navigator.pop(context, DateTimeRange(start: start, end: end!));
                    },
              icon: const Icon(Icons.check_rounded),
              label: const Text('Áp dụng', style: TextStyle(fontWeight: FontWeight.w700)),
            ),
          ],
        ),
      ),
    );
  }

  Future<void> _pick(bool isStart) async {
    final d = await showModernDatePicker(context, initial: isStart ? start : (end ?? start), title: isStart ? 'Từ ngày' : 'Đến ngày');
    if (d == null || !mounted) return;
    if (isStart) {
      _set(d, end != null && end!.isBefore(dateOnly(d)) ? d : end, jump: true);
    } else {
      _set(start, d, jump: true);
    }
  }

  Widget _dateBox(String label, DateTime? d, VoidCallback onTap) {
    final scheme = Theme.of(context).colorScheme;
    return Pressable(
      onTap: onTap,
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 200),
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
        decoration: BoxDecoration(
          color: scheme.primary.withValues(alpha: 0.07),
          borderRadius: BorderRadius.circular(14),
          border: Border.all(color: scheme.primary.withValues(alpha: 0.25)),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(label, style: TextStyle(fontSize: 11, color: scheme.onSurfaceVariant)),
            const SizedBox(height: 2),
            FittedBox(
              fit: BoxFit.scaleDown,
              alignment: Alignment.centerLeft,
              child: Text(d == null ? '—' : Fmt.date(d), style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 15)),
            ),
          ],
        ),
      ),
    );
  }
}
