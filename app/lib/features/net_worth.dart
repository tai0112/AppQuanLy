import 'package:fl_chart/fl_chart.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../core/format.dart';
import '../core/theme.dart';
import '../core/ui.dart';
import '../data/logic.dart';
import '../data/net_worth.dart';
import '../providers.dart';
import 'accounts.dart';
import 'debts.dart';
import 'jars.dart';
import 'registry.dart';

/// Màn Tài sản ròng (giai đoạn 1 — chỉ đọc): tổng hợp từ tài khoản, hũ tiết kiệm và công nợ đang có,
/// không tạo giao dịch, không đổi số dư. Tính một lần mỗi phiên bản dữ liệu (Finance.netWorth).
class NetWorthPage extends ConsumerStatefulWidget {
  const NetWorthPage({super.key});

  @override
  ConsumerState<NetWorthPage> createState() => _NetWorthPageState();
}

/// Màu & biểu tượng từng nhóm (dùng cho donut, chú giải, danh sách).
const _groupColors = <NwGroup, Color>{
  NwGroup.accounts: Color(0xFF30A46C),
  NwGroup.jars: Color(0xFFF5A524),
  NwGroup.receivables: Color(0xFF0EA5E9),
  NwGroup.negativeAccounts: Color(0xFFE5484D),
  NwGroup.payables: Color(0xFFF76B15),
};
const _groupIcons = <NwGroup, IconData>{
  NwGroup.accounts: Icons.account_balance_wallet_rounded,
  NwGroup.jars: Icons.savings_rounded,
  NwGroup.receivables: Icons.call_received_rounded,
  NwGroup.negativeAccounts: Icons.credit_card_rounded,
  NwGroup.payables: Icons.call_made_rounded,
};

class _NetWorthPageState extends ConsumerState<NetWorthPage> {
  int _touched = -1;
  bool _showExcluded = false;
  bool _opening = false; // chặn mở 2 lần khi bấm nhanh (lát donut + chú giải)

  @override
  Widget build(BuildContext context) {
    final f = ref.watch(financeProvider);
    final store = ref.watch(storeProvider);
    final layout = HomeLayout.of(store);
    final hide = layout.hideMoney;
    final r = f.netWorth;
    String money(double v) => hide ? '••••••' : f.money(v);

    final hero = _HeroCard(result: r, money: money, onMissingTap: () => context.push('/currencies'));
    final donut = _DonutCard(
      result: r,
      hide: hide,
      money: money,
      touched: _touched,
      onTouch: (i) => setState(() => _touched = i),
      onOpen: (g) => _openGroup(g, r, f, hide),
    );
    final lists = <Widget>[
      _GroupSection(title: 'Tài sản', groups: NwGroup.assets, result: r, money: money, onOpen: (g) => _openGroup(g, r, f, hide)),
      const SizedBox(height: 12),
      _GroupSection(title: 'Nợ phải trả', groups: NwGroup.liabilities, result: r, money: money, onOpen: (g) => _openGroup(g, r, f, hide)),
      if (r.excluded.isNotEmpty) ...[
        const SizedBox(height: 12),
        _ExcludedSection(
          result: r,
          f: f,
          hide: hide,
          open: _showExcluded,
          onToggle: () => setState(() => _showExcluded = !_showExcluded),
          onInclude: (e) => _include(e),
        ),
      ],
      const SizedBox(height: 16),
      const _HowItWorks(),
    ];

    return Scaffold(
      appBar: AppBar(
        title: const Text('Tài sản ròng'),
        actions: [
          IconButton(
            tooltip: hide ? 'Hiện số tiền' : 'Ẩn số tiền',
            icon: AnimatedSwitcher(
              duration: const Duration(milliseconds: 200),
              child: Icon(hide ? Icons.visibility_off_rounded : Icons.visibility_rounded, key: ValueKey(hide)),
            ),
            onPressed: () {
              HapticFeedback.selectionClick();
              HomeLayout(
                order: layout.order,
                hidden: layout.hidden,
                compact: layout.compact,
                recentCount: layout.recentCount,
                detailed: layout.detailed,
                hideMoney: !hide,
              ).save(ref.read(storeProvider));
            },
          ),
        ],
      ),
      body: LayoutBuilder(
        builder: (context, c) {
          // Màn rộng (web / máy tính bảng): 2 cột
          if (c.maxWidth >= 840) {
            return SingleChildScrollView(
              padding: const EdgeInsets.fromLTRB(20, 8, 20, 32),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Expanded(child: Column(children: [hero, const SizedBox(height: 12), donut])),
                  const SizedBox(width: 20),
                  Expanded(
                    child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: lists),
                  ),
                ],
              ),
            );
          }
          return ListView(
            padding: const EdgeInsets.fromLTRB(16, 8, 16, 32),
            children: [hero, const SizedBox(height: 12), donut, const SizedBox(height: 16), ...lists],
          );
        },
      ),
    );
  }

  void _include(NwExcluded e) {
    HapticFeedback.selectionClick();
    final store = ref.read(storeProvider);
    final o = NetWorthOptions.of(store);
    switch (e.kind) {
      case NwExcludedKind.account:
        o.copyWith(accountOverrides: {...o.accountOverrides, e.sourceId: true}).save(store);
      case NwExcludedKind.jarExternal:
        o.copyWith(jarExternalExcluded: {...o.jarExternalExcluded}..remove(e.sourceId)).save(store);
      case NwExcludedKind.debt:
        o.copyWith(excludedDebts: {...o.excludedDebts}..remove(e.sourceId)).save(store);
    }
    showToast(context, 'Đã tính "${e.name}" vào tài sản ròng');
  }

  Future<void> _openGroup(NwGroup g, NetWorthResult r, Finance f, bool hide) async {
    if (_opening) return;
    _opening = true;
    try {
      await showModalBottomSheet<void>(
        context: context,
        isScrollControlled: true,
        useSafeArea: true,
        showDragHandle: true,
        sheetAnimationStyle: kSheetAnim,
        builder: (_) => _GroupSheet(group: g, hide: hide),
      );
    } finally {
      _opening = false;
    }
  }
}

class _HeroCard extends StatelessWidget {
  const _HeroCard({required this.result, required this.money, required this.onMissingTap});
  final NetWorthResult result;
  final String Function(double) money;
  final VoidCallback onMissingTap;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final r = result;
    return AppCard(
      padding: const EdgeInsets.all(20),
      gradient: LinearGradient(
        colors: [heroOf(scheme.primary), accentOf(heroOf(scheme.primary), light: -0.08)],
        begin: Alignment.topLeft,
        end: Alignment.bottomRight,
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  'Tài sản ròng',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(color: Colors.white.withValues(alpha: 0.85), fontWeight: FontWeight.w600),
                ),
              ),
              if (!r.isComplete)
                Flexible(
                  flex: 2,
                  child: InkWell(
                    onTap: onMissingTap,
                    borderRadius: BorderRadius.circular(999),
                    child: Container(
                      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                      decoration: BoxDecoration(color: Colors.white.withValues(alpha: 0.2), borderRadius: BorderRadius.circular(999)),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          const Icon(Icons.warning_amber_rounded, size: 14, color: Colors.white),
                          const SizedBox(width: 4),
                          Flexible(
                            child: Text(
                              'Thiếu tỷ giá ${r.missingRateCurrencies.join(', ')}',
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(color: Colors.white, fontSize: 11.5, fontWeight: FontWeight.w700),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
            ],
          ),
          const SizedBox(height: 6),
          FittedBox(
            fit: BoxFit.scaleDown,
            alignment: Alignment.centerLeft,
            child: AnimatedAmount(
              value: r.netWorth,
              format: money,
              style: const TextStyle(color: Colors.white, fontSize: 32, fontWeight: FontWeight.w800),
            ),
          ),
          if (!r.isComplete)
            Padding(
              padding: const EdgeInsets.only(top: 2),
              child: Text('Tổng chưa đầy đủ — chưa tính các khoản thiếu tỷ giá', style: TextStyle(color: Colors.white.withValues(alpha: 0.85), fontSize: 12)),
            ),
          const SizedBox(height: 16),
          Row(
            children: [
              Expanded(
                child: _HeroStat(label: 'Tổng tài sản', value: money(r.assets), icon: Icons.trending_up_rounded),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: _HeroStat(label: 'Nợ phải trả', value: money(r.liabilities), icon: Icons.trending_down_rounded),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

class _HeroStat extends StatelessWidget {
  const _HeroStat({required this.label, required this.value, required this.icon});
  final String label;
  final String value;
  final IconData icon;

  @override
  Widget build(BuildContext context) => Container(
    padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
    decoration: BoxDecoration(color: Colors.white.withValues(alpha: 0.14), borderRadius: BorderRadius.circular(AppRadius.sm)),
    child: Row(
      children: [
        Icon(icon, size: 18, color: Colors.white),
        const SizedBox(width: 8),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(label, style: TextStyle(color: Colors.white.withValues(alpha: 0.8), fontSize: 11.5)),
              FittedBox(
                fit: BoxFit.scaleDown,
                alignment: Alignment.centerLeft,
                child: Text(
                  value,
                  style: const TextStyle(color: Colors.white, fontWeight: FontWeight.w800, fontSize: 15),
                ),
              ),
            ],
          ),
        ),
      ],
    ),
  );
}

/// Cơ cấu tài sản: chỉ các nhóm tài sản dương (không đưa nợ / số âm vào donut). Bấm lát lần 1 = xem, lần 2 = mở nhóm.
class _DonutCard extends StatelessWidget {
  const _DonutCard({required this.result, required this.hide, required this.money, required this.touched, required this.onTouch, required this.onOpen});
  final NetWorthResult result;
  final bool hide;
  final String Function(double) money;
  final int touched;
  final ValueChanged<int> onTouch;
  final ValueChanged<NwGroup> onOpen;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final groups = NwGroup.assets.where((g) => result.groupTotal(g) > 0).toList();
    final total = result.assets;
    final sel = touched >= 0 && touched < groups.length ? groups[touched] : null;
    return AppCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Text('Cơ cấu tài sản', style: TextStyle(fontWeight: FontWeight.w800, fontSize: 16)),
          const SizedBox(height: 8),
          if (total <= 0)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 24),
              child: Center(
                child: Text('Chưa có tài sản dương để phân tích', style: TextStyle(color: scheme.onSurfaceVariant)),
              ),
            )
          else ...[
            SizedBox(
              height: 200,
              child: Stack(
                alignment: Alignment.center,
                children: [
                  PieChart(
                    PieChartData(
                      sectionsSpace: 2,
                      centerSpaceRadius: 58,
                      pieTouchData: PieTouchData(
                        touchCallback: (e, res) {
                          if (e is! FlTapUpEvent) return;
                          final hit = res?.touchedSection?.touchedSectionIndex ?? -1;
                          if (hit < 0 || hit >= groups.length) return onTouch(-1);
                          HapticFeedback.selectionClick();
                          if (hit == touched) {
                            onOpen(groups[hit]);
                          } else {
                            onTouch(hit);
                          }
                        },
                      ),
                      sections: [
                        for (final (i, g) in groups.indexed)
                          PieChartSectionData(
                            value: result.groupTotal(g),
                            color: _groupColors[g],
                            radius: touched == i ? 40 : 32,
                            title: hide ? '' : '${(result.groupTotal(g) / total * 100).toStringAsFixed(0)}%',
                            titleStyle: const TextStyle(color: Colors.white, fontWeight: FontWeight.w700, fontSize: 11),
                          ),
                      ],
                    ),
                    duration: const Duration(milliseconds: 350),
                    curve: Curves.easeOutCubic,
                  ),
                  IgnorePointer(
                    child: AnimatedSwitcher(
                      duration: const Duration(milliseconds: 200),
                      child: Column(
                        key: ValueKey(sel),
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Text(sel?.label ?? 'Tổng tài sản', style: TextStyle(fontSize: 11.5, color: scheme.onSurfaceVariant)),
                          SizedBox(
                            width: 104,
                            child: FittedBox(
                              fit: BoxFit.scaleDown,
                              child: Text(
                                money(sel == null ? total : result.groupTotal(sel)),
                                style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 15),
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 8),
            for (final (i, g) in groups.indexed)
              InkWell(
                borderRadius: BorderRadius.circular(10),
                onTap: () => onOpen(g),
                child: Padding(
                  padding: const EdgeInsets.symmetric(vertical: 7, horizontal: 4),
                  child: Row(
                    children: [
                      Container(
                        width: 10,
                        height: 10,
                        decoration: BoxDecoration(color: _groupColors[g], shape: BoxShape.circle),
                      ),
                      const SizedBox(width: 10),
                      Expanded(
                        flex: 3,
                        child: Text(
                          g.label,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(fontWeight: touched == i ? FontWeight.w800 : FontWeight.w500),
                        ),
                      ),
                      if (!hide)
                        Text('${(result.groupTotal(g) / total * 100).toStringAsFixed(1)}%', style: TextStyle(fontSize: 12, color: scheme.onSurfaceVariant)),
                      const SizedBox(width: 10),
                      Flexible(
                        flex: 2,
                        child: FittedBox(
                          fit: BoxFit.scaleDown,
                          alignment: Alignment.centerRight,
                          child: Text(money(result.groupTotal(g)), style: const TextStyle(fontWeight: FontWeight.w700)),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
          ],
        ],
      ),
    );
  }
}

class _GroupSection extends StatelessWidget {
  const _GroupSection({required this.title, required this.groups, required this.result, required this.money, required this.onOpen});
  final String title;
  final List<NwGroup> groups;
  final NetWorthResult result;
  final String Function(double) money;
  final ValueChanged<NwGroup> onOpen;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final shown = groups.where((g) => result.linesOf(g).isNotEmpty).toList();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        SectionTitle(title),
        if (shown.isEmpty)
          AppCard(
            child: Text(groups.first.isAsset ? 'Chưa có tài sản nào' : 'Không có khoản nợ nào 🎉', style: TextStyle(color: scheme.onSurfaceVariant)),
          )
        else
          AppCard(
            padding: EdgeInsets.zero,
            child: Column(
              children: [
                for (final (i, g) in shown.indexed) ...[
                  if (i > 0) Divider(height: 1, indent: 64, color: scheme.outlineVariant.withValues(alpha: 0.5)),
                  ListTile(
                    onTap: () => onOpen(g),
                    leading: CircleAvatar(
                      backgroundColor: _groupColors[g]!.withValues(alpha: 0.14),
                      child: Icon(_groupIcons[g], color: _groupColors[g], size: 20),
                    ),
                    title: Text(g.label, style: const TextStyle(fontWeight: FontWeight.w600)),
                    subtitle: Text(
                      '${result.linesOf(g).length} khoản${result.linesOf(g).any((l) => l.base == null) ? ' · có khoản thiếu tỷ giá' : ''}',
                      style: TextStyle(fontSize: 12, color: scheme.onSurfaceVariant),
                    ),
                    trailing: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Text(
                          money(result.groupTotal(g)),
                          style: TextStyle(fontWeight: FontWeight.w800, color: g.isAsset ? null : AppColors.expense),
                        ),
                        Icon(Icons.chevron_right_rounded, color: scheme.onSurfaceVariant),
                      ],
                    ),
                  ).stagger(i),
                ],
              ],
            ),
          ),
      ],
    );
  }
}

/// Danh sách từng khoản của một nhóm; bấm một khoản → mở màn gốc (tài khoản / hũ / công nợ).
class _GroupSheet extends ConsumerWidget {
  const _GroupSheet({required this.group, required this.hide});
  final NwGroup group;
  final bool hide;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final f = ref.watch(financeProvider);
    final r = f.netWorth;
    final lines = r.linesOf(group);
    final scheme = Theme.of(context).colorScheme;
    final isDebt = group == NwGroup.receivables || group == NwGroup.payables;
    final isAccount = group == NwGroup.accounts || group == NwGroup.negativeAccounts;
    return DraggableScrollableSheet(
      expand: false,
      initialChildSize: lines.length > 6 ? 0.8 : 0.55,
      minChildSize: 0.35,
      maxChildSize: 0.95,
      builder: (context, scroll) => ListView(
        controller: scroll,
        padding: const EdgeInsets.fromLTRB(16, 0, 16, 24),
        children: [
          Row(
            children: [
              CircleAvatar(
                radius: 20,
                backgroundColor: _groupColors[group]!.withValues(alpha: 0.14),
                child: Icon(_groupIcons[group], color: _groupColors[group]),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(group.label, style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 18)),
                    Text(hide ? '••••••' : f.money(r.groupTotal(group)), style: TextStyle(color: scheme.onSurfaceVariant)),
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: 12),
          if (lines.isEmpty)
            const Padding(
              padding: EdgeInsets.all(24),
              child: Center(child: Text('Không còn khoản nào')),
            ),
          for (final (i, l) in lines.indexed)
            Padding(
              padding: const EdgeInsets.only(bottom: 8),
              child: AppCard(
                padding: const EdgeInsets.fromLTRB(14, 10, 4, 10),
                onTap: () => _openSource(context, ref, l),
                child: Row(
                  children: [
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            l.name,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(fontWeight: FontWeight.w700),
                          ),
                          if (l.note != null || l.base == null || l.currency != r.baseCurrency)
                            Text(
                              [
                                if (l.note != null) l.note!,
                                if (l.currency != r.baseCurrency) hide ? l.currency : f.money(l.original, l.currency),
                                if (l.base == null) 'thiếu tỷ giá — chưa tính',
                              ].join(' · '),
                              style: TextStyle(fontSize: 12, color: l.base == null ? AppColors.warning : scheme.onSurfaceVariant),
                            ),
                        ],
                      ),
                    ),
                    Text(
                      hide ? '••••••' : (l.base == null ? '—' : f.money(l.base!)),
                      style: TextStyle(fontWeight: FontWeight.w800, color: group.isAsset ? null : AppColors.expense),
                    ),
                    PopupMenuButton<String>(
                      tooltip: 'Tuỳ chọn',
                      icon: Icon(Icons.more_vert_rounded, color: scheme.onSurfaceVariant),
                      onSelected: (v) => _exclude(context, ref, l, v),
                      itemBuilder: (_) => [
                        if (isAccount || isDebt) const PopupMenuItem(value: 'exclude', child: Text('Không tính vào tài sản ròng')),
                        if (group == NwGroup.jars && (l.note?.contains('nạp ngoài') ?? false))
                          const PopupMenuItem(value: 'jarExternal', child: Text('Không tính phần nạp ngoài')),
                        const PopupMenuItem(value: 'open', child: Text('Mở chi tiết')),
                      ],
                    ),
                  ],
                ),
              ),
            ).stagger(i),
        ],
      ),
    );
  }

  void _exclude(BuildContext context, WidgetRef ref, NwLine l, String action) {
    if (action == 'open') return _openSource(context, ref, l);
    final store = ref.read(storeProvider);
    final o = NetWorthOptions.of(store);
    switch (action) {
      case 'exclude' when group == NwGroup.accounts || group == NwGroup.negativeAccounts:
        o.copyWith(accountOverrides: {...o.accountOverrides, l.sourceId: false}).save(store);
      case 'exclude':
        o.copyWith(excludedDebts: {...o.excludedDebts, l.sourceId}).save(store);
      case 'jarExternal':
        o.copyWith(jarExternalExcluded: {...o.jarExternalExcluded, l.sourceId}).save(store);
    }
    HapticFeedback.selectionClick();
    showToast(context, 'Đã bỏ "${l.name}" khỏi tài sản ròng — bật lại ở mục "Không tính"');
  }

  void _openSource(BuildContext context, WidgetRef ref, NwLine l) {
    final f = ref.read(financeProvider);
    switch (group) {
      case NwGroup.accounts || NwGroup.negativeAccounts:
        final a = f.accounts.where((a) => a.id == l.sourceId).firstOrNull;
        if (a != null) showAccountDetailSheet(context, a);
      case NwGroup.jars:
        Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => JarDetailPage(id: l.sourceId)));
      case NwGroup.receivables || NwGroup.payables:
        Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => DebtDetailPage(id: l.sourceId)));
    }
  }
}

class _ExcludedSection extends StatelessWidget {
  const _ExcludedSection({required this.result, required this.f, required this.hide, required this.open, required this.onToggle, required this.onInclude});
  final NetWorthResult result;
  final Finance f;
  final bool hide;
  final bool open;
  final VoidCallback onToggle;
  final ValueChanged<NwExcluded> onInclude;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return AppCard(
      padding: EdgeInsets.zero,
      child: AnimatedSize(
        duration: const Duration(milliseconds: 260),
        curve: Curves.easeOutCubic,
        alignment: Alignment.topCenter,
        child: Column(
          children: [
            ListTile(
              onTap: onToggle,
              leading: Icon(Icons.visibility_off_outlined, color: scheme.onSurfaceVariant),
              title: Text('Không tính vào tài sản ròng (${result.excluded.length})', style: const TextStyle(fontWeight: FontWeight.w600)),
              subtitle: const Text('Còn tiền / nợ nhưng đang bị loại khỏi tổng', style: TextStyle(fontSize: 12)),
              trailing: AnimatedRotation(turns: open ? 0.5 : 0, duration: const Duration(milliseconds: 260), child: const Icon(Icons.expand_more_rounded)),
            ),
            if (open)
              for (final e in result.excluded)
                ListTile(
                  dense: true,
                  title: Text(e.name, maxLines: 1, overflow: TextOverflow.ellipsis),
                  subtitle: Text('${e.reason} · ${hide ? '••••••' : f.money(e.amount, e.currency)}'),
                  trailing: TextButton(onPressed: () => onInclude(e), child: const Text('Tính vào')),
                ),
          ],
        ),
      ),
    );
  }
}

class _HowItWorks extends StatelessWidget {
  const _HowItWorks();

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final style = TextStyle(fontSize: 12.5, height: 1.45, color: scheme.onSurfaceVariant);
    return Theme(
      data: Theme.of(context).copyWith(dividerColor: Colors.transparent),
      child: ExpansionTile(
        tilePadding: const EdgeInsets.symmetric(horizontal: 4),
        leading: Icon(Icons.info_outline_rounded, color: scheme.onSurfaceVariant),
        title: Text(
          'Cách tính',
          style: TextStyle(fontWeight: FontWeight.w600, color: scheme.onSurfaceVariant),
        ),
        childrenPadding: const EdgeInsets.fromLTRB(8, 0, 8, 8),
        children: [
          Text(
            '• Tài sản ròng = Tổng tài sản − Nợ phải trả, quy về tiền chính theo tỷ giá mới nhất.\n'
            '• Tài khoản: số dư thực tế (đã gồm giao dịch, chuyển khoản, nạp hũ, cho vay / đi vay có liên kết). '
            'Số dư âm (thẻ tín dụng, thấu chi) tính là nợ. Mặc định theo "Tính vào tổng số dư" và bỏ tài khoản đã lưu trữ.\n'
            '• Hũ: tiền nạp từ tài khoản đã rời tài khoản nên được cộng ở đây; tiền "nạp ngoài" mặc định được tính, có thể bỏ từng hũ.\n'
            '• Công nợ: chỉ phần gốc còn lại; khoản đã tất toán / đã xoá không tính, không cộng lãi dự kiến.\n'
            '• Thiếu tỷ giá: khoản đó chưa được cộng (không quy đổi 1:1) và tổng được đánh dấu chưa đầy đủ.\n'
            '• Xem tài sản ròng không tạo giao dịch và không đổi số dư.',
            style: style,
          ),
        ],
      ),
    );
  }
}
