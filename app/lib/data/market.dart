// Thị trường (tỷ giá, vàng, xăng dầu) — dữ liệu công khai do MÁY CHỦ công bố. App chỉ đọc và hiển thị:
// không có danh sách theo dõi cá nhân, không lưu cấu hình, không gọi nguồn giá trực tiếp, không đi qua đồng bộ (dirty queue).
// Đọc bản lưu trên máy trước (mở ngay, dùng được khi offline) rồi làm mới từ máy chủ ở nền.
import 'dart:convert';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';

import '../core/format.dart';
import 'api.dart';
import 'local_store.dart';

DateTime? _dt(Object? v) => v is String ? DateTime.tryParse(v)?.toLocal() : null;
double? _num(Object? v) => v is num ? v.toDouble() : null;
List<String> _strs(Object? v) => v is List ? v.whereType<String>().toList() : const [];

class MarketKinds {
  static const fx = 'fx', gold = 'gold', fuel = 'fuel';
  static const all = [fx, gold, fuel];
  static const labels = {fx: 'Tỷ giá', gold: 'Vàng', fuel: 'Xăng dầu'};
}

/// Tên loại giá hiển thị.
String marketSideLabel(String side, {bool short = false}) => switch (side) {
  'buyCash' => short ? 'Mua TM' : 'Mua tiền mặt',
  'buyTransfer' => short ? 'Mua CK' : 'Mua chuyển khoản',
  'sell' => short ? 'Bán' : 'Bán ra',
  'buy' => 'Mua vào',
  'retail' => 'Giá bán lẻ',
  _ => 'Tham chiếu',
};

/// Đơn vị hiển thị.
String marketUnitLabel(String unit) => switch (unit) {
  'luong' => 'lượng',
  'chi' => 'chỉ',
  'lit' => 'lít',
  'g' => 'gam',
  'kg' => 'kg',
  _ => unit,
};

/// Quy đổi khối lượng vàng: 1 lượng = 10 chỉ = 37,5 g.
class GoldMath {
  static const gramsPer = {'luong': 37.5, 'chi': 3.75, 'g': 1.0};
  static const units = ['luong', 'chi', 'g'];

  /// Giá trị = giá trên 1 [priceUnit] × số lượng (đổi [qtyUnit] sang [priceUnit]). null nếu đơn vị lạ / giá không hợp lệ.
  static double? value({required double pricePerUnit, required String priceUnit, required double quantity, required String qtyUnit}) {
    final a = gramsPer[priceUnit], b = gramsPer[qtyUnit];
    if (a == null || b == null || pricePerUnit <= 0 || quantity <= 0) return null;
    return pricePerUnit * quantity * b / a;
  }
}

/// Chi phí nhiên liệu (chỉ tính thử).
class FuelMath {
  static double cost(double liters, double pricePerLiter) => liters * pricePerLiter;

  /// Số lít cho quãng đường với mức tiêu hao lít/100 km.
  static double litersFor(double km, double litersPer100Km) => km * litersPer100Km / 100;
}

/// Định dạng giá đủ chữ số: 26.280 · 166,72 · 18,95 · 0,9339 · 0,005714 (không làm tròn dữ liệu lưu).
String marketPrice(double v) {
  final a = v.abs();
  final int d;
  if (a >= 10000) {
    d = 0;
  } else if (a >= 100) {
    d = 2;
  } else if (a >= 1) {
    d = a >= 10 ? 2 : 4;
  } else if (a == 0) {
    d = 0;
  } else {
    d = (3 - (math.log(a) / math.ln10).floor()).clamp(4, 10);
  }
  return Fmt.money(v, symbol: '', decimals: d).trim();
}

class MarketInstrument {
  MarketInstrument(this.j);
  final Map<String, dynamic> j;
  String get id => j['id'] as String;
  String get kind => j['kind'] as String? ?? MarketKinds.fx;
  String get code => j['code'] as String? ?? '';
  String get name => j['name'] as String? ?? code;
  String get aliases => j['aliases'] as String? ?? '';
  String get source => j['source'] as String? ?? '';
  String get sourceName => j['sourceName'] as String? ?? source;
  String? get region => j['region'] as String?;
  String get currency => j['currency'] as String? ?? 'VND';
  String get unit => j['unit'] as String? ?? '';
  double get unitFactor => _num(j['unitFactor']) ?? 1;
  List<String> get sides => _strs(j['sides']);
  bool get isReference => j['isReference'] == true;
  bool get active => j['active'] != false;

  /// Đơn vị nguồn niêm yết (khác [unit] khi máy chủ quy đổi để hiển thị, vd niêm yết theo chỉ → hiện theo lượng).
  String get nativeUnit => j['nativeUnit'] as String? ?? unit;

  /// Giá do quản trị viên nhập theo bảng công bố của nguồn (không lấy tự động).
  bool get manual => j['manual'] == true;

  late final String _search = Fmt.fold('$code $name $aliases ${region ?? ''}');

  /// Tìm theo mã / tên có dấu / không dấu: "yen", "yên", "JPY".
  bool matches(String folded) => folded.isEmpty || folded.split(RegExp(r'\s+')).every(_search.contains);
}

class MarketGroup {
  MarketGroup(this.j) : instruments = [for (final i in (j['instruments'] as List? ?? const [])) MarketInstrument(Map<String, dynamic>.from(i as Map))];
  final Map<String, dynamic> j;
  final List<MarketInstrument> instruments;
  String get kind => j['kind'] as String? ?? '';
  bool get enabled => j['enabled'] == true;
  bool get available => j['available'] == true;
  String? get note => j['note'] as String?;
  String? get officialUrl => j['officialUrl'] as String?;
  String get preferredSide => j['preferredSide'] as String? ?? 'sell';
  String? get displayUnit => j['displayUnit'] as String?;
  List<String> get missing => _strs(j['missing']);

  /// Nhóm có nguồn máy chủ tự lấy (nút "Lấy giá ngay" có ý nghĩa, kể cả khi chưa có giá nào).
  bool get auto => j['auto'] == true || instruments.any((i) => !i.manual);
}

class MarketSource {
  MarketSource(this.j);
  final Map<String, dynamic> j;
  String get key => j['key'] as String? ?? '';
  String get name => j['name'] as String? ?? key;
  String? get url => j['url'] as String?;
  String? get attribution => j['attribution'] as String?;
  bool get isReference => j['isReference'] == true;
}

class MarketHomeBlock {
  const MarketHomeBlock(this.kind, this.enabled, this.limit);
  final String kind;
  final bool enabled;
  final int limit;
}

class MarketConfig {
  MarketConfig(this.j)
    : groups = [for (final g in (j['groups'] as List? ?? const [])) MarketGroup(Map<String, dynamic>.from(g as Map))],
      sources = [for (final s in (j['sources'] as List? ?? const [])) MarketSource(Map<String, dynamic>.from(s as Map))],
      home = [
        for (final h in (j['home'] as List? ?? const []))
          if (h is Map) MarketHomeBlock(h['kind'] as String? ?? '', h['enabled'] == true, (h['limit'] as num?)?.toInt() ?? 0),
      ];
  final Map<String, dynamic> j;
  final List<MarketGroup> groups;
  final List<MarketSource> sources;
  final List<MarketHomeBlock> home;
  String get version => j['version'] as String? ?? '';
  bool get enabled => j['enabled'] == true;
  String get baseCode => j['baseCode'] as String? ?? 'VND';
  List<String> get capabilities => _strs(j['capabilities']);

  /// Máy chủ tự lấy lại giá sau bấy nhiêu phút kể từ lần lấy gần nhất.
  int get intervalMinutes => (j['intervalMinutes'] as num?)?.toInt() ?? 30;

  /// Nút "Lấy giá ngay": mỗi nguồn cách lần lấy trước tối thiểu bấy nhiêu phút.
  int get manualCooldownMinutes => (j['manualCooldownMinutes'] as num?)?.toInt() ?? 5;

  /// Máy chủ cho phép định giá tài sản vàng theo giá thị trường (người dùng tự xác nhận từng lần).
  bool get goldValuation => capabilities.contains('goldValuation');

  MarketGroup? group(String kind) => groups.where((g) => g.kind == kind).firstOrNull;
  MarketSource? source(String key) => sources.where((s) => s.key == key).firstOrNull;
  late final Map<String, MarketInstrument> _byId = {
    for (final g in groups)
      for (final i in g.instruments) i.id: i,
  };
  MarketInstrument? instrument(String id) => _byId[id];
}

class MarketQuote {
  MarketQuote(this.j);
  final Map<String, dynamic> j;
  String get instrumentId => j['instrumentId'] as String;
  String get side => j['side'] as String? ?? 'reference';
  double get value => _num(j['value']) ?? 0;
  String get currency => j['currency'] as String? ?? 'VND';
  DateTime? get publishedAt => _dt(j['publishedAt']);
  DateTime? get effectiveAt => _dt(j['effectiveAt']);
  DateTime get observedAt => _dt(j['observedAt']) ?? DateTime.fromMillisecondsSinceEpoch(0);
  DateTime? get fetchedAt => _dt(j['fetchedAt']);
  String get source => j['source'] as String? ?? '';
  bool get stale => j['freshness'] != 'fresh';
  double? get previousValue => _num(j['previousValue']);
  DateTime? get previousAt => _dt(j['previousAt']);
  bool get cross => j['cross'] == true;

  /// Biến động so với kỳ trước cùng chuỗi; null = không có kỳ trước (hiện —).
  double? get change => previousValue == null ? null : value - previousValue!;
  double? get changePct => previousValue == null || previousValue! <= 0 ? null : (value / previousValue! - 1) * 100;

  /// Mốc thời gian đáng tin nhất: giờ nguồn công bố nếu có, không thì giờ máy chủ ghi nhận.
  DateTime get asOf => publishedAt ?? observedAt;
  bool get hasPublishedTime => publishedAt != null;
}

class MarketSourceStatus {
  MarketSourceStatus(this.j);
  final Map<String, dynamic> j;
  String get source => j['source'] as String? ?? '';
  bool get error => j['status'] == 'error';
  bool get stale => j['freshness'] != 'fresh';
  DateTime? get lastSuccessAt => _dt(j['lastSuccessAt']);
}

class MarketLatest {
  MarketLatest(this.j) {
    for (final q in (j['quotes'] as List? ?? const [])) {
      final m = MarketQuote(Map<String, dynamic>.from(q as Map));
      (bySeries[m.instrumentId] ??= {})[m.side] = m;
    }
    for (final q in (j['upcoming'] as List? ?? const [])) {
      final m = MarketQuote(Map<String, dynamic>.from(q as Map));
      (upcomingBySeries[m.instrumentId] ??= {})[m.side] = m;
    }
  }
  final Map<String, dynamic> j;
  final Map<String, Map<String, MarketQuote>> bySeries = {};

  /// Giá đã công bố nhưng chưa tới giờ áp dụng (vd kỳ điều chỉnh xăng dầu) — không thay giá hiện hành.
  final Map<String, Map<String, MarketQuote>> upcomingBySeries = {};
  Map<String, MarketQuote> upcomingOf(String id) => upcomingBySeries[id] ?? const {};
  String get version => j['version'] as String? ?? '';
  String get baseCode => j['baseCode'] as String? ?? 'VND';
  List<String> get missing => _strs(j['missing']);
  List<MarketSourceStatus> get sources => [for (final s in (j['sources'] as List? ?? const [])) MarketSourceStatus(Map<String, dynamic>.from(s as Map))];

  Map<String, MarketQuote> of(String id) => bySeries[id] ?? const {};

  /// Giá dùng ở dòng tóm tắt: loại giá ưu tiên của máy chủ, thiếu thì loại đầu tiên có giá (ghi rõ loại giá đang hiện).
  MarketQuote? primary(MarketInstrument i, String preferred) {
    final s = of(i.id);
    return s[preferred] ?? [for (final side in i.sides) ?s[side]].firstOrNull ?? s.values.firstOrNull;
  }
}

class MarketPoint {
  const MarketPoint(this.at, this.value, this.baseline);
  final DateTime at;
  final double value;
  final bool baseline;
}

class MarketHistory {
  MarketHistory(Map<String, dynamic> j)
    : side = j['side'] as String? ?? '',
      unit = j['unit'] as String? ?? '',
      currency = j['currency'] as String? ?? 'VND',
      downsampled = j['downsampled'] == true,
      points = [
        for (final p in (j['points'] as List? ?? const []))
          if (p is Map && _dt(p['at']) != null && _num(p['value']) != null) MarketPoint(_dt(p['at'])!, _num(p['value'])!, p['baseline'] == true),
      ];
  final String side, unit, currency;
  final bool downsampled;
  final List<MarketPoint> points;
}

/// Trạng thái tải.
enum MarketIssue { none, offline, unsupported, needLogin, error }

/// Kho dữ liệu Thị trường: bản lưu trên máy (meta 'market.cache', chỉ đọc — không vào hàng đợi đồng bộ) + làm mới từ máy chủ.
class MarketRepository extends ChangeNotifier {
  MarketRepository(this.api, this.store) {
    _loadCache();
  }

  final ApiClient api;
  final LocalStore store;
  static const cacheKey = 'market.cache';

  /// Không gọi lại máy chủ nếu vừa tải trong khoảng này (mở trang chủ / chuyển tab nhiều lần không tốn mạng).
  static const minInterval = Duration(minutes: 5);

  MarketConfig? config;
  MarketLatest? latest;

  /// Thời điểm bản đang hiện được tải từ máy chủ (theo giờ máy).
  DateTime? loadedAt;
  bool loading = false;
  MarketIssue issue = MarketIssue.none;
  String? errorText;
  int _generation = 0;
  final Map<String, MarketHistory> _history = {};

  bool get hasData => config != null;

  void _loadCache() {
    final raw = store.meta(cacheKey);
    if (raw == null) return;
    try {
      final m = jsonDecode(raw) as Map<String, dynamic>;
      config = MarketConfig(Map<String, dynamic>.from(m['config'] as Map));
      latest = m['latest'] is Map ? MarketLatest(Map<String, dynamic>.from(m['latest'] as Map)) : null;
      loadedAt = DateTime.tryParse(m['savedAt'] as String? ?? '')?.toLocal();
    } catch (_) {
      store.setMeta(cacheKey, null); // bản lưu hỏng → bỏ, tải lại
    }
  }

  void _saveCache() {
    if (config == null) return;
    store.setMeta(cacheKey, jsonEncode({'config': config!.j, 'latest': latest?.j, 'savedAt': loadedAt?.toUtc().toIso8601String()}));
  }

  /// Làm mới từ máy chủ (chỉ đọc dữ liệu máy chủ đã lưu, không gọi nguồn giá). Lỗi không xoá bản đang có.
  Future<void> refresh({bool force = false}) async {
    if (loading) return;
    if (!force && loadedAt != null && issue == MarketIssue.none && DateTime.now().difference(loadedAt!) < minInterval) return;
    if (!api.isLoggedIn) {
      issue = MarketIssue.needLogin;
      notifyListeners();
      return;
    }
    final gen = ++_generation;
    loading = true;
    notifyListeners();
    try {
      final cfgJson = await api.get<Map<String, dynamic>>('/market/config');
      final latestJson = await api.get<Map<String, dynamic>>('/market/latest');
      if (gen != _generation) return; // đã có yêu cầu mới hơn → bỏ kết quả cũ
      final cfg = MarketConfig(cfgJson);
      if (config?.version != cfg.version) _history.clear(); // cấu hình / danh mục đổi → bỏ lịch sử đệm
      config = cfg;
      latest = MarketLatest(latestJson);
      loadedAt = DateTime.now();
      issue = MarketIssue.none;
      errorText = null;
      _saveCache();
    } on ApiException catch (e) {
      if (gen != _generation) return;
      issue = e.offline
          ? MarketIssue.offline
          : e.status == 404
          ? MarketIssue.unsupported
          : e.status == 401
          ? MarketIssue.needLogin
          : MarketIssue.error;
      errorText = e.message;
    } catch (e) {
      if (gen != _generation) return;
      issue = MarketIssue.error;
      errorText = 'Dữ liệu thị trường không đọc được';
    } finally {
      if (gen == _generation) {
        loading = false;
        notifyListeners();
      }
    }
  }

  bool fetchingNow = false;

  /// "Lấy giá ngay": yêu cầu máy chủ lấy lại các nguồn tự động ngay (có khoảng chờ chống bấm dồn), rồi tải bản mới.
  /// Trả câu báo kết quả cho người dùng.
  Future<String> fetchNow() async {
    if (fetchingNow) return 'Đang lấy giá…';
    fetchingNow = true;
    notifyListeners();
    try {
      final list = await api.post<List<dynamic>>('/market/refresh');
      final rs = [for (final r in list) Map<String, dynamic>.from(r as Map)];
      await refresh(force: true);
      return fetchNowMessage(rs, config);
    } on ApiException catch (e) {
      if (e.status == 404) return 'Máy chủ chưa hỗ trợ lấy giá ngay';
      return e.offline ? 'Không kết nối được máy chủ' : e.message;
    } finally {
      fetchingNow = false;
      notifyListeners();
    }
  }

  /// Câu báo kết quả "Lấy giá ngay" (tách riêng để test).
  static String fetchNowMessage(List<Map<String, dynamic>> rs, MarketConfig? cfg) {
    String name(String key) => cfg?.source(key)?.name ?? key;
    if (rs.isEmpty) return 'Không có nguồn tự động nào để lấy (giá vàng / xăng do quản trị viên cập nhật)';
    final ok = rs.where((r) => r['status'] == 'ok').toList();
    final errors = rs.where((r) => r['status'] == 'error').toList();
    final parts = <String>[];
    if (ok.isNotEmpty) {
      final added = ok.fold<int>(0, (s, r) => s + ((r['inserted'] as num?)?.toInt() ?? 0));
      parts.add(
        added > 0 ? 'Đã lấy giá mới lúc ${Fmt.time(DateTime.now())} · $added giá thay đổi' : 'Đã lấy giá lúc ${Fmt.time(DateTime.now())} · giá không đổi',
      );
    }
    for (final e in errors) {
      parts.add('${name(e['source'] as String? ?? '')} đang lỗi (${e['errorCode'] ?? 'lỗi'}), giữ giá lấy lần trước');
    }
    if (ok.isEmpty && errors.isEmpty) {
      final next = [for (final r in rs) ?_dt(r['nextAt'])]..sort();
      parts.add(next.isEmpty ? 'Vừa lấy giá xong, thử lại sau ít phút' : 'Vừa lấy giá xong · bấm lại được lúc ${Fmt.time(next.first)}');
    }
    return parts.join('\n');
  }

  /// Lịch sử điểm giá thật của một chuỗi (đệm trong phiên).
  Future<MarketHistory> history(String id, String side, int days) async {
    final key = '$id|$side|$days';
    final cached = _history[key];
    if (cached != null) return cached;
    final j = await api.get<Map<String, dynamic>>('/market/history/${Uri.encodeComponent(id)}', query: {'side': side, 'days': days});
    return _history[key] = MarketHistory(j);
  }

  @visibleForTesting
  void clearMemory() => _history.clear();
}
