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
  const QuickSaveResult({this.saved = const [], this.failed = 0, this.sessionChanged = false, this.busy = false});

  /// Bản ghi vừa ghi trong lần này.
  final List<Map<String, dynamic>> saved;
  final int failed;
  final bool sessionChanged;
  final bool busy;
}

/// Trạng thái đối soát của một khoản đã ghi.
enum TxnSyncState {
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
TxnSyncState txnSyncState(LocalStore store, String id, {required bool loggedIn}) {
  final rec = store.getAny(E.transactions, id);
  if (rec == null) return store.txnConflicts().any((c) => c['id'] == id) ? TxnSyncState.conflict : TxnSyncState.missing;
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

/// Bản nháp đang duyệt: phân tích, sửa, lưu. Dùng chung cho mọi nguồn nhập (văn bản, sau này giọng nói / ảnh).
///
/// Chống ghi trùng: id dòng = id giao dịch và được lưu cùng bản nháp TRƯỚC khi ghi; dòng đã có trong kho thì chỉ đánh dấu xong.
/// Kho không ghi nguyên tử cả lô → lưu tiến độ sau từng dòng.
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
    if (persist && sessionValid) repo.saveDraft(draft);
    if (!_disposed) notifyListeners();
  }

  /// Khớp bản nháp với kho (mở lại sau khi app đóng giữa chừng): dòng đã nằm trong kho → xong; đánh dấu xong mà kho không có → ghi lại được.
  void _reconcile() {
    for (final l in lines) {
      if (l.status == DraftStatus.linked) continue;
      final there = store.exists(E.transactions, l.id);
      if (there && l.status != DraftStatus.saved) l.status = DraftStatus.saved;
      if (!there && l.status == DraftStatus.saved) l.status = DraftStatus.failed;
    }
    if (lines.isNotEmpty && draft.pending.isEmpty) {
      _receipt();
      draft = _fresh();
      if (sessionValid) repo.clearDraft();
    }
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
          for (final h in r.hints)
            BatchHint.fromJson({
              ...h.toJson(),
              'lineIds': [for (final id in h.lineIds) ids[id]!],
            }),
        ];
    }
    _changed();
  }

  /// Câu hỏi phạm vi còn hiệu lực (còn dòng chờ xác nhận trường đó).
  List<BatchHint> get openHints => [
    for (final h in draft.hints)
      if (lines.any((l) => !l.status.done && h.lineIds.contains(l.id) && l.needs.containsKey(h.need))) h,
  ];

  /// Trả lời câu hỏi phạm vi. [all] = false: chỉ khoản được nhắc; các khoản còn lại dùng ví mặc định / hôm nay.
  void answerHint(BatchHint h, {String? accountId, bool all = true}) {
    final f = finance;
    final def = f.defaultAccount();
    for (final l in lines) {
      if (l.status.done || !h.lineIds.contains(l.id)) continue;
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
    if (_saving || l.status.done) return;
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
      if (l.status.done || !l.selected || l.type == TxType.transfer) continue;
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
    if (_saving || l.status.done) return;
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
    if (_saving || l.status.done || total == null || !part.isFinite || part <= 0 || part >= total) return null;
    final dec = finance.decimalsOf(l.currency);
    final cut = roundTo(part, dec);
    final rest = roundTo(total - cut, dec);
    if (cut <= 0 || rest <= 0) return null;
    final n = DraftLine.fromJson({...l.toJson(), 'id': newId(), 'source': EntrySource.manual.name, 'sourceKey': ''})..amount = cut;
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
    if (l.status.done || l.duplicateOk || l.amount == null || l.accountId == null) return null;
    final own = {for (final x in lines) x.id};
    final day = dateOnly(l.at);
    for (final t in (f ?? finance).inRange(day.subtract(const Duration(days: 1)), day.add(const Duration(days: 2)))) {
      if (own.contains(t.id) || t.type != l.type || t.amount != l.amount || t.accountId != l.accountId) continue;
      if (l.type == TxType.transfer && t.toAccountId != l.toAccountId) continue;
      if (l.timeApprox ? dateOnly(t.occurredAt) == day : t.occurredAt.difference(l.at).inMinutes.abs() <= 30) return t;
    }
    return null;
  }

  Iterable<DraftLine> get selected => lines.where((l) => l.selected && !l.status.done);

  // ------------------------------------------------------------------ Lưu

  /// Ghi các dòng đang chọn và hợp lệ. Chỉ chờ đĩa trên máy (có hạn), không chờ mạng.
  /// Chưa báo cho các màn khác: nơi gọi [LocalStore.commit] khi thích hợp (sau hiệu ứng đóng màn).
  Future<QuickSaveResult> save() async {
    if (_saving) return const QuickSaveResult(busy: true);
    if (!sessionValid) return const QuickSaveResult(sessionChanged: true);
    if (error != null) return const QuickSaveResult();
    _saving = true;
    final saved = <Map<String, dynamic>>[];
    var failed = 0;
    try {
      final f = finance;
      final todo = selected.where((l) => problems(l, f: f).isEmpty).toList();
      if (todo.isEmpty) return const QuickSaveResult();
      _changed(); // ID của mọi dòng nằm trong bản nháp trước khi ghi dòng đầu tiên
      var disk = await _settle(store.persistMeta());
      for (final l in todo) {
        if (!sessionValid) return QuickSaveResult(saved: saved, failed: failed, sessionChanged: true);
        if (!store.exists(E.transactions, l.id)) {
          try {
            final input = _input(f, l);
            saved.add(writeTxn(store, l.id, txnRecord(input, toAmount: checkTxn(f, input).value)));
          } catch (e) {
            debugPrint('Nhập nhanh: ghi lỗi ${e.runtimeType}'); // không ghi nội dung
            l.status = DraftStatus.failed;
            failed++;
            _changed();
            continue;
          }
          if (disk) disk = await _settle(store.persistRecords());
        }
        l.status = DraftStatus.saved;
        _changed();
      }
      if (saved.isNotEmpty && sessionValid) store.setMeta('lastAccountId', saved.last['accountId'] as String);
      _receipt();
      if (draft.pending.isEmpty && sessionValid) repo.clearDraft();
      return QuickSaveResult(saved: saved, failed: failed);
    } finally {
      _saving = false;
      if (!_disposed) notifyListeners();
    }
  }

  /// Đợi đĩa tối đa 2 giây; quá hạn thì đi tiếp (bản ghi đã ở trong kho, lần mở sau sẽ đối chiếu lại theo ID).
  static Future<bool> _settle(Future<void> f) => f.then((_) => true).timeout(const Duration(seconds: 2), onTimeout: () => false).catchError((_) => false);

  /// Ghi biên nhận lượt này để đối soát sau đồng bộ.
  void _receipt() {
    if (!sessionValid) return;
    final done = [
      for (final l in lines)
        if (l.status == DraftStatus.saved) DraftLine.fromJson(l.toJson()),
    ];
    if (done.isEmpty) return;
    repo.saveLast(EntryDraft(batchId: draft.batchId, source: draft.source, createdAt: _now(), lines: done, place: draft.place));
  }

  /// Khoản của lượt trước không còn trong sổ (máy chủ từ chối) → đưa lại vào bản nháp với cùng ID để người dùng xem và lưu lại.
  void recoverMissing() {
    final last = repo.last();
    if (last == null || _saving || !sessionValid) return;
    final gone = last.lines.where((l) => txnSyncState(store, l.id, loggedIn: true) == TxnSyncState.missing).toList();
    for (final l in gone) {
      if (lines.any((x) => x.id == l.id)) continue;
      lines.add(DraftLine.fromJson({...l.toJson(), 'status': DraftStatus.failed.name, 'source': EntrySource.manual.name}));
    }
    last.lines.removeWhere(gone.contains);
    repo.saveLast(last);
    _changed();
  }

  /// Dòng đang sửa trong form đầy đủ đã được lưu ở đó (cùng ID) → xong.
  void refreshFromStore(DraftLine l) {
    if (l.status.done || !store.exists(E.transactions, l.id)) return;
    l.status = DraftStatus.saved;
    _receipt();
    if (draft.pending.isEmpty && sessionValid) {
      repo.clearDraft();
      if (!_disposed) notifyListeners();
    } else {
      _changed();
    }
  }
}
