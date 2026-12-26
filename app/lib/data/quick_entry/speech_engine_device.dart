// Dịch vụ nhận diện của điện thoại qua plugin speech_to_text (Android SpeechRecognizer, iOS SFSpeechRecognizer).
//
// Tách lượt cũ với lượt mới: bản plugin trong third_party gắn mã phiên ngay ở phần máy, và bỏ sự kiện của lượt khác trước khi chúng chạm tới
// plugin (session_method_channel.dart). Vì vậy mọi sự kiện tới được đây là của lượt vừa mở gần nhất; ở đây không đoán theo thời gian hay nội dung.
//
// Những chỗ khác của plugin 7.5.0 dễ gây lỗi, xử lý ở đây:
//  - cancelOnError và finalTimeout của plugin tự hủy, tự biến bản tạm thành bản cuối → tắt; [VoiceInput] tự quyết định.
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

  /// Xong khi máy báo "listening" (null) hoặc báo lỗi trước đó (lý do không mở được micro).
  final ready = Completer<VoiceIssue?>();
  bool listening = false;
}

class DeviceSpeechEngine implements SpeechEngine {
  DeviceSpeechEngine([SpeechToText? plugin]) : _plugin = plugin ?? SpeechToText();
  final SpeechToText _plugin;

  _Run? _run;

  /// Lượt trước đang nhả micro. Chỉ để máy kịp giải phóng tài nguyên, không dùng để phân biệt sự kiện.
  Future<void>? _releasing;

  /// Im lặng bao lâu thì máy tự dừng thu; một lượt nói tối đa. Hệ điều hành có thể dừng sớm hơn.
  static const pause = Duration(seconds: 5), longest = Duration(seconds: 60);
  static const _localesWithin = Duration(seconds: 2), _openWithin = Duration(seconds: 2);

  /// Nghỉ tối thiểu giữa hai lượt, và hạn chờ lệnh hủy trả lời (máy im thì không bắt người dùng chờ mãi).
  static const _rest = Duration(milliseconds: 300), _closeWithin = Duration(seconds: 2);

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
    if (_releasing case final r?) await r;
    if (!live()) return;

    run.opened = true;
    try {
      await _plugin.listen(
        onResult: (r) => _onResult(run, r),
        onSoundLevelChange: (v) => identical(_run, run) ? run.events.onLevel(levelOf(v)) : null,
        listenOptions: SpeechListenOptions(
          localeId: locale, // luôn chỉ định tiếng Việt: không để máy tự dùng tiếng khác
          listenMode: ListenMode.dictation,
          partialResults: true,
          cancelOnError: false,
          pauseFor: pause,
          listenFor: longest,
        ),
      );
    } on ListenFailedException catch (e) {
      throw VoiceFailure((e.message ?? '').contains('recognizer') ? VoiceIssue.noVietnamese : VoiceIssue.failed);
    }
    // Bị huỷ đúng lúc micro đang mở: lệnh hủy mang mã của lượt này đã xếp sau lệnh mở, phần máy tự đóng. Không hủy lần nữa ở đây.
    if (!live()) return;
    // Máy từ chối (app khác đang dùng micro) mà không báo gì → bận.
    final issue = await run.ready.future.timeout(_openWithin, onTimeout: () => VoiceIssue.busy);
    if (live() && issue != null) throw VoiceFailure(issue);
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
    if (_run?.opened ?? false) await _plugin.stop();
  }

  @override
  Future<void> cancel() async {
    final run = _run;
    _run = null; // trước khi gọi plugin: mọi sự kiện tới sau đều bị bỏ
    if (run == null || !run.opened) return;
    final closed = _plugin.cancel();
    _releasing = Future.wait<void>([Future<void>.delayed(_rest), closed.catchError((Object _) {}).timeout(_closeWithin, onTimeout: () {})]);
    await closed;
  }

  // ------------------------------------------------------------------ Sự kiện của plugin

  void _onResult(_Run run, SpeechRecognitionResult r) {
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
      run.listening = true;
      if (!run.ready.isCompleted) run.ready.complete();
      run.events.onListening();
    } else if (run.listening && (status == SpeechToText.notListeningStatus || status == SpeechToText.doneStatus)) {
      run.events.onEnded();
    }
  }

  void _onError(SpeechRecognitionError e) {
    final run = _run;
    if (run == null || !run.opened) return;
    final issue = issueOf(e.errorMsg) ?? VoiceIssue.failed; // app không hủy mà máy tự hủy lượt này: vẫn phải báo
    if (run.listening) return run.events.onError(issue);
    if (!run.ready.isCompleted) run.ready.complete(issue); // chưa mở được micro: [start] báo lý do
  }

  /// Mức âm thanh của plugin về thang 0…1. iOS: công suất dB (khoảng -60 khi yên, -20 khi nói gần; -∞ khi chưa có tiếng).
  /// Android: rmsdB của SpeechRecognizer, khoảng -2 đến 10.
  @visibleForTesting
  static double levelOf(double raw) {
    if (!raw.isFinite) return 0;
    return (defaultTargetPlatform == TargetPlatform.iOS ? (raw + 60) / 60 : (raw + 2) / 12).clamp(0.0, 1.0);
  }

  /// Mã lỗi của plugin (Android và iOS) → lý do hiện cho người dùng. null = lượt bị hủy, không có lý do riêng.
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
