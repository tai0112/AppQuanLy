// Map V3 — giải thích biến động chi tiêu (thuần Dart).
//
// So sánh kỳ đang xem với kỳ so sánh của ReportEngine (cùng bộ lọc tài khoản / danh mục, kỳ liền trước; kỳ chưa hết thì cắt cùng
// số ngày đã qua) và — nếu có — cùng một vùng (lọc từng giao dịch theo toạ độ của chính nó). Phân rã:
//   chênh lệch = (n1 − n0) × bình quân cũ   [do số khoản]
//              + n1 × (bình quân mới − bình quân cũ)   [do mức chi bình quân mỗi khoản]
// Phần "do số khoản" làm tròn tới đơn vị tiền nhỏ nhất của tiền chính; phần bình quân = chênh lệch − phần số khoản → hai phần
// cộng lại luôn đúng bằng chênh lệch. Không có dữ liệu từng mặt hàng nên KHÔNG kết luận "tăng giá".
import '../logic.dart' show roundTo;
import '../models.dart';
import '../report/report_engine.dart';
import 'regions.dart';

enum ChangeKind {
  /// Kỳ trước = 0, kỳ này > 0.
  isNew,

  /// Kỳ này = 0, kỳ trước > 0.
  stopped,

  /// Cả hai kỳ đều không có khoản chi.
  none,

  /// Cả hai kỳ đều có khoản chi → có phân rã.
  changed,
}

class ChangeExplanation {
  ChangeExplanation({required this.period, required this.previous, required this.now, required this.then, required this.coverage, required this.decimals});

  final ReportPeriod period;

  /// Kỳ so sánh thực dùng (đã cắt cùng số ngày nếu kỳ hiện tại chưa hết).
  final ReportPeriod previous;
  final TxnBucket now, then;
  final Coverage coverage;
  final int decimals;

  double get delta => now.total - then.total;

  ChangeKind get kind => then.count == 0
      ? (now.count == 0 ? ChangeKind.none : ChangeKind.isNew)
      : now.count == 0
      ? ChangeKind.stopped
      : ChangeKind.changed;

  /// Phần do số khoản: (n1 − n0) × bình quân kỳ trước (làm tròn tới đơn vị nhỏ nhất). null khi không phân rã được.
  double? get countEffect => kind == ChangeKind.changed ? roundTo((now.count - then.count) * then.average!, decimals) : null;

  /// Phần do mức bình quân mỗi khoản = chênh lệch − phần số khoản (tổng hai phần đúng bằng chênh lệch).
  double? get averageEffect => kind == ChangeKind.changed ? roundTo(delta - countEffect!, decimals) : null;

  /// Số ngày hai kỳ khác nhau → giao diện phải ghi rõ hai khoảng ngày.
  bool get lengthsDiffer => _days(period) != _days(previous);

  static int _days(ReportPeriod p) =>
      DateTime.utc(p.actualTo.year, p.actualTo.month, p.actualTo.day).difference(DateTime.utc(p.from.year, p.from.month, p.from.day)).inDays;
  int get daysNow => _days(period);
  int get daysThen => _days(previous);

  /// ID các khoản của kỳ này (mới nhất trước khi giao diện sắp) — "Xem N khoản" mở đúng danh sách này.
  List<String> get currentIds => now.ids;
}

/// Giải thích biến động chi của [q] (và vùng [region] nếu có). null = không có kỳ so sánh (kỳ chưa bắt đầu).
ChangeExplanation? explainChange(ReportEngine e, ReportFilter q, {MapRegion? region}) {
  final cp = e.comparePeriod(q.copyWith(compare: CompareMode.previous));
  if (cp == null) return null;
  final p = e.period(q);
  final cov = Coverage();
  TxnBucket bucket(DateTime from, DateTime to) {
    final b = TxnBucket();
    for (final t in e.select(q, from, to)) {
      if (t.type != TxType.expense) continue;
      if (region != null && !region.containsTxn(t)) continue;
      final v = e.baseOf(t);
      if (v == null) {
        cov.miss(t.currencyCode, t.amount);
        continue;
      }
      b.add(t.id, v);
    }
    return b;
  }

  return ChangeExplanation(
    period: p,
    previous: cp,
    now: bucket(p.from, p.actualTo),
    then: bucket(cp.from, cp.actualTo),
    coverage: cov,
    decimals: e.f.decimalsOf(e.base).clamp(0, 8),
  );
}
