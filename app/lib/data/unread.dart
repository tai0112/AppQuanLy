import 'dart:async';

import 'package:flutter/widgets.dart';

import 'api.dart';
import 'realtime.dart';
import 'session.dart';

/// Bộ đếm "chưa đọc" dùng cho huy hiệu menu (tin nhắn, thông báo...).
/// - Khi SignalR đang kết nối: ưu tiên sự kiện realtime, chỉ đối soát nền mỗi 180s ở foreground.
/// - Khi mất SignalR: fallback polling 60s ở foreground; không polling khi app ở background.
/// - Single-flight + trailing invalidation để chống gọi trùng.
class UnreadCounter extends ChangeNotifier with WidgetsBindingObserver {
  UnreadCounter(this.api, this.session, this.realtime, {required this.events, required this.load}) {
    _wasLoggedIn = session.isLoggedIn;
    _wasConnected = realtime.connected;
    session.addListener(_onSession);
    realtime.addListener(_onRealtime);
    WidgetsBinding.instance.addObserver(this);
    _sub = realtime.events.listen((e) {
      if (events.contains(e.method)) refresh();
    });
    _schedulePoll();
    if (session.isLoggedIn) refresh();
  }

  final ApiClient api;
  final Session session;
  final Realtime realtime;

  /// Tên sự kiện realtime làm thay đổi số đếm.
  final Set<String> events;

  /// Lấy số đếm từ server.
  final Future<int> Function(ApiClient api) load;
  StreamSubscription? _sub;
  Timer? _timer;
  Timer? _debounce;
  bool _wasLoggedIn = false;
  bool _wasConnected = false;
  bool _foreground = true;
  bool _inFlight = false;
  bool _dirty = false;
  int _count = 0;

  int get count => _count;

  void _schedulePoll() {
    _timer?.cancel();
    if (!_foreground || !session.isLoggedIn) return;
    final interval = realtime.connected ? const Duration(seconds: 180) : const Duration(seconds: 60);
    _timer = Timer.periodic(interval, (_) {
      if (_foreground && session.isLoggedIn) refresh();
    });
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    final nextFg = state == AppLifecycleState.resumed;
    if (nextFg == _foreground) return;
    _foreground = nextFg;
    _schedulePoll();
    if (_foreground && session.isLoggedIn) refresh();
  }

  /// Đặt số ngay (vd vừa bấm "đọc hết") rồi đối chiếu lại với server.
  void set(int n) {
    if (n != _count) {
      _count = n;
      notifyListeners();
    }
    refresh();
  }

  void _onSession() {
    if (session.isLoggedIn != _wasLoggedIn) {
      _wasLoggedIn = session.isLoggedIn;
      _schedulePoll();
      refresh();
    }
  }

  void _onRealtime() {
    final c = realtime.connected;
    if (c != _wasConnected) {
      _wasConnected = c;
      _schedulePoll();
      if (c && _foreground && session.isLoggedIn) refresh();
    }
  }

  /// Gọi lại server (gộp nhiều lần gọi liên tiếp thành một).
  void refresh() {
    _debounce?.cancel();
    _debounce = Timer(const Duration(milliseconds: 400), _load);
  }

  Future<void> _load() async {
    if (!session.isLoggedIn) {
      if (_count != 0) {
        _count = 0;
        notifyListeners();
      }
      return;
    }
    if (_inFlight) {
      _dirty = true;
      return;
    }
    _inFlight = true;
    try {
      final n = await load(api);
      if (n != _count) {
        _count = n;
        notifyListeners();
      }
    } catch (_) {
      // mất mạng: giữ số cũ
    } finally {
      _inFlight = false;
      if (_dirty) {
        _dirty = false;
        refresh();
      }
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    session.removeListener(_onSession);
    realtime.removeListener(_onRealtime);
    _sub?.cancel();
    _timer?.cancel();
    _debounce?.cancel();
    super.dispose();
  }
}
