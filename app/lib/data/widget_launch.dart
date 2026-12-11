import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';
import 'package:home_widget/home_widget.dart';

import '../app.dart';
import '../providers.dart';
import 'models.dart';
import 'notify_intent.dart';

/// Nút trên widget màn hình chính mở app bằng URI `lhtmoney://tx/add?type=1|2` → mở thẳng màn thêm giao dịch (ngày mặc định là hôm nay).
///
/// Chỉ MỘT luồng xử lý: plugin HomeWidget (lần mở đầu `initiallyLaunchedFromHomeWidget` + lần bấm khi app chạy nền `widgetClicked`).
/// Deep link mặc định của Flutter đã tắt trên Android (`flutter_deeplinking_enabled=false` trong AndroidManifest) — trước đây engine
/// cũng đẩy nguyên URI vào GoRouter, sinh "GoException: no routes for location: lhtmoney://tx/add?type=1" và mở form hai lần.
void listenHomeWidgetLaunch() {
  if (kIsWeb || defaultTargetPlatform != TargetPlatform.android) return;
  HomeWidget.initiallyLaunchedFromHomeWidget().then(widgetLaunch.handle).catchError((_) => false);
  HomeWidget.widgetClicked.listen(widgetLaunch.handle, onError: (_) {});
}

/// Mở form thêm giao dịch từ URI widget — dùng chung cho lần mở đầu và các lần bấm sau.
final widgetLaunch = WidgetLaunchHandler(
  ready: _routerReady,
  topIsNewTxForm: (type) {
    try {
      final st = router.state;
      final extra = st.extra;
      return st.uri.path == '/tx/edit' && extra is Map && extra['id'] == null && extra['type'] == type;
    } catch (_) {
      return false;
    }
  },
  push: (type) => router.push('/tx/edit', extra: {'type': type}),
);

/// Xử lý URI widget: hợp lệ → đợi router sẵn sàng rồi mở form thêm giao dịch đúng loại; KHÔNG tạo giao dịch nào.
/// - Cùng một lần bấm tới từ cả `initiallyLaunched…` lẫn `widgetClicked` (hoặc gửi trùng) trong [dedupeWindow] → chỉ mở một lần.
/// - Form thêm cùng loại đang ở trên cùng → không chồng thêm form thứ hai.
/// - URI sai (scheme / host / đường dẫn khác) → bỏ qua, app mở bình thường. Thiếu / sai `type` → mặc định khoản chi
///   (`type` chỉ nhận [TxType.expense] / [TxType.income]).
class WidgetLaunchHandler {
  WidgetLaunchHandler({
    required this.ready,
    required this.topIsNewTxForm,
    required this.push,
    DateTime Function()? now,
    this.dedupeWindow = const Duration(milliseconds: 1500),
  }) : _now = now ?? DateTime.now;

  final Future<void> Function() ready;
  final bool Function(int type) topIsNewTxForm;
  final void Function(int type) push;
  final DateTime Function() _now;
  final Duration dedupeWindow;

  String? _lastUri;
  DateTime? _lastAt;

  /// Loại giao dịch cần mở từ URI widget; null = không phải lệnh "thêm giao dịch" của widget.
  static int? parseAddType(Uri? uri) {
    if (uri == null || uri.scheme != 'lhtmoney' || uri.host != 'tx' || uri.path != '/add') return null;
    final t = int.tryParse(uri.queryParameters['type'] ?? '');
    return t == TxType.income ? TxType.income : TxType.expense;
  }

  /// Trả về true nếu đã mở form.
  Future<bool> handle(Uri? uri) async {
    final type = parseAddType(uri);
    if (type == null) return false;
    final key = uri.toString();
    final at = _now();
    if (_lastUri == key && _lastAt != null && at.difference(_lastAt!) < dedupeWindow) return false;
    _lastUri = key;
    _lastAt = at;
    await ready();
    if (topIsNewTxForm(type)) return false;
    push(type);
    return true;
  }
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
