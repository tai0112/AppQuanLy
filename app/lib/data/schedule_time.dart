import '../core/format.dart';
import 'time_config.dart';

/// Miền thời gian của lịch trình — TÁCH khỏi khung hiển thị.
///
/// - Miền hợp lệ: mọi ngày 00:00–23:59 cho giờ bắt đầu; kết thúc có thể là 00:00 ngày kế tiếp (phút 1440 chỉ là BIÊN VẼ,
///   đổi sang DateTime luôn ra 00:00 hôm sau — không bao giờ lưu "24:00").
/// - Khung hiển thị ("Giờ ưu tiên" hoặc "Cả ngày") chỉ quyết định phần trục giờ được vẽ; thao tác chỉ kẹp theo miền hợp lệ.
class ScheduleTime {
  ScheduleTime._();

  static const dayMinutes = 24 * 60;

  /// Phút trong ngày → thời điểm (1440 → 00:00 hôm sau; âm → hôm trước). Không làm tròn modulo 24.
  static DateTime at(DateTime day, int minute) => DateTime(day.year, day.month, day.day, 0, minute);

  /// Phút của [t] tính từ 00:00 của [day] (có thể âm hoặc > 1440).
  static int minuteFrom(DateTime day, DateTime t) => t.difference(DateTime(day.year, day.month, day.day)).inMinutes;

  /// Làm tròn gần nhất / xuống theo bước [step] (bước ≤ 1 → giữ nguyên phút).
  static int snap(num minute, int step) => step <= 1 ? minute.round() : (minute / step).round() * step;
  static int snapDown(num minute, int step) => step <= 1 ? minute.floor() : (minute / step).floor() * step;

  /// Kẹp giờ bắt đầu vào miền hợp lệ của MỘT ngày: [0, 1440 − minLen] (không đổi ngày ngầm khi snap gần nửa đêm).
  static int clampStart(int minute, {int minLen = 1}) => minute.clamp(0, dayMinutes - (minLen < 1 ? 1 : minLen));

  /// Kẹp giờ kết thúc trong cột ngày: sau bắt đầu ít nhất [minLen], tối đa 1440 (= 00:00 hôm sau).
  static int clampEnd(int end, int start, {int minLen = 1}) {
    final lo = start + (minLen < 1 ? 1 : minLen);
    return end.clamp(lo > dayMinutes ? dayMinutes : lo, dayMinutes);
  }

  /// Lệch phút khi kéo dời, kẹp sao cho giờ bắt đầu mới vẫn nằm trong ngày đích [0, 1440 − step].
  static int clampMoveDelta(int startMinuteOfDay, int delta, int step) => clampStart(startMinuteOfDay + delta, minLen: step) - startMinuteOfDay;

  /// Phần giao của khoảng [start, end) với ngày [day], tính bằng phút 0..1440 (null nếu không giao).
  /// Khoảng rỗng (end ≤ start hoặc không có end) chỉ thuộc ngày chứa [start].
  static (int, int)? segmentOn(DateTime start, DateTime? end, DateTime day) {
    final s = minuteFrom(day, start);
    if (end == null || !end.isAfter(start)) return s >= 0 && s < dayMinutes ? (s, s) : null;
    final e = minuteFrom(day, end);
    if (e <= 0 || s >= dayMinutes) return null;
    return (s < 0 ? 0 : s, e > dayMinutes ? dayMinutes : e);
  }

  static bool intersectsDay(DateTime start, DateTime? end, DateTime day) => segmentOn(start, end, day) != null;

  /// Các ngày khoảng thời gian đi qua. Lịch có giờ: kết thúc là biên mở (23:00 → 00:00 hôm sau chỉ thuộc 1 ngày).
  /// Lịch cả ngày: ngày kết thúc tính cả (giữ quy ước hiện hành của dữ liệu cả ngày).
  static List<DateTime> spanDays(DateTime start, DateTime? end, {bool allDay = false, int maxDays = 31}) {
    final first = dateOnly(start);
    DateTime last;
    if (end == null || !end.isAfter(start)) {
      last = allDay && end != null && dateOnly(end).isAfter(first) ? dateOnly(end) : first;
    } else {
      last = allDay ? dateOnly(end) : dateOnly(end.subtract(const Duration(microseconds: 1)));
    }
    final out = <DateTime>[];
    for (var d = first; !d.isAfter(last) && out.length < maxDays; d = DateTime(d.year, d.month, d.day + 1)) {
      out.add(d);
    }
    return out;
  }

  /// Kết thúc sớm hơn (hoặc bằng) bắt đầu trong CÙNG ngày → gợi ý cùng giờ đó ở hôm sau (người dùng xác nhận, không tự suy diễn).
  static DateTime? overnightSuggestion(DateTime start, DateTime? end) {
    if (end == null || end.isAfter(start)) return null;
    if (dateOnly(start) != dateOnly(end)) return null;
    return DateTime(end.year, end.month, end.day + 1, end.hour, end.minute);
  }

  /// Thời lượng dạng chữ: 3 giờ, 1 giờ 30 phút, 1 ngày 2 giờ.
  static String durationLabel(int minutes) {
    if (minutes <= 0) return '0 phút';
    final d = minutes ~/ dayMinutes, h = minutes % dayMinutes ~/ 60, m = minutes % 60;
    return [if (d > 0) '$d ngày', if (h > 0) '$h giờ', if (m > 0) '$m phút'].join(' ');
  }

  /// "HH:mm" của phút (kể cả ≥ 1440: hiện giờ hôm sau, kèm " (+1)").
  static String hm(int minute) {
    final days = minute >= 0 ? minute ~/ dayMinutes : -((-minute + dayMinutes - 1) ~/ dayMinutes);
    final m = minute - days * dayMinutes;
    final t = '${(m ~/ 60).toString().padLeft(2, '0')}:${(m % 60).toString().padLeft(2, '0')}';
    return days == 0 ? t : '$t (${days > 0 ? '+' : ''}$days)';
  }

  /// Giờ kết thúc hoạt động (phút tính từ 00:00 ngày của hoạt động) → các trường lưu: giờ + lệch ngày (không modulo mất ngày).
  static Map<String, Object> itemEndFields(int endAbs) {
    final off = endAbs ~/ dayMinutes, m = endAbs % dayMinutes;
    return {'endTime': '${(m ~/ 60).toString().padLeft(2, '0')}:${(m % 60).toString().padLeft(2, '0')}:00', 'endDayOffset': off};
  }
}

/// Khung giờ được vẽ trên trục (giờ nguyên). [start] < [end], 0 ≤ start, end ≤ 24.
class HourRange {
  const HourRange(this.start, this.end);
  final int start, end;
  int get hours => end - start;
  int get startMin => start * 60;
  int get endMin => end * 60;
  bool get isFull => start == 0 && end == 24;

  @override
  bool operator ==(Object other) => other is HourRange && other.start == start && other.end == end;
  @override
  int get hashCode => Object.hash(start, end);
  @override
  String toString() => '$start–$end';

  /// Khung vẽ theo chế độ: Cả ngày → 00–24; Giờ ưu tiên → giờ đã kiểm tra, mở rộng trước/sau khi người dùng bấm.
  static HourRange visible(TimeConfig cfg, {bool expandBefore = false, bool expandAfter = false}) {
    if (cfg.fullDay) return const HourRange(0, 24);
    return HourRange(expandBefore ? 0 : cfg.priorityStartHour, expandAfter ? 24 : cfg.priorityEndHour);
  }
}

/// Số khoảng (lịch / hoạt động) nằm hẳn hoặc một phần ngoài khung: trước [range.start] và sau [range.end].
(int, int) countOutside(Iterable<(int, int)> segments, HourRange range) {
  var before = 0, after = 0;
  for (final (s, e) in segments) {
    if (s < range.startMin) before++;
    if (e > range.endMin || (e == s && s >= range.endMin)) after++;
  }
  return (before, after);
}
