// Map V2b — quy tắc địa điểm cố định của mẫu định kỳ đã THỐNG NHẤT giữa thiết bị (runDueRecurringRules / runRecurringNow,
// app/lib/data/logic.dart) và máy chủ (RecurringRuleWorker.TemplateLocation). Hai phía đọc CÙNG fixture
// server/tests/LHT.Tests/Fixtures/recurring_location_parity.json (máy chủ: RecurringLocationParityTests.cs) → cùng kết quả.
// Hai nơi sinh cùng id tất định cho một kỳ, nên kỳ nào do bên nào sinh trước cũng mang cùng địa điểm. Không sửa lịch sử.
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:hive_ce/hive.dart';
import 'package:lht_money/core/format.dart';
import 'package:lht_money/data/local_store.dart';
import 'package:lht_money/data/logic.dart';
import 'package:lht_money/data/models.dart';

List<Map<String, dynamic>> _cases() {
  final raw = File('../server/tests/LHT.Tests/Fixtures/recurring_location_parity.json').readAsStringSync();
  return [for (final c in (jsonDecode(raw) as Map)['cases'] as List) Map<String, dynamic>.from(c as Map)];
}

void main() {
  late Directory dir;
  late LocalStore store;
  late Map<String, dynamic> acc;

  setUp(() async {
    dir = await Directory.systemTemp.createTemp('lht_rec_loc');
    Hive.init(dir.path);
    store = LocalStore();
    await store.initForTest(filesDir: '${dir.path}/f');
    acc = store.put(E.accounts, {'name': 'Ví thử', 'type': 1, 'currencyCode': 'VND'});
  });
  tearDown(() async {
    await Hive.close();
    try {
      dir.deleteSync(recursive: true);
    } catch (_) {}
  });

  Map<String, dynamic> rule(String name, Map<String, dynamic> loc) => store.put(E.recurringRules, {
    'name': name,
    'templateJson': jsonEncode({'type': TxType.expense, 'amount': 120000, 'currencyCode': 'VND', 'accountId': acc['id'], ...loc}),
    'rRule': 'FREQ=MONTHLY',
    'nextRunAt': toIso8601WithOffset(DateTime(2026, 12, 1, 8)),
    'isActive': true,
  });

  void expectCase(Txn tx, Map<String, dynamic> c) {
    final e = c['expect'] as Map;
    expect(tx.location, e['location'], reason: c['name'] as String);
    expect(tx.latitude, (e['latitude'] as num?)?.toDouble(), reason: c['name'] as String);
    expect(tx.longitude, (e['longitude'] as num?)?.toDouble(), reason: c['name'] as String);
  }

  test('fixture chung: recurringTemplateLocation khớp kết quả máy chủ mong đợi', () {
    final cases = _cases();
    expect(cases.length, greaterThanOrEqualTo(8));
    for (final c in cases) {
      final l = recurringTemplateLocation(Map<String, dynamic>.from(c['template'] as Map));
      final e = c['expect'] as Map;
      expect(l.location, e['location'], reason: c['name'] as String);
      expect(l.latitude, (e['latitude'] as num?)?.toDouble(), reason: c['name'] as String);
      expect(l.longitude, (e['longitude'] as num?)?.toDouble(), reason: c['name'] as String);
    }
  });

  test('thiết bị (runDueRecurringRules) sinh kỳ mang địa điểm mẫu đúng như máy chủ', () {
    final byRule = <String, Map<String, dynamic>>{};
    for (final c in _cases()) {
      byRule[rule('Mẫu ${c['name']}', Map<String, dynamic>.from(c['template'] as Map))['id'] as String] = c;
    }
    expect(runDueRecurringRules(store, now: DateTime(2026, 12, 1, 9)), byRule.length);
    for (final t in store.all(E.transactions).map(Txn.new)) {
      expectCase(t, byRule[t.recurringRuleId]!);
    }
  });

  test('chạy ngay (runRecurringNow) dùng cùng quy tắc', () {
    final c = _cases().first;
    final r = rule('Gửi xe thử', Map<String, dynamic>.from(c['template'] as Map));
    final res = runRecurringNow(store, RecurringRule(r), now: DateTime(2026, 12, 1, 9));
    expect(res.error, isNull);
    expectCase(Txn(store.get(E.transactions, res.txId)!), c);
  });

  test('nhãn "Theo mẫu định kỳ": chỉ khi kỳ mang đúng địa điểm của mẫu; mẫu không địa điểm → không gắn nhãn', () {
    final tpl = {'location': ' Bãi xe thử ', 'latitude': 21.0285, 'longitude': 105.8542};
    expect(matchesTemplateLocation(tpl, 'Bãi xe thử', 21.0285, 105.8542), isTrue);
    expect(matchesTemplateLocation(tpl, 'Bãi xe khác', 21.0285, 105.8542), isFalse);
    expect(matchesTemplateLocation(tpl, 'Bãi xe thử', 21.03, 105.8542), isFalse);
    expect(matchesTemplateLocation(const {}, null, null, null), isFalse);
    expect(matchesTemplateLocation({'location': 'Lỗi GPS', 'latitude': 0, 'longitude': 0}, 'Lỗi GPS', null, null), isTrue);
  });

  test('không suy đoán lại lịch sử: kỳ cũ không địa điểm giữ nguyên khi mẫu có địa điểm', () {
    final r = rule('Gửi xe thử', {'location': 'Bãi xe thử', 'latitude': 21.0285, 'longitude': 105.8542});
    final old = store.put(E.transactions, {
      'type': TxType.expense,
      'amount': 120000,
      'currencyCode': 'VND',
      'accountId': acc['id'],
      'occurredAt': toIso8601WithOffset(DateTime(2026, 11, 1, 8)),
      'recurringRuleId': r['id'],
    });
    runDueRecurringRules(store, now: DateTime(2026, 12, 1, 9));
    final kept = Txn(store.get(E.transactions, old['id'] as String)!);
    expect(kept.location, isNull);
    expect(kept.latitude, isNull);
    expect(store.all(E.transactions).map(Txn.new).where((t) => t.id != kept.id).single.location, 'Bãi xe thử');
  });
}
