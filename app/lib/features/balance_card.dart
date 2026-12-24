import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../core/format.dart';
import '../core/motion.dart';
import '../core/theme.dart';
import '../core/ui.dart';
import '../data/balance_overview.dart';
import '../data/banner_style.dart';
import '../data/gold_holdings.dart';
import '../data/home_plan.dart';
import '../data/logic.dart';
import '../data/net_worth.dart';
import '../data/session.dart';
import '../providers.dart';
import 'banner_settings.dart';
import 'home_plan.dart';
import 'net_worth_gold.dart';
import 'registry.dart';

const _mask = '••••••';

/// Quyền đọc từng chỉ tiêu của thẻ (thiếu quyền → ẩn chỉ tiêu, không suy số từ chỉ tiêu khác).
class BalanceCardPerms {
  const BalanceCardPerms({this.cash = true, this.net = true, this.debts = true, this.jars = true, this.gold = true, this.monthly = true});
  final bool cash, net, debts, jars, gold, monthly;

  factory BalanceCardPerms.of(Session s) => BalanceCardPerms(
    cash: s.can(Perm.taiKhoan),
    net: s.can(Perm.taiKhoan),
    debts: s.can(Perm.congNo),
    jars: s.can(Perm.huTietKiem),
    gold: s.can(Perm.taiKhoan),
    monthly: s.can(Perm.giaoDich),
  );
}

/// Thẻ số dư Tổng quan (đợt 2B). Dùng chung cho trang chủ, xem trước Tuỳ chỉnh và màn Cấu hình trang chủ.
/// Chỉ trình bày Finance.totalBalance / Finance.netWorth đã tính — ẩn dòng không đổi phép tính.
class BalanceOverviewCard extends StatefulWidget {
  const BalanceOverviewCard({
    super.key,
    required this.f,
    required this.options,
    required this.hide,
    required this.banner,
    this.perms = const BalanceCardPerms(),
    this.compact = true,
    this.interactive = true,
    this.onCustomize,
    this.plan,
  });

  final Finance f;
  final BalanceCardOptions options;
  final bool hide;
  final BannerTokens banner;
  final BalanceCardPerms perms;
  final bool compact;

  /// false = xem trước: không điều hướng (vẫn mở / thu được từng dòng để xem thử).
  final bool interactive;
  final VoidCallback? onCustomize;

  /// Dự báo dùng chung của Tổng quan; null = không có quyền / không dòng dự báo nào bật.
  final HomePlan? plan;

  @override
  State<BalanceOverviewCard> createState() => _BalanceOverviewCardState();
}

class _BalanceOverviewCardState extends State<BalanceOverviewCard> {
  String _focus = '';
  late bool _explain = widget.options.openExplain;

  @override
  void didUpdateWidget(covariant BalanceOverviewCard old) {
    super.didUpdateWidget(old);
    if (old.options.openExplain != widget.options.openExplain) _explain = widget.options.openExplain;
  }

  String _money(double v, [String? cur]) => widget.hide ? _mask : widget.f.money(v, cur);

  void _go(String route, {Object? extra}) {
    if (!widget.interactive) return;
    context.push(route, extra: extra);
  }

  void _toggle(String key) {
    Haptic.selectionClick();
    setState(() => _focus = _focus == key ? '' : key);
  }

  @override
  Widget build(BuildContext context) {
    final o = widget.options;
    final p = widget.perms;
    final b = widget.banner;
    final f = widget.f;
    final ov = BalanceOverview.of(f);
    final fg = b.foreground, muted = b.mutedForeground;
    final heroIsNet = (o.hero == BalanceCardOptions.heroNet && p.net) || (!p.cash && p.net);
    final hasHero = p.cash || p.net;
    final heroLabel = heroIsNet ? 'Tài sản ròng' : 'Số dư tài khoản';
    final heroValue = heroIsNet ? ov.netWorth : ov.totalBalance;
    final showSecond = o.showBoth && (heroIsNet ? p.cash : p.net);
    final (from, to) = f.monthRange(DateTime.now());
    final month = f.totalsIn(from, to);
    final gold = ov.gold;
    final showLend = o.lend && p.debts && !ov.lend.isEmpty;
    final showOwe = o.owe && p.debts && !ov.owe.isEmpty;
    final showJar = o.jar && p.jars && ov.jars != 0;
    final showGold = o.gold && p.gold && !gold.isEmpty;
    final anyLine = showLend || showOwe || showJar || showGold;
    final hiddenSome = !(o.lend && o.owe && o.jar && o.gold);
    final small = TextStyle(color: muted, fontSize: 12.5);

    Widget line({
      required String key,
      required IconData icon,
      required String label,
      required double value,
      required String semantic,
      Widget? sub,
      required List<Widget> Function() details,
    }) {
      final open = _focus == key;
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Semantics(
            button: true,
            expanded: open,
            label: '$label ${widget.hide ? 'đã ẩn số tiền' : semantic}',
            excludeSemantics: true,
            child: InkWell(
              borderRadius: BorderRadius.circular(12),
              onTap: () => _toggle(key),
              child: Padding(
                padding: const EdgeInsets.symmetric(vertical: 8),
                child: Row(
                  children: [
                    Container(
                      width: 30,
                      height: 30,
                      decoration: BoxDecoration(color: b.insetSurface, borderRadius: BorderRadius.circular(10)),
                      child: Icon(icon, size: 17, color: fg),
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            label,
                            style: TextStyle(color: fg, fontSize: 14),
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                          ),
                          ?sub,
                        ],
                      ),
                    ),
                    const SizedBox(width: 8),
                    Flexible(
                      child: FittedBox(
                        fit: BoxFit.scaleDown,
                        alignment: Alignment.centerRight,
                        child: Text(
                          _money(value),
                          style: TextStyle(color: fg, fontWeight: FontWeight.w700, fontFeatures: const [FontFeature.tabularFigures()]),
                        ),
                      ),
                    ),
                    AnimatedRotation(
                      turns: open ? 0.25 : 0,
                      duration: const Duration(milliseconds: 200),
                      child: Icon(Icons.chevron_right_rounded, color: muted, size: 20),
                    ),
                  ],
                ),
              ),
            ),
          ),
          AnimatedSize(
            duration: const Duration(milliseconds: 240),
            curve: Curves.easeOutCubic,
            alignment: Alignment.topCenter,
            child: open
                ? Container(
                    width: double.infinity,
                    margin: const EdgeInsets.only(bottom: 8),
                    padding: const EdgeInsets.all(12),
                    decoration: BoxDecoration(color: b.insetSurface, borderRadius: BorderRadius.circular(14)),
                    child: DefaultTextStyle.merge(
                      style: TextStyle(color: fg, fontSize: 13),
                      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: details()),
                    ),
                  )
                : const SizedBox(width: double.infinity),
          ),
        ],
      );
    }

    Widget link(String text, VoidCallback onTap) => Align(
      alignment: Alignment.centerLeft,
      child: TextButton(
        style: TextButton.styleFrom(foregroundColor: fg, padding: const EdgeInsets.symmetric(horizontal: 4), visualDensity: VisualDensity.compact),
        onPressed: widget.interactive ? onTap : null,
        child: Text(
          text,
          style: const TextStyle(fontWeight: FontWeight.w700, decoration: TextDecoration.underline),
        ),
      ),
    );

    List<Widget> debtDetails(DebtSide side, bool isLend) {
      final paidWord = isLend ? 'Đã thu' : 'Đã trả';
      return [
        for (final piece in side.pieces.take(6))
          InkWell(
            onTap: widget.interactive ? () => _go('/debts/detail', extra: {'id': piece.debt.id}) : null,
            child: Padding(
              padding: const EdgeInsets.symmetric(vertical: 5),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Expanded(
                        child: Text(
                          piece.debt.person,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(fontWeight: FontWeight.w600),
                        ),
                      ),
                      Text(_money(piece.remaining, piece.debt.currencyCode), style: const TextStyle(fontWeight: FontWeight.w700)),
                    ],
                  ),
                  Text(
                    'Gốc ${_money(piece.principal, piece.debt.currencyCode)} · $paidWord ${_money(piece.paid, piece.debt.currencyCode)} · '
                    '${piece.linked ? 'Gắn tài khoản' : 'Chỉ theo dõi'}${piece.counted ? '' : ' · Không tính vào tài sản ròng'}'
                    '${piece.remainingBase == null ? ' · Thiếu tỷ giá ${piece.debt.currencyCode}' : ''}',
                    style: small,
                  ),
                ],
              ),
            ),
          ),
        if (side.pieces.length > 6) Text('và ${side.pieces.length - 6} khoản khác', style: small),
        const SizedBox(height: 6),
        if (side.linked > 0)
          Text(
            isLend
                ? 'Khoản gắn tài khoản đã trừ tiền ở tài khoản lúc cho vay, nên không trừ lại khỏi số dư.'
                : 'Khoản gắn tài khoản đã cộng tiền vào tài khoản lúc vay; dư nợ được trừ khi tính tài sản ròng.',
            style: small,
          ),
        if (side.trackOnly > 0)
          Text(
            '${_money(side.trackOnly)} là khoản chỉ theo dõi (không gắn tài khoản), không làm đổi tiền tài khoản. '
            'Hãy kiểm tra khoản tiền này đã được ghi ở đâu để tránh tính hai lần.',
            style: small,
          ),
        if (side.missingRate.isNotEmpty) Text('Thiếu tỷ giá ${side.missingRate.join(', ')} — phần này chưa quy đổi.', style: small),
        link('Lịch sử & chứng từ công nợ', () => _go('/debts')),
      ];
    }

    String debtSentence(DebtSide side, bool isLend) {
      final total = _money(side.total);
      final counted = _money(side.counted);
      return isLend
          ? 'Bạn còn $total chưa thu, trong đó $counted được tính vào tài sản ròng.'
          : 'Bạn còn $total chưa trả, trong đó $counted được trừ khi tính tài sản ròng.';
    }

    Widget? goldSub() {
      final parts = <String>[];
      if (!gold.includeGold) {
        parts.add('Theo dõi riêng · không tính vào tài sản ròng');
      } else if (gold.trackedLots.isNotEmpty) {
        parts.add('Theo dõi riêng ${_money(gold.tracked)}');
      }
      if (o.goldPnl) {
        final scope = gold.includeGold ? gold.countedLots : gold.lots;
        final s = GoldHoldings.summarize(f, scope, ov.result.baseCurrency);
        final pnl = s.pnl;
        if (pnl == null) {
          parts.add('Lãi/lỗ ước tính: chưa đủ dữ liệu (0/${s.total} lô)');
        } else {
          final sign = pnl.amount > 0 ? '+' : (pnl.amount < 0 ? '−' : '');
          parts.add(
            widget.hide
                ? 'Lãi/lỗ ước tính: $_mask'
                : 'Lãi/lỗ ước tính: $sign${f.money(pnl.amount.abs())} (${goldPercentText(pnl.percent)})${s.partial ? ' · ${s.eligible}/${s.total} lô' : ''}',
          );
        }
      }
      if (parts.isEmpty) return null;
      return Text(parts.join('\n'), style: TextStyle(color: muted, fontSize: 11.5));
    }

    List<Widget> goldDetails() => [
      for (final l in gold.lots)
        InkWell(
          onTap: widget.interactive ? () => _go('/net-worth/item/${l.item.id}') : null,
          child: Padding(
            padding: const EdgeInsets.symmetric(vertical: 5),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Expanded(
                      child: Text(
                        l.item.name,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(fontWeight: FontWeight.w600),
                      ),
                    ),
                    Text(_money(l.value, l.item.currencyCode), style: const TextStyle(fontWeight: FontWeight.w700)),
                  ],
                ),
                Text(
                  [
                    l.counted ? 'Tính vào tài sản ròng' : 'Theo dõi riêng',
                    if (l.provisional) 'Tạm tính theo giá mua',
                    if (!l.hasCost) 'Chưa có giá mua',
                    if (l.lastValuation != null) 'định giá ${Fmt.date(l.lastValuation!.date)}',
                    if (l.pnl != null)
                      widget.hide
                          ? '${l.pnl!.label} $_mask'
                          : '${l.pnl!.label} ${f.money(l.pnl!.amount.abs(), l.item.currencyCode)} (${goldPercentText(l.pnl!.percent)})',
                  ].join(' · '),
                  style: small,
                ),
              ],
            ),
          ),
        ),
      if (gold.missingRate.isNotEmpty) Text('Thiếu tỷ giá ${gold.missingRate.join(', ')} — phần theo dõi riêng chưa quy đổi.', style: small),
      Text(
        gold.includeGold
            ? 'Vàng đã nằm trong phép tính tài sản ròng (nhóm Tài sản khác) — dòng này chỉ tách ra để xem, không cộng thêm.'
            : 'Đang tắt "Tính vàng vào tài sản ròng": vàng chỉ được theo dõi riêng, thay đổi giá không làm đổi tổng.',
        style: small,
      ),
      link('Cài đặt tính vàng vào tài sản ròng', () => showGoldNetWorthSettings(context)),
    ];

    final explainRows = <Widget>[
      for (final s in ov.steps)
        _MathRow(
          label: s.label,
          value: s.amount == null ? (s.note ?? '—') : '${s.sign}${_money(s.amount!)}',
          note: s.amount == null ? null : s.note,
          color: fg,
          muted: muted,
        ),
      Divider(color: muted.withValues(alpha: 0.4), height: 14),
      _MathRow(label: 'Tài sản ròng', value: _money(ov.netWorth), color: fg, muted: muted, bold: true),
      if (!ov.result.isComplete)
        Padding(
          padding: const EdgeInsets.only(top: 6),
          child: Text(
            'Thiếu tỷ giá ${ov.result.missingRateCurrencies.join(', ')}: các khoản này chưa được cộng (không quy đổi 1:1).',
            style: small.copyWith(color: AppColors.warning),
          ),
        ),
      if (ov.result.excluded.isNotEmpty)
        Padding(
          padding: const EdgeInsets.only(top: 6),
          child: Text('${ov.result.excluded.length} khoản đang không tính — xem ở màn Tài sản ròng.', style: small),
        ),
      if (hiddenSome)
        Padding(
          padding: const EdgeInsets.only(top: 6),
          child: Text('Dòng đang ẩn trên thẻ vẫn được tính; tổng các dòng đang hiện không phải là tài sản ròng.', style: small),
        ),
    ];

    return AppCard(
      padding: EdgeInsets.all(widget.compact ? 14 : 20),
      gradient: b.gradient,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Expanded(
                child: GestureDetector(
                  behavior: HitTestBehavior.opaque,
                  // Chạm nhãn / số chính: Số dư tài khoản → Tài khoản, Tài sản ròng → bảng phân tích
                  onTap: hasHero && widget.interactive ? () => _go(heroIsNet ? '/net-worth' : '/accounts') : null,
                  child: Text(hasHero ? heroLabel : 'Tổng quan', style: TextStyle(color: muted)),
                ),
              ),
              if (widget.onCustomize != null)
                IconButton(
                  tooltip: 'Tuỳ chỉnh thẻ số dư',
                  visualDensity: VisualDensity.compact,
                  color: fg,
                  onPressed: widget.onCustomize,
                  icon: const Icon(Icons.tune_rounded, size: 18),
                ),
            ],
          ),
          if (hasHero)
            Semantics(
              button: widget.interactive,
              label: '$heroLabel ${widget.hide ? 'đã ẩn số tiền' : f.money(heroValue)}',
              excludeSemantics: true,
              child: InkWell(
                borderRadius: BorderRadius.circular(12),
                onTap: widget.interactive ? () => _go(heroIsNet ? '/net-worth' : '/accounts') : null,
                child: SizedBox(
                  width: double.infinity,
                  child: FittedBox(
                    fit: BoxFit.scaleDown,
                    alignment: Alignment.centerLeft,
                    child: AnimatedAmount(
                      value: heroValue,
                      format: (v) => _money(v),
                      style: TextStyle(color: heroValue < 0 && !widget.hide ? AppColors.expense : fg, fontSize: 30, fontWeight: FontWeight.w800),
                    ),
                  ),
                ),
              ),
            ),
          if (showSecond)
            Semantics(
              button: widget.interactive,
              label: '${heroIsNet ? 'Số dư tài khoản' : 'Tài sản ròng'} ${widget.hide ? 'đã ẩn số tiền' : f.money(heroIsNet ? ov.totalBalance : ov.netWorth)}',
              excludeSemantics: true,
              child: InkWell(
                onTap: widget.interactive ? () => _go(heroIsNet ? '/accounts' : '/net-worth') : null,
                child: Padding(
                  padding: const EdgeInsets.only(top: 2, bottom: 4),
                  child: Row(
                    children: [
                      Expanded(
                        child: Text(heroIsNet ? 'Số dư tài khoản' : 'Tài sản ròng', style: TextStyle(color: fg, fontSize: 13.5)),
                      ),
                      Expanded(
                        child: FittedBox(
                          fit: BoxFit.scaleDown,
                          alignment: Alignment.centerRight,
                          child: Text(
                            _money(heroIsNet ? ov.totalBalance : ov.netWorth),
                            style: TextStyle(color: fg, fontWeight: FontWeight.w700, fontSize: 15),
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          if (o.anyForecast && p.cash && p.monthly && widget.plan != null)
            BalanceForecastRows(plan: widget.plan!, options: o, hide: widget.hide, banner: b, interactive: widget.interactive, compact: widget.compact),
          if (anyLine) Divider(color: muted.withValues(alpha: 0.35), height: 18),
          if (showLend)
            line(
              key: 'lend',
              icon: Icons.call_made_rounded,
              label: 'Cho vay chưa thu',
              value: ov.lend.total,
              semantic: f.money(ov.lend.total),
              details: () => debtDetails(ov.lend, true),
            ),
          if (showOwe)
            line(
              key: 'owe',
              icon: Icons.call_received_rounded,
              label: 'Đi vay chưa trả',
              value: ov.owe.total,
              semantic: f.money(ov.owe.total),
              details: () => debtDetails(ov.owe, false),
            ),
          if (showJar)
            line(
              key: 'jar',
              icon: Icons.savings_rounded,
              label: 'Hũ tiết kiệm',
              value: ov.jars,
              semantic: f.money(ov.jars),
              details: () => [
                for (final l in ov.result.linesOf(NwGroup.jars))
                  Padding(
                    padding: const EdgeInsets.symmetric(vertical: 4),
                    child: Row(
                      children: [
                        Expanded(child: Text([l.name, if (l.note != null) l.note!].join(' · '), maxLines: 2, overflow: TextOverflow.ellipsis)),
                        Text(_money(l.original, l.currency), style: const TextStyle(fontWeight: FontWeight.w700)),
                      ],
                    ),
                  ),
                Text('Tiền nạp từ tài khoản đã rời tài khoản nên được cộng một lần ở đây.', style: small),
                link('Mở Hũ tiết kiệm', () => _go('/jars')),
              ],
            ),
          if (showGold)
            line(
              key: 'gold',
              icon: Icons.diamond_rounded,
              label: 'Vàng và trang sức',
              value: gold.includeGold ? gold.counted : gold.tracked,
              semantic: f.money(gold.includeGold ? gold.counted : gold.tracked),
              sub: goldSub(),
              details: goldDetails,
            ),
          if (showLend && _focus != 'lend')
            Padding(
              padding: const EdgeInsets.only(top: 4),
              child: Text(debtSentence(ov.lend, true), style: small),
            ),
          if (o.monthly && p.monthly) ...[
            const SizedBox(height: 12),
            Row(
              children: [
                _Pair(label: 'Thu tháng này', value: _money(month.income), surface: b.insetSurface, color: fg, muted: muted),
                const SizedBox(width: 8),
                _Pair(label: 'Chi tháng này', value: _money(month.expense), surface: b.insetSurface, color: fg, muted: muted),
              ],
            ),
          ],
          if (p.net && p.cash) ...[
            const SizedBox(height: 6),
            Semantics(
              button: true,
              expanded: _explain,
              child: InkWell(
                borderRadius: BorderRadius.circular(10),
                onTap: () {
                  Haptic.selectionClick();
                  setState(() => _explain = !_explain);
                },
                child: Padding(
                  padding: const EdgeInsets.symmetric(vertical: 8),
                  child: Row(
                    children: [
                      Expanded(
                        child: Text(
                          'Cách tính tài sản ròng',
                          style: TextStyle(color: fg, fontWeight: FontWeight.w700, fontSize: 13.5),
                        ),
                      ),
                      AnimatedRotation(
                        turns: _explain ? 0.5 : 0,
                        duration: const Duration(milliseconds: 200),
                        child: Icon(Icons.expand_more_rounded, color: fg, size: 20),
                      ),
                    ],
                  ),
                ),
              ),
            ),
            AnimatedSize(
              duration: const Duration(milliseconds: 260),
              curve: Curves.easeOutCubic,
              alignment: Alignment.topCenter,
              child: _explain
                  ? Container(
                      width: double.infinity,
                      padding: const EdgeInsets.all(12),
                      decoration: BoxDecoration(color: b.insetSurface, borderRadius: BorderRadius.circular(14)),
                      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: explainRows),
                    )
                  : const SizedBox(width: double.infinity),
            ),
          ],
        ],
      ),
    );
  }
}

class _MathRow extends StatelessWidget {
  const _MathRow({required this.label, required this.value, required this.color, required this.muted, this.note, this.bold = false});
  final String label, value;
  final String? note;
  final Color color, muted;
  final bool bold;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.symmetric(vertical: 3),
    child: Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                label,
                style: TextStyle(color: color, fontSize: 13, fontWeight: bold ? FontWeight.w800 : FontWeight.w500),
              ),
              if (note != null) Text(note!, style: TextStyle(color: muted, fontSize: 11.5)),
            ],
          ),
        ),
        const SizedBox(width: 8),
        Flexible(
          child: Text(
            value,
            textAlign: TextAlign.right,
            style: TextStyle(
              color: color,
              fontSize: 13,
              fontWeight: bold ? FontWeight.w800 : FontWeight.w600,
              fontFeatures: const [FontFeature.tabularFigures()],
            ),
          ),
        ),
      ],
    ),
  );
}

class _Pair extends StatelessWidget {
  const _Pair({required this.label, required this.value, required this.surface, required this.color, required this.muted});
  final String label, value;
  final Color surface, color, muted;

  @override
  Widget build(BuildContext context) => Expanded(
    child: Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
      decoration: BoxDecoration(color: surface, borderRadius: BorderRadius.circular(14)),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            label,
            style: TextStyle(color: muted, fontSize: 11.5),
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
          ),
          FittedBox(
            fit: BoxFit.scaleDown,
            alignment: Alignment.centerLeft,
            child: Text(
              value,
              style: TextStyle(color: color, fontWeight: FontWeight.w700),
            ),
          ),
        ],
      ),
    ),
  );
}

/// Tuỳ chỉnh thẻ số dư: xem trước ngay bằng CÙNG widget, Huỷ giữ cấu hình cũ, Đặt lại về mặc định, Lưu theo người dùng.
Future<void> showBalanceCardSettings(BuildContext context) {
  return showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    sheetAnimationStyle: kSheetAnim,
    builder: (_) => const _BalanceCardSettings(),
  );
}

class _BalanceCardSettings extends ConsumerStatefulWidget {
  const _BalanceCardSettings();

  @override
  ConsumerState<_BalanceCardSettings> createState() => _BalanceCardSettingsState();
}

class _BalanceCardSettingsState extends ConsumerState<_BalanceCardSettings> {
  late final HomeLayout _orig = HomeLayout.of(ref.read(storeProvider));
  late BalanceCardOptions _o = _orig.balanceCard;
  late bool _hide = _orig.hideMoney;
  late bool _showNetBlock = !_orig.hidden.contains('networth');

  String _sig() => '${_o.toJson()}|$_hide|$_showNetBlock';

  void _save() {
    final store = ref.read(storeProvider);
    final cur = HomeLayout.of(store);
    final hidden = {...cur.hidden};
    _showNetBlock ? hidden.remove('networth') : hidden.add('networth');
    cur.copyWith(balanceCard: _o, hideMoney: _hide, hidden: hidden).save(store);
    Haptic.mediumImpact();
    Navigator.pop(context);
  }

  @override
  Widget build(BuildContext context) {
    final f = ref.watch(financeProvider);
    final session = ref.watch(sessionProvider);
    final perms = BalanceCardPerms.of(session);
    final banner = bannerTokensOf(ref, context);
    final scheme = Theme.of(context).colorScheme;
    final planOk = perms.cash && perms.monthly;
    final hasGold = !BalanceOverview.of(f).gold.isEmpty;

    Widget sw(String title, bool value, ValueChanged<bool> onChanged, {String? subtitle, bool enabled = true}) => SwitchListTile(
      contentPadding: EdgeInsets.zero,
      title: Text(title),
      subtitle: subtitle == null ? null : Text(subtitle, style: const TextStyle(fontSize: 12)),
      value: value,
      onChanged: enabled ? (v) => setState(() => onChanged(v)) : null,
    );

    return FormSheetBody(
      dirty: _sig,
      dirtyMessage: 'Tuỳ chỉnh thẻ số dư chưa được lưu.',
      padding: const EdgeInsets.fromLTRB(20, 8, 20, 24),
      action: FormSaveButton(label: 'Lưu', onPressed: _save),
      children: [
        Row(
          children: [
            const Expanded(
              child: Text('Tuỳ chỉnh thẻ số dư', style: TextStyle(fontSize: 20, fontWeight: FontWeight.w800)),
            ),
            TextButton(
              onPressed: () => setState(() {
                _o = BalanceCardOptions.defaults;
                _hide = false;
              }),
              child: const Text('Đặt lại'),
            ),
            IconButton(tooltip: 'Huỷ', onPressed: () => Navigator.maybePop(context), icon: const Icon(Icons.close_rounded)),
          ],
        ),
        const SizedBox(height: 8),
        Text('Xem trước', style: TextStyle(color: scheme.onSurfaceVariant, fontSize: 12.5)),
        const SizedBox(height: 6),
        BalanceOverviewCard(
          f: f,
          options: _o,
          hide: _hide,
          banner: banner,
          perms: perms,
          interactive: false,
          plan: _o.anyForecast ? ref.watch(homePlanProvider) : null,
        ),
        const SizedBox(height: 16),
        Text('Số tiền hiển thị lớn', style: TextStyle(color: scheme.onSurfaceVariant, fontSize: 12.5)),
        const SizedBox(height: 6),
        SegmentedButton<String>(
          segments: [
            ButtonSegment(value: BalanceCardOptions.heroCash, label: const Text('Số dư tài khoản'), enabled: perms.cash),
            ButtonSegment(value: BalanceCardOptions.heroNet, label: const Text('Tài sản ròng'), enabled: perms.net),
          ],
          selected: {_o.hero},
          onSelectionChanged: (s) => setState(() => _o = _o.copyWith(hero: s.first)),
        ),
        const SizedBox(height: 8),
        sw('Hiện cả hai số để đối chiếu', _o.showBoth, (v) => _o = _o.copyWith(showBoth: v)),
        sw('Cho vay chưa thu', _o.lend, (v) => _o = _o.copyWith(lend: v), enabled: perms.debts),
        sw('Đi vay chưa trả', _o.owe, (v) => _o = _o.copyWith(owe: v), enabled: perms.debts),
        sw('Hũ tiết kiệm', _o.jar, (v) => _o = _o.copyWith(jar: v), enabled: perms.jars),
        sw(
          'Hiện vàng trên Tổng quan',
          _o.gold,
          (v) => _o = _o.copyWith(gold: v),
          subtitle: hasGold ? 'Chỉ ẩn / hiện dòng. Việc tính vào tổng do cài đặt Tài sản ròng quyết định.' : 'Chưa có vàng — dòng trống được thu gọn.',
          enabled: perms.gold,
        ),
        sw('Lãi/lỗ ước tính dưới dòng vàng', _o.goldPnl, (v) => _o = _o.copyWith(goldPnl: v), enabled: perms.gold && _o.gold),
        sw('Thu và chi tháng này', _o.monthly, (v) => _o = _o.copyWith(monthly: v), enabled: perms.monthly),
        Padding(
          padding: const EdgeInsets.only(top: 10, bottom: 2),
          child: Text('Dự báo số dư tài khoản', style: TextStyle(color: scheme.onSurfaceVariant, fontSize: 12.5)),
        ),
        sw(
          'Số dư dự kiến',
          _o.forecast,
          (v) => _o = _o.copyWith(forecast: v),
          subtitle: 'Tới mốc bạn chọn, mặc định cuối kỳ.',
          enabled: planOk,
        ),
        sw('Chênh lệch so với hôm nay', _o.forecastDelta, (v) => _o = _o.copyWith(forecastDelta: v), enabled: planOk),
        sw('Ngày số dư thấp nhất', _o.forecastLow, (v) => _o = _o.copyWith(forecastLow: v), enabled: planOk),
        sw('Biểu đồ thu nhỏ', _o.forecastChart, (v) => _o = _o.copyWith(forecastChart: v), enabled: planOk),
        ListTile(
          contentPadding: EdgeInsets.zero,
          leading: const Icon(Icons.event_available_outlined),
          title: const Text('Mốc, ví và giả định'),
          subtitle: const Text('Dùng chung cho dự báo, mức chi hôm nay và khoản sắp tới'),
          trailing: const Icon(Icons.chevron_right_rounded),
          onTap: planOk ? () => showPlanSettings(context) : null,
        ),
        sw('Mở sẵn phần giải thích', _o.openExplain, (v) => _o = _o.copyWith(openExplain: v)),
        sw('Ẩn toàn bộ số tiền', _hide, (v) => _hide = v),
        sw('Hiện khối "Tài sản ròng" riêng', _showNetBlock, (v) => _showNetBlock = v, subtitle: 'Ẩn khối riêng vẫn giữ dòng tài sản ròng trên thẻ.'),
        ListTile(
          contentPadding: EdgeInsets.zero,
          leading: const Icon(Icons.diamond_outlined),
          title: const Text('Tính vàng vào tài sản ròng'),
          subtitle: const Text('Mở cài đặt Tài sản ròng → Vàng, trang sức'),
          trailing: const Icon(Icons.chevron_right_rounded),
          onTap: perms.gold ? () => showGoldNetWorthSettings(context) : null,
        ),
        const SizedBox(height: 4),
        Text(
          'Ẩn một dòng chỉ thay đổi cách hiển thị. Muốn loại một khoản khỏi phép tính, hãy dùng cài đặt Tài sản ròng.',
          style: TextStyle(color: scheme.onSurfaceVariant, fontSize: 12.5),
        ),
      ],
    );
  }
}
