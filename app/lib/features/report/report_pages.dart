// Trang / bảng con của màn Báo cáo: Sức khỏe tài chính (FA02), Tổng kết kỳ (FA14), Mô phỏng kịch bản (FA15),
// Phân loại chi phí (FA08), Thiết lập quỹ dự phòng (FA09), Tuỳ chỉnh bố cục khối (FA07).
// Mô phỏng KHÔNG ghi sổ cái; cấu hình lưu trên máy theo chủ sở hữu.
import 'package:flutter/material.dart';

import '../../core/format.dart';
import '../../core/motion.dart';
import '../../core/theme.dart';
import '../../core/ui.dart';
import '../../data/home_plan.dart';
import '../../data/local_store.dart';
import '../../data/models.dart';
import '../../data/report/report_config.dart';
import '../../data/report/report_engine.dart';
import '../../data/report/report_planning.dart';
import 'report_blocks.dart';
import 'report_widgets.dart';

// ───────────────────────── Sức khỏe tài chính ─────────────────────────

class HealthPage extends StatelessWidget {
  const HealthPage({super.key, required this.c});
  final RCtx c;

  @override
  Widget build(BuildContext context) {
    final h = healthScore(c.e, c.cfg);
    final scheme = Theme.of(context).colorScheme;
    final t = h.total;
    return Scaffold(
      appBar: AppBar(title: const Text('Sức khỏe tài chính')),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(16, 8, 16, 32),
        children: [
          AppCard(
            child: Column(
              children: [
                Text(
                  t == null ? '—' : t.round().toString(),
                  style: TextStyle(fontSize: 48, fontWeight: FontWeight.w800, color: scheme.primary),
                ),
                Text(t == null ? 'Chưa đủ dữ liệu để chấm tổng điểm' : h.band!, style: const TextStyle(fontWeight: FontWeight.w700)),
                const SizedBox(height: 6),
                Text(
                  h.months.isEmpty
                      ? 'Cần 3 tháng tài chính hoàn chỉnh có dữ liệu.'
                      : 'Dựa trên ${h.months.length} tháng hoàn chỉnh gần nhất (${Fmt.month(h.months.last.$1)} – ${Fmt.month(h.months.first.$1)}) · ${(h.coverage * 100).round()}% tiêu chí có số liệu',
                  textAlign: TextAlign.center,
                  style: TextStyle(fontSize: 12, color: scheme.onSurfaceVariant),
                ),
              ],
            ),
          ),
          const SectionTitle('Từng tiêu chí'),
          for (final (i, cr) in h.criteria.indexed)
            Padding(
              padding: const EdgeInsets.only(bottom: 8),
              child: AppCard(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Row(
                      children: [
                        Expanded(
                          child: Text(cr.label, style: const TextStyle(fontWeight: FontWeight.w700)),
                        ),
                        Text('trọng số ${cr.weight.round()}%', style: TextStyle(fontSize: 11, color: scheme.onSurfaceVariant)),
                        const SizedBox(width: 10),
                        Text(
                          !cr.applicable ? 'Không áp dụng' : (cr.score == null ? 'Thiếu dữ liệu' : '${cr.score!.round()}'),
                          style: const TextStyle(fontWeight: FontWeight.w800),
                        ),
                      ],
                    ),
                    const SizedBox(height: 6),
                    if (cr.applicable && cr.score != null) ShareBar(value: cr.score! / 100, color: scheme.primary),
                    const SizedBox(height: 6),
                    Text(cr.explain, style: TextStyle(fontSize: 12, color: scheme.onSurfaceVariant)),
                  ],
                ),
              ).stagger(i),
            ),
          const SizedBox(height: 8),
          Text(
            'Điểm chỉ tóm tắt mức bạn đạt các tiêu chí ở trên (phiên bản ${HealthScore.version}); đây không phải đánh giá tín dụng hay lời khuyên tài chính.',
            style: TextStyle(fontSize: 11, color: scheme.onSurfaceVariant),
          ),
        ],
      ),
    );
  }
}

// ───────────────────────── Tổng kết kỳ ─────────────────────────

class WrappedPage extends StatelessWidget {
  const WrappedPage({super.key, required this.c});
  final RCtx c;

  @override
  Widget build(BuildContext context) {
    final w = wrapped(c.e, c.q);
    final scheme = Theme.of(context).colorScheme;
    final p = w.period;
    final cards = <(IconData, String, String)>[
      (
        Icons.calendar_month_rounded,
        'Kỳ',
        '${Fmt.dateShort(p.from)} – ${Fmt.dateShort(p.actualTo.subtract(const Duration(days: 1)))}${w.partialPeriod ? ' (tạm tính)' : ''}',
      ),
      (Icons.south_west_rounded, 'Tổng thu', c.m(w.totals.income)),
      (Icons.north_east_rounded, 'Tổng chi', c.m(w.totals.expense)),
      (Icons.savings_rounded, 'Chênh lệch thu − chi', c.m(w.totals.net)),
      (Icons.receipt_long_rounded, 'Số giao dịch', '${w.totals.count}'),
      if (w.topCategory != null) (Icons.local_fire_department_rounded, 'Chi nhiều nhất', '${w.topCategory!.label} · ${c.m(w.topCategory!.amount)}'),
      (Icons.spa_rounded, 'Ngày không chi', '${w.noSpendDays} ngày'),
      if (w.largestDay != null) (Icons.trending_up_rounded, 'Ngày chi nhiều nhất', Fmt.dateShort(w.largestDay!)),
      for (final j in w.goalsCompleted) (Icons.emoji_events_rounded, 'Hoàn thành mục tiêu', j.name),
      if (w.netWorth.available) (Icons.account_balance_rounded, 'Tài sản ròng', '${w.netWorth.delta! >= 0 ? '+' : '−'}${c.m(w.netWorth.delta!.abs())}'),
    ];
    return Scaffold(
      appBar: AppBar(title: const Text('Tổng kết kỳ')),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(16, 8, 16, 32),
        children: [
          for (final (i, x) in cards.indexed)
            Padding(
              padding: const EdgeInsets.only(bottom: 10),
              child: AppCard(
                child: Row(
                  children: [
                    Container(
                      width: 40,
                      height: 40,
                      decoration: BoxDecoration(color: scheme.primary.withValues(alpha: 0.15), borderRadius: BorderRadius.circular(14)),
                      child: Icon(x.$1, color: scheme.primary, size: 20),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Text(x.$2, style: TextStyle(color: scheme.onSurfaceVariant)),
                    ),
                    Flexible(
                      child: Text(
                        x.$3,
                        textAlign: TextAlign.end,
                        style: const TextStyle(fontWeight: FontWeight.w800),
                      ),
                    ),
                  ],
                ),
              ).stagger(i, slow: true),
            ),
          Text('Tổng kết chỉ hiển thị trên máy của bạn, không tự chia sẻ.', style: TextStyle(fontSize: 11, color: scheme.onSurfaceVariant)),
        ],
      ),
    );
  }
}

// ───────────────────────── Mô phỏng kịch bản ─────────────────────────

class ScenarioPage extends StatefulWidget {
  const ScenarioPage({super.key, required this.c, this.until, this.assume});
  final RCtx c;

  /// Mốc và giả định của màn vừa mở (Tổng quan → Mô phỏng). null = 30 ngày với giả định đã lưu.
  final DateTime? until;
  final ForecastAssumptions? assume;

  @override
  State<ScenarioPage> createState() => _ScenarioPageState();
}

class _ScenarioPageState extends State<ScenarioPage> {
  Scenario sc = const Scenario();
  late int days = widget.until == null ? 30 : 0; // 0 = tới hết ngày widget.until
  final once = TextEditingController(), monthly = TextEditingController(), goal = TextEditingController();
  double flex = 0;
  late final ForecastAssumptions assume = widget.assume ?? PlanConfig.of(widget.c.f.store).assumptions(widget.c.f);
  late bool collect = assume.includeDebtCollect;

  @override
  void dispose() {
    once.dispose();
    monthly.dispose();
    goal.dispose();
    super.dispose();
  }

  double _num(TextEditingController t) => double.tryParse(t.text.replaceAll('.', '').replaceAll(',', '').trim()) ?? 0;

  void _apply() => setState(() {
    final today = DateTime.now();
    final o = _num(once);
    sc = Scenario(
      extra: o == 0 ? const [] : [(date: DateTime(today.year, today.month, today.day + 1), amount: -o, label: 'Khoản chi một lần')],
      monthlyExtra: _num(monthly),
      flexiblePct: flex,
      goalMonthly: _num(goal),
      excluded: sc.excluded,
    );
  });

  @override
  Widget build(BuildContext context) {
    final c = widget.c;
    final fe = ForecastEngine(c.f, asOf: c.e.asOf);
    final a = ForecastAssumptions(
      accountIds: assume.accountIds,
      includeDebtCollect: collect,
      includeUnconfirmed: assume.includeUnconfirmed,
      payFrom: assume.payFrom,
    );
    final until = days == 0 ? widget.until : null;
    final base = fe.run(days: days, until: until, assume: a);
    final run = sc.isBaseline ? base : fe.run(days: days, until: until, scenario: sc, assume: a);
    final cmp = ScenarioComparison(base, run);
    final scheme = Theme.of(context).colorScheme;
    InputDecoration dec(String l, String h) => InputDecoration(labelText: l, helperText: h);
    return Scaffold(
      appBar: AppBar(
        title: const Text('Mô phỏng dòng tiền'),
        actions: [
          if (!sc.isBaseline)
            TextButton(
              onPressed: () => setState(() {
                sc = const Scenario();
                once.clear();
                monthly.clear();
                goal.clear();
                flex = 0;
              }),
              child: const Text('Đặt lại'),
            ),
        ],
      ),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(16, 8, 16, 32),
        children: [
          AppCard(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                const Text('Khoảng dự báo', style: TextStyle(fontWeight: FontWeight.w700)),
                const SizedBox(height: 8),
                SegmentedButton<int>(
                  segments: [
                    if (widget.until != null) ButtonSegment(value: 0, label: Text('Đến ${Fmt.dateShort(widget.until!)}')),
                    const ButtonSegment(value: 30, label: Text('30 ngày')),
                    const ButtonSegment(value: 90, label: Text('90 ngày')),
                  ],
                  selected: {days},
                  onSelectionChanged: (s) => setState(() => days = s.first),
                ),
                const SizedBox(height: 10),
                ForecastChart(fc: run, c: c, compare: sc.isBaseline ? null : base),
                if (!sc.isBaseline) ...[
                  const SizedBox(height: 8),
                  Text(
                    'So với cơ sở: cuối kỳ ${cmp.endDiff >= 0 ? 'cao hơn' : 'thấp hơn'} ${c.m(cmp.endDiff.abs())}',
                    style: TextStyle(fontWeight: FontWeight.w700, color: cmp.endDiff >= 0 ? AppColors.income : AppColors.expense),
                  ),
                ],
              ],
            ),
          ),
          const SectionTitle('Giả định'),
          AppCard(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                TextField(
                  controller: once,
                  keyboardType: TextInputType.number,
                  decoration: dec('Khoản chi một lần (ngày mai)', 'vd 2000000'),
                  onChanged: (_) => _apply(),
                ),
                const SizedBox(height: FormTokens.fieldGap),
                TextField(
                  controller: monthly,
                  keyboardType: const TextInputType.numberWithOptions(signed: true),
                  decoration: dec('Thu (+) / chi (−) thêm mỗi tháng', 'vd -1500000 cho tiền thuê mới'),
                  onChanged: (_) => _apply(),
                ),
                const SizedBox(height: FormTokens.fieldGap),
                TextField(
                  controller: goal,
                  keyboardType: TextInputType.number,
                  decoration: dec('Góp thêm cho mục tiêu mỗi tháng', 'tiền rời tài khoản vào hũ'),
                  onChanged: (_) => _apply(),
                ),
                const SizedBox(height: 12),
                Text('Chi linh hoạt: ${flex >= 0 ? '+' : ''}${flex.round()}%', style: const TextStyle(fontWeight: FontWeight.w600)),
                Slider(
                  value: flex,
                  min: -50,
                  max: 50,
                  divisions: 20,
                  label: '${flex.round()}%',
                  onChanged: base.dailyFlexible == null
                      ? null
                      : (v) {
                          flex = v;
                          _apply();
                        },
                ),
                if (base.dailyFlexible == null) Text(fe.flexibleNote(base.history), style: TextStyle(fontSize: 11, color: scheme.onSurfaceVariant)),
                SwitchListTile(
                  contentPadding: EdgeInsets.zero,
                  title: const Text('Tính cả nợ phải thu đến hạn'),
                  subtitle: const Text('Mặc định không giả định sẽ thu được'),
                  value: collect,
                  onChanged: (v) => setState(() => collect = v),
                ),
              ],
            ),
          ),
          if (base.items.isNotEmpty) ...[
            const SectionTitle('Khoản đã có lịch'),
            AppCard(
              child: Column(
                children: [
                  for (final i in base.items.where((i) => i.kind != ForecastItemKind.scenario))
                    CheckboxListTile(
                      contentPadding: EdgeInsets.zero,
                      dense: true,
                      value: !sc.excluded.contains(i.id),
                      title: Text(i.label, maxLines: 1, overflow: TextOverflow.ellipsis),
                      subtitle: Text(
                        '${Fmt.dateShort(i.date)}${i.overdue ? ' · quá hạn từ ${Fmt.dateShort(i.dueDate!)}' : ''}${i.needsConfirm ? ' · cần xác nhận' : ''}',
                      ),
                      secondary: Text(
                        '${i.amount >= 0 ? '+' : '−'}${c.m(i.amount.abs())}',
                        style: TextStyle(fontWeight: FontWeight.w700, color: i.amount >= 0 ? AppColors.income : AppColors.expense),
                      ),
                      onChanged: (v) => setState(() => sc = sc.copyWith(excluded: v == true ? ({...sc.excluded}..remove(i.id)) : {...sc.excluded, i.id})),
                    ),
                ],
              ),
            ),
          ],
          const SectionTitle('Giả định đang dùng'),
          for (final a in run.assumptions)
            Padding(
              padding: const EdgeInsets.only(bottom: 4),
              child: Text('• $a', style: TextStyle(fontSize: 12, color: scheme.onSurfaceVariant)),
            ),
          const SizedBox(height: 8),
          Text('Mô phỏng không tạo hay sửa giao dịch nào.', style: TextStyle(fontSize: 11, color: scheme.onSurfaceVariant)),
        ],
      ),
    );
  }
}

// ───────────────────────── Phân loại chi phí ─────────────────────────

class CostClassPage extends StatefulWidget {
  const CostClassPage({super.key, required this.c});
  final RCtx c;

  @override
  State<CostClassPage> createState() => _CostClassPageState();
}

class _CostClassPageState extends State<CostClassPage> {
  late ReportConfig cfg = widget.c.cfg;

  void _set(String id, CostClass v) {
    setState(() => cfg = cfg.withCostClass(id, v));
    widget.c.saveCfg(cfg);
  }

  @override
  Widget build(BuildContext context) {
    final f = widget.c.f;
    final cats = f.categories.where((x) => x.type == TxType.expense && x.parentId == null).toList();
    final cls = cfg.costClasses;
    final scheme = Theme.of(context).colorScheme;
    Widget seg(bool? v, List<String> labels, ValueChanged<bool?> on) => SegmentedButton<int>(
      showSelectedIcon: false,
      style: const ButtonStyle(visualDensity: VisualDensity.compact),
      segments: [
        ButtonSegment(value: 1, label: Text(labels[0])),
        ButtonSegment(value: 0, label: Text(labels[1])),
        const ButtonSegment(value: -1, label: Text('?')),
      ],
      selected: {v == null ? -1 : (v ? 1 : 0)},
      onSelectionChanged: (s) => on(s.first == -1 ? null : s.first == 1),
    );
    return Scaffold(
      appBar: AppBar(title: const Text('Phân loại chi phí')),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(16, 8, 16, 32),
        children: [
          Text(
            'Bạn tự xác nhận: danh mục nào là chi cố định / linh hoạt, thiết yếu / không thiết yếu. Ứng dụng không tự đoán theo tên.',
            style: TextStyle(fontSize: 12, color: scheme.onSurfaceVariant),
          ),
          const SizedBox(height: 10),
          if (cats.isEmpty) const EmptyBlock('Chưa có danh mục chi'),
          for (final (i, cat) in cats.indexed)
            Padding(
              padding: const EdgeInsets.only(bottom: 8),
              child: AppCard(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Row(
                      children: [
                        CircleIcon(icon: cat.icon, color: hexColor(cat.color), size: 32),
                        const SizedBox(width: 10),
                        Expanded(
                          child: Text(cat.name, style: const TextStyle(fontWeight: FontWeight.w700)),
                        ),
                      ],
                    ),
                    const SizedBox(height: 8),
                    FittedBox(
                      fit: BoxFit.scaleDown,
                      alignment: Alignment.centerLeft,
                      child: Row(
                        children: [
                          seg(cls[cat.id]?.fixed, const ['Cố định', 'Linh hoạt'], (v) => _set(cat.id, CostClass(fixed: v, essential: cls[cat.id]?.essential))),
                          const SizedBox(width: 8),
                          seg(cls[cat.id]?.essential, const ['Thiết yếu', 'Không'], (v) => _set(cat.id, CostClass(fixed: cls[cat.id]?.fixed, essential: v))),
                        ],
                      ),
                    ),
                  ],
                ),
              ).stagger(i),
            ),
        ],
      ),
    );
  }
}

// ───────────────────────── Thiết lập quỹ dự phòng ─────────────────────────

void showEmergencySetup(BuildContext context, RCtx c) {
  var cfg = c.cfg;
  final f = c.f;
  final jars = f.store.all(E.savingsJars).map(Jar.new).where((j) => !j.isClosed).toList();
  showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    showDragHandle: true,
    sheetAnimationStyle: kSheetAnim,
    builder: (ctx) => StatefulBuilder(
      builder: (ctx, setSheet) {
        void save(ReportConfig n) {
          setSheet(() => cfg = n);
          c.saveCfg(n);
        }

        return DraggableScrollableSheet(
          expand: false,
          initialChildSize: 0.7,
          maxChildSize: 0.92,
          builder: (ctx, s) => ListView(
            controller: s,
            padding: const EdgeInsets.fromLTRB(16, 0, 16, 24),
            children: [
              const Text('Quỹ dự phòng', style: TextStyle(fontSize: 18, fontWeight: FontWeight.w800)),
              const SizedBox(height: 4),
              Text(
                'Chọn tài khoản / hũ dành riêng cho dự phòng. Chi thiết yếu lấy theo phân loại danh mục của bạn.',
                style: TextStyle(fontSize: 12, color: Theme.of(ctx).colorScheme.onSurfaceVariant),
              ),
              const SizedBox(height: 10),
              Row(
                children: [
                  const Expanded(
                    child: Text('Mục tiêu (tháng)', style: TextStyle(fontWeight: FontWeight.w600)),
                  ),
                  IconButton(
                    onPressed: cfg.emergencyTargetMonths <= 1 ? null : () => save(cfg.withEmergency(targetMonths: cfg.emergencyTargetMonths - 1)),
                    icon: const Icon(Icons.remove_rounded),
                  ),
                  Text('${cfg.emergencyTargetMonths}', style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 16)),
                  IconButton(
                    onPressed: cfg.emergencyTargetMonths >= 36 ? null : () => save(cfg.withEmergency(targetMonths: cfg.emergencyTargetMonths + 1)),
                    icon: const Icon(Icons.add_rounded),
                  ),
                ],
              ),
              const Divider(),
              const Text('Tài khoản', style: TextStyle(fontWeight: FontWeight.w700)),
              for (final a in f.accounts.where((a) => !a.isArchived))
                CheckboxListTile(
                  contentPadding: EdgeInsets.zero,
                  value: cfg.emergencyAccounts.contains(a.id),
                  title: Text(a.name),
                  onChanged: (v) =>
                      save(cfg.withEmergency(accountIds: v == true ? {...cfg.emergencyAccounts, a.id} : ({...cfg.emergencyAccounts}..remove(a.id)))),
                ),
              if (jars.isNotEmpty) ...[
                const Divider(),
                const Text('Hũ tiết kiệm', style: TextStyle(fontWeight: FontWeight.w700)),
                for (final j in jars)
                  CheckboxListTile(
                    contentPadding: EdgeInsets.zero,
                    value: cfg.emergencyJars.contains(j.id),
                    title: Text(j.name),
                    onChanged: (v) => save(cfg.withEmergency(jarIds: v == true ? {...cfg.emergencyJars, j.id} : ({...cfg.emergencyJars}..remove(j.id)))),
                  ),
              ],
              const SizedBox(height: 8),
              OutlinedButton.icon(
                onPressed: () {
                  Navigator.pop(ctx);
                  Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => CostClassPage(c: c)));
                },
                icon: const Icon(Icons.category_rounded),
                label: const Text('Phân loại chi thiết yếu'),
              ),
            ],
          ),
        );
      },
    ),
  );
}

// ───────────────────────── Tuỳ chỉnh bố cục ─────────────────────────

const reportTabs = ['Tổng quan', 'Danh mục', 'Dòng tiền', 'Tài khoản'];

/// Ẩn / hiện / sắp xếp khối theo từng tab, chọn mẫu bố cục, đặt lại (không đụng dữ liệu / phân loại).
void showLayoutSheet(BuildContext context, ReportConfig initial, void Function(ReportConfig) onSave) {
  var cfg = initial;
  Haptic.selectionClick();
  showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    showDragHandle: true,
    sheetAnimationStyle: kSheetAnim,
    builder: (ctx) => StatefulBuilder(
      builder: (ctx, setSheet) {
        void save(ReportConfig n) {
          setSheet(() => cfg = n);
          onSave(n);
        }

        final scheme = Theme.of(ctx).colorScheme;
        return DraggableScrollableSheet(
          expand: false,
          initialChildSize: 0.8,
          maxChildSize: 0.95,
          builder: (ctx, s) => ListView(
            controller: s,
            padding: const EdgeInsets.fromLTRB(16, 0, 16, 24),
            children: [
              Row(
                children: [
                  const Expanded(
                    child: Text('Tuỳ chỉnh báo cáo', style: TextStyle(fontSize: 18, fontWeight: FontWeight.w800)),
                  ),
                  TextButton(onPressed: () => save(cfg.resetLayout()), child: const Text('Mặc định')),
                ],
              ),
              Wrap(
                spacing: 8,
                children: [for (final e in ReportBlocks.presets.entries) ActionChip(label: Text(e.key), onPressed: () => save(cfg.withPreset(e.value)))],
              ),
              for (var tab = 0; tab < reportTabs.length; tab++) ...[
                Padding(
                  padding: const EdgeInsets.fromLTRB(0, 14, 0, 4),
                  child: Text(
                    reportTabs[tab],
                    style: TextStyle(fontWeight: FontWeight.w700, color: scheme.primary),
                  ),
                ),
                Builder(
                  builder: (_) {
                    final ids = [
                      for (final id in cfg.order)
                        if (ReportBlocks.byId(id)?.tab == tab) id,
                    ];
                    return ReorderableListView(
                      shrinkWrap: true,
                      buildDefaultDragHandles: false,
                      physics: const NeverScrollableScrollPhysics(),
                      onReorder: (a, b) {
                        if (b > a) b--;
                        final moved = [...ids]..insert(b, ids[a]);
                        moved.removeAt(a < b ? a : a + 1);
                        final rest = cfg.order.where((id) => !ids.contains(id));
                        save(cfg.withLayout(order: [...rest, ...moved]));
                      },
                      children: [
                        for (final (i, id) in ids.indexed)
                          ListTile(
                            key: ValueKey(id),
                            contentPadding: EdgeInsets.zero,
                            dense: true,
                            leading: Checkbox(value: cfg.visible(id), onChanged: (v) => save(cfg.withVisible(id, v == true))),
                            title: Text(ReportBlocks.byId(id)!.title),
                            trailing: ReorderableDragStartListener(index: i, child: const Icon(Icons.drag_handle_rounded)),
                          ),
                      ],
                    );
                  },
                ),
              ],
            ],
          ),
        );
      },
    ),
  );
}

/// Danh sách đã lưu: chọn để áp dụng, giữ lâu để xoá.
void showSavedFilters(BuildContext context, ReportConfig cfg, ReportFilter current, void Function(ReportConfig) onSave, void Function(Map json) onApply) {
  final name = TextEditingController();
  showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    showDragHandle: true,
    sheetAnimationStyle: kSheetAnim,
    builder: (ctx) => StatefulBuilder(
      builder: (ctx, setSheet) => Padding(
        padding: EdgeInsets.fromLTRB(16, 0, 16, 16 + MediaQuery.viewInsetsOf(ctx).bottom),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            const Text('Bộ lọc đã lưu', style: TextStyle(fontSize: 18, fontWeight: FontWeight.w800)),
            for (final s in cfg.savedFilters)
              ListTile(
                contentPadding: EdgeInsets.zero,
                leading: const Icon(Icons.bookmark_rounded),
                title: Text(s.name),
                trailing: IconButton(
                  tooltip: 'Xoá',
                  icon: const Icon(Icons.delete_outline_rounded),
                  onPressed: () => setSheet(() {
                    cfg = cfg.removeSavedFilter(s.name);
                    onSave(cfg);
                  }),
                ),
                onTap: () {
                  Navigator.pop(ctx);
                  onApply(s.json);
                },
              ),
            if (cfg.savedFilters.isEmpty) const EmptyBlock('Chưa lưu bộ lọc nào'),
            const Divider(),
            Row(
              children: [
                Expanded(
                  child: TextField(
                    controller: name,
                    decoration: const InputDecoration(labelText: 'Lưu bộ lọc hiện tại với tên', isDense: true),
                  ),
                ),
                const SizedBox(width: 8),
                FilledButton(
                  onPressed: () {
                    final n = name.text.trim();
                    if (n.isEmpty) return;
                    setSheet(() {
                      cfg = cfg.withSavedFilter(n, current);
                      onSave(cfg);
                      name.clear();
                    });
                  },
                  child: const Text('Lưu'),
                ),
              ],
            ),
          ],
        ),
      ),
    ),
  );
}
