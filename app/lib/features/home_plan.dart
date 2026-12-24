// Tổng quan tài chính (V1–V2) — giao diện: dòng dự báo trên thẻ số dư, khối "Hôm nay còn có thể chi", "Sắp tới", cảnh báo,
// ba màn chi tiết và bảng tuỳ chỉnh giả định. Mọi số lấy từ HomePlan; không tự ghi giao dịch, không tự chuyển tiền.
// Ẩn tiền: thay số bằng dấu chấm, không vẽ biểu đồ, nhãn trợ năng cũng không đọc số.
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart' show FilteringTextInputFormatter;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../core/format.dart';
import '../core/motion.dart';
import '../core/theme.dart';
import '../core/ui.dart';
import '../data/balance_overview.dart';
import '../data/banner_style.dart';
import '../data/home_plan.dart';
import '../data/local_store.dart' show E;
import '../data/models.dart';
import '../data/report/report_config.dart';
import '../data/report/report_engine.dart';
import '../data/report/report_planning.dart';
import '../data/session.dart';
import '../providers.dart';
import 'registry.dart';
import 'report/report_pages.dart';
import 'report/report_widgets.dart';

const _mask = '••••••';

String _m(HomePlan p, double v, bool hide) => hide ? _mask : p.f.money(v);
String _signed(HomePlan p, double v, bool hide) => hide ? _mask : '${v < 0 ? '−' : (v > 0 ? '+' : '')}${p.f.money(v.abs())}';
String _dayLabel(HomePlan p, DateTime d) => d == p.today ? 'Hôm nay' : Fmt.dateShort(d);

/// Câu cảnh báo (tách rõ âm tiền / dưới mức giữ lại / ví thiếu / thiếu dữ liệu).
String planAlertText(HomePlan p, PlanAlert a, {required bool hide}) {
  if (a.kind == PlanAlertKind.incomplete) return 'Thiếu tỷ giá ${a.missing.join(', ')} nên chưa thể cảnh báo thiếu tiền';
  final day = a.date == p.today ? (a.grows ? 'Từ hôm nay' : 'Hôm nay') : '${a.grows ? 'Từ ngày' : 'Ngày'} ${Fmt.dateShort(a.date!)}';
  final amount = '${a.grows ? 'tới ' : ''}${_m(p, a.amount, hide)}';
  final before = a.before == null ? '' : ' trước khi ${a.beforeIsSalary ? 'lương' : 'khoản thu'} về ngày ${Fmt.dateShort(a.before!)}';
  return switch (a.kind) {
    PlanAlertKind.negative => '$day có thể thiếu $amount$before',
    PlanAlertKind.belowReserve => '$day có thể thấp hơn mức muốn giữ $amount$before',
    _ => '$day, ${a.wallet} có thể thiếu $amount',
  };
}

// ───────────────────────── Thẻ số dư ─────────────────────────

/// Các dòng dự báo trên thẻ số dư; mỗi dòng một công tắc.
class BalanceForecastRows extends StatelessWidget {
  const BalanceForecastRows({
    super.key,
    required this.plan,
    required this.options,
    required this.hide,
    required this.banner,
    required this.interactive,
    this.compact = true,
  });
  final HomePlan plan;
  final BalanceCardOptions options;
  final bool hide, interactive, compact;
  final BannerTokens banner;

  @override
  Widget build(BuildContext context) {
    final p = plan, o = options;
    final fg = banner.foreground, muted = banner.mutedForeground;
    final until = Fmt.dateShort(p.horizon.until);
    final small = TextStyle(color: muted, fontSize: 12.5);
    Widget body;
    if (p.blocked case final why?) {
      body = Text('Dự báo chưa đủ dữ liệu: $why', style: small);
    } else {
      final fc = p.forecast, low = fc.lowest;
      final netHero = o.hero == BalanceCardOptions.heroNet;
      Widget row(String label, String value, {bool strong = false}) => Padding(
        padding: const EdgeInsets.symmetric(vertical: 2),
        child: Row(
          children: [
            Expanded(
              flex: 5,
              child: Text(label, style: strong ? TextStyle(color: fg, fontSize: 13.5) : small),
            ),
            const SizedBox(width: 8),
            Expanded(
              flex: 4,
              child: FittedBox(
                fit: BoxFit.scaleDown,
                alignment: Alignment.centerRight,
                child: Text(
                  value,
                  style: TextStyle(
                    color: fg,
                    fontSize: strong ? 15 : 12.5,
                    fontWeight: strong ? FontWeight.w700 : FontWeight.w600,
                    fontFeatures: const [FontFeature.tabularFigures()],
                  ),
                ),
              ),
            ),
          ],
        ),
      );
      body = Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (o.forecast) row(netHero ? 'Dự báo số dư tài khoản hết $until' : 'Dự kiến hết $until', _m(p, fc.endBalance, hide), strong: true),
          if (o.forecastDelta) row('Chênh lệch đến $until', _signed(p, p.delta, hide)),
          if (o.forecastLow && low != null) row('Thấp nhất: ${low.date == p.today ? 'hôm nay' : Fmt.dateShort(low.date)}', _m(p, low.base, hide)),
          if (o.forecastChart && !hide)
            Padding(
              padding: const EdgeInsets.only(top: 6, bottom: 2),
              child: ExcludeSemantics(
                child: PlanChart(plan: p, historyDays: 14, height: compact ? 44 : 60, line: fg, faint: muted.withValues(alpha: 0.5)),
              ),
            ),
          if (o.forecast && fc.dailyFlexible == null)
            Text(
              fc.flexibleIssue == FlexibleIssue.missingRate ? '${p.engine.flexibleNote(fc.history)} Chỉ tính khoản có lịch.' : 'Chỉ tính khoản có lịch',
              style: small.copyWith(fontSize: 11.5),
            ),
          if (p.customScope) Text('Trong ${p.accounts.length} ví đã chọn', style: small.copyWith(fontSize: 11.5)),
        ],
      );
    }
    return Semantics(
      button: interactive,
      child: InkWell(
        key: const ValueKey('balance-forecast'),
        borderRadius: BorderRadius.circular(12),
        onTap: interactive ? () => context.push('/plan/forecast') : null,
        child: Padding(padding: const EdgeInsets.symmetric(vertical: 4), child: body),
      ),
    );
  }
}

/// Biểu đồ nhẹ: thực tế nét liền (chỉ khi có bút toán), dự báo nét đứt; vạch 0 khi có ngày âm.
class PlanChart extends StatelessWidget {
  const PlanChart({super.key, required this.plan, required this.historyDays, required this.height, required this.line, required this.faint});
  final HomePlan plan;
  final int historyDays;
  final double height;
  final Color line, faint;

  @override
  Widget build(BuildContext context) => RepaintBoundary(
    child: SizedBox(
      height: height,
      width: double.infinity,
      child: CustomPaint(
        painter: PlanChartPainter(
          past: [for (final h in plan.history(historyDays)) h.balance],
          now: plan.forecast.startBalance,
          next: [for (final x in plan.forecast.points) x.base],
          line: line,
          faint: faint,
        ),
      ),
    ),
  );
}

class PlanChartPainter extends CustomPainter {
  PlanChartPainter({required this.past, required this.now, required this.next, required this.line, required this.faint});
  final List<double> past, next;
  final double now;
  final Color line, faint;

  @override
  void paint(Canvas canvas, Size size) {
    final all = [...past, now, ...next];
    if (all.length < 2 || size.width <= 0) return;
    var lo = all.reduce(math.min), hi = all.reduce(math.max);
    if (hi - lo < 1) {
      lo -= 1;
      hi += 1;
    }
    double x(int i) => i * size.width / (all.length - 1);
    double y(double v) => 3 + (size.height - 6) * (1 - (v - lo) / (hi - lo));
    final pen = Paint()
      ..color = line
      ..strokeWidth = 2
      ..style = PaintingStyle.stroke
      ..strokeCap = StrokeCap.round;
    if (lo < 0 && hi > 0) {
      canvas.drawLine(
        Offset(0, y(0)),
        Offset(size.width, y(0)),
        Paint()
          ..color = faint
          ..strokeWidth = 1,
      );
    }
    final solid = Path()..moveTo(x(0), y(all[0]));
    for (var i = 1; i <= past.length; i++) {
      solid.lineTo(x(i), y(all[i]));
    }
    if (past.isNotEmpty) canvas.drawPath(solid, pen);
    final dashed = Path()..moveTo(x(past.length), y(now));
    for (var i = past.length + 1; i < all.length; i++) {
      dashed.lineTo(x(i), y(all[i]));
    }
    for (final m in dashed.computeMetrics()) {
      for (var d = 0.0; d < m.length; d += 8) {
        canvas.drawPath(m.extractPath(d, math.min(d + 4, m.length)), pen);
      }
    }
    canvas.drawCircle(Offset(x(past.length), y(now)), 3, Paint()..color = line);
  }

  @override
  bool shouldRepaint(PlanChartPainter o) =>
      o.now != now ||
      o.line != line ||
      o.faint != faint ||
      o.past.length != past.length ||
      o.next.length != next.length ||
      !_same(o.past, past) ||
      !_same(o.next, next);
  static bool _same(List<double> a, List<double> b) {
    for (var i = 0; i < a.length; i++) {
      if (a[i] != b[i]) return false;
    }
    return true;
  }
}

// ───────────────────────── Khối trang chủ ─────────────────────────

class PlanAlertCard extends StatelessWidget {
  const PlanAlertCard({super.key, required this.plan, required this.hide, required this.interactive});
  final HomePlan plan;
  final bool hide, interactive;

  @override
  Widget build(BuildContext context) {
    final a = plan.alert!;
    final color = a.kind == PlanAlertKind.negative ? AppColors.expense : AppColors.warning;
    return AppCard(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
      color: Color.alphaBlend(color.withValues(alpha: 0.14), Theme.of(context).colorScheme.surface),
      onTap: interactive ? () => context.push(a.kind == PlanAlertKind.wallet ? '/plan/spend' : '/plan/forecast') : null,
      child: Row(
        children: [
          Icon(Icons.warning_amber_rounded, color: color, size: 22),
          const SizedBox(width: 10),
          Expanded(
            child: Text(
              planAlertText(plan, a, hide: hide),
              style: const TextStyle(fontWeight: FontWeight.w600),
            ),
          ),
        ],
      ),
    );
  }
}

class SpendTodayCard extends StatelessWidget {
  const SpendTodayCard({super.key, required this.plan, required this.hide, required this.interactive});
  final HomePlan plan;
  final bool hide, interactive;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final small = TextStyle(fontSize: 12.5, color: scheme.onSurfaceVariant);
    final none = plan.accounts.isEmpty;
    final s = plan.spend;
    return AppCard(
      onTap: interactive ? () => context.push('/plan/spend') : null,
      child: Row(
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text('Hôm nay còn có thể chi khoảng', style: small),
                const SizedBox(height: 2),
                if (none || !s.complete)
                  Text(
                    none ? 'Chưa có ví nào trong phạm vi' : 'Chưa đủ dữ liệu: thiếu tỷ giá ${s.missing.join(', ')}',
                    style: const TextStyle(fontWeight: FontWeight.w700),
                  )
                else ...[
                  FittedBox(
                    fit: BoxFit.scaleDown,
                    alignment: Alignment.centerLeft,
                    child: Semantics(
                      label: hide ? 'đã ẩn số tiền' : plan.f.money(s.left),
                      excludeSemantics: true,
                      child: AnimatedAmount(
                        value: s.left,
                        format: (v) => _m(plan, v, hide),
                        style: const TextStyle(fontSize: 24, fontWeight: FontWeight.w800),
                      ),
                    ),
                  ),
                  const SizedBox(height: 2),
                  Text(
                    s.shortfall > 0
                        ? 'Kế hoạch đến ${Fmt.dateShort(s.until)} đang thiếu ${_m(plan, s.shortfall, hide)}'
                        : [
                            s.reserveSet ? 'Giữ lại ${_m(plan, s.reserve, hide)}' : 'Chưa đặt mức giữ lại',
                            if (s.cap != null) 'theo định mức tổng' else 'đến ${Fmt.dateShort(s.until)}',
                          ].join(' · '),
                    style: small,
                  ),
                ],
              ],
            ),
          ),
          Icon(Icons.chevron_right_rounded, color: scheme.onSurfaceVariant),
        ],
      ),
    );
  }
}

/// "100.000 ₫ ngày 25/12": số tiền luôn đi với ngày của chính nó.
String _shortText(HomePlan p, WalletShort s, bool hide) => '${_m(p, s.amount, hide)} ngày ${Fmt.dateShort(s.date)}';

/// Có khoản trong khung [days] ngày bị bỏ ra vì thiếu tỷ giá: không được nói chắc là không có khoản nào.
String _missingRate(Set<String> missing, int days) =>
    'Khoản dùng ${missing.join(', ')} ${days == 1 ? 'hôm nay' : 'trong $days ngày tới'} chưa hiện vì thiếu tỷ giá.';

class UpcomingCard extends StatelessWidget {
  const UpcomingCard({super.key, required this.plan, required this.hide, required this.interactive, required this.max, required this.walletWarning});
  final HomePlan plan;
  final bool hide, interactive, walletWarning;
  final int max;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final (:items, :missing, waiting: _) = plan.dueWithin();
    final days = plan.config.upcomingDays;
    final small = TextStyle(fontSize: 12.5, color: scheme.onSurfaceVariant);
    // Ví thiếu là cảnh báo: chỉ nhắc khi khối cảnh báo đang bật và đang nói chuyện khác (âm tổng thì đã bao gồm)
    final short = walletWarning && plan.alert?.kind == PlanAlertKind.belowReserve ? plan.firstShort : null;
    return AppCard(
      padding: const EdgeInsets.symmetric(vertical: 6),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (items.isEmpty)
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
              child: Text(
                missing.isNotEmpty
                    ? _missingRate(missing, days)
                    : (days == 1 ? 'Hôm nay không có khoản nào đến hạn' : 'Không có khoản nào trong $days ngày tới'),
                style: small,
              ),
            ),
          for (final i in items.take(max))
            PlanItemTile(plan: plan, item: i, hide: hide, onTap: interactive ? () => openPlanItem(context, i, plan.perms) : null),
          if (items.length > max)
            InkWell(
              onTap: interactive ? () => context.push('/plan/upcoming') : null,
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
                child: Text(
                  'và ${items.length - max} khoản khác',
                  style: TextStyle(color: scheme.primary, fontWeight: FontWeight.w600),
                ),
              ),
            ),
          if (items.isNotEmpty && missing.isNotEmpty)
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 4, 16, 10),
              child: Text(_missingRate(missing, days), style: small),
            ),
          if (short != null)
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 4, 16, 10),
              child: Text(
                '${short.account.name} có thể thiếu ${_shortText(plan, short.first!, hide)}',
                style: const TextStyle(fontSize: 12.5, color: AppColors.warning, fontWeight: FontWeight.w600),
              ),
            ),
        ],
      ),
    );
  }
}

/// Mở màn gốc của khoản. Xác nhận thanh toán vẫn qua luồng sẵn có ở màn đó.
void openPlanItem(BuildContext context, ForecastItem i, PlanPerms perms) {
  switch (i.kind) {
    case ForecastItemKind.recurring:
      context.push('/recurring');
    case ForecastItemKind.debtDue || ForecastItemKind.debtCollect:
      if (perms.debts) context.push('/debts/detail', extra: {'id': i.sourceId});
    case ForecastItemKind.jarPlan:
      if (perms.jars) context.push('/jars/detail', extra: {'id': i.sourceId});
    case ForecastItemKind.scenario:
      break;
  }
}

class PlanItemTile extends StatelessWidget {
  const PlanItemTile({super.key, required this.plan, required this.item, required this.hide, this.onTap, this.trailing});
  final HomePlan plan;
  final ForecastItem item;
  final bool hide;
  final VoidCallback? onTap;
  final Widget? trailing;

  @override
  Widget build(BuildContext context) {
    final i = item;
    final scheme = Theme.of(context).colorScheme;
    final account = plan.f.account(i.accountId)?.name;
    final note = [
      if (i.overdue) 'Quá hạn từ ${Fmt.dateShort(i.dueDate!)}' else _dayLabel(plan, i.date),
      ?account,
      if (i.overdue && i.kind == ForecastItemKind.recurring) i.amount > 0 ? 'chưa nhận, không tính vào dự báo' : 'chưa ghi',
      if (i.needsConfirm) 'cần xác nhận',
    ].join(' · ');
    return InkWell(
      onTap: onTap,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 9),
        child: Row(
          children: [
            Icon(
              switch (i.kind) {
                ForecastItemKind.recurring => Icons.event_repeat_rounded,
                ForecastItemKind.jarPlan => Icons.savings_rounded,
                _ => Icons.handshake_rounded,
              },
              size: 20,
              color: i.overdue ? AppColors.expense : scheme.primary,
            ),
            const SizedBox(width: 12),
            Expanded(
              flex: 3,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    plan.labelOf(i),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(fontWeight: FontWeight.w600),
                  ),
                  Text(note, style: TextStyle(fontSize: 12, color: i.overdue ? AppColors.expense : scheme.onSurfaceVariant)),
                ],
              ),
            ),
            const SizedBox(width: 8),
            Expanded(
              flex: 2,
              child: FittedBox(
                fit: BoxFit.scaleDown,
                alignment: Alignment.centerRight,
                child: Text(
                  _signed(plan, i.amount, hide),
                  style: TextStyle(fontWeight: FontWeight.w700, color: hide || i.amount < 0 ? null : AppColors.income),
                ),
              ),
            ),
            ?trailing,
          ],
        ),
      ),
    );
  }
}

// ───────────────────────── Màn chi tiết ─────────────────────────

/// Khung chung: đọc HomePlan và cờ ẩn tiền; không có quyền → không hiện số liệu.
class _PlanScaffold extends ConsumerWidget {
  const _PlanScaffold({required this.title, required this.builder});
  final String title;
  final List<Widget> Function(BuildContext context, HomePlan plan, bool hide) builder;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final plan = ref.watch(homePlanProvider);
    final hide = HomeLayout.of(ref.watchTables(const [E.appSettings])).hideMoney;
    return Scaffold(
      appBar: AppBar(
        title: Text(title),
        actions: [
          if (plan != null) IconButton(tooltip: 'Mốc, ví và mức giữ lại', onPressed: () => showPlanSettings(context), icon: const Icon(Icons.tune_rounded)),
        ],
      ),
      body: plan == null
          ? const EmptyState(icon: Icons.lock_outline_rounded, title: 'Không có quyền xem', subtitle: 'Cần quyền xem tài khoản và giao dịch.')
          : ListView(padding: const EdgeInsets.fromLTRB(16, 8, 16, 32), children: builder(context, plan, hide)),
    );
  }
}

class _Line extends StatelessWidget {
  const _Line(this.label, this.value, {this.bold = false, this.note});
  final String label, value;
  final String? note;
  final bool bold;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.symmetric(vertical: 5),
    child: Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Expanded(
          flex: 3,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(label, style: TextStyle(fontWeight: bold ? FontWeight.w800 : FontWeight.w500)),
              if (note != null) Text(note!, style: TextStyle(fontSize: 12, color: Theme.of(context).colorScheme.onSurfaceVariant)),
            ],
          ),
        ),
        const SizedBox(width: 10),
        Expanded(
          flex: 2,
          child: FittedBox(
            fit: BoxFit.scaleDown,
            alignment: Alignment.centerRight,
            child: Text(
              value,
              style: TextStyle(fontWeight: bold ? FontWeight.w800 : FontWeight.w600, fontFeatures: const [FontFeature.tabularFigures()]),
            ),
          ),
        ),
      ],
    ),
  );
}

/// Dự báo số dư: biểu đồ, ngày thấp nhất, phép tính và mô phỏng cùng phạm vi.
class PlanForecastPage extends ConsumerStatefulWidget {
  const PlanForecastPage({super.key});

  @override
  ConsumerState<PlanForecastPage> createState() => _PlanForecastPageState();
}

class _PlanForecastPageState extends ConsumerState<PlanForecastPage> {
  /// Mốc xem thử trên màn này; null = mốc đã lưu. Không ghi cấu hình cho tới khi người dùng bấm áp dụng.
  PlanHorizon? _h;
  (HomePlan, PlanHorizon, HomePlan)? _memo;

  HomePlan _view(HomePlan saved) {
    final h = _h;
    if (h == null || saved.horizon.kinds.contains(h)) return saved;
    final m = _memo;
    if (m != null && identical(m.$1, saved) && m.$2 == h) return m.$3;
    final v = HomePlan(saved.f, saved.config, saved.today, perms: saved.perms, horizon: h);
    _memo = (saved, h, v);
    return v;
  }

  void _simulate(HomePlan p, bool hide) {
    final owner = ref.read(sessionProvider).userId ?? '';
    final repo = ReportConfigRepo(p.f.store, owner);
    Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => ScenarioPage(
          c: RCtx(
            e: ReportEngine(p.f, owner: owner),
            q: ReportFilter(anchor: p.today),
            cfg: repo.load(),
            hide: hide,
            saveCfg: repo.save,
            setFilter: (_) {},
          ),
          until: p.horizon.until,
          assume: p.assume,
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final canSimulate = ref.watch(sessionProvider.select((s) => s.can(Perm.thongKe)));
    return _PlanScaffold(
      title: 'Dự báo số dư',
      builder: (context, saved, hide) {
        final p = _view(saved);
        final scheme = Theme.of(context).colorScheme;
        final small = TextStyle(fontSize: 12.5, color: scheme.onSurfaceVariant);
        final fc = p.forecast, low = fc.lowest, drop = p.biggestDrop, alert = p.alert;
        double sum(bool Function(ForecastItem) t) => fc.items.where(t).fold(0.0, (s, i) => s + i.amount);
        final known = sum((_) => true);
        final flexible = fc.endBalance - fc.startBalance - known;
        final until = Fmt.date(p.horizon.until);
        final last = fc.points.lastOrNull;
        return [
          Wrap(
            spacing: 8,
            children: [
              for (final o in p.options)
                ChoiceChip(label: Text(o.label), selected: o.until == p.horizon.until, onSelected: (_) => setState(() => _h = o.kinds.first)),
            ],
          ),
          if (p.horizon.until != saved.horizon.until)
            Align(
              alignment: Alignment.centerLeft,
              child: TextButton(
                onPressed: () {
                  PlanConfig.of(p.f.store).copyWith(horizon: _h).save(p.f.store);
                  showToast(context, 'Tổng quan sẽ dự báo đến $until');
                },
                child: const Text('Dùng mốc này trên Tổng quan'),
              ),
            ),
          const SizedBox(height: 8),
          AppCard(
            child: p.blocked != null
                ? Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      const Text('Chưa đủ dữ liệu để dự báo', style: TextStyle(fontWeight: FontWeight.w700)),
                      const SizedBox(height: 4),
                      Text(p.blocked!, style: small),
                      TextButton(
                        onPressed: () => context.push(p.accounts.isEmpty ? '/accounts' : '/currencies'),
                        child: Text(p.accounts.isEmpty ? 'Mở Tài khoản' : 'Bổ sung tỷ giá'),
                      ),
                    ],
                  )
                : Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Text('Dự kiến hết $until', style: small),
                      FittedBox(
                        fit: BoxFit.scaleDown,
                        alignment: Alignment.centerLeft,
                        child: Text(
                          _m(p, fc.endBalance, hide),
                          style: TextStyle(fontSize: 28, fontWeight: FontWeight.w800, color: !hide && fc.endBalance < 0 ? AppColors.expense : null),
                        ),
                      ),
                      Text('${_signed(p, p.delta, hide)} so với hôm nay', style: small),
                      if (last?.low != null) Text('Dải ước tính ${_m(p, last!.low!, hide)} đến ${_m(p, last.high!, hide)}', style: small),
                      const SizedBox(height: 12),
                      if (hide)
                        const SizedBox(height: 60, child: Center(child: Text('Biểu đồ đang ẩn cùng số tiền')))
                      else ...[
                        Semantics(
                          label: 'Biểu đồ số dư: hôm nay ${p.f.money(fc.startBalance)}, hết $until dự kiến ${p.f.money(fc.endBalance)}',
                          child: PlanChart(plan: p, historyDays: 30, height: 150, line: scheme.primary, faint: AppColors.expense),
                        ),
                        const SizedBox(height: 6),
                        Text(p.history(30).isEmpty ? 'Nét đứt: dự kiến' : 'Nét liền: thực tế đã ghi · Nét đứt: dự kiến', style: small),
                      ],
                      const Divider(height: 24),
                      if (low != null) _Line('Thấp nhất ${low.date == p.today ? 'hôm nay' : 'ngày ${Fmt.dateShort(low.date)}'}', _m(p, low.base, hide)),
                      if (drop != null) _Line('Khoản giảm nhiều nhất', _m(p, -drop.amount, hide), note: '${p.labelOf(drop)} · ${_dayLabel(p, drop.date)}'),
                      if (alert != null)
                        Padding(
                          padding: const EdgeInsets.only(top: 6),
                          child: Text(
                            planAlertText(p, alert, hide: hide),
                            style: TextStyle(color: alert.kind == PlanAlertKind.negative ? AppColors.expense : AppColors.warning, fontWeight: FontWeight.w600),
                          ),
                        ),
                    ],
                  ),
          ),
          if (p.blocked == null) ...[
            const SectionTitle('Cách tính'),
            AppCard(
              child: Column(
                children: [
                  _Line('Số dư hiện tại', _m(p, fc.startBalance, hide), note: '${p.accounts.length} ví'),
                  _Line('Thu có lịch', _signed(p, sum((i) => i.kind == ForecastItemKind.recurring && i.amount > 0), hide)),
                  _Line('Chi và chuyển có lịch', _signed(p, sum((i) => i.kind == ForecastItemKind.recurring && i.amount < 0), hide)),
                  _Line('Công nợ đến hạn', _signed(p, sum((i) => i.kind == ForecastItemKind.debtDue || i.kind == ForecastItemKind.debtCollect), hide)),
                  _Line('Góp hũ theo kế hoạch', _signed(p, sum((i) => i.kind == ForecastItemKind.jarPlan), hide)),
                  _Line(
                    'Chi linh hoạt ước tính',
                    fc.dailyFlexible == null ? 'Chưa tính' : _signed(p, flexible, hide),
                    note: fc.dailyFlexible == null
                        ? '${p.engine.flexibleNote(fc.history)} Chỉ tính khoản có lịch.'
                        : '${_m(p, fc.dailyFlexible!, hide)} mỗi ngày; hôm nay đã chi ${_m(p, fc.spentToday, hide)}',
                  ),
                  if (fc.flexibleIssue == FlexibleIssue.missingRate)
                    Align(
                      alignment: Alignment.centerLeft,
                      child: TextButton(onPressed: () => context.push('/currencies'), child: const Text('Bổ sung tỷ giá')),
                    ),
                  const Divider(),
                  _Line('Dự kiến hết $until', _m(p, fc.endBalance, hide), bold: true),
                ],
              ),
            ),
            if (canSimulate) ...[
              const SizedBox(height: 12),
              OutlinedButton.icon(onPressed: () => _simulate(p, hide), icon: const Icon(Icons.science_outlined), label: const Text('Mô phỏng với các số này')),
            ],
            if (fc.items.isNotEmpty) ...[
              const SectionTitle('Khoản đã tính'),
              AppCard(
                padding: const EdgeInsets.symmetric(vertical: 6),
                child: Column(
                  children: [for (final i in fc.items) PlanItemTile(plan: p, item: i, hide: hide, onTap: () => openPlanItem(context, i, p.perms))],
                ),
              ),
            ],
            const SizedBox(height: 12),
            Text(
              [
                'Mỗi mốc là số dư cuối ngày, theo tỷ giá hiện tại. Đây là ước tính, thu nhập chưa nhận có thể thay đổi.',
                if (p.debtsWithoutDue > 0) '${p.debtsWithoutDue} khoản nợ phải trả chưa có hạn nên không nằm trong dự báo.',
                if (!p.config.includeUnconfirmed) 'Đang bỏ qua các khoản cần xác nhận.',
                if (fc.waiting.isNotEmpty) '${fc.waiting.length} khoản thu quá hạn chưa nhận nên không được cộng.',
              ].join(' '),
              style: small,
            ),
          ],
        ];
      },
    );
  }
}

/// Mức chi hôm nay: công thức từng bước và kiểm tra từng ví.
class PlanSpendPage extends StatelessWidget {
  const PlanSpendPage({super.key});

  @override
  Widget build(BuildContext context) => _PlanScaffold(
    title: 'Mức chi hôm nay',
    builder: (context, p, hide) {
      final s = p.spend;
      final scheme = Theme.of(context).colorScheme;
      final small = TextStyle(fontSize: 12.5, color: scheme.onSurfaceVariant);
      final until = Fmt.dateShort(s.until);
      final unlinked = p.unlinked;
      if (p.accounts.isEmpty || !s.complete) {
        return [
          EmptyState(
            icon: Icons.info_outline_rounded,
            title: 'Chưa đủ dữ liệu',
            subtitle: p.accounts.isEmpty ? 'Chưa có ví nào trong phạm vi.' : 'Thiếu tỷ giá ${s.missing.join(', ')}.',
            action: FilledButton.tonal(
              onPressed: () => context.push(p.accounts.isEmpty ? '/accounts' : '/currencies'),
              child: Text(p.accounts.isEmpty ? 'Mở Tài khoản' : 'Bổ sung tỷ giá'),
            ),
          ),
        ];
      }
      return [
        AppCard(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text('Hôm nay còn có thể chi khoảng', style: small),
              FittedBox(
                fit: BoxFit.scaleDown,
                alignment: Alignment.centerLeft,
                child: Text(_m(p, s.left, hide), style: const TextStyle(fontSize: 28, fontWeight: FontWeight.w800)),
              ),
              if (s.shortfall > 0)
                Text(
                  'Kế hoạch đến $until đang thiếu ${_m(p, s.shortfall, hide)}. Bạn có thể giảm mức giữ lại hoặc dời khoản chưa gấp.',
                  style: const TextStyle(color: AppColors.warning, fontWeight: FontWeight.w600),
                ),
              Text('Gợi ý theo kế hoạch, bạn vẫn ghi được khoản vượt mức.', style: small),
            ],
          ),
        ),
        const SectionTitle('Cách tính'),
        AppCard(
          child: Column(
            children: [
              _Line('Số dư các ví chi tiêu', _m(p, s.balance, hide), note: '${p.accounts.length} ví'),
              _Line('Khoản phải trả và góp hũ đến $until', _signed(p, -s.obligations, hide)),
              _Line(
                'Mức muốn giữ lại',
                s.reserveSet ? _signed(p, -s.reserve, hide) : 'Chưa đặt',
                note: s.reserveSet ? null : 'Bấm nút tuỳ chỉnh ở góc trên để đặt.',
              ),
              _Line(s.free < 0 ? 'Đang thiếu' : 'Còn phân bổ được', _m(p, s.free.abs(), hide), bold: true),
              const Divider(),
              if (s.free >= 0) _Line('Mức cho cả ngày', _m(p, s.dayLevel, hide), note: 'Chia cho ${s.days} ngày còn lại, gồm hôm nay'),
              _Line('Đã chi linh hoạt hôm nay', _m(p, s.spent, hide)),
              if (s.cap case final cap?) _Line('Trần theo định mức "${cap.budget.name}"', _m(p, cap.left, hide), note: 'Đang dùng mức này vì thấp hơn.'),
              _Line('Còn có thể chi', _m(p, s.left, hide), bold: true),
              if (s.budgetsIncomplete)
                Text('Có định mức tổng còn giao dịch thiếu tỷ giá nên chưa dùng làm trần.', style: small.copyWith(color: AppColors.warning)),
            ],
          ),
        ),
        Padding(
          padding: const EdgeInsets.only(top: 8),
          child: Text('Thu nhập chưa nhận không được chia. Khoản định kỳ đã ghi hôm nay không tính vào chi linh hoạt.', style: small),
        ),
        const SectionTitle('Theo từng ví'),
        AppCard(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              for (final w in p.wallets)
                _Line(
                  w.account.name,
                  w.balance == null ? 'Thiếu tỷ giá' : _m(p, w.balance!, hide),
                  note: w.short
                      ? ['Có thể thiếu ${_shortText(p, w.first!, hide)}', if (w.deepens) 'Thiếu nhiều nhất ${_shortText(p, w.worst!, hide)}'].join('\n')
                      : w.missing.isNotEmpty
                      ? 'Có khoản dùng ${w.missing.join(', ')} chưa có tỷ giá nên chưa biết ví đủ hay thiếu'
                      : (w.outflow > 0
                            ? 'Đã gắn ${_m(p, w.outflow, hide)} phải trả đến ${Fmt.dateShort(p.horizon.until)}'
                            : 'Không có khoản phải trả nào gắn với ví này'),
                ),
              Text('Chỉ xét khoản đã gắn với từng ví. App không tự chuyển tiền giữa các ví.', style: small),
            ],
          ),
        ),
        if (unlinked.isNotEmpty) ...[
          const SectionTitle('Chưa chọn ví trả'),
          AppCard(
            padding: const EdgeInsets.symmetric(vertical: 6),
            child: Column(
              children: [
                for (final i in {for (final i in unlinked) i.sourceId: i}.values)
                  PlanItemTile(
                    plan: p,
                    item: i,
                    hide: hide,
                    onTap: () => _pickWallet(context, p, i),
                    trailing: const Padding(padding: EdgeInsets.only(left: 6), child: Icon(Icons.edit_outlined, size: 18)),
                  ),
              ],
            ),
          ),
        ],
      ];
    },
  );

  /// Chọn ví dự định trả: chỉ lưu vào kế hoạch, không sửa khoản nợ / hũ.
  Future<void> _pickWallet(BuildContext context, HomePlan p, ForecastItem i) async {
    final id = await showModalBottomSheet<String>(
      context: context,
      showDragHandle: true,
      sheetAnimationStyle: kSheetAnim,
      builder: (ctx) => SafeArea(
        child: ListView(
          shrinkWrap: true,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 0, 20, 8),
              child: Text('Trả "${p.labelOf(i)}" từ ví nào?', style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w800)),
            ),
            for (final a in p.f.accounts.where((a) => !a.isArchived))
              ListTile(
                title: Text(a.name),
                subtitle: p.accounts.contains(a.id) ? null : const Text('Ngoài phạm vi: khoản này sẽ không trừ vào dự báo'),
                onTap: () => Navigator.pop(ctx, a.id),
              ),
          ],
        ),
      ),
    );
    if (id == null || i.sourceId == null) return;
    final cfg = PlanConfig.of(p.f.store);
    cfg.copyWith(payFrom: {...cfg.payFrom, i.sourceId!: id}).save(p.f.store);
  }
}

/// Lịch các khoản sắp tới: hôm nay, 7, 14 hoặc 30 ngày.
class PlanUpcomingPage extends StatelessWidget {
  const PlanUpcomingPage({super.key});

  @override
  Widget build(BuildContext context) => _PlanScaffold(
    title: 'Khoản sắp tới',
    builder: (context, p, hide) {
      final (:items, :missing, :waiting) = p.dueWithin();
      final late = items.where((i) => i.overdue).toList();
      final byDay = <DateTime, List<ForecastItem>>{};
      for (final i in items.where((i) => !i.overdue)) {
        (byDay[i.date] ??= []).add(i);
      }
      Widget group(List<ForecastItem> list) => AppCard(
        padding: const EdgeInsets.symmetric(vertical: 6),
        child: Column(
          children: [for (final i in list) PlanItemTile(plan: p, item: i, hide: hide, onTap: () => openPlanItem(context, i, p.perms))],
        ),
      );
      return [
        Wrap(
          spacing: 8,
          children: [
            for (final d in PlanConfig.upcomingChoices)
              ChoiceChip(
                label: Text(d == 1 ? 'Hôm nay' : '$d ngày'),
                selected: p.config.upcomingDays == d,
                onSelected: (_) => PlanConfig.of(p.f.store).copyWith(upcomingDays: d).save(p.f.store),
              ),
          ],
        ),
        if (items.isEmpty && (waiting.isEmpty || missing.isNotEmpty))
          missing.isEmpty
              ? const EmptyState(
                  icon: Icons.event_available_rounded,
                  title: 'Không có khoản nào',
                  subtitle: 'Khoản định kỳ, công nợ đến hạn và góp hũ sẽ hiện ở đây.',
                )
              : EmptyState(icon: Icons.currency_exchange_rounded, title: 'Chưa đủ dữ liệu', subtitle: _missingRate(missing, p.config.upcomingDays)),
        if (late.isNotEmpty || waiting.isNotEmpty) ...[
          const SectionTitle('Quá hạn'),
          group([...late, ...waiting]),
        ],
        for (final e in byDay.entries) ...[SectionTitle(e.key == p.today ? 'Hôm nay' : Fmt.dayHeader(e.key)), group(e.value)],
        const SizedBox(height: 12),
        Text(
          [
            'Chạm vào khoản để mở màn gốc và xác nhận thanh toán ở đó.',
            if (items.isNotEmpty && missing.isNotEmpty) _missingRate(missing, p.config.upcomingDays),
          ].join(' '),
          style: TextStyle(fontSize: 12.5, color: Theme.of(context).colorScheme.onSurfaceVariant),
        ),
      ];
    },
  );
}

// ───────────────────────── Tuỳ chỉnh giả định ─────────────────────────

Future<void> showPlanSettings(BuildContext context) => showModalBottomSheet<void>(
  context: context,
  isScrollControlled: true,
  useSafeArea: true,
  sheetAnimationStyle: kSheetAnim,
  builder: (_) => const _PlanSettings(),
);

class _PlanSettings extends ConsumerStatefulWidget {
  const _PlanSettings();

  @override
  ConsumerState<_PlanSettings> createState() => _PlanSettingsState();
}

class _PlanSettingsState extends ConsumerState<_PlanSettings> {
  late PlanConfig _c = PlanConfig.of(ref.read(storeProvider));
  late final int _epoch;
  late final _reserve = TextEditingController(text: _initialReserve());
  late final _day = TextEditingController(text: _c.salaryDay?.toString() ?? '');

  @override
  void initState() {
    super.initState();
    _epoch = ref.read(storeProvider).epoch;
  }

  /// Mức giữ lại đổi về tiền chính hiện tại; thiếu tỷ giá → để trống cho người dùng nhập lại.
  String _initialReserve() {
    final f = ref.read(financeProvider), r = _c.reserve;
    if (r == null) return '';
    return amountText(f.tryConvert(r, _c.reserveCurrency ?? f.baseCurrency, f.baseCurrency));
  }

  @override
  void dispose() {
    _reserve.dispose();
    _day.dispose();
    super.dispose();
  }

  PlanConfig _draft() {
    final text = _reserve.text.trim(), day = int.tryParse(_day.text.trim());
    return _c.copyWith(
      reserve: () => text.isEmpty ? null : parseAmount(text),
      reserveCurrency: ref.read(financeProvider).baseCurrency,
      salaryDay: () => _c.salaryRuleId != null || day == null ? null : day.clamp(1, 31),
    );
  }

  void _save() {
    final store = ref.read(storeProvider);
    if (store.epoch != _epoch) return Navigator.pop(context); // đã đổi tài khoản khi bảng còn mở
    final d = _draft();
    // Giữ lựa chọn thuộc màn khác (khoảng xem, ví trả) nếu vừa đổi
    final cur = PlanConfig.of(store);
    d.copyWith(upcomingDays: cur.upcomingDays, payFrom: cur.payFrom).save(store);
    Haptic.mediumImpact();
    Navigator.pop(context);
  }

  @override
  Widget build(BuildContext context) {
    final f = ref.watch(financeProvider);
    final today = ref.watch(todayProvider);
    final scheme = Theme.of(context).colorScheme;
    final accounts = f.accounts.where((a) => !a.isArchived).toList();
    final chosen =
        _c.accountIds ??
        {
          for (final a in accounts)
            if (a.includeInTotal) a.id,
        };
    final incomes = f.recurringRules.where((r) => r.isActive && r.type == TxType.income && r.rrule.isNotEmpty).toList();
    final options = _draft().options(f, today);
    final selected = _draft().selected(f, today);
    Widget head(String t) => Padding(
      padding: const EdgeInsets.only(top: 16, bottom: 6),
      child: Text(t, style: const TextStyle(fontWeight: FontWeight.w700)),
    );
    Widget hint(String t) => Text(t, style: TextStyle(fontSize: 12.5, color: scheme.onSurfaceVariant));
    return FormSheetBody(
      dirty: () => _draft().toJson().toString(),
      listen: [_reserve, _day],
      dirtyMessage: 'Tuỳ chỉnh dự báo chưa được lưu.',
      padding: const EdgeInsets.fromLTRB(20, 8, 20, 24),
      action: FormSaveButton(label: 'Lưu', onPressed: chosen.isEmpty && accounts.isNotEmpty ? null : _save),
      children: [
        Row(
          children: [
            const Expanded(
              child: Text('Dự báo và mức chi', style: TextStyle(fontSize: 20, fontWeight: FontWeight.w800)),
            ),
            IconButton(tooltip: 'Huỷ', onPressed: () => Navigator.maybePop(context), icon: const Icon(Icons.close_rounded)),
          ],
        ),
        head('Dự báo đến'),
        Wrap(
          spacing: 8,
          children: [
            for (final o in options)
              ChoiceChip(
                label: Text('${o.label} · ${Fmt.dateShort(o.until)}'),
                selected: o.until == selected.until,
                onSelected: (_) => setState(() => _c = _c.copyWith(horizon: o.kinds.first)),
              ),
          ],
        ),
        hint('Khi chọn 30 hoặc 90 ngày, mức chi hôm nay vẫn chia đến cuối kỳ.'),
        head('Ví dùng để chi'),
        Wrap(
          spacing: 8,
          children: [
            for (final a in accounts)
              FilterChip(
                label: Text(a.name),
                selected: chosen.contains(a.id),
                onSelected: (v) => setState(() => _c = _c.copyWith(accountIds: () => v ? {...chosen, a.id} : ({...chosen}..remove(a.id)))),
              ),
          ],
        ),
        if (_c.accountIds != null)
          Align(
            alignment: Alignment.centerLeft,
            child: TextButton(
              onPressed: () => setState(() => _c = _c.copyWith(accountIds: () => null)),
              child: const Text('Dùng mọi ví tính vào tổng số dư'),
            ),
          ),
        head('Mức muốn giữ lại'),
        TextField(
          key: const ValueKey('plan-reserve'),
          controller: _reserve,
          keyboardType: const TextInputType.numberWithOptions(decimal: true),
          inputFormatters: const [ThousandsInputFormatter()],
          decoration: InputDecoration(hintText: 'Để trống nếu chưa đặt', suffixText: f.currency(f.baseCurrency)?.symbol ?? f.baseCurrency),
        ),
        const SizedBox(height: 4),
        hint('Chỉ tính tiền nằm trong các ví trên. Tiền trong hũ hoặc ví khác đã tách sẵn, không cần cộng vào đây.'),
        head('Ngày lương'),
        if (incomes.isNotEmpty)
          Wrap(
            spacing: 8,
            children: [
              ChoiceChip(
                label: const Text('Tự nhập ngày'),
                selected: _c.salaryRuleId == null,
                onSelected: (_) => setState(() => _c = _c.copyWith(salaryRuleId: () => null)),
              ),
              for (final r in incomes)
                ChoiceChip(
                  label: Text(r.name.isEmpty ? (r.note ?? 'Khoản thu định kỳ') : r.name),
                  selected: _c.salaryRuleId == r.id,
                  onSelected: (_) => setState(() => _c = _c.copyWith(salaryRuleId: () => r.id)),
                ),
            ],
          ),
        if (_c.salaryRuleId == null)
          TextField(
            key: const ValueKey('plan-salary-day'),
            controller: _day,
            keyboardType: TextInputType.number,
            inputFormatters: [FilteringTextInputFormatter.digitsOnly],
            onChanged: (_) => setState(() {}),
            decoration: const InputDecoration(hintText: 'Ngày trong tháng, từ 1 đến 31'),
          ),
        const SizedBox(height: 4),
        hint('Chỉ dùng để đặt mốc "Trước lương", không tự thêm khoản thu.'),
        const SizedBox(height: 8),
        SwitchListTile(
          contentPadding: EdgeInsets.zero,
          title: const Text('Tính khoản cần xác nhận'),
          subtitle: const Text('Nợ chưa chọn ví trả và kế hoạch góp hũ'),
          value: _c.includeUnconfirmed,
          onChanged: (v) => setState(() => _c = _c.copyWith(includeUnconfirmed: v)),
        ),
        SwitchListTile(
          contentPadding: EdgeInsets.zero,
          title: const Text('Tính nợ phải thu đến hạn'),
          subtitle: const Text('Mặc định không giả định sẽ thu được'),
          value: _c.includeDebtCollect,
          onChanged: (v) => setState(() => _c = _c.copyWith(includeDebtCollect: v)),
        ),
      ],
    );
  }
}
