// Xoá hũ tiết kiệm → tiền đã nạp trả lại số dư tài khoản (xoá kèm lịch sử nạp),
// và dữ liệu cũ (hũ đã xoá nhưng lịch sử nạp còn) cũng không còn trừ vào số dư.
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:hive_ce/hive.dart';
import 'package:lht_money/data/local_store.dart';
import 'package:lht_money/data/logic.dart';
import 'package:lht_money/data/models.dart';

void main() {
  late LocalStore store;
  late String acc;
  setUp(() async {
    final dir = await Directory.systemTemp.createTemp('lht_jar_bal');
    Hive.init(dir.path);
    store = LocalStore();
    await store.initForTest(filesDir: '${dir.path}/f');
    store.put(E.appSettings, {'baseCurrencyCode': 'VND', 'financeMonthStartDay': 1});
    store.put(E.currencies, {'code': 'VND', 'name': 'VND', 'symbol': '₫', 'decimals': 0, 'isBase': true});
    acc = store.put(E.accounts, {'name': 'BIDV', 'type': 2, 'currencyCode': 'VND', 'openingBalance': 1000000})['id'] as String;
  });

  // Số dư của đúng tài khoản tạo trong test (hộp Hive dùng chung giữa các test nên không lấy tổng)
  double total() {
    final f = Finance(store);
    return f.balance(f.accounts.firstWhere((a) => a.id == acc));
  }

  test('nạp hũ trừ số dư; xoá hũ thì tiền quay lại tài khoản và lịch sử nạp bị xoá theo', () {
    final jar = store.put(E.savingsJars, {'name': 'Du lịch', 'targetAmount': 5000000})['id'] as String;
    store.put(E.jarTransactions, {'jarId': jar, 'accountId': acc, 'amount': 200000, 'occurredAt': DateTime.now().toIso8601String()});
    store.put(E.jarTransactions, {'jarId': jar, 'accountId': acc, 'amount': 5000, 'occurredAt': DateTime.now().toIso8601String()});
    expect(total(), 795000);
    expect(Finance(store).jarSaved(jar), 205000);

    store.remove(E.savingsJars, jar);
    expect(total(), 1000000);
    expect(store.all(E.jarTransactions).where((j) => j['jarId'] == jar), isEmpty, reason: 'lịch sử nạp xoá mềm theo hũ → đồng bộ việc xoá lên máy chủ');
  });

  test('dữ liệu cũ: hũ đã xoá nhưng lịch sử nạp vẫn còn → không trừ vào số dư', () {
    final jar = store.put(E.savingsJars, {'name': 'test'})['id'] as String;
    store.put(E.jarTransactions, {'jarId': jar, 'accountId': acc, 'amount': 200000, 'occurredAt': DateTime.now().toIso8601String()});
    // Mô phỏng bản cũ: chỉ đánh dấu xoá hũ, không xoá lịch sử
    store.put(E.savingsJars, {...store.get(E.savingsJars, jar)!, 'deletedAt': DateTime.now().toUtc().toIso8601String()});
    expect(store.all(E.jarTransactions).where((j) => j['jarId'] == jar), hasLength(1));
    expect(total(), 1000000);
  });
}
