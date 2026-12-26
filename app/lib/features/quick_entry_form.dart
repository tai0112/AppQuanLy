import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../core/format.dart';
import '../core/motion.dart';
import '../core/theme.dart' show kSheetAnim;
import '../core/ui.dart';
import '../data/local_store.dart';
import '../data/logic.dart';
import '../data/models.dart';
import '../data/quick_entry/entry_draft.dart';
import '../data/quick_entry/quick_entry_controller.dart';
import '../data/quick_entry/quick_entry_repo.dart';
import '../data/quick_entry/quick_parser.dart';
import '../data/quick_entry/spoken_turn.dart';
import '../data/quick_entry/voice_input.dart';
import '../providers.dart';
import 'quick_entry_open.dart';
import 'quick_entry_preview.dart';
import 'quick_entry_voice.dart';
import 'registry.dart' show HomeLayout;

/// Những gì MỘT khoản nói ra thật sự nhắc tới. Trường không nhắc thì null: form không bị ghi giá trị mặc định của bộ phân tích.
class SpokenFields {
  const SpokenFields({this.type, this.amount, this.currency = 'VND', this.categoryId, this.accountId, this.toAccountId, this.at, this.note = ''});
  final int? type;
  final double? amount;
  final String currency;
  final String? categoryId, accountId, toAccountId;
  final DateTime? at;
  final String note;

  /// [l] phải được phân tích với ngữ cảnh KHÔNG có ví mặc định ([spokenForForm]) để biết ví có được nhắc hay không.
  factory SpokenFields.of(DraftLine l, DateTime now) => SpokenFields(
    type: l.type != TxType.expense || l.categoryId != null ? l.type : null,
    amount: l.amount,
    currency: l.currency,
    categoryId: l.categoryId,
    accountId: l.accountId,
    toAccountId: l.toAccountId,
    at: l.timeApprox || l.at != now ? l.at : null,
    note: l.note,
  );
}

/// Phân tích một câu nói cho form giao dịch.
QuickParse spokenForForm(String text, Finance f, QuickEntryRepo repo, DateTime now) => parseSpokenEntry(text, quickContextOf(f, repo, now).bare, newId: newId);

/// Một trường form nhận từ lời nói. [clash]: người dùng đã nhập giá trị khác, phải hỏi trước khi thay.
class FormChange {
  const FormChange(this.label, this.from, this.to, this.apply, {required this.clash});
  final String label, from, to;
  final VoidCallback apply;
  final bool clash;
}

/// Cầu nối giữa form giao dịch và lượt nói. Form giữ dữ liệu, lớp này lo nghe, phân tích và hỏi.
class FormVoice implements VoiceTarget, VoicePreviewing {
  FormVoice({required this.store, required this.voice, required this.saved, required this.day, required this.onLine})
    : repo = _repo(store),
      _epoch = store.epoch;

  static QuickEntryRepo _repo(LocalStore s) => QuickEntryRepo(s, QuickEntryRepo.ownerOf(services.session.userId));

  final LocalStore store;
  final VoiceInput voice;
  final QuickEntryRepo repo;
  final int _epoch;

  /// Đang sửa giao dịch đã lưu: không tách thành nhiều khoản.
  final bool saved;

  /// Ngày người dùng đã chọn trên form (cho các khoản chuyển sang nháp mà không nhắc ngày).
  final DateTime? Function() day;

  /// Đưa một khoản vào form.
  final Future<void> Function(BuildContext context, DraftLine line, DateTime now) onLine;

  /// Trạng thái của form còn hiện (đặt bởi [FormVoicePanel]).
  BuildContext? _context;

  bool get enabled => voiceEnabled(store, services.session, voice.engine) && quickPrefsOf(store).voiceForm;

  @override
  bool get alive => _context?.mounted == true && store.epoch == _epoch && repo.owner == QuickEntryRepo.ownerOf(services.session.userId) && enabled;
  @override
  String get owner => repo.owner;
  @override
  String get draftId => 'form-${identityHashCode(this)}';

  /// Form tự hỏi khi trường đã có giá trị khác, nên sửa form trong lúc nghe không cần dừng lượt nói.
  @override
  int get revision => 0;

  /// Phần tạm tính nằm riêng ở đây: các ô của form chỉ đổi khi có kết quả cuối, nên Hủy là form còn nguyên.
  SpokenTurn? _turn;
  QuickContext? _bare;
  @override
  SpokenTurn? get turn => _turn;
  @override
  void beginTurn() {
    _turn = SpokenTurn();
    _bare = null;
  }

  @override
  void hear(String text) {
    final c = _bare ??= quickContextOf(Finance(store), repo, DateTime.now()).bare;
    final r = parseSpokenEntry(text, c, newId: newId);
    if (r.error == null) _turn?.update(r.lines);
  }

  @override
  VoiceAddResult add(String text) {
    // Cùng mốc giờ với phần tạm tính, để "không nhắc ngày" vẫn nhận ra được ở dòng người dùng đã sửa.
    final now = _bare?.now ?? DateTime.now();
    final r = spokenForForm(text, Finance(store), repo, now);
    if (r.error != null) return VoiceAddResult.refused(r.error!);
    final t = _turn ?? SpokenTurn();
    if (r.lines.isEmpty && t.lines.isEmpty) return const VoiceAddResult.refused('Chưa nghe ra khoản nào — nói lại hoặc nhập tay');
    t.update(r.lines, last: true);
    _turn = null;
    if (t.lines.isEmpty) return const VoiceAddResult.added(0, ''); // đã xoá hết trong lúc nghe
    WidgetsBinding.instance.addPostFrameCallback((_) => unawaited(_take(text, t, now)));
    WidgetsBinding.instance.scheduleFrame();
    return VoiceAddResult.added(t.lines.length, '');
  }

  /// Đang nghe hoặc còn đoạn chưa quyết định: chưa lưu form, để không ghi thiếu phần vừa nói.
  bool get pending => voice.isFor(this) && (voice.busy || voice.offer != null);

  Future<void> speak(BuildContext context, {bool hold = false}) async {
    if (voice.busy || !alive) return;
    if (voice.undecided) {
      showToast(context, 'Chọn dùng hoặc bỏ đoạn vừa nói trước khi nói tiếp', error: true);
      return;
    }
    FocusManager.instance.primaryFocus?.unfocus();
    if (!repo.voiceIntroSeen) {
      if (!await showVoiceIntro(context) || !context.mounted) return;
      repo.markVoiceIntroSeen();
    }
    if (quickPrefsOf(store).haptics) unawaited(Haptic.selectionClick());
    await voice.start(this, hold: hold);
  }

  Future<void> _take(String text, SpokenTurn turn, DateTime now) async {
    if (voice.isFor(this)) voice.dismiss();
    final context = _context;
    if (context == null || !context.mounted) return;
    if (turn.lines.length == 1) return onLine(context, turn.lines.single, now);
    final waiting = repo.pendingCount();
    final pick = await showModalBottomSheet<Object>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      sheetAnimationStyle: kSheetAnim,
      builder: (_) => _ManySheet(store: store, turn: turn, waiting: waiting, saved: saved),
    );
    if (pick == null || !context.mounted) return;
    // Hai đường loại trừ nhau: một khoản vào form, HOẶC cả câu sang nháp. Không bao giờ vừa vào form vừa vào nháp.
    if (pick is DraftLine) return onLine(context, pick, now);
    final hub = ProviderScope.containerOf(context, listen: false).read(quickDraftHubProvider);
    final c = hub.attach();
    try {
      final r = c.addSpoken(text, day: day(), turn: turn);
      if (r.error != null) {
        showToast(context, r.error!, error: true);
        return;
      }
      await context.push('/tx/quick', extra: quickExtra(store, QuickFrom.form, day: day()));
    } finally {
      hub.detach(c);
    }
  }

  void dispose() {
    _context = null;
    unawaited(voice.release(this));
  }
}

/// Nút micro cạnh số tiền của form.
class FormMicButton extends ConsumerWidget {
  const FormMicButton({super.key, required this.voice});
  final FormVoice voice;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final (on, hold) = ref.watch(storeProvider.select((s) => (voice.enabled, quickPrefsOf(s).holdToTalk)));
    if (!on) return const SizedBox.shrink();
    return ListenableBuilder(
      listenable: voice.voice,
      builder: (context, _) => HoldToTalk(
        from: QuickFrom.form,
        hold: hold,
        begin: () {
          if (!voice.repo.voiceIntroSeen || voice.voice.busy) return null; // lần đầu: chạm để nói, chạm để dừng
          unawaited(voice.speak(context, hold: true));
          return _FormHold(voice.voice);
        },
        child: IconButton(
          key: const ValueKey('form-mic'),
          tooltip: 'Nói để điền giao dịch',
          style: IconButton.styleFrom(fixedSize: const Size.square(48), backgroundColor: Colors.white.withValues(alpha: 0.2), foregroundColor: Colors.white),
          onPressed: voice.voice.busy ? null : () => voice.speak(context),
          icon: const Icon(Icons.mic_rounded, color: Colors.white),
        ),
      ),
    );
  }
}

class _FormHold implements HoldAction {
  const _FormHold(this.voice);
  final VoiceInput voice;
  @override
  void release() => unawaited(voice.stop());
  @override
  void cancel() => unawaited(voice.cancel());
}

/// Trạng thái lượt nói, ngay dưới thẻ số tiền.
class FormVoicePanel extends StatefulWidget {
  const FormVoicePanel({super.key, required this.voice});
  final FormVoice voice;

  @override
  State<FormVoicePanel> createState() => _FormVoicePanelState();
}

class _FormVoicePanelState extends State<FormVoicePanel> {
  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    widget.voice._context = context;
    // Màn khác che lên: không nghe khi người dùng không thấy trạng thái micro.
    final v = widget.voice.voice;
    if (ModalRoute.of(context)?.isCurrent == false && v.isFor(widget.voice) && (v.phase == VoicePhase.starting || v.phase == VoicePhase.listening)) {
      scheduleMicrotask(() => v.cancel(because: VoiceIssue.interrupted));
    }
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: widget.voice.voice,
    builder: (context, _) {
      final v = widget.voice.voice;
      return AnimatedSize(
        duration: Motion.d(context, const Duration(milliseconds: 280)),
        curve: Curves.easeOutCubic,
        alignment: Alignment.topCenter,
        child: v.isFor(widget.voice) && v.added == null
            ? VoicePanel(
                voice: v,
                onRetry: () => widget.voice.speak(context),
                onUndo: (_) {},
                preview: switch (widget.voice.turn) {
                  final t? => SpokenPreview(key: ObjectKey(t), turn: t, f: Finance(widget.voice.store), hide: HomeLayout.of(widget.voice.store).hideMoney),
                  null => null,
                },
              )
            : const SizedBox(width: double.infinity),
      );
    },
  );
}

/// Câu có nhiều khoản: chọn MỘT khoản cho form, hoặc chuyển cả câu sang nháp. Bỏ bớt, sửa số tiền ngay tại đây.
class _ManySheet extends StatelessWidget {
  const _ManySheet({required this.store, required this.turn, required this.waiting, required this.saved});
  final LocalStore store;
  final SpokenTurn turn;
  final int waiting;
  final bool saved;

  @override
  Widget build(BuildContext context) {
    final f = Finance(store);
    final hide = HomeLayout.of(store).hideMoney;
    final scheme = Theme.of(context).colorScheme;
    return ListenableBuilder(
      listenable: turn,
      builder: (context, _) {
        final n = turn.lines.length;
        return SafeArea(
          child: SingleChildScrollView(
            padding: EdgeInsets.fromLTRB(20, 0, 20, 16 + MediaQuery.viewInsetsOf(context).bottom),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              mainAxisSize: MainAxisSize.min,
              children: [
                FormSheetHeader(title: 'Nghe được $n khoản', icon: Icons.graphic_eq_rounded),
                Text(
                  saved
                      ? 'Bạn đang sửa một giao dịch đã lưu nên chỉ chọn được một khoản.'
                      : 'Chọn một khoản để điền vào form, hoặc chuyển cả câu sang nháp Nhập nhanh.',
                  style: TextStyle(color: scheme.onSurfaceVariant, height: 1.4),
                ),
                const SizedBox(height: 8),
                SpokenPreview(turn: turn, f: f, hide: hide, tentative: false, onPick: (l) => Navigator.pop<Object>(context, l)),
                if (!saved && n > 0) ...[
                  const SizedBox(height: 8),
                  FilledButton.icon(
                    key: const ValueKey('many-draft'),
                    onPressed: () => Navigator.pop<Object>(context, true),
                    icon: const Icon(Icons.playlist_add_check_rounded),
                    label: Text(waiting > 0 ? 'Nối vào nháp đang có $waiting khoản' : 'Chuyển cả $n khoản sang nháp'),
                  ),
                  const SizedBox(height: 6),
                  Text(
                    'Form này vẫn giữ nguyên bên dưới, chưa lưu.',
                    textAlign: TextAlign.center,
                    style: TextStyle(fontSize: 12.5, color: scheme.onSurfaceVariant),
                  ),
                ],
                TextButton(onPressed: () => Navigator.pop(context), child: const Text('Quay lại')),
              ],
            ),
          ),
        );
      },
    );
  }
}

/// Số tiền nói tắt ("ba lăm"): hỏi lại, không tự đoán. null = để trống, nhập tay.
Future<double?> askSpokenAmount(BuildContext context, DraftLine l, Finance f) => showModalBottomSheet<double>(
  context: context,
  isScrollControlled: true,
  showDragHandle: true,
  sheetAnimationStyle: kSheetAnim,
  builder: (ctx) => SafeArea(
    child: SingleChildScrollView(
      padding: const EdgeInsets.fromLTRB(20, 0, 20, 16),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          FormSheetHeader(title: 'Số tiền là bao nhiêu?', icon: Icons.help_outline_rounded, subtitle: l.needs[DraftNeed.amount]),
          for (final v in l.amountChoices.take(4))
            Padding(
              padding: const EdgeInsets.only(bottom: 8),
              child: FilledButton.tonal(onPressed: () => Navigator.pop(ctx, v), child: Text(f.money(v, l.currency))),
            ),
          TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Để tôi nhập tay')),
        ],
      ),
    ),
  ),
);

/// Trường đã có giá trị khác: hiện cũ → mới, mặc định GIỮ cái cũ. Trả các thay đổi được chọn; null = đóng bảng (giữ hết).
Future<List<FormChange>?> askFormClashes(BuildContext context, List<FormChange> clashes) {
  final on = <int>{};
  return showModalBottomSheet<List<FormChange>>(
    context: context,
    isScrollControlled: true,
    showDragHandle: true,
    sheetAnimationStyle: kSheetAnim,
    builder: (ctx) => StatefulBuilder(
      builder: (ctx, set) => SafeArea(
        child: SingleChildScrollView(
          padding: const EdgeInsets.fromLTRB(20, 0, 20, 16),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              const FormSheetHeader(title: 'Thay giá trị đang có?', icon: Icons.compare_arrows_rounded, subtitle: 'Bật trường muốn dùng theo lời vừa nói'),
              for (final (i, c) in clashes.indexed)
                SwitchListTile(
                  key: ValueKey('clash-$i'),
                  contentPadding: EdgeInsets.zero,
                  value: on.contains(i),
                  onChanged: (v) => set(() => v ? on.add(i) : on.remove(i)),
                  title: Text(c.label),
                  subtitle: Text('${c.from} → ${c.to}'),
                ),
              const SizedBox(height: 8),
              FilledButton(
                key: const ValueKey('clash-apply'),
                onPressed: () => Navigator.pop(ctx, [for (final i in on) clashes[i]]),
                child: Text(on.isEmpty ? 'Giữ như cũ' : 'Thay ${on.length} trường'),
              ),
            ],
          ),
        ),
      ),
    ),
  );
}

String formDate(DateTime d) => Fmt.dateTime(d);
