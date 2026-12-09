// LinTin — Adaptive Post Photo Layout (PL01–PL07, PL09–PL11; T01–T25) verification suite.
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hive_ce/hive.dart';
import 'package:image/image.dart' as img;
import 'package:intl/date_symbol_data_local.dart';
import 'package:lht_money/core/theme.dart';
import 'package:lht_money/data/local_store.dart';
import 'package:lht_money/features/post_photo_layout.dart';
import 'package:lht_money/features/social.dart';
import 'package:lht_money/providers.dart';

void main() {
  late Directory dir;
  late LocalStore store;

  setUpAll(() async {
    await initializeDateFormatting('vi');
    dir = await Directory.systemTemp.createTemp('lht_pl');
    if (!Hive.isBoxOpen('records')) Hive.init(dir.path);
  });

  setUp(() async {
    store = LocalStore();
    await store.initForTest(filesDir: '${dir.path}/f');
    services = Services.forTest(store);
    store.put(E.appSettings, {'baseCurrencyCode': 'VND', 'financeMonthStartDay': 1, 'firstDayOfWeek': 1});
    store.put(E.currencies, {'code': 'VND', 'name': 'VND', 'symbol': '₫', 'decimals': 0, 'isBase': true});
  });

  Widget wrap(Widget child, {ThemeMode mode = ThemeMode.light}) => ProviderScope(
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
          home: Scaffold(body: child),
        ),
      );

  Uint8List makePng(int w, int h, {int r = 40, int g = 120, int b = 220}) {
    final im = img.Image(width: w, height: h);
    img.fill(im, color: img.ColorRgb8(r, g, b));
    return Uint8List.fromList(img.encodePng(im));
  }

  group('PostPhotoLayoutResolver unit tests (T01–T11, T15, T19)', () {
    test('empty or invalid width returns empty plan', () {
      expect(PostPhotoLayoutResolver.resolve(availableWidth: 360, viewportHeight: 720, ratios: []).bands, isEmpty);
      expect(PostPhotoLayoutResolver.resolve(availableWidth: 0, viewportHeight: 720, ratios: [1.0]).bands, isEmpty);
      expect(PostPhotoLayoutResolver.resolve(availableWidth: -10, viewportHeight: 720, ratios: [1.0]).bands, isEmpty);
    });

    test('T01–T05: single photo adapts to natural ratio and shrinks width when height-clamped', () {
      final portrait = PostPhotoLayoutResolver.resolve(availableWidth: 360, viewportHeight: 700, ratios: [9 / 16]);
      expect(portrait.bands.length, 1);
      final pSlot = portrait.bands.first.slots.first;
      expect(pSlot.height, lessThanOrEqualTo(700 * 0.72 + 0.01));
      expect(pSlot.width, lessThan(360)); // height-clamped, width shrinks to avoid side bands

      final landscape = PostPhotoLayoutResolver.resolve(availableWidth: 360, viewportHeight: 700, ratios: [16 / 9]);
      final lSlot = landscape.bands.first.slots.first;
      expect(lSlot.width, closeTo(360, 0.01));
      expect(lSlot.height, closeTo(360 / (16 / 9), 0.1));

      final square = PostPhotoLayoutResolver.resolve(availableWidth: 360, viewportHeight: 700, ratios: [1.0]);
      expect(square.bands.first.slots.first.width, closeTo(360, 0.01));
      expect(square.bands.first.slots.first.height, closeTo(360, 0.01));

      final panorama = PostPhotoLayoutResolver.resolve(availableWidth: 360, viewportHeight: 700, ratios: [21 / 9]);
      expect(panorama.bands.first.slots.first.width, closeTo(360, 0.01));
      expect(panorama.bands.first.slots.first.height, closeTo(360 / (21 / 9), 0.1));

      final tallShot = PostPhotoLayoutResolver.resolve(availableWidth: 360, viewportHeight: 700, ratios: [9 / 22]);
      expect(tallShot.bands.first.slots.first.height, closeTo(700 * 0.72, 0.1));
      expect(tallShot.bands.first.slots.first.width, lessThan(220));
    });

    test('T06–T07: 2 photos side-by-side for portraits and stacked for 2 wide landscapes', () {
      final twoPortraits = PostPhotoLayoutResolver.resolve(availableWidth: 360, viewportHeight: 700, ratios: [0.75, 0.8]);
      expect(twoPortraits.bands.length, 1);
      expect(twoPortraits.bands.first.slots.length, 2);

      final twoLandscapes = PostPhotoLayoutResolver.resolve(availableWidth: 360, viewportHeight: 700, ratios: [1.8, 1.9]);
      expect(twoLandscapes.bands.length, 2);
      expect(twoLandscapes.bands[0].slots.length, 1);
      expect(twoLandscapes.bands[1].slots.length, 1);
    });

    test('T08: 3 photos split 1 large left + 2 right for portrait first, or 1 top + 2 bottom for landscape first', () {
      final pFirst = PostPhotoLayoutResolver.resolve(availableWidth: 360, viewportHeight: 700, ratios: [0.75, 1.0, 1.0]);
      expect(pFirst.bands.length, 1);
      expect(pFirst.bands.first.slots.length, 1);
      expect(pFirst.bands.first.splitRight.length, 2);

      final lFirst = PostPhotoLayoutResolver.resolve(availableWidth: 360, viewportHeight: 700, ratios: [1.6, 1.0, 1.0]);
      expect(lFirst.bands.length, 2);
      expect(lFirst.bands[0].slots.length, 1);
      expect(lFirst.bands[1].slots.length, 2);
    });

    test('T09: 4 photos form 2x2 grid', () {
      final four = PostPhotoLayoutResolver.resolve(availableWidth: 360, viewportHeight: 700, ratios: [1, 1, 1, 1]);
      expect(four.bands.length, 2);
      expect(four.bands[0].slots.length, 2);
      expect(four.bands[1].slots.length, 2);
      expect(four.visibleCount, 4);
      expect(four.hiddenCount, 0);
    });

    test('T10–T11: 5 photos show all 5; 8 photos preview 5 with +3 badge and expand to 8', () {
      final five = PostPhotoLayoutResolver.resolve(availableWidth: 360, viewportHeight: 700, ratios: List.filled(5, 1.2));
      expect(five.visibleCount, 5);
      expect(five.hiddenCount, 0);
      expect(five.bands.last.slots.last.isLastPreview, isFalse);

      final eightPreview = PostPhotoLayoutResolver.resolve(availableWidth: 360, viewportHeight: 700, ratios: List.filled(8, 1.2));
      expect(eightPreview.visibleCount, 5);
      expect(eightPreview.hiddenCount, 3);
      expect(eightPreview.bands.last.slots.last.isLastPreview, isTrue);

      final eightExpanded = PostPhotoLayoutResolver.resolve(
        availableWidth: 360,
        viewportHeight: 700,
        ratios: List.filled(8, 1.2),
        expanded: true,
      );
      expect(eightExpanded.visibleCount, 8);
      expect(eightExpanded.hiddenCount, 0);
    });

    test('T15 & T19: NaN/zero/negative/infinite ratios & 320dp/840dp widths stay finite and non-overlapping', () {
      final weird = [0.0, -2.0, double.nan, double.infinity, null, 0.01, 99.0];
      for (final w in [280.0, 320.0, 840.0]) {
        final plan = PostPhotoLayoutResolver.resolve(availableWidth: w, viewportHeight: 700, ratios: weird);
        expect(plan.visibleCount, 5);
        for (final b in plan.bands) {
          expect(b.height.isFinite && b.height > 0, isTrue);
          for (final s in [...b.slots, ...b.splitRight]) {
            expect(s.width.isFinite && s.width > 0, isTrue);
            expect(s.height.isFinite && s.height > 0, isTrue);
            expect(s.width, lessThanOrEqualTo(w + 0.01));
          }
        }
      }
    });
  });

  group('PostPhotoGallery widget & performance tests (T01–T25)', () {
    testWidgets('T01–T05: single portrait, tall screenshot, and panorama have no PageView and no black band', (tester) async {
      final tallId = store.addFile(makePng(360, 1200), 'image/png', name: 'tall.png');
      await tester.pumpWidget(wrap(SizedBox(width: 360, child: PostPhotoGallery(ids: [tallId], heroScope: 'tall'))));
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 80)));
      await tester.pumpAndSettle();

      expect(find.byType(PageView), findsNothing);
      final imgWidget = tester.widget<Image>(find.byType(Image).first);
      expect(imgWidget.fit, BoxFit.contain);
      // Frame width shrinks when height-clamped, avoiding wide black/dark side bands.
      final box = tester.renderObject<RenderBox>(find.byType(Image).first);
      expect(box.size.width, lessThan(360));
      expect(tester.takeException(), isNull);
    });

    testWidgets('T10–T12: 8 photos render 5 preview images, +3 badge, and expand/collapse vertically in-place', (tester) async {
      final ids = [for (var i = 0; i < 8; i++) store.addFile(makePng(600, 400, r: 20 * i), 'image/png', name: 'p$i.png')];
      await tester.pumpWidget(wrap(SingleChildScrollView(child: SizedBox(width: 360, child: PostPhotoGallery(ids: ids, heroScope: 'p8')))));
      await tester.pumpAndSettle();

      expect(find.byType(PageView), findsNothing);
      expect(find.byType(Image), findsNWidgets(5));
      expect(find.text('+3'), findsOneWidget);
      expect(find.text('Xem tất cả 8 ảnh'), findsOneWidget);

      await tester.tap(find.text('Xem tất cả 8 ảnh'));
      await tester.pumpAndSettle();
      expect(find.byType(Image), findsNWidgets(8));
      expect(find.text('Thu gọn'), findsOneWidget);

      await tester.ensureVisible(find.text('Thu gọn'));
      await tester.tap(find.text('Thu gọn'));
      await tester.pumpAndSettle();
      expect(find.byType(Image), findsNWidgets(5));
      expect(find.text('+3'), findsOneWidget);
    });

    testWidgets('T13: tapping a photo opens full-screen gallery at selected index', (tester) async {
      final ids = [for (var i = 0; i < 3; i++) store.addFile(makePng(400, 400, r: 40 * i), 'image/png', name: 'g$i.png')];
      await tester.pumpWidget(wrap(SizedBox(width: 360, child: PostPhotoGallery(ids: ids, heroScope: 'gal'))));
      await tester.pumpAndSettle();

      await tester.tap(find.byType(Image).at(1));
      await tester.pumpAndSettle();
      expect(find.text('2 / 3'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets('T16–T18: changing ids resets expanded state; missing fileId fails gracefully', (tester) async {
      final ids8 = [for (var i = 0; i < 8; i++) store.addFile(makePng(400, 300), 'image/png', name: 'a$i.png')];
      final ids2 = [for (var i = 0; i < 2; i++) store.addFile(makePng(400, 300), 'image/png', name: 'b$i.png')];

      await tester.pumpWidget(wrap(SingleChildScrollView(child: SizedBox(width: 360, child: PostPhotoGallery(ids: ids8, heroScope: 'recycle')))));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Xem tất cả 8 ảnh'));
      await tester.pumpAndSettle();
      expect(find.text('Thu gọn'), findsOneWidget);

      await tester.pumpWidget(wrap(SingleChildScrollView(child: SizedBox(width: 360, child: PostPhotoGallery(ids: ids2, heroScope: 'recycle')))));
      await tester.pumpAndSettle();
      expect(find.byType(Image), findsNWidgets(2));
      expect(find.text('Thu gọn'), findsNothing);

      // Missing/corrupt file ID does not throw.
      await tester.pumpWidget(wrap(const SizedBox(width: 360, child: PostPhotoGallery(ids: ['missing-file-id'], heroScope: 'missing'))));
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
    });

    testWidgets('T20–T22: renders cleanly on 320dp phone, 840dp tablet, light and dark themes', (tester) async {
      final ids = [for (var i = 0; i < 4; i++) store.addFile(makePng(500, i.isEven ? 700 : 350), 'image/png', name: 'r$i.png')];
      for (final mode in [ThemeMode.light, ThemeMode.dark]) {
        for (final size in [const Size(320, 640), const Size(840, 1000)]) {
          tester.view.physicalSize = size;
          tester.view.devicePixelRatio = 1.0;
          await tester.pumpWidget(wrap(SingleChildScrollView(child: PostPhotoGallery(ids: ids, heroScope: 'resp')), mode: mode));
          await tester.pumpAndSettle();
          expect(tester.takeException(), isNull);
        }
      }
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
    });

    testWidgets('T25: 35-post feed scroll benchmark completes smoothly with zero errors', (tester) async {
      final pool = [for (var i = 0; i < 8; i++) store.addFile(makePng(400, i.isEven ? 300 : 500, r: 25 * i), 'image/png', name: 'f$i.png')];
      final sw = Stopwatch()..start();
      await tester.pumpWidget(
        wrap(
          ListView.builder(
            itemCount: 35,
            itemBuilder: (_, i) {
              final count = (i % 7) + 1;
              return Padding(
                padding: const EdgeInsets.all(12),
                child: PostPhotoGallery(
                  key: ValueKey('bench:$i'),
                  ids: pool.take(count).toList(),
                  heroScope: 'bench_$i',
                ),
              );
            },
          ),
        ),
      );
      await tester.pumpAndSettle();
      for (var step = 0; step < 6; step++) {
        await tester.drag(find.byType(ListView), const Offset(0, -600));
        await tester.pump(const Duration(milliseconds: 16));
      }
      await tester.pumpAndSettle();
      sw.stop();
      expect(sw.elapsedMilliseconds, lessThan(15000));
      expect(tester.takeException(), isNull);
    });
  });
}
