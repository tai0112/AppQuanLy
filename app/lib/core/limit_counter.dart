import 'package:flutter/material.dart';

import '../data/limits.dart';

String _n(int v) => v.toString().replaceAllMapped(RegExp(r'\B(?=(\d{3})+(?!\d))'), (_) => '.');

/// Câu báo khi văn bản vượt trần (không cắt chữ — người dùng tự rút gọn).
String overLimitMessage(String what, int count, int max) => '$what dài ${_n(count)}/${_n(max)} ký tự — hãy rút gọn rồi gửi lại';

/// Bộ đếm "đã nhập / tối đa" đặt cạnh ô nhập, đếm theo ký tự hiển thị ([graphemeLength]). Chỉ dựng lại chính nó khi gõ.
/// Không bao giờ chặn gõ hay cắt chữ; vượt trần → chữ đỏ (nút gửi tự kiểm tra và báo).
/// [showFrom]: chỉ hiện khi đã nhập ít nhất ngần này ký tự (0 = luôn hiện; ô chat chật nên hiện khi gần chạm trần).
/// [maxOf]: lấy trần từ giới hạn công khai HIỆN HÀNH — máy chủ đổi ngưỡng lúc màn hình đang mở thì bộ đếm tự cập nhật (không đụng chữ).
/// [showFromFraction]: như [showFrom] nhưng theo tỉ lệ của trần.
class LimitCounter extends StatelessWidget {
  const LimitCounter({super.key, required this.controller, this.max = 0, this.maxOf, this.showFrom = 0, this.showFromFraction, this.padding = EdgeInsets.zero})
    : assert(max > 0 || maxOf != null);
  final TextEditingController controller;
  final int max;
  final int Function(PublicLimits)? maxOf;
  final int showFrom;
  final double? showFromFraction;
  final EdgeInsetsGeometry padding;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: maxOf == null ? controller : Listenable.merge([controller, PublicLimits.listenable]),
    builder: (context, _) {
      final max = maxOf?.call(PublicLimits.current) ?? this.max;
      final showFrom = showFromFraction == null ? this.showFrom : (max * showFromFraction!).floor();
      final n = graphemeLength(controller.text);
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
