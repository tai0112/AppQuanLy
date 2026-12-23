// Map V3 — bảng điều khiển phát lại: thanh thời gian theo ngày (cả kỳ) / theo giờ (một ngày), phát, tạm dừng, tua, tốc độ, tổng
// luỹ kế, công tắc nét nối "Thứ tự ghi nhận". Bước đổi tối đa vài lần mỗi giây; bản đồ KHÔNG đổi camera khi phát (không kéo
// tile liên tục) và không gom cụm lại — chỉ vẽ các điểm đã tới (cắt tiền tố danh sách đã sắp).
import 'dart:async';

import 'package:flutter/material.dart';

import '../../core/format.dart';
import '../../core/motion.dart';
import '../../core/theme.dart';
import '../../data/logic.dart';
import '../../data/map/replay.dart';

class ReplayPanel extends StatefulWidget {
  const ReplayPanel({
    super.key,
    required this.model,
    required this.step,
    required this.onStep,
    required this.f,
    required this.hide,
    required this.showLine,
    required this.onLine,
    required this.onUnit,
    required this.onClose,
  });
  final ReplayModel model;
  final int step;
  final ValueChanged<int> onStep;
  final Finance f;
  final bool hide;
  final bool showLine;
  final ValueChanged<bool> onLine;
  final ValueChanged<ReplayUnit> onUnit;
  final VoidCallback onClose;

  @override
  State<ReplayPanel> createState() => _ReplayPanelState();
}

class _ReplayPanelState extends State<ReplayPanel> {
  Timer? _timer;
  int speed = 1;
  static const _speeds = [1, 2, 4];

  bool get playing => _timer != null;

  @override
  void didUpdateWidget(ReplayPanel old) {
    super.didUpdateWidget(old);
    if (!identical(old.model, widget.model)) _pause();
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  void _pause() {
    _timer?.cancel();
    _timer = null;
  }

  void _play() {
    final m = widget.model;
    if (m.steps == 0) return;
    if (widget.step >= m.steps - 1) widget.onStep(0);
    _timer?.cancel();
    _timer = Timer.periodic(Duration(milliseconds: 900 ~/ speed), (_) {
      if (!mounted) return;
      final next = widget.step + 1;
      if (next >= widget.model.steps) {
        setState(_pause);
        return;
      }
      widget.onStep(next);
    });
    setState(() {});
  }

  String _label(int i) {
    final m = widget.model;
    if (m.steps == 0) return '';
    final s = m.stepStarts[i.clamp(0, m.steps - 1)];
    return m.unit == ReplayUnit.hour ? '${s.hour}h ${Fmt.dateShort(s)}' : Fmt.dateShort(s);
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final m = widget.model;
    final step = m.steps == 0 ? 0 : widget.step.clamp(0, m.steps - 1);
    final s = m.through(step);
    final money = widget.hide ? '••••••' : widget.f.money(s.total);
    return Material(
      key: const ValueKey('replay-panel'),
      elevation: 6,
      color: scheme.surfaceContainerLow,
      borderRadius: const BorderRadius.vertical(top: Radius.circular(18)),
      child: SafeArea(
        top: false,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(12, 8, 4, 8),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                children: [
                  const Icon(Icons.history_toggle_off_rounded, size: 18),
                  const SizedBox(width: 6),
                  const Expanded(
                    child: Text('Phát lại', style: TextStyle(fontWeight: FontWeight.w800, fontSize: 16)),
                  ),
                  IconButton(tooltip: 'Đóng phát lại', onPressed: widget.onClose, icon: const Icon(Icons.close_rounded)),
                ],
              ),
              Text(
                key: const ValueKey('replay-total'),
                m.steps == 0
                    ? 'Không có khoản chi trong kỳ'
                    : 'Đến hết ${_label(step)}: $money · ${s.count} khoản${s.noCoord > 0 ? ' (${s.noCoord} khoản không có ghim)' : ''}',
                style: const TextStyle(fontWeight: FontWeight.w700),
              ),
              if (!m.coverage.complete)
                Text('${m.coverage.missing} khoản thiếu tỷ giá chưa được tính.', style: const TextStyle(fontSize: 12, color: AppColors.warning)),
              Row(
                children: [
                  IconButton.filledTonal(
                    key: const ValueKey('replay-play'),
                    tooltip: playing ? 'Tạm dừng' : 'Phát',
                    onPressed: m.steps == 0
                        ? null
                        : () {
                            Haptic.selectionClick();
                            playing ? setState(_pause) : _play();
                          },
                    icon: Icon(playing ? Icons.pause_rounded : Icons.play_arrow_rounded),
                  ),
                  Expanded(
                    child: Slider(
                      key: const ValueKey('replay-seek'),
                      value: step.toDouble(),
                      max: (m.steps - 1).clamp(0, 1 << 20).toDouble(),
                      divisions: m.steps > 1 ? m.steps - 1 : null,
                      label: _label(step),
                      semanticFormatterCallback: (v) => _label(v.round()),
                      onChanged: m.steps <= 1
                          ? null
                          : (v) {
                              setState(_pause);
                              widget.onStep(v.round());
                            },
                    ),
                  ),
                ],
              ),
              Wrap(
                spacing: 6,
                runSpacing: 2,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  ChoiceChip(
                    key: const ValueKey('replay-unit-day'),
                    label: const Text('Theo ngày'),
                    selected: m.unit == ReplayUnit.day,
                    visualDensity: VisualDensity.compact,
                    onSelected: (_) => widget.onUnit(ReplayUnit.day),
                  ),
                  ChoiceChip(
                    key: const ValueKey('replay-unit-hour'),
                    label: const Text('Theo giờ'),
                    selected: m.unit == ReplayUnit.hour,
                    visualDensity: VisualDensity.compact,
                    onSelected: (_) => widget.onUnit(ReplayUnit.hour),
                  ),
                  for (final x in _speeds)
                    ChoiceChip(
                      key: ValueKey('replay-speed-$x'),
                      label: Text('$x×'),
                      selected: speed == x,
                      visualDensity: VisualDensity.compact,
                      onSelected: (_) {
                        speed = x;
                        if (playing) {
                          _play();
                        } else {
                          setState(() {});
                        }
                      },
                    ),
                ],
              ),
              SwitchListTile(
                key: const ValueKey('replay-line'),
                dense: true,
                contentPadding: EdgeInsets.zero,
                value: widget.showLine,
                onChanged: widget.onLine,
                title: const Text('Nối điểm theo "Thứ tự ghi nhận"'),
                subtitle: const Text('Chỉ là thứ tự các khoản được ghi — không phải đường bạn đã đi.'),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
