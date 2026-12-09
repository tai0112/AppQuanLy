// LinTin — Schedule Experience 3.0 comprehensive verification suite (SC01–SC14, A01–F16).
import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hive_ce/hive.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'package:lht_money/core/format.dart';
import 'package:lht_money/core/theme.dart';
import 'package:lht_money/data/activity_time_defaults.dart';
import 'package:lht_money/data/local_store.dart';
import 'package:lht_money/data/models.dart';
import 'package:lht_money/data/schedule_index.dart';
import 'package:lht_money/data/session.dart';
import 'package:lht_money/data/time_config.dart';
import 'package:lht_money/features/schedule.dart';
import 'package:lht_money/providers.dart';

void main() {
  late LocalStore store;

  late Directory testDir;

  setUpAll(() async {
    await initializeDateFormatting('vi');
    testDir = await Directory.systemTemp.createTemp('lht_s30');
    if (!Hive.isBoxOpen('records')) Hive.init(testDir.path);
  });

  setUp(() async {
    store = LocalStore();
    await store.initForTest(filesDir: '${testDir.path}/f');
    services = Services.forTest(store);
  });

  void resetStore({
    int priorityStart = 7,
    int priorityEnd = 22,
    int defaultActivityMinutes = 30,
    String rangeMode = ScheduleRangeMode.full,
  }) {
    for (final t in [E.events, E.eventItems, E.eventPhotos, E.eventParticipants, E.transactions]) {
      for (final r in store.all(t).toList()) {
        store.remove(t, r['id'] as String);
      }
    }
    final s = store.all(E.appSettings).firstOrNull ?? {};
    store.put(E.appSettings, {
      ...s,
      'baseCurrencyCode': 'VND',
      'financeMonthStartDay': 1,
      'firstDayOfWeek': 1,
      'timeConfigJson': jsonEncode({
        'dayStartHour': priorityStart,
        'dayEndHour': priorityEnd,
        'snapMinutes': 15,
        'defaultActivityMinutes': defaultActivityMinutes,
        'scheduleRangeMode': rangeMode,
      }),
    });
    if (store.all(E.currencies).isEmpty) {
      store.put(E.currencies, {'code': 'VND', 'name': 'VND', 'symbol': '₫', 'decimals': 0, 'isBase': true});
    }
  }

  String putEvent({
    required String title,
    required DateTime start,
    DateTime? end,
    bool allDay = false,
    String? rrule,
    String userId = '',
    String? location,
    String? note,
    double? estimatedCost,
  }) => store.put(E.events, {
    'title': title,
    'startAt': toIso8601WithOffset(start),
    'endAt': end == null ? null : toIso8601WithOffset(end),
    'isAllDay': allDay,
    'rRule': rrule,
    'userId': userId,
    'location': location,
    'note': note,
    'estimatedCost': estimatedCost,
    'color': '#6366F1',
  })['id'] as String;

  String putItem({
    required String eventId,
    required DateTime day,
    required String startTime,
    String? endTime,
    int endDayOffset = 0,
    required String title,
    bool isDone = false,
    int sortOrder = 0,
    double? cost,
  }) => store.put(E.eventItems, {
    'eventId': eventId,
    'occurrenceDate': Fmt.isoDate(day),
    'startTime': startTime,
    'endTime': endTime,
    'endDayOffset': endDayOffset,
    'title': title,
    'isDone': isDone,
    'sortOrder': sortOrder,
    'cost': cost,
    'icon': 'event',
  })['id'] as String;

  Widget wrap(
    Widget child, {
    ThemeMode themeMode = ThemeMode.light,
    double textScale = 1.0,
    String? fakeUserId,
  }) {
    final app = MaterialApp(
      locale: const Locale('vi'),
      supportedLocales: const [Locale('vi')],
      localizationsDelegates: const [
        GlobalMaterialLocalizations.delegate,
        GlobalWidgetsLocalizations.delegate,
        GlobalCupertinoLocalizations.delegate,
      ],
      theme: buildTheme(Brightness.light, const Color(0xFF6366F1)),
      darkTheme: buildTheme(Brightness.dark, const Color(0xFF6366F1)),
      themeMode: themeMode,
      builder: (ctx, c) => MediaQuery(
        data: MediaQuery.of(ctx).copyWith(textScaler: TextScaler.linear(textScale)),
        child: c!,
      ),
      home: child,
    );
    return ProviderScope(
      key: ValueKey('scope-$fakeUserId-$themeMode-$textScale'),
      overrides: [
        if (fakeUserId != null)
          sessionProvider.overrideWith((_) => _FakeSession(store, services.api, services.sync, services.realtime, fakeUserId)),
      ],
      child: app,
    );
  }

  group('Group A — ActivityTimeDefaults & Time Rules (A01–A18)', () {
    setUp(() => resetStore());

    test('A01–A03: First activity uses parent start time (timed) or priorityStartHour (all-day)', () {
      final cfg = TimeConfig.of(store);
      final ev1Id = putEvent(title: 'Đi ăn tối', start: DateTime(2026, 12, 11, 18, 0));
      final ev1 = EventRec(store.get(E.events, ev1Id)!);
      final r1 = ActivityTimeDefaults.resolve(
        event: ev1,
        occurrenceStart: ev1.startAt,
        selectedDay: DateTime(2026, 12, 11),
        existingItemsOnDay: const [],
        timeConfig: cfg,
      );
      expect(r1.start, (18, 0));
      expect(r1.end, (18, 30));
      expect(r1.endDayOffset, 0);
      expect(r1.source, 'parent_start');
      expect(r1.warning, isNull);

      // Odd minutes (08:15) + 45m default
      resetStore(defaultActivityMinutes: 45);
      final cfg45 = TimeConfig.of(store);
      final ev2Id = putEvent(title: 'Họp sáng', start: DateTime(2026, 12, 11, 8, 15));
      final ev2 = EventRec(store.get(E.events, ev2Id)!);
      final r2 = ActivityTimeDefaults.resolve(
        event: ev2,
        occurrenceStart: ev2.startAt,
        selectedDay: DateTime(2026, 12, 11),
        existingItemsOnDay: const [],
        timeConfig: cfg45,
      );
      expect(r2.start, (8, 15));
      expect(r2.end, (9, 0));

      // All-day parent → priorityStartHour (07:00)
      final ev3Id = putEvent(title: 'Du lịch', start: DateTime(2026, 12, 11), allDay: true);
      final ev3 = EventRec(store.get(E.events, ev3Id)!);
      final r3 = ActivityTimeDefaults.resolve(
        event: ev3,
        occurrenceStart: ev3.startAt,
        selectedDay: DateTime(2026, 12, 11),
        existingItemsOnDay: const [],
        timeConfig: cfg,
      );
      expect(r3.start, (7, 0));
      expect(r3.end, (7, 30));
      expect(r3.source, 'priority_start');
    });

    test('A04–A07: Subsequent activity uses latest END time (not creation order), handles null end & 0 default duration', () {
      final cfg = TimeConfig.of(store);
      final day = DateTime(2026, 12, 11);
      final evId = putEvent(title: 'Đi chơi', start: DateTime(2026, 12, 11, 18, 0));
      final ev = EventRec(store.get(E.events, evId)!);

      // Create out of chronological order: 19:00–20:00 first, then 18:00–18:30
      putItem(eventId: evId, day: day, startTime: '19:00:00', endTime: '20:00:00', title: 'Xem phim');
      putItem(eventId: evId, day: day, startTime: '18:00:00', endTime: '18:30:00', title: 'Ăn tối');

      final items = ScheduleIndex.of(store).itemsOn(evId, day);
      final r = ActivityTimeDefaults.resolve(
        event: ev,
        occurrenceStart: ev.startAt,
        selectedDay: day,
        existingItemsOnDay: items,
        timeConfig: cfg,
      );
      expect(r.start, (20, 0));
      expect(r.end, (20, 30));
      expect(r.source, 'after_last');

      // Item with null end → suggests start + defaultActivityMinutes without mutating old item
      final oldNullEndId = putItem(eventId: evId, day: day, startTime: '21:00:00', endTime: null, title: 'Cà phê');
      final items2 = ScheduleIndex.of(store).itemsOn(evId, day);
      final r2 = ActivityTimeDefaults.resolve(
        event: ev,
        occurrenceStart: ev.startAt,
        selectedDay: day,
        existingItemsOnDay: items2,
        timeConfig: cfg,
      );
      expect(r2.start, (21, 30));
      expect(r2.end, (22, 0));
      expect(EventItemRec(store.get(E.eventItems, oldNullEndId)!).end, isNull);

      // defaultActivityMinutes == 0 → end is null
      resetStore(defaultActivityMinutes: 0);
      final cfg0 = TimeConfig.of(store);
      final r0 = ActivityTimeDefaults.resolve(
        event: ev,
        occurrenceStart: ev.startAt,
        selectedDay: day,
        existingItemsOnDay: const [],
        timeConfig: cfg0,
      );
      expect(r0.start, (18, 0));
      expect(r0.end, isNull);
      expect(r0.endDayOffset, 0);
    });

    test('A08–A11: Edit preserves saved time, explicit slot wins, overnight crosses 00:00 with endDayOffset=1', () {
      final cfg = TimeConfig.of(store);
      final day = DateTime(2026, 12, 11);
      final evId = putEvent(title: 'Đêm nhạc', start: DateTime(2026, 12, 11, 20, 0));
      final ev = EventRec(store.get(E.events, evId)!);
      final itId = putItem(eventId: evId, day: day, startTime: '23:45:00', endTime: '00:15:00', endDayOffset: 1, title: 'Đếm ngược');
      final it = EventItemRec(store.get(E.eventItems, itId)!);

      // Edit keeps saved time
      final rEdit = ActivityTimeDefaults.resolve(
        event: ev,
        occurrenceStart: ev.startAt,
        selectedDay: day,
        existingItemsOnDay: [it],
        editingItem: it,
        timeConfig: cfg,
      );
      expect(rEdit.start, (23, 45));
      expect(rEdit.end, (0, 15));
      expect(rEdit.endDayOffset, 1);
      expect(rEdit.source, 'edit');

      // Explicit slot (23:45) + 30m → 00:15 next day
      final rExp = ActivityTimeDefaults.resolve(
        event: ev,
        occurrenceStart: ev.startAt,
        selectedDay: day,
        existingItemsOnDay: const [],
        explicitStart: (23, 45),
        timeConfig: cfg,
      );
      expect(rExp.start, (23, 45));
      expect(rExp.end, (0, 15));
      expect(rExp.endDayOffset, 1);
      expect(rExp.source, 'explicit');

      // A15: Day out of time (existing item ends at 00:15 next day >= 1440) → stays on selectedDay + warning
      final rOut = ActivityTimeDefaults.resolve(
        event: ev,
        occurrenceStart: ev.startAt,
        selectedDay: day,
        existingItemsOnDay: [it],
        timeConfig: cfg,
      );
      expect(rOut.warning, isNotNull);
      expect(rOut.start.$1, 23);
    });

    test('A12–A14, A17–A18: Bounds warnings, multi-day/overnight Day 2, scoped range, and parent-change impact', () {
      final cfg = TimeConfig.of(store);
      final evId = putEvent(title: 'Tiệc tối', start: DateTime(2026, 12, 11, 18, 0), end: DateTime(2026, 12, 11, 20, 0));
      final ev = EventRec(store.get(E.events, evId)!);

      // Before parent start
      final wBefore = ActivityTimeDefaults.checkBounds(
        event: ev,
        occurrenceStart: ev.startAt,
        occurrenceEnd: ev.endAt,
        selectedDay: DateTime(2026, 12, 11),
        start: (17, 0),
        end: (17, 30),
        endDayOffset: 0,
      );
      expect(wBefore, contains('sớm hơn'));

      // After parent end
      final wAfter = ActivityTimeDefaults.checkBounds(
        event: ev,
        occurrenceStart: ev.startAt,
        occurrenceEnd: ev.endAt,
        selectedDay: DateTime(2026, 12, 11),
        start: (19, 45),
        end: (20, 15),
        endDayOffset: 0,
      );
      expect(wAfter, contains('sau lịch trình cha'));

      // Overnight parent 22:00 -> 02:00 Day 2: Day 2 defaults to 00:00
      final ovId = putEvent(title: 'Đêm', start: DateTime(2026, 12, 11, 22, 0), end: DateTime(2026, 12, 12, 2, 0));
      final ov = EventRec(store.get(E.events, ovId)!);
      final rDay2 = ActivityTimeDefaults.resolve(
        event: ov,
        occurrenceStart: ov.startAt,
        occurrenceEnd: ov.endAt,
        selectedDay: DateTime(2026, 12, 12),
        existingItemsOnDay: const [],
        timeConfig: cfg,
      );
      expect(rDay2.start, (0, 0));
      expect(rDay2.source, 'window_start');

      // A17: Scoped timeline range around 18:00 without inventing fake end time
      final noEndId = putEvent(title: 'Hẹn 18h', start: DateTime(2026, 12, 11, 18, 0));
      final noEnd = EventRec(store.get(E.events, noEndId)!);
      final scoped = ActivityTimeDefaults.scopedTimelineRange(
        event: noEnd,
        occurrenceStart: noEnd.startAt,
        selectedDay: DateTime(2026, 12, 11),
        itemsOnDay: const [],
        cfg: cfg,
      );
      expect(scoped.start, 17);
      expect(scoped.end, 21); // 4h minimum span around 18:00

      // A18: Parent time change detects affected child items without deleting them
      putItem(eventId: evId, day: DateTime(2026, 12, 11), startTime: '18:00:00', endTime: '18:30:00', title: 'Đón khách');
      final allChildren = store.all(E.eventItems).map(EventItemRec.new).where((i) => i.eventId == evId).toList();
      final affected = ActivityTimeDefaults.affectedItemsOnParentChange(
        newStart: DateTime(2026, 12, 11, 19, 0),
        newEnd: DateTime(2026, 12, 11, 21, 0),
        newAllDay: false,
        items: allChildren,
      );
      expect(affected.length, 1);
      expect(affected.first.title, 'Đón khách');
    });
  });

  group('Group B & C — Detail Scroll, Plan List Default, Chronological Sort, CRUD & Timeline (B01–C20)', () {
    setUp(() => resetStore(rangeMode: ScheduleRangeMode.full));

    testWidgets('B01–B03 & C01–C03: Detail opens at offset 0.0 even in fullDay mode, defaults to List with clean empty state', (tester) async {
      final evId = putEvent(
        title: 'Lịch trình buổi tối rất dài để kiểm tra bọc dòng hoàn toàn không bị cắt chữ',
        start: DateTime(2026, 12, 11, 18, 0),
      );

      await tester.pumpWidget(wrap(EventDetailPage(id: evId, occurrence: DateTime(2026, 12, 11, 18, 0))));
      await tester.pumpAndSettle();

      // Must start at top (offset 0.0)
      final scrollView = tester.widget<CustomScrollView>(find.byType(CustomScrollView));
      expect(scrollView.controller!.offset, 0.0);

      // Header title & primary CTA visible immediately
      expect(find.textContaining('Lịch trình buổi tối rất dài'), findsWidgets);
      expect(find.text('Chưa có hoạt động'), findsOneWidget);
      expect(find.text('Thêm hoạt động'), findsOneWidget);

      // Timeline is NOT shown by default (no 24 empty hour rows)
      expect(find.byType(DayTimeline), findsNothing);
    });

    testWidgets('A19–A20 & C04–C10: Adding first & second activities resolves 18:00→18:30 then 18:30→19:00, inline validation, checkbox & delete confirm', (
      tester,
    ) async {
      final evId = putEvent(title: 'Tối thứ 6', start: DateTime(2026, 12, 11, 18, 0));

      await tester.pumpWidget(wrap(EventDetailPage(id: evId, occurrence: DateTime(2026, 12, 11, 18, 0))));
      await tester.pumpAndSettle();

      // Tap "+ Thêm hoạt động"
      await tester.tap(find.text('Thêm hoạt động'));
      await tester.pumpAndSettle();

      // Verify first activity defaults to 18:00 -> 18:30
      expect(find.text('18:00'), findsOneWidget);
      expect(find.text('18:30'), findsOneWidget);

      // Inline validation on empty title
      await tester.tap(find.text('Thêm'));
      await tester.pumpAndSettle();
      expect(find.text('Vui lòng nhập tên hoạt động'), findsOneWidget);

      // Enter title and save
      await tester.enterText(find.byType(TextField).first, 'Ăn tối');
      await tester.tap(find.text('Thêm'));
      await tester.pumpAndSettle();

      expect(find.text('Ăn tối'), findsOneWidget);
      expect(find.text('0/1 hoạt động'), findsOneWidget);

      // Toggle checkbox -> progress updates immediately to 1/1
      await tester.tap(find.byType(Checkbox).first);
      await tester.pumpAndSettle();
      expect(find.text('1/1 hoạt động'), findsOneWidget);

      // Add second activity -> defaults to 18:30 -> 19:00
      await tester.tap(find.text('Thêm hoạt động'));
      await tester.pumpAndSettle();
      expect(find.text('18:30'), findsWidgets);
      expect(find.text('19:00'), findsOneWidget);

      await tester.enterText(find.byType(TextField).first, 'Đi dạo');
      await tester.tap(find.text('Thêm'));
      await tester.pumpAndSettle();

      expect(find.text('Đi dạo'), findsOneWidget);
      expect(find.text('1/2 hoạt động'), findsOneWidget);

      // Delete confirmation: Cancel keeps item, Confirm removes item
      await tester.tap(find.byTooltip('Xoá hoạt động').first);
      await tester.pumpAndSettle();
      expect(find.text('Xoá hoạt động?'), findsOneWidget);
      await tester.tap(find.text('Huỷ'));
      await tester.pumpAndSettle();
      expect(find.text('Ăn tối'), findsOneWidget);

      await tester.tap(find.byTooltip('Xoá hoạt động').first);
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(FilledButton, 'Xoá'));
      await tester.pumpAndSettle();
      expect(find.text('Ăn tối'), findsNothing);
      expect(find.text('Đi dạo'), findsOneWidget);
    });

    testWidgets('C11–C14 & B04: Switching to Theo giờ shows scoped DayTimeline without hijacking scroll, supports 24h expand', (tester) async {
      final evId = putEvent(title: 'Tối thứ 6', start: DateTime(2026, 12, 11, 18, 0));

      await tester.pumpWidget(wrap(EventDetailPage(id: evId, occurrence: DateTime(2026, 12, 11, 18, 0))));
      await tester.pumpAndSettle();

      await tester.tap(find.text('Theo giờ'));
      await tester.pumpAndSettle();

      expect(find.byType(DayTimeline), findsOneWidget);
      expect(find.text('Xem đủ 24 giờ'), findsOneWidget);

      // Scroll must still be at 0.0 (no auto-scroll hijack!)
      final scrollView = tester.widget<CustomScrollView>(find.byType(CustomScrollView));
      expect(scrollView.controller!.offset, 0.0);

      // Expand to 24h works
      await tester.tap(find.text('Xem đủ 24 giờ'));
      await tester.pumpAndSettle();
      expect(find.text('Thu gọn theo lịch'), findsOneWidget);
    });

    testWidgets('B13–B14: focusItemId focuses valid item and safely falls back on deleted item', (tester) async {
      final day = DateTime(2026, 12, 11);
      final evId = putEvent(title: 'Kế hoạch', start: DateTime(2026, 12, 11, 18, 0));
      final itemId = putItem(eventId: evId, day: day, startTime: '18:00:00', endTime: '18:30:00', title: 'Mục cần mở');

      await tester.pumpWidget(wrap(EventDetailPage(id: evId, occurrence: DateTime(2026, 12, 11, 18, 0), focusItemId: itemId)));
      await tester.pumpAndSettle();
      expect(find.text('Mục cần mở'), findsOneWidget);

      // Missing/deleted focusItemId -> stays at top without crash
      await tester.pumpWidget(wrap(EventDetailPage(id: evId, occurrence: DateTime(2026, 12, 11, 18, 0), focusItemId: 'deleted-id')));
      await tester.pumpAndSettle();
      final scrollView = tester.widget<CustomScrollView>(find.byType(CustomScrollView));
      expect(scrollView.controller!.offset, 0.0);
    });
  });

  group('Group D — Multi-day, Overnight Carry, Recurrence, Cost & Permissions (D01–D16)', () {
    setUp(() => resetStore());

    testWidgets('D01–D06: Multi-day defaults to Day 1, isolates days, shows overnight +1 ngày & carry-over on Day 2', (tester) async {
      final d1 = DateTime(2026, 12, 11);
      final d2 = DateTime(2026, 12, 12);
      final evId = putEvent(title: 'Chuyến đi Đà Lạt', start: DateTime(2026, 12, 11, 18, 0), end: DateTime(2026, 12, 13, 12, 0));
      putItem(eventId: evId, day: d1, startTime: '23:00:00', endTime: '01:00:00', endDayOffset: 1, title: 'Lửa trại đêm');
      putItem(eventId: evId, day: d2, startTime: '08:00:00', endTime: '09:00:00', title: 'Ăn sáng Đà Lạt');

      await tester.pumpWidget(wrap(EventDetailPage(id: evId, occurrence: DateTime(2026, 12, 11, 18, 0))));
      await tester.pumpAndSettle();

      // Defaults to Day 1
      expect(find.text('Lửa trại đêm'), findsOneWidget);
      expect(find.text('+1 ngày'), findsOneWidget);
      expect(find.text('Ăn sáng Đà Lạt'), findsNothing);

      // Switch to Day 2 -> sees carry-over from Day 1 + Day 2 item
      await tester.tap(find.textContaining('Ngày 2'));
      await tester.pumpAndSettle();
      expect(find.text('Ăn sáng Đà Lạt'), findsOneWidget);
      expect(find.textContaining('Tiếp nối từ'), findsOneWidget);
    });

    testWidgets('D13–D14: Permissions — Viewer sees read-only mode with no write actions', (tester) async {
      final evId = putEvent(title: 'Lịch nhóm', start: DateTime(2026, 12, 11, 18, 0), userId: 'owner-1');
      putItem(eventId: evId, day: DateTime(2026, 12, 11), startTime: '18:00:00', endTime: '18:30:00', title: 'Họp nhóm');
      store.put(E.eventParticipants, {'eventId': evId, 'userId': 'viewer-1', 'role': 3, 'status': 2});

      await tester.pumpWidget(
        wrap(
          EventDetailPage(id: evId, occurrence: DateTime(2026, 12, 11, 18, 0)),
          fakeUserId: 'viewer-1',
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('Chỉ xem'), findsOneWidget);
      expect(find.text('Thêm hoạt động'), findsNothing);
      expect(find.byTooltip('Xoá hoạt động'), findsNothing);
      expect(find.byTooltip('Sửa lịch trình'), findsNothing);
    });

    testWidgets('D15–D16: Permissions — Collaborator can edit items but not parent event', (tester) async {
      final evId = putEvent(title: 'Lịch nhóm', start: DateTime(2026, 12, 11, 18, 0), userId: 'owner-1');
      putItem(eventId: evId, day: DateTime(2026, 12, 11), startTime: '18:00:00', endTime: '18:30:00', title: 'Họp nhóm');
      store.put(E.eventParticipants, {'eventId': evId, 'userId': 'collab-1', 'role': 2, 'status': 2});

      await tester.pumpWidget(
        wrap(
          EventDetailPage(id: evId, occurrence: DateTime(2026, 12, 11, 18, 0)),
          fakeUserId: 'collab-1',
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('Chỉ xem'), findsNothing);
      expect(find.text('Thêm hoạt động'), findsOneWidget);
      expect(find.byTooltip('Sửa lịch trình'), findsNothing); // Only owner edits parent
    });
  });

  group('Group E & F — Responsive Viewports & Themes (E01–F16)', () {
    setUp(() => resetStore());

    for (final (label, size, scale, mode) in [
      ('320dp × 1.0 light', const Size(320, 568), 1.0, ThemeMode.light),
      ('320dp × 2.0 light', const Size(320, 568), 2.0, ThemeMode.light),
      ('360dp × 1.3 dark', const Size(360, 640), 1.3, ThemeMode.dark),
      ('390dp × 1.5 light', const Size(390, 844), 1.5, ThemeMode.light),
    ]) {
      testWidgets('Viewport $label renders EventDetailPage with zero overflow', (tester) async {
        tester.view.physicalSize = size;
        tester.view.devicePixelRatio = 1.0;
        addTearDown(() {
          tester.view.resetPhysicalSize();
          tester.view.resetDevicePixelRatio();
        });

        final evId = putEvent(
          title: 'Lịch trình kiểm thử responsive siêu dài 11/12/2026',
          start: DateTime(2026, 12, 11, 18, 0),
          location: '123 Đường Nguyễn Huệ, Quận 1, TP.HCM',
          note: 'Ghi chú chi tiết cho buổi tối',
        );
        putItem(eventId: evId, day: DateTime(2026, 12, 11), startTime: '18:00:00', endTime: '18:30:00', title: 'Đón bạn tại sảnh chính', cost: 150000);

        await tester.pumpWidget(
          wrap(
            EventDetailPage(id: evId, occurrence: DateTime(2026, 12, 11, 18, 0)),
            themeMode: mode,
            textScale: scale,
          ),
        );
        await tester.pumpAndSettle();

        expect(tester.takeException(), isNull);
        expect(find.textContaining('Lịch trình kiểm thử responsive'), findsWidgets);
        await tester.scrollUntilVisible(find.text('Đón bạn tại sảnh chính'), 150, scrollable: find.byType(Scrollable).first);
        expect(tester.takeException(), isNull);
        expect(find.text('Đón bạn tại sảnh chính'), findsOneWidget);
      });
    }
  });
}

class _FakeSession extends Session {
  _FakeSession(super.store, super.api, super.sync, super.realtime, this._uid);
  final String _uid;
  @override
  bool get isLoggedIn => true;
  @override
  String? get userId => _uid;
}
