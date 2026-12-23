// Cài đặt phân cấp (SE01–SE12): trang chính chỉ còn nhóm, trang con theo nhóm, tìm kiếm xuyên trang (tên cũ, không dấu,
// nhiều từ), mở đúng trang + cuộn tới mục, không tự bật công tắc, ẩn mục theo quyền, giữ cấu hình, không tràn ở 320dp chữ lớn.
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:hive_ce/hive.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'package:lht_money/app.dart' show router;
import 'package:lht_money/core/theme.dart';
import 'package:lht_money/data/local_store.dart';
import 'package:lht_money/data/recent_photo.dart';
import 'package:lht_money/data/tx_entry.dart';
import 'package:lht_money/providers.dart';

late LocalStore store;

/// Một container cho cả file: Session là dịch vụ dùng chung, huỷ ProviderScope sẽ huỷ luôn Session.
late ProviderContainer container;

Future<GoRouter> _open(WidgetTester t, String location, {double width = 360, double scale = 1}) async {
  t.view.physicalSize = Size(width * 3, 800 * 3);
  t.view.devicePixelRatio = 3;
  addTearDown(t.view.reset);
  final r = GoRouter(routes: router.configuration.routes, initialLocation: location);
  await t.pumpWidget(
    UncontrolledProviderScope(
      container: container,
      child: MaterialApp.router(
        theme: buildTheme(Brightness.light, AppColors.seeds.first),
        locale: const Locale('vi'),
        supportedLocales: const [Locale('vi')],
        localizationsDelegates: const [GlobalMaterialLocalizations.delegate, GlobalWidgetsLocalizations.delegate, GlobalCupertinoLocalizations.delegate],
        builder: (c, child) => MediaQuery(
          data: MediaQuery.of(c).copyWith(textScaler: TextScaler.linear(scale)),
          child: child!,
        ),
        routerConfig: r,
      ),
    ),
  );
  await _frames(t);
  return r;
}

Future<void> _frames(WidgetTester t, [int n = 40]) async {
  for (var i = 0; i < n; i++) {
    await t.pump(const Duration(milliseconds: 16));
  }
}

Future<void> _close(WidgetTester t, GoRouter r) async {
  await t.pumpWidget(const SizedBox());
  await t.pump(const Duration(seconds: 2));
  r.dispose();
}

Future<void> _search(WidgetTester t, String q) async {
  await t.enterText(find.byType(TextField).first, q);
  await _frames(t, 30);
}

/// Tiêu đề các dòng kết quả đang hiện.
List<String> _texts(WidgetTester t) => t.widgetList<Text>(find.byType(Text)).map((w) => w.data ?? '').toList();

void main() {
  setUpAll(() async {
    await initializeDateFormatting('vi');
    final dir = await Directory.systemTemp.createTemp('lht_settings_v2');
    Hive.init(dir.path);
    store = LocalStore();
    await store.initForTest();
    services = Services.forTest(store);
    container = ProviderContainer();
    store.put(E.appSettings, {
      'id': 'settings-1',
      'baseCurrencyCode': 'VND',
      'financeMonthStartDay': 5,
      'firstDayOfWeek': 1,
      'theme': 'dark',
      'primaryColor': '#D6409F',
    });
    store.put(E.currencies, {'id': 'cur-vnd', 'code': 'VND', 'name': 'VND', 'symbol': '₫', 'decimals': 0, 'symbolPosition': 1, 'isBase': true});
    store.put(E.accounts, {'id': 'acc-1', 'name': 'Ví tiền mặt', 'type': 1, 'currencyCode': 'VND', 'openingBalance': 0, 'sortOrder': 0});
  });

  testWidgets('Đăng nhập, đăng ký và cài đặt không hiển thị địa chỉ API đã lưu', (t) async {
    final previous = store.meta('apiUrl');
    const address = 'https://private.example.test:8443';
    store.setMeta('apiUrl', address);
    try {
      for (final loc in ['/login', '/register', '/settings/g/data', '/settings']) {
        final r = await _open(t, loc, width: 320, scale: 1.3);
        if (loc == '/settings') await _search(t, 'dia chi may chu');
        if (loc == '/login' || loc == '/register') {
          expect(find.text('Mật khẩu'), findsOneWidget);
          expect(find.byType(Checkbox), loc == '/register' ? findsOneWidget : findsNothing);
        }
        expect(find.textContaining('private.example.test'), findsNothing, reason: loc);
        expect(find.text('Máy chủ'), findsNothing, reason: loc);
        expect(find.textContaining('Máy chủ:'), findsNothing, reason: loc);
        expect(t.takeException(), isNull, reason: loc);
        await _close(t, r);
      }
      expect(store.meta('apiUrl'), address);
    } finally {
      store.setMeta('apiUrl', previous);
    }
  });

  testWidgets('ST02/ST13/ST14: trang chính chỉ có hồ sơ + tìm kiếm + danh sách nhóm; không công tắc chi tiết, không mục quản trị', (t) async {
    final r = await _open(t, '/settings');
    for (final g in ['Giao dịch', 'Giao diện', 'Lịch & nhắc nhở', 'Thông báo', 'Quyền riêng tư', 'Dữ liệu & đồng bộ', 'Giới thiệu']) {
      expect(find.text(g), findsOneWidget, reason: g);
    }
    expect(find.text('Quản trị'), findsNothing, reason: 'khách không thấy quản trị');
    expect(find.byType(Switch), findsNothing, reason: 'trang chính không dựng công tắc chi tiết');
    expect(find.text('Màu nhấn'), findsNothing, reason: 'bảng màu nằm ở trang Giao diện');
    expect(find.text('Đang dùng offline'), findsOneWidget, reason: 'thẻ hồ sơ khách');
    expect(t.takeException(), isNull);
    await _close(t, r);
  });

  testWidgets('ST06/ST07/ST08/ST11: tìm tên cũ, không dấu, nhiều từ; kết quả có đường dẫn nhóm; không thấy → thông báo gọn', (t) async {
    final r = await _open(t, '/settings');
    await _search(t, 'nguon tien');
    expect(find.text('Tài khoản mặc định'), findsOneWidget, reason: 'tên cũ "Nguồn tiền mặc định"');
    expect(find.text('Giao dịch'), findsWidgets, reason: 'breadcrumb');
    await _search(t, 'anh');
    final anh = _texts(t);
    expect(anh, containsAll(['Ảnh gần nhất', 'Lưu ảnh hoá đơn', 'Đồng bộ']));
    expect(anh, contains('Giao dịch › Quét hoá đơn'));
    await _search(t, 'ngay le');
    expect(find.text('Ngày nghỉ lễ'), findsOneWidget);
    await _search(t, 'mau');
    expect(_texts(t), containsAll(['Màu nhấn', 'Banner']));
    await _search(t, 'ĐÍNH KÈM ảnh');
    expect(find.text('Lưu ảnh hoá đơn'), findsOneWidget, reason: 'tên cũ có dấu, hoa thường');
    await _search(t, 'phan quyen');
    expect(find.text('Phân quyền'), findsNothing, reason: 'ST14: tìm kiếm không lộ mục quản trị');
    await _search(t, 'zzqqxx');
    expect(find.text('Không tìm thấy cài đặt'), findsOneWidget);
    expect(t.takeException(), isNull);
    await _close(t, r);
  });

  testWidgets('ST09/ST10/ST12: bấm kết quả → mở đúng trang nhóm, cuộn tới mục; không tự bật; quay lại giữ từ khoá', (t) async {
    final r = await _open(t, '/settings');
    final before = RecentPhotoPrefs.enabled(store);
    await _search(t, 'anh gan nhat');
    await t.tap(find.text('Ảnh gần nhất'));
    await _frames(t, 80);
    expect(find.widgetWithText(AppBar, 'Giao dịch'), findsOneWidget);
    expect(find.text('Ảnh gần nhất').hitTestable(), findsOneWidget, reason: 'đã cuộn tới mục');
    expect(find.text('Quét hoá đơn'.toUpperCase()), findsOneWidget, reason: 'tiểu mục');
    expect(RecentPhotoPrefs.enabled(store), before, reason: 'không tự bật / không xin quyền');
    r.pop();
    await _frames(t, 40);
    expect(find.text('anh gan nhat'), findsOneWidget, reason: 'giữ từ khoá khi quay lại');
    expect(find.text('Ảnh gần nhất'), findsOneWidget);
    await _close(t, r);
  });

  testWidgets('ST17/ST19/ST23: trang Giao diện / Giao dịch đọc đúng cấu hình đang lưu (không reset)', (t) async {
    final r = await _open(t, '/settings/g/tx');
    expect(find.text('Ngày 5'), findsOneWidget, reason: 'tháng tài chính giữ nguyên');
    expect(find.text('Tài khoản đầu tiên'), findsOneWidget);
    await _close(t, r);
    final r2 = await _open(t, '/settings/g/look');
    expect(find.text('Tối'), findsOneWidget);
    expect(find.text('Màu nhấn'), findsOneWidget);
    expect(find.text('Rung phản hồi'), findsOneWidget);
    final s = store.all(E.appSettings).first;
    expect(s['theme'], 'dark');
    expect(s['primaryColor'], '#D6409F');
    await _close(t, r2);
  });

  testWidgets('ST15: có quyền quản trị → nhóm Quản trị chỉ gồm mục đúng quyền; nhóm không có → trang báo không có quyền', (t) async {
    container.read(sessionProvider).codes = {'QUAN_TRI.BAO_CAO'};
    final r3 = await _open(t, '/settings/g/admin');
    // Chưa đăng nhập: can() chỉ theo quyền offline → mục cần quyền riêng (Báo cáo, Phân quyền, Giá) ẩn; nhật ký theo isAdmin như cũ
    expect(find.text('Nhật ký hệ thống & API'), findsOneWidget);
    expect(find.text('Báo cáo vi phạm'), findsNothing);
    expect(find.text('Phân quyền'), findsNothing);
    expect(find.text('Giá thị trường'), findsNothing);
    container.read(sessionProvider).codes = {};
    await _close(t, r3);
    final r4 = await _open(t, '/settings/g/admin');
    expect(find.text('Không có mục cài đặt này'), findsOneWidget);
    await _close(t, r4);
  });

  testWidgets('ST03: nhóm Tài khoản cho khách → Đăng nhập / Tạo tài khoản', (t) async {
    final r = await _open(t, '/settings/g/account');
    expect(find.text('Đăng nhập'), findsOneWidget);
    expect(find.text('Tạo tài khoản'), findsOneWidget);
    expect(find.text('Đăng xuất'), findsNothing);
    await _close(t, r);
  });

  testWidgets('ST33/ST34: mọi trang nhóm đọc được ở 320dp chữ 2.0 và 360dp chữ 1.3 — không tràn', (t) async {
    for (final (w, k) in const [(320.0, 2.0), (360.0, 1.3), (320.0, 1.0)]) {
      for (final loc in [
        '/settings',
        '/settings/g/account',
        '/settings/g/tx',
        '/settings/g/look',
        '/settings/g/calendar',
        '/settings/g/privacy',
        '/settings/g/data',
        '/settings/g/about',
      ]) {
        final r = await _open(t, loc, width: w, scale: k);
        expect(t.takeException(), isNull, reason: '$loc @${w}dp ×$k');
        await _close(t, r);
      }
    }
  });

  testWidgets('ST22/ST26: bật / tắt "Gợi ý ghi chú" ghi đúng khoá cũ (txScanNote)', (t) async {
    final r = await _open(t, '/settings/g/tx');
    expect(TxEntry.scanFillsNote(store), isTrue);
    await t.scrollUntilVisible(find.text('Gợi ý ghi chú'), 200, scrollable: find.byType(Scrollable).first);
    await _frames(t, 10);
    await t.runAsync(() async {
      await t.tap(find.text('Gợi ý ghi chú'));
      await Future<void>.delayed(const Duration(milliseconds: 50));
    });
    await _frames(t, 10);
    expect(store.meta('txScanNote'), 'off');
    expect(TxEntry.scanFillsNote(store), isFalse);
    await t.runAsync(() async {
      await t.tap(find.text('Gợi ý ghi chú'));
      await Future<void>.delayed(const Duration(milliseconds: 50));
    });
    await _frames(t, 10);
    expect(TxEntry.scanFillsNote(store), isTrue);
    await _close(t, r);
  });
}
