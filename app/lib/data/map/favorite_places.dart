// Danh bạ nơi quen (Map V2a → V2b), theo chủ sở hữu (id tài khoản hoặc hồ sơ khách 'guest').
// - Tài khoản (V2b): mỗi nơi quen là một bản ghi `favoritePlaces` trong LocalStore → đồng bộ qua /sync như dữ liệu khác
//   (mẫu ghi nhanh nhúng trong `templatesJson`). Đăng xuất xoá bản trên máy; máy khác kéo về theo tài khoản.
// - Khách: vẫn CHỈ trên máy này (meta `map.places.v1.guest`), không bao giờ tự chép sang tài khoản khi đăng nhập.
// - Dữ liệu V2a của tài khoản (meta `map.places.v1.<userId>`) được nhập vào bản ghi đồng bộ ĐÚNG MỘT LẦN (cờ
//   `map.places.imported.<userId>`), chỉ khi đúng tài khoản đang đăng nhập; meta cũ giữ nguyên để quay lui về bản V2a vẫn đọc được.
//
// Quy ước:
// - ID ổn định (UUID v7), KHÔNG dùng tên làm khoá → hai chi nhánh cùng tên là hai bản ghi độc lập.
// - Xoá = xoá mềm (deletedAt); giao dịch KHÔNG bị đụng tới (giao dịch giữ bản chụp tên + toạ độ lúc lưu).
// - `revision` do máy chủ quản lý (xem SyncService.Places.cs): sửa trên máy gửi kèm phiên bản máy đang biết; máy khác đã sửa / xoá
//   trước → máy chủ từ chối "conflict", máy này lấy bản máy chủ (ghi lại tên nơi bị thay để báo người dùng).
// - Giữ khoá lạ của bản mới hơn khi bản cũ đọc / ghi lại.
import 'dart:convert';

import '../../core/format.dart';
import '../local_store.dart';
import '../models.dart';
import '../report/report_engine.dart';
import 'coords.dart';

/// Mẫu ghi nhanh gắn với một nơi quen (tối đa [FavoritePlace.maxTemplates]).
class QuickTemplate {
  const QuickTemplate({required this.id, required this.amount, required this.currencyCode, this.categoryId, this.label});
  final String id;
  final double amount;
  final String currencyCode;
  final String? categoryId;

  /// Tên ngắn do người dùng đặt ("Cà phê"); null = dùng tên danh mục.
  final String? label;

  Map<String, dynamic> toJson() => {'id': id, 'amount': amount, 'currencyCode': currencyCode, 'categoryId': ?categoryId, 'label': ?label};

  static QuickTemplate? fromJson(Object? j) {
    if (j is! Map) return null;
    final id = j['id'], amount = j['amount'], cur = j['currencyCode'];
    if (id is! String || amount is! num || !amount.isFinite || amount <= 0 || cur is! String || cur.isEmpty) return null;
    return QuickTemplate(
      id: id,
      amount: amount.toDouble(),
      currencyCode: cur,
      categoryId: j['categoryId'] is String ? j['categoryId'] as String : null,
      label: j['label'] is String && (j['label'] as String).trim().isNotEmpty ? (j['label'] as String).trim() : null,
    );
  }
}

/// Một nơi quen do người dùng xác nhận.
class FavoritePlace {
  FavoritePlace({
    required this.id,
    required this.name,
    this.lat,
    this.lng,
    int radiusM = defaultRadius,
    this.icon = 'place',
    this.color,
    this.categoryId,
    this.sensitive = false,
    this.starred = false,
    this.aliases = const [],
    this.templates = const [],
    required this.createdAt,
    required this.updatedAt,
    this.deletedAt,
    this.revision = 0,
    this.extra = const {},
  }) : radiusM = clampRadius(radiusM);

  static const defaultRadius = 50, minRadius = 20, maxRadius = 300, maxTemplates = 3;
  static int clampRadius(num r) => r.isFinite ? r.round().clamp(minRadius, maxRadius) : defaultRadius;

  final String id;
  final String name;
  final double? lat, lng;

  /// Bán kính nhận diện (m), 20–300, mặc định 50.
  final int radiusM;

  /// Tên icon trong `appIcons` ('place' = ghim mặc định).
  final String icon;

  /// Màu ARGB; null = màu theme.
  final int? color;

  /// Danh mục mặc định khi ghi tại đây.
  final String? categoryId;

  /// Tên nhạy cảm (nhà, cơ quan…): ẩn tên khi bật chế độ riêng tư / ẩn số tiền.
  final bool sensitive;

  /// Yêu thích (lọc "Yêu thích").
  final bool starred;

  /// Tên địa điểm cũ trong giao dịch khi lưu từ ghim (để khớp lịch sử sau khi đổi tên).
  final List<String> aliases;
  final List<QuickTemplate> templates;
  final DateTime createdAt, updatedAt;
  final DateTime? deletedAt;

  /// Phiên bản máy chủ mà máy này biết (V2b). 0 = chưa từng lên máy chủ / dữ liệu khách.
  final int revision;

  /// Khoá lạ (bản mới hơn thêm) — giữ nguyên khi ghi lại.
  final Map<String, dynamic> extra;

  bool get hasCoord => lat != null && lng != null;
  bool get deleted => deletedAt != null;

  /// Tên khớp (bỏ dấu, không phân biệt hoa thường) với tên chính hoặc tên cũ.
  bool matchesName(String? n) {
    final f = Fmt.fold((n ?? '').trim());
    if (f.isEmpty) return false;
    return Fmt.fold(name.trim()) == f || aliases.any((a) => Fmt.fold(a.trim()) == f);
  }

  /// Khoảng cách (m) tới điểm; null khi nơi quen không có toạ độ.
  double? distanceTo(double lat, double lng) => hasCoord ? ReportEngine.haversine(this.lat!, this.lng!, lat, lng) : null;

  FavoritePlace copyWith({
    String? name,
    double? Function()? lat,
    double? Function()? lng,
    int? radiusM,
    String? icon,
    int? Function()? color,
    String? Function()? categoryId,
    bool? sensitive,
    bool? starred,
    List<String>? aliases,
    List<QuickTemplate>? templates,
    DateTime? updatedAt,
    DateTime? Function()? deletedAt,
    int? revision,
  }) => FavoritePlace(
    id: id,
    name: name ?? this.name,
    lat: lat != null ? lat() : this.lat,
    lng: lng != null ? lng() : this.lng,
    radiusM: radiusM ?? this.radiusM,
    icon: icon ?? this.icon,
    color: color != null ? color() : this.color,
    categoryId: categoryId != null ? categoryId() : this.categoryId,
    sensitive: sensitive ?? this.sensitive,
    starred: starred ?? this.starred,
    aliases: aliases ?? this.aliases,
    templates: (templates ?? this.templates).take(maxTemplates).toList(),
    createdAt: createdAt,
    updatedAt: updatedAt ?? this.updatedAt,
    deletedAt: deletedAt != null ? deletedAt() : this.deletedAt,
    revision: revision ?? this.revision,
    extra: extra,
  );

  Map<String, dynamic> toJson() => {
    ...extra,
    'id': id,
    'name': name,
    'lat': lat,
    'lng': lng,
    'radiusM': radiusM,
    'icon': icon,
    'color': color,
    'categoryId': categoryId,
    'sensitive': sensitive,
    'starred': starred,
    'aliases': aliases,
    'templates': [for (final t in templates) t.toJson()],
    'createdAt': createdAt.toUtc().toIso8601String(),
    'updatedAt': updatedAt.toUtc().toIso8601String(),
    'deletedAt': deletedAt?.toUtc().toIso8601String(),
  };

  /// Bản ghi đồng bộ (`favoritePlaces`, V2b): danh sách lưu dạng chuỗi JSON (`aliasesJson`, `templatesJson`) như các bảng khác.
  /// Mọi trường đều có mặt (kể cả null) để LocalStore.put không giữ lại giá trị cũ.
  Map<String, dynamic> toRecord() => {
    ...extra,
    'id': id,
    'name': name,
    'lat': lat,
    'lng': lng,
    'radiusM': radiusM,
    'icon': icon,
    'color': color,
    'categoryId': categoryId,
    'sensitive': sensitive,
    'starred': starred,
    'aliasesJson': jsonEncode(aliases),
    'templatesJson': jsonEncode([for (final t in templates) t.toJson()]),
    'revision': revision,
    'createdAt': createdAt.toUtc().toIso8601String(),
    'deletedAt': deletedAt?.toUtc().toIso8601String(),
  };

  static List<Object?> _list(Object? arr, Object? str) {
    if (arr is List) return arr;
    if (str is String && str.isNotEmpty) {
      try {
        final v = jsonDecode(str);
        if (v is List) return v;
      } catch (_) {}
    }
    return const [];
  }

  static const _known = {
    'id',
    'name',
    'lat',
    'lng',
    'radiusM',
    'icon',
    'color',
    'categoryId',
    'sensitive',
    'starred',
    'aliases',
    'templates',
    'createdAt',
    'updatedAt',
    'deletedAt',
    'aliasesJson',
    'templatesJson',
    'revision',
  };

  /// Đọc một bản ghi; dữ liệu hỏng (thiếu id / tên) → null. Toạ độ lỗi → bỏ toạ độ (không thành 0).
  static FavoritePlace? fromJson(Object? j) {
    if (j is! Map) return null;
    final id = j['id'], name = j['name'];
    if (id is! String || id.isEmpty || name is! String || name.trim().isEmpty) return null;
    final c = normalizeCoord(j['lat'], j['lng']);
    DateTime? dt(Object? v) => v is String ? DateTime.tryParse(v) : null;
    final created = dt(j['createdAt']) ?? DateTime.fromMillisecondsSinceEpoch(0, isUtc: true);
    return FavoritePlace(
      id: id,
      name: name.trim(),
      lat: c.issue == CoordIssue.ok ? c.lat : null,
      lng: c.issue == CoordIssue.ok ? c.lng : null,
      radiusM: j['radiusM'] is num ? (j['radiusM'] as num).toInt() : defaultRadius,
      icon: j['icon'] is String && (j['icon'] as String).isNotEmpty ? j['icon'] as String : 'place',
      color: j['color'] is int ? j['color'] as int : null,
      categoryId: j['categoryId'] is String ? j['categoryId'] as String : null,
      sensitive: j['sensitive'] == true,
      starred: j['starred'] == true,
      aliases: _list(j['aliases'], j['aliasesJson']).whereType<String>().toList(),
      templates: _list(j['templates'], j['templatesJson']).map(QuickTemplate.fromJson).whereType<QuickTemplate>().take(maxTemplates).toList(),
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

/// Đọc / ghi danh bạ nơi quen của MỘT chủ sở hữu. Tài khoản → bản ghi đồng bộ `favoritePlaces`; khách ('guest') → meta máy.
/// Không tự chép dữ liệu khách sang tài khoản.
class FavoritePlacesRepo {
  FavoritePlacesRepo(this.store, String? owner) : owner = owner == null || owner.isEmpty ? 'guest' : owner;
  final LocalStore store;
  final String owner;

  static const version = 1;

  /// Khoá meta V2a (khách vẫn dùng; tài khoản chỉ đọc một lần để nhập).
  static String keyOf(String owner) => 'map.places.v$version.$owner';

  /// Cờ "đã nhập dữ liệu V2a của tài khoản này vào bản ghi đồng bộ".
  static String importedKeyOf(String owner) => 'map.places.imported.$owner';
  String get _key => keyOf(owner);

  /// Đồng bộ theo tài khoản (false = hồ sơ khách, chỉ trên máy).
  bool get synced => owner != 'guest';

  /// Đồng hồ (test thay được).
  DateTime Function() clock = DateTime.now;

  Map<String, dynamic> _raw() {
    final s = store.meta(_key);
    if (s == null) return {'v': version};
    try {
      final m = jsonDecode(s);
      if (m is Map) return m.cast<String, dynamic>();
    } catch (_) {}
    // Hỏng: giữ bản sao để không mất dữ liệu, bắt đầu danh bạ rỗng.
    store.setMeta('$_key.bak', s);
    store.setMeta(_key, null);
    return {'v': version};
  }

  /// Bản ghi đồng bộ thuộc chủ sở hữu này (tạo trên máy: `_owner`; kéo về: `userId`).
  bool _mine(Map<String, dynamic> r) {
    final o = r['_owner'] ?? r['userId'];
    return o == null ? store.meta('lastUserId') == owner : o == owner;
  }

  /// Mọi nơi quen (mặc định bỏ bản đã xoá), yêu thích trước rồi mới cập nhật gần nhất.
  List<FavoritePlace> all({bool includeDeleted = false}) {
    final List<FavoritePlace> out;
    if (synced) {
      importLegacy(store, owner);
      out = [
        for (final r in store.all(E.favoritePlaces, includeDeleted: true))
          if (_mine(r))
            if (FavoritePlace.fromJson(r) case final p? when includeDeleted || !p.deleted) p,
      ];
    } else {
      final raw = _raw()['items'];
      out = [
        if (raw is List)
          for (final j in raw)
            if (FavoritePlace.fromJson(j) case final p? when includeDeleted || !p.deleted) p,
      ];
    }
    out.sort((a, b) => a.starred != b.starred ? (a.starred ? -1 : 1) : b.updatedAt.compareTo(a.updatedAt));
    return out;
  }

  FavoritePlace? byId(String id) => all().where((p) => p.id == id).firstOrNull;

  void _write(List<FavoritePlace> items) {
    final raw = _raw();
    store.setMeta(
      _key,
      jsonEncode({
        ...raw,
        'v': version,
        'items': [for (final p in items) p.toJson()],
      }),
    );
  }

  /// Ghi một nơi quen: tài khoản → bản ghi đồng bộ (chờ đẩy lên); khách → meta.
  void _store(FavoritePlace p) {
    if (synced) {
      store.put(E.favoritePlaces, {...p.toRecord(), '_owner': owner});
      return;
    }
    final items = all(includeDeleted: true);
    final i = items.indexWhere((x) => x.id == p.id);
    if (i < 0) {
      items.add(p);
    } else {
      items[i] = p;
    }
    _write(items);
  }

  /// Phiên bản máy chủ máy này đang biết cho [id] (sửa từ bản chụp cũ trên màn hình vẫn gửi đúng phiên bản mới nhất của máy).
  int _knownRevision(FavoritePlace p) => synced ? ((store.getAny(E.favoritePlaces, p.id)?['revision'] as num?)?.toInt() ?? p.revision) : p.revision;

  /// Tạo nơi quen mới với ID mới.
  FavoritePlace create({
    required String name,
    double? lat,
    double? lng,
    int radiusM = FavoritePlace.defaultRadius,
    String icon = 'place',
    int? color,
    String? categoryId,
    bool sensitive = false,
    bool starred = false,
    List<String> aliases = const [],
  }) {
    final now = clock();
    final c = normalizeCoord(lat, lng);
    final p = FavoritePlace(
      id: newId(),
      name: name.trim(),
      lat: c.issue == CoordIssue.ok ? c.lat : null,
      lng: c.issue == CoordIssue.ok ? c.lng : null,
      radiusM: radiusM,
      icon: icon,
      color: color,
      categoryId: categoryId,
      sensitive: sensitive,
      starred: starred,
      aliases: [
        for (final a in aliases)
          if (a.trim().isNotEmpty && Fmt.fold(a.trim()) != Fmt.fold(name.trim())) a.trim(),
      ],
      createdAt: now,
      updatedAt: now,
    );
    _store(p);
    return p;
  }

  /// Ghi đè theo ID (đổi tên / toạ độ / mẫu…). Không có ID trong danh bạ → thêm.
  FavoritePlace save(FavoritePlace p) {
    final n = p.copyWith(updatedAt: clock(), revision: _knownRevision(p));
    _store(n);
    return n;
  }

  /// Xoá mềm: ẩn khỏi danh bạ, bỏ mẫu ghi nhanh; GIAO DỊCH và lịch sử địa điểm giữ nguyên.
  void remove(String id) {
    final cur = all(includeDeleted: true).where((x) => x.id == id).firstOrNull;
    if (cur == null) return;
    final now = clock();
    _store(cur.copyWith(deletedAt: () => now, updatedAt: now, templates: const [], revision: _knownRevision(cur)));
  }

  /// Nhập danh bạ V2a (meta `map.places.v1.<owner>`) của tài khoản [owner] vào bản ghi đồng bộ — ĐÚNG MỘT LẦN, chỉ khi [owner]
  /// là tài khoản đang đăng nhập trên máy (`lastUserId`). Không bao giờ nhập dữ liệu khách. Bỏ qua nơi đã xoá và ID đã có.
  /// Không báo thay đổi (an toàn khi gọi trong lúc dựng giao diện); lượt đồng bộ kế tiếp đẩy lên. Trả về số nơi đã nhập.
  static int importLegacy(LocalStore store, String? owner) {
    if (owner == null || owner.isEmpty || owner == 'guest' || store.meta('lastUserId') != owner) return 0;
    final raw = store.meta(keyOf(owner));
    if (raw == null || store.meta(importedKeyOf(owner)) != null) return 0;
    var n = 0;
    try {
      final m = jsonDecode(raw);
      final items = m is Map ? m['items'] : null;
      if (items is List) {
        for (final j in items) {
          final p = FavoritePlace.fromJson(j);
          if (p == null || p.deleted || store.getAny(E.favoritePlaces, p.id) != null) continue;
          store.put(E.favoritePlaces, {...p.copyWith(revision: 0).toRecord(), '_owner': owner}, notify: false);
          n++;
        }
      }
    } catch (_) {
      store.setMeta('${keyOf(owner)}.bak', raw); // hỏng: giữ bản sao, không nhập gì
    }
    store.setMeta(importedKeyOf(owner), DateTime.now().toUtc().toIso8601String());
    return n;
  }

  /// Tên các nơi quen mà thay đổi trên máy này bị thay bằng bản mới hơn từ máy khác (xung đột đồng bộ), mới nhất trước.
  List<String> conflicts() => [for (final c in (jsonDecode(store.meta(LocalStore.placeConflictsKey) ?? '[]') as List).whereType<Map>()) '${c['name'] ?? ''}'];

  void clearConflicts() => store.setMeta(LocalStore.placeConflictsKey, null);
}

/// Bộ lọc danh bạ.
enum PlaceFilter { all, starred, recent, near }

/// Tìm nơi quen theo tên (bỏ dấu, gồm cả tên cũ) + bộ lọc. [near] = điểm đang chọn (không phải GPS nền).
/// [lastUsed] = lần ghi gần nhất tại từng nơi (id → thời điểm) để lọc / xếp "Gần đây".
List<FavoritePlace> searchFavorites(
  List<FavoritePlace> all,
  String query, {
  PlaceFilter filter = PlaceFilter.all,
  ({double lat, double lng})? near,
  Map<String, DateTime> lastUsed = const {},
  double nearMeters = 1000,
  int limit = 50,
}) {
  final q = Fmt.fold(query.trim());
  var out = all.where((p) => !p.deleted && (q.isEmpty || Fmt.fold(p.name).contains(q) || p.aliases.any((a) => Fmt.fold(a).contains(q)))).toList();
  switch (filter) {
    case PlaceFilter.all:
      break;
    case PlaceFilter.starred:
      out = out.where((p) => p.starred).toList();
    case PlaceFilter.recent:
      out = out.where((p) => lastUsed.containsKey(p.id)).toList()..sort((a, b) => lastUsed[b.id]!.compareTo(lastUsed[a.id]!));
    case PlaceFilter.near:
      if (near == null) return const [];
      out = out.where((p) => p.hasCoord && p.distanceTo(near.lat, near.lng)! <= nearMeters).toList()
        ..sort((a, b) => a.distanceTo(near.lat, near.lng)!.compareTo(b.distanceTo(near.lat, near.lng)!));
  }
  return out.take(limit).toList();
}

/// Gán từng khoản chi vào TỐI ĐA MỘT nơi quen (không tính hai lần, không gộp hai quán khác nhau):
/// - có toạ độ: chỉ các nơi có bán kính chứa điểm; nếu khoản có tên thì tên phải khớp (chi nhánh cùng tên được phân biệt
///   bằng bán kính); khoản không tên → nơi gần nhất trong số nơi chứa điểm;
/// - không toạ độ: tên khớp đúng MỘT nơi quen (tên trùng nhiều chi nhánh → không đoán).
Map<String, List<Txn>> assignToPlaces(Iterable<Txn> txns, List<FavoritePlace> places) {
  final live = places.where((p) => !p.deleted).toList();
  final out = <String, List<Txn>>{};
  for (final t in txns) {
    if (t.type != TxType.expense) continue;
    final c = txnCoord(t);
    final name = t.location?.trim() ?? '';
    FavoritePlace? hit;
    if (c != null) {
      double best = double.infinity;
      for (final p in live) {
        final d = p.distanceTo(c.lat, c.lng);
        if (d == null || d > p.radiusM) continue;
        if (name.isNotEmpty && !p.matchesName(name)) continue;
        if (d < best) {
          best = d;
          hit = p;
        }
      }
    } else if (name.isNotEmpty) {
      final named = live.where((p) => p.matchesName(name)).toList();
      if (named.length == 1) hit = named.single;
    }
    if (hit != null) out.putIfAbsent(hit.id, () => []).add(t);
  }
  return out;
}
