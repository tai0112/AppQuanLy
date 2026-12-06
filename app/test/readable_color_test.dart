// Chữ trắng trên avatar (màu tự gán theo tên) và chip trong hero chi tiết lịch phải đạt tương phản ≥ 4.5:1.
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:lht_money/core/theme.dart';
import 'package:lht_money/data/home_style.dart';
import 'package:lht_money/features/social.dart';

void main() {
  test('Mọi màu bảng màu avatar / màu lịch sáng → chữ trắng ≥ 4.5:1', () {
    final colors = [
      const Color(0xFFFFC53D),
      const Color(0xFF8D8D86),
      const Color(0xFF0090FF),
      const Color(0xFFF4A6C6),
      const Color(0xFFFFFFFF),
      ...AppColors.autoPalette,
      for (final n in ['An', 'Bình', 'Cường', 'Dung', 'Hà', 'Khánh', 'Linh', 'Minh', 'Nga', 'Phúc', 'Quân', 'Tú', 'Vy', 'Yến']) avatarColor(n),
    ];
    for (final c in colors) {
      expect(contrastRatio(Colors.white, whiteReadable(c)), greaterThanOrEqualTo(4.5), reason: colorHex(c));
    }
  });

  test('Màu đã đủ đậm giữ nguyên', () {
    const dark = Color(0xFF1B3A6B);
    expect(whiteReadable(dark), dark);
  });
}
