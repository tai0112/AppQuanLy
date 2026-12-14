// Đi chợ theo ngân sách — dữ liệu từ máy chủ (giá do worker thu thập / CSV, không gọi website siêu thị từ app).
// Giá chỉ là THAM KHẢO kèm nguồn + thời điểm; app không gửi URL tuỳ ý lên máy chủ.
import 'package:uuid/uuid.dart';

import 'api.dart';
import 'local_store.dart';

DateTime? _dt(Object? v) => v is String ? DateTime.tryParse(v)?.toLocal() : null;
int _i(Object? v) => (v as num?)?.toInt() ?? 0;
double _d(Object? v) => (v as num?)?.toDouble() ?? 0;
List<Map<String, dynamic>> _list(Object? v) => [for (final x in (v as List? ?? const [])) Map<String, dynamic>.from(x as Map)];

class GroceryUnits {
  static const piece = 'piece', gram = 'g', ml = 'ml', bunch = 'bunch';
  static String label(String u) => switch (u) {
    piece => 'quả/cái',
    gram => 'g',
    ml => 'ml',
    bunch => 'bó',
    _ => u,
  };

  /// Hiển thị lượng gọn: 1500 g → 1,5 kg.
  static String amount(double v, String u) {
    String n(double x) => x == x.roundToDouble() ? x.toStringAsFixed(0) : x.toStringAsFixed(1).replaceAll('.', ',');
    if (u == gram && v >= 1000) return '${n(v / 1000)} kg';
    if (u == ml && v >= 1000) return '${n(v / 1000)} lít';
    return '${n(v)} ${label(u)}';
  }
}

class GroceryProduct {
  GroceryProduct(Map<String, dynamic> j)
    : key = j['key'] as String,
      name = j['name'] as String? ?? '',
      group = j['group'] as String? ?? '',
      baseUnit = j['baseUnit'] as String? ?? GroceryUnits.gram;
  final String key, name, group, baseUnit;
}

class TemplateItem {
  TemplateItem({required this.productKey, required this.perPersonMeal, required this.unit, this.optional = false});
  TemplateItem.fromJson(Map<String, dynamic> j)
    : productKey = j['productKey'] as String,
      perPersonMeal = _d(j['perPersonMeal']),
      unit = j['unit'] as String? ?? GroceryUnits.gram,
      optional = j['optional'] == true;
  String productKey;
  double perPersonMeal;
  String unit;
  bool optional;
  Map<String, dynamic> toJson() => {'productKey': productKey, 'perPersonMeal': perPersonMeal, 'unit': unit, 'optional': optional};
  TemplateItem copy() => TemplateItem(productKey: productKey, perPersonMeal: perPersonMeal, unit: unit, optional: optional);
}

class MealTemplate {
  MealTemplate(Map<String, dynamic> j)
    : key = j['key'] as String,
      name = j['name'] as String? ?? '',
      note = j['note'] as String?,
      items = [for (final i in _list(j['items'])) TemplateItem.fromJson(i)],
      pantry = [for (final p in (j['assumedPantry'] as List? ?? const [])) p as String];
  final String key, name;
  final String? note;
  final List<TemplateItem> items;
  final List<String> pantry;
}

class GroceryConfig {
  GroceryConfig(Map<String, dynamic> j)
    : products = [for (final p in _list(j['products'])) GroceryProduct(p)],
      templates = [for (final t in _list(j['templates'])) MealTemplate(t)],
      defaultReserve = _i(j['defaultReservePercent']),
      staleHours = _d(j['staleHours']),
      regions = [for (final r in (j['regions'] as List? ?? const [])) r as String];
  final List<GroceryProduct> products;
  final List<MealTemplate> templates;
  final int defaultReserve;
  final double staleHours;
  final List<String> regions;
  GroceryProduct? product(String key) => products.where((p) => p.key == key).firstOrNull;
}

class GroceryStore {
  GroceryStore(Map<String, dynamic> j)
    : id = j['id'] as String,
      code = j['code'] as String? ?? '',
      name = j['name'] as String? ?? '',
      region = j['region'] as String? ?? 'VN',
      channel = j['channel'] as String? ?? '',
      branchVerified = j['branchVerified'] == true,
      sourceKey = j['sourceKey'] as String? ?? '',
      sourceName = j['sourceName'] as String? ?? '',
      offerCount = _i(j['offerCount']),
      latestAt = _dt(j['latestAt']);
  final String id, code, name, region, channel, sourceKey, sourceName;
  final bool branchVerified;
  final int offerCount;
  final DateTime? latestAt;
}

class PackPick {
  PackPick(Map<String, dynamic> j)
    : offerId = j['offerId'] as String,
      listingId = j['listingId'] as String,
      name = j['listingName'] as String? ?? '',
      packs = _i(j['packs']),
      packQuantity = _d(j['packQuantity']),
      unit = j['unit'] as String? ?? '',
      unitPrice = _i(j['unitPriceVnd']),
      cost = _i(j['costVnd']),
      url = j['url'] as String?,
      imageUrl = groceryImageUrl(j['imageUrl'] as String?);
  final String offerId, listingId, name, unit;
  final int packs, unitPrice, cost;
  final double packQuantity;
  final String? url;

  /// Ảnh thật đã duyệt do LinTin cấp (null → dùng hình minh họa). Trường tuỳ chọn: máy chủ cũ không gửi.
  final String? imageUrl;
}

class BasketLine {
  BasketLine(Map<String, dynamic> j)
    : productKey = j['productKey'] as String,
      name = j['name'] as String? ?? '',
      need = _d(j['need']),
      unit = j['unit'] as String? ?? '',
      required = j['required'] == true,
      status = j['status'] as String? ?? 'missing',
      picks = [for (final p in _list(j['picks'])) PackPick(p)],
      cost = _i(j['costVnd']),
      leftover = _d(j['leftover']),
      reference = j['reference'] == true,
      notes = [for (final n in (j['notes'] as List? ?? const [])) n as String],
      alternatives = [for (final p in _list(j['alternatives'])) PackPick(p)];
  final String productKey, name, unit, status;
  final double need, leftover;
  final bool required, reference;
  final List<PackPick> picks, alternatives;
  final int cost;
  final List<String> notes;
  bool get missing => status == 'missing';
  bool get estimate => status == 'estimate';
}

class StoreBasket {
  StoreBasket(Map<String, dynamic> j, this.maxMeals)
    : storeId = (j['store'] as Map)['storeId'] as String,
      storeName = (j['store'] as Map)['storeName'] as String? ?? '',
      sourceKey = (j['store'] as Map)['sourceKey'] as String? ?? '',
      sourceName = (j['store'] as Map)['sourceName'] as String? ?? '',
      branchVerified = (j['store'] as Map)['branchVerified'] == true,
      lines = [for (final l in _list(j['lines'])) BasketLine(l)],
      certainTotal = _i(j['certainTotalVnd']),
      estimateTotal = _i(j['estimateTotalVnd']),
      reserve = _i(j['reserveVnd']),
      remaining = _i(j['remainingVnd']),
      requiredMissing = _i(j['requiredMissing']),
      complete = j['complete'] == true,
      withinBudget = j['withinBudget'] == true,
      isReference = j['isReference'] == true,
      referenceReasons = [for (final r in (j['referenceReasons'] as List? ?? const [])) r as String],
      oldestPriceAt = _dt(j['oldestPriceAt']);
  final String storeId, storeName, sourceKey, sourceName;
  final bool branchVerified, complete, withinBudget, isReference;
  final List<BasketLine> lines;
  final int certainTotal, estimateTotal, reserve, remaining, requiredMissing, maxMeals;
  final List<String> referenceReasons;
  final DateTime? oldestPriceAt;
}

class SuggestResult {
  SuggestResult(Map<String, dynamic> j)
    : budget = _i(j['budgetVnd']),
      reserve = _i(j['reserveVnd']),
      people = _i(j['people']),
      meals = _i(j['meals']),
      templateNote = j['templateNote'] as String?,
      pantry = [for (final p in (j['pantry'] as List? ?? const [])) p as String],
      stores = [for (final s in _list(j['stores'])) StoreBasket(Map<String, dynamic>.from(s['basket'] as Map), _i(s['maxMealsAffordable']))],
      minShortfall = (j['minShortfallVnd'] as num?)?.toInt(),
      verdict = j['verdict'] as String? ?? '',
      computedAt = _dt(j['computedAt']) ?? DateTime.now(),
      includesHidden = j['includesHidden'] == true,
      raw = j;
  final int budget, reserve, people, meals;
  final String? templateNote;
  final List<String> pantry;
  final List<StoreBasket> stores;
  final int? minShortfall;
  final String verdict;
  final DateTime computedAt;
  final bool includesHidden;
  final Map<String, dynamic> raw;
}

class PlanItem {
  PlanItem(Map<String, dynamic> j)
    : id = j['id'] as String,
      productKey = j['productKey'] as String? ?? '',
      name = j['name'] as String? ?? '',
      packs = _i(j['packs']),
      packLabel = j['packLabel'] as String?,
      unitPrice = (j['unitPriceVnd'] as num?)?.toInt(),
      estimated = (j['estimatedVnd'] as num?)?.toInt(),
      actual = (j['actualVnd'] as num?)?.toInt(),
      bought = j['isBought'] == true,
      isEstimate = j['isEstimate'] == true,
      imageUrl = groceryImageUrl(j['imageUrl'] as String?);
  final String id, productKey, name;
  final int packs;
  final String? packLabel, imageUrl;
  final int? unitPrice, estimated, actual;
  final bool bought, isEstimate;
}

class ShoppingPlan {
  ShoppingPlan(Map<String, dynamic> j)
    : id = j['id'] as String,
      name = j['name'] as String? ?? '',
      budget = _i(j['budgetVnd']),
      reservePercent = _i(j['reservePercent']),
      storeName = j['storeName'] as String?,
      status = j['status'] as String? ?? 'planned',
      transactionId = j['transactionId'] as String?,
      revision = _i(j['revision']),
      priceSnapshotAt = _dt(j['priceSnapshotAt']),
      createdAt = _dt(j['createdAt']) ?? DateTime.now(),
      planned = _i(j['plannedVnd']),
      spent = _i(j['spentVnd']),
      overBudget = j['overBudget'] == true,
      items = [for (final i in _list(j['items'])) PlanItem(i)];
  final String id, name, status;
  final int budget, reservePercent, revision, planned, spent;
  final String? storeName, transactionId;
  final DateTime? priceSnapshotAt;
  final DateTime createdAt;
  final bool overBudget;
  final List<PlanItem> items;
  bool get done => status == 'done';
}

/// Gốc máy chủ để ghép đường dẫn ảnh tương đối (`/api/v1/grocery/images/…`) — GroceryApi gán khi tạo.
String Function()? groceryImageBase;

/// Ảnh do LinTin cấp: máy chủ trả đường dẫn tương đối → ghép gốc API; URL tuyệt đối giữ nguyên, rỗng → null (dùng minh họa).
String? groceryImageUrl(String? u) {
  if (u == null || u.isEmpty) return null;
  if (u.startsWith('http://') || u.startsWith('https://')) return u;
  final base = groceryImageBase?.call();
  return base == null ? u : '${base.replaceAll(RegExp(r'/+$'), '')}$u';
}

/// Lời gọi API Đi chợ (người dùng).
class GroceryApi {
  GroceryApi(this.api) {
    groceryImageBase = () => api.baseUrl;
  }
  final ApiClient api;

  Future<GroceryConfig> config() async => GroceryConfig(await api.get<Map<String, dynamic>>('/grocery/config'));

  Future<List<GroceryStore>> stores({String? region, bool includeHidden = false}) async => [
    for (final s in await api.get<List<dynamic>>('/grocery/stores', query: {'region': ?region, if (includeHidden) 'includeHidden': true}))
      GroceryStore(Map<String, dynamic>.from(s as Map)),
  ];

  Future<SuggestResult> suggest(Map<String, dynamic> body, {bool includeHidden = false}) async =>
      SuggestResult(await api.post<Map<String, dynamic>>('/grocery/suggestions${includeHidden ? '?includeHidden=true' : ''}', body));

  Future<List<ShoppingPlan>> plans() async => [
    for (final p in await api.get<List<dynamic>>('/grocery/plans')) ShoppingPlan(Map<String, dynamic>.from(p as Map)),
  ];
  Future<ShoppingPlan> plan(String id) async => ShoppingPlan(await api.get<Map<String, dynamic>>('/grocery/plans/$id'));
  Future<ShoppingPlan> createPlan(Map<String, dynamic> body) async => ShoppingPlan(await api.post<Map<String, dynamic>>('/grocery/plans', body));
  Future<ShoppingPlan> patchPlan(String id, Map<String, dynamic> body) async => ShoppingPlan(await api.patch<Map<String, dynamic>>('/grocery/plans/$id', body));
  Future<void> deletePlan(String id) => api.delete<Object?>('/grocery/plans/$id');
}

/// Lời gọi API quản trị nguồn giá (quyền QUAN_TRI.DI_CHO).
class GroceryAdminApi {
  GroceryAdminApi(this.api);
  final ApiClient api;
  static const _b = '/admin/grocery';

  Future<Map<String, dynamic>> overview() => api.get<Map<String, dynamic>>('$_b/sources');
  Future<Map<String, dynamic>> settings() => api.get<Map<String, dynamic>>('$_b/settings');
  Future<Map<String, dynamic>> saveSettings(double staleHours, double maxChangePercent) =>
      api.put<Map<String, dynamic>>('$_b/settings', {'staleHours': staleHours, 'maxChangePercent': maxChangePercent});
  Future<Map<String, dynamic>> source(String id) => api.get<Map<String, dynamic>>('$_b/sources/$id');
  Future<Map<String, dynamic>> create(Map<String, dynamic> body) => api.post<Map<String, dynamic>>('$_b/sources', body);
  Future<Map<String, dynamic>> patch(String id, Map<String, dynamic> body) => api.patch<Map<String, dynamic>>('$_b/sources/$id', body);
  Future<Map<String, dynamic>> clone(String id, String key, String name) => api.post<Map<String, dynamic>>('$_b/sources/$id/clone', {'key': key, 'name': name});
  Future<Map<String, dynamic>> preview(String id, int version, {String? scope}) =>
      api.post<Map<String, dynamic>>('$_b/sources/$id/versions/$version/preview', scope == null ? null : {'scope': scope});
  Future<Map<String, dynamic>> discoverPreview(String id, int version, {String? scope}) =>
      api.post<Map<String, dynamic>>('$_b/sources/$id/versions/$version/discover-preview', {'scope': ?scope});
  Future<Map<String, dynamic>> activate(String id, int version, {bool confirmPrices = false, String? reason}) =>
      api.post<Map<String, dynamic>>('$_b/sources/$id/versions/$version/activate', {'confirmPrices': confirmPrices, 'reason': ?reason});
  Future<Map<String, dynamic>> rollback(String id, {int? toVersion, String? reason}) =>
      api.post<Map<String, dynamic>>('$_b/sources/$id/rollback', {'toVersion': ?toVersion, 'reason': ?reason});
  Future<Map<String, dynamic>> runNow(String id, {String? kind}) => api.post<Map<String, dynamic>>('$_b/sources/$id/runs', {'kind': ?kind});
  Future<Map<String, dynamic>> inspect(String id, List<String> urls) => api.post<Map<String, dynamic>>('$_b/sources/$id/inspect', {'urls': urls});
  Future<Map<String, dynamic>> targets(String id, {String? scope, String? status, int page = 1, int pageSize = 50}) =>
      api.get<Map<String, dynamic>>('$_b/sources/$id/targets', query: {'scope': ?scope, 'status': ?status, 'page': page, 'pageSize': pageSize});
  Future<Map<String, dynamic>> cancelJob(String jobId, {String? reason}) => api.post<Map<String, dynamic>>('$_b/jobs/$jobId/cancel', {'reason': ?reason});
  Future<List<Map<String, dynamic>>> templates() async => _list(await api.get<List<dynamic>>('$_b/templates'));
  Future<List<Map<String, dynamic>>> audit({String? sourceId, int take = 100}) async =>
      _list(await api.get<List<dynamic>>('$_b/audit', query: {'sourceId': ?sourceId, 'take': take}));
  Future<List<Map<String, dynamic>>> hostPolicies() async => _list(await api.get<List<dynamic>>('$_b/host-policies'));
  Future<Map<String, dynamic>> requestHost(Map<String, dynamic> body) => api.post<Map<String, dynamic>>('$_b/host-policies', body);
  Future<Map<String, dynamic>> approveHost(String id, Map<String, dynamic> body) => api.post<Map<String, dynamic>>('$_b/host-policies/$id/approve', body);
  Future<Map<String, dynamic>> revokeHost(String id, String reason) => api.post<Map<String, dynamic>>('$_b/host-policies/$id/revoke', {'reason': reason});
  Future<List<Map<String, dynamic>>> jobs({String? sourceId, int take = 30}) async =>
      _list(await api.get<List<dynamic>>('$_b/jobs', query: {'sourceId': ?sourceId, 'take': take}));
  Future<Map<String, dynamic>> job(String id) => api.get<Map<String, dynamic>>('$_b/jobs/$id');
  Future<List<Map<String, dynamic>>> issues({String? sourceId, int take = 50}) async =>
      _list(await api.get<List<dynamic>>('$_b/issues', query: {'sourceId': ?sourceId, 'take': take}));
  Future<List<Map<String, dynamic>>> listings({String? match, String? sourceId, int take = 100}) async =>
      _list(await api.get<List<dynamic>>('$_b/listings', query: {'match': ?match, 'sourceId': ?sourceId, 'take': take}));
  Future<Map<String, dynamic>> match(String id, {String? productKey, bool reject = false, double? packQuantity, String? packUnit}) =>
      api.patch<Map<String, dynamic>>('$_b/listings/$id', {'productKey': productKey, 'reject': reject, 'packQuantity': packQuantity, 'packUnit': packUnit});
  Future<List<Map<String, dynamic>>> pending() async => _list(await api.get<List<dynamic>>('$_b/pending'));
  Future<void> review(String offerId, bool approve) => api.post<Object?>('$_b/offers/$offerId/review', {'approve': approve});
  Future<Map<String, dynamic>> importCsv(String csv, {required bool confirm}) => api.post<Map<String, dynamic>>('$_b/import', {'csv': csv, 'confirm': confirm});

  // ── Ảnh sản phẩm (V3.4) ──
  Future<Map<String, dynamic>> images(String sourceId, {String? status, int take = 100}) =>
      api.get<Map<String, dynamic>>('$_b/sources/$sourceId/images', query: {'status': ?status, 'take': take});
  Future<Map<String, dynamic>> collectImages(String sourceId) => api.post<Map<String, dynamic>>('$_b/sources/$sourceId/images/collect', null);
  Future<Map<String, dynamic>> approveAllImages(String sourceId) => api.post<Map<String, dynamic>>('$_b/sources/$sourceId/images/approve-all', null);
  Future<Map<String, dynamic>> revokeImages(String sourceId, String reason) =>
      api.post<Map<String, dynamic>>('$_b/sources/$sourceId/images/revoke', {'reason': reason});
  Future<Map<String, dynamic>> previewImage(String imageId) => api.get<Map<String, dynamic>>('$_b/images/$imageId/preview');
  Future<Map<String, dynamic>> reviewImage(String imageId, String action) => api.post<Map<String, dynamic>>('$_b/images/$imageId/review', {'action': action});
  Future<Map<String, dynamic>> uploadImage(String listingId, String dataBase64) =>
      api.post<Map<String, dynamic>>('$_b/listings/$listingId/image', {'dataBase64': dataBase64});
}

// ============================================================ NV03: kế hoạch → MỘT khoản chi

/// Trạng thái liên kết kế hoạch ↔ giao dịch chi.
enum PlanTxState {
  /// Chưa lưu giao dịch nào cho kế hoạch.
  unsaved,

  /// Đã lưu giao dịch trên máy, chưa gắn được vào kế hoạch (mất mạng / app bị tắt / mất phản hồi).
  pendingLink,

  /// Kế hoạch đã gắn với giao dịch.
  linked,

  /// Kế hoạch đã gắn với giao dịch KHÁC giao dịch vừa lưu ở máy này.
  conflict,
}

/// Id giao dịch chi của kế hoạch: tất định theo kế hoạch → hai máy / bấm lại / chạy lại đều ghi vào CÙNG một bản ghi
/// (đồng bộ gộp theo id, không sinh khoản chi thứ hai). Lần [n] > 0 chỉ dùng khi giao dịch trước đã bị người dùng xoá.
String planTxId(String planId, [int n = 0]) => const Uuid().v5(Namespace.oid.value, n == 0 ? 'grocery-plan:$planId' : 'grocery-plan:$planId:$n');

/// Giao dịch chi đã lưu trên máy cho kế hoạch (chưa xoá), null nếu chưa có.
String? planSavedTxId(LocalStore store, String planId) {
  for (var n = 0; n < 50; n++) {
    final id = planTxId(planId, n);
    final raw = store.getAny(E.transactions, id);
    if (raw == null) return null; // các id sau chưa từng dùng
    if (raw['deletedAt'] == null) return id;
  }
  return null;
}

/// Id để TẠO giao dịch chi mới cho kế hoạch: id đầu tiên chưa từng dùng (bỏ qua bản đã bị xoá — không hồi sinh, không xoá).
String planNewTxId(LocalStore store, String planId) {
  for (var n = 0; n < 50; n++) {
    final id = planTxId(planId, n);
    if (store.getAny(E.transactions, id) == null) return id;
  }
  return const Uuid().v4();
}

/// Trạng thái hiện tại của kế hoạch [p] trên máy này.
({PlanTxState state, String? txId}) planTxState(LocalStore store, ShoppingPlan p) {
  final saved = planSavedTxId(store, p.id);
  if (p.transactionId != null) {
    if (saved != null && saved != p.transactionId) return (state: PlanTxState.conflict, txId: saved);
    return (state: PlanTxState.linked, txId: p.transactionId);
  }
  return saved == null ? (state: PlanTxState.unsaved, txId: null) : (state: PlanTxState.pendingLink, txId: saved);
}

/// Gắn giao dịch [txId] (đã lưu trên máy) vào kế hoạch. Chỉ gửi đúng id đã lưu; không bao giờ tạo / xoá giao dịch.
/// 409 → tải lại trước: cùng id → xong; id khác → dừng, báo rõ; chưa gắn → thử lại một lần với phiên bản mới.
Future<({ShoppingPlan plan, PlanTxState state, String message})> linkPlanTransaction(
  ShoppingPlan p,
  String txId, {
  required Future<ShoppingPlan> Function(String id, Map<String, dynamic> body) patch,
  required Future<ShoppingPlan> Function(String id) reload,
}) async {
  var cur = p;
  for (var attempt = 0; attempt < 2; attempt++) {
    try {
      final next = await patch(cur.id, {'revision': cur.revision, 'transactionId': txId});
      if (next.transactionId == txId) return (plan: next, state: PlanTxState.linked, message: 'Đã tạo và liên kết giao dịch chi');
      return (plan: next, state: PlanTxState.conflict, message: _conflictMsg);
    } on ApiException catch (e) {
      if (e.status != 409) {
        return (
          plan: cur,
          state: PlanTxState.pendingLink,
          message: 'Đã lưu giao dịch chi trên máy nhưng chưa liên kết được với kế hoạch (${e.message}). Mở lại kế hoạch để thử lại.',
        );
      }
      try {
        cur = await reload(cur.id);
      } on ApiException catch (e2) {
        return (plan: cur, state: PlanTxState.pendingLink, message: 'Đã lưu giao dịch chi, chưa kiểm tra được kế hoạch (${e2.message}). Mở lại để thử lại.');
      }
      if (cur.transactionId == txId) return (plan: cur, state: PlanTxState.linked, message: 'Đã tạo và liên kết giao dịch chi');
      if (cur.transactionId != null) return (plan: cur, state: PlanTxState.conflict, message: _conflictMsg);
    }
  }
  return (plan: cur, state: PlanTxState.pendingLink, message: 'Kế hoạch đang được sửa ở nơi khác — giao dịch đã lưu, bấm "Liên kết lại" để thử lại.');
}

const _conflictMsg =
    'Kế hoạch đã gắn với một giao dịch chi khác (tạo ở thiết bị khác). Giao dịch vừa lưu ở máy này vẫn được giữ — hãy kiểm tra và xoá bản thừa nếu bị trùng.';
