import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:home_widget/home_widget.dart';

import '../providers.dart';
import 'net_worth_snapshotter.dart';
import 'notify_intent.dart';
import 'notify_prefs.dart';
import 'reminder_coordinator.dart';
import 'widget_snapshot.dart';

/// Việc chạy nền khi app mở:
///  - Nhận sự kiện realtime → hiện thông báo, kích hoạt đồng bộ
///  - Lên lịch thông báo local (lịch trình, mốc ngày yêu, kỳ kinh)
///  - Cập nhật widget màn hình chính (iOS/Android)
void startBackgroundTasks(Services s) {
  s.realtime.events.listen((e) {
    switch (e.method) {
      case 'Notification':
        s.notifier.show(e.data['title'] as String? ?? 'Thông báo', e.data['body'] as String? ?? '', kind: NotifyKind.social);
      case 'MessageReceived':
        // Tin nhắn của người khác, không phải phòng đang mở → báo + âm thanh "Tin nhắn"
        final n = chatNoticeFor(e.data, me: s.session.userId, activeConversation: s.notifier.activeConversation, shown: _shownMessages);
        if (n != null) s.notifier.show('Tin nhắn mới', n.body, kind: NotifyKind.chat, id: n.id, payload: n.payload);
      case 'SyncHint':
        s.sync.schedule(const Duration(milliseconds: 300));
    }
  });

  // Nhắc: một bộ điều phối duy nhất (diff lịch chờ, không cancelAll mỗi lần lưu), chỉ theo dõi bảng liên quan.
  // Web không hẹn được thông báo hệ thống → bộ điều phối giữ một hẹn giờ tới mốc kế tiếp khi tab đang mở.
  final reminders = ReminderCoordinator(
    store: s.store,
    port: s.notifier,
    owner: () => s.session.userId,
    prefs: () => NotifyPrefs.of(s.store),
    onWebDue: (c) => s.notifier.show(c.title, c.body, kind: c.kind, inApp: true, payload: c.payload),
    fetchConfig: () => s.api.get<Map<String, dynamic>>('/reminders/config'),
  )..start();
  s.session.addListener(reminders.onSessionChanged);

  // Widget màn hình chính: gộp thay đổi 3 giây rồi ghi một lần; đăng xuất / đổi tài khoản → xoá ngay dữ liệu cũ.
  Timer? debounce;
  final widget = kIsWeb ? null : (homeWidgetPublisher = WidgetPublisher(port: HomeWidgetPort(), store: s.store, loggedIn: () => s.session.isLoggedIn));
  var widgetEpoch = s.store.epoch;
  var widgetUser = s.session.userId;
  void refresh() {
    if (widget == null) return;
    if (s.store.epoch != widgetEpoch) {
      // Kho vừa bị xoá (đăng xuất / xoá tài khoản / đổi người dùng) → xoá widget trước, rồi mới dựng lại
      widgetEpoch = s.store.epoch;
      debounce?.cancel();
      widget.clear();
    }
    debounce?.cancel();
    debounce = Timer(const Duration(seconds: 3), widget.publish);
  }

  s.store.addListener(refresh);
  s.session.addListener(() {
    if (s.session.userId == widgetUser) return;
    final had = widgetUser != null;
    widgetUser = s.session.userId;
    if (had) {
      debounce?.cancel();
      widget?.clear();
    }
    refresh();
  });
  s.notifier.requestPermission().then((_) => reminders.request(delay: Duration.zero));
  refresh();
  // Mốc tài sản ròng hôm nay (ghi ở nền, gộp thay đổi, tối đa 10 phút / lần)
  NetWorthSnapshotter(s).start();
}

final _shownMessages = <String>{};

/// Thông báo cho một tin nhắn realtime, hoặc null nếu không cần báo: tin của chính mình, phòng đang mở,
/// hoặc tin đã báo rồi (realtime gửi lại khi kết nối lại). Payload chỉ chứa mã — không chứa nội dung tin.
({String body, int? id, String? payload})? chatNoticeFor(Map data, {required String? me, required String? activeConversation, required Set<String> shown}) {
  final cid = data['conversationId'] as String?;
  final mid = data['id'] as String?;
  if (data['senderId'] == me || cid == activeConversation) return null;
  if (mid != null && !shown.add(mid)) return null;
  if (shown.length > 300) shown.remove(shown.first);
  return (
    body: data['type'] == 2 ? '📷 Hình ảnh' : (data['content'] as String? ?? ''),
    // Một thông báo / phòng (tin mới của cùng phòng thay tin cũ, không đè phòng khác)
    id: cid == null ? null : chatNotificationId(cid),
    payload: cid == null ? null : ChatIntent(cid, messageId: mid, recipientUserId: me).encode(),
  );
}

/// Mã thông báo cố định theo phòng (dải 200000–299999, không trùng nhắc lịch / thông báo khác).
int chatNotificationId(String conversationId) {
  var h = 0;
  for (final c in conversationId.codeUnits) {
    h = (h * 31 + c) & 0x7fffffff;
  }
  return 200000 + h % 100000;
}

/// Bộ ghi widget đang chạy (null trên web / trước khi khởi động) — để màn cài đặt yêu cầu cập nhật ngay.
WidgetPublisher? homeWidgetPublisher;

/// Cổng thật: App Group UserDefaults (iOS) / SharedPreferences (Android) qua home_widget; reload đúng kind đang dùng.
class HomeWidgetPort implements WidgetPort {
  @override
  Future<void> setGroup(String groupId) async {
    final ok = await HomeWidget.setAppGroupId(groupId);
    if (ok == false) throw StateError('app group');
  }

  @override
  Future<void> save(String key, Object? value) => HomeWidget.saveWidgetData<Object>(key, value);

  @override
  Future<void> reload() async {
    await HomeWidget.updateWidget(iOSName: 'LHTWidget', androidName: 'LHTWidgetProvider');
  }
}
