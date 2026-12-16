import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:home_widget/home_widget.dart';

import '../core/format.dart';
import '../features/registry.dart';
import '../providers.dart';
import 'local_store.dart';
import 'important_dates.dart';
import 'logic.dart';
import 'models.dart';
import 'net_worth_snapshotter.dart';
import 'notify_intent.dart';
import 'notify_prefs.dart';
import 'reminder_coordinator.dart';
import 'time_config.dart';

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

/// Dữ liệu chuẩn bị ghi xuống Home Widget (tách hàm thuần để dễ kiểm thử trên mọi nền tảng).
@visibleForTesting
Map<String, Object> buildHomeWidgetPayload(Services s, {DateTime? now}) {
  final clock = now ?? DateTime.now();
  final f = Finance(s.store);
  final (from, to) = f.monthRange(clock);
  final t = f.totals(f.inRange(from, to));
  final love = s.store.all(E.loveCounters).map(LoveCounter.new).firstOrNull;
  final today = dateOnly(clock);
  final hideMoney = HomeLayout.of(s.store).hideMoney;
  String day(DateTime d) => '${d.year}-${d.month.toString().padLeft(2, '0')}-${d.day.toString().padLeft(2, '0')}';
  // Lịch 7 ngày tới (mỗi dòng: ngày|giờ|tiêu đề) → widget tự lọc "hôm nay" kể cả khi app không mở qua ngày mới.
  final events =
      s.store
          .all(E.events)
          .map(EventRec.new)
          .expand((e) => Recurrence.occurrences(e, today, today.add(const Duration(days: 7))).map((o) => (o, e.title)))
          .toList()
        ..sort((a, b) => a.$1.compareTo(b.$1));
  final lines = events.take(40).map((x) => '${day(x.$1)}|${Fmt.time(x.$1)}|${x.$2.replaceAll(RegExp(r'[\r\n]+'), ' ')}').join('\n');
  // Chi tiêu từng ngày cho biểu đồ cột (bao trọn kỳ tháng + tuần hiện tại) — widget tự cắt theo Tuần/Tháng.
  final tc = TimeConfig.of(s.store);
  final ws = tc.weekStart(today);
  final cFrom = ws.isBefore(from) ? ws : from;
  final wEnd = ws.add(const Duration(days: 7));
  final cTo = wEnd.isAfter(to) ? wEnd : to;
  final daily = <String, double>{};
  if (!hideMoney) {
    for (final tx in f.inRange(cFrom, cTo)) {
      if (tx.type == TxType.expense) daily.update(day(f.at(tx)), (v) => v + f.toBase(tx), ifAbsent: () => f.toBase(tx));
    }
  }
  final cur = f.currency(f.baseCurrency);
  return {
    'daily_expense': hideMoney ? '' : daily.entries.map((e) => '${e.key}|${e.value}').join('\n'),
    'first_day_of_week': tc.firstDayOfWeek,
    'month_start_day': f.monthStartDay,
    'cur_symbol': cur?.symbol ?? f.baseCurrency,
    'cur_before': cur?.symbolBefore ?? false,
    'cur_decimals': cur?.decimals ?? 0,
    'hide_money': hideMoney,
    'month_label': 'Tháng ${Fmt.month(from)}',
    'month_end': day(to), // hết kỳ → widget ẩn số cũ
    'month_expense': hideMoney ? '••••••' : f.money(t.expense),
    'month_income': hideMoney ? '••••••' : f.money(t.income),
    'love_start': love == null ? '' : day(love.startDate),
    'events': lines,
    'important': _widgetImportant(s, today, day),
  };
}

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
