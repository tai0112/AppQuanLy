// Map V3 — nhắc khoản chi cao bất thường tại một nơi (thuần Dart).
//
// Quy tắc: khoản mới > [factor] × trung vị của TỐI THIỂU 5 khoản tương đương GẦN NHẤT (tối đa 10) — cùng nơi, cùng danh mục, cùng
// tiền tệ — và trung vị > 0. "Cùng nơi": hai khoản cùng có toạ độ thì cách nhau ≤ 100 m; không có toạ độ thì cùng tên địa điểm
// (bỏ dấu). Chỉ là GỢI Ý để người dùng kiểm tra lại số tiền — không phải kết luận gian lận / sai sót. Người dùng đổi hệ số, bỏ qua
// từng khoản hoặc tắt hẳn (lưu trên máy theo tài khoản / khách: meta `map.anomaly.v1.<owner>`).
import 'dart:convert';

import '../../core/format.dart';
import '../local_store.dart';
import '../models.dart';
import '../report/report_engine.dart';
import 'coords.dart';

class AnomalySettings {
  const AnomalySettings({this.enabled = true, this.factor = defaultFactor, this.dismissed = const []});
  static const defaultFactor = 2.0, minSamples = 5, maxSamples = 10, samePlaceMeters = 100.0;
  static const factorChoices = [1.5, 2.0, 3.0, 5.0];
  final bool enabled;
  final double factor;

  /// ID giao dịch / bản nháp người dùng đã bỏ qua (tối đa 200 mục mới nhất).
  final List<String> dismissed;

  static String keyOf(String? owner) => 'map.anomaly.v1.${owner == null || owner.isEmpty ? 'guest' : owner}';

  static AnomalySettings of(LocalStore store, String? owner) {
    try {
      final m = jsonDecode(store.meta(keyOf(owner)) ?? '{}');
      if (m is! Map) return const AnomalySettings();
      final f = m['factor'];
      return AnomalySettings(
        enabled: m['enabled'] != false,
        factor: f is num && f.isFinite && f > 1 ? f.toDouble() : defaultFactor,
        dismissed: m['dismissed'] is List ? (m['dismissed'] as List).whereType<String>().toList() : const [],
      );
    } catch (_) {
      return const AnomalySettings();
    }
  }

  void save(LocalStore store, String? owner) =>
      store.setMeta(keyOf(owner), jsonEncode({'enabled': enabled, 'factor': factor, 'dismissed': dismissed.take(200).toList()}));

  AnomalySettings copyWith({bool? enabled, double? factor, List<String>? dismissed}) =>
      AnomalySettings(enabled: enabled ?? this.enabled, factor: factor ?? this.factor, dismissed: dismissed ?? this.dismissed);

  AnomalySettings dismiss(String id) => copyWith(dismissed: [id, ...dismissed.where((x) => x != id)]);
}

class AnomalyHint {
  AnomalyHint(this.median, this.samples, this.factor, this.amount);
  final double median;
  final int samples;
  final double factor;
  final double amount;
  double get ratio => amount / median;
}

/// Mẫu so sánh: khoản chi tương đương gần nhất TRƯỚC [at] (tối đa 10, mới nhất trước), bỏ [excludeId].
List<Txn> comparableSamples(
  Iterable<Txn> txns, {
  required String currency,
  required String? categoryId,
  required double? lat,
  required double? lng,
  required String? name,
  required DateTime at,
  String? excludeId,
}) {
  if (categoryId == null) return const [];
  final c = normalizeCoord(lat, lng);
  final hasCoord = c.issue == CoordIssue.ok;
  final fname = Fmt.fold((name ?? '').trim().toLowerCase());
  if (!hasCoord && fname.isEmpty) return const [];
  bool samePlace(Txn t) {
    final o = txnCoord(t);
    if (hasCoord && o != null) return ReportEngine.haversine(c.lat, c.lng, o.lat, o.lng) <= AnomalySettings.samePlaceMeters;
    if (hasCoord || o != null) return false;
    return fname.isNotEmpty && Fmt.fold((t.location ?? '').trim().toLowerCase()) == fname;
  }

  final out = [
    for (final t in txns)
      if (t.type == TxType.expense &&
          t.id != excludeId &&
          t.currencyCode == currency &&
          t.categoryId == categoryId &&
          t.amount > 0 &&
          t.occurredAt.isBefore(at) &&
          samePlace(t))
        t,
  ]..sort((a, b) => b.occurredAt.compareTo(a.occurredAt));
  return out.take(AnomalySettings.maxSamples).toList();
}

/// Gợi ý khi [amount] > factor × trung vị của ≥ 5 mẫu (trung vị dương). null = không nhắc.
AnomalyHint? anomalyHint(List<Txn> samples, double amount, AnomalySettings s) {
  if (!s.enabled || !amount.isFinite || amount <= 0 || samples.length < AnomalySettings.minSamples) return null;
  final med = medianOf(samples.map((t) => t.amount));
  if (med <= 0) return null;
  if (amount <= s.factor * med) return null;
  return AnomalyHint(med, samples.length, s.factor, amount);
}
