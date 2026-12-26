// Vòng đời một lượt nói của Nhập nhanh. Dart + Foundation, không biết plugin nào: phần nhận diện nằm sau [SpeechEngine] (thay bằng bản
// giả trong test). Cả app dùng MỘT [VoiceInput], mỗi thời điểm một lượt nghe.
//
// Không ghi nhật ký, không lưu tệp âm thanh; bản chữ tạm chỉ nằm trong bộ nhớ tới khi lượt nói kết thúc.
import 'dart:async';

import 'package:flutter/widgets.dart';

import '../local_store.dart' show newId;
import 'quick_entry_controller.dart';
import 'quick_parser.dart' show QuickContext, parseSpokenEntry;
import 'spoken_turn.dart';
import 'voice_commands.dart';
import 'voice_endpoint.dart';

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

  /// Mức âm thanh hiện tại, 0 (yên) … 1 (rất to). Máy không báo được thì không gọi.
  void onLevel(double level);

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

/// Nơi nhận có vẽ phần tạm tính trong lúc nghe. Không ghi gì: dữ liệu thật chỉ đổi ở [VoiceTarget.add].
abstract interface class VoicePreviewing {
  /// Các khoản tạm tính của lượt đang nghe (hoặc của đoạn đang chờ quyết định).
  SpokenTurn? get turn;
  void beginTurn();

  /// Phân tích bản chữ tạm mới nhất.
  void hear(String text);
}

/// Đoạn chờ người dùng quyết định.
enum VoiceOfferWhy {
  /// Máy chỉ trả bản chữ tạm, không có kết quả cuối.
  partialOnly,

  /// Nội dung nháp đã đổi trong lúc nghe.
  draftChanged,

  /// Không nối được ([VoiceOffer.message]).
  refused,

  /// Lệnh nói cần chọn dòng hoặc xác nhận ([VoiceOffer.choices]).
  ask,
}

class VoiceOffer {
  const VoiceOffer(this.text, this.why, {this.message, this.choices = const []});
  final String text;
  final VoiceOfferWhy why;
  final String? message;
  final List<VoiceChoice> choices;
}

/// Đoạn vừa nối vào nháp. [unsure]: số khoản chưa chọn vì nghe khác với dòng người dùng đã sửa.
typedef VoiceAdded = ({String text, int count, String segment, int unsure});

/// Lệnh nói vừa chạy trên nháp.
typedef VoiceDone = ({String message, void Function()? undo});

/// Cách nghe của người dùng, đọc lại mỗi lượt. [silence] = null: không tự dừng, chỉ có nút Dừng và cơ chế của máy.
typedef VoiceSetup = ({Duration? silence, bool preview});

class _Ticket {
  const _Ticket(this.id, this.target, this.owner, this.draftId, this.revision, {required this.loop});
  final int id;
  final VoiceTarget target;
  final String owner, draftId;
  final int revision;

  /// Lượt của phiên nghe liên tục: người dùng sửa các dòng trước trong lúc nói là bình thường, không hỏi lại.
  final bool loop;
}

class VoiceInput extends ChangeNotifier {
  VoiceInput(this.engine, {this.finalWait = const Duration(seconds: 3), this.setup});
  final SpeechEngine engine;

  /// null = như mặc định cũ: không tự dừng, vẫn xem trước.
  final VoiceSetup Function()? setup;

  /// Chữ đổi thì đợi thêm chừng này rồi mới tự dừng; nhịp phân tích phần tạm tính; tổng thời gian một phiên nghe liên tục.
  static const textHold = Duration(milliseconds: 800), previewEvery = Duration(milliseconds: 400), loopFor = Duration(seconds: 60);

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
  VoiceDone? done;

  /// null = không có lượt nào còn hiệu lực. Mọi sự kiện mang mã khác đều bị bỏ.
  _Ticket? _ticket;

  /// Màn đang dùng dịch vụ (lượt gần nhất). Màn khác không thấy và không dọn được lượt của màn này.
  VoiceTarget? _user;
  String? _offerOwner, _offerDraft;
  int _seq = 0;
  Timer? _wait;
  bool _disposed = false;

  // Tự dừng: [_quiet] chạy lại mỗi khi còn tiếng nói, [_hold] mỗi khi chữ đổi, [_stretch] là phần chờ thêm cho câu dang dở.
  Duration? _silence;
  bool _preview = true;
  var _meter = SpeechLevelMeter();
  Timer? _quiet, _hold, _stretch, _peek;
  bool _stretched = false;

  /// Phiên nghe liên tục đang mở: xong một câu thì nghe câu tiếp, tới khi bấm Kết thúc, im lặng, lỗi hoặc hết [loopFor].
  bool get looping => _loop;
  bool _loop = false;
  Timer? _loopEnd;

  bool get busy => _phase.active;

  /// Đang có gì để hiện (nghe, lỗi, đoạn chờ, đoạn vừa thêm).
  bool get visible => busy || issue != null || offer != null || added != null || done != null;

  bool isFor(VoiceTarget target) => identical(_user, target) && visible;

  /// Còn đoạn nói chờ người dùng quyết định, và nơi nhận nó vẫn còn: chưa dùng hoặc bỏ thì không mở lượt mới ở bất kỳ màn nào.
  /// Đổi chủ, bỏ nháp, đóng màn → đoạn không còn chỗ thuộc về, không chặn ai.
  bool get undecided {
    final t = _user;
    return offer != null && t != null && _fits(t);
  }

  bool _fits(VoiceTarget t) => t.alive && t.owner == _offerOwner && t.draftId == _offerDraft;

  /// Bắt đầu một lượt nói cho [target]. false = đang có lượt khác, còn đoạn chờ quyết định, hoặc không được phép.
  /// Bị từ chối thì không đổi trạng thái nào. [hold]: đang giữ tay, chỉ thả tay mới dừng. [loop]: nghe liên tục nhiều câu.
  Future<bool> start(VoiceTarget target, {bool hold = false, bool loop = false}) async {
    if (busy || undecided || !engine.supported || !target.alive) return false;
    final s = setup?.call();
    _silence = hold ? null : s?.silence;
    _preview = s?.preview ?? true;
    _clearNotes();
    _endLoop();
    if (loop && !hold) {
      _loop = true;
      _loopEnd = Timer(loopFor, () => unawaited(stop()));
    }
    return _open(target);
  }

  Future<bool> _open(VoiceTarget target) async {
    final t = _Ticket(++_seq, target, target.owner, target.draftId, target.revision, loop: _loop);
    _ticket = t;
    _user = target;
    if (target case final VoicePreviewing p) p.beginTurn();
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
    await _quietly(engine.cancel); // micro mở trễ cũng phải đóng
    return false;
  }

  /// Dừng thu và chờ kết quả; phiên nghe liên tục kết thúc luôn. Không ghi sổ, không tự lưu.
  Future<void> stop() async {
    _endLoop();
    if (_phase == VoicePhase.starting) return cancel();
    await _halt();
  }

  /// Đường dừng chung cho nút Dừng, thả tay và tự dừng: mỗi lượt gọi dịch vụ dừng tối đa một lần.
  Future<void> _halt() async {
    if (_phase != VoicePhase.listening) return;
    _finishing();
    await _quietly(engine.stop);
  }

  /// Bỏ lượt nói. Mã phiên bị vô hiệu TRƯỚC khi dừng plugin, nên kết quả tới trong lúc dừng cũng không được nhận.
  Future<void> cancel({VoiceIssue? because}) async {
    if (!busy) return;
    _invalidate();
    _endLoop();
    issue = because;
    _set(VoicePhase.idle);
    await _quietly(engine.cancel);
  }

  /// [target] rời màn hoặc bỏ nháp: dọn nếu lượt hiện tại là của nó.
  Future<void> release(VoiceTarget target) async {
    if (identical(_user, target)) await reset();
  }

  /// Dọn hết khi rời màn / đổi chủ / tắt tính năng, kể cả đoạn đang chờ quyết định.
  Future<void> reset() async {
    final was = busy;
    _invalidate();
    _endLoop();
    _clearNotes();
    _set(VoicePhase.idle);
    if (was) await _quietly(engine.cancel);
  }

  /// App bị che lúc đang thu, hoặc chuyển nền: bỏ lượt nói, không tự bật lại khi quay về.
  /// Hộp thoại xin quyền chỉ làm app "inactive" lúc [VoicePhase.starting] nên không bị tính.
  void onLifecycle(AppLifecycleState s) {
    final hidden = s == AppLifecycleState.hidden || s == AppLifecycleState.paused || s == AppLifecycleState.detached;
    if (busy && (hidden || (s == AppLifecycleState.inactive && _phase == VoicePhase.listening))) {
      unawaited(cancel(because: VoiceIssue.interrupted));
    }
  }

  /// Người dùng chọn dùng đoạn đang chờ, có thể đã sửa chữ ([text]). Không nối được thì đoạn vẫn chờ, kèm lý do.
  void useOffer({String? text}) {
    final o = offer, target = _user;
    if (o == null || target == null) return;
    final ok = _fits(target);
    offer = null;
    if (ok) _add(target, text ?? o.text);
    _notify();
  }

  /// Trả lời câu hỏi của một lệnh nói.
  void choose(VoiceChoice choice) {
    final o = offer, target = _user;
    if (o == null || target == null || !o.choices.contains(choice)) return;
    final ok = _fits(target);
    offer = null;
    if (ok) _took(o.text, choice.run());
    _notify();
  }

  /// Hoàn tác lệnh nói vừa chạy.
  void undoDone() {
    final u = done?.undo;
    done = null;
    u?.call();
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
    _stretched = false;
    _stretch?.cancel();
    if (_silence != null) {
      _hold?.cancel();
      _hold = Timer(textHold, () => _maybeEnd(id));
    }
    // Không hẹn lại khi đang hẹn: nói dài vẫn cập nhật đều, mỗi nhịp chỉ phân tích bản mới nhất.
    if (_preview && _peek == null && _ticket!.target is VoicePreviewing) _peek = Timer(previewEvery, () => _look(id));
    _notify();
  }

  /// Vẽ lại phần tạm tính. Lỗi ở đây không được làm hỏng lượt nói: thôi xem trước, đợi bản cuối.
  void _look(int id) {
    _peek = null;
    if (!_live(id)) return;
    try {
      (_ticket!.target as VoicePreviewing).hear(_partial);
    } catch (_) {
      _preview = false;
    }
    _notify();
  }

  void _onLevel(int id, double level) {
    final wait = _silence;
    if (wait == null || !_live(id) || _phase != VoicePhase.listening) return;
    if (!_meter.add(level)) return;
    _stretched = false;
    _stretch?.cancel();
    _quiet?.cancel();
    _quiet = Timer(wait, () => _maybeEnd(id));
  }

  /// Tự dừng khi đã nghe được lời, tiếng nói đã ngừng đủ lâu VÀ chữ thôi đổi. Không có tín hiệu âm thanh đáng tin thì không tự cắt: máy tự
  /// kết thúc theo cơ chế của nó, hoặc người dùng bấm Dừng.
  void _maybeEnd(int id) {
    if (!_live(id) || _phase != VoicePhase.listening || _partial.isEmpty) return;
    if ([_quiet, _hold, _stretch].any((t) => t?.isActive ?? false) || !_meter.silent) return;
    if (!_stretched && soundsUnfinished(_partial)) {
      _stretched = true;
      _stretch = Timer(_silence!, () => _maybeEnd(id));
      return;
    }
    unawaited(_halt());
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
    if (_loop && issue == null && offer == null && t.target.alive) {
      unawaited(_open(t.target));
      return;
    }
    _endLoop();
    _set(VoicePhase.idle);
  }

  void _onError(int id, VoiceIssue e) {
    if (!_live(id)) return;
    _failed(id, e);
    unawaited(_quietly(engine.cancel));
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
      unawaited(_quietly(engine.cancel));
    });
  }

  /// Lượt [id] kết thúc không có kết quả cuối. Còn bản tạm → để người dùng tự chọn "Dùng đoạn này".
  void _failed(int id, VoiceIssue e) {
    if (!_live(id)) return;
    final t = _ticket!, heard = _partial.trim();
    // Nghe liên tục mà không ai nói tiếp: kết thúc êm, các câu trước đã nằm trong nháp.
    final ended = t.loop && e == VoiceIssue.noSpeech && (added != null || done != null);
    _invalidate();
    _endLoop();
    if (heard.isEmpty) {
      issue = ended ? null : e;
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
    } else if (!t.loop && target.revision != t.revision) {
      offer = VoiceOffer(text, VoiceOfferWhy.draftChanged);
    } else {
      _add(target, text);
    }
  }

  void _add(VoiceTarget target, String text) => _took(text, target.add(text));

  void _took(String text, VoiceAddResult r) {
    added = null;
    done = null;
    if (r.error != null) {
      offer = VoiceOffer(text, VoiceOfferWhy.refused, message: r.error);
    } else if (r.choices.isNotEmpty) {
      offer = VoiceOffer(text, VoiceOfferWhy.ask, message: r.message, choices: r.choices);
    } else if (r.message case final m?) {
      done = (message: m, undo: r.undo);
    } else if (r.count > 0) {
      added = (text: text, count: r.count, segment: r.segment, unsure: r.unsure);
    }
  }

  void _endLoop() {
    _loop = false;
    _loopEnd?.cancel();
    _loopEnd = null;
  }

  void _invalidate() {
    _ticket = null;
    _wait?.cancel();
    _wait = null;
    for (final t in [_quiet, _hold, _stretch, _peek]) {
      t?.cancel();
    }
    _peek = null;
    _stretched = false;
    _meter = SpeechLevelMeter();
    _partial = '';
  }

  void _clearNotes() {
    issue = null;
    offer = null;
    added = null;
    done = null;
  }

  void _set(VoicePhase p) {
    _phase = p;
    _notify();
  }

  void _notify() {
    if (!_disposed) notifyListeners();
  }

  /// Dịch vụ lỗi lúc dừng thì cũng coi như đã dừng: vé đã huỷ.
  static Future<void> _quietly(Future<void> Function() run) async {
    try {
      await run();
    } catch (_) {}
  }

  @override
  void dispose() {
    final was = busy;
    _invalidate();
    _endLoop();
    _disposed = true;
    if (was) unawaited(_quietly(engine.cancel));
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
  void onLevel(double level) => v._onLevel(id, level);
  @override
  void onEnded() => v._onEnded(id);
  @override
  void onError(VoiceIssue issue) => v._onError(id, issue);
}

/// Bản nháp của một [QuickEntryController] làm nơi nhận. [flush] đưa câu đang gõ dở vào nháp trước khi so nội dung, nên phần người dùng
/// vừa gõ không bị bỏ qua hay ghi đè.
class DraftVoiceTarget implements VoiceTarget, VoicePreviewing {
  DraftVoiceTarget(this.controller, {required this.allowed, this.flush, this.day, this.commands});
  final QuickEntryController controller;
  bool Function() allowed;
  void Function()? flush;

  /// Ngày đang chọn ở màn này (cho khoản không nhắc ngày).
  DateTime? Function()? day;

  /// Lệnh nói sửa nháp có bật không (null = tắt).
  bool Function()? commands;

  SpokenTurn? _turn;
  QuickContext? _context;
  @override
  SpokenTurn? get turn => _turn;

  @override
  void beginTurn() {
    _turn = SpokenTurn();
    _context = null;
  }

  @override
  void hear(String text) {
    final t = _turn;
    if (t == null || !alive) return;
    final cmd = commands?.call() ?? false;
    if (t.command = cmd && controller.lines.isNotEmpty && soundsLikeCommand(text)) return;
    final c = _context ??= controller.contextFor(day: day?.call()); // một lần mỗi lượt: danh mục và ví không đổi giữa câu
    final r = parseSpokenEntry(cmd ? withoutAddVerb(text) : text, c, newId: newId);
    if (r.error == null) t.update(r.lines);
  }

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
  VoiceAddResult add(String text) {
    var said = text;
    if (commands?.call() ?? false) {
      if (runVoiceCommand(controller, text) case final r?) {
        if (r.error == null) _turn = null;
        return r;
      }
      said = withoutAddVerb(text);
    }
    final r = controller.addSpoken(said, day: day?.call(), turn: _turn);
    if (r.error == null) _turn = null;
    return r;
  }
}
