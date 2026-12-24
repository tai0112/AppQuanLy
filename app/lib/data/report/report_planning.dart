// Báo cáo kế hoạch & sức khỏe: dự báo (FA03), mô phỏng (FA15), sức khỏe (FA02), chi phí cố định / định kỳ (FA08),
// quỹ dự phòng (FA09), mục tiêu (FA10), công nợ & tài sản ròng (FA11), tổng kết (FA14).
// Mọi công thức là GIẢ ĐỊNH SẢN PHẨM có phiên bản, công khai trên giao diện — không phải chuẩn tài chính / lời khuyên.
// Không ghi sổ cái, không tạo giao dịch / định kỳ, không gọi mạng.
import 'dart:math' as math;

import '../local_store.dart';
import '../logic.dart';
import '../models.dart';
import '../net_worth.dart';
import '../savings_goals.dart';
import 'report_config.dart';
import 'report_engine.dart';

DateTime _day(DateTime d) => DateTime(d.year, d.month, d.day);
DateTime _addDays(DateTime d, int n) => DateTime(d.year, d.month, d.day + n);

/// Số ngày dân sự từ [a] tới [b] (không lệch khi đổi giờ mùa hè).
int _civilDays(DateTime a, DateTime b) => DateTime.utc(b.year, b.month, b.day).difference(DateTime.utc(a.year, a.month, a.day)).inDays;
double _clamp01(double x) => math.min(1, math.max(0, x));

// ───────────────────────── FA03 / FA15 Dự báo & mô phỏng ─────────────────────────

enum ForecastItemKind { recurring, debtDue, debtCollect, jarPlan, scenario }

/// Một khoản dự kiến (đã biết lịch). [id] ổn định để người dùng loại khỏi mô phỏng.
class ForecastItem {
  const ForecastItem(
    this.id,
    this.kind,
    this.date,
    this.amount,
    this.label, {
    this.needsConfirm = false,
    this.dueDate,
    this.sourceId,
    this.accountId,
    this.txType,
  });
  final String id;
  final ForecastItemKind kind;
  final DateTime date;

  /// Ảnh hưởng tới tập tài khoản: + vào, − ra (đã quy đổi về tiền chính theo tỷ giá hiện tại — giả định có nhãn).
  final double amount;
  final String label;

  /// Chưa rõ ví nào trả (nợ chưa gắn ví, kế hoạch góp hũ) → hiển thị "cần xác nhận" và theo công tắc của người dùng.
  /// KHÔNG phải trạng thái quá hạn: khoản định kỳ đã có ví mà quá hạn vẫn là nghĩa vụ ([overdue]).
  final bool needsConfirm;

  /// Hạn gốc khi khoản đã QUÁ HẠN mà vẫn chưa ghi ([date] = hôm nay, chỉ tính một lần). null = chưa quá hạn.
  final DateTime? dueDate;
  bool get overdue => dueDate != null;

  /// Id quy tắc định kỳ / khoản nợ / hũ (để mở màn gốc); null với khoản mô phỏng.
  final String? sourceId;

  /// Ví sẽ trả / nhận nếu đã biết (ví của quy tắc, của khoản nợ, hoặc ví người dùng chọn); null = chưa gắn ví.
  final String? accountId;

  /// Loại giao dịch của quy tắc định kỳ ([TxType]); null với nợ / hũ / mô phỏng.
  final int? txType;
}

/// Giả định dùng chung cho mọi dự báo (Tổng quan, Thống kê, Mô phỏng) → cùng giả định thì cùng kết quả.
class ForecastAssumptions {
  const ForecastAssumptions({this.accountIds, this.includeDebtCollect = false, this.includeUnconfirmed = true, this.payFrom = const {}});

  /// Tập ví; null = mặc định (chưa lưu trữ, tính vào tổng).
  final Set<String>? accountIds;

  /// Tính nợ phải thu đến hạn (mặc định tắt: không giả định sẽ thu được).
  final bool includeDebtCollect;

  /// Tính các khoản "cần xác nhận" (nợ chưa gắn ví, kế hoạch nạp hũ).
  final bool includeUnconfirmed;

  /// Ví người dùng chọn để trả một khoản nợ / nạp một hũ (id nguồn → id ví). Chỉ là kế hoạch, không sửa khoản nợ hay hũ.
  final Map<String, String> payFrom;
}

/// Các khoản có lịch của một tập ví. [items] và [missing] luôn lấy từ CÙNG các khoản đủ điều kiện:
/// khoản bị loại (ngoài phạm vi, đã ghi, đang tắt, đã góp đủ…) không góp mã tiền nào vào [missing].
/// [waiting] = khoản định kỳ thu về đã quá hạn mà chưa nhận: chỉ để nhắc, không cộng vào số tiền nào.
typedef ScheduledItems = ({List<ForecastItem> items, Set<String> missing, List<ForecastItem> waiting});

/// Khoản chi linh hoạt trong cửa sổ lịch sử chưa quy đổi được (đã lọc ví, thời gian, loại chi).
class HistoryGap {
  const HistoryGap({required this.codes, required this.days, required this.count});
  final Set<String> codes;

  /// Các ngày có khoản chưa quy đổi được (nhiều khoản cùng ngày → một ngày).
  final Set<DateTime> days;
  final int count;
}

/// Lịch sử chi linh hoạt của một tập ví.
class FlexibleHistory {
  const FlexibleHistory({this.daily = const [], this.unstarted = const {}, this.gap});

  /// Chi mỗi ngày trong khoảng quan sát chung (cũ → mới, gồm cả ngày thật sự không chi), không gồm hôm nay.
  final List<double> daily;
  int get days => daily.length;

  /// Ví trong phạm vi chưa có giao dịch nào → chưa có khoảng quan sát chung.
  final Set<String> unstarted;

  /// Khác null = có khoản thiếu tỷ giá nên [daily] thấp hơn thực tế, không được dùng để ước tính.
  final HistoryGap? gap;

  static const minDays = 30, bandDays = 60, maxDays = 90;
  bool get usable => days >= minDays && gap == null;
}

/// Số dư dự kiến lúc HẾT ngày [date] (điểm đầu = hết hôm nay, điểm cuối = hết ngày cuối của khoảng).
class ForecastPoint {
  const ForecastPoint(this.date, this.base, this.low, this.high);
  final DateTime date;
  final double base;
  final double? low, high;
}

/// Thay đổi giả định trong mô phỏng — bất biến, KHÔNG ghi sổ cái.
class Scenario {
  const Scenario({this.extra = const [], this.monthlyExtra = 0, this.flexiblePct = 0, this.excluded = const {}, this.goalMonthly = 0});

  /// Khoản một lần: (ngày, số tiền ±, nhãn).
  final List<({DateTime date, double amount, String label})> extra;

  /// Khoản lặp hàng tháng thêm (± theo tiền chính), bắt đầu từ ngày mai.
  final double monthlyExtra;

  /// Điều chỉnh chi linh hoạt (%): −20 = chi linh hoạt giảm 20%.
  final double flexiblePct;

  /// Id khoản dự kiến bị loại khỏi mô phỏng.
  final Set<String> excluded;

  /// Đóng góp thêm cho mục tiêu mỗi tháng (tiền ra khỏi tài khoản).
  final double goalMonthly;

  bool get isBaseline => extra.isEmpty && monthlyExtra == 0 && flexiblePct == 0 && excluded.isEmpty && goalMonthly == 0;
  Scenario copyWith({
    List<({DateTime date, double amount, String label})>? extra,
    double? monthlyExtra,
    double? flexiblePct,
    Set<String>? excluded,
    double? goalMonthly,
  }) => Scenario(
    extra: extra ?? this.extra,
    monthlyExtra: monthlyExtra ?? this.monthlyExtra,
    flexiblePct: flexiblePct ?? this.flexiblePct,
    excluded: excluded ?? this.excluded,
    goalMonthly: goalMonthly ?? this.goalMonthly,
  );
}

class Forecast {
  Forecast({
    required this.start,
    required this.startBalance,
    required this.items,
    required this.points,
    required this.dailyFlexible,
    required this.history,
    required this.missing,
    required this.assumptions,
    this.spentToday = 0,
    this.waiting = const [],
  });
  final DateTime start;

  /// Chi linh hoạt đã ghi hôm nay (đã nằm trong [startBalance]) → dự báo chỉ trừ phần còn lại của mức thường ngày.
  final double spentToday;

  /// Số dư thực tại asOf của tập tài khoản (không phải lũy kế thu chi).
  final double startBalance;
  final List<ForecastItem> items;
  final List<ForecastPoint> points;

  /// Khoản thu định kỳ quá hạn chưa nhận: không nằm trong [items], không cộng vào đâu.
  final List<ForecastItem> waiting;

  /// Chi linh hoạt ước tính / ngày (trung vị); null = chưa ước tính được ([flexibleIssue]) → chỉ có lịch đã biết.
  final double? dailyFlexible;
  final FlexibleHistory history;
  int get historyDays => history.days;

  /// Vì sao chưa ước tính chi linh hoạt; null = đã ước tính.
  FlexibleIssue? get flexibleIssue => dailyFlexible != null
      ? null
      : history.unstarted.isNotEmpty
      ? FlexibleIssue.unstarted
      : history.days < FlexibleHistory.minDays
      ? FlexibleIssue.short
      : FlexibleIssue.missingRate;

  /// Mã tiền thiếu tỷ giá của số dư, khoản dự kiến hoặc chi hôm nay → dự báo không đầy đủ. Thiếu tỷ giá trong LỊCH SỬ
  /// không nằm ở đây ([history].gap): chỉ mất phần ước tính chi linh hoạt, số dư và khoản có lịch vẫn đúng.
  final Set<String> missing;
  final List<String> assumptions;

  bool get complete => missing.isEmpty;
  double get endBalance => points.isEmpty ? startBalance : points.last.base;

  /// Ngày có số dư cuối ngày thấp nhất (ngày sớm nhất nếu bằng nhau).
  ForecastPoint? get lowest {
    ForecastPoint? m;
    for (final p in points) {
      if (m == null || p.base < m.base) m = p;
    }
    return m;
  }

  ForecastPoint? get firstNegative => points.where((p) => p.base < 0).firstOrNull;
  double get shortfall => points.isEmpty ? 0 : math.max(0, -points.map((p) => p.base).reduce(math.min));
}

enum FlexibleIssue { unstarted, short, missingRate }

class ForecastEngine {
  ForecastEngine(this.f, {DateTime? asOf}) : asOf = asOf ?? DateTime.now();
  final Finance f;
  final DateTime asOf;
  String get base => f.baseCurrency;

  /// Tài khoản thanh khoản mặc định: chưa lưu trữ, tính vào tổng.
  Set<String> defaultAccounts() => {
    for (final a in f.accounts)
      if (!a.isArchived && a.includeInTotal) a.id,
  };

  double? _toBase(double amount, String code) => code == base ? amount : f.tryConvert(amount, code, base);

  /// Các khoản đã có lịch ảnh hưởng tới tập ví [set] từ hôm nay tới TRƯỚC [end] (chưa sắp xếp).
  /// [linkedOnly] = chỉ khoản đã biết ví (dùng khi kiểm tra từng ví).
  /// Mỗi khoản được xét phạm vi, trạng thái, hạn, ví, giả định và số còn phải tính TRƯỚC, rồi mới quy đổi.
  ScheduledItems scheduled(Set<String> set, DateTime end, {ForecastAssumptions assume = const ForecastAssumptions(), bool linkedOnly = false}) {
    final today = _day(asOf);
    final missing = <String>{};
    final items = <ForecastItem>[], waiting = <ForecastItem>[];

    // Định kỳ: các lần chạy từ nextRunAt tới hết khoảng; lần đã thực hiện (giao dịch id tất định đã có) → bỏ, không tính hai lần
    for (final r in f.recurringRules.where((r) => r.isActive && r.rrule.isNotEmpty && r.amount > 0)) {
      final fromIn = set.contains(r.accountId), toIn = r.toAccountId != null && set.contains(r.toAccountId);
      double sign;
      if (r.type == TxType.income) {
        sign = fromIn ? 1 : 0;
      } else if (r.type == TxType.expense) {
        sign = fromIn ? -1 : 0;
      } else {
        sign = fromIn == toIn ? 0 : (fromIn ? -1 : 1); // chuyển trong tập triệt tiêu
      }
      if (sign == 0) continue;
      var due = r.nextRunAt.toLocal();
      var guard = 0;
      while (due.isBefore(end) && guard++ < 400) {
        final realized = f.store.get(E.transactions, recurringTxnId(r.id, due)) != null;
        if (!realized) {
          // Kỳ trước hôm nay chưa ghi: tiền phải ra vẫn là nghĩa vụ → tính một lần vào hôm nay, giữ hạn gốc.
          // Tiền phải vào mà chưa nhận thì không được coi là có → chỉ nhắc.
          final late = due.isBefore(today);
          final v = _toBase(r.amount, r.currencyCode);
          final counted = !late || sign < 0;
          if (v == null) {
            if (counted) missing.add(r.currencyCode);
          } else {
            (counted ? items : waiting).add(
              ForecastItem(
                'rec:${r.id}:${_day(due)}',
                ForecastItemKind.recurring,
                late ? today : _day(due),
                sign * v,
                r.name.isEmpty ? (r.note ?? 'Định kỳ') : r.name,
                dueDate: late ? _day(due) : null,
                sourceId: r.id,
                accountId: fromIn ? r.accountId : r.toAccountId,
                txType: r.type,
              ),
            );
          }
        }
        due = Recurrence.nextOccurrence(r.rrule, due);
      }
    }

    // Nợ phải trả còn lại tới hạn (quá hạn chưa trả → tính vào hôm nay); nợ phải thu chỉ khi người dùng bật (không tự giả định sẽ thu được)
    for (final d in f.debts) {
      final due = d.dueDate;
      if (due == null || !due.isBefore(end)) continue;
      final late = due.isBefore(today);
      if (d.isLend && (!assume.includeDebtCollect || late)) continue;
      final acc = assume.payFrom[d.id] ?? d.accountId;
      if (acc == null ? linkedOnly || !assume.includeUnconfirmed : !set.contains(acc)) continue;
      final rem = f.debtRemaining(d);
      if (rem <= 0) continue;
      final v = _toBase(rem, d.currencyCode);
      if (v == null) {
        missing.add(d.currencyCode);
        continue;
      }
      items.add(
        ForecastItem(
          'debt:${d.id}',
          d.isLend ? ForecastItemKind.debtCollect : ForecastItemKind.debtDue,
          late ? today : _day(due),
          d.isLend ? v : -v,
          d.isLend ? 'Thu nợ: ${d.person}' : 'Trả nợ: ${d.person}',
          needsConfirm: acc == null,
          dueDate: late ? _day(due) : null,
          sourceId: d.id,
          accountId: acc,
        ),
      );
    }

    // Kế hoạch nạp hũ hàng tháng (do người dùng đặt) — tiền rời tài khoản vào hũ. Tháng này chỉ tính phần CHƯA nạp;
    // các tháng sau vào mùng 1; không vượt số còn thiếu của mục tiêu.
    final monthEnd = DateTime(today.year, today.month + 1, 1);
    for (final j in f.store.all(E.savingsJars).map(Jar.new)) {
      final m = j.plannedMonthly;
      if (m == null || m <= 0 || j.isClosed || j.completedAt != null) continue;
      final acc = assume.payFrom[j.id];
      if (acc == null ? linkedOnly || !assume.includeUnconfirmed : !set.contains(acc)) continue;
      var left = j.target > 0 ? j.target - f.jarSaved(j.id) : double.infinity;
      if (left <= 0) continue;
      void add(int k, DateTime date, double want) {
        final a = math.min(want, left);
        if (a <= 0) return;
        left -= a;
        final v = _toBase(a, j.currencyCode);
        if (v == null) {
          missing.add(j.currencyCode);
          return;
        }
        items.add(
          ForecastItem(
            'jar:${j.id}:$k',
            ForecastItemKind.jarPlan,
            date,
            -v,
            'Nạp hũ theo kế hoạch: ${j.name}',
            needsConfirm: acc == null,
            sourceId: j.id,
            accountId: acc,
          ),
        );
      }

      add(-1, today, m - math.max(0, f.jarNetIn(j.id, DateTime(today.year, today.month), monthEnd)));
      for (var k = 0; k < 12; k++) {
        final d = DateTime(today.year, today.month + k + 1, 1);
        if (!d.isBefore(end)) break;
        add(k, d, m);
      }
    }
    return (items: items, missing: missing, waiting: waiting);
  }

  /// Dự báo số dư cho tập ví trong [assume] từ hôm nay: [days] ngày (gồm hôm nay), hoặc tới HẾT ngày [until].
  /// Số dư dự kiến = số dư đầu + vào dự kiến − ra dự kiến − chi linh hoạt. Chỉ kết luận số dư CUỐI ngày.
  Forecast run({
    Set<String>? accountIds,
    int days = 30,
    DateTime? until,
    Scenario scenario = const Scenario(),
    bool includeDebtCollect = false,
    ForecastAssumptions? assume,
  }) {
    final a = assume ?? ForecastAssumptions(accountIds: accountIds, includeDebtCollect: includeDebtCollect);
    final set = a.accountIds ?? defaultAccounts();
    final today = _day(asOf);
    final end = until == null ? _addDays(today, days) : _addDays(_day(until), 1);
    final missing = <String>{};
    var start = 0.0;
    for (final a in f.accounts.where((a) => set.contains(a.id))) {
      final v = _toBase(f.balance(a), a.currencyCode);
      if (v == null) {
        missing.add(a.currencyCode);
      } else {
        start += v;
      }
    }
    final known = scheduled(set, end, assume: a);
    final items = [...known.items];
    missing.addAll(known.missing);

    // Chi linh hoạt: trung vị chi / ngày trong tối đa 90 ngày đầy đủ gần nhất (bỏ khoản từ định kỳ — đã tính ở trên)
    final hist = flexibleHistory(set, today);
    final spent = flexibleSpent(set, today);
    missing.addAll(spent.missing);
    double? flex;
    double? low, high;
    final assumptions = <String>[
      'Số dư đầu = số dư thực của ${set.length} tài khoản tại hôm nay.',
      'Ngoại tệ quy đổi theo tỷ giá hiện tại (giả định, không hạch toán).',
      'Mỗi mốc là số dư cuối ngày; chưa biết giờ nên không kết luận thứ tự thu, chi trong cùng một ngày.',
    ];
    if (hist.usable) {
      flex = medianOf(hist.daily);
      assumptions.add(
        'Chi linh hoạt ≈ ${f.money(flex)} / ngày (trung vị ${hist.days} ngày gần nhất các ví cùng có dữ liệu, không gồm khoản định kỳ). Hôm nay chỉ trừ phần chưa chi.',
      );
      if (hist.days >= FlexibleHistory.bandDays) {
        low = quantileOf(hist.daily, 0.25);
        high = quantileOf(hist.daily, 0.75);
        assumptions.add('Dải thấp / cao theo phân vị 25% / 75% chi hằng ngày — không phải khoảng tin cậy thống kê.');
      }
    } else {
      assumptions.add('${flexibleNote(hist)} Chỉ tính các khoản đã có lịch.');
    }
    if (known.waiting.isNotEmpty) {
      assumptions.add('Khoản thu quá hạn chưa nhận không được cộng: ${{for (final i in known.waiting) i.label}.join(', ')}.');
    }

    // Kịch bản
    final sItems = <ForecastItem>[
      for (final e in scenario.extra) ForecastItem('sc:${e.label}:${e.date}', ForecastItemKind.scenario, _day(e.date), e.amount, e.label),
      if (scenario.monthlyExtra != 0)
        for (var k = 1; k <= 12; k++)
          if (DateTime(today.year, today.month + k, math.min(today.day, 28)).isBefore(end))
            ForecastItem(
              'sc:monthly:$k',
              ForecastItemKind.scenario,
              DateTime(today.year, today.month + k, math.min(today.day, 28)),
              scenario.monthlyExtra,
              'Khoản hàng tháng (mô phỏng)',
            ),
      if (scenario.goalMonthly > 0)
        for (var k = 1; k <= 12; k++)
          if (DateTime(today.year, today.month + k, 1).isBefore(end))
            ForecastItem('sc:goal:$k', ForecastItemKind.scenario, DateTime(today.year, today.month + k, 1), -scenario.goalMonthly, 'Góp mục tiêu (mô phỏng)'),
    ];
    final active = [...items.where((i) => !scenario.excluded.contains(i.id)), ...sItems];
    final byDay = <DateTime, double>{};
    for (final i in active) {
      byDay[i.date] = (byDay[i.date] ?? 0) + i.amount;
    }
    final factor = 1 + scenario.flexiblePct / 100;
    final points = <ForecastPoint>[];
    var bal = start, lo = start, hi = start;
    // Hôm nay: phần đã chi nằm trong số dư đầu → chỉ trừ phần còn lại của mức thường ngày
    double daily(DateTime d, double v) => d == today ? math.max(0, v * factor - spent.amount) : v * factor;
    for (var d = today; d.isBefore(end); d = _addDays(d, 1)) {
      final known = byDay[d] ?? 0;
      bal += known - daily(d, flex ?? 0);
      if (low != null) {
        lo += known - daily(d, high!); // chi cao → số dư thấp
        hi += known - daily(d, low);
      }
      points.add(ForecastPoint(d, bal, low == null ? null : lo, low == null ? null : hi));
    }
    items.sort((a, b) => a.date.compareTo(b.date));
    return Forecast(
      start: today,
      startBalance: start,
      items: [...items, ...sItems],
      points: points,
      dailyFlexible: flex,
      history: hist,
      waiting: known.waiting,
      missing: missing,
      assumptions: assumptions,
      spentToday: spent.amount,
    );
  }

  /// Chi linh hoạt đã ghi trong ngày [day] (chi, không từ định kỳ, thuộc [set]) — cùng định nghĩa với lịch sử chi linh hoạt.
  ({double amount, Set<String> missing}) flexibleSpent(Set<String> set, DateTime day) {
    var sum = 0.0;
    final missing = <String>{};
    for (final t in f.inRange(day, _addDays(day, 1))) {
      if (t.type != TxType.expense || t.recurringRuleId != null || !set.contains(t.accountId)) continue;
      final v = t.currencyCode == base ? t.amount : f.tryConvert(t.amount, t.currencyCode, base, f.at(t));
      v == null ? missing.add(t.currencyCode) : sum += v;
    }
    return (amount: sum, missing: missing);
  }

  /// Chi linh hoạt mỗi ngày trong khoảng quan sát CHUNG của tập ví: từ ngày mọi ví đều đã có giao dịch, tối đa 90 ngày trọn vẹn
  /// trước [today]. Ngày trước khi một ví có dữ liệu không được coi là "chi 0"; ngày thật sự không chi trong khoảng vẫn được giữ.
  FlexibleHistory flexibleHistory(Set<String> set, DateTime today) {
    final started = f.firstTxnAt;
    final unstarted = {
      for (final id in set)
        if (!started.containsKey(id)) id,
    };
    if (set.isEmpty || unstarted.isNotEmpty) return FlexibleHistory(unstarted: unstarted);
    final first = set.map((id) => started[id]!).reduce((a, b) => a.isAfter(b) ? a : b);
    final days = math.min(FlexibleHistory.maxDays, _civilDays(first, today));
    if (days <= 0) return const FlexibleHistory();
    final by = <DateTime, double>{};
    final codes = <String>{}, gapDays = <DateTime>{};
    var gaps = 0;
    final from = _addDays(today, -days);
    for (final t in f.inRange(from, today)) {
      if (t.type != TxType.expense || t.recurringRuleId != null || !set.contains(t.accountId)) continue;
      final d = _day(f.at(t));
      final v = t.currencyCode == base ? t.amount : f.tryConvert(t.amount, t.currencyCode, base, f.at(t));
      if (v == null) {
        gaps++;
        codes.add(t.currencyCode);
        gapDays.add(d);
        continue;
      }
      by[d] = (by[d] ?? 0) + v;
    }
    return FlexibleHistory(
      daily: [for (var i = 0; i < days; i++) by[_addDays(from, i)] ?? 0],
      gap: gaps == 0 ? null : HistoryGap(codes: codes, days: gapDays, count: gaps),
    );
  }

  /// Lý do chưa ước tính chi linh hoạt, dùng chung cho Tổng quan, Thống kê và Mô phỏng. Chỉ gọi khi [h] chưa dùng được.
  String flexibleNote(FlexibleHistory h) {
    if (h.unstarted.isNotEmpty) {
      final names = [
        for (final a in f.accounts)
          if (h.unstarted.contains(a.id)) a.name,
      ];
      return 'Chưa ước tính chi thường ngày vì ví chưa có giao dịch nào: ${names.isEmpty ? 'chưa chọn ví' : names.join(', ')}.';
    }
    if (h.days < FlexibleHistory.minDays) return 'Cần ${FlexibleHistory.minDays} ngày lịch sử, hiện có ${h.days}.';
    final g = h.gap!;
    return 'Chưa ước tính chi thường ngày do thiếu tỷ giá ${(g.codes.toList()..sort()).join(', ')} (${g.count} khoản, ${g.days.length} ngày).';
  }

  /// Id giao dịch tất định mà runDueRecurringRules tạo cho một lần chạy — để biết lần đó đã thực hiện chưa.
  static String recurringTxnId(String ruleId, DateTime due) => recurringOccurrenceId(ruleId, due);
}

/// So sánh mô phỏng với cơ sở.
class ScenarioComparison {
  ScenarioComparison(this.baseline, this.scenario);
  final Forecast baseline, scenario;
  double get endDiff => scenario.endBalance - baseline.endBalance;
}

// ───────────────────────── FA08 Chi phí cố định / định kỳ ─────────────────────────

class FixedCostReport {
  FixedCostReport({required this.groups, required this.recurring, required this.suggestions, required this.total});

  /// Tổng chi theo nhóm: 'fixed' / 'flexible' / 'unclassified' và 'essential' / 'nonEssential' / 'essentialUnclassified'.
  final Map<String, double> groups;
  final List<({RecurringRule rule, DateTime next, bool paidThisPeriod, bool overdue, double? amountBase})> recurring;

  /// Gợi ý khoản lặp lại (≥ 3 lần, khoảng cách gần đều, số tiền trong ±10%) — KHÔNG tự tạo định kỳ.
  final List<({String key, String label, int count, double average, int intervalDays})> suggestions;
  final double total;
}

FixedCostReport fixedCosts(ReportEngine e, ReportFilter q, ReportConfig cfg) {
  final p = e.period(q);
  final f = e.f;
  final classes = cfg.costClasses;
  final groups = <String, double>{'fixed': 0, 'flexible': 0, 'unclassified': 0, 'essential': 0, 'nonEssential': 0, 'essentialUnclassified': 0};
  var total = 0.0;
  for (final t in e.select(q, p.from, p.actualTo)) {
    if (t.type != TxType.expense) continue;
    final v = e.baseOf(t);
    if (v == null) continue;
    total += v;
    final c = classes[t.categoryId] ?? classes[f.rootCategory(t.categoryId)?.id];
    final fixed = c?.fixed;
    groups[fixed == null ? 'unclassified' : (fixed ? 'fixed' : 'flexible')] = groups[fixed == null ? 'unclassified' : (fixed ? 'fixed' : 'flexible')]! + v;
    final ess = c?.essential;
    final k = ess == null ? 'essentialUnclassified' : (ess ? 'essential' : 'nonEssential');
    groups[k] = groups[k]! + v;
  }
  final today = _day(e.asOf);
  final rec = [
    for (final r in f.recurringRules.where((r) => r.isActive && r.type == TxType.expense))
      () {
        // Đã trả trong kỳ = có giao dịch tất định của quy tắc trong kỳ
        final paid = f.inRange(p.from, p.actualTo).any((t) => t.recurringRuleId == r.id);
        final next = r.nextRunAt.toLocal();
        return (
          rule: r,
          next: next,
          paidThisPeriod: paid,
          overdue: next.isBefore(today),
          amountBase: r.currencyCode == e.base ? r.amount : f.tryConvert(r.amount, r.currencyCode, e.base),
        );
      }(),
  ];
  // Gợi ý: nhóm theo danh mục + số tiền làm tròn, trong 180 ngày gần nhất, giao dịch chưa thuộc định kỳ nào
  final hist = f.inRange(_addDays(today, -180), _addDays(today, 1)).where((t) => t.type == TxType.expense && t.recurringRuleId == null).toList();
  final byKey = <String, List<Txn>>{};
  for (final t in hist) {
    byKey.putIfAbsent('${t.categoryId}|${t.currencyCode}', () => []).add(t);
  }
  final sugg = <({String key, String label, int count, double average, int intervalDays})>[];
  byKey.forEach((k, list) {
    if (list.length < 3) return;
    list.sort((a, b) => f.at(a).compareTo(f.at(b)));
    final amounts = list.map((t) => t.amount).toList();
    final avg = amounts.reduce((a, b) => a + b) / amounts.length;
    if (amounts.any((a) => (a - avg).abs() > avg * 0.1)) return;
    final gaps = [for (var i = 1; i < list.length; i++) f.at(list[i]).difference(f.at(list[i - 1])).inDays];
    final g = gaps.reduce((a, b) => a + b) / gaps.length;
    if (g < 6 || gaps.any((x) => (x - g).abs() > math.max(3, g * 0.2))) return;
    final cat = f.category(list.first.categoryId);
    sugg.add((key: k, label: cat?.name ?? 'Chưa phân loại', count: list.length, average: avg, intervalDays: g.round()));
  });
  return FixedCostReport(groups: groups, recurring: rec, suggestions: sugg, total: total);
}

// ───────────────────────── Tháng tài chính hoàn chỉnh ─────────────────────────

/// [n] tháng tài chính HOÀN CHỈNH gần nhất (trước tháng hiện tại) có ít nhất một giao dịch.
List<(DateTime, DateTime)> completeMonths(Finance f, DateTime asOf, {int n = 3, int lookback = 12}) {
  final out = <(DateTime, DateTime)>[];
  var (from, _) = f.monthRange(asOf);
  for (var i = 0; i < lookback && out.length < n; i++) {
    final r = f.monthRange(from.subtract(const Duration(days: 1)));
    from = r.$1;
    if (f.inRange(r.$1, r.$2).any((t) => t.type == TxType.income || t.type == TxType.expense)) out.add(r);
  }
  return out;
}

// ───────────────────────── FA09 Quỹ dự phòng ─────────────────────────

class EmergencyFund {
  EmergencyFund({
    required this.fund,
    required this.essentialMonthly,
    required this.targetMonths,
    required this.months,
    required this.missing,
    required this.reason,
  });
  final double fund;

  /// Chi thiết yếu bình quân tháng (3 tháng hoàn chỉnh); null = chưa xác định.
  final double? essentialMonthly;
  final int targetMonths;

  /// Số tháng = quỹ / chi thiết yếu bình quân; null khi mẫu số không hợp lệ hoặc thiếu phân loại.
  final double? months;
  final Set<String> missing;
  final String? reason;
  double? get gap => essentialMonthly == null ? null : math.max(0, targetMonths * essentialMonthly! - fund);
  double? get progress => essentialMonthly == null || essentialMonthly == 0 ? null : _clamp01(fund / (targetMonths * essentialMonthly!));
}

EmergencyFund emergencyFund(ReportEngine e, ReportConfig cfg) {
  final f = e.f;
  final missing = <String>{};
  var fund = 0.0;
  for (final a in f.accounts.where((a) => cfg.emergencyAccounts.contains(a.id))) {
    final v = a.currencyCode == e.base ? f.balance(a) : f.tryConvert(f.balance(a), a.currencyCode, e.base);
    v == null ? missing.add(a.currencyCode) : fund += v;
  }
  // Tiền trong hũ đã bị trừ khỏi tài khoản khi nạp → cộng hũ không đếm hai lần
  for (final j in f.store.all(E.savingsJars).map(Jar.new).where((j) => cfg.emergencyJars.contains(j.id))) {
    final s = f.jarSaved(j.id);
    final v = j.currencyCode == e.base ? s : f.tryConvert(s, j.currencyCode, e.base);
    v == null ? missing.add(j.currencyCode) : fund += v;
  }
  final classes = cfg.costClasses;
  final essentialIds = {
    for (final x in classes.entries)
      if (x.value.essential == true) x.key,
  };
  String? reason;
  double? monthly;
  if (cfg.emergencyAccounts.isEmpty && cfg.emergencyJars.isEmpty) reason = 'Chưa chọn tài khoản / hũ dành cho dự phòng.';
  if (essentialIds.isEmpty) {
    reason ??= 'Chưa phân loại danh mục nào là chi thiết yếu.';
  } else {
    final months = completeMonths(f, e.asOf);
    if (months.length < 3) {
      reason ??= 'Cần 3 tháng hoàn chỉnh có dữ liệu.';
    } else {
      var sum = 0.0;
      for (final (a, b) in months) {
        for (final t in f.inRange(a, b)) {
          if (t.type != TxType.expense) continue;
          if (!essentialIds.contains(t.categoryId) && !essentialIds.contains(f.rootCategory(t.categoryId)?.id)) continue;
          final v = e.baseOf(t);
          v == null ? missing.add(t.currencyCode) : sum += v;
        }
      }
      monthly = sum / months.length;
      if (monthly <= 0) reason ??= 'Chi thiết yếu 3 tháng gần nhất bằng 0 — chưa xác định được số tháng.';
    }
  }
  final ok = reason == null && monthly != null && monthly > 0;
  return EmergencyFund(
    fund: fund,
    essentialMonthly: ok ? monthly : null,
    targetMonths: cfg.emergencyTargetMonths,
    months: ok ? fund / monthly : null,
    missing: missing,
    reason: reason,
  );
}

// ───────────────────────── FA10 Mục tiêu ─────────────────────────

class GoalProgress {
  GoalProgress({
    required this.jar,
    required this.saved,
    required this.status,
    required this.contribution,
    required this.fromPlan,
    required this.etaMonths,
    required this.neededPerMonth,
  });
  final Jar jar;
  final double saved;
  final JarStatus status;

  /// Đóng góp ròng bình quân tháng (lịch sử ≥ 3 tháng hoàn chỉnh) hoặc kế hoạch người dùng nhập ([fromPlan]).
  final double? contribution;
  final bool fromPlan;

  /// Số tháng để đủ: ceil(max(0, target − saved) / contribution); 0 = đã đủ; null = chưa thể dự báo.
  final int? etaMonths;

  /// Cần góp mỗi tháng để kịp hạn (nếu có hạn).
  final double? neededPerMonth;
  double? get progress => jar.target > 0 ? _clamp01(saved / jar.target) : null;
  bool get funded => status == JarStatus.reached;
  bool get fulfilled => status == JarStatus.completed;
}

List<GoalProgress> goals(ReportEngine e) {
  final f = e.f;
  final months = completeMonths(f, e.asOf, lookback: 24);
  final jarTx = f.store.all(E.jarTransactions).map(JarTxn.new).toList();
  final out = <GoalProgress>[];
  for (final j in f.store.all(E.savingsJars).map(Jar.new)) {
    if (j.isClosed && j.completedAt == null) continue;
    final saved = f.jarSaved(j.id);
    final status = SavingsGoals.status(j, saved);
    double? contrib;
    var fromPlan = false;
    final mine = jarTx.where((t) => t.jarId == j.id).toList();
    final hasHistory = months.length >= 3 && mine.any((t) => t.occurredAt.isBefore(months.last.$1.add(const Duration(days: 1))));
    if (hasHistory) {
      final from = months.last.$1, to = months.first.$2;
      final net = mine.where((t) => !t.occurredAt.isBefore(from) && t.occurredAt.isBefore(to)).fold(0.0, (s, t) => s + t.amount);
      contrib = net / months.length;
    } else if ((j.plannedMonthly ?? 0) > 0) {
      contrib = j.plannedMonthly;
      fromPlan = true;
    }
    int? eta;
    final remaining = math.max(0.0, j.target - saved);
    if (j.target > 0 && remaining <= 1e-9) {
      eta = 0;
    } else if (j.target > 0 && contrib != null && contrib > 0) {
      eta = (remaining / contrib).ceil();
    }
    double? needed;
    final dl = j.deadline;
    if (dl != null && j.target > 0 && remaining > 0) {
      final n = SavingsGoals.periodsUntil(_day(e.asOf), dl);
      needed = n > 0 ? remaining / n : remaining;
    }
    out.add(GoalProgress(jar: j, saved: saved, status: status, contribution: contrib, fromPlan: fromPlan, etaMonths: eta, neededPerMonth: needed));
  }
  return out;
}

// ───────────────────────── FA11 Công nợ & tài sản ròng ─────────────────────────

class DebtReport {
  DebtReport({required this.receivable, required this.payable, required this.aging, required this.upcoming, required this.missing});
  final double receivable, payable;

  /// Nhóm tuổi nợ theo hạn: notDue, d1_30, d31_60, d61_90, d90p, noDue → (phải thu, phải trả).
  final Map<String, ({double receivable, double payable, int count})> aging;
  final List<({Debt debt, double remaining, DateTime due})> upcoming;
  final Set<String> missing;
  static const buckets = ['notDue', 'd1_30', 'd31_60', 'd61_90', 'd90p', 'noDue'];
  static const labels = {
    'notDue': 'Chưa đến hạn',
    'd1_30': 'Quá hạn 1–30 ngày',
    'd31_60': 'Quá hạn 31–60 ngày',
    'd61_90': 'Quá hạn 61–90 ngày',
    'd90p': 'Quá hạn > 90 ngày',
    'noDue': 'Chưa có hạn',
  };
}

/// Nhóm tuổi nợ: hạn == hôm nay → chưa đến hạn; quá 1 ngày → 1–30; 31 → 31–60…
String agingBucket(DateTime? due, DateTime today) {
  if (due == null) return 'noDue';
  final over = _day(today).difference(_day(due)).inDays;
  if (over <= 0) return 'notDue';
  if (over <= 30) return 'd1_30';
  if (over <= 60) return 'd31_60';
  if (over <= 90) return 'd61_90';
  return 'd90p';
}

DebtReport debtReport(ReportEngine e) {
  final f = e.f;
  final today = _day(e.asOf);
  final aging = {for (final b in DebtReport.buckets) b: (receivable: 0.0, payable: 0.0, count: 0)};
  final upcoming = <({Debt debt, double remaining, DateTime due})>[];
  final missing = <String>{};
  var rec = 0.0, pay = 0.0;
  for (final d in f.debts) {
    final rem = f.debtRemaining(d);
    if (rem <= 0) continue;
    final v = d.currencyCode == e.base ? rem : f.tryConvert(rem, d.currencyCode, e.base);
    if (v == null) {
      missing.add(d.currencyCode);
      continue;
    }
    d.isLend ? rec += v : pay += v;
    final b = agingBucket(d.dueDate, today);
    final c = aging[b]!;
    aging[b] = (receivable: c.receivable + (d.isLend ? v : 0), payable: c.payable + (d.isLend ? 0 : v), count: c.count + 1);
    final due = d.dueDate;
    if (due != null && !due.isBefore(today) && due.isBefore(_addDays(today, 31))) upcoming.add((debt: d, remaining: rem, due: due));
  }
  upcoming.sort((a, b) => a.due.compareTo(b.due));
  return DebtReport(receivable: rec, payable: pay, aging: aging, upcoming: upcoming, missing: missing);
}

class NetWorthChange {
  NetWorthChange(this.from, this.to);
  final NwSnapshot? from, to;
  bool get available => from != null && to != null;
  double? get delta => available ? to!.netWorth - from!.netWorth : null;

  /// Chưa có nguồn gốc đủ để tách đóng góp / định giá / tỷ giá → không phân rã (ghi "chưa giải thích").
  bool get decomposed => false;
}

/// Biến động giữa hai mốc THẬT (đầy đủ, cùng tiền chính) gần nhất trong / trước khoảng — không dựng lịch sử giả.
NetWorthChange netWorthChange(Finance f, {DateTime? from, DateTime? to}) {
  final snaps = NetWorthSnapshots.all(f.store).where((s) => s.isComplete && s.baseCurrency == f.baseCurrency).toList();
  if (snaps.length < 2) return NetWorthChange(null, null);
  final inRange = snaps.where((s) => (from == null || !s.date.isBefore(from)) && (to == null || s.date.isBefore(to))).toList();
  if (inRange.length >= 2) return NetWorthChange(inRange.first, inRange.last);
  return NetWorthChange(snaps[snaps.length - 2], snaps.last);
}

// ───────────────────────── FA02 Sức khỏe tài chính ─────────────────────────

class HealthCriterion {
  HealthCriterion(this.id, this.label, this.weight, this.score, this.explain, {this.applicable = true});
  final String id, label;
  final double weight;

  /// 0–100; null = thiếu dữ liệu.
  final double? score;
  final String explain;

  /// false = không áp dụng (vd không có nợ có lịch) → không tính vào trọng số.
  final bool applicable;
}

class HealthScore {
  HealthScore(this.criteria, this.months);
  static const version = 'health-v1';
  final List<HealthCriterion> criteria;
  final List<(DateTime, DateTime)> months;

  double get applicableWeight => criteria.where((c) => c.applicable).fold(0.0, (s, c) => s + c.weight);
  double get coveredWeight => criteria.where((c) => c.applicable && c.score != null).fold(0.0, (s, c) => s + c.weight);

  /// Tỷ lệ trọng số có dữ liệu trên trọng số áp dụng.
  double get coverage => applicableWeight > 0 ? coveredWeight / applicableWeight : 0;

  /// Điểm tổng (chuẩn hoá theo trọng số có dữ liệu) — chỉ công bố khi ≥ 80% trọng số có dữ liệu.
  double? get total {
    if (coverage < 0.8 || coveredWeight == 0) return null;
    return criteria.where((c) => c.applicable && c.score != null).fold(0.0, (s, c) => s + c.weight * c.score!) / coveredWeight;
  }

  String? get band {
    final t = total;
    if (t == null) return null;
    return t < 40 ? 'Cần theo dõi' : (t < 70 ? 'Đang cải thiện' : 'Ổn định theo tiêu chí');
  }

  /// So sánh chỉ hợp lệ khi cùng phiên bản & cùng tập tiêu chí có dữ liệu.
  bool comparableWith(HealthScore o, String otherVersion) =>
      otherVersion == version &&
      {
        for (final c in criteria)
          if (c.score != null) c.id,
      }.containsAll({
        for (final c in o.criteria)
          if (c.score != null) c.id,
      });
}

HealthScore healthScore(ReportEngine e, ReportConfig cfg) {
  final f = e.f;
  final months = completeMonths(f, e.asOf);
  final crit = <HealthCriterion>[];
  if (months.length < 3) {
    return HealthScore([
      HealthCriterion('balance', 'Cân đối thu chi', 25, null, 'Cần 3 tháng tài chính hoàn chỉnh có dữ liệu.'),
      HealthCriterion('goal', 'Tiết kiệm theo kế hoạch', 15, null, 'Cần 3 tháng hoàn chỉnh.'),
      HealthCriterion('budget', 'Giữ định mức', 20, null, 'Cần 3 tháng hoàn chỉnh.'),
      HealthCriterion('debt', 'Nghĩa vụ nợ', 20, null, 'Cần 3 tháng hoàn chỉnh.'),
      HealthCriterion('emergency', 'Quỹ dự phòng', 20, null, 'Cần 3 tháng hoàn chỉnh.'),
    ], months);
  }
  final from = months.last.$1, to = months.first.$2;
  // 1. Cân đối 25%: 100·clamp(((I − E)/I) / 0.2)
  final q = ReportFilter(kind: PeriodKind.custom, anchor: from, from: from, to: to);
  final t = e.totalsOf(e.select(q, from, to));
  crit.add(
    HealthCriterion(
      'balance',
      'Cân đối thu chi',
      25,
      t.income > 0 && t.coverage.complete ? 100 * _clamp01((t.income - t.expense) / t.income / 0.2) : null,
      t.income > 0
          ? 'Tỷ lệ (thu − chi)/thu của 3 tháng = ${((t.income - t.expense) / t.income * 100).toStringAsFixed(1)}%; đạt 20% = 100 điểm.'
          : 'Không có thu nhập trong 3 tháng — chưa xác định.',
    ),
  );
  // 2. Tiết kiệm mục tiêu 15%: đóng góp ròng vào hũ / kế hoạch đóng góp người dùng đặt
  final jars = f.store.all(E.savingsJars).map(Jar.new).where((j) => (j.plannedMonthly ?? 0) > 0).toList();
  if (jars.isEmpty) {
    crit.add(HealthCriterion('goal', 'Tiết kiệm theo kế hoạch', 15, null, 'Chưa có hũ nào đặt kế hoạch góp hằng tháng.'));
  } else {
    final ids = {for (final j in jars) j.id};
    final plan = jars.fold(0.0, (s, j) => s + j.plannedMonthly!) * months.length;
    final net = f.store
        .all(E.jarTransactions)
        .map(JarTxn.new)
        .where((x) => ids.contains(x.jarId) && !x.occurredAt.isBefore(from) && x.occurredAt.isBefore(to))
        .fold(0.0, (s, x) => s + x.amount);
    crit.add(
      HealthCriterion(
        'goal',
        'Tiết kiệm theo kế hoạch',
        15,
        100 * _clamp01(net / plan),
        'Đã góp ròng ${f.money(net)} / kế hoạch ${f.money(plan)} trong 3 tháng.',
      ),
    );
  }
  // 3. Định mức 20%: tỷ lệ (định mức tháng × tháng) không vượt
  final budgets = f.budgets.where((b) => b.period == 3 && b.limit > 0).toList();
  if (budgets.isEmpty) {
    crit.add(HealthCriterion('budget', 'Giữ định mức', 20, null, 'Chưa có định mức theo tháng.'));
  } else {
    // NV05: tháng thiếu tỷ giá mà phần đã biết chưa vượt → chưa kết luận (không tính vào tỷ lệ); đã vượt thì vẫn tính là vượt.
    var ok = 0, all = 0, unknown = 0;
    for (final b in budgets) {
      for (final (a, _) in months) {
        final st = f.budgetStatus(b, a.add(const Duration(days: 1)));
        if (!st.complete && !st.over) {
          unknown++;
          continue;
        }
        all++;
        if (st.within) ok++;
      }
    }
    final note = unknown == 0 ? '' : ' $unknown lượt thiếu tỷ giá chưa đánh giá.';
    crit.add(
      all == 0
          ? HealthCriterion('budget', 'Giữ định mức', 20, null, 'Chưa đủ tỷ giá để đánh giá định mức.$note')
          : HealthCriterion('budget', 'Giữ định mức', 20, 100 * ok / all, '$ok / $all lượt định mức tháng không vượt.$note'),
    );
  }
  // 4. Nghĩa vụ nợ 20%: khoản đi vay đến hạn trong 3 tháng đã trả đủ trước / đúng hạn — không có nợ có hạn → không áp dụng
  final due = f.debts.where((d) => d.isBorrow && d.dueDate != null && !d.dueDate!.isBefore(from) && d.dueDate!.isBefore(to)).toList();
  if (due.isEmpty) {
    crit.add(HealthCriterion('debt', 'Nghĩa vụ nợ', 20, null, 'Không có khoản vay đến hạn trong 3 tháng — không áp dụng.', applicable: false));
  } else {
    var onTime = 0;
    for (final d in due) {
      final paid = f.debtPaymentsOf(d.id).where((p) => !_day(p.occurredAt).isAfter(d.dueDate!)).fold(0.0, (s, p) => s + p.amount);
      if (paid >= d.amount - 1e-9) onTime++;
    }
    crit.add(HealthCriterion('debt', 'Nghĩa vụ nợ', 20, 100 * onTime / due.length, '$onTime / ${due.length} khoản vay đến hạn đã trả đủ đúng hạn.'));
  }
  // 5. Dự phòng 20%: 100·clamp(số tháng / 6)
  final em = emergencyFund(e, cfg);
  crit.add(
    HealthCriterion(
      'emergency',
      'Quỹ dự phòng',
      20,
      em.months == null ? null : 100 * _clamp01(em.months! / 6),
      em.months == null ? (em.reason ?? 'Chưa xác định.') : 'Quỹ đủ ${em.months!.toStringAsFixed(1)} tháng chi thiết yếu; 6 tháng = 100 điểm.',
    ),
  );
  return HealthScore(crit, months);
}

// ───────────────────────── FA14 Tổng kết kỳ ─────────────────────────

class Wrapped {
  Wrapped({
    required this.period,
    required this.totals,
    required this.topCategory,
    required this.noSpendDays,
    required this.goalsCompleted,
    required this.netWorth,
    required this.largestDay,
  });
  final ReportPeriod period;
  final PeriodTotals totals;
  final CategoryRow? topCategory;
  final int noSpendDays;
  final List<Jar> goalsCompleted;
  final NetWorthChange netWorth;
  final DateTime? largestDay;
  bool get empty => totals.count == 0;
  bool get partialPeriod => !period.finished;
}

Wrapped wrapped(ReportEngine e, ReportFilter q) {
  final p = e.period(q);
  final s = e.summary(q);
  final d = e.daily(q);
  final completed = e.f.store
      .all(E.savingsJars)
      .map(Jar.new)
      .where((j) => j.completedAt != null && !j.completedAt!.isBefore(p.from) && j.completedAt!.isBefore(p.actualTo))
      .toList();
  return Wrapped(
    period: p,
    totals: s.current,
    topCategory: e.categories(q, TxType.expense).allRows.firstOrNull,
    noSpendDays: math.max(0, d.elapsedDays - d.daysWithSpend),
    goalsCompleted: completed,
    netWorth: netWorthChange(e.f, from: p.from, to: p.actualTo),
    largestDay: d.maxDay,
  );
}
