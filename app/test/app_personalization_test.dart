// Cá nhân hóa toàn ứng dụng (AP): phong cách áp lên theme gốc + token (ThemeExtension), mọi route, thanh điều hướng;
// Midnight tối toàn app nhưng không đổi lựa chọn Sáng/Tối; Classic không đổi; migration v1 → v2; tương phản; không khung đôi.
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hive_ce/hive.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'package:lht_money/core/app_style.dart';
import 'package:lht_money/core/theme.dart';
import 'package:lht_money/data/home_style.dart';
import 'package:lht_money/data/local_store.dart';
import 'package:lht_money/features/app_style_settings.dart';
import 'package:lht_money/features/home.dart';
import 'package:lht_money/features/home_style_view.dart';
import 'package:lht_money/features/nav_bar.dart';
import 'package:lht_money/features/style_backdrop.dart';
import 'package:lht_money/providers.dart';

const _styled = [HomeStyle.minimal, HomeStyle.aurora, HomeStyle.nature, HomeStyle.midnight, HomeStyle.sunset];

void main() {
  late Directory dir;
  late LocalStore store;
  late HomeStyleRepo repo;

  setUpAll(() async {
    await initializeDateFormatting('vi');
    final loader = FontLoader('BeVietnamPro');
    for (final w in ['Regular', 'Medium', 'SemiBold', 'Bold', 'ExtraBold']) {
      loader.addFont(Future.value(ByteData.sublistView(File('assets/fonts/BeVietnamPro-$w.ttf').readAsBytesSync())));
    }
    await loader.load();
  });
  setUp(() async {
    dir = await Directory.systemTemp.createTemp('lht_app_style');
    Hive.init(dir.path);
    store = LocalStore();
    await store.initForTest(filesDir: '${dir.path}/files');
    services = Services.forTest(store);
    repo = await HomeStyleRepo.open(filesRoot: '${dir.path}/wallpapers');
    HomeStyleRepo.instance = repo;
    store.put(E.appSettings, {'baseCurrencyCode': 'VND', 'financeMonthStartDay': 1, 'theme': 'light', 'primaryColor': '#3E63DD'});
    store.put(E.currencies, {'code': 'VND', 'name': 'VND', 'symbol': '₫', 'decimals': 0, 'symbolPosition': 1, 'isBase': true});
  });
  tearDown(() async {
    HomeStyleRepo.instance = null;
    await Hive.close();
    await dir.delete(recursive: true);
  });

  void phone(WidgetTester t, [Size size = const Size(390, 1400)]) {
    t.view.physicalSize = size * 3;
    t.view.devicePixelRatio = 3;
    addTearDown(t.view.reset);
  }

  Future<void> frames(WidgetTester t, [int n = 30]) async {
    for (var i = 0; i < n; i++) {
      await t.pump(const Duration(milliseconds: 16));
    }
  }

  /// Như LhtApp: theme gốc dựng từ phong cách đã áp dụng (Midnight → luôn tối), mọi trang bọc AppRouteFrame.
  Widget root(Widget page, {bool decorate = true}) => ProviderScope(
    child: Consumer(
      builder: (context, ref, _) {
        final style = ref.watch(homeStyleProvider);
        final seed = seedOf(store);
        return MaterialApp(
          theme: buildTheme(Brightness.light, seed, style: style),
          darkTheme: buildTheme(Brightness.dark, seed, style: style),
          themeMode: forcesDark(style) ? ThemeMode.dark : ThemeMode.light,
          locale: const Locale('vi'),
          supportedLocales: const [Locale('vi')],
          localizationsDelegates: const [GlobalMaterialLocalizations.delegate, GlobalWidgetsLocalizations.delegate, GlobalCupertinoLocalizations.delegate],
          home: AppRouteFrame(decorate: decorate, child: page),
        );
      },
    ),
  );

  // ------------------------------------------------------------------ AP01–AP05 migration
  test('AP01 migration v1 → v2: preset có sẵn → toàn ứng dụng; ảnh cá nhân v1 giữ phạm vi trang chủ; hero giữ nguyên', () {
    expect(HomeStyle.fromJson({'preset': 'aurora', 'scope': 'full'}).scope, HomeStyle.scopeApp);
    expect(HomeStyle.fromJson({'preset': 'personal', 'wallpaperLocalId': 'w', 'scope': 'full'}).scope, HomeStyle.scopeHome);
    expect(HomeStyle.fromJson({'preset': 'personal', 'wallpaperLocalId': 'w', 'scope': 'hero'}).scope, HomeStyle.scopeHero);
    expect(HomeStyle.fromJson({'version': 2, 'preset': 'personal', 'wallpaperLocalId': 'w', 'scope': 'app'}).scope, HomeStyle.scopeApp);
    expect(HomeStyle.fromJson({'version': 2, 'preset': 'nature', 'scope': 'home'}).scope, HomeStyle.scopeHome);
    expect(HomeStyle.fromJson({'version': 2, 'preset': 'nature', 'scope': 'lạ'}).scope, HomeStyle.scopeApp);
  });

  test('AP02 migration giữ khoá lạ, ghi version 2, màu nhấn mặc định bật', () {
    final s = HomeStyle.fromJson({
      'preset': 'sunset',
      'future': 1,
      'nested': {'a': 'b'},
    });
    final json = s.toJson();
    expect(json['version'], 2);
    expect(json['future'], 1);
    expect(json['nested'], {'a': 'b'});
    expect(s.styleAccent, isTrue);
    expect(HomeStyle.fromJson({...json, 'styleAccent': false}).styleAccent, isFalse);
    expect(HomeStyle.fromJson(HomeStyle.fromJson(json).toJson()), s, reason: 'đọc-ghi ổn định');
  });

  test('AP03 lưu / đọc lại phong cách toàn app qua HomeStyleRepo (nguồn duy nhất)', () async {
    const style = HomeStyle(preset: HomeStyle.aurora, scope: HomeStyle.scopeHome, cardStyle: HomeStyle.cardGlass, styleAccent: false);
    await repo.save('guest', style);
    await Hive.close();
    Hive.init(dir.path);
    final again = await HomeStyleRepo.open(filesRoot: '${dir.path}/wallpapers');
    expect(again.load('guest'), style);
    expect(store.all(E.appSettings).first.toString(), isNot(contains('aurora')), reason: 'không ghi vào AppSettings đồng bộ');
  });

  test('AP04 decorated / decoratesApp theo preset, ảnh và phạm vi', () {
    expect(HomeStyle.defaults.decorated, isFalse);
    expect(const HomeStyle(preset: HomeStyle.personal).decorated, isFalse, reason: 'chưa có ảnh');
    expect(const HomeStyle(preset: HomeStyle.aurora).decoratesApp, isTrue);
    expect(const HomeStyle(preset: HomeStyle.aurora, scope: HomeStyle.scopeHome).decoratesApp, isFalse);
    expect(const HomeStyle(preset: HomeStyle.aurora, scope: HomeStyle.scopeHero).decorated, isTrue);
    expect(const HomeStyle(preset: HomeStyle.personal, wallpaperId: 'w').withoutWallpaper().isClassic, isTrue);
  });

  // ------------------------------------------------------------------ AP10–AP19 theme / token
  test('AP10 Classic: theme gốc y hệt trước (cùng bảng màu, token Classic)', () {
    for (final b in Brightness.values) {
      for (final seed in AppColors.seeds) {
        final plain = buildTheme(b, seed);
        final withExtras = buildTheme(b, seed, style: const HomeStyle(greeting: true, cardStyle: HomeStyle.cardGlass));
        expect(withExtras.colorScheme, plain.colorScheme);
        expect(withExtras.scaffoldBackgroundColor, plain.scaffoldBackgroundColor);
        expect(plain.extension<AppStyleTokens>()!.classic, isTrue);
        expect(plain.brightness, b);
      }
    }
  });

  test('AP11 mọi preset × Sáng/Tối × màu chủ đạo × màu nhấn: chữ ≥ 4.5:1 trên mọi bề mặt, thanh điều hướng ≥ 4.5:1', () {
    for (final seed in AppColors.seeds) {
      for (final b in Brightness.values) {
        for (final preset in _styled) {
          for (final accent in [true, false]) {
            final style = HomeStyle(preset: preset, styleAccent: accent);
            final th = buildTheme(b, seed, style: style);
            final s = th.colorScheme;
            final why = '$preset/$b/${colorHex(seed)}/$accent';
            for (final surface in [s.surface, s.surfaceContainerLowest, s.surfaceContainerLow, s.surfaceContainer, s.surfaceContainerHigh]) {
              expect(contrastRatio(s.onSurface, surface), greaterThanOrEqualTo(4.5), reason: '$why onSurface');
              expect(contrastRatio(s.onSurfaceVariant, surface), greaterThanOrEqualTo(4.5), reason: '$why onSurfaceVariant');
              expect(contrastRatio(s.primary, surface), greaterThanOrEqualTo(3), reason: '$why primary (icon/nút)');
            }
            expect(contrastRatio(s.primary, s.surface), greaterThanOrEqualTo(4.5), reason: '$why primary chữ trên nền');
            expect(contrastRatio(s.onPrimary, s.primary), greaterThanOrEqualTo(4.5), reason: '$why chữ trên nút');
            final tk = th.extension<AppStyleTokens>()!;
            final navOpaque = tk.navBackground.withValues(alpha: 1);
            expect(contrastRatio(tk.navSelected, navOpaque), greaterThanOrEqualTo(4.5), reason: '$why nav chọn');
            expect(contrastRatio(tk.navUnselected, navOpaque), greaterThanOrEqualTo(4.5), reason: '$why nav thường');
            expect(tk.style, style);
            expect(tk.surfaceSolid.a, 1, reason: 'bề mặt đặc cho overlay/sheet');
          }
        }
      }
    }
  });

  test('AP12 Midnight: luôn tối ở cả theme Sáng lẫn Tối, không đổi lựa chọn Sáng/Tối đã lưu', () {
    const m = HomeStyle(preset: HomeStyle.midnight);
    expect(forcesDark(m), isTrue);
    expect(buildTheme(Brightness.light, AppColors.seeds.first, style: m).brightness, Brightness.dark);
    expect(buildTheme(Brightness.dark, AppColors.seeds.first, style: m).brightness, Brightness.dark);
    expect(store.all(E.appSettings).first['theme'], 'light');
    for (final p in _styled.where((p) => p != HomeStyle.midnight)) {
      expect(forcesDark(HomeStyle(preset: p)), isFalse);
      expect(buildTheme(Brightness.light, AppColors.seeds.first, style: HomeStyle(preset: p)).brightness, Brightness.light);
    }
  });

  test('AP13 màu nhấn: bật → theo phong cách (không phụ thuộc màu chủ đạo); tắt → theo màu chủ đạo người dùng', () {
    final a = AppColors.seeds.first, b = AppColors.seeds.last;
    const on = HomeStyle(preset: HomeStyle.sunset);
    const off = HomeStyle(preset: HomeStyle.sunset, styleAccent: false);
    expect(buildTheme(Brightness.light, a, style: on).colorScheme.primary, buildTheme(Brightness.light, b, style: on).colorScheme.primary);
    expect(buildTheme(Brightness.light, a, style: off).colorScheme.primary, isNot(buildTheme(Brightness.light, b, style: off).colorScheme.primary));
  });

  test('AP14 theme được nhớ: cùng tham số → cùng đối tượng (không dựng lại mỗi lần rebuild)', () {
    const s = HomeStyle(preset: HomeStyle.nature);
    expect(identical(buildTheme(Brightness.light, AppColors.seeds.first, style: s), buildTheme(Brightness.light, AppColors.seeds.first, style: s)), isTrue);
  });

  test('AP15 màu ngữ nghĩa thu / chi không đổi theo phong cách', () {
    final before = (AppColors.income, AppColors.expense);
    for (final p in _styled) {
      buildTheme(Brightness.light, AppColors.seeds.first, style: HomeStyle(preset: p));
    }
    expect((AppColors.income, AppColors.expense), before);
  });

  // ------------------------------------------------------------------ AP20–AP39 route / nav / Home
  testWidgets('AP20 phạm vi toàn ứng dụng: mọi trang có đúng một lớp nền, Scaffold trong suốt', (t) async {
    phone(t);
    await t.runAsync(() => repo.save('guest', const HomeStyle(preset: HomeStyle.aurora)));
    await t.pumpWidget(
      root(
        Scaffold(
          appBar: AppBar(title: const Text('Giao dịch')),
          body: const Text('nội dung'),
        ),
      ),
    );
    await frames(t);
    expect(find.byType(StyleBackdrop), findsOneWidget);
    expect(Theme.of(t.element(find.text('nội dung'))).scaffoldBackgroundColor, Colors.transparent);
    final skin = BackdropSkin.of(t.element(find.text('nội dung')));
    expect(skin, isNotNull);
    expect(t.takeException(), isNull);
  });

  testWidgets('AP21 Home trong khung toàn app: không vẽ khung đôi', (t) async {
    phone(t);
    await t.runAsync(() => repo.save('guest', const HomeStyle(preset: HomeStyle.nature)));
    await t.pumpWidget(root(const HomePage()));
    await frames(t, 60);
    expect(find.byType(StyleBackdrop), findsOneWidget, reason: 'chỉ khung của route');
    expect(t.takeException(), isNull);
  });

  testWidgets('AP22 phạm vi chỉ trang chủ: trang khác nền đặc theo bảng màu, Home tự vẽ nền', (t) async {
    phone(t);
    await t.runAsync(() => repo.save('guest', const HomeStyle(preset: HomeStyle.sunset, scope: HomeStyle.scopeHome)));
    await t.pumpWidget(root(const Scaffold(body: Text('Thống kê'))));
    await frames(t);
    expect(find.byType(StyleBackdrop), findsNothing);
    final th = Theme.of(t.element(find.text('Thống kê')));
    expect(th.scaffoldBackgroundColor.a, 1, reason: 'nền đặc');
    expect(th.extension<AppStyleTokens>()!.style.preset, HomeStyle.sunset, reason: 'vẫn dùng bảng màu phong cách');
    await t.pumpWidget(root(const HomePage()));
    await frames(t, 60);
    expect(find.byType(StyleBackdrop), findsOneWidget);
    expect(t.takeException(), isNull);
  });

  testWidgets('AP23 trang cần nền đặc (decorate: false) không có lớp nền', (t) async {
    phone(t);
    await t.runAsync(() => repo.save('guest', const HomeStyle(preset: HomeStyle.aurora)));
    await t.pumpWidget(root(const Scaffold(body: Text('Điều khoản')), decorate: false));
    await frames(t);
    expect(find.byType(StyleBackdrop), findsNothing);
  });

  testWidgets('AP24 Classic: không lớp nền, không skin, token Classic', (t) async {
    phone(t);
    await t.pumpWidget(root(const Scaffold(body: Text('x'))));
    await frames(t);
    expect(find.byType(StyleBackdrop), findsNothing);
    expect(BackdropSkin.of(t.element(find.text('x'))), isNull);
    expect(AppStyleTokens.of(t.element(find.text('x')))!.classic, isTrue);
  });

  testWidgets('AP25 thanh điều hướng lấy màu từ token phong cách', (t) async {
    phone(t);
    for (final p in [HomeStyle.classic, HomeStyle.midnight, HomeStyle.nature]) {
      if (find.byType(StyledNavBar).evaluate().isNotEmpty) {
        // Áp dụng như từ màn cài đặt: cùng ProviderScope, theme gốc dựng lại
        final c = ProviderScope.containerOf(t.element(find.byType(StyledNavBar)));
        await t.runAsync(() => c.read(homeStyleProvider.notifier).apply(HomeStyle(preset: p)));
      }
      await t.pumpWidget(
        root(
          Scaffold(
            bottomNavigationBar: StyledNavBar(
              items: const [(Icons.home_rounded, 'Trang chủ', 0), (Icons.receipt_long_rounded, 'Giao dịch', 2)],
              selected: 0,
              onSelect: (_) {},
            ),
          ),
        ),
      );
      await frames(t);
      final tk = AppStyleTokens.of(t.element(find.byType(StyledNavBar)))!;
      final box = t.widgetList<DecoratedBox>(find.descendant(of: find.byType(StyledNavBar), matching: find.byType(DecoratedBox)));
      expect(box.any((d) => d.decoration is BoxDecoration && (d.decoration as BoxDecoration).color == tk.navBackground), isTrue, reason: p);
      expect(find.bySemanticsLabel(RegExp('Giao dịch, 2 mục mới')), findsOneWidget);
      expect(t.takeException(), isNull, reason: p);
    }
  });

  testWidgets('AP26 Midnight áp dụng: toàn app tối, thanh trạng thái chữ sáng', (t) async {
    phone(t);
    await t.runAsync(() => repo.save('guest', const HomeStyle(preset: HomeStyle.midnight)));
    await t.pumpWidget(root(Scaffold(appBar: AppBar(title: const Text('Lịch')))));
    await frames(t);
    final th = Theme.of(t.element(find.text('Lịch')));
    expect(th.brightness, Brightness.dark);
    expect(th.appBarTheme.systemOverlayStyle?.statusBarIconBrightness, Brightness.light);
  });

  // ------------------------------------------------------------------ AP40–AP55 màn cài đặt
  testWidgets('AP40 màn Giao diện & phong cách: Áp dụng → theme gốc đổi ngay; khôi phục chỉ đụng phong cách', (t) async {
    phone(t, const Size(390, 2400));
    await t.pumpWidget(
      root(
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
    await t.ensureVisible(find.text('Nature'));
    await t.pump();
    await t.tap(find.text('Nature'));
    await frames(t, 10);
    expect(repo.load('guest').isClassic, isTrue, reason: 'nháp chưa ghi');
    expect(find.text('Toàn ứng dụng'), findsOneWidget);
    await t.tap(find.text('Chỉ trang chủ'));
    await frames(t, 10);
    await t.runAsync(() async {
      await t.tap(find.text('Áp dụng'));
      final c = ProviderScope.containerOf(t.element(find.byType(AppStyleSettingsPage)));
      for (var i = 0; i < 80 && c.read(homeStyleProvider).isClassic; i++) {
        await Future<void>.delayed(const Duration(milliseconds: 25));
      }
    });
    await frames(t, 30);
    expect(repo.load('guest').preset, HomeStyle.nature);
    expect(repo.load('guest').scope, HomeStyle.scopeHome);
    // Theme gốc đã theo phong cách mới
    final ctx = t.element(find.byType(Navigator).first);
    expect(Theme.of(ctx).extension<AppStyleTokens>()!.style.preset, HomeStyle.nature);
    expect(find.byType(AppStyleSettingsPage), findsNothing, reason: 'áp dụng xong đóng trang');
    // Mở lại; khôi phục chỉ đặt lại phong cách, không đụng Sáng/Tối & màu chủ đạo
    await t.tap(find.text('mở'));
    await frames(t, 40);
    expect(t.widget<AppStylePreview>(find.byType(AppStylePreview)).style.preset, HomeStyle.nature);
    await t.ensureVisible(find.text('Khôi phục phong cách mặc định'));
    await t.tap(find.text('Khôi phục phong cách mặc định'));
    await frames(t, 10);
    expect(store.all(E.appSettings).first['theme'], 'light');
    expect(store.all(E.appSettings).first['primaryColor'], '#3E63DD');
    await t.pumpWidget(const SizedBox());
  });

  testWidgets('AP41 Midnight trong màn cài đặt: có ghi chú, xem trước tối nhưng theme gốc chưa đổi khi chưa áp dụng', (t) async {
    phone(t, const Size(390, 2400));
    await t.pumpWidget(root(const AppStyleSettingsPage()));
    await frames(t);
    await t.ensureVisible(find.text('Midnight'));
    await t.pump();
    await t.tap(find.text('Midnight'));
    await frames(t, 10);
    expect(find.textContaining('Midnight luôn dùng nền tối'), findsOneWidget);
    expect(Theme.of(t.element(find.byType(AppBar))).brightness, Brightness.light, reason: 'nháp không đổi theme gốc');
    final preview = find.byType(AppStylePreview);
    expect(preview, findsOneWidget);
    final inner = find.descendant(of: preview, matching: find.byType(StyledNavBar));
    expect(Theme.of(t.element(inner)).brightness, Brightness.dark);
    await t.pumpWidget(const SizedBox());
  });

  testWidgets('AP42 màn cài đặt: chữ lớn / màn hẹp, mọi preset không tràn', (t) async {
    t.view.physicalSize = const Size(320, 900) * 2;
    t.view.devicePixelRatio = 2;
    addTearDown(t.view.reset);
    await t.pumpWidget(
      MediaQuery(
        data: const MediaQueryData(textScaler: TextScaler.linear(1.3)),
        child: root(const AppStyleSettingsPage()),
      ),
    );
    await frames(t);
    for (final name in ['Minimal', 'Aurora', 'Nature', 'Midnight', 'Sunset', 'Classic']) {
      await t.ensureVisible(find.text(name));
      await t.pump();
      await t.tap(find.text(name));
      await frames(t, 10);
      expect(t.takeException(), isNull, reason: name);
    }
    await t.pumpWidget(const SizedBox());
  });

  testWidgets('AP27 đổi phong cách (vd. đăng nhập tài khoản có nền toàn app): trang đang mở giữ nguyên State, không bị dựng lại', (t) async {
    phone(t);
    await t.pumpWidget(root(const _Probe()));
    await frames(t);
    final before = t.state<_ProbeState>(find.byType(_Probe));
    before.value = 'đang đăng nhập';
    final c = ProviderScope.containerOf(t.element(find.byType(_Probe)));
    for (final s in [const HomeStyle(preset: HomeStyle.aurora), HomeStyle.defaults, const HomeStyle(preset: HomeStyle.midnight)]) {
      await t.runAsync(() => c.read(homeStyleProvider.notifier).apply(s));
      await frames(t);
      expect(find.byType(StyleBackdrop), s.decoratesApp ? findsOneWidget : findsNothing);
      expect(identical(t.state<_ProbeState>(find.byType(_Probe)), before), isTrue, reason: 'State cũ còn sống → thao tác đang chờ (đăng nhập) vẫn chạy tiếp');
      expect(before.mounted, isTrue);
      expect(before.value, 'đang đăng nhập');
    }
  });
}

class _Probe extends StatefulWidget {
  const _Probe();
  @override
  State<_Probe> createState() => _ProbeState();
}

class _ProbeState extends State<_Probe> {
  String value = '';
  @override
  Widget build(BuildContext context) => Scaffold(body: Text(value));
}
