import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter_animate/flutter_animate.dart';
import 'package:go_router/go_router.dart';

import '../core/app_style.dart';
import '../core/format.dart';
import '../core/motion.dart';
import '../core/ui.dart';
import '../data/quick_entry/entry_draft.dart';

const moneyMask = '••••••';

/// Trang chứa bảng gọn: nền phía sau vẫn thấy, chạm ra ngoài hoặc kéo xuống là đóng (nháp vẫn giữ).
class QuickSheetPage extends CustomTransitionPage<void> {
  QuickSheetPage({super.key, required Widget child})
    : super(
        opaque: false,
        barrierDismissible: true,
        barrierColor: Colors.black45,
        barrierLabel: 'Đóng Nhập nhanh',
        transitionDuration: Motion.reduced ? const Duration(milliseconds: 160) : const Duration(milliseconds: 420),
        reverseTransitionDuration: Motion.reduced ? const Duration(milliseconds: 140) : const Duration(milliseconds: 280),
        transitionsBuilder: (_, a, _, child) => Motion.reduced
            ? FadeTransition(opacity: a, child: child)
            : SlideTransition(
                position: Tween(
                  begin: const Offset(0, 1),
                  end: Offset.zero,
                ).animate(CurvedAnimation(parent: a, curve: Curves.easeOutCubic, reverseCurve: Curves.easeInCubic)),
                child: child,
              ),
        child: QuickSheetFrame(child: child),
      );
}

/// Khung bảng gọn: mở ở khoảng 2/3 màn, kéo phần đầu lên để mở hết, kéo xuống để đóng. Bàn phím mở thì tự mở hết.
class QuickSheetFrame extends StatefulWidget {
  const QuickSheetFrame({super.key, required this.child});
  final Widget child;

  static QuickSheetFrameState? of(BuildContext context) => context.findAncestorStateOfType<QuickSheetFrameState>();

  @override
  State<QuickSheetFrame> createState() => QuickSheetFrameState();
}

class QuickSheetFrameState extends State<QuickSheetFrame> with SingleTickerProviderStateMixin {
  AnimationController? _h;
  double _height = 1, _rest = 0.66;
  bool _keyboard = false, _roomy = false;

  /// Đã mở gần hết màn hình.
  bool get expanded => (_h?.value ?? 0) > 0.97;
  Listenable get listenable => _h!;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _height = MediaQuery.sizeOf(context).height;
    _rest = math.min(1, math.max(_roomy ? 0.9 : 0.66, 460 / _height)); // màn thấp: đủ chỗ cho danh sách và nút Lưu
    _h ??= AnimationController(vsync: this, value: _rest);
    final open = MediaQuery.viewInsetsOf(context).bottom > 0;
    if (open && !_keyboard) _to(1);
    _keyboard = open;
  }

  @override
  void dispose() {
    _h?.dispose();
    super.dispose();
  }

  void _to(double v) => _h!.animateTo(v, duration: Motion.d(context, const Duration(milliseconds: 360)), curve: Curves.easeOutCubic);

  /// Đã có khoản để duyệt: bảng cao thêm một lần để thấy nhiều dòng hơn. Không giành lại khi người dùng tự kéo sau đó.
  void makeRoom() {
    if (_roomy) return;
    _roomy = true;
    _rest = math.max(_rest, 0.9);
    if (_h!.value < _rest) _to(_rest);
  }

  void toggle() => _to(expanded ? _rest : 1);
  void drag(DragUpdateDetails d) => _h!.value -= d.delta.dy / _height;

  void dragEnd(DragEndDetails d) {
    final v = d.primaryVelocity ?? 0, at = _h!.value;
    if (at < _rest * 0.72 || (v > 900 && at <= _rest + 0.02)) {
      Navigator.of(context).maybePop();
    } else {
      _to(v < -500 || (v < 500 && at > (_rest + 1) / 2) ? 1 : _rest);
    }
  }

  @override
  Widget build(BuildContext context) {
    final mq = MediaQuery.of(context);
    return AnimatedBuilder(
      animation: _h!,
      child: widget.child,
      builder: (context, child) {
        final h = _height * _h!.value;
        return Align(
          alignment: Alignment.bottomCenter,
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 640),
            child: SizedBox(
              key: const ValueKey('quick-sheet'),
              height: h,
              child: Material(
                color: AppStyleTokens.solidOf(context),
                clipBehavior: Clip.antiAlias,
                borderRadius: BorderRadius.vertical(top: Radius.circular(24 * math.min(1, (1 - _h!.value) * 12))),
                // Phần tai thỏ chỉ tính khi bảng chạm tới đó
                child: MediaQuery(
                  data: mq.copyWith(padding: mq.padding.copyWith(top: math.max(0, mq.padding.top - (_height - h)))),
                  child: child!,
                ),
              ),
            ),
          ),
        );
      },
    );
  }
}

/// Đầu bảng gọn: thanh kéo + thanh tiêu đề, cả vùng kéo được. Nút mở rộng cho người không kéo.
class QuickSheetBar extends StatelessWidget implements PreferredSizeWidget {
  const QuickSheetBar({super.key, required this.title, required this.actions});
  final Widget title;
  final List<Widget> actions;

  @override
  Size get preferredSize => const Size.fromHeight(kToolbarHeight + 12);

  @override
  Widget build(BuildContext context) {
    final sheet = QuickSheetFrame.of(context);
    final bar = Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        SizedBox(height: MediaQuery.paddingOf(context).top),
        SizedBox(
          height: 12,
          child: Center(
            child: Container(
              width: 36,
              height: 4,
              decoration: BoxDecoration(color: Theme.of(context).colorScheme.outlineVariant, borderRadius: BorderRadius.circular(2)),
            ),
          ),
        ),
        AppBar(
          primary: false,
          leading: IconButton(tooltip: 'Đóng', onPressed: () => Navigator.of(context).maybePop(), icon: const Icon(Icons.close_rounded)),
          title: title,
          actions: [
            ...actions,
            if (sheet != null)
              ListenableBuilder(
                listenable: sheet.listenable,
                builder: (_, _) => IconButton(
                  key: const ValueKey('quick-expand'),
                  tooltip: sheet.expanded ? 'Thu gọn' : 'Mở rộng',
                  onPressed: sheet.toggle,
                  icon: Icon(sheet.expanded ? Icons.close_fullscreen_rounded : Icons.open_in_full_rounded, size: 20),
                ),
              ),
          ],
        ),
      ],
    );
    return sheet == null
        ? bar
        : GestureDetector(behavior: HitTestBehavior.opaque, onVerticalDragUpdate: sheet.drag, onVerticalDragEnd: sheet.dragEnd, child: bar);
  }
}

/// Bảng nói mở từ widget: nút micro lớn, chưa nghe. Một chạm ở đây mới mở micro.
class VoiceReadyPanel extends StatelessWidget {
  const VoiceReadyPanel({super.key, required this.pending, required this.onSpeak, required this.onType});
  final int pending;
  final VoidCallback onSpeak, onType;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Column(
      children: [
        const SizedBox(height: 14),
        Semantics(
          button: true,
          label: 'Bắt đầu nói',
          excludeSemantics: true,
          child: Pressable(
            key: const ValueKey('voice-ready'),
            onTap: onSpeak,
            child: Container(
              width: 92,
              height: 92,
              decoration: BoxDecoration(color: scheme.primary, shape: BoxShape.circle),
              child: Icon(Icons.mic_rounded, size: 44, color: scheme.onPrimary),
            ),
          ),
        ),
        const SizedBox(height: 12),
        const Text(
          'Chạm để bắt đầu nói',
          textAlign: TextAlign.center,
          style: TextStyle(fontSize: 17, fontWeight: FontWeight.w800),
        ),
        const SizedBox(height: 4),
        Text(
          pending > 0 ? 'Nháp đang có $pending khoản, lời nói sẽ nối thêm vào.' : 'Ví dụ: “Ăn phở ba mươi lăm nghìn, đổ xăng một trăm nghìn”',
          textAlign: TextAlign.center,
          style: TextStyle(fontSize: 13, height: 1.4, color: scheme.onSurfaceVariant),
        ),
        TextButton.icon(
          key: const ValueKey('voice-ready-type'),
          onPressed: onType,
          icon: const Icon(Icons.keyboard_rounded, size: 18),
          label: const Text('Gõ thay vào đó'),
        ),
      ],
    ).fx().fadeIn(duration: 320.ms).scaleXY(begin: 0.94, end: 1, duration: 420.ms, curve: Curves.easeOutBack);
  }
}

/// Tiêu đề một lượt nói trong danh sách.
class SegmentHeader extends StatelessWidget {
  const SegmentHeader({super.key, required this.index, required this.count, required this.onRemove});
  final int index, count;

  /// null = không còn dòng nào bỏ được (đã lưu, đang lưu).
  final VoidCallback? onRemove;

  @override
  Widget build(BuildContext context) {
    final color = Theme.of(context).colorScheme.onSurfaceVariant;
    return Row(
      children: [
        Icon(Icons.graphic_eq_rounded, size: 18, color: color),
        const SizedBox(width: 6),
        Expanded(
          child: Text(
            'Lượt nói $index · $count khoản',
            style: TextStyle(fontSize: 13, fontWeight: FontWeight.w700, color: color),
          ),
        ),
        TextButton(
          style: TextButton.styleFrom(minimumSize: const Size(64, 44)),
          onPressed: onRemove,
          child: Text('Bỏ lượt', semanticsLabel: 'Bỏ lượt nói $index'),
        ),
      ],
    );
  }
}

/// Số tiền của một dòng: chạm để sửa ngay tại chỗ bằng bàn phím số, đổi tới đâu nháp và nút Lưu theo tới đó.
class LineAmount extends StatelessWidget {
  const LineAmount({
    super.key,
    required this.line,
    required this.text,
    required this.color,
    required this.hidden,
    required this.editing,
    required this.onEdit,
    required this.onChanged,
    required this.onDone,
  });
  final DraftLine line;
  final String text;
  final Color color;
  final bool hidden, editing;

  /// null = không sửa được (đã lưu, đang lưu).
  final VoidCallback? onEdit;
  final ValueChanged<double> onChanged;
  final VoidCallback onDone;

  @override
  Widget build(BuildContext context) {
    final style = TextStyle(fontSize: 16, fontWeight: FontWeight.w800, color: color);
    if (editing) return _AmountEdit(key: ValueKey('amount-edit-${line.id}'), line: line, style: style, onChanged: onChanged, onDone: onDone);
    final shown = hidden && line.amount != null ? moneyMask : text;
    return Semantics(
      button: onEdit != null,
      label: hidden && line.amount != null
          ? 'Số tiền đang ẩn${onEdit == null ? '' : ', chạm để sửa'}'
          : '$text${onEdit == null ? '' : ', chạm để sửa số tiền'}',
      excludeSemantics: true,
      onTap: onEdit,
      child: InkWell(
        key: ValueKey('amount-${line.id}'),
        borderRadius: BorderRadius.circular(10),
        onTap: onEdit,
        child: ConstrainedBox(
          constraints: const BoxConstraints(minHeight: 44, minWidth: 64),
          child: Align(
            widthFactor: 1,
            alignment: Alignment.centerLeft,
            child: Text(shown, style: style),
          ),
        ),
      ),
    );
  }
}

class _AmountEdit extends StatefulWidget {
  const _AmountEdit({super.key, required this.line, required this.style, required this.onChanged, required this.onDone});
  final DraftLine line;
  final TextStyle style;
  final ValueChanged<double> onChanged;
  final VoidCallback onDone;

  @override
  State<_AmountEdit> createState() => _AmountEditState();
}

class _AmountEditState extends State<_AmountEdit> {
  late final _text = TextEditingController(text: amountText(widget.line.amount));
  late final _focus = FocusNode()..addListener(_left);

  void _left() {
    if (!_focus.hasFocus && mounted) widget.onDone();
  }

  @override
  void initState() {
    super.initState();
    _text.selection = TextSelection(baseOffset: 0, extentOffset: _text.text.length);
  }

  @override
  void dispose() {
    _focus
      ..removeListener(_left)
      ..dispose();
    _text.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => SizedBox(
    width: 170,
    child: TextField(
      key: const ValueKey('amount-inline'),
      controller: _text,
      focusNode: _focus,
      autofocus: true,
      keyboardType: const TextInputType.numberWithOptions(decimal: true),
      textInputAction: TextInputAction.done,
      inputFormatters: const [ThousandsInputFormatter()],
      style: widget.style,
      decoration: InputDecoration(
        isDense: true,
        hintText: '0',
        suffixText: widget.line.currency,
        contentPadding: const EdgeInsets.symmetric(horizontal: 10, vertical: 12),
      ),
      onTapOutside: (_) => _focus.unfocus(),
      onChanged: (v) => widget.onChanged(parseAmount(v)),
      onSubmitted: (_) => widget.onDone(),
    ),
  );
}

/// "Đã bỏ Cà phê · Hoàn tác". Nằm trên nút Lưu, không che nút.
class UndoBar extends StatelessWidget {
  const UndoBar({super.key, required this.text, required this.onUndo});
  final String text;
  final VoidCallback onUndo;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Container(
      key: const ValueKey('undo-bar'),
      margin: const EdgeInsets.only(bottom: 8),
      padding: const EdgeInsets.fromLTRB(14, 2, 4, 2),
      decoration: BoxDecoration(color: scheme.inverseSurface, borderRadius: BorderRadius.circular(14)),
      child: Row(
        children: [
          Expanded(
            child: Semantics(
              liveRegion: true,
              child: Text(text, style: TextStyle(color: scheme.onInverseSurface)),
            ),
          ),
          TextButton(
            style: TextButton.styleFrom(foregroundColor: scheme.inversePrimary, minimumSize: const Size(64, 48)),
            onPressed: onUndo,
            child: const Text('Hoàn tác'),
          ),
        ],
      ),
    );
  }
}
