// Nhập nhanh bằng giọng nói, cả chuỗi mã thật: kênh native → plugin → lớp bọc → lượt nói → bản nháp (VO-01…VO-03, VO-05).
// Chỉ phần máy là GIẢ (support/fake_speech_native.dart). Dữ liệu giả, kho trong bộ nhớ, không mạng.
import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart' show AppLifecycleState;
import 'package:flutter_test/flutter_test.dart';
import 'package:hive_ce/hive.dart';
import 'package:lht_money/data/local_store.dart';
import 'package:lht_money/data/logic.dart';
import 'package:lht_money/data/quick_entry/quick_entry_controller.dart';
import 'package:lht_money/data/quick_entry/quick_entry_repo.dart';
import 'package:lht_money/data/quick_entry/speech_engine_device.dart';
import 'package:lht_money/data/quick_entry/voice_input.dart';
import 'package:speech_to_text/speech_to_text.dart';

import 'support/fake_speech_native.dart';

final _both = TargetPlatformVariant({TargetPlatform.android, TargetPlatform.iOS});

void main() {
  late Directory dir;
  late LocalStore store;
  late FakeSpeechNative n;
  late VoiceInput voice;
  late QuickEntryController c;
  String? user;

  QuickEntryController controller() => QuickEntryController(store: store, userId: () => user, now: () => DateTime(2026, 12, 24, 20, 15));
  DraftVoiceTarget targetOf(QuickEntryController c) => DraftVoiceTarget(c, allowed: () => true);

  setUp(() async {
    TestWidgetsFlutterBinding.ensureInitialized();
    await Hive.close();
    dir = await Directory.systemTemp.createTemp('lht_voice_stack');
    Hive.init(dir.path);
    for (final b in ['records', 'meta', 'file_meta', 'local_files', 'outbox']) {
      await Hive.openBox<String>(b, bytes: Uint8List(0));
    }
    await Hive.openBox<int>('dirty', bytes: Uint8List(0));
    store = LocalStore();
    await store.initForTest(filesDir: '${dir.path}/f');
    store.put(E.appSettings, {'id': 's', 'baseCurrencyCode': 'VND', 'financeMonthStartDay': 1, 'defaultAccountId': 'cash'});
    store.put(E.currencies, {'id': 'vnd', 'code': 'VND', 'symbol': '₫', 'decimals': 0, 'isBase': true});
    store.put(E.accounts, {'id': 'cash', 'name': 'Tiền mặt', 'type': 1, 'currencyCode': 'VND', 'openingBalance': 1000000, 'sortOrder': 1});
    for (final (id, name) in [('an', 'Ăn uống'), ('cf', 'Cà phê'), ('xang', 'Xăng xe')]) {
      store.put(E.categories, {'id': id, 'name': name, 'type': 1});
    }
    user = 'u1';
    n = FakeSpeechNative();
    voice = VoiceInput(DeviceSpeechEngine(SpeechToText.withMethodChannel()));
    c = controller();
  });
  tearDown(() async {
    n.dispose();
    await dir.delete(recursive: true);
  });

  Future<void> wait(WidgetTester t, [int ms = 1000]) async {
    await t.pump(const Duration(milliseconds: 1));
    await t.pump(Duration(milliseconds: ms));
    await t.pump(const Duration(milliseconds: 1));
  }

  Future<void> listen(WidgetTester t, QuickEntryController c) async {
    unawaited(voice.start(targetOf(c)));
    await wait(t);
    expect(voice.phase, VoicePhase.listening);
  }

  void nothingRecorded() {
    expect(Finance(store).transactions, isEmpty);
    expect(store.dirtyCountOf({E.transactions}), isZero);
  }

  Future<void> close(WidgetTester t) async {
    await voice.reset();
    for (var i = 0; i < 3; i++) {
      await t.pump(const Duration(seconds: 4));
    }
    expect(n.open, isNull, reason: 'micro đã đóng');
    voice.dispose();
  }

  testWidgets('A dừng, không bao giờ có bản cuối; B chỉ có một bản cuối "ăn sáng 35 nghìn" → nháp có đúng một dòng 35.000, chưa ghi sổ', (t) async {
    await listen(t, c);
    unawaited(voice.stop());
    await t.pump(const Duration(seconds: 4));
    expect((voice.phase, voice.issue), (VoicePhase.idle, VoiceIssue.noSpeech));
    await listen(t, c);
    n.runs[1].words('ăn sáng 35 nghìn', last: true);
    await wait(t, 50);
    expect(c.lines.single.amount, 35000, reason: 'nhận ngay bản cuối duy nhất, không cần bản thứ hai');
    n.runs[1].words('ăn sáng 35 nghìn', last: true);
    n.runs[0].words('ăn sáng 35 nghìn', last: true);
    await wait(t, 50);
    expect(c.lines.single.amount, 35000);
    nothingRecorded();
    await close(t);
  }, variant: _both);

  testWidgets('bấm Dừng nhiều lần, bản cuối tới hai lần → một nhóm dòng, tổng 185.000, chưa ghi sổ (VO-01)', (t) async {
    await listen(t, c);
    for (var i = 0; i < 3; i++) {
      unawaited(voice.stop());
    }
    await wait(t, 100);
    for (var i = 0; i < 2; i++) {
      n.runs[0].words('Sáng ăn phở ba mươi lăm nghìn, trưa ăn cơm năm mươi nghìn, chiều đổ xăng một trăm nghìn', last: true);
    }
    await wait(t, 50);
    expect(c.lines.map((l) => l.amount), [35000, 50000, 100000]);
    nothingRecorded();
    await close(t);
  }, variant: _both);

  testWidgets('A đăng xuất lúc đang nói, B đăng nhập và nói: câu của A tới lúc nào cũng không vào nháp của ai', (t) async {
    await listen(t, c);
    n.runs[0].words('câu của A ba mươi nghìn');
    unawaited(voice.reset()); // màn Nhập nhanh của A đóng khi đăng xuất
    user = 'u2';
    final mine = controller();
    n.runs[0].words('câu của A ba mươi nghìn', last: true);
    await listen(t, mine);
    n.runs[0]
      ..words('câu của A ba mươi nghìn', last: true)
      ..ends('error_network');
    await wait(t, 100);
    expect((voice.phase, voice.partial, mine.lines.length, c.lines.length), (VoicePhase.listening, '', 0, 0));
    n.runs[1].words('cà phê hai mươi nghìn', last: true);
    await wait(t, 50);
    expect(mine.lines.single.amount, 20000);
    expect(QuickEntryRepo(store, 'u1').draft(), isNull);
    nothingRecorded();
    await close(t);
  }, variant: _both);

  for (final state in [AppLifecycleState.inactive, AppLifecycleState.hidden, AppLifecycleState.paused]) {
    testWidgets('khóa máy hoặc chuyển nền (${state.name}) lúc đang nói: đóng micro, bỏ câu, quay lại không tự nghe', (t) async {
      await listen(t, c);
      n.runs[0].words('ăn sáng');
      voice.onLifecycle(state);
      await wait(t, 400);
      expect(n.open, isNull);
      voice.onLifecycle(AppLifecycleState.resumed);
      n.runs[0].words('ăn sáng 35 nghìn', last: true);
      await wait(t, 6000);
      expect((n.listens, voice.phase, voice.issue, voice.offer, c.lines.length), (1, VoicePhase.idle, VoiceIssue.interrupted, null, 0));
      nothingRecorded();
      await close(t);
    }, variant: _both);
  }
}
