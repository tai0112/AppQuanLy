// Map V3 — phát lại chi tiêu theo thời gian (thuần Dart).
//
// - Chỉ hiển thị điểm theo THỜI ĐIỂM GHI của từng giao dịch; không dựng lộ trình. Nét nối tuỳ chọn chỉ là "Thứ tự ghi nhận".
// - Tổng luỹ kế gồm mọi khoản chi đủ điều kiện (kể cả khoản không có toạ độ, đếm riêng) → ở bước cuối đúng bằng tổng của bản đồ
//   (tổng ghim + chưa ghim) — phát lại không làm đổi tổng.
// - Dựng MỘT lần cho (bộ lọc, vùng, đơn vị); mỗi bước chỉ là cắt tiền tố của danh sách đã sắp → không gom cụm lại theo khung hình.
import 'dart:math' as math;

import '../models.dart';
import '../report/report_engine.dart';
import 'coords.dart';
import 'regions.dart';

/// Thang thời gian: cả kỳ theo từng ngày ("Tháng"), hoặc một ngày theo từng giờ ("Ngày").
enum ReplayUnit { day, hour }

class ReplayEvent {
  ReplayEvent(this.id, this.at, this.value, this.lat, this.lng);
  final String id;
  final DateTime at;
  final double value;

  /// null = khoản không có toạ độ dùng được (chỉ vào tổng luỹ kế).
  final double? lat, lng;
  bool get hasCoord => lat != null && lat!.abs() <= mercatorMaxLat;
}

class ReplayModel {
  ReplayModel._(this.unit, this.stepStarts, this.end, this.events, this.coverage);

  final ReplayUnit unit;

  /// Mốc bắt đầu của từng bước; bước i bao [stepStarts[i], stepStarts[i+1]) (bước cuối tới [end]).
  final List<DateTime> stepStarts;
  final DateTime end;

  /// Khoản chi đã sắp theo thời điểm (ổn định theo id khi trùng giờ).
  final List<ReplayEvent> events;
  final Coverage coverage;

  int get steps => stepStarts.length;
  DateTime stepEnd(int i) => i + 1 < stepStarts.length ? stepStarts[i + 1] : end;

  double get total => events.fold(0.0, (s, e) => s + e.value);

  /// Số khoản đã ghi tới HẾT bước [i] (tìm nhị phân, không duyệt lại).
  int countThrough(int i) {
    if (steps == 0) return 0;
    final limit = stepEnd(i.clamp(0, steps - 1));
    var lo = 0, hi = events.length;
    while (lo < hi) {
      final mid = (lo + hi) >> 1;
      if (events[mid].at.isBefore(limit)) {
        lo = mid + 1;
      } else {
        hi = mid;
      }
    }
    return lo;
  }

  /// Tổng luỹ kế + số khoản (và số khoản không có toạ độ) tới hết bước [i].
  ({double total, int count, int noCoord}) through(int i) {
    final n = countThrough(i);
    var s = 0.0;
    var nc = 0;
    for (var k = 0; k < n; k++) {
      s += events[k].value;
      if (!events[k].hasCoord) nc++;
    }
    return (total: s, count: n, noCoord: nc);
  }

  /// Khoản có toạ độ tới hết bước [i], theo thứ tự ghi.
  List<ReplayEvent> visibleThrough(int i) => [
    for (final e in events.take(countThrough(i)))
      if (e.hasCoord) e,
  ];

  /// Dựng phát lại cho bộ lọc [q] (cùng kỳ / tài khoản / danh mục / quy đổi với bản đồ) và vùng [region] (nếu có).
  /// [unit] = hour: [day] là ngày được phát (mặc định ngày cuối có chi trong kỳ).
  static ReplayModel build(ReportEngine e, ReportFilter q, {MapRegion? region, ReplayUnit unit = ReplayUnit.day, DateTime? day}) {
    final p = e.period(q);
    final cov = Coverage();
    final all = <ReplayEvent>[];
    for (final t in e.select(q, p.from, p.actualTo)) {
      if (t.type != TxType.expense) continue;
      final c = txnCoord(t);
      if (region != null && (c == null || !region.contains(c.lat, c.lng))) continue;
      final v = e.baseOf(t);
      if (v == null) {
        cov.miss(t.currencyCode, t.amount);
        continue;
      }
      all.add(ReplayEvent(t.id, e.f.at(t), v, c?.lat, c?.lng));
    }
    return assemble(all, cov, from: p.from, to: p.actualTo, unit: unit, day: day);
  }

  /// Dựng phát lại từ danh sách khoản đã quy đổi [events] cho khoảng [from, to) (Map V4: chuyến đi — khoản đặt trước nằm trước
  /// [from] được tính vào bước đầu, khoản không phải nơi đã đến truyền toạ độ null để chỉ vào tổng luỹ kế).
  static ReplayModel assemble(
    List<ReplayEvent> events,
    Coverage cov, {
    required DateTime from,
    required DateTime to,
    ReplayUnit unit = ReplayUnit.day,
    DateTime? day,
  }) {
    final all = [...events]..sort((a, b) => a.at != b.at ? a.at.compareTo(b.at) : a.id.compareTo(b.id));
    final p = (from: from, actualTo: to);
    if (unit == ReplayUnit.hour) {
      final last = all.isEmpty ? p.from : all.last.at;
      final d = day ?? DateTime(last.year, last.month, last.day);
      final from = DateTime(d.year, d.month, d.day), to = DateTime(d.year, d.month, d.day + 1);
      return ReplayModel._(
        unit,
        [for (var h = 0; h < 24; h++) DateTime(d.year, d.month, d.day, h)],
        to,
        [
          for (final x in all)
            if (!x.at.isBefore(from) && x.at.isBefore(to)) x,
        ],
        cov,
      );
    }
    final starts = <DateTime>[];
    for (var d = p.from; d.isBefore(p.actualTo); d = DateTime(d.year, d.month, d.day + 1)) {
      starts.add(d);
    }
    return ReplayModel._(unit, starts, starts.isEmpty ? p.from : p.actualTo, all, cov);
  }

  /// Bước có khoản chi cuối cùng (vị trí bắt đầu hợp lý khi mở). 0 khi trống.
  int get lastActiveStep {
    if (events.isEmpty || steps == 0) return math.max(0, steps - 1);
    final at = events.last.at;
    for (var i = steps - 1; i >= 0; i--) {
      if (!at.isBefore(stepStarts[i])) return i;
    }
    return 0;
  }
}
