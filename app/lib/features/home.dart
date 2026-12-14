import 'package:flutter/material.dart';
import 'package:fl_chart/fl_chart.dart';
import 'package:flutter_animate/flutter_animate.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../core/format.dart';
import '../core/theme.dart';
import '../core/ui.dart';
import '../data/local_store.dart';
import '../data/logic.dart';
import '../data/lunar.dart';
import '../data/models.dart';
import '../data/session.dart';
import '../providers.dart';
import '../data/home_style.dart';
import 'app_update_banner.dart';
import 'budgets.dart';
import '../core/app_style.dart';
import 'style_backdrop.dart';
import 'important_dates.dart';
import 'jars.dart';
import 'market.dart';
import 'net_worth.dart';
import 'rental.dart';
import 'registry.dart';
import 'schedule.dart';
import 'shell.dart';
import 'social.dart';
import 'transactions.dart';
import 'weather.dart';
import 'banner_settings.dart';
import '../core/motion.dart';

class HomePage extends ConsumerWidget {
  const HomePage({super.key, this.previewLayout, this.previewStyle});
  final HomeLayout? previewLayout;

  /// Phong cách đang xem trước (chưa áp dụng). null = phong cách đã lưu trên máy.
  final HomeStyle? previewStyle;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final f = ref.watch(financeProvider);
    final store = ref.watchTables(const [...scheduleTables, E.loveCounters, E.savingsJars, E.jarTransactions, E.debts, E.debtPayments]);
    final session = ref.watch(sessionProvider);
    // Phong cách trang chủ (chỉ thẩm mỹ, lưu trên máy). Classic → dựng y như cũ.
    final HomeStyle saved = ref.watch(homeStyleProvider);
    final previewing = previewStyle != null;
    final style = previewStyle ?? saved;
    // Bảng màu: chế độ thật lấy từ root (toàn app); xem trước dùng theme của bản nháp (cục bộ, không đụng root).
    final theme = previewing ? appThemeFor(context, ref.watchTables(const [E.appSettings]), style) : Theme.of(context);
    // Nền trang trí: route đã vẽ (phạm vi toàn ứng dụng) → không vẽ lần hai; phạm vi trang chủ / vùng chào hỏi → trang chủ tự vẽ.
    final inherited = !previewing && BackdropSkin.decorated(context);
    final ownFrame = style.decorated && (previewing || !inherited);
    final styled = ownFrame || inherited;
    final scheme = theme.colorScheme;
    final (from, to) = f.monthRange(DateTime.now());
    final month = f.totalsIn(from, to);
    final layout = MenuLayout.of(store);
    final shortcuts = [
      for (final id in layout.shortcuts)
        if (featureById(id) case final ft? when ft.visible(session)) ft,
    ];
    // Mọi chức năng được phép (trừ trang chủ): không chức năng nào bị "ẩn" khỏi trang chủ.
    final allowed = features.where((ft) => ft.id != 'home' && ft.visible(session)).toList();
    // Chưa ghim gì → tự hiện các chức năng không nằm trên thanh điều hướng (tối đa 8 ô), phần còn lại ở ô "Tất cả".
    final pool = shortcuts.isNotEmpty ? shortcuts : allowed.where((ft) => !layout.tabs.contains(ft.id)).toList();
    final grid = shortcuts.isNotEmpty || pool.length <= 8 ? pool : pool.take(7).toList();
    final hasMore = grid.length < allowed.length;
    final quickActions = <_QA>[
      if (session.can(Perm.giaoDich)) ...[
        _QA('Chi tiền', Icons.north_east_rounded, AppColors.expense, () => context.push('/tx/edit', extra: {'type': TxType.expense})),
        _QA('Thu tiền', Icons.south_west_rounded, AppColors.income, () => context.push('/tx/edit', extra: {'type': TxType.income})),
        _QA('Chuyển', Icons.swap_horiz_rounded, AppColors.transfer, () => context.push('/tx/edit', extra: {'type': TxType.transfer})),
      ],
      if (session.can(Perm.lichTrinh))
        _QA('Sự kiện', Icons.event_available_rounded, const Color(0xFF0090FF), () => context.push('/schedule/edit', extra: {'date': DateTime.now()})),
    ];
    ref.watchTables(const [E.appSettings]);
    final showLunarHome = ref.watch(lunarPrefsProvider.select((p) => p.showHome));
    final homeLayout = previewLayout ?? HomeLayout.of(store);
    // Màu banner toàn ứng dụng (một nguồn cho mọi thẻ tổng quan)
    final banner = bannerTokensOf(ref, context);
    final gap = homeLayout.compact
        ? 6.0
        : homeLayout.detailed
        ? 20.0
        : 14.0;
    String money(double value) => homeLayout.hideMoney ? '••••••' : f.money(value);
    final recent = f.transactions.take(homeLayout.recentCount).toList();
    final love = store.all(E.loveCounters).map(LoveCounter.new).firstOrNull;
    final today = dateOnly(DateTime.now());
    // Dùng chỉ mục lịch trình (đã chia sẵn theo ngày) thay vì quét + tính lặp toàn bộ lịch mỗi lần dựng.
    final todayEvents = occurrencesIn(store, today, today.add(const Duration(days: 1)));
    final budgets = f.budgets.take(homeLayout.detailed ? 6 : 3).toList();
    final name = session.user?['displayName'] as String?;

    final blocks = <String, List<Widget>>{
      'balance': <Widget>[
        // Thẻ số dư
        AppCard(
          onTap: () => context.push('/accounts'),
          padding: EdgeInsets.all(homeLayout.compact ? 14 : 20),
          gradient: banner.gradient,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text('Tổng số dư', style: TextStyle(color: banner.mutedForeground)),
              const SizedBox(height: 4),
              AnimatedAmount(
                value: f.totalBalance,
                format: (v) => money(v),
                style: TextStyle(color: banner.foreground, fontSize: 30, fontWeight: FontWeight.w800),
              ),
              const SizedBox(height: 16),
              Row(
                children: [
                  _MiniStat(
                    label: 'Thu tháng này',
                    value: month.income,
                    format: money,
                    icon: Icons.south_west_rounded,
                    color: banner.foreground,
                    surface: banner.insetSurface,
                  ),
                  const SizedBox(width: 12),
                  _MiniStat(
                    label: 'Chi tháng này',
                    value: month.expense,
                    format: money,
                    icon: Icons.north_east_rounded,
                    color: banner.foreground,
                    surface: banner.insetSurface,
                  ),
                ],
              ),
            ],
          ),
        ).fx().fadeIn(duration: 400.ms).scale(begin: const Offset(0.97, 0.97), curve: Curves.easeOutCubic),
      ],
      'quick': <Widget>[
        // Thao tác nhanh: luôn hiện, không phụ thuộc cấu hình menu
        if (quickActions.isNotEmpty) ...[
          Row(
            children: [
              for (final (i, a) in quickActions.indexed) ...[if (i > 0) const SizedBox(width: 8), Expanded(child: _QuickAction(action: a).stagger(i))],
            ],
          ),
        ],
      ],
      'utilities': <Widget>[
        SectionTitle(
          'Tiện ích',
          trailing: TextButton.icon(
            style: TextButton.styleFrom(visualDensity: VisualDensity.compact),
            onPressed: () => context.push('/settings/menu'),
            icon: const Icon(Icons.tune_rounded, size: 18),
            label: const Text('Tuỳ chỉnh'),
          ),
        ),
        AppCard(
          padding: const EdgeInsets.fromLTRB(8, 12, 8, 8),
          child: GridView.count(
            crossAxisCount: 4,
            shrinkWrap: true,
            physics: const NeverScrollableScrollPhysics(),
            mainAxisSpacing: 8,
            crossAxisSpacing: 4,
            childAspectRatio: 1.12,
            children: [
              for (final (i, ft) in grid.indexed) FeatureTile(feature: ft, compact: true, glow: false, onTap: () => context.push(ft.route)).stagger(i),
              if (hasMore)
                FeatureTile(
                  feature: const Feature('all', 'Tất cả', Icons.apps_rounded, '', color: Color(0xFF8D8D86)),
                  badge: allowed.length - grid.length,
                  compact: true,
                  glow: false,
                  onTap: () => showAllFeatures(context, allowed),
                ).stagger(grid.length),
            ],
          ),
        ),
      ],
      'important': <Widget>[if (session.can(Perm.lichTrinh)) const ImportantHomeBlock()],
      'networth': <Widget>[
        if (session.can(Perm.taiKhoan)) ...[
          SectionTitle(
            'Tài sản ròng',
            onTap: previewLayout != null ? null : () => context.push('/net-worth'),
          ),
          NetWorthHomeCard(
            f: f,
            hide: homeLayout.hideMoney,
            withHistory: session.can(Perm.taiSanRong),
            onTap: previewLayout != null ? null : () => context.push('/net-worth'),
          ),
        ],
      ],
      'rates': <Widget>[
        SectionTitle(
          'Tỷ giá',
          onTap: previewLayout != null ? null : () => context.push('/currencies'),
        ),
        _RatesCard(f: f, max: homeLayout.detailed ? 8 : 4, onTap: previewLayout != null ? null : () => context.push('/currencies')),
      ],
      // Thời tiết (mặc định tắt): chỉ khi đăng nhập; xem trước bố cục / giao diện dùng mẫu tĩnh, không GPS, không mạng.
      'weather': <Widget>[if (session.isLoggedIn || previewLayout != null || previewing) WeatherHomeBlock(preview: previewLayout != null || previewing)],
      'love': <Widget>[
        if (love != null) ...[
          const SizedBox(height: 12),
          AppCard(
            onTap: () => context.push('/love'),
            gradient: LinearGradient(colors: [AppColors.love.withValues(alpha: 0.18), AppColors.love.withValues(alpha: 0.06)]),
            child: Row(
              children: [
                const Icon(Icons.favorite_rounded, color: AppColors.love, size: 32)
                    .animate(onPlay: (c) => Motion.reduced ? null : c.repeat(reverse: true))
                    .scale(begin: const Offset(0.9, 0.9), end: const Offset(1.1, 1.1), duration: 900.ms)
                    .isolated(),
                const SizedBox(width: 14),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text('Bên ${love.partnerName}', style: const TextStyle(fontWeight: FontWeight.w600)),
                      Text(
                        '${Love.days(love.startDate)} ngày',
                        style: const TextStyle(fontSize: 22, fontWeight: FontWeight.w800, color: AppColors.love),
                      ),
                    ],
                  ),
                ),
                if (Love.milestones(love.startDate, count: 1).firstOrNull case final m?)
                  Column(
                    crossAxisAlignment: CrossAxisAlignment.end,
                    children: [
                      Text(m.label, style: const TextStyle(fontWeight: FontWeight.w600)),
                      Text('còn ${m.daysLeft} ngày', style: TextStyle(color: scheme.onSurfaceVariant, fontSize: 12)),
                    ],
                  ),
              ],
            ),
          ),
        ],
      ],
      'today': <Widget>[
        if (todayEvents.isNotEmpty) ...[
          SectionTitle(
            'Hôm nay',
            trailing: TextButton(onPressed: () => context.push('/schedule'), child: const Text('Lịch trình')),
          ),
          for (final (i, (o, e)) in todayEvents.take(homeLayout.detailed ? 6 : 3).indexed)
            Padding(
              padding: const EdgeInsets.only(bottom: 8),
              child: OpenCard(
                page: EventDetailPage(id: e.id, occurrence: o),
                padding: const EdgeInsets.all(12),
                child: Row(
                  children: [
                    Container(
                      width: 4,
                      height: 36,
                      decoration: BoxDecoration(color: hexColor(e.color, scheme.primary), borderRadius: BorderRadius.circular(2)),
                    ),
                    const SizedBox(width: 12),
                    Text(e.isAllDay ? 'Cả ngày' : Fmt.time(o), style: const TextStyle(fontWeight: FontWeight.w700)),
                    const SizedBox(width: 12),
                    Expanded(child: Text(e.title, overflow: TextOverflow.ellipsis)),
                  ],
                ),
              ).stagger(i),
            ),
        ],
      ],
      'budgets': <Widget>[
        if (budgets.isNotEmpty) ...[
          SectionTitle(
            'Định mức',
            trailing: TextButton(onPressed: () => context.push('/budgets'), child: const Text('Xem tất cả')),
          ),
          for (final (i, b) in budgets.indexed)
            Padding(
              padding: const EdgeInsets.only(bottom: 8),
              child: homeLayout.hideMoney ? AppCard(child: Text(b.name)) : BudgetCard(budget: b).stagger(i),
            ),
        ],
      ],
      'chart': <Widget>[
        SectionTitle('Biến động thu chi'), // mở Thống kê bằng mũi tên trên thẻ biểu đồ
        if (!homeLayout.hidden.contains('chart'))
          AppCard(
            onTap: () => context.push('/stats'),
            child: homeLayout.hideMoney
                ? const Center(
                    child: Padding(padding: EdgeInsets.symmetric(vertical: 20), child: Text('Số tiền đang được ẩn')),
                  )
                : _HomeCashFlow(finance: f, compact: homeLayout.compact),
          ),
      ],
      'jars': <Widget>[JarsHomeBlock(hide: homeLayout.hideMoney, limit: homeLayout.detailed ? 6 : 3, interactive: previewLayout == null)],
      'rental': <Widget>[
        if (session.can(Perm.tienDien))
          RentalHomeBlock(hide: homeLayout.hideMoney, interactive: previewLayout == null, compact: homeLayout.compact, detailed: homeLayout.detailed),
      ],
      'debts': <Widget>[
        if (session.can(Perm.congNo)) ...[
          SectionTitle(
            'Công nợ',
            onTap: previewLayout != null ? null : () => context.push('/debts'),
          ),
          Builder(
            builder: (_) {
              final ds = f.debtSummaryInBase();
              return AppCard(
                onTap: previewLayout != null ? null : () => context.push('/debts'),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text('Phải thu', style: TextStyle(fontSize: 12, color: scheme.onSurfaceVariant)),
                              const SizedBox(height: 2),
                              Text(
                                money(ds.receivable),
                                style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 15, color: AppColors.income),
                              ),
                            ],
                          ),
                        ),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text('Phải trả', style: TextStyle(fontSize: 12, color: scheme.onSurfaceVariant)),
                              const SizedBox(height: 2),
                              Text(
                                money(ds.payable),
                                style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 15, color: AppColors.expense),
                              ),
                            ],
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 8),
                    Row(
                      children: [
                        Text('${ds.openCount} khoản đang mở', style: TextStyle(fontSize: 12, color: scheme.onSurfaceVariant)),
                        if (ds.overdueCount > 0) ...[
                          const SizedBox(width: 8),
                          Container(
                            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
                            decoration: BoxDecoration(color: AppColors.expense.withValues(alpha: 0.14), borderRadius: BorderRadius.circular(999)),
                            child: Text(
                              '${ds.overdueCount} quá hạn',
                              style: const TextStyle(fontSize: 11, fontWeight: FontWeight.w700, color: AppColors.expense),
                            ),
                          ),
                        ],
                      ],
                    ),
                  ],
                ),
              );
            },
          ),
        ],
      ],
      'recent': <Widget>[
        SectionTitle(
          'Gần đây',
          trailing: TextButton(onPressed: () => context.push('/transactions'), child: const Text('Xem tất cả')),
        ),
        if (recent.isEmpty)
          const EmptyState(icon: Icons.receipt_long_rounded, title: 'Chưa có giao dịch', subtitle: 'Bấm nút + để ghi khoản chi/thu đầu tiên')
        else
          AppCard(
            padding: const EdgeInsets.symmetric(vertical: 6),
            child: Column(
              children: [
                for (final (i, t) in recent.indexed)
                  homeLayout.hideMoney ? ListTile(title: Text(t.categoryName ?? 'Giao dịch'), trailing: const Text('••••••')) : TxTile(txn: t).stagger(i),
              ],
            ),
          ),
      ],
    };
    final page = Scaffold(
      backgroundColor: styled ? Colors.transparent : null,
      body: RefreshIndicator(
        onRefresh: () async {
          if (previewLayout == null) await ref.read(syncProvider).sync();
        },
        child: CustomScrollView(
          slivers: [
            SliverAppBar(
              floating: true,
              // Có nền riêng: trong suốt ở đầu trang; nổi trên nội dung khi cuộn → kính mờ (vẫn thấy nền), không đen đặc.
              backgroundColor: styled ? Colors.transparent : null,
              flexibleSpace: styled ? const ScrolledGlass() : null,
              systemOverlayStyle: styled ? overlayStyleFor(theme.brightness) : null,
              automaticallyImplyLeading: previewLayout == null,
              title: Row(
                children: [
                  if (session.user != null) ...[UserAvatar(session.user!, radius: 18), const SizedBox(width: 8)],
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        HomeGreeting(name: name, timeOfDay: style.greeting),
                        Text(
                          showLunarHome ? '${Fmt.dayHeader(DateTime.now())} · ${LunarCalendar.fullLabel(DateTime.now())}' : Fmt.dayHeader(DateTime.now()),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(fontSize: 13, color: styled ? scheme.onSurface : scheme.onSurfaceVariant),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
              actions: [
                if (previewLayout == null) ...[
                  IconButton(tooltip: 'Cấu hình trang chủ', onPressed: () => context.push('/settings/home'), icon: const Icon(Icons.tune_rounded)),
                  if (session.isLoggedIn)
                    IconButton(
                      tooltip: 'Thông báo',
                      onPressed: () => context.push('/notifications'),
                      icon: Badge(
                        isLabelVisible: featureCount(ref, 'notifications') > 0,
                        label: Text(featureCount(ref, 'notifications') > 99 ? '99+' : '${featureCount(ref, 'notifications')}'),
                        child: Icon(featureCount(ref, 'notifications') > 0 ? Icons.notifications_active_rounded : Icons.notifications_none_rounded),
                      ),
                    ),
                  IconButton(tooltip: 'Cài đặt', onPressed: () => context.push('/settings'), icon: const Icon(Icons.settings_outlined)),
                ],
              ],
            ),
            SliverPadding(
              padding: const EdgeInsets.fromLTRB(16, 4, 16, 100),
              // Trang chủ ngắn: dựng một lần (không huỷ/dựng lại khi cuộn), mỗi khối có ranh giới vẽ lại riêng.
              sliver: SliverToBoxAdapter(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    if (previewLayout == null) const AppUpdateBanner(),
                    if (previewLayout == null) const LiveSyncBanner(),
                    // Chỉ dựng khối có trong danh sách khối (HomeLayout.specs); khối ẩn → không tiêu đề, không khoảng trống.
                    for (final id in homeLayout.order)
                      if (!homeLayout.hidden.contains(id)) ...[
                        if (blocks[id]?.isNotEmpty ?? false) ...[
                          SizedBox(height: gap),
                          for (final widget in blocks[id]!) IgnorePointer(ignoring: previewLayout != null, child: widget),
                        ],
                        // Giá thị trường của khối (Tỷ giá → ngoại tệ thị trường, Giá vàng, Giá xăng dầu). Máy chủ tắt → không hiện gì.
                        // Khối "Tỷ giá" tắt thì ngoại tệ thị trường cũng tắt (một công tắc duy nhất).
                        if (HomeLayout.byId[id]?.marketKind case final kind?)
                          MarketHomeBlocks(
                            key: ValueKey('market-$kind'),
                            kind: kind,
                            gap: blocks[id]?.isNotEmpty ?? false ? 0 : gap,
                            exclude: id == 'rates' ? _RatesCard.shownCodes(f, homeLayout.detailed ? 8 : 4) : const {},
                            interactive: previewLayout == null,
                          ),
                      ],
                  ].map((w) => w is SizedBox || w is SectionTitle ? w : RepaintBoundary(child: w)).toList(),
                ),
              ),
            ),
          ],
        ),
      ),
    );
    Widget out = ownFrame
        ? StyleBackdrop(style: style, strict: style.scope == HomeStyle.scopeApp, hero: style.scope == HomeStyle.scopeHero, child: page)
        // Xem trước không có nền trang trí: chặn kiểu thẻ của vùng cha (trang cài đặt đang được trang trí)
        : (previewing ? BackdropSkin(skin: null, child: page) : page);
    if (previewing) out = Theme(data: theme, child: out);
    return out;
  }
}

class _MiniStat extends StatelessWidget {
  const _MiniStat({required this.label, required this.value, required this.format, required this.icon, required this.color, required this.surface});
  final Color surface;
  final String label;
  final double value;
  final String Function(double) format;
  final IconData icon;
  final Color color;

  @override
  Widget build(BuildContext context) => Expanded(
    child: Container(
      padding: const EdgeInsets.all(10),
      decoration: BoxDecoration(color: surface, borderRadius: BorderRadius.circular(16)),
      child: Row(
        children: [
          Icon(icon, color: color, size: 18),
          const SizedBox(width: 8),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(label, style: TextStyle(color: color.withValues(alpha: 0.8), fontSize: 11)),
                SizedBox(
                  height: 20,
                  width: double.infinity,
                  child: FittedBox(
                    fit: BoxFit.scaleDown,
                    alignment: Alignment.centerLeft,
                    child: AnimatedAmount(
                      value: value,
                      format: format,
                      style: TextStyle(color: color, fontWeight: FontWeight.w700),
                    ),
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    ),
  );
}

class _QA {
  const _QA(this.label, this.icon, this.color, this.onTap);
  final String label;
  final IconData icon;
  final Color color;
  final VoidCallback onTap;
}

class _QuickAction extends StatelessWidget {
  const _QuickAction({required this.action});
  final _QA action;

  @override
  Widget build(BuildContext context) {
    final c = action.color;
    return Pressable(
      onTap: action.onTap,
      child: Container(
        padding: const EdgeInsets.symmetric(vertical: 12),
        decoration: BoxDecoration(
          gradient: LinearGradient(begin: Alignment.topLeft, end: Alignment.bottomRight, colors: [c.withValues(alpha: 0.20), c.withValues(alpha: 0.07)]),
          borderRadius: BorderRadius.circular(AppRadius.lg),
        ),
        child: Column(
          children: [
            Container(
              width: 36,
              height: 36,
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                gradient: LinearGradient(colors: [c, Color.lerp(c, Colors.black, 0.2)!]),
                boxShadow: [BoxShadow(color: c.withValues(alpha: 0.4), blurRadius: 10, offset: const Offset(0, 3))],
              ),
              child: Icon(action.icon, color: Colors.white, size: 19),
            ),
            const SizedBox(height: 6),
            Text(
              action.label,
              style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w700),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
            ),
          ],
        ),
      ),
    );
  }
}

/// Ô chức năng (icon + tên) dùng ở lưới tiện ích trang chủ và bảng "Tất cả".
/// Ô chức năng. Chức năng cần đăng nhập mà chưa đăng nhập: mờ đi + ổ khoá, bấm vào mở màn đăng nhập.
class FeatureTile extends ConsumerWidget {
  const FeatureTile({super.key, required this.feature, required this.onTap, this.badge, this.glow = true, this.compact = false});
  final Feature feature;
  final VoidCallback onTap;
  final int? badge;

  /// Bóng màu dưới icon — tắt trên nền tối kiểu Midnight cho dịu.
  final bool glow;

  /// Thu gọn kích thước ô (dùng trong thẻ Tiện ích trên Tổng quan).
  final bool compact;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final scheme = Theme.of(context).colorScheme;
    final locked = feature.locked(ref.watch(sessionProvider));
    final count = featureCount(ref, feature.id);
    return Pressable(
      onTap: locked
          ? () {
              showToast(context, '"${feature.title}" cần đăng nhập');
              context.push('/login');
            }
          : onTap,
      // Ô thấp (màn hẹp / chữ lớn): thu nhỏ cả ô cho vừa thay vì tràn
      child: LayoutBuilder(
        builder: (context, box) => FittedBox(
          fit: BoxFit.scaleDown,
          alignment: Alignment.topCenter,
          child: SizedBox(
            width: box.maxWidth.isFinite ? box.maxWidth : 80,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Badge(
                  isLabelVisible: (badge != null && badge! > 0) || (count > 0 && !locked),
                  label: Text(count > 0 ? (count > 99 ? '99+' : '$count') : '+${badge ?? 0}'),
                  backgroundColor: count > 0 ? AppColors.expense : scheme.primary,
                  textColor: count > 0 ? Colors.white : scheme.onPrimary,
                  child: Stack(
                    clipBehavior: Clip.none,
                    children: [
                      AnimatedOpacity(
                        duration: const Duration(milliseconds: 250),
                        opacity: locked ? 0.45 : 1,
                        child: Container(
                          width: compact ? 46 : 56,
                          height: compact ? 46 : 56,
                          decoration: BoxDecoration(
                            borderRadius: BorderRadius.circular(compact ? 15 : 19),
                            gradient: LinearGradient(
                              begin: Alignment.topLeft,
                              end: Alignment.bottomRight,
                              colors: [Color.lerp(feature.color, Colors.white, 0.12)!, Color.lerp(feature.color, Colors.black, 0.22)!],
                            ),
                            boxShadow: locked || !glow
                                ? null
                                : [BoxShadow(color: feature.color.withValues(alpha: 0.35), blurRadius: 12, offset: const Offset(0, 5))],
                          ),
                          child: Stack(
                            children: [
                              // Ánh sáng chéo phía trên cho cảm giác "bóng"
                              Positioned(
                                left: 0,
                                right: 0,
                                top: 0,
                                height: compact ? 22 : 26,
                                child: DecoratedBox(
                                  decoration: BoxDecoration(
                                    borderRadius: BorderRadius.vertical(top: Radius.circular(compact ? 15 : 19)),
                                    gradient: LinearGradient(
                                      begin: Alignment.topCenter,
                                      end: Alignment.bottomCenter,
                                      colors: [Colors.white.withValues(alpha: 0.22), Colors.white.withValues(alpha: 0)],
                                    ),
                                  ),
                                ),
                              ),
                              Center(child: Icon(feature.icon, color: Colors.white, size: compact ? 22 : 26)),
                            ],
                          ),
                        ),
                      ),
                      Positioned(
                        right: -4,
                        bottom: -4,
                        child: AnimatedScale(
                          scale: locked ? 1 : 0,
                          duration: const Duration(milliseconds: 300),
                          curve: Curves.easeOutBack,
                          child: Container(
                            width: 22,
                            height: 22,
                            decoration: BoxDecoration(
                              color: scheme.surfaceContainerHighest,
                              shape: BoxShape.circle,
                              border: Border.all(color: scheme.surface, width: 2),
                            ),
                            child: Icon(Icons.lock_rounded, size: 12, color: scheme.onSurfaceVariant),
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 6),
                Text(
                  feature.title,
                  style: TextStyle(fontSize: 12, fontWeight: FontWeight.w600, color: locked ? scheme.onSurfaceVariant : null),
                  textAlign: TextAlign.center,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// Bảng tất cả chức năng (có ô tìm kiếm) — mở nhanh mọi chức năng ngay từ trang chủ.
Future<void> showAllFeatures(BuildContext context, List<Feature> all) => showModalBottomSheet(
  context: context,
  isScrollControlled: true,
  showDragHandle: true,
  useSafeArea: true,
  builder: (_) => _AllFeaturesSheet(all: all),
);

class _AllFeaturesSheet extends StatefulWidget {
  const _AllFeaturesSheet({required this.all});
  final List<Feature> all;

  @override
  State<_AllFeaturesSheet> createState() => _AllFeaturesSheetState();
}

class _AllFeaturesSheetState extends State<_AllFeaturesSheet> {
  String q = '';

  @override
  Widget build(BuildContext context) {
    final key = Fmt.fold(q);
    final list = widget.all.where((f) => key.isEmpty || Fmt.fold(f.title).contains(key)).toList();
    return Padding(
      padding: EdgeInsets.fromLTRB(16, 0, 16, 16 + MediaQuery.viewInsetsOf(context).bottom),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              const Expanded(
                child: Text('Tất cả chức năng', style: TextStyle(fontSize: 18, fontWeight: FontWeight.w700)),
              ),
              TextButton.icon(
                onPressed: () {
                  Navigator.pop(context);
                  context.push('/settings/menu');
                },
                icon: const Icon(Icons.tune_rounded, size: 18),
                label: const Text('Tuỳ chỉnh'),
              ),
            ],
          ),
          const SizedBox(height: 8),
          TextField(
            onChanged: (v) => setState(() => q = v),
            decoration: const InputDecoration(prefixIcon: Icon(Icons.search_rounded), hintText: 'Tìm chức năng', isDense: true),
          ),
          const SizedBox(height: 16),
          AnimatedSize(
            duration: const Duration(milliseconds: 250),
            curve: Curves.easeOutCubic,
            child: list.isEmpty
                ? const Padding(
                    padding: EdgeInsets.all(24),
                    child: Text('Không tìm thấy chức năng', textAlign: TextAlign.center),
                  )
                : GridView.count(
                    crossAxisCount: 4,
                    shrinkWrap: true,
                    physics: const NeverScrollableScrollPhysics(),
                    mainAxisSpacing: 6,
                    crossAxisSpacing: 4,
                    childAspectRatio: 1.04,
                    children: [
                      for (final (i, f) in list.indexed)
                        FeatureTile(
                          key: ValueKey(f.id),
                          feature: f,
                          onTap: () {
                            Navigator.pop(context);
                            context.push(f.route);
                          },
                        ).stagger(i),
                    ],
                  ),
          ),
        ],
      ),
    );
  }
}

/// Sáu kỳ tài chính, dùng cùng cách tính với trang Thống kê.
class _HomeCashFlow extends StatelessWidget {
  const _HomeCashFlow({required this.finance, required this.compact});
  final Finance finance;
  final bool compact;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final now = DateTime.now();
    final data = [
      for (var i = 5; i >= 0; i--)
        (() {
          final (currentStart, _) = finance.monthRange(now);
          final date = DateTime(currentStart.year, currentStart.month - i, currentStart.day);
          final (from, to) = finance.monthRange(date);
          final total = finance.totalsIn(from, to);
          return (date: date, income: total.income, expense: total.expense);
        })(),
    ];
    var peak = 0.0;
    for (final item in data) {
      if (item.income > peak) peak = item.income;
      if (item.expense > peak) peak = item.expense;
    }
    final maxY = peak > 0 ? peak * 1.15 : 1.0;
    final current = data.last;
    Widget legend(String label, Color color) => Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Container(
          width: 9,
          height: 9,
          decoration: BoxDecoration(color: color, borderRadius: BorderRadius.circular(3)),
        ),
        const SizedBox(width: 6),
        Text(label, style: TextStyle(fontSize: 12, color: scheme.onSurfaceVariant)),
      ],
    );
    Widget total(String label, double value, Color color) => Expanded(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(label, style: TextStyle(fontSize: 12, color: scheme.onSurfaceVariant)),
          const SizedBox(height: 4),
          Text(
            finance.money(value),
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(color: color, fontWeight: FontWeight.w800, fontSize: 15),
          ),
        ],
      ),
    );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          children: [
            Expanded(
              child: Text('6 tháng gần đây', style: TextStyle(color: scheme.onSurfaceVariant, fontSize: 12)),
            ),
            Icon(Icons.chevron_right_rounded, size: 20, color: scheme.onSurfaceVariant),
          ],
        ),
        const SizedBox(height: 10),
        Wrap(spacing: 16, runSpacing: 6, children: [legend('Thu nhập', AppColors.income), legend('Chi tiêu', AppColors.expense)]),
        const SizedBox(height: 16),
        if (peak == 0)
          SizedBox(
            height: compact ? 100 : 140,
            child: Center(
              child: Text(
                'Chưa có thu chi trong 6 tháng gần đây',
                textAlign: TextAlign.center,
                style: TextStyle(color: scheme.onSurfaceVariant),
              ),
            ),
          )
        else
          SizedBox(
            height: compact ? 158 : 200,
            child: LayoutBuilder(
              builder: (context, constraints) {
                final width = ((constraints.maxWidth - 48) / 19).clamp(4.0, 13.0).toDouble();
                return BarChart(
                  BarChartData(
                    minY: 0,
                    maxY: maxY,
                    alignment: BarChartAlignment.spaceAround,
                    borderData: FlBorderData(show: false),
                    gridData: FlGridData(
                      show: true,
                      drawVerticalLine: false,
                      horizontalInterval: maxY / 4,
                      getDrawingHorizontalLine: (_) => FlLine(color: scheme.outlineVariant.withValues(alpha: .55), strokeWidth: 1, dashArray: [3, 3]),
                    ),
                    titlesData: FlTitlesData(
                      topTitles: const AxisTitles(sideTitles: SideTitles(showTitles: false)),
                      rightTitles: const AxisTitles(sideTitles: SideTitles(showTitles: false)),
                      leftTitles: AxisTitles(
                        sideTitles: SideTitles(
                          showTitles: true,
                          reservedSize: 40,
                          interval: maxY / 4,
                          getTitlesWidget: (value, meta) => Text(Fmt.compact(value), style: TextStyle(fontSize: 9, color: scheme.onSurfaceVariant)),
                        ),
                      ),
                      bottomTitles: AxisTitles(
                        sideTitles: SideTitles(
                          showTitles: true,
                          reservedSize: 26,
                          interval: 1,
                          getTitlesWidget: (value, meta) {
                            final index = value.toInt();
                            if (index < 0 || index >= data.length || value != index) return const SizedBox.shrink();
                            return Padding(
                              padding: const EdgeInsets.only(top: 8),
                              child: Text('T${data[index].date.month}', style: TextStyle(fontSize: 11, color: scheme.onSurfaceVariant)),
                            );
                          },
                        ),
                      ),
                    ),
                    barTouchData: BarTouchData(
                      enabled: true,
                      handleBuiltInTouches: false,
                      touchCallback: (event, response) {
                        if (event is! FlTapUpEvent) return;
                        final spot = response?.spot;
                        final index = spot?.touchedBarGroupIndex;
                        if (index == null || index < 0 || index >= data.length) {
                          context.push('/stats');
                          return;
                        }
                        context.push(
                          '/stats',
                          extra: <String, dynamic>{'month': data[index].date, 'type': spot!.touchedRodDataIndex == 0 ? TxType.income : TxType.expense},
                        );
                      },
                    ),
                    barGroups: [
                      for (final (i, item) in data.indexed)
                        BarChartGroupData(
                          x: i,
                          barsSpace: 4,
                          barRods: [
                            BarChartRodData(
                              toY: item.income,
                              width: width,
                              color: AppColors.income,
                              borderRadius: const BorderRadius.vertical(top: Radius.circular(4)),
                            ),
                            BarChartRodData(
                              toY: item.expense,
                              width: width,
                              color: AppColors.expense,
                              borderRadius: const BorderRadius.vertical(top: Radius.circular(4)),
                            ),
                          ],
                        ),
                    ],
                  ),
                );
              },
            ),
          ),
        const SizedBox(height: 10),
        const Divider(),
        const SizedBox(height: 6),
        Row(
          children: [
            total('Thu tháng này', current.income, AppColors.income),
            const SizedBox(width: 10),
            total('Chi tháng này', current.expense, AppColors.expense),
          ],
        ),
      ],
    );
  }
}

/// Thẻ tỷ giá trên trang chủ: mỗi ngoại tệ (khác tiền chính) một dòng — tỷ giá đang áp dụng, thay đổi so với mốc trước,
/// nguồn (tự động / nhập tay) và ngày. Tỷ giá không phải tiền của người dùng nên không ẩn khi bật "ẩn số tiền".
class _RatesCard extends StatelessWidget {
  const _RatesCard({required this.f, required this.max, this.onTap});
  final Finance f;
  final int max;
  final VoidCallback? onTap;

  static String _fmt(double v, String symbol) => Fmt.money(v, symbol: symbol, decimals: v >= 100 ? 0 : (v >= 1 ? 2 : 6));

  static List<({String code, String name, List<({DateTime date, double rate, bool auto})> points})> _rows(Finance f) {
    final base = f.baseCurrency;
    return [for (final c in f.currencies.where((c) => c.code != base)) (code: c.code, name: c.name, points: f.rateHistory(c.code, base))]
      ..sort((a, b) => (a.points.isEmpty ? 1 : 0).compareTo(b.points.isEmpty ? 1 : 0));
  }

  /// Mã ngoại tệ thẻ này đang hiện (để khối Thị trường không lặp lại).
  static Set<String> shownCodes(Finance f, int max) => {for (final r in _rows(f).take(max)) r.code};

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final base = f.baseCurrency;
    final rows = _rows(f);
    return AppCard(
      onTap: onTap,
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 6),
      child: rows.isEmpty
          ? Padding(
              padding: const EdgeInsets.symmetric(vertical: 12),
              child: Row(
                children: [
                  Icon(Icons.currency_exchange_rounded, color: scheme.primary),
                  const SizedBox(width: 12),
                  const Expanded(child: Text('Thêm ngoại tệ (USD, EUR…) để máy chủ tự cập nhật tỷ giá mỗi ngày')),
                ],
              ),
            )
          : Column(
              children: [
                for (final (i, r) in rows.take(max).indexed) ...[
                  if (i > 0) Divider(height: 1, color: scheme.outlineVariant.withValues(alpha: 0.5)),
                  Builder(
                    builder: (_) {
                      final cur = r.points.firstOrNull;
                      final prev = r.points.length > 1 ? r.points[1] : null;
                      final pct = cur != null && prev != null && prev.rate > 0 ? (cur.rate - prev.rate) / prev.rate * 100 : null;
                      final up = (pct ?? 0) >= 0;
                      final chg = pct == null || pct.abs() < 0.005 ? null : (up ? AppColors.income : AppColors.expense);
                      return Padding(
                        padding: const EdgeInsets.symmetric(vertical: 10),
                        child: Row(
                          children: [
                            Container(
                              width: 44,
                              padding: const EdgeInsets.symmetric(vertical: 6),
                              alignment: Alignment.center,
                              decoration: BoxDecoration(color: scheme.primary.withValues(alpha: 0.10), borderRadius: BorderRadius.circular(10)),
                              child: Text(
                                r.code,
                                style: TextStyle(fontWeight: FontWeight.w800, fontSize: 12, color: scheme.primary),
                              ),
                            ),
                            const SizedBox(width: 12),
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(
                                    r.name,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: const TextStyle(fontWeight: FontWeight.w600, fontSize: 13),
                                  ),
                                  Text(
                                    cur == null ? 'Chưa có tỷ giá' : '${cur.auto ? 'Tự động' : 'Nhập tay'} · ${Fmt.dateShort(cur.date)}',
                                    style: TextStyle(fontSize: 11.5, color: scheme.onSurfaceVariant),
                                  ),
                                ],
                              ),
                            ),
                            Column(
                              crossAxisAlignment: CrossAxisAlignment.end,
                              children: [
                                Text(cur == null ? '—' : _fmt(cur.rate, base), style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 14)),
                                if (chg != null)
                                  Row(
                                    mainAxisSize: MainAxisSize.min,
                                    children: [
                                      Icon(up ? Icons.arrow_drop_up_rounded : Icons.arrow_drop_down_rounded, size: 18, color: chg),
                                      Text(
                                        '${pct!.abs().toStringAsFixed(2)}%',
                                        style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.w700, color: chg),
                                      ),
                                    ],
                                  ),
                              ],
                            ),
                          ],
                        ),
                      ).stagger(i);
                    },
                  ),
                ],
              ],
            ),
    );
  }
}

/// Lời chào đầu trang chủ: luôn hiện TRỌN chữ trên một dòng (không "Chào Lê Ngọc…").
/// Thử lần lượt: họ tên đầy đủ cỡ 22 → cỡ 18 → tên gọi (chữ cuối của họ tên) cỡ 22 → cỡ 18; vẫn không vừa mới rút gọn.
class HomeGreeting extends StatelessWidget {
  const HomeGreeting({super.key, required this.name, required this.timeOfDay});
  final String? name;

  /// Chào theo buổi (sáng / trưa / chiều / tối) — tuỳ chọn trong Giao diện & phong cách.
  final bool timeOfDay;

  String _text(String? n) => timeOfDay ? greetingText(DateTime.now(), n) : (n == null || n.trim().isEmpty ? 'Xin chào 👋' : 'Chào ${n.trim()} 👋');

  /// Các phương án từ đầy đủ tới gọn nhất (cỡ chữ, nội dung).
  List<(double, String)> get candidates {
    final full = name?.trim();
    final parts = full == null ? const <String>[] : full.split(RegExp(r'\s+'));
    final given = parts.length > 1 ? parts.last : null;
    return [
      (22, _text(full)),
      (18, _text(full)),
      if (given != null) ...[(22, _text(given)), (18, _text(given))],
    ];
  }

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, c) {
      final baseStyle = DefaultTextStyle.of(context).style;
      final scaler = MediaQuery.textScalerOf(context);
      final dir = Directionality.of(context);
      final options = candidates;
      var pick = options.last;
      for (final o in options) {
        final tp = TextPainter(
          text: TextSpan(
            text: o.$2,
            style: baseStyle.copyWith(fontSize: o.$1, fontWeight: FontWeight.w800),
          ),
          maxLines: 1,
          textDirection: dir,
          textScaler: scaler,
        )..layout();
        final fits = tp.width <= c.maxWidth;
        tp.dispose();
        if (fits) {
          pick = o;
          break;
        }
      }
      return AnimatedDefaultTextStyle(
        duration: const Duration(milliseconds: 200),
        style: baseStyle.copyWith(fontSize: pick.$1, fontWeight: FontWeight.w800),
        child: FittedBox(
          fit: BoxFit.scaleDown,
          alignment: Alignment.centerLeft,
          child: Text(pick.$2, maxLines: 1, semanticsLabel: _text(name?.trim())),
        ),
      );
    },
  );
}
