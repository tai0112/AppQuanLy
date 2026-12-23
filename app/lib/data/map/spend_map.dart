// Bản đồ chi tiêu — phần xử lý số liệu THUẦN DART (không phụ thuộc widget / bản đồ / mạng).
//
// Quy ước:
// - Số liệu lấy NGUYÊN từ [ReportEngine.locations] (cùng bộ lọc, cùng quy đổi, cùng nhóm 100 m, cùng txnIds) → tổng trên
//   bản đồ + phần chưa ghim luôn bằng tổng chi đủ điều kiện của khối "Chi theo địa điểm".
// - Gộp ghim theo mức zoom ([clusterPins]) CHỈ là cách hiển thị: mỗi nhóm kế toán nằm trong đúng một cụm → tổng không đổi khi zoom.
// - Không suy toạ độ từ tên, không geocode, không gửi gì đi đâu.
import 'dart:math' as math;

import '../../core/format.dart';
import '../models.dart';
import '../report/report_engine.dart';
import 'coords.dart';

export 'coords.dart';

/// Dữ liệu một màn bản đồ: chia các nhóm của báo cáo địa điểm thành phần vẽ được và phần chưa ghim (loại trừ nhau theo ID giao dịch).
class SpendMapModel {
  SpendMapModel._(this.report, this.pins, this.offMap, this.nameOnly);

  factory SpendMapModel.from(LocationReport r) {
    final pins = <LocationGroup>[], off = <LocationGroup>[], names = <LocationGroup>[];
    for (final g in r.groups) {
      if (!g.hasCoord) {
        names.add(g);
      } else if (g.lat!.abs() > mercatorMaxLat) {
        off.add(g);
      } else {
        pins.add(g);
      }
    }
    return SpendMapModel._(r, pins, off, names);
  }

  final LocationReport report;

  /// Nhóm có toạ độ vẽ được (đã sắp theo tổng giảm dần như báo cáo).
  final List<LocationGroup> pins;

  /// Toạ độ hợp lệ nhưng ngoài vùng Web Mercator (gần cực) — liệt kê, không tự dịch ghim.
  final List<LocationGroup> offMap;

  /// Chỉ có tên địa điểm (không có toạ độ dùng được).
  final List<LocationGroup> nameOnly;

  LocationGroup get unlocated => report.unlocated;
  double get total => report.total;
  Coverage get coverage => report.coverage;

  double get pinnedTotal => pins.fold(0.0, (s, g) => s + g.total);
  int get pinnedCount => pins.fold(0, (s, g) => s + g.count);

  /// Tổng chưa ghim = chỉ có tên + ngoài vùng bản đồ + chưa có vị trí / toạ độ lỗi.
  double get unpinnedTotal => [...nameOnly, ...offMap, unlocated].fold(0.0, (s, g) => s + g.total);
  int get unpinnedCount => [...nameOnly, ...offMap, unlocated].fold(0, (s, g) => s + g.count);

  bool get isEmpty => pins.isEmpty;

  /// Chỉ một phần chi tiêu có toạ độ.
  bool get partial => pins.isNotEmpty && unpinnedCount > 0;

  /// Khung bao các ghim (null khi không có ghim).
  ({double south, double west, double north, double east})? get bounds {
    if (pins.isEmpty) return null;
    var s = 90.0, w = 180.0, n = -90.0, e = -180.0;
    for (final g in pins) {
      s = math.min(s, g.lat!);
      n = math.max(n, g.lat!);
      w = math.min(w, g.lng!);
      e = math.max(e, g.lng!);
    }
    return (south: s, west: w, north: n, east: e);
  }
}

/// Một cụm ghim HIỂN THỊ ở một mức zoom (không phải một cửa hàng). [groups] = các nhóm kế toán 100 m bên trong.
class MapCluster {
  MapCluster(this.groups);
  final List<LocationGroup> groups;
  bool get single => groups.length == 1;
  double get total => groups.fold(0.0, (s, g) => s + g.total);
  int get count => groups.fold(0, (s, g) => s + g.count);
  double get lat => groups.fold(0.0, (s, g) => s + g.lat!) / groups.length;
  double get lng => groups.fold(0.0, (s, g) => s + g.lng!) / groups.length;

  /// Các nhóm bên trong trùng hẳn nhau trên màn hình ở zoom tối đa → không tách được bằng phóng to.
  bool inseparableAt(int maxZoom, {double minPx = 24}) {
    if (single) return false;
    final pts = [for (final g in groups) project(g.lat!, g.lng!, maxZoom)];
    for (final p in pts) {
      for (final o in pts) {
        if ((p.x - o.x).abs() > minPx || (p.y - o.y).abs() > minPx) return false;
      }
    }
    return true;
  }
}

/// Chiếu Web Mercator ra toạ độ điểm ảnh ở [zoom] (ô 256 px).
({double x, double y}) project(double lat, double lng, num zoom) {
  final scale = 256 * math.pow(2, zoom).toDouble();
  final clamped = lat.clamp(-mercatorMaxLat, mercatorMaxLat);
  final s = math.sin(clamped * math.pi / 180);
  final x = (lng + 180) / 360 * scale;
  final y = (0.5 - math.log((1 + s) / (1 - s)) / (4 * math.pi)) * scale;
  return (x: x, y: y);
}

/// Gộp ghim theo lưới điểm ảnh [cellPx] ở mức zoom nguyên [zoom]. Mỗi nhóm thuộc đúng một cụm → Σ cụm = Σ ghim ở mọi zoom.
/// Chỉ gọi khi đổi mức zoom nguyên (không gọi theo từng khung hình khi kéo).
List<MapCluster> clusterPins(List<LocationGroup> pins, int zoom, {double cellPx = 64}) {
  final cells = <(int, int), List<LocationGroup>>{};
  for (final g in pins) {
    final p = project(g.lat!, g.lng!, zoom);
    cells.putIfAbsent((p.x ~/ cellPx, p.y ~/ cellPx), () => []).add(g);
  }
  final out = [for (final l in cells.values) MapCluster(l)];
  out.sort((a, b) => b.total.compareTo(a.total));
  return out;
}

/// Mức màu ghim. Chỉ có thang cho VND (đề xuất của kế hoạch); tiền khác dùng màu theme ([neutral]).
enum PinTier { low, mid, high, top, neutral }

PinTier pinTier(double amount, String baseCurrency) {
  if (baseCurrency != 'VND') return PinTier.neutral;
  if (amount < 100000) return PinTier.low;
  if (amount < 500000) return PinTier.mid;
  if (amount < 1000000) return PinTier.high;
  return PinTier.top;
}

/// Nhãn rút gọn trên ghim: "85k", "1.2tr". Ẩn tiền → "•••".
String pinLabel(double amount, {required bool hide}) => hide ? '•••' : Fmt.compact(amount);

/// Cường độ lớp nhiệt (0–1) theo tổng chi đã quy đổi, căn bậc hai để điểm nhỏ vẫn thấy. Tính trên máy, không gửi đi đâu.
List<({double lat, double lng, double weight})> heatPoints(List<LocationGroup> pins) {
  if (pins.isEmpty) return const [];
  final maxV = pins.fold(0.0, (m, g) => math.max(m, g.total));
  if (maxV <= 0) return const [];
  return [for (final g in pins) (lat: g.lat!, lng: g.lng!, weight: math.sqrt(g.total / maxV))];
}

/// Địa điểm đã lưu trên máy (tên + toạ độ gần nhất nếu có) — nguồn gợi ý khi nhập tay, không gọi dịch vụ tìm kiếm.
class SavedPlace {
  SavedPlace(this.name, this.lat, this.lng, this.count, this.lastAt);
  final String name;
  final double? lat, lng;
  final int count;
  final DateTime lastAt;
  bool get hasCoord => lat != null;
}

/// Danh sách tên địa điểm đã lưu (không phân biệt hoa thường), mới nhất trước. Toạ độ lấy từ lần gần nhất có toạ độ hợp lệ.
List<SavedPlace> savedPlaces(Iterable<Txn> txns) {
  final by = <String, ({String name, double? lat, double? lng, int count, DateTime last, DateTime? coordAt})>{};
  for (final t in txns) {
    final name = t.location?.trim();
    if (name == null || name.isEmpty) continue;
    final k = name.toLowerCase();
    final at = t.occurredAt;
    final c = txnCoord(t);
    final o = by[k];
    if (o == null) {
      by[k] = (name: name, lat: c?.lat, lng: c?.lng, count: 1, last: at, coordAt: c == null ? null : at);
      continue;
    }
    final takeCoord = c != null && (o.coordAt == null || at.isAfter(o.coordAt!));
    by[k] = (
      name: at.isAfter(o.last) ? name : o.name,
      lat: takeCoord ? c.lat : o.lat,
      lng: takeCoord ? c.lng : o.lng,
      count: o.count + 1,
      last: at.isAfter(o.last) ? at : o.last,
      coordAt: takeCoord ? at : o.coordAt,
    );
  }
  final out = [for (final v in by.values) SavedPlace(v.name, v.lat, v.lng, v.count, v.last)];
  out.sort((a, b) => b.lastAt.compareTo(a.lastAt));
  return out;
}

/// Tìm trong địa điểm đã lưu (bỏ dấu, không phân biệt hoa thường).
List<SavedPlace> searchPlaces(List<SavedPlace> all, String query, {int limit = 20}) {
  final q = Fmt.fold(query.trim());
  if (q.isEmpty) return all.take(limit).toList();
  return all.where((p) => Fmt.fold(p.name).contains(q)).take(limit).toList();
}

/// Nhãn toạ độ theo quy ước của app (khi không có tên địa chỉ).
String coordLabel(double lat, double lng) => '${lat.toStringAsFixed(5)}, ${lng.toStringAsFixed(5)}';
