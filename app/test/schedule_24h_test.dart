// Lịch trình 24 giờ (ER18–ER22, SC01–SC48): tách "Giờ ưu tiên" (khung vẽ) khỏi miền thời gian hợp lệ 00:00–24:00,
// lịch qua đêm / nhiều ngày, hoạt động qua đêm (lệch ngày kết thúc), nhắc theo timestamp thật.
import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:hive_ce/hive.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'package:lht_money/core/format.dart';
import 'package:lht_money/core/theme.dart';
import 'package:lht_money/data/local_store.dart';
import 'package:lht_money/data/models.dart';
import 'package:lht_money/data/notifications.dart';
import 'package:lht_money/data/notify_prefs.dart';
import 'package:lht_money/data/reminder_coordinator.dart';
import 'package:lht_money/data/reminder_engine.dart';
import 'package:lht_money/data/schedule_index.dart';
import 'package:lht_money/data/schedule_time.dart';
import 'package:lht_money/data/time_config.dart';
import 'package:lht_money/features/schedule.dart';
import 'package:lht_money/providers.dart';

/// Lịch chờ giả của hệ điều hành (chỉ chứng minh logic lập/huỷ — không chứng minh máy thật đã giao thông báo).
class _Port implements NotifierPort {
  final pending = <int, ({DateTime at, String title, String? payload})>{};
  @override
  String? lastError;
  @override
  Future<ScheduleResult> schedule(int id, DateTime when, String title, String body, {String kind = NotifyKind.reminder, String? payload}) async {
    pending[id] = (at: when, title: title, payload: payload);
    return ScheduleResult.accepted;
  }

  @override
  Future<Set<int>?> pendingIds() async => pending.keys.toSet();
  @override
  Future<bool> cancel(int id) async => pending.remove(id) != null || true;
  @override
  Future<void> cancelAll() async => pending.clear();
  @override
  Future<NotifyPermission> permission() async => NotifyPermission.granted;
  @override
  Future<ScheduleResult> scheduleTest(int id, {Duration delay = const Duration(seconds: 10)}) async => ScheduleResult.accepted;
}

void main() {
  late LocalStore store;
  final now = DateTime.now();
  final today = DateTime(now.year, now.month, now.day);

  setUpAll(() => initializeDateFormatting('vi'));

  // Kho mới cho từng test (ProviderScope huỷ kho khi widget test kết thúc).
  setUp(() async {
    // Hộp Hive mở một lần cho cả file (ghi dở của widget test trước không làm treo lần mở sau); dữ liệu lịch được xoá ở từng nhóm.
    final dir = await Directory.systemTemp.createTemp('lht_s24');
    if (!Hive.isBoxOpen('records')) Hive.init(dir.path);
    store = LocalStore();
    await store.initForTest(filesDir: '${dir.path}/f');
    services = Services.forTest(store);
    store.put(E.appSettings, {'baseCurrencyCode': 'VND', 'financeMonthStartDay': 1, 'firstDayOfWeek': 1});
    store.put(E.currencies, {'code': 'VND', 'name': 'VND', 'symbol': '₫', 'decimals': 0, 'isBase': true});
  });

  void clearSchedule() {
    for (final t in [E.events, E.eventItems]) {
      for (final r in store.all(t).toList()) {
        store.remove(t, r['id'] as String);
      }
    }
  }

  /// Cấu hình người dùng: giờ ưu tiên + chế độ trục giờ (+ khoá lạ phải được giữ nguyên).
  void setCfg({Object start = 7, Object end = 22, String mode = ScheduleRangeMode.priority, Map<String, Object?> extra = const {}}) {
    final s = store.all(E.appSettings).firstOrNull ?? {};
    store.put(E.appSettings, {
      ...s,
      'baseCurrencyCode': 'VND',
      'financeMonthStartDay': 1,
      'firstDayOfWeek': 1,
      'timeConfigJson': jsonEncode({'dayStartHour': start, 'dayEndHour': end, 'snapMinutes': 15, 'scheduleRangeMode': mode, ...extra}),
    });
  }

  String putEvent(String title, DateTime start, DateTime? end, {bool allDay = false, String? rrule, int? remind}) => store.put(E.events, {
    'title': title,
    'startAt': toIso8601WithOffset(start),
    'endAt': end == null ? null : toIso8601WithOffset(end),
    'isAllDay': allDay,
    'rRule': rrule,
    'remindBeforeMinutes': remind,
    'color': '#3E63DD',
  })['id'];

  EventRec ev(String id) => EventRec(store.get(E.events, id)!);

  Future<void> settle(WidgetTester t, [int frames = 50]) async {
    for (var i = 0; i < frames; i++) {
      await t.pump(const Duration(milliseconds: 16));
    }
  }

  String hm(DateTime d) => '${d.hour}:${d.minute.toString().padLeft(2, '0')}';

  Future<GoRouter> pumpApp(WidgetTester t, Widget home) async {
    final router = GoRouter(
      routes: [
        GoRoute(path: '/', builder: (_, _) => home),
        GoRoute(
          path: '/schedule/edit',
          builder: (_, s) {
            final x = s.extra as Map;
            final a = x['date'] as DateTime, b = x['end'] as DateTime;
            return Scaffold(body: Text('THEM ${a.day} ${hm(a)}-${b.day} ${hm(b)}'));
          },
        ),
        GoRoute(
          path: '/schedule/detail',
          builder: (_, s) {
            final x = s.extra as Map;
            return Scaffold(body: Text('XEM ${x['id']} ${(x['occurrence'] as DateTime).toIso8601String()}'));
          },
        ),
      ],
    );
    t.view.physicalSize = const Size(360 * 3, 1600 * 3);
    t.view.devicePixelRatio = 3;
    addTearDown(t.view.reset);
    await t.pumpWidget(
      ProviderScope(
        child: MaterialApp.router(
          theme: buildTheme(Brightness.light, AppColors.seeds.first),
          locale: const Locale('vi'),
          supportedLocales: const [Locale('vi')],
          localizationsDelegates: const [GlobalMaterialLocalizations.delegate, GlobalWidgetsLocalizations.delegate, GlobalCupertinoLocalizations.delegate],
          routerConfig: router,
        ),
      ),
    );
    await settle(t);
    return router;
  }

  // ------------------------------------------------------------------ Miền thời gian (thuần)
  group('ScheduleTime / HourRange', () {
    test('SC03/SC04/SC23: 00:00, 23:59 giữ phút; 1440 = 00:00 hôm sau (không có 24:00)', () {
      final d = DateTime(2026, 12, 6);
      expect(ScheduleTime.at(d, 0), DateTime(2026, 12, 6));
      expect(ScheduleTime.at(d, 1439), DateTime(2026, 12, 6, 23, 59));
      expect(ScheduleTime.at(d, 1440), DateTime(2026, 12, 7));
      expect(toIso8601WithOffset(ScheduleTime.at(d, 1440)), startsWith('2026-12-07T00:00:00'));
      expect(ScheduleTime.itemEndFields(1440), {'endTime': '00:00:00', 'endDayOffset': 1});
      expect(ScheduleTime.itemEndFields(1500), {'endTime': '01:00:00', 'endDayOffset': 1});
    });

    test('SC19: snap gần nửa đêm không tràn / không đổi ngày ngầm', () {
      expect(ScheduleTime.clampStart(1440, minLen: 15), 1425);
      expect(ScheduleTime.clampMoveDelta(23 * 60, 60, 15), 45, reason: '23:00 kéo +1h → 23:45');
      expect(ScheduleTime.clampMoveDelta(30, -60, 15), -30, reason: '00:30 kéo −1h → 00:00');
      expect(ScheduleTime.clampEnd(1500, 1380, minLen: 15), 1440);
      expect(ScheduleTime.snap(1439, 15), 1440);
    });

    test('SC21/SC22: thời lượng qua đêm, gợi ý chuyển sang hôm sau chỉ khi cùng ngày', () {
      final s = DateTime(2026, 12, 6, 23), e = DateTime(2026, 12, 7, 2);
      expect(e.difference(s).inMinutes, 180);
      expect(ScheduleTime.durationLabel(180), '3 giờ');
      expect(ScheduleTime.durationLabel(1530), '1 ngày 1 giờ 30 phút');
      expect(ScheduleTime.overnightSuggestion(s, DateTime(2026, 12, 6, 2)), e);
      expect(ScheduleTime.overnightSuggestion(s, e), isNull);
      expect(ScheduleTime.overnightSuggestion(s, null), isNull);
    });

    test('SC24/SC25/SC34: đoạn theo ngày dùng giao khoảng; qua tháng/năm/29-02', () {
      expect(ScheduleTime.segmentOn(DateTime(2026, 12, 6, 23), DateTime(2026, 12, 7, 2), DateTime(2026, 12, 6)), (1380, 1440));
      expect(ScheduleTime.segmentOn(DateTime(2026, 12, 6, 23), DateTime(2026, 12, 7, 2), DateTime(2026, 12, 7)), (0, 120));
      expect(ScheduleTime.segmentOn(DateTime(2026, 12, 6, 23), DateTime(2026, 12, 7), DateTime(2026, 12, 7)), isNull, reason: 'kết thúc 00:00 là biên mở');
      expect(ScheduleTime.spanDays(DateTime(2028, 2, 28, 23), DateTime(2028, 2, 29, 1)), [DateTime(2028, 2, 28), DateTime(2028, 2, 29)]);
      expect(ScheduleTime.spanDays(DateTime(2028, 2, 29, 23), DateTime(2028, 3, 1, 1)), [DateTime(2028, 2, 29), DateTime(2028, 3, 1)]);
      expect(ScheduleTime.spanDays(DateTime(2026, 12, 31, 23, 30), DateTime(2027, 1, 1, 1)), [DateTime(2026, 12, 31), DateTime(2027, 1, 1)]);
      expect(ScheduleTime.spanDays(DateTime(2026, 12, 6, 23), DateTime(2026, 12, 7)), [DateTime(2026, 12, 6)]);
    });

    test('SC30: lịch cả ngày giữ ngày dân sự (ngày kết thúc tính cả), không thành lịch 00:00', () {
      expect(ScheduleTime.spanDays(DateTime(2026, 12, 6), DateTime(2026, 12, 6), allDay: true), [DateTime(2026, 12, 6)]);
      expect(ScheduleTime.spanDays(DateTime(2026, 12, 6), DateTime(2026, 12, 8), allDay: true), [
        DateTime(2026, 12, 6),
        DateTime(2026, 12, 7),
        DateTime(2026, 12, 8),
      ]);
    });

    test('Chỉ báo ngoài khung: đếm trước / sau, đoạn cắt biên được tính', () {
      const r = HourRange(7, 22);
      expect(countOutside([(120, 180), (1380, 1440), (600, 660), (360, 480), (1290, 1350)], r), (2, 2));
    });
  });

  // ------------------------------------------------------------------ Cấu hình
  group('TimeConfig — Giờ ưu tiên', () {
    test('mặc định giữ 06–22 cho người dùng cũ, chế độ Giờ ưu tiên', () {
      store.put(E.appSettings, {...?store.all(E.appSettings).firstOrNull, 'timeConfigJson': null});
      final c = TimeConfig.of(store);
      expect((c.dayStartHour, c.dayEndHour, c.rangeMode), (6, 22, ScheduleRangeMode.priority));
      expect(HourRange.visible(c), const HourRange(6, 22));
    });

    test('SC07: cấu hình hỏng → fallback an toàn, không crash, không ghi đè dữ liệu gốc', () {
      for (final raw in [
        '{"dayStartHour":"x","dayEndHour":30,"remindOptions":["a",5],"snapMinutes":0}',
        '{"dayStartHour":22,"dayEndHour":7}',
        '[1,2,3]',
        '{bad json',
        '{"dayStartHour":null,"dayEndHour":1e400}',
      ]) {
        store.put(E.appSettings, {...?store.all(E.appSettings).firstOrNull, 'timeConfigJson': raw});
        final c = TimeConfig.of(store);
        expect(c.priorityStartHour < c.priorityEndHour, isTrue, reason: raw);
        expect(c.snapMinutes, greaterThan(0), reason: raw);
        expect(HourRange.visible(c).hours, greaterThan(0), reason: raw);
      }
      store.put(E.appSettings, {...?store.all(E.appSettings).firstOrNull, 'timeConfigJson': '{"dayStartHour":22,"dayEndHour":7,"calendar":{"x":1}}'});
      final c = TimeConfig.of(store);
      expect(c.priorityValid, isFalse);
      expect((c.priorityStartHour, c.priorityEndHour), (6, 22));
      TimeConfig.saveRangeMode(store, ScheduleRangeMode.full);
      final saved = jsonDecode(store.all(E.appSettings).first['timeConfigJson'] as String) as Map;
      expect(saved['dayStartHour'], 22, reason: 'không ghi đè giá trị người dùng đã lưu');
      expect(saved['dayEndHour'], 7);
      expect(saved['calendar'], {'x': 1}, reason: 'giữ khoá JSON khác');
      expect(saved['scheduleRangeMode'], ScheduleRangeMode.full);
      expect(TimeConfig.of(store).fullDay, isTrue);
    });

    test('SC06: đổi 07–22 ↔ 00–24 / Cả ngày không sửa dữ liệu lịch', () {
      clearSchedule();
      setCfg(extra: {'holidays': 'keep'});
      putEvent('Sớm', DateTime(2026, 12, 6, 2), DateTime(2026, 12, 6, 3));
      putEvent('Khuya', DateTime(2026, 12, 6, 23, 30), DateTime(2026, 12, 7, 0, 30));
      final before = jsonEncode(store.all(E.events));
      TimeConfig.saveRangeMode(store, ScheduleRangeMode.full);
      TimeConfig.of(store).copyWith(dayStartHour: 0, dayEndHour: 24).save(store);
      TimeConfig.saveRangeMode(store, ScheduleRangeMode.priority);
      expect(jsonEncode(store.all(E.events)), before);
      final c = TimeConfig.of(store);
      expect((c.priorityStartHour, c.priorityEndHour), (0, 24), reason: 'cho phép đặt 00–24');
      expect(jsonDecode(store.all(E.appSettings).first['timeConfigJson'] as String)['holidays'], 'keep');
    });
  });

  // ------------------------------------------------------------------ Chỉ mục: tháng / agenda / lặp lại
  group('ScheduleIndex — giao khoảng thời gian', () {
    test('SC25: lịch qua đêm hiện ở cả hai ngày (một bản ghi, cùng lần gốc); 23:00–00:00 chỉ một ngày', () {
      clearSchedule();
      final d = DateTime(2026, 12, 10);
      final a = putEvent('Qua đêm', DateTime(2026, 12, 10, 23), DateTime(2026, 12, 11, 2));
      final b = putEvent('Tới nửa đêm', DateTime(2026, 12, 10, 23), DateTime(2026, 12, 11));
      final idx = ScheduleIndex.of(store);
      expect(idx.on(d).map((x) => x.$2.id), containsAll([a, b]));
      final next = idx.on(DateTime(2026, 12, 11));
      expect(next.map((x) => x.$2.id), [a]);
      expect(next.single.$1, DateTime(2026, 12, 10, 23), reason: 'segment hôm sau mang occurrence gốc');
      expect(eventDays(ev(a), DateTime(2026, 12, 10, 23)), [d, DateTime(2026, 12, 11)]);
      expect(eventDays(ev(b), DateTime(2026, 12, 10, 23)), [d]);
    });

    test('SC31/SC34: lặp hằng ngày qua đêm giữ thời lượng mọi lần, qua cuối tháng/năm', () {
      clearSchedule();
      final id = putEvent('Ca đêm', DateTime(2026, 12, 30, 22), DateTime(2026, 12, 31, 1), rrule: 'FREQ=DAILY');
      final idx = ScheduleIndex.of(store);
      for (final day in [DateTime(2026, 12, 31), DateTime(2027, 1, 1), DateTime(2027, 1, 2)]) {
        final occ = idx.on(day).where((x) => x.$2.id == id).map((x) => x.$1).toList();
        expect(occ, contains(DateTime(day.year, day.month, day.day - 1, 22)), reason: 'đoạn tiếp diễn từ hôm trước ngày $day');
        expect(occ, contains(DateTime(day.year, day.month, day.day, 22)), reason: 'lần bắt đầu trong ngày $day');
      }
      final e = ev(id);
      expect(eventDays(e, DateTime(2027, 1, 1, 22)), [DateTime(2027, 1, 1), DateTime(2027, 1, 2)]);
      expect(e.endAt!.difference(e.startAt), const Duration(hours: 3));
    });

    test('SC30: lịch cả ngày không lan sang hôm sau', () {
      clearSchedule();
      final id = putEvent('Nghỉ', DateTime(2026, 12, 15), DateTime(2026, 12, 15), allDay: true);
      final idx = ScheduleIndex.of(store);
      expect(idx.on(DateTime(2026, 12, 15)).map((x) => x.$2.id), [id]);
      expect(idx.on(DateTime(2026, 12, 16)), isEmpty);
      expect(ev(id).isAllDay, isTrue);
    });

    test('SC28: hoạt động qua đêm giữ lệch ngày; dữ liệu cũ kết thúc < bắt đầu không tự thành qua đêm', () {
      clearSchedule();
      final e = putEvent('Trực', DateTime(2026, 12, 10, 20), DateTime(2026, 12, 11, 4));
      store.put(E.eventItems, {
        'eventId': e,
        'occurrenceDate': '2026-12-10',
        'startTime': '23:00:00',
        'endTime': '01:00:00',
        'endDayOffset': 1,
        'title': 'Gác',
      });
      store.put(E.eventItems, {'eventId': e, 'occurrenceDate': '2026-12-10', 'startTime': '22:00:00', 'endTime': '01:00:00', 'title': 'Cũ'});
      final idx = ScheduleIndex.of(store);
      final items = idx.itemsOn(e, DateTime(2026, 12, 10));
      final gac = items.firstWhere((i) => i.title == 'Gác'), cu = items.firstWhere((i) => i.title == 'Cũ');
      expect(gac.endAbsMinutes - gac.startMinutes, 120);
      expect(cu.endDayOffset, 0);
      expect(cu.endAbsMinutes, 22 * 60 + 15, reason: 'không suy diễn qua đêm cho dữ liệu cũ');
      final carry = idx.carryOn(e, DateTime(2026, 12, 11));
      expect(carry.map((c) => (c.$1.title, c.$3)), [('Gác', 60)]);
    });
  });

  // ------------------------------------------------------------------ Nhắc nhở
  group('Nhắc theo timestamp thật', () {
    test('SC36/SC37: 00:10 nhắc trước 30 phút → 23:40 hôm trước; 02:00/23:30 không bị loại bởi giờ ưu tiên', () {
      clearSchedule();
      setCfg(start: 7, end: 22);
      final n = DateTime(2026, 12, 6, 8);
      final a = putEvent('Sớm', DateTime(2026, 12, 8, 0, 10), DateTime(2026, 12, 8, 1), remind: 30);
      final b = putEvent('Rạng sáng', DateTime(2026, 12, 8, 2), DateTime(2026, 12, 8, 3), remind: 0);
      final c = putEvent('Khuya', DateTime(2026, 12, 8, 23, 30), DateTime(2026, 12, 9, 0, 30), remind: 10);
      final cands = EventPlanner.candidates(store.all(E.events).map(EventRec.new), n, timeFmt: Fmt.time);
      DateTime at(String id) => cands.firstWhere((x) => x.entityId == id).at;
      expect(at(a), DateTime(2026, 12, 7, 23, 40));
      expect(at(b), DateTime(2026, 12, 8, 2));
      expect(at(c), DateTime(2026, 12, 8, 23, 20));
    });

    test('SC38: sửa / xoá lịch → cập nhật / huỷ đúng thông báo, không trùng', () async {
      clearSchedule();
      final port = _Port();
      store.setMeta(ReminderCoordinator.metaKey, null);
      NotifyPrefs({}).save(store);
      final n = DateTime(2026, 12, 6, 8);
      final coord = ReminderCoordinator(store: store, port: port, owner: () => 'u1', prefs: () => NotifyPrefs.of(store), clock: () => n, mobile: true);
      final id = putEvent('Họp sớm', DateTime(2026, 12, 8, 0, 10), DateTime(2026, 12, 8, 1), remind: 30);
      await coord.runNow();
      List<DateTime> mine() => [
        for (final p in port.pending.values)
          if (p.payload?.startsWith('event:$id') == true) p.at,
      ];
      expect(mine(), [DateTime(2026, 12, 7, 23, 40)]);
      store.put(E.events, {
        ...store.get(E.events, id)!,
        'startAt': toIso8601WithOffset(DateTime(2026, 12, 8, 2)),
        'endAt': toIso8601WithOffset(DateTime(2026, 12, 8, 3)),
      });
      await coord.runNow();
      expect(mine(), [DateTime(2026, 12, 8, 1, 30)], reason: 'sửa giờ: đúng 1 thông báo mới, thông báo cũ đã huỷ');
      store.remove(E.events, id);
      await coord.runNow();
      expect(mine(), isEmpty);
      coord.dispose();
    });
  });

  // ------------------------------------------------------------------ Lưới tuần
  group('Lưới tuần', () {
    late DateTime ws;
    DateTime colDay(int c) => DateTime(ws.year, ws.month, ws.day + c);
    DateTime at(int c, int h, [int m = 0]) => DateTime(ws.year, ws.month, ws.day + c, h, m);
    Rect grid(WidgetTester t) => t.getRect(find.byWidgetPredicate((w) => w is CustomPaint && w.painter.runtimeType.toString() == '_WeekLinesPainter'));

    Future<void> openWeek(WidgetTester t) async {
      await pumpApp(t, const SchedulePage());
      await t.tap(find.byTooltip('Cả tuần'));
      await settle(t);
      expect(t.takeException(), isNull);
    }

    Future<void> longDrag(WidgetTester t, Offset from, Offset by, {bool cancel = false}) async {
      final g = await t.startGesture(from);
      await t.pump(const Duration(milliseconds: 700));
      for (var i = 0; i < 4; i++) {
        await g.moveBy(by / 4);
        await t.pump(const Duration(milliseconds: 16));
      }
      cancel ? await g.cancel() : await g.up();
      await settle(t);
    }

    setUp(() {
      clearSchedule();
      setCfg(start: 7, end: 22);
      ws = TimeConfig.of(store).weekStart(today);
    });

    testWidgets('SC01/SC03/SC05/SC23: khung 07–22 vẫn tạo được 02:00, 00:00 và 23:30 → 00:00 hôm sau', (t) async {
      await openWeek(t);
      expect(find.textContaining('trước 07:00'), findsOneWidget, reason: 'có nút mở rộng trước giờ ưu tiên');
      await t.tap(find.textContaining('trước 07:00'));
      await settle(t);
      var g = grid(t);
      final colW = (g.width - 30) / 7;
      double x(int c) => g.left + 30 + c * colW + colW / 2;
      // Khung đã mở rộng 00–22: 46px mỗi giờ
      await t.tapAt(Offset(x(2), g.top + 2 * 46 + 2));
      await settle(t);
      await t.tapAt(Offset(x(2), g.top + 2 * 46 + 2));
      await settle(t);
      expect(find.text('THEM ${colDay(2).day} 2:00-${colDay(2).day} 3:00'), findsOneWidget, reason: 'SC01: 02:00 không bị kẹp về 07:00');
      GoRouter.of(t.element(find.textContaining('THEM'))).pop();
      await settle(t);

      await t.tapAt(Offset(x(3), g.top + 3));
      await settle(t);
      await t.tapAt(Offset(x(3), g.top + 3));
      await settle(t);
      expect(find.text('THEM ${colDay(3).day} 0:00-${colDay(3).day} 1:00'), findsOneWidget, reason: 'SC03: 00:00 hợp lệ');
      GoRouter.of(t.element(find.textContaining('THEM'))).pop();
      await settle(t);

      // Chế độ Cả ngày: 23:30 → kết thúc 00:00 hôm sau (không "24:00")
      await t.tap(find.text('Cả ngày').last);
      await settle(t);
      expect(TimeConfig.of(store).fullDay, isTrue);
      g = grid(t);
      await t.tapAt(Offset(x(4), g.top + 23.5 * 46 + 4));
      await settle(t);
      await t.tapAt(Offset(x(4), g.top + 23.5 * 46 + 4));
      await settle(t);
      expect(find.text('THEM ${colDay(4).day} 23:30-${colDay(5).day} 0:00'), findsOneWidget, reason: 'SC23');
      expect(t.takeException(), isNull);
    });

    testWidgets('SC13/SC14/SC15/SC17/SC18: kéo/giãn vượt giờ ưu tiên lưu đúng giờ đích; huỷ gesture không lưu', (t) async {
      final late = putEvent('Tối', at(1, 21), at(1, 22));
      final early = putEvent('Sáng', at(2, 8), at(2, 9));
      final wide = putEvent('Chiều', at(3, 19), at(3, 20));
      final move = putEvent('Họp', at(4, 10), at(4, 11));
      await openWeek(t);
      final g = grid(t);
      final colW = (g.width - 30) / 7;

      await longDrag(t, t.getCenter(find.text('Tối')), const Offset(0, 92));
      expect(ev(late).startAt, at(1, 23), reason: 'SC13: kéo qua 22:00 lưu đúng 23:00');
      expect(ev(late).endAt, at(2, 0), reason: 'kết thúc 00:00 hôm sau, giữ thời lượng 1 giờ');

      // SC17: huỷ gesture giữa chừng → không lưu
      final before = jsonEncode(store.get(E.events, early));
      await longDrag(t, t.getCenter(find.text('Sáng')), const Offset(0, -46), cancel: true);
      expect(jsonEncode(store.get(E.events, early)), before, reason: 'SC17');
      await t.tapAt(Offset(g.left + 30 + 6 * colW + 5, g.top + 5)); // bỏ chọn
      await settle(t);

      await longDrag(t, t.getCenter(find.text('Sáng')), const Offset(0, -92));
      expect(ev(early).startAt, at(2, 6), reason: 'SC14: kéo về trước 07:00 lưu 06:00');
      expect(ev(early).endAt, at(2, 7));

      // SC15: chọn (giữ không kéo) rồi kéo núm giãn tới 22:30 (vượt 22:00)
      await longDrag(t, t.getCenter(find.text('Chiều')), Offset.zero);
      final handle = Offset(g.left + 30 + 4 * colW - 8, g.top + (20 - 7) * 46.0);
      await t.dragFrom(handle, const Offset(0, 115));
      await settle(t);
      expect(ev(wide).startAt, at(3, 19));
      expect(ev(wide).endAt, at(3, 22, 30), reason: 'SC15: thời lượng 3,5 giờ');

      // SC18: kéo sang cột kế + xuống 1 giờ → đúng ngày và giờ
      await t.tapAt(Offset(g.left + 30 + 6 * colW + 5, g.top + 5));
      await settle(t);
      await longDrag(t, t.getCenter(find.text('Họp')), Offset(colW, 46));
      expect(ev(move).startAt, at(5, 11));
      expect(ev(move).endAt, at(5, 12));
      expect(t.takeException(), isNull);
    });

    testWidgets('SC19/SC24/SC26/SC30: Cả ngày — snap gần nửa đêm, lịch qua đêm 2 đoạn cùng ID, chạm đoạn sau mở lần gốc', (t) async {
      setCfg(start: 7, end: 22, mode: ScheduleRangeMode.full);
      final nearMid = putEvent('Khuya', at(1, 23), at(1, 23, 30));
      final over = putEvent('Qua đêm', at(3, 22), at(4, 2));
      putEvent('Dài', at(5, 10), at(6, 14)); // ≥ 24 giờ → hàng cả ngày mỗi ngày
      putEvent('Nghỉ', colDay(0), colDay(0), allDay: true);
      await openWeek(t);

      expect(find.text('Qua đêm'), findsNWidgets(2), reason: 'SC24: 2 đoạn');
      expect(find.text('Dài'), findsNWidgets(2));
      expect(find.text('Nghỉ'), findsOneWidget, reason: 'SC30: cả ngày ở hàng trên, không thành khối giờ');

      await longDrag(t, t.getCenter(find.text('Khuya')), const Offset(0, 46));
      expect(ev(nearMid).startAt, at(1, 23, 45), reason: 'SC19: kẹp 23:45, không đổi ngày ngầm');
      expect(ev(nearMid).endAt, at(2, 0, 15));

      final segs = find.text('Qua đêm');
      final second = t.getCenter(segs.at(0)).dx > t.getCenter(segs.at(1)).dx ? segs.at(0) : segs.at(1);
      await t.tap(second);
      await settle(t);
      expect(find.text('XEM $over ${at(3, 22).toIso8601String()}'), findsOneWidget, reason: 'SC26: đoạn hôm sau mở đúng lần gốc');
      expect(t.takeException(), isNull);
    });

    testWidgets('SC07: cấu hình hỏng không làm sập lưới tuần', (t) async {
      store.put(E.appSettings, {...store.all(E.appSettings).first, 'timeConfigJson': '{"dayStartHour":"a","dayEndHour":-3,"snapMinutes":"x"}'});
      putEvent('Họp', at(2, 10), at(2, 11));
      await openWeek(t);
      expect(find.text('Họp'), findsOneWidget);
    });
  });

  // ------------------------------------------------------------------ Timeline hoạt động trong ngày
  group('Timeline hoạt động', () {
    late String eid;
    final day = today.add(const Duration(days: 5));

    setUp(() {
      clearSchedule();
      setCfg(start: 7, end: 22);
      eid = putEvent('Chuyến đi', DateTime(day.year, day.month, day.day, 6), DateTime(day.year, day.month, day.day + 1, 6));
    });

    Widget page() => Consumer(
      builder: (_, ref, _) {
        ref.watchTables(scheduleTables);
        return Scaffold(
          body: ListView(
            padding: const EdgeInsets.all(12),
            children: [DayTimeline(event: ev(eid), day: day)],
          ),
        );
      },
    );

    List<EventItemRec> items() => store.all(E.eventItems).map(EventItemRec.new).where((i) => i.eventId == eid).toList();

    testWidgets('SC05/SC27: ngày trống mở rộng được 24h; thêm hoạt động 02:00 lưu và hiển thị đúng', (t) async {
      await pumpApp(t, page());
      expect(find.text('07:00'), findsOneWidget);
      expect(find.text('00:00'), findsNothing);
      await t.tap(find.text('Mở rộng trước 07:00'));
      await settle(t);
      await t.ensureVisible(find.text('Mở rộng sau 22:00'));
      await settle(t);
      await t.tap(find.text('Mở rộng sau 22:00'));
      await settle(t);
      expect(find.text('00:00'), findsOneWidget);
      expect(find.text('24:00'), findsOneWidget, reason: 'SC05: đủ 00–24');

      await t.ensureVisible(find.text('02:00'));
      await settle(t);
      final label = t.getTopLeft(find.text('02:00'));
      await t.tapAt(Offset(label.dx + 120, label.dy + 7 + 10));
      await settle(t);
      expect(find.text('02:00'), findsWidgets);
      await t.enterText(find.byType(TextField).first, 'Ngủ');
      await t.tap(find.text('Thêm'));
      await settle(t);
      final it = items().single;
      expect((it.m['startTime'], it.m['endTime'], it.endDayOffset), ('02:00:00', '03:00:00', 0));
      expect(find.text('02:00 – 03:00'), findsOneWidget);
      expect(t.takeException(), isNull);
    });

    testWidgets('SC10/SC27: giờ ưu tiên có chỉ báo hoạt động ngoài khung, bấm để hiện', (t) async {
      store.put(E.eventItems, {'eventId': eid, 'occurrenceDate': Fmt.isoDate(day), 'startTime': '02:00:00', 'endTime': '03:00:00', 'title': 'Đón khách'});
      store.put(E.eventItems, {'eventId': eid, 'occurrenceDate': Fmt.isoDate(day), 'startTime': '23:00:00', 'endTime': '23:30:00', 'title': 'Ngủ'});
      await pumpApp(t, page());
      expect(find.text('Đón khách'), findsNothing);
      expect(find.text('1 hoạt động trước 07:00 · Hiện'), findsOneWidget);
      expect(find.text('1 hoạt động sau 22:00 · Hiện'), findsOneWidget);
      await t.tap(find.text('1 hoạt động trước 07:00 · Hiện'));
      await settle(t);
      expect(find.text('Đón khách'), findsOneWidget);
    });

    testWidgets('SC29/SC23/SC28: Cả ngày — kéo / giãn hoạt động qua 24:00 giữ thời lượng, lưu lệch ngày (không 24:00)', (t) async {
      setCfg(start: 7, end: 22, mode: ScheduleRangeMode.full);
      store.put(E.eventItems, {'eventId': eid, 'occurrenceDate': Fmt.isoDate(day), 'startTime': '21:00:00', 'endTime': '22:00:00', 'title': 'Ăn tối'});
      store.put(E.eventItems, {'eventId': eid, 'occurrenceDate': Fmt.isoDate(day), 'startTime': '18:00:00', 'endTime': '19:00:00', 'title': 'Dạo'});
      await pumpApp(t, page());
      // Dời "Ăn tối" xuống 2 giờ (88px/giờ)
      final g = await t.startGesture(t.getCenter(find.text('Ăn tối')));
      await t.pump(const Duration(milliseconds: 700));
      for (var i = 0; i < 4; i++) {
        await g.moveBy(const Offset(0, 44));
        await t.pump(const Duration(milliseconds: 16));
      }
      await g.up();
      await settle(t);
      final moved = items().firstWhere((i) => i.title == 'Ăn tối');
      expect((moved.m['startTime'], moved.m['endTime'], moved.endDayOffset), ('23:00:00', '00:00:00', 1));
      expect(moved.endAbsMinutes - moved.startMinutes, 60, reason: 'giữ thời lượng');

      // Giãn "Dạo" từ 19:00 tới 01:00 hôm sau là ngoài trục ngày → kẹp 24:00 = 00:00 hôm sau
      final bar = t.getBottomLeft(find.text('Dạo'));
      final rect = t.getRect(find.ancestor(of: find.text('Dạo'), matching: find.byType(AnimatedPositioned)).first);
      await t.dragFrom(Offset(rect.center.dx, rect.bottom - 6), const Offset(0, 88.0 * 6));
      await settle(t);
      expect(bar.dy, isNonZero);
      final res = items().firstWhere((i) => i.title == 'Dạo');
      expect((res.m['startTime'], res.m['endTime'], res.endDayOffset), ('18:00:00', '00:00:00', 1));
      expect(t.takeException(), isNull);
    });

    testWidgets('SC28: hoạt động qua đêm hiện phần tiếp diễn ở hôm sau, chạm mở hoạt động gốc', (t) async {
      store.put(E.eventItems, {
        'eventId': eid,
        'occurrenceDate': Fmt.isoDate(day),
        'startTime': '23:00:00',
        'endTime': '08:00:00',
        'endDayOffset': 1,
        'title': 'Tàu đêm',
      });
      final next = day.add(const Duration(days: 1));
      await pumpApp(
        t,
        Scaffold(
          body: ListView(
            children: [DayTimeline(event: ev(eid), day: next)],
          ),
        ),
      );
      expect(find.text('Tàu đêm'), findsOneWidget);
      expect(find.text('← 23:00 – 08:00'), findsOneWidget);
      await t.tap(find.text('Tàu đêm'));
      await settle(t);
      expect(find.text('Sửa hoạt động'), findsOneWidget);
      expect(find.text('Kết thúc · hôm sau'), findsOneWidget);
    });
  });

  // ------------------------------------------------------------------ Form thêm / sửa lịch
  group('Form lịch trình', () {
    setUp(() {
      clearSchedule();
      setCfg(start: 7, end: 22);
    });

    Future<Map<String, dynamic>?> saveForm(WidgetTester t, DateTime start, DateTime end, {String title = 'Lịch'}) async {
      await pumpApp(t, EventEditPage(date: start, endDate: end, timed: true));
      await t.enterText(find.byType(TextField).first, title);
      await t.tap(find.text('Tạo lịch trình'));
      await settle(t);
      return store.all(E.events).where((e) => e['title'] == title).firstOrNull;
    }

    testWidgets('SC02: tạo 23:30 qua form → không kẹp 22:00', (t) async {
      final s = DateTime(2026, 12, 6, 23, 30);
      final saved = await saveForm(t, s, DateTime(2026, 12, 7, 0, 30));
      expect(EventRec(saved!).startAt, s);
      expect(EventRec(saved).endAt, DateTime(2026, 12, 7, 0, 30));
    });

    testWidgets('SC04/SC20/SC23: 23:59 giữ đúng phút (không snap); kết thúc 00:00 hôm sau, không lưu 24:00', (t) async {
      final saved = await saveForm(t, DateTime(2026, 12, 6, 23, 59), DateTime(2026, 12, 7));
      expect(EventRec(saved!).startAt, DateTime(2026, 12, 6, 23, 59));
      expect(saved['endAt'] as String, startsWith('2026-12-07T00:00:00'));
      expect(saved['endAt'] as String, isNot(contains('T24')));
    });

    testWidgets('SC21: 23:00 → 02:00 hôm sau hiện thời lượng 3 giờ', (t) async {
      await pumpApp(t, EventEditPage(date: DateTime(2026, 12, 6, 23), endDate: DateTime(2026, 12, 7, 2), timed: true));
      expect(find.textContaining('3 giờ'), findsWidgets);
      expect(find.text('Chuyển sang hôm sau'), findsNothing);
    });

    testWidgets('SC22: kết thúc sớm hơn bắt đầu cùng ngày → cảnh báo, xác nhận +1 ngày mới lưu', (t) async {
      await pumpApp(t, EventEditPage(date: DateTime(2026, 12, 6, 23), endDate: DateTime(2026, 12, 6, 2), timed: true));
      expect(find.text('Chuyển sang hôm sau'), findsOneWidget);
      expect(find.textContaining('Thời lượng sẽ là 3 giờ'), findsOneWidget);
      await t.enterText(find.byType(TextField).first, 'Ca đêm');
      await t.tap(find.text('Tạo lịch trình'));
      await settle(t);
      expect(store.all(E.events).where((e) => e['title'] == 'Ca đêm'), isEmpty, reason: 'không âm thầm suy diễn');
      await t.tap(find.text('Chuyển sang hôm sau'));
      await settle(t);
      await t.tap(find.text('Tạo lịch trình'));
      await settle(t);
      final e = EventRec(store.all(E.events).firstWhere((e) => e['title'] == 'Ca đêm'));
      expect(e.startAt, DateTime(2026, 12, 6, 23));
      expect(e.endAt, DateTime(2026, 12, 7, 2));
    });

    testWidgets('Bấm lưu 2 lần nhanh không tạo trùng lịch', (t) async {
      await pumpApp(t, EventEditPage(date: DateTime(2026, 12, 6, 2), endDate: DateTime(2026, 12, 6, 3), timed: true));
      await t.enterText(find.byType(TextField).first, 'Một lần');
      await t.tap(find.text('Tạo lịch trình'));
      await t.tap(find.text('Tạo lịch trình'), warnIfMissed: false);
      await settle(t);
      expect(store.all(E.events).where((e) => e['title'] == 'Một lần'), hasLength(1));
    });
  });
}
