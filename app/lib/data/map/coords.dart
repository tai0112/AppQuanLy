// Chuẩn hoá toạ độ đọc từ dữ liệu giao dịch — dùng chung cho báo cáo địa điểm và bản đồ (thuần Dart).
import '../models.dart';

/// Vĩ độ tối đa vẽ được trên nền Web Mercator (ô tile OSM). Điểm ngoài khoảng này vẫn là toạ độ hợp lệ nhưng không đặt ghim.
const mercatorMaxLat = 85.05112878;

/// Kết quả chuẩn hoá toạ độ của một bản ghi.
enum CoordIssue {
  /// Hai số hữu hạn, trong phạm vi.
  ok,

  /// Không có toạ độ (một hoặc cả hai trường trống).
  missing,

  /// Có giá trị nhưng không dùng được: chuỗi lỗi, NaN / vô cực, ngoài −90…90 / −180…180.
  invalid,

  /// Đúng (0, 0): giá trị mặc định lỗi phổ biến (biến chưa gán) — không vẽ ghim. Một trục bằng 0 vẫn hợp lệ.
  nullIsland,
}

/// Đọc toạ độ từ giá trị thô (số hoặc chuỗi số). KHÔNG biến giá trị thiếu / lỗi thành 0.
({double lat, double lng, CoordIssue issue}) normalizeCoord(Object? rawLat, Object? rawLng) {
  double? read(Object? v) => switch (v) {
    final num n => n.toDouble(),
    final String s when s.trim().isNotEmpty => double.tryParse(s.trim()) ?? double.nan,
    _ => null,
  };
  final lat = read(rawLat), lng = read(rawLng);
  if (lat == null || lng == null) {
    // Một trục có số mà trục kia trống → dữ liệu hỏng, không phải "chưa có vị trí".
    final half = (lat != null && lat.isFinite) || (lng != null && lng.isFinite);
    return (lat: double.nan, lng: double.nan, issue: half || (lat?.isNaN ?? false) || (lng?.isNaN ?? false) ? CoordIssue.invalid : CoordIssue.missing);
  }
  if (!lat.isFinite || !lng.isFinite || lat < -90 || lat > 90 || lng < -180 || lng > 180) {
    return (lat: double.nan, lng: double.nan, issue: CoordIssue.invalid);
  }
  if (lat == 0 && lng == 0) return (lat: double.nan, lng: double.nan, issue: CoordIssue.nullIsland);
  return (lat: lat, lng: lng, issue: CoordIssue.ok);
}

/// Toạ độ dùng được của giao dịch (null = không vẽ được).
({double lat, double lng})? txnCoord(Txn t) {
  final c = normalizeCoord(t.m['latitude'], t.m['longitude']);
  return c.issue == CoordIssue.ok ? (lat: c.lat, lng: c.lng) : null;
}
