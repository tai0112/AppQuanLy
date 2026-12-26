import 'dart:async';

import 'package:animations/animations.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter_animate/flutter_animate.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../core/app_style.dart';
import '../core/motion.dart';
import '../core/theme.dart';
import '../core/ui.dart';
import '../data/local_store.dart';
import '../data/logic.dart';
import '../data/models.dart';
import '../data/quick_entry/entry_draft.dart';
import '../data/quick_entry/quick_entry_controller.dart';
import '../data/quick_entry/quick_entry_repo.dart';
import '../data/quick_entry/quick_prefs.dart';
import '../data/quick_entry/voice_input.dart';
import '../data/session.dart';
import '../providers.dart';
import 'quick_entry_preview.dart';
import 'quick_entry_voice.dart';
import 'registry.dart' show HomeLayout;
import 'transactions.dart' show TransactionEditPage;

/// Một bản nháp cho cả app: mọi màn Nhập nhanh đang mở (kể cả hai màn chồng nhau, lượt giữ để nói) dùng CHUNG một bộ điều khiển, nên không
/// màn nào ghi đè nháp của màn kia. Màn cuối đóng thì bộ điều khiển được bỏ, chỉ giữ lịch sử hoàn tác của đúng bản nháp đó trong phiên.
class QuickDraftHub {
  QuickDraftHub(this.store, this._finance);
  final LocalStore store;
  final Finance Function() _finance;

  QuickEntryController? _c;
  final _uses = <QuickEntryController, int>{};
  bool _quiet = false;
  QuickEntryController? _last;

  /// Lấy bộ điều khiển, trả lại bằng [detach]. [day]: ngày đang chọn ở lịch, chỉ áp khi nháp chưa có câu gõ.
  QuickEntryController attach({DraftPlace? place, DateTime? day}) {
    final now = _c;
    if (now != null && now.sessionValid) {
      _uses[now] = _uses[now]! + 1;
      if (place != null) now.setPlace(place);
      if (now.draft.text.trim().isEmpty) now.setDay(day);
      return now;
    }
    final c = QuickEntryController(
      store: store,
      userId: () => services.session.userId,
      finance: () => _quiet ? Finance(store) : _finance(),
      place: place,
      day: day,
    );
    if (_last case final old?) c.keepHistoryOf(old);
    _last = null;
    _c = c;
    _uses[c] = 1;
    return c;
  }

  /// [flush]: việc cuối của màn (đưa câu đang gõ vào nháp), chạy khi cây giao diện đang gỡ nên không đọc provider.
  void detach(QuickEntryController c, {void Function()? flush}) {
    _quiet = true;
    try {
      flush?.call();
    } finally {
      _quiet = false;
    }
    final left = (_uses[c] ?? 1) - 1;
    if (left > 0) {
      _uses[c] = left;
      scheduleMicrotask(() => _uses.containsKey(c) ? c.renew() : null); // lượt vừa lưu xong: màn còn lại có nháp mới
      return;
    }
    _uses.remove(c);
    if (identical(c, _c)) {
      _c = null;
      _last = c;
    }
    c.dispose();
  }
}

final quickDraftHubProvider = Provider<QuickDraftHub>((ref) => QuickDraftHub(ref.read(storeProvider), () => ref.read(financeProvider)));

/// Nơi mở Nhập nhanh: quyết định khung mặc định (Tổng quan toàn màn hình, nơi khác bảng gọn).
enum QuickFrom { home, fab, transactions, form, widget }

QuickPrefs quickPrefsOf(LocalStore s) => QuickPrefs.of(s, services.session.userId);

/// `extra` của `/tx/quick`. Khung được chốt lúc mở, đổi cài đặt khi màn đang mở không làm màn đổi kiểu.
Map<String, dynamic> quickExtra(LocalStore s, QuickFrom from, {QuickEntryMode mode = QuickEntryMode.normal, DateTime? day, DraftVoiceTarget? target}) => {
  'mode': mode.name,
  'day': ?day,
  'target': ?target,
  'compact': switch (quickPrefsOf(s).sheet) {
    QuickSheetMode.auto => from != QuickFrom.home,
    QuickSheetMode.compact => true,
    QuickSheetMode.full => false,
  },
};

Future<void> openQuickEntry(BuildContext context, QuickFrom from, {QuickEntryMode mode = QuickEntryMode.normal, DateTime? day}) async {
  final s = ProviderScope.containerOf(context, listen: false).read(storeProvider);
  await context.push(
    '/tx/quick',
    extra: quickExtra(s, from, mode: mode, day: day),
  );
}

/// Một lần giữ nút: [release] khi thả, [cancel] khi kéo trái hoặc cử chỉ bị ngắt.
abstract interface class HoldAction {
  void release();
  void cancel();
}

/// Một lần giữ nút để nói: nghe trong lúc giữ, thả là dừng rồi mở màn duyệt; kéo trái hoặc cử chỉ bị ngắt là hủy.
/// Không mở màn mới trong lúc còn giữ (mở màn làm Flutter hủy cử chỉ); trạng thái micro hiện ở một lớp phủ.
class HoldTalk implements HoldAction {
  HoldTalk._(this._context, this._store, this._voice, this._hub, this._from, this._day);
  final BuildContext _context;
  final LocalStore _store;
  final VoiceInput _voice;
  final QuickDraftHub _hub;
  final QuickFrom _from;
  final DateTime? _day;
  late final QuickEntryController _c;
  late final DraftVoiceTarget _target;
  OverlayEntry? _entry;
  bool _over = false;

  /// null = không nghe lượt này (đang bận, chưa dùng micro lần nào, giọng nói tắt).
  static HoldTalk? start(BuildContext context, QuickFrom from, {DateTime? day}) {
    final box = ProviderScope.containerOf(context, listen: false);
    final store = box.read(storeProvider), session = box.read(sessionProvider), voice = box.read(voiceInputProvider);
    if (!voiceEnabled(store, session, voice.engine)) return null;
    if (voice.busy || voice.undecided) {
      showToast(context, voice.busy ? 'Đang có một lượt nghe khác' : 'Còn đoạn nói chưa quyết định ở màn Nhập nhanh trước', error: true);
      return null;
    }
    final prefs = quickPrefsOf(store);
    if (prefs.haptics) unawaited(Haptic.mediumImpact());
    // Lần đầu: hộp thoại xin quyền sẽ cướp mất cử chỉ giữ, nên dùng cách chạm để nói, chạm để dừng.
    if (!QuickEntryRepo(store, QuickEntryRepo.ownerOf(session.userId)).voiceIntroSeen) {
      unawaited(openQuickEntry(context, from, mode: QuickEntryMode.voiceReady, day: day));
      return null;
    }
    final h = HoldTalk._(context, store, voice, box.read(quickDraftHubProvider), from, day);
    h._begin(session);
    return h;
  }

  void _begin(Session session) {
    FocusManager.instance.primaryFocus?.unfocus();
    _c = _hub.attach(day: _day);
    _target = DraftVoiceTarget(_c, allowed: () => voiceEnabled(_store, session, _voice.engine), day: () => _day, commands: () => quickPrefsOf(_store).commands);
    final entry = _entry = OverlayEntry(
      builder: (_) => _HoldPanel(voice: _voice, target: _target, f: _c.finance, hide: HomeLayout.of(_store).hideMoney),
    );
    Overlay.of(_context, rootOverlay: true).insert(entry);
    unawaited(_voice.start(_target, hold: true));
  }

  @override
  void release() {
    if (_over) return;
    // Thả trước khi micro mở: không có lượt nói nào. Vé bị hủy trước khi micro kịp mở, nên cũng không mở trễ.
    if (_voice.phase == VoicePhase.starting) {
      cancel(why: 'Thả hơi sớm, micro chưa kịp mở. Giữ tới khi thấy “Đang nghe”.');
      return;
    }
    if (!_voice.isFor(_target)) {
      _end();
      return;
    }
    if (_voice.phase == VoicePhase.listening) unawaited(_voice.stop());
    if (!_context.mounted) return cancel();
    _over = true;
    _entry?.remove();
    // Màn duyệt nhận luôn nơi nhận và phần giữ nháp của lượt này (trả lại khi màn đóng).
    unawaited(
      _context.push(
        '/tx/quick',
        extra: quickExtra(_store, _from, day: _day, target: _target),
      ),
    );
  }

  @override
  void cancel({String why = 'Đã hủy lượt nói'}) {
    if (_over) return;
    _end();
    if (_context.mounted) showToast(_context, why);
  }

  void _end() {
    _over = true;
    _entry?.remove();
    unawaited(_voice.release(_target));
    _hub.detach(_c);
  }
}

/// Lớp phủ trong lúc giữ để nói. Không nhận chạm.
class _HoldPanel extends StatelessWidget {
  const _HoldPanel({required this.voice, required this.target, required this.f, required this.hide});
  final VoiceInput voice;
  final DraftVoiceTarget target;
  final Finance f;
  final bool hide;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Positioned.fill(
      child: IgnorePointer(
        child: ColoredBox(
          color: Colors.black.withValues(alpha: 0.32),
          child: SafeArea(
            minimum: const EdgeInsets.fromLTRB(16, 16, 16, 120),
            child: Align(
              alignment: Alignment.bottomCenter,
              child: Material(
                key: const ValueKey('hold-panel'),
                color: scheme.surfaceContainerHigh,
                elevation: 6,
                borderRadius: BorderRadius.circular(22),
                child: Padding(
                  padding: const EdgeInsets.all(18),
                  child: ListenableBuilder(
                    listenable: voice,
                    builder: (context, _) {
                      final (icon, title, body) = switch (voice.phase) {
                        VoicePhase.starting => (Icons.hourglass_top_rounded, 'Đang mở micro…', 'Giữ tới khi thấy “Đang nghe”.'),
                        VoicePhase.listening => (Icons.mic_rounded, 'Đang nghe…', voice.partial.isEmpty ? 'Ví dụ: “Ăn phở ba mươi lăm nghìn”' : voice.partial),
                        VoicePhase.finishing => (Icons.hourglass_bottom_rounded, 'Đã dừng, chờ kết quả…', voice.partial),
                        VoicePhase.idle =>
                          voice.issue != null
                              ? (Icons.mic_off_rounded, voice.issue!.title, voice.issue!.hint)
                              : (Icons.check_circle_rounded, 'Đã nghe xong', 'Thả tay để xem lại.'),
                      };
                      return Column(
                        mainAxisSize: MainAxisSize.min,
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Row(
                            children: [
                              Icon(icon, color: voice.phase == VoicePhase.listening ? scheme.error : scheme.primary, size: 28),
                              const SizedBox(width: 12),
                              Expanded(
                                child: Semantics(
                                  liveRegion: true,
                                  child: Text(title, style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w800)),
                                ),
                              ),
                            ],
                          ),
                          if (body.isNotEmpty) ...[
                            const SizedBox(height: 8),
                            Text(body, maxLines: 5, overflow: TextOverflow.ellipsis, style: const TextStyle(height: 1.4)),
                          ],
                          if (voice.busy && target.turn != null && !target.turn!.command && target.turn!.lines.isNotEmpty)
                            SpokenTotals(lines: target.turn!.lines, f: f, hide: hide),
                          const SizedBox(height: 10),
                          Text('Thả để dừng · Kéo sang trái để hủy', style: TextStyle(fontSize: 13, color: scheme.onSurfaceVariant)),
                        ],
                      );
                    },
                  ),
                ),
              ),
            ).fx().fadeIn(duration: 220.ms).slideY(begin: 0.08, end: 0, duration: 320.ms, curve: Curves.easeOutCubic),
          ),
        ),
      ),
    );
  }
}

/// Thêm thao tác giữ để nói (và vuốt lên) cho một nút; chạm vẫn do nút tự xử lý. Giữ thắng thì chạm không chạy.
class HoldToTalk extends StatefulWidget {
  const HoldToTalk({super.key, required this.child, required this.from, this.hold = true, this.day, this.onSwipeUp, this.begin});
  final Widget child;
  final QuickFrom from;
  final bool hold;
  final DateTime? Function()? day;
  final VoidCallback? onSwipeUp;

  /// Cách bắt đầu riêng của màn (mặc định [HoldTalk.start]).
  final HoldAction? Function()? begin;

  /// Kéo trái quá mức này là hủy.
  static const cancelAt = 80.0;

  @override
  State<HoldToTalk> createState() => _HoldToTalkState();
}

class _HoldToTalkState extends State<HoldToTalk> {
  HoldAction? _talk;
  double _up = 0;

  @override
  void dispose() {
    final t = _talk;
    if (t != null) scheduleMicrotask(t.cancel); // nút biến mất giữa lúc giữ
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (!widget.hold && widget.onSwipeUp == null) return widget.child;
    return RawGestureDetector(
      excludeFromSemantics: true, // trình đọc màn hình không giữ tay được: dùng chạm để nói, chạm để dừng
      gestures: {
        if (widget.hold)
          LongPressGestureRecognizer: GestureRecognizerFactoryWithHandlers<LongPressGestureRecognizer>(
            () => LongPressGestureRecognizer(duration: const Duration(milliseconds: 350)),
            (r) => r
              ..onLongPressStart = ((_) => _talk = widget.begin == null ? HoldTalk.start(context, widget.from, day: widget.day?.call()) : widget.begin!())
              ..onLongPressMoveUpdate = ((d) {
                if (d.offsetFromOrigin.dx > -HoldToTalk.cancelAt) return;
                _talk?.cancel();
                _talk = null;
              })
              ..onLongPressEnd = ((_) {
                _talk?.release();
                _talk = null;
              })
              ..onLongPressCancel = () {
                _talk?.cancel();
                _talk = null;
              },
          ),
        if (widget.onSwipeUp case final open?)
          VerticalDragGestureRecognizer: GestureRecognizerFactoryWithHandlers<VerticalDragGestureRecognizer>(
            VerticalDragGestureRecognizer.new,
            (r) => r
              ..onStart = ((_) => _up = 0)
              ..onUpdate = ((d) => _up -= d.delta.dy)
              ..onEnd = ((d) => _up > 36 || (d.primaryVelocity ?? 0) < -500 ? open() : null),
          ),
      },
      child: widget.child,
    );
  }
}

/// Nút micro nhỏ đặt cạnh nút thêm. Chạm: mở màn duyệt và nghe. Giữ để nói nếu người dùng bật.
class QuickMicButton extends ConsumerWidget {
  const QuickMicButton({super.key, required this.from, this.day, this.size = 48});
  final QuickFrom from;
  final DateTime? Function()? day;
  final double size;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final hold = ref.watch(storeProvider.select((s) => quickPrefsOf(s).holdToTalk));
    return HoldToTalk(
      from: from,
      hold: hold,
      day: day,
      child: IconButton.filledTonal(
        key: const ValueKey('tx-quick-mic'),
        tooltip: 'Nói để nhập khoản thu chi',
        style: IconButton.styleFrom(fixedSize: Size.square(size)),
        onPressed: () => openQuickEntry(context, from, mode: QuickEntryMode.listen, day: day?.call()),
        icon: const Icon(Icons.mic_rounded),
      ),
    );
  }
}

/// Có hiện nút micro ở danh sách và lịch giao dịch không.
bool txMicShown(WidgetRef ref) {
  final session = ref.watch(sessionProvider);
  final engine = ref.watch(speechEngineProvider);
  return ref.watch(storeProvider.select((s) => voiceEnabled(s, session, engine) && quickPrefsOf(s).voiceTx));
}

/// Nút + của Tổng quan và Giao dịch. Mặc định như trước (mở form). Người dùng chọn thì chạm mở Nhập nhanh, giữ để nói, vuốt lên mở danh
/// sách cách nhập.
class QuickAddFab extends ConsumerWidget {
  const QuickAddFab({super.key, this.day, this.mic = false, this.size = 60, this.radius = 12});
  final double size, radius;
  final DateTime? Function()? day;

  /// Kèm nút micro bên cạnh (màn Giao dịch, khi người dùng bật).
  final bool mic;

  Map<String, dynamic> get _preset => {'date': ?day?.call()};

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final session = ref.watch(sessionProvider);
    final engine = ref.watch(speechEngineProvider);
    final (quick, hold, swipe) = ref.watch(
      storeProvider.select((s) {
        final p = quickPrefsOf(s), on = QuickEntryRepo.enabled(s);
        return (on && p.fabQuick, on && p.fabHold && voiceEnabled(s, session, engine), on && p.fabSwipe);
      }),
    );
    final scheme = Theme.of(context).colorScheme;
    // animations 3.x dùng Material của gói material_ui → InkWell cần một Material của Flutter ngay trên nó
    Widget face(VoidCallback open) => Material(
      type: MaterialType.transparency,
      child: InkWell(
        onTap: () {
          Haptic.mediumImpact();
          open();
        },
        child: Semantics(
          button: true,
          label: quick ? 'Nhập nhanh' : 'Thêm giao dịch',
          child: SizedBox.square(
            dimension: size,
            child: Icon(Icons.add_rounded, size: 30, color: scheme.onPrimary),
          ),
        ),
      ),
    );
    final shape = RoundedRectangleBorder(borderRadius: BorderRadius.circular(radius));
    final add = HoldToTalk(
      from: QuickFrom.fab,
      hold: hold,
      day: day,
      onSwipeUp: swipe ? () => _methods(context, voice: voiceEnabled(ref.read(storeProvider), session, engine)) : null,
      child: quick
          ? Material(
              key: const ValueKey('fab-quick'),
              color: scheme.primary,
              elevation: 4,
              shape: shape,
              clipBehavior: Clip.antiAlias,
              child: face(() => openQuickEntry(context, QuickFrom.fab, day: day?.call())),
            )
          // Kiểu ghi rõ, không để suy luận thành `Never` (xem OpenCard)
          : OpenContainer<Object?>(
              transitionDuration: const Duration(milliseconds: 520),
              transitionType: ContainerTransitionType.fadeThrough,
              closedShape: shape,
              closedColor: scheme.primary,
              middleColor: scheme.primary,
              openColor: AppStyleTokens.solidOf(context),
              closedElevation: 4,
              openElevation: 0,
              openBuilder: (_, _) => TransactionEditPage(type: 1, preset: _preset),
              closedBuilder: (_, open) => face(open),
            ),
    );
    if (!mic || !txMicShown(ref)) return add;
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        QuickMicButton(from: QuickFrom.transactions, day: day),
        const SizedBox(width: 10),
        add,
      ],
    );
  }

  Future<void> _methods(BuildContext context, {required bool voice}) async {
    final pick = await showModalBottomSheet<String>(
      context: context,
      showDragHandle: true,
      isScrollControlled: true,
      sheetAnimationStyle: kSheetAnim,
      builder: (ctx) => SafeArea(
        child: SingleChildScrollView(
          padding: const EdgeInsets.fromLTRB(12, 0, 12, 12),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              for (final (id, icon, label) in [
                ('text', Icons.keyboard_rounded, 'Gõ nhanh nhiều khoản'),
                if (voice) ('voice', Icons.mic_rounded, 'Nói để nhập'),
                ('expense', Icons.north_east_rounded, 'Khoản chi'),
                ('income', Icons.south_west_rounded, 'Khoản thu'),
                ('transfer', Icons.swap_horiz_rounded, 'Chuyển tiền'),
                ('camera', Icons.photo_camera_rounded, 'Chụp đơn'),
              ])
                ListTile(key: ValueKey('method-$id'), leading: Icon(icon), title: Text(label), onTap: () => Navigator.pop(ctx, id)),
            ],
          ),
        ),
      ),
    );
    if (pick == null || !context.mounted) return;
    void form(int type, [Map<String, dynamic> more = const {}]) => context.push('/tx/edit', extra: {'type': type, ..._preset, ...more});
    switch (pick) {
      case 'text':
        unawaited(openQuickEntry(context, QuickFrom.fab, mode: QuickEntryMode.text, day: day?.call()));
      case 'voice':
        unawaited(openQuickEntry(context, QuickFrom.fab, mode: QuickEntryMode.listen, day: day?.call()));
      case 'expense':
        form(TxType.expense);
      case 'income':
        form(TxType.income);
      case 'transfer':
        form(TxType.transfer);
      case 'camera':
        form(TxType.expense, {'camera': true});
    }
  }
}
