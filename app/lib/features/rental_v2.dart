// UX V2 của Nhà cho thuê: Tổng quan · Quản lý · Báo cáo · trang công tơ · người thuê nhiều tầng.
// Dùng chung phần riêng (private) với rental.dart.
part of 'rental.dart';

// ═══════════════════════════════ Tổng quan ═══════════════════════════════

const _stepLabels = ['Chốt chỉ số điện', 'Phát hành & gửi phiếu', 'Thu tiền người thuê', 'Nhập & trả hoá đơn', 'Quyết toán kỳ'];
const _stepSections = ['readings', 'statements', 'statements', 'bills', 'settle'];
const _stepIcons = [Icons.bolt_rounded, Icons.receipt_long_rounded, Icons.payments_rounded, Icons.description_rounded, Icons.verified_rounded];

String _signed(int v) => '${v > 0 ? '+' : (v < 0 ? '−' : '')}${_vnd(v.abs())}';

/// Giá điện chung đang áp dụng (mẫu phí "theo công tơ điện" đầu tiên còn hiệu lực).
RFee? _electricFee(RentalData d) =>
    d.fees.where((f) => !f.archived && f.method == RFee.meter && (f.meterType ?? RMeter.electric) == RMeter.electric).firstOrNull;

void _openSection(BuildContext context, WidgetRef ref, RentalData d, DateTime month, String section) {
  final p = RentalActions(ref.read(storeProvider)).ensurePeriod(d.property, month);
  _openPeriod(context, d.property.id, p.id, section: section);
}

class _OverviewTab extends ConsumerWidget {
  const _OverviewTab({required this.d, required this.month});
  final RentalData d;
  final DateTime month;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final p = d.periodOf(month);
    final s = p == null || p.isCancelled ? null : summarizePeriod(d, p);
    final next = s == null ? 0 : s.steps.indexWhere((x) => x != RentalStep.done);
    final setup = _setupGaps(d);
    var i = 0;
    return ListView(
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 100),
      children: [
        _OverviewBanner(d: d, month: month, s: s).stagger(i++),
        if (setup.isNotEmpty) _SetupCard(d: d, gaps: setup),
        const SizedBox(height: 10),
        if (next >= 0)
          FilledButton.icon(
            onPressed: () => _openSection(context, ref, d, month, _stepSections[next]),
            icon: Icon(_stepIcons[next]),
            label: Text(s == null ? 'Mở kỳ & chốt chỉ số' : 'Bước tiếp: ${_stepLabels[next]}'),
          ).stagger(i++)
        else
          const _Note('Kỳ này đã hoàn tất và khoá số liệu.').stagger(i++),
        // Cảnh báo có hành động của kỳ tháng này (hoặc trùng phạm vi thuê khi chưa mở kỳ)
        if (p != null)
          _OverviewIssues(d: d, month: month)
        else
          for (final c in occupancyConflictIssues(d)) _IssueCard(c, onAction: (x) => _resolveIssue(context, ref, x)),
        const SizedBox(height: 12),
        Row(
          children: [
            for (final (k, (icon, label, sec)) in const [
              (Icons.bolt_rounded, 'Chốt điện', 'readings'),
              (Icons.payments_rounded, 'Thu tiền', 'statements'),
              (Icons.description_rounded, 'Hóa đơn', 'bills'),
            ].indexed) ...[
              if (k > 0) const SizedBox(width: 10),
              Expanded(
                child: _QuickTile(icon: icon, label: label, onTap: () => _openSection(context, ref, d, month, sec)),
              ),
            ],
          ],
        ).stagger(i++),
        SectionTitle('Tiến độ tháng này', trailing: s == null ? null : Text('${s.doneSteps}/5 hoàn tất')),
        _ProgressCard(d: d, month: month, s: s).stagger(i++),
        const SectionTitle('Thông tin nhà'),
        _HouseInfo(d: d, month: month).stagger(i++),
      ],
    );
  }
}

/// Phần cấu hình nhà còn thiếu (nhà chưa thiết lập xong) → hiện lối vào "Cấu hình nhà" ngay ở Tổng quan.
List<String> _setupGaps(RentalData d) => [
  if (!d.floors.any((f) => !f.archived)) 'tầng',
  if (!d.meters.any((m) => !m.archived && m.billing)) 'công tơ',
  if (d.meters.any((m) => !m.archived && m.billing && m.type == RMeter.electric) && _electricFee(d) == null) 'giá điện',
  if (!d.fees.any((f) => !f.archived)) 'khoản phí',
];

void _openConfig(BuildContext context, String propertyId) => Navigator.of(context).push(
  MaterialPageRoute<void>(
    builder: (_) => _ManagePage(
      propertyId: propertyId,
      title: 'Cấu hình nhà',
      body: (d) => _ManageTab(d: d),
    ),
  ),
);

class _SetupCard extends StatelessWidget {
  const _SetupCard({required this.d, required this.gaps});
  final RentalData d;
  final List<String> gaps;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(top: 10),
    child: AppCard(
      color: AppColors.warning.withValues(alpha: 0.10),
      child: Row(
        children: [
          const Icon(Icons.construction_rounded, color: AppColors.warning),
          const SizedBox(width: 10),
          Expanded(
            child: Text('Nhà chưa thiết lập xong: thiếu ${gaps.join(', ')}', style: const TextStyle(fontWeight: FontWeight.w600)),
          ),
          FilledButton.tonal(onPressed: () => _openConfig(context, d.property.id), child: const Text('Cấu hình nhà')),
        ],
      ),
    ),
  );
}

class _OverviewBanner extends ConsumerWidget {
  const _OverviewBanner({required this.d, required this.month, required this.s});
  final RentalData d;
  final DateTime month;
  final RentalPeriodSummary? s;

  @override
  Widget build(BuildContext context, WidgetRef ref) => BannerBuilder(
    builder: (context, t) {
      final s = this.s;
      Widget cell(String label, String value) => Expanded(
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
          decoration: BoxDecoration(color: t.insetSurface, borderRadius: BorderRadius.circular(12)),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                label,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(color: t.mutedForeground, fontSize: 12),
              ),
              const SizedBox(height: 2),
              FittedBox(
                fit: BoxFit.scaleDown,
                alignment: Alignment.centerLeft,
                child: Text(
                  value,
                  style: TextStyle(color: t.foreground, fontWeight: FontWeight.w800, fontSize: 15),
                ),
              ),
            ],
          ),
        ),
      );
      final diff = s == null ? null : (s.settledDiff ?? s.projectedDiff);
      final tag = s == null
          ? null
          : s.settled
          ? 'Đã quyết toán'
          : (s.figures.billsComplete ? 'Dự kiến' : 'Dự kiến · thiếu hoá đơn');
      return AppCard(
        gradient: t.gradient,
        padding: const EdgeInsets.all(18),
        child: AnimatedSwitcher(
          duration: const Duration(milliseconds: 260),
          child: Column(
            key: ValueKey('${d.property.id}|${monthKey(month)}|${s == null}'),
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Wrap(
                spacing: 8,
                runSpacing: 4,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  Text(
                    'Chênh lệch quyết toán · ${_month(month).toLowerCase()}',
                    style: TextStyle(color: t.mutedForeground, fontWeight: FontWeight.w600),
                  ),
                  if (tag != null)
                    Container(
                      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                      decoration: BoxDecoration(color: t.insetSurface, borderRadius: BorderRadius.circular(999)),
                      child: Text(
                        tag,
                        style: TextStyle(color: t.foreground, fontSize: 11.5, fontWeight: FontWeight.w700),
                      ),
                    ),
                ],
              ),
              const SizedBox(height: 6),
              if (s == null) ...[
                Text(
                  'Chưa mở kỳ',
                  style: TextStyle(color: t.foreground, fontSize: 26, fontWeight: FontWeight.w800),
                ),
                const SizedBox(height: 4),
                Text('Mở kỳ để chốt chỉ số và lập phiếu thu.', style: TextStyle(color: t.mutedForeground, fontSize: 13)),
              ] else ...[
                FittedBox(
                  fit: BoxFit.scaleDown,
                  alignment: Alignment.centerLeft,
                  child: Text(
                    _signed(diff!),
                    style: TextStyle(color: t.foreground, fontSize: 30, fontWeight: FontWeight.w800),
                  ),
                ),
                Text(
                  diff > 0 ? 'Thu dịch vụ nhiều hơn hoá đơn' : (diff < 0 ? 'Thu dịch vụ ít hơn hoá đơn (bù thêm)' : 'Thu dịch vụ khớp hoá đơn'),
                  style: TextStyle(color: t.mutedForeground, fontSize: 12.5),
                ),
                const SizedBox(height: 12),
                Row(children: [cell('Thực thu', _vnd(s.receivedTotal)), const SizedBox(width: 8), cell('Thực chi', _vnd(s.paidOut))]),
                const SizedBox(height: 8),
                Row(children: [cell('Tiền đang giữ', _vnd(s.cashHeld)), const SizedBox(width: 8), cell('Còn phải thu', _vnd(s.outstanding))]),
              ],
            ],
          ),
        ),
      );
    },
  );
}

class _QuickTile extends StatelessWidget {
  const _QuickTile({required this.icon, required this.label, required this.onTap});
  final IconData icon;
  final String label;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return AppCard(
      onTap: onTap,
      padding: const EdgeInsets.symmetric(vertical: 14, horizontal: 6),
      child: Column(
        children: [
          Container(
            padding: const EdgeInsets.all(10),
            decoration: BoxDecoration(color: scheme.primary.withValues(alpha: 0.12), shape: BoxShape.circle),
            child: Icon(icon, color: scheme.primary),
          ),
          const SizedBox(height: 8),
          Text(
            label,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 13),
          ),
        ],
      ),
    );
  }
}

class _ProgressCard extends ConsumerWidget {
  const _ProgressCard({required this.d, required this.month, required this.s});
  final RentalData d;
  final DateTime month;
  final RentalPeriodSummary? s;

  String _detail(int i, RentalPeriodSummary s) {
    final f = s.figures;
    return switch (i) {
      0 =>
        s.metersTotal == 0
            ? 'Chưa có công tơ tính tiền'
            : '${s.metersRead}/${s.metersTotal} công tơ${s.readingErrors > 0 ? ' · ${s.readingErrors} lỗi chỉ số' : ''}',
      1 =>
        '${s.issuedCount}/${s.tenantCount} phiếu phát hành${s.sentCount > 0 ? ' · Phiếu đã gửi ${s.sentCount}' : ''}${s.draftCount > 0 ? ' · ${s.draftCount} nháp' : ''}',
      2 =>
        s.issuedCount == 0
            ? 'Chưa có phiếu để thu'
            : (s.outstanding == 0 ? 'Đã thu đủ ${_vnd(s.receivedTotal)}' : 'Đã thu ${_vnd(s.receivedTotal)} · Còn phải thu ${_vnd(s.outstanding)}'),
      3 =>
        'Hoá đơn ${_vnd(f.b)}${f.missingGroups.isEmpty ? '' : ' · thiếu ${f.missingGroups.map((g) => RFee.groups[g] ?? '?').join(', ')}'}${f.billUnpaid > 0 ? ' · chưa trả ${_vnd(f.billUnpaid)}' : ''}',
      _ => s.settled ? 'Đã khoá số liệu' : (f.canSettle ? 'Đủ điều kiện quyết toán' : 'Cần đủ hoá đơn và không còn phiếu nháp'),
    };
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final scheme = Theme.of(context).colorScheme;
    final s = this.s;
    return AppCard(
      padding: const EdgeInsets.symmetric(vertical: 6),
      child: Column(
        children: [
          for (var i = 0; i < 5; i++)
            ListTile(
              dense: true,
              onTap: () => _openSection(context, ref, d, month, _stepSections[i]),
              leading: AnimatedSwitcher(
                duration: const Duration(milliseconds: 240),
                child: switch (s?.steps[i] ?? RentalStep.todo) {
                  RentalStep.done => const Icon(Icons.check_circle_rounded, key: ValueKey('d'), color: AppColors.income),
                  RentalStep.partial => const Icon(Icons.timelapse_rounded, key: ValueKey('p'), color: AppColors.warning),
                  RentalStep.todo => Icon(Icons.radio_button_unchecked_rounded, key: const ValueKey('t'), color: scheme.outline),
                },
              ),
              title: Text(_stepLabels[i], style: const TextStyle(fontWeight: FontWeight.w600, fontSize: 14)),
              subtitle: Text(s == null ? 'Chưa mở kỳ' : _detail(i, s)),
              trailing: const Icon(Icons.chevron_right_rounded),
            ),
        ],
      ),
    );
  }
}

class _HouseInfo extends StatelessWidget {
  const _HouseInfo({required this.d, required this.month});
  final RentalData d;
  final DateTime month;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final start = monthStart(month), end = monthEnd(month);
    final floors = d.floors.where((f) => !f.archived).toList();
    final rented = {for (final o in d.occupancies.where((o) => o.overlaps(start, end))) o.floorId};
    final meters = d.meters.where((m) => !m.archived && m.billing).toList();
    final fee = _electricFee(d);
    final overrides = fee?.meterPricesFor(month).length ?? 0;
    Widget cell(IconData icon, String label, String value, {String? hint}) => Expanded(
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(icon, size: 20, color: scheme.primary),
          const SizedBox(width: 8),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(fontSize: 12, color: scheme.onSurfaceVariant),
                ),
                Text(
                  value,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 14.5),
                ),
                if (hint != null)
                  Text(
                    hint,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(fontSize: 11, color: scheme.onSurfaceVariant),
                  ),
              ],
            ),
          ),
        ],
      ),
    );
    return AppCard(
      child: Column(
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              cell(Icons.layers_rounded, 'Tầng đang thuê', '${rented.where((id) => floors.any((f) => f.id == id)).length}/${floors.length}'),
              const SizedBox(width: 10),
              cell(Icons.people_alt_rounded, 'Người thuê', '${d.tenantsIn(start, end).length}'),
            ],
          ),
          const SizedBox(height: 14),
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              cell(Icons.speed_rounded, 'Công tơ tính tiền', '${meters.length}'),
              const SizedBox(width: 10),
              cell(
                Icons.price_change_rounded,
                'Giá điện chung',
                fee == null ? 'Chưa đặt' : '${fmtMilli(fee.amountMilliFor(month), group: true)} đ',
                hint: overrides > 0 ? '$overrides tầng giá riêng' : (fee == null ? null : 'đ/kWh'),
              ),
            ],
          ),
          if (fee == null) ...[const SizedBox(height: 8), _ConfigCta(d: d)],
        ],
      ),
    );
  }
}

// ═══════════════════════════════ Quản lý ═══════════════════════════════

/// Giá điện chung: "4.000 đ/kWh · từ 12/2026" (kỳ hiệu lực của mốc giá đang áp dụng).
String _electricPriceLabel(RFee fee, DateTime month) {
  final key = monthKey(month);
  final from = fee.rateHistoryRaw.where((h) => '${h['from']}'.compareTo(key) <= 0).lastOrNull?['from'] as String? ?? monthKey(fee.start);
  final parts = from.split('-');
  return '${fmtMilli(fee.amountMilliFor(month), group: true)} đ/kWh · từ ${parts.length == 2 ? '${int.parse(parts[1])}/${parts[0]}' : from}';
}

class _ManageTab extends ConsumerWidget {
  const _ManageTab({required this.d});
  final RentalData d;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final now = DateTime.now();
    final fee = _electricFee(d);
    final floors = d.floors.where((f) => !f.archived).length;
    final meters = d.meters.where((m) => !m.archived).toList();
    final tenants = d.tenantsIn(monthStart(now), monthEnd(now)).length;
    final conflicts = occupancyConflictIssues(d).length;
    final overrides = fee?.meterPricesFor(now).length ?? 0;
    final needsPrice = fee == null && meters.any((m) => m.billing && m.type == RMeter.electric);
    final items = <(IconData, String, String, bool, String, String?, VoidCallback?)>[
      (
        Icons.home_work_rounded,
        'Nhà & tầng',
        '$floors tầng · ${d.property.address ?? 'chưa có địa chỉ'}',
        floors == 0,
        'house',
        floors == 0 ? 'Thêm tầng' : null,
        null,
      ),
      (
        Icons.people_alt_rounded,
        'Người thuê',
        conflicts > 0 ? '$tenants người đang thuê · $conflicts phạm vi trùng' : '$tenants người đang thuê',
        conflicts > 0 || (tenants == 0 && floors > 0),
        'tenants',
        tenants == 0 && floors > 0 ? 'Thêm người thuê' : null,
        tenants == 0 && floors > 0 ? () => _sheet<void>(context, _TenantSheet(d: d)) : null,
      ),
      (Icons.speed_rounded, 'Công tơ', '${meters.length} công tơ · ${meters.where((m) => m.billing).length} tính tiền', meters.isEmpty, 'meters', null, null),
      (
        Icons.price_change_rounded,
        'Đơn giá & khoản phí',
        'Điện: ${fee == null ? 'chưa đặt giá' : _electricPriceLabel(fee, now)}${overrides > 0 ? ' · $overrides công tơ giá riêng' : ''}\n${d.fees.where((f) => !f.archived).length} khoản phí đang áp dụng',
        needsPrice,
        'fees',
        needsPrice ? 'Đặt giá điện' : null,
        needsPrice ? () => _sheet<void>(context, _FeeSheet(d: d, presetElectric: true)) : null,
      ),
      (
        Icons.notifications_active_rounded,
        'Nhắc nhở',
        'Chốt số ${d.property.readingDay == null ? 'cuối tháng' : 'ngày ${d.property.readingDay}'} · hạn thu ${d.property.dueDay == null ? 'chưa đặt' : 'ngày ${d.property.dueDay} tháng sau'}',
        false,
        'reminders',
        null,
        null,
      ),
    ];
    final scheme = Theme.of(context).colorScheme;
    return ListView(
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 100),
      children: [
        for (final (i, (icon, title, sub, warn, key, cta, onCta)) in items.indexed)
          Padding(
            padding: const EdgeInsets.only(bottom: 10),
            child: AppCard(
              onTap: () => _openManage(context, d.property.id, key),
              child: Row(
                children: [
                  Icon(icon, color: warn ? AppColors.warning : scheme.primary),
                  const SizedBox(width: 14),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(title, style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 15)),
                        Text(sub, style: TextStyle(fontSize: 12.5, color: warn ? AppColors.warning : scheme.onSurfaceVariant)),
                        if (cta != null)
                          Padding(
                            padding: const EdgeInsets.only(top: 6),
                            child: FilledButton.tonal(
                              style: FilledButton.styleFrom(visualDensity: VisualDensity.compact),
                              onPressed: onCta ?? () => _openManage(context, d.property.id, key),
                              child: Text(cta),
                            ),
                          ),
                      ],
                    ),
                  ),
                  const Icon(Icons.chevron_right_rounded),
                ],
              ),
            ),
          ).stagger(i),
        const SizedBox(height: 4),
        OutlinedButton.icon(
          onPressed: () => _quickSetup(context, ref),
          icon: const Icon(Icons.add_home_work_rounded),
          label: const Text('Thiết lập nhanh nhà mới'),
        ),
      ],
    );
  }
}

void _openManage(BuildContext context, String propertyId, String key) => Navigator.of(context).push(
  MaterialPageRoute<void>(
    builder: (_) => switch (key) {
      'tenants' => _ManagePage(
        propertyId: propertyId,
        title: 'Người thuê',
        body: (d) => _TenantsTab(d: d),
      ),
      'meters' => _ManagePage(
        propertyId: propertyId,
        title: 'Công tơ',
        body: (d) => _MetersTab(d: d),
      ),
      _ => RentalSettingsPage(propertyId: propertyId, section: key),
    },
  ),
);

class _ManagePage extends ConsumerWidget {
  const _ManagePage({required this.propertyId, required this.title, required this.body});
  final String propertyId;
  final String title;
  final Widget Function(RentalData d) body;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final store = ref.watchTables(rentalTables);
    return Scaffold(
      appBar: AppBar(title: Text(title)),
      body: body(RentalData.of(store, propertyId)),
    );
  }
}

// ═══════════════════════════════ Báo cáo ═══════════════════════════════

class _ReportTab extends ConsumerStatefulWidget {
  const _ReportTab({required this.d, required this.month});
  final RentalData d;
  final DateTime month;

  @override
  ConsumerState<_ReportTab> createState() => _ReportTabState();
}

class _ReportTabState extends ConsumerState<_ReportTab> {
  bool all = false;
  int range = 12;

  @override
  Widget build(BuildContext context) {
    final store = ref.read(storeProvider);
    final d = widget.d;
    final scheme = Theme.of(context).colorScheme;
    final houses = all
        ? [
            for (final p in store.all(E.rentalProperties).map(RProperty.new).where((p) => !p.archived && p.currency == d.property.currency))
              p.id == d.property.id ? d : RentalData.of(store, p.id),
          ]
        : [d];
    final otherCurrency = all ? store.all(E.rentalProperties).map(RProperty.new).where((p) => !p.archived && p.currency != d.property.currency).length : 0;
    final rows = rentalReport(houses, widget.month, months: range)[d.property.currency] ?? const <RentalMonthRow>[];
    final filled = rows.where((r) => !r.empty).toList();
    final received = filled.fold(0, (a, r) => a + r.received);
    final paid = filled.fold(0, (a, r) => a + r.paidOut);
    final outstanding = filled.fold(0, (a, r) => a + r.outstanding);
    final settled = filled.where((r) => r.settledDiff != null).toList();
    final settledSum = settled.fold(0, (a, r) => a + r.settledDiff!);
    var i = 0;
    return ListView(
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 100),
      children: [
        Wrap(
          spacing: 8,
          runSpacing: 8,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            SegmentedButton<bool>(
              showSelectedIcon: false,
              segments: const [
                ButtonSegment(value: false, label: Text('Nhà này')),
                ButtonSegment(value: true, label: Text('Tất cả nhà')),
              ],
              selected: {all},
              onSelectionChanged: (s) => setState(() => all = s.first),
            ),
            SegmentedButton<int>(
              showSelectedIcon: false,
              segments: const [
                ButtonSegment(value: 6, label: Text('6T')),
                ButtonSegment(value: 12, label: Text('12T')),
                ButtonSegment(value: 24, label: Text('24T')),
              ],
              selected: {range},
              onSelectionChanged: (s) => setState(() => range = s.first),
            ),
          ],
        ),
        if (otherCurrency > 0) _Note('$otherCurrency nhà dùng tiền tệ khác — không cộng vào báo cáo này.'),
        const SizedBox(height: 10),
        if (filled.isEmpty)
          const EmptyState(icon: Icons.insights_rounded, title: 'Chưa có kỳ nào trong khoảng này')
        else ...[
          _KpiGrid(
            items: [
              ('Thực thu', _vnd(received), null),
              ('Thực chi', _vnd(paid), null),
              ('Tiền đang giữ', _vnd(received - paid), 'dòng tiền, không phải lãi'),
              ('Còn phải thu', _vnd(outstanding), outstanding > 0 ? 'cần đòi' : null),
              ('Chênh lệch đã quyết toán', settled.isEmpty ? '—' : _signed(settledSum), '${settled.length}/${filled.length} tháng đã quyết toán'),
              ('Kỳ có dữ liệu', '${filled.length}/$range tháng', null),
            ],
          ).stagger(i++),
          const SizedBox(height: 10),
          _CashChart(rows: rows).stagger(i++),
          const SizedBox(height: 10),
          _DiffChart(rows: rows).stagger(i++),
          const SectionTitle('Theo tháng'),
          AppCard(
            padding: const EdgeInsets.symmetric(vertical: 4),
            child: Column(
              children: [
                for (final r in filled.reversed)
                  ListTile(
                    dense: true,
                    onTap: () => _openRow(context, r),
                    title: Text(_month(r.month), style: const TextStyle(fontWeight: FontWeight.w600)),
                    subtitle: Text('Thu ${_vnd(r.received)} · chi ${_vnd(r.paidOut)}${r.outstanding > 0 ? ' · còn ${_vnd(r.outstanding)}' : ''}'),
                    trailing: Column(
                      mainAxisAlignment: MainAxisAlignment.center,
                      crossAxisAlignment: CrossAxisAlignment.end,
                      children: [
                        Text(
                          _signed(r.settledDiff ?? r.projectedDiff),
                          style: TextStyle(
                            fontWeight: FontWeight.w800,
                            color: r.settledDiff == null ? scheme.onSurfaceVariant : (r.settledDiff! < 0 ? AppColors.expense : AppColors.income),
                          ),
                        ),
                        Text(r.settledDiff != null ? 'đã quyết toán' : 'dự kiến', style: TextStyle(fontSize: 11, color: scheme.onSurfaceVariant)),
                      ],
                    ),
                  ),
              ],
            ),
          ),
        ],
        if (!all) ..._houseDetails(context, d, scheme),
      ],
    );
  }

  void _openRow(BuildContext context, RentalMonthRow r) async {
    if (r.items.length == 1) return _openPeriod(context, r.items.first.property.id, r.items.first.period.id);
    final id = await pickFromList<String>(
      context,
      title: _month(r.month),
      items: [for (final s in r.items) (s.period.id, s.property.name, Icons.home_work_rounded)],
    );
    if (id == null || !context.mounted) return;
    final s = r.items.firstWhere((x) => x.period.id == id);
    _openPeriod(context, s.property.id, s.period.id);
  }

  List<Widget> _houseDetails(BuildContext context, RentalData d, ColorScheme scheme) {
    final p = d.periodOf(widget.month) ?? d.periods.lastOrNull;
    final out = <Widget>[];
    if (p != null) {
      final pv = previewPeriod(d, p.period);
      final prev = d.periodOf(DateTime(p.period.year, p.period.month - 1));
      final prevPv = prev == null ? null : previewPeriod(d, prev.period);
      final maxC = pv.usages.fold(1, (a, u) => u.error == null && u.consumptionMilli > a ? u.consumptionMilli : a);
      out
        ..add(SectionTitle('Tiêu thụ ${_month(p.period).toLowerCase()}'))
        ..add(
          AppCard(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                if (pv.usages.isEmpty) Text('Chưa có công tơ', style: TextStyle(color: scheme.onSurfaceVariant)),
                for (final u in pv.usages)
                  Padding(
                    padding: const EdgeInsets.symmetric(vertical: 5),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        Row(
                          children: [
                            Expanded(
                              child: Text('${d.floor(u.meter.floorId)?.name ?? 'Chung'} · ${u.meter.name}', maxLines: 1, overflow: TextOverflow.ellipsis),
                            ),
                            Text(
                              u.error != null ? 'Thiếu số' : '${fmtMilli(u.consumptionMilli)} ${u.meter.unit}',
                              style: const TextStyle(fontWeight: FontWeight.w700),
                            ),
                          ],
                        ),
                        const SizedBox(height: 4),
                        ClipRRect(
                          borderRadius: BorderRadius.circular(4),
                          child: LinearProgressIndicator(
                            value: u.error != null ? 0 : u.consumptionMilli / maxC,
                            minHeight: 6,
                            backgroundColor: scheme.surfaceContainerHighest,
                          ),
                        ),
                        if (prevPv?.usages.where((x) => x.meter.id == u.meter.id && x.error == null).firstOrNull case final pu? when u.error == null)
                          Text('Kỳ trước ${fmtMilli(pu.consumptionMilli)} ${u.meter.unit}', style: TextStyle(fontSize: 11.5, color: scheme.onSurfaceVariant)),
                      ],
                    ),
                  ),
              ],
            ),
          ),
        );
      final rec = groupReconciliation(d, p);
      if (rec.isNotEmpty) {
        out
          ..add(const SectionTitle('Hiệu quả theo khoản (thu − hoá đơn)'))
          ..add(
            AppCard(
              child: Column(
                children: [
                  for (final (g, billed, bills, _, hasBill) in rec)
                    _Kv(
                      RFee.groups[g] ?? 'Khác',
                      hasBill ? _signed(billed - bills) : 'thiếu hoá đơn',
                      hint: 'Thu ${_vnd(billed)}${hasBill ? ' · hoá đơn ${_vnd(bills)}' : ''}',
                      color: !hasBill ? scheme.onSurfaceVariant : (billed - bills < 0 ? AppColors.expense : AppColors.income),
                    ),
                ],
              ),
            ),
          );
      }
    }
    final debts = tenantDebts(d, DateTime.now());
    out
      ..add(const SectionTitle('Công nợ người thuê'))
      ..add(
        AppCard(
          child: debts.isEmpty
              ? Text('Không có khoản còn phải thu', style: TextStyle(color: scheme.onSurfaceVariant))
              : Column(
                  children: [
                    for (final x in debts)
                      _Kv(
                        x.tenant.name,
                        _vnd(x.amount),
                        color: AppColors.expense,
                        hint: x.overdueDays == null ? 'chưa đặt hạn' : (x.overdueDays! > 0 ? 'quá hạn ${x.overdueDays} ngày' : 'chưa tới hạn'),
                      ),
                  ],
                ),
        ),
      );
    final fee = _electricFee(d);
    if (fee != null) {
      final hist = fee.rateHistoryRaw;
      out
        ..add(const SectionTitle('Lịch sử giá điện'))
        ..add(
          AppCard(
            child: Column(
              children: [
                _Kv('Từ ${_month(fee.start).toLowerCase()} (giá gốc)', '${fmtMilli(milliOf(fee.m['amount']), group: true)} đ/kWh'),
                for (final h in hist)
                  _Kv(
                    'Từ ${'${h['from']}'.split('-').reversed.join('/')}',
                    '${fmtMilli(milliOf(h['amount']), group: true)} đ/kWh',
                    hint: (h['meters'] is Map && (h['meters'] as Map).isNotEmpty) ? '${(h['meters'] as Map).length} tầng giá riêng' : null,
                  ),
              ],
            ),
          ),
        );
    }
    final groups = {for (final f in d.fees.where((f) => !f.isRent && !f.archived && f.method == RFee.fixed)) f.group: f};
    if (groups.isNotEmpty) {
      out
        ..add(const SectionTitle('Gợi ý mức thu'))
        ..add(
          AppCard(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                for (final e in groups.entries)
                  Builder(
                    builder: (_) {
                      final s = suggestRate(d, e.key);
                      final cur = mulDivRound(e.value.amountMilliFor(DateTime.now()), 1, 1000);
                      return ListTile(
                        contentPadding: EdgeInsets.zero,
                        title: Text(e.value.name),
                        subtitle: Text(
                          s == null ? 'Cần ít nhất 3 kỳ có hoá đơn để gợi ý' : 'Trung bình ${s.samples} kỳ: ${_vnd(s.amount)} · đang thu ${_vnd(cur)}',
                        ),
                        trailing: s == null
                            ? null
                            : TextButton(
                                onPressed: () async {
                                  final next = DateTime(DateTime.now().year, DateTime.now().month + 1);
                                  if (!await confirm(
                                    context,
                                    'Áp dụng ${_vnd(s.amount)} từ ${_month(next).toLowerCase()}?',
                                    message: 'Không sửa các kỳ trước.',
                                  )) {
                                    return;
                                  }
                                  RentalActions(ref.read(storeProvider)).changeRate(e.value, next, s.amount * 1000);
                                  if (context.mounted) showToast(context, 'Đã đổi mức thu từ ${_month(next).toLowerCase()}');
                                },
                                child: const Text('Áp dụng'),
                              ),
                      );
                    },
                  ),
                Text(
                  'Gợi ý = tổng hoá đơn trung bình; với phí "mỗi người thuê" hãy chia cho số người thuê trước khi áp dụng.',
                  style: TextStyle(fontSize: 12, color: scheme.onSurfaceVariant),
                ),
              ],
            ),
          ),
        );
    }
    return out;
  }
}

class _KpiGrid extends StatelessWidget {
  const _KpiGrid({required this.items});
  final List<(String, String, String?)> items;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    Widget tile((String, String, String?) x) => Expanded(
      child: AppCard(
        padding: const EdgeInsets.all(12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              x.$1,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(fontSize: 12, color: scheme.onSurfaceVariant),
            ),
            const SizedBox(height: 2),
            FittedBox(
              fit: BoxFit.scaleDown,
              alignment: Alignment.centerLeft,
              child: Text(x.$2, style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 15.5)),
            ),
            Text(
              x.$3 ?? ' ',
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(fontSize: 11, color: scheme.onSurfaceVariant),
            ),
          ],
        ),
      ),
    );
    return Column(
      children: [
        for (var i = 0; i < items.length; i += 2)
          Padding(
            padding: EdgeInsets.only(bottom: i + 2 < items.length ? 10 : 0),
            child: IntrinsicHeight(
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [tile(items[i]), const SizedBox(width: 10), if (i + 1 < items.length) tile(items[i + 1]) else const Spacer()],
              ),
            ),
          ),
      ],
    );
  }
}

Widget _monthAxis(List<RentalMonthRow> rows, double v) {
  final i = v.toInt();
  if (i < 0 || i >= rows.length) return const SizedBox.shrink();
  if (rows.length > 12 && i.isOdd) return const SizedBox.shrink();
  return Padding(
    padding: const EdgeInsets.only(top: 4),
    child: Text('T${rows[i].month.month}', style: const TextStyle(fontSize: 10)),
  );
}

/// Thực thu / thực chi theo tháng. Tháng không có kỳ để trống (không vẽ cột 0).
class _CashChart extends StatelessWidget {
  const _CashChart({required this.rows});
  final List<RentalMonthRow> rows;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    var maxY = 1.0;
    for (final r in rows.where((r) => !r.empty)) {
      maxY = [maxY, r.received.toDouble(), r.paidOut.toDouble()].reduce((a, b) => a > b ? a : b);
    }
    final w = rows.length <= 6 ? 10.0 : (rows.length <= 12 ? 6.0 : 3.0);
    return AppCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Text('Thực thu và thực chi', style: TextStyle(fontWeight: FontWeight.w700)),
          const SizedBox(height: 6),
          Wrap(
            spacing: 12,
            children: [
              _Legend(color: scheme.primary, label: 'Thực thu'),
              const _Legend(color: AppColors.expense, label: 'Thực chi'),
              Text('Tháng chưa có kỳ để trống', style: TextStyle(fontSize: 11, color: scheme.onSurfaceVariant)),
            ],
          ),
          const SizedBox(height: 12),
          SizedBox(
            height: 180,
            child: BarChart(
              BarChartData(
                maxY: maxY * 1.15,
                gridData: const FlGridData(show: false),
                borderData: FlBorderData(show: false),
                titlesData: FlTitlesData(
                  leftTitles: const AxisTitles(),
                  rightTitles: const AxisTitles(),
                  topTitles: const AxisTitles(),
                  bottomTitles: AxisTitles(sideTitles: SideTitles(showTitles: true, reservedSize: 22, getTitlesWidget: (v, _) => _monthAxis(rows, v))),
                ),
                barTouchData: BarTouchData(
                  touchTooltipData: BarTouchTooltipData(
                    getTooltipItem: (g, _, rod, i) => BarTooltipItem(
                      '${_month(rows[g.x].month)}\n${i == 0 ? 'Thu' : 'Chi'}: ${fmtVnd(rod.toY.round())}',
                      const TextStyle(color: Colors.white, fontSize: 12),
                    ),
                  ),
                ),
                barGroups: [
                  for (final (i, r) in rows.indexed)
                    BarChartGroupData(
                      x: i,
                      barsSpace: 2,
                      barRods: r.empty
                          ? const []
                          : [
                              BarChartRodData(toY: r.received.toDouble(), color: scheme.primary, width: w, borderRadius: BorderRadius.circular(2)),
                              BarChartRodData(toY: r.paidOut.toDouble(), color: AppColors.expense, width: w, borderRadius: BorderRadius.circular(2)),
                            ],
                    ),
                ],
              ),
              duration: const Duration(milliseconds: 350),
            ),
          ),
        ],
      ),
    );
  }
}

/// Chênh lệch theo tháng: đậm = đã quyết toán, nhạt = dự kiến. Có trục 0.
class _DiffChart extends StatelessWidget {
  const _DiffChart({required this.rows});
  final List<RentalMonthRow> rows;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    var maxAbs = 1.0;
    for (final r in rows.where((r) => !r.empty)) {
      final v = (r.settledDiff ?? r.projectedDiff).abs().toDouble();
      if (v > maxAbs) maxAbs = v;
    }
    final w = rows.length <= 6 ? 16.0 : (rows.length <= 12 ? 10.0 : 5.0);
    return AppCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Text('Chênh lệch thu dịch vụ − hoá đơn', style: TextStyle(fontWeight: FontWeight.w700)),
          const SizedBox(height: 6),
          Wrap(
            spacing: 12,
            children: [
              const _Legend(color: AppColors.income, label: 'Đã quyết toán'),
              _Legend(color: AppColors.income.withValues(alpha: 0.35), label: 'Dự kiến'),
            ],
          ),
          const SizedBox(height: 12),
          SizedBox(
            height: 160,
            child: BarChart(
              BarChartData(
                maxY: maxAbs * 1.2,
                minY: -maxAbs * 1.2,
                gridData: const FlGridData(show: false),
                borderData: FlBorderData(show: false),
                extraLinesData: ExtraLinesData(horizontalLines: [HorizontalLine(y: 0, color: scheme.outlineVariant, strokeWidth: 1)]),
                titlesData: FlTitlesData(
                  leftTitles: const AxisTitles(),
                  rightTitles: const AxisTitles(),
                  topTitles: const AxisTitles(),
                  bottomTitles: AxisTitles(sideTitles: SideTitles(showTitles: true, reservedSize: 22, getTitlesWidget: (v, _) => _monthAxis(rows, v))),
                ),
                barTouchData: BarTouchData(
                  touchTooltipData: BarTouchTooltipData(
                    getTooltipItem: (g, _, rod, i) => BarTooltipItem(
                      '${_month(rows[g.x].month)}\n${_signed(rod.toY.round())}${rows[g.x].settledDiff == null ? ' (dự kiến)' : ''}',
                      const TextStyle(color: Colors.white, fontSize: 12),
                    ),
                  ),
                ),
                barGroups: [
                  for (final (i, r) in rows.indexed)
                    BarChartGroupData(
                      x: i,
                      barRods: r.empty
                          ? const []
                          : [
                              BarChartRodData(
                                toY: (r.settledDiff ?? r.projectedDiff).toDouble(),
                                color: ((r.settledDiff ?? r.projectedDiff) < 0 ? AppColors.expense : AppColors.income).withValues(
                                  alpha: r.settledDiff == null ? 0.35 : 1,
                                ),
                                width: w,
                                borderRadius: BorderRadius.circular(2),
                              ),
                            ],
                    ),
                ],
              ),
              duration: const Duration(milliseconds: 350),
            ),
          ),
        ],
      ),
    );
  }
}

class _Legend extends StatelessWidget {
  const _Legend({required this.color, required this.label});
  final Color color;
  final String label;

  @override
  Widget build(BuildContext context) => Row(
    mainAxisSize: MainAxisSize.min,
    children: [
      Container(
        width: 10,
        height: 10,
        decoration: BoxDecoration(color: color, borderRadius: BorderRadius.circular(3)),
      ),
      const SizedBox(width: 4),
      Text(label, style: const TextStyle(fontSize: 11.5)),
    ],
  );
}

// ═══════════════════════════════ Trang công tơ ═══════════════════════════════

/// Chỉ số có thuộc kỳ đã quyết toán không (kể cả làm số đầu của kỳ đó) → khoá xoá / sửa.
bool _readingLocked(RentalData d, RReading r) =>
    d.periods.any((p) => p.isSettled && !r.readOn.isBefore(p.startDate.subtract(const Duration(days: 1))) && !r.readOn.isAfter(p.endDate));

Future<(DateTime, int)?> _meterValueDialog(BuildContext context, String title, {DateTime? day, String? unit}) async {
  final c = TextEditingController();
  var at = day ?? DateTime.now();
  final r = await showDialog<(DateTime, int)>(
    context: context,
    builder: (ctx) => StatefulBuilder(
      builder: (ctx, set) {
        final v = parseDec(c.text);
        return AlertDialog(
          title: Text(title),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              TextField(
                controller: c,
                autofocus: true,
                keyboardType: const TextInputType.numberWithOptions(decimal: true),
                onChanged: (_) => set(() {}),
                decoration: InputDecoration(labelText: 'Chỉ số', suffixText: unit, helperText: 'Dấu phẩy là phần thập phân (vd 807,8)', errorText: v.error),
              ),
              const SizedBox(height: FormTokens.labelGap),
              ListTile(
                contentPadding: EdgeInsets.zero,
                leading: const Icon(Icons.event_rounded),
                title: Text(Fmt.date(at)),
                onTap: () async {
                  final x = await pickDateTime(ctx, at, withTime: false);
                  if (x != null) set(() => at = x);
                },
              ),
            ],
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Huỷ')),
            FilledButton(onPressed: v.milli == null ? null : () => Navigator.pop(ctx, (at, v.milli!)), child: const Text('Lưu')),
          ],
        );
      },
    ),
  );
  c.dispose();
  return r;
}

void _openMeter(BuildContext context, String propertyId, String meterId) => Navigator.of(context).push(
  MaterialPageRoute<void>(
    builder: (_) => _MeterPage(propertyId: propertyId, meterId: meterId),
  ),
);

class _MeterPage extends ConsumerStatefulWidget {
  const _MeterPage({required this.propertyId, required this.meterId});
  final String propertyId;
  final String meterId;

  @override
  ConsumerState<_MeterPage> createState() => _MeterPageState();
}

class _MeterPageState extends ConsumerState<_MeterPage> {
  int shown = 20;

  @override
  Widget build(BuildContext context) {
    final store = ref.watchTables(const [E.rentalMeters, E.rentalReadings, E.rentalFeeTemplates, E.rentalPeriods, E.rentalFloors]);
    final d = RentalData.of(store, widget.propertyId);
    final m = d.meters.where((x) => x.id == widget.meterId).firstOrNull;
    if (m == null) {
      return Scaffold(
        appBar: AppBar(),
        body: const EmptyState(icon: Icons.speed_rounded, title: 'Công tơ không còn'),
      );
    }
    final scheme = Theme.of(context).colorScheme;
    final rs = d.readings.where((r) => r.meterId == m.id).toList()..sort((a, b) => b.readOn.compareTo(a.readOn));
    final last = rs.firstOrNull;
    final now = DateTime.now();
    final fee = d.fees.where((f) => !f.archived && f.method == RFee.meter && (f.meterType ?? RMeter.electric) == m.type).firstOrNull;
    final own = fee?.meterPricesFor(now)[m.id];
    final a = RentalActions(store);
    return Scaffold(
      appBar: AppBar(
        title: Text('${d.floor(m.floorId)?.name ?? 'Chung'} · ${m.name}'),
        actions: [
          PopupMenuButton<String>(
            onSelected: (v) async {
              switch (v) {
                case 'edit':
                  await _sheet<void>(context, _MeterSheet(d: d, meter: m));
                case 'handover':
                  final r = await _meterValueDialog(context, RReading.kindLabels[RReading.handover]!, unit: m.unit);
                  if (r != null) a.saveReading(meterId: m.id, day: r.$1, milli: r.$2, kind: RReading.handover);
                case 'rollover':
                  final r = await _meterValueDialog(context, RReading.kindLabels[RReading.afterRollover]!, unit: m.unit);
                  if (r != null) a.saveReading(meterId: m.id, day: r.$1, milli: r.$2, kind: RReading.afterRollover);
                case 'replace':
                  final old = await _meterValueDialog(context, 'Số cuối công tơ cũ', unit: m.unit);
                  if (old == null || !context.mounted) return;
                  final neu = await _meterValueDialog(context, 'Số đầu công tơ mới', day: old.$1, unit: m.unit);
                  if (neu == null) return;
                  a.saveReading(meterId: m.id, day: old.$1, milli: old.$2, kind: RReading.oldMeterFinal);
                  a.saveReading(meterId: m.id, day: neu.$1, milli: neu.$2, kind: RReading.newMeterStart);
                case 'archive':
                  if (m.archived ||
                      await confirm(context, 'Ngừng công tơ?', message: 'Giữ toàn bộ lịch sử; kỳ sau không tính tiền công tơ này.', ok: 'Ngừng')) {
                    a.archive(E.rentalMeters, m.id, archived: !m.archived);
                  }
              }
            },
            itemBuilder: (_) => [
              const PopupMenuItem(value: 'edit', child: Text('Sửa thông tin & giá')),
              const PopupMenuItem(value: 'handover', child: Text('Chỉ số bàn giao')),
              const PopupMenuItem(value: 'rollover', child: Text('Chỉ số sau quay vòng')),
              const PopupMenuItem(value: 'replace', child: Text('Thay công tơ')),
              PopupMenuItem(value: 'archive', child: Text(m.archived ? 'Dùng lại công tơ' : 'Ngừng công tơ')),
            ],
          ),
        ],
      ),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(16, 8, 16, 100),
        children: [
          AppCard(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Row(
                  children: [
                    Icon(m.type == RMeter.water ? Icons.water_drop_rounded : Icons.bolt_rounded, color: scheme.primary, size: 28),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text('Chỉ số gần nhất', style: TextStyle(fontSize: 12.5, color: scheme.onSurfaceVariant)),
                          Text(
                            last == null ? 'Chưa có' : '${fmtMilli(last.valueMilli)} ${m.unit}',
                            style: const TextStyle(fontSize: 22, fontWeight: FontWeight.w800),
                          ),
                          if (last != null) Text(Fmt.date(last.readOn), style: TextStyle(fontSize: 12, color: scheme.onSurfaceVariant)),
                        ],
                      ),
                    ),
                    if (m.archived) const _Chip('Đã ngừng', AppColors.expense) else if (!m.billing) const _Chip('Chỉ theo dõi', AppColors.transfer),
                  ],
                ),
                const Divider(height: 22),
                _Kv(
                  'Đơn giá áp dụng',
                  !m.billing ? 'Không tính tiền' : (fee == null ? 'Chưa cấu hình' : '${fmtMilli(fee.meterPriceFor(now, m.id), group: true)} đ/${m.unit}'),
                  color: m.billing && fee == null ? AppColors.expense : null,
                  hint: !m.billing || fee == null ? null : (own != null ? 'Giá riêng tầng này' : 'Theo giá chung (${fee.name})'),
                ),
                const SizedBox(height: 10),
                FilledButton.icon(
                  onPressed: m.archived
                      ? null
                      : () async {
                          final r = await _meterValueDialog(context, 'Nhập chỉ số', unit: m.unit);
                          if (r != null) a.saveReading(meterId: m.id, day: r.$1, milli: r.$2);
                        },
                  icon: const Icon(Icons.edit_note_rounded),
                  label: const Text('Nhập chỉ số'),
                ),
                if (m.billing && fee == null) _ConfigCta(d: d),
              ],
            ),
          ),
          SectionTitle('Lịch sử chỉ số', trailing: Text('${rs.length}')),
          if (rs.isEmpty)
            Text('Chưa có chỉ số nào', style: TextStyle(color: scheme.onSurfaceVariant))
          else
            AppCard(
              padding: const EdgeInsets.symmetric(vertical: 4),
              child: Column(
                children: [
                  for (final (i, r) in rs.take(shown).indexed)
                    Builder(
                      builder: (_) {
                        final prev = i + 1 < rs.length ? rs[i + 1] : null;
                        final delta = prev != null && r.kind == RReading.regular && r.valueMilli >= prev.valueMilli ? r.valueMilli - prev.valueMilli : null;
                        final locked = _readingLocked(d, r);
                        return ListTile(
                          dense: true,
                          title: Text('${fmtMilli(r.valueMilli)} ${m.unit}', style: const TextStyle(fontWeight: FontWeight.w600)),
                          subtitle: Text(
                            '${Fmt.date(r.readOn)} · ${RReading.kindLabels[r.kind]}${delta == null ? '' : ' · +${fmtMilli(delta)}'}${r.note == null ? '' : ' · ${r.note}'}',
                          ),
                          trailing: locked
                              ? Tooltip(
                                  message: 'Thuộc kỳ đã quyết toán',
                                  child: Icon(Icons.lock_outline_rounded, size: 18, color: scheme.outline),
                                )
                              : IconButton(
                                  icon: const Icon(Icons.delete_outline_rounded, size: 18),
                                  onPressed: () async {
                                    if (await confirm(context, 'Xoá chỉ số ${fmtMilli(r.valueMilli)}?', danger: true, ok: 'Xoá')) {
                                      store.remove(E.rentalReadings, r.id);
                                    }
                                  },
                                ),
                        );
                      },
                    ),
                  if (rs.length > shown) TextButton(onPressed: () => setState(() => shown += 20), child: Text('Xem thêm (${rs.length - shown})')),
                ],
              ),
            ),
        ],
      ),
    );
  }
}

// ═══════════════════════════════ Người thuê nhiều tầng ═══════════════════════════════

class _TenantSheet extends ConsumerStatefulWidget {
  const _TenantSheet({required this.d, this.tenant});
  final RentalData d;
  final RTenant? tenant;

  @override
  ConsumerState<_TenantSheet> createState() => _TenantSheetState();
}

class _TenantSheetState extends ConsumerState<_TenantSheet> {
  // Id sinh MỘT lần cho cả phiên form → bấm lưu lại / thử lại không tạo người thuê trùng.
  late final String tenantId = widget.tenant?.id ?? newId();
  late final name = TextEditingController(text: widget.tenant?.name ?? '');
  late final phone = TextEditingController(text: widget.tenant?.phone ?? '');
  late DateTime from = widget.tenant == null ? monthStart(DateTime.now()) : _today();
  late final List<ROccupancy> _mine = widget.d.occupancies.where((o) => o.tenantId == tenantId && (o.to == null || !o.to!.isBefore(_today()))).toList();
  late DateTime? to = _mine.isEmpty ? null : _mine.first.to;
  late int headcount = _mine.isEmpty ? 1 : _mine.map((o) => o.headcount).reduce((a, b) => a > b ? a : b);
  late final Set<String> floors = {for (final o in _mine) o.floorId};
  bool _saving = false;

  static DateTime _today() {
    final n = DateTime.now();
    return DateTime(n.year, n.month, n.day);
  }

  @override
  void dispose() {
    name.dispose();
    phone.dispose();
    super.dispose();
  }

  List<RFloor> get _active => widget.d.floors.where((f) => !f.archived).toList();

  late final Set<String> _floors0 = {...floors};
  bool get _dirty =>
      !_saving &&
      (name.text != (widget.tenant?.name ?? '') ||
          phone.text != (widget.tenant?.phone ?? '') ||
          floors.length != _floors0.length ||
          !floors.containsAll(_floors0));

  @override
  Widget build(BuildContext context) => _DraftGuard(dirty: _dirty, child: _form(context));

  Widget _form(BuildContext context) {
    final d = widget.d;
    final scheme = Theme.of(context).colorScheme;
    final isNew = widget.tenant == null;
    final plan = RentalActions.planFloors(d.occupancies, tenantId: tenantId, floors: floors, from: from);
    final others = d.occupancies.where((o) => !plan.drop.any((x) => x.id == o.id)).toList();
    final busy = <String, String>{
      for (final f in _active)
        if (occupancyConflict(others, tenantId: tenantId, floorId: f.id, from: from, to: to) case final c?) f.id: d.tenants[c]?.name ?? 'người khác',
    };
    final bad = to != null && to!.isBefore(from);
    final blocked = floors.where(busy.containsKey).toList();
    final meterCount = d.meters.where((m) => !m.archived && m.billing && floors.contains(m.floorId)).length;
    final free = _active.where((f) => !busy.containsKey(f.id)).map((f) => f.id).toSet();
    String names(Iterable<String> ids) => ids.map((id) => d.floor(id)?.name ?? '?').join(', ');
    return FormSheetBody(
      action: FormSaveButton(
        label: isNew ? (floors.isEmpty ? 'Lưu' : 'Lưu · ${floors.length} tầng') : 'Lưu thay đổi',
        onPressed: _saving || name.text.trim().isEmpty || bad || blocked.isNotEmpty || (isNew && floors.isEmpty) ? null : _save,
      ),
      children: [
        Text(isNew ? 'Người thuê mới' : 'Sửa người thuê', style: Theme.of(context).textTheme.titleLarge),
        const SizedBox(height: FormTokens.fieldGap),
        TextField(
          controller: name,
          textInputAction: TextInputAction.next,
          onChanged: (_) => setState(() {}),
          decoration: _field('Tên người thuê', required: true),
        ),
        _fieldGap,
        TextField(controller: phone, keyboardType: TextInputType.phone, onChanged: (_) => setState(() {}), decoration: _field('Số điện thoại (tuỳ chọn)')),
        const SizedBox(height: FormTokens.labelGap),
        ListTile(
          contentPadding: EdgeInsets.zero,
          leading: const Icon(Icons.login_rounded),
          title: Text(isNew ? 'Thuê từ ngày ${Fmt.date(from)}' : 'Thay đổi áp dụng từ ${Fmt.date(from)}'),
          onTap: () async {
            final r = await pickDateTime(context, from, withTime: false);
            if (r != null) setState(() => from = r);
          },
        ),
        ListTile(
          contentPadding: EdgeInsets.zero,
          leading: const Icon(Icons.logout_rounded),
          title: Text(to == null ? 'Đang thuê (chưa kết thúc)' : 'Đến ngày ${Fmt.date(to!)}'),
          trailing: to == null ? null : IconButton(onPressed: () => setState(() => to = null), icon: const Icon(Icons.close_rounded)),
          onTap: () async {
            final r = await pickDateTime(context, to ?? from, withTime: false);
            if (r != null) setState(() => to = r);
          },
        ),
        Wrap(
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            const Padding(
              padding: EdgeInsets.only(right: 8),
              child: Text('Tầng thuê', style: TextStyle(fontWeight: FontWeight.w600)),
            ),
            TextButton(
              onPressed: free.isEmpty || floors.containsAll(free) ? null : () => setState(() => floors.addAll(free)),
              child: const Text('Chọn nguyên căn'),
            ),
            TextButton(onPressed: floors.isEmpty ? null : () => setState(floors.clear), child: const Text('Bỏ chọn')),
          ],
        ),
        for (final f in _active)
          CheckboxListTile(
            contentPadding: EdgeInsets.zero,
            dense: true,
            controlAffinity: ListTileControlAffinity.leading,
            value: floors.contains(f.id),
            onChanged: (v) => setState(() => v == true ? floors.add(f.id) : floors.remove(f.id)),
            title: Text(f.name),
            subtitle: busy[f.id] == null
                ? null
                : Text('Đang có ${busy[f.id]} thuê', style: TextStyle(color: floors.contains(f.id) ? AppColors.expense : scheme.onSurfaceVariant)),
          ),
        AnimatedSize(
          duration: const Duration(milliseconds: 220),
          curve: Curves.easeOutCubic,
          alignment: Alignment.topCenter,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text('${floors.length} tầng · $meterCount công tơ tính tiền', style: TextStyle(fontSize: 12.5, color: scheme.onSurfaceVariant)),
              if (blocked.isNotEmpty) _Note('${names(blocked)} đang có người khác thuê trong thời gian này — bỏ chọn hoặc đổi ngày', error: true),
              if (bad) const _Note('Ngày kết thúc trước ngày bắt đầu', error: true),
              if (!isNew && (plan.add.isNotEmpty || plan.close.isNotEmpty || plan.drop.isNotEmpty))
                _Note(
                  [
                    if (plan.add.isNotEmpty) 'Thêm ${names(plan.add)} từ ${Fmt.date(from)}',
                    if (plan.close.isNotEmpty) 'Kết thúc ${names(plan.close.map((o) => o.floorId))} ngày ${Fmt.date(from.subtract(const Duration(days: 1)))}',
                    if (plan.drop.isNotEmpty) 'Huỷ phạm vi chưa bắt đầu: ${names(plan.drop.map((o) => o.floorId))}',
                  ].join(' · '),
                ),
            ],
          ),
        ),
        _Stepper(label: 'Số người ở (cả hợp đồng)', value: headcount, min: 0, max: 50, onChanged: (v) => setState(() => headcount = v)),
        const _Note('Số người tính một lần cho người thuê, không nhân theo số tầng.'),
        if (!isNew)
          TextButton(
            onPressed: () {
              RentalActions(ref.read(storeProvider)).archive(E.rentalTenants, widget.tenant!.id, archived: !widget.tenant!.archived);
              Navigator.pop(context);
            },
            child: Text(widget.tenant!.archived ? 'Bỏ lưu trữ' : 'Lưu trữ người thuê (giữ lịch sử)'),
          ),
      ],
    );
  }

  void _save() {
    setState(() => _saving = true);
    try {
      RentalActions(ref.read(storeProvider)).saveTenantWithFloors(
        tenantId: tenantId,
        propertyId: widget.d.property.id,
        name: name.text,
        phone: phone.text,
        floors: {...floors},
        from: from,
        to: to,
        headcount: headcount,
      );
      Navigator.pop(context);
    } catch (e) {
      final msg = e is StateError ? e.message : (e is ArgumentError ? '${e.message}' : '$e');
      showToast(context, msg);
      setState(() => _saving = false);
    }
  }
}
