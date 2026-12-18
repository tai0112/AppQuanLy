// Giao dịch đã sửa trên web (cá nhân / quản trị) → máy chủ từ chối bản cũ hơn từ thiết bị (revision_conflict):
// không ghi đè máy chủ, không mất bản nháp, áp dụng lại dùng revision máy chủ.
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:hive_ce/hive.dart';
import 'package:lht_money/data/local_store.dart';

void main() {
  late LocalStore store;

  setUpAll(() async {
    final dir = await Directory.systemTemp.createTemp('lht_txn_conflict');
    Hive.init(dir.path);
    store = LocalStore();
    await store.initForTest(filesDir: '${dir.path}/f');
  });

  test('revision_conflict giữ bản nháp, bỏ bản máy, yêu cầu kéo đầy đủ', () {
    final rec = store.put(E.transactions, {
      'type': 1,
      'amount': 999,
      'accountId': 'a',
      'categoryId': 'c',
      'occurredAt': '2026-11-03T00:00:00Z',
      'note': 'nháp',
      'revision': 0,
    });
    final id = rec['id'] as String;
    expect(store.isDirty(E.transactions, id), isTrue);

    store.markRejected(E.transactions, id, 'revision_conflict');
    expect(store.isDirty(E.transactions, id), isFalse);
    expect(store.get(E.transactions, id), isNull);
    expect(store.meta('needFullPull'), '1');
    final drafts = store.txnConflicts();
    expect(drafts.single['id'], id);
    expect(drafts.single['amount'], 999);
    expect(drafts.single['note'], 'nháp');

    // Kéo bản máy chủ (đã sửa trên web, revision 1) → áp dụng lại bản nháp trên nền bản máy chủ
    store.applyRemote(E.transactions, {
      'id': id,
      'type': 1,
      'amount': 100000,
      'accountId': 'a',
      'categoryId': 'c',
      'occurredAt': '2026-11-03T00:00:00Z',
      'revision': 1,
    });
    expect(store.reapplyTxnConflict(id), isTrue);
    final now = store.get(E.transactions, id)!;
    expect(now['amount'], 999);
    expect(now['revision'], 1); // lần đẩy sau mang revision máy chủ → được chấp nhận
    expect(store.isDirty(E.transactions, id), isTrue);
    expect(store.txnConflicts(), isEmpty);
  });

  test('giữ bản web: bỏ bản nháp', () {
    final id = store.put(E.transactions, {'type': 1, 'amount': 5, 'accountId': 'a', 'categoryId': 'c', 'occurredAt': '2026-11-03T00:00:00Z'})['id'] as String;
    store.markRejected(E.transactions, id, 'revision_conflict');
    store.dismissTxnConflict(id);
    expect(store.txnConflicts().where((e) => e['id'] == id), isEmpty);
  });
}
