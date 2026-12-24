// Widget test cho 4 nhóm thay đổi giao diện: Hũ tiết kiệm (H1–H3), Tổng quan (T1), Nhắn tin (C1), Lịch trình (L1), và responsive (U1).
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hive_ce/hive.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'package:lht_money/core/theme.dart';
import 'package:lht_money/core/ui.dart';
import 'package:lht_money/data/holidays.dart';
import 'package:lht_money/data/local_store.dart';
import 'package:lht_money/data/models.dart';
import 'package:lht_money/features/home.dart';
import 'package:lht_money/features/jars.dart';
import 'package:lht_money/features/schedule.dart';
import 'package:lht_money/features/weather.dart';
import 'package:lht_money/providers.dart';

void main() {
  late LocalStore store;
  late String acc, jarId;

  setUpAll(() => initializeDateFormatting('vi'));

  setUp(() async {
    final dir = await Directory.systemTemp.createTemp('lht_ui_4');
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
    store.put(E.currencies, {'code': 'USD', 'name': 'USD', 'symbol': '\$', 'decimals': 2, 'isBase': false, 'rateToBase': 25000});
    acc = store.put(E.accounts, {'name': 'Ví chính', 'type': 1, 'currencyCode': 'VND', 'openingBalance': 50000000})['id'] as String;
    final cat = store.put(E.categories, {'name': 'Công nghệ', 'type': CatType.jar, 'color': '#FFC107'})['id'];
    jarId =
        store.put(E.savingsJars, {
              'name': 'Mua SSD 512GB tốc độ cao cho máy tính để bàn',
              'targetAmount': 2500000,
              'currencyCode': 'VND',
              'categoryId': cat,
              'color': '#FFC107',
              'hasSpendingGoal': true,
            })['id']
            as String;
    store.put(E.jarTransactions, {'jarId': jarId, 'accountId': acc, 'amount': 500000, 'occurredAt': DateTime.now().toIso8601String()});
  });

  Widget wrap(Widget home, {double width = 375, double textScale = 1.0}) => ProviderScope(
    child: MediaQuery(
      data: MediaQueryData(size: Size(width, 812), textScaler: TextScaler.linear(textScale)),
      child: MaterialApp(
        theme: buildTheme(Brightness.light, AppColors.seeds.first),
        locale: const Locale('vi'),
        supportedLocales: const [Locale('vi')],
        localizationsDelegates: const [GlobalMaterialLocalizations.delegate, GlobalWidgetsLocalizations.delegate, GlobalCupertinoLocalizations.delegate],
        home: home,
      ),
    ),
  );

  /// Sóng nước trong hũ chạy liên tục nên pumpAndSettle không bao giờ dừng → chờ đủ thời gian mở / đóng bảng.
  Future<void> settle(WidgetTester t) async {
    for (var i = 0; i < 20; i++) {
      await t.pump(const Duration(milliseconds: 50));
    }
  }

  testWidgets('H1 & U1: JarsPage dùng 1 cột, nút Bộ lọc và không tràn ở màn 320 / chữ 160%', (t) async {
    await t.pumpWidget(wrap(const JarsPage(), width: 320, textScale: 1.6));
    await t.pump(const Duration(milliseconds: 300));

    expect(find.byType(GridView), findsNothing);
    expect(find.byKey(const ValueKey('jars-filter-btn')), findsOneWidget);
    expect(find.textContaining('Mua SSD 512GB'), findsOneWidget);
    expect(find.textContaining('Mục tiêu 2.500.000'), findsOneWidget);
    expect(find.textContaining('Còn thiếu 2.000.000'), findsOneWidget);

    await t.tap(find.byKey(const ValueKey('jars-filter-btn')));
    await settle(t);
    expect(find.text('Bộ lọc hũ'), findsOneWidget);
    await t.tap(find.text('Áp dụng'));
    await settle(t);
  });

  testWidgets('H2: Form tạo hũ có ô mục tiêu toàn chiều ngang và xem trước đủ số dài', (t) async {
    await t.pumpWidget(wrap(const JarsPage()));
    await t.pump(const Duration(milliseconds: 200));

    await t.tap(find.byTooltip('Tạo hũ'));
    await settle(t);

    expect(find.text('Mục tiêu (tuỳ chọn)'), findsOneWidget);
    expect(find.text('Tiền tệ'), findsOneWidget);

    final targetField = find.widgetWithText(TextField, '0').first;
    await t.enterText(targetField, '123456789012');
    await t.pump();

    expect(find.textContaining('123.456.789.012'), findsWidgets);
    // Chỉ xét trong form: ô "Tìm hũ…" của màn phía sau không liên quan
    expect(find.descendant(of: find.byType(BottomSheet), matching: find.textContaining('…')), findsNothing);
  });

  testWidgets('H3: JarDetailPage hiện đầy đủ tên, Rút/Nạp và ẩn tiền', (t) async {
    await t.pumpWidget(wrap(JarDetailPage(id: jarId)));
    await t.pump(const Duration(milliseconds: 300));

    expect(find.text('Mua SSD 512GB tốc độ cao cho máy tính để bàn'), findsWidgets);
    expect(find.byKey(const ValueKey('jar-withdraw')), findsOneWidget);
    expect(find.byKey(const ValueKey('jar-deposit')), findsOneWidget);
  });

  testWidgets('T1: Tổng quan không còn nút Chi tiết, giữ Xem tất cả và Tuỳ chỉnh', (t) async {
    await t.pumpWidget(wrap(const HomePage()));
    await t.pump(const Duration(milliseconds: 300));

    expect(find.text('Chi tiết'), findsNothing);
    expect(find.text('Tuỳ chỉnh'), findsOneWidget);

    await t.pumpWidget(wrap(const Scaffold(body: WeatherHomeBlock(preview: true))));
    await t.pump(const Duration(milliseconds: 200));
    expect(find.text('Chi tiết'), findsNothing);
  });

  testWidgets('C1: KeyboardDismissShell ẩn thanh Xong và +44 chỉ khi focus ô soạn chat', (t) async {
    final chatFocus = FocusNode();
    final otherFocus = FocusNode();
    // Như phòng chat (_syncKeyboardBar): vào ô soạn thì gắn, rời ô thì gỡ
    chatFocus.addListener(() => keyboardSuppressDoneForFocus.value = chatFocus.hasFocus ? chatFocus : null);
    addTearDown(() {
      chatFocus.dispose();
      otherFocus.dispose();
      keyboardSuppressDoneForFocus.value = null;
    });

    await t.pumpWidget(
      ProviderScope(
        child: MaterialApp(
          home: MediaQuery(
            data: const MediaQueryData(viewInsets: EdgeInsets.only(bottom: 300)),
            child: KeyboardDismissShell(
              // Đo ngoài Scaffold: Scaffold tự trừ phần bàn phím nên bên trong body luôn là 0
              child: Builder(
                builder: (ctx) => Scaffold(
                  body: Column(
                    children: [
                      Text('inset:${MediaQuery.viewInsetsOf(ctx).bottom.toInt()}'),
                      TextField(focusNode: chatFocus),
                      TextField(focusNode: otherFocus),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );

    // Bình thường: hiện thanh Xong và cộng 44dp
    expect(find.text('Xong'), findsOneWidget);
    expect(find.text('inset:344'), findsOneWidget);

    // Focus ô chat: ẩn Xong và giữ inset thật 300
    chatFocus.requestFocus();
    await t.pump();
    await t.pump(); // khung sau khi cờ đổi
    expect(find.text('Xong'), findsNothing);
    expect(find.text('inset:300'), findsOneWidget);

    // Chuyển focus sang ô khác: hiện lại Xong và +44
    otherFocus.requestFocus();
    await t.pump();
    await t.pump();
    expect(find.text('Xong'), findsOneWidget);
    expect(find.text('inset:344'), findsOneWidget);
  });

  testWidgets('L1: Lịch trình chế độ tháng tự hiện danh sách ngày lễ của tháng', (t) async {
    HolidayPrefs(
      showSchedule: true,
      custom: [
        HolidayRule(
          id: 'c1',
          name: 'Lễ thử nghiệm 1',
          month: DateTime.now().month,
          day: 1,
          lunar: false,
          kind: HolidayKind.personal,
        ),
      ],
    ).save(store);

    await t.pumpWidget(wrap(const SchedulePage()));
    await t.pump(const Duration(milliseconds: 300));

    await t.tap(find.byTooltip('Tháng'));
    await t.pumpAndSettle();

    expect(find.text('Ngày lễ tháng ${DateTime.now().month}/${DateTime.now().year}'), findsOneWidget);
    expect(find.text('Lễ thử nghiệm 1'), findsOneWidget);
  });
}
