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
  DateTime get createdAt => DateTime.tryParse(m['createdAt'] as String? ?? '') ?? DateTime(2000);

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

/// Nội dung gửi đi khi chia sẻ vào phòng (chưa kèm Id). Dùng chung cho lúc gửi và lúc đối chiếu bản máy chủ trả về.
Map<String, dynamic> shareBody(int kind, {required PlaceDraft place, String? title, String? note, DateTime? meetAt, List<PlaceDraft> options = const []}) {
  final body = place.toJson();
  if (title != null) {
    body['name'] = title;
    // Điểm hẹn: tiêu đề là tên điểm hẹn, tên nơi chọn trên bản đồ thành địa chỉ (không mất).
    // (Gán từng khoá: dạng literal trộn `'name': ?title` với `if (… title != null) 'address'` từng làm mất khoá address khi chạy test.)
    if (kind == SharedKind.meeting && place.name.isNotEmpty) body['address'] = place.address ?? place.name;
  }
  body['note'] = note;
  if (kind == SharedKind.meeting && meetAt != null) body['meetAt'] = meetAt.toUtc().toIso8601String();
  if (kind == SharedKind.vote) body['options'] = [for (final o in options) o.toJson()];
  return body;
}

/// Bản máy chủ trả về có đúng nội dung [body] vừa gửi không (gửi lại cùng Id thì máy chủ trả bản ĐÃ LƯU, có thể là nội dung cũ).
bool sharedAsSent(SharedPlace p, Map<String, dynamic> body) {
  String text(Object? v) => (v as String? ?? '').trim();
  bool coord(Object? a, Object? b) => a == null || b == null ? a == b : ((a as num) - (b as num)).abs() < 1e-6;
  bool place(Map<dynamic, dynamic> a, Map<dynamic, dynamic> b) =>
      text(a['name']) == text(b['name']) &&
      text(a['address']) == text(b['address']) &&
      coord(a['latitude'], b['latitude']) &&
      coord(a['longitude'], b['longitude']) &&
      a['precision'] == b['precision'];
  if (text(p.note) != text(body['note'])) return false;
  if (p.kind == SharedKind.vote) {
    final a = (p.m['options'] as List?) ?? const [], b = (body['options'] as List?) ?? const [];
    if (text(p.name) != text(body['name']) || a.length != b.length) return false;
    for (var i = 0; i < a.length; i++) {
      if (!place(a[i] as Map, b[i] as Map)) return false;
    }
    return true;
  }
  final at = DateTime.tryParse(body['meetAt'] as String? ?? '');
  if (p.kind == SharedKind.meeting && at != null && !(p.meetAt?.isAtSameMomentAs(at) ?? false)) return false;
  return place(p.m, body);
}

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

  /// Đã thu hồi hẳn (xoá mềm trên máy chủ, Id không dùng lại): sự kiện cập nhật đến muộn cũng không đưa lại.
  final Set<String> _revoked = {};

  /// Bản đã bỏ khỏi RAM khi dọn: ảnh chụp cũ kèm tin nhắn không còn đáng tin, thẻ phải hỏi lại máy chủ.
  final Set<String> _dropped = {};
  final Map<String, Future<SharedPlace?>> _inFlight = {};

  /// Đồng hồ thứ tự: mỗi yêu cầu lấy một số lúc GỬI, mỗi thay đổi ghi lại số lúc xảy ra. Phản hồi của yêu cầu gửi trước một thay đổi
  /// (sự kiện mới hơn, thu hồi, rời phòng, chặn, kết nối lại, đổi tài khoản) đã hết hiệu lực với phần bị đổi.
  int _clock = 0;
  int _clearedAt = 0;
  final Map<String, int> _idAt = {}, _roomAt = {}, _ownerAt = {}, _listAt = {};

  /// Tăng mỗi lần dọn toàn bộ — widget đang mở so sánh để tải lại.
  int generation = 0;

  /// Tài khoản mà dữ liệu trong kho thuộc về (null = đã đăng xuất).
  String? get userId => _user;

  SharedPlace? get(String id) => _byId[id];
  bool isGone(String id) => _gone.contains(id);

  /// Mất quyền SAU mốc [start] (hoặc đã thu hồi hẳn) → phản hồi của yêu cầu gửi lúc [start] không được đưa lại.
  bool goneSince(String id, int start) => _revoked.contains(id) || (_gone.contains(id) && (_idAt[id] ?? 0) > start);
  bool needsRefetch(String id) => _dropped.contains(id);
  Iterable<SharedPlace> get all => _byId.values;

  /// Địa điểm chung của một phòng, mới nhất trước (như máy chủ). Nguồn duy nhất cho màn "Địa điểm chung".
  List<SharedPlace> groupPlaces(String conversationId) =>
      [
        for (final p in _byId.values)
          if (p.kind == SharedKind.groupPlace && p.conversationId == conversationId) p,
      ]..sort((a, b) {
        final c = b.createdAt.compareTo(a.createdAt);
        return c != 0 ? c : b.id.compareTo(a.id);
      });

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
    _clearedAt = ++_clock;
    _dropped.addAll(_byId.keys);
    _dropped.addAll(_gone);
    _byId.clear();
    _gone.clear();
    _revoked.clear();
    _inFlight.clear();
    for (final m in [_idAt, _roomAt, _ownerAt, _listAt]) {
      m.clear();
    }
    notifyListeners();
  }

  /// Số thứ tự cho một yêu cầu sắp gửi (dùng với [adopt]).
  int begin() => ++_clock;

  void _set(SharedPlace p) {
    _byId[p.id] = p;
    _idAt[p.id] = ++_clock;
    _gone.remove(p.id);
    _dropped.remove(p.id);
  }

  /// Nhận bản mới từ sự kiện realtime (bỏ bản cũ hơn bản đang có, bản đã thu hồi).
  void put(SharedPlace p) {
    final cur = _byId[p.id];
    if (_revoked.contains(p.id) || (cur != null && cur.updatedAt.isAfter(p.updatedAt))) return;
    _set(p);
    notifyListeners();
  }

  /// Phản hồi API của yêu cầu gửi lúc [start] còn dùng được cho [p] không; được thì ghi vào kho (chưa báo).
  bool _accept(SharedPlace p, int start) {
    if (_clearedAt > start || _revoked.contains(p.id)) return false;
    if ((_roomAt[p.conversationId] ?? 0) > start || (_ownerAt[p.ownerId] ?? 0) > start) return false;
    final cur = _byId[p.id];
    if (cur != null && cur.updatedAt.isAfter(p.updatedAt)) return false;
    // Đã đổi sau khi gửi yêu cầu: phiếu bầu / trả lời không đổi updatedAt nên bằng nhau vẫn coi là cũ.
    if ((_idAt[p.id] ?? 0) > start && (cur == null || !p.updatedAt.isAfter(cur.updatedAt))) return false;
    _set(p);
    return true;
  }

  /// Nhận các địa điểm kèm trang tin nhắn tải từ API (đã lọc quyền lúc [start]) → thẻ chưa cuộn tới cũng được dọn / thu hồi đúng.
  void adopt(Iterable<SharedPlace> places, int start) {
    var changed = false;
    for (final p in places) {
      if (_accept(p, start)) {
        changed = true;
      } else if (!_byId.containsKey(p.id) && !_gone.contains(p.id)) {
        _dropped.add(p.id);
      }
    }
    if (changed) notifyListeners();
  }

  /// Không còn xem được. [revoked] = thu hồi hẳn (khác với 403 / 404 của một lần đọc).
  void markGone(String id, {bool revoked = false}) {
    _byId.remove(id);
    _idAt[id] = ++_clock;
    _gone.add(id);
    if (revoked) _revoked.add(id);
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
      _idAt[id] = ++_clock;
      _dropped.add(id);
    }
    _inFlight.clear(); // yêu cầu đang chạy có thể thuộc phần vừa mất quyền → lần xem sau gửi yêu cầu mới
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
        // accessLost: chỉ mất quyền xem bài, tác giả có thể mở lại
        if (id != null) markGone(id, revoked: e.data['accessLost'] != true);
      case 'PostUpdated':
        final p = SharedPlace.tryParse(e.data['checkIn']);
        // Bản phát chung dựng theo tác giả → quyền quản lý tính lại theo người đang xem
        if (p != null) put(SharedPlace({...p.m, 'canManage': p.ownerId == _user}));
      case 'MessageReceived':
        final p = SharedPlace.tryParse(e.data['sharedPlace']);
        if (p != null) put(p);
      case 'MessageUpdated':
        if (e.data['isRecalled'] == true) {
          final mid = e.data['id'];
          for (final p in _byId.values.where((p) => p.messageId == mid).toList()) {
            markGone(p.id, revoked: true);
          }
        }
      case 'ConversationRemoved':
        final cid = e.data['conversationId'] as String?;
        if (cid == null) return;
        _roomAt[cid] = ++_clock;
        purgeWhere((p) => p.conversationId == cid, always: true);
      case 'ConversationMembersChanged':
        // Vai trò / thành viên đổi → quyền quản lý, số phiếu có thể đổi: bỏ bản cũ của phòng, widget tự tải lại
        final cid = e.data['id'] as String?;
        if (cid == null) return;
        _roomAt[cid] = ++_clock;
        purgeWhere((p) => p.conversationId == cid, always: true);
      case 'RelationshipChanged':
        final uid = e.data['userId'] as String?;
        if (uid == null) return;
        _ownerAt[uid] = ++_clock;
        purgeWhere((p) => p.ownerId == uid, always: true);
    }
  }

  // ───────────────────────────── API

  /// Tải một địa điểm (gộp yêu cầu trùng). Hết quyền / đã thu hồi → null và ghi nhận "không còn".
  /// (Khối lệnh, không phải `=> remove(id)`: remove trả về chính Future này, whenComplete sẽ chờ nó → treo.)
  Future<SharedPlace?> fetch(String id) {
    final running = _inFlight[id];
    if (running != null) return running;
    late final Future<SharedPlace?> f;
    f = _fetch(id).whenComplete(() {
      if (identical(_inFlight[id], f)) _inFlight.remove(id); // chỉ dọn chính mình, không dọn lượt mới sau khi kho bị dọn
    });
    return _inFlight[id] = f;
  }

  Future<SharedPlace?> _fetch(String id) async {
    final start = begin();
    try {
      final p = SharedPlace(await _api.get<Map<String, dynamic>>('/shared-places/$id'));
      if (_accept(p, start)) notifyListeners();
      return p;
    } on ApiException catch (e) {
      if (e.status == 403 || e.status == 404) {
        if (_clearedAt <= start && (_idAt[id] ?? 0) <= start) markGone(id);
        return null;
      }
      rethrow;
    }
  }

  /// Danh sách địa điểm trong phòng. Chỉ phần còn hiệu lực được ghi vào kho; lượt gửi trước về sau lượt gửi sau thì bỏ cả lượt.
  Future<List<SharedPlace>> listRoom(String conversationId, {int? kind}) async {
    final start = begin();
    final r = await _api.get<List<dynamic>>('/shared-places/conversations/$conversationId', query: {'kind': ?kind});
    final list = [for (final x in r) SharedPlace((x as Map).cast<String, dynamic>())];
    final key = '$conversationId|${kind ?? 0}';
    if (_clearedAt > start || (_roomAt[conversationId] ?? 0) > start || (_listAt[key] ?? 0) > start) return list;
    _listAt[key] = start;
    for (final p in list) {
      _accept(p, start);
    }
    // Đang có trên máy mà máy chủ không còn trả (lỡ sự kiện) → bỏ. Danh sách chạm trần thì không kết luận được.
    if (list.length < _listMax) {
      final ids = {for (final p in list) p.id};
      final missing = [
        for (final p in _byId.values)
          if (p.conversationId == conversationId && (kind == null || p.kind == kind) && !ids.contains(p.id) && (_idAt[p.id] ?? 0) <= start) p.id,
      ];
      for (final id in missing) {
        _byId.remove(id);
        _dropped.add(id);
      }
    }
    notifyListeners();
    return list;
  }

  /// Trần danh sách phòng của máy chủ (SharedPlaceService.ListMax).
  static const _listMax = 200;

  /// Gửi ghim / điểm hẹn / bình chọn vào phòng → tin nhắn (map) do máy chủ trả.
  /// [id]: mã của MỘT ý định gửi. Gửi lại sau khi mất phản hồi phải dùng lại đúng mã — máy chủ trả bản đã lưu, không tạo thêm tin / push.
  Future<Map<String, dynamic>> sendToRoom(
    String conversationId,
    int kind, {
    required PlaceDraft place,
    String? id,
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
    final start = begin();
    final msg = await _api.post<Map<String, dynamic>>('/shared-places/conversations/$conversationId/$path', {
      'id': id ?? newId(),
      ...shareBody(kind, place: place, title: title, note: note, meetAt: meetAt, options: options),
      'clientSentAt': DateTime.now().toUtc().toIso8601String(),
    });
    final p = SharedPlace.tryParse(msg['sharedPlace']);
    if (p != null && _accept(p, start)) notifyListeners();
    return msg;
  }

  /// [id]: như [sendToRoom].
  Future<SharedPlace> addGroupPlace(String conversationId, PlaceDraft place, {String? id, String? note}) => _apply(
    () => _api.post<Map<String, dynamic>>('/shared-places/conversations/$conversationId/places', {
      'id': id ?? newId(),
      ...shareBody(SharedKind.groupPlace, place: place, note: note),
    }),
  );

  Future<SharedPlace> _apply(Future<Map<String, dynamic>> Function() call) async {
    final start = begin();
    final p = SharedPlace(await call());
    if (_accept(p, start)) notifyListeners();
    return p;
  }

  Future<SharedPlace> vote(String id, String? optionId) => _apply(() => _api.put<Map<String, dynamic>>('/shared-places/$id/vote', {'optionId': optionId}));
  Future<SharedPlace> rsvp(String id, int? status) => _apply(() => _api.put<Map<String, dynamic>>('/shared-places/$id/rsvp', {'status': status}));
  Future<SharedPlace> closeVote(String id) => _apply(() => _api.post<Map<String, dynamic>>('/shared-places/$id/close'));
  Future<SharedPlace> addOption(String id, PlaceDraft o) => _apply(() => _api.post<Map<String, dynamic>>('/shared-places/$id/options', o.toJson()));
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
    return _apply(() => _api.patch<Map<String, dynamic>>('/shared-places/$id/meeting', body));
  }

  Future<void> revoke(String id) async {
    await _api.delete('/shared-places/$id');
    markGone(id, revoked: true);
  }

  /// Gắn / đổi check-in: PUT theo bài nên gửi lại chỉ cập nhật bản hiện có, không thêm bản ghi (Id chỉ dùng khi bài chưa có check-in).
  Future<SharedPlace> setCheckIn(String postId, PlaceDraft place) =>
      _apply(() => _api.put<Map<String, dynamic>>('/shared-places/posts/$postId/checkin', {'id': newId(), ...place.toJson()}));

  Future<void> removeCheckIn(String postId) async {
    await _api.delete('/shared-places/posts/$postId/checkin');
    for (final p in _byId.values.where((p) => p.postId == postId).toList()) {
      markGone(p.id, revoked: true);
    }
  }

  /// Bản đồ bạn bè — luôn tải mới (không giữ bản cũ giữa các lần mở).
  Future<List<FriendMapItem>> friendMap() async {
    final r = await _api.get<List<dynamic>>('/shared-places/friends-map');
    return [for (final x in r) FriendMapItem((x as Map).cast<String, dynamic>())];
  }
}

// ───────────────────────────── Danh sách sống cho màn đang mở

/// Danh sách của một màn đang mở: chỉ nhận phản hồi của lượt tải mới nhất, tải lại khi kho bị dọn (kết nối lại / đổi quyền / đổi tài
/// khoản), gom sự kiện gần nhau và chạy tối đa một lượt kế tiếp cho các thay đổi đến trong lúc đang tải.
abstract class LivePlaces extends ChangeNotifier {
  LivePlaces(this.store) : _gen = store.generation, _user = store.userId {
    store.addListener(_onStore);
    unawaited(load());
  }

  final SharedPlacesStore store;
  int _gen, _req = 0;
  String? _user;
  bool _loading = false, _again = false, _disposed = false;
  Timer? _timer;

  bool loaded = false;
  Object? error;
  bool get loading => _loading;

  /// Khoảng gom sự kiện trước khi tải lại.
  static const gather = Duration(milliseconds: 350);

  /// Gọi API; trả hàm ghi kết quả (chỉ chạy khi lượt này còn hiệu lực).
  Future<void Function()> request();

  /// Bỏ dữ liệu của tài khoản trước.
  void reset();

  /// [quiet]: làm mới theo sự kiện — lỗi tạm thời thì giữ danh sách đang có thay vì thay bằng màn lỗi.
  Future<void> load({bool quiet = false}) async {
    if (_disposed) return;
    _timer?.cancel();
    _timer = null;
    final my = ++_req;
    _loading = true;
    _again = false;
    try {
      final apply = await request();
      if (my != _req) return;
      apply();
      loaded = true;
      error = null;
    } catch (e) {
      if (my != _req) return;
      final denied = e is ApiException && !e.transient;
      if (!quiet || !loaded || denied) error = e;
    }
    _loading = false;
    notifyListeners();
    if (_again) refreshSoon();
  }

  void refreshSoon() {
    if (_disposed) return;
    if (_loading) {
      _again = true;
    } else {
      _timer ??= Timer(gather, () => load(quiet: true));
    }
  }

  void _onStore() {
    if (store.generation == _gen) return onStoreChanged();
    _gen = store.generation;
    if (store.userId != _user) {
      _user = store.userId;
      _req++; // lượt đang chạy thuộc tài khoản trước
      loaded = _loading = _again = false;
      error = null;
      _timer?.cancel();
      _timer = null;
      reset();
    }
    notifyListeners();
    if (_user != null) unawaited(load());
  }

  void onStoreChanged() {}

  @override
  void dispose() {
    _disposed = true;
    _req++;
    _timer?.cancel();
    store.removeListener(_onStore);
    super.dispose();
  }
}

/// Địa điểm chung của một phòng: nội dung đọc thẳng từ kho theo Id (API, sự kiện, thao tác tại máy cùng một nguồn).
class RoomPlaces extends LivePlaces {
  RoomPlaces(super.store, this.conversationId);
  final String conversationId;

  List<SharedPlace> get items => store.groupPlaces(conversationId);

  @override
  Future<void Function()> request() async {
    await store.listRoom(conversationId, kind: SharedKind.groupPlace);
    return () {};
  }

  @override
  void reset() {}

  @override
  void onStoreChanged() => notifyListeners();
}

/// Bản đồ bạn bè đang mở. Sự kiện chỉ báo "có thay đổi" rồi tải lại từ máy chủ: người gửi trong nhóm chung có thể không phải bạn,
/// nên không bao giờ tự ghép điểm từ tin nhắn. Thu hồi / chặn / rời phòng thì ẩn ngay.
class FriendMapPlaces extends LivePlaces {
  FriendMapPlaces(super.store, Realtime realtime) {
    _sub = realtime.events.listen(_onEvent);
  }

  /// Trần của máy chủ (SharedPlaceService.FriendMapMax): chỉ trả các địa điểm gần nhất.
  static const max = 500;

  late final StreamSubscription<RtEvent> _sub;
  List<FriendMapItem> items = const [];

  /// Bản đã biết của từng địa điểm: phiếu / trả lời điểm hẹn phát lại cùng `updatedAt`, không đổi gì trên bản đồ.
  final Map<String, DateTime> _known = {};

  bool get atLimit => items.length >= max;

  @override
  Future<void Function()> request() async {
    final start = store.begin();
    final r = await store.friendMap();
    return () => items = [
      for (final i in r)
        if (!store.goneSince(i.id, start)) i,
    ];
  }

  @override
  void reset() {
    items = const [];
    _known.clear();
  }

  void _drop(bool Function(FriendMapItem i) test) {
    final keep = [
      for (final i in items)
        if (!test(i)) i,
    ];
    if (keep.length == items.length) return;
    items = keep;
    notifyListeners();
  }

  void _onEvent(RtEvent e) {
    switch (e.method) {
      case 'SharedPlaceRemoved':
        _drop((i) => i.id == e.data['id']);
      case 'RelationshipChanged': // kho đã báo tải lại
        _drop((i) => i.ownerId == e.data['userId']);
      case 'ConversationRemoved':
        final cid = e.data['conversationId'];
        if (cid != null) _drop((i) => i.conversationId == cid);
      case 'ConversationCreated': // được thêm vào nhóm: có thể đã có sẵn điểm của bạn bè
        refreshSoon();
      case 'PostUpdated': // đổi người xem của bài có check-in
        if (e.data['checkIn'] != null || items.any((i) => i.postId != null && i.postId == e.data['id'])) refreshSoon();
      case 'SharedPlaceUpdated' || 'MessageReceived':
        final p = SharedPlace.tryParse(e.method == 'MessageReceived' ? e.data['sharedPlace'] : e.data);
        if (p == null || p.kind == SharedKind.vote || p.ownerId == store.userId) return;
        if (_known[p.id] == p.updatedAt) return;
        _known[p.id] = p.updatedAt;
        refreshSoon();
    }
  }

  @override
  void dispose() {
    _sub.cancel();
    super.dispose();
  }
}
