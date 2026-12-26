// Quick Entry 2.0, phần lõi: bỏ dòng, bỏ lượt, hoàn tác đúng ID, dấu bỏ trong câu gõ, ngày đang chọn, cài đặt, quyền của nút widget.
// Kho Hive riêng từng test, dữ liệu giả, không mạng.
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:hive_ce/hive.dart';
import 'package:lht_money/data/local_store.dart';
import 'package:lht_money/data/quick_entry/entry_draft.dart';
import 'package:lht_money/data/quick_entry/quick_entry_controller.dart';
import 'package:lht_money/data/quick_entry/quick_entry_repo.dart';
import 'package:lht_money/data/quick_entry/quick_prefs.dart';
import 'package:lht_money/data/session.dart';
import 'package:lht_money/data/widget_actions.dart';
import 'package:lht_money/data/widget_config.dart';
import 'package:lht_money/features/widget_editor.dart';
import 'package:lht_money/providers.dart';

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

  double total() => c.selected.fold(0, (s, l) => s + (l.amount ?? 0));
  DraftLine line(String note) => c.lines.firstWhere((l) => l.note.toLowerCase().contains(note.toLowerCase()));
  List<String> shot() => [
    for (final l in c.lines) '${l.id}|${l.amount}|${l.note}|${l.selected}|${l.source.name}|${l.segment}|${l.categoryId}|${l.needs}|${l.edited}',
  ];

  group('bỏ dòng và hoàn tác', () {
    test('130.000 → 105.000 → 130.000, đúng ID và vị trí', () {
      c.setText('phở 45k, cà phê 25k, xăng 60k');
      final before = shot(), id = line('cà phê').id;
      expect(total(), 130000);
      c.takeOut(line('cà phê'));
      expect((total(), c.lastRemoval!.label), (105000, 'Cà phê'));
      expect(c.undo(), isNull);
      expect(total(), 130000);
      expect(shot(), before);
      expect(c.lines[1].id, id);
    });

    test('lùi nhiều bước theo thứ tự ngược; dòng bỏ chọn, đã sửa trở lại y nguyên', () {
      c.setText('phở 45k, cà phê 25k, xăng 60k');
      c.setAmount(line('phở'), 50000);
      c.setSelected(line('xăng'), false);
      final before = shot();
      c
        ..takeOut(line('phở'))
        ..takeOut(line('xăng'))
        ..takeOut(line('cà phê'));
      expect((c.lines.length, c.undoCount), (0, 3));
      for (var i = 0; i < 3; i++) {
        expect(c.undo(), isNull);
      }
      expect(shot(), before);
      expect(c.undo(), isNull, reason: 'hết lịch sử thì không làm gì');
    });

    test('bỏ lượt: giữ dòng đã sửa và đếm; bỏ cả khi xác nhận; mỗi lần bỏ là một bước hoàn tác', () {
      c.setText('trà đá 5k');
      final r = c.addSpoken('ăn phở ba mươi lăm nghìn, cà phê hai mươi lăm nghìn, đổ xăng một trăm nghìn');
      final before = shot();
      c.setAmount(line('phở'), 40000);
      final edited = shot();
      expect(c.removeSpoken(r.segment), (removed: 2, kept: 1));
      expect(c.lines.length, 2);
      expect(c.removeSpoken(r.segment), (removed: 0, kept: 1));
      expect(c.undoCount, 1, reason: 'không bỏ gì thì không thêm bước');
      expect(c.removeSpoken(r.segment, edited: true), (removed: 1, kept: 0));
      expect(c.lines.single.note.toLowerCase(), contains('trà đá'));
      c.undo();
      c.undo();
      expect(shot(), edited);
      expect(shot(), isNot(before));
    });

    test('hoàn tác cả lượt khi thiếu chỗ: không trả một phần, nói rõ, còn thử lại được (19, 20, 21 dòng)', () {
      final r = c.addSpoken('ăn phở ba mươi nghìn, ăn cơm bốn mươi nghìn, ăn bún năm mươi nghìn');
      c.removeSpoken(r.segment);
      while (c.lines.length < 19) {
        c.addLine();
      }
      final ids = [for (final l in c.lines) l.id];
      final why = c.undo();
      expect(why, contains('còn 1 chỗ'));
      expect([for (final l in c.lines) l.id], ids);
      expect(c.undoCount, 1);
      c.removeLine(c.lines.last);
      expect(c.undo(), contains('còn 2 chỗ'));
      c.removeLine(c.lines.last);
      expect(c.undo(), isNull);
      expect(c.lines.length, 20);
      expect(c.addLine(), isNull, reason: 'dòng thứ 21 bị từ chối');
    });

    test('dòng đã lưu hoặc đang xác nhận không bỏ được', () {
      c.setText('phở 45k, cà phê 25k');
      c.lines.first.status = DraftStatus.saved;
      c.lines.last.status = DraftStatus.pending;
      c
        ..takeOut(c.lines.first)
        ..takeOut(c.lines.last)
        ..takeOutAll();
      expect((c.lines.length, c.undoCount), (2, 0));
    });
  });

  group('dòng đã bỏ không tự quay lại', () {
    test('sửa chỗ khác trong câu, nói thêm, đóng app rồi mở lại', () async {
      c.setText('phở 45k, cà phê 25k');
      c.takeOut(line('cà phê'));
      c.setText('phở 45k, cà phê 25k, xăng 60k');
      expect([for (final l in c.lines) l.amount], [45000, 60000]);
      c.addSpoken('ăn bún năm mươi nghìn');
      expect(c.lines.length, 3);
      await reopen();
      expect(c.lines.length, 3);
      c.setText('phở 45k, cà phê 25k, xăng 70k');
      expect([for (final l in c.lines.where((l) => l.source == EntrySource.text)) l.amount], [45000, 70000]);
      expect(c.droppedCount, 1);
    });

    test('sửa số của chính đoạn đã bỏ vẫn coi là đoạn đó; gõ thêm một đoạn giống hệt là khoản mới', () {
      c.setText('phở 45k, cà phê 25k');
      c.takeOut(line('cà phê'));
      c.setText('phở 45k, cà phê 30k');
      expect(c.lines.length, 1);
      c.setText('phở 45k, cà phê 30k, cà phê 30k');
      expect(c.lines.length, 2);
    });

    test('xóa đoạn khỏi câu rồi hoàn tác: dòng trở lại cùng ID và không mất khi phân tích lại', () {
      c.setText('phở 45k, cà phê 25k');
      final id = line('cà phê').id;
      c.takeOut(line('cà phê'));
      c.setText('phở 45k');
      expect(c.droppedCount, 0);
      expect(c.undo(), isNull);
      expect(line('cà phê').id, id);
      c.setText('phở 50k');
      expect(line('cà phê').id, id);
    });

    test('Lấy lại: các đoạn đã bỏ hiện lại từ câu gõ', () {
      c.setText('phở 45k, cà phê 25k');
      c.takeOut(line('cà phê'));
      c.bringBackDropped();
      expect((c.lines.length, c.droppedCount, c.undoCount), (2, 0, 0));
    });

    test('đóng màn rồi mở lại trong phiên: vẫn hoàn tác được; nháp khác hoặc tài khoản khác thì không', () {
      c.setText('phở 45k, cà phê 25k');
      final id = line('cà phê').id;
      c.takeOut(line('cà phê'));
      final again = make()..keepHistoryOf(c);
      expect(again.undo(), isNull);
      expect(again.lines.map((l) => l.id), contains(id));
      final other = QuickEntryController(store: store, userId: () => 'u2', now: () => now)..keepHistoryOf(again);
      expect(other.undoCount, 0);
    });

    test('nháp ghi bởi bản cũ (không có khóa mới) đọc được', () {
      c.setText('phở 45k');
      final m = c.draft.toJson();
      expect(m.containsKey('dropped') || m.containsKey('day'), isFalse, reason: 'không dùng tính năng mới thì JSON như cũ');
      expect(EntryDraft.fromJson(m).lines.single.amount, 45000);
    });
  });

  group('ngày đang chọn ở lịch', () {
    final day = DateTime(2026, 12, 20);
    test('câu không nhắc ngày thì vào ngày đó; nhắc ngày thì theo lời nói', () {
      c.addSpoken('ăn phở ba mươi lăm nghìn', day: day);
      c.addSpoken('hôm qua ăn bún năm mươi nghìn', day: day);
      expect([for (final l in c.lines) l.at.day], [20, 23]);
    });
    test('gõ: áp cho câu mới, bỏ chọn ngày thì về hôm nay, dòng đã sửa ngày giữ nguyên', () {
      c = QuickEntryController(store: store, userId: () => 'u1', now: () => now, day: day);
      c.setText('phở 45k, cà phê 25k');
      expect([for (final l in c.lines) l.at.day], [20, 20]);
      c.setAt(line('phở'), DateTime(2026, 12, 18, 9));
      c.setDay(null);
      expect([for (final l in c.lines) l.at.day], [18, 24]);
    });
    test('nháp đang gõ dở không bị đổi ngày khi mở từ lịch', () {
      c.setText('phở 45k');
      final again = QuickEntryController(store: store, userId: () => 'u1', now: () => now, day: day);
      expect(again.lines.single.at.day, 24);
    });
  });

  group('cài đặt', () {
    test('Voice 3.0: tài khoản mới có micro ở cả ba nơi, nút + không đổi, không hỏi gợi ý', () {
      final p = QuickPrefs.of(store, 'u1');
      expect(p, const QuickPrefs());
      expect([p.voiceHome, p.voiceTx, p.voiceForm], everyElement(isTrue));
      expect([p.fabQuick, p.fabHold, p.fabSwipe, p.holdToTalk, p.loop], everyElement(isFalse));
      expect((p.autoStop, p.silence, p.preview, p.commands), (true, const Duration(milliseconds: 1500), true, true));
      expect(QuickEntryRepo(store, 'u1').micHint, isFalse);
    });
    test('lưu, đọc lại; tài khoản khác và khách tách riêng; về mặc định vẫn ghi rõ micro đang bật', () {
      final repo = QuickEntryRepo(store, 'u1');
      final p = const QuickPrefs().preferQuick(true).copyWith(voiceForm: true, swipeRemove: false, sheet: QuickSheetMode.full, voice: false);
      p.save(repo);
      expect(QuickPrefs.of(store, 'u1'), p);
      expect(QuickPrefs.of(store, 'u2'), const QuickPrefs());
      expect(QuickPrefs.of(store, null), const QuickPrefs());
      const QuickPrefs().save(repo);
      expect(QuickPrefs.of(store, 'u1'), const QuickPrefs());
      expect(jsonDecode(store.meta(repo.prefsKey)!), {'v': 2, 'voiceTx': true, 'voiceForm': true});
    });
    test('dữ liệu hỏng thì về mặc định', () {
      store.setMeta(QuickEntryRepo(store, 'u1').prefsKey, '{"fabQuick":"x","sheet":7');
      expect(QuickPrefs.of(store, 'u1'), const QuickPrefs());
      store.setMeta(QuickEntryRepo(store, 'u1').prefsKey, '{"fabQuick":"x","sheet":7}');
      // Đọc được nhưng là bản cũ không ghi micro: giữ như bản cũ đang hiện, xem voice3_core_test.
      expect(QuickPrefs.of(store, 'u1'), const QuickPrefs(voiceHome: false, voiceTx: false, voiceForm: false));
    });
  });

  group('nút Nhập nhanh trên widget', () {
    late Session session;
    setUp(() => session = Services.forTest(store).session);
    QuickWidgetGate gate() => QuickWidgetGate.of(store, session);
    void prefs(QuickPrefs p) => p.save(QuickEntryRepo(store, QuickEntryRepo.ownerOf(session.userId)));

    test('mặc định: nói mở bảng chờ (không tự nghe), gõ mở ô gõ', () {
      expect((gate().modeFor('quickVoice'), gate().modeFor('quickText'), gate().modeFor('expense')), (QuickEntryMode.voiceReady, QuickEntryMode.text, null));
      expect(QuickEntryMode.values.where((m) => gate().modeFor('quickVoice') == m), isNot(contains(QuickEntryMode.listen)));
    });
    test('tắt micro ở Tổng quan không ẩn nút trên widget; tắt công tắc chung thì ẩn cả hai nơi, widget cũ mở ô gõ kèm lời báo', () {
      prefs(const QuickPrefs(voiceHome: false));
      expect(gate().homeOff, isEmpty);
      prefs(const QuickPrefs(voice: false));
      expect(
        [gate().homeOff, gate().lockOff],
        [
          {'quickVoice'},
          {'quickVoice'},
        ],
      );
      expect(gate().modeFor('quickVoice'), QuickEntryMode.voiceOff);
    });
    test('màn hình chính và màn hình khóa tắt riêng; tắt Nhập nhanh thì ẩn cả hai nút', () {
      prefs(const QuickPrefs(voiceWidgetLock: false));
      expect(
        [gate().homeOff, gate().lockOff],
        [
          <String>{},
          {'quickVoice'},
        ],
      );
      QuickEntryRepo.setEnabled(store, false);
      expect(gate().homeOff, {'quickVoice', 'quickText'});
    });
  });

  group('mẫu widget Nhập nhanh', () {
    test('ba cỡ và màn hình khóa đúng nội dung, qua JSON không đổi', () {
      final p = WidgetTemplate.quickEntryProfile('p1');
      final back = WidgetProfile.fromJson((p.toJson()));
      for (final x in [p, back]) {
        expect(x.kindFor(WidgetSize.small), WidgetKind.quickActions);
        expect(x.sizeConfig(WidgetSize.small).defaultAction, 'quickVoice');
        expect((x.kind, x.kindFor(WidgetSize.medium)), (WidgetKind.quickActions, WidgetKind.quickActions));
        expect(x.sizeConfig(WidgetSize.medium).quickActionIds, ['quickVoice', 'quickText', 'camera', 'expense']);
        expect(x.sizeConfig(WidgetSize.large).quickPlacement, QuickPlacement.above);
        expect(x.kindFor(WidgetSize.large), WidgetKind.overview);
        expect(x.lockAction, 'quickVoice');
      }
    });
    test('cấu hình cũ không có thao tác khóa và không tự đổi; thao tác lạ bị bỏ', () {
      final old = WidgetProfile.fresh(id: 'a').toJson();
      expect(old.containsKey('lockAction'), isFalse);
      expect(WidgetProfile.fromJson(old).lockAction, isNull);
      expect(WidgetProfile.fromJson({...old, 'lockAction': 'xoaHet'}).lockAction, isNull);
      expect([for (final s in WidgetSize.values) WidgetProfile.fromJson(old).sizeConfig(s).quickActionIds].expand((x) => x), isNot(contains('quickVoice')));
    });
    test('URL không chở số tiền, câu nói, tài khoản; tham số lạ bị bỏ qua', () {
      for (final id in ['quickVoice', 'quickText']) {
        final u = WidgetActions.uriFor(id);
        expect(u.queryParametersAll.keys, ['homeWidget']);
        final t = WidgetActions.target(WidgetActions.parse(Uri.parse('$u&amount=1&listen=1&text=x'))!, now);
        expect(t.route, '/tx/quick');
        expect(t.extra!.keys.toSet(), {'source', 'action', 'mode'});
        expect(t.extra!['mode'], isNot('listen'));
      }
    });
  });
}
