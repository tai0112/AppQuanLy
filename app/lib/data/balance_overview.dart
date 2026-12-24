// Thẻ số dư Tổng quan (đợt 2B) — mô hình thuần (không phụ thuộc giao diện) để thẻ, xem trước và kiểm thử dùng chung.
// Chỉ đọc Finance.totalBalance / Finance.netWorth (NetWorthResult) đã tính; ẩn / hiện dòng KHÔNG đổi phép tính.
import 'gold_holdings.dart';
import 'logic.dart';
import 'models.dart';
import 'net_worth.dart';

/// Tuỳ chọn thẻ số dư — lưu trong HomeLayout ('home'.'balanceCard') theo người dùng. Cấu hình cũ không có khoá → mặc định.
class BalanceCardOptions {
  const BalanceCardOptions({
    this.hero = heroCash,
    this.showBoth = true,
    this.lend = true,
    this.owe = true,
    this.jar = true,
    this.gold = true,
    this.goldPnl = false,
    this.monthly = true,
    this.openExplain = false,
    this.forecast = false,
    this.forecastDelta = false,
    this.forecastLow = false,
    this.forecastChart = false,
  });

  static const heroCash = 'cash', heroNet = 'net';

  /// Số hiển thị lớn: 'cash' = Số dư tài khoản (Finance.totalBalance), 'net' = Tài sản ròng (Finance.netWorth).
  final String hero;

  /// Hiện cả số còn lại bên dưới để đối chiếu.
  final bool showBoth;
  final bool lend, owe, jar, gold, goldPnl, monthly;

  /// Mở sẵn "Cách tính tài sản ròng".
  final bool openExplain;

  /// Dự báo số dư tài khoản (V1): bốn dòng bật tắt độc lập, mặc định tắt để cập nhật app không tự đổi thẻ của người dùng.
  final bool forecast, forecastDelta, forecastLow, forecastChart;
  bool get anyForecast => forecast || forecastDelta || forecastLow || forecastChart;

  static const defaults = BalanceCardOptions();

  factory BalanceCardOptions.fromJson(Object? raw) {
    if (raw is! Map) return defaults;
    bool b(String k, bool d) => raw[k] is bool ? raw[k] as bool : d;
    return BalanceCardOptions(
      hero: raw['hero'] == heroNet ? heroNet : heroCash,
      showBoth: b('showBoth', defaults.showBoth),
      lend: b('lend', defaults.lend),
      owe: b('owe', defaults.owe),
      jar: b('jar', defaults.jar),
      gold: b('gold', defaults.gold),
      goldPnl: b('goldPnl', defaults.goldPnl),
      monthly: b('monthly', defaults.monthly),
      openExplain: b('openExplain', defaults.openExplain),
      forecast: b('forecast', defaults.forecast),
      forecastDelta: b('forecastDelta', defaults.forecastDelta),
      forecastLow: b('forecastLow', defaults.forecastLow),
      forecastChart: b('forecastChart', defaults.forecastChart),
    );
  }

  Map<String, dynamic> toJson() => {
    'hero': hero,
    'showBoth': showBoth,
    'lend': lend,
    'owe': owe,
    'jar': jar,
    'gold': gold,
    'goldPnl': goldPnl,
    'monthly': monthly,
    'openExplain': openExplain,
    'forecast': forecast,
    'forecastDelta': forecastDelta,
    'forecastLow': forecastLow,
    'forecastChart': forecastChart,
  };

  BalanceCardOptions copyWith({
    String? hero,
    bool? showBoth,
    bool? lend,
    bool? owe,
    bool? jar,
    bool? gold,
    bool? goldPnl,
    bool? monthly,
    bool? openExplain,
    bool? forecast,
    bool? forecastDelta,
    bool? forecastLow,
    bool? forecastChart,
  }) => BalanceCardOptions(
    hero: hero ?? this.hero,
    showBoth: showBoth ?? this.showBoth,
    lend: lend ?? this.lend,
    owe: owe ?? this.owe,
    jar: jar ?? this.jar,
    gold: gold ?? this.gold,
    goldPnl: goldPnl ?? this.goldPnl,
    monthly: monthly ?? this.monthly,
    openExplain: openExplain ?? this.openExplain,
    forecast: forecast ?? this.forecast,
    forecastDelta: forecastDelta ?? this.forecastDelta,
    forecastLow: forecastLow ?? this.forecastLow,
    forecastChart: forecastChart ?? this.forecastChart,
  );

  @override
  bool operator ==(Object other) => other is BalanceCardOptions && other.toJson().toString() == toJson().toString();

  @override
  int get hashCode => toJson().toString().hashCode;
}

/// Một khoản nợ đang mở trên thẻ: gốc / đã thanh toán / còn lại (nguyên tệ), có gắn tài khoản không, có đang tính vào ròng không.
class DebtPiece {
  const DebtPiece({
    required this.debt,
    required this.principal,
    required this.paid,
    required this.remaining,
    required this.remainingBase,
    required this.counted,
  });
  final Debt debt;
  final double principal, paid, remaining;

  /// null = thiếu tỷ giá (không quy đổi 1:1).
  final double? remainingBase;
  final bool counted;
  bool get linked => debt.accountId != null;
}

/// Tổng hợp một chiều công nợ (cho vay hoặc đi vay) theo tiền cơ sở.
class DebtSide {
  DebtSide(this.pieces);
  final List<DebtPiece> pieces;

  int _sum(bool Function(DebtPiece) test) =>
      pieces.where((p) => test(p) && p.remainingBase != null).fold(0, (s, p) => s + Finance.toDebtUnits(p.remainingBase!));
  double get total => Finance.fromDebtUnits(_sum((_) => true));
  double get counted => Finance.fromDebtUnits(_sum((p) => p.counted));
  double get linked => Finance.fromDebtUnits(_sum((p) => p.linked));
  double get trackOnly => Finance.fromDebtUnits(_sum((p) => !p.linked));
  Set<String> get missingRate => {
    for (final p in pieces)
      if (p.remainingBase == null) p.debt.currencyCode,
  };
  bool get isEmpty => pieces.isEmpty;
}

/// Một bước trong "Cách tính tài sản ròng". [amount] null = không tính được (thiếu tỷ giá) — không ép về 0.
class ExplainStep {
  const ExplainStep(this.label, this.amount, {this.sign = '', this.note});
  final String label;
  final double? amount;
  final String sign;
  final String? note;
}

class BalanceOverview {
  BalanceOverview._({required this.totalBalance, required this.result, required this.lend, required this.owe, required this.gold, required this.jars});

  final double totalBalance;
  final NetWorthResult result;
  final DebtSide lend, owe;
  final GoldHoldings gold;
  final double jars;

  double get netWorth => result.netWorth;

  static BalanceOverview of(Finance f) {
    final r = f.netWorth;
    DebtSide side(bool isLend) {
      final group = isLend ? NwGroup.receivables : NwGroup.payables;
      final countedIds = {for (final l in r.linesOf(group)) l.sourceId};
      final pieces = <DebtPiece>[];
      for (final d in f.debts.where((d) => d.isLend == isLend)) {
        final rem = f.debtRemaining(d);
        if (rem <= 0) continue;
        pieces.add(
          DebtPiece(
            debt: d,
            principal: d.amount,
            paid: f.debtPaid(d.id),
            remaining: rem,
            remainingBase: d.currencyCode == f.baseCurrency ? rem : f.tryConvert(rem, d.currencyCode, f.baseCurrency),
            counted: countedIds.contains(d.id),
          ),
        );
      }
      pieces.sort((a, b) => (b.remainingBase ?? -1).compareTo(a.remainingBase ?? -1));
      return DebtSide(pieces);
    }

    return BalanceOverview._(
      totalBalance: f.totalBalance,
      result: r,
      lend: side(true),
      owe: side(false),
      gold: GoldHoldings.of(f, result: r),
      jars: r.groupTotal(NwGroup.jars),
    );
  }

  /// Điều chỉnh do tập tài khoản của tài sản ròng khác "Tính vào tổng số dư" (ghi đè, lưu trữ, số dư âm đã nằm trong phần tài khoản).
  double get accountScopeAdjustment => Finance.fromDebtUnits(
    Finance.toDebtUnits(result.groupTotal(NwGroup.accounts)) -
        Finance.toDebtUnits(result.groupTotal(NwGroup.negativeAccounts)) -
        Finance.toDebtUnits(totalBalance),
  );

  /// Các bước từ Số dư tài khoản đến Tài sản ròng — cộng đúng bằng [netWorth] (không trừ tài khoản âm lần hai, vàng chỉ tách khỏi "Tài sản khác").
  List<ExplainStep> get steps {
    final adj = accountScopeAdjustment;
    final r = result;
    return [
      ExplainStep('Số dư tài khoản', totalBalance),
      if (Finance.toDebtUnits(adj) != 0)
        ExplainStep(
          'Điều chỉnh phạm vi tài khoản',
          adj.abs(),
          sign: adj > 0 ? '+ ' : '− ',
          note: r.isComplete ? 'Tài khoản tính vào tài sản ròng khác với "Tính vào tổng số dư"' : 'Gồm phần chênh do thiếu tỷ giá',
        ),
      if (r.groupTotal(NwGroup.jars) != 0) ExplainStep('Hũ tiết kiệm được tính', r.groupTotal(NwGroup.jars), sign: '+ '),
      if (r.groupTotal(NwGroup.receivables) != 0) ExplainStep('Cho vay chưa thu', r.groupTotal(NwGroup.receivables), sign: '+ '),
      if (!gold.isEmpty)
        gold.includeGold
            ? ExplainStep('Vàng, trang sức', gold.counted, sign: '+ ')
            : const ExplainStep('Vàng, trang sức', null, note: 'Không tính vào tài sản ròng'),
      if (Finance.toDebtUnits(gold.otherAssetsExGold) != 0) ExplainStep('Tài sản khác (ngoài vàng)', gold.otherAssetsExGold, sign: '+ '),
      if (r.groupTotal(NwGroup.payables) != 0) ExplainStep('Đi vay chưa trả', r.groupTotal(NwGroup.payables), sign: '− '),
      if (r.groupTotal(NwGroup.otherLiabilities) != 0) ExplainStep('Nghĩa vụ khác', r.groupTotal(NwGroup.otherLiabilities), sign: '− '),
    ];
  }

  /// Tổng các bước (để kiểm chứng = tài sản ròng).
  double get stepsTotal {
    var u = 0;
    for (final s in steps) {
      if (s.amount == null) continue;
      final v = Finance.toDebtUnits(s.amount!);
      u += s.sign.startsWith('−') ? -v : v;
    }
    return Finance.fromDebtUnits(u);
  }
}
