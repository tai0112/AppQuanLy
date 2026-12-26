import 'dart:async';

import 'package:lht_money/data/quick_entry/voice_input.dart';

/// Dịch vụ nhận diện giả: test tự phát bản tạm, bản cuối, lỗi. Giữ mọi lượt để phát sự kiện trễ của lượt cũ.
class FakeSpeech implements SpeechEngine {
  final runs = <SpeechEvents>[];
  SpeechEvents get last => runs.last;
  int starts = 0, stops = 0, cancels = 0;

  /// Lỗi khi bắt đầu (từ chối quyền, thiếu dịch vụ…).
  VoiceIssue? fail;

  /// Giữ [start] lại như lúc hộp thoại xin quyền đang mở.
  Completer<void>? gate;

  /// Chạy trong lúc plugin đang hủy.
  void Function()? onCancel;

  @override
  bool supported = true;

  @override
  Future<void> start(SpeechEvents events) async {
    starts++;
    runs.add(events);
    if (gate case final g?) await g.future;
    if (fail case final i?) throw VoiceFailure(i);
    events.onListening();
  }

  @override
  Future<void> stop() async => stops++;
  @override
  Future<void> cancel() async {
    cancels++;
    onCancel?.call();
  }
}

/// Ghi lại sự kiện một lượt nghe nhận được.
class RecordingEvents implements SpeechEvents {
  final log = <String>[];
  @override
  void onListening() => log.add('listening');
  @override
  void onPartial(String text) => log.add('partial $text');
  @override
  void onFinal(String text) => log.add('final $text');
  @override
  void onLevel(double level) => levels.add(level);
  final levels = <double>[];
  @override
  void onEnded() => log.add('ended');
  @override
  void onError(VoiceIssue issue) => log.add('error ${issue.name}');
}
