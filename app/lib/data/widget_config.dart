import 'dart:convert';

import 'local_store.dart';
import 'widget_actions.dart';
import 'widget_icons.dart';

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
///
/// Thiếu khoá → mặc định của vùng: số dư → Tài khoản; ngày / thời tiết / ngày yêu / lịch hẹn → theo vùng chính
/// (giữ nguyên đích cũ cho tới khi người dùng gán riêng); còn lại → đích nền.
enum WidgetSlot {
  main('main', 'Nội dung chính'),
  balance('balance', 'Dòng số dư'),
  expense('expense', 'Thẻ chi'),
  income('income', 'Thẻ thu'),
  date('date', 'Dòng ngày'),
  weather('weather', 'Thời tiết'),
  love('love', 'Ngày yêu'),
  agenda('agenda', 'Lịch hẹn');

  const WidgetSlot(this.id, this.label);
  final String id;
  final String label;

  /// Vùng con nằm TRONG vùng chính (Swift tách Link riêng từng phần, không lồng Link).
  bool get insideMain => this == date || this == weather || this == love || this == agenda;

  static WidgetSlot? fromId(String? id) => values.where((e) => e.id == id).firstOrNull;
}

/// Cỡ chữ của widget (nhân với cỡ gốc; "Vừa" = giao diện hiện tại).
enum WidgetFontScale {
  small('small', 'Nhỏ', 0.9),
  normal('normal', 'Vừa', 1.0),
  large('large', 'Lớn', 1.12);

  const WidgetFontScale(this.id, this.label, this.factor);
  final String id;
  final String label;
  final double factor;

  static WidgetFontScale fromId(Object? id) => values.firstWhere((e) => e.id == id, orElse: () => WidgetFontScale.normal);
}

/// Mật độ: hệ số khoảng cách giữa các khối + lề thêm ("Thường" = giao diện hiện tại).
enum WidgetDensity {
  compact('compact', 'Gọn', 0.7, 0),
  normal('normal', 'Thường', 1.0, 0),
  roomy('roomy', 'Thoáng', 1.3, 4);

  const WidgetDensity(this.id, this.label, this.spacing, this.extraPadding);
  final String id;
  final String label;
  final double spacing;
  final double extraPadding;

  static WidgetDensity fromId(Object? id) => values.firstWhere((e) => e.id == id, orElse: () => WidgetDensity.normal);
}

/// Màu nhấn theo bảng màu (mỗi màu có bản cho nền tối / nền sáng để luôn đọc được). null = màu của chủ đề.
enum WidgetAccent {
  mint('mint', 'Bạc hà', 0xFF68E8B5, 0xFF0B6B4F),
  coral('coral', 'San hô', 0xFFFF9A7A, 0xFFB23A1E),
  gold('gold', 'Vàng', 0xFFFFD15C, 0xFF8A5A00),
  sky('sky', 'Trời', 0xFF7CC7FF, 0xFF0B5C9E),
  rose('rose', 'Hồng', 0xFFFF8FB4, 0xFFA31F52),
  violet('violet', 'Tím', 0xFFC6A8FF, 0xFF5B34A8);

  const WidgetAccent(this.id, this.label, this.darkHex, this.lightHex);
  final String id;
  final String label;
  final int darkHex;
  final int lightHex;

  int hexFor({required bool darkTheme}) => darkTheme ? darkHex : lightHex;

  static WidgetAccent? fromId(Object? id) => values.where((e) => e.id == id).firstOrNull;
}

/// Giao diện riêng từng cỡ: cỡ chữ, mật độ, màu nhấn, độ phủ nền. Mặc định = giao diện trước nâng cấp (5 nền + thẻ kính giữ nguyên).
class WidgetStyle {
  const WidgetStyle({this.font = WidgetFontScale.normal, this.density = WidgetDensity.normal, this.accent, this.overlay});

  final WidgetFontScale font;
  final WidgetDensity density;
  final WidgetAccent? accent;

  /// Độ phủ nền (%) 0–60; null = mặc định của chủ đề (Tổng hợp 0, loại khác 32).
  final int? overlay;

  static const overlayChoices = [0, 15, 30, 45, 60];
  static const maxOverlay = 60;

  bool get isDefault => font == WidgetFontScale.normal && density == WidgetDensity.normal && accent == null && overlay == null;

  /// Độ phủ hiệu lực (0..1) cho [kind].
  double overlayFor(WidgetKind kind) => overlay != null ? overlay! / 100 : (kind == WidgetKind.overview ? 0 : 0.32);

  WidgetStyle copyWith({WidgetFontScale? font, WidgetDensity? density, WidgetAccent? Function()? accent, int? Function()? overlay}) => WidgetStyle(
    font: font ?? this.font,
    density: density ?? this.density,
    accent: accent != null ? accent() : this.accent,
    overlay: overlay != null ? overlay() : this.overlay,
  );

  Map<String, dynamic> toJson() => {'font': font.id, 'density': density.id, if (accent != null) 'accent': accent!.id, if (overlay != null) 'overlay': overlay};

  factory WidgetStyle.fromJson(Object? j) {
    if (j is! Map) return const WidgetStyle();
    final o = j['overlay'];
    return WidgetStyle(
      font: WidgetFontScale.fromId(j['font']),
      density: WidgetDensity.fromId(j['density']),
      accent: WidgetAccent.fromId(j['accent']),
      overlay: o is num ? o.round().clamp(0, maxOverlay) : null,
    );
  }
}

/// Tuỳ chọn riêng theo loại (bảng 5.2). Khoá có tiền tố loại (`schedule.lines`) nên đổi loại rồi đổi lại vẫn khôi phục.
class WidgetOptionSpec {
  const WidgetOptionSpec(this.key, this.kind, this.label, this.defaultValue, {this.choices, this.choiceLabels, this.minSize = WidgetSize.small});
  final String key;
  final WidgetKind kind;
  final String label;

  /// bool hoặc String (lựa chọn trong [choices]).
  final Object defaultValue;
  final List<String>? choices;
  final List<String>? choiceLabels;

  /// Cỡ nhỏ nhất có hiển thị phần này.
  final WidgetSize minSize;

  bool get isBool => defaultValue is bool;

  /// Giá trị hợp lệ hay không (sai kiểu / ngoài danh sách → bỏ, dùng mặc định).
  bool accepts(Object? v) => isBool ? v is bool : (v is String && (choices?.contains(v) ?? false));

  bool availableIn(WidgetSize s) => s.index >= minSize.index;
}

/// Danh mục tuỳ chọn theo loại — Swift (`WidgetOptions`) đọc cùng khoá và mặc định; test so khớp hai bên.
/// Mặc định = giao diện trước nâng cấp.
abstract final class WidgetOptions {
  static const all = <WidgetOptionSpec>[
    // Tổng hợp
    WidgetOptionSpec('overview.agenda', WidgetKind.overview, 'Lịch hẹn hôm nay', true, minSize: WidgetSize.medium),
    // Tài chính
    WidgetOptionSpec('finance.net', WidgetKind.finance, 'Chênh lệch tháng (thu − chi)', false, minSize: WidgetSize.medium),
    WidgetOptionSpec('finance.chart', WidgetKind.finance, 'Biểu đồ (chi 7 ngày / xu hướng số dư)', true),
    // Lịch trình
    WidgetOptionSpec('schedule.time', WidgetKind.schedule, 'Giờ hẹn', true),
    WidgetOptionSpec('schedule.titles', WidgetKind.schedule, 'Tiêu đề lịch', true),
    WidgetOptionSpec(
      'schedule.lines',
      WidgetKind.schedule,
      'Số dòng tối đa',
      '3',
      choices: ['1', '2', '3', '4', '5'],
      choiceLabels: ['1', '2', '3', '4', '5'],
      minSize: WidgetSize.medium,
    ),
    WidgetOptionSpec('schedule.upcoming', WidgetKind.schedule, 'Ưu tiên lịch sắp tới', false),
    WidgetOptionSpec('schedule.hidePast', WidgetKind.schedule, 'Ẩn lịch đã qua', false),
    WidgetOptionSpec('schedule.month', WidgetKind.schedule, 'Lịch tháng', true, minSize: WidgetSize.large),
    // Thời tiết
    WidgetOptionSpec('weather.temp', WidgetKind.weather, 'Nhiệt độ', true),
    WidgetOptionSpec('weather.cond', WidgetKind.weather, 'Mô tả', true),
    WidgetOptionSpec('weather.minMax', WidgetKind.weather, 'Cao / thấp', false),
    WidgetOptionSpec('weather.hourly', WidgetKind.weather, 'Theo giờ', true, minSize: WidgetSize.medium),
    WidgetOptionSpec('weather.daily', WidgetKind.weather, '3 ngày tới', true, minSize: WidgetSize.large),
    // Ngày yêu
    WidgetOptionSpec('love.name', WidgetKind.love, 'Tên hiển thị', true),
    WidgetOptionSpec('love.milestone', WidgetKind.love, 'Mốc gần nhất', true, minSize: WidgetSize.large),
    // Chuỗi tin bài
    WidgetOptionSpec('streak.longest', WidgetKind.streak, 'Kỷ lục', true, minSize: WidgetSize.medium),
    WidgetOptionSpec('streak.today', WidgetKind.streak, 'Đã đăng hôm nay', true, minSize: WidgetSize.medium),
    WidgetOptionSpec('streak.compose', WidgetKind.streak, 'Nút soạn bài', false, minSize: WidgetSize.medium),
    // Hũ
    WidgetOptionSpec('jars.progress', WidgetKind.jars, 'Tiến độ', true),
    WidgetOptionSpec('jars.target', WidgetKind.jars, 'Mục tiêu', true, minSize: WidgetSize.medium),
    WidgetOptionSpec('jars.remaining', WidgetKind.jars, 'Còn thiếu', false, minSize: WidgetSize.medium),
    WidgetOptionSpec('jars.deposit', WidgetKind.jars, 'Nút nạp tiền', true, minSize: WidgetSize.large),
    // Thao tác nhanh
    WidgetOptionSpec(
      'quick.layout',
      WidgetKind.quickActions,
      'Kiểu xếp nút',
      'auto',
      choices: ['auto', 'row', 'grid'],
      choiceLabels: ['Tự động', 'Một hàng', 'Lưới'],
      minSize: WidgetSize.large,
    ),
    WidgetOptionSpec('quick.labels', WidgetKind.quickActions, 'Nhãn dưới biểu tượng', true, minSize: WidgetSize.medium),
  ];

  static final Map<String, WidgetOptionSpec> _byKey = {for (final o in all) o.key: o};

  static WidgetOptionSpec? byKey(String key) => _byKey[key];

  static List<WidgetOptionSpec> forKind(WidgetKind k, WidgetSize s) => [
    for (final o in all)
      if (o.kind == k && o.availableIn(s)) o,
  ];

  /// Lọc giá trị đã lưu: bỏ khoá lạ / sai kiểu.
  static Map<String, Object> sanitize(Object? raw) {
    final out = <String, Object>{};
    if (raw is! Map) return out;
    for (final e in raw.entries) {
      final spec = _byKey[e.key];
      if (spec != null && spec.accepts(e.value)) out[e.key as String] = e.value as Object;
    }
    return out;
  }
}

/// Nhãn ngắn tuỳ chỉnh của nút: ≤ 12 ký tự, một dòng; rỗng = nhãn mặc định.
String? sanitizeButtonLabel(Object? v) {
  if (v is! String) return null;
  final t = v.replaceAll(RegExp(r'[\r\n\t]+'), ' ').trim();
  if (t.isEmpty) return null;
  return t.length > 12 ? t.substring(0, 12) : t;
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

/// Kỳ của thẻ thu/chi (và chỉ số nhỏ, dòng chênh lệch, tiêu đề Tài chính). Số dư không theo kỳ.
/// Số liệu tính CÙNG nguồn với Tổng quan (Finance.totalsIn): tháng = tháng tài chính (ngày bắt đầu cấu hình),
/// tuần = tuần theo ngày đầu tuần cấu hình (TimeConfig), năm = năm dương lịch, hôm nay = ngày địa phương.
abstract final class MoneyPeriod {
  static const month = 'month';
  static const week = 'week';
  static const today = 'today';
  static const year = 'year';

  static const all = [month, week, today, year];

  static String label(String p) => switch (p) {
    week => 'Tuần này',
    today => 'Hôm nay',
    year => 'Năm nay',
    _ => 'Tháng này',
  };

  static String of(Object? v) => all.contains(v) ? v as String : month;
}

/// Nhóm của Tổng hợp (cỡ vừa/lớn) có thể đổi thứ tự: dòng ngày (dương/âm), thời tiết, ngày yêu, lịch hẹn, cụm tiền, hàng nút.
///
/// Quy tắc vẽ (Flutter `widgetOverviewBlocks` ↔ Swift `overviewBlocks`, Android theo cùng thứ tự):
///  - thời tiết / ngày yêu đứng NGAY SAU dòng ngày → huy hiệu trên cùng hàng ngày (như mẫu C); đứng chỗ khác → một dòng riêng;
///  - khoảng trống co giãn nằm trước dãy cuối chỉ gồm tiền / nút (mặc định: giữa lịch hẹn và cụm tiền).
abstract final class OverviewSection {
  static const date = 'date';
  static const weather = 'weather';
  static const love = 'love';
  static const agenda = 'agenda';
  static const money = 'money';
  static const quick = 'quick';

  static const all = [date, weather, love, agenda, money, quick];

  static String label(String id) => switch (id) {
    date => 'Ngày dương / âm',
    weather => 'Thời tiết',
    love => 'Ngày yêu',
    agenda => 'Lịch hẹn',
    money => 'Số tiền (số dư, thu, chi)',
    _ => 'Hàng phím tắt',
  };

  /// Thứ tự mặc định (= bố cục trước khi có tuỳ chọn): hàng nút trên/dưới cụm tiền theo [QuickPlacement].
  static List<String> defaults(QuickPlacement q) => q == QuickPlacement.above ? const [date, weather, love, agenda, quick, money] : all;

  /// Lọc thứ tự đã lưu: giữ ID hợp lệ không trùng theo thứ tự, thêm ID thiếu theo thứ tự mặc định. Không phải danh sách → null.
  static List<String>? sanitize(Object? raw) {
    if (raw is! List) return null;
    final out = <String>[];
    for (final v in raw) {
      if (v is String && all.contains(v) && !out.contains(v)) out.add(v);
    }
    for (final v in all) {
      if (!out.contains(v)) out.add(v);
    }
    return out;
  }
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
    this.kind,
    this.style = const WidgetStyle(),
    this.options = const {},
    this.incomeFirst = false,
    this.compactMoney = false,
    this.buttonLabels = const {},
    this.templateId,
    this.buttonIcons = const {},
    this.moneyPeriod = MoneyPeriod.month,
    this.sectionOrder,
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

  /// Loại nội dung chính RIÊNG của cỡ này. null = theo loại chung của profile (cấu hình cũ).
  final WidgetKind? kind;

  /// Cỡ chữ, mật độ, màu nhấn, độ phủ nền của cỡ này.
  final WidgetStyle style;

  /// Tuỳ chọn riêng theo loại (khoá `loại.trường`, xem [WidgetOptions]). Chỉ lưu giá trị đã đặt; thiếu → mặc định.
  final Map<String, Object> options;

  /// Đổi vị trí thẻ thu/chi (thu trước).
  final bool incomeFirst;

  /// Số tiền rút gọn (17,6tr) thay vì đầy đủ.
  final bool compactMoney;

  /// Nhãn ngắn tuỳ chỉnh theo ID nút.
  final Map<String, String> buttonLabels;

  /// Mẫu đã áp dụng gần nhất (chỉ để hiển thị).
  final String? templateId;

  /// Biểu tượng tuỳ chỉnh theo ID nút (giá trị = ID trong [WidgetIcons]). Thiếu → biểu tượng mặc định của thao tác.
  final Map<String, String> buttonIcons;

  /// Kỳ của thẻ thu/chi ([MoneyPeriod]); mặc định tháng (như trước).
  final String moneyPeriod;

  /// Thứ tự nhóm của Tổng hợp ([OverviewSection]); null = mặc định (theo [quickPlacement]).
  final List<String>? sectionOrder;

  /// Thứ tự nhóm hiệu lực của Tổng hợp.
  List<String> get effectiveSectionOrder => sectionOrder ?? OverviewSection.defaults(quickPlacement);

  /// Đã đổi thứ tự khác mặc định → vẽ theo thứ tự tuỳ chỉnh; còn lại giữ nguyên bố cục cũ.
  bool get customSectionOrder => sectionOrder != null && sectionOrder!.join(',') != OverviewSection.defaults(quickPlacement).join(',');

  /// Đặt thứ tự nhóm; vị trí hàng nút so với cụm tiền đồng bộ theo thứ tự mới (loại khác dùng [quickPlacement]).
  WidgetSizeConfig withSectionOrder(List<String>? order) {
    if (order == null) return copyWith(sectionOrder: () => null);
    final o = OverviewSection.sanitize(order)!;
    final q = o.indexOf(OverviewSection.quick) < o.indexOf(OverviewSection.money) ? QuickPlacement.above : QuickPlacement.below;
    return copyWith(sectionOrder: () => o, quickPlacement: q);
  }

  /// Đổi vị trí hàng nút; nếu đã có thứ tự tuỳ chỉnh thì hoán đổi tiền ↔ nút trong thứ tự đó.
  WidgetSizeConfig withQuickPlacement(QuickPlacement q) {
    final o = sectionOrder;
    if (o == null) return copyWith(quickPlacement: q);
    final next = List<String>.of(o);
    final mi = next.indexOf(OverviewSection.money), qi = next.indexOf(OverviewSection.quick);
    final above = qi < mi;
    if (above != (q == QuickPlacement.above)) {
      next[mi] = OverviewSection.quick;
      next[qi] = OverviewSection.money;
    }
    return copyWith(quickPlacement: q, sectionOrder: () => next);
  }

  /// ID biểu tượng hiệu lực của nút [id] (null = mặc định của thao tác).
  String? buttonIcon(String id) => buttonIcons[id];

  WidgetSizeConfig withButtonIcon(String id, String? iconId) {
    final m = Map<String, String>.of(buttonIcons);
    if (iconId == null || WidgetIcons.byId(iconId) == null) {
      m.remove(id);
    } else {
      m[id] = iconId;
    }
    return copyWith(buttonIcons: m);
  }

  /// Giá trị tuỳ chọn [key] (mặc định khi chưa đặt).
  Object option(String key) => options[key] ?? WidgetOptions.byKey(key)!.defaultValue;
  bool flag(String key) => option(key) == true;

  /// Nhãn hiển thị của nút [id].
  String buttonLabel(String id) => buttonLabels[id] ?? WidgetActions.byId(id)?.label ?? id;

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
    WidgetKind? Function()? kind,
    WidgetStyle? style,
    Map<String, Object>? options,
    bool? incomeFirst,
    bool? compactMoney,
    Map<String, String>? buttonLabels,
    String? Function()? templateId,
    Map<String, String>? buttonIcons,
    String? moneyPeriod,
    List<String>? Function()? sectionOrder,
  }) => WidgetSizeConfig(
    showQuickActions: showQuickActions ?? this.showQuickActions,
    quickActionIds: quickActionIds ?? this.quickActionIds,
    quickPlacement: quickPlacement ?? this.quickPlacement,
    showMoneyBlock: showMoneyBlock ?? this.showMoneyBlock,
    showBalance: showBalance ?? this.showBalance,
    moneyMetric: moneyMetric ?? this.moneyMetric,
    tapActionBySlot: tapActionBySlot ?? this.tapActionBySlot,
    defaultAction: defaultAction != null ? defaultAction() : this.defaultAction,
    kind: kind != null ? kind() : this.kind,
    style: style ?? this.style,
    options: options ?? this.options,
    incomeFirst: incomeFirst ?? this.incomeFirst,
    compactMoney: compactMoney ?? this.compactMoney,
    buttonLabels: buttonLabels ?? this.buttonLabels,
    templateId: templateId != null ? templateId() : this.templateId,
    buttonIcons: buttonIcons ?? this.buttonIcons,
    moneyPeriod: moneyPeriod ?? this.moneyPeriod,
    sectionOrder: sectionOrder != null ? sectionOrder() : this.sectionOrder,
  );

  /// Đặt một tuỳ chọn theo loại (giá trị = mặc định → bỏ khoá để JSON gọn).
  WidgetSizeConfig withOption(String key, Object value) {
    final spec = WidgetOptions.byKey(key);
    if (spec == null || !spec.accepts(value)) return this;
    final m = Map<String, Object>.of(options);
    if (value == spec.defaultValue) {
      m.remove(key);
    } else {
      m[key] = value;
    }
    return copyWith(options: m);
  }

  WidgetSizeConfig withButtonLabel(String id, String? label) {
    final m = Map<String, String>.of(buttonLabels);
    final v = sanitizeButtonLabel(label);
    if (v == null || v == WidgetActions.byId(id)?.label) {
      m.remove(id);
    } else {
      m[id] = v;
    }
    return copyWith(buttonLabels: m);
  }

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
    if (kind != null) 'kind': kind!.id,
    if (!style.isDefault) 'style': style.toJson(),
    if (options.isNotEmpty) 'options': options,
    if (incomeFirst) 'incomeFirst': true,
    if (compactMoney) 'compactMoney': true,
    if (buttonLabels.isNotEmpty) 'buttonLabels': buttonLabels,
    if (templateId != null) 'templateId': templateId,
    // Khoá mới chỉ ghi khi khác mặc định → cấu hình cũ giữ nguyên JSON.
    if (buttonIcons.isNotEmpty) 'buttonIcons': buttonIcons,
    if (moneyPeriod != MoneyPeriod.month) 'moneyPeriod': moneyPeriod,
    if (sectionOrder != null) 'sectionOrder': sectionOrder,
  };

  /// Đọc một cỡ đã lưu. Thiếu khoá → lấy từ [base] (giữ nguyên kết quả hiển thị cũ).
  /// Profile cũ "chỉ số dư" (`moneyMetric: balance` ở cỡ vừa/lớn, chưa có `showBalance`) → showBalance=true, showMoneyBlock=false.
  factory WidgetSizeConfig.fromJson(Map<String, dynamic> j, WidgetSize size, WidgetSizeConfig base, {bool perSize = true}) {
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
    final labels = <String, String>{};
    final rawLabels = j['buttonLabels'];
    if (rawLabels is Map) {
      for (final e in rawLabels.entries) {
        final v = sanitizeButtonLabel(e.value);
        if (e.key is String && WidgetActions.byId(e.key as String) != null && v != null) labels[e.key as String] = v;
      }
    }
    final rawKind = j['kind'];
    final icons = <String, String>{};
    final rawIcons = j['buttonIcons'];
    if (rawIcons is Map) {
      for (final e in rawIcons.entries) {
        if (e.key is String && WidgetActions.byId(e.key as String) != null && WidgetIcons.byId(e.value) != null) icons[e.key as String] = e.value as String;
      }
    }
    return WidgetSizeConfig(
      showQuickActions: j['showQuickActions'] is bool ? j['showQuickActions'] as bool : base.showQuickActions,
      quickActionIds: j['quickActionIds'] is List ? WidgetActions.sanitizeIds(j['quickActionIds'] as List, max: size.maxButtons) : base.quickActionIds,
      quickPlacement: j.containsKey('quickPlacement') ? QuickPlacement.fromId(j['quickPlacement'] as String?) : base.quickPlacement,
      showMoneyBlock: showMoney,
      showBalance: size == WidgetSize.small ? false : showBalance,
      moneyMetric: metric,
      tapActionBySlot: slots,
      defaultAction: def is String && WidgetActions.byId(def) != null ? def : (j.containsKey('defaultAction') ? null : base.defaultAction),
      // Khoá phẳng cấp profile (bản trung gian) có `kind` là loại chung → không coi là loại riêng của cỡ.
      kind: perSize && rawKind is String && WidgetKind.values.any((k) => k.id == rawKind) ? WidgetKind.fromId(rawKind) : null,
      style: j.containsKey('style') ? WidgetStyle.fromJson(j['style']) : base.style,
      options: j.containsKey('options') ? WidgetOptions.sanitize(j['options']) : base.options,
      incomeFirst: j['incomeFirst'] is bool ? j['incomeFirst'] as bool : base.incomeFirst,
      compactMoney: j['compactMoney'] is bool ? j['compactMoney'] as bool : base.compactMoney,
      buttonLabels: rawLabels is Map ? labels : base.buttonLabels,
      templateId: j['templateId'] is String ? j['templateId'] as String : base.templateId,
      buttonIcons: rawIcons is Map ? icons : base.buttonIcons,
      moneyPeriod: j.containsKey('moneyPeriod') ? MoneyPeriod.of(j['moneyPeriod']) : base.moneyPeriod,
      sectionOrder: j.containsKey('sectionOrder') ? OverviewSection.sanitize(j['sectionOrder']) : base.sectionOrder,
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
    this.lockAction,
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

  /// Widget màn hình khoá (iPhone, iOS 16+): thao tác thay cho số liệu tháng. null = giao diện cũ.
  final String? lockAction;

  /// Cấu hình hiệu lực của một cỡ.
  WidgetSizeConfig sizeConfig(WidgetSize size) => sizes[size] ?? WidgetSizeConfig.legacy(kind, size, quickAction: quickAction);

  /// Loại nội dung chính của một cỡ (riêng cỡ → chung của profile).
  WidgetKind kindFor(WidgetSize size) => sizes[size]?.kind ?? kind;

  /// Đổi loại nội dung CHỈ cho [size] (cỡ khác giữ loại đang hiển thị). `kind` chung = loại của cỡ vừa (Android / danh sách).
  WidgetProfile withKind(WidgetSize size, WidgetKind k) {
    final m = materialized();
    final next = {for (final s in WidgetSize.values) s: m.sizes[s]!.copyWith(kind: () => s == size ? k : m.kindFor(s))};
    return m.copyWith(sizes: next, kind: next[WidgetSize.medium]!.kind);
  }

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
    String? Function()? lockAction,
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
    lockAction: lockAction != null ? lockAction() : this.lockAction,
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
    if (lockAction != null) 'lockAction': lockAction,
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
        sizes[s] = WidgetSizeConfig.fromJson(j, s, WidgetSizeConfig.legacy(kind, s, quickAction: quickAction), perSize: false);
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
      lockAction: WidgetActions.lockIds.contains(j['lockAction']) ? j['lockAction'] as String : null,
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
