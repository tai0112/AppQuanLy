import 'dart:async';
import 'dart:convert';
import 'dart:io' show File;

import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:geolocator/geolocator.dart' show Geolocator;
import 'package:go_router/go_router.dart';
import 'package:table_calendar/table_calendar.dart';

import '../core/format.dart';
import '../core/icons.dart';
import '../core/theme.dart';
import '../core/ui.dart';
import '../data/local_store.dart';
import '../data/location.dart';
import '../data/logic.dart';
import '../data/lunar.dart';
import '../data/map/favorite_places.dart';
import '../data/map/place_suggest.dart';
import '../data/models.dart';
import '../data/ocr.dart';
import '../data/receipt_reader.dart';
import '../data/recent_photo.dart';
import '../data/calendar_look.dart';
import '../data/holidays.dart';
import '../data/time_config.dart';
import '../data/notify_prefs.dart';
import '../data/session.dart';
import '../data/savings_goals.dart';
import '../data/tx_entry.dart';
import '../data/tx_save_trace.dart';
import '../data/tx_write.dart';
import '../data/quick_entry/entry_draft.dart' show DraftLine;
import '../data/quick_entry/quick_prefs.dart';
import '../providers.dart';
import 'camera_capture.dart';
import 'common.dart';
import 'date_range_sheet.dart';
import 'holidays_view.dart';
import 'jars.dart' show JarLinkedTxnPage;
import 'map/favorite_places_ui.dart';
import 'map/location_picker.dart';
import 'map/map_form_hints.dart';
import 'quick_entry.dart' show quickEntryRepoOf;
import 'quick_entry_form.dart';
import 'quick_entry_open.dart';
import 'quick_entry_preview.dart' show MicHintCard;
import 'quick_entry_voice.dart' show speechEngineProvider, voiceEnabled, voiceInputProvider;
import 'recent_photo_card.dart';
import 'registry.dart' show HomeLayout;
import 'txn_conflicts.dart';
import '../core/motion.dart';
import '../core/open_drafts.dart';

Color txColor(int type) => switch (type) {
  TxType.income => AppColors.income,
  TxType.transfer => AppColors.transfer,
  _ => AppColors.expense,
};

/// Ngày mà nút "+" chung sẽ dùng khi thêm giao dịch (ngày đang chọn ở dạng lịch); null = bây giờ.
final txAddDate = ValueNotifier<DateTime?>(null);

/// Giữ giờ hiện tại nhưng đổi sang ngày [day].
DateTime atDay(DateTime? day) {
  final now = DateTime.now();
  if (day == null) return now;
  final l = day.toLocal();
  return DateTime(l.year, l.month, l.day, now.hour, now.minute);
}

/// Một dòng giao dịch.
/// Danh sách giao dịch gom nhóm theo từng ngày, có tổng thu/chi mỗi ngày và khoảng cách rõ ràng.
class GroupedTxDays extends ConsumerWidget {
  const GroupedTxDays({super.key, required this.items});
  final List<Txn> items;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final f = ref.read(financeProvider);
    final scheme = Theme.of(context).colorScheme;
    final byDay = <DateTime, List<Txn>>{};
    for (final t in items) {
      byDay.putIfAbsent(dateOnly(t.occurredAt), () => []).add(t);
    }
    final days = byDay.keys.toList()..sort((a, b) => b.compareTo(a));
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        for (final (i, day) in days.indexed)
          () {
            final dayItems = byDay[day]!;
            final dt = f.totals(dayItems);
            final card = Padding(
              padding: EdgeInsets.only(bottom: i == days.length - 1 ? 0 : 12),
              child: RepaintBoundary(
                child: AppCard(
                  padding: const EdgeInsets.symmetric(vertical: 8),
                  child: Column(
                    children: [
                      Padding(
                        padding: const EdgeInsets.fromLTRB(14, 4, 14, 6),
                        child: Row(
                          children: [
                            Expanded(
                              child: Text(Fmt.dayHeader(day), style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 13.5)),
                            ),
                            if (dt.income > 0)
                              Text(
                                '+${Fmt.compact(dt.income)}  ',
                                style: const TextStyle(color: AppColors.income, fontWeight: FontWeight.w700, fontSize: 13),
                              ),
                            if (dt.expense > 0)
                              Text(
                                '-${Fmt.compact(dt.expense)}',
                                style: const TextStyle(color: AppColors.expense, fontWeight: FontWeight.w700, fontSize: 13),
                              ),
                          ],
                        ),
                      ),
                      Divider(height: 1, thickness: 1, indent: 14, endIndent: 14, color: scheme.outlineVariant.withValues(alpha: 0.35)),
                      const SizedBox(height: 4),
                      for (final (j, tx) in dayItems.indexed) ...[if (j > 0) const SizedBox(height: 4), TxTile(txn: tx)],
                    ],
                  ),
                ),
              ),
            );
            return i < 6 ? card.stagger(i, slow: true) : card;
          }(),
      ],
    );
  }
}

class TxTile extends ConsumerWidget {
  const TxTile({super.key, required this.txn, this.showDate = false});
  final Txn txn;
  final bool showDate;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    // Chỉ theo dõi thứ dòng này hiển thị: thêm/sửa giao dịch KHÁC không làm dòng này dựng lại.
    ref.watch(financeProvider.select((f) => (f.categories, f.accounts, f.currencies, f.settings, f.photosOf(txn.id))));
    final f = ref.read(financeProvider);
    final cat = f.category(txn.categoryId);
    final acc = f.account(txn.accountId);
    final photos = f.photosOf(txn.id); // tra sẵn, không quét toàn bộ ảnh cho từng dòng
    final isTransfer = txn.type == TxType.transfer;
    final scheme = Theme.of(context).colorScheme;
    final catColor = isTransfer ? AppColors.transfer : hexColor(cat?.color, scheme.primary);
    final title = isTransfer ? 'Chuyển khoản' : (cat?.name ?? txn.categoryName ?? 'Không có danh mục');
    final accLabel = isTransfer
        ? '${acc?.name ?? '?'} → ${f.account(txn.toAccountId)?.name ?? '?'}${f.needsReconcile(txn) ? ' · cần đối soát' : ''}'
        : (acc?.name ?? '');
    final extraMeta = [if (txn.location?.isNotEmpty == true) '📍 ${txn.location!}', if (showDate) Fmt.dateShort(txn.occurredAt)].join(' · ');
    // Bấm vào giao dịch: thẻ "biến hình" thành màn sửa giao dịch
    return OpenCard(
      radius: 14,
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 9),
      page: TransactionEditPage(id: txn.id, type: txn.type),
      child: Row(
        children: [
          // Có ảnh → ảnh; không có ảnh → biểu tượng danh mục (cùng cỡ 44 để các dòng thẳng hàng)
          if (photos.isNotEmpty) _StackedTxPhotos(photos: photos) else CircleIcon(icon: isTransfer ? 'sync_alt' : cat?.icon, color: catColor, size: 44),
          const SizedBox(width: 12),
          Expanded(
            child: _TxMetaColumn(
              title: title,
              catColor: catColor,
              note: txn.note,
              accLabel: accLabel,
              extraMeta: extraMeta,
              isRecurring: txn.recurringRuleId != null,
            ),
          ),
          const SizedBox(width: 8),
          _TxAmountBox(
            child: CountText(
              values: [txn.amount],
              text: (cv) =>
                  (txn.type == TxType.expense
                      ? '-'
                      : txn.type == TxType.income
                      ? '+'
                      : '') +
                  f.money(cv[0], txn.currencyCode),
              style: TextStyle(fontWeight: FontWeight.w700, color: txColor(txn.type)),
            ),
          ),
        ],
      ),
    );
  }
}

/// Số tiền ở cuối dòng giao dịch: tối đa ~42% bề ngang màn hình, thiếu chỗ thì thu nhỏ chữ (màn hẹp + chữ lớn)
/// → cột tên / ghi chú luôn còn chỗ, không tràn. Số tiền bình thường hiển thị y như cũ.
class _TxAmountBox extends StatelessWidget {
  const _TxAmountBox({required this.child});
  final Widget child;

  @override
  Widget build(BuildContext context) => ConstrainedBox(
    constraints: BoxConstraints(maxWidth: MediaQuery.sizeOf(context).width * 0.42),
    child: FittedBox(fit: BoxFit.scaleDown, alignment: Alignment.centerRight, child: child),
  );
}

class _TxMetaColumn extends StatelessWidget {
  const _TxMetaColumn({
    required this.title,
    required this.catColor,
    required this.note,
    required this.accLabel,
    required this.extraMeta,
    this.isRecurring = false,
  });
  final String title;
  final Color catColor;
  final String? note;
  final String accLabel;
  final String extraMeta;
  final bool isRecurring;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            Container(
              width: 3.5,
              height: 14,
              margin: const EdgeInsets.only(right: 7),
              decoration: BoxDecoration(color: catColor, borderRadius: BorderRadius.circular(2)),
            ),
            Flexible(
              child: Text(
                title,
                style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 14),
                overflow: TextOverflow.ellipsis,
              ),
            ),
            if (isRecurring) const Padding(padding: EdgeInsets.only(left: 4), child: Icon(Icons.repeat_rounded, size: 14)),
          ],
        ),
        if (note?.isNotEmpty == true) ...[
          const SizedBox(height: 3),
          Row(
            children: [
              Icon(Icons.sticky_note_2_outlined, size: 12.5, color: catColor.withValues(alpha: 0.85)),
              const SizedBox(width: 5),
              Expanded(
                child: Text(
                  note!,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(fontSize: 12.5, color: scheme.onSurface.withValues(alpha: 0.88)),
                ),
              ),
            ],
          ),
        ],
        if (accLabel.isNotEmpty || extraMeta.isNotEmpty) ...[
          const SizedBox(height: 4),
          Row(
            children: [
              if (accLabel.isNotEmpty)
                Flexible(
                  child: Container(
                    padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 1.5),
                    decoration: BoxDecoration(
                      color: scheme.primary.withValues(alpha: 0.08),
                      borderRadius: BorderRadius.circular(6),
                      border: Border.all(color: scheme.primary.withValues(alpha: 0.16), width: 0.8),
                    ),
                    // Icon + tên gộp chung một dòng chữ: chip hẹp đến đâu cũng chỉ cắt "…", không bị tràn như Row(icon, chữ)
                    child: Text.rich(
                      TextSpan(
                        children: [
                          WidgetSpan(
                            alignment: PlaceholderAlignment.middle,
                            child: Padding(
                              padding: const EdgeInsets.only(right: 4),
                              child: Icon(Icons.account_balance_wallet_outlined, size: 10.5, color: scheme.primary),
                            ),
                          ),
                          TextSpan(text: accLabel),
                        ],
                      ),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(fontSize: 10.5, fontWeight: FontWeight.w600, color: scheme.primary),
                    ),
                  ),
                ),
              if (accLabel.isNotEmpty && extraMeta.isNotEmpty) const SizedBox(width: 6),
              if (extraMeta.isNotEmpty)
                Expanded(
                  child: Text(
                    extraMeta,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(fontSize: 11.5, color: scheme.onSurfaceVariant),
                  ),
                ),
            ],
          ),
        ],
      ],
    );
  }
}

/// Hiển thị ảnh giao dịch dạng xếp đè lên nhau; nếu có nhiều hơn 2 ảnh thì hiện huy hiệu +1, +2...
class _StackedTxPhotos extends StatelessWidget {
  const _StackedTxPhotos({required this.photos});
  final List<String> photos;

  @override
  Widget build(BuildContext context) {
    final visible = photos.length > 2 ? 2 : photos.length;
    final extra = photos.length - visible;
    const size = 44.0;
    const step = 14.0;
    final totalW = size + (visible - 1) * step;
    final surface = Theme.of(context).colorScheme.surface;

    return SizedBox(
      width: totalW,
      height: size,
      child: Stack(
        clipBehavior: Clip.none,
        children: [
          for (var i = 0; i < visible; i++)
            Positioned(
              left: i * step,
              top: 0,
              width: size,
              height: size,
              child: Container(
                decoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(10),
                  border: Border.all(color: surface, width: 1.5),
                  boxShadow: [BoxShadow(color: Colors.black.withValues(alpha: 0.08), blurRadius: 4, offset: const Offset(0, 1))],
                ),
                child: ClipRRect(
                  borderRadius: BorderRadius.circular(8.5),
                  child: Stack(
                    fit: StackFit.expand,
                    children: [
                      FileImage2(photos[i], radius: 0),
                      if (i == visible - 1 && extra > 0)
                        Container(
                          color: Colors.black.withValues(alpha: 0.52),
                          alignment: Alignment.center,
                          child: Text(
                            '+$extra',
                            style: const TextStyle(color: Colors.white, fontWeight: FontWeight.w800, fontSize: 13),
                          ),
                        ),
                    ],
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }
}

/// Danh sách giao dịch: dạng danh sách hoặc lịch, lọc theo tháng / loại / tìm kiếm.
class TransactionsPage extends ConsumerStatefulWidget {
  const TransactionsPage({super.key, this.showFab = false});
  final bool showFab;

  @override
  ConsumerState<TransactionsPage> createState() => _TransactionsPageState();
}

class _TransactionsPageState extends ConsumerState<TransactionsPage> {
  late bool calendar = ref.read(storeProvider).meta('transactionsView') != 'list';
  Timer? _searchTimer;
  String? accountFilter;
  DateTime month = DateTime.now();
  DateTime selectedDay = dateOnly(DateTime.now());

  /// Khoảng ngày tự chọn (từ ngày → đến ngày, tính cả hai đầu); null = xem theo tháng.
  DateTimeRange? range;
  int? type;
  MoneySource source = MoneySource.all;

  /// Danh mục đang lọc (chọn nhiều). Chọn danh mục cha thì gồm cả danh mục con.
  final Set<String> cats = {};
  String query = '';
  final search = TextEditingController();

  /// Ô ngày đã dựng: nếu dữ liệu của ô không đổi thì dùng lại đúng widget cũ → Flutter bỏ qua, không dựng lại.
  /// (Thêm 1 giao dịch chỉ làm 1 ô vẽ lại thay vì cả 42 ô.)
  final _cellCache = <DateTime, (String, Widget)>{};

  /// Dòng giao dịch đã dựng, dùng lại khi bản ghi không đổi (cùng đối tượng dữ liệu).
  final _rowCache = <String, (Object, Widget)>{};
  String _cellEnv = '';

  /// Vuốt lịch sang tháng khác: lịch tự trượt trang; đợi trượt xong mới đổi tháng (tiêu đề, tổng, danh sách)
  /// để phần tính toán / dựng lại không chen vào giữa hiệu ứng trượt.
  Timer? _pageTimer;

  /// Trang lịch đang hiện trong lúc chờ đổi tháng (giữ lịch đứng yên ở trang mới nếu có gì dựng lại giữa chừng).
  DateTime? _calFocus;

  /// Tháng hiển thị ở phần đầu trang trong lúc lịch đang trượt (đổi cùng lúc với lịch, chỉ phần đầu dựng lại).
  final _headerMonth = ValueNotifier<DateTime?>(null);

  /// Hướng đổi tháng gần nhất (+1 tháng sau, -1 tháng trước) → tiêu đề trượt ngang đúng hướng.
  int _dir = 1;

  @override
  void dispose() {
    _pageTimer?.cancel();
    _searchTimer?.cancel();
    _headerMonth.dispose();
    search.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    // Đang xem khoảng ngày tự chọn → luôn dạng danh sách (lịch chỉ hiện được một tháng).
    final showCal = calendar && range == null;
    txAddDate.value = showCal ? selectedDay : null; // nút + ở thanh dưới thêm vào ngày đang chọn
    final f = ref.watch(financeProvider);
    final (from, to) = _period(f);
    var list = _filtered(f, f.inRange(from, to), withType: false);
    final unfiltered = source == MoneySource.all && accountFilter == null && cats.isEmpty && query.isEmpty;
    final totals = unfiltered ? f.totalsIn(from, to) : f.totals(list);
    if (type != null) list = list.where((t) => t.type == type).toList();

    final canAdd = ref.watch(sessionProvider).can(Perm.giaoDich);
    return Scaffold(
      resizeToAvoidBottomInset: false,
      floatingActionButton: widget.showFab && canAdd ? QuickAddFab(day: () => txAddDate.value, mic: true, size: 56, radius: 16) : null,
      appBar: AppBar(
        title: const Text('Giao dịch'),
        actions: [
          IconButton(tooltip: 'Giao dịch định kỳ', onPressed: () => context.push('/recurring'), icon: const Icon(Icons.event_repeat_rounded)),
          Padding(
            padding: const EdgeInsets.only(right: 12),
            child: PillToggle<bool>(
              value: showCal,
              values: const [false, true],
              icons: const [Icons.view_agenda_rounded, Icons.calendar_month_rounded],
              onChanged: (v) => setState(() {
                calendar = v;
                ref.read(storeProvider).setMeta('transactionsView', v ? 'calendar' : 'list');
                if (v) range = null; // xem lịch → quay về theo tháng
              }),
            ),
          ),
        ],
      ),
      // Vuốt từ mép trái / phải màn hình để lùi / tiến một tháng.
      body: EdgeSwipe(
        onPrev: () => _goMonth(-1),
        onNext: () => _goMonth(1),
        child: Column(
          children: [
            // Khối đầu trang: tháng + kiểu xem + tổng (ô tổng = bộ lọc nhanh theo loại).
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 4, 16, 0),
              child: AppCard(
                padding: const EdgeInsets.fromLTRB(8, 8, 8, 12),
                child: ValueListenableBuilder<DateTime?>(
                  valueListenable: _headerMonth,
                  builder: (context, preview, _) {
                    // Đang trượt lịch sang tháng khác: phần đầu hiện ngay tháng đó (tính riêng, nhẹ).
                    if (preview == null) return _header(f, from, to, list.length, totals);
                    final (pf, pt) = f.monthRange(preview);
                    final range = f.inRange(pf, pt);
                    final unfilteredP = source == MoneySource.all && accountFilter == null && cats.isEmpty && query.isEmpty;
                    // Như phần chính: tổng tính trước khi lọc theo loại, số giao dịch đếm sau khi lọc.
                    final pTotals = unfilteredP ? f.totalsIn(pf, pt) : f.totals(_filtered(f, range, withType: false));
                    return _header(f, pf, pt, _filtered(f, range).length, pTotals);
                  },
                ),
              ),
            ),
            const TxnConflictBanner(),
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 10, 16, 4),
              child: Row(
                children: [
                  Expanded(
                    child: TextField(
                      controller: search,
                      onChanged: (v) {
                        _searchTimer?.cancel();
                        _searchTimer = Timer(const Duration(milliseconds: 180), () {
                          if (mounted) setState(() => query = v.trim());
                        });
                      },
                      textInputAction: TextInputAction.search,
                      decoration: InputDecoration(
                        hintText: 'Tìm giao dịch',
                        prefixIcon: const Icon(Icons.search_rounded, size: 20),
                        suffixIcon: AnimatedSwitcher(
                          duration: const Duration(milliseconds: 200),
                          transitionBuilder: (c, a) => ScaleTransition(scale: a, child: c),
                          child: query.isEmpty
                              ? const SizedBox.shrink(key: ValueKey('none'))
                              : IconButton(
                                  tooltip: 'Đóng',
                                  key: const ValueKey('clear'),
                                  icon: const Icon(Icons.close_rounded, size: 18),
                                  onPressed: () => setState(() {
                                    _searchTimer?.cancel();
                                    search.clear();
                                    query = '';
                                  }),
                                ),
                        ),
                        isDense: true,
                        filled: true,
                        contentPadding: const EdgeInsets.symmetric(vertical: 10),
                        border: OutlineInputBorder(borderRadius: BorderRadius.circular(24), borderSide: BorderSide.none),
                        enabledBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(24), borderSide: BorderSide.none),
                      ),
                    ),
                  ),
                  const SizedBox(width: 8),
                  Badge(
                    isLabelVisible: _activeFilters > 0,
                    label: Text('$_activeFilters'),
                    child: IconButton.filledTonal(tooltip: 'Bộ lọc', onPressed: _openFilters, icon: const Icon(Icons.tune_rounded)),
                  ),
                ],
              ),
            ),
            // Bộ lọc đang bật, bấm × để bỏ.
            AnimatedSize(
              duration: const Duration(milliseconds: 250),
              curve: Curves.easeOutCubic,
              child: _activeFilters == 0
                  ? const SizedBox(width: double.infinity)
                  : Padding(
                      padding: const EdgeInsets.fromLTRB(16, 4, 16, 0),
                      child: Align(
                        alignment: Alignment.centerLeft,
                        child: Wrap(
                          spacing: 6,
                          runSpacing: 6,
                          children: [
                            if (range != null)
                              InputChip(
                                visualDensity: VisualDensity.compact,
                                avatar: const Icon(Icons.date_range_rounded, size: 16),
                                label: Text('${Fmt.dateShort(range!.start)} – ${Fmt.dateShort(range!.end)}'),
                                onPressed: _pickRange,
                                onDeleted: () => _setRange(null),
                              ),
                            if (type != null)
                              InputChip(visualDensity: VisualDensity.compact, label: Text(_typeLabel(type!)), onDeleted: () => setState(() => type = null)),
                            if (accountFilter != null)
                              InputChip(label: Text(f.account(accountFilter)?.name ?? 'Tài khoản'), onDeleted: () => setState(() => accountFilter = null)),
                            if (source != MoneySource.all)
                              InputChip(
                                visualDensity: VisualDensity.compact,
                                avatar: Icon(source == MoneySource.cash ? Icons.payments_rounded : Icons.account_balance_rounded, size: 16),
                                label: Text(source == MoneySource.cash ? 'Tiền mặt' : 'Tài khoản'),
                                onDeleted: () => setState(() => source = MoneySource.all),
                              ),
                            for (final id in cats)
                              if (ref.read(financeProvider).category(id) case final c?)
                                InputChip(
                                  key: ValueKey('cat-$id'),
                                  visualDensity: VisualDensity.compact,
                                  avatar: Icon(iconOf(c.icon), size: 16, color: hexColor(c.color)),
                                  label: Text(c.name),
                                  onDeleted: () => setState(() => cats.remove(id)),
                                ),
                          ],
                        ),
                      ),
                    ),
            ),
            const SizedBox(height: 6),
            Expanded(
              // Đổi tháng / đổi kiểu xem: chậm vừa phải để mắt kịp theo (vào 480 ms, ra 220 ms).
              child: AnimatedSwitcher(
                duration: const Duration(milliseconds: 480),
                reverseDuration: const Duration(milliseconds: 220),
                switchInCurve: Curves.easeOutCubic,
                switchOutCurve: Curves.easeInCubic,
                transitionBuilder: (c, a) => FadeTransition(
                  opacity: a,
                  child: SlideTransition(
                    position: Tween(begin: const Offset(0, 0.05), end: Offset.zero).animate(a),
                    child: c,
                  ),
                ),
                // Dạng lịch: KHÔNG đổi key theo tháng → giữ một lịch duy nhất, đổi tháng bằng hiệu ứng trượt trang có sẵn của lịch
                // (trước đây vừa trượt trang vừa mờ chéo cả khối lịch → hai hiệu ứng chồng nhau, giật).
                child: KeyedSubtree(
                  key: ValueKey(showCal ? 'view-cal' : 'view-list-$from-$to'),
                  child: showCal ? _calendarView(list, from, _wideList(f, from, to)) : _listView(list),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  /// Phần đầu trang: tháng (‹ ›) + tổng Thu / Chi / Còn lại của khoảng [from, to).
  Widget _header(Finance f, DateTime from, DateTime to, int count, ({double income, double expense}) totals) {
    return Column(
      children: [
        Row(
          children: [
            IconButton.filledTonal(visualDensity: VisualDensity.compact, onPressed: () => _goMonth(-1), icon: const Icon(Icons.chevron_left_rounded)),
            Expanded(
              // Tiêu đề trượt NGANG theo hướng đổi tháng: tháng cũ ra nhanh, tháng mới vào sau → không đè chữ lên nhau.
              child: ClipRect(
                child: AnimatedSwitcher(
                  duration: const Duration(milliseconds: 420),
                  reverseDuration: const Duration(milliseconds: 200),
                  switchInCurve: Curves.easeOutCubic,
                  switchOutCurve: Curves.easeInCubic,
                  transitionBuilder: (c, a) {
                    final incoming = c.key == ValueKey((from, to));
                    final dx = 0.35 * _dir;
                    return FadeTransition(
                      // Vào: chờ tháng cũ ra gần hết mới hiện (không chồng chữ).
                      opacity: incoming ? CurvedAnimation(parent: a, curve: const Interval(0.35, 1)) : a,
                      child: SlideTransition(
                        position: Tween(begin: Offset(incoming ? dx : -dx, 0), end: Offset.zero).animate(a),
                        child: c,
                      ),
                    );
                  },
                  layoutBuilder: (cur, prev) => Stack(alignment: Alignment.center, children: [...prev, ?cur]),
                  // Bấm tiêu đề → chọn khoảng ngày (từ ngày → đến ngày).
                  child: InkWell(
                    key: ValueKey((from, to)),
                    borderRadius: BorderRadius.circular(12),
                    onTap: _pickRange,
                    child: Column(
                      children: [
                        Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Icon(range == null ? Icons.event_note_rounded : Icons.date_range_rounded, size: 18, color: Theme.of(context).colorScheme.primary),
                            const SizedBox(width: 6),
                            Flexible(
                              child: Text(
                                range == null ? 'Tháng ${Fmt.month(from)}' : '${Fmt.dateShort(from)} – ${Fmt.dateShort(to.subtract(const Duration(days: 1)))}',
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 16),
                              ),
                            ),
                            const SizedBox(width: 2),
                            Icon(Icons.arrow_drop_down_rounded, size: 20, color: Theme.of(context).colorScheme.onSurfaceVariant),
                          ],
                        ),
                        Text(
                          range == null
                              ? '${Fmt.dateShort(from)} – ${Fmt.dateShort(to.subtract(const Duration(days: 1)))} · $count giao dịch'
                              : '${to.difference(from).inDays} ngày · $count giao dịch',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(fontSize: 11, color: Theme.of(context).colorScheme.onSurfaceVariant),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
            IconButton.filledTonal(visualDensity: VisualDensity.compact, onPressed: () => _goMonth(1), icon: const Icon(Icons.chevron_right_rounded)),
          ],
        ),
        const SizedBox(height: 10),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 4),
          child: Row(
            children: [
              _Total(
                'Thu',
                Icons.south_west_rounded,
                totals.income,
                AppColors.income,
                f.money,
                selected: type == TxType.income,
                onTap: () => _toggleType(TxType.income),
              ),
              const SizedBox(width: 8),
              _Total(
                'Chi',
                Icons.north_east_rounded,
                totals.expense,
                AppColors.expense,
                f.money,
                selected: type == TxType.expense,
                onTap: () => _toggleType(TxType.expense),
              ),
              const SizedBox(width: 8),
              _Total(
                'Còn lại',
                Icons.account_balance_wallet_rounded,
                totals.income - totals.expense,
                Theme.of(context).colorScheme.primary,
                f.money,
                selected: type == null,
                onTap: () => setState(() => type = null),
              ),
            ],
          ),
        ),
      ],
    );
  }

  int get _activeFilters =>
      (type != null ? 1 : 0) + (source != MoneySource.all ? 1 : 0) + cats.length + (range != null ? 1 : 0) + (accountFilter != null ? 1 : 0);

  /// Khoảng đang xem [from, to): khoảng ngày tự chọn hoặc tháng tài chính.
  (DateTime, DateTime) _period(Finance f) {
    final r = range;
    if (r == null) return f.monthRange(month);
    return (dateOnly(r.start), dateOnly(r.end).add(const Duration(days: 1)));
  }

  /// Chọn tháng hoặc khoảng ngày (từ ngày → đến ngày).
  Future<void> _pickRange() async {
    final f = ref.read(financeProvider);
    final (from, to) = _period(f);
    final res = await showPeriodSheet(
      context,
      ref,
      initialMonth: month,
      initialRange: range == null ? null : DateTimeRange(start: from, end: to.subtract(const Duration(days: 1))),
    );
    if (res == null || !mounted) return;
    if (res.month != null) {
      final m = res.month!;
      _pageTimer?.cancel();
      _dir = m.isBefore(DateTime(month.year, month.month, 1)) ? -1 : 1;
      setState(() {
        _calFocus = null;
        _headerMonth.value = null;
        range = null;
        month = m;
        final (mFrom, mTo) = f.monthRange(m);
        final today = dateOnly(DateTime.now());
        selectedDay = !today.isBefore(mFrom) && today.isBefore(mTo) ? today : mFrom;
      });
    } else if (res.range != null) {
      _setRange(res.range);
    }
  }

  void _setRange(DateTimeRange? r) {
    _pageTimer?.cancel();
    _headerMonth.value = null;
    _calFocus = null;
    setState(() {
      range = r;
      if (r != null) month = DateTime(r.end.year, r.end.month, 15);
    });
  }

  /// Giao dịch thuộc một trong [ids]: chính danh mục đó hoặc một danh mục cha của nó.
  static bool _inCats(Finance f, Set<String> ids, Txn t) {
    var c = f.category(t.categoryId);
    for (var guard = 0; c != null && guard < 10; guard++) {
      if (ids.contains(c.id)) return true;
      c = f.category(c.parentId);
    }
    return false;
  }

  String _typeLabel(int t) => switch (t) {
    TxType.expense => 'Khoản chi',
    TxType.income => 'Khoản thu',
    _ => 'Chuyển khoản',
  };

  void _toggleType(int t) => setState(() => type = type == t ? null : t);

  /// Bảng lọc: loại giao dịch + nguồn tiền + danh mục.
  void _openFilters() {
    final f = ref.read(financeProvider);
    final children = <String, List<Category>>{};
    for (final c in f.categories) {
      if (c.parentId != null) children.putIfAbsent(c.parentId!, () => []).add(c);
    }
    final roots = [
      for (final c in f.categories)
        if (c.parentId == null || f.category(c.parentId) == null) c,
    ];

    showModalBottomSheet(
      context: context,
      showDragHandle: true,
      isScrollControlled: true,
      sheetAnimationStyle: kSheetAnim,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setSheet) {
          void apply(VoidCallback fn) {
            setState(fn);
            setSheet(() {});
          }

          Widget group(String title, List<Widget> chips) => Padding(
            padding: const EdgeInsets.only(bottom: 16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(title, style: const TextStyle(fontWeight: FontWeight.w700)),
                const SizedBox(height: 8),
                Wrap(spacing: 8, runSpacing: 8, children: chips),
              ],
            ),
          );

          // Chip danh mục: chọn cha = cả nhánh; khi cha đang chọn thì hiện các con để thu hẹp.
          final scheme = Theme.of(ctx).colorScheme;
          Widget catChip(Category c, {bool partial = false, required VoidCallback onTap}) {
            final color = hexColor(c.color);
            final on = cats.contains(c.id) || partial;
            return FilterChip(
              showCheckmark: false,
              avatar: Icon(iconOf(c.icon), size: 16, color: on ? color : scheme.onSurfaceVariant),
              label: Text(c.name),
              selected: on,
              selectedColor: color.withValues(alpha: partial ? 0.10 : 0.20),
              side: BorderSide(color: on ? color.withValues(alpha: 0.6) : scheme.outlineVariant),
              onSelected: (_) => apply(onTap),
            );
          }

          List<Widget> catSection(int t) {
            final list = roots.where((c) => c.type == t).toList();
            if (list.isEmpty) return const [];
            final out = <Widget>[];
            if (type == null) {
              out.add(
                Padding(
                  padding: const EdgeInsets.only(bottom: 6),
                  child: Text(
                    t == TxType.expense ? 'Chi' : 'Thu',
                    style: TextStyle(fontSize: 12, fontWeight: FontWeight.w600, color: scheme.onSurfaceVariant),
                  ),
                ),
              );
            }
            out.add(
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  for (final r in list)
                    catChip(
                      r,
                      partial: !cats.contains(r.id) && (children[r.id] ?? const []).any((k) => cats.contains(k.id)),
                      onTap: () {
                        final kids = children[r.id] ?? const <Category>[];
                        if (cats.contains(r.id) || kids.any((k) => cats.contains(k.id))) {
                          cats.remove(r.id);
                          cats.removeAll(kids.map((k) => k.id));
                        } else {
                          cats.add(r.id);
                        }
                      },
                    ),
                ],
              ),
            );
            // Danh mục con của các mục cha đang chọn.
            for (final r in list) {
              final kids = children[r.id] ?? const <Category>[];
              final open = kids.isNotEmpty && (cats.contains(r.id) || kids.any((k) => cats.contains(k.id)));
              out.add(
                AnimatedSize(
                  duration: const Duration(milliseconds: 220),
                  curve: Curves.easeOutCubic,
                  alignment: Alignment.topLeft,
                  child: !open
                      ? const SizedBox(width: double.infinity)
                      : Container(
                          width: double.infinity,
                          margin: const EdgeInsets.only(top: 10),
                          padding: const EdgeInsets.fromLTRB(10, 8, 10, 10),
                          decoration: BoxDecoration(color: hexColor(r.color).withValues(alpha: 0.06), borderRadius: BorderRadius.circular(14)),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                cats.contains(r.id) ? '${r.name}: tất cả — chọn mục con để thu hẹp' : r.name,
                                style: TextStyle(fontSize: 12, color: scheme.onSurfaceVariant),
                              ),
                              const SizedBox(height: 6),
                              Wrap(
                                spacing: 6,
                                runSpacing: 6,
                                children: [
                                  for (final k in kids)
                                    catChip(
                                      k,
                                      onTap: () {
                                        // Chọn con đầu tiên: bỏ "cả nhánh", chỉ giữ các con được chọn.
                                        cats.remove(r.id);
                                        if (!cats.remove(k.id)) cats.add(k.id);
                                      },
                                    ),
                                ],
                              ),
                            ],
                          ),
                        ),
                ),
              );
            }
            return out;
          }

          final showCats = type != TxType.transfer;
          final catTypes = type == null ? [TxType.expense, TxType.income] : [type!];

          return SafeArea(
            child: ConstrainedBox(
              constraints: BoxConstraints(maxHeight: MediaQuery.sizeOf(ctx).height * 0.85),
              child: Padding(
                padding: const EdgeInsets.fromLTRB(20, 0, 20, 12),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        const Expanded(
                          child: Text('Bộ lọc', style: TextStyle(fontSize: 18, fontWeight: FontWeight.w800)),
                        ),
                        TextButton(
                          onPressed: _activeFilters == 0
                              ? null
                              : () => apply(() {
                                  type = null;
                                  source = MoneySource.all;
                                  accountFilter = null;
                                  cats.clear();
                                  range = null;
                                }),
                          child: const Text('Đặt lại'),
                        ),
                      ],
                    ),
                    const SizedBox(height: 8),
                    Flexible(
                      child: SingleChildScrollView(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            group('Thời gian', [
                              ChoiceChip(
                                avatar: const Icon(Icons.event_note_rounded, size: 16),
                                label: const Text('Theo tháng'),
                                selected: range == null,
                                onSelected: (_) => apply(() => range = null),
                              ),
                              ChoiceChip(
                                avatar: const Icon(Icons.date_range_rounded, size: 16),
                                label: Text(range == null ? 'Từ ngày – đến ngày' : '${Fmt.dateShort(range!.start)} – ${Fmt.dateShort(range!.end)}'),
                                selected: range != null,
                                onSelected: (_) async {
                                  await _pickRange();
                                  setSheet(() {});
                                },
                              ),
                            ]),
                            group('Loại giao dịch', [
                              for (final (label, icon, v) in [
                                ('Tất cả', Icons.all_inclusive_rounded, null),
                                ('Khoản chi', Icons.arrow_upward_rounded, TxType.expense),
                                ('Khoản thu', Icons.arrow_downward_rounded, TxType.income),
                                ('Chuyển khoản', Icons.swap_horiz_rounded, TxType.transfer),
                              ])
                                ChoiceChip(
                                  avatar: Icon(icon, size: 16),
                                  label: Text(label),
                                  selected: type == v,
                                  onSelected: (_) => apply(() {
                                    type = v;
                                    // Bỏ các danh mục không thuộc loại vừa chọn.
                                    if (v != null) cats.removeWhere((id) => f.category(id)?.type != v);
                                  }),
                                ),
                            ]),
                            group('Nguồn tiền', [
                              for (final (label, icon, v) in [
                                ('Tất cả', Icons.all_inclusive_rounded, MoneySource.all),
                                ('Tiền mặt', Icons.payments_rounded, MoneySource.cash),
                                ('Tài khoản (NH, ví, thẻ)', Icons.account_balance_rounded, MoneySource.account),
                              ])
                                ChoiceChip(
                                  avatar: Icon(icon, size: 16),
                                  label: Text(label),
                                  selected: source == v,
                                  onSelected: (_) => apply(() {
                                    source = v;
                                    accountFilter = null;
                                  }),
                                ),
                            ]),
                            group('Tài khoản cụ thể', [
                              ChoiceChip(label: const Text('Tất cả'), selected: accountFilter == null, onSelected: (_) => apply(() => accountFilter = null)),
                              for (final a in f.accounts)
                                ChoiceChip(
                                  label: Text(a.name),
                                  selected: accountFilter == a.id,
                                  onSelected: (_) => apply(() {
                                    accountFilter = a.id;
                                    source = MoneySource.all;
                                  }),
                                ),
                            ]),
                            if (showCats && roots.isNotEmpty)
                              Padding(
                                padding: const EdgeInsets.only(bottom: 16),
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Row(
                                      children: [
                                        const Expanded(
                                          child: Text('Danh mục', style: TextStyle(fontWeight: FontWeight.w700)),
                                        ),
                                        if (cats.isNotEmpty)
                                          TextButton(
                                            style: TextButton.styleFrom(visualDensity: VisualDensity.compact),
                                            onPressed: () => apply(cats.clear),
                                            child: Text('Bỏ chọn (${cats.length})'),
                                          ),
                                      ],
                                    ),
                                    const SizedBox(height: 4),
                                    for (final t in catTypes) ...[...catSection(t), if (t != catTypes.last) const SizedBox(height: 12)],
                                  ],
                                ),
                              ),
                          ],
                        ),
                      ),
                    ),
                    const SizedBox(height: 4),
                    SizedBox(
                      width: double.infinity,
                      child: FilledButton(onPressed: () => Navigator.pop(ctx), child: const Text('Xong')),
                    ),
                  ],
                ),
              ),
            ),
          );
        },
      ),
    );
  }

  /// Đổi tháng; ngày đang chọn ở dạng lịch nhảy về hôm nay (nếu thuộc tháng) hoặc ngày đầu kỳ.
  /// Giao dịch cho các ô lịch: tháng đang xem ± 1 tháng (cùng bộ lọc) → vuốt sang tháng bên cạnh, trang mới đã có sẵn số liệu.
  List<Txn> _wideList(Finance f, DateTime from, DateTime to) {
    final wf = DateTime(from.year, from.month - 1, 1).subtract(const Duration(days: 7));
    final wt = DateTime(to.year, to.month + 1, 1).add(const Duration(days: 7));
    return _filtered(f, f.inRange(wf, wt));
  }

  /// Áp các bộ lọc đang bật (nguồn tiền, danh mục, loại, tìm kiếm); không lọc gì thì trả nguyên danh sách.
  bool _matchesQuery(Finance f, Txn t, String q) {
    if (q.isEmpty) return true;
    final values = [
      t.note ?? '',
      t.location ?? '',
      f.category(t.categoryId)?.name ?? t.categoryName ?? '',
      f.account(t.accountId)?.name ?? '',
      f.account(t.toAccountId)?.name ?? '',
      t.amount.toString(),
      f.money(t.amount, t.currencyCode),
    ];
    if (values.any((v) => Fmt.fold(v).contains(q))) return true;
    final digits = q.replaceAll(RegExp(r'[.,\s]'), '');
    return RegExp(r'^\d+$').hasMatch(digits) && t.amount == double.tryParse(digits);
  }

  List<Txn> _filtered(Finance f, List<Txn> all, {bool withType = true}) {
    final q = Fmt.fold(query);
    final ty = withType ? type : null;
    if (source == MoneySource.all && accountFilter == null && cats.isEmpty && ty == null && q.isEmpty) return all;
    return all
        .where(
          (t) =>
              (source == MoneySource.all || (f.account(t.accountId)?.matches(source) ?? false)) &&
              (accountFilter == null || t.accountId == accountFilter || t.toAccountId == accountFilter) &&
              (cats.isEmpty || _inCats(f, cats, t)) &&
              (ty == null || t.type == ty) &&
              _matchesQuery(f, t, q),
        )
        .toList();
  }

  void _goMonth(int delta) {
    final f = ref.read(financeProvider);
    // Đang xem khoảng ngày: ‹ › (và vuốt mép) dời cả khoảng sang kỳ liền trước / liền sau cùng độ dài.
    if (range != null) {
      final len = range!.end.difference(range!.start).inDays + 1;
      _dir = delta.sign;
      final shift = Duration(days: len * delta);
      _setRange(DateTimeRange(start: range!.start.add(shift), end: range!.end.add(shift)));
      return;
    }
    _pageTimer?.cancel();
    if (_headerMonth.value == null) _dir = delta.sign == 0 ? _dir : delta.sign;
    setState(() {
      _calFocus = null;
      _headerMonth.value = null;
      month = DateTime(month.year, month.month + delta, 15);
      final (from, to) = f.monthRange(month);
      final today = dateOnly(DateTime.now());
      selectedDay = !today.isBefore(from) && today.isBefore(to) ? today : from;
    });
  }

  Widget _listView(List<Txn> list) {
    if (list.isEmpty) return const EmptyState(key: ValueKey('empty'), icon: Icons.receipt_long_rounded, title: 'Không có giao dịch nào');
    final f = ref.read(financeProvider);
    final byDay = <DateTime, List<Txn>>{};
    for (final t in list) {
      byDay.putIfAbsent(dateOnly(t.occurredAt), () => []).add(t);
    }
    final days = byDay.keys.toList()..sort((a, b) => b.compareTo(a));
    return ListView.builder(
      key: const ValueKey('list'),
      cacheExtent: 600,
      padding: const EdgeInsets.fromLTRB(16, 4, 16, 100),
      itemCount: days.length,
      itemBuilder: (c, i) {
        final day = days[i];
        final items = byDay[day]!;
        final t = f.totals(items);
        final card = Padding(
          padding: const EdgeInsets.only(bottom: 12),
          child: RepaintBoundary(
            child: AppCard(
              padding: const EdgeInsets.symmetric(vertical: 6),
              child: Column(
                children: [
                  Padding(
                    padding: const EdgeInsets.fromLTRB(14, 6, 14, 4),
                    child: Row(
                      children: [
                        Expanded(
                          child: Text(
                            ref.watch(lunarPrefsProvider.select((p) => p.showTx))
                                ? '${Fmt.dayHeader(day)} · ${LunarCalendar.fullLabel(day)}'
                                : Fmt.dayHeader(day),
                            style: const TextStyle(fontWeight: FontWeight.w700),
                          ),
                        ),
                        if (t.income > 0)
                          Text(
                            '+${Fmt.compact(t.income)}  ',
                            style: const TextStyle(color: AppColors.income, fontWeight: FontWeight.w600),
                          ),
                        if (t.expense > 0)
                          Text(
                            '-${Fmt.compact(t.expense)}',
                            style: const TextStyle(color: AppColors.expense, fontWeight: FontWeight.w600),
                          ),
                      ],
                    ),
                  ),
                  for (final tx in items) _dismissible(tx),
                ],
              ),
            ),
          ),
        );
        return i < 5 ? card.stagger(i, slow: true) : card;
      },
    );
  }

  Widget _dismissible(Txn t) {
    final hit = _rowCache[t.id];
    if (hit != null && identical(hit.$1, t.m)) return hit.$2;
    if (_rowCache.length > 3000) _rowCache.clear();
    final w = _buildRow(t);
    _rowCache[t.id] = (t.m, w);
    return w;
  }

  Widget _buildRow(Txn t) => Dismissible(
    key: ValueKey(t.id),
    // Chi từ hũ: không vuốt xoá một nửa nghiệp vụ — hoàn tác tại màn hũ
    direction: isJarLinked(ref.read(storeProvider), t) ? DismissDirection.none : DismissDirection.endToStart,
    background: Container(
      alignment: Alignment.centerRight,
      padding: const EdgeInsets.only(right: 20),
      color: AppColors.expense.withValues(alpha: 0.15),
      child: const Icon(Icons.delete_rounded, color: AppColors.expense),
    ),
    onDismissed: (_) {
      Haptic.mediumImpact();
      final store = ref.read(storeProvider);
      final backup = Map<String, dynamic>.from(t.m);
      store.remove(E.transactions, t.id);
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          behavior: SnackBarBehavior.floating,
          content: const Text('Đã xoá giao dịch'),
          action: SnackBarAction(label: 'Hoàn tác', onPressed: () => store.put(E.transactions, {...backup, 'deletedAt': null})),
        ),
      );
    },
    child: TxTile(txn: t),
  );

  /// Mở bảng giao dịch của [day] (giữ bộ lọc loại / nguồn tiền / tìm kiếm đang áp dụng).
  void _openDay(DateTime day) {
    final f = ref.read(financeProvider);
    final src = source, ty = type, q = Fmt.fold(query), cs = {...cats}, acc = accountFilter;
    bool keep(Txn t) =>
        (src == MoneySource.all || (f.account(t.accountId)?.matches(src) ?? false)) &&
        (acc == null || t.accountId == acc || t.toAccountId == acc) &&
        (cs.isEmpty || _inCats(f, cs, t)) &&
        (ty == null || t.type == ty) &&
        _matchesQuery(f, t, q);
    Haptic.selectionClick();
    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      showDragHandle: true,
      sheetAnimationStyle: kSheetAnim,
      builder: (c) => DraggableScrollableSheet(
        expand: false,
        initialChildSize: 0.75,
        minChildSize: 0.4,
        maxChildSize: 1,
        snap: true,
        snapSizes: const [0.75],
        builder: (c, scroll) => _DaySheet(day: day, filter: keep, scroll: scroll),
      ),
    );
  }

  Widget _calendarView(List<Txn> list, DateTime from, List<Txn> cellTxs) {
    final f = ref.read(financeProvider);
    final byDay = <DateTime, List<Txn>>{};
    for (final t in cellTxs) {
      byDay.putIfAbsent(dateOnly(f.at(t)), () => []).add(t); // f.at: thời điểm đã parse sẵn
    }
    // Ảnh đầu tiên (theo thứ tự) của mỗi giao dịch, nếu có — tra bảng ảnh đã nhớ sẵn theo giao dịch,
    // không quét lại toàn bộ ảnh đính kèm mỗi lần dựng.
    final photoOf = <String, ({String file, int order})>{};
    for (final t in cellTxs) {
      final p = f.photosOf(t.id);
      if (p.isNotEmpty) photoOf[t.id] = (file: p.first, order: 0);
    }
    final today = dateOnly(DateTime.now());

    final store = ref.read(storeProvider);
    final showLunar = ref.watch(lunarPrefsProvider.select((p) => p.showTx));
    final look = CalendarLook.of(store);
    // Lớp ngày lễ: chỉ hiển thị, tra theo cả lưới lịch (gồm ngày đệm của tháng trước / sau)
    final hp = watchHolidayPrefs(ref);
    final holidays = hp.showTx
        ? HolidayResolver.range(hp.activeRules, DateTime(month.year, month.month, -7), DateTime(month.year, month.month + 1, 15))
        : HolidayRange.empty;
    final holidayMark = holidayColor(hp, Theme.of(context).colorScheme);
    final env = '${store.versionKey(const [E.appSettings, E.categories, E.currencies])}|${Theme.of(context).brightness.name}|$showLunar';
    if (env != _cellEnv) {
      _cellCache.clear();
      _cellEnv = env;
    }
    Widget cell(DateTime d, {bool outside = false}) {
      final day = dateOnly(d);
      final items = outside ? const <Txn>[] : (byDay[day] ?? const <Txn>[]);
      final hol = outside ? const <HolidayOccurrence>[] : holidays.on(day);
      final sig = StringBuffer('${day == selectedDay}|${day == today}|$outside|${hol.map((o) => o.id).join(',')}');
      for (final t in items) {
        sig.write('|${t.id}:${t.amount}:${t.type}:${t.categoryId}:${t.currencyCode}:${photoOf[t.id]?.file}');
      }
      final key = sig.toString();
      final hit = _cellCache[day];
      if (hit != null && hit.$1 == key) return hit.$2;
      final w = _buildCell(day, items, outside, today, look, f, photoOf, hol, holidayMark, showLunar);
      _cellCache[day] = (key, w);
      return w;
    }

    return _calendarBody(cell, from, list, showLunar);
  }

  Widget _buildCell(
    DateTime day,
    List<Txn> items,
    bool outside,
    DateTime today,
    CalendarLook look,
    Finance f,
    Map<String, ({String file, int order})> photoOf,
    List<HolidayOccurrence> holidays,
    Color holidayMark,
    bool showLunar,
  ) {
    {
      return _DayCell(
        holidays: holidays,
        holidayColor: holidayMark,
        day: day,
        items: items,
        selected: day == selectedDay,
        isToday: day == today,
        outside: outside,
        look: look,
        showLunar: !outside && showLunar,
        totals: items.isEmpty ? null : f.totals(items),
        avatar: (t) {
          final photo = photoOf[t.id];
          if (photo != null) return FileImage2(photo.file, radius: 0);
          if (t.type == TxType.transfer) return const _IconDot(icon: null, color: AppColors.transfer, fallback: Icons.swap_horiz_rounded);
          final c = f.category(t.categoryId);
          return _IconDot(icon: c?.icon, color: hexColor(c?.color, t.type == TxType.income ? AppColors.income : AppColors.expense));
        },
      );
    }
  }

  Widget _calendarBody(Widget Function(DateTime, {bool outside}) cell, DateTime from, List<Txn> list, bool showLunar) {
    final look = CalendarLook.of(ref.read(storeProvider));
    final scheme = Theme.of(context).colorScheme;
    final canAdd = ref.watch(sessionProvider).can(Perm.giaoDich);
    final recent = list; // đã theo thứ tự mới → cũ (inRange giữ thứ tự, các bộ lọc không đổi thứ tự)

    void openNew(int txType) {
      Haptic.selectionClick();
      Navigator.push(
        context,
        MaterialPageRoute(
          builder: (_) => TransactionEditPage(type: txType, preset: {'date': atDay(selectedDay), 'typeChosen': true}),
        ),
      );
    }

    return ListView(
      key: const ValueKey('cal'),
      padding: const EdgeInsets.fromLTRB(12, 0, 12, 100),
      children: [
        AppCard(
          padding: const EdgeInsets.all(6),
          // Tháng 5 ↔ 6 tuần: co giãn chiều cao mượt thay vì nhảy.
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              AnimatedSize(
                duration: const Duration(milliseconds: 300),
                curve: Curves.easeOutCubic,
                alignment: Alignment.topCenter,
                child: LayoutBuilder(
                  builder: (context, box) => TableCalendar<Txn>(
                    locale: 'vi',
                    // Chỉ nhận vuốt ngang (đổi tháng); vuốt dọc nhường cho cuộn màn hình — bắt đầu vuốt trên lịch vẫn cuộn được.
                    availableGestures: AvailableGestures.horizontalSwipe,
                    firstDay: DateTime(2000),
                    lastDay: DateTime(2100),
                    // Trang lịch = tháng dương lịch của [month] (không nhảy về tháng trước khi kỳ tài chính bắt đầu sau ngày 1).
                    focusedDay:
                        _calFocus ?? (selectedDay.year == month.year && selectedDay.month == month.month ? selectedDay : DateTime(month.year, month.month, 15)),
                    startingDayOfWeek: StartingDayOfWeek.values[TimeConfig.of(ref.read(storeProvider)).firstDayOfWeek - 1],
                    headerVisible: false,
                    rowHeight: box.maxWidth / 7 > 84 ? 84 : box.maxWidth / 7, // ô vuông; màn rộng không cho ô cao quá (tối đa 6 tuần)
                    daysOfWeekHeight: 30,
                    selectedDayPredicate: (d) => isSameDay(d, selectedDay),
                    onDaySelected: (d, _) {
                      setState(() => selectedDay = dateOnly(d));
                      _openDay(dateOnly(d));
                    },
                    onPageChanged: (d) {
                      final delta = (d.year - month.year) * 12 + d.month - month.month;
                      _pageTimer?.cancel();
                      if (delta == 0) {
                        _calFocus = null; // bấm ‹ › đã đổi tháng rồi, hoặc vuốt quay lại → không làm gì thêm
                        return;
                      }
                      // Lịch đang tự trượt trang: phần đầu trang đổi NGAY cùng lịch (chỉ phần đầu dựng lại);
                      // phần còn lại đợi trượt xong mới đổi (vuốt liên tiếp thì gộp lại một lần).
                      _calFocus = d;
                      _dir = delta.sign;
                      _headerMonth.value = DateTime(month.year, month.month + delta, 15);
                      _pageTimer = Timer(const Duration(milliseconds: 340), () {
                        if (mounted) _goMonth(delta);
                      });
                    },
                    calendarBuilders: CalendarBuilders(
                      defaultBuilder: (c, d, _) => cell(d),
                      todayBuilder: (c, d, _) => cell(d),
                      selectedBuilder: (c, d, _) => cell(d),
                      outsideBuilder: (c, d, _) => cell(d, outside: true),
                      dowBuilder: (c, d) => calendarDow(c, d, look),
                    ),
                  ),
                ),
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(6, 2, 6, 2),
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.end,
                  children: [
                    FilterChip(
                      visualDensity: VisualDensity.compact,
                      avatar: Icon(showLunar ? Icons.nightlight_round : Icons.nightlight_outlined, size: 15),
                      label: const Text('Âm lịch', style: TextStyle(fontSize: 12)),
                      selected: showLunar,
                      onSelected: (v) => ref.read(lunarPrefsProvider.notifier).setShowTx(v),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
        if (canAdd) ...[
          const SizedBox(height: 12),
          Row(
            children: [
              if (txMicShown(ref)) ...[
                QuickMicButton(key: const ValueKey('cal-mic'), from: QuickFrom.transactions, day: () => selectedDay),
                const SizedBox(width: 8),
              ],
              Expanded(
                child: _QuickTxBtn(label: 'Khoản chi', icon: Icons.north_east_rounded, color: AppColors.expense, onTap: () => openNew(TxType.expense)),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: _QuickTxBtn(label: 'Khoản thu', icon: Icons.south_west_rounded, color: AppColors.income, onTap: () => openNew(TxType.income)),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: _QuickTxBtn(label: 'Chuyển tiền', icon: Icons.swap_horiz_rounded, color: AppColors.transfer, onTap: () => openNew(TxType.transfer)),
              ),
            ],
          ),
        ],
        // Giao dịch gần đây luôn hiển thị bên dưới lịch.
        const SizedBox(height: 12),
        // Phần dưới lịch đổi theo tháng: mờ chéo nhẹ riêng phần này (lịch phía trên tự trượt trang).
        AnimatedSwitcher(
          duration: const Duration(milliseconds: 360),
          reverseDuration: const Duration(milliseconds: 180),
          switchInCurve: Curves.easeOutCubic,
          switchOutCurve: Curves.easeInCubic,
          layoutBuilder: (cur, prev) => Stack(alignment: Alignment.topCenter, children: [...prev, ?cur]),
          child: KeyedSubtree(
            key: ValueKey('recent-$from'),
            child: recent.isNotEmpty
                ? Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Padding(
                        padding: const EdgeInsets.symmetric(horizontal: 4),
                        child: Row(
                          children: [
                            // Màn hẹp / chữ to: tiêu đề tự rút gọn, nút "Xem tất cả" luôn hiện đủ.
                            Expanded(
                              child: Text(
                                'Giao dịch gần đây',
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(fontSize: 13, fontWeight: FontWeight.w700, color: scheme.onSurfaceVariant),
                              ),
                            ),
                            TextButton(
                              style: TextButton.styleFrom(visualDensity: VisualDensity.compact),
                              onPressed: () => setState(() {
                                calendar = false;
                                ref.read(storeProvider).setMeta('transactionsView', 'list');
                              }),
                              child: Text('Xem tất cả (${recent.length})', maxLines: 1, style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w700)),
                            ),
                          ],
                        ),
                      ),
                      const SizedBox(height: 6),
                      GroupedTxDays(items: recent.take(8).toList()),
                    ],
                  )
                : AppCard(
                    padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 18),
                    child: Row(
                      children: [
                        Container(
                          padding: const EdgeInsets.all(10),
                          decoration: BoxDecoration(color: scheme.primary.withValues(alpha: 0.1), borderRadius: BorderRadius.circular(12)),
                          child: Icon(Icons.touch_app_rounded, color: scheme.primary, size: 22),
                        ),
                        const SizedBox(width: 12),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text('Tháng ${Fmt.month(from)} chưa có giao dịch', style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 14)),
                              const SizedBox(height: 2),
                              Text(
                                'Chạm vào một ngày trên lịch hoặc dùng nút ghi nhanh ở trên để thêm.',
                                style: TextStyle(fontSize: 12, color: scheme.onSurfaceVariant),
                              ),
                            ],
                          ),
                        ),
                      ],
                    ),
                  ),
          ),
        ),
      ],
    );
  }
}

class _QuickTxBtn extends StatelessWidget {
  const _QuickTxBtn({required this.label, required this.icon, required this.color, required this.onTap});
  final String label;
  final IconData icon;
  final Color color;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Pressable(
      scale: 0.96,
      onTap: onTap,
      child: Container(
        padding: const EdgeInsets.symmetric(vertical: 10, horizontal: 8),
        decoration: BoxDecoration(
          color: color.withValues(alpha: 0.1),
          borderRadius: BorderRadius.circular(14),
          border: Border.all(color: color.withValues(alpha: 0.25)),
        ),
        child: Row(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Icon(icon, size: 16, color: color),
            const SizedBox(width: 5),
            Flexible(
              child: Text(
                label,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700, color: color),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// Một ô ngày trong lịch giao dịch: số ngày, chồng ảnh (tối đa 3 + "+N"), tổng tiền.
class _DayCell extends StatelessWidget {
  const _DayCell({
    required this.day,
    required this.items,
    required this.selected,
    required this.isToday,
    required this.outside,
    required this.look,
    required this.totals,
    required this.avatar,
    this.holidays = const [],
    this.holidayColor = Colors.transparent,
    this.showLunar = false,
  });
  final DateTime day;
  final List<Txn> items;

  /// Ngày lễ của ô (chỉ đánh dấu, không ảnh hưởng tổng tiền).
  final List<HolidayOccurrence> holidays;
  final Color holidayColor;
  final bool selected, isToday, outside, showLunar;
  final CalendarLook look;
  final ({double income, double expense})? totals;
  final Widget Function(Txn) avatar;

  static const _size = 18.0, _step = 10.0, _max = 3;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final shown = items.take(_max).toList();
    final more = items.length - shown.length;
    final slots = shown.length + (more > 0 ? 1 : 0);
    final t = totals;
    final numColor = outside
        ? scheme.onSurfaceVariant.withValues(alpha: 0.4)
        : selected || isToday
        ? scheme.primary
        : look.weekdayColor(day.weekday, scheme) ?? scheme.onSurface;

    final stack = slots == 0
        ? const SizedBox(height: _size)
        : SizedBox(
            width: _size + _step * (slots - 1),
            height: _size,
            child: Stack(
              children: [
                for (final (i, tx) in shown.indexed)
                  Positioned(
                    left: i * _step,
                    child: _ring(
                      context,
                      ClipOval(
                        child: SizedBox.square(dimension: _size, child: avatar(tx)),
                      ),
                    ),
                  ),
                if (more > 0)
                  Positioned(
                    left: shown.length * _step,
                    child: _ring(
                      context,
                      Container(
                        width: _size,
                        height: _size,
                        alignment: Alignment.center,
                        decoration: BoxDecoration(color: scheme.secondaryContainer, shape: BoxShape.circle),
                        child: FittedBox(
                          child: Padding(
                            padding: const EdgeInsets.all(2),
                            child: Text(
                              '+$more',
                              style: TextStyle(fontSize: 9, fontWeight: FontWeight.w800, color: scheme.onSecondaryContainer),
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
              ],
            ),
          );

    // Ô vuông lấp đầy cả cột của lịch.
    return Semantics(
      container: holidays.isNotEmpty,
      label: holidays.isEmpty ? null : holidaySemantics(holidays),
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 220),
        curve: Curves.easeOutCubic,
        margin: const EdgeInsets.all(1.5),
        decoration: BoxDecoration(
          color: outside
              ? Colors.transparent
              : selected
              ? scheme.primary.withValues(alpha: 0.18)
              : scheme.surfaceContainerHighest.withValues(alpha: items.isNotEmpty ? 0.55 : 0.22),
          borderRadius: BorderRadius.circular(6),
          // Màu & độ dày viền do người dùng cấu hình (Cài đặt → Thời gian & nhắc nhở → Giao diện lịch)
          border: Border.all(
            color: selected
                ? look.selectedBorderColor(scheme)
                : isToday
                ? look.todayBorderColor(scheme)
                : outside
                ? Colors.transparent
                : (look.cellBorderColor(scheme) ?? Colors.transparent),
            width: selected || isToday ? look.borderWidth + 0.6 : look.borderWidth,
          ),
        ),
        child: SizedBox.expand(
          child: Padding(
            padding: const EdgeInsets.all(2),
            child: FittedBox(
              fit: BoxFit.scaleDown,
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(
                        '${day.day}',
                        style: TextStyle(fontSize: 12, fontWeight: isToday || selected ? FontWeight.w800 : FontWeight.w600, color: numColor),
                      ),
                      if (showLunar) ...[
                        const SizedBox(width: 2),
                        RichText(
                          text: TextSpan(
                            text: LunarCalendar.shortLabel(day),
                            style: TextStyle(fontSize: 8.5, fontWeight: FontWeight.w600, color: scheme.onSurfaceVariant),
                          ),
                        ),
                      ],
                      if (holidays.isNotEmpty) ...[const SizedBox(width: 2), HolidayMarker(count: holidays.length, color: holidayColor, size: 5)],
                    ],
                  ),
                  const SizedBox(height: 2),
                  stack,
                  const SizedBox(height: 2),
                  CountText(
                    values: [t?.expense ?? 0, t?.income ?? 0],
                    text: (cv) => t == null ? ' ' : (t.expense > 0 ? Fmt.compact(cv[0]) : (t.income > 0 ? '+${Fmt.compact(cv[1])}' : ' ')),
                    style: TextStyle(fontSize: 9, fontWeight: FontWeight.w700, color: t != null && t.expense > 0 ? AppColors.expense : AppColors.income),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  /// Viền cùng màu nền để các ảnh chồng lên nhau tách bạch.
  Widget _ring(BuildContext context, Widget child) => Container(
    decoration: BoxDecoration(
      shape: BoxShape.circle,
      border: Border.all(color: Theme.of(context).colorScheme.surfaceContainer, width: 1.2),
    ),
    child: child,
  );
}

/// Icon danh mục tròn nhỏ dùng khi giao dịch không có ảnh.
class _IconDot extends StatelessWidget {
  const _IconDot({required this.icon, required this.color, this.fallback});
  final String? icon;
  final Color color;
  final IconData? fallback;

  @override
  Widget build(BuildContext context) => Container(
    color: color,
    alignment: Alignment.center,
    child: Icon(icon == null && fallback != null ? fallback : iconOf(icon), size: 11, color: Colors.white),
  );
}

/// Thẻ giao dịch dạng lưới: ảnh (hoặc icon danh mục), số tiền, tên; bấm để mở/sửa.
class _TxGridCard extends ConsumerWidget {
  const _TxGridCard({required this.txn, this.photo, this.cols = 2});
  final Txn txn;
  final String? photo;

  /// Số ô mỗi hàng: 3–4 ô thì thu gọn chữ / khoảng cách.
  final int cols;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    ref.watch(financeProvider.select((f) => (f.categories, f.accounts, f.currencies, f.settings)));
    final f = ref.read(financeProvider);
    final scheme = Theme.of(context).colorScheme;
    final isTransfer = txn.type == TxType.transfer;
    final cat = f.category(txn.categoryId);
    final color = isTransfer ? AppColors.transfer : hexColor(cat?.color, txColor(txn.type));
    final title = isTransfer ? 'Chuyển khoản' : (cat?.name ?? txn.categoryName ?? 'Không có danh mục');
    final sign = switch (txn.type) {
      TxType.expense => '-',
      TxType.income => '+',
      _ => '',
    };
    final dense = cols >= 3, tiny = cols >= 4;
    return OpenCard(
      radius: dense ? 12 : 16,
      padding: EdgeInsets.zero,
      page: TransactionEditPage(id: txn.id, type: txn.type),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Expanded(
            child: Stack(
              fit: StackFit.expand,
              children: [
                if (photo != null)
                  FileImage2(photo!, radius: 0)
                else
                  _CategoryCover(icon: isTransfer ? Icons.swap_horiz_rounded : iconOf(cat?.icon), color: color, dense: dense, tiny: tiny),
                Positioned(
                  left: dense ? 4 : 8,
                  top: dense ? 4 : 8,
                  child: Container(
                    padding: EdgeInsets.symmetric(horizontal: dense ? 4 : 7, vertical: dense ? 1.5 : 3),
                    decoration: BoxDecoration(color: Colors.black.withValues(alpha: 0.45), borderRadius: BorderRadius.circular(dense ? 6 : 8)),
                    child: Text(
                      Fmt.time(txn.occurredAt),
                      style: TextStyle(color: Colors.white, fontSize: tiny ? 8.5 : (dense ? 9.5 : 11), fontWeight: FontWeight.w600),
                    ),
                  ),
                ),
              ],
            ),
          ),
          Padding(
            padding: dense ? const EdgeInsets.fromLTRB(6, 5, 6, 6) : const EdgeInsets.fromLTRB(10, 8, 10, 10),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                FittedBox(
                  fit: BoxFit.scaleDown,
                  alignment: Alignment.centerLeft,
                  child: Text(
                    '$sign${f.money(txn.amount, txn.currencyCode)}',
                    style: TextStyle(fontWeight: FontWeight.w800, fontSize: tiny ? 11.5 : (dense ? 13 : 15), color: txColor(txn.type)),
                  ),
                ),
                const SizedBox(height: 1),
                Text(
                  title,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(fontWeight: FontWeight.w600, fontSize: tiny ? 9.5 : (dense ? 11 : 13)),
                ),
                if (!tiny && txn.note?.isNotEmpty == true)
                  Text(
                    txn.note!,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(fontSize: dense ? 10 : 11, color: scheme.onSurfaceVariant),
                  )
                else if (!dense)
                  Text(
                    txn.location?.isNotEmpty == true ? '📍 ${txn.location!}' : (f.account(txn.accountId)?.name ?? ''),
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
  }
}

/// "Ảnh bìa" cho giao dịch không có ảnh: nền màu danh mục đậm như một tấm ảnh (cùng độ nặng thị giác với ô có ảnh),
/// biểu tượng trắng trong vòng tròn mờ ở giữa và biểu tượng lớn chìm ở góc. Chỉ dùng gradient + icon, không blur nên nhẹ.
class _CategoryCover extends StatelessWidget {
  const _CategoryCover({required this.icon, required this.color, required this.dense, required this.tiny});
  final IconData icon;
  final Color color;
  final bool dense, tiny;

  @override
  Widget build(BuildContext context) {
    final hsl = HSLColor.fromColor(color);
    final light = hsl.withLightness((hsl.lightness + 0.12).clamp(0.0, 0.85)).toColor();
    final deep = hsl.withLightness((hsl.lightness - 0.14).clamp(0.12, 1.0)).toColor();
    final badge = tiny ? 34.0 : (dense ? 46.0 : 64.0);
    return ClipRect(
      child: DecoratedBox(
        decoration: BoxDecoration(
          gradient: LinearGradient(begin: Alignment.topLeft, end: Alignment.bottomRight, colors: [light, deep]),
        ),
        child: Stack(
          fit: StackFit.expand,
          children: [
            // Biểu tượng lớn chìm ở góc dưới phải
            Positioned(
              right: -badge * 0.35,
              bottom: -badge * 0.35,
              child: Transform.rotate(
                angle: -0.25,
                child: Icon(icon, size: badge * 1.6, color: Colors.white.withValues(alpha: 0.13)),
              ),
            ),
            // Ánh sáng nhẹ ở góc trên trái
            Positioned(
              left: -badge * 0.6,
              top: -badge * 0.6,
              child: Container(
                width: badge * 1.8,
                height: badge * 1.8,
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  gradient: RadialGradient(colors: [Colors.white.withValues(alpha: 0.22), Colors.white.withValues(alpha: 0)]),
                ),
              ),
            ),
            Center(
              child: Container(
                width: badge,
                height: badge,
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  color: Colors.white.withValues(alpha: 0.2),
                  border: Border.all(color: Colors.white.withValues(alpha: 0.35), width: 1.2),
                ),
                child: Icon(icon, size: badge * 0.5, color: Colors.white),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// Kiểu xem trong bảng giao dịch của ngày (lưu trên máy).
const _dayViewKey = 'txDayView';

/// Bảng giao dịch của một ngày: ảnh + số tiền, xem dạng danh sách hoặc lưới 3 / 4 ô mỗi hàng.
class _DaySheet extends ConsumerStatefulWidget {
  const _DaySheet({required this.day, required this.filter, required this.scroll});
  final DateTime day;
  final bool Function(Txn) filter;
  final ScrollController scroll;

  @override
  ConsumerState<_DaySheet> createState() => _DaySheetState();
}

class _DaySheetState extends ConsumerState<_DaySheet> {
  late int view = int.tryParse(ref.read(storeProvider).meta(_dayViewKey) ?? '') ?? 3; // 1 = danh sách, 3 / 4 = số ô mỗi hàng

  void _setView(int v) {
    setState(() => view = v);
    ref.read(storeProvider).setMeta(_dayViewKey, '$v');
  }

  @override
  Widget build(BuildContext context) {
    final f = ref.watch(financeProvider);
    final store = ref.watchTables(const [E.attachments]);
    final scheme = Theme.of(context).colorScheme;
    final d = widget.day;
    final items = f.inRange(d, DateTime(d.year, d.month, d.day + 1)).where(widget.filter).toList()..sort((a, b) => a.occurredAt.compareTo(b.occurredAt));
    final ids = {for (final t in items) t.id};
    final photoOf = <String, ({String file, int order})>{};
    for (final a in store.all(E.attachments).map(Attachment.new)) {
      if (a.ownerType != AttachmentOwner.transaction || !ids.contains(a.ownerId)) continue;
      final cur = photoOf[a.ownerId];
      if (cur == null || a.sortOrder < cur.order) photoOf[a.ownerId] = (file: a.fileId, order: a.sortOrder);
    }
    final t = f.totals(items);
    // Ngày lễ của ngày này (chỉ thông tin, đặt trên cùng; không đổi tổng / bộ lọc)
    final hp = watchHolidayPrefs(ref);
    final hol = hp.showTx ? HolidayResolver.range(hp.activeRules, d, DateTime(d.year, d.month, d.day + 1)).on(d) : const <HolidayOccurrence>[];

    final Widget body;
    if (items.isEmpty) {
      body = Padding(
        key: const ValueKey('empty'),
        padding: const EdgeInsets.only(top: 24),
        child: Column(
          children: [
            Icon(Icons.receipt_long_rounded, size: 48, color: scheme.onSurfaceVariant.withValues(alpha: 0.5)),
            const SizedBox(height: 8),
            Text('Chưa có giao dịch trong ngày', style: TextStyle(color: scheme.onSurfaceVariant)),
            const SizedBox(height: 16),
            SizedBox(width: 180, height: 150, child: _AddDayCard(day: d)),
          ],
        ),
      );
    } else if (view == 1) {
      body = Column(
        key: const ValueKey('list'),
        children: [
          for (final x in items)
            Padding(
              padding: const EdgeInsets.only(bottom: 8),
              child: RepaintBoundary(
                child: _DayRow(txn: x, photo: photoOf[x.id]?.file),
              ),
            ),
          SizedBox(height: 64, child: _AddDayCard(day: d, row: true)),
        ],
      );
    } else {
      body = GridView.count(
        key: ValueKey('grid$view'),
        crossAxisCount: view,
        shrinkWrap: true,
        physics: const NeverScrollableScrollPhysics(),
        mainAxisSpacing: 8,
        crossAxisSpacing: 8,
        childAspectRatio: view == 4 ? 0.66 : 0.72,
        children: [
          for (final x in items)
            RepaintBoundary(
              child: _TxGridCard(txn: x, photo: photoOf[x.id]?.file, cols: view),
            ),
          _AddDayCard(day: d, compact: true),
        ],
      );
    }

    return ListView(
      controller: widget.scroll,
      physics: const ClampingScrollPhysics(),
      padding: const EdgeInsets.fromLTRB(16, 0, 16, 24),
      children: [
        Row(
          children: [
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    Fmt.dayHeader(d),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w800),
                  ),
                  Text(
                    // Tiêu đề đã có thứ/ngày thì phụ đề chỉ ghi số giao dịch; "Hôm nay/Hôm qua/Ngày mai" thì kèm ngày cụ thể.
                    [
                      if ((dateOnly(DateTime.now()).difference(d).inDays).abs() <= 1) '${Fmt.weekdays[d.weekday - 1]}, ${Fmt.date(d)}',
                      '${items.length} giao dịch',
                    ].join(' · '),
                    style: TextStyle(fontSize: 12, color: scheme.onSurfaceVariant),
                  ),
                ],
              ),
            ),
            PillToggle<int>(
              value: view,
              values: const [1, 3, 4],
              icons: const [Icons.view_agenda_rounded, Icons.view_module_rounded, Icons.view_comfy_rounded],
              tips: const ['Danh sách', '3 ô', '4 ô'],
              onChanged: _setView,
            ),
          ],
        ),
        if (hol.isNotEmpty) ...[
          const SizedBox(height: 10),
          AppCard(
            padding: const EdgeInsets.symmetric(vertical: 2),
            child: Column(
              children: [for (final o in hol) HolidayTile(occ: o, prefs: hp)],
            ),
          ),
        ],
        const SizedBox(height: 12),
        Row(
          children: [
            Expanded(
              child: _DayTotal(label: 'Chi', value: '-${f.money(t.expense)}', color: AppColors.expense),
            ),
            const SizedBox(width: 8),
            Expanded(
              child: _DayTotal(label: 'Thu', value: '+${f.money(t.income)}', color: AppColors.income),
            ),
          ],
        ),
        const SizedBox(height: 12),
        body,
      ],
    );
  }
}

class _DayTotal extends StatelessWidget {
  const _DayTotal({required this.label, required this.value, required this.color});
  final String label, value;
  final Color color;

  @override
  Widget build(BuildContext context) => Container(
    padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
    decoration: BoxDecoration(color: color.withValues(alpha: 0.12), borderRadius: BorderRadius.circular(12)),
    child: Row(
      children: [
        Text(
          label,
          style: TextStyle(color: color, fontWeight: FontWeight.w600, fontSize: 12),
        ),
        const SizedBox(width: 8),
        Expanded(
          child: FittedBox(
            fit: BoxFit.scaleDown,
            alignment: Alignment.centerRight,
            child: Text(
              value,
              style: TextStyle(color: color, fontWeight: FontWeight.w800),
            ),
          ),
        ),
      ],
    ),
  );
}

/// Một dòng trong bảng ngày (kiểu danh sách): ảnh to bên trái, số tiền nổi bật.
class _DayRow extends ConsumerWidget {
  const _DayRow({required this.txn, this.photo});
  final Txn txn;
  final String? photo;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final f = ref.read(financeProvider);
    final isTransfer = txn.type == TxType.transfer;
    final cat = f.category(txn.categoryId);
    final color = isTransfer ? AppColors.transfer : hexColor(cat?.color, txColor(txn.type));
    final sign = switch (txn.type) {
      TxType.expense => '-',
      TxType.income => '+',
      _ => '',
    };
    final acc = f.account(txn.accountId);
    final accLabel = isTransfer
        ? '${acc?.name ?? '?'} → ${f.account(txn.toAccountId)?.name ?? '?'}${f.needsReconcile(txn) ? ' · cần đối soát' : ''}'
        : (acc?.name ?? '');
    final extraMeta = [Fmt.time(txn.occurredAt), if (txn.location?.isNotEmpty == true) '📍 ${txn.location!}'].join(' · ');
    final scheme = Theme.of(context).colorScheme;
    final dark = Theme.of(context).brightness == Brightness.dark;
    // Giống các kiểu xem lưới: thẻ "tràn" ra thành màn sửa (OpenCard), giữ bóng mềm như AppCard
    return DecoratedBox(
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(AppRadius.lg),
        boxShadow: dark ? null : [BoxShadow(color: scheme.primary.withValues(alpha: 0.06), blurRadius: 24, offset: const Offset(0, 8))],
      ),
      child: OpenCard(
        radius: AppRadius.lg,
        padding: const EdgeInsets.all(10),
        page: TransactionEditPage(id: txn.id, type: txn.type),
        child: Row(
          children: [
            ClipRRect(
              borderRadius: BorderRadius.circular(10),
              child: SizedBox.square(
                dimension: 60,
                child: photo != null
                    ? FileImage2(photo!, radius: 0)
                    : Container(
                        color: color.withValues(alpha: 0.16),
                        child: Icon(isTransfer ? Icons.swap_horiz_rounded : iconOf(cat?.icon), color: color, size: 28),
                      ),
              ),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: _TxMetaColumn(
                title: isTransfer ? 'Chuyển khoản' : (cat?.name ?? 'Không có danh mục'),
                catColor: color,
                note: txn.note,
                accLabel: accLabel,
                extraMeta: extraMeta,
                isRecurring: txn.recurringRuleId != null,
              ),
            ),
            const SizedBox(width: 8),
            _TxAmountBox(
              child: Text(
                '$sign${f.money(txn.amount, txn.currencyCode)}',
                style: TextStyle(fontWeight: FontWeight.w800, fontSize: 15, color: txColor(txn.type)),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// Ô "Thêm giao dịch" vào đúng ngày đang xem.
class _AddDayCard extends StatelessWidget {
  const _AddDayCard({required this.day, this.compact = false, this.row = false});
  final DateTime day;
  final bool compact, row;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    if (compact || row) {
      return OpenCard(
        radius: 12,
        padding: EdgeInsets.zero,
        color: scheme.primary.withValues(alpha: 0.08),
        page: TransactionEditPage(type: TxType.expense, preset: {'date': day}),
        child: Center(
          child: Flex(
            direction: row ? Axis.horizontal : Axis.vertical,
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(Icons.add_circle_rounded, color: scheme.primary, size: row ? 24 : 30),
              const SizedBox(width: 8, height: 4),
              Text(
                'Thêm',
                style: TextStyle(fontWeight: FontWeight.w700, color: scheme.primary),
              ),
            ],
          ),
        ),
      );
    }
    return OpenCard(
      radius: 16,
      padding: EdgeInsets.zero,
      color: scheme.primary.withValues(alpha: 0.08),
      page: TransactionEditPage(type: TxType.expense, preset: {'date': day}),
      child: Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Container(
              width: 48,
              height: 48,
              decoration: BoxDecoration(color: scheme.primary.withValues(alpha: 0.18), shape: BoxShape.circle),
              child: Icon(Icons.add_rounded, color: scheme.primary, size: 28),
            ),
            const SizedBox(height: 8),
            Text(
              'Thêm giao dịch',
              style: TextStyle(fontWeight: FontWeight.w700, color: scheme.primary),
            ),
            Text('ngày ${Fmt.dateShort(day)}', style: TextStyle(fontSize: 11, color: scheme.onSurfaceVariant)),
          ],
        ),
      ),
    );
  }
}

class _Total extends StatelessWidget {
  const _Total(this.label, this.icon, this.value, this.color, this.fmt, {required this.selected, required this.onTap});
  final String label;
  final IconData icon;
  final double value;
  final Color color;
  final String Function(num, [String?, bool]) fmt;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => Expanded(
    child: Pressable(
      scale: 0.96,
      onTap: onTap,
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 250),
        curve: Curves.easeOutCubic,
        padding: const EdgeInsets.symmetric(vertical: 8, horizontal: 10),
        decoration: BoxDecoration(
          color: color.withValues(alpha: selected ? 0.18 : 0.06),
          borderRadius: BorderRadius.circular(14),
          border: Border.all(color: selected ? color.withValues(alpha: 0.8) : Colors.transparent, width: 1.4),
        ),
        child: Column(
          children: [
            Row(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                AnimatedContainer(
                  duration: const Duration(milliseconds: 250),
                  width: 20,
                  height: 20,
                  decoration: BoxDecoration(
                    color: color.withValues(alpha: selected ? 1 : 0.2),
                    shape: BoxShape.circle,
                  ),
                  child: Icon(icon, size: 12, color: selected ? Colors.white : color),
                ),
                const SizedBox(width: 5),
                Flexible(
                  child: Text(
                    label,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(color: selected ? color : Theme.of(context).colorScheme.onSurfaceVariant, fontSize: 12, fontWeight: FontWeight.w600),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 4),
            SizedBox(
              height: 22,
              width: double.infinity,
              child: FittedBox(
                fit: BoxFit.scaleDown,
                // Số chạy mượt từ giá trị cũ sang giá trị mới trên MỘT dòng (không mờ chéo hai số đè lên nhau);
                // chữ số đều bề ngang nên không xô lệch khi đang chạy.
                child: TweenAnimationBuilder<double>(
                  tween: Tween(end: value),
                  duration: const Duration(milliseconds: 520),
                  curve: Curves.easeOutCubic,
                  builder: (_, v, _) => Text(
                    fmt(v),
                    style: TextStyle(color: color, fontWeight: FontWeight.w800, fontSize: 15, fontFeatures: const [FontFeature.tabularFigures()]),
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    ),
  );
}

/// Thêm / sửa giao dịch (chi, thu, chuyển khoản) + ảnh đính kèm.
/// Gợi ý thêm số 0 khi người dùng gõ tay số tiền nhỏ (tiền không có phần lẻ, vd VND):
/// 25 → 25.000 · 250.000 · 2.500.000; 250 → 250.000 · 2.500.000 · 25.000.000; 2.500 → 25.000 · 250.000.
/// Từ 5 chữ số trở lên (đã đủ lớn) hoặc số lẻ / ≤ 0 → không gợi ý.
List<double> zeroSuggestions(double v) {
  if (v <= 0 || v != v.roundToDouble()) return const [];
  final List<int> mul;
  if (v < 1000) {
    mul = const [1000, 10000, 100000];
  } else if (v < 10000) {
    mul = const [10, 100];
  } else {
    return const [];
  }
  return [for (final m in mul) v * m];
}

/// Kết quả quét có điền vào ô số tiền không: ô trống → điền; người dùng sửa trong lúc quét → không (chỉ gợi ý);
/// còn lại điền khi người dùng chủ động quét, khi cộng nhiều ảnh, hoặc khi số hiện tại không do người dùng nhập.
bool scanFillsAmount({required double current, required bool editedDuringScan, required bool explicit, required bool userSet}) =>
    current <= 0 || (!editedDuringScan && (explicit || !userSet));

/// Ngày trên chứng từ chỉ thay ngày giao dịch khi ngày chưa được chọn chủ động (từ lịch / tự đổi) và không bị sửa trong lúc quét.
bool scanSetsDate({required bool userChose, required bool editedDuringScan}) => !userChose && !editedDuringScan;

class TransactionEditPage extends ConsumerStatefulWidget {
  const TransactionEditPage({super.key, this.id, this.type = 1, this.preset = const {}});
  final String? id;
  final int type;
  final Map<String, dynamic> preset;

  @override
  ConsumerState<TransactionEditPage> createState() => _TransactionEditPageState();
}

class _TransactionEditPageState extends ConsumerState<TransactionEditPage> {
  // Giải phóng tài nguyên khi đóng màn (tránh tích tụ khi mở/đóng nhiều lần)
  @override
  void dispose() {
    OpenDrafts.remove(this);
    _formVoice?.dispose();
    _closePending?.finish('closed_by_user');
    _amountFocus.removeListener(_syncKeyboardCalc);
    amount.removeListener(_onAmountChanged);
    _amountFocus.dispose();
    if (keyboardCalcNotifier.value != null) keyboardCalcNotifier.value = null;
    amount.dispose();
    toAmount.dispose();
    note.dispose();
    location.dispose();
    super.dispose();
  }

  late int type = widget.type;
  final amount = TextEditingController();
  final _amountFocus = FocusNode();
  final toAmount = TextEditingController();
  final note = TextEditingController();
  final location = TextEditingController();
  double? latitude;
  double? longitude;
  Category? category;
  Account? account;
  Account? toAccount;
  DateTime at = DateTime.now();
  String? eventId;
  String repeatFreq = 'NONE';
  List<String> photos = [];
  List<String> removedAttachments = [];
  List<double> ocrCandidates = [];
  DateTime? ocrSuggestedDate;
  bool _ocrDateHasTime = false;

  /// Kết quả quét theo từng ảnh (khoá = mã ảnh đính kèm, hoặc 'tmp:<đường dẫn>' khi ảnh chỉ dùng để quét).
  /// Nhiều ảnh KHÔNG tự cộng tiền: hoá đơn + biên lai của cùng một khoản không thành gấp đôi.
  final Map<String, OcrResult> photoOcr = {};

  /// Chữ ký nội dung ảnh đã quét trong phiên (chống quét / đính kèm trùng cùng một ảnh).
  final Map<String, String> _imageSigs = {};

  /// Tổng các ảnh có số tiền khác nhau — chỉ gợi ý "Gộp", không tự điền.
  double? _ocrSum;

  /// Gợi ý chiều tiền từ ảnh (vd "Ảnh cho thấy tiền vào") + loại đề xuất đổi sang (null = chỉ thông tin).
  ({String text, int? suggest})? _dirHint;

  /// Lưu ý khi đọc ảnh (giao dịch thất bại, chưa thanh toán, nhiều số tiền, có thể trùng…).
  String? _scanNotice;
  bool ocrBusy = false;

  /// Loại thu / chi do người dùng chủ động chọn (nút loại trong form, hoặc mở từ nút "Khoản thu" / "Khoản chi")
  /// → kết quả quét chỉ gợi ý đổi, không tự đổi. Mặc định của nút "+" chung không tính là chủ động.
  late bool _typeUser = widget.id != null || widget.preset['typeChosen'] == true;
  int _typeEdits = 0;

  /// Danh mục do kết quả quét tự điền (khác danh mục người dùng tự chọn).
  Category? _autoCategory;

  /// Thêm khoản chi mới theo cài đặt "Mở máy ảnh trước": màn bắt đầu bằng máy ảnh, chụp / chọn ảnh / nhập tay đều về form này.
  late final bool _cameraFirst = TxEntry.opensCamera(ref.read(storeProvider), id: widget.id, type: widget.type, preset: widget.preset);
  late bool _camera = _cameraFirst;
  bool _fromCamera = false; // phiên nhập này bắt đầu bằng ảnh từ màn máy ảnh
  bool _usedScan = false; // đã quét ảnh trong phiên (để "Nhớ cách nhập gần nhất")

  /// Mã phiên quét: kết quả quét về muộn (sau khi lưu / lưu & thêm tiếp / quét lượt mới) bị bỏ qua.
  int _ocrGen = 0;

  /// Gợi ý ảnh gần nhất: người dùng bỏ qua / đã dùng trong lượt nhập này → ẩn thẻ; khoá đổi sau "Lưu và thêm tiếp" để truy vấn lại.
  /// Mở từ "Từ ảnh" (widget): trình chọn ảnh đã mở — không hiện thêm thẻ gợi ý ảnh gần nhất / bàn phím chồng lên.
  late bool _recentHidden = widget.preset['scan'] == true;
  int _recentRound = 0;

  /// Ảnh gợi ý đang dùng: CHƯA lưu vào kho / chưa xếp hàng tải lên — chỉ lưu & đính kèm khi bấm Lưu (huỷ thì không còn gì).
  /// [key] là khoá kết quả quét trong [photoOcr]; [bytes] = null khi cài đặt không đính kèm ảnh đã quét.
  ({String assetId, String key, Uint8List? bytes, bool used})? _recentUse;

  /// Người dùng đã tự sửa số tiền / ngày → kết quả quét chỉ gợi ý, không ghi đè.
  int _amountEdits = 0;
  bool _amountUser = false;
  bool _ocrWriting = false;
  String _lastAmountText = '';
  int _dateEdits = 0;
  late bool _dateUser =
      widget.preset['date'] is DateTime || widget.preset['at'] is DateTime || widget.id != null; // ngày chọn từ lịch / ngày của giao dịch cũ = dữ liệu chủ động
  bool _saving = false;
  bool _allowExit = false;
  bool _exitConfirming = false;

  /// Id của giao dịch MỚI và quy tắc lặp của lượt nhập này, cố định từ đầu: bấm Lưu lại sau lỗi ghi đè đúng bản ghi đó, không tạo bản thứ hai.
  String _draftId = newId(), _draftRuleId = newId();

  /// Đã ghi giao dịch nhưng form đang bị màn / hộp thoại khác che → tự đóng khi form hiện lại trên cùng.
  TxSaveTrace? _closePending;
  late String _initialDraft;
  int _locationGeneration = 0;

  /// Nguồn của địa điểm đang hiện: tự gắn (GPS lúc tạo), người dùng chọn tay, hoặc có sẵn (giao dịch cũ / mẫu).
  /// Thao tác tay luôn thắng: GPS / tra địa chỉ về muộn không ghi đè ([_locationGeneration]).
  TxLocSource _locSource = TxLocSource.none;

  /// Mẫu định kỳ mới: chỉ lưu địa điểm vào mẫu khi người dùng chủ động bật (mặc định không sao chép vị trí tự lấy).
  bool _locToTemplate = false;

  /// Map V2a: gợi ý nơi quen (chỉ từ vị trí foreground đã lấy cho giao dịch mới hôm nay); nơi quen đang dùng (hiện mẫu ghi nhanh);
  /// người dùng đã bỏ địa điểm → không gợi ý lại.
  PlaceSuggestion? _suggest;
  FavoritePlace? _place;
  List<QuickChoice> _placeChoices = const [];
  bool _locCleared = false;

  /// Đặt nơi quen đang dùng và tính sẵn các lựa chọn ghi nhanh một lần (không tính lại theo từng lần dựng form).
  void _setPlace(FavoritePlace? p) {
    _place = p;
    final f = ref.read(financeProvider);
    _placeChoices = p == null ? const [] : quickChoices(f, place: p, history: placeHistory(f, placesRepoOf(ref).all())[p.id] ?? const []);
  }

  String _draft() => jsonEncode([
    type,
    amount.text,
    toAmount.text,
    note.text,
    location.text,
    latitude,
    longitude,
    category?.id,
    account?.id,
    toAccount?.id,
    at.toIso8601String(),
    eventId,
    repeatFreq,
    photos,
  ]);
  double? _calcLeft;
  String? _calcOp;
  String? _expandedParentId;

  /// Số tiền do người dùng tự gõ (khác với bấm chip / OCR) → hiện gợi ý thêm số 0.
  bool _typed = false;

  /// Chuyển khoản cũ khác tiền tệ nhưng thiếu số tiền nhận → hiện "cần đối soát" (NV01).
  bool _legacyNoToAmount = false;

  /// NV03/NV04: mở từ kế hoạch đi chợ — id giao dịch tất định + chỉ dùng tài khoản VND đang hoạt động.
  /// Chỉ áp dụng cho giao dịch ĐẦU TIÊN lưu từ form ("Lưu và nhập tiếp" sau đó là giao dịch thường).
  late String? _presetId = widget.id == null ? widget.preset['newId'] as String? : null;
  late String? _requiredCurrency = widget.id == null ? widget.preset['requireCurrency'] as String? : null;

  bool _accountAllowed(Account? a) => a != null && !a.isArchived && (_requiredCurrency == null || a.currencyCode == _requiredCurrency);

  /// NV07: đổi tài khoản nhận / tiền tệ nguồn → số tiền nhận cũ không còn đúng, xoá để nhập / quy đổi lại.
  void _changeAccounts({Account? from, Account? to, bool clearTo = false}) {
    final oldFrom = account?.currencyCode, oldTo = toAccount?.id, oldToCur = toAccount?.currencyCode;
    if (from != null) account = from;
    if (to != null) toAccount = to;
    if (clearTo) toAccount = null;
    if (oldFrom != account?.currencyCode || oldTo != toAccount?.id || oldToCur != toAccount?.currencyCode) {
      if (toAmount.text.isNotEmpty) toAmount.clear();
    }
  }

  /// Dòng gợi ý dưới ô "Số tiền nhận".
  String _toAmountHelper() {
    final f = ref.read(financeProvider);
    final from = account!.currencyCode, to = toAccount!.currencyCode;
    final lines = <String>[
      if (_legacyNoToAmount && toAmount.text.isEmpty) 'Giao dịch cũ thiếu số tiền nhận — cần đối soát',
      f.tryConvert(1, from, to, at) != null
          ? 'Để trống sẽ tự quy đổi theo tỷ giá đến ngày ${Fmt.dateShort(at)}'
          : 'Chưa có tỷ giá $from→$to đến ngày ${Fmt.dateShort(at)} — cần nhập số tiền nhận',
      if (widget.id == null && repeatFreq != 'NONE') 'Số nhập tay chỉ áp dụng cho kỳ đầu; các kỳ sau quy đổi theo tỷ giá ngày đến hạn',
    ];
    return lines.join('\n');
  }

  /// Vị trí tự lấy ngầm cho giao dịch mới (null = không lấy).
  Future<LocationResult?>? _autoLocation;

  /// Bộ đệm danh mục hay dùng (chỉ tính lại khi đổi loại / danh mục chọn / dữ liệu giao dịch).
  String? _freqKey;
  List<Category> _freqCache = const [];

  @override
  void initState() {
    super.initState();
    _amountFocus.addListener(_syncKeyboardCalc);
    final store = ref.read(storeProvider);
    final f = ref.read(financeProvider);
    final rec = store.get(E.transactions, widget.id);
    if (rec != null) {
      final t = Txn(rec);
      type = t.type;
      amount.text = Fmt.money(t.amount, symbol: '', decimals: f.currency(t.currencyCode)?.decimals ?? 0).trim();
      // NV07: giữ phần lẻ của số tiền nhận (12,75 USD không thành 13) theo số lẻ của tiền đích.
      final toCur = f.account(t.toAccountId)?.currencyCode;
      if (t.toAmount != null) toAmount.text = amountText(roundTo(t.toAmount!, toCur == null ? 4 : f.decimalsOf(toCur)));
      _legacyNoToAmount = f.needsReconcile(t);
      note.text = t.note ?? '';
      location.text = t.location ?? '';
      latitude = t.latitude;
      longitude = t.longitude;
      if (location.text.isNotEmpty) _locSource = TxLocSource.existing;
      category = f.category(t.categoryId);
      _expandedParentId = category?.parentId ?? (f.categories.any((x) => x.parentId == category?.id) ? category?.id : null);
      account = f.account(t.accountId);
      toAccount = f.account(t.toAccountId);
      at = t.occurredAt;
      eventId = t.eventId;
      photos = store
          .all(E.attachments)
          .map(Attachment.new)
          .where((a) => a.ownerType == AttachmentOwner.transaction && a.ownerId == t.id)
          .map((a) => a.fileId)
          .toList();
    } else {
      account = f.defaultAccount();
      if (_requiredCurrency != null && !_accountAllowed(account)) account = f.accounts.where(_accountAllowed).firstOrNull;
      eventId = widget.preset['eventId'] as String?;
      if (widget.preset['date'] is DateTime) at = atDay(widget.preset['date'] as DateTime);
      if (widget.preset['at'] is DateTime) at = widget.preset['at'] as DateTime; // Nhập nhanh: giữ đúng giờ đã duyệt
      if (widget.preset['amount'] != null) amount.text = amountText(widget.preset['amount'] as num);
      if (widget.preset['note'] != null) note.text = widget.preset['note'] as String;
      if (widget.preset['location'] != null) location.text = widget.preset['location'] as String;
      if (widget.preset['latitude'] is num) latitude = (widget.preset['latitude'] as num).toDouble();
      if (widget.preset['longitude'] is num) longitude = (widget.preset['longitude'] as num).toDouble();
      if (location.text.isNotEmpty) _locSource = TxLocSource.existing;
      if (widget.preset['categoryName'] != null) {
        category = f.categories.where((c) => c.name == widget.preset['categoryName']).firstOrNull;
      }
      if (widget.preset['amount'] != null) _amountUser = true;
      // Map V2a — bản nháp ghi nhanh ("Như lần trước" / mẫu / "Số khác"): danh mục theo id, tài khoản cũ nếu còn dùng được,
      // số tiền chỉ giữ khi có tài khoản cùng tiền tệ. Địa điểm đã được người dùng xác nhận → coi như chọn tay.
      if (widget.preset['categoryId'] is String) category = f.category(widget.preset['categoryId'] as String) ?? category;
      if (widget.preset['accountId'] is String) {
        final a = f.account(widget.preset['accountId'] as String);
        if (_accountAllowed(a)) account = a;
      }
      if (widget.preset['toAccountId'] is String) {
        final a = f.account(widget.preset['toAccountId'] as String);
        if (_accountAllowed(a)) toAccount = a;
      }
      if (widget.preset['requireAmountCurrency'] case final String cur when account?.currencyCode != cur) {
        final alt = f.accounts.where((a) => _accountAllowed(a) && a.currencyCode == cur).firstOrNull;
        if (alt != null) {
          account = alt;
        } else {
          amount.clear();
          _amountUser = false;
        }
      }
      if (widget.preset['quick'] != null && location.text.isNotEmpty) _locSource = TxLocSource.manual;
      if (widget.preset['scan'] == true) {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (mounted) _pickAndScanReceipt();
        });
      }
      // Mở máy ảnh trước: chưa lấy vị trí (hộp thoại xin quyền không chen lên máy ảnh) — lấy khi về form.
      if (location.text.isEmpty && store.meta('txAutoLocation') != 'off' && !_camera && _autoLocAllowed) _startAutoLocation(store);
    }
    _initialDraft = _draft();
    _lastAmountText = amount.text;
    amount.addListener(_onAmountChanged);
    OpenDrafts.add(this, () => !_allowExit && _draft() != _initialDraft); // thao tác widget tới khi đang mở form → biết có nháp không
  }

  /// Ví do người dùng tự chọn (khác ví mặc định điền sẵn).
  late bool _accountUser = widget.id != null || widget.preset['accountId'] is String;

  /// Chỉ tạo khi micro trong form đang hiện.
  FormVoice? _formVoice;
  FormVoice _voiceOf() => _formVoice ??= FormVoice(
    store: ref.read(storeProvider),
    voice: ref.read(voiceInputProvider),
    saved: widget.id != null,
    day: () => _dateUser ? dateOnly(at) : null,
    onLine: _fillFromVoice,
  );

  void _answerMicHint(bool show) {
    final repo = quickEntryRepoOf(ref)..markMicHintSeen();
    if (show) QuickPrefs.load(repo).withMics.save(repo);
    ref.read(storeProvider).notifyRemoteApplied();
  }

  /// Đưa một khoản nói vào form: trường trống / còn mặc định thì điền, trường người dùng (hoặc ảnh quét) đã có giá trị khác thì hỏi.
  /// Ảnh, địa điểm, lịch lặp, sự kiện không bị đụng tới.
  Future<void> _fillFromVoice(BuildContext context, DraftLine l, DateTime now) async {
    final f = ref.read(financeProvider);
    if (l.amount == null && l.amountChoices.isNotEmpty) {
      l.amount = await askSpokenAmount(context, l, f);
      if (!context.mounted || !mounted) return;
    }
    final s = SpokenFields.of(l, now);
    final before = (type, amount.text, category, _expandedParentId, account, toAccount, toAmount.text, at, note.text);
    final flags = (_typeUser, _amountUser, _accountUser, _dateUser);
    String typeName(int t) => const {1: 'Chi', 2: 'Thu', 3: 'Chuyển tiền'}[t]!;
    final list = <FormChange>[];
    void add(String label, String from, String to, VoidCallback apply, {required bool clash}) => list.add(FormChange(label, from, to, apply, clash: clash));

    final t = s.type ?? type;
    if (t != type) add('Loại', typeName(type), typeName(t), () => _setType(t), clash: _typeUser || category != null);
    final said = f.account(s.accountId);
    if (said != null && _accountAllowed(said) && said.id != account?.id) {
      add(
        'Tài khoản',
        account?.name ?? 'Chưa chọn',
        said.name,
        () => _changeAccounts(from: said, clearTo: toAccount?.id == said.id),
        clash: _accountUser && account != null,
      );
    }
    if (f.account(s.toAccountId) case final to? when t == TxType.transfer && _accountAllowed(to) && to.id != toAccount?.id) {
      add('Tới tài khoản', toAccount?.name ?? 'Chưa chọn', to.name, () => _changeAccounts(to: to), clash: toAccount != null);
    }
    if (s.amount case final v? when v != parseAmount(amount.text)) {
      final cur = (said != null && _accountAllowed(said) ? said : account)?.currencyCode ?? f.baseCurrency;
      if (cur == s.currency) {
        final old = parseAmount(amount.text);
        add('Số tiền', f.money(old, account?.currencyCode), f.money(v, cur), () {
          _calcLeft = null;
          _calcOp = null;
          _typed = false;
          _setAmount(v);
        }, clash: amount.text.trim().isNotEmpty || _calcOp != null);
      } else {
        showToast(context, 'Lời nói là ${s.currency}, tài khoản đang dùng $cur: số tiền chưa được điền', error: true);
      }
    }
    if (f.category(s.categoryId) case final c? when t != TxType.transfer && c.type == t && c.id != category?.id) {
      add('Danh mục', category?.name ?? 'Chưa chọn', c.name, () {
        category = c;
        _expandedParentId = c.parentId ?? (f.categories.any((x) => x.parentId == c.id) ? c.id : null);
      }, clash: category != null && category!.type == t);
    }
    if (s.at case final d? when d != at) add('Thời gian', formDate(at), formDate(d), () => _userSetDate(d), clash: _dateUser);
    if (s.note.isNotEmpty && s.note != note.text.trim()) add('Ghi chú', note.text.trim(), s.note, () => note.text = s.note, clash: note.text.trim().isNotEmpty);

    if (list.isEmpty) {
      showToast(context, 'Lời nói giống những gì form đang có');
      return;
    }
    final clashes = [
      for (final c in list)
        if (c.clash) c,
    ];
    final agreed = clashes.isEmpty ? const <FormChange>[] : (await askFormClashes(context, clashes) ?? const <FormChange>[]);
    if (!context.mounted || !mounted) return;
    // Giữ loại cũ thì danh mục, ví nhận của loại mới cũng không điền. Thứ tự: loại trước danh mục, ví trước số tiền.
    final sameType = t == type || list.any((c) => c.label == 'Loại' && (!c.clash || agreed.contains(c)));
    final run = [
      for (final c in list)
        if ((!c.clash || agreed.contains(c)) && (sameType || (c.label != 'Danh mục' && c.label != 'Tới tài khoản'))) c,
    ];
    if (run.isEmpty) return;
    setState(() {
      for (final c in run) {
        c.apply();
      }
    });
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(
        SnackBar(
          behavior: SnackBarBehavior.floating,
          persist: false,
          duration: const Duration(seconds: 5),
          content: Text('Đã điền: ${run.map((c) => c.label.toLowerCase()).join(', ')}. Chưa lưu.'),
          action: SnackBarAction(
            label: 'Hoàn tác',
            onPressed: () {
              if (!mounted || _saving) return;
              setState(() {
                final (ty, am, ca, ex, ac, to, ta, d, no) = before;
                type = ty;
                amount.text = am;
                category = ca;
                _expandedParentId = ex;
                account = ac;
                toAccount = to;
                toAmount.text = ta;
                at = d;
                note.text = no;
                final (a, b, c, e) = flags;
                _typeUser = a;
                _amountUser = b;
                _accountUser = c;
                _dateUser = e;
              });
            },
          ),
        ),
      );
  }

  void _onAmountChanged() {
    if (amount.text == _lastAmountText) return; // chỉ đổi con trỏ
    _lastAmountText = amount.text;
    if (_ocrWriting) return;
    _amountEdits++;
    _amountUser = true;
  }

  /// Ghi số tiền từ kết quả quét (không tính là người dùng sửa).
  void _writeAmountFromScan(double v) {
    _ocrWriting = true;
    amount.text = amountText(v);
    _ocrWriting = false;
    _amountUser = false;
  }

  void _userSetDate(DateTime d) {
    at = d;
    _dateEdits++;
    _dateUser = true;
    // Nhập lùi ngày: vị trí hiện tại không phải nơi phát sinh khoản chi → bỏ điểm tự gắn / huỷ lượt GPS đang chờ.
    // Điểm người dùng tự chọn giữ nguyên.
    if (!_autoLocAllowed) _dropAutoLocation();
  }

  /// Chỉ tự gắn vị trí hiện tại cho giao dịch MỚI có ngày hôm nay (không cho khoản nhập lùi ngày / giao dịch cũ đang sửa).
  bool get _autoLocAllowed => widget.id == null && widget.preset['noAutoLocation'] != true && DateUtils.isSameDay(at, DateTime.now());

  void _dropAutoLocation() {
    ++_locationGeneration;
    _autoLocation = null;
    _suggest = null;
    if (_locSource == TxLocSource.auto) {
      location.clear();
      latitude = null;
      longitude = null;
      _locSource = TxLocSource.none;
    }
  }

  /// Mở màn chọn địa điểm (không xin GPS trừ khi bấm "Vị trí hiện tại" trong màn đó). Huỷ → giữ nguyên.
  Future<void> _pickLocation() async {
    _amountFocus.unfocus();
    final r = await showLocationPicker(context, name: location.text.trim().isEmpty ? null : location.text.trim(), lat: latitude, lng: longitude);
    if (r == null || !mounted) return;
    setState(() {
      ++_locationGeneration;
      _autoLocation = null; // lựa chọn tay: kết quả GPS về muộn không được ghi đè
      location.text = r.name;
      latitude = r.lat;
      longitude = r.lng;
      _locSource = TxLocSource.manual;
      _suggest = null;
      _setPlace(r.placeId == null ? null : placesRepoOf(ref).byId(r.placeId!));
    });
  }

  /// Gợi ý nơi quen từ vị trí vừa tự gắn (không gọi GPS thêm). Không tự áp dụng — người dùng chạm mới dùng.
  void _suggestFrom(LocationResult r) {
    final store = ref.read(storeProvider);
    final places = placesRepoOf(ref).all();
    if (places.isEmpty || type != TxType.expense) return;
    final s = const PlaceSuggestService().suggest(
      places: places,
      fix: GpsFix(r.latitude, r.longitude, accuracyM: r.accuracy, at: r.at ?? DateTime.now()),
      txnDate: at,
      now: DateTime.now(),
      autoLocationOn: store.meta('txAutoLocation') != 'off',
      editing: widget.id != null,
      manualChosen: _locSource == TxLocSource.manual,
      cleared: _locCleared,
    );
    _suggest = s.isEmpty ? null : s;
  }

  /// Người dùng chạm một nơi quen gợi ý: dùng tên + toạ độ của nơi đó, danh mục mặc định chỉ điền khi chưa do người dùng / OCR chọn.
  void _applyPlace(FavoritePlace p) {
    Haptic.selectionClick();
    final f = ref.read(financeProvider);
    setState(() {
      ++_locationGeneration;
      _autoLocation = null;
      location.text = p.name;
      latitude = p.lat;
      longitude = p.lng;
      _locSource = TxLocSource.manual;
      _suggest = null;
      _setPlace(p);
      _fillFromTemplate(f, categoryId: p.categoryId);
    });
  }

  /// Áp mẫu / "Như lần trước" của nơi quen vào form đang mở (ưu tiên: người dùng > OCR > mẫu).
  void _fillFromTemplate(Finance f, {double? amount, String? currency, String? categoryId}) {
    final current = parseAmount(amount == null ? '' : this.amount.text);
    final fill = mergeTemplate(
      currentAmount: current.isFinite ? current : 0,
      amountByUser: _amountUser,
      amountByOcr: photoOcr.isNotEmpty || ocrBusy,
      currentCategoryId: category?.id,
      categoryByUser: category != null && _autoCategory == null,
      categoryByOcr: _autoCategory != null && category?.id == _autoCategory?.id,
      templateAmount: currency == null || currency == account?.currencyCode ? amount : null,
      templateCategoryId: categoryId,
    );
    if (fill.amount != null) this.amount.text = amountText(fill.amount!);
    if (fill.categoryId != null) category = f.category(fill.categoryId) ?? category;
    if (fill.keptAmount) showToast(context, 'Giữ số tiền đã nhập / đọc từ ảnh');
    if (amount != null && currency != null && currency != account?.currencyCode) {
      showToast(context, 'Mẫu tính bằng $currency, khác tiền của tài khoản đang chọn — nhập số tiền');
    }
  }

  void _clearLocation() => setState(() {
    location.clear();
    latitude = null;
    longitude = null;
    ++_locationGeneration;
    _autoLocation = null; // không gắn lại vị trí sau khi người dùng đã bỏ
    _locSource = TxLocSource.none;
    _locToTemplate = false;
    _suggest = null;
    _setPlace(null);
    _locCleared = true;
  });

  /// Giao dịch sinh từ mẫu định kỳ mang đúng địa điểm của mẫu → nhãn "Theo mẫu định kỳ" (không khẳng định khi không chắc).
  bool _locFromTemplate(LocalStore store) {
    if (widget.id == null || _locSource != TxLocSource.existing || location.text.isEmpty) return false;
    final ruleId = store.get(E.transactions, widget.id)?['recurringRuleId'] as String?;
    final rule = ruleId == null ? null : store.get(E.recurringRules, ruleId);
    if (rule == null) return false;
    return matchesTemplateLocation(RecurringRule(rule).template, location.text, latitude, longitude);
  }

  // ---- Mở máy ảnh trước ----

  Widget _cameraView() => CameraView(
    review: false,
    onDone: _onCaptured,
    onClose: () => Navigator.of(context).maybePop(),
    onGallery: _onCameraGallery,
    onManual: () => _leaveCamera(focus: true),
    onUnavailable: (denied) {
      _leaveCamera(focus: true);
      if (!denied) return showToast(context, 'Không mở được máy ảnh — nhập tay');
      // Từ chối quyền: về biểu mẫu nhập tay (không mở lại máy ảnh), còn nút "Quét ảnh" để chọn ảnh, và lối tắt mở Cài đặt.
      final messenger = ScaffoldMessenger.maybeOf(context);
      messenger?.hideCurrentSnackBar();
      messenger?.showSnackBar(
        SnackBar(
          content: const Text('Chưa có quyền máy ảnh — nhập tay hoặc bấm Quét ảnh để chọn ảnh'),
          behavior: SnackBarBehavior.floating,
          duration: const Duration(seconds: 6),
          action: SnackBarAction(label: 'Mở Cài đặt', onPressed: () => Geolocator.openAppSettings()),
        ),
      );
    },
  );

  void _leaveCamera({bool focus = false}) {
    if (!mounted) return;
    setState(() => _camera = false);
    final store = ref.read(storeProvider);
    if (_autoLocation == null && location.text.isEmpty && store.meta('txAutoLocation') != 'off' && _autoLocAllowed) _startAutoLocation(store);
    if (focus) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _amountFocus.requestFocus();
      });
    }
  }

  void _onCaptured(CapturedPhoto p) {
    final store = ref.read(storeProvider);
    final keep = TxEntry.attachScans(store);
    final ids = keep ? [store.addFile(p.bytes, 'image/jpeg', name: p.name)] : <String>[];
    _fromCamera = true;
    setState(() => photos = [...photos, ...ids]);
    _leaveCamera();
    // File tạm là ảnh gốc chỉ để quét (ảnh đính kèm đã nén riêng trong bytes) → luôn xoá sau khi quét xong
    _scanPhotos(ids, [p.path], explicit: true).whenComplete(() => discardCapturedFile(p.path));
  }

  Future<void> _onCameraGallery() async {
    final keep = TxEntry.attachScans(ref.read(storeProvider));
    final paths = <String>[];
    final ids = await pickGalleryPhotos(context, ref, outPaths: paths, keep: keep);
    if (!mounted || paths.isEmpty) return; // huỷ chọn → vẫn ở máy ảnh
    _fromCamera = true;
    setState(() => photos = [...photos, ...ids]);
    _leaveCamera();
    unawaited(_scanPhotos(ids, paths, explicit: true));
  }

  /// Giao dịch mới: tự lấy vị trí hiện tại ở nền (không hiện thông báo). Chỉ xin quyền vị trí một lần duy nhất.
  void _startAutoLocation(LocalStore store) {
    final generation = ++_locationGeneration;
    final asked = store.meta('txLocAsked') == '1';
    // Đợi màn trượt vào xong để hộp thoại xin quyền (nếu có) không chen giữa hiệu ứng.
    _autoLocation = Future<void>.delayed(const Duration(milliseconds: 450)).then((_) async {
      if (!mounted || generation != _locationGeneration || store.meta('txAutoLocation') == 'off') return null;
      return fetchLocationSilently(mayAsk: !asked, onAsked: () => store.setMeta('txLocAsked', '1'));
    });
    _autoLocation!.then((r) {
      if (r == null || !mounted || generation != _locationGeneration || location.text.isNotEmpty || !_autoLocAllowed) return;
      final clean = _draft() == _initialDraft;
      setState(() {
        location.text = r.address;
        latitude = r.latitude;
        longitude = r.longitude;
        _locSource = TxLocSource.auto;
        if (clean) _initialDraft = _draft();
        _suggestFrom(r);
      });
    });
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final trace = _closePending;
    if (trace == null || !(ModalRoute.of(context)?.isCurrent ?? false)) return;
    _closePending = null;
    // Không pop ngay giữa lúc dựng khung hình.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _closeSaved(ref.read(storeProvider), trace);
    });
  }

  Future<void> _save({bool again = false}) async {
    if (_saving || _exitConfirming) return;
    final trace = TxSaveTrace();
    try {
      await _runSave(trace, again: again);
    } catch (e, st) {
      trace.error(e, st, during: 'save');
      if (!trace.has(TxSaveStage.written)) {
        // Chưa ghi gì: giữ nguyên dữ liệu đã nhập để bấm Lưu lại.
        if (mounted) showToast(context, 'Chưa lưu được giao dịch — thông tin vẫn còn, hãy thử lại', error: true);
      } else if (mounted && !again && !_allowExit) {
        _closeSaved(ref.read(storeProvider), trace); // đã ghi: chỉ đóng form, không ghi lại
      } else {
        _commit(services.store, trace);
        if (mounted) setState(() => _saving = false);
        trace.finish();
      }
    } finally {
      if (!_allowExit) {
        if (mounted && _saving) setState(() => _saving = false);
        trace.finish(trace.has(TxSaveStage.written) ? null : 'not_saved');
      }
    }
  }

  /// Việc phụ sau khi giao dịch đã nằm trong kho: lỗi thì ghi nhật ký rồi đi tiếp, không được giữ form lại.
  bool _afterWrite(TxSaveTrace trace, String step, void Function() run) {
    try {
      run();
      return true;
    } catch (e, st) {
      trace.error(e, st, during: step);
      return false;
    }
  }

  void _commit(LocalStore store, TxSaveTrace trace) {
    if (_afterWrite(trace, 'commit', store.commit)) trace.mark(TxSaveStage.committed);
  }

  /// Giao dịch đã ghi xong → đóng form, KHÔNG bao giờ ghi lại. Không trả kết quả: nơi mở form đọc giao dịch từ kho trên máy.
  void _closeSaved(LocalStore store, TxSaveTrace trace) {
    final route = ModalRoute.of(context);
    if (route == null || route.isFirst) {
      // Không có màn nào phía sau để về: mở khoá form (bấm Lưu tiếp chỉ cập nhật đúng giao dịch này).
      _commit(store, trace);
      setState(() {
        _allowExit = _saving = false;
        _initialDraft = _draft();
      });
      trace.finish('no_route_below');
      return;
    }
    setState(() => _allowExit = true); // Back / vuốt cũng rời được, không hỏi "Bỏ thay đổi?"
    if (!route.isCurrent) {
      _closePending = trace;
      _commit(store, trace);
      return;
    }
    trace.mark(TxSaveStage.navStart);
    if (!_afterWrite(trace, 'pop', Navigator.of(context).pop)) {
      _commit(store, trace);
      setState(() => _saving = false);
      trace.finish('not_closed');
      return;
    }
    route.completed.then((_) => trace.mark(TxSaveStage.navDone));
    // Đợi hiệu ứng đóng màn xong (tối đa 600 ms) rồi mới báo cập nhật + đồng bộ.
    unawaited(
      route.completed.timeout(const Duration(milliseconds: 600), onTimeout: () => null).whenComplete(() {
        if (!trace.has(TxSaveStage.committed)) _commit(store, trace);
        trace.finish();
      }),
    );
  }

  Future<void> _runSave(TxSaveTrace trace, {required bool again}) async {
    if (_formVoice?.pending ?? false) {
      showToast(context, 'Còn đoạn nói chưa chốt. Bấm Dừng, Hủy hoặc chọn dùng đoạn này trước khi lưu', error: true);
      return;
    }
    if (_calcOp != null && _calcLeft != null) {
      _evalCalc();
      if (_calcOp != null) return;
    }
    final f = ref.read(financeProvider);
    final store = ref.read(storeProvider);
    final value = parseAmount(amount.text);
    if (!value.isFinite || value <= 0) {
      showToast(context, ocrBusy ? 'Đang đọc ảnh — chờ chút hoặc nhập số tiền' : 'Nhập số tiền', error: true);
      return;
    }
    if (_requiredCurrency != null) {
      // NV04: kiểm tra lại lúc lưu (tài khoản có thể vừa đổi / bị lưu trữ ngay trước khi bấm Lưu).
      final fresh = f.account(account?.id);
      if (!_accountAllowed(fresh)) {
        showToast(context, 'Khoản chi đi chợ tính bằng $_requiredCurrency — chọn một tài khoản $_requiredCurrency đang dùng', error: true);
        return;
      }
      account = fresh;
    }
    // Kiểm tra + dựng bản ghi dùng chung với Nhập nhanh (data/tx_write.dart).
    final input = TxnInput(
      type: type,
      amount: value,
      account: account,
      toAccount: toAccount,
      toAmountText: toAmount.text,
      category: category,
      at: at,
      note: note.text,
      location: location.text,
      latitude: latitude,
      longitude: longitude,
      eventId: eventId,
    );
    final transfer = checkTxn(f, input);
    if (!transfer.ok) {
      showToast(context, transfer.error!, error: true);
      return;
    }
    trace.mark(TxSaveStage.validated);
    setState(() => _saving = true);
    final id = widget.id ?? _presetId ?? _draftId;
    final live = widget.id == null ? Finance(store).transactions : const <Txn>[];
    // Trùng kiểu cũ (cùng loại, số tiền, tài khoản, danh mục, ghi chú trong 2 phút) hoặc — Map V2a — cùng số tiền, tài khoản và
    // NƠI trong 2 phút gần nhất. Chỉ hỏi, không tự xoá: có thể là hai lần mua thật.
    final duplicate =
        live
            .where(
              (t) =>
                  t.id != id &&
                  t.type == type &&
                  t.amount == value &&
                  t.accountId == account!.id &&
                  t.categoryId == (type == TxType.transfer ? null : category?.id) &&
                  t.toAccountId == (type == TxType.transfer ? toAccount?.id : null) &&
                  (t.note ?? '').trim() == note.text.trim() &&
                  t.occurredAt.difference(at).inSeconds.abs() <= 120,
            )
            .firstOrNull ??
        (widget.id == null && type != TxType.transfer
            ? recentDuplicate(
                live,
                amount: value,
                accountId: account!.id,
                location: location.text.trim(),
                lat: latitude,
                lng: longitude,
                at: at,
                now: DateTime.now(),
                excludeId: id,
                type: type,
              )
            : null);
    if (duplicate != null) {
      final choice = await showDialog<String>(
        context: context,
        builder: (c) => AlertDialog(
          title: const Text('Giao dịch có thể bị trùng'),
          content: const Text('Đã có giao dịch tương tự trong vòng 2 phút. Bạn vẫn muốn lưu?'),
          actions: [
            TextButton(onPressed: () => Navigator.pop(c), child: const Text('Huỷ')),
            TextButton(key: const ValueKey('dup-view'), onPressed: () => Navigator.pop(c, 'view'), child: const Text('Xem khoản vừa ghi')),
            FilledButton(
              style: FilledButton.styleFrom(minimumSize: const Size(64, 40)),
              onPressed: () => Navigator.pop(c, 'save'),
              child: const Text('Vẫn lưu'),
            ),
          ],
        ),
      );
      if (!mounted) return;
      if (choice == 'view') {
        // Mở khoản đã ghi; form này giữ nguyên bản nháp (chưa ghi gì).
        unawaited(
          Navigator.of(context).push(
            MaterialPageRoute<void>(
              builder: (_) => TransactionEditPage(id: duplicate.id, type: duplicate.type),
            ),
          ),
        );
        return;
      }
      if (choice != 'save') return;
    }
    trace.mark(TxSaveStage.duplicateChecked);
    // Ghi xuống máy NGAY (không mất dữ liệu) nhưng CHƯA báo cho các màn khác: báo sau khi màn này trượt ra xong,
    // để các màn phía sau (Trang chủ, Giao dịch, Thống kê…) không dựng lại / tính lại đúng lúc đang chạy hiệu ứng đóng.
    // Map V3: bản trước khi ghi (null = khoản mới) → nhắc ngân sách vùng chỉ khi CHÍNH lần lưu này vượt ngưỡng.
    final prevRec = store.get(E.transactions, id);
    final before = prevRec == null ? null : Map<String, dynamic>.from(prevRec);
    final saved = writeTxn(
      store,
      id,
      txnRecord(input, toAmount: transfer.value),
      onRollbackError: (e, st) => trace.error(e, st, during: 'rollback'),
    );
    trace.mark(TxSaveStage.written);

    // Ảnh đính kèm
    final recent = widget.id == null ? _recentUse : null;
    final attached = _afterWrite(trace, 'attachments', () {
      final existing = store
          .all(E.attachments)
          .map(Attachment.new)
          .where((a) => a.ownerType == AttachmentOwner.transaction && a.ownerId == saved['id'])
          .toList();
      for (final a in existing.where((a) => !photos.contains(a.fileId))) {
        store.remove(E.attachments, a.id, notify: false);
      }
      // Ảnh gợi ý chỉ được lưu vào máy / xếp hàng tải lên lúc này (đã xác nhận lưu giao dịch).
      final recentFid = recent?.bytes == null ? null : store.addFile(recent!.bytes!, 'image/jpeg', name: 'anh_gan_nhat.jpg');
      for (final (i, fid) in [...photos, ?recentFid].indexed) {
        if (existing.any((a) => a.fileId == fid)) continue;
        store.put(E.attachments, {'ownerType': 1, 'ownerId': saved['id'], 'fileId': fid, 'sortOrder': i}, notify: false);
      }
    });
    if (attached) {
      trace.mark(TxSaveStage.attachments);
    } else {
      showToast(context, 'Đã lưu giao dịch nhưng chưa đính kèm được ảnh — mở lại giao dịch để thêm', error: true);
    }

    _afterWrite(trace, 'remember', () {
      store.setMeta('lastAccountId', account!.id); // nhớ nguồn tiền vừa dùng
      // Ảnh gợi ý đọc được và giao dịch đã lưu → lần sau xếp ảnh này sau (theo tài khoản). OCR lỗi / gỡ ảnh → không đánh dấu.
      if (recent != null && photoOcr.containsKey(recent.key)) RecentPhotoPrefs.markUsed(store, ref.read(sessionProvider).userId, recent.assetId);
      // Đã lưu: kết quả quét còn đang chạy (nếu có) không được ghi vào giao dịch / form sau này.
      _ocrGen++;
      ocrBusy = false;
      if (widget.id == null && type == TxType.expense && TxEntry.mode(store) == TxEntryMode.last) TxEntry.remember(store, usedCamera: _usedScan);
    });
    // Vị trí chưa lấy xong lúc bấm Lưu → về sau thì gắn thêm vào giao dịch vừa lưu.
    if (widget.id == null && location.text.trim().isEmpty && _autoLocation != null && _autoLocAllowed) {
      _autoLocation!.then((r) {
        final cur = store.get(E.transactions, id);
        if (r == null || cur == null || cur['deletedAt'] != null || cur['location'] != null || store.meta('txAutoLocation') == 'off') return;
        store.put(E.transactions, {'id': id, 'location': r.address, 'latitude': r.latitude, 'longitude': r.longitude});
      });
    }
    final ruled =
        widget.id != null ||
        repeatFreq == 'NONE' ||
        _afterWrite(trace, 'recurring', () {
          // NV06: lưu ngày neo (ngày của kỳ đầu) để các kỳ sau không trôi sau tháng ngắn.
          final rrule = Recurrence.build(repeatFreq, monthDay: at.day) ?? 'FREQ=MONTHLY';
          final nextAt = Recurrence.nextOccurrence(rrule, at);
          final tpl = jsonEncode({
            'type': type,
            'amount': value,
            'currencyCode': account!.currencyCode,
            'accountId': account!.id,
            if (type == TxType.transfer && toAccount != null) 'toAccountId': toAccount!.id,
            if (type != TxType.transfer && category != null) 'categoryId': category!.id,
            if (note.text.trim().isNotEmpty) 'note': note.text.trim(),
            // Địa điểm của MẪU chỉ khi người dùng chủ động bật — vị trí tự lấy lúc tạo không thành địa điểm cố định của các kỳ sau.
            if (_locToTemplate && location.text.trim().isNotEmpty) 'location': location.text.trim(),
            if (_locToTemplate && location.text.trim().isNotEmpty && latitude != null) 'latitude': latitude,
            if (_locToTemplate && location.text.trim().isNotEmpty && longitude != null) 'longitude': longitude,
          });
          store.put(E.recurringRules, notify: false, {
            'id': _draftRuleId,
            'name': note.text.trim().isNotEmpty ? note.text.trim() : (category?.name ?? 'Giao dịch định kỳ'),
            'templateJson': tpl,
            'rRule': rrule,
            'nextRunAt': toIso8601WithOffset(nextAt),
            'isActive': true,
          });
        });
    if (!ruled) showToast(context, 'Đã lưu giao dịch nhưng chưa tạo được lịch lặp', error: true);
    unawaited(Haptic.lightImpact());
    // Finance mới (đọc theo phiên bản bảng hiện tại) — provider chưa được báo nên bản cũ chưa có giao dịch vừa lưu.
    final budgeted = _afterWrite(trace, 'budget', () {
      for (final w in Finance(store).budgetWarnings(Txn(saved))) {
        ref.read(notifierProvider).show('Cảnh báo định mức', w, inApp: false, kind: NotifyKind.finance);
        showToast(context, w, error: w.startsWith('Đã vượt'));
      }
    });
    if (budgeted) trace.mark(TxSaveStage.budget);
    _afterWrite(trace, 'regionBudget', () {
      for (final w in regionBudgetNoticesAfterSave(ref, Finance(store), before: before, after: saved)) {
        ref.read(notifierProvider).show('Ngân sách vùng', w, inApp: false, kind: NotifyKind.finance);
        showToast(context, w, error: w.startsWith('Đã dùng hết'));
      }
    });
    final now = DateTime.now();
    if (at.year != now.year || at.month != now.month) {
      showToast(context, 'Đã lưu giao dịch vào ngày ${Fmt.dateShort(at)}');
    }
    if (again && widget.id == null) {
      _presetId = null; // giao dịch tiếp theo là giao dịch thường (id mới, không ràng buộc kế hoạch)
      _requiredCurrency = null;
      _draftId = newId();
      _draftRuleId = newId();
      _commit(store, trace);
      ++_locationGeneration;
      _autoLocation = null;
      final backToCamera = _cameraFirst && _fromCamera;
      _ocrWriting = true;
      setState(() {
        amount.clear();
        toAmount.clear();
        note.clear();
        location.clear();
        latitude = null;
        longitude = null;
        _locSource = TxLocSource.none;
        _locToTemplate = false;
        _suggest = null;
        _setPlace(null);
        _locCleared = false;
        category = null;
        toAccount = null;
        eventId = null;
        repeatFreq = 'NONE';
        photos = [];
        removedAttachments = [];
        ocrCandidates = [];
        ocrSuggestedDate = null;
        photoOcr.clear();
        _imageSigs.clear();
        _ocrSum = null;
        _dirHint = null;
        _scanNotice = null;
        _autoCategory = null;
        _recentUse = null;
        _recentHidden = false;
        _recentRound++;
        _typeUser = widget.preset['typeChosen'] == true;
        _typeEdits = 0;
        _calcLeft = null;
        _calcOp = null;
        _expandedParentId = null;
        _typed = false;
        at = atDay(at);
        _initialDraft = _draft();
        _amountUser = false;
        _amountEdits = 0;
        _usedScan = false;
        _fromCamera = false;
        if (backToCamera) _camera = true;
      });
      _ocrWriting = false;
      if (backToCamera) {
        _amountFocus.unfocus();
        showToast(context, 'Đã lưu, chụp hoá đơn tiếp theo');
        return;
      }
      if (store.meta('txAutoLocation') != 'off' && _autoLocAllowed) _startAutoLocation(store);
      _amountFocus.requestFocus();
      _syncKeyboardCalc();
      showToast(context, 'Đã lưu, nhập giao dịch tiếp theo');
      return;
    }
    _closeSaved(store, trace);
  }

  /// Danh mục cha hay dùng nhất của loại hiện tại (đếm theo cả giao dịch của các danh mục con), tối đa [n].
  List<Category> _frequent(Finance f, int n) {
    final all = f.categories.where((c) => c.type == type).toList();
    final byId = {for (final c in all) c.id: c};
    final count = <String, int>{};
    for (final t in f.transactions) {
      if (t.type != type || t.categoryId == null) continue;
      final c = byId[t.categoryId!];
      final rootId = c?.parentId ?? t.categoryId!;
      count[rootId] = (count[rootId] ?? 0) + 1;
    }
    final roots = all.where((c) => c.parentId == null).toList();
    roots.sort((a, b) => (count[b.id] ?? 0).compareTo(count[a.id] ?? 0));
    final list = roots.take(n).toList();
    final activeRoot = category?.parentId != null ? byId[category!.parentId!] : category;
    if (activeRoot != null && list.isNotEmpty && !list.any((c) => c.id == activeRoot.id)) {
      list[list.length - 1] = activeRoot;
    }
    return list;
  }

  void _addAmount(double v) {
    Haptic.selectionClick();
    final cur = parseAmount(amount.text);
    _typed = false;
    _setAmount(cur + v);
  }

  /// Điền số tiền và đặt con trỏ ở cuối.
  void _setAmount(num v) {
    final t = amountText(v);
    amount.value = TextEditingValue(
      text: t,
      selection: TextSelection.collapsed(offset: t.length),
    );
  }

  List<Category> _frequentCached(Finance f, int n) {
    // Tính "hay dùng" một lần khi mở màn (theo loại / danh mục đang chọn / bảng danh mục); không tính lại khi bảng giao dịch đổi.
    final key = '$type|${category?.id}|${ref.read(storeProvider).versionKey(const [E.categories])}';
    if (key != _freqKey) {
      _freqKey = key;
      _freqCache = _frequent(f, n);
    }
    return _freqCache;
  }

  void _syncKeyboardCalc() {
    if (_amountFocus.hasFocus) {
      keyboardCalcNotifier.value = KeyboardCalcBar(onOp: _pressOp, onEval: _evalCalc, activeOp: _calcOp, canEval: _calcOp != null);
    } else if (keyboardCalcNotifier.value != null) {
      keyboardCalcNotifier.value = null;
    }
  }

  double _computeCalc(double left, String op, double right) => switch (op) {
    '+' => left + right,
    '-' => (left - right) < 0 ? 0 : (left - right),
    '×' => left * right,
    '÷' => right == 0 ? left : (left / right),
    _ => right,
  };

  void _pressOp(String op) {
    Haptic.selectionClick();
    final cur = parseAmount(amount.text);
    setState(() {
      if (_calcOp != null && _calcLeft != null && amount.text.trim().isNotEmpty) {
        if (_calcOp == '÷' && cur == 0) {
          showToast(context, 'Không thể chia cho 0', error: true);
          return;
        }
        _calcLeft = _computeCalc(_calcLeft!, _calcOp!, cur);
      } else if (_calcOp == null) {
        _calcLeft = cur;
      }
      _calcOp = op;
      amount.clear();
    });
    _syncKeyboardCalc();
  }

  void _evalCalc() {
    if (_calcOp == null || _calcLeft == null) return;
    Haptic.lightImpact();
    final cur = parseAmount(amount.text);
    if (_calcOp == '÷' && cur == 0) {
      showToast(context, 'Không thể chia cho 0', error: true);
      return;
    }
    final res = amount.text.trim().isEmpty ? _calcLeft! : _computeCalc(_calcLeft!, _calcOp!, cur);
    setState(() {
      amount.text = amountText(res);
      _calcLeft = null;
      _calcOp = null;
    });
    _syncKeyboardCalc();
  }

  /// Đổi loại giao dịch; danh mục không còn đúng loại thì bỏ.
  void _setType(int v) {
    type = v;
    if (category != null && category!.type != type) {
      category = null;
      _expandedParentId = null;
    }
    if (_autoCategory != null && _autoCategory!.type != type) _autoCategory = null;
  }

  bool get _categoryIsUser => category != null && category != _autoCategory;

  /// Dừng lượt đọc ảnh đang chạy (kết quả về sau bị bỏ) để nhập tay / lưu ngay.
  void _stopScan() {
    _ocrGen++;
    setState(() => ocrBusy = false);
  }

  /// Điền ngày giờ / ghi chú / danh mục / loại thu-chi từ chứng từ vừa quét. Trả về mô tả ngắn các mục đã điền.
  /// Giao dịch cũ: chỉ hiện gợi ý (ngày trên ảnh, chiều tiền), không tự sửa gì.
  List<String> _applyReceipt(OcrResult r, Finance f, {required bool explicit, required int dateEditsAtStart, required int typeEditsAtStart}) {
    final done = <String>[];
    final isNew = widget.id == null;
    _dirHint = null;

    // Chiều tiền → loại Thu / Chi (đối xứng). Chỉ tự đổi khi: giao dịch mới, loại đang là mặc định (người dùng chưa chọn,
    // chưa đổi trong lúc quét), danh mục không do người dùng chọn, không phải hoàn tiền / nạp-rút ví. Còn lại: gợi ý một chạm.
    if (type != TxType.transfer) {
      final want = switch (r.direction) {
        MoneyDirection.inflow => TxType.income,
        MoneyDirection.outflow => TxType.expense,
        MoneyDirection.unknown => null,
      };
      final special = r.warnings.contains(ReceiptWarning.refund) || r.warnings.contains(ReceiptWarning.walletMove);
      final label = want == TxType.income ? 'Ảnh cho thấy tiền vào' : 'Ảnh cho thấy tiền ra';
      if (want != null && want != type) {
        final canSwitch = isNew && !_typeUser && _typeEdits == typeEditsAtStart && !special && !_categoryIsUser;
        if (canSwitch) {
          _setType(want);
          done.add(want == TxType.income ? 'khoản thu' : 'khoản chi');
          _dirHint = (text: label, suggest: null);
        } else {
          _dirHint = (text: special ? '$label (có vẻ là hoàn tiền / nạp-rút ví)' : label, suggest: want);
        }
      } else if (want == null && (r.kind == ReceiptKind.bankTransfer || r.kind == ReceiptKind.eWallet || special)) {
        _dirHint = (
          text: r.warnings.contains(ReceiptWarning.directionConflict)
              ? 'Dấu số tiền và nhãn trên ảnh mâu thuẫn — kiểm tra Thu hay Chi'
              : special
              ? 'Có vẻ là hoàn tiền / nạp-rút ví — chọn loại phù hợp'
              : 'Chưa xác định thu hay chi',
          suggest: null,
        );
      }
    }
    // Ngày giờ trên chứng từ. Ngày đã chọn chủ động (từ lịch / giao dịch cũ / người dùng tự đổi) → chỉ gợi ý "Ngày trên ảnh".
    final d = r.date;
    if (d != null) {
      final detected = r.hasTime ? d : DateTime(d.year, d.month, d.day, at.hour, at.minute);
      ocrSuggestedDate = detected;
      _ocrDateHasTime = r.hasTime;
      if (isNew && scanSetsDate(userChose: _dateUser, editedDuringScan: _dateEdits != dateEditsAtStart)) {
        at = detected;
        done.add(r.hasTime ? Fmt.dateTime(at) : Fmt.dateShort(at));
      }
    }
    if (!isNew) return done;
    // Ghi chú: nội dung chuyển khoản, hoặc tên cửa hàng / người nhận (tắt được trong Cài đặt)
    if (note.text.trim().isEmpty && TxEntry.scanFillsNote(ref.read(storeProvider))) {
      final transfer = r.kind == ReceiptKind.bankTransfer || r.kind == ReceiptKind.eWallet;
      final text = r.note ?? (r.merchant == null ? null : (transfer ? (r.isIncome ? 'Từ ${r.merchant}' : 'Chuyển cho ${r.merchant}') : r.merchant));
      if (text != null && text.trim().isNotEmpty) {
        note.text = text.trim();
        done.add('ghi chú');
      }
    }
    // Danh mục gợi ý (khớp tên không dấu với danh mục của người dùng, đúng loại thu/chi). Không tạo danh mục mới.
    final hint = r.categoryHint;
    if (category == null && hint != null && type != TxType.transfer) {
      final key = ReceiptReader.fold(hint);
      final matches = f.categories.where((c) => c.type == type && ReceiptReader.fold(c.name) == key).toList();
      if (matches.length == 1) {
        category = matches.first;
        _autoCategory = category;
        _expandedParentId = category!.parentId;
        done.add(category!.name);
      }
    }
    return done;
  }

  /// Chữ ký nhanh của nội dung ảnh (độ dài + mẫu byte rải đều) — đủ nhận ra cùng một tệp ảnh, không đọc cả tệp lớn vào băm.
  Future<String?> _imageSig(String path) async {
    try {
      final file = File(path);
      final len = await file.length();
      if (len == 0) return null;
      if (len <= 16384) {
        var h = 0x811c9dc5;
        for (final b in await file.readAsBytes()) {
          h = ((h ^ b) * 0x01000193) & 0xffffffff;
        }
        return '$len:$h';
      }
      final raf = await file.open();
      try {
        var h = 0x811c9dc5;
        for (var k = 0; k < 8; k++) {
          await raf.setPosition((len > 2048 ? len - 2048 : 0) * k ~/ 7);
          final chunk = await raf.read(2048);
          for (final b in chunk) {
            h = ((h ^ b) * 0x01000193) & 0xffffffff;
          }
        }
        return '$len:$h';
      } finally {
        await raf.close();
      }
    } catch (_) {
      return null;
    }
  }

  /// Gợi ý số tiền từ mọi ảnh đang có; ≥ 2 ảnh có số tiền khác nhau → thêm gợi ý "Gộp" (chỉ khi người dùng chạm).
  void _rebuildCandidates() {
    final bests = [
      for (final r in photoOcr.values)
        if (r.bestAmount != null) r.bestAmount!,
    ];
    ocrCandidates = {...bests, for (final r in photoOcr.values) ...r.candidates}.take(8).toList();
    _ocrSum = bests.toSet().length > 1 ? bests.fold<double>(0, (s, v) => s + v) : null;
    if (photoOcr.isEmpty) {
      ocrSuggestedDate = null;
      _dirHint = null;
      _scanNotice = null;
    }
  }

  /// Ảnh có nhiều giao dịch đầy đủ → người dùng chọn một (không tự cộng, không tạo hàng loạt).
  Future<OcrResult?> _pickDocument(List<OcrResult> docs) {
    final f = ref.read(financeProvider);
    return showModalBottomSheet<OcrResult>(
      context: context,
      showDragHandle: true,
      isScrollControlled: true,
      sheetAnimationStyle: kSheetAnim,
      builder: (ctx) {
        final scheme = Theme.of(ctx).colorScheme;
        return SafeArea(
          child: ConstrainedBox(
            constraints: BoxConstraints(maxHeight: MediaQuery.sizeOf(ctx).height * 0.75),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Padding(
                  padding: const EdgeInsets.fromLTRB(20, 0, 20, 4),
                  child: Text('Ảnh có ${docs.length} giao dịch', style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w800)),
                ),
                Padding(
                  padding: const EdgeInsets.fromLTRB(20, 0, 20, 8),
                  child: Text('Chọn giao dịch muốn nhập', style: TextStyle(color: scheme.onSurfaceVariant)),
                ),
                Flexible(
                  child: ListView(
                    shrinkWrap: true,
                    padding: const EdgeInsets.fromLTRB(12, 0, 12, 12),
                    children: [
                      for (final d in docs)
                        Card(
                          margin: const EdgeInsets.symmetric(vertical: 4),
                          child: ListTile(
                            leading: Icon(
                              d.direction == MoneyDirection.inflow
                                  ? Icons.south_west_rounded
                                  : d.direction == MoneyDirection.outflow
                                  ? Icons.north_east_rounded
                                  : Icons.help_outline_rounded,
                              color: d.direction == MoneyDirection.inflow
                                  ? AppColors.income
                                  : d.direction == MoneyDirection.outflow
                                  ? AppColors.expense
                                  : scheme.onSurfaceVariant,
                              semanticLabel: d.direction == MoneyDirection.inflow
                                  ? 'Tiền vào'
                                  : d.direction == MoneyDirection.outflow
                                  ? 'Tiền ra'
                                  : 'Chưa rõ thu hay chi',
                            ),
                            title: Text(
                              '${d.direction == MoneyDirection.inflow
                                  ? '+'
                                  : d.direction == MoneyDirection.outflow
                                  ? '−'
                                  : ''}${f.money(d.bestAmount!, d.currency ?? account?.currencyCode)}',
                              style: const TextStyle(fontWeight: FontWeight.w800),
                            ),
                            subtitle: Text(
                              [
                                if (d.date != null) d.hasTime ? Fmt.dateTime(d.date!) : Fmt.dateShort(d.date!),
                                if ((d.note ?? d.merchant) != null) (d.note ?? d.merchant)!,
                              ].join(' · '),
                              maxLines: 2,
                              overflow: TextOverflow.ellipsis,
                            ),
                            onTap: () => Navigator.pop(ctx, d),
                          ),
                        ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        );
      },
    );
  }

  /// Cảnh báo có thể trùng (không chặn lưu): cùng mã giao dịch trong ghi chú (mạnh), hoặc cùng loại + số tiền + ngày (yếu).
  String? _duplicateHint(OcrResult r, Finance f) {
    final amt = parseAmount(amount.text);
    final ref = r.reference;
    for (final t in f.transactions) {
      if (t.id == widget.id) continue;
      if (ref != null && ref.length >= 6 && (t.note ?? '').contains(ref))
        return 'Đã có giao dịch mang mã $ref (${Fmt.dateShort(t.occurredAt)}) — kiểm tra trùng';
    }
    if (amt <= 0) return null;
    for (final t in f.transactions) {
      if (t.id == widget.id || t.type != type || t.amount != amt) continue;
      final o = t.occurredAt;
      if (o.year == at.year && o.month == at.month && o.day == at.day) {
        return 'Có thể trùng: đã có ${f.money(t.amount, account?.currencyCode)} ngày ${Fmt.dateShort(o)}${(t.note ?? '').isEmpty ? '' : ' (${t.note})'}';
      }
    }
    return null;
  }

  /// Quét số tiền / thông tin từ ảnh. [explicit] = người dùng chủ động quét (nút Quét ảnh / chụp từ máy ảnh).
  /// Chỉ điền vào chỗ người dùng chưa tự sửa trong lúc quét; kết quả của lượt cũ (sau khi lưu / quét lượt mới / dừng) bị bỏ.
  /// Không quét lại ảnh cũ, không cộng tiền giữa các ảnh; ảnh trùng nội dung không quét / đính kèm lần hai.
  Future<void> _scanPhotos(List<String> ids, List<String> paths, {bool explicit = false}) async {
    if (paths.isEmpty) return;
    if (!OcrService.isSupported) {
      if (explicit && mounted) showToast(context, 'Quét số từ ảnh hỗ trợ trên Android / iOS');
      return;
    }
    final gen = ++_ocrGen;
    final editsAtStart = _amountEdits, dateAtStart = _dateEdits, typeAtStart = _typeEdits;
    bool stale() => !mounted || gen != _ocrGen;
    _usedScan = true;
    setState(() => ocrBusy = true);
    try {
      final results = <(String, OcrResult)>[];
      OcrResult? lastRes;
      var dupes = 0;
      for (var i = 0; i < paths.length; i++) {
        final id = i < ids.length ? ids[i] : null;
        final sig = await _imageSig(paths[i]);
        if (stale()) return;
        if (sig != null && _imageSigs.containsKey(sig)) {
          dupes++;
          if (id != null) {
            final at = photos.lastIndexOf(id);
            if (at >= 0) setState(() => photos = [...photos]..removeAt(at)); // không đính kèm trùng (chỉ gỡ bản vừa thêm)
          }
          continue;
        }
        final res = await OcrService.scanImagePath(paths[i]);
        if (stale()) return;
        lastRes = res;
        if (id != null && !photos.contains(id)) continue; // ảnh đã bị gỡ trong lúc quét
        final key = id ?? 'tmp:${paths[i]}';
        if (sig != null) _imageSigs[sig] = key;
        if (res != null && (res.bestAmount != null || res.documents.isNotEmpty || res.candidates.isNotEmpty || res.date != null)) {
          results.add((key, res));
        }
      }
      if (stale()) return;
      setState(() => ocrBusy = false);

      if (results.isEmpty) {
        if (dupes > 0) {
          showToast(context, 'Ảnh này đã quét rồi');
        } else if (explicit) {
          final msg = (lastRes == null || lastRes.rawText.trim().isEmpty)
              ? 'Không nhận diện được chữ/số trong ảnh'
              : 'Chưa đọc được số tiền — nhập tay hoặc chụp lại';
          showToast(context, msg, error: true);
        }
        return;
      }

      // Một ảnh có nhiều giao dịch → chọn một
      if (results.length == 1 && results.first.$2.documents.length > 1) {
        final pick = await _pickDocument(results.first.$2.documents);
        if (stale()) return;
        if (pick == null) {
          setState(() {
            photoOcr[results.first.$1] = results.first.$2;
            _rebuildCandidates();
            ocrCandidates = {for (final d in results.first.$2.documents) d.bestAmount!, ...ocrCandidates}.toList();
            _scanNotice = 'Chưa chọn giao dịch — chạm số tiền gợi ý hoặc nhập tay';
          });
          return;
        }
        results[0] = (results.first.$1, pick);
      }
      for (final (k, r) in results) {
        photoOcr[k] = r;
      }

      // Nhiều ảnh trong một lượt: cùng số tiền (hoá đơn + biên lai của một khoản) → dùng số đó; khác nhau → không tự điền.
      final withAmount = [
        for (final (_, r) in results)
          if (r.bestAmount != null) r,
      ];
      final distinct = {for (final r in withAmount) r.bestAmount};
      final OcrResult? r = results.length == 1 ? results.first.$2 : (distinct.length == 1 ? withAmount.first : null);
      final f = ref.read(financeProvider);
      final accCur = account?.currencyCode ?? 'VND';
      final foreign = r?.currency != null && r!.currency != accCur;
      final fill =
          r != null &&
          r.autoFill &&
          !foreign &&
          widget.id == null &&
          scanFillsAmount(current: parseAmount(amount.text), editedDuringScan: _amountEdits != editsAtStart, explicit: explicit, userSet: _amountUser);
      final extras = <String>[];
      setState(() {
        _rebuildCandidates();
        if (fill) _writeAmountFromScan(r.bestAmount!);
        if (r != null) extras.addAll(_applyReceipt(r, f, explicit: explicit, dateEditsAtStart: dateAtStart, typeEditsAtStart: typeAtStart));
        final w = r?.warnings ?? const <ReceiptWarning>{};
        _scanNotice = [
          if (w.contains(ReceiptWarning.failed)) 'Ảnh cho thấy giao dịch không thành công — kiểm tra trước khi lưu',
          if (w.contains(ReceiptWarning.pending)) 'Giao dịch trên ảnh đang xử lý — kiểm tra trước khi lưu',
          if (w.contains(ReceiptWarning.unpaid)) 'Ảnh là yêu cầu thanh toán / chưa thanh toán — chưa điền số tiền',
          if (w.contains(ReceiptWarning.wordsMismatch)) 'Số tiền bằng chữ không khớp số — chọn số đúng',
          if (foreign) 'Ảnh ghi ${r.bestAmount} ${r.currency}, tài khoản dùng $accCur — nhập số đã quy đổi',
          if (r != null && r.bestAmount == null && ocrCandidates.isNotEmpty) 'Có nhiều số tiền trên ảnh — chạm chọn số đúng',
          if (r == null && distinct.length > 1) '${withAmount.length} ảnh có số tiền khác nhau — chọn một, hoặc chạm "Gộp" nếu là cùng một khoản',
          if (r != null && r.incomplete > 0) 'Ảnh có thêm ${r.incomplete} giao dịch bị cắt — đã bỏ qua',
          if (r != null) ?_duplicateHint(r, f),
        ].join('\n');
        if (_scanNotice!.isEmpty) _scanNotice = null;
      });
      final money = r?.bestAmount == null ? null : f.money(r!.bestAmount!, r.currency ?? account?.currencyCode);
      showToast(
        context,
        fill
            ? ['Đã đọc $money', ...extras].join(' · ')
            : money != null
            ? 'Đọc được $money — chạm gợi ý để dùng'
            : _scanNotice?.split('\n').first ?? 'Đã đọc ảnh — chạm gợi ý để dùng',
      );
    } catch (e) {
      if (!stale()) {
        setState(() => ocrBusy = false);
        showToast(context, 'Không đọc được ảnh — nhập tay hoặc thử ảnh khác', error: true);
      }
    }
  }

  /// "Dùng ảnh này" trên thẻ ảnh gần nhất: quét bằng đúng pipeline của máy ảnh / thư viện; không tự tạo giao dịch.
  Future<void> _useRecentPhoto(String path, RecentPhotoCandidate c) async {
    if (_recentUse != null) {
      discardCapturedFile(path);
      return;
    }
    Uint8List? bytes;
    if (TxEntry.attachScans(ref.read(storeProvider))) {
      try {
        bytes = await File(path).readAsBytes();
      } catch (_) {
        discardCapturedFile(path);
        if (mounted) showToast(context, const RecentPhotoError('failed').message, error: true);
        return;
      }
    }
    if (!mounted) {
      discardCapturedFile(path);
      return;
    }
    final key = 'tmp:$path';
    setState(() {
      _recentUse = (assetId: c.meta.id, key: key, bytes: bytes, used: c.used);
      _recentHidden = true;
    });
    await _scanPhotos(const [], [path], explicit: true).whenComplete(() => discardCapturedFile(path));
    // Ảnh đã từng dùng cho giao dịch đã lưu: chỉ nhắc nhẹ, không cấm (có thể là giao dịch hợp lệ khác).
    if (mounted && c.used && _recentUse?.key == key) {
      setState(() => _scanNotice = [?_scanNotice, 'Ảnh này đã dùng cho một giao dịch trước — kiểm tra kẻo trùng'].join('\n'));
    }
  }

  /// Gỡ ảnh gợi ý đã chọn: bỏ gợi ý quét của ảnh đó, KHÔNG đổi số tiền đã có trong form; hiện lại thẻ gợi ý.
  void _removeRecentPhoto() {
    final u = _recentUse;
    if (u == null) return;
    setState(() {
      photoOcr.remove(u.key);
      _imageSigs.removeWhere((_, v) => v == u.key);
      _rebuildCandidates();
      _recentUse = null;
      _recentHidden = false;
      _recentRound++;
    });
  }

  Future<void> _pickRecentGallery() async {
    final keep = TxEntry.attachScans(ref.read(storeProvider));
    final paths = <String>[];
    final ids = await pickGalleryPhotos(context, ref, multiple: false, outPaths: paths, keep: keep);
    if (!mounted || paths.isEmpty) return;
    setState(() {
      photos = [...photos, ...ids];
      _recentHidden = true;
    });
    await _scanPhotos(ids, paths, explicit: true);
  }

  Widget _recentPhotoSlot() {
    final store = ref.read(storeProvider);
    final u = _recentUse;
    if (u != null) return _RecentPhotoChosen(bytes: u.bytes, onRemove: ocrBusy ? null : _removeRecentPhoto);
    if (widget.id != null || _recentHidden || kIsWeb || !OcrService.isSupported || !RecentPhotoPrefs.enabled(store)) return const SizedBox.shrink();
    final uid = ref.watch(sessionProvider.select((s) => s.userId));
    return RecentPhotoCard(
      key: ValueKey('recent-$_recentRound'),
      userId: uid,
      used: RecentPhotoPrefs.used(store, uid),
      onUse: _useRecentPhoto,
      onPickOther: () {
        setState(() => _recentHidden = true);
        _pickAndScanReceipt();
      },
      onPickGallery: _pickRecentGallery,
      onDismiss: () => setState(() => _recentHidden = true),
    );
  }

  Future<void> _addPhotos() async {
    final paths = <String>[];
    final ids = await pickPhotos(context, ref, outPaths: paths);
    if (!mounted || ids.isEmpty) return;
    setState(() => photos = [...photos, ...ids]);
    if (paths.isNotEmpty) unawaited(_scanPhotos(ids, paths));
  }

  /// Gỡ ảnh: bỏ gợi ý của ảnh đó; KHÔNG đổi số tiền đã có trong form.
  void _removePhoto(String id) {
    setState(() {
      photos = photos.where((p) => p != id).toList();
      photoOcr.remove(id);
      _imageSigs.removeWhere((_, v) => v == id);
      _rebuildCandidates();
    });
  }

  Future<void> _pickAndScanReceipt() async {
    final paths = <String>[];
    final ids = await pickPhotos(context, ref, multiple: true, outPaths: paths, keep: TxEntry.attachScans(ref.read(storeProvider)));
    if (!mounted || paths.isEmpty) return;
    setState(() => photos = [...photos, ...ids]);
    await _scanPhotos(ids, paths, explicit: true);
  }

  @override
  Widget build(BuildContext context) => AnimatedSwitcher(
    duration: const Duration(milliseconds: 280),
    switchInCurve: Curves.easeOutCubic,
    switchOutCurve: Curves.easeInCubic,
    child: _camera ? KeyedSubtree(key: const ValueKey('camera'), child: _cameraView()) : KeyedSubtree(key: const ValueKey('form'), child: _form(context)),
  );

  Widget _form(BuildContext context) {
    // Chỉ theo dõi các bảng màn này hiển thị (danh mục, tài khoản, tiền tệ, cài đặt). KHÔNG theo dõi bảng giao dịch:
    // lúc bấm Lưu, màn đang đóng không phải dựng lại / quét lại hàng nghìn giao dịch.
    ref.watchTables(const [E.appSettings, E.currencies, E.accounts, E.categories]);
    final speech = ref.watch(speechEngineProvider), who = ref.watch(sessionProvider);
    final (voiceForm, micHint) = ref.watch(
      storeProvider.select((s) => (quickPrefsOf(s).voiceForm, widget.id == null && voiceEnabled(s, who, speech) && quickEntryRepoOf(ref).micHint)),
    );
    final linkedRec = ref.read(storeProvider).get(E.transactions, widget.id);
    if (linkedRec != null && isJarLinked(ref.read(storeProvider), Txn(linkedRec))) return JarLinkedTxnPage(txn: Txn(linkedRec));
    final f = ref.read(financeProvider);
    final scheme = Theme.of(context).colorScheme;
    final color = txColor(type);
    final event = ref.watchTables(const [E.events]).get(E.events, eventId);
    final symbol = f.currency(account?.currencyCode ?? 'VND')?.symbol ?? '₫';
    final wholeOnly = (f.currency(account?.currencyCode ?? 'VND')?.decimals ?? 0) == 0;
    final today = dateOnly(DateTime.now());
    final hue = type == TxType.expense ? -16.0 : 20.0; // đỏ ngả hồng, xanh ngả ngọc
    final typeName = switch (type) {
      TxType.income => 'khoản thu',
      TxType.transfer => 'chuyển khoản',
      _ => 'khoản chi',
    };

    Widget section(String title, Widget child, {Widget? trailing}) => Padding(
      padding: const EdgeInsets.only(top: 18),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(title, style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 15)),
              ),
              ?trailing,
            ],
          ),
          const SizedBox(height: 10),
          child,
        ],
      ),
    );

    return PopScope(
      canPop: _allowExit,
      onPopInvokedWithResult: (didPop, result) async {
        if (didPop || _saving || _exitConfirming) return;
        _exitConfirming = true;
        try {
          if (_draft() != _initialDraft && !await confirm(context, 'Bỏ thay đổi?', message: 'Giao dịch chưa được lưu.', ok: 'Bỏ thay đổi', danger: true))
            return;
          if (!mounted) return;
          setState(() => _allowExit = true);
          await WidgetsBinding.instance.endOfFrame;
          if (mounted) Navigator.of(context).maybePop();
        } finally {
          _exitConfirming = false;
        }
      },
      child: Scaffold(
        appBar: AppBar(
          title: Text(widget.id == null ? 'Thêm giao dịch' : 'Sửa giao dịch'),
          actions: [
            if (widget.id != null)
              IconButton(
                tooltip: 'Xoá',
                icon: const Icon(Icons.delete_outline_rounded, color: AppColors.expense),
                onPressed: _saving
                    ? null
                    : () async {
                        if (await confirm(context, 'Xoá giao dịch này?', danger: true, ok: 'Xoá')) {
                          ref.read(storeProvider).remove(E.transactions, widget.id!);
                          if (context.mounted) {
                            setState(() => _allowExit = true);
                            await WidgetsBinding.instance.endOfFrame;
                            if (context.mounted) Navigator.of(context).maybePop();
                          }
                        }
                      },
              ),
          ],
        ),
        // Nút lưu cố định dưới cùng, màu theo loại giao dịch (tự nổi lên trên bàn phím)
        bottomNavigationBar: KeyboardAvoidBottomBar(
          minimum: const EdgeInsets.fromLTRB(16, 8, 16, 12),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (widget.id == null) TextButton(onPressed: _saving ? null : () => _save(again: true), child: const Text('Lưu và thêm tiếp')),
              Pressable(
                onTap: _saving ? null : () => _save(),
                child: AnimatedContainer(
                  duration: const Duration(milliseconds: 300),
                  height: 56,
                  decoration: BoxDecoration(
                    borderRadius: BorderRadius.circular(20),
                    gradient: LinearGradient(
                      colors: [
                        heroOf(color),
                        accentOf(heroOf(color), hue: hue),
                      ],
                    ),
                    boxShadow: [BoxShadow(color: color.withValues(alpha: 0.35), blurRadius: 16, offset: const Offset(0, 6))],
                  ),
                  alignment: Alignment.center,
                  padding: const EdgeInsets.symmetric(horizontal: 16),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      const Icon(Icons.check_rounded, color: Colors.white),
                      const SizedBox(width: 8),
                      Flexible(
                        child: ValueListenableBuilder<TextEditingValue>(
                          valueListenable: amount,
                          builder: (_, v, _) {
                            final value = parseAmount(v.text);
                            return Text(
                              value > 0 ? 'Lưu $typeName · ${f.money(value, account?.currencyCode)}' : 'Lưu $typeName',
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(color: Colors.white, fontWeight: FontWeight.w800, fontSize: 16),
                            );
                          },
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ],
          ),
        ),
        // SingleChildScrollView (không phải ListView): các khối không bị huỷ khi cuộn khuất → cuộn lại không dựng lại,
        // ô số tiền không tự bật bàn phím lần nữa, lưới danh mục không chạy lại hiệu ứng.
        body: SingleChildScrollView(
          keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
          padding: const EdgeInsets.fromLTRB(16, 4, 16, 24),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              _recentPhotoSlot(),
              _TypeSwitch(
                value: type,
                onChanged: (v) => setState(() {
                  _typeUser = true;
                  _typeEdits++;
                  _setType(v);
                }),
              ),
              const SizedBox(height: 10),
              // Thẻ số tiền
              AnimatedContainer(
                duration: const Duration(milliseconds: 350),
                curve: Curves.easeOutCubic,
                padding: const EdgeInsets.fromLTRB(18, 14, 18, 14),
                decoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(AppRadius.lg),
                  gradient: LinearGradient(
                    begin: Alignment.topLeft,
                    end: Alignment.bottomRight,
                    colors: [
                      heroOf(color),
                      accentOf(heroOf(color), hue: hue),
                    ],
                  ),
                  boxShadow: [BoxShadow(color: color.withValues(alpha: 0.3), blurRadius: 20, offset: const Offset(0, 8))],
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Expanded(
                          child: Row(
                            children: [
                              Flexible(
                                child: Text(
                                  'Số tiền $typeName',
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: TextStyle(color: Colors.white.withValues(alpha: 0.8), fontSize: 13),
                                ),
                              ),
                              if (_calcOp != null && _calcLeft != null) ...[
                                const SizedBox(width: 8),
                                Container(
                                  padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
                                  decoration: BoxDecoration(color: Colors.black.withValues(alpha: 0.2), borderRadius: BorderRadius.circular(10)),
                                  child: Text(
                                    '${f.money(_calcLeft!, account?.currencyCode)} $_calcOp',
                                    style: const TextStyle(color: Colors.white, fontSize: 12, fontWeight: FontWeight.w700),
                                  ),
                                ),
                              ],
                            ],
                          ),
                        ),
                        if (OcrService.isSupported)
                          Pressable(
                            onTap: ocrBusy ? _stopScan : _pickAndScanReceipt,
                            child: Container(
                              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
                              decoration: BoxDecoration(color: Colors.white.withValues(alpha: 0.2), borderRadius: BorderRadius.circular(14)),
                              child: Row(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  if (ocrBusy)
                                    const SizedBox(width: 13, height: 13, child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white))
                                  else
                                    const Icon(Icons.document_scanner_rounded, size: 14, color: Colors.white),
                                  const SizedBox(width: 5),
                                  Text(
                                    ocrBusy ? 'Đang đọc · Dừng' : 'Quét ảnh',
                                    style: const TextStyle(color: Colors.white, fontSize: 12, fontWeight: FontWeight.w700),
                                  ),
                                ],
                              ),
                            ),
                          ),
                      ],
                    ),
                    Row(
                      crossAxisAlignment: CrossAxisAlignment.baseline,
                      textBaseline: TextBaseline.alphabetic,
                      children: [
                        Expanded(
                          child: TextField(
                            controller: amount,
                            focusNode: _amountFocus,
                            autofocus: widget.id == null && !_cameraFirst && widget.preset['scan'] != true,
                            keyboardType: const TextInputType.numberWithOptions(decimal: true),
                            inputFormatters: const [ThousandsInputFormatter()],
                            onChanged: (_) => _typed = true, // không setState: chỉ các phần nghe [amount] dựng lại
                            cursorColor: Colors.white,
                            style: const TextStyle(fontSize: 38, fontWeight: FontWeight.w900, color: Colors.white, letterSpacing: -0.5),
                            decoration: InputDecoration(
                              hintText: '0',
                              hintStyle: TextStyle(color: Colors.white.withValues(alpha: 0.4), fontSize: 38, fontWeight: FontWeight.w900),
                              filled: false,
                              border: InputBorder.none,
                              enabledBorder: InputBorder.none,
                              focusedBorder: InputBorder.none,
                              contentPadding: EdgeInsets.zero,
                              isDense: true,
                            ),
                          ),
                        ),
                        Text(
                          symbol,
                          style: TextStyle(color: Colors.white.withValues(alpha: 0.85), fontSize: 24, fontWeight: FontWeight.w700),
                        ),
                        if (voiceForm) FormMicButton(voice: _voiceOf()),
                      ],
                    ),
                    const SizedBox(height: 10),
                    // Hàng chip: gõ tay số nhỏ → gợi ý thêm số 0 (25 → 25.000…); còn lại → chip cộng nhanh. Chỉ phần này nghe [amount].
                    ValueListenableBuilder<TextEditingValue>(
                      valueListenable: amount,
                      builder: (_, v, _) {
                        final value = parseAmount(v.text);
                        final hints = wholeOnly && _typed && _calcOp == null ? zeroSuggestions(value) : const <double>[];
                        return SizedBox(
                          height: 32,
                          child: AnimatedSwitcher(
                            duration: const Duration(milliseconds: 200),
                            switchInCurve: Curves.easeOutCubic,
                            switchOutCurve: Curves.easeInCubic,
                            transitionBuilder: (c, a) => FadeTransition(
                              opacity: a,
                              child: SlideTransition(
                                position: Tween(begin: const Offset(0, 0.25), end: Offset.zero).animate(a),
                                child: c,
                              ),
                            ),
                            layoutBuilder: (cur, prev) => Stack(alignment: Alignment.centerLeft, children: [...prev, ?cur]),
                            child: ListView(
                              key: ValueKey(hints.isEmpty ? 'quick' : 'hints'),
                              scrollDirection: Axis.horizontal,
                              children: [
                                if (hints.isNotEmpty)
                                  for (final h in hints)
                                    Padding(
                                      padding: const EdgeInsets.only(right: 6),
                                      child: Pressable(
                                        onTap: () {
                                          Haptic.selectionClick();
                                          _typed = false;
                                          _setAmount(h);
                                        },
                                        child: Container(
                                          padding: const EdgeInsets.symmetric(horizontal: 12),
                                          alignment: Alignment.center,
                                          decoration: BoxDecoration(
                                            color: Colors.white.withValues(alpha: 0.26),
                                            borderRadius: BorderRadius.circular(16),
                                            border: Border.all(color: Colors.white.withValues(alpha: 0.35)),
                                          ),
                                          child: Text(
                                            amountText(h),
                                            style: const TextStyle(color: Colors.white, fontWeight: FontWeight.w800, fontSize: 13),
                                          ),
                                        ),
                                      ),
                                    )
                                else
                                  for (final v in const [10000.0, 50000.0, 100000.0, 200000.0, 500000.0])
                                    Padding(
                                      padding: const EdgeInsets.only(right: 6),
                                      child: Pressable(
                                        onTap: () => _addAmount(v),
                                        child: Container(
                                          padding: const EdgeInsets.symmetric(horizontal: 12),
                                          alignment: Alignment.center,
                                          decoration: BoxDecoration(color: Colors.white.withValues(alpha: 0.18), borderRadius: BorderRadius.circular(16)),
                                          child: Text(
                                            '+${Fmt.compact(v)}',
                                            style: const TextStyle(color: Colors.white, fontWeight: FontWeight.w700, fontSize: 13),
                                          ),
                                        ),
                                      ),
                                    ),
                                if (value > 0 || _calcOp != null)
                                  Pressable(
                                    onTap: () {
                                      setState(() {
                                        amount.clear();
                                        _calcLeft = null;
                                        _calcOp = null;
                                      });
                                      _syncKeyboardCalc();
                                    },
                                    child: Container(
                                      padding: const EdgeInsets.symmetric(horizontal: 10),
                                      alignment: Alignment.center,
                                      decoration: BoxDecoration(color: Colors.black.withValues(alpha: 0.15), borderRadius: BorderRadius.circular(16)),
                                      child: const Icon(Icons.backspace_rounded, color: Colors.white, size: 16),
                                    ),
                                  ),
                              ],
                            ),
                          ),
                        );
                      },
                    ),
                  ],
                ),
              ),
              if (voiceForm) FormVoicePanel(voice: _voiceOf()),
              if (micHint) MicHintCard(onYes: () => _answerMicHint(true), onLater: () => _answerMicHint(false)),
              const SizedBox(height: 12),
              if (_dirHint != null || _scanNotice != null) ...[
                _ScanHints(
                  dirText: _dirHint?.text,
                  suggestLabel: _dirHint?.suggest == null ? null : (_dirHint!.suggest == TxType.income ? 'Đổi sang Thu' : 'Đổi sang Chi'),
                  onSuggest: () => setState(() {
                    _typeUser = true;
                    _typeEdits++;
                    _setType(_dirHint!.suggest!);
                    _dirHint = (text: _dirHint!.text, suggest: null);
                  }),
                  notice: _scanNotice,
                ),
                const SizedBox(height: 8),
              ],
              if (ocrCandidates.isNotEmpty || ocrSuggestedDate != null) ...[
                Text(
                  'Thông tin đọc được từ ảnh (chạm để chọn):',
                  style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700, color: scheme.primary),
                ),
                const SizedBox(height: 6),
                ValueListenableBuilder<TextEditingValue>(
                  valueListenable: amount,
                  builder: (_, cur, _) => Wrap(
                    spacing: 8,
                    runSpacing: 6,
                    children: [
                      for (final v in ocrCandidates)
                        ChoiceChip(
                          avatar: const Icon(Icons.document_scanner_rounded, size: 15),
                          label: Text(f.money(v, account?.currencyCode)),
                          selected: parseAmount(cur.text) == v,
                          onSelected: (_) {
                            _typed = false;
                            _setAmount(v);
                          },
                        ),
                      if (_ocrSum != null)
                        ChoiceChip(
                          avatar: const Icon(Icons.functions_rounded, size: 15),
                          label: Text('Gộp ${photoOcr.values.where((r) => r.bestAmount != null).length} ảnh = ${f.money(_ocrSum!, account?.currencyCode)}'),
                          tooltip: 'Cộng số tiền các ảnh thành một khoản',
                          selected: parseAmount(cur.text) == _ocrSum,
                          onSelected: (_) {
                            _typed = false;
                            _setAmount(_ocrSum!);
                          },
                        ),
                      if (ocrSuggestedDate != null)
                        ChoiceChip(
                          avatar: const Icon(Icons.event_rounded, size: 15),
                          label: Text('Ngày trên ảnh: ${_ocrDateHasTime ? Fmt.dateTime(ocrSuggestedDate!) : Fmt.dateShort(ocrSuggestedDate!)}'),
                          selected: at.year == ocrSuggestedDate!.year && at.month == ocrSuggestedDate!.month && at.day == ocrSuggestedDate!.day,
                          onSelected: (sel) => setState(() => _userSetDate(sel ? ocrSuggestedDate! : DateTime.now())),
                        ),
                    ],
                  ),
                ),
                const SizedBox(height: 10),
              ],
              // Ghi chú + Ảnh hoá đơn / kỷ niệm gộp gọn ngay dưới Số tiền
              Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Expanded(
                    child: ValueListenableBuilder<TextEditingValue>(
                      valueListenable: note,
                      builder: (_, val, _) => TextField(
                        controller: note,
                        maxLines: 3,
                        minLines: 1,
                        textCapitalization: TextCapitalization.sentences,
                        style: const TextStyle(fontSize: 14.5, fontWeight: FontWeight.w500),
                        decoration: InputDecoration(
                          hintText: 'Ghi chú (ăn gì, mua gì…)',
                          hintStyle: TextStyle(color: scheme.onSurfaceVariant.withValues(alpha: 0.7), fontWeight: FontWeight.w400),
                          prefixIcon: Padding(
                            padding: const EdgeInsets.only(left: 12, right: 6),
                            child: Icon(Icons.edit_note_rounded, size: 20, color: scheme.primary),
                          ),
                          prefixIconConstraints: const BoxConstraints(minWidth: 38, minHeight: 48),
                          suffixIcon: val.text.isEmpty
                              ? null
                              : IconButton(
                                  tooltip: 'Xoá ghi chú',
                                  icon: Icon(Icons.close_rounded, size: 18, color: scheme.onSurfaceVariant),
                                  onPressed: note.clear,
                                ),
                          filled: true,
                          fillColor: scheme.surfaceContainerHigh,
                          contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 13),
                          border: OutlineInputBorder(
                            borderRadius: BorderRadius.circular(14),
                            borderSide: BorderSide(color: scheme.outlineVariant.withValues(alpha: 0.45)),
                          ),
                          enabledBorder: OutlineInputBorder(
                            borderRadius: BorderRadius.circular(14),
                            borderSide: BorderSide(color: scheme.outlineVariant.withValues(alpha: 0.45)),
                          ),
                          focusedBorder: OutlineInputBorder(
                            borderRadius: BorderRadius.circular(14),
                            borderSide: BorderSide(color: scheme.primary, width: 1.5),
                          ),
                        ),
                      ),
                    ),
                  ),
                  // Một lối vào ảnh duy nhất: có nút "Quét ảnh" (đã đính kèm ảnh quét) → không cần nút này; có ảnh rồi → ô "+" trong dải ảnh.
                  // Chỉ hiện khi không quét được (web) hoặc ảnh quét không được đính kèm (cài đặt tắt).
                  AnimatedSize(
                    duration: const Duration(milliseconds: 220),
                    curve: Curves.easeOutCubic,
                    child: photos.isNotEmpty || (OcrService.isSupported && TxEntry.attachScans(ref.read(storeProvider)))
                        ? const SizedBox(height: 48)
                        : Padding(
                            padding: const EdgeInsets.only(left: 8),
                            child: Pressable(
                              onTap: _addPhotos,
                              child: Container(
                                width: 48,
                                height: 48,
                                decoration: BoxDecoration(color: scheme.surfaceContainerHigh, borderRadius: BorderRadius.circular(14)),
                                child: Semantics(
                                  button: true,
                                  label: 'Thêm ảnh',
                                  child: Icon(Icons.add_a_photo_rounded, size: 21, color: scheme.primary),
                                ),
                              ),
                            ),
                          ),
                  ),
                ],
              ),
              AnimatedSize(
                duration: const Duration(milliseconds: 220),
                curve: Curves.easeOutCubic,
                child: photos.isEmpty
                    ? const SizedBox.shrink()
                    : Padding(
                        padding: const EdgeInsets.only(top: 10),
                        child: PhotoGrid(fileIds: photos, size: 68, onAdd: _addPhotos, onRemove: _removePhoto),
                      ),
              ),
              // Thời gian: đặt ngay dưới Ghi chú & Ảnh để khi quét ảnh thấy ngay thời gian tự điền và dễ sửa lại nếu sai
              Padding(
                padding: const EdgeInsets.only(top: 10),
                child: Row(
                  children: [
                    // Màn hẹp / chữ lớn: hai chip thu nhỏ vừa nửa hàng, ô ngày giờ luôn còn chỗ hiện đủ
                    Flexible(
                      child: FittedBox(
                        fit: BoxFit.scaleDown,
                        alignment: Alignment.centerLeft,
                        child: Row(
                          children: [
                            for (final (label, d) in [('Hôm nay', today), ('Hôm qua', today.subtract(const Duration(days: 1)))])
                              Padding(
                                padding: const EdgeInsets.only(right: 6),
                                child: ChoiceChip(
                                  visualDensity: VisualDensity.compact,
                                  label: Text(label),
                                  selected: dateOnly(at) == d,
                                  onSelected: (_) => setState(() => _userSetDate(DateTime(d.year, d.month, d.day, at.hour, at.minute))),
                                ),
                              ),
                          ],
                        ),
                      ),
                    ),
                    Expanded(
                      child: Pressable(
                        onTap: () async {
                          final d = await pickDateTime(context, at);
                          if (d != null) setState(() => _userSetDate(d));
                        },
                        child: Container(
                          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 9),
                          decoration: BoxDecoration(
                            color: scheme.surfaceContainerHigh,
                            borderRadius: BorderRadius.circular(14),
                            border:
                                ocrSuggestedDate != null &&
                                    at.year == ocrSuggestedDate!.year &&
                                    at.month == ocrSuggestedDate!.month &&
                                    at.day == ocrSuggestedDate!.day
                                ? Border.all(color: scheme.primary.withValues(alpha: 0.6))
                                : null,
                          ),
                          child: Row(
                            children: [
                              Icon(Icons.event_rounded, size: 17, color: scheme.primary),
                              const SizedBox(width: 6),
                              Expanded(
                                child: Text(
                                  '${Fmt.time(at)} · ${at.year == today.year ? Fmt.dateShort(at) : Fmt.date(at)}',
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 13),
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
              // Danh mục: đặt ngay dưới Ghi chú & Ảnh để thấy trọn vẹn trong màn đầu
              if (type != TxType.transfer)
                Padding(
                  padding: const EdgeInsets.only(top: 12),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          Expanded(
                            child: Row(
                              children: [
                                const Flexible(
                                  child: Text(
                                    'Danh mục',
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: TextStyle(fontWeight: FontWeight.w800, fontSize: 15),
                                  ),
                                ),
                                const SizedBox(width: 8),
                                if (category == null)
                                  Flexible(
                                    child: Container(
                                      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
                                      decoration: BoxDecoration(color: AppColors.warning.withValues(alpha: 0.16), borderRadius: BorderRadius.circular(999)),
                                      child: const Text(
                                        'Chưa chọn',
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                        style: TextStyle(color: AppColors.warning, fontSize: 11, fontWeight: FontWeight.w700),
                                      ),
                                    ),
                                  )
                                else
                                  Flexible(
                                    child: Container(
                                      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
                                      decoration: BoxDecoration(
                                        color: hexColor(category!.color, color).withValues(alpha: 0.15),
                                        borderRadius: BorderRadius.circular(999),
                                      ),
                                      child: Text(
                                        category!.name,
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                        style: TextStyle(color: hexColor(category!.color, color), fontSize: 11, fontWeight: FontWeight.w700),
                                      ),
                                    ),
                                  ),
                              ],
                            ),
                          ),
                          const SizedBox(width: 8),
                          TextButton(
                            style: TextButton.styleFrom(
                              padding: const EdgeInsets.only(left: 10, top: 6, bottom: 6),
                              minimumSize: Size.zero,
                              tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                              alignment: Alignment.centerRight,
                            ),
                            onPressed: () async {
                              final c = await pickCategory(context, ref, type);
                              if (c != null) setState(() => category = c);
                            },
                            child: const Text('Tất cả'),
                          ),
                        ],
                      ),
                      const SizedBox(height: 8),
                      Builder(
                        builder: (_) {
                          final cats = _frequentCached(f, 7);
                          final hasChildren = {for (final x in f.categories) ?x.parentId};
                          final parentIdForSub = _expandedParentId;
                          final parentCat = parentIdForSub == null ? null : f.category(parentIdForSub);
                          final subCats = parentCat == null ? const <Category>[] : (f.categories.where((x) => x.parentId == parentCat.id).toList());
                          return Column(
                            crossAxisAlignment: CrossAxisAlignment.stretch,
                            children: [
                              GridView.count(
                                crossAxisCount: 4,
                                shrinkWrap: true,
                                physics: const NeverScrollableScrollPhysics(),
                                mainAxisSpacing: 7,
                                crossAxisSpacing: 7,
                                // Chữ lớn → ô cao hơn để tên danh mục không bị tràn đáy
                                childAspectRatio: 1.15 / (1 + (MediaQuery.textScalerOf(context).scale(12) / 12 - 1).clamp(0.0, 2.0) * 0.4),
                                children: [
                                  for (final (i, c) in cats.indexed)
                                    Builder(
                                      builder: (_) {
                                        final on = category?.id == c.id || category?.parentId == c.id;
                                        final cc = hexColor(c.color, color);
                                        final hasSub = hasChildren.contains(c.id);
                                        return Pressable(
                                          onTap: () {
                                            Haptic.selectionClick();
                                            setState(() {
                                              // Nếu đang mở danh mục con của chính cha này và đang chọn cha -> thu gọn; nếu đang chọn con -> quay về cha
                                              if (_expandedParentId == c.id && category?.id == c.id) {
                                                _expandedParentId = null;
                                              } else {
                                                category = c;
                                                _expandedParentId = hasSub ? c.id : null;
                                              }
                                            });
                                          },
                                          child: AnimatedContainer(
                                            duration: const Duration(milliseconds: 220),
                                            decoration: BoxDecoration(
                                              color: on ? cc.withValues(alpha: 0.18) : scheme.surfaceContainerHigh,
                                              borderRadius: BorderRadius.circular(16),
                                              border: Border.all(
                                                color: on ? cc : (category == null ? AppColors.warning.withValues(alpha: 0.35) : Colors.transparent),
                                                width: on ? 1.8 : 1.0,
                                              ),
                                            ),
                                            child: Column(
                                              mainAxisAlignment: MainAxisAlignment.center,
                                              children: [
                                                AnimatedScale(
                                                  scale: on ? 1.1 : 1,
                                                  duration: const Duration(milliseconds: 220),
                                                  curve: Curves.easeOutBack,
                                                  child: CircleIcon(icon: c.icon, color: cc, size: 32),
                                                ),
                                                const SizedBox(height: 4),
                                                Padding(
                                                  padding: const EdgeInsets.symmetric(horizontal: 4),
                                                  child: Text(
                                                    c.name,
                                                    maxLines: 1,
                                                    overflow: TextOverflow.ellipsis,
                                                    style: TextStyle(fontSize: 11.5, fontWeight: on ? FontWeight.w800 : FontWeight.w500),
                                                  ),
                                                ),
                                              ],
                                            ),
                                          ),
                                        ).stagger(i);
                                      },
                                    ),
                                  Pressable(
                                    onTap: () async {
                                      final c = await pickCategory(context, ref, type);
                                      if (c != null) {
                                        setState(() {
                                          category = c;
                                          _expandedParentId = c.parentId ?? (f.categories.any((x) => x.parentId == c.id) ? c.id : null);
                                        });
                                      }
                                    },
                                    child: Container(
                                      decoration: BoxDecoration(
                                        borderRadius: BorderRadius.circular(18),
                                        border: Border.all(color: scheme.outlineVariant),
                                      ),
                                      padding: const EdgeInsets.all(4),
                                      child: FittedBox(
                                        fit: BoxFit.scaleDown,
                                        child: Column(
                                          mainAxisSize: MainAxisSize.min,
                                          children: [
                                            Icon(Icons.apps_rounded, color: scheme.onSurfaceVariant),
                                            const SizedBox(height: 5),
                                            Text('Xem thêm', style: TextStyle(fontSize: 11.5, color: scheme.onSurfaceVariant)),
                                          ],
                                        ),
                                      ),
                                    ),
                                  ),
                                ],
                              ),
                              AnimatedSize(
                                duration: const Duration(milliseconds: 240),
                                curve: Curves.easeOutCubic,
                                child: subCats.isEmpty
                                    ? const SizedBox.shrink()
                                    : Container(
                                        margin: const EdgeInsets.only(top: 10),
                                        padding: const EdgeInsets.fromLTRB(12, 10, 12, 10),
                                        decoration: BoxDecoration(
                                          color: scheme.surfaceContainerLow,
                                          borderRadius: BorderRadius.circular(16),
                                          border: Border.all(color: scheme.outlineVariant.withValues(alpha: 0.55)),
                                        ),
                                        child: Column(
                                          crossAxisAlignment: CrossAxisAlignment.start,
                                          children: [
                                            Row(
                                              children: [
                                                Container(
                                                  width: 7,
                                                  height: 7,
                                                  margin: const EdgeInsets.only(right: 6),
                                                  decoration: BoxDecoration(color: hexColor(parentCat?.color, color), shape: BoxShape.circle),
                                                ),
                                                Expanded(
                                                  child: Text(
                                                    parentCat!.name,
                                                    style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700, color: hexColor(parentCat.color, color)),
                                                  ),
                                                ),
                                                if (category?.parentId == parentCat.id)
                                                  GestureDetector(
                                                    onTap: () {
                                                      Haptic.selectionClick();
                                                      setState(() => category = parentCat);
                                                    },
                                                    child: Padding(
                                                      padding: const EdgeInsets.only(right: 8),
                                                      child: Text(
                                                        'Bỏ chọn con',
                                                        style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.w600, color: scheme.primary),
                                                      ),
                                                    ),
                                                  ),
                                                GestureDetector(
                                                  onTap: () => setState(() => _expandedParentId = null),
                                                  child: Icon(Icons.close_rounded, size: 16, color: scheme.onSurfaceVariant),
                                                ),
                                              ],
                                            ),
                                            const SizedBox(height: 8),
                                            Wrap(
                                              spacing: 8,
                                              runSpacing: 8,
                                              children: [
                                                for (final sub in subCats)
                                                  (() {
                                                    final subOn = category?.id == sub.id;
                                                    final sc = hexColor(sub.color, hexColor(parentCat.color, color));
                                                    return Pressable(
                                                      onTap: () {
                                                        Haptic.selectionClick();
                                                        setState(() => category = subOn ? parentCat : sub);
                                                      },
                                                      child: AnimatedContainer(
                                                        duration: const Duration(milliseconds: 180),
                                                        padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 7),
                                                        decoration: BoxDecoration(
                                                          color: subOn ? sc.withValues(alpha: 0.16) : scheme.surfaceContainerLowest,
                                                          borderRadius: BorderRadius.circular(999),
                                                          border: Border.all(
                                                            color: subOn ? sc : scheme.outlineVariant.withValues(alpha: 0.6),
                                                            width: subOn ? 1.5 : 1,
                                                          ),
                                                        ),
                                                        child: Row(
                                                          mainAxisSize: MainAxisSize.min,
                                                          children: [
                                                            Icon(iconOf(sub.icon), size: 15, color: sc),
                                                            const SizedBox(width: 6),
                                                            Text(
                                                              sub.name,
                                                              style: TextStyle(
                                                                fontSize: 12.5,
                                                                fontWeight: subOn ? FontWeight.w700 : FontWeight.w500,
                                                                color: subOn ? sc : scheme.onSurface,
                                                              ),
                                                            ),
                                                          ],
                                                        ),
                                                      ),
                                                    );
                                                  })(),
                                              ],
                                            ),
                                          ],
                                        ),
                                      ),
                              ),
                            ],
                          );
                        },
                      ),
                    ],
                  ),
                ),
              const SizedBox(height: 14),
              if (_requiredCurrency != null && !f.accounts.any(_accountAllowed))
                Padding(
                  padding: const EdgeInsets.only(bottom: 8),
                  child: AppCard(
                    padding: const EdgeInsets.all(12),
                    child: Row(
                      children: [
                        const Icon(Icons.info_outline_rounded, color: AppColors.warning),
                        const SizedBox(width: 10),
                        Expanded(
                          child: Text(
                            'Chưa có tài khoản $_requiredCurrency đang dùng. Giỏ đi chợ tính bằng $_requiredCurrency — vào Tài khoản, thêm một tài khoản $_requiredCurrency rồi quay lại.',
                            style: const TextStyle(fontSize: 13),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              AccountChips(
                label: type == TxType.transfer ? 'Từ tài khoản' : (type == TxType.income ? 'Nhận vào' : 'Trả bằng'),
                currency: _requiredCurrency,
                selected: account?.id,
                onChanged: (a) => setState(() {
                  _accountUser = true;
                  _changeAccounts(from: a, clearTo: toAccount?.id == a.id);
                }),
              ),
              AnimatedSize(
                duration: const Duration(milliseconds: 300),
                curve: Curves.easeOutCubic,
                child: type == TxType.transfer
                    ? Padding(
                        padding: const EdgeInsets.only(top: 10),
                        child: Column(
                          children: [
                            AccountChips(
                              label: 'Đến tài khoản',
                              selected: toAccount?.id,
                              exclude: account?.id,
                              onChanged: (a) => setState(() => _changeAccounts(to: a)),
                            ),
                            if (toAccount != null && account != null && toAccount!.currencyCode != account!.currencyCode)
                              Padding(
                                padding: const EdgeInsets.only(top: 10),
                                child: TextField(
                                  controller: toAmount,
                                  keyboardType: TextInputType.number,
                                  inputFormatters: const [ThousandsInputFormatter()],
                                  decoration: InputDecoration(
                                    labelText: 'Số tiền nhận (${toAccount!.currencyCode})',
                                    helperText: _toAmountHelper(),
                                    helperMaxLines: 4,
                                    prefixIcon: const Icon(Icons.currency_exchange_rounded),
                                  ),
                                ),
                              ),
                          ],
                        ),
                      )
                    : const SizedBox(width: double.infinity),
              ),
              if (event != null)
                Padding(
                  padding: const EdgeInsets.only(top: 12),
                  child: AppCard(
                    padding: const EdgeInsets.fromLTRB(14, 6, 6, 6),
                    child: Row(
                      children: [
                        const Icon(Icons.event_rounded, color: Color(0xFF0090FF)),
                        const SizedBox(width: 10),
                        Expanded(
                          child: Text('Lịch trình: ${event['title']}', style: const TextStyle(fontWeight: FontWeight.w600)),
                        ),
                        IconButton(tooltip: 'Bỏ liên kết', onPressed: () => setState(() => eventId = null), icon: const Icon(Icons.close_rounded)),
                      ],
                    ),
                  ),
                ),
              // Địa điểm: tự gắn khi tạo giao dịch mới hôm nay (nếu bật); chạm để chọn / đổi trên bản đồ, nhập tên tay, hoặc bỏ.
              if (type != TxType.transfer)
                Padding(
                  padding: const EdgeInsets.only(top: 8),
                  child: Row(
                    children: [
                      Expanded(
                        child: InkWell(
                          key: const ValueKey('tx-location'),
                          borderRadius: BorderRadius.circular(10),
                          onTap: _pickLocation,
                          child: Padding(
                            padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 8),
                            child: Row(
                              children: [
                                Icon(location.text.isEmpty ? Icons.add_location_alt_outlined : Icons.place_rounded, size: 18, color: scheme.primary),
                                const SizedBox(width: 6),
                                Expanded(
                                  child: AnimatedSwitcher(
                                    duration: const Duration(milliseconds: 250),
                                    child: Text(
                                      location.text.isEmpty
                                          ? 'Thêm địa điểm (chọn trên bản đồ)'
                                          : location.text +
                                                (_locSource == TxLocSource.auto
                                                    ? ' · tự gắn'
                                                    : _locFromTemplate(ref.read(storeProvider))
                                                    ? ' · Theo mẫu định kỳ'
                                                    : (latitude == null ? ' · chưa ghim' : '')),
                                      key: ValueKey('${location.text}|${_locSource.name}|$latitude'),
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: TextStyle(fontSize: 12.5, color: location.text.isEmpty ? scheme.primary : scheme.onSurfaceVariant),
                                    ),
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ),
                      ),
                      if (location.text.isNotEmpty)
                        IconButton(
                          tooltip: 'Bỏ vị trí',
                          visualDensity: VisualDensity.compact,
                          onPressed: _clearLocation,
                          icon: const Icon(Icons.close_rounded, size: 16),
                        ),
                    ],
                  ),
                ),
              // Map V2a/V2b: gợi ý nơi quen (chạm mới dùng) và mẫu ghi nhanh của nơi quen đang chọn (đồng bộ theo tài khoản).
              if (type == TxType.expense)
                AnimatedSize(
                  duration: Motion.d(context, const Duration(milliseconds: 250)),
                  curve: Curves.easeOutCubic,
                  alignment: Alignment.topCenter,
                  child: _suggest != null
                      ? PlaceSuggestCard(
                          suggestion: _suggest!,
                          hide: HomeLayout.of(ref.read(storeProvider)).hideMoney,
                          onPick: _applyPlace,
                          onDismiss: () => setState(() => _suggest = null),
                        )
                      : _place != null && widget.id == null
                      ? Padding(
                          key: const ValueKey('place-quick'),
                          padding: const EdgeInsets.only(top: 4),
                          child: QuickChips(
                            hide: HomeLayout.of(ref.read(storeProvider)).hideMoney,
                            choices: _placeChoices,
                            onPick: (c) {
                              if (c.kind == QuickKind.other) {
                                _amountFocus.requestFocus();
                                return;
                              }
                              setState(
                                () => _fillFromTemplate(ref.read(financeProvider), amount: c.amount, currency: c.currencyCode, categoryId: c.categoryId),
                              );
                            },
                          ),
                        )
                      : const SizedBox(width: double.infinity),
                ),
              // Map V3: ngân sách vùng còn lại + nhắc khoản cao bất thường tại nơi này (chỉ gợi ý, không chặn lưu).
              if (type == TxType.expense && location.text.isNotEmpty)
                MapFormHints(
                  amount: amount,
                  hintId: widget.id ?? _presetId ?? _draftId,
                  editId: widget.id,
                  currency: account?.currencyCode,
                  categoryId: category?.id,
                  lat: latitude,
                  lng: longitude,
                  locationName: location.text.trim(),
                  at: at,
                  hide: HomeLayout.of(ref.read(storeProvider)).hideMoney,
                ),
              if (widget.id == null && repeatFreq != 'NONE' && location.text.isNotEmpty)
                SwitchListTile(
                  contentPadding: const EdgeInsets.only(left: 4),
                  dense: true,
                  value: _locToTemplate,
                  onChanged: (v) => setState(() => _locToTemplate = v),
                  title: const Text('Gắn địa điểm này cho các kỳ sau', style: TextStyle(fontSize: 13)),
                  subtitle: const Text('Tắt: các kỳ sau không mang vị trí của lần nhập này', style: TextStyle(fontSize: 11.5)),
                ),
              if (widget.id == null)
                section(
                  'Lặp lại định kỳ',
                  SizedBox(
                    height: 38,
                    child: ListView(
                      scrollDirection: Axis.horizontal,
                      children: [
                        for (final (code, label) in const [
                          ('NONE', 'Không lặp'),
                          ('DAILY', 'Hằng ngày'),
                          ('WEEKLY', 'Hằng tuần'),
                          ('MONTHLY', 'Hằng tháng'),
                          ('YEARLY', 'Hằng năm'),
                        ])
                          Padding(
                            padding: const EdgeInsets.only(right: 8),
                            child: ChoiceChip(label: Text(label), selected: repeatFreq == code, onSelected: (_) => setState(() => repeatFreq = code)),
                          ),
                      ],
                    ),
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Chọn loại giao dịch: 3 ô, nền trượt đổi màu theo loại.
/// Ảnh gợi ý đã chọn: chỉ lưu / đính kèm khi bấm Lưu (huỷ màn thì không còn gì trên máy, không tải lên).
class _RecentPhotoChosen extends StatelessWidget {
  const _RecentPhotoChosen({required this.bytes, required this.onRemove});
  final Uint8List? bytes;
  final VoidCallback? onRemove;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final px = (44 * MediaQuery.devicePixelRatioOf(context)).round();
    return Padding(
      padding: const EdgeInsets.only(bottom: 10),
      child: AppCard(
        padding: const EdgeInsets.fromLTRB(10, 8, 4, 8),
        child: Row(
          children: [
            Container(
              width: 44,
              height: 44,
              clipBehavior: Clip.antiAlias,
              decoration: BoxDecoration(color: scheme.surfaceContainerHighest, borderRadius: BorderRadius.circular(10)),
              child: bytes == null
                  ? Icon(Icons.document_scanner_rounded, color: scheme.onSurfaceVariant)
                  : Image.memory(bytes!, fit: BoxFit.cover, cacheWidth: px, gaplessPlayback: true, excludeFromSemantics: true),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Text('Đang dùng ảnh gần nhất', style: TextStyle(fontWeight: FontWeight.w700)),
                  Text(
                    bytes == null ? 'Chỉ dùng để đọc số tiền, không đính kèm' : 'Đính kèm vào giao dịch khi bấm Lưu',
                    style: TextStyle(fontSize: 12, color: scheme.onSurfaceVariant),
                  ),
                ],
              ),
            ),
            TextButton(onPressed: onRemove, child: const Text('Gỡ')),
          ],
        ),
      ),
    );
  }
}

class _TypeSwitch extends StatelessWidget {
  const _TypeSwitch({required this.value, required this.onChanged});
  final int value;
  final ValueChanged<int> onChanged;

  static const _items = [
    (TxType.expense, 'Chi', Icons.north_east_rounded),
    (TxType.income, 'Thu', Icons.south_west_rounded),
    (TxType.transfer, 'Chuyển', Icons.sync_alt_rounded),
  ];

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final idx = _items.indexWhere((e) => e.$1 == value);
    return Container(
      height: 48,
      padding: const EdgeInsets.all(4),
      decoration: BoxDecoration(color: scheme.surfaceContainerHigh, borderRadius: BorderRadius.circular(18)),
      child: LayoutBuilder(
        builder: (context, box) {
          final w = box.maxWidth / _items.length;
          return Stack(
            children: [
              AnimatedPositioned(
                duration: const Duration(milliseconds: 320),
                curve: Curves.easeOutBack,
                left: idx * w,
                top: 0,
                bottom: 0,
                width: w,
                child: AnimatedContainer(
                  duration: const Duration(milliseconds: 320),
                  decoration: BoxDecoration(
                    color: txColor(value),
                    borderRadius: BorderRadius.circular(14),
                    boxShadow: [BoxShadow(color: txColor(value).withValues(alpha: 0.4), blurRadius: 10, offset: const Offset(0, 3))],
                  ),
                ),
              ),
              Positioned.fill(
                child: Row(
                  children: [
                    for (final (t, label, icon) in _items)
                      Expanded(
                        child: GestureDetector(
                          behavior: HitTestBehavior.opaque,
                          onTap: () {
                            Haptic.selectionClick();
                            onChanged(t);
                          },
                          child: Row(
                            mainAxisAlignment: MainAxisAlignment.center,
                            children: [
                              Icon(icon, size: 18, color: t == value ? Colors.white : scheme.onSurfaceVariant),
                              const SizedBox(width: 6),
                              Flexible(
                                child: FittedBox(
                                  fit: BoxFit.scaleDown,
                                  child: AnimatedDefaultTextStyle(
                                    duration: const Duration(milliseconds: 200),
                                    style: TextStyle(
                                      fontSize: 14,
                                      fontWeight: t == value ? FontWeight.w800 : FontWeight.w600,
                                      color: t == value ? Colors.white : scheme.onSurfaceVariant,
                                    ),
                                    child: Text(label, maxLines: 1),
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
            ],
          );
        },
      ),
    );
  }
}

/// Gợi ý từ ảnh vừa quét: chiều tiền (kèm nút đổi loại một chạm) và các lưu ý. Không dùng màu làm tín hiệu duy nhất.
class _ScanHints extends StatelessWidget {
  const _ScanHints({this.dirText, this.suggestLabel, required this.onSuggest, this.notice});
  final String? dirText;
  final String? suggestLabel;
  final VoidCallback onSuggest;
  final String? notice;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return AnimatedSize(
      duration: Motion.d(context, const Duration(milliseconds: 220)),
      curve: Curves.easeOutCubic,
      alignment: Alignment.topCenter,
      child: Container(
        padding: const EdgeInsets.fromLTRB(12, 8, 6, 8),
        decoration: BoxDecoration(color: scheme.secondaryContainer.withValues(alpha: 0.55), borderRadius: BorderRadius.circular(AppRadius.md)),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (dirText != null)
              Row(
                children: [
                  Icon(Icons.swap_vert_rounded, size: 18, color: scheme.onSecondaryContainer),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      dirText!,
                      style: TextStyle(fontSize: 13, fontWeight: FontWeight.w700, color: scheme.onSecondaryContainer),
                    ),
                  ),
                  if (suggestLabel != null) TextButton(onPressed: onSuggest, child: Text(suggestLabel!)),
                ],
              ),
            if (notice != null)
              for (final line in notice!.split('\n'))
                Padding(
                  padding: EdgeInsets.only(top: dirText != null ? 4 : 0, right: 6),
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Icon(Icons.info_outline_rounded, size: 16, color: scheme.onSecondaryContainer),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Text(line, style: TextStyle(fontSize: 12.5, color: scheme.onSecondaryContainer)),
                      ),
                    ],
                  ),
                ),
          ],
        ),
      ),
    );
  }
}

/// Nguồn địa điểm đang hiện trên form giao dịch.
enum TxLocSource { none, auto, manual, existing }
