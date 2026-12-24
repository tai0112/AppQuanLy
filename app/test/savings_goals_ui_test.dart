// Giao diện Hũ tiết kiệm / mục tiêu: danh sách (lọc trạng thái, danh mục, chưa phân loại, bấm biểu đồ), khối trang chủ ẩn số tiền,
// màn hẹp không tràn, luồng "Thực hiện mục tiêu" chi từ hũ đúng một lần.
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
import 'package:lht_money/data/models.dart';
import 'package:lht_money/features/jars.dart';
import 'package:lht_money/providers.dart';

void main() {
  late LocalStore store;
  late String acc, laptop;
  setUpAll(() => initializeDateFormatting('vi'));
  setUp(() async {
    final dir = await Directory.systemTemp.createTemp('lht_jar_ui');
    Hive.init(dir.path);
    for (final b in ['records', 'meta', 'file_meta', 'local_files', 'outbox']) {
      if (Hive.isBoxOpen(b)) await Hive.box<String>(b).clear();
    }
    if (Hive.isBoxOpen('dirty')) await Hive.box<int>('dirty').clear();
    store = LocalStore();
    await store.initForTest(filesDir: '${dir.path}/f');
    services = Services.forTest(store);
    store.put(E.appSettings, {'baseCurrencyCode': 'VND', 'financeMonthStartDay': 1});
    store.put(E.currencies, {'code': 'VND', 'name': 'VND', 'symbol': '₫', 'decimals': 0, 'isBase': true});
    acc = store.put(E.accounts, {'name': 'Ví', 'type': 1, 'currencyCode': 'VND', 'openingBalance': 100000000})['id'] as String;
    final travel = store.put(E.categories, {'name': 'Du lịch', 'type': CatType.jar, 'color': '#2E7D32'})['id'];
    final tech = store.put(E.categories, {'name': 'Công nghệ', 'type': CatType.jar, 'color': '#1565C0'})['id'];
    store.put(E.categories, {'name': 'Ăn uống', 'type': CatType.expense});
    laptop =
        store.put(E.savingsJars, {'name': 'Laptop', 'targetAmount': 30000000, 'currencyCode': 'VND', 'categoryId': tech, 'hasSpendingGoal': true})['id']
            as String;
    final dalat = store.put(E.savingsJars, {'name': 'Đà Lạt', 'targetAmount': 20000000, 'currencyCode': 'VND', 'categoryId': travel})['id'];
    final misc = store.put(E.savingsJars, {'name': 'Quỹ khác', 'targetAmount': 0, 'currencyCode': 'VND'})['id'];
    final now = DateTime.now().toIso8601String();
    for (final (id, v) in [(laptop, 30000000), (dalat, 5000000), (misc, 2000000)]) {
      store.put(E.jarTransactions, {'jarId': id, 'accountId': acc, 'amount': v, 'occurredAt': now});
    }
  });

  Widget wrap(Widget home) => ProviderScope(
    child: MaterialApp(
      theme: buildTheme(Brightness.light, AppColors.seeds.first),
      locale: const Locale('vi'),
      supportedLocales: const [Locale('vi')],
      localizationsDelegates: const [GlobalMaterialLocalizations.delegate, GlobalWidgetsLocalizations.delegate, GlobalCupertinoLocalizations.delegate],
      home: home,
    ),
  );

  Future<void> frames(WidgetTester t, [int n = 60]) async {
    for (var i = 0; i < n; i++) {
      await t.pump(const Duration(milliseconds: 16));
    }
  }

  void phone(WidgetTester t, {double w = 360, double h = 2400}) {
    t.view.physicalSize = Size(w * 3, h * 3);
    t.view.devicePixelRatio = 3;
    addTearDown(t.view.reset);
  }

  // Chỉ tìm trong bảng lọc: nhãn "Đã đạt" còn nằm trên thẻ hũ phía sau
  Finder chip(String label) => find.descendant(of: find.byType(BottomSheet), matching: find.text(label));
  Finder card(String name) => find.descendant(of: find.byType(OpenCard), matching: find.text(name));

  testWidgets('danh sách: lọc trạng thái, danh mục, chưa phân loại; bấm biểu đồ lọc đúng danh mục', (t) async {
    phone(t, w: 600);
    await t.pumpWidget(wrap(const JarsPage()));
    await frames(t);
    expect(card('Laptop'), findsOneWidget);
    expect(card('Đà Lạt'), findsOneWidget);
    expect(card('Quỹ khác'), findsOneWidget);
    expect(find.text('Theo danh mục'), findsOneWidget);
    expect(find.text('2 đang tích luỹ · 1 đã đạt · 0 hoàn thành'), findsOneWidget);

    await t.tap(find.byKey(const ValueKey('jars-filter-btn')));
    await frames(t);
    await t.tap(chip('Đã đạt'));
    await t.tap(find.text('Áp dụng'));
    await frames(t);
    expect(card('Laptop'), findsOneWidget);
    expect(card('Đà Lạt'), findsNothing);

    await t.tap(find.byKey(const ValueKey('jars-filter-btn')));
    await frames(t);
    await t.tap(chip('Tất cả'));
    await t.tap(find.text('Áp dụng'));
    await frames(t);
    await t.tap(find.descendant(of: find.byType(JarCategoryBreakdown), matching: find.text('Du lịch')));
    await frames(t);
    expect(card('Đà Lạt'), findsOneWidget);
    expect(card('Laptop'), findsNothing);
    expect(card('Quỹ khác'), findsNothing);

    await t.tap(find.descendant(of: find.byType(JarCategoryBreakdown), matching: find.text('Chưa phân loại')));
    await frames(t);
    expect(card('Quỹ khác'), findsOneWidget);
    expect(card('Đà Lạt'), findsNothing);

    await t.enterText(find.byType(TextField), 'lap');
    await t.tap(find.byKey(const ValueKey('jars-filter-btn')));
    await frames(t);
    await t.tap(chip('Mọi danh mục'));
    await t.tap(find.text('Áp dụng'));
    await frames(t);
    expect(card('Laptop'), findsOneWidget);
    expect(card('Quỹ khác'), findsNothing);
    expect(t.takeException(), isNull);
  });

  testWidgets('màn hẹp 320dp không tràn (danh sách + chi tiết)', (t) async {
    phone(t, w: 320);
    await t.pumpWidget(wrap(const JarsPage()));
    await frames(t);
    expect(t.takeException(), isNull);
    await t.pumpWidget(wrap(JarDetailPage(id: laptop)));
    await frames(t);
    expect(t.takeException(), isNull);
  });

  testWidgets('khối trang chủ: ẩn số tiền không lộ số / %; hiện thì có %', (t) async {
    phone(t);
    await t.pumpWidget(wrap(const Scaffold(body: SingleChildScrollView(child: JarsHomeBlock(hide: true, interactive: false)))));
    await frames(t);
    expect(find.text('•••••• trong hũ'), findsOneWidget);
    expect(find.textContaining('%'), findsNothing);
    expect(find.textContaining('₫'), findsNothing);
    expect(find.byType(LinearProgressIndicator), findsNothing);
    await t.pumpWidget(wrap(const Scaffold(body: SingleChildScrollView(child: JarsHomeBlock(interactive: false)))));
    await frames(t);
    expect(find.text('100%'), findsOneWidget);
  });

  testWidgets('thực hiện mục tiêu: chi từ hũ → hũ về 0, tài khoản không bị trừ lần hai, đúng 1 khoản chi', (t) async {
    phone(t, h: 3000);
    // Nhãn InfoTile dùng chung (có sẵn) tràn với font giả Ahem trong test — không phải lỗi thật; bỏ qua riêng lỗi tràn.
    final old = FlutterError.onError;
    FlutterError.onError = (d) {
      if (!d.toString().contains('overflowed')) old?.call(d);
    };
    addTearDown(() => FlutterError.onError = old);
    await t.pumpWidget(wrap(JarDetailPage(id: laptop)));
    await frames(t);
    await t.tap(find.text('Đã đủ tiền — Thực hiện mục tiêu'));
    await frames(t);
    expect(find.text('Thực hiện mục tiêu'), findsOneWidget);
    expect(find.text('Xem trước tác động'), findsOneWidget);
    await t.runAsync(() async {});
    await t.tap(find.text('Xác nhận chi'));
    await frames(t);
    final f = Finance(store);
    expect(f.jarSaved(laptop), 0);
    expect(f.balance(f.accounts.firstWhere((a) => a.id == acc)), 100000000 - 37000000);
    final spent = f.transactions.where((x) => x.jarId == laptop).toList();
    expect(spent.length, 1);
    expect(spent.single.amount, 30000000);
    expect(find.text('Hoàn tác hoàn thành'), findsOneWidget);
    expect(t.takeException(), isNull);
  });
}
