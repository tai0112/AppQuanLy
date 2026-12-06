// Nhà cho thuê — Đơn giá & khoản phí: xoá khoản chưa có lịch sử, chặn xoá khoản đã vào phiếu phát hành (đề nghị ngừng),
// sửa tháng bắt đầu áp dụng sau khi tạo, dời / bỏ mốc đổi giá.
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
import 'package:lht_money/data/models.dart';
import 'package:lht_money/data/rental.dart';
import 'package:lht_money/data/rental_actions.dart';
import 'package:lht_money/features/rental.dart';
import 'package:lht_money/providers.dart';

void main() {
  late LocalStore store;
  late RentalActions a;
  late String filesDir;
  final now = DateTime.now();
  final month = DateTime(now.year, now.month);

  setUpAll(() async {
    await initializeDateFormatting('vi');
    final dir = await Directory.systemTemp.createTemp('lht_rental_fee');
    Hive.init(dir.path);
    filesDir = '${dir.path}/f';
  });

  setUp(() async {
    store = LocalStore();
    await store.initForTest(filesDir: filesDir);
    services = Services.forTest(store);
    for (final entity in [...rentalTables, E.accounts, E.categories, E.meters, E.rentalProperties]) {
      for (final rec in store.all(entity, includeDeleted: true).toList()) {
        store.discardLocal(entity, rec['id'] as String);
      }
    }
    store.setMeta('rental.property', null);
    store.put(E.appSettings, {'baseCurrencyCode': 'VND', 'financeMonthStartDay': 1, 'firstDayOfWeek': 1});
    store.put(E.currencies, {'code': 'VND', 'name': 'VND', 'symbol': '₫', 'decimals': 0, 'symbolPosition': 1, 'isBase': true});
    a = RentalActions(store);
  });

  /// Nhà 1 tầng, tiền điện 4.000 đ/kWh + tiền nước cố định, 1 người thuê, đủ chỉ số kỳ này.
  (RProperty, RPeriod) seed() {
    final pid = a.createProperty(name: 'Nhà A', floorNames: ['Tầng 1'], fees: RentalActions.starterFees().take(2).toList());
    final p = RProperty(store.get(E.rentalProperties, pid)!);
    final floor = store.all(E.rentalFloors).first['id'] as String;
    final meter = store.all(E.rentalMeters).first['id'] as String;
    final tid = store.put(E.rentalTenants, {'name': 'Chị Lan'})['id'] as String;
    store.put(E.rentalOccupancies, {
      'tenantId': tid,
      'propertyId': pid,
      'floorId': floor,
      'effectiveFrom': isoDay(DateTime(month.year, month.month - 2)),
      'headcount': 1,
    });
    a.saveReading(meterId: meter, day: month.subtract(const Duration(days: 1)), milli: 1000000);
    a.saveReading(meterId: meter, day: monthEnd(month), milli: 1100000);
    return (p, a.ensurePeriod(p, month));
  }

  RFee fee(String name) => RFee(store.all(E.rentalFeeTemplates).firstWhere((f) => f['name'] == name));

  test('FEE01 khoản chưa vào phiếu phát hành nào → xoá hẳn được', () {
    seed();
    final water = fee('Tiền nước');
    expect(a.feeUsage(water).issuedMonths, isEmpty);
    a.deleteFee(water);
    expect(store.get(E.rentalFeeTemplates, water.id), isNull);
  });

  test('FEE02 khoản đã vào phiếu phát hành → không xoá được, ngừng áp dụng thì phiếu cũ giữ nguyên', () {
    final (p, period) = seed();
    final s = a.issue(period, previewPeriod(RentalData.of(store, p.id), month).statements.single);
    final water = fee('Tiền nước');
    expect(a.feeUsage(water).issuedMonths, [month]);
    expect(() => a.deleteFee(water), throwsStateError);
    a.archive(E.rentalFeeTemplates, water.id);
    expect(RStatement(store.get(E.rentalStatements, s.id)!).lines.any((l) => l.templateId == water.id), isTrue);
  });

  test('FEE03 khoản đang là cơ sở của khoản phần trăm → không xoá được', () {
    final (p, _) = seed();
    final water = fee('Tiền nước');
    store.put(E.rentalFeeTemplates, {
      'propertyId': p.id,
      'name': 'Phí quản lý',
      'feeGroup': 9,
      'method': RFee.percent,
      'amount': 10,
      'allocation': RFee.perTenant,
      'startPeriod': isoDay(month),
      'cycleMonths': 1,
      'percentBaseJson': '["${water.id}"]',
    });
    expect(a.feeUsage(water).percentOf, ['Phí quản lý']);
    expect(() => a.deleteFee(water), throwsStateError);
  });

  test('FEE04 sửa tháng bắt đầu sau khi tạo: mốc giá đầu đi theo; không muộn hơn kỳ đã phát hành', () {
    final (p, period) = seed();
    final elec = fee('Tiền điện');
    final next = DateTime(month.year, month.month + 1);
    // Đổi giá từ tháng sau → có 2 mốc; dời bắt đầu về 3 tháng trước → mốc đầu dời theo, giá giữ nguyên
    a.changeRate(elec, next, 4500000);
    final early = DateTime(month.year, month.month - 3);
    a.setFeeStart(fee('Tiền điện'), early);
    final e2 = fee('Tiền điện');
    expect(monthKey(e2.start), monthKey(early));
    expect(e2.rateHistoryRaw.first['from'], monthKey(early));
    expect(e2.amountMilliFor(month), 4000000);
    expect(e2.amountMilliFor(next), 4500000);
    // Dời bắt đầu qua mốc đổi giá → mốc trước bị gộp, giá tại tháng bắt đầu mới là giá mới
    a.setFeeStart(e2, DateTime(next.year, next.month + 1));
    final e3 = fee('Tiền điện');
    expect(e3.rateHistoryRaw.length, 1);
    expect(e3.amountMilliFor(DateTime(next.year, next.month + 1)), 4500000);
    // Đã phát hành phiếu tháng này → không được bắt đầu sau tháng này
    a.setFeeStart(e3, early);
    a.issue(period, previewPeriod(RentalData.of(store, p.id), month).statements.single);
    expect(() => a.setFeeStart(fee('Tiền điện'), next), throwsStateError);
    a.setFeeStart(fee('Tiền điện'), month); // đúng kỳ đã phát hành: được
  });

  test('FEE05 dời / bỏ mốc đổi giá', () {
    seed();
    final next = DateTime(month.year, month.month + 1);
    a.changeRate(fee('Tiền điện'), next, 4500000);
    final later = DateTime(month.year, month.month + 3);
    a.moveRate(fee('Tiền điện'), monthKey(next), later);
    expect(fee('Tiền điện').amountMilliFor(next), 4000000);
    expect(fee('Tiền điện').amountMilliFor(later), 4500000);
    expect(() => a.moveRate(fee('Tiền điện'), monthKey(later), DateTime(month.year - 5)), throwsStateError, reason: 'trước tháng bắt đầu');
    expect(() => a.removeRate(fee('Tiền điện'), fee('Tiền điện').rateHistoryRaw.first['from'] as String), throwsStateError, reason: 'giá ban đầu');
    a.removeRate(fee('Tiền điện'), monthKey(later));
    expect(fee('Tiền điện').amountMilliFor(later), 4000000);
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

  testWidgets('FEE06 giao diện: menu ⋯ → Xoá khoản chưa dùng; khoản đã ngừng nằm mục riêng; form sửa có tháng áp dụng + nút xoá', (t) async {
    t.view.physicalSize = const Size(360 * 3, 780 * 3);
    t.view.devicePixelRatio = 3;
    addTearDown(t.view.reset);
    final (p, _) = seed();
    a.archive(E.rentalFeeTemplates, fee('Tiền điện').id);
    await t.pumpWidget(app(RentalSettingsPage(propertyId: p.id, section: 'fees')));
    await frames(t);
    expect(find.text('Đã ngừng áp dụng'), findsOneWidget);
    // Form sửa: tháng áp dụng chỉnh được + nút xoá
    await t.tap(find.text('Tiền nước'));
    await frames(t);
    expect(find.textContaining('Áp dụng từ'), findsOneWidget);
    expect(find.text('Xoá khoản phí'), findsOneWidget);
    Navigator.of(t.element(find.textContaining('Áp dụng từ'))).pop();
    await frames(t);
    // Xoá qua menu ⋯ của dòng "Tiền nước"
    await t.tap(find.descendant(of: find.widgetWithText(ListTile, 'Tiền nước'), matching: find.byType(PopupMenuButton<String>)));
    await frames(t);
    await t.tap(find.text('Xoá').last);
    await frames(t);
    await t.tap(find.widgetWithText(FilledButton, 'Xoá'));
    await frames(t);
    expect(find.text('Tiền nước'), findsNothing);
    expect(store.all(E.rentalFeeTemplates).where((f) => f['name'] == 'Tiền nước'), isEmpty);
  });
}
