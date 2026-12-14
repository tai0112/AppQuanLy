// Màn nhập giao dịch — NV01 (chuyển khác tiền tệ) và NV07 (giữ số lẻ số tiền nhận).
// Một kho dữ liệu cho cả file (như tx_edit_test): mỗi test tự tạo bản ghi riêng.
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hive_ce/hive.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'package:lht_money/core/format.dart';
import 'package:lht_money/core/theme.dart';
import 'package:lht_money/data/local_store.dart';
import 'package:lht_money/data/models.dart';
import 'package:lht_money/features/transactions.dart';
import 'package:lht_money/providers.dart';

late LocalStore store;
late String vnd, usd;

Map<String, dynamic> _tx(Map<String, dynamic> m) => store.put(E.transactions, m);

void main() {
  late Directory dir;
  setUpAll(() async {
    await initializeDateFormatting('vi');
    dir = await Directory.systemTemp.createTemp('lht_nv_form');
    Hive.init(dir.path);
  });
  // ProviderScope huỷ kho khi test kết thúc → mỗi test mở một LocalStore mới trên cùng các hộp Hive
  // (không xoá hộp: thao tác ghi của test trước chạy trong vùng thời gian giả, chờ xoá sẽ treo).
  setUp(() async {
    store = LocalStore();
    await store.initForTest(filesDir: '${dir.path}/files');
    services = Services.forTest(store);
    store.put(E.appSettings, {'id': 'settings', 'baseCurrencyCode': 'VND', 'financeMonthStartDay': 1, 'firstDayOfWeek': 1});
    store.put(E.currencies, {'id': 'cur-vnd', 'code': 'VND', 'name': 'VND', 'symbol': '₫', 'decimals': 0, 'symbolPosition': 1, 'isBase': true});
    store.put(E.currencies, {'id': 'cur-usd', 'code': 'USD', 'name': 'USD', 'symbol': r'$', 'decimals': 2, 'symbolPosition': 0});
    vnd = store.put(E.accounts, {'id': 'acc-vnd', 'name': 'Ví VND', 'type': 1, 'currencyCode': 'VND', 'openingBalance': 0, 'sortOrder': 0})['id'] as String;
    usd = store.put(E.accounts, {'id': 'acc-usd', 'name': 'Ví USD', 'type': 1, 'currencyCode': 'USD', 'openingBalance': 0, 'sortOrder': 1})['id'] as String;
    store.put(E.accounts, {'id': 'acc-eur', 'name': 'Ví EUR', 'type': 1, 'currencyCode': 'EUR', 'openingBalance': 0, 'sortOrder': 3});
    store.put(E.categories, {'id': 'cat-dicho', 'name': 'Đi chợ', 'type': 1, 'sortOrder': 0});
    store.setMeta('txAutoLocation', 'off');
  });

  /// Tỷ giá chỉ tồn tại trong một test.
  void rate(String from, String to, num rate, DateTime day) {
    final r = store.put(E.exchangeRates, {'fromCode': from, 'toCode': to, 'rate': rate, 'effectiveDate': Fmt.isoDate(day)});
    addTearDown(() => store.remove(E.exchangeRates, r['id'] as String, notify: false)); // kho đã bị huỷ cùng cây widget
  }

  // ───────────────────────── Màn nhập giao dịch (NV01 / NV07)
  group('Màn giao dịch', () {
    Future<void> open(WidgetTester t, String id) async {
      t.view.physicalSize = const Size(400 * 3, 2400 * 3);
      t.view.devicePixelRatio = 3;
      addTearDown(t.view.reset);
      await t.pumpWidget(
        ProviderScope(
          child: MaterialApp(
            theme: buildTheme(Brightness.light, AppColors.seeds.first),
            locale: const Locale('vi'),
            supportedLocales: const [Locale('vi')],
            localizationsDelegates: const [GlobalMaterialLocalizations.delegate, GlobalWidgetsLocalizations.delegate, GlobalCupertinoLocalizations.delegate],
            home: TransactionEditPage(id: id, type: TxType.transfer),
          ),
        ),
      );
      await t.pump(const Duration(milliseconds: 600));
    }

    Finder toAmountField() => find.byWidgetPredicate((w) => w is TextField && (w.decoration?.labelText ?? '').startsWith('Số tiền nhận'));

    Future<void> save(WidgetTester t) async {
      await t.tap(find.byIcon(Icons.check_rounded).last);
      for (var i = 0; i < 30; i++) {
        await t.pump(const Duration(milliseconds: 50));
      }
    }

    testWidgets('[trước] mở chuyển khoản có toAmount 12,75 USD → ô số tiền nhận giữ 12,75 (không thành 13)', (t) async {
      final tx = _tx({
        'type': TxType.transfer,
        'amount': 300000,
        'currencyCode': 'VND',
        'accountId': vnd,
        'toAccountId': usd,
        'toAmount': 12.75,
        'occurredAt': toIso8601WithOffset(DateTime(2026, 12, 1, 9)),
      });
      await open(t, tx['id'] as String);
      expect(t.widget<TextField>(toAmountField()).controller!.text, '12,75');
    });

    testWidgets('chỉ sửa ghi chú → vẫn lưu 12,75 USD', (t) async {
      final tx = _tx({
        'type': TxType.transfer,
        'amount': 300000,
        'currencyCode': 'VND',
        'accountId': vnd,
        'toAccountId': usd,
        'toAmount': 12.75,
        'note': 'cũ',
        'occurredAt': toIso8601WithOffset(DateTime(2026, 12, 1, 9)),
      });
      await open(t, tx['id'] as String);
      final note = find.byWidgetPredicate((w) => w is TextField && w.controller?.text == 'cũ');
      expect(note, findsOneWidget);
      await t.enterText(note, 'đổi ghi chú');
      FocusManager.instance.primaryFocus?.unfocus(); // nút lưu ẩn khi bàn phím mở
      await t.pump(const Duration(milliseconds: 500));
      await save(t);
      final saved = Txn(store.get(E.transactions, tx['id'] as String)!);
      expect(saved.note, 'đổi ghi chú');
      expect(saved.toAmount, 12.75);
    });

    testWidgets('bản ghi cũ thiếu toAmount, không có tỷ giá ngày đó → hiện "cần đối soát", bấm lưu bị chặn, dữ liệu giữ nguyên', (t) async {
      final tx = _tx({
        'type': TxType.transfer,
        'amount': 100,
        'currencyCode': 'USD',
        'accountId': usd,
        'toAccountId': vnd,
        'occurredAt': toIso8601WithOffset(DateTime(2026, 12, 1, 9)),
      });
      rate('USD', 'VND', 26000, DateTime(2026, 12, 5)); // chỉ có tỷ giá SAU ngày giao dịch
      await open(t, tx['id'] as String);
      expect(find.textContaining('cần đối soát'), findsWidgets);
      await save(t);
      expect(find.textContaining('Chưa có tỷ giá USD→VND'), findsWidgets);
      expect(Txn(store.get(E.transactions, tx['id'] as String)!).toAmount, isNull);
    });

    testWidgets('có tỷ giá đến ngày giao dịch → lưu theo tỷ giá NGÀY GIAO DỊCH (không theo hôm nay)', (t) async {
      final tx = _tx({
        'type': TxType.transfer,
        'amount': 100,
        'currencyCode': 'USD',
        'accountId': usd,
        'toAccountId': vnd,
        'occurredAt': toIso8601WithOffset(DateTime(2026, 12, 1, 9)),
      });
      rate('USD', 'VND', 25000, DateTime(2026, 11, 20));
      rate('USD', 'VND', 26000, DateTime(2026, 12, 5));
      await open(t, tx['id'] as String);
      await save(t);
      expect(Txn(store.get(E.transactions, tx['id'] as String)!).toAmount, 2500000);
    });

    testWidgets('nhập tay 0 → báo lỗi, không lưu', (t) async {
      final tx = _tx({
        'type': TxType.transfer,
        'amount': 100,
        'currencyCode': 'USD',
        'accountId': usd,
        'toAccountId': vnd,
        'toAmount': 2500000,
        'occurredAt': toIso8601WithOffset(DateTime(2026, 12, 1, 9)),
      });
      await open(t, tx['id'] as String);
      await t.enterText(toAmountField(), '0');
      FocusManager.instance.primaryFocus?.unfocus();
      await t.pump(const Duration(milliseconds: 500));
      await save(t);
      expect(find.textContaining('phải lớn hơn 0'), findsWidgets);
      expect(Txn(store.get(E.transactions, tx['id'] as String)!).toAmount, 2500000);
    });

    testWidgets('đổi tài khoản nhận → xoá số tiền nhận cũ (không âm thầm dùng lại)', (t) async {
      final tx = _tx({
        'type': TxType.transfer,
        'amount': 300000,
        'currencyCode': 'VND',
        'accountId': vnd,
        'toAccountId': usd,
        'toAmount': 12.75,
        'occurredAt': toIso8601WithOffset(DateTime(2026, 12, 1, 9)),
      });
      await open(t, tx['id'] as String);
      expect(t.widget<TextField>(toAmountField()).controller!.text, '12,75');
      await t.tap(find.text('Ví EUR').last);
      await t.pump(const Duration(milliseconds: 400));
      expect(t.widget<TextField>(toAmountField()).controller!.text, '');
    });
  });

  // ───────────────────────── NV04 giỏ đi chợ là VND (+ id giao dịch của kế hoạch — NV03)
  group('NV04 form từ kế hoạch đi chợ', () {
    // Id riêng mỗi test (bản đã xoá của test trước không được hồi sinh — đúng như app thật dùng planNewTxId).
    late String newId;
    var seq = 0;
    setUp(() => newId = 'plan-tx-${++seq}');
    // Mỗi test một ghi chú riêng: bản ghi của test trước (xoá khi kho đã huỷ) không làm bật hộp "có thể bị trùng".
    Future<void> openPlan(WidgetTester t, {String note = 'Đi chợ 14/12'}) async {
      t.view.physicalSize = const Size(400 * 3, 2400 * 3);
      t.view.devicePixelRatio = 3;
      addTearDown(t.view.reset);
      await t.pumpWidget(
        ProviderScope(
          child: MaterialApp(
            theme: buildTheme(Brightness.light, AppColors.seeds.first),
            locale: const Locale('vi'),
            supportedLocales: const [Locale('vi')],
            localizationsDelegates: const [GlobalMaterialLocalizations.delegate, GlobalWidgetsLocalizations.delegate, GlobalCupertinoLocalizations.delegate],
            home: TransactionEditPage(
              type: TxType.expense,
              preset: <String, dynamic>{
                'type': TxType.expense,
                'amount': 250000,
                'note': note,
                'categoryName': 'Đi chợ',
                'newId': newId,
                'requireCurrency': 'VND',
              },
            ),
          ),
        ),
      );
      await t.pump(const Duration(milliseconds: 600));
    }

    Future<void> tapSave(WidgetTester t, {bool again = false}) async {
      FocusManager.instance.primaryFocus?.unfocus();
      await t.pump(const Duration(milliseconds: 400));
      await t.tap(again ? find.text('Lưu và thêm tiếp') : find.byIcon(Icons.check_rounded).last);
      for (var i = 0; i < 30; i++) {
        await t.pump(const Duration(milliseconds: 50));
      }
    }

    /// Tài khoản mặc định là ví USD (ngoài luồng đi chợ app vẫn mặc định như cũ).
    void defaultUsd() {
      store.put(E.appSettings, {'id': 'settings', 'defaultAccountId': usd});
      addTearDown(() {
        store.put(E.appSettings, {'id': 'settings', 'defaultAccountId': null}, notify: false);
        store.remove(E.transactions, newId, notify: false);
      });
    }

    void archiveVnd() {
      store.put(E.accounts, {'id': vnd, 'isArchived': true});
      addTearDown(() => store.put(E.accounts, {'id': vnd, 'isArchived': false}, notify: false));
    }

    testWidgets('mặc định là ví USD → form tự chọn ví VND, chỉ hiện tài khoản VND; lưu đúng id của kế hoạch', (t) async {
      defaultUsd();
      await openPlan(t);
      expect(find.text('Ví USD'), findsNothing);
      expect(find.text('Ví EUR'), findsNothing);
      expect(find.text('Ví VND'), findsWidgets);
      await tapSave(t);
      final saved = Txn(store.get(E.transactions, newId)!);
      expect(saved.accountId, vnd);
      expect(saved.currencyCode, 'VND');
      expect(saved.amount, 250000);
    });

    testWidgets('không có tài khoản VND đang dùng → hướng dẫn, lưu bị chặn', (t) async {
      defaultUsd();
      archiveVnd();
      await openPlan(t);
      expect(find.textContaining('Chưa có tài khoản VND đang dùng'), findsOneWidget);
      await tapSave(t);
      expect(store.get(E.transactions, newId), isNull);
    });

    testWidgets('tài khoản VND bị lưu trữ ngay trước khi bấm Lưu → kiểm tra lại lúc lưu, chặn', (t) async {
      defaultUsd();
      await openPlan(t);
      archiveVnd();
      await tapSave(t);
      expect(find.textContaining('chọn một tài khoản VND đang dùng'), findsWidgets);
      expect(store.get(E.transactions, newId), isNull);
    });

    testWidgets('"Lưu và thêm tiếp": giao dịch đầu mang id kế hoạch, giao dịch sau là giao dịch thường (id khác)', (t) async {
      defaultUsd();
      await openPlan(t, note: 'Đi chợ — nhập tiếp');
      final before = store.all(E.transactions).length;
      await tapSave(t, again: true);
      expect(store.get(E.transactions, newId), isNotNull);
      await t.enterText(find.byType(TextField).first, '30.000');
      await t.tap(find.text('Đi chợ').first);
      await t.pump(const Duration(milliseconds: 300));
      await tapSave(t);
      final all = store.all(E.transactions);
      expect(all.length, before + 2);
      expect(Txn(store.get(E.transactions, newId)!).amount, 250000, reason: 'giao dịch sau không ghi đè giao dịch của kế hoạch');
      addTearDown(() {
        for (final r in all.where((r) => r['amount'] == 30000)) {
          store.remove(E.transactions, r['id'] as String, notify: false);
        }
      });
    });
  });
}
