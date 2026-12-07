import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';
import 'package:home_widget/home_widget.dart';

import '../app.dart';
import '../providers.dart';
import 'models.dart';
import 'notify_intent.dart';

/// Đích mở app từ widget màn hình chính (iOS + Android). Chỉ các đích trong danh sách trắng; mọi URI khác bị bỏ qua.
///  - `lhtmoney://tx/add?type=1|2` → màn thêm chi / thu (KHÔNG tự tạo giao dịch, người dùng xác nhận)
///  - `lhtmoney://home`, `lhtmoney://stats`, `lhtmoney://schedule`, `lhtmoney://important`
/// iOS: widget gắn thêm tham số `homeWidget` để plugin nhận ra (tham số này bị bỏ qua khi định tuyến).
({String location, Object? extra, bool replace})? widgetRouteFor(Uri? uri) {
  if (uri == null || uri.scheme != 'lhtmoney') return null;
  final target = '${uri.host}${uri.path}'.replaceAll(RegExp(r'/+$'), '');
  switch (target) {
    case 'tx/add':
      final type = int.tryParse(uri.queryParameters['type'] ?? '') ?? TxType.expense;
      return (location: '/tx/edit', extra: {'type': type == TxType.income ? TxType.income : TxType.expense}, replace: false);
    case '' || 'home':
      return (location: '/', extra: null, replace: true);
    case 'stats':
      return (location: '/stats', extra: null, replace: false);
    case 'schedule':
      return (location: '/schedule', extra: null, replace: false);
    case 'important':
      return (location: '/schedule/important', extra: null, replace: false);
  }
  return null;
}

/// Chống mở trùng: cùng URI trong 1,5 giây (khởi động nguội + sự kiện bấm cùng lúc, hoặc bấm liên tục) chỉ mở một lần.
class WidgetLaunchDedup {
  WidgetLaunchDedup({DateTime Function()? now}) : _now = now ?? DateTime.now;
  final DateTime Function() _now;
  String? _last;
  DateTime? _at;

  bool accept(Uri uri) {
    final key = uri.toString();
    final t = _now();
    if (key == _last && _at != null && t.difference(_at!) < const Duration(milliseconds: 1500)) return false;
    _last = key;
    _at = t;
    return true;
  }
}

final _dedup = WidgetLaunchDedup();

/// Lắng nghe bấm widget (khởi động nguội lẫn khi app đang mở) trên iOS và Android.
void listenHomeWidgetLaunch() {
  if (kIsWeb || (defaultTargetPlatform != TargetPlatform.android && defaultTargetPlatform != TargetPlatform.iOS)) return;
  HomeWidget.initiallyLaunchedFromHomeWidget().then(_open).catchError((_) {});
  HomeWidget.widgetClicked.listen(_open, onError: (_) {});
}

/// Bộ điều phối thông báo của app (chat / hũ / lịch trình) — gắn với router và phiên đăng nhập thật.
final notifyDispatcher = NotifyDispatcher(
  isLoggedIn: () => services.session.isLoggedIn,
  userId: () => services.session.userId,
  activeConversation: () => services.notifier.activeConversation,
  navigate: (loc, extra) => router.push(loc, extra: extra),
  ready: _routerReady,
);

/// Chờ tới khi router đã dựng (theo khung hình, có giới hạn) — thay cho chờ cố định.
Future<void> _routerReady() async {
  for (var i = 0; i < 300 && router.routerDelegate.navigatorKey.currentContext == null; i++) {
    await WidgetsBinding.instance.endOfFrame;
  }
}

/// Theo dõi phiên: đăng nhập đúng tài khoản → mở phòng chat đang chờ; đăng xuất → huỷ ý định cũ.
void listenNotifySession() {
  var lastUser = services.session.userId;
  services.session.addListener(() {
    final u = services.session.userId;
    if (u != lastUser && lastUser != null) notifyDispatcher.clear(); // đổi / thoát tài khoản: không mang ý định sang
    lastUser = u;
    notifyDispatcher.onSessionChanged();
  });
}

/// Mở màn từ payload thông báo (chat có phiên bản, hũ `jar:<id>`, lịch trình `event:<id>|<yyyy-MM-dd>`).
void openNotificationPayload(String payload) => notifyDispatcher.handle(payload);

Future<void> _open(Uri? uri) async {
  final r = widgetRouteFor(uri);
  if (r == null || !_dedup.accept(uri!)) return;
  await _routerReady(); // chờ router dựng xong (khởi động nguội)
  final current = router.routerDelegate.currentConfiguration.uri.path;
  if (r.replace) {
    router.go(r.location);
  } else if (current != r.location || r.extra != null) {
    router.push(r.location, extra: r.extra);
  }
}
