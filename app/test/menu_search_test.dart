// Menu: tìm chức năng không dấu / từ đồng nghĩa, chỉ trong danh sách được phép; nhóm Tài chính / Cuộc sống / Kết nối / Hệ thống;
// lối tắt giữ theo cấu hình cũ; không có kết quả → gợi ý + xoá tìm kiếm.
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hive_ce/hive.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'package:lht_money/core/theme.dart';
import 'package:lht_money/data/local_store.dart';
import 'package:lht_money/features/home.dart';
import 'package:lht_money/features/registry.dart';
import 'package:lht_money/features/shell.dart';
import 'package:lht_money/providers.dart';

void main() {
  group('tìm chức năng', () {
    final userVisible = features.where((f) => !f.adminOnly && f.id != 'home').toList();
    List<String> ids(String q) => searchFeatures(userVisible, q).map((f) => f.id).toList();

    test('có dấu / không dấu / hoa thường / nhiều khoảng trắng cho cùng kết quả', () {
      expect(ids('Công nợ'), ['debts']);
      expect(ids('cong no'), ['debts']);
      expect(ids('  CONG   NO '), ['debts']);
    });
    test('từ đồng nghĩa', () {
      expect(ids('khoản vay'), contains('debts'));
      expect(ids('tiet kiem').first, 'jars');
      expect(ids('net worth'), ['networth']);
      expect(ids('sinh nhật'), contains('important'));
      expect(ids('đinh ky'), contains('recurring'), reason: 'đ → d');
    });
    test('khớp tên xếp trước khớp từ đồng nghĩa', () {
      expect(ids('tai').first, anyOf('accounts', 'networth'));
      expect(ids('lich').first, 'schedule');
    });
    test('không lộ chức năng ngoài quyền', () {
      expect(ids('quan tri'), isEmpty);
      expect(searchFeatures(features, 'quan tri').map((f) => f.id), contains('admin'));
    });
    test('mọi chức năng đều có nhóm và từ khoá', () {
      for (final f in features) {
        expect(f.keywords, isNotEmpty, reason: f.id);
      }
      expect(features.where((f) => f.group == FeatureGroup.finance).map((f) => f.id), containsAll(['transactions', 'debts', 'jars', 'networth']));
    });
  });

  group('trang Menu', () {
    late LocalStore store;
    setUpAll(() => initializeDateFormatting('vi'));
    setUp(() async {
      final dir = await Directory.systemTemp.createTemp('lht_menu');
      Hive.init(dir.path);
      for (final b in ['records', 'meta', 'file_meta', 'local_files', 'outbox']) {
        if (Hive.isBoxOpen(b)) await Hive.box<String>(b).clear();
      }
      if (Hive.isBoxOpen('dirty')) await Hive.box<int>('dirty').clear();
      store = LocalStore();
      await store.initForTest(filesDir: '${dir.path}/f');
      services = Services.forTest(store);
      store.put(E.appSettings, {'baseCurrencyCode': 'VND', 'financeMonthStartDay': 1});
      store.put(E.currencies, {'code': 'VND', 'name': 'VND', 'symbol': '₫', 'decimals': 0, 'isBase': true});
      MenuLayout(MenuLayout.defaultTabs, ['debts', 'love']).save(store);
    });

    Widget wrap(Widget home) => ProviderScope(
      child: MaterialApp(
        theme: buildTheme(Brightness.light, AppColors.seeds.first),
        locale: const Locale('vi'),
        supportedLocales: const [Locale('vi')],
        localizationsDelegates: const [GlobalMaterialLocalizations.delegate, GlobalWidgetsLocalizations.delegate, GlobalCupertinoLocalizations.delegate],
        home: home,
      ),
    );

    Future<void> frames(WidgetTester t, [int n = 50]) async {
      for (var i = 0; i < n; i++) {
        await t.pump(const Duration(milliseconds: 16));
      }
    }

    void phone(WidgetTester t, {double w = 360, double h = 2600}) {
      t.view.physicalSize = Size(w * 3, h * 3);
      t.view.devicePixelRatio = 3;
      addTearDown(t.view.reset);
    }

    testWidgets('nhóm + lối tắt theo cấu hình; tìm "khoan vay" → Công nợ; không có kết quả → gợi ý', (t) async {
      phone(t);
      await t.pumpWidget(wrap(const MenuPage()));
      await frames(t);
      expect(find.text('Lối tắt của bạn'), findsOneWidget);
      for (final g in ['Tài chính', 'Cuộc sống', 'Kết nối', 'Hệ thống']) {
        expect(find.text(g), findsOneWidget);
      }
      expect(find.text('Quản trị'), findsNothing, reason: 'khách không thấy mục quản trị');
      expect(find.text('Công nợ'), findsNWidgets(2), reason: 'lối tắt + nhóm Tài chính');

      await t.enterText(find.byType(TextField), 'khoan vay');
      await frames(t);
      expect(find.text('Lối tắt của bạn'), findsNothing);
      expect(find.byType(FeatureTile), findsOneWidget);
      expect(find.text('Công nợ'), findsOneWidget);

      await t.enterText(find.byType(TextField), 'xyz');
      await frames(t);
      expect(find.textContaining('Không thấy chức năng'), findsOneWidget);
      await t.tap(find.widgetWithText(TextButton, 'Xoá tìm kiếm'));
      await frames(t);
      expect(find.text('Tài chính'), findsOneWidget);
      expect(t.takeException(), isNull);
    });

    testWidgets('màn hẹp 320dp, chữ 1.3: không tràn', (t) async {
      phone(t, w: 320);
      await t.pumpWidget(
        wrap(
          Builder(
            builder: (c) => MediaQuery(
              data: MediaQuery.of(c).copyWith(textScaler: const TextScaler.linear(1.3)),
              child: const MenuPage(),
            ),
          ),
        ),
      );
      await frames(t);
      expect(t.takeException(), isNull);
    });
  });
}
