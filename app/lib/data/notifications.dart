import 'dart:async';

import 'package:audioplayers/audioplayers.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:timezone/data/latest.dart' as tzdata;
import 'package:timezone/timezone.dart' as tz;

import 'notify_prefs.dart';

/// Thông báo trên máy: nhắc lịch, cảnh báo định mức, mốc ngày yêu, kỳ kinh...
/// Mobile: thông báo hệ thống (iOS/Android). Web: thông báo trình duyệt + banner trong app.
/// Cổng tới bộ thông báo hệ điều hành (thay được trong test).
abstract interface class NotifierPort {
  Future<ScheduleResult> schedule(int id, DateTime when, String title, String body, {String kind, String? payload});
  Future<Set<int>?> pendingIds();
  Future<bool> cancel(int id);
  Future<void> cancelAll();
  Future<NotifyPermission> permission();
  Future<ScheduleResult> scheduleTest(int id, {Duration delay});
  String? get lastError;
}

class LocalNotifier implements NotifierPort {
  final _plugin = FlutterLocalNotificationsPlugin();
  final messengerKey = GlobalKey<ScaffoldMessengerState>();
  final navigatorKey = GlobalKey<NavigatorState>();
  bool _ready = false;
  OverlayEntry? _bannerEntry;
  Timer? _bannerTimer;

  /// Cấu hình âm thanh hiện tại (gán khi khởi tạo Services).
  NotifyPrefs Function() prefs = () => NotifyPrefs({});

  /// Bấm vào thông báo có payload (VD "event:<id>|<yyyy-MM-dd>") → mở đúng màn. Gán ở main.
  void Function(String payload)? onTap;

  /// Payload của thông báo đã mở app (khởi động nguội); đọc một lần.
  Future<String?> launchPayload() async {
    if (!_ready || kIsWeb) return null;
    try {
      final d = await _plugin.getNotificationAppLaunchDetails();
      return d?.didNotificationLaunchApp == true ? d?.notificationResponse?.payload : null;
    } catch (_) {
      return null;
    }
  }

  /// Phòng chat đang mở (không báo tin nhắn của phòng này).
  String? activeConversation;

  // Tạo khi phát âm lần đầu (không khởi tạo plugin âm thanh lúc mở app).
  late final _player = AudioPlayer();

  /// Chi tiết thông báo theo nhóm + âm thanh. Android: mỗi tổ hợp âm/rung là một kênh riêng (kênh không đổi được âm sau khi tạo).
  NotificationDetails _details(String kind, {bool quiet = false}) {
    final p = prefs();
    final sound = quiet ? NotifySound.silent : p.sound(kind);
    final vib = !quiet && p.vibrate(kind);
    final k = NotifyKind.all.firstWhere((x) => x.id == kind, orElse: () => NotifyKind.all.first);
    final file = NotifySound.of(sound).file;
    return NotificationDetails(
      android: AndroidNotificationDetails(
        'lht_${kind}_${sound}_${vib ? 1 : 0}',
        '${k.label} · ${NotifySound.of(sound).label}${vib ? '' : ' · không rung'}',
        channelDescription: k.description,
        importance: sound == NotifySound.silent ? Importance.low : Importance.high,
        priority: Priority.high,
        playSound: sound != NotifySound.silent,
        sound: file == null ? null : RawResourceAndroidNotificationSound(file.replaceAll('.wav', '')),
        enableVibration: vib,
      ),
      iOS: DarwinNotificationDetails(presentSound: sound != NotifySound.silent, sound: file),
    );
  }

  /// Phát thử / phát trong app một âm thanh.
  Future<void> playSound(String soundId, {double? volume}) async {
    final f = NotifySound.of(soundId == NotifySound.system ? 'ting' : soundId).file;
    if (f == null) return;
    try {
      await _player.stop();
      await _player.play(AssetSource('sounds/$f'), volume: volume ?? prefs().volume);
    } catch (e) {
      debugPrint('sound: $e');
    }
  }

  Future<void> init() async {
    try {
      tzdata.initializeTimeZones();
      tz.setLocalLocation(tz.getLocation('Asia/Ho_Chi_Minh'));
      await _plugin.initialize(
        settings: const InitializationSettings(
          android: AndroidInitializationSettings('@mipmap/ic_launcher'),
          iOS: DarwinInitializationSettings(),
          web: WebInitializationSettings(),
        ),
        onDidReceiveNotificationResponse: (r) {
          final p = r.payload;
          if (p != null && p.isNotEmpty) onTap?.call(p);
        },
      );
      _ready = true;
      await ensureChatChannel();
    } catch (e) {
      debugPrint('Notifications: $e');
    }
  }

  /// Tạo kênh thông báo ưu tiên cao cho tin nhắn chat (khớp default_notification_channel_id & FCM AndroidConfig).
  Future<void> ensureChatChannel() async {
    if (kIsWeb) return;
    try {
      const ch = AndroidNotificationChannel(
        'lht_chat_high',
        'Tin nhắn chat',
        description: 'Thông báo tin nhắn cá nhân và nhóm',
        importance: Importance.high,
        playSound: true,
        enableVibration: true,
      );
      await _plugin.resolvePlatformSpecificImplementation<AndroidFlutterLocalNotificationsPlugin>()?.createNotificationChannel(ch);
    } catch (_) {}
  }

  Future<void> requestPermission() async {
    try {
      await _plugin.resolvePlatformSpecificImplementation<IOSFlutterLocalNotificationsPlugin>()?.requestPermissions(alert: true, badge: true, sound: true);
      await _plugin.resolvePlatformSpecificImplementation<AndroidFlutterLocalNotificationsPlugin>()?.requestNotificationsPermission();
    } catch (_) {}
  }

  /// Hiện thông báo ngay + banner phía trên màn hình (kèm âm thanh theo cấu hình của nhóm [kind]).
  /// [payload]: ý định mở màn khi bấm (thông báo hệ thống và banner trong app dùng chung một bộ điều phối).
  Future<void> show(String title, String body, {bool inApp = true, int? id, String kind = NotifyKind.social, String? payload}) async {
    final p = prefs();
    if (!p.enabled || !p.kindEnabled(kind)) return;
    final quiet = p.isQuiet(DateTime.now());
    if (inApp) {
      _showTopBanner(title, body, payload: payload);
      if (p.inAppSound && !quiet) playSound(p.sound(kind));
      // Khi đang mở app, chỉ hiện banner trên cùng (không bắn thêm local OS notification gây trùng).
      return;
    }
    if (!_ready || kIsWeb) return;
    try {
      await _plugin.show(
        id: id ?? DateTime.now().millisecondsSinceEpoch ~/ 1000 % 100000,
        title: title,
        body: body,
        notificationDetails: _details(kind, quiet: quiet),
        payload: payload,
      );
    } catch (_) {}
  }

  void _dismissBanner() {
    _bannerTimer?.cancel();
    _bannerTimer = null;
    _bannerEntry?.remove();
    _bannerEntry = null;
  }

  void _showTopBanner(String title, String body, {String? payload}) {
    final overlay = navigatorKey.currentState?.overlay;
    if (overlay == null) {
      // Fallback chỉ khi chạy widget test cô lập không có Navigator/Overlay.
      messengerKey.currentState?.showSnackBar(
        SnackBar(
          behavior: SnackBarBehavior.floating,
          content: Text('$title: $body', maxLines: 2, overflow: TextOverflow.ellipsis),
          action: payload == null || onTap == null ? null : SnackBarAction(label: 'Xem', onPressed: () => onTap?.call(payload)),
        ),
      );
      return;
    }
    _dismissBanner();
    late final OverlayEntry entry;
    entry = OverlayEntry(
      builder: (ctx) => _TopNoticeBanner(
        title: title,
        body: body,
        onDismiss: _dismissBanner,
        onTap: payload == null || onTap == null
            ? null
            : () {
                _dismissBanner();
                onTap?.call(payload);
              },
      ),
    );
    _bannerEntry = entry;
    overlay.insert(entry);
    _bannerTimer = Timer(const Duration(seconds: 4), _dismissBanner);
  }

  /// Hẹn giờ thông báo (chỉ mobile; iOS giới hạn 64 thông báo chờ). Trả kết quả có kiểu — không nuốt lỗi.
  /// Android dùng inexactAllowWhileIdle (không xin quyền exact alarm): có thể trễ vài phút khi máy ở Doze.
  @override
  Future<ScheduleResult> schedule(int id, DateTime when, String title, String body, {String kind = NotifyKind.reminder, String? payload}) async {
    final p = prefs();
    if (kIsWeb) return ScheduleResult.unsupported;
    if (!_ready) return ScheduleResult.failed;
    if (!p.enabled || !p.kindEnabled(kind)) return ScheduleResult.disabled;
    if (!when.isAfter(DateTime.now())) return ScheduleResult.past;
    try {
      await _plugin.zonedSchedule(
        id: id,
        scheduledDate: tz.TZDateTime.from(when, tz.local),
        notificationDetails: _details(kind, quiet: p.isQuiet(when)),
        androidScheduleMode: AndroidScheduleMode.inexactAllowWhileIdle,
        title: title,
        body: body,
        payload: payload,
      );
      return ScheduleResult.accepted;
    } catch (e) {
      lastError = _clean(e);
      return ScheduleResult.failed;
    }
  }

  /// Lỗi gần nhất của plugin (đã làm sạch: chỉ loại lỗi, không nội dung thông báo).
  @override
  String? lastError;
  static String _clean(Object e) {
    final s = e is PlatformException ? 'PlatformException(${e.code})' : e.runtimeType.toString();
    return s.length > 80 ? s.substring(0, 80) : s;
  }

  /// Id các thông báo hệ điều hành đang chờ (null = không đọc được / web).
  @override
  Future<Set<int>?> pendingIds() async {
    if (!_ready || kIsWeb) return null;
    try {
      return (await _plugin.pendingNotificationRequests()).map((r) => r.id).toSet();
    } catch (e) {
      lastError = _clean(e);
      return null;
    }
  }

  @override
  Future<bool> cancel(int id) async {
    if (!_ready || kIsWeb) return false;
    try {
      await _plugin.cancel(id: id);
      return true;
    } catch (e) {
      lastError = _clean(e);
      return false;
    }
  }

  /// Quyền thông báo hệ thống hiện tại. Không đọc được → unknown (không đoán).
  @override
  Future<NotifyPermission> permission() async {
    if (kIsWeb || !_ready) return NotifyPermission.unknown;
    try {
      final android = _plugin.resolvePlatformSpecificImplementation<AndroidFlutterLocalNotificationsPlugin>();
      if (android != null) {
        final ok = await android.areNotificationsEnabled();
        return ok == null ? NotifyPermission.unknown : (ok ? NotifyPermission.granted : NotifyPermission.denied);
      }
      final ios = _plugin.resolvePlatformSpecificImplementation<IOSFlutterLocalNotificationsPlugin>();
      if (ios != null) {
        final o = await ios.checkPermissions();
        return o == null ? NotifyPermission.unknown : (o.isEnabled ? NotifyPermission.granted : NotifyPermission.denied);
      }
    } catch (e) {
      lastError = _clean(e);
    }
    return NotifyPermission.unknown;
  }

  /// Thông báo thử sau [delay]: id riêng ngoài dải quản lý, hủy bản thử cũ trước (không tích tụ), không đụng lịch thật.
  @override
  Future<ScheduleResult> scheduleTest(int id, {Duration delay = const Duration(seconds: 10)}) async {
    if (kIsWeb) return ScheduleResult.unsupported;
    await cancel(id);
    final p = prefs();
    if (!_ready) return ScheduleResult.failed;
    if (!p.enabled || !p.kindEnabled(NotifyKind.reminder)) return ScheduleResult.disabled;
    try {
      await _plugin.zonedSchedule(
        id: id,
        scheduledDate: tz.TZDateTime.now(tz.local).add(delay),
        notificationDetails: _details(NotifyKind.reminder),
        androidScheduleMode: AndroidScheduleMode.inexactAllowWhileIdle,
        title: '🔔 Thông báo thử',
        body: 'LinTin gửi được thông báo trên máy này.',
      );
      return ScheduleResult.accepted;
    } catch (e) {
      lastError = _clean(e);
      return ScheduleResult.failed;
    }
  }

  @override
  Future<void> cancelAll() async {
    if (!_ready || kIsWeb) return;
    try {
      await _plugin.cancelAllPendingNotifications();
    } catch (_) {}
  }
}

/// Kết quả gửi một lịch hẹn cho hệ điều hành. accepted = plugin nhận; pendingVerified chỉ có sau khi đọc lại danh sách chờ.
enum ScheduleResult { accepted, pendingVerified, permissionDenied, disabled, past, unsupported, capacityDeferred, failed }

enum NotifyPermission { granted, denied, unknown }

/// Banner thông báo phía trên màn hình (dưới SafeArea), không dùng Snackbar phía dưới.
class _TopNoticeBanner extends StatelessWidget {
  const _TopNoticeBanner({required this.title, required this.body, required this.onDismiss, this.onTap});
  final String title;
  final String body;
  final VoidCallback onDismiss;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Positioned(
      top: 0,
      left: 0,
      right: 0,
      child: SafeArea(
        bottom: false,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(12, 8, 12, 0),
          child: Dismissible(
            key: ValueKey('top_banner_${title}_$body'),
            direction: DismissDirection.up,
            onDismissed: (_) => onDismiss(),
            child: Material(
              elevation: 6,
              shadowColor: Colors.black26,
              color: scheme.surfaceContainerHigh,
              borderRadius: BorderRadius.circular(14),
              child: InkWell(
                borderRadius: BorderRadius.circular(14),
                onTap: onTap ?? onDismiss,
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
                  child: Row(
                    children: [
                      CircleAvatar(
                        radius: 18,
                        backgroundColor: scheme.primary.withValues(alpha: 0.14),
                        child: Icon(Icons.notifications_active_rounded, size: 18, color: scheme.primary),
                      ),
                      const SizedBox(width: 12),
                      Expanded(
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              title,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(fontWeight: FontWeight.w800, fontSize: 13.5, color: scheme.onSurface),
                            ),
                            if (body.isNotEmpty)
                              Text(
                                body,
                                maxLines: 2,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(fontSize: 12.5, color: scheme.onSurfaceVariant),
                              ),
                          ],
                        ),
                      ),
                      IconButton(
                        visualDensity: VisualDensity.compact,
                        icon: Icon(Icons.close_rounded, size: 18, color: scheme.onSurfaceVariant),
                        onPressed: onDismiss,
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
