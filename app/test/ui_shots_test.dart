// Công cụ chụp giao diện TRƯỚC / SAU (UI 2.0) — chỉ chạy khi đặt biến môi trường LHT_SHOTS=<thư mục ra>:
//   LHT_SHOTS=/tmp/shots/after flutter test test/ui_shots_test.dart
// Dùng FONT THẬT (BeVietnamPro + MaterialIcons), dữ liệu mẫu cố định, 3 biến thể: 360dp sáng, 360dp tối, 320dp chữ 1.3.
// Chỉ dùng route công khai và hàm mở form công khai → chạy được trên cả commit gốc (ảnh "trước") lẫn branch mới (ảnh "sau").
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:hive_ce/hive.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'package:lht_money/app.dart' show router;
import 'package:lht_money/core/theme.dart';
import 'package:lht_money/data/holidays.dart';
import 'package:lht_money/data/local_store.dart';
import 'package:lht_money/features/categories.dart';
import 'package:lht_money/features/jar_move_sheet.dart';
import 'package:lht_money/features/jars.dart';
import 'package:lht_money/features/meters.dart';
import 'package:lht_money/features/net_worth_items.dart';
import 'package:lht_money/features/recurring.dart';
import 'package:lht_money/providers.dart';

final _out = Platform.environment['LHT_SHOTS'];

Future<void> _loadFonts() async {
  final app = FontLoader('BeVietnamPro');
  for (final w in ['Regular', 'Medium', 'SemiBold', 'Bold', 'ExtraBold']) {
    app.addFont(Future.value(ByteData.sublistView(File('assets/fonts/BeVietnamPro-$w.ttf').readAsBytesSync())));
  }
  await app.load();
  final mi = FontLoader('MaterialIcons')
    ..addFont(Future.value(ByteData.sublistView(File('/home/pc/flutter/bin/cache/artifacts/material_fonts/MaterialIcons-Regular.otf').readAsBytesSync())));
  await mi.load();
  // Văn bản không đặt font (tiêu đề AppBar, nút) rơi về Roboto mặc định
  final roboto = FontLoader('Roboto');
  for (final f in ['Regular', 'Medium', 'Bold', 'Black']) {
    roboto.addFont(Future.value(ByteData.sublistView(File('/home/pc/flutter/bin/cache/artifacts/material_fonts/Roboto-$f.ttf').readAsBytesSync())));
  }
  await roboto.load();
}

void _seed(LocalStore store) {
  final now = DateTime.now();
  store.put(E.appSettings, {
    'id': 'settings-1',
    'baseCurrencyCode': 'VND',
    'financeMonthStartDay': 1,
    'firstDayOfWeek': 1,
    'theme': 'light',
    'primaryColor': '#3E63DD',
  });
  store.put(E.currencies, {'id': 'cur-vnd', 'code': 'VND', 'name': 'VND', 'symbol': '₫', 'decimals': 0, 'symbolPosition': 1, 'isBase': true});
  store.put(E.currencies, {'id': 'cur-usd', 'code': 'USD', 'name': 'Đô la Mỹ', 'symbol': r'$', 'decimals': 2, 'symbolPosition': 0, 'isBase': false});
  store.put(E.accounts, {
    'id': 'acc-1',
    'name': 'Ví tiền mặt',
    'type': 1,
    'icon': 'payments',
    'color': '#30A46C',
    'currencyCode': 'VND',
    'openingBalance': 5000000,
    'includeInTotal': true,
    'sortOrder': 0,
  });
  store.put(E.accounts, {
    'id': 'acc-2',
    'name': 'BIDV',
    'type': 2,
    'icon': 'account_balance',
    'color': '#0090FF',
    'currencyCode': 'VND',
    'openingBalance': 0,
    'sortOrder': 1,
  });
  store.put(E.categories, {'id': 'cat-1', 'name': 'Ăn uống', 'type': 1, 'icon': 'restaurant', 'color': '#F76B15', 'sortOrder': 0});
  store.put(E.categories, {'id': 'cat-2', 'name': 'Lương', 'type': 2, 'icon': 'payments', 'color': '#30A46C', 'sortOrder': 1});
  for (var i = 0; i < 6; i++) {
    store.put(E.transactions, {
      'type': i == 0 ? 2 : 1,
      'amount': i == 0 ? 15000000 : 45000 + i * 12000,
      'currencyCode': 'VND',
      'accountId': 'acc-1',
      'categoryId': i == 0 ? 'cat-2' : 'cat-1',
      'note': i == 0 ? 'Lương tháng' : 'Bữa trưa',
      'occurredAt': DateTime(now.year, now.month, (now.day - i).clamp(1, 28), 12).toUtc().toIso8601String(),
    });
  }
  store.put(E.savingsJars, {'id': 'jar-1', 'name': 'Du lịch Đà Lạt', 'targetAmount': 12000000, 'currencyCode': 'VND', 'color': '#0090FF', 'icon': 'flight'});
  // Ngày nghỉ riêng trong tháng → thấy dấu ngày lễ trên lịch giao dịch
  HolidayPrefs(
    custom: [HolidayRule(id: 'c.shot', name: 'Nghỉ riêng', month: now.month, day: now.day == 10 ? 11 : 10, year: now.year)],
  ).save(store);
}

/// Theme của app. Từ UI 2.0 tiêu đề AppBar / chữ nút đã đặt BeVietnamPro; kiểu chữ nào còn thiếu font (trên máy thật rơi về
/// font hệ thống) thì trong test rơi về font ô vuông → chỉ trong công cụ chụp, gán Roboto cho các kiểu chữ đó.
ThemeData _theme(Brightness b) {
  final t = buildTheme(b, AppColors.seeds.first);
  TextStyle? rb(TextStyle? s) => s?.fontFamily == null ? s?.copyWith(fontFamily: 'Roboto') : s;
  final btn = t.filledButtonTheme.style;
  return t.copyWith(
    appBarTheme: t.appBarTheme.copyWith(titleTextStyle: rb(t.appBarTheme.titleTextStyle)),
    filledButtonTheme: FilledButtonThemeData(
      style: btn?.copyWith(textStyle: WidgetStatePropertyAll(rb(btn.textStyle?.resolve({})) ?? const TextStyle(fontFamily: 'Roboto'))),
    ),
  );
}

/// Lỗi bố cục (tràn…) của từng ảnh → ghi ra _issues.txt để đối chiếu trước / sau.
final _issues = <String>[];
void _note(String name, Object? ex) {
  if (ex != null) _issues.add('$name: ${'$ex'.split('\n').first}');
}

void main() {
  if (_out == null) {
    test('ui shots (đặt LHT_SHOTS để chạy)', () {}, skip: 'chỉ chạy khi đặt LHT_SHOTS');
    return;
  }
  late LocalStore store;
  late ProviderContainer container; // một container cho cả file: huỷ ProviderScope sẽ huỷ LocalStore / Session dùng chung

  setUpAll(() async {
    await initializeDateFormatting('vi');
    await _loadFonts();
    final dir = await Directory.systemTemp.createTemp('lht_shots');
    Hive.init(dir.path);
    store = LocalStore();
    await store.initForTest(filesDir: '${dir.path}/files');
    services = Services.forTest(store);
    container = ProviderContainer();
    _seed(store);
    Directory(_out!).createSync(recursive: true);
  });
  tearDownAll(() => File('$_out/_issues.txt').writeAsStringSync(_issues.isEmpty ? 'Không có lỗi bố cục\n' : '${_issues.join('\n')}\n'));

  final pages = <(String, String)>[
    ('settings', '/settings'),
    ('settings-g-tx', '/settings/g/tx'),
    ('settings-g-look', '/settings/g/look'),
    ('settings-g-calendar', '/settings/g/calendar'),
    ('settings-holidays', '/settings/holidays'),
    ('settings-time', '/settings/time'),
    ('transactions-calendar', '/transactions'),
    ('tx-edit-protected', '/tx/edit'),
    ('account-edit', '/accounts/edit'),
    ('debt-edit', '/debts/edit'),
    ('reminder-edit', '/reminders/edit'),
    ('schedule-edit', '/schedule/edit'),
  ];

  final sheets = <(String, void Function(BuildContext, WidgetRef))>[
    ('sheet-jar-edit', (c, r) => editJar(c, r, null)),
    ('sheet-jar-deposit', (c, r) => showJarMoveSheet(c, jarId: 'jar-1', deposit: true)),
    ('sheet-networth-item', (c, r) => showNetWorthItemForm(c, r)),
    ('sheet-recurring', (c, r) => editRecurringRule(c, r, null)),
    ('sheet-meter', (c, r) => editMeter(c, r, null)),
    ('sheet-category', (c, r) => editCategory(c, r, type: 1)),
  ];

  const variants = [('360-light', 360.0, 1.0, Brightness.light), ('360-dark', 360.0, 1.0, Brightness.dark), ('320-x1.3', 320.0, 1.3, Brightness.light)];

  Future<void> shot(WidgetTester t, GlobalKey key, String name) async {
    await t.runAsync(() async {
      final b = key.currentContext!.findRenderObject()! as RenderRepaintBoundary;
      final img = await b.toImage(pixelRatio: 2);
      final data = await img.toByteData(format: ui.ImageByteFormat.png);
      File('$_out/$name.png').writeAsBytesSync(data!.buffer.asUint8List());
    });
  }

  Widget shell(GlobalKey key, Brightness b, double scale, {RouterConfig<Object>? config, Widget? home}) => UncontrolledProviderScope(
    container: container,
    child: RepaintBoundary(
      key: key,
      child: config != null
          ? MaterialApp.router(
              debugShowCheckedModeBanner: false,
              theme: _theme(Brightness.light),
              darkTheme: _theme(Brightness.dark),
              themeMode: b == Brightness.dark ? ThemeMode.dark : ThemeMode.light,
              locale: const Locale('vi'),
              supportedLocales: const [Locale('vi')],
              localizationsDelegates: const [GlobalMaterialLocalizations.delegate, GlobalWidgetsLocalizations.delegate, GlobalCupertinoLocalizations.delegate],
              builder: (c, child) => MediaQuery(
                data: MediaQuery.of(c).copyWith(textScaler: TextScaler.linear(scale)),
                child: child!,
              ),
              routerConfig: config,
            )
          : MaterialApp(
              debugShowCheckedModeBanner: false,
              theme: _theme(Brightness.light),
              darkTheme: _theme(Brightness.dark),
              themeMode: b == Brightness.dark ? ThemeMode.dark : ThemeMode.light,
              locale: const Locale('vi'),
              supportedLocales: const [Locale('vi')],
              localizationsDelegates: const [GlobalMaterialLocalizations.delegate, GlobalWidgetsLocalizations.delegate, GlobalCupertinoLocalizations.delegate],
              builder: (c, child) => MediaQuery(
                data: MediaQuery.of(c).copyWith(textScaler: TextScaler.linear(scale)),
                child: child!,
              ),
              home: home,
            ),
    ),
  );

  Future<void> settle(WidgetTester t) async {
    for (var i = 0; i < 80; i++) {
      await t.pump(const Duration(milliseconds: 16));
    }
  }

  for (final (vName, w, scale, b) in variants) {
    for (final (name, loc) in pages) {
      testWidgets('shot $name $vName', (t) async {
        t.view.physicalSize = Size(w * 2, 800 * 2);
        t.view.devicePixelRatio = 2;
        addTearDown(t.view.reset);
        final key = GlobalKey();
        final r = GoRouter(routes: router.configuration.routes, initialLocation: loc);
        await t.pumpWidget(shell(key, b, scale, config: r));
        await settle(t);
        _note('$name.$vName', t.takeException());
        await shot(t, key, '$name.$vName');
        await t.pumpWidget(const SizedBox());
        await t.pump(const Duration(seconds: 2));
        r.dispose();
      });
    }
    for (final (name, open) in sheets) {
      testWidgets('shot $name $vName', (t) async {
        t.view.physicalSize = Size(w * 2, 800 * 2);
        t.view.devicePixelRatio = 2;
        addTearDown(t.view.reset);
        final key = GlobalKey();
        await t.pumpWidget(
          shell(
            key,
            b,
            scale,
            home: Consumer(
              builder: (c, ref, _) => Scaffold(
                body: Center(
                  child: FilledButton(onPressed: () => open(c, ref), child: const Text('Mở form')),
                ),
              ),
            ),
          ),
        );
        await settle(t);
        await t.tap(find.text('Mở form'));
        await settle(t);
        _note('$name.$vName', t.takeException());
        await shot(t, key, '$name.$vName');
        await t.pumpWidget(const SizedBox());
        await t.pump(const Duration(seconds: 2));
      });
    }
  }
}
