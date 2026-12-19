// Màn Tài sản ròng: tổng / tài sản / nợ đúng, donut chỉ có tài sản, mở nhóm, bỏ một khoản rồi tính lại,
// ẩn số tiền không lộ số & %, thiếu tỷ giá có cảnh báo, màn nhỏ không tràn.
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hive_ce/hive.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'package:lht_money/core/format.dart';
import 'package:lht_money/core/theme.dart';
import 'package:lht_money/data/debt_actions.dart';
import 'package:lht_money/data/local_store.dart';
import 'package:lht_money/data/models.dart';
import 'package:lht_money/data/net_worth.dart';
import 'package:lht_money/features/net_worth.dart';
import 'package:lht_money/features/net_worth_items.dart';
import 'package:lht_money/features/registry.dart';
import 'package:lht_money/providers.dart';

void main() {
  late LocalStore store;
  late String debtId;
  setUpAll(() => initializeDateFormatting('vi'));
  setUp(() async {
    final dir = await Directory.systemTemp.createTemp('lht_nw_ui');
    Hive.init(dir.path);
    // Không đóng Hive giữa các test widget (ghi trong fake-async làm close treo) → xoá sạch hộp đã mở
    for (final b in ['records', 'meta', 'file_meta', 'local_files', 'outbox']) {
      if (Hive.isBoxOpen(b)) await Hive.box<String>(b).clear();
    }
    if (Hive.isBoxOpen('dirty')) await Hive.box<int>('dirty').clear();
    store = LocalStore();
    await store.initForTest(filesDir: '${dir.path}/f');
    services = Services.forTest(store);
    store.put(E.appSettings, {'baseCurrencyCode': 'VND', 'financeMonthStartDay': 1});
    store.put(E.currencies, {'code': 'VND', 'name': 'VND', 'symbol': '₫', 'decimals': 0, 'isBase': true});
    store.put(E.currencies, {'code': 'USD', 'name': 'USD', 'symbol': r'$', 'decimals': 2});
    final bank = store.put(E.accounts, {'name': 'BIDV', 'type': AccType.bank, 'currencyCode': 'VND', 'openingBalance': 20000000})['id'] as String;
    store.put(E.accounts, {'name': 'Thẻ VISA', 'type': AccType.credit, 'currencyCode': 'VND', 'openingBalance': -3000000});
    final jar = store.put(E.savingsJars, {'name': 'Du lịch', 'currencyCode': 'VND', 'targetAmount': 9000000})['id'] as String;
    store.put(E.jarTransactions, {'jarId': jar, 'accountId': bank, 'amount': 5000000, 'occurredAt': DateTime.now().toIso8601String()});
    debtId =
        DebtActions.saveDebt(store, kind: DebtKind.lend, person: 'Bạn An', amount: 2000000, currencyCode: 'VND', occurredAt: DateTime.now())['id'] as String;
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

  Widget app() => ProviderScope(
    child: MaterialApp(
      theme: buildTheme(Brightness.light, AppColors.seeds.first),
      locale: const Locale('vi'),
      supportedLocales: const [Locale('vi')],
      localizationsDelegates: const [GlobalMaterialLocalizations.delegate, GlobalWidgetsLocalizations.delegate, GlobalCupertinoLocalizations.delegate],
      home: const NetWorthPage(),
    ),
  );

  Future<void> frames(WidgetTester t, [int n = 60]) async {
    for (var i = 0; i < n; i++) {
      await t.pump(const Duration(milliseconds: 16));
    }
  }

  void phone(WidgetTester t, {double h = 2400}) {
    // Font giả trong test rất to → khung cao để thấy đủ các khối
    t.view.physicalSize = Size(360 * 3, h * 3);
    t.view.devicePixelRatio = 3;
    addTearDown(t.view.reset);
  }

  testWidgets('hiện tổng đúng, donut chỉ có nhóm tài sản, mở nhóm xem từng khoản', (t) async {
    phone(t);
    await t.pumpWidget(app());
    await frames(t, 90);
    // Tài khoản 15tr (đã nạp hũ 5tr) + hũ 5tr + phải thu 2tr = 22tr; nợ thẻ 3tr; ròng 19tr
    expect(find.textContaining('19.000.000'), findsWidgets);
    expect(find.textContaining('22.000.000'), findsWidgets);
    expect(find.textContaining('3.000.000'), findsWidgets);
    expect(find.text('Cơ cấu tài sản'), findsOneWidget);
    expect(find.text('68.2%'), findsOneWidget, reason: '15 / 22 tài khoản');
    expect(find.text('Thẻ tín dụng / số dư âm'), findsOneWidget);

    await t.tap(find.text('Phải thu').last);
    await frames(t);
    expect(find.text('Bạn An'), findsOneWidget);
    expect(find.textContaining('Chỉ theo dõi'), findsOneWidget);
    expect(t.takeException(), isNull);
  });

  testWidgets('ẩn số tiền: không lộ số tiền và tỷ trọng %', (t) async {
    phone(t);
    final l = HomeLayout.defaults();
    await t.runAsync(() async => HomeLayout(order: l.order, hidden: l.hidden, hideMoney: true).save(store)); // ghi ngoài fake-async
    await t.pumpWidget(app());
    await frames(t, 90);
    expect(find.textContaining('19.000.000'), findsNothing);
    expect(find.textContaining('%'), findsNothing);
    expect(find.text('••••••'), findsWidgets);
    expect(t.takeException(), isNull);
  });

  testWidgets('thiếu tỷ giá: cảnh báo, tổng chưa đầy đủ, không quy đổi 1:1', (t) async {
    phone(t);
    await t.runAsync(() async => store.put(E.accounts, {'name': 'Ví USD', 'type': AccType.cash, 'currencyCode': 'USD', 'openingBalance': 100}));
    await t.pumpWidget(app());
    await frames(t, 90);
    expect(find.text('Thiếu tỷ giá USD'), findsOneWidget);
    expect(find.textContaining('Tổng chưa đầy đủ'), findsOneWidget);
    expect(find.textContaining('19.000.000'), findsWidgets);
    expect(t.takeException(), isNull);
  });

  testWidgets('màn nhỏ 320px và màn rộng 2 cột không tràn', (t) async {
    t.view.physicalSize = const Size(320 * 3, 2600 * 3);
    t.view.devicePixelRatio = 3;
    addTearDown(t.view.reset);
    await t.pumpWidget(app());
    await frames(t, 90);
    expect(t.takeException(), isNull);
    t.view.physicalSize = const Size(1200 * 2, 1400 * 2);
    t.view.devicePixelRatio = 2;
    await frames(t, 30);
    expect(find.text('Cơ cấu tài sản'), findsOneWidget);
    expect(t.takeException(), isNull);
  });

  testWidgets('tài sản khác vào nhóm riêng; lịch sử có % so với mốc trước', (t) async {
    phone(t, h: 3200);
    final today = DateTime.now();
    await t.runAsync(() async {
      NetWorthActions.saveItem(store, kind: NwItemKind.asset, group: 1, name: 'Vàng SJC', currencyCode: 'VND', initialValue: 50000000);
      final old = DateTime(today.year, today.month - 2, today.day);
      store.put(E.netWorthSnapshots, {
        'id': NetWorthSnapshots.idFor('local', old),
        'snapshotDate': Fmt.isoDate(old),
        'baseCurrency': 'VND',
        'assets': 60000000,
        'liabilities': 0,
        'netWorth': 60000000,
        'isComplete': true,
        'formulaVersion': 1,
      });
    });
    await t.pumpWidget(app());
    await frames(t, 90);
    expect(find.textContaining('69.000.000'), findsWidgets, reason: '19tr + vàng 50tr');
    expect(find.text('Tài sản khác'), findsWidgets);
    expect(find.text('Lịch sử'), findsOneWidget);
    expect(find.textContaining('(+15,0%)'), findsOneWidget, reason: '60tr → 69tr');
    await t.tap(find.text('1T'));
    await frames(t, 30);
    expect(find.textContaining('(+15,0%)'), findsOneWidget, reason: 'khoảng 1 tháng: so với mốc gần nhất trước đó');
    expect(t.takeException(), isNull);
  });

  testWidgets('màn chi tiết tài sản: giá trị mới nhất, lịch sử định giá, ẩn số tiền', (t) async {
    phone(t);
    late String id;
    await t.runAsync(() async {
      id =
          NetWorthActions.saveItem(store, kind: NwItemKind.liability, group: 11, name: 'Trả góp xe', currencyCode: 'VND', initialValue: 30000000)['id']
              as String;
      NetWorthActions.addValuation(store, itemId: id, value: 28000000, date: DateTime.now());
    });
    await t.pumpWidget(wrap(NetWorthItemPage(id: id)));
    await frames(t, 90);
    expect(find.textContaining('28.000.000'), findsWidgets);
    expect(find.text('Lịch sử định giá (2)'), findsOneWidget);
    expect(find.text('Cập nhật giá trị'), findsOneWidget);
    expect(t.takeException(), isNull);
  });

  testWidgets('thẻ trang chủ: ròng / tài sản / nợ; ẩn tiền không lộ số; xem trước không điều hướng', (t) async {
    phone(t, h: 1200);
    await t.pumpWidget(
      wrap(
        Scaffold(
          body: Consumer(builder: (c, ref, _) => NetWorthHomeCard(f: ref.watch(financeProvider), hide: false, withHistory: true)),
        ),
      ),
    );
    await frames(t, 30);
    expect(find.textContaining('19.000.000'), findsOneWidget);
    expect(find.textContaining('22.000.000'), findsOneWidget);
    expect(find.byIcon(Icons.chevron_right_rounded), findsNothing, reason: 'onTap null (xem trước) → không có mũi tên');
    await t.pumpWidget(
      wrap(
        Scaffold(
          body: Consumer(builder: (c, ref, _) => NetWorthHomeCard(f: ref.watch(financeProvider), hide: true, withHistory: true)),
        ),
      ),
    );
    await frames(t, 30);
    expect(find.textContaining('000'), findsNothing);
    expect(t.takeException(), isNull);
  });

  // Để cuối: thao tác ghi trong fake-async khiến hộp Hive kẹt hàng đợi ghi cho test sau
  testWidgets('bỏ khoản phải thu khỏi tài sản ròng rồi bật lại ở mục "Không tính"', (t) async {
    phone(t);
    await t.pumpWidget(app());
    await frames(t, 90);
    await t.tap(find.text('Phải thu').last);
    await frames(t);
    await t.tap(find.byTooltip('Tuỳ chọn'));
    await frames(t, 20);
    await t.tap(find.text('Không tính vào tài sản ròng'));
    await frames(t);
    expect(NetWorthOptions.of(store).excludedDebts, {debtId});
    Navigator.of(t.element(find.byType(NetWorthPage))).pop();
    await frames(t);
    expect(find.textContaining('17.000.000'), findsWidgets, reason: 'ròng còn 17tr');

    await t.dragUntilVisible(find.textContaining('Không tính vào tài sản ròng (1)'), find.byType(Scrollable).first, const Offset(0, -300));
    await t.tap(find.textContaining('Không tính vào tài sản ròng (1)'));
    await frames(t);
    await t.tap(find.text('Tính vào'));
    await frames(t);
    expect(NetWorthOptions.of(store).excludedDebts, isEmpty);

    // Thêm tài sản qua form
    await t.dragUntilVisible(find.text('Thêm tài sản / nghĩa vụ'), find.byType(Scrollable).first, const Offset(0, -300));
    await t.tap(find.text('Thêm tài sản / nghĩa vụ'));
    await frames(t);
    // Nhóm mặc định là Vàng (bắt buộc giá mua) → chọn Xe cộ trước khi nhập giá trị hiện tại
    await t.tap(find.text('Xe cộ'));
    await frames(t, 20);
    await t.enterText(find.widgetWithText(TextField, 'Tên'), 'Xe máy Vision');
    await t.enterText(find.widgetWithText(TextField, 'Giá trị hiện tại'), '25000000');
    await frames(t, 10);
    await t.tap(find.text('Thêm tài sản'));
    await frames(t);
    final items = NetWorthItems(store).items;
    expect(items.single.name, 'Xe máy Vision');
    expect(items.single.group, 2);
    expect(NetWorthItems(store).currentValue(items.single), 25000000);
    expect(find.textContaining('44.000.000'), findsWidgets, reason: '19tr + xe 25tr');
    expect(t.takeException(), isNull);
  });
}
