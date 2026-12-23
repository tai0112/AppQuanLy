import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../core/format.dart';
import '../core/icons.dart';
import '../core/theme.dart';
import '../core/ui.dart';
import '../data/local_store.dart';
import '../data/logic.dart';
import '../data/models.dart';
import '../providers.dart';
import 'common.dart';
import 'transactions.dart';
import '../core/motion.dart';

/// Màn hình quản lý Giao dịch tự động định kỳ (hằng ngày, hằng tuần, hằng tháng, hằng năm).
class RecurringPage extends ConsumerWidget {
  const RecurringPage({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final f = ref.watch(financeProvider);
    final rules = f.recurringRules;
    final scheme = Theme.of(context).colorScheme;

    var estExpense = 0.0;
    var estIncome = 0.0;
    for (final r in rules.where((x) => x.isActive)) {
      final freq = Recurrence.parse(r.rrule)['FREQ'];
      final mult = switch (freq) {
        'DAILY' => 30.0,
        'WEEKLY' => 4.0,
        'YEARLY' => 1 / 12.0,
        _ => 1.0,
      };
      final baseAmt = f.convert(r.amount, r.currencyCode, f.baseCurrency);
      if (r.type == TxType.expense) estExpense += baseAmt * mult;
      if (r.type == TxType.income) estIncome += baseAmt * mult;
    }

    return Scaffold(
      appBar: AppBar(title: const Text('Giao dịch định kỳ')),
      floatingActionButton: FloatingActionButton.extended(
        onPressed: () => editRecurringRule(context, ref, null),
        icon: const Icon(Icons.add_rounded),
        label: const Text('Thêm định kỳ'),
      ),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(16, 4, 16, 100),
        children: [
          AppCard(
            padding: const EdgeInsets.all(14),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Icon(Icons.event_repeat_rounded, size: 18, color: scheme.primary),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        'Ước tính mỗi tháng',
                        style: TextStyle(fontWeight: FontWeight.w700, color: scheme.onSurfaceVariant, fontSize: 13),
                      ),
                    ),
                    Text(
                      '${rules.where((r) => r.isActive).length}/${rules.length} đang bật',
                      style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700, color: scheme.primary),
                    ),
                  ],
                ),
                const SizedBox(height: 10),
                Row(
                  children: [
                    Expanded(
                      child: Container(
                        padding: const EdgeInsets.all(10),
                        decoration: BoxDecoration(color: AppColors.income.withValues(alpha: 0.1), borderRadius: BorderRadius.circular(12)),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            const Text(
                              'Thu định kỳ',
                              style: TextStyle(fontSize: 11, color: AppColors.income, fontWeight: FontWeight.w600),
                            ),
                            const SizedBox(height: 2),
                            FittedBox(
                              fit: BoxFit.scaleDown,
                              child: Text(
                                f.money(estIncome),
                                style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 15, color: AppColors.income),
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Container(
                        padding: const EdgeInsets.all(10),
                        decoration: BoxDecoration(color: AppColors.expense.withValues(alpha: 0.1), borderRadius: BorderRadius.circular(12)),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            const Text(
                              'Chi định kỳ',
                              style: TextStyle(fontSize: 11, color: AppColors.expense, fontWeight: FontWeight.w600),
                            ),
                            const SizedBox(height: 2),
                            FittedBox(
                              fit: BoxFit.scaleDown,
                              child: Text(
                                f.money(estExpense),
                                style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 15, color: AppColors.expense),
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),
          const SizedBox(height: 12),
          if (rules.isEmpty)
            EmptyState(
              icon: Icons.event_repeat_rounded,
              title: 'Chưa có giao dịch định kỳ',
              subtitle: 'Tự động tạo tiền nhà, lương, hoá đơn hằng ngày, hằng tuần hoặc hằng tháng',
              action: FilledButton.icon(
                onPressed: () => editRecurringRule(context, ref, null),
                icon: const Icon(Icons.add_rounded),
                label: const Text('Tạo quy tắc đầu tiên'),
              ),
            )
          else
            for (final (i, r) in rules.indexed) _RuleCard(rule: r, finance: f).stagger(i),
        ],
      ),
    );
  }
}

class _RuleCard extends ConsumerWidget {
  const _RuleCard({required this.rule, required this.finance});
  final RecurringRule rule;
  final Finance finance;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final scheme = Theme.of(context).colorScheme;
    final cat = finance.category(rule.categoryId);
    final acc = finance.account(rule.accountId);
    final color = rule.type == TxType.transfer ? AppColors.transfer : hexColor(cat?.color, txColor(rule.type));
    final freqLabel = Recurrence.describe(rule.rrule);

    return Padding(
      padding: const EdgeInsets.only(bottom: 10),
      child: AppCard(
        onTap: () => editRecurringRule(context, ref, rule),
        padding: const EdgeInsets.fromLTRB(14, 12, 10, 12),
        child: Opacity(
          opacity: rule.isActive ? 1.0 : 0.55,
          child: Column(
            children: [
              Row(
                children: [
                  CircleIcon(icon: rule.type == TxType.transfer ? 'swap_horiz' : cat?.icon, color: color, size: 42),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          rule.name,
                          style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 15),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                        const SizedBox(height: 2),
                        Text(
                          [freqLabel, if (acc != null) acc.name].join(' · '),
                          style: TextStyle(fontSize: 12, color: scheme.onSurfaceVariant),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                        if (recurringPendingReason(finance, rule) case final reason?)
                          Text(
                            'Kỳ ${Fmt.dateShort(rule.nextRunAt.toLocal())} đang chờ: $reason',
                            style: const TextStyle(fontSize: 12, color: AppColors.warning, fontWeight: FontWeight.w600),
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                          ),
                      ],
                    ),
                  ),
                  const SizedBox(width: 8),
                  Column(
                    crossAxisAlignment: CrossAxisAlignment.end,
                    children: [
                      Text(
                        '${rule.type == TxType.income ? '+' : (rule.type == TxType.expense ? '-' : '')}${finance.money(rule.amount, rule.currencyCode)}',
                        style: TextStyle(fontWeight: FontWeight.w800, fontSize: 14.5, color: txColor(rule.type)),
                      ),
                      Text('Tới: ${Fmt.dateShort(rule.nextRunAt.toLocal())}', style: TextStyle(fontSize: 11, color: scheme.onSurfaceVariant)),
                    ],
                  ),
                ],
              ),
              const SizedBox(height: 8),
              Row(
                children: [
                  TextButton.icon(
                    style: TextButton.styleFrom(visualDensity: VisualDensity.compact, padding: const EdgeInsets.symmetric(horizontal: 8)),
                    icon: const Icon(Icons.play_arrow_rounded, size: 18),
                    label: const Text('Chạy ngay', style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700)),
                    onPressed: () {
                      final r = runRecurringNow(ref.read(storeProvider), rule);
                      if (r.error != null) return showToast(context, r.error!, error: true);
                      Haptic.lightImpact();
                      showToast(context, 'Đã ghi "${rule.name}"');
                    },
                  ),
                  const Spacer(),
                  Flexible(
                    child: Text(
                      rule.isActive ? 'Đang bật' : 'Tạm dừng',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(fontSize: 12, color: scheme.onSurfaceVariant),
                    ),
                  ),
                  const SizedBox(width: 6),
                  Switch.adaptive(value: rule.isActive, onChanged: (v) => ref.read(storeProvider).put(E.recurringRules, {...rule.m, 'isActive': v})),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Hộp thoại tạo / sửa quy tắc giao dịch tự động định kỳ (nút lưu cố định ở đáy).
Future<void> editRecurringRule(BuildContext context, WidgetRef ref, RecurringRule? existing) async {
  final f = ref.read(financeProvider);
  final store = ref.read(storeProvider);

  var type = existing?.type ?? TxType.expense;
  final name = TextEditingController(text: existing?.name ?? '');
  final amount = TextEditingController(text: existing != null && existing.amount > 0 ? amountText(existing.amount) : '');
  final note = TextEditingController(text: existing?.note ?? '');

  var account = f.account(existing?.accountId) ?? f.defaultAccount();
  var toAccount = f.account(existing?.toAccountId);
  var category = f.category(existing?.categoryId);

  final parsed = Recurrence.parse(existing?.rrule);
  var freq = parsed['FREQ'] ?? 'MONTHLY';
  var interval = int.tryParse(parsed['INTERVAL'] ?? '1') ?? 1;
  var weekdays =
      parsed['BYDAY']?.split(',').map((x) => ['MO', 'TU', 'WE', 'TH', 'FR', 'SA', 'SU'].indexOf(x) + 1).where((w) => w >= 1).toSet() ??
      {DateTime.now().weekday};
  var nextRun = existing?.nextRunAt.toLocal() ?? DateTime.now();
  var isActive = existing?.isActive ?? true;
  // Map V2b: địa điểm cố định của mẫu (chỉ có khi người dùng đã chủ động gắn). Sửa quy tắc giữ nguyên; người dùng có thể bỏ.
  final tplLoc = existing == null ? null : recurringTemplateLocation(existing.template);
  var keepLocation = tplLoc?.hasAny ?? false;
  // NV06: ngày neo lặp tháng/năm. Quy tắc mới lấy theo ngày chạy đầu; quy tắc cũ chưa có neo thì không đoán,
  // chỉ đặt khi người dùng đổi ngày / đổi kiểu lặp. Sửa tên / số tiền giữ nguyên neo.
  int? anchor = existing == null ? nextRun.day : Recurrence.anchorDay(existing.rrule);

  await showModalBottomSheet(
    sheetAnimationStyle: kSheetAnim,
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    showDragHandle: true,
    builder: (ctx) => StatefulBuilder(
      builder: (ctx, set) {
        final scheme = Theme.of(ctx).colorScheme;
        final color = txColor(type);
        final sym = f.currency(account?.currencyCode ?? f.baseCurrency)?.symbol ?? '';
        return FormSheetBody(
          dirty: () => [
            type,
            name.text,
            amount.text,
            note.text,
            account?.id,
            toAccount?.id,
            category?.id,
            freq,
            interval,
            weekdays.toList()..sort(),
            nextRun,
            isActive,
          ].join('|'),
          listen: [name, amount, note],
          dirtyMessage: 'Quy tắc định kỳ chưa được lưu.',
          padding: const EdgeInsets.fromLTRB(20, 0, 20, 16),
          action: Row(
            children: [
              if (existing != null) ...[
                OutlinedButton.icon(
                  style: OutlinedButton.styleFrom(
                    foregroundColor: AppColors.expense,
                    side: const BorderSide(color: AppColors.expense),
                    minimumSize: const Size(0, FormTokens.ctaHeight),
                    padding: const EdgeInsets.symmetric(horizontal: 16),
                    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(FormTokens.radius)),
                  ),
                  icon: const Icon(Icons.delete_outline_rounded),
                  label: const Text('Xoá'),
                  onPressed: () {
                    store.remove(E.recurringRules, existing.id);
                    Navigator.pop(ctx);
                  },
                ),
                const SizedBox(width: 12),
              ],
              Expanded(
                child: FormSaveButton(
                  label: 'Lưu quy tắc',
                  onPressed: () {
                    final amt = parseAmount(amount.text);
                    if (amt <= 0) return showToast(ctx, 'Nhập số tiền hợp lệ', error: true);
                    if (account == null) return showToast(ctx, 'Chọn tài khoản', error: true);
                    if (type == TxType.transfer && toAccount == null) return showToast(ctx, 'Chọn tài khoản nhận', error: true);
                    if (type == TxType.transfer && toAccount!.id == account!.id) return showToast(ctx, 'Chọn tài khoản nhận khác tài khoản nguồn', error: true);
                    final ruleName = name.text.trim().isNotEmpty ? name.text.trim() : (category?.name ?? 'Giao dịch định kỳ');
                    final rrule = Recurrence.build(freq, weekdays: weekdays.toList()..sort(), interval: interval, monthDay: anchor) ?? 'FREQ=MONTHLY';
                    final tpl = jsonEncode({
                      'type': type,
                      'amount': amt,
                      'currencyCode': account!.currencyCode,
                      'accountId': account!.id,
                      if (type == TxType.transfer && toAccount != null) 'toAccountId': toAccount!.id,
                      if (type != TxType.transfer && category != null) 'categoryId': category!.id,
                      if (note.text.trim().isNotEmpty) 'note': note.text.trim(),
                      if (keepLocation) ...tplLoc!.toTemplate(),
                    });
                    store.put(E.recurringRules, {
                      if (existing != null) 'id': existing.id,
                      'name': ruleName,
                      'templateJson': tpl,
                      'rRule': rrule,
                      'nextRunAt': toIso8601WithOffset(nextRun),
                      'isActive': isActive,
                    });
                    runDueRecurringRules(store);
                    Haptic.lightImpact();
                    Navigator.pop(ctx);
                  },
                ),
              ),
            ],
          ),
          children: [
            Text(existing == null ? 'Thêm giao dịch định kỳ' : 'Sửa giao dịch định kỳ', style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w800)),
            const SizedBox(height: 16),
            SegmentTabs<int>(
              value: type,
              values: const [TxType.expense, TxType.income, TxType.transfer],
              labels: const ['Khoản chi', 'Khoản thu', 'Chuyển tiền'],
              icons: const [Icons.north_east_rounded, Icons.south_west_rounded, Icons.swap_horiz_rounded],
              colors: const [AppColors.expense, AppColors.income, AppColors.transfer],
              height: 50,
              onChanged: (v) => set(() {
                type = v;
                if (category != null && category!.type != type) category = null;
              }),
            ),
            const SizedBox(height: 18),
            AmountField(controller: amount, label: 'Số tiền', suffix: sym),
            const SizedBox(height: FormTokens.fieldGap),
            TextField(
              controller: name,
              decoration: InputDecoration(
                labelText: 'Tên quy tắc',
                hintText: 'Tên quy tắc (VD: Tiền nhà, Lương)',
                prefixIcon: const Icon(Icons.label_outline_rounded),
              ),
            ),
            const _Section('Tài khoản & danh mục'),
            AccountChips(
              label: type == TxType.transfer ? 'Từ tài khoản' : (type == TxType.income ? 'Nhận vào' : 'Trả bằng'),
              selected: account?.id,
              onChanged: (a) => set(() {
                account = a;
                if (toAccount?.id == a.id) toAccount = null;
              }),
            ),
            if (type == TxType.transfer) ...[
              const SizedBox(height: 8),
              AccountChips(label: 'Đến tài khoản', selected: toAccount?.id, exclude: account?.id, onChanged: (a) => set(() => toAccount = a)),
              if (toAccount != null && account != null && toAccount!.currencyCode != account!.currencyCode)
                Padding(
                  padding: const EdgeInsets.only(top: 6),
                  child: Text(
                    'Mỗi kỳ tự quy đổi ${account!.currencyCode}→${toAccount!.currencyCode} theo tỷ giá ngày đến hạn; thiếu tỷ giá thì kỳ đó chờ đến khi có.',
                    style: TextStyle(fontSize: 12, color: scheme.onSurfaceVariant),
                  ),
                ),
            ] else
              InfoTile(
                icon: iconOf(category?.icon),
                color: hexColor(category?.color, color),
                label: 'Danh mục',
                value: category?.name ?? 'Chọn danh mục',
                onTap: () async {
                  final c = await pickCategory(ctx, ref, type);
                  if (c != null) {
                    set(() {
                      category = c;
                      if (name.text.trim().isEmpty) name.text = c.name;
                    });
                  }
                },
              ),
            const _Section('Lặp lại'),
            SegmentTabs<String>(
              value: freq,
              values: const ['DAILY', 'WEEKLY', 'MONTHLY', 'YEARLY'],
              labels: const ['Ngày', 'Tuần', 'Tháng', 'Năm'],
              icons: const [Icons.today_rounded, Icons.view_week_rounded, Icons.calendar_month_rounded, Icons.event_rounded],
              height: 46,
              onChanged: (v) => set(() {
                if (v != freq) anchor = nextRun.day;
                freq = v;
              }),
            ),
            AnimatedSize(
              duration: const Duration(milliseconds: 280),
              curve: Curves.easeOutCubic,
              alignment: Alignment.topCenter,
              child: freq != 'WEEKLY'
                  ? const SizedBox(width: double.infinity)
                  : Padding(
                      padding: const EdgeInsets.only(top: 12),
                      child: Row(
                        mainAxisAlignment: MainAxisAlignment.spaceBetween,
                        children: [
                          for (var d = 1; d <= 7; d++)
                            _DayDot(
                              label: Fmt.weekdaysShort[d - 1],
                              selected: weekdays.contains(d),
                              onTap: () => set(() {
                                if (!weekdays.contains(d)) {
                                  weekdays.add(d);
                                } else if (weekdays.length > 1) {
                                  weekdays.remove(d);
                                }
                              }),
                            ),
                        ],
                      ),
                    ),
            ),
            const SizedBox(height: 12),
            Container(
              padding: const EdgeInsets.fromLTRB(14, 6, 6, 6),
              decoration: BoxDecoration(color: scheme.surfaceContainerHighest.withValues(alpha: 0.5), borderRadius: BorderRadius.circular(14)),
              child: Row(
                children: [
                  Icon(Icons.repeat_rounded, size: 18, color: scheme.primary),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Text(
                      interval == 1 ? 'Mỗi ${_unit(freq)}' : 'Cứ $interval ${_unit(freq)} một lần',
                      style: const TextStyle(fontWeight: FontWeight.w700),
                    ),
                  ),
                  IconButton.filledTonal(
                    visualDensity: VisualDensity.compact,
                    onPressed: interval > 1 ? () => set(() => interval--) : null,
                    icon: const Icon(Icons.remove_rounded, size: 18),
                  ),
                  SizedBox(
                    width: 28,
                    child: Text(
                      '$interval',
                      textAlign: TextAlign.center,
                      style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 16),
                    ),
                  ),
                  IconButton.filledTonal(
                    visualDensity: VisualDensity.compact,
                    onPressed: interval < 30 ? () => set(() => interval++) : null,
                    icon: const Icon(Icons.add_rounded, size: 18),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 4),
            InfoTile(
              icon: Icons.event_rounded,
              color: scheme.primary,
              label: 'Lần chạy kế tiếp',
              value: '${Fmt.time(nextRun)} · ${Fmt.date(nextRun)}',
              onTap: () async {
                final d = await pickDateTime(ctx, nextRun, title: 'Chọn ngày bắt đầu / lần tới');
                if (d != null) {
                  set(() {
                    if (d.day != nextRun.day || d.month != nextRun.month || d.year != nextRun.year) anchor = d.day;
                    nextRun = d;
                  });
                }
              },
            ),
            const SizedBox(height: 8),
            TextField(
              controller: note,
              decoration: InputDecoration(labelText: 'Ghi chú (tuỳ chọn)', prefixIcon: const Icon(Icons.notes_rounded)),
            ),
            if (tplLoc != null && tplLoc.hasAny)
              SwitchListTile(
                key: const ValueKey('rule-keep-location'),
                contentPadding: EdgeInsets.zero,
                title: const Text('Gắn địa điểm này cho các kỳ sau'),
                subtitle: Text(tplLoc.location ?? 'Toạ độ đã ghim', maxLines: 1, overflow: TextOverflow.ellipsis),
                value: keepLocation,
                onChanged: (v) => set(() => keepLocation = v),
              ),
            if (existing != null)
              SwitchListTile(
                contentPadding: EdgeInsets.zero,
                title: const Text('Đang bật tự động'),
                value: isActive,
                onChanged: (v) => set(() => isActive = v),
              ),
          ],
        );
      },
    ),
  );

  name.dispose();
  amount.dispose();
  note.dispose();
}

String _unit(String freq) => switch (freq) {
  'DAILY' => 'ngày',
  'WEEKLY' => 'tuần',
  'YEARLY' => 'năm',
  _ => 'tháng',
};

class _Section extends StatelessWidget {
  const _Section(this.text);
  final String text;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.fromLTRB(2, 18, 2, 8),
    child: Text(
      text.toUpperCase(),
      style: TextStyle(fontSize: 11.5, letterSpacing: 0.8, fontWeight: FontWeight.w700, color: Theme.of(context).colorScheme.onSurfaceVariant),
    ),
  );
}

/// Ô tròn chọn thứ trong tuần.
class _DayDot extends StatelessWidget {
  const _DayDot({required this.label, required this.selected, required this.onTap});
  final String label;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Pressable(
      onTap: onTap,
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 220),
        curve: Curves.easeOutCubic,
        width: 38,
        height: 38,
        alignment: Alignment.center,
        decoration: BoxDecoration(
          shape: BoxShape.circle,
          color: selected ? scheme.primary : scheme.surfaceContainerHighest.withValues(alpha: 0.6),
          boxShadow: selected ? [BoxShadow(color: scheme.primary.withValues(alpha: 0.3), blurRadius: 8, offset: const Offset(0, 3))] : null,
        ),
        child: Text(
          label,
          style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700, color: selected ? scheme.onPrimary : scheme.onSurfaceVariant),
        ),
      ),
    );
  }
}
