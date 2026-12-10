import 'dart:async';

import 'package:firebase_core/firebase_core.dart';
import 'package:firebase_messaging/firebase_messaging.dart';
import 'package:flutter/foundation.dart';

import '../providers.dart';
import 'background.dart';
import 'notify_intent.dart';
import 'notify_prefs.dart';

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
class PushService {
  PushService(this._services);

  final Services _services;
  bool _ready = false;
  bool _syncInFlight = false;
  String? _currentToken;
  String? _syncedUserId;
  String? _syncedToken;
  StreamSubscription<String>? _tokenSub;
  StreamSubscription<RemoteMessage>? _fgSub;
  StreamSubscription<RemoteMessage>? _openSub;

  Future<void> init() async {
    if (kIsWeb) return;
    try {
      if (Firebase.apps.isEmpty) await Firebase.initializeApp();
    } catch (e) {
      debugPrint('[PUSH] Chưa cấu hình Firebase trên client (thiếu google-services.json / GoogleService-Info.plist): $e');
      return;
    }

    try {
      FirebaseMessaging.onBackgroundMessage(firebaseMessagingBackgroundHandler);
      final fm = FirebaseMessaging.instance;
      await fm.requestPermission(alert: true, badge: true, sound: true);
      // Foreground dùng Top Banner trong app → tắt alert hệ thống trên iOS để không hiện 2 thông báo.
      await fm.setForegroundNotificationPresentationOptions(alert: false, badge: true, sound: false);

      _ready = true;
      _services.session.onBeforeLogout = unregister;
      _services.session.addListener(_syncTokenIfNeeded);

      _tokenSub = fm.onTokenRefresh.listen((token) {
        _currentToken = token;
        _syncedToken = null;
        unawaited(_syncTokenIfNeeded());
      });

      _fgSub = FirebaseMessaging.onMessage.listen(_onForegroundMessage);
      _openSub = FirebaseMessaging.onMessageOpenedApp.listen(_onMessageOpened);

      _currentToken = await fm.getToken();
      await _syncTokenIfNeeded();

      final initial = await fm.getInitialMessage();
      if (initial != null) _onMessageOpened(initial);
    } catch (e) {
      debugPrint('[PUSH] Khởi tạo FirebaseMessaging thất bại: $e');
    }
  }

  int get _platformCode => switch (defaultTargetPlatform) {
    TargetPlatform.iOS => 1,
    TargetPlatform.android => 2,
    _ => 2,
  };

  Future<void> _syncTokenIfNeeded() async {
    if (!_ready || _syncInFlight) return;
    final session = _services.session;
    final uid = session.userId;
    if (!session.isLoggedIn || uid == null) return;
    _syncInFlight = true;
    try {
      final token = _currentToken ??= await FirebaseMessaging.instance.getToken();
      if (token == null || token.isEmpty) return;
      if (!session.isLoggedIn || session.userId != uid) return;
      if (_syncedUserId == uid && _syncedToken == token) return;
      await _services.api.post('/devices/push-token', {
        'fcmToken': token,
        'platform': _platformCode,
      });
      if (session.isLoggedIn && session.userId == uid) {
        _syncedUserId = uid;
        _syncedToken = token;
      }
    } catch (e) {
      debugPrint('[PUSH] Đăng ký token thiết bị thất bại: $e');
    } finally {
      _syncInFlight = false;
    }
  }

  /// Thu hồi liên kết token của CHỈ thiết bị hiện tại trước khi đăng xuất / xoá tài khoản.
  Future<void> unregister() async {
    if (!_ready || !_services.session.isLoggedIn) return;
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
    _tokenSub?.cancel();
    _fgSub?.cancel();
    _openSub?.cancel();
    _services.session.removeListener(_syncTokenIfNeeded);
  }
}

