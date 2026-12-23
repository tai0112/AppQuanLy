// Map V3 — vùng phân tích (thuần Dart, không phụ thuộc widget / bản đồ / mạng).
//
// Quy ước:
// - Ba loại vùng: khung đang nhìn (hình chữ nhật theo kinh / vĩ độ), đường tròn quanh một điểm (bán kính tính theo mặt cầu),
//   đa giác tự vẽ (cạnh thẳng trên nền Web Mercator — đúng như hình người dùng thấy trên bản đồ).
// - Điểm nằm ĐÚNG trên biên được tính là ở trong vùng (một lần, không bị bỏ cũng không bị đếm đôi).
// - Đa giác tự cắt / trùng đỉnh / diện tích bằng 0 bị từ chối ([polygonProblem]).
// - Lọc TỪNG giao dịch theo toạ độ của chính nó, trước khi gom nhóm ghim (ReportEngine.locations(within: …)). Khoản không có
//   toạ độ dùng được không bao giờ được xếp vào vùng; phân tích vùng liệt kê riêng.
// - Không có dữ liệu địa giới tỉnh / phường đi kèm app → chỉ có vùng tự vẽ (xem HANDOVER §11). Không geocode lịch sử.
// - Vùng đã lưu là dữ liệu NGƯỜI DÙNG, hiện chỉ lưu trên máy theo tài khoản / hồ sơ khách (meta `map.regions.v1.<owner>`),
//   chưa đồng bộ; đăng xuất xoá cùng dữ liệu máy như cấu hình báo cáo.
import 'dart:convert';
import 'dart:math' as math;

import '../local_store.dart';
import '../models.dart';
import '../report/report_engine.dart';
import 'coords.dart';
import 'spend_map.dart' show project;

enum RegionKind { viewport, circle, polygon }

typedef GeoPt = ({double lat, double lng});

/// Bán kính gợi ý khi phân tích quanh một điểm (m).
const regionRadiusPresets = [500, 1000, 5000];

String radiusLabel(int m) => m >= 1000 ? '${m % 1000 == 0 ? m ~/ 1000 : (m / 1000).toStringAsFixed(1)} km' : '$m m';

/// Một vùng phân tích. Vùng chưa lưu có [id] tạm (không ghi vào danh sách) cho tới khi người dùng đặt tên và lưu.
class MapRegion {
  MapRegion._({
    required this.id,
    required this.name,
    required this.kind,
    this.center,
    this.radiusM = 0,
    this.bounds,
    this.points = const [],
    DateTime? createdAt,
    DateTime? updatedAt,
    this.extra = const {},
  }) : createdAt = createdAt ?? DateTime.now(),
       updatedAt = updatedAt ?? createdAt ?? DateTime.now();

  factory MapRegion.viewport({
    String? id,
    String name = 'Vùng đang nhìn',
    required double south,
    required double west,
    required double north,
    required double east,
  }) => MapRegion._(
    id: id ?? newId(),
    name: name,
    kind: RegionKind.viewport,
    bounds: (south: math.min(south, north), west: west, north: math.max(south, north), east: east),
  );

  factory MapRegion.circle({String? id, String? name, required double lat, required double lng, required int radiusM}) => MapRegion._(
    id: id ?? newId(),
    name: name ?? 'Bán kính ${radiusLabel(radiusM)}',
    kind: RegionKind.circle,
    center: (lat: lat, lng: lng),
    radiusM: radiusM.clamp(10, 100000),
  );

  /// Đa giác: gọi [polygonProblem] trước — hàm tạo không tự sửa hình.
  factory MapRegion.polygon({String? id, String name = 'Vùng tự vẽ', required List<GeoPt> points}) =>
      MapRegion._(id: id ?? newId(), name: name, kind: RegionKind.polygon, points: List.unmodifiable(points));

  final String id;
  final String name;
  final RegionKind kind;
  final GeoPt? center;
  final int radiusM;
  final ({double south, double west, double north, double east})? bounds;
  final List<GeoPt> points;
  final DateTime createdAt, updatedAt;

  /// Khoá lạ của bản mới hơn — giữ khi ghi lại.
  final Map<String, dynamic> extra;

  MapRegion copyWith({String? name, List<GeoPt>? points, DateTime? updatedAt}) => MapRegion._(
    id: id,
    name: name ?? this.name,
    kind: kind,
    center: center,
    radiusM: radiusM,
    bounds: bounds,
    points: points ?? this.points,
    createdAt: createdAt,
    updatedAt: updatedAt ?? this.updatedAt,
    extra: extra,
  );

  /// Khoá của HÌNH vùng (không gồm tên / id) — dùng làm khoá bộ nhớ kết quả: sửa hình là tính lại.
  String get shapeKey => switch (kind) {
    RegionKind.viewport => 'v:${bounds!.south},${bounds!.west},${bounds!.north},${bounds!.east}',
    RegionKind.circle => 'c:${center!.lat},${center!.lng},$radiusM',
    RegionKind.polygon => 'p:${points.map((p) => '${p.lat},${p.lng}').join(';')}',
  };

  RegionTest get test => (key: shapeKey, test: contains);

  /// Toạ độ (đã hợp lệ) nằm trong vùng — biên tính là trong.
  bool contains(double lat, double lng) {
    switch (kind) {
      case RegionKind.viewport:
        final b = bounds!;
        if (lat < b.south || lat > b.north) return false;
        // Khung vắt qua kinh tuyến 180° (west > east).
        return b.west <= b.east ? lng >= b.west && lng <= b.east : lng >= b.west || lng <= b.east;
      case RegionKind.circle:
        return ReportEngine.haversine(center!.lat, center!.lng, lat, lng) <= radiusM;
      case RegionKind.polygon:
        return pointInPolygon(lat, lng, points);
    }
  }

  /// Giao dịch có toạ độ dùng được và nằm trong vùng. Không toạ độ → false (không bao giờ đoán).
  bool containsTxn(Txn t) {
    final c = txnCoord(t);
    return c != null && contains(c.lat, c.lng);
  }

  /// Khung bao (để căn bản đồ).
  ({double south, double west, double north, double east}) get box {
    switch (kind) {
      case RegionKind.viewport:
        return bounds!;
      case RegionKind.circle:
        final dLat = radiusM / 111320.0;
        final dLng = radiusM / (111320.0 * math.max(0.01, math.cos(center!.lat * math.pi / 180)));
        return (south: center!.lat - dLat, west: center!.lng - dLng, north: center!.lat + dLat, east: center!.lng + dLng);
      case RegionKind.polygon:
        return (
          south: points.map((p) => p.lat).reduce(math.min),
          west: points.map((p) => p.lng).reduce(math.min),
          north: points.map((p) => p.lat).reduce(math.max),
          east: points.map((p) => p.lng).reduce(math.max),
        );
    }
  }

  /// Mô tả ngắn hình vùng.
  String get shapeLabel => switch (kind) {
    RegionKind.viewport => 'Khung bản đồ',
    RegionKind.circle => 'Bán kính ${radiusLabel(radiusM)}',
    RegionKind.polygon => 'Đa giác ${points.length} đỉnh',
  };

  static const _known = {'id', 'name', 'kind', 'lat', 'lng', 'radiusM', 'south', 'west', 'north', 'east', 'points', 'createdAt', 'updatedAt'};

  Map<String, dynamic> toJson() => {
    ...extra,
    'id': id,
    'name': name,
    'kind': kind.name,
    if (center != null) ...{'lat': center!.lat, 'lng': center!.lng, 'radiusM': radiusM},
    if (bounds != null) ...{'south': bounds!.south, 'west': bounds!.west, 'north': bounds!.north, 'east': bounds!.east},
    if (kind == RegionKind.polygon)
      'points': [
        for (final p in points) [p.lat, p.lng],
      ],
    'createdAt': createdAt.toUtc().toIso8601String(),
    'updatedAt': updatedAt.toUtc().toIso8601String(),
  };

  /// Đọc từ JSON; dữ liệu hỏng / toạ độ lỗi / đa giác không hợp lệ → null (không đoán, không biến thành 0).
  static MapRegion? fromJson(Object? j) {
    if (j is! Map) return null;
    final id = j['id'], name = j['name'];
    if (id is! String || id.isEmpty || name is! String) return null;
    final kind = RegionKind.values.where((k) => k.name == j['kind']).firstOrNull;
    DateTime? d(Object? v) => v is String ? DateTime.tryParse(v)?.toLocal() : null;
    final extra = {
      for (final e in j.entries)
        if (e.key is String && !_known.contains(e.key)) e.key as String: e.value,
    };
    MapRegion? out;
    switch (kind) {
      case RegionKind.viewport:
        final a = normalizeCoord(j['south'], j['west']), b = normalizeCoord(j['north'], j['east']);
        if (a.issue == CoordIssue.ok && b.issue == CoordIssue.ok) {
          out = MapRegion.viewport(id: id, name: name, south: a.lat, west: a.lng, north: b.lat, east: b.lng);
        }
      case RegionKind.circle:
        final c = normalizeCoord(j['lat'], j['lng']);
        final r = j['radiusM'];
        if (c.issue == CoordIssue.ok && r is num && r.isFinite && r > 0) out = MapRegion.circle(id: id, name: name, lat: c.lat, lng: c.lng, radiusM: r.round());
      case RegionKind.polygon:
        final raw = j['points'];
        final pts = <GeoPt>[];
        if (raw is List) {
          for (final p in raw) {
            final c = p is List && p.length == 2 ? normalizeCoord(p[0], p[1]) : null;
            if (c == null || c.issue != CoordIssue.ok) return null;
            pts.add((lat: c.lat, lng: c.lng));
          }
        }
        if (polygonProblem(pts) == null) out = MapRegion.polygon(id: id, name: name, points: pts);
      case null:
        return null;
    }
    if (out == null) return null;
    return MapRegion._(
      id: out.id,
      name: out.name,
      kind: out.kind,
      center: out.center,
      radiusM: out.radiusM,
      bounds: out.bounds,
      points: out.points,
      createdAt: d(j['createdAt']),
      updatedAt: d(j['updatedAt']),
      extra: extra,
    );
  }
}

// ───────────────────────────── Hình học đa giác ─────────────────────────────

/// Toạ độ phẳng (Web Mercator, zoom 0) — cạnh đa giác là đoạn thẳng trên bản đồ người dùng nhìn thấy.
({double x, double y}) _xy(GeoPt p) => project(p.lat, p.lng, 0);

const _eps = 1e-9;

double _cross(({double x, double y}) o, ({double x, double y}) a, ({double x, double y}) b) => (a.x - o.x) * (b.y - o.y) - (a.y - o.y) * (b.x - o.x);

bool _onSegment(({double x, double y}) p, ({double x, double y}) a, ({double x, double y}) b) {
  final len = math.sqrt((b.x - a.x) * (b.x - a.x) + (b.y - a.y) * (b.y - a.y));
  if (_cross(a, b, p).abs() > _eps * math.max(1e-12, len)) return false;
  return p.x >= math.min(a.x, b.x) - _eps && p.x <= math.max(a.x, b.x) + _eps && p.y >= math.min(a.y, b.y) - _eps && p.y <= math.max(a.y, b.y) + _eps;
}

/// Hai đoạn thẳng có điểm chung (kể cả chạm đầu mút / chồng lên nhau).
bool _segmentsTouch(({double x, double y}) a, ({double x, double y}) b, ({double x, double y}) c, ({double x, double y}) d) {
  final d1 = _cross(c, d, a), d2 = _cross(c, d, b), d3 = _cross(a, b, c), d4 = _cross(a, b, d);
  if (((d1 > 0 && d2 < 0) || (d1 < 0 && d2 > 0)) && ((d3 > 0 && d4 < 0) || (d3 < 0 && d4 > 0))) return true;
  return _onSegment(a, c, d) || _onSegment(b, c, d) || _onSegment(c, a, b) || _onSegment(d, a, b);
}

/// Lý do đa giác không dùng được (null = hợp lệ). Đỉnh theo thứ tự vẽ, tự khép (không lặp đỉnh đầu ở cuối).
String? polygonProblem(List<GeoPt> pts) {
  if (pts.length < 3) return 'Cần ít nhất 3 điểm để tạo vùng';
  for (final p in pts) {
    if (normalizeCoord(p.lat, p.lng).issue != CoordIssue.ok || p.lat.abs() > mercatorMaxLat) return 'Có điểm nằm ngoài bản đồ';
  }
  final xy = [for (final p in pts) _xy(p)];
  final n = xy.length;
  for (var i = 0; i < n; i++) {
    for (var j = i + 1; j < n; j++) {
      if ((xy[i].x - xy[j].x).abs() < _eps && (xy[i].y - xy[j].y).abs() < _eps) return 'Có hai điểm trùng nhau';
    }
  }
  for (var i = 0; i < n; i++) {
    final a = xy[i], b = xy[(i + 1) % n];
    for (var j = i + 1; j < n; j++) {
      final c = xy[j], d = xy[(j + 1) % n];
      final adjacent = j == i + 1 || (i == 0 && j == n - 1);
      if (adjacent) {
        // Cạnh liền kề chỉ được chung đúng một đỉnh: quay ngược lại trên chính cạnh trước (gai) cũng là tự cắt.
        final shared = j == i + 1 ? b : a;
        final otherA = j == i + 1 ? a : b, otherB = j == i + 1 ? d : c;
        if (_onSegment(otherB, otherA, shared) || _onSegment(otherA, shared, otherB)) return 'Vùng tự cắt nhau';
        continue;
      }
      if (_segmentsTouch(a, b, c, d)) return 'Vùng tự cắt nhau';
    }
  }
  var area = 0.0;
  for (var i = 0; i < n; i++) {
    final a = xy[i], b = xy[(i + 1) % n];
    area += a.x * b.y - b.x * a.y;
  }
  if (area.abs() < 1e-14) return 'Vùng không có diện tích (các điểm thẳng hàng)';
  return null;
}

/// Điểm trong đa giác (biên tính là trong). Đa giác phải hợp lệ theo [polygonProblem].
bool pointInPolygon(double lat, double lng, List<GeoPt> poly) {
  if (poly.length < 3) return false;
  final p = _xy((lat: lat, lng: lng));
  final xy = [for (final v in poly) _xy(v)];
  var inside = false;
  for (var i = 0, j = xy.length - 1; i < xy.length; j = i++) {
    final a = xy[i], b = xy[j];
    if (_onSegment(p, a, b)) return true;
    if ((a.y > p.y) != (b.y > p.y)) {
      final x = (b.x - a.x) * (p.y - a.y) / (b.y - a.y) + a.x;
      if (p.x < x) inside = !inside;
    }
  }
  return inside;
}

// ───────────────────────────── Vùng đã lưu (trên máy) ─────────────────────────────

/// Vùng đã lưu của MỘT chủ sở hữu (id tài khoản / 'guest'). Chỉ trên máy; không tự chép dữ liệu khách sang tài khoản.
class RegionsRepo {
  RegionsRepo(this.store, String? owner) : owner = owner == null || owner.isEmpty ? 'guest' : owner;
  final LocalStore store;
  final String owner;

  static const maxRegions = 50;
  static String keyOf(String owner) => 'map.regions.v1.$owner';
  String get _key => keyOf(owner);

  Map<String, dynamic> _raw() {
    final s = store.meta(_key);
    if (s == null) return {'v': 1};
    try {
      final m = jsonDecode(s);
      if (m is Map) return m.cast<String, dynamic>();
    } catch (_) {}
    store.setMeta('$_key.bak', s);
    store.setMeta(_key, null);
    return {'v': 1};
  }

  List<MapRegion> all() {
    final items = _raw()['items'];
    return [
      if (items is List)
        for (final j in items) ?MapRegion.fromJson(j),
    ]..sort((a, b) => b.updatedAt.compareTo(a.updatedAt));
  }

  MapRegion? byId(String? id) => id == null ? null : all().where((r) => r.id == id).firstOrNull;

  void _write(List<Map<String, dynamic>> items) => store.setMeta(_key, jsonEncode({..._raw(), 'v': 1, 'items': items}));

  /// Lưu (thêm / ghi đè theo id). Giữ nguyên bản ghi lạ không đọc được của bản mới hơn.
  MapRegion save(MapRegion r) {
    final raw = _raw()['items'];
    final items = [
      if (raw is List)
        for (final j in raw)
          if (j is Map && j['id'] != r.id) j.cast<String, dynamic>(),
    ];
    if (items.length >= maxRegions) throw StateError('Tối đa $maxRegions vùng đã lưu');
    final n = r.copyWith(updatedAt: DateTime.now());
    items.add(n.toJson());
    _write(items);
    return n;
  }

  void remove(String id) {
    final raw = _raw()['items'];
    _write([
      if (raw is List)
        for (final j in raw)
          if (j is Map && j['id'] != id) j.cast<String, dynamic>(),
    ]);
  }
}

// ───────────────────────────── Phân tích vùng ─────────────────────────────

/// Một tập giao dịch (ID duy nhất) với tổng đã quy đổi.
class TxnBucket {
  TxnBucket();
  final List<String> ids = [];
  double total = 0;
  int get count => ids.length;
  double? get average => ids.isEmpty ? null : total / ids.length;
  void add(String id, double v) {
    ids.add(id);
    total += v;
  }
}

class RegionAnalysis {
  RegionAnalysis({
    required this.region,
    required this.inside,
    required this.noCoord,
    required this.coverage,
    required this.topCategory,
    required this.places,
    required this.hours,
    required this.hourCounts,
    required this.unknownHour,
    required this.unknownHourCount,
  });
  final MapRegion region;

  /// Khoản chi có toạ độ nằm trong vùng (mỗi ID một lần).
  final TxnBucket inside;

  /// Khoản chi trong kỳ KHÔNG có toạ độ dùng được — không thuộc vùng nào, liệt kê riêng.
  final TxnBucket noCoord;

  /// Khoản trong vùng thiếu tỷ giá — không cộng.
  final Coverage coverage;
  final ({String label, double total, int count})? topCategory;

  /// Nơi thường chi trong vùng (nhóm 100 m / tên, sắp theo số lần) — lấy từ báo cáo đã lọc từng giao dịch.
  final List<LocationGroup> places;

  /// Tổng chi theo giờ trong ngày 0–23; [unknownHour] = khoản chỉ có ngày (00:00:00).
  final List<double> hours;
  final double unknownHour;

  /// Số khoản theo giờ (dùng khi ẩn số tiền — không lộ quy mô chi).
  final List<int> hourCounts;
  final int unknownHourCount;
}

/// Phân tích một vùng cho bộ lọc [q] (cùng kỳ, tài khoản, danh mục, quy đổi với bản đồ).
RegionAnalysis analyzeRegion(ReportEngine e, ReportFilter q, MapRegion r) {
  final p = e.period(q);
  final inside = TxnBucket(), none = TxnBucket();
  final cov = Coverage();
  final hours = List<double>.filled(24, 0);
  final hourCounts = List<int>.filled(24, 0);
  var unknown = 0.0;
  var unknownCount = 0;
  final byCat = <String, ({String label, double total, int count})>{};
  for (final t in e.select(q, p.from, p.actualTo)) {
    if (t.type != TxType.expense) continue;
    final c = txnCoord(t);
    if (c == null) {
      final v = e.baseOf(t);
      if (v != null) none.add(t.id, v);
      continue;
    }
    if (!r.contains(c.lat, c.lng)) continue;
    final v = e.baseOf(t);
    if (v == null) {
      cov.miss(t.currencyCode, t.amount);
      continue;
    }
    cov.counted++;
    inside.add(t.id, v);
    final at = e.f.at(t);
    if (at.hour == 0 && at.minute == 0 && at.second == 0) {
      unknown += v;
      unknownCount++;
    } else {
      hours[at.hour] += v;
      hourCounts[at.hour]++;
    }
    final k = e.rootKey(t);
    final cur = byCat[k];
    byCat[k] = (label: cur?.label ?? e.rootLabel(t), total: (cur?.total ?? 0) + v, count: (cur?.count ?? 0) + 1);
  }
  final top = byCat.values.fold<({String label, double total, int count})?>(null, (b, x) => b == null || x.total > b.total ? x : b);
  final places = [...e.locations(q, within: r.test).groups]..sort((a, b) => b.count != a.count ? b.count.compareTo(a.count) : b.total.compareTo(a.total));
  return RegionAnalysis(
    region: r,
    inside: inside,
    noCoord: none,
    coverage: cov,
    topCategory: top,
    places: places.take(5).toList(),
    hours: hours,
    hourCounts: hourCounts,
    unknownHour: unknown,
    unknownHourCount: unknownCount,
  );
}

/// Đối chiếu hai vùng: chỉ A, chỉ B và phần giao (tách riêng). Mỗi ID thuộc ĐÚNG MỘT trong ba phần → tổng hợp = Σ ba phần,
/// không đếm trùng khi vùng chồng lấn.
class RegionComparison {
  RegionComparison(this.a, this.b);
  final MapRegion a, b;
  final onlyA = TxnBucket(), onlyB = TxnBucket(), both = TxnBucket();
  final coverage = Coverage();
  double get totalA => onlyA.total + both.total;
  double get totalB => onlyB.total + both.total;
  int get countA => onlyA.count + both.count;
  int get countB => onlyB.count + both.count;

  /// Tổng của hợp hai vùng — mỗi giao dịch một lần.
  double get unionTotal => onlyA.total + onlyB.total + both.total;
  int get unionCount => onlyA.count + onlyB.count + both.count;
}

RegionComparison compareRegions(ReportEngine e, ReportFilter q, MapRegion a, MapRegion b) {
  final p = e.period(q);
  final out = RegionComparison(a, b);
  for (final t in e.select(q, p.from, p.actualTo)) {
    if (t.type != TxType.expense) continue;
    final c = txnCoord(t);
    if (c == null) continue;
    final inA = a.contains(c.lat, c.lng), inB = b.contains(c.lat, c.lng);
    if (!inA && !inB) continue;
    final v = e.baseOf(t);
    if (v == null) {
      out.coverage.miss(t.currencyCode, t.amount);
      continue;
    }
    (inA && inB
            ? out.both
            : inA
            ? out.onlyA
            : out.onlyB)
        .add(t.id, v);
  }
  return out;
}
