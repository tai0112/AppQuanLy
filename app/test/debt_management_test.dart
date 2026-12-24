import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hive_ce/hive.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'package:lht_money/core/theme.dart';
import 'package:lht_money/data/debt_actions.dart';
import 'package:lht_money/data/local_store.dart';
import 'package:lht_money/data/logic.dart';
import 'package:lht_money/data/models.dart';
import 'package:lht_money/features/debts.dart';
import 'package:lht_money/features/home.dart';
import 'package:lht_money/features/registry.dart';
import 'package:lht_money/providers.dart';

void main() {
  late Directory tempDir;
  late LocalStore store;

  Future<LocalStore> createFreshStore() async {
    tempDir = await Directory.systemTemp.createTemp('lht_debt_test');
    Hive.init(tempDir.path);
    final s = LocalStore();
    await s.initForTest(filesDir: '${tempDir.path}/files');
    services = Services.forTest(s);
    s.put(E.appSettings, {'baseCurrencyCode': 'VND', 'financeMonthStartDay': 1, 'firstDayOfWeek': 1});
    s.put(E.currencies, {'code': 'VND', 'name': 'VND', 'symbol': '₫', 'decimals': 0, 'symbolPosition': 1, 'isBase': true});
    s.put(E.currencies, {'code': 'USD', 'name': 'USD', 'symbol': '\$', 'decimals': 2, 'symbolPosition': 0, 'isBase': false});
    return s;
  }

  void resetInMemory() {
    for (final entity in const [E.accounts, E.categories, E.budgets, E.transactions, E.debts, E.debtPayments, E.exchangeRates]) {
      for (final rec in store.all(entity).toList()) {
        store.discardLocal(entity, rec['id'] as String);
      }
    }
    store.put(E.appSettings, {'baseCurrencyCode': 'VND', 'financeMonthStartDay': 1, 'firstDayOfWeek': 1});
    store.put(E.currencies, {'code': 'VND', 'name': 'VND', 'symbol': '₫', 'decimals': 0, 'symbolPosition': 1, 'isBase': true});
    store.put(E.currencies, {'code': 'USD', 'name': 'USD', 'symbol': '\$', 'decimals': 2, 'symbolPosition': 0, 'isBase': false});
  }

  setUpAll(() async {
    await initializeDateFormatting('vi');
    store = await createFreshStore();
  });

  setUp(resetInMemory);

  tearDownAll(() async {
    if (tempDir.existsSync()) tempDir.deleteSync(recursive: true);
  });

  group('Bảng kiểm thử nghiệm thu bắt buộc (A1-A3, B1-B3, C1-C2)', () {
    test('A1 -> A2 -> A3: Cho vay có liên kết, thu từng phần, tất toán; thu/chi/định mức không đổi, tài sản ròng luôn 20 triệu', () {
      final accId = store.put(E.accounts, {'name': 'Vietcombank', 'type': 2, 'currencyCode': 'VND', 'openingBalance': 20000000, 'includeInTotal': true})['id'] as String;
      final catId = store.put(E.categories, {'name': 'Ăn uống', 'type': 1, 'sortOrder': 0})['id'] as String;
      final budgetId = store.put(E.budgets, {'name': 'Tháng', 'scope': 1, 'limitAmount': 5000000, 'currencyCode': 'VND', 'period': 1, 'isActive': true})['id'] as String;
      store.put(E.transactions, {'type': 1, 'amount': 0, 'currencyCode': 'VND', 'accountId': accId, 'categoryId': catId, 'occurredAt': DateTime.now().toUtc().toIso8601String()});

      final now = DateTime(2026, 12, 3, 10, 0);
      final (from, to) = Finance(store).monthRange(now);

      // A1: Cho vay 5.000.000 có liên kết
      final dRec = DebtActions.saveDebt(store, kind: DebtKind.lend, person: 'Nguyễn Văn A', amount: 5000000, currencyCode: 'VND', accountId: accId, occurredAt: now);
      var f = Finance(store);
      final acc = f.account(accId)!;
      final debt = f.debt(dRec['id'] as String)!;
      expect(f.balance(acc), 15000000);
      expect(f.debtRemaining(debt), 5000000);
      expect(f.debtSummaryInBase().receivable, 5000000);
      expect(f.totalsIn(from, to), (income: 0.0, expense: 0.0));
      expect(f.budgetSpent(f.budgets.firstWhere((b) => b.id == budgetId), now), 0.0);
      expect(f.netWorthEstimate().netWorth, 20000000);

      // A2: Thu 2.000.000
      DebtActions.savePayment(store, debtId: debt.id, amount: 2000000, accountId: accId, occurredAt: now);
      f = Finance(store);
      expect(f.balance(f.account(accId)!), 17000000);
      expect(f.debtRemaining(f.debt(debt.id)!), 3000000);
      expect(f.debtStatus(f.debt(debt.id)!, now: now), DebtStatus.open);
      expect(f.totalsIn(from, to), (income: 0.0, expense: 0.0));
      expect(f.netWorthEstimate().netWorth, 20000000);

      // A3: Thu 3.000.000 -> tất toán
      DebtActions.savePayment(store, debtId: debt.id, amount: 3000000, accountId: accId, occurredAt: now);
      f = Finance(store);
      expect(f.balance(f.account(accId)!), 20000000);
      expect(f.debtRemaining(f.debt(debt.id)!), 0);
      expect(f.debtStatus(f.debt(debt.id)!, now: now), DebtStatus.settled);
      expect(f.totalsIn(from, to), (income: 0.0, expense: 0.0));
      expect(f.budgetSpent(f.budgets.firstWhere((b) => b.id == budgetId), now), 0.0);
      expect(f.netWorthEstimate().netWorth, 20000000);
    });

    test('B1 -> B2 -> B3: Đi vay có liên kết, trả từng phần, tất toán; thu/chi/định mức không đổi, tài sản ròng luôn 20 triệu', () {
      final accId = store.put(E.accounts, {'name': 'BIDV', 'type': 2, 'currencyCode': 'VND', 'openingBalance': 20000000, 'includeInTotal': true})['id'] as String;
      final now = DateTime(2026, 12, 3, 10, 0);
      final (from, to) = Finance(store).monthRange(now);

      // B1: Đi vay 10.000.000
      final dRec = DebtActions.saveDebt(store, kind: DebtKind.borrow, person: 'Trần Thị B', amount: 10000000, currencyCode: 'VND', accountId: accId, occurredAt: now);
      var f = Finance(store);
      final debt = f.debt(dRec['id'] as String)!;
      expect(f.balance(f.account(accId)!), 30000000);
      expect(f.debtSummaryInBase().payable, 10000000);
      expect(f.totalsIn(from, to), (income: 0.0, expense: 0.0));
      expect(f.netWorthEstimate().netWorth, 20000000);

      // B2: Trả 4.000.000
      DebtActions.savePayment(store, debtId: debt.id, amount: 4000000, accountId: accId, occurredAt: now);
      f = Finance(store);
      expect(f.balance(f.account(accId)!), 26000000);
      expect(f.debtSummaryInBase().payable, 6000000);
      expect(f.netWorthEstimate().netWorth, 20000000);

      // B3: Trả 6.000.000 -> tất toán
      DebtActions.savePayment(store, debtId: debt.id, amount: 6000000, accountId: accId, occurredAt: now);
      f = Finance(store);
      expect(f.balance(f.account(accId)!), 20000000);
      expect(f.debtRemaining(f.debt(debt.id)!), 0);
      expect(f.debtStatus(f.debt(debt.id)!, now: now), DebtStatus.settled);
      expect(f.totalsIn(from, to), (income: 0.0, expense: 0.0));
      expect(f.netWorthEstimate().netWorth, 20000000);
    });

    test('C1 -> C2: Khoản nợ chỉ theo dõi (không liên kết tài khoản) không làm đổi số dư', () {
      final accId = store.put(E.accounts, {'name': 'Tiền mặt', 'type': 1, 'currencyCode': 'VND', 'openingBalance': 20000000, 'includeInTotal': true})['id'] as String;
      final now = DateTime(2026, 12, 3, 10, 0);

      // C1: Tạo phải thu 5.000.000 chỉ theo dõi
      final dRec = DebtActions.saveDebt(store, kind: DebtKind.lend, person: 'Nợ cũ', amount: 5000000, currencyCode: 'VND', accountId: null, occurredAt: now);
      var f = Finance(store);
      expect(f.balance(f.account(accId)!), 20000000);
      expect(f.debtRemaining(f.debt(dRec['id'] as String)!), 5000000);

      // C2: Thu 2.000.000 không liên kết
      DebtActions.savePayment(store, debtId: dRec['id'] as String, amount: 2000000, accountId: null, occurredAt: now);
      f = Finance(store);
      expect(f.balance(f.account(accId)!), 20000000);
      expect(f.debtRemaining(f.debt(dRec['id'] as String)!), 3000000);
    });
  });

  group('Test bổ sung nghiệp vụ, validation, đa tài khoản, đa tiền tệ & trạng thái', () {
    test('Validation: 0, âm, NaN, Infinity, overflow, quá dư nợ, thiếu tên, hạn trước ngày lập, trả trước ngày lập', () {
      final accVnd = store.put(E.accounts, {'name': 'VND', 'type': 1, 'currencyCode': 'VND', 'openingBalance': 1000000})['id'] as String;
      final accUsd = store.put(E.accounts, {'name': 'USD', 'type': 2, 'currencyCode': 'USD', 'openingBalance': 100})['id'] as String;
      final f = Finance(store);
      final day = DateTime(2026, 12, 10);

      expect(DebtActions.validateDebt(f, kind: 1, person: '', amount: 1000, currencyCode: 'VND', occurredAt: day), isNotNull);
      expect(DebtActions.validateDebt(f, kind: 1, person: 'A', amount: 0, currencyCode: 'VND', occurredAt: day), isNotNull);
      expect(DebtActions.validateDebt(f, kind: 1, person: 'A', amount: -500, currencyCode: 'VND', occurredAt: day), isNotNull);
      expect(DebtActions.validateDebt(f, kind: 1, person: 'A', amount: double.nan, currencyCode: 'VND', occurredAt: day), isNotNull);
      expect(DebtActions.validateDebt(f, kind: 1, person: 'A', amount: double.infinity, currencyCode: 'VND', occurredAt: day), isNotNull);
      expect(DebtActions.validateDebt(f, kind: 1, person: 'A', amount: 1e16, currencyCode: 'VND', occurredAt: day), isNotNull);
      expect(DebtActions.validateDebt(f, kind: 1, person: 'A', amount: 1000, currencyCode: 'VND', occurredAt: day, dueDate: DateTime(2026, 12, 9)), isNotNull);
      expect(DebtActions.validateDebt(f, kind: 1, person: 'A', amount: 1000, currencyCode: 'VND', accountId: accUsd, occurredAt: day), isNotNull);

      final dRec = DebtActions.saveDebt(store, kind: 1, person: 'A', amount: 500000, currencyCode: 'VND', accountId: accVnd, occurredAt: day);
      final f2 = Finance(store);
      final debt = f2.debt(dRec['id'] as String)!;
      expect(DebtActions.validatePayment(f2, debt: debt, amount: 0, occurredAt: day), isNotNull);
      expect(DebtActions.validatePayment(f2, debt: debt, amount: 500001, occurredAt: day), isNotNull);
      expect(DebtActions.validatePayment(f2, debt: debt, amount: 100000, occurredAt: DateTime(2026, 12, 9)), isNotNull);
      expect(DebtActions.validatePayment(f2, debt: debt, amount: 100000, accountId: accUsd, occurredAt: day), isNotNull);
    });

    test('Hai tài khoản cùng tiền tệ: giải ngân ở A, thu nợ ở B; sửa/xoá thanh toán & khoá trường sau thanh toán', () {
      final accA = store.put(E.accounts, {'name': 'Ví A', 'type': 1, 'currencyCode': 'VND', 'openingBalance': 10000000})['id'] as String;
      final accB = store.put(E.accounts, {'name': 'Ví B', 'type': 2, 'currencyCode': 'VND', 'openingBalance': 2000000})['id'] as String;
      final day = DateTime(2026, 12, 1);

      final dRec = DebtActions.saveDebt(store, kind: DebtKind.lend, person: 'Bạn C', amount: 3000000, currencyCode: 'VND', accountId: accA, occurredAt: day);
      final pRec = DebtActions.savePayment(store, debtId: dRec['id'] as String, amount: 1500000, accountId: accB, occurredAt: day);

      var f = Finance(store);
      expect(f.balance(f.account(accA)!), 7000000);
      expect(f.balance(f.account(accB)!), 3500000);

      // Khoá đổi hướng nợ / tài khoản gốc khi đã có thanh toán
      expect(
        DebtActions.validateDebt(f, existingId: dRec['id'] as String, kind: DebtKind.borrow, person: 'Bạn C', amount: 3000000, currencyCode: 'VND', accountId: accA, occurredAt: day),
        isNotNull,
      );
      expect(
        DebtActions.validateDebt(f, existingId: dRec['id'] as String, kind: DebtKind.lend, person: 'Bạn C', amount: 1000000, currencyCode: 'VND', accountId: accA, occurredAt: day),
        isNotNull,
      );

      // Xoá thanh toán -> hoàn lại số dư ví B và tăng lại dư nợ
      DebtActions.deletePayment(store, pRec['id'] as String);
      f = Finance(store);
      expect(f.balance(f.account(accB)!), 2000000);
      expect(f.debtRemaining(f.debt(dRec['id'] as String)!), 3000000);

      // Thêm lại thanh toán rồi xoá khoản nợ -> cả khoản nợ và thanh toán con đều bị xoá mềm, hoàn lại số dư cả A và B
      DebtActions.savePayment(store, debtId: dRec['id'] as String, amount: 1000000, accountId: accB, occurredAt: day);
      DebtActions.deleteDebt(store, dRec['id'] as String);
      f = Finance(store);
      expect(f.debts, isEmpty);
      expect(f.debtPaymentsOf(dRec['id'] as String), isEmpty);
      expect(f.balance(f.account(accA)!), 10000000);
      expect(f.balance(f.account(accB)!), 2000000);
    });

    test('Trạng thái sắp đến hạn (3 ngày) / quá hạn & thiếu tỷ giá không giả định 1:1', () {
      final today = DateTime(2026, 12, 3);
      final dSoon = DebtActions.saveDebt(store, kind: 1, person: 'Soon', amount: 100, currencyCode: 'USD', occurredAt: today, dueDate: DateTime(2026, 12, 5));
      final dOver = DebtActions.saveDebt(store, kind: 2, person: 'Over', amount: 200000, currencyCode: 'VND', occurredAt: DateTime(2026, 11, 20), dueDate: DateTime(2026, 12, 1));
      final f = Finance(store);

      expect(f.debtStatus(f.debt(dSoon['id'] as String)!, now: today), DebtStatus.dueSoon);
      expect(f.debtStatus(f.debt(dOver['id'] as String)!, now: today), DebtStatus.overdue);

      // Không có tỷ giá USD -> VND: USD vào missingRateCurrencies, KHÔNG cộng 100 vào VND!
      final sum = f.debtSummaryInBase(now: today);
      expect(sum.missingRateCurrencies, contains('USD'));
      expect(sum.receivable, 0);
      expect(sum.payable, 200000);
    });

    test('Sync rejected (overpayment conflict): không tính vào số dư/dư nợ, vẫn giữ các thanh toán đã chấp nhận', () {
      final accId = store.put(E.accounts, {'name': 'Ví', 'type': 1, 'currencyCode': 'VND', 'openingBalance': 10000000})['id'] as String;
      final dRec = DebtActions.saveDebt(store, kind: DebtKind.lend, person: 'An', amount: 5000000, currencyCode: 'VND', accountId: accId, occurredAt: DateTime(2026, 12, 1));
      final pOk = DebtActions.savePayment(store, debtId: dRec['id'] as String, amount: 4000000, accountId: accId, occurredAt: DateTime(2026, 12, 2));
      store.markSynced(E.debts, dRec['id'] as String);
      store.markSynced(E.debtPayments, pOk['id'] as String);

      // Giả lập thiết bị này trả thêm 4.000.000 và bị server từ chối 'overpayment'
      final pBad = DebtActions.savePayment(store, debtId: dRec['id'] as String, amount: 4000000, accountId: accId, occurredAt: DateTime(2026, 12, 3));
      store.markRejected(E.debtPayments, pBad['id'] as String, 'overpayment');

      var f = Finance(store);
      expect(f.debtRemaining(f.debt(dRec['id'] as String)!), 1000000, reason: 'bản ghi bị từ chối không làm giảm dư nợ');
      expect(f.balance(f.account(accId)!), 9000000, reason: '10M - 5M + 4M = 9M, không cộng 4M bị từ chối');
      expect(f.debtPaymentsOf(dRec['id'] as String, includeErrors: true).where((p) => p.syncError == 'overpayment'), hasLength(1));

      // Xoá bản ghi lỗi -> sạch lỗi, bản ghi đã chấp nhận vẫn nguyên vẹn
      DebtActions.deletePayment(store, pBad['id'] as String);
      f = Finance(store);
      expect(f.debtPaymentsOf(dRec['id'] as String, includeErrors: true), hasLength(1));
      expect(f.balance(f.account(accId)!), 9000000);
    });

    test('HomeLayout: khối Công nợ mặc định ẩn ở cấu hình mới và cấu hình đã lưu, không ghi đè thứ tự cũ', () {
      expect(HomeLayout.defaults().hidden, contains('debts'));
      final legacy = HomeLayout.fromJson({
        'order': ['recent', 'balance', 'quick'],
        'hidden': ['quick'],
      });
      // Khối mới (Cảnh báo) nằm cạnh thẻ số dư nhưng đang ẩn; thứ tự các khối cũ và phần nhìn thấy không đổi
      expect(legacy.order.where(const {'recent', 'balance', 'quick'}.contains).toList(), ['recent', 'balance', 'quick']);
      expect(legacy.order.where((id) => !legacy.hidden.contains(id)).take(2).toList(), ['recent', 'balance']);
      expect(legacy.hidden, contains('debts'));
    });
  });

  group('Widget tests: Danh sách, Filter, Form, Home hideMoney & Preview, Dark mode, Viewport nhỏ', () {
    testWidgets('DebtsPage hiển thị danh sách, filter, dark mode, viewport nhỏ 320x568 không overflow', (t) async {
      t.view.physicalSize = const Size(320, 568);
      t.view.devicePixelRatio = 1.0;
      addTearDown(() {
        t.view.resetPhysicalSize();
        t.view.resetDevicePixelRatio();
      });

      final accId = store.put(E.accounts, {'name': 'BIDV', 'type': 2, 'currencyCode': 'VND', 'openingBalance': 20000000})['id'] as String;
      DebtActions.saveDebt(store, kind: DebtKind.lend, person: 'Minh Khôi', amount: 2500000, currencyCode: 'VND', accountId: accId, occurredAt: DateTime(2026, 12, 1));
      DebtActions.saveDebt(store, kind: DebtKind.borrow, person: 'Ngọc Anh', amount: 1000000, currencyCode: 'VND', accountId: accId, occurredAt: DateTime(2026, 11, 20), dueDate: DateTime(2026, 11, 25));

      await t.pumpWidget(
        ProviderScope(
          overrides: [storeProvider.overrideWith((_) => store)],
          child: MaterialApp(
            theme: buildTheme(Brightness.dark, AppColors.seeds.first),
            locale: const Locale('vi'),
            supportedLocales: const [Locale('vi')],
            localizationsDelegates: const [GlobalMaterialLocalizations.delegate, GlobalWidgetsLocalizations.delegate, GlobalCupertinoLocalizations.delegate],
            home: const DebtsPage(),
          ),
        ),
      );
      await t.pump(const Duration(milliseconds: 300));

      await t.drag(find.byType(ListView), const Offset(0, -350));
      await t.pump(const Duration(milliseconds: 300));
      expect(find.text('Minh Khôi'), findsOneWidget);

      await t.drag(find.byType(ListView), const Offset(0, 350));
      await t.pump(const Duration(milliseconds: 300));
      final overdueChip = find.widgetWithText(ChoiceChip, 'Quá hạn');
      await t.drag(find.byType(SingleChildScrollView), const Offset(-260, 0));
      await t.pump(const Duration(milliseconds: 300));
      await t.tap(overdueChip);
      await t.pump(const Duration(milliseconds: 300));
      await t.drag(find.byType(ListView), const Offset(0, -300));
      await t.pump(const Duration(milliseconds: 300));
      expect(find.text('Ngọc Anh'), findsOneWidget);
      expect(find.text('Minh Khôi'), findsNothing);
      expect(t.takeException(), isNull);

      // Kiểm tra luôn HomePage khối Công nợ tuân thủ hideMoney và previewLayout không điều hướng (cùng store chưa dispose)
      t.view.physicalSize = const Size(412, 860);
      final preview = HomeLayout(order: ['balance', 'debts'], hidden: {}, hideMoney: true);
      await t.pumpWidget(
        ProviderScope(
          overrides: [storeProvider.overrideWith((_) => store)],
          child: MaterialApp(
            theme: buildTheme(Brightness.light, AppColors.seeds.first),
            locale: const Locale('vi'),
            supportedLocales: const [Locale('vi')],
            localizationsDelegates: const [GlobalMaterialLocalizations.delegate, GlobalWidgetsLocalizations.delegate, GlobalCupertinoLocalizations.delegate],
            home: HomePage(previewLayout: preview),
          ),
        ),
      );
      await t.pump(const Duration(milliseconds: 600));

      expect(find.text('Số dư tài khoản'), findsOneWidget);
      expect(find.text('Công nợ'), findsOneWidget);
      expect(find.text('••••••'), findsWidgets);
      await t.tap(find.text('Phải thu'));
      await t.pump(const Duration(milliseconds: 200));
      expect(t.takeException(), isNull);
    });
  });
}
