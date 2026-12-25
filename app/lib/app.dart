import 'package:flutter/cupertino.dart' show CupertinoPage;
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import 'core/config.dart';
import 'core/theme.dart';
import 'core/ui.dart';
import 'data/local_store.dart';
import 'features/map/live_share_ui.dart' show LiveShareSenderShell;
import 'features/accounts.dart';
import 'features/admin.dart';
import 'features/admin_streaks.dart';
import 'features/api_logs.dart';
import 'features/app_update_page.dart';
import 'features/system_logs.dart';
import 'features/moderation.dart';
import 'features/budgets.dart';
import 'features/categories.dart';
import 'features/chat.dart';
import 'features/cycle.dart';
import 'features/debts.dart';
import 'features/electricity.dart';
import 'features/rental.dart';
import 'features/import_mm.dart';
import 'features/notify_settings.dart';
import 'features/home_plan.dart';
import 'features/jars.dart';
import 'features/net_worth.dart';
import 'features/net_worth_items.dart';
import 'features/love.dart';
import 'features/market.dart';
import 'features/market_admin.dart';
import 'features/grocery.dart';
import 'features/grocery_admin.dart';
import 'features/grocery_admin_wizard.dart';
import 'features/recurring.dart';
import 'features/reminders.dart';
import 'features/important_dates.dart';
import 'features/schedule.dart';
import 'features/settings.dart';
import 'features/holidays_view.dart';
import 'features/home_settings.dart';
import 'features/app_style_settings.dart';
import 'features/banner_settings.dart';
import 'features/shell.dart';
import 'features/social.dart';
import 'features/stats.dart';
import 'data/quick_entry/entry_draft.dart' show DraftPlace;
import 'data/quick_entry/quick_prefs.dart';
import 'data/quick_entry/voice_input.dart' show DraftVoiceTarget;
import 'features/quick_entry.dart';
import 'features/quick_entry_review.dart' show QuickSheetPage;
import 'features/quick_entry_settings.dart';
import 'features/transactions.dart';
import 'features/weather.dart';
import 'features/widget_settings.dart';
import 'providers.dart';
import 'core/app_style.dart';
import 'core/motion.dart';
import 'features/style_backdrop.dart';

Map<String, dynamic> _extra(GoRouterState s) => (s.extra as Map<String, dynamic>?) ?? const {};

/// Chuyển trang mượt: trượt nhẹ + mờ dần + phóng nhẹ; trang cũ lùi và mờ. Trên iOS giữ kiểu vuốt-để-quay-lại.
Page<void> _page(GoRouterState s, Widget child, {bool decorate = true}) {
  // Nền trang trí của phong cách (phạm vi "toàn ứng dụng") vẽ riêng cho từng trang, đục → chuyển trang không lộ trang dưới
  child = AppRouteFrame(decorate: decorate, child: child);
  if (defaultTargetPlatform == TargetPlatform.iOS) return CupertinoPage(key: s.pageKey, child: child);
  return CustomTransitionPage(
    key: s.pageKey,
    child: child,
    transitionDuration: Motion.reduced ? const Duration(milliseconds: 160) : const Duration(milliseconds: 460),
    reverseTransitionDuration: Motion.reduced ? const Duration(milliseconds: 140) : const Duration(milliseconds: 340),
    transitionsBuilder: (context, a, sa, child) {
      // Giảm chuyển động: chỉ mờ dần ngắn, không trượt / phóng
      if (Motion.reduced) return FadeTransition(opacity: a, child: child);
      final inC = CurvedAnimation(parent: a, curve: Curves.easeOutCubic, reverseCurve: Curves.easeInCubic);
      final outC = CurvedAnimation(parent: sa, curve: Curves.easeOutCubic);
      return SlideTransition(
        position: Tween(begin: Offset.zero, end: const Offset(-0.06, 0)).animate(outC),
        child: FadeTransition(
          opacity: Tween(begin: 1.0, end: 0.6).animate(outC),
          child: SlideTransition(
            position: Tween(begin: const Offset(0.14, 0), end: Offset.zero).animate(inC),
            child: FadeTransition(
              opacity: inC,
              child: ScaleTransition(scale: Tween(begin: 0.97, end: 1.0).animate(inC), child: child),
            ),
          ),
        ),
      );
    },
  );
}

/// Bỏ chọn ô nhập mỗi khi chuyển / đóng màn.
/// Lý do: trên web, ô nhập còn đang được chọn khi màn bị đóng sẽ để lại <form>/<input> ẩn trong trang
/// → mở/đóng form nhiều lần làm trang phình dần. Bỏ chọn trước khi đóng giúp Flutter dọn sạch.
class UnfocusOnNavigate extends NavigatorObserver {
  void _unfocus() => FocusManager.instance.primaryFocus?.unfocus();

  /// Kết thúc phiên tự điền: Flutter web giữ <form> autofill trong trang tới khi gọi hàm này.
  void _finishAutofill() => Future.delayed(const Duration(milliseconds: 400), () => TextInput.finishAutofillContext(shouldSave: false));

  @override
  void didPop(Route<dynamic> route, Route<dynamic>? previousRoute) {
    _unfocus();
    _finishAutofill();
  }

  @override
  void didPush(Route<dynamic> route, Route<dynamic>? previousRoute) => _unfocus();
  @override
  void didReplace({Route<dynamic>? newRoute, Route<dynamic>? oldRoute}) => _unfocus();
  @override
  void didRemove(Route<dynamic> route, Route<dynamic>? previousRoute) {
    _unfocus();
    _finishAutofill();
  }
}

final router = GoRouter(
  navigatorKey: services.notifier.navigatorKey,
  redirect: redirectAppLinks,
  observers: [UnfocusOnNavigate()],
  routes: [
    GoRoute(path: '/', pageBuilder: (c, s) => _page(s, const AppShell())),
    GoRoute(path: '/login', pageBuilder: (c, s) => _page(s, const AuthPage())),
    GoRoute(path: '/register', pageBuilder: (c, s) => _page(s, const AuthPage(startWithRegister: true))),
    GoRoute(path: '/transactions', pageBuilder: (c, s) => _page(s, const TransactionsPage(showFab: true))),
    GoRoute(
      path: '/tx/edit',
      pageBuilder: (c, s) => _page(s, TransactionEditPage(id: _extra(s)['id'] as String?, type: _extra(s)['type'] as int? ?? 1, preset: _extra(s))),
    ),
    GoRoute(
      path: '/tx/quick',
      pageBuilder: (c, s) {
        final x = _extra(s);
        final compact = x['compact'] == true;
        final page = QuickEntryPage(
          place: x['place'] as DraftPlace?,
          mode: QuickEntryMode.values.asNameMap()[x['mode']] ?? (x['voice'] == true ? QuickEntryMode.listen : QuickEntryMode.normal),
          day: x['day'] as DateTime?,
          target: x['target'] as DraftVoiceTarget?,
          compact: compact,
        );
        return compact ? QuickSheetPage(key: s.pageKey, child: page) : _page(s, page);
      },
    ),
    GoRoute(
      path: '/stats',
      pageBuilder: (c, s) {
        final extra = _extra(s);
        return _page(
          s,
          StatsPage(
            initialMonth: extra['month'] is DateTime ? extra['month'] as DateTime : null,
            initialType: extra['type'] is int ? extra['type'] as int : null,
          ),
        );
      },
    ),
    GoRoute(path: '/accounts', pageBuilder: (c, s) => _page(s, const AccountsPage())),
    GoRoute(
      path: '/accounts/edit',
      pageBuilder: (c, s) => _page(s, AccountEditPage(id: _extra(s)['id'] as String?)),
    ),
    GoRoute(path: '/plan/forecast', pageBuilder: (c, s) => _page(s, const PlanForecastPage())),
    GoRoute(path: '/plan/spend', pageBuilder: (c, s) => _page(s, const PlanSpendPage())),
    GoRoute(path: '/plan/upcoming', pageBuilder: (c, s) => _page(s, const PlanUpcomingPage())),
    GoRoute(path: '/currencies', pageBuilder: (c, s) => _page(s, const CurrenciesPage())),
    GoRoute(path: '/market', pageBuilder: (c, s) => _page(s, const MarketPage())),
    GoRoute(
      path: '/market/:id',
      pageBuilder: (c, s) => _page(s, MarketDetailPage(id: s.pathParameters['id']!)),
    ),
    GoRoute(
      path: '/categories',
      pageBuilder: (c, s) => _page(s, CategoriesPage(initialType: _extra(s)['type'] as int? ?? 1)),
    ),
    GoRoute(path: '/budgets', pageBuilder: (c, s) => _page(s, const BudgetsPage())),
    GoRoute(path: '/jars', pageBuilder: (c, s) => _page(s, const JarsPage())),
    GoRoute(path: '/debts', pageBuilder: (c, s) => _page(s, const DebtsPage())),
    GoRoute(path: '/net-worth', pageBuilder: (c, s) => _page(s, const NetWorthPage())),
    GoRoute(
      path: '/net-worth/item/:id',
      pageBuilder: (c, s) => _page(s, NetWorthItemPage(id: s.pathParameters['id']!)),
    ),
    GoRoute(
      path: '/debts/edit',
      pageBuilder: (c, s) => _page(s, DebtEditPage(id: _extra(s)['id'] as String?)),
    ),
    GoRoute(
      path: '/debts/detail',
      pageBuilder: (c, s) => _page(s, DebtDetailPage(id: _extra(s)['id'] as String)),
    ),
    GoRoute(path: '/recurring', pageBuilder: (c, s) => _page(s, const RecurringPage())),
    GoRoute(
      path: '/jars/detail',
      pageBuilder: (c, s) => _page(s, JarDetailRoute(id: _extra(s)['id'] as String, openDeposit: _extra(s)['deposit'] == true)),
    ),
    GoRoute(path: '/electricity', pageBuilder: (c, s) => _page(s, const ElectricityPage())),
    GoRoute(
      path: '/rental',
      pageBuilder: (c, s) => _page(s, RentalPage(propertyId: (s.extra as Map?)?['propertyId'] as String?)),
    ),
    GoRoute(path: '/love', pageBuilder: (c, s) => _page(s, const LovePage())),
    GoRoute(path: '/cycle', pageBuilder: (c, s) => _page(s, const CyclePage())),
    GoRoute(path: '/reminders', pageBuilder: (c, s) => _page(s, const RemindersPage())),
    GoRoute(path: '/weather', pageBuilder: (c, s) => _page(s, const WeatherPage())),
    GoRoute(path: '/settings/quick-entry', pageBuilder: (c, s) => _page(s, const QuickEntrySettingsPage())),
    GoRoute(path: '/settings/widgets', pageBuilder: (c, s) => _page(s, const WidgetSettingsPage())),
    GoRoute(path: '/grocery', pageBuilder: (c, s) => _page(s, const GroceryPage())),
    GoRoute(
      path: '/grocery/plan/:id',
      pageBuilder: (c, s) => _page(s, GroceryPlanPage(id: s.pathParameters['id']!)),
    ),
    GoRoute(
      path: '/reminders/edit',
      pageBuilder: (c, s) => _page(s, ReminderEditPage(id: _extra(s)['id'] as String?)),
    ),
    GoRoute(path: '/schedule', pageBuilder: (c, s) => _page(s, const SchedulePage())),
    GoRoute(
      path: '/schedule/edit',
      pageBuilder: (c, s) => _page(
        s,
        EventEditPage(
          id: _extra(s)['id'] as String?,
          date: _extra(s)['date'] as DateTime?,
          endDate: _extra(s)['end'] as DateTime?,
          timed: _extra(s)['timed'] == true,
          important: _extra(s)['important'] == true,
        ),
      ),
    ),
    GoRoute(path: '/schedule/important', pageBuilder: (c, s) => _page(s, const ImportantDatesPage())),
    GoRoute(
      path: '/schedule/detail',
      pageBuilder: (c, s) => _page(
        s,
        EventDetailPage(
          id: _extra(s)['id'] as String,
          occurrence: _extra(s)['occurrence'] as DateTime?,
          initialDay: _extra(s)['day'] as DateTime?,
          focusItemId: _extra(s)['focusItemId'] as String?,
        ),
      ),
    ),
    GoRoute(path: '/feed', pageBuilder: (c, s) => _page(s, const FeedPage())),
    GoRoute(
      path: '/profile',
      pageBuilder: (c, s) => _page(s, ProfilePage(user: (_extra(s)['user'] as Map).cast<String, dynamic>())),
    ),
    GoRoute(
      path: '/feed/compose',
      pageBuilder: (c, s) => _page(s, ComposePostPage(eventId: _extra(s)['eventId'] as String?, jarId: _extra(s)['jarId'] as String?)),
    ),
    GoRoute(
      path: '/friends',
      pageBuilder: (c, s) => _page(s, FriendsPage(tab: _extra(s)['tab'] as int? ?? 0)),
    ),
    GoRoute(
      path: '/post',
      pageBuilder: (c, s) => _page(
        s,
        PostDetailPage(id: _extra(s)['id'] as String, comments: _extra(s)['comments'] == true, initial: (_extra(s)['post'] as Map?)?.cast<String, dynamic>()),
      ),
    ),
    GoRoute(path: '/notifications', pageBuilder: (c, s) => _page(s, const NotificationsPage())),
    GoRoute(path: '/chat', pageBuilder: (c, s) => _page(s, const ChatListPage())),
    GoRoute(
      path: '/chat/room',
      // Có đủ thông tin phòng (mở từ danh sách) → vào thẳng; chỉ có mã (mở từ thông báo) → tải phòng theo mã, kiểm tra quyền.
      pageBuilder: (c, s) => _page(
        s,
        _extra(s)['members'] is List
            ? ChatRoomPage(conversation: _extra(s))
            : ChatRoomResolver(id: _extra(s)['id'] as String? ?? '', messageId: _extra(s)['messageId'] as String?),
      ),
    ),
    GoRoute(path: '/settings', pageBuilder: (c, s) => _page(s, const SettingsPage())),
    GoRoute(path: '/settings/home', pageBuilder: (c, s) => _page(s, const HomeSettingsPage())),
    GoRoute(path: '/settings/style', pageBuilder: (c, s) => _page(s, const AppStyleSettingsPage())),
    GoRoute(path: '/settings/banner', pageBuilder: (c, s) => _page(s, const GlobalBannerPage())),
    GoRoute(path: '/settings/menu', pageBuilder: (c, s) => _page(s, const MenuConfigPage())),
    GoRoute(path: '/settings/sync', pageBuilder: (c, s) => _page(s, const SyncStatusPage())),
    GoRoute(path: '/settings/app-update', pageBuilder: (c, s) => _page(s, const AppUpdatePage())),
    GoRoute(path: '/settings/import-mm', pageBuilder: (c, s) => _page(s, const MoneyManagerImportPage())),
    GoRoute(path: '/settings/notifications', pageBuilder: (c, s) => _page(s, const NotifySettingsPage())),
    GoRoute(path: '/settings/time', pageBuilder: (c, s) => _page(s, const TimeSettingsPage())),
    GoRoute(path: '/settings/holidays', pageBuilder: (c, s) => _page(s, const HolidaySettingsPage())),
    GoRoute(
      path: '/settings/g/:id',
      pageBuilder: (c, s) => _page(s, SettingsGroupPage(id: s.pathParameters['id']!, focus: s.uri.queryParameters['focus'])),
    ),
    GoRoute(path: '/admin', pageBuilder: (c, s) => _page(s, const AdminPage())),
    GoRoute(path: '/admin/market', pageBuilder: (c, s) => _page(s, const MarketAdminPage())),
    GoRoute(path: '/admin/grocery', pageBuilder: (c, s) => _page(s, const GroceryAdminPage())),
    GoRoute(path: '/admin/grocery/new', pageBuilder: (c, s) => _page(s, const GroceryWizardPage())),
    GoRoute(
      path: '/admin/grocery/source/:id/wizard',
      pageBuilder: (c, s) => _page(s, GroceryWizardPage(sourceId: s.pathParameters['id']!)),
    ),
    GoRoute(
      path: '/admin/grocery/source/:id',
      pageBuilder: (c, s) => _page(s, GrocerySourceAdminPage(id: s.pathParameters['id']!)),
    ),
    GoRoute(path: '/admin/reports', pageBuilder: (c, s) => _page(s, const AdminReportsPage())),
    GoRoute(path: '/admin/streaks', pageBuilder: (c, s) => _page(s, const AdminStreaksPage())),
    GoRoute(path: '/admin/logs', pageBuilder: (c, s) => _page(s, const ApiLogsPage())),
    GoRoute(path: '/admin/system-logs', pageBuilder: (c, s) => _page(s, const SystemLogsPage())),
    GoRoute(
      path: '/legal/:doc',
      // Văn bản pháp lý: nền đặc để đọc (vẫn cùng bảng màu)
      pageBuilder: (c, s) => _page(s, LegalPage(doc: s.pathParameters['doc'] ?? 'privacy'), decorate: false),
    ),
    GoRoute(path: '/settings/blocked', pageBuilder: (c, s) => _page(s, const BlockedUsersPage())),
    GoRoute(path: '/settings/delete-account', pageBuilder: (c, s) => _page(s, const DeleteAccountPage())),
  ],
);

class LhtApp extends ConsumerWidget {
  const LhtApp({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final store = ref.watchTables(const [E.appSettings]);
    final settings = store.all(E.appSettings).firstOrNull ?? const {};
    final seed = hexColor(settings['primaryColor'] as String?, AppColors.seeds.first);
    // Phong cách giao diện (một nguồn: HomeStyleRepo theo tài khoản) → bảng màu + token toàn app.
    // Midnight luôn tối nhưng KHÔNG sửa AppSettings.theme: rời Midnight là về đúng chế độ cũ.
    final style = ref.watch(homeStyleProvider);
    final mode = forcesDark(style)
        ? ThemeMode.dark
        : switch (settings['theme']) {
            'light' => ThemeMode.light,
            'dark' => ThemeMode.dark,
            _ => ThemeMode.system,
          };
    return MaterialApp.router(
      title: AppConfig.appName,
      debugShowCheckedModeBanner: false,
      scaffoldMessengerKey: ref.read(notifierProvider).messengerKey,
      theme: buildTheme(Brightness.light, seed, style: style),
      darkTheme: buildTheme(Brightness.dark, seed, style: style),
      themeMode: mode,
      themeAnimationDuration: Motion.reduced ? Duration.zero : const Duration(milliseconds: 400),
      locale: const Locale('vi'),
      supportedLocales: const [Locale('vi'), Locale('en')],
      localizationsDelegates: const [GlobalMaterialLocalizations.delegate, GlobalWidgetsLocalizations.delegate, GlobalCupertinoLocalizations.delegate],
      scrollBehavior: const SmoothScrollBehavior(),
      // Giảm chuyển động (cài đặt app hoặc hệ điều hành) → MediaQuery.disableAnimations cho mọi màn
      builder: (context, child) => ValueListenableBuilder<bool>(
        valueListenable: Motion.reducedSetting,
        builder: (context, reduced, _) {
          final mq = MediaQuery.of(context);
          Motion.system = mq.disableAnimations;
          return MediaQuery(
            data: mq.copyWith(disableAnimations: reduced || mq.disableAnimations),
            // Map V6: thanh "Đang chia sẻ vị trí" (còn lại + Dừng) luôn hiện ở mọi màn khi có phiên.
            child: LiveShareSenderShell(child: KeyboardDismissShell(child: child)),
          );
        },
      ),
      routerConfig: router,
    );
  }
}

/// Lưới an toàn: URI riêng của app (`lhtmoney://…`) lọt vào router (deep link nền tảng) → về trang chủ thay vì trang lỗi.
/// Deep link mặc định của Flutter đã tắt trên iOS (Info.plist `FlutterDeepLinkingEnabled=false`) và Android; mọi thao tác widget
/// do HomeWidget + lib/data/widget_launch.dart xử lý (danh sách đích hợp lệ), router không tự mở màn lần nữa.
String? redirectAppLinks(BuildContext context, GoRouterState state) => state.uri.scheme == 'lhtmoney' ? '/' : null;
