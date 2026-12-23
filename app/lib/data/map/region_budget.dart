// Map V3 — ngân sách theo vùng (thuần Dart).
//
// Ví dụ: 1.500.000 ₫/tháng cho "Ăn uống" quanh công ty. Số đã chi tính TRỰC TIẾP từ giao dịch hiện có (chi, chưa xoá, toạ độ
// của chính giao dịch nằm trong vùng, khớp danh mục nếu có chọn, quy đổi theo tỷ giá lịch sử; thiếu tỷ giá → đếm riêng, không
// coi 1:1) → sửa / xoá / đồng bộ giao dịch là số liệu tự cập nhật.
// - Đây là một CÁCH XEM riêng: không tạo / sửa định mức chung (bảng budgets), không cộng thêm vào định mức chung → một khoản chi
//   vẫn chỉ được tính một lần ở định mức chung.
// - Nhắc ĐÚNG MỘT LẦN khi vượt ngưỡng cảnh báo (mặc định 80%) và 100% SAU KHI LƯU trên máy này: chỉ khi lần lưu đó đưa số đã chi
//   từ dưới ngưỡng lên trên ngưỡng, và ngưỡng đó chưa nhắc trong kỳ. Số đã chi giảm xuống dưới ngưỡng (sửa / xoá / đồng bộ) thì
//   mở lại lần nhắc. Có công tắc tắt nhắc cho từng ngân sách. Không theo dõi việc bước vào khu vực (không geofence, không GPS).
// - Lưu trên máy theo tài khoản / khách (meta `map.regionBudgets.v1.<owner>`), cùng phạm vi với vùng đã lưu.
import 'dart:convert';

import '../local_store.dart';
import '../logic.dart';
import '../models.dart';
import 'coords.dart';
import 'regions.dart';

class RegionBudget {
  RegionBudget({
    required this.id,
    required this.regionId,
    required this.limit,
    required this.currencyCode,
    this.categoryIds = const {},
    int warnPercent = 80,
    this.notify = true,
    this.extra = const {},
  }) : warnPercent = warnPercent.clamp(1, 99);

  final String id, regionId;

  /// Hạn mức mỗi tháng tài chính (theo ngày bắt đầu tháng của cài đặt).
  final double limit;
  final String currencyCode;

  /// Danh mục (gốc hoặc con); rỗng = mọi khoản chi trong vùng.
  final Set<String> categoryIds;

  /// Ngưỡng cảnh báo (%), 1–99; ngưỡng thứ hai luôn là 100%.
  final int warnPercent;
  final bool notify;
  final Map<String, dynamic> extra;

  List<int> get thresholds => [warnPercent, 100];

  RegionBudget copyWith({double? limit, Set<String>? categoryIds, int? warnPercent, bool? notify}) => RegionBudget(
    id: id,
    regionId: regionId,
    limit: limit ?? this.limit,
    currencyCode: currencyCode,
    categoryIds: categoryIds ?? this.categoryIds,
    warnPercent: warnPercent ?? this.warnPercent,
    notify: notify ?? this.notify,
    extra: extra,
  );

  static const _known = {'id', 'regionId', 'limit', 'currencyCode', 'categoryIds', 'warnPercent', 'notify'};

  Map<String, dynamic> toJson() => {
    ...extra,
    'id': id,
    'regionId': regionId,
    'limit': limit,
    'currencyCode': currencyCode,
    'categoryIds': categoryIds.toList(),
    'warnPercent': warnPercent,
    'notify': notify,
  };

  static RegionBudget? fromJson(Object? j) {
    if (j is! Map) return null;
    final id = j['id'], rid = j['regionId'], limit = j['limit'], cur = j['currencyCode'];
    if (id is! String || rid is! String || limit is! num || !limit.isFinite || limit <= 0 || cur is! String || cur.isEmpty) return null;
    return RegionBudget(
      id: id,
      regionId: rid,
      limit: limit.toDouble(),
      currencyCode: cur,
      categoryIds: j['categoryIds'] is List ? (j['categoryIds'] as List).whereType<String>().toSet() : const {},
      warnPercent: j['warnPercent'] is num ? (j['warnPercent'] as num).round() : 80,
      notify: j['notify'] != false,
      extra: {
        for (final e in j.entries)
          if (e.key is String && !_known.contains(e.key)) e.key as String: e.value,
      },
    );
  }
}

/// Trạng thái một ngân sách vùng trong tháng chứa [when].
class RegionBudgetStatus {
  RegionBudgetStatus(this.budget, this.region, this.from, this.to, this.spent, this.missing);
  final RegionBudget budget;
  final MapRegion region;
  final DateTime from, to;
  final double spent;

  /// Khoản khớp nhưng thiếu tỷ giá → không cộng; giao diện ghi "đã tính …".
  final int missing;
  double get remaining => budget.limit - spent;
  double get ratio => budget.limit <= 0 ? 0 : spent / budget.limit;
  bool get complete => missing == 0;
}

/// Đọc / ghi ngân sách vùng của MỘT chủ sở hữu và tính trạng thái / lần nhắc.
class RegionBudgetsRepo {
  RegionBudgetsRepo(this.store, String? owner) : owner = owner == null || owner.isEmpty ? 'guest' : owner;
  final LocalStore store;
  final String owner;

  static String keyOf(String owner) => 'map.regionBudgets.v1.$owner';
  static String firedKeyOf(String owner) => 'map.regionBudgetFired.v1.$owner';

  List<RegionBudget> all() {
    final s = store.meta(keyOf(owner));
    if (s == null) return const [];
    try {
      final m = jsonDecode(s);
      final items = m is Map ? m['items'] : null;
      return [
        if (items is List)
          for (final j in items) ?RegionBudget.fromJson(j),
      ];
    } catch (_) {
      store.setMeta('${keyOf(owner)}.bak', s);
      store.setMeta(keyOf(owner), null);
      return const [];
    }
  }

  RegionBudget? forRegion(String regionId) => all().where((b) => b.regionId == regionId).firstOrNull;

  void _write(List<RegionBudget> items) => store.setMeta(
    keyOf(owner),
    jsonEncode({
      'v': 1,
      'items': [for (final b in items) b.toJson()],
    }),
  );

  /// Mỗi vùng tối đa một ngân sách (ghi đè theo vùng).
  RegionBudget save(RegionBudget b) {
    final items = all().where((x) => x.id != b.id && x.regionId != b.regionId).toList()..add(b);
    _write(items);
    return b;
  }

  void remove(String id) => _write(all().where((x) => x.id != id).toList());
  void removeForRegion(String regionId) => _write(all().where((x) => x.regionId != regionId).toList());

  // ── Tính toán ──

  static bool _catOk(Finance f, RegionBudget b, String? categoryId) =>
      b.categoryIds.isEmpty || (categoryId != null && (b.categoryIds.contains(categoryId) || b.categoryIds.contains(f.rootCategory(categoryId)?.id)));

  /// Phần đóng góp (đã quy đổi về tiền của ngân sách) của bản ghi [m] vào [b] trong tháng [from, to); null = thiếu tỷ giá;
  /// 0 = không liên quan (không phải chi / đã xoá / ngoài tháng / ngoài vùng / khác danh mục).
  static double? contribution(Finance f, RegionBudget b, MapRegion r, Map<String, dynamic>? m, DateTime from, DateTime to) {
    if (m == null || m['deletedAt'] != null) return 0;
    final t = Txn(m);
    if (t.type != TxType.expense) return 0;
    final at = t.occurredAt;
    if (at.isBefore(from) || !at.isBefore(to)) return 0;
    if (!r.containsTxn(t) || !_catOk(f, b, t.categoryId)) return 0;
    return t.currencyCode == b.currencyCode ? t.amount : f.tryConvert(t.amount, t.currencyCode, b.currencyCode, f.at(t));
  }

  /// Trạng thái tháng chứa [when]; [excludeId] = bỏ một giao dịch (bản đang sửa trong form).
  static RegionBudgetStatus status(Finance f, RegionBudget b, MapRegion r, DateTime when, {String? excludeId}) {
    final (from, to) = f.monthRange(when);
    var spent = 0.0;
    var missing = 0;
    for (final t in f.inRange(from, to)) {
      if (t.id == excludeId) continue;
      final v = contribution(f, b, r, t.m, from, to);
      if (v == null) {
        missing++;
      } else {
        spent += v;
      }
    }
    return RegionBudgetStatus(b, r, from, to, spent, missing);
  }

  /// Ngân sách vùng liên quan tới một khoản chi đang soạn (toạ độ trong vùng + khớp danh mục).
  List<(RegionBudget, MapRegion)> matching(Finance f, List<MapRegion> regions, {required double? lat, required double? lng, String? categoryId}) {
    final c = normalizeCoord(lat, lng);
    if (c.issue != CoordIssue.ok) return const [];
    final byId = {for (final r in regions) r.id: r};
    return [
      for (final b in all())
        if (byId[b.regionId] case final r? when r.contains(c.lat, c.lng) && _catOk(f, b, categoryId)) (b, r),
    ];
  }

  Map<String, dynamic> _fired() {
    try {
      final m = jsonDecode(store.meta(firedKeyOf(owner)) ?? '{}');
      return m is Map ? m.cast<String, dynamic>() : {};
    } catch (_) {
      return {};
    }
  }

  static String _firedKey(RegionBudget b, DateTime from, int thr) => '${b.id}|${from.year}-${from.month}-${from.day}|$thr';

  /// Gọi SAU KHI ghi / sửa / xoá một giao dịch: [before] = bản trước khi ghi (null = mới), [after] = bản sau khi ghi (null hoặc có
  /// `deletedAt` = đã xoá). [f] phải đọc dữ liệu SAU khi ghi. Trả về các câu nhắc cần hiện (đã đánh dấu "đã nhắc").
  /// Số đã chi xuống dưới ngưỡng → xoá dấu "đã nhắc" để lần vượt sau nhắc lại. Không bao giờ nhắc vì đồng bộ.
  List<String> afterSave(Finance f, List<MapRegion> regions, {Map<String, dynamic>? before, Map<String, dynamic>? after}) {
    final ref = after ?? before;
    if (ref == null) return const [];
    final when = Txn(ref).occurredAt;
    final id = ref['id'] as String?;
    final byId = {for (final r in regions) r.id: r};
    final fired = _fired();
    var changed = false;
    final out = <String>[];
    for (final b in all()) {
      final r = byId[b.regionId];
      if (r == null || b.limit <= 0) continue;
      final st = status(f, b, r, when, excludeId: id);
      final cAfter = contribution(f, b, r, after, st.from, st.to) ?? 0;
      final cBefore = contribution(f, b, r, before, st.from, st.to) ?? 0;
      if (cAfter == 0 && cBefore == 0) continue;
      final spentAfter = st.spent + cAfter, spentBefore = st.spent + cBefore;
      for (final thr in b.thresholds) {
        final line = b.limit * thr / 100;
        final k = _firedKey(b, st.from, thr);
        if (spentAfter < line) {
          if (fired.remove(k) != null) changed = true;
          continue;
        }
        // Trước lần lưu này đã dưới ngưỡng (vd vừa xoá / sửa / đồng bộ ở chỗ khác) → dấu "đã nhắc" cũ không còn đúng.
        if (spentBefore < line && fired.remove(k) != null) changed = true;
        if (spentBefore >= line || fired[k] == true) continue;
        fired[k] = true;
        changed = true;
        if (!b.notify) continue;
        out.add(
          thr >= 100
              ? 'Đã dùng hết ngân sách vùng "${r.name}": ${f.money(spentAfter, b.currencyCode)} / ${f.money(b.limit, b.currencyCode)} tháng này'
              : 'Ngân sách vùng "${r.name}" đã dùng ${(spentAfter / b.limit * 100).floor()}%: còn ${f.money(b.limit - spentAfter, b.currencyCode)} tháng này',
        );
      }
    }
    if (changed) store.setMeta(firedKeyOf(owner), jsonEncode(fired));
    return out;
  }
}
