// Lịch trình: lưới tháng và dải tuần trượt THEO NGÓN TAY (như lịch Giao dịch), tiêu đề đồng bộ, nút ‹ › / Hôm nay trượt cùng
// một hiệu ứng, chiều cao nội suy giữa tháng 5 và 6 hàng, vuốt liên tiếp mỗi lần một kỳ.
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hive_ce/hive.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'package:lht_money/core/theme.dart';
import 'package:lht_money/data/local_store.dart';
import 'package:lht_money/features/schedule.dart';
import 'package:lht_money/providers.dart';

void main() {
  late LocalStore store;
  final now = DateTime.now();

  setUpAll(() async {
    await initializeDateFormatting('vi');
    final dir = await Directory.systemTemp.createTemp('lht_sched_swipe');
    Hive.init(dir.path);
  });

  // Mỗi test một LocalStore/Services mới (ProviderScope trước đã dispose cái cũ)
  setUp(() async {
    store = LocalStore();
    await store.initForTest();
    services = Services.forTest(store);
    store.put(E.appSettings, {'baseCurrencyCode': 'VND', 'financeMonthStartDay': 1, 'firstDayOfWeek': 1});
  });

  Future<void> settle(WidgetTester t, [int n = 60]) async {
    for (var i = 0; i < n; i++) {
      await t.pump(const Duration(milliseconds: 16));
    }
  }

  Future<void> open(WidgetTester t, String view) async {
    store.setMeta('scheduleView', view);
    t.view.physicalSize = const Size(390 * 3, 844 * 3);
    t.view.devicePixelRatio = 3;
    addTearDown(t.view.reset);
    await t.pumpWidget(
      ProviderScope(
        child: MaterialApp(
          theme: buildTheme(Brightness.light, AppColors.seeds.first),
          locale: const Locale('vi'),
          supportedLocales: const [Locale('vi')],
          localizationsDelegates: const [GlobalMaterialLocalizations.delegate, GlobalWidgetsLocalizations.delegate, GlobalCupertinoLocalizations.delegate],
          home: const SchedulePage(),
        ),
      ),
    );
    await settle(t);
  }

  String title(DateTime m) => 'Tháng ${m.month}, ${m.year}';
  Finder pager() => find.byType(PageView);
  double pagerHeight(WidgetTester t) => t.getSize(pager()).height;
  double pageX(WidgetTester t) => (t.widget<PageView>(pager()).controller!.page ?? 0);

  testWidgets('SW01 tháng: kéo dở trang dịch theo tay, thả ít thì về, thả quá nửa sang tháng kế, tiêu đề đồng bộ', (t) async {
    await open(t, '2');
    expect(find.text(title(now)), findsOneWidget);
    final p0 = pageX(t);

    final g = await t.startGesture(t.getCenter(pager()));
    await g.moveBy(const Offset(-20, 0));
    await t.pump(const Duration(milliseconds: 16));
    await g.moveBy(const Offset(-60, 0));
    await t.pump(const Duration(milliseconds: 16));
    expect(pageX(t), greaterThan(p0 + 0.1), reason: 'trang đi theo ngón tay khi đang kéo');
    expect(pageX(t), lessThan(p0 + 0.5));
    // Thả chậm khi mới kéo ít → về tháng cũ
    await t.pump(const Duration(milliseconds: 300));
    await g.up();
    await settle(t);
    expect(pageX(t), p0);
    expect(find.text(title(now)), findsOneWidget);

    // Vuốt hẳn sang trái → tháng sau
    await t.fling(pager(), const Offset(-300, 0), 1200);
    await settle(t);
    expect(pageX(t), p0 + 1);
    expect(find.text(title(DateTime(now.year, now.month + 1))), findsOneWidget);
    expect(t.takeException(), isNull);

    // Vuốt liên tiếp 3 lần về trước → mỗi lần đúng một tháng
    for (var i = 0; i < 3; i++) {
      await t.fling(pager(), const Offset(300, 0), 1200);
      await settle(t, 10);
    }
    await settle(t);
    expect(pageX(t), p0 - 2);
    expect(find.text(title(DateTime(now.year, now.month - 2))), findsOneWidget);
  });

  testWidgets('SW02 tháng: nút ‹ › và Hôm nay trượt pager tới đúng tháng', (t) async {
    await open(t, '2');
    final p0 = pageX(t);
    await t.tap(find.byIcon(Icons.chevron_right_rounded));
    await t.pump(const Duration(milliseconds: 16));
    await t.pump(const Duration(milliseconds: 120));
    expect(pageX(t), inExclusiveRange(p0, p0 + 1), reason: 'nút cũng trượt trang (không nhảy cứng)');
    await settle(t);
    expect(pageX(t), p0 + 1);
    expect(find.text(title(DateTime(now.year, now.month + 1))), findsOneWidget);
    await t.tap(find.byIcon(Icons.chevron_right_rounded));
    await settle(t);
    await t.tap(find.byIcon(Icons.chevron_right_rounded));
    await settle(t);
    expect(pageX(t), p0 + 3);
    await t.tap(find.byIcon(Icons.today_rounded));
    await settle(t);
    expect(pageX(t), p0, reason: 'Hôm nay quay về tháng hiện tại (xa thì nhảy tới liền kề rồi trượt)');
    expect(find.text(title(now)), findsOneWidget);
    expect(t.takeException(), isNull);
  });

  testWidgets('SW03 tháng: chiều cao nội suy giữa tháng 5 và 6 hàng khi đang kéo', (t) async {
    await open(t, '2');
    // Tìm một tháng kế tiếp có số hàng khác tháng hiện tại (luôn có trong vài tháng)
    int rows(DateTime m) => (((m.weekday - 1) % 7 + DateTime(m.year, m.month + 1, 0).day) / 7).ceil();
    var k = 0;
    while (rows(DateTime(now.year, now.month + k)) == rows(DateTime(now.year, now.month + k + 1))) {
      k++;
    }
    for (var i = 0; i < k; i++) {
      await t.tap(find.byIcon(Icons.chevron_right_rounded));
      await settle(t);
    }
    final h0 = pagerHeight(t);
    final g = await t.startGesture(t.getCenter(pager()));
    await g.moveBy(const Offset(-20, 0));
    await t.pump(const Duration(milliseconds: 16));
    await g.moveBy(const Offset(-150, 0));
    await t.pump(const Duration(milliseconds: 16));
    final mid = pagerHeight(t);
    await g.moveBy(const Offset(-100, 0));
    await t.pump(const Duration(milliseconds: 16));
    await g.up();
    await settle(t);
    final h1 = pagerHeight(t);
    expect(h1, isNot(h0));
    expect(mid, inExclusiveRange(h0 < h1 ? h0 : h1, h0 < h1 ? h1 : h0), reason: 'chiều cao đi theo vị trí trang, không bật cứng');
    expect(t.takeException(), isNull);
  });

  testWidgets('SW04 ngày: dải tuần trượt theo tay, giữ cùng thứ trong tuần mới', (t) async {
    await open(t, '0');
    final p0 = pageX(t);
    final g = await t.startGesture(t.getCenter(pager()));
    await g.moveBy(const Offset(20, 0));
    await t.pump(const Duration(milliseconds: 16));
    await g.moveBy(const Offset(60, 0));
    await t.pump(const Duration(milliseconds: 16));
    expect(pageX(t), lessThan(p0 - 0.1), reason: 'dải tuần đi theo ngón tay');
    await g.moveBy(const Offset(200, 0));
    await g.up();
    await settle(t);
    expect(pageX(t), p0 - 1);
    final prev = DateTime(now.year, now.month, now.day - 7);
    expect(find.text(title(prev)), findsOneWidget);
    // Nút Hôm nay quay lại tuần này
    await t.tap(find.byIcon(Icons.today_rounded));
    await settle(t);
    expect(pageX(t), p0);
    expect(t.takeException(), isNull);
  });

  testWidgets('SW05 đổi kiểu xem Tháng ↔ Ngày ↔ Tuần không lỗi, tháng giữ đúng', (t) async {
    await open(t, '2');
    await t.tap(find.byTooltip('Ngày'));
    await settle(t);
    await t.tap(find.byTooltip('Cả tuần'));
    await settle(t);
    expect(find.byType(PageView), findsNothing, reason: 'lưới tuần giữ cử chỉ riêng (kéo đổi giờ)');
    await t.tap(find.byTooltip('Tháng'));
    await settle(t);
    expect(find.text(title(now)), findsOneWidget);
    expect(t.takeException(), isNull);
  });
}
