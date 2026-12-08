// V5 Nhà cho thuê: cảnh báo có hành động (RentalIssue → đúng màn sửa), xoá / huỷ kỳ theo phụ thuộc, thiết lập nhanh một nhà,
// bảo vệ bản nháp form. Dùng chung phần riêng (private) với rental.dart.
part of 'rental.dart';

// ═══════════════════════════════ Form: bảo vệ bản nháp ═══════════════════════════════

/// Chặn rời form khi còn thay đổi chưa lưu (nút Back / cử chỉ quay lại) — hỏi trước khi bỏ.
class _DraftGuard extends StatelessWidget {
  const _DraftGuard({required this.dirty, required this.child});
  final bool dirty;
  final Widget child;

  @override
  Widget build(BuildContext context) => PopScope(
    canPop: !dirty,
    onPopInvokedWithResult: (did, _) async {
      if (did) return;
      final nav = Navigator.of(context);
      if (await confirm(context, 'Bỏ thay đổi chưa lưu?', message: 'Thông tin vừa nhập trong form này sẽ mất.', ok: 'Bỏ', danger: true)) nav.pop();
    },
    child: child,
  );
}

/// Nhãn trường luôn hiện phía trên ô (không ẩn khi có chữ) + đánh dấu bắt buộc / tuỳ chọn rõ ràng.
InputDecoration _field(String label, {bool required = false, String? suffix, String? helper, String? error, String? hint}) => InputDecoration(
  labelText: label,
  floatingLabelBehavior: FloatingLabelBehavior.always,
  suffixText: suffix,
  hintText: hint,
  helperText: helper ?? (required ? 'Bắt buộc' : null),
  helperMaxLines: 3,
  errorText: error,
  errorMaxLines: 3,
);

/// Khoảng cách chuẩn giữa hai trường trong form nhà cho thuê (UI 2.0).
const _fieldGap = SizedBox(height: FormTokens.fieldGap);

/// Tiêu đề nhóm nhỏ trong form dài — chia form thành từng phần dễ quét mắt (chỉ trình bày, không đổi logic).
class _FormGroupTitle extends StatelessWidget {
  const _FormGroupTitle(this.text, {this.first = false});
  final String text;

  /// Nhóm đầu tiên ngay dưới tiêu đề form → không cần khoảng cách nhóm phía trên.
  final bool first;

  @override
  Widget build(BuildContext context) => Padding(
    padding: EdgeInsets.only(top: first ? 0 : FormTokens.sectionGap, bottom: FormTokens.labelGap + 4),
    child: Text(
      text,
      style: TextStyle(fontSize: 13, fontWeight: FontWeight.w700, letterSpacing: 0.2, color: Theme.of(context).colorScheme.onSurfaceVariant),
    ),
  );
}

// ═══════════════════════════════ Cảnh báo có hành động ═══════════════════════════════

/// Cách xử lý khi cảnh báo không có thao tác trực tiếp.
String? _issueHint(RentalIssue i) =>
    i.hint ??
    switch (i.code) {
      'reading_gap' => 'Tiêu thụ tính từ lần đọc gần nhất. Nếu bỏ sót kỳ, nhập chỉ số đúng ngày ở trang công tơ.',
      'ratio_landlord' => 'Phần còn lại chủ nhà chịu. Muốn chia đủ 100% hãy sửa tỷ lệ của khoản phí.',
      _ => null,
    };

String _issueCta(RentalIssueAction a) => switch (a) {
  RentalIssueAction.openMeter || RentalIssueAction.resolveOccupancy || RentalIssueAction.resolveSync || RentalIssueAction.confirmAnomaly => 'Xem nguyên nhân',
  _ => 'Cập nhật ngay',
};

/// Thẻ cảnh báo: biểu tượng theo mức độ, nội dung ngắn, nút hành động đưa tới đúng màn sửa.
class _IssueCard extends StatelessWidget {
  const _IssueCard(this.issue, {required this.onAction});
  final RentalIssue issue;
  final void Function(RentalIssue)? onAction;

  @override
  Widget build(BuildContext context) {
    final c = issue.isBlocker ? AppColors.expense : AppColors.warning;
    final hint = issue.action == RentalIssueAction.none ? _issueHint(issue) : null;
    return Padding(
      padding: const EdgeInsets.only(top: 6),
      child: Container(
        key: ValueKey('issue:${issue.key}'),
        padding: const EdgeInsets.fromLTRB(10, 8, 6, 6),
        decoration: BoxDecoration(color: c.withValues(alpha: 0.09), borderRadius: BorderRadius.circular(12)),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Icon(issue.isBlocker ? Icons.error_rounded : Icons.warning_amber_rounded, size: 18, color: c),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    issue.message,
                    style: TextStyle(fontSize: 13, color: c, fontWeight: FontWeight.w600),
                  ),
                ),
              ],
            ),
            if (hint != null)
              Padding(
                padding: const EdgeInsets.only(left: 26, top: 2),
                child: Text(hint, style: TextStyle(fontSize: 12, color: Theme.of(context).colorScheme.onSurfaceVariant)),
              ),
            if (issue.action != RentalIssueAction.none && onAction != null)
              Align(
                alignment: Alignment.centerRight,
                child: TextButton(
                  style: TextButton.styleFrom(visualDensity: VisualDensity.compact, foregroundColor: c),
                  onPressed: () => onAction!(issue),
                  child: Text(_issueCta(issue.action)),
                ),
              ),
          ],
        ),
      ),
    );
  }
}

/// Điều khiển trong trang kỳ (focus đúng ô / phiếu / xung đột) — null khi gọi từ màn khác (tổng quan, trang chủ).
class _PeriodFocus {
  const _PeriodFocus({required this.meter, required this.tenant, required this.conflicts});
  final void Function(String meterId) meter;
  final void Function(String tenantId) tenant;
  final VoidCallback conflicts;
}

/// Điều hướng theo hành động có cấu trúc của cảnh báo. Đối tượng đã bị xoá / không còn → báo an toàn, không crash.
/// Không tự lưu / phát hành / thu chi: chỉ mở đúng form để người dùng quyết định.
Future<void> _resolveIssue(BuildContext context, WidgetRef ref, RentalIssue i, {_PeriodFocus? focus}) async {
  final store = ref.read(storeProvider);
  final pid = i.propertyId;
  if (pid == null || store.get(E.rentalProperties, pid) == null) {
    showToast(context, 'Nhà không còn hoặc bạn không còn quyền', error: true);
    return;
  }
  final d = RentalData.of(store, pid);
  final period = i.periodId == null ? null : d.periods.where((x) => x.id == i.periodId).firstOrNull;
  void gone() => showToast(context, 'Mục này không còn (đã xoá hoặc thay đổi) — danh sách đã được cập nhật', error: true);
  switch (i.action) {
    case RentalIssueAction.none:
      return;
    case RentalIssueAction.setElectricPrice:
      await _sheet<void>(context, _FeeSheet(d: d, presetElectric: true));
    case RentalIssueAction.openFees:
      await Navigator.of(context).push(
        MaterialPageRoute<void>(
          builder: (_) => RentalSettingsPage(propertyId: pid, section: 'fees'),
        ),
      );
    case RentalIssueAction.editFee:
      final fee = d.fees.where((f) => f.id == i.feeId).firstOrNull;
      if (fee == null) return gone();
      await _sheet<void>(context, _FeeSheet(d: d, fee: fee));
    case RentalIssueAction.enterReading || RentalIssueAction.confirmAnomaly:
      if (!d.meters.any((m) => m.id == i.meterId)) return gone();
      if (focus != null) return focus.meter(i.meterId!);
      if (period == null) return gone();
      await Navigator.of(context).push(
        MaterialPageRoute<void>(
          builder: (_) => RentalPeriodPage(propertyId: pid, periodId: period.id, focusMeterId: i.meterId),
        ),
      );
    case RentalIssueAction.openMeter:
      if (!d.meters.any((m) => m.id == i.meterId)) return gone();
      _openMeter(context, pid, i.meterId!);
    case RentalIssueAction.editStatementLine:
      if (focus != null && i.tenantId != null) return focus.tenant(i.tenantId!);
      if (period == null) return gone();
      await Navigator.of(context).push(
        MaterialPageRoute<void>(
          builder: (_) => RentalPeriodPage(propertyId: pid, periodId: period.id, section: 'statements', focusTenantId: i.tenantId),
        ),
      );
    case RentalIssueAction.resolveOccupancy:
      _openManage(context, pid, 'tenants');
    case RentalIssueAction.addTenant:
      await _sheet<void>(context, _TenantSheet(d: d));
    case RentalIssueAction.addBill:
      if (period == null) return gone();
      await _sheet<void>(context, _BillSheet(d: d, p: period, group: i.group));
    case RentalIssueAction.collectPayment:
      final s = d.statements.where((x) => x.id == i.statementId && x.status == RStatement.issued).firstOrNull;
      if (s == null || period == null) return gone();
      await _sheet<void>(
        context,
        _PaymentSheet(
          property: d.property,
          period: period,
          targetType: RAllocation.toStatement,
          targetId: s.id,
          suggested: s.total - d.paidTo(s.id),
          title: 'Thu tiền — ${d.tenants[s.tenantId]?.name ?? ''}',
        ),
      );
    case RentalIssueAction.payBill:
      final b = d.bills.where((x) => x.id == i.billId).firstOrNull;
      if (b == null || period == null) return gone();
      await _sheet<void>(
        context,
        _PaymentSheet(
          property: d.property,
          period: period,
          targetType: RAllocation.toBill,
          targetId: b.id,
          suggested: b.amount - d.paidTo(b.id),
          title: 'Trả hoá đơn ${RFee.groups[b.group]?.toLowerCase() ?? ''}',
        ),
      );
    case RentalIssueAction.resolveSync:
      if (focus != null) return focus.conflicts();
      if (period == null) return gone();
      _openPeriod(context, pid, period.id);
  }
}

/// Cảnh báo của kỳ tháng [month] cho màn Tổng quan (tối đa [max], phần còn lại mở trang kỳ).
class _OverviewIssues extends ConsumerWidget {
  const _OverviewIssues({required this.d, required this.month});
  final RentalData d;
  final DateTime month;
  static const max = 3;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final p = d.periodOf(month);
    if (p == null) return const SizedBox.shrink();
    final pv = previewPeriod(d, p.period);
    final locked = {for (final s in d.statementsOf(p.id).where((s) => s.status != RStatement.draft)) s.tenantId};
    final store = ref.read(storeProvider);
    final issues = periodIssues(
      d,
      p,
      pv,
      anomalies: usageAnomalies(d, p.period, pv.usages, absMilli: rentalAnomalyMilli(store)),
      skipTenants: locked,
    );
    if (issues.isEmpty) return const SizedBox.shrink();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        for (final i in issues.take(max)) _IssueCard(i, onAction: (x) => _resolveIssue(context, ref, x)),
        if (issues.length > max)
          Align(
            alignment: Alignment.centerRight,
            child: TextButton(onPressed: () => _openPeriod(context, d.property.id, p.id), child: Text('${issues.length - max} cảnh báo khác — mở kỳ')),
          ),
      ],
    );
  }
}

// ═══════════════════════════════ Xoá / huỷ kỳ ═══════════════════════════════

/// Menu "⋯" của một kỳ (danh sách kỳ + trang kỳ): chỉ hiện thao tác hợp lệ với trạng thái và phụ thuộc hiện tại.
class _PeriodMenu extends ConsumerWidget {
  const _PeriodMenu({required this.d, required this.p, this.inPage = false});
  final RentalData d;
  final RPeriod p;

  /// Đang ở trang kỳ: xoá xong thì đóng trang.
  final bool inPage;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final deps = periodDependencies(d, p);
    return PopupMenuButton<String>(
      tooltip: 'Thao tác kỳ',
      icon: const Icon(Icons.more_horiz_rounded),
      onSelected: (v) => _periodAction(context, ref, d, p, v, inPage: inPage),
      itemBuilder: (_) => [
        if (deps.removal == PeriodRemoval.deleteDraft)
          const PopupMenuItem(
            value: 'delete',
            child: ListTile(
              leading: Icon(Icons.delete_outline_rounded, color: AppColors.expense),
              title: Text('Xóa kỳ nháp'),
              contentPadding: EdgeInsets.zero,
            ),
          ),
        if (deps.removal == PeriodRemoval.cancel)
          const PopupMenuItem(
            value: 'cancel',
            child: ListTile(
              leading: Icon(Icons.block_rounded, color: AppColors.expense),
              title: Text('Hủy kỳ/phiếu'),
              contentPadding: EdgeInsets.zero,
            ),
          ),
        if (deps.removal == PeriodRemoval.locked)
          PopupMenuItem(
            value: 'reopen',
            child: ListTile(
              leading: const Icon(Icons.lock_open_rounded),
              title: Text(p.isCancelled ? 'Mở lại kỳ đã hủy' : 'Mở lại kỳ'),
              contentPadding: EdgeInsets.zero,
            ),
          ),
        if (deps.removal == PeriodRemoval.blocked || deps.removal == PeriodRemoval.locked)
          const PopupMenuItem(
            value: 'why',
            child: ListTile(leading: Icon(Icons.info_outline_rounded), title: Text('Vì sao không xóa được?'), contentPadding: EdgeInsets.zero),
          ),
      ],
    );
  }
}

Future<void> _periodAction(BuildContext context, WidgetRef ref, RentalData d, RPeriod p, String action, {bool inPage = false}) async {
  final store = ref.read(storeProvider);
  final a = RentalActions(store);
  final label = _month(p.period).toLowerCase();
  switch (action) {
    case 'delete':
      final deps = periodDependencies(d, p);
      final ok = await showDialog<bool>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: Text('Xóa kỳ $label?'),
          content: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  deps.dependentCount == 0
                      ? 'Kỳ chưa có phiếu hay hoá đơn nào.'
                      : 'Sẽ xoá cùng kỳ: ${[if (deps.drafts.isNotEmpty) '${deps.drafts.length} phiếu nháp', if (deps.bills.isNotEmpty) '${deps.bills.length} hoá đơn chưa trả'].join(' · ')}.',
                  key: const ValueKey('delete-preview'),
                ),
                const SizedBox(height: 8),
                Text(
                  'Giữ nguyên: ${deps.readings} chỉ số công tơ trong kỳ (dùng chung làm số đầu / cuối của kỳ trước và sau), nhà, tầng, công tơ, người thuê.',
                  style: const TextStyle(fontSize: 13),
                ),
                const SizedBox(height: 8),
                const Text(
                  'Đang ngoại tuyến: kỳ được xoá trên máy chủ khi đồng bộ. Nếu máy khác vừa phát hành phiếu hoặc ghi tiền, máy chủ sẽ từ chối và bạn có thể khôi phục kỳ.',
                  style: TextStyle(fontSize: 12),
                ),
              ],
            ),
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Giữ kỳ')),
            FilledButton(
              style: FilledButton.styleFrom(backgroundColor: AppColors.expense),
              onPressed: () => Navigator.pop(ctx, true),
              child: const Text('Xóa kỳ'),
            ),
          ],
        ),
      );
      if (ok != true || !context.mounted) return;
      try {
        a.deletePeriod(p);
        showToast(context, 'Đã xoá kỳ $label');
        if (inPage && context.mounted) Navigator.of(context).pop();
      } catch (e) {
        showToast(context, e is StateError ? e.message : '$e', error: true);
      }
    case 'cancel':
      final deps = periodDependencies(d, p);
      final r = await _askReason(
        context,
        'Hủy kỳ $label (${deps.issued.length} phiếu đã phát hành)',
        label: 'Lý do hủy (lưu vào lịch sử phiếu)',
        ok: 'Hủy kỳ',
        danger: true,
      );
      if (r != null && context.mounted) _run(context, () => a.cancelPeriod(p, reason: r), ok: 'Đã hủy kỳ — phiếu giữ lại trong lịch sử');
    case 'reopen':
      final r = await _askReason(context, p.isCancelled ? 'Mở lại kỳ đã hủy' : 'Mở lại kỳ đã quyết toán', ok: 'Mở lại');
      if (r != null && context.mounted) _run(context, () => a.reopen(p, reason: r), ok: 'Đã mở lại kỳ');
    case 'why':
      await _sheet<void>(context, _PeriodDepsSheet(propertyId: d.property.id, periodId: p.id));
  }
}

/// Phụ thuộc chặn xoá kỳ + cách đối soát từng mục (không tự tạo hoàn tiền, không xoá giao dịch thật).
class _PeriodDepsSheet extends ConsumerWidget {
  const _PeriodDepsSheet({required this.propertyId, required this.periodId});
  final String propertyId;
  final String periodId;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final store = ref.watchTables(rentalTables);
    final d = RentalData.of(store, propertyId);
    final p = d.periods.where((x) => x.id == periodId).firstOrNull;
    if (p == null) return const FormSheetBody(children: [Text('Kỳ không còn.')]);
    final deps = periodDependencies(d, p);
    final scheme = Theme.of(context).colorScheme;
    Widget row(IconData icon, String title, String sub, {Widget? action}) => ListTile(
      contentPadding: EdgeInsets.zero,
      leading: Icon(icon, color: AppColors.expense),
      title: Text(title),
      subtitle: Text(sub),
      trailing: action,
    );
    return FormSheetBody(
      children: [
        Text('Không thể xóa ${_month(p.period).toLowerCase()}', style: Theme.of(context).textTheme.titleLarge),
        const SizedBox(height: 4),
        Text(
          'Kỳ đã có số liệu thật. Xoá sẽ làm mất công nợ / lịch sử, nên chỉ được đối soát từng mục dưới đây. Giao dịch thật không bị xoá, không tự tạo khoản hoàn tiền.',
          style: TextStyle(fontSize: 12.5, color: scheme.onSurfaceVariant),
        ),
        const SizedBox(height: 8),
        if (p.isSettled)
          row(
            Icons.verified_rounded,
            'Kỳ đã quyết toán',
            'Mở lại kỳ (cần lý do) rồi xử lý theo trạng thái mới.',
            action: TextButton(onPressed: () => _periodAction(context, ref, d, p, 'reopen'), child: const Text('Mở lại')),
          ),
        if (p.isCancelled)
          row(
            Icons.block_rounded,
            'Kỳ đã hủy',
            'Phiếu đã phát hành được giữ làm lịch sử. Mở lại kỳ nếu cần lập phiếu mới.',
            action: TextButton(onPressed: () => _periodAction(context, ref, d, p, 'reopen'), child: const Text('Mở lại')),
          ),
        if (deps.carryFrom case final c?)
          row(
            Icons.redo_rounded,
            'Nhận chênh lệch chuyển từ ${_month(c.period).toLowerCase()}',
            '${RPeriod.resolutions[c.resolution] ?? ''} — mở lại kỳ trước để đổi cách xử lý.',
            action: TextButton(
              onPressed: () => _openPeriod(context, propertyId, c.id, section: 'settle'),
              child: const Text('Mở kỳ trước'),
            ),
          ),
        for (final b in deps.splitBills)
          row(
            Icons.call_split_rounded,
            'Hoá đơn chia nhiều kỳ · ${RFee.groups[b.group] ?? ''}',
            '${_vnd(b.amount)} — xoá một phần làm lệch tổng hoá đơn gốc.',
            action: TextButton(
              onPressed: () => _openPeriod(context, propertyId, p.id, section: 'bills'),
              child: const Text('Xem'),
            ),
          ),
        for (final al in deps.allocations)
          row(
            al.targetType == RAllocation.toStatement ? Icons.payments_rounded : Icons.receipt_long_rounded,
            '${al.targetType == RAllocation.toStatement ? 'Tiền đã thu' : 'Tiền đã trả hoá đơn'} ${_vnd(al.amount)}',
            d.allocationLive(al) ? 'Gỡ liên kết: giao dịch thật vẫn giữ trong sổ.' : 'Giao dịch đã bị xoá — gỡ liên kết còn sót.',
            action: TextButton(
              onPressed: () async {
                if (await confirm(
                  context,
                  'Gỡ liên kết khoản ${_vnd(al.amount)}?',
                  message: 'Giao dịch thật vẫn giữ nguyên trong sổ; kỳ sẽ coi như chưa thu / chưa trả.',
                )) {
                  RentalActions(store).unlink(al);
                }
              },
              child: const Text('Gỡ liên kết'),
            ),
          ),
        if (!p.isLocked && deps.removal == PeriodRemoval.cancel)
          FilledButton.tonal(onPressed: () => _periodAction(context, ref, d, p, 'cancel'), child: const Text('Hủy kỳ/phiếu')),
        if (!p.isLocked && deps.removal == PeriodRemoval.deleteDraft)
          FilledButton.tonal(onPressed: () => _periodAction(context, ref, d, p, 'delete'), child: const Text('Đã gỡ hết — xóa kỳ nháp')),
      ],
    );
  }
}

/// Xoá kỳ bị máy chủ từ chối (máy khác vừa phát hành / ghi tiền / quyết toán): kỳ đang ẩn trên máy → khôi phục bản máy chủ.
class _RejectedDeleteCard extends ConsumerWidget {
  const _RejectedDeleteCard({required this.rec});
  final Map<String, dynamic> rec;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final p = RPeriod(rec);
    final reason = switch (p.syncError) {
      'rental_locked' => 'kỳ đã có phiếu phát hành, tiền hoặc đã quyết toán trên thiết bị khác',
      'revision_conflict' => 'thiết bị khác vừa sửa kỳ này',
      _ => 'máy chủ từ chối (${p.syncError})',
    };
    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: AppCard(
        color: AppColors.expense.withValues(alpha: 0.10),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                const Icon(Icons.sync_problem_rounded, color: AppColors.expense),
                const SizedBox(width: 8),
                Expanded(
                  child: Text('Không xoá được ${_month(p.period).toLowerCase()}', style: const TextStyle(fontWeight: FontWeight.w700)),
                ),
              ],
            ),
            Text('Lý do: $reason. Dữ liệu không bị mất.', style: const TextStyle(fontSize: 12.5)),
            Align(
              alignment: Alignment.centerRight,
              child: FilledButton.tonal(
                onPressed: () => RentalActions(ref.read(storeProvider)).takeServerVersion(E.rentalPeriods, p.id),
                child: const Text('Khôi phục kỳ'),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

// ═══════════════════════════════ Thiết lập nhanh một nhà ═══════════════════════════════

const _setupDraftKey = 'rental.setupDraft';

/// Thiết lập nhanh: Nhà → Công tơ → Giá điện → Khoản phí → Xem trước. Bỏ qua được bước tuỳ chọn, tự lưu nháp khi rời,
/// Id tất định theo phiên → bấm "Tạo nhà" nhiều lần / thử lại không tạo trùng nhà, tầng, công tơ, khoản phí.
class _QuickSetupPage extends ConsumerStatefulWidget {
  const _QuickSetupPage();

  @override
  ConsumerState<_QuickSetupPage> createState() => _QuickSetupPageState();
}

class _QuickSetupPageState extends ConsumerState<_QuickSetupPage> {
  static const _steps = ['Nhà', 'Công tơ', 'Giá điện', 'Khoản phí', 'Xem trước'];
  static final _starter = RentalActions.starterFees().skip(1).toList(); // nước, mạng, thang máy, bảo dưỡng (điện ở bước riêng)

  late String setupId;
  final name = TextEditingController();
  final price = TextEditingController();
  final _nameFocus = FocusNode();
  final _priceFocus = FocusNode();
  int step = 0;
  int floors = 3;
  Set<int> meterFloors = {0, 1, 2};
  Set<int> fees = {};
  int readingDay = 1;
  int dueDay = 10;
  bool restored = false;
  bool _tried = false;
  bool _done = false;

  @override
  void initState() {
    super.initState();
    final raw = ref.read(storeProvider).meta(_setupDraftKey);
    Map<String, dynamic>? j;
    try {
      j = raw == null ? null : (jsonDecode(raw) as Map).cast<String, dynamic>();
    } catch (_) {}
    setupId = j?['setupId'] as String? ?? newId();
    if (j != null) {
      restored = true;
      name.text = j['name'] as String? ?? '';
      price.text = j['price'] as String? ?? '';
      floors = (j['floors'] as num?)?.toInt() ?? 3;
      meterFloors = {for (final x in (j['meterFloors'] as List? ?? const [])) (x as num).toInt()};
      fees = {for (final x in (j['fees'] as List? ?? const [])) (x as num).toInt()};
      readingDay = (j['readingDay'] as num?)?.toInt() ?? 1;
      dueDay = (j['dueDay'] as num?)?.toInt() ?? 10;
      step = ((j['step'] as num?)?.toInt() ?? 0).clamp(0, _steps.length - 1);
    }
  }

  @override
  void dispose() {
    name.dispose();
    price.dispose();
    _nameFocus.dispose();
    _priceFocus.dispose();
    super.dispose();
  }

  bool get _touched => name.text.trim().isNotEmpty || price.text.trim().isNotEmpty || fees.isNotEmpty || step > 0;

  void _saveDraft() {
    if (_done) return;
    final store = ref.read(storeProvider);
    store.setMeta(
      _setupDraftKey,
      _touched
          ? jsonEncode({
              'setupId': setupId,
              'name': name.text,
              'price': price.text,
              'floors': floors,
              'meterFloors': meterFloors.toList(),
              'fees': fees.toList(),
              'readingDay': readingDay,
              'dueDay': dueDay,
              'step': step,
            })
          : null,
    );
  }

  String? get _nameError => _tried && name.text.trim().isEmpty ? 'Cần nhập tên nhà' : null;
  String? get _priceError => parsePrice(price.text).error;
  int? get _priceMilli => parsePrice(price.text).milli;

  void _next() {
    setState(() => _tried = true);
    if (step == 0 && name.text.trim().isEmpty) {
      _nameFocus.requestFocus();
      return;
    }
    if (step == 2 && _priceError != null) {
      _priceFocus.requestFocus();
      return;
    }
    if (step < _steps.length - 1) {
      FocusManager.instance.primaryFocus?.unfocus();
      setState(() {
        step++;
        _tried = false;
      });
      _saveDraft();
    } else {
      _create();
    }
  }

  void _skip() {
    if (step == 2) price.clear();
    if (step == 3) fees.clear();
    setState(() => step++);
    _saveDraft();
  }

  void _create() {
    if (name.text.trim().isEmpty) {
      setState(() => step = 0);
      return;
    }
    final pm = _priceMilli;
    final id = RentalActions(ref.read(storeProvider)).createProperty(
      name: name.text.trim(),
      floorNames: [for (var i = 1; i <= floors; i++) 'Tầng $i'],
      meterFloors: {...meterFloors.where((i) => i < floors)},
      fees: [
        if (pm != null && meterFloors.any((i) => i < floors)) RentalActions.electricFee(milliToJson(pm)),
        for (final i in fees.toList()..sort()) _starter[i],
      ],
      readingDay: readingDay,
      dueDay: dueDay,
      setupId: setupId,
    );
    _done = true;
    ref.read(storeProvider).setMeta(_setupDraftKey, null);
    Navigator.of(context).pop(id);
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final meters = meterFloors.where((i) => i < floors).length;
    final pm = _priceMilli;
    final optional = step == 2 || step == 3;
    return PopScope(
      onPopInvokedWithResult: (did, _) {
        if (did) _saveDraft();
      },
      child: Scaffold(
        appBar: AppBar(title: Text('Thiết lập nhanh · ${step + 1}/${_steps.length}')),
        bottomNavigationBar: KeyboardHideable(
          child: SafeArea(
            minimum: const EdgeInsets.fromLTRB(16, 8, 16, 12),
            // OverflowBar: màn hẹp / chữ lớn → nút xuống dòng, không tràn
            child: OverflowBar(
              alignment: MainAxisAlignment.end,
              overflowAlignment: OverflowBarAlignment.end,
              spacing: 8,
              overflowSpacing: 4,
              children: [
                if (step > 0) TextButton(onPressed: () => setState(() => step--), child: const Text('Quay lại')),
                if (optional) TextButton(onPressed: _skip, child: const Text('Bỏ qua')),
                FilledButton(onPressed: _next, child: Text(step == _steps.length - 1 ? 'Tạo nhà' : 'Tiếp')),
              ],
            ),
          ),
        ),
        body: ListView(
          padding: const EdgeInsets.fromLTRB(16, 8, 16, 24),
          children: [
            Wrap(
              spacing: 6,
              runSpacing: 6,
              children: [
                for (final (i, s) in _steps.indexed)
                  ChoiceChip(label: Text(s), selected: i == step, onSelected: i < step ? (_) => setState(() => step = i) : null),
              ],
            ),
            if (restored) ...[
              const SizedBox(height: 8),
              Row(
                children: [
                  const Expanded(child: _Note('Đã khôi phục bản nháp thiết lập lần trước.')),
                  TextButton(
                    onPressed: () => setState(() {
                      restored = false;
                      setupId = newId();
                      name.clear();
                      price.clear();
                      floors = 3;
                      meterFloors = {0, 1, 2};
                      fees = {};
                      step = 0;
                      ref.read(storeProvider).setMeta(_setupDraftKey, null);
                    }),
                    child: const Text('Bắt đầu lại'),
                  ),
                ],
              ),
            ],
            const SizedBox(height: 12),
            AnimatedSwitcher(
              duration: const Duration(milliseconds: 220),
              child: KeyedSubtree(key: ValueKey(step), child: _stepBody(context, scheme, meters, pm)),
            ),
          ],
        ),
      ),
    );
  }

  Widget _stepBody(BuildContext context, ColorScheme scheme, int meters, int? pm) {
    switch (step) {
      case 0:
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            TextField(
              controller: name,
              focusNode: _nameFocus,
              textInputAction: TextInputAction.done,
              onChanged: (_) => setState(() {}),
              decoration: _field('Tên nhà', required: true, error: _nameError, hint: 'Vd Nhà Lê Lợi'),
            ),
            const SizedBox(height: 8),
            _Stepper(
              label: 'Số tầng / phòng cho thuê',
              value: floors,
              min: 1,
              max: 20,
              onChanged: (v) => setState(() {
                if (v > floors) meterFloors.add(v - 1);
                floors = v;
              }),
            ),
            _Stepper(label: 'Ngày chốt chỉ số hằng tháng', value: readingDay, min: 1, max: 28, onChanged: (v) => setState(() => readingDay = v)),
            _Stepper(label: 'Hạn thu tiền (ngày của tháng sau)', value: dueDay, min: 1, max: 28, onChanged: (v) => setState(() => dueDay = v)),
          ],
        );
      case 1:
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            const Text('Tầng nào có công tơ điện riêng?', style: TextStyle(fontWeight: FontWeight.w700)),
            Text(
              'Số đọc có phần thập phân (vd 807,8 kWh). Thêm công tơ nước sau ở Quản lý › Công tơ.',
              style: TextStyle(fontSize: 12.5, color: scheme.onSurfaceVariant),
            ),
            for (var i = 0; i < floors; i++)
              CheckboxListTile(
                contentPadding: EdgeInsets.zero,
                dense: true,
                controlAffinity: ListTileControlAffinity.leading,
                value: meterFloors.contains(i),
                onChanged: (v) => setState(() => v == true ? meterFloors.add(i) : meterFloors.remove(i)),
                title: Text('Tầng ${i + 1}'),
              ),
          ],
        );
      case 2:
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            TextField(
              controller: price,
              focusNode: _priceFocus,
              keyboardType: const TextInputType.numberWithOptions(decimal: true),
              onChanged: (_) => setState(() {}),
              decoration: _field(
                'Giá điện mặc định (tuỳ chọn)',
                suffix: 'đ/kWh',
                hint: 'Vd 4.000',
                helper: 'Áp dụng cho mọi công tơ từ tháng này; giá riêng từng tầng đặt sau. Để trống = chưa có giá (không tính 0 đ), sẽ nhắc trước khi phát hành phiếu.',
                error: _priceError,
              ),
            ),
            if (pm != null) _Note('100 kWh × ${fmtMilli(pm, group: true)} đ = ${_vnd(moneyOf(100000, pm))}'),
          ],
        );
      case 3:
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            const Text('Khoản phí cố định (tuỳ chọn)', style: TextStyle(fontWeight: FontWeight.w700)),
            Text('Số tiền gợi ý — sửa / ngừng được trong Đơn giá & khoản phí.', style: TextStyle(fontSize: 12.5, color: scheme.onSurfaceVariant)),
            for (final (i, f) in _starter.indexed)
              CheckboxListTile(
                contentPadding: EdgeInsets.zero,
                dense: true,
                controlAffinity: ListTileControlAffinity.leading,
                value: fees.contains(i),
                onChanged: (v) => setState(() => v == true ? fees.add(i) : fees.remove(i)),
                title: Text('${f['name']}'),
                subtitle: Text('${_vnd((f['amount'] as num).round())} · ${RFee.allocations[f['allocation']] ?? ''}'),
              ),
          ],
        );
      default:
        return AppCard(
          key: const ValueKey('setup-preview'),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(name.text.trim().isEmpty ? '(chưa đặt tên)' : name.text.trim(), style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 16)),
              const SizedBox(height: 8),
              _Kv('Tầng', '$floors tầng'),
              _Kv('Công tơ điện', '$meters công tơ'),
              _Kv(
                'Giá điện',
                pm == null || meters == 0 ? 'Chưa đặt' : '${fmtMilli(pm, group: true)} đ/kWh',
                color: pm == null && meters > 0 ? AppColors.warning : null,
                hint: pm == null && meters > 0 ? 'Đặt sau ở Đơn giá & khoản phí' : 'Từ ${_month(DateTime.now()).toLowerCase()}',
              ),
              _Kv('Khoản phí khác', fees.isEmpty ? 'Không' : [for (final i in fees.toList()..sort()) _starter[i]['name']].join(', ')),
              _Kv('Chốt chỉ số / hạn thu', 'Ngày $readingDay / ngày $dueDay tháng sau'),
            ],
          ),
        );
    }
  }
}

Future<void> _quickSetup(BuildContext context, WidgetRef ref) async {
  final id = await Navigator.of(context).push<String>(MaterialPageRoute(builder: (_) => const _QuickSetupPage()));
  if (id != null) ref.read(storeProvider).setMeta(_metaProperty, id);
}
