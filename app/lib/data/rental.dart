// Nhà cho thuê & quyết toán dịch vụ — mô hình + bộ tính thuần (không phụ thuộc giao diện).
//
// Số học: chỉ số công tơ lưu theo phần nghìn (int, 3 chữ số lẻ), tiền VND là int đồng, đơn giá theo phần nghìn đồng.
// Không dùng double để tính tiền; nhân bằng BigInt rồi làm tròn half-up một lần. Chia phần lẻ theo thứ tự ổn định → tổng luôn khớp.
import 'dart:convert';

import 'package:uuid/uuid.dart';

import 'local_store.dart';

// ───────────────────────────── Số thập phân cố định ─────────────────────────────

/// Kết quả đọc số người dùng nhập.
class DecParse {
  const DecParse._(this.milli, this.error);
  const DecParse.ok(int milli) : this._(milli, null);
  const DecParse.err(String e) : this._(null, e);
  const DecParse.empty() : this._(null, null);

  /// Giá trị × 1000 (null = trống hoặc lỗi).
  final int? milli;
  final String? error;
  bool get isEmpty => milli == null && error == null;
  bool get ok => milli != null;
}

/// Đọc số thập phân "6150,5" hoặc "6150.5" (chấp nhận dấu phẩy HOẶC dấu chấm làm phần lẻ).
/// Từ chối chuỗi mơ hồ có nhiều dấu phân cách (vd "6.150,5", "1.234.5"), số âm, quá [maxDecimals] chữ số lẻ, tràn số.
// maxMilli mặc định = 2^53 − 1: giới hạn số nguyên chính xác trên web (JS) → cùng kết quả trên mọi nền tảng.
DecParse parseDec(String? input, {int maxDecimals = 3, int maxMilli = 9007199254740991}) {
  final s = (input ?? '').trim().replaceAll(' ', '');
  if (s.isEmpty) return const DecParse.empty();
  if (s.startsWith('-')) return const DecParse.err('Không được âm');
  if (!RegExp(r'^[0-9.,]+$').hasMatch(s)) return const DecParse.err('Chỉ nhập chữ số và một dấu thập phân');
  final seps = RegExp(r'[.,]').allMatches(s).length;
  if (seps > 1) return const DecParse.err('Số mơ hồ: chỉ dùng một dấu phẩy hoặc dấu chấm cho phần lẻ, không dùng dấu ngăn nghìn');
  final parts = s.split(RegExp(r'[.,]'));
  final whole = parts[0].isEmpty ? '0' : parts[0];
  final frac = parts.length > 1 ? parts[1] : '';
  if (parts.length > 1 && frac.isEmpty) return const DecParse.err('Thiếu chữ số sau dấu thập phân');
  if (frac.length > maxDecimals) return DecParse.err('Tối đa $maxDecimals chữ số lẻ');
  if (whole.length > 15) return const DecParse.err('Số quá lớn');
  final v = BigInt.parse(whole) * BigInt.from(1000) + BigInt.parse(frac.padRight(3, '0'));
  if (v > BigInt.from(maxMilli)) return const DecParse.err('Số quá lớn');
  return DecParse.ok(v.toInt());
}

/// Đọc từ JSON (num hoặc chuỗi) → phần nghìn. 6150.5 (double) → 6150500 chính xác (làm tròn tới phần nghìn).
int milliOf(Object? v) {
  if (v == null) return 0;
  if (v is int) return v * 1000;
  if (v is num) return (v * 1000).round();
  return parseDec(v.toString()).milli ?? 0;
}

/// Phần nghìn → số JSON (double chỉ dùng để chở dữ liệu, không để tính). 6150500 → 6150.5
num milliToJson(int milli) => milli % 1000 == 0 ? milli ~/ 1000 : milli / 1000;

/// Hiển thị chỉ số theo locale Việt: 6150500 → "6150,5" (cắt số 0 thừa, tối thiểu [minDecimals]).
String fmtMilli(int milli, {int minDecimals = 0, bool group = false}) {
  final neg = milli < 0;
  final a = milli.abs();
  var whole = '${a ~/ 1000}';
  if (group) whole = whole.replaceAllMapped(RegExp(r'(\d)(?=(\d{3})+$)'), (m) => '${m[1]}.');
  var frac = (a % 1000).toString().padLeft(3, '0');
  while (frac.length > minDecimals && frac.endsWith('0')) {
    frac = frac.substring(0, frac.length - 1);
  }
  return '${neg ? '-' : ''}$whole${frac.isEmpty ? '' : ',$frac'}';
}

/// Tiền đồng theo VN: 5589000 → "5.589.000".
String fmtVnd(int v) {
  final s = v.abs().toString().replaceAllMapped(RegExp(r'(\d)(?=(\d{3})+$)'), (m) => '${m[1]}.');
  return '${v < 0 ? '-' : ''}$s';
}

/// a × b / div, làm tròn half-up (dương) — BigInt, không tràn.
int mulDivRound(int a, int b, int div) {
  final p = BigInt.from(a) * BigInt.from(b);
  final d = BigInt.from(div);
  final neg = p.isNegative;
  final q = (p.abs() * BigInt.two + d) ~/ (d * BigInt.two);
  return (neg ? -q : q).toInt();
}

/// Tiền = tiêu thụ (phần nghìn) × đơn giá (phần nghìn đồng), làm tròn đồng half-up.
int moneyOf(int consumptionMilli, int priceMilli) => mulDivRound(consumptionMilli, priceMilli, 1000000);

/// Chia [total] đồng theo [weights] (≥ 0): phần nguyên trước, phần dư cấp lần lượt cho phần lẻ lớn nhất, hoà thì theo thứ tự → tổng luôn = total.
/// Trả null nếu tổng trọng số = 0 (không chia cho 0).
List<int>? splitByWeights(int total, List<int> weights) {
  final sum = weights.fold<int>(0, (a, b) => a + b);
  if (sum <= 0 || weights.any((w) => w < 0)) return null;
  final base = <int>[];
  final rem = <(int, BigInt)>[];
  for (final (i, w) in weights.indexed) {
    final p = BigInt.from(total) * BigInt.from(w);
    base.add((p ~/ BigInt.from(sum)).toInt());
    rem.add((i, p % BigInt.from(sum)));
  }
  var left = total - base.fold<int>(0, (a, b) => a + b);
  rem.sort((a, b) {
    final c = b.$2.compareTo(a.$2);
    return c != 0 ? c : a.$1.compareTo(b.$1);
  });
  for (var k = 0; k < rem.length && left > 0; k++, left--) {
    base[rem[k].$1]++;
  }
  return base;
}

/// Đọc số tiền / đơn giá người dùng nhập ("4.000" không được hiểu là 4 — tiền VND không có phần lẻ): chỉ chữ số → đồng.
/// Đơn giá có thể có phần lẻ ("3,5"): dùng [parseDec].
int? parseVnd(String? s) {
  final r = parsePrice(s, maxDecimals: 0);
  return r.milli == null ? null : r.milli! ~/ 1000;
}

/// Đọc đơn giá / số tiền theo quy ước Việt Nam (khác bộ đọc chỉ số [parseDec]):
/// - "4.000", "1.234.567" → dấu chấm là ngăn nghìn (KHÔNG hiểu thành 4 đồng)
/// - "4000.5" / "4000,5" / "4.000,5" → phần lẻ
/// - "4,000" (đúng 3 số sau dấu phẩy, không có dấu chấm) → mơ hồ, yêu cầu sửa
/// Trống → [DecParse.empty] (không phải 0); âm / chữ / quá [maxDecimals] chữ số lẻ → lỗi.
DecParse parsePrice(String? input, {int maxDecimals = 3}) {
  final s = (input ?? '').trim().replaceAll(RegExp(r'[\sđ₫]'), '');
  if (s.isEmpty) return const DecParse.empty();
  if (s.startsWith('-')) return const DecParse.err('Không được âm');
  if (!RegExp(r'^[0-9.,]+$').hasMatch(s)) return const DecParse.err('Chỉ nhập chữ số');
  final dots = '.'.allMatches(s).length, commas = ','.allMatches(s).length;
  String norm;
  if (dots > 0 && commas > 0) {
    if (!RegExp(r'^\d{1,3}(\.\d{3})+,\d+$').hasMatch(s)) return const DecParse.err('Sai định dạng (vd 4.000 hoặc 4.000,5)');
    norm = s.replaceAll('.', '').replaceAll(',', '.');
  } else if (dots > 0) {
    if (RegExp(r'^\d{1,3}(\.\d{3})+$').hasMatch(s)) {
      norm = s.replaceAll('.', '');
    } else if (dots == 1) {
      norm = s;
    } else {
      return const DecParse.err('Sai định dạng (vd 4.000 hoặc 4000.5)');
    }
  } else if (commas > 0) {
    if (commas > 1) return const DecParse.err('Sai định dạng: chỉ một dấu phẩy cho phần lẻ');
    if (RegExp(r'^\d{1,3},\d{3}$').hasMatch(s)) return const DecParse.err('Mơ hồ: viết 4000 / 4.000 (bốn nghìn) hoặc 4,5 (phần lẻ)');
    norm = s.replaceAll(',', '.');
  } else {
    norm = s;
  }
  final r = parseDec(norm, maxDecimals: maxDecimals);
  if (r.error != null && maxDecimals == 0 && norm.contains('.')) return const DecParse.err('Số tiền không có phần lẻ');
  return r;
}

// ───────────────────────────── Số tiền bằng chữ ─────────────────────────────

const _digits = ['không', 'một', 'hai', 'ba', 'bốn', 'năm', 'sáu', 'bảy', 'tám', 'chín'];

String _triple(int n, bool full) {
  final h = n ~/ 100, t = (n % 100) ~/ 10, u = n % 10;
  final out = <String>[];
  if (full || h > 0) out.add('${_digits[h]} trăm');
  if (t == 0) {
    if (u > 0 && (full || h > 0)) out.add('lẻ');
  } else if (t == 1) {
    out.add('mười');
  } else {
    out.add('${_digits[t]} mươi');
  }
  if (u > 0) {
    if (u == 1 && t > 1) {
      out.add('mốt');
    } else if (u == 5 && t > 0) {
      out.add('lăm');
    } else if (u == 4 && t > 1) {
      out.add('tư');
    } else {
      out.add(_digits[u]);
    }
  }
  return out.join(' ');
}

/// 5589000 → "Năm triệu năm trăm tám mươi chín nghìn đồng".
String vndInWords(int amount) {
  if (amount == 0) return 'Không đồng';
  final neg = amount < 0;
  var n = amount.abs();
  const units = ['', 'nghìn', 'triệu', 'tỷ'];
  final groups = <int>[];
  while (n > 0) {
    groups.add(n % 1000);
    n ~/= 1000;
  }
  final parts = <String>[];
  for (var i = groups.length - 1; i >= 0; i--) {
    final g = groups[i];
    if (g == 0) continue;
    final unit = i == 0 ? '' : (i % 3 == 0 ? units[3] : units[i % 3]);
    // Tỷ lặp lại cho nhóm ≥ 10^12: "nghìn tỷ"
    final suffix = i >= 4 ? '${units[i % 3]} tỷ'.trim() : unit;
    parts.add('${_triple(g, i < groups.length - 1)}${suffix.isEmpty ? '' : ' $suffix'}');
  }
  final s = '${neg ? 'âm ' : ''}${parts.join(' ')} đồng'.replaceAll(RegExp(r'\s+'), ' ').trim();
  return s[0].toUpperCase() + s.substring(1);
}

// ───────────────────────────── Ngày / kỳ ─────────────────────────────

DateTime _d(String? s) => DateTime.parse(s!);
DateTime? _dn(Object? s) => s is String && s.isNotEmpty ? DateTime.parse(s) : null;
String isoDay(DateTime d) => '${d.year.toString().padLeft(4, '0')}-${d.month.toString().padLeft(2, '0')}-${d.day.toString().padLeft(2, '0')}';
DateTime monthStart(DateTime d) => DateTime(d.year, d.month);
DateTime monthEnd(DateTime d) => DateTime(d.year, d.month + 1, 0);
int monthsBetween(DateTime a, DateTime b) => (b.year - a.year) * 12 + b.month - a.month;
String monthKey(DateTime d) => '${d.year}-${d.month.toString().padLeft(2, '0')}';

/// Id tất định: tạo lại / hai máy cùng tạo không nhân bản.
String rentalPeriodId(String propertyId, DateTime period) => const Uuid().v5(Namespace.oid.value, 'rental-period:$propertyId:${monthKey(period)}');
String rentalStatementId(String periodId, String tenantId) => const Uuid().v5(Namespace.oid.value, 'rental-statement:$periodId:$tenantId');

// ───────────────────────────── Bản ghi ─────────────────────────────

class RProperty {
  RProperty(this.m);
  final Map<String, dynamic> m;
  String get id => m['id'] as String;
  String get name => m['name'] as String? ?? '';
  String? get address => m['address'] as String?;
  String get currency => m['currencyCode'] as String? ?? 'VND';
  int? get readingDay => (m['readingDay'] as num?)?.toInt();
  int? get dueDay => (m['dueDay'] as num?)?.toInt();
  bool get archived => m['isArchived'] == true;
  int get sortOrder => (m['sortOrder'] as num?)?.toInt() ?? 0;
}

class RFloor {
  RFloor(this.m);
  final Map<String, dynamic> m;
  String get id => m['id'] as String;
  String get propertyId => m['propertyId'] as String;
  String get name => m['name'] as String? ?? '';
  int get sortOrder => (m['sortOrder'] as num?)?.toInt() ?? 0;
  bool get archived => m['isArchived'] == true;
}

class RMeter {
  RMeter(this.m);
  final Map<String, dynamic> m;
  static const electric = 1, water = 2;
  String get id => m['id'] as String;
  String get propertyId => m['propertyId'] as String;
  String? get floorId => m['floorId'] as String?;
  int get type => (m['meterType'] as num?)?.toInt() ?? electric;
  String get name => m['name'] as String? ?? '';
  String get unit => m['unit'] as String? ?? (type == water ? 'm³' : 'kWh');
  int get precision => (m['precision'] as num?)?.toInt() ?? 1;
  int? get rolloverMilli => m['rolloverLimit'] == null ? null : milliOf(m['rolloverLimit']);
  String? get parentId => m['parentMeterId'] as String?;
  bool get billing => m['billingSource'] != false;
  bool get archived => m['isArchived'] == true;
  int get sortOrder => (m['sortOrder'] as num?)?.toInt() ?? 0;
  String? get legacyMeterId => m['legacyMeterId'] as String?;
}

class RReading {
  RReading(this.m);
  final Map<String, dynamic> m;
  static const regular = 1, handover = 2, newMeterStart = 3, oldMeterFinal = 4, afterRollover = 5;
  static const kindLabels = {1: 'Định kỳ', 2: 'Bàn giao', 3: 'Số đầu công tơ mới', 4: 'Số cuối công tơ cũ', 5: 'Sau quay vòng'};
  String get id => m['id'] as String;
  String get meterId => m['meterId'] as String;
  DateTime get readOn => _d(m['readOn'] as String?);
  int get kind => (m['readingKind'] as num?)?.toInt() ?? regular;
  int get valueMilli => milliOf(m['value']);
  String? get note => m['note'] as String?;
}

class RTenant {
  RTenant(this.m);
  final Map<String, dynamic> m;
  String get id => m['id'] as String;
  String get name => m['name'] as String? ?? '';
  String? get phone => m['phone'] as String?;
  bool get archived => m['isArchived'] == true;
}

class ROccupancy {
  ROccupancy(this.m);
  final Map<String, dynamic> m;
  String get id => m['id'] as String;
  String get tenantId => m['tenantId'] as String;
  String get propertyId => m['propertyId'] as String;
  String get floorId => m['floorId'] as String;
  DateTime get from => _d(m['effectiveFrom'] as String?);
  DateTime? get to => _dn(m['effectiveTo']);
  int get headcount => (m['headcount'] as num?)?.toInt() ?? 1;
  bool activeOn(DateTime day) => !from.isAfter(day) && (to == null || !to!.isBefore(day));
  bool overlaps(DateTime a, DateTime b) => !from.isAfter(b) && (to == null || !to!.isBefore(a));
}

class RFee {
  RFee(this.m);
  final Map<String, dynamic> m;
  static const groups = {1: 'Điện', 2: 'Nước', 3: 'Mạng', 4: 'Thang máy', 5: 'Bảo dưỡng', 6: 'Vệ sinh / rác', 7: 'Tiền thuê nhà', 9: 'Khác'};
  static const rentGroup = 7;
  static const fixed = 1, meter = 2, quantity = 3, manual = 4, percent = 5;
  static const methods = {1: 'Cố định', 2: 'Theo công tơ', 3: 'Số lượng × đơn giá', 4: 'Nhập tay mỗi kỳ', 5: 'Phần trăm'};
  static const perTenant = 1, perFloor = 2, equal = 3, byHeadcount = 4, byRatio = 5, byConsumption = 6, manualAlloc = 7;
  static const allocations = {1: 'Mỗi người thuê', 2: 'Mỗi tầng thuê', 3: 'Chia đều', 4: 'Theo số người', 5: 'Theo tỷ lệ', 6: 'Theo tiêu thụ', 7: 'Nhập tay'};
  String get id => m['id'] as String;
  String get propertyId => m['propertyId'] as String;
  String get name => m['name'] as String? ?? '';
  int get group => (m['feeGroup'] as num?)?.toInt() ?? 9;
  int get method => (m['method'] as num?)?.toInt() ?? fixed;
  int? get meterType => (m['meterType'] as num?)?.toInt();
  int get allocation => (m['allocation'] as num?)?.toInt() ?? perTenant;
  int get cycleMonths => (m['cycleMonths'] as num?)?.toInt() ?? 1;
  DateTime get start => _d(m['startPeriod'] as String?);
  DateTime? get end => _dn(m['endPeriod']);
  bool get archived => m['isArchived'] == true;
  int get sortOrder => (m['sortOrder'] as num?)?.toInt() ?? 0;
  bool get isRent => group == rentGroup;

  /// Số tiền / đơn giá / phần trăm (phần nghìn) áp dụng cho kỳ: lấy bản lịch sử gần nhất có hiệu lực ≤ kỳ.
  int amountMilliFor(DateTime period) {
    final hist = rateHistory..sort((a, b) => a.$1.compareTo(b.$1));
    var v = milliOf(m['amount']);
    if (hist.isEmpty) return v;
    final p = monthStart(period);
    final applicable = hist.where((h) => !h.$1.isAfter(p)).toList();
    return applicable.isEmpty ? hist.first.$2 : applicable.last.$2;
  }

  /// Bản lịch sử thô: [{from: 'yyyy-MM', amount, meters?: {meterId: đơn giá}}].
  List<Map<String, dynamic>> get rateHistoryRaw {
    try {
      final v = jsonDecode(m['rateHistoryJson'] as String? ?? '[]') as List;
      return [for (final e in v) (e as Map).cast<String, dynamic>()]..sort((a, b) => '${a['from']}'.compareTo('${b['from']}'));
    } catch (_) {
      return [];
    }
  }

  /// Đơn giá riêng theo công tơ (tầng) có hiệu lực cho kỳ: {meterId: phần nghìn}. Công tơ không có trong map dùng đơn giá chung.
  Map<String, int> meterPricesFor(DateTime period) {
    final key = monthKey(period);
    final hist = rateHistoryRaw;
    if (hist.isEmpty) return const {};
    final applicable = hist.where((h) => '${h['from']}'.compareTo(key) <= 0).toList();
    final e = applicable.isEmpty ? hist.first : applicable.last;
    final mp = e['meters'];
    if (mp is! Map) return const {};
    return {for (final x in mp.entries) x.key as String: milliOf(x.value)};
  }

  /// Đơn giá áp cho một công tơ trong kỳ (riêng nếu có, không thì chung).
  int meterPriceFor(DateTime period, String meterId) => meterPricesFor(period)[meterId] ?? amountMilliFor(period);

  /// [(từ kỳ, giá trị phần nghìn)].
  List<(DateTime, int)> get rateHistory {
    try {
      final v = jsonDecode(m['rateHistoryJson'] as String? ?? '[]');
      return [for (final e in v as List) (DateTime.parse('${e['from']}-01'.substring(0, 10)), milliOf(e['amount']))];
    } catch (_) {
      return [];
    }
  }

  List<String> get percentBase {
    try {
      return (jsonDecode(m['percentBaseJson'] as String? ?? '[]') as List).whereType<String>().toList();
    } catch (_) {
      return [];
    }
  }

  /// {tenantId: phần nghìn %} — 100% = 100000.
  Map<String, int> get ratios {
    try {
      final v = jsonDecode(m['ratiosJson'] as String? ?? '{}') as Map;
      return {for (final e in v.entries) e.key as String: milliOf(e.value)};
    } catch (_) {
      return {};
    }
  }

  bool appliesTo(DateTime period) {
    if (archived) return false;
    final p = monthStart(period);
    if (p.isBefore(monthStart(start))) return false;
    if (end != null && !p.isBefore(monthStart(end!))) return false;
    return monthsBetween(monthStart(start), p) % (cycleMonths < 1 ? 1 : cycleMonths) == 0;
  }
}

class RPeriod {
  RPeriod(this.m);
  final Map<String, dynamic> m;
  static const open = 1, settled = 2;
  static const resolutions = {1: 'Giữ lại', 2: 'Hoàn lại người thuê', 3: 'Chuyển sang kỳ sau', 4: 'Chủ nhà bù thiếu', 5: 'Thu bổ sung kỳ sau'};
  String get id => m['id'] as String;
  String get propertyId => m['propertyId'] as String;
  DateTime get period => _d(m['period'] as String?);
  DateTime get startDate => _d(m['startDate'] as String?);
  DateTime get endDate => _d(m['endDate'] as String?);
  int get status => (m['status'] as num?)?.toInt() ?? open;
  bool get isSettled => status == settled;
  int get revision => (m['revision'] as num?)?.toInt() ?? 0;
  int? get resolution => (m['resolution'] as num?)?.toInt();
  Map<String, dynamic>? get settlement {
    try {
      final s = m['settlementJson'] as String?;
      return s == null ? null : (jsonDecode(s) as Map).cast<String, dynamic>();
    } catch (_) {
      return null;
    }
  }

  List<Map<String, dynamic>> get history {
    try {
      return [for (final e in jsonDecode(m['historyJson'] as String? ?? '[]') as List) (e as Map).cast<String, dynamic>()];
    } catch (_) {
      return [];
    }
  }

  String? get syncError => m['_syncError'] as String?;
}

class RLine {
  RLine({
    required this.key,
    required this.name,
    required this.group,
    required this.amount,
    this.templateId,
    this.kind = 'fee',
    this.detail = const {},
    this.manual = false,
    this.missing,
  });
  final String key;
  final String name;
  final int group;
  final int amount;
  final String? templateId;

  /// fee | extra (phát sinh) | discount (giảm trừ) | adjust (thu bổ sung kỳ trước)
  final String kind;
  final Map<String, dynamic> detail;
  final bool manual;

  /// Lý do chưa tính được (thiếu chỉ số / không có cơ sở phân bổ) — chặn phát hành.
  final String? missing;

  bool get isRent => group == RFee.rentGroup;

  Map<String, dynamic> toJson() => {
    'key': key,
    'name': name,
    'group': group,
    'amount': amount,
    'templateId': ?templateId,
    'kind': kind,
    if (detail.isNotEmpty) 'detail': detail,
    if (manual) 'manual': true,
    'missing': ?missing,
  };

  factory RLine.fromJson(Map<String, dynamic> j) => RLine(
    key: j['key'] as String? ?? '',
    name: j['name'] as String? ?? '',
    group: (j['group'] as num?)?.toInt() ?? 9,
    amount: (j['amount'] as num?)?.round() ?? 0,
    templateId: j['templateId'] as String?,
    kind: j['kind'] as String? ?? 'fee',
    detail: (j['detail'] as Map?)?.cast<String, dynamic>() ?? const {},
    manual: j['manual'] == true,
    missing: j['missing'] as String?,
  );

  RLine copyWith({int? amount, bool? manual}) => RLine(
    key: key,
    name: name,
    group: group,
    amount: amount ?? this.amount,
    templateId: templateId,
    kind: kind,
    detail: detail,
    manual: manual ?? this.manual,
    missing: missing,
  );
}

class RStatement {
  RStatement(this.m);
  final Map<String, dynamic> m;
  static const draft = 1, issued = 2, cancelled = 3;
  static const statusLabels = {1: 'Nháp', 2: 'Đã phát hành', 3: 'Đã huỷ'};
  String get id => m['id'] as String;
  String get periodId => m['periodId'] as String;
  String get tenantId => m['tenantId'] as String;
  int get status => (m['status'] as num?)?.toInt() ?? draft;
  int get revision => (m['revision'] as num?)?.toInt() ?? 0;
  int get total => (m['total'] as num?)?.round() ?? 0;
  DateTime? get dueDate => _dn(m['dueDate']);
  DateTime? get sentAt => _dn(m['sentAt']);
  DateTime? get issuedAt => _dn(m['issuedAt']);
  List<RLine> get lines {
    try {
      return [for (final e in jsonDecode(m['linesJson'] as String? ?? '[]') as List) RLine.fromJson((e as Map).cast<String, dynamic>())];
    } catch (_) {
      return [];
    }
  }

  List<Map<String, dynamic>> get history {
    try {
      return [for (final e in jsonDecode(m['historyJson'] as String? ?? '[]') as List) (e as Map).cast<String, dynamic>()];
    } catch (_) {
      return [];
    }
  }

  /// Phần dịch vụ (không gồm tiền thuê) — dùng cho quyết toán dịch vụ.
  int get serviceTotal => lines.where((l) => !l.isRent).fold(0, (a, l) => a + l.amount);
  String? get syncError => m['_syncError'] as String?;
}

class RBill {
  RBill(this.m);
  final Map<String, dynamic> m;
  static const entered = 1, confirmedNone = 2;
  String get id => m['id'] as String;
  String get periodId => m['periodId'] as String;
  int get group => (m['feeGroup'] as num?)?.toInt() ?? 9;
  String? get supplier => m['supplier'] as String?;
  String? get billNo => m['billNo'] as String?;
  int get amount => (m['amount'] as num?)?.round() ?? 0;
  int get dataStatus => (m['dataStatus'] as num?)?.toInt() ?? entered;
  DateTime? get dueDate => _dn(m['dueDate']);
  String? get splitGroupId => m['splitGroupId'] as String?;
  String? get note => m['note'] as String?;
}

class RAllocation {
  RAllocation(this.m);
  final Map<String, dynamic> m;
  static const toStatement = 1, toBill = 2;
  String get id => m['id'] as String;
  String get transactionId => m['transactionId'] as String;
  int get targetType => (m['targetType'] as num?)?.toInt() ?? toStatement;
  String get targetId => m['targetId'] as String;
  String get periodId => m['periodId'] as String;
  int get amount => (m['amount'] as num?)?.round() ?? 0;
}

// ───────────────────────────── Tiêu thụ công tơ ─────────────────────────────

/// Một đoạn đo liên tục (giữa hai lần đọc số).
class MeterSegment {
  const MeterSegment(this.from, this.to, this.startMilli, this.endMilli, this.consumptionMilli, {this.note});
  final DateTime from;
  final DateTime to;
  final int startMilli;
  final int endMilli;
  final int consumptionMilli;
  final String? note;
}

class MeterUsage {
  MeterUsage(this.meter, {this.segments = const [], this.error, this.warning, this.opening, this.closing});
  final RMeter meter;
  final List<MeterSegment> segments;

  /// Chặn tính tiền: thiếu chỉ số / chỉ số giảm chưa xử lý.
  final String? error;

  /// Cảnh báo (vd bỏ trống nhiều kỳ).
  final String? warning;
  final RReading? opening;
  final RReading? closing;
  int get consumptionMilli => segments.fold(0, (a, s) => a + s.consumptionMilli);
}

/// Tiêu thụ của công tơ trong [start, end]: số đầu = lần đọc gần nhất TRƯỚC [start]; số cuối = lần đọc định kỳ / cuối cùng trong kỳ.
/// Đoạn giữa: bàn giao (tách đoạn), thay công tơ (số cuối cũ → số đầu mới, cộng các đoạn), quay vòng (theo giới hạn đã cấu hình).
/// Chỉ số giảm mà không khai báo thay công tơ / quay vòng → lỗi (không lấy trị tuyệt đối).
MeterUsage meterUsage(RMeter meter, List<RReading> all, DateTime start, DateTime end, {RReading? override}) {
  var list = all.where((r) => r.meterId == meter.id).toList();
  if (override != null) list = [...list.where((r) => r.id != override.id), override];
  int order(RReading r) => switch (r.kind) {
    RReading.oldMeterFinal => 0,
    RReading.newMeterStart => 1,
    _ => 2,
  };
  list.sort((a, b) {
    final c = a.readOn.compareTo(b.readOn);
    return c != 0 ? c : order(a).compareTo(order(b));
  });
  final before = list.where((r) => r.readOn.isBefore(start)).toList();
  final inside = list.where((r) => !r.readOn.isBefore(start) && !r.readOn.isAfter(end)).toList();
  if (before.isEmpty) {
    return MeterUsage(meter, error: 'Chưa có chỉ số đầu (trước ${_vnDate(start)})', closing: inside.lastOrNull);
  }
  var opening = before.last;
  // Thay công tơ ngay trước kỳ: số cuối cũ rồi số đầu mới cùng ngày → mốc là số đầu mới
  if (inside.isEmpty) return MeterUsage(meter, error: 'Chưa nhập chỉ số mới', opening: opening);
  final closing = inside.last;
  String? warning;
  final gapDays = start.difference(opening.readOn).inDays;
  if (gapDays > 40) {
    warning =
        'Chỉ số cũ từ ${_vnDate(opening.readOn)} — tiêu thụ tính từ ngày đó (bỏ trống ${monthsBetween(opening.readOn, start)} kỳ), không chia đều giả lập';
  }
  final segs = <MeterSegment>[];
  var prev = opening;
  for (final cur in inside) {
    int cons;
    String? note;
    if (cur.kind == RReading.newMeterStart) {
      // Công tơ mới bắt đầu: không tiêu thụ giữa số cuối cũ và số đầu mới
      if (prev.kind != RReading.oldMeterFinal) {
        return MeterUsage(
          meter,
          error: 'Số đầu công tơ mới ngày ${_vnDate(cur.readOn)} cần có số cuối công tơ cũ ngay trước',
          opening: opening,
          closing: closing,
        );
      }
      prev = cur;
      continue;
    } else if (cur.kind == RReading.afterRollover) {
      final lim = meter.rolloverMilli;
      if (lim == null) return MeterUsage(meter, error: 'Công tơ chưa cấu hình giới hạn quay vòng', opening: opening, closing: closing);
      cons = lim - prev.valueMilli + cur.valueMilli;
      note = 'Quay vòng qua ${fmtMilli(lim)}';
      if (cons < 0) return MeterUsage(meter, error: 'Số sau quay vòng không hợp lệ', opening: opening, closing: closing);
    } else {
      cons = cur.valueMilli - prev.valueMilli;
      if (cons < 0) {
        return MeterUsage(
          meter,
          error: 'Chỉ số giảm (${fmtMilli(prev.valueMilli)} → ${fmtMilli(cur.valueMilli)}): khai báo thay công tơ hoặc quay vòng',
          opening: opening,
          closing: closing,
        );
      }
      if (cur.kind == RReading.oldMeterFinal) note = 'Đến khi thay công tơ';
    }
    segs.add(MeterSegment(prev.readOn, cur.readOn, prev.valueMilli, cur.valueMilli, cons, note: note));
    prev = cur;
  }
  return MeterUsage(meter, segments: segs, warning: warning, opening: opening, closing: closing);
}

String _vnDate(DateTime d) => '${d.day.toString().padLeft(2, '0')}/${d.month.toString().padLeft(2, '0')}/${d.year}';

// ───────────────────────────── Dữ liệu một nhà ─────────────────────────────

/// Ảnh chụp dữ liệu của một nhà (đọc một lần từ kho, mọi hàm tính dùng chung).
class RentalData {
  RentalData({
    required this.property,
    required this.floors,
    required this.meters,
    required this.readings,
    required this.tenants,
    required this.occupancies,
    required this.fees,
    required this.periods,
    required this.statements,
    required this.bills,
    required this.allocations,
    required this.transactions,
  });

  final RProperty property;
  final List<RFloor> floors;
  final List<RMeter> meters;
  final List<RReading> readings;
  final Map<String, RTenant> tenants;
  final List<ROccupancy> occupancies;
  final List<RFee> fees;
  final List<RPeriod> periods;
  final List<RStatement> statements;
  final List<RBill> bills;
  final List<RAllocation> allocations;

  /// Giao dịch thật (id → bản ghi) để biết phân bổ nào còn hiệu lực.
  final Map<String, Map<String, dynamic>> transactions;

  factory RentalData.of(LocalStore store, String propertyId) {
    final pRaw = store.get(E.rentalProperties, propertyId);
    final periods = store.all(E.rentalPeriods).where((p) => p['propertyId'] == propertyId).map(RPeriod.new).toList()
      ..sort((a, b) => a.period.compareTo(b.period));
    final periodIds = {for (final p in periods) p.id};
    final meters = store.all(E.rentalMeters).where((m) => m['propertyId'] == propertyId).map(RMeter.new).toList()
      ..sort((a, b) => a.sortOrder.compareTo(b.sortOrder));
    final meterIds = {for (final m in meters) m.id};
    final allocations = store.all(E.rentalAllocations).where((a) => periodIds.contains(a['periodId'])).map(RAllocation.new).toList();
    final txIds = {for (final a in allocations) a.transactionId};
    return RentalData(
      property: RProperty(pRaw ?? {'id': propertyId, 'name': ''}),
      floors: store.all(E.rentalFloors).where((f) => f['propertyId'] == propertyId).map(RFloor.new).toList()
        ..sort((a, b) => a.sortOrder.compareTo(b.sortOrder)),
      meters: meters,
      readings: store.all(E.rentalReadings).where((r) => meterIds.contains(r['meterId'])).map(RReading.new).toList(),
      tenants: {for (final t in store.all(E.rentalTenants).map(RTenant.new)) t.id: t},
      occupancies: store.all(E.rentalOccupancies).where((o) => o['propertyId'] == propertyId).map(ROccupancy.new).toList(),
      fees: store.all(E.rentalFeeTemplates).where((f) => f['propertyId'] == propertyId).map(RFee.new).toList()
        ..sort((a, b) => a.sortOrder.compareTo(b.sortOrder)),
      periods: periods,
      statements: store.all(E.rentalStatements).where((s) => periodIds.contains(s['periodId'])).map(RStatement.new).toList(),
      bills: store.all(E.rentalBills).where((b) => periodIds.contains(b['periodId'])).map(RBill.new).toList(),
      allocations: allocations,
      transactions: {
        for (final id in txIds)
          if (store.get(E.transactions, id) case final t?) id: t,
      },
    );
  }

  RFloor? floor(String? id) => floors.where((f) => f.id == id).firstOrNull;
  RPeriod? periodOf(DateTime month) => periods.where((p) => monthKey(p.period) == monthKey(month)).firstOrNull;
  List<RStatement> statementsOf(String periodId) => statements.where((s) => s.periodId == periodId).toList();
  List<RBill> billsOf(String periodId) => bills.where((b) => b.periodId == periodId).toList();

  /// Phân bổ còn hiệu lực: giao dịch còn tồn tại.
  bool allocationLive(RAllocation a) => transactions.containsKey(a.transactionId);

  /// Phân bổ trỏ tới giao dịch đã bị xoá (hiển thị cảnh báo, không tính tiền).
  List<RAllocation> get orphanAllocations => allocations.where((a) => !allocationLive(a)).toList();

  int paidTo(String targetId) => allocations.where((a) => a.targetId == targetId && allocationLive(a)).fold(0, (s, a) => s + a.amount);

  /// Người thuê có phạm vi thuê giao với kỳ (sắp theo tên → thứ tự ổn định cho chia phần lẻ).
  List<RTenant> tenantsIn(DateTime start, DateTime end) {
    final ids = {for (final o in occupancies.where((o) => o.overlaps(start, end))) o.tenantId};
    final list = [for (final id in ids) ?tenants[id]]..sort((a, b) => a.name.compareTo(b.name) != 0 ? a.name.compareTo(b.name) : a.id.compareTo(b.id));
    return list;
  }

  /// Xung đột phạm vi thuê: hai người thuê cùng một tầng trong khoảng giao nhau.
  List<String> occupancyConflicts() {
    final out = <String>[];
    final byFloor = <String, List<ROccupancy>>{};
    for (final o in occupancies) {
      (byFloor[o.floorId] ??= []).add(o);
    }
    for (final e in byFloor.entries) {
      final l = e.value;
      for (var i = 0; i < l.length; i++) {
        for (var j = i + 1; j < l.length; j++) {
          final a = l[i], b = l[j];
          if (a.tenantId == b.tenantId) continue;
          final bEnd = b.to ?? DateTime(9999);
          if (a.overlaps(b.from, bEnd)) {
            out.add('${floor(e.key)?.name ?? 'Tầng'}: ${tenants[a.tenantId]?.name ?? '?'} và ${tenants[b.tenantId]?.name ?? '?'} trùng thời gian');
          }
        }
      }
    }
    return out;
  }
}

/// Kiểm tra một phạm vi thuê mới có chồng lấn với người khác trên cùng tầng không.
String? occupancyConflict(
  List<ROccupancy> existing, {
  required String tenantId,
  required String floorId,
  required DateTime from,
  DateTime? to,
  String? ignoreId,
}) {
  final end = to ?? DateTime(9999);
  for (final o in existing) {
    if (o.id == ignoreId || o.floorId != floorId || o.tenantId == tenantId) continue;
    if (o.overlaps(from, end)) return o.tenantId;
  }
  return null;
}

// ───────────────────────────── Phiếu thu ─────────────────────────────

class TenantShare {
  TenantShare(this.tenant, this.floorIds, this.headcount, this.meterUsage);
  final RTenant tenant;
  final Set<String> floorIds;
  final int headcount;

  /// Tiêu thụ theo loại công tơ: type → [(công tơ, đoạn thuộc người thuê này)].
  final Map<int, List<(MeterUsage, List<MeterSegment>)>> meterUsage;
  int consumption(int type) => (meterUsage[type] ?? const []).fold(0, (a, e) => a + e.$2.fold(0, (b, s) => b + s.consumptionMilli));
}

class StatementPreview {
  StatementPreview(this.tenant, this.lines, {this.blockers = const [], this.warnings = const []});
  final RTenant tenant;
  final List<RLine> lines;
  final List<String> blockers;
  final List<String> warnings;
  int get total => lines.fold(0, (a, l) => a + l.amount);
  int get serviceTotal => lines.where((l) => !l.isRent).fold(0, (a, l) => a + l.amount);
}

class PeriodPreview {
  PeriodPreview(this.period, this.start, this.end, this.usages, this.statements, {this.blockers = const [], this.warnings = const []});
  final DateTime period;
  final DateTime start;
  final DateTime end;
  final List<MeterUsage> usages;
  final List<StatementPreview> statements;
  final List<String> blockers;
  final List<String> warnings;
  int get total => statements.fold(0, (a, s) => a + s.total);
}

/// Tính phiếu thu dự kiến của kỳ [period] cho mọi người thuê. Không ghi gì.
/// [manual]: {statementKey: {lineKey: amount}} số tiền nhập tay (khoản nhập tay / sửa dòng) — giữ qua các lần tính lại.
/// [extras]: {tenantId: [dòng phát sinh / giảm trừ]}.
PeriodPreview previewPeriod(
  RentalData d,
  DateTime period, {
  DateTime? start,
  DateTime? end,
  Map<String, Map<String, int>> manual = const {},
  Map<String, List<RLine>> extras = const {},
  List<RReading> pendingReadings = const [],
}) {
  final s = start ?? monthStart(period), e = end ?? monthEnd(period);
  final readings = [...d.readings.where((r) => pendingReadings.every((p) => p.id != r.id)), ...pendingReadings];
  final blockers = <String>[];
  final warnings = <String>[];

  // Công tơ tổng và con cùng tính thu → chặn (không cộng hai lần)
  final billing = d.meters.where((m) => m.billing && !m.archived).toList();
  for (final m in billing) {
    if (billing.any((c) => c.parentId == m.id)) {
      blockers.add('Công tơ tổng "${m.name}" và công tơ con cùng được tính thu — chọn một nguồn');
    }
  }
  final usages = [for (final m in billing) meterUsage(m, readings, s, e)];
  final tenants = d.tenantsIn(s, e);

  // Phạm vi thuê của từng người
  final shares = <TenantShare>[];
  for (final t in tenants) {
    final occ = d.occupancies.where((o) => o.tenantId == t.id && o.overlaps(s, e)).toList();
    final floorIds = {for (final o in occ) o.floorId};
    // Số người: lấy lớn nhất trên các tầng đang thuê (không cộng trùng khi một người thuê nhiều tầng ghi cùng số)
    final headcount = occ.fold<int>(0, (a, o) => o.headcount > a ? o.headcount : a);
    final byType = <int, List<(MeterUsage, List<MeterSegment>)>>{};
    for (final u in usages) {
      if (u.meter.floorId == null || !floorIds.contains(u.meter.floorId)) continue;
      // Đoạn đo thuộc người thuê này: người thuê đang ở tầng vào ngày cuối đoạn
      final mine = <MeterSegment>[];
      for (final seg in u.segments) {
        final activeEnd = d.occupancies.where((o) => o.floorId == u.meter.floorId && o.activeOn(seg.to)).map((o) => o.tenantId).toSet();
        final activeStart = d.occupancies
            .where((o) => o.floorId == u.meter.floorId && o.activeOn(seg.from.add(const Duration(days: 1))))
            .map((o) => o.tenantId)
            .toSet();
        if (activeEnd.contains(t.id) && activeStart.contains(t.id)) {
          mine.add(seg);
        } else if (activeEnd.contains(t.id) || activeStart.contains(t.id)) {
          // Người thuê đổi giữa đoạn mà không có chỉ số bàn giao → không giả số đo
          blockers.add('${d.floor(u.meter.floorId)?.name ?? u.meter.name}: đổi người thuê giữa kỳ nhưng thiếu chỉ số bàn giao');
        }
      }
      (byType[u.meter.type] ??= []).add((u, mine));
    }
    shares.add(TenantShare(t, floorIds, headcount, byType));
  }

  final previews = <StatementPreview>[];
  final perTenantLines = {for (final t in tenants) t.id: <RLine>[]};
  final perTenantBlock = {for (final t in tenants) t.id: <String>[]};
  final fees = d.fees.where((f) => f.appliesTo(period)).toList();
  // Nhiều mẫu phí theo công tơ cùng loại cùng hiệu lực → không tự chọn mẫu đầu tiên, yêu cầu xử lý
  for (final type in const [RMeter.electric, RMeter.water]) {
    final same = fees.where((f) => f.method == RFee.meter && (f.meterType ?? RMeter.electric) == type).toList();
    if (same.length > 1) {
      blockers.add(
        'Có ${same.length} mẫu phí theo công tơ ${type == RMeter.water ? 'nước' : 'điện'} cùng hiệu lực (${same.map((f) => f.name).join(', ')}) — ngừng bớt để không tính trùng',
      );
    }
  }
  // Có công tơ điện trên tầng thuê mà chưa có giá điện → "chưa cấu hình", không tính 0
  final hasElectricFee = fees.any((f) => f.method == RFee.meter && (f.meterType ?? RMeter.electric) == RMeter.electric);

  void addSplit(RFee f, int total, List<int>? weights, String basis) {
    if (weights == null) {
      for (final t in tenants) {
        perTenantLines[t.id]!.add(RLine(key: f.id, templateId: f.id, name: f.name, group: f.group, amount: 0, missing: 'Không có cơ sở phân bổ ($basis = 0)'));
      }
      warnings.add('${f.name}: không có cơ sở phân bổ ($basis = 0) — chủ nhà chịu');
      return;
    }
    final parts = splitByWeights(total, weights)!;
    for (final (i, t) in tenants.indexed) {
      perTenantLines[t.id]!.add(RLine(key: f.id, templateId: f.id, name: f.name, group: f.group, amount: parts[i], detail: {'total': total, 'basis': basis}));
    }
  }

  // Khoản không phải phần trăm trước, phần trăm sau (cơ sở không chứa phần trăm → không vòng lặp)
  for (final f in [...fees.where((f) => f.method != RFee.percent), ...fees.where((f) => f.method == RFee.percent)]) {
    if (tenants.isEmpty) break;
    final amt = f.amountMilliFor(period);
    switch (f.method) {
      case RFee.meter:
        final type = f.meterType ?? RMeter.electric;
        for (final sh in shares) {
          final rows = <Map<String, dynamic>>[];
          var sum = 0;
          String? miss;
          for (final (u, segs) in sh.meterUsage[type] ?? const <(MeterUsage, List<MeterSegment>)>[]) {
            if (u.error != null) {
              miss = '${d.floor(u.meter.floorId)?.name ?? ''} ${u.meter.name}: ${u.error}'.trim();
              perTenantBlock[sh.tenant.id]!.add(miss);
              continue;
            }
            if (u.warning != null) warnings.add('${u.meter.name}: ${u.warning}');
            final cons = segs.fold<int>(0, (a, s) => a + s.consumptionMilli);
            final price = f.meterPriceFor(period, u.meter.id);
            final money = moneyOf(cons, price);
            sum += money;
            rows.add({
              'meterId': u.meter.id,
              'meter': u.meter.name,
              'floor': d.floor(u.meter.floorId)?.name,
              'unit': u.meter.unit,
              'old': milliToJson(segs.isEmpty ? (u.opening?.valueMilli ?? 0) : segs.first.startMilli),
              'new': milliToJson(segs.isEmpty ? (u.closing?.valueMilli ?? 0) : segs.last.endMilli),
              'consumption': milliToJson(cons),
              'unitPrice': milliToJson(price),
              'amount': money,
              if (segs.length > 1) 'segments': segs.length,
            });
          }
          if (rows.isEmpty && miss == null && (sh.meterUsage[type] ?? const []).isEmpty) continue; // không có công tơ loại này trên tầng thuê
          perTenantLines[sh.tenant.id]!.add(
            RLine(
              key: f.id,
              templateId: f.id,
              name: f.name,
              group: f.group,
              amount: sum,
              detail: {'unitPrice': milliToJson(amt), 'meters': rows},
              missing: miss,
            ),
          );
        }
      case RFee.fixed:
        final total = mulDivRound(amt, 1, 1000);
        switch (f.allocation) {
          case RFee.perTenant:
            for (final t in tenants) {
              perTenantLines[t.id]!.add(RLine(key: f.id, templateId: f.id, name: f.name, group: f.group, amount: total));
            }
          case RFee.perFloor:
            for (final sh in shares) {
              perTenantLines[sh.tenant.id]!.add(
                RLine(
                  key: f.id,
                  templateId: f.id,
                  name: f.name,
                  group: f.group,
                  amount: total * sh.floorIds.length,
                  detail: {'qty': sh.floorIds.length, 'unitPrice': total, 'basis': 'tầng'},
                ),
              );
            }
          case RFee.equal:
            addSplit(f, total, [for (final _ in tenants) 1], 'người thuê');
          case RFee.byHeadcount:
            final w = [for (final sh in shares) sh.headcount];
            addSplit(f, total, w.fold<int>(0, (a, b) => a + b) == 0 ? null : w, 'số người');
          case RFee.byConsumption:
            final w = [for (final sh in shares) sh.consumption(f.meterType ?? RMeter.electric)];
            addSplit(f, total, w.fold<int>(0, (a, b) => a + b) == 0 ? null : w, 'tiêu thụ');
          case RFee.byRatio:
            final r = f.ratios;
            final sum = r.values.fold<int>(0, (a, b) => a + b);
            if (sum > 100000) {
              blockers.add('${f.name}: tổng tỷ lệ ${fmtMilli(sum)}% vượt 100%');
              break;
            }
            // Tỷ lệ < 100%: phần còn lại chủ nhà chịu (ghi rõ)
            final w = [for (final t in tenants) r[t.id] ?? 0, 100000 - sum];
            final parts = splitByWeights(total, w);
            if (parts == null) break;
            for (final (i, t) in tenants.indexed) {
              perTenantLines[t.id]!.add(
                RLine(
                  key: f.id,
                  templateId: f.id,
                  name: f.name,
                  group: f.group,
                  amount: parts[i],
                  detail: {'total': total, 'ratio': milliToJson(r[t.id] ?? 0)},
                ),
              );
            }
            if (sum < 100000) warnings.add('${f.name}: chủ nhà chịu ${fmtMilli(100000 - sum)}% (${fmtVnd(parts.last)} đ)');
          default:
            for (final t in tenants) {
              final key = rentalStatementKey(t.id);
              final v = manual[key]?[f.id];
              perTenantLines[t.id]!.add(
                RLine(key: f.id, templateId: f.id, name: f.name, group: f.group, amount: v ?? 0, manual: true, missing: v == null ? 'Chưa nhập số tiền' : null),
              );
            }
        }
      case RFee.quantity:
        final unit = mulDivRound(amt, 1, 1000);
        for (final sh in shares) {
          final qty = switch (f.allocation) {
            RFee.perFloor => sh.floorIds.length,
            RFee.byHeadcount => sh.headcount,
            _ => 1,
          };
          final basis = switch (f.allocation) {
            RFee.perFloor => 'tầng',
            RFee.byHeadcount => 'người',
            _ => 'người thuê',
          };
          perTenantLines[sh.tenant.id]!.add(
            RLine(key: f.id, templateId: f.id, name: f.name, group: f.group, amount: unit * qty, detail: {'qty': qty, 'unitPrice': unit, 'basis': basis}),
          );
        }
      case RFee.manual:
        for (final t in tenants) {
          final v = manual[rentalStatementKey(t.id)]?[f.id];
          perTenantLines[t.id]!.add(
            RLine(key: f.id, templateId: f.id, name: f.name, group: f.group, amount: v ?? 0, manual: true, missing: v == null ? 'Chưa nhập số tiền' : null),
          );
        }
      case RFee.percent:
        final base = f.percentBase.toSet();
        for (final t in tenants) {
          final b = perTenantLines[t.id]!.where((l) => base.contains(l.templateId)).fold<int>(0, (a, l) => a + l.amount);
          perTenantLines[t.id]!.add(
            RLine(
              key: f.id,
              templateId: f.id,
              name: f.name,
              group: f.group,
              amount: mulDivRound(b, amt, 100000),
              detail: {'percent': milliToJson(amt), 'base': b},
            ),
          );
        }
    }
  }

  for (final t in tenants) {
    // Sửa tay một dòng (đã ghi nhận) → giữ số người dùng nhập
    final key = rentalStatementKey(t.id);
    final lines = [
      for (final l in perTenantLines[t.id]!)
        if (manual[key]?[l.key] case final v? when !l.manual) l.copyWith(amount: v, manual: true) else l,
      ...?extras[t.id],
    ];
    final miss = [for (final l in lines) ?l.missing];
    final sh = shares.firstWhere((x) => x.tenant.id == t.id);
    final extra = <String>[
      if (!hasElectricFee && (sh.meterUsage[RMeter.electric] ?? const []).isNotEmpty) rentalMissingElectricPrice,
      if (lines.isEmpty) 'Chưa có khoản phí nào áp dụng cho kỳ này — thêm ở Đơn giá & khoản phí',
    ];
    previews.add(StatementPreview(t, lines, blockers: {...extra, ...perTenantBlock[t.id]!, ...miss}.toList()));
  }
  if (tenants.isEmpty) warnings.add('Không có người thuê trong kỳ — không tạo phiếu thu');
  return PeriodPreview(period, s, e, usages, previews, blockers: blockers.toSet().toList(), warnings: warnings.toSet().toList());
}

String rentalStatementKey(String tenantId) => 'tenant:$tenantId';

/// Thông báo chặn khi chưa có giá điện (UI dùng để hiện nút cấu hình).
const rentalMissingElectricPrice = 'Chưa cấu hình giá điện (đ/kWh) — đặt ở Đơn giá & khoản phí';

// ───────────────────────────── Tiêu thụ bất thường ─────────────────────────────

/// Ngưỡng tuyệt đối mặc định (kWh / m³ một kỳ) khi không cấu hình.
const rentalDefaultAnomalyMilli = 2000 * 1000;

/// Cảnh báo tiêu thụ bất thường từng công tơ: vượt ngưỡng tuyệt đối [absMilli], hoặc gấp ≥ 3 lần trung bình
/// của 3–6 kỳ trước có đủ dữ liệu (thiếu lịch sử → chỉ dùng ngưỡng tuyệt đối, không đoán). Không tự sửa số.
Map<String, String> usageAnomalies(RentalData d, DateTime period, List<MeterUsage> usages, {int absMilli = rentalDefaultAnomalyMilli}) {
  final out = <String, String>{};
  for (final u in usages) {
    if (u.error != null) continue;
    final cons = u.consumptionMilli;
    final unit = u.meter.unit;
    final hist = <int>[];
    for (var i = 1; i <= 12 && hist.length < 6; i++) {
      final m = DateTime(period.year, period.month - i);
      final h = meterUsage(u.meter, d.readings, monthStart(m), monthEnd(m));
      if (h.error == null && h.warning == null) hist.add(h.consumptionMilli);
    }
    if (hist.length >= 3) {
      final avg = hist.fold<int>(0, (a, b) => a + b) ~/ hist.length;
      if (avg > 0 && cons >= avg * 3 && cons - avg > 50000) {
        out[u.meter.id] =
            'Tiêu thụ ${fmtMilli(cons)} $unit gấp ${(cons / avg).toStringAsFixed(1)} lần trung bình ${hist.length} kỳ (${fmtMilli(avg)} $unit) — kiểm tra lại dấu thập phân';
        continue;
      }
    }
    if (cons > absMilli) {
      out[u.meter.id] = 'Tiêu thụ ${fmtMilli(cons)} $unit vượt ngưỡng ${fmtMilli(absMilli)} $unit — kiểm tra lại số đọc / dấu thập phân';
    }
  }
  return out;
}

// ───────────────────────────── Quyết toán ─────────────────────────────

/// Số liệu quyết toán kỳ — tách rõ nghĩa vụ (A − B) và dòng tiền (R − P). Không gọi tiền còn giữ là lợi nhuận.
class SettlementFigures {
  SettlementFigures({
    required this.a,
    required this.r,
    required this.b,
    required this.p,
    required this.billsComplete,
    required this.missingGroups,
    required this.draftCount,
    required this.rentDue,
    required this.rentReceived,
    required this.orphanCount,
  });

  /// Phải thu dịch vụ (phiếu đã phát hành, sau giảm trừ, không gồm tiền thuê).
  final int a;

  /// Thực thu phân bổ cho phần dịch vụ.
  final int r;

  /// Hoá đơn thực tế thuộc kỳ.
  final int b;

  /// Thực chi phân bổ cho hoá đơn kỳ.
  final int p;
  final bool billsComplete;
  final List<int> missingGroups;
  final int draftCount;
  final int rentDue;
  final int rentReceived;
  final int orphanCount;

  /// Chênh lệch nghĩa vụ = A − B; null khi thiếu hoá đơn (chỉ có tạm tính).
  int? get obligationDiff => billsComplete ? a - b : null;
  int get provisionalDiff => a - b;
  int get cashHeld => r - p;
  int get dueRemaining => a - r > 0 ? a - r : 0;
  int get overpaid => r - a > 0 ? r - a : 0;
  int get billUnpaid => b - p > 0 ? b - p : 0;
  int get prepaid => p - b > 0 ? p - b : 0;
  bool get flowsComplete => dueRemaining == 0 && billUnpaid == 0 && overpaid == 0 && prepaid == 0;
  bool get canSettle => billsComplete && draftCount == 0;

  Map<String, dynamic> toJson() => {
    'v': 1,
    'a': a,
    'r': r,
    'b': b,
    'p': p,
    'diff': obligationDiff,
    'cashHeld': cashHeld,
    'dueRemaining': dueRemaining,
    'overpaid': overpaid,
    'billUnpaid': billUnpaid,
    'prepaid': prepaid,
  };
}

SettlementFigures settlementOf(RentalData d, RPeriod period) {
  final sts = d.statementsOf(period.id);
  var a = 0, r = 0, rentDue = 0, rentReceived = 0;
  for (final s in sts) {
    final paid = d.paidTo(s.id);
    if (s.status == RStatement.issued) {
      final service = s.serviceTotal;
      final rent = s.total - service;
      a += service;
      rentDue += rent;
      // Tiền nhận được trả cho phần dịch vụ trước, phần còn lại là tiền thuê (tách khỏi quyết toán dịch vụ)
      // (vượt tổng phiếu → thu thừa, theo dõi ở phần dịch vụ)
      final toService = paid < service ? paid : service;
      final toRent = paid - toService < rent ? paid - toService : rent;
      r += paid - toRent;
      rentReceived += toRent;
    } else if (s.status == RStatement.cancelled) {
      // Phiếu đã huỷ nhưng đã nhận tiền thật: vẫn là tiền đang giữ (thu thừa) cho tới khi hoàn / chuyển
      r += paid;
    }
  }
  final bills = d.billsOf(period.id);
  final b = bills.where((x) => x.dataStatus == RBill.entered).fold<int>(0, (s, x) => s + x.amount);
  final p = bills.fold<int>(0, (s, x) => s + d.paidTo(x.id));
  // Nhóm phí (dịch vụ) có áp dụng trong kỳ mà chưa có hoá đơn hoặc xác nhận "không phát sinh"
  final groups = {for (final f in d.fees.where((f) => f.appliesTo(period.period) && !f.isRent)) f.group};
  final have = {for (final x in bills) x.group};
  final missing = groups.where((g) => !have.contains(g)).toList()..sort();
  final drafts = sts.where((s) => s.status == RStatement.draft).length;
  final orphan = d.allocations.where((x) => x.periodId == period.id && !d.allocationLive(x)).length;
  return SettlementFigures(
    a: a,
    r: r,
    b: b,
    p: p,
    billsComplete: missing.isEmpty,
    missingGroups: missing,
    draftCount: drafts,
    rentDue: rentDue,
    rentReceived: rentReceived,
    orphanCount: orphan,
  );
}

/// Chênh lệch theo từng nhóm phí: thu theo phiếu vs hoá đơn.
List<(int group, int billed, int bills, int paid, bool hasBill)> groupReconciliation(RentalData d, RPeriod period) {
  final sts = d.statementsOf(period.id).where((s) => s.status == RStatement.issued);
  final billed = <int, int>{};
  for (final s in sts) {
    for (final l in s.lines.where((l) => !l.isRent)) {
      billed[l.group] = (billed[l.group] ?? 0) + l.amount;
    }
  }
  final bills = d.billsOf(period.id);
  final groups = {...billed.keys, ...bills.map((b) => b.group), for (final f in d.fees.where((f) => f.appliesTo(period.period) && !f.isRent)) f.group}.toList()
    ..sort();
  return [
    for (final g in groups)
      (
        g,
        billed[g] ?? 0,
        bills.where((b) => b.group == g && b.dataStatus == RBill.entered).fold(0, (s, b) => s + b.amount),
        bills.where((b) => b.group == g).fold(0, (s, b) => s + d.paidTo(b.id)),
        bills.any((b) => b.group == g),
      ),
  ];
}

/// Lũy kế chênh lệch: chỉ cộng kỳ đã quyết toán, mỗi kỳ đúng một lần theo snapshot; kỳ chưa quyết toán liệt kê riêng.
({int total, int settledCount, List<RPeriod> unsettled}) cumulativeDiff(RentalData d) {
  var total = 0, n = 0;
  final open = <RPeriod>[];
  for (final p in d.periods) {
    if (!p.isSettled) {
      open.add(p);
      continue;
    }
    final diff = (p.settlement?['diff'] as num?)?.toInt();
    if (diff != null) {
      total += diff;
      n++;
    }
  }
  return (total: total, settledCount: n, unsettled: open);
}

/// Nợ cũ của người thuê trước kỳ [before] (phiếu đã phát hành còn phải thu) — hiển thị tách riêng, không cộng vào phiếu.
int previousDebt(RentalData d, String tenantId, DateTime before) {
  var due = 0;
  for (final p in d.periods.where((p) => p.period.isBefore(monthStart(before)))) {
    for (final s in d.statementsOf(p.id).where((s) => s.tenantId == tenantId && s.status == RStatement.issued)) {
      final left = s.total - d.paidTo(s.id);
      if (left > 0) due += left;
    }
  }
  return due;
}

/// Gợi ý mức thu: trung bình hoá đơn đã nhập của 3–6 kỳ gần nhất cho nhóm. Không tự đổi cấu hình.
({int amount, int samples})? suggestRate(RentalData d, int group, {int maxSamples = 6, int minSamples = 3}) {
  final vals = <int>[];
  for (final p in d.periods.reversed) {
    final bills = d.billsOf(p.id).where((b) => b.group == group).toList();
    if (bills.isEmpty) continue;
    vals.add(bills.where((b) => b.dataStatus == RBill.entered).fold(0, (s, b) => s + b.amount));
    if (vals.length >= maxSamples) break;
  }
  if (vals.length < minSamples) return null;
  final sum = vals.fold<int>(0, (a, b) => a + b);
  return (amount: mulDivRound(sum, 1, vals.length), samples: vals.length);
}

// ───────────────────────────── Nội dung chia sẻ ─────────────────────────────

/// Văn bản phiếu gửi người thuê. KHÔNG có hoá đơn nhà cung cấp hay chênh lệch của chủ nhà.
String statementShareText(RentalData d, RStatement s, {RPeriod? period}) {
  final p = period ?? d.periods.firstWhere((x) => x.id == s.periodId);
  final t = d.tenants[s.tenantId];
  final b = StringBuffer()
    ..writeln('PHIẾU THU TIỀN DỊCH VỤ — ${d.property.name}')
    ..writeln('Kỳ: tháng ${p.period.month}/${p.period.year} (${_vnDate(p.startDate)} – ${_vnDate(p.endDate)})')
    ..writeln('Người thuê: ${t?.name ?? ''}');
  for (final l in s.lines) {
    final meters = (l.detail['meters'] as List?)?.cast<Map>() ?? const [];
    if (meters.isNotEmpty) {
      b.writeln('• ${l.name}:');
      for (final m in meters) {
        b.writeln(
          '   ${m['floor'] ?? m['meter']}: ${fmtMilli(milliOf(m['old']))} → ${fmtMilli(milliOf(m['new']))} = ${fmtMilli(milliOf(m['consumption']))} ${m['unit']} × ${fmtMilli(milliOf(m['unitPrice'] ?? l.detail['unitPrice']), group: true)} đ = ${fmtVnd((m['amount'] as num).round())} đ',
        );
      }
      if (meters.length > 1) b.writeln('   Cộng ${l.name.toLowerCase()}: ${fmtVnd(l.amount)} đ');
    } else {
      final qty = l.detail['qty'];
      b.writeln(
        '• ${l.name}${qty != null && qty != 1 ? ' ($qty ${l.detail['basis']} × ${fmtVnd((l.detail['unitPrice'] as num).round())} đ)' : ''}: ${fmtVnd(l.amount)} đ',
      );
    }
  }
  b
    ..writeln('TỔNG CỘNG: ${fmtVnd(s.total)} đ')
    ..writeln('(${vndInWords(s.total)})');
  final debt = previousDebt(d, s.tenantId, p.period);
  if (debt > 0) b.writeln('Nợ kỳ trước (tính riêng): ${fmtVnd(debt)} đ');
  if (s.dueDate != null) b.writeln('Hạn thanh toán: ${_vnDate(s.dueDate!)}');
  if ((s.m['note'] as String?)?.isNotEmpty ?? false) b.writeln('Ghi chú: ${s.m['note']}');
  return b.toString().trimRight();
}

// ───────────────────────────── Nhắc nhở ─────────────────────────────

/// Một thông báo nhắc của nhà cho thuê. Id tất định trong 990000–999999 (không đụng dải khác), payload `rental:<nhà>`.
class RentalReminder {
  const RentalReminder(this.id, this.at, this.title, this.body, this.propertyId);
  final int id;
  final DateTime at;
  final String title;
  final String body;
  final String propertyId;
  String get payload => 'rental:$propertyId';
}

/// Nhắc chốt chỉ số (ngày chốt của nhà), hạn thu (phiếu còn nợ) và hạn trả hoá đơn — 9:00, 35 ngày tới.
/// Nội dung trung tính (không lộ số tiền / tên người thuê trên màn hình khoá).
List<RentalReminder> rentalReminders(LocalStore store, DateTime now, {int limit = 6}) {
  final out = <RentalReminder>[];
  final horizon = now.add(const Duration(days: 35));
  int idOf(String key, int slot) => 990000 + (key.hashCode.abs() % 3000) * 3 + slot;
  bool inRange(DateTime t) => t.isAfter(now) && t.isBefore(horizon);
  for (final p in store.all(E.rentalProperties).map(RProperty.new).where((p) => !p.archived)) {
    final d = RentalData.of(store, p.id);
    if (p.readingDay != null) {
      for (final m in [DateTime(now.year, now.month), DateTime(now.year, now.month + 1)]) {
        final last = monthEnd(m).day;
        final at = DateTime(m.year, m.month, p.readingDay! > last ? last : p.readingDay!, 9);
        if (inRange(at)) {
          out.add(RentalReminder(idOf('${p.id}:read', 0), at, 'Chốt chỉ số công tơ', 'Đến ngày chốt chỉ số ${p.name}', p.id));
          break;
        }
      }
    }
    // Hạn thu: ngày sớm nhất có phiếu đã phát hành còn phải thu
    final dues = <DateTime>[
      for (final s in d.statements.where((s) => s.status == RStatement.issued && s.dueDate != null && d.paidTo(s.id) < s.total))
        DateTime(s.dueDate!.year, s.dueDate!.month, s.dueDate!.day, 9),
    ].where(inRange).toList()..sort();
    if (dues.isNotEmpty) out.add(RentalReminder(idOf('${p.id}:due', 1), dues.first, 'Hạn thu tiền dịch vụ', 'Hôm nay là hạn thu tiền ${p.name}', p.id));
    // Hạn trả hoá đơn: nhắc trước 1 ngày
    final bills = <DateTime>[
      for (final b in d.bills.where((b) => b.dataStatus == RBill.entered && b.dueDate != null && d.paidTo(b.id) < b.amount))
        DateTime(b.dueDate!.year, b.dueDate!.month, b.dueDate!.day - 1, 9),
    ].where(inRange).toList()..sort();
    if (bills.isNotEmpty)
      out.add(RentalReminder(idOf('${p.id}:bill', 2), bills.first, 'Hoá đơn sắp đến hạn', 'Có hoá đơn dịch vụ ${p.name} đến hạn ngày mai', p.id));
  }
  out.sort((a, b) => a.at.compareTo(b.at));
  return out.take(limit).toList();
}

// ───────────────────────────── Tổng hợp dùng chung (tổng quan / báo cáo / trang chủ) ─────────────────────────────

/// Bước của một kỳ: chưa làm / đang dở / xong.
enum RentalStep { todo, partial, done }

/// Tổng hợp một kỳ — một nguồn duy nhất cho màn Tổng quan, Báo cáo và khối trang chủ (không chép công thức vào widget).
class RentalPeriodSummary {
  RentalPeriodSummary({
    required this.property,
    required this.period,
    required this.figures,
    required this.tenantCount,
    required this.issuedCount,
    required this.sentCount,
    required this.draftCount,
    required this.dueTotal,
    required this.receivedTotal,
    required this.outstanding,
    required this.metersTotal,
    required this.metersRead,
    required this.readingErrors,
  });

  final RProperty property;
  final RPeriod period;

  /// Số liệu dịch vụ A / R / B / P của engine quyết toán.
  final SettlementFigures figures;
  final int tenantCount;
  final int issuedCount;
  final int sentCount;
  final int draftCount;

  /// Tổng phiếu đã phát hành (gồm tiền thuê nếu có) / tiền thực nhận phân bổ cho phiếu / còn phải thu.
  final int dueTotal;
  final int receivedTotal;
  final int outstanding;

  /// Công tơ tính tiền: tổng / đã có số cuối kỳ hợp lệ.
  final int metersTotal;
  final int metersRead;
  final int readingErrors;

  bool get settled => period.isSettled;

  /// Chênh lệch chính thức (snapshot quyết toán) — null nếu kỳ chưa quyết toán.
  int? get settledDiff => settled ? (period.settlement?['diff'] as num?)?.toInt() : null;

  /// Chênh lệch dự kiến (A − B đã biết) — luôn kèm cờ [figures.billsComplete].
  int get projectedDiff => figures.provisionalDiff;
  int get cost => figures.b;
  int get paidOut => figures.p;

  /// Tiền đang giữ = thực thu − thực chi (dòng tiền, KHÔNG phải lợi nhuận).
  int get cashHeld => receivedTotal - figures.p;

  RentalStep get readingsStep => metersTotal == 0
      ? RentalStep.todo
      : (metersRead == metersTotal && readingErrors == 0 ? RentalStep.done : (metersRead > 0 ? RentalStep.partial : RentalStep.todo));
  RentalStep get statementsStep => tenantCount == 0 || issuedCount == 0
      ? (draftCount > 0 ? RentalStep.partial : RentalStep.todo)
      : (issuedCount >= tenantCount && draftCount == 0 && sentCount >= issuedCount ? RentalStep.done : RentalStep.partial);
  RentalStep get collectStep =>
      issuedCount == 0 ? RentalStep.todo : (outstanding == 0 ? RentalStep.done : (receivedTotal > 0 ? RentalStep.partial : RentalStep.todo));
  RentalStep get billsStep => figures.billsComplete && figures.billUnpaid == 0
      ? RentalStep.done
      : (figures.b > 0 || figures.missingGroups.isEmpty ? RentalStep.partial : RentalStep.todo);
  RentalStep get settleStep => settled ? RentalStep.done : RentalStep.todo;
  List<RentalStep> get steps => [readingsStep, statementsStep, collectStep, billsStep, settleStep];
  int get doneSteps => steps.where((s) => s == RentalStep.done).length;
}

RentalPeriodSummary summarizePeriod(RentalData d, RPeriod p) {
  final f = settlementOf(d, p);
  final sts = d.statementsOf(p.id);
  final issued = sts.where((s) => s.status == RStatement.issued).toList();
  var received = 0, outstanding = 0;
  for (final s in sts) {
    final paid = d.paidTo(s.id);
    if (s.status == RStatement.cancelled) {
      received += paid;
    } else if (s.status == RStatement.issued) {
      received += paid;
      if (s.total - paid > 0) outstanding += s.total - paid;
    }
  }
  final billing = d.meters.where((m) => m.billing && !m.archived).toList();
  var read = 0, errors = 0;
  for (final m in billing) {
    final u = meterUsage(m, d.readings, p.startDate, p.endDate);
    if (u.error == null) {
      read++;
    } else if (u.closing != null) {
      errors++;
    }
  }
  return RentalPeriodSummary(
    property: d.property,
    period: p,
    figures: f,
    tenantCount: d.tenantsIn(p.startDate, p.endDate).length,
    issuedCount: issued.length,
    sentCount: issued.where((s) => s.sentAt != null).length,
    draftCount: sts.where((s) => s.status == RStatement.draft).length,
    dueTotal: issued.fold(0, (a, s) => a + s.total),
    receivedTotal: received,
    outstanding: outstanding,
    metersTotal: billing.length,
    metersRead: read,
    readingErrors: errors,
  );
}

/// Một tháng của báo cáo (một nhà hoặc cộng nhiều nhà cùng tiền tệ). null ở các trường = thiếu dữ liệu, không phải 0.
class RentalMonthRow {
  RentalMonthRow(this.month, this.items);
  final DateTime month;
  final List<RentalPeriodSummary> items;
  bool get empty => items.isEmpty;
  int get due => items.fold(0, (a, s) => a + s.dueTotal);
  int get received => items.fold(0, (a, s) => a + s.receivedTotal);
  int get cost => items.fold(0, (a, s) => a + s.cost);
  int get paidOut => items.fold(0, (a, s) => a + s.paidOut);
  int get cashHeld => received - paidOut;
  bool get billsComplete => items.isNotEmpty && items.every((s) => s.figures.billsComplete);

  /// Chênh lệch đã quyết toán — chỉ khi MỌI nhà trong tháng đã quyết toán.
  int? get settledDiff => items.isNotEmpty && items.every((s) => s.settled) ? items.fold<int>(0, (a, s) => a + (s.settledDiff ?? 0)) : null;
  int get projectedDiff => items.fold(0, (a, s) => a + s.projectedDiff);
  int get outstanding => items.fold(0, (a, s) => a + s.outstanding);
}

/// Báo cáo theo kỳ dịch vụ cho [months] tháng gần nhất tính tới [until], gom theo tiền tệ (không cộng khác tiền tệ).
Map<String, List<RentalMonthRow>> rentalReport(List<RentalData> houses, DateTime until, {int months = 12}) {
  final byCurrency = <String, List<RentalData>>{};
  for (final d in houses) {
    (byCurrency[d.property.currency] ??= []).add(d);
  }
  return {
    for (final e in byCurrency.entries)
      e.key: [
        for (var i = months - 1; i >= 0; i--)
          RentalMonthRow(DateTime(until.year, until.month - i), [
            for (final d in e.value)
              if (d.periodOf(DateTime(until.year, until.month - i)) case final p?) summarizePeriod(d, p),
          ]),
      ],
  };
}

/// Công nợ theo người thuê (phiếu đã phát hành còn phải thu), tuổi nợ theo hạn thanh toán thực tế.
List<({RTenant tenant, int amount, int? overdueDays})> tenantDebts(RentalData d, DateTime today) {
  final map = <String, (int, int?)>{};
  for (final p in d.periods) {
    for (final s in d.statementsOf(p.id).where((s) => s.status == RStatement.issued)) {
      final left = s.total - d.paidTo(s.id);
      if (left <= 0) continue;
      final od = s.dueDate == null ? null : today.difference(s.dueDate!).inDays;
      final cur = map[s.tenantId];
      final maxOd = [cur?.$2, od].whereType<int>().fold<int?>(null, (a, b) => a == null || b > a ? b : a);
      map[s.tenantId] = ((cur?.$1 ?? 0) + left, maxOd);
    }
  }
  return [
    for (final e in map.entries)
      if (d.tenants[e.key] case final t?) (tenant: t, amount: e.value.$1, overdueDays: e.value.$2),
  ]..sort((a, b) => b.amount.compareTo(a.amount));
}
