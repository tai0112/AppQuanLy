// Chấm điểm bộ đọc hoá đơn trên bộ dữ liệu hoá đơn thật (văn bản OCR + nhãn tổng tiền).
// Dữ liệu KHÔNG nằm trong repo: đặt đường dẫn file JSON vào biến môi trường LHT_RECEIPT_BENCH
// (mỗi phần tử: {id, text, total, totals, seller, timestamp}). Không có file → bỏ qua (báo "skip" thật, không tính là đạt).
// Chỉ số: đúng tổng (bỏ trống tính là trượt), tự điền SAI (độ chính xác khi có điền), bỏ trống, có trong gợi ý.
// LHT_RECEIPT_BENCH_MIN=<phần trăm> → test thất bại nếu tỉ lệ đúng tổng thấp hơn ngưỡng (chặn hồi quy).
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:lht_money/data/ocr.dart';

void main() {
  final path = Platform.environment['LHT_RECEIPT_BENCH'];
  final file = path == null ? null : File(path);

  test('độ chính xác đọc tổng tiền trên hoá đơn thật', () {
    final items = (jsonDecode(file!.readAsStringSync()) as List).cast<Map<String, dynamic>>();
    var best = 0, inCand = 0, wrong = 0, blank = 0;
    final misses = <String>[];
    for (final it in items) {
      final total = (it['total'] as num).toDouble();
      final ok = (it['totals'] as List).map((e) => (e as num).toDouble()).toSet();
      final r = OcrNumberParser.parseReceiptText(it['text'] as String);
      if (r.bestAmount != null && ok.contains(r.bestAmount)) {
        best++;
      } else {
        if (r.bestAmount == null) {
          blank++;
        } else {
          wrong++;
        }
      }
      if ((r.bestAmount == null || !ok.contains(r.bestAmount)) && misses.length < 25) {
        misses.add('${it['id']}: đúng=$total, đọc=${r.bestAmount}, gợi ý=${r.candidates}');
      }
      if (r.candidates.any(ok.contains)) inCand++;
    }
    final n = items.length;
    // ignore: avoid_print
    String pct(int v, int of) => of == 0 ? 'N/A' : '${(v * 100 / of).toStringAsFixed(1)}%';
    // ignore: avoid_print
    print(
      'HOÁ ĐƠN: $n · đúng tổng tiền ${pct(best, n)} · tự điền sai ${pct(wrong, n)} (độ chính xác khi điền ${pct(best, best + wrong)}) · '
      'bỏ trống ${pct(blank, n)} · có trong gợi ý ${pct(inCand, n)}',
    );
    // ignore: avoid_print
    print('SAI MẪU:\n${misses.join('\n')}');
    final min = double.tryParse(Platform.environment['LHT_RECEIPT_BENCH_MIN'] ?? '');
    if (min != null) expect(best * 100 / n, greaterThanOrEqualTo(min), reason: 'tỉ lệ đúng tổng tiền thấp hơn ngưỡng');
  }, skip: file == null || !file.existsSync() ? 'chưa có dữ liệu chấm điểm (LHT_RECEIPT_BENCH)' : false);
}
