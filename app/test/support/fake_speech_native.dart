import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:speech_to_text_platform_interface/method_channel_speech_to_text.dart';
import 'package:speech_to_text_platform_interface/speech_to_text_platform_interface.dart';

/// Phần máy GIẢ của plugin speech_to_text, đứng sau kênh native: toàn bộ mã Dart của plugin và của app là mã thật.
/// Bên gọi đưa mã phiên thì mọi sự kiện của lượt đó mang mã, như mã Kotlin / Swift trong third_party; không đưa thì gửi chuỗi trơn và
/// lệnh dừng, hủy tác động lên bất kỳ lượt nào đang mở, như plugin gốc 7.5.0 (để cùng một ca test chạy được trên mã trước khi sửa).
/// Cố ý "xấu tính": lượt đã hủy vẫn gửi được sự kiện trễ, để kiểm lớp lọc phía Dart đứng một mình.
class FakeSpeechNative {
  FakeSpeechNative() {
    SpeechToTextPlatform.instance = MethodChannelSpeechToText();
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(_channel, (c) => _handle(c));
  }
  static const _channel = MethodChannel('plugin.csdcorp.com/speech_to_text');
  static bool get ios => defaultTargetPlatform == TargetPlatform.iOS;

  /// Lệnh đã nhận: "listen 0", "stop 0", "cancel 1"; số là thứ tự lượt mà lệnh tác động tới, "-" = không lượt nào.
  final calls = <String>[];
  final runs = <NativeRun>[];
  int get listens => runs.length;
  NativeRun? get open => runs.where((r) => r.mic).firstOrNull;

  bool refuse = false;
  String? refuseWith;
  Completer<void>? gate;
  Future<void>? _queue; // tạo trong vùng thời gian giả của test, không phải trong setUp

  void dispose() => TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(_channel, null);

  Future<Object?> _handle(MethodCall c) {
    if (c.method == 'initialize' || c.method == 'has_permission') return Future.value(true);
    if (c.method == 'locales') return Future.value(['vi_VN:Tiếng Việt']);
    // Lệnh chạy lần lượt: hủy gửi sau mở thì chạy sau mở.
    final token = (c.arguments as Map?)?['session'] as String?;
    final run = c.method == 'listen' ? NativeRun(this, token) : null;
    if (run != null) runs.add(run);
    final done = (_queue ?? Future<void>.value()).then((_) => run != null ? _listen(run) : _end(c.method, token));
    _queue = done.then((_) {}, onError: (_) {});
    return done;
  }

  Future<bool> _listen(NativeRun run) async {
    calls.add('listen ${runs.indexOf(run)}');
    await gate?.future;
    if (refuse || open != null) {
      if (refuseWith case final e?) run.error(e);
      return false;
    }
    run
      ..mic = true
      ..status('listening');
    return true;
  }

  Future<bool> _end(String method, String? token) async {
    final run = token == null ? open : runs.where((r) => r.token == token).firstOrNull;
    calls.add('$method ${run == null ? '-' : runs.indexOf(run)}');
    if (run == null) return false;
    final was = run.mic;
    run.mic = false;
    if (was && (method == 'stop' || token == null)) run._stopped();
    return was;
  }

  void _send(NativeRun run, String method, Object data) => unawaited(
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.handlePlatformMessage(
      _channel.name,
      const StandardMethodCodec().encodeMethodCall(MethodCall(method, run.token == null ? data : {'session': run.token, 'data': data})),
      (_) {},
    ),
  );
}

/// Một lượt nghe ở phần máy.
class NativeRun {
  NativeRun(this._native, this.token);
  final FakeSpeechNative _native;
  final String? token;
  bool mic = false;

  void status(String s) => _native._send(this, 'notifyStatus', s);
  void level(double raw) => _native._send(this, 'soundLevelChange', raw);
  void error(String code) => _native._send(this, 'notifyError', jsonEncode({'errorMsg': code, 'permanent': true}));
  void words(String text, {bool last = false}) => _native._send(
    this,
    'textRecognition',
    jsonEncode({
      'alternates': [
        {'recognizedWords': text, 'confidence': 0.9},
      ],
      'resultType': last ? 2 : 0,
    }),
  );

  void _stopped() {
    if (FakeSpeechNative.ios) {
      status('done');
      status('notListening');
    } else {
      status('notListening');
      status('doneNoResult');
    }
  }

  /// Máy tự ngừng thu vì im lặng.
  void quiet() {
    mic = false;
    _stopped();
  }

  /// Mọi tín hiệu kết thúc có thể tới trễ. Plugin gốc trên iOS còn tắt luôn micro đang mở, là của lượt nào cũng vậy.
  void ends([String code = 'error_request_cancelled']) {
    status('notListening');
    status('doneNoResult');
    error(code);
    if (token == null && FakeSpeechNative.ios) _native.open?.mic = false;
    status('done');
  }
}
