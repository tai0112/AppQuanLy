// Web V4 đợt C — đối chiếu số liệu Kế hoạch giữa ứng dụng (logic.dart budgetStatus, jar_ledger.dart) và máy chủ web
// (server/tests/LHT.Tests/FinancePlanTests.cs). CÙNG dữ liệu thử, CÙNG mốc 20/11/2026 12:00 (+07) → phải ra CÙNG con số.
// Đổi một bên thì đổi cả bảng kỳ vọng ở hai test.
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:hive_ce/hive.dart';
import 'package:lht_money/core/format.dart';
import 'package:lht_money/data/jar_ledger.dart';
import 'package:lht_money/data/local_store.dart';
import 'package:lht_money/data/logic.dart';
import 'package:lht_money/data/models.dart';

void main() {
  late LocalStore store;
  late String wallet, usdAcc, archived, food, coffee, shop, move, salary;
  final at = DateTime(2026, 11, 20, 12);
  DateTime d(int day) => DateTime(2026, 11, day, 10);

  void tx(int type, num amount, String code, String acc, String? cat, DateTime when, {String? to}) => store.put(E.transactions, {
    'type': type,
    'amount': amount,
    'currencyCode': code,
    'accountId': acc,
    'categoryId': cat,
    'toAccountId': to,
    'occurredAt': toIso8601WithOffset(when),
  });

  Budget budget(String name, int scope, String? refId, int period, num limit) => Budget(
    store.put(E.budgets, {
      'name': name,
      'scope': scope,
      'refId': refId,
      'period': period,
      'limitAmount': limit,
      'currencyCode': 'VND',
      'warnPercent': 80,
      'isActive': true,
    }),
  );

  setUp(() async {
    final dir = await Directory.systemTemp.createTemp('lht_web_plan');
    Hive.init(dir.path);
    for (final b in ['records', 'meta', 'file_meta', 'local_files', 'outbox']) {
      if (Hive.isBoxOpen(b)) await Hive.box<String>(b).clear();
    }
    if (Hive.isBoxOpen('dirty')) await Hive.box<int>('dirty').clear();
    store = LocalStore();
    await store.initForTest(filesDir: '${dir.path}/f');
    JarLedger.resetLocks();
    store.put(E.appSettings, {'baseCurrencyCode': 'VND', 'financeMonthStartDay': 1});
    store.put(E.currencies, {'code': 'VND', 'name': 'VND', 'symbol': '₫', 'decimals': 0, 'isBase': true});
    store.put(E.currencies, {'code': 'USD', 'name': 'USD', 'symbol': r'$', 'decimals': 2});
    store.put(E.currencies, {'code': 'EUR', 'name': 'EUR', 'symbol': '€', 'decimals': 2});
    store.put(E.exchangeRates, {'fromCode': 'USD', 'toCode': 'VND', 'rate': 25000, 'effectiveDate': '2026-11-01'});
    String acc(String name, String code, {bool arch = false}) =>
        store.put(E.accounts, {'name': name, 'type': 1, 'currencyCode': code, 'openingBalance': 2000000, 'isArchived': arch})['id'] as String;
    String cat(String name, int type, [String? parent]) => store.put(E.categories, {'name': name, 'type': type, 'parentId': parent})['id'] as String;
    wallet = acc('Ví', 'VND');
    usdAcc = acc('Ví USD', 'USD');
    archived = acc('Ví cũ', 'VND', arch: true);
    food = cat('Ăn uống', 1);
    coffee = cat('Cà phê', 1, food);
    shop = cat('Mua sắm', 1);
    move = cat('Di chuyển', 1);
    salary = cat('Lương', 2);

    tx(1, 300000, 'VND', wallet, food, d(3));
    tx(1, 50000, 'VND', wallet, coffee, d(10));
    tx(1, 700000, 'VND', wallet, shop, d(12));
    tx(1, 120000, 'VND', wallet, move, d(17));
    tx(1, 10, 'USD', usdAcc, food, d(16));
    tx(1, 5, 'EUR', wallet, food, d(18));
    tx(1, 30000, 'VND', wallet, null, d(18));
    tx(2, 5000000, 'VND', wallet, salary, d(5));
    tx(3, 1000000, 'VND', wallet, null, d(19), to: archived);
    tx(1, 999000, 'VND', wallet, food, DateTime(2026, 10, 31, 23, 59));
    tx(1, 80000, 'VND', wallet, food, DateTime(2026, 12, 1));
  });

  test('định mức: cùng số với máy chủ (vượt, danh mục cha gồm con, tỷ giá có / thiếu, bỏ thu + chuyển khoản, tuần / năm / ngày)', () {
    final foodB = budget('Ăn uống', 2, food, 3, 500000);
    final shopB = budget('Mua sắm', 2, shop, 3, 1000000);
    final total = budget('Tổng tháng', 1, null, 3, 2000000);
    final week = budget('Ví theo tuần', 3, wallet, 2, 100000);
    final year = budget('Cả năm', 1, null, 4, 10000000);
    final day = budget('Hôm nay', 1, null, 1, 50000);
    final f = Finance(store);

    final sf = f.budgetStatus(foodB, at);
    expect(sf.spent, 600000);
    expect(sf.missing, 1);
    expect(sf.pairs, ['EUR→VND']);
    expect(sf.over, isTrue);
    expect(f.budgetSpent(shopB, at), 700000);
    expect(f.budgetStatus(total, at).spent, 1450000);
    expect(f.budgetStatus(total, at).missing, 1);
    expect(f.budgetRange(week, at), (DateTime(2026, 11, 16), DateTime(2026, 11, 23)));
    expect(f.budgetSpent(week, at), 150000);
    expect(f.budgetSpent(year, at), 2529000);
    expect(f.budgetSpent(day, at), 0);
  });

  test('kỳ bắt đầu ngày 15: mốc 20/11 → 15/11–14/12 (mua sắm 12/11 thuộc kỳ trước), mốc 14/11 → kỳ 15/10', () {
    store.put(E.appSettings, {...store.all(E.appSettings).first, 'financeMonthStartDay': 15});
    final shopB = budget('Mua sắm', 2, shop, 3, 1000000);
    final f = Finance(store);
    expect(f.budgetRange(shopB, at), (DateTime(2026, 11, 15), DateTime(2026, 12, 15)));
    expect(f.budgetSpent(shopB, at), 0);
    expect(f.budgetSpent(shopB, DateTime(2026, 11, 14, 23)), 700000);
  });

  test('hũ: nạp gửi lại cùng mã không ghi thêm, rút vượt bị chặn, rút đúng toàn bộ được, số dư nguồn tiền giảm đúng phần trong hũ', () {
    final jarId = store.put(E.savingsJars, {'name': 'Du lịch', 'targetAmount': 1000000, 'currencyCode': 'VND'})['id'] as String;
    final walletBefore = Finance(store).balance(Finance(store).accounts.firstWhere((a) => a.id == wallet));
    JarError mv(String id, bool deposit, num amount, [String? acc]) =>
        JarLedger.move(store, id: id, jarId: jarId, deposit: deposit, amount: amount, accountId: acc ?? wallet);
    expect(mv('dep-1', true, 300000), isNull);
    expect(mv('dep-1', true, 300000), isNull);
    expect(store.all(E.jarTransactions).where((r) => r['jarId'] == jarId).length, 1);
    expect(mv('par-1', true, 100000), isNull);
    expect(mv('w-over', false, 400001), startsWith('Vượt số dư'));
    expect(mv('w-all', false, 400000), isNull);
    expect(JarLedger.balance(store, jarId), 0);
    expect(mv('w-empty', false, 1), 'Hũ đã hết tiền');
    expect(mv('dep-usd', true, 10, usdAcc), contains('cùng tiền tệ'));
    expect(mv('dep-old', true, 10, archived), contains('đã lưu trữ'));
    expect(mv('dep-frac', true, 10.5), isNotNull);

    expect(mv('dep-2', true, 300000), isNull);
    expect(mv('w-2', false, 100000), isNull);
    final f = Finance(store);
    expect(f.jarSaved(jarId), 200000);
    expect(f.balance(f.accounts.firstWhere((a) => a.id == wallet)), walletBefore - 200000);
  });
}
