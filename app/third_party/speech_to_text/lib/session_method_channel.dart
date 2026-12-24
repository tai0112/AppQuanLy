// LinTin: không có trong bản gốc, xem LINTIN_PATCH.txt.
import 'package:flutter/services.dart';
import 'package:speech_to_text_platform_interface/method_channel_speech_to_text.dart';
import 'package:speech_to_text_platform_interface/speech_to_text_platform_interface.dart';

/// Kênh Android / iOS có mã phiên. Mỗi lần [listen] sinh một mã, gửi xuống phần máy; phần máy gắn mã đó vào listener (Android) hoặc delegate
/// (iOS) của riêng lượt ấy và gửi kèm mọi sự kiện dưới dạng `{session, data}`.
///
/// Sự kiện mang mã khác mã đang hiệu lực, hoặc không mang mã, bị bỏ ở đây, trước khi chạm tới trạng thái chung của [SpeechToText].
/// [cancel] vô hiệu mã trước khi gọi phần máy; [stop] giữ mã để còn nhận kết quả cuối của chính lượt đó.
class SessionMethodChannel extends MethodChannelSpeechToText {
  /// Dùng kênh này thay kênh mặc định. Nền tảng có phần cài đặt riêng (web, Windows) hoặc bản giả trong test thì giữ nguyên.
  static void install() {
    final now = SpeechToTextPlatform.instance;
    if (now is MethodChannelSpeechToText && now is! SessionMethodChannel) {
      SpeechToTextPlatform.instance = SessionMethodChannel();
    }
  }

  static const _channel = MethodChannel('plugin.csdcorp.com/speech_to_text');

  /// Khởi động lại phần Dart (hot restart) thì phần máy còn lượt cũ: thêm mốc giờ để mã không trùng.
  final String _origin = DateTime.now().microsecondsSinceEpoch.toRadixString(36);
  int _count = 0;
  String? _session;

  @override
  Future<bool> initialize({debugLogging = false, List<SpeechConfigOption>? options}) {
    final ready = super.initialize(debugLogging: debugLogging, options: options);
    _channel.setMethodCallHandler(_onCall); // bản cha vừa gắn hàm nhận không biết mã phiên
    return ready;
  }

  @override
  Future<bool> listen({
    String? localeId,
    @deprecated partialResults = true,
    @deprecated onDevice = false,
    @deprecated int listenMode = 0,
    @deprecated sampleRate = 0,
    SpeechListenOptions? options,
  }) async {
    final session = _session = '$_origin-${++_count}';
    return await _channel.invokeMethod<bool>('listen', <String, dynamic>{
          'session': session,
          'partialResults': options?.partialResults ?? partialResults,
          'onDevice': options?.onDevice ?? onDevice,
          'listenMode': options?.listenMode.index ?? listenMode,
          'sampleRate': options?.sampleRate ?? sampleRate,
          'enableHaptics': options?.enableHapticFeedback ?? false,
          'autoPunctuation': options?.autoPunctuation ?? false,
          'pauseFor': options?.pauseFor?.inMilliseconds,
          'listenFor': options?.listenFor?.inMilliseconds,
          'localeId': ?(localeId ?? options?.localeId),
          if (options?.contextualPhrases case final phrases? when phrases.isNotEmpty) 'contextualPhrases': phrases,
        }) ??
        false;
  }

  @override
  Future<void> stop() async {
    if (_session case final s?) await _channel.invokeMethod('stop', {'session': s});
  }

  @override
  Future<void> cancel() async {
    final s = _session;
    _session = null;
    if (s != null) await _channel.invokeMethod('cancel', {'session': s});
  }

  Future<void> _onCall(MethodCall call) async {
    final a = call.arguments;
    if (a is Map) {
      if (_session != null && a['session'] == _session) _deliver(call.method, a['data']);
    } else if (call.method == MethodChannelSpeechToText.notifyStatusMethod && (a == 'available' || a == 'unavailable')) {
      _deliver(call.method, a); // dịch vụ có hay mất, không thuộc lượt nào
    }
  }

  void _deliver(String method, Object? data) {
    switch (method) {
      case MethodChannelSpeechToText.textRecognitionMethod:
        if (data is String) onTextRecognition?.call(data);
      case MethodChannelSpeechToText.notifyErrorMethod:
        if (data is String) onError?.call(data);
      case MethodChannelSpeechToText.notifyStatusMethod:
        if (data is String) onStatus?.call(data);
      case MethodChannelSpeechToText.soundLevelChangeMethod:
        if (data is double) onSoundLevel?.call(data);
    }
  }
}
