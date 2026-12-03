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

/// Kết quả chọn kỳ xem: hoặc theo một [month] cụ thể, hoặc theo [range] (từ ngày → đến ngày).
typedef PeriodSelection = ({DateTime? month, DateTimeRange? range});

/// Bảng chọn thời gian với 2 chế độ: **Theo tháng** (chạm nhanh 1 tháng bất kỳ) hoặc **Khoảng ngày**.
Future<PeriodSelection?> showPeriodSheet(
  BuildContext context,
  WidgetRef ref, {
  required DateTime initialMonth,
  DateTimeRange? initialRange,
}) {
  HapticFeedback.selectionClick();
  return showModalBottomSheet<PeriodSelection>(
    context: context,
    isScrollControlled: true,
    showDragHandle: true,
    useSafeArea: true,
    sheetAnimationStyle: kSheetAnim,
    builder: (_) => _DateRangeSheet(
      initial: initialRange,
      initialMonth: initialMonth,
      allowMonthMode: true,
      firstDayOfWeek: TimeConfig.of(ref.read(storeProvider)).firstDayOfWeek,
    ),
  );
}

/// Bảng chọn khoảng ngày (từ ngày → đến ngày, tính cả hai đầu) dùng chung cho Giao dịch và Thống kê:
/// - chọn nhanh: Hôm nay, 7 / 30 ngày qua, Tháng này, Tháng trước, 3 tháng qua, Năm nay;
/// - hai ô "Từ ngày" / "Đến ngày" (bấm để chọn chính xác);
/// - lịch: bấm ngày đầu rồi kéo tới ngày cuối, hoặc chạm ngày đầu rồi chạm ngày cuối (sang tháng khác vẫn được).
Future<DateTimeRange?> showDateRangeSheet(BuildContext context, WidgetRef ref, {DateTimeRange? initial}) async {
  HapticFeedback.selectionClick();
  final res = await showModalBottomSheet<PeriodSelection>(
    context: context,
    isScrollControlled: true,
    showDragHandle: true,
    useSafeArea: true,
    sheetAnimationStyle: kSheetAnim,
    builder: (_) => _DateRangeSheet(
      initial: initial,
      initialMonth: initial?.end ?? DateTime.now(),
      allowMonthMode: false,
      firstDayOfWeek: TimeConfig.of(ref.read(storeProvider)).firstDayOfWeek,
    ),
  );
  return res?.range;
}

class _DateRangeSheet extends StatefulWidget {
  const _DateRangeSheet({
    required this.initial,
    required this.initialMonth,
    required this.allowMonthMode,
    required this.firstDayOfWeek,
  });
  final DateTimeRange? initial;
  final DateTime initialMonth;
  final bool allowMonthMode;
  final int firstDayOfWeek;

  @override
  State<_DateRangeSheet> createState() => _DateRangeSheetState();
}

class _DateRangeSheetState extends State<_DateRangeSheet> {
  static final _today = dateOnly(DateTime.now());
  late bool _monthMode = widget.allowMonthMode && widget.initial == null;
  late int _year = widget.initialMonth.year;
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
                Expanded(
                  child: Text(
                    _monthMode ? 'Chọn tháng' : 'Chọn khoảng ngày',
                    style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w800),
                  ),
                ),
                IconButton(tooltip: 'Đóng', onPressed: () => Navigator.pop(context), icon: const Icon(Icons.close_rounded)),
              ],
            ),
            if (widget.allowMonthMode) ...[
              const SizedBox(height: 6),
              SegmentedButton<bool>(
                showSelectedIcon: false,
                segments: const [
                  ButtonSegment(value: true, icon: Icon(Icons.calendar_view_month_rounded, size: 17), label: Text('Theo tháng')),
                  ButtonSegment(value: false, icon: Icon(Icons.date_range_rounded, size: 17), label: Text('Khoảng ngày')),
                ],
                selected: {_monthMode},
                onSelectionChanged: (s) => setState(() => _monthMode = s.first),
              ),
            ],
            const SizedBox(height: 10),
            if (_monthMode) ...[
              _buildMonthGrid(scheme),
            ] else ...[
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
                        Navigator.pop(context, (month: null, range: DateTimeRange(start: start, end: end!)));
                      },
                icon: const Icon(Icons.check_rounded),
                label: const Text('Áp dụng', style: TextStyle(fontWeight: FontWeight.w700)),
              ),
            ],
          ],
        ),
      ),
    );
  }

  Widget _buildMonthGrid(ColorScheme scheme) {
    final now = DateTime.now();
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            IconButton.filledTonal(
              onPressed: () => setState(() => _year--),
              icon: const Icon(Icons.chevron_left_rounded),
            ),
            Text('Năm $_year', style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w800)),
            IconButton.filledTonal(
              onPressed: () => setState(() => _year++),
              icon: const Icon(Icons.chevron_right_rounded),
            ),
          ],
        ),
        const SizedBox(height: 12),
        GridView.count(
          crossAxisCount: 3,
          shrinkWrap: true,
          physics: const NeverScrollableScrollPhysics(),
          mainAxisSpacing: 8,
          crossAxisSpacing: 8,
          childAspectRatio: 2.2,
          children: [
            for (var m = 1; m <= 12; m++)
              Builder(
                builder: (_) {
                  final selected = widget.initial == null && _year == widget.initialMonth.year && m == widget.initialMonth.month;
                  final isCurrent = _year == now.year && m == now.month;
                  return InkWell(
                    borderRadius: BorderRadius.circular(12),
                    onTap: () {
                      HapticFeedback.lightImpact();
                      Navigator.pop(context, (month: DateTime(_year, m, 15), range: null));
                    },
                    child: Container(
                      alignment: Alignment.center,
                      decoration: BoxDecoration(
                        color: selected
                            ? scheme.primary
                            : isCurrent
                                ? scheme.primary.withValues(alpha: 0.10)
                                : scheme.surfaceContainerHighest.withValues(alpha: 0.5),
                        borderRadius: BorderRadius.circular(12),
                        border: isCurrent && !selected ? Border.all(color: scheme.primary, width: 1.5) : null,
                      ),
                      child: Text(
                        'Tháng $m',
                        style: TextStyle(
                          fontWeight: selected || isCurrent ? FontWeight.w800 : FontWeight.w600,
                          color: selected ? scheme.onPrimary : (isCurrent ? scheme.primary : scheme.onSurface),
                        ),
                      ),
                    ),
                  );
                },
              ),
          ],
        ),
        const SizedBox(height: 8),
        if (_year != now.year || widget.initialMonth.month != now.month || widget.initial != null)
          TextButton.icon(
            onPressed: () {
              HapticFeedback.lightImpact();
              Navigator.pop(context, (month: DateTime(now.year, now.month, 15), range: null));
            },
            icon: const Icon(Icons.today_rounded, size: 18),
            label: Text('Về tháng này (${now.month}/${now.year})'),
          ),
      ],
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
