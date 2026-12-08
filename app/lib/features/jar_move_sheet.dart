import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../core/format.dart';
import '../core/motion.dart';
import '../core/theme.dart';
import '../core/ui.dart';
import '../data/jar_ledger.dart';
import '../data/local_store.dart';
import '../data/models.dart';
import '../data/savings_goals.dart';
import '../providers.dart';
import 'common.dart';
import 'registry.dart';

/// Bảng theo dõi của màn hũ (sheet nạp / rút cập nhật theo các bảng này).
const jarMoveTables = [E.savingsJars, E.jarTransactions, E.accounts, E.currencies, E.appSettings];

const _hidden = '••••••';

/// Ẩn số tiền (cài đặt "Ẩn số tiền" dùng chung với trang chủ / thống kê).
bool jarHideMoney(LocalStore store) => HomeLayout.of(store).hideMoney;

/// Mở sheet nạp / rút (hoặc sửa một lần nạp / rút khi có [editId]). Trả true khi đã ghi.
Future<bool> showJarMoveSheet(BuildContext context, {required String jarId, required bool deposit, String? editId}) async {
  final r = await showModalBottomSheet<bool>(
    sheetAnimationStyle: kSheetAnim,
    context: context,
    isScrollControlled: true,
    builder: (_) => JarMoveSheet(jarId: jarId, deposit: deposit, editId: editId),
  );
  return r == true;
}

/// Sheet nạp / rút hũ: số dư hiện tại (reactive), số tiền, nút 25/50/75% + Rút tất cả, tài khoản cùng tiền tệ, xem trước số dư sau,
/// lỗi hiện ngay trong sheet (không đóng sheet khi lỗi). Số dư đổi do đồng bộ → giới hạn cập nhật ngay, bản nháp giữ nguyên.
/// Ghi qua [JarLedger] (đọc lại sổ lúc lưu, khoá submit, Id cố định theo lần mở sheet).
class JarMoveSheet extends ConsumerStatefulWidget {
  const JarMoveSheet({super.key, required this.jarId, required this.deposit, this.editId});
  final String jarId;
  final bool deposit;
  final String? editId;

  @override
  ConsumerState<JarMoveSheet> createState() => _JarMoveSheetState();
}

class _JarMoveSheetState extends ConsumerState<JarMoveSheet> {
  late final LocalStore store = ref.read(storeProvider);
  late final int epoch = store.epoch;
  late final String recordId = widget.editId ?? GoalActions.idFor(GoalActions.newOperationId(), 'move');
  final amount = TextEditingController();
  final note = TextEditingController();
  String? accountId;
  String? submitError;
  bool submitting = false;
  BigInt? openedBalance;

  @override
  void initState() {
    super.initState();
    final jar = store.get(E.savingsJars, widget.jarId);
    final code = jar == null ? null : Jar(jar).currencyCode;
    final edit = widget.editId == null ? null : store.get(E.jarTransactions, widget.editId!);
    if (edit != null) {
      final t = JarTxn(edit);
      final u = JarLedger.units(edit['amount']) ?? BigInt.zero;
      amount.text = JarLedger.textOf(u.abs(), JarLedger.decimalsOf(store, code ?? 'VND'));
      note.text = t.note ?? '';
      accountId = t.accountId;
    } else {
      accountId = store.all(E.accounts).map(Account.new).where((a) => !a.isArchived && a.currencyCode == code).firstOrNull?.id;
    }
    openedBalance = JarLedger.balanceUnits(store, widget.jarId, except: widget.editId);
    amount.addListener(_onDraft);
  }

  void _onDraft() {
    if (submitError != null) submitError = null;
    setState(() {});
  }

  @override
  void dispose() {
    amount.dispose();
    note.dispose();
    super.dispose();
  }

  bool get isDeposit {
    if (widget.editId == null) return widget.deposit;
    final e = store.getAny(E.jarTransactions, widget.editId!);
    return (JarLedger.units(e?['amount']) ?? BigInt.zero) >= BigInt.zero;
  }

  Object? _draftAmount() => amount.text.trim().isEmpty ? null : parseAmount(amount.text);

  void _submit() {
    if (submitting) return; // khoá đồng bộ: chạm 2 lần trong cùng khung hình
    submitting = true;
    final v = _draftAmount();
    final err = widget.editId != null
        ? JarLedger.edit(store, widget.editId!, amount: v, accountId: accountId, note: note.text, epoch: epoch)
        : JarLedger.move(store, id: recordId, jarId: widget.jarId, deposit: widget.deposit, amount: v, accountId: accountId, note: note.text, epoch: epoch);
    if (err != null) {
      submitting = false;
      Haptic.selectionClick();
      setState(() => submitError = err);
      return;
    }
    Haptic.mediumImpact();
    Navigator.pop(context, true);
  }

  @override
  Widget build(BuildContext context) {
    final store = ref.watchTables(jarMoveTables);
    final f = ref.watch(financeProvider);
    final scheme = Theme.of(context).colorScheme;
    final jarRec = store.get(E.savingsJars, widget.jarId);
    if (jarRec == null || epoch != store.epoch) {
      return const FormSheetBody(
        children: [Padding(padding: EdgeInsets.all(24), child: Text('Hũ không còn tồn tại'))],
      );
    }
    final jar = Jar(jarRec);
    final hide = jarHideMoney(store);
    final decimals = JarLedger.decimalsOf(store, jar.currencyCode);
    final deposit = isDeposit;
    final editing = widget.editId != null;
    // Số dư khả dụng LÚC NÀY (không tính bản ghi đang sửa) — đổi ngay khi thiết bị khác rút / đồng bộ xong.
    final bal = JarLedger.balanceUnits(store, widget.jarId, except: widget.editId);
    final changed = openedBalance != null && bal != openedBalance;
    String money(BigInt u) => hide ? _hidden : f.money(JarLedger.toDouble(u), jar.currencyCode);
    final draft = _draftAmount();
    final u = draft == null ? null : JarLedger.units(draft);
    final liveError = draft == null
        ? null
        : (editing
              ? JarLedger.checkAmount(draft, decimals: decimals, currency: jar.currencyCode) ??
                    (!deposit && u != null && u > bal ? 'Vượt số dư — hũ chỉ còn ${money(bal)}' : null) ??
                    (deposit && u != null && bal + u < BigInt.zero ? 'Không sửa được: hũ sẽ âm' : null)
              : JarLedger.checkMove(store, jarId: widget.jarId, deposit: deposit, amount: draft, accountId: accountId, id: recordId));
    final error = submitError ?? liveError;
    final after = u == null ? null : (deposit ? bal + u : bal - u);
    final acc = f.account(accountId);
    final accounts = f.accounts.where((a) => !a.isArchived && a.currencyCode == jar.currencyCode).toList();
    final canWithdraw = deposit || bal > BigInt.zero;

    Widget pct(String label, int p) => ActionChip(
      label: Text(label),
      onPressed: bal <= BigInt.zero
          ? null
          : () {
              Haptic.selectionClick();
              amount.text = JarLedger.textOf(JarLedger.portion(bal, decimals, p), decimals);
              amount.selection = TextSelection.collapsed(offset: amount.text.length);
            },
    );

    return FormSheetBody(
      padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
      action: FilledButton(
        onPressed: submitting || draft == null || liveError != null || !canWithdraw ? null : _submit,
        child: Text(editing ? 'Lưu thay đổi' : (deposit ? 'Nạp vào hũ' : 'Rút về tài khoản')),
      ),
      children: [
        Text(
          editing ? (deposit ? 'Sửa lần nạp' : 'Sửa lần rút') : (deposit ? 'Nạp vào hũ' : 'Rút từ hũ'),
          style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w700),
        ),
        const SizedBox(height: 4),
        Wrap(
          spacing: 6,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            Text('Số dư hiện tại', style: TextStyle(fontSize: 12.5, color: scheme.onSurfaceVariant)),
            Text(
              money(bal),
              key: const ValueKey('jar-move-balance'),
              style: TextStyle(fontWeight: FontWeight.w800, color: bal < BigInt.zero ? AppColors.expense : null),
            ),
          ],
        ),
        AnimatedSize(
          duration: const Duration(milliseconds: 220),
          curve: Curves.easeOutCubic,
          child: changed
              ? Padding(
                  padding: const EdgeInsets.only(top: 4),
                  child: Text(
                    'Số dư vừa thay đổi (đồng bộ / thiết bị khác) — giới hạn đã cập nhật, số bạn nhập được giữ nguyên.',
                    style: TextStyle(fontSize: 12, color: scheme.primary),
                  ),
                )
              : const SizedBox(width: double.infinity),
        ),
        if (!canWithdraw)
          Padding(
            padding: const EdgeInsets.only(top: 6),
            child: Text(
              bal < BigInt.zero ? 'Hũ đang âm — tạm khoá rút, chỉ có thể nạp bù.' : 'Hũ đã hết tiền — nạp thêm trước khi rút.',
              style: const TextStyle(fontSize: 12.5, color: AppColors.expense, fontWeight: FontWeight.w600),
            ),
          ),
        const SizedBox(height: 10),
        AmountField(controller: amount, autofocus: true, label: 'Số tiền', suffix: f.currency(jar.currencyCode)?.symbol ?? jar.currencyCode),
        if (!deposit) ...[
          const SizedBox(height: 6),
          Wrap(spacing: 8, runSpacing: 6, children: [pct('25%', 25), pct('50%', 50), pct('75%', 75), pct('Rút tất cả', 100)]),
        ],
        AnimatedSize(
          duration: const Duration(milliseconds: 220),
          curve: Curves.easeOutCubic,
          alignment: Alignment.topCenter,
          child: error == null
              ? const SizedBox(width: double.infinity)
              : Padding(
                  padding: const EdgeInsets.only(top: 8),
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      const Icon(Icons.error_outline_rounded, size: 18, color: AppColors.expense),
                      const SizedBox(width: 6),
                      Expanded(
                        child: Text(
                          error,
                          key: const ValueKey('jar-move-error'),
                          style: const TextStyle(fontSize: 13, color: AppColors.expense, fontWeight: FontWeight.w600),
                        ),
                      ),
                    ],
                  ),
                ),
        ),
        InfoTile(
          icon: Icons.account_balance_wallet_rounded,
          label: deposit ? 'Lấy tiền từ' : 'Chuyển về',
          value: acc?.name ?? (accounts.isEmpty ? 'Chưa có tài khoản ${jar.currencyCode}' : 'Chọn tài khoản'),
          onTap: () async {
            final a = await pickAccount(context, ref);
            if (a == null || !mounted) return;
            setState(() {
              submitError = a.currencyCode != jar.currencyCode ? 'Tài khoản phải cùng tiền tệ với hũ (${jar.currencyCode})' : null;
              if (submitError == null) accountId = a.id;
            });
          },
        ),
        TextField(
          controller: note,
          maxLength: 1000,
          decoration: const InputDecoration(labelText: 'Ghi chú', counterText: ''),
        ),
        const SizedBox(height: 10),
        AnimatedContainer(
          duration: const Duration(milliseconds: 220),
          padding: const EdgeInsets.all(12),
          decoration: BoxDecoration(
            color: (after != null && after < BigInt.zero ? AppColors.expense : scheme.primary).withValues(alpha: 0.08),
            borderRadius: BorderRadius.circular(14),
          ),
          child: Wrap(
            spacing: 6,
            runSpacing: 2,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              Text('Số dư sau thao tác', style: TextStyle(color: scheme.onSurfaceVariant)),
              Text(
                '${money(bal)} → ${after == null ? '…' : money(after)}',
                key: const ValueKey('jar-move-after'),
                style: TextStyle(fontWeight: FontWeight.w800, color: after != null && after < BigInt.zero ? AppColors.expense : null),
              ),
            ],
          ),
        ),
        const SizedBox(height: 6),
        Text(
          'Nạp / rút hũ là chuyển tiền nội bộ giữa tài khoản và hũ — không tính vào thu nhập hay chi tiêu.',
          style: TextStyle(fontSize: 11.5, color: scheme.onSurfaceVariant),
        ),
      ],
    );
  }
}

String _reasonText(String? reason) => switch (reason) {
  'jar_insufficient' => 'Số dư hũ không đủ (thiết bị khác đã rút / chi trước)',
  'currency_locked' => 'Không đổi được tiền tệ vì hũ đã có lịch sử',
  'currency_mismatch' => 'Tài khoản khác tiền tệ với hũ',
  'account_invalid' => 'Tài khoản đã lưu trữ',
  'operation_rejected' => 'Đi kèm một phần bị từ chối của cùng nghiệp vụ',
  _ => 'Nghiệp vụ không trọn vẹn',
};

/// Thẻ báo thao tác bị máy chủ từ chối: liệt kê từng thao tác (không tự gửi lại), số dư đã theo máy chủ.
class JarRejectionsCard extends ConsumerStatefulWidget {
  const JarRejectionsCard({super.key, required this.jar});
  final Jar jar;

  @override
  ConsumerState<JarRejectionsCard> createState() => _JarRejectionsCardState();
}

class _JarRejectionsCardState extends ConsumerState<JarRejectionsCard> {
  bool dismissed = false;

  @override
  Widget build(BuildContext context) {
    final store = ref.watchTables(jarMoveTables);
    final f = ref.watch(financeProvider);
    final hide = jarHideMoney(store);
    final list = dismissed ? const <Map<String, dynamic>>[] : JarLedger.rejections(store, widget.jar.id);
    return AnimatedSize(
      duration: const Duration(milliseconds: 260),
      curve: Curves.easeOutCubic,
      alignment: Alignment.topCenter,
      child: list.isEmpty
          ? const SizedBox(width: double.infinity)
          : Padding(
              padding: const EdgeInsets.only(bottom: 10),
              child: AppCard(
                color: AppColors.expense.withValues(alpha: 0.12),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        const Icon(Icons.sync_problem_rounded, color: AppColors.expense),
                        const SizedBox(width: 10),
                        const Expanded(
                          child: Text('Máy chủ đã từ chối thao tác', style: TextStyle(fontWeight: FontWeight.w800)),
                        ),
                        IconButton(
                          tooltip: 'Đã hiểu',
                          onPressed: () {
                            JarLedger.dismissRejections(ref.read(storeProvider), widget.jar.id);
                            setState(() => dismissed = true);
                          },
                          icon: const Icon(Icons.close_rounded, size: 18),
                        ),
                      ],
                    ),
                    for (final r in list.take(5))
                      Padding(
                        padding: const EdgeInsets.only(top: 4),
                        child: Text(
                          [
                            r['entity'] == E.transactions
                                ? 'Chi mục tiêu'
                                : ((r['amount'] as num?) ?? 0) < 0
                                ? 'Rút'
                                : (r['amount'] == null ? 'Cập nhật hũ' : 'Nạp'),
                            if (r['amount'] is num) hide ? _hidden : f.money((r['amount'] as num).abs(), widget.jar.currencyCode),
                            _reasonText(r['reason'] as String?),
                          ].join(' · '),
                          style: const TextStyle(fontSize: 13),
                        ),
                      ),
                    const SizedBox(height: 6),
                    const Text(
                      'Thao tác bị từ chối đã được huỷ trên máy này, số dư đã tải lại theo máy chủ. App không tự gửi lại — hãy kiểm tra số dư rồi thao tác lại nếu cần.',
                      style: TextStyle(fontSize: 12),
                    ),
                  ],
                ),
              ),
            ),
    );
  }
}

/// Màn đối soát (CHỈ ĐỌC): toàn bộ sổ hũ theo thời gian, nguồn, trạng thái đồng bộ, số dư chạy, dòng làm âm đầu tiên.
/// Không tự sửa / xoá / ép số dư về 0.
Future<void> showJarAuditSheet(BuildContext context, String jarId) => showModalBottomSheet<void>(
  sheetAnimationStyle: kSheetAnim,
  context: context,
  isScrollControlled: true,
  builder: (_) => DraggableScrollableSheet(
    expand: false,
    initialChildSize: 0.75,
    maxChildSize: 0.95,
    builder: (c, s) => JarAuditView(jarId: jarId, scroll: s),
  ),
);

class JarAuditView extends ConsumerWidget {
  const JarAuditView({super.key, required this.jarId, this.scroll});
  final String jarId;
  final ScrollController? scroll;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final store = ref.watchTables(jarMoveTables);
    final f = ref.watch(financeProvider);
    final scheme = Theme.of(context).colorScheme;
    final rec = store.get(E.savingsJars, jarId);
    if (rec == null) return const Center(child: Text('Hũ không còn tồn tại'));
    final jar = Jar(rec);
    final hide = jarHideMoney(store);
    String money(BigInt u, {bool sign = false}) => hide ? _hidden : f.money(JarLedger.toDouble(u), jar.currencyCode, sign);
    final rows = JarLedger.audit(store, jarId);
    final bal = JarLedger.balanceUnits(store, jarId);
    var dep = BigInt.zero, wd = BigInt.zero;
    for (final r in rows.where((r) => !r.deleted)) {
      if (r.units > BigInt.zero) {
        dep += r.units;
      } else {
        wd -= r.units;
      }
    }
    final pending = rows.where((r) => r.pending).length;
    Widget badge(String t, Color c) => Container(
      margin: const EdgeInsets.only(right: 4, top: 2),
      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 1),
      decoration: BoxDecoration(color: c.withValues(alpha: 0.14), borderRadius: BorderRadius.circular(8)),
      child: Text(
        t,
        style: TextStyle(fontSize: 10.5, color: c, fontWeight: FontWeight.w700),
      ),
    );
    return ListView(
      controller: scroll,
      padding: const EdgeInsets.fromLTRB(16, 0, 16, 24),
      children: [
        const Text('Đối soát số dư hũ', style: TextStyle(fontSize: 18, fontWeight: FontWeight.w700)),
        Text('Chỉ xem — không tự sửa hay xoá dữ liệu.', style: TextStyle(fontSize: 12, color: scheme.onSurfaceVariant)),
        const SizedBox(height: 10),
        AppCard(
          child: Wrap(
            spacing: 16,
            runSpacing: 6,
            children: [
              for (final (l, v, c) in [
                ('Tổng nạp', money(dep), AppColors.income),
                ('Tổng rút / chi', money(wd), AppColors.expense),
                ('Số dư theo sổ', money(bal), bal < BigInt.zero ? AppColors.expense : scheme.onSurface),
              ])
                Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(l, style: TextStyle(fontSize: 11.5, color: scheme.onSurfaceVariant)),
                    Text(
                      v,
                      style: TextStyle(fontWeight: FontWeight.w800, color: c),
                    ),
                  ],
                ),
              if (pending > 0) Text('$pending thao tác chờ đồng bộ', style: TextStyle(fontSize: 12, color: scheme.primary)),
            ],
          ),
        ),
        if (bal < BigInt.zero)
          Padding(
            padding: const EdgeInsets.only(top: 8),
            child: Text(
              'Hũ âm do dữ liệu cũ (trước khi app chặn rút quá số dư) hoặc thao tác đồng thời trên nhiều thiết bị. '
              'Dòng đánh dấu "Bắt đầu âm" là thời điểm số dư xuống dưới 0. Nạp bù để đưa hũ về không âm.',
              style: TextStyle(fontSize: 12.5, color: scheme.onSurfaceVariant),
            ),
          ),
        const SizedBox(height: 8),
        if (rows.isEmpty) const Padding(padding: EdgeInsets.all(16), child: Text('Chưa có lần nạp / rút nào')),
        for (final r in rows.reversed)
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 6),
            child: Opacity(
              opacity: r.deleted ? 0.55 : 1,
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          r.linked ? 'Chi mục tiêu / rút phần dư' : (r.units >= BigInt.zero ? 'Nạp' : 'Rút'),
                          style: const TextStyle(fontWeight: FontWeight.w700),
                        ),
                        Text(
                          [Fmt.dateTime(r.rec.occurredAt), f.account(r.rec.accountId)?.name ?? 'Không gắn tài khoản'].join(' · '),
                          style: TextStyle(fontSize: 12, color: scheme.onSurfaceVariant),
                        ),
                        Wrap(
                          children: [
                            if (r.deleted) badge('Đã xoá', scheme.onSurfaceVariant),
                            if (r.pending) badge('Chờ đồng bộ', scheme.primary),
                            if (r.firstNegative) badge('Bắt đầu âm', AppColors.expense),
                          ],
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(width: 8),
                  Column(
                    crossAxisAlignment: CrossAxisAlignment.end,
                    children: [
                      Text(
                        money(r.units, sign: true),
                        style: TextStyle(fontWeight: FontWeight.w800, color: r.units >= BigInt.zero ? AppColors.income : AppColors.expense),
                      ),
                      if (!r.deleted)
                        Text(
                          'còn ${money(r.running)}',
                          style: TextStyle(fontSize: 11.5, color: r.running < BigInt.zero ? AppColors.expense : scheme.onSurfaceVariant),
                        ),
                    ],
                  ),
                ],
              ),
            ),
          ),
      ],
    );
  }
}
