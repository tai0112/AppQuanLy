import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_animate/flutter_animate.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../core/format.dart';
import '../core/motion.dart';
import '../core/theme.dart';
import '../core/ui.dart';
import '../data/local_store.dart';
import '../data/logic.dart';
import '../data/models.dart';
import '../data/notify_prefs.dart';
import '../data/quick_entry/entry_draft.dart';
import '../data/quick_entry/quick_entry_controller.dart';
import '../data/quick_entry/quick_entry_repo.dart';
import '../data/quick_entry/quick_parser.dart';
import '../data/quick_entry/voice_input.dart';
import '../providers.dart';
import 'common.dart';
import 'map/map_form_hints.dart';
import 'quick_entry_voice.dart';
import 'registry.dart' show HomeLayout;
import 'transactions.dart' show TransactionEditPage, txColor;

QuickEntryRepo quickEntryRepoOf(WidgetRef ref) => QuickEntryRepo(ref.read(storeProvider), QuickEntryRepo.ownerOf(ref.read(sessionProvider).userId));

/// Thẻ lối tắt ở Tổng quan (khối `entry` trong registry). Còn bản nháp dở → nhắc mở tiếp (không hiện số tiền).
class QuickEntryHomeCard extends ConsumerStatefulWidget {
  const QuickEntryHomeCard({super.key});

  @override
  ConsumerState<QuickEntryHomeCard> createState() => _QuickEntryHomeCardState();
}

class _QuickEntryHomeCardState extends ConsumerState<QuickEntryHomeCard> {
  int _pending = 0;
  String? _owner;

  Future<void> _open({bool voice = false}) async {
    await context.push('/tx/quick', extra: voice ? {'voice': true} : null);
    if (mounted) setState(() => _pending = quickEntryRepoOf(ref).pendingCount());
  }

  @override
  Widget build(BuildContext context) {
    final session = ref.watch(sessionProvider);
    final engine = ref.watch(speechEngineProvider);
    // Lối tắt micro (mặc định ẩn): bấm mới mở màn duyệt và nghe.
    final mic = ref.watch(storeProvider.select((s) => voiceEnabled(s, session, engine) && QuickEntryRepo(s, QuickEntryRepo.ownerOf(session.userId)).voiceHome));
    final owner = QuickEntryRepo.ownerOf(session.userId);
    if (owner != _owner) {
      _owner = owner;
      _pending = quickEntryRepoOf(ref).pendingCount();
    }
    final scheme = Theme.of(context).colorScheme;
    return AppCard(
      key: const ValueKey('home-quick-entry'),
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
      onTap: _open,
      child: Row(
        children: [
          Container(
            padding: const EdgeInsets.all(9),
            decoration: BoxDecoration(color: scheme.primary.withValues(alpha: 0.14), shape: BoxShape.circle),
            child: Icon(Icons.bolt_rounded, color: scheme.primary, size: 20),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Text('Nhập nhanh', style: TextStyle(fontWeight: FontWeight.w700)),
                Text(
                  _pending > 0 ? 'Còn $_pending khoản chưa lưu — mở tiếp' : 'Gõ “phở 45k, cà phê 30k” rồi lưu một lần',
                  style: TextStyle(fontSize: 12.5, color: _pending > 0 ? scheme.primary : scheme.onSurfaceVariant),
                ),
              ],
            ),
          ),
          if (mic)
            IconButton.filledTonal(
              key: const ValueKey('home-quick-mic'),
              tooltip: 'Nói để nhập khoản thu chi',
              onPressed: () => _open(voice: true),
              icon: const Icon(Icons.mic_rounded),
            )
          else
            Icon(Icons.chevron_right_rounded, color: scheme.onSurfaceVariant),
        ],
      ),
    );
  }
}

/// Nhập nhiều giao dịch bằng một câu tiếng Việt → duyệt từng dòng → lưu một lần. Câu chữ phân tích trên máy, không gửi đi đâu.
/// Nói thay cho gõ: hệ điều hành chuyển lời thành chữ (có thể qua mạng), phần còn lại dùng chung đường duyệt và lưu.
class QuickEntryPage extends ConsumerStatefulWidget {
  const QuickEntryPage({super.key, this.place, this.voice = false});

  /// Địa điểm người dùng chủ động chọn (mở từ nơi quen). Không bao giờ là GPS tự lấy.
  final DraftPlace? place;

  /// Mở từ nút micro ở Tổng quan: nghe ngay một lượt. Mọi cách mở khác không tự nghe.
  final bool voice;

  @override
  ConsumerState<QuickEntryPage> createState() => _QuickEntryPageState();
}

class _QuickEntryPageState extends ConsumerState<QuickEntryPage> {
  late final LocalStore _store = ref.read(storeProvider);
  late QuickEntryController c;
  final _text = TextEditingController();
  final _focus = FocusNode();
  final _keys = <String, GlobalKey>{};
  Timer? _debounce;
  bool _closing = false, _disposing = false;
  late final VoiceInput _voice = ref.read(voiceInputProvider);
  late final DraftVoiceTarget _voiceTarget;

  @override
  void initState() {
    super.initState();
    c = QuickEntryController(
      store: _store,
      userId: () => services.session.userId,
      finance: () => mounted && !_disposing ? ref.read(financeProvider) : Finance(_store),
      place: widget.place,
    );
    _text.text = c.draft.text;
    c.addListener(_refresh);
    _voiceTarget = DraftVoiceTarget(c, allowed: () => !_closing && !_disposing && _voiceOn, flush: _flush);
    _voice.addListener(_refresh);
    _text.addListener(_onText);
    _focus.addListener(() {
      if (!_focus.hasFocus) _flush();
    });
    if (widget.voice) WidgetsBinding.instance.addPostFrameCallback((_) => mounted ? _speak() : null);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    // Màn khác hoặc bảng chọn che lên: không nghe khi người dùng không thấy trạng thái micro.
    final covered = ModalRoute.of(context)?.isCurrent == false;
    if (covered && _voice.isFor(_voiceTarget) && (_voice.phase == VoicePhase.starting || _voice.phase == VoicePhase.listening)) {
      scheduleMicrotask(() => _voice.cancel(because: VoiceIssue.interrupted));
    }
  }

  @override
  void dispose() {
    // Rời màn giữa lúc đang gõ: phân tích nốt để bản nháp giữ đúng câu cuối.
    _debounce?.cancel();
    _disposing = true;
    _voice.removeListener(_refresh);
    unawaited(_voice.release(_voiceTarget));
    c.removeListener(_refresh);
    if (!c.saving && !_closing && _text.text != c.draft.text) c.setText(_text.text);
    c.dispose();
    _text.dispose();
    _focus.dispose();
    super.dispose();
  }

  void _refresh() {
    if (mounted) setState(() {});
  }

  void _onText() {
    if (_text.text == c.draft.text) return;
    _debounce?.cancel();
    _debounce = Timer(const Duration(milliseconds: 350), _flush);
  }

  void _flush() {
    _debounce?.cancel();
    if (mounted && !_closing && _text.text != c.draft.text) c.setText(_text.text);
  }

  // ------------------------------------------------------------------ Giọng nói

  bool get _voiceOn => voiceEnabled(_store, services.session, _voice.engine);

  /// Lượt nói đang chạy hoặc còn đoạn chờ quyết định ở màn này.
  bool get _voicePending => _voice.isFor(_voiceTarget) && (_voice.busy || _voice.offer != null);

  /// Bắt đầu một lượt nói. Lần đầu giải thích trước khi hệ điều hành xin quyền.
  Future<void> _speak() async {
    if (_voice.busy || c.saving || _closing || !_voiceOn || !c.sessionValid) return;
    if (_voice.undecided) {
      showToast(
        context,
        _voice.isFor(_voiceTarget)
            ? 'Chọn dùng hoặc bỏ đoạn vừa nói trước khi nói tiếp'
            : 'Màn Nhập nhanh trước còn đoạn nói chưa quyết định — quay lại chọn dùng hoặc bỏ',
        error: true,
      );
      return;
    }
    FocusManager.instance.primaryFocus?.unfocus();
    if (!c.repo.voiceIntroSeen) {
      if (!await showVoiceIntro(context) || !mounted) return;
      c.repo.markVoiceIntroSeen();
    }
    unawaited(Haptic.selectionClick());
    await _voice.start(_voiceTarget);
  }

  // ------------------------------------------------------------------ Lưu

  Future<void> _save() async {
    if (c.saving || _closing) return;
    if (_voicePending) {
      showToast(context, _voice.busy ? 'Đang nghe — bấm Dừng hoặc Hủy trước khi lưu' : 'Chọn dùng hoặc bỏ đoạn vừa nói trước khi lưu', error: true);
      return;
    }
    FocusManager.instance.primaryFocus?.unfocus();
    _flush();
    final f = ref.read(financeProvider);
    final firstBad = c.selected.where((l) => c.problems(l, f: f).isNotEmpty).firstOrNull;
    final allDone = c.lines.isNotEmpty && c.draft.pending.isEmpty;
    if (!allDone && c.selected.every((l) => c.problems(l, f: f).isNotEmpty)) {
      showToast(context, c.error ?? (firstBad == null ? 'Chưa chọn khoản nào' : 'Cần xem lại các khoản được đánh dấu'), error: true);
      if (firstBad != null) unawaited(revealField(_keyOf(firstBad)));
      return;
    }
    final total = c.lines.length;
    final r = await c.save();
    if (r.busy) return;
    if (!mounted) {
      if (r.wrote) _store.commit(); // đã rời màn: vẫn phải báo danh sách, số dư, hũ, widget
      return;
    }
    if (r.sessionChanged) {
      if (r.wrote) _store.commit();
      return;
    }
    if (r.draftFailed) {
      showToast(context, 'Chưa lưu được, thử lại', error: true);
      return;
    }
    final notes = _budgetNotes(r.saved);
    if (r.saved.isNotEmpty) unawaited(Haptic.lightImpact());
    final done = c.lines.where((l) => l.status == DraftStatus.saved).length;
    if (c.draft.pending.isEmpty) {
      showToast(context, ['Đã lưu $done khoản trên máy', ...notes].join('\n'), error: notes.any((n) => n.startsWith('Đã vượt')));
      _close();
      return;
    }
    if (r.wrote) _store.commit();
    showToast(
      context,
      [
        'Đã lưu $done/$total khoản',
        if (r.waiting > 0) '${r.waiting} khoản đang xác nhận lưu',
        if (r.failed > 0) '${r.failed} khoản chưa lưu được, thử lại' else if (r.waiting == 0) 'Phần còn lại vẫn giữ ở đây',
        ...notes,
      ].join('\n'),
      error: r.failed > 0,
    );
  }

  /// Cảnh báo định mức / ngân sách vùng sau khi ghi cả lô: mỗi định mức một lần, theo số cuối cùng. Lỗi ở đây không giữ màn lại.
  List<String> _budgetNotes(List<Map<String, dynamic>> saved) {
    final out = <String>{};
    try {
      final f = Finance(_store);
      for (final s in saved) {
        out
          ..addAll(f.budgetWarnings(Txn(s)))
          ..addAll(regionBudgetNoticesAfterSave(ref, f, after: s));
      }
      for (final w in out) {
        ref.read(notifierProvider).show('Cảnh báo định mức', w, inApp: false, kind: NotifyKind.finance);
      }
    } catch (e) {
      debugPrint('Nhập nhanh: cảnh báo định mức lỗi ${e.runtimeType}');
    }
    return out.toList();
  }

  /// Đóng màn rồi mới báo cập nhật, để các màn phía sau không dựng lại giữa hiệu ứng (như form giao dịch).
  void _close() {
    final route = ModalRoute.of(context);
    if (route == null || route.isFirst || !route.isCurrent) {
      _store.commit();
      c.discard();
      _text.clear();
      return;
    }
    setState(() => _closing = true);
    Navigator.of(context).pop();
    unawaited(route.completed.timeout(const Duration(milliseconds: 600), onTimeout: () => null).whenComplete(_store.commit));
  }

  // ------------------------------------------------------------------ Thao tác dòng

  GlobalKey _keyOf(DraftLine l) => _keys.putIfAbsent(l.id, GlobalKey.new);

  Future<void> _pickAccountFor(DraftLine l, {bool to = false}) async {
    final a = await pickAccount(context, ref, exclude: to ? l.accountId : null);
    if (a != null) to ? c.setToAccount(l, a.id) : c.setAccount(l, a.id);
  }

  Future<void> _pickCategoryFor(DraftLine l) async {
    final v = await pickCategory(context, ref, l.type);
    if (v != null) c.setCategory(l, v.id);
  }

  Future<void> _pickDateFor(DraftLine l) async {
    final d = await pickDateTime(context, l.at);
    if (d != null) c.setAt(l, d);
  }

  Future<void> _applyAccount() async {
    _flush();
    final a = await pickAccount(context, ref);
    if (a == null || !mounted) return;
    final skipped = c.applyAccount(a.id);
    showToast(context, skipped == 0 ? 'Đã áp ${a.name} cho các khoản đang chọn' : 'Đã áp ${a.name}; bỏ qua $skipped khoản khác tiền tệ');
  }

  Future<void> _editLine(DraftLine l) async {
    if (l.status == DraftStatus.pending) return; // đang xác nhận lưu: không sửa, không ghi chồng
    if (l.status.done) {
      final id = l.linkedId ?? l.id;
      if (_store.get(E.transactions, id) == null) return;
      await Navigator.of(context).push(
        MaterialPageRoute<void>(
          builder: (_) => TransactionEditPage(id: id, type: l.type),
        ),
      );
      return;
    }
    final action = await showModalBottomSheet<_LineAction>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      sheetAnimationStyle: kSheetAnim,
      builder: (_) => _LineEditor(c: c, line: l),
    );
    if (!mounted || action == null) return;
    switch (action) {
      case _LineAction.remove:
        _remove(l);
      case _LineAction.split:
        await _split(l);
      case _LineAction.fullForm:
        await _openFullForm(l);
    }
  }

  void _remove(DraftLine l) {
    final i = c.lines.indexOf(l);
    c.removeLine(l);
    _offerUndo('Đã bỏ một dòng', l, i);
  }

  /// Hết chỗ để hoàn tác thì nói rõ và vẫn giữ nút, để bỏ bớt một dòng khác rồi hoàn tác lại được.
  void _offerUndo(String text, DraftLine l, int index) => ScaffoldMessenger.of(context)
    ..hideCurrentSnackBar()
    ..showSnackBar(
      SnackBar(
        behavior: SnackBarBehavior.floating,
        content: Text(text),
        action: SnackBarAction(
          label: 'Hoàn tác',
          onPressed: () {
            if (!mounted) return;
            if (c.restoreLine(l, index) case final why?) _offerUndo(why, l, index);
          },
        ),
      ),
    );

  Future<void> _split(DraftLine l) async {
    if (l.amount == null) return;
    final f = ref.read(financeProvider);
    final part = await showModalBottomSheet<double>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      sheetAnimationStyle: kSheetAnim,
      builder: (_) => _SplitSheet(total: f.money(l.amount!, l.currency), currency: l.currency),
    );
    if (part == null || !mounted) return;
    final full = c.refuse(c.lines.length + 1);
    if (c.splitLine(l, part) == null) showToast(context, full ?? 'Số tách ra phải lớn hơn 0 và nhỏ hơn tổng', error: true);
  }

  /// Mở form giao dịch có sẵn với ĐÚNG ID của dòng: lưu ở đó hay ở đây cũng chỉ một bản ghi.
  Future<void> _openFullForm(DraftLine l) async {
    final place = c.draft.place;
    await Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => TransactionEditPage(
          type: l.type,
          preset: {
            'newId': l.id,
            'typeChosen': true,
            'noCamera': true,
            'noAutoLocation': true,
            'at': l.at,
            'amount': ?l.amount,
            if (l.note.isNotEmpty) 'note': l.note,
            'categoryId': ?l.categoryId,
            'accountId': ?l.accountId,
            'toAccountId': ?l.toAccountId,
            if (place != null) ...{'quick': 'entry', 'location': place.name, 'latitude': ?place.lat, 'longitude': ?place.lng},
          },
        ),
      ),
    );
    if (!mounted) return;
    await c.refreshFromStore(l);
    if (mounted && l.status.done && c.draft.pending.isEmpty) _close();
  }

  Future<void> _discard() async {
    if (!await confirm(context, 'Huỷ bản nháp?', message: 'Các dòng chưa lưu sẽ bị bỏ. Giao dịch đã lưu giữ nguyên.', ok: 'Huỷ bản nháp', danger: true)) return;
    if (!mounted) return;
    _debounce?.cancel();
    unawaited(_voice.release(_voiceTarget));
    c.discard();
    _text.clear();
  }

  // ------------------------------------------------------------------ Giao diện

  @override
  Widget build(BuildContext context) {
    final f = ref.watch(financeProvider);
    ref.watch(voiceInputProvider);
    final session = ref.watch(sessionProvider);
    final (voiceOn, micShown) = ref.watch(storeProvider.select((s) => (voiceEnabled(s, session, _voice.engine), c.repo.voiceButton)));
    final voiceShown = voiceOn && _voice.isFor(_voiceTarget);
    final scheme = Theme.of(context).colorScheme;
    if (!c.sessionValid) {
      return Scaffold(
        appBar: AppBar(title: const Text('Nhập nhanh')),
        body: const EmptyState(
          icon: Icons.switch_account_rounded,
          title: 'Tài khoản đã đổi',
          subtitle: 'Bản nháp trước không hiện ở tài khoản này. Quay lại và mở lại màn để nhập.',
        ),
      );
    }
    if (!QuickEntryRepo.enabled(_store)) {
      return Scaffold(
        appBar: AppBar(title: const Text('Nhập nhanh')),
        body: const EmptyState(
          icon: Icons.bolt_rounded,
          title: 'Nhập nhanh đang tắt',
          subtitle: 'Bật lại trong Cài đặt → Tài chính. Giao dịch đã lưu không bị ảnh hưởng.',
        ),
      );
    }
    final issues = {
      for (final l in c.lines)
        if (!l.status.locked) l.id: c.problems(l, f: f),
    };
    final gone = c.lines.any((l) => l.status == DraftStatus.saved) ? (c.repo.last()?.deletedIds ?? const <String>{}) : const <String>{};
    final hasLines = c.lines.isNotEmpty;
    return Scaffold(
      appBar: AppBar(
        title: const Text('Nhập nhanh'),
        actions: [
          if (hasLines)
            IconButton(tooltip: 'Áp một ví cho các khoản đang chọn', onPressed: _applyAccount, icon: const Icon(Icons.account_balance_wallet_outlined)),
          PopupMenuButton<String>(
            tooltip: 'Thêm',
            onSelected: (v) => switch (v) {
              'rules' => _showRules(),
              'parts' => _showParts(),
              _ => _discard(),
            },
            itemBuilder: (_) => [
              const PopupMenuItem(value: 'rules', child: Text('Cách phân loại đã nhớ')),
              const PopupMenuItem(value: 'parts', child: Text('Giờ đề xuất theo buổi')),
              if (!c.draft.isEmpty) const PopupMenuItem(value: 'discard', child: Text('Huỷ bản nháp')),
            ],
          ),
        ],
      ),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(16, 8, 16, 24),
        keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
        children: [
          AppCard(
            padding: const EdgeInsets.fromLTRB(14, 6, 14, 10),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                TextField(
                  key: const ValueKey('quick-text'),
                  controller: _text,
                  focusNode: _focus,
                  autofocus: c.draft.isEmpty && !widget.voice,
                  enabled: !c.saving,
                  minLines: 2,
                  maxLines: 6,
                  textCapitalization: TextCapitalization.sentences,
                  decoration: const InputDecoration(
                    hintText: 'Sáng nay ăn phở 45k, cà phê 30k, đổ xăng 100k bằng BIDV',
                    hintMaxLines: 3,
                    filled: false,
                    border: InputBorder.none,
                    enabledBorder: InputBorder.none,
                    focusedBorder: InputBorder.none,
                    disabledBorder: InputBorder.none,
                    contentPadding: EdgeInsets.symmetric(vertical: 10),
                  ),
                ),
                if (c.error != null)
                  Text(
                    c.error!,
                    key: const ValueKey('quick-error'),
                    style: TextStyle(color: scheme.error, fontWeight: FontWeight.w600),
                  )
                else
                  Row(
                    children: [
                      Expanded(
                        child: Text(
                          voiceOn ? 'Câu chữ phân tích trên máy, lời nói có thể qua mạng.' : 'Phân tích ngay trên máy, câu gõ không gửi đi đâu.',
                          key: const ValueKey('quick-privacy'),
                          style: TextStyle(fontSize: 12, color: scheme.onSurfaceVariant),
                        ),
                      ),
                      if (voiceOn && micShown && !_voice.busy)
                        IconButton.filledTonal(
                          key: const ValueKey('quick-mic'),
                          tooltip: hasLines ? 'Nói thêm' : 'Nói để nhập',
                          onPressed: c.saving || _closing || (_voicePending && _voice.undecided) ? null : _speak,
                          icon: const Icon(Icons.mic_rounded),
                        ),
                    ],
                  ),
                AnimatedSize(
                  duration: Motion.d(context, const Duration(milliseconds: 280)),
                  curve: Curves.easeOutCubic,
                  alignment: Alignment.topCenter,
                  child: voiceShown ? VoicePanel(voice: _voice, onRetry: _speak, onUndo: c.removeSpoken) : const SizedBox(width: double.infinity),
                ),
              ],
            ),
          ),
          if (c.draft.place case final p?)
            Align(
              alignment: Alignment.centerLeft,
              child: Padding(
                padding: const EdgeInsets.only(top: 8),
                child: InputChip(
                  avatar: const Icon(Icons.place_rounded, size: 18),
                  label: Text(p.name, overflow: TextOverflow.ellipsis),
                  deleteButtonTooltipMessage: 'Bỏ địa điểm',
                  onDeleted: () => c.setPlace(null),
                ),
              ),
            ),
          for (final h in c.openHints)
            _HintCard(
              key: ValueKey('hint-${h.need.name}-${h.lineIds.first}'),
              hint: h,
              f: f,
              hideMoney: HomeLayout.of(_store).hideMoney,
              onAnswer: c.answerHint,
            ),
          AnimatedSize(
            duration: Motion.d(context, const Duration(milliseconds: 280)),
            curve: Curves.easeOutCubic,
            alignment: Alignment.topCenter,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                for (final l in c.lines)
                  Padding(
                    key: ValueKey(l.id),
                    padding: const EdgeInsets.only(top: 10),
                    child: _LineCard(
                      key: _keyOf(l),
                      line: l,
                      f: f,
                      problems: issues[l.id] ?? const {},
                      duplicate: c.duplicateOf(l, f: f),
                      repeats: c.repeatsOf(l),
                      syncState: l.status == DraftStatus.saved
                          ? txnSyncState(_store, l.id, loggedIn: ref.read(sessionProvider).isLoggedIn, deleted: gone)
                          : null,
                      c: c,
                      onOpen: () => _editLine(l),
                      onAccount: () => _pickAccountFor(l),
                      onToAccount: () => _pickAccountFor(l, to: true),
                      onCategory: () => _pickCategoryFor(l),
                      onDate: () => _pickDateFor(l),
                      onViewDuplicate: (t) => Navigator.of(context).push(
                        MaterialPageRoute<void>(
                          builder: (_) => TransactionEditPage(id: t.id, type: t.type),
                        ),
                      ),
                    ),
                  ).fx().fadeIn(duration: 320.ms).slideY(begin: 0.12, end: 0, duration: 360.ms, curve: Curves.easeOutCubic),
              ],
            ),
          ),
          const SizedBox(height: 8),
          Align(
            alignment: Alignment.centerLeft,
            child: TextButton.icon(
              onPressed: c.saving || c.lines.length >= quickMaxLines
                  ? null
                  : () {
                      _flush();
                      final l = c.addLine();
                      l == null ? showToast(context, c.refuse(c.lines.length + 1) ?? 'Chưa thêm được, thử lại', error: true) : _editLine(l);
                    },
              icon: const Icon(Icons.add_rounded),
              label: const Text('Thêm dòng'),
            ),
          ),
          if (!hasLines) const _LastBatchCard(),
          if (!hasLines) _RecoverButton(c: c),
        ],
      ),
      bottomNavigationBar: hasLines ? KeyboardAvoidBottomBar(minimum: const EdgeInsets.fromLTRB(16, 8, 16, 12), child: _bottom(f, issues)) : null,
    );
  }

  Widget _bottom(Finance f, Map<String, Map<DraftNeed, String>> issues) {
    final scheme = Theme.of(context).colorScheme;
    final sel = c.selected.toList();
    final ok = sel.where((l) => issues[l.id]!.isEmpty).length;
    final sums = <(int, String), double>{};
    for (final l in sel) {
      if (l.amount != null) sums[(l.type, l.currency)] = (sums[(l.type, l.currency)] ?? 0) + l.amount!;
    }
    final keys = sums.keys.toList()..sort((a, b) => a.$1 != b.$1 ? a.$1.compareTo(b.$1) : a.$2.compareTo(b.$2));
    final left = c.draft.pending.length;
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Wrap(
          key: const ValueKey('quick-summary'),
          spacing: 14,
          runSpacing: 2,
          children: [
            Text('Chọn ${sel.length}/$left', style: TextStyle(color: scheme.onSurfaceVariant)),
            for (final k in keys)
              Text(
                '${const {1: 'Chi', 2: 'Thu', 3: 'Chuyển'}[k.$1]} ${f.money(sums[k]!, k.$2)}',
                style: TextStyle(fontWeight: FontWeight.w800, color: txColor(k.$1)),
              ),
            if (ok < sel.length)
              Text(
                '${sel.length - ok} khoản cần xem lại',
                style: TextStyle(color: scheme.error, fontWeight: FontWeight.w600),
              ),
          ],
        ),
        const SizedBox(height: 8),
        FormSaveButton(
          key: const ValueKey('quick-save'),
          label: sel.isEmpty
              ? 'Chọn khoản để lưu'
              : ok == 0
              ? 'Xem khoản cần sửa'
              : ok == sel.length
              ? 'Lưu $ok khoản'
              : 'Lưu $ok/${sel.length} khoản',
          icon: ok == 0 ? null : Icons.check_rounded,
          onPressed: sel.isEmpty || c.error != null || _closing ? null : _save,
        ),
      ],
    );
  }

  // ------------------------------------------------------------------ Tuỳ chỉnh

  Future<void> _showRules() => showModalBottomSheet<void>(
    context: context,
    showDragHandle: true,
    sheetAnimationStyle: kSheetAnim,
    builder: (ctx) => StatefulBuilder(
      builder: (ctx, set) {
        final rules = c.repo.rules();
        final f = ref.read(financeProvider);
        return SafeArea(
          child: ListView(
            shrinkWrap: true,
            padding: const EdgeInsets.fromLTRB(20, 0, 20, 16),
            children: [
              const Text('Cách phân loại đã nhớ', style: TextStyle(fontSize: 18, fontWeight: FontWeight.w700)),
              if (rules.isEmpty)
                const EmptyState(
                  compact: true,
                  icon: Icons.label_outline_rounded,
                  title: 'Chưa nhớ gì',
                  subtitle: 'Sửa một dòng, chọn danh mục rồi bật “Nhớ cho lần sau”.',
                ),
              for (final e in rules.entries)
                ListTile(
                  contentPadding: EdgeInsets.zero,
                  title: Text('“${e.key}”'),
                  subtitle: Text(f.category(e.value)?.name ?? 'Danh mục đã xoá'),
                  trailing: IconButton(tooltip: 'Quên', icon: const Icon(Icons.close_rounded), onPressed: () => set(() => c.repo.forget(e.key))),
                ),
              if (rules.length > 1) TextButton(onPressed: () => set(c.repo.forgetAll), child: const Text('Quên tất cả')),
            ],
          ),
        );
      },
    ),
  );

  Future<void> _showParts() => showModalBottomSheet<void>(
    context: context,
    showDragHandle: true,
    isScrollControlled: true,
    sheetAnimationStyle: kSheetAnim,
    builder: (ctx) => StatefulBuilder(
      builder: (ctx, set) => SafeArea(
        child: ListView(
          shrinkWrap: true,
          padding: const EdgeInsets.fromLTRB(20, 0, 20, 16),
          children: [
            const Text('Giờ đề xuất theo buổi', style: TextStyle(fontSize: 18, fontWeight: FontWeight.w700)),
            const Padding(padding: EdgeInsets.only(top: 4, bottom: 6), child: Text('Dùng khi câu chỉ nói buổi, vd “sáng nay”. Áp dụng từ lần phân tích sau.')),
            for (final e in c.repo.partMinutes().entries)
              ListTile(
                contentPadding: EdgeInsets.zero,
                title: Text('Buổi ${e.key.label}'),
                trailing: Text(_hm(e.value), style: const TextStyle(fontWeight: FontWeight.w700)),
                onTap: () async {
                  final t = await showModernTimePicker(
                    ctx,
                    initial: TimeOfDay(hour: e.value ~/ 60, minute: e.value % 60),
                    title: 'Buổi ${e.key.label}',
                  );
                  if (t != null && ctx.mounted) set(() => c.repo.setPartMinutes(e.key, t.hour * 60 + t.minute));
                },
              ),
          ],
        ),
      ),
    ),
  );

  static String _hm(int m) => '${(m ~/ 60).toString().padLeft(2, '0')}:${(m % 60).toString().padLeft(2, '0')}';
}

/// Nhãn phân biệt các ví trùng tên: kèm số dư; đang ẩn số tiền thì kèm thứ tự trong danh sách ví.
String _walletLabel(Finance f, String id, {required bool hide}) {
  final a = f.account(id);
  if (a == null) return 'Ví đã xoá';
  if (!hide) return '${a.name} · ${f.money(f.balance(a), a.currencyCode)}';
  return '${a.name} · ví số ${f.accounts.indexWhere((x) => x.id == id) + 1}';
}

/// "Áp dụng BIDV cho cả 3 khoản?"
class _HintCard extends StatelessWidget {
  const _HintCard({super.key, required this.hint, required this.f, required this.hideMoney, required this.onAnswer});
  final bool hideMoney;
  final BatchHint hint;
  final Finance f;
  final void Function(BatchHint h, {String? accountId, bool all}) onAnswer;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final n = hint.lineIds.length;
    final day = hint.day;
    final small = FilledButton.styleFrom(minimumSize: const Size(64, 44));
    return Padding(
      padding: const EdgeInsets.only(top: 10),
      child: AppCard(
        color: scheme.primaryContainer.withValues(alpha: 0.55),
        padding: const EdgeInsets.fromLTRB(14, 12, 14, 8),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              day != null ? 'Câu chỉ nhắc ngày ${Fmt.dateShort(day)} một lần. Áp cho khoản nào?' : 'Câu chỉ nhắc ví một lần. Áp cho khoản nào?',
              style: const TextStyle(fontWeight: FontWeight.w600),
            ),
            const SizedBox(height: 6),
            Wrap(
              spacing: 8,
              runSpacing: 4,
              children: [
                if (day != null)
                  FilledButton(style: small, onPressed: () => onAnswer(hint), child: Text('${Fmt.dateShort(day)} cho cả $n khoản'))
                else
                  for (final id in hint.accountIds)
                    FilledButton(
                      key: ValueKey('hint-all-$id'),
                      style: small,
                      onPressed: () => onAnswer(hint, accountId: id),
                      child: Text('Áp dụng ${hint.accountIds.length > 1 ? _walletLabel(f, id, hide: hideMoney) : f.account(id)?.name ?? 'ví'} cho cả $n khoản'),
                    ),
                TextButton(
                  key: const ValueKey('hint-only'),
                  onPressed: () => onAnswer(hint, all: false),
                  child: Text(day != null ? 'Chỉ khoản được nhắc' : 'Chỉ khoản được nhắc, còn lại ví mặc định'),
                ),
              ],
            ),
          ],
        ),
      ),
    ).fx().fadeIn(duration: 350.ms).slideY(begin: 0.15, end: 0, duration: 400.ms, curve: Curves.easeOutCubic);
  }
}

class _LineCard extends StatelessWidget {
  const _LineCard({
    super.key,
    required this.line,
    required this.f,
    required this.problems,
    required this.duplicate,
    required this.repeats,
    required this.syncState,
    required this.c,
    required this.onOpen,
    required this.onAccount,
    required this.onToAccount,
    required this.onCategory,
    required this.onDate,
    required this.onViewDuplicate,
  });
  final DraftLine line;
  final Finance f;
  final Map<DraftNeed, String> problems;
  final Txn? duplicate;

  /// Dòng khác trong nháp giống dòng này (nói lặp lại).
  final List<DraftLine> repeats;
  final TxnSyncState? syncState;
  final QuickEntryController c;
  final VoidCallback onOpen, onAccount, onToAccount, onCategory, onDate;
  final ValueChanged<Txn> onViewDuplicate;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final l = line;
    final done = l.status.done, waiting = l.status == DraftStatus.pending, locked = done || waiting;
    final acc = f.account(l.accountId), to = f.account(l.toAccountId), cat = f.category(l.categoryId);
    final title = l.note.isNotEmpty ? l.note : (cat?.name ?? const {1: 'Khoản chi', 2: 'Khoản thu', 3: 'Chuyển giữa hai ví'}[l.type]!);
    final amount = l.amount == null ? 'Chưa có số tiền' : f.money(l.amount!, l.currency);
    Widget chip(DraftNeed need, IconData icon, String text, VoidCallback onTap) =>
        _Chip(icon: icon, text: text, warn: problems.containsKey(need), onTap: locked ? null : onTap);
    return AnimatedOpacity(
      duration: Motion.d(context, const Duration(milliseconds: 240)),
      opacity: locked ? 0.72 : (l.selected ? 1 : 0.55),
      child: AppCard(
        padding: const EdgeInsets.fromLTRB(4, 6, 14, 12),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            SizedBox(
              width: 44,
              height: 44,
              child: done
                  ? Icon(Icons.check_circle_rounded, color: scheme.primary, semanticLabel: 'Đã lưu')
                  : waiting
                  ? Center(
                      child: SizedBox.square(dimension: 20, child: CircularProgressIndicator(strokeWidth: 2.4, semanticsLabel: 'Đang xác nhận lưu')),
                    )
                  : Checkbox(
                      key: ValueKey('pick-${l.id}'),
                      value: l.selected,
                      semanticLabel: 'Chọn $title',
                      onChanged: c.saving ? null : (v) => c.setSelected(l, v ?? false),
                    ),
            ),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  InkWell(
                    key: ValueKey('line-${l.id}'),
                    onTap: c.saving || waiting ? null : onOpen,
                    borderRadius: BorderRadius.circular(10),
                    child: ConstrainedBox(
                      constraints: const BoxConstraints(minHeight: 44),
                      child: Align(
                        alignment: Alignment.centerLeft,
                        child: SizedBox(
                          width: double.infinity,
                          child: Wrap(
                            alignment: WrapAlignment.spaceBetween,
                            crossAxisAlignment: WrapCrossAlignment.center,
                            spacing: 10,
                            children: [
                              Text(
                                title,
                                maxLines: 3,
                                overflow: TextOverflow.ellipsis,
                                style: const TextStyle(fontWeight: FontWeight.w700),
                              ),
                              Text(
                                amount,
                                style: TextStyle(fontWeight: FontWeight.w800, color: l.amount == null ? scheme.error : txColor(l.type)),
                              ),
                            ],
                          ),
                        ),
                      ),
                    ),
                  ),
                  Wrap(
                    spacing: 6,
                    runSpacing: 6,
                    children: [
                      chip(DraftNeed.account, Icons.account_balance_wallet_outlined, acc?.name ?? 'Chọn ví', onAccount),
                      if (l.type == TxType.transfer)
                        chip(DraftNeed.toAccount, Icons.arrow_forward_rounded, to?.name ?? 'Chọn ví nhận', onToAccount)
                      else
                        chip(DraftNeed.category, Icons.sell_outlined, cat?.name ?? 'Chọn danh mục', onCategory),
                      chip(DraftNeed.date, Icons.schedule_rounded, _when(l), onDate),
                    ],
                  ),
                  if (done)
                    Padding(
                      padding: const EdgeInsets.only(top: 6),
                      child: Text(
                        l.status == DraftStatus.linked
                            ? 'Dùng khoản đã có trong sổ'
                            : syncState == TxnSyncState.deleted
                            ? TxnSyncState.deleted.label
                            : 'Đã lưu trên máy · ${syncState?.label ?? ''}',
                        style: TextStyle(fontSize: 12, color: scheme.onSurfaceVariant),
                      ),
                    ),
                  if (waiting)
                    Padding(
                      padding: const EdgeInsets.only(top: 6),
                      child: Text('Đang xác nhận lưu', style: TextStyle(fontSize: 12, color: scheme.onSurfaceVariant)),
                    ),
                  if (l.status == DraftStatus.failed) _reason(context, 'Chưa lưu được, thử lại'),
                  for (final p in problems.entries) _problem(context, p.key, p.value),
                  if (duplicate case final d?) _duplicate(context, d),
                  if (repeats.isNotEmpty) _repeated(context),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  static String _when(DraftLine l) {
    final now = DateTime.now();
    final day = dateOnly(l.at) == dateOnly(now)
        ? 'Hôm nay'
        : dateOnly(l.at) == DateTime(now.year, now.month, now.day - 1)
        ? 'Hôm qua'
        : (l.at.year == now.year ? Fmt.dateShort(l.at) : Fmt.date(l.at));
    return '$day, ${l.timeApprox ? 'khoảng ' : ''}${Fmt.time(l.at)}';
  }

  Widget _reason(BuildContext context, String text) {
    final color = Theme.of(context).colorScheme.error;
    return Padding(
      padding: const EdgeInsets.only(top: 8),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(Icons.error_outline_rounded, size: 16, color: color),
          const SizedBox(width: 6),
          Expanded(
            child: Text(text, style: TextStyle(fontSize: 12.5, color: color)),
          ),
        ],
      ),
    );
  }

  Widget _problem(BuildContext context, DraftNeed need, String text) {
    final l = line;
    final answers = <(String, VoidCallback)>[
      ...switch (need) {
        DraftNeed.amount => [for (final v in l.amountChoices.take(4)) (f.money(v, l.currency), () => c.setAmount(l, v))],
        DraftNeed.account => [for (final id in l.accountChoices) (_accountLabel(id), () => c.setAccount(l, id))],
        DraftNeed.toAccount => [for (final id in l.toAccountChoices) (_accountLabel(id), () => c.setToAccount(l, id))],
        DraftNeed.type => [
          (l.type == TxType.income ? 'Đúng, khoản thu' : 'Đúng, khoản chi', () => c.setType(l, l.type)),
          (l.type == TxType.income ? 'Khoản chi' : 'Khoản thu', () => c.setType(l, l.type == TxType.income ? TxType.expense : TxType.income)),
          if (!l.debtLike) ('Chuyển giữa hai ví', () => c.setType(l, TxType.transfer)),
        ],
        DraftNeed.date => [('Đúng ${Fmt.dateShort(l.at)}', () => c.setAt(l, l.at))],
        DraftNeed.category => const <(String, VoidCallback)>[],
      },
    ];
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _reason(context, text),
        if (answers.isNotEmpty || (need == DraftNeed.type && l.debtLike))
          Wrap(
            spacing: 6,
            children: [
              for (final (label, run) in answers) ActionChip(label: Text(label), onPressed: c.saving ? null : run),
              if (need == DraftNeed.type && l.debtLike)
                ActionChip(avatar: const Icon(Icons.handshake_rounded, size: 18), label: const Text('Mở Công nợ'), onPressed: () => context.push('/debts')),
            ],
          ),
      ],
    );
  }

  String _accountLabel(String id) => _walletLabel(f, id, hide: HomeLayout.of(c.store).hideMoney);

  Widget _duplicate(BuildContext context, Txn t) => _warning(
    context,
    'dup-${line.id}',
    'Có thể trùng với “${t.note ?? t.categoryName ?? 'giao dịch'}” ${Fmt.time(t.occurredAt)} ${Fmt.dateShort(t.occurredAt)}, cùng số tiền và ví.',
    [
      TextButton(onPressed: () => c.useExisting(line, t.id), child: const Text('Dùng khoản đã có')),
      TextButton(onPressed: () => c.keepDuplicate(line), child: const Text('Vẫn lưu')),
      TextButton(onPressed: () => onViewDuplicate(t), child: const Text('Xem')),
    ],
  );

  Widget _repeated(BuildContext context) {
    final note = repeats.first.note, more = repeats.length - 1;
    return _warning(
      context,
      'repeat-${line.id}',
      'Giống “${note.isEmpty ? 'một khoản' : note}”${more > 0 ? ' và $more khoản khác' : ''} đã có trong bản nháp này, cùng số tiền, ví và ngày.',
      [
        TextButton(onPressed: () => c.removeLine(line), child: const Text('Bỏ dòng này')),
        TextButton(onPressed: () => c.keepRepeat(line), child: Text(more > 0 ? 'Giữ tất cả' : 'Giữ cả hai')),
      ],
    );
  }

  Widget _warning(BuildContext context, String key, String text, List<Widget> actions) {
    final scheme = Theme.of(context).colorScheme;
    return Container(
      key: ValueKey(key),
      margin: const EdgeInsets.only(top: 8),
      padding: const EdgeInsets.fromLTRB(10, 8, 10, 2),
      decoration: BoxDecoration(color: scheme.tertiaryContainer.withValues(alpha: 0.5), borderRadius: BorderRadius.circular(12)),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(text, style: const TextStyle(fontSize: 12.5)),
          Wrap(children: actions),
        ],
      ),
    );
  }
}

class _Chip extends StatelessWidget {
  const _Chip({required this.icon, required this.text, required this.warn, this.onTap});
  final IconData icon;
  final String text;
  final bool warn;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final color = warn ? scheme.error : scheme.onSurfaceVariant;
    return Semantics(
      button: onTap != null,
      child: Pressable(
        onTap: onTap,
        child: AnimatedContainer(
          duration: Motion.d(context, const Duration(milliseconds: 220)),
          constraints: const BoxConstraints(minHeight: 36, maxWidth: 220),
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
          decoration: BoxDecoration(
            color: warn ? scheme.errorContainer.withValues(alpha: 0.45) : scheme.surfaceContainerHighest.withValues(alpha: 0.6),
            borderRadius: BorderRadius.circular(12),
            border: Border.all(color: warn ? scheme.error.withValues(alpha: 0.6) : Colors.transparent),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(icon, size: 15, color: color),
              const SizedBox(width: 5),
              Flexible(
                child: Text(
                  text,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w600, color: color),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

enum _LineAction { remove, split, fullForm }

/// Bảng sửa một dòng. Chỉ áp vào bản nháp khi bấm "Xong"; chưa ghi sổ.
class _LineEditor extends ConsumerStatefulWidget {
  const _LineEditor({required this.c, required this.line});
  final QuickEntryController c;
  final DraftLine line;

  @override
  ConsumerState<_LineEditor> createState() => _LineEditorState();
}

class _LineEditorState extends ConsumerState<_LineEditor> {
  late final DraftLine l = widget.line;
  late final _amount = TextEditingController(text: amountText(l.amount));
  late final _note = TextEditingController(text: l.note);
  late int type = l.type;
  late String? accountId = l.accountId, toAccountId = l.toAccountId, categoryId = l.categoryId;
  late DateTime at = l.at;
  bool remember = false;

  @override
  void dispose() {
    _amount.dispose();
    _note.dispose();
    super.dispose();
  }

  String _sig() => [_amount.text, _note.text, type, accountId, toAccountId, categoryId, at, remember].join('|');

  /// Áp các thay đổi vào bản nháp rồi đóng bảng ([action]: việc làm tiếp với dòng này).
  void _apply([_LineAction? action]) {
    final c = widget.c;
    final f = ref.read(financeProvider);
    if (type != l.type) c.setType(l, type);
    if (_note.text.trim() != l.note) c.setNote(l, _note.text);
    final v = parseAmount(_amount.text);
    final cur = f.account(accountId)?.currencyCode ?? l.currency;
    if ((v > 0 ? v : null) != l.amount || (cur != l.currency && v > 0)) c.setAmount(l, v, currency: cur);
    if (accountId != null && accountId != l.accountId) c.setAccount(l, accountId!);
    if (type == TxType.transfer) {
      if (toAccountId != null && toAccountId != l.toAccountId) c.setToAccount(l, toAccountId!);
    } else if (categoryId != null && categoryId != l.categoryId) {
      c.setCategory(l, categoryId!);
    }
    if (at != l.at) c.setAt(l, at);
    if (remember && categoryId != null) c.repo.remember(_note.text, categoryId!);
    Navigator.pop(context, action);
  }

  @override
  Widget build(BuildContext context) {
    final f = ref.watch(financeProvider);
    final cat = f.category(categoryId);
    final cur = f.account(accountId)?.currencyCode ?? l.currency;
    final key = ruleKey(_note.text);
    return FormSheetBody(
      dirty: _sig,
      listen: [_amount, _note],
      action: FormSaveButton(key: const ValueKey('line-done'), label: 'Xong', onPressed: _apply),
      children: [
        const FormSheetHeader(title: 'Sửa dòng', icon: Icons.edit_rounded),
        SegmentTabs<int>(
          value: type,
          values: const [TxType.expense, TxType.income, TxType.transfer],
          labels: const ['Chi', 'Thu', 'Chuyển'],
          icons: const [Icons.north_east_rounded, Icons.south_west_rounded, Icons.swap_horiz_rounded],
          colors: const [AppColors.expense, AppColors.income, AppColors.transfer],
          onChanged: (v) => setState(() {
            if (v == type) return;
            type = v;
            categoryId = v == l.type ? l.categoryId : null;
          }),
        ),
        const SizedBox(height: FormTokens.fieldGap),
        AmountField(controller: _amount, color: txColor(type), suffix: cur, label: 'Số tiền'),
        const SizedBox(height: FormTokens.fieldGap),
        TextField(
          controller: _note,
          minLines: 1,
          maxLines: 3,
          onChanged: (_) => setState(() {}),
          decoration: const InputDecoration(labelText: 'Ghi chú'),
        ),
        const SizedBox(height: FormTokens.fieldGap),
        AccountChips(label: type == TxType.transfer ? 'Từ ví' : 'Ví', selected: accountId, onChanged: (a) => setState(() => accountId = a.id)),
        if (type == TxType.transfer) ...[
          const SizedBox(height: FormTokens.fieldGap),
          AccountChips(label: 'Tới ví', selected: toAccountId, exclude: accountId, onChanged: (a) => setState(() => toAccountId = a.id)),
        ] else
          ValueTile(
            icon: Icons.sell_outlined,
            title: 'Danh mục',
            value: cat?.name ?? 'Chọn',
            onTap: () async {
              final v = await pickCategory(context, ref, type);
              if (v != null && mounted) setState(() => categoryId = v.id);
            },
          ),
        if (type != TxType.transfer && cat != null && cat.type == type && key.isNotEmpty)
          SwitchListTile(
            key: const ValueKey('line-remember'),
            contentPadding: EdgeInsets.zero,
            value: remember,
            onChanged: (v) => setState(() => remember = v),
            title: const Text('Nhớ cho lần sau'),
            subtitle: Text('“$key” → ${cat.name}'),
          ),
        ValueTile(
          icon: Icons.schedule_rounded,
          title: 'Thời gian',
          value: '${at == l.at && l.timeApprox ? 'Khoảng ' : ''}${Fmt.dateTime(at)}',
          onTap: () async {
            final d = await pickDateTime(context, at);
            if (d != null && mounted) setState(() => at = d);
          },
        ),
        const SizedBox(height: 4),
        Wrap(
          spacing: 4,
          children: [
            TextButton.icon(
              onPressed: () => _apply(_LineAction.fullForm),
              icon: const Icon(Icons.open_in_full_rounded, size: 18),
              label: const Text('Mở form đầy đủ'),
            ),
            if (l.amount != null)
              TextButton.icon(onPressed: () => _apply(_LineAction.split), icon: const Icon(Icons.call_split_rounded, size: 18), label: const Text('Tách dòng')),
            TextButton.icon(
              style: TextButton.styleFrom(foregroundColor: AppColors.expense),
              onPressed: () => Navigator.pop(context, _LineAction.remove),
              icon: const Icon(Icons.delete_outline_rounded, size: 18),
              label: const Text('Bỏ dòng'),
            ),
          ],
        ),
      ],
    );
  }
}

class _SplitSheet extends StatefulWidget {
  const _SplitSheet({required this.total, required this.currency});
  final String total, currency;

  @override
  State<_SplitSheet> createState() => _SplitSheetState();
}

class _SplitSheetState extends State<_SplitSheet> {
  final _amount = TextEditingController();

  @override
  void dispose() {
    _amount.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => FormSheetBody(
    action: FormSaveButton(label: 'Tách', onPressed: () => Navigator.pop(context, parseAmount(_amount.text))),
    children: [
      FormSheetHeader(title: 'Tách dòng', icon: Icons.call_split_rounded, subtitle: 'Tổng ${widget.total} giữ nguyên'),
      AmountField(controller: _amount, suffix: widget.currency, label: 'Số tiền chuyển sang dòng mới', autofocus: true),
    ],
  );
}

/// Đối soát lượt nhập gần nhất: đọc trạng thái thật trong kho, không suy đoán.
class _LastBatchCard extends ConsumerWidget {
  const _LastBatchCard();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final store = ref.watch(storeProvider); // trạng thái chờ đồng bộ không nằm trong phiên bản bảng
    final last = quickEntryRepoOf(ref).last();
    if (last == null) return const SizedBox.shrink();
    final loggedIn = ref.watch(sessionProvider).isLoggedIn;
    final count = <TxnSyncState, int>{};
    for (final l in last.lines) {
      final s = txnSyncState(store, l.id, loggedIn: loggedIn, deleted: last.deletedIds);
      count[s] = (count[s] ?? 0) + 1;
    }
    final scheme = Theme.of(context).colorScheme;
    return Padding(
      padding: const EdgeInsets.only(top: 8),
      child: AppCard(
        key: const ValueKey('quick-last'),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text('Lượt gần nhất · ${last.lines.length} khoản', style: const TextStyle(fontWeight: FontWeight.w700)),
            for (final s in TxnSyncState.values)
              if (count[s] case final n?)
                Text(
                  '$n khoản: ${s.label.toLowerCase()}',
                  style: TextStyle(fontSize: 13, color: s == TxnSyncState.missing || s == TxnSyncState.conflict ? scheme.error : scheme.onSurfaceVariant),
                ),
          ],
        ),
      ),
    );
  }
}

class _RecoverButton extends ConsumerWidget {
  const _RecoverButton({required this.c});
  final QuickEntryController c;

  Future<void> _recover(BuildContext context) async {
    final toast = ScaffoldMessenger.of(context);
    final r = await c.recoverMissing();
    if (r.error == null || !toast.mounted) return;
    toast
      ..hideCurrentSnackBar()
      ..showSnackBar(
        SnackBar(
          behavior: SnackBarBehavior.floating,
          content: Text(r.moved == 0 ? r.error! : 'Đã đưa ${r.moved} khoản vào nháp, ${r.left} khoản còn lại vẫn được giữ. ${r.error!}'),
        ),
      );
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final store = ref.watch(storeProvider);
    final last = c.repo.last();
    final gone = last?.lines.where((l) => txnSyncState(store, l.id, loggedIn: true, deleted: last.deletedIds) == TxnSyncState.missing).length ?? 0;
    if (gone == 0) return const SizedBox.shrink();
    return Align(
      alignment: Alignment.centerLeft,
      child: TextButton.icon(
        onPressed: c.saving ? null : () => _recover(context),
        icon: const Icon(Icons.restore_rounded),
        label: Text('Đưa $gone khoản đó lại vào nháp'),
      ),
    );
  }
}
