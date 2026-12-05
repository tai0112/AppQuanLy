// Tỷ giá tự động: lịch sử 2 chiều, thẻ "Tỷ giá" trên trang chủ (tăng/giảm so với mốc trước, nguồn),
// màn Tiền tệ gom theo cặp + nhập tay trùng ngày thì sửa bản đã có (máy chủ ràng buộc 1 tỷ giá / cặp / ngày).
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hive_ce/hive.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'package:lht_money/core/theme.dart';
import 'package:lht_money/data/local_store.dart';
import 'package:lht_money/data/logic.dart';
import 'package:lht_money/features/accounts.dart';
import 'package:lht_money/features/home.dart';
import 'package:lht_money/features/registry.dart';
import 'package:lht_money/providers.dart';

void main() {
  late LocalStore store;
  setUpAll(() => initializeDateFormatting('vi'));
  setUp(() async {
    final dir = await Directory.systemTemp.createTemp('lht_rates');
    Hive.init(dir.path);
    store = LocalStore();
    await store.initForTest(filesDir: '${dir.path}/f');
    services = Services.forTest(store);
    if (store.all(E.currencies).isNotEmpty) return; // hộp Hive dùng chung giữa các test
    store.put(E.appSettings, {'baseCurrencyCode': 'VND', 'financeMonthStartDay': 1});
    for (final c in ['VND', 'USD', 'EUR', 'JPY']) {
      store.put(E.currencies, {'code': c, 'name': c == 'USD' ? 'Đô la Mỹ' : c, 'symbol': c, 'decimals': 0, 'isBase': c == 'VND'});
    }
    store.put(E.exchangeRates, {'fromCode': 'USD', 'toCode': 'VND', 'rate': 25000, 'effectiveDate': '2026-12-04', 'source': 1});
    store.put(E.exchangeRates, {'fromCode': 'USD', 'toCode': 'VND', 'rate': 25250, 'effectiveDate': '2026-12-05', 'source': 1});
    // EUR nhập theo chiều ngược (VND → EUR)
    store.put(E.exchangeRates, {'fromCode': 'VND', 'toCode': 'EUR', 'rate': 1 / 28000, 'effectiveDate': '2026-12-05', 'source': 0});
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

  Future<void> frames(WidgetTester t, [int n = 40]) async {
    for (var i = 0; i < n; i++) {
      await t.pump(const Duration(milliseconds: 16));
    }
  }

  test('lịch sử tỷ giá gộp 2 chiều, mới nhất trước; quy đổi dùng mốc mới nhất', () {
    final f = Finance(store);
    final usd = f.rateHistory('USD', 'VND');
    expect(usd.map((p) => p.rate), [25250, 25000]);
    expect(usd.first.auto, isTrue);
    final eur = f.rateHistory('EUR', 'VND');
    expect(eur.single.rate, closeTo(28000, 0.001));
    expect(eur.single.auto, isFalse);
    expect(f.tryConvert(2, 'USD', 'VND', DateTime(2026, 12, 6)), 50500);
    expect(f.tryConvert(2, 'USD', 'VND', DateTime(2026, 12, 4, 12)), 50000, reason: 'giao dịch cũ dùng tỷ giá của ngày đó');
    expect(f.rateHistory('JPY', 'VND'), isEmpty);
  });

  testWidgets('trang chủ: khối "Tỷ giá" mặc định ẩn; bật lên thì hiện từng ngoại tệ, % thay đổi và nguồn', (t) async {
    t.view.physicalSize = const Size(360 * 3, 1400 * 3);
    t.view.devicePixelRatio = 3;
    addTearDown(t.view.reset);
    expect(HomeLayout.defaults().hidden, contains('rates'));
    final layout = HomeLayout(
      order: ['rates', ...HomeLayout.labels.keys.where((k) => k != 'rates')],
      hidden: HomeLayout.labels.keys.where((k) => k != 'rates').toSet(),
    );
    await t.pumpWidget(app(HomePage(previewLayout: layout)));
    await frames(t, 60);
    expect(find.text('Tỷ giá'), findsOneWidget);
    expect(find.text('Đô la Mỹ'), findsOneWidget);
    expect(find.textContaining('25.250'), findsOneWidget);
    expect(find.text('1.00%'), findsOneWidget, reason: '25.000 → 25.250 = +1%');
    expect(find.textContaining('Tự động ·'), findsOneWidget);
    expect(find.textContaining('Nhập tay ·'), findsOneWidget);
    expect(find.text('Chưa có tỷ giá'), findsOneWidget, reason: 'JPY chưa có mốc');
    // Xem trước: bấm không điều hướng
    await t.tap(find.text('Đô la Mỹ'), warnIfMissed: false);
    await frames(t, 20);
    expect(find.byType(CurrenciesPage), findsNothing);
    expect(t.takeException(), isNull);
  });

  testWidgets('màn Tiền tệ: gom theo cặp, nhãn nguồn; mở lịch sử; nhập tay trùng ngày sửa bản tự động', (t) async {
    t.view.physicalSize = const Size(360 * 3, 1400 * 3);
    t.view.devicePixelRatio = 3;
    addTearDown(t.view.reset);
    await t.pumpWidget(app(const CurrenciesPage()));
    await frames(t, 60);
    // Font giả của môi trường test rất to → danh sách tiền tệ dài, cuộn xuống phần tỷ giá
    await t.dragUntilVisible(find.textContaining('1 USD ='), find.byType(Scrollable).first, const Offset(0, -300));
    await frames(t, 20);
    expect(find.textContaining('1 USD ='), findsOneWidget, reason: 'USD có 2 mốc nhưng chỉ 1 thẻ');
    expect(find.textContaining('2 mốc'), findsOneWidget);
    expect(find.text('Tự động'), findsWidgets);
    expect(find.text('Nhập tay'), findsWidgets);

    await t.tap(find.textContaining('1 USD ='));
    await frames(t, 30);
    expect(find.byTooltip('Xoá mốc này'), findsNWidgets(2));
    expect(t.takeException(), isNull);
  });

  test('nhập tay trùng ngày với bản tự động: cùng id, đổi sang nhập tay (không tạo bản thứ 2)', () {
    // Mô phỏng đúng thao tác của form "Nhập tay" (cùng logic upsert)
    final before = store.all(E.exchangeRates).where((m) => m['fromCode'] == 'USD').length;
    final same = store.all(E.exchangeRates).firstWhere((m) => m['fromCode'] == 'USD' && m['effectiveDate'] == '2026-12-05');
    store.put(E.exchangeRates, {...same, 'rate': 26000, 'source': 0});
    final usd = store.all(E.exchangeRates).where((m) => m['fromCode'] == 'USD').toList();
    expect(usd, hasLength(before));
    final today = usd.firstWhere((m) => m['effectiveDate'] == '2026-12-05');
    expect(today['id'], same['id']);
    expect(today['rate'], 26000);
    expect(Finance(store).rateHistory('USD', 'VND').first.auto, isFalse);
  });
}
