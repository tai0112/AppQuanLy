// Widget V3 — mục 4: lịch âm Việt Nam trên Tổng hợp / Lịch trình. Bảng ngày âm nhiều ngày trong App Group (đổi ngày lúc
// nửa đêm khi app không mở), cùng hàm LunarCalendar.fullLabel với màn Lịch trình, bật/tắt theo profile có kế thừa.
import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hive_ce/hive.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'package:lht_money/data/background.dart';
import 'package:lht_money/data/local_store.dart';
import 'package:lht_money/data/lunar.dart';
import 'package:lht_money/data/widget_config.dart';
import 'package:lht_money/data/widget_layout.dart';
import 'package:lht_money/data/widget_lunar.dart';
import 'package:lht_money/features/widget_editor.dart';
import 'package:lht_money/features/widget_preview.dart';
import 'package:lht_money/providers.dart';

void main() {
  DateTime d(int y, int m, int day) => DateTime(y, m, day);

  group('Ngày âm — khớp LunarCalendar của app (ranh giới ngày)', () {
    test('fixture đã kiểm chứng: 14/12/2026 = Mùng 6/11 ÂL (ví dụ trong kế hoạch)', () {
      expect(widgetLunarDay(d(2026, 12, 14)), {'d': 6, 'm': 11, 'y': 2026, 'leap': false, 'label': 'Mùng 6/11 ÂL', 'short': '6/11 ÂL'});
    });

    test('Tết: mùng 1 tháng Giêng 2025, 2026, 2027; ngày trước Tết là ngày cuối tháng Chạp năm trước', () {
      for (final (tet, year) in [(d(2025, 1, 29), 2025), (d(2026, 2, 17), 2026), (d(2027, 2, 6), 2027)]) {
        final v = widgetLunarDay(tet)!;
        expect(v, {'d': 1, 'm': 1, 'y': year, 'leap': false, 'label': 'Mùng 1/1 ÂL', 'short': '1/1 ÂL'}, reason: '$tet');
        final eve = widgetLunarDay(tet.subtract(const Duration(days: 1)))!;
        expect(eve['m'], 12);
        expect(eve['y'], year - 1);
        expect(eve['d'], LunarCalendar.monthLength(12, year - 1), reason: 'giao thừa = ngày cuối tháng Chạp');
        expect(eve['label'], '${eve['d']}/12 ÂL');
      }
    });

    test('tháng nhuận 2025 (nhuận tháng 6): có chữ "nhuận", ranh giới tháng thường → tháng nhuận → tháng 7', () {
      expect(LunarCalendar.leapMonthOf(2025), 6);
      final start = LunarCalendar.toSolar(const LunarDate(1, 6, 2025, leap: true))!;
      expect(start, d(2025, 7, 25));
      expect(widgetLunarDay(start), {'d': 1, 'm': 6, 'y': 2025, 'leap': true, 'label': 'Mùng 1/6 nhuận ÂL', 'short': '1/6 nhuận ÂL'});
      final before = widgetLunarDay(start.subtract(const Duration(days: 1)))!;
      expect(before['leap'], isFalse);
      expect(before['m'], 6);
      final len = LunarCalendar.monthLength(6, 2025, leap: true)!;
      final last = widgetLunarDay(DateTime(start.year, start.month, start.day + len - 1))!;
      expect(last['leap'], isTrue);
      expect(last['label'], '$len/6 nhuận ÂL');
      final after = widgetLunarDay(DateTime(start.year, start.month, start.day + len))!;
      expect(after, {'d': 1, 'm': 7, 'y': 2025, 'leap': false, 'label': 'Mùng 1/7 ÂL', 'short': '1/7 ÂL'});
    });

    test('mọi ngày trong bảng = LunarCalendar.fromSolar + fullLabel (cùng hàm màn Lịch trình dùng), 2 năm liên tục', () {
      for (var i = 0; i < 730; i++) {
        final day = DateTime(2025, 1, 1 + i);
        final l = LunarCalendar.fromSolar(day)!;
        final v = widgetLunarDay(day)!;
        expect([v['d'], v['m'], v['y'], v['leap']], [l.day, l.month, l.year, l.leap], reason: '$day');
        expect(v['label'], LunarCalendar.fullLabel(day), reason: '$day');
        expect(v['short'], '${l.day}/${l.month}${l.leap ? ' nhuận' : ''} ÂL', reason: '$day');
        // Mùng 1..10 có chữ "Mùng"; đầu tháng ghi rõ tháng
        expect((v['label'] as String).startsWith('Mùng '), l.day <= 10, reason: '$day');
      }
    });
  });

  group('Bảng nhiều ngày (payload)', () {
    test('45 ngày liên tiếp từ hôm nay, khoá yyyy-MM-dd, qua giao năm dương và Tết', () {
      final t = widgetLunarByDate(d(2026, 12, 20));
      expect(t, hasLength(kWidgetLunarDays));
      final keys = t.keys.toList();
      expect(keys.first, '2026-12-20');
      expect(keys.last, '2027-02-02');
      expect(keys, containsAllInOrder(['2026-12-31', '2027-01-01']));
      for (var i = 0; i < kWidgetLunarDays; i++) {
        final day = DateTime(2026, 12, 20 + i);
        expect(keys[i], widgetDayKey(day));
        expect(t[keys[i]]!['label'], LunarCalendar.fullLabel(day));
      }
      final tet = widgetLunarByDate(d(2027, 1, 20));
      expect(tet['2027-02-05']!['m'], 12);
      expect(tet['2027-02-06']!['label'], 'Mùng 1/1 ÂL');
    });

    test('ngoài phạm vi (sau 2100) → thiếu khoá, không đoán ngày sai', () {
      final t = widgetLunarByDate(d(2100, 12, 20));
      for (final e in t.entries) {
        final parts = e.key.split('-').map(int.parse).toList();
        final l = LunarCalendar.fromSolar(DateTime(parts[0], parts[1], parts[2]));
        expect(l, isNotNull);
        expect(e.value['d'], l!.day);
      }
      expect(t.containsKey('2101-01-31'), isFalse);
    });

    group('buildHomeWidgetPayload', () {
      late LocalStore store;
      late Services s;
      late Directory dir;

      setUpAll(() => initializeDateFormatting('vi'));
      setUp(() async {
        dir = await Directory.systemTemp.createTemp('lht_widget_lunar');
        Hive.init(dir.path);
        store = LocalStore();
        await store.initForTest(filesDir: '${dir.path}/f');
        s = Services.forTest(store);
        store.put(E.appSettings, {'baseCurrencyCode': 'VND', 'financeMonthStartDay': 1});
        store.put(E.currencies, {'code': 'VND', 'name': 'VND', 'symbol': '₫', 'decimals': 0, 'isBase': true});
      });
      tearDown(() async {
        await Hive.close();
        await dir.delete(recursive: true);
      });

      Map lunarOf(DateTime now) => (jsonDecode(buildHomeWidgetPayload(s, now: now)['widget_payload_v2'] as String) as Map)['lunar'] as Map;

      test('khối lunar: 45 ngày, bắt đầu từ ngày theo lịch máy (23:59 vs 00:00), kèm cài đặt kế thừa', () {
        final late = lunarOf(DateTime(2026, 12, 18, 23, 59));
        expect(late['v'], 1);
        expect(late['from'], '2026-12-18');
        expect(late['days'], kWidgetLunarDays);
        expect((late['byDate'] as Map), hasLength(kWidgetLunarDays));
        expect(late['byDate']['2026-12-18']['label'], LunarCalendar.fullLabel(d(2026, 12, 18)));
        expect(late['showHome'], isTrue);
        expect(late['showSchedule'], isTrue);
        final next = lunarOf(DateTime(2026, 12, 19));
        expect(next['from'], '2026-12-19');
        expect((next['byDate'] as Map).containsKey('2026-12-18'), isFalse, reason: 'không lặp ngày hôm qua');

        const LunarPrefs(showHome: false, showSchedule: true).save(store);
        final off = lunarOf(DateTime(2026, 12, 18, 9));
        expect(off['showHome'], isFalse);
        expect(off['showSchedule'], isTrue);
      });

      test('showLunar riêng profile đi theo profiles[]; profile kế thừa không ghi khoá', () {
        WidgetConfigStore.save(store, [
          const WidgetProfile(id: 'a', name: 'A', kind: WidgetKind.overview),
          const WidgetProfile(id: 'b', name: 'B', kind: WidgetKind.schedule, showLunar: false),
        ]);
        final v2 = jsonDecode(buildHomeWidgetPayload(s, now: DateTime(2026, 12, 18))['widget_payload_v2'] as String) as Map;
        final profiles = (v2['profiles'] as List).cast<Map>();
        expect(profiles[0].containsKey('showLunar'), isFalse);
        expect(profiles[1]['showLunar'], isFalse);
      });

      test('WidgetData.fromStore: nhãn hôm nay + cài đặt Lịch âm thật', () {
        const LunarPrefs(showSchedule: false).save(store);
        final data = WidgetData.fromStore(store, now: DateTime(2026, 12, 14, 7));
        expect(data.lunarLabel, 'Mùng 6/11 ÂL');
        expect(data.lunarPrefs.showSchedule, isFalse);
        final sch = resolveWidgetLayout(
          const WidgetProfile(id: 's', name: 'S', kind: WidgetKind.schedule),
          WidgetSize.medium,
          data: data,
        );
        expect(sch.lunar, isNull);
      });
    });
  });

  group('Bật/tắt theo profile — kế thừa, lưu, cấu hình cũ', () {
    final sample = WidgetData.sample(); // 14/12/2026 → Mùng 6/11 ÂL
    String? lunar(WidgetProfile p, {LunarPrefs prefs = const LunarPrefs(), WidgetSize size = WidgetSize.medium, WidgetData? data}) =>
        resolveWidgetLayout(p, size, data: data ?? WidgetData.sample(lunarPrefs: prefs)).lunar;

    test('cấu hình cũ thiếu khoá showLunar → null (kế thừa), chỉ đọc không ghi thêm khoá', () {
      final p = WidgetProfile.fromJson({'id': 'old', 'name': 'Cũ', 'kind': 'schedule', 'theme': 'morning'});
      expect(p.showLunar, isNull);
      expect(p.toJson().containsKey('showLunar'), isFalse);
      expect(sample.lunarLabel, 'Mùng 6/11 ÂL');
      expect(lunar(p), 'Mùng 6/11 ÂL', reason: 'mặc định LunarPrefs.showSchedule = true');
    });

    test('kế thừa theo loại: Tổng hợp → showHome, Lịch trình → showSchedule; loại khác không có dòng âm', () {
      const prefs = LunarPrefs(showHome: false, showSchedule: true);
      const ov = WidgetProfile(id: 'o', name: 'O', kind: WidgetKind.overview);
      const sch = WidgetProfile(id: 's', name: 'S', kind: WidgetKind.schedule);
      expect(lunar(ov, prefs: prefs), isNull);
      expect(lunar(sch, prefs: prefs), 'Mùng 6/11 ÂL');
      const prefs2 = LunarPrefs(showHome: true, showSchedule: false);
      expect(lunar(ov, prefs: prefs2), 'Mùng 6/11 ÂL');
      expect(lunar(sch, prefs: prefs2), isNull);
      for (final k in WidgetKind.values.where((k) => !widgetKindHasLunar(k))) {
        expect(
          lunar(WidgetProfile(id: k.id, name: k.id, kind: k, showLunar: true)),
          isNull,
          reason: k.id,
        );
      }
    });

    test('đặt riêng thắng kế thừa; cả 3 cỡ; ẩn tiền / riêng tư không che ngày âm (không phải dữ liệu cá nhân)', () {
      const off = LunarPrefs(showHome: false, showSchedule: false);
      const on = LunarPrefs();
      for (final size in WidgetSize.values) {
        expect(
          lunar(
            const WidgetProfile(id: 'a', name: 'A', kind: WidgetKind.overview, showLunar: true),
            prefs: off,
            size: size,
          ),
          'Mùng 6/11 ÂL',
        );
        expect(
          lunar(
            const WidgetProfile(id: 'b', name: 'B', kind: WidgetKind.schedule, showLunar: false),
            prefs: on,
            size: size,
          ),
          isNull,
        );
      }
      expect(lunar(const WidgetProfile(id: 'p', name: 'P', kind: WidgetKind.overview, privacyMode: true, hideMoney: true, showLunar: true)), 'Mùng 6/11 ÂL');
    });

    test('thiếu dữ liệu âm → ẩn dòng (không hiện ngày sai)', () {
      final missing = WidgetData.sample(scenario: 3);
      expect(missing.lunarLabel, isNull);
      expect(
        lunar(
          const WidgetProfile(id: 'a', name: 'A', kind: WidgetKind.overview, showLunar: true),
          data: missing,
        ),
        isNull,
      );
      final off = resolveWidgetLayout(
        const WidgetProfile(id: 'b', name: 'B', kind: WidgetKind.overview, showLunar: false),
        WidgetSize.medium,
        data: sample,
      );
      expect(off.lunarShort, isNull);
      final on = resolveWidgetLayout(
        const WidgetProfile(id: 'c', name: 'C', kind: WidgetKind.overview, showLunar: true),
        WidgetSize.medium,
        data: sample,
      );
      expect(on.lunarShort, '6/11 ÂL');
    });

    test('lưu và mở lại giữ true / false / kế thừa; đổi loại giữ lựa chọn', () async {
      final dir = await Directory.systemTemp.createTemp('lht_widget_lunar_p');
      Hive.init(dir.path);
      final store = LocalStore();
      await store.initForTest(filesDir: '${dir.path}/f');
      addTearDown(() async {
        await Hive.close();
        await dir.delete(recursive: true);
      });
      for (final v in [true, false, null]) {
        final p = WidgetProfile.fresh(id: 'x', kind: WidgetKind.overview).copyWith(showLunar: () => v);
        WidgetConfigStore.save(store, [p]);
        final back = WidgetConfigStore.load(store).single;
        expect(back.showLunar, v);
        expect(back.copyWith(kind: WidgetKind.schedule).showLunar, v);
      }
    });
  });

  group('Swift đọc đúng khoá Dart ghi (parity)', () {
    final swift = File('ios/LHTWidget/LHTWidget.swift').readAsStringSync();

    test('khoá payload lunar / byDate / label / showHome / showSchedule / showLunar', () {
      final payload = widgetLunarPayload(d(2026, 12, 18), const LunarPrefs());
      final day = (payload['byDate'] as Map).values.first as Map;
      expect(swift, contains('json?["lunar"]'));
      for (final k in ['byDate', 'showHome', 'showSchedule']) {
        expect(payload.containsKey(k), isTrue, reason: k);
        expect(swift, contains('"$k"'), reason: k);
      }
      expect(day.containsKey('label'), isTrue);
      expect(day.containsKey('short'), isTrue);
      expect(swift, contains('day["label"]'));
      expect(swift, contains('field: "short"'));
      // Nhãn âm tra theo ngày entry VÀ loại của cỡ (mỗi cỡ chọn loại riêng) — entry giữ khối lunar + khoá ngày.
      expect(swift, contains('var lunarRoot: [String: Any]? = nil'));
      expect(swift, contains('lunarRoot: json?["lunar"] as? [String: Any]'));
      expect(swift, contains('kind: kind, dayKey: entry.dayKey, field: "short"'));
      expect(swift, contains('m["showLunar"] as? Bool'));
      expect(const WidgetProfile(id: 'a', name: 'A', kind: WidgetKind.overview, showLunar: true).toJson()['showLunar'], isTrue);
      // Khoá ngày: DateFormatter "yyyy-MM-dd" theo lịch máy ↔ widgetDayKey
      expect(swift, contains('df.dateFormat = "yyyy-MM-dd"'));
      expect(swift, contains('dayKey: todayStr'));
      expect(widgetDayKey(DateTime(2027, 1, 5, 23, 59)), '2027-01-05');
    });

    test('không tự tính âm lịch bằng iOS; timeline có mốc nửa đêm ở CẢ hai provider, cộng ngày theo Calendar', () {
      expect(swift.contains('.chinese'), isFalse);
      expect(RegExp(r'WidgetReader\.timeline\(').allMatches(swift), hasLength(2));
      expect(swift.contains('Timeline(entries: [WidgetReader.read'), isFalse);
      final fn = swift.substring(swift.indexOf('static func timeline('), swift.indexOf('static func read(profileId'));
      expect(fn, contains('cal.date(byAdding: .day, value: i, to: start)'));
      expect(fn.contains('86400'), isFalse);
      expect(swift, contains('private var lunarLabel: String? {'));
    });
  });

  group('Trình chỉnh sửa: công tắc Ngày âm lịch', () {
    late LocalStore store;
    late Directory dir;

    setUpAll(() => initializeDateFormatting('vi'));
    setUp(() async {
      dir = await Directory.systemTemp.createTemp('lht_widget_lunar_ui');
      Hive.init(dir.path);
      store = LocalStore();
      await store.initForTest(filesDir: '${dir.path}/f');
      services = Services.forTest(store);
      store.put(E.appSettings, {'baseCurrencyCode': 'VND', 'financeMonthStartDay': 1});
      store.put(E.currencies, {'code': 'VND', 'name': 'VND', 'symbol': '₫', 'decimals': 0, 'isBase': true});
    });
    tearDown(() async {
      await Hive.close();
      await dir.delete(recursive: true);
    });

    Future<void> settle(WidgetTester t) => t.pumpAndSettle(const Duration(milliseconds: 100), EnginePhase.sendSemanticsUpdate, const Duration(seconds: 10));

    testWidgets('preview: đúng MỘT dòng âm ở mọi cỡ Tổng hợp / Lịch trình, không có khi tắt', (t) async {
      for (final kind in [WidgetKind.overview, WidgetKind.schedule]) {
        for (final size in WidgetSize.values) {
          for (final on in [true, false]) {
            final p = WidgetProfile.fresh(id: 'pv', kind: kind).copyWith(showLunar: () => on);
            await t.pumpWidget(
              MaterialApp(
                home: Scaffold(
                  body: Center(
                    child: WidgetPreviewCard(profile: p, size: size, data: WidgetData.sample()),
                  ),
                ),
              ),
            );
            await t.pump();
            expect(find.textContaining('6/11 ÂL'), on ? findsOneWidget : findsNothing, reason: '${kind.id}/${size.id}/$on');
          }
        }
      }
    });

    testWidgets('kế thừa → tắt riêng → theo app; preview cập nhật ngay; lưu giữ lựa chọn', (t) async {
      t.view.physicalSize = const Size(1200, 2600);
      t.view.devicePixelRatio = 1;
      addTearDown(t.view.reset);
      final p = WidgetProfile.fresh(id: 'lun', name: 'Lịch', kind: WidgetKind.schedule);
      await t.runAsync(() async => WidgetConfigStore.save(store, [p]));
      await t.pumpWidget(
        ProviderScope(
          child: MaterialApp(
            locale: const Locale('vi'),
            supportedLocales: const [Locale('vi')],
            localizationsDelegates: const [GlobalMaterialLocalizations.delegate, GlobalWidgetsLocalizations.delegate, GlobalCupertinoLocalizations.delegate],
            home: WidgetEditorPage(initial: p),
          ),
        ),
      );
      await settle(t);
      final st = t.state<WidgetEditorPageState>(find.byType(WidgetEditorPage));
      final preview = find.byKey(const Key('we-preview'));
      Finder lunarInPreview() => find.descendant(of: preview, matching: find.textContaining(' ÂL'));

      expect(st.draft.showLunar, isNull);
      expect(lunarInPreview(), findsOneWidget, reason: 'kế thừa showSchedule = bật');
      final sw = find.byKey(const Key('we-lunar'));
      await t.ensureVisible(sw);
      await settle(t);
      expect(find.textContaining('Theo cài đặt Lịch âm của app'), findsOneWidget);

      await t.tap(sw);
      await settle(t);
      expect(st.draft.showLunar, isFalse);
      expect(lunarInPreview(), findsNothing);

      await t.tap(sw);
      await settle(t);
      expect(st.draft.showLunar, isTrue);
      expect(lunarInPreview(), findsOneWidget);

      await t.tap(find.byKey(const Key('we-lunar-inherit')));
      await settle(t);
      expect(st.draft.showLunar, isNull);

      await t.ensureVisible(sw);
      await settle(t);
      await t.tap(sw);
      await settle(t);
      expect(st.draft.showLunar, isFalse);
      await t.runAsync(() => st.save());
      await settle(t);
      expect(WidgetConfigStore.load(store).single.showLunar, isFalse);
      for (var i = 0; i < 8; i++) {
        await t.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 15)));
        await t.pump();
      }
    });
  });
}
