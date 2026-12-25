import 'models.dart';

/// Danh mục thao tác của widget màn hình chính — MỘT nguồn cho: ID ổn định ↔ URI `lhtmoney://…` ↔ màn GoRouter (+ extra).
///
/// - ID dùng để lưu cấu hình (nút, thứ tự, đích chạm từng vùng) — KHÔNG đổi ID đã phát hành, chỉ thêm mới.
/// - URI chuẩn ([uriFor]) luôn mang đúng một tham số `homeWidget` (marker bắt buộc của plugin home_widget trên iOS:
///   thiếu marker → plugin bỏ qua, URL rơi vào deep link mặc định của Flutter → về trang chủ).
/// - Swift có bản sao `WidgetActionCode` trong ios/LHTWidget/LHTWidget.swift — test/widget_actions_test.dart so khớp
///   ID, đường dẫn, query và nhãn giữa hai bên.
/// - [parse] nhận cả URI cũ (iOS `lhtmoney://tx/add?type=1`, Android `lhtmoney://app/tx/add?type=expense`, `tx/add?scan=1`, `streak`…)
///   và từ chối URI lạ (scheme / host / đường dẫn khác, mã hũ sai). Không bao giờ chuyển URI thô cho router.
enum WidgetActionGroup {
  finance('Tài chính'),
  life('Đời sống'),
  social('Kết nối'),
  system('Chung');

  const WidgetActionGroup(this.label);
  final String label;
}

/// Một thao tác widget: nhãn ngắn (vừa ô nút), nhãn trợ năng đầy đủ, đường dẫn URI và quyền cần có.
class WidgetAction {
  const WidgetAction(
    this.id,
    this.label,
    this.a11y,
    this.path, {
    this.query = const {},
    required this.group,
    this.featureId,
    this.button = true,
    this.needsJar = false,
  });

  /// ID ổn định (lưu trong cấu hình widget).
  final String id;

  /// Nhãn ngắn trên nút widget.
  final String label;

  /// Nhãn VoiceOver / TalkBack đầy đủ.
  final String a11y;

  /// Đường dẫn sau `lhtmoney://` (phần đầu là host), vd `tx/add`.
  final String path;

  /// Tham số cố định của thao tác (vd `type=1`).
  final Map<String, String> query;
  final WidgetActionGroup group;

  /// Chức năng trong lib/features/registry.dart quyết định quyền (null = luôn được).
  final String? featureId;

  /// Có cho chọn làm nút trên widget không (vd "Chi tiết hũ" chỉ là đích chạm của widget Hũ).
  final bool button;

  /// Cần mã hũ (`id`) — thiếu / hũ đã xoá → mở danh sách hũ.
  final bool needsJar;
}

/// Ý định đã kiểm tra từ một URI widget: thao tác + tham số hợp lệ.
class WidgetIntent {
  const WidgetIntent(this.action, {this.jarId});
  final WidgetAction action;
  final String? jarId;

  /// Khoá chuẩn hoá để chống trùng (không phụ thuộc thứ tự query, host `app/` của Android hay marker).
  String get key => jarId == null ? action.id : '${action.id}:$jarId';

  @override
  bool operator ==(Object other) => other is WidgetIntent && other.key == key;
  @override
  int get hashCode => key.hashCode;
  @override
  String toString() => 'WidgetIntent($key)';
}

/// Màn sẽ mở cho một ý định: đường dẫn GoRouter + extra.
typedef WidgetTarget = ({String route, Map<String, dynamic>? extra});

class WidgetActions {
  WidgetActions._();

  static const scheme = 'lhtmoney';

  /// Marker plugin home_widget (iOS lọc URL theo tên query này).
  static const marker = 'homeWidget';

  /// Màn Nhập nhanh. Nháp tự lưu theo tài khoản nên mở chồng lên màn khác không làm mất gì: không tính là form nhập ([isEntryForm]).
  static const quickRoute = '/tx/quick';

  static const all = <WidgetAction>[
    // Tài chính
    WidgetAction('expense', 'Thêm chi', 'Thêm khoản chi', 'tx/add', query: {'type': '1'}, group: WidgetActionGroup.finance, featureId: 'transactions'),
    WidgetAction('income', 'Thêm thu', 'Thêm khoản thu', 'tx/add', query: {'type': '2'}, group: WidgetActionGroup.finance, featureId: 'transactions'),
    WidgetAction('camera', 'Chụp đơn', 'Chụp hoá đơn bằng máy ảnh', 'tx/camera', group: WidgetActionGroup.finance, featureId: 'transactions'),
    WidgetAction('scan', 'Từ ảnh', 'Quét hoá đơn từ ảnh trong máy', 'tx/scan', group: WidgetActionGroup.finance, featureId: 'transactions'),
    // Nhập nhanh: "Nói để nhập" chỉ mở bảng nói (URL không đủ tin cậy để tự bật micro), người dùng chạm micro trong app mới nghe.
    WidgetAction('quickVoice', 'Nói để nhập', 'Mở bảng nói để nhập thu chi', 'tx/quick-voice', group: WidgetActionGroup.finance, featureId: 'transactions'),
    WidgetAction('quickText', 'Gõ nhanh', 'Mở ô gõ nhanh nhiều khoản thu chi', 'tx/quick-text', group: WidgetActionGroup.finance, featureId: 'transactions'),
    WidgetAction('transactions', 'Giao dịch', 'Mở danh sách giao dịch', 'tx/list', group: WidgetActionGroup.finance, featureId: 'transactions'),
    WidgetAction('stats', 'Thống kê', 'Mở thống kê tháng', 'stats', group: WidgetActionGroup.finance, featureId: 'stats'),
    WidgetAction('accounts', 'Số dư', 'Mở tài khoản và số dư', 'accounts', group: WidgetActionGroup.finance, featureId: 'accounts'),
    WidgetAction('budgets', 'Ngân sách', 'Mở ngân sách', 'budgets', group: WidgetActionGroup.finance, featureId: 'budgets'),
    WidgetAction('jars', 'Hũ', 'Mở danh sách hũ tiết kiệm', 'jars', group: WidgetActionGroup.finance, featureId: 'jars'),
    WidgetAction(
      'jarDetail',
      'Chi tiết hũ',
      'Mở hũ tiết kiệm',
      'jars/detail',
      group: WidgetActionGroup.finance,
      featureId: 'jars',
      button: false,
      needsJar: true,
    ),
    WidgetAction('jarDeposit', 'Nạp hũ', 'Nạp tiền vào hũ đã chọn', 'jars/deposit', group: WidgetActionGroup.finance, featureId: 'jars', needsJar: true),
    WidgetAction('debts', 'Khoản nợ', 'Mở khoản nợ', 'debts', group: WidgetActionGroup.finance, featureId: 'debts'),
    WidgetAction('rental', 'Cho thuê', 'Mở nhà cho thuê', 'rental', group: WidgetActionGroup.finance, featureId: 'rental'),
    // Đời sống
    WidgetAction('event', 'Thêm lịch', 'Thêm lịch trình hôm nay', 'schedule/add', group: WidgetActionGroup.life, featureId: 'schedule'),
    WidgetAction('schedule', 'Lịch', 'Mở lịch trình hôm nay', 'schedule/open', group: WidgetActionGroup.life, featureId: 'schedule'),
    WidgetAction('important', 'Ngày quan trọng', 'Mở ngày quan trọng', 'important', group: WidgetActionGroup.life, featureId: 'important'),
    WidgetAction('love', 'Ngày yêu', 'Mở ngày yêu', 'love', group: WidgetActionGroup.life, featureId: 'love'),
    WidgetAction('weather', 'Thời tiết', 'Mở dự báo thời tiết', 'weather', group: WidgetActionGroup.life, featureId: 'weather'),
    WidgetAction('grocery', 'Đi chợ', 'Mở danh sách đi chợ', 'grocery', group: WidgetActionGroup.life, featureId: 'grocery'),
    WidgetAction('reminders', 'Nhắc việc', 'Mở nhắc việc', 'reminders', group: WidgetActionGroup.life, featureId: 'reminders'),
    // Kết nối
    WidgetAction('chat', 'Tin nhắn', 'Mở tin nhắn', 'chat', group: WidgetActionGroup.social, featureId: 'chat'),
    WidgetAction('notifications', 'Thông báo', 'Mở thông báo', 'notifications', group: WidgetActionGroup.social, featureId: 'notifications'),
    WidgetAction('feed', 'Bảng tin', 'Mở bảng tin', 'feed', group: WidgetActionGroup.social, featureId: 'feed'),
    WidgetAction('compose', 'Đăng bài', 'Tạo bài viết mới', 'feed/compose', group: WidgetActionGroup.social, featureId: 'feed'),
    // Chung
    WidgetAction('home', 'Tổng quan', 'Mở trang Tổng quan', 'home', group: WidgetActionGroup.system),
  ];

  static final Map<String, WidgetAction> _byId = {for (final a in all) a.id: a};

  static WidgetAction? byId(String? id) => _byId[id];

  /// Thao tác chọn được làm nút (theo nhóm, đúng thứ tự danh mục).
  static List<WidgetAction> get buttons => all.where((a) => a.button).toList();

  /// Mặc định khi cấu hình thiếu / rỗng (khớp 4 ô cũ của widget Thao tác nhanh).
  static const legacyQuickIds = ['income', 'expense', 'scan', 'event'];

  /// Giá trị `quickAction` cũ của profile → ID (giá trị lạ → `expense`, như Swift trước đây).
  static String legacyQuickAction(String? v) => switch (v) {
    'income' => 'income',
    'scan' => 'scan',
    'event' || 'schedule' => 'event',
    'camera' => 'camera',
    _ => 'expense',
  };

  /// ID thao tác KHÔNG chạy được: chức năng (registry) đang tắt / không có quyền. [allowed] nhận featureId.
  /// Widget bỏ nút này (không vẽ đích chết), vùng chạm gán nó quay về đích mặc định; trình chỉnh sửa ẩn khỏi danh mục.
  static Set<String> disabledIds(bool Function(String featureId) allowed) => {
    for (final a in all)
      if (a.featureId != null && !allowed(a.featureId!)) a.id,
  };

  /// Thao tác chọn được cho widget màn hình khoá (một đích, không hiện số tiền hay nội dung nháp).
  static const lockIds = ['quickVoice', 'quickText', 'expense', 'income', 'camera', 'scan', 'event'];

  /// Lọc danh sách ID đã lưu: bỏ ID lạ / trùng / không phải nút, giữ thứ tự; rỗng → [fallback].
  static List<String> sanitizeIds(Iterable<Object?>? ids, {List<String> fallback = legacyQuickIds, int? max}) {
    final out = <String>[];
    for (final v in ids ?? const <Object?>[]) {
      if (v is! String || out.contains(v)) continue;
      final a = _byId[v];
      if (a == null || !a.button) continue;
      out.add(v);
      if (max != null && out.length >= max) break;
    }
    return out.isEmpty ? List.of(fallback) : out;
  }

  /// URI chuẩn của thao tác (khớp Swift `WidgetActionCode.url`): query theo thứ tự khoá, marker cuối cùng.
  static Uri uriFor(String id, {String? jarId}) {
    final a = _byId[id];
    if (a == null) throw ArgumentError.value(id, 'id', 'Thao tác widget không tồn tại');
    final q = {...a.query, if (a.needsJar && jarId != null) 'id': jarId};
    final keys = q.keys.toList()..sort();
    final parts = [for (final k in keys) '${Uri.encodeQueryComponent(k)}=${Uri.encodeQueryComponent(q[k]!)}', marker];
    final slash = a.path.indexOf('/');
    final host = slash < 0 ? a.path : a.path.substring(0, slash);
    final path = slash < 0 ? '' : a.path.substring(slash);
    return Uri.parse('$scheme://$host$path?${parts.join('&')}');
  }

  static final _jarId = RegExp(r'^[0-9A-Za-z_-]{1,64}$');

  /// URI → ý định hợp lệ; null = URI lạ (bỏ qua, app mở bình thường).
  static WidgetIntent? parse(Uri? uri) {
    if (uri == null || uri.scheme != scheme) return null;
    if (uri.userInfo.isNotEmpty || uri.hasPort || uri.hasFragment || uri.toString().length > 512) return null;
    final segs = [if (uri.host.isNotEmpty) uri.host, ...uri.pathSegments.where((s) => s.isNotEmpty)];
    // Android đặt mọi đích dưới host `app` (lhtmoney://app/tx/add?type=expense)
    if (segs.isNotEmpty && segs.first == 'app') segs.removeAt(0);
    final path = segs.join('/');
    final q = uri.queryParameters;
    WidgetIntent of(String id) => WidgetIntent(_byId[id]!);

    switch (path) {
      case 'tx/add':
        if (q['scan'] == '1') return of('scan'); // link cũ: tx/add?scan=1
        return of(switch (q['type']) {
          '2' || 'income' => 'income',
          _ => 'expense', // thiếu / sai type → khoản chi (hợp đồng cũ; chuyển khoản không mở từ widget)
        });
      case '' || 'home':
        return of('home');
      case 'schedule':
        return of('schedule');
      case 'streak':
        return of('feed');
      case 'streak/compose':
        return of('compose');
      case 'jars/detail' || 'jars/deposit':
        final id = q['id'];
        if (id != null && !_jarId.hasMatch(id)) return null; // mã hũ sai định dạng → từ chối
        return WidgetIntent(_byId[path == 'jars/detail' ? 'jarDetail' : 'jarDeposit']!, jarId: id);
    }
    for (final a in all) {
      if (a.path == path && a.query.isEmpty && !a.needsJar) return WidgetIntent(a);
    }
    return null;
  }

  /// Màn mở cho ý định. [now] = giờ địa phương lúc mở (Thêm lịch → hôm nay).
  static WidgetTarget target(WidgetIntent intent, DateTime now) {
    final a = intent.action;
    final src = {'source': 'widget', 'action': a.id};
    return switch (a.id) {
      // noCamera: nút Chi/Thu luôn mở biểu mẫu nhập tay, kể cả khi cài đặt "Mở máy ảnh trước"
      'expense' => (route: '/tx/edit', extra: {...src, 'type': TxType.expense, 'noCamera': true, 'typeChosen': true}),
      'income' => (route: '/tx/edit', extra: {...src, 'type': TxType.income, 'noCamera': true, 'typeChosen': true}),
      // camera: mở thẳng CameraView, ưu tiên hơn cài đặt mặc định
      'camera' => (route: '/tx/edit', extra: {...src, 'type': TxType.expense, 'camera': true}),
      // scan: biểu mẫu + trình chọn ảnh đúng một lần, không mở máy ảnh
      'scan' => (route: '/tx/edit', extra: {...src, 'type': TxType.expense, 'noCamera': true, 'scan': true}),
      // Nhập nhanh: chỉ truyền thao tác. Cách mở thật do công tắc giọng nói lúc mở quyết định (widget_launch.dart).
      'quickVoice' => (route: quickRoute, extra: {...src, 'mode': 'voiceReady'}),
      'quickText' => (route: quickRoute, extra: {...src, 'mode': 'text'}),
      'transactions' => (route: '/transactions', extra: null),
      'stats' => (route: '/stats', extra: null),
      'accounts' => (route: '/accounts', extra: null),
      'budgets' => (route: '/budgets', extra: null),
      'jars' => (route: '/jars', extra: null),
      'jarDetail' => (route: '/jars/detail', extra: {'id': intent.jarId}),
      'jarDeposit' => (route: '/jars/detail', extra: {'id': intent.jarId, 'deposit': true}),
      'debts' => (route: '/debts', extra: null),
      'rental' => (route: '/rental', extra: null),
      'event' => (route: '/schedule/edit', extra: {...src, 'date': DateTime(now.year, now.month, now.day)}),
      'schedule' => (route: '/schedule', extra: null),
      'important' => (route: '/schedule/important', extra: null),
      'love' => (route: '/love', extra: null),
      'weather' => (route: '/weather', extra: null),
      'grocery' => (route: '/grocery', extra: null),
      'reminders' => (route: '/reminders', extra: null),
      'chat' => (route: '/chat', extra: null),
      'notifications' => (route: '/notifications', extra: null),
      'feed' => (route: '/feed', extra: null),
      'compose' => (route: '/feed/compose', extra: null),
      _ => (route: '/', extra: null),
    };
  }

  /// Đích là form nhập mới (giao dịch / lịch trình) — không chồng form, hỏi trước khi thay nháp.
  static bool isEntryForm(String route, Object? extra) => (route == '/tx/edit' || route == '/schedule/edit') && (extra is! Map || extra['id'] == null);
}
