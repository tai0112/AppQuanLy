import 'dart:math';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_animate/flutter_animate.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import 'banner_settings.dart';
import '../core/format.dart';
import '../core/icons.dart';
import '../core/theme.dart';
import '../core/ui.dart';
import '../data/jar_ledger.dart';
import '../data/local_store.dart';
import '../data/models.dart';
import '../data/notify_prefs.dart';
import '../data/savings_goals.dart';
import '../providers.dart';
import 'categories.dart';
import 'common.dart';
import 'jar_move_sheet.dart';
import 'registry.dart';
import '../core/motion.dart';

/// Hũ có sóng nước dâng lên theo % tiến độ.
class JarFill extends StatefulWidget {
  const JarFill({super.key, required this.progress, required this.color, this.size = 90});
  final double progress;
  final Color color;
  final double size;

  @override
  State<JarFill> createState() => _JarFillState();
}

class _JarFillState extends State<JarFill> with SingleTickerProviderStateMixin {
  late final wave = AnimationController(vsync: this, duration: const Duration(seconds: 2))..repeat();

  @override
  void dispose() {
    wave.dispose();
    super.dispose();
  }

  @override
  // RepaintBoundary: sóng nước chạy liên tục chỉ vẽ lại trong hũ, không làm cả lưới vẽ lại.
  Widget build(BuildContext context) => RepaintBoundary(child: _fill(context));

  Widget _fill(BuildContext context) => TweenAnimationBuilder<double>(
    tween: Tween(begin: 0, end: widget.progress.clamp(0, 1)),
    duration: const Duration(milliseconds: 1200),
    curve: Curves.easeOutCubic,
    builder: (_, level, __) => AnimatedBuilder(
      animation: wave,
      builder: (_, __) => CustomPaint(
        isComplex: true,
        size: Size(widget.size * 0.8, widget.size),
        painter: _JarPainter(level, wave.value, widget.color, Theme.of(context).colorScheme.outlineVariant),
      ),
    ),
  );
}

class _JarPainter extends CustomPainter {
  _JarPainter(this.level, this.phase, this.color, this.outline);
  final double level;
  final double phase;
  final Color color;
  final Color outline;

  @override
  void paint(Canvas canvas, Size s) {
    final body = RRect.fromRectAndRadius(Rect.fromLTWH(0, s.height * 0.14, s.width, s.height * 0.86), Radius.circular(s.width * 0.22));
    final lid = RRect.fromRectAndRadius(Rect.fromLTWH(s.width * 0.18, 0, s.width * 0.64, s.height * 0.12), const Radius.circular(6));
    canvas.drawRRect(lid, Paint()..color = color.withValues(alpha: 0.8));
    canvas.save();
    canvas.clipRRect(body);
    canvas.drawRRect(body, Paint()..color = color.withValues(alpha: 0.08));
    final top = body.top + body.height * (1 - level);
    final path = Path()..moveTo(0, s.height);
    for (double x = 0; x <= s.width; x++) {
      path.lineTo(x, top + sin((x / s.width * 2 * pi) + phase * 2 * pi) * (level > 0 && level < 1 ? 4 : 0));
    }
    path
      ..lineTo(s.width, s.height)
      ..close();
    canvas.drawPath(path, Paint()..color = color.withValues(alpha: 0.75));
    canvas.restore();
    canvas.drawRRect(
      body,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 2.5
        ..color = outline,
    );
  }

  @override
  bool shouldRepaint(_JarPainter old) => old.level != level || old.phase != phase;
}

const _jarTables = [E.savingsJars, E.jarTransactions, E.categories, E.transactions, E.accounts, E.exchangeRates, E.currencies, E.appSettings];

const _hiddenMoney = '••••••';

/// Nút ẩn / hiện số tiền (dùng chung cài đặt "Ẩn số tiền" của trang chủ / thống kê).
Widget _hideToggle(WidgetRef ref, bool hide) => IconButton(
  tooltip: hide ? 'Hiện số tiền' : 'Ẩn số tiền',
  onPressed: () {
    final store = ref.read(storeProvider);
    HomeLayout.of(store).copyWith(hideMoney: !hide).save(store);
  },
  icon: AnimatedSwitcher(
    duration: const Duration(milliseconds: 200),
    child: Icon(hide ? Icons.visibility_off_rounded : Icons.visibility_rounded, key: ValueKey(hide)),
  ),
);

Color _jarColor(Jar j) => hexColor(j.color, AppColors.warning);

const _priorityNames = {1: 'Thấp', 2: 'Bình thường', 3: 'Cao'};

/// Màu theo trạng thái (nhãn suy ra từ số dư thực + mục tiêu + mốc hoàn thành).
Color statusColor(JarStatus s) => switch (s) {
  JarStatus.wish => const Color(0xFF8E4EC6),
  JarStatus.saving => AppColors.transfer,
  JarStatus.reached => AppColors.income,
  JarStatus.completed => const Color(0xFF12A594),
  JarStatus.closed => const Color(0xFF8D8D86),
};

/// Màu chữ đủ tương phản trên nền [bg] (tránh chữ trắng trên nền vàng/tím nhạt).
Color _onFill(Color bg) => bg.computeLuminance() > 0.42 ? const Color(0xFF1C1B1F) : Colors.white;

/// Làm đậm màu nhấn trên nền sáng để chữ vàng/tím luôn dễ đọc.
Color _readableAccent(BuildContext context, Color c) {
  if (Theme.of(context).brightness == Brightness.dark) return c;
  final hsl = HSLColor.fromColor(c);
  return hsl.lightness > 0.42 ? hsl.withLightness(0.34).toColor() : c;
}

class _StatusChip extends StatelessWidget {
  const _StatusChip(this.plan, {this.small = false, this.onBannerColor});
  final JarPlan plan;
  final bool small;
  final Color? onBannerColor;

  @override
  Widget build(BuildContext context) {
    final raw = plan.overdue ? AppColors.expense : statusColor(plan.status);
    final fg = onBannerColor ?? _readableAccent(context, raw);
    final bg = onBannerColor != null ? onBannerColor!.withValues(alpha: 0.18) : raw.withValues(alpha: 0.16);
    return AnimatedContainer(
      duration: const Duration(milliseconds: 250),
      padding: EdgeInsets.symmetric(horizontal: small ? 7 : 10, vertical: small ? 2 : 4),
      decoration: BoxDecoration(color: bg, borderRadius: BorderRadius.circular(20)),
      child: Text(
        plan.overdue ? 'Quá hạn' : plan.status.label,
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        style: TextStyle(color: fg, fontSize: small ? 10.5 : 12, fontWeight: FontWeight.w700),
      ),
    );
  }
}

/// Bộ lọc trạng thái của danh sách hũ.
enum _JarFilter {
  all('Tất cả'),
  saving('Đang tích luỹ'),
  reached('Đã đạt'),
  done('Hoàn thành / lưu trữ');

  const _JarFilter(this.label);
  final String label;

  bool test(JarStatus s) => switch (this) {
    _JarFilter.all => true,
    _JarFilter.saving => s == JarStatus.saving || s == JarStatus.wish,
    _JarFilter.reached => s == JarStatus.reached,
    _JarFilter.done => s == JarStatus.completed || s == JarStatus.closed,
  };
}

enum _JarSort {
  priority('Ưu tiên'),
  deadline('Hạn gần nhất'),
  progress('Tiến độ'),
  name('Tên');

  const _JarSort(this.label);
  final String label;
}

/// Giá trị lọc danh mục "Chưa phân loại" (không trùng Id thật).
const _uncategorized = '__none__';

class JarsPage extends ConsumerStatefulWidget {
  const JarsPage({super.key, this.categoryId});

  /// Mở sẵn lọc theo danh mục (từ biểu đồ). [_uncategorized] = chưa phân loại.
  final String? categoryId;

  @override
  ConsumerState<JarsPage> createState() => _JarsPageState();
}

class _JarsPageState extends ConsumerState<JarsPage> {
  final search = TextEditingController();
  String query = '';
  _JarFilter filter = _JarFilter.all;
  _JarSort sort = _JarSort.priority;
  late String? cat = widget.categoryId;

  @override
  void dispose() {
    search.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final f = ref.watch(financeProvider);
    final store = ref.watchTables(_jarTables);
    final scheme = Theme.of(context).colorScheme;
    final hide = jarHideMoney(store);
    final allJars = store.all(E.savingsJars).map(Jar.new).toList();
    final cats = f.categories.where((c) => c.type == CatType.jar).toList();
    final catIds = cats.map((c) => c.id).toSet();
    String catKey(Jar j) => j.categoryId != null && catIds.contains(j.categoryId) ? j.categoryId! : _uncategorized;
    final plans = {for (final j in allJars) j.id: SavingsGoals.plan(j, f.jarSaved(j.id), decimals: f.currency(j.currencyCode)?.decimals ?? 0)};

    // Tổng tiền THỰC trong hũ (quy đổi theo tỷ giá app; thiếu tỷ giá → báo, không giả định 1:1). Không cộng giá trị mục tiêu.
    var total = 0.0;
    final missing = <String>{};
    for (final j in allJars) {
      final v = f.tryConvert(f.jarSaved(j.id), j.currencyCode, f.baseCurrency);
      if (v == null) {
        missing.add(j.currencyCode);
      } else {
        total += v;
      }
    }
    final active = allJars.where((j) => plans[j.id]!.status == JarStatus.saving || plans[j.id]!.status == JarStatus.wish).length;
    final reached = allJars.where((j) => plans[j.id]!.status == JarStatus.reached).length;
    final completed = allJars.where((j) => plans[j.id]!.status == JarStatus.completed).length;

    final q = Fmt.fold(query.trim());
    final jars = allJars.where((j) {
      if (!filter.test(plans[j.id]!.status)) return false;
      if (cat != null && catKey(j) != cat) return false;
      return q.isEmpty || Fmt.fold(j.name).contains(q) || Fmt.fold(j.note ?? '').contains(q);
    }).toList();
    int byName(Jar a, Jar b) => Fmt.fold(a.name).compareTo(Fmt.fold(b.name));
    jars.sort(
      (a, b) => switch (sort) {
        _JarSort.priority => b.priority != a.priority ? b.priority - a.priority : byName(a, b),
        _JarSort.deadline => (a.deadline ?? DateTime(9999)).compareTo(b.deadline ?? DateTime(9999)),
        _JarSort.progress => (plans[b.id]!.progress ?? -1).compareTo(plans[a.id]!.progress ?? -1),
        _JarSort.name => byName(a, b),
      },
    );

    final activeFilters = (filter != _JarFilter.all ? 1 : 0) + (cat != null ? 1 : 0);
    final selectedCatName = cat == null ? null : (cat == _uncategorized ? 'Chưa phân loại' : f.category(cat)?.name);

    return Scaffold(
      appBar: AppBar(
        title: const Text('Hũ tiết kiệm'),
        actions: [
          _hideToggle(ref, hide),
          PopupMenuButton<_JarSort>(
            tooltip: 'Sắp xếp',
            icon: const Icon(Icons.sort_rounded),
            initialValue: sort,
            onSelected: (v) => setState(() => sort = v),
            itemBuilder: (_) => [for (final s in _JarSort.values) PopupMenuItem(value: s, child: Text(s.label))],
          ),
        ],
      ),
      floatingActionButton: FloatingActionButton(
        tooltip: 'Tạo hũ',
        onPressed: () => editJar(context, ref, null, categoryId: cat == _uncategorized ? null : cat),
        child: const Icon(Icons.add_rounded, size: 30),
      ),
      body: allJars.isEmpty
          ? EmptyState(
              icon: Icons.savings_rounded,
              title: 'Chưa có hũ nào',
              subtitle:
                  'Tạo hũ cho từng mục tiêu: du lịch, mua laptop, quỹ dự phòng… Tạo mục tiêu không chuyển tiền — chỉ khi nạp / rút / chi mới có biến động.',
              action: FilledButton(onPressed: () => editJar(context, ref, null), child: const Text('Tạo hũ đầu tiên')),
            )
          : ListView(
              padding: const EdgeInsets.fromLTRB(16, 8, 16, 100),
              children: [
                BannerBuilder(
                  builder: (context, t) => AppCard(
                    gradient: t.gradient,
                    child: Row(
                      children: [
                        Icon(Icons.savings_rounded, color: t.foreground, size: 40),
                        const SizedBox(width: 14),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text('Đang có trong hũ', style: TextStyle(color: t.mutedForeground)),
                              FittedBox(
                                fit: BoxFit.scaleDown,
                                alignment: Alignment.centerLeft,
                                child: hide
                                    ? Text(
                                        _hiddenMoney,
                                        style: TextStyle(color: t.foreground, fontSize: 24, fontWeight: FontWeight.w800),
                                      )
                                    : AnimatedAmount(
                                        value: total,
                                        format: (v) => f.money(v),
                                        style: TextStyle(color: t.foreground, fontSize: 24, fontWeight: FontWeight.w800),
                                      ),
                              ),
                              Text(
                                '$active đang tích luỹ · $reached đã đạt · $completed hoàn thành',
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(color: t.foreground, fontSize: 12),
                              ),
                              if (missing.isNotEmpty)
                                Text(
                                  'Chưa quy đổi: ${missing.join(', ')} (thiếu tỷ giá)',
                                  style: TextStyle(color: t.foreground, fontSize: 11.5, fontWeight: FontWeight.w600),
                                ),
                            ],
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
                const SizedBox(height: 12),
                JarCategoryBreakdown(jars: allJars, selected: cat, hide: hide, onSelect: (id) => setState(() => cat = cat == id ? null : id)),
                const SizedBox(height: 12),
                Row(
                  children: [
                    Expanded(
                      child: Container(
                        decoration: BoxDecoration(color: scheme.surfaceContainerHigh, borderRadius: BorderRadius.circular(16)),
                        child: TextField(
                          controller: search,
                          onChanged: (v) => setState(() => query = v),
                          decoration: InputDecoration(
                            hintText: 'Tìm hũ…',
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
                    ),
                    const SizedBox(width: 8),
                    Badge(
                      isLabelVisible: activeFilters > 0,
                      label: Text('$activeFilters'),
                      child: FilledButton.tonalIcon(
                        key: const ValueKey('jars-filter-btn'),
                        onPressed: () => _openFilterSheet(context, cats),
                        icon: const Icon(Icons.tune_rounded, size: 18),
                        label: const Text('Bộ lọc'),
                      ),
                    ),
                  ],
                ),
                AnimatedSize(
                  duration: const Duration(milliseconds: 220),
                  curve: Curves.easeOutCubic,
                  alignment: Alignment.topLeft,
                  child: activeFilters == 0 && cats.isNotEmpty
                      ? const SizedBox(width: double.infinity)
                      : Padding(
                          padding: const EdgeInsets.only(top: 8),
                          child: Wrap(
                            spacing: 6,
                            runSpacing: 6,
                            children: [
                              if (filter != _JarFilter.all)
                                InputChip(
                                  visualDensity: VisualDensity.compact,
                                  label: Text(filter.label),
                                  onDeleted: () => setState(() => filter = _JarFilter.all),
                                ),
                              if (selectedCatName != null)
                                InputChip(
                                  visualDensity: VisualDensity.compact,
                                  label: Text(selectedCatName),
                                  onDeleted: () => setState(() => cat = null),
                                ),
                              if (activeFilters > 1)
                                ActionChip(
                                  visualDensity: VisualDensity.compact,
                                  label: const Text('Đặt lại'),
                                  onPressed: () => setState(() {
                                    filter = _JarFilter.all;
                                    cat = null;
                                  }),
                                ),
                              if (cats.isEmpty)
                                ActionChip(
                                  visualDensity: VisualDensity.compact,
                                  avatar: const Icon(Icons.auto_awesome_rounded, size: 16),
                                  label: const Text('Tạo danh mục gợi ý'),
                                  onPressed: () {
                                    final n = SavingsGoals.createSuggested(ref.read(storeProvider));
                                    showToast(context, n == 0 ? 'Đã có đủ danh mục gợi ý' : 'Đã tạo $n danh mục hũ — sửa tại Danh mục › Hũ');
                                  },
                                ),
                            ],
                          ),
                        ),
                ),
                const SizedBox(height: 12),
                AnimatedSwitcher(
                  duration: const Duration(milliseconds: 260),
                  child: jars.isEmpty
                      ? const Padding(
                          key: ValueKey('empty'),
                          padding: EdgeInsets.only(top: 24),
                          child: EmptyState(icon: Icons.search_off_rounded, title: 'Không có hũ phù hợp'),
                        )
                      : Column(
                          key: ValueKey('$filter|$cat|$q|$sort|${jars.length}'),
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            for (final (i, j) in jars.indexed)
                              Padding(
                                padding: const EdgeInsets.only(bottom: 10),
                                child: _JarCard(jar: j, plan: plans[j.id]!, category: f.category(j.categoryId), hide: hide).stagger(i),
                              ),
                          ],
                        ),
                ),
              ],
            ),
    );
  }

  Future<void> _openFilterSheet(BuildContext context, List<Category> cats) async {
    await showModalBottomSheet<void>(
      sheetAnimationStyle: kSheetAnim,
      context: context,
      isScrollControlled: true,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setSheet) {
          final scheme = Theme.of(ctx).colorScheme;
          final liveCats = ref.read(financeProvider).categories.where((c) => c.type == CatType.jar).toList();
          Widget chip(String label, bool on, VoidCallback onTap, {Color? color}) {
            final bg = color ?? scheme.primary;
            final fg = _onFill(bg);
            return Pressable(
              onTap: () {
                Haptic.selectionClick();
                onTap();
                setSheet(() {});
              },
              child: AnimatedContainer(
                duration: const Duration(milliseconds: 200),
                padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                decoration: BoxDecoration(
                  color: on ? bg : scheme.surfaceContainerHigh,
                  borderRadius: BorderRadius.circular(18),
                  border: Border.all(color: on ? bg : Colors.transparent),
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    if (on) ...[
                      Icon(Icons.check_rounded, size: 15, color: fg),
                      const SizedBox(width: 4),
                    ],
                    Text(
                      label,
                      style: TextStyle(fontSize: 13, fontWeight: FontWeight.w700, color: on ? fg : scheme.onSurface),
                    ),
                  ],
                ),
              ),
            );
          }

          return SafeArea(
            child: SingleChildScrollView(
              padding: const EdgeInsets.fromLTRB(16, 4, 16, 20),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      const Text('Bộ lọc hũ', style: TextStyle(fontSize: 18, fontWeight: FontWeight.w800)),
                      const Spacer(),
                      TextButton(
                        onPressed: () {
                          setState(() {
                            filter = _JarFilter.all;
                            cat = null;
                          });
                          setSheet(() {});
                        },
                        child: const Text('Đặt lại'),
                      ),
                    ],
                  ),
                  const SizedBox(height: 8),
                  Text('Trạng thái', style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w700, color: scheme.onSurfaceVariant)),
                  const SizedBox(height: 8),
                  Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    children: [
                      for (final v in _JarFilter.values) chip(v.label, filter == v, () => setState(() => filter = v)),
                    ],
                  ),
                  const SizedBox(height: 16),
                  Text('Danh mục', style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w700, color: scheme.onSurfaceVariant)),
                  const SizedBox(height: 8),
                  Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    children: [
                      chip('Mọi danh mục', cat == null, () => setState(() => cat = null)),
                      for (final c in liveCats)
                        chip(c.name, cat == c.id, () => setState(() => cat = cat == c.id ? null : c.id), color: hexColor(c.color, AppColors.warning)),
                      chip('Chưa phân loại', cat == _uncategorized, () => setState(() => cat = cat == _uncategorized ? null : _uncategorized), color: const Color(0xFF8D8D86)),
                      ActionChip(
                        avatar: const Icon(Icons.add_rounded, size: 16),
                        label: Text(liveCats.isEmpty ? 'Tạo danh mục gợi ý' : 'Danh mục mới'),
                        onPressed: () async {
                          if (liveCats.isEmpty) {
                            final n = SavingsGoals.createSuggested(ref.read(storeProvider));
                            if (ctx.mounted) showToast(ctx, n == 0 ? 'Đã có đủ danh mục gợi ý' : 'Đã tạo $n danh mục hũ');
                          } else {
                            await editCategory(ctx, ref, type: CatType.jar);
                          }
                          setSheet(() {});
                        },
                      ),
                    ],
                  ),
                  const SizedBox(height: 18),
                  SizedBox(
                    width: double.infinity,
                    child: FilledButton(onPressed: () => Navigator.pop(ctx), child: const Text('Áp dụng')),
                  ),
                ],
              ),
            ),
          );
        },
      ),
    );
  }
}

class _JarCard extends ConsumerWidget {
  const _JarCard({required this.jar, required this.plan, this.category, this.hide = false});
  final Jar jar;
  final JarPlan plan;
  final Category? category;
  final bool hide;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final f = ref.watch(financeProvider);
    final scheme = Theme.of(context).colorScheme;
    final j = jar;
    final rawColor = _jarColor(j);
    final color = _readableAccent(context, rawColor);
    final pctClamped = plan.percent == null ? null : plan.percent!.clamp(0, 999);
    return OpenCard(
      page: JarDetailPage(id: j.id),
      padding: const EdgeInsets.all(14),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Hero(
            tag: 'jar-${j.id}',
            child: JarFill(progress: plan.progress ?? (plan.saved > 0 ? 1 : 0), color: rawColor, size: 56),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Expanded(
                      child: Text(
                        j.name,
                        style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 15.5),
                      ),
                    ),
                    const SizedBox(width: 6),
                    if (j.priority == 3)
                      const Padding(
                        padding: EdgeInsets.only(right: 4, top: 2),
                        child: Icon(Icons.priority_high_rounded, size: 16, color: AppColors.expense),
                      ),
                    _StatusChip(plan, small: true),
                  ],
                ),
                const SizedBox(height: 2),
                Wrap(
                  spacing: 6,
                  runSpacing: 2,
                  children: [
                    Text(
                      category?.name ?? 'Chưa phân loại',
                      style: TextStyle(fontSize: 12, color: scheme.onSurfaceVariant),
                    ),
                    if (j.deadline != null && plan.status != JarStatus.completed)
                      Text(
                        '· Hạn ${Fmt.dateShort(j.deadline!)}',
                        style: TextStyle(fontSize: 12, color: plan.overdue ? AppColors.expense : scheme.onSurfaceVariant, fontWeight: plan.overdue ? FontWeight.w700 : FontWeight.w400),
                      ),
                  ],
                ),
                const SizedBox(height: 6),
                hide
                    ? Text(
                        _hiddenMoney,
                        style: TextStyle(color: color, fontSize: 18, fontWeight: FontWeight.w800),
                      )
                    : CountText(
                        values: [plan.saved],
                        text: (cv) => f.money(cv[0], j.currencyCode),
                        style: TextStyle(color: plan.saved < 0 ? AppColors.expense : color, fontSize: 18, fontWeight: FontWeight.w800),
                      ),
                const SizedBox(height: 4),
                if (plan.saved < 0)
                  const Text(
                    'Số dư âm — cần đối soát',
                    style: TextStyle(fontSize: 12, color: AppColors.expense, fontWeight: FontWeight.w700),
                  )
                else if (plan.hasTarget) ...[
                  if (!hide) ...[
                    Text(
                      'Mục tiêu ${f.money(plan.target, j.currencyCode)}',
                      style: TextStyle(fontSize: 12, color: scheme.onSurfaceVariant, fontWeight: FontWeight.w500),
                    ),
                    const SizedBox(height: 6),
                    ClipRRect(
                      borderRadius: BorderRadius.circular(6),
                      child: LinearProgressIndicator(
                        value: plan.progress,
                        minHeight: 7,
                        color: rawColor,
                        backgroundColor: rawColor.withValues(alpha: 0.16),
                      ),
                    ),
                    const SizedBox(height: 5),
                    Wrap(
                      spacing: 8,
                      runSpacing: 2,
                      children: [
                        Text(
                          '${pctClamped!.toStringAsFixed(0)}%',
                          style: TextStyle(fontSize: 12, color: color, fontWeight: FontWeight.w800),
                        ),
                        Text(
                          plan.remaining > 0
                              ? 'Còn thiếu ${f.money(plan.remaining, j.currencyCode)}'
                              : (plan.surplus > 0 ? 'Vượt ${f.money(plan.surplus, j.currencyCode)}' : 'Đã đủ mục tiêu'),
                          style: TextStyle(fontSize: 12, color: plan.remaining > 0 ? scheme.onSurfaceVariant : AppColors.income, fontWeight: FontWeight.w600),
                        ),
                      ],
                    ),
                  ],
                ] else
                  Text('Chưa đặt mục tiêu', style: TextStyle(fontSize: 12, color: scheme.onSurfaceVariant)),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

/// Phân bổ số dư hũ THỰC theo danh mục (gồm Chưa phân loại). Bấm một phần → lọc danh sách theo đúng Id danh mục.
/// Số dư âm (dữ liệu cũ) không đưa vào biểu đồ, báo riêng. Thiếu tỷ giá → báo chưa quy đổi.
class JarCategoryBreakdown extends ConsumerWidget {
  const JarCategoryBreakdown({super.key, required this.jars, this.selected, required this.onSelect, this.hide = false});
  final List<Jar> jars;
  final String? selected;
  final ValueChanged<String> onSelect;
  final bool hide;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final f = ref.watch(financeProvider);
    final scheme = Theme.of(context).colorScheme;
    final cats = {for (final c in f.categories.where((c) => c.type == CatType.jar)) c.id: c};
    final sums = <String, double>{};
    var negative = 0;
    final missing = <String>{};
    for (final j in jars) {
      final v = f.tryConvert(f.jarSaved(j.id), j.currencyCode, f.baseCurrency);
      if (v == null) {
        missing.add(j.currencyCode);
        continue;
      }
      if (v < 0) {
        negative++;
        continue;
      }
      final key = j.categoryId != null && cats.containsKey(j.categoryId) ? j.categoryId! : _uncategorized;
      sums[key] = (sums[key] ?? 0) + v;
    }
    final total = sums.values.fold(0.0, (a, b) => a + b);
    if (total <= 0) return const SizedBox.shrink();
    final entries = sums.entries.where((e) => e.value > 0).toList()..sort((a, b) => b.value.compareTo(a.value));
    Color colorOf(String k) => k == _uncategorized ? const Color(0xFF8D8D86) : hexColor(cats[k]?.color, AppColors.warning);
    String nameOf(String k) => k == _uncategorized ? 'Chưa phân loại' : cats[k]?.name ?? 'Chưa phân loại';
    return AppCard(
      padding: const EdgeInsets.fromLTRB(14, 12, 14, 12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            'Theo danh mục',
            style: TextStyle(fontWeight: FontWeight.w800, color: scheme.onSurface),
          ),
          const SizedBox(height: 10),
          ClipRRect(
            borderRadius: BorderRadius.circular(8),
            child: SizedBox(
              height: 14,
              child: Row(
                children: [
                  for (final e in entries)
                    Expanded(
                      flex: math.max(1, (e.value / total * 1000).round()),
                      child: GestureDetector(
                        onTap: () => onSelect(e.key),
                        child: AnimatedOpacity(
                          duration: const Duration(milliseconds: 200),
                          opacity: selected == null || selected == e.key ? 1 : 0.3,
                          child: Container(color: colorOf(e.key)),
                        ),
                      ),
                    ),
                ],
              ),
            ),
          ),
          const SizedBox(height: 8),
          for (final e in entries)
            InkWell(
              onTap: () => onSelect(e.key),
              borderRadius: BorderRadius.circular(8),
              child: Padding(
                padding: const EdgeInsets.symmetric(vertical: 4),
                child: Row(
                  children: [
                    Container(
                      width: 10,
                      height: 10,
                      decoration: BoxDecoration(color: colorOf(e.key), shape: BoxShape.circle),
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        nameOf(e.key),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(fontWeight: selected == e.key ? FontWeight.w800 : FontWeight.w500),
                      ),
                    ),
                    if (!hide) ...[
                      Flexible(
                        child: FittedBox(
                          fit: BoxFit.scaleDown,
                          child: Text(f.money(e.value), style: const TextStyle(fontWeight: FontWeight.w700)),
                        ),
                      ),
                      const SizedBox(width: 8),
                    ],
                    SizedBox(
                      width: 44,
                      child: Text(
                        '${(e.value / total * 100).toStringAsFixed(0)}%',
                        textAlign: TextAlign.end,
                        style: TextStyle(fontSize: 12, color: scheme.onSurfaceVariant),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          if (negative > 0 || missing.isNotEmpty)
            Padding(
              padding: const EdgeInsets.only(top: 6),
              child: Text(
                [
                  if (negative > 0) '$negative hũ số dư âm (dữ liệu cũ) không tính vào biểu đồ',
                  if (missing.isNotEmpty) 'Chưa quy đổi ${missing.join(', ')} (thiếu tỷ giá)',
                ].join(' · '),
                style: const TextStyle(fontSize: 11.5, color: AppColors.expense),
              ),
            ),
        ],
      ),
    );
  }
}

Future<void> editJar(BuildContext context, WidgetRef ref, Jar? j, {String? categoryId}) async {
  final f = ref.read(financeProvider);
  final store = ref.read(storeProvider);
  final hasHistory = j != null && store.all(E.jarTransactions).any((t) => t['jarId'] == j.id);
  final name = TextEditingController(text: j?.name);
  final target = TextEditingController(text: j == null || j.target <= 0 ? '' : amountText(j.target));
  final monthly = TextEditingController(text: j?.plannedMonthly == null ? '' : amountText(j!.plannedMonthly!));
  final url = TextEditingController(text: j?.productUrl);
  final note = TextEditingController(text: j?.note);
  var cat = j?.categoryId ?? categoryId;
  final initialCat = f.category(cat);
  var color = hexColor(j?.color ?? initialCat?.color, AppColors.palette[2]);
  var icon = j?.icon ?? initialCat?.icon ?? 'savings';
  var colorTouched = j != null; // hũ đã có màu riêng → không tự đổi theo danh mục
  var currency = j?.currencyCode ?? f.baseCurrency;
  DateTime? deadline = j?.deadline;
  var hasGoal = j?.hasSpendingGoal ?? false;
  var priority = j?.priority ?? 2;
  var remind = j?.remindEnabled ?? false;
  var showCustom = false;
  var showPlan = j != null && (j.hasSpendingGoal || j.plannedMonthly != null || j.productUrl != null || j.remindEnabled || j.priority != 2);
  await showModalBottomSheet(
    sheetAnimationStyle: kSheetAnim,
    context: context,
    isScrollControlled: true,
    builder: (ctx) => StatefulBuilder(
      builder: (ctx, set) {
        final cats = ref.read(financeProvider).categories.where((c) => c.type == CatType.jar).toList();
        final scheme = Theme.of(ctx).colorScheme;
        final currencies = f.currencies;
        return FormSheetBody(
          dirty: () =>
              [name.text, target.text, monthly.text, url.text, note.text, cat, color.toARGB32(), icon, currency, deadline, hasGoal, priority, remind].join('|'),
          listen: [name, target, monthly, url, note],
          dirtyMessage: 'Hũ chưa được lưu.',
          padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
          action: FormSaveButton(
            label: 'Lưu',
            onPressed: () {
              if (name.text.trim().isEmpty) return showToast(ctx, 'Nhập tên hũ', error: true);
              final t = parseAmount(target.text);
              final m = monthly.text.trim().isEmpty ? null : parseAmount(monthly.text);
              final u = url.text.trim();
              if (t < 0 || t > 1e15 || !t.isFinite) return showToast(ctx, 'Mục tiêu không hợp lệ (tối đa 1.000.000.000.000.000)', error: true);
              if (m != null && (m <= 0 || m > 1e15 || !m.isFinite)) {
                set(() {
                  showCustom = true;
                  showPlan = true;
                });
                return showToast(ctx, 'Mức tích luỹ mỗi tháng không hợp lệ', error: true);
              }
              if (u.isNotEmpty) {
                final p = Uri.tryParse(u);
                if (p == null || !p.isAbsolute || (p.scheme != 'http' && p.scheme != 'https')) {
                  set(() {
                    showCustom = true;
                    showPlan = true;
                  });
                  return showToast(ctx, 'Link phải bắt đầu bằng http:// hoặc https://', error: true);
                }
              }
              // Chỉ sửa thông tin kế hoạch / mô tả: không phát sinh nạp / rút / chi, lịch sử tiền giữ nguyên.
              store.put(E.savingsJars, {
                if (j != null) ...j.m,
                'name': name.text.trim(),
                'targetAmount': t,
                'currencyCode': currency,
                'deadline': deadline == null ? null : Fmt.isoDate(deadline!),
                'color': colorHex(color),
                'icon': icon,
                'categoryId': cat,
                'note': note.text.trim().isEmpty ? null : note.text.trim(),
                'hasSpendingGoal': hasGoal,
                'productUrl': u.isEmpty ? null : u,
                'priority': priority,
                'plannedMonthlyAmount': m,
                'remindEnabled': remind,
              });
              Navigator.pop(ctx);
            },
          ),
          children: [
            Row(
              children: [
                Expanded(
                  child: Text(j == null ? 'Tạo hũ tiết kiệm' : 'Sửa hũ', style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w700)),
                ),
                IconButton(
                  tooltip: 'Đóng biểu mẫu hũ',
                  icon: const Icon(Icons.close_rounded),
                  onPressed: () => Navigator.of(ctx).maybePop(),
                ),
              ],
            ),
            const SizedBox(height: 4),
            Text(
              'Tạo / sửa hũ không chuyển tiền. Chỉ nạp, rút hoặc thực hiện mục tiêu mới làm thay đổi số dư.',
              style: TextStyle(fontSize: 12, color: scheme.onSurfaceVariant),
            ),
            const SizedBox(height: 12),
            TextField(
              controller: name,
              maxLength: 100,
              decoration: const InputDecoration(labelText: 'Tên hũ', hintText: 'VD: Laptop mới, Du lịch Nhật', counterText: ''),
            ),
            const SizedBox(height: FormTokens.fieldGap),
            _JarAmountField(controller: target, label: 'Mục tiêu (tuỳ chọn)', suffix: f.currency(currency)?.symbol ?? currency),
            if (currencies.length > 1) ...[
              const SizedBox(height: FormTokens.fieldGap),
              DropdownButtonFormField<String>(
                initialValue: currency,
                decoration: const InputDecoration(labelText: 'Tiền tệ'),
                // Đã có lịch sử nạp/rút thì giữ tiền tệ (đổi sẽ làm sai nghĩa số dư cũ)
                onChanged: hasHistory ? null : (v) => set(() => currency = v ?? currency),
                items: [for (final c in currencies) DropdownMenuItem(value: c.code, child: Text('${c.code} (${c.symbol})'))],
              ),
            ],
            const SizedBox(height: FormTokens.fieldGap),
            Text(
              'Danh mục',
              style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w700, color: scheme.onSurfaceVariant),
            ),
            const SizedBox(height: 6),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                ChoiceChip(label: const Text('Chưa phân loại'), selected: cat == null, onSelected: (_) => set(() => cat = null)),
                for (final c in cats)
                  ChoiceChip(
                    avatar: Icon(iconOf(c.icon), size: 16, color: hexColor(c.color)),
                    label: Text(c.name),
                    selected: cat == c.id,
                    onSelected: (_) => set(() {
                      cat = c.id;
                      // Mặc định kế thừa màu / icon của danh mục (nếu người dùng chưa tự chọn màu riêng)
                      if (!colorTouched) {
                        color = hexColor(c.color, color);
                        icon = c.icon ?? icon;
                      }
                    }),
                  ),
                ActionChip(
                  avatar: const Icon(Icons.add_rounded, size: 16),
                  label: const Text('Danh mục mới'),
                  onPressed: () async {
                    final before = cats.map((c) => c.id).toSet();
                    await editCategory(ctx, ref, type: CatType.jar);
                    final added = ref.read(financeProvider).categories.where((c) => c.type == CatType.jar && !before.contains(c.id)).firstOrNull;
                    set(() {
                      if (added != null) cat = added.id;
                    });
                  },
                ),
              ],
            ),
            // Nhãn trên, giá trị dưới: màn hẹp / chữ lớn giá trị xuống dòng thay vì bị cắt "…".
            Pressable(
              onTap: () async {
                final d = await pickDateTime(ctx, deadline ?? DateTime.now().add(const Duration(days: 180)), withTime: false);
                set(() => deadline = d);
              },
              scale: 0.98,
              child: Padding(
                padding: const EdgeInsets.symmetric(vertical: 10),
                child: Row(
                  children: [
                    Icon(Icons.flag_rounded, color: scheme.primary),
                    const SizedBox(width: 14),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text('Hạn hoàn thành', style: TextStyle(fontSize: 12.5, color: scheme.onSurfaceVariant)),
                          Text(deadline == null ? 'Không đặt' : Fmt.date(deadline!), style: const TextStyle(fontWeight: FontWeight.w600)),
                        ],
                      ),
                    ),
                    const Icon(Icons.chevron_right_rounded),
                  ],
                ),
              ),
            ),
            const SizedBox(height: 4),
            Pressable(
              onTap: () => set(() => showCustom = !showCustom),
              child: Padding(
                padding: const EdgeInsets.symmetric(vertical: 8),
                child: Row(
                  children: [
                    Icon(Icons.tune_rounded, size: 18, color: _readableAccent(ctx, color)),
                    const SizedBox(width: 8),
                    const Expanded(
                      child: Text('Tuỳ chỉnh (màu, ghi chú, kế hoạch)', style: TextStyle(fontWeight: FontWeight.w700)),
                    ),
                    AnimatedRotation(turns: showCustom ? 0.5 : 0, duration: const Duration(milliseconds: 220), child: const Icon(Icons.expand_more_rounded)),
                  ],
                ),
              ),
            ),
            AnimatedSize(
              duration: const Duration(milliseconds: 260),
              curve: Curves.easeOutCubic,
              alignment: Alignment.topCenter,
              child: !showCustom
                  ? const SizedBox(width: double.infinity)
                  : Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        const SizedBox(height: 6),
                        ColorPickerRow(
                          value: color,
                          onChanged: (c) => set(() {
                            color = c;
                            colorTouched = true;
                          }),
                        ),
                        const SizedBox(height: 10),
                        TextField(
                          controller: note,
                          maxLength: 1000,
                          minLines: 1,
                          maxLines: 3,
                          decoration: const InputDecoration(labelText: 'Ghi chú', counterText: ''),
                        ),
                        const SizedBox(height: 8),
                        // Phần kế hoạch: thu gọn mặc định, mọi trường đều không bắt buộc
                        Pressable(
                          onTap: () => set(() => showPlan = !showPlan),
                          child: Padding(
                            padding: const EdgeInsets.symmetric(vertical: 8),
                            child: Row(
                              children: [
                                Icon(Icons.track_changes_rounded, size: 18, color: _readableAccent(ctx, color)),
                                const SizedBox(width: 8),
                                const Expanded(
                                  child: Text('Kế hoạch & mục tiêu (tuỳ chọn)', style: TextStyle(fontWeight: FontWeight.w700)),
                                ),
                                AnimatedRotation(turns: showPlan ? 0.5 : 0, duration: const Duration(milliseconds: 250), child: const Icon(Icons.expand_more_rounded)),
                              ],
                            ),
                          ),
                        ),
                        AnimatedSize(
                          duration: const Duration(milliseconds: 280),
                          curve: Curves.easeOutCubic,
                          alignment: Alignment.topCenter,
                          child: !showPlan
                              ? const SizedBox(width: double.infinity)
                              : Column(
                                  crossAxisAlignment: CrossAxisAlignment.stretch,
                                  children: [
                                    SwitchListTile(
                                      contentPadding: EdgeInsets.zero,
                                      value: hasGoal,
                                      onChanged: (v) => set(() => hasGoal = v),
                                      title: const Text('Có kế hoạch sử dụng tiền'),
                                      subtitle: const Text('Mua sắm / chi cho mục tiêu — hiện nút "Thực hiện mục tiêu"'),
                                    ),
                                    _JarAmountField(controller: monthly, label: 'Dự kiến tích luỹ mỗi tháng', suffix: f.currency(currency)?.symbol ?? currency),
                                    const SizedBox(height: 4),
                                    Text('Chỉ để dự báo — app không tự nạp tiền.', style: TextStyle(fontSize: 11.5, color: scheme.onSurfaceVariant)),
                                    const SizedBox(height: 10),
                                    TextField(
                                      controller: url,
                                      keyboardType: TextInputType.url,
                                      decoration: const InputDecoration(labelText: 'Link sản phẩm (https://…)'),
                                    ),
                                    const SizedBox(height: 10),
                                    Text(
                                      'Ưu tiên',
                                      style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w700, color: scheme.onSurfaceVariant),
                                    ),
                                    const SizedBox(height: 6),
                                    Wrap(
                                      spacing: 8,
                                      children: [
                                        for (final e in _priorityNames.entries)
                                          ChoiceChip(label: Text(e.value), selected: priority == e.key, onSelected: (_) => set(() => priority = e.key)),
                                      ],
                                    ),
                                    SwitchListTile(
                                      contentPadding: EdgeInsets.zero,
                                      value: remind,
                                      onChanged: (v) => set(() => remind = v),
                                      title: const Text('Nhắc tiến độ / hạn'),
                                      subtitle: const Text('Trước hạn 7 ngày, đúng hạn và kỳ nạp theo kế hoạch tháng'),
                                    ),
                                  ],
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

/// Ô nhập số tiền có dòng xem trước đầy đủ bên dưới, ngắt theo nhóm chữ số để không cắt hay rút gọn.
class _JarAmountField extends StatelessWidget {
  const _JarAmountField({required this.controller, required this.label, required this.suffix});
  final TextEditingController controller;
  final String label;
  final String suffix;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(label, style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w700, color: scheme.onSurfaceVariant)),
        const SizedBox(height: 6),
        TextField(
          controller: controller,
          keyboardType: const TextInputType.numberWithOptions(decimal: true),
          inputFormatters: const [ThousandsInputFormatter()],
          maxLines: 1,
          style: const TextStyle(fontSize: 22, fontWeight: FontWeight.w800),
          decoration: InputDecoration(hintText: '0', suffixText: suffix),
        ),
        ValueListenableBuilder<TextEditingValue>(
          valueListenable: controller,
          builder: (_, val, _) {
            final raw = val.text.trim();
            if (raw.isEmpty) return const SizedBox.shrink();
            final parsed = parseAmount(raw);
            final over = parsed > 1e15 || !parsed.isFinite;
            // Chèn zero-width space sau dấu '.' để tự xuống dòng đúng ranh giới nhóm chữ số.
            final preview = '${raw.replaceAll('.', '.\u200B')} $suffix';
            return Padding(
              padding: const EdgeInsets.only(top: 4, left: 2),
              child: Text(
                over ? 'Giá trị vượt giới hạn cho phép ($preview)' : preview,
                style: TextStyle(
                  fontSize: 12.5,
                  fontWeight: FontWeight.w600,
                  color: over ? AppColors.expense : scheme.onSurfaceVariant,
                ),
              ),
            );
          },
        ),
      ],
    );
  }
}

/// Chi tiết hũ, có thể mở sẵn bảng "Nạp tiền" một lần (nút "Nạp hũ" của widget). Chỉ mở bảng nhập — không tự nạp;
/// hũ đã xoá / đang lưu trữ → chỉ hiện chi tiết (kèm giải thích sẵn có), không mở bảng.
class JarDetailRoute extends ConsumerStatefulWidget {
  const JarDetailRoute({super.key, required this.id, this.openDeposit = false});
  final String id;
  final bool openDeposit;

  @override
  ConsumerState<JarDetailRoute> createState() => _JarDetailRouteState();
}

class _JarDetailRouteState extends ConsumerState<JarDetailRoute> {
  @override
  void initState() {
    super.initState();
    if (!widget.openDeposit) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      final rec = ref.read(storeProvider).get(E.savingsJars, widget.id);
      if (rec == null || Jar(rec).isClosed) return;
      JarDetailPage(id: widget.id)._deposit(context, ref, Jar(rec));
    });
  }

  @override
  Widget build(BuildContext context) => JarDetailPage(id: widget.id);
}

class JarDetailPage extends ConsumerWidget {
  const JarDetailPage({super.key, required this.id});
  final String id;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final f = ref.watch(financeProvider);
    final store = ref.watchTables(_jarTables);
    final rec = store.get(E.savingsJars, id);
    if (rec == null)
      return Scaffold(
        appBar: AppBar(),
        body: const Center(child: Text('Hũ đã bị xoá')),
      );
    final j = Jar(rec);
    final saved = f.jarSaved(id);
    final available = JarLedger.balanceUnits(store, id);
    final negative = available < BigInt.zero;
    final color = _jarColor(j);
    final decimals = f.currency(j.currencyCode)?.decimals ?? 0;
    final plan = SavingsGoals.plan(j, saved, decimals: decimals);
    final history = store.all(E.jarTransactions).map(JarTxn.new).where((x) => x.jarId == id).toList()..sort((a, b) => b.occurredAt.compareTo(a.occurredAt));
    final linkedTx = store.all(E.transactions).map(Txn.new).where((t) => t.jarId == id).toList();
    final session = ref.watch(sessionProvider);
    final scheme = Theme.of(context).colorScheme;
    final cat = f.category(j.categoryId);
    final hide = jarHideMoney(store);
    final daysLeft = j.deadline == null ? null : DateTime(j.deadline!.year, j.deadline!.month, j.deadline!.day).difference(dateOnly(DateTime.now())).inDays;
    final money = (double v) => hide ? _hiddenMoney : f.money(v, j.currencyCode);
    // Rút bị khoá khi hũ hết tiền / âm (giải thích ngay dưới nút); nạp luôn được (kể cả để bù âm), trừ hũ đang lưu trữ.
    final withdrawHint = negative
        ? 'Hũ đang âm — tạm khoá rút và chi. Nạp bù để mở lại.'
        : (available == BigInt.zero ? 'Hũ chưa có tiền — nạp trước khi rút.' : null);
    final depositHint = j.isClosed ? 'Hũ đang lưu trữ — bỏ lưu trữ để nạp thêm.' : null;

    return Scaffold(
      appBar: AppBar(
        title: const Text('Chi tiết hũ'),
        actions: [
          _hideToggle(ref, hide),
          if (session.isLoggedIn)
            IconButton(
              tooltip: 'Khoe lên bảng tin',
              onPressed: () => context.push('/feed/compose', extra: {'jarId': id}),
              icon: const Icon(Icons.share_rounded),
            ),
          IconButton(tooltip: 'Sửa', onPressed: () => editJar(context, ref, j), icon: const Icon(Icons.edit_rounded)),
          PopupMenuButton<String>(
            onSelected: (v) async {
              if (v == 'audit') {
                showJarAuditSheet(context, id);
              } else if (v == 'archive') {
                store.put(E.savingsJars, {...j.m, 'isClosed': !j.isClosed});
              } else if (v == 'delete') {
                if (await confirm(
                  context,
                  'Xoá hũ "${j.name}"?',
                  message: 'Lịch sử nạp / rút của hũ cũng bị xoá; số tiền còn trong hũ trở lại tài khoản nguồn. Khoản chi đã thực hiện từ hũ vẫn giữ trong giao dịch.',
                  danger: true,
                  ok: 'Xoá',
                )) {
                  store.remove(E.savingsJars, id);
                  if (context.mounted) context.pop();
                }
              }
            },
            itemBuilder: (_) => [
              const PopupMenuItem(value: 'audit', child: Text('Đối soát số dư')),
              PopupMenuItem(value: 'archive', child: Text(j.isClosed ? 'Bỏ lưu trữ' : 'Lưu trữ hũ')),
              const PopupMenuItem(
                value: 'delete',
                child: Text('Xoá hũ', style: TextStyle(color: AppColors.expense)),
              ),
            ],
          ),
        ],
      ),
      body: SafeArea(
        top: false,
        child: ListView(
          padding: const EdgeInsets.fromLTRB(16, 4, 16, 48),
          children: [
            Padding(
              padding: const EdgeInsets.only(bottom: 10),
              child: Text(
                j.name,
                style: const TextStyle(fontSize: 20, fontWeight: FontWeight.w800),
              ),
            ),
            JarRejectionsCard(jar: j),
          if (negative)
            Padding(
              padding: const EdgeInsets.only(bottom: 10),
              child: AppCard(
                key: const ValueKey('jar-negative-warning'),
                color: AppColors.expense.withValues(alpha: 0.12),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        const Icon(Icons.warning_amber_rounded, color: AppColors.expense),
                        const SizedBox(width: 10),
                        Expanded(
                          child: Text('Hũ đang âm ${money(-JarLedger.toDouble(available))}', style: const TextStyle(fontWeight: FontWeight.w800)),
                        ),
                      ],
                    ),
                    const SizedBox(height: 4),
                    const Text(
                      'Do dữ liệu cũ hoặc thao tác cùng lúc trên nhiều thiết bị. App không tự đưa về 0 hay xoá dữ liệu; rút và chi tạm khoá, vẫn nạp bù được.',
                      style: TextStyle(fontSize: 12.5),
                    ),
                    Align(
                      alignment: Alignment.centerRight,
                      child: TextButton.icon(
                        onPressed: () => showJarAuditSheet(context, id),
                        icon: const Icon(Icons.fact_check_rounded, size: 18),
                        label: const Text('Xem đối soát'),
                      ),
                    ),
                  ],
                ),
              ).fx().fadeIn(),
            ),
          // Banner số dư khả dụng (theo Global Banner) + nạp / rút. Mục tiêu & tiến độ nằm ở thẻ riêng bên dưới.
          BannerBuilder(
            builder: (context, t) => AppCard(
              gradient: t.gradient,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Expanded(
                        child: Text('Số dư khả dụng', style: TextStyle(color: t.mutedForeground)),
                      ),
                      _StatusChip(plan, small: true, onBannerColor: t.foreground),
                    ],
                  ),
                  FittedBox(
                    fit: BoxFit.scaleDown,
                    alignment: Alignment.centerLeft,
                    child: hide
                        ? Text(
                            _hiddenMoney,
                            style: TextStyle(fontSize: 30, fontWeight: FontWeight.w900, color: t.foreground),
                          )
                        : AnimatedAmount(
                            value: saved,
                            format: (v) => f.money(v, j.currencyCode),
                            style: TextStyle(fontSize: 30, fontWeight: FontWeight.w900, color: negative ? AppColors.expense : t.foreground),
                          ),
                  ),
                  Text(
                    [cat?.name ?? 'Chưa phân loại', j.currencyCode].join(' · '),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(fontSize: 12, color: t.mutedForeground),
                  ),
                  const SizedBox(height: 12),
                  LayoutBuilder(
                    builder: (_, box) {
                      final stack = box.maxWidth < 250 || MediaQuery.textScalerOf(context).scale(1) > 1.25;
                      final withdrawBtn = OutlinedButton.icon(
                        key: const ValueKey('jar-withdraw'),
                        style: OutlinedButton.styleFrom(
                          foregroundColor: t.foreground,
                          side: BorderSide(color: t.foreground.withValues(alpha: 0.5)),
                          minimumSize: const Size.fromHeight(46),
                        ),
                        onPressed: withdrawHint == null ? () => showJarMoveSheet(context, jarId: id, deposit: false) : null,
                        icon: const Icon(Icons.remove_rounded),
                        label: const Text('Rút'),
                      );
                      final depositBtn = FilledButton.icon(
                        key: const ValueKey('jar-deposit'),
                        style: FilledButton.styleFrom(minimumSize: const Size.fromHeight(46)),
                        onPressed: depositHint == null ? () => _deposit(context, ref, j) : null,
                        icon: const Icon(Icons.add_rounded),
                        label: const Text('Nạp'),
                      );
                      if (stack) {
                        return Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [depositBtn, const SizedBox(height: 8), withdrawBtn],
                        );
                      }
                      return Row(
                        children: [
                          Expanded(child: withdrawBtn),
                          const SizedBox(width: 10),
                          Expanded(child: depositBtn),
                        ],
                      );
                    },
                  ),
                  AnimatedSize(
                    duration: const Duration(milliseconds: 220),
                    curve: Curves.easeOutCubic,
                    alignment: Alignment.topCenter,
                    child: withdrawHint == null && depositHint == null
                        ? const SizedBox(width: double.infinity)
                        : Padding(
                            padding: const EdgeInsets.only(top: 8),
                            child: Text(
                              [?withdrawHint, ?depositHint].join(' '),
                              style: TextStyle(fontSize: 12.5, color: t.foreground, fontWeight: FontWeight.w600),
                            ),
                          ),
                  ),
                ],
              ),
            ),
          ),
          const SizedBox(height: 12),
          // Thẻ mục tiêu & tiến độ (không nhầm mục tiêu là số dư)
          Builder(
            builder: (context) {
              final accent = _readableAccent(context, color);
              final compact = MediaQuery.sizeOf(context).width < 360 || MediaQuery.textScalerOf(context).scale(1) > 1.2;
              final jarGraphic = Hero(
                tag: 'jar-$id',
                child: JarFill(progress: plan.progress ?? (saved > 0 ? 1 : 0), color: color, size: compact ? 72 : 92),
              );
              final goalInfo = Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text('Mục tiêu', style: TextStyle(fontSize: 12, color: scheme.onSurfaceVariant)),
                  if (plan.hasTarget) ...[
                    Text(
                      money(plan.target),
                      style: TextStyle(fontSize: 20, fontWeight: FontWeight.w800, color: accent),
                    ),
                    if (!hide) ...[
                      const SizedBox(height: 8),
                      ClipRRect(
                        borderRadius: BorderRadius.circular(8),
                        child: TweenAnimationBuilder<double>(
                          tween: Tween(begin: 0, end: plan.progress!),
                          duration: const Duration(milliseconds: 1000),
                          curve: Curves.easeOutCubic,
                          builder: (_, v, _) => LinearProgressIndicator(value: v, minHeight: 10, color: color, backgroundColor: color.withValues(alpha: 0.15)),
                        ),
                      ),
                      const SizedBox(height: 6),
                      Wrap(
                        spacing: 6,
                        children: [
                          Text(
                            'Tiến độ ${math.max(0, math.min(plan.percent!, 100)).toStringAsFixed(1)}%',
                            style: TextStyle(fontWeight: FontWeight.w800, color: accent),
                          ),
                          if (plan.surplus > 0)
                            Text(
                              'vượt ${money(plan.surplus)}',
                              style: const TextStyle(fontSize: 12, color: AppColors.income, fontWeight: FontWeight.w700),
                            ),
                        ],
                      ),
                    ],
                  ] else
                    Text('Không đặt mục tiêu — tích luỹ tự do', style: TextStyle(fontSize: 13, color: scheme.onSurfaceVariant)),
                ],
              );
              return Container(
                padding: const EdgeInsets.fromLTRB(16, 14, 16, 16),
                decoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(AppRadius.xl),
                  gradient: LinearGradient(
                    begin: Alignment.topCenter,
                    end: Alignment.bottomCenter,
                    colors: [color.withValues(alpha: 0.18), color.withValues(alpha: 0.04)],
                  ),
                  border: Border.all(color: color.withValues(alpha: 0.25)),
                ),
                child: compact
                    ? Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [Center(child: jarGraphic), const SizedBox(height: 12), goalInfo],
                      )
                    : Row(
                        children: [
                          jarGraphic,
                          const SizedBox(width: 14),
                          Expanded(child: goalInfo),
                        ],
                      ),
              );
            },
          ),
          const SizedBox(height: 12),
          if (plan.hasTarget || j.deadline != null)
            Builder(
              builder: (context) {
                final accent = _readableAccent(context, color);
                final stack = MediaQuery.sizeOf(context).width < 360 || MediaQuery.textScalerOf(context).scale(1) > 1.25;
                final statRemain = plan.hasTarget
                    ? _Stat(
                        icon: Icons.flag_rounded,
                        label: plan.remaining <= 0 ? 'Đã đủ tiền' : 'Còn thiếu',
                        value: plan.remaining <= 0 ? '🎉' : money(plan.remaining),
                        color: accent,
                      )
                    : null;
                final statDeadline = j.deadline != null
                    ? _Stat(
                        icon: Icons.event_rounded,
                        label: 'Hạn ${Fmt.dateShort(j.deadline!)}',
                        value: plan.status == JarStatus.completed
                            ? 'Đã xong'
                            : daysLeft! > 0
                            ? 'Còn $daysLeft ngày'
                            : (daysLeft == 0 ? 'Hôm nay' : (plan.overdue ? 'Quá hạn' : 'Đã qua')),
                        color: plan.overdue ? AppColors.expense : accent,
                      )
                    : null;
                if (stack) {
                  return Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      if (statRemain != null) Row(children: [statRemain]),
                      if (statRemain != null && statDeadline != null) const SizedBox(height: 8),
                      if (statDeadline != null) Row(children: [statDeadline]),
                    ],
                  );
                }
                return Row(
                  children: [
                    if (statRemain != null) statRemain,
                    if (statRemain != null && statDeadline != null) const SizedBox(width: 8),
                    if (statDeadline != null) statDeadline,
                  ],
                );
              },
            ),
          if (plan.hasTarget && plan.remaining > 0 && plan.status != JarStatus.completed && !hide) ...[
            const SizedBox(height: 8),
            _PlanCard(plan: plan, money: money, color: color),
          ],
          const SizedBox(height: 12),
          _GoalActionsBar(jar: j, plan: plan, linked: linkedTx, locked: negative),
          if (j.note != null || j.productUrl != null || j.priority != 2 || j.completedAt != null)
            Padding(
              padding: const EdgeInsets.only(top: 12),
              child: AppCard(
                padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 4),
                child: Column(
                  children: [
                    if (j.completedAt != null)
                      InfoTile(
                        icon: Icons.verified_rounded,
                        label: 'Hoàn thành',
                        value: [Fmt.date(j.completedAt!), if (j.actualCost != null) 'chi ${money(j.actualCost!)}'].join(' · '),
                        color: color,
                      ),
                    if (j.priority != 2) InfoTile(icon: Icons.low_priority_rounded, label: 'Ưu tiên', value: _priorityNames[j.priority]!, color: color),
                    if (j.productUrl != null)
                      InfoTile(
                        icon: Icons.link_rounded,
                        label: 'Link sản phẩm (chạm để sao chép)',
                        value: j.productUrl!,
                        color: color,
                        onTap: () {
                          Clipboard.setData(ClipboardData(text: j.productUrl!));
                          showToast(context, 'Đã sao chép link');
                        },
                      ),
                    if (j.note != null) InfoTile(icon: Icons.notes_rounded, label: 'Ghi chú', value: j.note!, color: color),
                  ],
                ),
              ),
            ),
          SectionTitle(
            'Lịch sử',
            trailing: history.isEmpty ? null : Text('${history.length} lần', style: TextStyle(fontSize: 12, color: scheme.onSurfaceVariant)),
          ),
          if (history.isEmpty)
            Padding(
              padding: const EdgeInsets.all(24),
              child: Center(
                child: Text('Chưa có lần nạp/rút nào', style: TextStyle(color: scheme.onSurfaceVariant)),
              ),
            ),
          for (final (i, h) in history.indexed) ...[
            if (i == 0 || !_sameDay(history[i - 1].occurredAt, h.occurredAt))
              Padding(
                padding: const EdgeInsets.fromLTRB(4, 6, 4, 6),
                child: Text(
                  _dayLabel(h.occurredAt),
                  style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w700, color: scheme.onSurfaceVariant),
                ),
              ),
            _HistoryRow(h: h, jar: j, linkedTx: linkedTx, hide: hide, pending: store.isDirty(E.jarTransactions, h.id)).stagger(i),
          ],
        ],
      ),
      ),
    );
  }

  static bool _sameDay(DateTime a, DateTime b) => a.year == b.year && a.month == b.month && a.day == b.day;

  static String _dayLabel(DateTime d) {
    final today = dateOnly(DateTime.now());
    final day = dateOnly(d);
    final diff = today.difference(day).inDays;
    return diff == 0 ? 'Hôm nay' : (diff == 1 ? 'Hôm qua' : Fmt.date(d));
  }

  /// Nạp: sheet dùng chung; đạt mục tiêu sau khi nạp → chúc mừng (so số dư thật trước / sau khi ghi).
  Future<void> _deposit(BuildContext context, WidgetRef ref, Jar j) async {
    final store = ref.read(storeProvider);
    final before = JarLedger.balance(store, j.id);
    if (!await showJarMoveSheet(context, jarId: j.id, deposit: true)) return;
    final after = JarLedger.balance(store, j.id);
    if (j.target > 0 && before < j.target && after >= j.target) {
      ref.read(notifierProvider).show('Chúc mừng! 🎉', 'Hũ "${j.name}" đã đạt mục tiêu', kind: NotifyKind.finance);
    }
  }
}

/// Dự báo theo kế hoạch tháng + số cần mỗi kỳ để kịp hạn (chỉ là kế hoạch, không cam kết).
class _PlanCard extends StatelessWidget {
  const _PlanCard({required this.plan, required this.money, required this.color});
  final JarPlan plan;
  final String Function(double) money;
  final Color color;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final lines = <(IconData, String)>[
      if (plan.periodsByPlan != null)
        (Icons.trending_up_rounded, 'Với ${money(plan.monthly!)}/tháng: cần khoảng ${SavingsGoals.periodsText(plan.periodsByPlan!)} nữa')
      else
        (Icons.edit_calendar_rounded, 'Chưa có kế hoạch tích luỹ tháng — đặt trong Sửa › Kế hoạch để xem dự báo'),
      if (plan.periodsToDeadline != null)
        plan.periodsToDeadline == 0
            ? (Icons.warning_amber_rounded, 'Đã hết hạn — cần bổ sung ngay ${money(plan.perPeriodForDeadline!)}')
            : (Icons.event_repeat_rounded, 'Để kịp hạn: ${money(plan.perPeriodForDeadline!)} mỗi tháng × ${plan.periodsToDeadline} kỳ'),
    ];
    return AppCard(
      padding: const EdgeInsets.fromLTRB(14, 12, 14, 12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          for (final (icon, text) in lines)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 3),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Icon(icon, size: 16, color: color),
                  const SizedBox(width: 8),
                  Expanded(child: Text(text, style: const TextStyle(fontSize: 13))),
                ],
              ),
            ),
          Text('Dự báo dựa trên kế hoạch, kỳ nạp mỗi tháng tính từ hôm nay.', style: TextStyle(fontSize: 11, color: scheme.onSurfaceVariant)),
        ],
      ),
    );
  }
}

/// Nút nghiệp vụ theo trạng thái: thực hiện mục tiêu / đánh dấu hoàn thành / hoàn tác.
class _GoalActionsBar extends ConsumerWidget {
  const _GoalActionsBar({required this.jar, required this.plan, required this.linked, this.locked = false});
  final Jar jar;
  final JarPlan plan;
  final List<Txn> linked;

  /// Hũ âm: khoá chi từ hũ (vẫn hoàn tác được).
  final bool locked;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final color = _jarColor(jar);
    if (plan.status == JarStatus.completed) {
      return OutlinedButton.icon(
        style: OutlinedButton.styleFrom(minimumSize: const Size.fromHeight(48)),
        onPressed: () async {
          final spent = jar.completionOperationId != null;
          if (await confirm(
            context,
            'Hoàn tác thực hiện mục tiêu?',
            message: spent
                ? 'Xoá khoản chi và lần rút hũ của lần thực hiện này: tiền trở lại hũ, chi tiêu giảm tương ứng.'
                : 'Bỏ trạng thái hoàn thành. Tiền trong hũ và giao dịch không đổi.',
            ok: 'Hoàn tác',
          )) {
            GoalActions.undo(ref.read(storeProvider), jar);
          }
        },
        icon: const Icon(Icons.undo_rounded),
        label: const Text('Hoàn tác hoàn thành'),
      );
    }
    if (locked) {
      return Text(
        'Thực hiện mục tiêu (chi từ hũ) tạm khoá khi hũ đang âm.',
        style: TextStyle(fontSize: 12.5, color: Theme.of(context).colorScheme.onSurfaceVariant),
      );
    }
    final suggest = plan.status == JarStatus.reached;
    if (!jar.hasSpendingGoal && !suggest) {
      return TextButton.icon(
        onPressed: () => showFulfillSheet(context, ref, jar),
        icon: const Icon(Icons.task_alt_rounded),
        label: const Text('Đánh dấu hoàn thành / thực hiện'),
      );
    }
    return Pressable(
      onTap: () => showFulfillSheet(context, ref, jar),
      child: Container(
        height: 54,
        alignment: Alignment.center,
        padding: const EdgeInsets.symmetric(horizontal: 14),
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(18),
          gradient: LinearGradient(colors: [heroOf(color), accentOf(heroOf(color), hue: 20)]),
          boxShadow: [BoxShadow(color: color.withValues(alpha: 0.35), blurRadius: 14, offset: const Offset(0, 5))],
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Icon(Icons.shopping_bag_rounded, color: Colors.white),
            const SizedBox(width: 8),
            Flexible(
              child: FittedBox(
                fit: BoxFit.scaleDown,
                child: Text(
                  suggest ? 'Đã đủ tiền — Thực hiện mục tiêu' : 'Thực hiện mục tiêu',
                  style: const TextStyle(color: Colors.white, fontWeight: FontWeight.w800, fontSize: 15),
                ),
              ),
            ),
          ],
        ),
      ),
    ).animate(target: suggest ? 1 : 0).shimmer(duration: 1400.ms, color: Colors.white24);
  }
}

class _HistoryRow extends ConsumerWidget {
  const _HistoryRow({required this.h, required this.jar, required this.linkedTx, this.hide = false, this.pending = false});
  final JarTxn h;
  final Jar jar;
  final List<Txn> linkedTx;
  final bool hide;

  /// Chưa đồng bộ lên máy chủ.
  final bool pending;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final f = ref.watch(financeProvider);
    final store = ref.read(storeProvider);
    final scheme = Theme.of(context).colorScheme;
    final spend = h.operationId != null;
    final c = spend ? const Color(0xFF8E4EC6) : (h.amount >= 0 ? AppColors.income : AppColors.expense);
    final kind = h.amount >= 0 ? 'nạp' : 'rút';
    final title = spend
        ? (linkedTx.any((t) => t.operationId == h.operationId && -h.amount == t.amount) ? 'Chi thực hiện mục tiêu' : 'Rút phần dư (thực hiện mục tiêu)')
        : (h.note?.isNotEmpty == true ? h.note! : (h.amount >= 0 ? 'Nạp vào hũ' : 'Rút khỏi hũ'));

    Future<void> onMenu(String v) async {
      if (v == 'edit') {
        await showJarMoveSheet(context, jarId: jar.id, deposit: h.amount >= 0, editId: h.id);
        return;
      }
      // Xoá: giữ khoá hũ từ trước hộp xác nhận (không chen thao tác khác), kiểm tra lại số dư lúc ghi.
      final err = await JarLedger.guard(jar.id, () async {
        final pre = JarLedger.checkDelete(store, h.id);
        if (pre != null) return pre;
        final acc = f.account(h.accountId)?.name;
        final amt = hide ? _hiddenMoney : f.money(h.amount.abs(), jar.currencyCode);
        final ok = await confirm(
          context,
          'Xoá lần $kind này?',
          message: h.amount >= 0
              ? 'Số dư hũ giảm $amt${acc == null ? '' : ', tài khoản "$acc" được hoàn lại $amt'}. Không ảnh hưởng thu / chi.'
              : 'Số dư hũ tăng lại $amt${acc == null ? '' : ', tài khoản "$acc" giảm $amt'}. Không ảnh hưởng thu / chi.',
          danger: true,
          ok: 'Xoá',
        );
        if (!ok) return null;
        final again = JarLedger.checkDelete(store, h.id); // số dư có thể đổi trong lúc hộp thoại mở
        if (again != null) return again;
        store.remove(E.jarTransactions, h.id);
        return null;
      });
      if (err != null && context.mounted) showToast(context, err, error: true);
    }

    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: AppCard(
        padding: const EdgeInsets.fromLTRB(12, 10, 4, 10),
        child: Row(
          children: [
            Container(
              width: 40,
              height: 40,
              decoration: BoxDecoration(color: c.withValues(alpha: 0.15), borderRadius: BorderRadius.circular(13)),
              child: Icon(spend ? Icons.shopping_bag_rounded : (h.amount >= 0 ? Icons.south_west_rounded : Icons.north_east_rounded), color: c, size: 20),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    title,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(fontWeight: FontWeight.w700),
                  ),
                  Text(
                    [Fmt.time(h.occurredAt), f.account(h.accountId)?.name, if (spend) 'chỉ hoàn tác tại đây'].whereType<String>().join(' · '),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(fontSize: 12, color: scheme.onSurfaceVariant),
                  ),
                  if (pending)
                    Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(Icons.cloud_upload_outlined, size: 13, color: scheme.primary),
                        const SizedBox(width: 3),
                        Flexible(
                          child: Text(
                            'Chờ đồng bộ',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(fontSize: 11, color: scheme.primary),
                          ),
                        ),
                      ],
                    ),
                ],
              ),
            ),
            Flexible(
              child: FittedBox(
                fit: BoxFit.scaleDown,
                child: Text(
                  hide ? _hiddenMoney : f.money(h.amount, jar.currencyCode, true),
                  style: TextStyle(fontWeight: FontWeight.w800, color: c),
                ),
              ),
            ),
            if (spend)
              const SizedBox(width: 12)
            else
              PopupMenuButton<String>(
                tooltip: 'Thao tác',
                icon: const Icon(Icons.more_vert_rounded, size: 20),
                onSelected: onMenu,
                itemBuilder: (_) => [
                  PopupMenuItem(value: 'edit', child: Text('Sửa lần $kind')),
                  PopupMenuItem(
                    value: 'delete',
                    child: Text('Xoá lần $kind', style: const TextStyle(color: AppColors.expense)),
                  ),
                ],
              ),
          ],
        ),
      ),
    );
  }
}

/// Màn "Thực hiện mục tiêu": chi từ hũ / chỉ đánh dấu hoàn thành / liên kết chi tiêu đã ghi.
Future<void> showFulfillSheet(BuildContext context, WidgetRef ref, Jar j) => showModalBottomSheet<void>(
  sheetAnimationStyle: kSheetAnim,
  context: context,
  isScrollControlled: true,
  builder: (_) => _FulfillSheet(jar: j),
);

class _FulfillSheet extends ConsumerStatefulWidget {
  const _FulfillSheet({required this.jar});
  final Jar jar;

  @override
  ConsumerState<_FulfillSheet> createState() => _FulfillSheetState();
}

class _FulfillSheetState extends ConsumerState<_FulfillSheet> {
  // Một Id nghiệp vụ cho cả lần mở màn → bấm Lưu nhiều lần / gửi lại vẫn là một nghiệp vụ
  final operationId = GoalActions.newOperationId();
  int mode = 0; // 0 chi từ hũ, 1 chỉ đánh dấu, 2 liên kết giao dịch có sẵn
  late final amount = TextEditingController(text: amountText(_defaultAmount()));
  final note = TextEditingController();
  Account? account;
  Category? category;
  DateTime at = DateTime.now();
  bool withdrawRest = false;
  String? linkId;
  bool saving = false;
  late final int epoch = ref.read(storeProvider).epoch;

  double _defaultAmount() {
    final f = ref.read(financeProvider);
    final saved = f.jarSaved(widget.jar.id);
    return widget.jar.target > 0 ? math.min(widget.jar.target, saved) : saved;
  }

  @override
  void initState() {
    super.initState();
    final f = ref.read(financeProvider);
    account = f.accounts.where((a) => !a.isArchived && a.currencyCode == widget.jar.currencyCode).firstOrNull;
  }

  @override
  void dispose() {
    amount.dispose();
    note.dispose();
    super.dispose();
  }

  void _save() {
    if (saving) return;
    saving = true; // khoá đồng bộ trước mọi bước khác: chạm 2 lần trong cùng khung hình chỉ ghi một nghiệp vụ
    final store = ref.read(storeProvider);
    if (store.epoch != epoch) {
      Navigator.pop(context);
      return;
    }
    final f = ref.read(financeProvider);
    final j = Jar(store.get(E.savingsJars, widget.jar.id) ?? widget.jar.m);
    String? err;
    if (mode == 0) {
      final v = parseAmount(amount.text);
      // Phần dư tính lại từ sổ ngay lúc lưu (đơn vị nguyên, không sai số) — không dùng số dư lúc mở màn.
      final restU = JarLedger.balanceUnits(store, j.id) - (JarLedger.units(v) ?? BigInt.zero);
      final rest = withdrawRest && restU > BigInt.zero ? JarLedger.toDouble(restU) : 0.0;
      err = GoalActions.spend(
        store,
        f,
        j,
        operationId: operationId,
        amount: v,
        accountId: account?.id ?? '',
        expenseCategoryId: category?.id,
        at: at,
        note: note.text,
        withdrawRemainder: rest,
        epoch: epoch,
      );
    } else if (mode == 1) {
      final v = amount.text.trim().isEmpty ? null : parseAmount(amount.text);
      GoalActions.markCompleted(store, j, actualCost: v, at: at);
    } else {
      err = linkId == null ? 'Chọn giao dịch cần liên kết' : GoalActions.linkExisting(store, f, j, linkId!);
    }
    if (err != null) {
      saving = false;
      return showToast(context, err, error: true);
    }
    setState(() {});
    Haptic.mediumImpact();
    Navigator.pop(context);
    showToast(context, mode == 0 ? 'Đã ghi chi từ hũ "${j.name}" 🎉' : 'Đã hoàn thành "${j.name}" 🎉');
  }

  @override
  Widget build(BuildContext context) {
    final f = ref.watch(financeProvider);
    final scheme = Theme.of(context).colorScheme;
    final j = widget.jar;
    final saved = f.jarSaved(j.id);
    final v = parseAmount(amount.text);
    final rest = math.max(0.0, saved - v);
    final short = v - saved;
    final hide = jarHideMoney(ref.read(storeProvider));
    final money = (double x) => hide ? _hiddenMoney : f.money(x, j.currencyCode);
    final accounts = f.accounts.where((a) => !a.isArchived && a.currencyCode == j.currencyCode).toList();
    final linkable = GoalActions.linkable(f, j)..sort((a, b) => b.occurredAt.compareTo(a.occurredAt));

    Widget row(String label, String before, String after, {Color? c}) => Padding(
      padding: const EdgeInsets.symmetric(vertical: 3),
      child: Row(
        children: [
          Expanded(
            child: Text(label, style: TextStyle(color: scheme.onSurfaceVariant)),
          ),
          Flexible(
            flex: 2,
            child: FittedBox(
              fit: BoxFit.scaleDown,
              alignment: Alignment.centerRight,
              child: Text(
                '$before → $after',
                style: TextStyle(fontWeight: FontWeight.w700, color: c),
              ),
            ),
          ),
        ],
      ),
    );

    return FormSheetBody(
      padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
      action: FilledButton.icon(
        onPressed: saving || (mode == 0 && (short > 1e-9 || account == null)) ? null : _save,
        icon: const Icon(Icons.check_rounded),
        label: Text(mode == 0 ? 'Xác nhận chi' : (mode == 1 ? 'Đánh dấu hoàn thành' : 'Liên kết & hoàn thành')),
      ),
      children: [
        const Text('Thực hiện mục tiêu', style: TextStyle(fontSize: 18, fontWeight: FontWeight.w700)),
        Text('Hũ "${j.name}" đang có ${money(saved)}', style: TextStyle(fontSize: 12.5, color: scheme.onSurfaceVariant)),
        const SizedBox(height: 12),
        SegmentedButton<int>(
          segments: const [
            ButtonSegment(value: 0, label: Text('Chi từ hũ'), icon: Icon(Icons.shopping_bag_rounded)),
            ButtonSegment(value: 1, label: Text('Chỉ đánh dấu')),
            ButtonSegment(value: 2, label: Text('Liên kết GD')),
          ],
          selected: {mode},
          showSelectedIcon: false,
          onSelectionChanged: (s) => setState(() => mode = s.first),
        ),
        const SizedBox(height: 12),
        AnimatedSwitcher(
          duration: const Duration(milliseconds: 250),
          child: switch (mode) {
            0 => Column(
              key: const ValueKey(0),
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                AmountField(controller: amount, label: 'Số tiền chi thực tế', suffix: f.currency(j.currencyCode)?.symbol),
                if (j.target > 0) Text('Giá dự kiến: ${money(j.target)}', style: TextStyle(fontSize: 12, color: scheme.onSurfaceVariant)),
                InfoTile(
                  icon: Icons.account_balance_wallet_rounded,
                  label: 'Thanh toán bằng tài khoản',
                  value: account?.name ?? (accounts.isEmpty ? 'Không có tài khoản ${j.currencyCode}' : 'Chọn tài khoản'),
                  onTap: () async {
                    final a = await pickAccount(context, ref);
                    if (a == null) return;
                    if (a.currencyCode != j.currencyCode) {
                      if (context.mounted) showToast(context, 'Chọn tài khoản ${j.currencyCode} (cùng tiền tệ với hũ)', error: true);
                      return;
                    }
                    setState(() => account = a);
                  },
                ),
                InfoTile(
                  icon: Icons.category_rounded,
                  label: 'Danh mục chi tiêu',
                  value: category?.name ?? 'Chưa chọn',
                  onTap: () async {
                    final c = await pickCategory(context, ref, CatType.expense);
                    if (c != null) setState(() => category = c);
                  },
                ),
                InfoTile(
                  icon: Icons.event_rounded,
                  label: 'Ngày',
                  value: Fmt.dateTime(at),
                  onTap: () async {
                    final d = await pickDateTime(context, at);
                    if (d != null) setState(() => at = d);
                  },
                ),
                TextField(
                  controller: note,
                  decoration: const InputDecoration(labelText: 'Ghi chú'),
                ),
                if (rest > 0 && short <= 0)
                  SwitchListTile(
                    contentPadding: EdgeInsets.zero,
                    value: withdrawRest,
                    onChanged: (x) => setState(() => withdrawRest = x),
                    title: Text('Rút phần dư ${money(rest)} về tài khoản'),
                    subtitle: const Text('Tắt = giữ phần dư trong hũ (vẫn là tài sản của bạn)'),
                  ),
                const SizedBox(height: 8),
                AnimatedContainer(
                  duration: const Duration(milliseconds: 250),
                  padding: const EdgeInsets.all(12),
                  decoration: BoxDecoration(
                    color: (short > 1e-9 ? AppColors.expense : scheme.primary).withValues(alpha: 0.08),
                    borderRadius: BorderRadius.circular(14),
                  ),
                  child: short > 1e-9
                      ? Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              'Hũ thiếu ${money(short)}',
                              style: const TextStyle(fontWeight: FontWeight.w800, color: AppColors.expense),
                            ),
                            const Text('Nạp thêm vào hũ trước khi chi (không cho hũ âm).', style: TextStyle(fontSize: 12.5)),
                          ],
                        )
                      : Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            const Text('Xem trước tác động', style: TextStyle(fontWeight: FontWeight.w800)),
                            const SizedBox(height: 4),
                            row('Hũ', money(saved), money(withdrawRest ? 0 : rest)),
                            if (account != null)
                              row(
                                account!.name,
                                hide ? _hiddenMoney : f.money(f.balance(account!), account!.currencyCode),
                                hide ? _hiddenMoney : f.money(f.balance(account!) + (withdrawRest ? rest : 0), account!.currencyCode),
                              ),
                            row('Chi tiêu', '+0', '+${money(v)}', c: AppColors.expense),
                            Text(
                              'Tiền đi ra từ hũ qua tài khoản thanh toán: tài khoản không bị trừ hai lần, thu nhập không đổi.',
                              style: TextStyle(fontSize: 11.5, color: scheme.onSurfaceVariant),
                            ),
                          ],
                        ),
                ),
              ],
            ),
            1 => Column(
              key: const ValueKey(1),
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                AmountField(controller: amount, label: 'Chi phí thực tế (tuỳ chọn, chỉ ghi nhớ)', suffix: f.currency(j.currencyCode)?.symbol),
                const SizedBox(height: 8),
                Text(
                  'Không trừ tiền, không tạo khoản chi. ${money(saved)} còn trong hũ vẫn là tài sản của bạn — rút về tài khoản bằng nút Rút nếu cần.',
                  style: TextStyle(fontSize: 12.5, color: scheme.onSurfaceVariant),
                ),
              ],
            ),
            _ => Column(
              key: const ValueKey(2),
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Text('Chọn khoản chi bạn đã ghi trước đó. Không tạo chi mới, không trừ hũ.', style: TextStyle(fontSize: 12.5, color: scheme.onSurfaceVariant)),
                const SizedBox(height: 6),
                if (linkable.isEmpty) const Padding(padding: EdgeInsets.all(16), child: Text('Không có khoản chi phù hợp (cùng tiền tệ, chưa liên kết)')),
                for (final t in linkable.take(30))
                  RadioListTile<String>(
                    contentPadding: EdgeInsets.zero,
                    value: t.id,
                    groupValue: linkId,
                    onChanged: (x) => setState(() => linkId = x),
                    title: Text(
                      t.note?.isNotEmpty == true ? t.note! : (f.category(t.categoryId)?.name ?? 'Khoản chi'),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                    subtitle: Text('${Fmt.date(t.occurredAt)} · ${f.money(t.amount, t.currencyCode)}'),
                  ),
              ],
            ),
          },
        ),
      ],
    );
  }
}

/// Giao dịch chi từ hũ mở từ màn giao dịch: chỉ xem, sửa / hoàn tác tại màn hũ (giữ nghiệp vụ nguyên vẹn).
class JarLinkedTxnPage extends ConsumerWidget {
  const JarLinkedTxnPage({super.key, required this.txn});
  final Txn txn;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final f = ref.watch(financeProvider);
    final jar = ref.read(storeProvider).get(E.savingsJars, txn.jarId);
    return Scaffold(
      appBar: AppBar(title: const Text('Chi từ hũ tiết kiệm')),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          AppCard(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  f.money(txn.amount, txn.currencyCode),
                  style: const TextStyle(fontSize: 28, fontWeight: FontWeight.w900, color: AppColors.expense),
                ),
                const SizedBox(height: 6),
                Text([Fmt.dateTime(txn.occurredAt), f.account(txn.accountId)?.name, f.category(txn.categoryId)?.name].whereType<String>().join(' · ')),
                if (txn.note != null) Padding(padding: const EdgeInsets.only(top: 6), child: Text(txn.note!)),
              ],
            ),
          ),
          const SizedBox(height: 12),
          Text(
            'Khoản chi này thuộc lần thực hiện mục tiêu của hũ "${jar == null ? '' : Jar(jar).name}". '
            'Để sửa hoặc huỷ, mở hũ và chọn "Hoàn tác hoàn thành" — tiền sẽ trở lại hũ, không để lệch số dư.',
          ),
          const SizedBox(height: 16),
          if (jar != null)
            FilledButton.icon(
              onPressed: () => context.pushReplacement('/jars/detail', extra: {'id': txn.jarId}),
              icon: const Icon(Icons.savings_rounded),
              label: const Text('Mở hũ'),
            ),
        ],
      ),
    );
  }
}

/// Khối trang chủ (dùng lại khối "Hũ tiết kiệm" có sẵn): tổng tiền thực + vài mục tiêu ưu tiên / gần đạt.
/// [hide] = ẩn số tiền: không lộ số qua chữ, % hay thanh tiến độ.
class JarsHomeBlock extends ConsumerWidget {
  const JarsHomeBlock({super.key, this.hide = false, this.limit = 3, this.interactive = true});
  final bool hide;
  final int limit;
  final bool interactive;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final f = ref.watch(financeProvider);
    final store = ref.watchTables(_jarTables);
    final scheme = Theme.of(context).colorScheme;
    final jars = store.all(E.savingsJars).map(Jar.new).toList();
    final plans = {for (final j in jars) j.id: SavingsGoals.plan(j, f.jarSaved(j.id))};
    final active = jars.where((j) => plans[j.id]!.status != JarStatus.completed && plans[j.id]!.status != JarStatus.closed).toList()
      ..sort((a, b) {
        if (a.priority != b.priority) return b.priority - a.priority;
        return (plans[b.id]!.progress ?? -1).compareTo(plans[a.id]!.progress ?? -1);
      });
    var total = 0.0;
    for (final j in jars) {
      total += f.tryConvert(f.jarSaved(j.id), j.currencyCode, f.baseCurrency) ?? 0;
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        SectionTitle(
          'Hũ tiết kiệm',
          trailing: TextButton(onPressed: interactive ? () => context.push('/jars') : null, child: const Text('Xem tất cả')),
        ),
        if (jars.isEmpty)
          AppCard(
            onTap: interactive ? () => context.push('/jars') : null,
            child: Text('Chưa có hũ — tạo mục tiêu tiết kiệm đầu tiên', style: TextStyle(color: scheme.onSurfaceVariant)),
          )
        else
          AppCard(
            onTap: interactive ? () => context.push('/jars') : null,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    const Icon(Icons.savings_rounded, color: AppColors.warning),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(hide ? '•••••• trong hũ' : '${f.money(total)} trong hũ', style: const TextStyle(fontWeight: FontWeight.w800)),
                    ),
                  ],
                ),
                for (final j in active.take(limit)) ...[
                  const SizedBox(height: 10),
                  Row(
                    children: [
                      Expanded(child: Text(j.name, maxLines: 1, overflow: TextOverflow.ellipsis)),
                      if (!hide)
                        Text(
                          plans[j.id]!.hasTarget ? '${plans[j.id]!.percent!.clamp(0, 100).toStringAsFixed(0)}%' : f.money(plans[j.id]!.saved, j.currencyCode),
                          style: TextStyle(fontSize: 12, color: _jarColor(j), fontWeight: FontWeight.w700),
                        ),
                    ],
                  ),
                  if (!hide && plans[j.id]!.hasTarget) ...[
                    const SizedBox(height: 4),
                    ClipRRect(
                      borderRadius: BorderRadius.circular(6),
                      child: LinearProgressIndicator(
                        value: plans[j.id]!.progress,
                        minHeight: 6,
                        color: _jarColor(j),
                        backgroundColor: _jarColor(j).withValues(alpha: 0.15),
                      ),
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

class _Stat extends StatelessWidget {
  const _Stat({required this.icon, required this.label, required this.value, required this.color});
  final IconData icon;
  final String label;
  final String value;
  final Color color;

  @override
  Widget build(BuildContext context) => Expanded(
    child: Container(
      padding: const EdgeInsets.fromLTRB(10, 10, 8, 10),
      decoration: BoxDecoration(color: color.withValues(alpha: 0.10), borderRadius: BorderRadius.circular(16)),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(icon, size: 14, color: color),
              const SizedBox(width: 4),
              Expanded(
                child: Text(
                  label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(fontSize: 11, color: color, fontWeight: FontWeight.w600),
                ),
              ),
            ],
          ),
          const SizedBox(height: 4),
          FittedBox(
            fit: BoxFit.scaleDown,
            alignment: Alignment.centerLeft,
            child: Text(value, style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 14)),
          ),
        ],
      ),
    ),
  );
}
