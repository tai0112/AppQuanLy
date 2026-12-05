// Đăng nhập / đăng xuất: khung chính luôn quay về tab Tổng quan và bỏ các tab đã dựng của phiên trước.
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
    dir = await Directory.systemTemp.createTemp('lht_auth_nav');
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

  testWidgets('đang ở tab khác → đăng nhập / đăng xuất đều về tab Tổng quan', (t) async {
    t.view.physicalSize = const Size(390, 844) * 3;
    t.view.devicePixelRatio = 3;
    addTearDown(t.view.reset);
    await t.pumpWidget(
      ProviderScope(
        child: MaterialApp(
          theme: buildTheme(Brightness.light, AppColors.seeds.first),
          locale: const Locale('vi'),
          supportedLocales: const [Locale('vi')],
          localizationsDelegates: const [GlobalMaterialLocalizations.delegate, GlobalWidgetsLocalizations.delegate, GlobalCupertinoLocalizations.delegate],
          home: const AppShell(),
        ),
      ),
    );
    await frames(t);
    StyledNavBar bar() => t.widget<StyledNavBar>(find.byType(StyledNavBar));
    int homeIndex() => bar().items.indexWhere((i) => i.$2 == 'Tổng quan');
    expect(bar().selected, homeIndex());
    Future<void> goMenu() async {
      await t.tap(find.descendant(of: find.byType(StyledNavBar), matching: find.text('Menu')));
      await frames(t);
      expect(bar().selected, bar().items.length - 1);
    }

    await goMenu();
    // Đăng nhập thành công
    await t.runAsync(() async {
      services.api.saveTokens({'accessToken': 'a', 'refreshToken': 'r', 'user': {'id': 'u1', 'displayName': 'A'}});
      services.session.updateUser({'id': 'u1', 'displayName': 'A'});
      await Future<void>.delayed(const Duration(milliseconds: 50));
    });
    await frames(t);
    expect(bar().selected, homeIndex(), reason: 'đăng nhập → Tổng quan');
    await goMenu();
    // Đăng xuất
    await t.runAsync(() async {
      services.api.clearTokens();
      services.session.notifyListeners();
      await Future<void>.delayed(const Duration(milliseconds: 50));
    });
    await frames(t);
    expect(bar().selected, homeIndex(), reason: 'đăng xuất → Tổng quan');
    expect(t.takeException(), isNull);
  });
}
