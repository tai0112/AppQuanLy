
import 'package:animations/animations.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../core/app_style.dart';
import '../core/ui.dart';
import '../data/session.dart';
import '../data/sync.dart';
import '../data/local_store.dart';
import '../providers.dart';
import 'accounts.dart';
import 'admin.dart';
import 'budgets.dart';
import 'categories.dart';
import 'chat.dart';
import 'cycle.dart';
import 'electricity.dart';
import 'home.dart';
import 'jars.dart';
import 'love.dart';
import 'nav_bar.dart';
import 'recurring.dart';
import 'registry.dart';
import 'schedule.dart';
import 'settings.dart';
import 'social.dart';
import 'stats.dart';
import 'transactions.dart';
import '../core/motion.dart';

Widget pageFor(String id) => switch (id) {
  'home' => const HomePage(),
  'transactions' => const TransactionsPage(),
  'stats' => const StatsPage(),
  'accounts' => const AccountsPage(),
  'categories' => const CategoriesPage(),
  'budgets' => const BudgetsPage(),
  'jars' => const JarsPage(),
  'recurring' => const RecurringPage(),
  'electricity' => const ElectricityPage(),
  'love' => const LovePage(),
  'cycle' => const CyclePage(),
  'schedule' => const SchedulePage(),
  'feed' => const FeedPage(),
  'chat' => const ChatListPage(),
  'friends' => const FriendsPage(),
  'notifications' => const NotificationsPage(),
  'admin' => const AdminPage(),
  'settings' => const SettingsPage(),
  _ => const MenuPage(),
};

/// Khung chính: thanh điều hướng dưới (tab do người dùng cấu hình + lọc theo quyền) + nút thêm giao dịch.
class AppShell extends ConsumerStatefulWidget {
  const AppShell({super.key});

  @override
  ConsumerState<AppShell> createState() => _AppShellState();
}

class _AppShellState extends ConsumerState<AppShell> {
  int index = 0;
  bool? _wasLoggedIn;
  final _pages = <String, Widget>{};

  /// Huy hiệu trên thanh điều hướng: tab của chính chức năng, hoặc tab "Menu" gom số của các chức năng không nằm trên thanh.
  int _navCount(WidgetRef ref, Feature f, List<Feature> all) {
    if (f.id != 'menu') return featureCount(ref, f.id);
    final onBar = all.map((x) => x.id).toSet();
    return features.where((x) => !onBar.contains(x.id)).fold(0, (s, x) => s + featureCount(ref, x.id));
  }

  @override
  Widget build(BuildContext context) {
    final session = ref.watch(sessionProvider);
    final store = ref.watchTables(const [E.appSettings]);
    final layout = MenuLayout.of(store);
    final tabs = [
      for (final id in layout.tabs)
        if (featureById(id) case final f? when f.allowed(session)) f,
    ].take(4).toList();
    final all = [...tabs, const Feature('menu', 'Menu', Icons.apps_rounded, '/menu')];
    // Đăng nhập / đăng xuất: về tab Tổng quan, bỏ các tab đã dựng của phiên trước (dữ liệu / quyền đã đổi)
    if (_wasLoggedIn != null && _wasLoggedIn != session.isLoggedIn) {
      index = all.indexWhere((f) => f.id == 'home');
      _pages.clear();
    }
    _wasLoggedIn = session.isLoggedIn;
    if (index < 0 || index >= all.length) index = 0;
    final current = all[index];
    _pages.putIfAbsent(current.id, () => pageFor(current.id));
    final canAdd = session.can(Perm.giaoDich);

    return Scaffold(
      resizeToAvoidBottomInset: false,
      // Chỉ giữ tab đang xem (không tốn thêm bộ nhớ). Hiệu ứng mờ chuyển ngắn, nhẹ hơn trượt ngang.
      body: PageTransitionSwitcher(
        duration: const Duration(milliseconds: 220),
        transitionBuilder: (child, a, b) =>
            // Có nền trang trí của route phía sau (đục) → lấp trong suốt, không che nền (vd sao của Midnight)
            FadeThroughTransition(
              animation: a,
              secondaryAnimation: b,
              fillColor: BackdropSkin.decorated(context) ? Colors.transparent : AppStyleTokens.solidOf(context),
              child: child,
            ),
        child: KeyedSubtree(key: ValueKey(current.id), child: _pages[current.id]!),
      ),
      floatingActionButton: canAdd && (current.id == 'home' || current.id == 'transactions')
          ? OpenContainer(
              transitionDuration: const Duration(milliseconds: 520),
              transitionType: ContainerTransitionType.fadeThrough,
              closedShape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
              closedColor: Theme.of(context).colorScheme.primary,
              middleColor: Theme.of(context).colorScheme.primary,
              openColor: AppStyleTokens.solidOf(context),
              closedElevation: 4,
              openElevation: 0,
              openBuilder: (c, _) =>
                  TransactionEditPage(type: 1, preset: {if (current.id == 'transactions' && txAddDate.value != null) 'date': txAddDate.value!}),
              closedBuilder: (c, open) => InkWell(
                onTap: () {
                  Haptic.mediumImpact();
                  open();
                },
                child: SizedBox(width: 60, height: 60, child: Icon(Icons.add_rounded, size: 30, color: Theme.of(context).colorScheme.onPrimary)),
              ),
            )
          : null,
      extendBody: false, // không cho nội dung tràn dưới thanh điều hướng → nút + của các trang không bị che
      // Thanh điều hướng nổi, bo tròn, nền mờ kính
      // Thanh điều hướng nổi, bo tròn — màu / kính / chỉ báo theo phong cách (token chung)
      // Bàn phím mở: thanh điều hướng (vốn bị bàn phím che) thu về 0 → trang con co theo bàn phím vừa khít, không chừa dư
      // một khoảng bằng chiều cao thanh (khối trống che kết quả tìm kiếm). Chỉ Builder này dựng lại theo bàn phím.
      bottomNavigationBar: Builder(
        builder: (c) => MediaQuery.viewInsetsOf(c).bottom > 0
            ? const SizedBox.shrink()
            : StyledNavBar(
                items: [for (final f in all) (f.icon, f.title, _navCount(ref, f, all))],
                selected: index,
                onSelect: (i) {
                  if (i == index) return;
                  Haptic.selectionClick();
                  setState(() => index = i);
                },
              ),
      ),
    );
  }
}


/// Trang "Menu": toàn bộ chức năng được phép (theo quyền động), tài khoản, đồng bộ.
class MenuPage extends ConsumerStatefulWidget {
  const MenuPage({super.key});

  @override
  ConsumerState<MenuPage> createState() => _MenuPageState();
}

class _MenuPageState extends ConsumerState<MenuPage> {
  final _search = TextEditingController();
  String _q = '';
  bool _shown = false; // hiệu ứng xuất hiện chỉ chạy lần đầu mở Menu, không chạy lại khi xoá tìm kiếm

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => _shown = true);
  }

  @override
  void dispose() {
    _search.dispose();
    super.dispose();
  }

  Widget _grid(List<Feature> list, {bool animate = true}) => GridView.count(
    crossAxisCount: 4,
    shrinkWrap: true,
    physics: const NeverScrollableScrollPhysics(),
    mainAxisSpacing: 6,
    crossAxisSpacing: 4,
    childAspectRatio: 1.04,
    children: [
      for (final (i, f) in list.indexed)
        animate && !_shown
            ? FeatureTile(feature: f, onTap: () => context.push(f.route)).stagger(i)
            : FeatureTile(feature: f, onTap: () => context.push(f.route)),
    ],
  );

  @override
  Widget build(BuildContext context) {
    final session = ref.watch(sessionProvider);
    final sync = ref.watch(syncProvider);
    final store = ref.watchTables(const [E.appSettings]);
    final scheme = Theme.of(context).colorScheme;
    // Chỉ những chức năng được phép thấy (quyền / đăng nhập) — tìm kiếm cũng chỉ tìm trong danh sách này.
    final allowed = features.where((f) => f.id != 'home' && f.visible(session)).toList();
    final shortcuts = [for (final id in MenuLayout.of(store).shortcuts) ?allowed.where((f) => f.id == id).firstOrNull];
    final results = _q.trim().isEmpty ? null : searchFeatures(allowed, _q);
    return Scaffold(
      appBar: AppBar(title: const Text('Menu')),
      body: ListView(
        padding: const EdgeInsets.all(16),
        keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
        children: [
          AppCard(
            onTap: () => context.push(session.isLoggedIn ? '/settings' : '/login'),
            child: Row(
              children: [
                // Ảnh đại diện thật (đổi ảnh ở Cài đặt → cập nhật ngay); chưa đăng nhập → biểu tượng người
                if (session.isLoggedIn && session.user != null)
                  UserAvatar(session.user!, radius: 26)
                else
                  CircleAvatar(
                    radius: 26,
                    backgroundColor: scheme.primaryContainer,
                    child: Icon(Icons.person_rounded, size: 28, color: scheme.onPrimaryContainer),
                  ),
                const SizedBox(width: 14),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        session.isLoggedIn ? (session.user?['displayName'] as String? ?? '') : 'Chưa đăng nhập',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w700),
                      ),
                      const SizedBox(height: 2),
                      Text(
                        session.isLoggedIn ? '@${session.user?['username']} · ${session.roles.join(', ')}' : 'Đăng nhập để đồng bộ, kết bạn, nhắn tin',
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(color: scheme.onSurfaceVariant),
                      ),
                    ],
                  ),
                ),
                const Icon(Icons.chevron_right_rounded),
              ],
            ),
          ),
          const SizedBox(height: 12),
          SyncBanner(sync: sync),
          const SizedBox(height: 12),
          Container(
            decoration: BoxDecoration(color: scheme.surfaceContainerHigh, borderRadius: BorderRadius.circular(16)),
            child: TextField(
              controller: _search,
              onChanged: (v) => setState(() => _q = v),
              textInputAction: TextInputAction.search,
              decoration: InputDecoration(
                hintText: 'Tìm chức năng… (vd: công nợ, tiết kiệm)',
                filled: false,
                border: InputBorder.none,
                enabledBorder: InputBorder.none,
                focusedBorder: InputBorder.none,
                prefixIcon: const Icon(Icons.search_rounded),
                suffixIcon: _q.isEmpty
                    ? null
                    : IconButton(
                        tooltip: 'Xoá tìm kiếm',
                        onPressed: () => setState(() {
                          _search.clear();
                          _q = '';
                        }),
                        icon: const Icon(Icons.close_rounded),
                      ),
              ),
            ),
          ),
          AnimatedSwitcher(
            duration: const Duration(milliseconds: 220),
            switchInCurve: Curves.easeOutCubic,
            child: results != null
                ? Column(
                    key: const ValueKey('search'),
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      const SizedBox(height: 8),
                      if (results.isEmpty)
                        Padding(
                          padding: const EdgeInsets.symmetric(vertical: 24),
                          child: Column(
                            children: [
                              Icon(Icons.search_off_rounded, size: 40, color: scheme.onSurfaceVariant),
                              const SizedBox(height: 8),
                              Text(
                                'Không thấy chức năng "${_q.trim()}"',
                                textAlign: TextAlign.center,
                                style: const TextStyle(fontWeight: FontWeight.w700),
                              ),
                              const SizedBox(height: 4),
                              Text(
                                'Thử từ khác, ví dụ: chi tiêu, khoản vay, sinh nhật',
                                textAlign: TextAlign.center,
                                style: TextStyle(color: scheme.onSurfaceVariant),
                              ),
                              TextButton(
                                onPressed: () => setState(() {
                                  _search.clear();
                                  _q = '';
                                }),
                                child: const Text('Xoá tìm kiếm'),
                              ),
                            ],
                          ),
                        )
                      else
                        _grid(results, animate: false),
                    ],
                  )
                : Column(
                    key: const ValueKey('groups'),
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      if (shortcuts.isNotEmpty) ...[
                        SectionTitle(
                          'Lối tắt của bạn',
                          trailing: TextButton(onPressed: () => context.push('/settings/menu'), child: const Text('Chỉnh sửa')),
                        ),
                        _grid(shortcuts),
                      ],
                      for (final g in FeatureGroup.values)
                        if (allowed.any((f) => f.group == g)) ...[SectionTitle(g.label), _grid(allowed.where((f) => f.group == g).toList())],
                      const SizedBox(height: 12),
                      ListTile(
                        leading: const Icon(Icons.dashboard_customize_rounded),
                        title: const Text('Tuỳ chỉnh menu'),
                        subtitle: const Text('Chọn tab dưới cùng và tiện ích trang chủ'),
                        onTap: () => context.push('/settings/menu'),
                      ),
                    ],
                  ),
          ),
        ],
      ),
    );
  }
}

/// Trạng thái đồng bộ (dùng ở trang chủ & menu).
/// Thanh trạng thái đồng bộ tự theo dõi bộ đồng bộ — màn chứa nó không phải dựng lại mỗi khi trạng thái đồng bộ đổi.
class LiveSyncBanner extends ConsumerWidget {
  const LiveSyncBanner({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) => SyncBanner(sync: ref.watch(syncProvider));
}

class SyncBanner extends StatelessWidget {
  const SyncBanner({super.key, required this.sync});
  final SyncEngine sync;

  @override
  Widget build(BuildContext context) {
    final (icon, text, color) = switch (sync.state) {
      SyncState.localOnly => (Icons.phone_iphone_rounded, 'Dữ liệu đang lưu trên máy (chưa đăng nhập)', Colors.blueGrey),
      SyncState.syncing => (
        Icons.sync_rounded,
        sync.fileProgress == null ? 'Đang đồng bộ...' : 'Đang tải ảnh về máy ${sync.fileProgress!.$1 + 1}/${sync.fileProgress!.$2}...',
        Colors.blue,
      ),
      SyncState.idle when !sync.autoSync => (
        Icons.pause_circle_outline_rounded,
        sync.pending > 0 ? 'Đồng bộ tự động đang tắt · ${sync.pending} thay đổi lưu trên máy' : 'Đồng bộ tự động đang tắt · bấm để đồng bộ',
        Colors.blueGrey,
      ),
      SyncState.offline => (Icons.cloud_off_rounded, 'Mất kết nối · ${sync.pending} thay đổi chờ đẩy lên', Colors.orange),
      SyncState.error => (Icons.error_outline_rounded, 'Lỗi đồng bộ: ${sync.lastError ?? ''}', Colors.red),
      SyncState.idle =>
        sync.pending > 0
            ? (Icons.cloud_upload_rounded, '${sync.pending} thay đổi chờ đồng bộ', Colors.orange)
            : (Icons.cloud_done_rounded, 'Đã đồng bộ', Colors.green),
    };
    return Pressable(
      onTap: () => GoRouter.of(context).push('/settings/sync'),
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 300),
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
        decoration: BoxDecoration(color: color.withValues(alpha: 0.12), borderRadius: BorderRadius.circular(16)),
        child: Row(
          children: [
            sync.state == SyncState.syncing
                ? SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2, color: color))
                : Icon(icon, color: color, size: 20),
            const SizedBox(width: 10),
            Expanded(
              child: Text(
                text,
                style: TextStyle(color: color, fontWeight: FontWeight.w600),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// Thanh điều hướng: ô được chọn là một khối bo tròn phủ trọn cả icon lẫn chữ, trượt mượt giữa các tab.
