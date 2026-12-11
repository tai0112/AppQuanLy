import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../core/app_style.dart';
import '../core/format.dart';
import '../core/motion.dart';
import '../core/theme.dart';
import '../core/ui.dart';
import '../data/holidays.dart';
import '../data/local_store.dart';
import '../data/lunar.dart';
import '../providers.dart';
import 'pickers.dart';

/// Màu đánh dấu ngày lễ: màu riêng của quy tắc → màu lớp do người dùng chọn → mặc định theo giao diện.
/// Luôn được chỉnh độ sáng để đủ tương phản (≥ 3:1) với nền ô lịch.
Color holidayColor(HolidayPrefs p, ColorScheme s, {HolidayRule? rule}) {
  final dark = s.brightness == Brightness.dark;
  final base = rule?.color != null
      ? hexColor(rule!.color, s.tertiary)
      : p.color == 'auto'
      ? (dark ? const Color(0xFFFFB86B) : const Color(0xFFC2410C))
      : hexColor(p.color, s.tertiary);
  return ensureContrast(base, [s.surface, s.surfaceContainerHighest], 3);
}

/// Biểu tượng đánh dấu ngày lễ trong ô lịch (chấm + số lượng khi nhiều lễ trùng ngày).
class HolidayMarker extends StatelessWidget {
  const HolidayMarker({super.key, required this.count, required this.color, this.size = 6});
  final int count;
  final Color color;
  final double size;

  @override
  Widget build(BuildContext context) {
    if (count <= 0) return const SizedBox.shrink();
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Container(
          width: size,
          height: size,
          decoration: BoxDecoration(color: color, shape: BoxShape.circle),
        ),
        if (count > 1) ...[
          const SizedBox(width: 1.5),
          Text(
            '$count',
            style: TextStyle(fontSize: size + 2, height: 1, fontWeight: FontWeight.w800, color: color),
          ),
        ],
      ],
    );
  }
}

String holidaySemantics(List<HolidayOccurrence> list) => list.isEmpty ? '' : 'Ngày lễ: ${list.map((o) => o.label).join(', ')}';

/// Một dòng ngày lễ (dùng trong bảng ngày, danh sách tháng).
class HolidayTile extends StatelessWidget {
  const HolidayTile({super.key, required this.occ, required this.prefs, this.onTap, this.showDate = false, this.countdown});
  final HolidayOccurrence occ;
  final HolidayPrefs prefs;
  final VoidCallback? onTap;
  final bool showDate;
  final String? countdown;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final color = holidayColor(prefs, scheme, rule: occ.rule);
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(12),
      child: ConstrainedBox(
        constraints: const BoxConstraints(minHeight: 48),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
          child: Row(
            children: [
              Container(
                width: 34,
                height: 34,
                alignment: Alignment.center,
                decoration: BoxDecoration(color: color.withValues(alpha: 0.14), borderRadius: BorderRadius.circular(10)),
                child: Icon(occ.rule.lunar ? Icons.brightness_3_rounded : Icons.celebration_rounded, size: 18, color: color),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(occ.label, style: const TextStyle(fontWeight: FontWeight.w700)),
                    Text(
                      [
                        if (showDate) '${Fmt.weekdays[occ.date.weekday - 1]}, ${Fmt.date(occ.date)}',
                        HolidayKind.label(occ.kind),
                        if (occ.rule.lunar) _lunarText(occ.date),
                        if (countdown != null) countdown!,
                      ].join(' · '),
                      style: TextStyle(fontSize: 12, color: scheme.onSurfaceVariant),
                    ),
                  ],
                ),
              ),
              if (onTap != null) Icon(Icons.chevron_right_rounded, color: scheme.onSurfaceVariant),
            ],
          ),
        ),
      ),
    );
  }
}

String _lunarText(DateTime d) {
  final l = LunarCalendar.fromSolar(d);
  return l == null ? '' : '${l.day}/${l.month}${l.leap ? ' nhuận' : ''} âm';
}

/// Một dòng gợi ý trong khối lịch. Danh sách đầy đủ chỉ hiện khi mở bảng.
class UpcomingHolidayRow extends StatelessWidget {
  const UpcomingHolidayRow({super.key, required this.prefs, required this.today, required this.onTapDay});

  final HolidayPrefs prefs;
  final DateTime today;
  final ValueChanged<DateTime> onTapDay;

  @override
  Widget build(BuildContext context) {
    if (!prefs.showSchedule) return const SizedBox.shrink();
    final upcoming = HolidayResolver.upcoming(prefs.activeRules, today);
    if (upcoming.isEmpty) return const SizedBox.shrink();

    final next = upcoming.first;
    final theme = Theme.of(context);
    final dateAndCountdown = '${Fmt.dateShort(next.date)} · ${_countdown(next.date)}';

    void openList() {
      _showList(context, upcoming);
    }

    return Semantics(
      button: true,
      excludeSemantics: true,
      label: 'Ngày lễ sắp tới, ${next.name}, ${Fmt.date(next.date)}, ${_countdown(next.date)}',
      onTap: openList,
      child: InkWell(
        excludeFromSemantics: true,
        onTap: openList,
        borderRadius: BorderRadius.circular(8),
        child: ConstrainedBox(
          constraints: const BoxConstraints(minHeight: 48),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 6),
            child: Row(
              children: [
                Icon(Icons.celebration_outlined, size: 16, color: holidayColor(prefs, theme.colorScheme, rule: next.rule)),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(next.name, maxLines: 1, overflow: TextOverflow.ellipsis, style: theme.textTheme.labelLarge),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    dateAndCountdown,
                    textAlign: TextAlign.end,
                    style: theme.textTheme.bodySmall?.copyWith(color: theme.colorScheme.onSurfaceVariant),
                  ),
                ),
                const SizedBox(width: 4),
                Icon(Icons.chevron_right_rounded, size: 18, color: theme.colorScheme.onSurfaceVariant),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Future<void> _showList(BuildContext context, List<HolidayOccurrence> upcoming) async {
    final selected = await showModalBottomSheet<DateTime>(
      context: context,
      showDragHandle: true,
      isScrollControlled: true,
      useSafeArea: true,
      sheetAnimationStyle: kSheetAnim,
      builder: (sheetContext) => SafeArea(
        top: false,
        child: SingleChildScrollView(
          padding: const EdgeInsets.fromLTRB(12, 0, 12, 12),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(12, 0, 12, 8),
                child: Text('Ngày lễ sắp tới', style: Theme.of(sheetContext).textTheme.titleMedium),
              ),
              for (final occ in upcoming)
                HolidayTile(
                  occ: occ,
                  prefs: prefs,
                  showDate: true,
                  countdown: _countdown(occ.date),
                  onTap: () => Navigator.pop(sheetContext, occ.date),
                ),
            ],
          ),
        ),
      ),
    );
    if (context.mounted && selected != null) onTapDay(selected);
  }

  String _countdown(DateTime date) {
    // Đếm theo ngày dân sự để ngày đổi giờ mùa hè vẫn có đúng một mốc ngày.
    final todayUtc = DateTime.utc(today.year, today.month, today.day);
    final days = DateTime.utc(date.year, date.month, date.day).difference(todayUtc).inDays;
    return switch (days) {
      0 => 'Hôm nay',
      1 => 'Ngày mai',
      _ => 'Còn $days ngày',
    };
  }
}

/// Danh sách ngày lễ của một khoảng (panel dưới lịch giao dịch). [onTapDay] → mở ngày trên lịch.
class HolidayMonthList extends StatelessWidget {
  const HolidayMonthList({super.key, required this.range, required this.prefs, required this.onTapDay});
  final HolidayRange range;
  final HolidayPrefs prefs;
  final ValueChanged<DateTime> onTapDay;

  @override
  Widget build(BuildContext context) {
    final entries = range.sorted;
    return AppCard(
      padding: const EdgeInsets.symmetric(vertical: 4),
      child: Column(
        children: [
          for (final (i, e) in entries.indexed) ...[
            if (i > 0) Divider(height: 1, indent: 56, color: Theme.of(context).colorScheme.outlineVariant.withValues(alpha: 0.35)),
            for (final o in e.value) HolidayTile(occ: o, prefs: prefs, showDate: true, onTap: () => onTapDay(e.key)),
          ],
        ],
      ),
    );
  }
}

/// Đọc cấu hình ngày lễ (theo dõi bảng cài đặt) — dùng ở các màn lịch.
HolidayPrefs watchHolidayPrefs(WidgetRef ref) => HolidayPrefs.of(ref.watchTables(const [E.appSettings]));

// ------------------------------------------------------------------------------------------------ Cài đặt

class HolidaySettingsPage extends ConsumerWidget {
  const HolidaySettingsPage({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final store = ref.watchTables(const [E.appSettings]);
    final p = HolidayPrefs.of(store);
    final scheme = Theme.of(context).colorScheme;
    void save(HolidayPrefs n) => n.save(store);
    final year = DateTime.now().year;
    final yearRange = HolidayResolver.range(p.activeRules, DateTime(year), DateTime(year + 1));

    Future<void> edit([HolidayRule? r]) async {
      final res = await showModalBottomSheet<HolidayRule>(
        context: context,
        isScrollControlled: true,
        showDragHandle: true,
        useSafeArea: true,
        sheetAnimationStyle: kSheetAnim,
        builder: (_) => _RuleEditor(initial: r),
      );
      if (res == null) return;
      final list = [...p.custom];
      final i = list.indexWhere((x) => x.id == res.id);
      if (i >= 0) {
        list[i] = res;
      } else {
        list.add(res);
      }
      save(p.copyWith(custom: list));
    }

    Future<void> delete(HolidayRule r) async {
      if (!await confirm(
        context,
        'Xoá "${r.name}"?',
        message: 'Chỉ xoá ngày tự thêm này, không ảnh hưởng giao dịch hay lịch trình.',
        ok: 'Xoá',
        danger: true,
      )) {
        return;
      }
      save(p.copyWith(custom: p.custom.where((x) => x.id != r.id).toList()));
    }

    Widget colorDot(String value, {Color? color, Widget? child}) {
      final selected = p.color.toUpperCase() == value.toUpperCase();
      return Semantics(
        button: true,
        selected: selected,
        label: value == 'auto' ? 'Màu tự động' : 'Màu $value',
        child: Pressable(
          onTap: () => save(p.copyWith(color: value)),
          child: AnimatedContainer(
            duration: Duration(milliseconds: Motion.of(context) ? 0 : 200),
            width: 36,
            height: 36,
            margin: const EdgeInsets.only(right: 8),
            decoration: BoxDecoration(
              color: color,
              borderRadius: BorderRadius.circular(12),
              border: Border.all(color: selected ? scheme.onSurface : scheme.outlineVariant, width: selected ? 2.5 : 1),
            ),
            child: child,
          ),
        ),
      );
    }

    final marker = holidayColor(p, scheme);
    return Scaffold(
      appBar: AppBar(title: const Text('Ngày nghỉ lễ')),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(16, 0, 16, 40),
        children: [
          Text(
            'Ngày lễ chỉ hiển thị trên lịch: không tạo giao dịch, sự kiện hay thông báo, không đổi tổng thu chi.',
            style: TextStyle(fontSize: 13, color: scheme.onSurfaceVariant),
          ),
          FormSection(
            title: 'Bộ ngày lễ',
            children: [
              SwitchListTile(
                contentPadding: const EdgeInsets.symmetric(horizontal: 4),
                title: const Text('Ngày lễ Việt Nam'),
                subtitle: const Text('Tết Dương lịch, Tết Nguyên đán, Giỗ Tổ, 30/4, 1/5, 2/9'),
                value: p.presetVn,
                onChanged: (v) => save(p.copyWith(presetVn: v)),
              ),
              if (p.presetVn) ...[
                for (final r in p.presetRules)
                  CheckboxListTile(
                    contentPadding: const EdgeInsets.only(left: 16, right: 4),
                    dense: true,
                    value: r.enabled,
                    title: Text(r.name),
                    subtitle: Text(r.describe()),
                    onChanged: (v) {
                      final o = {...p.overrides};
                      o[r.id] = {...?o[r.id], 'enabled': v == true};
                      save(p.copyWith(overrides: o));
                    },
                  ),
                Padding(
                  padding: const EdgeInsets.fromLTRB(4, 4, 4, 10),
                  child: Text(
                    'Đây là các mốc ngày lễ (${HolidayCatalog.vnSource}). Số ngày nghỉ Tết / Quốc khánh và nghỉ bù được công bố riêng '
                    'từng năm — ứng dụng không tự suy ra; bạn có thể tự thêm khi đã có thông báo chính thức.',
                    style: TextStyle(fontSize: 12, color: scheme.onSurfaceVariant),
                  ),
                ),
              ],
            ],
          ),
          FormSection(
            title: 'Ngày tự thêm',
            children: [
              if (p.custom.isEmpty)
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: 12, horizontal: 4),
                  child: Text('Chưa có — thêm ngày nghỉ riêng, nghỉ bù hay ngày nghỉ chính thức của năm.', style: TextStyle(color: scheme.onSurfaceVariant)),
                ),
              for (final r in p.custom)
                ListTile(
                  contentPadding: const EdgeInsets.only(left: 4),
                  leading: Icon(r.lunar ? Icons.brightness_3_rounded : Icons.event_available_rounded, color: holidayColor(p, scheme, rule: r)),
                  title: Text(r.name, style: TextStyle(decoration: r.enabled ? null : TextDecoration.lineThrough)),
                  subtitle: Text('${HolidayKind.label(r.kind)} · ${r.describe()}'),
                  onTap: () => edit(r),
                  trailing: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Switch(
                        value: r.enabled,
                        onChanged: (v) => save(p.copyWith(custom: [for (final x in p.custom) x.id == r.id ? x.copyWith(enabled: v) : x])),
                      ),
                      IconButton(tooltip: 'Xoá', icon: const Icon(Icons.delete_outline_rounded), onPressed: () => delete(r)),
                    ],
                  ),
                ),
              Align(
                alignment: Alignment.centerLeft,
                child: TextButton.icon(onPressed: () => edit(), icon: const Icon(Icons.add_rounded), label: const Text('Thêm ngày nghỉ')),
              ),
            ],
          ),
          FormSection(
            title: 'Hiển thị trên lịch',
            children: [
              SwitchListTile(
                contentPadding: const EdgeInsets.symmetric(horizontal: 4),
                title: const Text('Lịch giao dịch'),
                value: p.showTx,
                onChanged: (v) => save(p.copyWith(showTx: v)),
              ),
              SwitchListTile(
                contentPadding: const EdgeInsets.symmetric(horizontal: 4),
                title: const Text('Lịch trình'),
                value: p.showSchedule,
                onChanged: (v) => save(p.copyWith(showSchedule: v)),
              ),
              SwitchListTile(
                contentPadding: const EdgeInsets.symmetric(horizontal: 4),
                title: const Text('Lịch chi tiêu (thống kê)'),
                value: p.showStats,
                onChanged: (v) => save(p.copyWith(showStats: v)),
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(4, 8, 4, 4),
                child: Text(
                  'Màu đánh dấu',
                  style: TextStyle(fontWeight: FontWeight.w600, color: scheme.onSurface),
                ),
              ),
              SizedBox(
                height: 44,
                child: ListView(
                  scrollDirection: Axis.horizontal,
                  children: [
                    colorDot(
                      'auto',
                      child: const Center(
                        child: Text('A', style: TextStyle(fontWeight: FontWeight.w800)),
                      ),
                    ),
                    for (final c in AppColors.palette) colorDot(colorHex(c), color: c),
                  ],
                ),
              ),
              // Xem trước: ô lịch có đánh dấu
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 10),
                child: Row(
                  children: [
                    for (final (d, n) in const [(1, 1), (2, 0), (30, 2)])
                      Container(
                        width: 48,
                        height: 48,
                        margin: const EdgeInsets.only(right: 8),
                        decoration: BoxDecoration(
                          color: scheme.surfaceContainerHighest.withValues(alpha: 0.4),
                          borderRadius: BorderRadius.circular(8),
                          border: Border.all(color: scheme.outlineVariant.withValues(alpha: 0.5)),
                        ),
                        child: Column(
                          mainAxisAlignment: MainAxisAlignment.center,
                          children: [
                            Text('$d', style: const TextStyle(fontWeight: FontWeight.w700)),
                            const SizedBox(height: 3),
                            SizedBox(
                              height: 9,
                              child: HolidayMarker(count: n, color: marker),
                            ),
                          ],
                        ),
                      ),
                    Expanded(
                      child: Text('Xem trước đánh dấu', style: TextStyle(fontSize: 12, color: scheme.onSurfaceVariant)),
                    ),
                  ],
                ),
              ),
            ],
          ),
          if (p.anyActive) ...[
            Padding(
              padding: const EdgeInsets.fromLTRB(4, 20, 4, 8),
              child: Text('Năm $year', style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w800)),
            ),
            if (yearRange.isEmpty)
              Text('Không có ngày nào trong năm nay.', style: TextStyle(color: scheme.onSurfaceVariant))
            else
              HolidayMonthList(range: yearRange, prefs: p, onTapDay: (_) {}),
          ],
          const SizedBox(height: 16),
          Text('Lưu ngay và đồng bộ sang các máy khác của bạn.', style: TextStyle(color: scheme.onSurfaceVariant, fontSize: 13)),
          TextButton(
            onPressed: () => save(HolidayPrefs(custom: p.custom)),
            child: const Text('Khôi phục mặc định (giữ ngày tự thêm)'),
          ),
        ],
      ),
    );
  }
}

/// Bảng thêm / sửa ngày tự thêm.
class _RuleEditor extends StatefulWidget {
  const _RuleEditor({this.initial});
  final HolidayRule? initial;

  @override
  State<_RuleEditor> createState() => _RuleEditorState();
}

class _RuleEditorState extends State<_RuleEditor> {
  late final name = TextEditingController(text: widget.initial?.name ?? '');
  late String kind = widget.initial?.kind ?? HolidayKind.personal;
  late bool lunar = widget.initial?.lunar ?? false;
  late bool repeats = widget.initial?.repeats ?? false;
  late int days = widget.initial?.days ?? 1;
  late DateTime solar = _initialSolar();
  late LunarDate lunarDate = _initialLunar();

  DateTime _initialSolar() {
    final r = widget.initial;
    if (r == null || r.lunar) return DateTime(DateTime.now().year, DateTime.now().month, DateTime.now().day);
    final y = r.year ?? DateTime.now().year;
    final d = DateTime(y, r.month, r.day);
    return d.month == r.month ? d : DateTime(y, r.month, 28);
  }

  LunarDate _initialLunar() {
    final r = widget.initial;
    if (r != null && r.lunar) return LunarDate(r.day, r.month, r.year ?? DateTime.now().year, leap: r.leap);
    return LunarCalendar.fromSolar(DateTime.now()) ?? LunarDate(1, 1, DateTime.now().year);
  }

  @override
  void dispose() {
    name.dispose();
    super.dispose();
  }

  void submit() {
    final n = name.text.trim();
    if (n.isEmpty) return;
    Navigator.pop(
      context,
      HolidayRule(
        id: widget.initial?.id ?? 'c.${newId()}',
        name: n,
        kind: kind,
        lunar: lunar,
        month: lunar ? lunarDate.month : solar.month,
        day: lunar ? lunarDate.day : solar.day,
        leap: lunar && lunarDate.leap,
        year: repeats ? null : (lunar ? lunarDate.year : solar.year),
        days: days,
        enabled: widget.initial?.enabled ?? true,
        color: widget.initial?.color,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final dateText = lunar
        ? '${lunarDate.day}/${lunarDate.month}${lunarDate.leap ? ' nhuận' : ''}${repeats ? '' : '/${lunarDate.year}'} âm lịch'
        : (repeats ? '${solar.day}/${solar.month} hằng năm' : Fmt.date(solar));
    return FormSheetBody(
      dirty: () => [name.text, kind, lunar, repeats, days, solar, lunarDate].join('|'),
      listen: [name],
      dirtyMessage: 'Ngày lễ chưa được lưu.',
      action: ValueListenableBuilder(
        valueListenable: name,
        builder: (_, v, _) => FormSaveButton(label: widget.initial == null ? 'Thêm' : 'Lưu', onPressed: v.text.trim().isEmpty ? null : submit),
      ),
      children: [
        FormSheetHeader(title: widget.initial == null ? 'Thêm ngày nghỉ' : 'Sửa ngày nghỉ', icon: Icons.beach_access_rounded),
        TextField(
          controller: name,
          autofocus: widget.initial == null,
          maxLength: 80,
          textCapitalization: TextCapitalization.sentences,
          decoration: const InputDecoration(labelText: 'Tên', hintText: 'Ví dụ: Nghỉ bù Quốc khánh'),
        ),
        Wrap(
          spacing: 8,
          runSpacing: 4,
          children: [
            for (final k in HolidayKind.all) ChoiceChip(label: Text(HolidayKind.label(k)), selected: kind == k, onSelected: (_) => setState(() => kind = k)),
          ],
        ),
        const SizedBox(height: 8),
        SegmentedButton<bool>(
          segments: const [
            ButtonSegment(value: false, label: Text('Dương lịch')),
            ButtonSegment(value: true, label: Text('Âm lịch')),
          ],
          selected: {lunar},
          onSelectionChanged: (s) => setState(() => lunar = s.first),
        ),
        const SizedBox(height: 4),
        ListTile(
          contentPadding: EdgeInsets.zero,
          leading: Icon(lunar ? Icons.brightness_3_rounded : Icons.event_rounded, color: scheme.primary),
          title: const Text('Ngày bắt đầu'),
          subtitle: Text(dateText),
          trailing: const Icon(Icons.edit_calendar_rounded),
          onTap: () async {
            if (lunar) {
              final d = await showLunarDatePicker(context, initial: lunarDate);
              if (d != null) setState(() => lunarDate = d);
            } else {
              final d = await showModernDatePicker(context, initial: solar);
              if (d != null) setState(() => solar = DateTime(d.year, d.month, d.day));
            }
          },
        ),
        SwitchListTile(
          contentPadding: EdgeInsets.zero,
          title: const Text('Lặp lại hằng năm'),
          subtitle: Text(repeats ? 'Cùng ngày mỗi năm${lunar ? ' (âm lịch)' : ''}' : 'Chỉ năm đã chọn'),
          value: repeats,
          onChanged: (v) => setState(() => repeats = v),
        ),
        if (!lunar && solar.month == 2 && solar.day == 29 && repeats)
          Text('Ngày 29/2 chỉ hiện ở năm nhuận (không tự dời).', style: TextStyle(fontSize: 12, color: scheme.onSurfaceVariant)),
        if (lunar && lunarDate.day == 30)
          Text('Năm có tháng thiếu (29 ngày) sẽ không hiện ngày 30 (không tự dời).', style: TextStyle(fontSize: 12, color: scheme.onSurfaceVariant)),
        Row(
          children: [
            const Expanded(child: Text('Số ngày liên tiếp')),
            IconButton(tooltip: 'Bớt', onPressed: days > 1 ? () => setState(() => days--) : null, icon: const Icon(Icons.remove_rounded)),
            Text('$days', style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 16)),
            IconButton(tooltip: 'Thêm', onPressed: days < 60 ? () => setState(() => days++) : null, icon: const Icon(Icons.add_rounded)),
          ],
        ),
      ],
    );
  }
}
