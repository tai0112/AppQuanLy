import 'package:flutter/material.dart';

import '../data/limits.dart';

String _n(int v) => v.toString().replaceAllMapped(RegExp(r'\B(?=(\d{3})+(?!\d))'), (_) => '.');

/// Câu báo khi văn bản vượt trần (không cắt chữ — người dùng tự rút gọn).
String overLimitMessage(String what, int count, int max) => '$what dài ${_n(count)}/${_n(max)} ký tự — hãy rút gọn rồi gửi lại';

/// Bộ đếm "đã nhập / tối đa" đặt cạnh ô nhập, đếm theo ký tự hiển thị ([graphemeLength]). Chỉ dựng lại chính nó khi gõ.
/// Không bao giờ chặn gõ hay cắt chữ; vượt trần → chữ đỏ (nút gửi tự kiểm tra và báo).
/// [showFrom]: chỉ hiện khi đã nhập ít nhất ngần này ký tự (0 = luôn hiện; ô chat chật nên hiện khi gần chạm trần).
class LimitCounter extends StatelessWidget {
  const LimitCounter({super.key, required this.controller, required this.max, this.showFrom = 0, this.padding = EdgeInsets.zero});
  final TextEditingController controller;
  final int max;
  final int showFrom;
  final EdgeInsetsGeometry padding;

  @override
  Widget build(BuildContext context) => ValueListenableBuilder<TextEditingValue>(
    valueListenable: controller,
    builder: (context, v, _) {
      final n = graphemeLength(v.text);
      if (n < showFrom || (showFrom > 0 && n == 0)) return const SizedBox.shrink();
      final scheme = Theme.of(context).colorScheme;
      final over = n > max;
      return Padding(
        padding: padding,
        child: Align(
          alignment: Alignment.centerRight,
          child: Text(
            '${_n(n)}/${_n(max)}',
            key: const ValueKey('limitCounter'),
            semanticsLabel: over ? 'Vượt giới hạn: ${_n(n)} trên ${_n(max)} ký tự' : 'Đã nhập ${_n(n)} trên ${_n(max)} ký tự',
            style: TextStyle(
              fontSize: 11.5,
              fontWeight: over ? FontWeight.w800 : FontWeight.w500,
              color: over ? scheme.error : scheme.onSurfaceVariant,
              fontFeatures: const [FontFeature.tabularFigures()],
            ),
          ),
        ),
      );
    },
  );
}
