import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import 'banner_settings.dart';
import '../core/format.dart';
import '../core/theme.dart';
import '../core/ui.dart';
import '../data/debt_actions.dart';
import '../data/local_store.dart';
import '../data/logic.dart';
import '../data/models.dart';
import '../data/session.dart';
import '../data/sync.dart';
import '../providers.dart';
import 'common.dart';
import 'debt_photos.dart';
import 'pickers.dart';
import '../core/motion.dart';

enum _DebtFilter { open, lend, borrow, overdue, settled, all }

/// Màn hình danh sách Quản lý công nợ.
class DebtsPage extends ConsumerStatefulWidget {
  const DebtsPage({super.key});

  @override
  ConsumerState<DebtsPage> createState() => _DebtsPageState();
}

class _DebtsPageState extends ConsumerState<DebtsPage> {
  _DebtFilter _filter = _DebtFilter.open;
  String _query = '';
  final _search = TextEditingController();

  @override
  void dispose() {
    _search.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final f = ref.watch(financeProvider);
    final session = ref.watch(sessionProvider);
    final sync = ref.watch(syncProvider);
    final scheme = Theme.of(context).colorScheme;
    final canUse = session.can(Perm.congNo);

    if (!canUse) {
      return Scaffold(
        appBar: AppBar(title: const Text('Công nợ')),
        body: const EmptyState(
          icon: Icons.lock_outline_rounded,
          title: 'Không có quyền truy cập',
          subtitle: 'Tài khoản của bạn chưa được cấp quyền sử dụng chức năng Công nợ.',
        ),
      );
    }

    final summary = f.debtSummaryInBase();
    final byCur = f.debtSummaryByCurrency();
    final allDebts = f.allDebtsIncludingErrors;
    final errorCount =
        allDebts.where((d) => d.syncError != null).length + ref.read(storeProvider).all(E.debtPayments).where((p) => p['_syncError'] != null).length;

    final filtered = allDebts.where((d) {
      final status = f.debtStatus(d);
      final matchFilter = switch (_filter) {
        _DebtFilter.open => status != DebtStatus.settled || d.syncError != null,
        _DebtFilter.lend => d.isLend,
        _DebtFilter.borrow => d.isBorrow,
        _DebtFilter.overdue => status == DebtStatus.overdue,
        _DebtFilter.settled => status == DebtStatus.settled && d.syncError == null,
        _DebtFilter.all => true,
      };
      if (!matchFilter) return false;
      if (_query.isEmpty) return true;
      final q = _query.toLowerCase();
      return d.person.toLowerCase().contains(q) || (d.note?.toLowerCase().contains(q) ?? false);
    }).toList();

    return Scaffold(
      appBar: AppBar(
        title: const Text('Công nợ'),
        actions: [
          if (sync.state == SyncState.syncing)
            const Padding(
              padding: EdgeInsets.only(right: 16),
              child: SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2)),
            ),
        ],
      ),
      floatingActionButton: FloatingActionButton.extended(
        onPressed: () => context.push('/debts/edit'),
        icon: const Icon(Icons.add_rounded),
        label: const Text('Thêm khoản nợ'),
      ),
      body: RefreshIndicator(
        onRefresh: () => ref.read(syncProvider).sync(),
        child: ListView(
          padding: const EdgeInsets.fromLTRB(16, 4, 16, 100),
          children: [
            // Thẻ tổng hợp Phải thu / Phải trả / Chênh lệch
            BannerBuilder(
              builder: (context, t) => AppCard(
                gradient: t.gradient,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Wrap(
                      spacing: 8,
                      runSpacing: 6,
                      alignment: WrapAlignment.spaceBetween,
                      crossAxisAlignment: WrapCrossAlignment.center,
                      children: [
                        Text('Chênh lệch công nợ (${f.baseCurrency})', style: TextStyle(color: t.mutedForeground, fontSize: 13)),
                        Container(
                          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                          decoration: BoxDecoration(color: t.insetSurface, borderRadius: BorderRadius.circular(999)),
                          child: Text(
                            '${summary.openCount} khoản mở${summary.overdueCount > 0 ? ' · ${summary.overdueCount} quá hạn' : ''}',
                            style: TextStyle(color: t.foreground, fontSize: 11.5, fontWeight: FontWeight.w700),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 6),
                    Text(
                      '${summary.net >= 0 ? '+' : ''}${f.money(summary.net)}',
                      style: TextStyle(color: t.foreground, fontSize: 26, fontWeight: FontWeight.w800),
                    ),
                    const SizedBox(height: 14),
                    Row(
                      children: [
                        Expanded(
                          child: _DebtStatBox(label: 'Phải thu (Cho vay)', value: f.money(summary.receivable), icon: Icons.south_west_rounded),
                        ),
                        const SizedBox(width: 10),
                        Expanded(
                          child: _DebtStatBox(label: 'Phải trả (Đi vay)', value: f.money(summary.payable), icon: Icons.north_east_rounded),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
            ),

            // Cảnh báo nếu có tiền tệ thiếu tỷ giá (không giả định 1:1)
            if (summary.missingRateCurrencies.isNotEmpty) ...[
              const SizedBox(height: 10),
              AppCard(
                color: AppColors.warning.withValues(alpha: 0.12),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        const Icon(Icons.warning_amber_rounded, color: AppColors.warning, size: 20),
                        const SizedBox(width: 8),
                        Expanded(
                          child: Text(
                            'Chưa có tỷ giá quy đổi sang ${f.baseCurrency} cho: ${summary.missingRateCurrencies.join(', ')}',
                            style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 13),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 6),
                    for (final code in summary.missingRateCurrencies)
                      if (byCur[code] case final c?)
                        Text(
                          '$code: Phải thu ${f.money(c.receivable, code)} · Phải trả ${f.money(c.payable, code)}',
                          style: TextStyle(fontSize: 12.5, color: scheme.onSurfaceVariant),
                        ),
                  ],
                ),
              ),
            ],

            // Cảnh báo bản ghi bị từ chối đồng bộ (ví dụ xung đột thanh toán từ 2 thiết bị)
            if (errorCount > 0) ...[
              const SizedBox(height: 10),
              AppCard(
                color: scheme.errorContainer.withValues(alpha: 0.7),
                child: Row(
                  children: [
                    Icon(Icons.sync_problem_rounded, color: scheme.error),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Text(
                        'Có $errorCount bản ghi công nợ bị máy chủ từ chối (chưa tính vào số dư). Chạm vào khoản có cảnh báo để sửa hoặc xoá.',
                        style: TextStyle(color: scheme.onErrorContainer, fontSize: 12.5, fontWeight: FontWeight.w600),
                      ),
                    ),
                  ],
                ),
              ),
            ],

            const SizedBox(height: 12),

            // Tìm kiếm theo tên người / ghi chú
            TextField(
              controller: _search,
              onChanged: (v) => setState(() => _query = v.trim()),
              decoration: InputDecoration(
                hintText: 'Tìm công nợ',
                prefixIcon: const Icon(Icons.search_rounded, size: 20),
                suffixIcon: _query.isEmpty
                    ? null
                    : IconButton(
                        tooltip: 'Xoá',
                        icon: const Icon(Icons.close_rounded, size: 18),
                        onPressed: () {
                          _search.clear();
                          setState(() => _query = '');
                        },
                      ),
                isDense: true,
                contentPadding: const EdgeInsets.symmetric(vertical: 10),
                border: OutlineInputBorder(borderRadius: BorderRadius.circular(24), borderSide: BorderSide.none),
                enabledBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(24), borderSide: BorderSide.none),
              ),
            ),
            const SizedBox(height: 10),

            // Bộ lọc
            SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              child: Row(
                children: [
                  for (final (flt, label) in const [
                    (_DebtFilter.open, 'Đang nợ'),
                    (_DebtFilter.lend, 'Cho vay'),
                    (_DebtFilter.borrow, 'Đi vay'),
                    (_DebtFilter.overdue, 'Quá hạn'),
                    (_DebtFilter.settled, 'Đã tất toán'),
                    (_DebtFilter.all, 'Tất cả'),
                  ])
                    Padding(
                      padding: const EdgeInsets.only(right: 8),
                      child: ChoiceChip(label: Text(label), selected: _filter == flt, onSelected: (_) => setState(() => _filter = flt)),
                    ),
                ],
              ),
            ),
            const SizedBox(height: 10),

            if (filtered.isEmpty)
              EmptyState(
                icon: Icons.handshake_outlined,
                title: _query.isNotEmpty ? 'Không tìm thấy khoản nợ nào' : 'Chưa có khoản công nợ nào',
                subtitle: _query.isNotEmpty ? 'Thử đổi từ khoá hoặc bộ lọc khác.' : 'Bấm "Thêm khoản nợ" để theo dõi khoản cho vay hoặc đi vay.',
              )
            else
              for (final d in filtered)
                Padding(
                  padding: const EdgeInsets.only(bottom: 10),
                  child: _DebtCard(debt: d, f: f),
                ),
          ],
        ),
      ),
    );
  }
}

class _DebtStatBox extends StatelessWidget {
  const _DebtStatBox({required this.label, required this.value, required this.icon});
  final String label;
  final String value;
  final IconData icon;

  @override
  Widget build(BuildContext context) {
    return BannerBuilder(
      builder: (context, t) => Container(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
        decoration: BoxDecoration(color: t.insetSurface, borderRadius: BorderRadius.circular(12)),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Icon(icon, size: 14, color: t.mutedForeground),
                const SizedBox(width: 4),
                Expanded(
                  child: Text(
                    label,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(color: t.mutedForeground, fontSize: 11.5),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 3),
            Text(
              value,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(color: t.foreground, fontWeight: FontWeight.w800, fontSize: 14.5),
            ),
          ],
        ),
      ),
    );
  }
}

class _DebtCard extends ConsumerWidget {
  const _DebtCard({required this.debt, required this.f});
  final Debt debt;
  final Finance f;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final scheme = Theme.of(context).colorScheme;
    final paid = f.debtPaid(debt.id);
    final remaining = f.debtRemaining(debt);
    final progress = debt.amount > 0 ? (paid / debt.amount).clamp(0.0, 1.0) : 0.0;
    final status = f.debtStatus(debt);
    final hasPaymentError = f.debtPaymentsOf(debt.id, includeErrors: true).any((p) => p.syncError != null);
    final hasError = debt.syncError != null || hasPaymentError;
    final kindColor = debt.isLend ? AppColors.income : AppColors.expense;
    final photoCount = f.photosFor(AttachmentOwner.debt, debt.id).length; // chỉ ảnh gốc của khoản nợ

    final (statusLabel, statusColor) = hasError
        ? ('Lỗi đồng bộ', scheme.error)
        : switch (status) {
            DebtStatus.settled => ('Đã tất toán', AppColors.income),
            DebtStatus.overdue => ('Quá hạn', AppColors.expense),
            DebtStatus.dueSoon => ('Sắp đến hạn', AppColors.warning),
            DebtStatus.open => ('Đang nợ', scheme.primary),
          };

    return AppCard(
      onTap: () => context.push('/debts/detail', extra: {'id': debt.id}),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              CircleIcon(icon: debt.isLend ? 'south_west' : 'north_east', color: kindColor, size: 38),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Expanded(
                          child: Text(
                            debt.person,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 15),
                          ),
                        ),
                        const SizedBox(width: 6),
                        Container(
                          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
                          decoration: BoxDecoration(color: statusColor.withValues(alpha: 0.14), borderRadius: BorderRadius.circular(999)),
                          child: Text(
                            statusLabel,
                            style: TextStyle(color: statusColor, fontSize: 11, fontWeight: FontWeight.w700),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 2),
                    Row(
                      children: [
                        Flexible(
                          child: Text(
                            '${debt.isLend ? 'Cho vay' : 'Đi vay'}${debt.dueDate != null ? ' · Hạn ${Fmt.dateShort(debt.dueDate!)}' : ''}',
                            style: TextStyle(fontSize: 12, color: scheme.onSurfaceVariant),
                          ),
                        ),
                        if (photoCount > 0) ...[
                          const SizedBox(width: 8),
                          Icon(Icons.photo_outlined, size: 14, color: scheme.onSurfaceVariant, semanticLabel: '$photoCount ảnh'),
                          const SizedBox(width: 2),
                          Text('$photoCount', style: TextStyle(fontSize: 12, color: scheme.onSurfaceVariant)),
                        ],
                      ],
                    ),
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: 10),
          Wrap(
            spacing: 8,
            runSpacing: 4,
            alignment: WrapAlignment.spaceBetween,
            children: [
              Text(
                'Còn lại: ${f.money(remaining, debt.currencyCode)}',
                style: TextStyle(fontWeight: FontWeight.w800, fontSize: 14, color: remaining > 0 ? kindColor : AppColors.income),
              ),
              Text(
                'Đã trả ${f.money(paid, debt.currencyCode)} / ${f.money(debt.amount, debt.currencyCode)}',
                style: TextStyle(fontSize: 12, color: scheme.onSurfaceVariant),
              ),
            ],
          ),
          const SizedBox(height: 6),
          ClipRRect(
            borderRadius: BorderRadius.circular(999),
            child: LinearProgressIndicator(
              value: progress,
              minHeight: 6,
              backgroundColor: scheme.surfaceContainerHighest,
              valueColor: AlwaysStoppedAnimation(status == DebtStatus.settled ? AppColors.income : kindColor),
            ),
          ),
          if (debt.note?.isNotEmpty == true) ...[
            const SizedBox(height: 6),
            Text(
              debt.note!,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(fontSize: 12, color: scheme.onSurfaceVariant),
            ),
          ],
        ],
      ),
    );
  }
}

/// Màn hình Thêm / Sửa khoản công nợ.
class DebtEditPage extends ConsumerStatefulWidget {
  const DebtEditPage({super.key, this.id});
  final String? id;

  @override
  ConsumerState<DebtEditPage> createState() => _DebtEditPageState();
}

class _DebtEditPageState extends ConsumerState<DebtEditPage> {
  int _kind = DebtKind.lend;
  final _person = TextEditingController();
  final _amount = TextEditingController();
  final _note = TextEditingController();
  String _currency = 'VND';
  bool _linkAccount = false;
  String? _accountId;
  final _personKey = GlobalKey(), _amountKey = GlobalKey(), _accountKey = GlobalKey();
  final _personFocus = FocusNode(), _amountFocus = FocusNode();
  DateTime _occurredAt = DateTime.now();
  DateTime? _dueDate;
  bool _saving = false;
  bool _saved = false;
  bool _hasPayments = false;
  late String _initialSig;
  late String _initialFieldsSig;

  /// Ảnh khoản nợ đang chọn (theo thứ tự) và ảnh mới chọn trong lần mở form này (huỷ form → không tải lên).
  List<String> _photos = [];
  final _picked = <String>{};
  late final LocalStore _store; // giữ để dọn ảnh chưa lưu lúc đóng form (không dùng ref trong dispose)

  String _fieldsSignature() =>
      '$_kind|${_person.text}|${_amount.text}|$_currency|$_linkAccount|$_accountId|${_occurredAt.millisecondsSinceEpoch}|${_dueDate?.millisecondsSinceEpoch}|${_note.text}';
  String _signature() => '${_fieldsSignature()}|${_photos.join(',')}';

  @override
  void initState() {
    super.initState();
    final f = ref.read(financeProvider);
    _store = ref.read(storeProvider);
    _currency = f.baseCurrency;
    if (widget.id != null) {
      final raw = ref.read(storeProvider).get(E.debts, widget.id);
      if (raw != null) {
        final d = Debt(raw);
        _kind = d.kind;
        _person.text = d.person;
        _amount.text = amountText(d.amount);
        _note.text = d.note ?? '';
        _currency = d.currencyCode;
        _linkAccount = d.accountId != null;
        _accountId = d.accountId;
        _occurredAt = d.occurredAt;
        _dueDate = d.dueDate;
        _hasPayments = f.debtPaidUnits(d.id) > 0;
        _photos = [for (final a in f.photosFor(AttachmentOwner.debt, d.id)) a.fileId];
      }
    }
    _initialSig = _signature();
    _initialFieldsSig = _fieldsSignature();
    // Gõ tên / ghi chú không rebuild trang → tự tính lại trạng thái "đang sửa" để back hỏi "Bỏ thay đổi?" đúng lúc
    for (final c in [_person, _note]) {
      c.addListener(_recheckDirty);
    }
  }

  bool _wasDirty = false;
  void _recheckDirty() {
    final d = _signature() != _initialSig;
    if (d != _wasDirty && mounted) setState(() => _wasDirty = d);
  }

  @override
  void dispose() {
    _person.dispose();
    _amount.dispose();
    _personFocus.dispose();
    _amountFocus.dispose();
    _note.dispose();
    discardUnsavedPhotos(_store, _picked);
    super.dispose();
  }

  Future<void> _save() async {
    if (_saving) return;
    setState(() => _saving = true);
    try {
      final f = ref.read(financeProvider);
      final val = parseAmount(_amount.text);
      final accId = _linkAccount ? _accountId : null;
      if (_linkAccount && accId == null) {
        showToast(context, 'Vui lòng chọn tài khoản liên kết', error: true);
        revealField(_accountKey);
        return;
      }
      final err = DebtActions.validateDebt(
        f,
        existingId: widget.id,
        kind: _kind,
        person: _person.text,
        amount: val,
        currencyCode: _currency,
        accountId: accId,
        occurredAt: _occurredAt,
        dueDate: _dueDate,
      );
      if (err != null) {
        showToast(context, err, error: true);
        // Đưa người dùng tới đúng trường lỗi (FM21)
        if (err.contains('người') || err.contains('Tên')) {
          revealField(_personKey, focus: _personFocus);
        } else if (err.contains('Số tiền')) {
          revealField(_amountKey, focus: _amountFocus);
        } else if (err.contains('tài khoản') || err.contains('Tài khoản')) {
          revealField(_accountKey);
        }
        return;
      }
      final store = ref.read(storeProvider);
      // Chỉ đổi ảnh → không ghi (gửi) lại khoản nợ, chỉ ghi liên kết ảnh.
      final debtId = widget.id != null && _fieldsSignature() == _initialFieldsSig && store.get(E.debts, widget.id) != null
          ? widget.id!
          : DebtActions.saveDebt(
                  store,
                  id: widget.id,
                  kind: _kind,
                  person: _person.text,
                  amount: val,
                  currencyCode: _currency,
                  accountId: accId,
                  occurredAt: _occurredAt,
                  dueDate: _dueDate,
                  note: _note.text,
                )['id']
                as String;
      DebtPhotos.setPhotos(store, AttachmentOwner.debt, debtId, _photos);
      ref.read(syncProvider).schedule();
      Haptic.lightImpact();
      _saved = true;
      if (mounted) Navigator.of(context).pop();
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final f = ref.watch(financeProvider);
    final scheme = Theme.of(context).colorScheme;
    final currencies = f.currencies.isEmpty ? ['VND'] : f.currencies.map((c) => c.code).toList();
    if (!currencies.contains(_currency)) currencies.add(_currency);

    final matchingAccounts = f.accounts.where((a) => !a.isArchived && a.currencyCode == _currency).toList();
    if (_linkAccount && (_accountId == null || !matchingAccounts.any((a) => a.id == _accountId))) {
      _accountId = matchingAccounts.firstOrNull?.id;
    }
    final selectedAcc = _linkAccount && _accountId != null ? f.account(_accountId) : null;
    final parsedAmount = parseAmount(_amount.text);

    return PopScope(
      canPop: _saved || _signature() == _initialSig,
      onPopInvokedWithResult: (didPop, _) async {
        if (didPop) return;
        final discard = await showDialog<bool>(
          context: context,
          builder: (ctx) => AlertDialog(
            title: const Text('Bỏ thay đổi?'),
            content: const Text('Thông tin khoản công nợ chưa được lưu.'),
            actions: [
              TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Ở lại')),
              FilledButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('Bỏ thay đổi')),
            ],
          ),
        );
        if (discard == true && mounted) {
          setState(() => _saved = true);
          WidgetsBinding.instance.addPostFrameCallback((_) {
            if (mounted) Navigator.of(context).pop();
          });
        }
      },
      child: Scaffold(
        appBar: AppBar(title: Text(widget.id == null ? 'Thêm khoản công nợ' : 'Sửa khoản công nợ')),
        bottomNavigationBar: KeyboardAvoidBottomBar(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(16, 8, 16, 12),
            child: FilledButton.icon(
              style: FilledButton.styleFrom(
                minimumSize: const Size.fromHeight(FormTokens.ctaHeight),
                shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(FormTokens.radius)),
              ),
              onPressed: _saving ? null : _save,
              icon: _saving ? const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2)) : const Icon(Icons.check_rounded),
              label: Text(widget.id == null ? 'Lưu khoản công nợ' : 'Cập nhật'),
            ),
          ),
        ),
        body: ListView(
          padding: const EdgeInsets.fromLTRB(16, 8, 16, 32),
          children: [
            if (_hasPayments)
              Padding(
                padding: const EdgeInsets.only(bottom: 12),
                child: AppCard(
                  color: scheme.secondaryContainer.withValues(alpha: 0.6),
                  child: Row(
                    children: [
                      Icon(Icons.info_outline_rounded, color: scheme.onSecondaryContainer, size: 20),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Text(
                          'Khoản nợ đã có thanh toán nên hướng nợ, tiền tệ và tài khoản gốc được khoá để bảo toàn số dư.',
                          style: TextStyle(fontSize: 12.5, color: scheme.onSecondaryContainer),
                        ),
                      ),
                    ],
                  ),
                ),
              ),

            // Chọn hướng nợ
            SegmentedButton<int>(
              segments: const [
                ButtonSegment(value: DebtKind.lend, icon: Icon(Icons.south_west_rounded, size: 18), label: Text('Cho vay (Phải thu)')),
                ButtonSegment(value: DebtKind.borrow, icon: Icon(Icons.north_east_rounded, size: 18), label: Text('Đi vay (Phải trả)')),
              ],
              selected: {_kind},
              onSelectionChanged: _hasPayments ? null : (s) => setState(() => _kind = s.first),
            ),
            const SizedBox(height: FormTokens.fieldGap),

            // Người liên quan
            TextField(
              key: _personKey,
              controller: _person,
              focusNode: _personFocus,
              textInputAction: TextInputAction.next,
              textCapitalization: TextCapitalization.words,
              decoration: InputDecoration(
                labelText: _kind == DebtKind.lend ? 'Người vay' : 'Người cho vay',
                hintText: 'Nhập tên người liên quan',
                prefixIcon: const Icon(Icons.person_outline_rounded),
              ),
            ),
            const SizedBox(height: FormTokens.fieldGap),

            // Số tiền + Loại tiền
            FieldPair(
              flex: (3, 2),
              first: TextField(
                key: _amountKey,
                controller: _amount,
                focusNode: _amountFocus,
                keyboardType: const TextInputType.numberWithOptions(decimal: true),
                onChanged: (_) => setState(() {}),
                decoration: const InputDecoration(labelText: 'Số tiền gốc', hintText: '0', prefixIcon: Icon(Icons.payments_outlined)),
              ),
              second: DropdownButtonFormField<String>(
                initialValue: _currency,
                decoration: const InputDecoration(labelText: 'Tiền tệ'),
                items: [for (final c in currencies) DropdownMenuItem(value: c, child: Text(c))],
                onChanged: _hasPayments
                    ? null
                    : (v) {
                        if (v == null) return;
                        setState(() {
                          _currency = v;
                          _accountId = null;
                        });
                      },
              ),
            ),
            const SizedBox(height: FormTokens.sectionGap),

            // Phương thức: Chỉ theo dõi vs Liên kết tài khoản
            const Text('Ảnh hưởng số dư tài khoản', style: TextStyle(fontWeight: FontWeight.w700)),
            const SizedBox(height: 8),
            SegmentedButton<bool>(
              segments: const [
                ButtonSegment(value: false, icon: Icon(Icons.visibility_outlined, size: 18), label: Text('Chỉ theo dõi')),
                ButtonSegment(value: true, icon: Icon(Icons.account_balance_wallet_outlined, size: 18), label: Text('Liên kết tài khoản')),
              ],
              selected: {_linkAccount},
              onSelectionChanged: _hasPayments
                  ? null
                  : (s) => setState(() {
                      _linkAccount = s.first;
                      if (_linkAccount && _accountId == null) {
                        _accountId = matchingAccounts.firstOrNull?.id;
                      }
                    }),
            ),
            const SizedBox(height: 8),

            SizedBox(key: _accountKey), // mốc cuộn tới khi lỗi tài khoản liên kết
            if (!_linkAccount)
              Text(
                'Không cộng/trừ số dư tài khoản (phù hợp ghi nhận khoản nợ cũ đã giao nhận tiền trước đó).',
                style: TextStyle(fontSize: 12.5, color: scheme.onSurfaceVariant),
              )
            else ...[
              if (matchingAccounts.isEmpty)
                AppCard(
                  color: scheme.errorContainer.withValues(alpha: 0.6),
                  child: Text(
                    'Chưa có tài khoản nào dùng tiền tệ $_currency. Hãy tạo tài khoản $_currency hoặc chọn "Chỉ theo dõi".',
                    style: TextStyle(color: scheme.onErrorContainer, fontSize: 12.5),
                  ),
                )
              else ...[
                DropdownButtonFormField<String>(
                  initialValue: _accountId,
                  decoration: const InputDecoration(labelText: 'Tài khoản liên kết', prefixIcon: Icon(Icons.account_balance_rounded)),
                  items: [for (final a in matchingAccounts) DropdownMenuItem(value: a.id, child: Text('${a.name} (${f.money(f.balance(a), a.currencyCode)})'))],
                  onChanged: _hasPayments ? null : (v) => setState(() => _accountId = v),
                ),
                if (selectedAcc != null && parsedAmount > 0 && widget.id == null) ...[
                  const SizedBox(height: 8),
                  _BalanceImpactPreview(
                    accountName: selectedAcc.name,
                    currencyCode: selectedAcc.currencyCode,
                    before: f.balance(selectedAcc),
                    delta: _kind == DebtKind.lend ? -parsedAmount : parsedAmount,
                    f: f,
                  ),
                ],
              ],
            ],

            const SizedBox(height: FormTokens.sectionGap),

            // Ngày phát sinh & Hạn trả
            Row(
              children: [
                Expanded(
                  child: OutlinedButton.icon(
                    onPressed: () async {
                      final d = await showModernDatePicker(context, initial: _occurredAt, title: 'Ngày phát sinh');
                      if (d != null && mounted) {
                        setState(() => _occurredAt = DateTime(d.year, d.month, d.day, _occurredAt.hour, _occurredAt.minute));
                      }
                    },
                    icon: const Icon(Icons.calendar_today_rounded, size: 17),
                    label: Text('Ngày: ${Fmt.dateShort(_occurredAt)}'),
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: OutlinedButton.icon(
                    onPressed: () async {
                      final d = await showModernDatePicker(context, initial: _dueDate ?? _occurredAt.add(const Duration(days: 7)), title: 'Hạn trả');
                      if (d != null && mounted) setState(() => _dueDate = d);
                    },
                    icon: const Icon(Icons.event_available_rounded, size: 17),
                    label: Text(_dueDate == null ? 'Hạn trả (tuỳ chọn)' : 'Hạn: ${Fmt.dateShort(_dueDate!)}'),
                  ),
                ),
              ],
            ),
            if (_dueDate != null)
              Align(
                alignment: Alignment.centerRight,
                child: TextButton(onPressed: () => setState(() => _dueDate = null), child: const Text('Bỏ hạn trả')),
              ),
            const SizedBox(height: FormTokens.fieldGap),

            // Ghi chú
            TextField(
              controller: _note,
              maxLines: 3,
              minLines: 1,
              textCapitalization: TextCapitalization.sentences,
              decoration: const InputDecoration(labelText: 'Ghi chú', hintText: 'Lý do vay, thoả thuận...', prefixIcon: Icon(Icons.edit_note_rounded)),
            ),
            const SizedBox(height: FormTokens.sectionGap),
            DebtPhotoField(
              title: 'Ảnh khoản nợ',
              fileIds: _photos,
              onChanged: (ids) => setState(() {
                _picked.addAll(ids.where((id) => !_photos.contains(id)));
                _photos = ids;
              }),
            ),
          ],
        ),
      ),
    );
  }
}

class _BalanceImpactPreview extends StatelessWidget {
  const _BalanceImpactPreview({required this.accountName, required this.currencyCode, required this.before, required this.delta, required this.f});

  final String accountName;
  final String currencyCode;
  final double before;
  final double delta;
  final Finance f;

  @override
  Widget build(BuildContext context) {
    final after = before + delta;
    final positive = delta >= 0;
    final color = positive ? AppColors.income : AppColors.expense;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.10),
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: color.withValues(alpha: 0.35)),
      ),
      child: Row(
        children: [
          Icon(positive ? Icons.trending_up_rounded : Icons.trending_down_rounded, color: color, size: 20),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              'Số dư "$accountName" sẽ ${positive ? 'tăng' : 'giảm'} ${f.money(delta.abs(), currencyCode)} '
              '(${f.money(before, currencyCode)} → ${f.money(after, currencyCode)})',
              style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w600, color: color),
            ),
          ),
        ],
      ),
    );
  }
}

/// Màn hình Chi tiết khoản công nợ & Lịch sử thu/trả.
class DebtDetailPage extends ConsumerWidget {
  const DebtDetailPage({super.key, required this.id});
  final String id;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final f = ref.watch(financeProvider);
    final store = ref.watchTables(const [E.debts, E.debtPayments, E.accounts]);
    final raw = store.get(E.debts, id);
    if (raw == null) {
      return Scaffold(
        appBar: AppBar(title: const Text('Chi tiết công nợ')),
        body: const EmptyState(icon: Icons.handshake_outlined, title: 'Khoản công nợ không còn tồn tại'),
      );
    }

    final debt = Debt(raw);
    final scheme = Theme.of(context).colorScheme;
    final paid = f.debtPaid(debt.id);
    final remaining = f.debtRemaining(debt);
    final progress = debt.amount > 0 ? (paid / debt.amount).clamp(0.0, 1.0) : 0.0;
    final status = f.debtStatus(debt);
    final payments = f.debtPaymentsOf(debt.id, includeErrors: true);
    final kindColor = debt.isLend ? AppColors.income : AppColors.expense;
    final originAcc = debt.accountId == null ? null : f.account(debt.accountId);
    final originLabel = debt.accountId == null
        ? 'Chỉ theo dõi (không liên kết tài khoản)'
        : (originAcc == null ? 'Tài khoản đã xoá' : '${originAcc.name}${originAcc.isArchived ? ' (đã lưu trữ)' : ''}');

    return Scaffold(
      appBar: AppBar(
        title: Text(debt.person),
        actions: [
          IconButton(
            tooltip: 'Sửa khoản nợ',
            icon: const Icon(Icons.edit_outlined),
            onPressed: () => context.push('/debts/edit', extra: {'id': debt.id}),
          ),
          IconButton(
            tooltip: 'Xoá khoản nợ',
            icon: Icon(Icons.delete_outline_rounded, color: scheme.error),
            onPressed: () => _confirmDeleteDebt(context, ref, debt, payments.length),
          ),
        ],
      ),
      bottomNavigationBar: remaining > 0 && debt.syncError == null
          ? SafeArea(
              child: Padding(
                padding: const EdgeInsets.fromLTRB(16, 8, 16, 12),
                child: FilledButton.icon(
                  onPressed: () => _openPaymentSheet(context, ref, debt),
                  icon: Icon(debt.isLend ? Icons.south_west_rounded : Icons.north_east_rounded),
                  label: Text(debt.isLend ? 'Thu nợ' : 'Trả nợ'),
                ),
              ),
            )
          : null,
      body: ListView(
        padding: const EdgeInsets.fromLTRB(16, 8, 16, 100),
        children: [
          if (debt.syncError != null) ...[
            AppCard(
              color: scheme.errorContainer,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Icon(Icons.error_outline_rounded, color: scheme.error),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Text(
                          DebtActions.describeSyncError(debt.syncError!),
                          style: TextStyle(color: scheme.onErrorContainer, fontWeight: FontWeight.w600, fontSize: 13),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 8),
                  Row(
                    mainAxisAlignment: MainAxisAlignment.end,
                    children: [
                      TextButton(
                        onPressed: () {
                          DebtActions.deleteDebt(ref.read(storeProvider), debt.id);
                          Navigator.of(context).pop();
                        },
                        child: Text('Xoá bản ghi lỗi', style: TextStyle(color: scheme.error)),
                      ),
                      const SizedBox(width: 8),
                      FilledButton(
                        onPressed: () => context.push('/debts/edit', extra: {'id': debt.id}),
                        child: const Text('Sửa lại'),
                      ),
                    ],
                  ),
                ],
              ),
            ),
            const SizedBox(height: 12),
          ],

          // Thẻ chi tiết tổng quan
          AppCard(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    CircleIcon(icon: debt.isLend ? 'south_west' : 'north_east', color: kindColor, size: 42),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            debt.isLend ? 'Cho vay (Phải thu)' : 'Đi vay (Phải trả)',
                            style: TextStyle(color: kindColor, fontWeight: FontWeight.w700, fontSize: 13),
                          ),
                          Text(f.money(remaining, debt.currencyCode), style: const TextStyle(fontSize: 24, fontWeight: FontWeight.w800)),
                          Text('Còn lại trên gốc ${f.money(debt.amount, debt.currencyCode)}', style: TextStyle(fontSize: 12, color: scheme.onSurfaceVariant)),
                        ],
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 12),
                ClipRRect(
                  borderRadius: BorderRadius.circular(999),
                  child: LinearProgressIndicator(
                    value: progress,
                    minHeight: 8,
                    backgroundColor: scheme.surfaceContainerHighest,
                    valueColor: AlwaysStoppedAnimation(status == DebtStatus.settled ? AppColors.income : kindColor),
                  ),
                ),
                const SizedBox(height: 12),
                _DetailRow(label: 'Đã thanh toán', value: f.money(paid, debt.currencyCode)),
                _DetailRow(label: 'Ngày phát sinh', value: Fmt.date(debt.occurredAt)),
                _DetailRow(label: 'Hạn trả', value: debt.dueDate == null ? 'Không đặt hạn' : Fmt.date(debt.dueDate!)),
                _DetailRow(label: 'Tài khoản gốc', value: originLabel),
                if (debt.note?.isNotEmpty == true) _DetailRow(label: 'Ghi chú', value: debt.note!),
                const Divider(height: 20),
                DebtPhotoStrip(ownerType: AttachmentOwner.debt, ownerId: debt.id, title: 'Ảnh khoản nợ'),
              ],
            ),
          ),
          const SizedBox(height: 16),

          SectionTitle('Lịch sử thanh toán (${payments.length})'),
          if (payments.isEmpty)
            const Padding(
              padding: EdgeInsets.symmetric(vertical: 16),
              child: EmptyState(
                icon: Icons.receipt_long_outlined,
                title: 'Chưa có lần thanh toán nào',
                subtitle: 'Bấm nút bên dưới để ghi nhận thu nợ hoặc trả nợ.',
              ),
            )
          else
            for (final p in payments)
              Padding(
                padding: const EdgeInsets.only(bottom: 8),
                child: _PaymentTile(debt: debt, payment: p, f: f),
              ),
        ],
      ),
    );
  }

  Future<void> _confirmDeleteDebt(BuildContext context, WidgetRef ref, Debt debt, int paymentCount) async {
    final confirm = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Xoá khoản công nợ?'),
        content: Text(
          paymentCount > 0
              ? 'Khoản nợ này có $paymentCount lần thanh toán. Xoá sẽ xoá cả lịch sử thanh toán và hoàn lại ảnh hưởng lên số dư tài khoản liên kết.'
              : 'Xoá khoản công nợ với ${debt.person}${debt.accountId != null ? ' sẽ hoàn lại số dư tài khoản liên kết' : ''}.',
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Huỷ')),
          FilledButton(
            style: FilledButton.styleFrom(backgroundColor: Theme.of(context).colorScheme.error),
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('Xoá'),
          ),
        ],
      ),
    );
    if (confirm == true) {
      DebtActions.deleteDebt(ref.read(storeProvider), debt.id);
      if (context.mounted) Navigator.of(context).pop();
    }
  }

  void _openPaymentSheet(BuildContext context, WidgetRef ref, Debt debt, {DebtPayment? existing}) {
    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      useSafeArea: true,
      sheetAnimationStyle: kSheetAnim,
      builder: (_) => _DebtPaymentSheet(debt: debt, existing: existing),
    );
  }
}

class _DetailRow extends StatelessWidget {
  const _DetailRow({required this.label, required this.value});
  final String label;
  final String value;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 4),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SizedBox(
            width: 112,
            child: Text(label, style: TextStyle(fontSize: 12.5, color: Theme.of(context).colorScheme.onSurfaceVariant)),
          ),
          Expanded(
            child: Text(value, style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w600)),
          ),
        ],
      ),
    );
  }
}

class _PaymentTile extends ConsumerWidget {
  const _PaymentTile({required this.debt, required this.payment, required this.f});
  final Debt debt;
  final DebtPayment payment;
  final Finance f;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final scheme = Theme.of(context).colorScheme;
    final acc = payment.accountId == null ? null : f.account(payment.accountId);
    final accLabel = payment.accountId == null ? 'Không liên kết tài khoản' : (acc?.name ?? 'Tài khoản đã xoá');
    final isErr = payment.syncError != null;

    return AppCard(
      color: isErr ? scheme.errorContainer.withValues(alpha: 0.65) : null,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(
                isErr ? Icons.sync_problem_rounded : (debt.isLend ? Icons.south_west_rounded : Icons.north_east_rounded),
                color: isErr ? scheme.error : (debt.isLend ? AppColors.income : AppColors.expense),
                size: 20,
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      '${debt.isLend ? 'Thu nợ' : 'Trả nợ'} · ${f.money(payment.amount, debt.currencyCode)}',
                      style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 14),
                    ),
                    Text('${Fmt.dateTime(payment.occurredAt)} · $accLabel', style: TextStyle(fontSize: 12, color: scheme.onSurfaceVariant)),
                    if (payment.note?.isNotEmpty == true) Text(payment.note!, style: TextStyle(fontSize: 12, color: scheme.onSurfaceVariant)),
                  ],
                ),
              ),
              IconButton(
                tooltip: 'Sửa thanh toán',
                icon: const Icon(Icons.edit_outlined, size: 19),
                onPressed: () {
                  showModalBottomSheet<void>(
                    context: context,
                    isScrollControlled: true,
                    showDragHandle: true,
                    useSafeArea: true,
                    sheetAnimationStyle: kSheetAnim,
                    builder: (_) => _DebtPaymentSheet(debt: debt, existing: payment),
                  );
                },
              ),
              IconButton(
                tooltip: 'Xoá / Đảo thanh toán',
                icon: Icon(Icons.delete_outline_rounded, size: 19, color: scheme.error),
                onPressed: () async {
                  final ok = await showDialog<bool>(
                    context: context,
                    builder: (ctx) => AlertDialog(
                      title: const Text('Xoá lần thanh toán này?'),
                      content: Text(
                        isErr
                            ? 'Bản ghi bị máy chủ từ chối sẽ được xoá khỏi máy.'
                            : 'Dư nợ sẽ tăng lại ${f.money(payment.amount, debt.currencyCode)}${payment.accountId != null ? ' và số dư tài khoản "$accLabel" sẽ được hoàn lại tương ứng' : ''}.',
                      ),
                      actions: [
                        TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Huỷ')),
                        FilledButton(
                          style: FilledButton.styleFrom(backgroundColor: scheme.error),
                          onPressed: () => Navigator.pop(ctx, true),
                          child: const Text('Xoá'),
                        ),
                      ],
                    ),
                  );
                  if (ok == true) {
                    DebtActions.deletePayment(ref.read(storeProvider), payment.id);
                  }
                },
              ),
            ],
          ),
          if (isErr) ...[
            const SizedBox(height: 6),
            Text(
              DebtActions.describeSyncError(payment.syncError!),
              style: TextStyle(fontSize: 12, color: scheme.error, fontWeight: FontWeight.w600),
            ),
          ],
          const SizedBox(height: 6),
          DebtPhotoStrip(ownerType: AttachmentOwner.debtPayment, ownerId: payment.id, title: 'Ảnh thanh toán', paymentSaved: !isErr),
        ],
      ),
    );
  }
}

class _DebtPaymentSheet extends ConsumerStatefulWidget {
  const _DebtPaymentSheet({required this.debt, this.existing});
  final Debt debt;
  final DebtPayment? existing;

  @override
  ConsumerState<_DebtPaymentSheet> createState() => _DebtPaymentSheetState();
}

class _DebtPaymentSheetState extends ConsumerState<_DebtPaymentSheet> {
  final _amount = TextEditingController();
  final _note = TextEditingController();
  bool _linkAccount = true;
  String? _accountId;
  DateTime _occurredAt = DateTime.now();
  bool _saving = false;
  List<String> _photos = [];
  final _picked = <String>{};
  late final LocalStore _store; // giữ để dọn ảnh chưa lưu lúc đóng form (không dùng ref trong dispose)
  String? _initialFieldsSig;

  String _fieldsSignature() => [_amount.text, _note.text, _linkAccount, _accountId, _occurredAt].join('|');

  @override
  void initState() {
    super.initState();
    final f = ref.read(financeProvider);
    _store = ref.read(storeProvider);
    final ex = widget.existing;
    if (ex != null) {
      _amount.text = amountText(ex.amount);
      _note.text = ex.note ?? '';
      _linkAccount = ex.accountId != null;
      _accountId = ex.accountId;
      _occurredAt = ex.occurredAt;
      _photos = [for (final a in f.photosFor(AttachmentOwner.debtPayment, ex.id)) a.fileId];
      _initialFieldsSig = _fieldsSignature();
    } else {
      final remain = f.debtRemaining(widget.debt);
      _amount.text = amountText(remain);
      _linkAccount = widget.debt.accountId != null;
      _accountId = widget.debt.accountId;
    }
  }

  @override
  void dispose() {
    _amount.dispose();
    _note.dispose();
    discardUnsavedPhotos(_store, _picked);
    super.dispose();
  }

  Future<void> _save() async {
    if (_saving) return;
    setState(() => _saving = true);
    try {
      final f = ref.read(financeProvider);
      final store = ref.read(storeProvider);
      final ex = widget.existing;
      // Sửa lần thu / trả mà chỉ đổi ảnh → chỉ ghi liên kết ảnh, KHÔNG ghi / gửi lại thanh toán (khoá tiền giữ nguyên).
      if (ex != null && _fieldsSignature() == _initialFieldsSig && store.get(E.debtPayments, ex.id) != null) {
        DebtPhotos.setPhotos(store, AttachmentOwner.debtPayment, ex.id, _photos);
        ref.read(syncProvider).schedule();
        Haptic.lightImpact();
        if (mounted) Navigator.of(context).pop();
        return;
      }
      final val = parseAmount(_amount.text);
      final accId = _linkAccount ? _accountId : null;
      if (_linkAccount && accId == null) {
        showToast(context, 'Vui lòng chọn tài khoản nhận/trả', error: true);
        return;
      }
      final err = DebtActions.validatePayment(
        f,
        debt: widget.debt,
        existingPaymentId: widget.existing?.id,
        amount: val,
        accountId: accId,
        occurredAt: _occurredAt,
      );
      if (err != null) {
        showToast(context, err, error: true);
        return;
      }
      final saved = DebtActions.savePayment(
        store,
        id: widget.existing?.id,
        debtId: widget.debt.id,
        amount: val,
        accountId: accId,
        occurredAt: _occurredAt,
        note: _note.text,
      );
      // Ảnh gắn với CHÍNH lần thanh toán này (chủ = id thanh toán). Lưu trên máy xong là đóng form, tải lên chạy nền.
      DebtPhotos.setPhotos(store, AttachmentOwner.debtPayment, saved['id'] as String, _photos);
      ref.read(syncProvider).schedule();
      Haptic.lightImpact();
      if (mounted) Navigator.of(context).pop();
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final f = ref.watch(financeProvider);
    final remain = widget.existing == null
        ? f.debtRemaining(widget.debt)
        : f.debtRemaining(widget.debt) + (widget.existing!.syncError == null ? widget.existing!.amount : 0);
    final matchingAccounts = f.accounts.where((a) => !a.isArchived && a.currencyCode == widget.debt.currencyCode).toList();
    if (_linkAccount && (_accountId == null || !matchingAccounts.any((a) => a.id == _accountId))) {
      _accountId = matchingAccounts.firstOrNull?.id;
    }
    final selectedAcc = _linkAccount && _accountId != null ? f.account(_accountId) : null;
    final val = parseAmount(_amount.text);

    return FormSheetBody(
      dirty: () => [_amount.text, _note.text, _linkAccount, _accountId, _occurredAt, _photos.join(',')].join('|'),
      listen: [_amount, _note],
      dirtyMessage: 'Khoản trả chưa được lưu.',
      padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
      action: FilledButton.icon(
        style: FilledButton.styleFrom(
          minimumSize: const Size.fromHeight(FormTokens.ctaHeight),
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(FormTokens.radius)),
        ),
        onPressed: _saving ? null : _save,
        icon: _saving ? const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2)) : const Icon(Icons.check_rounded),
        label: Text(widget.debt.isLend ? 'Xác nhận thu nợ' : 'Xác nhận trả nợ'),
      ),
      children: [
        Text(
          widget.existing == null ? (widget.debt.isLend ? 'Ghi nhận thu nợ' : 'Ghi nhận trả nợ') : 'Sửa lần thanh toán',
          style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w800),
        ),
        const SizedBox(height: FormTokens.fieldGap),
        TextField(
          controller: _amount,
          keyboardType: const TextInputType.numberWithOptions(decimal: true),
          onChanged: (_) => setState(() {}),
          decoration: InputDecoration(
            labelText: 'Số tiền (${widget.debt.currencyCode})',
            helperText: 'Dư nợ tối đa: ${f.money(remain, widget.debt.currencyCode)}',
            prefixIcon: const Icon(Icons.payments_outlined),
          ),
        ),
        const SizedBox(height: 8),
        Wrap(
          spacing: 8,
          children: [
            ActionChip(
              label: Text('Trả hết (${f.money(remain, widget.debt.currencyCode)})'),
              onPressed: () => setState(() => _amount.text = amountText(remain)),
            ),
            if (remain >= 2) ActionChip(label: const Text('50%'), onPressed: () => setState(() => _amount.text = amountText((remain / 2).floorToDouble()))),
          ],
        ),
        const SizedBox(height: 12),
        SegmentedButton<bool>(
          segments: const [
            ButtonSegment(value: false, label: Text('Không liên kết')),
            ButtonSegment(value: true, label: Text('Liên kết tài khoản')),
          ],
          selected: {_linkAccount},
          onSelectionChanged: (s) => setState(() {
            _linkAccount = s.first;
            if (_linkAccount && _accountId == null) _accountId = matchingAccounts.firstOrNull?.id;
          }),
        ),
        if (_linkAccount && matchingAccounts.isNotEmpty) ...[
          const SizedBox(height: 10),
          DropdownButtonFormField<String>(
            initialValue: _accountId,
            decoration: InputDecoration(
              labelText: widget.debt.isLend ? 'Tài khoản nhận tiền' : 'Tài khoản trả tiền',
              prefixIcon: const Icon(Icons.account_balance_rounded),
            ),
            items: [for (final a in matchingAccounts) DropdownMenuItem(value: a.id, child: Text('${a.name} (${f.money(f.balance(a), a.currencyCode)})'))],
            onChanged: (v) => setState(() => _accountId = v),
          ),
          if (selectedAcc != null && val > 0 && widget.existing == null) ...[
            const SizedBox(height: 8),
            _BalanceImpactPreview(
              accountName: selectedAcc.name,
              currencyCode: selectedAcc.currencyCode,
              before: f.balance(selectedAcc),
              delta: widget.debt.isLend ? val : -val,
              f: f,
            ),
          ],
        ],
        const SizedBox(height: 10),
        OutlinedButton.icon(
          onPressed: () async {
            final d = await showModernDatePicker(context, initial: _occurredAt, title: 'Ngày thanh toán');
            if (d != null && mounted) {
              setState(() => _occurredAt = DateTime(d.year, d.month, d.day, _occurredAt.hour, _occurredAt.minute));
            }
          },
          icon: const Icon(Icons.calendar_today_rounded, size: 17),
          label: Text('Ngày thanh toán: ${Fmt.dateShort(_occurredAt)}'),
        ),
        const SizedBox(height: FormTokens.fieldGap),
        TextField(
          controller: _note,
          textCapitalization: TextCapitalization.sentences,
          decoration: const InputDecoration(labelText: 'Ghi chú', prefixIcon: Icon(Icons.edit_note_rounded)),
        ),
        const SizedBox(height: FormTokens.fieldGap),
        DebtPhotoField(
          title: 'Ảnh thanh toán',
          fileIds: _photos,
          onChanged: (ids) => setState(() {
            _picked.addAll(ids.where((id) => !_photos.contains(id)));
            _photos = ids;
          }),
        ),
      ],
    );
  }
}
