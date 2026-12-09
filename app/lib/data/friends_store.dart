import 'dart:async';

import 'package:flutter/foundation.dart';

import 'api.dart';
import 'relationships.dart';
import 'session.dart';

/// Một nguồn dữ liệu Bạn bè & Lời mời duy nhất trong phiên đăng nhập (FP02).
///
/// - Single-flight: nhiều màn hình (Bạn bè, Chat picker, Chia sẻ lịch, Đăng bài) dùng chung Future đang chạy.
/// - TTL trên RAM (mặc định 45s) + invalidation ngay sau mutation/realtime; không lưu xuống disk.
/// - Tách riêng `friends` và `requests` để lỗi một phần không khoá phần còn lại.
/// - Theo dõi `session.userId` bằng generation để tự xoá sạch và bỏ kết quả cũ khi đổi tài khoản / đăng xuất.
class FriendsStore extends ChangeNotifier {
  FriendsStore(
    this._api,
    this._session,
    this._relationships, {
    this.ttl = const Duration(seconds: 45),
    DateTime Function()? now,
  }) : _now = now ?? DateTime.now {
    _lastUserId = _session.isLoggedIn ? _session.userId : null;
    _session.addListener(_onSessionChanged);
  }

  final ApiClient _api;
  final Session _session;
  final RelationshipStore? _relationships;
  final Duration ttl;
  final DateTime Function() _now;

  int _gen = 0;
  String? _lastUserId;

  List<Map<String, dynamic>> friends = const [];
  List<Map<String, dynamic>> requests = const [];
  bool hasFriendsSnapshot = false;
  bool hasRequestsSnapshot = false;
  bool loadingFriends = false;
  bool loadingRequests = false;
  String? friendsError;
  String? requestsError;
  DateTime? _friendsLoadedAt;
  DateTime? _requestsLoadedAt;

  Future<List<Map<String, dynamic>>>? _inFlightFriends;
  Future<List<Map<String, dynamic>>>? _inFlightRequests;
  bool _dirtyFriends = false;
  bool _dirtyRequests = false;
  final Map<String, Future<Map<String, dynamic>>> _directInFlight = {};

  bool get isFriendsStale => _friendsLoadedAt == null || _now().difference(_friendsLoadedAt!) >= ttl;
  bool get isRequestsStale => _requestsLoadedAt == null || _now().difference(_requestsLoadedAt!) >= ttl;

  void _onSessionChanged() {
    final current = _session.isLoggedIn ? _session.userId : null;
    if (current != _lastUserId) {
      _lastUserId = current;
      reset();
    }
  }

  /// Xoá sạch cache khi đổi tài khoản / đăng xuất (không lộ dữ liệu tài khoản trước).
  void reset() {
    _gen++;
    friends = const [];
    requests = const [];
    hasFriendsSnapshot = false;
    hasRequestsSnapshot = false;
    loadingFriends = false;
    loadingRequests = false;
    friendsError = null;
    requestsError = null;
    _friendsLoadedAt = null;
    _requestsLoadedAt = null;
    _inFlightFriends = null;
    _inFlightRequests = null;
    _dirtyFriends = false;
    _dirtyRequests = false;
    _directInFlight.clear();
    notifyListeners();
  }

  /// Đánh dấu dữ liệu cũ để lần đọc / làm mới kế tiếp tải lại từ máy chủ.
  void invalidate({bool friends = true, bool requests = true, bool refreshIfInFlight = true}) {
    if (friends) {
      _friendsLoadedAt = null;
      if (refreshIfInFlight && _inFlightFriends != null) _dirtyFriends = true;
    }
    if (requests) {
      _requestsLoadedAt = null;
      if (refreshIfInFlight && _inFlightRequests != null) _dirtyRequests = true;
    }
  }

  /// Lấy danh sách bạn bè (single-flight + TTL). Nếu đã có snapshot còn hạn và `!force`, trả ngay không gọi API.
  Future<List<Map<String, dynamic>>> ensureFriends({bool force = false}) {
    if (!_session.isLoggedIn) return Future.value(const []);
    if (!force && hasFriendsSnapshot && !isFriendsStale) {
      return Future.value(friends);
    }
    if (_inFlightFriends != null) {
      if (force) _dirtyFriends = true;
      return _inFlightFriends!;
    }
    return _fetchFriends();
  }

  Future<List<Map<String, dynamic>>> _fetchFriends() {
    final gen = _gen;
    loadingFriends = true;
    friendsError = null;
    Future.microtask(() {
      if (gen == _gen && loadingFriends) notifyListeners();
    });

    late final Future<List<Map<String, dynamic>>> fut;
    fut = () async {
      try {
        final raw = await _api.get<List<dynamic>>('/friends');
        final list = raw.cast<Map>().map((e) => Map<String, dynamic>.from(e)).toList(growable: false);
        if (gen != _gen) return const <Map<String, dynamic>>[];
        friends = list;
        hasFriendsSnapshot = true;
        friendsError = null;
        _friendsLoadedAt = _now();
        for (final u in list) {
          final id = u['id'];
          if (id is String) _relationships?.seed(id, 'friend');
        }
        return friends;
      } on ApiException catch (e) {
        if (gen == _gen) {
          friendsError = e.offline ? 'Đang offline, chưa tải được danh sách bạn bè' : e.message;
        }
        return friends;
      } catch (_) {
        if (gen == _gen) {
          friendsError = 'Chưa tải được danh sách bạn bè';
        }
        return friends;
      } finally {
        if (identical(_inFlightFriends, fut)) {
          _inFlightFriends = null;
        }
        if (gen == _gen) {
          loadingFriends = false;
          notifyListeners();
          if (_dirtyFriends) {
            _dirtyFriends = false;
            unawaited(_fetchFriends());
          }
        }
      }
    }();
    _inFlightFriends = fut;
    return fut;
  }

  /// Lấy danh sách lời mời kết bạn (single-flight + TTL).
  Future<List<Map<String, dynamic>>> ensureRequests({bool force = false}) {
    if (!_session.isLoggedIn) return Future.value(const []);
    if (!force && hasRequestsSnapshot && !isRequestsStale) {
      return Future.value(requests);
    }
    if (_inFlightRequests != null) {
      if (force) _dirtyRequests = true;
      return _inFlightRequests!;
    }
    return _fetchRequests();
  }

  Future<List<Map<String, dynamic>>> _fetchRequests() {
    final gen = _gen;
    loadingRequests = true;
    requestsError = null;
    Future.microtask(() {
      if (gen == _gen && loadingRequests) notifyListeners();
    });

    late final Future<List<Map<String, dynamic>>> fut;
    fut = () async {
      try {
        final raw = await _api.get<List<dynamic>>('/friends/requests');
        final list = raw.cast<Map>().map((e) => Map<String, dynamic>.from(e)).toList(growable: false);
        if (gen != _gen) return const <Map<String, dynamic>>[];
        requests = list;
        hasRequestsSnapshot = true;
        requestsError = null;
        _requestsLoadedAt = _now();
        for (final x in list) {
          final u = x['user'];
          if (u is Map && u['id'] is String) {
            _relationships?.seed(u['id'] as String, x['isIncoming'] == true ? 'incoming' : 'outgoing', x['id'] as String?);
          }
        }
        return requests;
      } on ApiException catch (e) {
        if (gen == _gen) {
          requestsError = e.offline ? 'Đang offline, chưa tải được lời mời' : e.message;
        }
        return requests;
      } catch (_) {
        if (gen == _gen) {
          requestsError = 'Chưa tải được lời mời';
        }
        return requests;
      } finally {
        if (identical(_inFlightRequests, fut)) {
          _inFlightRequests = null;
        }
        if (gen == _gen) {
          loadingRequests = false;
          notifyListeners();
          if (_dirtyRequests) {
            _dirtyRequests = false;
            unawaited(_fetchRequests());
          }
        }
      }
    }();
    _inFlightRequests = fut;
    return fut;
  }

  /// Làm mới đồng thời cả bạn bè & lời mời (độc lập nhau: một phần lỗi không làm mất phần kia).
  Future<void> refreshAll({bool force = true}) async {
    await Future.wait([
      ensureFriends(force: force),
      ensureRequests(force: force),
    ]);
  }

  /// Mở hoặc tạo hội thoại trực tiếp 1-1: single-flight theo `userId` để chống double-tap / điều hướng trùng (FP08).
  Future<Map<String, dynamic>> openDirect(String userId) {
    final existing = _directInFlight[userId];
    if (existing != null) return existing;
    final gen = _gen;
    final fut = _api.post<Map<String, dynamic>>('/conversations/direct', {'userId': userId}).whenComplete(() {
      if (gen == _gen) _directInFlight.remove(userId);
    });
    _directInFlight[userId] = fut;
    return fut;
  }

  @override
  void dispose() {
    _session.removeListener(_onSessionChanged);
    super.dispose();
  }
}
