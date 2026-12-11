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
    // Tab nội bộ V2: Tổng quan | Các kỳ | Quản lý | Báo cáo
    expect(find.text('Tổng quan'), findsOneWidget);
    expect(find.text('Tiến độ tháng này'), findsOneWidget);
    expect(find.textContaining('/5 hoàn tất'), findsOneWidget);
    expect(find.text('Chốt điện'), findsOneWidget);
    expect(find.text('Thu tiền'), findsOneWidget);
    expect(find.text('Hóa đơn'), findsOneWidget);
    await t.dragUntilVisible(find.text('Thông tin nhà'), find.byType(ListView).first, const Offset(0, -250));
    expect(find.text('Thông tin nhà'), findsOneWidget);
    await t.drag(find.byType(ListView).first, const Offset(0, 2000));
    await frames(t);
    expect(find.textContaining('Dự kiến'), findsWidgets, reason: 'chưa quyết toán → nhãn dự kiến');
    for (final tab in ['Các kỳ', 'Quản lý', 'Báo cáo', 'Tổng quan']) {
      await t.tap(find.text(tab).first);
      await frames(t);
      expect(t.takeException(), isNull, reason: tab);
    }
    await t.tap(find.text('Quản lý').first);
    await frames(t);
    for (final x in ['Nhà & tầng', 'Người thuê', 'Công tơ', 'Đơn giá & khoản phí']) {
      expect(find.text(x), findsOneWidget, reason: x);
    }
  });

  testWidgets('QUALITY: tổng quan + báo cáo không tràn ở 320 dp', (t) async {
    t.view.physicalSize = const Size(320 * 3, 640 * 3);
    t.view.devicePixelRatio = 3;
    addTearDown(t.view.reset);
    seed();
    await t.pumpWidget(app(const RentalPage()));
    await frames(t);
    expect(t.takeException(), isNull);
    await t.tap(find.text('Báo cáo').first);
    await frames(t);
    expect(t.takeException(), isNull);
  });

  testWidgets('RS-T015/T093: trang kỳ — nhập "1810,5" (dấu phẩy) → tính lại ngay, nút lưu hiện, lưu ghi đúng phần nghìn', (t) async {
    t.view.physicalSize = const Size(360 * 3, 780 * 3);
    t.view.devicePixelRatio = 3;
    addTearDown(t.view.reset);
    final (p, period, meter, _) = seed();
    await t.pumpWidget(app(RentalPeriodPage(propertyId: p.id, periodId: period.id)));
    await frames(t);
    expect(find.text('807,8 kWh × 4.000 đ (giá chung) = 3.231.200 đ'), findsOneWidget);
    expect(find.text('3.231.200 đ'), findsWidgets);
    expect(find.text('Lưu chỉ số (nháp)'), findsNothing);
    await t.enterText(find.widgetWithText(TextField, 'Số mới'), '1810,5');
    await frames(t);
    expect(find.text('810,5 kWh × 4.000 đ (giá chung) = 3.242.000 đ'), findsOneWidget, reason: 'LIVE: thành tiền hiện ngay khi gõ');
    expect(find.text('3.242.000 đ'), findsWidgets);
    await t.ensureVisible(find.text('Lưu chỉ số (nháp)'));
    await t.tap(find.text('Lưu chỉ số (nháp)'));
    await frames(t);
    final vals = store.all(E.rentalReadings).map(RReading.new).where((r) => r.meterId == meter).map((r) => r.valueMilli).toSet();
    expect(vals, containsAll([1000000, 1810500]));
    expect(vals.contains(1807800), isFalse, reason: 'sửa đúng bản đọc cũ, không thêm bản trùng');
    // Số không hợp lệ → báo lỗi tại ô, không lưu
    await t.drag(find.byType(ListView).first, const Offset(0, 3000));
    await frames(t);
    await t.enterText(find.widgetWithText(TextField, 'Số mới'), '1.810,5');
    await frames(t);
    expect(find.textContaining('mơ hồ'), findsWidgets);
    expect(t.takeException(), isNull);
  });

  testWidgets('STMT-UI: phiếu đã phát hành ở 320 dp — Thu tiền + Sao chép phiếu trải ngang, xác nhận gửi nằm ở menu ⋮, không tràn', (t) async {
    t.view.physicalSize = const Size(320 * 3, 780 * 3);
    t.view.devicePixelRatio = 3;
    addTearDown(t.view.reset);
    final (p, period, _, _) = seed();
    final s = a.issue(period, previewPeriod(RentalData.of(store, p.id), month).statements.single, dueDate: now.add(const Duration(days: 3)));
    await t.pumpWidget(app(RentalPeriodPage(propertyId: p.id, periodId: period.id)));
    await frames(t);
    await t.dragUntilVisible(find.text('Huỷ phiếu'), find.byType(ListView).first, const Offset(0, -250));
    await frames(t);
    expect(t.takeException(), isNull);
    final pay = t.getSize(find.widgetWithText(FilledButton, 'Thu tiền'));
    final copy = t.getSize(find.widgetWithText(OutlinedButton, 'Sao chép phiếu'));
    expect(pay.width, moreOrLessEquals(copy.width, epsilon: 0.5), reason: 'Thu tiền và Sao chép đều trải ngang');
    expect(find.text('Đánh dấu đã gửi'), findsNothing, reason: 'xác nhận gửi chuyển vào menu phụ');
    expect(find.text('Còn phải thu'), findsOneWidget);

    // Sao chép không tự xác nhận đã gửi
    await t.tap(find.widgetWithText(OutlinedButton, 'Sao chép phiếu'));
    await frames(t);
    expect(RStatement(store.get(E.rentalStatements, s.id)!).sentAt, isNull);

    // Menu ⋮ → Xác nhận đã gửi phiếu (kèm giải thích)
    await t.ensureVisible(find.byKey(ValueKey('sentMenu:${s.id}')));
    await frames(t);
    await t.tap(find.byKey(ValueKey('sentMenu:${s.id}')));
    await frames(t);
    expect(find.text('Dùng khi bạn đã tự gửi phiếu cho khách'), findsOneWidget);
    await t.tap(find.text('Xác nhận đã gửi phiếu'));
    await frames(t);
    expect(RStatement(store.get(E.rentalStatements, s.id)!).sentAt, isNotNull);
    expect(find.text('Đã gửi phiếu'), findsOneWidget, reason: 'chip trạng thái gửi');
    expect(find.textContaining('Phiếu đã gửi · xác nhận lúc'), findsOneWidget, reason: 'thời điểm gửi tách khỏi khối tiền');

    // Thu đủ → ưu tiên "Đã thu đủ"
    a.recordPayment(
      f: Finance(store),
      property: p,
      period: period,
      targetType: RAllocation.toStatement,
      targetId: s.id,
      amount: s.total,
      at: now,
      allocationId: 'al-full',
      txId: 'tx-full',
    );
    await frames(t);
    expect(find.text('Đã thu đủ'), findsWidgets);
    expect(find.text('Đã gửi phiếu'), findsNothing, reason: 'đã thu đủ thì chip ưu tiên trạng thái tiền');
    expect(find.textContaining('Phiếu đã gửi · xác nhận lúc'), findsOneWidget, reason: 'vẫn xem được thời điểm gửi');
    expect(find.widgetWithText(FilledButton, 'Thu tiền'), findsNothing);
    expect(t.takeException(), isNull);
  });

  group('SENT/PAY: xác nhận gửi phiếu độc lập với thu tiền', () {
    RStatement issued() {
      final (p, period, _, _) = seed();
      return a.issue(period, previewPeriod(RentalData.of(store, p.id), month).statements.single);
    }

    RProperty prop() => RProperty(store.all(E.rentalProperties).single);
    RPeriod per() => RPeriod(store.all(E.rentalPeriods).single);
    RStatement cur(String id) => RStatement(store.get(E.rentalStatements, id)!);
    RentalPeriodSummary sum() => summarizePeriod(RentalData.of(store, prop().id), per());
    void pay(String id, int amount, String tag, {String? link}) => a.recordPayment(
      f: Finance(store),
      property: prop(),
      period: per(),
      targetType: RAllocation.toStatement,
      targetId: id,
      amount: amount,
      at: now,
      allocationId: 'al-$tag',
      txId: link == null ? 'tx-$tag' : null,
      linkTxId: link,
    );

    test('SP01: thu trực tiếp khi chưa xác nhận gửi; thu một phần rồi thu đủ — không tự đánh dấu đã gửi', () {
      final s = issued();
      pay(s.id, 1000000, 'p1');
      expect(cur(s.id).sentAt, isNull);
      expect(sum().outstanding, s.total - 1000000);
      expect(sum().collectStep, RentalStep.partial);
      pay(s.id, s.total - 1000000, 'p2');
      expect(cur(s.id).sentAt, isNull, reason: 'đã thu không suy ra đã gửi');
      expect(sum().outstanding, 0);
      expect(sum().collectStep, RentalStep.done);
      expect(sum().statementsStep, RentalStep.done, reason: 'xác nhận gửi là tuỳ chọn, không chặn bước phiếu');
      expect(sum().sentCount, 0);
    });

    test('SP02: liên kết giao dịch thu cũ không đổi trạng thái gửi', () {
      final s = issued();
      store.put(E.transactions, {
        'id': 'old-tx',
        'type': TxType.income,
        'amount': s.total,
        'currencyCode': 'VND',
        'accountId': 'acc',
        'occurredAt': now.toIso8601String(),
      });
      pay(s.id, s.total, 'link', link: 'old-tx');
      expect(RentalData.of(store, prop().id).paidTo(s.id), s.total);
      expect(cur(s.id).sentAt, isNull);
      expect(store.all(E.transactions).length, 1, reason: 'không tạo giao dịch mới');
    });

    test('SP03: xác nhận / bỏ xác nhận chỉ đổi thông tin gửi — giữ số tiền, giao dịch, phân bổ; bấm lại không đổi mốc gửi', () {
      final s = issued();
      pay(s.id, 2000000, 'x');
      final allocs = store.all(E.rentalAllocations).map((x) => Map.of(x)).toList();
      final txs = store.all(E.transactions).map((x) => Map.of(x)).toList();
      a.markSent(s, channel: 'manual');
      final first = cur(s.id).sentAt;
      expect(first, isNotNull);
      expect(sum().sentCount, 1);
      a.markSent(s, channel: 'manual');
      expect(cur(s.id).sentAt, first, reason: 'xác nhận lại không đổi mốc');
      a.markSent(s, sent: false);
      expect(cur(s.id).sentAt, isNull);
      expect(cur(s.id).m['sentChannel'], isNull);
      expect(cur(s.id).total, s.total);
      expect(cur(s.id).revision, s.revision);
      expect(store.all(E.rentalAllocations), allocs);
      expect(store.all(E.transactions), txs);
      expect(RentalData.of(store, prop().id).paidTo(s.id), 2000000);
    });

    test('SP04: xác nhận gửi từ bản chụp cũ không ghi đè phiếu đã sửa (phiên bản mới giữ nguyên)', () {
      final s = issued();
      final sp = previewPeriod(RentalData.of(store, prop().id), month).statements.single;
      final s2 = a.revise(s, sp, reason: 'Sửa');
      a.markSent(s, channel: 'manual'); // s là bản chụp trước khi sửa
      expect(cur(s.id).revision, s2.revision);
      expect(cur(s.id).sentAt, isNotNull);
    });

    test('SP05: phiếu nháp / đã huỷ không xác nhận gửi được', () {
      final s = issued();
      a.cancel(s, reason: 'Nhầm');
      a.markSent(cur(s.id), channel: 'manual');
      expect(cur(s.id).sentAt, isNull);
    });
  });

  // ═══════════════════════ UX V2 ═══════════════════════

  test('RATE: parsePrice đọc giá kiểu Việt Nam — "4.000" là bốn nghìn, không phải 4', () {
    expect(parsePrice('4.000').milli, 4000000);
    expect(parsePrice('4000').milli, 4000000);
    expect(parsePrice('1.234.567').milli, 1234567000);
    expect(parsePrice('4000,5').milli, 4000500);
    expect(parsePrice('4.000,5').milli, 4000500);
    expect(parsePrice('3500.5').milli, 3500500, reason: 'một dấu chấm không theo nhóm 3 = thập phân');
    expect(parsePrice('4,000').error, isNotNull, reason: 'mơ hồ → báo lỗi, không đoán');
    expect(parsePrice('-4000').error, isNotNull);
    expect(parsePrice('abc').error, isNotNull);
    expect(parsePrice('').milli, isNull, reason: 'trống = chưa cấu hình, không phải 0');
    expect(parsePrice('').error, isNull);
    expect(parsePrice('0').milli, 0);
    expect(parseVnd('400.000'), 400000);
  });

  /// Bộ LIVE: 3 tầng, 4.000 đ/kWh, một người thuê nguyên căn, phí cố định 1.631.000.
  (RProperty, RPeriod, List<String> meters, String tenantId) live({double floor2Close = 1234.5}) {
    final pid = a.createProperty(name: 'Nhà LIVE', floorNames: ['Tầng 1', 'Tầng 2', 'Tầng 3'], fees: RentalActions.starterFees());
    final p = RProperty(store.get(E.rentalProperties, pid)!);
    final floors = (store.all(E.rentalFloors).where((f) => f['propertyId'] == pid).map(RFloor.new).toList()
      ..sort((x, y) => x.sortOrder.compareTo(y.sortOrder)));
    final meters = [for (final f in floors) store.all(E.rentalMeters).firstWhere((m) => m['floorId'] == f.id)['id'] as String];
    final tid = a.saveTenantWithFloors(
      tenantId: 'live-tenant',
      propertyId: pid,
      name: 'Anh Minh',
      floors: {for (final f in floors) f.id},
      from: DateTime(month.year, month.month - 1),
      headcount: 3,
    );
    final open = [4513.7, 1090.2, 874.2], close = [5342.7, floor2Close, 1021.2];
    for (var i = 0; i < 3; i++) {
      a.saveReading(meterId: meters[i], day: month.subtract(const Duration(days: 1)), milli: (open[i] * 1000).round());
      a.saveReading(meterId: meters[i], day: monthEnd(month), milli: (close[i] * 1000).round());
    }
    return (p, a.ensurePeriod(p, month), meters, tid);
  }

  test('LIVE01–10: 3 tầng × 4.000 đ — kWh × giá = tiền từng dòng, tổng 6.112.200; nhập nhầm 12345 → 50.554.200 + cảnh báo', () {
    final (p, _, meters, _) = live();
    var d = RentalData.of(store, p.id);
    var pv = previewPeriod(d, month);
    expect(pv.blockers, isEmpty);
    final money = {for (final u in pv.usages) u.meter.id: moneyOf(u.consumptionMilli, 4000000)};
    expect([for (final m in meters) pv.usages.firstWhere((u) => u.meter.id == m).consumptionMilli], [829000, 144300, 147000]);
    expect([for (final m in meters) money[m]], [3316000, 577200, 588000]);
    expect(pv.usages.fold<int>(0, (a, u) => a + u.consumptionMilli), 1120300);
    expect(pv.statements.single.total, 6112200);
    expect(pv.statements.single.lines.where((l) => l.group == 1).fold<int>(0, (a, l) => a + l.amount), 4481200);
    expect(usageAnomalies(d, month, pv.usages), isEmpty);
    // Nhập nhầm tầng 2 = 12345 (thiếu dấu phẩy)
    final r2 = store.all(E.rentalReadings).map(RReading.new).firstWhere((r) => r.meterId == meters[1] && r.valueMilli == 1234500);
    a.saveReading(meterId: meters[1], day: monthEnd(month), milli: 12345000, existingId: r2.id);
    d = RentalData.of(store, p.id);
    pv = previewPeriod(d, month);
    expect(moneyOf(pv.usages.firstWhere((u) => u.meter.id == meters[1]).consumptionMilli, 4000000), 45019200);
    expect(pv.statements.single.total, 50554200);
    final an = usageAnomalies(d, month, pv.usages);
    expect(an.keys, [meters[1]], reason: 'chỉ tầng 2 bị cảnh báo');
  });

  test('RATE: thiếu giá điện → chặn phát hành (không ra phiếu 0 đ); hai khoản điện → chặn tính trùng', () {
    final pid = a.createProperty(name: 'Nhà C', floorNames: ['Tầng 1'], fees: [RentalActions.starterFees()[1]]);
    final p = RProperty(store.get(E.rentalProperties, pid)!);
    final floor = store.all(E.rentalFloors).firstWhere((f) => f['propertyId'] == pid)['id'] as String;
    final meter = store.all(E.rentalMeters).firstWhere((m) => m['propertyId'] == pid)['id'] as String;
    a.saveTenantWithFloors(tenantId: 't-c', propertyId: pid, name: 'Chị Hoa', floors: {floor}, from: DateTime(month.year, month.month - 1));
    a.saveReading(meterId: meter, day: month.subtract(const Duration(days: 1)), milli: 100000);
    a.saveReading(meterId: meter, day: monthEnd(month), milli: 200000);
    var pv = previewPeriod(RentalData.of(store, pid), month);
    expect(pv.statements.single.blockers, contains(rentalMissingElectricPrice));
    store.put(E.rentalFeeTemplates, {
      ...RentalActions.electricFee(),
      'id': 'e1',
      'propertyId': pid,
      'startPeriod': isoDay(DateTime(month.year, month.month - 1)),
    });
    pv = previewPeriod(RentalData.of(store, pid), month);
    expect(pv.statements.single.blockers, isEmpty);
    expect(pv.statements.single.total, 400000 + 400000);
    store.put(E.rentalFeeTemplates, {
      ...RentalActions.electricFee(3500),
      'id': 'e2',
      'propertyId': pid,
      'startPeriod': isoDay(DateTime(month.year, month.month - 1)),
    });
    pv = previewPeriod(RentalData.of(store, pid), month);
    expect([...pv.blockers, ...pv.statements.single.blockers].any((b) => b.contains('không tính trùng')), isTrue);
    expect(p.name, 'Nhà C');
  });

  test('TENANT01–08: một lần lưu tạo người thuê + nhiều tầng; nguyên căn; trùng → không ghi gì; thử lại không nhân bản; sửa đóng/mở phạm vi', () {
    final pid = a.createProperty(name: 'Nhà T', floorNames: ['Tầng 1', 'Tầng 2', 'Tầng 3'], fees: RentalActions.starterFees());
    final fl = (store.all(E.rentalFloors).where((f) => f['propertyId'] == pid).map(RFloor.new).toList()..sort((x, y) => x.sortOrder.compareTo(y.sortOrder)))
        .map((f) => f.id)
        .toList();
    final from = DateTime(month.year, month.month - 2);
    List<ROccupancy> occ(String t) => store.all(E.rentalOccupancies).map(ROccupancy.new).where((o) => o.tenantId == t).toList();
    a.saveTenantWithFloors(tenantId: 'A', propertyId: pid, name: 'A', floors: {fl[0], fl[2]}, from: from, headcount: 4);
    expect(occ('A').map((o) => o.floorId).toSet(), {fl[0], fl[2]});
    expect(occ('A').every((o) => o.headcount == 4), isTrue);
    // Bấm lưu lần nữa (mạng chập chờn) → không thêm bản ghi
    a.saveTenantWithFloors(tenantId: 'A', propertyId: pid, name: 'A', floors: {fl[0], fl[2]}, from: from, headcount: 4);
    expect(occ('A').length, 2);
    expect(store.all(E.rentalTenants).where((t) => t['id'] == 'A').length, 1);
    // Số người không nhân theo số tầng
    final d = RentalData.of(store, pid);
    expect(d.tenantsIn(monthStart(month), monthEnd(month)).length, 1);
    // B muốn nguyên căn nhưng tầng 1 đã có A → lỗi, KHÔNG ghi gì (kể cả tầng 2 trống)
    final before = store.all(E.rentalOccupancies).length;
    expect(() => a.saveTenantWithFloors(tenantId: 'B', propertyId: pid, name: 'B', floors: {...fl}, from: from), throwsStateError);
    expect(store.all(E.rentalOccupancies).length, before);
    expect(store.get(E.rentalTenants, 'B'), isNull);
    // Sửa A từ tháng này: bỏ tầng 3, thêm tầng 2 → tầng 3 đóng ở ngày trước, tầng 2 mở từ tháng này
    a.saveTenantWithFloors(tenantId: 'A', propertyId: pid, name: 'A', floors: {fl[0], fl[1]}, from: month, headcount: 4);
    final o3 = occ('A').firstWhere((o) => o.floorId == fl[2]);
    expect(o3.to, month.subtract(const Duration(days: 1)), reason: 'đóng, giữ lịch sử');
    final o2 = occ('A').firstWhere((o) => o.floorId == fl[1]);
    expect(o2.from, month);
    expect(occ('A').firstWhere((o) => o.floorId == fl[0]).to, isNull);
  });

  test('SETTLE/REPORT: tổng hợp kỳ — chênh lệch dự kiến vs đã quyết toán, tiền đang giữ khi chưa trả hoá đơn điện', () {
    final (p, period, meters, tid) = live(floor2Close: 1090.2 + 13.5);
    var d = RentalData.of(store, p.id);
    var pv = previewPeriod(d, month);
    final elec = pv.usages.fold<int>(0, (a, u) => a + u.consumptionMilli);
    expect(elec, 989500);
    expect(moneyOf(elec, 4000000), 3958000);
    expect(pv.statements.single.total, 5589000);
    final s = a.issue(period, pv.statements.single);
    a.recordPayment(
      f: Finance(store),
      property: p,
      period: period,
      targetType: RAllocation.toStatement,
      targetId: s.id,
      amount: 5589000,
      at: now,
      allocationId: 'pay1',
    );
    final bills = {1: 3520000, 2: 400000, 3: 231000, 4: 400000, 5: 615000};
    for (final e in bills.entries) {
      final id = a.addBill(property: p, period: period, group: e.key, amount: e.value).single;
      if (e.key != 1) {
        a.recordPayment(
          f: Finance(store),
          property: p,
          period: period,
          targetType: RAllocation.toBill,
          targetId: id,
          amount: e.value,
          at: now,
          allocationId: 'b${e.key}',
        );
      }
    }
    d = RentalData.of(store, p.id);
    var sum = summarizePeriod(d, d.periods.single);
    expect(sum.cost, 5166000);
    expect(sum.projectedDiff, 423000);
    expect(sum.settledDiff, isNull, reason: 'chưa quyết toán → chỉ có dự kiến');
    expect(sum.receivedTotal, 5589000);
    expect(sum.paidOut, 1646000);
    expect(sum.cashHeld, 3943000, reason: 'tiền đang giữ = thực thu − thực chi, không phải lãi');
    expect(sum.outstanding, 0);
    expect(sum.collectStep, RentalStep.done);
    expect(sum.billsStep, RentalStep.partial, reason: 'hoá đơn điện chưa trả');
    expect(sum.settleStep, RentalStep.todo);
    a.settle(d.periods.single, sum.figures, resolution: 1);
    d = RentalData.of(store, p.id);
    sum = summarizePeriod(d, d.periods.single);
    expect(sum.settledDiff, 423000);
    final rows = rentalReport([d], month, months: 6)['VND']!;
    expect(rows.length, 6);
    expect(rows.where((r) => r.empty).length, 5, reason: 'tháng chưa có kỳ để trống, không thành 0');
    expect(rows.last.settledDiff, 423000);
    expect(rows.last.cashHeld, 3943000);
    expect(tenantDebts(d, now), isEmpty);
    expect(meters.length, 3);
    expect(tid, 'live-tenant');
  });

  testWidgets('HOME01: khối trang chủ không hiện gì khi chưa có nhà; có nhà → hiện', (t) async {
    await t.pumpWidget(app(const Scaffold(body: SingleChildScrollView(child: RentalHomeBlock()))));
    await frames(t, 5);
    expect(find.text('Nhà cho thuê'), findsNothing);
    seed();
    await frames(t, 5);
    expect(find.text('Nhà cho thuê'), findsOneWidget);
    expect(find.text('Còn phải thu'), findsOneWidget);
  });

  testWidgets('METER: trang công tơ — giá áp dụng + nguồn giá, nút Nhập chỉ số, lịch sử phẳng', (t) async {
    t.view.physicalSize = const Size(360 * 3, 780 * 3);
    t.view.devicePixelRatio = 3;
    addTearDown(t.view.reset);
    seed();
    await t.pumpWidget(app(const RentalPage()));
    await frames(t);
    await t.tap(find.text('Quản lý').first);
    await frames(t);
    await t.tap(find.text('Công tơ'));
    await frames(t);
    expect(find.text('Giá điện chung (1 số)'), findsOneWidget);
    await t.tap(find.textContaining('Gần nhất'));
    await frames(t);
    expect(find.text('Nhập chỉ số'), findsOneWidget);
    expect(find.text('Theo giá chung (Tiền điện)'), findsOneWidget);
    expect(find.text('1807,8 kWh'), findsWidgets);
    expect(find.textContaining('+807,8'), findsOneWidget);
    expect(t.takeException(), isNull);
  });

  testWidgets('TENANT: form nhiều tầng — Chọn nguyên căn, tóm tắt N tầng · M công tơ', (t) async {
    t.view.physicalSize = const Size(360 * 3, 780 * 3);
    t.view.devicePixelRatio = 3;
    addTearDown(t.view.reset);
    a.createProperty(name: 'Nhà F', floorNames: ['Tầng 1', 'Tầng 2', 'Tầng 3'], fees: RentalActions.starterFees());
    await t.pumpWidget(app(const RentalPage()));
    await frames(t);
    await t.tap(find.text('Quản lý').first);
    await frames(t);
    await t.tap(find.text('Người thuê'));
    await frames(t);
    await t.tap(find.text('Thêm người thuê'));
    await frames(t);
    await t.enterText(find.widgetWithText(TextField, 'Tên người thuê'), 'Anh Tuấn');
    await t.tap(find.text('Chọn nguyên căn'));
    await frames(t);
    expect(find.text('3 tầng · 3 công tơ tính tiền'), findsOneWidget);
    expect(find.text('Lưu · 3 tầng'), findsOneWidget);
    expect(t.takeException(), isNull);
  });
}
