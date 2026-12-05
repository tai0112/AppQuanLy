import 'dart:convert';

import 'local_store.dart';
import 'logic.dart';
import 'models.dart';

/// Nhóm thành phần tài sản ròng. Tài sản: [accounts], [jars], [receivables]; nghĩa vụ: [negativeAccounts], [payables].
/// (Giai đoạn 2 thêm tài sản / nghĩa vụ nhập tay.)
enum NwGroup {
  accounts('Tài khoản', true),
  jars('Hũ tiết kiệm', true),
  receivables('Phải thu', true),
  negativeAccounts('Thẻ tín dụng / số dư âm', false),
  payables('Phải trả', false);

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
enum NwExcludedKind { account, jarExternal, debt }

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

/// Tuỳ chọn phạm vi tài sản ròng — lưu trong AppSettings.menuLayoutJson['netWorth'] (đồng bộ giữa các máy),
/// không đụng cờ "Tính vào tổng số dư" của tài khoản.
class NetWorthOptions {
  const NetWorthOptions({this.accountOverrides = const {}, this.jarExternalExcluded = const {}, this.excludedDebts = const {}});

  /// Ghi đè theo tài khoản: true = luôn tính, false = không tính. Không có = theo "Tính vào tổng số dư" & chưa lưu trữ.
  final Map<String, bool> accountOverrides;

  /// Hũ có tiền "nạp ngoài" (không từ tài khoản nào) mà người dùng xác nhận đã ghi ở chỗ khác → không tính phần đó.
  final Set<String> jarExternalExcluded;

  /// Khoản công nợ người dùng loại khỏi tài sản ròng (VD đã ghi trùng ở nơi khác).
  final Set<String> excludedDebts;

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
      );
    } catch (_) {
      return const NetWorthOptions();
    }
  }

  Map<String, dynamic> toJson() => {'accounts': accountOverrides, 'jarExternalExcluded': jarExternalExcluded.toList(), 'excludedDebts': excludedDebts.toList()};

  NetWorthOptions copyWith({Map<String, bool>? accountOverrides, Set<String>? jarExternalExcluded, Set<String>? excludedDebts}) => NetWorthOptions(
    accountOverrides: accountOverrides ?? this.accountOverrides,
    jarExternalExcluded: jarExternalExcluded ?? this.jarExternalExcluded,
    excludedDebts: excludedDebts ?? this.excludedDebts,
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
    data[key] = toJson();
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
}

/// Tính tài sản ròng từ dữ liệu thật (thuần nghiệp vụ, không phụ thuộc giao diện).
///
/// Tài sản = số dư dương của tài khoản trong phạm vi + tiền trong hũ + phải thu còn lại;
/// Nợ = |số dư âm| (thẻ tín dụng, thấu chi) + phải trả còn lại; Ròng = Tài sản − Nợ (được phép âm).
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
        note: !dropExternal && external > 0 ? 'Gồm ${f.money(Finance.fromDebtUnits(external), j.currencyCode)} nạp ngoài' : (j.isClosed ? 'Đã đóng' : null),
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
