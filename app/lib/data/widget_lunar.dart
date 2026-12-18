import 'lunar.dart';
import 'widget_config.dart';

/// Lịch âm cho widget màn hình chính (mục 4 kế hoạch V3).
///
/// App tính sẵn bảng ngày âm cho hôm nay + [kWidgetLunarDays] - 1 ngày kế tiếp bằng CHÍNH [LunarCalendar.fullLabel] mà màn
/// Lịch trình dùng (cùng ngày dương theo giờ máy, cùng thuật toán UTC+7). Widget iOS chỉ tra bảng theo ngày của entry —
/// không tự tính lại bằng lịch Trung Quốc của iOS, không gọi mạng — nên vẫn đổi ngày đúng lúc nửa đêm khi app không mở.
/// Ngày không có trong bảng (quá hạn / ngoài phạm vi 1900–2100) → THIẾU → widget ẩn dòng âm, không lặp ngày cũ.

/// Số ngày trong bảng (hôm nay + 44 ngày kế tiếp).
const kWidgetLunarDays = 45;

/// Khoá ngày `yyyy-MM-dd` theo lịch máy (khớp DateFormatter "yyyy-MM-dd" + Calendar.current bên Swift).
String widgetDayKey(DateTime d) => '${d.year.toString().padLeft(4, '0')}-${d.month.toString().padLeft(2, '0')}-${d.day.toString().padLeft(2, '0')}';

/// Loại widget có dòng âm lịch.
bool widgetKindHasLunar(WidgetKind k) => k == WidgetKind.overview || k == WidgetKind.schedule;

/// Giá trị kế thừa khi profile chưa đặt `showLunar`: Tổng hợp → LunarPrefs.showHome, Lịch trình → showSchedule.
bool widgetLunarInherited(WidgetKind k, LunarPrefs prefs) => k == WidgetKind.schedule ? prefs.showSchedule : prefs.showHome;

/// Bật dòng âm cho profile (null = kế thừa). Loại khác Tổng hợp / Lịch trình luôn tắt.
/// [kind] = loại của cỡ đang vẽ (mỗi cỡ có thể chọn loại riêng); thiếu → loại chung của profile.
bool widgetLunarEnabled(WidgetProfile p, LunarPrefs prefs, {WidgetKind? kind}) {
  final k = kind ?? p.kind;
  return widgetKindHasLunar(k) && (p.showLunar ?? widgetLunarInherited(k, prefs));
}

/// Nhãn gọn cho dòng chật (cỡ vừa một dòng): `6/11 ÂL`, `15/6 nhuận ÂL` — cùng ngày với [LunarCalendar.fullLabel].
String widgetLunarShortOf(LunarDate l) => '${l.day}/${l.month}${l.leap ? ' nhuận' : ''} ÂL';

/// Một ngày trong bảng: ngày / tháng / năm âm, cờ nhuận, nhãn đúng như màn Lịch trình (`label`) và nhãn gọn (`short`).
/// null = ngoài phạm vi.
Map<String, Object>? widgetLunarDay(DateTime solar) {
  final l = LunarCalendar.fromSolarCached(solar);
  if (l == null) return null;
  return {'d': l.day, 'm': l.month, 'y': l.year, 'leap': l.leap, 'label': LunarCalendar.fullLabel(solar), 'short': widgetLunarShortOf(l)};
}

/// Bảng `yyyy-MM-dd → ngày âm` cho [days] ngày tính từ ngày của [today] (cộng theo lịch, không cộng 24 giờ).
Map<String, Map<String, Object>> widgetLunarByDate(DateTime today, {int days = kWidgetLunarDays}) {
  final out = <String, Map<String, Object>>{};
  for (var i = 0; i < days; i++) {
    final d = DateTime(today.year, today.month, today.day + i);
    final v = widgetLunarDay(d);
    if (v != null) out[widgetDayKey(d)] = v;
  }
  return out;
}

/// Khối `lunar` trong widget_payload_v2. Swift (LHTWidget.swift, `WidgetReader.lunarLabel`) đọc đúng các khoá này.
Map<String, Object> widgetLunarPayload(DateTime today, LunarPrefs prefs, {int days = kWidgetLunarDays}) => {
  'v': 1,
  'from': widgetDayKey(today),
  'days': days,
  'showHome': prefs.showHome,
  'showSchedule': prefs.showSchedule,
  'byDate': widgetLunarByDate(today, days: days),
};
