import 'dart:convert';

import 'local_store.dart';
import 'widget_actions.dart';

/// 8 loại widget màn hình chính LinTin (không dùng C, E, F).
enum WidgetKind {
  overview('overview', 'Tổng hợp', 'Chi/thu kỳ, lịch hôm nay, ngày yêu & thời tiết'),
  finance('finance', 'Tài chính', 'Số dư, thu/chi, biểu đồ chi 7 ngày & thêm nhanh'),
  schedule('schedule', 'Lịch trình', 'Ngày hôm nay, lịch sắp tới & lịch tháng'),
  love('love', 'Tình yêu', 'Đếm ngày yêu, ảnh đôi & mốc kỷ niệm'),
  weather('weather', 'Thời tiết', 'Nhiệt độ hiện tại, theo giờ & 3 ngày tới'),
  streak('streak', 'Chuỗi tin bài', 'Số ngày chuỗi, kỷ lục & tiến độ tuần'),
  jars('jars', 'Hũ tiết kiệm', 'Hũ mục tiêu, tiến độ & nạp nhanh'),
  quickActions('quickActions', 'Thao tác nhanh', 'Thêm thu, thêm chi, quét hoá đơn, thêm lịch');

  const WidgetKind(this.id, this.title, this.subtitle);
  final String id;
  final String title;
  final String subtitle;

  static WidgetKind fromId(String? id) => values.firstWhere((e) => e.id == id, orElse: () => WidgetKind.overview);
}

/// 5 chủ đề giao diện widget được duyệt: A, B, D, G, H.
enum WidgetThemeId {
  midnight('A', 'midnight', 'Midnight', 0xFF0E2140, 0xFF1A3A6B, 0xFFFFFFFF, 0xFF68E8B5),
  morning('B', 'morning', 'Sương mai', 0xFFFDF2EA, 0xFFF5D8C6, 0xFF1D2944, 0xFFE8784E),
  minimal('D', 'minimal', 'Tối giản', 0xFFFAF7F4, 0xFFF1ECE7, 0xFF1A1C1E, 0xFF2FA84F),
  sakura('G', 'sakura', 'Anh đào', 0xFFFDE8EE, 0xFFF9CBD8, 0xFF6A1935, 0xFFD63B6B),
  nightCat('H', 'nightCat', 'Mèo đêm', 0xFF33264D, 0xFF4F3873, 0xFFFFFFFF, 0xFFFFD15C);

  const WidgetThemeId(this.code, this.id, this.title, this.bgHex, this.bg2Hex, this.fgHex, this.accentHex);
  final String code;
  final String id;
  final String title;
  final int bgHex;
  final int bg2Hex;
  final int fgHex;
  final int accentHex;

  static WidgetThemeId fromId(String? id) => values.firstWhere((e) => e.id == id, orElse: () => WidgetThemeId.midnight);

  static WidgetThemeId defaultFor(WidgetKind kind) => switch (kind) {
    WidgetKind.overview => WidgetThemeId.midnight,
    WidgetKind.finance => WidgetThemeId.minimal,
    WidgetKind.schedule => WidgetThemeId.morning,
    WidgetKind.love => WidgetThemeId.sakura,
    WidgetKind.weather => WidgetThemeId.morning,
    WidgetKind.streak => WidgetThemeId.nightCat,
    WidgetKind.jars => WidgetThemeId.midnight,
    WidgetKind.quickActions => WidgetThemeId.minimal,
  };
}

enum WidgetThemeMode {
  fixed('fixed', 'Cố định'),
  auto('auto', 'Tự động Sáng / Tối');

  const WidgetThemeMode(this.id, this.label);
  final String id;
  final String label;

  static WidgetThemeMode fromId(String? id) => values.firstWhere((e) => e.id == id, orElse: () => WidgetThemeMode.fixed);
}

/// Ba cỡ widget màn hình chính (khớp WidgetFamily systemSmall / systemMedium / systemLarge bên Swift).
enum WidgetSize {
  small('small', 'Nhỏ', 1),
  medium('medium', 'Vừa', 4),
  large('large', 'Lớn', 8);

  const WidgetSize(this.id, this.title, this.maxButtons);
  final String id;
  final String title;

  /// Số nút tối đa: nhỏ 1 (một đích chung), vừa 4 (một hàng), lớn 8 (tối đa 4 cột × 2 hàng).
  final int maxButtons;

  static WidgetSize? fromId(String? id) => values.where((e) => e.id == id).firstOrNull;
}

/// Vị trí hàng nút so với cụm số tiền. Đảo vị trí di chuyển CẢ cụm tiền (số dư + thẻ thu/chi).
enum QuickPlacement {
  below('below', 'Dưới số tiền'),
  above('above', 'Trên số tiền');

  const QuickPlacement(this.id, this.label);
  final String id;
  final String label;

  static QuickPlacement fromId(String? id) => id == 'above' ? QuickPlacement.above : QuickPlacement.below;
}

/// Vùng chạm có thể gán đích riêng ở cỡ vừa / lớn (cỡ nhỏ chỉ có một đích chung = [WidgetSizeConfig.defaultAction]).
enum WidgetSlot {
  main('main', 'Nội dung chính'),
  balance('balance', 'Dòng số dư'),
  expense('expense', 'Thẻ chi'),
  income('income', 'Thẻ thu');

  const WidgetSlot(this.id, this.label);
  final String id;
  final String label;

  static WidgetSlot? fromId(String? id) => values.where((e) => e.id == id).firstOrNull;
}

/// Chỉ số thu/chi: cỡ vừa/lớn dùng both / expense / income; cỡ nhỏ chọn MỘT trong expense / income / balance.
abstract final class MoneyMetric {
  static const both = 'both';
  static const expense = 'expense';
  static const income = 'income';
  static const balance = 'balance';

  static const wide = [both, expense, income];
  static const small = [expense, income, balance];

  static String label(String m) => switch (m) {
    expense => 'Chỉ chi',
    income => 'Chỉ thu',
    balance => 'Số dư hiện tại',
    _ => 'Chi và thu',
  };
}

/// Cấu hình hai khối dùng chung (hàng thao tác nhanh + số tiền) của MỘT cỡ — độc lập với loại nội dung chính.
///
/// Đổi loại (Tổng hợp → Lịch trình → Thời tiết → Hũ…) chỉ thay vùng chính; khối này giữ nguyên.
/// `showMoneyBlock` (thẻ thu/chi) độc lập với `showBalance` (dòng số dư) và với `hideMoney` (che giá trị).
class WidgetSizeConfig {
  const WidgetSizeConfig({
    this.showQuickActions = false,
    this.quickActionIds = const [],
    this.quickPlacement = QuickPlacement.below,
    this.showMoneyBlock = false,
    this.showBalance = false,
    this.moneyMetric = MoneyMetric.both,
    this.tapActionBySlot = const {},
    this.defaultAction,
  });

  /// Hiện hàng nút (cỡ nhỏ: một nút nhãn = [defaultAction]).
  final bool showQuickActions;

  /// Nút theo thứ tự (ID trong WidgetActions). Khi tắt hàng nút vẫn giữ danh sách.
  final List<String> quickActionIds;
  final QuickPlacement quickPlacement;

  /// Thẻ thu/chi tháng (cỡ nhỏ: hiện MỘT chỉ số theo [moneyMetric]).
  final bool showMoneyBlock;

  /// Dòng "Số dư hiện tại" toàn chiều ngang phía trên hai thẻ (chỉ cỡ vừa/lớn).
  final bool showBalance;
  final String moneyMetric;

  /// Đích chạm riêng từng vùng (cỡ vừa/lớn). Thiếu khoá → mặc định của vùng (số dư → Tài khoản, còn lại → đích nền).
  final Map<String, String> tapActionBySlot;

  /// Đích chung của cả khung (cỡ nhỏ) / phần nền (cỡ vừa/lớn). null = đích mặc định của loại widget.
  final String? defaultAction;

  /// Cấu hình mặc định cho cấu hình MỚI (mục 0 — "Ví dụ mặc định"): hai thẻ Chi/Thu + bốn nút, số dư tắt.
  static WidgetSizeConfig fresh(WidgetSize size) => switch (size) {
    WidgetSize.small => const WidgetSizeConfig(showMoneyBlock: true, moneyMetric: MoneyMetric.expense, quickActionIds: defaultIds),
    _ => const WidgetSizeConfig(
      showQuickActions: true,
      quickActionIds: defaultIds,
      showMoneyBlock: true,
      tapActionBySlot: {'expense': 'transactions', 'income': 'stats', 'balance': 'accounts'},
    ),
  };

  static const defaultIds = ['expense', 'income', 'camera', 'event'];

  /// Cấu hình tương đương giao diện TRƯỚC khi nâng cấp (profile cũ thiếu khoá `sizes`) — hiển thị và đích cũ giữ nguyên.
  static WidgetSizeConfig legacy(WidgetKind kind, WidgetSize size, {String quickAction = 'expense'}) {
    final small = size == WidgetSize.small;
    final ids = List<String>.of(WidgetActions.legacyQuickIds);
    return switch (kind) {
      // Tổng hợp: hai thẻ kính Chi/Thu (nhỏ: chỉ Chi), không hàng nút
      WidgetKind.overview => WidgetSizeConfig(showMoneyBlock: true, moneyMetric: small ? MoneyMetric.expense : MoneyMetric.both, quickActionIds: ids),
      // Tài chính: số dư + thu/chi là nội dung chính (dùng lại, không vẽ thêm thẻ)
      WidgetKind.finance => WidgetSizeConfig(
        showMoneyBlock: true,
        showBalance: !small,
        moneyMetric: small ? MoneyMetric.balance : MoneyMetric.both,
        quickActionIds: ids,
      ),
      // Thao tác nhanh: 4 ô cũ ở vừa/lớn, nút đơn `quickAction` ở cỡ nhỏ
      WidgetKind.quickActions => WidgetSizeConfig(
        showQuickActions: true,
        quickActionIds: ids,
        defaultAction: small ? WidgetActions.legacyQuickAction(quickAction) : null,
      ),
      _ => WidgetSizeConfig(quickActionIds: ids, moneyMetric: small ? MoneyMetric.expense : MoneyMetric.both),
    };
  }

  /// Danh sách nút hiển thị thật (lọc ID lạ / trùng, giới hạn theo cỡ). Rỗng khi tắt hàng nút.
  List<String> visibleButtons(WidgetSize size) {
    if (!showQuickActions) return const [];
    if (size == WidgetSize.small) return const [];
    return WidgetActions.sanitizeIds(quickActionIds, max: size.maxButtons);
  }

  WidgetSizeConfig copyWith({
    bool? showQuickActions,
    List<String>? quickActionIds,
    QuickPlacement? quickPlacement,
    bool? showMoneyBlock,
    bool? showBalance,
    String? moneyMetric,
    Map<String, String>? tapActionBySlot,
    String? Function()? defaultAction,
  }) => WidgetSizeConfig(
    showQuickActions: showQuickActions ?? this.showQuickActions,
    quickActionIds: quickActionIds ?? this.quickActionIds,
    quickPlacement: quickPlacement ?? this.quickPlacement,
    showMoneyBlock: showMoneyBlock ?? this.showMoneyBlock,
    showBalance: showBalance ?? this.showBalance,
    moneyMetric: moneyMetric ?? this.moneyMetric,
    tapActionBySlot: tapActionBySlot ?? this.tapActionBySlot,
    defaultAction: defaultAction != null ? defaultAction() : this.defaultAction,
  );

  WidgetSizeConfig withSlot(WidgetSlot slot, String? actionId) {
    final m = Map<String, String>.of(tapActionBySlot);
    if (actionId == null) {
      m.remove(slot.id);
    } else {
      m[slot.id] = actionId;
    }
    return copyWith(tapActionBySlot: m);
  }

  Map<String, dynamic> toJson() => {
    'showQuickActions': showQuickActions,
    'quickActionIds': quickActionIds,
    'quickPlacement': quickPlacement.id,
    'showMoneyBlock': showMoneyBlock,
    'showBalance': showBalance,
    'moneyMetric': moneyMetric,
    'tapActionBySlot': tapActionBySlot,
    if (defaultAction != null) 'defaultAction': defaultAction,
  };

  /// Đọc một cỡ đã lưu. Thiếu khoá → lấy từ [base] (giữ nguyên kết quả hiển thị cũ).
  /// Profile cũ "chỉ số dư" (`moneyMetric: balance` ở cỡ vừa/lớn, chưa có `showBalance`) → showBalance=true, showMoneyBlock=false.
  factory WidgetSizeConfig.fromJson(Map<String, dynamic> j, WidgetSize size, WidgetSizeConfig base) {
    var metric = j['moneyMetric'] is String ? j['moneyMetric'] as String : base.moneyMetric;
    var showMoney = j['showMoneyBlock'] is bool ? j['showMoneyBlock'] as bool : base.showMoneyBlock;
    var showBalance = j['showBalance'] is bool ? j['showBalance'] as bool : base.showBalance;
    if (size == WidgetSize.small && metric == MoneyMetric.balance && j['showMoneyBlock'] is! bool) showMoney = true;
    if (size != WidgetSize.small && metric == MoneyMetric.balance) {
      if (j['showBalance'] is! bool) showBalance = true;
      showMoney = false;
      metric = MoneyMetric.both;
    }
    final allowed = size == WidgetSize.small ? MoneyMetric.small : MoneyMetric.wide;
    if (!allowed.contains(metric)) metric = allowed.first;
    final slots = <String, String>{};
    final rawSlots = j['tapActionBySlot'];
    if (rawSlots is Map) {
      for (final e in rawSlots.entries) {
        if (WidgetSlot.fromId(e.key as String?) != null && e.value is String && WidgetActions.byId(e.value as String) != null) {
          slots[e.key as String] = e.value as String;
        }
      }
    } else {
      slots.addAll(base.tapActionBySlot);
    }
    final def = j['defaultAction'];
    return WidgetSizeConfig(
      showQuickActions: j['showQuickActions'] is bool ? j['showQuickActions'] as bool : base.showQuickActions,
      quickActionIds: j['quickActionIds'] is List ? WidgetActions.sanitizeIds(j['quickActionIds'] as List, max: size.maxButtons) : base.quickActionIds,
      quickPlacement: j.containsKey('quickPlacement') ? QuickPlacement.fromId(j['quickPlacement'] as String?) : base.quickPlacement,
      showMoneyBlock: showMoney,
      showBalance: size == WidgetSize.small ? false : showBalance,
      moneyMetric: metric,
      tapActionBySlot: slots,
      defaultAction: def is String && WidgetActions.byId(def) != null ? def : (j.containsKey('defaultAction') ? null : base.defaultAction),
    );
  }

  @override
  bool operator ==(Object other) => other is WidgetSizeConfig && jsonEncode(other.toJson()) == jsonEncode(toJson());
  @override
  int get hashCode => jsonEncode(toJson()).hashCode;
}

/// Một cấu hình widget có tên lưu trong Cài đặt → Widget.
///
/// Schema v3: giá trị chung (loại, nền, riêng tư…) + `sizes` riêng small/medium/large cho hai khối dùng chung.
/// Đọc theo thứ tự mặc định → cấu hình chung → riêng cỡ → ràng buộc quyền/riêng tư. Profile cũ thiếu `sizes`
/// dùng [WidgetSizeConfig.legacy] (giữ giao diện và đích cũ) cho tới khi người dùng lưu từ trình chỉnh sửa.
class WidgetProfile {
  const WidgetProfile({
    required this.id,
    required this.name,
    required this.kind,
    this.themeMode = WidgetThemeMode.fixed,
    WidgetThemeId? theme,
    this.lightTheme = WidgetThemeId.morning,
    this.darkTheme = WidgetThemeId.midnight,
    this.hideMoney = false,
    this.privacyMode = false,
    this.jarId,
    this.quickAction = 'expense',
    this.showWeatherOnOverview = true,
    this.showLoveOnOverview = true,
    this.lovePhotoPath,
    this.showLunar,
    this.sizes = const {},
  }) : theme = theme ?? WidgetThemeId.midnight;

  static const schemaVersion = 3;

  final String id;
  final String name;
  final WidgetKind kind;
  final WidgetThemeMode themeMode;
  final WidgetThemeId theme;
  final WidgetThemeId lightTheme;
  final WidgetThemeId darkTheme;
  final bool hideMoney;
  final bool privacyMode;
  final String? jarId;
  final String quickAction; // 'expense' | 'income' | 'scan' | 'event' (cỡ nhỏ cũ — giữ cho Android & cấu hình cũ)
  final bool showWeatherOnOverview;
  final bool showLoveOnOverview;
  final String? lovePhotoPath;

  /// Lịch âm: null = kế thừa LunarPrefs (Tổng hợp → showHome, Lịch trình → showSchedule); true/false = bật/tắt riêng.
  final bool? showLunar;

  /// Cấu hình riêng từng cỡ đã lưu. Cỡ vắng mặt → [WidgetSizeConfig.legacy].
  final Map<WidgetSize, WidgetSizeConfig> sizes;

  /// Cấu hình hiệu lực của một cỡ.
  WidgetSizeConfig sizeConfig(WidgetSize size) => sizes[size] ?? WidgetSizeConfig.legacy(kind, size, quickAction: quickAction);

  /// Ghi cố định cả 3 cỡ (khi mở trình chỉnh sửa) để đổi loại nội dung không làm đổi hai khối dùng chung.
  WidgetProfile materialized() => copyWith(sizes: {for (final s in WidgetSize.values) s: sizeConfig(s)});

  WidgetProfile withSize(WidgetSize size, WidgetSizeConfig c) => copyWith(sizes: {...materialized().sizes, size: c});

  /// Cấu hình mới (bộ sưu tập → Thêm): hai thẻ Chi/Thu + 4 nút ở vừa/lớn, số dư tắt.
  static WidgetProfile fresh({required String id, String name = 'Widget mới', WidgetKind kind = WidgetKind.overview}) => WidgetProfile(
    id: id,
    name: name,
    kind: kind,
    theme: WidgetThemeId.defaultFor(kind),
    sizes: {for (final s in WidgetSize.values) s: WidgetSizeConfig.fresh(s)},
  );

  WidgetThemeId resolveTheme({required bool isDark}) => themeMode == WidgetThemeMode.auto ? (isDark ? darkTheme : lightTheme) : theme;

  WidgetProfile copyWith({
    String? id,
    String? name,
    WidgetKind? kind,
    WidgetThemeMode? themeMode,
    WidgetThemeId? theme,
    WidgetThemeId? lightTheme,
    WidgetThemeId? darkTheme,
    bool? hideMoney,
    bool? privacyMode,
    String? Function()? jarId,
    String? quickAction,
    bool? showWeatherOnOverview,
    bool? showLoveOnOverview,
    String? Function()? lovePhotoPath,
    bool? Function()? showLunar,
    Map<WidgetSize, WidgetSizeConfig>? sizes,
  }) => WidgetProfile(
    id: id ?? this.id,
    name: name ?? this.name,
    kind: kind ?? this.kind,
    themeMode: themeMode ?? this.themeMode,
    theme: theme ?? this.theme,
    lightTheme: lightTheme ?? this.lightTheme,
    darkTheme: darkTheme ?? this.darkTheme,
    hideMoney: hideMoney ?? this.hideMoney,
    privacyMode: privacyMode ?? this.privacyMode,
    jarId: jarId != null ? jarId() : this.jarId,
    quickAction: quickAction ?? this.quickAction,
    showWeatherOnOverview: showWeatherOnOverview ?? this.showWeatherOnOverview,
    showLoveOnOverview: showLoveOnOverview ?? this.showLoveOnOverview,
    lovePhotoPath: lovePhotoPath != null ? lovePhotoPath() : this.lovePhotoPath,
    showLunar: showLunar != null ? showLunar() : this.showLunar,
    sizes: sizes ?? this.sizes,
  );

  Map<String, dynamic> toJson() => {
    'id': id,
    'name': name,
    'kind': kind.id,
    'themeMode': themeMode.id,
    'theme': theme.id,
    'lightTheme': lightTheme.id,
    'darkTheme': darkTheme.id,
    'hideMoney': hideMoney,
    'privacyMode': privacyMode,
    if (jarId != null) 'jarId': jarId,
    'quickAction': quickAction,
    'showWeatherOnOverview': showWeatherOnOverview,
    'showLoveOnOverview': showLoveOnOverview,
    if (lovePhotoPath != null) 'lovePhotoPath': lovePhotoPath,
    if (showLunar != null) 'showLunar': showLunar,
    if (sizes.isNotEmpty) ...{
      'schemaVersion': schemaVersion,
      'sizes': {for (final e in sizes.entries) e.key.id: e.value.toJson()},
    },
  };

  factory WidgetProfile.fromJson(Map<String, dynamic> j) {
    final kind = WidgetKind.fromId(j['kind'] as String?);
    final quickAction = (j['quickAction'] as String?) ?? 'expense';
    final sizes = <WidgetSize, WidgetSizeConfig>{};
    final rawSizes = j['sizes'];
    if (rawSizes is Map) {
      for (final s in WidgetSize.values) {
        final m = rawSizes[s.id];
        if (m is Map) {
          sizes[s] = WidgetSizeConfig.fromJson(Map<String, dynamic>.from(m), s, WidgetSizeConfig.legacy(kind, s, quickAction: quickAction));
        }
      }
    } else if (j['moneyMetric'] is String || j['showBalance'] is bool || j['quickActionIds'] is List) {
      // Bản trung gian (khoá phẳng ở cấp profile) → áp dụng cho cả 3 cỡ.
      for (final s in WidgetSize.values) {
        sizes[s] = WidgetSizeConfig.fromJson(j, s, WidgetSizeConfig.legacy(kind, s, quickAction: quickAction));
      }
    }
    return WidgetProfile(
      id: (j['id'] as String?)?.trim().isNotEmpty == true ? j['id'] as String : 'default',
      name: (j['name'] as String?)?.trim().isNotEmpty == true ? j['name'] as String : kind.title,
      kind: kind,
      themeMode: WidgetThemeMode.fromId(j['themeMode'] as String?),
      theme: j['theme'] is String ? WidgetThemeId.fromId(j['theme'] as String?) : WidgetThemeId.defaultFor(kind),
      lightTheme: j['lightTheme'] is String ? WidgetThemeId.fromId(j['lightTheme'] as String?) : WidgetThemeId.morning,
      darkTheme: j['darkTheme'] is String ? WidgetThemeId.fromId(j['darkTheme'] as String?) : WidgetThemeId.midnight,
      hideMoney: j['hideMoney'] == true,
      privacyMode: j['privacyMode'] == true,
      jarId: j['jarId'] as String?,
      quickAction: quickAction,
      showWeatherOnOverview: j['showWeatherOnOverview'] != false,
      showLoveOnOverview: j['showLoveOnOverview'] != false,
      lovePhotoPath: j['lovePhotoPath'] as String?,
      showLunar: j['showLunar'] is bool ? j['showLunar'] as bool : null,
      sizes: sizes,
    );
  }
}

/// Kho cấu hình Widget lưu trong `E.appSettings` (không đụng schema server).
class WidgetConfigStore {
  static const _metaKey = 'widgetProfilesV1';
  static const _defaultIdKey = 'widgetDefaultProfileId';

  static List<WidgetProfile> defaults() => [
    const WidgetProfile(id: 'default', name: 'Tổng hợp · Midnight', kind: WidgetKind.overview, theme: WidgetThemeId.midnight),
  ];

  static List<WidgetProfile> load(LocalStore store) {
    final raw = store.meta(_metaKey);
    if (raw == null || raw.isEmpty) return defaults();
    try {
      final list = (jsonDecode(raw) as List).whereType<Map<String, dynamic>>().map(WidgetProfile.fromJson).toList();
      return list.isEmpty ? defaults() : list;
    } catch (_) {
      return defaults();
    }
  }

  static String defaultProfileId(LocalStore store, List<WidgetProfile> profiles) {
    final id = store.meta(_defaultIdKey);
    if (id != null && profiles.any((p) => p.id == id)) return id;
    return profiles.first.id;
  }

  static void save(LocalStore store, List<WidgetProfile> profiles, {String? defaultId}) {
    final list = profiles.isEmpty ? defaults() : profiles;
    store.setMeta(_metaKey, jsonEncode([for (final p in list) p.toJson()]));
    if (defaultId != null) store.setMeta(_defaultIdKey, defaultId);
  }
}
