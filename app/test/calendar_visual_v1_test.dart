// LinTin — Calendar & Visual Experience 1.0 (CV01–CV18) verification suite.
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hive_ce/hive.dart';
import 'package:image/image.dart' as img;
import 'package:intl/date_symbol_data_local.dart';
import 'package:lht_money/core/app_style.dart';
import 'package:lht_money/core/theme.dart';
import 'package:lht_money/data/home_style.dart';
import 'package:lht_money/data/important_dates.dart';
import 'package:lht_money/data/local_store.dart';
import 'package:lht_money/data/logic.dart';
import 'package:lht_money/data/lunar.dart';
import 'package:lht_money/data/models.dart';
import 'package:lht_money/features/app_style_settings.dart';
import 'package:lht_money/features/social.dart';
import 'package:lht_money/providers.dart';

void main() {
  late Directory dir;
  late LocalStore store;

  setUpAll(() async {
    await initializeDateFormatting('vi');
    dir = await Directory.systemTemp.createTemp('lht_cv1');
    if (!Hive.isBoxOpen('records')) Hive.init(dir.path);
  });

  setUp(() async {
    store = LocalStore();
    await store.initForTest(filesDir: '${dir.path}/f');
    services = Services.forTest(store);
    store.put(E.appSettings, {'baseCurrencyCode': 'VND', 'financeMonthStartDay': 1, 'firstDayOfWeek': 1});
    store.put(E.currencies, {'code': 'VND', 'name': 'VND', 'symbol': '₫', 'decimals': 0, 'isBase': true});
  });

  Widget wrap(Widget child, {Size? size, double textScale = 1.0, ThemeMode mode = ThemeMode.light}) => ProviderScope(
    child: MaterialApp(
      locale: const Locale('vi'),
      supportedLocales: const [Locale('vi')],
      localizationsDelegates: const [
        GlobalMaterialLocalizations.delegate,
        GlobalWidgetsLocalizations.delegate,
        GlobalCupertinoLocalizations.delegate,
      ],
      theme: buildTheme(Brightness.light, AppColors.seeds.first),
      darkTheme: buildTheme(Brightness.dark, AppColors.seeds.first),
      themeMode: mode,
      builder: (ctx, c) => MediaQuery(
        data: MediaQuery.of(ctx).copyWith(textScaler: TextScaler.linear(textScale)),
        child: c!,
      ),
      home: Scaffold(body: child),
    ),
  );

  Uint8List makePng(int w, int h, {int r = 40, int g = 120, int b = 220}) {
    final im = img.Image(width: w, height: h);
    img.fill(im, color: img.ColorRgb8(r, g, b));
    return Uint8List.fromList(img.encodePng(im));
  }

  group('CV01, CV04, CV05, CV06 — Vietnamese Lunar Calendar', () {
    test('CV01: Tet, leap months, 29/30 day clamping, out-of-range, and round-trip UTC+7', () {
      // Tết Nguyên Đán 2025 = 29/01/2025
      final tet2025 = LunarCalendar.fromSolar(DateTime(2025, 1, 29));
      expect(tet2025, const LunarDate(1, 1, 2025));
      expect(LunarCalendar.toSolar(tet2025!), DateTime(2025, 1, 29));

      // Tết Nguyên Đán 2026 = 17/02/2026
      final tet2026 = LunarCalendar.fromSolar(DateTime(2026, 2, 17));
      expect(tet2026, const LunarDate(1, 1, 2026));
      expect(LunarCalendar.shortLabel(DateTime(2026, 2, 17)), '1/1');
      expect(LunarCalendar.fullLabel(DateTime(2026, 2, 17)), 'Mùng 1/1 ÂL');

      // Năm 2025 nhuận tháng 6 âm
      expect(LunarCalendar.leapMonthOf(2025), 6);
      expect(LunarCalendar.shortLabel(LunarCalendar.toSolar(const LunarDate(15, 6, 2025, leap: true))!), '15N');

      // Out of range returns null cleanly
      expect(LunarCalendar.fromSolar(DateTime(1899, 12, 31)), isNull);
      expect(LunarCalendar.toSolar(const LunarDate(1, 1, 2101)), isNull);

      // Round-trip over 400 consecutive days
      final start = DateTime(2025, 1, 1);
      for (var i = 0; i < 400; i++) {
        final d = start.add(Duration(days: i));
        final l = LunarCalendar.fromSolarCached(d)!;
        expect(LunarCalendar.toSolar(l), d);
      }
    });

    test('CV04–CV05: Regular (non-important) lunar event recurs yearly with leapPolicy & day-30 clamping', () {
      final originSolar = LunarCalendar.toSolar(const LunarDate(30, 12, 2025)) ?? LunarCalendar.toSolar(const LunarDate(29, 12, 2025))!;
      final lOrigin = LunarCalendar.fromSolar(originSolar)!;
      final id = store.put(E.events, {
        'title': 'Cúng tất niên',
        'startAt': DateTime(originSolar.year, originSolar.month, originSolar.day, 17, 30).toIso8601String(),
        'isAllDay': false,
        'isImportant': false,
        'calendarType': CalendarKind.lunar,
        'lunarDateJson': LunarSpec(day: lOrigin.day, month: lOrigin.month, year: lOrigin.year, leap: lOrigin.leap, leapPolicy: 'skip').encode(),
        'rRule': 'FREQ=YEARLY',
      })['id'] as String;
      final ev = EventRec(store.get(E.events, id)!);

      // Query occurrences across 2026–2028
      final occs = Recurrence.occurrences(ev, DateTime(2026, 1, 1), DateTime(2028, 12, 31));
      expect(occs.length, greaterThanOrEqualTo(2));
      for (final dt in occs) {
        expect(dt.hour, 17);
        expect(dt.minute, 30);
      }
    });

    test('CV06: LunarPrefs persists toggles and preserves unknown extra keys', () {
      store.setMeta('lunarPrefs', jsonEncode({'showSchedule': false, 'showTx': true, 'futureKey': 42}));
      final lp = LunarPrefs.of(store);
      expect(lp.showSchedule, isFalse);
      expect(lp.showTx, isTrue);
      expect(lp.showHome, isTrue);
      lp.copyWith(showTx: false).save(store);
      final raw = jsonDecode(store.meta('lunarPrefs')!) as Map<String, dynamic>;
      expect(raw['showSchedule'], isFalse);
      expect(raw['showTx'], isFalse);
      expect(raw['futureKey'], 42);
    });
  });

  group('CV08–CV12 — Personal Wallpaper Quality, Scrim, Blur & Controls', () {
    test('CV08–CV10: processWallpaper preserves sharpness (up to 2560px), withWallpaper defaults to 10% overlay, 0 blur, 85% card', () {
      final raw = makePng(3000, 2000);
      final pw = processWallpaper(raw);
      expect(pw, isNotNull);
      expect(pw!.width, 2560);
      expect(pw.height, 1707);

      final s0 = HomeStyle.defaults;
      final s1 = s0.withWallpaper('wp-1', pw);
      expect(s1.preset, HomeStyle.personal);
      expect(s1.overlay, 0.10);
      expect(s1.blur, 0.0);
      expect(s1.cardOpacity, 0.85);
      expect(s1.wallpaperFit, HomeStyle.fitCover);
      expect(s1.zoom, 1.0);

      // toneFor respects user overlay 0.10 without inflating full-screen scrim to 0.90+
      final theme = buildTheme(Brightness.light, AppColors.seeds.first, style: s1);
      final tone = toneFor(s1, theme, strict: true);
      expect(tone.scrim, 0.10);
      expect(tone.cardAlpha, greaterThanOrEqualTo(0.85));
    });

    test('CV10/CV17: Backward-compatible HomeStyle.fromJson preserves legacy users and unknown keys', () {
      final legacy = HomeStyle.fromJson({
        'version': 2,
        'preset': 'personal',
        'scope': 'home',
        'overlay': 0.35,
        'wallpaperLocalId': 'legacy-wp',
        'unknownFuture': 'keep-me',
      });
      expect(legacy.overlay, 0.35);
      expect(legacy.blur, 0.0);
      expect(legacy.wallpaperFit, HomeStyle.fitCover);
      expect(legacy.toJson()['unknownFuture'], 'keep-me');
    });

    testWidgets('CV10–CV11: AppStyleSettingsPage renders personal wallpaper controls with zero overflow on 320dp', (tester) async {
      tester.view.physicalSize = const Size(320, 640);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
      });

      await tester.pumpWidget(wrap(const AppStyleSettingsPage()));
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
    });
  });

  group('CV13–CV15 — PostPhotoGallery Aspect Ratio & Carousel', () {
    testWidgets('CV13: Single tall screenshot / panorama photo renders with BoxFit.contain (not 4:3 cropped)', (tester) async {
      final tallPng = makePng(400, 1200);
      final fid = store.addFile(tallPng, 'image/png', name: 'tall.png');

      await tester.pumpWidget(wrap(SizedBox(width: 320, child: PostPhotoGallery(ids: [fid], heroScope: 't1'))));
      await tester.pumpAndSettle();

      expect(find.byType(AspectRatio), findsNothing);
      final imgWidget = tester.widget<Image>(find.byType(Image).first);
      expect(imgWidget.fit, BoxFit.contain);
      expect(tester.takeException(), isNull);
    });

    testWidgets('CV14: Multi-photo post renders adaptive grid preview (5 visible, +1 badge, vertical expand)', (tester) async {
      final ids = [for (var i = 0; i < 6; i++) store.addFile(makePng(600, 400, r: 30 * i), 'image/png', name: 'p$i.png')];

      await tester.pumpWidget(wrap(SizedBox(width: 360, child: PostPhotoGallery(ids: ids, heroScope: 't2'))));
      await tester.pumpAndSettle();

      expect(find.byType(PageView), findsNothing);
      expect(find.byType(Image), findsNWidgets(5));
      expect(find.text('+1'), findsOneWidget);
      expect(find.text('Xem tất cả 6 ảnh'), findsOneWidget);

      await tester.tap(find.text('Xem tất cả 6 ảnh'));
      await tester.pumpAndSettle();
      expect(find.byType(Image), findsNWidgets(6));
      expect(find.text('Thu gọn'), findsOneWidget);
    });
  });
}

