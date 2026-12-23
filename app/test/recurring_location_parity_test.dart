// Map V2a — GHI NHẬN sai khác về địa điểm của giao dịch định kỳ (KHÔNG đổi hành vi ở V2a, thống nhất ở V2b):
// - Thiết bị (runDueRecurringRules, app/lib/data/logic.dart) KHÔNG chép location / latitude / longitude của mẫu.
// - Máy chủ (RecurringRuleWorker.cs) CÓ chép — xem server/tests/LHT.Tests/RecurringLocationParityTests.cs.
// Hai nơi sinh cùng id tất định cho một kỳ, nên kỳ nào do máy chủ sinh trước sẽ mang địa điểm của mẫu, kỳ do thiết bị sinh thì không.
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:hive_ce/hive.dart';
import 'package:lht_money/core/format.dart';
import 'package:lht_money/data/local_store.dart';
import 'package:lht_money/data/logic.dart';
import 'package:lht_money/data/models.dart';

void main() {
  test('thiết bị: kỳ sinh từ mẫu có địa điểm KHÔNG mang địa điểm (máy chủ thì có) — ghi nhận, chưa sửa', () async {
    final dir = await Directory.systemTemp.createTemp('lht_rec_loc');
    Hive.init(dir.path);
    final store = LocalStore();
    await store.initForTest(filesDir: '${dir.path}/f');
    final acc = store.put(E.accounts, {'name': 'Ví thử', 'type': 1, 'currencyCode': 'VND'});
    final rule = store.put(E.recurringRules, {
      'name': 'Gửi xe thử',
      'templateJson': jsonEncode({
        'type': TxType.expense,
        'amount': 120000,
        'currencyCode': 'VND',
        'accountId': acc['id'],
        'location': 'Bãi xe thử',
        'latitude': 21.0285,
        'longitude': 105.8542,
      }),
      'rRule': 'FREQ=MONTHLY',
      'nextRunAt': toIso8601WithOffset(DateTime(2026, 12, 1, 8)),
      'isActive': true,
    });
    expect(runDueRecurringRules(store, now: DateTime(2026, 12, 1, 9)), 1);
    final tx = Txn(store.all(E.transactions).single);
    expect(tx.recurringRuleId, rule['id']);
    expect(tx.location, isNull, reason: 'thiết bị không chép địa điểm mẫu (máy chủ có chép) — thống nhất ở V2b');
    expect(tx.latitude, isNull);
    expect(tx.longitude, isNull);
    // Mẫu vẫn giữ địa điểm (không bị xoá) để V2b quyết định quy tắc chung.
    expect(RecurringRule(store.get(E.recurringRules, rule['id'])!).template['location'], 'Bãi xe thử');
    await Hive.close();
  });
}
