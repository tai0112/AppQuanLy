// Map V3 — gợi ý trong form giao dịch (khoản chi có toạ độ / tên địa điểm):
// - Ngân sách vùng: còn bao nhiêu trong tháng và sau khoản đang nhập (trước khi bấm Lưu).
// - Nhắc khoản cao bất thường tại nơi này (> hệ số × trung vị của ≥ 5 khoản tương đương) — chỉ gợi ý kiểm tra lại số tiền,
//   có "Bỏ qua" và "Tuỳ chỉnh" (đổi hệ số / tắt).
// Phần nặng (ngân sách khớp vùng, mẫu so sánh) chỉ tính lại khi địa điểm / danh mục / tiền tệ / tháng / dữ liệu đổi; gõ số tiền
// chỉ so sánh lại với số đã có (không duyệt lại lịch sử theo từng phím).
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/format.dart' show parseAmount;
import '../../core/motion.dart';
import '../../core/theme.dart';
import '../../data/local_store.dart' show E;
import '../../data/logic.dart';
import '../../data/map/anomaly_hint.dart';
import '../../data/map/region_budget.dart';
import '../../data/map/regions.dart';
import '../../data/models.dart';
import '../../providers.dart';
import 'region_ui.dart';

class MapFormHints extends ConsumerStatefulWidget {
  const MapFormHints({
    super.key,
    required this.amount,
    required this.hintId,
    this.editId,
    required this.currency,
    required this.categoryId,
    required this.lat,
    required this.lng,
    required this.locationName,
    required this.at,
    required this.hide,
  });

  final TextEditingController amount;

  /// Khoá "bỏ qua" nhắc bất thường: id bản nháp (khoản mới) hoặc id giao dịch đang sửa.
  final String hintId;

  /// Giao dịch đang sửa (bị loại khỏi số đã chi / mẫu so sánh).
  final String? editId;
  final String? currency, categoryId, locationName;
  final double? lat, lng;
  final DateTime at;
  final bool hide;

  @override
  ConsumerState<MapFormHints> createState() => _MapFormHintsState();
}

class _MapFormHintsState extends ConsumerState<MapFormHints> {
  String? _key;
  List<RegionBudgetStatus> _budgets = const [];
  List<Txn> _samples = const [];
  AnomalySettings _settings = const AnomalySettings();

  void _refresh(Finance f) {
    final store = ref.read(storeProvider);
    final owner = ref.read(sessionProvider).userId;
    final rbOwner = owner == null || owner.isEmpty ? 'guest' : owner;
    final key = [
      widget.currency,
      widget.categoryId,
      widget.lat,
      widget.lng,
      widget.locationName,
      DateTime(widget.at.year, widget.at.month, widget.at.day),
      widget.editId,
      store.versionKey(const [E.transactions, E.exchangeRates, E.categories]),
      store.meta(AnomalySettings.keyOf(owner)),
      store.meta(RegionBudgetsRepo.keyOf(rbOwner)),
      store.meta(RegionsRepo.keyOf(rbOwner)),
      owner,
    ].join('|');
    if (key == _key) return;
    _key = key;
    final regions = regionsRepoOf(ref).all();
    final repo = regionBudgetsOf(ref);
    _budgets = [
      for (final (b, r) in repo.matching(f, regions, lat: widget.lat, lng: widget.lng, categoryId: widget.categoryId))
        RegionBudgetsRepo.status(f, b, r, widget.at, excludeId: widget.editId),
    ];
    _settings = AnomalySettings.of(store, owner);
    _samples = widget.currency == null || !_settings.enabled
        ? const []
        : comparableSamples(
            f.transactions,
            currency: widget.currency!,
            categoryId: widget.categoryId,
            lat: widget.lat,
            lng: widget.lng,
            name: widget.locationName,
            at: widget.at,
            excludeId: widget.editId,
          );
  }

  @override
  Widget build(BuildContext context) {
    final f = ref.watch(financeProvider);
    _refresh(f);
    if (_budgets.isEmpty && _samples.length < AnomalySettings.minSamples) return const SizedBox(width: double.infinity);
    return ValueListenableBuilder<TextEditingValue>(
      valueListenable: widget.amount,
      builder: (context, v, _) {
        final amount = parseAmount(v.text);
        final scheme = Theme.of(context).colorScheme;
        final muted = TextStyle(fontSize: 12, color: scheme.onSurfaceVariant);
        final hint = _settings.dismissed.contains(widget.hintId) ? null : anomalyHint(_samples, amount, _settings);
        String m(double x, String code) => widget.hide ? '••••••' : f.money(x, code);
        final children = <Widget>[
          for (final st in _budgets)
            Builder(
              builder: (_) {
                final b = st.budget;
                final add = amount > 0 && widget.currency != null
                    ? (widget.currency == b.currencyCode ? amount : f.tryConvert(amount, widget.currency!, b.currencyCode, widget.at))
                    : 0.0;
                final after = add == null ? null : st.remaining - add;
                return Padding(
                  key: ValueKey('form-rb:${b.id}'),
                  padding: const EdgeInsets.only(top: 4),
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Icon(Icons.savings_outlined, size: 16, color: after != null && after < 0 ? AppColors.expense : scheme.primary),
                      const SizedBox(width: 6),
                      Expanded(
                        child: Text(
                          'Ngân sách vùng "${st.region.name}": còn ${m(st.remaining, b.currencyCode)} tháng này'
                          '${after == null
                              ? ' · chưa quy đổi được khoản này'
                              : add! > 0
                              ? (after >= 0 ? ' · sau khoản này còn ${m(after, b.currencyCode)}' : ' · khoản này vượt ${m(-after, b.currencyCode)}')
                              : ''}'
                          '${st.complete ? '' : ' (còn ${st.missing} khoản thiếu tỷ giá)'}',
                          style: muted.copyWith(color: after != null && after < 0 ? AppColors.expense : null),
                        ),
                      ),
                    ],
                  ),
                );
              },
            ),
          if (hint != null)
            Padding(
              key: const ValueKey('form-anomaly'),
              padding: const EdgeInsets.only(top: 6),
              child: DecoratedBox(
                decoration: BoxDecoration(color: AppColors.warning.withValues(alpha: 0.12), borderRadius: BorderRadius.circular(12)),
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(10, 8, 4, 2),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        'Số tiền này cao hơn ${hint.ratio.toStringAsFixed(1).replaceAll('.', ',')} lần mức thường chi ở đây'
                        '${widget.hide ? '' : ' (trung vị ${f.money(hint.median, widget.currency)} của ${hint.samples} khoản gần nhất)'}. '
                        'Bạn kiểm tra lại số tiền nhé — đây chỉ là gợi ý, không phải cảnh báo gian lận.',
                        style: const TextStyle(fontSize: 12.5),
                      ),
                      Wrap(
                        spacing: 4,
                        children: [
                          TextButton(
                            key: const ValueKey('anomaly-dismiss'),
                            onPressed: () {
                              final store = ref.read(storeProvider);
                              final owner = ref.read(sessionProvider).userId;
                              AnomalySettings.of(store, owner).dismiss(widget.hintId).save(store, owner);
                              setState(() => _key = null);
                            },
                            child: const Text('Bỏ qua'),
                          ),
                          TextButton(
                            key: const ValueKey('anomaly-settings'),
                            onPressed: () => showAnomalySettings(context, ref).whenComplete(() => mounted ? setState(() => _key = null) : null),
                            child: const Text('Tuỳ chỉnh'),
                          ),
                        ],
                      ),
                    ],
                  ),
                ),
              ),
            ),
        ];
        return AnimatedSize(
          duration: Motion.d(context, const Duration(milliseconds: 220)),
          curve: Curves.easeOutCubic,
          alignment: Alignment.topCenter,
          child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: children),
        );
      },
    );
  }
}

/// Sau khi lưu / sửa giao dịch: câu nhắc ngân sách vùng (mỗi ngưỡng một lần). [before] = bản trước khi ghi (null = mới).
List<String> regionBudgetNoticesAfterSave(WidgetRef ref, Finance fAfter, {Map<String, dynamic>? before, Map<String, dynamic>? after}) {
  final repo = regionBudgetsOf(ref);
  if (repo.all().isEmpty) return const [];
  return repo.afterSave(fAfter, regionsRepoOf(ref).all(), before: before, after: after);
}
