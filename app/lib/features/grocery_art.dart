// Bộ hình minh họa nguyên liệu Đi chợ — tự vẽ bằng CustomPainter (thuộc dự án LinTin, không dùng tài nguyên bên ngoài → không phát sinh giấy phép,
// tài nguyên đóng gói tăng 0 byte). Phong cách phẳng, nền trong, 2–3 tông màu + điểm sáng nhẹ, không chữ / logo.
// Ánh xạ theo MÃ NGUYÊN LIỆU ổn định (egg, tofu, leafy…); mã mới → hình theo nhóm (veg, meat…); không rõ nhóm → giỏ chung.
// Đây là HÌNH MINH HỌA, không phải ảnh bao bì: GroceryThumb ghi rõ trong Semantics, ảnh thật (nếu có) do máy chủ cấp qua imageUrl.
import 'dart:math' as math;

import 'package:flutter/material.dart';

typedef _Draw = void Function(Canvas c, Size s);

/// Màu nền nhạt theo nhóm (ô vuông bo góc phía sau hình).
Color groceryTint(String? group) => switch (group) {
  'egg' => const Color(0xFFF4B740),
  'tofu' => const Color(0xFFC8A86B),
  'veg' => const Color(0xFF3DA35D),
  'meat' => const Color(0xFFE0605A),
  'fish' => const Color(0xFF3C8DDB),
  'fruit' => const Color(0xFFE5484D),
  'dairy' => const Color(0xFF5B8DEF),
  'rice' => const Color(0xFF9C7C4B),
  'pantry' => const Color(0xFF8E7CC3),
  _ => const Color(0xFF12A594),
};

/// Nhóm của các mã nguyên liệu mặc định (dùng khi màn hình không có cấu hình, vd. kế hoạch đã lưu).
const _defaultGroups = {
  'egg': 'egg', 'tofu': 'tofu', 'leafy': 'veg', 'tomato': 'veg', 'cucumber': 'veg', 'carrot': 'veg', 'potato': 'veg', 'mushroom': 'veg', //
  'pork': 'meat', 'chicken': 'meat', 'beef': 'meat', 'rice': 'rice', 'banana': 'fruit', 'apple': 'fruit', 'oil': 'pantry', //
  'fish-sauce': 'pantry', 'noodles': 'pantry', 'milk': 'dairy',
};
String? groceryGroupOf(String? key) => _defaultGroups[key];

/// Mã nguyên liệu / nhóm có hình riêng (dùng trong test phủ đủ nhóm).
const groceryArtKeys = {
  'egg', 'tofu', 'leafy', 'pork', 'chicken', 'beef', 'rice', 'tomato', 'cucumber', 'carrot', 'potato', 'mushroom', 'banana', 'apple', 'oil', //
  'fish-sauce', 'milk', 'noodles',
};
const groceryArtGroups = {'egg', 'tofu', 'veg', 'meat', 'fish', 'fruit', 'dairy', 'rice', 'pantry'};

_Draw _drawFor(String? key, String? group) =>
    _byKey[key] ??
    switch (group) {
      'egg' => _egg,
      'tofu' => _tofu,
      'veg' => _leafy,
      'meat' => _pork,
      'fish' => _fish,
      'fruit' => _apple,
      'dairy' => _milk,
      'rice' => _rice,
      'pantry' => _jar,
      _ => _basket,
    };

/// true = có hình riêng theo mã hoặc nhóm (false → giỏ chung).
bool groceryHasArt(String? key, String? group) => _byKey.containsKey(key) || groceryArtGroups.contains(group);

final Map<String, _Draw> _byKey = {
  'egg': _egg,
  'tofu': _tofu,
  'leafy': _leafy,
  'pork': _pork,
  'chicken': _chicken,
  'beef': _beef,
  'rice': _rice,
  'tomato': _tomato,
  'cucumber': _cucumber,
  'carrot': _carrot,
  'potato': _potato,
  'mushroom': _mushroom,
  'banana': _banana,
  'apple': _apple,
  'oil': _oil,
  'fish-sauce': _fishSauce,
  'milk': _milk,
  'noodles': _noodles,
};

/// Hình minh họa theo mã nguyên liệu (hoặc giỏ chung khi [productKey] null).
class GroceryArt extends StatelessWidget {
  const GroceryArt({super.key, this.productKey, this.group, this.size = 48});
  final String? productKey, group;
  final double size;

  @override
  Widget build(BuildContext context) => RepaintBoundary(
    child: CustomPaint(size: Size.square(size), painter: _ArtPainter(_drawFor(productKey, group), productKey ?? group ?? '')),
  );
}

class _ArtPainter extends CustomPainter {
  _ArtPainter(this.draw, this.id);
  final _Draw draw;
  final String id;

  @override
  void paint(Canvas canvas, Size size) {
    // Vẽ trên lưới 100×100 rồi co giãn
    canvas.save();
    canvas.scale(size.width / 100, size.height / 100);
    draw(canvas, const Size(100, 100));
    canvas.restore();
  }

  @override
  bool shouldRepaint(_ArtPainter old) => old.id != id;
}

/// Ô hình vuông bo góc cho một món: ảnh thật từ LinTin nếu có ([imageUrl]), không thì hình minh họa.
/// Kích thước cố định → ảnh tải chậm / lỗi không làm hàng nhảy; trong lúc chờ hiện minh họa.
class GroceryThumb extends StatelessWidget {
  const GroceryThumb({super.key, this.productKey, this.group, this.imageUrl, this.size = 48, this.label});
  final String? productKey, group, imageUrl, label;
  final double size;

  @override
  Widget build(BuildContext context) {
    final tint = groceryTint(group ?? groceryGroupOf(productKey));
    final dark = Theme.of(context).brightness == Brightness.dark;
    final art = Padding(
      padding: EdgeInsets.all(size * 0.12),
      child: GroceryArt(productKey: productKey, group: group, size: size * 0.76),
    );
    final url = imageUrl;
    final dpr = MediaQuery.devicePixelRatioOf(context);
    return Semantics(
      image: true,
      label: url == null ? 'Hình minh họa ${label ?? ''}'.trim() : 'Ảnh sản phẩm ${label ?? ''}'.trim(),
      child: Container(
        width: size,
        height: size,
        clipBehavior: Clip.antiAlias,
        decoration: BoxDecoration(
          color: url == null ? tint.withValues(alpha: dark ? 0.18 : 0.12) : Colors.white,
          borderRadius: BorderRadius.circular(size * 0.26),
        ),
        child: url == null
            ? art
            : Image.network(
                url,
                width: size,
                height: size,
                fit: BoxFit.contain,
                // Giải mã đúng cỡ hiển thị → ít RAM (bộ nhớ đệm ảnh của Flutter có giới hạn sẵn)
                cacheWidth: (size * dpr).round(),
                gaplessPlayback: true,
                frameBuilder: (_, child, frame, sync) => sync || frame != null
                    ? child
                    : ColoredBox(
                        color: tint.withValues(alpha: dark ? 0.18 : 0.12),
                        child: art,
                      ),
                errorBuilder: (_, _, _) => ColoredBox(
                  color: tint.withValues(alpha: dark ? 0.18 : 0.12),
                  child: art,
                ),
              ),
      ),
    );
  }
}

// ---------------- Các hình (lưới 100×100) ----------------

Paint _p(int c) => Paint()
  ..color = Color(c)
  ..isAntiAlias = true;

void _shine(Canvas c, Rect r) => c.drawOval(r, _p(0x66FFFFFF));

void _egg(Canvas c, Size s) {
  void one(Offset o, double w, double h, int base, int shade) {
    final r = Rect.fromCenter(center: o, width: w, height: h);
    c.drawOval(r, _p(base));
    c.drawOval(Rect.fromLTWH(r.left + w * 0.18, r.top + h * 0.45, w * 0.7, h * 0.5), _p(shade));
    _shine(c, Rect.fromLTWH(r.left + w * 0.22, r.top + h * 0.16, w * 0.22, h * 0.2));
  }

  one(const Offset(62, 50), 40, 52, 0xFFE9B97A, 0x33A0602A);
  one(const Offset(40, 60), 44, 56, 0xFFF4CF98, 0x33A0602A);
}

void _tofu(Canvas c, Size s) {
  final top = Path()
    ..moveTo(50, 22)
    ..lineTo(84, 36)
    ..lineTo(50, 50)
    ..lineTo(16, 36)
    ..close();
  final left = Path()
    ..moveTo(16, 36)
    ..lineTo(50, 50)
    ..lineTo(50, 80)
    ..lineTo(16, 66)
    ..close();
  final right = Path()
    ..moveTo(84, 36)
    ..lineTo(50, 50)
    ..lineTo(50, 80)
    ..lineTo(84, 66)
    ..close();
  c.drawPath(left, _p(0xFFF0DEB8));
  c.drawPath(right, _p(0xFFE4CB9C));
  c.drawPath(top, _p(0xFFFFF7E4));
  for (final d in const [Offset(40, 36), Offset(54, 32), Offset(60, 40)]) {
    c.drawCircle(d, 1.6, _p(0x33B08A4A));
  }
}

Path _leaf(Offset base, double len, double width, double angle) {
  final tip = base + Offset(math.cos(angle), math.sin(angle)) * len;
  final n = Offset(-math.sin(angle), math.cos(angle)) * width;
  final mid = base + (tip - base) * 0.5;
  return Path()
    ..moveTo(base.dx, base.dy)
    ..quadraticBezierTo((mid + n).dx, (mid + n).dy, tip.dx, tip.dy)
    ..quadraticBezierTo((mid - n).dx, (mid - n).dy, base.dx, base.dy)
    ..close();
}

void _leafy(Canvas c, Size s) {
  const base = Offset(50, 86);
  c.drawPath(_leaf(base, 62, 16, -math.pi / 2 - 0.45), _p(0xFF6CC47F));
  c.drawPath(_leaf(base, 62, 16, -math.pi / 2 + 0.45), _p(0xFF6CC47F));
  c.drawPath(_leaf(base, 70, 18, -math.pi / 2), _p(0xFF3DA35D));
  final vein = Paint()
    ..color = const Color(0xFF2B7A43)
    ..strokeWidth = 2.4
    ..strokeCap = StrokeCap.round;
  c.drawLine(base, const Offset(50, 24), vein);
  c.drawLine(base, const Offset(30, 34), vein..color = const Color(0xFF4E9F62));
  c.drawLine(base, const Offset(70, 34), vein);
}

void _pork(Canvas c, Size s) {
  final r = RRect.fromRectAndRadius(const Rect.fromLTWH(14, 28, 72, 46), const Radius.circular(14));
  c.drawRRect(r, _p(0xFFF08A80));
  c.save();
  c.clipRRect(r);
  for (final y in const [38.0, 56.0]) {
    c.drawRect(Rect.fromLTWH(10, y, 80, 7), _p(0xFFFBE3D6));
  }
  c.drawRect(const Rect.fromLTWH(10, 66, 80, 10), _p(0xFFE06A63));
  c.restore();
  _shine(c, const Rect.fromLTWH(22, 31, 18, 5));
}

void _chicken(Canvas c, Size s) {
  // Đùi gà: phần thịt + xương
  final bone = _p(0xFFFFF4E4);
  c.save();
  c.translate(50, 50);
  c.rotate(-0.7);
  c.drawRRect(RRect.fromRectAndRadius(const Rect.fromLTWH(-4, 6, 8, 34), const Radius.circular(4)), bone);
  c.drawCircle(const Offset(-5, 40), 6, bone);
  c.drawCircle(const Offset(5, 40), 6, bone);
  c.drawOval(const Rect.fromLTWH(-22, -36, 44, 50), _p(0xFFD9894B));
  c.drawOval(const Rect.fromLTWH(-16, -6, 34, 16), _p(0x33A0522D));
  _shine(c, const Rect.fromLTWH(-12, -28, 12, 10));
  c.restore();
}

void _beef(Canvas c, Size s) {
  final path = Path()
    ..moveTo(20, 44)
    ..cubicTo(18, 24, 52, 18, 70, 26)
    ..cubicTo(90, 34, 88, 62, 72, 72)
    ..cubicTo(56, 82, 22, 78, 20, 60)
    ..close();
  c.drawPath(path, _p(0xFFFAE6DA));
  c.save();
  c.translate(50, 50);
  c.scale(0.86);
  c.translate(-50, -50);
  c.drawPath(path, _p(0xFFC2453F));
  c.restore();
  final fat = Paint()
    ..color = const Color(0xAAFFE9E0)
    ..style = PaintingStyle.stroke
    ..strokeWidth = 2
    ..strokeCap = StrokeCap.round;
  c.drawPath(
    Path()
      ..moveTo(32, 44)
      ..quadraticBezierTo(48, 38, 62, 46),
    fat,
  );
  c.drawPath(
    Path()
      ..moveTo(38, 60)
      ..quadraticBezierTo(52, 54, 68, 58),
    fat,
  );
}

void _rice(Canvas c, Size s) {
  c.drawOval(const Rect.fromLTWH(18, 24, 64, 40), _p(0xFFFFFFFF));
  c.drawOval(const Rect.fromLTWH(24, 28, 52, 28), _p(0xFFF4F0E6));
  final rnd = math.Random(7);
  for (var i = 0; i < 14; i++) {
    c.drawOval(Rect.fromCenter(center: Offset(30 + rnd.nextDouble() * 40, 32 + rnd.nextDouble() * 18), width: 5, height: 2.6), _p(0xFFE6DDCB));
  }
  final bowl = Path()
    ..moveTo(12, 48)
    ..lineTo(88, 48)
    ..quadraticBezierTo(86, 84, 50, 84)
    ..quadraticBezierTo(14, 84, 12, 48)
    ..close();
  c.drawPath(bowl, _p(0xFF4F7CC9));
  c.drawRect(const Rect.fromLTWH(14, 52, 72, 4), _p(0xFF7FA3E0));
  c.drawRRect(RRect.fromRectAndRadius(const Rect.fromLTWH(38, 82, 24, 6), const Radius.circular(3)), _p(0xFF3C63A8));
}

void _tomato(Canvas c, Size s) {
  c.drawOval(const Rect.fromLTWH(16, 28, 68, 58), _p(0xFFE84A3C));
  c.drawOval(const Rect.fromLTWH(26, 56, 50, 26), _p(0x22000000));
  _shine(c, const Rect.fromLTWH(28, 38, 16, 10));
  final g = _p(0xFF3F9E4D);
  for (var i = 0; i < 5; i++) {
    final a = -math.pi / 2 + i * 2 * math.pi / 5;
    c.drawPath(_leaf(const Offset(50, 30), 14, 4, a), g);
  }
  c.drawRRect(RRect.fromRectAndRadius(const Rect.fromLTWH(48, 16, 4, 14), const Radius.circular(2)), g);
}

void _cucumber(Canvas c, Size s) {
  c.save();
  c.translate(50, 50);
  c.rotate(-0.6);
  c.drawRRect(RRect.fromRectAndRadius(const Rect.fromLTWH(-40, -11, 80, 22), const Radius.circular(11)), _p(0xFF3E9B4F));
  c.drawRRect(RRect.fromRectAndRadius(const Rect.fromLTWH(-36, -8, 70, 5), const Radius.circular(3)), _p(0x335FE07A));
  for (final x in const [-24.0, -8.0, 8.0, 24.0]) {
    c.drawCircle(Offset(x, 4), 1.6, _p(0xFF2C7039));
  }
  c.restore();
  c.drawCircle(const Offset(70, 72), 14, _p(0xFF3E9B4F));
  c.drawCircle(const Offset(70, 72), 11.5, _p(0xFFCDEBC1));
  for (var i = 0; i < 6; i++) {
    final a = i * math.pi / 3;
    c.drawCircle(const Offset(70, 72) + Offset(math.cos(a), math.sin(a)) * 5, 1.4, _p(0xFF8CC57F));
  }
}

void _carrot(Canvas c, Size s) {
  final g = _p(0xFF3F9E4D);
  c.drawPath(_leaf(const Offset(58, 30), 22, 6, -math.pi / 2 - 0.5), g);
  c.drawPath(_leaf(const Offset(58, 30), 24, 6, -math.pi / 2 + 0.1), _p(0xFF5DB86C));
  c.drawPath(_leaf(const Offset(58, 30), 20, 6, -math.pi / 2 + 0.6), g);
  final body = Path()
    ..moveTo(46, 26)
    ..quadraticBezierTo(70, 22, 70, 36)
    ..lineTo(30, 86)
    ..quadraticBezierTo(26, 88, 28, 82)
    ..close();
  c.drawPath(body, _p(0xFFF28C28));
  final line = Paint()
    ..color = const Color(0xFFD9701A)
    ..strokeWidth = 2
    ..strokeCap = StrokeCap.round;
  c.drawLine(const Offset(50, 44), const Offset(58, 46), line);
  c.drawLine(const Offset(42, 58), const Offset(50, 60), line);
  c.drawLine(const Offset(36, 72), const Offset(42, 73), line);
}

void _potato(Canvas c, Size s) {
  final body = Path()
    ..moveTo(22, 50)
    ..cubicTo(20, 30, 50, 22, 70, 30)
    ..cubicTo(88, 38, 86, 64, 70, 74)
    ..cubicTo(52, 84, 24, 76, 22, 50)
    ..close();
  c.drawPath(body, _p(0xFFC9A06A));
  c.drawOval(const Rect.fromLTWH(34, 56, 40, 16), _p(0x22704A1E));
  for (final d in const [Offset(40, 40), Offset(62, 38), Offset(52, 56), Offset(70, 58)]) {
    c.drawOval(Rect.fromCenter(center: d, width: 5, height: 3), _p(0xFF8E6A3A));
  }
  _shine(c, const Rect.fromLTWH(32, 34, 14, 7));
}

void _mushroom(Canvas c, Size s) {
  final stem = Paint()
    ..color = const Color(0xFFF6EBD3)
    ..strokeWidth = 3.2
    ..strokeCap = StrokeCap.round;
  const tops = [Offset(30, 20), Offset(40, 16), Offset(50, 14), Offset(60, 16), Offset(70, 20), Offset(36, 26), Offset(64, 26)];
  for (final t in tops) {
    c.drawLine(t, const Offset(50, 70), stem);
  }
  for (final t in tops) {
    c.drawOval(Rect.fromCenter(center: t, width: 8, height: 6), _p(0xFFFFF8EA));
  }
  c.drawRRect(RRect.fromRectAndRadius(const Rect.fromLTWH(36, 66, 28, 20), const Radius.circular(8)), _p(0xFFD8C39A));
  c.drawRect(const Rect.fromLTWH(36, 70, 28, 5), _p(0xFFE8746A));
}

void _banana(Canvas c, Size s) {
  final body = Path()
    ..moveTo(18, 40)
    ..quadraticBezierTo(30, 82, 80, 70)
    ..quadraticBezierTo(86, 66, 82, 62)
    ..quadraticBezierTo(40, 66, 26, 34)
    ..close();
  c.drawPath(body, _p(0xFFF7C948));
  c.drawPath(
    Path()
      ..moveTo(22, 42)
      ..quadraticBezierTo(36, 70, 78, 66),
    Paint()
      ..color = const Color(0xFFE2AE2A)
      ..style = PaintingStyle.stroke
      ..strokeWidth = 2.4,
  );
  c.drawRRect(RRect.fromRectAndRadius(const Rect.fromLTWH(16, 28, 9, 12), const Radius.circular(3)), _p(0xFF7A5A2A));
  c.drawCircle(const Offset(82, 64), 2.6, _p(0xFF5A4020));
}

void _apple(Canvas c, Size s) {
  final body = Path()
    ..moveTo(50, 34)
    ..cubicTo(64, 24, 88, 30, 86, 54)
    ..cubicTo(84, 78, 64, 90, 50, 82)
    ..cubicTo(36, 90, 16, 78, 14, 54)
    ..cubicTo(12, 30, 36, 24, 50, 34)
    ..close();
  c.drawPath(body, _p(0xFFE5484D));
  c.drawOval(const Rect.fromLTWH(26, 62, 48, 20), _p(0x22000000));
  _shine(c, const Rect.fromLTWH(24, 42, 12, 14));
  c.drawRRect(RRect.fromRectAndRadius(const Rect.fromLTWH(48, 18, 4, 16), const Radius.circular(2)), _p(0xFF7A5230));
  c.drawPath(_leaf(const Offset(52, 26), 18, 6, -0.5), _p(0xFF3F9E4D));
}

void _bottle(Canvas c, {required int liquid, required int cap, required int label, double neck = 12}) {
  final glass = Path()
    ..moveTo(50 - neck / 2, 14)
    ..lineTo(50 + neck / 2, 14)
    ..lineTo(50 + neck / 2, 30)
    ..quadraticBezierTo(70, 36, 70, 50)
    ..lineTo(70, 84)
    ..quadraticBezierTo(70, 90, 64, 90)
    ..lineTo(36, 90)
    ..quadraticBezierTo(30, 90, 30, 84)
    ..lineTo(30, 50)
    ..quadraticBezierTo(30, 36, 50 - neck / 2, 30)
    ..close();
  c.drawPath(glass, _p(0x33FFFFFF));
  c.save();
  c.clipPath(glass);
  c.drawRect(const Rect.fromLTWH(20, 38, 60, 60), _p(liquid));
  c.restore();
  c.drawRRect(RRect.fromRectAndRadius(Rect.fromLTWH(50 - neck / 2 - 2, 8, neck + 4, 10), const Radius.circular(3)), _p(cap));
  c.drawRRect(RRect.fromRectAndRadius(const Rect.fromLTWH(34, 56, 32, 20), const Radius.circular(4)), _p(label));
  _shine(c, const Rect.fromLTWH(34, 40, 6, 12));
}

void _oil(Canvas c, Size s) => _bottle(c, liquid: 0xFFF2C14E, cap: 0xFF3F9E4D, label: 0xFFFFFFFF, neck: 14);
void _fishSauce(Canvas c, Size s) => _bottle(c, liquid: 0xFFA0522D, cap: 0xFFD9443B, label: 0xFFFFF4DC, neck: 10);

void _milk(Canvas c, Size s) {
  final roof = Path()
    ..moveTo(30, 34)
    ..lineTo(50, 18)
    ..lineTo(70, 34)
    ..close();
  c.drawRect(const Rect.fromLTWH(46, 10, 8, 8), _p(0xFF5B8DEF));
  c.drawPath(roof, _p(0xFF5B8DEF));
  c.drawRect(const Rect.fromLTWH(30, 34, 40, 54), _p(0xFFFFFFFF));
  c.drawRect(const Rect.fromLTWH(30, 34, 6, 54), _p(0xFFE8EEF9));
  c.drawRRect(RRect.fromRectAndRadius(const Rect.fromLTWH(38, 50, 26, 22), const Radius.circular(5)), _p(0xFF5B8DEF));
  c.drawOval(const Rect.fromLTWH(44, 56, 14, 10), _p(0xFFFFFFFF));
}

void _noodles(Canvas c, Size s) {
  final strand = Paint()
    ..color = const Color(0xFFF1DFAE)
    ..style = PaintingStyle.stroke
    ..strokeWidth = 3
    ..strokeCap = StrokeCap.round;
  for (var i = 0; i < 6; i++) {
    final x = 28.0 + i * 9;
    final path = Path()..moveTo(x, 18);
    for (var y = 18.0; y < 84; y += 8) {
      path.quadraticBezierTo(x + ((y ~/ 8).isEven ? 3 : -3), y + 4, x, y + 8);
    }
    c.drawPath(path, strand);
  }
  c.drawRRect(RRect.fromRectAndRadius(const Rect.fromLTWH(22, 46, 56, 10), const Radius.circular(4)), _p(0xFFE8746A));
}

void _fish(Canvas c, Size s) {
  final body = Path()
    ..moveTo(16, 50)
    ..quadraticBezierTo(44, 22, 72, 50)
    ..quadraticBezierTo(44, 78, 16, 50)
    ..close();
  c.drawPath(
    Path()
      ..moveTo(68, 50)
      ..lineTo(88, 34)
      ..lineTo(84, 50)
      ..lineTo(88, 66)
      ..close(),
    _p(0xFF2F6FB0),
  );
  c.drawPath(body, _p(0xFF3C8DDB));
  c.drawOval(const Rect.fromLTWH(24, 50, 40, 12), _p(0x33FFFFFF));
  c.drawCircle(const Offset(28, 46), 3.2, _p(0xFFFFFFFF));
  c.drawCircle(const Offset(28.6, 46), 1.6, _p(0xFF1E3550));
}

void _jar(Canvas c, Size s) {
  c.drawRRect(RRect.fromRectAndRadius(const Rect.fromLTWH(26, 30, 48, 58), const Radius.circular(12)), _p(0xFFB9A7E0));
  c.drawRRect(RRect.fromRectAndRadius(const Rect.fromLTWH(30, 20, 40, 12), const Radius.circular(4)), _p(0xFF8E7CC3));
  c.drawRRect(RRect.fromRectAndRadius(const Rect.fromLTWH(34, 50, 32, 20), const Radius.circular(4)), _p(0xFFFFFFFF));
  _shine(c, const Rect.fromLTWH(32, 36, 6, 14));
}

void _basket(Canvas c, Size s) {
  // Quai
  c.drawPath(
    Path()
      ..moveTo(26, 48)
      ..quadraticBezierTo(50, 4, 74, 48),
    Paint()
      ..color = const Color(0xFFB07A3A)
      ..style = PaintingStyle.stroke
      ..strokeWidth = 5
      ..strokeCap = StrokeCap.round,
  );
  // Rau + cà chua nhô lên
  c.drawPath(_leaf(const Offset(40, 50), 26, 7, -math.pi / 2 - 0.4), _p(0xFF3DA35D));
  c.drawPath(_leaf(const Offset(44, 50), 24, 6, -math.pi / 2 + 0.2), _p(0xFF6CC47F));
  c.drawCircle(const Offset(62, 44), 10, _p(0xFFE84A3C));
  _shine(c, const Rect.fromLTWH(57, 38, 5, 4));
  // Thân giỏ
  final body = Path()
    ..moveTo(14, 46)
    ..lineTo(86, 46)
    ..lineTo(78, 86)
    ..quadraticBezierTo(77, 90, 72, 90)
    ..lineTo(28, 90)
    ..quadraticBezierTo(23, 90, 22, 86)
    ..close();
  c.drawPath(body, _p(0xFFD49A5A));
  final weave = Paint()
    ..color = const Color(0xFFB9803F)
    ..strokeWidth = 2.2;
  for (final y in const [58.0, 70.0, 82.0]) {
    c.drawLine(Offset(18, y), Offset(82, y), weave);
  }
  c.drawRRect(RRect.fromRectAndRadius(const Rect.fromLTWH(10, 42, 80, 8), const Radius.circular(4)), _p(0xFFC0844A));
}
