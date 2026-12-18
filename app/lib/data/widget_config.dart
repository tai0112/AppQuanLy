import 'dart:convert';

import 'local_store.dart';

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

/// Một cấu hình widget có tên lưu trong Cài đặt → Widget.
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
  }) : theme = theme ?? WidgetThemeId.midnight;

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
  final String quickAction; // 'expense' | 'income' | 'scan' | 'event'
  final bool showWeatherOnOverview;
  final bool showLoveOnOverview;
  final String? lovePhotoPath;

  WidgetThemeId resolveTheme({required bool isDark}) =>
      themeMode == WidgetThemeMode.auto ? (isDark ? darkTheme : lightTheme) : theme;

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
  };

  factory WidgetProfile.fromJson(Map<String, dynamic> j) {
    final kind = WidgetKind.fromId(j['kind'] as String?);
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
      quickAction: (j['quickAction'] as String?) ?? 'expense',
      showWeatherOnOverview: j['showWeatherOnOverview'] != false,
      showLoveOnOverview: j['showLoveOnOverview'] != false,
      lovePhotoPath: j['lovePhotoPath'] as String?,
    );
  }
}

/// Kho cấu hình Widget lưu trong `E.appSettings` (không đụng schema server).
class WidgetConfigStore {
  static const _metaKey = 'widgetProfilesV1';
  static const _defaultIdKey = 'widgetDefaultProfileId';

  static List<WidgetProfile> defaults() => [
    const WidgetProfile(
      id: 'default',
      name: 'Tổng hợp · Midnight',
      kind: WidgetKind.overview,
      theme: WidgetThemeId.midnight,
    ),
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
