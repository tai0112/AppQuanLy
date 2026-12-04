// Tìm theo khoảng ngày (từ ngày → đến ngày) ở màn Giao dịch và Thống kê:
// bấm tiêu đề → chọn khoảng → tổng / danh sách chỉ tính trong khoảng; ‹ › dời cả khoảng; bỏ khoảng quay về theo tháng.
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hive_ce/hive.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'package:lht_money/core/format.dart';
import 'package:lht_money/core/theme.dart';
import 'package:lht_money/data/local_store.dart';
import 'package:lht_money/features/stats.dart';
import 'package:lht_money/features/transactions.dart';
import 'package:lht_money/providers.dart';

void main() {
  late LocalStore store;
  final today = DateTime.now();
  final d0 = DateTime(today.year, today.month, today.day);

  setUpAll(() => initializeDateFormatting('vi'));
  setUp(() async {
    final dir = await Directory.systemTemp.createTemp('lht_range');
    Hive.init(dir.path);
    store = LocalStore();
    await store.initForTest(filesDir: '${dir.path}/f');
    services = Services.forTest(store);
    // Hộp Hive dùng chung giữa các test → chỉ tạo dữ liệu một lần
    if (store.all(E.transactions).isNotEmpty) return;
    store.put(E.appSettings, {'baseCurrencyCode': 'VND', 'financeMonthStartDay': 1, 'firstDayOfWeek': 1});
    store.put(E.currencies, {'code': 'VND', 'name': 'VND', 'symbol': '₫', 'decimals': 0, 'symbolPosition': 1, 'isBase': true});
    final acc = store.put(E.accounts, {'name': 'Tiền mặt', 'type': 1, 'currencyCode': 'VND', 'openingBalance': 0})['id'];
    final cat = store.put(E.categories, {'name': 'Ăn uống', 'type': 1})['id'];
    // Mỗi ngày 1 khoản chi 1.000đ, 60 ngày gần đây → "7 ngày qua" = 7.000đ
    for (var i = 0; i < 60; i++) {
      store.put(E.transactions, {
        'type': 1,
        'amount': 1000,
        'currencyCode': 'VND',
        'accountId': acc,
        'categoryId': cat,
        'occurredAt': d0.subtract(Duration(days: i)).add(const Duration(hours: 9)).toIso8601String(),
      }, notify: false);
    }
    store.commit();
  });

  Widget app(Widget home) => ProviderScope(
    child: MaterialApp(
      theme: buildTheme(Brightness.light, AppColors.seeds.first),
      locale: const Locale('vi'),
      supportedLocales: const [Locale('vi')],
      localizationsDelegates: const [GlobalMaterialLocalizations.delegate, GlobalWidgetsLocalizations.delegate, GlobalCupertinoLocalizations.delegate],
      home: home,
    ),
  );

  Future<void> frames(WidgetTester t, [int n = 50]) async {
    for (var i = 0; i < n; i++) {
      await t.pump(const Duration(milliseconds: 16));
    }
  }

  Future<void> choose7Days(WidgetTester t, Finder title) async {
    await t.tap(title);
    await frames(t);
    // Màn Giao dịch mở bảng ở chế độ "Theo tháng" → chuyển sang "Khoảng ngày"
    if (find.text('Khoảng ngày').evaluate().isNotEmpty) {
      await t.tap(find.text('Khoảng ngày'));
      await frames(t, 20);
    }
    expect(find.text('Chọn khoảng ngày'), findsOneWidget);
    await t.tap(find.text('7 ngày qua'));
    await frames(t, 20);
    expect(find.text('7 ngày'), findsOneWidget);
    await t.tap(find.text('Áp dụng'));
    await frames(t);
  }

  final s7 = Fmt.dateShort(d0.subtract(const Duration(days: 6))), e7 = Fmt.dateShort(d0);

  testWidgets('Giao dịch: chọn 7 ngày qua → tiêu đề, số giao dịch, tổng chi đúng khoảng; ‹ dời 7 ngày; bỏ khoảng về tháng', (t) async {
    t.view.physicalSize = const Size(360 * 3, 800 * 3);
    t.view.devicePixelRatio = 3;
    addTearDown(t.view.reset);
    await t.pumpWidget(app(const TransactionsPage()));
    await frames(t, 80);
    await choose7Days(t, find.textContaining('Tháng ${Fmt.month(DateTime(today.year, today.month))}'));

    expect(find.text('$s7 – $e7'), findsWidgets, reason: 'tiêu đề + thẻ bộ lọc hiện khoảng ngày');
    expect(find.text('7 ngày · 7 giao dịch'), findsOneWidget);
    expect(find.textContaining('7.000'), findsWidgets);

    // ‹ : dời sang 7 ngày liền trước
    await t.tap(find.byIcon(Icons.chevron_left_rounded));
    await frames(t);
    final s14 = Fmt.dateShort(d0.subtract(const Duration(days: 13))), e14 = Fmt.dateShort(d0.subtract(const Duration(days: 7)));
    expect(find.text('$s14 – $e14'), findsWidgets);
    expect(find.text('7 ngày · 7 giao dịch'), findsOneWidget);

    // Bỏ khoảng ngày (× trên thẻ) → về xem theo tháng
    t.widget<InputChip>(find.byType(InputChip).first).onDeleted!();
    await frames(t);
    expect(find.textContaining('$s14 – $e14'), findsNothing);
    expect(t.takeException(), isNull);
  });

  testWidgets('Thống kê: chọn 7 ngày qua → tổng chi 7.000đ, so với 7 ngày trước đó; nút "Theo tháng" quay lại', (t) async {
    t.view.physicalSize = const Size(360 * 3, 800 * 3);
    t.view.devicePixelRatio = 3;
    addTearDown(t.view.reset);
    await t.pumpWidget(app(const StatsPage()));
    await frames(t, 80);
    await choose7Days(t, find.text('Tháng ${Fmt.month(DateTime(today.year, today.month))}').first);

    expect(find.text('$s7 – $e7'), findsWidgets);
    expect(find.text('7 ngày'), findsOneWidget);
    expect(find.textContaining('Kỳ trước'), findsOneWidget, reason: 'thẻ so sánh dùng kỳ liền trước cùng độ dài');
    await frames(t, 120);
    expect(find.textContaining('7.000'), findsWidgets);
    expect(find.textContaining('14.000'), findsNothing, reason: 'chỉ tính 7 ngày, không lấy cả tháng');

    await t.tap(find.text('Theo tháng'));
    await frames(t);
    expect(find.text('Tháng ${Fmt.month(DateTime(today.year, today.month))}'), findsOneWidget);
    expect(t.takeException(), isNull);
  });
}
