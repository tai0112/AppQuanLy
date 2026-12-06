import 'dart:convert';

import 'local_store.dart';

/// Cấu hình thời gian của từng người dùng (lưu trong CaiDat.CauHinhThoiGianJson, đồng bộ giữa các máy).
/// Không có hằng số thời gian cố định trong giao diện: mọi giá trị đọc từ đây.
class TimeConfig {
  TimeConfig({
    required this.remindOptions,
    required this.defaultRemind,
    required this.itemRemindMinutes,
    required this.dayStartHour,
    required this.dayEndHour,
    required this.snapMinutes,
    required this.defaultActivityMinutes,
    required this.firstDayOfWeek,
    this.rangeMode = ScheduleRangeMode.priority,
  });

  /// Các mốc "nhắc trước" (phút) hiện khi chọn nhắc nhở.
  final List<int> remindOptions;

  /// Nhắc mặc định cho lịch trình mới (null = không nhắc).
  final int? defaultRemind;

  /// Nhắc trước bao nhiêu phút cho từng hoạt động theo giờ (null = không nhắc).
  final int? itemRemindMinutes;

  /// "Giờ ưu tiên": khung giờ hiển thị gọn trên timeline (KHÔNG giới hạn giờ được tạo/sửa lịch — mọi ngày hợp lệ 00:00–23:59).
  /// Giữ nguyên giá trị đã lưu (kể cả khi hỏng); giao diện dùng [priorityStartHour]/[priorityEndHour] đã kiểm tra.
  final int dayStartHour;
  final int dayEndHour;

  /// Chế độ trục giờ: [ScheduleRangeMode.priority] (gọn theo giờ ưu tiên) hoặc [ScheduleRangeMode.full] (00–24).
  final String rangeMode;

  bool get fullDay => rangeMode == ScheduleRangeMode.full;

  /// Giờ ưu tiên hợp lệ khi 0 ≤ bắt đầu < kết thúc ≤ 24.
  bool get priorityValid => dayStartHour >= 0 && dayStartHour < dayEndHour && dayEndHour <= 24;

  /// Giờ ưu tiên dùng để vẽ: cấu hình hỏng → khung mặc định (không ghi đè dữ liệu đã lưu).
  int get priorityStartHour => priorityValid ? dayStartHour : defaults().dayStartHour;
  int get priorityEndHour => priorityValid ? dayEndHour : defaults().dayEndHour;

  /// Chạm vào trục giờ sẽ làm tròn theo bước này (phút).
  final int snapMinutes;

  /// Thời lượng mặc định của hoạt động mới (phút).
  final int defaultActivityMinutes;

  /// Ngày đầu tuần trên lịch: 1 = Thứ 2 … 7 = Chủ nhật (chọn được cả 7 thứ).
  final int firstDayOfWeek;

  /// Thứ (1 = T2 … 7 = CN) theo đúng thứ tự cột trên lịch, bắt đầu từ ngày đầu tuần.
  List<int> get weekdayOrder => [for (var i = 0; i < 7; i++) (firstDayOfWeek - 1 + i) % 7 + 1];

  /// Ngày đầu của tuần chứa [d].
  DateTime weekStart(DateTime d) {
    final x = DateTime(d.year, d.month, d.day);
    return DateTime(x.year, x.month, x.day - (x.weekday - firstDayOfWeek + 7) % 7);
  }

  static TimeConfig defaults() => TimeConfig(
    remindOptions: [0, 10, 30, 60, 120, 1440],
    defaultRemind: 30,
    itemRemindMinutes: 10,
    dayStartHour: 6,
    dayEndHour: 22,
    snapMinutes: 15,
    defaultActivityMinutes: 60,
    firstDayOfWeek: 1,
  );

  factory TimeConfig.of(LocalStore store) {
    final s = store.all(E.appSettings).firstOrNull;
    final d = defaults();
    final raw = s?['timeConfigJson'];
    Map<String, dynamic> m = {};
    if (raw is String) {
      try {
        final j = jsonDecode(raw);
        if (j is Map<String, dynamic>) m = j;
      } catch (_) {}
    }
    // Đọc an toàn: sai kiểu / thiếu → mặc định (cấu hình hỏng không làm sập màn lịch).
    int? asInt(Object? v) => v is num && v.isFinite ? v.toInt() : null;
    int? optInt(String k, int? def) => m.containsKey(k) ? (m[k] == null ? null : asInt(m[k]) ?? def) : def;
    int reqInt(String k, int def) => asInt(m[k]) ?? def;
    final opts = m['remindOptions'] is List ? [for (final e in m['remindOptions'] as List) ?asInt(e)] : null;
    final snap = reqInt('snapMinutes', d.snapMinutes);
    return TimeConfig(
      remindOptions: ((opts == null || opts.isEmpty) ? [...d.remindOptions] : opts)..sort(),
      defaultRemind: optInt('defaultRemind', d.defaultRemind),
      itemRemindMinutes: optInt('itemRemindMinutes', d.itemRemindMinutes),
      dayStartHour: reqInt('dayStartHour', d.dayStartHour),
      dayEndHour: reqInt('dayEndHour', d.dayEndHour),
      snapMinutes: snap >= 1 && snap <= 120 ? snap : d.snapMinutes,
      defaultActivityMinutes: reqInt('defaultActivityMinutes', d.defaultActivityMinutes).clamp(0, 24 * 60),
      firstDayOfWeek: (asInt(s?['firstDayOfWeek']) ?? d.firstDayOfWeek).clamp(1, 7),
      rangeMode: m['scheduleRangeMode'] == ScheduleRangeMode.full ? ScheduleRangeMode.full : ScheduleRangeMode.priority,
    );
  }

  TimeConfig copyWith({
    List<int>? remindOptions,
    Object? defaultRemind = _keep,
    Object? itemRemindMinutes = _keep,
    int? dayStartHour,
    int? dayEndHour,
    int? snapMinutes,
    int? defaultActivityMinutes,
    int? firstDayOfWeek,
    String? rangeMode,
  }) => TimeConfig(
    remindOptions: remindOptions ?? this.remindOptions,
    defaultRemind: defaultRemind == _keep ? this.defaultRemind : defaultRemind as int?,
    itemRemindMinutes: itemRemindMinutes == _keep ? this.itemRemindMinutes : itemRemindMinutes as int?,
    dayStartHour: dayStartHour ?? this.dayStartHour,
    dayEndHour: dayEndHour ?? this.dayEndHour,
    snapMinutes: snapMinutes ?? this.snapMinutes,
    defaultActivityMinutes: defaultActivityMinutes ?? this.defaultActivityMinutes,
    firstDayOfWeek: firstDayOfWeek ?? this.firstDayOfWeek,
    rangeMode: rangeMode ?? this.rangeMode,
  );

  void save(LocalStore store) {
    final s = store.all(E.appSettings).firstOrNull ?? {};
    Map<String, dynamic> old = {};
    try {
      final j = jsonDecode(s['timeConfigJson'] as String? ?? '{}');
      if (j is Map<String, dynamic>) old = j;
    } catch (_) {}
    store.put(E.appSettings, {
      ...s,
      'firstDayOfWeek': firstDayOfWeek,
      'timeConfigJson': jsonEncode({
        ...old, // giữ cấu hình giao diện lịch, ngày lễ và mọi khoá lạ của bản mới hơn
        'remindOptions': remindOptions,
        'defaultRemind': defaultRemind,
        'itemRemindMinutes': itemRemindMinutes,
        'dayStartHour': dayStartHour,
        'dayEndHour': dayEndHour,
        'snapMinutes': snapMinutes,
        'defaultActivityMinutes': defaultActivityMinutes,
        'scheduleRangeMode': rangeMode,
      }),
    });
  }

  /// Chỉ ghi chế độ trục giờ (giữ nguyên mọi khoá khác, kể cả giá trị hỏng của người dùng).
  static void saveRangeMode(LocalStore store, String mode) {
    final s = store.all(E.appSettings).firstOrNull ?? {};
    Map<String, dynamic> old = {};
    try {
      final j = jsonDecode(s['timeConfigJson'] as String? ?? '{}');
      if (j is Map<String, dynamic>) old = j;
    } catch (_) {}
    if (old['scheduleRangeMode'] == mode) return;
    store.put(E.appSettings, {
      ...s,
      'timeConfigJson': jsonEncode({...old, 'scheduleRangeMode': mode}),
    });
  }

  /// "Đúng giờ" / "Trước 30 phút" / "Trước 2 giờ" / "Trước 1 ngày"
  static String remindLabel(int? m) {
    if (m == null) return 'Không nhắc';
    if (m == 0) return 'Đúng giờ';
    if (m % 1440 == 0) return 'Trước ${m ~/ 1440} ngày';
    if (m % 60 == 0) return 'Trước ${m ~/ 60} giờ';
    return 'Trước $m phút';
  }
}

const _keep = Object();

/// Chế độ trục giờ của lịch ngày/tuần.
class ScheduleRangeMode {
  ScheduleRangeMode._();
  static const priority = 'priority';
  static const full = 'full';
}
