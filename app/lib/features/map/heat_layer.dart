// P3 — Lớp nhiệt chi tiêu: vẽ trên máy bằng CustomPainter (không plugin, không gửi điểm đi đâu). Cường độ lấy từ [heatPoints]
// (tổng chi đã quy đổi, chuẩn hoá 0–1). Màn bản đồ tắt lớp này khi đang ẩn số tiền.
import 'package:flutter/material.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:latlong2/latlong.dart' show LatLng;

/// Lớp nhiệt nhẹ (CustomPainter, không plugin): mỗi nhóm một vòng gradient, cường độ theo tổng chi (đã chuẩn hoá trên máy).
class HeatLayer extends StatelessWidget {
  const HeatLayer({super.key, required this.points, required this.color});
  final List<({double lat, double lng, double weight})> points;
  final Color color;

  @override
  Widget build(BuildContext context) {
    final cam = MapCamera.of(context);
    final offs = [for (final p in points) (o: cam.latLngToScreenOffset(LatLng(p.lat, p.lng)), w: p.weight)];
    return IgnorePointer(
      child: CustomPaint(size: Size.infinite, painter: _HeatPainter(offs, color, cam.zoom)),
    );
  }
}

class _HeatPainter extends CustomPainter {
  _HeatPainter(this.points, this.color, this.zoom);
  final List<({Offset o, double w})> points;
  final Color color;
  final double zoom;

  @override
  void paint(Canvas canvas, Size size) {
    final base = (18 + zoom * 2).clamp(24, 60).toDouble();
    for (final p in points) {
      final r = base * (0.6 + 0.6 * p.w);
      final paint = Paint()
        ..shader = RadialGradient(
          colors: [
            color.withValues(alpha: 0.25 + 0.5 * p.w),
            color.withValues(alpha: 0),
          ],
        ).createShader(Rect.fromCircle(center: p.o, radius: r));
      canvas.drawCircle(p.o, r, paint);
    }
  }

  @override
  bool shouldRepaint(_HeatPainter old) => true;
}
