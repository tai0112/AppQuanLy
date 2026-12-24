// Nhập nhanh bằng giọng nói — sự kiện trễ của lượt nghe trước khi lượt sau đang mở hoặc đang nghe (VO-03).
// Nền tảng GIẢ đứng ngay dưới plugin speech_to_text thật, phát sự kiện theo thứ tự đọc được trong mã Swift / Kotlin 7.5.0.
// Không thay được phép thử trên máy thật: xem docs/quick-entry/HANDOVER.md.
import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:lht_money/data/quick_entry/speech_engine_device.dart';
import 'package:lht_money/data/quick_entry/voice_input.dart';
import 'package:speech_to_text/speech_to_text.dart';
import 'package:speech_to_text_platform_interface/speech_to_text_platform_interface.dart';

import 'support/fake_speech.dart';

const _ms = Duration(milliseconds: 1);
bool get _ios => defaultTargetPlatform == TargetPlatform.iOS;
final _both = TargetPlatformVariant({TargetPlatform.android, TargetPlatform.iOS});
final _onIos = TargetPlatformVariant.only(TargetPlatform.iOS);
final _onAndroid = TargetPlatformVariant.only(TargetPlatform.android);

void main() {
  late _Native n;
  late DeviceSpeechEngine engine;
  late RecordingEvents a, b;

  setUp(() {
    SpeechToTextPlatform.instance = n = _Native();
    engine = DeviceSpeechEngine(SpeechToText.withMethodChannel());
    a = RecordingEvents();
    b = RecordingEvents();
  });

  Future<VoiceIssue?> open(WidgetTester t, SpeechEvents e, {int ms = 3000}) async {
    VoiceIssue? issue;
    unawaited(engine.start(e).then<void>((_) {}, onError: (Object x) => issue = (x as VoiceFailure).issue));
    await t.pump(_ms);
    await t.pump(_ms * ms);
    await t.pump(_ms);
    return issue;
  }

  Future<void> close(WidgetTester t) async {
    unawaited(engine.cancel());
    for (var i = 0; i < 3; i++) {
      await t.pump(const Duration(seconds: 3));
    }
  }

  /// B vẫn nghe được trọn câu của mình.
  void hearsItself() {
    b.log.clear();
    n
      ..words('cà phê')
      ..words('cà phê hai mươi nghìn', last: true);
    expect(b.log, ['partial cà phê', 'final cà phê hai mươi nghìn']);
  }

  testWidgets('hủy A rồi mở B ngay: sự kiện cuối của A tới trước mốc 300 ms → B không thấy gì', (t) async {
    await open(t, a);
    n.words('câu của A');
    unawaited(engine.cancel());
    unawaited(engine.start(b));
    await t.pump(_ms * 100);
    n.lateAfterCancel();
    expect(n.listens, 1);
    await t.pump(_ms * 400);
    await t.pump(_ms);
    expect(n.listens, 2);
    expect(b.log, ['listening']);
    hearsItself();
    await close(t);
  }, variant: _both);

  testWidgets('iOS: hủy A mà máy báo xong muộn hơn 300 ms → B chờ đúng tín hiệu đó, không mở chồng lên A', (t) async {
    await open(t, a);
    unawaited(engine.cancel());
    unawaited(engine.start(b));
    await t.pump(_ms * 900);
    expect(n.listens, 1, reason: 'A chưa báo xong');
    n.lateAfterCancel();
    await t.pump(_ms * 5);
    await t.pump(_ms);
    expect(n.listens, 2, reason: 'mở ngay khi A xong, không chờ hết hạn');
    expect(b.log, ['listening']);
    expect(n.open, isTrue, reason: 'A kết thúc không được tắt micro của B');
    hearsItself();
    await close(t);
  }, variant: _onIos);

  testWidgets('B đang mở micro: final, error, notListening, done trễ của A đều không vào B; B nghe tiếp bình thường', (t) async {
    await open(t, a);
    n.words('câu của A');
    unawaited(engine.cancel());
    n.gate = Completer<void>();
    unawaited(engine.start(b));
    await t.pump(_ms * 400);
    await t.pump(_ms * 2500);
    expect(n.listens, 2, reason: 'B đã gọi mở micro, máy chưa trả lời');
    n
      ..words('câu của A', last: true)
      ..status('notListening')
      ..error('error_network')
      ..status('doneNoResult')
      ..status('done');
    expect(b.log, isEmpty);
    n.gate!.complete();
    await t.pump(_ms);
    await t.pump(_ms);
    expect(b.log, ['listening']);
    hearsItself();
    await close(t);
  }, variant: _both);

  testWidgets('B đang nghe: báo "đã hủy" trễ của A không tắt micro của B', (t) async {
    await open(t, a);
    unawaited(engine.cancel());
    await open(t, b);
    final cancels = n.cancels;
    n.error('error_request_cancelled');
    await t.pump(_ms * 50);
    expect((n.cancels, n.open), (cancels, true));
    expect(b.log, ['listening']);
    hearsItself();
    await close(t);
  }, variant: _both);

  testWidgets('dừng A, quá mốc 2 giây vẫn chưa có bản cuối: bản cuối trễ của A tới lúc B đang nghe → không vào B', (t) async {
    await open(t, a);
    n.words('câu của A');
    unawaited(engine.stop());
    await t.pump(_ms * 100);
    unawaited(engine.cancel());
    await open(t, b);
    expect(n.listens, 2);
    expect(b.log, ['listening']);
    n.words('câu của A ba mươi nghìn', last: true);
    expect(b.log, ['listening']);
    hearsItself();
    await close(t);
  }, variant: _both);

  testWidgets('máy tự ngừng thu rồi hết giờ chờ: bản cuối của A tới trước 2 giây → B mở ngay sau đó, không nhận câu của A', (t) async {
    await open(t, a);
    n.words('câu của A');
    n.stopNative(); // im lặng quá lâu: không qua nút Dừng
    unawaited(engine.cancel());
    unawaited(engine.start(b));
    await t.pump(_ms * 1200);
    expect(n.listens, 1, reason: 'A còn nợ bản cuối');
    n.words('câu của A ba mươi nghìn', last: true);
    await t.pump(_ms * 5);
    await t.pump(_ms);
    expect(n.listens, 2);
    expect(b.log, ['listening']);
    hearsItself();
    await close(t);
  }, variant: _both);

  testWidgets('hủy A khi micro của A mở rất chậm: đóng A xong mới mở B', (t) async {
    n.gate = Completer<void>();
    unawaited(engine.start(a));
    await t.pump(_ms);
    await t.pump(_ms);
    expect(n.listens, 1);
    unawaited(engine.cancel());
    unawaited(engine.start(b));
    await t.pump(_ms * 700);
    expect(n.listens, 1, reason: 'A còn đang mở');
    n.gate!.complete();
    n.gate = null;
    await t.pump(_ms);
    n.lateAfterCancel();
    await t.pump(_ms * 400);
    await t.pump(_ms);
    expect((n.listens, n.open), (2, true));
    expect(a.log, isEmpty);
    expect(b.log, ['listening']);
    hearsItself();
    await close(t);
    expect(n.open, isFalse);
  }, variant: _both);

  group('Không mất lỗi thật của B', () {
    testWidgets('đang nghe thì mất mạng, bị thu quyền', (t) async {
      for (final (code, want) in [('error_network', 'error network'), ('error_permission', 'error permission')]) {
        await open(t, a);
        unawaited(engine.cancel());
        n.lateAfterCancel();
        b.log.clear();
        await open(t, b);
        n.error(code);
        expect(b.log, ['listening', want]);
        await close(t);
      }
    }, variant: _both);

    testWidgets('iOS không mở được micro (error_listen_failed) sau khi vừa hủy A', (t) async {
      await open(t, a);
      unawaited(engine.cancel());
      n
        ..lateAfterCancel()
        ..failOpen = true;
      await open(t, b);
      expect(b.log, ['error busy']);
      await close(t);
    }, variant: _onIos);

    testWidgets('máy từ chối mở và chỉ gửi lỗi, không báo "đang nghe" → đúng lý do, không gộp thành micro bận', (t) async {
      n
        ..refuse = true
        ..refuseWith = 'error_network';
      expect(await open(t, b), VoiceIssue.network);
      n.refuseWith = null;
      expect(await open(t, b), VoiceIssue.busy);
      await close(t);
    }, variant: _both);
  });

  testWidgets('hủy là đóng micro, không nghe tiếp; sự kiện sau đó không tới ai', (t) async {
    await open(t, a);
    a.log.clear();
    unawaited(engine.cancel());
    expect(n.open, isFalse);
    n
      ..words('câu của A', last: true)
      ..lateAfterCancel();
    await t.pump(const Duration(seconds: 5));
    expect(a.log, isEmpty);
    expect(n.open, isFalse);
  }, variant: _both);

  // Giới hạn của plugin 7.5.0, ghi ra để không ai tưởng đã bảo đảm: sự kiện không kèm mã phiên. Lượt A im lặng quá hạn chờ rồi mới gửi
  // "ngừng nghe" thì không phân biệt được với B. Hậu quả chỉ là B kết thúc sớm: không nhận câu của A, không có lỗi giả.
  testWidgets('GIỚI HẠN: "ngừng nghe" trễ quá hạn của A bị hiểu là B ngừng nghe', (t) async {
    await open(t, a);
    unawaited(engine.cancel());
    await open(t, b);
    n.status('notListening');
    expect(b.log, ['listening', 'ended']);
    await close(t);
  }, variant: _onAndroid);
}

/// Phần máy của plugin: một micro, không có mã phiên trên sự kiện.
class _Native extends SpeechToTextPlatform {
  int listens = 0, cancels = 0;
  bool open = false, refuse = false, failOpen = false;
  String? refuseWith;
  Completer<void>? gate;

  void status(String s) => onStatus?.call(s);
  void error(String code) => onError?.call(jsonEncode({'errorMsg': code, 'permanent': true}));
  void words(String text, {bool last = false}) => onTextRecognition?.call(
    jsonEncode({
      'alternates': [
        {'recognizedWords': text, 'confidence': 0.9},
      ],
      'resultType': last ? 2 : 0,
    }),
  );

  /// Android notifyListening(false) / iOS stopCurrentListen(): chạy ngay trong lệnh dừng hoặc hủy.
  void stopNative() {
    if (!open) return;
    open = false;
    if (_ios) {
      status('done');
    } else {
      status('notListening');
      status('doneNoResult');
    }
    if (_ios) status('notListening'); // speechRecognitionTaskFinishedReadingAudio
  }

  /// iOS gửi thêm sau khi hủy: speechRecognitionTaskWasCancelled rồi didFinishSuccessfully(false), và gọi stopCurrentListen() lần nữa,
  /// tắt luôn micro nếu lượt sau đã mở. Android không gửi gì sau khi hủy.
  void lateAfterCancel() {
    if (!_ios) return;
    status('notListening');
    status('doneNoResult');
    error('error_request_cancelled');
    open = false;
    status('done');
  }

  @override
  Future<bool> hasPermission() async => true;
  @override
  Future<bool> initialize({debugLogging = false, List<SpeechConfigOption>? options}) async => true;
  @override
  Future<List<dynamic>> locales() async => ['vi_VN:Tiếng Việt'];
  @override
  Future<bool> listen({String? localeId, partialResults = true, onDevice = false, int listenMode = 0, sampleRate = 0, SpeechListenOptions? options}) async {
    listens++;
    await gate?.future;
    if (open) return false;
    if (failOpen) {
      status('notListening');
      status('done');
      error('error_listen_failed');
      status('doneNoResult');
      return false;
    }
    if (refuse) {
      if (refuseWith case final e?) error(e);
      return false;
    }
    open = true;
    status('listening');
    return true;
  }

  @override
  Future<void> stop() async => stopNative();
  @override
  Future<void> cancel() async {
    cancels++;
    if (!open) return;
    open = false;
    if (_ios) return status('done');
    status('notListening');
    status('doneNoResult');
  }
}
