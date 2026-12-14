import 'dart:async';
import 'dart:math' as math;
import 'dart:ui' show FontFeature, lerpDouble;

import 'package:flutter/gestures.dart' show DragStartBehavior;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_animate/flutter_animate.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:table_calendar/table_calendar.dart';

import '../core/app_style.dart';
import '../core/format.dart';
import '../core/icons.dart';
import '../core/theme.dart';
import '../core/ui.dart';
import '../data/api.dart';
import '../data/calendar_look.dart';
import '../data/holidays.dart';
import '../data/important_dates.dart';
import '../data/reminder_engine.dart';
import '../data/local_store.dart';
import '../data/location.dart';
import '../data/logic.dart';
import '../data/lunar.dart';
import '../data/models.dart';
import '../data/activity_time_defaults.dart';
import '../data/schedule_index.dart';
import '../data/schedule_time.dart';
import '../data/time_config.dart';
import '../providers.dart';
import 'categories.dart';
import 'common.dart';
import 'holidays_view.dart';
import 'important_dates.dart';
import 'relationship_action.dart';
import '../core/motion.dart';

const _kinds = {1: ('Đi chơi', Icons.beach_access_rounded), 2: ('Công việc', Icons.work_rounded), 99: ('Khác', Icons.event_rounded)};

/// Lịch trình diễn ra trong [from, to). Hỏi đúng 1 ngày → tra chỉ mục dựng sẵn (nhanh); khoảng khác → tính trực tiếp.
List<(DateTime, EventRec)> occurrencesIn(LocalStore store, DateTime from, DateTime to) {
  final idx = ScheduleIndex.of(store);
  if (to.difference(from).inHours == 24 && from == dateOnly(from)) return idx.on(from);
  return [
    for (final e in idx.events)
      for (final o in Recurrence.occurrences(e, from, to)) (o, e),
  ]..sort((a, b) => a.$1.compareTo(b.$1));
}

/// Các ngày của một lần diễn ra: từ ngày bắt đầu tới ngày kết thúc (lịch có giờ: kết thúc là biên mở → 23:00–00:00 chỉ 1 ngày;
/// lịch lặp qua đêm → ngày của lần đó và hôm sau). Tối đa 31 ngày.
List<DateTime> eventDays(EventRec e, DateTime occurrence) {
  final start = e.rrule != null ? occurrence : e.startAt;
  final dur = e.endAt?.difference(e.startAt);
  return ScheduleTime.spanDays(start, dur == null ? null : start.add(dur), allDay: e.isAllDay);
}

/// Hoạt động theo giờ của lịch trình trong một ngày, sắp theo giờ.
List<EventItemRec> eventItemsOn(LocalStore store, String eventId, DateTime day) => ScheduleIndex.of(store).itemsOn(eventId, day);

// ============================================================================ Danh sách lịch trình

/// Lịch trình: timeline theo ngày hoặc lịch tháng; lời mời từ bạn bè.
class SchedulePage extends ConsumerStatefulWidget {
  const SchedulePage({super.key});

  @override
  ConsumerState<SchedulePage> createState() => _SchedulePageState();
}

class _SchedulePageState extends ConsumerState<SchedulePage> {
  DateTime day = dateOnly(DateTime.now());

  /// Kiểu xem: 0 = ngày (dải tuần + danh sách), 1 = cả tuần (lưới giờ), 2 = tháng. Nhớ trên máy.
  late int view = (int.tryParse(ref.read(storeProvider).meta('scheduleView') ?? '') ?? 0).clamp(0, 2);
  bool get monthView => view == 2;

  void _setView(int v) {
    if (v == view) return;
    setState(() {
      view = v;
      _viewSwitching = true;
    });
    ref.read(storeProvider).setMeta('scheduleView', '$v');
    _viewTimer?.cancel();
    _viewTimer = Timer(const Duration(milliseconds: 420), () {
      if (mounted) setState(() => _viewSwitching = false);
    });
  }

  /// Đang chuyển Ngày / Tuần / Tháng (chiều cao khối lịch co giãn mượt trong lúc này).
  bool _viewSwitching = false;
  Timer? _viewTimer;

  @override
  void dispose() {
    _viewTimer?.cancel();
    super.dispose();
  }

  // Chỉ số trang của pager: tháng = năm*12 + tháng; tuần = số tuần kể từ 1900-01-01 (Thứ 2) lệch theo ngày đầu tuần.
  static int _monthIndex(DateTime d) => d.year * 12 + d.month - 1;
  static DateTime _monthOf(int i) => DateTime(i ~/ 12, i % 12 + 1);
  static int _weekShift(int fdw) => (fdw - 1) % 7;
  static int _weekIndex(DateTime start, int fdw) =>
      (DateTime.utc(start.year, start.month, start.day).difference(DateTime.utc(1900)).inDays - _weekShift(fdw)) ~/ 7;
  static DateTime _weekOf(int i, int fdw) => DateTime(1900, 1, 1 + _weekShift(fdw) + i * 7);

  /// Người dùng vuốt lưới tháng sang trang [i]: tiêu đề + ngày chọn đổi theo (ngày 1 của tháng mới, như nút ‹ ›).
  void _onMonthSwiped(int i) {
    final m = _monthOf(i);
    if (m.year == day.year && m.month == day.month) return;
    Haptic.selectionClick();
    setState(() {
      _dir = m.isAfter(day) ? 1 : -1;
      day = m;
    });
  }

  /// Vuốt dải tuần (kiểu Ngày): giữ cùng thứ trong tuần mới.
  void _onWeekSwiped(int i, int fdw, DateTime curStart) {
    final ws = _weekOf(i, fdw);
    if (isSameDay(ws, curStart)) return;
    Haptic.selectionClick();
    final offset = DateTime.utc(day.year, day.month, day.day).difference(DateTime.utc(curStart.year, curStart.month, curStart.day)).inDays;
    setState(() {
      _dir = ws.isAfter(curStart) ? 1 : -1;
      day = DateTime(ws.year, ws.month, ws.day + offset);
    });
  }

  /// Tab: 0 = Lịch trình, 1 = Ngày quan trọng. Nhớ trên máy.
  late int tab = (int.tryParse(ref.read(storeProvider).meta('scheduleTab') ?? '') ?? 0).clamp(0, 1);

  void _setTab(int v) {
    Haptic.selectionClick();
    setState(() => tab = v);
    ref.read(storeProvider).setMeta('scheduleTab', '$v');
  }

  /// Bảng nhỏ chọn ngày đầu tuần (dùng chung cho mọi lịch trong app).
  void _pickFirstDay() => showModalBottomSheet<void>(
    context: context,
    showDragHandle: true,
    sheetAnimationStyle: kSheetAnim,
    builder: (c) => SafeArea(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(20, 0, 20, 24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text('Ngày đầu tuần', style: TextStyle(fontSize: 18, fontWeight: FontWeight.w800)),
            const SizedBox(height: 4),
            const Text('Áp dụng cho mọi lịch trong ứng dụng', style: TextStyle(fontSize: 12)),
            const SizedBox(height: 16),
            const FirstDayPicker(),
            const SizedBox(height: 18),
            const Text('Trục giờ', style: TextStyle(fontSize: 15, fontWeight: FontWeight.w800)),
            const SizedBox(height: 8),
            const ScheduleRangeToggle(),
            const SizedBox(height: 8),
            TextButton.icon(
              onPressed: () {
                Navigator.pop(c);
                context.push('/settings/time');
              },
              icon: const Icon(Icons.schedule_rounded, size: 18),
              label: const Text('Thời gian & lịch (giờ ưu tiên, bước làm tròn, nhắc)'),
            ),
          ],
        ),
      ),
    ),
  );
  List<Map<String, dynamic>> invitations = [];

  @override
  void initState() {
    super.initState();
    _loadInvites();
  }

  Future<void> _loadInvites() async {
    if (!ref.read(sessionProvider).isLoggedIn) return;
    try {
      final r = await ref.read(apiProvider).get<List<dynamic>>('/events/invitations');
      if (mounted) setState(() => invitations = r.cast<Map<String, dynamic>>());
    } catch (_) {}
  }

  Future<void> _respond(String eventId, bool accept) async {
    try {
      await ref.read(apiProvider).post('/events/$eventId/respond', {'accept': accept});
      await ref.read(syncProvider).sync();
      await _loadInvites();
    } on ApiException catch (e) {
      if (mounted) showToast(context, e.message, error: true);
    }
  }

  int _dir = 1; // hướng trượt khi đổi tuần/tháng

  /// Chọn ngày, nhớ hướng (trước/sau) để hiệu ứng trượt đúng chiều.
  void _select(DateTime d) {
    if (isSameDay(d, day)) return;
    setState(() {
      _dir = d.isAfter(day) ? 1 : -1;
      day = d;
    });
  }

  /// Lùi/tiến 1 tuần (dạng tuần) hoặc 1 tháng (dạng tháng).
  void _shift(int delta) {
    Haptic.selectionClick();
    setState(() {
      _dir = delta;
      day = monthView ? DateTime(day.year, day.month + delta, 1) : day.add(Duration(days: 7 * delta));
    });
  }

  /// Một ngày trong dải tuần: thứ, ngày, tối đa 3 chấm màu theo các lịch trình trong ngày.
  List<HolidayOccurrence> _holidaysOn(LocalStore store, DateTime d) {
    final hp = HolidayPrefs.of(store);
    if (!hp.showSchedule) return const [];
    return HolidayResolver.range(hp.activeRules, d, DateTime(d.year, d.month, d.day + 1)).on(d);
  }

  Widget _weekCell(LocalStore store, DateTime d, {required bool showLunar}) {
    final scheme = Theme.of(context).colorScheme;
    final look = CalendarLook.of(store);
    final sel = isSameDay(d, day);
    final isToday = isSameDay(d, DateTime.now());
    final evs = occurrencesIn(store, d, d.add(const Duration(days: 1)));
    final wc = look.weekdayColor(d.weekday, scheme);
    final hp = HolidayPrefs.of(store);
    final hol = hp.showSchedule ? HolidayResolver.range(hp.activeRules, d, DateTime(d.year, d.month, d.day + 1)).on(d) : const <HolidayOccurrence>[];
    return Pressable(
      onTap: () {
        Haptic.selectionClick();
        _select(d);
      },
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 280),
        curve: Curves.easeOutCubic,
        height: 76,
        margin: const EdgeInsets.symmetric(horizontal: 2.5),
        decoration: BoxDecoration(
          gradient: sel
              ? LinearGradient(begin: Alignment.topCenter, end: Alignment.bottomCenter, colors: [scheme.primary, accentOf(scheme.primary, hue: 18)])
              : null,
          color: sel ? null : (isToday ? scheme.primary.withValues(alpha: 0.10) : scheme.surfaceContainerHigh.withValues(alpha: 0.6)),
          borderRadius: BorderRadius.circular(18),
          border: isToday && !sel ? Border.all(color: scheme.primary.withValues(alpha: 0.6), width: 1.4) : null,
          boxShadow: sel ? [BoxShadow(color: scheme.primary.withValues(alpha: 0.4), blurRadius: 12, offset: const Offset(0, 5))] : null,
        ),
        // Ô ngày trong dải tuần rất hẹp (1/7 màn): chữ lớn thì thu nhỏ vừa ô thay vì tràn, vẫn đọc được qua Semantics
        child: FittedBox(
          fit: BoxFit.scaleDown,
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Semantics(
                label: hol.isEmpty ? null : holidaySemantics(hol),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      Fmt.weekdaysShort[d.weekday - 1],
                      style: TextStyle(
                        fontSize: 11,
                        fontWeight: FontWeight.w600,
                        color: sel ? scheme.onPrimary.withValues(alpha: 0.85) : (wc ?? scheme.onSurfaceVariant),
                      ),
                    ),
                    if (hol.isNotEmpty) ...[
                      const SizedBox(width: 2),
                      HolidayMarker(count: hol.length, color: sel ? scheme.onPrimary : holidayColor(hp, scheme), size: 5),
                    ],
                  ],
                ),
              ),
              const SizedBox(height: 2),
              AnimatedScale(
                scale: sel ? 1.12 : 1,
                duration: const Duration(milliseconds: 250),
                curve: Curves.easeOutBack,
                child: Text(
                  '${d.day}',
                  style: TextStyle(fontWeight: FontWeight.w900, fontSize: 19, color: sel ? scheme.onPrimary : (isToday ? scheme.primary : null)),
                ),
              ),
              const SizedBox(height: 1),
              if (showLunar)
                Text(
                  LunarCalendar.shortLabel(d),
                  style: TextStyle(
                    fontSize: 9.5,
                    fontWeight: FontWeight.w600,
                    color: sel ? scheme.onPrimary.withValues(alpha: 0.85) : scheme.onSurfaceVariant,
                  ),
                ),
              const SizedBox(height: 3),
              SizedBox(
                height: 6,
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    for (final (_, e) in evs.take(3))
                      Container(
                        width: 6,
                        height: 6,
                        margin: const EdgeInsets.symmetric(horizontal: 1.2),
                        decoration: BoxDecoration(
                          shape: BoxShape.circle,
                          color: sel ? scheme.onPrimary : hexColor(e.color, scheme.primary),
                          border: sel ? null : Border.all(color: scheme.surface.withValues(alpha: 0.6), width: 0.5),
                        ),
                      ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final store = ref.watchTables(scheduleTables);
    final showLunar = ref.watch(lunarPrefsProvider.select((p) => p.showSchedule));
    final scheme = Theme.of(context).colorScheme;
    final cfg = TimeConfig.of(store);
    final fdw = cfg.firstDayOfWeek; // 1 = Thứ 2 … 7 = Chủ nhật
    final start = cfg.weekStart(day);
    final items = occurrencesIn(store, day, day.add(const Duration(days: 1)));
    return Scaffold(
      appBar: AppBar(
        title: const Text('Lịch trình'),
        actions: [
          AnimatedSwitcher(
            duration: const Duration(milliseconds: 200),
            child: tab == 0
                ? IconButton(key: const ValueKey(0), tooltip: 'Ngày đầu tuần', onPressed: _pickFirstDay, icon: const Icon(Icons.tune_rounded))
                : const SizedBox(key: ValueKey(1), width: 48),
          ),
        ],
        bottom: PreferredSize(
          preferredSize: const Size.fromHeight(56),
          child: Padding(
            padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
            child: SegmentTabs<int>(
              value: tab,
              values: const [0, 1],
              labels: const ['Lịch trình', 'Ngày quan trọng'],
              icons: const [Icons.event_note_rounded, Icons.star_rounded],
              height: 44,
              onChanged: _setTab,
            ),
          ),
        ),
      ),
      floatingActionButton: FloatingActionButton(
        tooltip: tab == 0 ? 'Thêm lịch' : 'Thêm ngày quan trọng',
        onPressed: () => context.push('/schedule/edit', extra: tab == 0 ? {'date': day} : {'important': true}),
        child: const Icon(Icons.add_rounded, size: 30),
      ),
      body: AnimatedSwitcher(
        duration: const Duration(milliseconds: 260),
        switchInCurve: Curves.easeOutCubic,
        switchOutCurve: Curves.easeInCubic,
        transitionBuilder: (c, a) => FadeTransition(
          opacity: a,
          child: SlideTransition(
            position: Tween(begin: Offset(c.key == const ValueKey('important') ? 0.06 : -0.06, 0), end: Offset.zero).animate(a),
            child: c,
          ),
        ),
        child: tab == 1 ? const ImportantDatesView(key: ValueKey('important')) : _calendarBody(store, scheme, fdw, start, items, showLunar),
      ),
    );
  }

  Widget _calendarBody(LocalStore store, ColorScheme scheme, int fdw, DateTime start, List<(DateTime, EventRec)> items, bool showLunar) {
    final holidayPrefs = HolidayPrefs.of(store);
    // Vuốt từ mép trái / phải màn hình để lùi / tiến một tuần hoặc một tháng (theo kiểu xem).
    return KeyedSubtree(
      key: const ValueKey('calendar'),
      child: EdgeSwipe(
        onPrev: () => _shift(-1),
        onNext: () => _shift(1),
        child: RefreshIndicator(
          onRefresh: () async {
            await ref.read(syncProvider).sync();
            await _loadInvites();
          },
          child: ListView(
            padding: const EdgeInsets.fromLTRB(16, 0, 16, 100),
            children: [
              for (final inv in invitations)
                Padding(
                  padding: const EdgeInsets.only(bottom: 8),
                  child: AppCard(
                    color: scheme.primaryContainer,
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text('${(inv['owner'] as Map)['displayName']} mời bạn tham gia', style: const TextStyle(fontSize: 12)),
                        Text(inv['title'] as String, style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 16)),
                        Text(Fmt.dateTime(DateTime.parse(inv['startAt'] as String).toLocal())),
                        Row(
                          mainAxisAlignment: MainAxisAlignment.end,
                          children: [
                            TextButton(onPressed: () => _respond(inv['eventId'] as String, false), child: const Text('Từ chối')),
                            FilledButton(
                              style: FilledButton.styleFrom(minimumSize: const Size(64, 38)),
                              onPressed: () => _respond(inv['eventId'] as String, true),
                              child: const Text('Tham gia'),
                            ),
                          ],
                        ),
                      ],
                    ),
                  ).fx().fadeIn().slideY(begin: -0.2),
                ),
              // Khối lịch: tiêu đề tháng + Hôm nay + Tuần/Tháng, bên dưới là dải tuần hoặc lịch tháng (chỉ dựng phần đang hiện)
              AppCard(
                padding: const EdgeInsets.fromLTRB(10, 10, 10, 12),
                child: Column(
                  children: [
                    // Một hàng gọn: [‹ Tháng 12, 2026 ›] … [hôm nay] [Ngày|Tuần|Tháng]
                    Row(
                      children: [
                        Expanded(
                          child: Container(
                            height: 42,
                            decoration: BoxDecoration(color: scheme.surfaceContainerHighest, borderRadius: BorderRadius.circular(21)),
                            child: Row(
                              children: [
                                _RoundBtn(icon: Icons.chevron_left_rounded, onTap: () => _shift(-1), flat: true),
                                Expanded(
                                  child: Tooltip(
                                    message: const ['Vuốt ngang để đổi tuần', 'Chạm ô trống để thêm · giữ lịch để kéo', 'Chạm một ngày để xem'][view],
                                    child: AnimatedSwitcher(
                                      duration: const Duration(milliseconds: 250),
                                      transitionBuilder: (c, a) => FadeTransition(
                                        opacity: a,
                                        child: SlideTransition(
                                          position: Tween(begin: const Offset(0, 0.3), end: Offset.zero).animate(a),
                                          child: c,
                                        ),
                                      ),
                                      child: FittedBox(
                                        key: ValueKey('${day.year}-${day.month}'),
                                        fit: BoxFit.scaleDown,
                                        child: Text(
                                          'Tháng ${day.month}, ${day.year}',
                                          maxLines: 1,
                                          style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w800),
                                        ),
                                      ),
                                    ),
                                  ),
                                ),
                                _RoundBtn(icon: Icons.chevron_right_rounded, onTap: () => _shift(1), flat: true),
                              ],
                            ),
                          ),
                        ),
                        const SizedBox(width: 8),
                        AnimatedSwitcher(
                          duration: const Duration(milliseconds: 220),
                          transitionBuilder: (c, a) => ScaleTransition(scale: a, child: c),
                          child: isSameDay(day, DateTime.now())
                              ? const SizedBox.shrink()
                              : Padding(
                                  padding: const EdgeInsets.only(right: 6),
                                  child: Tooltip(
                                    message: 'Về hôm nay',
                                    child: Pressable(
                                      onTap: () => _select(dateOnly(DateTime.now())),
                                      child: Container(
                                        width: 34,
                                        height: 34,
                                        decoration: BoxDecoration(color: scheme.primary.withValues(alpha: 0.15), shape: BoxShape.circle),
                                        child: Icon(Icons.today_rounded, size: 18, color: scheme.primary),
                                      ),
                                    ),
                                  ),
                                ),
                        ),
                        PillToggle<int>(
                          value: view,
                          values: const [0, 1, 2],
                          icons: const [Icons.view_day_rounded, Icons.view_week_rounded, Icons.calendar_month_rounded],
                          tips: const ['Ngày', 'Cả tuần', 'Tháng'],
                          onChanged: _setView,
                        ),
                      ],
                    ),
                    const SizedBox(height: 12),
                    // Tuần ↔ tháng: chiều cao co giãn mượt + mờ chéo; lịch tháng là lưới tự vẽ (nhẹ, không dùng PageView) để không khựng
                    // Co giãn chiều cao CHỈ khi đổi kiểu xem; đổi tháng 5 ↔ 6 tuần do pager nội suy theo vị trí trang (không trễ sau ngón tay)
                    AnimatedSize(
                      duration: Duration(milliseconds: _viewSwitching ? 380 : 1), // 0 ms làm RenderAnimatedSize tự dirty trong performLayout
                      curve: Curves.easeInOutCubic,
                      alignment: Alignment.topCenter,
                      child: AnimatedSwitcher(
                        duration: const Duration(milliseconds: 260),
                        switchInCurve: Curves.easeOut,
                        switchOutCurve: Curves.easeIn,
                        layoutBuilder: (cur, prev) => Stack(alignment: Alignment.topCenter, children: [...prev, ?cur]),
                        transitionBuilder: (c, a) => FadeTransition(
                          opacity: a,
                          child: ScaleTransition(scale: Tween(begin: 0.98, end: 1.0).animate(a), alignment: Alignment.topCenter, child: c),
                        ),
                        child: KeyedSubtree(
                          key: ValueKey(view),
                          child: switch (view) {
                            // Tháng / dải tuần: trang trượt theo ngón tay (như lịch Giao dịch), thả giữa chừng thì tự về hoặc sang kỳ kế
                            2 => LayoutBuilder(
                              builder: (context, box) {
                                final cell = math.min(box.maxWidth / 7, _MonthGrid.maxCell);
                                return _PeriodPager(
                                  key: ValueKey('month:$fdw'),
                                  index: _monthIndex(day),
                                  heightOf: (i) => _MonthGrid.heightFor(_monthOf(i), fdw, cell),
                                  onSwiped: _onMonthSwiped,
                                  builder: (_, i) =>
                                      _MonthGrid(month: _monthOf(i), selected: day, firstDayOfWeek: fdw, store: store, showLunar: showLunar, onSelect: _select),
                                );
                              },
                            ),
                            0 => _PeriodPager(
                              key: ValueKey('week:$fdw'),
                              index: _weekIndex(start, fdw),
                              heightOf: (_) => 76,
                              onSwiped: (i) => _onWeekSwiped(i, fdw, start),
                              builder: (_, i) {
                                final ws = _weekOf(i, fdw);
                                return Row(
                                  children: [
                                    for (var k = 0; k < 7; k++)
                                      Expanded(
                                        child: _weekCell(store, ws.add(Duration(days: k)), showLunar: showLunar),
                                      ),
                                  ],
                                );
                              },
                            ),
                            // Lưới tuần giữ cử chỉ riêng (chạm ô trống, giữ để kéo đổi giờ): đổi tuần khi vuốt nhanh
                            _ => GestureDetector(
                              onHorizontalDragEnd: (d) {
                                final v = d.primaryVelocity ?? 0;
                                if (v.abs() > 200) _shift(v < 0 ? 1 : -1);
                              },
                              child: AnimatedSwitcher(
                                duration: const Duration(milliseconds: 280),
                                layoutBuilder: (cur, prev) => Stack(alignment: Alignment.topCenter, children: [...prev, ?cur]),
                                transitionBuilder: (c, a) {
                                  final inc = c.key == ValueKey((view, start));
                                  return FadeTransition(
                                    opacity: a,
                                    child: SlideTransition(
                                      position: Tween(begin: Offset((inc ? _dir : -_dir) * 0.25, 0), end: Offset.zero).animate(a),
                                      child: c,
                                    ),
                                  );
                                },
                                child: _WeekGrid(
                                  key: ValueKey((view, start)),
                                  start: start,
                                  selected: day,
                                  onOpenDay: (d) {
                                    _select(d);
                                    _setView(0);
                                  },
                                ),
                              ),
                            ),
                          },
                        ),
                      ),
                    ),
                    if (view != 2)
                      UpcomingHolidayRow(
                        prefs: holidayPrefs,
                        today: DateTime.now(),
                        onTapDay: (date) {
                          _select(date);
                          if (view == 1) _setView(0);
                        },
                      ),
                  ],
                ),
              ),
              if (view == 2 && holidayPrefs.showSchedule)
                Builder(
                  builder: (context) {
                    final monthStart = DateTime(day.year, day.month);
                    final monthHolidays = HolidayResolver.month(holidayPrefs.activeRules, monthStart);
                    return Column(
                      key: ValueKey('month-holidays-${day.year}-${day.month}'),
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        SectionTitle('Ngày lễ tháng ${day.month}/${day.year}'),
                        if (monthHolidays.sorted.isEmpty)
                          AppCard(
                            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
                            child: Text('Tháng này không có ngày lễ', style: TextStyle(color: scheme.onSurfaceVariant)),
                          )
                        else
                          HolidayMonthList(range: monthHolidays, prefs: holidayPrefs, onTapDay: _select),
                      ],
                    );
                  },
                ),
              if (view != 1)
                // Chuyển ngày: cả phần danh sách trượt theo hướng (ngày sau → từ phải, ngày trước → từ trái), từng thẻ hiện lần lượt
                AnimatedSwitcher(
                  duration: const Duration(milliseconds: 320),
                  switchInCurve: Curves.easeOutCubic,
                  switchOutCurve: Curves.easeInCubic,
                  layoutBuilder: (cur, prev) => Stack(alignment: Alignment.topCenter, children: [...prev, ?cur]),
                  transitionBuilder: (c, a) {
                    final incoming = c.key == ValueKey(day);
                    return FadeTransition(
                      opacity: a,
                      child: SlideTransition(
                        position: Tween(begin: Offset((incoming ? _dir : -_dir) * 0.18, 0), end: Offset.zero).animate(a),
                        child: c,
                      ),
                    );
                  },
                  child: Column(
                    key: ValueKey(day),
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      SectionTitle(
                        showLunar ? '${Fmt.dayHeader(day)} · ${LunarCalendar.fullLabel(day)}' : Fmt.dayHeader(day),
                        trailing: items.isEmpty
                            ? null
                            : Container(
                                padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 3),
                                decoration: BoxDecoration(color: scheme.primary.withValues(alpha: 0.12), borderRadius: BorderRadius.circular(12)),
                                child: Text(
                                  '${items.length} lịch trình',
                                  style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700, color: scheme.primary),
                                ),
                              ),
                      ),
                      // Ngày lễ: lớp thông tin riêng, không phải lịch trình (trong chế độ tháng đã hiện đủ ở trên)
                      if (view != 2)
                        if (_holidaysOn(store, day) case final hol when hol.isNotEmpty)
                        Padding(
                          padding: const EdgeInsets.only(bottom: 8),
                          child: AppCard(
                            padding: const EdgeInsets.symmetric(vertical: 2),
                            child: Column(
                              children: [
                                for (final o in hol) HolidayTile(occ: o, prefs: HolidayPrefs.of(store), onTap: () => context.push('/settings/holidays')),
                              ],
                            ),
                          ),
                        ),
                      if (items.isEmpty)
                        const EmptyState(
                          compact: true,
                          icon: Icons.event_available_rounded,
                          title: 'Chưa có lịch trình',
                          subtitle: 'Bấm nút + để lên kế hoạch cho ngày này',
                        )
                      else
                        for (final (i, (o, e)) in items.indexed)
                          _TimelineItem(occurrence: o, day: day, event: e, last: i == items.length - 1)
                              .fx(delay: (70 * i + 60).ms)
                              .fadeIn(duration: 320.ms)
                              .slideX(begin: 0.08 * _dir, end: 0, duration: 380.ms, curve: Curves.easeOutCubic),
                    ],
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Lưới lịch tháng nhẹ: hàng tên thứ + 5–6 hàng ô vuông, mỗi ô dùng _EventDayCell.
class _MonthGrid extends StatelessWidget {
  const _MonthGrid({
    super.key,
    required this.month,
    required this.selected,
    required this.firstDayOfWeek,
    required this.store,
    required this.showLunar,
    required this.onSelect,
  });
  final DateTime month;
  final DateTime selected;
  final int firstDayOfWeek;
  final LocalStore store;
  final bool showLunar;
  final ValueChanged<DateTime> onSelect;

  /// Chiều cao tối đa một ô (logical px) trên màn rộng.
  static const maxCell = 72.0;

  /// Chiều cao lưới của [month] (hàng tên thứ + 5 hoặc 6 hàng ô cao [cell]) — pager nội suy giữa hai tháng khi đang trượt.
  static double heightFor(DateTime month, int firstDayOfWeek, double cell) {
    final lead = (month.weekday - firstDayOfWeek + 7) % 7;
    final days = DateTime(month.year, month.month + 1, 0).day;
    return 26 + ((lead + days) / 7).ceil() * cell;
  }

  @override
  Widget build(BuildContext context) {
    final look = CalendarLook.of(store);
    final today = dateOnly(DateTime.now());
    final lead = (month.weekday - firstDayOfWeek + 7) % 7;
    final first = month.subtract(Duration(days: lead));
    final days = DateTime(month.year, month.month + 1, 0).day;
    final rows = ((lead + days) / 7).ceil();
    // Lớp ngày lễ (chỉ hiển thị, không phải lịch trình — không sửa / xoá được ở đây)
    final hp = HolidayPrefs.of(store);
    final holidays = hp.showSchedule ? HolidayResolver.month(hp.activeRules, month) : HolidayRange.empty;
    final holidayMark = holidayColor(hp, Theme.of(context).colorScheme);
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        SizedBox(
          height: 26,
          child: Row(
            children: [for (var i = 0; i < 7; i++) Expanded(child: calendarDow(context, first.add(Duration(days: i)), look))],
          ),
        ),
        for (var r = 0; r < rows; r++)
          Row(
            children: [
              for (var c = 0; c < 7; c++)
                Expanded(
                  // Ô vuông ở điện thoại; màn rộng (tablet / ngang) không cho ô cao quá [_MonthGrid.maxCell].
                  child: LayoutBuilder(
                    builder: (context, box) => SizedBox(
                      height: box.maxWidth < _MonthGrid.maxCell ? box.maxWidth : _MonthGrid.maxCell,
                      child: Builder(
                        builder: (context) {
                          final d = DateTime(first.year, first.month, first.day + r * 7 + c);
                          final outside = d.month != month.month;
                          final evs = outside ? const <(DateTime, EventRec)>[] : occurrencesIn(store, d, d.add(const Duration(days: 1)));
                          return GestureDetector(
                            behavior: HitTestBehavior.opaque,
                            onTap: () {
                              Haptic.selectionClick();
                              onSelect(d);
                            },
                            child: _EventDayCell(
                              day: d,
                              events: evs.map((x) => x.$2).toList(),
                              selected: isSameDay(d, selected),
                              isToday: d == today,
                              outside: outside,
                              look: look,
                              holidays: outside ? const [] : holidays.on(d),
                              holidayColor: holidayMark,
                              showLunar: !outside && showLunar,
                            ),
                          );
                        },
                      ),
                    ),
                  ),
                ),
            ],
          ),
      ],
    );
  }
}

class _RoundBtn extends StatelessWidget {
  const _RoundBtn({required this.icon, required this.onTap, this.flat = false});
  final IconData icon;
  final VoidCallback onTap;

  /// Không nền (nằm trong một khối đã có nền).
  final bool flat;

  @override
  Widget build(BuildContext context) => Pressable(
    onTap: onTap,
    child: Container(
      width: flat ? 38 : 34,
      height: flat ? 42 : 34,
      decoration: flat ? null : BoxDecoration(color: Theme.of(context).colorScheme.surfaceContainerHighest, shape: BoxShape.circle),
      child: Icon(icon, size: flat ? 26 : 22),
    ),
  );
}

class _TimelineItem extends ConsumerWidget {
  const _TimelineItem({required this.occurrence, required this.day, required this.event, required this.last});
  final DateTime occurrence;
  final DateTime day;
  final EventRec event;
  final bool last;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final scheme = Theme.of(context).colorScheme;
    final color = hexColor(event.color, scheme.primary);
    final store = ref.watchTables(scheduleTables);
    final cat = ref.watch(financeProvider).category(event.categoryId);
    final idx = ScheduleIndex.of(store);
    final photos = idx.photosOf(event.id);
    final shared = idx.isShared(event.id);
    final subItems = eventItemsOn(store, event.id, day);
    final done = subItems.where((x) => x.isDone).length;
    final duration = event.endAt?.difference(event.startAt);
    // Lịch qua đêm / nhiều ngày: ngày này là phần tiếp diễn từ hôm trước hoặc còn kéo sang hôm sau.
    final fromBefore = !event.isAllDay && dateOnly(occurrence).isBefore(dateOnly(day));
    final occEnd = duration == null ? null : occurrence.add(duration);
    final toAfter = !event.isAllDay && occEnd != null && occEnd.isAfter(DateTime(day.year, day.month, day.day + 1));
    final small = TextStyle(fontSize: 11, color: scheme.onSurfaceVariant);
    return IntrinsicHeight(
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          SizedBox(
            width: 52,
            child: Column(
              children: [
                if (fromBefore) Text('từ hôm trước', textAlign: TextAlign.center, style: small.copyWith(fontSize: 9.5)),
                Text(
                  event.isAllDay ? 'Cả\nngày' : Fmt.time(occurrence),
                  textAlign: TextAlign.center,
                  style: const TextStyle(fontWeight: FontWeight.w800),
                ),
                if (duration != null && !event.isAllDay && duration.inHours < 24) Text(Fmt.time(occEnd!), style: small),
                if (toAfter) Text('sang hôm sau', textAlign: TextAlign.center, style: small.copyWith(fontSize: 9.5)),
              ],
            ),
          ),
          Column(
            children: [
              Container(
                width: 14,
                height: 14,
                margin: const EdgeInsets.only(top: 3),
                decoration: BoxDecoration(
                  color: color,
                  shape: BoxShape.circle,
                  border: Border.all(color: color.withValues(alpha: 0.3), width: 3),
                ),
              ),
              if (!last) Expanded(child: Container(width: 2, color: scheme.outlineVariant)),
            ],
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Padding(
              padding: const EdgeInsets.only(bottom: 14),
              child: OpenCard(
                page: EventDetailPage(id: event.id, occurrence: occurrence),
                padding: EdgeInsets.zero,
                child: Container(
                  decoration: BoxDecoration(
                    border: Border(left: BorderSide(color: color, width: 4)),
                    borderRadius: BorderRadius.circular(16),
                  ),
                  padding: const EdgeInsets.all(12),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          Icon(cat != null ? iconOf(cat.icon) : (_kinds[event.kind]?.$2 ?? Icons.event), size: 18, color: color),
                          const SizedBox(width: 6),
                          Expanded(
                            child: Text(event.title, style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 15)),
                          ),
                          if (event.isImportant) Icon(Icons.star_rounded, size: 17, color: color),
                          if (shared) const Icon(Icons.group_rounded, size: 16),
                          if (event.rrule != null) const Padding(padding: EdgeInsets.only(left: 4), child: Icon(Icons.repeat_rounded, size: 16)),
                        ],
                      ),
                      if (cat != null)
                        Padding(
                          padding: const EdgeInsets.only(top: 2),
                          child: Text(
                            cat.name,
                            style: TextStyle(fontSize: 12, color: color, fontWeight: FontWeight.w600),
                          ),
                        ),
                      if (event.location?.isNotEmpty == true)
                        Padding(
                          padding: const EdgeInsets.only(top: 4),
                          child: Text('📍 ${event.location}', style: TextStyle(color: scheme.onSurfaceVariant, fontSize: 13)),
                        ),
                      if (subItems.isNotEmpty) ...[
                        const SizedBox(height: 8),
                        for (final it in subItems.take(4))
                          Padding(
                            padding: const EdgeInsets.only(bottom: 3),
                            child: Row(
                              children: [
                                Icon(
                                  it.isDone ? Icons.check_circle_rounded : Icons.radio_button_unchecked_rounded,
                                  size: 14,
                                  color: it.isDone ? AppColors.income : scheme.outline,
                                ),
                                const SizedBox(width: 6),
                                Text(timeStr(it.start), style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w700)),
                                const SizedBox(width: 6),
                                Expanded(
                                  child: Text(
                                    it.title,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: TextStyle(fontSize: 12, decoration: it.isDone ? TextDecoration.lineThrough : null),
                                  ),
                                ),
                              ],
                            ),
                          ),
                        if (subItems.length > 4) Text('+${subItems.length - 4} hoạt động', style: TextStyle(fontSize: 12, color: scheme.primary)),
                        const SizedBox(height: 4),
                        ClipRRect(
                          borderRadius: BorderRadius.circular(4),
                          child: LinearProgressIndicator(
                            value: done / subItems.length,
                            minHeight: 4,
                            color: color,
                            backgroundColor: color.withValues(alpha: 0.15),
                          ),
                        ),
                      ],
                      if (photos.isNotEmpty) ...[
                        const SizedBox(height: 8),
                        SizedBox(
                          height: 52,
                          child: ListView(
                            scrollDirection: Axis.horizontal,
                            children: [
                              for (final p in photos.take(6))
                                Padding(
                                  padding: const EdgeInsets.only(right: 6),
                                  child: SizedBox(width: 52, child: FileImage2(p.fileId, radius: 10)),
                                ),
                            ],
                          ),
                        ),
                      ],
                    ],
                  ),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

// ============================================================================ Thêm / sửa lịch trình

/// Viên chọn (pill) có hiệu ứng, dùng cho loại lịch, kiểu lặp, thứ trong tuần.
class _Pill extends StatelessWidget {
  const _Pill({required this.label, required this.selected, required this.onTap, this.color, this.round = false});
  final String label;
  final bool selected;
  final VoidCallback onTap;
  final Color? color;
  final bool round;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final c = color ?? scheme.primary;
    return Pressable(
      onTap: onTap,
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 220),
        curve: Curves.easeOutCubic,
        width: round ? 40 : null,
        height: 40,
        padding: round ? null : const EdgeInsets.symmetric(horizontal: 14),
        alignment: round ? Alignment.center : null,
        decoration: BoxDecoration(color: selected ? c : scheme.surfaceContainerHighest.withValues(alpha: 0.6), borderRadius: BorderRadius.circular(16)),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Text(
              label,
              style: TextStyle(fontWeight: FontWeight.w600, fontSize: 13, color: selected ? onColor(c) : scheme.onSurface),
            ),
          ],
        ),
      ),
    );
  }
}

class EventEditPage extends ConsumerStatefulWidget {
  const EventEditPage({super.key, this.id, this.date, this.endDate, this.timed = false, this.important = false});
  final String? id;

  /// Tạo từ tab Ngày quan trọng: bật sẵn "Ngày quan trọng" + cả ngày.
  final bool important;
  final DateTime? date;

  /// Giờ kết thúc khi tạo bằng cách quét khoảng giờ trên lưới tuần.
  final DateTime? endDate;

  /// true: [date] đã có giờ cụ thể (chạm vào ô giờ trên lưới tuần) → dùng đúng giờ đó.
  final bool timed;

  @override
  ConsumerState<EventEditPage> createState() => _EventEditPageState();
}

class _EventEditPageState extends ConsumerState<EventEditPage> {
  // Giải phóng tài nguyên khi đóng màn (tránh tích tụ khi mở/đóng nhiều lần)
  @override
  void dispose() {
    title.dispose();
    location.dispose();
    note.dispose();
    cost.dispose();
    _titleFocus.dispose();
    super.dispose();
  }

  final title = TextEditingController();
  final location = TextEditingController();
  final note = TextEditingController();
  final cost = TextEditingController();
  late DateTime start;
  DateTime? end;
  bool allDay = false;
  int kind = 99;
  String? categoryId;
  Color color = AppColors.palette[5];
  String freq = 'NONE';
  Set<int> weekdays = {};
  DateTime? until;
  int? remind = 30;
  String? cover;

  // ---- Ngày quan trọng
  bool important = false;
  int calType = CalendarKind.solar;
  int cdMode = CountdownMode.down;
  LunarDate? lunar; // ngày âm gốc (khi calType = âm), luôn khớp với [start]
  String leapPolicy = 'skip';
  ReminderSpec rspec = const ReminderSpec();
  // Cấu hình nhắc riêng đang lưu: chỉ ghi lại khi người dùng thật sự sửa phần nhắc (giữ nguyên null / [] / JSON lạ).
  SpecStatus rspecStatus = SpecStatus.absent;
  bool rspecTouched = false;
  bool pinned = false;

  /// Ngày quan trọng đang dùng nhắc theo ngày (nhiều mốc / tắt), không phải kiểu cũ hay cấu hình lỗi.
  bool get _multiMode => widget.id == null || rspecTouched || rspecStatus == SpecStatus.ok;

  void _touch(ReminderSpec s) => setState(() {
    rspec = s;
    rspecTouched = true;
  });

  @override
  void initState() {
    super.initState();
    final d = widget.date ?? DateTime.now();
    start = widget.timed ? d : DateTime(d.year, d.month, d.day, (DateTime.now().hour + 1).clamp(0, 23));
    if (widget.timed) end = widget.endDate ?? d.add(Duration(minutes: TimeConfig.of(ref.read(storeProvider)).defaultActivityMinutes));
    final rec = ref.read(storeProvider).get(E.events, widget.id);
    if (rec != null) {
      final e = EventRec(rec);
      title.text = e.title;
      location.text = e.location ?? '';
      note.text = e.note ?? '';
      cost.text = amountText(e.estimatedCost);
      start = e.startAt;
      end = e.endAt;
      allDay = e.isAllDay;
      kind = e.kind;
      categoryId = e.categoryId;
      color = hexColor(e.color, color);
      final r = Recurrence.parse(e.rrule);
      freq = r['FREQ'] ?? 'NONE';
      weekdays = r['BYDAY']?.split(',').map((x) => ['MO', 'TU', 'WE', 'TH', 'FR', 'SA', 'SU'].indexOf(x) + 1).toSet() ?? {};
      until = e.repeatUntil;
      remind = e.remindBefore;
      cover = e.coverFileId;
      important = e.isImportant;
      cdMode = e.countdownMode;
      final ls = e.calendarType == CalendarKind.lunar ? LunarSpec.parse(e.lunarDateJson) : null;
      if (ls != null) {
        calType = CalendarKind.lunar;
        lunar = ls.date;
        leapPolicy = ls.leapPolicy;
      }
      // Ngày quan trọng: lấy đúng ngày dân sự đã ghi (không trôi ngày khi máy đổi múi giờ).
      if (e.isImportant) {
        final o = ImportantDates.origin(e);
        if (end != null) end = o.add(end!.difference(start));
        start = o;
      }
      final ins = inspectReminderSpec(e.reminderOffsetsJson);
      rspecStatus = ins.status;
      rspec = ins.spec ?? ReminderConfig.of(ref.read(storeProvider)).defaultSpec;
      pinned = ImportantPrefs.of(ref.read(storeProvider)).pinned.contains(e.id);
    } else {
      if (widget.important) {
        important = true;
        allDay = true;
        start = dateOnly(widget.date ?? DateTime.now());
        end = null;
      }
      remind = TimeConfig.of(ref.read(storeProvider)).defaultRemind;
      // Mốc nhắc mặc định của ngày quan trọng: cấu hình CHUNG do máy chủ cấp (không theo tài khoản).
      rspec = ReminderConfig.of(ref.read(storeProvider)).defaultSpec;
      // Lịch mới: chọn sẵn danh mục lịch trình đầu tiên và lấy màu của nó.
      final first = _eventCategories().firstOrNull;
      if (first != null) {
        categoryId = first.id;
        color = hexColor(first.color, color);
      }
    }
  }

  /// Ngày quan trọng chưa có cấu hình nhắc riêng (bản cũ) hoặc cấu hình lỗi: nói rõ, cho chuyển sang nhắc theo ngày.
  Widget _legacyReminderNote(ColorScheme scheme) {
    final bad = rspecStatus != SpecStatus.absent;
    final text = bad
        ? (rspecStatus == SpecStatus.unsupported
              ? 'Cấu hình nhắc được tạo từ phiên bản mới hơn — giữ nguyên, chưa lập nhắc trên máy này.'
              : 'Cấu hình nhắc bị lỗi — chưa lập nhắc. Đặt lại để dùng nhắc theo ngày.')
        : 'Đang dùng nhắc kiểu cũ (${remind == null ? 'không nhắc' : _remindLabel(remind!).toLowerCase()}). Có thể chuyển sang nhắc nhiều mốc theo ngày.';
    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: Row(
        children: [
          Icon(bad ? Icons.error_outline_rounded : Icons.info_outline_rounded, size: 18, color: bad ? scheme.error : scheme.onSurfaceVariant),
          const SizedBox(width: 8),
          Expanded(
            child: Text(text, style: TextStyle(fontSize: 12.5, color: scheme.onSurfaceVariant)),
          ),
          TextButton(onPressed: () => _touch(ReminderConfig.of(ref.read(storeProvider)).defaultSpec), child: Text(bad ? 'Đặt lại' : 'Dùng nhắc theo ngày')),
        ],
      ),
    );
  }

  List<Category> _eventCategories() => ref.read(financeProvider).categories.where((c) => c.type == 3).toList();

  bool _saving = false;
  final _guard = GlobalKey<DirtyGuardState>();
  final _titleKey = GlobalKey(), _timeKey = GlobalKey();
  final _titleFocus = FocusNode();

  /// Tóm tắt giá trị form — để hỏi "Bỏ thay đổi?" khi rời trang lúc đang sửa dở (không hỏi khi chưa đổi gì).
  String _signature() => [
    title.text,
    location.text,
    note.text,
    cost.text,
    start,
    end,
    allDay,
    kind,
    categoryId,
    color.toARGB32(),
    freq,
    weekdays.toList()..sort(),
    until,
    remind,
    cover,
    important,
    calType,
    cdMode,
    lunar?.day,
    lunar?.month,
    lunar?.year,
    lunar?.leap,
    leapPolicy,
    rspec.encode(),
    pinned,
  ].join('|');

  void _save() {
    if (_saving) return; // chặn bấm lưu 2 lần (tạo trùng lịch khi đang chuyển màn)
    if (title.text.trim().isEmpty) {
      showToast(context, 'Nhập tên lịch trình', error: true);
      revealField(_titleKey, focus: _titleFocus);
      return;
    }
    if (end != null && (allDay ? end!.isBefore(start) : !end!.isAfter(start))) {
      revealField(_timeKey);
      return showToast(
        context,
        ScheduleTime.overnightSuggestion(start, end) != null
            ? 'Kết thúc sớm hơn bắt đầu — chọn "Chuyển sang hôm sau" nếu lịch qua đêm'
            : 'Kết thúc phải sau bắt đầu',
        error: true,
      );
    }
    final lunarOn = calType == CalendarKind.lunar;
    if (lunarOn && (lunar == null || LunarCalendar.toSolar(lunar!) == null)) return showToast(context, 'Ngày âm lịch không hợp lệ', error: true);
    if (lunarOn && freq != 'NONE' && freq != 'YEARLY') {
      return showToast(context, 'Âm lịch chỉ hỗ trợ một lần hoặc lặp hằng năm', error: true);
    }
    if (important && freq != 'NONE' && freq != 'YEARLY' && (lunarOn || freq != 'MONTHLY')) {
      return showToast(context, lunarOn ? 'Âm lịch chỉ lặp hằng năm' : 'Ngày quan trọng chỉ lặp hằng tháng / hằng năm', error: true);
    }
    final store = ref.read(storeProvider);
    final existing = store.get(E.events, widget.id);
    final saved = store.put(E.events, {
      ...?existing,
      'title': title.text.trim(),
      'startAt': toIso8601WithOffset(start),
      'endAt': end != null ? toIso8601WithOffset(end!) : null,
      'isAllDay': allDay,
      'location': location.text.trim().isEmpty ? null : location.text.trim(),
      'note': note.text.trim().isEmpty ? null : note.text.trim(),
      'kind': kind,
      'categoryId': categoryId,
      'color': colorHex(color),
      'rRule': Recurrence.build(freq, weekdays: weekdays.toList()..sort()),
      'repeatUntil': until == null ? null : Fmt.isoDate(until!),
      'remindBeforeMinutes': remind,
      'coverFileId': cover,
      'estimatedCost': cost.text.isEmpty ? null : parseAmount(cost.text),
      'currencyCode': ref.read(financeProvider).baseCurrency,
      // Tắt "quan trọng" chỉ đổi cờ: cấu hình còn lại giữ nguyên nhưng không có tác dụng (bật lại không phải nhập lại).
      'isImportant': important,
      if (important || existing?['countdownMode'] == null) 'countdownMode': cdMode,
      'calendarType': calType,
      'lunarDateJson': lunarOn
          ? LunarSpec(day: lunar!.day, month: lunar!.month, year: lunar!.year, leap: lunar!.leap, leapPolicy: leapPolicy).encode()
          : null,
      if (important) ...{
        // Lịch mới: mặc định 7/1/0 lúc 09:00. Lịch cũ: chỉ ghi khi người dùng sửa phần nhắc (không tự bật lại nhắc đã tắt).
        'reminderOffsetsJson': existing == null || rspecTouched ? rspec.encode() : existing['reminderOffsetsJson'],
      },
    });
    _saving = true;
    final prefs = ImportantPrefs.of(store);
    if (prefs.pinned.contains(saved['id']) != (pinned && important)) prefs.togglePin(saved['id'] as String).save(store);
    Haptic.lightImpact();
    // Đã lưu → gỡ chặn "Bỏ thay đổi?" rồi mới rời trang
    _guard.currentState?.release().then((_) {
      if (!mounted) return;
      if (widget.id == null) {
        context.pushReplacement('/schedule/detail', extra: {'id': saved['id'], 'occurrence': start});
      } else {
        Navigator.of(context).maybePop();
      }
    });
  }

  String _remindLabel(int? m) => TimeConfig.remindLabel(m);

  String _short(DateTime d) => '${Fmt.weekdaysShort[d.weekday - 1]}, ${Fmt.dateShort(d)}${d.year == DateTime.now().year ? '' : '/${d.year}'}';

  /// Tiêu đề nhóm của form: cách nhóm trước [FormTokens.sectionGap], cách nội dung [FormTokens.labelGap] (UI 2.0).
  Widget _head(IconData icon, String text, {Widget? trailing}) => Padding(
    padding: const EdgeInsets.fromLTRB(2, FormTokens.sectionGap, 2, FormTokens.labelGap),
    // Wrap: đủ chỗ → phần phụ (gợi ý / nút / công tắc) nằm cuối dòng; màn hẹp / chữ lớn → xuống dòng dưới tiêu đề, không dính chữ.
    child: SizedBox(
      width: double.infinity,
      child: Wrap(
        alignment: WrapAlignment.spaceBetween,
        crossAxisAlignment: WrapCrossAlignment.center,
        spacing: 12,
        runSpacing: 2,
        children: [
          Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(icon, size: 18, color: color),
              const SizedBox(width: 8),
              Flexible(
                child: Text(text, style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 15)),
              ),
            ],
          ),
          ?trailing,
        ],
      ),
    ),
  );

  /// Ô thời gian lớn: ngày + giờ.
  Widget _timeBlock(String label, DateTime? d, VoidCallback onTap, {VoidCallback? onClear, String? duration}) {
    final scheme = Theme.of(context).colorScheme;
    return Expanded(
      child: Pressable(
        onTap: onTap,
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 250),
          constraints: const BoxConstraints(minHeight: 98), // co giãn theo cỡ chữ (text scale 2) — không tràn
          padding: const EdgeInsets.fromLTRB(14, 10, 8, 10),
          decoration: BoxDecoration(
            color: d == null ? scheme.surfaceContainerHigh : color.withValues(alpha: 0.13),
            borderRadius: BorderRadius.circular(18),
            border: Border.all(color: d == null ? scheme.outlineVariant.withValues(alpha: 0.6) : color.withValues(alpha: 0.45)),
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Expanded(
                    child: Text(
                      label,
                      style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700, color: d == null ? scheme.onSurfaceVariant : color),
                    ),
                  ),
                  if (d != null && onClear != null)
                    GestureDetector(
                      onTap: onClear,
                      child: Icon(Icons.close_rounded, size: 16, color: scheme.onSurfaceVariant),
                    ),
                ],
              ),
              const SizedBox(height: 4),
              AnimatedSwitcher(
                duration: const Duration(milliseconds: 200),
                child: Column(
                  key: ValueKey('$d$allDay'),
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      d == null ? 'Không đặt' : (allDay ? Fmt.dateShort(d) : Fmt.time(d)),
                      style: TextStyle(fontSize: d == null ? 17 : 26, fontWeight: FontWeight.w900, color: d == null ? scheme.onSurfaceVariant : null),
                    ),
                    Text(
                      d == null ? 'Bấm để chọn' : '${_short(d)}${duration != null ? ' · $duration' : ''}',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(fontSize: 12, color: scheme.onSurfaceVariant),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  /// Chiều cao dải chip cuộn ngang: giữ [base] ở cỡ chữ thường, cao thêm theo cỡ chữ hệ thống để chữ không bị cắt.
  double _stripH(double base) {
    final h = MediaQuery.textScalerOf(context).scale(13) * 1.3 + 20;
    return h < base ? base : h;
  }

  Widget _chip(String label, bool on, VoidCallback onTap, {IconData? icon}) {
    final scheme = Theme.of(context).colorScheme;
    return Padding(
      padding: const EdgeInsets.only(right: 8),
      child: Pressable(
        onTap: () {
          Haptic.selectionClick();
          onTap();
        },
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 220),
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 9),
          decoration: BoxDecoration(
            color: on ? color : scheme.surfaceContainerHigh,
            borderRadius: BorderRadius.circular(20),
            boxShadow: on ? [BoxShadow(color: color.withValues(alpha: 0.35), blurRadius: 10, offset: const Offset(0, 3))] : null,
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (icon != null) ...[Icon(icon, size: 16, color: on ? onColor(color) : scheme.onSurfaceVariant), const SizedBox(width: 6)],
              Text(
                label,
                style: TextStyle(fontSize: 13, fontWeight: FontWeight.w700, color: on ? onColor(color) : null),
              ),
            ],
          ),
        ),
      ),
    );
  }

  /// Bản xem trước dùng đúng bộ tính chung của lịch / nhắc / widget.
  EventRec _previewRec() => EventRec({
    'id': widget.id ?? 'preview',
    'startAt': toIso8601WithOffset(start),
    'isAllDay': allDay,
    'rRule': Recurrence.build(freq),
    'repeatUntil': until == null ? null : Fmt.isoDate(until!),
    'isImportant': true,
    'countdownMode': cdMode,
    'calendarType': calType,
    'lunarDateJson': calType == CalendarKind.lunar && lunar != null
        ? LunarSpec(day: lunar!.day, month: lunar!.month, year: lunar!.year, leap: lunar!.leap, leapPolicy: leapPolicy).encode()
        : null,
  });

  void _setCalType(int t) {
    setState(() {
      calType = t;
      if (t == CalendarKind.lunar) {
        lunar = LunarCalendar.fromSolar(start);
        if (freq != 'NONE') freq = 'YEARLY';
      }
    });
  }

  Widget _lunarPickerBlock(ColorScheme scheme) {
    final leapOrigin = lunar?.leap ?? false;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const SizedBox(height: 10),
        AppCard(
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 2),
          child: InfoTile(
            icon: Icons.nightlight_round,
            label: 'Ngày âm gốc',
            value: lunar == null
                ? 'Chọn ngày'
                : '${lunar!.day}/${lunar!.month}${lunar!.leap ? ' nhuận' : ''}/${lunar!.year} · dương ${Fmt.date(start)}',
            color: color,
            onTap: _pickLunar,
          ),
        ),
        if (leapOrigin) ...[
          const SizedBox(height: 8),
          Text('Năm không có tháng ${lunar!.month} nhuận:', style: TextStyle(fontSize: 12.5, color: scheme.onSurfaceVariant)),
          const SizedBox(height: 6),
          SizedBox(
            height: _stripH(38),
            child: ListView(
              scrollDirection: Axis.horizontal,
              children: [
                _chip('Bỏ qua năm đó', leapPolicy == 'skip', () => setState(() => leapPolicy = 'skip')),
                _chip('Dùng tháng ${lunar!.month} thường', leapPolicy == 'normal', () => setState(() => leapPolicy = 'normal')),
              ],
            ),
          ),
        ],
        const SizedBox(height: 6),
        Text(
          'Quy đổi theo lịch Việt Nam (UTC+7). Ngày 30 ở tháng thiếu sẽ tính là ngày 29.',
          style: TextStyle(fontSize: 11.5, color: scheme.onSurfaceVariant),
        ),
      ],
    );
  }

  Future<void> _pickLunar() async {
    final l = await showLunarDatePicker(context, initial: lunar ?? LunarCalendar.fromSolar(start) ?? const LunarDate(1, 1, 2025));
    final s = l == null ? null : LunarCalendar.toSolar(l);
    if (l == null || s == null) return;
    setState(() {
      lunar = l;
      final dur = end?.difference(start);
      start = DateTime(s.year, s.month, s.day, start.hour, start.minute);
      if (dur != null) end = start.add(dur);
    });
  }

  Widget _importantSection(ColorScheme scheme) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _head(
          Icons.star_rounded,
          'Ngày quan trọng',
          trailing: Transform.scale(
            scale: 0.85,
            child: Switch(
              value: important,
              onChanged: (v) => setState(() {
                important = v;
                if (v && freq != 'NONE' && freq != 'YEARLY' && !(freq == 'MONTHLY' && calType == CalendarKind.solar)) freq = 'YEARLY';
              }),
            ),
          ),
        ),
        AnimatedSize(
          duration: const Duration(milliseconds: 300),
          curve: Curves.easeOutCubic,
          alignment: Alignment.topCenter,
          child: !important
              ? Padding(
                  padding: const EdgeInsets.only(left: 2),
                  child: Text(
                    'Đếm ngày tới sinh nhật, kỷ niệm, giỗ… và nhắc trước nhiều mốc',
                    style: TextStyle(fontSize: 12.5, color: scheme.onSurfaceVariant),
                  ),
                )
              : Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    SizedBox(
                      height: _stripH(38),
                      child: ListView(
                        scrollDirection: Axis.horizontal,
                        children: [
                          _chip(
                            'Đếm ngược tới ngày',
                            cdMode == CountdownMode.down,
                            () => setState(() => cdMode = CountdownMode.down),
                            icon: Icons.hourglass_bottom_rounded,
                          ),
                          _chip(
                            'Đếm số ngày đã qua',
                            cdMode == CountdownMode.up,
                            () => setState(() => cdMode = CountdownMode.up),
                            icon: Icons.trending_up_rounded,
                          ),
                          _chip('Ghim lên đầu', pinned, () => setState(() => pinned = !pinned), icon: Icons.push_pin_rounded),
                        ],
                      ),
                    ),
                    const SizedBox(height: 10),
                    Builder(
                      builder: (_) {
                        final c = ImportantDates.countdown(_previewRec(), DateTime.now());
                        final dsp = c.display;
                        return AnimatedContainer(
                          duration: const Duration(milliseconds: 250),
                          padding: const EdgeInsets.all(14),
                          decoration: BoxDecoration(color: color.withValues(alpha: 0.1), borderRadius: BorderRadius.circular(18)),
                          child: Row(
                            children: [
                              AnimatedSwitcher(
                                duration: const Duration(milliseconds: 220),
                                child: Text(
                                  dsp.number,
                                  key: ValueKey(dsp.number),
                                  style: TextStyle(fontSize: 30, fontWeight: FontWeight.w900, color: color, fontFeatures: const [FontFeature.tabularFigures()]),
                                ),
                              ),
                              const SizedBox(width: 12),
                              Expanded(
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Text(dsp.label, style: const TextStyle(fontWeight: FontWeight.w800)),
                                    Text(
                                      c.next != null ? 'Lần tới: ${_short(c.next!)}' : 'Không còn kỳ tiếp theo',
                                      style: TextStyle(fontSize: 12, color: scheme.onSurfaceVariant),
                                    ),
                                  ],
                                ),
                              ),
                            ],
                          ),
                        );
                      },
                    ),
                  ],
                ),
        ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final cats = ref.watch(financeProvider).categories.where((c) => c.type == 3).toList();
    final cat = cats.where((c) => c.id == categoryId).firstOrNull;
    final mins = end == null ? null : end!.difference(start).inMinutes;
    final remindOpts = [-1, ...TimeConfig.of(ref.read(storeProvider)).remindOptions];

    return DirtyGuard(
      key: _guard,
      signature: _signature,
      listen: [title, location, note, cost],
      message: 'Lịch trình chưa được lưu.',
      child: Scaffold(
        appBar: AppBar(title: Text(widget.id == null ? 'Lịch trình mới' : 'Sửa lịch trình')),
        bottomNavigationBar: KeyboardAvoidBottomBar(
          minimum: const EdgeInsets.fromLTRB(16, 8, 16, 12),
          child: Pressable(
            onTap: _save,
            child: AnimatedContainer(
              duration: const Duration(milliseconds: 300),
              // Cao tối thiểu chuẩn (FormTokens.ctaHeight), giãn theo cỡ chữ thay vì cố định — chữ lớn không tràn.
              constraints: const BoxConstraints(minHeight: FormTokens.ctaHeight),
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(18),
                gradient: LinearGradient(colors: [heroOf(color), accentOf(heroOf(color), hue: 20)]),
                boxShadow: [BoxShadow(color: color.withValues(alpha: 0.35), blurRadius: 16, offset: const Offset(0, 6))],
              ),
              // Không dùng alignment (sẽ giãn hết chiều cao thanh đáy); Row nhận minHeight từ constraints nên tự căn giữa.
              child: Row(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  const Icon(Icons.check_rounded, color: Colors.white),
                  const SizedBox(width: 8),
                  Flexible(
                    child: Text(
                      widget.id == null ? 'Tạo lịch trình' : 'Lưu thay đổi',
                      textAlign: TextAlign.center,
                      style: const TextStyle(color: Colors.white, fontWeight: FontWeight.w800, fontSize: 16),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
        body: ListView(
          keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
          padding: const EdgeInsets.fromLTRB(16, 4, 16, 24),
          children: [
            // ---------- Bìa + tên (gõ thẳng trên bìa)
            AnimatedContainer(
              duration: const Duration(milliseconds: 350),
              curve: Curves.easeOutCubic,
              height: cover == null ? 116 : 168,
              clipBehavior: Clip.antiAlias,
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(AppRadius.xl),
                gradient: LinearGradient(begin: Alignment.topLeft, end: Alignment.bottomRight, colors: [heroOf(color), accentOf(heroOf(color), hue: 25)]),
                boxShadow: [BoxShadow(color: color.withValues(alpha: 0.3), blurRadius: 20, offset: const Offset(0, 8))],
              ),
              child: Stack(
                fit: StackFit.expand,
                children: [
                  if (cover != null) FileImage2(cover!, radius: 0),
                  // Lớp tối phía dưới cho chữ dễ đọc
                  DecoratedBox(
                    decoration: BoxDecoration(
                      gradient: LinearGradient(
                        begin: Alignment.topCenter,
                        end: Alignment.bottomCenter,
                        colors: [
                          Colors.black.withValues(alpha: 0.05),
                          Colors.black.withValues(alpha: cover == null ? 0.15 : 0.55),
                        ],
                      ),
                    ),
                  ),
                  if (cover == null) Positioned(right: -16, top: -16, child: Icon(iconOf(cat?.icon), size: 112, color: Colors.white.withValues(alpha: 0.12))),
                  Positioned(
                    left: 12,
                    top: 10,
                    child: AnimatedSwitcher(
                      duration: const Duration(milliseconds: 250),
                      child: Container(
                        key: ValueKey(cat?.id),
                        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                        decoration: BoxDecoration(color: Colors.white.withValues(alpha: 0.22), borderRadius: BorderRadius.circular(14)),
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Icon(iconOf(cat?.icon), size: 14, color: Colors.white),
                            const SizedBox(width: 5),
                            Text(
                              cat?.name ?? 'Lịch trình',
                              style: const TextStyle(color: Colors.white, fontWeight: FontWeight.w700, fontSize: 12),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                  Positioned(
                    right: 10,
                    top: 10,
                    child: Pressable(
                      onTap: () async {
                        final ids = await pickPhotos(context, ref, multiple: false);
                        if (ids.isNotEmpty) setState(() => cover = ids.first);
                      },
                      child: Container(
                        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
                        decoration: BoxDecoration(color: Colors.black.withValues(alpha: 0.35), borderRadius: BorderRadius.circular(14)),
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            const Icon(Icons.add_photo_alternate_rounded, color: Colors.white, size: 15),
                            const SizedBox(width: 5),
                            Text(
                              cover == null ? 'Ảnh bìa' : 'Đổi ảnh',
                              style: const TextStyle(color: Colors.white, fontSize: 12, fontWeight: FontWeight.w600),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                  Positioned(
                    left: 14,
                    right: 14,
                    bottom: 8,
                    child: TextField(
                      key: _titleKey,
                      controller: title,
                      focusNode: _titleFocus,
                      autofocus: widget.id == null,
                      cursorColor: Colors.white,
                      maxLines: 2,
                      minLines: 1,
                      style: const TextStyle(fontSize: 22, fontWeight: FontWeight.w900, color: Colors.white, height: 1.15),
                      decoration: InputDecoration(
                        hintText: 'Tên lịch trình…',
                        hintStyle: TextStyle(color: Colors.white.withValues(alpha: 0.55), fontSize: 22, fontWeight: FontWeight.w900),
                        filled: false,
                        border: InputBorder.none,
                        enabledBorder: InputBorder.none,
                        focusedBorder: InputBorder.none,
                        contentPadding: EdgeInsets.zero,
                      ),
                    ),
                  ),
                ],
              ),
            ),

            // ---------- Danh mục (cuộn ngang dạng thẻ gọn, nhấn giữ để sửa)
            _head(
              Icons.category_rounded,
              'Loại lịch trình',
              trailing: Text('Nhấn giữ để sửa', style: TextStyle(fontSize: 11, color: scheme.onSurfaceVariant)),
            ),
            SizedBox(
              height: _stripH(40),
              child: ListView(
                scrollDirection: Axis.horizontal,
                children: [
                  for (final (i, c) in cats.indexed)
                    Padding(
                      padding: const EdgeInsets.only(right: 8),
                      child: GestureDetector(
                        onLongPress: () => editCategory(context, ref, type: 3, existing: c),
                        child: Pressable(
                          onTap: () {
                            Haptic.selectionClick();
                            setState(() {
                              categoryId = c.id;
                              color = hexColor(c.color, color);
                            });
                          },
                          child: Builder(
                            builder: (_) {
                              final on = categoryId == c.id;
                              final cc = hexColor(c.color, color);
                              return AnimatedContainer(
                                duration: const Duration(milliseconds: 220),
                                padding: const EdgeInsets.symmetric(horizontal: 10),
                                decoration: BoxDecoration(
                                  color: on ? cc.withValues(alpha: 0.18) : scheme.surfaceContainerHigh,
                                  borderRadius: BorderRadius.circular(999),
                                  border: Border.all(color: on ? cc : Colors.transparent, width: 1.5),
                                ),
                                child: Row(
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    CircleIcon(icon: c.icon, color: cc, size: 24),
                                    const SizedBox(width: 6),
                                    Text(c.name, style: TextStyle(fontSize: 12.5, fontWeight: on ? FontWeight.w800 : FontWeight.w500)),
                                  ],
                                ),
                              );
                            },
                          ),
                        ),
                      ).stagger(i),
                    ),
                  Pressable(
                    onTap: () async {
                      final before = cats.map((c) => c.id).toSet();
                      await editCategory(context, ref, type: 3);
                      final added = _eventCategories().where((c) => !before.contains(c.id)).firstOrNull;
                      if (added != null) {
                        setState(() {
                          categoryId = added.id;
                          color = hexColor(added.color, color);
                        });
                      }
                    },
                    child: Container(
                      padding: const EdgeInsets.symmetric(horizontal: 12),
                      decoration: BoxDecoration(
                        borderRadius: BorderRadius.circular(999),
                        border: Border.all(color: scheme.outlineVariant),
                      ),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Icon(Icons.add_rounded, size: 16, color: scheme.onSurfaceVariant),
                          const SizedBox(width: 4),
                          Text('Thêm', style: TextStyle(fontSize: 12.5, color: scheme.onSurfaceVariant)),
                        ],
                      ),
                    ),
                  ),
                ],
              ),
            ),

            // ---------- Thời gian
            SizedBox(key: _timeKey), // mốc cuộn tới khi lỗi giờ kết thúc
            _head(
              Icons.schedule_rounded,
              'Thời gian',
              trailing: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text('Cả ngày', style: TextStyle(fontSize: 13, color: scheme.onSurfaceVariant)),
                  const SizedBox(width: 6),
                  Transform.scale(
                    scale: 0.85,
                    child: Switch(value: allDay, onChanged: (v) => setState(() => allDay = v)),
                  ),
                ],
              ),
            ),
            SizedBox(
              height: _stripH(38),
              child: ListView(
                scrollDirection: Axis.horizontal,
                children: [
                  _chip('Dương lịch', calType == CalendarKind.solar, () => _setCalType(CalendarKind.solar), icon: Icons.wb_sunny_rounded),
                  _chip('Âm lịch', calType == CalendarKind.lunar, () => _setCalType(CalendarKind.lunar), icon: Icons.nightlight_round),
                ],
              ),
            ),
            if (calType == CalendarKind.lunar) _lunarPickerBlock(scheme),
            const SizedBox(height: 10),
            Row(
              children: [
                _timeBlock('Bắt đầu', start, () async {
                  final d = await pickDateTime(context, start, withTime: !allDay, title: 'Bắt đầu');
                  if (d != null) {
                    setState(() {
                      // Dời cả giờ kết thúc theo để giữ nguyên thời lượng
                      if (end != null) end = d.add(end!.difference(start));
                      start = d;
                      if (calType == CalendarKind.lunar) lunar = LunarCalendar.fromSolar(d);
                    });
                  }
                }),
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 6),
                  child: Icon(Icons.arrow_forward_rounded, size: 18, color: scheme.onSurfaceVariant),
                ),
                _timeBlock(
                  'Kết thúc',
                  end,
                  () async {
                    final d = await pickDateTime(
                      context,
                      end ?? start.add(const Duration(hours: 1)),
                      withTime: !allDay,
                      firstDate: dateOnly(start),
                      title: 'Kết thúc',
                    );
                    if (d != null) setState(() => end = d);
                  },
                  onClear: () => setState(() => end = null),
                  duration: mins != null && mins > 0 ? (allDay ? '${(mins / 1440).ceil()} ngày' : ScheduleTime.durationLabel(mins)) : null,
                ),
              ],
            ),
            // Kết thúc sớm hơn bắt đầu cùng ngày: gợi ý chuyển sang hôm sau, người dùng tự xác nhận (không tự suy diễn).
            AnimatedSize(
              duration: const Duration(milliseconds: 250),
              curve: Curves.easeOutCubic,
              alignment: Alignment.topCenter,
              child: switch (allDay ? null : ScheduleTime.overnightSuggestion(start, end)) {
                final DateTime next => Padding(
                  key: const ValueKey('overnight'),
                  padding: const EdgeInsets.only(top: 10),
                  child: Container(
                    padding: const EdgeInsets.fromLTRB(12, 10, 8, 10),
                    decoration: BoxDecoration(color: scheme.errorContainer.withValues(alpha: 0.55), borderRadius: BorderRadius.circular(14)),
                    child: Wrap(
                      crossAxisAlignment: WrapCrossAlignment.center,
                      spacing: 8,
                      runSpacing: 6,
                      children: [
                        Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Icon(Icons.nightlight_round, size: 18, color: scheme.onErrorContainer),
                            const SizedBox(width: 8),
                            Flexible(
                              child: Text(
                                'Giờ kết thúc sớm hơn giờ bắt đầu. Kết thúc vào hôm sau (${_short(next)})? '
                                'Thời lượng sẽ là ${ScheduleTime.durationLabel(next.difference(start).inMinutes)}.',
                                style: TextStyle(fontSize: 12.5, color: scheme.onErrorContainer),
                              ),
                            ),
                          ],
                        ),
                        FilledButton.tonal(
                          style: FilledButton.styleFrom(minimumSize: const Size(0, 40)),
                          onPressed: () {
                            Haptic.selectionClick();
                            setState(() => end = next);
                          },
                          child: const Text('Chuyển sang hôm sau'),
                        ),
                      ],
                    ),
                  ),
                ),
                _ => const SizedBox(width: double.infinity),
              },
            ),
            if (widget.id != null)
              (() {
                final childItems = ref.read(storeProvider).all(E.eventItems).map(EventItemRec.new).where((i) => i.eventId == widget.id).toList();
                final affected = ActivityTimeDefaults.affectedItemsOnParentChange(
                  newStart: start,
                  newEnd: end,
                  newAllDay: allDay,
                  items: childItems,
                );
                if (affected.isEmpty) return const SizedBox.shrink();
                return Padding(
                  padding: const EdgeInsets.only(top: 10),
                  child: Container(
                    padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                    decoration: BoxDecoration(
                      color: AppColors.warning.withValues(alpha: 0.14),
                      borderRadius: BorderRadius.circular(14),
                      border: Border.all(color: AppColors.warning.withValues(alpha: 0.45)),
                    ),
                    child: Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        const Icon(Icons.info_outline_rounded, size: 18, color: AppColors.warning),
                        const SizedBox(width: 8),
                        Expanded(
                          child: Text(
                            'Có ${affected.length} hoạt động con nằm ngoài khung giờ mới. Các hoạt động con vẫn được giữ nguyên để bạn tự điều chỉnh sau khi lưu.',
                            style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w600, color: scheme.onSurface),
                          ),
                        ),
                      ],
                    ),
                  ),
                );
              })(),
            const SizedBox(height: 10),
            SizedBox(
              height: _stripH(38),
              child: ListView(
                scrollDirection: Axis.horizontal,
                children: [
                  for (final (label, d)
                      in allDay
                          ? [
                              ('1 ngày', const Duration(days: 0)),
                              ('2 ngày', const Duration(days: 1)),
                              ('3 ngày', const Duration(days: 2)),
                              ('1 tuần', const Duration(days: 6)),
                            ]
                          : [
                              ('30 phút', const Duration(minutes: 30)),
                              ('1 giờ', const Duration(hours: 1)),
                              ('2 giờ', const Duration(hours: 2)),
                              ('Nửa ngày', const Duration(hours: 4)),
                            ])
                    _chip(label, end != null && end!.difference(start) == d, () => setState(() => end = start.add(d))),
                  // Lịch qua đêm: dời giờ kết thúc sang hôm sau (giữ nguyên giờ, phút).
                  if (!allDay && end != null)
                    _chip('+1 ngày', false, () => setState(() => end = DateTime(end!.year, end!.month, end!.day + 1, end!.hour, end!.minute))),
                ],
              ),
            ),

            // ---------- Ngày quan trọng
            _importantSection(scheme),

            // ---------- Nhắc
            _head(
              Icons.notifications_active_rounded,
              important ? 'Nhắc ngày quan trọng' : 'Nhắc trước',
              trailing: important && _multiMode
                  ? TextButton.icon(
                      onPressed: () async {
                        final t = await showModernTimePicker(
                          context,
                          initial: TimeOfDay(hour: rspec.hour, minute: rspec.minute),
                          title: 'Giờ nhắc',
                        );
                        if (t != null) _touch(ReminderSpec(days: rspec.days, hour: t.hour, minute: t.minute));
                      },
                      icon: const Icon(Icons.schedule_rounded, size: 16),
                      label: Text('Lúc ${rspec.timeText}'),
                    )
                  : TextButton(onPressed: () => context.push('/settings/time'), child: const Text('Sửa mốc')),
            ),
            AnimatedSize(
              duration: const Duration(milliseconds: 250),
              curve: Curves.easeOutCubic,
              child: important && !_multiMode ? _legacyReminderNote(scheme) : const SizedBox(width: double.infinity),
            ),
            AnimatedSwitcher(
              duration: const Duration(milliseconds: 250),
              child: SizedBox(
                key: ValueKey(important && _multiMode),
                height: _stripH(38),
                child: ListView(
                  scrollDirection: Axis.horizontal,
                  children: important && rspecStatus != SpecStatus.ok && !_multiMode && rspecStatus != SpecStatus.absent
                      ? const []
                      : important && _multiMode
                      ? [
                          _chip(
                            'Không nhắc',
                            rspec.days.isEmpty,
                            () => _touch(ReminderSpec(days: const [], hour: rspec.hour, minute: rspec.minute)),
                            icon: Icons.notifications_off_rounded,
                          ),
                          // Mốc cho chọn theo cấu hình chung + mốc đang lưu (nếu cấu hình đổi, mốc cũ vẫn thấy để bỏ chọn).
                          for (final d in ({...ReminderConfig.of(ref.read(storeProvider)).dayOptions, ...rspec.days}.toList()..sort()))
                            _chip(d == 0 ? 'Đúng ngày' : 'Trước $d ngày', rspec.days.contains(d), () {
                              final days = {...rspec.days};
                              final max = ReminderConfig.of(ref.read(storeProvider)).maxMarks;
                              if (!days.contains(d) && days.length >= max) return showToast(context, 'Tối đa $max mốc nhắc', error: true);
                              days.contains(d) ? days.remove(d) : days.add(d);
                              _touch(ReminderSpec(days: (days.toList()..sort()), hour: rspec.hour, minute: rspec.minute));
                            }),
                        ]
                      : [
                          for (final m in remindOpts)
                            _chip(
                              m == -1 ? 'Không nhắc' : _remindLabel(m).replaceFirst('Trước ', ''),
                              m == -1 ? remind == null : remind == m,
                              () => setState(() => remind = m == -1 ? null : m),
                              icon: m == -1 ? Icons.notifications_off_rounded : null,
                            ),
                        ],
                ),
              ),
            ),

            // ---------- Lặp lại
            _head(Icons.repeat_rounded, 'Lặp lại'),
            SizedBox(
              height: _stripH(38),
              child: ListView(
                scrollDirection: Axis.horizontal,
                children: [
                  for (final e in {'NONE': 'Không lặp', 'DAILY': 'Mỗi ngày', 'WEEKLY': 'Mỗi tuần', 'MONTHLY': 'Mỗi tháng', 'YEARLY': 'Mỗi năm'}.entries)
                    if (!important || e.key == 'NONE' || e.key == 'YEARLY' || (e.key == 'MONTHLY' && calType == CalendarKind.solar))
                      _chip(e.value, freq == e.key, () => setState(() => freq = e.key)),
                ],
              ),
            ),
            AnimatedSize(
              duration: const Duration(milliseconds: 280),
              curve: Curves.easeOutCubic,
              child: Column(
                children: [
                  if (freq == 'WEEKLY')
                    Padding(
                      padding: const EdgeInsets.only(top: 12),
                      child: Row(
                        mainAxisAlignment: MainAxisAlignment.spaceBetween,
                        children: [
                          for (var i = 1; i <= 7; i++)
                            _Pill(
                              label: Fmt.weekdaysShort[i - 1],
                              round: true,
                              color: color,
                              selected: weekdays.contains(i),
                              onTap: () => setState(() => weekdays.contains(i) ? weekdays.remove(i) : weekdays.add(i)),
                            ),
                        ],
                      ),
                    ),
                  if (freq == 'MONTHLY')
                    Padding(
                      padding: const EdgeInsets.only(top: 10),
                      child: Align(
                        alignment: Alignment.centerLeft,
                        child: Text(
                          important && start.day > 28
                              ? 'Lặp vào ngày ${start.day} hằng tháng — tháng không có ngày ${start.day} thì dùng ngày cuối tháng'
                              : 'Lặp vào ngày ${start.day} hằng tháng',
                          style: TextStyle(color: scheme.onSurfaceVariant),
                        ),
                      ),
                    ),
                  if (freq != 'NONE')
                    Padding(
                      padding: const EdgeInsets.only(top: 10),
                      child: AppCard(
                        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 2),
                        child: InfoTile(
                          icon: Icons.event_busy_rounded,
                          label: 'Lặp đến',
                          value: until == null ? 'Mãi mãi' : Fmt.date(until!),
                          color: color,
                          onTap: () async {
                            final d = await pickDateTime(context, until ?? start.add(const Duration(days: 30)), withTime: false, title: 'Lặp đến ngày');
                            setState(() => until = d);
                          },
                        ),
                      ),
                    ),
                ],
              ),
            ),

            // ---------- Chi tiết
            _head(Icons.notes_rounded, 'Chi tiết'),
            FormSection(
              children: [
                Row(
                  children: [
                    Expanded(
                      child: SectionField(controller: location, hint: 'Địa điểm', icon: Icons.place_rounded),
                    ),
                    GpsIconButton(onPicked: (addr) => setState(() => location.text = addr)),
                  ],
                ),
                SectionField(
                  controller: cost,
                  hint: 'Chi phí dự kiến',
                  icon: Icons.payments_rounded,
                  keyboardType: TextInputType.number,
                  inputFormatters: const [ThousandsInputFormatter()],
                ),
                SectionField(controller: note, hint: 'Ghi chú', icon: Icons.edit_note_rounded, maxLines: 4),
              ],
            ),

            _head(Icons.palette_rounded, 'Màu'),
            AppCard(
              padding: const EdgeInsets.all(14),
              child: ColorPickerRow(value: color, onChanged: (c) => setState(() => color = c)),
            ),

            if (widget.id == null)
              Container(
                margin: const EdgeInsets.only(top: 16),
                padding: const EdgeInsets.all(12),
                decoration: BoxDecoration(color: color.withValues(alpha: 0.10), borderRadius: BorderRadius.circular(16)),
                child: Row(
                  children: [
                    Icon(Icons.tips_and_updates_rounded, color: color, size: 20),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Text(
                        'Tạo xong bạn có thể thêm các hoạt động theo giờ trong ngày (ăn sáng, di chuyển, tham quan…)',
                        style: TextStyle(color: scheme.onSurfaceVariant, fontSize: 13),
                      ),
                    ),
                  ],
                ),
              ),
          ],
        ),
      ),
    );
  }
}

// ============================================================================ Hoạt động theo giờ

Future<(int, int)?> _pickTime(BuildContext context, (int, int) initial) async {
  final t = await showModernTimePicker(
    context,
    initial: TimeOfDay(hour: initial.$1, minute: initial.$2),
  );
  return t == null ? null : (t.hour, t.minute);
}

/// Thêm / sửa một hoạt động con thuộc lịch trình cha.
Future<void> editEventItem(
  BuildContext context,
  WidgetRef ref, {
  required EventRec event,
  required DateTime day,
  DateTime? occurrence,
  EventItemRec? item,
  (int, int)? suggestStart,

  /// Giờ kết thúc gợi ý, tính bằng phút từ 00:00 của [day] (1440 = 00:00 hôm sau).
  int? suggestEndMin,
}) async {
  final store = ref.read(storeProvider);
  final cfg = TimeConfig.of(store);
  final occStart = occurrence ?? event.startAt;
  final occEnd = event.endAt == null ? null : occStart.add(event.endAt!.difference(event.startAt));
  final existingOnDay = eventItemsOn(store, event.id, day);

  final resolved = ActivityTimeDefaults.resolve(
    event: event,
    occurrenceStart: occStart,
    occurrenceEnd: occEnd,
    selectedDay: day,
    existingItemsOnDay: existingOnDay,
    editingItem: item,
    explicitStart: suggestStart,
    explicitEndMin: suggestEndMin,
    timeConfig: cfg,
  );

  final title = TextEditingController(text: item?.title);
  final location = TextEditingController(text: item?.location);
  final note = TextEditingController(text: item?.note);
  final cost = TextEditingController(text: amountText(item?.cost));
  var start = resolved.start;
  (int, int)? end = resolved.end;
  // Lệch ngày của giờ kết thúc (0 = cùng ngày, 1 = hôm sau): hoạt động qua đêm giữ đúng ngày, không modulo 24.
  var endOff = resolved.endDayOffset;
  int startAbs() => start.$1 * 60 + start.$2;
  int? endAbs() => end == null ? null : end!.$1 * 60 + end!.$2 + endOff * 1440;
  var saving = false;
  var icon = item?.icon ?? 'event';
  String? titleError;
  String? timeError;
  var initialWarning = resolved.warning;
  final color = hexColor(event.color, Theme.of(context).colorScheme.primary);
  // Ảnh của hoạt động: chỉ ghi vào kho khi bấm Lưu/Thêm.
  final itemId = item?.id ?? newId();
  final oldPhotos = store.all(E.eventPhotos).map(EventPhoto.new).where((p) => p.eventItemId == itemId).toList();
  final photoIds = [for (final p in oldPhotos) p.fileId];

  String? currentBoundsWarning() {
    final live = ActivityTimeDefaults.checkBounds(
      event: event,
      occurrenceStart: occStart,
      occurrenceEnd: occEnd,
      selectedDay: day,
      start: start,
      end: end,
      endDayOffset: end == null ? 0 : endOff,
    );
    return live ?? initialWarning;
  }

  final parentTimeText = event.isAllDay
      ? 'Cả ngày'
      : '${Fmt.time(occStart)}${occEnd != null ? ' – ${Fmt.time(occEnd)}' : ''}';

  await showModalBottomSheet(
    sheetAnimationStyle: kSheetAnim,
    context: context,
    isScrollControlled: true,
    builder: (ctx) => StatefulBuilder(
      builder: (ctx, set) {
        final scheme = Theme.of(ctx).colorScheme;
        final boundsWarning = currentBoundsWarning();
        return FormSheetBody(
          dirty: () => [title.text, location.text, note.text, cost.text, start, end, endOff, icon, photoIds.length].join('|'),
          listen: [title, location, note, cost],
          dirtyMessage: 'Hoạt động chưa được lưu.',
          padding: const EdgeInsets.fromLTRB(FormTokens.hPad, 0, FormTokens.hPad, 16),
          action: Row(
            children: [
              if (item != null)
                TextButton.icon(
                  style: TextButton.styleFrom(foregroundColor: AppColors.expense),
                  onPressed: () async {
                    final ok = await showDialog<bool>(
                      context: ctx,
                      builder: (d) => AlertDialog(
                        title: const Text('Xoá hoạt động?'),
                        content: Text('Xoá "${item.title}" khỏi lịch trình?'),
                        actions: [
                          TextButton(onPressed: () => Navigator.pop(d, false), child: const Text('Huỷ')),
                          FilledButton(
                            style: FilledButton.styleFrom(backgroundColor: AppColors.expense),
                            onPressed: () => Navigator.pop(d, true),
                            child: const Text('Xoá'),
                          ),
                        ],
                      ),
                    );
                    if (ok != true) return;
                    final st = ref.read(storeProvider);
                    for (final p in oldPhotos) {
                      st.remove(E.eventPhotos, p.id);
                    }
                    st.remove(E.eventItems, item.id);
                    if (ctx.mounted) Navigator.pop(ctx);
                  },
                  icon: const Icon(Icons.delete_outline_rounded),
                  label: const Text('Xoá'),
                ),
              if (item != null) const SizedBox(width: 8),
              Expanded(
                child: FormSaveButton(
                  label: item == null ? 'Thêm' : 'Lưu',
                  onPressed: () {
                    if (saving) return;
                    final t = title.text.trim();
                    final ea = endAbs();
                    String? tErr;
                    String? tmErr;
                    if (t.isEmpty) tErr = 'Vui lòng nhập tên hoạt động';
                    if (ea != null && ea <= startAbs()) {
                      tmErr = 'Giờ kết thúc phải sau giờ bắt đầu — bật "Kết thúc hôm sau" nếu qua đêm';
                    }
                    if (tErr != null || tmErr != null) {
                      set(() {
                        titleError = tErr;
                        timeError = tmErr;
                      });
                      return;
                    }
                    saving = true;
                    final st = ref.read(storeProvider);
                    st.put(E.eventItems, {
                      ...?item?.m,
                      'id': itemId,
                      'eventId': event.id,
                      'occurrenceDate': Fmt.isoDate(day),
                      'startTime': timeIso(start),
                      'endTime': end == null ? null : timeIso(end!),
                      'endDayOffset': end == null ? 0 : endOff,
                      'title': t,
                      'location': location.text.trim().isEmpty ? null : location.text.trim(),
                      'note': note.text.trim().isEmpty ? null : note.text.trim(),
                      'cost': cost.text.trim().isEmpty ? null : parseAmount(cost.text),
                      'icon': icon,
                      'isDone': item?.isDone ?? false,
                      'sortOrder': item?.m['sortOrder'] ?? existingOnDay.length,
                      'addedByUserId': item?.m['addedByUserId'] ?? ref.read(sessionProvider).userId ?? '00000000-0000-0000-0000-000000000000',
                    });
                    for (final p in oldPhotos) {
                      if (!photoIds.contains(p.fileId)) st.remove(E.eventPhotos, p.id);
                    }
                    final had = {for (final p in oldPhotos) p.fileId};
                    for (final (i, fid) in photoIds.indexed) {
                      if (had.contains(fid)) continue;
                      st.put(E.eventPhotos, {
                        'eventId': event.id,
                        'eventItemId': itemId,
                        'fileId': fid,
                        'occurrenceDate': Fmt.isoDate(day),
                        'addedByUserId': ref.read(sessionProvider).userId ?? '00000000-0000-0000-0000-000000000000',
                        'sortOrder': i,
                      });
                    }
                    Haptic.lightImpact();
                    Navigator.pop(ctx);
                  },
                ),
              ),
            ],
          ),
          children: [
            Text(
              item == null ? 'Thêm hoạt động' : 'Sửa hoạt động',
              style: const TextStyle(fontSize: 19, fontWeight: FontWeight.w800),
            ),
            const SizedBox(height: 4),
            Row(
              children: [
                Icon(Icons.event_note_rounded, size: 14, color: color),
                const SizedBox(width: 6),
                Expanded(
                  child: Text(
                    '${event.title} · ${Fmt.dayHeader(day)} ($parentTimeText)',
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w600, color: scheme.onSurfaceVariant),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 14),
            Row(
              children: [
                Expanded(
                  child: _TimeBox(
                    label: 'Bắt đầu',
                    value: timeStr(start),
                    color: color,
                    onTap: () async {
                      final t = await _pickTime(ctx, start);
                      if (t != null) {
                        set(() {
                          start = t;
                          timeError = null;
                          initialWarning = null;
                        });
                      }
                    },
                  ),
                ),
                const Padding(padding: EdgeInsets.symmetric(horizontal: 10), child: Icon(Icons.arrow_forward_rounded)),
                Expanded(
                  child: _TimeBox(
                    label: endOff > 0 ? 'Kết thúc · hôm sau' : 'Kết thúc',
                    value: end == null ? '--:--' : timeStr(end!),
                    color: color,
                    onClear: end == null
                        ? null
                        : () => set(() {
                            end = null;
                            endOff = 0;
                            timeError = null;
                            initialWarning = null;
                          }),
                    onTap: () async {
                      final t = await _pickTime(ctx, end ?? ((start.$1 + 1) % 24, start.$2));
                      if (t != null) {
                        set(() {
                          end = t;
                          timeError = null;
                          initialWarning = null;
                        });
                      }
                    },
                  ),
                ),
              ],
            ),
            // Thời lượng + lựa chọn kết thúc hôm sau (qua đêm), cảnh báo khi kết thúc sớm hơn bắt đầu.
            if (end != null) ...[
              const SizedBox(height: 8),
              Wrap(
                spacing: 8,
                runSpacing: 6,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  FilterChip(
                    avatar: const Icon(Icons.nightlight_round, size: 16),
                    label: const Text('Kết thúc hôm sau'),
                    selected: endOff > 0,
                    onSelected: (v) => set(() {
                      endOff = v ? 1 : 0;
                      timeError = null;
                    }),
                  ),
                  if (endAbs()! > startAbs())
                    Text(
                      'Thời lượng ${ScheduleTime.durationLabel(endAbs()! - startAbs())}',
                      style: TextStyle(fontSize: 12.5, color: scheme.onSurfaceVariant),
                    ),
                ],
              ),
              if (endAbs()! <= startAbs())
                Padding(
                  padding: const EdgeInsets.only(top: 6),
                  child: Wrap(
                    crossAxisAlignment: WrapCrossAlignment.center,
                    spacing: 8,
                    children: [
                      Text('Giờ kết thúc sớm hơn bắt đầu.', style: TextStyle(fontSize: 12.5, color: scheme.error)),
                      TextButton(
                        onPressed: () => set(() {
                          endOff = 1;
                          timeError = null;
                        }),
                        child: Text('Chuyển sang hôm sau (${ScheduleTime.durationLabel(end!.$1 * 60 + end!.$2 + 1440 - startAbs())})'),
                      ),
                    ],
                  ),
                ),
            ],
            if (timeError != null)
              Padding(
                padding: const EdgeInsets.only(top: 6),
                child: Text(timeError!, style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w600, color: scheme.error)),
              ),
            if (boundsWarning != null)
              Padding(
                padding: const EdgeInsets.only(top: 8),
                child: Container(
                  padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                  decoration: BoxDecoration(
                    color: AppColors.warning.withValues(alpha: 0.14),
                    borderRadius: BorderRadius.circular(12),
                    border: Border.all(color: AppColors.warning.withValues(alpha: 0.45)),
                  ),
                  child: Row(
                    children: [
                      const Icon(Icons.info_outline_rounded, size: 16, color: AppColors.warning),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Text(
                          boundsWarning,
                          style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w600, color: scheme.onSurface),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            const SizedBox(height: FormTokens.fieldGap),
            TextField(
              controller: title,
              autofocus: item == null,
              onChanged: (_) {
                if (titleError != null) set(() => titleError = null);
              },
              style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w700),
              decoration: InputDecoration(
                labelText: 'Tên hoạt động',
                hintText: 'Làm gì? (VD: Ăn sáng phở)',
                errorText: titleError,
              ),
            ),
          const SizedBox(height: 8),
          SizedBox(
            // Cao thêm theo cỡ chữ hệ thống để nhãn chip không bị cắt (36 ở cỡ chữ thường).
            height: (MediaQuery.textScalerOf(ctx).scale(14) * 1.3 + 18).clamp(36.0, double.infinity),
            child: ListView(
              scrollDirection: Axis.horizontal,
              children: [
                // Mẫu hoạt động do người dùng cấu hình (Danh mục → Hoạt động)
                for (final t in ref.read(financeProvider).categories.where((c) => c.type == 4))
                  Padding(
                    padding: const EdgeInsets.only(right: 6),
                    child: ActionChip(
                      avatar: Icon(iconOf(t.icon), size: 16, color: hexColor(t.color)),
                      label: Text(t.name),
                      onPressed: () => set(() {
                        title.text = t.name;
                        icon = t.icon ?? 'event';
                      }),
                    ),
                  ),
                ActionChip(
                  avatar: const Icon(Icons.tune_rounded, size: 16),
                  label: const Text('Sửa mẫu'),
                  onPressed: () => GoRouter.of(ctx).push('/categories', extra: {'type': 4}),
                ),
              ],
            ),
          ),
          const SizedBox(height: FormTokens.fieldGap),
          FormSection(
            children: [
              Row(
                children: [
                  Expanded(
                    child: SectionField(controller: location, hint: 'Địa điểm', icon: Icons.place_rounded),
                  ),
                  GpsIconButton(onPicked: (addr) => set(() => location.text = addr)),
                ],
              ),
              SectionField(
                controller: cost,
                hint: 'Chi phí',
                icon: Icons.payments_rounded,
                keyboardType: TextInputType.number,
                inputFormatters: const [ThousandsInputFormatter()],
              ),
              SectionField(controller: note, hint: 'Ghi chú', icon: Icons.notes_rounded, maxLines: 3),
            ],
          ),
          const SizedBox(height: FormTokens.sectionGap),
          Row(
            children: [
              Icon(Icons.photo_library_rounded, size: 18, color: color),
              const SizedBox(width: 6),
              Text('Ảnh${photoIds.isEmpty ? '' : ' · ${photoIds.length}'}', style: const TextStyle(fontWeight: FontWeight.w800)),
            ],
          ),
          const SizedBox(height: 8),
          PhotoGrid(
            size: 76,
            fileIds: photoIds,
            onAdd: () async {
              final ids = await pickPhotos(ctx, ref);
              if (ids.isNotEmpty) set(() => photoIds.addAll(ids));
            },
            onRemove: (id) => set(() => photoIds.remove(id)),
          ),
        ],
      );
      },
    ),
  );
}

class _TimeBox extends StatelessWidget {
  const _TimeBox({required this.label, required this.value, required this.color, required this.onTap, this.onClear});
  final String label;
  final String value;
  final Color color;
  final VoidCallback onTap;
  final VoidCallback? onClear;

  @override
  Widget build(BuildContext context) => Pressable(
    onTap: onTap,
    child: Container(
      padding: const EdgeInsets.symmetric(vertical: 10, horizontal: 8),
      decoration: BoxDecoration(color: color.withValues(alpha: 0.12), borderRadius: BorderRadius.circular(16)),
      child: Stack(
        alignment: Alignment.center,
        children: [
          Column(
            children: [
              Text(
                label,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(fontSize: 12, color: color, fontWeight: FontWeight.w600),
              ),
              Text(
                value,
                style: TextStyle(fontSize: 24, fontWeight: FontWeight.w800, color: color),
              ),
            ],
          ),
          if (onClear != null)
            Positioned(
              right: 0,
              top: 0,
              child: GestureDetector(
                onTap: onClear,
                child: Icon(Icons.close_rounded, size: 16, color: color.withValues(alpha: 0.7)),
              ),
            ),
        ],
      ),
    ),
  );
}

String durationText(int minutes) {
  if (minutes < 60) return '$minutes phút';
  final h = minutes ~/ 60, m = minutes % 60;
  return m == 0 ? '$h giờ' : '$h giờ $m phút';
}

/// Phút kết thúc của hoạt động tính từ 00:00 ngày của nó (qua đêm → > 1440; không modulo 24).
int _endMin(EventItemRec it) => it.endAbsMinutes;

/// Thẻ trạng thái: đang diễn ra / tiếp theo / đã xong, tự cập nhật theo phút.
class DayStatusCard extends StatelessWidget {
  const DayStatusCard({super.key, required this.items, required this.day, required this.now, required this.color});
  final List<EventItemRec> items;
  final DateTime day;
  final DateTime now;
  final Color color;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final today = dateOnly(now);
    final nowMin = now.hour * 60 + now.minute;
    final done = items.where((i) => i.isDone).length;
    IconData icon = Icons.schedule_rounded;
    String title;
    String? sub;
    double? progress;

    if (items.isEmpty) {
      title = 'Chưa có hoạt động';
      sub = 'Chạm vào trục giờ để thêm · nhấn giữ rồi kéo để chọn khoảng giờ';
    } else if (dateOnly(day).isAfter(today)) {
      final d = dateOnly(day).difference(today).inDays;
      icon = Icons.hourglass_top_rounded;
      title = d == 1 ? 'Ngày mai bắt đầu lúc ${timeStr(items.first.start)}' : 'Còn $d ngày nữa';
      sub = 'Hoạt động đầu tiên: ${items.first.title}';
    } else if (dateOnly(day).isBefore(today)) {
      icon = Icons.history_rounded;
      title = 'Đã qua · hoàn thành $done/${items.length}';
    } else {
      final current = items.where((i) => !i.isDone && i.startMinutes <= nowMin && nowMin < _endMin(i)).firstOrNull;
      final next = items.where((i) => !i.isDone && i.startMinutes > nowMin).firstOrNull;
      if (current != null) {
        icon = Icons.play_circle_fill_rounded;
        title = 'Đang diễn ra: ${current.title}';
        sub = 'Còn ${durationText(_endMin(current) - nowMin)}${next != null ? ' · tiếp theo ${next.title} lúc ${timeStr(next.start)}' : ''}';
        progress = (nowMin - current.startMinutes) / (_endMin(current) - current.startMinutes);
      } else if (next != null) {
        icon = Icons.skip_next_rounded;
        title = 'Tiếp theo: ${next.title}';
        sub = 'Lúc ${timeStr(next.start)} · còn ${durationText(next.startMinutes - nowMin)}';
      } else {
        icon = Icons.celebration_rounded;
        title = 'Đã xong các hoạt động hôm nay 🎉';
      }
    }

    return AppCard(
      gradient: LinearGradient(colors: [color.withValues(alpha: 0.28), color.withValues(alpha: 0.08)], begin: Alignment.topLeft, end: Alignment.bottomRight),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Container(
                    padding: const EdgeInsets.all(10),
                    decoration: BoxDecoration(color: color, shape: BoxShape.circle),
                    child: Icon(icon, color: Colors.white, size: 22),
                  )
                  .animate(onPlay: (c) => Motion.reduced ? null : c.repeat(reverse: true))
                  .scaleXY(begin: 1, end: progress != null ? 1.08 : 1, duration: 900.ms)
                  .isolated(),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(title, style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 16)),
                    if (sub != null) Text(sub, style: TextStyle(fontSize: 13, color: scheme.onSurfaceVariant)),
                  ],
                ),
              ),
              if (items.isNotEmpty)
                Column(
                  children: [
                    Text(
                      '$done/${items.length}',
                      style: TextStyle(fontWeight: FontWeight.w800, color: color, fontSize: 16),
                    ),
                    Text('xong', style: TextStyle(fontSize: 11, color: scheme.onSurfaceVariant)),
                  ],
                ),
            ],
          ),
          if (progress != null) ...[
            const SizedBox(height: 10),
            ClipRRect(
              borderRadius: BorderRadius.circular(6),
              child: TweenAnimationBuilder<double>(
                tween: Tween(begin: 0, end: progress.clamp(0, 1)),
                duration: const Duration(milliseconds: 800),
                builder: (_, v, __) => LinearProgressIndicator(value: v, minHeight: 6, color: color, backgroundColor: color.withValues(alpha: 0.15)),
              ),
            ),
          ],
        ],
      ),
    );
  }
}

/// Tự cuộn trang khi kéo tới mép trên / dưới vùng nhìn thấy (chỉ chạy trong lúc đang kéo, dừng ngay khi thả tay).
/// [scrollDelta] = quãng trang đã cuộn kể từ lúc bắt đầu kéo → cộng vào toạ độ ngón tay để tính đúng giờ đích.
mixin _EdgeAutoScroll<T extends StatefulWidget> on State<T> {
  ScrollPosition? _asPos;
  double _asStart = 0, _asVel = 0;
  Timer? _asTimer;
  VoidCallback? _asTick;

  double get scrollDelta => (_asPos?.pixels ?? _asStart) - _asStart;

  void autoScrollBegin() {
    _asPos = Scrollable.maybeOf(context, axis: Axis.vertical)?.position;
    _asStart = _asPos?.pixels ?? 0;
  }

  void autoScrollUpdate(Offset global, VoidCallback onTick) {
    final pos = _asPos;
    final box = pos?.context.notificationContext?.findRenderObject();
    if (pos == null || box is! RenderBox || !box.hasSize) return;
    final top = box.localToGlobal(Offset.zero).dy, bottom = top + box.size.height;
    const edge = 56.0, maxStep = 14.0;
    _asVel = global.dy < top + edge
        ? -maxStep * ((top + edge - global.dy) / edge).clamp(0.0, 1.0)
        : global.dy > bottom - edge
        ? maxStep * ((global.dy - (bottom - edge)) / edge).clamp(0.0, 1.0)
        : 0;
    _asTick = onTick;
    if (_asVel == 0) {
      _asTimer?.cancel();
      _asTimer = null;
      return;
    }
    _asTimer ??= Timer.periodic(const Duration(milliseconds: 16), (_) {
      final p = _asPos;
      if (p == null || _asVel == 0 || !mounted) return;
      final to = (p.pixels + _asVel).clamp(p.minScrollExtent, p.maxScrollExtent);
      if (to == p.pixels) return;
      p.jumpTo(to);
      _asTick?.call();
    });
  }

  void autoScrollEnd() {
    _asTimer?.cancel();
    _asTimer = null;
    _asPos = null;
    _asVel = 0;
    _asTick = null;
  }

  @override
  void dispose() {
    _asTimer?.cancel();
    super.dispose();
  }
}

/// Công tắc "Giờ ưu tiên / Cả ngày" — nhớ theo tài khoản (cấu hình thời gian đồng bộ), giữ mọi khoá cấu hình khác.
class ScheduleRangeToggle extends ConsumerWidget {
  const ScheduleRangeToggle({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final store = ref.watchTables(const [E.appSettings]);
    final cfg = TimeConfig.of(store);
    final p = '${cfg.priorityStartHour.toString().padLeft(2, '0')}–${cfg.priorityEndHour.toString().padLeft(2, '0')}';
    return Semantics(
      label: 'Khung giờ hiển thị',
      child: PillToggle<String>(
        value: cfg.rangeMode,
        values: const [ScheduleRangeMode.priority, ScheduleRangeMode.full],
        icons: const [Icons.wb_twilight_rounded, Icons.schedule_rounded],
        labels: ['Giờ ưu tiên $p', 'Cả ngày'],
        tips: ['Chỉ hiện giờ ưu tiên $p (vẫn tạo được lịch mọi giờ)', 'Hiện đủ 00:00 – 24:00'],
        itemWidth: 118,
        onChanged: (v) => TimeConfig.saveRangeMode(ref.read(storeProvider), v),
      ),
    );
  }
}

/// Chỉ báo lịch/hoạt động nằm ngoài giờ ưu tiên + nút mở rộng phía đó (không bao giờ để lịch "biến mất").
class _OutsideBar extends StatelessWidget {
  const _OutsideBar({super.key, required this.before, required this.hour, required this.count, required this.unit, required this.onTap});
  final bool before;
  final int hour;
  final int count;
  final String unit;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final h = '${hour.toString().padLeft(2, '0')}:00';
    final text = count > 0 ? '$count $unit ${before ? 'trước' : 'sau'} $h · Hiện' : 'Mở rộng ${before ? 'trước' : 'sau'} $h';
    final c = count > 0 ? scheme.primary : scheme.onSurfaceVariant;
    return Semantics(
      button: true,
      label: text,
      child: Pressable(
        onTap: () {
          Haptic.selectionClick();
          onTap();
        },
        child: Container(
          constraints: const BoxConstraints(minHeight: 36),
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
          decoration: BoxDecoration(
            color: count > 0 ? scheme.primary.withValues(alpha: 0.10) : scheme.surfaceContainerHighest.withValues(alpha: 0.6),
            borderRadius: BorderRadius.circular(12),
          ),
          child: Row(
            children: [
              Icon(before ? Icons.keyboard_arrow_up_rounded : Icons.keyboard_arrow_down_rounded, size: 18, color: c),
              const SizedBox(width: 6),
              Expanded(
                child: Text(
                  text,
                  style: TextStyle(fontSize: 12.5, fontWeight: count > 0 ? FontWeight.w700 : FontWeight.w500, color: c),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Timeline theo trục giờ của 1 ngày: hoạt động đặt đúng giờ, cao theo thời lượng; vạch đỏ "Bây giờ" chạy theo từng phút.
/// Chạm vào chỗ trống để thêm hoạt động đúng giờ đó. Khung vẽ theo chế độ Giờ ưu tiên / Cả ngày, nhưng giờ được phép
/// tạo/sửa/kéo luôn là cả ngày 00:00–24:00 (kết thúc có thể sang hôm sau).
class DayTimeline extends ConsumerStatefulWidget {
  const DayTimeline({
    super.key,
    required this.event,
    required this.day,
    this.occurrence,
    this.autoScroll = true,
    this.scopedToEvent = false,
    this.canEdit = true,
  });
  final EventRec event;
  final DateTime day;
  final DateTime? occurrence;
  final bool autoScroll;
  final bool scopedToEvent;
  final bool canEdit;

  @override
  ConsumerState<DayTimeline> createState() => _DayTimelineState();
}

class _DayTimelineState extends ConsumerState<DayTimeline> with _EdgeAutoScroll {
  static const hourH = 88.0;
  static const labelW = 46.0;
  late Timer _tick;
  DateTime now = DateTime.now();

  // Kéo để chọn khoảng giờ trống
  int? _selFrom, _selTo;
  // Kéo để dời / đổi thời lượng hoạt động
  String? _dragId;
  bool _resizing = false;
  double _dragStartY = 0, _dragLastY = 0;
  int _dragDelta = 0;
  // Chế độ Giờ ưu tiên / thu gọn theo lịch: người dùng bấm mở rộng phía trước / sau hoặc xem đủ 24 giờ.
  bool _expandBefore = false, _expandAfter = false;
  bool _scopedFull24h = false;
  // Tự cuộn tới giờ đích MỘT lần cho mỗi (chế độ, ngày) — không giật về đầu khi dựng lại.
  final _targetKey = GlobalKey();
  String? _scrolledFor;

  @override
  void initState() {
    super.initState();
    _tick = Timer.periodic(const Duration(seconds: 30), (_) => setState(() => now = DateTime.now()));
  }

  @override
  void didUpdateWidget(DayTimeline old) {
    super.didUpdateWidget(old);
    if (!isSameDay(old.day, widget.day)) {
      _expandBefore = _expandAfter = false;
      _scopedFull24h = false;
      _cancelGestures();
    }
  }

  @override
  void dispose() {
    _tick.cancel();
    super.dispose();
  }

  late HourRange _range;
  late int _snap;

  /// Vị trí dọc → phút trong ngày (làm tròn theo bước cấu hình), kẹp theo MIỀN HỢP LỆ 0..1440 — không theo khung đang vẽ.
  int minuteAt(double dy, {bool floor = false}) {
    final raw = _range.startMin + dy / hourH * 60;
    final m = floor ? ScheduleTime.snapDown(raw, _snap) : ScheduleTime.snap(raw, _snap);
    return m.clamp(0, ScheduleTime.dayMinutes);
  }

  void _updateDrag(double globalY) {
    _dragLastY = globalY;
    final d = ScheduleTime.snap((globalY - _dragStartY + scrollDelta) / hourH * 60, _snap);
    if (d != _dragDelta) {
      Haptic.selectionClick();
      setState(() => _dragDelta = d);
    }
  }

  void _beginDrag(String id, double globalY, {required bool resizing}) {
    autoScrollBegin();
    setState(() {
      _dragId = id;
      _resizing = resizing;
      _dragStartY = _dragLastY = globalY;
      _dragDelta = 0;
    });
  }

  void _moveDrag(Offset global) {
    _updateDrag(global.dy);
    autoScrollUpdate(global, () => _updateDrag(_dragLastY));
  }

  /// Huỷ thao tác đang dở: khôi phục, KHÔNG lưu.
  void _cancelGestures() {
    autoScrollEnd();
    _dragId = null;
    _dragDelta = 0;
    _selFrom = _selTo = null;
  }

  /// Kết quả kéo/giãn (phút bắt đầu, phút kết thúc tính từ 00:00 ngày của hoạt động) — kẹp theo miền hợp lệ, giữ thời lượng khi dời.
  (int, int) _dragResult(EventItemRec it, int delta, bool resizing) {
    final s = it.startMinutes, e = _endMin(it), dur = e - s;
    if (resizing) {
      final maxEnd = e > ScheduleTime.dayMinutes ? e : ScheduleTime.dayMinutes;
      return (s, (e + delta).clamp(s + _snap, maxEnd));
    }
    final ns = ScheduleTime.clampStart(s + delta, minLen: _snap);
    return (ns, ns + dur);
  }

  void _finishDrag(LocalStore store, EventItemRec it) {
    autoScrollEnd();
    final delta = _dragDelta, resizing = _resizing;
    if (_dragId == null) return; // đã huỷ
    setState(() {
      _dragId = null;
      _dragDelta = 0;
    });
    if (delta == 0) return;
    final (s, e) = _dragResult(it, delta, resizing);
    if (s == it.startMinutes && e == _endMin(it)) return;
    store.put(E.eventItems, {...it.m, 'startTime': timeIso((s ~/ 60, s % 60)), if (it.end != null || resizing) ...ScheduleTime.itemEndFields(e)});
    Haptic.lightImpact();
  }

  Widget _timePill(int from, int to, Color color) => Container(
    padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
    decoration: BoxDecoration(color: color, borderRadius: BorderRadius.circular(12)),
    child: Text(
      '${ScheduleTime.hm(from)} – ${ScheduleTime.hm(to)}',
      style: const TextStyle(color: Colors.white, fontSize: 12, fontWeight: FontWeight.w800),
    ),
  );

  @override
  Widget build(BuildContext context) {
    final store = ref.watchTables(scheduleTables);
    final f = ref.watch(financeProvider);
    final scheme = Theme.of(context).colorScheme;
    final e = widget.event;
    final color = hexColor(e.color, scheme.primary);
    final items = eventItemsOn(store, e.id, widget.day);
    final carry = ScheduleIndex.of(store).carryOn(e.id, widget.day);
    final itemPhotos = <String, List<String>>{};
    for (final p in store.all(E.eventPhotos).map(EventPhoto.new)) {
      final iid = p.eventItemId;
      if (iid != null) (itemPhotos[iid] ??= []).add(p.fileId);
    }
    final isToday = isSameDay(now, widget.day);
    final nowMin = now.hour * 60 + now.minute;

    final cfg = TimeConfig.of(store);
    final occStart = widget.occurrence ?? e.startAt;
    final occEnd = e.endAt == null ? null : occStart.add(e.endAt!.difference(e.startAt));
    final range = widget.scopedToEvent
        ? ActivityTimeDefaults.scopedTimelineRange(
            event: e,
            occurrenceStart: occStart,
            occurrenceEnd: occEnd,
            selectedDay: widget.day,
            itemsOnDay: items,
            cfg: cfg,
            expandBefore: _expandBefore,
            expandAfter: _expandAfter,
            full24h: _scopedFull24h,
          )
        : HourRange.visible(cfg, expandBefore: _expandBefore, expandAfter: _expandAfter);
    _range = range;
    _snap = cfg.snapMinutes;
    final startH = range.start, endH = range.end;
    double y(int min) => (min - startH * 60) / 60 * hourH;
    final height = (endH - startH) * hourH;
    final dayMin = ScheduleTime.dayMinutes;
    final (outBefore, outAfter) = countOutside([
      for (final i in items) (i.startMinutes, _endMin(i).clamp(i.startMinutes, dayMin)),
      for (final (_, _, end) in carry) (0, end),
    ], range);

    // Chỉ tự cuộn khi widget bật autoScroll (chế độ xem độc lập). Trong EventDetailPage luôn tắt để không cướp scroll đầu trang.
    final targetMin = isToday ? nowMin : (items.isNotEmpty ? items.first.startMinutes : cfg.priorityStartHour * 60);
    final scrollKey = '${cfg.rangeMode}|${Fmt.isoDate(widget.day)}';
    if (widget.autoScroll && cfg.fullDay && _scrolledFor != scrollKey) {
      _scrolledFor = scrollKey;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        final c = _targetKey.currentContext;
        if (c != null && mounted) Scrollable.ensureVisible(c, alignment: 0.3, duration: Motion.reduced ? Duration.zero : const Duration(milliseconds: 350));
      });
    } else if (!cfg.fullDay || !widget.autoScroll) {
      _scrolledFor = null;
    }

    // Xếp làn cho hoạt động trùng giờ.
    final laneOf = <String, int>{};
    final laneEnds = <int>[];
    for (final (s0, e0, id) in [for (final (it, _, end) in carry) (0, end, 'carry:${it.id}'), for (final it in items) (it.startMinutes, _endMin(it), it.id)]) {
      var lane = laneEnds.indexWhere((end) => end <= s0);
      if (lane == -1) {
        laneEnds.add(e0);
        lane = laneEnds.length - 1;
      } else {
        laneEnds[lane] = e0;
      }
      laneOf[id] = lane;
    }
    final lanes = laneEnds.isEmpty ? 1 : laneEnds.length;

    Widget cutMark(IconData icon) => IgnorePointer(
      child: Container(
        padding: const EdgeInsets.all(1),
        decoration: BoxDecoration(color: color, shape: BoxShape.circle),
        child: Icon(icon, size: 11, color: Colors.white),
      ),
    );

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (!widget.scopedToEvent) ...[
          DayStatusCard(items: items, day: widget.day, now: now, color: color),
          const SizedBox(height: 10),
          Align(alignment: Alignment.centerRight, child: const ScheduleRangeToggle()),
        ] else
          Align(
            alignment: Alignment.centerRight,
            child: Wrap(
              spacing: 8,
              runSpacing: 6,
              alignment: WrapAlignment.end,
              children: [
                ActionChip(
                  avatar: Icon(_scopedFull24h ? Icons.unfold_less_rounded : Icons.schedule_rounded, size: 16),
                  label: Text(_scopedFull24h ? 'Thu gọn theo lịch' : 'Xem đủ 24 giờ'),
                  onPressed: () => setState(() {
                    _scopedFull24h = !_scopedFull24h;
                    if (!_scopedFull24h) _expandBefore = _expandAfter = false;
                  }),
                ),
              ],
            ),
          ),
        AnimatedSize(
          duration: const Duration(milliseconds: 250),
          curve: Curves.easeOutCubic,
          alignment: Alignment.topCenter,
          child: (widget.scopedToEvent ? !_scopedFull24h : !cfg.fullDay) && !_expandBefore && startH > 0
              ? Padding(
                  padding: const EdgeInsets.only(top: 8),
                  child: _OutsideBar(
                    key: const ValueKey('before'),
                    before: true,
                    hour: startH,
                    count: outBefore,
                    unit: 'hoạt động',
                    onTap: () => setState(() => _expandBefore = true),
                  ),
                )
              : const SizedBox(width: double.infinity),
        ),
        const SizedBox(height: 8),
        AppCard(
          padding: const EdgeInsets.fromLTRB(8, 12, 12, 12),
          child: LayoutBuilder(
            builder: (context, box) {
              final laneW = (box.maxWidth - labelW - 8) / lanes;
              final markTop = y(targetMin.clamp(startH * 60, endH * 60));
              return SizedBox(
                height: height + 8,
                child: Stack(
                  clipBehavior: Clip.none,
                  children: [
                    // Mốc để tự cuộn tới (không vẽ gì)
                    Positioned(
                      top: markTop,
                      left: 0,
                      width: 1,
                      height: 1,
                      child: SizedBox(key: _targetKey),
                    ),
                    // Vạch giờ
                    for (var h = startH; h <= endH; h++)
                      Positioned(
                        top: y(h * 60) - 7,
                        left: 0,
                        right: 0,
                        child: Row(
                          children: [
                            SizedBox(
                              width: labelW,
                              child: Text(
                                '${h.toString().padLeft(2, '0')}:00',
                                style: TextStyle(fontSize: 11, color: scheme.onSurfaceVariant, fontFeatures: const [FontFeature.tabularFigures()]),
                              ),
                            ),
                            Expanded(child: Container(height: 1, color: scheme.outlineVariant.withValues(alpha: 0.5))),
                          ],
                        ),
                      ),
                    for (var h = startH; h < endH; h++)
                      Positioned(
                        top: y(h * 60 + 30),
                        left: labelW + 8,
                        right: 0,
                        child: Container(height: 1, color: scheme.outlineVariant.withValues(alpha: 0.18)),
                      ),
                    // Vùng chạm để thêm hoạt động: chạm = thêm đúng giờ; nhấn giữ rồi kéo = chọn khoảng giờ
                    if (widget.canEdit)
                      Positioned(
                        left: labelW,
                        right: 0,
                        top: 0,
                        height: height,
                        child: GestureDetector(
                          behavior: HitTestBehavior.opaque,
                          onTapUp: (d) {
                            final m = ScheduleTime.clampStart(minuteAt(d.localPosition.dy, floor: true), minLen: _snap);
                            Haptic.selectionClick();
                            editEventItem(context, ref, event: e, day: widget.day, occurrence: widget.occurrence, suggestStart: (m ~/ 60, m % 60));
                          },
                          onLongPressStart: (d) {
                            Haptic.mediumImpact();
                            final m = ScheduleTime.clampStart(minuteAt(d.localPosition.dy, floor: true), minLen: _snap);
                            setState(() {
                              _selFrom = m;
                              _selTo = (m + cfg.snapMinutes).clamp(0, dayMin);
                            });
                          },
                          onLongPressMoveUpdate: (d) {
                            final m = minuteAt(d.localPosition.dy);
                            if (m != _selTo) Haptic.selectionClick();
                            setState(() => _selTo = m);
                          },
                          onLongPressCancel: () => setState(_cancelGestures),
                          onLongPressEnd: (_) {
                            final a = _selFrom, b = _selTo;
                            setState(() => _selFrom = _selTo = null);
                            if (a == null || b == null) return;
                            final from = ScheduleTime.clampStart(a < b ? a : b, minLen: cfg.snapMinutes);
                            var to = a < b ? b : a;
                            if (to - from < cfg.snapMinutes) to = from + cfg.snapMinutes;
                            editEventItem(
                              context,
                              ref,
                              event: e,
                              day: widget.day,
                              occurrence: widget.occurrence,
                              suggestStart: (from ~/ 60, from % 60),
                              suggestEndMin: to.clamp(from + 1, dayMin), // 24:00 → 00:00 hôm sau (lệch ngày), không lưu "24:00"
                            );
                          },
                        ),
                      ),
                    // Khối đang chọn khi kéo
                    if (_selFrom != null && _selTo != null)
                      Positioned(
                        left: labelW + 6,
                        right: 0,
                        top: y(_selFrom! < _selTo! ? _selFrom! : _selTo!),
                        height: ((_selTo! - _selFrom!).abs() / 60 * hourH).clamp(28.0, 5000.0),
                        child: IgnorePointer(
                          child: Container(
                            decoration: BoxDecoration(
                              color: color.withValues(alpha: 0.25),
                              borderRadius: BorderRadius.circular(12),
                              border: Border.all(color: color, width: 2),
                            ),
                            alignment: Alignment.topLeft,
                            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                            child: _timePill(_selFrom! < _selTo! ? _selFrom! : _selTo!, _selFrom! < _selTo! ? _selTo! : _selFrom!, color),
                          ),
                        ),
                      ),
                    // Phần đã qua trong ngày hôm nay được phủ mờ
                    if (isToday && nowMin > startH * 60)
                      Positioned(
                        left: labelW,
                        right: 0,
                        top: 0,
                        height: y(nowMin.clamp(startH * 60, endH * 60)),
                        child: IgnorePointer(child: Container(color: scheme.onSurface.withValues(alpha: 0.03))),
                      ),
                    // Phần tiếp diễn của hoạt động qua đêm từ hôm trước (chạm để sửa hoạt động gốc)
                    for (final (it, from, end) in carry)
                      if (end > startH * 60)
                        Positioned(
                          top: y(startH * 60) + 1,
                          left: labelW + 6 + laneOf['carry:${it.id}']! * laneW,
                          width: laneW - 6,
                          height: ((y(end.clamp(startH * 60, endH * 60)) - y(startH * 60)) - 3).clamp(34.0, 5000.0),
                          child: Stack(
                            children: [
                              Positioned.fill(
                                child: _TimelineBlock(
                                  item: it,
                                  carry: true,
                                  photos: itemPhotos[it.id] ?? const [],
                                  color: color,
                                  money: (v) => f.money(v),
                                  past: dateOnly(widget.day).isBefore(dateOnly(now)),
                                  current: false,
                                  onTap: () {
                                    if (!widget.canEdit) return;
                                    editEventItem(context, ref, event: e, day: from, occurrence: widget.occurrence, item: it);
                                  },
                                  onToggle: () {
                                    if (!widget.canEdit) return;
                                    Haptic.selectionClick();
                                    store.put(E.eventItems, {...it.m, 'isDone': !it.isDone});
                                  },
                                ),
                              ),
                              Positioned(top: 2, right: 4, child: cutMark(Icons.arrow_upward_rounded)),
                            ],
                          ),
                        ),
                    // Các hoạt động: nhấn giữ rồi kéo để dời giờ; kéo thanh dưới cùng để đổi thời lượng
                    for (final (i, it) in items.indexed)
                      (() {
                        final dragging = _dragId == it.id;
                        var (s0, e0) = (it.startMinutes, _endMin(it));
                        if (dragging) (s0, e0) = _dragResult(it, _dragDelta, _resizing);
                        // Ngoài khung đang vẽ: chỉ đếm ở thanh chỉ báo (không vẽ lệch ra ngoài).
                        if (!dragging && (e0 <= startH * 60 || s0 >= endH * 60))
                          return const Positioned(left: 0, top: 0, width: 0, height: 0, child: SizedBox.shrink());
                        final cutTop = s0 < startH * 60, cutBottom = e0 > endH * 60;
                        final vs = s0.clamp(startH * 60, endH * 60), ve = e0.clamp(startH * 60, endH * 60);
                        return AnimatedPositioned(
                          key: ValueKey('item:${it.id}'),
                          duration: Duration(milliseconds: dragging ? 0 : 250),
                          curve: Curves.easeOutCubic,
                          top: y(vs) + 1,
                          left: labelW + 6 + laneOf[it.id]! * laneW,
                          width: laneW - 6,
                          height: ((ve - vs) / 60 * hourH - 3).clamp(34, 5000),
                          child: GestureDetector(
                            onLongPressStart: widget.canEdit
                                ? (d) {
                                    Haptic.mediumImpact();
                                    _beginDrag(it.id, d.globalPosition.dy, resizing: false);
                                  }
                                : null,
                            onLongPressMoveUpdate: widget.canEdit ? (d) => _moveDrag(d.globalPosition) : null,
                            onLongPressEnd: widget.canEdit ? (_) => _finishDrag(store, it) : null,
                            onLongPressCancel: widget.canEdit ? () => setState(_cancelGestures) : null,
                            child: AnimatedScale(
                              scale: dragging && !_resizing ? 1.03 : 1,
                              duration: const Duration(milliseconds: 150),
                              child: Stack(
                                children: [
                                  Positioned.fill(
                                    child:
                                        _TimelineBlock(
                                              item: it,
                                              photos: itemPhotos[it.id] ?? const [],
                                              color: color,
                                              money: (v) => f.money(v),
                                              past: (isToday && _endMin(it) <= nowMin) || dateOnly(widget.day).isBefore(dateOnly(now)),
                                              current: isToday && it.startMinutes <= nowMin && nowMin < _endMin(it),
                                              onTap: () {
                                                if (!widget.canEdit) return;
                                                editEventItem(context, ref, event: e, day: widget.day, occurrence: widget.occurrence, item: it);
                                              },
                                              onToggle: () {
                                                if (!widget.canEdit) return;
                                                Haptic.selectionClick();
                                                store.put(E.eventItems, {...it.m, 'isDone': !it.isDone});
                                              },
                                              onExpense: it.cost == null
                                                  ? null
                                                  : () => context.push(
                                                      '/tx/edit',
                                                      extra: {'type': 1, 'amount': it.cost!.round(), 'note': '${e.title} · ${it.title}', 'eventId': e.id},
                                                    ),
                                            )
                                            .fx()
                                            .fadeIn(delay: (50 * i).ms, duration: 350.ms)
                                            .slideX(begin: 0.08, end: 0, delay: (50 * i).ms, curve: Curves.easeOutCubic),
                                  ),
                                  if (cutTop) Positioned(top: 2, right: 4, child: cutMark(Icons.arrow_upward_rounded)),
                                  if (cutBottom) Positioned(bottom: 16, right: 4, child: cutMark(Icons.arrow_downward_rounded)),
                                  // Thanh kéo đổi thời lượng
                                  if (widget.canEdit)
                                    Positioned(
                                      left: 0,
                                      right: 0,
                                      bottom: 0,
                                      height: 16,
                                      child: GestureDetector(
                                        behavior: HitTestBehavior.opaque,
                                        onVerticalDragStart: (d) {
                                          Haptic.selectionClick();
                                          _beginDrag(it.id, d.globalPosition.dy, resizing: true);
                                        },
                                        onVerticalDragUpdate: (d) => _moveDrag(d.globalPosition),
                                        onVerticalDragEnd: (_) => _finishDrag(store, it),
                                        onVerticalDragCancel: () => setState(_cancelGestures),
                                        child: MouseRegion(
                                          cursor: SystemMouseCursors.resizeUpDown,
                                          child: Center(
                                            child: Container(
                                              width: 28,
                                              height: 4,
                                              decoration: BoxDecoration(color: color.withValues(alpha: 0.6), borderRadius: BorderRadius.circular(2)),
                                            ),
                                          ),
                                        ),
                                      ),
                                    ),
                                  if (dragging) Positioned(right: 30, top: 4, child: _timePill(s0, e0, color)),
                                ],
                              ),
                            ),
                          ),
                        );
                      })(),
                    // Vạch "Bây giờ"
                    if (isToday && nowMin >= startH * 60 && nowMin <= endH * 60)
                      AnimatedPositioned(
                        duration: const Duration(milliseconds: 600),
                        curve: Curves.easeOutCubic,
                        top: y(nowMin) - 10,
                        left: 0,
                        right: 0,
                        child: IgnorePointer(
                          child: Row(
                            children: [
                              Container(
                                width: labelW,
                                padding: const EdgeInsets.symmetric(vertical: 3),
                                decoration: BoxDecoration(color: AppColors.expense, borderRadius: BorderRadius.circular(8)),
                                alignment: Alignment.center,
                                child: Text(
                                  Fmt.time(now),
                                  style: const TextStyle(color: Colors.white, fontSize: 11, fontWeight: FontWeight.w800),
                                ),
                              ),
                              Container(
                                    width: 10,
                                    height: 10,
                                    decoration: const BoxDecoration(color: AppColors.expense, shape: BoxShape.circle),
                                  )
                                  .animate(onPlay: (c) => Motion.reduced ? null : c.repeat(reverse: true))
                                  .scaleXY(begin: 0.8, end: 1.4, duration: 700.ms)
                                  .isolated(),
                              Expanded(child: Container(height: 2, color: AppColors.expense)),
                            ],
                          ),
                        ),
                      ),
                  ],
                ),
              );
            },
          ),
        ),
        AnimatedSize(
          duration: const Duration(milliseconds: 250),
          curve: Curves.easeOutCubic,
          alignment: Alignment.topCenter,
          child: (widget.scopedToEvent ? !_scopedFull24h : !cfg.fullDay) && !_expandAfter && endH < 24
              ? Padding(
                  padding: const EdgeInsets.only(top: 8),
                  child: _OutsideBar(
                    key: const ValueKey('after'),
                    before: false,
                    hour: endH,
                    count: outAfter,
                    unit: 'hoạt động',
                    onTap: () => setState(() => _expandAfter = true),
                  ),
                )
              : const SizedBox(width: double.infinity),
        ),
        const SizedBox(height: 10),
        if (items.isEmpty && widget.canEdit)
          Padding(
            padding: const EdgeInsets.only(bottom: 8),
            child: Row(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                Icon(Icons.touch_app_rounded, size: 16, color: scheme.onSurfaceVariant),
                const SizedBox(width: 6),
                Flexible(
                  child: Text('Chạm vào trục giờ để thêm · nhấn giữ rồi kéo để chọn khoảng', style: TextStyle(fontSize: 12, color: scheme.onSurfaceVariant)),
                ),
              ],
            ),
          ),
        if (widget.canEdit && !widget.scopedToEvent)
          FilledButton.tonalIcon(
            style: FilledButton.styleFrom(minimumSize: const Size.fromHeight(46)),
            onPressed: () => editEventItem(context, ref, event: e, day: widget.day, occurrence: widget.occurrence),
            icon: const Icon(Icons.add_rounded),
            label: const Text('Thêm hoạt động'),
          ),
      ],
    );
  }
}

class _TimelineBlock extends StatelessWidget {
  const _TimelineBlock({
    required this.item,
    required this.photos,
    required this.color,
    required this.money,
    required this.past,
    required this.current,
    required this.onTap,
    required this.onToggle,
    this.onExpense,
    this.carry = false,
  });
  final EventItemRec item;

  /// Phần tiếp diễn (hôm sau) của hoạt động qua đêm.
  final bool carry;
  final List<String> photos;
  final Color color;
  final String Function(num) money;
  final bool past;
  final bool current;
  final VoidCallback onTap;
  final VoidCallback onToggle;
  final VoidCallback? onExpense;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final done = item.isDone;
    final dim = (past || done) && !current;
    final minutes = item.endAbsMinutes - item.startMinutes;
    return Pressable(
      scale: 0.97,
      onTap: onTap,
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 300),
        decoration: BoxDecoration(
          gradient: LinearGradient(
            begin: Alignment.topLeft,
            end: Alignment.bottomRight,
            colors: current
                ? [color.withValues(alpha: 0.42), color.withValues(alpha: 0.22)]
                : dim
                ? [color.withValues(alpha: 0.10), color.withValues(alpha: 0.04)]
                : [color.withValues(alpha: 0.24), color.withValues(alpha: 0.10)],
          ),
          borderRadius: BorderRadius.circular(10),
          border: Border(left: BorderSide(color: dim ? color.withValues(alpha: 0.5) : color, width: 4)),
          boxShadow: current ? [BoxShadow(color: color.withValues(alpha: 0.45), blurRadius: 14)] : null,
        ),
        child: LayoutBuilder(
          builder: (context, box) {
            final compact = box.maxHeight < 48;
            final tall = box.maxHeight >= 110;
            // Đủ chỗ thì hiện dải ảnh; khối thấp chỉ hiện chồng ảnh nhỏ cạnh nút hoàn thành.
            final strip = photos.isNotEmpty && box.maxHeight >= 150;
            final time =
                '${carry ? '← ' : ''}${timeStr(item.start)}${item.end != null ? ' – ${timeStr(item.end!)}${item.endDayOffset > 0 && !carry ? ' (+1)' : ''}' : ''}';
            final titleStyle = TextStyle(
              fontWeight: FontWeight.w800,
              decoration: done ? TextDecoration.lineThrough : null,
              decorationColor: scheme.onSurfaceVariant,
              color: dim ? scheme.onSurface.withValues(alpha: 0.6) : null,
            );
            // Nội dung trên cùng được cắt gọn theo chiều cao khối (không bao giờ tràn)
            final head = Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Row(
                  children: [
                    Container(
                      width: 22,
                      height: 22,
                      decoration: BoxDecoration(
                        color: color.withValues(alpha: dim ? 0.15 : 0.28),
                        borderRadius: BorderRadius.circular(6),
                      ),
                      child: Icon(iconOf(item.icon ?? 'event'), size: 14, color: color),
                    ),
                    const SizedBox(width: 7),
                    Expanded(
                      child: Text(compact ? '${item.title} · $time' : item.title, maxLines: 1, overflow: TextOverflow.ellipsis, style: titleStyle),
                    ),
                    if (photos.isNotEmpty && !strip && !compact) ...[_PhotoStack(ids: photos, color: color), const SizedBox(width: 6)],
                    Pressable(
                      onTap: onToggle,
                      child: AnimatedSwitcher(
                        duration: const Duration(milliseconds: 250),
                        transitionBuilder: (c, a) => ScaleTransition(scale: a, child: c),
                        child: Icon(
                          done ? Icons.check_circle_rounded : Icons.radio_button_unchecked_rounded,
                          key: ValueKey(done),
                          size: 22,
                          color: done ? AppColors.income : scheme.outline,
                        ),
                      ),
                    ),
                  ],
                ),
                if (!compact) ...[
                  const SizedBox(height: 3),
                  Row(
                    children: [
                      Flexible(
                        child: Text(
                          time,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontSize: 12,
                            color: scheme.onSurfaceVariant,
                            fontWeight: FontWeight.w700,
                            fontFeatures: const [FontFeature.tabularFigures()],
                          ),
                        ),
                      ),
                      if (item.location != null) ...[
                        Text('  ·  ', style: TextStyle(fontSize: 12, color: scheme.onSurfaceVariant)),
                        Icon(Icons.place_rounded, size: 13, color: scheme.onSurfaceVariant),
                        const SizedBox(width: 2),
                        Flexible(
                          child: Text(
                            item.location!,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(fontSize: 12, color: scheme.onSurfaceVariant),
                          ),
                        ),
                      ],
                    ],
                  ),
                  if (item.cost != null) ...[
                    const SizedBox(height: 6),
                    Row(
                      children: [
                        Container(
                          padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
                          decoration: BoxDecoration(color: AppColors.expense.withValues(alpha: 0.14), borderRadius: BorderRadius.circular(6)),
                          child: Text(
                            money(item.cost!),
                            style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 12, color: AppColors.expense),
                          ),
                        ),
                        const Spacer(),
                        if (onExpense != null)
                          Pressable(
                            onTap: onExpense,
                            child: Container(
                              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                              decoration: BoxDecoration(
                                borderRadius: BorderRadius.circular(6),
                                border: Border.all(color: color.withValues(alpha: 0.6)),
                              ),
                              child: Row(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  Icon(Icons.add_card_rounded, size: 13, color: color),
                                  const SizedBox(width: 4),
                                  Text(
                                    'Ghi chi',
                                    style: TextStyle(fontSize: 11, color: color, fontWeight: FontWeight.w800),
                                  ),
                                ],
                              ),
                            ),
                          ),
                      ],
                    ),
                  ],
                  if (tall && item.note != null) ...[
                    const SizedBox(height: 6),
                    Text(
                      item.note!,
                      maxLines: 3,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(fontSize: 12, height: 1.35, color: scheme.onSurfaceVariant),
                    ),
                  ],
                  if (strip) ...[const SizedBox(height: 8), _PhotoStrip(ids: photos, size: box.maxHeight >= 260 ? 72 : 52, dim: dim)],
                ],
              ],
            );
            return Stack(
              children: [
                Positioned.fill(
                  child: Padding(
                    padding: const EdgeInsets.fromLTRB(9, 6, 6, 6),
                    child: ClipRect(
                      child: OverflowBox(alignment: Alignment.topLeft, maxHeight: double.infinity, child: head),
                    ),
                  ),
                ),
                // Khối dài: thời lượng / "Đang diễn ra" ở góc dưới
                if (tall)
                  Positioned(
                    left: 9,
                    bottom: 14,
                    child: current
                        ? Container(
                            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                            decoration: BoxDecoration(color: color, borderRadius: BorderRadius.circular(6)),
                            child: Text(
                              'Đang diễn ra',
                              style: TextStyle(color: onColor(color), fontSize: 11, fontWeight: FontWeight.w800),
                            ),
                          ).animate(onPlay: (c) => Motion.reduced ? null : c.repeat(reverse: true)).fade(begin: 0.6, end: 1, duration: 800.ms).isolated()
                        : Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Icon(Icons.timelapse_rounded, size: 13, color: color.withValues(alpha: dim ? 0.5 : 0.9)),
                              const SizedBox(width: 4),
                              Text(
                                durationText(minutes),
                                style: TextStyle(
                                  fontSize: 11,
                                  fontWeight: FontWeight.w700,
                                  color: color.withValues(alpha: dim ? 0.5 : 0.9),
                                ),
                              ),
                            ],
                          ),
                  )
                else if (current && !compact)
                  Positioned(
                    right: 8,
                    bottom: 10,
                    child: Container(
                      width: 8,
                      height: 8,
                      decoration: BoxDecoration(color: color, shape: BoxShape.circle),
                    ).animate(onPlay: (c) => Motion.reduced ? null : c.repeat(reverse: true)).scaleXY(begin: 0.7, end: 1.3, duration: 700.ms).isolated(),
                  ),
              ],
            );
          },
        ),
      ),
    );
  }
}

/// Dải ảnh vuông trong khối hoạt động; chạm để xem toàn màn hình. Quá chỗ thì ô cuối hiện "+N".
class _PhotoStrip extends StatelessWidget {
  const _PhotoStrip({required this.ids, required this.size, required this.dim});
  final List<String> ids;
  final double size;
  final bool dim;

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, box) {
        const gap = 6.0;
        final fit = ((box.maxWidth + gap) / (size + gap)).floor().clamp(1, 99);
        final shown = ids.length > fit ? fit : ids.length;
        final more = ids.length - shown;
        return Row(
          children: [
            for (var i = 0; i < shown; i++)
              Padding(
                padding: EdgeInsets.only(right: i == shown - 1 ? 0 : gap),
                child: Pressable(
                  scale: 0.94,
                  onTap: () => openGallery(context, ids, i),
                  child: SizedBox(
                    width: size,
                    height: size,
                    child: Stack(
                      fit: StackFit.expand,
                      children: [
                        Opacity(opacity: dim ? 0.7 : 1, child: FileImage2(ids[i], radius: 10)),
                        if (i == shown - 1 && more > 0)
                          Container(
                            decoration: BoxDecoration(color: Colors.black.withValues(alpha: 0.5), borderRadius: BorderRadius.circular(10)),
                            alignment: Alignment.center,
                            child: Text(
                              '+${more + 1}',
                              style: const TextStyle(color: Colors.white, fontWeight: FontWeight.w800, fontSize: 15),
                            ),
                          ),
                      ],
                    ),
                  ),
                ).fx().fadeIn(delay: (60 * i + 120).ms, duration: 300.ms).scaleXY(begin: 0.85, end: 1, delay: (60 * i + 120).ms, curve: Curves.easeOutCubic),
              ),
          ],
        );
      },
    );
  }
}

/// Chồng 2 ảnh nhỏ + số lượng, dùng cho khối hoạt động thấp.
class _PhotoStack extends StatelessWidget {
  const _PhotoStack({required this.ids, required this.color});
  final List<String> ids;
  final Color color;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final n = ids.length > 2 ? 2 : ids.length;
    return Pressable(
      onTap: () => openGallery(context, ids, 0),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          SizedBox(
            width: 22.0 + (n - 1) * 12,
            height: 22,
            child: Stack(
              children: [
                for (var i = 0; i < n; i++)
                  Positioned(
                    left: i * 12.0,
                    child: Container(
                      width: 22,
                      height: 22,
                      padding: const EdgeInsets.all(1.5),
                      decoration: BoxDecoration(color: scheme.surface, borderRadius: BorderRadius.circular(7)),
                      child: FileImage2(ids[i], radius: 6),
                    ),
                  ),
              ],
            ),
          ),
          if (ids.length > 2) ...[
            const SizedBox(width: 3),
            Text(
              '+${ids.length - 2}',
              style: TextStyle(fontSize: 11, fontWeight: FontWeight.w800, color: color),
            ),
          ],
        ],
      ),
    );
  }
}

// ============================================================================ Chi tiết lịch trình

/// Chi tiết lịch trình: hoạt động theo giờ từng ngày, album ảnh, người tham gia, chi phí, đăng bài.
enum _DetailTab { plan, photos, cost, members }

enum _PlanMode { list, timeline }

class EventDetailPage extends ConsumerStatefulWidget {
  const EventDetailPage({super.key, required this.id, this.occurrence, this.initialDay, this.focusItemId});
  final String id;
  final DateTime? occurrence;
  final DateTime? initialDay;
  final String? focusItemId;

  @override
  ConsumerState<EventDetailPage> createState() => _EventDetailPageState();
}

class _EventDetailPageState extends ConsumerState<EventDetailPage> {
  final ScrollController _scroll = ScrollController();
  final Map<String, GlobalKey> _itemKeys = {};
  List<Map<String, dynamic>>? participants;
  DateTime? selectedDay;
  _DetailTab _tab = _DetailTab.plan;
  _PlanMode _planMode = _PlanMode.list;
  String? _highlightedItemId;
  bool _focusHandled = false;

  @override
  void initState() {
    super.initState();
    selectedDay = widget.initialDay == null ? null : dateOnly(widget.initialDay!);
    _loadParticipants();
    if (widget.focusItemId != null) {
      WidgetsBinding.instance.addPostFrameCallback((_) => _handleFocusItem());
    }
  }

  @override
  void dispose() {
    _scroll.dispose();
    super.dispose();
  }

  void _handleFocusItem() {
    if (!mounted || _focusHandled || widget.focusItemId == null) return;
    _focusHandled = true;
    final store = ref.read(storeProvider);
    final rec = store.get(E.events, widget.id);
    if (rec == null) return;
    final itemRec = store.get(E.eventItems, widget.focusItemId!);
    if (itemRec == null || itemRec['eventId'] != widget.id) {
      showToast(context, 'Hoạt động không còn tồn tại');
      return;
    }
    final item = EventItemRec(itemRec);
    final od = item.occurrenceDate != null ? DateTime.tryParse(item.occurrenceDate!) : null;
    setState(() {
      _tab = _DetailTab.plan;
      _planMode = _PlanMode.list;
      if (od != null) selectedDay = dateOnly(od);
      _highlightedItemId = item.id;
    });
    WidgetsBinding.instance.addPostFrameCallback((_) {
      final ctx = _itemKeys[item.id]?.currentContext;
      if (ctx != null && mounted) {
        Scrollable.ensureVisible(ctx, alignment: 0.25, duration: Motion.reduced ? Duration.zero : const Duration(milliseconds: 300));
      }
    });
  }

  Future<void> _loadParticipants() async {
    if (!ref.read(sessionProvider).isLoggedIn || ref.read(storeProvider).isDirty(E.events, widget.id)) return;
    try {
      final r = await ref.read(apiProvider).get<List<dynamic>>('/events/${widget.id}/participants');
      if (mounted) setState(() => participants = r.cast<Map<String, dynamic>>());
    } catch (_) {}
  }

  Future<void> _invite() async {
    final api = ref.read(apiProvider);
    try {
      await ref.read(syncProvider).sync(); // lịch trình phải có trên server trước khi mời
      final friends = await ref.read(friendsProvider).ensureFriends();
      if (!mounted) return;
      if (friends.isEmpty) return showToast(context, 'Bạn chưa có bạn bè nào');
      final selected = <String>{};
      final ok = await showDialog<bool>(
        context: context,
        builder: (c) => StatefulBuilder(
          builder: (c, set) => AlertDialog(
            title: const Text('Mời bạn bè'),
            content: SizedBox(
              width: 320,
              child: ListView(
                shrinkWrap: true,
                children: [
                  for (final f in friends)
                    CheckboxListTile(
                      value: selected.contains(f['id']),
                      onChanged: (v) => set(() => v == true ? selected.add(f['id'] as String) : selected.remove(f['id'])),
                      title: Text(f['displayName'] as String),
                      subtitle: Text('@${f['username']}'),
                    ),
                ],
              ),
            ),
            actions: [
              TextButton(onPressed: () => Navigator.pop(c, false), child: const Text('Huỷ')),
              FilledButton(onPressed: () => Navigator.pop(c, true), child: const Text('Mời')),
            ],
          ),
        ),
      );
      if (ok != true || selected.isEmpty) return;
      await api.post('/events/${widget.id}/participants', {'userIds': selected.toList(), 'role': 2});
      await _loadParticipants();
      if (mounted) showToast(context, 'Đã gửi lời mời');
    } on ApiException catch (e) {
      if (mounted) showToast(context, e.message, error: true);
    }
  }

  bool _canEditItems(LocalStore store, EventRec e, {required bool isLoggedIn, required String? userId}) {
    if (!isLoggedIn || e.userId.isEmpty || e.userId == userId) return true;
    final uid = userId;
    if (participants != null) {
      for (final p in participants!) {
        final pu = p['user'] as Map?;
        final pid = (p['userId'] ?? pu?['id']) as String?;
        if (pid == uid) {
          final role = (p['role'] as num?)?.toInt() ?? 3;
          final status = (p['status'] as num?)?.toInt() ?? 0;
          return status == 2 && (role == 1 || role == 2);
        }
      }
    }
    for (final p in store.all(E.eventParticipants)) {
      if (p['eventId'] == e.id && p['userId'] == uid) {
        final role = (p['role'] as num?)?.toInt() ?? 3;
        final status = (p['status'] as num?)?.toInt() ?? 2;
        return status == 2 && (role == 1 || role == 2);
      }
    }
    return false;
  }

  Future<void> _deleteItem(LocalStore store, EventItemRec it) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (d) => AlertDialog(
        title: const Text('Xoá hoạt động?'),
        content: Text('Xoá "${it.title}" khỏi lịch trình?'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(d, false), child: const Text('Huỷ')),
          FilledButton(
            style: FilledButton.styleFrom(backgroundColor: AppColors.expense),
            onPressed: () => Navigator.pop(d, true),
            child: const Text('Xoá'),
          ),
        ],
      ),
    );
    if (ok != true) return;
    for (final p in store.all(E.eventPhotos).map(EventPhoto.new).where((p) => p.eventItemId == it.id).toList()) {
      store.remove(E.eventPhotos, p.id);
    }
    store.remove(E.eventItems, it.id);
    Haptic.lightImpact();
  }

  @override
  Widget build(BuildContext context) {
    final store = ref.watchTables(scheduleTables);
    final session = ref.watch(sessionProvider);
    final f = ref.watch(financeProvider);
    final rec = store.get(E.events, widget.id);
    if (rec == null) {
      return Scaffold(
        appBar: AppBar(title: const Text('Chi tiết lịch trình')),
        body: const Center(child: Text('Lịch trình không còn tồn tại')),
      );
    }
    final e = EventRec(rec);
    final occ = widget.occurrence ?? e.startAt;
    final days = eventDays(e, occ);
    // Mặc định chọn ngày đầu tiên của lần diễn ra (không tự nhảy sang ngày hôm nay trừ khi user chọn).
    final day = selectedDay != null && days.any((d) => isSameDay(d, selectedDay)) ? selectedDay! : days.first;
    final today = dateOnly(DateTime.now());
    final hasTodayInDays = days.any((d) => isSameDay(d, today));
    final isOwner = !session.isLoggedIn || e.userId.isEmpty || e.userId == session.userId;
    final canEditItems = _canEditItems(store, e, isLoggedIn: session.isLoggedIn, userId: session.userId);
    final occDate = e.rrule == null ? null : Fmt.isoDate(occ);
    final photos = store
        .all(E.eventPhotos)
        .map(EventPhoto.new)
        .where((p) => p.eventId == e.id && (occDate == null || p.m['occurrenceDate'] == null || p.m['occurrenceDate'] == occDate))
        .toList();
    final itemPhotoCounts = <String, int>{};
    for (final p in photos) {
      final iid = p.eventItemId;
      if (iid != null) itemPhotoCounts[iid] = (itemPhotoCounts[iid] ?? 0) + 1;
    }
    final spent = f.transactions.where((t) => t.eventId == e.id).toList();
    final spentTotal = f.totals(spent).expense;
    final color = hexColor(e.color, Theme.of(context).colorScheme.primary);
    final scheme = Theme.of(context).colorScheme;
    final cat = f.category(e.categoryId);
    final idx = ScheduleIndex.of(store);
    final dayItems = idx.itemsOn(e.id, day);
    final carryItems = idx.carryOn(e.id, day);
    final allItems = [for (final d in days) ...idx.itemsOn(e.id, d)];
    final doneCount = allItems.where((i) => i.isDone).length;
    final planned = e.estimatedCost ?? allItems.fold<double>(0, (s, i) => s + (i.cost ?? 0));
    final occEnd = e.endAt == null ? null : occ.add(e.endAt!.difference(e.startAt));
    final subtitle = days.length > 1
        ? '${Fmt.dateShort(days.first)} – ${Fmt.dateShort(days.last)} · ${days.length} ngày'
        : e.isAllDay
        ? 'Cả ngày · ${Fmt.date(occ)}'
        : '${Fmt.time(occ)}${occEnd != null ? ' – ${Fmt.time(occEnd)}' : ''} · ${Fmt.date(occ)}';

    final availableTabs = <(_DetailTab, String, IconData)>[
      (_DetailTab.plan, allItems.isEmpty ? 'Kế hoạch' : 'Kế hoạch (${allItems.length})', Icons.checklist_rounded),
      (_DetailTab.photos, photos.isEmpty ? 'Ảnh' : 'Ảnh (${photos.length})', Icons.photo_library_rounded),
      (_DetailTab.cost, 'Chi phí', Icons.payments_rounded),
      if (session.isLoggedIn) (_DetailTab.members, 'Thành viên', Icons.group_rounded),
    ];
    final activeTab = availableTabs.any((t) => t.$1 == _tab) ? _tab : _DetailTab.plan;

    return Scaffold(
      body: CustomScrollView(
        key: PageStorageKey('event-detail:${widget.id}'),
        controller: _scroll,
        slivers: [
          SliverAppBar(
            pinned: true,
            title: Text(
              e.title,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(fontWeight: FontWeight.w800),
            ),
            actions: [
              if (isOwner)
                IconButton(
                  tooltip: 'Sửa lịch trình',
                  onPressed: () => context.push('/schedule/edit', extra: {'id': e.id}),
                  icon: const Icon(Icons.edit_outlined),
                ),
              if (isOwner || session.isLoggedIn)
                PopupMenuButton<String>(
                  tooltip: 'Tuỳ chọn',
                  onSelected: (v) async {
                    if (v == 'edit') {
                      context.push('/schedule/edit', extra: {'id': e.id});
                    } else if (v == 'share') {
                      context.push('/feed/compose', extra: {'eventId': e.id});
                    } else if (v == 'invite') {
                      await _invite();
                    } else if (v == 'delete') {
                      if (await confirm(context, 'Xoá lịch trình?', danger: true, ok: 'Xoá')) {
                        store.remove(E.events, e.id);
                        if (context.mounted) context.pop();
                      }
                    }
                  },
                  itemBuilder: (_) => [
                    if (isOwner)
                      const PopupMenuItem(
                        value: 'edit',
                        child: ListTile(dense: true, contentPadding: EdgeInsets.zero, leading: Icon(Icons.edit_rounded), title: Text('Sửa lịch trình')),
                      ),
                    if (session.isLoggedIn && isOwner)
                      const PopupMenuItem(
                        value: 'invite',
                        child: ListTile(dense: true, contentPadding: EdgeInsets.zero, leading: Icon(Icons.person_add_rounded), title: Text('Mời bạn bè')),
                      ),
                    if (session.isLoggedIn)
                      const PopupMenuItem(
                        value: 'share',
                        child: ListTile(dense: true, contentPadding: EdgeInsets.zero, leading: Icon(Icons.share_rounded), title: Text('Đăng bài')),
                      ),
                    if (isOwner)
                      PopupMenuItem(
                        value: 'delete',
                        child: ListTile(
                          dense: true,
                          contentPadding: EdgeInsets.zero,
                          leading: const Icon(Icons.delete_outline_rounded, color: AppColors.expense),
                          title: const Text('Xoá lịch trình', style: TextStyle(color: AppColors.expense)),
                        ),
                      ),
                  ],
                ),
            ],
          ),
          SliverPadding(
            padding: const EdgeInsets.fromLTRB(16, 8, 16, 36),
            sliver: SliverList.list(
              children: [
                if (e.isImportant) ...[ImportantCountdownBlock(event: e, color: color, occurrence: widget.occurrence), const SizedBox(height: 12)],

                // Header lịch trình cha: đồng bộ surface + accent, tiêu đề bọc dòng đầy đủ, tiến độ gọn nhẹ
                AppCard(
                  padding: EdgeInsets.zero,
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      if (e.coverFileId != null)
                        ClipRRect(
                          borderRadius: const BorderRadius.vertical(top: Radius.circular(18)),
                          child: SizedBox(
                            height: 156,
                            width: double.infinity,
                            child: Hero(tag: 'photo-${e.coverFileId}', child: FileImage2(e.coverFileId!, radius: 0)),
                          ),
                        )
                      else
                        Container(
                          height: 6,
                          decoration: BoxDecoration(
                            color: color,
                            borderRadius: const BorderRadius.vertical(top: Radius.circular(18)),
                          ),
                        ),
                      Padding(
                        padding: const EdgeInsets.fromLTRB(16, 14, 16, 14),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Wrap(
                              spacing: 6,
                              runSpacing: 6,
                              children: [
                                _MetaPill(icon: iconOf(cat?.icon ?? 'event'), label: cat?.name ?? 'Lịch trình', color: color),
                                if (e.rrule != null) _MetaPill(icon: Icons.repeat_rounded, label: Recurrence.describe(e.rrule), color: scheme.secondary),
                                if (idx.isShared(e.id)) _MetaPill(icon: Icons.group_rounded, label: 'Chia sẻ', color: scheme.tertiary),
                                if (!canEditItems) _MetaPill(icon: Icons.visibility_rounded, label: 'Chỉ xem', color: scheme.onSurfaceVariant),
                              ],
                            ),
                            const SizedBox(height: 10),
                            Text(
                              e.title,
                              softWrap: true,
                              style: const TextStyle(fontSize: 22, height: 1.25, fontWeight: FontWeight.w900),
                            ),
                            const SizedBox(height: 8),
                            Row(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Icon(Icons.schedule_rounded, size: 17, color: color),
                                const SizedBox(width: 8),
                                Expanded(
                                  child: Text(
                                    subtitle,
                                    style: TextStyle(fontSize: 14, fontWeight: FontWeight.w700, color: scheme.onSurface),
                                  ),
                                ),
                              ],
                            ),
                            if (e.location != null) ...[
                              const SizedBox(height: 6),
                              Row(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Icon(Icons.place_rounded, size: 17, color: scheme.onSurfaceVariant),
                                  const SizedBox(width: 8),
                                  Expanded(
                                    child: Text(e.location!, style: TextStyle(fontSize: 13.5, color: scheme.onSurfaceVariant)),
                                  ),
                                ],
                              ),
                            ],
                            if (!e.isImportant && e.remindBefore != null) ...[
                              const SizedBox(height: 6),
                              Row(
                                children: [
                                  Icon(Icons.notifications_active_outlined, size: 16, color: scheme.onSurfaceVariant),
                                  const SizedBox(width: 8),
                                  Expanded(
                                    child: Text(
                                      'Nhắc trước ${TimeConfig.remindLabel(e.remindBefore)}',
                                      style: TextStyle(fontSize: 13, color: scheme.onSurfaceVariant),
                                    ),
                                  ),
                                ],
                              ),
                            ],
                            if (e.note != null)
                              Container(
                                margin: const EdgeInsets.only(top: 10),
                                padding: const EdgeInsets.fromLTRB(12, 8, 12, 8),
                                decoration: BoxDecoration(
                                  color: color.withValues(alpha: 0.08),
                                  borderRadius: BorderRadius.circular(10),
                                  border: Border(left: BorderSide(color: color, width: 3)),
                                ),
                                child: Text(e.note!, style: TextStyle(color: scheme.onSurface.withValues(alpha: 0.88), height: 1.4)),
                              ),
                            if (allItems.isNotEmpty || planned > 0 || spentTotal > 0) ...[
                              const SizedBox(height: 12),
                              Wrap(
                                spacing: 10,
                                runSpacing: 8,
                                crossAxisAlignment: WrapCrossAlignment.center,
                                children: [
                                  if (allItems.isNotEmpty)
                                    _CompactStatBadge(
                                      icon: Icons.task_alt_rounded,
                                      label: '$doneCount/${allItems.length} hoạt động',
                                      color: color,
                                      onTap: () => setState(() => _tab = _DetailTab.plan),
                                    ),
                                  if (planned > 0)
                                    _CompactStatBadge(
                                      icon: Icons.account_balance_wallet_outlined,
                                      label: 'Dự kiến ${Fmt.compact(planned)}',
                                      color: AppColors.transfer,
                                      onTap: () => setState(() => _tab = _DetailTab.cost),
                                    ),
                                  if (spentTotal > 0)
                                    _CompactStatBadge(
                                      icon: Icons.receipt_long_outlined,
                                      label: 'Đã chi ${Fmt.compact(spentTotal)}',
                                      color: AppColors.expense,
                                      onTap: () => setState(() => _tab = _DetailTab.cost),
                                    ),
                                ],
                              ),
                              if (allItems.isNotEmpty) ...[
                                const SizedBox(height: 8),
                                ClipRRect(
                                  borderRadius: BorderRadius.circular(4),
                                  child: LinearProgressIndicator(
                                    value: doneCount / allItems.length,
                                    minHeight: 5,
                                    color: color,
                                    backgroundColor: color.withValues(alpha: 0.14),
                                  ),
                                ),
                              ],
                            ],
                          ],
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 12),

                // Thanh tab theo ID ổn định, cuộn ngang mượt, không dùng FittedBox bóp chữ
                SingleChildScrollView(
                  scrollDirection: Axis.horizontal,
                  child: Row(
                    children: [
                      for (final (tabId, label, icon) in availableTabs)
                        Padding(
                          padding: const EdgeInsets.only(right: 8),
                          child: ChoiceChip(
                            selected: activeTab == tabId,
                            showCheckmark: false,
                            avatar: Icon(icon, size: 17, color: activeTab == tabId ? onColor(color) : scheme.onSurfaceVariant),
                            label: Text(
                              label,
                              style: TextStyle(
                                fontWeight: FontWeight.w700,
                                color: activeTab == tabId ? onColor(color) : scheme.onSurface,
                              ),
                            ),
                            selectedColor: color,
                            backgroundColor: scheme.surfaceContainerHigh,
                            side: BorderSide.none,
                            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
                            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
                            onSelected: (_) {
                              if (_tab != tabId) Haptic.selectionClick();
                              setState(() => _tab = tabId);
                            },
                          ),
                        ),
                    ],
                  ),
                ),
                const SizedBox(height: 12),

                KeyedSubtree(
                  key: ValueKey('${activeTab.name}-${Fmt.isoDate(day)}-${_planMode.name}'),
                  child: switch (activeTab) {
                    _DetailTab.plan => Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        if (days.length > 1)
                          Padding(
                            padding: const EdgeInsets.only(bottom: 12),
                            child: SingleChildScrollView(
                              scrollDirection: Axis.horizontal,
                              child: Row(
                                children: [
                                  for (final (i, d) in days.indexed)
                                    Padding(
                                      padding: const EdgeInsets.only(right: 8),
                                      child: (() {
                                        final sel = isSameDay(d, day);
                                        final isTodayDay = isSameDay(d, today);
                                        final n = idx.itemsOn(e.id, d).length;
                                        return Pressable(
                                          onTap: () {
                                            Haptic.selectionClick();
                                            setState(() => selectedDay = d);
                                          },
                                          child: AnimatedContainer(
                                            duration: const Duration(milliseconds: 220),
                                            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                                            decoration: BoxDecoration(
                                              color: sel ? color : scheme.surfaceContainerHigh,
                                              borderRadius: BorderRadius.circular(14),
                                              border: isTodayDay && !sel ? Border.all(color: color, width: 1.5) : null,
                                            ),
                                            child: Column(
                                              mainAxisSize: MainAxisSize.min,
                                              children: [
                                                Text(
                                                  'Ngày ${i + 1} · ${Fmt.dateShort(d)}',
                                                  style: TextStyle(
                                                    fontSize: 12.5,
                                                    fontWeight: FontWeight.w800,
                                                    color: sel ? onColor(color) : scheme.onSurface,
                                                  ),
                                                ),
                                                const SizedBox(height: 2),
                                                Text(
                                                  n == 0 ? _dow(d) : '${_dow(d)} · $n mục',
                                                  style: TextStyle(
                                                    fontSize: 11,
                                                    fontWeight: FontWeight.w600,
                                                    color: sel ? onColor(color).withValues(alpha: 0.85) : scheme.onSurfaceVariant,
                                                  ),
                                                ),
                                              ],
                                            ),
                                          ),
                                        );
                                      })(),
                                    ),
                                  if (hasTodayInDays && !isSameDay(day, today))
                                    ActionChip(
                                      avatar: Icon(Icons.today_rounded, size: 16, color: color),
                                      label: const Text('Hôm nay'),
                                      onPressed: () => setState(() => selectedDay = today),
                                    ),
                                ],
                              ),
                            ),
                          ),

                        // Thanh chế độ Danh sách / Theo giờ + CTA Thêm hoạt động ngay đầu vùng kế hoạch
                        Wrap(
                          spacing: 8,
                          runSpacing: 8,
                          alignment: WrapAlignment.spaceBetween,
                          crossAxisAlignment: WrapCrossAlignment.center,
                          children: [
                            SegmentedButton<_PlanMode>(
                              showSelectedIcon: false,
                              style: SegmentedButton.styleFrom(
                                visualDensity: VisualDensity.compact,
                                selectedBackgroundColor: color.withValues(alpha: 0.18),
                                selectedForegroundColor: color,
                              ),
                              segments: const [
                                ButtonSegment(value: _PlanMode.list, icon: Icon(Icons.format_list_bulleted_rounded, size: 16), label: Text('Danh sách')),
                                ButtonSegment(value: _PlanMode.timeline, icon: Icon(Icons.view_timeline_rounded, size: 16), label: Text('Theo giờ')),
                              ],
                              selected: {_planMode},
                              onSelectionChanged: (s) {
                                Haptic.selectionClick();
                                setState(() => _planMode = s.first);
                              },
                            ),
                            if (canEditItems)
                              FilledButton.icon(
                                style: FilledButton.styleFrom(
                                  backgroundColor: color,
                                  foregroundColor: onColor(color),
                                  padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
                                ),
                                onPressed: () => editEventItem(context, ref, event: e, day: day, occurrence: occ),
                                icon: const Icon(Icons.add_rounded, size: 18),
                                label: const Text('Thêm hoạt động'),
                              ),
                          ],
                        ),
                        const SizedBox(height: 12),

                        if (_planMode == _PlanMode.list) ...[
                          if (dayItems.isEmpty && carryItems.isEmpty)
                            AppCard(
                              padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 26),
                              child: Column(
                                children: [
                                  Icon(Icons.event_note_rounded, size: 40, color: color.withValues(alpha: 0.65)),
                                  const SizedBox(height: 10),
                                  const Text('Chưa có hoạt động', style: TextStyle(fontSize: 16, fontWeight: FontWeight.w800)),
                                  const SizedBox(height: 4),
                                  Text(
                                    canEditItems
                                        ? 'Thêm hoạt động đầu tiên để lên kế hoạch chi tiết cho lịch trình này'
                                        : 'Lịch trình này chưa có hoạt động nào',
                                    textAlign: TextAlign.center,
                                    style: TextStyle(fontSize: 13, color: scheme.onSurfaceVariant),
                                  ),
                                  if (canEditItems) ...[
                                    const SizedBox(height: 14),
                                    FilledButton.tonalIcon(
                                      onPressed: () => editEventItem(context, ref, event: e, day: day, occurrence: occ),
                                      icon: const Icon(Icons.add_rounded),
                                      label: const Text('Thêm hoạt động đầu tiên'),
                                    ),
                                  ],
                                ],
                              ),
                            )
                          else ...[
                            for (final (it, fromDay, endInDay) in carryItems)
                              Padding(
                                padding: const EdgeInsets.only(bottom: 8),
                                child: _CarryOverActivityCard(
                                  item: it,
                                  fromDay: fromDay,
                                  endInDayMinutes: endInDay,
                                  color: color,
                                  canEdit: canEditItems,
                                  onTap: canEditItems ? () => editEventItem(context, ref, event: e, day: fromDay, occurrence: occ, item: it) : null,
                                ),
                              ),
                            for (final it in dayItems)
                              Padding(
                                padding: const EdgeInsets.only(bottom: 8),
                                child: _ActivityListCard(
                                  key: _itemKeys.putIfAbsent(it.id, GlobalKey.new),
                                  item: it,
                                  color: color,
                                  highlighted: _highlightedItemId == it.id,
                                  photoCount: itemPhotoCounts[it.id] ?? 0,
                                  money: (v) => f.money(v),
                                  canEdit: canEditItems,
                                  onTap: canEditItems ? () => editEventItem(context, ref, event: e, day: day, occurrence: occ, item: it) : null,
                                  onToggle: canEditItems
                                      ? () {
                                          Haptic.selectionClick();
                                          store.put(E.eventItems, {...it.m, 'isDone': !it.isDone});
                                        }
                                      : null,
                                  onDelete: canEditItems ? () => _deleteItem(store, it) : null,
                                ),
                              ),
                          ],
                        ] else
                          DayTimeline(
                            event: e,
                            day: day,
                            occurrence: occ,
                            autoScroll: false,
                            scopedToEvent: true,
                            canEdit: canEditItems,
                          ),
                      ],
                    ),
                    _DetailTab.photos => PhotoGrid(
                      fileIds: photos.map((p) => p.fileId).toList(),
                      size: (MediaQuery.of(context).size.width - 48) / 3,
                      onAdd: canEditItems
                          ? () async {
                              final ids = await pickPhotos(context, ref);
                              for (final id in ids) {
                                store.put(E.eventPhotos, {
                                  'eventId': e.id,
                                  'fileId': id,
                                  'occurrenceDate': occDate,
                                  'addedByUserId': session.userId ?? '00000000-0000-0000-0000-000000000000',
                                  'sortOrder': 0,
                                });
                              }
                            }
                          : null,
                      onRemove: canEditItems
                          ? (fid) {
                              final p = photos.firstWhere((x) => x.fileId == fid);
                              store.remove(E.eventPhotos, p.id);
                            }
                          : null,
                    ),
                    _DetailTab.cost => Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        AppCard(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.stretch,
                            children: [
                              if (days.length > 1 || e.rrule != null)
                                Padding(
                                  padding: const EdgeInsets.only(bottom: 8),
                                  child: Text(
                                    'Tổng chi phí ghi nhận cho toàn bộ lịch trình này',
                                    style: TextStyle(fontSize: 12, fontWeight: FontWeight.w600, color: scheme.onSurfaceVariant),
                                  ),
                                ),
                              Row(
                                children: [
                                  Column(
                                    crossAxisAlignment: CrossAxisAlignment.start,
                                    children: [
                                      Text('Đã chi', style: TextStyle(fontSize: 12, color: scheme.onSurfaceVariant)),
                                      AnimatedAmount(
                                        value: spentTotal,
                                        format: (v) => f.money(v),
                                        style: const TextStyle(fontWeight: FontWeight.w900, fontSize: 22, color: AppColors.expense),
                                      ),
                                    ],
                                  ),
                                  const Spacer(),
                                  if (planned > 0)
                                    Column(
                                      crossAxisAlignment: CrossAxisAlignment.end,
                                      children: [
                                        Text('Dự kiến', style: TextStyle(fontSize: 12, color: scheme.onSurfaceVariant)),
                                        Text(f.money(planned), style: const TextStyle(fontWeight: FontWeight.w700)),
                                      ],
                                    ),
                                ],
                              ),
                              if (planned > 0) ...[
                                const SizedBox(height: 10),
                                ClipRRect(
                                  borderRadius: BorderRadius.circular(6),
                                  child: TweenAnimationBuilder<double>(
                                    tween: Tween(begin: 0, end: (spentTotal / planned).clamp(0, 1)),
                                    duration: const Duration(milliseconds: 700),
                                    curve: Curves.easeOutCubic,
                                    builder: (_, v, __) => LinearProgressIndicator(
                                      value: v,
                                      minHeight: 8,
                                      color: spentTotal > planned ? AppColors.expense : color,
                                      backgroundColor: color.withValues(alpha: 0.15),
                                    ),
                                  ),
                                ),
                                const SizedBox(height: 4),
                                Text(
                                  spentTotal > planned ? 'Vượt ${f.money(spentTotal - planned)}' : 'Còn ${f.money(planned - spentTotal)}',
                                  textAlign: TextAlign.right,
                                  style: TextStyle(
                                    fontSize: 12,
                                    fontWeight: FontWeight.w600,
                                    color: spentTotal > planned ? AppColors.expense : scheme.onSurfaceVariant,
                                  ),
                                ),
                              ],
                              if (spent.isEmpty)
                                Padding(
                                  padding: const EdgeInsets.only(top: 16, bottom: 4),
                                  child: Text(
                                    'Chưa ghi khoản chi nào cho lịch trình này',
                                    textAlign: TextAlign.center,
                                    style: TextStyle(color: scheme.onSurfaceVariant),
                                  ),
                                )
                              else ...[
                                const SizedBox(height: 8),
                                for (final t in spent)
                                  Padding(
                                    padding: const EdgeInsets.symmetric(vertical: 6),
                                    child: Row(
                                      children: [
                                        CircleIcon(
                                          icon: f.category(t.categoryId)?.icon,
                                          color: hexColor(f.category(t.categoryId)?.color, AppColors.expense),
                                          size: 36,
                                        ),
                                        const SizedBox(width: 10),
                                        Expanded(
                                          child: Column(
                                            crossAxisAlignment: CrossAxisAlignment.start,
                                            children: [
                                              Text(
                                                t.note ?? f.category(t.categoryId)?.name ?? 'Khoản chi',
                                                maxLines: 1,
                                                overflow: TextOverflow.ellipsis,
                                                style: const TextStyle(fontWeight: FontWeight.w600),
                                              ),
                                              Text(Fmt.dateTime(t.occurredAt), style: TextStyle(fontSize: 12, color: scheme.onSurfaceVariant)),
                                            ],
                                          ),
                                        ),
                                        Text(
                                          '-${f.money(t.amount, t.currencyCode)}',
                                          style: const TextStyle(fontWeight: FontWeight.w700, color: AppColors.expense),
                                        ),
                                      ],
                                    ),
                                  ),
                              ],
                            ],
                          ),
                        ),
                        if (canEditItems) ...[
                          const SizedBox(height: 10),
                          FilledButton.tonalIcon(
                            onPressed: () => context.push('/tx/edit', extra: {'type': 1, 'eventId': e.id, 'note': e.title}),
                            icon: const Icon(Icons.add_rounded),
                            label: const Text('Ghi chi phí'),
                          ),
                        ],
                      ],
                    ),
                    _DetailTab.members => Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        if (participants == null)
                          Text('Đồng bộ lịch trình để xem / mời người tham gia', style: TextStyle(color: scheme.onSurfaceVariant))
                        else
                          AppCard(
                            padding: const EdgeInsets.symmetric(vertical: 4),
                            child: Column(
                              children: [
                                if (participants!.isEmpty)
                                  Padding(
                                    padding: const EdgeInsets.all(16),
                                    child: Text('Chưa có ai tham gia', style: TextStyle(color: scheme.onSurfaceVariant)),
                                  ),
                                for (final p in participants!)
                                  (() {
                                    final name = (p['user'] as Map)['displayName'] as String;
                                    final (label, c) = switch (p['status']) {
                                      2 => (p['role'] == 1 ? 'Chủ' : 'Tham gia', p['role'] == 1 ? color : AppColors.income),
                                      3 => ('Từ chối', AppColors.expense),
                                      _ => ('Đã mời', AppColors.warning),
                                    };
                                    return ListTile(
                                      leading: CircleAvatar(
                                        backgroundColor: color.withValues(alpha: 0.18),
                                        foregroundColor: color,
                                        child: Text(name.characters.first.toUpperCase(), style: const TextStyle(fontWeight: FontWeight.w800)),
                                      ),
                                      title: Text(name, style: const TextStyle(fontWeight: FontWeight.w600)),
                                      trailing: Container(
                                        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                                        decoration: BoxDecoration(color: c.withValues(alpha: 0.15), borderRadius: BorderRadius.circular(8)),
                                        child: Text(
                                          label,
                                          style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700, color: c),
                                        ),
                                      ),
                                    );
                                  })(),
                              ],
                            ),
                          ),
                        if (isOwner) ...[
                          const SizedBox(height: 10),
                          FilledButton.tonalIcon(onPressed: _invite, icon: const Icon(Icons.person_add_rounded), label: const Text('Mời bạn bè')),
                        ],
                      ],
                    ),
                  },
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _MetaPill extends StatelessWidget {
  const _MetaPill({required this.icon, required this.label, required this.color});
  final IconData icon;
  final String label;
  final Color color;

  @override
  Widget build(BuildContext context) => Container(
    padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 4),
    decoration: BoxDecoration(color: color.withValues(alpha: 0.13), borderRadius: BorderRadius.circular(10)),
    child: Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Icon(icon, size: 13, color: color),
        const SizedBox(width: 5),
        Flexible(
          child: Text(
            label,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.w700, color: color),
          ),
        ),
      ],
    ),
  );
}

class _CompactStatBadge extends StatelessWidget {
  const _CompactStatBadge({required this.icon, required this.label, required this.color, this.onTap});
  final IconData icon;
  final String label;
  final Color color;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) => Pressable(
    onTap: onTap,
    child: Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
      decoration: BoxDecoration(color: color.withValues(alpha: 0.12), borderRadius: BorderRadius.circular(10)),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, size: 14, color: color),
          const SizedBox(width: 5),
          Flexible(
            child: Text(
              label,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700, color: color),
            ),
          ),
        ],
      ),
    ),
  );
}

class _CarryOverActivityCard extends StatelessWidget {
  const _CarryOverActivityCard({
    required this.item,
    required this.fromDay,
    required this.endInDayMinutes,
    required this.color,
    required this.canEdit,
    this.onTap,
  });
  final EventItemRec item;
  final DateTime fromDay;
  final int endInDayMinutes;
  final Color color;
  final bool canEdit;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Pressable(
      onTap: onTap,
      child: AppCard(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
        color: color.withValues(alpha: 0.08),
        child: Row(
          children: [
            Icon(Icons.nightlight_round, size: 18, color: color),
            const SizedBox(width: 10),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    'Tiếp nối từ ${Fmt.dateShort(fromDay)} · đến ${ScheduleTime.hm(endInDayMinutes)}',
                    style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.w700, color: color),
                  ),
                  const SizedBox(height: 2),
                  Text(
                    item.title,
                    style: TextStyle(
                      fontWeight: FontWeight.w700,
                      decoration: item.isDone ? TextDecoration.lineThrough : null,
                      color: item.isDone ? scheme.onSurfaceVariant : scheme.onSurface,
                    ),
                  ),
                ],
              ),
            ),
            if (canEdit) Icon(Icons.chevron_right_rounded, size: 18, color: scheme.onSurfaceVariant),
          ],
        ),
      ),
    );
  }
}

class _ActivityListCard extends StatelessWidget {
  const _ActivityListCard({
    super.key,
    required this.item,
    required this.color,
    required this.highlighted,
    required this.photoCount,
    required this.money,
    required this.canEdit,
    this.onTap,
    this.onToggle,
    this.onDelete,
  });
  final EventItemRec item;
  final Color color;
  final bool highlighted;
  final int photoCount;
  final String Function(double) money;
  final bool canEdit;
  final VoidCallback? onTap;
  final VoidCallback? onToggle;
  final VoidCallback? onDelete;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final startText = timeStr(item.start);
    final endText = item.end == null ? null : timeStr(item.end!);
    return Pressable(
      onTap: onTap,
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 220),
        decoration: BoxDecoration(
          color: highlighted ? color.withValues(alpha: 0.14) : scheme.surfaceContainerLow,
          borderRadius: BorderRadius.circular(16),
          border: Border.all(
            color: highlighted ? color : scheme.outlineVariant.withValues(alpha: 0.45),
            width: highlighted ? 1.8 : 1,
          ),
        ),
        padding: const EdgeInsets.fromLTRB(8, 10, 8, 10),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            SizedBox(
              width: 40,
              height: 40,
              child: Checkbox(
                value: item.isDone,
                activeColor: color,
                onChanged: onToggle == null ? null : (_) => onToggle!(),
              ),
            ),
            SizedBox(
              width: 60,
              child: Padding(
                padding: const EdgeInsets.only(top: 6),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      startText,
                      style: TextStyle(
                        fontSize: 13.5,
                        fontWeight: FontWeight.w800,
                        color: item.isDone ? scheme.onSurfaceVariant : color,
                        fontFeatures: const [FontFeature.tabularFigures()],
                      ),
                    ),
                    if (endText != null)
                      Text(
                        endText,
                        style: TextStyle(
                          fontSize: 12,
                          color: scheme.onSurfaceVariant,
                          fontFeatures: const [FontFeature.tabularFigures()],
                        ),
                      ),
                    if (item.endDayOffset > 0)
                      Container(
                        margin: const EdgeInsets.only(top: 2),
                        padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 1),
                        decoration: BoxDecoration(color: color.withValues(alpha: 0.16), borderRadius: BorderRadius.circular(6)),
                        child: Text(
                          '+${item.endDayOffset} ngày',
                          style: TextStyle(fontSize: 10, fontWeight: FontWeight.w800, color: color),
                        ),
                      ),
                  ],
                ),
              ),
            ),
            const SizedBox(width: 8),
            Expanded(
              child: Padding(
                padding: const EdgeInsets.only(top: 4),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Icon(iconOf(item.icon ?? 'event'), size: 17, color: item.isDone ? scheme.onSurfaceVariant : color),
                        const SizedBox(width: 6),
                        Expanded(
                          child: Text(
                            item.title,
                            softWrap: true,
                            style: TextStyle(
                              fontSize: 15,
                              fontWeight: FontWeight.w700,
                              decoration: item.isDone ? TextDecoration.lineThrough : null,
                              color: item.isDone ? scheme.onSurfaceVariant : scheme.onSurface,
                            ),
                          ),
                        ),
                      ],
                    ),
                    if (item.location != null || item.cost != null || photoCount > 0) ...[
                      const SizedBox(height: 5),
                      Wrap(
                        spacing: 10,
                        runSpacing: 4,
                        children: [
                          if (item.location != null)
                            Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                Icon(Icons.place_outlined, size: 13, color: scheme.onSurfaceVariant),
                                const SizedBox(width: 3),
                                Flexible(
                                  child: Text(
                                    item.location!,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: TextStyle(fontSize: 12, color: scheme.onSurfaceVariant),
                                  ),
                                ),
                              ],
                            ),
                          if (item.cost != null)
                            Text(
                              money(item.cost!),
                              style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w700, color: AppColors.expense),
                            ),
                          if (photoCount > 0)
                            Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                Icon(Icons.photo_outlined, size: 13, color: scheme.onSurfaceVariant),
                                const SizedBox(width: 2),
                                Text('$photoCount', style: TextStyle(fontSize: 12, color: scheme.onSurfaceVariant)),
                              ],
                            ),
                        ],
                      ),
                    ],
                    if (item.note != null && item.note!.trim().isNotEmpty) ...[
                      const SizedBox(height: 4),
                      Text(
                        item.note!,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(fontSize: 12.5, color: scheme.onSurfaceVariant),
                      ),
                    ],
                  ],
                ),
              ),
            ),
            if (canEdit && onDelete != null)
              IconButton(
                tooltip: 'Xoá hoạt động',
                visualDensity: VisualDensity.compact,
                icon: Icon(Icons.delete_outline_rounded, size: 19, color: scheme.onSurfaceVariant),
                onPressed: onDelete,
              ),
          ],
        ),
      ),
    );
  }
}

String _dow(DateTime d) => const ['T2', 'T3', 'T4', 'T5', 'T6', 'T7', 'CN'][d.weekday - 1];

/// Ô ngày vuông trong lịch tháng của Lịch trình: số ngày, vạch màu từng lịch trình (tối đa 3 + "+N"), số lịch.
/// Viền / màu chữ cuối tuần theo cấu hình "Giao diện lịch".
class _EventDayCell extends StatelessWidget {
  const _EventDayCell({
    required this.day,
    required this.events,
    required this.selected,
    required this.isToday,
    required this.outside,
    required this.look,
    this.holidays = const [],
    this.holidayColor = Colors.transparent,
    this.showLunar = false,
  });
  final List<HolidayOccurrence> holidays;
  final Color holidayColor;
  final DateTime day;
  final List<EventRec> events;
  final bool selected, isToday, outside, showLunar;
  final CalendarLook look;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final shown = events.take(3).toList();
    final more = events.length - shown.length;
    final numColor = outside
        ? scheme.onSurfaceVariant.withValues(alpha: 0.4)
        : selected || isToday
        ? scheme.primary
        : look.weekdayColor(day.weekday, scheme) ?? scheme.onSurface;
    return Semantics(
      container: holidays.isNotEmpty,
      label: holidays.isEmpty ? null : holidaySemantics(holidays),
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 220),
        curve: Curves.easeOutCubic,
        margin: const EdgeInsets.all(1.5),
        decoration: BoxDecoration(
          color: outside
              ? Colors.transparent
              : selected
              ? scheme.primary.withValues(alpha: 0.18)
              : scheme.surfaceContainerHighest.withValues(alpha: events.isNotEmpty ? 0.55 : 0.22),
          borderRadius: BorderRadius.circular(6),
          border: Border.all(
            color: selected
                ? look.selectedBorderColor(scheme)
                : isToday
                ? look.todayBorderColor(scheme)
                : outside
                ? Colors.transparent
                : (look.cellBorderColor(scheme) ?? Colors.transparent),
            width: selected || isToday ? look.borderWidth + 0.6 : look.borderWidth,
          ),
        ),
        child: SizedBox.expand(
          child: Padding(
            padding: const EdgeInsets.all(3),
            child: FittedBox(
              fit: BoxFit.scaleDown,
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(
                        '${day.day}',
                        style: TextStyle(fontSize: 12, fontWeight: isToday || selected ? FontWeight.w800 : FontWeight.w600, color: numColor),
                      ),
                      if (showLunar) ...[
                        const SizedBox(width: 2),
                        Text(
                          LunarCalendar.shortLabel(day),
                          style: TextStyle(fontSize: 8.5, fontWeight: FontWeight.w600, color: scheme.onSurfaceVariant),
                        ),
                      ],
                      if (holidays.isNotEmpty) ...[const SizedBox(width: 2), HolidayMarker(count: holidays.length, color: holidayColor, size: 5)],
                    ],
                  ),
                  const SizedBox(height: 3),
                  SizedBox(
                    height: 5,
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        for (final e in shown)
                          Container(
                            width: 9,
                            height: 4,
                            margin: const EdgeInsets.symmetric(horizontal: 1),
                            decoration: BoxDecoration(color: hexColor(e.color, scheme.primary), borderRadius: BorderRadius.circular(2)),
                          ),
                        if (more > 0)
                          Text(
                            ' +$more',
                            style: TextStyle(fontSize: 7, fontWeight: FontWeight.w800, color: scheme.onSurfaceVariant),
                          ),
                      ],
                    ),
                  ),
                  const SizedBox(height: 2),
                  Text(
                    events.isEmpty ? ' ' : '${events.length} lịch',
                    style: TextStyle(fontSize: 8, fontWeight: FontWeight.w700, color: scheme.onSurfaceVariant),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

// ============================================================================ Xem cả tuần (lưới giờ kiểu Google Calendar)

/// Một khối lịch trình trên lưới tuần (đã cắt theo ngày). Lịch qua đêm / nhiều ngày → nhiều khối cùng ID và cùng lần gốc.
class _Blk {
  _Blk(this.e, this.occurrence, this.col, this.absStart, this.absEnd);
  final EventRec e;
  final DateTime occurrence;
  final int col; // cột ngày 0..6
  /// Bắt đầu / kết thúc THẬT của lần diễn ra, tính bằng phút từ 00:00 của cột (có thể âm hoặc > 1440).
  final int absStart, absEnd;
  int lane = 0, lanes = 1; // xếp cạnh nhau khi trùng giờ

  int get start => absStart.clamp(0, ScheduleTime.dayMinutes);
  int get end => absEnd.clamp(start, ScheduleTime.dayMinutes);
  bool get fromBefore => absStart < 0;
  bool get toAfter => absEnd > ScheduleTime.dayMinutes;

  /// Giờ bắt đầu trong ngày của chính lần diễn ra (để kẹp kéo dời không đổi ngày ngầm).
  int get startOfDay => occurrence.hour * 60 + occurrence.minute;

  /// Nhận diện ổn định qua các lần dựng lại (để kéo không bị mất).
  String get key => '${e.id}|${occurrence.toIso8601String()}|$col';
}

/// Lưới tuần: 7 cột ngày × trục giờ. Chạm ô trống → khung "+ giờ" (chạm lần nữa để thêm); chạm lịch → xem;
/// giữ rồi kéo lịch → dời ngày/giờ (bước theo cài đặt "làm tròn"). Lịch cả ngày nằm ở hàng trên cùng.
/// Trục giờ vẽ theo Giờ ưu tiên / Cả ngày; mọi thao tác chỉ kẹp theo miền hợp lệ 00:00–24:00.
class _WeekGrid extends ConsumerStatefulWidget {
  const _WeekGrid({super.key, required this.start, required this.selected, required this.onOpenDay});
  final DateTime start;
  final DateTime selected;
  final ValueChanged<DateTime> onOpenDay;

  @override
  ConsumerState<_WeekGrid> createState() => _WeekGridState();
}

class _WeekGridState extends ConsumerState<_WeekGrid> with _EdgeAutoScroll {
  static const _hourH = 46.0, _gutter = 30.0;

  /// Khung "thêm mới": (cột, phút bắt đầu, phút kết thúc).
  (int, int, int)? _ghost;
  int? _anchor; // phút bắt đầu khi đang giữ-kéo ô trống để quét khoảng giờ
  String? _drag; // khoá của khối đang kéo dời
  (int, int) _dragSnap = (0, 0); // (lệch ngày, lệch phút) đang xem trước
  Offset _dragOrigin = Offset.zero, _lastGlobal = Offset.zero;
  String? _sel; // lịch đang chọn (id|cột) → hiện núm kéo giãn thời lượng
  int? _resizeEnd; // phút kết thúc đang xem trước khi kéo núm
  double _resizeDy = 0;
  Timer? _tick;
  bool _expandBefore = false, _expandAfter = false;
  final _bodyKey = GlobalKey(), _targetKey = GlobalKey();
  String? _scrolledFor;
  // Hình học hiện tại (cập nhật mỗi lần dựng) — dùng khi tự cuộn lúc ngón tay đứng yên ở mép.
  HourRange _range = const HourRange(0, 24);
  double _colW = 1;
  int _step = 15;

  @override
  void initState() {
    super.initState();
    // Vạch "bây giờ" chỉ cần nhích mỗi phút, và chỉ khi tuần đang xem có hôm nay.
    final today = dateOnly(DateTime.now());
    if (!today.isBefore(widget.start) && today.isBefore(widget.start.add(const Duration(days: 7)))) {
      _tick = Timer.periodic(const Duration(minutes: 1), (_) => mounted ? setState(() {}) : null);
    }
  }

  @override
  void dispose() {
    _tick?.cancel();
    super.dispose();
  }

  DateTime _day(int col) => DateTime(widget.start.year, widget.start.month, widget.start.day + col);

  void _open(_Blk b) => context.push('/schedule/detail', extra: {'id': b.e.id, 'occurrence': b.occurrence});

  /// Mở màn thêm lịch với đúng ngày, giờ bắt đầu và giờ kết thúc của khung (1440 → 00:00 hôm sau, không "24:00").
  void _add((int, int, int) g) {
    final d = _day(g.$1);
    setState(() => _ghost = null);
    context.push('/schedule/edit', extra: {'date': ScheduleTime.at(d, g.$2), 'end': ScheduleTime.at(d, g.$3), 'timed': true});
  }

  /// Dời lịch theo (lệch ngày, lệch phút); hoạt động theo giờ của các ngày bị dời cũng đi theo.
  void _move(_Blk b, int dDays, int dMin) {
    final store = ref.read(storeProvider);
    final rec = store.get(E.events, b.e.id);
    if (rec == null) return;
    final e = EventRec(rec);
    DateTime shift(DateTime t) => DateTime(t.year, t.month, t.day + dDays, t.hour, t.minute + dMin, t.second);
    store.put(E.events, {...rec, 'startAt': toIso8601WithOffset(shift(e.startAt)), 'endAt': e.endAt != null ? toIso8601WithOffset(shift(e.endAt!)) : null});
    if (dDays != 0) {
      for (final it in store.all(E.eventItems).map(EventItemRec.new).where((i) => i.eventId == e.id && i.occurrenceDate != null).toList()) {
        final od = DateTime.tryParse(it.occurrenceDate!);
        if (od != null) store.put(E.eventItems, {...it.m, 'occurrenceDate': Fmt.isoDate(DateTime(od.year, od.month, od.day + dDays))});
      }
    }
    Haptic.mediumImpact();
  }

  /// Kéo giãn: đổi giờ kết thúc thêm [dMin] phút.
  void _resize(_Blk b, int dMin) {
    final store = ref.read(storeProvider);
    final rec = store.get(E.events, b.e.id);
    if (rec == null || dMin == 0) return;
    final e = EventRec(rec);
    final end = (e.endAt ?? e.startAt.add(const Duration(hours: 1))).add(Duration(minutes: dMin));
    if (!end.isAfter(e.startAt)) return;
    store.put(E.events, {...rec, 'endAt': toIso8601WithOffset(end)});
    Haptic.mediumImpact();
  }

  String _selKey(_Blk b) => '${b.e.id}|${b.col}';

  Offset? _toLocal(Offset global) {
    final box = _bodyKey.currentContext?.findRenderObject();
    return box is RenderBox && box.hasSize ? box.globalToLocal(global) : null;
  }

  /// Phút tại toạ độ dọc của thân lưới (đã gồm cuộn trang), kẹp theo miền hợp lệ 0..1440.
  int _minuteAt(double y, {bool up = false}) {
    final raw = _range.startMin + y / _hourH * 60;
    return (up ? ScheduleTime.snap(raw, _step) : ScheduleTime.snapDown(raw, _step)).clamp(0, ScheduleTime.dayMinutes);
  }

  /// Tính (lệch ngày, lệch phút) từ vị trí ngón tay hiện tại — lệch phút kẹp để giờ bắt đầu mới vẫn trong ngày đích.
  void _updateBlockDrag(_Blk b) {
    if (_drag != b.key) return;
    final p = _toLocal(_lastGlobal);
    if (p == null) return;
    final dx = p.dx - _dragOrigin.dx, dy = p.dy - _dragOrigin.dy;
    final dDays = (b.col + (dx / _colW).round()).clamp(0, 6) - b.col;
    final dMin = ScheduleTime.clampMoveDelta(b.startOfDay, ScheduleTime.snap(dy / _hourH * 60, _step), _step);
    if ((dDays, dMin) != _dragSnap) {
      Haptic.selectionClick();
      setState(() => _dragSnap = (dDays, dMin));
    }
  }

  void _updateSweep() {
    final a = _anchor, cur = _ghost;
    final p = _toLocal(_lastGlobal);
    if (a == null || cur == null || p == null) return;
    final m = _minuteAt(p.dy, up: true);
    final next = m > a ? (cur.$1, a, m.clamp(a + _step, ScheduleTime.dayMinutes)) : (cur.$1, (m - _step).clamp(0, a), a + _step);
    if (next != cur) {
      Haptic.selectionClick();
      setState(() => _ghost = next);
    }
  }

  /// Huỷ thao tác đang dở: khôi phục vị trí cũ, không lưu gì.
  void _cancel() {
    autoScrollEnd();
    setState(() {
      _drag = null;
      _dragSnap = (0, 0);
      _anchor = null;
      _resizeEnd = null;
    });
  }

  @override
  Widget build(BuildContext context) {
    final store = ref.watchTables(scheduleTables);
    final scheme = Theme.of(context).colorScheme;
    final look = CalendarLook.of(store);
    final cfg = TimeConfig.of(store);
    final step = cfg.snapMinutes;
    final today = dateOnly(DateTime.now());
    final now = DateTime.now();
    final range = HourRange.visible(cfg, expandBefore: _expandBefore, expandAfter: _expandAfter);
    _range = range;
    _step = step;
    final minH = range.start, maxH = range.end;

    // Gom lịch của 7 ngày: cả ngày → hàng trên; có giờ → khối trên lưới (cắt theo ngày, lịch qua đêm thành nhiều đoạn).
    final allDay = List.generate(7, (_) => <(DateTime, EventRec)>[]);
    final blocks = <_Blk>[];
    for (var c = 0; c < 7; c++) {
      final d = _day(c);
      for (final (o, e) in occurrencesIn(store, d, d.add(const Duration(days: 1)))) {
        final dur = e.endAt == null ? const Duration(hours: 1) : e.endAt!.difference(e.startAt);
        if (e.isAllDay || dur.inHours >= 24) {
          allDay[c].add((o, e));
          continue;
        }
        final s = ScheduleTime.minuteFrom(d, o);
        final en = ScheduleTime.minuteFrom(d, o.add(dur));
        blocks.add(_Blk(e, o, c, s, en > s + 15 ? en : s + 15));
      }
    }
    final (outBefore, outAfter) = countOutside([for (final b in blocks) (b.start, b.end)], range);
    // Xếp làn: các lịch chồng giờ trong cùng ngày chia đều bề ngang cột.
    for (var c = 0; c < 7; c++) {
      final day = blocks.where((b) => b.col == c).toList()..sort((a, b) => a.start != b.start ? a.start.compareTo(b.start) : b.end.compareTo(a.end));
      var group = <_Blk>[];
      final laneEnds = <int>[];
      var groupEnd = -1;
      void flush() {
        for (final b in group) {
          b.lanes = laneEnds.length;
        }
        group = [];
        laneEnds.clear();
      }

      for (final b in day) {
        if (b.start >= groupEnd) flush();
        var lane = laneEnds.indexWhere((end) => end <= b.start);
        if (lane < 0) {
          lane = laneEnds.length;
          laneEnds.add(b.end);
        } else {
          laneEnds[lane] = b.end;
        }
        b.lane = lane;
        group.add(b);
        if (b.end > groupEnd) groupEnd = b.end;
      }
      flush();
    }

    final hasAllDay = allDay.any((l) => l.isNotEmpty);
    final bodyH = range.hours * _hourH;
    double yOf(int minute) => (minute - minH * 60) / 60 * _hourH;
    double yIn(int minute) => yOf(minute.clamp(minH * 60, maxH * 60));

    // Chế độ Cả ngày: tự cuộn MỘT lần (mỗi tuần / mỗi lần đổi chế độ) tới giờ hiện tại hoặc lịch sớm nhất.
    final todayCol = today.difference(widget.start).inDays;
    final nowMin = now.hour * 60 + now.minute;
    final targetMin = todayCol >= 0 && todayCol < 7
        ? nowMin
        : blocks.isEmpty
        ? cfg.priorityStartHour * 60
        : blocks.map((b) => b.start).reduce((a, b) => a < b ? a : b);
    final scrollKey = '${cfg.rangeMode}|${widget.start}';
    if (cfg.fullDay && _scrolledFor != scrollKey) {
      _scrolledFor = scrollKey;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        final c = _targetKey.currentContext;
        if (c != null && mounted) Scrollable.ensureVisible(c, alignment: 0.3, duration: Motion.reduced ? Duration.zero : const Duration(milliseconds: 350));
      });
    } else if (!cfg.fullDay) {
      _scrolledFor = null;
    }

    return LayoutBuilder(
      builder: (context, cons) {
        final colW = (cons.maxWidth - _gutter) / 7;
        _colW = colW;
        int colAt(double x) => ((x - _gutter) / colW).floor().clamp(0, 6);

        Widget header() => Row(
          children: [
            const SizedBox(width: _gutter),
            for (var c = 0; c < 7; c++)
              Builder(
                builder: (_) {
                  final d = _day(c);
                  final isToday = d == today, sel = d == widget.selected;
                  final wc = look.weekdayColor(d.weekday, scheme);
                  return SizedBox(
                    width: colW,
                    child: Pressable(
                      onTap: () {
                        Haptic.selectionClick();
                        widget.onOpenDay(d);
                      },
                      child: Column(
                        children: [
                          Text(
                            Fmt.weekdaysShort[d.weekday - 1],
                            style: TextStyle(fontSize: 10.5, fontWeight: FontWeight.w600, color: isToday ? scheme.primary : (wc ?? scheme.onSurfaceVariant)),
                          ),
                          const SizedBox(height: 3),
                          AnimatedContainer(
                            duration: const Duration(milliseconds: 250),
                            width: 30,
                            height: 30,
                            alignment: Alignment.center,
                            decoration: BoxDecoration(
                              shape: BoxShape.circle,
                              color: isToday ? scheme.primary : null,
                              border: sel && !isToday ? Border.all(color: scheme.primary, width: 1.5) : null,
                            ),
                            child: Text(
                              '${d.day}',
                              style: TextStyle(fontSize: 15, fontWeight: FontWeight.w800, color: isToday ? scheme.onPrimary : null),
                            ),
                          ),
                        ],
                      ),
                    ),
                  );
                },
              ),
          ],
        );

        Widget allDayRow() => Padding(
          padding: const EdgeInsets.only(top: 6),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              SizedBox(
                width: _gutter,
                child: Text('Cả\nngày', style: TextStyle(fontSize: 9, height: 1.1, color: scheme.onSurfaceVariant)),
              ),
              for (var c = 0; c < 7; c++)
                SizedBox(
                  width: colW,
                  child: Column(
                    children: [
                      for (final (o, e) in allDay[c].take(2))
                        Pressable(
                          onTap: () => context.push('/schedule/detail', extra: {'id': e.id, 'occurrence': o}),
                          child: Container(
                            height: 18,
                            margin: const EdgeInsets.fromLTRB(1, 0, 1, 2),
                            padding: const EdgeInsets.symmetric(horizontal: 3),
                            alignment: Alignment.centerLeft,
                            decoration: BoxDecoration(color: hexColor(e.color, scheme.primary), borderRadius: BorderRadius.circular(5)),
                            child: Text(
                              e.title,
                              maxLines: 1,
                              overflow: TextOverflow.clip,
                              style: TextStyle(fontSize: 9.5, fontWeight: FontWeight.w700, color: onColor(hexColor(e.color, scheme.primary))),
                            ),
                          ),
                        ),
                      if (allDay[c].length > 2)
                        Text(
                          '+${allDay[c].length - 2}',
                          style: TextStyle(fontSize: 9.5, fontWeight: FontWeight.w700, color: scheme.primary),
                        ),
                    ],
                  ),
                ),
            ],
          ),
        );

        /// Núm tròn kéo dọc để giãn/co giờ kết thúc (dùng cho lịch đang chọn và khung thêm mới).
        Widget handle({
          required Color color,
          required double left,
          required double top,
          required VoidCallback onStart,
          required ValueChanged<double> onDy,
          required VoidCallback onEnd,
        }) => Positioned(
          left: left - 14,
          top: top - 14,
          width: 28,
          height: 28,
          child: GestureDetector(
            behavior: HitTestBehavior.opaque,
            dragStartBehavior: DragStartBehavior.down, // tính từ lúc chạm → núm bám đúng ngón tay
            onVerticalDragStart: (_) => onStart(),
            onVerticalDragUpdate: (u) => onDy(u.delta.dy),
            onVerticalDragEnd: (_) => onEnd(),
            onVerticalDragCancel: _cancel,
            child: Center(
              child: Container(
                width: 14,
                height: 14,
                decoration: BoxDecoration(
                  color: scheme.surface,
                  shape: BoxShape.circle,
                  border: Border.all(color: color, width: 2.5),
                  boxShadow: [BoxShadow(color: Colors.black.withValues(alpha: 0.2), blurRadius: 4)],
                ),
              ).fx().scale(duration: 200.ms, curve: Curves.easeOutBack),
            ),
          ),
        );

        Widget block(_Blk b) {
          final dragging = b.key == _drag;
          final selected = _sel == _selKey(b);
          final color = hexColor(b.e.color, scheme.primary);
          final w = colW / b.lanes;
          final (dd, dm) = dragging ? _dragSnap : (0, 0);
          final col = (b.col + dd).clamp(0, 6);
          // Đoạn hiển thị trong cột (đã dời khi đang kéo), kẹp theo ngày 0..1440 rồi theo khung đang vẽ.
          final s = (b.absStart + dm).clamp(0, ScheduleTime.dayMinutes);
          final e = selected && _resizeEnd != null ? _resizeEnd! : (b.absEnd + dm).clamp(s, ScheduleTime.dayMinutes);
          if (!dragging && !selected && (e <= minH * 60 || s >= maxH * 60))
            return const Positioned(left: 0, top: 0, width: 0, height: 0, child: SizedBox.shrink());
          final h = (yIn(e) - yIn(s)).clamp(18.0, double.infinity);
          final wide = dragging || selected;
          final cont = b.fromBefore || b.toAfter;
          final timeText = wide
              ? '${ScheduleTime.hm(b.startOfDay + dm)}–${ScheduleTime.hm(b.startOfDay + (selected && _resizeEnd != null ? _resizeEnd! - b.absStart : b.absEnd - b.absStart + dm))}'
              : (b.fromBefore ? '↑ ${ScheduleTime.hm(b.startOfDay)}' : '${ScheduleTime.hm(s)}${b.toAfter ? ' ↓' : ''}');
          return AnimatedPositioned(
            key: ValueKey(b.key),
            duration: Duration(milliseconds: dragging || _resizeEnd != null ? 90 : 220),
            curve: Curves.easeOutCubic,
            left: _gutter + col * colW + (wide ? 1 : b.lane * w + 1),
            top: yIn(s) + 1,
            width: (wide ? colW : w) - 2,
            height: h - 2,
            child: Semantics(
              button: true,
              label: '${b.e.title}, ${Fmt.time(b.occurrence)}${cont ? ', lịch qua nhiều ngày' : ''}',
              // Gesture bị huỷ (cuộc gọi đến, hệ thống chiếm cảm ứng…) sau khi đã nhận giữ-kéo: khôi phục, không lưu.
              child: Listener(
                onPointerCancel: (_) {
                  if (_drag == b.key) _cancel();
                },
                child: GestureDetector(
                  onTap: () => _open(b),
                  onLongPressStart: (d) {
                    if (b.e.rrule != null) {
                      showToast(context, 'Lịch lặp lại: mở lịch để đổi giờ');
                      return;
                    }
                    Haptic.mediumImpact();
                    autoScrollBegin();
                    _dragOrigin = _toLocal(d.globalPosition) ?? Offset.zero;
                    _lastGlobal = d.globalPosition;
                    setState(() {
                      _ghost = null;
                      _sel = _selKey(b);
                      _drag = b.key;
                      _dragSnap = (0, 0);
                    });
                  },
                  onLongPressMoveUpdate: (m) {
                    if (_drag != b.key) return;
                    _lastGlobal = m.globalPosition;
                    _updateBlockDrag(b);
                    autoScrollUpdate(m.globalPosition, () => _updateBlockDrag(b));
                  },
                  onLongPressCancel: () {
                    if (_drag == b.key) _cancel();
                  },
                  onLongPressEnd: (_) {
                    autoScrollEnd();
                    if (_drag != b.key) return;
                    final (dDays, dMin) = _dragSnap;
                    // Giữ lịch ở trạng thái chọn (ở cột mới) để kéo núm giãn giờ ngay sau đó.
                    setState(() {
                      _drag = null;
                      _dragSnap = (0, 0);
                      _sel = '${b.e.id}|${(b.col + dDays).clamp(0, 6)}';
                    });
                    if (dDays != 0 || dMin != 0) _move(b, dDays, dMin);
                  },
                  child: AnimatedContainer(
                    duration: const Duration(milliseconds: 180),
                    padding: const EdgeInsets.fromLTRB(3, 2, 2, 2),
                    decoration: BoxDecoration(
                      color: color.withValues(alpha: wide ? 1 : 0.9),
                      borderRadius: BorderRadius.vertical(
                        top: Radius.circular(b.fromBefore && !dragging ? 1 : 6),
                        bottom: Radius.circular(b.toAfter && !dragging ? 1 : 6),
                      ),
                      border: Border.all(color: wide ? Colors.white : scheme.surface.withValues(alpha: 0.7), width: wide ? 1.5 : 0.8),
                      boxShadow: wide ? [BoxShadow(color: color.withValues(alpha: 0.5), blurRadius: 12, offset: const Offset(0, 4))] : null,
                    ),
                    child: ClipRect(
                      child: OverflowBox(
                        alignment: Alignment.topLeft,
                        maxHeight: double.infinity, // khung co giãn khi kéo: chữ thừa bị cắt, không báo tràn
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              b.e.title,
                              maxLines: ((h - 8 - (h > 30 || wide ? 11 : 0)) / 11.5).floor().clamp(1, 6),
                              overflow: TextOverflow.clip,
                              style: TextStyle(fontSize: 10, height: 1.15, fontWeight: FontWeight.w700, color: onColor(color)),
                            ),
                            if (h > 30 || wide)
                              Text(
                                timeText,
                                maxLines: 1,
                                overflow: TextOverflow.clip,
                                style: TextStyle(fontSize: 9, color: onColor(color)),
                              ),
                          ],
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ),
          );
        }

        /// Xem trước khi kéo: ngày đích + giờ bắt đầu/kết thúc (kể cả sang hôm sau) trước khi thả tay.
        Widget? dragPreview() {
          final b = blocks.where((x) => x.key == _drag).firstOrNull;
          if (b == null) return null;
          final (dd, dm) = _dragSnap;
          final st = DateTime(b.occurrence.year, b.occurrence.month, b.occurrence.day + dd, b.occurrence.hour, b.occurrence.minute + dm);
          final en = st.add(Duration(minutes: b.absEnd - b.absStart));
          final label = '${Fmt.weekdaysShort[st.weekday - 1]} ${Fmt.dateShort(st)} · ${Fmt.time(st)}–${Fmt.time(en)}${isSameDay(st, en) ? '' : ' (+1)'}';
          final col = (b.col + dd).clamp(0, 6);
          final top = yIn((b.absStart + dm).clamp(0, ScheduleTime.dayMinutes)) - 24;
          return Positioned(
            left: (_gutter + col * colW + colW / 2 - 80).clamp(0.0, cons.maxWidth - 160),
            width: 160,
            top: top < 0 ? 0 : top,
            child: IgnorePointer(
              child: Center(
                child: Container(
                  padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                  decoration: BoxDecoration(color: scheme.inverseSurface, borderRadius: BorderRadius.circular(10)),
                  child: Text(
                    label,
                    maxLines: 1,
                    overflow: TextOverflow.visible,
                    softWrap: false,
                    style: TextStyle(color: scheme.onInverseSurface, fontSize: 10.5, fontWeight: FontWeight.w700),
                  ),
                ),
              ),
            ),
          );
        }

        final selBlk = blocks.where((b) => _sel == _selKey(b) && b.key != _drag).firstOrNull;
        final g = _ghost;
        final preview = dragPreview();
        return Column(
          children: [
            header(),
            if (hasAllDay) allDayRow(),
            const SizedBox(height: 8),
            Align(alignment: Alignment.centerRight, child: const ScheduleRangeToggle()),
            if (!cfg.fullDay && !_expandBefore && minH > 0)
              Padding(
                padding: const EdgeInsets.only(top: 6),
                child: _OutsideBar(before: true, hour: minH, count: outBefore, unit: 'lịch', onTap: () => setState(() => _expandBefore = true)),
              ),
            const SizedBox(height: 8),
            SizedBox(
              key: _bodyKey,
              width: double.infinity,
              height: bodyH,
              child: GestureDetector(
                behavior: HitTestBehavior.opaque,
                // Chạm ô trống: bỏ chọn; nếu không có gì đang chọn → hiện khung "+ giờ" (mặc định 1 giờ).
                onTapUp: (t) {
                  final p = t.localPosition;
                  if (p.dx < _gutter) return;
                  if (_sel != null) return setState(() => _sel = null);
                  final col = colAt(p.dx);
                  final s = ScheduleTime.clampStart(_minuteAt(p.dy) ~/ 30 * 30, minLen: 30);
                  Haptic.selectionClick();
                  setState(() => _ghost = (col, s, (s + 60).clamp(s + 30, ScheduleTime.dayMinutes)));
                },
                // Giữ ô trống rồi kéo lên/xuống: quét khoảng giờ cho lịch mới, thả tay là mở màn thêm.
                onLongPressStart: (d) {
                  final p = d.localPosition;
                  if (p.dx < _gutter) return;
                  final s = ScheduleTime.clampStart(_minuteAt(p.dy), minLen: step);
                  Haptic.mediumImpact();
                  autoScrollBegin();
                  _lastGlobal = d.globalPosition;
                  setState(() {
                    _sel = null;
                    _anchor = s;
                    _ghost = (colAt(p.dx), s, (s + (step < 30 ? 30 : step)).clamp(s + step, ScheduleTime.dayMinutes));
                  });
                },
                onLongPressMoveUpdate: (d) {
                  _lastGlobal = d.globalPosition;
                  _updateSweep();
                  autoScrollUpdate(d.globalPosition, _updateSweep);
                },
                onLongPressCancel: () {
                  if (_anchor != null) {
                    _cancel();
                    setState(() => _ghost = null);
                  }
                },
                onLongPressEnd: (_) {
                  autoScrollEnd();
                  final cur = _ghost;
                  if (_anchor == null || cur == null) return;
                  _anchor = null;
                  _add(cur);
                },
                child: Stack(
                  clipBehavior: Clip.none,
                  children: [
                    Positioned.fill(
                      child: CustomPaint(
                        painter: _WeekLinesPainter(
                          hours: range.hours,
                          hourH: _hourH,
                          gutter: _gutter,
                          line: scheme.outlineVariant.withValues(alpha: 0.45),
                          todayCol: todayCol >= 0 && todayCol < 7 ? todayCol : null,
                          todayTint: scheme.primary.withValues(alpha: 0.05),
                        ),
                      ),
                    ),
                    // Mốc tự cuộn (không vẽ gì)
                    Positioned(
                      top: yIn(targetMin),
                      left: 0,
                      width: 1,
                      height: 1,
                      child: SizedBox(key: _targetKey),
                    ),
                    for (var h = minH + 1; h < maxH; h++)
                      Positioned(
                        left: 0,
                        width: _gutter - 4,
                        top: (h - minH) * _hourH - 6,
                        child: Text(
                          '$h:00',
                          textAlign: TextAlign.right,
                          style: TextStyle(fontSize: 9, color: scheme.onSurfaceVariant, fontFeatures: const [FontFeature.tabularFigures()]),
                        ),
                      ),
                    for (final b in blocks)
                      if (b.key != _drag) block(b),
                    if (todayCol >= 0 && todayCol < 7 && nowMin >= minH * 60 && nowMin <= maxH * 60)
                      Positioned(
                        left: _gutter + todayCol * colW - 4,
                        width: colW + 4,
                        top: yOf(nowMin) - 4,
                        height: 8,
                        child: IgnorePointer(
                          child: Row(
                            children: [
                              Container(
                                width: 8,
                                height: 8,
                                decoration: const BoxDecoration(color: AppColors.expense, shape: BoxShape.circle),
                              ),
                              Expanded(child: Container(height: 2, color: AppColors.expense)),
                            ],
                          ),
                        ),
                      ),
                    // Khung "thêm mới": chạm để mở màn thêm, kéo núm dưới để đổi giờ kết thúc
                    if (g != null)
                      AnimatedPositioned(
                        key: const ValueKey('ghost'),
                        duration: const Duration(milliseconds: 90),
                        left: _gutter + g.$1 * colW + 1,
                        top: yIn(g.$2) + 1,
                        width: colW - 2,
                        height: (yIn(g.$3) - yIn(g.$2) - 2).clamp(16.0, double.infinity),
                        child: GestureDetector(
                          onTap: () => _add(g),
                          child: TweenAnimationBuilder<double>(
                            key: ValueKey((g.$1, _anchor == null)),
                            tween: Tween(begin: 0.85, end: 1),
                            duration: const Duration(milliseconds: 220),
                            curve: Curves.easeOutBack,
                            builder: (_, v, child) => Transform.scale(
                              scale: v,
                              child: Opacity(opacity: ((v - 0.85) / 0.15).clamp(0, 1), child: child),
                            ),
                            child: Container(
                              alignment: Alignment.topCenter,
                              padding: const EdgeInsets.only(top: 3),
                              decoration: BoxDecoration(
                                color: scheme.primary.withValues(alpha: 0.18),
                                borderRadius: BorderRadius.circular(6),
                                border: Border.all(color: scheme.primary, width: 1.4),
                              ),
                              child: FittedBox(
                                fit: BoxFit.scaleDown,
                                child: Column(
                                  children: [
                                    Icon(Icons.add_rounded, size: 16, color: scheme.primary),
                                    Text(
                                      '${ScheduleTime.hm(g.$2)}\n${ScheduleTime.hm(g.$3)}',
                                      textAlign: TextAlign.center,
                                      style: TextStyle(fontSize: 10, height: 1.2, fontWeight: FontWeight.w700, color: scheme.primary),
                                    ),
                                  ],
                                ),
                              ),
                            ),
                          ),
                        ),
                      ),
                    if (g != null && _anchor == null)
                      handle(
                        color: scheme.primary,
                        left: _gutter + (g.$1 + 1) * colW - 8,
                        top: yIn(g.$3),
                        onStart: () => _resizeDy = 0,
                        onDy: (dy) {
                          _resizeDy += dy;
                          final m = ScheduleTime.clampEnd(g.$3 + ScheduleTime.snap(_resizeDy / _hourH * 60, step), g.$2, minLen: step);
                          if (m != _ghost!.$3) {
                            Haptic.selectionClick();
                            setState(() => _ghost = (g.$1, g.$2, m));
                            _resizeDy = 0;
                          }
                        },
                        onEnd: () {},
                      ),
                    // Khối đang kéo vẽ sau cùng để nổi lên trên
                    for (final b in blocks)
                      if (b.key == _drag) block(b),
                    ?preview,
                    if (selBlk != null)
                      handle(
                        color: hexColor(selBlk.e.color, scheme.primary),
                        left: _gutter + (selBlk.col + 1) * colW - 8,
                        top: yIn(_resizeEnd ?? selBlk.end),
                        onStart: () {
                          _resizeDy = 0;
                          setState(() => _resizeEnd = selBlk.end);
                        },
                        onDy: (dy) {
                          _resizeDy += dy;
                          // Kẹp theo miền hợp lệ của ngày (tối đa 00:00 hôm sau), không theo khung đang vẽ.
                          final m = ScheduleTime.clampEnd(selBlk.end + ScheduleTime.snap(_resizeDy / _hourH * 60, step), selBlk.start, minLen: step);
                          if (m != _resizeEnd) {
                            Haptic.selectionClick();
                            setState(() => _resizeEnd = m);
                          }
                        },
                        onEnd: () {
                          final m = _resizeEnd;
                          setState(() => _resizeEnd = null);
                          if (m != null) _resize(selBlk, m - selBlk.end);
                        },
                      ),
                  ],
                ),
              ),
            ),
            if (!cfg.fullDay && !_expandAfter && maxH < 24)
              Padding(
                padding: const EdgeInsets.only(top: 8),
                child: _OutsideBar(before: false, hour: maxH, count: outAfter, unit: 'lịch', onTap: () => setState(() => _expandAfter = true)),
              ),
          ],
        );
      },
    );
  }
}

class _WeekLinesPainter extends CustomPainter {
  _WeekLinesPainter({required this.hours, required this.hourH, required this.gutter, required this.line, required this.todayCol, required this.todayTint});
  final int hours;
  final double hourH, gutter;
  final Color line, todayTint;
  final int? todayCol;

  @override
  void paint(Canvas canvas, Size size) {
    final colW = (size.width - gutter) / 7;
    if (todayCol != null) canvas.drawRect(Rect.fromLTWH(gutter + todayCol! * colW, 0, colW, size.height), Paint()..color = todayTint);
    final p = Paint()
      ..color = line
      ..strokeWidth = 0.8;
    for (var h = 0; h <= hours; h++) {
      canvas.drawLine(Offset(gutter, h * hourH), Offset(size.width, h * hourH), p);
    }
    for (var c = 0; c <= 7; c++) {
      canvas.drawLine(Offset(gutter + c * colW, 0), Offset(gutter + c * colW, size.height), p);
    }
  }

  @override
  bool shouldRepaint(_WeekLinesPainter o) => o.hours != hours || o.line != line || o.todayCol != todayCol || o.todayTint != todayTint;
}

/// Đổi kỳ (tháng / tuần) theo ngón tay: kéo là trang dịch theo tay, thả giữa chừng tự về hoặc sang kỳ kế (vật lý trang —
/// một lần vuốt chỉ sang MỘT kỳ). Nút ‹ ›, Hôm nay, chọn ngày ngoài kỳ → trượt cùng một hiệu ứng tới kỳ đích (xa thì nhảy
/// tới kỳ liền kề rồi trượt, không dựng mọi kỳ ở giữa). Chiều cao nội suy theo vị trí trang (tháng 5 ↔ 6 tuần không giật).
/// Trang chỉ dựng khi vào khung nhìn (kỳ bên cạnh dựng sẵn một trang) — mỗi tick animation chỉ đổi chiều cao, không dựng lại ô.
class _PeriodPager extends StatefulWidget {
  const _PeriodPager({super.key, required this.index, required this.heightOf, required this.builder, required this.onSwiped});

  /// Kỳ đang chọn (bên ngoài quyết định).
  final int index;
  final double Function(int index) heightOf;
  final Widget Function(BuildContext context, int index) builder;

  /// Người dùng vuốt sang kỳ khác (không gọi khi trượt do bên ngoài đổi [index]).
  final ValueChanged<int> onSwiped;

  @override
  State<_PeriodPager> createState() => _PeriodPagerState();
}

class _PeriodPagerState extends State<_PeriodPager> {
  late final PageController _ctrl = PageController(initialPage: widget.index);

  /// Kỳ đích hiện tại (theo vuốt hoặc theo [widget.index]).
  late int _page = widget.index;

  /// Đang trượt do bên ngoài đổi kỳ: không báo ngược lại (tránh đổi kỳ hai lần / ghi đè ngày đã chọn).
  int _programmatic = 0;

  @override
  void didUpdateWidget(covariant _PeriodPager old) {
    super.didUpdateWidget(old);
    if (widget.index != _page) _goTo(widget.index);
  }

  void _goTo(int target) {
    _page = target;
    if (!_ctrl.hasClients) return;
    final cur = (_ctrl.page ?? target.toDouble()).round();
    final token = ++_programmatic;
    if ((target - cur).abs() > 1) _ctrl.jumpToPage(target - (target > cur ? 1 : -1));
    _ctrl.animateToPage(target, duration: const Duration(milliseconds: 320), curve: Curves.easeOutCubic).whenComplete(() {
      if (token == _programmatic) _programmatic = 0;
    });
  }

  @override
  void dispose() {
    _ctrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AnimatedBuilder(
    animation: _ctrl,
    builder: (context, child) {
      final p = _ctrl.hasClients && _ctrl.position.haveDimensions ? (_ctrl.page ?? _page.toDouble()) : _page.toDouble();
      final lo = p.floor();
      final h = lerpDouble(widget.heightOf(lo), widget.heightOf(lo + 1), p - lo)!;
      return SizedBox(height: h, child: child);
    },
    child: PageView.builder(
      controller: _ctrl,
      allowImplicitScrolling: true, // dựng sẵn kỳ bên cạnh → bắt đầu kéo không khựng
      onPageChanged: (i) {
        if (_programmatic != 0) return;
        _page = i;
        widget.onSwiped(i);
      },
      itemBuilder: (context, i) => ClipRect(
        child: OverflowBox(
          alignment: Alignment.topCenter,
          minHeight: 0,
          maxHeight: widget.heightOf(i),
          child: RepaintBoundary(child: widget.builder(context, i)),
        ),
      ),
    ),
  );
}
