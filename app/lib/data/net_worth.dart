import 'dart:convert';

import 'package:uuid/uuid.dart';

import '../core/format.dart';
import 'local_store.dart';
import 'logic.dart';
import 'market.dart' show GoldMath;
import 'models.dart';

/// Nhóm thành phần tài sản ròng. Tài sản: [accounts], [jars], [receivables], [otherAssets];
/// nghĩa vụ: [negativeAccounts], [payables], [otherLiabilities]. Tên enum được lưu trong mốc lịch sử — không đổi tên.
enum NwGroup {
  accounts('Tài khoản', true),
  jars('Hũ tiết kiệm', true),
  receivables('Phải thu', true),
  otherAssets('Tài sản khác', true),
  negativeAccounts('Thẻ tín dụng / số dư âm', false),
  payables('Phải trả', false),
  otherLiabilities('Nghĩa vụ khác', false);

  const NwGroup(this.label, this.isAsset);
  final String label;
  final bool isAsset;

  static List<NwGroup> get assets => values.where((g) => g.isAsset).toList();
  static List<NwGroup> get liabilities => values.where((g) => !g.isAsset).toList();
}

/// Một dòng nguồn (1 tài khoản / hũ / khoản nợ). [original] luôn ≥ 0 theo nguyên tệ; [base] = quy đổi (null = thiếu tỷ giá).
class NwLine {
  const NwLine({required this.group, required this.sourceId, required this.name, required this.currency, required this.original, this.base, this.note});
  final NwGroup group;
  final String sourceId;
  final String name;
  final String currency;
  final double original;
  final double? base;
  final String? note;
}

/// Khoản đang KHÔNG tính vào tài sản ròng (kèm lý do) — để người dùng thấy và bật lại.
/// [gold]: món thuộc nhóm Vàng, trang sức bị loại vì công tắc "Tính vàng vào tài sản ròng" đang tắt.
enum NwExcludedKind { account, jarExternal, debt, item, gold }

class NwExcluded {
  const NwExcluded({required this.kind, required this.sourceId, required this.name, required this.currency, required this.amount, required this.reason});
  final NwExcludedKind kind;
  final String sourceId;
  final String name;
  final String currency;

  /// Có dấu: dương = tài sản bị bỏ ra, âm = nghĩa vụ bị bỏ ra.
  final double amount;
  final String reason;
}

/// Loại & nhóm tài sản / nghĩa vụ nhập tay (khớp kiểm tra phía máy chủ).
class NwItemKind {
  static const asset = 1;
  static const liability = 2;
}

class NwItemGroup {
  const NwItemGroup(this.code, this.label, this.kind);
  final int code;
  final String label;
  final int kind;

  static const all = [
    NwItemGroup(1, 'Vàng, trang sức', NwItemKind.asset),
    NwItemGroup(2, 'Xe cộ', NwItemKind.asset),
    NwItemGroup(3, 'Bất động sản', NwItemKind.asset),
    NwItemGroup(4, 'Đầu tư (cổ phiếu, quỹ, crypto…)', NwItemKind.asset),
    NwItemGroup(5, 'Tiền / tài sản chưa theo dõi', NwItemKind.asset),
    NwItemGroup(9, 'Tài sản khác', NwItemKind.asset),
    NwItemGroup(11, 'Trả góp', NwItemKind.liability),
    NwItemGroup(12, 'Vay ngoài app', NwItemKind.liability),
    NwItemGroup(19, 'Nghĩa vụ khác', NwItemKind.liability),
  ];

  /// Nhóm "Vàng, trang sức" — xác định vàng CHỈ theo mã nhóm (không đoán từ tên / ghi chú).
  static const gold = 1;

  static NwItemGroup of(int code) => all.firstWhere((g) => g.code == code, orElse: () => all.first);
  static List<NwItemGroup> forKind(int kind) => all.where((g) => g.kind == kind).toList();
}

double _num(Object? v) => v is num ? v.toDouble() : double.tryParse('$v') ?? 0;

extension type NwItem(Map<String, dynamic> m) {
  String get id => m['id'];
  int get kind => (m['kind'] as num?)?.toInt() ?? NwItemKind.asset;
  bool get isAsset => kind != NwItemKind.liability;
  int get group => (m['group'] as num?)?.toInt() ?? (isAsset ? 9 : 19);
  String get name => (m['name'] as String?) ?? '';
  String get currencyCode => (m['currencyCode'] as String?) ?? 'VND';
  double? get initialValue => m['initialValue'] == null ? null : _num(m['initialValue']);
  bool get includeInTotal => m['includeInTotal'] != false;
  bool get isArchived => m['isArchived'] == true;
  String? get note => m['note'] as String?;
  int get sortOrder => (m['sortOrder'] as num?)?.toInt() ?? 0;
  String? get syncError => m['_syncError'] as String?;

  /// Tài sản thuộc nhóm Vàng, trang sức (theo mã nhóm).
  bool get isGold => isAsset && group == NwItemGroup.gold;

  /// Giá vốn lô vàng (null = chưa có giá mua — KHÔNG coi là 0, không suy từ [initialValue]).
  GoldCost? get cost => GoldCost.fromMap(m);
}

/// Giá vốn một lô vàng, lưu riêng khỏi giá trị định giá. [total] luôn là tổng tiền thực trả (đã gồm phí).
class GoldCost {
  const GoldCost({
    required this.total,
    required this.quantity,
    required this.unit,
    this.mode = GoldCost.modeTotal,
    this.unitPrice,
    this.priceUnit,
    this.fee,
    required this.currency,
    this.purchaseDate,
  });

  static const modeTotal = 'total', modeUnit = 'unit';

  final double total;
  final double quantity;
  final String unit;
  final String mode;
  final double? unitPrice;
  final String? priceUnit;
  final double? fee;
  final String currency;
  final DateTime? purchaseDate;

  static double? _n(Object? v) => v is num && v.toDouble().isFinite ? v.toDouble() : (v is String ? double.tryParse(v) : null);

  static GoldCost? fromMap(Map<String, dynamic> m) {
    final total = _n(m['costTotal']), qty = _n(m['costQuantity']);
    final unit = m['costUnit'] as String?;
    if (total == null || total <= 0 || qty == null || qty <= 0 || unit == null || !GoldMath.gramsPer.containsKey(unit)) return null;
    return GoldCost(
      total: total,
      quantity: qty,
      unit: unit,
      mode: m['costMode'] == modeUnit ? modeUnit : modeTotal,
      unitPrice: _n(m['costUnitPrice']),
      priceUnit: m['costPriceUnit'] as String?,
      fee: _n(m['costFee']),
      currency: (m['costCurrency'] as String?) ?? (m['currencyCode'] as String?) ?? 'VND',
      purchaseDate: DateTime.tryParse(((m['purchaseDate'] as String?) ?? '').split('T').first),
    );
  }

  /// Khoá đồng bộ (khớp cột máy chủ). Luôn gửi đủ khoá để máy chủ biết đây là hợp đồng mới.
  Map<String, dynamic> toMap() => {
    'costTotal': total,
    'costQuantity': quantity,
    'costUnit': unit,
    'costMode': mode,
    'costUnitPrice': mode == modeUnit ? unitPrice : null,
    'costPriceUnit': mode == modeUnit ? (priceUnit ?? unit) : null,
    'costFee': mode == modeUnit ? fee : null,
    'costCurrency': currency,
    'purchaseDate': purchaseDate == null ? null : Fmt.isoDate(purchaseDate!),
  };

  static const emptyMap = <String, dynamic>{
    'costTotal': null,
    'costQuantity': null,
    'costUnit': null,
    'costMode': null,
    'costUnitPrice': null,
    'costPriceUnit': null,
    'costFee': null,
    'costCurrency': null,
    'purchaseDate': null,
  };

  /// Tổng vốn theo đơn giá: đơn giá × khối lượng (quy đổi đơn vị bằng GoldMath) + tiền công / phí chưa gồm trong giá — cộng MỘT lần.
  /// Làm tròn ở kết quả cuối (10^-4 như tiền công nợ). null nếu thiếu / sai dữ liệu.
  static double? totalFromUnit({required double unitPrice, required String priceUnit, required double quantity, required String qtyUnit, double fee = 0}) {
    if (!fee.isFinite || fee < 0) return null;
    final v = GoldMath.value(pricePerUnit: unitPrice, priceUnit: priceUnit, quantity: quantity, qtyUnit: qtyUnit);
    return v == null ? null : Finance.fromDebtUnits(Finance.toDebtUnits(v + fee));
  }

  /// Kiểm tra giá vốn khi tạo vàng mới / bổ sung vốn. null = hợp lệ.
  static String? validate({double? total, double? quantity, String? unit, DateTime? purchaseDate, DateTime? now}) {
    if (quantity == null || !quantity.isFinite || quantity <= 0) return 'Nhập khối lượng lớn hơn 0';
    if (unit == null || !GoldMath.gramsPer.containsKey(unit)) return 'Chọn đơn vị khối lượng';
    if (total == null || !total.isFinite || total <= 0) return 'Nhập giá bạn đã mua lớn hơn 0';
    if (total > Finance.maxDebtAmount) return 'Giá mua vượt quá giới hạn cho phép';
    if (purchaseDate != null && dateOnly(purchaseDate).isAfter(dateOnly(now ?? DateTime.now()))) return 'Ngày mua không được ở tương lai';
    return null;
  }
}

extension type NwValuation(Map<String, dynamic> m) {
  String get id => m['id'];
  String get itemId => m['itemId'];
  double get value => _num(m['value']);

  /// yyyy-MM-dd (so sánh chuỗi = so sánh ngày).
  String get effectiveDate => ((m['effectiveDate'] as String?) ?? '').split('T').first;
  DateTime get date => DateTime.tryParse(effectiveDate) ?? DateTime(2000);
  String get createdAt => (m['createdAt'] as String?) ?? '';
  String? get note => m['note'] as String?;

  /// Thứ tự cố định để mọi máy chọn cùng "giá trị hiện tại": ngày áp dụng → lúc tạo → Id.
  static int compare(NwValuation a, NwValuation b) {
    final d = a.effectiveDate.compareTo(b.effectiveDate);
    if (d != 0) return d;
    final c = a.createdAt.compareTo(b.createdAt);
    return c != 0 ? c : a.id.compareTo(b.id);
  }
}

extension type NwSnapshot(Map<String, dynamic> m) {
  String get id => m['id'];
  String get snapshotDate => ((m['snapshotDate'] as String?) ?? '').split('T').first;
  DateTime get date => DateTime.tryParse(snapshotDate) ?? DateTime(2000);
  String get baseCurrency => (m['baseCurrency'] as String?) ?? 'VND';
  double get assets => _num(m['assets']);
  double get liabilities => _num(m['liabilities']);
  double get netWorth => _num(m['netWorth']);
  bool get isComplete => m['isComplete'] != false;
  String? get missingCurrencies => m['missingCurrencies'] as String?;
  int get formulaVersion => (m['formulaVersion'] as num?)?.toInt() ?? 1;
  Map<NwGroup, double> get breakdown {
    try {
      final raw = jsonDecode((m['breakdownJson'] as String?) ?? '{}') as Map;
      return {
        for (final g in NwGroup.values)
          if (raw[g.name] is num) g: (raw[g.name] as num).toDouble(),
      };
    } catch (_) {
      return const {};
    }
  }
}

/// Đọc tài sản / nghĩa vụ nhập tay và lịch sử định giá từ kho (bỏ bản bị máy chủ từ chối, bản đã xoá).
class NetWorthItems {
  NetWorthItems(this.store);
  final LocalStore store;

  List<NwItem> get items =>
      store.all(E.netWorthItems).map(NwItem.new).where((i) => i.syncError == null).toList()
        ..sort((a, b) => a.sortOrder != b.sortOrder ? a.sortOrder.compareTo(b.sortOrder) : a.name.compareTo(b.name));

  NwItem? item(String id) {
    final raw = store.get(E.netWorthItems, id);
    return raw == null || raw['deletedAt'] != null ? null : NwItem(raw);
  }

  /// Lịch sử định giá của [itemId], cũ → mới.
  List<NwValuation> valuationsOf(String itemId) => byItem[itemId] ?? const [];

  late final Map<String, List<NwValuation>> byItem = () {
    final map = <String, List<NwValuation>>{};
    for (final v in store.all(E.netWorthValuations).map(NwValuation.new)) {
      if (v.m['_syncError'] != null) continue;
      (map[v.itemId] ??= []).add(v);
    }
    for (final l in map.values) {
      l.sort(NwValuation.compare);
    }
    return map;
  }();

  NwValuation? latest(String itemId) => valuationsOf(itemId).lastOrNull;

  /// Giá trị hiện tại: lần định giá mới nhất, chưa có thì giá trị ban đầu.
  /// Lô vàng mới chưa có định giá bán lại nào: tạm ghi nhận theo giá mua (initialValue được đặt = giá vốn lúc tạo).
  double currentValue(NwItem i) => latest(i.id)?.value ?? i.initialValue ?? 0;

  /// Lô vàng đang "Tạm tính theo giá mua": có giá vốn, chưa có lần định giá bán lại độc lập nào.
  bool isProvisional(NwItem i) {
    final c = i.cost, init = i.initialValue;
    return i.isGold && c != null && init != null && latest(i.id) == null && Finance.toDebtUnits(init) == Finance.toDebtUnits(c.total);
  }
}

/// Tuỳ chọn phạm vi tài sản ròng — lưu trong AppSettings.menuLayoutJson['netWorth'] (đồng bộ giữa các máy),
/// không đụng cờ "Tính vào tổng số dư" của tài khoản.
class NetWorthOptions {
  const NetWorthOptions({
    this.accountOverrides = const {},
    this.jarExternalExcluded = const {},
    this.excludedDebts = const {},
    this.includeGoldInNetWorth = true,
  });

  /// Ghi đè theo tài khoản: true = luôn tính, false = không tính. Không có = theo "Tính vào tổng số dư" & chưa lưu trữ.
  final Map<String, bool> accountOverrides;

  /// Hũ có tiền "nạp ngoài" (không từ tài khoản nào) mà người dùng xác nhận đã ghi ở chỗ khác → không tính phần đó.
  final Set<String> jarExternalExcluded;

  /// Khoản công nợ người dùng loại khỏi tài sản ròng (VD đã ghi trùng ở nơi khác).
  final Set<String> excludedDebts;

  /// "Tính vàng vào tài sản ròng" — tắt thì loại CẢ nhóm Vàng, trang sức (kể cả lô mới); bật thì theo includeInTotal từng món.
  /// Mặc định bật (cấu hình cũ chưa có khoá → giữ nguyên tổng hiện tại).
  final bool includeGoldInNetWorth;

  static const key = 'netWorth';

  factory NetWorthOptions.of(LocalStore store) {
    try {
      final raw = (jsonDecode(store.all(E.appSettings).firstOrNull?['menuLayoutJson'] as String? ?? '{}') as Map)[key];
      if (raw is! Map) return const NetWorthOptions();
      return NetWorthOptions(
        accountOverrides: {
          for (final e in ((raw['accounts'] as Map?) ?? const {}).entries)
            if (e.value is bool) e.key as String: e.value as bool,
        },
        jarExternalExcluded: ((raw['jarExternalExcluded'] as List?) ?? const []).whereType<String>().toSet(),
        excludedDebts: ((raw['excludedDebts'] as List?) ?? const []).whereType<String>().toSet(),
        includeGoldInNetWorth: raw['includeGold'] != false,
      );
    } catch (_) {
      return const NetWorthOptions();
    }
  }

  Map<String, dynamic> toJson() => {
    'accounts': accountOverrides,
    'jarExternalExcluded': jarExternalExcluded.toList(),
    'excludedDebts': excludedDebts.toList(),
    'includeGold': includeGoldInNetWorth,
  };

  /// Khoá so sánh / bộ nhớ đệm (Finance.netWorth tự tính lại khi appSettings đổi — khoá này dùng cho xem trước).
  String get cacheKey => jsonEncode(toJson());

  NetWorthOptions copyWith({Map<String, bool>? accountOverrides, Set<String>? jarExternalExcluded, Set<String>? excludedDebts, bool? includeGoldInNetWorth}) =>
      NetWorthOptions(
        accountOverrides: accountOverrides ?? this.accountOverrides,
        jarExternalExcluded: jarExternalExcluded ?? this.jarExternalExcluded,
        excludedDebts: excludedDebts ?? this.excludedDebts,
        includeGoldInNetWorth: includeGoldInNetWorth ?? this.includeGoldInNetWorth,
      );

  /// Lưu vào menuLayoutJson, giữ nguyên các khoá khác (menu, trang chủ…).
  void save(LocalStore store) {
    final s = store.all(E.appSettings).firstOrNull ?? {};
    Map<String, dynamic> data;
    try {
      data = Map<String, dynamic>.from(jsonDecode(s['menuLayoutJson'] as String? ?? '{}') as Map);
    } catch (_) {
      data = {};
    }
    // Giữ khoá lạ do bản mới hơn ghi trong phần netWorth.
    final old = data[key] is Map ? Map<String, dynamic>.from(data[key] as Map) : <String, dynamic>{};
    data[key] = {...old, ...toJson()};
    store.put(E.appSettings, {...s, 'menuLayoutJson': jsonEncode(data)});
  }
}

class NetWorthResult {
  NetWorthResult({
    required this.baseCurrency,
    required this.lines,
    required this.excluded,
    required this.missingRateCurrencies,
    required int assetsUnits,
    required int liabilitiesUnits,
    required Map<NwGroup, int> groupUnits,
  }) : _assets = assetsUnits,
       _liabilities = liabilitiesUnits,
       _groups = groupUnits;

  static const formulaVersion = 1;

  final String baseCurrency;
  final Map<NwGroup, List<NwLine>> lines;
  final List<NwExcluded> excluded;
  final List<String> missingRateCurrencies;
  final int _assets, _liabilities;
  final Map<NwGroup, int> _groups;

  double get assets => Finance.fromDebtUnits(_assets);
  double get liabilities => Finance.fromDebtUnits(_liabilities);
  double get netWorth => Finance.fromDebtUnits(_assets - _liabilities);
  double groupTotal(NwGroup g) => Finance.fromDebtUnits(_groups[g] ?? 0);
  List<NwLine> linesOf(NwGroup g) => lines[g] ?? const [];

  /// Thiếu tỷ giá ở ít nhất 1 khoản → tổng chưa đầy đủ (không quy đổi 1:1).
  bool get isComplete => missingRateCurrencies.isEmpty;

  /// Tổng theo nhóm (lưu vào mốc lịch sử).
  Map<String, double> get breakdown => {
    for (final g in NwGroup.values)
      if ((_groups[g] ?? 0) != 0) g.name: groupTotal(g),
  };
}

/// Tính tài sản ròng từ dữ liệu thật (thuần nghiệp vụ, không phụ thuộc giao diện).
///
/// Tài sản = số dư dương của tài khoản trong phạm vi + tiền trong hũ + phải thu còn lại;
/// Nợ = |số dư âm| (thẻ tín dụng, thấu chi) + phải trả còn lại; Ròng = Tài sản − Nợ (được phép âm).
///
/// Tài sản / nghĩa vụ nhập tay: giá trị = lần định giá mới nhất (hoặc giá trị ban đầu), không đổi số dư nào.
///
/// Không tính trùng: cho vay / đi vay / nạp hũ CÓ liên kết tài khoản đã làm đổi số dư tài khoản đúng bằng số tiền
/// ghi vào phải thu / phải trả / hũ → ròng không đổi. Phần "nạp ngoài" của hũ và công nợ không liên kết mặc định
/// được tính (tiền không nằm ở tài khoản nào), người dùng có thể loại từng khoản.
class NetWorthCalculator {
  static NetWorthResult compute(Finance f, {NetWorthOptions? options}) {
    final o = options ?? NetWorthOptions.of(f.store);
    final base = f.baseCurrency;
    final lines = <NwGroup, List<NwLine>>{};
    final groupUnits = <NwGroup, int>{};
    final excluded = <NwExcluded>[];
    final missing = <String>{};
    var assets = 0, liabilities = 0;

    void add(NwGroup g, String id, String name, String cur, double amount, {String? note}) {
      if (amount <= 0) return;
      final conv = cur == base ? amount : f.tryConvert(amount, cur, base);
      if (conv == null) missing.add(cur);
      (lines[g] ??= []).add(NwLine(group: g, sourceId: id, name: name, currency: cur, original: amount, base: conv, note: note));
      if (conv == null) return;
      final u = Finance.toDebtUnits(conv);
      groupUnits[g] = (groupUnits[g] ?? 0) + u;
      if (g.isAsset) {
        assets += u;
      } else {
        liabilities += u;
      }
    }

    // 1. Tài khoản
    for (final a in f.accounts) {
      final bal = f.balance(a);
      final inScope = o.accountOverrides[a.id] ?? (a.includeInTotal && !a.isArchived);
      if (!inScope) {
        if (Finance.toDebtUnits(bal) != 0) {
          excluded.add(
            NwExcluded(
              kind: NwExcludedKind.account,
              sourceId: a.id,
              name: a.name,
              currency: a.currencyCode,
              amount: bal,
              reason: o.accountOverrides[a.id] == false ? 'Bạn đã chọn không tính' : (a.isArchived ? 'Tài khoản đã lưu trữ' : 'Không tính vào tổng số dư'),
            ),
          );
        }
        continue;
      }
      if (bal > 0) {
        add(NwGroup.accounts, a.id, a.name, a.currencyCode, bal, note: a.isArchived ? 'Đã lưu trữ' : null);
      } else if (bal < 0) {
        add(NwGroup.negativeAccounts, a.id, a.name, a.currencyCode, -bal, note: a.type == AccType.credit ? 'Dư nợ thẻ' : 'Số dư âm');
      }
    }

    // 2. Hũ: tách phần nạp từ tài khoản (luôn tính — tiền đã rời tài khoản) và phần nạp ngoài (tuỳ chọn)
    final byJar = <String, (int linked, int external)>{};
    for (final t in f.store.all(E.jarTransactions).map(JarTxn.new)) {
      final cur = byJar[t.jarId] ?? (0, 0);
      final u = Finance.toDebtUnits(t.amount);
      byJar[t.jarId] = t.accountId != null ? (cur.$1 + u, cur.$2) : (cur.$1, cur.$2 + u);
    }
    for (final j in f.store.all(E.savingsJars).map(Jar.new)) {
      final (linked, external) = byJar[j.id] ?? (0, 0);
      final total = linked + external;
      if (total <= 0) continue;
      final dropExternal = o.jarExternalExcluded.contains(j.id) && external > 0;
      final counted = (dropExternal ? linked : total).clamp(0, total);
      if (dropExternal) {
        excluded.add(
          NwExcluded(
            kind: NwExcludedKind.jarExternal,
            sourceId: j.id,
            name: '${j.name} (nạp ngoài)',
            currency: j.currencyCode,
            amount: Finance.fromDebtUnits(external < total ? external : total),
            reason: 'Bạn xác nhận đã ghi ở chỗ khác',
          ),
        );
      }
      add(
        NwGroup.jars,
        j.id,
        j.name,
        j.currencyCode,
        Finance.fromDebtUnits(counted),
        note: !dropExternal && external > 0
            ? 'Gồm ${f.money(Finance.fromDebtUnits(external), j.currencyCode)} nạp ngoài'
            : (j.completedAt != null ? 'Đã hoàn thành — tiền còn trong hũ' : (j.isClosed ? 'Đã đóng' : null)),
      );
    }

    // 3. Công nợ: dư gốc còn lại (khoản đã tất toán / xoá / bị máy chủ từ chối không tính)
    for (final d in f.debts) {
      final rem = f.debtRemaining(d);
      if (rem <= 0) continue;
      if (o.excludedDebts.contains(d.id)) {
        excluded.add(
          NwExcluded(
            kind: NwExcludedKind.debt,
            sourceId: d.id,
            name: d.person,
            currency: d.currencyCode,
            amount: d.isLend ? rem : -rem,
            reason: 'Bạn đã chọn không tính',
          ),
        );
        continue;
      }
      add(d.isLend ? NwGroup.receivables : NwGroup.payables, d.id, d.person, d.currencyCode, rem, note: d.accountId == null ? 'Chỉ theo dõi' : null);
    }

    // 4. Tài sản / nghĩa vụ nhập tay (định giá thủ công, không tạo giao dịch)
    final nw = NetWorthItems(f.store);
    for (final i in nw.items) {
      final value = nw.currentValue(i);
      // Công tắc nhóm vàng: kiểm tra NGAY trước khi đưa vào otherAssets (giao diện không trừ thêm).
      if (i.isGold && !o.includeGoldInNetWorth) {
        if (Finance.toDebtUnits(value) != 0) {
          excluded.add(
            NwExcluded(
              kind: NwExcludedKind.gold,
              sourceId: i.id,
              name: i.name,
              currency: i.currencyCode,
              amount: value,
              reason: i.includeInTotal ? 'Đã tắt "Tính vàng vào tài sản ròng"' : 'Đã tắt "Tính vàng vào tài sản ròng" · món này cũng đang bỏ chọn riêng',
            ),
          );
        }
        continue;
      }
      if (!i.includeInTotal) {
        if (Finance.toDebtUnits(value) != 0) {
          excluded.add(
            NwExcluded(
              kind: NwExcludedKind.item,
              sourceId: i.id,
              name: i.name,
              currency: i.currencyCode,
              amount: i.isAsset ? value : -value,
              reason: i.isArchived ? 'Đã lưu trữ, không tính' : 'Bạn đã chọn không tính',
            ),
          );
        }
        continue;
      }
      final last = nw.latest(i.id);
      add(
        i.isAsset ? NwGroup.otherAssets : NwGroup.otherLiabilities,
        i.id,
        i.name,
        i.currencyCode,
        value,
        note: [NwItemGroup.of(i.group).label, if (last != null) 'định giá ${Fmt.date(last.date)}', if (i.isArchived) 'đã lưu trữ'].join(' · '),
      );
    }

    for (final l in lines.values) {
      l.sort((a, b) => (b.base ?? -1).compareTo(a.base ?? -1));
    }
    return NetWorthResult(
      baseCurrency: base,
      lines: lines,
      excluded: excluded,
      missingRateCurrencies: missing.toList()..sort(),
      assetsUnits: assets,
      liabilitiesUnits: liabilities,
      groupUnits: groupUnits,
    );
  }
}

/// Thao tác tài sản / nghĩa vụ nhập tay (tách khỏi UI để kiểm thử). Hàm validate trả thông báo lỗi tiếng Việt, null = hợp lệ.
class NetWorthActions {
  NetWorthActions._();

  static String? validateItem({required int kind, required int group, required String name, required String currencyCode, double? initialValue}) {
    if (kind != NwItemKind.asset && kind != NwItemKind.liability) return 'Loại không hợp lệ';
    if (!NwItemGroup.all.any((g) => g.code == group && g.kind == kind)) return 'Chọn nhóm phù hợp';
    final n = name.trim();
    if (n.isEmpty) return 'Nhập tên';
    if (n.length > 200) return 'Tên tối đa 200 ký tự';
    if (currencyCode.trim().isEmpty) return 'Chọn loại tiền tệ';
    if (initialValue != null && (!initialValue.isFinite || initialValue < 0)) return 'Giá trị không được âm';
    if (initialValue != null && initialValue > Finance.maxDebtAmount) return 'Giá trị vượt quá giới hạn cho phép';
    return null;
  }

  static String? validateValuation({required double value, required DateTime date, DateTime? now}) {
    if (!value.isFinite || value < 0) return 'Giá trị không được âm';
    if (value > Finance.maxDebtAmount) return 'Giá trị vượt quá giới hạn cho phép';
    final today = dateOnly(now ?? DateTime.now());
    if (dateOnly(date).isAfter(today)) return 'Ngày định giá không được ở tương lai';
    return null;
  }

  /// Tạo / sửa tài sản. Lần đầu có giá trị → ghi luôn một lần định giá hôm nay để có lịch sử.
  static Map<String, dynamic> saveItem(
    LocalStore store, {
    String? id,
    required int kind,
    required int group,
    required String name,
    required String currencyCode,
    double? initialValue,
    bool includeInTotal = true,
    String? note,
    DateTime? now,
    GoldCost? cost,
    bool requireGoldCost = false,
  }) {
    final err = validateItem(kind: kind, group: group, name: name, currencyCode: currencyCode, initialValue: initialValue);
    if (err != null) throw ArgumentError(err);
    final existing = id == null ? null : store.get(E.netWorthItems, id);
    final isNew = existing == null;
    final isGold = kind == NwItemKind.asset && group == NwItemGroup.gold;
    final becameGold = isGold && (existing == null || NwItem(existing).group != NwItemGroup.gold || NwItem(existing).kind != NwItemKind.asset);
    final keptCost = isGold && cost == null && existing != null ? GoldCost.fromMap(existing) : null;
    final effCost = cost ?? keptCost;
    if (requireGoldCost && becameGold && effCost == null) throw ArgumentError('Nhập giá bạn đã mua và khối lượng cho vàng mới');
    if (effCost != null && isGold) {
      final cErr = GoldCost.validate(total: effCost.total, quantity: effCost.quantity, unit: effCost.unit, purchaseDate: effCost.purchaseDate, now: now);
      if (cErr != null) throw ArgumentError(cErr);
    }
    // Lô vàng mới không nhập giá bán lại → tạm ghi nhận theo giá mua (không tạo bản định giá: chưa có định giá độc lập).
    final provisional = isNew && isGold && initialValue == null && effCost != null;
    final rec = store.put(E.netWorthItems, {
      ...?existing,
      if (id != null) 'id': id,
      'kind': kind,
      'group': group,
      'name': name.trim(),
      'currencyCode': currencyCode.trim().toUpperCase(),
      'initialValue': provisional ? effCost.total : initialValue,
      'includeInTotal': includeInTotal,
      'isArchived': existing?['isArchived'] ?? false,
      'note': (note?.trim().isEmpty ?? true) ? null : note!.trim(),
      // Chỉ gửi khoá giá vốn khi có vốn, hoặc để xoá vốn cũ khi món không còn là vàng (máy chủ chỉ bắt vốn khi gói có khoá costTotal).
      if (isGold && effCost != null) ...effCost.toMap() else if (existing?.containsKey('costTotal') ?? false) ...GoldCost.emptyMap,
    });
    if (isNew && initialValue != null) {
      addValuation(store, itemId: rec['id'] as String, value: initialValue, date: now ?? DateTime.now(), note: 'Giá trị ban đầu', now: now);
    }
    return rec;
  }

  static Map<String, dynamic> addValuation(
    LocalStore store, {
    required String itemId,
    required double value,
    required DateTime date,
    String? note,
    DateTime? now,
  }) {
    final err = validateValuation(value: value, date: date, now: now);
    if (err != null) throw ArgumentError(err);
    return store.put(E.netWorthValuations, {
      'itemId': itemId,
      'value': value,
      'effectiveDate': Fmt.isoDate(date),
      'note': (note?.trim().isEmpty ?? true) ? null : note!.trim(),
    });
  }

  static void deleteValuation(LocalStore store, String id) => store.remove(E.netWorthValuations, id);

  /// Bổ sung / sửa giá vốn của một lô vàng — thao tác riêng (giao diện hỏi xác nhận). Không đụng định giá / initialValue / lịch sử.
  static void setGoldCost(LocalStore store, String id, GoldCost cost, {DateTime? now}) {
    final raw = store.get(E.netWorthItems, id);
    if (raw == null || !NwItem(raw).isGold) throw ArgumentError('Chỉ tài sản nhóm Vàng, trang sức có giá vốn');
    final err = GoldCost.validate(total: cost.total, quantity: cost.quantity, unit: cost.unit, purchaseDate: cost.purchaseDate, now: now);
    if (err != null) throw ArgumentError(err);
    store.put(E.netWorthItems, {...raw, ...cost.toMap()});
  }

  /// Lưu trữ: ẩn khỏi danh sách đang dùng; [includeInTotal] cho biết có còn tính vào tổng không.
  static void setArchived(LocalStore store, String id, {required bool archived, required bool includeInTotal}) {
    final raw = store.get(E.netWorthItems, id);
    if (raw == null) return;
    store.put(E.netWorthItems, {...raw, 'isArchived': archived, 'includeInTotal': includeInTotal});
  }

  static void setIncluded(LocalStore store, String id, bool include) {
    final raw = store.get(E.netWorthItems, id);
    if (raw == null) return;
    store.put(E.netWorthItems, {...raw, 'includeInTotal': include});
  }

  /// Xoá mềm tài sản và mọi lần định giá (mốc lịch sử cũ giữ nguyên).
  static void deleteItem(LocalStore store, String id) {
    for (final v in store.all(E.netWorthValuations).where((v) => v['itemId'] == id).toList()) {
      store.remove(E.netWorthValuations, v['id'] as String, notify: false);
    }
    store.remove(E.netWorthItems, id);
  }

  /// Tên gần giống tài khoản / hũ / khoản nợ / tài sản đã có → cảnh báo có thể tính trùng.
  static List<String> similarNames(Finance f, String name, {String? exceptId}) {
    final q = Fmt.fold(name.trim());
    if (q.length < 3) return const [];
    bool near(String other) {
      final o = Fmt.fold(other.trim());
      return o.length >= 3 && (o == q || o.contains(q) || q.contains(o));
    }

    return [
      for (final a in f.accounts)
        if (near(a.name)) 'tài khoản "${a.name}"',
      for (final j in f.store.all(E.savingsJars).map(Jar.new))
        if (near(j.name)) 'hũ "${j.name}"',
      for (final d in f.debts)
        if (near(d.person)) 'khoản nợ "${d.person}"',
      for (final i in NetWorthItems(f.store).items)
        if (i.id != exceptId && near(i.name)) 'tài sản "${i.name}"',
    ];
  }
}

/// Mốc lịch sử theo ngày. Id = UUID v5(userKey + ngày) → mở app nhiều lần / nhiều máy cùng ngày đều ra một Id,
/// đồng bộ thành cập nhật chứ không sinh bản trùng. Chỉ ghi mốc HÔM NAY; ngày đã qua đứng yên.
class NetWorthSnapshots {
  NetWorthSnapshots._();

  static const _namespace = '6f1c2a4e-8b3d-5f70-9a21-4c5d6e7f8a90';

  static String idFor(String userKey, DateTime day) => const Uuid().v5(_namespace, '$userKey|${Fmt.isoDate(day)}');

  static List<NwSnapshot> all(LocalStore store) =>
      store.all(E.netWorthSnapshots).map(NwSnapshot.new).where((s) => s.m['_syncError'] == null).toList()
        ..sort((a, b) => a.snapshotDate.compareTo(b.snapshotDate));

  /// Ghi / cập nhật mốc hôm nay từ [r]. Trả true nếu có ghi. Không ghi khi:
  /// chưa có tài khoản nào; mốc đầy đủ đã có mà lần này thiếu tỷ giá; số liệu không đổi (tránh ghi & đồng bộ thừa).
  static bool writeToday(Finance f, {required String userKey, DateTime? now}) {
    final store = f.store;
    if (f.accounts.isEmpty) return false;
    final day = dateOnly(now ?? DateTime.now());
    final id = idFor(userKey, day);
    final r = f.netWorth;
    final existingRaw = store.get(E.netWorthSnapshots, id);
    final existing = existingRaw == null || existingRaw['deletedAt'] != null ? null : NwSnapshot(existingRaw);
    if (existing != null && existing.isComplete && !r.isComplete) return false;
    final data = <String, dynamic>{
      'id': id,
      'snapshotDate': Fmt.isoDate(day),
      'baseCurrency': r.baseCurrency,
      'assets': r.assets,
      'liabilities': r.liabilities,
      'netWorth': r.netWorth,
      'breakdownJson': jsonEncode(r.breakdown),
      'isComplete': r.isComplete,
      'missingCurrencies': r.missingRateCurrencies.isEmpty ? null : r.missingRateCurrencies.join(','),
      'formulaVersion': NetWorthResult.formulaVersion,
    };
    if (existing != null && data.entries.every((e) => '${existingRaw![e.key]}' == '${e.value}' || (e.value is num && _num(existingRaw[e.key]) == e.value))) {
      return false;
    }
    store.put(E.netWorthSnapshots, {...?existingRaw, ...data});
    return true;
  }
}

/// Một điểm trên biểu đồ lịch sử (mốc thật hoặc "hôm nay" tính trực tiếp).
class NwPoint {
  const NwPoint({
    required this.date,
    required this.netWorth,
    required this.assets,
    required this.liabilities,
    required this.baseCurrency,
    required this.isComplete,
    required this.formulaVersion,
    this.breakdown = const {},
    this.live = false,
  });
  final DateTime date;
  final double netWorth, assets, liabilities;
  final String baseCurrency;
  final bool isComplete;
  final int formulaVersion;
  final Map<NwGroup, double> breakdown;
  final bool live;

  factory NwPoint.of(NwSnapshot s) => NwPoint(
    date: s.date,
    netWorth: s.netWorth,
    assets: s.assets,
    liabilities: s.liabilities,
    baseCurrency: s.baseCurrency,
    isComplete: s.isComplete,
    formulaVersion: s.formulaVersion,
    breakdown: s.breakdown,
  );
}

/// Khoảng thời gian của biểu đồ.
enum NwRange {
  m1('1T', 1),
  m3('3T', 3),
  m6('6T', 6),
  y1('1N', 12),
  all('Tất cả', 0);

  const NwRange(this.label, this.months);
  final String label;
  final int months;

  /// Ngày bắt đầu (null = tất cả).
  DateTime? start(DateTime today) => months == 0 ? null : DateTime(today.year, today.month - months, today.day);
}

/// Thay đổi so với mốc trước đầu khoảng. [percent] = null khi không so % được (khác tiền cơ sở / công thức, mốc trước ≤ 0).
class NwGrowth {
  const NwGrowth({required this.from, required this.delta, this.percent, this.reason});
  final NwPoint from;
  final double delta;
  final double? percent;
  final String? reason;
}

class NetWorthHistory {
  NetWorthHistory._();

  /// Các mốc + điểm hôm nay (thay mốc hôm nay nếu có), cũ → mới.
  static List<NwPoint> points(List<NwSnapshot> snaps, NetWorthResult live, DateTime today) {
    final t = dateOnly(today);
    final list = [
      for (final s in snaps)
        if (dateOnly(s.date).isBefore(t)) NwPoint.of(s),
    ];
    list.add(
      NwPoint(
        date: t,
        netWorth: live.netWorth,
        assets: live.assets,
        liabilities: live.liabilities,
        baseCurrency: live.baseCurrency,
        isComplete: live.isComplete,
        formulaVersion: NetWorthResult.formulaVersion,
        breakdown: {for (final g in NwGroup.values) g: live.groupTotal(g)},
        live: true,
      ),
    );
    return list;
  }

  static List<NwPoint> inRange(List<NwPoint> all, NwRange range, DateTime today) {
    final start = range.start(dateOnly(today));
    return start == null ? all : all.where((p) => !p.date.isBefore(start)).toList();
  }

  /// So với mốc gần nhất TRƯỚC đầu khoảng; chưa có thì mốc đầu tiên trong khoảng (không tính điểm hôm nay).
  static NwGrowth? growth(List<NwPoint> all, NwRange range, DateTime today) {
    if (all.length < 2) return null;
    final now = all.last;
    final start = range.start(dateOnly(today));
    NwPoint? from;
    if (start != null) from = all.lastWhere((p) => p.date.isBefore(start) && !p.live, orElse: () => all.first);
    from ??= all.first;
    if (identical(from, now) || from.live) return null;
    final delta = now.netWorth - from.netWorth;
    String? reason;
    if (from.baseCurrency != now.baseCurrency) {
      reason = 'Tiền cơ sở đã đổi (${from.baseCurrency} → ${now.baseCurrency})';
    } else if (from.formulaVersion != now.formulaVersion) {
      reason = 'Cách tính đã thay đổi';
    } else if (from.netWorth <= 0) {
      reason = 'Mốc trước không dương nên không tính %';
    }
    return NwGrowth(from: from, delta: delta, percent: reason == null ? delta / from.netWorth * 100 : null, reason: reason);
  }
}
