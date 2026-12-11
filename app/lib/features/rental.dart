// Nhà cho thuê & quyết toán dịch vụ: nhà → tầng → công tơ → người thuê → kỳ thu (chỉ số → phiếu → thu → hoá đơn → quyết toán).
// Mọi phép tính ở lib/data/rental.dart (thuần, có test); mọi thao tác ghi ở lib/data/rental_actions.dart.
import 'dart:convert';

import 'package:fl_chart/fl_chart.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../core/format.dart';
import '../core/theme.dart';
import '../core/ui.dart';
import '../data/local_store.dart';
import '../data/models.dart';
import '../data/rental.dart';
import '../data/rental_actions.dart';
import '../providers.dart';
import 'banner_settings.dart';
import 'common.dart';

part 'rental_v2.dart';
part 'rental_v5.dart';

const rentalTables = [
  E.rentalProperties,
  E.rentalFloors,
  E.rentalTenants,
  E.rentalMeters,
  E.rentalReadings,
  E.rentalOccupancies,
  E.rentalFeeTemplates,
  E.rentalPeriods,
  E.rentalStatements,
  E.rentalBills,
  E.rentalAllocations,
  E.transactions,
];

const _metaProperty = 'rental.property';

String _vnd(int v) => '${fmtVnd(v)} đ';
String _month(DateTime d) => 'Tháng ${d.month}/${d.year}';

Future<T?> _sheet<T>(BuildContext context, Widget child) => showModalBottomSheet<T>(
  context: context,
  isScrollControlled: true,
  showDragHandle: true,
  useSafeArea: true,
  sheetAnimationStyle: kSheetAnim,
  builder: (_) => child,
);

/// Hỏi lý do (sửa phiếu / huỷ / mở lại kỳ) — bắt buộc nhập.
/// Hộp thoại tự giữ controller (huỷ khi hộp thoại thật sự rời cây) — không dùng controller đã dispose trong lúc
/// hộp thoại còn chạy hiệu ứng đóng (lỗi cũ: dữ liệu đổi ngay sau khi xác nhận → dựng lại ô nhập đã dispose).
Future<String?> _askReason(BuildContext context, String title, {String label = 'Lý do', String ok = 'Xác nhận', bool danger = false}) => showDialog<String>(
  context: context,
  builder: (_) => _ReasonDialog(title: title, label: label, ok: ok, danger: danger),
);

class _ReasonDialog extends StatefulWidget {
  const _ReasonDialog({required this.title, required this.label, required this.ok, required this.danger});
  final String title, label, ok;
  final bool danger;

  @override
  State<_ReasonDialog> createState() => _ReasonDialogState();
}

class _ReasonDialogState extends State<_ReasonDialog> {
  final c = TextEditingController();

  @override
  void dispose() {
    c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: Text(widget.title),
    content: TextField(
      controller: c,
      autofocus: true,
      maxLines: 3,
      minLines: 1,
      onChanged: (_) => setState(() {}),
      decoration: InputDecoration(labelText: widget.label),
    ),
    actions: [
      TextButton(onPressed: () => Navigator.pop(context), child: const Text('Huỷ')),
      FilledButton(
        style: widget.danger ? FilledButton.styleFrom(backgroundColor: AppColors.expense) : null,
        onPressed: c.text.trim().isEmpty ? null : () => Navigator.pop(context, c.text.trim()),
        child: Text(widget.ok),
      ),
    ],
  );
}

void _run(BuildContext context, VoidCallback f, {String? ok}) {
  try {
    f();
    if (ok != null) showToast(context, ok);
  } catch (e) {
    showToast(context, e is StateError ? e.message : (e is ArgumentError ? '${e.message}' : '$e'), error: true);
  }
}

// ═══════════════════════════════ Trang chính ═══════════════════════════════

class RentalPage extends ConsumerStatefulWidget {
  const RentalPage({super.key, this.propertyId});

  /// Mở thẳng một nhà (từ thông báo nhắc).
  final String? propertyId;

  @override
  ConsumerState<RentalPage> createState() => _RentalPageState();
}

class _RentalPageState extends ConsumerState<RentalPage> with SingleTickerProviderStateMixin {
  late final TabController _tabs = TabController(length: 4, vsync: this);
  DateTime month = monthStart(DateTime.now());

  @override
  void initState() {
    super.initState();
    if (widget.propertyId != null) ref.read(storeProvider).setMeta(_metaProperty, widget.propertyId);
  }

  @override
  void dispose() {
    _tabs.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final store = ref.watchTables(rentalTables);
    final props = store.all(E.rentalProperties).map(RProperty.new).where((p) => !p.archived).toList()..sort((a, b) => a.sortOrder.compareTo(b.sortOrder));
    if (props.isEmpty) {
      return Scaffold(
        appBar: AppBar(title: const Text('Nhà cho thuê')),
        // Cuộn được: màn nhỏ / chữ lớn thì mô tả dài + nút không bị tràn đáy
        body: Center(
          child: SingleChildScrollView(
            child: EmptyState(
              icon: Icons.home_work_rounded,
              title: 'Chưa có nhà cho thuê',
              subtitle: 'Thiết lập nhanh: tên nhà, số tầng, công tơ, giá điện và khoản phí (bỏ qua được bước chưa cần). Sau đó chốt chỉ số, lập phiếu thu và quyết toán mỗi kỳ.',
              action: FilledButton.icon(
                onPressed: () => _createProperty(context),
                icon: const Icon(Icons.add_home_rounded),
                label: const Text('Tạo nhà cho thuê'),
              ),
            ),
          ),
        ),
      );
    }
    final sel = store.meta(_metaProperty);
    final p = props.where((x) => x.id == sel).firstOrNull ?? props.first;
    final d = RentalData.of(store, p.id);
    final scheme = Theme.of(context).colorScheme;
    return Scaffold(
      appBar: AppBar(
        title: const Text('Nhà cho thuê'),
        actions: [
          IconButton(tooltip: 'Thêm nhà', onPressed: () => _createProperty(context), icon: const Icon(Icons.add_home_rounded)),
          IconButton(tooltip: 'Cấu hình nhà', onPressed: () => _tabs.animateTo(2), icon: const Icon(Icons.tune_rounded)),
        ],
        bottom: PreferredSize(
          preferredSize: const Size.fromHeight(92),
          child: Column(
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(8, 0, 8, 0),
                child: Row(
                  children: [
                    Flexible(
                      child: TextButton.icon(
                        style: TextButton.styleFrom(foregroundColor: scheme.onSurface),
                        onPressed: props.length < 2 ? null : () => _pickProperty(context, props, p),
                        icon: const Icon(Icons.home_work_outlined, size: 20),
                        label: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Flexible(
                              child: Text(
                                p.name,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(fontWeight: FontWeight.w700, fontSize: 15, color: scheme.onSurface),
                              ),
                            ),
                            if (props.length > 1) Icon(Icons.expand_more_rounded, size: 20, color: scheme.onSurface),
                          ],
                        ),
                      ),
                    ),
                    const Spacer(),
                    TextButton.icon(
                      style: TextButton.styleFrom(foregroundColor: scheme.onSurface),
                      onPressed: () async {
                        final m = await pickDateTime(context, month, withTime: false, title: 'Chọn tháng');
                        if (m != null) setState(() => month = monthStart(m));
                      },
                      icon: const Icon(Icons.calendar_month_outlined, size: 18),
                      label: Text(Fmt.month(month), style: TextStyle(color: scheme.onSurface)),
                    ),
                  ],
                ),
              ),
              TabBar(
                controller: _tabs,
                tabs: const [
                  Tab(text: 'Tổng quan'),
                  Tab(text: 'Các kỳ'),
                  Tab(text: 'Quản lý'),
                  Tab(text: 'Báo cáo'),
                ],
              ),
            ],
          ),
        ),
      ),
      body: TabBarView(
        controller: _tabs,
        children: [
          _OverviewTab(d: d, month: month),
          _PeriodsTab(d: d),
          _ManageTab(d: d),
          _ReportTab(d: d, month: month),
        ],
      ),
    );
  }

  Future<void> _pickProperty(BuildContext context, List<RProperty> props, RProperty cur) async {
    final id = await pickFromList<String>(
      context,
      title: 'Chọn nhà',
      selected: cur.id,
      items: [for (final p in props) (p.id, p.name, Icons.home_work_rounded)],
    );
    if (id != null) setState(() => ref.read(storeProvider).setMeta(_metaProperty, id));
  }

  Future<void> _createProperty(BuildContext context) async {
    await _quickSetup(context, ref);
    if (mounted) setState(() {});
  }
}

class _Stepper extends StatelessWidget {
  const _Stepper({required this.label, required this.value, required this.min, required this.max, required this.onChanged});
  final String label;
  final int value, min, max;
  final ValueChanged<int> onChanged;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.symmetric(vertical: 4),
    child: Row(
      children: [
        Expanded(child: Text(label)),
        IconButton(onPressed: value > min ? () => onChanged(value - 1) : null, icon: const Icon(Icons.remove_circle_outline_rounded)),
        SizedBox(
          width: 32,
          child: Text(
            '$value',
            textAlign: TextAlign.center,
            style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 16),
          ),
        ),
        IconButton(onPressed: value < max ? () => onChanged(value + 1) : null, icon: const Icon(Icons.add_circle_outline_rounded)),
      ],
    ),
  );
}

/// Nút hành động phiếu: cao đồng đều, bo góc vừa, padding ngang gọn để 2 nút chia đôi vẫn vừa màn 320dp.
final ButtonStyle _actStyle = ButtonStyle(
  minimumSize: const WidgetStatePropertyAll(Size(0, 44)),
  padding: const WidgetStatePropertyAll(EdgeInsets.symmetric(horizontal: 12)),
  shape: WidgetStatePropertyAll(RoundedRectangleBorder(borderRadius: BorderRadius.circular(12))),
);

/// Nhãn nút co chữ khi thiếu chỗ thay vì tràn / xuống dòng.
class _Fit extends StatelessWidget {
  const _Fit(this.text);
  final String text;

  @override
  Widget build(BuildContext context) => FittedBox(fit: BoxFit.scaleDown, child: Text(text, maxLines: 1));
}

class _Kv extends StatelessWidget {
  const _Kv(this.label, this.value, {this.color, this.bold = false, this.hint, this.hintEnd = false});
  final String label;

  /// true: hint (vd. số tiền bằng chữ) trải ngang, căn phải dưới con số; false: ghi chú nhỏ dưới nhãn.
  final bool hintEnd;
  final String value;
  final Color? color;
  final bool bold;
  final String? hint;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 3),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            crossAxisAlignment: hintEnd ? CrossAxisAlignment.center : CrossAxisAlignment.start,
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(label, style: TextStyle(color: scheme.onSurfaceVariant, fontSize: 13.5)),
                    if (hint != null && !hintEnd) Text(hint!, style: TextStyle(color: scheme.onSurfaceVariant, fontSize: 11.5)),
                  ],
                ),
              ),
              const SizedBox(width: 8),
              Flexible(
                flex: 2,
                child: Text(
                  value,
                  textAlign: TextAlign.end,
                  style: TextStyle(fontWeight: bold ? FontWeight.w800 : FontWeight.w600, color: color, fontSize: bold ? 15.5 : 14),
                ),
              ),
            ],
          ),
          // Số tiền bằng chữ: trải hết chiều ngang, căn phải dưới con số — không bị bó trong cột nhãn hẹp.
          if (hint != null && hintEnd)
            Padding(
              padding: const EdgeInsets.only(top: 2),
              child: Text(
                hint!,
                textAlign: TextAlign.end,
                style: TextStyle(color: scheme.onSurfaceVariant, fontSize: 11.5, fontStyle: FontStyle.italic),
              ),
            ),
        ],
      ),
    );
  }
}

class _Chip extends StatelessWidget {
  const _Chip(this.text, this.color);
  final String text;
  final Color color;

  @override
  Widget build(BuildContext context) => Container(
    padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
    decoration: BoxDecoration(color: color.withValues(alpha: 0.14), borderRadius: BorderRadius.circular(20)),
    child: Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Flexible(
          child: Text(
            text,
            softWrap: false,
            overflow: TextOverflow.fade,
            style: TextStyle(color: color, fontSize: 11.5, fontWeight: FontWeight.w700),
          ),
        ),
      ],
    ),
  );
}

class _Note extends StatelessWidget {
  const _Note(this.text, {this.error = false});
  final String text;
  final bool error;

  @override
  Widget build(BuildContext context) {
    final c = error ? AppColors.expense : AppColors.warning;
    return Padding(
      padding: const EdgeInsets.only(top: 6),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(error ? Icons.error_outline_rounded : Icons.info_outline_rounded, size: 16, color: c),
          const SizedBox(width: 6),
          Expanded(
            child: Text(text, style: TextStyle(fontSize: 12.5, color: c)),
          ),
        ],
      ),
    );
  }
}

// ═══════════════════════════════ Tab kỳ thu ═══════════════════════════════

class _PeriodsTab extends ConsumerWidget {
  const _PeriodsTab({required this.d});
  final RentalData d;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final now = DateTime.now();
    final current = d.periodOf(now);
    final cum = cumulativeDiff(d);
    final list = d.periods.reversed.toList();
    final conflicts = occupancyConflictIssues(d);
    // Xoá kỳ bị máy chủ từ chối: kỳ đang ẩn trên máy (tombstone) → hiện để khôi phục
    final rejected = ref
        .read(storeProvider)
        .all(E.rentalPeriods, includeDeleted: true)
        .where((r) => r['propertyId'] == d.property.id && r['deletedAt'] != null && r['_syncError'] != null)
        .toList();
    return ListView(
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 100),
      children: [
        AppCard(
          child: _Kv(
            'Lũy kế chênh lệch',
            '${cum.total > 0 ? '+' : ''}${_vnd(cum.total)}',
            color: cum.total < 0 ? AppColors.expense : (cum.total > 0 ? AppColors.income : null),
            hint: '${cum.settledCount} kỳ đã quyết toán${cum.unsettled.isEmpty ? '' : ' · ${cum.unsettled.length} kỳ chưa quyết toán (không cộng)'}',
          ),
        ),
        for (final r in rejected) _RejectedDeleteCard(rec: r),
        for (final c in conflicts) _IssueCard(c, onAction: (i) => _resolveIssue(context, ref, i)),
        const SizedBox(height: 8),
        if (current == null)
          FilledButton.tonalIcon(
            onPressed: () {
              final p = RentalActions(ref.read(storeProvider)).ensurePeriod(d.property, now);
              _openPeriod(context, d.property.id, p.id);
            },
            icon: const Icon(Icons.playlist_add_rounded),
            label: Text('Mở kỳ ${_month(now).toLowerCase()}'),
          ),
        Align(
          alignment: Alignment.centerRight,
          child: TextButton.icon(
            onPressed: () async {
              final m = await pickDateTime(context, now, withTime: false, title: 'Chọn tháng của kỳ');
              if (m == null || !context.mounted) return;
              final p = RentalActions(ref.read(storeProvider)).ensurePeriod(d.property, m);
              _openPeriod(context, d.property.id, p.id);
            },
            icon: const Icon(Icons.calendar_month_rounded, size: 18),
            label: const Text('Mở kỳ tháng khác'),
          ),
        ),
        for (final (i, p) in list.indexed) _PeriodCard(key: ValueKey('period:${p.id}'), d: d, p: p).stagger(i),
      ],
    );
  }
}

void _openPeriod(BuildContext context, String propertyId, String periodId, {String? section}) => Navigator.of(context).push(
  MaterialPageRoute<void>(
    builder: (_) => RentalPeriodPage(propertyId: propertyId, periodId: periodId, section: section),
  ),
);

class _PeriodCard extends StatelessWidget {
  const _PeriodCard({super.key, required this.d, required this.p});
  final RentalData d;
  final RPeriod p;

  @override
  Widget build(BuildContext context) {
    final f = settlementOf(d, p);
    final sts = d.statementsOf(p.id);
    final issued = sts.where((s) => s.status == RStatement.issued).length;
    final diff = p.isSettled ? (p.settlement?['diff'] as num?)?.toInt() : f.obligationDiff;
    return Padding(
      padding: const EdgeInsets.only(bottom: 10),
      child: AppCard(
        onTap: () => _openPeriod(context, d.property.id, p.id),
        child: Row(
          children: [
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Wrap(
                    spacing: 8,
                    runSpacing: 4,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    children: [
                      Text(_month(p.period), style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 15)),
                      p.isSettled
                          ? const _Chip('Đã quyết toán', AppColors.income)
                          : (p.isCancelled ? const _Chip('Đã hủy', AppColors.expense) : const _Chip('Đang mở', AppColors.transfer)),
                      if (p.syncError != null) const _Chip('Xung đột', AppColors.expense),
                    ],
                  ),
                  const SizedBox(height: 4),
                  Text(
                    '$issued phiếu phát hành · đã thu ${_vnd(f.r + f.rentReceived)}${f.dueRemaining > 0 ? ' · còn ${_vnd(f.dueRemaining)}' : ''}',
                    style: TextStyle(fontSize: 12.5, color: Theme.of(context).colorScheme.onSurfaceVariant),
                  ),
                ],
              ),
            ),
            if (diff != null)
              Text(
                '${diff > 0 ? '+' : ''}${fmtVnd(diff)}',
                style: TextStyle(fontWeight: FontWeight.w800, color: diff < 0 ? AppColors.expense : AppColors.income),
              )
            else
              Text('Tạm tính', style: TextStyle(fontSize: 12, color: Theme.of(context).colorScheme.onSurfaceVariant)),
            _PeriodMenu(d: d, p: p),
          ],
        ),
      ),
    );
  }
}

// ═══════════════════════════════ Trang kỳ ═══════════════════════════════

class RentalPeriodPage extends ConsumerStatefulWidget {
  const RentalPeriodPage({super.key, required this.propertyId, required this.periodId, this.section, this.focusMeterId, this.focusTenantId});
  final String propertyId;
  final String periodId;

  /// Mở thẳng tới một phần: readings | statements | bills | settle.
  final String? section;

  /// Mở từ cảnh báo: cuộn tới và focus ô chỉ số của công tơ này / phiếu của người thuê này.
  final String? focusMeterId;
  final String? focusTenantId;

  @override
  ConsumerState<RentalPeriodPage> createState() => _RentalPeriodPageState();
}

class _RentalPeriodPageState extends ConsumerState<RentalPeriodPage> {
  final _close = <String, TextEditingController>{};
  final _open = <String, TextEditingController>{};
  Map<String, Map<String, int>> manual = {};
  Map<String, List<RLine>> extras = {};
  bool _inited = false;

  /// Công tơ có cảnh báo bất thường người dùng đã xác nhận là đúng.
  final Set<String> _okAnomalies = {};
  bool _issuing = false;
  final _keys = {
    for (final k in const ['readings', 'statements', 'bills', 'settle', 'conflicts']) k: GlobalKey(),
  };
  final _meterKeys = <String, GlobalKey>{};
  final _tenantKeys = <String, GlobalKey>{};
  final _closeFocus = <String, FocusNode>{};
  final _openFocus = <String, FocusNode>{};

  @override
  void initState() {
    super.initState();
    final sec = widget.section;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      if (widget.focusMeterId != null) return _focusMeter(widget.focusMeterId!);
      if (widget.focusTenantId != null) return _focusTenant(widget.focusTenantId!);
      if (sec != null && sec != 'readings') _scrollTo(_keys[sec]);
    });
  }

  @override
  void dispose() {
    for (final c in [..._close.values, ..._open.values]) {
      c.dispose();
    }
    for (final f in [..._closeFocus.values, ..._openFocus.values]) {
      f.dispose();
    }
    super.dispose();
  }

  void _scrollTo(GlobalKey? k) {
    final c = k?.currentContext;
    if (c != null && mounted) Scrollable.ensureVisible(c, duration: const Duration(milliseconds: 380), curve: Curves.easeOutCubic, alignment: 0.1);
  }

  /// Cuộn tới công tơ và focus ô còn thiếu (số đầu nếu chưa có, không thì số mới).
  void _focusMeter(String meterId) {
    _scrollTo(_meterKeys[meterId]);
    final store = ref.read(storeProvider);
    final raw = store.get(E.rentalPeriods, widget.periodId);
    if (raw == null) return;
    final d = RentalData.of(store, widget.propertyId);
    final m = d.meters.where((x) => x.id == meterId).firstOrNull;
    if (m == null || RPeriod(raw).isLocked) return;
    final node = !_hasOpening(d, m, RPeriod(raw)) && (_open[meterId]?.text.trim().isEmpty ?? true) ? _openFocus[meterId] : _closeFocus[meterId];
    Future<void>.delayed(const Duration(milliseconds: 400), () {
      if (mounted) node?.requestFocus();
    });
  }

  void _focusTenant(String tenantId) => _scrollTo(_tenantKeys[tenantId] ?? _keys['statements']);

  late final _focus = _PeriodFocus(meter: _focusMeter, tenant: _focusTenant, conflicts: () => _scrollTo(_keys['conflicts']));

  void _fix(RentalIssue i) => _resolveIssue(context, ref, i, focus: _focus);

  RReading? _closingOf(RentalData d, RMeter m, RPeriod p) {
    final inside =
        d.readings.where((r) => r.meterId == m.id && r.kind == RReading.regular && !r.readOn.isBefore(p.startDate) && !r.readOn.isAfter(p.endDate)).toList()
          ..sort((a, b) => a.readOn.compareTo(b.readOn));
    return inside.lastOrNull;
  }

  bool _hasOpening(RentalData d, RMeter m, RPeriod p) => d.readings.any((r) => r.meterId == m.id && r.readOn.isBefore(p.startDate));

  DateTime _readDay(RentalData d, RPeriod p) {
    final rd = d.property.readingDay;
    if (rd == null) return p.endDate;
    final last = monthEnd(p.period).day;
    return DateTime(p.period.year, p.period.month, rd > last ? last : rd);
  }

  void _init(RentalData d, RPeriod p) {
    if (_inited) return;
    _inited = true;
    for (final m in d.meters.where((m) => !m.archived)) {
      final c = _closingOf(d, m, p);
      _close[m.id] = TextEditingController(text: c == null ? '' : fmtMilli(c.valueMilli));
      _open[m.id] = TextEditingController();
      _closeFocus[m.id] = FocusNode();
      _openFocus[m.id] = FocusNode();
    }
    for (final s in d.statementsOf(p.id).where((s) => s.status == RStatement.draft)) {
      final key = rentalStatementKey(s.tenantId);
      for (final l in s.lines) {
        if (l.kind != 'fee') {
          (extras[s.tenantId] ??= []).add(l);
        } else if (l.manual) {
          (manual[key] ??= {})[l.key] = l.amount;
        }
      }
    }
  }

  /// Chỉ số đang gõ (chưa lưu) → tính thử ngay.
  List<RReading> _pending(RentalData d, RPeriod p) {
    final out = <RReading>[];
    for (final m in d.meters.where((m) => !m.archived)) {
      final c = parseDec(_close[m.id]?.text, maxDecimals: 3);
      final existing = _closingOf(d, m, p);
      if (c.milli != null) {
        out.add(
          RReading({
            'id': existing?.id ?? 'pending-close:${m.id}',
            'meterId': m.id,
            'readOn': isoDay(existing?.readOn ?? _readDay(d, p)),
            'readingKind': 1,
            'value': milliToJson(c.milli!),
          }),
        );
      }
      final o = parseDec(_open[m.id]?.text, maxDecimals: 3);
      if (o.milli != null && !_hasOpening(d, m, p)) {
        out.add(
          RReading({
            'id': 'pending-open:${m.id}',
            'meterId': m.id,
            'readOn': isoDay(p.startDate.subtract(const Duration(days: 1))),
            'readingKind': 1,
            'value': milliToJson(o.milli!),
          }),
        );
      }
    }
    return out;
  }

  bool _readingsDirty(RentalData d, RPeriod p) {
    for (final m in d.meters.where((m) => !m.archived)) {
      final c = parseDec(_close[m.id]?.text);
      final e = _closingOf(d, m, p);
      if (c.milli != null && c.milli != e?.valueMilli) return true;
      if (!c.isEmpty && c.milli == null) return true;
      if (!_hasOpening(d, m, p) && parseDec(_open[m.id]?.text).milli != null) return true;
    }
    return false;
  }

  void _saveReadings(RentalData d, RPeriod p) {
    final a = RentalActions(ref.read(storeProvider));
    for (final m in d.meters.where((m) => !m.archived)) {
      final o = parseDec(_open[m.id]?.text);
      if (o.error != null) throw StateError('${m.name}: ${o.error}');
      if (o.milli != null && !_hasOpening(d, m, p)) {
        a.saveReading(meterId: m.id, day: p.startDate.subtract(const Duration(days: 1)), milli: o.milli!, note: 'Số đầu kỳ');
        _open[m.id]!.clear();
      }
      final c = parseDec(_close[m.id]?.text);
      if (c.error != null) throw StateError('${m.name}: ${c.error}');
      final e = _closingOf(d, m, p);
      if (c.milli != null && c.milli != e?.valueMilli) {
        a.saveReading(meterId: m.id, day: e?.readOn ?? _readDay(d, p), milli: c.milli!, existingId: e?.id);
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final store = ref.watchTables(rentalTables);
    final raw = store.get(E.rentalPeriods, widget.periodId);
    if (raw == null) {
      return Scaffold(
        appBar: AppBar(),
        body: const EmptyState(icon: Icons.event_busy_rounded, title: 'Kỳ không còn'),
      );
    }
    final p = RPeriod(raw);
    final d = RentalData.of(store, widget.propertyId);
    _init(d, p);
    final pending = _pending(d, p);
    final preview = previewPeriod(d, p.period, manual: manual, extras: extras, pendingReadings: pending);
    final dirty = _readingsDirty(d, p);
    final settled = p.isLocked;
    final anomalies = usageAnomalies(d, p.period, preview.usages, absMilli: rentalAnomalyMilli(store));
    // Lỗi theo từng phiếu hiện ngay trong phiếu → ở đầu trang chỉ hiện cảnh báo cấp kỳ (không lặp)
    final issues = periodIssues(
      d,
      p,
      preview,
      anomalies: anomalies,
      confirmedAnomalies: _okAnomalies,
      skipTenants: {for (final sp in preview.statements) sp.tenant.id},
    ).where((i) => i.code != 'sync_conflict').toList();
    final conflicts = <(String, Map<String, dynamic>)>[
      if (p.syncError != null) (E.rentalPeriods, p.m),
      for (final s in d.statementsOf(p.id).where((s) => s.syncError != null)) (E.rentalStatements, s.m),
      for (final b in d.billsOf(p.id).where((b) => b.m['_syncError'] != null)) (E.rentalBills, b.m),
      for (final a in d.allocations.where((a) => a.periodId == p.id && a.m['_syncError'] != null)) (E.rentalAllocations, a.m),
    ];
    return PopScope(
      canPop: !dirty,
      onPopInvokedWithResult: (did, _) async {
        if (did) return;
        final leave = await confirm(context, 'Bỏ chỉ số chưa lưu?', message: 'Chỉ số vừa nhập chưa được lưu.', ok: 'Bỏ', danger: true);
        if (leave && context.mounted) {
          for (final c in [..._close.values, ..._open.values]) {
            c.clear();
          }
          setState(() {});
          Navigator.of(context).pop();
        }
      },
      child: Scaffold(
        appBar: AppBar(
          title: Text('${d.property.name} · ${_month(p.period).toLowerCase()}'),
          actions: [
            if (store.isDirty(E.rentalPeriods, p.id)) const Padding(padding: EdgeInsets.only(right: 4), child: _Chip('Chờ đồng bộ', AppColors.warning)),
            _PeriodMenu(d: d, p: p, inPage: true),
          ],
        ),
        body: ListView(
          padding: const EdgeInsets.fromLTRB(16, 8, 16, 120),
          children: [
            SizedBox(key: _keys['conflicts']),
            for (final (entity, rec) in conflicts) _ConflictCard(entity: entity, rec: rec),
            if (p.isCancelled)
              const _Note('Kỳ đã hủy — phiếu đã phát hành được giữ trong lịch sử. Mở lại kỳ (menu ⋯, cần lý do) nếu phải lập phiếu mới.')
            else if (settled)
              const _Note('Kỳ đã quyết toán — số liệu đã khoá. Mở lại kỳ (cần lý do) nếu phải điều chỉnh.')
            else
              for (final i in issues) _IssueCard(i, onAction: _fix),
            SectionTitle('1. Chỉ số công tơ', key: _keys['readings'], trailing: Text(Fmt.date(_readDay(d, p)))),
            _readingsCard(d, p, preview, settled, dirty, anomalies),
            SectionTitle('2. Phiếu thu', key: _keys['statements']),
            if (preview.statements.isEmpty && d.statementsOf(p.id).isEmpty) const AppCard(child: Text('Chưa có người thuê trong kỳ. Thêm ở tab "Người thuê".')),
            for (final sp in preview.statements)
              _StatementCard(
                key: _tenantKeys.putIfAbsent(sp.tenant.id, GlobalKey.new),
                d: d,
                p: p,
                sp: sp,
                dirtyReadings: dirty,
                onManual: _setManual,
                onExtra: _addExtra,
                onRemoveExtra: _removeExtra,
                onFix: _fix,
                onIssue: _issuing ? null : (sp, {RStatement? revise, String? reason}) => _issue(sp, anomalies, revise: revise, reason: reason),
              ),
            // Phiếu của người không còn trong kỳ (đã huỷ / đổi phạm vi) hoặc của thế hệ trước (kỳ đã huỷ rồi mở lại) vẫn hiện
            // để theo dõi tiền đã nhận / lịch sử
            for (final s
                in d
                    .statementsOf(p.id)
                    .where((s) => s.id != rentalStatementIdFor(p, s.tenantId) || preview.statements.every((sp) => sp.tenant.id != s.tenantId)))
              _StatementCard(d: d, p: p, saved: s, dirtyReadings: dirty, onManual: _setManual, onExtra: _addExtra, onRemoveExtra: _removeExtra),
            SectionTitle('3. Hoá đơn nhà cung cấp', key: _keys['bills']),
            _BillsCard(d: d, p: p),
            SectionTitle('4. Quyết toán', key: _keys['settle']),
            _SettlementCard(d: d, p: p),
          ],
        ),
      ),
    );
  }

  /// Phát hành / sửa phiếu trực tiếp (không cần bấm "Lưu chỉ số" trước): lưu chỉ số đang nhập → tính lại trên dữ liệu mới nhất
  /// → nếu tổng khác số đang xem thì hỏi lại → xác nhận tiêu thụ bất thường → ghi snapshot phiếu. Khoá nút khi đang chạy (chống bấm đúp).
  Future<void> _issue(StatementPreview shown, Map<String, String> anomalies, {RStatement? revise, String? reason}) async {
    if (_issuing) return;
    setState(() => _issuing = true);
    try {
      final store = ref.read(storeProvider);
      final p0 = RPeriod(store.get(E.rentalPeriods, widget.periodId)!);
      var d = RentalData.of(store, widget.propertyId);
      // Bất thường trên các công tơ thuộc phiếu này mà chưa xác nhận
      final meterIds = {
        for (final l in shown.lines)
          for (final m in (l.detail['meters'] as List?)?.cast<Map>() ?? const <Map>[]) m['meterId'] as String,
      };
      final pending = [
        for (final e in anomalies.entries)
          if (meterIds.contains(e.key) && !_okAnomalies.contains(e.key)) e,
      ];
      if (pending.isNotEmpty) {
        final ok = await confirm(
          context,
          'Tiêu thụ bất thường',
          message:
              '${pending.map((e) => '• ${d.meters.where((m) => m.id == e.key).firstOrNull?.name ?? ''}: ${e.value}').join('\n')}\n\nSố liệu đúng và vẫn phát hành?',
          ok: 'Đúng, phát hành',
        );
        if (!ok || !mounted) return;
        _okAnomalies.addAll(pending.map((e) => e.key));
      }
      if (_readingsDirty(d, p0)) {
        _saveReadings(d, p0);
        d = RentalData.of(store, widget.propertyId);
      }
      final fresh = previewPeriod(d, p0.period, manual: manual, extras: extras).statements.where((x) => x.tenant.id == shown.tenant.id).firstOrNull;
      if (fresh == null) throw StateError('Người thuê không còn trong kỳ');
      if (fresh.blockers.isNotEmpty) throw StateError(fresh.blockers.first);
      if (fresh.total != shown.total && mounted) {
        final ok = await confirm(
          context,
          'Tổng phiếu đã thay đổi',
          message: 'Đang xem ${_vnd(shown.total)}, tính lại trên dữ liệu mới nhất ra ${_vnd(fresh.total)}. Phát hành với số mới?',
        );
        if (!ok || !mounted) return;
      }
      final a = RentalActions(store);
      if (revise != null) {
        a.revise(revise, fresh, reason: reason ?? '');
      } else {
        a.issue(p0, fresh, dueDate: _dueOf(d, p0));
      }
      if (mounted) showToast(context, revise != null ? 'Đã sửa phiếu (phiên bản mới)' : 'Đã phát hành phiếu ${_vnd(fresh.total)}');
    } catch (e) {
      if (mounted) showToast(context, e is StateError ? e.message : (e is ArgumentError ? '${e.message}' : '$e'), error: true);
    } finally {
      if (mounted) setState(() => _issuing = false);
    }
  }

  DateTime? _dueOf(RentalData d, RPeriod p) {
    final dd = d.property.dueDay;
    if (dd == null) return null;
    final m = DateTime(p.period.year, p.period.month + 1);
    final last = monthEnd(m).day;
    return DateTime(m.year, m.month, dd > last ? last : dd);
  }

  void _setManual(String tenantId, String lineKey, int? v) => setState(() {
    final m = manual[rentalStatementKey(tenantId)] ??= {};
    v == null ? m.remove(lineKey) : m[lineKey] = v;
  });

  void _addExtra(String tenantId, RLine l) => setState(() => (extras[tenantId] ??= []).add(l));
  void _removeExtra(String tenantId, String key) => setState(() => extras[tenantId]?.removeWhere((l) => l.key == key));

  Widget _readingsCard(RentalData d, RPeriod p, PeriodPreview preview, bool settled, bool dirty, Map<String, String> anomalies) {
    final scheme = Theme.of(context).colorScheme;
    final floorOrder = {for (final f in d.floors) f.id: f.sortOrder};
    final meters = d.meters.where((m) => !m.archived).toList()
      ..sort((a, b) {
        final c = (floorOrder[a.floorId] ?? 1 << 20).compareTo(floorOrder[b.floorId] ?? 1 << 20);
        return c != 0 ? c : a.sortOrder.compareTo(b.sortOrder);
      });
    if (meters.isEmpty) return const AppCard(child: Text('Chưa có công tơ. Thêm ở Quản lý › Công tơ.'));
    RFee? feeOf(int type) => d.fees.where((f) => f.appliesTo(p.period) && f.method == RFee.meter && (f.meterType ?? RMeter.electric) == type).firstOrNull;
    // Tổng cả nhà (mọi công tơ tính tiền) và phần thực tính vào phiếu người thuê — khác nhau khi có tầng trống / chủ nhà dùng
    var houseCons = 0, houseMoney = 0;
    final unitOf = <String>{};
    for (final u in preview.usages.where((u) => u.error == null && u.meter.type == RMeter.electric)) {
      houseCons += u.consumptionMilli;
      unitOf.add(u.meter.unit);
      final f = feeOf(RMeter.electric);
      if (f != null) houseMoney += moneyOf(u.consumptionMilli, f.meterPriceFor(p.period, u.meter.id));
    }
    final billed = preview.statements.fold<int>(
      0,
      (a, sp) => a + sp.lines.where((l) => l.group == 1 && (l.detail['meters'] != null)).fold<int>(0, (b, l) => b + l.amount),
    );
    return AppCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          for (final m in meters)
            Builder(
              builder: (_) {
                final u = preview.usages.where((u) => u.meter.id == m.id).firstOrNull;
                final hasOpen = _hasOpening(d, m, p);
                final ce = parseDec(_close[m.id]!.text).error;
                final oe = parseDec(_open[m.id]!.text).error;
                final fee = m.billing ? feeOf(m.type) : null;
                final price = fee?.meterPriceFor(p.period, m.id);
                final own = fee != null && fee.meterPricesFor(p.period).containsKey(m.id);
                final ok = u != null && u.error == null && ce == null && oe == null;
                final anomaly = anomalies[m.id];
                return Padding(
                  key: _meterKeys.putIfAbsent(m.id, GlobalKey.new),
                  padding: const EdgeInsets.only(bottom: 14),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          Expanded(
                            child: Text('${d.floor(m.floorId)?.name ?? 'Chung'} · ${m.name}', style: const TextStyle(fontWeight: FontWeight.w700)),
                          ),
                          if (!m.billing) const _Chip('Chỉ đối chiếu', AppColors.transfer),
                        ],
                      ),
                      const SizedBox(height: 6),
                      FieldPair(
                        gap: 10,
                        minWidth: 240,
                        first: hasOpen
                            ? InputDecorator(
                                decoration: InputDecoration(
                                  labelText: 'Số cũ',
                                  isDense: true,
                                  helperText: u?.opening == null ? null : Fmt.date(u!.opening!.readOn),
                                ),
                                child: Text(u?.opening == null ? '—' : fmtMilli(u!.opening!.valueMilli)),
                              )
                            : TextField(
                                controller: _open[m.id],
                                focusNode: _openFocus[m.id],
                                enabled: !settled,
                                textInputAction: TextInputAction.next,
                                keyboardType: const TextInputType.numberWithOptions(decimal: true),
                                onChanged: (_) => setState(() {}),
                                decoration: InputDecoration(labelText: 'Số đầu (cuối kỳ trước)', isDense: true, errorText: oe),
                              ),
                        second: TextField(
                          controller: _close[m.id],
                          focusNode: _closeFocus[m.id],
                          enabled: !settled,
                          textInputAction: TextInputAction.next,
                          keyboardType: const TextInputType.numberWithOptions(decimal: true),
                          onChanged: (_) => setState(() {}),
                          decoration: InputDecoration(labelText: 'Số mới', isDense: true, suffixText: m.unit, errorText: ce),
                        ),
                      ),
                      const SizedBox(height: 4),
                      // Thành tiền ngay dưới ô nhập (tính bằng engine phần nghìn, chưa lưu gì)
                      AnimatedSwitcher(
                        duration: const Duration(milliseconds: 180),
                        child: Text(
                          key: ValueKey('${u?.consumptionMilli}-$price-$ok'),
                          !ok
                              ? (_close[m.id]!.text.trim().isEmpty ? 'Chưa nhập số mới' : 'Chưa đủ dữ liệu để tính')
                              : fee == null
                              ? '${fmtMilli(u.consumptionMilli)} ${m.unit}${m.billing ? ' · chưa có giá' : ' · không tính tiền'}'
                              : '${fmtMilli(u.consumptionMilli)} ${m.unit} × ${fmtMilli(price!, group: true)} đ ${own ? '(giá riêng)' : '(giá chung)'} = ${_vnd(moneyOf(u.consumptionMilli, price))}',
                          style: TextStyle(
                            fontSize: 13,
                            fontWeight: ok && fee != null ? FontWeight.w700 : FontWeight.w500,
                            color: ok && fee != null ? scheme.primary : scheme.onSurfaceVariant,
                          ),
                        ),
                      ),
                      if (u?.error != null && ce == null && oe == null && _close[m.id]!.text.trim().isNotEmpty) _Note(u!.error!, error: true),
                      if (u?.warning != null) _Note(u!.warning!),
                      for (final sg in u?.segments.where((x) => x.note != null) ?? const <MeterSegment>[])
                        _Note('${sg.note}: ${fmtMilli(sg.consumptionMilli)} ${m.unit}'),
                      if (anomaly != null && ok)
                        Row(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Expanded(child: _Note(anomaly, error: !_okAnomalies.contains(m.id))),
                            TextButton(
                              onPressed: () => setState(() => _okAnomalies.contains(m.id) ? _okAnomalies.remove(m.id) : _okAnomalies.add(m.id)),
                              child: Text(_okAnomalies.contains(m.id) ? 'Đã xác nhận' : 'Số đúng'),
                            ),
                          ],
                        ),
                    ],
                  ),
                );
              },
            ),
          if (houseCons > 0) ...[
            const Divider(height: 8),
            _Kv('Điện cả nhà', '${fmtMilli(houseCons)} ${unitOf.length == 1 ? unitOf.first : 'kWh'} · ${_vnd(houseMoney)}'),
            if (billed != houseMoney) _Kv('Tính vào phiếu người thuê', _vnd(billed), hint: 'Khác điện cả nhà: tầng trống / chủ nhà dùng / thiếu dữ liệu'),
          ],
          AnimatedSize(
            duration: const Duration(milliseconds: 220),
            curve: Curves.easeOutCubic,
            child: dirty && !settled
                ? Padding(
                    padding: const EdgeInsets.only(top: 8),
                    child: FilledButton.icon(
                      onPressed: () => _run(context, () {
                        _saveReadings(d, p);
                        setState(() {});
                      }, ok: 'Đã lưu chỉ số'),
                      icon: const Icon(Icons.save_rounded),
                      label: const Text('Lưu chỉ số (nháp)'),
                    ),
                  )
                : const SizedBox(width: double.infinity),
          ),
        ],
      ),
    );
  }
}

/// Ngưỡng cảnh báo tiêu thụ bất thường (kWh / m³ một kỳ) — cấu hình ở Quản lý › Nhà & tầng.
int rentalAnomalyMilli(LocalStore store) => parseDec(store.meta('rental.anomalyKwh')).milli ?? rentalDefaultAnomalyMilli;

/// Nút đi tới cấu hình giá / khoản phí khi thiếu — trang kỳ vẫn mở phía sau nên số đang nhập được giữ.
class _ConfigCta extends StatelessWidget {
  const _ConfigCta({required this.d});
  final RentalData d;

  @override
  Widget build(BuildContext context) {
    final elec = d.fees.where((f) => !f.archived && f.method == RFee.meter && (f.meterType ?? RMeter.electric) == RMeter.electric).firstOrNull;
    return Padding(
      padding: const EdgeInsets.only(top: 6),
      child: Wrap(
        spacing: 8,
        children: [
          if (elec == null)
            FilledButton.tonalIcon(
              onPressed: () => _sheet<void>(context, _FeeSheet(d: d, presetElectric: true)),
              icon: const Icon(Icons.bolt_rounded, size: 18),
              label: const Text('Đặt giá điện'),
            ),
          OutlinedButton.icon(
            onPressed: () => Navigator.of(context).push(
              MaterialPageRoute<void>(
                builder: (_) => RentalSettingsPage(propertyId: d.property.id, section: 'fees'),
              ),
            ),
            icon: const Icon(Icons.tune_rounded, size: 18),
            label: const Text('Đơn giá & khoản phí'),
          ),
        ],
      ),
    );
  }
}

class _ConflictCard extends ConsumerWidget {
  const _ConflictCard({required this.entity, required this.rec});
  final String entity;
  final Map<String, dynamic> rec;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final a = RentalActions(ref.read(storeProvider));
    final reason = rec['_syncError'] as String? ?? '';
    final label = switch (reason) {
      'revision_conflict' => 'Máy khác đã sửa bản ghi này (phiên bản mới hơn)',
      'allocation_exceeds' => 'Tổng phân bổ vượt số tiền của giao dịch',
      'rental_total' => 'Tổng phiếu không khớp các dòng',
      'rental_locked' => 'Bản ghi đã có tiền / đã phát hành / đã quyết toán trên máy khác — không xoá hay huỷ được',
      'rental_deleted' => 'Kỳ hoặc nhà đã bị xoá trên thiết bị khác — bản này không được khôi phục tự động',
      _ => 'Máy chủ từ chối: $reason',
    };
    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: AppCard(
        color: AppColors.expense.withValues(alpha: 0.10),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                const Icon(Icons.sync_problem_rounded, color: AppColors.expense),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(label, style: const TextStyle(fontWeight: FontWeight.w700)),
                ),
              ],
            ),
            const SizedBox(height: 4),
            const Text('Bản trên máy được giữ nguyên, chưa ghi đè. Chọn cách xử lý:', style: TextStyle(fontSize: 12.5)),
            Row(
              mainAxisAlignment: MainAxisAlignment.end,
              children: [
                TextButton(onPressed: () => a.takeServerVersion(entity, rec['id'] as String), child: const Text('Lấy bản máy chủ')),
                if (reason == 'revision_conflict') FilledButton.tonal(onPressed: () => a.keepLocalVersion(entity, rec), child: const Text('Giữ bản máy')),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

// ─────────────── Phiếu ───────────────

class _StatementCard extends ConsumerWidget {
  const _StatementCard({
    super.key,
    this.onFix,
    required this.d,
    required this.p,
    this.sp,
    this.saved,
    required this.dirtyReadings,
    required this.onManual,
    required this.onExtra,
    required this.onRemoveExtra,
    this.onIssue,
  });
  final RentalData d;
  final RPeriod p;

  /// Phát hành / sửa phiếu qua trang kỳ (lưu chỉ số + tính lại + xác nhận). null = đang xử lý.
  final Future<void> Function(StatementPreview sp, {RStatement? revise, String? reason})? onIssue;
  final StatementPreview? sp;
  final RStatement? saved;
  final bool dirtyReadings;
  final void Function(String tenantId, String lineKey, int? v) onManual;
  final void Function(String tenantId, RLine l) onExtra;
  final void Function(String tenantId, String key) onRemoveExtra;

  /// Mở đúng chỗ sửa của một lỗi chặn phát hành.
  final void Function(RentalIssue)? onFix;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final store = ref.read(storeProvider);
    final a = RentalActions(store);
    final scheme = Theme.of(context).colorScheme;
    final tenantId = sp?.tenant.id ?? saved!.tenantId;
    final sid = rentalStatementIdFor(p, tenantId);
    final rec = saved?.m ?? store.get(E.rentalStatements, sid);
    final s = rec == null || rec['deletedAt'] != null ? null : RStatement(rec);
    final locked = s != null && s.status != RStatement.draft;
    final lines = locked || sp == null ? s!.lines : sp!.lines;
    final total = lines.fold<int>(0, (x, l) => x + l.amount);
    final paid = s == null ? 0 : d.paidTo(s.id);
    final fullyPaid = s != null && s.status == RStatement.issued && s.total > 0 && paid >= s.total;
    final changed = locked && s.status == RStatement.issued && sp != null && jsonEncode([for (final l in sp!.lines) l.toJson()]) != s.m['linesJson'];
    final blockers = sp?.blockers ?? const <String>[];
    final editable = !p.isLocked && !locked;
    final tenant = d.tenants[tenantId];
    final debt = previousDebt(d, tenantId, p.period);

    return Padding(
      padding: const EdgeInsets.only(bottom: 10),
      child: AppCard(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                Expanded(
                  child: Text(tenant?.name ?? 'Người thuê', style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 15.5)),
                ),
                // Nhiều chip trên màn hẹp → xuống dòng thay vì tràn
                Flexible(
                  child: Wrap(
                    alignment: WrapAlignment.end,
                    spacing: 6,
                    runSpacing: 4,
                    children: [
                      if (s != null && store.isDirty(E.rentalStatements, s.id)) const _Chip('Chờ đồng bộ', AppColors.warning),
                      _Chip(s == null ? 'Dự kiến' : '${RStatement.statusLabels[s.status]}${s.revision > 1 ? ' · v${s.revision}' : ''}', switch (s?.status) {
                        RStatement.issued => AppColors.income,
                        RStatement.cancelled => AppColors.expense,
                        _ => scheme.onSurfaceVariant,
                      }),
                      // Tiền ưu tiên hơn trạng thái gửi: thu đủ rồi thì chỉ báo "Đã thu đủ" (thời điểm gửi vẫn xem ở dòng dưới khối tiền)
                      if (fullyPaid)
                        const _Chip('Đã thu đủ', AppColors.income)
                      else if (s != null && s.status == RStatement.issued && s.sentAt != null)
                        _Chip('Đã gửi phiếu', scheme.onSurfaceVariant),
                    ],
                  ),
                ),
                if (s != null && s.status == RStatement.issued) _SentMenu(s: s),
              ],
            ),
            const SizedBox(height: 8),
            for (final l in lines) _lineRow(context, l, tenantId, editable),
            if (editable)
              Align(
                alignment: Alignment.centerLeft,
                child: TextButton.icon(
                  onPressed: () => _extraDialog(context, tenantId),
                  icon: const Icon(Icons.add_rounded, size: 18),
                  label: const Text('Phát sinh / giảm trừ'),
                ),
              ),
            const SizedBox(height: 8),
            // Khối tổng: nền nhẹ bo góc để tách khỏi danh sách dòng phí phía trên.
            Container(
              padding: const EdgeInsets.fromLTRB(12, 8, 12, 8),
              decoration: BoxDecoration(color: scheme.onSurface.withValues(alpha: 0.04), borderRadius: BorderRadius.circular(12)),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  _Kv('Tổng cộng', _vnd(total), bold: true, hint: vndInWords(total), hintEnd: true),
                  if (debt > 0) _Kv('Nợ kỳ trước (tính riêng)', _vnd(debt), color: AppColors.expense),
                  if (s != null && s.status != RStatement.draft) ...[
                    Divider(height: 12, color: scheme.outlineVariant.withValues(alpha: 0.5)),
                    _Kv('Đã thu', _vnd(paid), color: AppColors.income),
                    if (s.status == RStatement.issued && paid < s.total) _Kv('Còn phải thu', _vnd(s.total - paid), color: AppColors.expense, bold: true),
                    if (fullyPaid) const _Kv('Còn phải thu', 'Đã thu đủ', color: AppColors.income, bold: true),
                    if (paid > (s.status == RStatement.issued ? s.total : 0))
                      _Kv('Thu thừa', _vnd(paid - (s.status == RStatement.issued ? s.total : 0)), color: AppColors.warning),
                  ],
                ],
              ),
            ),
            // Trạng thái gửi tách khỏi khối tiền: chỉ là ghi nhận người dùng tự gửi phiếu ngoài app
            if (s != null && s.status != RStatement.draft && s.sentAt != null)
              Padding(
                padding: const EdgeInsets.only(top: 6, left: 4),
                child: Text('Phiếu đã gửi · xác nhận lúc ${Fmt.dateTime(s.sentAt!.toLocal())}', style: TextStyle(fontSize: 12, color: scheme.onSurfaceVariant)),
              ),
            if (editable)
              if (sp != null && sp!.issues.isNotEmpty)
                for (final i in sp!.issues) _IssueCard(i, onAction: onFix)
              else
                for (final b in blockers) _Note(b, error: true),
            if (changed && !p.isLocked) const _Note('Số liệu đã đổi so với phiếu đã phát hành — dùng "Sửa phiếu" để tạo phiên bản mới.'),
            const SizedBox(height: 12),
            // Hành động xếp theo thứ bậc: nút chính trải ngang, nút phụ chia đều 2 cột, thao tác nguy hiểm tách riêng nhỏ gọn.
            AnimatedSize(
              duration: const Duration(milliseconds: 220),
              curve: Curves.easeOutCubic,
              alignment: Alignment.topCenter,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  if (editable && sp != null)
                    Row(
                      children: [
                        Expanded(
                          child: OutlinedButton(
                            style: _actStyle,
                            onPressed: () => _run(context, () => a.saveDraft(p, sp!), ok: 'Đã lưu nháp'),
                            child: const Text('Lưu nháp'),
                          ),
                        ),
                        const SizedBox(width: 8),
                        Expanded(
                          child: FilledButton(
                            style: _actStyle,
                            onPressed: blockers.isNotEmpty || onIssue == null
                                ? null
                                : () async {
                                    if (!await confirm(
                                      context,
                                      'Phát hành phiếu ${_vnd(sp!.total)}?',
                                      message:
                                          '${dirtyReadings ? 'Chỉ số đang nhập sẽ được lưu cùng lúc. ' : ''}Phiếu sẽ được khoá số liệu. Không tạo giao dịch.',
                                    )) {
                                      return;
                                    }
                                    await onIssue!(sp!);
                                  },
                            child: const Text('Phát hành'),
                          ),
                        ),
                      ],
                    ),
                  if (s != null && s.status == RStatement.issued) ...[
                    if (!p.isLocked && paid < s.total) ...[
                      FilledButton.icon(
                        style: _actStyle,
                        onPressed: () => _sheet<void>(
                          context,
                          _PaymentSheet(
                            property: d.property,
                            period: p,
                            targetType: RAllocation.toStatement,
                            targetId: s.id,
                            suggested: s.total - paid,
                            title: 'Thu tiền — ${tenant?.name ?? ''}',
                          ),
                        ),
                        icon: const Icon(Icons.payments_rounded, size: 18),
                        label: const Text('Thu tiền'),
                      ),
                      const SizedBox(height: 8),
                    ],
                    if (!p.isLocked && changed && sp != null) ...[
                      FilledButton.tonal(
                        style: _actStyle,
                        onPressed: sp!.blockers.isNotEmpty || onIssue == null
                            ? null
                            : () async {
                                final r = await _askReason(context, 'Sửa phiếu (${_vnd(s.total)} → ${_vnd(sp!.total)})', ok: 'Tạo phiên bản mới');
                                if (r != null && context.mounted) await onIssue!(sp!, revise: s, reason: r);
                              },
                        child: const Text('Sửa phiếu'),
                      ),
                      const SizedBox(height: 8),
                    ],
                    // Sao chép KHÔNG tự xác nhận đã gửi (người dùng tự dán / gửi qua Zalo, tin nhắn) — xác nhận ở menu ⋮ của phiếu
                    OutlinedButton.icon(
                      style: _actStyle,
                      onPressed: () async {
                        await Clipboard.setData(ClipboardData(text: statementShareText(d, s, period: p)));
                        if (context.mounted) showToast(context, 'Đã sao chép phiếu — dán vào Zalo / tin nhắn để gửi cho khách');
                      },
                      icon: const Icon(Icons.copy_rounded, size: 18),
                      label: const _Fit('Sao chép phiếu'),
                    ),
                    if (!p.isLocked)
                      Align(
                        child: TextButton.icon(
                          style: TextButton.styleFrom(foregroundColor: AppColors.expense, visualDensity: VisualDensity.compact),
                          onPressed: () async {
                            final r = await _askReason(context, 'Huỷ phiếu', ok: 'Huỷ phiếu', danger: true);
                            if (r != null && context.mounted) _run(context, () => a.cancel(s, reason: r), ok: 'Đã huỷ phiếu (tiền đã nhận vẫn giữ nguyên)');
                          },
                          icon: const Icon(Icons.block_rounded, size: 16),
                          label: const Text('Huỷ phiếu', style: TextStyle(fontSize: 13)),
                        ),
                      ),
                  ],
                ],
              ),
            ),
            if (s != null) _Payments(d: d, targetId: s.id, locked: p.isLocked),
            if (s != null && s.history.isNotEmpty)
              Theme(
                data: Theme.of(context).copyWith(dividerColor: Colors.transparent),
                child: ExpansionTile(
                  tilePadding: EdgeInsets.zero,
                  title: Text('Lịch sử (${s.history.length})', style: const TextStyle(fontSize: 13)),
                  children: [
                    for (final h in s.history.reversed)
                      Align(
                        alignment: Alignment.centerLeft,
                        child: Padding(
                          padding: const EdgeInsets.only(bottom: 4),
                          child: Text(
                            '${Fmt.dateTime(DateTime.tryParse('${h['at']}')?.toLocal() ?? DateTime.now())} · ${_actionLabel(h['action'])}'
                            '${h['from'] != null ? ' ${fmtVnd((h['from'] as num).round())} →' : ''}${h['total'] != null ? ' ${_vnd((h['total'] as num).round())}' : ''}'
                            '${h['reason'] != null ? ' — ${h['reason']}' : ''}',
                            style: TextStyle(fontSize: 12, color: scheme.onSurfaceVariant),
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

  static String _actionLabel(Object? a) => switch (a) {
    'issue' => 'Phát hành',
    'revise' => 'Sửa',
    'cancel' => 'Huỷ',
    'settle' => 'Quyết toán',
    'reopen' => 'Mở lại',
    'delete' => 'Xoá kỳ',
    'recreate' => 'Tạo lại kỳ',
    _ => '$a',
  };

  Widget _lineRow(BuildContext context, RLine l, String tenantId, bool editable) {
    final scheme = Theme.of(context).colorScheme;
    final meters = (l.detail['meters'] as List?)?.cast<Map>() ?? const [];
    final isExtra = l.kind != 'fee';
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 3),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(
                child: Text('${l.name}${l.manual && !isExtra ? ' ✎' : ''}', style: TextStyle(color: l.missing != null ? AppColors.expense : null)),
              ),
              Text(_vnd(l.amount), style: const TextStyle(fontWeight: FontWeight.w600)),
              if (editable && (l.manual || l.missing != null || l.templateId != null) && !isExtra)
                IconButton(
                  visualDensity: VisualDensity.compact,
                  tooltip: 'Sửa số tiền',
                  onPressed: () => _amountDialog(context, l, tenantId),
                  icon: const Icon(Icons.edit_rounded, size: 16),
                ),
              if (editable && isExtra)
                IconButton(
                  visualDensity: VisualDensity.compact,
                  onPressed: () => onRemoveExtra(tenantId, l.key),
                  icon: const Icon(Icons.close_rounded, size: 16),
                ),
            ],
          ),
          for (final m in meters)
            Text(
              '   ${m['floor'] ?? m['meter']}: ${fmtMilli(milliOf(m['old']))} → ${fmtMilli(milliOf(m['new']))} = ${fmtMilli(milliOf(m['consumption']))} ${m['unit']} × ${fmtMilli(milliOf(m['unitPrice'] ?? l.detail['unitPrice']), group: true)}',
              style: TextStyle(fontSize: 12, color: scheme.onSurfaceVariant),
            ),
          if (l.detail['qty'] != null && l.detail['qty'] != 1)
            Text(
              '   ${l.detail['qty']} ${l.detail['basis']} × ${fmtVnd((l.detail['unitPrice'] as num).round())}',
              style: TextStyle(fontSize: 12, color: scheme.onSurfaceVariant),
            ),
        ],
      ),
    );
  }

  Future<void> _amountDialog(BuildContext context, RLine l, String tenantId) async {
    final c = TextEditingController(text: l.missing == null ? fmtVnd(l.amount) : '');
    final r = await showDialog<(bool, int?)>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(l.name),
        content: TextField(
          controller: c,
          autofocus: true,
          keyboardType: TextInputType.number,
          inputFormatters: const [ThousandsInputFormatter()],
          decoration: const InputDecoration(labelText: 'Số tiền', suffixText: 'đ'),
        ),
        actions: [
          if (l.manual) TextButton(onPressed: () => Navigator.pop(ctx, (true, null)), child: const Text('Tính lại tự động')),
          TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Huỷ')),
          FilledButton(onPressed: () => Navigator.pop(ctx, (true, parseVnd(c.text))), child: const Text('Lưu')),
        ],
      ),
    );
    c.dispose();
    if (r != null && r.$1) onManual(tenantId, l.key, r.$2);
  }

  Future<void> _extraDialog(BuildContext context, String tenantId) async {
    final name = TextEditingController();
    final amount = TextEditingController();
    var discount = false;
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, set) => AlertDialog(
          title: const Text('Khoản phát sinh'),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              SegmentedButton<bool>(
                segments: const [
                  ButtonSegment(value: false, label: Text('Thu thêm')),
                  ButtonSegment(value: true, label: Text('Giảm trừ')),
                ],
                selected: {discount},
                onSelectionChanged: (v) => set(() => discount = v.first),
              ),
              const SizedBox(height: 8),
              TextField(
                controller: name,
                decoration: const InputDecoration(labelText: 'Nội dung'),
              ),
              TextField(
                controller: amount,
                keyboardType: TextInputType.number,
                inputFormatters: const [ThousandsInputFormatter()],
                decoration: const InputDecoration(labelText: 'Số tiền', suffixText: 'đ'),
              ),
            ],
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Huỷ')),
            FilledButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('Thêm')),
          ],
        ),
      ),
    );
    final v = parseVnd(amount.text);
    if (ok == true && v != null && v > 0 && name.text.trim().isNotEmpty) {
      onExtra(tenantId, RLine(key: 'extra:${newId()}', name: name.text.trim(), group: 9, amount: discount ? -v : v, kind: discount ? 'discount' : 'extra'));
    }
    name.dispose();
    amount.dispose();
  }
}

/// Các khoản thu / chi thật đã phân bổ cho phiếu / hoá đơn.
class _Payments extends ConsumerWidget {
  const _Payments({required this.d, required this.targetId, required this.locked});
  final RentalData d;
  final String targetId;
  final bool locked;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final list = d.allocations.where((a) => a.targetId == targetId).toList();
    if (list.isEmpty) return const SizedBox.shrink();
    final scheme = Theme.of(context).colorScheme;
    return Column(
      children: [
        for (final a in list)
          Row(
            children: [
              Icon(
                d.allocationLive(a) ? Icons.receipt_rounded : Icons.link_off_rounded,
                size: 16,
                color: d.allocationLive(a) ? scheme.onSurfaceVariant : AppColors.expense,
              ),
              const SizedBox(width: 6),
              Expanded(
                child: Text(
                  d.allocationLive(a)
                      ? '${Fmt.date(DateTime.tryParse('${d.transactions[a.transactionId]!['occurredAt']}')?.toLocal() ?? DateTime.now())} · ${d.transactions[a.transactionId]!['accountName'] ?? ''}'
                      : 'Giao dịch đã bị xoá — không tính tiền',
                  style: TextStyle(fontSize: 12.5, color: d.allocationLive(a) ? scheme.onSurfaceVariant : AppColors.expense),
                ),
              ),
              Text(_vnd(a.amount), style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w600)),
              if (!locked)
                IconButton(
                  visualDensity: VisualDensity.compact,
                  tooltip: 'Gỡ liên kết (giữ giao dịch)',
                  onPressed: () async {
                    if (await confirm(context, 'Gỡ liên kết khoản tiền này?', message: 'Giao dịch thật vẫn giữ nguyên trong sổ.')) {
                      RentalActions(ref.read(storeProvider)).unlink(a);
                    }
                  },
                  icon: const Icon(Icons.link_off_rounded, size: 16),
                ),
            ],
          ),
      ],
    );
  }
}

class _PaymentSheet extends ConsumerStatefulWidget {
  const _PaymentSheet({
    required this.property,
    required this.period,
    required this.targetType,
    required this.targetId,
    required this.suggested,
    required this.title,
  });
  final RProperty property;
  final RPeriod period;
  final int targetType;
  final String targetId;
  final int suggested;
  final String title;

  @override
  ConsumerState<_PaymentSheet> createState() => _PaymentSheetState();
}

class _PaymentSheetState extends ConsumerState<_PaymentSheet> {
  // Sinh một lần khi mở → bấm lưu nhiều lần / thử lại không tạo giao dịch trùng
  final allocationId = newId();
  final txId = newId();
  late final amount = TextEditingController(text: widget.suggested > 0 ? fmtVnd(widget.suggested) : '');
  final note = TextEditingController();
  DateTime at = DateTime.now();
  String? accountId;
  String? linkTx;

  @override
  void dispose() {
    amount.dispose();
    note.dispose();
    super.dispose();
  }

  late final String _amount0 = amount.text;
  bool get _dirty => amount.text != _amount0 || note.text.trim().isNotEmpty || linkTx != null;

  @override
  Widget build(BuildContext context) => _DraftGuard(dirty: _dirty, child: _form(context));

  Widget _form(BuildContext context) {
    final f = ref.watch(financeProvider);
    final store = ref.read(storeProvider);
    final income = widget.targetType == RAllocation.toStatement;
    final used = <String, int>{};
    for (final a in store.all(E.rentalAllocations)) {
      final id = a['transactionId'] as String;
      used[id] = (used[id] ?? 0) + ((a['amount'] as num?)?.round() ?? 0);
    }
    final candidates =
        store
            .all(E.transactions)
            .where((t) => (t['type'] as num?)?.toInt() == (income ? TxType.income : TxType.expense) && t['currencyCode'] == widget.property.currency)
            .where((t) => ((t['amount'] as num?)?.round() ?? 0) > (used[t['id']] ?? 0))
            .toList()
          ..sort((a, b) => '${b['occurredAt']}'.compareTo('${a['occurredAt']}'));
    final v = parseVnd(amount.text) ?? 0;
    return FormSheetBody(
      action: FormSaveButton(
        label: linkTx == null ? (income ? 'Ghi thu' : 'Ghi chi') : 'Liên kết',
        onPressed: v <= 0
            ? null
            : () {
                try {
                  RentalActions(store).recordPayment(
                    f: f,
                    property: widget.property,
                    period: widget.period,
                    targetType: widget.targetType,
                    targetId: widget.targetId,
                    amount: v,
                    at: at,
                    allocationId: allocationId,
                    txId: txId,
                    accountId: accountId,
                    linkTxId: linkTx,
                    note: note.text.trim().isEmpty ? widget.title : note.text.trim(),
                  );
                  Navigator.pop(context);
                  showToast(context, income ? 'Đã ghi nhận tiền thu' : 'Đã ghi nhận tiền chi');
                } catch (e) {
                  showToast(context, e is StateError ? e.message : '$e', error: true);
                }
              },
      ),
      children: [
        Text(widget.title, style: Theme.of(context).textTheme.titleLarge),
        const SizedBox(height: 4),
        Text(
          'Tạo giao dịch ${income ? 'thu' : 'chi'} thật trong sổ (không tính trùng thu nhập / chi phí).',
          style: TextStyle(fontSize: 12.5, color: Theme.of(context).colorScheme.onSurfaceVariant),
        ),
        const SizedBox(height: FormTokens.fieldGap),
        TextField(
          controller: amount,
          keyboardType: TextInputType.number,
          inputFormatters: const [ThousandsInputFormatter()],
          onChanged: (_) => setState(() {}),
          decoration: _field('Số tiền', suffix: 'đ'),
        ),
        _fieldGap,
        SegmentedButton<bool>(
          segments: const [
            ButtonSegment(value: false, label: Text('Giao dịch mới')),
            ButtonSegment(value: true, label: Text('Liên kết có sẵn')),
          ],
          selected: {linkTx != null},
          onSelectionChanged: (s) => setState(() => linkTx = s.first ? (candidates.firstOrNull?['id'] as String?) : null),
        ),
        _fieldGap,
        if (linkTx == null) ...[
          AccountChips(selected: accountId ?? f.defaultAccount()?.id, onChanged: (a) => setState(() => accountId = a.id)),
          ListTile(
            contentPadding: EdgeInsets.zero,
            leading: const Icon(Icons.event_rounded),
            title: Text(Fmt.dateTime(at)),
            onTap: () async {
              final r = await pickDateTime(context, at);
              if (r != null) setState(() => at = r);
            },
          ),
          const SizedBox(height: FormTokens.labelGap),
          TextField(controller: note, decoration: _field('Ghi chú')),
        ] else if (candidates.isEmpty)
          const Text('Không có giao dịch phù hợp còn số tiền chưa phân bổ.')
        else
          for (final t in candidates.take(20))
            RadioListTile<String>(
              contentPadding: EdgeInsets.zero,
              value: t['id'] as String,
              groupValue: linkTx,
              onChanged: (x) => setState(() => linkTx = x),
              title: Text('${_vnd((t['amount'] as num).round())} · ${t['categoryName'] ?? ''}'),
              subtitle: Text(
                '${Fmt.date(DateTime.tryParse('${t['occurredAt']}')?.toLocal() ?? DateTime.now())} · còn ${_vnd((t['amount'] as num).round() - (used[t['id']] ?? 0))} chưa phân bổ',
              ),
            ),
      ],
    );
  }
}

// ─────────────── Hoá đơn ───────────────

class _BillsCard extends ConsumerWidget {
  const _BillsCard({required this.d, required this.p});
  final RentalData d;
  final RPeriod p;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final rec = groupReconciliation(d, p);
    final bills = d.billsOf(p.id);
    final scheme = Theme.of(context).colorScheme;
    return AppCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (rec.isEmpty) const Text('Chưa có nhóm phí dịch vụ.'),
          for (final (g, billed, billSum, paid, hasBill) in rec)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 4),
              child: Row(
                children: [
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(RFee.groups[g] ?? 'Khác', style: const TextStyle(fontWeight: FontWeight.w600)),
                        Text(
                          hasBill ? 'Thu ${fmtVnd(billed)} · HĐ ${fmtVnd(billSum)} · đã trả ${fmtVnd(paid)}' : 'Thu ${fmtVnd(billed)} · chưa có hoá đơn',
                          style: TextStyle(fontSize: 12, color: hasBill ? scheme.onSurfaceVariant : AppColors.warning),
                        ),
                      ],
                    ),
                  ),
                  if (hasBill)
                    Text(
                      '${billed - billSum > 0 ? '+' : ''}${fmtVnd(billed - billSum)}',
                      style: TextStyle(fontWeight: FontWeight.w700, color: billed - billSum < 0 ? AppColors.expense : AppColors.income),
                    ),
                ],
              ),
            ),
          if (bills.isNotEmpty) const Divider(height: 18),
          for (final b in bills)
            ListTile(
              contentPadding: EdgeInsets.zero,
              dense: true,
              leading: Icon(b.dataStatus == RBill.confirmedNone ? Icons.block_rounded : Icons.receipt_long_rounded),
              title: Text('${RFee.groups[b.group] ?? 'Khác'}${b.supplier == null ? '' : ' · ${b.supplier}'}'),
              subtitle: Text(
                b.dataStatus == RBill.confirmedNone
                    ? 'Không phát sinh'
                    : '${_vnd(b.amount)} · đã trả ${_vnd(d.paidTo(b.id))}${b.dueDate == null ? '' : ' · hạn ${Fmt.date(b.dueDate!)}'}${b.note == null ? '' : '\n${b.note}'}',
              ),
              trailing: p.isLocked
                  ? null
                  : Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        if (b.dataStatus == RBill.entered && d.paidTo(b.id) < b.amount)
                          TextButton(
                            onPressed: () => _sheet<void>(
                              context,
                              _PaymentSheet(
                                property: d.property,
                                period: p,
                                targetType: RAllocation.toBill,
                                targetId: b.id,
                                suggested: b.amount - d.paidTo(b.id),
                                title: 'Trả hoá đơn ${RFee.groups[b.group]?.toLowerCase() ?? ''}',
                              ),
                            ),
                            child: const Text('Trả'),
                          ),
                        IconButton(
                          tooltip: 'Xoá',
                          onPressed: () async {
                            if (d.allocations.any((a) => a.targetId == b.id)) {
                              showToast(context, 'Hoá đơn đã có khoản trả — gỡ liên kết trước', error: true);
                              return;
                            }
                            if (await confirm(context, 'Xoá hoá đơn?', danger: true, ok: 'Xoá')) ref.read(storeProvider).remove(E.rentalBills, b.id);
                          },
                          icon: const Icon(Icons.delete_outline_rounded, size: 20),
                        ),
                      ],
                    ),
            ),
          for (final b in bills) _Payments(d: d, targetId: b.id, locked: p.isLocked),
          if (!p.isLocked) ...[
            const SizedBox(height: 6),
            OutlinedButton.icon(
              onPressed: () => _sheet<void>(context, _BillSheet(d: d, p: p)),
              icon: const Icon(Icons.add_rounded),
              label: const Text('Thêm hoá đơn'),
            ),
          ],
        ],
      ),
    );
  }
}

class _BillSheet extends ConsumerStatefulWidget {
  const _BillSheet({required this.d, required this.p, this.group});
  final RentalData d;
  final RPeriod p;

  /// Nhóm phí điền sẵn (mở từ cảnh báo "thiếu hoá đơn").
  final int? group;

  @override
  ConsumerState<_BillSheet> createState() => _BillSheetState();
}

class _BillSheetState extends ConsumerState<_BillSheet> {
  late int group = widget.group ?? groupReconciliation(widget.d, widget.p).where((r) => !r.$5).firstOrNull?.$1 ?? 1;
  bool _tried = false;
  final _amountFocus = FocusNode();
  final amount = TextEditingController();
  final supplier = TextEditingController();
  final billNo = TextEditingController();
  bool none = false;
  int months = 1;
  DateTime? due;
  final id = newId();

  @override
  void dispose() {
    amount.dispose();
    supplier.dispose();
    billNo.dispose();
    _amountFocus.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final v = parseVnd(amount.text) ?? 0;
    final dirty = amount.text.isNotEmpty || supplier.text.isNotEmpty || billNo.text.isNotEmpty || none || due != null;
    return _DraftGuard(
      dirty: dirty,
      child: FormSheetBody(
        action: FormSaveButton(
          label: 'Lưu hoá đơn',
          onPressed: () {
            if (!none && v <= 0) {
              // Lỗi hiện ngay tại ô + đưa con trỏ tới ô sai
              setState(() => _tried = true);
              _amountFocus.requestFocus();
              return;
            }
            try {
              RentalActions(ref.read(storeProvider)).addBill(
                property: widget.d.property,
                period: widget.p,
                group: group,
                amount: v,
                confirmedNone: none,
                supplier: supplier.text.trim().isEmpty ? null : supplier.text.trim(),
                billNo: billNo.text.trim().isEmpty ? null : billNo.text.trim(),
                dueDate: due,
                months: months,
                existingId: id,
              );
              Navigator.pop(context);
            } catch (e) {
              showToast(context, e is ArgumentError ? '${e.message}' : '$e', error: true);
            }
          },
        ),
        children: [
          Text('Hoá đơn ${_month(widget.p.period).toLowerCase()}', style: Theme.of(context).textTheme.titleLarge),
          const SizedBox(height: FormTokens.fieldGap),
          DropdownButtonFormField<int>(
            isExpanded: true,
            initialValue: group,
            decoration: _field('Nhóm phí', required: true),
            items: [for (final e in RFee.groups.entries.where((e) => e.key != RFee.rentGroup)) DropdownMenuItem(value: e.key, child: Text(e.value))],
            onChanged: (g) => setState(() => group = g ?? group),
          ),
          SwitchListTile(
            contentPadding: EdgeInsets.zero,
            value: none,
            onChanged: (x) => setState(() => none = x),
            title: const Text('Không phát sinh kỳ này'),
            subtitle: const Text('Xác nhận 0 đ — khác với "chưa nhập"'),
          ),
          AnimatedSize(
            duration: const Duration(milliseconds: 220),
            curve: Curves.easeOutCubic,
            child: none
                ? const SizedBox(width: double.infinity)
                : Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      const SizedBox(height: FormTokens.labelGap),
                      TextField(
                        controller: amount,
                        focusNode: _amountFocus,
                        keyboardType: TextInputType.number,
                        inputFormatters: const [ThousandsInputFormatter()],
                        onChanged: (_) => setState(() {}),
                        decoration: _field(
                          'Số tiền hoá đơn',
                          required: true,
                          suffix: 'đ',
                          error: _tried && v <= 0 ? 'Nhập số tiền > 0, hoặc bật "Không phát sinh kỳ này"' : null,
                        ),
                      ),
                      _fieldGap,
                      TextField(controller: supplier, textInputAction: TextInputAction.next, decoration: _field('Nhà cung cấp (tuỳ chọn)')),
                      _fieldGap,
                      TextField(controller: billNo, decoration: _field('Số hoá đơn (tuỳ chọn)')),
                      const SizedBox(height: FormTokens.labelGap),
                      _Stepper(label: 'Hoá đơn cho số kỳ (chia đều)', value: months, min: 1, max: 12, onChanged: (x) => setState(() => months = x)),
                      if (months > 1 && v > 0) _Note('Mỗi kỳ ${fmtVnd(v ~/ months)} đ (phần lẻ cộng vào kỳ đầu theo thứ tự) — không tính trùng ở các kỳ sau'),
                      ListTile(
                        contentPadding: EdgeInsets.zero,
                        leading: const Icon(Icons.event_rounded),
                        title: Text(due == null ? 'Hạn thanh toán (tuỳ chọn)' : 'Hạn: ${Fmt.date(due!)}'),
                        onTap: () async {
                          final r = await pickDateTime(context, due ?? DateTime.now(), withTime: false);
                          if (r != null) setState(() => due = r);
                        },
                      ),
                    ],
                  ),
          ),
        ],
      ),
    );
  }
}

// ─────────────── Quyết toán ───────────────

class _SettlementCard extends ConsumerStatefulWidget {
  const _SettlementCard({required this.d, required this.p});
  final RentalData d;
  final RPeriod p;

  @override
  ConsumerState<_SettlementCard> createState() => _SettlementCardState();
}

class _SettlementCardState extends ConsumerState<_SettlementCard> {
  int? resolution;

  @override
  Widget build(BuildContext context) {
    final d = widget.d, p = widget.p;
    final a = RentalActions(ref.read(storeProvider));
    if (p.isCancelled) {
      return AppCard(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            const Text('Kỳ đã hủy — không quyết toán. Báo cáo và lũy kế không tính kỳ này.'),
            const SizedBox(height: 8),
            OutlinedButton.icon(
              onPressed: () => _periodAction(context, ref, d, p, 'reopen'),
              icon: const Icon(Icons.lock_open_rounded),
              label: const Text('Mở lại kỳ'),
            ),
          ],
        ),
      );
    }
    if (p.isSettled) {
      final s = p.settlement ?? const {};
      int v(String k) => (s[k] as num?)?.toInt() ?? 0;
      final diff = (s['diff'] as num?)?.toInt();
      return AppCard(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            _Kv('Phải thu dịch vụ (A)', _vnd(v('a'))),
            _Kv('Hoá đơn thực tế (B)', _vnd(v('b'))),
            _Kv(
              'Chênh lệch nghĩa vụ (A − B)',
              diff == null ? '—' : '${diff > 0 ? '+' : ''}${_vnd(diff)}',
              bold: true,
              color: (diff ?? 0) < 0 ? AppColors.expense : AppColors.income,
            ),
            _Kv('Thực thu (R) / thực chi (P)', '${fmtVnd(v('r'))} / ${fmtVnd(v('p'))}'),
            _Kv('Xử lý chênh lệch', RPeriod.resolutions[p.resolution] ?? '—'),
            const SizedBox(height: 8),
            OutlinedButton.icon(
              onPressed: () async {
                final r = await _askReason(context, 'Mở lại kỳ đã quyết toán', ok: 'Mở lại');
                if (r != null && context.mounted) _run(context, () => a.reopen(p, reason: r), ok: 'Đã mở lại kỳ');
              },
              icon: const Icon(Icons.lock_open_rounded),
              label: const Text('Mở lại kỳ'),
            ),
          ],
        ),
      );
    }
    final f = settlementOf(d, p);
    final diff = f.provisionalDiff;
    final suggested = diff > 0 ? 1 : (diff < 0 ? 4 : 1);
    final res = resolution ?? suggested;
    return AppCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          _Kv('Phải thu dịch vụ (A)', _vnd(f.a), hint: 'Phiếu đã phát hành, không gồm tiền thuê'),
          _Kv('Đã thu (R)', _vnd(f.r), color: AppColors.income),
          _Kv('Hoá đơn thực tế (B)', _vnd(f.b), hint: f.billsComplete ? null : 'Thiếu: ${f.missingGroups.map((g) => RFee.groups[g]).join(', ')}'),
          _Kv('Đã trả nhà cung cấp (P)', _vnd(f.p)),
          const Divider(height: 16),
          _Kv(
            f.billsComplete ? 'Chênh lệch nghĩa vụ (A − B)' : 'Chênh lệch tạm tính',
            '${diff > 0 ? '+' : ''}${_vnd(diff)}',
            bold: true,
            color: diff < 0 ? AppColors.expense : AppColors.income,
            hint: diff > 0 ? 'Thu theo phiếu nhiều hơn hoá đơn' : (diff < 0 ? 'Thu theo phiếu ít hơn hoá đơn' : null),
          ),
          _Kv('Tiền đang giữ (R − P)', _vnd(f.cashHeld), color: f.cashHeld < 0 ? AppColors.expense : null, hint: 'Dòng tiền, không phải lợi nhuận'),
          if (f.dueRemaining > 0) _Kv('Còn phải thu người thuê', _vnd(f.dueRemaining), color: AppColors.expense),
          if (f.overpaid > 0) _Kv('Người thuê trả thừa', _vnd(f.overpaid), color: AppColors.warning),
          if (f.billUnpaid > 0) _Kv('Hoá đơn chưa trả', _vnd(f.billUnpaid), color: AppColors.expense),
          if (f.prepaid > 0) _Kv('Trả trước nhà cung cấp', _vnd(f.prepaid)),
          if (f.rentDue > 0) _Kv('Tiền thuê nhà (tách riêng)', '${fmtVnd(f.rentReceived)} / ${_vnd(f.rentDue)}'),
          if (f.orphanCount > 0) _Note('${f.orphanCount} khoản liên kết tới giao dịch đã bị xoá — không được tính', error: true),
          if (f.draftCount > 0) _Note('Còn ${f.draftCount} phiếu nháp — phát hành hoặc bỏ trước khi quyết toán', error: true),
          if (!f.billsComplete) const _Note('Nhập hoá đơn (hoặc xác nhận "Không phát sinh") cho mọi nhóm phí để quyết toán'),
          const SizedBox(height: 10),
          const Text('Xử lý chênh lệch', style: TextStyle(fontWeight: FontWeight.w700)),
          const SizedBox(height: 4),
          Wrap(
            spacing: 6,
            runSpacing: 6,
            children: [
              for (final e in RPeriod.resolutions.entries)
                ChoiceChip(label: Text(e.value), selected: res == e.key, onSelected: (_) => setState(() => resolution = e.key)),
            ],
          ),
          const SizedBox(height: 10),
          FilledButton.icon(
            onPressed: !f.canSettle
                ? null
                : () async {
                    if (!await confirm(
                      context,
                      'Quyết toán ${_month(p.period).toLowerCase()}?',
                      message: 'Chênh lệch ${_vnd(diff)} · ${RPeriod.resolutions[res]}. Không tạo thu nhập / chi phí tự động.',
                    )) {
                      return;
                    }
                    if (context.mounted) _run(context, () => a.settle(p, f, resolution: res), ok: 'Đã quyết toán');
                  },
            icon: const Icon(Icons.verified_rounded),
            label: const Text('Quyết toán kỳ'),
          ),
        ],
      ),
    );
  }
}

// ═══════════════════════════════ Tab công tơ ═══════════════════════════════

class _MetersTab extends ConsumerWidget {
  const _MetersTab({required this.d});
  final RentalData d;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final store = ref.read(storeProvider);
    final legacy = store.all(E.meters).map(Meter.new).where((m) => !m.isArchived && !d.meters.any((x) => x.legacyMeterId == m.id)).toList();
    final scheme = Theme.of(context).colorScheme;
    final elec = _electricFee(d);
    return ListView(
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 100),
      children: [
        Padding(
          padding: const EdgeInsets.only(bottom: 10),
          child: AppCard(
            onTap: () => _sheet<void>(context, _FeeSheet(d: d, fee: elec, presetElectric: elec == null)),
            child: Row(
              children: [
                Icon(Icons.price_change_rounded, color: scheme.primary),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      const Text('Giá điện chung (1 số)', style: TextStyle(fontWeight: FontWeight.w700)),
                      Text(
                        elec == null ? 'Chưa đặt — bấm để thêm' : 'Tầng không đặt giá riêng dùng giá này · bấm để sửa',
                        style: TextStyle(fontSize: 12.5, color: scheme.onSurfaceVariant),
                      ),
                    ],
                  ),
                ),
                Text(
                  elec == null ? '—' : '${fmtMilli(elec.amountMilliFor(DateTime.now()), group: true)} đ/kWh',
                  style: TextStyle(fontWeight: FontWeight.w800, color: scheme.primary),
                ),
              ],
            ),
          ),
        ),
        for (final (i, m) in d.meters.indexed)
          Builder(
            builder: (_) {
              final rs = d.readings.where((r) => r.meterId == m.id).toList()..sort((a, b) => a.readOn.compareTo(b.readOn));
              final last = rs.lastOrNull;
              return Padding(
                padding: const EdgeInsets.only(bottom: 10),
                child: AppCard(
                  onTap: () => _openMeter(context, d.property.id, m.id),
                  child: Row(
                    children: [
                      Icon(m.type == RMeter.water ? Icons.water_drop_rounded : Icons.bolt_rounded, color: m.archived ? scheme.outline : scheme.primary),
                      const SizedBox(width: 12),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text('${d.floor(m.floorId)?.name ?? 'Chung'} · ${m.name}', style: const TextStyle(fontWeight: FontWeight.w700)),
                            Text(
                              last == null ? 'Chưa có chỉ số' : 'Gần nhất ${fmtMilli(last.valueMilli)} ${m.unit} · ${Fmt.date(last.readOn)}',
                              style: TextStyle(fontSize: 12.5, color: scheme.onSurfaceVariant),
                            ),
                          ],
                        ),
                      ),
                      if (m.archived) const _Chip('Đã ngừng', AppColors.expense) else if (!m.billing) const _Chip('Chỉ theo dõi', AppColors.transfer),
                    ],
                  ),
                ),
              ).stagger(i);
            },
          ),
        OutlinedButton.icon(
          onPressed: () => _sheet<void>(context, _MeterSheet(d: d)),
          icon: const Icon(Icons.add_rounded),
          label: const Text('Thêm công tơ'),
        ),
        if (legacy.isNotEmpty) ...[
          const SectionTitle('Chuyển từ màn Tiền điện'),
          for (final m in legacy)
            ListTile(
              contentPadding: EdgeInsets.zero,
              leading: const Icon(Icons.move_down_rounded),
              title: Text(m.name),
              subtitle: const Text('Tạo công tơ thập phân với chỉ số đầu = chỉ số mới nhất'),
              trailing: TextButton(onPressed: () => _import(context, ref, m), child: const Text('Chuyển')),
            ),
        ],
      ],
    );
  }

  Future<void> _import(BuildContext context, WidgetRef ref, Meter m) async {
    final store = ref.read(storeProvider);
    final floor = await pickFromList<String>(
      context,
      title: 'Gắn vào tầng',
      items: [
        for (final f in d.floors.where((f) => !f.archived)) (f.id, f.name, Icons.layers_rounded),
        ('', 'Không gắn tầng (công tơ chung)', Icons.home_rounded),
      ],
    );
    if (floor == null || !context.mounted) return;
    final bills = store.all(E.bills).map(Bill.new).where((b) => b.meterId == m.id && b.newIndex != null).toList()..sort((a, b) => a.period.compareTo(b.period));
    final last = bills.lastOrNull;
    final idx = last?.newIndex ?? m.initialIndex;
    final day = last == null ? DateTime.now() : monthEnd(last.period);
    final archive = await confirm(
      context,
      'Ngừng theo dõi công tơ cũ?',
      message: 'Chỉ số đầu: $idx (${Fmt.date(day)}). Ngừng công tơ cũ để không tạo giao dịch kép ở màn Tiền điện. Lịch sử cũ giữ nguyên.',
      ok: 'Ngừng công tơ cũ',
    );
    if (!context.mounted) return;
    RentalActions(store)
        .importLegacyMeter(legacy: m, propertyId: d.property.id, floorId: floor.isEmpty ? null : floor, lastIndex: idx, lastDate: day, archiveOld: archive);
    showToast(context, 'Đã chuyển công tơ ${m.name}');
  }
}

class _MeterSheet extends ConsumerStatefulWidget {
  const _MeterSheet({required this.d, this.meter});
  final RentalData d;
  final RMeter? meter;

  @override
  ConsumerState<_MeterSheet> createState() => _MeterSheetState();
}

class _MeterSheetState extends ConsumerState<_MeterSheet> {
  late final m = widget.meter;
  late final name = TextEditingController(text: m?.name ?? '');
  late final serial = TextEditingController(text: m?.m['serial'] as String? ?? '');
  late final rollover = TextEditingController(text: m?.rolloverMilli == null ? '' : fmtMilli(m!.rolloverMilli!));
  late String? floorId = m?.floorId ?? widget.d.floors.firstOrNull?.id;
  late int type = m?.type ?? RMeter.electric;
  late bool billing = m?.billing ?? true;
  late String? parentId = m?.parentId;

  /// Mẫu phí "theo công tơ" cùng loại (vd Tiền điện) — nơi lưu đơn giá riêng của tầng.
  RFee? get _fee => widget.d.fees.where((f) => !f.archived && f.method == RFee.meter && (f.meterType ?? RMeter.electric) == type).firstOrNull;
  late final price = TextEditingController(
    text: m == null || _fee?.meterPricesFor(DateTime.now())[m!.id] == null ? '' : fmtMilli(_fee!.meterPricesFor(DateTime.now())[m!.id]!, group: true),
  );

  @override
  void dispose() {
    name.dispose();
    serial.dispose();
    rollover.dispose();
    price.dispose();
    _priceFocus.dispose();
    _rolloverFocus.dispose();
    _advanced.dispose();
    super.dispose();
  }

  /// Ghi đơn giá riêng của tầng từ kỳ tháng này (kỳ trước giữ giá cũ). Trống = quay về giá chung.
  void _savePrice(LocalStore store, String meterId) {
    final fee = _fee;
    if (fee == null) return;
    final now = monthStart(DateTime.now());
    final cur = fee.meterPricesFor(now);
    final v = parsePrice(price.text).milli;
    if (cur[meterId] == v) return;
    final next = {...cur}..remove(meterId);
    if (v != null) next[meterId] = v;
    RentalActions(store).changeRate(fee, now, fee.amountMilliFor(now), meterPrices: next);
  }

  final _nameKey = GlobalKey(), _priceKey = GlobalKey(), _rolloverKey = GlobalKey();
  final _priceFocus = FocusNode(), _rolloverFocus = FocusNode();
  final _advanced = ExpansibleController();

  /// Lỗi nhập → đưa tới đúng trường; lỗi quay vòng nằm trong nhóm "Nâng cao" đang đóng thì mở nhóm trước (FM21/FM22).
  void _trySave(String? rolloverError, String? priceError) {
    if (priceError != null) {
      showToast(context, priceError, error: true);
      revealField(_priceKey, focus: _priceFocus);
      return;
    }
    if (rolloverError != null) {
      showToast(context, rolloverError, error: true);
      revealField(_rolloverKey, focus: _rolloverFocus, expand: _advanced.isExpanded ? null : _advanced.expand);
      return;
    }
    _save();
  }

  Future<void> _save() async {
    final store = ref.read(storeProvider);
    final pv = parsePrice(price.text).milli;
    if (billing &&
        _fee != null &&
        pv == 0 &&
        !await confirm(context, 'Đặt giá riêng 0 đ?', message: 'Tầng này sẽ được MIỄN PHÍ ${_fee!.name.toLowerCase()}.', ok: 'Miễn phí')) {
      return;
    }
    final rv = parseDec(rollover.text);
    final id = m?.id ?? newId();
    store.put(E.rentalMeters, {
      ...?m?.m,
      'id': id,
      'propertyId': widget.d.property.id,
      'floorId': floorId,
      'meterType': type,
      'name': name.text.trim(),
      'unit': type == RMeter.water ? 'm³' : 'kWh',
      'precision': m?.precision ?? 1,
      'serial': serial.text.trim().isEmpty ? null : serial.text.trim(),
      'rolloverLimit': rv.milli == null ? null : milliToJson(rv.milli!),
      'parentMeterId': parentId,
      'billingSource': billing,
      'sortOrder': m?.sortOrder ?? widget.d.meters.length,
    });
    if (billing) _savePrice(store, id);
    if (mounted) Navigator.pop(context);
  }

  // Giá trị ban đầu — để hỏi trước khi bỏ form còn thay đổi chưa lưu.
  late final String _name0, _serial0, _rollover0, _price0;
  late final String? _floor0, _parent0;
  late final int _type0;
  late final bool _billing0;
  bool get _dirty =>
      name.text != _name0 ||
      serial.text != _serial0 ||
      rollover.text != _rollover0 ||
      price.text != _price0 ||
      floorId != _floor0 ||
      parentId != _parent0 ||
      type != _type0 ||
      billing != _billing0;

  @override
  void initState() {
    super.initState();
    _name0 = name.text;
    _serial0 = serial.text;
    _rollover0 = rollover.text;
    _price0 = price.text;
    _floor0 = floorId;
    _parent0 = parentId;
    _type0 = type;
    _billing0 = billing;
  }

  @override
  Widget build(BuildContext context) => _DraftGuard(dirty: _dirty, child: _form(context));

  Widget _form(BuildContext context) {
    final rv = parseDec(rollover.text);
    final pv = parsePrice(price.text);
    final fee = _fee;
    final unit = type == RMeter.water ? 'm³' : 'kWh';
    return FormSheetBody(
      action: FormSaveButton(label: 'Lưu công tơ', onPressed: name.text.trim().isEmpty ? null : () => _trySave(rv.error, pv.error)),
      children: [
        Text(m == null ? 'Công tơ mới' : 'Sửa công tơ', style: Theme.of(context).textTheme.titleLarge),
        const SizedBox(height: FormTokens.fieldGap),
        TextField(
          key: _nameKey,
          controller: name,
          textInputAction: TextInputAction.next,
          onChanged: (_) => setState(() {}),
          decoration: _field('Tên công tơ', required: true),
        ),
        _fieldGap,
        SegmentedButton<int>(
          segments: const [
            ButtonSegment(value: RMeter.electric, label: Text('Điện'), icon: Icon(Icons.bolt_rounded)),
            ButtonSegment(value: RMeter.water, label: Text('Nước'), icon: Icon(Icons.water_drop_rounded)),
          ],
          selected: {type},
          onSelectionChanged: (s) => setState(() => type = s.first),
        ),
        _fieldGap,
        DropdownButtonFormField<String?>(
          initialValue: floorId,
          decoration: _field('Tầng'),
          items: [
            const DropdownMenuItem(value: null, child: Text('Công tơ chung / tổng')),
            for (final f in widget.d.floors.where((f) => !f.archived)) DropdownMenuItem(value: f.id, child: Text(f.name)),
          ],
          onChanged: (v) => setState(() => floorId = v),
        ),
        if (billing) ...[
          if (fee != null) _fieldGap,
          fee == null
              ? const _Note('Chưa có khoản phí "Theo công tơ" cho loại này — thêm ở Quản lý › Đơn giá & khoản phí để tính tiền.')
              : TextField(
                  key: _priceKey,
                  focusNode: _priceFocus,
                  controller: price,
                  keyboardType: const TextInputType.numberWithOptions(decimal: true),
                  onChanged: (_) => setState(() {}),
                  decoration: InputDecoration(
                    labelText: 'Đơn giá riêng tầng này',
                    hintText: 'Trống = giá chung ${fmtMilli(fee.amountMilliFor(DateTime.now()), group: true)}',
                    helperText: pv.milli == null
                        ? 'Đang dùng giá chung · áp dụng từ ${_month(DateTime.now()).toLowerCase()}'
                        : '100 $unit × ${fmtMilli(pv.milli!, group: true)} = ${_vnd(moneyOf(100000, pv.milli!))} · kỳ trước giữ giá cũ',
                    suffixText: 'đ/$unit',
                    errorText: pv.error,
                    suffixIcon: price.text.isEmpty
                        ? null
                        : IconButton(tooltip: 'Dùng giá chung', icon: const Icon(Icons.undo_rounded), onPressed: () => setState(price.clear)),
                  ),
                ),
        ],
        const SizedBox(height: FormTokens.labelGap),
        Theme(
          data: Theme.of(context).copyWith(dividerColor: Colors.transparent),
          child: ExpansionTile(
            controller: _advanced,
            initiallyExpanded: rollover.text.isNotEmpty && rv.error != null,
            tilePadding: EdgeInsets.zero,
            childrenPadding: EdgeInsets.zero,
            title: const Text('Nâng cao', style: TextStyle(fontWeight: FontWeight.w600)),
            subtitle: const Text('Công tơ tổng, seri, quay vòng'),
            children: [
              DropdownButtonFormField<String?>(
                initialValue: parentId,
                decoration: _field('Thuộc công tơ tổng'),
                items: [
                  const DropdownMenuItem(value: null, child: Text('Không')),
                  for (final x in widget.d.meters.where((x) => x.id != m?.id && x.floorId == null)) DropdownMenuItem(value: x.id, child: Text(x.name)),
                ],
                onChanged: (v) => setState(() => parentId = v),
              ),
              SwitchListTile(
                contentPadding: EdgeInsets.zero,
                value: billing,
                onChanged: (v) => setState(() => billing = v),
                title: const Text('Dùng để tính tiền'),
                subtitle: const Text('Tắt cho công tơ tổng chỉ để đối chiếu (tránh cộng hai lần)'),
              ),
              TextField(controller: serial, textInputAction: TextInputAction.next, onChanged: (_) => setState(() {}), decoration: _field('Số seri (tuỳ chọn)')),
              _fieldGap,
              TextField(
                key: _rolloverKey,
                focusNode: _rolloverFocus,
                controller: rollover,
                keyboardType: const TextInputType.numberWithOptions(decimal: true),
                onChanged: (_) => setState(() {}),
                decoration: _field('Giới hạn quay vòng', hint: 'vd 99999,9', error: rv.error),
              ),
              const SizedBox(height: FormTokens.labelGap),
            ],
          ),
        ),
      ],
    );
  }
}

// ═══════════════════════════════ Tab người thuê ═══════════════════════════════

class _TenantsTab extends ConsumerWidget {
  const _TenantsTab({required this.d});
  final RentalData d;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final scheme = Theme.of(context).colorScheme;
    final ids = {for (final o in d.occupancies) o.tenantId};
    final tenants = [for (final id in ids) ?d.tenants[id]]..sort((a, b) => a.name.compareTo(b.name));
    final today = DateTime.now();
    return ListView(
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 100),
      children: [
        for (final c in d.occupancyConflicts()) _Note(c, error: true),
        for (final (i, t) in tenants.indexed)
          Padding(
            padding: const EdgeInsets.only(bottom: 10),
            child: AppCard(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Row(
                    children: [
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(t.name, style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 15)),
                            if (t.phone != null) Text(t.phone!, style: TextStyle(fontSize: 12.5, color: scheme.onSurfaceVariant)),
                          ],
                        ),
                      ),
                      IconButton(
                        onPressed: () => _sheet<void>(context, _TenantSheet(d: d, tenant: t)),
                        icon: const Icon(Icons.edit_rounded, size: 20),
                      ),
                    ],
                  ),
                  for (final o in d.occupancies.where((o) => o.tenantId == t.id).toList()..sort((a, b) => b.from.compareTo(a.from)))
                    ListTile(
                      dense: true,
                      contentPadding: EdgeInsets.zero,
                      leading: Icon(Icons.layers_rounded, color: o.activeOn(today) ? scheme.primary : scheme.outline),
                      title: Text('${d.floor(o.floorId)?.name ?? '?'} · ${o.headcount} người'),
                      subtitle: Text('${Fmt.date(o.from)} → ${o.to == null ? 'nay' : Fmt.date(o.to!)}'),
                      onTap: () => _sheet<void>(context, _OccupancySheet(d: d, tenantId: t.id, occ: o)),
                    ),
                  Align(
                    alignment: Alignment.centerLeft,
                    child: TextButton.icon(
                      onPressed: () => _sheet<void>(context, _OccupancySheet(d: d, tenantId: t.id)),
                      icon: const Icon(Icons.add_rounded, size: 18),
                      label: const Text('Thêm tầng thuê'),
                    ),
                  ),
                ],
              ),
            ),
          ).stagger(i),
        FilledButton.tonalIcon(
          onPressed: () => _sheet<void>(context, _TenantSheet(d: d)),
          icon: const Icon(Icons.person_add_rounded),
          label: const Text('Thêm người thuê'),
        ),
      ],
    );
  }
}

class _OccupancySheet extends ConsumerStatefulWidget {
  const _OccupancySheet({required this.d, required this.tenantId, this.occ});
  final RentalData d;
  final String tenantId;
  final ROccupancy? occ;

  @override
  ConsumerState<_OccupancySheet> createState() => _OccupancySheetState();
}

class _OccupancySheetState extends ConsumerState<_OccupancySheet> {
  late String? floorId = widget.occ?.floorId ?? widget.d.floors.where((f) => !f.archived).firstOrNull?.id;
  late DateTime from = widget.occ?.from ?? monthStart(DateTime.now());
  late DateTime? to = widget.occ?.to;
  late int headcount = widget.occ?.headcount ?? 1;

  @override
  Widget build(BuildContext context) {
    final conflict = floorId == null
        ? null
        : occupancyConflict(widget.d.occupancies, tenantId: widget.tenantId, floorId: floorId!, from: from, to: to, ignoreId: widget.occ?.id);
    final bad = to != null && to!.isBefore(from);
    return FormSheetBody(
      action: FormSaveButton(
        label: 'Lưu',
        onPressed: floorId == null || conflict != null || bad
            ? null
            : () {
                ref.read(storeProvider).put(E.rentalOccupancies, {
                  ...?widget.occ?.m,
                  'id': widget.occ?.id ?? newId(),
                  'tenantId': widget.tenantId,
                  'propertyId': widget.d.property.id,
                  'floorId': floorId,
                  'effectiveFrom': isoDay(from),
                  'effectiveTo': to == null ? null : isoDay(to!),
                  'headcount': headcount,
                });
                Navigator.pop(context);
              },
      ),
      children: [
        Text('Phạm vi thuê — ${widget.d.tenants[widget.tenantId]?.name ?? ''}', style: Theme.of(context).textTheme.titleLarge),
        const SizedBox(height: FormTokens.fieldGap),
        DropdownButtonFormField<String?>(
          initialValue: floorId,
          decoration: _field('Tầng', required: true),
          items: [for (final f in widget.d.floors.where((f) => !f.archived)) DropdownMenuItem(value: f.id, child: Text(f.name))],
          onChanged: (v) => setState(() => floorId = v),
        ),
        const SizedBox(height: FormTokens.labelGap),
        ListTile(
          contentPadding: EdgeInsets.zero,
          leading: const Icon(Icons.login_rounded),
          title: Text('Từ ngày ${Fmt.date(from)}'),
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
            final r = await pickDateTime(context, to ?? DateTime.now(), withTime: false);
            if (r != null) setState(() => to = r);
          },
        ),
        _Stepper(label: 'Số người ở', value: headcount, min: 0, max: 50, onChanged: (v) => setState(() => headcount = v)),
        if (bad) const _Note('Ngày kết thúc trước ngày bắt đầu', error: true),
        if (conflict != null) _Note('Trùng thời gian với ${widget.d.tenants[conflict]?.name ?? 'người khác'} trên tầng này', error: true),
        const _Note('Đổi người thuê giữa kỳ: nhập chỉ số "Bàn giao" ở công tơ của tầng vào ngày chuyển.'),
        if (widget.occ != null)
          TextButton(
            style: TextButton.styleFrom(foregroundColor: AppColors.expense),
            onPressed: () async {
              if (await confirm(context, 'Xoá phạm vi thuê?', danger: true, ok: 'Xoá') && context.mounted) {
                ref.read(storeProvider).remove(E.rentalOccupancies, widget.occ!.id);
                Navigator.pop(context);
              }
            },
            child: const Text('Xoá phạm vi thuê'),
          ),
      ],
    );
  }
}

// ═══════════════════════════════ Cài đặt nhà ═══════════════════════════════

class RentalSettingsPage extends ConsumerWidget {
  const RentalSettingsPage({super.key, required this.propertyId, this.section});
  final String propertyId;

  /// house = Nhà & tầng · fees = Đơn giá & khoản phí · null = tất cả.
  final String? section;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final store = ref.watchTables(rentalTables);
    final d = RentalData.of(store, propertyId);
    final p = d.property;
    final a = RentalActions(store);
    final house = section != 'fees' && section != 'reminders', fees = section != 'house' && section != 'reminders';
    final reminders = house || section == 'reminders';
    final elec = d.fees.where((f) => !f.archived && f.method == RFee.meter && (f.meterType ?? RMeter.electric) == RMeter.electric).toList();
    final water = d.fees.where((f) => !f.archived && f.method == RFee.meter && f.meterType == RMeter.water).toList();
    return Scaffold(
      appBar: AppBar(
        title: Text(switch (section) {
          'house' => 'Nhà & tầng',
          'fees' => 'Đơn giá & khoản phí',
          'reminders' => 'Nhắc nhở',
          _ => 'Cài đặt nhà',
        }),
      ),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(16, 8, 16, 100),
        children: [
          if (reminders)
            Padding(
              padding: const EdgeInsets.only(bottom: 10),
              child: AppCard(
                padding: EdgeInsets.zero,
                child: Column(
                  children: [
                    ListTile(
                      leading: const Icon(Icons.event_note_rounded),
                      title: const Text('Ngày chốt chỉ số'),
                      subtitle: const Text('Nhắc 9:00 ngày chốt; mở kỳ dùng ngày này làm ngày đọc số'),
                      trailing: Text(p.readingDay == null ? 'Cuối tháng' : 'Ngày ${p.readingDay}'),
                      onTap: () => _pickDay(context, store, p, 'readingDay'),
                    ),
                    ListTile(
                      leading: const Icon(Icons.alarm_rounded),
                      title: const Text('Hạn thu (tháng sau)'),
                      subtitle: const Text('Nhắc thu khi phiếu đã phát hành còn nợ; hoá đơn nhắc trước hạn 1 ngày'),
                      trailing: Text(p.dueDay == null ? 'Không' : 'Ngày ${p.dueDay}'),
                      onTap: () => _pickDay(context, store, p, 'dueDay'),
                    ),
                  ],
                ),
              ),
            ),
          if (house) ...[
            AppCard(
              padding: EdgeInsets.zero,
              child: Column(
                children: [
                  ListTile(
                    leading: const Icon(Icons.home_work_rounded),
                    title: Text(p.name),
                    subtitle: Text(p.address ?? 'Chưa có địa chỉ'),
                    trailing: const Icon(Icons.edit_rounded, size: 18),
                    onTap: () => _editProperty(context, store, p),
                  ),
                  ListTile(
                    leading: const Icon(Icons.warning_amber_rounded),
                    title: const Text('Cảnh báo chỉ số bất thường'),
                    subtitle: const Text('Khi một tầng dùng vượt mức này (hoặc gấp 3 lần trung bình), phải xác nhận trước khi phát hành. Lưu trên máy này.'),
                    trailing: Text('${fmtMilli(rentalAnomalyMilli(store))} kWh'),
                    onTap: () async {
                      final v = await _askReason(context, 'Ngưỡng cảnh báo (kWh / kỳ)', label: 'Số kWh', ok: 'Lưu');
                      if (v == null) return;
                      final r = parsePrice(v);
                      if (r.milli == null || r.milli! <= 0) {
                        if (context.mounted) showToast(context, 'Số không hợp lệ');
                        return;
                      }
                      store.setMeta('rental.anomalyKwh', fmtMilli(r.milli!));
                      (context as Element).markNeedsBuild();
                    },
                  ),
                ],
              ),
            ),
            SectionTitle(
              'Tầng / phòng',
              trailing: IconButton(
                onPressed: () async {
                  final n = await _askReason(context, 'Thêm tầng', label: 'Tên tầng', ok: 'Thêm');
                  if (n != null) store.put(E.rentalFloors, {'id': newId(), 'propertyId': p.id, 'name': n, 'sortOrder': d.floors.length});
                },
                icon: const Icon(Icons.add_rounded),
              ),
            ),
            AppCard(
              padding: EdgeInsets.zero,
              child: Column(
                children: [
                  for (final f in d.floors)
                    ListTile(
                      leading: Icon(Icons.layers_rounded, color: f.archived ? Theme.of(context).colorScheme.outline : null),
                      title: Text(f.name),
                      subtitle: f.archived ? const Text('Đã lưu trữ') : null,
                      trailing: PopupMenuButton<String>(
                        onSelected: (v) async {
                          if (v == 'rename') {
                            final n = await _askReason(context, 'Đổi tên tầng', label: 'Tên tầng', ok: 'Lưu');
                            if (n != null) store.put(E.rentalFloors, {...f.m, 'name': n});
                          } else {
                            a.archive(E.rentalFloors, f.id, archived: !f.archived);
                          }
                        },
                        itemBuilder: (_) => [
                          const PopupMenuItem(value: 'rename', child: Text('Đổi tên')),
                          PopupMenuItem(value: 'archive', child: Text(f.archived ? 'Bỏ lưu trữ' : 'Lưu trữ')),
                        ],
                      ),
                    ),
                ],
              ),
            ),
          ],
          if (fees) ...[
            if (elec.length > 1)
              _Note(
                'Có ${elec.length} khoản tính theo công tơ điện (${elec.map((f) => f.name).join(', ')}) — tiền điện sẽ bị tính trùng. Ngừng bớt một khoản.',
                error: true,
              ),
            if (water.length > 1) _Note('Có ${water.length} khoản tính theo công tơ nước — tiền nước sẽ bị tính trùng.', error: true),
            if (elec.isEmpty && d.meters.any((m) => !m.archived && m.billing && m.type == RMeter.electric))
              Padding(
                padding: const EdgeInsets.only(top: 8),
                child: _ConfigCta(d: d),
              ),
            SectionTitle(
              'Đơn giá & khoản phí',
              trailing: IconButton(
                onPressed: () => _sheet<void>(context, _FeeSheet(d: d)),
                icon: const Icon(Icons.add_rounded),
              ),
            ),
            if (d.fees.any((f) => !f.archived))
              AppCard(
                padding: EdgeInsets.zero,
                child: Column(
                  children: [for (final f in d.fees.where((f) => !f.archived)) _FeeTile(d: d, fee: f)],
                ),
              ),
            // Khoản đã ngừng: tách riêng, mờ đi — không lẫn với khoản đang áp dụng
            if (d.fees.any((f) => f.archived)) ...[
              const SectionTitle('Đã ngừng áp dụng'),
              AppCard(
                padding: EdgeInsets.zero,
                child: Column(
                  children: [for (final f in d.fees.where((f) => f.archived)) _FeeTile(d: d, fee: f)],
                ),
              ),
            ],
          ],
          if (house) ...[const SectionTitle('Ngừng dùng nhà'), _PropertyRemovalCard(d: d)],
        ],
      ),
    );
  }

  static String _feeAmount(RFee f) {
    final v = f.amountMilliFor(DateTime.now());
    return switch (f.method) {
      RFee.meter => '${fmtMilli(v, group: true)} đ/${f.meterType == RMeter.water ? 'm³' : 'kWh'}',
      RFee.percent => '${fmtMilli(v)}%',
      RFee.manual => 'nhập mỗi kỳ',
      _ => _vnd(mulDivRound(v, 1, 1000)),
    };
  }

  Future<void> _editProperty(BuildContext context, LocalStore store, RProperty p) async {
    final name = TextEditingController(text: p.name);
    final addr = TextEditingController(text: p.address ?? '');
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Thông tin nhà'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            TextField(
              controller: name,
              decoration: const InputDecoration(labelText: 'Tên nhà'),
            ),
            TextField(
              controller: addr,
              decoration: const InputDecoration(labelText: 'Địa chỉ'),
            ),
          ],
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Huỷ')),
          FilledButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('Lưu')),
        ],
      ),
    );
    if (ok == true && name.text.trim().isNotEmpty) {
      store.put(E.rentalProperties, {...p.m, 'name': name.text.trim(), 'address': addr.text.trim().isEmpty ? null : addr.text.trim()});
    }
    name.dispose();
    addr.dispose();
  }

  Future<void> _pickDay(BuildContext context, LocalStore store, RProperty p, String key) async {
    final v = await pickFromList<int>(
      context,
      title: key == 'readingDay' ? 'Ngày chốt chỉ số' : 'Hạn thu',
      selected: (p.m[key] as num?)?.toInt() ?? 0,
      items: [(0, key == 'readingDay' ? 'Cuối tháng' : 'Không đặt hạn', null), for (var i = 1; i <= 28; i++) (i, 'Ngày $i', null)],
    );
    if (v != null) store.put(E.rentalProperties, {...p.m, key: v == 0 ? null : v});
  }
}

/// Một dòng khoản phí: chạm để sửa, menu ⋯ để ngừng / dùng lại / xoá.
class _FeeTile extends ConsumerWidget {
  const _FeeTile({required this.d, required this.fee});
  final RentalData d;
  final RFee fee;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final f = fee;
    final now = DateTime.now();
    final muted = Theme.of(context).colorScheme.onSurfaceVariant;
    return ListTile(
      title: Text(
        f.name,
        style: TextStyle(decoration: f.archived ? TextDecoration.lineThrough : null, color: f.archived ? muted : null),
      ),
      subtitle: Text(
        '${RFee.methods[f.method]} · ${f.method == RFee.meter && f.meterType != RMeter.water ? _electricPriceLabel(f, now) : RentalSettingsPage._feeAmount(f)}'
        '${f.method == RFee.meter && f.meterPricesFor(now).isNotEmpty ? ' (${f.meterPricesFor(now).length} công tơ giá riêng)' : ''}'
        ' · ${RFee.allocations[f.allocation]}${f.cycleMonths > 1 ? ' · ${f.cycleMonths} tháng/lần' : ''}',
      ),
      trailing: PopupMenuButton<String>(
        tooltip: 'Thao tác',
        onSelected: (v) async {
          final a = RentalActions(ref.read(storeProvider));
          if (v == 'edit') {
            _sheet<void>(context, _FeeSheet(d: d, fee: f));
          } else if (v == 'archive') {
            a.archive(E.rentalFeeTemplates, f.id, archived: !f.archived);
          } else if (v == 'delete') {
            await _deleteFee(context, a, f);
          }
        },
        itemBuilder: (_) => [
          const PopupMenuItem(value: 'edit', child: Text('Sửa')),
          PopupMenuItem(value: 'archive', child: Text(f.archived ? 'Dùng lại' : 'Ngừng áp dụng')),
          const PopupMenuItem(
            value: 'delete',
            child: Text('Xoá', style: TextStyle(color: AppColors.expense)),
          ),
        ],
      ),
      onTap: () => _sheet<void>(context, _FeeSheet(d: d, fee: f)),
    );
  }
}

/// Xoá khoản phí: chưa từng vào phiếu phát hành / hoá đơn → xoá hẳn (có xác nhận);
/// đã có lịch sử → giải thích vì sao và đề nghị "Ngừng áp dụng" (giữ phiếu cũ đúng). Trả về true nếu đã xoá / ngừng.
Future<bool> _deleteFee(BuildContext context, RentalActions a, RFee f) async {
  final u = a.feeUsage(f);
  final reasons = [
    if (u.issuedMonths.isNotEmpty)
      'Đã nằm trong phiếu phát hành của ${u.issuedMonths.length} kỳ (${u.issuedMonths.map((m) => '${m.month}/${m.year}').join(', ')})',
    if (u.bills > 0) 'Đang gắn với ${u.bills} hoá đơn',
    if (u.percentOf.isNotEmpty) 'Khoản "${u.percentOf.join(', ')}" đang tính phần trăm trên khoản này',
  ];
  if (reasons.isEmpty) {
    if (!await confirm(
      context,
      'Xoá khoản "${f.name}"?',
      message: 'Khoản chưa vào phiếu phát hành nào nên xoá hẳn được. Phiếu nháp sẽ tự tính lại không còn khoản này.',
      ok: 'Xoá',
      danger: true,
    )) {
      return false;
    }
    a.deleteFee(f);
    return true;
  }
  if (!context.mounted) return false;
  final stop = await confirm(
    context,
    'Không xoá được "${f.name}"',
    message:
        '${reasons.map((r) => '• $r').join('\n')}\n\nXoá sẽ làm sai lịch sử phiếu. ${f.archived ? 'Khoản đã ngừng áp dụng, chỉ còn giữ để đối chiếu.' : 'Có thể "Ngừng áp dụng": kỳ sau không tính nữa, phiếu cũ giữ nguyên.'}',
    ok: f.archived ? 'Đóng' : 'Ngừng áp dụng',
  );
  if (stop && !f.archived) {
    a.archive(E.rentalFeeTemplates, f.id);
    return true;
  }
  return false;
}

class _FeeSheet extends ConsumerStatefulWidget {
  const _FeeSheet({required this.d, this.fee, this.presetElectric = false});
  final RentalData d;
  final RFee? fee;

  /// Mẫu mới điền sẵn "Tiền điện — theo công tơ điện".
  final bool presetElectric;

  @override
  ConsumerState<_FeeSheet> createState() => _FeeSheetState();
}

class _FeeSheetState extends ConsumerState<_FeeSheet> {
  /// Bản đang sửa — đọc lại sau khi dời / bỏ mốc giá (áp ngay, không chờ "Lưu").
  late RFee? f = widget.fee;

  void _reload() {
    final r = widget.fee == null ? null : ref.read(storeProvider).get(E.rentalFeeTemplates, widget.fee!.id);
    if (r != null) setState(() => f = RFee(r));
  }

  /// Lỗi khi đổi tháng bắt đầu muộn hơn kỳ đã phát hành phiếu có khoản này.
  String? get _startError {
    final fee = f;
    if (fee == null || !start.isAfter(fee.start)) return null;
    final u = RentalActions(ref.read(storeProvider)).feeUsage(fee);
    if (u.issuedMonths.isEmpty || !start.isAfter(u.issuedMonths.first)) return null;
    return 'Đã phát hành phiếu ${_month(u.issuedMonths.first).toLowerCase()} có khoản này — chỉ chọn được từ tháng đó trở về trước';
  }

  late final name = TextEditingController(text: f?.name ?? (widget.presetElectric ? 'Tiền điện' : ''));
  late int group = f?.group ?? (widget.presetElectric ? 1 : 9);
  late int method = f?.method ?? (widget.presetElectric ? RFee.meter : RFee.fixed);
  late int allocation = f?.allocation ?? RFee.perTenant;
  late int meterType = f?.meterType ?? RMeter.electric;
  late int cycle = f?.cycleMonths ?? 1;
  late DateTime start = f?.start ?? monthStart(DateTime.now());
  late final amount = TextEditingController(text: f == null ? '' : _amountText(f!.amountMilliFor(DateTime.now())));
  late Set<String> base = {...?f?.percentBase};
  late final Map<String, TextEditingController> ratios = {
    for (final t in widget.d.tenantsIn(monthStart(DateTime.now()), monthEnd(DateTime.now())))
      t.id: TextEditingController(text: f?.ratios[t.id] == null ? '' : fmtMilli(f!.ratios[t.id]!)),
  };
  DateTime rateFrom = monthStart(DateTime.now());

  /// Đơn giá riêng theo tầng (công tơ) — trống = dùng đơn giá chung.
  late final Map<String, TextEditingController> meterPrices = {
    for (final m in widget.d.meters.where((m) => !m.archived && m.billing))
      m.id: TextEditingController(text: f?.meterPricesFor(DateTime.now())[m.id] == null ? '' : fmtMilli(f!.meterPricesFor(DateTime.now())[m.id]!, group: true)),
  };

  /// null = có ô nhập sai.
  Map<String, int>? get _meterPriceMap {
    final out = <String, int>{};
    for (final m in widget.d.meters.where((m) => m.type == meterType && meterPrices.containsKey(m.id))) {
      final r = parsePrice(meterPrices[m.id]!.text);
      if (r.error != null) return null;
      if (r.milli != null) out[m.id] = r.milli!;
    }
    return out;
  }

  bool _sameMap(Map<String, int> a, Map<String, int> b) => a.length == b.length && a.entries.every((e) => b[e.key] == e.value);

  String _amountText(int milli) => switch (method) {
    RFee.fixed || RFee.quantity => fmtVnd(mulDivRound(milli, 1, 1000)),
    RFee.meter => fmtMilli(milli, group: true),
    _ => fmtMilli(milli),
  };

  @override
  void dispose() {
    name.dispose();
    amount.dispose();
    for (final c in [...ratios.values, ...meterPrices.values]) {
      c.dispose();
    }
    super.dispose();
  }

  int? get _amountMilli {
    if (method == RFee.manual) return 0;
    if (method == RFee.fixed || method == RFee.quantity) {
      final v = parseVnd(amount.text);
      return v == null ? null : v * 1000;
    }
    // Đơn giá theo công tơ: "4.000" = bốn nghìn (không phải 4 đồng); phần trăm giữ cách đọc thập phân.
    return method == RFee.meter ? parsePrice(amount.text).milli : parseDec(amount.text).milli;
  }

  late final String _name0 = name.text;
  late final String _amount0 = amount.text;
  late final Map<TextEditingController, String> _mp0 = {for (final c in meterPrices.values) c: c.text};
  late final DateTime _start0 = start;
  bool get _dirty => name.text != _name0 || amount.text != _amount0 || start != _start0 || meterPrices.values.any((c) => c.text != _mp0[c]);

  @override
  Widget build(BuildContext context) => _DraftGuard(dirty: _dirty, child: _form(context));

  Widget _form(BuildContext context) {
    final am = _amountMilli;
    final others = widget.d.fees.where((x) => x.id != f?.id && x.method != RFee.percent && !x.archived).toList();
    final mp = method == RFee.meter ? _meterPriceMap : const <String, int>{};
    final changedRate = f != null && am != null && (am != f!.amountMilliFor(rateFrom) || (mp != null && !_sameMap(mp, f!.meterPricesFor(rateFrom))));
    final unit = meterType == RMeter.water ? 'm³' : 'kWh';
    final overlap = method == RFee.meter
        ? widget.d.fees.where((x) => x.id != f?.id && !x.archived && x.method == RFee.meter && (x.meterType ?? RMeter.electric) == meterType).toList()
        : const <RFee>[];
    final amountErr = method == RFee.meter ? parsePrice(amount.text).error : null;
    return FormSheetBody(
      action: FormSaveButton(
        label: 'Lưu mẫu phí',
        onPressed: name.text.trim().isEmpty || am == null || mp == null || (method == RFee.percent && base.isEmpty) || _startError != null
            ? null
            : () => _save(am, mp),
      ),
      children: [
        Text(f == null ? 'Mẫu phí mới' : 'Sửa mẫu phí', style: Theme.of(context).textTheme.titleLarge),
        const SizedBox(height: FormTokens.fieldGap),
        const _FormGroupTitle('Thông tin chung', first: true),
        TextField(controller: name, onChanged: (_) => setState(() {}), decoration: _field('Tên khoản phí', required: true)),
        _fieldGap,
        DropdownButtonFormField<int>(
          isExpanded: true,
          initialValue: group,
          decoration: _field('Nhóm (đối chiếu hoá đơn)'),
          items: [for (final e in RFee.groups.entries) DropdownMenuItem(value: e.key, child: Text(e.value))],
          onChanged: (v) => setState(() => group = v ?? group),
        ),
        const _FormGroupTitle('Cách tính & đơn giá'),
        DropdownButtonFormField<int>(
          isExpanded: true,
          initialValue: method,
          decoration: _field('Cách tính'),
          items: [for (final e in RFee.methods.entries) DropdownMenuItem(value: e.key, child: Text(e.value))],
          onChanged: f != null
              ? null // đổi cách tính làm sai lịch sử → tạo mẫu mới
              : (v) => setState(() {
                  method = v ?? method;
                  amount.clear();
                }),
        ),
        if (method != RFee.manual) ...[
          _fieldGap,
          TextField(
            controller: amount,
            keyboardType: method == RFee.fixed || method == RFee.quantity ? TextInputType.number : const TextInputType.numberWithOptions(decimal: true),
            inputFormatters: method == RFee.fixed || method == RFee.quantity ? const [ThousandsInputFormatter()] : null,
            onChanged: (_) => setState(() {}),
            decoration: InputDecoration(
              labelText: switch (method) {
                RFee.meter => 'Đơn giá / ${meterType == RMeter.water ? 'm³' : 'kWh'}',
                RFee.percent => 'Phần trăm',
                RFee.quantity => 'Đơn giá / đơn vị',
                _ => 'Số tiền',
              },
              suffixText: method == RFee.percent ? '%' : (method == RFee.meter ? 'đ/$unit' : 'đ'),
              helperText: method == RFee.meter && am != null ? '100 $unit × ${fmtMilli(am, group: true)} = ${_vnd(moneyOf(100000, am))}' : null,
              errorText: amountErr ?? (amount.text.isNotEmpty && am == null ? 'Số không hợp lệ' : null),
            ),
          ),
        ],
        if (method != RFee.manual && amount.text.trim().isEmpty) const _Note('Chưa nhập = chưa cấu hình (không coi là 0 đ). Muốn miễn phí hãy nhập 0.'),
        if (overlap.isNotEmpty)
          _Note(
            'Đã có khoản "${overlap.map((x) => x.name).join(', ')}" tính theo cùng loại công tơ — lưu thêm sẽ tính trùng tiền. Phát hành phiếu sẽ bị chặn.',
            error: true,
          ),
        if (changedRate)
          ListTile(
            contentPadding: EdgeInsets.zero,
            leading: const Icon(Icons.history_rounded),
            title: Text('Áp dụng giá mới từ ${_month(rateFrom).toLowerCase()}'),
            subtitle: const Text('Kỳ trước giữ giá cũ, phiếu đã phát hành không đổi'),
            onTap: () async {
              final r = await pickDateTime(context, rateFrom, withTime: false, title: 'Áp dụng từ tháng');
              if (r != null) setState(() => rateFrom = monthStart(r));
            },
          ),
        if (method == RFee.meter || allocation == RFee.byConsumption) ...[
          const SizedBox(height: FormTokens.fieldGap - 4),
          SegmentedButton<int>(
            segments: const [
              ButtonSegment(value: RMeter.electric, label: Text('Công tơ điện')),
              ButtonSegment(value: RMeter.water, label: Text('Công tơ nước')),
            ],
            selected: {meterType},
            onSelectionChanged: (s) => setState(() => meterType = s.first),
          ),
        ],
        if (method == RFee.meter && widget.d.meters.any((m) => m.type == meterType && meterPrices.containsKey(m.id))) ...[
          const SizedBox(height: FormTokens.fieldGap),
          const Text('Đơn giá riêng theo tầng', style: TextStyle(fontWeight: FontWeight.w600)),
          Text(
            'Để trống = dùng đơn giá chung${am == null ? '' : ' (${fmtMilli(am, group: true)} đ/$unit)'}',
            style: TextStyle(fontSize: 12, color: Theme.of(context).colorScheme.onSurfaceVariant),
          ),
          for (final m in widget.d.meters.where((m) => m.type == meterType && meterPrices.containsKey(m.id))) ...[
            const SizedBox(height: FormTokens.labelGap + 4),
            TextField(
              controller: meterPrices[m.id],
              keyboardType: const TextInputType.numberWithOptions(decimal: true),
              onChanged: (_) => setState(() {}),
              decoration: InputDecoration(
                labelText: '${widget.d.floor(m.floorId)?.name ?? 'Chung'} · ${m.name}',
                hintText: am == null ? null : fmtMilli(am),
                suffixText: 'đ/$unit',
                errorText: parsePrice(meterPrices[m.id]!.text).error,
              ),
            ),
          ],
        ],
        if (method == RFee.fixed || method == RFee.quantity || method == RFee.percent) const _FormGroupTitle('Chia cho người thuê'),
        if (method == RFee.fixed || method == RFee.quantity)
          DropdownButtonFormField<int>(
            isExpanded: true,
            initialValue: allocation,
            decoration: _field('Phân bổ'),
            items: [
              for (final e in RFee.allocations.entries.where((e) => method == RFee.fixed || [RFee.perTenant, RFee.perFloor, RFee.byHeadcount].contains(e.key)))
                DropdownMenuItem(value: e.key, child: Text(e.value)),
            ],
            onChanged: (v) => setState(() => allocation = v ?? allocation),
          ),
        if (method == RFee.fixed && allocation == RFee.byRatio)
          for (final e in ratios.entries) ...[
            _fieldGap,
            TextField(
              controller: e.value,
              keyboardType: const TextInputType.numberWithOptions(decimal: true),
              decoration: InputDecoration(labelText: 'Tỷ lệ ${widget.d.tenants[e.key]?.name ?? ''}', suffixText: '%'),
            ),
          ],
        if (method == RFee.percent) ...[
          const Text('Tính trên các khoản', style: TextStyle(fontWeight: FontWeight.w600)),
          Wrap(
            spacing: 6,
            children: [
              for (final o in others)
                FilterChip(label: Text(o.name), selected: base.contains(o.id), onSelected: (v) => setState(() => v ? base.add(o.id) : base.remove(o.id))),
            ],
          ),
        ],
        const _FormGroupTitle('Thời gian & chu kỳ'),
        _Stepper(label: 'Chu kỳ (tháng / lần)', value: cycle, min: 1, max: 12, onChanged: (v) => setState(() => cycle = v)),
        // Tháng bắt đầu áp dụng — sửa được cả khi đã tạo (không muộn hơn kỳ đã phát hành phiếu có khoản này)
        ListTile(
          contentPadding: EdgeInsets.zero,
          leading: const Icon(Icons.event_rounded),
          title: Text('Áp dụng từ ${_month(start).toLowerCase()}'),
          subtitle: _startError != null
              ? Text(_startError!, style: const TextStyle(color: AppColors.expense))
              : (f != null ? const Text('Chạm để đổi tháng bắt đầu') : null),
          trailing: const Icon(Icons.edit_calendar_rounded, size: 20),
          onTap: () async {
            final r = await pickDateTime(context, start, withTime: false, title: 'Áp dụng từ tháng');
            if (r != null) setState(() => start = monthStart(r));
          },
        ),
        if (f != null && f!.rateHistoryRaw.length > 1) ...[
          const SizedBox(height: 4),
          const Text('Các mốc đổi giá', style: TextStyle(fontWeight: FontWeight.w600)),
          for (final (i, h) in f!.rateHistoryRaw.indexed)
            ListTile(
              contentPadding: EdgeInsets.zero,
              dense: true,
              leading: Icon(i == 0 ? Icons.flag_rounded : Icons.trending_up_rounded, size: 20),
              title: Text('Từ ${_month(DateTime.parse('${h['from']}-01')).toLowerCase()}'),
              subtitle: Text(
                '${_amountText(milliOf(h['amount']))} ${method == RFee.meter ? 'đ/$unit' : (method == RFee.percent ? '%' : 'đ')}'
                '${i == 0 ? ' · giá ban đầu (đổi bằng tháng bắt đầu)' : ''}',
              ),
              trailing: i == 0
                  ? null
                  : Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        IconButton(
                          tooltip: 'Đổi tháng áp dụng',
                          icon: const Icon(Icons.edit_calendar_rounded, size: 20),
                          onPressed: () => _moveRate('${h['from']}'),
                        ),
                        IconButton(
                          tooltip: 'Bỏ mốc giá này',
                          icon: const Icon(Icons.delete_outline_rounded, size: 20, color: AppColors.expense),
                          onPressed: () => _removeRate('${h['from']}'),
                        ),
                      ],
                    ),
            ),
        ],
        if (f != null) ...[
          const SizedBox(height: FormTokens.labelGap),
          Wrap(
            spacing: 8,
            runSpacing: 4,
            children: [
              TextButton.icon(
                onPressed: () {
                  RentalActions(ref.read(storeProvider)).archive(E.rentalFeeTemplates, f!.id, archived: !f!.archived);
                  Navigator.pop(context);
                },
                icon: Icon(f!.archived ? Icons.restart_alt_rounded : Icons.pause_circle_outline_rounded),
                label: Text(f!.archived ? 'Dùng lại khoản phí' : 'Ngừng áp dụng (giữ lịch sử)'),
              ),
              TextButton.icon(
                style: TextButton.styleFrom(foregroundColor: AppColors.expense),
                onPressed: () async {
                  final done = await _deleteFee(context, RentalActions(ref.read(storeProvider)), f!);
                  if (done && mounted) Navigator.pop(context);
                },
                icon: const Icon(Icons.delete_outline_rounded),
                label: const Text('Xoá khoản phí'),
              ),
            ],
          ),
        ],
      ],
    );
  }

  Future<void> _moveRate(String fromKey) async {
    final r = await pickDateTime(context, DateTime.parse('$fromKey-01'), withTime: false, title: 'Áp dụng giá này từ tháng');
    if (r == null || !mounted) return;
    try {
      RentalActions(ref.read(storeProvider)).moveRate(f!, fromKey, monthStart(r));
      _reload();
    } on StateError catch (e) {
      showToast(context, e.message, error: true);
    }
  }

  Future<void> _removeRate(String fromKey) async {
    if (!await confirm(
      context,
      'Bỏ mốc giá ${_month(DateTime.parse('$fromKey-01')).toLowerCase()}?',
      message: 'Từ tháng đó dùng lại giá của mốc trước. Phiếu đã phát hành không đổi.',
      ok: 'Bỏ mốc',
      danger: true,
    )) {
      return;
    }
    if (!mounted) return;
    RentalActions(ref.read(storeProvider)).removeRate(f!, fromKey);
    _reload();
  }

  Future<void> _save(int am, Map<String, int> mp) async {
    final store = ref.read(storeProvider);
    final zero = (method != RFee.manual && method != RFee.percent && am == 0) || mp.values.any((v) => v == 0);
    if (zero &&
        !await confirm(
          context,
          'Giá 0 đ — miễn phí?',
          message: am == 0 ? '"${name.text.trim()}" sẽ được tính 0 đ cho mọi người thuê.' : 'Có tầng đặt giá riêng 0 đ (miễn phí).',
          ok: 'Đúng, miễn phí',
        )) {
      return;
    }
    if (!mounted) return;
    final ratioMap = <String, num>{
      for (final e in ratios.entries)
        if (parseDec(e.value.text).milli case final v?) e.key: milliToJson(v),
    };
    // Đổi tháng bắt đầu trước (dời cả mốc giá đầu), rồi ghi phần còn lại lên bản mới nhất
    if (f != null && start != f!.start) {
      try {
        RentalActions(store).setFeeStart(f!, start);
      } on StateError catch (e) {
        showToast(context, e.message, error: true);
        return;
      }
      f = RFee(store.get(E.rentalFeeTemplates, f!.id)!);
    }
    final rec = {
      ...?f?.m,
      'id': f?.id ?? newId(),
      'propertyId': widget.d.property.id,
      'name': name.text.trim(),
      'feeGroup': group,
      'method': method,
      'meterType': method == RFee.meter || allocation == RFee.byConsumption ? meterType : null,
      'allocation': allocation,
      'cycleMonths': cycle,
      'startPeriod': isoDay(start),
      'percentBaseJson': method == RFee.percent ? jsonEncode(base.toList()) : null,
      'ratiosJson': allocation == RFee.byRatio ? jsonEncode(ratioMap) : null,
      'sortOrder': f?.sortOrder ?? widget.d.fees.length,
      if (f == null) 'amount': milliToJson(am),
    };
    final saved = RFee(store.put(E.rentalFeeTemplates, rec));
    if (f == null) {
      // Mẫu mới có giá riêng theo tầng: ghi mốc giá đầu tiên tại kỳ bắt đầu
      if (mp.isNotEmpty) RentalActions(store).changeRate(saved, start, am, meterPrices: mp);
    } else if (am != f!.amountMilliFor(rateFrom) || !_sameMap(mp, f!.meterPricesFor(rateFrom))) {
      RentalActions(store).changeRate(saved, rateFrom, am, meterPrices: mp);
    }
    Navigator.pop(context);
  }
}

// ═══════════════════════════════ Khối trang chủ ═══════════════════════════════

/// Khối "Nhà cho thuê" trên trang chủ: kỳ tháng này của nhà đang chọn. Ẩn mặc định; chưa có nhà → không hiện gì.
class RentalHomeBlock extends ConsumerWidget {
  const RentalHomeBlock({super.key, this.hide = false, this.interactive = true, this.compact = false, this.detailed = false});
  final bool hide;
  final bool interactive;
  final bool compact;
  final bool detailed;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final store = ref.watchTables(rentalTables);
    final props = store.all(E.rentalProperties).map(RProperty.new).where((p) => !p.archived).toList()..sort((a, b) => a.sortOrder.compareTo(b.sortOrder));
    if (props.isEmpty) return const SizedBox.shrink();
    final scheme = Theme.of(context).colorScheme;
    void open() => interactive ? GoRouter.of(context).push('/rental') : null;
    final p = props.where((x) => x.id == store.meta(_metaProperty)).firstOrNull ?? props.first;
    final d = RentalData.of(store, p.id);
    final now = DateTime.now();
    final period = d.periodOf(now);
    final s = period == null || period.isCancelled ? null : summarizePeriod(d, period);
    String m(int v) => hide ? '••••' : _vnd(v);
    String sm(int v) => hide ? '••••' : _signed(v);
    Widget cell(String label, String value, {Color? color, String? hint}) => Expanded(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            label,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(fontSize: 12, color: scheme.onSurfaceVariant),
          ),
          const SizedBox(height: 2),
          FittedBox(
            fit: BoxFit.scaleDown,
            alignment: Alignment.centerLeft,
            child: Text(
              value,
              style: TextStyle(fontWeight: FontWeight.w800, fontSize: 14.5, color: color),
            ),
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
    );
    final diff = s == null ? null : (s.settledDiff ?? s.projectedDiff);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        SectionTitle(
          'Nhà cho thuê',
          trailing: TextButton(onPressed: interactive ? open : null, child: const Text('Chi tiết')),
        ),
        AppCard(
          onTap: interactive ? open : null,
          padding: EdgeInsets.all(compact ? 12 : 16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Expanded(
                    child: Text(
                      '${p.name} · ${_month(now).toLowerCase()}',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(fontWeight: FontWeight.w700),
                    ),
                  ),
                  if (s != null) Text('${s.doneSteps}/5 bước', style: TextStyle(fontSize: 12, color: scheme.onSurfaceVariant)),
                ],
              ),
              SizedBox(height: compact ? 6 : 10),
              if (s == null)
                Text('Chưa mở kỳ tháng này', style: TextStyle(color: scheme.onSurfaceVariant))
              else ...[
                Row(
                  children: [
                    cell('Còn phải thu', m(s.outstanding), color: s.outstanding > 0 ? AppColors.expense : AppColors.income),
                    cell('Tiền đang giữ', m(s.cashHeld)),
                    cell(
                      'Chênh lệch',
                      sm(diff!),
                      color: s.settled ? (diff < 0 ? AppColors.expense : AppColors.income) : scheme.onSurfaceVariant,
                      hint: s.settled ? 'đã quyết toán' : 'dự kiến',
                    ),
                  ],
                ),
                if (detailed) ...[
                  const SizedBox(height: 10),
                  ClipRRect(
                    borderRadius: BorderRadius.circular(4),
                    child: LinearProgressIndicator(value: s.doneSteps / 5, minHeight: 5, backgroundColor: scheme.surfaceContainerHighest),
                  ),
                  const SizedBox(height: 6),
                  Text(
                    'Thực thu ${m(s.receivedTotal)} · thực chi ${m(s.paidOut)}${props.length > 1 ? ' · ${props.length} nhà' : ''}',
                    style: TextStyle(fontSize: 12, color: scheme.onSurfaceVariant),
                  ),
                ],
              ],
            ],
          ),
        ),
      ],
    );
  }
}

/// Ngừng dùng nhà: **Lưu trữ** (ẩn, giữ lịch sử) hoặc **Xoá** (chỉ nhà nhập nhầm / chưa sử dụng). Lý do chặn theo dữ liệu thật:
/// còn kỳ đang mở → mở đúng kỳ đó để xử lý; có lịch sử → chỉ lưu trữ. Nhà đã đồng bộ chỉ báo "đã xoá" khi máy chủ xác nhận.
class _PropertyRemovalCard extends ConsumerStatefulWidget {
  const _PropertyRemovalCard({required this.d});
  final RentalData d;

  @override
  ConsumerState<_PropertyRemovalCard> createState() => _PropertyRemovalCardState();
}

class _PropertyRemovalCardState extends ConsumerState<_PropertyRemovalCard> {
  bool _busy = false;

  RProperty get p => widget.d.property;

  Future<void> _archive() async {
    if (!await confirm(
      context,
      'Lưu trữ nhà "${p.name}"?',
      message: 'Ẩn khỏi danh sách nhà đang dùng. Giữ toàn bộ lịch sử, phiếu, báo cáo và số tiền đã thu.',
      ok: 'Lưu trữ',
    )) {
      return;
    }
    final store = ref.read(storeProvider);
    RentalActions(store).archive(E.rentalProperties, p.id);
    if (store.meta(_metaProperty) == p.id) store.setMeta(_metaProperty, null);
    if (!mounted) return;
    showToast(context, 'Đã lưu trữ nhà "${p.name}"');
    Navigator.pop(context);
  }

  Future<void> _delete(PropertyDependencies deps) async {
    if (!await _confirmDelete(deps) || !mounted) return;
    final store = ref.read(storeProvider);
    setState(() => _busy = true);
    final r = await RentalActions(store).deleteProperty(p.id, ref.read(apiProvider));
    if (!mounted) return;
    setState(() => _busy = false);
    switch (r) {
      case PropertyDeleteResult.deleted:
        if (store.meta(_metaProperty) == p.id) store.setMeta(_metaProperty, null);
        showToast(context, 'Đã xoá nhà "${p.name}"');
        Navigator.pop(context);
      case PropertyDeleteResult.offline:
        showToast(context, 'Chưa kết nối được máy chủ — nhà chưa bị xoá. Kiểm tra mạng rồi bấm Xoá nhà lần nữa.', error: true);
      case PropertyDeleteResult.periodOpen || PropertyDeleteResult.inUse:
        // Thiết bị khác vừa thêm kỳ / dữ liệu: đồng bộ để thẻ hiện đúng lý do và lối xử lý
        ref.read(syncProvider).schedule(const Duration(milliseconds: 50));
        showToast(context, 'Nhà vừa có thêm dữ liệu (có thể từ thiết bị khác) — chưa xoá. Xem lý do bên dưới.', error: true);
      case PropertyDeleteResult.failed:
        showToast(context, 'Máy chủ chưa cho xoá nhà này — chưa thay đổi gì. Thử lại sau.', error: true);
    }
  }

  /// Gõ đúng tên nhà mới bật nút Xoá (tránh xoá nhầm nhà).
  Future<bool> _confirmDelete(PropertyDependencies deps) async =>
      await showDialog<bool>(
        context: context,
        builder: (_) => _DeletePropertyDialog(name: p.name, configSummary: deps.configSummary),
      ) ??
      false;

  @override
  Widget build(BuildContext context) {
    final deps = propertyDependencies(widget.d);
    final scheme = Theme.of(context).colorScheme;
    final period = deps.blockingPeriod;
    final deleteHint = switch (deps.removal) {
      PropertyRemoval.delete => 'Dành cho nhà nhập nhầm / chưa sử dụng. Xoá cả ${deps.configSummary}.',
      PropertyRemoval.periodOpen => '${_month(period!.period)} đang mở. Xử lý kỳ này (xoá kỳ nháp nếu tạo nhầm) rồi thử lại.',
      PropertyRemoval.archiveOnly => 'Đã có ${deps.historyReasons.join(', ')} — dùng Lưu trữ để giữ lịch sử.',
    };
    return AppCard(
      padding: EdgeInsets.zero,
      child: Column(
        children: [
          ListTile(
            leading: const Icon(Icons.inventory_2_outlined),
            title: const Text('Lưu trữ nhà'),
            subtitle: const Text('Ẩn khỏi danh sách, giữ toàn bộ lịch sử và báo cáo.'),
            onTap: _busy ? null : _archive,
          ),
          const Divider(height: 1),
          ListTile(
            key: const ValueKey('deleteProperty'),
            leading: _busy
                ? const SizedBox(width: 24, height: 24, child: CircularProgressIndicator(strokeWidth: 2))
                : Icon(Icons.delete_outline_rounded, color: deps.removal == PropertyRemoval.delete ? AppColors.expense : scheme.outline),
            title: Text('Xoá nhà', style: TextStyle(color: deps.removal == PropertyRemoval.delete ? AppColors.expense : scheme.outline)),
            subtitle: Text(deleteHint),
            trailing: period != null && deps.removal == PropertyRemoval.periodOpen
                ? TextButton(onPressed: () => _openPeriod(context, p.id, period.id), child: const Text('Mở kỳ'))
                : null,
            onTap: _busy || deps.removal != PropertyRemoval.delete ? null : () => _delete(deps),
          ),
        ],
      ),
    );
  }
}

/// Hộp thoại xoá nhà: tự giữ / huỷ bộ điều khiển ô nhập (không huỷ khi hiệu ứng đóng còn chạy).
class _DeletePropertyDialog extends StatefulWidget {
  const _DeletePropertyDialog({required this.name, required this.configSummary});
  final String name;
  final String configSummary;

  @override
  State<_DeletePropertyDialog> createState() => _DeletePropertyDialogState();
}

class _DeletePropertyDialogState extends State<_DeletePropertyDialog> {
  final _ctrl = TextEditingController();

  @override
  void dispose() {
    _ctrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final match = _ctrl.text.trim() == widget.name.trim();
    return AlertDialog(
      title: Text('Xoá nhà "${widget.name}"?'),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text('Xoá hẳn nhà nhập nhầm / chưa sử dụng, cùng ${widget.configSummary}. Không thể hoàn tác.'),
          const SizedBox(height: 4),
          Text('Muốn ngừng dùng mà vẫn giữ lịch sử, hãy chọn Lưu trữ.', style: TextStyle(color: Theme.of(context).colorScheme.onSurfaceVariant, fontSize: 13)),
          const SizedBox(height: 12),
          TextField(
            key: const ValueKey('deletePropertyName'),
            controller: _ctrl,
            autofocus: true,
            decoration: const InputDecoration(labelText: 'Nhập tên nhà để xác nhận'),
            onChanged: (_) => setState(() {}),
          ),
        ],
      ),
      actions: [
        TextButton(onPressed: () => Navigator.pop(context, false), child: const Text('Huỷ')),
        FilledButton(
          style: FilledButton.styleFrom(backgroundColor: AppColors.expense, minimumSize: const Size(64, 40)),
          onPressed: match ? () => Navigator.pop(context, true) : null,
          child: const Text('Xoá nhà'),
        ),
      ],
    );
  }
}

/// Menu phụ của phiếu đã phát hành: xác nhận / bỏ xác nhận đã gửi phiếu. App không tự gửi phiếu — người dùng tự gửi
/// (dán nội dung đã sao chép vào Zalo / tin nhắn) rồi xác nhận ở đây. Chỉ đổi thông tin gửi; tiền đã thu, giao dịch, phân bổ giữ nguyên.
class _SentMenu extends ConsumerWidget {
  const _SentMenu({required this.s});
  final RStatement s;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final sent = s.sentAt != null;
    return PopupMenuButton<bool>(
      key: ValueKey('sentMenu:${s.id}'),
      tooltip: 'Thao tác khác',
      icon: const Icon(Icons.more_vert_rounded, size: 20),
      padding: EdgeInsets.zero,
      onSelected: (v) {
        RentalActions(ref.read(storeProvider)).markSent(s, sent: v, channel: v ? 'manual' : null);
        showToast(context, v ? 'Đã xác nhận đã gửi phiếu' : 'Đã bỏ xác nhận gửi phiếu');
      },
      itemBuilder: (_) => [
        PopupMenuItem(
          value: !sent,
          child: ListTile(
            contentPadding: EdgeInsets.zero,
            leading: Icon(sent ? Icons.undo_rounded : Icons.mark_email_read_outlined),
            title: Text(sent ? 'Bỏ xác nhận gửi phiếu' : 'Xác nhận đã gửi phiếu'),
            subtitle: Text(sent ? 'Chỉ bỏ ghi nhận gửi, không đổi số tiền đã thu' : 'Dùng khi bạn đã tự gửi phiếu cho khách'),
          ),
        ),
      ],
    );
  }
}
