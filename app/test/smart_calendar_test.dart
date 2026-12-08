// Smart Calendar + Adaptive UI (CAL18–CAL32, UI01, UI05–UI08): lớp ngày lễ trên lịch giao dịch, chuyển phần dưới lịch
// Gần đây ↔ Ngày nghỉ lễ (nhớ lựa chọn, không đổi tháng / bộ lọc / tổng tiền), bảng ngày có thông tin lễ;
// KPI báo cáo co giãn theo chiều rộng, tỷ lệ tiết kiệm âm lớn đủ dấu và số, thu = 0 → không áp dụng; ô tìm Menu gọn.
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hive_ce/hive.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'package:lht_money/core/theme.dart';
import 'package:lht_money/data/holidays.dart';
import 'package:lht_money/data/local_store.dart';
import 'package:lht_money/data/logic.dart';
import 'package:lht_money/data/report/report_engine.dart';
import 'package:lht_money/features/holidays_view.dart';
import 'package:lht_money/features/report/report_blocks.dart';
import 'package:lht_money/features/stats.dart';
import 'package:lht_money/features/transactions.dart';
import 'package:lht_money/providers.dart';

void main() {
  late Directory dir;
  late LocalStore store;
  late String acc;
  final now = DateTime.now();
  // Ngày lễ thử trong tháng hiện tại, khác hôm nay (để bảng ngày không có giao dịch)
  final holDay = now.day == 10 ? 11 : 10;

  // Hive mở MỘT lần cho cả file (ghi meta khi bấm trong widget test chạy dưới thời gian giả → đóng Hive giữa các ca sẽ treo);
  // mỗi ca một LocalStore mới, xoá sạch dữ liệu cũ trước khi tạo dữ liệu riêng.
  setUpAll(() async {
    await initializeDateFormatting('vi');
    dir = await Directory.systemTemp.createTemp('lht_smart_cal');
    Hive.init(dir.path);
  });
  setUp(() async {
    store = LocalStore();
    await store.initForTest(filesDir: '${dir.path}/f');
    await store.wipe();
    services = Services.forTest(store);
    ReportEngine.clearCache();
    store.setMeta('txCalPanel', null);
    store.setMeta('transactionsView', null);
    store.put(E.appSettings, {'baseCurrencyCode': 'VND', 'financeMonthStartDay': 1, 'firstDayOfWeek': 1});
    store.put(E.currencies, {'code': 'VND', 'name': 'VND', 'symbol': '₫', 'decimals': 0, 'symbolPosition': 1, 'isBase': true});
    acc = store.put(E.accounts, {'name': 'Tiền mặt', 'type': 1, 'currencyCode': 'VND', 'openingBalance': 0, 'includeInTotal': true})['id'] as String;
  });

  void tx(int type, num amount, {DateTime? at}) => store.put(E.transactions, {
    'type': type,
    'amount': amount,
    'currencyCode': 'VND',
    'accountId': acc,
    'occurredAt': (at ?? DateTime(now.year, now.month, now.day, 9)).toUtc().toIso8601String(),
  });

  void phone(WidgetTester t, double w, [double h = 900]) {
    t.view.physicalSize = Size(w * 3, h * 3);
    t.view.devicePixelRatio = 3;
    addTearDown(t.view.reset);
  }

  Widget app(Widget home, {double textScale = 1, Brightness b = Brightness.light}) => ProviderScope(
    child: MaterialApp(
      theme: buildTheme(b, AppColors.seeds.first),
      locale: const Locale('vi'),
      supportedLocales: const [Locale('vi')],
      localizationsDelegates: const [GlobalMaterialLocalizations.delegate, GlobalWidgetsLocalizations.delegate, GlobalCupertinoLocalizations.delegate],
      builder: (c, child) => MediaQuery(
        data: MediaQuery.of(c).copyWith(textScaler: TextScaler.linear(textScale)),
        child: child!,
      ),
      home: home,
    ),
  );

  Future<void> frames(WidgetTester t, [int n = 40]) async {
    for (var i = 0; i < n; i++) {
      await t.pump(const Duration(milliseconds: 16));
    }
  }

  Future<void> write(WidgetTester t, void Function() fn) => t.runAsync(() async {
    fn();
    await Future<void>.delayed(const Duration(milliseconds: 30));
  });

  HolidayPrefs prefsWith({bool showTx = true}) => HolidayPrefs(
    showTx: showTx,
    custom: [HolidayRule(id: 'c.test', name: 'Nghỉ riêng thử', kind: HolidayKind.personal, month: now.month, day: holDay, year: now.year)],
  );

  /// Ô ngày [d] của tháng đang xem trên lịch giao dịch (bỏ ô tháng đệm cùng số).
  Finder dayCell(int d) => find.descendant(of: find.byWidgetPredicate((w) => w.runtimeType.toString().startsWith('TableCalendar')), matching: find.text('$d'));

  testWidgets('HD01/HD03/HD09 meta cũ txCalPanel=holidays + tắt lịch giao dịch: không còn tab lễ, về gần đây, không đánh dấu', (t) async {
    phone(t, 390, 1400);
    await write(t, () {
      prefsWith(showTx: false).save(store);
      store.setMeta('txCalPanel', HolidayPrefs.panelHolidays);
    });
    await t.pumpWidget(app(const TransactionsPage()));
    await frames(t, 60);
    expect(find.byType(SegmentedButton<String>), findsNothing, reason: 'HD01: bỏ segmented Gần đây / Ngày nghỉ lễ');
    expect(find.text('Ngày nghỉ lễ'), findsNothing);
    expect(find.textContaining('chưa có giao dịch'), findsOneWidget, reason: 'HD03: luôn là phần gần đây (tháng trống)');
    expect(find.byType(HolidayMarker), findsNothing, reason: 'HD09: tắt riêng lịch giao dịch → ô không đánh dấu');
    expect(HolidayPrefs.of(store).showSchedule, isTrue, reason: 'HD10: lịch trình vẫn giữ lớp ngày lễ');
    expect(store.meta('txCalPanel'), HolidayPrefs.panelHolidays, reason: 'HD23: không xoá meta cũ');
    expect(t.takeException(), isNull);
  });

  testWidgets('HD04/HD08 meta lạ + tháng không có lễ: an toàn, không đánh dấu giả', (t) async {
    phone(t, 390, 1400);
    await write(t, () {
      HolidayPrefs(
        custom: [HolidayRule(id: 'c.x', name: 'Khác tháng', month: now.month == 1 ? 3 : 1, day: 5)],
      ).save(store);
      store.setMeta('txCalPanel', 'xyz-unknown');
    });
    await t.pumpWidget(app(const TransactionsPage()));
    await frames(t, 60);
    expect(find.byType(HolidayMarker), findsNothing);
    expect(find.textContaining('không có ngày lễ'), findsNothing, reason: 'không còn panel lễ');
    expect(t.takeException(), isNull);
  });

  testWidgets('HD14/HD24 nhiều lễ trùng ngày: 320dp chữ 1.3, nền tối, một dấu kèm số, không tràn', (t) async {
    phone(t, 320, 1000);
    await write(t, () {
      HolidayPrefs(
        presetVn: true,
        custom: [
          HolidayRule(id: 'c.a', name: 'A', month: now.month, day: holDay, year: now.year),
          HolidayRule(id: 'c.b', name: 'B', month: now.month, day: holDay, year: now.year),
        ],
      ).save(store);
      tx(1, 98765432100, at: DateTime(now.year, now.month, holDay, 9));
    });
    await t.pumpWidget(app(const TransactionsPage(), textScale: 1.3, b: Brightness.dark));
    await frames(t, 60);
    final markers = t.widgetList<HolidayMarker>(find.byType(HolidayMarker)).toList();
    expect(markers.length, 1, reason: 'nhiều lễ cùng ngày → một đánh dấu');
    expect(markers.single.count, 2, reason: 'kèm số lượng');
    expect(t.takeException(), isNull);
  });

  group('KPI báo cáo', () {
    for (final (w, scale) in [(320.0, 1.0), (320.0, 1.3), (360.0, 2.0), (430.0, 1.0)]) {
      testWidgets('UI05–UI07 ${w.toInt()}dp × $scale: chênh lệch âm lớn, tỷ lệ -4.842,95% đủ dấu, không tràn', (t) async {
        phone(t, w, 1200);
        await write(t, () {
          tx(2, 19000);
          tx(1, 939160);
        });
        await t.pumpWidget(app(const StatsPage(), textScale: scale));
        await frames(t, 80);
        expect(find.textContaining('Tỷ lệ tiết kiệm: -4.842,95%', findRichText: true), findsOneWidget);
        expect(find.textContaining('-100%', findRichText: true), findsNothing, reason: 'không ép về -100%');
        expect(t.takeException(), isNull);
      });
    }

    testWidgets('UI08 thu = 0: tỷ lệ không áp dụng, không NaN', (t) async {
      phone(t, 360);
      await write(t, () => tx(1, 50000));
      await t.pumpWidget(app(const StatsPage()));
      await frames(t, 80);
      expect(find.textContaining('không áp dụng', findRichText: true), findsOneWidget);
      expect(find.textContaining('NaN', findRichText: true), findsNothing);
    });

    test('pctVi: định dạng Việt Nam, không giới hạn', () {
      expect(pctVi(-48.4294736842, digits: 2), '-4.842,95%');
      expect(pctVi(0.25), '25%');
      expect(pctVi(-1), '-100%');
    });

    testWidgets('UI04 tab báo cáo cuộn được, nhãn không bị cắt (320dp × 2)', (t) async {
      phone(t, 320);
      await t.pumpWidget(app(const StatsPage(), textScale: 2));
      await frames(t, 60);
      final bar = t.widget<TabBar>(find.byType(TabBar));
      expect(bar.isScrollable, isTrue);
      expect(t.takeException(), isNull, reason: 'kỳ trống không crash (khối danh mục)');
    });
  });

  // Đặt cuối file: ghi meta dưới thời gian giả — ca sau sẽ treo khi xoá kho.
  testWidgets('HD02/HD07/HD11/HD13/HD15/HD22 lịch giao dịch có ngày lễ: 320dp chữ 1.3 — dấu trên lịch, tên lễ trong chi tiết ngày', (t) async {
    phone(t, 320, 1000);
    await write(t, () {
      tx(1, 939160);
      tx(2, 19000);
    });
    final f = Finance(store);
    final totalsBefore = f.totalsIn(DateTime(now.year, now.month), DateTime(now.year, now.month + 1));
    final txCount = store.all(E.transactions).length;

    await t.pumpWidget(app(const TransactionsPage()));
    await frames(t, 60);
    expect(find.text('Giao dịch gần đây'), findsOneWidget, reason: 'HD02: danh sách gần đây như cũ');
    expect(find.byType(HolidayMarker), findsNothing, reason: 'chưa bật lễ → không đánh dấu');

    // Bật một ngày nghỉ riêng trong tháng → dấu trên ô lịch (không panel riêng)
    await write(t, () => prefsWith().save(store));
    await frames(t);
    expect(
      find.descendant(of: find.byWidgetPredicate((w) => w.runtimeType.toString().startsWith('TableCalendar')), matching: find.byType(HolidayMarker)),
      findsOneWidget,
    );
    expect(find.byType(HolidayMonthList), findsNothing);
    expect(find.text('Giao dịch gần đây'), findsOneWidget);

    // Chạm ngày lễ → bảng ngày mở, tên lễ ngắn ở đầu, ngày không giao dịch vẫn giữ trạng thái trống
    final cell = dayCell(holDay);
    await t.ensureVisible(cell.last);
    await t.tap(cell.last);
    await frames(t, 60);
    expect(find.text('Chưa có giao dịch trong ngày'), findsOneWidget);
    expect(find.descendant(of: find.byType(BottomSheet), matching: find.byType(HolidayTile)), findsOneWidget);
    expect(find.descendant(of: find.byType(BottomSheet), matching: find.text('Nghỉ riêng thử')), findsWidgets);
    Navigator.of(t.element(find.byType(BottomSheet))).pop();
    await frames(t, 40);
    expect(find.textContaining('Tháng ${now.month}'), findsWidgets, reason: 'HD05: không đổi tháng');

    // Ngày lễ không đổi tổng / số giao dịch
    final after = Finance(store).totalsIn(DateTime(now.year, now.month), DateTime(now.year, now.month + 1));
    expect((after.income, after.expense), (totalsBefore.income, totalsBefore.expense));
    expect(store.all(E.transactions).length, txCount);
    expect(t.takeException(), isNull);
  });
}
