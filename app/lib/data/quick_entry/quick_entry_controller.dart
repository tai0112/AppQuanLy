import 'dart:async';

import 'package:flutter/foundation.dart';

import '../../core/format.dart' show dateOnly;
import '../local_store.dart';
import '../logic.dart';
import '../models.dart';
import '../tx_write.dart';
import 'entry_draft.dart';
import 'quick_entry_repo.dart';
import 'quick_parser.dart';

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

/// Kết quả nối một đoạn giọng nói vào nháp.
class VoiceAddResult {
  const VoiceAddResult.added(this.count, this.segment) : error = null;
  const VoiceAddResult.refused(String this.error) : count = 0, segment = '';
  final int count;
  final String segment;

  /// Không thêm gì; lý do để hiện cho người dùng.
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

QuickContext quickContextOf(Finance f, QuickEntryRepo repo, DateTime now) => QuickContext(
  now: now,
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

/// Bản nháp đang duyệt: phân tích, sửa, lưu. Dùng chung cho mọi nguồn nhập (văn bản, giọng nói, sau này ảnh).
///
/// Chống ghi trùng: id dòng = id giao dịch và bản nháp phải nằm trên đĩa TRƯỚC khi ghi; dòng đã có trong kho thì chỉ đánh dấu xong.
/// Kho không ghi nguyên tử cả lô → lưu tiến độ sau từng dòng. Mỗi dòng có ba kết quả: đã lưu (đã xác nhận ghi đĩa), đang xác nhận
/// (quá 2 giây, vẫn theo dõi thao tác cũ), chưa lưu được. Nháp chỉ được dọn khi mọi dòng và biên nhận đã xác nhận.
class QuickEntryController extends ChangeNotifier {
  QuickEntryController({required this.store, required String? Function() userId, Finance Function()? finance, DateTime Function()? now, DraftPlace? place})
    : _userId = userId,
      _finance = finance ?? (() => Finance(store)),
      _now = now ?? DateTime.now,
      _epoch = store.epoch,
      repo = QuickEntryRepo(store, QuickEntryRepo.ownerOf(userId())) {
    draft = repo.draft() ?? _fresh();
    if (place != null) draft.place = place;
    _reconcile();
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
    if (lines.isNotEmpty && draft.pending.isEmpty) {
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

  /// Phân tích [text] thay cho câu hiện tại. Không làm gì khi đang lưu.
  void setText(String text) {
    if (_saving || !sessionValid) return;
    draft.text = text;
    final r = parseQuickEntry(text, quickContextOf(finance, repo, _now()), newId: newId);
    error = r.error;
    if (r.error == null) {
      final before = {for (final l in r.lines) l: l.id};
      final merged = mergeParsed(lines, r.lines);
      // Dòng khớp dòng cũ giữ ID cũ → đổi ID trong câu hỏi phạm vi theo. Dòng đã ghi được thay bằng bản cũ: không cần hỏi nữa.
      final ids = {for (final e in before.entries) e.value: e.key.id};
      draft
        ..lines = merged
        ..hints = [
          ...draft.hints.where(_spokenHint),
          for (final h in r.hints)
            BatchHint.fromJson({
              ...h.toJson(),
              'lineIds': [for (final id in h.lineIds) ids[id]!],
            }),
        ];
    }
    _changed();
  }

  /// Câu hỏi phạm vi của một lượt nói: sửa câu gõ không được làm mất.
  bool _spokenHint(BatchHint h) => h.lineIds.every((id) => lines.any((l) => l.id == id && l.source == EntrySource.voice));

  /// Nối một đoạn giọng nói ĐÃ được chấp nhận vào nháp thành các dòng mới (nguồn [EntrySource.voice]). Chỉ vào nháp, không ghi sổ.
  /// Dòng đang có, kể cả dòng đã sửa, giữ nguyên ID, nguồn và nội dung: câu cũ không được phân tích lại.
  VoiceAddResult addSpoken(String transcript) {
    if (_saving) return const VoiceAddResult.refused('Đang lưu — thử lại sau khi lưu xong');
    if (!sessionValid) return const VoiceAddResult.refused('Tài khoản đã đổi');
    final r = parseSpokenEntry(transcript, quickContextOf(finance, repo, _now()), newId: newId);
    if (r.error != null) return VoiceAddResult.refused(r.error!);
    if (r.lines.isEmpty) return const VoiceAddResult.refused('Chưa nghe ra khoản nào — nói lại hoặc gõ');
    if (lines.length + r.lines.length > quickMaxLines) {
      return const VoiceAddResult.refused('Nháp tối đa $quickMaxLines khoản — lưu bớt rồi nói tiếp');
    }
    final segment = newId();
    for (final l in r.lines) {
      l.segment = segment;
    }
    draft
      ..lines = [...lines, ...r.lines]
      ..hints = [...draft.hints, ...r.hints];
    _changed();
    return VoiceAddResult.added(r.lines.length, segment);
  }

  /// Bỏ các dòng của lượt nói [segment] còn chưa ghi (nút "Bỏ đoạn vừa nói"). Dòng đã sửa tay hoặc đã ghi thì giữ.
  void removeSpoken(String segment) {
    if (_saving || segment.isEmpty) return;
    lines.removeWhere((l) => l.segment == segment && !l.status.locked && l.edited.isEmpty);
    _changed();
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

  DraftLine addLine() {
    final f = finance;
    final acc = f.defaultAccount();
    final l = DraftLine(id: newId(), source: EntrySource.manual, at: _now(), accountId: acc?.id, currency: acc?.currencyCode ?? f.baseCurrency);
    lines.add(l);
    _changed();
    return l;
  }

  void removeLine(DraftLine l) {
    if (_saving || l.status.locked) return;
    lines.remove(l);
    _changed();
  }

  /// Đưa lại dòng vừa bỏ (nút Hoàn tác).
  void restoreLine(DraftLine l, int index) {
    if (_saving || lines.contains(l) || !sessionValid) return;
    lines.insert(index.clamp(0, lines.length), l);
    _changed();
  }

  /// Tách [part] khỏi [l] thành dòng mới; tổng không đổi. Trả null nếu [part] không hợp lệ.
  DraftLine? splitLine(DraftLine l, double part) {
    final total = l.amount;
    if (_saving || l.status.locked || total == null || !part.isFinite || part <= 0 || part >= total) return null;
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
    if (!sessionValid || d.pending.isNotEmpty) return false;
    if (repo.draft()?.batchId == d.batchId) repo.clearDraft();
    return true;
  }

  /// [_finish] chạy ngầm (mở lại màn, thao tác ghi quá hạn vừa xong): lỗi không được thoát ra ngoài, lần sau đối chiếu lại.
  void _finishLater(EntryDraft d) => unawaited(_finish(d).then<void>((_) {}, onError: (Object e) => debugPrint('Nhập nhanh: dọn nháp lỗi ${e.runtimeType}')));

  /// Biên nhận của [d]: các dòng đã ghi (kể cả đang chờ xác nhận — lỗi thì biên nhận báo thiếu và đưa lại được cùng ID),
  /// giữ dấu xoá của những ID đó từ biên nhận trước.
  EntryDraft? _receiptOf(EntryDraft d) {
    final done = [
      for (final l in d.lines)
        if (l.status == DraftStatus.saved || l.status == DraftStatus.pending) DraftLine.fromJson({...l.toJson(), 'status': DraftStatus.saved.name}),
    ];
    if (done.isEmpty) return null;
    final gone = repo.last()?.deletedIds ?? const <String>{};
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

  /// Khoản của lượt trước không còn trong sổ (máy chủ từ chối) → đưa lại vào bản nháp với cùng ID để người dùng xem và lưu lại.
  /// Khoản người dùng đã xoá (còn dấu xoá mềm hoặc dấu xoá trong biên nhận) KHÔNG bao giờ được đưa lại.
  void recoverMissing() {
    if (_saving || !sessionValid) return;
    _noteDeleted();
    final last = repo.last();
    if (last == null) return;
    final gone = last.lines.where((l) => txnSyncState(store, l.id, loggedIn: true, deleted: last.deletedIds) == TxnSyncState.missing).toList();
    for (final l in gone) {
      if (lines.any((x) => x.id == l.id)) continue;
      lines.add(DraftLine.fromJson({...l.toJson(), 'status': DraftStatus.failed.name, 'source': EntrySource.manual.name}));
    }
    last.lines.removeWhere(gone.contains);
    repo.saveLast(last);
    _changed();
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
