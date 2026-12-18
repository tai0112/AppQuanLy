import 'package:flutter/foundation.dart';

import '../core/format.dart';
import '../features/registry.dart' show HomeLayout;
import 'local_store.dart';
import 'logic.dart';
import 'lunar.dart';
import 'models.dart';
import 'post_streak.dart';
import 'time_config.dart';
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
    this.expenseShort,
    this.incomeShort,
    this.balanceShort,
    this.net,
    this.netShort,
    this.weatherMinMax,
    this.periods = const {},
    this.disabledActions = const {},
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
  final List<({String id, String name, int pct, String saved, String? target, String? remaining})> jars;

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

  /// Số tiền rút gọn (17,6tr) — dùng khi cỡ bật "Số rút gọn". null = không có → dùng số đầy đủ.
  final String? expenseShort;
  final String? incomeShort;
  final String? balanceShort;

  /// Chênh lệch tháng = thu − chi của THÁNG (chỉ là dòng "Chênh lệch", KHÔNG phải số dư).
  final String? net;
  final String? netShort;

  /// Cao / thấp hôm nay (`16° / 13°`).
  final String? weatherMinMax;

  /// Thu/chi theo kỳ khác tháng (tuần / hôm nay / năm). Thiếu kỳ → THIẾU (hiện "Chưa đồng bộ"), không bao giờ 0.
  final Map<String, WidgetPeriodTotals> periods;

  /// Thao tác không chạy được (chức năng tắt / không có quyền) — bỏ nút, vùng chạm về đích mặc định.
  final Set<String> disabledActions;

  /// Kịch bản dữ liệu mẫu của trình chỉnh sửa (Thử nhanh tình huống — mục 5.3).
  static const sampleScenarios = ['Nhiều lịch', 'Trống lịch', 'Số tiền dài', 'Thiếu dữ liệu', '1 lịch', 'Tháng âm nhuận'];

  /// Dữ liệu mẫu cho chế độ "Mẫu" của trình chỉnh sửa. [scenario] theo [sampleScenarios]:
  /// 0 nhiều lịch, 1 trống lịch, 2 số tiền dài, 3 thiếu dữ liệu (mất mạng / chưa đồng bộ / thiếu quyền), 4 một lịch, 5 ngày trong tháng âm nhuận.
  factory WidgetData.sample({DateTime? now, int scenario = 0, LunarPrefs lunarPrefs = const LunarPrefs()}) {
    // 5: 10/8/2025 = 17/6 nhuận ÂL (năm Ất Tỵ có tháng 6 nhuận)
    final n = now ?? (scenario == 5 ? DateTime(2025, 8, 10, 8, 30) : DateTime(2026, 12, 14, 8, 30));
    final long = scenario == 2;
    final missing = scenario == 3;
    return WidgetData(
      now: n,
      sample: true,
      monthLabel: 'Tháng ${n.month}',
      expense: missing ? null : (long ? '1.234.567.890.123 ₫' : '17.552.778 ₫'),
      income: missing ? null : (long ? '987.654.321.000 ₫' : '16.329.155 ₫'),
      balance: missing ? null : (long ? '-10.000.000.000.000 ₫' : '41.746.372 ₫'),
      expenseShort: missing ? null : (long ? '1235tỷ' : '17.6tr'),
      incomeShort: missing ? null : (long ? '988tỷ' : '16.3tr'),
      balanceShort: missing ? null : (long ? '-10000tỷ' : '41.7tr'),
      net: missing ? null : (long ? '-246.913.569.123 ₫' : '-1.223.623 ₫'),
      netShort: missing ? null : (long ? '-247tỷ' : '-1.2tr'),
      weatherMinMax: missing ? null : '16° / 13°',
      events: switch (scenario) {
        1 || 3 => const [],
        4 => const [('09:00', 'Họp nhóm')],
        _ => const [('09:00', 'Họp nhóm'), ('18:30', 'Tập gym'), ('20:00', 'Ăn tối'), ('21:00', 'Gọi mẹ')],
      },
      loveDays: missing ? null : 978,
      coupleName: 'An & Bình',
      loveMilestone: '1000 ngày · còn 22 ngày',
      weatherLabel: missing ? null : 'Hà Nội',
      weatherTemp: missing ? null : '14°',
      weatherCond: missing ? null : 'Nhiều mây',
      streakDays: missing ? null : 12,
      streakLongest: missing ? null : 24,
      jars: missing ? const [] : const [(id: 'sample-jar', name: 'Mua SSD', pct: 62, saved: '3.100.000 ₫', target: '5.000.000 ₫', remaining: '1.900.000 ₫')],
      lunarLabel: missing ? null : widgetLunarLabel(n),
      lunarShort: missing ? null : widgetLunarShort(n),
      lunarPrefs: lunarPrefs,
      periods: missing
          ? const {}
          : {
              MoneyPeriod.week: WidgetPeriodTotals(
                period: MoneyPeriod.week,
                label: 'Tuần này',
                expense: long ? '312.456.789.000 ₫' : '3.420.000 ₫',
                income: long ? '120.000.000.000 ₫' : '1.250.000 ₫',
                expenseShort: long ? '312tỷ' : '3.4tr',
                incomeShort: long ? '120tỷ' : '1.3tr',
                net: long ? '-192.456.789.000 ₫' : '-2.170.000 ₫',
                netShort: long ? '-192tỷ' : '-2.2tr',
              ),
              MoneyPeriod.today: const WidgetPeriodTotals(
                period: MoneyPeriod.today,
                label: 'Hôm nay',
                expense: '185.000 ₫',
                income: '0 ₫',
                expenseShort: '185k',
                incomeShort: '0',
                net: '-185.000 ₫',
                netShort: '-185k',
              ),
              MoneyPeriod.year: WidgetPeriodTotals(
                period: MoneyPeriod.year,
                label: 'Năm ${n.year}',
                expense: long ? '9.876.543.210.000 ₫' : '198.430.000 ₫',
                income: long ? '8.765.432.100.000 ₫' : '205.900.000 ₫',
                expenseShort: long ? '9877tỷ' : '198.4tr',
                incomeShort: long ? '8765tỷ' : '205.9tr',
                net: long ? '-1.111.111.110.000 ₫' : '+7.470.000 ₫',
                netShort: long ? '-1111tỷ' : '+7.5tr',
              ),
            },
    );
  }

  /// Dữ liệu thật đã lọc từ kho cục bộ (không gọi mạng). Tôn trọng ẩn tiền toàn app; riêng tư/ẩn tiền của profile áp dụng ở resolver.
  factory WidgetData.fromStore(
    LocalStore store, {
    DateTime? now,
    WeatherForecast? weather,
    String? weatherLabel,
    PostStreakState? streak,
    Set<String> disabledActions = const {},
  }) {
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
    final today0 = weather?.daily.firstOrNull;
    final net = t.income - t.expense;
    return WidgetData(
      now: clock,
      monthLabel: 'Tháng ${Fmt.month(from)}',
      expense: f.money(t.expense),
      income: f.money(t.income),
      balance: widgetBalanceKnown(f) ? f.money(f.totalBalance) : null,
      expenseShort: Fmt.compact(t.expense),
      incomeShort: Fmt.compact(t.income),
      balanceShort: widgetBalanceKnown(f) ? Fmt.compact(f.totalBalance) : null,
      net: f.money(net, null, true),
      netShort: '${net >= 0 ? '+' : ''}${Fmt.compact(net)}',
      weatherMinMax: today0?.max != null && today0?.min != null ? '${today0!.max!.round()}° / ${today0.min!.round()}°' : null,
      events: [for (final e in events.take(12)) (e.$3 ? 'Cả ngày' : Fmt.time(e.$1), e.$2)],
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
            target: j.target > 0 ? f.money(j.target, j.currencyCode) : null,
            remaining: j.target > 0 ? f.money((j.target - f.jarSaved(j.id)).clamp(0, double.infinity), j.currencyCode) : null,
          ),
      ],
      globalHideMoney: hide,
      updatedAt: clock,
      lunarLabel: widgetLunarLabel(clock),
      lunarShort: widgetLunarShort(clock),
      lunarPrefs: LunarPrefs.of(store),
      periods: {
        for (final period in [MoneyPeriod.week, MoneyPeriod.today, MoneyPeriod.year]) period: widgetPeriodTotals(f, TimeConfig.of(store), period, clock),
      },
      disabledActions: disabledActions,
    );
  }
}

/// Thu/chi của một kỳ (đã định dạng). Giá trị null = THIẾU.
@immutable
class WidgetPeriodTotals {
  const WidgetPeriodTotals({
    required this.period,
    required this.label,
    this.from,
    this.until,
    this.expense,
    this.income,
    this.expenseShort,
    this.incomeShort,
    this.net,
    this.netShort,
  });
  final String period;

  /// Nhãn kỳ: `Tuần này`, `Hôm nay`, `Năm 2026`, `Tháng 12`.
  final String label;

  /// Khoảng kỳ [from, until) — widget kiểm tra ngày của entry còn nằm trong kỳ, quá kỳ → thiếu (không suy ra 0).
  final DateTime? from;
  final DateTime? until;
  final String? expense, income, expenseShort, incomeShort, net, netShort;

  Map<String, Object> toJson(String Function(DateTime) day, {required bool hide}) {
    String h(String? v) => hide ? kWidgetMasked : (v ?? '');
    return {
      'label': label,
      if (from != null) 'from': day(from!),
      if (until != null) 'until': day(until!),
      'expense': h(expense),
      'income': h(income),
      'expenseShort': h(expenseShort),
      'incomeShort': h(incomeShort),
      'net': h(net),
      'netShort': h(netShort),
    };
  }
}

/// Khoảng [from, until) của kỳ chứa [now] — CÙNG quy ước với Tổng quan: tháng tài chính (ngày bắt đầu cấu hình),
/// tuần theo ngày đầu tuần cấu hình, năm dương lịch, hôm nay = ngày địa phương. Cộng ngày theo lịch (không cộng giờ cố định).
(DateTime, DateTime) widgetPeriodRange(String period, Finance f, TimeConfig tc, DateTime now) {
  final d = dateOnly(now);
  switch (period) {
    case MoneyPeriod.week:
      final ws = tc.weekStart(d);
      return (ws, DateTime(ws.year, ws.month, ws.day + 7));
    case MoneyPeriod.today:
      return (d, DateTime(d.year, d.month, d.day + 1));
    case MoneyPeriod.year:
      return (DateTime(d.year), DateTime(d.year + 1));
    default:
      return f.monthRange(now);
  }
}

/// Thu/chi của kỳ từ Finance.totalsIn (cùng nguồn, cùng quy đổi tiền gốc với Tổng quan).
WidgetPeriodTotals widgetPeriodTotals(Finance f, TimeConfig tc, String period, DateTime now) {
  final (from, until) = widgetPeriodRange(period, f, tc, now);
  final t = f.totalsIn(from, until);
  final net = t.income - t.expense;
  return WidgetPeriodTotals(
    period: period,
    label: switch (period) {
      MoneyPeriod.week => 'Tuần này',
      MoneyPeriod.today => 'Hôm nay',
      MoneyPeriod.year => 'Năm ${from.year}',
      _ => 'Tháng ${Fmt.month(from)}',
    },
    from: from,
    until: until,
    expense: f.money(t.expense),
    income: f.money(t.income),
    expenseShort: Fmt.compact(t.expense),
    incomeShort: Fmt.compact(t.income),
    net: f.money(net, null, true),
    netShort: '${net >= 0 ? '+' : ''}${Fmt.compact(net)}',
  );
}

/// Khối dọc của Tổng hợp theo [order] ([OverviewSection]): `date` mang theo huy hiệu thời tiết / ngày yêu đứng NGAY sau nó;
/// thời tiết / ngày yêu ở chỗ khác thành dòng riêng. Khớp Swift `overviewBlocks`.
List<({String id, List<String> badges})> widgetOverviewBlocks(List<String> order) {
  final out = <({String id, List<String> badges})>[];
  for (var i = 0; i < order.length; i++) {
    final id = order[i];
    if (id == OverviewSection.date) {
      final badges = <String>[];
      var j = i + 1;
      while (j < order.length && (order[j] == OverviewSection.weather || order[j] == OverviewSection.love)) {
        badges.add(order[j]);
        j++;
      }
      out.add((id: id, badges: badges));
      i = j - 1;
    } else {
      out.add((id: id, badges: const []));
    }
  }
  return out;
}

/// Vị trí khoảng trống co giãn: trước dãy cuối chỉ gồm cụm tiền / hàng nút (không có → cuối). Khớp Swift `overviewSpacerAt`.
int widgetOverviewSpacerAt(List<({String id, List<String> badges})> blocks) {
  var k = blocks.length;
  while (k > 0 && (blocks[k - 1].id == OverviewSection.money || blocks[k - 1].id == OverviewSection.quick)) {
    k--;
  }
  return k;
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
    required this.builtIns,
    required this.hidden,
    required this.notices,
    this.extras = const [],
    this.subTaps = const {},
    this.showProgress = false,
    this.showChart = false,
    this.showButtonLabels = true,
    this.style = const WidgetStyle(),
    this.sections = OverviewSection.all,
    this.customOrder = false,
    this.periodLabel,
  });

  /// Loại nội dung chính CỦA CỠ NÀY (mỗi cỡ chọn riêng được).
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

  /// Thẻ chi/thu theo moneyMetric (nhỏ: tối đa 1 giá trị), đã theo thứ tự (Đổi vị trí thu/chi).
  final List<ResolvedAmount> cards;

  /// Tài chính: số dư + thu/chi LÀ nội dung chính (vẽ một lần trong vùng chính, không nhân đôi thẻ).
  final bool moneyInMain;
  final List<ResolvedTap> buttons;
  final int columns;
  final bool buttonsAbove;

  /// Nút có sẵn của màn chuyên biệt (Tài chính: Thu/Chi, Hũ lớn: Nạp tiền, Chuỗi: Soạn bài) — chỉ hiện khi hàng nút tắt
  /// (không vẽ hai lần).
  final List<ResolvedTap> builtIns;

  /// Phần phụ đã ẩn để đủ chỗ (báo ngay trong preview, không âm thầm xoá nút / cắt số).
  final List<String> hidden;
  final List<String> notices;

  /// Dòng phụ theo tuỳ chọn của loại (mốc ngày yêu, kỷ lục, mục tiêu hũ, chênh lệch tháng…), đã cắt theo cỡ.
  final List<String> extras;

  /// Đích của vùng con trong vùng chính (ngày, thời tiết, ngày yêu, lịch hẹn) — thiếu khoá → theo vùng chính.
  final Map<WidgetSlot, ResolvedTap> subTaps;

  /// Hũ: thanh tiến độ. Tài chính: biểu đồ. Thao tác nhanh: nhãn dưới biểu tượng.
  final bool showProgress;
  final bool showChart;
  final bool showButtonLabels;
  final WidgetStyle style;

  /// Thứ tự nhóm của Tổng hợp (vừa/lớn) — [customOrder] = khác mặc định (vẽ theo [widgetOverviewBlocks]).
  final List<String> sections;
  final bool customOrder;

  /// Nhãn kỳ của thẻ thu/chi (`Tháng 12`, `Tuần này`, `Hôm nay`, `Năm 2026`).
  final String? periodLabel;

  bool get builtInButtons => builtIns.isNotEmpty;

  int get rows => buttons.isEmpty ? 0 : (buttons.length + columns - 1) ~/ columns;

  /// Có cụm tiền (số dư hoặc thẻ) không.
  bool get hasMoney => balance != null || cards.isNotEmpty;

  /// Nhãn nút thứ [i] (nhãn ngắn tuỳ chỉnh hoặc nhãn mặc định).
  String buttonLabel(int i) => config.buttonLabel(buttons[i].actionId);

  /// Biểu tượng tuỳ chỉnh của nút thứ [i] (ID trong WidgetIcons; null = mặc định của thao tác).
  String? buttonIcon(int i) => config.buttonIcon(buttons[i].actionId);

  /// Mọi vùng chạm thực tế (cỡ nhỏ: một vùng).
  List<ResolvedRegion> get regions {
    if (size == WidgetSize.small) return [(region: 'background', label: 'Cả widget', tap: background)];
    return [
      (region: 'background', label: 'Phần nền', tap: background),
      (region: 'main', label: 'Nội dung chính', tap: mainTap),
      for (final e in subTaps.entries) (region: e.key.id, label: e.key.label, tap: e.value),
      if (balance != null) (region: 'balance', label: balance!.label, tap: balance!.tap),
      for (final c in cards) (region: c.slot.id, label: c.label, tap: c.tap),
      for (var i = 0; i < buttons.length; i++) (region: 'button${i + 1}', label: 'Nút ${i + 1}', tap: buttons[i]),
      for (final b in builtIns) (region: 'builtin-${b.actionId}', label: b.action.label, tap: b),
    ];
  }
}

/// Vùng con có thể gán đích riêng của một loại ở cỡ vừa/lớn (khớp Swift `subSlots`).
List<WidgetSlot> widgetSubSlots(WidgetKind kind) => switch (kind) {
  WidgetKind.overview => const [WidgetSlot.date, WidgetSlot.weather, WidgetSlot.love, WidgetSlot.agenda],
  WidgetKind.schedule => const [WidgetSlot.date, WidgetSlot.agenda],
  _ => const [],
};

/// Đích mặc định của loại widget (khớp Swift `primaryURL`). [kind] = loại của cỡ (thiếu → loại chung).
ResolvedTap widgetKindPrimary(WidgetProfile p, WidgetSize size, {List<String> jarIds = const [], WidgetKind? kind}) {
  switch (kind ?? p.kindFor(size)) {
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

/// Phút trong ngày của nhãn giờ `HH:mm` (null = "Cả ngày" / không rõ).
int? _minutes(String time) {
  final m = RegExp(r'^(\d{1,2}):(\d{2})').firstMatch(time);
  return m == null ? null : int.parse(m.group(1)!) * 60 + int.parse(m.group(2)!);
}

/// Giải quyết bố cục một cỡ. [isDark] chọn nền ở chế độ Tự động.
ResolvedWidgetLayout resolveWidgetLayout(WidgetProfile p, WidgetSize size, {required WidgetData data, bool isDark = false}) {
  final c = p.sizeConfig(size);
  final kind = p.kindFor(size);
  final small = size == WidgetSize.small;
  final large = size == WidgetSize.large;
  final jarIds = [for (final j in data.jars) j.id];
  final masked = p.hideMoney || p.privacyMode || data.globalHideMoney;
  final hidden = <String>[];
  final notices = <String>[];
  bool flag(String key) => c.flag(key);
  final disabled = data.disabledActions;

  /// Đích của thao tác [id]; null khi chức năng tắt / không có quyền (kể cả đích thay thế "Danh sách hũ").
  ResolvedTap? tryTap(String id) {
    if (disabled.contains(id) || WidgetActions.byId(id) == null) return null;
    final t = _tapFor(id, p, jarIds);
    return disabled.contains(t.actionId) ? null : t;
  }

  var primary = widgetKindPrimary(p, size, jarIds: jarIds, kind: kind);
  if (disabled.contains(primary.actionId)) primary = const ResolvedTap('home'); // chức năng của loại bị tắt → Tổng quan
  final background = (c.defaultAction == null ? null : tryTap(c.defaultAction!)) ?? primary;
  ResolvedTap slotTap(WidgetSlot s, ResolvedTap fallback) {
    if (small) return background;
    final id = c.tapActionBySlot[s.id];
    return (id == null ? null : tryTap(id)) ?? fallback;
  }

  final month = data.monthLabel ?? 'Tháng ${data.now.month}';
  // Kỳ thu/chi: tháng giữ nguyên số liệu & nhãn cũ; kỳ khác đọc data.periods (thiếu → "Chưa đồng bộ", không suy ra 0).
  final period = c.moneyPeriod;
  final pt = period == MoneyPeriod.month ? null : data.periods[period];
  final periodLabel = period == MoneyPeriod.month ? month : (pt?.label ?? MoneyPeriod.label(period));
  ResolvedAmount amount(WidgetSlot s) {
    final monthly = period == MoneyPeriod.month;
    final (raw, short) = switch (s) {
      WidgetSlot.balance => (data.balance, data.balanceShort),
      WidgetSlot.expense => monthly ? (data.expense, data.expenseShort) : (pt?.expense, pt?.expenseShort),
      WidgetSlot.income => monthly ? (data.income, data.incomeShort) : (pt?.income, pt?.incomeShort),
      _ => (null, null),
    };
    final label = switch (s) {
      WidgetSlot.balance => 'Số dư hiện tại',
      WidgetSlot.expense => 'Chi ${periodLabel.toLowerCase()}',
      _ => 'Thu ${periodLabel.toLowerCase()}',
    };
    final shown = c.compactMoney && short != null ? short : raw;
    final value = masked ? kWidgetMasked : (shown ?? kWidgetNotSynced);
    return ResolvedAmount(
      slot: s,
      label: label,
      value: value,
      // Trợ năng đọc số đầy đủ; cũng bị che khi ẩn tiền / riêng tư
      a11y: masked ? '$label: đã ẩn' : (raw == null ? '$label: chưa đồng bộ' : '$label: $raw'),
      missing: raw == null,
      masked: masked,
      // Dòng số dư mặc định mở Tài khoản; Tài chính (số dư là nội dung chính, cấu hình cũ) giữ đích nền cũ.
      tap: slotTap(s, s == WidgetSlot.balance && kind != WidgetKind.finance ? (tryTap('accounts') ?? background) : background),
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
      if (c.incomeFirst && cards.length == 2) cards.insert(0, cards.removeLast());
    }
  }

  // Hàng nút (lớn: 5–8 nút → 4 cột × 2 hàng). Thao tác nhanh: kiểu xếp Một hàng / Lưới.
  final wanted = c.visibleButtons(size);
  final buttons = [for (final id in wanted) ?tryTap(id)];
  if (buttons.length < wanted.length) {
    notices.add('Đã ẩn ${wanted.length - buttons.length} nút vì chức năng đang tắt hoặc không có quyền.');
  }
  var columns = buttons.isEmpty ? 0 : (buttons.length <= 4 ? buttons.length : 4);
  final hasCluster = balance != null || cards.isNotEmpty;
  // Khớp Swift: Thao tác nhanh lớn ≤ 4 nút lấp khung → lưới 2 cột ("Tự động" như mẫu cũ); "Lưới" → 2 cột; "Một hàng" → 1 hàng.
  if (kind == WidgetKind.quickActions && large && buttons.length <= 4) {
    final quickLayout = c.option('quick.layout');
    if (quickLayout == 'grid' && buttons.length > 2) {
      columns = 2;
    } else if (quickLayout == 'auto' && !hasCluster) {
      columns = buttons.length < 2 ? buttons.length : 2;
    }
  }
  final moneyInMain = kind == WidgetKind.finance;

  // Vùng chính
  final privacy = p.privacyMode;
  String headline;
  String? detail;
  String? placeholder;
  final extras = <String>[];
  var agenda = <String>[];
  var events = data.events;
  if (kind == WidgetKind.schedule) {
    final nowMin = data.now.hour * 60 + data.now.minute;
    bool past((String, String) e) => (_minutes(e.$1) ?? 24 * 60) < nowMin;
    if (flag('schedule.hidePast')) events = events.where((e) => !past(e)).toList();
    if (flag('schedule.upcoming')) events = [...events.where((e) => !past(e)), ...events.where(past)];
  }
  final showTime = kind != WidgetKind.schedule || flag('schedule.time');
  final showTitle = !privacy && (kind != WidgetKind.schedule || flag('schedule.titles'));
  final eventLines = [
    for (final e in events) [if (showTime) e.$1, showTitle ? e.$2 : 'Có lịch trình'].join(' · '),
  ];
  final dateLine = '${_weekdays[data.now.weekday - 1]} · ${data.now.day}/${data.now.month}';
  switch (kind) {
    case WidgetKind.overview:
      headline = small ? '${data.now.day}/${data.now.month}' : dateLine;
      if (flag('overview.agenda')) agenda = eventLines.isEmpty ? ['Hôm nay trống lịch'] : eventLines;
    case WidgetKind.finance:
      headline = 'Tài chính · $periodLabel';
      if (!small && flag('finance.net')) {
        final (net, netShort) = period == MoneyPeriod.month ? (data.net, data.netShort) : (pt?.net, pt?.netShort);
        final what = period == MoneyPeriod.month ? 'tháng' : periodLabel.toLowerCase();
        extras.add('Chênh lệch $what: ${masked ? kWidgetMasked : ((c.compactMoney ? netShort : null) ?? net ?? kWidgetNotSynced)}');
      }
    case WidgetKind.schedule:
      headline = small ? dateLine : 'Lịch hôm nay · ${data.now.day}/${data.now.month}';
      agenda = eventLines.isEmpty ? ['Không có lịch trình hôm nay'] : eventLines;
    case WidgetKind.love:
      headline = data.loveDays == null ? 'Ngày yêu' : '♥ ${data.loveDays} ngày';
      detail = privacy || !flag('love.name') ? 'Bên nhau' : (data.coupleName?.isNotEmpty == true ? data.coupleName : 'Bên nhau');
      if (large && flag('love.milestone') && data.loveMilestone != null) extras.add(data.loveMilestone!);
      if (data.loveDays == null) placeholder = 'Chưa đặt ngày bắt đầu';
    case WidgetKind.weather:
      final label = privacy ? 'Thời tiết' : (data.weatherLabel ?? 'Thời tiết');
      headline = data.weatherTemp == null || !flag('weather.temp') ? label : '${data.weatherTemp} · $label';
      final parts = [
        if (flag('weather.cond') && data.weatherCond != null) data.weatherCond!,
        if (flag('weather.minMax') && data.weatherMinMax != null) data.weatherMinMax!,
      ];
      detail = parts.isEmpty ? null : parts.join(' · ');
      if (data.weatherTemp == null) placeholder = 'Chưa có thời tiết — mở LinTin để cập nhật';
    case WidgetKind.streak:
      headline = data.streakDays == null ? 'Chuỗi tin bài' : '🔥 ${data.streakDays} ngày liên tiếp';
      detail = data.streakLongest == null || !flag('streak.longest') ? null : 'Kỷ lục ${data.streakLongest} ngày';
      if (!small && flag('streak.today') && data.streakDays != null) extras.add(data.streakPostedToday ? '✓ Đã đăng hôm nay' : '• Hôm nay chưa đăng');
      if (data.streakDays == null) placeholder = 'Chưa đồng bộ chuỗi tin bài';
    case WidgetKind.jars:
      final jar = data.jars.where((j) => j.id == p.jarId).firstOrNull ?? (p.jarId == null ? data.jars.firstOrNull : null);
      if (jar == null) {
        headline = 'Hũ tiết kiệm';
        placeholder = data.jars.isEmpty ? 'Chưa có hũ tiết kiệm' : 'Hũ đã chọn không còn — chọn lại trong Cài đặt → Widget';
      } else {
        headline = privacy ? 'Hũ tiết kiệm' : 'Hũ · ${jar.name}';
        detail = masked ? 'Đã đạt ${jar.pct}% mục tiêu' : '${jar.saved} · ${jar.pct}%';
        if (!small && flag('jars.target') && jar.target != null) extras.add('Mục tiêu ${masked ? kWidgetMasked : jar.target}');
        if (!small && flag('jars.remaining') && jar.remaining != null) extras.add('Còn thiếu ${masked ? kWidgetMasked : jar.remaining}');
      }
    case WidgetKind.quickActions:
      headline = 'Nhập nhanh';
  }

  // Ưu tiên giữ số tiền và nút; cỡ vừa chật → ẩn thông tin phụ trước và báo ngay.
  final compact =
      size == WidgetSize.medium &&
      ((hasCluster && !moneyInMain && buttons.isNotEmpty) || (c.showMoneyBlock && c.showBalance) || (moneyInMain && buttons.isNotEmpty));
  var agendaLimit = small ? 0 : (large ? (kind == WidgetKind.schedule ? int.parse(c.option('schedule.lines') as String) : 3) : 1);
  var extraLimit = small ? 0 : (large ? 3 : 1);
  if (compact) {
    if (agenda.isNotEmpty) hidden.add('Lịch hẹn');
    if (detail != null || extras.isNotEmpty) hidden.add('Dòng phụ');
    agendaLimit = 0;
    extraLimit = 0;
    detail = null;
    notices.add('Cỡ vừa ưu tiên số tiền và phím tắt — đã ẩn ${hidden.isEmpty ? 'dòng phụ' : hidden.join(', ').toLowerCase()}. Đổi sang cỡ lớn để xem thêm.');
  } else if (large && buttons.length > 4 && hasCluster) {
    if (agenda.length > 1) hidden.add('Lịch hẹn thứ 2–${agendaLimit.clamp(2, 5)}');
    agendaLimit = 1;
    extraLimit = 1;
    notices.add('Cỡ lớn có ${buttons.length} nút — chỉ hiện 1 lịch hẹn để đủ chỗ.');
  }
  if (small) detail = null;
  if (agenda.length > agendaLimit) {
    final extra = agenda.length - agendaLimit;
    agenda = agendaLimit == 0 ? <String>[] : [...agenda.take(agendaLimit - 1), '${agenda[agendaLimit - 1]}${extra > 0 ? ' · +$extra' : ''}'];
  }
  final shownExtras = extras.take(extraLimit).toList();
  if (!small && c.showQuickActions && c.quickActionIds.length > size.maxButtons) {
    notices.add('Cỡ ${size.title.toLowerCase()} chỉ chứa ${size.maxButtons} nút — bớt nút hoặc đổi sang cỡ lớn.');
  }
  if (small && c.showQuickActions) {
    notices.add('Cỡ nhỏ dùng một đích chung: ${background.action.label}.');
  }

  // Nút có sẵn của mẫu chuyên biệt — chỉ khi hàng nút tắt (không vẽ hai lần)
  final builtIns = <ResolvedTap>[];
  if (buttons.isEmpty && !small) {
    if (kind == WidgetKind.finance) builtIns.addAll([?tryTap('income'), ?tryTap('expense')]);
    if (kind == WidgetKind.jars && large && flag('jars.deposit') && placeholder == null) builtIns.addAll([?tryTap('jarDeposit')]);
    if (kind == WidgetKind.streak && flag('streak.compose')) builtIns.addAll([?tryTap('compose')]);
  }

  final mainTap = slotTap(WidgetSlot.main, background);
  final lunarOn = widgetLunarEnabled(p, data.lunarPrefs, kind: kind);
  // Vùng con của vùng chính (vừa/lớn): chỉ khi phần đó thật sự hiện.
  final subTaps = <WidgetSlot, ResolvedTap>{};
  if (!small) {
    for (final s in widgetSubSlots(kind)) {
      final visible = switch (s) {
        WidgetSlot.weather => p.showWeatherOnOverview && data.weatherTemp != null,
        WidgetSlot.love => p.showLoveOnOverview && data.loveDays != null,
        WidgetSlot.agenda => agenda.isNotEmpty && placeholder == null,
        _ => true,
      };
      if (visible) subTaps[s] = slotTap(s, mainTap);
    }
  }

  return ResolvedWidgetLayout(
    kind: kind,
    size: size,
    theme: p.resolveTheme(isDark: isDark),
    config: c,
    background: background,
    mainTap: mainTap,
    headline: headline,
    detail: detail,
    agenda: agenda,
    mainPlaceholder: placeholder,
    compactMain: compact,
    lunar: lunarOn ? data.lunarLabel : null,
    lunarShort: lunarOn && data.lunarLabel != null ? data.lunarShort : null,
    balance: balance,
    cards: cards,
    moneyInMain: moneyInMain,
    buttons: buttons,
    columns: columns,
    buttonsAbove: c.quickPlacement == QuickPlacement.above,
    builtIns: builtIns,
    hidden: hidden,
    notices: notices,
    extras: shownExtras,
    subTaps: subTaps,
    showProgress: kind == WidgetKind.jars && flag('jars.progress'),
    showChart: kind == WidgetKind.finance && large && flag('finance.chart'),
    showButtonLabels: kind != WidgetKind.quickActions || flag('quick.labels'),
    style: c.style,
    sections: kind == WidgetKind.overview && !small ? c.effectiveSectionOrder : OverviewSection.all,
    customOrder: kind == WidgetKind.overview && !small && c.customSectionOrder,
    periodLabel: periodLabel,
  );
}
