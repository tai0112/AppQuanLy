import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';

import '../../core/format.dart' show dateOnly;
import '../local_store.dart';
import '../logic.dart';
import '../models.dart';
import '../tx_write.dart';
import 'entry_draft.dart';
import 'quick_entry_repo.dart';
import 'quick_parser.dart';
import 'spoken_turn.dart';

/// Kết quả một lần bấm Lưu.
class QuickSaveResult {
  const QuickSaveResult({this.saved = const [], this.failed = 0, this.waiting = 0, this.draftFailed = false, this.sessionChanged = false, this.busy = false});

  /// Bản ghi vừa ghi trong lần này VÀ đã xác nhận nằm trên đĩa — chỉ những khoản này mới tính là đã lưu.
  final List<Map<String, dynamic>> saved;

  /// Số khoản ghi lỗi ("Chưa lưu được, thử lại").
  final int failed;

  /// Số khoản quá 2 giây chưa xác nhận ("Đang xác nhận lưu") — vẫn theo dõi thao tác ghi cũ.
  final int waiting;

  /// Chưa lưu được bản nháp (có ID từng dòng) nên chưa ghi khoản nào; nội dung trên màn giữ nguyên để thử lại.
  final bool draftFailed;
  final bool sessionChanged;
  final bool busy;

  /// Lần này có ghi vào kho trên máy (cần báo các màn khác).
  bool get wrote => saved.isNotEmpty || waiting > 0;
}

/// Một lựa chọn khi lệnh nói còn mơ hồ hoặc cần xác nhận.
class VoiceChoice {
  const VoiceChoice(this.label, this.run);
  final String label;
  final VoiceAddResult Function() run;
}

/// Kết quả đưa một đoạn giọng nói vào nháp.
class VoiceAddResult {
  const VoiceAddResult.added(this.count, this.segment, {this.unsure = 0}) : error = null, message = null, undo = null, choices = const [];
  const VoiceAddResult.refused(String this.error) : count = 0, segment = '', unsure = 0, message = null, undo = null, choices = const [];

  /// Lệnh sửa nháp đã chạy.
  const VoiceAddResult.done(String this.message, this.undo) : count = 0, segment = '', unsure = 0, error = null, choices = const [];

  /// Phải hỏi trước, chưa đổi gì.
  const VoiceAddResult.ask(String this.message, this.choices) : count = 0, segment = '', unsure = 0, error = null, undo = null;

  /// Số khoản đã thêm (0 = mọi khoản đã bị xoá trong lúc nghe).
  final int count;
  final String segment;

  /// Số khoản nghe khác với dòng người dùng đã sửa: đã thêm nhưng chưa chọn.
  final int unsure;

  /// Không thêm gì; lý do để hiện cho người dùng.
  final String? error;
  final String? message;
  final VoidCallback? undo;
  final List<VoiceChoice> choices;
}

/// Kết quả đưa lại vào nháp các khoản máy chủ từ chối.
class RecoverResult {
  const RecoverResult({this.moved = 0, this.left = 0, this.error});

  /// Số khoản đã nằm trong nháp, và số khoản vẫn được giữ trong biên nhận.
  final int moved, left;
  final String? error;
}

/// Trạng thái đối soát của một khoản đã ghi.
enum TxnSyncState {
  deleted('Đã xóa'),
  localOnly('Chỉ lưu trên máy'),
  waiting('Chờ đồng bộ'),
  sent('Đã gửi, chờ đối chiếu'),
  synced('Đã đồng bộ'),
  conflict('Máy chủ có bản mới hơn'),
  missing('Không còn trong sổ');

  const TxnSyncState(this.label);
  final String label;
}

/// Đọc trạng thái thật từ kho. "Đã đồng bộ" chỉ khi máy chủ đã trả bản ghi về (có trường `revision` do máy chủ quản lý).
/// Đã xoá (xoá trên máy này dù chưa đồng bộ, hay máy khác xoá rồi kéo về) → "Đã xóa", xét TRƯỚC chờ đồng bộ / revision.
/// Kho không còn bản ghi: xung đột → xung đột; có dấu xoá trong biên nhận ([deleted]) → đã xoá; còn lại mới là "không còn trong sổ".
TxnSyncState txnSyncState(LocalStore store, String id, {required bool loggedIn, Set<String> deleted = const {}}) {
  final rec = store.getAny(E.transactions, id);
  if (rec == null) {
    if (store.txnConflicts().any((c) => c['id'] == id)) return TxnSyncState.conflict;
    return deleted.contains(id) ? TxnSyncState.deleted : TxnSyncState.missing;
  }
  if (rec['deletedAt'] != null) return TxnSyncState.deleted;
  if (!loggedIn) return TxnSyncState.localOnly;
  if (store.isDirty(E.transactions, id)) return TxnSyncState.waiting;
  return rec['revision'] != null ? TxnSyncState.synced : TxnSyncState.sent;
}

QuickContext quickContextOf(Finance f, QuickEntryRepo repo, DateTime now, {DateTime? day}) => QuickContext(
  now: now,
  defaultDay: day == null || dateOnly(day) == dateOnly(now) ? null : dateOnly(day),
  accounts: [
    for (final a in f.accounts)
      if (!a.isArchived) QuickAccount(a.id, a.name, a.currencyCode, isCash: a.type == AccType.cash),
  ],
  categories: [
    for (final c in f.categories)
      if (c.type == CatType.expense || c.type == CatType.income) QuickCategory(c.id, c.name, c.type, parentId: c.parentId),
  ],
  defaultAccountId: f.defaultAccount()?.id,
  baseCurrency: f.baseCurrency,
  rules: repo.rules(),
  partMinutes: repo.partMinutes(),
);

/// Một lần bỏ dòng (một dòng, hoặc cả lượt nói) để hoàn tác: giữ nguyên đối tượng dòng nên ID, lựa chọn, cảnh báo, trường đã sửa và
/// lượt nói đều còn. Chỉ nằm trong bộ nhớ của phiên.
class DraftRemoval {
  const DraftRemoval._(this.label, this.items, this.hints);

  /// Tên ngắn để báo ("Cà phê", "3 khoản"). Không có số tiền.
  final String label;
  final List<({DraftLine line, int index, bool typed})> items;
  final List<BatchHint> hints;
}

/// Kết quả "Bỏ lượt": số dòng đã bỏ và số dòng được giữ (đã sửa tay).
typedef SegmentRemoval = ({int removed, int kept});

/// Bản nháp đang duyệt: phân tích, sửa, lưu. Dùng chung cho mọi nguồn nhập (văn bản, giọng nói, sau này ảnh).
///
/// Chống ghi trùng: id dòng = id giao dịch và bản nháp phải nằm trên đĩa TRƯỚC khi ghi; dòng đã có trong kho thì chỉ đánh dấu xong.
/// Kho không ghi nguyên tử cả lô → lưu tiến độ sau từng dòng. Mỗi dòng có ba kết quả: đã lưu (đã xác nhận ghi đĩa), đang xác nhận
/// (quá 2 giây, vẫn theo dõi thao tác cũ), chưa lưu được. Nháp chỉ được dọn khi mọi dòng và biên nhận đã xác nhận.
class QuickEntryController extends ChangeNotifier {
  QuickEntryController({
    required this.store,
    required String? Function() userId,
    Finance Function()? finance,
    DateTime Function()? now,
    DraftPlace? place,
    DateTime? day,
  }) : _userId = userId,
       _finance = finance ?? (() => Finance(store)),
       _now = now ?? DateTime.now,
       _epoch = store.epoch,
       repo = QuickEntryRepo(store, QuickEntryRepo.ownerOf(userId())) {
    draft = repo.draft() ?? _fresh();
    if (place != null) draft.place = place;
    if (draft.text.trim().isEmpty) draft.day = day;
    _reconcile();
    // Mở lại khi câu gõ còn chưa vào được các dòng: thử lại, vẫn vướng thì vẫn báo và chưa cho lưu bản phân tích cũ.
    if (draft.textWaiting) _parseText();
  }

  final LocalStore store;
  final QuickEntryRepo repo;
  final String? Function() _userId;
  final Finance Function() _finance;
  final DateTime Function() _now;
  final int _epoch;

  late EntryDraft draft;
  String? error;
  bool _saving = false, _disposed = false;
  bool get saving => _saving;

  /// Tăng mỗi khi nội dung nháp đổi. Lượt nói ghi lại số này lúc bắt đầu: khác đi khi có kết quả → hỏi trước khi nối.
  int get revision => _revision;
  int _revision = 0;

  /// Thời hạn chờ đĩa cho một lần ghi trước khi báo "Đang xác nhận lưu".
  static const confirmWithin = Duration(seconds: 2);

  List<DraftLine> get lines => draft.lines;
  Finance get finance => _finance();

  EntryDraft _fresh([EntrySource source = EntrySource.text]) => EntryDraft(batchId: newId(), source: source, createdAt: _now());

  /// Phiên lúc mở màn còn đúng không: đổi tài khoản / đăng xuất → nháp này không được ghi hay lưu vào phiên mới.
  bool get sessionValid => store.epoch == _epoch && QuickEntryRepo.ownerOf(_userId()) == repo.owner;

  @override
  void dispose() {
    _disposed = true;
    super.dispose();
  }

  void _changed({bool persist = true}) {
    _revision++;
    if (persist && sessionValid) repo.saveDraft(draft);
    if (!_disposed) notifyListeners();
  }

  /// Khớp bản nháp với kho theo ID (mở lại sau khi app đóng giữa chừng, hoặc mở lại màn khi lần ghi trước còn dở):
  ///  - lần ghi của dòng còn đang chờ đĩa trong phiên chạy này → "Đang xác nhận lưu", theo dõi tiếp đúng thao tác đó;
  ///  - bản ghi có trên máy và không có lần ghi lỗi (đọc từ đĩa lúc mở kho, hoặc Future ghi đã xong) → xong;
  ///  - kho không có mà biên nhận có dấu xoá → xong (người dùng đã xoá, không ghi lại);
  ///  - đánh dấu xong / đang chờ mà kho không có → "chưa lưu được", ghi lại cùng ID.
  void _reconcile() {
    _noteDeleted();
    final gone = repo.last()?.deletedIds ?? const <String>{};
    for (final l in lines) {
      if (l.status == DraftStatus.linked) continue;
      if (store.writePending(E.transactions, l.id)) {
        l.status = DraftStatus.pending;
        _watch(l, _confirm(store.written(E.transactions, l.id)));
        continue;
      }
      final there = store.exists(E.transactions, l.id) && !store.writeFailed(E.transactions, l.id);
      if (there || gone.contains(l.id)) {
        l.status = DraftStatus.saved;
      } else if (l.status == DraftStatus.saved || l.status == DraftStatus.pending) {
        l.status = DraftStatus.failed;
      }
    }
    if (lines.isNotEmpty && draft.pending.isEmpty && !draft.textWaiting) {
      final old = draft;
      draft = _fresh();
      _finishLater(old);
    }
  }

  /// Khoản của lượt gần nhất đang mang dấu xoá mềm → ghi dấu xoá tối thiểu vào biên nhận (phòng khi kho bỏ bản ghi đó sau này).
  void _noteDeleted() {
    if (!sessionValid) return;
    final last = repo.last();
    if (last == null) return;
    repo.markDeleted([
      for (final l in last.lines)
        if (store.getAny(E.transactions, l.id)?['deletedAt'] != null) l.id,
    ]);
  }

  // ------------------------------------------------------------------ Phân tích

  /// Số dòng còn thêm được vào nháp.
  int get room => math.max(0, quickMaxLines - lines.length);

  /// Giới hạn dùng chung cho MỌI cách thêm dòng (gõ, nói, thêm tay, tách, hoàn tác, khôi phục): [next] = tổng số dòng nếu thao tác
  /// được làm. Gọi TRƯỚC khi sửa bất cứ gì. Trả lý do từ chối, hoặc null = được phép.
  /// Nháp cũ đã quá giới hạn vẫn mở, sửa, bớt và lưu được; chỉ không được dài thêm.
  String? refuse(int next) {
    if (next <= quickMaxLines || next <= lines.length) return null;
    return 'Nháp tối đa $quickMaxLines khoản, ${room == 0 ? 'đã hết chỗ' : 'còn $room chỗ'}. Bỏ bớt hoặc lưu trước rồi thêm tiếp.';
  }

  /// Phân tích [text] thay cho câu hiện tại. Không làm gì khi đang lưu.
  void setText(String text) {
    if (_saving || !sessionValid) return;
    draft.text = text;
    _parseText();
    _changed();
  }

  /// Đưa câu đang gõ vào các dòng. Câu có lỗi hoặc làm nháp quá giới hạn → giữ nguyên câu và mọi dòng đang có, báo [error] (chặn Lưu,
  /// vì các dòng đang có là của câu trước đó).
  void _parseText() {
    final r = parseQuickEntry(draft.text, quickContextOf(finance, repo, _now(), day: draft.day), newId: newId);
    final (parsed, dropped) = skipDropped(r.lines, draft.dropped);
    final before = {for (final l in parsed) l: l.id};
    final merged = r.error == null ? mergeParsed(lines, parsed) : const <DraftLine>[];
    error = r.error;
    if (error == null && refuse(merged.length) != null) {
      final typed = parsed.length, free = math.max(0, quickMaxLines - (merged.length - typed));
      error = 'Câu này có $typed khoản mà nháp chỉ còn $free chỗ (tối đa $quickMaxLines). Rút ngắn câu hoặc bỏ bớt dòng, các dòng đang có chưa đổi.';
    }
    draft.textWaiting = error != null;
    if (error != null) return;
    // Dòng khớp dòng cũ giữ ID cũ → đổi ID trong câu hỏi phạm vi theo. Dòng đã ghi được thay bằng bản cũ: không cần hỏi nữa.
    final ids = {for (final e in before.entries) e.value: e.key.id};
    draft
      ..lines = merged
      ..dropped = dropped
      ..hints = [
        ...draft.hints.where(_spokenHint),
        for (final h in r.hints)
          BatchHint.fromJson({
            ...h.toJson(),
            'lineIds': [for (final id in h.lineIds) ?ids[id]],
          }),
      ];
  }

  /// Vừa bớt dòng: câu gõ đang chờ chỗ thì thử đưa vào lại.
  void _roomFreed() {
    if (draft.textWaiting) _parseText();
  }

  /// Câu hỏi phạm vi của một lượt nói: sửa câu gõ không được làm mất.
  bool _spokenHint(BatchHint h) => h.lineIds.every((id) => lines.any((l) => l.id == id && l.source == EntrySource.voice));

  /// Ngữ cảnh phân tích của nháp này ([day]: ngày đang chọn ở lịch).
  QuickContext contextFor({DateTime? day}) => quickContextOf(finance, repo, _now(), day: day);

  /// Nối một đoạn giọng nói ĐÃ được chấp nhận vào nháp thành các dòng mới (nguồn [EntrySource.voice]). Chỉ vào nháp, không ghi sổ.
  /// Dòng đang có, kể cả dòng đã sửa, giữ nguyên ID, nguồn và nội dung: câu cũ không được phân tích lại.
  /// [day]: ngày đang chọn ở lịch, dùng cho khoản mà câu nói không nhắc ngày.
  /// [turn]: phần tạm tính người dùng đã xem lúc nghe. Khoản đã xoá ở đó không được thêm (vẫn hoàn tác được), trường đã sửa được giữ.
  VoiceAddResult addSpoken(String transcript, {DateTime? day, SpokenTurn? turn}) {
    if (_saving) return const VoiceAddResult.refused('Đang lưu — thử lại sau khi lưu xong');
    if (!sessionValid) return const VoiceAddResult.refused('Tài khoản đã đổi');
    final r = parseSpokenEntry(transcript, contextFor(day: day), newId: newId);
    if (r.error != null) return VoiceAddResult.refused(r.error!);
    if (r.lines.isEmpty && (turn?.lines.isEmpty ?? true)) return const VoiceAddResult.refused('Chưa nghe ra khoản nào — nói lại hoặc gõ');
    final before = {for (final l in r.lines) l: l.id};
    final unsure = turn?.update(r.lines, last: true) ?? 0;
    final add = turn?.lines ?? r.lines;
    if (refuse(lines.length + add.length) case final why?) return VoiceAddResult.refused(why);
    final segment = newId();
    final ids = {for (final e in before.entries) e.value: e.key.id};
    final here = {for (final l in add) l.id};
    final base = lines.length;
    for (final x in turn?.removed ?? const <({DraftLine line, int index})>[]) {
      x.line.segment = segment;
      _history.add(DraftRemoval._(nameOf(x.line), [(line: x.line, index: base + x.index, typed: false)], const []));
    }
    for (final l in add) {
      l.segment = segment;
    }
    draft
      ..lines = [...lines, ...add]
      ..hints = [
        ...draft.hints,
        for (final h in r.hints)
          if ([for (final id in h.lineIds) ids[id]].where(here.contains).toList() case final own when own.isNotEmpty)
            BatchHint.fromJson({...h.toJson(), 'lineIds': own.cast<String>()}),
      ];
    _changed();
    return VoiceAddResult.added(add.length, segment, unsure: unsure);
  }

  /// Trả các dòng về bản chụp trước khi một lệnh nói sửa chúng. Dòng đã ghi hoặc không còn trong nháp thì thôi.
  void putBack(List<Map<String, dynamic>> snapshots) {
    if (_saving || !sessionValid) return;
    for (final m in snapshots) {
      final i = lines.indexWhere((l) => l.id == m['id'] && !l.status.locked);
      if (i >= 0) lines[i] = DraftLine.fromJson(m);
    }
    _changed();
  }

  /// Bỏ các dòng của lượt nói [segment] còn chưa ghi ("Bỏ lượt", "Bỏ đoạn vừa nói"): một bước hoàn tác. Dòng đã ghi luôn được giữ; dòng đã
  /// sửa tay được giữ và đếm trong kết quả, trừ khi [edited] = true (người dùng đã xác nhận bỏ cả chúng).
  SegmentRemoval removeSpoken(String segment, {bool edited = false}) {
    if (_saving || segment.isEmpty) return (removed: 0, kept: 0);
    final own = lines.where((l) => l.segment == segment && !l.status.locked).toList();
    final gone = [
      for (final l in own)
        if (edited || l.edited.isEmpty) l,
    ];
    _takeOut(gone);
    return (removed: gone.length, kept: own.length - gone.length);
  }

  /// Bỏ một dòng nháp (nút ×, vuốt trái). Có thể [undo].
  void takeOut(DraftLine l) => _takeOut([l]);

  /// Bỏ mọi dòng chưa ghi: một bước hoàn tác. Màn gọi phải hỏi trước.
  void takeOutAll() => _takeOut([
    for (final l in lines)
      if (!l.status.locked) l,
  ]);

  final _history = <DraftRemoval>[];

  /// Các lần bỏ dòng còn hoàn tác được, mới nhất ở cuối.
  int get undoCount => _history.length;
  DraftRemoval? get lastRemoval => _history.lastOrNull;

  /// Mở lại cùng bản nháp trong phiên: giữ các lần bỏ dòng để vẫn hoàn tác được.
  void keepHistoryOf(QuickEntryController old) {
    if (old._epoch != _epoch || old.repo.owner != repo.owner || old.draft.batchId != draft.batchId) return;
    _history.addAll(old._history);
  }

  void _takeOut(List<DraftLine> gone) {
    if (_saving || !sessionValid) return;
    gone = gone.where((l) => !l.status.locked && lines.contains(l)).toList();
    if (gone.isEmpty) return;
    final ids = {for (final l in gone) l.id};
    _history.add(
      DraftRemoval._(
        gone.length == 1 ? nameOf(gone.single) : '${gone.length} khoản',
        [for (final l in gone) (line: l, index: lines.indexOf(l), typed: l.source == EntrySource.text)],
        [
          for (final h in draft.hints)
            if (h.lineIds.any(ids.contains)) h,
        ],
      ),
    );
    for (final l in gone) {
      _drop(l);
    }
    _roomFreed();
    _changed();
  }

  /// Hoàn tác lần bỏ dòng gần nhất: trả đúng dòng (ID, vị trí, lựa chọn, cảnh báo, số tiền). Cả lượt là một lần, không trả một phần:
  /// thiếu chỗ thì trả lý do và vẫn giữ để thử lại.
  String? undo() {
    if (_saving || !sessionValid || _history.isEmpty) return null;
    final r = _history.last;
    final back = [
      for (final x in r.items)
        if (!lines.any((l) => l.id == x.line.id)) x,
    ];
    if (refuse(lines.length + back.length) != null) {
      final short = back.length - room;
      return 'Cần ${back.length} chỗ để lấy lại ${r.label}, nháp tối đa $quickMaxLines khoản và còn $room chỗ. Bỏ bớt $short dòng rồi hoàn tác lại.';
    }
    _history.removeLast();
    for (final x in back) {
      // Đoạn câu của dòng này không còn (người dùng đã xoá khỏi câu): giữ như dòng tự thêm, để lần phân tích sau không bỏ mất.
      final gone = x.typed && !draft.dropped.any((d) => d.id == x.line.id);
      draft.dropped.removeWhere((d) => d.id == x.line.id);
      final l = gone ? DraftLine.fromJson({...x.line.toJson(), 'source': EntrySource.manual.name}) : x.line;
      lines.insert(x.index.clamp(0, lines.length), l);
    }
    for (final h in r.hints) {
      if (!draft.hints.contains(h)) draft.hints.add(h);
    }
    _changed();
    return null;
  }

  /// Tên ngắn của một dòng: ghi chú, danh mục, hoặc loại.
  String nameOf(DraftLine l) =>
      l.note.isNotEmpty ? l.note : finance.category(l.categoryId)?.name ?? const {1: 'khoản chi', 2: 'khoản thu', 3: 'khoản chuyển ví'}[l.type]!;

  /// Số đoạn trong câu gõ đang bị bỏ qua vì người dùng đã bỏ dòng.
  int get droppedCount => draft.dropped.length;

  /// Dựng lại các đoạn đã bỏ từ câu đang gõ.
  void bringBackDropped() {
    if (_saving || !sessionValid || draft.dropped.isEmpty) return;
    final ids = {for (final d in draft.dropped) d.id};
    draft.dropped = [];
    _history.removeWhere((r) => r.items.every((x) => ids.contains(x.line.id)));
    _parseText();
    _changed();
  }

  /// Bỏ [l] khỏi nháp; dòng sinh từ câu gõ để lại dấu cho lần phân tích sau.
  void _drop(DraftLine l) {
    if (!lines.remove(l)) return;
    if (l.source == EntrySource.text && l.sourceKey.isNotEmpty) draft.dropped.add((id: l.id, key: l.sourceKey));
  }

  /// Ngày đang chọn ở lịch cho phần câu gõ. Đổi thì phân tích lại; trường người dùng đã sửa không đổi.
  void setDay(DateTime? day) {
    if (_saving || !sessionValid || draft.day == day) return;
    draft.day = day;
    if (draft.text.trim().isNotEmpty) _parseText();
    _changed();
  }

  /// Lượt này đã lưu xong hết mà còn màn khác dùng chung nháp: chuyển sang nháp mới.
  void renew() {
    if (_saving || lines.isEmpty || draft.pending.isNotEmpty || draft.textWaiting) return;
    draft = _fresh();
    _history.clear();
    error = null;
    _changed(persist: false);
  }

  /// Câu hỏi phạm vi còn hiệu lực (còn dòng chờ xác nhận trường đó).
  List<BatchHint> get openHints => [
    for (final h in draft.hints)
      if (lines.any((l) => !l.status.locked && h.lineIds.contains(l.id) && l.needs.containsKey(h.need))) h,
  ];

  /// Trả lời câu hỏi phạm vi. [all] = false: chỉ khoản được nhắc; các khoản còn lại dùng ví mặc định / hôm nay.
  void answerHint(BatchHint h, {String? accountId, bool all = true}) {
    final f = finance;
    final def = f.defaultAccount();
    for (final l in lines) {
      if (l.status.locked || !h.lineIds.contains(l.id)) continue;
      final waiting = l.needs.containsKey(h.need);
      if (h.need == DraftNeed.account) {
        if (all) {
          if (l.edited.contains(DraftField.account)) continue;
          if (f.account(accountId)?.currencyCode != l.currency) continue;
          l.accountId = accountId;
        } else if (waiting && l.accountChoices.isEmpty) {
          if (def == null || def.currencyCode != l.currency) continue;
          l.accountId = def.id;
        } else if (l.accountChoices.contains(accountId)) {
          l.accountId = accountId; // ví trùng tên của chính khoản được nhắc
        } else {
          continue;
        }
        l
          ..accountChoices = []
          ..markEdited(DraftField.account);
      } else if (waiting) {
        if (all) l.at = DateTime(h.day!.year, h.day!.month, h.day!.day, l.at.hour, l.at.minute);
        l
          ..timeApprox = all
          ..markEdited(DraftField.date);
      }
    }
    _changed();
  }

  // ------------------------------------------------------------------ Sửa dòng

  void _edit(DraftLine l, void Function() run) {
    if (_saving || l.status.locked) return;
    run();
    if (l.status == DraftStatus.failed) l.status = DraftStatus.draft;
    _changed();
  }

  void setSelected(DraftLine l, bool v) => _edit(l, () => l.selected = v);

  void setAmount(DraftLine l, double? v, {String? currency}) => _edit(l, () {
    l
      ..amount = v != null && v.isFinite && v > 0 ? v : null
      ..amountChoices = []
      ..duplicateOk = false;
    if (currency != null) l.currency = currency;
    l.markEdited(DraftField.amount);
    if (l.amount == null) l.needs[DraftNeed.amount] = 'Chưa có số tiền';
  });

  void setAccount(DraftLine l, String id) => _edit(l, () {
    l
      ..accountId = id
      ..accountChoices = []
      ..duplicateOk = false
      ..markEdited(DraftField.account);
    if (l.toAccountId == id) l.toAccountId = null;
  });

  void setToAccount(DraftLine l, String id) => _edit(
    l,
    () => l
      ..toAccountId = id
      ..toAccountChoices = []
      ..markEdited(DraftField.toAccount),
  );

  void setCategory(DraftLine l, String id) => _edit(
    l,
    () => l
      ..categoryId = id
      ..markEdited(DraftField.category),
  );

  void setAt(DraftLine l, DateTime at) => _edit(
    l,
    () => l
      ..at = at
      ..timeApprox = false
      ..duplicateOk = false
      ..markEdited(DraftField.date),
  );

  void setNote(DraftLine l, String note) => _edit(
    l,
    () => l
      ..note = note.trim()
      ..markEdited(DraftField.note),
  );

  /// Chọn (hoặc xác nhận) loại. Danh mục, ví nhận của loại khác không giữ lại.
  void setType(DraftLine l, int type) => _edit(l, () {
    final changed = l.type != type;
    l
      ..type = type
      ..debtLike = false
      ..markEdited(DraftField.type);
    if (!changed) return;
    l.edited.remove(DraftField.category);
    l.needs
      ..remove(DraftNeed.category)
      ..remove(DraftNeed.toAccount);
    if (type == TxType.transfer) {
      l.categoryId = null;
    } else {
      l
        ..toAccountId = null
        ..toAccountChoices = []
        ..categoryId = guessCategory(l.note, type, quickContextOf(finance, repo, _now()));
    }
  });

  void setPlace(DraftPlace? p) {
    if (_saving) return;
    draft.place = p;
    _changed();
  }

  /// Áp một ví cho mọi khoản thu / chi đang chọn, cùng tiền tệ. Trả về số khoản bị bỏ qua vì khác tiền tệ.
  int applyAccount(String id) {
    if (_saving) return 0;
    final cur = finance.account(id)?.currencyCode;
    var skipped = 0;
    for (final l in lines) {
      if (l.status.locked || !l.selected || l.type == TxType.transfer) continue;
      if (l.currency != cur) {
        skipped++;
        continue;
      }
      l
        ..accountId = id
        ..accountChoices = []
        ..duplicateOk = false
        ..markEdited(DraftField.account);
    }
    _changed();
    return skipped;
  }

  /// Thêm một dòng trống, vào ngày [day] nếu có. null = không thêm được (đang lưu, đổi phiên, hết chỗ: xem [refuse]).
  DraftLine? addLine({DateTime? day}) {
    if (_saving || !sessionValid || refuse(lines.length + 1) != null) return null;
    final f = finance;
    final acc = f.defaultAccount();
    final l = DraftLine(id: newId(), source: EntrySource.manual, at: _on(day), accountId: acc?.id, currency: acc?.currencyCode ?? f.baseCurrency);
    lines.add(l);
    _changed();
    return l;
  }

  DateTime _on(DateTime? day) {
    final now = _now();
    return day == null ? now : DateTime(day.year, day.month, day.day, now.hour, now.minute);
  }

  /// Bỏ một dòng, không vào lịch sử hoàn tác (giao diện dùng [takeOut]).
  void removeLine(DraftLine l) {
    if (_saving || l.status.locked) return;
    _drop(l);
    _roomFreed();
    _changed();
  }

  /// Đưa lại dòng vừa bỏ (nút Hoàn tác). Trả lý do khi hết chỗ; dòng cùng ID đã có trong nháp thì thôi.
  String? restoreLine(DraftLine l, int index) {
    if (_saving || !sessionValid || lines.any((x) => x.id == l.id)) return null;
    if (refuse(lines.length + 1) case final why?) return why;
    draft.dropped.removeWhere((d) => d.id == l.id);
    lines.insert(index.clamp(0, lines.length), l);
    _changed();
    return null;
  }

  /// Tách [part] khỏi [l] thành dòng mới; tổng không đổi. Trả null nếu [part] không hợp lệ hoặc hết chỗ (xem [refuse]); khi đó [l] giữ nguyên.
  DraftLine? splitLine(DraftLine l, double part) {
    final total = l.amount;
    if (_saving || l.status.locked || total == null || !part.isFinite || part <= 0 || part >= total) return null;
    if (refuse(lines.length + 1) != null) return null;
    final dec = finance.decimalsOf(l.currency);
    final cut = roundTo(part, dec);
    final rest = roundTo(total - cut, dec);
    if (cut <= 0 || rest <= 0) return null;
    final n = DraftLine.fromJson({...l.toJson(), 'id': newId(), 'source': EntrySource.manual.name, 'sourceKey': '', 'keptWith': null})..amount = cut;
    n.edited.add(DraftField.amount);
    l
      ..amount = rest
      ..edited.add(DraftField.amount);
    lines.insert(lines.indexOf(l) + 1, n);
    _changed();
    return n;
  }

  /// Dùng khoản đã có thay cho dòng này: không ghi thêm.
  void useExisting(DraftLine l, String txnId) => _edit(
    l,
    () => l
      ..linkedId = txnId
      ..status = DraftStatus.linked,
  );

  void keepDuplicate(DraftLine l) => _edit(l, () => l.duplicateOk = true);

  /// Bỏ toàn bộ bản nháp. Giao dịch đã ghi không bị đụng tới.
  void discard() {
    if (_saving) return;
    _receipt();
    draft = _fresh();
    _history.clear();
    error = null;
    if (sessionValid) repo.clearDraft();
    _changed(persist: false);
  }

  // ------------------------------------------------------------------ Kiểm tra

  TxnInput _input(Finance f, DraftLine l) => TxnInput(
    type: l.type,
    amount: roundTo(l.amount ?? 0, f.decimalsOf(l.currency)),
    account: f.account(l.accountId),
    toAccount: f.account(l.toAccountId),
    category: f.category(l.categoryId),
    at: l.at,
    note: l.note,
    location: draft.place?.name,
    latitude: draft.place?.lat,
    longitude: draft.place?.lng,
  );

  /// Các lý do dòng này chưa ghi được (rỗng = hợp lệ). Cùng quy tắc với form giao dịch ([checkTxn]).
  Map<DraftNeed, String> problems(DraftLine l, {Finance? f}) {
    f ??= finance;
    final out = Map.of(l.needs);
    if (l.amount == null || l.amount! <= 0) out.putIfAbsent(DraftNeed.amount, () => 'Chưa có số tiền');
    final acc = f.account(l.accountId);
    if (acc == null || acc.isArchived) {
      out.putIfAbsent(DraftNeed.account, () => 'Chọn ví');
    } else if (acc.currencyCode != l.currency) {
      out.putIfAbsent(DraftNeed.account, () => 'Ví ${acc.name} dùng ${acc.currencyCode}, khoản này là ${l.currency}');
    }
    if (l.type == TxType.transfer) {
      final to = f.account(l.toAccountId);
      if (to == null || to.isArchived) out.putIfAbsent(DraftNeed.toAccount, () => 'Chọn ví nhận');
    } else if (f.category(l.categoryId)?.type != l.type) {
      out.putIfAbsent(DraftNeed.category, () => 'Chọn danh mục');
    }
    if (out.isEmpty) {
      final r = checkTxn(f, _input(f, l));
      if (!r.ok) out[l.type == TxType.transfer ? DraftNeed.toAccount : DraftNeed.amount] = r.error!;
    }
    return out;
  }

  /// Khoản đã có trong sổ trông giống dòng này: cùng loại, số tiền, ví và cùng khoảng giờ (giờ ước chừng → cùng ngày).
  /// Chỉ để cảnh báo — hai lần mua thật có thể giống hệt nhau.
  Txn? duplicateOf(DraftLine l, {Finance? f}) {
    if (l.status.locked || l.duplicateOk || l.amount == null || l.accountId == null) return null;
    final own = {for (final x in lines) x.id};
    final day = dateOnly(l.at);
    for (final t in (f ?? finance).inRange(day.subtract(const Duration(days: 1)), day.add(const Duration(days: 2)))) {
      if (own.contains(t.id) || t.type != l.type || t.amount != l.amount || t.accountId != l.accountId) continue;
      if (l.type == TxType.transfer && t.toAccountId != l.toAccountId) continue;
      if (l.timeApprox ? dateOnly(t.occurredAt) == day : t.occurredAt.difference(l.at).inMinutes.abs() <= 30) return t;
    }
    return null;
  }

  /// Dữ liệu dùng để so hai dòng trong nháp: loại, số tiền, ví (chuyển khoản: cả ví nhận), ngày và nội dung.
  static String _look(DraftLine l) {
    final d = l.at;
    return [
      l.type,
      l.amount,
      l.currency,
      l.accountId,
      if (l.type == TxType.transfer) l.toAccountId,
      '${d.year}-${d.month}-${d.day}',
      ruleKey(l.note),
    ].join('|');
  }

  /// Các dòng khác trong nháp giống dòng giọng nói này, từ câu gõ hoặc lượt nói KHÁC, trừ cặp đã chọn giữ mà dữ liệu chưa đổi.
  /// Hai khoản giống nhau trong cùng một câu nói là chủ ý. Chỉ cảnh báo.
  List<DraftLine> repeatsOf(DraftLine l) {
    if (l.source != EntrySource.voice || l.status.locked || l.amount == null) return const [];
    final look = _look(l);
    return [
      for (final x in lines.takeWhile((x) => !identical(x, l))) // chỉ dòng đứng trước: không cảnh báo cả hai phía
        if (x.segment != l.segment && _look(x) == look && l.keptWith[x.id] != look && x.keptWith[l.id] != look) x,
    ];
  }

  DraftLine? repeatOf(DraftLine l) => repeatsOf(l).firstOrNull;

  /// Giữ [l] cùng mọi dòng đang được cảnh báo là giống nó.
  void keepRepeat(DraftLine l) => _edit(l, () {
    final look = _look(l);
    for (final x in repeatsOf(l)) {
      l.keptWith[x.id] = look;
    }
  });

  /// Dòng đang chọn còn phải ghi (không tính dòng đã xong hay đang chờ xác nhận — không ghi chồng).
  Iterable<DraftLine> get selected => lines.where((l) => l.selected && !l.status.locked);

  // ------------------------------------------------------------------ Lưu

  /// Ghi các dòng đang chọn và hợp lệ. Chỉ chờ đĩa trên máy (tối đa 2 giây mỗi lần), không chờ mạng.
  /// Thứ tự: nháp (có ID mọi dòng) nằm trên đĩa → từng dòng ghi và xác nhận → biên nhận nằm trên đĩa → mới dọn nháp.
  /// Sau mỗi lần chờ đều kiểm tra phiên trước khi đụng tới giao diện, nháp hay biên nhận.
  /// Chưa báo cho các màn khác: nơi gọi [LocalStore.commit] khi thích hợp (sau hiệu ứng đóng màn).
  Future<QuickSaveResult> save() async {
    if (_saving) return const QuickSaveResult(busy: true);
    if (!sessionValid) return const QuickSaveResult(sessionChanged: true);
    if (error != null) return const QuickSaveResult();
    _saving = true;
    final saved = <Map<String, dynamic>>[];
    var failed = 0, waiting = 0;
    QuickSaveResult moved() => QuickSaveResult(saved: saved, failed: failed, waiting: waiting, sessionChanged: true);
    try {
      final f = finance;
      final todo = selected.where((l) => problems(l, f: f).isEmpty).toList();
      if (todo.isEmpty) {
        // Mọi dòng đã xong mà lần trước biên nhận chưa ghi được → ghi lại rồi mới dọn nháp.
        if (lines.isNotEmpty && draft.pending.isEmpty) await _finish(draft);
        return sessionValid ? const QuickSaveResult() : moved();
      }
      if (!_disposed) notifyListeners();
      // Nháp có ID của mọi dòng phải nằm trên đĩa TRƯỚC khi ghi dòng đầu: app chết giữa lô vẫn mở lại đúng ID, không ghi trùng.
      final kept = await _within(repo.saveDraftDurable(draft));
      if (!sessionValid) return moved();
      if (kept != true) return const QuickSaveResult(draftFailed: true);
      var slow = false;
      for (final l in todo) {
        if (!sessionValid) return moved();
        // Bản ghi đã có (lần trước ghi được mà chưa kịp đánh dấu, hoặc vừa lưu ở form đầy đủ): xác nhận bằng kết quả ghi thật,
        // không ghi lại. Chỉ ghi lại khi lần ghi đó đã lỗi.
        if (store.exists(E.transactions, l.id) && !store.writeFailed(E.transactions, l.id)) {
          final there = _confirm(store.written(E.transactions, l.id));
          final ok = slow ? null : await _within(there);
          if (!sessionValid) return moved();
          if (ok != false) {
            if (ok == true) {
              l.status = DraftStatus.saved;
            } else {
              l.status = DraftStatus.pending;
              waiting++;
              slow = true;
              _watch(l, there);
            }
            _changed();
            continue;
          }
        }
        final Map<String, dynamic> rec;
        final Future<bool> confirm;
        try {
          final input = _input(f, l);
          final w = writeTxnTracked(store, l.id, txnRecord(input, toAmount: checkTxn(f, input).value));
          rec = w.rec;
          confirm = _confirm(w.written);
        } catch (e) {
          debugPrint('Nhập nhanh: ghi lỗi ${e.runtimeType}'); // không ghi nội dung
          l.status = DraftStatus.failed;
          failed++;
          _changed();
          continue;
        }
        l.status = DraftStatus.pending;
        // Đĩa đã chậm ở dòng trước: không chờ thêm, các dòng sau cũng theo dõi ngầm.
        final ok = slow ? null : await _within(confirm);
        if (!sessionValid) return moved();
        switch (ok) {
          case true:
            l.status = DraftStatus.saved;
            saved.add(rec);
          case false:
            l.status = DraftStatus.failed;
            failed++;
          case null:
            waiting++;
            slow = true;
            _watch(l, confirm);
        }
        _changed();
        // Đĩa từ chối ghi: kho không sẵn sàng → dừng lô, giữ nguyên các dòng còn lại để thử lại.
        if (ok == false) break;
      }
      if (saved.isNotEmpty) store.setMeta('lastAccountId', saved.last['accountId'] as String);
      if (draft.pending.isEmpty) {
        await _finish(draft);
        if (!sessionValid) return moved();
      } else {
        _receipt();
      }
      return QuickSaveResult(saved: saved, failed: failed, waiting: waiting);
    } finally {
      _saving = false;
      if (!_disposed) notifyListeners();
    }
  }

  /// Chờ [f] tối đa [confirmWithin]: true / false = kết quả thật, null = quá hạn (thao tác vẫn chạy, theo dõi bằng [_watch]).
  static Future<bool?> _within(Future<bool> f) => f.then<bool?>((v) => v).timeout(confirmWithin, onTimeout: () => null);

  /// Ghi đĩa thật của bản ghi + cờ chờ đồng bộ (Future của put), rồi flush. Flush thành công một mình không chứng minh gì.
  Future<bool> _confirm(Future<bool> written) async {
    if (!await written) return false;
    try {
      await store.persistRecords();
      return true;
    } catch (e) {
      debugPrint('Nhập nhanh: flush lỗi ${e.runtimeType}');
      return false;
    }
  }

  /// Theo dõi tiếp thao tác ghi đã quá hạn. Màn đã đóng / đổi phiên → không đụng gì (lần mở sau đối chiếu lại theo ID).
  void _watch(DraftLine l, Future<bool> confirm) {
    unawaited(
      confirm.then((ok) {
        if (_disposed || !sessionValid || l.status != DraftStatus.pending || !lines.contains(l)) return;
        l.status = ok ? DraftStatus.saved : DraftStatus.failed;
        _changed();
        if (!_saving && draft.pending.isEmpty) _finishLater(draft);
      }),
    );
  }

  /// Mọi dòng của [d] đã xác nhận: ghi biên nhận và CHỜ ghi xong mới dọn nháp. Biên nhận lỗi / quá hạn → giữ nháp, lần sau
  /// (bấm Lưu hoặc mở lại) đối chiếu và ghi lại. Chỉ dọn khi nháp trên đĩa vẫn là lượt này (người dùng có thể đã bắt đầu lượt mới).
  Future<bool> _finish(EntryDraft d) async {
    if (!sessionValid) return false;
    final r = _receiptOf(d);
    if (r != null && await _within(repo.saveLastDurable(r)) != true) return false;
    if (!sessionValid || d.pending.isNotEmpty || d.textWaiting) return false;
    if (repo.draft()?.batchId == d.batchId) repo.clearDraft();
    return true;
  }

  /// [_finish] chạy ngầm (mở lại màn, thao tác ghi quá hạn vừa xong): lỗi không được thoát ra ngoài, lần sau đối chiếu lại.
  void _finishLater(EntryDraft d) => unawaited(_finish(d).then<void>((_) {}, onError: (Object e) => debugPrint('Nhập nhanh: dọn nháp lỗi ${e.runtimeType}')));

  /// Biên nhận của [d]: các dòng đã ghi (kể cả đang chờ xác nhận — lỗi thì biên nhận báo thiếu và đưa lại được cùng ID),
  /// giữ dấu xoá của những ID đó từ biên nhận trước. Khoản của lượt trước đang thiếu trong sổ mà chưa đưa lại vào nháp nào
  /// thì mang sang, không để lượt mới ghi đè mất.
  EntryDraft? _receiptOf(EntryDraft d) {
    final done = [
      for (final l in d.lines)
        if (l.status == DraftStatus.saved || l.status == DraftStatus.pending) DraftLine.fromJson({...l.toJson(), 'status': DraftStatus.saved.name}),
    ];
    if (done.isEmpty) return null;
    final gone = repo.last()?.deletedIds ?? const <String>{};
    final here = {for (final l in d.lines) l.id};
    done.addAll(_missing(repo.last()).where((l) => !here.contains(l.id)));
    return EntryDraft(
      batchId: d.batchId,
      source: d.source,
      createdAt: _now(),
      lines: done,
      place: d.place,
      deletedIds: {
        for (final l in done)
          if (gone.contains(l.id)) l.id,
      },
    );
  }

  /// Ghi biên nhận lượt này (không chờ đĩa) để đối soát sau đồng bộ.
  void _receipt() {
    if (!sessionValid) return;
    final r = _receiptOf(draft);
    if (r != null) repo.saveLast(r);
  }

  /// Khoản trong biên nhận [last] không còn trong sổ (máy chủ từ chối) và không phải do người dùng xoá.
  List<DraftLine> _missing(EntryDraft? last) => [
    for (final l in last?.lines ?? const <DraftLine>[])
      if (txnSyncState(store, l.id, loggedIn: true, deleted: last!.deletedIds) == TxnSyncState.missing) l,
  ];

  /// Đưa khoản bị máy chủ từ chối ở lượt trước lại vào bản nháp với cùng ID để người dùng xem và lưu lại.
  /// Khoản người dùng đã xoá (còn dấu xoá mềm hoặc dấu xoá trong biên nhận) KHÔNG bao giờ được đưa lại.
  /// Thiếu chỗ thì đưa phần vừa chỗ; phần còn lại, và mọi khoản khi nháp chưa ghi được xuống đĩa, vẫn nằm trong biên nhận.
  Future<RecoverResult> recoverMissing() async {
    if (_saving || !sessionValid) return const RecoverResult();
    _noteDeleted();
    final gone = _missing(repo.last());
    if (gone.isEmpty) return const RecoverResult();
    final here = {for (final l in lines) l.id};
    final add = [
      for (final l in gone)
        if (!here.contains(l.id)) DraftLine.fromJson({...l.toJson(), 'status': DraftStatus.failed.name, 'source': EntrySource.manual.name}),
    ];
    final fits = add.sublist(0, math.min(room, add.length));
    final why = fits.length < add.length ? refuse(lines.length + add.length) : null;
    if (fits.isEmpty && add.isNotEmpty) return RecoverResult(left: add.length, error: why);

    // Nháp có các dòng này phải nằm trên đĩa trước, rồi mới bỏ chúng khỏi biên nhận.
    final next = EntryDraft.fromJson(draft.toJson())..lines = [...lines, ...fits];
    _saving = true;
    _changed(persist: false);
    final ok = await _within(repo.saveDraftDurable(next));
    _saving = false;
    if (!sessionValid) return const RecoverResult();
    if (ok != true) {
      repo.saveDraft(draft); // bản trong bộ nhớ của kho trở về như cũ
      _changed(persist: false);
      return RecoverResult(left: add.length, error: 'Chưa lưu được nháp, các khoản vẫn được giữ. Thử lại.');
    }
    lines.addAll(fits);
    final moved = {...here, for (final l in fits) l.id};
    final last = repo.last(); // đọc lại: có thể vừa thêm dấu xoá
    if (last != null) {
      last.lines.removeWhere((l) => moved.contains(l.id) && gone.any((g) => g.id == l.id));
      repo.saveLast(last);
    }
    _changed();
    return RecoverResult(moved: fits.length, left: add.length - fits.length, error: why);
  }

  /// Dòng đang sửa trong form đầy đủ đã được lưu ở đó (cùng ID) → xác nhận bằng kết quả ghi đĩa thật của lần lưu đó rồi mới xong.
  Future<void> refreshFromStore(DraftLine l) async {
    if (_saving || l.status.locked || !sessionValid || !store.exists(E.transactions, l.id)) return;
    l.status = DraftStatus.pending;
    _changed();
    final confirm = _confirm(store.written(E.transactions, l.id));
    final ok = await _within(confirm);
    if (_disposed || !sessionValid || l.status != DraftStatus.pending || !lines.contains(l)) return;
    if (ok == null) return _watch(l, confirm);
    l.status = ok ? DraftStatus.saved : DraftStatus.failed;
    _changed();
    if (draft.pending.isEmpty) {
      await _finish(draft);
    } else {
      _receipt();
    }
  }
}
