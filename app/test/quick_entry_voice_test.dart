// Nhập nhanh bằng giọng nói (1B) — vòng đời một lượt nói với dịch vụ nhận diện GIẢ, và lớp bọc plugin với nền tảng giả.
// Không kiểm được micro thật hay độ chính xác nhận diện: xem bảng thử máy thật trong docs/quick-entry/HANDOVER.md.
import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart' show AppLifecycleState;
import 'package:flutter_test/flutter_test.dart';
import 'package:hive_ce/hive.dart';
import 'package:lht_money/data/local_store.dart';
import 'package:lht_money/data/logic.dart';
import 'package:lht_money/data/models.dart';
import 'package:lht_money/data/quick_entry/entry_draft.dart';
import 'package:lht_money/data/quick_entry/quick_entry_controller.dart';
import 'package:lht_money/data/quick_entry/quick_entry_repo.dart';
import 'package:lht_money/data/quick_entry/quick_parser.dart' show quickMaxLines;
import 'package:lht_money/data/quick_entry/speech_engine_device.dart';
import 'package:lht_money/data/quick_entry/voice_input.dart';
import 'package:speech_to_text/speech_to_text.dart';
import 'package:speech_to_text_platform_interface/speech_to_text_platform_interface.dart';

import 'support/fake_speech.dart';
import 'support/fake_speech_native.dart';

const demo = 'Sáng ăn phở ba mươi lăm nghìn, trưa ăn cơm năm mươi nghìn, chiều đổ xăng một trăm nghìn';

void main() {
  late Directory dir;
  late LocalStore store;
  late FakeSpeech mic;
  late VoiceInput voice;
  late QuickEntryController c;
  late DraftVoiceTarget target;
  String? user = 'u1';
  var allowed = true;
  final now = DateTime(2026, 12, 24, 20, 15);

  setUp(() async {
    await Hive.close();
    dir = await Directory.systemTemp.createTemp('lht_voice');
    Hive.init(dir.path);
    store = LocalStore();
    await store.initForTest(filesDir: '${dir.path}/f');
    user = 'u1';
    allowed = true;
    store.put(E.appSettings, {'id': 's', 'baseCurrencyCode': 'VND', 'financeMonthStartDay': 1, 'defaultAccountId': 'cash'});
    store.put(E.currencies, {'id': 'vnd', 'code': 'VND', 'symbol': '₫', 'decimals': 0, 'isBase': true});
    store.put(E.accounts, {'id': 'cash', 'name': 'Tiền mặt', 'type': 1, 'currencyCode': 'VND', 'openingBalance': 1000000, 'sortOrder': 1});
    store.put(E.accounts, {'id': 'bidv', 'name': 'BIDV', 'type': 2, 'currencyCode': 'VND', 'openingBalance': 1000000, 'sortOrder': 2});
    for (final (id, name, type) in [('an', 'Ăn uống', 1), ('cf', 'Cà phê', 1), ('xang', 'Xăng xe', 1), ('luong', 'Lương', 2)]) {
      store.put(E.categories, {'id': id, 'name': name, 'type': type});
    }
    mic = FakeSpeech();
    voice = VoiceInput(mic, finalWait: const Duration(milliseconds: 40));
    c = QuickEntryController(store: store, userId: () => user, now: () => now);
    target = DraftVoiceTarget(c, allowed: () => allowed);
  });
  tearDown(() async {
    voice.dispose();
    await Hive.close();
    await dir.delete(recursive: true);
  });

  List<Txn> txns() => Finance(store).transactions;
  Future<void> listen() async {
    expect(await voice.start(target), isTrue);
    expect(voice.phase, VoicePhase.listening);
  }

  Future<void> say(String text) async {
    await listen();
    mic.last.onPartial(text.split(' ').take(2).join(' '));
    await voice.stop();
    mic.last.onFinal(text);
  }

  group('Một lượt nói', () {
    test('câu nghiệm thu: 3 khoản, 185.000; không ghi sổ khi dừng, chỉ ghi khi bấm Lưu', () async {
      await listen();
      mic.last.onPartial('Sáng ăn phở');
      expect(voice.partial, 'Sáng ăn phở');
      await voice.stop();
      expect((voice.phase, c.lines.length, txns().length), (VoicePhase.finishing, 0, 0));
      mic.last.onFinal(demo);
      expect(voice.phase, VoicePhase.idle);
      expect(c.lines.map((l) => (l.amount, l.type, l.source)), [
        (35000.0, 1, EntrySource.voice),
        (50000.0, 1, EntrySource.voice),
        (100000.0, 1, EntrySource.voice),
      ]);
      expect(txns(), isEmpty, reason: 'nhận kết quả không được ghi sổ');
      expect(store.dirtyCountOf({E.transactions}), isZero, reason: 'không có gì chờ đồng bộ');
      c.setSelected(c.lines.last, false);
      final r = await c.save();
      expect(r.saved, hasLength(2));
      expect(txns().fold<double>(0, (s, t) => s + t.amount), 85000);
    });

    test('bản tạm lặp và dài dần: chỉ thay tại chỗ, không nối, không tạo dòng', () async {
      await listen();
      var beats = 0;
      voice.addListener(() => beats++);
      for (final p in ['ăn', 'ăn phở', 'ăn phở', 'ăn phở', 'ăn phở ba mươi nghìn']) {
        mic.last.onPartial(p);
      }
      expect((voice.partial, beats, c.lines.length), ('ăn phở ba mươi nghìn', 3, 0));
    });

    test('bản cuối tới hai lần: chỉ nhận một', () async {
      await say('ăn phở ba mươi nghìn');
      mic.last.onFinal('ăn phở ba mươi nghìn');
      mic.last.onFinal('ăn phở bốn mươi nghìn');
      expect(c.lines.single.amount, 30000);
    });

    test('máy tự kết thúc không cần bấm Dừng', () async {
      await listen();
      mic.last.onEnded();
      expect(voice.phase, VoicePhase.finishing);
      mic.last.onFinal('ăn phở ba mươi nghìn');
      expect(c.lines, hasLength(1));
    });

    test('hủy: vé bị hủy TRƯỚC khi dừng plugin; bản cuối tới trong lúc dừng hoặc sau đó đều bỏ; nháp cũ nguyên vẹn', () async {
      c.setText('cà phê 30k');
      final before = jsonEncode(c.draft.toJson());
      await listen();
      final e = mic.last;
      mic.onCancel = () => e.onFinal('ăn phở ba mươi nghìn');
      await voice.cancel();
      e.onFinal('ăn phở ba mươi nghìn');
      expect((voice.phase, voice.partial, voice.visible), (VoicePhase.idle, '', false));
      expect(jsonEncode(c.draft.toJson()), before);
      expect(txns(), isEmpty);
    });

    test('kết quả trễ của lượt trước không rơi vào lượt sau', () async {
      await listen();
      final old = mic.last;
      await voice.cancel();
      await listen();
      old
        ..onPartial('lượt cũ')
        ..onEnded()
        ..onError(VoiceIssue.network)
        ..onFinal('ăn phở ba mươi nghìn');
      expect((voice.phase, voice.partial, c.lines.length), (VoicePhase.listening, '', 0));
      mic.last.onFinal('cà phê hai mươi nghìn');
      expect(c.lines.single.amount, 20000);
    });

    test('đang nghe thì không mở được lượt thứ hai', () async {
      await listen();
      expect(await voice.start(target), isFalse);
      expect(mic.starts, 1);
    });

    test('hủy trong lúc đang xin quyền: quyền cấp xong cũng không nghe', () async {
      mic.gate = Completer<void>();
      final f = voice.start(target);
      expect(voice.phase, VoicePhase.starting);
      await voice.cancel();
      mic.gate!.complete();
      expect(await f, isFalse);
      mic.last.onListening();
      expect(voice.phase, VoicePhase.idle);
    });
  });

  group('Không có kết quả cuối', () {
    test('chỉ có bản tạm: hết giờ thì chờ người dùng chọn "Dùng đoạn này"; bản cuối tới trễ không thêm lần nữa', () async {
      await listen();
      final e = mic.last..onPartial('ăn phở ba mươi nghìn');
      await voice.stop();
      await Future<void>.delayed(const Duration(milliseconds: 80));
      expect((voice.phase, voice.offer?.why, c.lines.length), (VoicePhase.idle, VoiceOfferWhy.partialOnly, 0));
      e.onFinal('ăn phở ba mươi nghìn');
      expect(c.lines, isEmpty);
      voice.useOffer();
      e.onFinal('ăn phở ba mươi nghìn');
      expect(c.lines.single.amount, 30000);
    });
    test('không nghe được gì: báo không nghe rõ', () async {
      await listen();
      await voice.stop();
      await Future<void>.delayed(const Duration(milliseconds: 80));
      expect((voice.phase, voice.issue, voice.offer), (VoicePhase.idle, VoiceIssue.noSpeech, null));
      await listen();
      mic.last.onFinal('  ');
      expect(voice.issue, VoiceIssue.noSpeech);
    });
    test('mất mạng giữa chừng: báo mạng, giữ bản tạm để chọn, nháp nguyên', () async {
      c.setText('cà phê 30k');
      await listen();
      mic.last
        ..onPartial('ăn phở ba mươi nghìn')
        ..onError(VoiceIssue.network);
      expect((voice.issue, voice.offer?.text, c.lines.length), (VoiceIssue.network, 'ăn phở ba mươi nghìn', 1));
      voice.dismiss();
      expect((voice.visible, c.lines.length), (false, 1));
    });
    for (final i in [VoiceIssue.permission, VoiceIssue.noService, VoiceIssue.noVietnamese, VoiceIssue.busy, VoiceIssue.network]) {
      test('không mở được micro (${i.name}): báo đúng lý do, gõ vẫn dùng được, thử lại được', () async {
        mic.fail = i;
        expect(await voice.start(target), isFalse);
        expect((voice.phase, voice.issue), (VoicePhase.idle, i));
        c.setText('cà phê 30k');
        expect(c.lines.single.amount, 30000);
        mic.fail = null;
        await listen();
        expect(voice.issue, isNull);
      });
    }
  });

  group('Đoạn chờ quyết định không bị lượt mới xóa (VO-01)', () {
    const pho = 'ăn phở ba mươi nghìn';

    /// Nháp đủ 20 khoản: mọi đoạn nói thêm đều bị từ chối.
    void fill() => c.setText([for (var i = 1; i <= quickMaxLines; i++) 'món$i ${i}0k'].join(', '));

    final cases = <String, (VoiceOfferWhy, Future<void> Function())>{
      'chỉ có bản tạm': (
        VoiceOfferWhy.partialOnly,
        () async {
          await listen();
          mic.last.onPartial(pho);
          await voice.stop();
          await Future<void>.delayed(const Duration(milliseconds: 80));
        },
      ),
      'lỗi mạng kèm bản tạm': (
        VoiceOfferWhy.partialOnly,
        () async {
          await listen();
          mic.last
            ..onPartial(pho)
            ..onError(VoiceIssue.network);
        },
      ),
      'nháp đổi trong lúc nghe': (
        VoiceOfferWhy.draftChanged,
        () async {
          c.setText('cà phê 20k');
          await listen();
          c.setAmount(c.lines.single, 25000);
          mic.last.onFinal(pho);
        },
      ),
      'không nối được': (
        VoiceOfferWhy.refused,
        () async {
          fill();
          await say(pho);
        },
      ),
    };
    for (final MapEntry(key: name, value: (why, make)) in cases.entries) {
      test('$name: bấm micro liên tục không mở lượt hai, đoạn và bản nháp còn nguyên', () async {
        await make();
        final held = voice.offer, issue = voice.issue, draft = jsonEncode(c.draft.toJson());
        expect((held?.text, held?.why), (pho, why));
        for (var i = 0; i < 3; i++) {
          expect(await voice.start(target), isFalse);
        }
        expect(await Future.wait([voice.start(target), voice.start(target)]), [false, false]);
        expect((mic.starts, voice.phase, voice.issue), (1, VoicePhase.idle, issue));
        expect(voice.offer, same(held));
        expect(jsonEncode(c.draft.toJson()), draft);
        expect(txns(), isEmpty);
      });

      test('$name: "Bỏ qua" không đổi nháp cũ, rồi nói tiếp được', () async {
        await make();
        final draft = jsonEncode(c.draft.toJson());
        voice.dismiss();
        expect(voice.visible, isFalse);
        expect(jsonEncode(c.draft.toJson()), draft);
        await listen();
        expect(mic.starts, 2);
      });

      if (why != VoiceOfferWhy.refused) {
        test('$name: dùng hai lần chỉ thêm một nhóm dòng, chưa ghi sổ; đã nối rồi thì nói tiếp được', () async {
          await make();
          final n = c.lines.length;
          voice
            ..useOffer()
            ..useOffer();
          expect((c.lines.length, c.lines.last.amount), (n + 1, 30000));
          expect((voice.added?.count, voice.offer), (1, null));
          expect(txns(), isEmpty);
          await listen();
          expect(mic.starts, 2);
        });
      }
    }

    test('nối thất bại: đoạn vẫn chờ; sửa nháp rồi nối lại thì vào đúng một lần', () async {
      fill();
      await say(pho);
      voice.useOffer();
      expect((voice.offer?.text, voice.offer?.why, c.lines.length), (pho, VoiceOfferWhy.refused, quickMaxLines));
      c.removeLine(c.lines.last);
      voice
        ..useOffer()
        ..useOffer();
      expect((voice.offer, c.lines.length, c.lines.last.amount), (null, quickMaxLines, 30000));
      expect(txns(), isEmpty);
    });

    test('đổi chủ: đoạn của A không chặn B, không hiện và không vào nháp của B', () async {
      await listen();
      mic.last.onPartial(pho);
      mic.last.onError(VoiceIssue.network);
      user = 'u2';
      final cb = QuickEntryController(store: store, userId: () => user, now: () => now);
      final b = DraftVoiceTarget(cb, allowed: () => true);
      expect(voice.isFor(b), isFalse);
      expect(await voice.start(b), isTrue);
      expect(voice.offer, isNull);
      voice.useOffer();
      expect(cb.lines, isEmpty);
      await voice.reset();
      cb.dispose();
    });

    test('màn khác cùng chủ: không giật mất đoạn đang chờ; màn cũ đóng thì mở được', () async {
      await listen();
      mic.last.onPartial(pho);
      mic.last.onError(VoiceIssue.network);
      final other = DraftVoiceTarget(c, allowed: () => true);
      expect(await voice.start(other), isFalse);
      expect((voice.offer?.text, voice.isFor(target)), (pho, true));
      await voice.release(target);
      expect(await voice.start(other), isTrue);
    });
  });

  group('Chủ, quyền, vòng đời app', () {
    test('đổi tài khoản A → B giữa lượt nói: bỏ kết quả, không lẫn nháp', () async {
      await listen();
      mic.last.onPartial('ăn phở ba mươi nghìn');
      user = 'u2';
      mic.last.onFinal('ăn phở ba mươi nghìn');
      expect((c.lines.length, voice.offer), (0, null));
      expect(QuickEntryRepo(store, 'u2').draft(), isNull);
      expect(QuickEntryRepo(store, 'u1').draft(), isNull);
    });
    test('đổi tài khoản khi đoạn nói đang chờ chọn: "Dùng đoạn này" không làm gì', () async {
      await listen();
      mic.last
        ..onPartial('ăn phở ba mươi nghìn')
        ..onError(VoiceIssue.noSpeech);
      user = 'u2';
      voice.useOffer();
      expect(c.lines, isEmpty);
    });
    test('tắt giọng nói / mất quyền giao dịch giữa lượt: bỏ kết quả và không mở lại được', () async {
      await listen();
      allowed = false;
      mic.last.onFinal('ăn phở ba mươi nghìn');
      expect(c.lines, isEmpty);
      expect(await voice.start(target), isFalse);
    });
    test('hủy bản nháp giữa lượt: đoạn nói không tạo nháp mới', () async {
      c.setText('cà phê 30k');
      await listen();
      c.discard();
      mic.last.onFinal('ăn phở ba mươi nghìn');
      expect(c.lines, isEmpty);
    });
    test('chuyển nền: hủy, không tự nghe lại; hộp thoại xin quyền (inactive) thì không hủy', () async {
      for (final s in [AppLifecycleState.inactive, AppLifecycleState.hidden, AppLifecycleState.paused]) {
        await listen();
        final n = mic.starts;
        voice.onLifecycle(s);
        expect((voice.phase, voice.issue), (VoicePhase.idle, VoiceIssue.interrupted), reason: '$s');
        voice.onLifecycle(AppLifecycleState.resumed);
        mic.last.onFinal('ăn phở ba mươi nghìn');
        expect((mic.starts, c.lines.length), (n, 0), reason: '$s');
      }
      mic.gate = Completer<void>();
      final f = voice.start(target);
      voice.onLifecycle(AppLifecycleState.inactive);
      voice.onLifecycle(AppLifecycleState.resumed);
      mic.gate!.complete();
      expect(await f, isTrue);
    });
    test('rời màn: dọn hết, plugin được dừng', () async {
      await listen();
      await voice.reset();
      expect((voice.visible, mic.cancels), (false, 1));
    });
  });

  group('Nói thêm', () {
    test('dòng cũ giữ ID, nội dung đã sửa và nguồn; dòng mới là voice; câu gõ sau đó không đụng dòng nói', () async {
      c.setText('cà phê 30k');
      final typed = c.lines.single;
      await say('ăn phở ba mươi lăm nghìn');
      final spoken = c.lines.last;
      c
        ..setAmount(spoken, 40000)
        ..setNote(spoken, 'Phở bò');
      final kept = jsonEncode(spoken.toJson());
      await say('đổ xăng một trăm nghìn');
      expect(c.lines.map((l) => (l.amount, l.source)), [(30000.0, EntrySource.text), (40000.0, EntrySource.voice), (100000.0, EntrySource.voice)]);
      expect((c.lines[0].id, jsonEncode(c.lines[1].toJson())), (typed.id, kept));
      // Gõ thêm / xoá câu gõ: dòng nói còn nguyên.
      c.setText('cà phê 30k, bánh mì 20k');
      expect(c.lines.map((l) => l.amount), [30000, 20000, 40000, 100000]);
      expect((c.lines[0].id, jsonEncode(c.lines[2].toJson())), (typed.id, kept));
      c.setText('');
      expect(c.lines.map((l) => l.source), [EntrySource.voice, EntrySource.voice]);
      // Mở lại nháp từ đĩa vẫn đúng nguồn.
      final again = QuickEntryController(store: store, userId: () => user, now: () => now);
      expect(again.lines.map((l) => (l.id, l.source, l.amount)), c.lines.map((l) => (l.id, l.source, l.amount)));
    });

    test('sửa nháp trong lúc chờ kết quả: hỏi nối thêm hay bỏ qua, không tự nối', () async {
      c.setText('cà phê 30k');
      await listen();
      c.setAmount(c.lines.single, 25000);
      mic.last.onFinal('ăn phở ba mươi nghìn');
      expect((voice.offer?.why, c.lines.length), (VoiceOfferWhy.draftChanged, 1));
      voice.useOffer();
      expect(c.lines.map((l) => l.amount), [25000, 30000]);
      await listen();
      c.setAmount(c.lines.first, 26000);
      mic.last.onFinal('ăn phở ba mươi nghìn');
      voice.dismiss();
      expect(c.lines, hasLength(2));
    });

    test('câu gõ dở chưa phân tích cũng tính là đã sửa', () async {
      var pending = '';
      final t = DraftVoiceTarget(c, allowed: () => true, flush: () => pending == c.draft.text ? null : c.setText(pending));
      await voice.start(t);
      pending = 'cà phê 30k';
      mic.last.onFinal('ăn phở ba mươi nghìn');
      expect((voice.offer?.why, c.lines.single.amount), (VoiceOfferWhy.draftChanged, 30000));
      expect(c.draft.text, 'cà phê 30k');
    });

    test('nói trùng lượt trước hoặc trùng câu gõ: cảnh báo; hai khoản giống nhau trong một câu thì không', () async {
      await say('cà phê ba mươi nghìn, cà phê ba mươi nghìn');
      expect(c.lines.map(c.repeatOf), [null, null]);
      await say('cà phê ba mươi nghìn');
      expect(c.repeatOf(c.lines.last)?.id, c.lines.first.id);
      c.keepRepeat(c.lines.last);
      expect(c.repeatOf(c.lines.last), isNull);
      expect(c.lines, hasLength(3), reason: 'chỉ cảnh báo, không tự bỏ');
    });

    group('"Giữ cả hai" chỉ cho đúng cặp và đúng dữ liệu (VO-02)', () {
      const cf30 = 'cà phê ba mươi nghìn', cf50 = 'cà phê năm mươi nghìn';
      DraftLine at(int i) => c.lines[i];
      String? hit(int i) => c.repeatOf(at(i))?.id;

      /// Mở lại nháp từ kho.
      void reopen() {
        store.setMeta('_', '');
        c.dispose();
        c = QuickEntryController(store: store, userId: () => user, now: () => now);
        target = DraftVoiceTarget(c, allowed: () => allowed);
      }

      /// [first], [second], rồi 30 nghìn; dòng cuối giống dòng đầu và đã được giữ.
      Future<void> kept(String second) async {
        await say(cf30);
        await say(second);
        await say(cf30);
        expect(hit(2), at(0).id);
        c.keepRepeat(at(2));
        expect(hit(2), isNull);
      }

      test('A 30, C 50, B 30: giữ A và B, sửa B thành 50 → báo B trùng C; mở lại nháp vẫn báo', () async {
        await kept(cf50);
        c.setAmount(at(2), 50000);
        expect(hit(2), at(1).id);
        reopen();
        expect(hit(2), at(1).id);
        expect(c.lines, hasLength(3), reason: 'chỉ cảnh báo, không tự bỏ');
      });

      test('A 30, B 30, C 50: giữ A và B, sửa B thành 50 → báo C trùng B', () async {
        await say(cf30);
        await say(cf30);
        await say(cf50);
        c.keepRepeat(at(1));
        expect([for (var i = 0; i < 3; i++) hit(i)], [null, null, null]);
        c.setAmount(at(1), 50000);
        expect((hit(1), hit(2)), (null, at(1).id));
      });

      test('cặp đã giữ và chưa đổi: không nhắc lại, kể cả sau khi mở lại nháp và sửa thứ không dùng để so', () async {
        await kept(cf50);
        c.setCategory(at(2), 'an');
        c.setSelected(at(2), false);
        c.setText('phở 45k');
        expect(c.repeatOf(c.lines.last), isNull);
        reopen();
        expect(c.lines.map(c.repeatOf), everyElement(isNull));
      });

      test('sửa phía còn lại (dòng gõ) rồi trùng lại với dữ liệu mới → nhắc lại', () async {
        c.setText('cà phê 30k');
        await say(cf30);
        c.keepRepeat(c.lines.last);
        c.setText('cà phê 50k');
        expect(c.repeatOf(c.lines.last), isNull);
        c.setAmount(c.lines.last, 50000);
        expect(c.repeatOf(c.lines.last)?.id, c.lines.first.id);
      });

      test('ba dòng giống nhau: cảnh báo nêu cả hai dòng trước, giữ một lần là đủ; dòng thứ tư là cặp mới', () async {
        await say(cf30);
        await say(cf30);
        await say(cf30);
        expect(c.repeatsOf(at(2)).map((l) => l.id), [at(0).id, at(1).id]);
        c.keepRepeat(at(2));
        expect((hit(1), hit(2)), (at(0).id, null), reason: 'cặp thứ nhất và thứ hai chưa được xác nhận');
        await say(cf30);
        expect(c.repeatsOf(at(3)), hasLength(3));
      });

      test('đổi ví hàng loạt', () async {
        await say(cf30);
        await say('$cf30 bằng ví BIDV');
        await say(cf30);
        expect(at(1).accountId, 'bidv');
        c.keepRepeat(at(2));
        c.setSelected(at(0), false);
        c.applyAccount('bidv');
        expect((at(0).accountId, at(2).accountId), ('cash', 'bidv'));
        expect(hit(2), at(1).id);
      });

      test('trả lời câu hỏi phạm vi làm đổi ngày', () async {
        await say(cf30);
        await say(cf30);
        await say(cf30);
        c.setAt(at(1), DateTime(2026, 12, 23, 9));
        expect(hit(2), at(0).id);
        c.keepRepeat(at(2));
        at(2).needs[DraftNeed.date] = 'Ngày nào?';
        c.answerHint(BatchHint.date(DateTime(2026, 12, 23), [at(2).id]));
        expect(hit(2), at(1).id);
      });

      test('tách dòng: phần mới không thừa hưởng xác nhận, phần còn lại được so lại', () async {
        await say(cf50);
        await say(cf30);
        await say(cf50);
        c.keepRepeat(at(2));
        final part = c.splitLine(at(2), 20000)!;
        expect(at(2).amount, 30000);
        expect(hit(2), at(1).id);
        c.setAmount(part, 50000);
        await say(cf50);
        expect(c.repeatOf(c.lines.last), isNotNull);
      });

      test('xóa dòng đã giữ rồi có dòng mới giống hệt → cặp mới, nhắc lại; hoàn tác thì cặp cũ còn giữ', () async {
        await kept(cf50);
        final a = at(0);
        c.removeLine(a);
        expect(c.repeatOf(c.lines.last), isNull);
        c.restoreLine(a, 0);
        expect(hit(2), isNull);
        c.removeLine(a);
        c.setText('cà phê 30k');
        expect(c.repeatOf(c.lines.last)?.source, EntrySource.text);
      });

      test('nháp cũ chỉ có cờ repeatOk: đọc được, dòng còn nguyên, nhắc lại vì không biết đã giữ cặp nào', () async {
        await say(cf30);
        await say(cf30);
        final old = c.draft.toJson();
        for (final l in old['lines'] as List) {
          (l as Map)['repeatOk'] = true;
        }
        final d = EntryDraft.fromJson(jsonDecode(jsonEncode(old)) as Map<String, dynamic>);
        c.repo.saveDraft(d);
        reopen();
        expect(c.lines.map((l) => l.amount), [30000, 30000]);
        expect(hit(1), at(0).id);
      });

      test('chuyển khoản tới hai ví khác nhau không phải trùng; cùng ví nhận thì báo', () async {
        store.put(E.accounts, {'id': 'tk', 'name': 'Tiết kiệm', 'type': 2, 'currencyCode': 'VND', 'openingBalance': 0, 'sortOrder': 3});
        for (final to in ['bidv', 'tk', 'bidv']) {
          await say(cf30);
          final l = c.lines.last;
          c
            ..setType(l, TxType.transfer)
            ..setAccount(l, 'cash')
            ..setToAccount(l, to);
        }
        expect((hit(1), hit(2)), (null, at(0).id));
        c.keepRepeat(at(2));
        c.setToAccount(at(2), 'tk');
        expect(hit(2), at(1).id);
      });

      test('xác nhận trong nháp và xác nhận trùng với sổ không dùng chung', () async {
        store.put(E.transactions, {
          'id': 'x',
          'type': 1,
          'amount': 30000,
          'currencyCode': 'VND',
          'accountId': 'cash',
          'categoryId': 'cf',
          'occurredAt': now.toIso8601String(),
        });
        await say(cf30);
        await say(cf30);
        c.keepDuplicate(at(1));
        expect((c.duplicateOf(at(1)), hit(1)), (null, at(0).id));
        c.keepRepeat(at(1));
        expect((c.duplicateOf(at(0))?.id, hit(1)), ('x', null));
      });
    });

    test('trùng với sổ vẫn được kiểm tra như dòng gõ', () async {
      store.put(E.transactions, {
        'id': 'x',
        'type': 1,
        'amount': 30000,
        'currencyCode': 'VND',
        'accountId': 'cash',
        'categoryId': 'cf',
        'occurredAt': now.toIso8601String(),
      });
      await say('cà phê ba mươi nghìn');
      expect(c.duplicateOf(c.lines.single)?.id, 'x');
      c.keepRepeat(c.lines.single);
      expect(c.duplicateOf(c.lines.single)?.id, 'x', reason: 'bỏ qua cảnh báo trong nháp không bỏ qua cảnh báo với sổ');
    });

    test('"Bỏ đoạn vừa nói": chỉ bỏ dòng chưa sửa của lượt đó', () async {
      await say('ăn phở ba mươi nghìn');
      final first = c.lines.single.id;
      await say('cà phê hai mươi nghìn, đổ xăng năm mươi nghìn');
      c.setAmount(c.lines[1], 22000);
      c.removeSpoken(voice.added!.segment);
      expect(c.lines.map((l) => (l.id == first, l.amount)), [(true, 30000.0), (false, 22000.0)]);
    });

    test('quá 20 khoản hoặc quá dài: từ chối, không cắt, đoạn nói còn trên màn', () async {
      c.setText(List.filled(19, 'phở 45k').join(', '));
      await say('ăn phở ba mươi nghìn, cà phê hai mươi nghìn');
      expect((c.lines.length, voice.offer?.why), (19, VoiceOfferWhy.refused));
      expect(voice.offer?.message, contains('20'));
      voice.dismiss(); // đoạn chờ phải được quyết định rồi mới nói tiếp (VO-01)
      await say('a ' * 600);
      expect(voice.offer?.message, contains('1.000'));
    });

    test('câu hỏi phạm vi ví của lượt nói còn nguyên khi sửa câu gõ', () async {
      await say('ăn phở ba mươi nghìn, đổ xăng năm mươi nghìn bằng BIDV');
      c.setText('cà phê 30k');
      expect(c.openHints.single.lineIds, hasLength(2));
      c.answerHint(c.openHints.single, accountId: 'bidv');
      expect(c.lines.map((l) => l.accountId), ['cash', 'bidv', 'bidv']);
    });
  });

  group('Lưu', () {
    test('số tiền mơ hồ chặn đúng dòng đó tới khi chọn; chọn xong lưu cùng ID', () async {
      await say('ăn phở ba lăm, đổ xăng một trăm nghìn');
      expect(c.problems(c.lines.first), contains(DraftNeed.amount));
      final r = await c.save();
      expect((r.saved.length, txns().single.amount), (1, 100000));
      final id = c.lines.first.id;
      c.setAmount(c.lines.first, c.lines.first.amountChoices.first);
      await c.save();
      expect(txns().firstWhere((t) => t.id == id).amount, 35000);
      expect(txns(), hasLength(2));
    });
    test('bấm Lưu hai lần liên tiếp: một bản ghi mỗi dòng', () async {
      await say(demo);
      final r = await Future.wait([c.save(), c.save()]);
      expect((r.first.saved.length, r.last.busy, txns().length), (3, true, 3));
    });
    test('đang lưu thì đoạn nói không chen vào nháp', () async {
      await say('ăn phở ba mươi nghìn');
      final f = c.save();
      expect(c.addSpoken('cà phê hai mươi nghìn').error, isNotNull);
      await f;
      expect(txns(), hasLength(1));
    });
    test('chuyển khoản nói bằng lời: một giao dịch chuyển, tổng chi không tăng', () async {
      await say('chuyển năm trăm nghìn từ BIDV sang tiền mặt');
      await c.save();
      expect((txns().single.type, txns().single.accountId, txns().single.toAccountId), (3, 'bidv', 'cash'));
    });
    test('bản ghi vào sổ không mang câu nói hay dấu vết lượt nói', () async {
      await say('ăn phở ba mươi nghìn');
      await c.save();
      final raw = jsonEncode(store.all(E.transactions).single);
      expect(raw, isNot(contains('ba muoi')));
      expect(raw, isNot(contains('segment')));
    });
  });

  test('cài đặt theo tài khoản, khách tách riêng; mặc định bật, có nút trong màn và ở Tổng quan', () {
    final a = QuickEntryRepo(store, 'u1'), b = QuickEntryRepo(store, 'u2'), guest = QuickEntryRepo(store, QuickEntryRepo.ownerOf(null));
    for (final r in [a, b, guest]) {
      expect((r.voice, r.voiceButton, r.voiceHome, r.voiceIntroSeen), (true, true, true, false));
    }
    a
      ..voice = false
      ..voiceButton = false
      ..voiceHome = false
      ..markVoiceIntroSeen();
    expect((a.voice, a.voiceButton, a.voiceHome, a.voiceIntroSeen), (false, false, false, true));
    for (final r in [b, guest]) {
      expect((r.voice, r.voiceButton, r.voiceHome, r.voiceIntroSeen), (true, true, true, false));
    }
  });

  test('nháp 1A không có trường mới vẫn đọc được; dòng gõ không ghi thêm trường', () {
    c.setText('cà phê 30k');
    final j = c.lines.single.toJson();
    expect(j.keys, isNot(contains('segment')));
    expect(DraftLine.fromJson(j).segment, '');
  });

  group('Lớp bọc plugin', () {
    late _Platform p;
    late DeviceSpeechEngine engine;
    late RecordingEvents ev;

    setUp(() {
      SpeechToTextPlatform.instance = p = _Platform();
      engine = DeviceSpeechEngine(SpeechToText.withMethodChannel());
      ev = RecordingEvents();
    });

    // testWidgets: đồng hồ giả, để thời hạn chờ của lớp bọc chạy tức thì.
    Future<VoiceIssue?> started(WidgetTester t, SpeechEvents e) async {
      VoiceIssue? issue;
      unawaited(engine.start(e).then<void>((_) {}, onError: (Object x) => issue = (x as VoiceFailure).issue));
      await t.pump(const Duration(seconds: 3));
      await t.pump(const Duration(seconds: 3));
      return issue;
    }

    /// Đóng micro và chạy hết các đồng hồ còn chờ.
    Future<void> close(WidgetTester t) async {
      unawaited(engine.cancel());
      await t.pump(const Duration(seconds: 5));
    }

    testWidgets('luôn chỉ định tiếng Việt, không xin Bluetooth, nhận bản tạm', (t) async {
      for (final (locales, want) in [
        (['en_US:English', 'vi_VN:Tiếng Việt'], 'vi_VN'),
        (['en-US:English', 'vi-VN:Vietnamese'], 'vi-VN'),
        (['en_US:English', 'vi:Tiếng Việt'], 'vi'),
        (['en_US:English'], 'vi_VN'), // Android: danh sách không đầy đủ → vẫn yêu cầu tiếng Việt, không dùng tiếng Anh
        (<String>[], 'vi_VN'),
      ]) {
        p = _Platform()..names = locales;
        SpeechToTextPlatform.instance = p;
        engine = DeviceSpeechEngine(SpeechToText.withMethodChannel());
        expect(await started(t, ev), isNull);
        expect((p.options!.localeId, p.options!.partialResults, p.options!.onDevice), (want, true, false));
        expect(p.config!.map((o) => (o.platform, o.name, o.value)), [('android', 'noBluetooth', true)]);
        expect(p.debug, isFalse);
      }
      await close(t);
    });

    testWidgets('iOS không có tiếng Việt → báo thiếu tiếng Việt, không mở micro', (t) async {
      p.names = ['en_US:English'];
      expect(await started(t, ev), VoiceIssue.noVietnamese);
      expect(p.listens, 0);
    }, variant: TargetPlatformVariant.only(TargetPlatform.iOS));

    testWidgets('Android 13+: hỏi danh sách ngôn ngữ không được trả lời → vẫn nghe tiếng Việt sau thời hạn', (t) async {
      p.namesHang = true;
      expect(await started(t, ev), isNull);
      expect(p.options!.localeId, 'vi_VN');
      await close(t);
    });

    testWidgets('từ chối quyền, không có dịch vụ, micro bận', (t) async {
      p.granted = false;
      expect(await started(t, ev), VoiceIssue.permission);
      p
        ..granted = true
        ..initError = PlatformException(code: 'recognizerNotAvailable');
      expect(await started(t, ev), VoiceIssue.noService);
      p
        ..initError = null
        ..refuse = true;
      expect(await started(t, ev), VoiceIssue.busy);
      await close(t);
    });

    testWidgets('hủy trong lúc xin quyền: không gọi listen', (t) async {
      p.initGate = Completer<void>();
      engine.start(ev);
      await t.pump();
      engine.cancel();
      p.initGate!.complete();
      await t.pump(const Duration(seconds: 3));
      expect(p.listens, 0);
    });

    testWidgets('hủy đúng lúc micro đang mở: đóng lại ngay', (t) async {
      final n = FakeSpeechNative()..gate = Completer<void>();
      addTearDown(n.dispose);
      engine.start(ev);
      await t.pump(const Duration(seconds: 1));
      expect(n.listens, 1);
      engine.cancel();
      await t.pump();
      n.gate!.complete();
      await t.pump(const Duration(seconds: 1));
      expect(n.calls, ['listen 0', 'cancel 0'], reason: 'lệnh hủy tới sau lệnh mở và đúng lượt đó');
      expect(n.open, isNull);
      expect(ev.log, isEmpty);
      await close(t);
    });

    testWidgets('Dừng: không tự biến bản tạm thành bản cuối; bản cuối của máy tới một lần', (t) async {
      await started(t, ev);
      p
        ..words('ăn phở')
        ..words('ăn phở ba mươi nghìn');
      engine.stop();
      await t.pump(const Duration(seconds: 10));
      expect(ev.log.where((x) => x.startsWith('final')), isEmpty);
      p
        ..words('ăn phở ba mươi nghìn', last: true)
        ..words('ăn phở ba mươi nghìn', last: true);
      expect(ev.log.where((x) => x.startsWith('final')), ['final ăn phở ba mươi nghìn']);
      await close(t);
    });

    testWidgets('mức âm thanh qua kênh thật tới đúng lượt, về thang 0…1', (t) async {
      final n = FakeSpeechNative();
      addTearDown(n.dispose);
      engine.start(ev);
      await t.pump(const Duration(seconds: 1)); // chưa tới hạn 5 giây im lặng của plugin
      for (final raw in [-2.0, 4.0, 10.0]) {
        n.runs[0].level(raw);
      }
      expect(ev.levels, [0, 0.5, 1]);
      engine.cancel();
      final next = RecordingEvents();
      engine.start(next);
      await t.pump(const Duration(seconds: 1));
      n.runs[0].level(10);
      expect((ev.levels.length, next.levels.length), (3, 0));
      await close(t);
    });

    // Trước đây lượt sau phải chờ máy lắng; nay sự kiện mang mã phiên nên mở được ngay mà câu cũ vẫn không lọt vào.
    testWidgets('bản cuối tới trễ sau khi dừng không rơi vào lượt sau, dù lượt sau chưa mở hay đang nghe', (t) async {
      final n = FakeSpeechNative();
      addTearDown(n.dispose);
      await started(t, ev);
      engine.stop();
      await t.pump(const Duration(milliseconds: 100));
      engine.cancel();
      final next = RecordingEvents();
      engine.start(next);
      await t.pump(const Duration(milliseconds: 100));
      n.runs[0].words('lượt cũ', last: true);
      expect(next.log, isEmpty);
      await t.pump(const Duration(seconds: 1));
      await t.pump();
      expect(n.listens, 2);
      n.runs[0].words('lượt cũ', last: true);
      expect(next.log, ['listening']);
      n.runs[1].words('lượt mới', last: true);
      expect(next.log, ['listening', 'final lượt mới']);
      await close(t);
    });

    testWidgets('Android tự kết thúc: nhả trạng thái nghe ngay sau bản cuối để "Nói thêm" không bị báo bận', (t) async {
      await started(t, ev);
      p.words('ăn phở ba mươi nghìn', last: true);
      await t.pump(const Duration(seconds: 1));
      expect(p.cancels, 1);
      expect(await started(t, RecordingEvents()), isNull);
      expect(p.listens, 2);
      await close(t);
    });

    testWidgets('lỗi của máy → đúng lý do', (t) async {
      await started(t, ev);
      p.error('error_network');
      await t.pump(const Duration(seconds: 1));
      expect(ev.log, contains('error network'));
      for (final (code, want) in [
        ('error_no_match', VoiceIssue.noSpeech),
        ('error_speech_timeout', VoiceIssue.noSpeech),
        ('error_busy', VoiceIssue.busy),
        ('error_permission', VoiceIssue.permission),
        ('error_language_unavailable', VoiceIssue.noVietnamese),
        ('error_unknown (-1009)', VoiceIssue.network),
        ('error_speech_recognizer_disabled', VoiceIssue.noService),
        ('error_request_cancelled', null),
        ('error_unknown (7)', VoiceIssue.failed),
      ]) {
        expect(DeviceSpeechEngine.issueOf(code), want, reason: code);
      }
      await close(t);
    });

    testWidgets(
      'chỉ Android và iOS; web và máy tính: không hỗ trợ, mọi nút micro ẩn',
      (t) async => expect(engine.supported, defaultTargetPlatform == TargetPlatform.android || defaultTargetPlatform == TargetPlatform.iOS),
      variant: TargetPlatformVariant.all(),
    );
  });

  group('Khai báo quyền', () {
    test('Android: chỉ RECORD_AUDIO và truy vấn RecognitionService, không Bluetooth', () {
      final m = File('android/app/src/main/AndroidManifest.xml').readAsStringSync().replaceAll(RegExp('<!--.*?-->', dotAll: true), '');
      expect(m, contains('<uses-permission android:name="android.permission.RECORD_AUDIO"/>'));
      expect(m, contains('<action android:name="android.speech.RecognitionService"/>'));
      expect(m, isNot(contains('BLUETOOTH')));
    });
    test('iOS: mô tả micro và nhận dạng lời nói đúng sự thật', () {
      final p = File('ios/Runner/Info.plist').readAsStringSync();
      String text(String key) => RegExp('<key>$key</key>\\s*<string>(.*?)</string>', dotAll: true).firstMatch(p)![1]!;
      expect(text('NSMicrophoneUsageDescription'), contains('bấm nút nói'));
      expect(text('NSMicrophoneUsageDescription'), isNot(contains('không bao giờ')));
      expect(text('NSSpeechRecognitionUsageDescription'), contains('Apple'));
    });
    test('chính sách quyền riêng tư có mục giọng nói', () {
      final d = jsonDecode(File('assets/legal/legal.json').readAsStringSync()) as Map;
      final all = [for (final s in (d['privacy'] as Map)['sections'] as List) (s as Map)['body'] as String].join('\n');
      expect(all, contains('dịch vụ nhận diện giọng nói của hệ điều hành'));
      expect(all, isNot(contains('Máy ảnh không bao giờ bật micro hay ghi âm. Ứng dụng không tự chụp')));
    });
  });
}

/// Nền tảng giả của plugin: ghi lại lệnh, phát sự kiện như máy thật.
class _Platform extends SpeechToTextPlatform {
  List<String> names = ['vi_VN:Tiếng Việt'];
  bool namesHang = false, granted = true, refuse = false;
  Object? initError;
  Completer<void>? initGate, listenGate;
  int listens = 0, cancels = 0;
  SpeechListenOptions? options;
  List<SpeechConfigOption>? config;
  Object? debug;

  @override
  Future<bool> hasPermission() async => granted;
  @override
  Future<bool> initialize({debugLogging = false, List<SpeechConfigOption>? options}) async {
    config = options;
    debug = debugLogging;
    await initGate?.future;
    if (initError case final e?) throw e;
    return granted;
  }

  @override
  Future<List<dynamic>> locales() => namesHang ? Completer<List<dynamic>>().future : Future.value(names);
  @override
  Future<bool> listen({String? localeId, partialResults = true, onDevice = false, int listenMode = 0, sampleRate = 0, SpeechListenOptions? options}) async {
    listens++;
    this.options = options;
    await listenGate?.future;
    if (refuse) return false;
    onStatus?.call('listening');
    return true;
  }

  @override
  Future<void> stop() async => onStatus?.call('notListening');
  @override
  Future<void> cancel() async {
    cancels++;
    onStatus?.call('notListening');
  }

  void words(String text, {bool last = false}) => onTextRecognition?.call(
    jsonEncode({
      'alternates': [
        {'recognizedWords': text, 'confidence': 0.9},
      ],
      'resultType': last ? 2 : 0,
    }),
  );
  void error(String code) => onError?.call(jsonEncode({'errorMsg': code, 'permanent': true}));
}
