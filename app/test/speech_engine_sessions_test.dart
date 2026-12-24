// Nhập nhanh bằng giọng nói: hai lượt nghe liên tiếp không được lẫn vào nhau (VO-03, VO-05).
// Phần máy GIẢ đứng sau kênh native, dưới plugin thật; xem support/fake_speech_native.dart. Mã Swift thật được chạy riêng bằng
// tool/speech_native_check, mã Kotlin bằng test JVM của plugin. Không thay được phép thử trên máy thật: xem docs/quick-entry/HANDOVER.md.
import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:lht_money/data/quick_entry/speech_engine_device.dart';
import 'package:lht_money/data/quick_entry/voice_input.dart';
import 'package:speech_to_text/speech_to_text.dart';

import 'support/fake_speech.dart';
import 'support/fake_speech_native.dart';

const _ms = Duration(milliseconds: 1);
final _both = TargetPlatformVariant({TargetPlatform.android, TargetPlatform.iOS});

void main() {
  late FakeSpeechNative n;
  late DeviceSpeechEngine engine;
  late RecordingEvents a, b;

  setUp(() {
    TestWidgetsFlutterBinding.ensureInitialized();
    n = FakeSpeechNative();
    engine = DeviceSpeechEngine(SpeechToText.withMethodChannel());
    a = RecordingEvents();
    b = RecordingEvents();
  });
  tearDown(() => n.dispose());

  Future<void> wait(WidgetTester t, int ms) async {
    await t.pump(_ms);
    await t.pump(_ms * ms);
    await t.pump(_ms);
  }

  Future<VoiceIssue?> open(WidgetTester t, SpeechEvents e, {int ms = 3000}) async {
    VoiceIssue? issue;
    unawaited(engine.start(e).then<void>((_) {}, onError: (Object x) => issue = (x as VoiceFailure).issue));
    await wait(t, ms);
    return issue;
  }

  Future<void> close(WidgetTester t) async {
    unawaited(engine.cancel());
    for (var i = 0; i < 3; i++) {
      await t.pump(const Duration(seconds: 3));
    }
    expect(n.open, isNull, reason: 'micro đã đóng');
  }

  /// B vẫn nghe được trọn câu của mình, và micro của B còn mở.
  void hearsItself() {
    expect(n.open, n.runs.last, reason: 'micro của B không bị đóng nhầm');
    b.log.clear();
    n.runs.last
      ..words('cà phê')
      ..words('cà phê hai mươi nghìn', last: true);
    expect(b.log, ['partial cà phê', 'final cà phê hai mươi nghìn']);
  }

  testWidgets('A dừng và không bao giờ trả bản cuối; B chỉ trả đúng một bản cuối → B nhận được (VO-05)', (t) async {
    await open(t, a);
    unawaited(engine.stop());
    await t.pump(const Duration(seconds: 3));
    unawaited(engine.cancel());
    await open(t, b);
    n.runs[1].words('ăn sáng 35 nghìn', last: true);
    expect(b.log, ['listening', 'final ăn sáng 35 nghìn']);
    await close(t);
  }, variant: _both);

  testWidgets('B đã có bản tạm rồi A mới trả bản cuối, sau đó B trả bản cuối → chỉ nội dung của B', (t) async {
    await open(t, a);
    n.runs[0].words('câu của A');
    unawaited(engine.stop());
    await wait(t, 100);
    unawaited(engine.cancel());
    await open(t, b);
    n.runs[1].words('cà phê');
    n.runs[0].words('câu của A ba mươi nghìn', last: true);
    n.runs[1].words('cà phê hai mươi nghìn', last: true);
    expect(b.log, ['listening', 'partial cà phê', 'final cà phê hai mươi nghìn']);
    await close(t);
  }, variant: _both);

  for (final ms in [300, 2000, 5000]) {
    testWidgets('A báo lỗi và báo xong trễ $ms ms, lúc B đang nghe → B nghe tiếp, lỗi thật của B vẫn hiện', (t) async {
      await open(t, a);
      unawaited(engine.cancel());
      await open(t, b, ms: 400);
      expect(b.log, ['listening']);
      if (ms > 400) await t.pump(_ms * (ms - 400));
      // Plugin tự dừng thu sau 5 giây im lặng; giữ B còn nói.
      n.runs[1].words('cà');
      b.log.clear();
      n.runs[0]
        ..ends()
        ..ends('error_no_match')
        ..ends('error_network');
      await wait(t, 50);
      expect(b.log, isEmpty);
      expect(n.open, n.runs[1]);
      n.runs[1].error('error_network');
      expect(b.log, ['error network']);
      await close(t);
    }, variant: _both);
  }

  testWidgets('hủy A đúng lúc micro của A đang mở, bắt đầu B ngay → không có lệnh nào đóng nhầm micro của B', (t) async {
    n.gate = Completer<void>();
    unawaited(engine.start(a));
    await wait(t, 1);
    unawaited(engine.cancel());
    unawaited(engine.start(b));
    await wait(t, 700);
    expect(n.listens, 1, reason: 'lệnh hủy A chưa trả lời: chưa mở B');
    n.gate!.complete();
    n.gate = null;
    await wait(t, 500);
    expect(n.calls, ['listen 0', 'cancel 0', 'listen 1']);
    expect(a.log, isEmpty);
    expect(b.log, ['listening']);
    n.runs[0].ends();
    await wait(t, 50);
    hearsItself();
    await close(t);
  }, variant: _both);

  testWidgets('phần máy treo khi mở A: hủy rồi vẫn bắt đầu được B sau hạn chờ, lệnh của A không đụng B', (t) async {
    n.gate = Completer<void>();
    unawaited(engine.start(a));
    await wait(t, 1);
    unawaited(engine.cancel());
    unawaited(engine.start(b).catchError((Object _) {}));
    await wait(t, 2500);
    n.gate!.complete();
    n.gate = null;
    await wait(t, 100);
    expect(a.log, isEmpty);
    expect(n.open, n.runs[1]);
    await close(t);
  }, variant: _both);

  testWidgets('hủy A rồi mở B ngay: mọi sự kiện cuối của A tới lúc B chuẩn bị, đang mở hoặc đang nghe → B không thấy gì', (t) async {
    await open(t, a);
    n.runs[0].words('câu của A');
    a.log.clear();
    void late() => n.runs[0]
      ..words('câu của A', last: true)
      ..ends('error_network');
    unawaited(engine.cancel());
    n.gate = Completer<void>();
    unawaited(engine.start(b));
    await wait(t, 100);
    late();
    await wait(t, 2500);
    expect(n.listens, 2, reason: 'B đã gọi mở micro, máy chưa trả lời');
    late();
    expect(b.log, isEmpty);
    n.gate!.complete();
    await wait(t, 1);
    expect(b.log, ['listening']);
    late();
    await wait(t, 1);
    expect(b.log, ['listening']);
    expect(a.log, isEmpty);
    hearsItself();
    await close(t);
  }, variant: _both);

  testWidgets('bản cuối của chính lượt đã Dừng vẫn được nhận; tới hai lần hoặc bấm Dừng hai lần → một kết quả', (t) async {
    await open(t, b);
    n.runs[0].words('cà phê');
    unawaited(engine.stop());
    unawaited(engine.stop());
    await wait(t, 1500);
    n.runs[0]
      ..words('cà phê hai mươi nghìn', last: true)
      ..words('cà phê hai mươi nghìn', last: true);
    await wait(t, 10);
    expect(b.log.where((e) => e.startsWith('final')), ['final cà phê hai mươi nghìn']);
    await close(t);
  }, variant: _both);

  testWidgets('máy tự ngừng thu rồi hết giờ chờ, mở B, bản cuối của A tới sau → không vào B', (t) async {
    await open(t, a);
    n.runs[0]
      ..words('câu của A')
      ..quiet();
    unawaited(engine.cancel());
    await open(t, b);
    n.runs[0].words('câu của A ba mươi nghìn', last: true);
    expect(b.log, ['listening']);
    hearsItself();
    await close(t);
  }, variant: _both);

  testWidgets('"ngừng nghe" trễ của A không làm B ngừng nghe (trước đây ghi là GIỚI HẠN)', (t) async {
    await open(t, a);
    unawaited(engine.cancel());
    await open(t, b);
    n.runs[0].status('notListening');
    expect(b.log, ['listening']);
    hearsItself();
    await close(t);
  }, variant: _both);

  testWidgets('hẹn giờ im lặng của A không dừng B', (t) async {
    await open(t, a, ms: 100);
    unawaited(engine.cancel());
    await open(t, b, ms: 400);
    await t.pump(_ms * 4300); // quá 5 giây kể từ lúc A mở, chưa tới 5 giây của B
    expect(n.calls, ['listen 0', 'cancel 0', 'listen 1']);
    hearsItself();
    await close(t);
  }, variant: _both);

  group('Không mất lỗi thật của B', () {
    testWidgets('đang nghe thì mất mạng, bị thu quyền', (t) async {
      for (final (code, want) in [('error_network', 'error network'), ('error_permission', 'error permission')]) {
        await open(t, a);
        unawaited(engine.cancel());
        n.runs.last.ends();
        b.log.clear();
        await open(t, b);
        n.runs.last.error(code);
        expect(b.log, ['listening', want]);
        await close(t);
      }
    }, variant: _both);

    testWidgets('máy từ chối mở và chỉ gửi lỗi, không báo "đang nghe" → đúng lý do, không gộp thành micro bận', (t) async {
      n.refuse = true;
      for (final (code, want) in [
        ('error_network', VoiceIssue.network),
        ('error_listen_failed', VoiceIssue.busy),
        ('error_permission', VoiceIssue.permission),
        (null, VoiceIssue.busy),
      ]) {
        n.refuseWith = code;
        expect(await open(t, b), want, reason: '$code');
        await close(t);
      }
    }, variant: _both);
  });

  testWidgets('hủy là đóng micro, không nghe tiếp; sự kiện sau đó không tới ai', (t) async {
    await open(t, a);
    a.log.clear();
    unawaited(engine.cancel());
    await wait(t, 1);
    expect(n.open, isNull);
    n.runs[0]
      ..words('câu của A', last: true)
      ..ends();
    await t.pump(const Duration(seconds: 5));
    expect(a.log, isEmpty);
    expect(n.listens, 1);
  }, variant: _both);
}
