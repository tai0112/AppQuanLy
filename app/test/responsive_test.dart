// Màn hẹp & chữ lớn: dựng các màn chính với FONT THẬT của app (BeVietnamPro) ở 320dp chữ 1.0 và 360dp chữ 1.3,
// không được tràn (RenderFlex overflow). Dùng chung bộ dữ liệu lớn của screens_perf_test.
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hive_ce/hive.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'package:lht_money/core/theme.dart';
import 'package:lht_money/data/local_store.dart';
import 'package:lht_money/features/accounts.dart';
import 'package:lht_money/features/budgets.dart';
import 'package:lht_money/features/chat.dart';
import 'package:lht_money/features/categories.dart';
import 'package:lht_money/features/debts.dart';
import 'package:lht_money/features/home.dart';
import 'package:lht_money/features/important_dates.dart';
import 'package:lht_money/features/jars.dart';
import 'package:lht_money/features/net_worth.dart';
import 'package:lht_money/features/recurring.dart';
import 'package:lht_money/features/rental.dart';
import 'package:lht_money/features/reminders.dart';
import 'package:lht_money/features/schedule.dart';
import 'package:lht_money/features/settings.dart';
import 'package:lht_money/features/shell.dart';
import 'package:lht_money/features/social.dart';
import 'package:lht_money/features/stats.dart';
import 'package:lht_money/features/transactions.dart';
import 'package:lht_money/providers.dart';

import 'screens_perf_test.dart' as perf;

Future<void> _loadAppFont() async {
  final loader = FontLoader('BeVietnamPro');
  for (final w in ['Regular', 'Medium', 'SemiBold', 'Bold', 'ExtraBold']) {
    final bytes = File('assets/fonts/BeVietnamPro-$w.ttf').readAsBytesSync();
    loader.addFont(Future.value(ByteData.sublistView(bytes)));
  }
  await loader.load();
}

void main() {
  setUpAll(() async {
    await initializeDateFormatting('vi');
    await _loadAppFont();
    final dir = await Directory.systemTemp.createTemp('lht_responsive');
    Hive.init(dir.path);
    perf.store = LocalStore();
    await perf.store.initForTest();
    services = Services.forTest(perf.store);
    await perf.seed();
  });

  final screens = <String, Widget Function()>{
    'Trang chủ': () => const HomePage(),
    'Menu': () => const MenuPage(),
    'Giao dịch': () => const TransactionsPage(),
    'Thêm giao dịch': () => const TransactionEditPage(type: 1),
    'Thống kê': () => const StatsPage(),
    'Tài khoản': () => const AccountsPage(),
    'Danh mục': () => const CategoriesPage(),
    'Định mức': () => const BudgetsPage(),
    'Hũ tiết kiệm': () => const JarsPage(),
    'Chi tiết hũ': () => JarDetailPage(id: perf.jarId),
    'Công nợ': () => const DebtsPage(),
    'Tài sản ròng': () => const NetWorthPage(),
    'Định kỳ': () => const RecurringPage(),
    'Nhắc nhở': () => const RemindersPage(),
    'Lịch trình': () => const SchedulePage(),
    'Ngày quan trọng': () => const ImportantDatesPage(),
    'Chi tiết lịch trình': () => EventDetailPage(id: perf.eventId),
    'Cài đặt': () => const SettingsPage(),
    // UI 2.0: các trang Cài đặt con + form toàn trang (FM38/FM39, ST34)
    'Cài đặt › Giao dịch': () => const SettingsGroupPage(id: 'tx'),
    'Cài đặt › Giao diện': () => const SettingsGroupPage(id: 'look'),
    'Thời gian & lịch': () => const TimeSettingsPage(),
    'Tiền tệ & tỷ giá': () => const CurrenciesPage(),
    'Thêm tài khoản': () => const AccountEditPage(),
    'Thêm công nợ': () => const DebtEditPage(),
    'Thêm nhắc nhở': () => const ReminderEditPage(),
    'Lịch trình mới': () => const EventEditPage(),
    'Nhà cho thuê': () => const RentalPage(),
    'Bảng tin': () => const FeedPage(),
    'Đăng bài': () => const ComposePostPage(),
    'Bạn bè': () => const FriendsPage(),
    'Tin nhắn': () => const ChatListPage(),
  };

  testWidgets('không tràn ở 320dp chữ 1.0 / 2.0, 360dp chữ 1.3, 390dp chữ 1.5, xoay ngang, máy tính bảng', (t) async {
    t.view.devicePixelRatio = 3;
    addTearDown(t.view.reset);
    final problems = <String, List<String>>{};
    var current = '';
    final old = FlutterError.onError;
    FlutterError.onError = (d) {
      final msg = d.toString();
      if (msg.contains('overflowed')) {
        final where = RegExp(r'file:///[^\s]*/lib/([^\s:]+:\d+)').firstMatch(msg)?.group(1) ?? '?';
        final by = RegExp(r'overflowed by ([\d.]+) pixels on the (\w+)').firstMatch(msg);
        problems.putIfAbsent(current, () => []).add('$where (${by?.group(1)}px ${by?.group(2)})');
      } else {
        old?.call(d);
      }
    };
    addTearDown(() => FlutterError.onError = old);
    final page = ValueNotifier<Widget>(const SizedBox());
    final scale = ValueNotifier<double>(1);
    // Một ProviderScope cho cả bài (kho dữ liệu dùng chung không bị huỷ giữa các màn)
    await t.pumpWidget(
      ProviderScope(
        child: MaterialApp(
          theme: buildTheme(Brightness.light, AppColors.seeds.first),
          locale: const Locale('vi'),
          supportedLocales: const [Locale('vi')],
          localizationsDelegates: const [GlobalMaterialLocalizations.delegate, GlobalWidgetsLocalizations.delegate, GlobalCupertinoLocalizations.delegate],
          builder: (c, child) => ValueListenableBuilder<double>(
            valueListenable: scale,
            builder: (c, k, _) => MediaQuery(
              data: MediaQuery.of(c).copyWith(textScaler: TextScaler.linear(k)),
              child: child!,
            ),
          ),
          home: ValueListenableBuilder<Widget>(valueListenable: page, builder: (_, p, _) => p),
        ),
      ),
    );
    // Dọc điện thoại nhỏ / chữ lớn + xoay ngang (FM43) + máy tính bảng dọc / ngang.
    for (final (w, h, k) in const [
      (320.0, 780.0, 1.0),
      (360.0, 780.0, 1.3),
      (320.0, 780.0, 2.0),
      (390.0, 780.0, 1.5),
      (667.0, 375.0, 1.0),
      (844.0, 390.0, 1.3),
      (820.0, 1180.0, 1.0),
      (1180.0, 820.0, 1.0),
    ]) {
      t.view.physicalSize = Size(w * 3, h * 3);
      scale.value = k;
      for (final e in screens.entries) {
        current = '${e.key} [${w.toInt()}×${h.toInt()}dp ×$k]';
        page.value = KeyedSubtree(key: UniqueKey(), child: e.value());
        for (var i = 0; i < 90; i++) {
          await t.pump(const Duration(milliseconds: 16));
        }
        page.value = const SizedBox();
        await t.pump(const Duration(milliseconds: 600));
      }
    }
    page.value = const SizedBox();
    await t.pump(const Duration(seconds: 2));
    final report = [for (final p in problems.entries) '${p.key}: ${p.value.toSet().join(', ')}'];
    // ignore: avoid_print
    print(report.isEmpty ? 'Không tràn' : report.join('\n'));
    expect(report, isEmpty);
  });
}
