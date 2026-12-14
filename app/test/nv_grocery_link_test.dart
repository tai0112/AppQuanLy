// NV03: kế hoạch đi chợ tạo tối đa MỘT khoản chi — id tất định, trạng thái liên kết, gắn lại an toàn khi mất mạng / 409.
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:hive_ce/hive.dart';
import 'package:lht_money/data/api.dart';
import 'package:lht_money/data/grocery.dart';
import 'package:lht_money/data/local_store.dart';

ShoppingPlan plan({String id = 'plan-1', int revision = 3, String? tx}) =>
    ShoppingPlan({'id': id, 'name': 'Đi chợ', 'revision': revision, 'transactionId': tx, 'status': tx == null ? 'shopping' : 'done', 'items': <Object>[]});

void main() {
  late LocalStore store;
  setUp(() async {
    final dir = await Directory.systemTemp.createTemp('lht_nv03');
    Hive.init(dir.path);
    for (final b in ['records', 'meta', 'file_meta', 'local_files', 'outbox']) {
      if (Hive.isBoxOpen(b)) await Hive.box<String>(b).clear();
    }
    if (Hive.isBoxOpen('dirty')) await Hive.box<int>('dirty').clear();
    store = LocalStore();
    await store.initForTest(filesDir: '${dir.path}/files');
  });

  Map<String, dynamic> saveTx(String id) => store.put(E.transactions, {
    'id': id,
    'type': 1,
    'amount': 250000,
    'currencyCode': 'VND',
    'accountId': 'a',
    'occurredAt': DateTime(2026, 12, 14).toIso8601String(),
  });

  test('id giao dịch tất định theo kế hoạch (hai máy / bấm lại cùng id); khác kế hoạch khác id', () {
    expect(planTxId('plan-1'), planTxId('plan-1'));
    expect(planTxId('plan-1'), isNot(planTxId('plan-2')));
    expect(planNewTxId(store, 'plan-1'), planTxId('plan-1'));
  });

  test('trạng thái: chưa lưu → đã lưu chờ liên kết → đã liên kết; khác id → xung đột', () {
    final p = plan();
    expect(planTxState(store, p).state, PlanTxState.unsaved);
    saveTx(planNewTxId(store, p.id));
    final pending = planTxState(store, p);
    expect(pending.state, PlanTxState.pendingLink);
    expect(pending.txId, planTxId(p.id));
    expect(planTxState(store, plan(tx: planTxId(p.id))).state, PlanTxState.linked);
    expect(planTxState(store, plan(tx: 'giao-dich-may-khac')).state, PlanTxState.conflict);
  });

  test('giao dịch của kế hoạch bị người dùng xoá → không hồi sinh, lần tạo sau dùng id mới; không tự khớp giao dịch cũ theo tên / số tiền', () {
    final p = plan();
    // Giao dịch thường cùng tên / số tiền → KHÔNG được coi là của kế hoạch.
    store.put(E.transactions, {'type': 1, 'amount': 250000, 'currencyCode': 'VND', 'accountId': 'a', 'note': 'Đi chợ'});
    expect(planTxState(store, p).state, PlanTxState.unsaved);
    final first = planNewTxId(store, p.id);
    saveTx(first);
    store.remove(E.transactions, first);
    expect(planTxState(store, p).state, PlanTxState.unsaved);
    final second = planNewTxId(store, p.id);
    expect(second, isNot(first));
    expect(store.getAny(E.transactions, first)!['deletedAt'], isNotNull, reason: 'không xoá hẳn / không sửa bản đã xoá');
  });

  group('linkPlanTransaction', () {
    test('thành công → đã liên kết; chỉ gửi đúng id đã lưu', () async {
      final sent = <Map<String, dynamic>>[];
      final r = await linkPlanTransaction(
        plan(),
        'tx-1',
        patch: (id, body) async {
          sent.add(body);
          return plan(revision: 4, tx: body['transactionId'] as String);
        },
        reload: (id) async => fail('không cần tải lại'),
      );
      expect(r.state, PlanTxState.linked);
      expect(sent, [
        {'revision': 3, 'transactionId': 'tx-1'},
      ]);
    });

    test('mất mạng → chờ liên kết, KHÔNG báo thành công', () async {
      final r = await linkPlanTransaction(
        plan(),
        'tx-1',
        patch: (id, body) async => throw ApiException('Không có mạng', offline: true),
        reload: (id) async => fail('không tải lại khi mất mạng'),
      );
      expect(r.state, PlanTxState.pendingLink);
      expect(r.message, isNot(contains('Đã tạo và liên kết')));
      expect(r.message, contains('chưa liên kết'));
    });

    test('409, tải lại thấy đúng id (máy chủ đã lưu nhưng mất phản hồi) → xong', () async {
      final r = await linkPlanTransaction(
        plan(),
        'tx-1',
        patch: (id, body) async => throw ApiException('Xung đột', status: 409),
        reload: (id) async => plan(revision: 5, tx: 'tx-1'),
      );
      expect(r.state, PlanTxState.linked);
    });

    test('409, tải lại thấy id KHÁC (máy thứ hai) → dừng, báo rõ, không gửi lại', () async {
      var calls = 0;
      final r = await linkPlanTransaction(
        plan(),
        'tx-1',
        patch: (id, body) async {
          calls++;
          throw ApiException('Xung đột', status: 409);
        },
        reload: (id) async => plan(revision: 5, tx: 'tx-may-khac'),
      );
      expect(r.state, PlanTxState.conflict);
      expect(r.message, contains('giao dịch chi khác'));
      expect(calls, 1);
    });

    test('409 do phiên bản cũ, kế hoạch chưa gắn → thử lại một lần với phiên bản mới', () async {
      final revs = <int>[];
      final r = await linkPlanTransaction(
        plan(),
        'tx-1',
        patch: (id, body) async {
          revs.add(body['revision'] as int);
          if (revs.length == 1) throw ApiException('Xung đột', status: 409);
          return plan(revision: 7, tx: 'tx-1');
        },
        reload: (id) async => plan(revision: 6),
      );
      expect(r.state, PlanTxState.linked);
      expect(revs, [3, 6]);
    });

    test('409 liên tục, kế hoạch vẫn chưa gắn → dừng sau 2 lần (không lặp vô hạn), vẫn chờ liên kết', () async {
      var calls = 0;
      final r = await linkPlanTransaction(
        plan(),
        'tx-1',
        patch: (id, body) async {
          calls++;
          throw ApiException('Xung đột', status: 409);
        },
        reload: (id) async => plan(revision: 9),
      );
      expect(r.state, PlanTxState.pendingLink);
      expect(calls, 2);
    });
  });
}
