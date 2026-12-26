import 'dart:async';

import 'package:flutter/material.dart';

import '../core/format.dart';
import '../core/motion.dart';
import '../core/ui.dart';
import '../data/logic.dart';
import '../data/quick_entry/entry_draft.dart';
import '../data/quick_entry/spoken_turn.dart';
import 'quick_entry_review.dart' show LineAmount, moneyMask;
import 'transactions.dart' show txColor;

/// Tổng thu và tổng chi của [lines], tách theo loại và tiền tệ. Khoản chưa rõ số tiền được đếm riêng, không coi là 0.
class SpokenTotals extends StatelessWidget {
  const SpokenTotals({super.key, required this.lines, required this.f, required this.hide});
  final List<DraftLine> lines;
  final Finance f;
  final bool hide;

  @override
  Widget build(BuildContext context) {
    final sums = <(int, String), double>{};
    var unknown = 0;
    for (final l in lines) {
      l.amount == null ? unknown++ : sums[(l.type, l.currency)] = (sums[(l.type, l.currency)] ?? 0) + l.amount!;
    }
    final keys = sums.keys.toList()..sort((a, b) => a.$1 != b.$1 ? a.$1.compareTo(b.$1) : a.$2.compareTo(b.$2));
    return Wrap(
      key: const ValueKey('spoken-totals'),
      spacing: 14,
      runSpacing: 2,
      children: [
        for (final k in keys)
          Text(
            '${const {1: 'Tổng chi', 2: 'Tổng thu', 3: 'Chuyển ví'}[k.$1]} ${hide ? moneyMask : f.money(sums[k]!, k.$2)}',
            semanticsLabel: hide ? '${const {1: 'Tổng chi', 2: 'Tổng thu', 3: 'Chuyển ví'}[k.$1]}, số tiền đang ẩn' : null,
            style: TextStyle(fontSize: 13.5, fontWeight: FontWeight.w800, color: txColor(k.$1)),
          ),
        if (unknown > 0) Text('$unknown khoản chưa rõ số tiền', style: TextStyle(fontSize: 13, color: Theme.of(context).colorScheme.onSurfaceVariant)),
      ],
    );
  }
}

/// Các khoản tạm tính trong lúc nghe. Xoá, sửa số tiền được ngay; chưa vào nháp hay form cho tới khi có kết quả cuối.
class SpokenPreview extends StatefulWidget {
  const SpokenPreview({super.key, required this.turn, required this.f, required this.hide, this.tentative = true, this.onPick});
  final SpokenTurn turn;
  final Finance f;
  final bool hide;

  /// Còn đang nghe (ghi rõ "Tạm tính"). false = đã chốt, đang chọn khoản.
  final bool tentative;

  /// Chọn một khoản để điền vào form.
  final ValueChanged<DraftLine>? onPick;

  @override
  State<SpokenPreview> createState() => _SpokenPreviewState();
}

class _SpokenPreviewState extends State<SpokenPreview> {
  String? _amountOf, _gone;
  Timer? _hide;

  @override
  void dispose() {
    _hide?.cancel();
    super.dispose();
  }

  String _name(DraftLine l) =>
      l.note.isNotEmpty ? l.note : widget.f.category(l.categoryId)?.name ?? const {1: 'Khoản chi', 2: 'Khoản thu', 3: 'Chuyển giữa hai ví'}[l.type]!;

  void _remove(DraftLine l) {
    widget.turn.remove(l.id);
    unawaited(Haptic.selectionClick());
    _hide?.cancel();
    setState(() {
      _amountOf = null;
      _gone = _name(l);
    });
    _hide = Timer(const Duration(seconds: 5), () => mounted ? setState(() => _gone = null) : null);
  }

  void _undo() {
    widget.turn.undo();
    _hide?.cancel();
    setState(() => _gone = null);
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: widget.turn,
    builder: (context, _) {
      final scheme = Theme.of(context).colorScheme;
      final lines = widget.turn.command ? const <DraftLine>[] : widget.turn.lines;
      return AnimatedSize(
        duration: Motion.d(context, const Duration(milliseconds: 280)),
        curve: Curves.easeOutCubic,
        alignment: Alignment.topCenter,
        child: lines.isEmpty && _gone == null
            ? const SizedBox(width: double.infinity)
            : Column(
                key: const ValueKey('spoken-preview'),
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  if (widget.tentative)
                    Padding(
                      padding: const EdgeInsets.only(top: 8),
                      child: Text(
                        lines.length > 1 ? 'Tạm tính · ${lines.length} khoản' : 'Tạm tính',
                        style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w700, color: scheme.onSurfaceVariant),
                      ),
                    ),
                  for (final (i, l) in lines.indexed)
                    Dismissible(
                      key: ValueKey('spoken-${l.id}'),
                      direction: DismissDirection.endToStart,
                      onDismissed: (_) => _remove(l),
                      background: Container(
                        alignment: Alignment.centerRight,
                        padding: const EdgeInsets.only(right: 14),
                        decoration: BoxDecoration(color: scheme.errorContainer, borderRadius: BorderRadius.circular(12)),
                        child: Icon(Icons.delete_outline_rounded, color: scheme.onErrorContainer),
                      ),
                      child: _row(context, l, i),
                    ),
                  if (lines.length > 1) SpokenTotals(lines: lines, f: widget.f, hide: widget.hide),
                  if (_gone case final name?)
                    Row(
                      key: const ValueKey('spoken-undo'),
                      children: [
                        Expanded(
                          child: Semantics(liveRegion: true, child: Text('Đã bỏ $name', style: const TextStyle(fontSize: 13))),
                        ),
                        TextButton(
                          style: TextButton.styleFrom(minimumSize: const Size(64, 48)),
                          onPressed: _undo,
                          child: const Text('Hoàn tác'),
                        ),
                      ],
                    ),
                ],
              ),
      );
    },
  );

  Widget _row(BuildContext context, DraftLine l, int i) {
    final scheme = Theme.of(context).colorScheme;
    final f = widget.f, name = _name(l);
    final cat = f.category(l.categoryId)?.name, acc = f.account(l.accountId)?.name;
    final about = [
      const {1: 'Chi', 2: 'Thu', 3: 'Chuyển ví'}[l.type]!,
      if (cat != null && cat != name) cat,
      if (acc != null && !widget.tentative) acc,
      if (dateOnly(l.at) != dateOnly(DateTime.now())) Fmt.dateShort(l.at),
    ].join(' · ');
    return Row(
      children: [
        Expanded(
          child: Padding(
            padding: const EdgeInsets.symmetric(vertical: 4),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  name,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(fontWeight: FontWeight.w700),
                ),
                Wrap(
                  spacing: 10,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    LineAmount(
                      line: l,
                      text: l.amount == null ? 'Chưa rõ số tiền' : f.money(l.amount!, l.currency),
                      color: l.amount == null ? scheme.error : txColor(l.type),
                      hidden: widget.hide,
                      editing: _amountOf == l.id,
                      onEdit: () => setState(() => _amountOf = l.id),
                      onChanged: (v) => widget.turn.setAmount(l.id, v),
                      onDone: () => _amountOf == l.id && mounted ? setState(() => _amountOf = null) : null,
                    ),
                    Text(about, style: TextStyle(fontSize: 12.5, color: scheme.onSurfaceVariant)),
                  ],
                ),
                if (widget.onPick case final pick?)
                  FilledButton.tonal(
                    key: ValueKey('many-$i'),
                    style: FilledButton.styleFrom(minimumSize: const Size(64, 44)),
                    onPressed: () => pick(l),
                    child: const Text('Điền vào form'),
                  ),
              ],
            ),
          ),
        ),
        IconButton(
          key: ValueKey('spoken-remove-${l.id}'),
          tooltip: 'Bỏ $name',
          constraints: const BoxConstraints(minWidth: 48, minHeight: 48),
          onPressed: () => _remove(l),
          icon: Icon(Icons.delete_outline_rounded, size: 22, color: scheme.onSurfaceVariant),
        ),
      ],
    );
  }
}

/// "Hiện micro khi nhập giao dịch": hỏi một lần khi không rõ bản trước người dùng đã tắt micro hay chưa thấy nó.
class MicHintCard extends StatelessWidget {
  const MicHintCard({super.key, required this.onYes, required this.onLater});
  final VoidCallback onYes, onLater;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(top: 12),
    child: AppCard(
      key: const ValueKey('mic-hint'),
      padding: const EdgeInsets.fromLTRB(14, 12, 14, 6),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Text('Hiện micro khi nhập giao dịch', style: TextStyle(fontWeight: FontWeight.w700)),
          const SizedBox(height: 4),
          Text(
            'Nút nói hiện cạnh số tiền, ở Giao dịch và Tổng quan. LinTin chỉ nghe khi bạn chạm vào nút.',
            style: TextStyle(fontSize: 13, height: 1.4, color: Theme.of(context).colorScheme.onSurfaceVariant),
          ),
          Wrap(
            spacing: 8,
            children: [
              FilledButton(
                key: const ValueKey('mic-hint-yes'),
                style: FilledButton.styleFrom(minimumSize: const Size(64, 44)),
                onPressed: onYes,
                child: const Text('Bật'),
              ),
              TextButton(key: const ValueKey('mic-hint-later'), onPressed: onLater, child: const Text('Để sau')),
            ],
          ),
        ],
      ),
    ),
  );
}
