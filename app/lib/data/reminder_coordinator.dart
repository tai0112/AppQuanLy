import 'dart:async';
import 'dart:convert';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';

import '../core/format.dart';
import 'important_dates.dart';
import 'local_store.dart';
import 'logic.dart';
import 'models.dart';
import 'notifications.dart';
import 'notify_prefs.dart';
import 'reminder_engine.dart';
import 'rental.dart' show rentalReminders;
import 'savings_goals.dart';
import 'time_config.dart';

/// Trạng thái một mốc nhắc trên MÁY NÀY (không phải bằng chứng đã giao).
class ReminderStatus {
  const ReminderStatus(this.key, this.feature, this.at, this.result, {this.id, this.reason});
  final String key;
  final String feature;
  final DateTime at;
  final ScheduleResult result;
  final int? id;
  final String? reason;

  String get label => switch (result) {
    ScheduleResult.pendingVerified => 'Đã lập lịch trên thiết bị',
    ScheduleResult.accepted => 'Đã gửi cho hệ điều hành (chưa xác minh)',
    ScheduleResult.capacityDeferred => 'Chưa lập: vượt giới hạn thông báo chờ',
    ScheduleResult.permissionDenied => 'Chưa lập: chưa cấp quyền thông báo',
    ScheduleResult.disabled => 'Chưa lập: nhóm nhắc đang tắt',
    ScheduleResult.past => 'Đã qua',
    ScheduleResult.unsupported => kIsWeb ? 'Web: chỉ nhắc khi tab đang mở' : 'Chưa hỗ trợ trên nền tảng này',
    ScheduleResult.failed => 'Chưa lập: lỗi${reason == null ? '' : ' ($reason)'}',
  };
}

/// Bộ điều phối nhắc DUY NHẤT: single-flight + hàng đợi gộp, snapshot owner, diff lịch chờ OS (không cancelAll),
/// id ổn định theo key, kết quả có kiểu, thử lại có giới hạn, tự lấp slot khi app đang chạy, và dữ liệu cho màn chẩn đoán.
class ReminderCoordinator extends ChangeNotifier with WidgetsBindingObserver {
  ReminderCoordinator({
    required this.store,
    required this.port,
    required this.owner,
    required this.prefs,
    DateTime Function()? clock,
    int? cap,
    bool? mobile,
    this.onWebDue,
    this.fetchConfig,
  }) : capOverride = cap,
       clock = clock ?? DateTime.now,
       mobile = mobile ?? !kIsWeb;

  /// Bản đang chạy (null khi chưa khởi động, vd trong test widget).
  static ReminderCoordinator? instance;

  final LocalStore store;
  final NotifierPort port;
  final String? Function() owner;
  final NotifyPrefs Function() prefs;
  final DateTime Function() clock;
  final bool mobile;

  /// Ngân sách bảo thủ cho toàn bộ thông báo chờ (iOS giới hạn 64 → giữ ≤ 60, tính cả lịch ngoài nhóm quản lý).
  /// Lấy từ cấu hình chung của máy chủ; [capOverride] chỉ dùng trong test.
  final int? capOverride;
  int get cap => capOverride ?? config.maxPending;

  /// Cấu hình nhắc chung (máy chủ cấp, đệm trên máy — không theo tài khoản).
  ReminderConfig get config => ReminderConfig.of(store);

  /// Tải cấu hình chung từ máy chủ (null = không tải, vd test / ngoại tuyến).
  final Future<Map<String, dynamic>?> Function()? fetchConfig;
  DateTime? _configFetchedAt;

  Future<void> refreshConfig({bool force = false}) async {
    final f = fetchConfig;
    if (f == null) return;
    final now = clock();
    if (!force && _configFetchedAt != null && now.difference(_configFetchedAt!) < Duration(hours: config.refillHours)) return;
    _configFetchedAt = now;
    try {
      final j = await f();
      if (j != null && ReminderConfig.store(store, j)) request(delay: Duration.zero);
    } catch (_) {
      // Ngoại tuyến / máy chủ cũ chưa có endpoint → giữ bản đệm hoặc mặc định.
    }
  }

  /// Web: tới giờ một mốc khi tab đang mở → hiện (banner + thông báo trình duyệt).
  final void Function(ReminderCandidate c)? onWebDue;

  static const metaKey = 'notify.reminders.v1';

  /// Bảng liên quan tới nhắc — đổi bảng khác (giao dịch, ảnh, chat…) không kích hoạt lập lịch lại.
  static const tables = [
    E.appSettings,
    E.events,
    E.eventItems,
    E.reminders,
    E.savingsJars,
    E.jarTransactions,
    E.debts,
    E.debtPayments,
    E.loveCounters,
    E.cycleSettings,
    E.cyclePeriods,
    E.rentalProperties,
    E.rentalStatements,
    E.rentalBills,
    E.rentalPeriods,
  ];

  // ---------------------------------------------------------------- Chẩn đoán
  DateTime? lastRunAt, lastSuccessAt;
  String? lastError;
  NotifyPermission permission = NotifyPermission.unknown;
  int? pendingTotal;
  int externalPending = 0;
  bool pendingReadable = false;
  final Map<String, ReminderStatus> _statuses = {};
  ScheduleResult? lastTest;

  List<ReminderStatus> get statuses => _statuses.values.toList()..sort((a, b) => a.at.compareTo(b.at));
  ReminderStatus? statusOf(String key) => _statuses[key];
  int get budget => math.max(0, cap - externalPending);

  // ---------------------------------------------------------------- Vòng đời
  Timer? _debounce, _refill, _retry, _web;
  String? _versionKey;
  String? _lastOwner;
  Duration? _lastOffset;
  int _retryAttempt = 0;
  final _webFired = <String>{};
  bool _started = false;

  void start() {
    if (_started) return;
    _started = true;
    instance = this;
    _versionKey = store.versionKey(tables);
    _lastOwner = owner();
    _lastOffset = clock().timeZoneOffset;
    store.addListener(_onStore);
    WidgetsBinding.instance.addObserver(this);
    request(delay: Duration.zero);
    unawaited(refreshConfig(force: true));
  }

  @override
  void dispose() {
    if (_started) {
      store.removeListener(_onStore);
      WidgetsBinding.instance.removeObserver(this);
    }
    for (final t in [_debounce, _refill, _retry, _web]) {
      t?.cancel();
    }
    if (identical(instance, this)) instance = null;
    super.dispose();
  }

  void _onStore() {
    final v = store.versionKey(tables);
    final o = owner();
    if (v == _versionKey && o == _lastOwner) return;
    _versionKey = v;
    _lastOwner = o;
    request();
  }

  /// Phiên đăng nhập đổi (đăng xuất / đổi tài khoản) → chạy ngay để hủy lịch owner cũ.
  void onSessionChanged() {
    if (owner() == _lastOwner) return;
    _lastOwner = owner();
    _again = true;
    request(delay: Duration.zero);
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state != AppLifecycleState.resumed) return;
    // Quay lại app: quyền có thể vừa đổi trong cài đặt, đồng hồ / múi giờ có thể đã đổi.
    final off = clock().timeZoneOffset;
    if (off != _lastOffset) _lastOffset = off;
    request(delay: const Duration(milliseconds: 500));
    unawaited(refreshConfig());
  }

  /// Gộp nhiều thay đổi liên tiếp thành một lượt.
  void request({Duration delay = const Duration(seconds: 3)}) {
    _debounce?.cancel();
    _debounce = Timer(delay, () => unawaited(runNow()));
  }

  bool _running = false, _again = false;
  Completer<void>? _idle;

  /// Chạy một lượt (single-flight): đang chạy thì đánh dấu chạy lại sau, lượt cũ dừng sớm và không ghi đè kết quả mới.
  Future<void> runNow() async {
    if (_running) {
      _again = true;
      return _idle?.future;
    }
    _running = true;
    _idle = Completer<void>();
    try {
      do {
        _again = false;
        try {
          await _run();
        } catch (e) {
          lastError = e.runtimeType.toString();
          debugPrint('reminders: ${e.runtimeType}');
        }
      } while (_again);
    } finally {
      _running = false;
      _idle?.complete();
      _idle = null;
      notifyListeners();
    }
  }

  // ---------------------------------------------------------------- Ứng viên

  /// Mọi nhắc mong muốn (chưa lọc quyền / ngân sách). Thuần theo dữ liệu kho tại [now].
  List<ReminderCandidate> buildCandidates(DateTime now) {
    final out = <ReminderCandidate>[];
    final cfg = config;
    String minute(DateTime d) => '${isoDay(d)}T${d.hour}:${d.minute}';

    // Nhắc tự đặt (7 ngày tới).
    for (final r in store.all(E.reminders).map(Reminder.new)) {
      for (final t in Reminders.occurrences(r, now, now.add(Duration(days: cfg.customWindowDays))).take(20)) {
        if (!t.isAfter(now)) continue;
        out.add(
          ReminderCandidate(
            key: '${ReminderFeature.custom}|${r.id}|${minute(t)}',
            feature: ReminderFeature.custom,
            entityId: r.id,
            at: t,
            title: '⏰ ${r.title}',
            body: r.note ?? 'Đến giờ rồi · ${Fmt.time(t)}',
          ),
        );
      }
    }

    // Ngày quan trọng (nhiều mốc, không phụ thuộc cửa sổ 45 ngày) + lịch trình nhắc kiểu cũ — cùng một resolver.
    final events = store.all(E.events).map(EventRec.new).toList();
    out.addAll(
      ImportantPlanner.candidates(
        events,
        now,
        fmt: Fmt.date,
        private: ImportantPrefs.of(store).privateNotify,
        maxOccurrences: cfg.maxOccurrences,
        horizon: Duration(days: cfg.horizonDays),
      ),
    );
    out.addAll(
      EventPlanner.candidates(
        events,
        now,
        timeFmt: Fmt.time,
        window: Duration(days: cfg.eventWindowDays),
      ),
    );

    // Hũ tiết kiệm (không lộ số tiền).
    for (final r in JarReminders.plan(Finance(store), now, limit: 8)) {
      out.add(
        ReminderCandidate(
          key: '${ReminderFeature.jar}|${r.id}|${minute(r.at)}',
          feature: ReminderFeature.jar,
          entityId: r.jar.id,
          at: r.at,
          title: r.title,
          body: r.body,
          payload: 'jar:${r.jar.id}',
        ),
      );
    }

    // Nhà cho thuê (nội dung trung tính).
    for (final r in rentalReminders(store, now)) {
      out.add(
        ReminderCandidate(
          key: '${ReminderFeature.rental}|${r.payload}|${ReminderIds.fnv(r.title)}|${minute(r.at)}',
          feature: ReminderFeature.rental,
          entityId: r.propertyId,
          at: r.at,
          title: r.title,
          body: r.body,
          payload: r.payload,
          kind: NotifyKind.finance,
        ),
      );
    }

    // Hoạt động theo giờ (nhắc trước số phút cấu hình).
    final itemRemind = TimeConfig.of(store).itemRemindMinutes;
    if (itemRemind != null) {
      for (final it in store.all(E.eventItems).map(EventItemRec.new)) {
        final ev = store.get(E.events, it.eventId);
        if (ev == null || it.occurrenceDate == null) continue;
        final d = DateTime.tryParse(it.occurrenceDate!);
        if (d == null) continue;
        final at = DateTime(d.year, d.month, d.day, it.start.$1, it.start.$2).subtract(Duration(minutes: itemRemind));
        if (!at.isAfter(now) || at.isAfter(now.add(const Duration(days: 14)))) continue;
        out.add(
          ReminderCandidate(
            key: '${ReminderFeature.item}|${it.id}|${minute(at)}',
            feature: ReminderFeature.item,
            entityId: it.id,
            at: at,
            title: '${timeStr(it.start)} · ${it.title}',
            body: '${EventRec(ev).title}${it.location != null ? ' · ${it.location}' : ''}',
            payload: 'event:${it.eventId}|${isoDay(d)}',
          ),
        );
      }
    }

    // Mốc ngày yêu + sinh nhật người ấy.
    final love = store.all(E.loveCounters).map(LoveCounter.new).firstOrNull;
    if (love != null) {
      for (final m in Love.milestones(love.startDate, count: 3)) {
        final at = DateTime(m.date.year, m.date.month, m.date.day - love.reminderDays, 9);
        if (!at.isAfter(now)) continue;
        out.add(
          ReminderCandidate(
            key: '${ReminderFeature.love}|${love.id}|${isoDay(m.date)}',
            feature: ReminderFeature.love,
            entityId: love.id,
            at: at,
            title: 'Sắp tới ${m.label} 💕',
            body: 'Còn ${love.reminderDays} ngày nữa là ${m.label} bên ${love.partnerName}',
          ),
        );
      }
      final bd = Love.nextBirthday(love.partnerBirthday);
      if (bd != null) {
        final at = DateTime(bd.year, bd.month, bd.day - 3, 9);
        if (at.isAfter(now)) {
          out.add(
            ReminderCandidate(
              key: '${ReminderFeature.love}|${love.id}|bd|${isoDay(bd)}',
              feature: ReminderFeature.love,
              entityId: love.id,
              at: at,
              title: 'Sinh nhật ${love.partnerName} 🎂',
              body: 'Còn 3 ngày nữa',
            ),
          );
        }
      }
    }

    // Chu kỳ: mỗi ngày một thông báo cho 7 ngày tới, giờ do người dùng cấu hình.
    final allPeriods = store.all(E.cyclePeriods).map(CyclePeriod.new).toList();
    for (final subject in const [1, 2]) {
      final periods = allPeriods.where((x) => x.subject == subject).toList();
      if (periods.isEmpty) continue;
      final settings = store.all(E.cycleSettings).map(CycleSettings.new).where((x) => x.subject == subject).firstOrNull;
      if (settings != null && !settings.dailyRemind) continue;
      final p = Cycle.predict(periods, settings);
      final hour = settings?.remindHour ?? 8, minuteOf = settings?.remindMinute ?? 0;
      final today = dateOnly(now);
      for (var i = 0; i < 7; i++) {
        final at = DateTime(today.year, today.month, today.day + i, hour, minuteOf);
        if (!at.isAfter(now)) continue;
        final info = CycleDays.of(p, periods, settings, DateTime(at.year, at.month, at.day), partner: subject == 2);
        if (info == null) continue;
        final icon = info.level == 2 ? '🔴' : (info.level == 1 ? '🌸' : '💧');
        out.add(
          ReminderCandidate(
            key: '${ReminderFeature.cycle}|$subject|${isoDay(at)}',
            feature: ReminderFeature.cycle,
            at: at,
            title: '$icon ${info.title}',
            body: info.body,
          ),
        );
      }
    }

    // Công nợ: trước 3 ngày + đúng hạn (khoản còn dư nợ; nội dung trung tính).
    final f = Finance(store);
    for (final d in f.debts) {
      if (d.dueDate == null || f.debtRemainingUnits(d) <= 0) continue;
      final due = dateOnly(d.dueDate!);
      for (final (off, body) in const [(3, 'Bạn có một khoản công nợ sắp đến hạn sau 3 ngày.'), (0, 'Bạn có một khoản công nợ đến hạn hôm nay.')]) {
        final at = DateTime(due.year, due.month, due.day - off, 9);
        if (!at.isAfter(now)) continue;
        out.add(
          ReminderCandidate(
            key: '${ReminderFeature.debt}|${d.id}|${isoDay(due)}|$off',
            feature: ReminderFeature.debt,
            entityId: d.id,
            at: at,
            title: 'Nhắc hạn công nợ',
            body: body,
            kind: NotifyKind.finance,
          ),
        );
      }
    }
    return out;
  }

  // ---------------------------------------------------------------- Registry (metadata theo owner)

  ({String? owner, bool migrated, Map<String, ScheduledMeta> items}) _load() {
    try {
      final j = jsonDecode(store.meta(metaKey) ?? '') as Map;
      final items = <String, ScheduledMeta>{};
      for (final MapEntry(:key, :value) in ((j['items'] as Map?) ?? const {}).entries) {
        final m = ScheduledMeta.fromJson(value);
        if (m != null) items['$key'] = m;
      }
      return (owner: j['owner'] as String?, migrated: j['migrated'] == true, items: items);
    } catch (_) {
      return (owner: null, migrated: false, items: <String, ScheduledMeta>{});
    }
  }

  void _save(String? own, Map<String, ScheduledMeta> items) {
    store.setMeta(metaKey, jsonEncode({'owner': own, 'migrated': true, 'items': items.map((k, v) => MapEntry(k, v.toJson()))}));
  }

  String _prefsFp(NotifyPrefs p, String kind, DateTime at) => '${p.sound(kind)}|${p.vibrate(kind)}|${p.isQuiet(at)}';

  // ---------------------------------------------------------------- Một lượt reconcile

  Future<void> _run() async {
    final own = owner();
    bool stale() => _again || own != owner();
    final now = clock();
    lastRunAt = now;
    final p = prefs();
    final all = buildCandidates(now);
    final enabled = <ReminderCandidate>[], disabled = <ReminderCandidate>[];
    for (final c in all) {
      (p.enabled && p.kindEnabled(c.kind) ? enabled : disabled).add(c);
    }

    if (!mobile) {
      _statuses
        ..clear()
        ..addAll({
          for (final c in all) c.key: ReminderStatus(c.key, c.feature, c.at, disabled.contains(c) ? ScheduleResult.disabled : ScheduleResult.unsupported),
        });
      _armWeb(enabled);
      lastSuccessAt = now;
      return;
    }

    permission = await port.permission();
    if (stale()) return;
    final pending = await port.pendingIds();
    if (stale()) return;
    pendingReadable = pending != null;
    final reg = _load();
    // Registry của owner khác: mọi mục đều là lịch cũ cần hủy (không lộ thông báo của tài khoản trước).
    final previous = Map<String, ScheduledMeta>.from(reg.items);
    if (pending == null && !reg.migrated) {
      // Không đọc được danh sách chờ và chưa từng dọn bộ lập lịch cũ → dọn một lần để không nhắc kép.
      await port.cancelAll();
      previous.clear();
      if (stale()) return;
    }
    externalPending = pending == null ? 0 : pending.where((id) => !ReminderIds.managed(id)).length;

    final Allocation alloc;
    if (permission == NotifyPermission.denied) {
      alloc = Allocation(const [], [...enabled]..sort(ReminderAllocator.compare));
    } else {
      alloc = ReminderAllocator.allocate(enabled, budget);
    }
    final registryIds = {
      for (final MapEntry(:key, :value) in previous.entries)
        if (reg.owner == own) key: value.id,
    };
    final ids = ReminderIds.assign(alloc.scheduled.map((c) => c.key), registryIds);
    final byKey = {for (final c in alloc.scheduled) c.key: c};
    final desired = {for (final c in alloc.scheduled) c.key: (id: ids[c.key]!, fp: '${c.fingerprint}|${_prefsFp(p, c.kind, c.at)}')};
    final plan = ReminderReconciler.diff(desired: desired, previous: reg.owner == own ? previous : {}, pending: pending);
    // Owner khác: hủy cả các id trong registry cũ (phòng khi không đọc được danh sách chờ).
    final cancel = {...plan.cancel, if (reg.owner != own) ...previous.values.map((m) => m.id)}..removeAll(desired.values.map((d) => d.id));
    final current = reg.owner == own ? previous : <String, ScheduledMeta>{};

    final failures = <String, String>{};
    for (final id in cancel) {
      final ok = await port.cancel(id);
      if (ok) current.removeWhere((_, m) => m.id == id);
      if (stale()) return _save(own, current);
    }
    for (final k in plan.schedule) {
      final c = byKey[k]!, d = desired[k]!;
      final r = await port.schedule(d.id, c.at, c.title, c.body, kind: c.kind, payload: c.payload);
      if (r == ScheduleResult.accepted) {
        current[k] = ScheduledMeta(d.id, d.fp, c.at, c.feature);
      } else {
        current.remove(k);
        failures[k] = r.name;
      }
      if (stale()) return _save(own, current);
    }
    current.removeWhere((k, _) => !desired.containsKey(k));
    _save(own, current);

    // Xác minh bằng danh sách chờ thực tế của OS (plugin không trả giờ hẹn → giờ lấy từ metadata đã gửi).
    final after = await port.pendingIds();
    if (stale()) return;
    pendingTotal = after?.length;
    _statuses.clear();
    for (final c in alloc.scheduled) {
      final id = desired[c.key]!.id;
      final fail = failures[c.key];
      final ScheduleResult res;
      String? reason;
      if (fail != null) {
        res = switch (fail) {
          'disabled' => ScheduleResult.disabled,
          'past' => ScheduleResult.past,
          'unsupported' => ScheduleResult.unsupported,
          _ => ScheduleResult.failed,
        };
        if (res == ScheduleResult.failed) reason = port.lastError;
      } else if (after == null) {
        res = ScheduleResult.accepted;
      } else if (after.contains(id)) {
        res = ScheduleResult.pendingVerified;
      } else {
        res = ScheduleResult.failed;
        reason = 'OS không giữ lịch';
        failures[c.key] = 'missing';
      }
      _statuses[c.key] = ReminderStatus(c.key, c.feature, c.at, res, id: id, reason: reason);
    }
    for (final c in alloc.deferred) {
      _statuses[c.key] = ReminderStatus(
        c.key,
        c.feature,
        c.at,
        permission == NotifyPermission.denied ? ScheduleResult.permissionDenied : ScheduleResult.capacityDeferred,
      );
    }
    for (final c in disabled) {
      _statuses[c.key] = ReminderStatus(c.key, c.feature, c.at, ScheduleResult.disabled);
    }

    if (failures.isEmpty) {
      lastSuccessAt = clock();
      lastError = null;
      _retryAttempt = 0;
    } else {
      lastError = port.lastError ?? 'Một số lịch chưa lập được';
      _scheduleRetry();
    }
    _armRefill(alloc);
  }

  /// Thử lại hữu hạn có giãn cách (30 giây → 2 phút → 10 phút), sau đó chờ lần mở app / lưu dữ liệu tiếp theo.
  void _scheduleRetry() {
    final backoff = [for (final s in config.retryBackoffSeconds) Duration(seconds: s)];
    if (_retryAttempt >= backoff.length) return;
    _retry?.cancel();
    _retry = Timer(backoff[_retryAttempt++], () => request(delay: Duration.zero));
  }

  /// Khi app đang chạy: sau mốc gần nhất (giải phóng slot) thì lập tiếp mốc đang hoãn; tối đa 6 giờ / lần.
  void _armRefill(Allocation a) {
    _refill?.cancel();
    var wait = Duration(hours: config.refillHours);
    if (a.deferred.isNotEmpty && a.scheduled.isNotEmpty) {
      final next = a.scheduled.first.at.difference(clock()) + const Duration(seconds: 30);
      if (next < wait) wait = next.isNegative ? const Duration(seconds: 30) : next;
    }
    _refill = Timer(wait, () => request(delay: Duration.zero));
  }

  // ---------------------------------------------------------------- Web: một bộ hẹn giờ tới mốc kế tiếp (khi tab mở)

  void _armWeb(List<ReminderCandidate> enabled) {
    _web?.cancel();
    final now = clock();
    final next = (enabled.where((c) => c.at.isAfter(now) && !_webFired.contains(c.key)).toList()..sort(ReminderAllocator.compare)).firstOrNull;
    if (next == null) return;
    // Timer dài bị trình duyệt trì hoãn khi tab ngủ → hẹn tối đa 1 giờ rồi tính lại.
    final wait = next.at.difference(now);
    _web = Timer(wait > const Duration(hours: 1) ? const Duration(hours: 1) : wait, () {
      if (!clock().isBefore(next.at) && _webFired.add(next.key)) onWebDue?.call(next);
      if (_webFired.length > 500) _webFired.remove(_webFired.first);
      request(delay: Duration.zero);
    });
  }

  // ---------------------------------------------------------------- Thông báo thử

  Future<ScheduleResult> sendTest() async {
    lastTest = await port.scheduleTest(ReminderIds.testId, delay: Duration(seconds: config.testDelaySeconds));
    notifyListeners();
    return lastTest!;
  }
}
