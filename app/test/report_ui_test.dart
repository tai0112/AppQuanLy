// Màn Báo cáo 4 tab (Master plan Phase 4–6): dựng mọi khối ở mọi tab không lỗi / không tràn (màn hẹp, chữ lớn, tối),
// bộ lọc dùng chung, chế độ bảng thay biểu đồ, ẩn số tiền, tuỳ chỉnh bố cục lưu theo tài khoản, các trang con mở được.
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hive_ce/hive.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'package:lht_money/core/theme.dart';
import 'package:lht_money/data/local_store.dart';
import 'package:lht_money/data/report/report_config.dart';
import 'package:lht_money/data/report/report_engine.dart';
import 'package:lht_money/features/registry.dart';
import 'package:lht_money/features/report/report_pages.dart';
import 'package:lht_money/features/stats.dart';
import 'package:lht_money/providers.dart';

void main() {
  late LocalStore store;
  final today = DateTime.now();
  final d0 = DateTime(today.year, today.month, today.day);

  // Kho mở MỘT lần cho cả file: ghi Hive trong testWidgets (fakeAsync) không hoàn tất → đóng Hive giữa các ca sẽ treo.
  late Directory dir;
  setUpAll(() async {
    await initializeDateFormatting('vi');
    dir = await Directory.systemTemp.createTemp('lht_report_ui');
    Hive.init(dir.path);
  });
  // ProviderScope huỷ kho khi tháo cây → mỗi ca một LocalStore mới trên cùng các box; dữ liệu chỉ tạo lần đầu
  setUp(() async {
    store = LocalStore();
    await store.initForTest(filesDir: '${dir.path}/f');
    services = Services.forTest(store);
    ReportEngine.clearCache();
    if (store.all(E.transactions).isNotEmpty) return;
    store.put(E.appSettings, {'baseCurrencyCode': 'VND', 'financeMonthStartDay': 1, 'firstDayOfWeek': 1});
    store.put(E.currencies, {'code': 'VND', 'name': 'VND', 'symbol': '₫', 'decimals': 0, 'symbolPosition': 1, 'isBase': true});
    final acc = store.put(E.accounts, {'name': 'Tiền mặt', 'type': 1, 'currencyCode': 'VND', 'openingBalance': 5000000, 'includeInTotal': true})['id'];
    final food = store.put(E.categories, {'name': 'Ăn uống', 'type': 1, 'color': '#E5484D'})['id'];
    store.put(E.categories, {'name': 'Phở', 'type': 1, 'parentId': food});
    final house = store.put(E.categories, {'name': 'Nhà ở', 'type': 1})['id'];
    final salary = store.put(E.categories, {'name': 'Lương', 'type': 2})['id'];
    for (var i = 0; i < 120; i++) {
      final d = d0.subtract(Duration(days: i));
      store.put(E.transactions, {
        'type': 1,
        'amount': 50000 + (i % 7) * 10000,
        'currencyCode': 'VND',
        'accountId': acc,
        'categoryId': food,
        'location': i.isEven ? 'Quán A' : null,
        'occurredAt': d.add(const Duration(hours: 12)).toIso8601String(),
      }, notify: false);
      if (d.day == 5) {
        store.put(E.transactions, {
          'type': 1,
          'amount': 3000000,
          'currencyCode': 'VND',
          'accountId': acc,
          'categoryId': house,
          'occurredAt': d.toIso8601String(),
        }, notify: false);
        store.put(E.transactions, {
          'type': 2,
          'amount': 15000000,
          'currencyCode': 'VND',
          'accountId': acc,
          'categoryId': salary,
          'occurredAt': d.toIso8601String(),
        }, notify: false);
      }
    }
    store.put(E.savingsJars, {'name': 'Du lịch', 'targetAmount': 10000000, 'currencyCode': 'VND', 'plannedMonthlyAmount': 1000000}, notify: false);
    store.put(E.debts, {
      'kind': 2,
      'person': 'Bạn B',
      'amount': 2000000,
      'currencyCode': 'VND',
      'occurredAt': d0.toIso8601String(),
      'dueDate': d0.add(const Duration(days: 10)).toIso8601String(),
    }, notify: false);
    store.commit();
  });

  Widget app(Widget home, {Brightness b = Brightness.light, double textScale = 1}) => ProviderScope(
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

  Future<void> walkTabs(WidgetTester t) async {
    for (final tab in reportTabs) {
      await t.tap(find.text(tab).first);
      await frames(t);
      // Cuộn hết tab để mọi khối được dựng & vẽ
      final sc = find.byType(SingleChildScrollView).last;
      for (var i = 0; i < 8; i++) {
        await t.drag(sc, const Offset(0, -600), warnIfMissed: false);
        await frames(t, 6);
      }
      expect(t.takeException(), isNull, reason: 'tab $tab');
    }
  }

  void setSize(WidgetTester t, double w, double h) {
    t.view.physicalSize = Size(w * 3, h * 3);
    t.view.devicePixelRatio = 3;
    addTearDown(t.view.reset);
  }

  testWidgets('4 tab dựng mọi khối mặc định không lỗi (360×800)', (t) async {
    setSize(t, 360, 800);
    await t.pumpWidget(app(const StatsPage()));
    await frames(t, 60);
    for (final tab in reportTabs) {
      expect(find.text(tab), findsWidgets);
    }
    expect(find.text('Chỉ số chính'), findsOneWidget);
    await walkTabs(t);
  });

  testWidgets('Màn hẹp 320, chữ 1.3×, nền tối: không tràn', (t) async {
    setSize(t, 320, 640);
    await t.pumpWidget(app(const StatsPage(), b: Brightness.dark, textScale: 1.3));
    await frames(t, 60);
    await walkTabs(t);
  });

  testWidgets('Đổi kỳ Năm / Quý / Tuần & bộ lọc chỉ chi: không lỗi, tiêu đề đúng', (t) async {
    setSize(t, 400, 860);
    await t.pumpWidget(app(const StatsPage()));
    await frames(t, 40);
    await t.tap(find.text('Năm').first);
    await frames(t);
    expect(find.text('Năm ${today.year}'), findsOneWidget);
    await t.tap(find.text('Dòng tiền').first);
    await frames(t);
    expect(find.text('Lịch chi tiêu'), findsOneWidget);
    expect(t.takeException(), isNull);
    await t.tap(find.text('Quý').first);
    await frames(t);
    await t.tap(find.text('Tuần').first);
    await frames(t);
    await t.ensureVisible(find.text('Thu & chi'));
    await frames(t, 10);
    await t.tap(find.text('Thu & chi'));
    await frames(t);
    expect(find.text('Chỉ chi'), findsOneWidget);
    expect(find.text('Đặt lại'), findsOneWidget);
    await t.ensureVisible(find.text('Đặt lại'));
    await frames(t, 10);
    await t.tap(find.text('Đặt lại'));
    await frames(t);
    expect(find.text('Thu & chi'), findsOneWidget);
    expect(t.takeException(), isNull);
  });

  testWidgets('Ẩn số tiền: KPI hiện ••••••', (t) async {
    setSize(t, 400, 860);
    // Bật sẵn công tắc riêng tư dùng chung với trang chủ (bấm nút trong test sẽ chạy đồng bộ thật)
    await t.runAsync(() async => HomeLayout.of(store).copyWith(hideMoney: true).save(store));
    await t.pumpWidget(app(const StatsPage()));
    await frames(t, 40);
    expect(find.text('••••••'), findsWidgets);
    expect(find.byTooltip('Hiện số tiền'), findsOneWidget);
    await t.runAsync(() async => HomeLayout.of(store).copyWith(hideMoney: false).save(store));
  });

  testWidgets('Chế độ bảng thay biểu đồ ở khối Chỉ số chính', (t) async {
    setSize(t, 400, 860);
    await t.pumpWidget(app(const StatsPage()));
    await frames(t, 40);
    await t.tap(find.byTooltip('Xem dạng bảng').first);
    await frames(t);
    expect(find.text('Tỷ lệ tiết kiệm'), findsOneWidget);
    expect(find.byTooltip('Xem biểu đồ'), findsOneWidget);
  });

  testWidgets('Tuỳ chỉnh: ẩn khối được lưu theo tài khoản; Mặc định khôi phục', (t) async {
    setSize(t, 400, 860);
    await t.pumpWidget(app(const StatsPage()));
    await frames(t, 40);
    await t.tap(find.byTooltip('Tuỳ chỉnh báo cáo'));
    await frames(t);
    await t.tap(find.widgetWithText(ListTile, 'Nhận xét nhanh').hitTestable());
    await frames(t);
    await t.tap(find.descendant(of: find.widgetWithText(ListTile, 'Nhận xét nhanh'), matching: find.byType(Checkbox)));
    await frames(t);
    expect(ReportConfigRepo(store, '').load().visible('insights'), isFalse);
    await t.tap(find.text('Mặc định'));
    await frames(t);
    expect(ReportConfigRepo(store, '').load().visible('insights'), isTrue);
    expect(t.takeException(), isNull);
  });

  testWidgets('Mở từ biểu đồ trang chủ với loại Thu → tab Danh mục, loại Thu', (t) async {
    setSize(t, 400, 860);
    await t.pumpWidget(app(StatsPage(initialMonth: d0, initialType: 2)));
    await frames(t, 40);
    expect(find.text('Cơ cấu danh mục'), findsOneWidget);
    expect(find.text('Tổng thu'), findsOneWidget);
    expect(t.takeException(), isNull);
  });

  testWidgets('Trang con: Sức khỏe, Mô phỏng, Phân loại chi phí mở được', (t) async {
    setSize(t, 400, 860);
    await t.pumpWidget(app(const StatsPage()));
    await frames(t, 40);
    await t.drag(find.byType(SingleChildScrollView).last, const Offset(0, -2000));
    await frames(t);
    await t.ensureVisible(find.text('Sức khỏe tài chính'));
    await frames(t, 10);
    await t.tap(find.text('Sức khỏe tài chính'));
    await frames(t, 50);
    expect(find.text('Từng tiêu chí'), findsOneWidget);
    expect(t.takeException(), isNull);
    await t.tap(find.byType(BackButton));
    await frames(t, 40);
    await t.tap(find.text('Dòng tiền').first);
    await frames(t);
    await t.drag(find.byType(SingleChildScrollView).last, const Offset(0, -1500));
    await frames(t);
    await t.ensureVisible(find.text('Mô phỏng'));
    await frames(t, 10);
    await t.tap(find.text('Mô phỏng'));
    await frames(t, 50);
    expect(find.text('Mô phỏng dòng tiền'), findsOneWidget);
    await t.enterText(find.byType(TextField).first, '2000000');
    await frames(t);
    expect(find.textContaining('So với cơ sở'), findsOneWidget);
    expect(t.takeException(), isNull);
    await t.tap(find.byType(BackButton));
    await frames(t, 40);
    await t.drag(find.byType(SingleChildScrollView).last, const Offset(0, -1500));
    await frames(t);
    await t.ensureVisible(find.text('Phân loại'));
    await frames(t, 10);
    await t.tap(find.text('Phân loại'));
    await frames(t, 50);
    expect(find.text('Phân loại chi phí'), findsOneWidget);
    expect(t.takeException(), isNull);
  });
}
