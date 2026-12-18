import 'dart:async';

import 'package:firebase_core/firebase_core.dart';
import 'package:firebase_messaging/firebase_messaging.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';

import '../providers.dart';
import 'api.dart';
import 'background.dart';
import 'notify_intent.dart';
import 'notify_prefs.dart';

/// Độ trễ thử lại hữu hạn khi chờ APNs token trên iOS trước khi gọi `getToken()`.
const _apnsBackoff = [
  Duration(milliseconds: 400),
  Duration(milliseconds: 800),
  Duration(milliseconds: 1500),
  Duration(milliseconds: 2500),
];

/// Lấy FCM token an toàn: trên iOS chờ `getApnsToken()` có giá trị với số lần thử hữu hạn; Android lấy thẳng.
@visibleForTesting
Future<String?> resolveFcmTokenWithApnsRetry({
  required TargetPlatform platform,
  required Future<String?> Function() getApnsToken,
  required Future<String?> Function() getFcmToken,
  List<Duration> delays = _apnsBackoff,
}) async {
  if (platform == TargetPlatform.iOS) {
    var apns = await getApnsToken();
    for (var i = 0; (apns == null || apns.isEmpty) && i < delays.length; i++) {
      await Future<void>.delayed(delays[i]);
      apns = await getApnsToken();
    }
    if (apns == null || apns.isEmpty) return null;
  }
  return getFcmToken();
}

/// Handler chạy khi app đang nền / đã đóng: OS tự hiển thị notification payload từ FCM/APNs,
/// không tạo thêm local notification thứ hai để tránh trùng.
@pragma('vm:entry-point')
Future<void> firebaseMessagingBackgroundHandler(RemoteMessage message) async {
  try {
    if (Firebase.apps.isEmpty) await Firebase.initializeApp();
  } catch (_) {}
}

/// Quản lý Remote Push (FCM/APNs): đăng ký token thiết bị, thu hồi khi đăng xuất/đổi tài khoản,
/// nhận tin foreground (banner trên cùng + chống trùng SignalR) và điều hướng khi bấm push.
class PushService with WidgetsBindingObserver {
  PushService(this._services);

  final Services _services;
  static final status = ValueNotifier<String>('Chưa khởi động');
  static PushService? _active;
  static Future<void> retryRegistration() async {
    final service = _active;
    if (service == null || service._disposed || service._syncInFlight || service._starting) return;
    if (service._loggingOut) return;
    service._cancelRetry();
    service._syncedToken = null;
    service._currentToken = null;
    if (service._ready) {
      await service._syncTokenIfNeeded();
    } else {
      await service.init();
    }
  }

  bool _starting = false;
  bool _ready = false;
  Timer? _retry;
  int _attempt = 0;
  bool _loggingOut = false;

  void _cancelRetry() {
    _retry?.cancel();
    _retry = null;
    _attempt = 0;
  }

  void _retryLater() {
    const delays = [5, 15, 45, 120];
    if (_disposed || _loggingOut || _retry != null || _attempt >= delays.length) return;
    final seconds = delays[_attempt++];
    _retry = Timer(Duration(seconds: seconds), () {
      _retry = null;
      if (_disposed || _loggingOut) return;
      unawaited(_ready ? _syncTokenIfNeeded() : init());
    });
  }
  bool _syncInFlight = false;
  bool _disposed = false;
  String? _currentToken;
  String? _syncedUserId;
  String? _syncedToken;
  StreamSubscription<String>? _tokenSub;
  StreamSubscription<RemoteMessage>? _fgSub;
  StreamSubscription<RemoteMessage>? _openSub;

  Future<void> init() async {
    if (kIsWeb || _ready || _starting || _disposed) return;
    _starting = true;
    if (_active != this) {
      _active = this;
      WidgetsBinding.instance.addObserver(this);
    }
    var stage = 'Khởi tạo Firebase';
    status.value = stage;
    try {
      if (Firebase.apps.isEmpty) await Firebase.initializeApp().timeout(const Duration(seconds: 20));
      if (_disposed) return;
      stage = 'Khởi tạo Firebase Messaging';
      FirebaseMessaging.onBackgroundMessage(firebaseMessagingBackgroundHandler);
      final fm = FirebaseMessaging.instance;
      stage = 'Kiểm tra quyền thông báo';
      status.value = stage;
      await fm.requestPermission(alert: true, badge: true, sound: true).timeout(const Duration(minutes: 2));
      if (_disposed) return;
      // Lỗi cấu hình banner không được chặn đăng ký thiết bị.
      try {
        await fm.setForegroundNotificationPresentationOptions(alert: false, badge: true, sound: false)
            .timeout(const Duration(seconds: 5));
      } catch (_) {
        debugPrint('[PUSH] Không cấu hình được banner.');
      }
      if (_disposed) return;
      stage = 'Gắn trình nhận thông báo';
      _services.session.onBeforeLogout = unregister;

      _tokenSub ??= fm.onTokenRefresh.listen((token) {
        if (_disposed || _loggingOut) return;
        _currentToken = token;
        _syncedToken = null;
        unawaited(_syncTokenIfNeeded());
      });

      _fgSub ??= FirebaseMessaging.onMessage.listen(_onForegroundMessage);
      _openSub ??= FirebaseMessaging.onMessageOpenedApp.listen(_onMessageOpened);

      _services.session.addListener(_onSessionChanged);
      _ready = true;
      _cancelRetry();
      // Không chặn UI lúc khởi động khi chờ APNs token trên iOS.
      unawaited(_syncTokenIfNeeded());

      try {
        final initial = await fm.getInitialMessage().timeout(const Duration(seconds: 10));
        if (!_disposed && initial != null) _onMessageOpened(initial);
      } catch (_) {
        debugPrint('[PUSH] Không đọc được thông báo mở ứng dụng.');
      }
    } catch (e) {
      if (_disposed) return;
      status.value = '$stage thất bại${_errorCode(e)}';
      _retryLater();
    } finally {
      _starting = false;
    }
  }

  String _errorCode(Object e) {
    if (e is FirebaseException) return ' (${e.code})';
    if (e is ApiException && e.status != null) return ' (HTTP ${e.status})';
    if (e is TimeoutException) return ' (hết thời gian chờ)';
    return '';
  }

  void _onSessionChanged() {
    if (!_services.session.isLoggedIn) {
      _cancelRetry();
      _loggingOut = false;
      status.value = 'Chờ đăng nhập';
      _syncedUserId = null;
      _syncedToken = null;
      return;
    }
    unawaited(_syncTokenIfNeeded());
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed && _syncedToken == null && !_loggingOut) {
      unawaited(_ready ? _syncTokenIfNeeded() : init());
    }
  }

  int get _platformCode => switch (defaultTargetPlatform) {
    TargetPlatform.iOS => 1,
    TargetPlatform.android => 2,
    _ => 2,
  };

  Future<void> _syncTokenIfNeeded() async {
    if (!_ready || _syncInFlight || _disposed || _loggingOut) return;
    final session = _services.session;
    final uid = session.userId;
    if (!session.isLoggedIn || uid == null) {
      status.value = 'Chờ đăng nhập';
      return;
    }
    if (_syncedToken != null && _syncedUserId == uid && _syncedToken == _currentToken) return;
    var stage = 'Lấy token FCM';
    _syncInFlight = true;
    try {
      final fm = FirebaseMessaging.instance;
      if (defaultTargetPlatform == TargetPlatform.iOS) stage = 'Chờ token APNs';
      status.value = stage;
      final token = _currentToken ?? await resolveFcmTokenWithApnsRetry(
        platform: defaultTargetPlatform,
        getApnsToken: fm.getAPNSToken,
        getFcmToken: () {
          stage = 'Lấy token FCM';
          status.value = stage;
          return fm.getToken();
        },
      ).timeout(const Duration(seconds: 25));
      if (_disposed || _loggingOut || !session.isLoggedIn || session.userId != uid) return;
      if (token == null || token.isEmpty) {
        status.value = stage == 'Chờ token APNs' ? 'Chưa nhận được token APNs' : 'Chưa nhận được token FCM';
        return;
      }
      _currentToken ??= token;
      if (_currentToken != token) return;
      if (_syncedUserId == uid && _syncedToken == token) return;
      stage = 'Đăng ký thiết bị với máy chủ';
      status.value = stage;
      await _services.api.post('/devices/push-token', {
        'fcmToken': token,
        'platform': _platformCode,
      });
      if (!_disposed && !_loggingOut && session.isLoggedIn && session.userId == uid && _currentToken == token) {
        _cancelRetry();
        status.value = 'Máy chủ đã xác nhận đăng ký thiết bị';
        _syncedUserId = uid;
        _syncedToken = token;
      }
    } catch (e) {
      if (!_disposed && !_loggingOut && session.userId == uid) status.value = '$stage thất bại${_errorCode(e)}';
    } finally {
      _syncInFlight = false;
      if (session.isLoggedIn && (_syncedToken == null || _syncedUserId != session.userId)) _retryLater();
    }
  }

  /// Thu hồi liên kết token của CHỈ thiết bị hiện tại trước khi đăng xuất / xoá tài khoản.
  Future<void> unregister() async {
    if (!_ready || !_services.session.isLoggedIn) return;
    _cancelRetry();
    _loggingOut = true;
    final token = _currentToken;
    _syncedUserId = null;
    _syncedToken = null;
    if (token == null || token.isEmpty) return;
    try {
      await _services.api.delete('/devices/push-token?fcmToken=${Uri.encodeQueryComponent(token)}');
      await FirebaseMessaging.instance.deleteToken();
      _currentToken = null;
    } catch (_) {}
  }

  void _onForegroundMessage(RemoteMessage message) {
    final data = message.data;
    if (data['type'] != 'chat') return;
    final cid = data['conversationId'] as String?;
    final mid = data['messageId'] as String?;
    final senderId = data['senderId'] as String?;
    final me = _services.session.userId;
    if (senderId != null && senderId == me) return;
    if (cid != null && cid == _services.notifier.activeConversation) return;
    if (!tryClaimMessageNotice(mid)) return;

    final title = message.notification?.title ?? 'Tin nhắn mới';
    final body = message.notification?.body ?? '';
    final payload = cid == null ? null : ChatIntent(cid, messageId: mid, recipientUserId: me).encode();
    _services.notifier.show(title, body, kind: NotifyKind.chat, payload: payload, inApp: true);
  }

  void _onMessageOpened(RemoteMessage message) {
    final data = message.data;
    if (data['type'] != 'chat') return;
    final cid = data['conversationId'] as String?;
    final mid = data['messageId'] as String?;
    if (cid == null || cid.isEmpty) return;
    final payload = ChatIntent(cid, messageId: mid, recipientUserId: _services.session.userId).encode();
    _services.notifier.onTap?.call(payload);
  }

  void dispose() {
    _disposed = true;
    _cancelRetry();
    if (_active == this) _active = null;
    WidgetsBinding.instance.removeObserver(this);
    _tokenSub?.cancel();
    _fgSub?.cancel();
    _openSub?.cancel();
    _services.session.removeListener(_onSessionChanged);
  }
}

