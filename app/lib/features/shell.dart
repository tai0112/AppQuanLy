import 'package:animations/animations.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../core/app_style.dart';
import '../core/theme.dart';
import '../data/home_style.dart';
import '../core/ui.dart';
import '../data/session.dart';
import '../data/sync.dart';
import '../data/local_store.dart';
import '../data/app_update.dart' show AppUpdater;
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
  AppLifecycleListener? _life;

  @override
  void initState() {
    super.initState();
    // Android phân phối trực tiếp: kiểm tra bản mới ngầm (≤ 1 lần / 6 giờ) khi mở và khi quay lại app → thanh báo ở Tổng quan
    if (AppUpdater.supported) {
      WidgetsBinding.instance.addPostFrameCallback((_) => ref.read(appUpdaterProvider).checkInBackground());
      _life = AppLifecycleListener(onResume: () => ref.read(appUpdaterProvider).checkInBackground());
    }
  }

  @override
  void dispose() {
    _life?.dispose();
    super.dispose();
  }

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
          // Kiểu ghi rõ, không để suy luận thành `Never` (xem OpenCard)
          ? OpenContainer<Object?>(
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
              // animations 3.x dùng Material của gói material_ui → InkWell cần một Material của Flutter ngay trên nó
              closedBuilder: (c, open) => Material(
                type: MaterialType.transparency,
                child: InkWell(
                  onTap: () {
                    Haptic.mediumImpact();
                    open();
                  },
                  child: SizedBox(width: 60, height: 60, child: Icon(Icons.add_rounded, size: 30, color: Theme.of(context).colorScheme.onPrimary)),
                ),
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

/// Bố cục trang Menu sau khi lọc quyền: tối đa [maxShortcuts] lối tắt (bỏ mục đã có ở tab dưới),
/// phần còn lại theo nhóm — không lặp giữa tab dưới, lối tắt đang hiện và nhóm. Mục ghim nhưng không lọt vào
/// [maxShortcuts] ô đầu vẫn nằm trong nhóm gốc; mục rời khỏi tab dưới tự trở lại nhóm/lối tắt.
class MenuSections {
  MenuSections(this.shortcuts, this.groups);
  final List<Feature> shortcuts;
  final Map<FeatureGroup, List<Feature>> groups;

  static const maxShortcuts = 4;

  /// [barTabIds]: id các chức năng đang ở thanh điều hướng dưới (đã lọc quyền như [AppShell]).
  factory MenuSections.of({required List<Feature> allowed, required Iterable<String> barTabIds, required List<String> pinned}) {
    final bar = barTabIds.toSet();
    final byId = {for (final f in allowed) f.id: f};
    final shortcuts = <Feature>[
      for (final id in pinned.toSet())
        if (!bar.contains(id)) ?byId[id],
    ].take(maxShortcuts).toList();
    final shown = {...bar, for (final f in shortcuts) f.id};
    final groups = <FeatureGroup, List<Feature>>{};
    for (final g in FeatureGroup.values) {
      final list = allowed.where((f) => f.group == g && !shown.contains(f.id)).toList();
      if (list.isNotEmpty) groups[g] = list;
    }
    return MenuSections(shortcuts, groups);
  }
}

/// Id các tab đang hiện trên thanh dưới — cùng cách lọc với [AppShell].
List<String> menuBarTabIds(MenuLayout layout, Session session) => [
  for (final id in layout.tabs)
    if (featureById(id) case final f? when f.allowed(session)) f.id,
].take(4).toList();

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

  void _clear() => setState(() {
    _search.clear();
    _q = '';
  });

  /// Lưới mục gọn: hai cột thông thường, một cột trên màn hẹp / chữ lớn. Ô cùng hàng cao bằng nhau (nhãn được xuống dòng).
  Widget _compact(List<Feature> list, {bool animate = true, bool single = false}) => LayoutBuilder(
    builder: (context, box) {
      final scale = MediaQuery.textScalerOf(context).scale(14) / 14;
      final cols = single || box.maxWidth < 300 || scale >= 1.3 ? 1 : 2;
      Widget item(int i, Feature f) {
        final w = MenuFeatureItem(key: ValueKey('menuItem:${f.id}'), feature: f, onTap: () => context.push(f.route));
        return animate && !_shown ? w.stagger(i) : w;
      }

      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          for (var r = 0; r < list.length; r += cols)
            Padding(
              padding: EdgeInsets.only(top: r == 0 ? 0 : 8),
              child: cols == 1
                  ? item(r, list[r])
                  : IntrinsicHeight(
                      child: Row(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          Expanded(child: item(r, list[r])),
                          const SizedBox(width: 8),
                          Expanded(child: r + 1 < list.length ? item(r + 1, list[r + 1]) : const SizedBox.shrink()),
                        ],
                      ),
                    ),
            ),
        ],
      );
    },
  );

  @override
  Widget build(BuildContext context) {
    final session = ref.watch(sessionProvider);
    final sync = ref.watch(syncProvider);
    final store = ref.watchTables(const [E.appSettings]);
    final scheme = Theme.of(context).colorScheme;
    final midnight = AppStyleTokens.of(context)?.style.preset == HomeStyle.midnight;
    // Chỉ những chức năng được phép thấy (quyền / đăng nhập) — tìm kiếm cũng chỉ tìm trong danh sách này (kể cả lối tắt / tab dưới).
    final allowed = features.where((f) => f.id != 'home' && f.visible(session)).toList();
    final layout = MenuLayout.of(store);
    final sections = MenuSections.of(allowed: allowed, barTabIds: menuBarTabIds(layout, session), pinned: layout.shortcuts);
    final results = _q.trim().isEmpty ? null : searchFeatures(allowed, _q);
    final bottomInset = MediaQuery.paddingOf(context).bottom;
    return Scaffold(
      appBar: AppBar(title: const Text('Menu')),
      body: ListView(
        // Chừa đáy đủ để mục cuối cuộn qua khỏi thanh điều hướng nổi / vùng an toàn
        padding: EdgeInsets.fromLTRB(16, 16, 16, 32 + bottomInset),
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
                hintText: 'Tìm chức năng',
                filled: false,
                border: InputBorder.none,
                enabledBorder: InputBorder.none,
                focusedBorder: InputBorder.none,
                prefixIcon: const Icon(Icons.search_rounded),
                suffixIcon: _q.isEmpty ? null : IconButton(tooltip: 'Xoá tìm kiếm', onPressed: _clear, icon: const Icon(Icons.close_rounded)),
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
                      const SizedBox(height: 12),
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
                              TextButton(onPressed: _clear, child: const Text('Xoá tìm kiếm')),
                            ],
                          ),
                        )
                      else
                        _compact(results, animate: false, single: true),
                    ],
                  )
                : Column(
                    key: const ValueKey('groups'),
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      if (sections.shortcuts.isNotEmpty) ...[
                        SectionTitle(
                          'Lối tắt của bạn',
                          trailing: TextButton(onPressed: () => context.push('/settings/menu'), child: const Text('Chỉnh sửa')),
                        ),
                        // Một hàng tối đa 4 ô — ô trống giữ chỗ để các ô không giãn to khi ghim ít
                        Row(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            for (var i = 0; i < MenuSections.maxShortcuts; i++)
                              Expanded(
                                child: i < sections.shortcuts.length
                                    ? Builder(
                                        builder: (_) {
                                          final f = sections.shortcuts[i];
                                          final w = FeatureTile(
                                            key: ValueKey('menuShortcut:${f.id}'),
                                            feature: f,
                                            glow: !midnight,
                                            onTap: () => context.push(f.route),
                                          );
                                          return _shown ? w : w.stagger(i);
                                        },
                                      )
                                    : const SizedBox.shrink(),
                              ),
                          ],
                        ),
                      ],
                      for (final MapEntry(key: g, value: list) in sections.groups.entries) ...[SectionTitle(g.label), _compact(list)],
                      const SizedBox(height: 12),
                      ListTile(
                        leading: const Icon(Icons.dashboard_customize_rounded),
                        title: const Text('Tuỳ chỉnh menu'),
                        subtitle: const Text('Chọn tab dưới cùng và lối tắt'),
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

/// Mục gọn trên Menu: icon nhỏ (34dp) + nhãn ngang (được xuống dòng), số chờ xử lý / ổ khoá bên phải.
/// Phẳng, không bóng/glow — nhẹ và dịu trên nền tối (Midnight). Vùng chạm ≥ 52dp.
class MenuFeatureItem extends ConsumerWidget {
  const MenuFeatureItem({super.key, required this.feature, required this.onTap});
  final Feature feature;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final scheme = Theme.of(context).colorScheme;
    final locked = feature.locked(ref.watch(sessionProvider));
    final count = featureCount(ref, feature.id);
    final dark = Theme.of(context).brightness == Brightness.dark;
    return Semantics(
      button: true,
      label: feature.title,
      excludeSemantics: true,
      child: Pressable(
        onTap: locked
            ? () {
                showToast(context, '"${feature.title}" cần đăng nhập');
                context.push('/login');
              }
            : onTap,
        child: Container(
          constraints: const BoxConstraints(minHeight: 52),
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
          decoration: BoxDecoration(
            color: scheme.surfaceContainerHigh.withValues(alpha: dark ? 0.55 : 0.75),
            borderRadius: BorderRadius.circular(14),
          ),
          child: Row(
            children: [
              Opacity(
                opacity: locked ? 0.45 : 1,
                child: Container(
                  width: 34,
                  height: 34,
                  decoration: BoxDecoration(
                    color: feature.color.withValues(alpha: dark ? 0.22 : 0.14),
                    borderRadius: BorderRadius.circular(10),
                  ),
                  child: Icon(feature.icon, size: 20, color: dark ? Color.lerp(feature.color, Colors.white, 0.35) : feature.color),
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Text(
                  feature.title,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(fontSize: 14, fontWeight: FontWeight.w600, color: locked ? scheme.onSurfaceVariant : null),
                ),
              ),
              if (locked)
                Icon(Icons.lock_rounded, size: 16, color: scheme.onSurfaceVariant)
              else if (count > 0)
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                  decoration: BoxDecoration(color: AppColors.expense, borderRadius: BorderRadius.circular(10)),
                  child: Text(
                    count > 99 ? '99+' : '$count',
                    style: const TextStyle(color: Colors.white, fontSize: 11, fontWeight: FontWeight.w700),
                  ),
                ),
            ],
          ),
        ),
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
