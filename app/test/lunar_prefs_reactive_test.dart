// Regression suite for instant LunarPrefs reactivity & _cellCache invalidation.
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hive_ce/hive.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'package:lht_money/core/theme.dart';
import 'package:lht_money/data/local_store.dart';
import 'package:lht_money/data/lunar.dart';
import 'package:lht_money/features/settings.dart';
import 'package:lht_money/features/transactions.dart';
import 'package:lht_money/providers.dart';

void main() {
  late Directory dir;
  late LocalStore store;

  setUpAll(() async {
    await initializeDateFormatting('vi');
    dir = await Directory.systemTemp.createTemp('lht_lunar_rx');
    if (!Hive.isBoxOpen('records')) Hive.init(dir.path);
  });

  setUp(() async {
    store = LocalStore();
    await store.initForTest(filesDir: '${dir.path}/f');
    services = Services.forTest(store);
    store.put(E.appSettings, {'baseCurrencyCode': 'VND', 'financeMonthStartDay': 1, 'firstDayOfWeek': 1});
    store.put(E.currencies, {'code': 'VND', 'name': 'VND', 'symbol': '₫', 'decimals': 0, 'isBase': true});
    store.setMeta(LunarPrefs.metaKey, null);
    store.setMeta('transactionsView', 'calendar');
  });

  Widget wrap(Widget child) => ProviderScope(
        child: MaterialApp(
          locale: const Locale('vi'),
          supportedLocales: const [Locale('vi')],
          localizationsDelegates: const [
            GlobalMaterialLocalizations.delegate,
            GlobalWidgetsLocalizations.delegate,
            GlobalCupertinoLocalizations.delegate,
          ],
          theme: buildTheme(Brightness.light, AppColors.seeds.first),
          home: child,
        ),
      );

  /// Nhãn âm lịch trong ô ngày (chữ 8.5). Không tìm theo chữ đơn thuần: "16" âm trùng chữ của ngày 16 dương.
  Finder lunarText(String label) => find.byWidgetPredicate((w) => w is RichText && w.text.toPlainText() == label && _fontSize(w.text) == 8.5);

  test('setMeta does not notify LocalStore listeners, while lunarPrefsProvider reacts and persists across restart', () async {
    var storeNotified = 0;
    store.addListener(() => storeNotified++);

    final container1 = ProviderContainer();
    expect(container1.read(lunarPrefsProvider).showTx, isFalse);
    expect(container1.read(lunarPrefsProvider).showSchedule, isTrue);
    expect(container1.read(lunarPrefsProvider).showHome, isTrue);

    container1.read(lunarPrefsProvider.notifier).setShowTx(true);
    container1.read(lunarPrefsProvider.notifier).setShowSchedule(false);
    container1.read(lunarPrefsProvider.notifier).setShowHome(false);

    expect(storeNotified, 0);
    expect(container1.read(lunarPrefsProvider).showTx, isTrue);
    expect(container1.read(lunarPrefsProvider).showSchedule, isFalse);
    expect(container1.read(lunarPrefsProvider).showHome, isFalse);
    final persisted = store.meta(LunarPrefs.metaKey);
    expect(persisted, isNotNull);
    container1.dispose();

    // Simulate app restart with a fresh LocalStore & ProviderContainer reading persisted meta.
    final restartedStore = LocalStore();
    await restartedStore.initForTest(filesDir: '${dir.path}/f2');
    restartedStore.setMeta(LunarPrefs.metaKey, persisted);
    services = Services.forTest(restartedStore);

    final container2 = ProviderContainer();
    addTearDown(container2.dispose);
    expect(container2.read(lunarPrefsProvider).showTx, isTrue);
    expect(container2.read(lunarPrefsProvider).showSchedule, isFalse);
    expect(container2.read(lunarPrefsProvider).showHome, isFalse);
  });

  testWidgets('TransactionsPage toggles lunar display immediately without tab switch or changing month/selection', (tester) async {
    tester.view.physicalSize = const Size(412, 900);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(() {
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
    });

    await tester.pumpWidget(wrap(const TransactionsPage()));
    await tester.pumpAndSettle();

    final today = DateTime(DateTime.now().year, DateTime.now().month, DateTime.now().day);
    final todayLunar = LunarCalendar.shortLabel(today);
    final chip = find.widgetWithText(FilterChip, 'Âm lịch');
    expect(chip, findsOneWidget);

    // Initially off -> lunar label not shown on calendar cells.
    expect(lunarText(todayLunar), findsNothing);

    final financeVerBefore = store.versionKey(financeTables);
    // Toggle ON -> OFF -> ON consecutively and verify immediate cell cache invalidation.
    await tester.ensureVisible(chip);
    await tester.tap(chip);
    await tester.pumpAndSettle();
    expect(lunarText(todayLunar), findsWidgets);

    await tester.tap(chip);
    await tester.pumpAndSettle();
    expect(lunarText(todayLunar), findsNothing);

    await tester.tap(chip);
    await tester.pumpAndSettle();
    expect(lunarText(todayLunar), findsWidgets);

    // No finance table change or sync triggered.
    expect(store.versionKey(financeTables), financeVerBefore);
  });

  testWidgets('Toggling lunar display from TimeSettingsPage updates TransactionsPage immediately', (tester) async {
    tester.view.physicalSize = const Size(900, 900);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(() {
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
    });

    await tester.pumpWidget(
      wrap(
        const Scaffold(
          body: Row(
            children: [
              Expanded(child: TransactionsPage()),
              Expanded(child: TimeSettingsPage()),
            ],
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    final today = DateTime(DateTime.now().year, DateTime.now().month, DateTime.now().day);
    final todayLunar = LunarCalendar.shortLabel(today);
    expect(lunarText(todayLunar), findsNothing);

    final txSwitch = find.widgetWithText(SwitchListTile, 'Hiện trên Lịch giao dịch');
    final settingsScroll = find.descendant(of: find.byType(TimeSettingsPage), matching: find.byType(Scrollable)).first;
    await tester.scrollUntilVisible(txSwitch, 200, scrollable: settingsScroll);
    await tester.drag(settingsScroll, const Offset(0, -120));
    await tester.pumpAndSettle();
    await tester.tap(txSwitch);
    await tester.pumpAndSettle();

    expect(lunarText(todayLunar), findsWidgets);

    await tester.tap(txSwitch);
    await tester.pumpAndSettle();
    expect(lunarText(todayLunar), findsNothing);
  });
}

/// Cỡ chữ thật của đoạn đầu tiên có chữ.
double? _fontSize(InlineSpan span, [double? inherited]) {
  if (span is! TextSpan) return null;
  final size = span.style?.fontSize ?? inherited;
  if (span.text != null) return size;
  for (final c in span.children ?? const <InlineSpan>[]) {
    final r = _fontSize(c, size);
    if (r != null) return r;
  }
  return null;
}
