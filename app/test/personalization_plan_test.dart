// Advanced Personalization (PC01–PC14, GB01–GB06): khối thị trường trang chủ, bố cục giữ mã lạ, banner toàn app,
// bộ chọn màu nâng cao, pastel & tương phản.
import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hive_ce/hive.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'package:lht_money/core/theme.dart';
import 'package:lht_money/core/ui.dart';
import 'package:lht_money/data/banner_style.dart';
import 'package:lht_money/data/home_style.dart' show contrastRatio;
import 'package:lht_money/data/local_store.dart';
import 'package:lht_money/data/market.dart';
import 'package:lht_money/features/banner_settings.dart';
import 'package:lht_money/features/color_picker.dart';
import 'package:lht_money/features/home.dart';
import 'package:lht_money/features/market.dart';
import 'package:lht_money/features/registry.dart';
import 'package:lht_money/providers.dart';

Map<String, dynamic> _inst(String kind, String code, String name) => {
  'id': '$kind:src:$code',
  'kind': kind,
  'code': code,
  'name': name,
  'source': 'src',
  'sourceName': 'Nguồn',
  'currency': 'VND',
  'unit': '1 $code',
  'sides': ['sell'],
  'active': true,
};

Map<String, dynamic> _group(String kind, List<Map<String, dynamic>> inst, {bool available = true}) => {
  'kind': kind,
  'enabled': available,
  'available': available,
  'preferredSide': 'sell',
  'instruments': inst,
};

/// Máy chủ bật fx + vàng (+ xăng tuỳ chọn).
Map<String, dynamic> marketCfg({bool fuel = false, bool gold = true}) => {
  'version': 'v1',
  'enabled': true,
  'baseCode': 'VND',
  'groups': [
    _group('fx', [_inst('fx', 'JPY', 'Yên Nhật')]),
    _group('gold', [_inst('gold', 'SJC', 'Vàng miếng SJC')], available: gold),
    _group('fuel', [_inst('fuel', 'RON95', 'Xăng RON 95')], available: fuel),
  ],
  'sources': [],
  'home': [
    {'kind': 'fx', 'enabled': true, 'limit': 3},
    {'kind': 'gold', 'enabled': gold, 'limit': 3},
    {'kind': 'fuel', 'enabled': fuel, 'limit': 3},
  ],
};

void main() {
  late Directory dir;
  late LocalStore store;

  // Kho mở MỘT lần cho cả file: ghi Hive trong testWidgets (fakeAsync) không hoàn tất → đóng Hive giữa các ca sẽ treo.
  setUpAll(() async {
    await initializeDateFormatting('vi');
    dir = await Directory.systemTemp.createTemp('lht_pc');
    Hive.init(dir.path);
  });
  // Mỗi ca một LocalStore mới trên cùng các box → đặt lại cài đặt + bộ nhớ màu để các ca độc lập.
  setUp(() async {
    store = LocalStore();
    await store.initForTest(filesDir: '${dir.path}/files');
    services = Services.forTest(store);
    final s = store.all(E.appSettings).firstOrNull;
    store.put(E.appSettings, {if (s != null) 'id': s['id'], 'baseCurrencyCode': 'VND', 'financeMonthStartDay': 1, 'menuLayoutJson': null});
    if (store.all(E.currencies).isEmpty) {
      store.put(E.currencies, {'code': 'VND', 'name': 'VND', 'symbol': '₫', 'decimals': 0, 'symbolPosition': 1, 'isBase': true});
    }
    for (final o in ['guest', 'u1', 'u2']) {
      store.setMeta('color.recent.$o', null);
      store.setMeta('color.fav.$o', null);
    }
  });

  Map<String, dynamic> menuData() => jsonDecode(store.all(E.appSettings).first['menuLayoutJson'] as String) as Map<String, dynamic>;
  void putMenu(Map<String, dynamic> m) => store.put(E.appSettings, {...store.all(E.appSettings).first, 'menuLayoutJson': jsonEncode(m)});

  // ───────────── Tiện ích màu ─────────────
  group('Màu', () {
    test('PC-T01..05 parseHex: #RGB, RGB, #RRGGBB, khoảng trắng, chữ thường; sai → null', () {
      expect(parseHex('#F5C2D7'), const Color(0xFFF5C2D7));
      expect(parseHex('f5c2d7'), const Color(0xFFF5C2D7));
      expect(parseHex('  #abc '), const Color(0xFFAABBCC));
      expect(parseHex('ABC'), const Color(0xFFAABBCC));
      for (final bad in ['', '#', '#12', '#12345', '#1234567', 'GGHHII', 'rgb(1,2,3)', null]) {
        expect(parseHex(bad), isNull, reason: '$bad');
      }
      expect(normalizeHex('#fadadd'), '#FADADD');
    });

    test('PC-T06/07 RGB ↔ HEX ↔ HSV khứ hồi không lệch', () {
      for (final c in [...AppColors.palette, const Color(0xFF000000), const Color(0xFFFFFFFF), const Color(0xFF50283D)]) {
        final (r, g, b) = rgbOf(c);
        expect(colorFromRgb(r, g, b).toARGB32(), c.toARGB32());
        expect(parseHex(colorHex(c))!.toARGB32(), c.toARGB32());
        expect(colorHex(HSVColor.fromColor(c).toColor()), colorHex(c));
      }
      expect(colorFromRgb(300, -5, 128), const Color(0xFFFF0080)); // chặn biên
    });

    test('PC-T08 bảng màu có hồng pastel #F5C2D7, không trùng', () {
      expect(AppColors.palette.map(colorHex), contains('#F5C2D7'));
      expect(AppColors.palette.map(colorHex).toSet().length, AppColors.palette.length);
    });

    test('PC-T09..12 pastel: chọn chữ tối theo WCAG, KHÔNG làm đậm nền; gợi ý #50283D / #704055', () {
      const start = Color(0xFFFADADD), end = Color(0xFFF5B5D2);
      final p = pickForeground([start, Color.lerp(start, end, .5)!, end]);
      expect(p.dark, isTrue);
      expect(p.scrim, isFalse);
      expect(p.ratio, greaterThanOrEqualTo(4.5));
      // Chữ tối cùng tông, gần với gợi ý trong plan
      final dark = HSLColor.fromColor(p.fg), want = HSLColor.fromColor(const Color(0xFF50283D));
      expect((dark.hue - want.hue).abs(), lessThan(12));
      expect(contrastRatio(const Color(0xFF50283D), end), greaterThanOrEqualTo(4.5));
      expect(contrastRatio(const Color(0xFF704055), start), greaterThanOrEqualTo(4.5));
      // Màu đậm → chữ trắng
      expect(pickForeground([const Color(0xFF3E63DD)]).dark, isFalse);
    });

    test('PC-T13 không chữ nào đạt → báo cần lớp phủ (gradient đen → trắng)', () {
      final p = pickForeground([const Color(0xFF000000), const Color(0xFFFFFFFF)]);
      expect(p.scrim, isTrue);
    });

    test('PC-T14 góc gradient: 135° = trái-trên → phải-dưới, 90° = trái → phải', () {
      final (b1, e1) = angleAlignments(135);
      expect(b1.x, closeTo(-1, 1e-9));
      expect(b1.y, closeTo(-1, 1e-9));
      expect(e1.x, closeTo(1, 1e-9));
      expect(e1.y, closeTo(1, 1e-9));
      final (b2, e2) = angleAlignments(90);
      expect(b2.x, closeTo(-1, 1e-9));
      expect(b2.y, closeTo(0, 1e-9));
      expect(e2.x, closeTo(1, 1e-9));
    });
  });

  // ───────────── Banner toàn app ─────────────
  group('GlobalBannerStyle', () {
    test('GB-T01..04 JSON khứ hồi, giữ khoá lạ, giá trị sai → mặc định từng trường', () {
      final s = GlobalBannerStyle.fromJson({'v': 1, 'mode': 'gradient', 'startHex': '#fadadd', 'endHex': 'F5B5D2', 'angleDeg': 495, 'future': 7});
      expect(s.mode, 'gradient');
      expect(s.startHex, '#FADADD');
      expect(s.endHex, '#F5B5D2');
      expect(s.angleDeg, 135);
      expect(s.toJson()['future'], 7);
      expect(GlobalBannerStyle.fromJson(s.toJson()), s);
      // Thiếu màu cho chế độ → theme (không hỏng)
      expect(GlobalBannerStyle.fromJson({'mode': 'solid', 'solidHex': 'zz'}).mode, 'theme');
      expect(GlobalBannerStyle.fromJson({'mode': 'neon'}).mode, 'theme');
      expect(GlobalBannerStyle.fromJson('rác').mode, 'theme');
      expect(GlobalBannerStyle.fromJson({'mode': 'theme', 'contrastPolicy': 'x'}).contrastPolicy, 'auto');
    });

    test('GB-T05..08 chuyển heroColor cũ → gradient y hệt heroGradient cũ; null → theme; lặp lại bất biến', () {
      const hex = '#FFC53D';
      final m = GlobalBannerStyle.fromLegacyHero(hex);
      final base = whiteReadable(heroOf(hexColor(hex)));
      expect(m.mode, 'gradient');
      expect(m.startHex, colorHex(base));
      expect(m.endHex, colorHex(whiteReadable(accentOf(base, light: -0.08))));
      expect(m.angleDeg, 135);
      expect(GlobalBannerStyle.fromLegacyHero(null).mode, 'theme');
      expect(GlobalBannerStyle.fromLegacyHero('#12'), GlobalBannerStyle.defaults);
      // Idempotent: đọc nhiều lần / lưu rồi đọc lại → cùng kết quả
      putMenu({
        'home': {'heroColor': hex},
      });
      final a = GlobalBannerRepo.of(store);
      expect(GlobalBannerRepo.fromData(menuData()), a);
      GlobalBannerRepo.save(store, a);
      expect(GlobalBannerRepo.of(store), a);
      expect(GlobalBannerRepo.fromData(menuData()), a);
    });

    test('GB-T09/10 theme = y hệt thẻ số dư trước đây (chữ trắng AA)', () {
      const primary = Color(0xFF12A594);
      final t = GlobalBannerResolver.resolve(GlobalBannerStyle.defaults, primary);
      final base = whiteReadable(heroOf(primary));
      expect(t.gradient.colors, [base, whiteReadable(accentOf(base, light: -0.08))]);
      expect(t.foreground, const Color(0xFFFFFFFF));
      expect(t.darkText, isFalse);
      for (final seed in AppColors.palette) {
        final r = GlobalBannerResolver.resolve(GlobalBannerStyle.defaults, seed);
        for (final c in r.gradient.colors) {
          expect(contrastRatio(r.foreground, c), greaterThanOrEqualTo(4.5), reason: colorHex(seed));
        }
      }
    });

    test('GB-T11..14 solid / gradient giữ màu thô; chữ tự đổi; mọi màu bảng đạt ≥ 4.5 (có lớp phủ khi cần)', () {
      final pastel = GlobalBannerResolver.resolve(GlobalBannerStyle.pastelPink, const Color(0xFF12A594));
      expect(pastel.raw.map(colorHex), ['#FADADD', '#F5B5D2']);
      expect(pastel.gradient.colors.map(colorHex), ['#FADADD', '#F5B5D2'], reason: 'pastel không bị làm đậm');
      expect(pastel.darkText, isTrue);
      for (final c in [...AppColors.palette, const Color(0xFFFFFFFF), const Color(0xFF000000), const Color(0xFF808080)]) {
        final t = GlobalBannerResolver.resolve(GlobalBannerStyle(mode: 'solid', solidHex: colorHex(c)), c);
        expect(t.raw.first.toARGB32(), c.toARGB32());
        expect(contrastRatio(t.foreground, t.gradient.colors.first), greaterThanOrEqualTo(4.5), reason: colorHex(c));
      }
      final hard = GlobalBannerResolver.resolve(const GlobalBannerStyle(mode: 'gradient', startHex: '#000000', endHex: '#FFFFFF'), Colors.teal);
      expect(hard.scrim, isNotNull);
      expect(hard.raw.map(colorHex), ['#000000', '#FFFFFF'], reason: 'màu thô giữ nguyên dù có lớp phủ');
    });

    test('GB-T15 ép chữ sáng / tối theo chính sách', () {
      final light = GlobalBannerResolver.resolve(GlobalBannerStyle.pastelPink.copyWith(contrastPolicy: 'light'), Colors.teal);
      expect(light.darkText, isFalse);
      expect(light.scrim, isNotNull); // trắng trên pastel không đạt → phủ tối
      final dark = GlobalBannerResolver.resolve(const GlobalBannerStyle(mode: 'solid', solidHex: '#3E63DD', contrastPolicy: 'dark'), Colors.teal);
      expect(dark.darkText, isTrue);
    });

    test('GB-T16/17 lưu gộp một lần: giữ tabs / shortcuts / home / khoá lạ', () {
      putMenu({
        'tabs': ['home'],
        'shortcuts': ['jars'],
        'home': {
          'order': ['balance'],
          'heroColor': '#E5484D',
        },
        'zzz': 1,
      });
      GlobalBannerRepo.save(store, GlobalBannerStyle.pastelPink);
      final d = menuData();
      expect(d['tabs'], ['home']);
      expect(d['shortcuts'], ['jars']);
      expect(d['zzz'], 1);
      expect((d['home'] as Map)['heroColor'], '#E5484D');
      expect(GlobalBannerStyle.fromJson(d['banner']), GlobalBannerStyle.pastelPink);
      // Đặt lại chỉ đụng banner
      GlobalBannerRepo.save(store, GlobalBannerStyle.defaults);
      expect(menuData()['tabs'], ['home']);
      expect(GlobalBannerRepo.of(store).mode, 'theme', reason: 'đã có khoá banner → không suy lại từ heroColor');
    });
  });

  // ───────────── Bố cục trang chủ ─────────────
  group('HomeLayout', () {
    test('PC-T20 mỗi khối có mã / nhãn / nhóm; nhóm đủ 4', () {
      expect(HomeLayout.specs.map((s) => s.id).toSet().length, HomeLayout.specs.length);
      expect(HomeLayout.specs.map((s) => s.group).toSet(), HomeLayout.groups.toSet());
      expect(HomeLayout.byId['rates']!.marketKind, 'fx');
      expect(HomeLayout.byId['gold']!.marketKind, 'gold');
      expect(HomeLayout.byId['fuel']!.marketKind, 'fuel');
    });

    test('PC-T21/22 bản cũ: vàng / xăng chèn ngay sau Tỷ giá, hiện mặc định; Tỷ giá ẩn giữ nguyên', () {
      final l = HomeLayout.fromJson({
        'order': ['balance', 'rates', 'recent', 'quick'],
        'hidden': ['rates'],
      });
      final i = l.order.indexOf('rates');
      expect(l.order.sublist(i, i + 3), ['rates', 'gold', 'fuel']);
      expect(l.hidden, contains('rates'));
      expect(l.hidden.contains('gold'), isFalse);
      expect(l.hidden.contains('fuel'), isFalse);
    });

    test('PC-T23/24 giữ mã khối lạ đúng vị trí + ẩn lạ khi lưu lại', () {
      final l = HomeLayout.fromJson({
        'order': ['zeta', 'balance', 'crypto', 'stocks', 'rates', 'gold', 'fuel', 'recent'],
        'hidden': ['crypto', 'rates'],
      });
      expect(l.order.contains('crypto'), isFalse, reason: 'không dựng khối lạ');
      final out = l.toJson();
      final order = out['order'] as List;
      expect(order.take(4), ['zeta', 'balance', 'crypto', 'stocks']);
      expect(out['hidden'], containsAll(['crypto', 'rates']));
      // Đổi thứ tự khối biết vẫn giữ mã lạ đi theo neo
      final moved =
          l
                  .copyWith(
                    order: [...l.order]
                      ..remove('balance')
                      ..add('balance'),
                  )
                  .toJson()['order']
              as List;
      expect(moved.sublist(moved.length - 3), ['balance', 'crypto', 'stocks']);
    });

    test('PC-T25 lưu gộp giữ khoá lạ của home', () {
      putMenu({
        'home': {
          'order': ['balance'],
          'futureKey': 'x',
        },
        'tabs': ['home'],
        'shortcuts': [],
      });
      HomeLayout.of(store).copyWith(compact: false).save(store);
      final h = menuData()['home'] as Map;
      expect(h['futureKey'], 'x');
      expect(h['compact'], false);
    });

    test('PC-T26 đếm khối theo nhóm', () {
      final c = HomeLayout.defaults().groupCounts;
      expect(c['Thị trường'], (2, 3)); // rates ẩn mặc định, vàng / xăng hiện
      expect(c.values.fold<int>(0, (a, e) => a + e.$2), HomeLayout.specs.length);
    });
  });

  // ───────────── Màu gần đây / yêu thích ─────────────
  test('PC-T30..33 gần đây ≤ 12, yêu thích ≤ 24, theo chủ sở hữu, bỏ trùng', () {
    final a = ColorMemory(store, 'u1'), b = ColorMemory(store, 'u2');
    for (var i = 0; i < 15; i++) {
      a.pushRecent(colorHex(Color(0xFF000000 + i)));
    }
    a.pushRecent('#00000e');
    expect(a.recent.length, 12);
    expect(a.recent.first, '#00000E');
    expect(a.recent.where((e) => e == '#00000E').length, 1);
    expect(b.recent, isEmpty, reason: 'mỗi tài khoản một danh sách');
    for (var i = 0; i < 30; i++) {
      a.toggleFavorite(colorHex(Color(0xFF100000 + i)));
    }
    expect(a.favorites.length, 24);
    expect(a.toggleFavorite(a.favorites.first), isFalse);
    expect(a.favorites.length, 23);
    expect(ColorMemory(store, '').recent, isEmpty);
    a.pushRecent('không phải màu');
    expect(a.recent.length, 12);
  });

  // ───────────── Widget ─────────────
  Widget app(Widget home, {ProviderContainer? container}) {
    final child = MaterialApp(
      theme: buildTheme(Brightness.light, AppColors.seeds.first),
      locale: const Locale('vi'),
      supportedLocales: const [Locale('vi')],
      localizationsDelegates: const [GlobalMaterialLocalizations.delegate, GlobalWidgetsLocalizations.delegate, GlobalCupertinoLocalizations.delegate],
      home: home,
    );
    return container == null ? ProviderScope(child: child) : UncontrolledProviderScope(container: container, child: child);
  }

  Future<void> frames(WidgetTester t, [int n = 30]) async {
    for (var i = 0; i < n; i++) {
      await t.pump(const Duration(milliseconds: 16));
    }
  }

  void phone(WidgetTester t) {
    t.view.physicalSize = const Size(390 * 3, 1600 * 3);
    t.view.devicePixelRatio = 3;
    addTearDown(t.view.reset);
  }

  testWidgets('PC-T40..43 bộ chọn: nhập HEX đồng bộ RGB/HSV, HEX sai báo lỗi, Huỷ không trả màu, Áp dụng trả màu + lưu gần đây', (t) async {
    phone(t);
    Color? result = const Color(0x00000000);
    await t.pumpWidget(
      app(
        Builder(
          builder: (context) => Scaffold(
            body: Center(
              child: FilledButton(
                onPressed: () async => result = await showAdvancedColorPicker(context, initial: const Color(0xFF3E63DD)),
                child: const Text('mở'),
              ),
            ),
          ),
        ),
      ),
    );
    await t.tap(find.text('mở'));
    await frames(t);
    expect(find.byType(SvSquare), findsOneWidget);
    expect(find.byType(HueBar), findsOneWidget);
    await t.enterText(find.byKey(const ValueKey('hex')), '#F5C2D7');
    await frames(t, 5);
    final fields = t.widgetList<TextField>(find.byType(TextField)).map((f) => f.controller!.text).toList();
    expect(fields.sublist(1, 4), ['245', '194', '215']);
    expect(int.parse(fields[4]), closeTo(336, 1));
    await t.enterText(find.byKey(const ValueKey('hex')), '#12');
    await frames(t, 5);
    expect(find.textContaining('HEX gồm 3 hoặc 6'), findsOneWidget);
    // Huỷ
    await t.tap(find.text('Huỷ'));
    await frames(t);
    expect(result, isNull);
    expect(ColorMemory(store, '').recent, isEmpty);
    // Áp dụng
    await t.tap(find.text('mở'));
    await frames(t);
    await t.enterText(find.byKey(const ValueKey('hex')), 'f5c2d7');
    FocusManager.instance.primaryFocus?.unfocus();
    await frames(t, 40);
    await t.tap(find.text('Áp dụng'));
    await frames(t);
    expect(colorHex(result!), '#F5C2D7');
    expect(ColorMemory(store, '').recent, ['#F5C2D7']);
  });

  testWidgets('PC-T44 dán chỉ khi bấm: nội dung sai không đổi màu', (t) async {
    phone(t);
    String? clip = 'xin chào';
    t.binding.defaultBinaryMessenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
      if (call.method == 'Clipboard.getData') return {'text': clip};
      if (call.method == 'Clipboard.setData') clip = (call.arguments as Map)['text'] as String?;
      return null;
    });
    addTearDown(() => t.binding.defaultBinaryMessenger.setMockMethodCallHandler(SystemChannels.platform, null));
    await t.pumpWidget(app(const Scaffold(body: AdvancedColorPicker(initial: Color(0xFF3E63DD)))));
    await frames(t);
    await t.tap(find.byTooltip('Dán mã màu'));
    await frames(t);
    expect(t.widget<TextField>(find.byKey(const ValueKey('hex'))).controller!.text, '#3E63DD');
    clip = '#fadadd';
    await t.tap(find.byTooltip('Dán mã màu'));
    await frames(t);
    expect(t.widget<TextField>(find.byKey(const ValueKey('hex'))).controller!.text, '#FADADD');
    await t.tap(find.byTooltip('Sao chép mã màu'));
    await frames(t);
    expect(clip, '#FADADD');
    await frames(t, 200); // toast tự đóng
  });

  testWidgets('PC-T45 hàng chọn màu có nút tuỳ chỉnh; màu ngoài bảng hiện trong nút', (t) async {
    await t.pumpWidget(
      app(
        const Scaffold(
          body: ColorPickerRow(value: Color(0xFF123456), onChanged: _noop),
        ),
      ),
    );
    await frames(t);
    final btn = t.widget<CustomColorButton>(find.byType(CustomColorButton));
    expect(btn.selected, isTrue);
    await t.pumpWidget(
      app(
        const Scaffold(
          body: ColorPickerRow(value: Color(0xFFF5C2D7), onChanged: _noop),
        ),
      ),
    );
    await frames(t);
    expect(t.widget<CustomColorButton>(find.byType(CustomColorButton)).selected, isFalse);
  });

  testWidgets('GB-T20..24 màn banner: Huỷ không ghi; Lưu ghi một lần; Đặt lại chỉ đụng banner', (t) async {
    phone(t);
    putMenu({
      'tabs': ['home'],
      'shortcuts': [],
      'home': {'heroColor': '#E5484D'},
    });
    final before = store.all(E.appSettings).first['menuLayoutJson'];
    await t.pumpWidget(app(const GlobalBannerPage()));
    await frames(t);
    expect(find.byType(BannerPreview), findsOneWidget);
    // Bản cũ heroColor → đang ở chế độ chuyển sắc
    expect(t.widget<SegmentedButton<String>>(find.byType(SegmentedButton<String>)).selected, {'gradient'});
    await t.tap(find.text('Hồng pastel'));
    await frames(t);
    expect(store.all(E.appSettings).first['menuLayoutJson'], before, reason: 'xem trước không ghi');
    final preview = t.widget<BannerPreview>(find.byType(BannerPreview));
    expect(preview.tokens.darkText, isTrue);
    await t.tap(find.text('Lưu'));
    await frames(t);
    expect(GlobalBannerRepo.of(store), GlobalBannerStyle.pastelPink);
    expect(menuData()['tabs'], ['home']);
  });

  testWidgets('GB-T25 màn banner: bấm Huỷ khi có thay đổi → hỏi, chọn bỏ → không ghi', (t) async {
    phone(t);
    final nav = GlobalKey<NavigatorState>();
    await t.pumpWidget(
      ProviderScope(
        child: MaterialApp(
          navigatorKey: nav,
          theme: buildTheme(Brightness.light, AppColors.seeds.first),
          home: const Scaffold(body: Text('gốc')),
        ),
      ),
    );
    nav.currentState!.push(MaterialPageRoute<void>(builder: (_) => const GlobalBannerPage()));
    await frames(t);
    await t.tap(find.text('Một màu'));
    await frames(t);
    await t.tap(find.text('Huỷ'));
    await frames(t);
    expect(find.text('Bỏ thay đổi?'), findsOneWidget);
    await t.tap(find.text('Bỏ thay đổi'));
    await frames(t);
    expect(find.text('gốc'), findsOneWidget);
    expect(store.all(E.appSettings).first['menuLayoutJson'], isNull);
  });

  testWidgets('PC-T50..53 P0: tắt Tỷ giá → không còn tỷ giá thị trường; vàng / xăng bật tắt riêng; máy chủ tắt thắng', (t) async {
    phone(t);
    final container = ProviderContainer();
    addTearDown(container.dispose);
    container.read(marketProvider).config = MarketConfig(marketCfg());

    Future<void> show(HomeLayout l) async {
      await t.pumpWidget(
        app(
          Scaffold(body: HomePage(previewLayout: l)),
          container: container,
        ),
      );
      await frames(t);
    }

    final base = HomeLayout.defaults();
    // Tỷ giá ẩn (mặc định) → không tiêu đề "Tỷ giá thị trường"; vàng hiện
    await show(base);
    expect(find.text('Tỷ giá thị trường'), findsNothing);
    expect(find.text('Giá vàng'), findsOneWidget);
    expect(find.text('Giá xăng dầu'), findsNothing, reason: 'máy chủ tắt xăng → không hiện dù người dùng bật');
    // Bật Tỷ giá → hiện cả khối tỷ giá và tỷ giá thị trường
    await show(base.copyWith(hidden: {...base.hidden}..remove('rates')));
    expect(find.text('Tỷ giá thị trường'), findsOneWidget);
    // Tắt vàng → mất khối vàng, tỷ giá không đổi
    await show(base.copyWith(hidden: {...base.hidden, 'gold'}..remove('rates')));
    expect(find.text('Giá vàng'), findsNothing);
    expect(find.text('Tỷ giá thị trường'), findsOneWidget);
    // Máy chủ tắt toàn bộ → không có gì
    container.read(marketProvider).config = MarketConfig({...marketCfg(), 'enabled': false});
    await show(base.copyWith(hidden: {}));
    expect(find.text('Tỷ giá thị trường'), findsNothing);
    expect(find.text('Giá vàng'), findsNothing);
    expect(t.takeException(), isNull);
  });

  test('PC-T54 marketHomeAvailable', () {
    final c = MarketConfig(marketCfg());
    expect(marketHomeAvailable(c, 'fx'), isTrue);
    expect(marketHomeAvailable(c, 'gold'), isTrue);
    expect(marketHomeAvailable(c, 'fuel'), isFalse);
    expect(marketHomeAvailable(null, 'fx'), isFalse);
    expect(marketHomeAvailable(MarketConfig({...marketCfg(), 'enabled': false}), 'fx'), isFalse);
  });

  testWidgets('GB-T30 thẻ số dư trang chủ dùng token banner (pastel → chữ tối)', (t) async {
    phone(t);
    GlobalBannerRepo.save(store, GlobalBannerStyle.pastelPink);
    await t.pumpWidget(app(Scaffold(body: HomePage(previewLayout: HomeLayout.defaults()))));
    await frames(t);
    final card = t.widget<AppCard>(find.ancestor(of: find.text('Số dư tài khoản'), matching: find.byType(AppCard)).first);
    expect((card.gradient as LinearGradient).colors.map(colorHex), ['#FADADD', '#F5B5D2']);
    final label = t.widget<Text>(find.text('Số dư tài khoản'));
    expect(contrastRatio(label.style!.color!.withValues(alpha: 1), const Color(0xFFFADADD)), greaterThan(4.5));
  });
}

void _noop(Color _) {}
