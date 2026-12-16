import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';
import 'package:home_widget/home_widget.dart';

import '../app.dart';
import '../providers.dart';
import 'local_store.dart';
import 'models.dart';
import 'notify_intent.dart';

/// Nút trên widget màn hình chính mở app bằng URI `lhtmoney://tx/add?type=1|2` → mở thẳng màn thêm giao dịch (ngày mặc định là hôm nay).
///
/// Chỉ MỘT luồng xử lý: plugin HomeWidget (lần mở đầu `initiallyLaunchedFromHomeWidget` + lần bấm khi app chạy nền `widgetClicked`).
/// Deep link mặc định của Flutter đã tắt trên Android (`flutter_deeplinking_enabled=false` trong AndroidManifest) — trước đây engine
/// cũng đẩy nguyên URI vào GoRouter, sinh "GoException: no routes for location: lhtmoney://tx/add?type=1" và mở form hai lần.
void listenHomeWidgetLaunch() {
  if (kIsWeb) return;
  HomeWidget.initiallyLaunchedFromHomeWidget().then(widgetLaunch.handle).catchError((_) => false);
  HomeWidget.widgetClicked.listen(widgetLaunch.handle, onError: (_) {});
}

/// Mở màn hình tương ứng từ URI widget — danh sách đích hợp lệ (không chuyển URI thô cho GoRouter).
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
  navigateRoute: (route, extra) {
    if (route == '/jars/detail') {
      final id = extra?['id'] as String?;
      if (id == null || services.store.get(E.savingsJars, id) == null) {
        router.push('/jars');
        return;
      }
    }
    if (route == '/') {
      router.go('/');
      return;
    }
    router.push(route, extra: extra);
  },
);

/// Xử lý URI widget: hợp lệ → đợi router sẵn sàng rồi mở màn tương ứng; KHÔNG tự tạo giao dịch hay nạp tiền.
/// - Cùng một lần bấm tới từ cả `initiallyLaunched…` lẫn `widgetClicked` (hoặc gửi trùng) trong [dedupeWindow] → chỉ mở một lần.
/// - Form thêm cùng loại đang ở trên cùng → không chồng thêm form thứ hai.
/// - URI sai (scheme / host / đường dẫn khác) → bỏ qua, app mở bình thường.
class WidgetLaunchHandler {
  WidgetLaunchHandler({
    required this.ready,
    required this.topIsNewTxForm,
    required this.push,
    this.navigateRoute,
    DateTime Function()? now,
    this.dedupeWindow = const Duration(milliseconds: 1500),
  }) : _now = now ?? DateTime.now;

  final Future<void> Function() ready;
  final bool Function(int type) topIsNewTxForm;
  final void Function(int type) push;
  final void Function(String route, Map<String, dynamic>? extra)? navigateRoute;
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

  /// Danh sách URI điều hướng được phép từ widget.
  static ({String route, Map<String, dynamic>? extra})? parseAllowedRoute(Uri? uri) {
    if (uri == null || uri.scheme != 'lhtmoney') return null;
    final key = '${uri.host}${uri.path}';
    return switch (key) {
      'home' || '' => (route: '/', extra: null),
      'tx/list' => (route: '/transactions', extra: null),
      'tx/scan' => (route: '/tx/edit', extra: {'type': TxType.expense, 'scan': true}),
      'schedule/add' => (route: '/schedule/edit', extra: {'date': DateTime.now()}),
      'schedule/open' || 'schedule' => (route: '/schedule', extra: null),
      'love' => (route: '/love', extra: null),
      'weather' => (route: '/weather', extra: null),
      'streak' => (route: '/feed', extra: null),
      'streak/compose' => (route: '/feed/compose', extra: null),
      'jars' => (route: '/jars', extra: null),
      'jars/detail' || 'jars/deposit' => (
          route: '/jars/detail',
          extra: {
            if (uri.queryParameters['id'] != null) 'id': uri.queryParameters['id'],
            if (key == 'jars/deposit') 'deposit': true,
          },
        ),
      _ => null,
    };
  }

  /// Trả về true nếu đã mở màn hình tương ứng.
  Future<bool> handle(Uri? uri) async {
    if (uri == null) return false;
    final key = uri.toString();
    final at = _now();
    if (_lastUri == key && _lastAt != null && at.difference(_lastAt!) < dedupeWindow) return false;

    final type = parseAddType(uri);
    if (type != null) {
      _lastUri = key;
      _lastAt = at;
      await ready();
      if (uri.queryParameters['scan'] == '1') {
        navigateRoute?.call('/tx/edit', {'type': TxType.expense, 'scan': true});
        return true;
      }
      if (topIsNewTxForm(type)) return false;
      push(type);
      return true;
    }

    final target = parseAllowedRoute(uri);
    if (target == null) return false;
    _lastUri = key;
    _lastAt = at;
    await ready();
    navigateRoute?.call(target.route, target.extra);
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
