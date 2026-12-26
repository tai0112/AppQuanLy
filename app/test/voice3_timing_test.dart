// LinTin Voice 3.0: tự dừng, xem trước, nghe liên tục, các cuộc đua sự kiện. Dịch vụ nhận diện GIẢ, giờ GIẢ: chứng minh luật trong mã,
// không phải bằng chứng về độ trễ hay độ chính xác trên điện thoại.
import 'dart:async';

import 'package:flutter/widgets.dart' show AppLifecycleState;
import 'package:flutter_test/flutter_test.dart';
import 'package:lht_money/data/quick_entry/quick_entry_controller.dart';
import 'package:lht_money/data/quick_entry/spoken_turn.dart';
import 'package:lht_money/data/quick_entry/voice_input.dart';

import 'support/fake_speech.dart';

class _Target implements VoiceTarget, VoicePreviewing {
  final got = <String>[], seen = <String>[];
  var alive_ = true, turns = 0;
  VoiceAddResult Function(String)? reply;
  @override
  bool get alive => alive_;
  @override
  String get owner => 'u1';
  @override
  String get draftId => 'd';
  @override
  int revision = 0;
  @override
  VoiceAddResult add(String text) {
    got.add(text);
    revision++;
    return reply?.call(text) ?? const VoiceAddResult.added(1, 's');
  }

  @override
  SpokenTurn? get turn => null;
  @override
  void beginTurn() => turns++;
  @override
  void hear(String text) => seen.add(text);
}

void main() {
  const ms = Duration(milliseconds: 1);
  late FakeSpeech mic;
  late VoiceInput v;
  late _Target target;
  Duration? silence = ms * 1500;
  var preview = true;

  setUp(() {
    silence = ms * 1500;
    preview = true;
    mic = FakeSpeech();
    target = _Target();
    v = VoiceInput(mic, setup: () => (silence: silence, preview: preview));
  });

  /// Một ca trong vùng giờ giả; luôn huỷ [v] để lộ mọi hẹn giờ còn sót.
  void timed(String name, Future<void> Function(WidgetTester t) run) => testWidgets(name, (t) async {
    await run(t);
    v.dispose();
  });

  /// [n] mẫu mức âm thanh, mỗi mẫu cách 100 ms.
  Future<void> level(WidgetTester t, double x, int n) async {
    for (var i = 0; i < n; i++) {
      mic.last.onLevel(x);
      await t.pump(ms * 100);
    }
  }

  Future<void> speak(WidgetTester t, String text) async {
    await level(t, 0.1, 5);
    await level(t, 0.8, 10);
    mic.last.onPartial(text);
  }

  group('A/B. chạm để nói: tự dừng', () {
    timed('đủ câu, im lặng khoảng 1,5 giây thì dừng đúng một lần; bản cuối vào một lần', (t) async {
      await v.start(target);
      await speak(t, 'ăn phở ba mươi lăm nghìn');
      await level(t, 0.1, 12);
      expect(mic.stops, 0, reason: 'mới im khoảng 1,2 giây');
      await level(t, 0.1, 8);
      expect((mic.stops, v.phase), (1, VoicePhase.finishing));
      await v.stop();
      expect(mic.stops, 1, reason: 'bấm Dừng sau khi đã tự dừng');
      final run = mic.last;
      run.onFinal('ăn phở ba mươi lăm nghìn');
      run.onFinal('ăn phở ba mươi lăm nghìn');
      await t.pump(const Duration(seconds: 5));
      expect(target.got, ['ăn phở ba mươi lăm nghìn']);
      expect((v.phase, mic.starts), (VoicePhase.idle, 1));
    });
    timed('đang ngập ngừng rồi nói tiếp: không bị cắt', (t) async {
      await v.start(target);
      await speak(t, 'ăn phở ba mươi lăm nghìn');
      await level(t, 0.1, 12);
      await level(t, 0.8, 8);
      mic.last.onPartial('ăn phở ba mươi lăm nghìn cà phê hai mươi nghìn');
      await level(t, 0.1, 12);
      expect(mic.stops, 0);
      await level(t, 0.1, 8);
      expect(mic.stops, 1);
    });
    timed('câu dang dở ("ăn phở ba mươi") được đợi thêm một nhịp', (t) async {
      await v.start(target);
      await speak(t, 'ăn phở ba mươi');
      await level(t, 0.1, 22);
      expect(mic.stops, 0);
      await level(t, 0.1, 14);
      expect(mic.stops, 1);
    });
    timed('chưa nghe được lời nào: im lặng bao lâu cũng không tự dừng', (t) async {
      await v.start(target);
      await level(t, 0.1, 40);
      await level(t, 0.8, 5);
      await level(t, 0.1, 40);
      expect((mic.stops, v.phase), (0, VoicePhase.listening));
    });
    timed('không có mức âm thanh, hoặc nền ồn đều: không tự cắt, nút Dừng vẫn dùng được', (t) async {
      await v.start(target);
      mic.last.onPartial('ăn phở ba mươi lăm nghìn');
      await t.pump(const Duration(seconds: 6));
      expect(mic.stops, 0);
      await level(t, 0.6, 40);
      expect(mic.stops, 0);
      await v.stop();
      expect(mic.stops, 1);
    });
    timed('tắt tự dừng trong cài đặt: chỉ dừng khi bấm', (t) async {
      silence = null;
      await v.start(target);
      await speak(t, 'ăn phở ba mươi lăm nghìn');
      await level(t, 0.1, 60);
      expect(mic.stops, 0);
    });
    timed('chọn chậm 2,5 giây thì đợi lâu hơn', (t) async {
      silence = ms * 2500;
      await v.start(target);
      await speak(t, 'ăn phở ba mươi lăm nghìn');
      await level(t, 0.1, 20);
      expect(mic.stops, 0);
      await level(t, 0.1, 10);
      expect(mic.stops, 1);
    });
  });

  group('C. giữ để nói', () {
    timed('im lặng khi còn giữ tay thì không dừng; thả tay mới dừng', (t) async {
      await v.start(target, hold: true);
      await speak(t, 'ăn phở ba mươi lăm nghìn');
      await level(t, 0.1, 60);
      expect(mic.stops, 0);
      await v.stop();
      expect(mic.stops, 1);
    });
    timed('thả tay khi micro còn đang mở: hủy, micro không mở trễ', (t) async {
      mic.gate = Completer<void>();
      unawaited(v.start(target, hold: true));
      await t.pump(ms * 50);
      await v.stop();
      mic.gate!.complete();
      await t.pump(ms * 50);
      expect((v.phase, mic.cancels, target.got.length), (VoicePhase.idle, 1, 0));
    });
  });

  group('kết quả cuối không tới', () {
    timed('còn bản tạm: hỏi "Dùng đoạn này", không tự thêm; bản cuối đến trễ bị bỏ', (t) async {
      await v.start(target);
      mic.last.onPartial('ăn phở ba mươi lăm nghìn');
      final run = mic.last;
      await v.stop();
      await t.pump(const Duration(seconds: 4));
      expect(v.offer!.why, VoiceOfferWhy.partialOnly);
      run.onFinal('ăn phở ba mươi lăm nghìn');
      expect(target.got, isEmpty);
      expect(v.undecided, isTrue);
      v.useOffer(text: 'ăn phở bốn mươi nghìn');
      expect(target.got, ['ăn phở bốn mươi nghìn']);
    });
    timed('chuyển nền, đổi phiên, huỷ: mọi hẹn giờ tắt, không nghe lại', (t) async {
      await v.start(target);
      await speak(t, 'ăn phở ba mươi lăm nghìn');
      v.onLifecycle(AppLifecycleState.paused);
      expect(v.issue, VoiceIssue.interrupted);
      v.onLifecycle(AppLifecycleState.resumed);
      await t.pump(const Duration(seconds: 90));
      expect((mic.starts, mic.stops, target.got.length, target.seen.length), (1, 0, 0, 0));
    });
  });

  group('xem trước', () {
    timed('nhiều bản tạm trong một nhịp chỉ phân tích bản mới nhất, mỗi nhịp khoảng 400 ms', (t) async {
      await v.start(target);
      for (final s in ['ăn', 'ăn phở', 'ăn phở ba mươi']) {
        mic.last.onPartial(s);
        expect(v.partial, s, reason: 'chữ hiện ngay');
        await t.pump(ms * 100);
      }
      expect(target.seen, isEmpty);
      await t.pump(ms * 150);
      expect(target.seen, ['ăn phở ba mươi']);
      expect(target.got, isEmpty);
    });
    timed('bản cuối tới trước nhịp xem trước: nhịp cũ không chạy nữa', (t) async {
      await v.start(target);
      mic.last.onPartial('ăn phở');
      mic.last.onFinal('ăn phở ba mươi nghìn');
      await t.pump(const Duration(seconds: 2));
      expect((target.seen.length, target.got.length), (0, 1));
    });
    timed('tắt xem trước', (t) async {
      preview = false;
      await v.start(target);
      mic.last.onPartial('ăn phở');
      await t.pump(const Duration(seconds: 2));
      expect(target.seen, isEmpty);
    });
  });

  group('nói liên tục', () {
    timed('xong câu thì nghe câu tiếp; Kết thúc thì dừng hẳn', (t) async {
      await v.start(target, loop: true);
      mic.last.onFinal('ăn phở ba mươi nghìn');
      await t.pump();
      expect((v.looping, v.phase, mic.starts), (true, VoicePhase.listening, 2));
      mic.last.onFinal('cà phê hai mươi nghìn');
      await t.pump();
      await v.stop();
      mic.last.onFinal('gửi xe năm nghìn');
      await t.pump(const Duration(seconds: 5));
      expect((target.got.length, v.looping, v.busy, mic.starts), (3, false, false, 3));
    });
    timed('không ai nói tiếp: kết thúc êm, không mở lại', (t) async {
      await v.start(target, loop: true);
      mic.last.onFinal('ăn phở ba mươi nghìn');
      await t.pump();
      mic.last.onError(VoiceIssue.noSpeech);
      await t.pump(const Duration(seconds: 90));
      expect((v.issue, v.added?.count, mic.starts), (null, 1, 2));
    });
    timed('lỗi mạng: dừng phiên, báo lỗi, không mở lại', (t) async {
      await v.start(target, loop: true);
      mic.last.onError(VoiceIssue.network);
      await t.pump(const Duration(seconds: 90));
      expect((v.issue, v.looping, mic.starts), (VoiceIssue.network, false, 1));
    });
    timed('tổng thời gian không quá 60 giây dù câu nối câu', (t) async {
      await v.start(target, loop: true);
      for (var i = 0; i < 5; i++) {
        await t.pump(const Duration(seconds: 11));
        mic.last.onFinal('ăn phở ba mươi nghìn');
        await t.pump();
      }
      expect(mic.stops, 0);
      await t.pump(const Duration(seconds: 6));
      expect((mic.stops, v.looping), (1, false));
      mic.last.onFinal('cà phê hai mươi nghìn');
      await t.pump(const Duration(seconds: 5));
      expect((v.busy, mic.starts), (false, 6));
    });
    timed('cần hỏi thì dừng phiên để người dùng trả lời', (t) async {
      target.reply = (_) => VoiceAddResult.ask('Bỏ khoản nào?', [VoiceChoice('A', () => const VoiceAddResult.done('Đã bỏ A', null))]);
      await v.start(target, loop: true);
      mic.last.onFinal('xóa khoản phở');
      await t.pump(const Duration(seconds: 5));
      expect((v.looping, v.busy, mic.starts, v.offer!.why), (false, false, 1, VoiceOfferWhy.ask));
      v.choose(v.offer!.choices.single);
      expect((v.offer, v.done!.message), (null, 'Đã bỏ A'));
    });
  });
}
