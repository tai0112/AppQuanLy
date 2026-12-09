import '../core/format.dart';
import 'models.dart';
import 'schedule_time.dart';
import 'time_config.dart';

/// Kết quả tính giờ mặc định cho một hoạt động con thuộc lịch trình cha.
class ActivityTimeDefaultsResult {
  const ActivityTimeDefaultsResult({
    required this.start,
    required this.end,
    required this.endDayOffset,
    required this.source,
    this.warning,
  });

  /// Giờ bắt đầu gợi ý `(hour, minute)` trên `selectedDay`.
  final (int, int) start;

  /// Giờ kết thúc gợi ý `(hour, minute)` (có thể `null` nếu cấu hình thời lượng mặc định = 0).
  final (int, int)? end;

  /// 0 = cùng ngày `selectedDay`, 1 = sang hôm sau (qua đêm).
  final int endDayOffset;

  /// Nguồn tính giờ: `'edit'`, `'explicit'`, `'after_last'`, `'parent_start'`, `'window_start'`, `'priority_start'`.
  final String source;

  /// Cảnh báo mềm khi giờ gợi ý nằm ngoài khung lịch trình cha hoặc hết quỹ giờ trong ngày.
  /// Không tự sửa lịch trình cha và không tự nhảy ngày.
  final String? warning;
}

/// Bộ quy tắc thuần (pure logic) tính giờ mặc định, kiểm tra biên lịch trình cha,
/// tính khung giờ thu gọn cho Timeline chi tiết, và kiểm tra tác động khi sửa lịch cha.
class ActivityTimeDefaults {
  const ActivityTimeDefaults._();

  /// Tính giờ bắt đầu / kết thúc mặc định theo đúng thứ tự ưu tiên:
  /// 1. Đang sửa hoạt động cũ → giữ nguyên giờ đã lưu.
  /// 2. Người dùng chủ động chọn khung giờ (chạm/kéo Timeline, chèn giữa) → giữ đúng khung giờ đó.
  /// 3. Ngày đang chọn đã có hoạt động con → lấy giờ kết thúc muộn nhất theo thời gian kết thúc.
  /// 4. Hoạt động đầu tiên trong ngày → lấy giờ bắt đầu của lần diễn ra lịch cha (ngày 1),
  ///    hoặc đầu khung hợp lệ (ngày 2+), hoặc giờ ưu tiên (nếu lịch cha cả ngày).
  static ActivityTimeDefaultsResult resolve({
    required EventRec event,
    required DateTime occurrenceStart,
    DateTime? occurrenceEnd,
    required DateTime selectedDay,
    required List<EventItemRec> existingItemsOnDay,
    EventItemRec? editingItem,
    (int, int)? explicitStart,
    int? explicitEndMin,
    required TimeConfig timeConfig,
  }) {
    final day = DateTime(selectedDay.year, selectedDay.month, selectedDay.day);
    final defMin = timeConfig.defaultActivityMinutes;

    // 1. Đang sửa hoạt động cũ → giữ nguyên giờ & ngày đã lưu.
    if (editingItem != null) {
      final start = editingItem.start;
      final end = editingItem.end;
      final offset = end == null ? 0 : editingItem.endDayOffset;
      return ActivityTimeDefaultsResult(
        start: start,
        end: end,
        endDayOffset: offset,
        source: 'edit',
        warning: checkBounds(
          event: event,
          occurrenceStart: occurrenceStart,
          occurrenceEnd: occurrenceEnd,
          selectedDay: day,
          start: start,
          end: end,
          endDayOffset: offset,
        ),
      );
    }

    // 2. Có khung giờ chủ động (chạm / kéo Timeline hoặc chèn giữa).
    if (explicitStart != null) {
      final start = (explicitStart.$1.clamp(0, 23), explicitStart.$2.clamp(0, 59));
      final ((int, int)? end, int offset) = explicitEndMin != null
          ? _endFromMinutes(explicitEndMin, start.$1 * 60 + start.$2)
          : _computeEnd(start, defMin);
      return ActivityTimeDefaultsResult(
        start: start,
        end: end,
        endDayOffset: offset,
        source: 'explicit',
        warning: checkBounds(
          event: event,
          occurrenceStart: occurrenceStart,
          occurrenceEnd: occurrenceEnd,
          selectedDay: day,
          start: start,
          end: end,
          endDayOffset: offset,
        ),
      );
    }

    // 3. Đã có hoạt động con trong ngày → lấy giờ kết thúc muộn nhất theo thời gian kết thúc.
    if (existingItemsOnDay.isNotEmpty) {
      int? latestEndMin;
      final fallbackDur = defMin > 0 ? defMin : 30;
      for (final it in existingItemsOnDay) {
        final effEnd = _effectiveEndMinutes(it, fallbackDur);
        if (effEnd != null && (latestEndMin == null || effEnd > latestEndMin)) {
          latestEndMin = effEnd;
        }
      }
      if (latestEndMin != null) {
        if (latestEndMin >= ScheduleTime.dayMinutes) {
          // Đã hết quỹ giờ trong ngày đang chọn: không tự nhảy ngày, gợi ý sát cuối ngày + cảnh báo rõ.
          final step = timeConfig.snapMinutes.clamp(15, 60);
          final clampedStartMin = (ScheduleTime.dayMinutes - step).clamp(0, ScheduleTime.dayMinutes - 1);
          final start = (clampedStartMin ~/ 60, clampedStartMin % 60);
          final (end, offset) = _computeEnd(start, defMin);
          return ActivityTimeDefaultsResult(
            start: start,
            end: end,
            endDayOffset: offset,
            source: 'after_last',
            warning: 'Đã hết quỹ giờ trong ngày — hãy chỉnh giờ hoặc chuyển sang ngày khác',
          );
        }
        final start = (latestEndMin ~/ 60, latestEndMin % 60);
        final (end, offset) = _computeEnd(start, defMin);
        return ActivityTimeDefaultsResult(
          start: start,
          end: end,
          endDayOffset: offset,
          source: 'after_last',
          warning: checkBounds(
            event: event,
            occurrenceStart: occurrenceStart,
            occurrenceEnd: occurrenceEnd,
            selectedDay: day,
            start: start,
            end: end,
            endDayOffset: offset,
          ),
        );
      }
    }

    // 4. Hoạt động đầu tiên trong ngày đang chọn.
    final (int, int) start;
    final String source;
    if (event.isAllDay) {
      start = (timeConfig.priorityStartHour.clamp(0, 23), 0);
      source = 'priority_start';
    } else if (_isSameDay(day, occurrenceStart)) {
      start = (occurrenceStart.hour, occurrenceStart.minute);
      source = 'parent_start';
    } else {
      // Ngày thứ 2 trở đi của lịch nhiều ngày / qua đêm.
      final priorityMin = timeConfig.priorityStartHour.clamp(0, 23) * 60;
      final endOnDay = occurrenceEnd == null
          ? ScheduleTime.dayMinutes
          : ScheduleTime.minuteFrom(day, occurrenceEnd).clamp(0, ScheduleTime.dayMinutes);
      if (endOnDay > 0 && priorityMin < endOnDay) {
        start = (timeConfig.priorityStartHour.clamp(0, 23), 0);
      } else {
        start = (0, 0);
      }
      source = 'window_start';
    }

    final (end, offset) = _computeEnd(start, defMin);
    return ActivityTimeDefaultsResult(
      start: start,
      end: end,
      endDayOffset: offset,
      source: source,
      warning: checkBounds(
        event: event,
        occurrenceStart: occurrenceStart,
        occurrenceEnd: occurrenceEnd,
        selectedDay: day,
        start: start,
        end: end,
        endDayOffset: offset,
      ),
    );
  }

  /// Kiểm tra xem hoạt động `(start, end, endDayOffset)` trên `selectedDay` có nằm ngoài
  /// khung giờ của lịch trình cha `[occurrenceStart, occurrenceEnd]` hay không.
  /// Trả về chuỗi cảnh báo (không chặn lưu, không tự sửa lịch cha) hoặc `null` nếu hợp lệ.
  static String? checkBounds({
    required EventRec event,
    required DateTime occurrenceStart,
    DateTime? occurrenceEnd,
    required DateTime selectedDay,
    required (int, int) start,
    required (int, int)? end,
    required int endDayOffset,
  }) {
    if (event.isAllDay) return null;
    final day = DateTime(selectedDay.year, selectedDay.month, selectedDay.day);
    final actStart = DateTime(day.year, day.month, day.day, start.$1, start.$2);
    final actEnd = end == null ? null : DateTime(day.year, day.month, day.day + endDayOffset, end.$1, end.$2);

    if (actStart.isBefore(occurrenceStart)) {
      return 'Giờ bắt đầu sớm hơn lịch trình cha (${Fmt.time(occurrenceStart)})';
    }
    if (occurrenceEnd != null) {
      if (actStart.isAfter(occurrenceEnd)) {
        return 'Hoạt động nằm sau giờ kết thúc của lịch trình cha (${Fmt.time(occurrenceEnd)})';
      }
      if (actEnd != null && actEnd.isAfter(occurrenceEnd)) {
        return 'Hoạt động kết thúc sau lịch trình cha (${Fmt.time(occurrenceEnd)})';
      }
    }
    return null;
  }

  /// Tính khung giờ thu gọn cho chế độ Timeline trong màn chi tiết lịch trình.
  /// Không tự bịa giờ kết thúc nếu lịch trình cha không có `occurrenceEnd`.
  static HourRange scopedTimelineRange({
    required EventRec event,
    required DateTime occurrenceStart,
    DateTime? occurrenceEnd,
    required DateTime selectedDay,
    required List<EventItemRec> itemsOnDay,
    required TimeConfig cfg,
    bool expandBefore = false,
    bool expandAfter = false,
    bool full24h = false,
  }) {
    if (full24h) return const HourRange(0, 24);
    final day = DateTime(selectedDay.year, selectedDay.month, selectedDay.day);

    int? minMin;
    int? maxMin;
    void include(int m) {
      final c = m.clamp(0, ScheduleTime.dayMinutes);
      if (minMin == null || c < minMin!) minMin = c;
      if (maxMin == null || c > maxMin!) maxMin = c;
    }

    if (!event.isAllDay) {
      if (_isSameDay(day, occurrenceStart)) {
        final s = occurrenceStart.hour * 60 + occurrenceStart.minute;
        include(s);
        if (occurrenceEnd != null) {
          final e = ScheduleTime.minuteFrom(day, occurrenceEnd);
          include(e);
        }
      } else if (occurrenceEnd != null) {
        final e = ScheduleTime.minuteFrom(day, occurrenceEnd);
        if (e > 0) {
          include(0);
          include(e);
        }
      }
    }

    for (final it in itemsOnDay) {
      final s = it.startMinutes;
      include(s);
      if (it.end != null) {
        final e = it.endDayOffset > 0 ? ScheduleTime.dayMinutes : (it.end!.$1 * 60 + it.end!.$2);
        include(e);
      } else {
        include(s + (cfg.defaultActivityMinutes > 0 ? cfg.defaultActivityMinutes : 60));
      }
    }

    if (minMin == null || maxMin == null) {
      return HourRange.visible(cfg, expandBefore: expandBefore, expandAfter: expandAfter);
    }

    var startH = (minMin! ~/ 60 - 1).clamp(0, 23);
    var endH = ((maxMin! + 59) ~/ 60 + 2).clamp(1, 24);
    // Đảm bảo khung tối thiểu 4 giờ để dễ chạm/thao tác.
    if (endH - startH < 4) {
      endH = (startH + 4).clamp(1, 24);
      if (endH - startH < 4) startH = (endH - 4).clamp(0, 23);
    }
    if (expandBefore) startH = 0;
    if (expandAfter) endH = 24;
    return HourRange(startH, endH);
  }

  /// Trả về danh sách hoạt động con bị nằm ngoài khung giờ mới khi người dùng sửa giờ lịch trình cha (A18).
  static List<EventItemRec> affectedItemsOnParentChange({
    required DateTime newStart,
    DateTime? newEnd,
    required bool newAllDay,
    required List<EventItemRec> items,
  }) {
    if (newAllDay || items.isEmpty) return const [];
    final affected = <EventItemRec>[];
    final startDay = DateTime(newStart.year, newStart.month, newStart.day);
    final endDay = newEnd == null ? startDay : DateTime(newEnd.year, newEnd.month, newEnd.day);
    for (final it in items) {
      final s = it.start;
      final od = it.occurrenceDate != null ? DateTime.tryParse(it.occurrenceDate!) : startDay;
      final d = od == null ? startDay : DateTime(od.year, od.month, od.day);
      // Chỉ kiểm tra các mục thuộc đúng lần diễn ra gốc (ngày nằm trong phạm vi lần này hoặc cùng ngày).
      if (d.isBefore(startDay) || d.isAfter(endDay)) {
        affected.add(it);
        continue;
      }
      final actStart = DateTime(d.year, d.month, d.day, s.$1, s.$2);
      final actEnd = it.end == null ? null : DateTime(d.year, d.month, d.day + it.endDayOffset, it.end!.$1, it.end!.$2);
      if (actStart.isBefore(newStart) || (newEnd != null && (actStart.isAfter(newEnd) || (actEnd != null && actEnd.isAfter(newEnd))))) {
        affected.add(it);
      }
    }
    return affected;
  }

  static int? _effectiveEndMinutes(EventItemRec it, int fallbackDur) {
    final s = it.startMinutes;
    final e = it.end;
    if (e != null) {
      return e.$1 * 60 + e.$2 + it.endDayOffset * ScheduleTime.dayMinutes;
    }
    return s + fallbackDur;
  }

  static ((int, int)?, int) _computeEnd((int, int) start, int defaultMinutes) {
    if (defaultMinutes <= 0) return (null, 0);
    final total = start.$1 * 60 + start.$2 + defaultMinutes;
    final offset = total ~/ ScheduleTime.dayMinutes;
    final mod = total % ScheduleTime.dayMinutes;
    return ((mod ~/ 60, mod % 60), offset);
  }

  static ((int, int)?, int) _endFromMinutes(int endMin, int startMin) {
    final safeEnd = endMin > startMin ? endMin : startMin + 15;
    final offset = safeEnd ~/ ScheduleTime.dayMinutes;
    final mod = safeEnd % ScheduleTime.dayMinutes;
    return ((mod ~/ 60, mod % 60), offset);
  }

  static bool _isSameDay(DateTime a, DateTime b) => a.year == b.year && a.month == b.month && a.day == b.day;
}
