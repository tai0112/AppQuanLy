// Đọc theo bố cục: ghép dòng OCR theo hàng (khung bao giả lập — không chứng minh ML Kit thật đọc đúng).
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:lht_money/data/ocr.dart';
import 'package:lht_money/data/ocr_layout.dart';

void main() {
  OcrLineBox box(String t, double l, double top, {double w = 200, double h = 30}) => OcrLineBox(t, l, top, l + w, top + h);

  test('B04 nhãn bên trái, giá trị bên phải bị ML Kit trả đảo thứ tự / khác khối → ghép lại cùng hàng', () {
    final boxes = [
      box('-90,000 VND', 600, 300),
      box('108,073,570 VND', 600, 350),
      box('BIDV xin thông báo tới Quý khách', 40, 200, w: 700),
      box('Số tiền GD:', 40, 302),
      box('Số dư cuối:', 40, 352),
    ];
    expect(layoutText(boxes), 'BIDV xin thông báo tới Quý khách\nSố tiền GD:  -90,000 VND\nSố dư cuối:  108,073,570 VND');
    // Đọc theo thứ tự ML Kit (giá trị trước nhãn) dễ lấy nhầm số dư; theo bố cục thì đúng
    final r = OcrNumberParser.parseLayout('-90,000 VND\n108,073,570 VND\nBIDV xin thông báo tới Quý khách\nSố tiền GD:\nSố dư cuối:', boxes);
    expect(r.bestAmount, 90000);
    expect(r.direction, MoneyDirection.outflow);
    expect(r.candidates, isNot(contains(108073570)));
  });

  test('I10 hai cột nhãn / giá trị, dòng hơi lệch (ảnh nghiêng nhẹ)', () {
    final boxes = [
      box('Tạm tính', 30, 100),
      box('100.000', 500, 108),
      box('VAT', 30, 140),
      box('10.000', 500, 146),
      box('Tổng cộng', 30, 180),
      box('110.000', 500, 186),
    ];
    expect(layoutText(boxes).split('\n'), ['Tạm tính  100.000', 'VAT  10.000', 'Tổng cộng  110.000']);
    expect(OcrNumberParser.parseLayout('', boxes).bestAmount, 110000);
  });

  test('dòng chồng ngang (hai dòng xếp chồng sát nhau) không bị gộp', () {
    final boxes = [box('Dòng một', 30, 100, h: 30), box('Dòng hai', 30, 118, h: 30)];
    expect(layoutText(boxes), 'Dòng một\nDòng hai');
  });

  test('không có khung bao → đọc văn bản gốc; bố cục không ra số tiền → thử văn bản gốc', () {
    expect(OcrNumberParser.parseLayout('Tổng cộng: 45.000 đ', const []).bestAmount, 45000);
    final r = OcrNumberParser.parseLayout('Tổng cộng: 45.000 đ', [box('Cảm ơn quý khách', 0, 0)]);
    expect(r.bestAmount, 45000);
  });

  test('I06 nhận định dạng ảnh theo nội dung (đặt đúng đuôi tệp tạm)', () {
    expect(OcrService.imageExtension(Uint8List.fromList([0xFF, 0xD8, 0xFF, 0xE0])), 'jpg');
    expect(OcrService.imageExtension(Uint8List.fromList([0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A])), 'png');
    expect(OcrService.imageExtension(Uint8List.fromList('RIFF\x00\x00\x00\x00WEBP'.codeUnits)), 'webp');
    expect(OcrService.imageExtension(Uint8List.fromList('\x00\x00\x00\x18ftypheic'.codeUnits)), 'heic');
    expect(OcrService.imageExtension(Uint8List.fromList([1, 2, 3])), 'jpg');
  });
}
