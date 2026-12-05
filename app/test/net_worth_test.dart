// Tài sản ròng (giai đoạn 1): các tình huống NW trong LinTin_Net_Worth_Spec.md trên dữ liệu giả lập.
// Mỗi test một kho riêng (đóng Hive sau mỗi test) để tổng không bị lẫn dữ liệu test khác.
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:hive_ce/hive.dart';
import 'package:lht_money/data/debt_actions.dart';
import 'package:lht_money/data/local_store.dart';
import 'package:lht_money/data/logic.dart';
import 'package:lht_money/data/models.dart';
import 'package:lht_money/data/net_worth.dart';

void main() {
  late LocalStore store;
  final now = DateTime(2026, 12, 5, 10);
  String iso(DateTime d) => d.toIso8601String();

  setUp(() async {
    final dir = await Directory.systemTemp.createTemp('lht_nw');
    Hive.init(dir.path);
    store = LocalStore();
    await store.initForTest(filesDir: '${dir.path}/f');
    store.put(E.appSettings, {'baseCurrencyCode': 'VND', 'financeMonthStartDay': 1});
    store.put(E.currencies, {'code': 'VND', 'name': 'VND', 'symbol': '₫', 'decimals': 0, 'isBase': true});
    store.put(E.currencies, {'code': 'USD', 'name': 'USD', 'symbol': r'$', 'decimals': 2});
  });
  tearDown(() => Hive.close());

  String account(String name, double opening, {int type = AccType.bank, String cur = 'VND', bool include = true, bool archived = false}) =>
      store.put(E.accounts, {
            'name': name,
            'type': type,
            'currencyCode': cur,
            'openingBalance': opening,
            'includeInTotal': include,
            'isArchived': archived,
          })['id']
          as String;
  String cat(int type) => store.put(E.categories, {'name': 'C$type', 'type': type})['id'] as String;
  void tx(int type, double amount, String acc, {String? to}) => store.put(E.transactions, {
    'type': type,
    'amount': amount,
    'currencyCode': 'VND',
    'accountId': acc,
    'toAccountId': to,
    'categoryId': type == TxType.transfer ? null : cat(type),
    'occurredAt': iso(now),
  });
  String debt(int kind, double amount, {String? acc}) =>
      DebtActions.saveDebt(store, kind: kind, person: 'Bạn A', amount: amount, currencyCode: 'VND', accountId: acc, occurredAt: now)['id'] as String;
  void pay(String debtId, double amount, {String? acc}) => DebtActions.savePayment(store, debtId: debtId, amount: amount, accountId: acc, occurredAt: now);
  String jar(String name) => store.put(E.savingsJars, {'name': name, 'targetAmount': 10000000, 'currencyCode': 'VND'})['id'] as String;
  void jarTx(String jarId, double amount, {String? acc}) =>
      store.put(E.jarTransactions, {'jarId': jarId, 'accountId': acc, 'amount': amount, 'occurredAt': iso(now)});

  NetWorthResult nw() => Finance(store).netWorth;
  double bal(String acc) {
    final f = Finance(store);
    return f.balance(f.accounts.firstWhere((a) => a.id == acc));
  }

  test('NW01: chỉ có tài khoản 20tr', () {
    account('BIDV', 20000000);
    final r = nw();
    expect((r.assets, r.liabilities, r.netWorth), (20000000, 0, 20000000));
    expect(r.isComplete, isTrue);
  });

  test('NW02–04: cho vay 5tr có liên kết, thu 2tr rồi thu hết → ròng luôn 20tr', () {
    final a = account('BIDV', 20000000);
    final d = debt(DebtKind.lend, 5000000, acc: a);
    expect(bal(a), 15000000);
    expect(nw().groupTotal(NwGroup.receivables), 5000000);
    expect(nw().netWorth, 20000000);

    pay(d, 2000000, acc: a);
    expect(bal(a), 17000000);
    expect(nw().groupTotal(NwGroup.receivables), 3000000);
    expect(nw().netWorth, 20000000);

    pay(d, 3000000, acc: a);
    expect(bal(a), 20000000);
    expect(nw().groupTotal(NwGroup.receivables), 0);
    expect(nw().linesOf(NwGroup.receivables), isEmpty, reason: 'NW28: khoản đã tất toán không còn trong báo cáo');
    expect(nw().netWorth, 20000000);
  });

  test('NW05–07: đi vay 10tr có liên kết, trả 4tr rồi trả hết → ròng luôn 20tr', () {
    final a = account('BIDV', 20000000);
    final d = debt(DebtKind.borrow, 10000000, acc: a);
    expect(bal(a), 30000000);
    expect((nw().assets, nw().liabilities, nw().netWorth), (30000000, 10000000, 20000000));

    pay(d, 4000000, acc: a);
    expect((nw().assets, nw().liabilities, nw().netWorth), (26000000, 6000000, 20000000));

    pay(d, 6000000, acc: a);
    expect((nw().assets, nw().liabilities, nw().netWorth), (20000000, 0, 20000000));
  });

  test('NW08–10: nạp hũ 5tr từ tài khoản, rút 2tr về → ròng 20tr, không cộng trùng', () {
    final a = account('BIDV', 20000000);
    final j = jar('Du lịch');
    jarTx(j, 5000000, acc: a);
    expect(bal(a), 15000000);
    expect(nw().groupTotal(NwGroup.jars), 5000000);
    expect(nw().netWorth, 20000000, reason: 'NW10: không thành 25tr');

    jarTx(j, -2000000, acc: a);
    expect(bal(a), 17000000);
    expect(nw().groupTotal(NwGroup.jars), 3000000);
    expect(nw().netWorth, 20000000);
  });

  test('NW11–12: số dư âm (thẻ tín dụng) là nợ; ròng được phép âm', () {
    account('BIDV', 20000000);
    final card = account('Thẻ VISA', -3000000, type: AccType.credit);
    var r = nw();
    expect((r.assets, r.liabilities, r.netWorth), (20000000, 3000000, 17000000));
    expect(r.linesOf(NwGroup.negativeAccounts).single.sourceId, card);
    expect(r.linesOf(NwGroup.negativeAccounts).single.note, 'Dư nợ thẻ');

    tx(TxType.expense, 18000000, card); // dư nợ thẻ lên 21tr
    r = nw();
    expect(r.netWorth, -1000000);
  });

  test('NW14–15: phải thu chỉ theo dõi được tính; loại trừ được từng khoản và hiện ở "không tính"', () {
    final a = account('BIDV', 20000000);
    final d = debt(DebtKind.lend, 3000000); // không liên kết: tiền đã ra khỏi tài khoản từ trước
    expect(bal(a), 20000000, reason: 'không trừ tài khoản lần nữa');
    expect(nw().netWorth, 23000000);
    expect(nw().linesOf(NwGroup.receivables).single.note, 'Chỉ theo dõi');

    NetWorthOptions(excludedDebts: {d}).save(store);
    final r = nw();
    expect(r.netWorth, 20000000);
    expect(r.excluded.single.kind, NwExcludedKind.debt);
    expect(r.excluded.single.amount, 3000000);
  });

  test('NW15: hũ có tiền nạp ngoài — mặc định tính, tắt được phần nạp ngoài (phần từ tài khoản vẫn tính)', () {
    final a = account('BIDV', 20000000);
    final j = jar('Heo đất');
    jarTx(j, 1000000, acc: a);
    jarTx(j, 2000000); // nạp ngoài
    expect(nw().groupTotal(NwGroup.jars), 3000000);
    expect(nw().linesOf(NwGroup.jars).single.note, contains('nạp ngoài'));
    expect(nw().netWorth, 22000000);

    NetWorthOptions(jarExternalExcluded: {j}).save(store);
    final r = nw();
    expect(r.groupTotal(NwGroup.jars), 1000000);
    expect(r.netWorth, 20000000);
    expect(r.excluded.single.kind, NwExcludedKind.jarExternal);
    expect(r.excluded.single.amount, 2000000);
  });

  test('NW16–18: quy đổi USD theo tỷ giá, tỷ giá đảo chiều; thiếu tỷ giá thì không quy đổi 1:1', () {
    account('BIDV', 20000000);
    account('Ví USD', 100, cur: 'USD');
    var r = nw();
    expect(r.isComplete, isFalse, reason: 'NW17');
    expect(r.missingRateCurrencies, ['USD']);
    expect(r.netWorth, 20000000, reason: 'không cộng 100 như 100đ');
    expect(r.linesOf(NwGroup.accounts).firstWhere((l) => l.currency == 'USD').base, isNull);

    store.put(E.exchangeRates, {'fromCode': 'VND', 'toCode': 'USD', 'rate': 1 / 25000, 'effectiveDate': '2026-12-01'}); // NW18 đảo chiều
    r = nw();
    expect(r.isComplete, isTrue);
    expect(r.netWorth, closeTo(22500000, 0.01));

    store.put(E.exchangeRates, {'fromCode': 'USD', 'toCode': 'VND', 'rate': 25000, 'effectiveDate': '2026-12-02'}); // NW16
    expect(nw().netWorth, 22500000);
  });

  test('NW25–27: chuyển khoản không đổi ròng; chi giảm, thu tăng đúng số tiền', () {
    final a = account('BIDV', 20000000);
    final b = account('Tiền mặt', 0, type: AccType.cash);
    tx(TxType.transfer, 5000000, a, to: b);
    expect(nw().netWorth, 20000000);
    expect(nw().linesOf(NwGroup.accounts), hasLength(2));
    tx(TxType.expense, 1000000, a);
    expect(nw().netWorth, 19000000);
    tx(TxType.income, 1000000, b);
    expect(nw().netWorth, 20000000);
  });

  test('NW28: khoản nợ đã xoá / thanh toán của khoản đã xoá không còn tính', () {
    final a = account('BIDV', 20000000);
    final d = debt(DebtKind.borrow, 10000000, acc: a);
    pay(d, 1000000, acc: a);
    DebtActions.deleteDebt(store, d);
    final r = nw();
    expect(r.liabilities, 0);
    expect(bal(a), 20000000);
    expect(r.netWorth, 20000000);
  });

  test('NW30: tài khoản lưu trữ / không tính vào tổng còn tiền → nằm ở "không tính", bật lại được', () {
    account('BIDV', 20000000);
    final old = account('Ví cũ', 500000, archived: true);
    final hidden = account('Quỹ riêng', -200000, include: false);
    var r = nw();
    expect(r.netWorth, 20000000);
    expect({for (final e in r.excluded) e.sourceId: e.reason}, {old: 'Tài khoản đã lưu trữ', hidden: 'Không tính vào tổng số dư'});
    expect(r.excluded.firstWhere((e) => e.sourceId == hidden).amount, -200000);

    NetWorthOptions(accountOverrides: {old: true}).save(store);
    r = nw();
    expect(r.netWorth, 20500000);
    expect(r.linesOf(NwGroup.accounts).firstWhere((l) => l.sourceId == old).note, 'Đã lưu trữ');
    expect(Finance(store).totalBalance, 20000000, reason: 'không đổi tổng số dư cũ');
  });

  test('tuỳ chọn lưu cùng menuLayoutJson nhưng không làm mất cấu hình menu / trang chủ', () {
    store.put(E.appSettings, {...store.all(E.appSettings).first, 'menuLayoutJson': '{"tabs":["home"],"home":{"hideMoney":true}}'});
    const NetWorthOptions(excludedDebts: {'x'}).save(store);
    final raw = store.all(E.appSettings).first['menuLayoutJson'] as String;
    expect(raw, contains('"tabs":["home"]'));
    expect(raw, contains('"hideMoney":true'));
    expect(NetWorthOptions.of(store).excludedDebts, {'x'});
  });

  test('số lẻ: cộng nhiều khoản tiền lẻ không lệch dấu phẩy động', () {
    for (var i = 0; i < 10; i++) {
      account('A$i', 0.1, cur: 'VND');
    }
    expect(nw().assets, 1.0);
  });
}
