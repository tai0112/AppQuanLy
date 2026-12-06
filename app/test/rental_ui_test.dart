// Nhà cho thuê — thao tác ghi (RentalActions) + giao diện: tạo nhà, nhập chỉ số thập phân, phiếu, thu tiền idempotent,
// sửa / huỷ phiếu, hoá đơn chia kỳ, quyết toán / mở lại, chuyển công tơ cũ, nhắc nhở + deep link, không tràn bố cục 360 dp.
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
import 'package:lht_money/data/notify_intent.dart';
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
    final dir = await Directory.systemTemp.createTemp('lht_rental_ui');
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
    store.put(E.accounts, {'id': 'acc', 'name': 'Tiền mặt', 'type': 1, 'currencyCode': 'VND', 'openingBalance': 0});
    store.put(E.accounts, {'id': 'usd', 'name': 'USD', 'type': 1, 'currencyCode': 'USD', 'openingBalance': 0});
    a = RentalActions(store);
  });

  /// Nhà mẫu: 1 tầng, công tơ điện 4.000 đ/kWh, 1 người thuê, số đầu 1.000 → số mới 1.807,8 (807,8 kWh = 3.231.200 đ).
  (RProperty, RPeriod, String meterId, String tenantId) seed({bool reading = true}) {
    final pid = a.createProperty(name: 'Nhà A', floorNames: ['Tầng 1'], fees: [RentalActions.starterFees().first]);
    final p = RProperty(store.get(E.rentalProperties, pid)!);
    final floor = store.all(E.rentalFloors).first['id'] as String;
    final meter = store.all(E.rentalMeters).first['id'] as String;
    final tid = store.put(E.rentalTenants, {'name': 'Chị Lan'})['id'] as String;
    store.put(E.rentalOccupancies, {
      'tenantId': tid,
      'propertyId': pid,
      'floorId': floor,
      'effectiveFrom': isoDay(DateTime(month.year, month.month - 2)),
      'headcount': 2,
    });
    a.saveReading(meterId: meter, day: month.subtract(const Duration(days: 1)), milli: 1000000);
    if (reading) a.saveReading(meterId: meter, day: monthEnd(month), milli: 1807800);
    final period = a.ensurePeriod(p, month);
    return (p, period, meter, tid);
  }

  test('RS-T001/T040: tạo nhà nhanh + mẫu phí sửa được; kỳ tất định không trùng', () {
    final pid = a.createProperty(name: 'Nhà B', floorNames: ['Tầng 1', 'Tầng 2', 'Tầng 3'], fees: RentalActions.starterFees());
    expect(store.all(E.rentalFloors).length, 3);
    expect(store.all(E.rentalMeters).length, 3);
    expect(store.all(E.rentalFeeTemplates).length, 5);
    final p = RProperty(store.get(E.rentalProperties, pid)!);
    final p1 = a.ensurePeriod(p, month);
    final p2 = a.ensurePeriod(p, DateTime(month.year, month.month, 15));
    expect(p1.id, p2.id);
    expect(store.all(E.rentalPeriods).length, 1);
  });

  test('RS-T066/T067/T069/T071/T072/T078: phát hành → thu tiền idempotent (cùng Id) → giao dịch thu thật + phân bổ', () {
    final (p, period, _, tid) = seed();
    final d = RentalData.of(store, p.id);
    final pv = previewPeriod(d, month);
    expect(pv.statements.single.total, 3231200);
    final s = a.issue(period, pv.statements.single);
    expect(s.status, RStatement.issued);
    expect(store.all(E.transactions), isEmpty, reason: 'phát hành không tạo giao dịch');
    final f = Finance(store);
    for (var i = 0; i < 3; i++) {
      a.recordPayment(
        f: f,
        property: p,
        period: period,
        targetType: RAllocation.toStatement,
        targetId: s.id,
        amount: 3000000,
        at: now,
        allocationId: 'al1',
        txId: 'tx1',
      );
    }
    expect(store.all(E.transactions).length, 1, reason: 'bấm lại không nhân đôi');
    expect(store.all(E.rentalAllocations).length, 1);
    final tx = store.get(E.transactions, 'tx1')!;
    expect(tx['type'], TxType.income);
    expect(tx['amount'], 3000000);
    expect(RentalData.of(store, p.id).paidTo(s.id), 3000000);
    // Tài khoản khác tiền tệ → chặn
    expect(
      () => a.recordPayment(
        f: f,
        property: p,
        period: period,
        targetType: RAllocation.toStatement,
        targetId: s.id,
        amount: 1,
        at: now,
        allocationId: 'al2',
        accountId: 'usd',
      ),
      throwsStateError,
    );
    // Liên kết vượt số tiền còn lại của giao dịch → chặn
    expect(
      () => a.recordPayment(
        f: f,
        property: p,
        period: period,
        targetType: RAllocation.toStatement,
        targetId: s.id,
        amount: 1,
        at: now,
        allocationId: 'al4',
        linkTxId: 'tx1',
      ),
      throwsStateError,
    );
    expect(tid, isNotEmpty);
  });

  test('RS-T046/T056/T075: sửa phiếu cần lý do + tăng phiên bản + lịch sử; huỷ giữ tiền đã nhận (thu thừa)', () {
    final (p, period, meter, _) = seed();
    var d = RentalData.of(store, p.id);
    final s = a.issue(period, previewPeriod(d, month).statements.single);
    expect(() => a.issue(period, previewPeriod(d, month).statements.single), throwsStateError, reason: 'không phát hành đè');
    // Sửa chỉ số → phiếu mới
    final r = store.all(E.rentalReadings).firstWhere((x) => RReading(x).valueMilli == 1807800);
    a.saveReading(meterId: meter, day: monthEnd(month), milli: 1810000, existingId: r['id'] as String);
    d = RentalData.of(store, p.id);
    final sp = previewPeriod(d, month).statements.single;
    expect(sp.total, 3240000);
    expect(() => a.revise(s, sp, reason: ' '), throwsArgumentError);
    final s2 = a.revise(s, sp, reason: 'Đọc nhầm số');
    expect(s2.revision, s.revision + 1);
    expect(s2.total, 3240000);
    expect(s2.history.last['reason'], 'Đọc nhầm số');
    expect(s2.history.last['from'], 3231200);
    a.recordPayment(
      f: Finance(store),
      property: p,
      period: period,
      targetType: RAllocation.toStatement,
      targetId: s2.id,
      amount: 1000000,
      at: now,
      allocationId: 'x1',
    );
    a.cancel(s2, reason: 'Người thuê chuyển đi');
    d = RentalData.of(store, p.id);
    expect(d.allocations.length, 1, reason: 'huỷ phiếu không xoá tiền đã nhận');
    final f = settlementOf(d, d.periods.single);
    expect(f.r, 1000000);
    expect(f.overpaid, 1000000);
  });

  test('RS-T049/T050/T065: hoá đơn nhiều kỳ chia đều không trùng; xác nhận 0 đ; quyết toán + mở lại', () {
    final (p, period, _, _) = seed();
    final ids = a.addBill(property: p, period: period, group: 1, amount: 1000001, months: 3);
    expect(ids.length, 3);
    final bills = store.all(E.rentalBills).map(RBill.new).toList();
    expect(bills.fold<int>(0, (s, b) => s + b.amount), 1000001);
    expect(bills.map((b) => b.periodId).toSet().length, 3);
    expect(() => a.addBill(property: p, period: period, group: 2, amount: 0), throwsArgumentError);
    a.addBill(property: p, period: period, group: 2, amount: 0, confirmedNone: true);
    var d = RentalData.of(store, p.id);
    a.issue(period, previewPeriod(d, month).statements.single);
    d = RentalData.of(store, p.id);
    final per = d.periods.firstWhere((x) => x.id == period.id);
    final fig = settlementOf(d, per);
    expect(fig.canSettle, isTrue);
    a.settle(per, fig, resolution: 1);
    d = RentalData.of(store, p.id);
    final settled = d.periods.firstWhere((x) => x.id == period.id);
    expect(settled.isSettled, isTrue);
    expect(cumulativeDiff(d).total, 3231200 - 333334);
    expect(() => a.reopen(settled, reason: ''), throwsArgumentError);
    a.reopen(settled, reason: 'Thiếu hoá đơn nước');
    d = RentalData.of(store, p.id);
    expect(d.periods.firstWhere((x) => x.id == period.id).isSettled, isFalse);
    expect(cumulativeDiff(d).total, 0, reason: 'kỳ mở lại không còn cộng lũy kế');
  });

  test('RS-T023/T039: đổi đơn giá từ kỳ sau không hồi tố', () {
    final (p, _, _, _) = seed();
    final fee = RFee(store.all(E.rentalFeeTemplates).first);
    final next = DateTime(month.year, month.month + 1);
    a.changeRate(fee, next, 4500 * 1000);
    final f2 = RFee(store.get(E.rentalFeeTemplates, fee.id)!);
    expect(f2.amountMilliFor(month), 4000 * 1000);
    expect(f2.amountMilliFor(next), 4500 * 1000);
    expect(p.id, isNotEmpty);
  });

  test('Đơn giá riêng theo tầng: tầng có giá riêng tính theo giá riêng, có lịch sử theo kỳ, không hồi tố', () {
    final (p, _, meter, _) = seed();
    final fee = RFee(store.all(E.rentalFeeTemplates).first);
    final next = DateTime(month.year, month.month + 1);
    // Từ tháng này tầng 1 giá 3.500 đ/kWh; tháng sau 3.800 — giá chung giữ 4.000
    a.changeRate(fee, month, 4000 * 1000, meterPrices: {meter: 3500 * 1000});
    var f2 = RFee(store.get(E.rentalFeeTemplates, fee.id)!);
    a.changeRate(f2, next, 4000 * 1000, meterPrices: {meter: 3800 * 1000});
    f2 = RFee(store.get(E.rentalFeeTemplates, fee.id)!);
    expect(f2.meterPriceFor(month, meter), 3500 * 1000);
    expect(f2.meterPriceFor(next, meter), 3800 * 1000);
    expect(f2.meterPriceFor(month, 'khac'), 4000 * 1000);
    final line = previewPeriod(RentalData.of(store, p.id), month).statements.single.lines.single;
    expect(line.amount, 2827300, reason: '807,8 × 3.500');
    expect(((line.detail['meters'] as List).single as Map)['unitPrice'], 3500);
    // Đổi giá chung từ tháng sau không làm mất giá riêng đang có
    a.changeRate(f2, next, 4200 * 1000);
    f2 = RFee(store.get(E.rentalFeeTemplates, fee.id)!);
    expect(f2.meterPriceFor(next, meter), 3800 * 1000);
    expect(f2.amountMilliFor(next), 4200 * 1000);
  });

  test('RS-T025/T073/T086: chuyển công tơ Tiền điện cũ — chạy lại không nhân bản, chỉ số nguyên → thập phân, ngừng công tơ cũ', () {
    final pid = a.createProperty(name: 'Nhà C', floorNames: ['Tầng 1'], electricMeters: false);
    final legacy = store.put(E.meters, {'name': 'Công tơ cũ', 'kind': 2, 'priceTableId': 't', 'initialIndex': 500});
    final id1 = a.importLegacyMeter(legacy: Meter(legacy), propertyId: pid, floorId: null, lastIndex: 1234, lastDate: month);
    final id2 = a.importLegacyMeter(legacy: Meter(legacy), propertyId: pid, floorId: null, lastIndex: 1234, lastDate: month);
    expect(id1, id2);
    expect(store.all(E.rentalMeters).length, 1);
    expect(RReading(store.all(E.rentalReadings).single).valueMilli, 1234000);
    expect(store.get(E.meters, legacy['id'] as String)!['isArchived'], isTrue);
  });

  test('RS-T095/T096: nhắc nhở id 990000–999999, nội dung không lộ tiền; payload rental: → deep link /rental', () {
    final (p, period, _, _) = seed();
    store.put(E.rentalProperties, {...p.m, 'readingDay': 28});
    final d = RentalData.of(store, p.id);
    a.issue(period, previewPeriod(d, month).statements.single, dueDate: now.add(const Duration(days: 3)));
    final rs = rentalReminders(store, now);
    expect(rs, isNotEmpty);
    for (final r in rs) {
      expect(r.id, inInclusiveRange(990000, 999999));
      expect(r.body.contains(RegExp(r'\d{1,3}\.\d{3}')), isFalse);
      expect(NotifyIntent.parse(r.payload), isA<RentalIntent>());
    }
    expect(NotifyIntent.parse('rental:../x'), isA<UnknownIntent>());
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

  Future<void> frames(WidgetTester t, [int n = 30]) async {
    for (var i = 0; i < n; i++) {
      await t.pump(const Duration(milliseconds: 16));
    }
  }

  testWidgets('RS-T088/T089: trang trống → nút tạo nhà; có dữ liệu → 4 tab, không tràn 360 dp', (t) async {
    t.view.physicalSize = const Size(360 * 3, 780 * 3);
    t.view.devicePixelRatio = 3;
    addTearDown(t.view.reset);
    await t.pumpWidget(app(const RentalPage()));
    await frames(t);
    expect(find.text('Tạo nhà cho thuê'), findsOneWidget);
    seed();
    await frames(t);
    expect(find.text('Kỳ thu'), findsOneWidget);
    for (final tab in ['Công tơ', 'Người thuê', 'Thống kê', 'Kỳ thu']) {
      await t.tap(find.text(tab));
      await frames(t);
      expect(t.takeException(), isNull, reason: tab);
    }
  });

  testWidgets('RS-T015/T093: trang kỳ — nhập "1810,5" (dấu phẩy) → tính lại ngay, nút lưu hiện, lưu ghi đúng phần nghìn', (t) async {
    t.view.physicalSize = const Size(360 * 3, 780 * 3);
    t.view.devicePixelRatio = 3;
    addTearDown(t.view.reset);
    final (p, period, meter, _) = seed();
    await t.pumpWidget(app(RentalPeriodPage(propertyId: p.id, periodId: period.id)));
    await frames(t);
    expect(find.text('807,8 kWh'), findsOneWidget);
    expect(find.text('3.231.200 đ'), findsWidgets);
    expect(find.text('Lưu chỉ số'), findsNothing);
    await t.enterText(find.widgetWithText(TextField, 'Số mới'), '1810,5');
    await frames(t);
    expect(find.text('810,5 kWh'), findsOneWidget);
    expect(find.text('3.242.000 đ'), findsWidgets);
    await t.tap(find.text('Lưu chỉ số'));
    await frames(t);
    final vals = store.all(E.rentalReadings).map(RReading.new).where((r) => r.meterId == meter).map((r) => r.valueMilli).toSet();
    expect(vals, containsAll([1000000, 1810500]));
    expect(vals.contains(1807800), isFalse, reason: 'sửa đúng bản đọc cũ, không thêm bản trùng');
    // Số không hợp lệ → báo lỗi tại ô, không lưu
    await t.enterText(find.widgetWithText(TextField, 'Số mới'), '1.810,5');
    await frames(t);
    expect(find.textContaining('mơ hồ'), findsWidgets);
    expect(t.takeException(), isNull);
  });
}
