// Vàng trong tài sản ròng (đợt 2C) — CHỈ lớp trình bày trên kết quả đã tính (NetWorthResult) và dữ liệu lô đã lưu.
// Không cộng thêm vào tài sản ròng, không tạo giao dịch, không tạo định giá, không đoán vàng từ tên / ghi chú (chỉ theo mã nhóm).
import 'logic.dart';
import 'net_worth.dart';

/// Nhãn kết quả lãi / lỗ ước tính.
enum GoldPnlKind { profit, loss, breakEven }

/// Lãi / lỗ ước tính của MỘT lô: V − C và (V − C) / C. [value] là giá trị bán lại đã ghi nhận (lần định giá có hiệu lực mới nhất).
class GoldPnl {
  const GoldPnl({required this.cost, required this.value});
  final double cost;
  final double value;

  /// Tính theo đơn vị 10^-4 để không lệch dấu phẩy động (16.200.000 − 16.200.000 = 0 đúng là hòa vốn).
  double get amount => Finance.fromDebtUnits(Finance.toDebtUnits(value) - Finance.toDebtUnits(cost));
  double? get percent => cost > 0 ? amount / cost * 100 : null;
  GoldPnlKind get kind {
    final u = Finance.toDebtUnits(value) - Finance.toDebtUnits(cost);
    return u > 0 ? GoldPnlKind.profit : (u < 0 ? GoldPnlKind.loss : GoldPnlKind.breakEven);
  }

  String get label => switch (kind) {
    GoldPnlKind.profit => 'Lãi',
    GoldPnlKind.loss => 'Lỗ',
    GoldPnlKind.breakEven => 'Hòa vốn',
  };
}

/// "+11,11%" / "−7,41%" / "0,00%" (2 chữ số, dấu trừ chuẩn).
String goldPercentText(double? p) {
  if (p == null) return '';
  final a = p.abs().toStringAsFixed(2).replaceAll('.', ',');
  if (p > 0 && a != '0,00') return '+$a%';
  if (p < 0 && a != '0,00') return '−$a%';
  return '0,00%';
}

/// Trạng thái hiển thị của một lô vàng.
class GoldLot {
  GoldLot({required this.item, required this.value, required this.counted, required this.provisional, this.pnl, this.change, this.lastValuation});
  final NwItem item;

  /// Giá trị đang ghi nhận (định giá mới nhất / giá trị ban đầu / tạm tính theo giá mua) — nguyên tệ của món.
  final double value;

  /// Đang được tính vào tài sản ròng (theo kết quả NetWorthResult, không tự suy).
  final bool counted;

  /// "Tạm tính theo giá mua" — chưa có định giá bán lại độc lập → chưa có lãi / lỗ.
  final bool provisional;

  /// null khi chưa có giá mua hoặc đang tạm tính theo giá mua.
  final GoldPnl? pnl;

  /// Biến động so với lần định giá liền trước (tách khỏi lãi / lỗ). null khi chưa đủ 2 lần định giá.
  final double? change;
  final NwValuation? lastValuation;

  bool get hasCost => item.cost != null;
}

/// Tổng hợp vàng: tách dòng theo ID tài sản từ kết quả đã tính. [countedBase] lấy đúng phần đã nằm trong otherAssets.
class GoldHoldings {
  GoldHoldings._({
    required this.lots,
    required this.countedUnits,
    required this.trackedUnits,
    required this.otherAssetsUnits,
    required this.missingRate,
    required this.includeGold,
  });

  final List<GoldLot> lots;
  final int countedUnits;

  /// Phần theo dõi riêng (không tính vào tài sản ròng), quy về tiền cơ sở. Thiếu tỷ giá → không cộng (đánh dấu [missingRate]).
  final int trackedUnits;

  /// "Tài sản khác" ngoài vàng = nhóm otherAssets − phần vàng đã tính (đúng bằng tổng các dòng còn lại).
  final int otherAssetsUnits;
  final Set<String> missingRate;
  final bool includeGold;

  double get counted => Finance.fromDebtUnits(countedUnits);
  double get tracked => Finance.fromDebtUnits(trackedUnits);
  double get otherAssetsExGold => Finance.fromDebtUnits(otherAssetsUnits);
  bool get isEmpty => lots.isEmpty;
  List<GoldLot> get countedLots => lots.where((l) => l.counted).toList();
  List<GoldLot> get trackedLots => lots.where((l) => !l.counted).toList();

  static GoldHoldings of(Finance f, {NetWorthResult? result, NetWorthOptions? options}) {
    final r = result ?? f.netWorth;
    final o = options ?? NetWorthOptions.of(f.store);
    final nw = NetWorthItems(f.store);
    final goldIds = <String>{};
    final lots = <GoldLot>[];
    for (final i in nw.items) {
      if (!i.isGold) continue;
      goldIds.add(i.id);
      final vals = nw.valuationsOf(i.id);
      final value = nw.currentValue(i);
      final provisional = nw.isProvisional(i);
      final c = i.cost;
      lots.add(
        GoldLot(
          item: i,
          value: value,
          counted: r.linesOf(NwGroup.otherAssets).any((l) => l.sourceId == i.id),
          provisional: provisional,
          pnl: c == null || provisional || c.currency != i.currencyCode || vals.isEmpty ? null : GoldPnl(cost: c.total, value: value),
          change: vals.length >= 2 ? Finance.fromDebtUnits(Finance.toDebtUnits(vals.last.value) - Finance.toDebtUnits(vals[vals.length - 2].value)) : null,
          lastValuation: vals.lastOrNull,
        ),
      );
    }
    var counted = 0;
    for (final l in r.linesOf(NwGroup.otherAssets)) {
      if (goldIds.contains(l.sourceId) && l.base != null) counted += Finance.toDebtUnits(l.base!);
    }
    var tracked = 0;
    final missing = <String>{};
    for (final l in lots.where((l) => !l.counted)) {
      final conv = l.item.currencyCode == r.baseCurrency ? l.value : f.tryConvert(l.value, l.item.currencyCode, r.baseCurrency);
      if (conv == null) {
        missing.add(l.item.currencyCode);
      } else {
        tracked += Finance.toDebtUnits(conv);
      }
    }
    final otherUnits = Finance.toDebtUnits(r.groupTotal(NwGroup.otherAssets)) - counted;
    return GoldHoldings._(
      lots: lots,
      countedUnits: counted,
      trackedUnits: tracked,
      otherAssetsUnits: otherUnits,
      missingRate: missing,
      includeGold: o.includeGoldInNetWorth,
    );
  }

  /// Lãi / lỗ gộp cho một phạm vi lô: tổng (V − C) / tổng C của các lô đủ điều kiện (có vốn + định giá bán lại),
  /// quy về tiền cơ sở. Không lấy trung bình %. [eligible]/[total] = "x/y lô".
  static GoldPnlSummary summarize(Finance f, Iterable<GoldLot> lots, String base) {
    var cost = 0, value = 0, eligible = 0, total = 0;
    for (final l in lots) {
      total++;
      final p = l.pnl;
      if (p == null) continue;
      final cur = l.item.currencyCode;
      final c = cur == base ? p.cost : f.tryConvert(p.cost, cur, base);
      final v = cur == base ? p.value : f.tryConvert(p.value, cur, base);
      if (c == null || v == null) continue;
      eligible++;
      cost += Finance.toDebtUnits(c);
      value += Finance.toDebtUnits(v);
    }
    return GoldPnlSummary(
      eligible: eligible,
      total: total,
      pnl: eligible == 0 ? null : GoldPnl(cost: Finance.fromDebtUnits(cost), value: Finance.fromDebtUnits(value)),
    );
  }
}

class GoldPnlSummary {
  const GoldPnlSummary({required this.eligible, required this.total, this.pnl});
  final int eligible;
  final int total;
  final GoldPnl? pnl;
  bool get partial => eligible < total;
}
