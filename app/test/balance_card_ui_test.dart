// Đợt 2B / 2C giao diện: thẻ số dư Tổng quan, ẩn tiền (cả nhãn trợ năng), không lộ tên khi thu gọn, quyền, 320 px + chữ lớn,
// vàng theo dõi riêng, màn chi tiết lô vàng (giá vốn, lãi/lỗ, chưa có giá mua).
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hive_ce/hive.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'package:lht_money/core/theme.dart';
import 'package:lht_money/data/balance_overview.dart';
import 'package:lht_money/data/debt_actions.dart';
import 'package:lht_money/data/local_store.dart';
import 'package:lht_money/data/models.dart';
import 'package:lht_money/data/net_worth.dart';
import 'package:lht_money/features/balance_card.dart';
import 'package:lht_money/features/banner_settings.dart';
import 'package:lht_money/features/net_worth_items.dart';
import 'package:lht_money/providers.dart';

void main() {
  late LocalStore store;
  late String goldId;
  final now = DateTime.now();
  setUpAll(() => initializeDateFormatting('vi'));
  setUp(() async {
    final dir = await Directory.systemTemp.createTemp('lht_bc_ui');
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
    // Bảng đối chiếu: TK 36.746.372, cho vay còn 5tr, đi vay còn 2tr, hũ 2tr
    final a = store.put(E.accounts, {'name': 'BIDV', 'type': AccType.bank, 'currencyCode': 'VND', 'openingBalance': 41746372})['id'] as String;
    DebtActions.saveDebt(store, kind: DebtKind.lend, person: 'Người Vay Bí Mật', amount: 5000000, currencyCode: 'VND', accountId: a, occurredAt: now);
    DebtActions.saveDebt(store, kind: DebtKind.borrow, person: 'Chủ Nợ', amount: 2000000, currencyCode: 'VND', accountId: a, occurredAt: now);
    final j = store.put(E.savingsJars, {'name': 'Dự phòng', 'targetAmount': 10000000, 'currencyCode': 'VND'})['id'] as String;
    store.put(E.jarTransactions, {'jarId': j, 'accountId': a, 'amount': 2000000, 'occurredAt': now.toIso8601String()});
    goldId =
        NetWorthActions.saveItem(
              store,
              kind: NwItemKind.asset,
              group: NwItemGroup.gold,
              name: 'Nhẫn 2 chỉ',
              currencyCode: 'VND',
              initialValue: 18000000,
              cost: const GoldCost(total: 16200000, quantity: 2, unit: 'chi', currency: 'VND'),
            )['id']
            as String;
  });

  Widget wrap(Widget child, {double textScale = 1}) => ProviderScope(
    child: MaterialApp(
      theme: buildTheme(Brightness.dark, AppColors.seeds.first),
      locale: const Locale('vi'),
      supportedLocales: const [Locale('vi')],
      localizationsDelegates: const [GlobalMaterialLocalizations.delegate, GlobalWidgetsLocalizations.delegate, GlobalCupertinoLocalizations.delegate],
      builder: (c, w) => MediaQuery(
        data: MediaQuery.of(c).copyWith(textScaler: TextScaler.linear(textScale)),
        child: w!,
      ),
      home: child,
    ),
  );

  Widget card({BalanceCardOptions options = BalanceCardOptions.defaults, bool hide = false, BalanceCardPerms perms = const BalanceCardPerms()}) => Scaffold(
    body: SingleChildScrollView(
      child: Consumer(
        builder: (c, ref, _) =>
            BalanceOverviewCard(f: ref.watch(financeProvider), options: options, hide: hide, banner: bannerTokensOf(ref, c), perms: perms, interactive: false),
      ),
    ),
  );

  Future<void> frames(WidgetTester t, [int n = 150]) async {
    for (var i = 0; i < n; i++) {
      await t.pump(const Duration(milliseconds: 16));
    }
  }

  void phone(WidgetTester t, {double w = 360, double h = 2400}) {
    t.view.physicalSize = Size(w * 3, h * 3);
    t.view.devicePixelRatio = 3;
    addTearDown(t.view.reset);
  }

  testWidgets('mặc định: số dư tài khoản lớn, tài sản ròng bên dưới; tên người vay chỉ hiện khi mở dòng', (t) async {
    phone(t);
    await t.pumpWidget(wrap(card()));
    await frames(t);
    expect(find.textContaining('36.746.372'), findsWidgets);
    expect(find.textContaining('59.746.372'), findsWidgets, reason: 'tài sản ròng gồm vàng 18tr đã có trong tổng');
    expect(find.textContaining('Người Vay Bí Mật'), findsNothing);
    expect(find.textContaining('Bạn còn 5.000.000'), findsOneWidget);
    await t.tap(find.text('Cho vay chưa thu'));
    await frames(t);
    expect(find.textContaining('Người Vay Bí Mật'), findsOneWidget);
    expect(find.textContaining('Gốc 5.000.000'), findsOneWidget);
    expect(find.textContaining('Gắn tài khoản'), findsOneWidget);
    expect(t.takeException(), isNull);
  });

  testWidgets('ẩn tiền: không lộ số ở chữ lẫn nhãn trợ năng, kể cả phần giải thích mở sẵn', (t) async {
    phone(t);
    final sem = t.ensureSemantics();
    await t.pumpWidget(wrap(card(hide: true, options: const BalanceCardOptions(openExplain: true, goldPnl: true))));
    await frames(t);
    expect(find.textContaining('000'), findsNothing);
    expect(find.textContaining('%'), findsNothing);
    expect(find.bySemanticsLabel(RegExp(r'\d{3}')), findsNothing);
    expect(find.bySemanticsLabel(RegExp('đã ẩn số tiền')), findsWidgets);
    sem.dispose();
  });

  testWidgets('số chính là tài sản ròng; mở sẵn cách tính: bước cộng đến đúng tài sản ròng', (t) async {
    phone(t);
    await t.pumpWidget(wrap(card(options: const BalanceCardOptions(hero: 'net', openExplain: true))));
    await frames(t);
    expect(find.text('Tài sản ròng'), findsWidgets);
    expect(find.text('Vàng, trang sức'), findsOneWidget);
    expect(find.text('+ 18.000.000 ₫'), findsOneWidget);
  });

  testWidgets('thiếu quyền công nợ / hũ: ẩn dòng tương ứng, không suy số', (t) async {
    phone(t);
    await t.pumpWidget(wrap(card(perms: const BalanceCardPerms(debts: false, jars: false))));
    await frames(t);
    expect(find.text('Cho vay chưa thu'), findsNothing);
    expect(find.text('Hũ tiết kiệm'), findsNothing);
    expect(find.text('Vàng và trang sức'), findsOneWidget);
  });

  testWidgets('tắt tính vàng nhưng vẫn hiện: dòng vàng ở "Theo dõi riêng", tổng không gồm vàng', (t) async {
    phone(t);
    await t.runAsync(() async => NetWorthOptions.of(store).copyWith(includeGoldInNetWorth: false).save(store));
    await t.pumpWidget(wrap(card(options: const BalanceCardOptions(goldPnl: true))));
    await frames(t);
    expect(find.textContaining('Theo dõi riêng'), findsWidgets);
    expect(find.textContaining('41.746.372'), findsWidgets);
    expect(find.textContaining('+1.800.000'), findsOneWidget, reason: 'lãi/lỗ phạm vi theo dõi riêng');
  });

  testWidgets('màn 320 px, chữ lớn ×1,6, số âm dài: không tràn', (t) async {
    phone(t, w: 320);
    await t.runAsync(() async => store.put(E.accounts, {'name': 'Thẻ', 'type': AccType.credit, 'currencyCode': 'VND', 'openingBalance': -987654321987}));
    await t.pumpWidget(wrap(card(options: const BalanceCardOptions(openExplain: true, goldPnl: true)), textScale: 1.6));
    await frames(t);
    await t.tap(find.text('Vàng và trang sức'));
    await frames(t);
    expect(t.takeException(), isNull);
  });

  testWidgets('chi tiết lô vàng: giá bạn đã mua, giá cửa hàng mua lại, Lãi +11,11%; vàng cũ hiện "Chưa có giá mua"', (t) async {
    phone(t);
    await t.pumpWidget(wrap(NetWorthItemPage(id: goldId)));
    await frames(t);
    expect(find.text('Giá bạn đã mua'), findsOneWidget);
    expect(find.text('Giá cửa hàng mua lại'), findsOneWidget);
    expect(find.textContaining('+11,11%'), findsOneWidget);
    expect(find.textContaining('Lãi'), findsWidgets);

    final old =
        (await t.runAsync(
              () async => store.put(E.netWorthItems, {
                'kind': 1,
                'group': 1,
                'name': 'Vàng cũ',
                'currencyCode': 'VND',
                'initialValue': 5000000,
                'includeInTotal': true,
              }),
            ))!['id']
            as String;
    await t.pumpWidget(wrap(NetWorthItemPage(id: old)));
    await frames(t);
    expect(find.text('Chưa có giá mua'), findsOneWidget);
    expect(find.textContaining('%'), findsNothing);
  });
}
