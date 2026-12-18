import 'package:flutter/foundation.dart';

import '../core/format.dart';
import '../features/registry.dart' show HomeLayout;
import 'local_store.dart';
import 'logic.dart';
import 'lunar.dart';
import 'models.dart';
import 'post_streak.dart';
import 'weather.dart';
import 'widget_actions.dart';
import 'widget_config.dart';
import 'widget_lunar.dart';

/// Bố cục chung của widget màn hình chính (mục 0 + 5.3 của kế hoạch V3):
///   vùng chính (theo loại) + cụm số tiền (số dư + thẻ thu/chi) + hàng thao tác nhanh.
///
/// [resolveWidgetLayout] là hàm THUẦN: nhận profile nháp, cỡ, chủ đề và dữ liệu ĐÃ LỌC → danh sách vùng đã giải quyết
/// (nhãn, giá trị, giới hạn dòng, mã hành động). Bản xem trước Flutter vẽ từ kết quả này; Swift (LHTWidget.swift,
/// `ComposedLayout`) áp dụng cùng quy tắc trên widget_payload_v2 — test/widget_layout_test.dart giữ hai bên khớp nhau.

/// Văn bản khi chưa có số liệu (không bao giờ suy ra 0).
const kWidgetNotSynced = 'Chưa đồng bộ';
const kWidgetMasked = '••••••';

/// Ảnh chụp dữ liệu đã lọc cho widget / preview. null = THIẾU dữ liệu (khác số 0 thật).
@immutable
class WidgetData {
  const WidgetData({
    required this.now,
    this.monthLabel,
    this.expense,
    this.income,
    this.balance,
    this.events = const [],
    this.loveDays,
    this.coupleName,
    this.loveMilestone,
    this.weatherLabel,
    this.weatherTemp,
    this.weatherCond,
    this.streakDays,
    this.streakLongest,
    this.streakPostedToday = false,
    this.jars = const [],
    this.globalHideMoney = false,
    this.sample = false,
    this.updatedAt,
    this.lunarLabel,
    this.lunarShort,
    this.lunarPrefs = const LunarPrefs(),
  });

  final DateTime now;
  final String? monthLabel;
  final String? expense;
  final String? income;

  /// Tổng số dư — CÙNG nguồn với Tổng quan (Finance.totalBalance: tài khoản tính vào tổng, chưa lưu trữ, quy đổi tiền gốc).
  final String? balance;
  final List<(String time, String title)> events;
  final int? loveDays;
  final String? coupleName;
  final String? loveMilestone;
  final String? weatherLabel;
  final String? weatherTemp;
  final String? weatherCond;
  final int? streakDays;
  final int? streakLongest;
  final bool streakPostedToday;
  final List<({String id, String name, int pct, String saved})> jars;

  /// Cài đặt ẩn tiền toàn app (Tổng quan) — che như hideMoney của profile.
  final bool globalHideMoney;

  /// Dữ liệu minh hoạ (không bao giờ ghi vào App Group).
  final bool sample;
  final DateTime? updatedAt;

  /// Nhãn âm lịch của ngày [now] (đúng LunarCalendar.fullLabel như màn Lịch trình). null = THIẾU → ẩn dòng âm.
  final String? lunarLabel;

  /// Nhãn âm gọn (`6/11 ÂL`) cho dòng chật. null khi [lunarLabel] null.
  final String? lunarShort;

  /// Cài đặt Lịch âm của app (profile thiếu `showLunar` kế thừa showHome / showSchedule).
  final LunarPrefs lunarPrefs;

  /// Dữ liệu mẫu cho chế độ "Mẫu" của trình chỉnh sửa. [scenario]: 0 nhiều lịch, 1 trống lịch, 2 số tiền dài, 3 thiếu dữ liệu.
  factory WidgetData.sample({DateTime? now, int scenario = 0, LunarPrefs lunarPrefs = const LunarPrefs()}) {
    final n = now ?? DateTime(2026, 12, 14, 8, 30);
    final long = scenario == 2;
    final missing = scenario == 3;
    return WidgetData(
      now: n,
      sample: true,
      monthLabel: 'Tháng ${n.month}',
      expense: missing ? null : (long ? '1.234.567.890.123 ₫' : '17.552.778 ₫'),
      income: missing ? null : (long ? '987.654.321.000 ₫' : '16.329.155 ₫'),
      balance: missing ? null : (long ? '-10.000.000.000.000 ₫' : '41.746.372 ₫'),
      events: scenario == 1 || missing ? const [] : const [('09:00', 'Họp nhóm'), ('18:30', 'Tập gym'), ('20:00', 'Ăn tối'), ('21:00', 'Gọi mẹ')],
      loveDays: missing ? null : 978,
      coupleName: 'An & Bình',
      loveMilestone: '1000 ngày · còn 22 ngày',
      weatherLabel: missing ? null : 'Hà Nội',
      weatherTemp: missing ? null : '14°',
      weatherCond: missing ? null : 'Nhiều mây',
      streakDays: missing ? null : 12,
      streakLongest: missing ? null : 24,
      jars: missing ? const [] : const [(id: 'sample-jar', name: 'Mua SSD', pct: 62, saved: '3.100.000 ₫')],
      lunarLabel: missing ? null : widgetLunarLabel(n),
      lunarShort: missing ? null : widgetLunarShort(n),
      lunarPrefs: lunarPrefs,
    );
  }

  /// Dữ liệu thật đã lọc từ kho cục bộ (không gọi mạng). Tôn trọng ẩn tiền toàn app; riêng tư/ẩn tiền của profile áp dụng ở resolver.
  factory WidgetData.fromStore(LocalStore store, {DateTime? now, WeatherForecast? weather, String? weatherLabel, PostStreakState? streak}) {
    final clock = now ?? DateTime.now();
    final f = Finance(store);
    final (from, to) = f.monthRange(clock);
    final t = f.totals(f.inRange(from, to));
    final hide = HomeLayout.of(store).hideMoney;
    final today = dateOnly(clock);
    final events =
        store
            .all(E.events)
            .map(EventRec.new)
            .expand((e) => Recurrence.occurrences(e, today, today.add(const Duration(days: 1))).map((o) => (o, e.title, e.isAllDay)))
            .toList()
          ..sort((a, b) => a.$1.compareTo(b.$1));
    final love = store.all(E.loveCounters).map(LoveCounter.new).firstOrNull;
    final cur = weather?.current;
    return WidgetData(
      now: clock,
      monthLabel: 'Tháng ${Fmt.month(from)}',
      expense: f.money(t.expense),
      income: f.money(t.income),
      balance: widgetBalanceKnown(f) ? f.money(f.totalBalance) : null,
      events: [for (final e in events.take(8)) (e.$3 ? 'Cả ngày' : Fmt.time(e.$1), e.$2)],
      loveDays: love == null ? null : Love.days(love.startDate),
      coupleName: love?.partnerName,
      weatherLabel: cur == null ? null : weatherLabel,
      weatherTemp: cur?.temperature == null ? null : '${cur!.temperature!.round()}°',
      weatherCond: cur?.description,
      streakDays: streak?.currentDays,
      streakLongest: streak?.longestDays,
      streakPostedToday: streak?.postedToday ?? false,
      jars: [
        for (final j in store.all(E.savingsJars).map(Jar.new).where((j) => !j.isClosed))
          (
            id: j.id,
            name: j.name,
            pct: j.target > 0 ? ((f.jarSaved(j.id) / j.target).clamp(0.0, 1.0) * 100).round() : 0,
            saved: f.money(f.jarSaved(j.id), j.currencyCode),
          ),
      ],
      globalHideMoney: hide,
      updatedAt: clock,
      lunarLabel: widgetLunarLabel(clock),
      lunarShort: widgetLunarShort(clock),
      lunarPrefs: LunarPrefs.of(store),
    );
  }
}

/// Nhãn âm lịch đúng như màn Lịch trình (null khi ngoài phạm vi 1900–2100).
String? widgetLunarLabel(DateTime d) {
  final v = LunarCalendar.fullLabel(DateTime(d.year, d.month, d.day));
  return v.isEmpty ? null : v;
}

/// Nhãn âm gọn (`6/11 ÂL`) — null khi ngoài phạm vi.
String? widgetLunarShort(DateTime d) {
  final l = LunarCalendar.fromSolarCached(DateTime(d.year, d.month, d.day));
  return l == null ? null : widgetLunarShortOf(l);
}

/// Số dư "đã biết": có ít nhất một tài khoản tính vào tổng. Không có tài khoản → THIẾU (hiện "Chưa đồng bộ"), không phải 0.
bool widgetBalanceKnown(Finance f) => f.accounts.any((a) => a.includeInTotal && !a.isArchived);

/// Đích chạm đã giải quyết.
@immutable
class ResolvedTap {
  const ResolvedTap(this.actionId, {this.jarId});
  final String actionId;
  final String? jarId;

  WidgetAction get action => WidgetActions.byId(actionId)!;
  Uri get uri => WidgetActions.uriFor(actionId, jarId: jarId);

  @override
  bool operator ==(Object other) => other is ResolvedTap && other.actionId == actionId && other.jarId == jarId;
  @override
  int get hashCode => Object.hash(actionId, jarId);
  @override
  String toString() => 'ResolvedTap($actionId${jarId == null ? '' : ':$jarId'})';
}

/// Một giá trị tiền đã giải quyết (số dư / chi / thu).
@immutable
class ResolvedAmount {
  const ResolvedAmount({
    required this.slot,
    required this.label,
    required this.value,
    required this.a11y,
    required this.missing,
    required this.masked,
    required this.tap,
  });
  final WidgetSlot slot;
  final String label;
  final String value;
  final String a11y;
  final bool missing;
  final bool masked;
  final ResolvedTap tap;
}

/// Một vùng chạm của widget (cho chế độ "Thử chạm" và kiểm thử).
typedef ResolvedRegion = ({String region, String label, ResolvedTap tap});

@immutable
class ResolvedWidgetLayout {
  const ResolvedWidgetLayout({
    required this.kind,
    required this.size,
    required this.theme,
    required this.config,
    required this.background,
    required this.mainTap,
    required this.headline,
    required this.detail,
    required this.agenda,
    required this.mainPlaceholder,
    required this.compactMain,
    this.lunar,
    this.lunarShort,
    required this.balance,
    required this.cards,
    required this.moneyInMain,
    required this.buttons,
    required this.columns,
    required this.buttonsAbove,
    required this.builtInButtons,
    required this.hidden,
    required this.notices,
  });

  final WidgetKind kind;
  final WidgetSize size;
  final WidgetThemeId theme;
  final WidgetSizeConfig config;

  /// Đích nền (cỡ nhỏ: đích DUY NHẤT của cả khung).
  final ResolvedTap background;

  /// Đích vùng chính (= nền nếu không gán riêng).
  final ResolvedTap mainTap;
  final String headline;
  final String? detail;

  /// Dòng lịch (Tổng hợp / Lịch trình) đã cắt theo chỗ trống.
  final List<String> agenda;

  /// Trạng thái thay thế của vùng chính khi thiếu dữ liệu (thời tiết, hũ bị xoá…) — KHÔNG chặn nút.
  final String? mainPlaceholder;
  final bool compactMain;

  /// Dòng âm lịch dưới ngày dương (Tổng hợp / Lịch trình, đã bật và có dữ liệu). null = không hiện.
  final String? lunar;

  /// Nhãn âm gọn cho dòng chật (cỡ vừa nối cùng dòng ngày / dòng tháng). null khi [lunar] null.
  final String? lunarShort;

  /// Dòng số dư toàn chiều ngang (vừa/lớn) hoặc chỉ số duy nhất (nhỏ, metric = balance).
  final ResolvedAmount? balance;

  /// Thẻ chi/thu theo moneyMetric (nhỏ: tối đa 1 giá trị).
  final List<ResolvedAmount> cards;

  /// Tài chính: số dư + thu/chi LÀ nội dung chính (vẽ một lần trong vùng chính, không nhân đôi thẻ).
  final bool moneyInMain;
  final List<ResolvedTap> buttons;
  final int columns;
  final bool buttonsAbove;

  /// Nút có sẵn của màn chuyên biệt (Tài chính: Thu/Chi, Hũ lớn: Nạp tiền) — chỉ hiện khi hàng nút tắt (không vẽ hai lần).
  final bool builtInButtons;

  /// Phần phụ đã ẩn để đủ chỗ (báo ngay trong preview, không âm thầm xoá nút / cắt số).
  final List<String> hidden;
  final List<String> notices;

  int get rows => buttons.isEmpty ? 0 : (buttons.length + columns - 1) ~/ columns;

  /// Có cụm tiền (số dư hoặc thẻ) không.
  bool get hasMoney => balance != null || cards.isNotEmpty;

  /// Mọi vùng chạm thực tế (cỡ nhỏ: một vùng).
  List<ResolvedRegion> get regions {
    if (size == WidgetSize.small) return [(region: 'background', label: 'Cả widget', tap: background)];
    return [
      (region: 'background', label: 'Phần nền', tap: background),
      (region: 'main', label: 'Nội dung chính', tap: mainTap),
      if (balance != null) (region: 'balance', label: balance!.label, tap: balance!.tap),
      for (final c in cards) (region: c.slot.id, label: c.label, tap: c.tap),
      for (var i = 0; i < buttons.length; i++) (region: 'button${i + 1}', label: 'Nút ${i + 1}', tap: buttons[i]),
    ];
  }
}

/// Đích mặc định của loại widget (khớp Swift `primaryURL`).
ResolvedTap widgetKindPrimary(WidgetProfile p, WidgetSize size, {List<String> jarIds = const []}) {
  switch (p.kind) {
    case WidgetKind.overview:
      return const ResolvedTap('home');
    case WidgetKind.finance:
      return const ResolvedTap('transactions');
    case WidgetKind.schedule:
      return const ResolvedTap('schedule');
    case WidgetKind.love:
      return const ResolvedTap('love');
    case WidgetKind.weather:
      return const ResolvedTap('weather');
    case WidgetKind.streak:
      return const ResolvedTap('feed');
    case WidgetKind.jars:
      final jid = p.jarId ?? jarIds.firstOrNull;
      return jid == null || jid.isEmpty ? const ResolvedTap('jars') : ResolvedTap('jarDetail', jarId: jid);
    case WidgetKind.quickActions:
      return size == WidgetSize.small ? ResolvedTap(WidgetActions.legacyQuickAction(p.quickAction)) : const ResolvedTap('home');
  }
}

ResolvedTap _tapFor(String id, WidgetProfile p, List<String> jarIds) {
  final a = WidgetActions.byId(id)!;
  if (!a.needsJar) return ResolvedTap(id);
  final jid = p.jarId ?? jarIds.firstOrNull;
  // Hũ thiếu / bị xoá → mở danh sách hũ (không mở form với mã sai)
  return jid != null && jarIds.contains(jid) ? ResolvedTap(id, jarId: jid) : const ResolvedTap('jars');
}

const _weekdays = ['Thứ Hai', 'Thứ Ba', 'Thứ Tư', 'Thứ Năm', 'Thứ Sáu', 'Thứ Bảy', 'Chủ nhật'];

/// Giải quyết bố cục một cỡ. [isDark] chọn nền ở chế độ Tự động.
ResolvedWidgetLayout resolveWidgetLayout(WidgetProfile p, WidgetSize size, {required WidgetData data, bool isDark = false}) {
  final c = p.sizeConfig(size);
  final small = size == WidgetSize.small;
  final jarIds = [for (final j in data.jars) j.id];
  final masked = p.hideMoney || p.privacyMode || data.globalHideMoney;
  final hidden = <String>[];
  final notices = <String>[];

  final background = c.defaultAction != null ? _tapFor(c.defaultAction!, p, jarIds) : widgetKindPrimary(p, size, jarIds: jarIds);
  ResolvedTap slotTap(WidgetSlot s, ResolvedTap fallback) {
    if (small) return background;
    final id = c.tapActionBySlot[s.id];
    return id == null ? fallback : _tapFor(id, p, jarIds);
  }

  final month = data.monthLabel ?? 'Tháng ${data.now.month}';
  ResolvedAmount amount(WidgetSlot s) {
    final raw = switch (s) {
      WidgetSlot.balance => data.balance,
      WidgetSlot.expense => data.expense,
      WidgetSlot.income => data.income,
      WidgetSlot.main => null,
    };
    final label = switch (s) {
      WidgetSlot.balance => 'Số dư hiện tại',
      WidgetSlot.expense => 'Chi ${month.toLowerCase()}',
      _ => 'Thu ${month.toLowerCase()}',
    };
    final value = masked ? kWidgetMasked : (raw ?? kWidgetNotSynced);
    return ResolvedAmount(
      slot: s,
      label: label,
      value: value,
      // Trợ năng cũng bị che khi ẩn tiền / riêng tư
      a11y: masked ? '$label: đã ẩn' : (raw == null ? '$label: chưa đồng bộ' : '$label: $raw'),
      missing: raw == null,
      masked: masked,
      // Dòng số dư mặc định mở Tài khoản; Tài chính (số dư là nội dung chính, cấu hình cũ) giữ đích nền cũ.
      tap: slotTap(s, s == WidgetSlot.balance && p.kind != WidgetKind.finance ? const ResolvedTap('accounts') : background),
    );
  }

  // Cụm tiền
  ResolvedAmount? balance;
  final cards = <ResolvedAmount>[];
  if (small) {
    if (c.showMoneyBlock) {
      final m = c.moneyMetric;
      if (m == MoneyMetric.balance) {
        balance = amount(WidgetSlot.balance);
      } else {
        cards.add(amount(m == MoneyMetric.income ? WidgetSlot.income : WidgetSlot.expense));
      }
    }
  } else {
    if (c.showBalance) balance = amount(WidgetSlot.balance);
    if (c.showMoneyBlock) {
      if (c.moneyMetric != MoneyMetric.income) cards.add(amount(WidgetSlot.expense));
      if (c.moneyMetric != MoneyMetric.expense) cards.add(amount(WidgetSlot.income));
    }
  }

  // Hàng nút (lớn: 5–8 nút → 4 cột × 2 hàng)
  final buttons = [for (final id in c.visibleButtons(size)) _tapFor(id, p, jarIds)];
  final columns = buttons.isEmpty ? 0 : (buttons.length <= 4 ? buttons.length : 4);
  final hasCluster = balance != null || cards.isNotEmpty;
  final moneyInMain = p.kind == WidgetKind.finance;

  // Vùng chính
  final privacy = p.privacyMode;
  String headline;
  String? detail;
  String? placeholder;
  var agenda = <String>[];
  final eventLines = [for (final e in data.events) privacy ? '${e.$1} · Có lịch trình' : '${e.$1} · ${e.$2}'];
  final dateLine = '${_weekdays[data.now.weekday - 1]} · ${data.now.day}/${data.now.month}';
  switch (p.kind) {
    case WidgetKind.overview:
      headline = small ? '${data.now.day}/${data.now.month}' : dateLine;
      agenda = eventLines.isEmpty ? ['Hôm nay trống lịch'] : eventLines;
    case WidgetKind.finance:
      headline = 'Tài chính · $month';
    case WidgetKind.schedule:
      headline = small ? dateLine : 'Lịch hôm nay · ${data.now.day}/${data.now.month}';
      agenda = eventLines.isEmpty ? ['Không có lịch trình hôm nay'] : eventLines;
    case WidgetKind.love:
      headline = data.loveDays == null ? 'Ngày yêu' : '♥ ${data.loveDays} ngày';
      detail = privacy ? 'Bên nhau' : (data.coupleName?.isNotEmpty == true ? data.coupleName : 'Bên nhau');
      if (data.loveDays == null) placeholder = 'Chưa đặt ngày bắt đầu';
    case WidgetKind.weather:
      final label = privacy ? 'Thời tiết' : (data.weatherLabel ?? 'Thời tiết');
      headline = data.weatherTemp == null ? label : '${data.weatherTemp} · $label';
      detail = data.weatherCond;
      if (data.weatherTemp == null) placeholder = 'Chưa có thời tiết — mở LinTin để cập nhật';
    case WidgetKind.streak:
      headline = data.streakDays == null ? 'Chuỗi tin bài' : '🔥 ${data.streakDays} ngày liên tiếp';
      detail = data.streakLongest == null ? null : 'Kỷ lục ${data.streakLongest} ngày';
      if (data.streakDays == null) placeholder = 'Chưa đồng bộ chuỗi tin bài';
    case WidgetKind.jars:
      final jar = data.jars.where((j) => j.id == p.jarId).firstOrNull ?? (p.jarId == null ? data.jars.firstOrNull : null);
      if (jar == null) {
        headline = 'Hũ tiết kiệm';
        placeholder = data.jars.isEmpty ? 'Chưa có hũ tiết kiệm' : 'Hũ đã chọn không còn — chọn lại trong Cài đặt → Widget';
      } else {
        headline = privacy ? 'Hũ tiết kiệm' : 'Hũ · ${jar.name}';
        detail = masked ? 'Đã đạt ${jar.pct}% mục tiêu' : '${jar.saved} · ${jar.pct}%';
      }
    case WidgetKind.quickActions:
      headline = 'Nhập nhanh';
  }

  // Ưu tiên giữ số tiền và nút; cỡ vừa chật → ẩn thông tin phụ trước và báo ngay.
  final compact =
      size == WidgetSize.medium &&
      ((hasCluster && !moneyInMain && buttons.isNotEmpty) || (c.showMoneyBlock && c.showBalance) || (moneyInMain && buttons.isNotEmpty));
  var agendaLimit = small ? 0 : (size == WidgetSize.large ? 3 : 1);
  if (compact) {
    if (agenda.isNotEmpty) hidden.add('Lịch hẹn');
    if (detail != null) hidden.add('Dòng phụ');
    agendaLimit = 0;
    detail = null;
    notices.add('Cỡ vừa ưu tiên số tiền và phím tắt — đã ẩn ${hidden.isEmpty ? 'dòng phụ' : hidden.join(', ').toLowerCase()}. Đổi sang cỡ lớn để xem thêm.');
  } else if (size == WidgetSize.large && buttons.length > 4 && hasCluster) {
    if (agenda.length > 1) hidden.add('Lịch hẹn thứ 2–3');
    agendaLimit = 1;
    notices.add('Cỡ lớn có ${buttons.length} nút — chỉ hiện 1 lịch hẹn để đủ chỗ.');
  }
  if (small) detail = null;
  if (agenda.length > agendaLimit) {
    final extra = agenda.length - agendaLimit;
    agenda = agendaLimit == 0 ? <String>[] : [...agenda.take(agendaLimit - 1), '${agenda[agendaLimit - 1]}${extra > 0 ? ' · +$extra' : ''}'];
  }
  if (!small && c.showQuickActions && c.quickActionIds.length > size.maxButtons) {
    notices.add('Cỡ ${size.title.toLowerCase()} chỉ chứa ${size.maxButtons} nút — bớt nút hoặc đổi sang cỡ lớn.');
  }
  if (small && c.showQuickActions) {
    notices.add('Cỡ nhỏ dùng một đích chung: ${background.action.label}.');
  }

  return ResolvedWidgetLayout(
    kind: p.kind,
    size: size,
    theme: p.resolveTheme(isDark: isDark),
    config: c,
    background: background,
    mainTap: slotTap(WidgetSlot.main, background),
    headline: headline,
    detail: detail,
    agenda: agenda,
    mainPlaceholder: placeholder,
    compactMain: compact,
    lunar: widgetLunarEnabled(p, data.lunarPrefs) ? data.lunarLabel : null,
    lunarShort: widgetLunarEnabled(p, data.lunarPrefs) && data.lunarLabel != null ? data.lunarShort : null,
    balance: balance,
    cards: cards,
    moneyInMain: moneyInMain,
    buttons: buttons,
    columns: columns,
    buttonsAbove: c.quickPlacement == QuickPlacement.above,
    builtInButtons: buttons.isEmpty && !small && (p.kind == WidgetKind.finance || (p.kind == WidgetKind.jars && size == WidgetSize.large)),
    hidden: hidden,
    notices: notices,
  );
}
