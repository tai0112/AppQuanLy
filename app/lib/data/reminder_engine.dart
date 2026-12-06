import 'dart:convert';

import 'important_dates.dart';
import 'local_store.dart';
import 'logic.dart';
import 'models.dart';

// =====================================================================================================================
// Bộ máy nhắc THUẦN (không gọi plugin) — dùng chung cho form, chi tiết sự kiện, bộ lập lịch, màn chẩn đoán và web timer.
//
// Chính sách thời gian: ngày dân sự của lần diễn ra lấy từ ImportantDates (ngày đã ghi, không trôi theo múi giờ; âm lịch quy
// đổi theo lịch Việt Nam UTC+7), giờ nhắc là giờ đồng hồ của máy tại ngày đó (DateTime local → đổi sang instant đúng MỘT lần khi
// gọi plugin). Không trừ 24 giờ để suy ra ngày (dùng DateTime(y, m, d − n) nên qua DST vẫn đúng ngày dân sự).
// =====================================================================================================================

/// Trạng thái đọc cấu hình nhắc riêng (Event.reminderOffsetsJson).
enum SpecStatus { absent, ok, invalid, unsupported }

/// Đọc nghiêm ngặt cấu hình nhắc riêng: phân biệt null (bản ghi cũ) / hợp lệ / hỏng / phiên bản chưa hỗ trợ.
/// Mốc ngoài 0–365 bị bỏ (không lập lịch sai), mốc trùng gộp, sắp tăng dần; giờ sai định dạng → hỏng (không đoán giờ).
({SpecStatus status, ReminderSpec? spec}) inspectReminderSpec(String? raw) {
  if (raw == null || raw.trim().isEmpty) return (status: SpecStatus.absent, spec: null);
  try {
    final j = jsonDecode(raw);
    if (j is! Map) return (status: SpecStatus.invalid, spec: null);
    final v = j['v'];
    if (v is int && v > 1) return (status: SpecStatus.unsupported, spec: null);
    if (v != 1 || j['days'] is! List) return (status: SpecStatus.invalid, spec: null);
    final days = (j['days'] as List).whereType<int>().where((d) => d >= 0 && d <= 365).toSet().toList()..sort();
    final time = j['time'] ?? '09:00';
    final t = time is String ? RegExp(r'^(\d{1,2}):(\d{2})$').firstMatch(time) : null;
    final h = int.tryParse(t?.group(1) ?? ''), mi = int.tryParse(t?.group(2) ?? '');
    if (h == null || mi == null || h > 23 || mi > 59) return (status: SpecStatus.invalid, spec: null);
    return (status: SpecStatus.ok, spec: ReminderSpec(days: days.take(ReminderSpec.maxCount).toList(), hour: h, minute: mi));
  } catch (_) {
    return (status: SpecStatus.invalid, spec: null);
  }
}

enum ReminderMode {
  /// Ngày quan trọng nhắc nhiều mốc (trước N ngày, giờ riêng) — không kèm nhắc 30 phút kiểu cũ.
  multi,

  /// Ngày quan trọng đã tắt nhắc (days = []) — tuyệt đối không quay về nhắc kiểu cũ.
  off,

  /// Nhắc trước N phút kiểu lịch trình (lịch thường, hoặc ngày quan trọng tạo từ bản cũ chưa có cấu hình riêng).
  legacy,

  /// Không nhắc.
  none,

  /// Cấu hình nhắc riêng hỏng / phiên bản chưa hỗ trợ: giữ nguyên dữ liệu, không lập nhắc.
  invalid,
}

/// Nhắc HIỆU LỰC của một sự kiện — một nguồn duy nhất cho editor, chi tiết, bộ lập lịch và chẩn đoán.
class EffectiveEventReminder {
  const EffectiveEventReminder._(this.mode, {this.spec, this.legacyMinutes, this.status = SpecStatus.absent, this.important = false});
  final ReminderMode mode;
  final ReminderSpec? spec;
  final int? legacyMinutes;
  final SpecStatus status;
  final bool important;

  factory EffectiveEventReminder.of(EventRec e) {
    final legacy = e.remindBefore;
    // Lịch thường: chỉ nhắc kiểu cũ, cấu hình ngày quan trọng còn lưu (khi bỏ cờ) không có tác dụng.
    if (!e.isImportant) return EffectiveEventReminder._(legacy == null ? ReminderMode.none : ReminderMode.legacy, legacyMinutes: legacy);
    final r = inspectReminderSpec(e.reminderOffsetsJson);
    return switch (r.status) {
      SpecStatus.ok =>
        r.spec!.days.isEmpty
            ? EffectiveEventReminder._(ReminderMode.off, spec: r.spec, status: r.status, important: true)
            : EffectiveEventReminder._(ReminderMode.multi, spec: r.spec, status: r.status, important: true),
      SpecStatus.absent => EffectiveEventReminder._(
        legacy == null ? ReminderMode.none : ReminderMode.legacy,
        legacyMinutes: legacy,
        status: r.status,
        important: true,
      ),
      _ => EffectiveEventReminder._(ReminderMode.invalid, status: r.status, important: true),
    };
  }

  /// Mô tả ngắn hiển thị (một cách hiển thị duy nhất).
  String describe(String Function(int? minutes) legacyLabel) => switch (mode) {
    ReminderMode.multi => '${spec!.days.reversed.map(offsetLabel).join(', ')} · ${spec!.timeText}',
    ReminderMode.off => 'Đã tắt',
    ReminderMode.legacy => '${legacyLabel(legacyMinutes)}${important ? ' (kiểu cũ)' : ''}',
    ReminderMode.none => 'Không nhắc',
    ReminderMode.invalid => status == SpecStatus.unsupported ? 'Cấu hình nhắc từ phiên bản mới hơn — chưa hỗ trợ' : 'Cấu hình nhắc bị lỗi — chưa lập nhắc',
  };

  static String offsetLabel(int d) => d == 0 ? 'Đúng ngày' : 'Trước $d ngày';

  /// Thời điểm nhắc của một lần diễn ra (ngày dân sự [occurrence]) theo mốc [offsetDays].
  static DateTime atFor(DateTime occurrence, int offsetDays, ReminderSpec spec) =>
      DateTime(occurrence.year, occurrence.month, occurrence.day - offsetDays, spec.hour, spec.minute);
}

/// Một thông báo muốn hẹn. [key] ngữ nghĩa ổn định: owner được tách riêng (registry theo owner), còn lại
/// feature + entityId + ngày diễn ra + mốc → đổi giờ giữ key (cập nhật), đổi ngày ra key mới (hủy key cũ).
class ReminderCandidate {
  const ReminderCandidate({
    required this.key,
    required this.feature,
    required this.at,
    required this.title,
    required this.body,
    this.payload,
    this.kind = 'reminder',
    this.entityId,
  });
  final String key;
  final String feature;
  final DateTime at;
  final String title;
  final String body;
  final String? payload;
  final String kind;
  final String? entityId;

  String get fingerprint => '${at.millisecondsSinceEpoch}|$kind|$title|$body|${payload ?? ''}';
}

/// Nhóm nhắc (để hiển thị chẩn đoán và chia quota).
class ReminderFeature {
  static const custom = 'custom', important = 'important', event = 'event', item = 'item', jar = 'jar', rental = 'rental';
  static const love = 'love', cycle = 'cycle', debt = 'debt';
  static const labels = {
    custom: 'Nhắc tự đặt',
    important: 'Ngày quan trọng',
    event: 'Lịch trình',
    item: 'Hoạt động',
    jar: 'Hũ tiết kiệm',
    rental: 'Nhà cho thuê',
    love: 'Ngày yêu',
    cycle: 'Chu kỳ',
    debt: 'Công nợ',
  };

  /// Quota bảo đảm tối thiểu mỗi nhóm trong lượt phân bổ đầu (chống một nhóm chiếm hết slot).
  static const quota = {custom: 10, important: 20, event: 8, item: 4, jar: 4, rental: 4, love: 3, cycle: 4, debt: 4};
}

String isoDay(DateTime d) => '${d.year.toString().padLeft(4, '0')}-${d.month.toString().padLeft(2, '0')}-${d.day.toString().padLeft(2, '0')}';
String _isoMinute(DateTime d) => '${isoDay(d)}T${d.hour.toString().padLeft(2, '0')}:${d.minute.toString().padLeft(2, '0')}';

class ImportantPlanner {
  ImportantPlanner._();

  static String keyFor(String eventId, DateTime occurrence, int offset) => '${ReminderFeature.important}|$eventId|${isoDay(occurrence)}|$offset';

  /// Mốc nhắc của MỘT lần diễn ra (kể cả đã qua) — dùng cho chi tiết sự kiện.
  static List<({int offset, DateTime at, String key})> marksOf(EventRec e, DateTime occurrence, ReminderSpec spec) {
    final day = ImportantDates.dateOf(occurrence);
    final seen = <DateTime>{};
    return [
      for (final off in spec.days.reversed) // mốc xa trước → theo thứ tự thời gian
        if (seen.add(EffectiveEventReminder.atFor(day, off, spec)))
          (offset: off, at: EffectiveEventReminder.atFor(day, off, spec), key: keyFor(e.id, day, off)),
    ];
  }

  /// Lần diễn ra kế tiếp còn ít nhất một mốc nhắc ở tương lai (dù xa hơn 45 ngày). Null = không còn / không tính được.
  static DateTime? nextWithFutureMark(EventRec e, ReminderSpec spec, DateTime now) {
    var checked = 0;
    for (final o in ImportantDates.forward(e, now)) {
      if (++checked > 60) return null;
      if (marksOf(e, o, spec).any((m) => m.at.isAfter(now))) return ImportantDates.dateOf(o);
    }
    return null;
  }

  /// Ứng viên nhắc ngày quan trọng: LUÔN gồm lần diễn ra kế tiếp có mốc tương lai (không phụ thuộc cửa sổ 45 ngày),
  /// thêm tối đa [maxOccurrences] lần trong [horizon] nếu còn ngân sách. Duyệt hữu hạn (không sinh hàng nghìn năm).
  static List<ReminderCandidate> candidates(
    Iterable<EventRec> events,
    DateTime now, {
    required String Function(DateTime) fmt,
    bool private = false,
    int maxOccurrences = 3,
    Duration horizon = const Duration(days: 400),
  }) {
    final out = <ReminderCandidate>[];
    for (final e in events) {
      final eff = EffectiveEventReminder.of(e);
      if (eff.mode != ReminderMode.multi) continue;
      final spec = eff.spec!;
      var taken = 0, checked = 0;
      for (final o in ImportantDates.forward(e, now)) {
        if (++checked > 60 || taken >= maxOccurrences) break;
        final day = ImportantDates.dateOf(o);
        if (taken > 0 && day.isAfter(now.add(horizon))) break;
        final marks = marksOf(e, day, spec).where((m) => m.at.isAfter(now)).toList();
        if (marks.isEmpty) continue;
        taken++;
        for (final m in marks) {
          out.add(
            ReminderCandidate(
              key: m.key,
              feature: ReminderFeature.important,
              entityId: e.id,
              at: m.at,
              title: private ? '⭐ Ngày quan trọng' : '⭐ ${e.title}',
              body: private
                  ? (m.offset == 0 ? 'Hôm nay có một ngày quan trọng' : 'Còn ${m.offset} ngày tới một ngày quan trọng')
                  : ImportantReminders.body(m.offset, day, fmt),
              payload: 'event:${e.id}|${isoDay(day)}',
            ),
          );
        }
      }
    }
    return out;
  }
}

class EventPlanner {
  EventPlanner._();

  static String keyFor(String eventId, DateTime occurrence) => '${ReminderFeature.event}|$eventId|${_isoMinute(occurrence)}';

  /// Nhắc kiểu cũ (trước N phút) cho sự kiện có nhắc hiệu lực = legacy: các lần trong [window];
  /// ngày quan trọng bản cũ (chưa có cấu hình riêng) luôn có lần kế tiếp dù xa hơn cửa sổ.
  static List<ReminderCandidate> candidates(
    Iterable<EventRec> events,
    DateTime now, {
    required String Function(DateTime) timeFmt,
    Duration window = const Duration(days: 14),
  }) {
    final out = <ReminderCandidate>[];
    for (final e in events) {
      final eff = EffectiveEventReminder.of(e);
      if (eff.mode != ReminderMode.legacy) continue;
      final minutes = eff.legacyMinutes!;
      final occ = <DateTime>[
        for (final o in Recurrence.occurrences(e, now, now.add(window).add(Duration(minutes: minutes))))
          if (o.subtract(Duration(minutes: minutes)).isAfter(now)) o,
      ];
      if (occ.isEmpty && e.isImportant) {
        var checked = 0;
        for (final o in ImportantDates.forward(e, now)) {
          if (++checked > 60) break;
          if (o.subtract(Duration(minutes: minutes)).isAfter(now)) {
            occ.add(o);
            break;
          }
        }
      }
      for (final o in occ.take(20)) {
        out.add(
          ReminderCandidate(
            key: keyFor(e.id, o),
            feature: ReminderFeature.event,
            entityId: e.id,
            at: o.subtract(Duration(minutes: minutes)),
            title: 'Sắp tới: ${e.title}',
            body: '${timeFmt(o)}${e.location != null ? ' · ${e.location}' : ''}',
            payload: 'event:${e.id}|${isoDay(o)}',
          ),
        );
      }
    }
    return out;
  }
}

/// Kết quả phân bổ slot thông báo chờ.
class Allocation {
  const Allocation(this.scheduled, this.deferred);
  final List<ReminderCandidate> scheduled;
  final List<ReminderCandidate> deferred;
}

class ReminderAllocator {
  ReminderAllocator._();

  static int compare(ReminderCandidate a, ReminderCandidate b) {
    final t = a.at.compareTo(b.at);
    return t != 0 ? t : a.key.compareTo(b.key);
  }

  /// Một bộ phân bổ cho TOÀN BỘ nhóm nhắc. Lượt 1: mỗi nhóm được bảo đảm tối thiểu quota mốc gần nhất (ngày quan trọng:
  /// mốc gần nhất của TỪNG sự kiện trước, để mốc xa không bị nhóm khác chiếm hết); lượt 2: lấp phần còn lại theo thời gian.
  /// Thứ tự xác định (at → key). Phần không vừa [budget] trả về [Allocation.deferred] (không báo là đã lập).
  static Allocation allocate(List<ReminderCandidate> all, int budget, {Map<String, int> quota = ReminderFeature.quota}) {
    final sorted = [...all]..sort(compare);
    if (budget <= 0) return Allocation(const [], sorted);
    final picked = <String>{};
    final byFeature = <String, int>{};
    final firstPerEntity = <String>{};
    final guaranteed = <ReminderCandidate>[];
    for (final c in sorted) {
      if (c.feature == ReminderFeature.important && c.entityId != null && firstPerEntity.add(c.entityId!)) {
        if ((byFeature[c.feature] ?? 0) < (quota[c.feature] ?? 0)) {
          guaranteed.add(c);
          byFeature[c.feature] = (byFeature[c.feature] ?? 0) + 1;
        }
      }
    }
    for (final c in sorted) {
      if (c.feature == ReminderFeature.important || guaranteed.contains(c)) continue;
      if ((byFeature[c.feature] ?? 0) < (quota[c.feature] ?? 0)) {
        guaranteed.add(c);
        byFeature[c.feature] = (byFeature[c.feature] ?? 0) + 1;
      }
    }
    guaranteed.sort(compare);
    for (final c in guaranteed.take(budget)) {
      picked.add(c.key);
    }
    for (final c in sorted) {
      if (picked.length >= budget) break;
      picked.add(c.key);
    }
    return Allocation(
      [
        for (final c in sorted)
          if (picked.contains(c.key)) c,
      ],
      [
        for (final c in sorted)
          if (!picked.contains(c.key)) c,
      ],
    );
  }
}

/// Id thông báo ổn định theo key, lưu bền (registry) — không dựa String.hashCode; va chạm dò tiếp trong dải.
class ReminderIds {
  ReminderIds._();

  static const base = 1000000, span = 900000;

  /// Id thông báo thử (ngoài dải quản lý, không bao giờ bị reconcile hủy).
  static const testId = 2100000;

  static int fnv(String s) {
    var h = 0x811c9dc5;
    for (final c in utf8.encode(s)) {
      h ^= c;
      h = (h * 0x01000193) & 0xffffffff;
    }
    return h;
  }

  /// Id do app quản lý: dải mới + các dải của bộ lập lịch cũ (dọn khi nâng cấp). Dải tin nhắn 200000–299999 và id thử thì không.
  static bool managed(int id) => (id >= base && id < base + span) || (id >= 1000 && id < 2000) || (id >= 700000 && id < 1000000);

  /// Gán id: key đã có giữ nguyên id; key mới lấy hash trong dải, trùng thì dò tiếp. [hash] thay được trong test (giả va chạm).
  static Map<String, int> assign(Iterable<String> keys, Map<String, int> registry, {int Function(String)? hash}) {
    final h = hash ?? fnv;
    final out = <String, int>{};
    final used = <int>{};
    final ordered = keys.toList()..sort();
    for (final k in ordered) {
      final id = registry[k];
      if (id != null && managed(id) && id >= base && used.add(id)) out[k] = id;
    }
    // Không lấy lại id đang thuộc key cũ còn trong registry (chưa kịp hủy) để tránh đè thông báo khác.
    final reserved = {...registry.values};
    for (final k in ordered) {
      if (out.containsKey(k)) continue;
      var id = base + h(k) % span;
      var guard = 0;
      while ((used.contains(id) || (reserved.contains(id) && registry[k] != id)) && guard++ < span) {
        id = base + (id - base + 1) % span;
      }
      used.add(id);
      out[k] = id;
    }
    return out;
  }
}

/// Bản ghi metadata một lịch đã gửi cho hệ điều hành (không phải bằng chứng OS đã giao).
class ScheduledMeta {
  const ScheduledMeta(this.id, this.fingerprint, this.at, this.feature);
  final int id;
  final String fingerprint;
  final DateTime at;
  final String feature;

  Map<String, dynamic> toJson() => {'id': id, 'fp': fingerprint, 'at': at.toIso8601String(), 'f': feature};
  static ScheduledMeta? fromJson(Object? j) {
    if (j is! Map) return null;
    final id = j['id'], fp = j['fp'], at = DateTime.tryParse('${j['at']}');
    if (id is! int || fp is! String || at == null) return null;
    return ScheduledMeta(id, fp, at, '${j['f'] ?? ''}');
  }
}

/// Việc cần làm để đưa lịch chờ của OS về đúng mong muốn — diff, không cancelAll.
class ReconcilePlan {
  const ReconcilePlan(this.schedule, this.cancel, this.keep);
  final List<String> schedule; // key cần (lập lại) lịch
  final Set<int> cancel; // id cần hủy
  final List<String> keep; // key giữ nguyên (không đụng OS)
}

class ReminderReconciler {
  ReminderReconciler._();

  /// [desired]: key → (id, fingerprint). [previous]: metadata lần trước. [pending]: id OS đang chờ (null = không đọc được).
  static ReconcilePlan diff({required Map<String, ({int id, String fp})> desired, required Map<String, ScheduledMeta> previous, required Set<int>? pending}) {
    final schedule = <String>[], keep = <String>[];
    final cancel = <int>{};
    final desiredIds = {for (final d in desired.values) d.id};
    for (final MapEntry(key: k, value: d) in desired.entries) {
      final p = previous[k];
      final ok = p != null && p.id == d.id && p.fingerprint == d.fp && (pending == null || pending.contains(d.id));
      if (ok) {
        keep.add(k);
      } else {
        if (p != null && p.id != d.id && !desiredIds.contains(p.id)) cancel.add(p.id);
        schedule.add(k);
      }
    }
    for (final MapEntry(key: k, value: p) in previous.entries) {
      if (!desired.containsKey(k) && !desiredIds.contains(p.id)) cancel.add(p.id);
    }
    if (pending != null) {
      for (final id in pending) {
        if (ReminderIds.managed(id) && !desiredIds.contains(id)) cancel.add(id);
      }
    }
    return ReconcilePlan(schedule, cancel, keep);
  }
}

/// Cấu hình nhắc CHUNG cho mọi người dùng — máy chủ cấp (GET /reminders/config, appsettings "Reminders"), app chỉ đọc và lưu
/// đệm trên máy (meta, không theo tài khoản). Chưa tải được → dùng bản đệm gần nhất, chưa có thì mặc định bên dưới.
class ReminderConfig {
  const ReminderConfig({
    this.defaultDays = const [7, 1, 0],
    this.defaultHour = 9,
    this.defaultMinute = 0,
    this.dayOptions = const [0, 1, 3, 7, 15, 30],
    this.maxMarks = ReminderSpec.maxCount,
    this.maxOccurrences = 3,
    this.horizonDays = 400,
    this.maxPending = 60,
    this.eventWindowDays = 14,
    this.customWindowDays = 7,
    this.testDelaySeconds = 10,
    this.retryBackoffSeconds = const [30, 120, 600],
    this.refillHours = 6,
    this.version = '',
  });
  final List<int> defaultDays;
  final int defaultHour, defaultMinute;
  final List<int> dayOptions;
  final int maxMarks, maxOccurrences, horizonDays, maxPending, eventWindowDays, customWindowDays, testDelaySeconds, refillHours;
  final List<int> retryBackoffSeconds;
  final String version;

  static const metaKey = 'reminder.config';

  ReminderSpec get defaultSpec => ReminderSpec(days: ([...defaultDays.toSet()]..sort()), hour: defaultHour, minute: defaultMinute);

  /// Đọc phòng thủ: giá trị thiếu / sai khung → mặc định của từng trường (không tin mù dữ liệu mạng).
  factory ReminderConfig.fromJson(Map j) {
    const d = ReminderConfig();
    int num(String k, int def, int min, int max) {
      final v = j[k];
      return v is int && v >= min && v <= max ? v : def;
    }

    List<int> list(String k, List<int> def, int min, int max, int maxLen) {
      final v = j[k];
      if (v is! List) return def;
      final out = v.whereType<int>().where((x) => x >= min && x <= max).toSet().toList()..sort();
      return out.length > maxLen ? def : out;
    }

    final t = RegExp(r'^(\d{1,2}):(\d{2})$').firstMatch('${j['importantDefaultTime'] ?? ''}');
    final h = int.tryParse(t?.group(1) ?? ''), m = int.tryParse(t?.group(2) ?? '');
    final timeOk = h != null && m != null && h <= 23 && m <= 59;
    final maxMarks = num('importantMaxMarks', d.maxMarks, 1, ReminderSpec.maxCount);
    final options = list('importantDayOptions', d.dayOptions, 0, 365, 20);
    return ReminderConfig(
      defaultDays: list('importantDefaultDays', d.defaultDays, 0, 365, maxMarks),
      defaultHour: timeOk ? h : d.defaultHour,
      defaultMinute: timeOk ? m : d.defaultMinute,
      dayOptions: options.isEmpty ? d.dayOptions : options,
      maxMarks: maxMarks,
      maxOccurrences: num('importantMaxOccurrences', d.maxOccurrences, 1, 10),
      horizonDays: num('importantHorizonDays', d.horizonDays, 30, 3650),
      maxPending: num('maxPending', d.maxPending, 10, 60),
      eventWindowDays: num('eventWindowDays', d.eventWindowDays, 1, 60),
      customWindowDays: num('customWindowDays', d.customWindowDays, 1, 60),
      testDelaySeconds: num('testDelaySeconds', d.testDelaySeconds, 5, 300),
      retryBackoffSeconds: j['retryBackoffSeconds'] is List
          ? (j['retryBackoffSeconds'] as List).whereType<int>().where((x) => x >= 5 && x <= 3600).take(5).toList()
          : d.retryBackoffSeconds,
      refillHours: num('refillHours', d.refillHours, 1, 24),
      version: '${j['version'] ?? ''}',
    );
  }

  static String? _raw;
  static ReminderConfig _cached = const ReminderConfig();

  /// Bản đang dùng trên máy (đọc đệm meta; parse lại chỉ khi chuỗi đổi).
  static ReminderConfig of(LocalStore store) {
    final raw = store.meta(metaKey);
    if (raw == _raw) return _cached;
    _raw = raw;
    try {
      _cached = raw == null ? const ReminderConfig() : ReminderConfig.fromJson(jsonDecode(raw) as Map);
    } catch (_) {
      _cached = const ReminderConfig();
    }
    return _cached;
  }

  /// Lưu bản máy chủ vừa trả; trả true nếu khác bản đang dùng.
  static bool store(LocalStore s, Map<String, dynamic> json) {
    final before = of(s).version;
    final cfg = ReminderConfig.fromJson(json);
    s.setMeta(metaKey, jsonEncode(json));
    return cfg.version != before || before.isEmpty;
  }
}
