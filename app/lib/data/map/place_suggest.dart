// Gợi ý nơi quen + ghi nhanh (Map V2a) — THUẦN DART, test độc lập (không GPS / mạng / widget).
//
// Nguyên tắc (plan §3.2–3.3):
// - Chỉ dùng điểm đã có: vị trí foreground form đã lấy theo cài đặt "Vị trí giao dịch" (txAutoLocation) — không theo dõi nền,
//   không gọi GPS thêm.
// - Không gợi ý khi: tắt txAutoLocation, sửa giao dịch cũ, nhập lùi ngày, người dùng đã tự chọn / đã bỏ địa điểm,
//   GPS yếu hoặc cũ (→ tìm tay).
// - Nhiều nơi đủ điều kiện (hai quán sát nhau) → cho chọn, KHÔNG tự chọn. Một nơi cũng chỉ là gợi ý: người dùng chạm mới áp dụng.
// - Ưu tiên dữ liệu: người dùng đã sửa > OCR đã chọn > mẫu nơi quen > dự đoán. Không ghi đè ô đã có.
import 'dart:math' as math;

import '../../core/format.dart';
import '../models.dart';
import '../report/report_engine.dart';
import 'coords.dart';
import 'favorite_places.dart';

/// Một lần đo vị trí foreground. [accuracyM] null = không rõ (coi như vừa đủ, không thưởng điểm).
class GpsFix {
  const GpsFix(this.lat, this.lng, {this.accuracyM, required this.at});
  final double lat, lng;
  final double? accuracyM;
  final DateTime at;
}

/// Lý do không gợi ý.
enum SuggestBlock { autoOff, editing, notToday, manualChosen, cleared, noFix, weakFix, staleFix, noPlaces }

class PlaceCandidate {
  const PlaceCandidate(this.place, this.distanceM, this.score);
  final FavoritePlace place;
  final double distanceM;

  /// Nhỏ hơn = phù hợp hơn.
  final double score;
}

class PlaceSuggestion {
  const PlaceSuggestion(this.candidates, [this.blocked]);
  const PlaceSuggestion.blocked(SuggestBlock b) : this(const [], b);
  final List<PlaceCandidate> candidates;
  final SuggestBlock? blocked;
  bool get isEmpty => candidates.isEmpty;

  /// Nhiều nơi đủ điều kiện → người dùng phải chọn.
  bool get needsChoice => candidates.length > 1;
}

/// Dịch vụ gợi ý nơi quen khi mở form.
class PlaceSuggestService {
  const PlaceSuggestService({this.maxAccuracyM = 100, this.maxFixAge = const Duration(minutes: 2), this.maxCandidates = 4});

  /// Độ chính xác tệ hơn mức này (m) → GPS yếu, không gợi ý.
  final double maxAccuracyM;

  /// Lần đo cũ hơn mức này → không gợi ý (có thể đã đi chỗ khác).
  final Duration maxFixAge;
  final int maxCandidates;

  PlaceSuggestion suggest({
    required List<FavoritePlace> places,
    required GpsFix? fix,
    required DateTime txnDate,
    required DateTime now,
    required bool autoLocationOn,
    bool editing = false,
    bool manualChosen = false,
    bool cleared = false,
    Map<String, int> visits = const {},
  }) {
    if (!autoLocationOn) return const PlaceSuggestion.blocked(SuggestBlock.autoOff);
    if (editing) return const PlaceSuggestion.blocked(SuggestBlock.editing);
    if (txnDate.year != now.year || txnDate.month != now.month || txnDate.day != now.day) return const PlaceSuggestion.blocked(SuggestBlock.notToday);
    if (manualChosen) return const PlaceSuggestion.blocked(SuggestBlock.manualChosen);
    if (cleared) return const PlaceSuggestion.blocked(SuggestBlock.cleared);
    if (fix == null) return const PlaceSuggestion.blocked(SuggestBlock.noFix);
    final c = normalizeCoord(fix.lat, fix.lng);
    if (c.issue != CoordIssue.ok) return const PlaceSuggestion.blocked(SuggestBlock.noFix);
    final acc = fix.accuracyM;
    if (acc != null && (!acc.isFinite || acc > maxAccuracyM)) return const PlaceSuggestion.blocked(SuggestBlock.weakFix);
    final age = now.difference(fix.at);
    if (age > maxFixAge || age < -const Duration(minutes: 1)) return const PlaceSuggestion.blocked(SuggestBlock.staleFix);
    final live = places.where((p) => !p.deleted && p.hasCoord).toList();
    if (live.isEmpty) return const PlaceSuggestion.blocked(SuggestBlock.noPlaces);
    final out = <PlaceCandidate>[];
    for (final p in live) {
      final d = p.distanceTo(c.lat, c.lng)!;
      // Sai số đo cộng thêm tối đa bằng bán kính (điểm mờ không kéo nơi quá xa vào).
      final slack = math.min(acc ?? 0, p.radiusM.toDouble());
      if (d > p.radiusM + slack) continue;
      final score =
          d / p.radiusM + // khoảng cách tương đối
          (acc ?? maxAccuracyM / 2) / maxAccuracyM * 0.3 + // độ chính xác
          age.inSeconds.abs() / maxFixAge.inSeconds * 0.2 - // thời gian đo
          math.log(1 + (visits[p.id] ?? 0)) * 0.05; // lịch sử
      out.add(PlaceCandidate(p, d, score));
    }
    out.sort((a, b) => a.score.compareTo(b.score));
    return PlaceSuggestion(out.take(maxCandidates).toList());
  }
}

/// Mức thường chi: TRUNG VỊ của tối đa [window] khoản chi gần nhất cùng nơi và cùng tiền tệ; cần ít nhất [minSamples] mẫu.
/// Chỉ là gợi ý (một khoản chi không đồng nghĩa một lần ghé).
double? typicalAmount(Iterable<Txn> atPlace, String currencyCode, {int window = 10, int minSamples = 3}) {
  final recent = atPlace.where((t) => t.type == TxType.expense && t.currencyCode == currencyCode && t.amount > 0).toList()
    ..sort((a, b) => b.occurredAt.compareTo(a.occurredAt));
  final xs = [for (final t in recent.take(window)) t.amount]..sort();
  if (xs.length < minSamples) return null;
  final mid = xs.length ~/ 2;
  return xs.length.isOdd ? xs[mid] : (xs[mid - 1] + xs[mid]) / 2;
}

/// Khoản chi gần nhất tại nơi (cho "Như lần trước").
Txn? lastAtPlace(Iterable<Txn> atPlace) {
  Txn? best;
  for (final t in atPlace) {
    if (t.type != TxType.expense) continue;
    if (best == null || t.occurredAt.isAfter(best.occurredAt)) best = t;
  }
  return best;
}

/// Tổng và số khoản trong tháng của [now] theo tiền tệ [currencyCode].
({double total, int count}) monthAtPlace(Iterable<Txn> atPlace, DateTime now, String currencyCode) {
  var total = 0.0, count = 0;
  for (final t in atPlace) {
    if (t.type != TxType.expense || t.currencyCode != currencyCode) continue;
    final d = t.occurredAt;
    if (d.year == now.year && d.month == now.month) {
      total += t.amount;
      count++;
    }
  }
  return (total: total, count: count);
}

/// Nguồn của bản nháp ghi nhanh.
enum QuickKind { last, template, other }

/// Thông tin tài khoản đủ để quyết định có dùng lại không (tồn tại, chưa lưu trữ, cùng tiền tệ).
typedef AccountInfo = ({bool archived, String currencyCode});

/// Bản nháp MỚI cho form giao dịch (preset của TransactionEditPage) từ nơi quen / lần trước / mẫu.
/// Chỉ mang số tiền, tiền tệ (qua tài khoản), danh mục, địa điểm đã xác nhận. KHÔNG mang id, ảnh, ghi chú, sự kiện, lịch lặp,
/// liên kết nợ / hũ / nghiệp vụ, mã ngân hàng hay cờ đồng bộ. Thời gian = lúc mở form; id do form cấp (giữ qua retry).
Map<String, dynamic> quickDraft({
  required QuickKind kind,
  required String locationName,
  double? lat,
  double? lng,
  double? amount,
  String? currencyCode,
  String? categoryId,
  String? accountId,
  String? placeId,
  required Map<String, AccountInfo> accounts,
}) {
  final c = normalizeCoord(lat, lng);
  final acc = accountId == null ? null : accounts[accountId];
  // Tài khoản cũ chỉ dùng lại khi còn hoạt động và cùng tiền tệ với số tiền mẫu.
  final keepAcc = acc != null && !acc.archived && (currencyCode == null || acc.currencyCode == currencyCode);
  return {
    'quick': kind.name,
    'typeChosen': true,
    'location': locationName,
    if (c.issue == CoordIssue.ok) 'latitude': c.lat,
    if (c.issue == CoordIssue.ok) 'longitude': c.lng,
    if (kind != QuickKind.other && amount != null && amount > 0) 'amount': amount,
    'requireAmountCurrency': ?(kind != QuickKind.other ? currencyCode : null),
    'categoryId': ?categoryId,
    if (keepAcc) 'accountId': accountId,
    'placeId': ?placeId,
  };
}

/// Hai bản ghi cùng một nơi: tên (bỏ dấu) trùng và — nếu cả hai có toạ độ — cách nhau ≤ 150 m (chi nhánh cùng tên ở xa là nơi
/// khác); không tên thì toạ độ cách nhau ≤ 30 m.
bool samePlace(String? nameA, ({double lat, double lng})? a, String? nameB, ({double lat, double lng})? b) {
  final na = Fmt.fold((nameA ?? '').trim()), nb = Fmt.fold((nameB ?? '').trim());
  final d = a != null && b != null ? ReportEngine.haversine(a.lat, a.lng, b.lat, b.lng) : null;
  if (na.isNotEmpty && nb.isNotEmpty) return na == nb && (d == null || d <= 150);
  return d != null && d <= 30;
}

/// Khoản có thể trùng: cùng số tiền, tài khoản và nơi, ghi trong [window] gần nhất (theo thời điểm tạo bản ghi hoặc thời điểm
/// giao dịch). Chỉ để HỎI người dùng ("Xem khoản vừa ghi" / "Vẫn lưu"), không bao giờ tự xoá — có thể là hai lần mua thật.
Txn? recentDuplicate(
  Iterable<Txn> txns, {
  required double amount,
  required String accountId,
  required String? location,
  double? lat,
  double? lng,
  required DateTime at,
  required DateTime now,
  String? excludeId,
  int type = TxType.expense,
  Duration window = const Duration(minutes: 2),
}) {
  final c = normalizeCoord(lat, lng);
  final here = c.issue == CoordIssue.ok ? (lat: c.lat, lng: c.lng) : null;
  if ((location ?? '').trim().isEmpty && here == null) return null;
  Txn? best;
  for (final t in txns) {
    if (t.id == excludeId || t.type != type || t.amount != amount || t.accountId != accountId || t.m['deletedAt'] != null) continue;
    final created = t.m['createdAt'] is String ? DateTime.tryParse(t.m['createdAt'] as String) : null;
    final recent = (created != null && now.difference(created).abs() <= window) || t.occurredAt.difference(at).abs() <= window;
    if (!recent || !samePlace(location, here, t.location, txnCoord(t))) continue;
    if (best == null || t.occurredAt.isAfter(best.occurredAt)) best = t;
  }
  return best;
}

/// Kết quả áp một mẫu nơi quen vào form (khi người dùng CHẠM gợi ý / mẫu): chỉ điền ô còn trống, không do người dùng / OCR đặt.
class TemplateFill {
  const TemplateFill({this.amount, this.categoryId, this.keptAmount = false});
  final double? amount;
  final String? categoryId;

  /// Số tiền mẫu bị bỏ qua vì đã có số do người dùng nhập / OCR đọc → báo cho người dùng.
  final bool keptAmount;
}

/// Quy tắc ưu tiên: người dùng đã sửa > OCR đã chọn > mẫu nơi quen > dự đoán. Địa điểm do người dùng chạm chọn nên luôn áp dụng.
TemplateFill mergeTemplate({
  required double currentAmount,
  required bool amountByUser,
  required bool amountByOcr,
  required String? currentCategoryId,
  required bool categoryByUser,
  required bool categoryByOcr,
  double? templateAmount,
  String? templateCategoryId,
}) {
  final amountTaken = currentAmount > 0 && (amountByUser || amountByOcr);
  final fillAmount = templateAmount != null && templateAmount > 0 && !amountTaken;
  final fillCat = templateCategoryId != null && !categoryByUser && !categoryByOcr;
  return TemplateFill(
    amount: fillAmount ? templateAmount : null,
    categoryId: fillCat && templateCategoryId != currentCategoryId ? templateCategoryId : null,
    keptAmount: templateAmount != null && amountTaken,
  );
}
