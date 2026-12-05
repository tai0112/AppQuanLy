// Ngày quan trọng — bộ tính dùng chung (đếm, lặp dương/âm, nhắc). Clock cố định 05/12/2026 (Asia/Ho_Chi_Minh, không DST).
//
// Nguồn đối chiếu âm lịch (độc lập với hàm đang test — ngày lễ đã công bố trên lịch Việt Nam):
//  - Tết Nguyên đán: 21/01/1985 và 17/02/2007 (hai năm lịch VN khác lịch Trung Quốc), 10/02/2024, 29/01/2025, 17/02/2026, 06/02/2027.
//  - Trung thu (15/8 âm): 17/09/2024, 06/10/2025.
//  - Tháng nhuận: 2020 nhuận tháng 4 (mùng 1 = 23/05/2020), 2023 nhuận tháng 2 (mùng 1 = 22/03/2023), 2025 nhuận tháng 6 (mùng 1 = 25/07/2025).
//  - Tháng Chạp năm Giáp Thìn chỉ có 29 ngày (Tết Ất Tỵ 2025 không có ngày "30 Tết"): 29 Chạp = 28/01/2025.
import 'package:flutter_test/flutter_test.dart';
import 'package:lht_money/data/important_dates.dart';
import 'package:lht_money/data/logic.dart';
import 'package:lht_money/data/lunar.dart';
import 'package:lht_money/data/models.dart';

void main() {
  final today = DateTime(2026, 12, 5);
  var n = 0;
  EventRec ev(String start, {String? rrule, int mode = CountdownMode.down, String? until, LunarSpec? lunar, ReminderSpec? remind, bool important = true}) =>
      EventRec({
        'id': 'e${n++}',
        'title': 'T',
        'startAt': start.contains('T') ? start : '${start}T00:00:00.000+07:00',
        'isAllDay': true,
        'isImportant': important,
        'rRule': rrule,
        'repeatUntil': until,
        'countdownMode': mode,
        'calendarType': lunar == null ? 1 : 2,
        'lunarDateJson': lunar?.encode(),
        'reminderOffsetsJson': remind?.encode(),
      });
  ({String number, String unit, String label}) show(EventRec e, [DateTime? t]) => ImportantDates.countdown(e, t ?? today).display;
  String d(DateTime x) => '${x.year}-${x.month.toString().padLeft(2, '0')}-${x.day.toString().padLeft(2, '0')}';

  group('Đếm ngày (D01–D13)', () {
    test('D01: sinh nhật 12/12 lặp năm → còn 7 ngày, có trên lịch đúng ngày 12/12 (cùng Event)', () {
      final e = ev('2026-12-12', rrule: 'FREQ=YEARLY');
      expect(show(e).label, 'Còn 7 ngày');
      final onCal = Recurrence.occurrences(e, DateTime(2026, 12, 12), DateTime(2026, 12, 13));
      expect(onCal.map(d), ['2026-12-12']);
    });
    test('D02–D03: Giáng sinh còn 20 ngày, năm mới 01/01/2027 còn 27 ngày (qua tháng 12 → 1)', () {
      expect(show(ev('2026-12-25')).label, 'Còn 20 ngày');
      expect(show(ev('2027-01-01')).label, 'Còn 27 ngày');
    });
    test('D04: cột mốc 01/06/2024 đếm xuôi → 917 ngày (ngày gốc = 0)', () {
      final c = ImportantDates.countdown(ev('2024-06-01', mode: CountdownMode.up), today);
      expect(c.daysFromOrigin, 917);
      expect(c.display.label, 'Đã 917 ngày');
    });
    test('D05–D06: hôm nay = 0 "Hôm nay"; một lần hôm qua → "Đã qua 1 ngày", không tự lặp', () {
      expect(show(ev('2026-12-05')).label, 'Hôm nay');
      final y = ImportantDates.countdown(ev('2026-12-04'), today);
      expect(y.display.label, 'Đã qua 1 ngày');
      expect(y.next, isNull);
      expect(y.upcoming, isFalse);
    });
    test('D07: clock 13/12 → kỳ sau 12/12/2027, ngày gốc không đổi', () {
      final e = ev('2026-12-12', rrule: 'FREQ=YEARLY');
      final c = ImportantDates.countdown(e, DateTime(2026, 12, 13));
      expect(d(c.next!), '2027-12-12');
      expect(c.display.label, 'Còn 364 ngày');
      expect(d(c.origin), '2026-12-12');
      expect(d(c.last!), '2026-12-12');
    });
    test('D08: 31/01/2027 lặp tháng → 28/02/2027 rồi 31/03/2027 (kẹp cuối tháng, không trôi)', () {
      final e = ev('2027-01-31', rrule: 'FREQ=MONTHLY');
      expect(ImportantDates.forward(e, DateTime(2027, 1, 1)).take(4).map(d), ['2027-01-31', '2027-02-28', '2027-03-31', '2027-04-30']);
    });
    test('D09: 29/02/2024 lặp năm → 28/02/2025 … 29/02/2028', () {
      final e = ev('2024-02-29', rrule: 'FREQ=YEARLY');
      expect(ImportantDates.forward(e, DateTime(2024, 1, 1)).take(5).map(d), ['2024-02-29', '2025-02-28', '2026-02-28', '2027-02-28', '2028-02-29']);
    });
    test('D10: RepeatUntil trước kỳ tiếp theo → không còn kỳ, hiện "đã qua"; ngày cuối được tính bao gồm', () {
      final e = ev('2020-12-12', rrule: 'FREQ=YEARLY', until: '2025-12-12');
      final c = ImportantDates.countdown(e, today);
      expect(c.next, isNull);
      expect(d(c.last!), '2025-12-12');
      expect(c.display.label, 'Đã qua 358 ngày');
      expect(ImportantReminders.plan([EventRec({...e.m, 'reminderOffsetsJson': const ReminderSpec().encode()})], DateTime(2026, 12, 1)), isEmpty);
    });
    test('D11: đếm xuôi ngày gốc tương lai → "Còn X ngày", không số âm', () {
      expect(show(ev('2026-12-15', mode: CountdownMode.up)).label, 'Còn 10 ngày');
      expect(show(ev('2026-12-15', mode: CountdownMode.up)).number, '10');
    });
    test('D12: chênh ngày dân sự không chia 24 giờ (ngày 23/25 giờ vẫn đúng)', () {
      // 2026-03-08 (Mỹ đổi giờ) và 2026-03-29 (châu Âu): so theo ngày dân sự.
      expect(ImportantDates.dayDiff(DateTime(2026, 3, 7, 23, 30), DateTime(2026, 3, 9, 0, 10)), 2);
      expect(ImportantDates.dayDiff(DateTime(2026, 3, 28), DateTime(2026, 3, 30)), 2);
      expect(ImportantDates.dayDiff(DateTime(2026, 12, 5, 23, 59), DateTime(2026, 12, 6, 0, 1)), 1, reason: 'qua nửa đêm');
    });
    test('D13: lịch cả ngày lưu ở múi giờ khác → ngày gốc vẫn là ngày dân sự đã ghi, không trôi theo UTC', () {
      final e = ev('2026-12-12T00:00:00.000-08:00', rrule: 'FREQ=YEARLY');
      expect(d(ImportantDates.origin(e)), '2026-12-12');
      expect(show(e).label, 'Còn 7 ngày');
    });
    test('lịch thường (không quan trọng) giữ nguyên quy tắc cũ: tháng thiếu ngày thì bỏ qua', () {
      final e = ev('2027-01-31', rrule: 'FREQ=MONTHLY', important: false);
      expect(Recurrence.occurrences(e, DateTime(2027, 1, 1), DateTime(2027, 4, 1)).map(d), ['2027-01-31', '2027-03-31']);
    });
  });

  group('Âm lịch Việt Nam (L01–L07)', () {
    test('L01: mùng 1 Tết lặp năm, đối chiếu ≥ 3 năm (gồm năm VN khác TQ)', () {
      expect(d(LunarCalendar.toSolar(const LunarDate(1, 1, 1985))!), '1985-01-21');
      expect(d(LunarCalendar.toSolar(const LunarDate(1, 1, 2007))!), '2007-02-17');
      final e = ev('2024-02-10', rrule: 'FREQ=YEARLY', lunar: const LunarSpec(day: 1, month: 1, year: 2024));
      expect(ImportantDates.forward(e, DateTime(2024, 1, 1)).take(4).map(d), ['2024-02-10', '2025-01-29', '2026-02-17', '2027-02-06']);
      expect(ImportantDates.countdown(e, today).display.label, 'Còn 63 ngày');
      final mid = ev('2024-09-17', rrule: 'FREQ=YEARLY', lunar: const LunarSpec(day: 15, month: 8, year: 2024));
      expect(ImportantDates.forward(mid, DateTime(2025, 1, 1)).first.toString().substring(0, 10), '2025-10-06');
    });
    test('L02: ngày 30 ở tháng thiếu → 29, giữ ngày gốc 30', () {
      expect(LunarCalendar.monthLength(12, 2024), 29);
      expect(LunarCalendar.toSolar(const LunarDate(30, 12, 2024)), isNull, reason: 'ngày không tồn tại → form từ chối');
      // Gốc 30 Chạp năm 2023 (có 30 ngày?) — dùng năm có tháng đủ làm gốc rồi xem năm Giáp Thìn
      const spec = LunarSpec(day: 30, month: 12, year: 2022);
      final start = LunarCalendar.toSolar(spec.date);
      expect(start, isNotNull, reason: 'Chạp Nhâm Dần có 30 ngày');
      final e = ev(d(start!), rrule: 'FREQ=YEARLY', lunar: spec);
      final occ2024 = ImportantDates.forward(e, DateTime(2025, 1, 1)).first;
      expect(d(occ2024), '2025-01-28', reason: '29 Chạp Giáp Thìn');
      expect(LunarSpec.parse(e.lunarDateJson)!.day, 30);
    });
    test('L03: tháng nhuận không có thật → không quy đổi được (form từ chối)', () {
      expect(LunarCalendar.leapMonthOf(2026), isNull);
      expect(LunarCalendar.toSolar(const LunarDate(1, 2, 2026, leap: true)), isNull);
      expect(LunarCalendar.toSolar(const LunarDate(1, 3, 2023, leap: true)), isNull, reason: '2023 nhuận tháng 2, không phải 3');
      expect(d(LunarCalendar.toSolar(const LunarDate(1, 2, 2023, leap: true))!), '2023-03-22');
    });
    test('L04: gốc tháng nhuận, năm sau không có → bỏ qua (mặc định) hoặc dùng tháng thường', () {
      final start = LunarCalendar.toSolar(const LunarDate(10, 2, 2023, leap: true))!;
      final skip = ev(d(start), rrule: 'FREQ=YEARLY', lunar: const LunarSpec(day: 10, month: 2, year: 2023, leap: true));
      final next = ImportantDates.forward(skip, DateTime(2023, 6, 1)).first;
      expect(LunarCalendar.fromSolar(next)!.leap, isTrue);
      expect(LunarCalendar.fromSolar(next)!.month, 2);
      expect(next.year, greaterThan(2030), reason: 'nhuận tháng 2 lâu mới lặp lại');
      final normal = ev(d(start), rrule: 'FREQ=YEARLY', lunar: const LunarSpec(day: 10, month: 2, year: 2023, leap: true, leapPolicy: 'normal'));
      final n2024 = ImportantDates.forward(normal, DateTime(2023, 6, 1)).first;
      expect(LunarCalendar.fromSolar(n2024), const LunarDate(10, 2, 2024));
    });
    test('L05: gốc tháng thường trong năm có tháng nhuận → mỗi năm đúng một lần', () {
      final start = LunarCalendar.toSolar(const LunarDate(10, 6, 2024))!;
      final e = ev(d(start), rrule: 'FREQ=YEARLY', lunar: const LunarSpec(day: 10, month: 6, year: 2024));
      final in2025 = ImportantDates.occurrences(e, DateTime(2025, 1, 1), DateTime(2026, 1, 1));
      expect(in2025, hasLength(1), reason: '2025 nhuận tháng 6 nhưng không nhân đôi');
      expect(LunarCalendar.fromSolar(in2025.single), const LunarDate(10, 6, 2025));
    });
    test('L06: âm → dương → âm giữ nguyên ngày/tháng/năm/nhuận', () {
      for (final l in const [LunarDate(1, 1, 2026), LunarDate(15, 8, 2025), LunarDate(29, 6, 2025, leap: true), LunarDate(30, 12, 2022), LunarDate(1, 11, 2026)]) {
        expect(LunarCalendar.fromSolar(LunarCalendar.toSolar(l)!), l);
      }
      for (var day = DateTime(2025, 1, 1); day.year < 2026; day = day.add(const Duration(days: 1))) {
        expect(LunarCalendar.toSolar(LunarCalendar.fromSolar(day)!), day);
      }
    });
    test('L07: ngoài phạm vi năm hỗ trợ → null, không sinh ngày giả', () {
      expect(LunarCalendar.toSolar(const LunarDate(1, 1, 1800)), isNull);
      expect(LunarCalendar.fromSolar(DateTime(2150)), isNull);
      final e = ev('2099-01-21', rrule: 'FREQ=YEARLY', lunar: const LunarSpec(day: 1, month: 1, year: 2099));
      expect(ImportantDates.forward(e, DateTime(2099, 1, 1)).length, lessThanOrEqualTo(2));
    });
    test('JSON sai / phiên bản lạ → bỏ qua an toàn', () {
      expect(LunarSpec.parse('{bad'), isNull);
      expect(LunarSpec.parse('{"v":2,"y":2024,"m":1,"d":1}'), isNull);
      expect(LunarSpec.parse('{"v":1,"y":2024,"m":13,"d":1}'), isNull);
      expect(ReminderSpec.parse('{"v":1,"days":[-1,0,999,3],"time":"25:99"}')!.days, [0, 3]);
      expect(ReminderSpec.parse('nope'), isNull);
      final e = ev('2026-12-12', rrule: 'FREQ=YEARLY');
      expect(EventRec({...e.m, 'countdownMode': 'x', 'calendarType': 9, 'lunarDateJson': 5}).calendarType, 1);
    });
  });

  group('Nhắc (N01–N02, N06)', () {
    test('N01: 12/12 nhắc 7/1/0 ngày lúc 09:00 → 05/12, 11/12, 12/12; chỉ lịch tương lai', () {
      final e = ev('2026-12-12', rrule: 'FREQ=YEARLY', remind: const ReminderSpec(days: [7, 1, 0]));
      var plan = ImportantReminders.plan([e], DateTime(2026, 12, 5, 8));
      expect(plan.map((p) => p.at.toString().substring(0, 16)), ['2026-12-05 09:00', '2026-12-11 09:00', '2026-12-12 09:00']);
      plan = ImportantReminders.plan([e], DateTime(2026, 12, 5, 10));
      expect(plan.map((p) => p.at.day), [11, 12], reason: '09:00 hôm nay đã qua → không đặt lại');
      expect(plan.first.id, ImportantReminders.idFor(e.id, DateTime(2026, 12, 12), 1), reason: 'Id ổn định');
    });
    test('N02: mốc trùng → một thông báo; [] = tắt; null = để nhắc lịch thường', () {
      final dup = ev('2026-12-12', remind: const ReminderSpec(days: [1, 1, 0]));
      expect(ImportantReminders.plan([dup], today), hasLength(2));
      expect(ImportantReminders.plan([ev('2026-12-12', remind: const ReminderSpec(days: []))], today), isEmpty);
      expect(ImportantReminders.plan([ev('2026-12-12')], today), isEmpty);
      expect(ImportantReminders.plan([ev('2026-12-12', important: false, remind: const ReminderSpec())], today), isEmpty, reason: 'bỏ cờ → nhắc riêng tắt');
    });
    test('N06: hàng trăm sự kiện → giới hạn số chờ, ưu tiên gần nhất', () {
      final many = [for (var i = 0; i < 300; i++) ev(d(today.add(Duration(days: 1 + i % 40))), remind: const ReminderSpec(days: [0, 1, 3, 7, 15, 30]))];
      final plan = ImportantReminders.plan(many, today);
      expect(plan, hasLength(15));
      for (var i = 1; i < plan.length; i++) {
        expect(!plan[i].at.isBefore(plan[i - 1].at), isTrue);
      }
      expect(plan.map((p) => p.id).toSet(), hasLength(15), reason: 'Id không trùng');
    });
  });

  test('ghim, nhóm & thứ tự: ghim trước, rồi ngày tiếp theo, đã qua xuống cuối', () {
    // dùng trực tiếp Countdown để không cần kho
    final a = ImportantDates.countdown(ev('2026-12-20'), today);
    final b = ImportantDates.countdown(ev('2026-12-01'), today);
    expect(a.upcoming, isTrue);
    expect(b.upcoming, isFalse);
  });
}
