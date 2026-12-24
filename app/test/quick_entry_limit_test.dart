// Giới hạn 20 dòng của nháp Nhập nhanh trên mọi đường thêm dòng (QE-03): gõ, nói, thêm tay, tách, hoàn tác, khôi phục khoản thiếu.
// Kho Hive riêng từng test, dữ liệu giả, không mạng. Gọi động ở vài chỗ để cùng tệp này chạy được trên mã trước khi sửa.
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:hive_ce/hive.dart';
import 'package:lht_money/data/local_store.dart';
import 'package:lht_money/data/quick_entry/entry_draft.dart';
import 'package:lht_money/data/quick_entry/quick_entry_controller.dart';

/// Kho mà lần ghi kế tiếp của khóa meta trong [failMeta] sẽ lỗi (như đĩa đầy).
class _Store extends LocalStore {
  final failMeta = <String>{};
  @override
  Future<void> boxPut<T>(Box<T> box, String key, T? value) async {
    if (box.name == 'meta' && failMeta.remove(key)) throw const FileSystemException('đĩa đầy');
    return super.boxPut(box, key, value);
  }
}

void main() {
  late Directory dir;
  late _Store store;
  late QuickEntryController c;
  final now = DateTime(2026, 12, 24, 20, 15);

  QuickEntryController make() => QuickEntryController(store: store, userId: () => 'u1', now: () => now);
  Future<void> open() async {
    Hive.init(dir.path);
    store = _Store();
    await store.initForTest(filesDir: '${dir.path}/f');
    c = make();
  }

  Future<void> reopen() async {
    await store.persistMeta();
    await Hive.close();
    await open();
  }

  setUp(() async {
    dir = await Directory.systemTemp.createTemp('lht_limit');
    await open();
    store.put(E.appSettings, {'id': 's', 'baseCurrencyCode': 'VND', 'financeMonthStartDay': 1, 'defaultAccountId': 'cash'});
    store.put(E.currencies, {'id': 'vnd', 'code': 'VND', 'symbol': '₫', 'decimals': 0, 'isBase': true});
    store.put(E.accounts, {'id': 'cash', 'name': 'Tiền mặt', 'type': 1, 'currencyCode': 'VND', 'openingBalance': 9000000, 'sortOrder': 1});
    store.put(E.categories, {'id': 'an', 'name': 'Ăn uống', 'type': 1});
  });
  tearDown(() async {
    await Hive.close();
    await dir.delete(recursive: true);
  });

  /// Câu gõ có [n] khoản ăn uống, khoản thứ i trị giá i nghìn.
  String sentence(int n, {int from = 1}) => [for (var i = from; i < from + n; i++) 'ăn phở ${i}k'].join(', ');
  List<Object?> shot() => [for (final l in c.lines) '${l.id}|${l.amount}|${l.note}|${l.status.name}|${l.edited.length}'];
  void spoken(int n, int each) {
    for (var i = 0; i < n; i++) {
      expect(c.addSpoken('ăn sáng $each nghìn').error, isNull);
    }
  }

  dynamic get(Object? o) => o;

  test('19 → 20 được bằng mọi cách thêm; dòng thứ 21 bị từ chối ở mọi cách và không đổi gì', () {
    for (final add in <void Function()>[() => get(c).addLine(), () => c.splitLine(c.lines[0], 1000), () => c.addSpoken('ăn sáng 35 nghìn')]) {
      c
        ..discard()
        ..setText('siêu thị 100k, ${sentence(18)}');
      expect(c.lines, hasLength(19));
      add();
      expect(c.lines, hasLength(20));
      final before = shot();
      add();
      expect(shot(), before);
    }
  });

  test('đủ 20 dòng, tách 100.000 thành 60.000 và 40.000 → từ chối, giữ nguyên 100.000', () {
    c.setText('siêu thị 100k, ${sentence(19)}');
    final before = shot(), saved = jsonEncode(c.repo.draft()!.toJson());
    expect(c.splitLine(c.lines[0], 40000), isNull);
    expect(c.lines[0].amount, 100000);
    expect(shot(), before);
    expect(jsonEncode(c.repo.draft()!.toJson()), saved);
  });

  test('xóa một dòng, thêm dòng khác rồi hoàn tác → không vượt 20; bớt một dòng thì hoàn tác được', () {
    c.setText(sentence(20));
    final gone = c.lines[4];
    c.removeLine(gone);
    get(c).addLine();
    final before = shot();
    get(c).restoreLine(gone, 4);
    expect(shot(), before);
    c.removeLine(c.lines.last);
    get(c).restoreLine(gone, 4);
    expect(c.lines, hasLength(20));
    expect(c.lines[4].id, gone.id);
  });

  test('hoàn tác không chèn lại dòng đã có cùng ID (dòng đọc lại từ đĩa là đối tượng khác)', () {
    c.setText(sentence(3));
    final copy = DraftLine.fromJson(c.lines[1].toJson());
    get(c).restoreLine(copy, 0);
    expect(c.lines, hasLength(3));
  });

  test('gõ 20 khoản khi đã có một dòng nói → giữ câu gõ, không đổi dòng nào, không lưu nhầm bản cũ; bớt là vào được', () async {
    spoken(1, 35);
    c.setText(sentence(19));
    expect((c.lines.length, c.error), (20, null));
    final before = shot();
    c.setText(sentence(20));
    expect(c.draft.text, sentence(20));
    expect(shot(), before);
    expect(c.error, allOf(contains('20 khoản'), contains('19 chỗ')));
    expect((await c.save()).saved, isEmpty);
    expect(store.all(E.transactions), isEmpty);

    await reopen();
    expect(c.draft.text, sentence(20), reason: 'đóng mở lại vẫn còn câu');
    expect(shot(), before);
    expect(c.error, isNotNull, reason: 'chưa được lưu bản phân tích cũ');
    expect((await c.save()).saved, isEmpty);

    c.removeLine(c.lines.firstWhere((l) => l.source == EntrySource.voice));
    expect((c.lines.length, c.error), (20, null));
    expect(c.lines.last.amount, 20000);
    expect((await c.save()).saved, hasLength(20));
  });

  test('gõ thêm khi các dòng nói đã đủ chỗ; rút ngắn câu thì hết báo và lưu được', () {
    spoken(18, 35);
    c.setText(sentence(3));
    expect(c.lines, hasLength(18));
    expect(c.error, contains('2 chỗ'));
    c.setText(sentence(2));
    expect((c.lines.length, c.error), (20, null));
    expect(c.addSpoken('cà phê 20 nghìn').error, contains('hết chỗ'));
  });

  test('nháp cũ 25 dòng: mở được, sửa, bớt, lưu được; chỉ không dài thêm, không tự xóa dòng nào', () async {
    c.setText(sentence(20));
    final old = c.draft.toJson();
    final l0 = (old['lines'] as List).first as Map<String, dynamic>;
    old['lines'] = [
      ...old['lines'] as List,
      for (var i = 0; i < 5; i++) <String, dynamic>{...l0, 'id': 'cu-$i', 'amount': 1000.0 + i, 'source': 'manual', 'sourceKey': ''},
    ];
    c.repo.saveDraft(EntryDraft.fromJson(old));
    await reopen();
    expect((c.lines.length, c.error), (25, null));
    get(c).addLine();
    expect(c.splitLine(c.lines.last, 1), isNull);
    expect(c.addSpoken('ăn sáng 35 nghìn').error, isNotNull);
    expect(c.lines, hasLength(25));
    c
      ..setAmount(c.lines.last, 5000)
      ..removeLine(c.lines[0]);
    c.setText('${sentence(18)}, ăn phở 90k');
    expect(c.error, isNull, reason: 'sửa câu mà không dài thêm thì được');
    final n = c.lines.length;
    expect(n, lessThanOrEqualTo(25));
    for (final l in c.lines) {
      c.keepDuplicate(l);
    }
    expect((await c.save()).saved, hasLength(n));
  });

  group('khôi phục khoản máy chủ từ chối', () {
    String key(String k) => 'quickEntry.$k.u1';
    List<String> receipt() => [for (final l in c.repo.last()?.lines ?? const <DraftLine>[]) l.id];

    /// Lượt trước có [n] khoản đã ghi rồi bị máy chủ từ chối (kho bỏ bản ghi).
    Future<List<String>> rejected(int n) async {
      c.setText(sentence(n, from: 50));
      final ids = [for (final l in c.lines) l.id];
      expect((await c.save()).saved, hasLength(n));
      for (final id in ids) {
        store.discardLocal(E.transactions, id);
      }
      c.discard();
      return ids;
    }

    test('ba khoản khi còn một chỗ: đưa một, hai khoản còn lại vẫn trong biên nhận; có chỗ thì đưa nốt', () async {
      final ids = await rejected(3);
      c = make()..setText(sentence(19));
      await get(c).recoverMissing();
      expect(c.lines, hasLength(20));
      expect(c.lines.last.id, ids[0]);
      expect(receipt(), ids.sublist(1));
      final before = shot();
      await get(c).recoverMissing();
      expect(shot(), before);
      expect(receipt(), ids.sublist(1));

      c
        ..removeLine(c.lines[0])
        ..removeLine(c.lines[0]);
      await get(c).recoverMissing();
      expect(c.lines.map((l) => l.id), containsAll(ids));
      expect(receipt(), isEmpty);
      expect(c.lines.map((l) => l.id).toSet(), hasLength(c.lines.length));
    });

    test('lưu lượt mới khi còn khoản chưa đưa lại: biên nhận mới vẫn giữ các khoản đó', () async {
      final ids = await rejected(3);
      c = make()..setText(sentence(20));
      expect((await c.save()).saved, hasLength(20));
      expect(receipt(), containsAll(ids));
      c = make();
      await get(c).recoverMissing();
      expect([for (final l in c.lines) l.id], ids);
      expect(receipt().where(ids.contains), isEmpty);
    });

    test('ghi nháp lỗi: biên nhận còn nguyên, nháp không đổi, đóng mở lại vẫn còn; thử lại thì được', () async {
      final ids = await rejected(3);
      c = make()..setText(sentence(2));
      await store.persistMeta();
      final before = shot();
      store.failMeta.add(key('draft'));
      await get(c).recoverMissing();
      expect(shot(), before);
      expect(receipt(), ids);
      await reopen();
      expect(shot(), before);
      expect(receipt(), ids);
      await get(c).recoverMissing();
      expect(c.lines, hasLength(5));
      expect(receipt(), isEmpty);
    });

    test('đóng app sau khi nháp đã ghi mà biên nhận chưa kịp bỏ ID: không nhân đôi dòng', () async {
      final ids = await rejected(2);
      final old = c.repo.last();
      c = make();
      await get(c).recoverMissing();
      c.repo.saveLast(old);
      await reopen();
      await get(c).recoverMissing();
      expect([for (final l in c.lines) l.id], ids);
      expect(receipt(), isEmpty);
    });

    test('bấm hai lần liền: mỗi khoản một dòng', () async {
      final ids = await rejected(3);
      c = make();
      await Future.wait<void>([Future.sync(() => get(c).recoverMissing()), Future.sync(() => get(c).recoverMissing())]);
      expect([for (final l in c.lines) l.id], ids);
    });
  });
}
