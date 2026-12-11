import 'dart:convert';

import 'local_store.dart';
import 'lunar.dart';

/// Lớp ngày lễ / ngày nghỉ trên lịch: chỉ là lớp phủ hiển thị — không tạo sự kiện, giao dịch, nhắc nhở hay thông báo,
/// không ảnh hưởng tổng thu chi, bộ lọc, kỳ tài chính.
///
/// Lưu trong CaiDat.CauHinhThoiGianJson → khoá "holidays" (đồng bộ giữa các máy như cấu hình lịch khác, giữ khoá lạ).
/// Ngày là NGÀY DÂN SỰ (DateTime(y, m, d) giờ máy, không qua UTC) → đổi múi giờ không lệch ngày.
///
/// Chính sách:
/// - Ngày 29/2 dương lặp hằng năm: chỉ có ở năm nhuận, KHÔNG tự dời sang 28/2 hay 1/3.
/// - Âm lịch tháng thường (mặc định) chỉ khớp tháng thường; "tháng nhuận" phải chọn rõ và chỉ có ở năm có tháng nhuận đó.
/// - Ngày 30 âm ở tháng thiếu: năm đó không có (không tự dời).
/// - Âm lịch ngoài phạm vi [LunarCalendar.minYear]–[LunarCalendar.maxYear]: không tính, báo giới hạn (không đoán).
/// - Khoảng nhiều ngày tính cả hai đầu, có thể qua tháng / qua năm.
/// - Không suy diễn ngày nghỉ bù hay số ngày nghỉ Tết: chỉ hiển thị đúng quy tắc người dùng / bộ mẫu khai báo.
class HolidayKind {
  static const holiday = 'holiday'; // mốc ngày lễ
  static const official = 'official'; // ngày nghỉ chính thức (theo công bố)
  static const compensatory = 'compensatory'; // nghỉ bù
  static const personal = 'personal'; // ngày nghỉ riêng
  static const all = [holiday, official, compensatory, personal];

  static String label(String k) => switch (k) {
    official => 'Nghỉ chính thức',
    compensatory => 'Nghỉ bù',
    personal => 'Nghỉ riêng',
    _ => 'Ngày lễ',
  };
}

class HolidayRule {
  const HolidayRule({
    required this.id,
    required this.name,
    this.kind = HolidayKind.holiday,
    this.lunar = false,
    required this.month,
    required this.day,
    this.leap = false,
    this.year,
    this.days = 1,
    this.enabled = true,
    this.color,
    this.source,
  });

  /// ID ổn định: bộ mẫu "vn.*", tự thêm "c.*".
  final String id;
  final String name;
  final String kind;
  final bool lunar;
  final int month, day;

  /// Tháng nhuận (chỉ với âm lịch).
  final bool leap;

  /// null = lặp hằng năm; có giá trị = chỉ năm đó (năm dương, hoặc năm âm nếu [lunar]).
  final int? year;

  /// Số ngày liên tiếp (≥ 1), tính cả ngày bắt đầu.
  final int days;
  final bool enabled;

  /// Màu riêng '#RRGGBB' (null = theo màu lớp ngày lễ).
  final String? color;

  /// Nguồn / căn cứ (bộ mẫu).
  final String? source;

  bool get repeats => year == null;

  static HolidayRule? fromJson(Object? raw) {
    if (raw is! Map) return null;
    final id = raw['id'], name = raw['name'], m = raw['month'], d = raw['day'];
    if (id is! String || id.isEmpty || name is! String || m is! num || d is! num) return null;
    final month = m.toInt(), day = d.toInt();
    if (month < 1 || month > 12 || day < 1 || day > (raw['lunar'] == true ? 30 : 31)) return null;
    return HolidayRule(
      id: id,
      name: name,
      kind: HolidayKind.all.contains(raw['kind']) ? raw['kind'] as String : HolidayKind.holiday,
      lunar: raw['lunar'] == true,
      month: month,
      day: day,
      leap: raw['lunar'] == true && raw['leap'] == true,
      year: raw['year'] is num ? (raw['year'] as num).toInt() : null,
      days: raw['days'] is num ? (raw['days'] as num).toInt().clamp(1, 60) : 1,
      enabled: raw['enabled'] != false,
      color: raw['color'] is String ? raw['color'] as String : null,
      source: raw['source'] is String ? raw['source'] as String : null,
    );
  }

  Map<String, dynamic> toJson() => {
    'id': id,
    'name': name,
    'kind': kind,
    'lunar': lunar,
    'month': month,
    'day': day,
    if (leap) 'leap': true,
    'year': ?year,
    'days': days,
    'enabled': enabled,
    'color': ?color,
  };

  HolidayRule copyWith({String? name, String? kind, bool? enabled, Object? color = _keep}) => HolidayRule(
    id: id,
    name: name ?? this.name,
    kind: kind ?? this.kind,
    lunar: lunar,
    month: month,
    day: day,
    leap: leap,
    year: year,
    days: days,
    enabled: enabled ?? this.enabled,
    color: color == _keep ? this.color : color as String?,
    source: source,
  );

  /// "1/1 âm lịch · hằng năm · 3 ngày"
  String describe() => [
    '$day/$month${lunar ? (leap ? ' nhuận âm lịch' : ' âm lịch') : ''}${year != null ? '/$year' : ''}',
    if (repeats) 'hằng năm',
    if (days > 1) '$days ngày',
  ].join(' · ');
}

const _keep = Object();

/// Bộ mốc ngày lễ Việt Nam (chỉ MỐC NGÀY, không phải lịch nghỉ chính thức từng năm — số ngày nghỉ Tết / Quốc khánh và
/// nghỉ bù do cơ quan có thẩm quyền công bố hằng năm; ứng dụng không tự suy diễn, người dùng tự thêm khi đã có công bố).
class HolidayCatalog {
  static const vnSource = 'Bộ luật Lao động 2019, Điều 112 (các ngày lễ, Tết)';
  static const vnVersion = 1;
  static const vn = <HolidayRule>[
    HolidayRule(id: 'vn.newyear', name: 'Tết Dương lịch', month: 1, day: 1, source: vnSource),
    HolidayRule(id: 'vn.tet', name: 'Tết Nguyên đán', lunar: true, month: 1, day: 1, source: vnSource),
    HolidayRule(id: 'vn.hungking', name: 'Giỗ Tổ Hùng Vương', lunar: true, month: 3, day: 10, source: vnSource),
    HolidayRule(id: 'vn.reunification', name: 'Giải phóng miền Nam, thống nhất đất nước', month: 4, day: 30, source: vnSource),
    HolidayRule(id: 'vn.labour', name: 'Quốc tế Lao động', month: 5, day: 1, source: vnSource),
    HolidayRule(id: 'vn.national', name: 'Quốc khánh', month: 9, day: 2, source: vnSource),
  ];
}

/// Cấu hình lớp ngày lễ. Mặc định TẮT (người dùng nâng cấp không thấy gì đổi cho tới khi bật).
class HolidayPrefs {
  const HolidayPrefs({
    this.presetVn = false,
    this.showTx = true,
    this.showSchedule = true,
    this.showStats = true,
    this.color = 'auto',
    this.defaultPanel = panelRecent,
    this.custom = const [],
    this.overrides = const {},
    this.extra = const {},
  });

  static const panelRecent = 'recent', panelHolidays = 'holidays';

  /// Bật bộ mốc lễ Việt Nam.
  final bool presetVn;

  /// Hiện lớp ngày lễ trên từng lịch (độc lập).
  final bool showTx, showSchedule, showStats;

  /// Màu đánh dấu: 'auto' (theo giao diện) hoặc '#RRGGBB'.
  final String color;

  /// Phần dưới lịch giao dịch mặc định: 'recent' | 'holidays'.
  final String defaultPanel;

  /// Ngày tự thêm (giữ cả khi tắt bộ mẫu).
  final List<HolidayRule> custom;

  /// Ghi đè bộ mẫu theo ID (không sửa bản gốc): {enabled, name, color}.
  final Map<String, Map<String, dynamic>> overrides;

  /// Khoá lạ của bản mới hơn — giữ nguyên khi ghi.
  final Map<String, dynamic> extra;

  static const defaults = HolidayPrefs();
  static const _known = {'presetVn', 'showTx', 'showSchedule', 'showStats', 'color', 'defaultPanel', 'custom', 'overrides', 'version'};

  bool get anyActive => (presetVn && presetRules.any((r) => r.enabled)) || custom.any((r) => r.enabled);

  /// Bộ mẫu sau khi áp ghi đè.
  List<HolidayRule> get presetRules => [
    for (final r in HolidayCatalog.vn)
      if (overrides[r.id] case final o?)
        r.copyWith(
          enabled: o['enabled'] != false,
          name: o['name'] is String && (o['name'] as String).trim().isNotEmpty ? o['name'] as String : null,
          color: o['color'] is String ? o['color'] as String : r.color,
        )
      else
        r,
  ];

  /// Mọi quy tắc đang có hiệu lực (bộ mẫu nếu bật + tự thêm), đã bỏ quy tắc tắt.
  List<HolidayRule> get activeRules => [if (presetVn) ...presetRules.where((r) => r.enabled), ...custom.where((r) => r.enabled)];

  static Map<String, dynamic> _root(LocalStore store) {
    final raw = store.all(E.appSettings).firstOrNull?['timeConfigJson'] as String?;
    if (raw == null) return {};
    try {
      final m = jsonDecode(raw);
      return m is Map<String, dynamic> ? m : {};
    } catch (_) {
      return {};
    }
  }

  factory HolidayPrefs.of(LocalStore store) => HolidayPrefs.fromJson(_root(store)['holidays']);

  factory HolidayPrefs.fromJson(Object? raw) {
    if (raw is! Map) return defaults;
    final over = <String, Map<String, dynamic>>{};
    if (raw['overrides'] is Map) {
      for (final e in (raw['overrides'] as Map).entries) {
        if (e.key is String && e.value is Map) over[e.key as String] = Map<String, dynamic>.from(e.value as Map);
      }
    }
    final seen = <String>{};
    return HolidayPrefs(
      presetVn: raw['presetVn'] == true,
      showTx: raw['showTx'] != false,
      showSchedule: raw['showSchedule'] != false,
      showStats: raw['showStats'] != false,
      color: raw['color'] is String ? raw['color'] as String : 'auto',
      defaultPanel: raw['defaultPanel'] == panelHolidays ? panelHolidays : panelRecent,
      custom: [
        if (raw['custom'] is List)
          for (final x in raw['custom'] as List)
            if (HolidayRule.fromJson(x) case final r? when !r.id.startsWith('vn.') && seen.add(r.id)) r,
      ],
      overrides: over,
      extra: {
        for (final e in raw.entries)
          if (e.key is String && !_known.contains(e.key)) e.key as String: e.value,
      },
    );
  }

  Map<String, dynamic> toJson() => {
    ...extra,
    'version': 1,
    'presetVn': presetVn,
    'showTx': showTx,
    'showSchedule': showSchedule,
    'showStats': showStats,
    'color': color,
    'defaultPanel': defaultPanel,
    'custom': [for (final r in custom) r.toJson()],
    if (overrides.isNotEmpty) 'overrides': overrides,
  };

  HolidayPrefs copyWith({
    bool? presetVn,
    bool? showTx,
    bool? showSchedule,
    bool? showStats,
    String? color,
    String? defaultPanel,
    List<HolidayRule>? custom,
    Map<String, Map<String, dynamic>>? overrides,
  }) => HolidayPrefs(
    presetVn: presetVn ?? this.presetVn,
    showTx: showTx ?? this.showTx,
    showSchedule: showSchedule ?? this.showSchedule,
    showStats: showStats ?? this.showStats,
    color: color ?? this.color,
    defaultPanel: defaultPanel ?? this.defaultPanel,
    custom: custom ?? this.custom,
    overrides: overrides ?? this.overrides,
    extra: extra,
  );

  /// Ghi vào timeConfigJson, giữ nguyên mọi khoá khác (calendar, nhắc nhở, khoá lạ…).
  void save(LocalStore store) {
    final s = store.all(E.appSettings).firstOrNull ?? {};
    final root = _root(store)..['holidays'] = toJson();
    store.put(E.appSettings, {...s, 'timeConfigJson': jsonEncode(root)});
  }
}

/// Một lần xuất hiện của ngày lễ trên một ngày cụ thể.
class HolidayOccurrence {
  const HolidayOccurrence({required this.rule, required this.date, required this.start, required this.index});
  final HolidayRule rule;

  /// Ngày dân sự của lần này.
  final DateTime date;

  /// Ngày bắt đầu đợt (khoảng nhiều ngày).
  final DateTime start;

  /// Ngày thứ mấy trong đợt (0-based).
  final int index;

  /// ID ổn định theo quy tắc + ngày bắt đầu + vị trí.
  String get id => '${rule.id}@${_ymd(start)}#$index';
  String get name => rule.name;
  String get kind => rule.kind;
  int get totalDays => rule.days;

  /// "Tết Nguyên đán (ngày 2/3)"
  String get label => rule.days > 1 ? '${rule.name} (ngày ${index + 1}/${rule.days})' : rule.name;
}

String _ymd(DateTime d) => '${d.year.toString().padLeft(4, '0')}-${d.month.toString().padLeft(2, '0')}-${d.day.toString().padLeft(2, '0')}';

/// Kết quả tra cứu một khoảng ngày.
class HolidayRange {
  const HolidayRange(this.byDay, {this.lunarOutOfRange = false});

  /// Ngày dân sự → các lần xuất hiện (giữ thứ tự quy tắc, không trùng ID).
  final Map<DateTime, List<HolidayOccurrence>> byDay;

  /// Có quy tắc âm lịch rơi vào năm ngoài phạm vi hỗ trợ (không tính được).
  final bool lunarOutOfRange;

  static const empty = HolidayRange({});

  List<HolidayOccurrence> on(DateTime d) => byDay[DateTime(d.year, d.month, d.day)] ?? const [];
  bool get isEmpty => byDay.isEmpty;

  /// Theo thứ tự ngày.
  List<MapEntry<DateTime, List<HolidayOccurrence>>> get sorted => byDay.entries.toList()..sort((a, b) => a.key.compareTo(b.key));
}

/// Tra cứu thuần (không I/O): quy tắc → các ngày trong [from, to). Có nhớ kết quả theo (quy tắc, khoảng).
class HolidayResolver {
  static final _memo = <String, HolidayRange>{};

  static HolidayRange range(List<HolidayRule> rules, DateTime from, DateTime to) {
    if (rules.isEmpty) return HolidayRange.empty;
    final f = DateTime(from.year, from.month, from.day), t = DateTime(to.year, to.month, to.day);
    if (!t.isAfter(f)) return HolidayRange.empty;
    final key = '${jsonEncode([for (final r in rules) r.toJson()])}|${_ymd(f)}|${_ymd(t)}';
    final hit = _memo[key];
    if (hit != null) return hit;
    if (_memo.length > 64) _memo.clear();
    return _memo[key] = _compute(rules, f, t);
  }

  /// Một tháng dương lịch (gồm cả các ngày đệm đầu / cuối lưới lịch nếu cần: truyền khoảng rộng hơn qua [range]).
  static HolidayRange month(List<HolidayRule> rules, DateTime month) => range(rules, DateTime(month.year, month.month), DateTime(month.year, month.month + 1));

  /// Ba dịp gần nhất trong 90 ngày tới, kể cả hôm nay. Mỗi đợt nhiều ngày
  /// chỉ lấy ngày đầu tiên còn trong khoảng để có thể mở chi tiết ngày đó.
  static List<HolidayOccurrence> upcoming(List<HolidayRule> rules, DateTime today) {
    final days = range(rules, today, DateTime(today.year, today.month, today.day + 91));
    final seen = <(String, DateTime)>{};
    return days.sorted
        .expand((entry) => entry.value)
        .where((occ) => seen.add((occ.rule.id, occ.start)))
        .take(3)
        .toList();
  }

  static HolidayRange _compute(List<HolidayRule> rules, DateTime f, DateTime t) {
    final out = <DateTime, List<HolidayOccurrence>>{};
    final seen = <String>{};
    var outOfRange = false;
    // Đợt bắt đầu năm trước vẫn có thể kéo sang khoảng này (khoảng nhiều ngày, tháng Chạp âm rơi vào tháng 1-2 dương).
    final years = [for (var y = f.year - 1; y <= t.year; y++) y];
    for (final r in rules) {
      if (!r.enabled) continue;
      for (final y in r.repeats ? years : [r.year!]) {
        DateTime? start;
        if (r.lunar) {
          if (!LunarCalendar.inRange(y)) {
            // Chỉ báo khi năm đó thực sự chạm khoảng đang xem (năm âm y ≈ năm dương y / y+1)
            if (y >= f.year - 1 && y <= t.year) outOfRange = true;
            continue;
          }
          start = LunarCalendar.toSolar(LunarDate(r.day, r.month, y, leap: r.leap));
        } else {
          final d = DateTime(y, r.month, r.day);
          start = d.month == r.month ? d : null; // 29/2 năm không nhuận, 31/4… → không có (không tự dời)
        }
        if (start == null) continue;
        for (var i = 0; i < r.days; i++) {
          final d = DateTime(start.year, start.month, start.day + i);
          if (d.isBefore(f) || !d.isBefore(t)) continue;
          final o = HolidayOccurrence(rule: r, date: d, start: start, index: i);
          if (!seen.add(o.id)) continue;
          out.putIfAbsent(d, () => []).add(o);
        }
      }
    }
    return HolidayRange(out, lunarOutOfRange: outOfRange);
  }
}
