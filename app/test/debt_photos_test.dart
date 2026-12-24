// Đợt 2 — ảnh chứng từ riêng cho từng khoản nợ và từng lần thu / trả (OwnerType 7 / 8), tra cứu theo cặp (loại, id chủ).
import 'dart:io';
import 'dart:typed_data';

import 'package:dio/dio.dart' show CancelToken, ProgressCallback;
import 'package:flutter_test/flutter_test.dart';
import 'package:hive_ce/hive.dart';
import 'package:lht_money/data/api.dart';
import 'package:lht_money/data/debt_actions.dart';
import 'package:lht_money/data/local_store.dart';
import 'package:lht_money/data/logic.dart';
import 'package:lht_money/data/models.dart';
import 'package:lht_money/data/sync.dart';
import 'package:lht_money/providers.dart';

/// Máy chủ giả: ghi lại các lượt đẩy / tải lên; từ chối theo cấu hình.
class _Server extends ApiClient {
  _Server(super.store);
  final pushes = <List<Map<String, dynamic>>>[];
  final uploaded = <String>[];
  final rejectUpload = <String, int>{}; // fileId → mã HTTP
  final reject = <String, String>{}; // id bản ghi → lý do

  @override
  bool get isLoggedIn => true;

  @override
  Future<Map<String, dynamic>> upload(String id, Uint8List bytes, String mime, String name, {ProgressCallback? onProgress, CancelToken? cancelToken}) async {
    final status = rejectUpload[id];
    if (status != null) throw ApiException('Ảnh tối đa 15MB', status: status);
    uploaded.add(id);
    return {'id': id};
  }

  @override
  Future<T> get<T>(String path, {Map<String, dynamic>? query, CancelToken? cancelToken}) async =>
      {'changes': <String, dynamic>{}, 'serverTime': DateTime.now().toUtc().toIso8601String()} as T;

  @override
  Future<T> post<T>(String path, [Object? body]) async {
    final changes = ((body as Map)['changes'] as List).cast<Map<String, dynamic>>();
    pushes.add(changes);
    final accepted = <String>[], rejected = <Map<String, dynamic>>[];
    for (final c in changes) {
      final id = (c['data'] as Map)['id'] as String;
      final r = reject[id];
      if (r == null) {
        accepted.add(id);
      } else {
        rejected.add({'entity': c['entity'], 'id': id, 'reason': r});
      }
    }
    return {'accepted': accepted, 'rejected': rejected} as T;
  }

  List<String> pushedIds(String entity) => [
    for (final p in pushes)
      for (final c in p)
        if (c['entity'] == entity) (c['data'] as Map)['id'] as String,
  ];
}

void main() {
  late Directory dir;
  late LocalStore store;
  late _Server server;
  late SyncEngine sync;
  final added = <String>[]; // ảnh đã thêm trong ca

  setUp(() async {
    dir = await Directory.systemTemp.createTemp('lht_debt_photos');
    Hive.init(dir.path);
    store = LocalStore();
    await store.initForTest(filesDir: '${dir.path}/files');
    services = Services.forTest(store);
    store.put(E.appSettings, {'baseCurrencyCode': 'VND', 'financeMonthStartDay': 1, 'firstDayOfWeek': 1});
    store.put(E.currencies, {'code': 'VND', 'name': 'VND', 'symbol': '₫', 'decimals': 0, 'symbolPosition': 1, 'isBase': true});
    server = _Server(store);
    sync = SyncEngine(store, server);
  });

  /// Chờ mọi ảnh của ca ghi xong xuống đĩa (kể cả ảnh đã huỷ tải) — không đoán số mili giây.
  Future<void> written() async {
    for (final id in added) {
      await store.readUploadBytes(id);
    }
  }

  tearDown(() async {
    sync.dispose();
    await written(); // xoá thư mục khi ảnh còn đang ghi → lỗi đổi tên tệp
    added.clear();
    await Hive.close();
    await dir.delete(recursive: true);
  });

  Uint8List img() => Uint8List.fromList([0xFF, 0xD8, 0xFF, 0xE0, 1, 2, 3, 4]);
  String photo() {
    final id = store.addFile(img(), 'image/jpeg');
    added.add(id);
    return id;
  }

  List<String> files(Finance f, int type, String id) => [for (final a in f.photosFor(type, id)) a.fileId];

  for (final kind in [DebtKind.lend, DebtKind.borrow]) {
    for (final linked in [true, false]) {
      test('ví dụ 10 triệu (${kind == DebtKind.lend ? 'cho vay' : 'đi vay'}, ${linked ? 'có' : 'không'} liên kết): ảnh đúng chủ, gỡ ảnh không đổi tiền', () {
        final accId = linked
            ? store.put(E.accounts, {'name': 'VCB', 'type': 2, 'currencyCode': 'VND', 'openingBalance': 20000000, 'includeInTotal': true})['id'] as String
            : null;
        final at = DateTime(2026, 12, 1, 9);
        final debt =
            DebtActions.saveDebt(store, kind: kind, person: 'Bạn A', amount: 10000000, currencyCode: 'VND', accountId: accId, occurredAt: at)['id'] as String;
        final loan = photo();
        DebtPhotos.setPhotos(store, AttachmentOwner.debt, debt, [loan]);
        final p3 = DebtActions.savePayment(store, debtId: debt, amount: 3000000, accountId: accId, occurredAt: at)['id'] as String;
        final t1 = photo(), t2 = photo();
        DebtPhotos.setPhotos(store, AttachmentOwner.debtPayment, p3, [t1, t2]);
        final p2 = DebtActions.savePayment(store, debtId: debt, amount: 2000000, accountId: accId, occurredAt: at)['id'] as String;
        final r = photo();
        DebtPhotos.setPhotos(store, AttachmentOwner.debtPayment, p2, [r]);

        var f = Finance(store);
        final balanceBefore = accId == null ? null : f.balance(f.account(accId)!);
        final txCount = store.all(E.transactions).length;
        expect(f.debtRemaining(f.debt(debt)!), 5000000);
        expect(files(f, AttachmentOwner.debt, debt), [loan]); // giấy vay ở ảnh gốc, không lẫn ảnh thanh toán
        expect(files(f, AttachmentOwner.debtPayment, p3), [t1, t2]);
        expect(files(f, AttachmentOwner.debtPayment, p2), [r]);
        expect(files(f, AttachmentOwner.debtPayment, debt), isEmpty); // không dùng debtId làm chủ ảnh thanh toán

        // Gỡ một ảnh: tiền, ngày, số dư, số giao dịch giữ nguyên.
        DebtPhotos.remove(store, f.photosFor(AttachmentOwner.debtPayment, p3).last);
        f = Finance(store);
        expect(files(f, AttachmentOwner.debtPayment, p3), [t1]);
        expect(f.debtRemaining(f.debt(debt)!), 5000000);
        expect(f.debtPaymentsOf(debt).firstWhere((p) => p.id == p3).occurredAt, at);
        expect(store.all(E.transactions).length, txCount);
        if (accId != null) expect(f.balance(f.account(accId)!), balanceBefore);

        // Xoá lần 2 triệu → còn 7 triệu, chỉ ảnh biên nhận của lần đó mất.
        DebtActions.deletePayment(store, p2);
        f = Finance(store);
        expect(f.debtRemaining(f.debt(debt)!), 7000000);
        expect(files(f, AttachmentOwner.debtPayment, p2), isEmpty);
        expect(files(f, AttachmentOwner.debtPayment, p3), [t1]);
        expect(files(f, AttachmentOwner.debt, debt), [loan]);

        // Xoá cả khoản nợ → ảnh gốc và ảnh mọi lần thu trả đều bị gỡ.
        DebtActions.deleteDebt(store, debt);
        f = Finance(store);
        expect(store.all(E.attachments).where((a) => AttachmentOwner.of(a) >= AttachmentOwner.debt), isEmpty);
      });
    }
  }

  test('cùng GUID ở loại khác: xoá khoản nợ không đụng ảnh giao dịch; dòng giao dịch không hiện ảnh nợ; bản ghi cũ thiếu ownerType = ảnh giao dịch', () {
    final acc = store.put(E.accounts, {'name': 'Ví', 'type': 1, 'currencyCode': 'VND', 'openingBalance': 0, 'includeInTotal': true})['id'] as String;
    const shared = '0190aaaa-0000-7000-8000-000000000001';
    store.put(E.transactions, {
      'id': shared,
      'type': 2,
      'amount': 50000,
      'currencyCode': 'VND',
      'accountId': acc,
      'occurredAt': DateTime(2026, 12, 1).toIso8601String(),
    });
    store.put(E.attachments, {'ownerId': shared, 'fileId': 'f-old', 'sortOrder': 0}); // app cũ: không có ownerType
    DebtActions.saveDebt(store, id: shared, kind: DebtKind.lend, person: 'B', amount: 100000, currencyCode: 'VND', occurredAt: DateTime(2026, 12, 1));
    DebtPhotos.setPhotos(store, AttachmentOwner.debt, shared, ['f-debt']);

    var f = Finance(store);
    expect(f.photosOf(shared), ['f-old']);
    expect(files(f, AttachmentOwner.debt, shared), ['f-debt']);

    DebtActions.deleteDebt(store, shared);
    f = Finance(store);
    expect(f.photosOf(shared), ['f-old']);
    expect(store.referencedFileIds(), contains('f-old'));
    expect(store.referencedFileIds(), isNot(contains('f-debt')));

    store.remove(E.transactions, shared);
    expect(Finance(store).photosOf(shared), isEmpty);
  });

  test('tạo offline rồi đồng bộ: liên kết ảnh chỉ gửi sau khi file đã tải lên; ảnh lỗi không chặn lượt; thử lại chỉ gửi ảnh', () async {
    final at = DateTime(2026, 12, 1, 9);
    final debt = DebtActions.saveDebt(store, kind: DebtKind.lend, person: 'A', amount: 10000000, currencyCode: 'VND', occurredAt: at)['id'] as String;
    final pay = DebtActions.savePayment(store, debtId: debt, amount: 3000000, occurredAt: at)['id'] as String;
    final good = photo();
    final bad = photo();
    DebtPhotos.setPhotos(store, AttachmentOwner.debtPayment, pay, [good, bad]);
    await written();
    server.rejectUpload[bad] = 422;

    await sync.sync(manual: false);
    expect(server.uploaded, [good]);
    expect(store.uploadError(bad), isNotNull);
    final links = Finance(store).photosFor(AttachmentOwner.debtPayment, pay);
    final goodLink = links.firstWhere((a) => a.fileId == good), badLink = links.firstWhere((a) => a.fileId == bad);
    expect(server.pushedIds(E.attachments), [goodLink.id]); // ảnh lỗi: liên kết giữ lại, không gửi trỏ tới file chưa có
    expect(server.pushedIds(E.debtPayments), [pay]);
    expect(DebtPhotos.stateOf(store, goodLink), DebtPhotoState.synced);
    expect(DebtPhotos.stateOf(store, badLink), DebtPhotoState.error);

    // Tự động đồng bộ không thử lại ảnh lỗi; người dùng bấm thử lại → chỉ gửi ảnh, không gửi lại thanh toán.
    server.rejectUpload.clear();
    server.pushes.clear();
    DebtPhotos.retry(store, badLink);
    await sync.sync(manual: false);
    expect(server.uploaded, [good, bad]);
    expect(server.pushedIds(E.attachments), [badLink.id]);
    expect(server.pushedIds(E.debtPayments), isEmpty);
    expect(server.pushedIds(E.debts), isEmpty);
    expect(DebtPhotos.stateOf(store, Attachment(store.get(E.attachments, badLink.id)!)), DebtPhotoState.synced);
  });

  test('thanh toán bị từ chối vì vượt dư nợ: ảnh không mất, không gắn sang lần khác, giữ chờ cho tới khi người dùng sửa / huỷ', () async {
    final at = DateTime(2026, 12, 1, 9);
    final debt = DebtActions.saveDebt(store, kind: DebtKind.borrow, person: 'A', amount: 5000000, currencyCode: 'VND', occurredAt: at)['id'] as String;
    await sync.sync();
    final pay = DebtActions.savePayment(store, debtId: debt, amount: 4000000, occurredAt: at)['id'] as String;
    final fid = photo();
    DebtPhotos.setPhotos(store, AttachmentOwner.debtPayment, pay, [fid]);
    final link = Finance(store).photosFor(AttachmentOwner.debtPayment, pay).single;
    await written();
    server.reject[pay] = 'overpayment';
    server.reject[link.id] = 'parent_missing';

    await sync.sync();
    expect(store.getAny(E.debtPayments, pay)!['_syncError'], 'overpayment');
    var saved = Attachment(store.getAny(E.attachments, link.id)!);
    expect(saved.ownerId, pay);
    expect(saved.syncError, 'parent_missing');
    expect(store.hasLocalFile(fid), isTrue);

    // Lượt sau: cha còn lỗi → liên kết không gửi nữa (không lặp lỗi), vẫn nằm trên máy.
    server.pushes.clear();
    await sync.sync();
    expect(server.pushedIds(E.attachments), isEmpty);
    expect(store.isDirty(E.attachments, link.id), isTrue);

    // Người dùng sửa thanh toán cho hợp lệ → máy chủ nhận → ảnh được gửi theo, hết lỗi.
    server.reject.clear();
    DebtActions.savePayment(store, id: pay, debtId: debt, amount: 1000000, occurredAt: at);
    await sync.sync();
    expect(server.pushedIds(E.attachments), [link.id]);
    saved = Attachment(store.getAny(E.attachments, link.id)!);
    expect(saved.syncError, isNull);
    expect(store.isDirty(E.attachments, link.id), isFalse);
  });

  test('huỷ thanh toán bị từ chối / xoá trước khi tải lên xong: huỷ tải ảnh, không đẩy ảnh của bản ghi đã xoá', () async {
    final at = DateTime(2026, 12, 1, 9);
    final debt = DebtActions.saveDebt(store, kind: DebtKind.lend, person: 'A', amount: 5000000, currencyCode: 'VND', occurredAt: at)['id'] as String;
    final pay = DebtActions.savePayment(store, debtId: debt, amount: 1000000, occurredAt: at)['id'] as String;
    final fid = photo();
    DebtPhotos.setPhotos(store, AttachmentOwner.debtPayment, pay, [fid]);
    expect(store.isPendingUpload(fid), isTrue);

    DebtActions.deletePayment(store, pay);
    expect(store.isPendingUpload(fid), isFalse);
    await written();
    await sync.sync();
    expect(server.uploaded, isNot(contains(fid)));
    expect(server.pushedIds(E.attachments).length, 1); // chỉ dấu xoá (máy chủ chưa có → bỏ qua)
    final pushed = server.pushes.expand((p) => p).firstWhere((c) => c['entity'] == E.attachments)['data'] as Map;
    expect(pushed['deletedAt'], isNotNull);

    // Bản ghi bị từ chối rồi người dùng bỏ: liên kết ảnh cũng bị bỏ trên máy.
    final pay2 = DebtActions.savePayment(store, debtId: debt, amount: 1000000, occurredAt: at)['id'] as String;
    final f2 = photo();
    DebtPhotos.setPhotos(store, AttachmentOwner.debtPayment, pay2, [f2]);
    store.markRejected(E.debtPayments, pay2, 'overpayment');
    DebtActions.deletePayment(store, pay2);
    expect(store.all(E.attachments, includeDeleted: true).where((a) => a['ownerId'] == pay2), isEmpty);
    expect(store.isPendingUpload(f2), isFalse);
  });

  test('máy thứ hai nhận ảnh qua đồng bộ: mỗi ảnh đúng chủ, chỉ một lần; liên kết bị gỡ ở máy khác biến mất', () {
    const debt = 'd-1', pay = 'p-1';
    store.applyRemote(E.debts, {'id': debt, 'kind': 1, 'person': 'A', 'amount': 10000000, 'currencyCode': 'VND', 'occurredAt': '2026-12-01T09:00:00+07:00'});
    store.applyRemote(E.debtPayments, {'id': pay, 'debtId': debt, 'amount': 3000000, 'occurredAt': '2026-12-01T09:00:00+07:00'});
    store.applyRemote(E.attachments, {'id': 'a1', 'ownerType': 7, 'ownerId': debt, 'fileId': 'f1', 'sortOrder': 0});
    store.applyRemote(E.attachments, {'id': 'a2', 'ownerType': 8, 'ownerId': pay, 'fileId': 'f2', 'sortOrder': 0});
    store.applyRemote(E.attachments, {'id': 'a2', 'ownerType': 8, 'ownerId': pay, 'fileId': 'f2', 'sortOrder': 0}); // kéo trùng
    var f = Finance(store);
    expect(files(f, AttachmentOwner.debt, debt), ['f1']);
    expect(files(f, AttachmentOwner.debtPayment, pay), ['f2']);
    expect(store.referencedFileIds(), containsAll(['f1', 'f2']));

    store.applyRemote(E.attachments, {'id': 'a2', 'ownerType': 8, 'ownerId': pay, 'fileId': 'f2', 'sortOrder': 0, 'deletedAt': '2026-12-02T00:00:00Z'});
    f = Finance(store);
    expect(files(f, AttachmentOwner.debtPayment, pay), isEmpty);
    expect(store.referencedFileIds(), isNot(contains('f2')));
  });

  test('sửa ảnh giữ nguyên ID liên kết cũ, chỉ ghi phần thay đổi', () {
    final debt =
        DebtActions.saveDebt(store, kind: DebtKind.lend, person: 'A', amount: 100, currencyCode: 'VND', occurredAt: DateTime(2026, 12, 1))['id'] as String;
    DebtPhotos.setPhotos(store, AttachmentOwner.debt, debt, ['x', 'y']);
    final before = {for (final a in DebtPhotos.linksOf(store, AttachmentOwner.debt, debt)) a.fileId: a.id};
    for (final a in store.dirtyRecords().where((r) => r.entity == E.attachments)) {
      store.markSynced(E.attachments, a.data['id'] as String);
    }
    expect(DebtPhotos.setPhotos(store, AttachmentOwner.debt, debt, ['x', 'y']), 0);
    expect(DebtPhotos.setPhotos(store, AttachmentOwner.debt, debt, ['x', 'y', 'z']), 1);
    final after = {for (final a in DebtPhotos.linksOf(store, AttachmentOwner.debt, debt)) a.fileId: a.id};
    expect(after['x'], before['x']);
    expect(after['y'], before['y']);
    expect(store.dirtyRecords().where((r) => r.entity == E.attachments).length, 1);
    expect(store.isDirty(E.debts, debt), isTrue); // (chưa đồng bộ lần đầu) — ghi ảnh không tạo bản ghi tiền mới
    expect(store.all(E.debtPayments), isEmpty);
  });
}
