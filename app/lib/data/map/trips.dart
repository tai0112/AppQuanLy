// Map V4 — chuyến đi, album riêng, ngân sách ngày (phần dữ liệu THUẦN DART, không phụ thuộc widget / bản đồ / mạng).
//
// Quy ước:
// - Chuyến đi chỉ LIÊN KẾT ID giao dịch (danh sách `txIds`) — không sao chép, không tạo giao dịch. Mỗi ID tính đúng một lần
//   (danh sách trùng / ID lặp bị bỏ). Gỡ / xoá chuyến đi KHÔNG bao giờ xoá hay sửa giao dịch.
// - Gợi ý lấy từ khoảng ngày (và vùng V3 nếu chọn): lọc TỪNG giao dịch theo toạ độ của chính nó; khoản không toạ độ trong kỳ được
//   liệt kê riêng, không tự chọn. Người dùng thêm khoản đặt trước (ngoài khoảng ngày) và bỏ khoản không liên quan (`excludedIds`
//   để không gợi ý lại).
// - "Đặt trước / mua online" (`remoteIds`) KHÔNG phải bằng chứng đã đến: không thành điểm trên bản đồ, không tính vào số địa điểm,
//   không thành "Đã ghé". "Đã ghé" (`visits`) chỉ do người dùng tự đánh dấu.
// - Không dựng lộ trình từ ghim rời rạc: không có hàm nào nối điểm thành "đường đã đi".
// - Dữ liệu người dùng: tài khoản → bản ghi đồng bộ `trips` (cùng mẫu V2b: revision, xung đột, xoá mềm, bản cũ); hồ sơ khách →
//   meta máy `map.trips.v1.guest` (không bao giờ tự chép sang tài khoản).
import 'dart:convert';
import 'dart:math' as math;

import '../../core/format.dart';
import '../local_store.dart';
import '../logic.dart';
import '../models.dart';
import '../report/report_engine.dart';
import 'coords.dart';
import 'favorite_places.dart';
import 'regions.dart';
import 'replay.dart';

DateTime _day(DateTime d) => DateTime(d.year, d.month, d.day);
DateTime _addDays(DateTime d, int n) => DateTime(d.year, d.month, d.day + n);

DateTime? _parseDay(Object? v) {
  if (v is! String) return null;
  final m = RegExp(r'^(\d{4})-(\d{2})-(\d{2})').firstMatch(v);
  if (m == null) return null;
  final d = DateTime(int.parse(m[1]!), int.parse(m[2]!), int.parse(m[3]!));
  return d.month == int.parse(m[2]!) ? d : null;
}

List<String> _uniq(Iterable<Object?> ids, int max) {
  final seen = <String>{};
  return [
    for (final i in ids)
      if (i is String && i.isNotEmpty && seen.add(i)) i,
  ].take(max).toList();
}

List<Object?> _list(Object? arr, Object? str) {
  if (arr is List) return arr;
  if (str is String && str.isNotEmpty) {
    try {
      final v = jsonDecode(str);
      if (v is List) return v;
    } catch (_) {}
  }
  return const [];
}

/// Một nơi người dùng TỰ đánh dấu "Đã ghé" (không suy từ giao dịch).
class TripVisit {
  const TripVisit({required this.id, required this.name, this.lat, this.lng, this.day, this.extra = const {}});
  final String id;
  final String name;
  final double? lat, lng;
  final DateTime? day;
  final Map<String, dynamic> extra;

  bool get hasCoord => lat != null && lng != null;

  static const _known = {'id', 'name', 'lat', 'lng', 'day'};

  Map<String, dynamic> toJson() => {
    ...extra,
    'id': id,
    'name': name,
    if (hasCoord) 'lat': lat,
    if (hasCoord) 'lng': lng,
    if (day != null) 'day': Fmt.isoDate(day!),
  };

  static TripVisit? fromJson(Object? j) {
    if (j is! Map) return null;
    final id = j['id'], name = j['name'];
    if (id is! String || id.isEmpty || id.length > 64 || name is! String || name.trim().isEmpty) return null;
    final c = normalizeCoord(j['lat'], j['lng']);
    return TripVisit(
      id: id,
      name: name.trim(),
      lat: c.issue == CoordIssue.ok ? c.lat : null,
      lng: c.issue == CoordIssue.ok ? c.lng : null,
      day: _parseDay(j['day']),
      extra: {
        for (final e in j.entries)
          if (e.key is String && !_known.contains(e.key)) e.key as String: e.value,
      },
    );
  }
}

/// Một chuyến đi.
class Trip {
  Trip({
    required this.id,
    required this.name,
    required DateTime start,
    required DateTime end,
    this.budget,
    this.dailyBudget,
    this.currencyCode = 'VND',
    List<String> txIds = const [],
    List<String> excludedIds = const [],
    List<String> remoteIds = const [],
    List<TripVisit> visits = const [],
    this.region,
    required this.createdAt,
    required this.updatedAt,
    this.deletedAt,
    this.revision = 0,
    this.extra = const {},
  }) : start = _day(start),
       end = _day(end).isBefore(_day(start)) ? _day(start) : _day(end),
       txIds = List.unmodifiable(_uniq(txIds, maxIds)),
       excludedIds = List.unmodifiable(_uniq(excludedIds, maxIds)),
       remoteIds = List.unmodifiable(_uniq(remoteIds, maxIds)),
       visits = List.unmodifiable(visits.take(maxVisits));

  static const maxIds = 2000, maxVisits = 200, maxDays = 366;

  final String id;
  final String name;

  /// Ngày đầu / ngày cuối (GỒM cả ngày cuối), theo giờ máy.
  final DateTime start, end;

  /// Ngân sách cả chuyến / mỗi ngày (null = không đặt), theo [currencyCode].
  final double? budget, dailyBudget;
  final String currencyCode;

  /// ID giao dịch thuộc chuyến (không trùng, giữ thứ tự thêm).
  final List<String> txIds;

  /// ID người dùng đã bỏ khỏi gợi ý (không gợi ý lại).
  final List<String> excludedIds;

  /// ID khoản "Đặt trước / mua online" — không phải nơi đã đến.
  final List<String> remoteIds;
  final List<TripVisit> visits;

  /// Vùng dùng để gợi ý (V3), null = không giới hạn vùng.
  final MapRegion? region;
  final DateTime createdAt, updatedAt;
  final DateTime? deletedAt;

  /// Phiên bản máy chủ mà máy này biết (0 = chưa lên máy chủ / dữ liệu khách).
  final int revision;
  final Map<String, dynamic> extra;

  bool get deleted => deletedAt != null;

  /// Số ngày của chuyến (≥ 1).
  int get days => DateTime.utc(end.year, end.month, end.day).difference(DateTime.utc(start.year, start.month, start.day)).inDays + 1;

  /// Mốc kết thúc (loại trừ): 00:00 ngày sau ngày cuối.
  DateTime get endExclusive => _addDays(end, 1);
  List<DateTime> get dayList => [for (var i = 0; i < days; i++) _addDays(start, i)];
  bool inRange(DateTime at) => !at.isBefore(start) && at.isBefore(endExclusive);

  /// Ngân sách mỗi ngày hiệu lực: đặt riêng, hoặc chia đều ngân sách cả chuyến.
  double? get effectiveDailyBudget => dailyBudget ?? (budget == null ? null : budget! / days);

  Trip copyWith({
    String? name,
    DateTime? start,
    DateTime? end,
    double? Function()? budget,
    double? Function()? dailyBudget,
    String? currencyCode,
    List<String>? txIds,
    List<String>? excludedIds,
    List<String>? remoteIds,
    List<TripVisit>? visits,
    MapRegion? Function()? region,
    DateTime? updatedAt,
    DateTime? Function()? deletedAt,
    int? revision,
  }) => Trip(
    id: id,
    name: name ?? this.name,
    start: start ?? this.start,
    end: end ?? this.end,
    budget: budget != null ? budget() : this.budget,
    dailyBudget: dailyBudget != null ? dailyBudget() : this.dailyBudget,
    currencyCode: currencyCode ?? this.currencyCode,
    txIds: txIds ?? this.txIds,
    excludedIds: excludedIds ?? this.excludedIds,
    remoteIds: remoteIds ?? this.remoteIds,
    visits: visits ?? this.visits,
    region: region != null ? region() : this.region,
    createdAt: createdAt,
    updatedAt: updatedAt ?? this.updatedAt,
    deletedAt: deletedAt != null ? deletedAt() : this.deletedAt,
    revision: revision ?? this.revision,
    extra: extra,
  );

  /// Thêm khoản (giữ thứ tự, không trùng); bỏ khỏi danh sách "đã bỏ".
  Trip withAdded(Iterable<String> ids, {bool remote = false}) {
    final add = ids.toSet();
    return copyWith(
      txIds: [...txIds, ...add],
      excludedIds: excludedIds.where((i) => !add.contains(i)).toList(),
      remoteIds: remote ? [...remoteIds, ...add] : remoteIds,
    );
  }

  /// Gỡ khoản khỏi chuyến (giao dịch giữ nguyên) và ghi nhớ để không gợi ý lại.
  Trip withRemoved(Iterable<String> ids) {
    final rm = ids.toSet();
    return copyWith(
      txIds: txIds.where((i) => !rm.contains(i)).toList(),
      remoteIds: remoteIds.where((i) => !rm.contains(i)).toList(),
      excludedIds: [...excludedIds, ...rm],
    );
  }

  Trip withRemote(String id, bool remote) =>
      copyWith(remoteIds: remote ? [...remoteIds, if (!remoteIds.contains(id)) id] : remoteIds.where((i) => i != id).toList());

  static const _known = {
    'id',
    'name',
    'startDate',
    'endDate',
    'budget',
    'dailyBudget',
    'currencyCode',
    'txIdsJson',
    'excludedIdsJson',
    'remoteIdsJson',
    'visitsJson',
    'regionJson',
    'txIds',
    'excludedIds',
    'remoteIds',
    'visits',
    'region',
    'revision',
    'createdAt',
    'updatedAt',
    'deletedAt',
  };

  /// Bản ghi đồng bộ (`trips`): danh sách lưu dạng chuỗi JSON như các bảng khác. Mọi trường đều có mặt (kể cả null) để
  /// LocalStore.put không giữ lại giá trị cũ.
  Map<String, dynamic> toRecord() => {
    ...extra,
    'id': id,
    'name': name,
    'startDate': Fmt.isoDate(start),
    'endDate': Fmt.isoDate(end),
    'budget': budget,
    'dailyBudget': dailyBudget,
    'currencyCode': currencyCode,
    'txIdsJson': jsonEncode(txIds),
    'excludedIdsJson': jsonEncode(excludedIds),
    'remoteIdsJson': jsonEncode(remoteIds),
    'visitsJson': jsonEncode([for (final v in visits) v.toJson()]),
    'regionJson': region == null ? null : jsonEncode(region!.toJson()),
    'revision': revision,
    'createdAt': createdAt.toUtc().toIso8601String(),
    'deletedAt': deletedAt?.toUtc().toIso8601String(),
  };

  /// Bản lưu trong meta (hồ sơ khách) — cùng dạng bản ghi đồng bộ, thêm `updatedAt`.
  Map<String, dynamic> toJson() => {...toRecord(), 'updatedAt': updatedAt.toUtc().toIso8601String()};

  static double? _money(Object? v) => v is num && v.isFinite && v > 0 ? v.toDouble() : null;

  /// Đọc một bản ghi; thiếu id / tên / ngày → null. ID lạ, trùng hoặc vượt giới hạn bị bỏ (không làm hỏng cả chuyến).
  static Trip? fromJson(Object? j) {
    if (j is! Map) return null;
    final id = j['id'], name = j['name'];
    final start = _parseDay(j['startDate']), end = _parseDay(j['endDate']);
    if (id is! String || id.isEmpty || name is! String || name.trim().isEmpty || start == null || end == null) return null;
    DateTime? dt(Object? v) => v is String ? DateTime.tryParse(v) : null;
    final created = dt(j['createdAt']) ?? DateTime.fromMillisecondsSinceEpoch(0, isUtc: true);
    MapRegion? region;
    final rawRegion = j['region'] ?? j['regionJson'];
    if (rawRegion is Map) {
      region = MapRegion.fromJson(rawRegion);
    } else if (rawRegion is String && rawRegion.isNotEmpty) {
      try {
        region = MapRegion.fromJson(jsonDecode(rawRegion));
      } catch (_) {}
    }
    return Trip(
      id: id,
      name: name.trim(),
      start: start,
      end: end,
      budget: _money(j['budget']),
      dailyBudget: _money(j['dailyBudget']),
      currencyCode: j['currencyCode'] is String && (j['currencyCode'] as String).isNotEmpty ? j['currencyCode'] as String : 'VND',
      txIds: _uniq(_list(j['txIds'], j['txIdsJson']), maxIds),
      excludedIds: _uniq(_list(j['excludedIds'], j['excludedIdsJson']), maxIds),
      remoteIds: _uniq(_list(j['remoteIds'], j['remoteIdsJson']), maxIds),
      visits: _list(j['visits'], j['visitsJson']).map(TripVisit.fromJson).whereType<TripVisit>().toList(),
      region: region,
      createdAt: created,
      updatedAt: dt(j['updatedAt']) ?? created,
      deletedAt: dt(j['deletedAt']),
      revision: j['revision'] is num ? (j['revision'] as num).toInt() : 0,
      extra: {
        for (final e in j.entries)
          if (e.key is String && !_known.contains(e.key)) e.key as String: e.value,
      },
    );
  }
}

/// Đọc / ghi chuyến đi của MỘT chủ sở hữu. Tài khoản → bản ghi đồng bộ `trips`; khách ('guest') → meta máy.
class TripsRepo {
  TripsRepo(this.store, String? owner) : owner = owner == null || owner.isEmpty ? 'guest' : owner;
  final LocalStore store;
  final String owner;

  static String keyOf(String owner) => 'map.trips.v1.$owner';
  String get _key => keyOf(owner);

  /// Đồng bộ theo tài khoản (false = hồ sơ khách, chỉ trên máy).
  bool get synced => owner != 'guest';

  DateTime Function() clock = DateTime.now;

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

  bool _mine(Map<String, dynamic> r) {
    final o = r['_owner'] ?? r['userId'];
    return o == null ? store.meta('lastUserId') == owner : o == owner;
  }

  /// Mọi chuyến đi (mặc định bỏ chuyến đã xoá), mới nhất (theo ngày bắt đầu) trước.
  List<Trip> all({bool includeDeleted = false}) {
    final List<Trip> out;
    if (synced) {
      out = [
        for (final r in store.all(E.trips, includeDeleted: true))
          if (_mine(r))
            if (Trip.fromJson(r) case final t? when includeDeleted || !t.deleted) t,
      ];
    } else {
      final raw = _raw()['items'];
      out = [
        if (raw is List)
          for (final j in raw)
            if (Trip.fromJson(j) case final t? when includeDeleted || !t.deleted) t,
      ];
    }
    out.sort((a, b) => a.start != b.start ? b.start.compareTo(a.start) : b.updatedAt.compareTo(a.updatedAt));
    return out;
  }

  Trip? byId(String? id) => id == null ? null : all().where((t) => t.id == id).firstOrNull;

  void _store(Trip t) {
    if (synced) {
      store.put(E.trips, {...t.toRecord(), '_owner': owner});
      return;
    }
    final raw = _raw()['items'];
    final items = [
      if (raw is List)
        for (final j in raw)
          if (j is Map && j['id'] != t.id) j.cast<String, dynamic>(),
      t.toJson(),
    ];
    store.setMeta(_key, jsonEncode({..._raw(), 'v': 1, 'items': items}));
  }

  int _knownRevision(Trip t) => synced ? ((store.getAny(E.trips, t.id)?['revision'] as num?)?.toInt() ?? t.revision) : t.revision;

  Trip create({
    required String name,
    required DateTime start,
    required DateTime end,
    double? budget,
    double? dailyBudget,
    required String currencyCode,
    List<String> txIds = const [],
    List<String> remoteIds = const [],
    MapRegion? region,
  }) {
    final now = clock();
    final t = Trip(
      id: newId(),
      name: name.trim(),
      start: start,
      end: end,
      budget: budget != null && budget > 0 ? budget : null,
      dailyBudget: dailyBudget != null && dailyBudget > 0 ? dailyBudget : null,
      currencyCode: currencyCode,
      txIds: txIds,
      remoteIds: remoteIds,
      region: region,
      createdAt: now,
      updatedAt: now,
    );
    _store(t);
    return t;
  }

  /// Ghi đè theo ID (sửa tên / ngày / ngân sách / danh sách khoản / nơi đã ghé).
  Trip save(Trip t) {
    final n = t.copyWith(updatedAt: clock(), revision: _knownRevision(t));
    _store(n);
    return n;
  }

  /// Xoá mềm chuyến đi. GIAO DỊCH KHÔNG BỊ ĐỤNG TỚI (chuyến đi chỉ giữ ID).
  void remove(String id) {
    final cur = all(includeDeleted: true).where((x) => x.id == id).firstOrNull;
    if (cur == null) return;
    final now = clock();
    _store(cur.copyWith(deletedAt: () => now, updatedAt: now, revision: _knownRevision(cur)));
  }

  /// Tên các chuyến đi mà thay đổi trên máy này bị thay bằng bản mới hơn từ máy khác.
  List<String> conflicts() {
    try {
      return [for (final c in (jsonDecode(store.meta(LocalStore.tripConflictsKey) ?? '[]') as List).whereType<Map>()) '${c['name'] ?? ''}'];
    } catch (_) {
      return const [];
    }
  }

  void clearConflicts() => store.setMeta(LocalStore.tripConflictsKey, null);
}

// ───────────────────────────── Gợi ý ─────────────────────────────

class TripSuggestions {
  TripSuggestions(this.picked, this.noCoord);

  /// Khoản chi trong khoảng ngày (và trong vùng nếu có, theo toạ độ của chính khoản đó) — mới nhất trước.
  final List<Txn> picked;

  /// Có vùng: khoản trong khoảng ngày KHÔNG có toạ độ dùng được — liệt kê riêng, không tự chọn, không đoán vùng.
  final List<Txn> noCoord;
}

/// Gợi ý khoản chi cho chuyến đi: chỉ khoản chi (không thu / chuyển khoản), trong [start, end] theo giờ máy, bỏ [skip]
/// (đã thuộc chuyến / người dùng đã bỏ).
TripSuggestions suggestTripTxns(Finance f, {required DateTime start, required DateTime end, MapRegion? region, Set<String> skip = const {}}) {
  final picked = <Txn>[], none = <Txn>[];
  for (final t in f.inRange(_day(start), _addDays(_day(end), 1))) {
    if (t.type != TxType.expense || skip.contains(t.id)) continue;
    if (region == null) {
      picked.add(t);
      continue;
    }
    final c = txnCoord(t);
    if (c == null) {
      none.add(t);
    } else if (region.contains(c.lat, c.lng)) {
      picked.add(t);
    }
  }
  return TripSuggestions(picked, none);
}

/// Khoản chi trước ngày đi (mặc định 120 ngày) để thêm làm "đặt trước" (vé, phòng…), lọc theo [query] (bỏ dấu: ghi chú, danh mục,
/// địa điểm). Không gồm khoản đã thuộc chuyến.
List<Txn> bookingCandidates(Finance f, Trip t, {String query = '', int days = 120, int limit = 200}) {
  final q = Fmt.fold(query.trim());
  final have = t.txIds.toSet();
  final out = <Txn>[];
  for (final x in f.inRange(_addDays(t.start, -days), t.start)) {
    if (x.type != TxType.expense || have.contains(x.id)) continue;
    if (q.isNotEmpty) {
      final hay = Fmt.fold('${x.note ?? ''} ${x.categoryName ?? f.category(x.categoryId)?.name ?? ''} ${x.location ?? ''}');
      if (!hay.contains(q)) continue;
    }
    out.add(x);
    if (out.length >= limit) break;
  }
  return out;
}

// ───────────────────────────── Tổng kết ─────────────────────────────

class TripDay {
  TripDay(this.day);
  final DateTime day;
  double total = 0;
  final List<String> ids = [];
  int get count => ids.length;
}

class TripCategory {
  TripCategory(this.key, this.label);
  final String key, label;
  double total = 0;
  int count = 0;
}

/// Tổng kết chuyến đi theo tiền tệ của chuyến ([Trip.currencyCode]). Mỗi ID tính đúng một lần.
class TripSummary {
  TripSummary._(this.trip);
  final Trip trip;

  /// Khoản chi còn hiệu lực thuộc chuyến, sắp theo thời điểm.
  final List<Txn> txns = [];

  /// Giá trị đã quy đổi theo tiền của chuyến (id → giá trị); thiếu tỷ giá → không có mặt.
  final Map<String, double> value = {};

  /// ID không còn (đã xoá / không phải khoản chi / chưa có trên máy) — không cộng, không lỗi.
  int missing = 0;
  final Coverage coverage = Coverage();
  double total = 0;

  /// Khoản ngoài khoảng ngày (đặt trước / sau chuyến) — vẫn thuộc tổng chuyến, không thuộc ngày nào.
  final TripDay outside = TripDay(DateTime(2000));
  late final List<TripDay> days;
  final Map<String, TripCategory> _cats = {};
  List<TripCategory> get categories => _cats.values.toList()..sort((a, b) => b.total.compareTo(a.total));

  /// Số địa điểm CÓ GIAO DỊCH (trực tiếp, không tính đặt trước / online): nhóm toạ độ 100 m + tên địa điểm không toạ độ.
  int places = 0;

  double? get averagePerDay => trip.days <= 0 ? null : total / trip.days;
  double? get budgetRatio => trip.budget == null ? null : total / trip.budget!;
  bool isRemote(String id) => trip.remoteIds.contains(id);
}

TripSummary summarizeTrip(Finance f, Trip trip, {ReportEngine? engine}) {
  final s = TripSummary._(trip);
  s.days = [for (final d in trip.dayList) TripDay(d)];
  final byId = {for (final t in f.transactions) t.id: t};
  final remote = trip.remoteIds.toSet();
  final e = engine ?? ReportEngine(f);
  for (final id in trip.txIds.toSet()) {
    final t = byId[id];
    if (t == null || t.type != TxType.expense) {
      s.missing++;
      continue;
    }
    s.txns.add(t);
  }
  s.txns.sort((a, b) => f.at(a) != f.at(b) ? f.at(a).compareTo(f.at(b)) : a.id.compareTo(b.id));
  const mPerDegLat = 6371000.0 * math.pi / 180;
  final clusters = <({double lat, double lng})>[];
  final names = <String>{};
  for (final t in s.txns) {
    final at = f.at(t);
    final v = f.tryConvert(t.amount, t.currencyCode, trip.currencyCode, at);
    if (v == null) {
      s.coverage.miss(t.currencyCode, t.amount);
      continue;
    }
    s.coverage.counted++;
    s.value[t.id] = v;
    s.total += v;
    final idx = trip.inRange(at)
        ? DateTime.utc(at.year, at.month, at.day).difference(DateTime.utc(trip.start.year, trip.start.month, trip.start.day)).inDays
        : -1;
    final bucket = idx >= 0 && idx < s.days.length ? s.days[idx] : s.outside;
    bucket.total += v;
    bucket.ids.add(t.id);
    final k = e.rootKey(t);
    final c = s._cats.putIfAbsent(k, () => TripCategory(k, e.rootLabel(t)));
    c.total += v;
    c.count++;
    if (remote.contains(t.id)) continue;
    final p = txnCoord(t);
    if (p != null) {
      final hit = clusters.any((k) => (k.lat - p.lat).abs() * mPerDegLat <= 100 && ReportEngine.haversine(k.lat, k.lng, p.lat, p.lng) <= 100);
      if (!hit) clusters.add(p);
    } else if ((t.location ?? '').trim().isNotEmpty) {
      names.add(Fmt.fold(t.location!.trim()));
    }
  }
  s.places = clusters.length + names.length;
  return s;
}

// ───────────────────────────── Album riêng ─────────────────────────────

class AlbumEntry {
  AlbumEntry(this.txn, this.value, this.photoIds, {required this.remote});
  final Txn txn;

  /// Giá trị theo tiền của chuyến (null = thiếu tỷ giá).
  final double? value;

  /// Ảnh chứng từ CÒN HIỆU LỰC (liên kết ảnh đã xoá không có mặt). Có hiện được hay không còn tuỳ ảnh có trên máy / quyền đọc.
  final List<String> photoIds;
  final bool remote;
}

class AlbumPlace {
  AlbumPlace(this.key, this.label, {this.sensitive = false, this.remote = false});
  final String key, label;

  /// Tên thuộc nơi quen đánh dấu nhạy cảm → che khi ẩn số tiền / chế độ riêng tư.
  final bool sensitive;
  final bool remote;
  final List<AlbumEntry> entries = [];
  double total = 0;
}

class AlbumDay {
  AlbumDay(this.day);

  /// null = khoản ngoài khoảng ngày (đặt trước).
  final DateTime? day;
  final List<AlbumPlace> places = [];
  double total = 0;
  int get count => places.fold(0, (s, p) => s + p.entries.length);
  int get photoCount => places.fold(0, (s, p) => s + p.entries.fold(0, (a, e) => a + e.photoIds.length));
}

/// Album theo ngày → địa điểm. Địa điểm: nơi quen đã xác nhận (ưu tiên) → tên địa điểm của giao dịch → toạ độ (100 m) →
/// "Không rõ địa điểm". Khoản đặt trước / online gom riêng, không gắn vào nơi nào.
List<AlbumDay> tripAlbum(Finance f, TripSummary s, {List<FavoritePlace> favorites = const []}) {
  final placeOf = <String, FavoritePlace>{};
  final assigned = assignToPlaces(s.txns.where((t) => !s.isRemote(t.id)), favorites);
  for (final e in assigned.entries) {
    final p = favorites.firstWhere((x) => x.id == e.key);
    for (final t in e.value) {
      placeOf[t.id] = p;
    }
  }
  final sensitiveNames = [
    for (final p in favorites)
      if (p.sensitive && !p.deleted) p,
  ];
  final days = <String, AlbumDay>{};
  AlbumDay dayOf(DateTime? d) => days.putIfAbsent(d == null ? '_' : Fmt.isoDate(d), () => AlbumDay(d));
  for (final t in s.txns) {
    final at = f.at(t);
    final d = s.trip.inRange(at) ? DateTime(at.year, at.month, at.day) : null;
    final day = dayOf(d);
    final remote = s.isRemote(t.id);
    final fav = placeOf[t.id];
    final c = txnCoord(t);
    final name = t.location?.trim() ?? '';
    final String key, label;
    var sensitive = false;
    if (remote) {
      key = '_remote';
      label = 'Đặt trước / mua online';
    } else if (fav != null) {
      key = 'fav:${fav.id}';
      label = fav.name;
      sensitive = fav.sensitive;
    } else if (name.isNotEmpty) {
      key = 'name:${Fmt.fold(name)}';
      label = name;
      sensitive = sensitiveNames.any((p) => p.matchesName(name));
    } else if (c != null) {
      final near = day.places
          .where((p) => p.key.startsWith('geo:'))
          .firstWhere(
            (p) => p.entries.any((e) {
              final o = txnCoord(e.txn);
              return o != null && ReportEngine.haversine(o.lat, o.lng, c.lat, c.lng) <= 100;
            }),
            orElse: () => AlbumPlace('geo:${day.places.length}', coordLabelShort(c.lat, c.lng)),
          );
      key = near.key;
      label = near.label;
    } else {
      key = '_none';
      label = 'Không rõ địa điểm';
    }
    var place = day.places.where((p) => p.key == key).firstOrNull;
    if (place == null) {
      place = AlbumPlace(key, label, sensitive: sensitive, remote: remote);
      day.places.add(place);
    }
    final v = s.value[t.id];
    place.entries.add(AlbumEntry(t, v, f.photosOf(t.id), remote: remote));
    if (v != null) {
      place.total += v;
      day.total += v;
    }
  }
  final out = days.values.toList()..sort((a, b) => a.day == null ? -1 : (b.day == null ? 1 : a.day!.compareTo(b.day!)));
  return out;
}

/// Nhãn toạ độ rút gọn (3 số lẻ ≈ 100 m) — chỉ hiện trên máy, không đưa vào thẻ chia sẻ.
String coordLabelShort(double lat, double lng) => 'Vị trí ${lat.toStringAsFixed(3)}, ${lng.toStringAsFixed(3)}';

// ───────────────────────────── Phát lại hành trình ─────────────────────────────

/// Phát lại chuyến đi (dùng lại V3): mỗi bước một ngày của chuyến; khoản đặt trước nằm trước ngày đầu được tính vào bước đầu.
/// Khoản "đặt trước / mua online" chỉ vào tổng luỹ kế, không thành điểm. Không nối điểm thành đường đi (nét nối tuỳ chọn của
/// V3 ghi rõ "Thứ tự ghi nhận"). Tổng ở bước cuối = tổng chuyến (trừ khoản sau ngày cuối, nếu có).
ReplayModel tripReplay(Finance f, TripSummary s, {ReplayUnit unit = ReplayUnit.day, DateTime? day}) {
  final events = <ReplayEvent>[];
  for (final t in s.txns) {
    final v = s.value[t.id];
    if (v == null) continue;
    final c = s.isRemote(t.id) ? null : txnCoord(t);
    events.add(ReplayEvent(t.id, f.at(t), v, c?.lat, c?.lng));
  }
  DateTime? pick = day;
  if (unit == ReplayUnit.hour && pick == null) {
    final inside = events.where((e) => s.trip.inRange(e.at)).map((e) => e.at).toList()..sort();
    pick = inside.isEmpty ? s.trip.start : _day(inside.last);
  }
  return ReplayModel.assemble(events, s.coverage, from: s.trip.start, to: s.trip.endExclusive, unit: unit, day: pick);
}
