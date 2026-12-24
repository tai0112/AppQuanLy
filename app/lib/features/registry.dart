import 'dart:convert';

import 'package:flutter/material.dart';

import '../core/format.dart';
import '../data/balance_overview.dart';
import '../data/local_store.dart';
import '../data/session.dart';

/// Một chức năng của app (mục menu). Hiện/ẩn theo quyền động từ server.
class Feature {
  const Feature(
    this.id,
    this.title,
    this.icon,
    this.route, {
    this.perm,
    this.color = const Color(0xFF3E63DD),
    this.loginOnly = false,
    this.adminOnly = false,
    this.group = FeatureGroup.system,
    this.keywords = '',
  });
  final String id;
  final String title;
  final IconData icon;
  final String route;
  final String? perm;
  final Color color;
  final bool loginOnly;
  final bool adminOnly;

  /// Nhóm trên Menu (chỉ để hiển thị — quyền vẫn theo [allowed]).
  final FeatureGroup group;

  /// Từ đồng nghĩa không dấu cho ô tìm chức năng (vd "khoan vay" → Công nợ).
  final String keywords;

  /// Cần đăng nhập mà chưa đăng nhập → vẫn hiện (kèm ổ khoá), bấm vào thì mở màn đăng nhập.
  bool locked(Session s) => loginOnly && !adminOnly && !s.isLoggedIn;

  /// Hiện trên menu/lưới tiện ích: được phép dùng, hoặc chỉ đang bị khoá vì chưa đăng nhập.
  bool visible(Session s) => allowed(s) || locked(s);

  bool allowed(Session s) {
    if (adminOnly) return s.isLoggedIn && s.isAdmin;
    if (loginOnly && !s.isLoggedIn) return false;
    return perm == null || s.can(perm!);
  }
}

enum FeatureGroup {
  finance('Tài chính'),
  life('Cuộc sống'),
  social('Kết nối'),
  system('Hệ thống');

  const FeatureGroup(this.label);
  final String label;
}

const features = <Feature>[
  Feature('home', 'Tổng quan', Icons.space_dashboard_rounded, '/', color: Color(0xFF12A594), group: FeatureGroup.system, keywords: 'trang chu tong quan'),
  Feature(
    'transactions',
    'Giao dịch',
    Icons.receipt_long_rounded,
    '/transactions',
    perm: Perm.giaoDich,
    color: Color(0xFF3E63DD),
    group: FeatureGroup.finance,
    keywords: 'thu chi chi tieu thu nhap chuyen khoan so thu chi them giao dich',
  ),
  Feature(
    'stats',
    'Thống kê',
    Icons.pie_chart_rounded,
    '/stats',
    perm: Perm.thongKe,
    color: Color(0xFF8E4EC6),
    group: FeatureGroup.finance,
    keywords: 'bao cao bieu do phan tich thong ke',
  ),
  Feature(
    'accounts',
    'Tài khoản',
    Icons.account_balance_wallet_rounded,
    '/accounts',
    perm: Perm.taiKhoan,
    color: Color(0xFF30A46C),
    group: FeatureGroup.finance,
    keywords: 'vi ngan hang the tien mat so du nguon tien',
  ),
  Feature(
    'categories',
    'Danh mục',
    Icons.category_rounded,
    '/categories',
    perm: Perm.danhMuc,
    color: Color(0xFFF76B15),
    group: FeatureGroup.finance,
    keywords: 'phan loai nhom danh muc',
  ),
  Feature(
    'budgets',
    'Định mức',
    Icons.speed_rounded,
    '/budgets',
    perm: Perm.dinhMuc,
    color: Color(0xFFE5484D),
    group: FeatureGroup.finance,
    keywords: 'ngan sach han muc gioi han chi tieu',
  ),
  Feature(
    'jars',
    'Hũ tiết kiệm',
    Icons.savings_rounded,
    '/jars',
    perm: Perm.huTietKiem,
    color: Color(0xFFF5A524),
    group: FeatureGroup.finance,
    keywords: 'tiet kiem hu muc tieu quy',
  ),
  Feature(
    'debts',
    'Công nợ',
    Icons.handshake_rounded,
    '/debts',
    perm: Perm.congNo,
    color: Color(0xFF0EA5E9),
    group: FeatureGroup.finance,
    keywords: 'no cho vay khoan vay di vay phai thu phai tra con no',
  ),
  Feature(
    'networth',
    'Tài sản ròng',
    Icons.account_balance_rounded,
    '/net-worth',
    perm: Perm.taiKhoan,
    color: Color(0xFF12A594),
    group: FeatureGroup.finance,
    keywords: 'tai san net worth von tong tai san',
  ),
  Feature(
    'market',
    'Thị trường',
    Icons.candlestick_chart_rounded,
    '/market',
    loginOnly: true,
    color: Color(0xFFD6409F),
    group: FeatureGroup.finance,
    keywords: 'ty gia ngoai te usd do la gia vang sjc xang dau petrolimex thi truong',
  ),
  Feature(
    'recurring',
    'Định kỳ',
    Icons.event_repeat_rounded,
    '/recurring',
    perm: Perm.giaoDich,
    color: Color(0xFF0090FF),
    group: FeatureGroup.finance,
    keywords: 'lap lai hang thang tu dong dinh ky',
  ),
  Feature(
    'electricity',
    'Tiền điện',
    Icons.bolt_rounded,
    '/electricity',
    perm: Perm.tienDien,
    color: Color(0xFFFFB224),
    group: FeatureGroup.life,
    keywords: 'dien cong to kwh hoa don dien',
  ),
  Feature(
    'rental',
    'Nhà cho thuê',
    Icons.home_work_rounded,
    '/rental',
    perm: Perm.tienDien,
    color: Color(0xFF12A594),
    group: FeatureGroup.finance,
    keywords: 'nha cho thue phong tro tien dien nuoc phieu thu quyet toan cong to nguoi thue',
  ),
  Feature(
    'love',
    'Ngày yêu',
    Icons.favorite_rounded,
    '/love',
    perm: Perm.ngayYeu,
    color: Color(0xFFE93D82),
    group: FeatureGroup.life,
    keywords: 'tinh yeu ky niem cap doi nguoi yeu',
  ),
  Feature(
    'cycle',
    'Chu kỳ',
    Icons.water_drop_rounded,
    '/cycle',
    perm: Perm.chuKy,
    color: Color(0xFFD6409F),
    group: FeatureGroup.life,
    keywords: 'kinh nguyet chu ky rung trung',
  ),
  Feature(
    'grocery',
    'Đi chợ',
    Icons.shopping_basket_rounded,
    '/grocery',
    perm: Perm.diCho,
    loginOnly: true,
    color: Color(0xFF30A46C),
    group: FeatureGroup.life,
    keywords: 'di cho mua sam ngan sach gia sieu thi rau trung thit gao bua an',
  ),
  Feature(
    'weather',
    'Thời tiết',
    Icons.wb_sunny_rounded,
    '/weather',
    loginOnly: true,
    color: Color(0xFF0EA5E9),
    group: FeatureGroup.life,
    keywords: 'thoi tiet du bao mua nang nhiet do do am gio weather',
  ),
  Feature(
    'reminders',
    'Nhắc nhở',
    Icons.alarm_rounded,
    '/reminders',
    perm: Perm.nhacNho,
    color: Color(0xFFF76B15),
    group: FeatureGroup.life,
    keywords: 'nhac viec bao thuc nhac nho',
  ),
  Feature(
    'schedule',
    'Lịch trình',
    Icons.event_rounded,
    '/schedule',
    perm: Perm.lichTrinh,
    color: Color(0xFF0090FF),
    group: FeatureGroup.life,
    keywords: 'lich su kien cong viec lich trinh',
  ),
  Feature(
    'important',
    'Ngày quan trọng',
    Icons.star_rounded,
    '/schedule/important',
    perm: Perm.lichTrinh,
    color: Color(0xFFF5A524),
    group: FeatureGroup.life,
    keywords: 'ky niem sinh nhat dem nguoc ngay le ngay quan trong',
  ),
  Feature(
    'feed',
    'Bảng tin',
    Icons.dynamic_feed_rounded,
    '/feed',
    perm: Perm.baiViet,
    color: Color(0xFF6E56CF),
    loginOnly: true,
    group: FeatureGroup.social,
    keywords: 'bai viet mang xa hoi bang tin',
  ),
  Feature(
    'chat',
    'Tin nhắn',
    Icons.chat_bubble_rounded,
    '/chat',
    perm: Perm.tinNhan,
    color: Color(0xFF12A594),
    loginOnly: true,
    group: FeatureGroup.social,
    keywords: 'nhan tin tro chuyen tin nhan',
  ),
  Feature(
    'friends',
    'Bạn bè',
    Icons.group_rounded,
    '/friends',
    perm: Perm.banBe,
    color: Color(0xFF0090FF),
    loginOnly: true,
    group: FeatureGroup.social,
    keywords: 'ket ban ban be',
  ),
  Feature(
    'notifications',
    'Thông báo',
    Icons.notifications_rounded,
    '/notifications',
    color: Color(0xFFF76B15),
    loginOnly: true,
    group: FeatureGroup.social,
    keywords: 'thong bao',
  ),
  Feature(
    'admin',
    'Quản trị',
    Icons.admin_panel_settings_rounded,
    '/admin',
    color: Color(0xFF8D8D86),
    adminOnly: true,
    group: FeatureGroup.system,
    keywords: 'quan tri phan quyen nguoi dung',
  ),
  Feature(
    'settings',
    'Cài đặt',
    Icons.settings_rounded,
    '/settings',
    color: Color(0xFF8D8D86),
    group: FeatureGroup.system,
    keywords: 'cai dat tuy chinh giao dien',
  ),
];

Feature? featureById(String id) => features.where((f) => f.id == id).firstOrNull;

/// Tìm chức năng (không dấu, không phân biệt hoa thường, nhiều từ): mọi từ phải khớp tên hoặc từ đồng nghĩa.
/// Khớp tên xếp trước khớp từ đồng nghĩa. Chỉ tìm trong [from] (đã lọc theo quyền), không gửi gì ra mạng.
List<Feature> searchFeatures(Iterable<Feature> from, String query) {
  final words = Fmt.fold(query).split(RegExp(r'\s+')).where((w) => w.isNotEmpty).toList();
  if (words.isEmpty) return from.toList();
  final hits = <(Feature, int)>[];
  for (final f in from) {
    final title = Fmt.fold(f.title);
    final all = '$title ${f.keywords}';
    if (!words.every(all.contains)) continue;
    final rank = title.startsWith(words.first) ? 0 : (words.every(title.contains) ? 1 : 2);
    hits.add((f, rank));
  }
  hits.sort((a, b) => a.$2.compareTo(b.$2));
  return [for (final h in hits) h.$1];
}

/// Bố cục menu người dùng tự cấu hình (lưu trong AppSettings.menuLayoutJson, đồng bộ giữa các máy).
class MenuLayout {
  MenuLayout(this.tabs, this.shortcuts);
  final List<String> tabs; // tối đa 4 tab + tab "Menu" cố định
  final List<String> shortcuts; // lưới tiện ích ở trang chủ

  static const defaultTabs = ['home', 'transactions', 'stats', 'schedule'];
  static const defaultShortcuts = ['accounts', 'budgets', 'jars', 'electricity', 'love', 'cycle', 'feed', 'chat'];

  factory MenuLayout.of(LocalStore store) {
    final s = store.all(E.appSettings).firstOrNull;
    final raw = s?['menuLayoutJson'] as String?;
    if (raw == null) return MenuLayout(defaultTabs, defaultShortcuts);
    try {
      final m = jsonDecode(raw) as Map<String, dynamic>;
      return MenuLayout((m['tabs'] as List).cast<String>(), (m['shortcuts'] as List).cast<String>());
    } catch (_) {
      return MenuLayout(defaultTabs, defaultShortcuts);
    }
  }

  void save(LocalStore store) {
    final s = store.all(E.appSettings).firstOrNull ?? {};
    final data = menuLayoutData(store);
    store.put(E.appSettings, {
      ...s,
      'menuLayoutJson': jsonEncode({...data, 'tabs': tabs, 'shortcuts': shortcuts}),
    });
  }
}

Map<String, dynamic> menuLayoutData(LocalStore store) {
  try {
    return jsonDecode(store.all(E.appSettings).firstOrNull?['menuLayoutJson'] as String? ?? '{}') as Map<String, dynamic>;
  } catch (_) {
    return {};
  }
}

/// Khối cấu hình được của trang chủ (PC11): mã ổn định, nhãn, nhóm, hiện mặc định. Không khối cấu hình nào được dựng ngoài danh sách này.
/// Renderer: [HomePage] (dùng chung cho trang chủ và bản xem trước). Khối thị trường còn phụ thuộc máy chủ (marketHomeAvailable).
class HomeBlockSpec {
  const HomeBlockSpec(this.id, this.label, this.group, {this.defaultVisible = true, this.marketKind});
  final String id;
  final String label;
  final String group;
  final bool defaultVisible;

  /// Loại thị trường gắn với khối (rates → fx, gold, fuel); null = khối thường.
  final String? marketKind;
}

/// Cấu hình trang chủ dùng chung JSON với menu, giữ nguyên các khóa khác.
class HomeLayout {
  HomeLayout({
    required this.order,
    required this.hidden,
    this.compact = true,
    this.recentCount = 6,
    this.detailed = false,
    this.hideMoney = false,
    this.heroColor,
    this.unknownAfter = const {},
    this.unknownHidden = const [],
    this.balanceCard = BalanceCardOptions.defaults,
  });
  final List<String> order;
  final Set<String> hidden;
  final bool compact;
  final bool detailed;
  final bool hideMoney;
  final int recentCount;

  /// Màu thẻ số dư cũ (#RRGGBB) — chỉ còn dùng để chuyển sang "Màu banner toàn ứng dụng" (GlobalBannerRepo); vẫn giữ khi lưu.
  final String? heroColor;

  /// Mã khối lạ (bản mới hơn ghi) → giữ đúng vị trí: neo sau mã đứng trước nó ('' = đầu danh sách).
  final Map<String, List<String>> unknownAfter;
  final List<String> unknownHidden;

  /// Tuỳ chỉnh thẻ số dư Tổng quan (số chính, dòng phụ, mở sẵn giải thích). Cấu hình cũ không có → mặc định.
  final BalanceCardOptions balanceCard;

  HomeLayout copyWith({
    List<String>? order,
    Set<String>? hidden,
    bool? compact,
    bool? detailed,
    bool? hideMoney,
    int? recentCount,
    String? Function()? heroColor,
    BalanceCardOptions? balanceCard,
  }) => HomeLayout(
    order: order ?? [...this.order],
    hidden: hidden ?? {...this.hidden},
    compact: compact ?? this.compact,
    detailed: detailed ?? this.detailed,
    hideMoney: hideMoney ?? this.hideMoney,
    recentCount: recentCount ?? this.recentCount,
    heroColor: heroColor == null ? this.heroColor : heroColor(),
    unknownAfter: unknownAfter,
    unknownHidden: unknownHidden,
    balanceCard: balanceCard ?? this.balanceCard,
  );

  static const groups = ['Tổng quan', 'Thị trường', 'Tài chính', 'Tiện ích'];

  static const specs = <HomeBlockSpec>[
    HomeBlockSpec('balance', 'Tổng quan tài chính', 'Tổng quan'),
    HomeBlockSpec('alert', 'Cảnh báo thiếu tiền', 'Tổng quan', defaultVisible: false),
    HomeBlockSpec('quick', 'Thao tác nhanh', 'Tổng quan'),
    HomeBlockSpec('entry', 'Nhập nhanh bằng câu', 'Tổng quan'),
    HomeBlockSpec('spendtoday', 'Hôm nay còn có thể chi', 'Tổng quan', defaultVisible: false),
    HomeBlockSpec('upcoming', 'Khoản sắp tới', 'Tổng quan', defaultVisible: false),
    HomeBlockSpec('utilities', 'Tiện ích', 'Tiện ích'),
    HomeBlockSpec('budgets', 'Định mức chi tiêu', 'Tài chính'),
    HomeBlockSpec('chart', 'Biểu đồ thu chi', 'Tài chính'),
    HomeBlockSpec('jars', 'Hũ tiết kiệm', 'Tài chính', defaultVisible: false),
    HomeBlockSpec('debts', 'Công nợ', 'Tài chính', defaultVisible: false),
    HomeBlockSpec('rental', 'Nhà cho thuê', 'Tài chính', defaultVisible: false),
    HomeBlockSpec('rates', 'Tỷ giá', 'Thị trường', defaultVisible: false, marketKind: 'fx'),
    HomeBlockSpec('gold', 'Giá vàng', 'Thị trường', marketKind: 'gold'),
    HomeBlockSpec('fuel', 'Giá xăng dầu', 'Thị trường', marketKind: 'fuel'),
    HomeBlockSpec('networth', 'Tài sản ròng', 'Tài chính', defaultVisible: false),
    HomeBlockSpec('love', 'Ngày yêu', 'Tiện ích'),
    HomeBlockSpec('important', 'Ngày quan trọng', 'Tiện ích', defaultVisible: false),
    HomeBlockSpec('weather', 'Thời tiết', 'Tiện ích', defaultVisible: false),
    HomeBlockSpec('today', 'Lịch trình hôm nay', 'Tổng quan'),
    HomeBlockSpec('recent', 'Giao dịch gần đây', 'Tổng quan'),
  ];
  static final Map<String, HomeBlockSpec> byId = {for (final s in specs) s.id: s};
  static final Map<String, String> labels = {for (final s in specs) s.id: s.label};

  /// Khối mới thêm sau này: chèn ngay sau khối anh em (vàng / xăng sau Tỷ giá) thay vì cuối danh sách.
  static const _insertAfter = {'alert': 'balance', 'entry': 'quick', 'spendtoday': 'entry', 'upcoming': 'spendtoday', 'gold': 'rates', 'fuel': 'gold', 'rental': 'debts', 'weather': 'utilities'};

  factory HomeLayout.defaults() =>
      HomeLayout(order: [for (final s in specs) s.id], hidden: {for (final s in specs) if (!s.defaultVisible) s.id});
  factory HomeLayout.of(LocalStore store) {
    return HomeLayout.fromJson(menuLayoutData(store)['home']);
  }
  factory HomeLayout.fromJson(Object? raw) {
    if (raw is! Map) return HomeLayout.defaults();
    final rawOrder = raw['order'] is List ? (raw['order'] as List).whereType<String>().toList() : <String>[];
    final order = <String>[];
    final unknownAfter = <String, List<String>>{};
    var anchor = '';
    for (final id in rawOrder) {
      if (labels.containsKey(id)) {
        if (!order.contains(id)) order.add(id);
        anchor = id;
      } else if (id.isNotEmpty) {
        (unknownAfter[anchor] ??= []).add(id);
      }
    }
    final newIds = [for (final s in specs) if (!order.contains(s.id)) s.id];
    if (order.isEmpty) {
      order.addAll(newIds);
    } else {
      for (final id in newIds) {
        final after = _insertAfter[id];
        final i = after == null ? -1 : order.indexOf(after);
        i < 0 ? order.add(id) : order.insert(i + 1, id);
      }
    }
    final rawHidden = raw['hidden'] is List ? (raw['hidden'] as List).whereType<String>().toList() : <String>[];
    final hidden = rawHidden.where(labels.containsKey).toSet();
    // Khối mới với bản cũ: theo mặc định của khối (chưa từng có lựa chọn của người dùng).
    hidden.addAll(newIds.where((id) => !byId[id]!.defaultVisible));
    return HomeLayout(
      order: order,
      hidden: hidden,
      compact: raw['compact'] != false,
      detailed: raw['detailed'] == true,
      hideMoney: raw['hideMoney'] == true,
      recentCount: raw['recentCount'] is int && [3, 6, 10].contains(raw['recentCount']) ? raw['recentCount'] as int : 6,
      heroColor: raw['heroColor'] is String && RegExp(r'^#[0-9A-Fa-f]{6}$').hasMatch(raw['heroColor'] as String) ? raw['heroColor'] as String : null,
      unknownAfter: unknownAfter,
      unknownHidden: rawHidden.where((id) => !labels.containsKey(id)).toList(),
      balanceCard: BalanceCardOptions.fromJson(raw['balanceCard']),
    );
  }

  /// Thứ tự ghi ra: mã biết + mã lạ đúng chỗ neo cũ.
  List<String> get _fullOrder => [
    ...?unknownAfter[''],
    for (final id in order) ...[id, ...?unknownAfter[id]],
    // Neo đã biến mất (không thể xảy ra với mã biết) → vẫn giữ ở cuối
    for (final e in unknownAfter.entries) if (e.key.isNotEmpty && !order.contains(e.key)) ...e.value,
  ];

  /// Số khối đang bật / tổng theo nhóm (PC13).
  Map<String, (int, int)> get groupCounts => {
    for (final g in groups)
      g: (specs.where((s) => s.group == g && !hidden.contains(s.id)).length, specs.where((s) => s.group == g).length),
  };

  Map<String, dynamic> toJson() => {
    'order': _fullOrder,
    'hidden': [...hidden, ...unknownHidden],
    'compact': compact,
    'recentCount': recentCount,
    'detailed': detailed,
    'hideMoney': hideMoney,
    'heroColor': heroColor,
    'balanceCard': balanceCard.toJson(),
  };
  void save(LocalStore store) {
    final s = store.all(E.appSettings).firstOrNull ?? {};
    final menu = MenuLayout.of(store);
    final data = menuLayoutData(store);
    // Giữ khoá lạ trong cấu hình cũ (bản mới hơn ghi) — chỉ ghi đè phần bố cục biết.
    final oldHome = data['home'] is Map ? (data['home'] as Map).cast<String, dynamic>() : const <String, dynamic>{};
    store.put(E.appSettings, {
      ...s,
      'menuLayoutJson': jsonEncode({...data, 'tabs': menu.tabs, 'shortcuts': menu.shortcuts, 'home': {...oldHome, ...toJson()}}),
    });
  }
}
