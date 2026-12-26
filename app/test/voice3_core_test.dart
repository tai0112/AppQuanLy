// LinTin Voice 3.0, phần dữ liệu: cài đặt và nâng cấp, khoản tạm tính, lệnh sửa nháp. Dữ liệu giả.
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:hive_ce/hive.dart';
import 'package:lht_money/data/local_store.dart';
import 'package:lht_money/data/logic.dart';
import 'package:lht_money/data/models.dart';
import 'package:lht_money/data/quick_entry/entry_draft.dart';
import 'package:lht_money/data/quick_entry/quick_entry_controller.dart';
import 'package:lht_money/data/quick_entry/quick_entry_repo.dart';
import 'package:lht_money/data/quick_entry/quick_parser.dart';
import 'package:lht_money/data/quick_entry/quick_prefs.dart';
import 'package:lht_money/data/quick_entry/spoken_turn.dart';
import 'package:lht_money/data/quick_entry/voice_commands.dart';
import 'package:lht_money/data/quick_entry/voice_endpoint.dart';

const three = 'Ăn phở 35 nghìn, cà phê 25 nghìn, đổ xăng 100 nghìn';

void main() {
  late Directory dir;
  late LocalStore store;
  late QuickEntryController c;
  final now = DateTime(2026, 12, 24, 20, 15);

  setUp(() async {
    await Hive.close();
    dir = await Directory.systemTemp.createTemp('lht_voice3');
    Hive.init(dir.path);
    store = LocalStore();
    await store.initForTest(filesDir: '${dir.path}/f');
    store.put(E.appSettings, {'id': 's', 'baseCurrencyCode': 'VND', 'financeMonthStartDay': 1, 'defaultAccountId': 'bidv'});
    store.put(E.currencies, {'id': 'vnd', 'code': 'VND', 'symbol': '₫', 'decimals': 0, 'isBase': true});
    store.put(E.accounts, {'id': 'cash', 'name': 'Tiền mặt', 'type': 1, 'currencyCode': 'VND', 'openingBalance': 1000000, 'sortOrder': 1});
    store.put(E.accounts, {'id': 'bidv', 'name': 'BIDV', 'type': 2, 'currencyCode': 'VND', 'openingBalance': 1000000, 'sortOrder': 2});
    for (final (id, name, type) in [('an', 'Ăn uống', 1), ('cf', 'Cà phê', 1), ('xang', 'Xăng xe', 1), ('luong', 'Lương', 2)]) {
      store.put(E.categories, {'id': id, 'name': name, 'type': type});
    }
    c = QuickEntryController(store: store, userId: () => 'u1', now: () => now);
  });
  tearDown(() async {
    await Hive.close();
    await dir.delete(recursive: true);
  });

  double sum(List<DraftLine> l) => l.fold(0, (s, x) => s + (x.amount ?? 0));
  List<Txn> txns() => Finance(store).transactions;

  group('cài đặt và nâng cấp', () {
    late QuickEntryRepo r;
    setUp(() => r = QuickEntryRepo(store, 'u1'));
    void old(Map<String, Object?> m) => store.setMeta(r.prefsKey, jsonEncode(m));
    (bool, bool, bool) mics() {
      final p = QuickPrefs.load(r);
      return (p.voiceHome, p.voiceTx, p.voiceForm);
    }

    test('chưa lưu lần nào: micro hiện cả ba nơi, không gợi ý', () {
      expect((mics(), r.micHint), ((true, true, true), false));
    });
    test('bản cũ có cài đặt nhưng không ghi micro: không rõ ý người dùng → giữ như đang thấy và gợi ý một lần', () {
      old({'swipeRemove': false});
      expect((mics(), r.micHint), ((false, false, false), true));
      r.markMicHintSeen();
      expect((mics(), r.micHint), ((false, false, false), false));
    });
    test('bản cũ đã bật ở đâu thì giữ ở đó; đã ghi tắt thì vẫn tắt', () {
      old({'voiceForm': true});
      expect((mics(), r.micHint), ((false, false, true), false));
      old({'v': 2, 'voiceForm': false});
      expect((mics(), r.micHint), ((true, true, false), false));
    });
    test('bấm Bật: cả ba nơi hiện, lựa chọn khác còn nguyên', () {
      old({'swipeRemove': false});
      QuickPrefs.load(r).withMics.save(r);
      expect((mics(), r.micHint, QuickPrefs.load(r).swipeRemove), ((true, true, true), false, false));
    });
    test('tắt rồi đọc lại vẫn tắt; tài khoản khác và khách không bị ảnh hưởng', () {
      const QuickPrefs().copyWith(voiceHome: false, voiceTx: false, voiceForm: false).save(r);
      expect(mics(), (false, false, false));
      expect(QuickPrefs.of(store, 'u2'), const QuickPrefs());
      expect(QuickPrefs.of(store, null), const QuickPrefs());
    });
    test('đổi nhanh Nói liên tục không chốt hộ micro của bản cũ', () {
      old({'swipeRemove': false});
      QuickPrefs.setLoop(r, true);
      expect((QuickPrefs.load(r).loop, mics(), r.micHint), (true, (false, false, false), true));
    });
    test('trường mới đọc lại đúng; bản hỏng và số lạ về mặc định', () {
      final p = const QuickPrefs().copyWith(autoStop: false, silenceMs: 2500, preview: false, loop: true, commands: false);
      p.save(r);
      expect(QuickPrefs.load(r), p);
      expect(p.silence, isNull);
      store.setMeta(r.prefsKey, '{hỏng');
      expect(QuickPrefs.load(r), const QuickPrefs());
      old({'v': 2, 'silenceMs': 1});
      expect(QuickPrefs.load(r).silenceMs, 1500);
    });
  });

  test('câu dang dở', () {
    for (final s in ['ăn phở', 'ăn phở ba mươi', 'cà phê và', 'một trăm', '']) {
      expect(soundsUnfinished(s), isTrue, reason: s);
    }
    for (final s in ['ăn phở ba mươi lăm nghìn', 'cà phê 25k', 'lương 10 triệu', 'xóa khoản cà phê']) {
      expect(soundsUnfinished(s), isFalse, reason: s);
    }
  });

  group('khoản tạm tính', () {
    late SpokenTurn turn;
    setUp(() => turn = SpokenTurn());
    List<DraftLine> parse(String s) => parseSpokenEntry(s, c.contextFor(), newId: newId).lines;
    DraftLine by(String note) => turn.lines.firstWhere((l) => l.note.toLowerCase().contains(note));

    test('D–G. ba khoản 160.000; xóa cà phê 135.000; bản sau và bản cuối không kéo về; hoàn tác 160.000', () {
      turn.update(parse(three));
      expect((turn.lines.length, sum(turn.lines)), (3, 160000));
      final id = by('cà phê').id;
      turn.remove(id);
      expect(sum(turn.lines), 135000);
      turn.update(parse(three));
      expect(sum(turn.lines), 135000);
      expect(c.addSpoken(three, turn: turn).count, 2);
      expect((sum(c.lines), c.lines.any((l) => l.id == id)), (135000, false));
      c.undo();
      expect((sum(c.lines), c.lines[1].id), (160000, id));
      expect(txns(), isEmpty);
    });
    test('ID giữ nguyên qua các bản tạm dài dần', () {
      turn.update(parse('ăn phở 35 nghìn'));
      final id = turn.lines.single.id;
      turn.update(parse('ăn phở 35 nghìn, cà phê 25 nghìn'));
      turn.update(parse(three));
      expect((turn.lines.first.id, turn.lines.length), (id, 3));
    });
    test('hoàn tác trong lúc nghe trả đúng dòng', () {
      turn.update(parse(three));
      final id = by('cà phê').id;
      turn
        ..remove(id)
        ..undo();
      expect((sum(turn.lines), turn.lines[1].id), (160000, id));
    });
    test('H. số đã sửa tay không bị bản sau và bản cuối đè', () {
      turn.update(parse(three));
      turn.setAmount(by('phở').id, 40000);
      turn.update(parse(three));
      c.addSpoken(three, turn: turn);
      expect(c.lines.first.amount, 40000);
      expect(c.lines.first.edited, contains(DraftField.amount));
    });
    test('bản cuối nghe khác hẳn dòng đã sửa: giữ dòng đã sửa, khoản mới thêm nhưng chưa chọn', () {
      turn.update(parse('ăn phở 35 nghìn'));
      turn.setAmount(turn.lines.single.id, 40000);
      final r = c.addSpoken('mua sách 90 nghìn', turn: turn);
      expect(r.unsure, 1);
      expect([for (final l in c.lines) (l.amount, l.selected)], [(40000.0, true), (90000.0, false)]);
    });
    test('xóa hết trong lúc nghe: nháp không thêm gì, không báo lỗi', () {
      turn.update(parse('ăn phở 35 nghìn'));
      turn.remove(turn.lines.single.id);
      final r = c.addSpoken('ăn phở 35 nghìn', turn: turn);
      expect((r.error, r.count, c.lines.length), (null, 0, 0));
    });
  });

  group('lệnh sửa nháp', () {
    VoiceAddResult run(String s) => runVoiceCommand(c, s)!;
    DraftLine by(String note) => c.lines.firstWhere((l) => l.note.toLowerCase().contains(note));
    setUp(() => c.addSpoken(three));

    test('sửa số tiền, hoàn tác', () {
      final r = run('Sửa tiền phở thành 40 nghìn');
      expect((r.error, by('phở').amount, c.lines.length), (null, 40000, 3));
      r.undo!();
      expect(by('phở').amount, 35000);
    });
    test('xóa khoản, hoàn tác', () {
      final r = run('Xóa khoản cà phê.');
      expect(sum(c.lines), 135000);
      r.undo!();
      expect(sum(c.lines), 160000);
    });
    test('thêm khoản: bỏ chữ "thêm", vào như khoản thường', () {
      expect(runVoiceCommand(c, 'Thêm tiền gửi xe 5 nghìn'), isNull);
      c.addSpoken(withoutAddVerb('Thêm tiền gửi xe 5 nghìn'));
      expect((c.lines.length, c.lines.last.amount), (4, 5000));
      expect(c.lines.last.note.toLowerCase(), isNot(contains('thêm')));
    });
    test('đổi ví: nhiều dòng thì hỏi dòng nào, chưa đổi gì', () {
      final r = run('Đổi sang ví tiền mặt');
      expect((r.choices.length, c.lines.map((l) => l.accountId).toSet().join()), (3, 'bidv'));
      r.choices.first.run();
      expect([for (final l in c.lines) l.accountId], ['cash', 'bidv', 'bidv']);
    });
    test('chuyển tất cả sang hôm qua: nêu số khoản, xác nhận mới đổi, hoàn tác được', () {
      final r = run('Chuyển tất cả sang hôm qua');
      expect(r.message, contains('3 khoản'));
      expect(c.lines.every((l) => l.at.day == 24), isTrue);
      final done = r.choices.single.run();
      expect(c.lines.every((l) => l.at.day == 23), isTrue);
      done.undo!();
      expect(c.lines.every((l) => l.at.day == 24), isTrue);
    });
    test('trùng tên thì hỏi; không thấy thì từ chối; ví lạ không tự tạo', () {
      c.addSpoken('cà phê 30 nghìn');
      expect(run('Xóa khoản cà phê').choices.length, 2);
      expect(run('Xóa khoản trà sữa').error, contains('trà sữa'));
      final accounts = Finance(store).accounts.length;
      expect(run('Đổi tiền phở sang ví momo').error, contains('momo'));
      expect((c.lines.length, Finance(store).accounts.length), (4, accounts));
    });
    test('câu chi tiêu bình thường không bị hiểu thành lệnh', () {
      for (final s in ['sửa xe 50 nghìn', 'đổi 100 đô sang 2 triệu rưỡi', 'bỏ ống heo 50 nghìn', 'chuyển tiền mặt sang BIDV 500 nghìn', 'ăn phở 35 nghìn']) {
        expect(runVoiceCommand(c, s), isNull, reason: s);
      }
    });
    test('không chạm giao dịch đã lưu, không có lệnh lưu', () async {
      await c.save();
      final before = jsonEncode(store.all(E.transactions).toList());
      final r = runVoiceCommand(c, 'Xóa khoản cà phê');
      expect(r?.error, isNotNull);
      expect(runVoiceCommand(c, 'lưu tất cả'), isNull);
      expect(jsonEncode(store.all(E.transactions).toList()), before);
    });
  });
}
