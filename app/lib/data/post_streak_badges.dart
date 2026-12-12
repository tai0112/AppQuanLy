import 'dart:async';

import 'package:flutter/widgets.dart';

import 'api.dart';

/// Ngày hiện tại theo giờ Việt Nam (UTC+7, không đổi giờ) dạng yyyy-MM-dd — khớp StreakRules.VnDay ở máy chủ.
String vnDay(DateTime now) {
  final d = now.toUtc().add(const Duration(hours: 7));
  return '${d.year.toString().padLeft(4, '0')}-${d.month.toString().padLeft(2, '0')}-${d.day.toString().padLeft(2, '0')}';
}

/// Huy hiệu chuỗi đăng bài (🔥N cạnh tên) của nhiều người — MỘT nguồn theo tài khoản đang đăng nhập.
///
/// - Màn hình (bảng tin, bạn bè, chat) gọi [want] với các ID đang hiển thị; kho gộp trong [debounce], loại trùng / đang tải / còn hạn,
///   chia lô ≤ [maxBatch] rồi gọi `POST /posts/streak/badges` — không có request theo từng hàng, không gọi trong build.
/// - Chỉ giữ trong RAM [ttl] (kể cả kết quả rỗng); không ghi vào cache lâu dài.
/// - Phản hồi thành công thiếu một ID đã hỏi = gỡ số cũ. Phản hồi về muộn sau khi ID bị [invalidate] → bỏ qua và hỏi lại.
/// - Máy chủ cũ (404) / không có quyền (403): ẩn hết, không hỏi lại tới hết [ttl]; mất mạng: giữ số còn hạn, hỏi lại sau.
/// - Qua 0 giờ (giờ VN) / quay lại foreground / kết nối lại: làm mới các ID đang xem.
class PostStreakBadges extends ChangeNotifier with WidgetsBindingObserver {
  PostStreakBadges(this._api, {required this.userId, DateTime Function()? clock, bool observeLifecycle = true}) : _clock = clock ?? DateTime.now {
    if (observeLifecycle) {
      WidgetsBinding.instance.addObserver(this);
      _observing = true;
    }
    _day = vnDay(_clock());
  }

  static const ttl = Duration(minutes: 5);
  static const debounce = Duration(milliseconds: 50);
  static const maxBatch = 100;

  final ApiClient _api;
  final String? userId;
  final DateTime Function() _clock;
  bool _observing = false;

  final _days = <String, int>{};
  final _fetchedAt = <String, DateTime>{};
  final _gen = <String, int>{};
  final _pending = <String>{};
  final _inflight = <String>{};

  /// ID đã được màn hình yêu cầu gần đây (đang / vừa hiển thị) → làm mới định kỳ, qua ngày, kết nối lại.
  final _seen = <String, DateTime>{};
  Timer? _flushTimer, _tick, _midnight;
  DateTime? _unavailableUntil;
  late String _day;
  bool _disposed = false;
  bool _foreground = true;

  /// Số request đã gửi (kiểm thử gộp lô).
  int requests = 0;

  /// Số ngày hiện tại (> 0) của [id], null = không hiện huy hiệu.
  int? daysOf(String? id) => id == null ? null : _days[id];

  /// Các ID đang có số (để đối soát khi quan hệ đổi).
  Iterable<String> get knownIds => _days.keys;

  bool _fresh(String id, DateTime now) {
    final at = _fetchedAt[id];
    return at != null && now.difference(at) < ttl;
  }

  /// Màn hình đang hiển thị các người này. [force] (kéo làm mới) bỏ qua hạn cache.
  void want(Iterable<String?> ids, {bool force = false}) {
    if (_disposed || userId == null) return;
    final now = _clock();
    var added = false;
    for (final id in ids) {
      if (id == null || id.isEmpty) continue;
      _seen[id] = now;
      if (_inflight.contains(id) || _pending.contains(id)) continue;
      if (!force && _fresh(id, now)) continue;
      _pending.add(id);
      added = true;
    }
    _ensureTimers();
    if (added) _schedule();
  }

  /// Số của [id] có thể đã đổi (bài mới, quan hệ đổi): phản hồi đang bay bị bỏ qua, hỏi lại nếu đang hiển thị.
  void invalidate(String id) {
    if (_disposed) return;
    _gen[id] = (_gen[id] ?? 0) + 1;
    _fetchedAt.remove(id);
    if (_seen.containsKey(id)) want([id]);
  }

  /// Gỡ số ngay (huỷ bạn / chặn / xoá) rồi hỏi lại máy chủ nếu còn hiển thị.
  void drop(String id) {
    if (_disposed) return;
    final had = _days.remove(id) != null;
    invalidate(id);
    if (had) notifyListeners();
  }

  /// Số của chính mình từ trạng thái chuỗi đầy đủ (máy chủ đã xác nhận) — ưu tiên hơn số đọc theo lô.
  void setSelf(int? currentDays) {
    final id = userId;
    if (_disposed || id == null || currentDays == null) return;
    _gen[id] = (_gen[id] ?? 0) + 1; // phản hồi lô cũ đang bay không ghi đè
    _fetchedAt[id] = _clock();
    if (_put(id, currentDays)) notifyListeners();
  }

  /// Làm mới mọi ID đang xem (kéo làm mới, kết nối lại, qua ngày).
  void refreshVisible() {
    if (_disposed) return;
    _fetchedAt.clear();
    want(_recentSeen(), force: true);
  }

  Iterable<String> _recentSeen() {
    final now = _clock();
    _seen.removeWhere((_, at) => now.difference(at) > ttl * 2);
    return _seen.keys.toList();
  }

  bool _put(String id, int days) {
    if (days > 0) {
      if (_days[id] == days) return false;
      _days[id] = days;
      return true;
    }
    return _days.remove(id) != null;
  }

  void _schedule() {
    _flushTimer ??= Timer(debounce, () {
      _flushTimer = null;
      unawaited(_flush());
    });
  }

  Future<void> _flush() async {
    if (_disposed || _pending.isEmpty) return;
    final now = _clock();
    if (_unavailableUntil != null && now.isBefore(_unavailableUntil!)) {
      _pending.clear();
      return;
    }
    final all = _pending.toList();
    _pending.clear();
    for (var i = 0; i < all.length; i += maxBatch) {
      unawaited(_fetch(all.sublist(i, i + maxBatch > all.length ? all.length : i + maxBatch)));
    }
  }

  Future<void> _fetch(List<String> ids) async {
    final gens = {for (final id in ids) id: _gen[id] ?? 0};
    _inflight.addAll(ids);
    requests++;
    var changed = false;
    final retry = <String>[];
    try {
      final r = await _api.post<Map<String, dynamic>>('/posts/streak/badges', {'userIds': ids});
      if (_disposed) return;
      final got = <String, int>{};
      for (final it in (r['items'] as List? ?? const [])) {
        final m = it as Map;
        final id = m['userId'] as String?;
        final d = (m['currentDays'] as num?)?.toInt() ?? 0;
        if (id != null) got[id] = d;
      }
      final asOf = r['asOfVnDay'] as String?;
      if (asOf != null && asOf != _day) _day = asOf;
      final at = _clock();
      for (final id in ids) {
        if ((_gen[id] ?? 0) != gens[id]) {
          retry.add(id); // bị invalidate khi đang tải → kết quả có thể cũ
          continue;
        }
        _fetchedAt[id] = at;
        if (_put(id, got[id] ?? 0)) changed = true;
      }
    } on ApiException catch (e) {
      if (_disposed) return;
      final at = _clock();
      if (!e.transient) {
        // Máy chủ cũ chưa có API / không có quyền bài viết → tắt huy hiệu tới hết hạn, không làm hỏng màn hình
        _unavailableUntil = at.add(ttl);
        if (_days.isNotEmpty) {
          _days.clear();
          changed = true;
        }
      } else {
        // Mất mạng: giữ số còn hạn, bỏ số đã hết hạn; thử lại ở chu kỳ sau (không hỏi liên tục)
        for (final id in ids) {
          final old = _fetchedAt[id];
          if (old == null || at.difference(old) >= ttl) {
            if (_days.remove(id) != null) changed = true;
          }
          _fetchedAt[id] = at.subtract(ttl).add(const Duration(seconds: 60));
        }
      }
    } catch (_) {
      // Dữ liệu lạ → bỏ qua lô này
    } finally {
      _inflight.removeAll(ids);
    }
    if (_disposed) return;
    if (changed) notifyListeners();
    if (retry.isNotEmpty) want(retry);
  }

  void _ensureTimers() {
    if (_disposed || !_foreground) return;
    _tick ??= Timer.periodic(ttl, (_) => want(_recentSeen()));
    if (_midnight == null) {
      final now = _clock().toUtc();
      final vn = now.add(const Duration(hours: 7));
      final next = DateTime.utc(vn.year, vn.month, vn.day + 1).subtract(const Duration(hours: 7));
      _midnight = Timer(next.difference(now) + const Duration(seconds: 1), () {
        _midnight = null;
        _checkDay();
      });
    }
  }

  /// Sang ngày mới (giờ VN): số hôm trước có thể đã hết hiệu lực → ẩn hết rồi hỏi lại các ID đang xem.
  void _checkDay() {
    if (_disposed) return;
    final today = vnDay(_clock());
    if (today == _day) {
      _ensureTimers();
      return;
    }
    _day = today;
    for (final id in _days.keys) {
      _gen[id] = (_gen[id] ?? 0) + 1;
    }
    final had = _days.isNotEmpty;
    _days.clear();
    _fetchedAt.clear();
    if (had) notifyListeners();
    want(_recentSeen());
  }

  /// Kết nối realtime lại: có thể đã lỡ sự kiện → hỏi lại các ID đang xem.
  void onReconnect() => refreshVisible();

  /// Kiểm thử: đặt số cho một người như máy chủ vừa trả.
  @visibleForTesting
  void debugSet(String id, int days) {
    _fetchedAt[id] = _clock();
    if (_put(id, days)) notifyListeners();
  }

  /// Kiểm thử: chạy kiểm tra qua ngày ngay.
  @visibleForTesting
  void debugCheckDay() => _checkDay();

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      _foreground = true;
      _checkDay();
      want(_recentSeen()); // chỉ ID hết hạn mới được hỏi lại
    } else if (state == AppLifecycleState.paused || state == AppLifecycleState.hidden) {
      _foreground = false;
      _tick?.cancel();
      _tick = null;
      _midnight?.cancel();
      _midnight = null;
    }
  }

  @override
  void dispose() {
    _disposed = true;
    _flushTimer?.cancel();
    _tick?.cancel();
    _midnight?.cancel();
    if (_observing) WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }
}
