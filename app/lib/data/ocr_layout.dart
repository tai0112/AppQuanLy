// Dựng lại văn bản OCR theo BỐ CỤC (thuần Dart, test được không cần ML Kit).
// ML Kit trả các khối chữ theo thứ tự riêng của nó — nhãn bên trái và giá trị bên phải cùng một hàng có thể nằm ở hai khối
// khác nhau, thậm chí đảo thứ tự. Ở đây các dòng được xếp lại theo hàng (chồng lấn chiều dọc) rồi trái → phải,
// để bộ đọc hoá đơn thấy "Số tiền GD: -90,000 VND" trên cùng một dòng.

/// Một dòng chữ OCR và khung bao (toạ độ ảnh, đã đúng chiều).
class OcrLineBox {
  const OcrLineBox(this.text, this.left, this.top, this.right, this.bottom);
  final String text;
  final double left, top, right, bottom;
  double get height => bottom - top;
  double get centerY => (top + bottom) / 2;
}

/// Ghép các dòng thành văn bản theo hàng. Hai dòng cùng hàng khi phần chồng lấn dọc ≥ 50% chiều cao dòng thấp hơn
/// và không chồng lên nhau theo chiều ngang. Dòng trống bị bỏ.
String layoutText(List<OcrLineBox> boxes) {
  final items = [
    for (final b in boxes)
      if (b.text.trim().isNotEmpty && b.height > 0) b,
  ]..sort((a, b) => a.centerY.compareTo(b.centerY));
  final rows = <List<OcrLineBox>>[];
  for (final b in items) {
    List<OcrLineBox>? target;
    // Chỉ so với vài hàng gần nhất (đã sắp theo chiều dọc)
    for (var i = rows.length - 1; i >= 0 && i >= rows.length - 3; i--) {
      final row = rows[i];
      final ref = row.first;
      final overlap = (b.bottom < ref.bottom ? b.bottom : ref.bottom) - (b.top > ref.top ? b.top : ref.top);
      final minH = b.height < ref.height ? b.height : ref.height;
      final clashes = row.any((o) => b.left < o.right && o.left < b.right); // chồng ngang → hai dòng khác nhau
      if (overlap >= minH * 0.5 && !clashes) {
        target = row;
        break;
      }
    }
    if (target == null) {
      rows.add([b]);
    } else {
      target.add(b);
    }
  }
  return [for (final r in rows) ((r..sort((a, b) => a.left.compareTo(b.left))).map((b) => b.text.trim()).join('  '))].join('\n');
}
