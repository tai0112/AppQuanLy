// Dịch vụ nhận diện của điện thoại qua plugin speech_to_text (Android SpeechRecognizer, iOS SFSpeechRecognizer).
//
// Những chỗ plugin 7.5.0 dễ gây lỗi, xử lý ở đây:
//  - Sự kiện không kèm mã phiên: của lượt cũ có thể rơi vào lượt mới. Đóng / mở micro lần lượt: lượt mới chỉ mở khi lượt cũ đã có TÍN HIỆU
//    kết thúc ([_Run.gone]), và mọi thứ tới trước khi máy báo "listening" của lượt mới là của lượt cũ → chặn ngay dưới plugin ([_hook]),
//    vì plugin giữ trạng thái chung (nhận bản cuối trễ rồi thì bỏ hết kết quả của lượt mới).
//    Không bảo đảm được: lượt cũ im quá [_closeWithin] rồi mới gửi "ngừng nghe" hoặc lỗi khi lượt mới đang nghe.
//  - cancelOnError của plugin huỷ lượt đang nghe với cả lỗi của lượt cũ → tắt; [VoiceInput] tự huỷ khi lỗi là của mình.
//  - finalTimeout của plugin tự biến bản tạm thành bản cuối → tắt; [VoiceInput] tự chờ và để người dùng quyết định.
//  - listen() không báo khi máy từ chối mở micro → tự kiểm tra trạng thái "listening".
//  - locales() trên Android 13+ có thể không bao giờ trả lời, và chỉ liệt kê tiếng nhận diện trên máy → có thời hạn, không coi là danh sách đủ.
import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:speech_to_text/speech_recognition_error.dart';
import 'package:speech_to_text/speech_recognition_result.dart';
import 'package:speech_to_text/speech_to_text.dart';
import 'package:speech_to_text_platform_interface/speech_to_text_platform_interface.dart';

import 'voice_input.dart';

class _Run {
  _Run(this.events);
  final SpeechEvents events;

  /// Đã gọi listen của plugin.
  bool opened = false;

  /// Lệnh mở micro đã chạy xong (kể cả lần đóng lại nếu bị huỷ giữa chừng).
  final opening = Completer<void>();

  /// Máy đã báo "listening": từ đây sự kiện mới được tính cho lượt này.
  final listening = Completer<void>();

  /// Đã ngừng thu (bấm Dừng hoặc máy tự ngừng): máy không huỷ được nữa, còn nợ kết quả cuối hoặc lỗi.
  bool stopped = false;

  /// Tín hiệu kết thúc của máy: kết quả cuối, lỗi, hoặc (iOS) doneNoResult. Sau đó máy không còn gì để gửi cho lượt này.
  final gone = Completer<void>();

  /// Đã nghe được chữ nào của lượt này.
  bool heard = false;

  /// Lỗi tới trước khi micro mở: lý do nếu cuối cùng micro không mở được.
  VoiceIssue? early;
}

extension on Completer<void> {
  void done() {
    if (!isCompleted) complete();
  }
}

class DeviceSpeechEngine implements SpeechEngine {
  DeviceSpeechEngine([SpeechToText? plugin]) : _plugin = plugin ?? SpeechToText();
  final SpeechToText _plugin;

  _Run? _run;

  /// Lượt vừa bỏ, còn có thể gửi sự kiện trễ. Lượt mới chờ [_drained] rồi mới mở micro.
  _Run? _old;
  Future<void>? _drained;

  /// Im lặng bao lâu thì máy tự dừng thu; một lượt nói tối đa. Hệ điều hành có thể dừng sớm hơn.
  static const pause = Duration(seconds: 5), longest = Duration(seconds: 60);
  static const _localesWithin = Duration(seconds: 2), _openWithin = Duration(seconds: 2);

  /// Nghỉ tối thiểu giữa hai lượt, và hạn chờ tín hiệu kết thúc của lượt cũ (máy im luôn thì không bắt người dùng chờ mãi).
  static const _rest = Duration(milliseconds: 300), _closeWithin = Duration(seconds: 2);

  static bool get _ios => defaultTargetPlatform == TargetPlatform.iOS;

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
          cancelOnError: false,
          pauseFor: pause,
          listenFor: longest,
        ),
      );
      // Bị huỷ đúng lúc micro đang mở: đóng lại ngay. Lượt mới còn chờ [_Run.opening] nên chưa giữ micro.
      if (!live()) return await _plugin.cancel();
    } on ListenFailedException catch (e) {
      throw VoiceFailure((e.message ?? '').contains('recognizer') ? VoiceIssue.noVietnamese : VoiceIssue.failed);
    } finally {
      run.opening.done();
    }
    // Máy từ chối (lượt trước chưa nhả micro, app khác đang dùng) mà không báo lỗi.
    await run.listening.future.timeout(_openWithin, onTimeout: () => live() && !run.gone.isCompleted ? throw VoiceFailure(run.early ?? VoiceIssue.busy) : null);
  }

  Future<void> _permission() async {
    try {
      final ok = await _plugin.initialize(
        onError: _onError,
        onStatus: _onStatus,
        finalTimeout: Duration.zero,
        options: [SpeechToText.androidNoBluetooth], // không xin quyền Bluetooth
      );
      _hook();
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
    _old = run;
    _drained = _drain(run);
    await _plugin.cancel();
  }

  /// Xong khi [run] đã đóng hẳn. Android huỷ lượt đang thu thì không gửi gì nữa; iOS báo xong sau khi huỷ; đã ngừng thu thì cả hai còn nợ
  /// kết quả cuối hoặc lỗi. Quá hạn mà máy vẫn im: giữ [_old] để nhận ra bản cuối trễ.
  Future<void> _drain(_Run run) async {
    final rest = Future<void>.delayed(_rest);
    await run.opening.future.timeout(_closeWithin, onTimeout: () {});
    if (run.stopped || _ios) await run.gone.future.timeout(_closeWithin, onTimeout: () {});
    if ((run.gone.isCompleted || !run.stopped) && identical(_old, run)) _old = null;
    await rest;
  }

  // ------------------------------------------------------------------ Cổng dưới plugin: tách sự kiện của lượt cũ

  void Function(String)? _toStatus, _toError, _toResult;

  /// Đứng giữa phần máy và plugin. initialize gắn lại hàm nhận của plugin mỗi khi lần trước chưa thành công → gắn lại theo.
  void _hook() {
    final p = SpeechToTextPlatform.instance;
    if (p.onStatus == _rawStatus) return;
    _toStatus = p.onStatus;
    _toError = p.onError;
    _toResult = p.onTextRecognition;
    p
      ..onStatus = _rawStatus
      ..onError = _rawError
      ..onTextRecognition = _rawResult;
  }

  /// Lượt đang nhận sự kiện: micro đã báo mở.
  _Run? get _hearing => _run != null && _run!.listening.isCompleted ? _run : null;

  void _rawStatus(String s) {
    if (s == SpeechToText.listeningStatus) return _toStatus?.call(s);
    // iOS chỉ gửi doneNoResult khi tác vụ kết thúc không thành công hoặc không mở được micro. Android gửi ngay khi ngừng thu, chưa phải kết thúc.
    if (_ios && s == 'doneNoResult') (_hearing ?? _old)?.gone.done();
    if (_hearing != null) _toStatus?.call(s);
  }

  void _rawError(String json) {
    final code = '${(jsonDecode(json) as Map)['errorMsg']}';
    // Chính app huỷ: chỉ lượt đã bỏ mới bị huỷ, không bao giờ là lượt đang nghe.
    if (issueOf(code) == null) return _old?.gone.done();
    final run = _run;
    // error_listen_failed: chính lệnh mở vừa gọi thất bại, nên là của lượt đang mở.
    if (_hearing != null || (run != null && run.opened && code == 'error_listen_failed')) return _toError?.call(json);
    if (_old case final o?) return o.gone.done();
    if (run != null && run.opened) run.early = issueOf(code);
  }

  void _rawResult(String json) {
    final last = (jsonDecode(json) as Map)['resultType'] == ResultType.finalResult.value;
    final run = _hearing;
    if (run == null) {
      if (last) _old?.gone.done();
      return;
    }
    if (last && !run.heard && _old != null) {
      // Lượt cũ còn nợ bản cuối, lượt này chưa nghe được chữ nào: là câu của lượt cũ.
      _old!.gone.done();
      _old = null;
      return;
    }
    run.heard = true;
    _toResult?.call(json);
  }

  // ------------------------------------------------------------------ Sự kiện của plugin

  void _onResult(_Run run, SpeechRecognitionResult r) {
    if (r.finalResult) run.gone.done();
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
      run.listening.done();
      run.events.onListening();
    } else if (status == SpeechToText.notListeningStatus || status == SpeechToText.doneStatus) {
      run
        ..stopped = true
        ..events.onEnded();
    }
  }

  void _onError(SpeechRecognitionError e) {
    final run = _run;
    if (run == null || !run.opened) return;
    run.gone.done();
    run.events.onError(issueOf(e.errorMsg) ?? VoiceIssue.failed);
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
