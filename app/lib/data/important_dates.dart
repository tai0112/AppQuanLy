import 'dart:convert';

import 'local_store.dart';
import 'lunar.dart';
import 'models.dart';

/// Chế độ đếm của ngày quan trọng.
class CountdownMode {
  static const down = 1; // đếm ngược tới lần diễn ra tiếp theo
  static const up = 2; // đếm xuôi từ ngày gốc
}

/// Loại lịch của ngày gốc.
class CalendarKind {
  static const solar = 1;
  static const lunar = 2;
}

/// Ngày gốc âm lịch (lưu ở Event.lunarDateJson). [leapPolicy]: tháng nhuận gốc mà năm sau không có →
/// 'skip' = bỏ qua năm đó (mặc định), 'normal' = dùng tháng thường cùng số.
class LunarSpec {
  const LunarSpec({required this.day, required this.month, required this.year, this.leap = false, this.leapPolicy = 'skip'});
  final int day, month, year;
  final bool leap;
  final String leapPolicy;

  LunarDate get date => LunarDate(day, month, year, leap: leap);

  Map<String, dynamic> toJson() => {'v': 1, 'y': year, 'm': month, 'd': day, 'leap': leap, 'leapPolicy': leapPolicy};
  String encode() => jsonEncode(toJson());

  static LunarSpec? parse(String? raw) {
    if (raw == null || raw.isEmpty) return null;
    try {
      final j = jsonDecode(raw) as Map;
      final y = j['y'], m = j['m'], d = j['d'];
      if (j['v'] != 1 || y is! int || m is! int || d is! int || m < 1 || m > 12 || d < 1 || d > 30) return null;
      return LunarSpec(day: d, month: m, year: y, leap: j['leap'] == true, leapPolicy: j['leapPolicy'] == 'normal' ? 'normal' : 'skip');
    } catch (_) {
      return null;
    }
  }
}

/// Mốc nhắc riêng của ngày quan trọng (Event.reminderOffsetsJson): nhắc trước [days] ngày lúc [hour]:[minute].
/// JSON null = dùng nhắc cũ của lịch trình (remindBeforeMinutes); days rỗng = tắt nhắc riêng.
class ReminderSpec {
  const ReminderSpec({this.days = const [7, 1, 0], this.hour = 9, this.minute = 0});
  final List<int> days;
  final int hour, minute;

  static const options = [0, 1, 3, 7, 15, 30];
  static const maxCount = 10;

  String get timeText => '${hour.toString().padLeft(2, '0')}:${minute.toString().padLeft(2, '0')}';
  Map<String, dynamic> toJson() => {
    'v': 1,
    'days': ([...days.toSet()]..sort()),
    'time': timeText,
  };
  String encode() => jsonEncode(toJson());

  static ReminderSpec? parse(String? raw) {
    if (raw == null || raw.isEmpty) return null;
    try {
      final j = jsonDecode(raw) as Map;
      if (j['v'] != 1 || j['days'] is! List) return null;
      final days = (j['days'] as List).whereType<int>().where((d) => d >= 0 && d <= 365).toSet().toList()..sort();
      final t = RegExp(r'^(\d{1,2}):(\d{2})$').firstMatch((j['time'] as String?) ?? '09:00');
      final h = int.tryParse(t?.group(1) ?? '') ?? 9, mi = int.tryParse(t?.group(2) ?? '') ?? 0;
      return ReminderSpec(days: days.take(maxCount).toList(), hour: h.clamp(0, 23), minute: mi.clamp(0, 59));
    } catch (_) {
      return null;
    }
  }
}

/// Trạng thái đếm của một ngày quan trọng tại [today].
class Countdown {
  const Countdown({required this.mode, this.next, this.last, required this.origin, required this.today});
  final int mode;
  final DateTime? next; // lần diễn ra tiếp theo (≥ hôm nay), null = không còn
  final DateTime? last; // lần gần nhất đã qua (< hôm nay)
  final DateTime origin;
  final DateTime today;

  int? get daysUntil => next == null ? null : ImportantDates.dayDiff(today, next!);
  int? get daysSinceLast => last == null ? null : ImportantDates.dayDiff(last!, today);

  /// Đếm xuôi: số ngày từ ngày gốc (ngày gốc = 0); âm = ngày gốc còn ở tương lai.
  int get daysFromOrigin => ImportantDates.dayDiff(origin, today);

  bool get isToday => daysUntil == 0;

  /// Thuộc nhóm "sắp tới": còn lần diễn ra (kể cả hôm nay) — đếm xuôi có kỳ kỷ niệm tương lai cũng tính sắp tới.
  bool get upcoming => next != null;

  /// Số lớn hiển thị + đơn vị + nhãn ngắn (không bao giờ là số âm).
  ({String number, String unit, String label}) get display {
    if (mode == CountdownMode.up) {
      final d = daysFromOrigin;
      if (d < 0) return (number: '${-d}', unit: 'ngày', label: 'Còn ${-d} ngày');
      if (d == 0) return (number: '0', unit: 'ngày', label: 'Hôm nay');
      return (number: '$d', unit: 'ngày', label: 'Đã $d ngày');
    }
    final u = daysUntil;
    if (u != null) return u == 0 ? (number: '0', unit: 'ngày', label: 'Hôm nay') : (number: '$u', unit: 'ngày', label: 'Còn $u ngày');
    final s = daysSinceLast;
    if (s != null) return (number: '$s', unit: 'ngày', label: 'Đã qua $s ngày');
    return (number: '—', unit: '', label: 'Không có kỳ tiếp theo');
  }
}

/// Bộ tính ngày diễn ra DÙNG CHUNG cho lịch, tab Ngày quan trọng, trang chủ, nhắc và widget.
///
/// Quy tắc (chỉ áp cho lịch trình đánh dấu quan trọng; lịch thường giữ nguyên Recurrence cũ):
///  - Ngày gốc = ngày dân sự ghi trong startAt (phần yyyy-MM-dd theo múi giờ lúc tạo) → đổi múi giờ máy không làm trôi ngày.
///  - Lặp tháng/năm dương: ngày không có trong tháng đích → dùng ngày cuối tháng (31/1 → 28/2 → 31/3; 29/2 → 28/2 năm thường),
///    luôn tính từ ngày gốc nên không trôi dần.
///  - Lặp năm âm: theo ngày/tháng âm gốc, quy đổi lịch Việt Nam UTC+7; ngày 30 ở tháng thiếu → 29;
///    gốc tháng nhuận: năm không có tháng nhuận đó → bỏ qua (hoặc tháng thường nếu leapPolicy = normal); gốc tháng thường không lặp vào tháng nhuận.
///  - RepeatUntil tính bao gồm ngày cuối. Không sinh vô hạn: chỉ duyệt theo khoảng được hỏi.
class ImportantDates {
  ImportantDates._();

  /// Chênh lệch ngày dân sự b − a (không chia giờ cho 24 → đúng cả khi qua DST).
  static int dayDiff(DateTime a, DateTime b) => DateTime.utc(b.year, b.month, b.day).difference(DateTime.utc(a.year, a.month, a.day)).inDays;

  static DateTime dateOf(DateTime d) => DateTime(d.year, d.month, d.day);

  static final _isoRe = RegExp(r'^(\d{4})-(\d{2})-(\d{2})(?:[T ](\d{2}):(\d{2}))?');

  /// Ngày + giờ gốc theo đúng giá trị dân sự đã ghi (bỏ qua phần offset); chuỗi UTC ('Z') thì đổi sang giờ máy.
  static DateTime origin(EventRec e) {
    final raw = e.m['startAt'];
    if (raw is String && !raw.endsWith('Z')) {
      final m = _isoRe.firstMatch(raw);
      if (m != null) {
        return DateTime(int.parse(m[1]!), int.parse(m[2]!), int.parse(m[3]!), int.tryParse(m[4] ?? '') ?? 0, int.tryParse(m[5] ?? '') ?? 0);
      }
    }
    return e.startAt;
  }

  static String? _freq(EventRec e) {
    final rr = e.rrule;
    if (rr == null || rr.isEmpty) return null;
    for (final p in rr.split(';')) {
      if (p.startsWith('FREQ=')) return p.substring(5);
    }
    return null;
  }

  /// Lịch quan trọng có được bộ này xử lý không (lặp ngày/tuần của lịch thường vẫn đi đường cũ).
  static bool handles(EventRec e) {
    if (e.calendarType == CalendarKind.lunar) {
      final f = _freq(e);
      return f == null || f == 'YEARLY';
    }
    if (!e.isImportant) return false;
    final f = _freq(e);
    return f == null || f == 'YEARLY' || f == 'MONTHLY';
  }

  static int _lastDay(int y, int m) => DateTime(y, m + 1, 0).day;

  static DateTime _clamped(int y, int m, int d, DateTime t) {
    final norm = DateTime(y, m, 1);
    final day = d > _lastDay(norm.year, norm.month) ? _lastDay(norm.year, norm.month) : d;
    return DateTime(norm.year, norm.month, day, t.hour, t.minute);
  }

  /// Lần thứ [k] (k = 0 là ngày gốc). Null = kỳ đó không có (tháng nhuận bỏ qua / ngoài phạm vi âm lịch).
  static DateTime? _occ(EventRec e, int k, DateTime o, String? freq, LunarSpec? lunar) {
    if (k == 0) return o;
    if (lunar != null) {
      if (freq != 'YEARLY') return null;
      final y = lunar.year + k;
      if (!LunarCalendar.inRange(y)) return null;
      var leap = false;
      if (lunar.leap) {
        if (LunarCalendar.leapMonthOf(y) == lunar.month) {
          leap = true;
        } else if (lunar.leapPolicy != 'normal') {
          return null;
        }
      }
      final len = LunarCalendar.monthLength(lunar.month, y, leap: leap);
      if (len == null) return null;
      final s = LunarCalendar.toSolar(LunarDate(lunar.day > len ? len : lunar.day, lunar.month, y, leap: leap));
      return s == null ? null : DateTime(s.year, s.month, s.day, o.hour, o.minute);
    }
    return switch (freq) {
      'YEARLY' => _clamped(o.year + k, o.month, o.day, o),
      'MONTHLY' => _clamped(o.year, o.month + k, o.day, o),
      _ => null,
    };
  }

  static int _maxK(String? freq, LunarSpec? lunar, DateTime o) {
    if (freq == null) return 0;
    if (lunar != null) return LunarCalendar.maxYear - lunar.year;
    return freq == 'MONTHLY' ? 12 * 300 : 300;
  }

  /// Ước lượng chỉ số kỳ gần [day] (lùi 1–2 kỳ cho an toàn).
  static int _kNear(DateTime o, DateTime day, String? freq) {
    if (freq == null) return 0;
    final k = freq == 'MONTHLY' ? (day.year - o.year) * 12 + day.month - o.month - 1 : day.year - o.year - 1;
    return k < 0 ? 0 : k;
  }

  static DateTime? _until(EventRec e) => e.repeatUntil == null ? null : dateOf(e.repeatUntil!);

  /// Các lần diễn ra (giữ giờ gốc), tăng dần, bắt đầu từ ngày [fromDay] (theo ngày, bao gồm).
  static Iterable<DateTime> forward(EventRec e, DateTime fromDay) sync* {
    final o = origin(e);
    final freq = _freq(e);
    final lunar = e.calendarType == CalendarKind.lunar ? LunarSpec.parse(e.lunarDateJson) : null;
    final until = _until(e);
    final from = dateOf(fromDay);
    final maxK = _maxK(freq, lunar, o);
    var misses = 0;
    for (var k = _kNear(o, from, freq); k <= maxK; k++) {
      final d = _occ(e, k, o, freq, lunar);
      if (d == null) {
        if (++misses > 60) return;
        continue;
      }
      misses = 0;
      if (k > 0 && until != null && dateOf(d).isAfter(until)) return;
      if (!dateOf(d).isBefore(from)) yield d;
    }
  }

  /// Lần diễn ra gần nhất TRƯỚC ngày [beforeDay].
  static DateTime? previous(EventRec e, DateTime beforeDay) {
    final o = origin(e);
    final freq = _freq(e);
    final lunar = e.calendarType == CalendarKind.lunar ? LunarSpec.parse(e.lunarDateJson) : null;
    final until = _until(e);
    final before = dateOf(beforeDay);
    var k = freq == null ? 0 : _kNear(o, before, freq) + 3;
    final maxK = _maxK(freq, lunar, o);
    if (k > maxK) k = maxK;
    for (; k >= 0; k--) {
      final d = _occ(e, k, o, freq, lunar);
      if (d == null) continue;
      if (k > 0 && until != null && dateOf(d).isAfter(until)) continue;
      if (dateOf(d).isBefore(before)) return d;
    }
    return null;
  }

  /// Các lần diễn ra trong [from, to) — dùng cho lịch / nhắc / widget.
  static List<DateTime> occurrences(EventRec e, DateTime from, DateTime to) {
    if (_freq(e) == null) {
      final o = origin(e);
      return (!o.isBefore(from) && o.isBefore(to)) || _spans(e, o, from) ? [o] : const [];
    }
    final out = <DateTime>[];
    for (final d in forward(e, dateOf(from).subtract(const Duration(days: 1)))) {
      if (!d.isBefore(to)) break;
      if (!d.isBefore(from)) out.add(d);
      if (out.length > 1000) break;
    }
    return out;
  }

  static bool _spans(EventRec e, DateTime start, DateTime from) {
    final end = e.endAt;
    return end != null && start.isBefore(from) && end.isAfter(from);
  }

  static DateTime? next(EventRec e, DateTime today) => forward(e, today).firstOrNull;

  static Countdown countdown(EventRec e, DateTime today) {
    final t = dateOf(today);
    return Countdown(mode: e.countdownMode, next: next(e, t), last: previous(e, t), origin: dateOf(origin(e)), today: t);
  }

  /// Mô tả ngày gốc: "12/12/2026" hoặc "15/8 âm (= 25/09/2026)".
  static String originText(EventRec e, String Function(DateTime) fmt) {
    final o = origin(e);
    final l = e.calendarType == CalendarKind.lunar ? LunarSpec.parse(e.lunarDateJson) : null;
    if (l == null) return fmt(o);
    return '${l.day}/${l.month}${l.leap ? ' nhuận' : ''}/${l.year} âm (${fmt(o)})';
  }

  static String repeatText(EventRec e) {
    final lunar = e.calendarType == CalendarKind.lunar;
    return switch (_freq(e)) {
      'YEARLY' => lunar ? 'Hằng năm (âm lịch)' : 'Hằng năm',
      'MONTHLY' => 'Hằng tháng',
      null => 'Một lần',
      _ => 'Lặp lại',
    };
  }

  /// Danh sách ngày quan trọng (không gồm bản đã xoá), kèm trạng thái đếm, sắp theo ghim → ngày tiếp theo → Id.
  static List<(EventRec, Countdown)> list(LocalStore store, DateTime today, {Set<String> pinned = const {}}) {
    final items = [
      for (final e in store.all(E.events).map(EventRec.new))
        if (e.isImportant) (e, countdown(e, today)),
    ];
    int key(Countdown c) => c.next != null ? c.daysUntil! : 100000 + (c.daysSinceLast ?? 0);
    items.sort((a, b) {
      final pa = pinned.contains(a.$1.id) ? 0 : 1, pb = pinned.contains(b.$1.id) ? 0 : 1;
      if (pa != pb) return pa - pb;
      final k = key(a.$2).compareTo(key(b.$2));
      return k != 0 ? k : a.$1.id.compareTo(b.$1.id);
    });
    return items;
  }
}

/// Cấu hình CÁ NHÂN cho ngày quan trọng (lưu trong AppSettings.menuLayoutJson['importantDates'] của từng người dùng):
/// ghim, sự kiện cho widget, ẩn nội dung trên thông báo / widget. Ghim của người này không đổi ghim của người cùng lịch chung.
class ImportantPrefs {
  const ImportantPrefs({this.pinned = const {}, this.widgetEventId, this.privateNotify = false, this.privateWidget = false});
  final Set<String> pinned;

  /// null = tự chọn ngày gần nhất.
  final String? widgetEventId;
  final bool privateNotify;
  final bool privateWidget;

  static const key = 'importantDates';

  factory ImportantPrefs.of(LocalStore store) {
    try {
      final raw = (jsonDecode(store.all(E.appSettings).firstOrNull?['menuLayoutJson'] as String? ?? '{}') as Map)[key];
      if (raw is! Map) return const ImportantPrefs();
      return ImportantPrefs(
        pinned: ((raw['pinned'] as List?) ?? const []).whereType<String>().toSet(),
        widgetEventId: raw['widgetEventId'] as String?,
        privateNotify: raw['privateNotify'] == true,
        privateWidget: raw['privateWidget'] == true,
      );
    } catch (_) {
      return const ImportantPrefs();
    }
  }

  ImportantPrefs copyWith({Set<String>? pinned, String? widgetEventId, bool clearWidget = false, bool? privateNotify, bool? privateWidget}) => ImportantPrefs(
    pinned: pinned ?? this.pinned,
    widgetEventId: clearWidget ? null : (widgetEventId ?? this.widgetEventId),
    privateNotify: privateNotify ?? this.privateNotify,
    privateWidget: privateWidget ?? this.privateWidget,
  );

  ImportantPrefs togglePin(String id) => copyWith(pinned: pinned.contains(id) ? ({...pinned}..remove(id)) : {...pinned, id});

  /// Lưu, giữ nguyên các khoá khác của menuLayoutJson (menu, trang chủ, tài sản ròng…).
  void save(LocalStore store) {
    final s = store.all(E.appSettings).firstOrNull ?? {};
    Map<String, dynamic> data;
    try {
      data = Map<String, dynamic>.from(jsonDecode(s['menuLayoutJson'] as String? ?? '{}') as Map);
    } catch (_) {
      data = {};
    }
    data[key] = {'pinned': pinned.toList(), 'widgetEventId': widgetEventId, 'privateNotify': privateNotify, 'privateWidget': privateWidget};
    store.put(E.appSettings, {...s, 'menuLayoutJson': jsonEncode(data)});
  }
}

/// Nhắc cho ngày quan trọng — tính thuần (không gọi plugin) để test được: trả danh sách (thời điểm, Id ổn định, Event).
class ImportantReminders {
  ImportantReminders._();

  /// FNV-1a 32-bit: ổn định giữa các lần chạy (String.hashCode thì không bảo đảm).
  static int _fnv(String s) {
    var h = 0x811c9dc5;
    for (final c in utf8.encode(s)) {
      h ^= c;
      h = (h * 0x01000193) & 0xffffffff;
    }
    return h;
  }

  /// Vùng Id riêng 800000–889999, theo Event + ngày diễn ra + số ngày nhắc trước.
  static int idFor(String eventId, DateTime occurrence, int offsetDays) {
    final d = '${occurrence.year}-${occurrence.month}-${occurrence.day}';
    return 800000 + _fnv('$eventId|$d|$offsetDays') % 90000;
  }

  /// Các nhắc tương lai trong [window] tới, gần nhất trước, tối đa [limit]. Trùng thời điểm trong cùng Event → giữ 1.
  /// Nhắc riêng (reminderOffsetsJson) thay cho nhắc cũ (remindBeforeMinutes) khi có; null = để bộ nhắc lịch thường lo.
  static List<({DateTime at, int id, EventRec event, DateTime occurrence, int offset})> plan(
    Iterable<EventRec> events,
    DateTime now, {
    Duration window = const Duration(days: 45),
    int limit = 15,
  }) {
    final out = <({DateTime at, int id, EventRec event, DateTime occurrence, int offset})>[];
    final ids = <int>{};
    for (final e in events) {
      if (!e.isImportant) continue;
      final spec = ReminderSpec.parse(e.reminderOffsetsJson);
      if (spec == null || spec.days.isEmpty) continue;
      final maxOffset = spec.days.last;
      final seen = <DateTime>{};
      for (final o in ImportantDates.forward(e, now)) {
        final day = ImportantDates.dateOf(o);
        if (day.isAfter(now.add(window).add(Duration(days: maxOffset)))) break;
        for (final off in spec.days) {
          final d = day.subtract(Duration(days: off));
          final at = DateTime(d.year, d.month, d.day, spec.hour, spec.minute);
          if (!at.isAfter(now) || at.isAfter(now.add(window)) || !seen.add(at)) continue;
          var id = idFor(e.id, day, off);
          while (ids.contains(id)) {
            id = 800000 + (id - 800000 + 1) % 90000; // tránh trùng Id hiếm gặp
          }
          ids.add(id);
          out.add((at: at, id: id, event: e, occurrence: day, offset: off));
        }
      }
    }
    out.sort((a, b) => a.at.compareTo(b.at));
    return out.take(limit).toList();
  }

  static String body(int offset, DateTime occurrence, String Function(DateTime) fmt) =>
      offset == 0 ? 'Hôm nay · ${fmt(occurrence)}' : 'Còn $offset ngày · ${fmt(occurrence)}';
}
