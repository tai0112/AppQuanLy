// V5 Nhà cho thuê — ER13 xoá / huỷ kỳ theo phụ thuộc, ER15 cảnh báo có hành động (RentalIssue → đúng màn sửa),
// ER14 thiết lập nhanh không tạo trùng, ER16 báo cáo bỏ kỳ đã huỷ.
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
    final dir = await Directory.systemTemp.createTemp('lht_v5_rental');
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
    store.setMeta('rental.setupDraft', null);
    store.put(E.appSettings, {'baseCurrencyCode': 'VND', 'financeMonthStartDay': 1, 'firstDayOfWeek': 1});
    store.put(E.currencies, {'code': 'VND', 'name': 'VND', 'symbol': '₫', 'decimals': 0, 'symbolPosition': 1, 'isBase': true});
    store.put(E.accounts, {'id': 'acc', 'name': 'Tiền mặt', 'type': 1, 'currencyCode': 'VND', 'openingBalance': 0});
    a = RentalActions(store);
  });

  /// 1 tầng, công tơ điện ([price] null = chưa có giá điện), 1 người thuê; số đầu 1.000 → số mới 1.807,8 nếu [reading].
  (RProperty, RPeriod, String meterId, String tenantId) seed({bool reading = true, bool price = true}) {
    final pid = a.createProperty(name: 'Nhà A', floorNames: ['Tầng 1'], fees: price ? [RentalActions.starterFees().first] : const []);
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

  RPeriod fresh(String id) => RPeriod(store.get(E.rentalPeriods, id)!);

  group('ER13 phụ thuộc kỳ', () {
    test('R22/R23/R25: kỳ nháp → xoá kỳ + phiếu nháp + hoá đơn chưa trả, giữ chỉ số; chỉ đẩy tombstone kỳ', () {
      final (p, period, meter, _) = seed();
      var d = RentalData.of(store, p.id);
      a.saveDraft(period, previewPeriod(d, month).statements.single);
      a.addBill(property: p, period: period, group: 2, amount: 400000);
      d = RentalData.of(store, p.id);
      final deps = periodDependencies(d, fresh(period.id));
      expect(deps.removal, PeriodRemoval.deleteDraft);
      expect(deps.drafts.length, 1);
      expect(deps.bills.length, 1);
      expect(deps.dependentCount, 2);
      final readings = store.all(E.rentalReadings).length;
      expect(a.deletePeriod(fresh(period.id)), 2);
      d = RentalData.of(store, p.id);
      expect(d.periods, isEmpty, reason: 'biến mất khỏi danh sách');
      expect(rentalReport([d], month).values.first.last.items, isEmpty, reason: 'biến mất khỏi báo cáo');
      expect(store.all(E.rentalReadings).length, readings, reason: 'giữ chỉ số dùng chung');
      expect(store.all(E.rentalStatements), isEmpty);
      expect(store.all(E.rentalBills), isEmpty);
      final dirty = store.dirtyRecords().where((r) => r.entity == E.rentalStatements || r.entity == E.rentalBills);
      expect(dirty, isEmpty, reason: 'máy chủ xoá theo kỳ trong cùng lần lưu (nguyên tử) — không đẩy riêng');
      final tomb = store.all(E.rentalPeriods, includeDeleted: true).single;
      expect(tomb['deletedAt'], isNotNull);
      expect(tomb['revision'], 1, reason: 'phiên bản tăng để máy chủ phát hiện xung đột');
      expect(meter, isNotEmpty);
      // R34: bấm lại → idempotent
      expect(a.deletePeriod(period), 0);
    });

    test('R33: tạo lại cùng tháng → cùng Id, phiên bản > tombstone, phiếu thế hệ mới không trùng Id phiếu cũ', () {
      final (p, period, _, tid) = seed();
      final oldSid = rentalStatementIdFor(period, tid);
      a.saveDraft(period, previewPeriod(RentalData.of(store, p.id), month).statements.single);
      a.deletePeriod(fresh(period.id));
      final again = a.ensurePeriod(p, month);
      expect(again.id, period.id);
      expect(again.revision, 2);
      expect(again.generation, 1);
      expect(store.all(E.rentalPeriods).length, 1);
      final newSid = rentalStatementIdFor(again, tid);
      expect(newSid, isNot(oldSid), reason: 'không tái dùng / hồi sinh phiếu đã xoá');
      expect(RentalData.of(store, p.id).statementsOf(again.id), isEmpty);
    });

    test('R26/R27/R28/R29/R30: phát hành → huỷ; đã thu → chặn; quyết toán → khoá; nợ chuyển kỳ → chặn', () {
      final (p, period, _, _) = seed();
      var d = RentalData.of(store, p.id);
      final s = a.issue(period, previewPeriod(d, month).statements.single);
      d = RentalData.of(store, p.id);
      expect(periodDependencies(d, fresh(period.id)).removal, PeriodRemoval.cancel);
      expect(() => a.deletePeriod(fresh(period.id)), throwsStateError, reason: 'không xoá cứng kỳ đã phát hành');
      // Đã nhận tiền → chặn, giao dịch thật giữ nguyên
      a.recordPayment(
        f: Finance(store),
        property: p,
        period: fresh(period.id),
        targetType: RAllocation.toStatement,
        targetId: s.id,
        amount: 1000,
        at: now,
        allocationId: 'al1',
        txId: 'tx1',
      );
      d = RentalData.of(store, p.id);
      final deps = periodDependencies(d, fresh(period.id));
      expect(deps.removal, PeriodRemoval.blocked);
      expect(deps.allocations.single.id, 'al1');
      expect(() => a.cancelPeriod(fresh(period.id), reason: 'x'), throwsStateError);
      // Gỡ liên kết → giao dịch còn, kỳ quay về huỷ được
      a.unlink(deps.allocations.single);
      expect(store.get(E.transactions, 'tx1'), isNotNull);
      d = RentalData.of(store, p.id);
      expect(periodDependencies(d, fresh(period.id)).removal, PeriodRemoval.cancel);
      // Quyết toán → khoá (đủ hoá đơn: xác nhận không phát sinh)
      a.addBill(property: p, period: fresh(period.id), group: 1, amount: 0, confirmedNone: true);
      d = RentalData.of(store, p.id);
      a.settle(fresh(period.id), settlementOf(d, fresh(period.id)), resolution: 3);
      d = RentalData.of(store, p.id);
      expect(periodDependencies(d, fresh(period.id)).removal, PeriodRemoval.locked);
      // Kỳ sau nhận chênh lệch chuyển sang → chặn xoá
      final next = a.ensurePeriod(p, DateTime(month.year, month.month + 1));
      d = RentalData.of(store, p.id);
      final nd = periodDependencies(d, fresh(next.id));
      expect(nd.removal, PeriodRemoval.blocked);
      expect(nd.carryFrom?.id, period.id);
    });

    test('R26/R36: huỷ kỳ → phiếu huỷ có lý do + lịch sử, kỳ trạng thái huỷ, báo cáo / lũy kế không tính; mở lại → thế hệ mới', () {
      final (p, period, _, tid) = seed();
      var d = RentalData.of(store, p.id);
      final s = a.issue(period, previewPeriod(d, month).statements.single);
      expect(() => a.cancelPeriod(fresh(period.id), reason: ' '), throwsArgumentError);
      a.cancelPeriod(fresh(period.id), reason: 'Lập nhầm tháng');
      d = RentalData.of(store, p.id);
      final per = d.periods.single;
      expect(per.isCancelled, isTrue);
      expect(per.revision, 1);
      final st = RStatement(store.get(E.rentalStatements, s.id)!);
      expect(st.status, RStatement.cancelled);
      expect(st.history.last['reason'], 'Lập nhầm tháng');
      expect(rentalReport([d], month).values.first.last.items, isEmpty);
      expect(cumulativeDiff(d).unsettled, isEmpty);
      expect(periodDependencies(d, per).removal, PeriodRemoval.locked);
      a.reopen(per, reason: 'Lập lại phiếu');
      final re = fresh(period.id);
      expect(re.generation, 1);
      expect(rentalStatementIdFor(re, tid), isNot(s.id), reason: 'phiếu huỷ giữ nguyên làm lịch sử');
    });
  });

  group('ER15 cảnh báo có cấu trúc', () {
    test('thiếu giá điện / thiếu chỉ số / nhập tay → mã + hành động + đối tượng, không cần đọc chữ', () {
      final (p, period, meter, tid) = seed(reading: false, price: false);
      final d = RentalData.of(store, p.id);
      final pv = previewPeriod(d, month);
      final codes = {for (final i in pv.statements.single.issues) i.code: i};
      expect(codes['missing_electric_price']?.action, RentalIssueAction.setElectricPrice);
      expect(codes['missing_electric_price']?.isBlocker, isTrue);
      // Có giá nhưng thiếu số mới → focus đúng công tơ
      a.createProperty(name: 'x', floorNames: const []);
      store.put(E.rentalFeeTemplates, {'id': 'fe', 'propertyId': p.id, 'startPeriod': isoDay(month), 'cycleMonths': 1, ...RentalActions.electricFee()});
      final pv2 = previewPeriod(RentalData.of(store, p.id), month);
      final miss = pv2.statements.single.issues.firstWhere((i) => i.code == 'reading_missing');
      expect(miss.action, RentalIssueAction.enterReading);
      expect(miss.meterId, meter);
      expect(miss.tenantId, tid);
      // Tổng hợp kỳ: gộp trùng, lỗi chặn trước
      final all = periodIssues(RentalData.of(store, p.id), fresh(period.id), pv2);
      expect(all.where((i) => i.key == miss.key).length, 1);
      expect(all.first.isBlocker, isTrue);
      // Tương thích: chuỗi blockers cũ vẫn còn
      expect(pv2.statements.single.blockers, isNotEmpty);
    });
  });

  // ═══════════════════════ Giao diện ═══════════════════════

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

  void noErr(WidgetTester t) {
    final e = t.takeException();
    expect(e, isNull, reason: e is FlutterError ? e.toStringDeep() : '$e');
  }

  void phone(WidgetTester t) {
    t.view.physicalSize = const Size(360 * 3, 780 * 3);
    t.view.devicePixelRatio = 3;
    addTearDown(t.view.reset);
  }

  Future<void> openPeriods(WidgetTester t) async {
    await t.pumpWidget(app(const RentalPage()));
    await frames(t);
    await t.tap(find.text('Các kỳ').first);
    await frames(t);
  }

  testWidgets('R22/R23/R24: ⋯ → Xóa kỳ nháp → xem trước phụ thuộc; Giữ kỳ không đổi gì; Xóa kỳ → biến mất', (t) async {
    phone(t);
    final (p, period, _, _) = seed();
    a.saveDraft(period, previewPeriod(RentalData.of(store, p.id), month).statements.single);
    await openPeriods(t);
    final menu = find.descendant(of: find.byKey(ValueKey('period:${period.id}')), matching: find.byTooltip('Thao tác kỳ'));
    await t.tap(menu);
    await frames(t);
    expect(find.text('Hủy kỳ/phiếu'), findsNothing);
    await t.tap(find.text('Xóa kỳ nháp'));
    await frames(t);
    expect(find.textContaining('1 phiếu nháp'), findsOneWidget);
    expect(find.textContaining('chỉ số công tơ'), findsOneWidget);
    await t.tap(find.text('Giữ kỳ'));
    await frames(t);
    expect(store.get(E.rentalPeriods, period.id), isNotNull, reason: 'R24: huỷ thao tác → không đổi');
    expect(store.all(E.rentalStatements).length, 1);
    await t.tap(menu);
    await frames(t);
    await t.tap(find.text('Xóa kỳ nháp'));
    await frames(t);
    await t.tap(find.text('Xóa kỳ'));
    await frames(t);
    expect(store.get(E.rentalPeriods, period.id), isNull);
    expect(find.byKey(ValueKey('period:${period.id}')), findsNothing);
    noErr(t);
  });

  testWidgets('R27: kỳ đã thu tiền → không có "Xóa kỳ nháp", xem lý do + gỡ liên kết (giao dịch giữ nguyên)', (t) async {
    phone(t);
    final (p, period, _, _) = seed();
    final s = a.issue(period, previewPeriod(RentalData.of(store, p.id), month).statements.single);
    a.recordPayment(
      f: Finance(store),
      property: p,
      period: period,
      targetType: RAllocation.toStatement,
      targetId: s.id,
      amount: 5000,
      at: now,
      allocationId: 'al1',
      txId: 'tx1',
    );
    await openPeriods(t);
    await t.tap(find.byTooltip('Thao tác kỳ').first);
    await frames(t);
    expect(find.text('Xóa kỳ nháp'), findsNothing);
    expect(find.text('Hủy kỳ/phiếu'), findsNothing);
    await t.tap(find.text('Vì sao không xóa được?'));
    await frames(t);
    expect(find.textContaining('Tiền đã thu'), findsOneWidget);
    await t.tap(find.text('Gỡ liên kết'));
    await frames(t);
    await t.tap(find.text('Đồng ý'));
    await frames(t);
    expect(store.all(E.rentalAllocations), isEmpty);
    expect(store.get(E.transactions, 'tx1'), isNotNull, reason: 'R28: giao dịch thật giữ nguyên');
    expect(find.text('Hủy kỳ/phiếu'), findsOneWidget, reason: 'gỡ hết tiền → chuyển sang huỷ được');
    noErr(t);
  });

  testWidgets('R26: kỳ phát hành chưa thu → Hủy kỳ/phiếu có lý do, giữ phiếu đã huỷ', (t) async {
    phone(t);
    final (p, period, _, _) = seed();
    final s = a.issue(period, previewPeriod(RentalData.of(store, p.id), month).statements.single);
    await t.pumpWidget(app(RentalPeriodPage(propertyId: p.id, periodId: period.id)));
    await frames(t);
    await t.tap(find.byTooltip('Thao tác kỳ'));
    await frames(t);
    expect(find.text('Xóa kỳ nháp'), findsNothing);
    await t.tap(find.text('Hủy kỳ/phiếu'));
    await frames(t);
    await t.enterText(find.byType(TextField).last, 'Tạo nhầm');
    await frames(t);
    await t.tap(find.widgetWithText(FilledButton, 'Hủy kỳ'));
    await frames(t);
    expect(fresh(period.id).isCancelled, isTrue);
    expect(RStatement(store.get(E.rentalStatements, s.id)!).status, RStatement.cancelled);
    expect(find.textContaining('Kỳ đã hủy'), findsWidgets);
    noErr(t);
  });

  testWidgets('R15/R08: thiếu giá điện → thẻ cảnh báo → "Cập nhật ngay" mở đúng form giá điện (không phiếu 0 giả)', (t) async {
    phone(t);
    final (p, period, _, _) = seed(price: false);
    await t.pumpWidget(app(RentalPeriodPage(propertyId: p.id, periodId: period.id)));
    await frames(t);
    expect(find.text(rentalMissingElectricPrice), findsWidgets);
    expect(find.text('Phát hành'), findsOneWidget);
    expect(t.widget<FilledButton>(find.widgetWithText(FilledButton, 'Phát hành')).onPressed, isNull, reason: 'chặn phát hành');
    await t.ensureVisible(find.text('Cập nhật ngay').first);
    await t.tap(find.text('Cập nhật ngay').first);
    await frames(t);
    expect(find.text('Mẫu phí mới'), findsOneWidget);
    expect(find.text('Tiền điện'), findsWidgets, reason: 'điền sẵn tiền điện theo công tơ');
    noErr(t);
  });

  testWidgets('R14/R19/R20: thiếu chỉ số → CTA focus đúng ô của công tơ; nhập xong cảnh báo tự biến mất', (t) async {
    phone(t);
    final (p, period, meter, _) = seed(reading: false);
    await t.pumpWidget(app(RentalPeriodPage(propertyId: p.id, periodId: period.id)));
    await frames(t);
    expect(find.textContaining('Chưa nhập chỉ số mới'), findsWidgets);
    await t.ensureVisible(find.text('Cập nhật ngay').first);
    await t.tap(find.text('Cập nhật ngay').first);
    await frames(t, 60);
    final field = t.widget<TextField>(find.widgetWithText(TextField, 'Số mới'));
    expect(field.focusNode?.hasFocus, isTrue, reason: 'focus đúng ô số mới của công tơ $meter');
    await t.enterText(find.widgetWithText(TextField, 'Số mới'), '1807,8');
    await frames(t);
    expect(find.text('Cập nhật ngay'), findsNothing, reason: 'tính lại ngay → cảnh báo hết');
    noErr(t);
  });

  testWidgets('R01/R02: thiết lập nhanh 3 tầng, bỏ qua giá điện → đúng tầng / công tơ, không phí 0 đ; bấm lại không trùng', (t) async {
    phone(t);
    await t.pumpWidget(app(const RentalPage()));
    await frames(t);
    await t.tap(find.text('Tạo nhà cho thuê'));
    await frames(t);
    // Bỏ trống tên → lỗi tại ô, không sang bước
    await t.tap(find.text('Tiếp'));
    await frames(t);
    expect(find.text('Cần nhập tên nhà'), findsOneWidget);
    await t.enterText(find.byType(TextField).first, 'Nhà Lê Lợi');
    await t.tap(find.text('Tiếp'));
    await frames(t);
    await t.tap(find.text('Tiếp')); // công tơ: mặc định mỗi tầng một
    await frames(t);
    await t.tap(find.text('Bỏ qua')); // giá điện
    await frames(t);
    await t.tap(find.text('Bỏ qua')); // khoản phí
    await frames(t);
    expect(find.byKey(const ValueKey('setup-preview')), findsOneWidget);
    expect(find.text('3 tầng'), findsOneWidget);
    expect(find.text('3 công tơ'), findsOneWidget);
    expect(find.text('Chưa đặt'), findsOneWidget);
    await t.tap(find.text('Tạo nhà'));
    await frames(t);
    expect(store.all(E.rentalProperties).length, 1);
    expect(store.all(E.rentalFloors).length, 3);
    expect(store.all(E.rentalMeters).length, 3);
    expect(store.all(E.rentalFeeTemplates), isEmpty, reason: 'không tạo giá 0 mặc định');
    noErr(t);
  });

  testWidgets('R16/R17: từ Tổng quan — chưa thu → mở đúng sheet thu tiền; thiếu hoá đơn → form hoá đơn đúng nhóm phí', (t) async {
    phone(t);
    final (p, period, _, _) = seed();
    a.issue(period, previewPeriod(RentalData.of(store, p.id), month).statements.single);
    await t.pumpWidget(app(const RentalPage()));
    await frames(t);
    expect(find.textContaining('còn phải thu'), findsWidgets);
    final pay = find.ancestor(of: find.textContaining('Chị Lan còn phải thu'), matching: find.byType(Container)).first;
    final payCta = find.descendant(of: pay, matching: find.text('Cập nhật ngay'));
    await t.ensureVisible(payCta);
    await frames(t);
    await t.tap(payCta);
    await frames(t);
    expect(find.text('Thu tiền — Chị Lan'), findsOneWidget);
    expect(find.text('Ghi thu'), findsOneWidget);
    expect(store.all(E.transactions), isEmpty, reason: 'không tự thu');
    noErr(t);
    // Đóng sheet → mở cảnh báo thiếu hoá đơn điện
    Navigator.of(t.element(find.text('Ghi thu'))).pop();
    await frames(t);
    final bill = find.ancestor(of: find.textContaining('Chưa có hoá đơn điện'), matching: find.byType(Container)).first;
    final billCta = find.descendant(of: bill, matching: find.text('Cập nhật ngay'));
    await t.ensureVisible(billCta);
    await frames(t);
    await t.tap(billCta);
    await frames(t);
    expect(find.text('Lưu hoá đơn'), findsOneWidget);
    expect(find.text('Điện'), findsWidgets, reason: 'nhóm phí điền sẵn đúng nhóm thiếu');
    noErr(t);
  });

  test('R01: createProperty cùng phiên thiết lập gọi lại → không tạo trùng nhà / tầng / công tơ / phí', () {
    for (var i = 0; i < 3; i++) {
      a.createProperty(name: 'Nhà B', floorNames: ['Tầng 1', 'Tầng 2', 'Tầng 3'], fees: RentalActions.starterFees(), setupId: 'setup-1');
    }
    expect(store.all(E.rentalProperties).length, 1);
    expect(store.all(E.rentalFloors).length, 3);
    expect(store.all(E.rentalMeters).length, 3);
    expect(store.all(E.rentalFeeTemplates).length, 5);
  });
}
