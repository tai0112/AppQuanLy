// Bàn phím mở (vd tìm trong Menu): thanh điều hướng thu về 0 → trang co vừa khít bàn phím, không có khối trống che kết quả.
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hive_ce/hive.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'package:lht_money/core/theme.dart';
import 'package:lht_money/data/local_store.dart';
import 'package:lht_money/features/nav_bar.dart';
import 'package:lht_money/features/shell.dart';
import 'package:lht_money/providers.dart';

void main() {
  late Directory dir;
  late LocalStore store;

  setUpAll(() => initializeDateFormatting('vi'));
  setUp(() async {
    dir = await Directory.systemTemp.createTemp('lht_menu_kb');
    Hive.init(dir.path);
    store = LocalStore();
    await store.initForTest(filesDir: '${dir.path}/files');
    services = Services.forTest(store);
    store.put(E.appSettings, {'baseCurrencyCode': 'VND', 'financeMonthStartDay': 1});
    store.put(E.currencies, {'code': 'VND', 'name': 'VND', 'symbol': '₫', 'decimals': 0, 'symbolPosition': 1, 'isBase': true});
  });
  tearDown(() async {
    await Hive.close();
    await dir.delete(recursive: true);
  });

  Future<void> frames(WidgetTester t, [int n = 30]) async {
    for (var i = 0; i < n; i++) {
      await t.pump(const Duration(milliseconds: 16));
    }
  }

  testWidgets('Menu: mở bàn phím tìm kiếm → không chừa khoảng trống bằng thanh điều hướng', (t) async {
    t.view.physicalSize = const Size(390, 844) * 3;
    t.view.devicePixelRatio = 3;
    addTearDown(t.view.reset);
    await t.pumpWidget(
      ProviderScope(
        child: MaterialApp(
          theme: buildTheme(Brightness.dark, AppColors.seeds.first),
          locale: const Locale('vi'),
          supportedLocales: const [Locale('vi')],
          localizationsDelegates: const [GlobalMaterialLocalizations.delegate, GlobalWidgetsLocalizations.delegate, GlobalCupertinoLocalizations.delegate],
          home: const AppShell(),
        ),
      ),
    );
    await frames(t);
    await t.tap(find.descendant(of: find.byType(StyledNavBar), matching: find.text('Menu')));
    await frames(t);
    final menuBody = find.byType(MenuPage);
    final full = t.getRect(menuBody);

    // Bàn phím cao 300dp
    t.view.viewInsets = const FakeViewPadding(bottom: 300 * 3);
    addTearDown(t.view.resetViewInsets);
    await frames(t);
    expect(find.byType(StyledNavBar), findsNothing);
    // Trang Menu kéo dài tới sát mép bàn phím (đáy màn − 300), không hở thêm một khoảng bằng thanh điều hướng
    final scaffold = find.descendant(of: menuBody, matching: find.byType(ListView)).first;
    expect(t.getRect(scaffold).bottom, closeTo(844 - 300, 1));
    expect(t.takeException(), isNull);

    // Đóng bàn phím → thanh điều hướng trở lại như cũ
    t.view.resetViewInsets();
    await frames(t);
    expect(find.byType(StyledNavBar), findsOneWidget);
    expect(t.getRect(menuBody), full);
  });
}
