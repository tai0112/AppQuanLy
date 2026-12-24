// Bản đồ V6 — các lớp tuỳ chọn CÁ NHÂN trên bản đồ chi tiêu (kế hoạch §7). Chỉ dựng lớp có dữ liệu thật trên máy:
//  • Lịch trình: lịch của CHÍNH MÌNH có toạ độ (vd điểm hẹn V5 đã "Thêm vào lịch trình"), sắp diễn ra trong 30 ngày.
//  • Thời tiết: tỉnh / thành người dùng tự chọn trong mục Thời tiết (chế độ thủ công). Chế độ GPS không lưu toạ độ → không vẽ.
// Không gọi mạng, không định vị: chỉ đọc dữ liệu đã có. Lớp bạn bè (bản đồ bạn bè, vị trí trực tiếp) KHÔNG trộn vào đây.
import '../local_store.dart' show E, LocalStore;
import '../models.dart' show EventRec;
import '../weather.dart' show WeatherMode, WeatherPrefs;
import '../weather_places.dart' show weatherPlaceByCode;
import 'coords.dart';

class MapEventPoint {
  const MapEventPoint({required this.id, required this.title, required this.startAt, required this.lat, required this.lng, this.location});
  final String id, title;
  final DateTime startAt;
  final double lat, lng;
  final String? location;
}

/// Lịch có toạ độ hợp lệ, của [ownerId] (lịch người khác chia sẻ cho mình không vào lớp cá nhân), chưa kết thúc và bắt đầu
/// trong [window] tới. Sắp theo giờ bắt đầu; tối đa [limit] điểm để bản đồ không rối.
List<MapEventPoint> upcomingEventPoints(
  Iterable<Map<String, dynamic>> events, {
  required String ownerId,
  required DateTime now,
  Duration window = const Duration(days: 30),
  int limit = 50,
}) {
  final out = <MapEventPoint>[];
  final until = now.add(window);
  for (final m in events) {
    if (m['deletedAt'] != null) continue;
    final e = EventRec(m);
    if (e.userId.isNotEmpty && e.userId != ownerId) continue;
    final c = normalizeCoord(m['latitude'], m['longitude']);
    if (c.issue != CoordIssue.ok) continue;
    final end = e.endAt ?? e.startAt;
    if (end.isBefore(now) || e.startAt.isAfter(until)) continue;
    out.add(MapEventPoint(id: e.id, title: e.title, startAt: e.startAt, lat: c.lat, lng: c.lng, location: e.location));
  }
  out.sort((a, b) => a.startAt.compareTo(b.startAt));
  return out.length > limit ? out.sublist(0, limit) : out;
}

List<MapEventPoint> upcomingEventPointsOf(LocalStore store, String ownerId, DateTime now) =>
    upcomingEventPoints(store.all(E.events), ownerId: ownerId, now: now);

/// Điểm thời tiết đã chọn: chỉ chế độ thủ công (tỉnh / thành tự chọn, toạ độ trung tâm hành chính công khai).
({String code, String name, double lat, double lng})? weatherSpotOf(WeatherPrefs p) {
  if (p.mode != WeatherMode.manual) return null;
  final place = weatherPlaceByCode(p.placeCode);
  if (place == null) return null;
  return (code: place.code, name: place.name, lat: place.lat, lng: place.lon);
}
