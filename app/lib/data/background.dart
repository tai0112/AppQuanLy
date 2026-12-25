import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:home_widget/home_widget.dart';

import '../core/format.dart';
import '../features/registry.dart';
import '../providers.dart';
import 'local_store.dart';
import 'important_dates.dart';
import 'logic.dart';
import 'lunar.dart';
import 'models.dart';
import 'net_worth_snapshotter.dart';
import 'notify_intent.dart';
import 'notify_prefs.dart';
import 'post_streak.dart';
import 'quick_entry/quick_prefs.dart';
import 'reminder_coordinator.dart';
import 'time_config.dart';
import 'weather.dart';
import 'widget_config.dart';
import 'widget_actions.dart';
import 'widget_layout.dart' show widgetBalanceKnown, widgetPeriodTotals;
import 'widget_lunar.dart';

/// Việc chạy nền khi app mở:
///  - Nhận sự kiện realtime → hiện thông báo, kích hoạt đồng bộ
///  - Lên lịch thông báo local (lịch trình, mốc ngày yêu, kỳ kinh)
///  - Cập nhật widget màn hình chính (iOS/Android)
void startBackgroundTasks(Services s) {
  s.realtime.events.listen((e) {
    switch (e.method) {
      case 'Notification':
        s.notifier.show(e.data['title'] as String? ?? 'Thông báo', e.data['body'] as String? ?? '', kind: NotifyKind.social);
      case 'MessageReceived':
        // Tin nhắn của người khác, không phải phòng đang mở → báo + âm thanh "Tin nhắn"
        final n = chatNoticeFor(e.data, me: s.session.userId, activeConversation: s.notifier.activeConversation, shown: _shownMessages);
        if (n != null) s.notifier.show('Tin nhắn mới', n.body, kind: NotifyKind.chat, id: n.id, payload: n.payload);
      case 'SyncHint':
        s.sync.schedule(const Duration(milliseconds: 300));
    }
  });

  // Nhắc: một bộ điều phối duy nhất (diff lịch chờ, không cancelAll mỗi lần lưu), chỉ theo dõi bảng liên quan.
  // Web không hẹn được thông báo hệ thống → bộ điều phối giữ một hẹn giờ tới mốc kế tiếp khi tab đang mở.
  final reminders = ReminderCoordinator(
    store: s.store,
    port: s.notifier,
    owner: () => s.session.userId,
    prefs: () => NotifyPrefs.of(s.store),
    onWebDue: (c) => s.notifier.show(c.title, c.body, kind: c.kind, inApp: true, payload: c.payload),
    fetchConfig: () => s.api.get<Map<String, dynamic>>('/reminders/config'),
  )..start();
  s.session.addListener(reminders.onSessionChanged);

  Timer? debounce;
  var lastUserId = s.session.userId;
  void refresh({bool immediate = false}) {
    debounce?.cancel();
    final epoch = ++_widgetEpoch;
    if (immediate) {
      unawaited(_updateHomeWidget(s, epoch));
    } else {
      debounce = Timer(const Duration(seconds: 3), () => _updateHomeWidget(s, epoch));
    }
  }

  s.store.addListener(() => refresh());
  // Cài đặt Lịch âm lưu bằng setMeta (không báo store) → widget kế thừa showHome/showSchedule cần làm mới riêng.
  LunarPrefs.addListener((store, _) {
    if (identical(store, s.store)) refresh(immediate: true);
  });
  s.session.addListener(() {
    final uid = s.session.userId;
    if (uid != lastUserId) {
      lastUserId = uid;
      refresh(immediate: true);
    }
  });
  s.notifier.requestPermission().then((_) => reminders.request(delay: Duration.zero));
  refresh();
  // Mốc tài sản ròng hôm nay (ghi ở nền, gộp thay đổi, tối đa 10 phút / lần)
  NetWorthSnapshotter(s).start();
}

/// Ngày quan trọng cho widget: "tiêu đề|chế độ|ngày gốc|ngày1,ngày2,ngày3" (3 lần tới để widget tự đếm đúng qua nửa đêm
/// khi app chưa mở lại). Rỗng = không có. Chọn: ngày người dùng chọn cho widget → ghim → gần nhất.
String _widgetImportant(Services s, DateTime today, String Function(DateTime) day) {
  final prefs = ImportantPrefs.of(s.store);
  final list = ImportantDates.list(s.store, today, pinned: prefs.pinned).where((x) => x.$2.upcoming || x.$2.mode == CountdownMode.up).toList();
  final pick = list.where((x) => x.$1.id == prefs.widgetEventId).firstOrNull ?? list.firstOrNull;
  if (pick == null) return '';
  final e = pick.$1;
  final next = ImportantDates.forward(e, today).take(3).map(day).join(',');
  final title = prefs.privateWidget ? 'Ngày quan trọng' : e.title.replaceAll(RegExp(r'[|\n]'), ' ');
  return '$title|${e.countdownMode}|${day(ImportantDates.origin(e))}|$next';
}

final _shownMessages = <String>{};

/// Đánh dấu messageId đã hiển thị thông báo (chống trùng giữa SignalR và FCM trên cùng thiết bị).
bool tryClaimMessageNotice(String? messageId) {
  if (messageId == null || messageId.isEmpty) return true;
  if (!_shownMessages.add(messageId)) return false;
  if (_shownMessages.length > 300) _shownMessages.remove(_shownMessages.first);
  return true;
}

/// Thông báo cho một tin nhắn realtime, hoặc null nếu không cần báo: tin của chính mình, phòng đang mở,
/// hoặc tin đã báo rồi (realtime gửi lại khi kết nối lại). Payload chỉ chứa mã — không chứa nội dung tin.
({String body, int? id, String? payload})? chatNoticeFor(Map data, {required String? me, required String? activeConversation, required Set<String> shown}) {
  final cid = data['conversationId'] as String?;
  final mid = data['id'] as String?;
  if (data['senderId'] == me || cid == activeConversation) return null;
  if (mid != null && !shown.add(mid)) return null;
  if (shown.length > 300) shown.remove(shown.first);
  return (
    body: data['type'] == 2 ? 'Đã gửi một ảnh' : (data['content'] as String? ?? ''),
    // Một thông báo / phòng (tin mới của cùng phòng thay tin cũ, không đè phòng khác)
    id: cid == null ? null : chatNotificationId(cid),
    payload: cid == null ? null : ChatIntent(cid, messageId: mid, recipientUserId: me).encode(),
  );
}

/// Mã thông báo cố định theo phòng (dải 200000–299999, không trùng nhắc lịch / thông báo khác).
int chatNotificationId(String conversationId) {
  var h = 0;
  for (final c in conversationId.codeUnits) {
    h = (h * 31 + c) & 0x7fffffff;
  }
  return 200000 + h % 100000;
}

int _widgetEpoch = 0;

/// Bộ nhớ tạm trong RAM cho Thời tiết và Chuỗi tin bài để widget đọc dữ liệu thật đã tải (không tự gọi API).
class WidgetRuntimeCache {
  static WeatherForecast? weather;
  static String? weatherLabel;
  static PostStreakState? streak;
}

/// Dữ liệu chuẩn bị ghi xuống Home Widget (tách hàm thuần để dễ kiểm thử trên mọi nền tảng).
///
/// ── Hợp đồng khoá cho widget Android (LHTWidgetProvider.kt đọc các khoá V3 dưới đây; KHÔNG đổi tên / xoá khoá đã phát hành) ──
/// `widget_payload_v2` (JSON):
///   v=2, profileSchema=3, updatedAt, expiresAt, loggedIn, globalHideMoney, defaultProfileId
///   profiles[]: id, name, kind (loại chung = loại cỡ vừa), themeMode, theme, lightTheme, darkTheme, hideMoney, privacyMode,
///     jarId?, quickAction (cỡ nhỏ cũ), showWeatherOnOverview, showLoveOnOverview, showLunar? (thiếu = kế thừa lunar.showHome/showSchedule)
///     schemaVersion?, sizes? { small|medium|large: {
///       kind?            loại riêng của cỡ (thiếu → profiles[].kind)
///       showQuickActions, quickActionIds[] (ID WidgetActions, vừa ≤ 4, lớn ≤ 8), quickPlacement below|above,
///       showMoneyBlock, showBalance, moneyMetric (vừa/lớn both|expense|income; nhỏ expense|income|balance),
///       incomeFirst?, compactMoney?, buttonLabels? {id: nhãn ≤ 12 ký tự},
///       tapActionBySlot { main|balance|expense|income|date|weather|love|agenda: ID } (thiếu → mặc định vùng),
///       defaultAction? (đích nền / đích duy nhất cỡ nhỏ), templateId?,
///       style? { font small|normal|large, density compact|normal|roomy, accent? mint|coral|gold|sky|rose|violet, overlay? 0–60 (%) },
///       options? { "loại.trường": bool|chuỗi } — danh mục & mặc định: WidgetOptions.all (lib/data/widget_config.dart)
///       buttonIcons? {id thao tác: id biểu tượng WidgetIcons} (Android: vector `lht_wi_<id>`, thiếu → biểu tượng mặc định `lht_wa_<thao tác>`),
///       moneyPeriod? month|week|today|year (thiếu = month; kỳ khác đọc `periods.<kỳ>`),
///       sectionOrder? [date|weather|love|agenda|money|quick] thứ tự nhóm Tổng hợp vừa/lớn (thiếu = mặc định theo quickPlacement)
///     } }  — thiếu `sizes` / thiếu cỡ = cấu hình cũ (WidgetSizeConfig.legacy), giữ nguyên giao diện & đích cũ.
///   lockDisabledActions[] như disabledActions[] nhưng cho widget màn hình khoá (iOS; thiếu = dùng disabledActions)
///   disabledActions[] ID thao tác có chức năng tắt / không có quyền → bỏ nút, vùng chạm gán nó về đích mặc định (thiếu = không có)
///   periods { week|today|year: { label, from, until (yyyy-MM-dd, until không gồm), expense, income, expenseShort, incomeShort,
///     net, netShort } } — ngày hiện tại ngoài [from, until) hoặc thiếu kỳ → "Chưa đồng bộ" (không suy ra 0)
///   Biểu đồ Android (WidgetCharts.kt, cùng dữ liệu Swift): finance.balanceTrend → đường số dư (cỡ nhỏ), finance.daily7 [{iso,label,amount}]
///     → cột chi 7 ngày (cỡ lớn, ẩn khi iso cuối ≠ hôm nay), jars[].pct → thanh tiến độ; che tiền / riêng tư → không vẽ biểu đồ tiền.
///   overview / finance: monthLabel, monthEnd, monthExpense, monthIncome, totalBalance, balanceKnown,
///     monthExpenseShort, monthIncomeShort, totalBalanceShort, monthNet, monthNetShort (đã che khi globalHideMoney), daily7, balanceTrend
///   schedule { todayIso, month, year, monthEventDays[], events "yyyy-MM-dd|HH:mm|tiêu đề\n…" }, love {…}, weather {…|null}, streak {…|null},
///   jars[] { id, name, saved, savedText, target, targetText, remainingText, pct, pctInt, hasTarget }, lunar { v, from, days, showHome, showSchedule, byDate }
/// URI chạm: WidgetActions.uriFor (`lhtmoney://…?homeWidget`) trên cả iOS và Android (Kotlin `WidgetActionCodes.uriFor`);
/// URI cũ `lhtmoney://app/…` vẫn được WidgetActions.parse nhận.
@visibleForTesting
Map<String, Object> buildHomeWidgetPayload(Services s, {DateTime? now, WeatherForecast? weather, String? weatherLabel, PostStreakState? streak}) {
  final clock = now ?? DateTime.now();
  final f = Finance(s.store);
  final (from, to) = f.monthRange(clock);
  final t = f.totals(f.inRange(from, to));
  final love = s.store.all(E.loveCounters).map(LoveCounter.new).firstOrNull;
  final today = dateOnly(clock);
  final globalHideMoney = HomeLayout.of(s.store).hideMoney;
  String day(DateTime d) => '${d.year}-${d.month.toString().padLeft(2, '0')}-${d.day.toString().padLeft(2, '0')}';

  // Lịch 7 ngày tới + danh sách ngày có sự kiện trong tháng hiện tại (cho lịch tháng 03 Lịch trình).
  final events =
      s.store
          .all(E.events)
          .map(EventRec.new)
          .expand((e) => Recurrence.occurrences(e, today, today.add(const Duration(days: 7))).map((o) => (o, e.title, e.isAllDay)))
          .toList()
        ..sort((a, b) => a.$1.compareTo(b.$1));
  final lines = events.take(40).map((x) => '${day(x.$1)}|${x.$3 ? 'Cả ngày' : Fmt.time(x.$1)}|${x.$2.replaceAll(RegExp(r'[\r\n]+'), ' ')}').join('\n');

  final monthStart = DateTime(today.year, today.month, 1);
  final monthEndCal = DateTime(today.year, today.month + 1, 1);
  final monthEventDays = <int>{};
  for (final e in s.store.all(E.events).map(EventRec.new)) {
    for (final o in Recurrence.occurrences(e, monthStart, monthEndCal)) {
      monthEventDays.add(o.day);
    }
  }

  // Chi tiêu 7 ngày gần nhất + kỳ tháng/tuần cho 02 Tài chính.
  final tc = TimeConfig.of(s.store);
  final ws = tc.weekStart(today);
  final cFrom = ws.isBefore(from) ? ws : from;
  final wEnd = ws.add(const Duration(days: 7));
  final cTo = wEnd.isAfter(to) ? wEnd : to;
  final daily = <String, double>{};
  if (!globalHideMoney) {
    for (final tx in f.inRange(cFrom, cTo)) {
      if (tx.type == TxType.expense) daily.update(day(f.at(tx)), (v) => v + f.toBase(tx), ifAbsent: () => f.toBase(tx));
    }
  }
  final sevenDaysAgo = today.subtract(const Duration(days: 6));
  final daily7 = <Map<String, Object>>[];
  const dowLabels = ['T2', 'T3', 'T4', 'T5', 'T6', 'T7', 'CN'];
  for (var i = 0; i < 7; i++) {
    final d = sevenDaysAgo.add(Duration(days: i));
    var sum = 0.0;
    if (!globalHideMoney) {
      for (final tx in f.inRange(d, d.add(const Duration(days: 1)))) {
        if (tx.type == TxType.expense) sum += f.toBase(tx);
      }
    }
    daily7.add({'iso': day(d), 'label': dowLabels[d.weekday - 1], 'amount': sum});
  }

  // Xu hướng số dư từ NetWorthSnapshots (chỉ dùng nếu có >= 2 mốc).
  final snapshots = s.store.all(E.netWorthSnapshots).where((m) => m['netWorth'] is num && m['date'] is String).toList()
    ..sort((a, b) => (a['date'] as String).compareTo(b['date'] as String));
  final balanceTrend = globalHideMoney ? const <double>[] : snapshots.reversed.take(7).toList().reversed.map((m) => (m['netWorth'] as num).toDouble()).toList();

  // Hũ tiết kiệm cho 07 Hũ tiết kiệm.
  final jars = s.store.all(E.savingsJars).map(Jar.new).where((j) => !j.isClosed).map((j) {
    final saved = f.jarSaved(j.id);
    final pct = j.target > 0 ? (saved / j.target).clamp(0.0, 1.0) : (saved > 0 ? 1.0 : 0.0);
    return {
      'id': j.id,
      'name': j.name,
      'saved': globalHideMoney ? 0.0 : saved,
      'savedText': globalHideMoney ? '••••••' : f.money(saved, j.currencyCode),
      'target': globalHideMoney ? 0.0 : j.target,
      'targetText': globalHideMoney ? '••••••' : (j.target > 0 ? f.money(j.target, j.currencyCode) : ''),
      'remainingText': globalHideMoney ? '••••••' : (j.target > 0 ? f.money((j.target - saved).clamp(0, double.infinity), j.currencyCode) : ''),
      'pct': pct,
      'pctInt': (pct * 100).round(),
      'hasTarget': j.target > 0,
    };
  }).toList();

  // Mốc kỷ niệm tình yêu kế tiếp cho 04 Tình yêu.
  String? nextLoveMilestone;
  int? nextLoveDays;
  if (love != null) {
    final ms = Love.milestones(love.startDate, count: 1).firstOrNull;
    if (ms != null) {
      nextLoveMilestone = ms.label;
      nextLoveDays = dateOnly(ms.date).difference(today).inDays;
    }
  }

  // Thời tiết (từ RAM cache, không tự gọi API).
  final w = weather ?? WidgetRuntimeCache.weather;
  final wLabel = weatherLabel ?? WidgetRuntimeCache.weatherLabel ?? '';
  final nowCur = w?.current;
  final nowUtc = clock.toUtc();
  final wMap = w == null || nowCur == null
      ? null
      : {
          'label': wLabel,
          'temp': nowCur.temperature != null ? '${nowCur.temperature!.round()}°' : '--°',
          'cond': nowCur.description,
          'code': nowCur.condition,
          'minMax': w.daily.isNotEmpty && w.daily.first.max != null && w.daily.first.min != null
              ? '${w.daily.first.max!.round()}° / ${w.daily.first.min!.round()}°'
              : '',
          'hourly': [
            for (final h in w.hourly.where((x) => x.time.isAfter(nowUtc.subtract(const Duration(minutes: 30)))).take(3))
              {
                'hour': '${w.local(h.time).hour.toString().padLeft(2, '0')}h',
                'temp': h.temperature != null ? '${h.temperature!.round()}°' : '--°',
                'code': h.condition,
              },
          ],
          'daily': [
            for (final d in w.daily.skip(1).take(3))
              {
                'day': dowLabels[d.date.weekday - 1],
                'min': d.min != null ? '${d.min!.round()}°' : '--°',
                'max': d.max != null ? '${d.max!.round()}°' : '--°',
                'code': d.condition,
              },
          ],
        };

  // Chuỗi tin bài (từ server state, không tự tính lại).
  final st = streak ?? WidgetRuntimeCache.streak;
  final streakMap = st == null ? null : {'currentDays': st.currentDays, 'longestDays': st.longestDays, 'postedToday': st.postedToday};

  final profiles = WidgetConfigStore.load(s.store);
  final defaultProfileId = WidgetConfigStore.defaultProfileId(s.store, profiles);
  final cur = f.currency(f.baseCurrency);
  // Số dư: cùng nguồn với Tổng quan (Finance.totalBalance). Chưa có tài khoản tính vào tổng → THIẾU (widget hiện "Chưa đồng bộ"),
  // không phải 0. Giữ chuỗi totalBalance cho Android / bản widget cũ.
  final balanceKnown = widgetBalanceKnown(f);
  final net = t.income - t.expense;
  String hideOr(String v) => globalHideMoney ? '••••••' : v;
  // Số rút gọn + chênh lệch tháng (thu − chi của THÁNG, chỉ cho dòng "Chênh lệch" — không bao giờ dùng làm số dư).
  final short = {
    'monthExpenseShort': hideOr(Fmt.compact(t.expense)),
    'monthIncomeShort': hideOr(Fmt.compact(t.income)),
    'totalBalanceShort': hideOr(Fmt.compact(f.totalBalance)),
    'monthNet': hideOr(f.money(net, null, true)),
    'monthNetShort': hideOr('${net >= 0 ? '+' : ''}${Fmt.compact(net)}'),
  };

  final periods = {
    for (final period in [MoneyPeriod.week, MoneyPeriod.today, MoneyPeriod.year])
      period: widgetPeriodTotals(f, tc, period, clock).toJson(day, hide: globalHideMoney),
  };
  final denied = WidgetActions.disabledIds((fid) => featureById(fid)?.allowed(s.session) ?? true);
  final quickGate = QuickWidgetGate.of(s.store, s.session);
  final disabledActions = {...denied, ...quickGate.homeOff}.toList()..sort();
  final lockDisabledActions = {...denied, ...quickGate.lockOff}.toList()..sort();

  final payloadV2 = {
    'v': 2,
    'profileSchema': WidgetProfile.schemaVersion,
    'updatedAt': clock.toIso8601String(),
    'expiresAt': day(to),
    'loggedIn': s.session.isLoggedIn,
    'globalHideMoney': globalHideMoney,
    'defaultProfileId': defaultProfileId,
    'profiles': [for (final p in profiles) p.toJson()],
    'overview': {
      'monthLabel': 'Tháng ${Fmt.month(from)}',
      'monthEnd': day(to),
      'monthExpense': globalHideMoney ? '••••••' : f.money(t.expense),
      'monthIncome': globalHideMoney ? '••••••' : f.money(t.income),
      'totalBalance': globalHideMoney ? '••••••' : f.money(f.totalBalance),
      'balanceKnown': balanceKnown,
      'loveStart': love == null ? '' : day(love.startDate),
      'loveDays': love == null ? 0 : Love.days(love.startDate),
      ...short,
    },
    'finance': {
      'totalBalance': globalHideMoney ? '••••••' : f.money(f.totalBalance),
      'balanceKnown': balanceKnown,
      'monthExpense': globalHideMoney ? '••••••' : f.money(t.expense),
      'monthIncome': globalHideMoney ? '••••••' : f.money(t.income),
      'daily7': daily7,
      'balanceTrend': balanceTrend,
      ...short,
    },
    'schedule': {'todayIso': day(today), 'month': today.month, 'year': today.year, 'monthEventDays': (monthEventDays.toList()..sort()), 'events': lines},
    'love': {
      'startDate': love == null ? '' : day(love.startDate),
      'days': love == null ? 0 : Love.days(love.startDate),
      'partnerName': love?.partnerName ?? '',
      'myName': (s.session.user?['displayName'] as String?) ?? '',
      'nextMilestone': nextLoveMilestone ?? '',
      'nextMilestoneDays': nextLoveDays ?? 0,
    },
    'weather': wMap,
    'streak': streakMap,
    'jars': jars,
    'periods': periods,
    'disabledActions': disabledActions,
    'lockDisabledActions': lockDisabledActions,
    // Bảng ngày âm 45 ngày (widget tự đổi ngày lúc nửa đêm khi app không mở) + cài đặt Lịch âm để profile kế thừa.
    'lunar': widgetLunarPayload(today, LunarPrefs.of(s.store)),
  };

  return {
    'daily_expense': globalHideMoney ? '' : daily.entries.map((e) => '${e.key}|${e.value}').join('\n'),
    'first_day_of_week': tc.firstDayOfWeek,
    'month_start_day': f.monthStartDay,
    'cur_symbol': cur?.symbol ?? f.baseCurrency,
    'cur_before': cur?.symbolBefore ?? false,
    'cur_decimals': cur?.decimals ?? 0,
    'hide_money': globalHideMoney,
    'month_label': 'Tháng ${Fmt.month(from)}',
    'month_end': day(to),
    'month_expense': globalHideMoney ? '••••••' : f.money(t.expense),
    'month_income': globalHideMoney ? '••••••' : f.money(t.income),
    'love_start': love == null ? '' : day(love.startDate),
    'events': lines,
    'important': _widgetImportant(s, today, day),
    'widget_payload_v2': jsonEncode(payloadV2),
  };
}

/// Gọi làm mới widget ngay lập tức (dùng khi người dùng đổi cấu hình trong Cài đặt → Widget).
Future<void> refreshHomeWidgetNow(Services s) => _updateHomeWidget(s, ++_widgetEpoch);

Future<void> _updateHomeWidget(Services s, [int? epoch]) async {
  if (kIsWeb) return;
  if (epoch != null && epoch != _widgetEpoch) return;
  try {
    await HomeWidget.setAppGroupId('group.vn.lht.money'); // iOS: App Group dùng chung với Widget Extension
    if (epoch != null && epoch != _widgetEpoch) return;
    final payload = buildHomeWidgetPayload(s);
    for (final e in payload.entries) {
      if (epoch != null && epoch != _widgetEpoch) return;
      final v = e.value;
      if (v is int) {
        await HomeWidget.saveWidgetData<int>(e.key, v);
      } else if (v is bool) {
        await HomeWidget.saveWidgetData<bool>(e.key, v);
      } else {
        await HomeWidget.saveWidgetData<String>(e.key, v.toString());
      }
    }
    if (epoch != null && epoch != _widgetEpoch) return;
    await HomeWidget.updateWidget(iOSName: 'LHTWidget', androidName: 'LHTWidgetProvider');
  } catch (_) {
    // Widget chưa được thêm vào máy → bỏ qua.
  }
}
