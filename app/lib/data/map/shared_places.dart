// Map V5 — địa điểm chia sẻ (ghim tĩnh, điểm hẹn, bình chọn, check-in, địa điểm chung, bản đồ bạn bè).
// Kho RIÊNG trên máy chủ, chỉ tạo khi người dùng bấm gửi; không đọc giao dịch / nơi quen / chuyến đi để tự sinh vị trí.
// Trên máy: chỉ giữ trong RAM (không ghi Hive) — đăng xuất / đổi tài khoản / kết nối lại / bị xoá khỏi nhóm / chặn → dọn ngay,
// lần xem sau tải lại qua API (máy chủ kiểm quyền) nên không bao giờ hiện lại dữ liệu đã mất quyền.
import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';

import '../api.dart';
import '../local_store.dart' show newId;
import '../realtime.dart';
import '../session.dart';
import '../../data/report/report_engine.dart';
import 'favorite_places.dart';
import 'regions.dart';
import 'trip_share.dart' show PrivateZones;

/// Loại địa điểm chia sẻ — khớp enum máy chủ.
abstract final class SharedKind {
  static const pin = 1, meeting = 2, vote = 3, checkIn = 4, groupPlace = 5;

  static String label(int k) => switch (k) {
    meeting => 'Điểm hẹn',
    vote => 'Bình chọn địa điểm',
    checkIn => 'Check-in',
    groupPlace => 'Địa điểm chung',
    _ => 'Ghim vị trí',
  };
}

/// Mức chính xác do người gửi chọn.
abstract final class PlacePrecision {
  static const exact = 1, approximate = 2;
}

/// Trả lời điểm hẹn.
abstract final class Rsvp {
  static const going = 1, notGoing = 2, maybe = 3;
  static String label(int s) => switch (s) {
    going => 'Đi',
    notGoing => 'Không đi',
    _ => 'Chưa chắc',
  };
}

/// Toạ độ theo mức chính xác (giống máy chủ): chính xác 5 chữ số (~1 m), gần đúng 2 chữ số (~1 km).
double roundCoord(double v, int precision) {
  final f = precision == PlacePrecision.approximate ? 100.0 : 100000.0;
  final r = (v.abs() * f).round() / f;
  return v < 0 ? -r : r;
}

/// Một địa điểm người dùng chọn để chia sẻ (chưa gửi).
class PlaceDraft {
  const PlaceDraft({required this.name, this.address, this.lat, this.lng, this.precision = PlacePrecision.exact});
  final String name;
  final String? address;
  final double? lat, lng;
  final int precision;

  bool get hasCoord => lat != null && lng != null;

  PlaceDraft withPrecision(int p) => PlaceDraft(name: name, address: address, lat: lat, lng: lng, precision: p);

  /// Toạ độ sẽ gửi đi (đã làm tròn trên máy trước khi gửi).
  double? get sentLat => lat == null ? null : roundCoord(lat!, precision);
  double? get sentLng => lng == null ? null : roundCoord(lng!, precision);

  Map<String, dynamic> toJson() => {'name': name, 'address': address, 'latitude': sentLat, 'longitude': sentLng, 'precision': precision};
}

class SharedOption {
  SharedOption(this.m);
  final Map<String, dynamic> m;
  String get id => m['id'] as String;
  String get name => m['name'] as String? ?? '';
  String? get address => m['address'] as String?;
  double? get lat => (m['latitude'] as num?)?.toDouble();
  double? get lng => (m['longitude'] as num?)?.toDouble();
  int get votes => (m['votes'] as num?)?.toInt() ?? 0;
}

/// Địa điểm chia sẻ như người xem hiện tại thấy (dữ liệu máy chủ đã lọc theo quyền).
class SharedPlace {
  SharedPlace(this.m);
  final Map<String, dynamic> m;

  static SharedPlace? tryParse(Object? o) => o is Map && o['id'] is String ? SharedPlace(o.cast<String, dynamic>()) : null;

  String get id => m['id'] as String;
  int get kind => (m['kind'] as num?)?.toInt() ?? SharedKind.pin;
  String get ownerId => m['ownerId'] as String? ?? '';
  String? get conversationId => m['conversationId'] as String?;
  String? get postId => m['postId'] as String?;
  String? get messageId => m['messageId'] as String?;
  String get name => m['name'] as String? ?? '';
  String? get address => m['address'] as String?;
  String? get note => m['note'] as String?;
  double? get lat => (m['latitude'] as num?)?.toDouble();
  double? get lng => (m['longitude'] as num?)?.toDouble();
  bool get hasCoord => lat != null && lng != null;
  int get precision => (m['precision'] as num?)?.toInt() ?? PlacePrecision.exact;
  bool get approximate => precision == PlacePrecision.approximate;
  DateTime? get meetAt => DateTime.tryParse(m['meetAt'] as String? ?? '')?.toLocal();
  DateTime? get closedAt => DateTime.tryParse(m['closedAt'] as String? ?? '')?.toLocal();
  bool get closed => closedAt != null;
  bool get canManage => m['canManage'] == true;
  List<SharedOption> get options => [for (final o in (m['options'] as List?) ?? const []) SharedOption((o as Map).cast<String, dynamic>())];
  String? get myVote => m['myVoteOptionId'] as String?;
  int get totalVotes => (m['totalVotes'] as num?)?.toInt() ?? 0;
  List<({String userId, int status})> get rsvps => [
    for (final r in (m['rsvps'] as List?) ?? const []) (userId: (r as Map)['userId'] as String, status: (r['status'] as num).toInt()),
  ];
  int? get myRsvp => (m['myRsvp'] as num?)?.toInt();
  DateTime get updatedAt => DateTime.tryParse(m['updatedAt'] as String? ?? '') ?? DateTime(2000);

  /// Lựa chọn dẫn đầu (bằng phiếu → null).
  SharedOption? get leader {
    final o = options;
    if (o.isEmpty) return null;
    final top = o.map((x) => x.votes).reduce(math.max);
    if (top == 0) return null;
    final best = o.where((x) => x.votes == top).toList();
    return best.length == 1 ? best.first : null;
  }
}

/// Một điểm trên bản đồ bạn bè.
class FriendMapItem {
  FriendMapItem(this.m);
  final Map<String, dynamic> m;
  String get id => m['id'] as String;
  int get kind => (m['kind'] as num?)?.toInt() ?? SharedKind.pin;
  Map<String, dynamic> get owner => (m['owner'] as Map).cast<String, dynamic>();
  String get ownerId => owner['id'] as String? ?? '';
  String get ownerName => owner['displayName'] as String? ?? '';
  String get name => m['name'] as String? ?? '';
  String? get address => m['address'] as String?;
  double get lat => (m['latitude'] as num).toDouble();
  double get lng => (m['longitude'] as num).toDouble();
  bool get approximate => (m['precision'] as num?)?.toInt() == PlacePrecision.approximate;
  DateTime? get meetAt => DateTime.tryParse(m['meetAt'] as String? ?? '')?.toLocal();
  DateTime get createdAt => DateTime.tryParse(m['createdAt'] as String? ?? '')?.toLocal() ?? DateTime(2000);
  String? get conversationId => m['conversationId'] as String?;
  String? get postId => m['postId'] as String?;
}

/// Kiểm tra vùng riêng tư (V4: nơi quen "Tên nhạy cảm" + vùng đã lưu đánh dấu riêng tư) trước khi chia sẻ một điểm.
/// Trả về câu báo lỗi khi điểm / tên nằm trong vùng riêng tư; null = được phép.
String? privateZoneIssue(PlaceDraft d, PrivateZones zones) {
  if (d.hasCoord && zones.excludes(d.lat!, d.lng!)) {
    return 'Điểm này nằm trong vùng riêng tư của bạn. Hãy chọn điểm khác (hoặc bỏ đánh dấu riêng tư trong Nơi quen / Vùng).';
  }
  if (zones.excludesName(d.name)) return 'Tên này thuộc nơi quen được đánh dấu "Tên nhạy cảm". Hãy đặt tên khác.';
  return null;
}

/// Vùng riêng tư của hồ sơ đang dùng (chỉ trên máy).
PrivateZones privateZonesOf(FavoritePlacesRepo favorites, RegionsRepo regions, Set<String> privateRegionIds) =>
    PrivateZones.of(favorites: favorites.all(), regions: regions.all(), privateRegionIds: privateRegionIds);

/// Khoảng cách (m) — dùng để gom ghim trùng trên bản đồ bạn bè.
double distanceM(double lat1, double lng1, double lat2, double lng2) => ReportEngine.haversine(lat1, lng1, lat2, lng2);

/// Kho địa điểm chia sẻ trong phiên (RAM). Tự dọn khi: đổi tài khoản / đăng xuất, kết nối realtime lại (mọi thứ tải lại qua API có
/// kiểm quyền), bị xoá khỏi phòng / rời phòng (ConversationRemoved), chặn / huỷ kết bạn (RelationshipChanged), thu hồi (SharedPlaceRemoved).
class SharedPlacesStore extends ChangeNotifier {
  SharedPlacesStore(this._api, this._session, this._realtime) {
    _user = _session.isLoggedIn ? _session.userId : null;
    _epoch = _realtime.connectionEpoch;
    _session.addListener(_onSession);
    _realtime.addListener(_onRealtime);
    _sub = _realtime.events.listen(onEvent);
  }

  final ApiClient _api;
  final Session _session;
  final Realtime _realtime;
  StreamSubscription<RtEvent>? _sub;
  String? _user;
  int _epoch = 0;

  final Map<String, SharedPlace> _byId = {};
  final Set<String> _gone = {};
  final Map<String, Future<SharedPlace?>> _inFlight = {};

  /// Tăng mỗi lần dọn toàn bộ — widget đang mở so sánh để tải lại.
  int generation = 0;

  SharedPlace? get(String id) => _byId[id];
  bool isGone(String id) => _gone.contains(id);
  Iterable<SharedPlace> get all => _byId.values;

  @override
  void dispose() {
    _session.removeListener(_onSession);
    _realtime.removeListener(_onRealtime);
    _sub?.cancel();
    super.dispose();
  }

  void _onSession() {
    final u = _session.isLoggedIn ? _session.userId : null;
    if (u != _user) {
      _user = u;
      clear();
    }
  }

  /// Kết nối lại sau khi rớt: có thể đã lỡ sự kiện thu hồi / rời nhóm → bỏ hết bản trên RAM, lần xem sau tải lại có kiểm quyền.
  void _onRealtime() {
    final e = _realtime.connectionEpoch;
    if (e == _epoch) return;
    _epoch = e;
    clear(); // luôn tăng generation: màn đang mở (bản đồ bạn bè, địa điểm chung) tải lại dù RAM đang trống
  }

  void clear() {
    generation++;
    _byId.clear();
    _gone.clear();
    _inFlight.clear();
    notifyListeners();
  }

  /// Nhận bản mới từ API / realtime (bỏ bản cũ hơn bản đang có).
  void put(SharedPlace p) {
    final cur = _byId[p.id];
    if (cur != null && cur.updatedAt.isAfter(p.updatedAt)) return;
    _byId[p.id] = p;
    _gone.remove(p.id);
    notifyListeners();
  }

  void markGone(String id) {
    _byId.remove(id);
    _gone.add(id);
    notifyListeners();
  }

  /// Bỏ mọi địa điểm thoả [test] (đã mất quyền). [always] = vẫn báo màn đang mở tải lại dù RAM không có mục nào khớp
  /// (vd. bản đồ bạn bè không giữ mục trong kho này).
  void purgeWhere(bool Function(SharedPlace p) test, {bool always = false}) {
    final ids = [
      for (final p in _byId.values)
        if (test(p)) p.id,
    ];
    if (ids.isEmpty && !always) return;
    for (final id in ids) {
      _byId.remove(id);
    }
    generation++;
    notifyListeners();
  }

  @visibleForTesting
  void onEvent(RtEvent e) {
    switch (e.method) {
      case 'SharedPlaceUpdated':
        final p = SharedPlace.tryParse(e.data);
        if (p != null) put(p);
      case 'SharedPlaceRemoved':
        final id = e.data['id'] as String?;
        if (id != null) markGone(id);
      case 'MessageReceived':
        final p = SharedPlace.tryParse(e.data['sharedPlace']);
        if (p != null) put(p);
      case 'MessageUpdated':
        if (e.data['isRecalled'] == true) {
          final mid = e.data['id'];
          for (final p in _byId.values.where((p) => p.messageId == mid).toList()) {
            markGone(p.id);
          }
        }
      case 'ConversationRemoved':
        final cid = e.data['conversationId'] as String?;
        if (cid != null) purgeWhere((p) => p.conversationId == cid, always: true);
      case 'ConversationMembersChanged':
        // Vai trò / thành viên đổi → quyền quản lý, số phiếu có thể đổi: bỏ bản cũ của phòng, widget tự tải lại
        final cid = e.data['id'] as String?;
        if (cid != null) purgeWhere((p) => p.conversationId == cid);
      case 'RelationshipChanged':
        final uid = e.data['userId'] as String?;
        if (uid != null) purgeWhere((p) => p.ownerId == uid, always: true);
    }
  }

  // ───────────────────────────── API

  /// Tải một địa điểm (gộp yêu cầu trùng). Hết quyền / đã thu hồi → null và ghi nhận "không còn".
  /// (Khối lệnh, không phải `=> remove(id)`: remove trả về chính Future này, whenComplete sẽ chờ nó → treo.)
  Future<SharedPlace?> fetch(String id) => _inFlight[id] ??= _fetch(id).whenComplete(() {
    _inFlight.remove(id);
  });

  Future<SharedPlace?> _fetch(String id) async {
    final gen = generation;
    try {
      final r = await _api.get<Map<String, dynamic>>('/shared-places/$id');
      final p = SharedPlace(r);
      if (gen == generation) put(p);
      return p;
    } on ApiException catch (e) {
      if (e.status == 403 || e.status == 404) {
        markGone(id);
        return null;
      }
      rethrow;
    }
  }

  Future<List<SharedPlace>> listRoom(String conversationId, {int? kind}) async {
    final r = await _api.get<List<dynamic>>('/shared-places/conversations/$conversationId', query: {'kind': ?kind});
    final list = [for (final x in r) SharedPlace((x as Map).cast<String, dynamic>())];
    for (final p in list) {
      _byId[p.id] = p;
      _gone.remove(p.id);
    }
    notifyListeners();
    return list;
  }

  /// Gửi ghim / điểm hẹn / bình chọn vào phòng → tin nhắn (map) do máy chủ trả.
  Future<Map<String, dynamic>> sendToRoom(
    String conversationId,
    int kind, {
    required PlaceDraft place,
    String? title,
    String? note,
    DateTime? meetAt,
    List<PlaceDraft> options = const [],
  }) async {
    final path = switch (kind) {
      SharedKind.meeting => 'meeting',
      SharedKind.vote => 'vote',
      _ => 'pin',
    };
    final body = <String, dynamic>{'id': newId(), ...place.toJson()};
    if (title != null) {
      body['name'] = title;
      // Điểm hẹn: tiêu đề là tên điểm hẹn, tên nơi chọn trên bản đồ thành địa chỉ (không mất).
      // (Gán từng khoá: dạng literal trộn `'name': ?title` với `if (… title != null) 'address'` từng làm mất khoá address khi chạy test.)
      if (kind == SharedKind.meeting && place.name.isNotEmpty) body['address'] = place.address ?? place.name;
    }
    body.addAll({
      'note': note,
      if (meetAt != null) 'meetAt': meetAt.toUtc().toIso8601String(),
      if (kind == SharedKind.vote) 'options': [for (final o in options) o.toJson()],
      'clientSentAt': DateTime.now().toUtc().toIso8601String(),
    });
    final msg = await _api.post<Map<String, dynamic>>('/shared-places/conversations/$conversationId/$path', body);
    final p = SharedPlace.tryParse(msg['sharedPlace']);
    if (p != null) put(p);
    return msg;
  }

  Future<SharedPlace> addGroupPlace(String conversationId, PlaceDraft place, {String? note}) async {
    final r = await _api.post<Map<String, dynamic>>('/shared-places/conversations/$conversationId/places', {'id': newId(), ...place.toJson(), 'note': note});
    final p = SharedPlace(r);
    put(p);
    return p;
  }

  Future<SharedPlace> _apply(Future<Map<String, dynamic>> f) async {
    final p = SharedPlace(await f);
    put(p);
    return p;
  }

  Future<SharedPlace> vote(String id, String? optionId) => _apply(_api.put<Map<String, dynamic>>('/shared-places/$id/vote', {'optionId': optionId}));
  Future<SharedPlace> rsvp(String id, int? status) => _apply(_api.put<Map<String, dynamic>>('/shared-places/$id/rsvp', {'status': status}));
  Future<SharedPlace> closeVote(String id) => _apply(_api.post<Map<String, dynamic>>('/shared-places/$id/close'));
  Future<SharedPlace> addOption(String id, PlaceDraft o) => _apply(_api.post<Map<String, dynamic>>('/shared-places/$id/options', o.toJson()));
  Future<SharedPlace> updateMeeting(String id, {String? name, PlaceDraft? place, DateTime? meetAt, String? note}) {
    // Gán từng khoá (không trộn `?x` với `if` trong một literal — xem sendToRoom).
    final body = <String, dynamic>{};
    if (name != null) body['name'] = name;
    if (place != null) {
      body.addAll({'address': place.address ?? '', 'latitude': place.sentLat, 'longitude': place.sentLng, 'precision': place.precision});
      if (!place.hasCoord) body['clearCoordinates'] = true;
    }
    if (meetAt != null) body['meetAt'] = meetAt.toUtc().toIso8601String();
    if (note != null) body['note'] = note;
    return _apply(_api.patch<Map<String, dynamic>>('/shared-places/$id/meeting', body));
  }

  Future<void> revoke(String id) async {
    await _api.delete('/shared-places/$id');
    markGone(id);
  }

  Future<SharedPlace> setCheckIn(String postId, PlaceDraft place) async {
    final r = await _api.put<Map<String, dynamic>>('/shared-places/posts/$postId/checkin', {'id': newId(), ...place.toJson()});
    final p = SharedPlace(r);
    put(p);
    return p;
  }

  Future<void> removeCheckIn(String postId) async {
    await _api.delete('/shared-places/posts/$postId/checkin');
    purgeWhere((p) => p.postId == postId);
  }

  /// Bản đồ bạn bè — luôn tải mới (không giữ bản cũ giữa các lần mở).
  Future<List<FriendMapItem>> friendMap() async {
    final r = await _api.get<List<dynamic>>('/shared-places/friends-map');
    return [for (final x in r) FriendMapItem((x as Map).cast<String, dynamic>())];
  }
}
