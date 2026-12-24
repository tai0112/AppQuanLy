// Dịch vụ nhận diện của điện thoại qua plugin speech_to_text (Android SpeechRecognizer, iOS SFSpeechRecognizer).
//
// Những chỗ plugin 7.5.0 dễ gây lỗi, xử lý ở đây:
//  - Kết quả không kèm mã phiên: sự kiện của lượt cũ có thể rơi vào lượt mới → mỗi lượt một [_Run], và chờ lượt cũ lắng hẳn rồi mới nghe lại.
//  - finalTimeout của plugin tự biến bản tạm thành bản cuối → tắt; [VoiceInput] tự chờ và để người dùng quyết định.
//  - listen() không báo khi máy từ chối mở micro → tự kiểm tra trạng thái "listening".
//  - locales() trên Android 13+ có thể không bao giờ trả lời, và chỉ liệt kê tiếng nhận diện trên máy → có thời hạn, không coi là danh sách đủ.
import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:speech_to_text/speech_recognition_error.dart';
import 'package:speech_to_text/speech_recognition_result.dart';
import 'package:speech_to_text/speech_to_text.dart';

import 'voice_input.dart';

class _Run {
  _Run(this.events);
  final SpeechEvents events;

  /// Đã gọi listen của plugin.
  bool opened = false;

  /// Đã thấy kết quả cuối hoặc lỗi: máy không còn gì để gửi thêm cho lượt này.
  bool settled = false;
  bool stopped = false;
  final listening = Completer<void>();
}

class DeviceSpeechEngine implements SpeechEngine {
  DeviceSpeechEngine([SpeechToText? plugin]) : _plugin = plugin ?? SpeechToText();
  final SpeechToText _plugin;

  _Run? _run;

  /// Xong khi máy không còn gửi kết quả của lượt cũ; lượt mới chờ mốc này rồi mới mở micro.
  Future<void>? _drained;

  /// Im lặng bao lâu thì máy tự dừng thu; một lượt nói tối đa. Hệ điều hành có thể dừng sớm hơn.
  static const pause = Duration(seconds: 5), longest = Duration(seconds: 60);
  static const _localesWithin = Duration(seconds: 2), _openWithin = Duration(seconds: 2);
  static const _afterCancel = Duration(milliseconds: 300), _afterStop = Duration(seconds: 2);

  @override
  bool get supported => !kIsWeb && (defaultTargetPlatform == TargetPlatform.android || defaultTargetPlatform == TargetPlatform.iOS);

  @override
  Future<void> start(SpeechEvents events) async {
    final run = _Run(events);
    _run = run;
    bool live() => identical(_run, run);

    await _permission();
    if (!live()) return;
    final locale = await _vietnamese();
    if (!live()) return;
    if (_drained case final d?) await d;
    if (!live()) return;

    run.opened = true;
    try {
      await _plugin.listen(
        onResult: (r) => _onResult(run, r),
        listenOptions: SpeechListenOptions(
          localeId: locale, // luôn chỉ định tiếng Việt: không để máy tự dùng tiếng khác
          listenMode: ListenMode.dictation,
          partialResults: true,
          cancelOnError: true,
          pauseFor: pause,
          listenFor: longest,
        ),
      );
    } on ListenFailedException catch (e) {
      throw VoiceFailure((e.message ?? '').contains('recognizer') ? VoiceIssue.noVietnamese : VoiceIssue.failed);
    }
    if (!live()) {
      // Bị huỷ đúng lúc micro đang mở: đóng lại ngay (trừ khi lượt mới đã giữ micro).
      if (!(_run?.opened ?? false)) await _plugin.cancel();
      return;
    }
    // Máy từ chối (lượt trước chưa nhả micro, app khác đang dùng) mà không báo lỗi.
    await run.listening.future.timeout(_openWithin, onTimeout: () => live() && !run.settled ? throw const VoiceFailure(VoiceIssue.busy) : null);
  }

  Future<void> _permission() async {
    try {
      final ok = await _plugin.initialize(
        onError: _onError,
        onStatus: _onStatus,
        finalTimeout: Duration.zero,
        options: [SpeechToText.androidNoBluetooth], // không xin quyền Bluetooth
      );
      // iOS: initialize có thể thành công khi micro bị từ chối; hoặc thất bại dù đã đủ quyền (máy không nhận diện được).
      final granted = await _plugin.hasPermission;
      if (!granted) throw const VoiceFailure(VoiceIssue.permission);
      if (!ok) throw const VoiceFailure(VoiceIssue.noService);
    } on PlatformException catch (e) {
      throw VoiceFailure(switch (e.code) {
        'recognizerNotAvailable' => VoiceIssue.noService,
        'multipleRequests' => VoiceIssue.busy,
        _ => VoiceIssue.failed,
      });
    } on MissingPluginException {
      throw const VoiceFailure(VoiceIssue.noService);
    }
  }

  /// Mã tiếng Việt trong danh sách của máy (vi_VN / vi-VN / vi). iOS: danh sách đầy đủ, không có là không hỗ trợ.
  /// Android: danh sách không đầy đủ → vẫn yêu cầu vi_VN, máy tự báo lỗi ngôn ngữ nếu thiếu.
  Future<String> _vietnamese() async {
    List<LocaleName> all;
    try {
      all = await _plugin.locales().timeout(_localesWithin, onTimeout: () => const []);
    } catch (_) {
      all = const [];
    }
    final vi = [
      for (final l in all)
        if (RegExp(r'^vi([_-]|$)', caseSensitive: false).hasMatch(l.localeId)) l.localeId,
    ];
    if (vi.isNotEmpty) return vi.firstWhere((l) => l.toUpperCase().endsWith('VN'), orElse: () => vi.first);
    if (all.isNotEmpty && defaultTargetPlatform == TargetPlatform.iOS) throw const VoiceFailure(VoiceIssue.noVietnamese);
    return 'vi_VN';
  }

  @override
  Future<void> stop() async {
    final run = _run;
    if (run == null) return;
    run.stopped = true;
    await _plugin.stop();
  }

  @override
  Future<void> cancel() async {
    final run = _run;
    _run = null; // trước khi gọi plugin: mọi sự kiện tới sau đều bị bỏ
    if (run == null || !run.opened) return;
    // Đã bấm Dừng mà chưa thấy kết quả cuối: máy không huỷ được nữa, bản cuối có thể tới trễ.
    _drained = Future<void>.delayed(run.stopped && !run.settled ? _afterStop : _afterCancel);
    await _plugin.cancel();
  }

  // ------------------------------------------------------------------ Sự kiện của plugin

  void _onResult(_Run run, SpeechRecognitionResult r) {
    if (r.finalResult) run.settled = true;
    if (!identical(_run, run)) return;
    if (!r.finalResult) return run.events.onPartial(r.recognizedWords);
    run.events.onFinal(r.recognizedWords);
    // Android tự kết thúc: plugin còn giữ trạng thái "đang nghe" vài giây sau bản cuối và sẽ từ chối lượt "Nói thêm" → nhả ngay.
    unawaited(cancel().catchError((Object _) {}));
  }

  void _onStatus(String status) {
    final run = _run;
    if (run == null || !run.opened) return;
    if (status == SpeechToText.listeningStatus) {
      if (!run.listening.isCompleted) run.listening.complete();
      run.events.onListening();
    } else if ((status == SpeechToText.notListeningStatus || status == SpeechToText.doneStatus) && run.listening.isCompleted) {
      run.events.onEnded();
    }
  }

  void _onError(SpeechRecognitionError e) {
    final run = _run;
    if (run == null || !run.opened) return;
    run.settled = true;
    final issue = issueOf(e.errorMsg);
    if (issue != null) run.events.onError(issue);
  }

  /// Mã lỗi của plugin (Android và iOS) → lý do hiện cho người dùng. null = không phải lỗi (chính app huỷ).
  @visibleForTesting
  static VoiceIssue? issueOf(String code) => switch (code) {
    'error_request_cancelled' => null,
    'error_permission' || 'error_speech_recognizer_request_not_authorized' => VoiceIssue.permission,
    'error_language_not_supported' || 'error_language_unavailable' || 'error_assets_not_installed' => VoiceIssue.noVietnamese,
    'error_no_match' || 'error_speech_timeout' || 'error_retry' => VoiceIssue.noSpeech,
    'error_network' || 'error_network_timeout' || 'error_server' || 'error_server_disconnected' => VoiceIssue.network,
    // NSURLError trên iOS: hết giờ, mất kết nối, không có mạng…
    'error_unknown (-1001)' || 'error_unknown (-1004)' || 'error_unknown (-1005)' || 'error_unknown (-1009)' => VoiceIssue.network,
    'error_busy' || 'error_audio_error' || 'error_too_many_requests' || 'error_listen_failed' || 'error_speech_recognizer_already_active' => VoiceIssue.busy,
    'error_speech_recognizer_disabled' => VoiceIssue.noService,
    _ => VoiceIssue.failed,
  };
}
