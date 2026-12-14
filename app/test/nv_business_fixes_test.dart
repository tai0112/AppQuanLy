// Hồi quy 7 nghiệp vụ tiền tệ / định mức / định kỳ (NV01, NV02, NV05, NV06, NV07).
// Các test có nhãn "[trước]" đã chạy trên mã gốc 41e3c4f và FAIL (bằng chứng lỗi), sau khi sửa phải PASS.
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:hive_ce/hive.dart';
import 'package:lht_money/core/format.dart';
import 'package:lht_money/data/local_store.dart';
import 'package:lht_money/data/logic.dart';
import 'package:lht_money/data/models.dart';
import 'package:lht_money/providers.dart';

late LocalStore store;
late String vnd, usd, usd2, cat;

String _day(DateTime d) => Fmt.isoDate(d);

Map<String, dynamic> _rate(String from, String to, num rate, DateTime day) =>
    store.put(E.exchangeRates, {'fromCode': from, 'toCode': to, 'rate': rate, 'effectiveDate': _day(day)});

Map<String, dynamic> _tx(Map<String, dynamic> m) => store.put(E.transactions, m);

void main() {
  setUp(() async {
    final dir = await Directory.systemTemp.createTemp('lht_nv');
    Hive.init(dir.path);
    for (final b in ['records', 'meta', 'file_meta', 'local_files', 'outbox']) {
      if (Hive.isBoxOpen(b)) await Hive.box<String>(b).clear();
    }
    if (Hive.isBoxOpen('dirty')) await Hive.box<int>('dirty').clear();
    store = LocalStore();
    await store.initForTest(filesDir: '${dir.path}/files');
    services = Services.forTest(store);
    store.put(E.appSettings, {'baseCurrencyCode': 'VND', 'financeMonthStartDay': 1, 'firstDayOfWeek': 1});
    store.put(E.currencies, {'code': 'VND', 'name': 'VND', 'symbol': '₫', 'decimals': 0, 'symbolPosition': 1, 'isBase': true});
    store.put(E.currencies, {'code': 'USD', 'name': 'USD', 'symbol': r'$', 'decimals': 2, 'symbolPosition': 0});
    vnd = store.put(E.accounts, {'name': 'Ví VND', 'type': 1, 'currencyCode': 'VND', 'openingBalance': 0, 'sortOrder': 0})['id'] as String;
    usd = store.put(E.accounts, {'name': 'Ví USD', 'type': 1, 'currencyCode': 'USD', 'openingBalance': 0, 'sortOrder': 1})['id'] as String;
    usd2 = store.put(E.accounts, {'name': 'Ví USD 2', 'type': 1, 'currencyCode': 'USD', 'openingBalance': 0, 'sortOrder': 2})['id'] as String;
    cat = store.put(E.categories, {'name': 'Ăn', 'type': 1})['id'] as String;
    store.setMeta('txAutoLocation', 'off');
  });

  // ───────────────────────── NV01 chuyển khác tiền tệ
  group('NV01', () {
    final day = DateTime(2026, 12, 10, 9);

    test('[trước] chỉ có tỷ giá NGÀY MAI → không quy đổi, không dùng tỷ giá tương lai', () {
      _rate('USD', 'VND', 25000, day.add(const Duration(days: 1)));
      final f = Finance(store);
      expect(f.tryConvert(100, 'USD', 'VND', day), isNull);
      final r = f.transferToAmount(amount: 100, from: 'USD', to: 'VND', manualText: '', at: day);
      expect(r.ok, isFalse);
      expect(r.missingRate, isTrue);
      expect(r.error, contains('USD→VND'));
    });

    test('tỷ giá cùng ngày giao dịch (00:00) được dùng; 100 USD × 25.000 = 2.500.000 ₫', () {
      _rate('USD', 'VND', 25000, day);
      final r = Finance(store).transferToAmount(amount: 100, from: 'USD', to: 'VND', manualText: '', at: day);
      expect(r.value, 2500000);
    });

    test('không có tỷ giá → không bao giờ coi 1 USD = 1 ₫', () {
      final r = Finance(store).transferToAmount(amount: 100, from: 'USD', to: 'VND', manualText: '', at: day);
      expect(r.value, isNull);
      expect(r.ok, isFalse);
    });

    test('nhập tay 2.490.000 → lưu đúng 2.490.000 (không bị tỷ giá ghi đè)', () {
      _rate('USD', 'VND', 25000, day);
      final r = Finance(store).transferToAmount(amount: 100, from: 'USD', to: 'VND', manualText: '2.490.000', at: day);
      expect(r.value, 2490000);
    });

    test('nhập 0 / chữ / số âm → lỗi, không lưu', () {
      _rate('USD', 'VND', 25000, day);
      final f = Finance(store);
      for (final s in ['0', '0,00', 'abc', '-5']) {
        final r = f.transferToAmount(amount: 100, from: 'USD', to: 'VND', manualText: s, at: day);
        expect(r.ok, isFalse, reason: s);
      }
    });

    test('chiều ngược VND → USD dùng tỷ giá USD→VND, giữ 2 số lẻ', () {
      _rate('USD', 'VND', 25300, day);
      final r = Finance(store).transferToAmount(amount: 2000000, from: 'VND', to: 'USD', manualText: '', at: day);
      expect(r.value, 79.05); // 2.000.000 / 25.300 = 79,0513…
    });

    test('lịch sử: giao dịch ngày 01/12 dùng tỷ giá 30/11, không dùng tỷ giá mới hơn', () {
      _rate('USD', 'VND', 25000, DateTime(2026, 11, 30));
      _rate('USD', 'VND', 26000, DateTime(2026, 12, 5));
      final f = Finance(store);
      expect(f.transferToAmount(amount: 10, from: 'USD', to: 'VND', manualText: '', at: DateTime(2026, 12, 1, 23, 59)).value, 250000);
      expect(f.transferToAmount(amount: 10, from: 'USD', to: 'VND', manualText: '', at: DateTime(2026, 12, 5)).value, 260000);
    });

    test('cùng tiền tệ → giữ hành vi cũ (không có số tiền nhận riêng)', () {
      final r = Finance(store).transferToAmount(amount: 100, from: 'USD', to: 'USD', manualText: '', at: day);
      expect(r.ok, isTrue);
      expect(r.value, isNull);
    });

    test('bản ghi cũ khác tiền tệ thiếu toAmount → cần đối soát; cùng tiền tệ thì không', () {
      final legacy = _tx({
        'type': TxType.transfer,
        'amount': 100,
        'currencyCode': 'USD',
        'accountId': usd,
        'toAccountId': vnd,
        'occurredAt': toIso8601WithOffset(day),
      });
      final same = _tx({
        'type': TxType.transfer,
        'amount': 100,
        'currencyCode': 'USD',
        'accountId': usd,
        'toAccountId': usd2,
        'occurredAt': toIso8601WithOffset(day),
      });
      final f = Finance(store);
      expect(f.needsReconcile(Txn(legacy)), isTrue);
      expect(f.needsReconcile(Txn(same)), isFalse);
    });
  });

  // ───────────────────────── NV07 giữ số lẻ
  group('NV07', () {
    test('làm tròn theo số lẻ tiền đích: 0,01 / 12,75 / 1.234,56 USD, VND số nguyên', () {
      final f = Finance(store);
      final at = DateTime(2026, 12, 1);
      for (final (text, want) in [('0,01', 0.01), ('12,75', 12.75), ('1.234,56', 1234.56)]) {
        expect(
          f.transferToAmount(amount: 1, from: 'VND', to: 'USD', manualText: text, at: at).value,
          want,
          reason: text,
        );
        expect(amountText(want), text, reason: 'hiển thị lại đúng $text');
      }
      expect(f.transferToAmount(amount: 1, from: 'USD', to: 'VND', manualText: '2.490.000', at: at).value, 2490000);
      expect(amountText(2490000), '2.490.000');
    });
  });

  // ───────────────────────── NV05 định mức thiếu tỷ giá
  group('NV05', () {
    final now = DateTime(2026, 12, 12, 10);
    Map<String, dynamic> budget(Map<String, dynamic> extra) => store.put(E.budgets, {
      'name': 'Định mức',
      'scope': 1,
      'period': 3,
      'limitAmount': 1000000,
      'currencyCode': 'VND',
      'warnPercent': 80,
      'isActive': true,
      ...extra,
    });
    void spend(num amount, String code, String acc, [DateTime? at]) =>
        _tx({'type': 1, 'amount': amount, 'currencyCode': code, 'accountId': acc, 'categoryId': cat, 'occurredAt': toIso8601WithOffset(at ?? now)});

    test('[trước] 300.000 ₫ + 10 USD thiếu tỷ giá → đã tính 300.000, còn 1 giao dịch thiếu (không phải 300.010)', () {
      final b = Budget(budget({}));
      spend(300000, 'VND', vnd);
      spend(10, 'USD', usd);
      final f = Finance(store);
      expect(f.budgetSpent(b, now), 300000);
      final st = f.budgetStatus(b, now);
      expect(st.missing, 1);
      expect(st.pairs, ['USD→VND']);
      expect(st.within, isFalse, reason: 'thiếu dữ liệu → không kết luận "trong định mức"');
      expect(f.budgetMissingText(st, 'VND'), 'Đã tính 300.000 ₫ · còn 1 giao dịch thiếu tỷ giá');
    });

    test('thêm tỷ giá 25.000 → tổng 550.000, hết cảnh báo thiếu (tính lại theo tỷ giá)', () {
      final b = Budget(budget({}));
      spend(300000, 'VND', vnd);
      final t = _tx({'type': 1, 'amount': 10, 'currencyCode': 'USD', 'accountId': usd, 'categoryId': cat, 'occurredAt': toIso8601WithOffset(now)});
      expect(Finance(store).budgetWarnings(Txn(t)).single, contains('còn 1 giao dịch thiếu tỷ giá'));
      _rate('USD', 'VND', 25000, DateTime(2026, 12, 1));
      final f = Finance(store);
      final st = f.budgetStatus(b, now);
      expect(st.spent, 550000);
      expect(st.complete, isTrue);
      expect(f.budgetWarnings(Txn(t)), isEmpty);
    });

    test('phần đã biết đã vượt → vẫn cảnh báo "Đã vượt" dù còn thiếu tỷ giá', () {
      budget({'limitAmount': 200000});
      spend(300000, 'VND', vnd);
      final t = _tx({'type': 1, 'amount': 10, 'currencyCode': 'USD', 'accountId': usd, 'categoryId': cat, 'occurredAt': toIso8601WithOffset(now)});
      final w = Finance(store).budgetWarnings(Txn(t)).single;
      expect(w, startsWith('Đã vượt'));
      expect(w, contains('thiếu tỷ giá'));
    });

    test('định mức theo danh mục / tài khoản / năm đều đếm giao dịch thiếu tỷ giá', () {
      final byCat = Budget(budget({'scope': 2, 'refId': cat}));
      final byAcc = Budget(budget({'scope': 3, 'refId': usd}));
      final byYear = Budget(budget({'period': 4}));
      spend(10, 'USD', usd);
      spend(5, 'USD', usd, DateTime(2026, 3, 1, 9)); // khác tháng, cùng năm
      final f = Finance(store);
      expect(f.budgetStatus(byCat, now).missing, 1);
      expect(f.budgetStatus(byAcc, now).missing, 1);
      expect(f.budgetStatus(byYear, now).missing, 2);
      expect(f.budgetStatus(byAcc, now).spent, 0);
    });
  });

  // ───────────────────────── NV06 ngày neo
  group('NV06', () {
    test('[trước] neo 31: 28/02 → 31/03 (không trôi về 28)', () {
      expect(Recurrence.nextOccurrence('FREQ=MONTHLY;BYMONTHDAY=31', DateTime(2027, 2, 28, 8)), DateTime(2027, 3, 31, 8));
    });

    test('Recurrence.build lưu neo cho tháng / năm, không cho ngày / tuần', () {
      expect(Recurrence.build('MONTHLY', monthDay: 31), 'FREQ=MONTHLY;BYMONTHDAY=31');
      expect(Recurrence.build('YEARLY', monthDay: 29), 'FREQ=YEARLY;BYMONTHDAY=29');
      expect(Recurrence.build('DAILY', monthDay: 31), 'FREQ=DAILY');
      expect(Recurrence.build('MONTHLY'), 'FREQ=MONTHLY');
      expect(Recurrence.anchorDay('FREQ=MONTHLY'), isNull);
      expect(Recurrence.describe('FREQ=MONTHLY;BYMONTHDAY=31'), 'Hằng tháng (ngày 31)');
    });
  });

  // ───────────────────────── NV02 định kỳ khác tiền tệ (phía app)
  group('NV02', () {
    Map<String, dynamic> rule(DateTime due, {String? to, String rrule = 'FREQ=MONTHLY', String currency = 'USD'}) => store.put(E.recurringRules, {
      'name': 'Gửi tiền',
      'templateJson': jsonEncode({'type': TxType.transfer, 'amount': 100, 'currencyCode': currency, 'accountId': usd, 'toAccountId': to ?? vnd}),
      'rRule': rrule,
      'nextRunAt': toIso8601WithOffset(due),
      'isActive': true,
    });
    List<Txn> of(Map<String, dynamic> r) =>
        store.all(E.transactions).map(Txn.new).where((t) => t.recurringRuleId == r['id']).toList()..sort((a, b) => a.occurredAt.compareTo(b.occurredAt));

    test('[trước] tự chạy có toAmount theo tỷ giá ngày đến hạn', () {
      final due = DateTime(2026, 11, 5, 8);
      _rate('USD', 'VND', 25000, due);
      final r = rule(due);
      runDueRecurringRules(store, now: DateTime(2026, 11, 5, 10));
      expect(of(r).single.toAmount, 2500000);
    });

    test('2 kỳ 100 USD, tỷ giá 25.000 rồi 25.500 → 2.500.000 rồi 2.550.000; chạy lại không trùng, không tính lại', () {
      final due1 = DateTime(2026, 10, 31, 8);
      _rate('USD', 'VND', 25000, due1);
      _rate('USD', 'VND', 25500, DateTime(2026, 11, 30));
      final r = rule(due1, rrule: 'FREQ=MONTHLY;BYMONTHDAY=31');
      expect(runDueRecurringRules(store, now: DateTime(2026, 12, 14, 9)), 2);
      final txs = of(r);
      expect(txs.map((t) => t.toAmount), [2500000, 2550000]);
      expect(txs.map((t) => t.occurredAt), [DateTime(2026, 10, 31, 8), DateTime(2026, 11, 30, 8)]);
      _rate('USD', 'VND', 30000, DateTime(2026, 10, 1)); // tỷ giá cũ thêm sau → kỳ đã ghi không bị tính lại
      expect(runDueRecurringRules(store, now: DateTime(2026, 12, 14, 9)), 0);
      expect(of(r).map((t) => t.toAmount), [2500000, 2550000]);
      expect(RecurringRule(store.get(E.recurringRules, r['id'] as String)!).nextRunAt.toLocal(), DateTime(2026, 12, 31, 8));
    });

    test('thiếu tỷ giá kỳ đầu → kỳ chờ có lý do, không ghi, không bỏ kỳ; quy tắc khác vẫn chạy; thêm tỷ giá → mỗi kỳ đúng 1 bản ghi', () {
      final due1 = DateTime(2026, 10, 31, 8);
      final r = rule(due1, rrule: 'FREQ=MONTHLY;BYMONTHDAY=31');
      final other = store.put(E.recurringRules, {
        'name': 'Điện',
        'templateJson': jsonEncode({'type': TxType.expense, 'amount': 1000, 'currencyCode': 'VND', 'accountId': vnd, 'categoryId': cat}),
        'rRule': 'FREQ=MONTHLY',
        'nextRunAt': toIso8601WithOffset(DateTime(2026, 12, 1, 8)),
        'isActive': true,
      });
      final now = DateTime(2026, 12, 14, 9);
      expect(runDueRecurringRules(store, now: now), 1);
      expect(of(r), isEmpty);
      expect(of(other).length, 1);
      final pending = RecurringRule(store.get(E.recurringRules, r['id'] as String)!);
      expect(pending.nextRunAt.toLocal(), due1);
      expect(recurringPendingReason(Finance(store), pending, now: now), contains('Chờ tỷ giá USD→VND'));
      expect(runDueRecurringRules(store, now: now), 0);

      _rate('USD', 'VND', 25000, DateTime(2026, 10, 1));
      expect(runDueRecurringRules(store, now: now), 2);
      expect(runDueRecurringRules(store, now: now), 0);
      final txs = of(r);
      expect(txs.length, 2);
      expect(txs.map((t) => t.id).toSet().length, 2);
      expect(txs.map((t) => t.id), [
        recurringOccurrenceId(r['id'] as String, DateTime(2026, 10, 31, 8)),
        recurringOccurrenceId(r['id'] as String, DateTime(2026, 11, 30, 8)),
      ]);
    });

    test('tài khoản nhận: không có / trùng nguồn / tiền tệ mẫu sai → kỳ chờ, không ghi', () {
      final due = DateTime(2026, 12, 1, 8);
      final now = DateTime(2026, 12, 1, 9);
      _rate('USD', 'VND', 25000, due);
      final missing = rule(due, to: 'khong-co');
      final same = rule(due, to: usd);
      final wrongCur = rule(due, currency: 'VND');
      expect(runDueRecurringRules(store, now: now), 0);
      final f = Finance(store);
      expect(recurringPendingReason(f, RecurringRule(missing), now: now), 'Chưa có tài khoản nhận');
      expect(recurringPendingReason(f, RecurringRule(same), now: now), 'Tài khoản nhận trùng tài khoản nguồn');
      expect(recurringPendingReason(f, RecurringRule(wrongCur), now: now), contains('khác tài khoản nguồn'));
    });

    test('"Chạy ngay": id theo ngày đến hạn (không theo hôm nay) → tự chạy sau đó không trùng; thiếu tỷ giá thì báo lỗi', () {
      final due = DateTime(2026, 12, 20, 8); // chưa tới hạn
      final r = RecurringRule(rule(due));
      final now = DateTime(2026, 12, 14, 9);
      expect(runRecurringNow(store, r, now: now).error, contains('Chờ tỷ giá'));
      expect(of(r.m), isEmpty);
      _rate('USD', 'VND', 25000, DateTime(2026, 12, 14));
      final res = runRecurringNow(store, r, now: now);
      expect(res.error, isNull);
      expect(res.txId, recurringOccurrenceId(r.id, due));
      final t = of(r.m).single;
      expect(t.toAmount, 2500000);
      expect(t.occurredAt, now, reason: 'chạy sớm ghi ngày hôm nay, quy đổi theo tỷ giá hôm nay');
      // Tới hạn, tự chạy: kỳ 20/12 đã có → không sinh thêm.
      store.put(E.recurringRules, {...r.m, 'nextRunAt': toIso8601WithOffset(due)});
      expect(runDueRecurringRules(store, now: DateTime(2026, 12, 20, 9)), 0);
      expect(of(r.m).length, 1);
    });

    test('cùng tiền tệ (USD → USD) vẫn chạy như cũ, không có toAmount', () {
      final due = DateTime(2026, 12, 1, 8);
      final r = rule(due, to: usd2);
      expect(runDueRecurringRules(store, now: DateTime(2026, 12, 1, 9)), 1);
      expect(of(r).single.toAmount, isNull);
    });
  });
}
