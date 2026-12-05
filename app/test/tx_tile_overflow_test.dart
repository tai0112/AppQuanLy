// Dòng giao dịch không được tràn ở màn hẹp + chữ lớn, cả theme sáng lẫn tối (thẻ tối có viền 1px làm hẹp thêm),
// kể cả khi số tiền rất lớn: số tiền tự thu nhỏ, cột tên / ghi chú luôn còn chỗ.
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hive_ce/hive.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'package:lht_money/core/theme.dart';
import 'package:lht_money/core/ui.dart';
import 'package:lht_money/data/local_store.dart';
import 'package:lht_money/data/logic.dart';
import 'package:lht_money/features/transactions.dart';
import 'package:lht_money/providers.dart';

void main() {
  late LocalStore store;
  late Directory dir;
  final txIds = <String>[];

  setUpAll(() => initializeDateFormatting('vi'));
  setUp(() async {
    dir = await Directory.systemTemp.createTemp('lht_tx_tile');
    Hive.init(dir.path);
    store = LocalStore();
    await store.initForTest(filesDir: '${dir.path}/f');
    services = Services.forTest(store);
    store.put(E.appSettings, {'baseCurrencyCode': 'VND', 'financeMonthStartDay': 1});
    store.put(E.currencies, {'code': 'VND', 'name': 'VND', 'symbol': '₫', 'decimals': 0, 'symbolPosition': 1, 'isBase': true});
    final acc = store.put(E.accounts, {'name': 'Tài khoản ngân hàng rất dài', 'type': 2, 'currencyCode': 'VND', 'openingBalance': 0})['id'];
    final cat = store.put(E.categories, {'name': 'Ăn uống ngoài hàng cuối tuần', 'type': 1, 'icon': 'restaurant', 'color': '#F76B15'})['id'];
    txIds.clear();
    for (final amount in [123000, 98765432100, 1234567890123]) {
      txIds.add(
        store.put(E.transactions, {
              'type': 1,
              'amount': amount,
              'currencyCode': 'VND',
              'accountId': acc,
              'categoryId': cat,
              'note': 'Ghi chú khá dài cho giao dịch này',
              'location': 'Quận 1, TP. Hồ Chí Minh',
              'occurredAt': DateTime.now().toUtc().toIso8601String(),
            })['id']
            as String,
      );
    }
  });
  tearDown(() async {
    await Hive.close();
    await dir.delete(recursive: true);
  });

  for (final mode in [ThemeMode.light, ThemeMode.dark]) {
    for (final (width, scale) in [(320.0, 1.0), (320.0, 1.3), (360.0, 2.0), (390.0, 1.3)]) {
      testWidgets('TxTile ${mode.name} ${width.toInt()}dp × $scale: không tràn', (t) async {
        t.view.physicalSize = Size(width, 900) * 2;
        t.view.devicePixelRatio = 2;
        addTearDown(t.view.reset);
        final f = Finance(store);
        await t.pumpWidget(
          ProviderScope(
            child: MaterialApp(
              theme: buildTheme(Brightness.light, AppColors.seeds.first),
              darkTheme: buildTheme(Brightness.dark, AppColors.seeds.first),
              themeMode: mode,
              locale: const Locale('vi'),
              supportedLocales: const [Locale('vi')],
              localizationsDelegates: const [GlobalMaterialLocalizations.delegate, GlobalWidgetsLocalizations.delegate, GlobalCupertinoLocalizations.delegate],
              builder: (c, child) => MediaQuery(
                data: MediaQuery.of(c).copyWith(textScaler: TextScaler.linear(scale)),
                child: child!,
              ),
              home: Scaffold(
                body: ListView(
                  padding: const EdgeInsets.all(16),
                  children: [
                    // Như khối "Gần đây" trên trang chủ: dòng nằm trong AppCard
                    AppCard(
                      padding: const EdgeInsets.symmetric(vertical: 6),
                      child: Column(children: [for (final id in txIds) TxTile(txn: f.transactions.firstWhere((x) => x.id == id), showDate: true)]),
                    ),
                  ],
                ),
              ),
            ),
          ),
        );
        for (var i = 0; i < 60; i++) {
          await t.pump(const Duration(milliseconds: 16));
        }
        expect(t.takeException(), isNull);
        // Tên danh mục vẫn được dựng (không bị đẩy về 0 chiều rộng)
        for (final e in find.text('Ăn uống ngoài hàng cuối tuần').evaluate()) {
          expect((e.renderObject! as RenderBox).size.width, greaterThan(20));
        }
      });
    }
  }
}
