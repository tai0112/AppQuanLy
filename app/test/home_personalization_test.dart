// Cá nhân hóa trang chủ (HP01–HP20): phong cách lưu trên máy theo tài khoản, preset vẽ tĩnh, ảnh nền cá nhân,
// tương phản chữ, xem trước / huỷ / khôi phục, dọn ảnh, không ảnh hưởng bố cục, dữ liệu tài chính và quyền riêng tư.
import 'dart:io';
import 'dart:math';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:hive_ce/hive.dart';
import 'package:image/image.dart' as img;
import 'package:image_picker_platform_interface/image_picker_platform_interface.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'package:lht_money/core/app_style.dart';
import 'package:lht_money/core/theme.dart';
import 'package:lht_money/data/home_style.dart';
import 'package:lht_money/data/local_store.dart';
import 'package:lht_money/features/app_style_settings.dart';
import 'package:lht_money/features/home.dart';
import 'package:lht_money/features/home_settings.dart';
import 'package:lht_money/features/home_style_view.dart';
import 'package:lht_money/features/registry.dart';
import 'package:lht_money/features/style_backdrop.dart';
import 'package:lht_money/providers.dart';

/// Thư viện ảnh giả: trả về [next] (null = người dùng huỷ).
class FakePicker extends ImagePickerPlatform {
  XFile? next;
  int calls = 0;
  @override
  Future<XFile?> getImageFromSource({required ImageSource source, ImagePickerOptions options = const ImagePickerOptions()}) async {
    calls++;
    return next;
  }
}

Uint8List jpeg(int w, int h, {int orientation = 1, bool gps = false, bool noisy = false, bool checker = false, int seed = 1}) {
  final rnd = Random(seed);
  final im = img.Image(width: w, height: h);
  for (final p in im) {
    if (checker) {
      final v = ((p.x ~/ 40) + (p.y ~/ 40)).isEven ? 5 : 250;
      p
        ..r = v
        ..g = v
        ..b = v;
    } else if (noisy) {
      p
        ..r = rnd.nextInt(256)
        ..g = rnd.nextInt(256)
        ..b = rnd.nextInt(256);
    } else {
      // Nửa trái tối, nửa phải sáng → biết được hướng sau khi xoay
      final v = p.x < w / 2 ? 20 : 235;
      p
        ..r = v
        ..g = v
        ..b = v;
    }
  }
  if (orientation != 1) im.exif.imageIfd.orientation = orientation;
  if (gps) {
    im.exif.gpsIfd[0x0001] = img.IfdValueAscii('N');
    im.exif.gpsIfd[0x0002] = img.IfdValueRational(21, 1);
  }
  return img.encodeJpg(im, quality: 95);
}

void main() {
  late Directory dir;
  late LocalStore store;
  late HomeStyleRepo repo;
  late FakePicker picker;

  setUpAll(() async {
    await initializeDateFormatting('vi');
    // Font thật của app (như responsive_test) để đo tràn chữ sát thực tế
    final loader = FontLoader('BeVietnamPro');
    for (final w in ['Regular', 'Medium', 'SemiBold', 'Bold', 'ExtraBold']) {
      loader.addFont(Future.value(ByteData.sublistView(File('assets/fonts/BeVietnamPro-$w.ttf').readAsBytesSync())));
    }
    await loader.load();
  });
  setUp(() async {
    dir = await Directory.systemTemp.createTemp('lht_home_style');
    Hive.init(dir.path);
    store = LocalStore();
    await store.initForTest(filesDir: '${dir.path}/files');
    services = Services.forTest(store);
    repo = await HomeStyleRepo.open(filesRoot: '${dir.path}/wallpapers');
    HomeStyleRepo.instance = repo;
    picker = FakePicker();
    ImagePickerPlatform.instance = picker;
    store.put(E.appSettings, {'baseCurrencyCode': 'VND', 'financeMonthStartDay': 1});
    store.put(E.currencies, {'code': 'VND', 'name': 'VND', 'symbol': '₫', 'decimals': 0, 'symbolPosition': 1, 'isBase': true});
    store.put(E.currencies, {'code': 'USD', 'name': 'USD', 'symbol': '\$', 'decimals': 2, 'symbolPosition': 0, 'isBase': false});
    final acc = store.put(E.accounts, {'name': 'Ví', 'type': 1, 'currencyCode': 'VND', 'openingBalance': 5000000, 'includeInTotal': true})['id'];
    store.put(E.transactions, {'type': 1, 'amount': 123000, 'currencyCode': 'VND', 'accountId': acc, 'occurredAt': DateTime.now().toUtc().toIso8601String()});
  });
  tearDown(() async {
    HomeStyleRepo.instance = null;
    await Hive.close();
    await dir.delete(recursive: true);
  });

  /// Ảnh nền nạp sẵn trong bộ nhớ (đọc tệp thật không hoàn tất dưới thời gian giả của widget test).
  final wallpapers = <String, Uint8List>{};
  Widget app(Widget home, {ThemeMode mode = ThemeMode.light, double textScale = 1}) => ProviderScope(
    overrides: [wallpaperBytesProvider.overrideWith((ref, key) async => wallpapers[key.$2])],
    child: MaterialApp(
      theme: buildTheme(Brightness.light, AppColors.seeds.first),
      darkTheme: buildTheme(Brightness.dark, AppColors.seeds.first),
      themeMode: mode,
      locale: const Locale('vi'),
      supportedLocales: const [Locale('vi')],
      localizationsDelegates: const [GlobalMaterialLocalizations.delegate, GlobalWidgetsLocalizations.delegate, GlobalCupertinoLocalizations.delegate],
      builder: (context, child) => MediaQuery(
        data: MediaQuery.of(context).copyWith(textScaler: TextScaler.linear(textScale)),
        child: child!,
      ),
      home: home,
    ),
  );

  Future<void> frames(WidgetTester t, [int n = 40]) async {
    for (var i = 0; i < n; i++) {
      await t.pump(const Duration(milliseconds: 16));
    }
  }

  void phone(WidgetTester t, [Size size = const Size(390, 1400)]) {
    t.view.physicalSize = size * 3;
    t.view.devicePixelRatio = 3;
    addTearDown(t.view.reset);
  }

  HomeStyle personalWith(String id, ProcessedWallpaper p) => HomeStyle.defaults.withWallpaper(id, p);

  /// Chữ chính trên nền ≥ 4.5:1, icon thanh tiêu đề ≥ 3:1; trong thẻ / viên thuốc: chữ chính, chữ phụ, nút màu chủ đạo ≥ 4.5:1
  /// (mỗi màu không bị đòi hơn mức nó đạt trên nền trơn của theme — tức là không kém Classic).
  void checkContrast(ColorScheme s, Color cardBase, Color bg, Color onCard, String why) {
    double need(Color c, Color plain, double t) => min(t, contrastRatio(c, plain)) - 0.01;
    expect(contrastRatio(bg, s.onSurface), greaterThanOrEqualTo(need(s.onSurface, s.surface, 4.5)), reason: '$why nền/chữ');
    expect(contrastRatio(bg, s.onSurfaceVariant), greaterThanOrEqualTo(need(s.onSurfaceVariant, s.surface, 3)), reason: '$why nền/icon');
    for (final c in [s.onSurface, s.onSurfaceVariant, s.primary]) {
      expect(contrastRatio(onCard, c), greaterThanOrEqualTo(need(c, cardBase, 4.5)), reason: '$why thẻ');
    }
    expect(contrastRatio(bg, s.onSurface), greaterThanOrEqualTo(4.5), reason: '$why chữ chính tuyệt đối');
  }

  // ------------------------------------------------------------------ HP01
  testWidgets('HP01 nâng cấp từ bản cũ: chưa có phong cách → Classic, trang chủ dựng y như cũ (không lớp nền, thẻ mặc định)', (t) async {
    phone(t);
    expect(repo.load('guest'), HomeStyle.defaults);
    expect(HomeStyle.defaults.isClassic, isTrue);
    expect(HomeStyle.defaults.greeting, isFalse);
    await t.pumpWidget(app(const HomePage()));
    await frames(t);
    expect(find.byWidgetPredicate((w) => w is BackdropSkin && w.skin != null), findsNothing);
    expect(find.byType(StyleBackdrop), findsNothing);
    expect(find.text('Xin chào 👋'), findsOneWidget, reason: 'lời chào cũ giữ nguyên');
    final scaffold = t.widget<Scaffold>(find.byType(Scaffold).first);
    expect(scaffold.backgroundColor, isNull, reason: 'Classic không đổi nền');
    expect(HomeLayout.of(store).toJson(), HomeLayout.defaults().toJson(), reason: 'bố cục không bị đụng');
    expect(t.takeException(), isNull);
  });

  // ------------------------------------------------------------------ HP02
  testWidgets('HP02 mỗi preset: trang chủ và ô xem trước dùng cùng khung, cùng tông (scrim/độ đặc thẻ)', (t) async {
    phone(t);
    for (final preset in HomeStyle.presets.where((p) => p != HomeStyle.classic && p != HomeStyle.personal)) {
      for (final card in [HomeStyle.cardSolid, HomeStyle.cardSoft, HomeStyle.cardGlass]) {
        final style = HomeStyle(preset: preset, cardStyle: card);
        await t.pumpWidget(
          app(
            Column(
              children: [
                Expanded(
                  child: HomePage(previewLayout: HomeLayout.defaults(), previewStyle: style),
                ),
                AppStylePreview(style: style, height: 200),
              ],
            ),
          ),
        );
        await frames(t, 10);
        final frames2 = t.widgetList<StyleBackdrop>(find.byType(StyleBackdrop)).toList();
        expect(frames2.length, 2, reason: '$preset: Home + xem trước cùng renderer');
        expect(frames2.map((f) => f.style).toSet().length, 1);
        final skins = t.widgetList<BackdropSkin>(find.byWidgetPredicate((w) => w is BackdropSkin && w.skin != null)).toList();
        expect(skins.length, 2);
        expect(skins[0].skin!.cardColor, skins[1].skin!.cardColor, reason: '$preset/$card: cùng màu thẻ');
        expect(find.byType(CustomPaint), findsWidgets);
        expect(t.takeException(), isNull, reason: preset);
      }
    }
  });

  // ------------------------------------------------------------------ HP03
  testWidgets('HP03 huỷ xem trước: chọn preset rồi rời trang không lưu → phong cách & tệp không đổi', (t) async {
    phone(t, const Size(390, 2400));
    await t.pumpWidget(app(const AppStyleSettingsPage()));
    await frames(t, 20);
    await t.ensureVisible(find.text('Aurora'));
    await t.pump();
    await t.tap(find.text('Aurora'));
    await frames(t, 20);
    expect(t.widget<AppStylePreview>(find.byType(AppStylePreview)).style.preset, HomeStyle.aurora, reason: 'xem trước đổi ngay');
    await t.pumpWidget(app(const SizedBox())); // rời trang không bấm Lưu
    await frames(t, 5);
    expect(repo.load('guest'), HomeStyle.defaults);
    expect(t.takeException(), isNull);
  });

  // ------------------------------------------------------------------ HP04
  test('HP04 áp dụng rồi khởi động lại (không mạng): phong cách còn nguyên', () async {
    final p = processWallpaper(jpeg(800, 1200))!;
    final id = await repo.addWallpaper('guest', p.bytes);
    final style = personalWith(id, p).copyWith(cardStyle: HomeStyle.cardGlass, overlay: 0.5, greeting: true, alignX: 0.3);
    expect(await repo.save('guest', style), style);
    await Hive.close(); // "tắt app"
    Hive.init(dir.path);
    final again = await HomeStyleRepo.open(filesRoot: '${dir.path}/wallpapers');
    expect(again.load('guest'), style);
    expect(await again.readWallpaper('guest', id), isNotNull);
    await again.save('guest', const HomeStyle(preset: HomeStyle.midnight));
    await Hive.close();
    Hive.init(dir.path);
    final third = await HomeStyleRepo.open(filesRoot: '${dir.path}/wallpapers');
    expect(third.load('guest').preset, HomeStyle.midnight);
  });

  // ------------------------------------------------------------------ HP05
  testWidgets('HP05 khôi phục phong cách mặc định: không đụng thứ tự / ẩn / mật độ / ẩn số tiền', (t) async {
    phone(t, const Size(390, 2600));
    final custom = HomeLayout(order: HomeLayout.labels.keys.toList().reversed.toList(), hidden: {'love'}, compact: false, detailed: true, hideMoney: true);
    await t.runAsync(() async {
      custom.save(store);
      await Future<void>.delayed(const Duration(milliseconds: 50));
    });
    await t.runAsync(() => repo.save('guest', const HomeStyle(preset: HomeStyle.midnight)));
    await t.pumpWidget(app(const AppStyleSettingsPage()));
    await frames(t, 20);
    await t.ensureVisible(find.text('Sunset'));
    await t.pump();
    await t.tap(find.text('Sunset'));
    await frames(t, 10);
    await t.ensureVisible(find.text('Khôi phục phong cách mặc định'));
    await t.tap(find.text('Khôi phục phong cách mặc định'));
    await frames(t, 10);
    expect(t.widget<AppStylePreview>(find.byType(AppStylePreview)).style, HomeStyle.defaults);
    expect(HomeLayout.of(store).toJson(), custom.toJson(), reason: 'khôi phục phong cách không đụng bố cục');
    // Ngược lại: khôi phục bố cục (màn Cấu hình trang chủ) không đụng phong cách đã lưu
    await t.pumpWidget(app(const SizedBox()));
    await t.pumpWidget(app(const HomeSettingsPage()));
    await frames(t, 20);
    await t.ensureVisible(find.text('Khôi phục bố cục mặc định'));
    await t.tap(find.text('Khôi phục bố cục mặc định'));
    await frames(t, 10);
    final state = t.state(find.byType(HomeSettingsPage)) as dynamic;
    expect((state.layout as HomeLayout).toJson(), HomeLayout.defaults().toJson());
    expect(repo.load('guest').preset, HomeStyle.midnight);
    await t.pumpWidget(app(const SizedBox()));
  });

  // ------------------------------------------------------------------ HP06
  test('HP06 sáng / tối / hệ thống: mọi preset × nhiều màu chủ đạo → chữ thường ≥ 4.5:1 trên nền và trong thẻ; thanh trạng thái đúng', () {
    for (final seed in AppColors.seeds) {
      for (final b in Brightness.values) {
        for (final preset in HomeStyle.presets.where((p) => p != HomeStyle.classic && p != HomeStyle.personal)) {
          for (final card in [HomeStyle.cardSolid, HomeStyle.cardSoft, HomeStyle.cardGlass]) {
            for (final accent in [true, false]) {
              final style = HomeStyle(preset: preset, cardStyle: card, styleAccent: accent);
              final theme = buildTheme(b, seed, style: style);
              final s = theme.colorScheme;
              final dark = theme.brightness == Brightness.dark;
              expect(dark, b == Brightness.dark || preset == HomeStyle.midnight);
              for (final strict in [true, false]) {
                final tone = toneFor(style, theme, strict: strict);
                final cardBase = dark ? s.surfaceContainerHigh : s.surfaceContainerLowest;
                for (final c in presetLook(preset, dark)!.samples) {
                  final bg = Color.lerp(c, s.surface, tone.scrim)!;
                  final onCard = Color.lerp(bg, cardBase, tone.cardAlpha)!;
                  checkContrast(s, cardBase, bg, onCard, '$preset/$card/$b/${colorHex(seed)}/$accent/$strict');
                }
              }
            }
          }
        }
      }
    }
    // Nền tối → thanh trạng thái chữ sáng và ngược lại
    expect(overlayStyleFor(Brightness.dark).statusBarIconBrightness, Brightness.light);
    expect(overlayStyleFor(Brightness.light).statusBarIconBrightness, Brightness.dark);
  });

  testWidgets('HP06 Midnight trong theme sáng: xem trước tối; Aurora theo theme hệ thống (tối)', (t) async {
    phone(t);
    await t.pumpWidget(
      app(
        HomePage(
          previewLayout: HomeLayout.defaults(),
          previewStyle: const HomeStyle(preset: HomeStyle.midnight),
        ),
      ),
    );
    await frames(t, 10);
    final ctx = t.element(find.byType(SliverAppBar));
    expect(Theme.of(ctx).brightness, Brightness.dark);
    expect(t.widget<SliverAppBar>(find.byType(SliverAppBar)).systemOverlayStyle!.statusBarIconBrightness, Brightness.light);
    // Xem trước theo chế độ Sáng/Tối người dùng chọn trong Cài đặt (như theme gốc)
    await t.runAsync(() async {
      store.put(E.appSettings, {...store.all(E.appSettings).first, 'theme': 'dark'});
      await Future<void>.delayed(const Duration(milliseconds: 50));
    });
    await t.pumpWidget(
      app(
        HomePage(
          previewLayout: HomeLayout.defaults(),
          previewStyle: const HomeStyle(preset: HomeStyle.aurora),
        ),
        mode: ThemeMode.dark,
      ),
    );
    await frames(t, 10);
    expect(Theme.of(t.element(find.byType(SliverAppBar))).brightness, Brightness.dark);
    expect(t.takeException(), isNull);
  });

  // ------------------------------------------------------------------ HP07
  test('HP07 ảnh sáng / tối / rối: tự tăng scrim & độ đặc thẻ để chữ ≥ 4.5:1 ở cả hai theme', () {
    final cases = {'sáng': (0.85, 1.0), 'tối': (0.0, 0.12), 'rối': (0.0, 1.0), 'dịu': (0.45, 0.6)};
    for (final b in Brightness.values) {
      final theme = buildTheme(b, AppColors.seeds[1]);
      final s = theme.colorScheme;
      final cardBase = b == Brightness.dark ? s.surfaceContainerHigh : s.surfaceContainerLowest;
      for (final MapEntry(key: name, value: (lo, hi)) in cases.entries) {
        for (final user in [0.0, 0.35, 0.8]) {
          for (final card in [HomeStyle.cardSolid, HomeStyle.cardGlass]) {
            final style = HomeStyle(preset: HomeStyle.personal, wallpaperId: 'x', toneLo: lo, toneHi: hi, overlay: user, cardStyle: card);
            final tone = toneFor(style, theme);
            expect(tone.scrim, greaterThanOrEqualTo(user), reason: 'không giảm lựa chọn của người dùng');
            if (name == 'dịu' && user == 0) {
              final busyTone = toneFor(HomeStyle(preset: HomeStyle.personal, wallpaperId: 'x', toneLo: 0, toneHi: 1, cardStyle: card), theme);
              expect(tone.scrim, lessThan(busyTone.scrim), reason: 'ảnh dịu phủ ít hơn ảnh rối');
            }
            for (final px in [grayOf(lo), grayOf(hi)]) {
              final bg = Color.lerp(px, s.surface, tone.scrim)!;
              checkContrast(s, cardBase, bg, Color.lerp(bg, cardBase, tone.cardAlpha)!, '$name/$b/$user/$card');
            }
          }
        }
      }
    }
    // Ảnh rối → gợi ý chỉ dùng cho vùng chào hỏi
    final busy = processWallpaper(jpeg(800, 1000, checker: true))!;
    expect(busy.busy, isTrue);
    expect(HomeStyle.defaults.withWallpaper('id', busy).scope, HomeStyle.scopeHero);
  });

  // ------------------------------------------------------------------ HP08
  testWidgets('HP08 mở thư viện rồi huỷ: không đổi nền, không tạo tệp', (t) async {
    phone(t, const Size(390, 2400));
    picker.next = null;
    await t.pumpWidget(app(const AppStyleSettingsPage()));
    await frames(t, 20);
    await t.ensureVisible(find.text('Ảnh của bạn'));
    await t.pump();
    await t.runAsync(() async {
      await t.tap(find.text('Ảnh của bạn'));
      await Future<void>.delayed(const Duration(milliseconds: 300));
    });
    await frames(t, 10);
    expect(picker.calls, 1);
    expect(t.widget<AppStylePreview>(find.byType(AppStylePreview)).style, HomeStyle.defaults);
    final wp = Directory('${dir.path}/wallpapers/guest');
    expect(!wp.existsSync() || wp.listSync().isEmpty, isTrue);
    await t.pumpWidget(app(const SizedBox()));
  });

  testWidgets('HP08b chọn ảnh → xem trước Ảnh của bạn; Lưu → áp dụng; tệp ảnh nền nằm trong kho riêng', (t) async {
    phone(t, const Size(390, 2400));
    picker.next = XFile.fromData(jpeg(1200, 1600), mimeType: 'image/jpeg');
    await t.pumpWidget(
      app(
        Builder(
          builder: (c) => Scaffold(
            body: TextButton(
              onPressed: () => Navigator.push(c, MaterialPageRoute<void>(builder: (_) => const AppStyleSettingsPage())),
              child: const Text('mở'),
            ),
          ),
        ),
      ),
    );
    await t.tap(find.text('mở'));
    await frames(t, 40);
    await t.ensureVisible(find.text('Ảnh của bạn'));
    await t.pump();
    await t.runAsync(() async {
      await t.tap(find.text('Ảnh của bạn'));
      for (var i = 0; i < 60 && t.widget<AppStylePreview>(find.byType(AppStylePreview)).style.wallpaperId == null; i++) {
        await Future<void>.delayed(const Duration(milliseconds: 100));
        await t.pump();
      }
    });
    await frames(t, 10);
    final draft = t.widget<AppStylePreview>(find.byType(AppStylePreview)).style;
    expect(draft.isPersonal, isTrue);
    expect(repo.load('guest'), HomeStyle.defaults, reason: 'chưa lưu thì chưa áp dụng');
    await t.runAsync(() async {
      await t.tap(find.text('Áp dụng'));
      for (var i = 0; i < 40 && repo.load('guest').wallpaperId == null; i++) {
        await Future<void>.delayed(const Duration(milliseconds: 50));
      }
      await Future<void>.delayed(const Duration(milliseconds: 300)); // dọn ảnh tạm xong
    });
    await frames(t, 60);
    expect(repo.load('guest').wallpaperId, draft.wallpaperId);
    expect(File('${dir.path}/wallpapers/guest/${draft.wallpaperId}').existsSync(), isTrue);
    expect(find.byType(AppStyleSettingsPage), findsNothing, reason: 'áp dụng xong đóng trang');
    expect(t.takeException(), isNull);
  });

  // ------------------------------------------------------------------ HP09
  test('HP09 ảnh xoay EXIF + ảnh lớn: đúng hướng, ≤1920px, ≤2MB, không còn EXIF/GPS; ảnh hỏng → null', () {
    final rotated = processWallpaper(jpeg(4000, 3000, orientation: 6, gps: true))!;
    expect(rotated.width, 1440, reason: 'xoay 90° → ảnh dọc');
    expect(rotated.height, 1920);
    expect(rotated.bytes.length, lessThanOrEqualTo(2 * 1024 * 1024));
    final back = img.decodeJpg(rotated.bytes)!;
    expect(back.exif.isEmpty, isTrue, reason: 'bỏ metadata (vị trí, hướng…)');
    expect(back.exif.gpsIfd.isEmpty, isTrue);
    // Orientation 6 = xoay 90° theo chiều kim đồng hồ: nửa trái tối của ảnh gốc thành nửa TRÊN
    expect(back.getPixel(720, 200).r, lessThan(80));
    expect(back.getPixel(720, 1700).r, greaterThan(180));
    final noisy = processWallpaper(jpeg(3000, 3000, noisy: true))!;
    expect(noisy.bytes.length, lessThanOrEqualTo(2 * 1024 * 1024), reason: 'ảnh nhiễu khó nén vẫn dưới giới hạn');
    expect(max(noisy.width, noisy.height), lessThanOrEqualTo(1920));
    final small = processWallpaper(jpeg(600, 400))!;
    expect((small.width, small.height), (600, 400), reason: 'ảnh nhỏ không phóng to');
    expect(processWallpaper(Uint8List.fromList(List.filled(500, 7))), isNull);
  });

  // ------------------------------------------------------------------ HP10
  test('HP10 đổi / xoá ảnh nền: dọn đúng ảnh nền cũ, không đụng ảnh giao dịch / hóa đơn', () async {
    final receipt = store.addFile(Uint8List.fromList(List.filled(2048, 3)), 'image/jpeg', name: 'hoadon.jpg');
    await Future<void>.delayed(const Duration(milliseconds: 100));
    final p = processWallpaper(jpeg(600, 800))!;
    final a = await repo.addWallpaper('guest', p.bytes);
    await repo.save('guest', personalWith(a, p));
    final b = await repo.addWallpaper('guest', p.bytes);
    final tmp = await repo.addWallpaper('guest', p.bytes); // xem trước bị bỏ
    await repo.save('guest', personalWith(b, p));
    expect(File('${dir.path}/wallpapers/guest/$a').existsSync(), isFalse, reason: 'ảnh cũ đã đổi → xoá');
    expect(File('${dir.path}/wallpapers/guest/$tmp').existsSync(), isFalse, reason: 'ảnh tạm không dùng → xoá');
    expect(File('${dir.path}/wallpapers/guest/$b').existsSync(), isTrue);
    await repo.save('guest', repo.load('guest').withoutWallpaper());
    expect(repo.load('guest').isClassic, isTrue);
    expect(File('${dir.path}/wallpapers/guest/$b').existsSync(), isFalse, reason: 'xoá ảnh nền');
    expect(File('${dir.path}/files/$receipt').existsSync(), isTrue, reason: 'ảnh hóa đơn còn nguyên');
    expect((await store.readFile(receipt))!.length, 2048);
  });

  // ------------------------------------------------------------------ HP11
  test('HP11 tệp mất / JSON hỏng / preset lạ / phiên bản mới: về Classic an toàn, giữ khoá lạ', () async {
    for (final raw in [
      null,
      'không phải json',
      '{"preset":"neon"}',
      42,
      '[]',
      '{"preset":"personal"}',
      {'overlay': 'x', 'preset': 7},
    ]) {
      expect(HomeStyle.fromJson(raw).isClassic, isTrue, reason: '$raw');
    }
    final future = HomeStyle.fromJson({
      'version': 9,
      'preset': 'aurora',
      'overlay': 3,
      'alignX': -9,
      'newThing': {'a': 1},
    });
    expect(future.preset, HomeStyle.aurora);
    expect(future.overlay, HomeStyle.maxOverlay);
    expect(future.alignX, -1);
    expect(future.toJson()['newThing'], {'a': 1}, reason: 'merge khoá lạ');
    await Hive.box<String>('home_style').put('style:guest', '{{hỏng');
    expect(repo.load('guest'), HomeStyle.defaults);
    // Ảnh nền bị xoá ngoài ý muốn → lưu thành Classic
    final s = await repo.save('guest', const HomeStyle(preset: HomeStyle.personal, wallpaperId: 'missing'));
    expect(s.isClassic, isTrue);
  });

  testWidgets('HP11b phong cách Ảnh nhưng tệp đã mất: trang chủ vẫn dựng (nền trơn), không crash', (t) async {
    phone(t);
    const style = HomeStyle(preset: HomeStyle.personal, wallpaperId: 'gone', toneLo: 0, toneHi: 1);
    await t.runAsync(() async {
      await t.pumpWidget(app(HomePage(previewLayout: HomeLayout.defaults(), previewStyle: style)));
      await Future<void>.delayed(const Duration(milliseconds: 200));
    });
    await frames(t, 20);
    expect(find.byType(StyleBackdrop), findsOneWidget);
    expect(find.text('Xin chào 👋'), findsOneWidget);
    expect(t.takeException(), isNull);
  });

  // ------------------------------------------------------------------ HP12
  test('HP12 chuyển tài khoản / khách: phong cách & ảnh tách riêng, xoá tài khoản thì dọn sạch', () async {
    final p = processWallpaper(jpeg(600, 800))!;
    final ua = HomeStyleRepo.ownerOf('user-A'), ub = HomeStyleRepo.ownerOf('user-B');
    expect(HomeStyleRepo.ownerOf(null), 'guest');
    expect(HomeStyleRepo.ownerOf('../../x'), isNot(contains('/')));
    final a = await repo.addWallpaper(ua, p.bytes);
    await repo.save(ua, personalWith(a, p));
    await repo.save('guest', const HomeStyle(preset: HomeStyle.nature));
    expect(repo.load(ub), HomeStyle.defaults, reason: 'người khác không thấy');
    expect(await repo.readWallpaper(ub, a), isNull, reason: 'không đọc được ảnh của người khác');
    expect(repo.load('guest').preset, HomeStyle.nature);
    expect(Directory('${dir.path}/wallpapers/$ua').listSync().length, 1);
    await store.wipe(); // đăng xuất xoá dữ liệu tài chính trên máy
    expect(repo.load(ua).wallpaperId, a, reason: 'đăng xuất không xoá phong cách riêng của máy');
    await repo.purge(ua); // xoá tài khoản
    expect(repo.load(ua), HomeStyle.defaults);
    expect(Directory('${dir.path}/wallpapers/$ua').listSync(), isEmpty);
    expect(repo.load('guest').preset, HomeStyle.nature);
  });

  // ------------------------------------------------------------------ HP13
  test('HP13 đồng bộ bố cục (offline/online): không ghi đè phong cách, không mất bố cục, giữ khoá lạ', () async {
    await repo.save('guest', const HomeStyle(preset: HomeStyle.sunset, cardStyle: HomeStyle.cardSoft));
    final before = store.dirtyCount();
    // Máy khác đẩy về bố cục mới (+ khoá lạ của bản mới hơn)
    store.put(E.appSettings, {
      ...store.all(E.appSettings).first,
      'menuLayoutJson': '{"tabs":["home"],"home":{"order":["recent","balance"],"hidden":["love"],"futureKey":"giữ"},"other":1}',
    });
    expect(repo.load('guest').preset, HomeStyle.sunset, reason: 'phong cách không nằm trong AppSettings');
    expect(store.all(E.appSettings).first.toString(), isNot(contains('sunset')));
    expect(store.all(E.appSettings).first.toString(), isNot(contains('wallpaper')));
    final layout = HomeLayout.of(store);
    expect(layout.order.take(2), ['recent', 'balance']);
    expect(layout.hidden, contains('love'));
    layout.save(store);
    final saved = store.all(E.appSettings).first['menuLayoutJson'] as String;
    expect(saved, contains('futureKey'));
    expect(saved, contains('"other":1'));
    expect(store.dirtyCount(), greaterThanOrEqualTo(before), reason: 'bố cục vẫn đồng bộ như cũ');
    expect(repo.load('guest').cardStyle, HomeStyle.cardSoft);
  });

  // ------------------------------------------------------------------ HP14
  testWidgets('HP14 xem trước luôn ẩn số tiền (cả semantics); ô xem trước dùng dữ liệu giả', (t) async {
    phone(t, const Size(390, 2400));
    final sem = t.ensureSemantics();
    await t.pumpWidget(app(const AppStyleSettingsPage()));
    await frames(t, 20);
    await t.ensureVisible(find.text('Aurora'));
    await t.pump();
    await t.tap(find.text('Aurora'));
    await frames(t, 10);
    // Mọi màn trong ô xem trước nhiều màn: không số thật
    for (final screen in PreviewScreen.values) {
      await t.tap(find.descendant(of: find.byType(AppStylePreview), matching: find.text(screen.label)).last);
      await frames(t, 10);
      expect(t.widget<AppStylePreview>(find.byType(AppStylePreview)).screen, screen);
      expect(find.textContaining('123.000'), findsNothing, reason: 'ô xem trước không dùng số thật');
      expect(find.textContaining('5.000.000'), findsNothing);
    }
    await t.pumpWidget(app(const HomeSettingsPage()));
    await frames(t, 20);
    await t.tap(find.widgetWithText(OutlinedButton, 'Xem trước'));
    await frames(t, 40);
    final home = t.widget<HomePage>(find.byType(HomePage));
    expect(home.previewLayout!.hideMoney, isTrue);
    expect(find.textContaining('5.000.000'), findsNothing);
    expect(find.textContaining('123.000'), findsNothing);
    expect(find.bySemanticsLabel(RegExp(r'5\.000\.000|123\.000')), findsNothing);
    expect(find.text('••••••'), findsWidgets);
    sem.dispose();
  });

  // ------------------------------------------------------------------ HP15
  testWidgets('HP15 đổi tiền tệ chính dưới mọi preset: trang chủ hiển thị theo logic cũ, không tạo bản ghi bẩn', (t) async {
    phone(t);
    for (final base in ['VND', 'USD']) {
      await t.runAsync(() async {
        store.put(E.appSettings, {...store.all(E.appSettings).first, 'baseCurrencyCode': base});
        await Future<void>.delayed(const Duration(milliseconds: 50));
      });
      final dirty = store.dirtyCount();
      final snapshot = store.all(E.transactions).toString() + store.all(E.accounts).toString();
      String? classicText;
      for (final preset in HomeStyle.presets.where((p) => p != HomeStyle.personal)) {
        await t.pumpWidget(
          app(
            HomePage(
              previewLayout: HomeLayout.defaults(),
              previewStyle: HomeStyle(preset: preset),
            ),
          ),
        );
        await frames(t, 120); // số dư đếm lên xong
        final texts = t.widgetList<Text>(find.byType(Text)).map((w) => w.data ?? '').where((s) => RegExp(r'\d').hasMatch(s)).toList()..sort();
        classicText ??= texts.join('|');
        expect(texts.join('|'), classicText, reason: '$base/$preset: cùng số liệu như Classic');
      }
      expect(store.dirtyCount(), dirty, reason: 'không ghi gì vào dữ liệu tài chính');
      expect(store.all(E.transactions).toString() + store.all(E.accounts).toString(), snapshot);
    }
  });

  // ------------------------------------------------------------------ HP16
  testWidgets('HP16 cuộn / bấm thẻ / mở giao dịch: lớp nền không chặn tương tác', (t) async {
    phone(t, const Size(390, 800));
    await t.runAsync(() => repo.save('guest', const HomeStyle(preset: HomeStyle.aurora, cardStyle: HomeStyle.cardGlass)));
    final router = GoRouter(
      routes: [
        GoRoute(path: '/', builder: (_, _) => const HomePage()),
        GoRoute(
          path: '/accounts',
          builder: (_, _) => const Scaffold(body: Text('TRANG TÀI KHOẢN')),
        ),
      ],
    );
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
    await frames(t, 30);
    expect(find.byType(StyleBackdrop), findsOneWidget, reason: 'phong cách đã lưu được áp dụng');
    // Thanh tiêu đề: trong suốt ở đầu trang; nổi trên nội dung khi cuộn → kính mờ (vẫn thấy nền), không nền đặc
    final bar = t.widget<SliverAppBar>(find.byType(SliverAppBar));
    expect(bar.backgroundColor!.a, 0);
    expect(bar.flexibleSpace, isA<ScrolledGlass>());
    double glass() => t.widget<AnimatedOpacity>(find.descendant(of: find.byType(ScrolledGlass), matching: find.byType(AnimatedOpacity))).opacity;
    expect(glass(), 0, reason: 'đầu trang: không có lớp kính');
    final scroll = find.byType(Scrollable).first;
    await t.drag(scroll, const Offset(0, -300));
    await frames(t, 20);
    expect(t.state<ScrollableState>(scroll).position.pixels, greaterThan(0));
    // Kéo về gần đầu (còn nội dung phía trên) → thanh hiện lại, nổi trên nội dung
    await t.drag(scroll, const Offset(0, 250));
    await frames(t, 20);
    expect(glass(), 1, reason: 'thanh nổi trên nội dung → kính mờ');
    await t.drag(scroll, const Offset(0, 600));
    await frames(t, 60);
    await t.tap(find.text('Tổng số dư'));
    await frames(t, 60);
    expect(find.text('TRANG TÀI KHOẢN'), findsOneWidget, reason: 'bấm thẻ vẫn mở trang');
    expect(t.takeException(), isNull);
  });

  // ------------------------------------------------------------------ HP17
  testWidgets('HP17 chữ lớn / máy tính bảng / màn hẹp: không tràn ở mọi preset & cả màn cài đặt', (t) async {
    for (final (size, scale) in [(const Size(320, 900), 1.3), (const Size(1024, 1366), 1.0), (const Size(360, 800), 2.0)]) {
      t.view.physicalSize = size * 2;
      t.view.devicePixelRatio = 2;
      for (final preset in [HomeStyle.classic, HomeStyle.minimal, HomeStyle.nature, HomeStyle.midnight]) {
        await t.pumpWidget(
          app(
            HomePage(
              previewLayout: HomeLayout.defaults(),
              previewStyle: HomeStyle(preset: preset, greeting: true),
            ),
            textScale: scale,
          ),
        );
        await frames(t, 10);
        expect(t.takeException(), isNull, reason: '$size × $scale / $preset');
      }
      await t.pumpWidget(app(const AppStyleSettingsPage(), textScale: scale));
      await frames(t, 10);
      await t.ensureVisible(find.text('Nature'));
      await frames(t, 5);
      await t.tap(find.text('Nature'));
      await frames(t, 10);
      expect(t.takeException(), isNull, reason: 'cài đặt $size × $scale');
    }
    t.view.reset();
  });

  // ------------------------------------------------------------------ HP18
  testWidgets('HP18 nền tĩnh: không có animation chạy liên tục (dựng xong là ngừng vẽ), giảm chuyển động → đổi nền tức thì', (t) async {
    phone(t);
    for (final preset in [HomeStyle.aurora, HomeStyle.midnight, HomeStyle.nature, HomeStyle.sunset, HomeStyle.minimal]) {
      final theme = buildTheme(Brightness.light, AppColors.seeds.first);
      await t.pumpWidget(
        app(
          Theme(
            data: theme,
            child: StyleBackdrop(
              style: HomeStyle(preset: preset),
              child: const Center(child: Text('nội dung')),
            ),
          ),
        ),
      );
      await t.pumpAndSettle(); // sẽ timeout nếu có animation lặp
      expect(t.binding.hasScheduledFrame, isFalse, reason: preset);
    }
    Widget reduced(String preset) => app(
      Builder(
        builder: (c) => MediaQuery(
          data: MediaQuery.of(c).copyWith(disableAnimations: true),
          child: StyleBackdrop(
            style: HomeStyle(preset: preset),
            child: const SizedBox(),
          ),
        ),
      ),
    );
    await t.pumpWidget(reduced(HomeStyle.sunset));
    await t.pumpAndSettle();
    await t.pumpWidget(reduced(HomeStyle.aurora));
    await t.pump();
    // Không có pha chuyển cảnh: chỉ còn đúng một lớp nền (Aurora), lớp cũ biến mất ngay
    final painters = t.widgetList<CustomPaint>(find.byWidgetPredicate((w) => w is CustomPaint && w.painter is PresetPainter)).toList();
    expect(painters.length, 1, reason: 'giảm chuyển động: đổi nền tức thì');
    expect((painters.single.painter! as PresetPainter).look, same(presetLook(HomeStyle.aurora, false)));
  });

  // ------------------------------------------------------------------ HP19 (đo trong môi trường test, không phải máy thật)
  testWidgets('HP19 đo dựng / vẽ lại trang chủ: Classic vs preset vs ảnh (môi trường test headless)', (t) async {
    phone(t);
    final p = processWallpaper(jpeg(1440, 1920))!;
    final id = await t.runAsync(() => repo.addWallpaper('guest', p.bytes));
    wallpapers[id!] = p.bytes;
    final styles = {
      'Classic': HomeStyle.defaults,
      'Aurora · kính': const HomeStyle(preset: HomeStyle.aurora, cardStyle: HomeStyle.cardGlass),
      'Midnight': const HomeStyle(preset: HomeStyle.midnight),
      'Ảnh cá nhân': personalWith(id!, p),
    };
    final out = <String>[];
    for (final MapEntry(key: name, value: style) in styles.entries) {
      await t.runAsync(() async {
        await t.pumpWidget(app(HomePage(previewLayout: HomeLayout.defaults(), previewStyle: style)));
        await Future<void>.delayed(const Duration(milliseconds: 150));
      });
      await frames(t, 20);
      final sw = Stopwatch();
      const rounds = 30;
      for (var i = 0; i < rounds; i++) {
        // Dữ liệu đổi (như vừa thêm giao dịch) → trang chủ dựng lại, nền thì không. Chỉ tính thời gian dựng + vẽ khung.
        await t.runAsync(() async => store.put(E.appSettings, {...store.all(E.appSettings).first, 'tick': i}));
        sw.start();
        await t.pump(const Duration(milliseconds: 16));
        sw.stop();
      }
      if (style.isPersonal) expect(find.byType(Image), findsOneWidget, reason: 'ảnh nền thực sự được vẽ');
      out.add('${name.padRight(14)} ${(sw.elapsedMicroseconds / rounds / 1000).toStringAsFixed(2)} ms/khung');
      expect(t.takeException(), isNull);
    }
    // ignore: avoid_print
    print('HP19 (headless, debug test env):\n${out.join('\n')}');
  });
}
