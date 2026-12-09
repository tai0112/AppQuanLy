import 'dart:convert';
import 'dart:math' as math;

import 'local_store.dart';

/// Ngày âm lịch Việt Nam. [leap] = tháng nhuận.
class LunarDate {
  const LunarDate(this.day, this.month, this.year, {this.leap = false});
  final int day, month, year;
  final bool leap;

  @override
  bool operator ==(Object other) => other is LunarDate && other.day == day && other.month == month && other.year == year && other.leap == leap;

  @override
  int get hashCode => Object.hash(day, month, year, leap);

  @override
  String toString() => '$day/$month${leap ? ' nhuận' : ''}/$year';
}

/// Âm lịch Việt Nam theo thuật toán thiên văn của Hồ Ngọc Đức (công bố tự do, dùng rộng rãi cho lịch Việt Nam),
/// luôn tính theo múi giờ UTC+7 — không theo lịch Trung Quốc (UTC+8) hay múi giờ của máy.
/// Phạm vi hỗ trợ [minYear]–[maxYear]; ngoài phạm vi trả null / báo lỗi, không đoán ngày.
class LunarCalendar {
  LunarCalendar._();

  static const minYear = 1900, maxYear = 2100;
  static const _tz = 7.0;

  static bool inRange(int year) => year >= minYear && year <= maxYear;

  static int _int(double d) => d.floor();

  static int _jdFromDate(int dd, int mm, int yy) {
    final a = (14 - mm) ~/ 12;
    final y = yy + 4800 - a;
    final m = mm + 12 * a - 3;
    var jd = dd + (153 * m + 2) ~/ 5 + 365 * y + y ~/ 4 - y ~/ 100 + y ~/ 400 - 32045;
    if (jd < 2299161) jd = dd + (153 * m + 2) ~/ 5 + 365 * y + y ~/ 4 - 32083;
    return jd;
  }

  static DateTime _jdToDate(int jd) {
    int b, c;
    if (jd > 2299160) {
      final a = jd + 32044;
      b = (4 * a + 3) ~/ 146097;
      c = a - (b * 146097) ~/ 4;
    } else {
      b = 0;
      c = jd + 32082;
    }
    final d = (4 * c + 3) ~/ 1461;
    final e = c - (1461 * d) ~/ 4;
    final m = (5 * e + 2) ~/ 153;
    final day = e - (153 * m + 2) ~/ 5 + 1;
    final month = m + 3 - 12 * (m ~/ 10);
    final year = b * 100 + d - 4800 + m ~/ 10;
    return DateTime(year, month, day);
  }

  static double _newMoon(int k) {
    final t = k / 1236.85, t2 = t * t, t3 = t2 * t;
    const dr = math.pi / 180;
    var jd1 = 2415020.75933 + 29.53058868 * k + 0.0001178 * t2 - 0.000000155 * t3;
    jd1 += 0.00033 * math.sin((166.56 + 132.87 * t - 0.009173 * t2) * dr);
    final m = 359.2242 + 29.10535608 * k - 0.0000333 * t2 - 0.00000347 * t3;
    final mpr = 306.0253 + 385.81691806 * k + 0.0107306 * t2 + 0.00001236 * t3;
    final f = 21.2964 + 390.67050646 * k - 0.0016528 * t2 - 0.00000239 * t3;
    var c1 = (0.1734 - 0.000393 * t) * math.sin(m * dr) + 0.0021 * math.sin(2 * dr * m);
    c1 = c1 - 0.4068 * math.sin(mpr * dr) + 0.0161 * math.sin(dr * 2 * mpr);
    c1 = c1 - 0.0004 * math.sin(dr * 3 * mpr);
    c1 = c1 + 0.0104 * math.sin(dr * 2 * f) - 0.0051 * math.sin(dr * (m + mpr));
    c1 = c1 - 0.0074 * math.sin(dr * (m - mpr)) + 0.0004 * math.sin(dr * (2 * f + m));
    c1 = c1 - 0.0004 * math.sin(dr * (2 * f - m)) - 0.0006 * math.sin(dr * (2 * f + mpr));
    c1 = c1 + 0.0010 * math.sin(dr * (2 * f - mpr)) + 0.0005 * math.sin(dr * (2 * mpr + m));
    final deltat = t < -11
        ? 0.001 + 0.000839 * t + 0.0002261 * t2 - 0.00000845 * t3 - 0.000000081 * t * t3
        : -0.000278 + 0.000265 * t + 0.000262 * t2;
    return jd1 + c1 - deltat;
  }

  static double _sunLongitude(double jdn) {
    final t = (jdn - 2451545.0) / 36525, t2 = t * t;
    const dr = math.pi / 180;
    final m = 357.52910 + 35999.05030 * t - 0.0001559 * t2 - 0.00000048 * t * t2;
    final l0 = 280.46645 + 36000.76983 * t + 0.0003032 * t2;
    var dl = (1.914600 - 0.004817 * t - 0.000014 * t2) * math.sin(dr * m);
    dl = dl + (0.019993 - 0.000101 * t) * math.sin(dr * 2 * m) + 0.000290 * math.sin(dr * 3 * m);
    var l = (l0 + dl) * dr;
    l = l - math.pi * 2 * _int(l / (math.pi * 2));
    return l;
  }

  static int _sunLong(int dayNumber) => _int(_sunLongitude(dayNumber - 0.5 - _tz / 24) / math.pi * 6);
  static int _newMoonDay(int k) => _int(_newMoon(k) + 0.5 + _tz / 24);

  static int _month11(int yy) {
    final off = _jdFromDate(31, 12, yy) - 2415021;
    final k = _int(off / 29.530588853);
    var nm = _newMoonDay(k);
    if (_sunLong(nm) >= 9) nm = _newMoonDay(k - 1);
    return nm;
  }

  static int _leapOffset(int a11) {
    final k = _int((a11 - 2415021.076998695) / 29.530588853 + 0.5);
    var i = 1;
    var arc = _sunLong(_newMoonDay(k + i));
    int last;
    do {
      last = arc;
      i++;
      arc = _sunLong(_newMoonDay(k + i));
    } while (arc != last && i < 14);
    return i - 1;
  }

  /// Dương → âm. Null khi ngoài phạm vi hỗ trợ.
  static LunarDate? fromSolar(DateTime d) {
    if (!inRange(d.year)) return null;
    final dayNumber = _jdFromDate(d.day, d.month, d.year);
    final k = _int((dayNumber - 2415021.076998695) / 29.530588853);
    var monthStart = _newMoonDay(k + 1);
    if (monthStart > dayNumber) monthStart = _newMoonDay(k);
    var a11 = _month11(d.year);
    var b11 = a11;
    int lunarYear;
    if (a11 >= monthStart) {
      lunarYear = d.year;
      a11 = _month11(d.year - 1);
    } else {
      lunarYear = d.year + 1;
      b11 = _month11(d.year + 1);
    }
    final lunarDay = dayNumber - monthStart + 1;
    final diff = _int((monthStart - a11) / 29);
    var leap = false;
    var lunarMonth = diff + 11;
    if (b11 - a11 > 365) {
      final leapDiff = _leapOffset(a11);
      if (diff >= leapDiff) {
        lunarMonth = diff + 10;
        if (diff == leapDiff) leap = true;
      }
    }
    if (lunarMonth > 12) lunarMonth -= 12;
    if (lunarMonth >= 11 && diff < 4) lunarYear -= 1;
    return LunarDate(lunarDay, lunarMonth, lunarYear, leap: leap);
  }

  /// Ngày dương của mùng 1 tháng âm (null = tháng nhuận không tồn tại / ngoài phạm vi).
  static int? _monthStartJd(int month, int year, bool leap) {
    if (month < 1 || month > 12 || !inRange(year)) return null;
    int a11, b11;
    if (month < 11) {
      a11 = _month11(year - 1);
      b11 = _month11(year);
    } else {
      a11 = _month11(year);
      b11 = _month11(year + 1);
    }
    final k = _int(0.5 + (a11 - 2415021.076998695) / 29.530588853);
    var off = month - 11;
    if (off < 0) off += 12;
    if (b11 - a11 > 365) {
      final leapOff = _leapOffset(a11);
      var leapMonth = leapOff - 2;
      if (leapMonth < 0) leapMonth += 12;
      if (leap && month != leapMonth) return null;
      if (leap || off >= leapOff) off += 1;
    } else if (leap) {
      return null;
    }
    return _newMoonDay(k + off);
  }

  /// Số ngày của tháng âm (29 hoặc 30); null nếu tháng không tồn tại.
  static int? monthLength(int month, int year, {bool leap = false}) {
    final start = _monthStartJd(month, year, leap);
    if (start == null) return null;
    final d30 = fromSolar(_jdToDate(start + 29));
    return d30 != null && d30.day == 30 ? 30 : 29;
  }

  /// Tháng nhuận của năm âm [year] (1–12), null nếu năm không nhuận.
  static int? leapMonthOf(int year) {
    for (var m = 1; m <= 12; m++) {
      if (_monthStartJd(m, year, true) != null) return m;
    }
    return null;
  }

  /// Âm → dương. Null khi ngày không tồn tại (tháng nhuận sai, ngày 30 ở tháng thiếu) hoặc ngoài phạm vi.
  static DateTime? toSolar(LunarDate l) {
    if (l.day < 1 || l.day > 30) return null;
    final start = _monthStartJd(l.month, l.year, l.leap);
    if (start == null) return null;
    if (l.day == 30 && monthLength(l.month, l.year, leap: l.leap) != 30) return null;
    return _jdToDate(start + l.day - 1);
  }

  static final Map<int, LunarDate?> _cache = {};

  /// Dương → âm có cache giới hạn (tối đa 400 ngày) để lưới tháng/tuần không tính lại mỗi khung hình.
  static LunarDate? fromSolarCached(DateTime d) {
    final key = d.year * 10000 + d.month * 100 + d.day;
    if (_cache.containsKey(key)) return _cache[key];
    final res = fromSolar(d);
    if (_cache.length >= 400) _cache.remove(_cache.keys.first);
    _cache[key] = res;
    return res;
  }

  /// Nhãn ngắn trong ô lịch: mùng 1 hiện `1/tháng`, tháng nhuận thêm `N`, ngày thường hiện số ngày.
  static String shortLabel(DateTime d) {
    final l = fromSolarCached(d);
    if (l == null) return '';
    final leap = l.leap ? 'N' : '';
    return l.day == 1 ? '1/${l.month}$leap' : '${l.day}$leap';
  }

  /// Nhãn đầy đủ ở tiêu đề ngày: `Mùng 1/11 ÂL` hoặc `15/11 nhuận ÂL`.
  static String fullLabel(DateTime d) {
    final l = fromSolarCached(d);
    if (l == null) return '';
    final prefix = l.day <= 10 ? 'Mùng ' : '';
    return '$prefix${l.day}/${l.month}${l.leap ? ' nhuận' : ''} ÂL';
  }
}

/// Tuỳ chọn hiển thị âm lịch (lưu cục bộ trên máy, giữ nguyên khoá lạ).
class LunarPrefs {
  const LunarPrefs({
    this.showSchedule = true,
    this.showTx = false,
    this.showHome = true,
    this.extra = const {},
  });

  final bool showSchedule;
  final bool showTx;
  final bool showHome;
  final Map<String, dynamic> extra;

  static const metaKey = 'lunarPrefs';
  static final Set<void Function(LocalStore store, LunarPrefs prefs)> _listeners = {};

  static void addListener(void Function(LocalStore store, LunarPrefs prefs) fn) => _listeners.add(fn);
  static void removeListener(void Function(LocalStore store, LunarPrefs prefs) fn) => _listeners.remove(fn);

  static LunarPrefs of(LocalStore store) {
    final raw = store.meta(metaKey);
    if (raw == null || raw.isEmpty) return const LunarPrefs();
    try {
      final m = jsonDecode(raw);
      if (m is! Map) return const LunarPrefs();
      return LunarPrefs(
        showSchedule: m['showSchedule'] != false,
        showTx: m['showTx'] == true,
        showHome: m['showHome'] != false,
        extra: {
          for (final e in m.entries)
            if (e.key is String && e.key != 'showSchedule' && e.key != 'showTx' && e.key != 'showHome') e.key as String: e.value,
        },
      );
    } catch (_) {
      return const LunarPrefs();
    }
  }

  LunarPrefs copyWith({bool? showSchedule, bool? showTx, bool? showHome}) => LunarPrefs(
    showSchedule: showSchedule ?? this.showSchedule,
    showTx: showTx ?? this.showTx,
    showHome: showHome ?? this.showHome,
    extra: extra,
  );

  void save(LocalStore store) {
    store.setMeta(metaKey, jsonEncode({...extra, 'showSchedule': showSchedule, 'showTx': showTx, 'showHome': showHome}));
    for (final fn in _listeners.toList()) {
      fn(store, this);
    }
  }

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is LunarPrefs &&
          other.showSchedule == showSchedule &&
          other.showTx == showTx &&
          other.showHome == showHome &&
          jsonEncode(other.extra) == jsonEncode(extra);

  @override
  int get hashCode => Object.hash(showSchedule, showTx, showHome, jsonEncode(extra));
}
