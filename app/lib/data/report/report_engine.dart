// Engine báo cáo DUY NHẤT cho Thống kê / Phân tích: thuần Dart, không phụ thuộc UI, dùng quy ước sổ cái của [Finance].
//
// Quy ước (FA01):
// - Thu / chi = giao dịch loại Thu / Chi chưa xoá (xoá mềm đã bị LocalStore loại). Chuyển khoản nội bộ KHÔNG là thu / chi;
//   phí chuyển khoản (nếu có) được ghi thành một khoản chi riêng → tính đúng một lần. Công nợ (vay / cho vay / trả nợ) và
//   nạp / rút hũ nằm ở bảng riêng → không bao giờ thành thu / chi. Chi từ hũ là giao dịch Chi → là chi (đúng sổ cái).
// - Kỳ là [from, to) theo giờ máy và tháng tài chính của cài đặt; kỳ đang diễn ra chỉ tính đến hết hôm nay (asOf).
// - Quy đổi theo tỷ giá lịch sử gần nhất trước ngày giao dịch (Finance.tryConvert); THIẾU tỷ giá → không quy đổi 1:1,
//   giao dịch đó vào [Coverage] (tổng chỉ là tổng của phần đã quy đổi, trạng thái partial).
// - Tính trên số thực, chỉ làm tròn khi hiển thị. Chỉ số không có mẫu số hợp lệ → null ("chưa xác định"), không NaN / 0 giả.
import 'dart:math' as math;

import '../local_store.dart';
import '../logic.dart';
import '../map/coords.dart';
import '../models.dart';

// ───────────────────────────── Bộ lọc & kỳ ─────────────────────────────

enum PeriodKind { month, week, quarter, year, custom }

enum CompareMode { previous, yearAgo }

/// Bộ lọc báo cáo bất biến — dùng chung mọi tab / khối. [accountIds] / [categoryIds] rỗng = tất cả.
class ReportFilter {
  const ReportFilter({
    this.kind = PeriodKind.month,
    required this.anchor,
    this.from,
    this.to,
    this.accountIds = const {},
    this.categoryIds = const {},
    this.types = const {TxType.income, TxType.expense},
    this.compare = CompareMode.previous,
    this.fullPeriod = false,
  });

  final PeriodKind kind;

  /// Một ngày bất kỳ trong kỳ (tháng tài chính / tuần / quý / năm).
  final DateTime anchor;

  /// Khoảng tuỳ chọn [from, to) (to là ngày sau ngày cuối, đã gồm trọn ngày cuối).
  final DateTime? from, to;
  final Set<String> accountIds;
  final Set<String> categoryIds;
  final Set<int> types;
  final CompareMode compare;

  /// So sánh trọn kỳ trước (mặc định: kỳ chưa hết thì so cùng số ngày đã qua).
  final bool fullPeriod;

  ReportFilter copyWith({
    PeriodKind? kind,
    DateTime? anchor,
    DateTime? Function()? from,
    DateTime? Function()? to,
    Set<String>? accountIds,
    Set<String>? categoryIds,
    Set<int>? types,
    CompareMode? compare,
    bool? fullPeriod,
  }) => ReportFilter(
    kind: kind ?? this.kind,
    anchor: anchor ?? this.anchor,
    from: from == null ? this.from : from(),
    to: to == null ? this.to : to(),
    accountIds: accountIds ?? this.accountIds,
    categoryIds: categoryIds ?? this.categoryIds,
    types: types ?? this.types,
    compare: compare ?? this.compare,
    fullPeriod: fullPeriod ?? this.fullPeriod,
  );

  /// Bộ lọc phụ (ngoài kỳ) đang bật — để hiện chip và nút "Đặt lại".
  bool get hasNarrowing => accountIds.isNotEmpty || categoryIds.isNotEmpty || types.length < 2;

  String get key =>
      '${kind.name}|${_d(anchor)}|${from == null ? '' : _d(from!)}|${to == null ? '' : _d(to!)}|${(accountIds.toList()..sort()).join(',')}|'
      '${(categoryIds.toList()..sort()).join(',')}|${(types.toList()..sort()).join(',')}|${compare.name}|$fullPeriod';

  static String _d(DateTime d) => '${d.year}-${d.month}-${d.day}';

  Map<String, dynamic> toJson() => {
    'kind': kind.name,
    if (from != null) 'from': from!.toIso8601String(),
    if (to != null) 'to': to!.toIso8601String(),
    'accountIds': accountIds.toList(),
    'categoryIds': categoryIds.toList(),
    'types': types.toList(),
    'compare': compare.name,
    'fullPeriod': fullPeriod,
  };

  /// [relative]: kỳ tương đối (tháng này / năm nay…) → anchor = hôm nay khi mở lại; ngày cố định giữ from / to.
  static ReportFilter fromJson(Map j, {required DateTime today}) {
    PeriodKind k = PeriodKind.values.where((e) => e.name == j['kind']).firstOrNull ?? PeriodKind.month;
    DateTime? d(Object? v) => v is String ? DateTime.tryParse(v) : null;
    final from = d(j['from']), to = d(j['to']);
    if (k == PeriodKind.custom && (from == null || to == null || !to.isAfter(from))) k = PeriodKind.month;
    Set<String> ss(Object? v) => v is List ? v.whereType<String>().toSet() : <String>{};
    final types = j['types'] is List ? (j['types'] as List).whereType<int>().where((t) => t == TxType.income || t == TxType.expense).toSet() : <int>{};
    return ReportFilter(
      kind: k,
      anchor: today,
      from: k == PeriodKind.custom ? from : null,
      to: k == PeriodKind.custom ? to : null,
      accountIds: ss(j['accountIds']),
      categoryIds: ss(j['categoryIds']),
      types: types.isEmpty ? const {TxType.income, TxType.expense} : types,
      compare: CompareMode.values.where((e) => e.name == j['compare']).firstOrNull ?? CompareMode.previous,
      fullPeriod: j['fullPeriod'] == true,
    );
  }
}

DateTime _day(DateTime d) => DateTime(d.year, d.month, d.day);
DateTime _addDays(DateTime d, int n) => DateTime(d.year, d.month, d.day + n);
int _daysBetween(DateTime a, DateTime b) => DateTime.utc(b.year, b.month, b.day).difference(DateTime.utc(a.year, a.month, a.day)).inDays;

/// Kỳ báo cáo đã giải: [from, to) đầy đủ, [actualTo] = min(to, hết hôm nay) — phần đã diễn ra.
class ReportPeriod {
  const ReportPeriod(this.from, this.to, this.actualTo);
  final DateTime from, to, actualTo;

  /// Số ngày lịch của kỳ / số ngày đã qua (gồm hôm nay).
  int get days => _daysBetween(from, to);
  int get elapsedDays => math.max(0, _daysBetween(from, actualTo));
  bool get finished => !actualTo.isBefore(to);
  bool get started => actualTo.isAfter(from);
}

// ───────────────────────────── Kết quả ─────────────────────────────

enum ResultStatus { complete, partial, unavailable }

/// Độ phủ quy đổi: giao dịch nào chưa quy đổi được về tiền chính (thiếu tỷ giá) — tổng không được công bố như tổng chính xác.
class Coverage {
  Coverage();
  int counted = 0;
  final Map<String, double> unconverted = {}; // mã tiền → tổng nguyên tệ chưa quy đổi
  final Map<String, int> unconvertedCount = {};

  int get missing => unconvertedCount.values.fold(0, (s, v) => s + v);
  bool get complete => missing == 0;
  ResultStatus get status => complete ? ResultStatus.complete : ResultStatus.partial;

  void miss(String code, double amount) {
    unconverted[code] = (unconverted[code] ?? 0) + amount;
    unconvertedCount[code] = (unconvertedCount[code] ?? 0) + 1;
  }

  void addAll(Coverage o) {
    counted += o.counted;
    o.unconverted.forEach((k, v) => unconverted[k] = (unconverted[k] ?? 0) + v);
    o.unconvertedCount.forEach((k, v) => unconvertedCount[k] = (unconvertedCount[k] ?? 0) + v);
  }
}

class PeriodTotals {
  PeriodTotals(this.income, this.expense, this.incomeCount, this.expenseCount, this.coverage);
  final double income, expense;
  final int incomeCount, expenseCount;
  final Coverage coverage;

  /// Chênh lệch thu − chi (KHÔNG phải số dư tài khoản / tiền nộp hũ).
  double get net => income - expense;

  /// (thu − chi) / thu — null khi không có thu (không chia 0).
  double? get savingsRate => income > 0 ? (income - expense) / income : null;
  int get count => incomeCount + expenseCount;
}

/// Thay đổi so với kỳ so sánh. [pct] null khi kỳ so sánh = 0 / âm (không có % vô nghĩa).
class Delta {
  const Delta(this.abs, this.pct);
  final double abs;
  final double? pct;
  static Delta of(double now, double then) => Delta(now - then, then > 0 ? (now - then) / then * 100 : null);
}

class ReportSummary {
  ReportSummary(this.period, this.current, this.comparePeriod, this.previous);
  final ReportPeriod period;
  final PeriodTotals current;

  /// Kỳ so sánh thực dùng (đã cắt cùng số ngày nếu kỳ hiện tại chưa hết). null = không có.
  final ReportPeriod? comparePeriod;
  final PeriodTotals? previous;

  Delta? get incomeDelta => previous == null ? null : Delta.of(current.income, previous!.income);
  Delta? get expenseDelta => previous == null ? null : Delta.of(current.expense, previous!.expense);
  Delta? get netDelta => previous == null ? null : Delta(current.net - previous!.net, null);
  ResultStatus get status => current.coverage.status;
}

/// Một dòng cơ cấu danh mục. [key]: id danh mục, '_none' (chưa phân loại), `'_del:<id>'` (đã xoá), '_other' (Khác).
class CategoryRow {
  CategoryRow(this.key, this.label, this.amount, this.count, {this.category, this.color});
  final String key;
  final String label;
  double amount;
  int count;
  final Category? category;
  final String? color;
  double share = 0;
  bool get isOther => key == otherKey;
  static const otherKey = '_other', noneKey = '_none';
}

class CategoryBreakdown {
  CategoryBreakdown(this.rows, this.total, this.coverage, this.allRows);

  /// Top N + "Khác" (đúng tổng).
  final List<CategoryRow> rows;

  /// Danh sách đầy đủ (không gộp "Khác").
  final List<CategoryRow> allRows;
  final double total;
  final Coverage coverage;
}

class CashBucket {
  CashBucket(this.from, this.to);
  final DateTime from, to;
  double? income, expense;

  /// Lũy kế (thu − chi) từ 0 trong kỳ — KHÔNG phải số dư.
  double? cumulative;

  /// Khoảng chưa diễn ra (sau hôm nay): không có số liệu, không coi là 0.
  bool future = false;
  double? get net => income == null ? null : income! - (expense ?? 0);
}

enum Granularity { day, week, month }

class CashFlow {
  CashFlow(this.granularity, this.buckets, this.coverage);
  final Granularity granularity;
  final List<CashBucket> buckets;
  final Coverage coverage;
}

class DailySpending {
  DailySpending({
    required this.byDay,
    required this.elapsedDays,
    required this.daysWithSpend,
    required this.total,
    required this.maxDay,
    required this.maxDayAmount,
    required this.largest,
    required this.largestAmount,
  });

  /// Chi theo ngày (chỉ những ngày đã diễn ra; ngày tương lai không có trong map).
  final Map<DateTime, double> byDay;
  final int elapsedDays, daysWithSpend;
  final double total;
  final DateTime? maxDay;
  final double maxDayAmount;
  final Txn? largest;
  final double largestAmount;

  /// Chi bình quân / ngày = tổng chi / số ngày ĐÃ QUA trong kỳ (mẫu số ghi rõ ở giao diện). null khi chưa qua ngày nào.
  double? get averagePerDay => elapsedDays > 0 ? total / elapsedDays : null;
}

class AccountRow {
  AccountRow(this.account);
  final Account account;
  double income = 0, expense = 0, transferIn = 0, transferOut = 0;

  /// Số dư nguyên tệ hiện tại (định giá hiện tại — tách khỏi số liệu lịch sử của kỳ).
  double balance = 0;

  /// Số dư quy đổi theo tỷ giá hiện hành; null = thiếu tỷ giá.
  double? balanceBase;
  int count = 0;
}

class Insight {
  const Insight(this.id, this.text, {this.drill});
  final String id;
  final String text;
  final DrillSpec? drill;
}

/// Mô tả danh sách giao dịch khớp một con số trên biểu đồ (tổng danh sách = con số đó).
class DrillSpec {
  const DrillSpec({required this.from, required this.to, this.type, this.categoryKey, this.parentId, this.accountId, this.title = ''});
  final DateTime from, to;
  final int? type;

  /// Khoá danh mục như [CategoryRow.key]; [parentId] != null → khoá là danh mục con của cha đó.
  final String? categoryKey;
  final String? parentId;
  final String? accountId;
  final String title;
}

// ───────────────────────────── Engine ─────────────────────────────

/// Engine báo cáo. Kết quả được nhớ theo (chủ sở hữu, phiên bản bảng dữ liệu, bộ lọc, ngày asOf) — đổi giao diện / theme
/// không tính lại; thêm / sửa / xoá / đồng bộ / đổi tiền tệ / tỷ giá → phiên bản đổi → tính lại.
class ReportEngine {
  ReportEngine(this.f, {DateTime? asOf, this.owner = ''}) : asOf = asOf ?? DateTime.now();
  final Finance f;
  final DateTime asOf;
  final String owner;

  static const tables = [E.transactions, E.exchangeRates, E.appSettings, E.categories, E.accounts, E.currencies];
  static final _cache = <String, Object?>{};

  String get _ver => '$owner|${f.store.versionKey(tables)}|${_day(asOf)}';

  T _memo<T>(String name, T Function() build) {
    final k = '$_ver|$name';
    if (_cache.containsKey(k)) return _cache[k] as T;
    if (_cache.length > 400) _cache.clear();
    final v = build();
    _cache[k] = v;
    return v;
  }

  /// Xoá toàn bộ kết quả nhớ (đăng xuất / đổi tài khoản).
  static void clearCache() => _cache.clear();

  String get base => f.baseCurrency;
  DateTime get _endOfToday => _addDays(_day(asOf), 1);

  // ── Kỳ ──
  ReportPeriod period(ReportFilter q) {
    late DateTime from, to;
    switch (q.kind) {
      case PeriodKind.month:
        (from, to) = f.monthRange(q.anchor);
      case PeriodKind.week:
        from = _addDays(_day(q.anchor), -(q.anchor.weekday - 1));
        to = _addDays(from, 7);
      case PeriodKind.quarter:
        final m0 = ((q.anchor.month - 1) ~/ 3) * 3 + 1;
        from = DateTime(q.anchor.year, m0);
        to = DateTime(q.anchor.year, m0 + 3);
      case PeriodKind.year:
        from = DateTime(q.anchor.year);
        to = DateTime(q.anchor.year + 1);
      case PeriodKind.custom:
        from = _day(q.from ?? q.anchor);
        to = _day(q.to ?? _addDays(from, 1));
        if (!to.isAfter(from)) to = _addDays(from, 1);
    }
    final actual = to.isBefore(_endOfToday) ? to : (from.isAfter(_endOfToday) ? from : _endOfToday);
    return ReportPeriod(from, to, actual);
  }

  /// Kỳ so sánh: kỳ liền trước cùng loại (khoảng tuỳ chọn: liền trước cùng độ dài) hoặc cùng kỳ năm trước.
  /// Kỳ hiện tại chưa hết & không chọn "trọn kỳ" → chỉ lấy cùng số ngày đã qua (so sánh công bằng).
  ReportPeriod? comparePeriod(ReportFilter q) {
    final p = period(q);
    if (!p.started) return null;
    late DateTime from, to;
    if (q.compare == CompareMode.yearAgo) {
      from = DateTime(p.from.year - 1, p.from.month, p.from.day);
      to = DateTime(p.to.year - 1, p.to.month, p.to.day);
    } else {
      switch (q.kind) {
        case PeriodKind.month:
          (from, to) = f.monthRange(_addDays(p.from, -1));
        case PeriodKind.week:
          from = _addDays(p.from, -7);
          to = p.from;
        case PeriodKind.quarter:
          from = DateTime(p.from.year, p.from.month - 3);
          to = p.from;
        case PeriodKind.year:
          from = DateTime(p.from.year - 1);
          to = p.from;
        case PeriodKind.custom:
          to = p.from;
          from = _addDays(p.from, -p.days);
      }
    }
    var actualTo = to;
    if (!p.finished && !q.fullPeriod) {
      final cut = _addDays(from, p.elapsedDays);
      if (cut.isBefore(to)) actualTo = cut;
    }
    return ReportPeriod(from, to, actualTo);
  }

  // ── Chọn giao dịch ──

  /// Giá trị quy đổi về tiền chính theo tỷ giá lịch sử; null = thiếu tỷ giá (không 1:1).
  double? baseOf(Txn t) => t.currencyCode == base ? t.amount : f.tryConvert(t.amount, t.currencyCode, base, f.at(t));

  /// Khoá danh mục gốc của giao dịch (gộp cha / con không đếm trùng): id gốc, '_none', `'_del:<id>'`.
  String rootKey(Txn t) {
    final id = t.categoryId;
    if (id == null) return CategoryRow.noneKey;
    final c = f.category(id);
    if (c == null) return '_del:$id';
    return f.rootCategory(id)?.id ?? id;
  }

  String childKey(Txn t) {
    final id = t.categoryId;
    if (id == null) return CategoryRow.noneKey;
    return f.category(id) == null ? '_del:$id' : id;
  }

  bool _catMatch(ReportFilter q, Txn t) {
    if (q.categoryIds.isEmpty) return true;
    final id = t.categoryId;
    if (id == null) return q.categoryIds.contains(CategoryRow.noneKey);
    return q.categoryIds.contains(id) || q.categoryIds.contains(f.rootCategory(id)?.id);
  }

  /// Giao dịch Thu / Chi trong [from, to) khớp bộ lọc (không gồm chuyển khoản).
  List<Txn> select(ReportFilter q, DateTime from, DateTime to) {
    final out = <Txn>[];
    for (final t in f.inRange(from, to)) {
      if (t.type != TxType.income && t.type != TxType.expense) continue;
      if (!q.types.contains(t.type)) continue;
      if (q.accountIds.isNotEmpty && !q.accountIds.contains(t.accountId)) continue;
      if (!_catMatch(q, t)) continue;
      out.add(t);
    }
    return out;
  }

  PeriodTotals totalsOf(Iterable<Txn> list) {
    var inc = 0.0, exp = 0.0;
    var ni = 0, ne = 0;
    final cov = Coverage();
    for (final t in list) {
      final v = baseOf(t);
      if (v == null) {
        cov.miss(t.currencyCode, t.amount);
        continue;
      }
      cov.counted++;
      if (t.type == TxType.income) {
        inc += v;
        ni++;
      } else if (t.type == TxType.expense) {
        exp += v;
        ne++;
      }
    }
    return PeriodTotals(inc, exp, ni, ne, cov);
  }

  // ── Tổng quan ──
  ReportSummary summary(ReportFilter q) => _memo('sum|${q.key}', () {
    final p = period(q);
    final cur = totalsOf(select(q, p.from, p.actualTo));
    final cp = comparePeriod(q);
    final prev = cp == null ? null : totalsOf(select(q, cp.from, cp.actualTo));
    return ReportSummary(p, cur, cp, prev);
  });

  // ── Danh mục ──
  CategoryBreakdown categories(ReportFilter q, int type, {String? parentId, int topN = 6, ReportPeriod? over}) =>
      _memo('cat|${q.key}|$type|$parentId|$topN|${over?.from}|${over?.actualTo}', () {
        final p = over ?? period(q);
        final rows = <String, CategoryRow>{};
        final cov = Coverage();
        for (final t in select(q, p.from, p.actualTo)) {
          if (t.type != type) continue;
          if (parentId != null && rootKey(t) != parentId) continue;
          final v = baseOf(t);
          if (v == null) {
            cov.miss(t.currencyCode, t.amount);
            continue;
          }
          cov.counted++;
          final key = parentId == null ? rootKey(t) : childKey(t);
          final row = rows.putIfAbsent(key, () => _row(key, t));
          row.amount += v;
          row.count++;
        }
        final all = rows.values.toList()..sort((a, b) => b.amount.compareTo(a.amount));
        final total = all.fold(0.0, (s, r) => s + r.amount);
        for (final r in all) {
          r.share = total > 0 ? r.amount / total : 0;
        }
        List<CategoryRow> top = all;
        if (all.length > topN + 1) {
          final other = CategoryRow(CategoryRow.otherKey, 'Khác', 0, 0);
          for (final r in all.skip(topN)) {
            other.amount += r.amount;
            other.count += r.count;
          }
          other.share = total > 0 ? other.amount / total : 0;
          top = [...all.take(topN), other];
        }
        return CategoryBreakdown(top, total, cov, all);
      });

  /// Nhãn danh mục gốc của giao dịch (cùng quy ước với biểu đồ cơ cấu).
  String rootLabel(Txn t) => _row(rootKey(t), t).label;

  CategoryRow _row(String key, Txn t) {
    if (key == CategoryRow.noneKey) return CategoryRow(key, 'Chưa phân loại', 0, 0);
    if (key.startsWith('_del:')) return CategoryRow(key, '${t.categoryName ?? 'Danh mục'} (đã xoá)', 0, 0);
    final c = f.category(key);
    return CategoryRow(key, c?.name ?? 'Danh mục', 0, 0, category: c, color: c?.color);
  }

  /// Danh sách giao dịch khớp [d] — cùng bộ lọc, cùng cách gộp danh mục với biểu đồ → tổng khớp số liệu biểu đồ.
  List<Txn> drill(ReportFilter q, DrillSpec d, {Set<String> otherKeys = const {}}) {
    bool catOk(Txn t) {
      final k = d.categoryKey;
      if (k == null) return true;
      if (d.parentId != null) {
        if (rootKey(t) != d.parentId) return false;
        return k == CategoryRow.otherKey ? otherKeys.contains(childKey(t)) : childKey(t) == k;
      }
      return k == CategoryRow.otherKey ? otherKeys.contains(rootKey(t)) : rootKey(t) == k;
    }

    return [
      for (final t in select(q, d.from, d.to))
        if ((d.type == null || t.type == d.type) && (d.accountId == null || t.accountId == d.accountId) && catOk(t)) t,
    ];
  }

  /// Xếp hạng thay đổi theo danh mục (gốc) giữa kỳ hiện tại và kỳ so sánh.
  List<({CategoryRow row, double now, double then, Delta delta})> categoryChanges(ReportFilter q, int type) {
    final cp = comparePeriod(q);
    if (cp == null) return const [];
    final now = categories(q, type, topN: 1 << 20).allRows;
    final then = categories(q, type, topN: 1 << 20, over: cp).allRows;
    final keys = {...now.map((r) => r.key), ...then.map((r) => r.key)};
    final out = [
      for (final k in keys)
        () {
          final a = now.where((r) => r.key == k).firstOrNull, b = then.where((r) => r.key == k).firstOrNull;
          final row = a ?? b!;
          return (row: row, now: a?.amount ?? 0, then: b?.amount ?? 0, delta: Delta.of(a?.amount ?? 0, b?.amount ?? 0));
        }(),
    ]..sort((x, y) => y.delta.abs.abs().compareTo(x.delta.abs.abs()));
    return out;
  }

  // ── Dòng tiền ──
  static Granularity granularityFor(ReportPeriod p) => p.days <= 45 ? Granularity.day : (p.days <= 200 ? Granularity.week : Granularity.month);

  CashFlow cashflow(ReportFilter q, {Granularity? granularity}) => _memo('cash|${q.key}|$granularity', () {
    final p = period(q);
    final g = granularity ?? granularityFor(p);
    final buckets = <CashBucket>[];
    var s = p.from;
    if (g == Granularity.week) s = _addDays(s, -(s.weekday - 1));
    while (s.isBefore(p.to)) {
      final e = switch (g) {
        Granularity.day => _addDays(s, 1),
        Granularity.week => _addDays(s, 7),
        Granularity.month => DateTime(s.year, s.month + 1),
      };
      buckets.add(CashBucket(s.isBefore(p.from) ? p.from : s, e.isAfter(p.to) ? p.to : e));
      s = e;
    }
    final cov = Coverage();
    var cum = 0.0;
    for (final b in buckets) {
      if (!b.from.isBefore(p.actualTo)) {
        b.future = true; // chưa diễn ra → không có số (không vẽ như 0)
        continue;
      }
      final t = totalsOf(select(q, b.from, b.to.isAfter(p.actualTo) ? p.actualTo : b.to));
      cov.addAll(t.coverage);
      b.income = t.income;
      b.expense = t.expense;
      cum += t.net;
      b.cumulative = cum;
    }
    return CashFlow(g, buckets, cov);
  });

  DailySpending daily(ReportFilter q) => _memo('daily|${q.key}', () {
    final p = period(q);
    final by = <DateTime, double>{};
    var total = 0.0;
    Txn? largest;
    var largestV = 0.0;
    for (final t in select(q, p.from, p.actualTo)) {
      if (t.type != TxType.expense) continue;
      final v = baseOf(t);
      if (v == null) continue;
      final d = _day(f.at(t));
      by[d] = (by[d] ?? 0) + v;
      total += v;
      if (v > largestV) {
        largestV = v;
        largest = t;
      }
    }
    DateTime? maxDay;
    var maxV = 0.0;
    by.forEach((d, v) {
      if (v > maxV) {
        maxV = v;
        maxDay = d;
      }
    });
    return DailySpending(
      byDay: by,
      elapsedDays: p.elapsedDays,
      daysWithSpend: by.values.where((v) => v > 0).length,
      total: total,
      maxDay: maxDay,
      maxDayAmount: maxV,
      largest: largest,
      largestAmount: largestV,
    );
  });

  // ── Tài khoản ──
  List<AccountRow> accounts(ReportFilter q) => _memo('acc|${q.key}', () {
    final p = period(q);
    final rows = <String, AccountRow>{};
    for (final a in f.accounts) {
      if (q.accountIds.isNotEmpty && !q.accountIds.contains(a.id)) continue;
      final r = AccountRow(a)
        ..balance = f.balance(a)
        ..balanceBase = a.currencyCode == base ? f.balance(a) : f.tryConvert(f.balance(a), a.currencyCode, base);
      rows[a.id] = r;
    }
    for (final t in f.inRange(p.from, p.actualTo)) {
      final v = baseOf(t);
      if (v == null) continue;
      if (t.type == TxType.transfer) {
        // Chuyển nội bộ: tách riêng vào / ra, không thành thu / chi
        rows[t.accountId]?.transferOut += v;
        if (t.toAccountId != null) rows[t.toAccountId!]?.transferIn += v;
        continue;
      }
      if (!q.types.contains(t.type) || !_catMatch(q, t)) continue;
      final r = rows[t.accountId];
      if (r == null) continue;
      r.count++;
      if (t.type == TxType.income) r.income += v;
      if (t.type == TxType.expense) r.expense += v;
    }
    // Tài khoản lưu trữ: chỉ hiện khi có phát sinh trong kỳ (giữ lịch sử)
    return rows.values.where((r) => !r.account.isArchived || r.count > 0 || r.transferIn > 0 || r.transferOut > 0).toList();
  });

  // ── Insight có điều kiện (không bịa khi thiếu dữ liệu) ──
  List<Insight> insights(ReportFilter q) {
    final s = summary(q);
    final out = <Insight>[];
    if (!s.current.coverage.complete) {
      out.add(Insight('partial', '${s.current.coverage.missing} giao dịch chưa quy đổi được (thiếu tỷ giá) — các tổng chưa đầy đủ.'));
    }
    final cats = categories(q, TxType.expense);
    final top = cats.allRows.firstOrNull;
    if (top != null && cats.total > 0 && cats.coverage.complete) {
      out.add(Insight('topShare', '${top.label} chiếm ${(top.share * 100).toStringAsFixed(0)}% chi tiêu kỳ này.'));
    }
    if (s.previous != null && s.current.coverage.complete && s.previous!.coverage.complete) {
      final ch = categoryChanges(q, TxType.expense).where((c) => c.delta.abs > 0).firstOrNull;
      if (ch != null) {
        final pct = ch.delta.pct == null ? 'mới phát sinh' : '+${ch.delta.pct!.toStringAsFixed(0)}%';
        out.add(Insight('topIncrease', '${ch.row.label} tăng nhiều nhất so với kỳ so sánh ($pct).'));
      }
    }
    final d = daily(q);
    if (d.averagePerDay != null && d.total > 0) {
      out.add(Insight('avgDay', 'Chi bình quân ${f.money(d.averagePerDay!)} / ngày (trên ${d.elapsedDays} ngày đã qua).'));
    }
    for (final b in f.budgets.where((b) => b.limit > 0 && b.period == 3).take(3)) {
      // NV05: thiếu tỷ giá → không coi 1:1; báo phần đã tính + số giao dịch còn thiếu.
      final st = f.budgetStatus(b, asOf);
      final used = st.spent / b.limit;
      final gap = st.complete ? '' : ' ${f.budgetMissingText(st, b.currencyCode)}.';
      if (used >= b.warnPercent / 100) {
        out.add(Insight('budget:${b.id}', 'Định mức "${b.name}" đã dùng ${st.complete ? '' : 'ít nhất '}${(used * 100).toStringAsFixed(0)}% (tháng này).$gap'));
      } else if (!st.complete) {
        out.add(Insight('budget:${b.id}', 'Định mức "${b.name}" chưa đủ dữ liệu (tháng này):$gap'));
      }
    }
    return out;
  }

  // ───────────────────────── FA04 Thói quen chi tiêu ─────────────────────────
  SpendingHabits habits(ReportFilter q, {double smallThreshold = 50000}) => _memo('habits|${q.key}|$smallThreshold', () {
    final p = period(q);
    final byWeekday = List<double>.filled(7, 0);
    final hourBuckets = List<double>.filled(4, 0);
    var unknownHour = 0.0;
    final grid = List.generate(7, (_) => List<double>.filled(4, 0));
    final values = <double>[];
    var weekend = 0.0, total = 0.0;
    final days = <DateTime>{};
    final small = <String, ({String label, double sum, int count, List<String> ids})>{};
    for (final t in select(q, p.from, p.actualTo)) {
      if (t.type != TxType.expense) continue;
      final v = baseOf(t);
      if (v == null) continue;
      final at = f.at(t);
      final wd = at.weekday - 1;
      byWeekday[wd] += v;
      total += v;
      values.add(v);
      days.add(_day(at));
      if (wd >= 5) weekend += v;
      // Giờ 00:00 đúng phút → thường là giao dịch chỉ nhập ngày: xếp "chưa rõ giờ" (không đoán buổi)
      if (at.hour == 0 && at.minute == 0 && at.second == 0) {
        unknownHour += v;
      } else {
        final hb = at.hour ~/ 6;
        hourBuckets[hb] += v;
        grid[wd][hb] += v;
      }
      if (v <= smallThreshold) {
        final key = rootKey(t);
        final cur = small[key];
        small[key] = (label: cur?.label ?? _row(key, t).label, sum: (cur?.sum ?? 0) + v, count: (cur?.count ?? 0) + 1, ids: [...?cur?.ids, t.id]);
      }
    }
    // Số lần mỗi thứ xuất hiện trong phần kỳ đã qua (mẫu số bình quân theo thứ)
    final wdCount = List<int>.filled(7, 0);
    for (var d = p.from; d.isBefore(p.actualTo); d = _addDays(d, 1)) {
      wdCount[d.weekday - 1]++;
    }
    values.sort();
    return SpendingHabits(
      byWeekday: byWeekday,
      weekdayAverage: [for (var i = 0; i < 7; i++) wdCount[i] > 0 ? byWeekday[i] / wdCount[i] : null],
      hourBuckets: hourBuckets,
      unknownHour: unknownHour,
      grid: grid,
      count: values.length,
      mean: values.isEmpty ? null : total / values.length,
      median: values.isEmpty ? null : _median(values),
      noSpendDays: math.max(0, p.elapsedDays - days.length),
      elapsedDays: p.elapsedDays,
      weekendShare: total > 0 ? weekend / total : null,
      smallRepeated: [
        for (final e in small.entries)
          if (e.value.count >= 3) (key: e.key, label: e.value.label, sum: e.value.sum, count: e.value.count, ids: e.value.ids),
      ]..sort((a, b) => b.count.compareTo(a.count)),
      smallThreshold: smallThreshold,
    );
  });

  // ───────────────────────── FA05 Nguyên nhân tăng giảm ─────────────────────────
  ChangeDrivers drivers(ReportFilter q, {int type = TxType.expense, int topN = 5}) => _memo('drv|${q.key}|$type|$topN', () {
    final p = period(q), cp = comparePeriod(q);
    if (cp == null) return ChangeDrivers.unavailable;
    Map<String, ({double sum, int n, String label})> agg(DateTime a, DateTime b, Coverage cov) {
      final m = <String, ({double sum, int n, String label})>{};
      for (final t in select(q, a, b)) {
        if (t.type != type) continue;
        final v = baseOf(t);
        if (v == null) {
          cov.miss(t.currencyCode, t.amount);
          continue;
        }
        final k = rootKey(t);
        final c = m[k];
        m[k] = (sum: (c?.sum ?? 0) + v, n: (c?.n ?? 0) + 1, label: c?.label ?? _row(k, t).label);
      }
      return m;
    }

    final cov = Coverage();
    final now = agg(p.from, p.actualTo, cov), then = agg(cp.from, cp.actualTo, cov);
    final keys = {...now.keys, ...then.keys};
    final items = <DriverItem>[];
    for (final k in keys) {
      final a = now[k], b = then[k];
      final n1 = a?.n ?? 0, n0 = b?.n ?? 0;
      final s1 = a?.sum ?? 0, s0 = b?.sum ?? 0;
      double? freq, value;
      if (n0 > 0 && n1 > 0) {
        final avg0 = s0 / n0, avg1 = s1 / n1;
        freq = (n1 - n0) * avg0;
        value = n1 * (avg1 - avg0);
      }
      items.add(DriverItem(k, a?.label ?? b!.label, s1, s0, n1, n0, freq, value));
    }
    items.sort((x, y) => y.delta.compareTo(x.delta));
    final total = items.fold(0.0, (s, i) => s + i.delta);
    return ChangeDrivers(items, total, cov, p, cp, topN);
  });

  // ───────────────────────── FA06 Sankey ─────────────────────────
  SankeyData sankey(ReportFilter q, {int topIncome = 5, int topExpense = 6}) => _memo('sankey|${q.key}', () {
    final inc = categories(q, TxType.income, topN: topIncome);
    final exp = categories(q, TxType.expense, topN: topExpense);
    final i = inc.total, e = exp.total;
    final cov = Coverage()
      ..addAll(inc.coverage)
      ..addAll(exp.coverage);
    return SankeyData(
      sources: [for (final r in inc.rows) SankeyNode(r.key, r.label, r.amount, color: r.color)],
      sinks: [for (final r in exp.rows) SankeyNode(r.key, r.label, r.amount, color: r.color)],
      income: i,
      expense: e,
      surplus: i > e ? i - e : 0,
      deficit: e > i ? e - i : 0,
      coverage: cov,
    );
  });

  // ───────────────────────── FA12 Chi tiêu bất thường ─────────────────────────
  /// Robust z = 0.6745·(x − median)/MAD trên ≥ [minSamples] khoản cùng danh mục gốc trong 90 ngày TRƯỚC giao dịch (không dùng
  /// dữ liệu tương lai). Gợi ý khi z > 3.5 VÀ x − median ≥ [materiality] (mặc định = median: ít nhất gấp đôi mức thường).
  /// MAD = 0 → chỉ gợi ý khi x ≥ 3 × median và vượt ngưỡng vật chất. Đây là gợi ý xem lại, không phải cảnh báo gian lận.
  List<Anomaly> anomalies(ReportFilter q, {int minSamples = 10, double? materiality, Set<String> dismissed = const {}}) =>
      _memo('anom|${q.key}|$minSamples|$materiality|${dismissed.length}', () {
        final p = period(q);
        final out = <Anomaly>[];
        for (final t in select(q, p.from, p.actualTo)) {
          if (t.type != TxType.expense) continue;
          if (dismissed.contains('${t.id}|$anomalyRuleVersion')) continue;
          final x = baseOf(t);
          if (x == null) continue;
          final at = f.at(t);
          final key = rootKey(t);
          final sample = <double>[];
          for (final o in f.inRange(at.subtract(const Duration(days: 90)), at)) {
            if (o.id == t.id || o.type != TxType.expense || rootKey(o) != key) continue;
            if (!f.at(o).isBefore(at)) continue;
            final v = baseOf(o);
            if (v != null) sample.add(v);
          }
          if (sample.length < minSamples) continue;
          sample.sort();
          final med = _median(sample);
          final dev = [for (final v in sample) (v - med).abs()]..sort();
          final mad = _median(dev);
          final mat = materiality ?? med;
          if (mad > 0) {
            final z = 0.6745 * (x - med) / mad;
            if (z > 3.5 && x - med >= mat) out.add(Anomaly(t, x, med, mad, z, sample.length, 'mad'));
          } else if (med > 0 && x >= 3 * med && x - med >= mat) {
            out.add(Anomaly(t, x, med, 0, null, sample.length, 'mad0'));
          }
        }
        out.sort((a, b) => (b.value - b.median).compareTo(a.value - a.median));
        return out;
      });
  static const anomalyRuleVersion = 'v1';

  // ───────────────────────── FA13 Địa điểm ─────────────────────────
  /// Nhóm theo địa điểm ĐÃ LƯU: toạ độ gần nhau trong [radiusMeters] (mặc định 100 m) hoặc cùng tên địa điểm.
  /// Không gọi GPS / bản đồ / geocode, không suy ra cửa hàng từ toạ độ. Ba phần LOẠI TRỪ NHAU theo từng giao dịch:
  /// nhóm có toạ độ dùng được, nhóm chỉ có tên (kể cả toạ độ lỗi nhưng có tên), [LocationReport.unlocated] (không tên, không
  /// toạ độ dùng được). Toạ độ lỗi / (0,0) không bao giờ thành 0 hay thành ghim ([normalizeCoord]). Thiếu tỷ giá → không cộng,
  /// ghi vào [LocationReport.coverage] (giữ quy tắc chung của báo cáo).
  ///
  /// Map V3 — [within] (vùng phân tích): lọc TỪNG giao dịch theo toạ độ của chính nó TRƯỚC khi gom nhóm 100 m (không quyết định
  /// theo tâm nhóm). Khi có vùng, khoản không có toạ độ dùng được không thuộc vùng nào → bị loại khỏi báo cáo vùng (phần phân tích
  /// vùng liệt kê riêng, không phân bổ theo phỏng đoán). [within].key phải đổi khi hình vùng đổi (khoá bộ nhớ kết quả).
  LocationReport locations(ReportFilter q, {double radiusMeters = 100, RegionTest? within}) => _memo('loc|${q.key}|$radiusMeters|${within?.key ?? ''}', () {
    final p = period(q);
    final clusters = <LocationGroup>[];
    final byName = <String, LocationGroup>{};
    final none = LocationGroup('_none', 'Chưa có vị trí');
    final cov = Coverage();
    var total = 0.0;
    var badCoords = 0;
    // Chênh vĩ độ (m) là cận dưới của khoảng cách → loại nhanh cụm xa trước khi tính haversine (kết quả y hệt quét tuần tự).
    const mPerDegLat = 6371000.0 * math.pi / 180;
    for (final t in select(q, p.from, p.actualTo)) {
      if (t.type != TxType.expense) continue;
      final c = normalizeCoord(t.m['latitude'], t.m['longitude']);
      if (within != null && (c.issue != CoordIssue.ok || !within.test(c.lat, c.lng))) continue;
      final v = baseOf(t);
      if (v == null) {
        cov.miss(t.currencyCode, t.amount);
        continue;
      }
      cov.counted++;
      total += v;
      if (c.issue == CoordIssue.invalid || c.issue == CoordIssue.nullIsland) badCoords++;
      final name = t.location?.trim();
      LocationGroup? g;
      if (c.issue == CoordIssue.ok) {
        final lat = c.lat, lng = c.lng;
        for (final k in clusters) {
          if ((k.lat! - lat).abs() * mPerDegLat > radiusMeters) continue;
          if (haversine(k.lat!, k.lng!, lat, lng) <= radiusMeters) {
            g = k;
            break;
          }
        }
        if (g == null) {
          g = LocationGroup('geo:${clusters.length}', name?.isNotEmpty == true ? name! : 'Vị trí ${lat.toStringAsFixed(3)}, ${lng.toStringAsFixed(3)}')
            ..lat = lat
            ..lng = lng;
          clusters.add(g);
        }
      } else if (name != null && name.isNotEmpty) {
        g = byName.putIfAbsent(name.toLowerCase(), () => LocationGroup('name:${name.toLowerCase()}', name));
      } else {
        g = none;
      }
      g.add(t, v);
    }
    final groups = [...clusters, ...byName.values]..sort((a, b) => b.total.compareTo(a.total));
    for (final g in [...groups, none]) {
      g.share = total > 0 ? g.total / total : 0;
    }
    return LocationReport(groups, none, total, coverage: cov, invalidCoords: badCoords);
  });

  static double haversine(double lat1, double lng1, double lat2, double lng2) {
    const r = 6371000.0;
    double rad(double d) => d * math.pi / 180;
    final dLat = rad(lat2 - lat1), dLng = rad(lng2 - lng1);
    final a = math.pow(math.sin(dLat / 2), 2) + math.cos(rad(lat1)) * math.cos(rad(lat2)) * math.pow(math.sin(dLng / 2), 2);
    return 2 * r * math.asin(math.min(1, math.sqrt(a)));
  }
}

double _median(List<double> sorted) {
  final n = sorted.length;
  if (n == 0) return 0;
  return n.isOdd ? sorted[n ~/ 2] : (sorted[n ~/ 2 - 1] + sorted[n ~/ 2]) / 2;
}

double medianOf(Iterable<double> v) => _median(v.toList()..sort());

/// Phân vị [q] (0–1) theo nội suy tuyến tính.
double quantileOf(List<double> v, double q) {
  if (v.isEmpty) return 0;
  final s = [...v]..sort();
  final pos = (s.length - 1) * q;
  final lo = pos.floor(), hi = pos.ceil();
  return s[lo] + (s[hi] - s[lo]) * (pos - lo);
}

// ───────────────────────────── Kiểu kết quả mở rộng ─────────────────────────────

class SpendingHabits {
  SpendingHabits({
    required this.byWeekday,
    required this.weekdayAverage,
    required this.hourBuckets,
    required this.unknownHour,
    required this.grid,
    required this.count,
    required this.mean,
    required this.median,
    required this.noSpendDays,
    required this.elapsedDays,
    required this.weekendShare,
    required this.smallRepeated,
    required this.smallThreshold,
  });

  /// Tổng chi theo thứ (0 = Thứ Hai) và bình quân trên số lần thứ đó xuất hiện trong phần kỳ đã qua.
  final List<double> byWeekday;
  final List<double?> weekdayAverage;

  /// 0–6h, 6–12h, 12–18h, 18–24h; [unknownHour] = giao dịch không rõ giờ (00:00).
  final List<double> hourBuckets;
  final double unknownHour;

  /// Lưới thứ × khung giờ.
  final List<List<double>> grid;
  final int count;
  final double? mean, median;

  /// Số ngày ĐÃ QUA không ghi nhận chi (ngày tương lai không tính).
  final int noSpendDays, elapsedDays;
  final double? weekendShare;
  final List<({String key, String label, double sum, int count, List<String> ids})> smallRepeated;
  final double smallThreshold;
}

class DriverItem {
  DriverItem(this.key, this.label, this.now, this.then, this.countNow, this.countThen, this.frequencyEffect, this.valueEffect);
  final String key, label;
  final double now, then;
  final int countNow, countThen;

  /// Phân rã (khi cả hai kỳ có giao dịch): delta = (n1 − n0)·avg0 + n1·(avg1 − avg0).
  final double? frequencyEffect, valueEffect;
  double get delta => now - then;
  double? get pct => then > 0 ? delta / then * 100 : null;
  bool get isNew => then == 0 && now > 0;
}

class ChangeDrivers {
  ChangeDrivers(this.items, this.total, this.coverage, this.period, this.comparePeriod, this.topN);
  static final unavailable = ChangeDrivers(const [], 0, Coverage(), null, null, 0);
  final List<DriverItem> items;

  /// Tổng delta = Σ delta danh mục.
  final double total;
  final Coverage coverage;
  final ReportPeriod? period, comparePeriod;
  final int topN;
  bool get available => period != null;

  /// Top tăng / top giảm / phần còn lại gộp "Khác" — tổng ba phần = [total].
  ({List<DriverItem> up, List<DriverItem> down, double other}) get ranked {
    final up = items.where((i) => i.delta > 0).take(topN).toList();
    final down = items.reversed.where((i) => i.delta < 0).take(topN).toList();
    final shown = {...up, ...down};
    final other = items.where((i) => !shown.contains(i)).fold(0.0, (s, i) => s + i.delta);
    return (up: up, down: down, other: other);
  }
}

class SankeyNode {
  SankeyNode(this.key, this.label, this.value, {this.color});
  final String key, label;
  final double value;
  final String? color;
}

/// Phân bổ thu nhập theo kỳ: nguồn thu → tổng thu → nhóm chi + phần dư. Chi > thu → thêm nút "Thiếu hụt" = chi − thu
/// ở phía vào (không gọi là vay / số dư đầu). Hai phía luôn cân bằng: thu + thiếu hụt = chi + dư.
class SankeyData {
  SankeyData({
    required this.sources,
    required this.sinks,
    required this.income,
    required this.expense,
    required this.surplus,
    required this.deficit,
    required this.coverage,
  });
  final List<SankeyNode> sources, sinks;
  final double income, expense, surplus, deficit;
  final Coverage coverage;
  bool get isEmpty => income == 0 && expense == 0;
  double get leftTotal => income + deficit;
  double get rightTotal => expense + surplus;
}

class Anomaly {
  Anomaly(this.txn, this.value, this.median, this.mad, this.z, this.samples, this.rule);
  final Txn txn;
  final double value, median, mad;
  final double? z;
  final int samples;
  final String rule;
  String get dismissKey => '${txn.id}|${ReportEngine.anomalyRuleVersion}';
}

/// Phép thử "toạ độ nằm trong vùng" kèm khoá ổn định của hình vùng (Map V3).
typedef RegionTest = ({String key, bool Function(double lat, double lng) test});

class LocationGroup {
  LocationGroup(this.key, this.label);
  final String key, label;
  double? lat, lng;
  double total = 0, share = 0;
  final List<String> txnIds = [];
  int get count => txnIds.length;

  /// Nhóm có toạ độ dùng được (vẽ được ghim); false = nhóm chỉ có tên / chưa có vị trí.
  bool get hasCoord => lat != null && lng != null;
  void add(Txn t, double v) {
    total += v;
    txnIds.add(t.id);
  }
}

class LocationReport {
  LocationReport(this.groups, this.unlocated, this.total, {Coverage? coverage, this.invalidCoords = 0}) : coverage = coverage ?? Coverage();
  final List<LocationGroup> groups;

  /// Khoản chi không có tên địa điểm và không có toạ độ dùng được.
  final LocationGroup unlocated;

  /// Tổng chi đủ điều kiện (đã quy đổi) = Σ groups + unlocated.
  final double total;

  /// Khoản thiếu tỷ giá — không cộng vào [total], hiện cảnh báo "chưa đầy đủ".
  final Coverage coverage;

  /// Số khoản có toạ độ nhưng không dùng được (lỗi / ngoài phạm vi / (0,0)) — đã xếp vào "chỉ có tên" hoặc "chưa có vị trí".
  final int invalidCoords;
}
