import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';
import 'package:home_widget/home_widget.dart';

import '../app.dart';
import '../providers.dart';
import 'models.dart';
import 'notify_intent.dart';

/// Nút trên widget màn hình chính mở app bằng URI `lhtmoney://tx/add?type=1|2`
/// → mở thẳng màn thêm giao dịch (ngày mặc định là hôm nay).
void listenHomeWidgetLaunch() {
  if (kIsWeb || defaultTargetPlatform != TargetPlatform.android) return;
  HomeWidget.initiallyLaunchedFromHomeWidget()
      .then((uri) {
        if (uri != null) WidgetsBinding.instance.addPostFrameCallback((_) => _open(uri));
      })
      .catchError((_) {});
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

void _open(Uri? uri) {
  if (uri == null || uri.host != 'tx' || uri.path != '/add') return;
  final type = int.tryParse(uri.queryParameters['type'] ?? '') ?? TxType.expense;
  router.push('/tx/edit', extra: {'type': type == TxType.income ? TxType.income : TxType.expense});
}
