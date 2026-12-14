// Cử chỉ nhanh trên bong bóng tin nhắn (chat cá nhân + nhóm):
//  • Vuốt sang phải để trả lời — phân xử bằng gesture arena của Flutter (kéo dọc → danh sách cuộn thắng), chỉ dịch
//    chuyển bong bóng đang kéo (AnimationController riêng, không setState cả phòng), qua ngưỡng rung một lần.
//  • Giữ ~300 ms mở thanh cảm xúc gắn sát tin: nhả tại chỗ → thanh vẫn mở để chạm; giữ rồi rê tới emoji, nhả → chọn;
//    rê vào rồi ra khỏi thanh, nhả → huỷ. Thanh là route trong suốt không lấy focus (bàn phím đang mở vẫn giữ),
//    Back / chạm ngoài đóng mà không đổi dữ liệu.
// Mọi thông số nằm ở [ChatGestures] để chỉnh một chỗ. Hiệu ứng chung của app (kSheetAnim) không đổi.
import 'dart:math' as math;

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';

import '../core/motion.dart';
import 'chat_actions.dart';

/// Thông số cử chỉ chat — điểm bắt đầu để thử trên máy thật.
abstract final class ChatGestures {
  /// Vuốt trả lời: đủ ngưỡng mới kích hoạt; kéo tối đa (có lực cản sau ngưỡng).
  static const swipeThreshold = 56.0;
  static const swipeMax = 80.0;

  /// Bỏ qua vuốt bắt đầu sát mép trái (cử chỉ quay lại của hệ thống / iOS).
  static const edgeGuard = 24.0;

  /// Bong bóng hồi vị sau khi thả.
  static const swipeSettle = Duration(milliseconds: 180);

  /// Giữ bao lâu thì mở thanh cảm xúc (mặc định Flutter 500 ms).
  static const holdDelay = Duration(milliseconds: 300);

  /// Thanh cảm xúc hiện / đóng.
  static const barIn = Duration(milliseconds: 120);
  static const barOut = Duration(milliseconds: 90);

  /// Phải rê xa điểm giữ ít nhất chừng này mới tính là đang chọn emoji (không tự chọn khi ngón tay đứng yên).
  static const hoverMinMove = 8.0;

  /// Ô chạm mỗi emoji (44–48 dp).
  static const emojiCell = 48.0;

  /// Chạm đúp thả tim — CHƯA bật (cần thử trên máy thật xem có làm chậm chạm đơn / chọn nhầm không).
  static const doubleTapHeart = false;
}

/// Bọc một bong bóng: vuốt phải để trả lời, giữ để mở thanh cảm xúc (hoặc menu đầy đủ nếu tin không thả cảm xúc được),
/// chuột phải → menu đầy đủ. Không chặn chạm vào liên kết / ảnh / trích dẫn bên trong.
class MessageGestures extends StatefulWidget {
  const MessageGestures({
    super.key,
    required this.child,
    required this.canReply,
    required this.onReply,
    required this.onMenu,
    required this.onHold,
    this.mine = false,
  });
  final Widget child;

  /// Tin đã gửi, chưa thu hồi → vuốt trả lời được.
  final bool canReply;
  final bool mine;
  final VoidCallback onReply;

  /// Menu đầy đủ (chuột phải, trợ năng, tin đang gửi / lỗi / thu hồi).
  final VoidCallback onMenu;

  /// Mở thanh cảm xúc gắn vào [anchor] (toạ độ màn hình). Trả về phiên để rê chọn; null → không mở thanh.
  final ReactionBarSession? Function(Rect anchor) onHold;

  @override
  State<MessageGestures> createState() => MessageGesturesState();
}

class MessageGesturesState extends State<MessageGestures> with SingleTickerProviderStateMixin {
  late final _drag = AnimationController(vsync: this, upperBound: ChatGestures.swipeMax);
  double _raw = 0;
  bool _active = false, _armed = false;
  ReactionBarSession? _session;

  @override
  void dispose() {
    _drag.dispose();
    super.dispose();
  }

  /// Khung bong bóng trên màn hình — neo thanh cảm xúc.
  Rect? get anchor {
    final box = context.findRenderObject();
    if (box is! RenderBox || !box.hasSize || !box.attached) return null;
    return box.localToGlobal(Offset.zero) & box.size;
  }

  /// Mở thanh cảm xúc ngay (chạm cụm cảm xúc dưới tin, không cần giữ).
  void openBar() {
    final a = anchor;
    if (a != null) widget.onHold(a);
  }

  static double _rubber(double x) =>
      x <= ChatGestures.swipeThreshold ? x : math.min(ChatGestures.swipeMax, ChatGestures.swipeThreshold + (x - ChatGestures.swipeThreshold) * 0.45);

  void _start(DragStartDetails d) {
    // Bắt đầu sát mép trái → nhường cho cử chỉ quay lại
    _active = widget.canReply && d.globalPosition.dx >= ChatGestures.edgeGuard;
    _raw = 0;
    _armed = false;
    if (_active) _drag.stop();
  }

  void _update(DragUpdateDetails d) {
    if (!_active) return;
    _raw += d.delta.dx;
    final v = _rubber(math.max(0, _raw));
    _drag.value = v;
    final armed = v >= ChatGestures.swipeThreshold;
    if (armed && !_armed) Haptic.lightImpact(); // rung một lần khi vừa đủ ngưỡng
    _armed = armed;
  }

  void _end([DragEndDetails? _]) {
    final fire = _active && _armed;
    _active = false;
    _armed = false;
    if (fire) widget.onReply(); // trích dẫn + focus ngay lúc nhả, bong bóng hồi vị song song
    _settle();
  }

  void _settle() {
    if (_drag.value == 0) return;
    final ms = Motion.of(context) ? 0 : ChatGestures.swipeSettle.inMilliseconds;
    if (ms == 0) {
      _drag.value = 0;
    } else {
      _drag.animateTo(
        0,
        duration: Duration(milliseconds: ms),
        curve: Curves.easeOutCubic,
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final gestures = <Type, GestureRecognizerFactory>{
      if (widget.canReply)
        HorizontalDragGestureRecognizer: GestureRecognizerFactoryWithHandlers<HorizontalDragGestureRecognizer>(
          () => HorizontalDragGestureRecognizer(debugOwner: this)..dragStartBehavior = DragStartBehavior.down, // ngưỡng tính từ điểm chạm
          (r) => r
            ..onStart = _start
            ..onUpdate = _update
            ..onEnd = _end
            ..onCancel = _end,
        ),
      LongPressGestureRecognizer: GestureRecognizerFactoryWithHandlers<LongPressGestureRecognizer>(
        () => LongPressGestureRecognizer(duration: ChatGestures.holdDelay, debugOwner: this),
        (r) => r
          ..onLongPressStart = (d) {
            final a = anchor;
            _session = a == null ? null : widget.onHold(a);
            _session?.begin(d.globalPosition);
          }
          ..onLongPressMoveUpdate = (d) {
            _session?.hover(d.globalPosition);
          }
          ..onLongPressEnd = (d) {
            _session?.release(d.globalPosition);
            _session = null;
          },
      ),
      TapGestureRecognizer: GestureRecognizerFactoryWithHandlers<TapGestureRecognizer>(
        () => TapGestureRecognizer(debugOwner: this),
        (r) => r.onSecondaryTap = widget.onMenu, // chuột phải trên web / desktop
      ),
    };
    return RawGestureDetector(
      gestures: gestures,
      child: AnimatedBuilder(
        animation: _drag,
        child: widget.child,
        builder: (context, child) {
          final v = _drag.value;
          if (v == 0) return child!;
          final p = (v / ChatGestures.swipeThreshold).clamp(0.0, 1.0);
          return Stack(
            clipBehavior: Clip.none,
            alignment: Alignment.centerLeft,
            children: [
              Positioned(
                left: -6,
                child: Opacity(
                  opacity: p,
                  child: Transform.scale(
                    scale: 0.6 + 0.4 * p,
                    child: Container(
                      width: 32,
                      height: 32,
                      decoration: BoxDecoration(shape: BoxShape.circle, color: p >= 1 ? scheme.primary : scheme.surfaceContainerHighest),
                      child: Icon(Icons.reply_rounded, size: 18, color: p >= 1 ? scheme.onPrimary : scheme.onSurfaceVariant),
                    ),
                  ),
                ),
              ),
              Transform.translate(offset: Offset(v, 0), child: child),
            ],
          );
        },
      ),
    );
  }
}

// ───────────────────────────────────────────── Thanh cảm xúc

/// Phiên một lần mở thanh cảm xúc: nhận vị trí ngón tay khi đang giữ để rê chọn.
/// Thanh là OverlayEntry (không phải route): push route khiến Navigator huỷ con trỏ đang giữ → không rê chọn được;
/// overlay cũng không đổi focus nên bàn phím đang mở vẫn giữ. Back do trang chủ quản xử lý qua [open].
class ReactionBarSession {
  ReactionBarSession._();
  final hovered = ValueNotifier<int?>(null);

  /// true khi thanh đang mở — trang dùng để chặn Back (Back chỉ đóng thanh).
  final open = ValueNotifier<bool>(true);
  final keys = List.generate(messageReactions.length, (_) => GlobalKey());
  Offset? _origin;
  bool _engaged = false, _left = false, _done = false;
  OverlayEntry? _entry;
  _BarHostState? _host;
  void Function(int index)? _pick;

  bool get isOpen => !_done;

  void begin(Offset g) => _origin = g;

  /// Ngón tay đang giữ di chuyển (toạ độ màn hình).
  void hover(Offset g) {
    if (_done) return;
    if (!_engaged) {
      if (_origin != null && (g - _origin!).distance < ChatGestures.hoverMinMove) return;
      _engaged = true;
    }
    final i = _hit(g);
    if (i == hovered.value) return;
    if (i != null) Haptic.selectionClick();
    if (i == null && hovered.value != null) _left = true;
    hovered.value = i;
  }

  /// Nhả ngón: đang ở trên emoji → chọn; đã rê vào rồi ra ngoài → huỷ; chưa rê tới đâu → thanh vẫn mở để chạm.
  void release(Offset g) {
    if (_done) return;
    if (_engaged) hover(g);
    final i = hovered.value;
    if (i != null) {
      _pick?.call(i);
    } else if (_left) {
      close();
    }
  }

  int? _hit(Offset g) {
    for (var i = 0; i < keys.length; i++) {
      final box = keys[i].currentContext?.findRenderObject();
      if (box is! RenderBox || !box.attached) continue;
      final r = (box.localToGlobal(Offset.zero) & box.size).inflate(2);
      // rộng tay theo chiều dọc: rê ngang dọc thanh vẫn trúng
      if (Rect.fromLTRB(r.left, r.top - 20, r.right, r.bottom + 20).contains(g)) return i;
    }
    return null;
  }

  /// Đóng (không đổi dữ liệu). Gọi được nhiều lần. [animate] = false khi trang bị huỷ.
  void close({bool animate = true}) {
    if (_done) return;
    _done = true;
    open.value = false;
    final host = _host;
    if (animate && host != null && host.mounted) {
      host.dismiss().whenComplete(_remove);
    } else {
      _remove();
    }
  }

  void _remove() {
    final e = _entry;
    _entry = null;
    if (e != null && e.mounted) e.remove();
  }
}

/// Mở thanh cảm xúc gắn vào [anchor]. [onPick] nhận kind mới (null = bỏ cảm xúc của mình).
ReactionBarSession showReactionBar(
  BuildContext context, {
  required Rect anchor,
  required bool mine,
  required int? myReaction,
  required void Function(int? kind) onPick,
  VoidCallback? onReply,
  VoidCallback? onMore,
}) {
  final s = ReactionBarSession._();
  void pick(int i) {
    if (s._done) return;
    final kind = messageReactions[i].$1;
    s.close();
    onPick(kind == myReaction ? null : kind); // chạm lại emoji đang chọn → bỏ
  }

  s._pick = pick;
  final reduced = Motion.of(context);
  s._entry = OverlayEntry(
    builder: (c) => _BarHost(
      session: s,
      reduced: reduced,
      builder: (animation) => _ReactionBar(
        animation: animation,
        session: s,
        anchor: anchor,
        mine: mine,
        myReaction: myReaction,
        onPick: pick,
        onReply: onReply == null
            ? null
            : () {
                s.close();
                onReply();
              },
        onMore: onMore == null
            ? null
            : () {
                s.close();
                onMore();
              },
      ),
    ),
  );
  Overlay.of(context, rootOverlay: true).insert(s._entry!);
  return s;
}

/// Lớp phủ: nền trong suốt nhẹ (chạm / bắt đầu kéo ra ngoài → đóng) + thanh có hiệu ứng hiện / đóng ngắn.
class _BarHost extends StatefulWidget {
  const _BarHost({required this.session, required this.reduced, required this.builder});
  final ReactionBarSession session;
  final bool reduced;
  final Widget Function(Animation<double> animation) builder;

  @override
  State<_BarHost> createState() => _BarHostState();
}

class _BarHostState extends State<_BarHost> with SingleTickerProviderStateMixin {
  late final _c = AnimationController(
    vsync: this,
    duration: widget.reduced ? Duration.zero : ChatGestures.barIn,
    reverseDuration: widget.reduced ? Duration.zero : ChatGestures.barOut,
  );
  late final _a = CurvedAnimation(parent: _c, curve: Curves.easeOutCubic, reverseCurve: Curves.easeInCubic);

  @override
  void initState() {
    super.initState();
    widget.session._host = this;
    _c.forward();
  }

  bool _closing = false;

  /// Đóng: thôi nhận chạm ngay (lần chạm kế tiếp đi thẳng xuống danh sách), hiệu ứng chạy nốt rồi gỡ.
  Future<void> dismiss() {
    setState(() => _closing = true);
    return _c.reverse().orCancel.catchError((_) {});
  }

  @override
  void dispose() {
    _a.dispose();
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return IgnorePointer(
      ignoring: _closing,
      child: Stack(
        children: [
          Positioned.fill(
            child: Semantics(
              label: 'Đóng thanh cảm xúc',
              button: true,
              onTap: widget.session.close,
              child: Listener(
                behavior: HitTestBehavior.opaque,
                onPointerDown: (_) => widget.session.close(), // chạm ngoài / bắt đầu cuộn → đóng, không đổi gì
                child: FadeTransition(
                  opacity: _a,
                  child: ColoredBox(color: Colors.black.withValues(alpha: 0.06)),
                ),
              ),
            ),
          ),
          Positioned.fill(child: widget.builder(_a)),
        ],
      ),
    );
  }
}

class _ReactionBar extends StatelessWidget {
  const _ReactionBar({
    required this.animation,
    required this.session,
    required this.anchor,
    required this.mine,
    required this.myReaction,
    required this.onPick,
    this.onReply,
    this.onMore,
  });
  final Animation<double> animation;
  final ReactionBarSession session;
  final Rect anchor;
  final bool mine;
  final int? myReaction;
  final void Function(int index) onPick;
  final VoidCallback? onReply, onMore;

  @override
  Widget build(BuildContext context) {
    final mq = MediaQuery.of(context);
    final scheme = Theme.of(context).colorScheme;
    // Vùng được đặt thanh: trừ tai thỏ / thanh trạng thái, bàn phím, vùng an toàn dưới
    final safe = Rect.fromLTRB(8, mq.padding.top + 8, mq.size.width - 8, mq.size.height - math.max(mq.viewInsets.bottom, mq.padding.bottom) - 8);
    final reduced = Motion.of(context);
    final cell = math.min(ChatGestures.emojiCell, math.max(44.0, (safe.width - 16) / messageReactions.length));
    final emojis = MediaQuery.withClampedTextScaling(
      maxScaleFactor: 1.15, // emoji không phình tới mức tràn màn hẹp
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          for (var i = 0; i < messageReactions.length; i++)
            ValueListenableBuilder<int?>(
              valueListenable: session.hovered,
              builder: (_, h, _) {
                final (kind, emoji, label) = messageReactions[i];
                final selected = myReaction == kind;
                return Semantics(
                  button: true,
                  selected: selected,
                  label: selected ? 'Bỏ cảm xúc $label' : 'Thả cảm xúc $label',
                  child: InkResponse(
                    key: session.keys[i],
                    radius: cell / 2,
                    onTap: () => onPick(i),
                    child: SizedBox(
                      width: cell,
                      height: cell,
                      child: Center(
                        child: AnimatedScale(
                          scale: h == i ? 1.35 : 1,
                          duration: reduced ? Duration.zero : const Duration(milliseconds: 90),
                          curve: Curves.easeOut,
                          child: Container(
                            padding: const EdgeInsets.all(4),
                            decoration: BoxDecoration(shape: BoxShape.circle, color: selected ? scheme.primaryContainer : Colors.transparent),
                            child: ExcludeSemantics(child: Text(emoji, style: const TextStyle(fontSize: 26))),
                          ),
                        ),
                      ),
                    ),
                  ),
                );
              },
            ),
        ],
      ),
    );
    final actions = Wrap(
      alignment: WrapAlignment.center,
      children: [
        if (onReply != null) TextButton.icon(onPressed: onReply, icon: const Icon(Icons.reply_rounded, size: 20), label: const Text('Trả lời')),
        if (onMore != null) TextButton.icon(onPressed: onMore, icon: const Icon(Icons.more_horiz_rounded, size: 20), label: const Text('Thêm')),
      ],
    );
    final panel = Material(
      color: scheme.surfaceContainerHigh,
      elevation: 6,
      shadowColor: Colors.black38,
      borderRadius: BorderRadius.circular(26),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 4),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            emojis,
            if (onReply != null || onMore != null) ...[Divider(height: 1, color: scheme.outlineVariant.withValues(alpha: 0.5)), actions],
          ],
        ),
      ),
    );
    return CustomSingleChildLayout(
      delegate: _BarLayout(anchor: anchor, safe: safe, alignRight: mine),
      child: ConstrainedBox(
        constraints: BoxConstraints(maxWidth: safe.width),
        child: FadeTransition(
          opacity: animation,
          child: ScaleTransition(
            scale: Tween(begin: 0.92, end: 1.0).animate(animation),
            alignment: mine ? Alignment.bottomRight : Alignment.bottomLeft,
            child: panel,
          ),
        ),
      ),
    );
  }
}

/// Ưu tiên đặt thanh phía trên tin; thiếu chỗ thì phía dưới; luôn nằm trong vùng an toàn. Tin dài hơn màn hình → neo
/// theo phần đang thấy.
class _BarLayout extends SingleChildLayoutDelegate {
  _BarLayout({required this.anchor, required this.safe, required this.alignRight});
  final Rect anchor, safe;
  final bool alignRight;

  @override
  BoxConstraints getConstraintsForChild(BoxConstraints c) => BoxConstraints.loose(Size(safe.width, safe.height));

  @override
  Offset getPositionForChild(Size size, Size child) {
    const gap = 8.0;
    final visible = Rect.fromLTRB(anchor.left, math.max(anchor.top, safe.top), anchor.right, math.min(anchor.bottom, safe.bottom));
    var top = visible.top - gap - child.height;
    if (top < safe.top) top = visible.bottom + gap;
    if (top + child.height > safe.bottom) top = math.max(safe.top, safe.bottom - child.height);
    var left = alignRight ? anchor.right - child.width : anchor.left;
    left = left.clamp(safe.left, math.max(safe.left, safe.right - child.width));
    return Offset(left, top);
  }

  @override
  bool shouldRelayout(_BarLayout old) => old.anchor != anchor || old.safe != safe || old.alignRight != alignRight;
}
