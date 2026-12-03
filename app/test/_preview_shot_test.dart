import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hive_ce/hive.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'package:lht_money/core/theme.dart';
import 'package:lht_money/data/local_store.dart';
import 'package:lht_money/features/date_range_sheet.dart';
import 'package:lht_money/features/transactions.dart';
import 'package:lht_money/providers.dart';

Future<void> _loadFonts() async {
  final noto = FontLoader('NotoSans')
    ..addFont(Future.value(ByteData.sublistView(File('/usr/share/fonts/truetype/noto/NotoSans-Regular.ttf').readAsBytesSync())))
    ..addFont(Future.value(ByteData.sublistView(File('/usr/share/fonts/truetype/noto/NotoSans-Bold.ttf').readAsBytesSync())));
  await noto.load();

  const miPath = '/home/pc/flutter/bin/cache/artifacts/material_fonts/MaterialIcons-Regular.otf';
  if (File(miPath).existsSync()) {
    final mi = FontLoader('MaterialIcons')
      ..addFont(Future.value(ByteData.sublistView(File(miPath).readAsBytesSync())));
    await mi.load();
  }
}

Future<void> _savePng(GlobalKey key, String path) async {
  final boundary = key.currentContext!.findRenderObject() as RenderRepaintBoundary;
  final img = await boundary.toImage(pixelRatio: 2.0);
  final data = await img.toByteData(format: ui.ImageByteFormat.png);
  File(path).writeAsBytesSync(data!.buffer.asUint8List());
}

void main() {
  late LocalStore store;

  setUpAll(() async {
    await initializeDateFormatting('vi');
    await _loadFonts();
    final dir = await Directory.systemTemp.createTemp('lht_shot');
    Hive.init(dir.path);
    store = LocalStore();
    await store.initForTest(filesDir: '${dir.path}/files');
    services = Services.forTest(store);
    store.put(E.appSettings, {'baseCurrencyCode': 'VND', 'financeMonthStartDay': 1, 'firstDayOfWeek': 1});
    store.put(E.currencies, {'code': 'VND', 'name': 'VND', 'symbol': '₫', 'decimals': 0, 'symbolPosition': 1, 'isBase': true});
    store.put(E.accounts, {'name': 'BIDV', 'type': 2, 'currencyCode': 'VND', 'openingBalance': 0});
    store.put(E.categories, {'name': 'Ăn uống', 'type': 1, 'icon': 'restaurant', 'color': '#E5484D', 'sortOrder': 0});
    store.put(E.categories, {'name': 'Cà phê', 'type': 1, 'icon': 'local_cafe', 'color': '#8D6E63', 'sortOrder': 1});
  });

  testWidgets('capture UI screenshots', (t) async {
    t.view.physicalSize = const Size(412, 860);
    t.view.devicePixelRatio = 1.0;
    addTearDown(() {
      t.view.resetPhysicalSize();
      t.view.resetDevicePixelRatio();
    });

    final baseTheme = buildTheme(Brightness.light, AppColors.seeds.first);
    final theme = baseTheme.copyWith(textTheme: baseTheme.textTheme.apply(fontFamily: 'NotoSans'));

    final key1 = GlobalKey();
    await t.pumpWidget(
      ProviderScope(
        child: RepaintBoundary(
          key: key1,
          child: MaterialApp(
            debugShowCheckedModeBanner: false,
            theme: theme,
            locale: const Locale('vi'),
            supportedLocales: const [Locale('vi')],
            localizationsDelegates: const [GlobalMaterialLocalizations.delegate, GlobalWidgetsLocalizations.delegate, GlobalCupertinoLocalizations.delegate],
            home: const TransactionEditPage(),
          ),
        ),
      ),
    );
    await t.pumpAndSettle(const Duration(milliseconds: 500));
    await t.runAsync(() => _savePng(key1, '/home/pc/.gemini/antigravity/brain/f7fe595c-68d2-4ab6-b4db-1c5955a3429a/preview_note_input.png'));

    final key2 = GlobalKey();
    await t.pumpWidget(
      ProviderScope(
        child: RepaintBoundary(
          key: key2,
          child: MaterialApp(
            debugShowCheckedModeBanner: false,
            theme: theme,
            locale: const Locale('vi'),
            supportedLocales: const [Locale('vi')],
            localizationsDelegates: const [GlobalMaterialLocalizations.delegate, GlobalWidgetsLocalizations.delegate, GlobalCupertinoLocalizations.delegate],
            home: Consumer(
              builder: (ctx, ref, _) => Scaffold(
                body: Center(
                  child: FilledButton(
                    onPressed: () => showPeriodSheet(ctx, ref, initialMonth: DateTime(2026, 12, 15)),
                    child: const Text('Mở chọn tháng'),
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
    await t.pumpAndSettle();
    await t.tap(find.text('Mở chọn tháng'));
    await t.pumpAndSettle(const Duration(milliseconds: 400));
    await t.runAsync(() => _savePng(key2, '/home/pc/.gemini/antigravity/brain/f7fe595c-68d2-4ab6-b4db-1c5955a3429a/preview_month_picker.png'));
  });
}

