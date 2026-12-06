import 'dart:ui' show FontFeature;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_animate/flutter_animate.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../core/format.dart';
import '../core/theme.dart';
import '../core/ui.dart';
import '../data/important_dates.dart';
import '../data/local_store.dart';
import '../data/models.dart';
import '../data/reminder_coordinator.dart';
import '../data/reminder_engine.dart';
import '../data/time_config.dart';
import '../providers.dart';
import '../core/motion.dart';

/// Bảng cần theo dõi cho các màn ngày quan trọng (chỉ những bảng thật sự dùng).
const importantTables = [E.appSettings, E.events, E.eventParticipants, E.loveCounters];

String _fmtDate(DateTime d) => '${Fmt.weekdaysShort[d.weekday - 1]}, ${Fmt.date(d)}';

/// Người dùng hiện tại có được sửa lịch này không: chủ, hoặc người tham gia vai trò chủ/sửa đã đồng ý.
bool canEditEvent(LocalStore store, String? me, EventRec e) {
  if (me == null || e.userId.isEmpty || e.userId == me) return true;
  return store.all(E.eventParticipants).map(EventParticipant.new).any((p) => p.eventId == e.id && p.userId == me && p.status == 2 && p.role <= 2);
}

/// Mở chi tiết đúng kỳ: lần tới, không có thì lần gần nhất, không có thì ngày gốc.
void openImportant(BuildContext context, EventRec e, Countdown c) =>
    context.push('/schedule/detail', extra: {'id': e.id, 'occurrence': c.next ?? c.last ?? ImportantDates.origin(e)});

/// Trang riêng (từ trang chủ / menu): cùng nội dung với tab trong Lịch trình.
class ImportantDatesPage extends StatelessWidget {
  const ImportantDatesPage({super.key});

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: const Text('Ngày quan trọng')),
    floatingActionButton: FloatingActionButton(
      tooltip: 'Thêm ngày quan trọng',
      onPressed: () => context.push('/schedule/edit', extra: {'important': true}),
      child: const Icon(Icons.add_rounded, size: 30),
    ),
    body: const ImportantDatesView(),
  );
}

/// Danh sách ngày quan trọng: tìm kiếm, lọc Tất cả / Sắp tới / Đã qua, thẻ nổi bật + danh sách.
class ImportantDatesView extends ConsumerStatefulWidget {
  const ImportantDatesView({super.key});

  @override
  ConsumerState<ImportantDatesView> createState() => _ImportantDatesViewState();
}

class _ImportantDatesViewState extends ConsumerState<ImportantDatesView> {
  final search = TextEditingController();
  String query = '';
  int filter = 0; // 0 tất cả, 1 sắp tới, 2 đã qua

  @override
  void dispose() {
    search.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final store = ref.watchTables(importantTables);
    final scheme = Theme.of(context).colorScheme;
    final prefs = ImportantPrefs.of(store);
    final today = DateTime.now();
    final all = ImportantDates.list(store, today, pinned: prefs.pinned);
    final q = query.trim().toLowerCase();
    final items = [
      for (final it in all)
        if ((q.isEmpty || it.$1.title.toLowerCase().contains(q) || (it.$1.note ?? '').toLowerCase().contains(q)) &&
            (filter == 0 || (filter == 1) == it.$2.upcoming))
          it,
    ];
    final featured = items.where((x) => x.$2.upcoming).firstOrNull ?? items.firstOrNull;
    final rest = items.where((x) => !identical(x, featured)).toList();
    final love = store.all(E.loveCounters).map(LoveCounter.new).firstOrNull;
    final showLove = love != null && filter != 2 && (q.isEmpty || 'yêu bên nhau'.contains(q) || love.partnerName.toLowerCase().contains(q));

    return RefreshIndicator(
      onRefresh: () => ref.read(syncProvider).sync(),
      child: ListView(
        padding: const EdgeInsets.fromLTRB(16, 4, 16, 100),
        children: [
          if (all.isNotEmpty) ...[
            Container(
              decoration: BoxDecoration(color: scheme.surfaceContainerHigh, borderRadius: BorderRadius.circular(16)),
              child: TextField(
                controller: search,
                onChanged: (v) => setState(() => query = v),
                decoration: InputDecoration(
                  hintText: 'Tìm ngày quan trọng…',
                  filled: false,
                  border: InputBorder.none,
                  enabledBorder: InputBorder.none,
                  focusedBorder: InputBorder.none,
                  prefixIcon: const Icon(Icons.search_rounded),
                  suffixIcon: query.isEmpty
                      ? null
                      : IconButton(
                          tooltip: 'Xoá',
                          onPressed: () => setState(() {
                            search.clear();
                            query = '';
                          }),
                          icon: const Icon(Icons.close_rounded),
                        ),
                ),
              ),
            ),
            const SizedBox(height: 10),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                for (final (i, label) in const ['Tất cả', 'Sắp tới', 'Đã qua'].indexed)
                  Padding(
                    padding: EdgeInsets.zero,
                    child: Pressable(
                      onTap: () {
                        Haptic.selectionClick();
                        setState(() => filter = i);
                      },
                      child: AnimatedContainer(
                        duration: const Duration(milliseconds: 220),
                        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
                        decoration: BoxDecoration(color: filter == i ? scheme.primary : scheme.surfaceContainerHigh, borderRadius: BorderRadius.circular(20)),
                        child: Text(
                          label,
                          style: TextStyle(fontSize: 13, fontWeight: FontWeight.w700, color: filter == i ? scheme.onPrimary : null),
                        ),
                      ),
                    ),
                  ),
              ],
            ),
            const SizedBox(height: 14),
          ],
          AnimatedSwitcher(
            duration: const Duration(milliseconds: 260),
            child: Column(
              key: ValueKey('$filter|$q|${items.length}'),
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                if (featured != null) ImportantFeaturedCard(event: featured.$1, countdown: featured.$2, pinned: prefs.pinned.contains(featured.$1.id)),
                if (showLove) ...[const SizedBox(height: 10), _LoveTile(love: love)],
                if (rest.isNotEmpty) const SizedBox(height: 6),
                for (final (i, it) in rest.indexed)
                  ImportantDateTile(
                    event: it.$1,
                    countdown: it.$2,
                    pinned: prefs.pinned.contains(it.$1.id),
                  ).fx(delay: (40 * i.clamp(0, 8)).ms).fadeIn(duration: 260.ms).slideY(begin: 0.06, end: 0, duration: 300.ms, curve: Curves.easeOutCubic),
                if (items.isEmpty && !showLove)
                  all.isEmpty
                      ? EmptyState(
                          icon: Icons.star_outline_rounded,
                          title: 'Chưa có ngày quan trọng',
                          subtitle: 'Sinh nhật, kỷ niệm, ngày giỗ (âm lịch)… — đếm ngày và nhắc trước nhiều mốc',
                          action: FilledButton.icon(
                            onPressed: () => context.push('/schedule/edit', extra: {'important': true}),
                            icon: const Icon(Icons.add_rounded),
                            label: const Text('Thêm ngày quan trọng'),
                          ),
                        )
                      : const EmptyState(icon: Icons.search_off_rounded, title: 'Không có kết quả'),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

/// Thao tác nhanh cho một ngày quan trọng: ghim, sửa, bỏ đánh dấu, xoá (chỉ chủ).
Future<void> showImportantActions(BuildContext context, WidgetRef ref, EventRec e) {
  final store = ref.read(storeProvider);
  final me = ref.read(sessionProvider).userId;
  final prefs = ImportantPrefs.of(store);
  final pinned = prefs.pinned.contains(e.id);
  final canEdit = canEditEvent(store, me, e);
  final isOwner = me == null || e.userId.isEmpty || e.userId == me;
  Haptic.selectionClick();
  return showModalBottomSheet<void>(
    context: context,
    showDragHandle: true,
    sheetAnimationStyle: kSheetAnim,
    builder: (c) => SafeArea(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(20, 0, 20, 8),
            child: Text(
              e.title,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w800),
            ),
          ),
          ListTile(
            leading: Icon(pinned ? Icons.push_pin_outlined : Icons.push_pin_rounded),
            title: Text(pinned ? 'Bỏ ghim' : 'Ghim lên đầu'),
            subtitle: const Text('Chỉ áp dụng cho bạn'),
            onTap: () {
              Navigator.pop(c);
              prefs.togglePin(e.id).save(store);
            },
          ),
          if (canEdit) ...[
            ListTile(
              leading: const Icon(Icons.edit_rounded),
              title: const Text('Sửa'),
              onTap: () {
                Navigator.pop(c);
                context.push('/schedule/edit', extra: {'id': e.id});
              },
            ),
            ListTile(
              leading: const Icon(Icons.star_border_rounded),
              title: const Text('Bỏ đánh dấu quan trọng'),
              subtitle: const Text('Lịch trình vẫn giữ nguyên'),
              onTap: () {
                Navigator.pop(c);
                store.put(E.events, {...e.m, 'isImportant': false});
                showToast(context, 'Đã bỏ đánh dấu "${e.title}"');
              },
            ),
          ],
          if (isOwner)
            ListTile(
              leading: Icon(Icons.delete_outline_rounded, color: Theme.of(c).colorScheme.error),
              title: Text('Xoá', style: TextStyle(color: Theme.of(c).colorScheme.error)),
              onTap: () async {
                Navigator.pop(c);
                if (await confirm(context, 'Xoá "${e.title}"?', message: 'Xoá cả lịch trình và các lần lặp lại.', danger: true, ok: 'Xoá')) {
                  store.remove(E.events, e.id);
                }
              },
            ),
          const SizedBox(height: 8),
        ],
      ),
    ),
  );
}

Color _colorOf(BuildContext context, EventRec e) => hexColor(e.color, Theme.of(context).colorScheme.primary);

/// Thẻ nổi bật: ngày gần nhất (hoặc đang ghim), số đếm lớn.
class ImportantFeaturedCard extends ConsumerWidget {
  const ImportantFeaturedCard({super.key, required this.event, required this.countdown, this.pinned = false});
  final EventRec event;
  final Countdown countdown;
  final bool pinned;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final color = _colorOf(context, event);
    final d = countdown.display;
    final hero = heroOf(color);
    return Pressable(
      scale: 0.97,
      onTap: () => openImportant(context, event, countdown),
      onLongPress: () => showImportantActions(context, ref, event),
      child: Container(
        padding: const EdgeInsets.fromLTRB(18, 16, 18, 18),
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(AppRadius.xl),
          gradient: LinearGradient(begin: Alignment.topLeft, end: Alignment.bottomRight, colors: [hero, accentOf(hero, hue: 25)]),
          boxShadow: [BoxShadow(color: color.withValues(alpha: 0.3), blurRadius: 20, offset: const Offset(0, 8))],
        ),
        child: Stack(
          clipBehavior: Clip.none,
          children: [
            Positioned(right: -10, top: -10, child: Icon(Icons.star_rounded, size: 96, color: Colors.white.withValues(alpha: 0.12))),
            Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    if (pinned)
                      const Padding(
                        padding: EdgeInsets.only(right: 6),
                        child: Icon(Icons.push_pin_rounded, size: 14, color: Colors.white),
                      ),
                    Expanded(
                      child: Text(
                        event.title,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(color: Colors.white, fontWeight: FontWeight.w800, fontSize: 17),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 6),
                Row(
                  crossAxisAlignment: CrossAxisAlignment.end,
                  children: [
                    Flexible(
                      child: FittedBox(
                        fit: BoxFit.scaleDown,
                        alignment: Alignment.centerLeft,
                        child: Text(
                          d.number,
                          style: const TextStyle(
                            color: Colors.white,
                            fontWeight: FontWeight.w900,
                            fontSize: 52,
                            height: 1,
                            fontFeatures: [FontFeature.tabularFigures()],
                          ),
                        ),
                      ),
                    ),
                    const SizedBox(width: 8),
                    Flexible(
                      child: Padding(
                        padding: const EdgeInsets.only(bottom: 6),
                        child: Text(
                          countdown.isToday ? 'Hôm nay 🎉' : d.label.replaceFirst(RegExp(r'\d+ '), ''),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(color: Colors.white.withValues(alpha: 0.92), fontWeight: FontWeight.w700, fontSize: 15),
                        ),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 8),
                Text(
                  [if (countdown.next != null) _fmtDate(countdown.next!) else 'Không còn kỳ tiếp theo', ImportantDates.repeatText(event)].join(' · '),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(color: Colors.white.withValues(alpha: 0.85), fontSize: 12.5),
                ),
              ],
            ),
          ],
        ),
      ),
    ).fx().fadeIn(duration: 300.ms).scaleXY(begin: 0.97, end: 1, duration: 320.ms, curve: Curves.easeOutCubic);
  }
}

/// Một dòng ngày quan trọng.
class ImportantDateTile extends ConsumerWidget {
  const ImportantDateTile({super.key, required this.event, required this.countdown, this.pinned = false, this.compact = false});
  final EventRec event;
  final Countdown countdown;
  final bool pinned;
  final bool compact;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final scheme = Theme.of(context).colorScheme;
    final color = _colorOf(context, event);
    final d = countdown.display;
    final lunar = event.calendarType == CalendarKind.lunar;
    return Padding(
      padding: EdgeInsets.only(bottom: compact ? 6 : 8),
      child: AppCard(
        padding: EdgeInsets.symmetric(horizontal: 12, vertical: compact ? 8 : 10),
        onTap: () => openImportant(context, event, countdown),
        child: GestureDetector(
          behavior: HitTestBehavior.translucent,
          onLongPress: compact ? null : () => showImportantActions(context, ref, event),
          child: Row(
            children: [
              Container(
                width: compact ? 36 : 42,
                height: compact ? 36 : 42,
                decoration: BoxDecoration(color: color.withValues(alpha: 0.15), borderRadius: BorderRadius.circular(14)),
                child: Icon(lunar ? Icons.nightlight_round : Icons.star_rounded, color: color, size: compact ? 18 : 22),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        if (pinned)
                          Padding(
                            padding: const EdgeInsets.only(right: 4),
                            child: Icon(Icons.push_pin_rounded, size: 13, color: color),
                          ),
                        Expanded(
                          child: Text(
                            event.title,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(fontWeight: FontWeight.w700),
                          ),
                        ),
                      ],
                    ),
                    Text(
                      countdown.next != null
                          ? '${_fmtDate(countdown.next!)} · ${ImportantDates.repeatText(event)}'
                          : ImportantDates.originText(event, Fmt.date),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(fontSize: 12, color: scheme.onSurfaceVariant),
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 8),
              Column(
                crossAxisAlignment: CrossAxisAlignment.end,
                children: [
                  Text(
                    countdown.isToday && countdown.mode == CountdownMode.down ? 'Hôm nay' : d.number,
                    style: TextStyle(
                      fontWeight: FontWeight.w900,
                      fontSize: countdown.isToday && countdown.mode == CountdownMode.down ? 15 : 20,
                      color: countdown.upcoming || countdown.mode == CountdownMode.up ? color : scheme.onSurfaceVariant,
                      fontFeatures: const [FontFeature.tabularFigures()],
                    ),
                  ),
                  Text(
                    countdown.isToday && countdown.mode == CountdownMode.down ? '🎉' : d.label.replaceFirst(RegExp(r' ?\d+ ngày'), '').trim(),
                    style: TextStyle(fontSize: 11, color: scheme.onSurfaceVariant),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Mục suy ra từ bộ đếm yêu (không tạo Event trùng) → mở trang Yêu.
class _LoveTile extends StatelessWidget {
  const _LoveTile({required this.love});
  final LoveCounter love;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final days = ImportantDates.dayDiff(love.startDate, DateTime.now());
    const pink = Color(0xFFFF4D8D);
    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: AppCard(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
        onTap: () => context.push('/love'),
        child: Row(
          children: [
            Container(
              width: 42,
              height: 42,
              decoration: BoxDecoration(color: pink.withValues(alpha: 0.15), borderRadius: BorderRadius.circular(14)),
              child: const Icon(Icons.favorite_rounded, color: pink, size: 22),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    love.partnerName.isEmpty ? 'Ngày yêu' : 'Bên ${love.partnerName}',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(fontWeight: FontWeight.w700),
                  ),
                  Text('Từ ${Fmt.date(love.startDate)} · bộ đếm yêu', style: TextStyle(fontSize: 12, color: scheme.onSurfaceVariant)),
                ],
              ),
            ),
            Column(
              crossAxisAlignment: CrossAxisAlignment.end,
              children: [
                Text(
                  '${days < 0 ? 0 : days}',
                  style: const TextStyle(fontWeight: FontWeight.w900, fontSize: 20, color: pink, fontFeatures: [FontFeature.tabularFigures()]),
                ),
                Text('ngày', style: TextStyle(fontSize: 11, color: scheme.onSurfaceVariant)),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

/// Khối đếm ngày trên trang chi tiết lịch trình (chỉ khi lịch là ngày quan trọng).
class ImportantCountdownBlock extends StatelessWidget {
  const ImportantCountdownBlock({super.key, required this.event, required this.color, this.occurrence, this.now});
  final EventRec event;
  final Color color;

  /// Lần diễn ra đang xem (mở từ lịch / thông báo). Null = lần tới.
  final DateTime? occurrence;

  /// Đồng hồ (test).
  final DateTime? now;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final c = ImportantDates.countdown(event, now ?? DateTime.now());
    final d = c.display;
    return AppCard(
      padding: const EdgeInsets.all(14),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(Icons.star_rounded, size: 18, color: color),
              const SizedBox(width: 6),
              const Expanded(
                child: Text(
                  'Ngày quan trọng',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(fontWeight: FontWeight.w800),
                ),
              ),
              Text(ImportantDates.repeatText(event), style: TextStyle(fontSize: 12, color: scheme.onSurfaceVariant)),
            ],
          ),
          const SizedBox(height: 10),
          Row(
            crossAxisAlignment: CrossAxisAlignment.end,
            children: [
              Text(
                d.number,
                style: TextStyle(fontSize: 40, height: 1, fontWeight: FontWeight.w900, color: color, fontFeatures: const [FontFeature.tabularFigures()]),
              ),
              const SizedBox(width: 8),
              Flexible(
                child: Padding(
                  padding: const EdgeInsets.only(bottom: 4),
                  child: Text(
                    d.label.replaceFirst(RegExp(r'\d+ '), ''),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(fontWeight: FontWeight.w700),
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 10),
          _row(context, Icons.event_rounded, 'Ngày gốc', ImportantDates.originText(event, Fmt.date)),
          if (c.next != null) _row(context, Icons.upcoming_rounded, 'Lần tới', _fmtDate(c.next!)),
          if (c.last != null) _row(context, Icons.history_rounded, 'Lần gần nhất', _fmtDate(c.last!)),
          const SizedBox(height: 4),
          ImportantReminderStatus(event: event, occurrence: occurrence, now: now),
        ],
      ),
    );
  }

  Widget _row(BuildContext context, IconData icon, String label, String value) {
    final scheme = Theme.of(context).colorScheme;
    return Padding(
      padding: const EdgeInsets.only(top: 6),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(icon, size: 16, color: scheme.onSurfaceVariant),
          const SizedBox(width: 8),
          SizedBox(
            width: 92,
            child: Text(label, style: TextStyle(fontSize: 13, color: scheme.onSurfaceVariant)),
          ),
          Expanded(
            child: Text(value, style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w600)),
          ),
        ],
      ),
    );
  }
}

/// Khối trang chủ: tối đa 3 ngày quan trọng gần nhất (ưu tiên ghim). Ẩn khi chưa có.
class ImportantHomeBlock extends ConsumerWidget {
  const ImportantHomeBlock({super.key, this.limit = 3});
  final int limit;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final store = ref.watchTables(importantTables);
    final prefs = ImportantPrefs.of(store);
    final items = ImportantDates.list(
      store,
      DateTime.now(),
      pinned: prefs.pinned,
    ).where((x) => x.$2.upcoming || x.$2.mode == CountdownMode.up).take(limit).toList();
    if (items.isEmpty) return const SizedBox.shrink();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        SectionTitle(
          'Ngày quan trọng',
          trailing: TextButton(onPressed: () => context.push('/schedule/important'), child: const Text('Xem tất cả')),
        ),
        for (final it in items) ImportantDateTile(event: it.$1, countdown: it.$2, pinned: prefs.pinned.contains(it.$1.id), compact: true),
      ],
    );
  }
}

/// Nhắc của ngày quan trọng trên trang chi tiết — MỘT khu duy nhất, dùng resolver chung: từng mốc của lần đang xem / lần tới
/// kèm ngày giờ thực tế và trạng thái trên máy này (đã lưu / đã lập lịch / chưa lập + lý do / đã qua). Không bao giờ ghi "đã gửi".
class ImportantReminderStatus extends StatelessWidget {
  const ImportantReminderStatus({super.key, required this.event, this.occurrence, this.now});
  final EventRec event;
  final DateTime? occurrence;
  final DateTime? now;

  @override
  Widget build(BuildContext context) {
    final coord = ReminderCoordinator.instance;
    if (coord == null) return _body(context, null);
    return ListenableBuilder(listenable: coord, builder: (context, _) => _body(context, coord));
  }

  Widget _body(BuildContext context, ReminderCoordinator? coord) {
    final scheme = Theme.of(context).colorScheme;
    final t = now ?? DateTime.now();
    final eff = EffectiveEventReminder.of(event);
    final lines = <Widget>[];
    String status(String key, DateTime at) {
      if (!at.isAfter(t)) return 'Đã qua';
      return coord?.statusOf(key)?.label ?? 'Đã lưu · chưa lập lịch trên máy này';
    }

    Widget mark(String label, DateTime at, String st) => Padding(
      padding: const EdgeInsets.only(top: 6, left: 24),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Expanded(
            child: Text('$label · ${Fmt.time(at)} ${_fmtDate(at)}', style: const TextStyle(fontSize: 12.5, fontWeight: FontWeight.w600)),
          ),
          const SizedBox(width: 8),
          Flexible(
            child: Text(
              st,
              textAlign: TextAlign.end,
              style: TextStyle(fontSize: 12, color: st.startsWith('Chưa lập') ? scheme.error : scheme.onSurfaceVariant),
            ),
          ),
        ],
      ),
    );

    if (eff.mode == ReminderMode.multi) {
      final spec = eff.spec!;
      final viewed = occurrence == null ? null : ImportantDates.dateOf(occurrence!);
      final viewedPast = viewed != null && viewed.isBefore(ImportantDates.dateOf(t));
      final target = viewed != null && !viewedPast ? viewed : ImportantPlanner.nextWithFutureMark(event, spec, t);
      if (viewedPast) {
        lines.add(_note(context, 'Lần đang xem (${Fmt.date(viewed)}) đã qua — dưới đây là nhắc của lần tới.'));
      }
      if (target == null) {
        lines.add(_note(context, 'Không còn lần diễn ra nào có mốc nhắc ở tương lai.'));
      } else {
        for (final m in ImportantPlanner.marksOf(event, target, spec)) {
          lines.add(mark(EffectiveEventReminder.offsetLabel(m.offset), m.at, status(m.key, m.at)));
        }
      }
    } else if (eff.mode == ReminderMode.legacy) {
      final minutes = eff.legacyMinutes!;
      DateTime? next;
      var checked = 0;
      for (final o in ImportantDates.forward(event, t)) {
        if (++checked > 60) break;
        if (o.subtract(Duration(minutes: minutes)).isAfter(t)) {
          next = o;
          break;
        }
      }
      if (next != null) {
        final at = next.subtract(Duration(minutes: minutes));
        lines.add(mark(TimeConfig.remindLabel(minutes), at, status(EventPlanner.keyFor(event.id, next), at)));
      }
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Padding(
          padding: const EdgeInsets.only(top: 6),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Icon(
                eff.mode == ReminderMode.off || eff.mode == ReminderMode.none ? Icons.notifications_off_rounded : Icons.notifications_active_rounded,
                size: 16,
                color: eff.mode == ReminderMode.invalid ? scheme.error : scheme.onSurfaceVariant,
              ),
              const SizedBox(width: 8),
              SizedBox(
                width: 92,
                child: Text('Nhắc', style: TextStyle(fontSize: 13, color: scheme.onSurfaceVariant)),
              ),
              Expanded(
                child: Text(
                  eff.describe(TimeConfig.remindLabel),
                  style: TextStyle(fontSize: 13, fontWeight: FontWeight.w600, color: eff.mode == ReminderMode.invalid ? scheme.error : null),
                ),
              ),
            ],
          ),
        ),
        ...lines,
      ],
    );
  }

  Widget _note(BuildContext context, String text) => Padding(
    padding: const EdgeInsets.only(top: 6, left: 24),
    child: Text(text, style: TextStyle(fontSize: 12, color: Theme.of(context).colorScheme.onSurfaceVariant)),
  );
}
