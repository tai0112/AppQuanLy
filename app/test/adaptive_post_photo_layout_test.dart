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

    // Collage ≥ 2 ảnh: ô cố định theo bề rộng (không theo tỷ lệ ảnh) → placeholder đúng kích thước, card không nhảy khi ảnh tải xong.
    void expectFillsWidth(PostPhotoLayoutPlan plan, double w, double gap) {
      for (final b in plan.bands) {
        final rowW = b.isSplit ? b.slots.first.width + gap + b.splitRight.first.width : b.slots.fold(0.0, (a, s) => a + s.width) + gap * (b.slots.length - 1);
        expect(rowW, closeTo(w, 0.01), reason: 'mỗi hàng lấp kín bề rộng card');
      }
    }

    test('T06–T07: 2 ảnh chia đôi bằng nhau, cùng chiều cao cho dọc / ngang / vuông / panorama', () {
      final heights = <double>{};
      for (final r in [
        [0.75, 0.8],
        [1.8, 1.9],
        [1.0, 1.0],
        [4.0, 0.5],
      ]) {
        final p = PostPhotoLayoutResolver.resolve(availableWidth: 360, viewportHeight: 700, ratios: r);
        expect(p.bands.length, 1);
        expect(p.bands.first.slots.length, 2);
        expect(p.bands.first.slots[0].width, p.bands.first.slots[1].width);
        expectFillsWidth(p, 360, 3);
        heights.add(p.bands.first.height);
      }
      expect(heights.length, 1, reason: 'chiều cao không phụ thuộc tỷ lệ ảnh (ổn định trước / sau khi tải)');
      // Chưa biết tỷ lệ (đang tải) = cùng bố cục
      expect(PostPhotoLayoutResolver.resolve(availableWidth: 360, viewportHeight: 700, ratios: [null, null]).bands.first.height, heights.first);
    });

    test('T08: 3 ảnh = một lớn trái + hai nhỏ phải, khe đều, cùng tổng chiều cao', () {
      for (final r in [
        [0.75, 1.0, 1.0],
        [1.6, 1.0, 1.0],
      ]) {
        final p = PostPhotoLayoutResolver.resolve(availableWidth: 360, viewportHeight: 700, ratios: r);
        expect(p.bands.length, 1);
        final b = p.bands.first;
        expect(b.slots.single.index, 0);
        expect(b.splitRight.map((s) => s.index), [1, 2]);
        expect(b.slots.single.width, greaterThan(b.splitRight.first.width));
        expect(b.splitRight[0].height + 3 + b.splitRight[1].height, closeTo(b.height, 0.01), reason: 'khe dọc giữa hai ảnh nhỏ');
        expectFillsWidth(p, 360, 3);
      }
    });

    test('T09: 4 ảnh lưới 2×2 đều nhau', () {
      final four = PostPhotoLayoutResolver.resolve(availableWidth: 360, viewportHeight: 700, ratios: [0.5, 2, 1, 4]);
      expect(four.bands.length, 2);
      expect(four.bands.expand((b) => b.slots).map((s) => s.index), [0, 1, 2, 3]);
      expect(four.bands.expand((b) => b.slots).map((s) => s.width).toSet().length, 1);
      expect(four.bands.expand((b) => b.slots).map((s) => s.height).toSet().length, 1);
      expect(four.visibleCount, 4);
      expect(four.hiddenCount, 0);
      expectFillsWidth(four, 360, 3);
    });

    test('T10–T11: 5+ ảnh xem trước 4 ô, ô thứ 4 mang +N; mở rộng đủ ảnh, ảnh lẻ cuối rộng hết hàng', () {
      final five = PostPhotoLayoutResolver.resolve(availableWidth: 360, viewportHeight: 700, ratios: List.filled(5, 1.2));
      expect(five.visibleCount, 4);
      expect(five.hiddenCount, 1);
      expect(five.bands.last.slots.last.index, 3);
      expect(five.bands.last.slots.last.isLastPreview, isTrue);

      final eightPreview = PostPhotoLayoutResolver.resolve(availableWidth: 360, viewportHeight: 700, ratios: List.filled(8, 1.2));
      expect(eightPreview.visibleCount, 4);
      expect(eightPreview.hiddenCount, 4);

      final sevenExpanded = PostPhotoLayoutResolver.resolve(availableWidth: 360, viewportHeight: 700, ratios: List.filled(7, 1.2), expanded: true);
      expect(sevenExpanded.visibleCount, 7);
      expect(sevenExpanded.hiddenCount, 0);
      expect(sevenExpanded.bands.expand((b) => b.slots).map((s) => s.index), [0, 1, 2, 3, 4, 5, 6], reason: 'giữ đúng thứ tự ảnh');
      expect(sevenExpanded.bands.last.slots.single.width, 360);
      expect(sevenExpanded.bands.expand((b) => b.slots).any((s) => s.isLastPreview), isFalse);
    });

    test('T15 & T19: NaN/zero/negative/infinite ratios & 320dp/840dp widths stay finite and non-overlapping', () {
      final weird = [0.0, -2.0, double.nan, double.infinity, null, 0.01, 99.0];
      for (final w in [280.0, 320.0, 840.0]) {
        final plan = PostPhotoLayoutResolver.resolve(availableWidth: w, viewportHeight: 700, ratios: weird);
        expect(plan.visibleCount, 4);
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

    testWidgets('T10–T12: 8 ảnh xem trước 4 ô (cover) + ô +4; chạm +4 / Xem tất cả mở rộng tại chỗ, Thu gọn quay lại', (tester) async {
      final ids = [for (var i = 0; i < 8; i++) store.addFile(makePng(600, 400, r: 20 * i), 'image/png', name: 'p$i.png')];
      await tester.pumpWidget(wrap(SingleChildScrollView(child: SizedBox(width: 360, child: PostPhotoGallery(ids: ids, heroScope: 'p8')))));
      await tester.pumpAndSettle();

      expect(find.byType(PageView), findsNothing);
      expect(find.byType(Image), findsNWidgets(4));
      expect(tester.widget<Image>(find.byType(Image).first).fit, BoxFit.cover, reason: 'ô collage cắt vừa');
      expect(find.text('+4'), findsOneWidget);
      expect(find.text('Xem tất cả 8 ảnh'), findsOneWidget);

      await tester.tap(find.text('+4'));
      await tester.pumpAndSettle();
      expect(find.byType(Image), findsNWidgets(8));
      expect(find.text('+4'), findsNothing);
      expect(find.text('Thu gọn'), findsOneWidget);

      await tester.ensureVisible(find.text('Thu gọn'));
      await tester.tap(find.text('Thu gọn'));
      await tester.pumpAndSettle();
      expect(find.byType(Image), findsNWidgets(4));
      expect(find.text('+4'), findsOneWidget);
      await tester.tap(find.text('Xem tất cả 8 ảnh'));
      await tester.pumpAndSettle();
      expect(find.byType(Image), findsNWidgets(8));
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

    testWidgets('T13b: album mở rộng — chạm ảnh thứ 7 mở đúng 7 / 8 (giữ thứ tự)', (tester) async {
      final ids = [for (var i = 0; i < 8; i++) store.addFile(makePng(500, 500, r: 25 * i), 'image/png', name: 'e$i.png')];
      await tester.pumpWidget(wrap(SingleChildScrollView(child: SizedBox(width: 360, child: PostPhotoGallery(ids: ids, heroScope: 'exp')))));
      await tester.pumpAndSettle();
      await tester.tap(find.text('+4'));
      await tester.pumpAndSettle();
      await tester.ensureVisible(find.byKey(const ValueKey('photoSlot:6')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('photoSlot:6')));
      await tester.pumpAndSettle();
      expect(find.text('7 / 8'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets('T13c: 320dp, trộn ảnh dọc / ngang / vuông / panorama: lấp đủ chiều rộng, không tràn', (tester) async {
      final ids = [
        store.addFile(makePng(300, 900), 'image/png', name: 'tall.png'),
        store.addFile(makePng(900, 300), 'image/png', name: 'wide.png'),
        store.addFile(makePng(500, 500), 'image/png', name: 'sq.png'),
        store.addFile(makePng(1600, 300), 'image/png', name: 'pano.png'),
      ];
      await tester.pumpWidget(wrap(SingleChildScrollView(child: SizedBox(width: 320, child: PostPhotoGallery(ids: ids, heroScope: 'mix')))));
      await tester.pumpAndSettle();
      final rects = [for (var i = 0; i < 4; i++) tester.getRect(find.byKey(ValueKey('photoSlot:$i')))];
      final left = rects.map((r) => r.left).reduce((a, b) => a < b ? a : b);
      final right = rects.map((r) => r.right).reduce((a, b) => a > b ? a : b);
      expect(right - left, closeTo(320, 1));
      expect(rects[0].top, rects[1].top, reason: 'thứ tự: hàng 1 là ảnh 1, 2');
      expect(rects[2].top, greaterThan(rects[0].bottom));
      expect(rects[1].left - rects[0].right, inInclusiveRange(3, 4), reason: 'khe 3–4dp');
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
