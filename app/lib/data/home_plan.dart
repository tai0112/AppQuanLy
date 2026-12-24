// Tổng quan tài chính (V1–V2): dự báo trên thẻ số dư, mức chi gợi ý hôm nay, khoản sắp tới, cảnh báo thiếu tiền.
// Dart thuần, chạy trên máy: KHÔNG ghi sổ cái, không gọi mạng, không ghi log số tiền. Mọi số lấy từ ForecastEngine / Finance
// với CÙNG bộ giả định ([PlanConfig.assumptions]) mà Thống kê và Mô phỏng dùng → cùng mốc thì cùng kết quả.
import 'dart:convert';
import 'dart:math' as math;

import '../features/registry.dart' show MenuLayout, menuLayoutData;
import 'local_store.dart';
import 'logic.dart';
import 'models.dart';
import 'report/report_planning.dart';

DateTime _day(DateTime d) => DateTime(d.year, d.month, d.day);
DateTime _add(DateTime d, int n) => DateTime(d.year, d.month, d.day + n);
int _units(double v) => Finance.toDebtUnits(v);
double _money(int u) => Finance.fromDebtUnits(u);

/// Mốc kết thúc dự báo.
enum PlanHorizon {
  period('Cuối kỳ'),
  monthEnd('Cuối tháng'),
  salary('Trước lương'),
  d30('30 ngày'),
  d90('90 ngày');

  const PlanHorizon(this.label);
  final String label;
}

/// Một mốc đang chọn được; các mốc trùng ngày được gộp ([kinds] nhiều phần tử). [until] = ngày cuối, tính cả ngày đó.
class PlanHorizonOption {
  const PlanHorizonOption(this.kinds, this.until);
  final List<PlanHorizon> kinds;
  final DateTime until;
  String get label => [for (final (i, k) in kinds.indexed) i == 0 ? k.label : k.label.toLowerCase()].join(', ');
}

/// Lựa chọn của người dùng cho dự báo và mức chi. Lưu cạnh bố cục trang chủ ('homePlan' trong menuLayoutJson) nên theo từng
/// tài khoản, có mặc định khi thiếu khoá, và giữ nguyên khoá lạ của bản mới hơn.
class PlanConfig {
  const PlanConfig({
    this.horizon = PlanHorizon.period,
    this.accountIds,
    this.reserve,
    this.reserveCurrency,
    this.includeDebtCollect = false,
    this.includeUnconfirmed = true,
    this.salaryRuleId,
    this.salaryDay,
    this.upcomingDays = 7,
    this.payFrom = const {},
    this.unknown = const {},
  });

  final PlanHorizon horizon;

  /// Ví dùng để chi và dự báo; null = mọi ví "tính vào tổng" chưa lưu trữ.
  final Set<String>? accountIds;

  /// Mức muốn giữ lại trong các ví trên; null = chưa đặt.
  final double? reserve;
  final String? reserveCurrency;
  final bool includeDebtCollect, includeUnconfirmed;

  /// Lịch thu người dùng xác nhận là lương, hoặc ngày lương tự chọn (1–31; tháng thiếu ngày → ngày cuối tháng).
  final String? salaryRuleId;
  final int? salaryDay;

  /// Khoảng xem "Sắp tới": 1 = hôm nay, 7, 14, 30.
  final int upcomingDays;

  /// Ví dự định trả cho khoản nợ / hũ chưa gắn ví (id nguồn → id ví).
  final Map<String, String> payFrom;
  final Map<String, dynamic> unknown;

  static const upcomingChoices = [1, 7, 14, 30];
  static const _keys = {'horizon', 'accounts', 'reserve', 'reserveCurrency', 'collect', 'unconfirmed', 'salaryRuleId', 'salaryDay', 'upcomingDays', 'payFrom'};

  factory PlanConfig.fromJson(Object? raw) {
    if (raw is! Map) return const PlanConfig();
    final m = raw.cast<String, dynamic>();
    final reserve = m['reserve'], day = m['salaryDay'];
    return PlanConfig(
      horizon: PlanHorizon.values.where((h) => h.name == m['horizon']).firstOrNull ?? PlanHorizon.period,
      accountIds: m['accounts'] is List ? (m['accounts'] as List).whereType<String>().toSet() : null,
      reserve: reserve is num && reserve.isFinite && reserve >= 0 ? reserve.toDouble() : null,
      reserveCurrency: m['reserveCurrency'] is String ? m['reserveCurrency'] as String : null,
      includeDebtCollect: m['collect'] == true,
      includeUnconfirmed: m['unconfirmed'] != false,
      salaryRuleId: m['salaryRuleId'] is String ? m['salaryRuleId'] as String : null,
      salaryDay: day is int && day >= 1 && day <= 31 ? day : null,
      upcomingDays: upcomingChoices.contains(m['upcomingDays']) ? m['upcomingDays'] as int : 7,
      payFrom: m['payFrom'] is Map
          ? {
              for (final e in (m['payFrom'] as Map).entries)
                if (e.key is String && e.value is String) e.key as String: e.value as String,
            }
          : const {},
      unknown: {
        for (final e in m.entries)
          if (!_keys.contains(e.key)) e.key: e.value,
      },
    );
  }

  factory PlanConfig.of(LocalStore store) => PlanConfig.fromJson(menuLayoutData(store)['homePlan']);

  Map<String, dynamic> toJson() => {
    ...unknown,
    'horizon': horizon.name,
    'accounts': ?accountIds?.toList(),
    'reserve': ?reserve,
    'reserveCurrency': ?reserveCurrency,
    'collect': includeDebtCollect,
    'unconfirmed': includeUnconfirmed,
    'salaryRuleId': ?salaryRuleId,
    'salaryDay': ?salaryDay,
    'upcomingDays': upcomingDays,
    if (payFrom.isNotEmpty) 'payFrom': payFrom,
  };

  void save(LocalStore store) {
    final s = store.all(E.appSettings).firstOrNull ?? {};
    final menu = MenuLayout.of(store);
    store.put(E.appSettings, {
      ...s,
      'menuLayoutJson': jsonEncode({...menuLayoutData(store), 'tabs': menu.tabs, 'shortcuts': menu.shortcuts, 'homePlan': toJson()}),
    });
  }

  PlanConfig copyWith({
    PlanHorizon? horizon,
    Set<String>? Function()? accountIds,
    double? Function()? reserve,
    String? reserveCurrency,
    bool? includeDebtCollect,
    bool? includeUnconfirmed,
    String? Function()? salaryRuleId,
    int? Function()? salaryDay,
    int? upcomingDays,
    Map<String, String>? payFrom,
  }) => PlanConfig(
    horizon: horizon ?? this.horizon,
    accountIds: accountIds == null ? this.accountIds : accountIds(),
    reserve: reserve == null ? this.reserve : reserve(),
    reserveCurrency: reserveCurrency ?? this.reserveCurrency,
    includeDebtCollect: includeDebtCollect ?? this.includeDebtCollect,
    includeUnconfirmed: includeUnconfirmed ?? this.includeUnconfirmed,
    salaryRuleId: salaryRuleId == null ? this.salaryRuleId : salaryRuleId(),
    salaryDay: salaryDay == null ? this.salaryDay : salaryDay(),
    upcomingDays: upcomingDays ?? this.upcomingDays,
    payFrom: payFrom ?? this.payFrom,
    unknown: unknown,
  );

  /// Bộ giả định cho ForecastEngine. Ví đã xoá / lưu trữ bị bỏ; không còn ví nào → về mặc định.
  ForecastAssumptions assumptions(Finance f) {
    final live = {
      for (final a in f.accounts)
        if (!a.isArchived) a.id,
    };
    final picked = accountIds?.where(live.contains).toSet();
    return ForecastAssumptions(
      accountIds: picked == null || picked.isEmpty ? null : picked,
      includeDebtCollect: includeDebtCollect,
      includeUnconfirmed: includeUnconfirmed,
      payFrom: {
        for (final e in payFrom.entries)
          if (live.contains(e.value)) e.key: e.value,
      },
    );
  }

  /// Ngày lương kế tiếp SAU [today]; null khi chưa có lịch thu được xác nhận / ngày tự chọn.
  DateTime? nextPayday(Finance f, DateTime today) {
    final rule = f.recurringRules.where((r) => r.id == salaryRuleId && r.isActive && r.type == TxType.income && r.rrule.isNotEmpty).firstOrNull;
    if (rule != null) {
      var due = rule.nextRunAt.toLocal();
      for (var i = 0; i < 400; i++) {
        final done = f.store.get(E.transactions, recurringOccurrenceId(rule.id, due)) != null;
        if (_day(due).isAfter(today) && !done) return _day(due);
        due = Recurrence.nextOccurrence(rule.rrule, due);
      }
      return null;
    }
    final sd = salaryDay;
    if (sd == null) return null;
    DateTime at(int k) => DateTime(today.year, today.month + k, math.min(sd, DateTime(today.year, today.month + k + 1, 0).day));
    return at(0).isAfter(today) ? at(0) : at(1);
  }

  /// Các mốc chọn được, theo thứ tự ngày; trùng ngày thì gộp.
  List<PlanHorizonOption> options(Finance f, DateTime today) {
    final pay = nextPayday(f, today);
    final by = <(PlanHorizon, DateTime)>[
      (PlanHorizon.period, _add(f.monthRange(today).$2, -1)),
      (PlanHorizon.monthEnd, DateTime(today.year, today.month + 1, 0)),
      if (pay != null) (PlanHorizon.salary, _add(pay, -1)),
      (PlanHorizon.d30, _add(today, 29)),
      (PlanHorizon.d90, _add(today, 89)),
    ];
    final out = <PlanHorizonOption>[];
    for (final (k, d) in by) {
      final i = out.indexWhere((o) => o.until == d);
      i < 0 ? out.add(PlanHorizonOption([k], d)) : out[i] = PlanHorizonOption([...out[i].kinds, k], d);
    }
    return out..sort((a, b) => a.until.compareTo(b.until));
  }

  /// Mốc đang chọn; mốc không còn (vd. đã bỏ lịch lương) → cuối kỳ.
  PlanHorizonOption selected(Finance f, DateTime today, [PlanHorizon? h]) {
    final all = options(f, today);
    return all.where((o) => o.kinds.contains(h ?? horizon)).firstOrNull ?? all.firstWhere((o) => o.kinds.contains(PlanHorizon.period));
  }
}

/// Quyền đọc các nguồn góp vào kế hoạch (thiếu quyền → không nêu tên khoản, không suy số từ định mức).
class PlanPerms {
  const PlanPerms({this.debts = true, this.jars = true, this.budgets = true});
  final bool debts, jars, budgets;

  @override
  bool operator ==(Object other) => other is PlanPerms && other.debts == debts && other.jars == jars && other.budgets == budgets;
  @override
  int get hashCode => Object.hash(debts, jars, budgets);
}

/// Trần chi hôm nay từ một định mức tổng tương thích.
class BudgetCap {
  const BudgetCap(this.budget, this.left);
  final Budget budget;
  final double left;
}

/// Mức chi gợi ý hôm nay. B số dư, P nghĩa vụ còn lại, R mức giữ lại, X đã chi linh hoạt hôm nay, D số ngày còn lại (gồm hôm nay).
/// F = B − P − R; L = làm tròn xuống (F + X) / D; còn chi = max(0, min(F, L − X)).
class DailySpend {
  const DailySpend({
    required this.until,
    required this.balance,
    required this.obligations,
    required this.reserve,
    required this.reserveSet,
    required this.spent,
    required this.days,
    required this.free,
    required this.dayLevel,
    required this.left,
    required this.missing,
    this.cap,
    this.budgetsIncomplete = false,
  });

  final DateTime until;
  final double balance, obligations, reserve, spent, free;
  final bool reserveSet;
  final int days;

  /// Mức đầu ngày (L), chưa áp định mức; 0 khi thiếu.
  final double dayLevel;

  /// Còn có thể chi hôm nay (đã áp trần định mức nếu có).
  final double left;

  /// Mã tiền thiếu tỷ giá → chưa kết luận.
  final Set<String> missing;
  final BudgetCap? cap;

  /// Có định mức tổng nhưng còn giao dịch thiếu tỷ giá → không dùng định mức đó làm trần.
  final bool budgetsIncomplete;

  bool get complete => missing.isEmpty;

  /// Thiếu so với kế hoạch (|F| khi F âm).
  double get shortfall => free < 0 ? -free : 0;

  static DailySpend compute({
    required double balance,
    required double obligations,
    required double? reserve,
    required double spent,
    required int days,
    required DateTime until,
    required int decimals,
    Set<String> missing = const {},
    List<BudgetCap> caps = const [],
    bool budgetsIncomplete = false,
  }) {
    final free = _units(balance) - _units(obligations) - _units(reserve ?? 0);
    final (level, left) = split(free, _units(spent), days, decimals);
    var best = left;
    BudgetCap? cap;
    for (final c in caps) {
      final u = math.max(0, _units(c.left));
      if (u < best) {
        best = u;
        cap = c;
      }
    }
    return DailySpend(
      until: until,
      balance: balance,
      obligations: obligations,
      reserve: reserve ?? 0,
      reserveSet: reserve != null,
      spent: spent,
      days: math.max(1, days),
      free: _money(free),
      dayLevel: _money(level),
      left: _money(best),
      missing: missing,
      cap: cap,
      budgetsIncomplete: budgetsIncomplete,
    );
  }

  /// (mức đầu ngày, còn lại) theo đơn vị nhỏ nhất; làm tròn XUỐNG theo số lẻ của tiền tệ.
  static (int, int) split(int free, int spent, int days, int decimals) {
    if (free < 0) return (0, 0);
    final step = math.max(1, Finance.debtUnitScale ~/ math.pow(10, decimals.clamp(0, 4)));
    int floor(int v) => (v / step).floor() * step;
    final level = floor((free + spent) ~/ math.max(1, days));
    return (level, math.max(0, floor(math.min(free, level - spent))));
  }
}

/// Mức thiếu [amount] vào cuối ngày [date].
typedef WalletShort = ({DateTime date, double amount});

/// Kiểm tra một ví có đủ tiền cho các khoản đã gắn với chính ví đó (không tính chi linh hoạt, không tự chuyển tiền).
class WalletCheck {
  const WalletCheck({required this.account, required this.balance, required this.outflow, this.first, this.worst, this.missing = const {}});
  final Account account;

  /// Số dư (tiền chính); null = thiếu tỷ giá.
  final double? balance;
  final double outflow;

  /// Mã tiền của khoản gắn với ví này chưa quy đổi được → chưa kết luận được ví đủ hay thiếu.
  final Set<String> missing;

  /// Lần đầu ví thiếu tiền trả khoản đã gắn, và lần thiếu nhiều nhất (cùng mức thì ngày sớm nhất). Số dư cuối ngày; null = không thiếu.
  /// Luôn hiện ngày và số tiền của CÙNG một cặp.
  final WalletShort? first, worst;
  bool get short => first != null;

  /// Sau lần đầu còn thiếu nhiều hơn → đáng nêu thêm [worst].
  bool get deepens => first != worst;
}

enum PlanAlertKind { incomplete, negative, belowReserve, wallet }

/// Một cảnh báo ưu tiên duy nhất. [before] = ngày tiền về gần nhất sau [date].
class PlanAlert {
  const PlanAlert(this.kind, {this.date, this.amount = 0, this.grows = false, this.before, this.beforeIsSalary = false, this.wallet, this.missing = const {}});
  final PlanAlertKind kind;
  final DateTime? date, before;
  final double amount;

  /// Mức thiếu còn tăng sau ngày đầu tiên.
  final bool grows;
  final bool beforeIsSalary;
  final String? wallet;
  final Set<String> missing;
}

/// Kết quả tổng hợp cho một thời điểm, một chủ, một phiên bản dữ liệu. Phần nặng tính khi có nơi cần (late).
class HomePlan {
  HomePlan(this.f, this.config, DateTime now, {this.perms = const PlanPerms(), PlanHorizon? horizon})
    : today = _day(now),
      engine = ForecastEngine(f, asOf: now),
      assume = config.assumptions(f) {
    options = config.options(f, today);
    this.horizon = config.selected(f, today, horizon);
  }

  final Finance f;
  final PlanConfig config;
  final PlanPerms perms;
  final DateTime today;
  final ForecastEngine engine;
  final ForecastAssumptions assume;
  late final List<PlanHorizonOption> options;
  late final PlanHorizonOption horizon;

  late final Set<String> accounts = assume.accountIds ?? engine.defaultAccounts();

  /// Phạm vi ví khác "Số dư tài khoản" trên thẻ → phải ghi rõ khi hiển thị.
  bool get customScope => assume.accountIds != null && !(accounts.length == engine.defaultAccounts().length && accounts.containsAll(engine.defaultAccounts()));

  late final Forecast forecast = engine.run(until: horizon.until, assume: assume);

  /// Thiếu ví hoặc thiếu tỷ giá → không kết luận.
  String? get blocked {
    if (accounts.isEmpty) return 'Chưa có ví nào trong phạm vi';
    if (!forecast.complete) return 'Thiếu tỷ giá ${forecast.missing.join(', ')}';
    return null;
  }

  double get delta => forecast.endBalance - forecast.startBalance;
  late final DateTime? payday = config.nextPayday(f, today);

  /// Khoản chi đã có lịch lớn nhất tính tới ngày thấp nhất.
  ForecastItem? get biggestDrop {
    final low = forecast.lowest;
    if (low == null) return null;
    ForecastItem? m;
    for (final i in forecast.items) {
      if (i.amount < 0 && !i.date.isAfter(low.date) && (m == null || i.amount < m.amount)) m = i;
    }
    return m;
  }

  /// Mức giữ lại theo tiền chính; null = chưa đặt. Thiếu tỷ giá → [reserveMissing].
  late final double? reserve = config.reserve == null ? null : _reserveBase;
  late final double? _reserveBase = f.tryConvert(config.reserve ?? 0, config.reserveCurrency ?? f.baseCurrency, f.baseCurrency);
  bool get reserveMissing => config.reserve != null && _reserveBase == null;

  late final DailySpend spend = _spend();

  DailySpend _spend() {
    // Không chia tiền cho 30 / 90 ngày (qua kỳ lương sau) → dùng cuối kỳ
    final until = horizon.kinds.every((k) => k == PlanHorizon.d30 || k == PlanHorizon.d90)
        ? config.selected(f, today, PlanHorizon.period).until
        : horizon.until;
    final known = until == horizon.until
        ? (items: forecast.items, missing: forecast.missing, waiting: forecast.waiting)
        : engine.scheduled(accounts, _add(until, 1), assume: assume);
    final owed = known.items.where((i) => i.amount < 0).fold(0, (s, i) => s - _units(i.amount));
    final spent = engine.flexibleSpent(accounts, today);
    final caps = <BudgetCap>[];
    var incomplete = false;
    if (perms.budgets) {
      for (final b in f.budgets.where((b) => b.scope == 1 && b.limit > 0 && b.period != 4)) {
        final (from, to) = f.budgetRange(b, today);
        // Định mức tổng cộng mọi ví: chỉ tương thích khi khoản chi trong kỳ của nó đều thuộc tập ví này
        if (f.inRange(from, to).any((t) => t.type == TxType.expense && !accounts.contains(t.accountId))) continue;
        final st = f.budgetStatus(b, today);
        final remain = f.tryConvert(b.limit - st.spent, b.currencyCode, f.baseCurrency);
        final planned = engine.scheduled(accounts, _day(to), assume: assume);
        if (!st.complete || remain == null || planned.missing.isNotEmpty) {
          incomplete = true;
          continue;
        }
        final due = planned.items.where((i) => i.txType == TxType.expense).fold(0, (s, i) => s - _units(i.amount));
        final free = _units(remain) - due;
        final days = _daysBetween(today, to);
        caps.add(BudgetCap(b, _money(DailySpend.split(free, _units(spent.amount), days, f.decimalsOf(f.baseCurrency)).$2)));
      }
    }
    return DailySpend.compute(
      balance: forecast.startBalance,
      obligations: _money(owed),
      reserve: reserve,
      spent: spent.amount,
      days: _daysBetween(today, _add(until, 1)),
      until: until,
      decimals: f.decimalsOf(f.baseCurrency),
      missing: {...forecast.missing, ...known.missing, ...spent.missing, if (reserveMissing) config.reserveCurrency ?? ''},
      caps: caps,
      budgetsIncomplete: incomplete,
    );
  }

  /// Khoản trong [days] ngày tới (1 = hôm nay; tới trước đầu ngày thứ [days] tính từ hôm nay), khoản quá hạn đứng trước.
  /// `missing` = mã tiền của các khoản trong CÙNG khung đó bị bỏ ra vì thiếu tỷ giá → danh sách chưa đầy đủ.
  ScheduledItems dueWithin([int? days]) {
    final due = engine.scheduled(accounts, _add(today, days ?? config.upcomingDays), assume: assume);
    due.items.sort((a, b) {
      if (a.overdue != b.overdue) return a.overdue ? -1 : 1;
      final c = (a.dueDate ?? a.date).compareTo(b.dueDate ?? b.date);
      return c != 0 ? c : a.amount.compareTo(b.amount);
    });
    return due;
  }

  List<ForecastItem> upcoming([int? days]) => dueWithin(days).items;

  /// Khoản trong kỳ chưa biết ví trả.
  List<ForecastItem> get unlinked => [
    for (final i in forecast.items)
      if (i.accountId == null) i,
  ];

  /// Nợ phải trả chưa có hạn: không thể đưa vào dự báo.
  int get debtsWithoutDue => f.debts.where((d) => d.isBorrow && d.dueDate == null && f.debtRemaining(d) > 0).length;

  late final List<WalletCheck> wallets = [
    for (final a in f.accounts)
      if (accounts.contains(a.id)) _wallet(a),
  ];

  WalletCheck _wallet(Account a) {
    final bal = f.tryConvert(f.balance(a), a.currencyCode, f.baseCurrency);
    final (:items, :missing, waiting: _) = engine.scheduled({a.id}, _add(horizon.until, 1), assume: assume, linkedOnly: true);
    items.sort((x, y) => x.date.compareTo(y.date));
    final out = items.where((i) => i.amount < 0).fold(0.0, (s, i) => s - i.amount);
    // Ví đang âm sẵn (thẻ tín dụng…) không phải "thiếu tiền trả" do lịch → không cảnh báo
    if (bal == null || bal < 0 || out == 0 || missing.isNotEmpty) return WalletCheck(account: a, balance: bal, outflow: out, missing: missing);
    // Đã sắp theo ngày; thu và chi cùng ngày bù nhau vì chưa biết thứ tự trong ngày
    final byDay = <DateTime, int>{};
    for (final i in items) {
      byDay[i.date] = (byDay[i.date] ?? 0) + _units(i.amount);
    }
    var run = _units(bal), min = 0;
    WalletShort? first, worst;
    for (final e in byDay.entries) {
      run += e.value;
      if (run >= min) continue;
      min = run;
      worst = (date: e.key, amount: _money(-run));
      first ??= worst;
    }
    return WalletCheck(account: a, balance: bal, outflow: out, first: first, worst: worst);
  }

  /// Ví thiếu tiền sớm nhất (cùng ngày: theo thứ tự ví).
  WalletCheck? get firstShort {
    WalletCheck? m;
    for (final w in wallets) {
      if (w.short && (m == null || w.first!.date.isBefore(m.first!.date))) m = w;
    }
    return m;
  }

  /// Cảnh báo quan trọng nhất: thiếu dữ liệu → âm tiền → dưới mức giữ lại → ví trả tiền thiếu. null = không có gì cần báo.
  late final PlanAlert? alert = _alert();

  PlanAlert? _alert() {
    if (accounts.isEmpty) return null;
    if (!forecast.complete) return PlanAlert(PlanAlertKind.incomplete, missing: forecast.missing);
    PlanAlert from(PlanAlertKind kind, ForecastPoint first, double floor) {
      final next = forecast.items.where((i) => i.amount > 0 && i.date.isAfter(first.date)).firstOrNull;
      final pay = payday;
      final before = next?.date ?? (pay != null && pay.isAfter(first.date) ? pay : null);
      var worst = floor - first.base;
      for (final p in forecast.points) {
        if (p.date.isBefore(first.date) || (before != null && !p.date.isBefore(before))) continue;
        worst = math.max(worst, floor - p.base);
      }
      return PlanAlert(
        kind,
        date: first.date,
        amount: worst,
        grows: _units(worst) > _units(floor - first.base),
        before: before,
        beforeIsSalary: before != null && before == pay,
      );
    }

    final neg = forecast.points.where((p) => _units(p.base) < 0).firstOrNull;
    if (neg != null) return from(PlanAlertKind.negative, neg, 0);
    final r = reserve;
    if (r != null && r > 0) {
      final low = forecast.points.where((p) => _units(p.base) < _units(r)).firstOrNull;
      if (low != null) return from(PlanAlertKind.belowReserve, low, r);
    }
    final w = firstShort;
    return w == null ? null : PlanAlert(PlanAlertKind.wallet, date: w.first!.date, amount: w.first!.amount, wallet: w.account.name);
  }

  /// Số dư cuối ngày THỰC TẾ của tối đa [days] ngày trước hôm nay, suy ngược từ bút toán đã ghi. Chỉ bắt đầu từ ngày có
  /// bút toán đầu tiên; thiếu tỷ giá → rỗng (không dựng lịch sử giả).
  List<({DateTime date, double balance})> history(int days) => _history[days] ??= _pastBalances(days);
  final _history = <int, List<({DateTime date, double balance})>>{};

  List<({DateTime date, double balance})> _pastBalances(int days) {
    if (!forecast.complete) return const [];
    final from = _add(today, -days);
    final m = f.dailyMoves(accounts, from);
    if (m == null || (m.byDay.isEmpty && !m.earlier)) return const [];
    final moves = m.byDay;
    final first = m.earlier ? from : moves.keys.reduce((a, b) => a.isBefore(b) ? a : b);
    var bal = forecast.startBalance;
    moves.forEach((d, v) {
      if (!d.isBefore(today)) bal -= v;
    });
    final out = <({DateTime date, double balance})>[];
    for (var i = 1; i <= days; i++) {
      final d = _add(today, -i);
      if (d.isBefore(first)) break;
      out.add((date: d, balance: bal));
      bal -= moves[d] ?? 0;
    }
    return out.reversed.toList();
  }

  /// Tên khoản theo quyền xem.
  String labelOf(ForecastItem i) => switch (i.kind) {
    ForecastItemKind.debtDue || ForecastItemKind.debtCollect when !perms.debts => 'Khoản công nợ',
    ForecastItemKind.jarPlan when !perms.jars => 'Khoản tiết kiệm',
    _ => i.label,
  };
}

int _daysBetween(DateTime a, DateTime b) => DateTime.utc(b.year, b.month, b.day).difference(DateTime.utc(a.year, a.month, a.day)).inDays;
