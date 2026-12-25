import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';
import 'package:go_router/go_router.dart';
import 'package:home_widget/home_widget.dart';

import '../app.dart';
import '../core/open_drafts.dart';
import '../core/ui.dart' show confirm;
import '../features/quick_entry.dart' show QuickEntryPage;
import '../features/quick_entry_open.dart' show QuickFrom, quickExtra;
import '../features/registry.dart' show featureById;
import '../providers.dart';
import 'local_store.dart';
import 'notify_intent.dart';
import 'quick_entry/quick_prefs.dart';
import 'widget_actions.dart';

export 'widget_actions.dart';

/// Thao tác trên widget màn hình chính (iOS WidgetKit / Android) → mở đúng màn trong app.
///
/// Đường đi: widget tạo URI chuẩn có marker `homeWidget` ([WidgetActions.uriFor] / Swift `WidgetActionCode.url`)
/// → plugin home_widget (lần mở đầu `initiallyLaunchedFromHomeWidget` + lần bấm khi app chạy nền `widgetClicked`)
/// → [widgetLaunch] kiểm tra URI, chống trùng, đợi router sẵn sàng → GoRouter.
///
/// Chỉ MỘT luồng xử lý: deep link mặc định của Flutter đã tắt trên cả hai nền tảng (`flutter_deeplinking_enabled=false` trong
/// AndroidManifest, `FlutterDeepLinkingEnabled=false` trong ios/Runner/Info.plist). Trước đây URL iOS thiếu marker nên plugin bỏ qua,
/// engine đẩy nguyên URI vào GoRouter và [redirectAppLinks] đưa về trang chủ — đó là lỗi "bấm widget chỉ thấy trang chủ".
void listenHomeWidgetLaunch() {
  if (kIsWeb) return;
  HomeWidget.initiallyLaunchedFromHomeWidget().then((u) => widgetLaunch.handle(u, source: 'initial')).catchError((_) => false);
  HomeWidget.widgetClicked.listen((u) => widgetLaunch.handle(u, source: 'stream'), onError: (_) {});
}

/// Bộ xử lý dùng chung của app — gắn với router, phiên đăng nhập và quyền thật.
final widgetLaunch = WidgetLaunchHandler(ready: _routerReady, open: _openWidgetTarget, account: () => services.session.userId);

Future<bool> _openWidgetTarget(WidgetIntent intent, WidgetTarget target) async {
  final a = intent.action;
  final session = services.session;
  final feature = a.featureId == null ? null : featureById(a.featureId!);
  if (feature != null && !feature.allowed(session)) {
    // Chức năng cần đăng nhập (chế độ khách) → màn đăng nhập; không có quyền → ở lại trang chủ, không mở màn trống.
    if (feature.locked(session)) {
      router.push('/login');
      return true;
    }
    router.go('/');
    return false;
  }
  if (a.needsJar) {
    final id = intent.jarId;
    if (id == null || services.store.get(E.savingsJars, id) == null) target = (route: '/jars', extra: null); // hũ đã xoá → danh sách
  }
  if (target.route == WidgetActions.quickRoute) {
    // Nhập nhanh nằm trên form đang nhập dở: form không mất gì nên không cần hỏi. URL chỉ mở bảng nói, không tự bật micro.
    final mode = QuickWidgetGate.of(services.store, session).modeFor(a.id) ?? QuickEntryMode.text;
    if (!QuickEntryPage.deliver(mode)) {
      router.push(
        target.route,
        extra: {
          ...?target.extra,
          ...quickExtra(services.store, QuickFrom.widget, mode: mode),
        },
      );
    }
    return true;
  }
  return navigateWidgetTarget(
    router,
    target,
    topDirty: OpenDrafts.topDirty,
    confirmReplace: () async {
      final ctx = router.routerDelegate.navigatorKey.currentContext;
      if (ctx == null || !ctx.mounted) return false;
      return confirm(ctx, 'Đang nhập dở', message: 'Bỏ nội dung đang nhập để mở "${a.label}"? Chọn Huỷ để tiếp tục nhập.', ok: 'Bỏ và mở', danger: true);
    },
  );
}

/// Mở [target] trên router [r] theo [decideWidgetOpen] (màn trên cùng đọc từ router). Trả về true nếu đã điều hướng.
Future<bool> navigateWidgetTarget(GoRouter r, WidgetTarget target, {required bool? topDirty, required Future<bool> Function() confirmReplace}) async {
  WidgetTop? top;
  try {
    final st = r.state;
    top = (path: st.uri.path, extra: st.extra);
  } catch (_) {}
  switch (decideWidgetOpen(target, top, topDirty: topDirty)) {
    case WidgetOpen.skip:
      return false;
    case WidgetOpen.go:
      r.go(target.route, extra: target.extra);
    case WidgetOpen.push:
      r.push(target.route, extra: target.extra);
    case WidgetOpen.replace:
      r.pushReplacement(target.route, extra: target.extra);
    case WidgetOpen.ask:
      if (!await confirmReplace()) return false; // giữ nháp
      r.pushReplacement(target.route, extra: target.extra);
  }
  return true;
}

/// Màn trên cùng: đường dẫn + extra.
typedef WidgetTop = ({String path, Object? extra});

enum WidgetOpen {
  /// Về trang chủ (thay cả ngăn xếp).
  go,

  /// Mở màn mới phía trên.
  push,

  /// Thay form nhập trên cùng (chưa có nháp) bằng form mới — không chồng hai form.
  replace,

  /// Form trên cùng có nháp → hỏi trước khi thay.
  ask,

  /// Đã đúng màn (bấm lại) → giữ nguyên, không mở chồng.
  skip,
}

/// Quyết định cách mở [target] khi màn trên cùng là [top] (hàm thuần — có test).
WidgetOpen decideWidgetOpen(WidgetTarget target, WidgetTop? top, {bool? topDirty}) {
  if (target.route == '/') return WidgetOpen.go;
  if (top == null) return WidgetOpen.push;
  final targetEntry = WidgetActions.isEntryForm(target.route, target.extra);
  final topEntry = WidgetActions.isEntryForm(top.path, top.extra);
  final te = target.extra ?? const {};
  final tp = top.extra is Map ? top.extra as Map : const {};
  if (top.path == target.route) {
    if (!targetEntry) return te['id'] == tp['id'] && te['deposit'] == tp['deposit'] ? WidgetOpen.skip : WidgetOpen.push;
    if (topEntry && _sameEntry(te, tp)) return WidgetOpen.skip;
  }
  if (targetEntry && topEntry) return topDirty == false ? WidgetOpen.replace : WidgetOpen.ask;
  return WidgetOpen.push;
}

/// Hai form nhập mới cùng loại & cùng cách nhập (form tay / máy ảnh / chọn ảnh). Form "+" thường cùng loại tính là trùng nút Chi/Thu.
bool _sameEntry(Map te, Map tp) {
  bool on(Map m, String k) => m[k] == true;
  return te['type'] == tp['type'] && on(te, 'camera') == on(tp, 'camera') && on(te, 'scan') == on(tp, 'scan');
}

/// Xử lý URI widget: hợp lệ → đợi router sẵn sàng rồi mở màn tương ứng; KHÔNG tự tạo giao dịch, lịch hay nạp tiền.
/// - Chống trùng theo khoá chuẩn hoá ([WidgetIntent.key] — không phụ thuộc thứ tự query / host `app` / marker):
///   đang xử lý cùng khoá, hoặc cùng khoá trong [dedupeWindow] (initial + stream của cùng một lần bấm) → bỏ qua.
/// - Đánh dấu "đang xử lý" TRƯỚC khi chờ; lỗi → xoá dấu để lần bấm sau vẫn chạy.
/// - Chờ router thật sự sẵn sàng ([ready]) — không dùng độ trễ cố định. Trong lúc chờ: có lần bấm mới, đổi / thoát tài khoản
///   ([clear], [account]) hoặc quá [maxPending] → bỏ ý định cũ, không bật lên sau thao tác khác.
/// - URI lạ → bỏ qua, app mở bình thường.
class WidgetLaunchHandler {
  WidgetLaunchHandler({
    required this.ready,
    required this.open,
    this.account,
    DateTime Function()? now,
    this.dedupeWindow = const Duration(milliseconds: 1500),
    this.maxPending = const Duration(minutes: 2),
    void Function(String stage, String? action, String source)? trace,
  }) : _now = now ?? DateTime.now,
       _trace = trace ?? _debugTrace;

  final Future<void> Function() ready;

  /// Mở màn; trả về true nếu đã điều hướng.
  final Future<bool> Function(WidgetIntent intent, WidgetTarget target) open;

  /// Tài khoản hiện tại (đổi trong lúc chờ → bỏ ý định).
  final String? Function()? account;
  final DateTime Function() _now;
  final Duration dedupeWindow;
  final Duration maxPending;
  final void Function(String stage, String? action, String source) _trace;

  String? _lastKey;
  DateTime? _lastAt;
  final _inFlight = <String>{};
  int _gen = 0;

  /// Nhật ký theo chặng (chỉ bản debug): mã thao tác, nguồn, chặng — KHÔNG ghi URI thô hay dữ liệu.
  static void _debugTrace(String stage, String? action, String source) {
    if (kDebugMode) debugPrint('[widget] $stage action=${action ?? '-'} src=$source');
  }

  /// Huỷ ý định đang chờ (đăng xuất / đổi tài khoản).
  void clear() {
    _gen++;
    _lastKey = null;
    _lastAt = null;
  }

  /// Trả về true nếu đã mở màn hình tương ứng.
  Future<bool> handle(Uri? uri, {String source = 'stream'}) async {
    if (uri == null || uri.toString().isEmpty) return false;
    final intent = WidgetActions.parse(uri);
    if (intent == null) {
      _trace('rejected', null, source);
      return false;
    }
    final key = intent.key;
    final at = _now();
    if (_inFlight.contains(key) || (_lastKey == key && _lastAt != null && at.difference(_lastAt!) < dedupeWindow)) {
      _trace('duplicate', intent.action.id, source);
      return false;
    }
    _lastKey = key;
    _lastAt = at;
    final gen = ++_gen;
    final acct = account?.call();
    _inFlight.add(key);
    _trace('received', intent.action.id, source);
    try {
      await ready();
      if (gen != _gen) {
        _trace('superseded', intent.action.id, source);
        return false;
      }
      if (account?.call() != acct) {
        _trace('account-changed', intent.action.id, source);
        return false;
      }
      final t = _now();
      if (t.difference(at) > maxPending) {
        _trace('expired', intent.action.id, source);
        return false;
      }
      final opened = await open(intent, WidgetActions.target(intent, t));
      _trace(opened ? 'dispatched' : 'kept', intent.action.id, source);
      return opened;
    } catch (_) {
      _trace('error', intent.action.id, source);
      if (_lastKey == key) _lastKey = null; // lỗi → lần bấm sau vẫn chạy
      return false;
    } finally {
      _inFlight.remove(key);
    }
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

/// Chờ tới khi router đã dựng navigator (theo khung hình — không chờ cố định, không bỏ cuộc giữa chừng: app chạy nền thì
/// engine không vẽ khung hình nên vòng này chỉ đi tiếp khi app hiện lại). Ý định quá hạn do [WidgetLaunchHandler.maxPending] loại.
Future<void> _routerReady() async {
  while (router.routerDelegate.navigatorKey.currentContext == null) {
    await WidgetsBinding.instance.endOfFrame;
  }
}

/// Theo dõi phiên: đăng nhập đúng tài khoản → mở phòng chat đang chờ; đăng xuất → huỷ ý định cũ.
void listenNotifySession() {
  var lastUser = services.session.userId;
  services.session.addListener(() {
    final u = services.session.userId;
    if (u != lastUser && lastUser != null) {
      notifyDispatcher.clear(); // đổi / thoát tài khoản: không mang ý định sang
      widgetLaunch.clear();
    }
    lastUser = u;
    notifyDispatcher.onSessionChanged();
  });
}

/// Mở màn từ payload thông báo (chat có phiên bản, hũ `jar:<id>`, lịch trình `event:<id>|<yyyy-MM-dd>`).
void openNotificationPayload(String payload) => notifyDispatcher.handle(payload);
