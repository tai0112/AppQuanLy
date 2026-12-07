// Dữ liệu cho widget màn hình chính (iOS WidgetKit + Android AppWidget).
//
// Hợp đồng (xem docs/WIDGET_IOS.md):
//  - iOS đọc MỘT khoá JSON có phiên bản [WidgetSnapshot.key] (ghi một lần → widget không đọc giữa chừng nhiều khoá).
//  - Android tiếp tục đọc các khoá rời cũ (month_expense, daily_expense, events…) — giữ tương thích, không đổi định dạng.
//  - Chỉ dữ liệu tối thiểu của người đang đăng nhập; không token, không số tài khoản, không địa chỉ / ảnh.
//  - Ẩn số tiền / tiêu đề lịch / tên ngày quan trọng theo cấu hình riêng tư → không đưa giá trị thật vào snapshot.
import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';

import '../core/format.dart';
import 'important_dates.dart';
import 'local_store.dart';
import 'logic.dart';
import 'models.dart';
import 'time_config.dart';

/// Cấu hình riêng tư của widget (lưu trong AppSettings.menuLayoutJson['widget'] của từng người dùng, đồng bộ theo tài khoản).
class WidgetPrefs {
  const WidgetPrefs({this.hideAmounts = false, this.hideEvents = false});

  /// Ẩn số tiền trên widget (kể cả biểu đồ). Bật khi trang chủ đang ẩn số tiền hoặc người dùng bật riêng cho widget.
  final bool hideAmounts;

  /// Ẩn tiêu đề lịch trình (chỉ hiện giờ + "Lịch trình").
  final bool hideEvents;

  static const key = 'widget';

  static Map<String, dynamic> _layout(LocalStore store) {
    try {
      final raw = jsonDecode(store.all(E.appSettings).firstOrNull?['menuLayoutJson'] as String? ?? '{}');
      return raw is Map ? Map<String, dynamic>.from(raw) : {};
    } catch (_) {
      return {};
    }
  }

  factory WidgetPrefs.of(LocalStore store) {
    final data = _layout(store);
    final raw = data[key];
    final home = data['home'];
    final homeHides = home is Map && home['hideMoney'] == true;
    if (raw is! Map) return WidgetPrefs(hideAmounts: homeHides);
    return WidgetPrefs(hideAmounts: raw['hideAmounts'] == true || homeHides, hideEvents: raw['hideEvents'] == true);
  }

  /// Lưu, giữ nguyên các khoá khác của menuLayoutJson.
  static void save(LocalStore store, {bool? hideAmounts, bool? hideEvents}) {
    final s = store.all(E.appSettings).firstOrNull ?? {};
    final data = _layout(store);
    final cur = data[key] is Map ? Map<String, dynamic>.from(data[key] as Map) : <String, dynamic>{};
    if (hideAmounts != null) cur['hideAmounts'] = hideAmounts;
    if (hideEvents != null) cur['hideEvents'] = hideEvents;
    data[key] = cur;
    store.put(E.appSettings, {...s, 'menuLayoutJson': jsonEncode(data)});
  }

  /// Trang chủ đang ẩn số tiền → widget luôn ẩn theo (công tắc riêng của widget bị khoá ở trạng thái bật).
  static bool homeHidesMoney(LocalStore store) {
    final home = _layout(store)['home'];
    return home is Map && home['hideMoney'] == true;
  }
}

/// Ảnh chụp dữ liệu cho widget: [snapshot] (JSON iOS) + [legacy] (các khoá rời Android).
class WidgetSnapshot {
  WidgetSnapshot(this.snapshot, this.legacy);

  /// Khoá App Group chứa JSON cho iOS.
  static const key = 'lintin_snapshot_v1';
  static const schemaVersion = 1;

  /// Chuỗi thay cho số tiền khi ẩn.
  static const masked = '••••••';

  /// Khoá cũ đã bỏ (widget iOS đời đầu) — xoá khi đăng xuất / ghi mới để không còn dữ liệu cũ trong App Group.
  static const obsoleteKeys = ['love_days', 'today_events'];

  /// Các khoá rời Android đọc.
  static const legacyKeys = [
    'daily_expense',
    'first_day_of_week',
    'month_start_day',
    'cur_symbol',
    'cur_before',
    'cur_decimals',
    'month_label',
    'month_end',
    'month_expense',
    'month_income',
    'love_start',
    'events',
    'important',
    'hide_amounts',
  ];

  final Map<String, dynamic> snapshot;
  final Map<String, Object?> legacy;

  /// Toàn bộ khoá → giá trị sẽ ghi (snapshot dạng chuỗi JSON).
  Map<String, Object?> get entries => {...legacy, key: jsonEncode(snapshot), for (final k in obsoleteKeys) k: null};

  /// Nội dung so sánh để bỏ qua lần ghi trùng (bỏ thời điểm tạo).
  String get fingerprint => jsonEncode({
    ...legacy,
    's': {...snapshot}..remove('generatedAt'),
  });

  static String day(DateTime d) => '${d.year}-${d.month.toString().padLeft(2, '0')}-${d.day.toString().padLeft(2, '0')}';

  /// Bỏ ký tự phân cách của định dạng dòng Android ('|' và xuống dòng) khỏi chữ người dùng nhập.
  static String clean(String s) => s.replaceAll(RegExp(r'[|\s]+'), ' ').trim();

  /// Đã đăng xuất / chưa có ai: không có dữ liệu nào của người dùng.
  factory WidgetSnapshot.signedOut(DateTime now) => WidgetSnapshot(
    {'schemaVersion': schemaVersion, 'generatedAt': now.toUtc().toIso8601String(), 'state': 'signedOut'},
    {for (final k in legacyKeys) k: null},
  );

  /// Dựng từ kho dữ liệu hiện tại. [loggedIn] = có phiên đăng nhập (chế độ không đăng nhập vẫn hiện dữ liệu trên máy nếu có).
  factory WidgetSnapshot.build(LocalStore store, {required DateTime now, required bool loggedIn}) {
    final f = Finance(store);
    final today = dateOnly(now);
    final hasAnyTx = store.all(E.transactions).isNotEmpty;
    if (!loggedIn && !hasAnyTx) return WidgetSnapshot.signedOut(now);
    final prefs = WidgetPrefs.of(store);
    final imp = ImportantPrefs.of(store);
    final (from, to) = f.monthRange(now);
    final t = f.totals(f.inRange(from, to));
    final love = store.all(E.loveCounters).map(LoveCounter.new).firstOrNull;
    final tc = TimeConfig.of(store);

    // Lịch 7 ngày tới (widget tự lọc "hôm nay" kể cả khi app không mở qua ngày mới)
    final occ =
        store.all(E.events).map(EventRec.new).expand((e) => Recurrence.occurrences(e, today, today.add(const Duration(days: 7))).map((o) => (o, e))).toList()
          ..sort((a, b) => a.$1.compareTo(b.$1));
    final events = [
      for (final (o, e) in occ.take(40)) {'d': day(o), 't': Fmt.time(o), 'title': prefs.hideEvents ? 'Lịch trình' : clean(e.title)},
    ];

    // Chi từng ngày cho biểu đồ (bao trọn kỳ tháng + tuần hiện tại). Ẩn số tiền → không xuất.
    final ws = tc.weekStart(today);
    final cFrom = ws.isBefore(from) ? ws : from;
    final wEnd = ws.add(const Duration(days: 7));
    final cTo = wEnd.isAfter(to) ? wEnd : to;
    final daily = <String, double>{};
    if (!prefs.hideAmounts) {
      for (final x in f.inRange(cFrom, cTo)) {
        if (x.type == TxType.expense) daily.update(day(f.at(x)), (v) => v + f.toBase(x), ifAbsent: () => f.toBase(x));
      }
    }
    final dailyKeys = daily.keys.toList()..sort();

    // Ngày quan trọng: ngày chọn cho widget → ghim → gần nhất. 3 lần tới để widget tự đếm qua nửa đêm.
    Map<String, dynamic>? important;
    final list = ImportantDates.list(store, today, pinned: imp.pinned).where((x) => x.$2.upcoming || x.$2.mode == CountdownMode.up).toList();
    final pick = list.where((x) => x.$1.id == imp.widgetEventId).firstOrNull ?? list.firstOrNull;
    if (pick != null) {
      final e = pick.$1;
      important = {
        'title': imp.privateWidget ? 'Ngày quan trọng' : clean(e.title),
        'mode': e.countdownMode,
        'origin': day(ImportantDates.origin(e)),
        'next': ImportantDates.forward(e, today).take(3).map(day).toList(),
      };
    }

    final cur = f.currency(f.baseCurrency);
    final symbol = cur?.symbol ?? f.baseCurrency;
    final expense = prefs.hideAmounts ? masked : f.money(t.expense);
    final income = prefs.hideAmounts ? masked : f.money(t.income);
    final label = 'Tháng ${Fmt.month(from)}';
    final snapshot = <String, dynamic>{
      'schemaVersion': schemaVersion,
      'generatedAt': now.toUtc().toIso8601String(),
      // Hết kỳ (ngày đầu kỳ sau, không tính) → widget không gắn số kỳ cũ vào kỳ mới
      'validUntil': day(to),
      'state': hasAnyTx ? 'ready' : 'empty',
      'privacy': {'hideAmounts': prefs.hideAmounts, 'hideEvents': prefs.hideEvents, 'hideImportant': imp.privateWidget},
      'currency': {'symbol': symbol, 'before': cur?.symbolBefore ?? false, 'decimals': cur?.decimals ?? 0},
      'period': {'label': label, 'start': day(from), 'end': day(to), 'startDay': f.monthStartDay, 'firstDayOfWeek': tc.firstDayOfWeek},
      'month': {'expense': expense, 'income': income},
      'daily': [
        for (final k in dailyKeys) {'d': k, 'v': daily[k]},
      ],
      'events': events,
      'important': important,
      'loveStart': love == null ? null : day(love.startDate),
    };
    final legacy = <String, Object?>{
      'daily_expense': dailyKeys.map((k) => '$k|${daily[k]}').join('\n'),
      'first_day_of_week': tc.firstDayOfWeek,
      'month_start_day': f.monthStartDay,
      'cur_symbol': symbol,
      'cur_before': cur?.symbolBefore ?? false,
      'cur_decimals': cur?.decimals ?? 0,
      'month_label': label,
      'month_end': day(to),
      'month_expense': expense,
      'month_income': income,
      'love_start': love == null ? '' : day(love.startDate),
      'events': events.map((e) => '${e['d']}|${e['t']}|${e['title']}').join('\n'),
      'important': important == null ? '' : '${important['title']}|${important['mode']}|${important['origin']}|${(important['next'] as List).join(',')}',
      'hide_amounts': prefs.hideAmounts,
    };
    return WidgetSnapshot(snapshot, legacy);
  }
}

/// Cổng ghi dữ liệu widget (thật: HomeWidget; test: bộ nhớ).
abstract class WidgetPort {
  Future<void> setGroup(String groupId);
  Future<void> save(String key, Object? value);
  Future<void> reload();
}

/// Loại lỗi khi cập nhật widget — để chẩn đoán, không chứa dữ liệu người dùng.
enum WidgetPublishError { appGroup, write, reload }

/// Kết quả một lần cập nhật.
enum WidgetPublishOutcome { written, unchanged, superseded, failed }

/// Ghi snapshot widget: nối tiếp (không chạy chồng), bỏ qua nếu nội dung không đổi, huỷ nếu kho đã đổi chủ
/// (đăng xuất / đổi tài khoản giữa chừng) để không ghi lại dữ liệu người trước.
class WidgetPublisher {
  WidgetPublisher({required this.port, required this.store, required this.loggedIn, DateTime Function()? now}) : _now = now ?? DateTime.now;

  static const appGroup = 'group.vn.lht.money';

  final WidgetPort port;
  final LocalStore store;
  final bool Function() loggedIn;
  final DateTime Function() _now;

  Future<void> _chain = Future.value();
  String? _lastFingerprint;
  int _generation = 0;

  /// Lỗi gần nhất (null = lần gần nhất thành công / không đổi).
  WidgetPublishError? lastError;

  /// Xếp hàng một thao tác: chạy sau thao tác trước, lỗi của thao tác trước không chặn thao tác sau.
  Future<T> _enqueue<T>(Future<T> Function() job) {
    final c = Completer<T>();
    _chain = _chain.then((_) async {
      try {
        c.complete(await job());
      } catch (e, st) {
        c.completeError(e, st);
      }
    });
    return c.future;
  }

  /// Cập nhật theo dữ liệu hiện tại.
  Future<WidgetPublishOutcome> publish() {
    final gen = ++_generation;
    return _enqueue(() async {
      // Đã có yêu cầu mới hơn (ví dụ đăng xuất) xếp sau → bỏ lần này
      if (gen != _generation) return WidgetPublishOutcome.superseded;
      final epoch = store.epoch;
      final snap = WidgetSnapshot.build(store, now: _now(), loggedIn: loggedIn());
      return _write(snap, () => gen == _generation && store.epoch == epoch);
    });
  }

  /// Đăng xuất / xoá dữ liệu / đổi tài khoản: xoá dữ liệu người dùng khỏi App Group ngay (không chờ debounce),
  /// huỷ mọi lần cập nhật đang chờ của người trước.
  Future<WidgetPublishOutcome> clear() {
    final gen = ++_generation;
    return _enqueue(() async {
      _lastFingerprint = null;
      return _write(WidgetSnapshot.signedOut(_now()), () => gen == _generation, force: true);
    });
  }

  Future<WidgetPublishOutcome> _write(WidgetSnapshot snap, bool Function() stillCurrent, {bool force = false}) async {
    final fp = snap.fingerprint;
    if (!force && fp == _lastFingerprint) {
      lastError = null;
      return WidgetPublishOutcome.unchanged;
    }
    try {
      await port.setGroup(appGroup);
    } catch (_) {
      return _fail(WidgetPublishError.appGroup);
    }
    for (final e in snap.entries.entries) {
      if (!stillCurrent()) {
        _lastFingerprint = null; // đã ghi một phần → lần sau phải ghi lại đủ
        return WidgetPublishOutcome.superseded;
      }
      try {
        await port.save(e.key, e.value);
      } catch (_) {
        _lastFingerprint = null; // ghi dở → lần sau ghi lại đủ
        return _fail(WidgetPublishError.write);
      }
    }
    _lastFingerprint = fp;
    try {
      await port.reload();
    } catch (_) {
      return _fail(WidgetPublishError.reload);
    }
    lastError = null;
    return WidgetPublishOutcome.written;
  }

  WidgetPublishOutcome _fail(WidgetPublishError e) {
    lastError = e;
    // Chỉ ghi loại lỗi — không số tiền, lịch hay token
    debugPrint('widget: ${e.name}');
    return WidgetPublishOutcome.failed;
  }
}
