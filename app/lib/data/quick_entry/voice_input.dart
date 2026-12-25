// Vòng đời một lượt nói của Nhập nhanh. Dart + Foundation, không biết plugin nào: phần nhận diện nằm sau [SpeechEngine] (thay bằng bản
// giả trong test). Cả app dùng MỘT [VoiceInput], mỗi thời điểm một lượt nghe.
//
// Không ghi nhật ký, không lưu tệp âm thanh; bản chữ tạm chỉ nằm trong bộ nhớ tới khi lượt nói kết thúc.
import 'dart:async';

import 'package:flutter/widgets.dart';

import 'quick_entry_controller.dart';

/// Vì sao không nghe / không ra chữ được. Nhập gõ luôn dùng được trong mọi trường hợp.
enum VoiceIssue {
  permission('Chưa có quyền dùng micro', 'Bật quyền Micro (và Nhận dạng lời nói trên iPhone) cho LinTin trong Cài đặt của máy, hoặc gõ câu như bình thường.'),
  noService('Máy chưa có dịch vụ nhận diện giọng nói', 'Bật Google / Trợ lý giọng nói của máy (iPhone: Siri & Đọc chính tả) rồi thử lại, hoặc gõ câu.'),
  noVietnamese(
    'Máy chưa hỗ trợ nhận diện tiếng Việt',
    'Thêm tiếng Việt trong cài đặt nhập liệu bằng giọng nói của máy, hoặc gõ câu. LinTin không tự chuyển sang tiếng khác.',
  ),
  noSpeech('Không nghe rõ', 'Nói gần micro hơn hoặc ở nơi yên tĩnh hơn, rồi thử lại.'),
  network('Dịch vụ nhận diện không kết nối được mạng', 'Kiểm tra mạng rồi thử lại, hoặc gõ câu. Bản nháp vẫn còn nguyên.'),
  busy('Micro đang bận', 'Ứng dụng khác hoặc cuộc gọi đang dùng micro. Đợi một chút rồi thử lại.'),
  interrupted('Đã dừng nghe', 'App bị che hoặc chuyển nền nên lượt nói đã bỏ. Bấm micro để nói lại.'),
  failed('Không nhận diện được', 'Thử lại, hoặc gõ câu như bình thường.');

  const VoiceIssue(this.title, this.hint);
  final String title, hint;
}

/// Lỗi khi bắt đầu nghe.
class VoiceFailure implements Exception {
  const VoiceFailure(this.issue);
  final VoiceIssue issue;
}

/// Nơi nhận sự kiện của đúng MỘT lần [SpeechEngine.start].
abstract interface class SpeechEvents {
  /// Micro đã mở.
  void onListening();

  /// Cả câu nghe được tới lúc này (thay cho bản trước, không phải phần nối thêm).
  void onPartial(String text);
  void onFinal(String text);

  /// Máy ngừng thu (im lặng, hết giờ) — kết quả cuối có thể đến sau.
  void onEnded();
  void onError(VoiceIssue issue);
}

/// Dịch vụ nhận diện của điện thoại, dùng chung cho cả app.
abstract interface class SpeechEngine {
  /// Nền tảng có dùng tính năng này không (Android, iOS).
  bool get supported;

  /// Xin quyền nếu cần, chọn tiếng Việt rồi mở micro. Ném [VoiceFailure]. Bị [cancel] giữa chừng thì KHÔNG được mở micro nữa.
  Future<void> start(SpeechEvents events);

  /// Ngừng thu, chờ kết quả cuối.
  Future<void> stop();

  /// Bỏ lượt đang nghe.
  Future<void> cancel();
}

enum VoicePhase {
  idle,

  /// Đang xin quyền / mở micro.
  starting,
  listening,

  /// Đã dừng thu, chờ kết quả cuối.
  finishing;

  bool get active => this != idle;
}

/// Nơi nhận đoạn đã nói: bản nháp của một chủ. Đọc trực tiếp nên phát hiện được đổi tài khoản, đổi nháp, sửa nội dung.
abstract interface class VoiceTarget {
  /// Còn đúng phiên, còn quyền và tính năng còn bật.
  bool get alive;
  String get owner;
  String get draftId;
  int get revision;
  VoiceAddResult add(String text);
}

/// Đoạn chờ người dùng quyết định.
enum VoiceOfferWhy {
  /// Máy chỉ trả bản chữ tạm, không có kết quả cuối.
  partialOnly,

  /// Nội dung nháp đã đổi trong lúc nghe.
  draftChanged,

  /// Không nối được ([VoiceOffer.message]).
  refused,
}

class VoiceOffer {
  const VoiceOffer(this.text, this.why, {this.message});
  final String text;
  final VoiceOfferWhy why;
  final String? message;
}

/// Đoạn vừa nối vào nháp.
typedef VoiceAdded = ({String text, int count, String segment});

class _Ticket {
  const _Ticket(this.id, this.target, this.owner, this.draftId, this.revision);
  final int id;
  final VoiceTarget target;
  final String owner, draftId;
  final int revision;
}

class VoiceInput extends ChangeNotifier {
  VoiceInput(this.engine, {this.finalWait = const Duration(seconds: 3)});
  final SpeechEngine engine;

  /// Chờ kết quả cuối sau khi dừng thu.
  final Duration finalWait;

  VoicePhase _phase = VoicePhase.idle;
  VoicePhase get phase => _phase;

  /// Bản chữ tạm của lượt đang nghe.
  String get partial => _partial;
  String _partial = '';
  VoiceIssue? issue;
  VoiceOffer? offer;
  VoiceAdded? added;

  /// null = không có lượt nào còn hiệu lực. Mọi sự kiện mang mã khác đều bị bỏ.
  _Ticket? _ticket;

  /// Màn đang dùng dịch vụ (lượt gần nhất). Màn khác không thấy và không dọn được lượt của màn này.
  VoiceTarget? _user;
  String? _offerOwner, _offerDraft;
  int _seq = 0;
  Timer? _wait;
  bool _disposed = false;

  bool get busy => _phase.active;

  /// Đang có gì để hiện (nghe, lỗi, đoạn chờ, đoạn vừa thêm).
  bool get visible => busy || issue != null || offer != null || added != null;

  bool isFor(VoiceTarget target) => identical(_user, target) && visible;

  /// Còn đoạn nói chờ người dùng quyết định, và nơi nhận nó vẫn còn: chưa dùng hoặc bỏ thì không mở lượt mới ở bất kỳ màn nào.
  /// Đổi chủ, bỏ nháp, đóng màn → đoạn không còn chỗ thuộc về, không chặn ai.
  bool get undecided {
    final t = _user;
    return offer != null && t != null && _fits(t);
  }

  bool _fits(VoiceTarget t) => t.alive && t.owner == _offerOwner && t.draftId == _offerDraft;

  /// Bắt đầu một lượt nói cho [target]. false = đang có lượt khác, còn đoạn chờ quyết định, hoặc không được phép.
  /// Bị từ chối thì không đổi trạng thái nào.
  Future<bool> start(VoiceTarget target) async {
    if (busy || undecided || !engine.supported || !target.alive) return false;
    final t = _Ticket(++_seq, target, target.owner, target.draftId, target.revision);
    _ticket = t;
    _clearNotes();
    _user = target;
    _set(VoicePhase.starting);
    try {
      await engine.start(_Events(this, t.id));
    } on VoiceFailure catch (e) {
      return _notStarted(t.id, e.issue);
    } catch (_) {
      return _notStarted(t.id, VoiceIssue.failed); // không ghi nhật ký nội dung lỗi của dịch vụ
    }
    return _live(t.id);
  }

  Future<bool> _notStarted(int id, VoiceIssue e) async {
    if (!_live(id)) return false;
    _failed(id, e);
    await _quiet(engine.cancel); // micro mở trễ cũng phải đóng
    return false;
  }

  /// Dừng thu và chờ kết quả. Không ghi sổ, không tự lưu.
  Future<void> stop() async {
    if (_phase == VoicePhase.starting) return cancel();
    if (_phase != VoicePhase.listening) return;
    _finishing();
    await _quiet(engine.stop);
  }

  /// Bỏ lượt nói. Mã phiên bị vô hiệu TRƯỚC khi dừng plugin, nên kết quả tới trong lúc dừng cũng không được nhận.
  Future<void> cancel({VoiceIssue? because}) async {
    if (!busy) return;
    _invalidate();
    issue = because;
    _set(VoicePhase.idle);
    await _quiet(engine.cancel);
  }

  /// [target] rời màn hoặc bỏ nháp: dọn nếu lượt hiện tại là của nó.
  Future<void> release(VoiceTarget target) async {
    if (identical(_user, target)) await reset();
  }

  /// Dọn hết khi rời màn / đổi chủ / tắt tính năng, kể cả đoạn đang chờ quyết định.
  Future<void> reset() async {
    final was = busy;
    _invalidate();
    _clearNotes();
    _set(VoicePhase.idle);
    if (was) await _quiet(engine.cancel);
  }

  /// App bị che lúc đang thu, hoặc chuyển nền: bỏ lượt nói, không tự bật lại khi quay về.
  /// Hộp thoại xin quyền chỉ làm app "inactive" lúc [VoicePhase.starting] nên không bị tính.
  void onLifecycle(AppLifecycleState s) {
    final hidden = s == AppLifecycleState.hidden || s == AppLifecycleState.paused || s == AppLifecycleState.detached;
    if (busy && (hidden || (s == AppLifecycleState.inactive && _phase == VoicePhase.listening))) {
      unawaited(cancel(because: VoiceIssue.interrupted));
    }
  }

  /// Người dùng chọn dùng đoạn đang chờ. Không nối được thì đoạn vẫn chờ, kèm lý do.
  void useOffer() {
    final o = offer, target = _user;
    if (o == null || target == null) return;
    final ok = _fits(target);
    offer = null;
    if (ok) _add(target, o.text);
    _notify();
  }

  void dismiss() {
    _clearNotes();
    _notify();
  }

  // ------------------------------------------------------------------ Sự kiện của dịch vụ

  bool _live(int id) => !_disposed && _ticket?.id == id;

  void _onListening(int id) {
    if (_live(id) && _phase == VoicePhase.starting) _set(VoicePhase.listening);
  }

  void _onPartial(int id, String text) {
    if (!_live(id) || text.trim().isEmpty || text == _partial) return;
    _partial = text;
    _notify();
  }

  void _onEnded(int id) {
    if (_live(id) && _phase == VoicePhase.listening) _finishing();
  }

  /// Mỗi lượt nhận tối đa một kết quả cuối: vé bị huỷ ngay khi nhận.
  void _onFinal(int id, String text) {
    if (!_live(id)) return;
    final t = _ticket!, heard = text.trim().isEmpty ? _partial : text;
    final onlyPartial = text.trim().isEmpty;
    _invalidate();
    if (heard.trim().isEmpty) {
      issue = VoiceIssue.noSpeech;
    } else {
      _deliver(t, heard.trim(), onlyPartial: onlyPartial);
    }
    _set(VoicePhase.idle);
  }

  void _onError(int id, VoiceIssue e) {
    if (!_live(id)) return;
    _failed(id, e);
    unawaited(_quiet(engine.cancel));
  }

  // ------------------------------------------------------------------ Nội bộ

  void _finishing() {
    final id = _ticket!.id;
    _set(VoicePhase.finishing);
    _wait?.cancel();
    _wait = Timer(finalWait, () {
      if (!_live(id)) return;
      // Hết giờ chờ: vé huỷ trước, bản cuối đến trễ không được nhận lần nữa.
      _failed(id, VoiceIssue.noSpeech);
      unawaited(_quiet(engine.cancel));
    });
  }

  /// Lượt [id] kết thúc không có kết quả cuối. Còn bản tạm → để người dùng tự chọn "Dùng đoạn này".
  void _failed(int id, VoiceIssue e) {
    if (!_live(id)) return;
    final t = _ticket!, heard = _partial.trim();
    _invalidate();
    if (heard.isEmpty) {
      issue = e;
    } else {
      issue = e == VoiceIssue.noSpeech ? null : e;
      _deliver(t, heard, onlyPartial: true);
    }
    _set(VoicePhase.idle);
  }

  void _deliver(_Ticket t, String text, {required bool onlyPartial}) {
    final target = t.target;
    // Đổi tài khoản, tắt tính năng, bỏ nháp cũ: đoạn nói không còn chỗ thuộc về.
    if (!target.alive || target.owner != t.owner || target.draftId != t.draftId) return;
    _offerOwner = t.owner;
    _offerDraft = t.draftId;
    if (onlyPartial) {
      offer = VoiceOffer(text, VoiceOfferWhy.partialOnly);
    } else if (target.revision != t.revision) {
      offer = VoiceOffer(text, VoiceOfferWhy.draftChanged);
    } else {
      _add(target, text);
    }
  }

  void _add(VoiceTarget target, String text) {
    final r = target.add(text);
    if (r.error != null) {
      offer = VoiceOffer(text, VoiceOfferWhy.refused, message: r.error);
    } else {
      added = (text: text, count: r.count, segment: r.segment);
    }
  }

  void _invalidate() {
    _ticket = null;
    _wait?.cancel();
    _wait = null;
    _partial = '';
  }

  void _clearNotes() {
    issue = null;
    offer = null;
    added = null;
  }

  void _set(VoicePhase p) {
    _phase = p;
    _notify();
  }

  void _notify() {
    if (!_disposed) notifyListeners();
  }

  /// Dịch vụ lỗi lúc dừng thì cũng coi như đã dừng: vé đã huỷ.
  static Future<void> _quiet(Future<void> Function() run) async {
    try {
      await run();
    } catch (_) {}
  }

  @override
  void dispose() {
    final was = busy;
    _invalidate();
    _disposed = true;
    if (was) unawaited(_quiet(engine.cancel));
    super.dispose();
  }
}

class _Events implements SpeechEvents {
  const _Events(this.v, this.id);
  final VoiceInput v;
  final int id;
  @override
  void onListening() => v._onListening(id);
  @override
  void onPartial(String text) => v._onPartial(id, text);
  @override
  void onFinal(String text) => v._onFinal(id, text);
  @override
  void onEnded() => v._onEnded(id);
  @override
  void onError(VoiceIssue issue) => v._onError(id, issue);
}

/// Bản nháp của một [QuickEntryController] làm nơi nhận. [flush] đưa câu đang gõ dở vào nháp trước khi so nội dung, nên phần người dùng
/// vừa gõ không bị bỏ qua hay ghi đè.
class DraftVoiceTarget implements VoiceTarget {
  DraftVoiceTarget(this.controller, {required this.allowed, this.flush, this.day});
  final QuickEntryController controller;
  bool Function() allowed;
  void Function()? flush;

  /// Ngày đang chọn ở màn này (cho khoản không nhắc ngày).
  DateTime? Function()? day;

  @override
  bool get alive => controller.sessionValid && allowed();
  @override
  String get owner => controller.repo.owner;
  @override
  String get draftId => controller.draft.batchId;
  @override
  int get revision {
    flush?.call();
    return controller.revision;
  }

  @override
  VoiceAddResult add(String text) => controller.addSpoken(text, day: day?.call());
}
