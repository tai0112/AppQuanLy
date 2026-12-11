// Lớp ngày lễ (CAL01–CAL16, CAL35–CAL37 phần dữ liệu): quy tắc dương / âm, tháng nhuận, 29/2, khoảng qua tháng / năm,
// bộ mẫu + ghi đè, ngoài phạm vi âm lịch, lưu / đọc giữ khoá khác, không tạo dữ liệu tiền / sự kiện.
import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hive_ce/hive.dart';
import 'package:lht_money/data/calendar_look.dart';
import 'package:lht_money/data/holidays.dart';
import 'package:lht_money/data/local_store.dart';
import 'package:lht_money/data/lunar.dart';
import 'package:lht_money/data/time_config.dart';
import 'package:lht_money/features/holidays_view.dart';

HolidayRule rule(String id, int m, int d, {bool lunar = false, bool leap = false, int? year, int days = 1, String kind = HolidayKind.personal}) =>
    HolidayRule(id: id, name: id, month: m, day: d, lunar: lunar, leap: leap, year: year, days: days, kind: kind);

List<DateTime> daysOf(HolidayRange r) => r.sorted.map((e) => e.key).toList();

void main() {
  testWidgets('Dòng chỉ hiện dịp gần nhất, mở bảng rồi chọn đúng ngày', (tester) async {
    final today = DateTime(2026, 12, 31);
    final prefs = HolidayPrefs(custom: [rule('Ngày đầu năm', 1, 1), rule('Nghỉ riêng', 1, 4)]);
    DateTime? opened;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(body: UpcomingHolidayRow(prefs: prefs, today: today, onTapDay: (day) => opened = day)),
      ),
    );

    expect(find.text('Ngày đầu năm'), findsOneWidget);
    expect(find.textContaining('Ngày mai'), findsOneWidget);
    expect(find.text('Nghỉ riêng'), findsNothing);

    await tester.tap(find.text('Ngày đầu năm'));
    await tester.pumpAndSettle();
    expect(find.text('Ngày lễ sắp tới'), findsOneWidget);
    expect(find.text('Nghỉ riêng'), findsOneWidget);

    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(opened, isNull);
    expect(find.text('Nghỉ riêng'), findsNothing);

    await tester.tap(find.text('Ngày đầu năm'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Nghỉ riêng'));
    await tester.pumpAndSettle();
    expect(opened, DateTime(2027, 1, 4));
    expect(find.text('Ngày lễ sắp tới'), findsNothing);
  });

  testWidgets('Ẩn gợi ý khi tắt ngày lễ Lịch trình', (tester) async {
    final prefs = HolidayPrefs(showSchedule: false, custom: [rule('Ngày đầu năm', 1, 1)]);
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(body: UpcomingHolidayRow(prefs: prefs, today: DateTime(2026, 12, 31), onTapDay: (_) {})),
      ),
    );
    expect(find.text('Ngày đầu năm'), findsNothing);
  });

  group('resolver', () {
    test('CAL01 bộ mẫu VN: đủ 6 mốc, Tết / Giỗ Tổ theo âm lịch (UTC+7)', () {
      const p = HolidayPrefs(presetVn: true);
      final r = HolidayResolver.range(p.activeRules, DateTime(2026), DateTime(2027));
      final names = {
        for (final e in r.sorted)
          for (final o in e.value) o.name,
      };
      expect(names.length, 6);
      expect(r.on(DateTime(2026, 2, 17)).single.rule.id, 'vn.tet', reason: 'Mùng 1 Tết Bính Ngọ = 17/02/2026');
      expect(r.on(DateTime(2026, 4, 26)).single.rule.id, 'vn.hungking', reason: '10/3 âm 2026 = 26/04/2026');
      expect(r.on(DateTime(2026, 9, 2)).single.rule.id, 'vn.national');
      expect(r.on(DateTime(2026, 2, 18)), isEmpty, reason: 'không tự suy diễn số ngày nghỉ Tết');
      expect(HolidayResolver.range(p.activeRules, DateTime(2025), DateTime(2026)).on(DateTime(2025, 1, 29)).single.rule.id, 'vn.tet');
    });

    test('CAL02 tắt bộ mẫu: ngày tự thêm vẫn còn; mặc định lớp ngày lễ tắt', () {
      expect(HolidayPrefs.defaults.activeRules, isEmpty);
      expect(HolidayPrefs.defaults.anyActive, isFalse);
      final p = HolidayPrefs(custom: [rule('c.a', 6, 1)]);
      expect(p.activeRules.map((r) => r.id), ['c.a']);
      expect(p.copyWith(presetVn: true).copyWith(presetVn: false).custom.single.id, 'c.a');
    });

    test('Ngày lễ sắp tới tính từ hôm nay qua năm mới, gộp đợt nhiều ngày và giới hạn ba dịp', () {
      final rules = [
        rule('tháng ba', 3, 1),
        rule('tháng hai', 2, 1),
        rule('tháng một', 1, 4),
        rule('cuối năm', 12, 29, days: 5),
        rule('đã qua', 12, 25),
      ];
      final next = HolidayResolver.upcoming(rules, DateTime(2026, 12, 31, 19));
      expect(next.map((occ) => occ.name), ['cuối năm', 'tháng một', 'tháng hai']);
      expect(next.map((occ) => occ.date), [DateTime(2026, 12, 31), DateTime(2027, 1, 4), DateTime(2027, 2, 1)]);
      expect(HolidayResolver.upcoming([rule('xa', 7, 1)], DateTime(2026, 1, 1)), isEmpty);
    });

    test('CAL05 ngày dương một lần: chỉ đúng năm đó', () {
      final rs = [rule('c.once', 7, 15, year: 2026)];
      expect(daysOf(HolidayResolver.range(rs, DateTime(2026), DateTime(2028))), [DateTime(2026, 7, 15)]);
    });

    test('CAL06 lặp ngày dương: có ở năm sau', () {
      final rs = [rule('c.rep', 7, 15)];
      expect(daysOf(HolidayResolver.range(rs, DateTime(2026), DateTime(2028))), [DateTime(2026, 7, 15), DateTime(2027, 7, 15)]);
    });

    test('CAL07 ngày âm thường: đúng ngày dương theo LunarCalendar', () {
      final rs = [rule('c.l', 8, 15, lunar: true)];
      final r = HolidayResolver.range(rs, DateTime(2026), DateTime(2027));
      final expected = LunarCalendar.toSolar(const LunarDate(15, 8, 2026))!;
      expect(daysOf(r), [expected]);
    });

    test('CAL08 tháng nhuận: tháng thường không khớp tháng nhuận, nhuận phải chọn rõ, không nhân đôi', () {
      // Tìm một năm có tháng nhuận trong phạm vi gần
      final y = [for (var y = 2020; y < 2035; y++) y].firstWhere((y) => LunarCalendar.leapMonthOf(y) != null);
      final lm = LunarCalendar.leapMonthOf(y)!;
      final normal = HolidayResolver.range([rule('c.n', lm, 5, lunar: true, year: y)], DateTime(y), DateTime(y + 2));
      final leap = HolidayResolver.range([rule('c.p', lm, 5, lunar: true, leap: true, year: y)], DateTime(y), DateTime(y + 2));
      expect(daysOf(normal).length, 1);
      expect(daysOf(leap).length, 1);
      expect(daysOf(normal).single, isNot(daysOf(leap).single));
      expect(daysOf(leap).single, LunarCalendar.toSolar(LunarDate(5, lm, y, leap: true)));
      // Năm không có tháng nhuận đó → không có
      final other = [for (var x = y + 1; x < y + 10; x++) x].firstWhere((x) => LunarCalendar.leapMonthOf(x) != lm);
      expect(HolidayResolver.range([rule('c.p2', lm, 5, lunar: true, leap: true, year: other)], DateTime(other), DateTime(other + 2)).isEmpty, isTrue);
    });

    test('CAL09 29/2 lặp hằng năm: chỉ năm nhuận, không tự dời', () {
      final rs = [rule('c.feb', 2, 29)];
      expect(daysOf(HolidayResolver.range(rs, DateTime(2027), DateTime(2029))), [DateTime(2028, 2, 29)]);
      expect(daysOf(HolidayResolver.range([rule('c.apr31', 4, 31)], DateTime(2026), DateTime(2027))), isEmpty);
    });

    test('CAL10 khoảng qua tháng: hiện đủ ở cả hai tháng', () {
      final rs = [rule('c.r', 4, 29, days: 5)];
      final apr = HolidayResolver.month(rs, DateTime(2026, 4));
      final may = HolidayResolver.month(rs, DateTime(2026, 5));
      expect(daysOf(apr), [DateTime(2026, 4, 29), DateTime(2026, 4, 30)]);
      expect(daysOf(may), [DateTime(2026, 5, 1), DateTime(2026, 5, 2), DateTime(2026, 5, 3)]);
      expect(may.on(DateTime(2026, 5, 3)).single.label, 'c.r (ngày 5/5)');
    });

    test('CAL11 khoảng qua năm: không mất phần năm sau (kể cả đợt bắt đầu năm trước)', () {
      final rs = [rule('c.y', 12, 30, days: 4)];
      expect(daysOf(HolidayResolver.month(rs, DateTime(2027, 1))), [DateTime(2027, 1, 1), DateTime(2027, 1, 2)]);
      final once = [rule('c.y1', 12, 31, days: 2, year: 2026)];
      expect(daysOf(HolidayResolver.month(once, DateTime(2027, 1))), [DateTime(2027, 1, 1)]);
    });

    test('CAL12 nghỉ bù tự thêm không sửa ngày lễ gốc; CAL13 nhiều lễ cùng ngày đủ danh sách', () {
      final p = HolidayPrefs(
        presetVn: true,
        custom: [
          rule('c.bu', 9, 2, year: 2026, kind: HolidayKind.compensatory),
          rule('c.x', 9, 2, year: 2026),
        ],
      );
      final day = HolidayResolver.range(p.activeRules, DateTime(2026, 9), DateTime(2026, 10)).on(DateTime(2026, 9, 2));
      expect(day.map((o) => o.rule.id), ['vn.national', 'c.bu', 'c.x']);
      expect(p.presetRules.firstWhere((r) => r.id == 'vn.national').kind, HolidayKind.holiday);
      expect({for (final o in day) o.id}.length, 3, reason: 'ID occurrence ổn định, không trùng');
    });

    test('CAL14 ghi đè bộ mẫu theo ID: tắt / đổi tên không nhân đôi, bản gốc giữ nguyên', () {
      const p = HolidayPrefs(
        presetVn: true,
        overrides: {
          'vn.labour': {'enabled': false},
          'vn.national': {'name': 'Lễ Quốc khánh'},
        },
      );
      final r = HolidayResolver.range(p.activeRules, DateTime(2026), DateTime(2027));
      expect(r.on(DateTime(2026, 5, 1)), isEmpty);
      expect(r.on(DateTime(2026, 9, 2)).single.name, 'Lễ Quốc khánh');
      expect(HolidayCatalog.vn.firstWhere((x) => x.id == 'vn.national').name, 'Quốc khánh');
      // Ngày tự thêm không được mạo ID bộ mẫu
      final evil = HolidayPrefs.fromJson({
        'presetVn': true,
        'custom': [rule('vn.national', 9, 2).toJson()],
      });
      expect(evil.custom, isEmpty);
    });

    test('CAL15 ngày dân sự: khoảng nhận DateTime có giờ / UTC vẫn đúng ngày', () {
      final rs = [rule('c.d', 3, 8)];
      final r = HolidayResolver.range(rs, DateTime(2026, 3, 8, 23, 59), DateTime(2026, 3, 9, 0, 30));
      expect(daysOf(r), [DateTime(2026, 3, 8)]);
      expect(r.on(DateTime(2026, 3, 8, 18)).length, 1);
    });

    test('CAL16 năm ngoài phạm vi âm lịch: báo giới hạn, không bịa ngày', () {
      final r = HolidayResolver.range([rule('c.l', 1, 1, lunar: true)], DateTime(2101), DateTime(2102));
      expect(r.isEmpty, isTrue);
      expect(r.lunarOutOfRange, isTrue);
      expect(HolidayResolver.range([rule('c.l', 1, 1, lunar: true)], DateTime(2050), DateTime(2051)).lunarOutOfRange, isFalse);
    });

    test('dữ liệu hỏng: bỏ quy tắc sai, không crash', () {
      final p = HolidayPrefs.fromJson({
        'custom': [
          {'id': 'c.bad', 'name': 'x', 'month': 13, 'day': 1},
          {'id': 'c.bad2', 'month': 1, 'day': 1},
          'rác',
          rule('c.ok', 1, 2).toJson(),
          rule('c.ok', 1, 3).toJson(), // trùng ID → bỏ bản sau
        ],
      });
      expect(p.custom.map((r) => r.day), [2]);
      expect(HolidayPrefs.fromJson('không phải map'), isA<HolidayPrefs>());
    });
  });

  group('lưu trữ', () {
    late Directory dir;
    late LocalStore store;
    setUp(() async {
      dir = await Directory.systemTemp.createTemp('lht_holidays');
      Hive.init(dir.path);
      store = LocalStore();
      await store.initForTest(filesDir: '${dir.path}/f');
      store.put(E.appSettings, {
        'baseCurrencyCode': 'VND',
        'timeConfigJson': jsonEncode({
          'calendar': {'cellBorder': '#FF0000'},
          'remindOptions': [5, 10],
          'futureKey': {'a': 1},
        }),
      });
    });
    tearDown(() async {
      await Hive.close();
      await dir.delete(recursive: true);
    });

    test('CAL35/37 lưu ngày lễ giữ cấu hình lịch, nhắc nhở và khoá lạ; lưu thời gian / giao diện lịch không xoá ngày lễ', () {
      HolidayPrefs(presetVn: true, color: '#12A594', custom: [rule('c.a', 6, 1)]).save(store);
      var root = jsonDecode(store.all(E.appSettings).first['timeConfigJson'] as String) as Map;
      expect(root['calendar'], {'cellBorder': '#FF0000'});
      expect(root['remindOptions'], [5, 10]);
      expect(root['futureKey'], {'a': 1});
      // Lưu cấu hình thời gian (cả "Khôi phục mặc định") và giao diện lịch → ngày lễ vẫn còn
      TimeConfig.of(store).copyWith(snapMinutes: 30).save(store);
      TimeConfig.defaults().save(store);
      CalendarLook.of(store).copyWith(borderWidth: 2).save(store);
      final p = HolidayPrefs.of(store);
      expect(p.presetVn, isTrue);
      expect(p.color, '#12A594');
      expect(p.custom.single.id, 'c.a');
      root = jsonDecode(store.all(E.appSettings).first['timeConfigJson'] as String) as Map;
      expect(root['futureKey'], {'a': 1}, reason: 'khoá lạ của bản mới hơn được giữ');
      // Khoá lạ bên trong "holidays" cũng được giữ
      final withExtra = jsonDecode(store.all(E.appSettings).first['timeConfigJson'] as String) as Map<String, dynamic>;
      (withExtra['holidays'] as Map)['newer'] = 7;
      store.put(E.appSettings, {...store.all(E.appSettings).first, 'timeConfigJson': jsonEncode(withExtra)});
      HolidayPrefs.of(store).copyWith(showTx: false).save(store);
      expect(((jsonDecode(store.all(E.appSettings).first['timeConfigJson'] as String) as Map)['holidays'] as Map)['newer'], 7);
    });

    test('ngày lễ không tạo bản ghi sự kiện / giao dịch / nhắc nhở', () {
      final before = {
        for (final e in [E.transactions, E.events, E.reminders]) e: store.all(e).length,
      };
      HolidayPrefs(presetVn: true, custom: [rule('c.a', 6, 1)]).save(store);
      HolidayResolver.range(HolidayPrefs.of(store).activeRules, DateTime(2026), DateTime(2027));
      expect({
        for (final e in [E.transactions, E.events, E.reminders]) e: store.all(e).length,
      }, before);
    });
  });
}
