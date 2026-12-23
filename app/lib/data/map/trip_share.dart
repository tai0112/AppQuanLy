// Map V4 — bản đồ Việt Nam ("Có giao dịch" khác "Đã ghé"), vùng riêng tư khi xuất ảnh, thẻ tổng kết chuyến đi, xoá metadata ảnh
// (phần dữ liệu THUẦN DART, không phụ thuộc widget / mạng).
//
// - KHÔNG có dữ liệu địa giới tỉnh / xã đi kèm app (chưa có bộ ranh giới đóng gói được xác minh nguồn, giấy phép, phiên bản, ngày
//   hiệu lực — xem HANDOVER §12). Bản đồ Việt Nam là CHẾ ĐỘ ĐIỂM: chỉ tô những điểm có dữ liệu đã xác nhận; không suy ra tỉnh từ
//   tên, không geocode lịch sử, không gửi gì đi đâu.
// - "Có giao dịch" = khoản chi có toạ độ dùng được, KHÔNG thuộc nhóm "đặt trước / mua online" của bất kỳ chuyến nào.
// - "Đã ghé" = nơi người dùng TỰ đánh dấu trong chuyến đi. Không bao giờ suy từ giao dịch (mua online không phải bằng chứng đã đến).
// - Thẻ tổng kết tạo trên máy; mặc định KHÔNG có số tiền, toạ độ chính xác, ảnh hoá đơn (không bao giờ có), tên địa chỉ riêng.
//   Sơ đồ tự vẽ không nền bản đồ (không dùng ảnh tile OSM), chỉ chấm rời — không nối thành đường đi.
import 'dart:convert';
import 'dart:math' as math;
import 'dart:typed_data';

import '../../core/format.dart';
import '../local_store.dart';
import '../logic.dart';
import '../models.dart';
import '../report/report_engine.dart';
import 'coords.dart';
import 'favorite_places.dart';
import 'regions.dart';
import 'trips.dart';

// ───────────────────────────── Bản đồ Việt Nam (chế độ điểm) ─────────────────────────────

/// Khung nhìn ban đầu quanh Việt Nam (chỉ để căn camera — KHÔNG phải đường biên giới, không dùng để phân loại điểm).
const vietnamView = (south: 8.0, west: 102.0, north: 23.5, east: 110.0);

/// Một ô "Có giao dịch" (gom theo lưới ~1 km để vẽ / liệt kê; mỗi giao dịch thuộc đúng một ô).
class VnSpot {
  VnSpot(this.key);
  final String key;
  double latSum = 0, lngSum = 0;
  final List<String> ids = [];
  final Map<String, int> _names = {};
  int get count => ids.length;
  double get lat => latSum / ids.length;
  double get lng => lngSum / ids.length;

  /// Tên địa điểm hay dùng nhất trong ô (null = chỉ có toạ độ).
  String? get label => _names.entries.fold<MapEntry<String, int>?>(null, (b, x) => b == null || x.value > b.value ? x : b)?.key;
}

class VnVisit {
  VnVisit(this.trip, this.visit);
  final Trip trip;
  final TripVisit visit;
}

class VietnamMapData {
  VietnamMapData(this.spots, this.visits, {required this.remoteSkipped, required this.noCoord});

  /// "Có giao dịch" — sắp theo số khoản giảm dần.
  final List<VnSpot> spots;

  /// "Đã ghé" do người dùng đánh dấu (có hoặc không có toạ độ).
  final List<VnVisit> visits;

  /// Khoản bỏ qua vì là "đặt trước / mua online".
  final int remoteSkipped;

  /// Khoản chi không có toạ độ dùng được (không tô, không đoán).
  final int noCoord;
}

/// [tripsOnly] = chỉ khoản thuộc các chuyến đi (mặc định: mọi khoản chi có toạ độ).
VietnamMapData vietnamMap(Finance f, List<Trip> trips, {bool tripsOnly = false, double cellDeg = 0.01}) {
  final remote = {for (final t in trips) ...t.remoteIds};
  final inTrips = tripsOnly ? {for (final t in trips) ...t.txIds} : null;
  final cells = <String, VnSpot>{};
  var skipped = 0, none = 0;
  for (final t in f.transactions) {
    if (t.type != TxType.expense) continue;
    if (inTrips != null && !inTrips.contains(t.id)) continue;
    if (remote.contains(t.id)) {
      skipped++;
      continue;
    }
    final c = txnCoord(t);
    if (c == null) {
      none++;
      continue;
    }
    final k = '${(c.lat / cellDeg).floor()}:${(c.lng / cellDeg).floor()}';
    final s = cells.putIfAbsent(k, () => VnSpot(k));
    s.latSum += c.lat;
    s.lngSum += c.lng;
    s.ids.add(t.id);
    final n = t.location?.trim();
    if (n != null && n.isNotEmpty) s._names[n] = (s._names[n] ?? 0) + 1;
  }
  final spots = cells.values.toList()..sort((a, b) => b.count.compareTo(a.count));
  return VietnamMapData(
    spots,
    [
      for (final t in trips)
        for (final v in t.visits) VnVisit(t, v),
    ],
    remoteSkipped: skipped,
    noCoord: none,
  );
}

// ───────────────────────────── Vùng riêng tư (khi xuất ảnh) ─────────────────────────────

/// Bán kính tối thiểu quanh nơi quen "Tên nhạy cảm" khi loại khỏi ảnh xuất (m).
const privateZoneMinRadius = 300;

/// Vùng không bao giờ xuất hiện trên thẻ chia sẻ: nơi quen đánh dấu "Tên nhạy cảm" (tự động) + vùng V3 đã lưu được người dùng
/// đánh dấu "Vùng riêng tư". Áp dụng cho điểm trên sơ đồ, tên địa điểm và số địa điểm của thẻ.
class PrivateZones {
  PrivateZones(this.places, this.regions);
  final List<FavoritePlace> places;
  final List<MapRegion> regions;

  bool get isEmpty => places.isEmpty && regions.isEmpty;

  bool excludes(double lat, double lng) =>
      places.any((p) => p.hasCoord && ReportEngine.haversine(p.lat!, p.lng!, lat, lng) <= math.max(p.radiusM, privateZoneMinRadius)) ||
      regions.any((r) => r.contains(lat, lng));

  bool excludesName(String? name) => name != null && places.any((p) => p.matchesName(name));

  static PrivateZones of({required List<FavoritePlace> favorites, required List<MapRegion> regions, required Set<String> privateRegionIds}) => PrivateZones(
    [
      for (final p in favorites)
        if (p.sensitive && !p.deleted) p,
    ],
    [
      for (final r in regions)
        if (privateRegionIds.contains(r.id)) r,
    ],
  );
}

/// Danh sách vùng V3 đã lưu mà người dùng đánh dấu "Vùng riêng tư" (meta theo hồ sơ, chỉ trên máy như vùng V3).
class PrivateZonesRepo {
  PrivateZonesRepo(this.store, String? owner) : owner = owner == null || owner.isEmpty ? 'guest' : owner;
  final LocalStore store;
  final String owner;
  static String keyOf(String owner) => 'map.privateZones.v1.$owner';

  Set<String> regionIds() {
    try {
      final m = jsonDecode(store.meta(keyOf(owner)) ?? '{}');
      final l = m is Map ? m['regionIds'] : null;
      return {if (l is List) ...l.whereType<String>()};
    } catch (_) {
      return {};
    }
  }

  void setRegion(String id, bool private) {
    final s = regionIds();
    private ? s.add(id) : s.remove(id);
    store.setMeta(keyOf(owner), jsonEncode({'v': 1, 'regionIds': s.toList()..sort()}));
  }
}

// ───────────────────────────── Thẻ tổng kết ─────────────────────────────

/// Trường của thẻ. Mặc định: có tên chuyến, ngày, số ngày / số địa điểm, tỷ lệ danh mục, sơ đồ thô;
/// KHÔNG có số tiền, vị trí chính xác, tên địa điểm. Ảnh hoá đơn không bao giờ có trên thẻ.
class TripCardOptions {
  const TripCardOptions({
    this.title = true,
    this.dates = true,
    this.stats = true,
    this.categories = true,
    this.diagram = true,
    this.amounts = false,
    this.preciseMap = false,
    this.placeNames = false,
  });
  final bool title, dates, stats, categories, diagram, amounts, preciseMap, placeNames;

  TripCardOptions copyWith({bool? title, bool? dates, bool? stats, bool? categories, bool? diagram, bool? amounts, bool? preciseMap, bool? placeNames}) =>
      TripCardOptions(
        title: title ?? this.title,
        dates: dates ?? this.dates,
        stats: stats ?? this.stats,
        categories: categories ?? this.categories,
        diagram: diagram ?? this.diagram,
        amounts: amounts ?? this.amounts,
        preciseMap: preciseMap ?? this.preciseMap,
        placeNames: placeNames ?? this.placeNames,
      );
}

class TripCardData {
  TripCardData({
    required this.title,
    required this.dateLabel,
    required this.days,
    required this.places,
    required this.visited,
    required this.categories,
    required this.total,
    required this.averagePerDay,
    required this.points,
    required this.placeNames,
    required this.hiddenByPrivacy,
  });
  final String? title;
  final String? dateLabel;
  final int? days, places, visited;

  /// Danh mục: tên + tỷ lệ (0–1) + số tiền (null khi không xuất tiền).
  final List<({String label, double share, double? amount})> categories;
  final double? total, averagePerDay;

  /// Điểm đã chuẩn hoá về khung 0–1 (giữ tỷ lệ). Không có kinh / vĩ độ thật. Không có thứ tự / đường nối.
  final List<({double x, double y, bool visited})> points;
  final List<String> placeNames;

  /// Số điểm / tên bị loại vì nằm trong vùng riêng tư hoặc là tên nhạy cảm.
  final int hiddenByPrivacy;
}

/// Ô lưới làm thô vị trí khi không chọn "vị trí chính xác" (~5 km).
const coarseCellDeg = 0.05;

TripCardData buildTripCard(TripSummary s, TripCardOptions o, PrivateZones zones, {required bool hideMoney}) {
  final money = o.amounts && !hideMoney;
  final raw = <({double lat, double lng, bool visited})>[];
  final names = <String>[];
  var hidden = 0;
  void addName(String? n) {
    final v = n?.trim() ?? '';
    if (v.isEmpty || names.any((x) => Fmt.fold(x) == Fmt.fold(v))) return;
    names.add(v);
  }

  for (final v in s.trip.visits) {
    if (v.hasCoord && zones.excludes(v.lat!, v.lng!) || zones.excludesName(v.name)) {
      hidden++;
      continue;
    }
    if (v.hasCoord) raw.add((lat: v.lat!, lng: v.lng!, visited: true));
    addName(v.name);
  }
  for (final t in s.txns) {
    if (s.isRemote(t.id)) continue; // đặt trước / online: không phải nơi đã đến
    final c = txnCoord(t);
    if (c != null && zones.excludes(c.lat, c.lng) || zones.excludesName(t.location)) {
      hidden++;
      continue;
    }
    if (c != null) raw.add((lat: c.lat, lng: c.lng, visited: false));
    addName(t.location);
  }
  // Làm thô + bỏ trùng (điểm "đã ghé" thắng điểm giao dịch cùng ô).
  final cells = <String, ({double lat, double lng, bool visited})>{};
  for (final p in raw) {
    final lat = o.preciseMap ? p.lat : ((p.lat / coarseCellDeg).floor() + 0.5) * coarseCellDeg;
    final lng = o.preciseMap ? p.lng : ((p.lng / coarseCellDeg).floor() + 0.5) * coarseCellDeg;
    final k = o.preciseMap ? '${p.lat.toStringAsFixed(4)}:${p.lng.toStringAsFixed(4)}' : '${lat.toStringAsFixed(3)}:${lng.toStringAsFixed(3)}';
    final cur = cells[k];
    if (cur == null || (!cur.visited && p.visited)) cells[k] = (lat: lat, lng: lng, visited: p.visited);
  }
  final pts = cells.values.toList();
  final out = <({double x, double y, bool visited})>[];
  if (pts.isNotEmpty) {
    final midLat = pts.map((p) => p.lat).reduce((a, b) => a + b) / pts.length;
    final kx = math.cos(midLat * math.pi / 180).abs().clamp(0.2, 1.0);
    final xs = [for (final p in pts) p.lng * kx], ys = [for (final p in pts) -p.lat];
    final minX = xs.reduce(math.min), maxX = xs.reduce(math.max), minY = ys.reduce(math.min), maxY = ys.reduce(math.max);
    final span = math.max(math.max(maxX - minX, maxY - minY), 1e-9);
    final ox = (1 - (maxX - minX) / span) / 2, oy = (1 - (maxY - minY) / span) / 2;
    for (var i = 0; i < pts.length; i++) {
      out.add((x: pts.length == 1 ? 0.5 : ox + (xs[i] - minX) / span, y: pts.length == 1 ? 0.5 : oy + (ys[i] - minY) / span, visited: pts[i].visited));
    }
    // Thứ tự xuất không mang thông tin thời gian (không thể nối thành lộ trình).
    out.sort((a, b) => a.x != b.x ? a.x.compareTo(b.x) : a.y.compareTo(b.y));
  }
  final cats = s.categories;
  final catTotal = cats.fold(0.0, (a, c) => a + c.total);
  return TripCardData(
    title: o.title ? s.trip.name : null,
    dateLabel: o.dates ? '${Fmt.date(s.trip.start)} – ${Fmt.date(s.trip.end)}' : null,
    days: o.stats ? s.trip.days : null,
    places: o.stats ? _placesOutsideZones(s, zones) : null,
    visited: o.stats
        ? s.trip.visits.length - s.trip.visits.where((v) => v.hasCoord && zones.excludes(v.lat!, v.lng!) || zones.excludesName(v.name)).length
        : null,
    categories: !o.categories || catTotal <= 0
        ? const []
        : [for (final c in cats.take(5)) (label: c.label, share: c.total / catTotal, amount: money ? c.total : null)],
    total: money ? s.total : null,
    averagePerDay: money ? s.averagePerDay : null,
    points: o.diagram ? out : const [],
    placeNames: o.placeNames ? names.take(6).toList() : const [],
    hiddenByPrivacy: hidden,
  );
}

/// Số địa điểm có giao dịch (như [TripSummary.places]) sau khi bỏ những nơi trong vùng riêng tư / tên nhạy cảm.
int _placesOutsideZones(TripSummary s, PrivateZones zones) {
  final pts = <({double lat, double lng})>[];
  final names = <String>{};
  for (final t in s.txns) {
    if (s.isRemote(t.id) || !s.value.containsKey(t.id)) continue;
    final c = txnCoord(t);
    if (c != null && zones.excludes(c.lat, c.lng) || zones.excludesName(t.location)) continue;
    if (c != null) {
      if (!pts.any((p) => ReportEngine.haversine(p.lat, p.lng, c.lat, c.lng) <= 100)) pts.add(c);
    } else if ((t.location ?? '').trim().isNotEmpty) {
      names.add(Fmt.fold(t.location!.trim()));
    }
  }
  return pts.length + names.length;
}

// ───────────────────────────── Metadata ảnh xuất ─────────────────────────────

const _pngSig = [137, 80, 78, 71, 13, 10, 26, 10];

/// Chunk PNG giữ lại: chỉ dữ liệu ảnh. Mọi chunk phụ (tEXt / zTXt / iTXt / eXIf / tIME / pHYs / iCCP / sRGB / gAMA…) bị bỏ.
const keptPngChunks = {'IHDR', 'PLTE', 'tRNS', 'IDAT', 'IEND'};

/// Loại các chunk trong ảnh PNG (kiểm tra metadata). Không phải PNG → FormatException.
List<String> pngChunkTypes(Uint8List png) => [for (final c in _chunks(png)) c.type];

Iterable<({String type, int start, int end})> _chunks(Uint8List png) sync* {
  if (png.length < 8 || !List.generate(8, (i) => png[i] == _pngSig[i]).every((x) => x)) throw const FormatException('Không phải ảnh PNG');
  final bd = ByteData.sublistView(png);
  var i = 8;
  while (i + 12 <= png.length) {
    final len = bd.getUint32(i);
    final end = i + 12 + len;
    if (end > png.length) throw const FormatException('PNG hỏng');
    final type = String.fromCharCodes(png.sublist(i + 4, i + 8));
    yield (type: type, start: i, end: end);
    i = end;
    if (type == 'IEND') break;
  }
}

/// Bỏ toàn bộ metadata khỏi ảnh PNG (chỉ giữ [keptPngChunks]; CRC của từng chunk giữ nguyên vì nội dung không đổi).
Uint8List stripPngMetadata(Uint8List png) {
  final chunks = _chunks(png).toList(); // kiểm tra chữ ký + độ dài trước khi chép
  final b = BytesBuilder(copy: false)..add(png.sublist(0, 8));
  for (final c in chunks) {
    if (keptPngChunks.contains(c.type)) b.add(png.sublist(c.start, c.end));
  }
  return b.toBytes();
}
