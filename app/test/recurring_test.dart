import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:hive_ce/hive.dart';
import 'package:lht_money/core/format.dart';
import 'package:lht_money/data/local_store.dart';
import 'package:lht_money/data/logic.dart';
import 'package:lht_money/data/models.dart';

void main() {
  group('Recurrence.nextOccurrence', () {
    test('DAILY với interval = 2', () {
      final from = DateTime(2026, 11, 25, 9, 30);
      final next = Recurrence.nextOccurrence('FREQ=DAILY;INTERVAL=2', from);
      expect(next, DateTime(2026, 11, 27, 9, 30));
    });

    test('WEEKLY chọn nhiều thứ (T2, T5)', () {
      // 2026-11-25 là Thứ 4 (weekday = 3)
      final from = DateTime(2026, 11, 25, 8, 0);
      final next1 = Recurrence.nextOccurrence('FREQ=WEEKLY;BYDAY=MO,TH', from);
      expect(next1, DateTime(2026, 11, 26, 8, 0)); // Thứ 5
      final next2 = Recurrence.nextOccurrence('FREQ=WEEKLY;BYDAY=MO,TH', next1);
      expect(next2, DateTime(2026, 11, 30, 8, 0)); // Thứ 2 tuần sau
    });

    test('MONTHLY kẹp ngày cuối tháng (31/01 -> 28/02)', () {
      final from = DateTime(2026, 1, 31, 10, 0);
      final next = Recurrence.nextOccurrence('FREQ=MONTHLY', from);
      expect(next, DateTime(2026, 2, 28, 10, 0));
    });

    test('YEARLY kẹp 29/02 -> 28/02 năm thường', () {
      final from = DateTime(2024, 2, 29, 7, 0);
      final next = Recurrence.nextOccurrence('FREQ=YEARLY', from);
      expect(next, DateTime(2025, 2, 28, 7, 0));
    });
  });

  group('NV06 ngày neo hằng tháng', () {
    List<String> chain(String rrule, DateTime from, int n) {
      final out = <String>[];
      var d = from;
      for (var i = 0; i < n; i++) {
        d = Recurrence.nextOccurrence(rrule, d);
        expect(d.hour, from.hour, reason: 'giữ giờ địa phương');
        expect(d.minute, from.minute);
        out.add(Fmt.isoDate(d));
      }
      return out;
    }

    test('neo 31: 31/01/2027 → 28/02 → 31/03 → 30/04', () {
      expect(chain('FREQ=MONTHLY;BYMONTHDAY=31', DateTime(2027, 1, 31, 8, 30), 3), ['2027-02-28', '2027-03-31', '2027-04-30']);
    });

    test('năm nhuận 2028 qua 29/02', () {
      expect(chain('FREQ=MONTHLY;BYMONTHDAY=31', DateTime(2028, 1, 31, 8), 3), ['2028-02-29', '2028-03-31', '2028-04-30']);
      expect(chain('FREQ=YEARLY;BYMONTHDAY=29', DateTime(2028, 2, 29, 8), 4), ['2029-02-28', '2030-02-28', '2031-02-28', '2032-02-29']);
    });

    test('neo 28 / 29 / 30', () {
      expect(chain('FREQ=MONTHLY;BYMONTHDAY=28', DateTime(2027, 1, 28, 8), 3), ['2027-02-28', '2027-03-28', '2027-04-28']);
      expect(chain('FREQ=MONTHLY;BYMONTHDAY=29', DateTime(2027, 1, 29, 8), 3), ['2027-02-28', '2027-03-29', '2027-04-29']);
      expect(chain('FREQ=MONTHLY;BYMONTHDAY=30', DateTime(2027, 1, 30, 8), 3), ['2027-02-28', '2027-03-30', '2027-04-30']);
    });

    test('cách 2 tháng và qua năm mới', () {
      expect(chain('FREQ=MONTHLY;INTERVAL=2;BYMONTHDAY=31', DateTime(2027, 12, 31, 8), 3), ['2028-02-29', '2028-04-30', '2028-06-30']);
      expect(chain('FREQ=MONTHLY;BYMONTHDAY=31', DateTime(2027, 11, 30, 8), 3), ['2027-12-31', '2028-01-31', '2028-02-29']);
    });

    test('quy tắc cũ không có neo: không đoán, giữ cách tính cũ', () {
      expect(chain('FREQ=MONTHLY', DateTime(2027, 1, 31, 8), 2), ['2027-02-28', '2027-03-28']);
    });

    Future<LocalStore> openStore() async {
      final tempDir = await Directory.systemTemp.createTemp('lht_test_anchor_');
      Hive.init(tempDir.path);
      final store = LocalStore();
      await store.initForTest(filesDir: '${tempDir.path}/files');
      addTearDown(Hive.close); // không để dữ liệu sang test khác (hộp Hive dùng chung theo tên)
      return store;
    }

    test('chạy bù nhiều kỳ: neo 31 sinh đúng 31/01, 28/02, 31/03 (không trôi về 28)', () async {
      final store = await openStore();
      final acc = store.put(E.accounts, {'name': 'Ví', 'type': 1, 'currencyCode': 'VND'});
      final rule = store.put(E.recurringRules, {
        'name': 'Tiền nhà',
        'templateJson': jsonEncode({'type': TxType.expense, 'amount': 1000, 'currencyCode': 'VND', 'accountId': acc['id']}),
        'rRule': Recurrence.build('MONTHLY', monthDay: 31),
        'nextRunAt': toIso8601WithOffset(DateTime(2027, 1, 31, 8)),
        'isActive': true,
      });
      expect(runDueRecurringRules(store, now: DateTime(2027, 4, 15, 9)), 3);
      final days = store.all(E.transactions).map(Txn.new).where((t) => t.recurringRuleId == rule['id']).map((t) => Fmt.isoDate(t.occurredAt)).toList()..sort();
      expect(days, ['2027-01-31', '2027-02-28', '2027-03-31']);
      expect(Fmt.isoDate(RecurringRule(store.get(E.recurringRules, rule['id'] as String)!).nextRunAt.toLocal()), '2027-04-30');
    });

    test('mở lại sau đồng bộ (bản từ máy chủ): neo vẫn còn trong rRule, kỳ kế tiếp đúng', () async {
      final store = await openStore();
      final acc = store.put(E.accounts, {'name': 'Ví', 'type': 1, 'currencyCode': 'VND'});
      final id = 'rule-anchor-sync';
      // Máy chủ trả về quy tắc (khoá rRule, giờ UTC) sau khi kỳ 28/02 đã chạy ở máy khác.
      store.applyRemote(E.recurringRules, {
        'id': id,
        'name': 'Tiền nhà',
        'templateJson': jsonEncode({'type': TxType.expense, 'amount': 1000, 'currencyCode': 'VND', 'accountId': acc['id']}),
        'rRule': 'FREQ=MONTHLY;BYMONTHDAY=31',
        'nextRunAt': DateTime(2027, 2, 28, 8).toUtc().toIso8601String(),
        'isActive': true,
        'updatedAt': DateTime.now().toUtc().toIso8601String(),
      });
      final r = RecurringRule(store.get(E.recurringRules, id)!);
      expect(Recurrence.anchorDay(r.rrule), 31);
      expect(Recurrence.nextOccurrence(r.rrule, r.nextRunAt.toLocal()), DateTime(2027, 3, 31, 8));
    });
  });

  group('runDueRecurringRules', () {
    test('tự sinh các kỳ đến hạn và chống trùng tuyệt đối khi chạy lại', () async {
      final tempDir = await Directory.systemTemp.createTemp('lht_test_rec_');
      Hive.init(tempDir.path);
      final store = LocalStore();
      await store.initForTest(filesDir: '${tempDir.path}/files');

      final acc = store.put(E.accounts, {'name': 'Ví chính', 'type': 1, 'currencyCode': 'VND'});
      final cat = store.put(E.categories, {'name': 'Tiền nhà', 'type': 1});

      final rule = store.put(E.recurringRules, {
        'name': 'Tiền nhà',
        'templateJson': jsonEncode({'type': TxType.expense, 'amount': 3500000, 'currencyCode': 'VND', 'accountId': acc['id'], 'categoryId': cat['id']}),
        'rRule': 'FREQ=DAILY',
        'nextRunAt': toIso8601WithOffset(DateTime(2026, 11, 23, 8, 0)),
        'isActive': true,
      });

      final now = DateTime(2026, 11, 25, 10, 0);
      final created1 = runDueRecurringRules(store, now: now);
      expect(created1, 3); // 23, 24, 25
      expect(store.all(E.transactions).length, 3);

      final updatedRule = RecurringRule(store.get(E.recurringRules, rule['id'])!);
      expect(updatedRule.nextRunAt.toLocal().day, 26);

      // Chạy lại cùng thời điểm hoặc đặt lùi nextRunAt về 23 -> vẫn không sinh trùng
      final created2 = runDueRecurringRules(store, now: now);
      expect(created2, 0);
      expect(store.all(E.transactions).length, 3);
    });
  });
}
