// Giao diện nơi quen + ghi nhanh (Map V2a/V2b): sửa nơi quen, danh bạ (tìm bỏ dấu, lọc), bảng nơi quen (tổng tháng, mức thường
// chi, "Như lần trước", tối đa 3 mẫu, "Số khác"), thẻ gợi ý nơi quen trong form giao dịch.
// V2b: tài khoản đồng bộ nơi quen + mẫu ghi nhanh giữa các máy; hồ sơ khách vẫn chỉ trên máy — ghi rõ phạm vi trên giao diện.
// Không mở menu cấp cao mới: vào từ bản đồ chi tiêu (ghim, nhấn giữ, menu ⋮) và form giao dịch.
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../core/format.dart';
import '../../core/icons.dart';
import '../../core/motion.dart';
import '../../core/theme.dart';
import '../../core/ui.dart';
import '../../data/local_store.dart' show newId;
import '../../data/logic.dart';
import '../../data/map/favorite_places.dart';
import '../../data/map/place_suggest.dart';
import '../../data/models.dart';
import '../../data/quick_entry/quick_entry_repo.dart';
import '../../providers.dart';
import '../transactions.dart';

/// Ghi chú phạm vi — hiện ở mọi nơi tạo / xem nơi quen.
const kPlacesSynced = 'Đồng bộ theo tài khoản giữa các máy đã đăng nhập.';
const kPlacesGuest = 'Hồ sơ khách: chỉ lưu trên máy này, không tự chép sang tài khoản khi đăng nhập.';
String placesScope(WidgetRef ref) => ref.read(sessionProvider).userId == null ? kPlacesGuest : kPlacesSynced;

FavoritePlacesRepo placesRepoOf(WidgetRef ref) => FavoritePlacesRepo(ref.read(storeProvider), ref.read(sessionProvider).userId);

const placeIcons = [
  'place',
  'restaurant',
  'local_cafe',
  'local_drink',
  'local_grocery_store',
  'shopping_bag',
  'home',
  'work',
  'school',
  'local_gas_station',
  'local_hospital',
  'fitness_center',
  'directions_bus',
  'hotel',
];
const placeColors = <int>[0xFF1B8A3A, 0xFF1565C0, 0xFFC25E00, 0xFFC62828, 0xFF6A3FB5, 0xFF00838F, 0xFFAD1457, 0xFF5D4037];

IconData placeIconOf(String name) => name == 'place' ? Icons.place_rounded : iconOf(name);
Color placeColorOf(FavoritePlace p, ColorScheme scheme) => p.color == null ? scheme.primary : Color(p.color!);

/// Tên hiển thị: chế độ riêng tư (ẩn số tiền) che tên nơi đánh dấu nhạy cảm.
String placeLabel(FavoritePlace p, {required bool private}) => private && p.sensitive ? 'Nơi riêng tư' : p.name;

/// Một lựa chọn ghi nhanh tại một nơi.
class QuickChoice {
  const QuickChoice(this.kind, this.label, {this.key, this.amount, this.currencyCode, this.categoryId, this.accountId, this.templateId});
  final QuickKind kind;
  final String label;
  final String? key;
  final double? amount;
  final String? currencyCode;
  final String? categoryId;
  final String? accountId;
  final String? templateId;
}

/// "Như lần trước" (nếu có), tối đa 3 mẫu, "Số khác" — thứ tự cố định.
List<QuickChoice> quickChoices(Finance f, {FavoritePlace? place, required List<Txn> history}) {
  final last = lastAtPlace(history);
  String cat(String? id) => f.category(id)?.name ?? 'Khoản chi';
  return [
    if (last != null)
      QuickChoice(
        QuickKind.last,
        'Như lần trước · ${cat(last.categoryId)}',
        key: 'quick-last',
        amount: last.amount,
        currencyCode: last.currencyCode,
        categoryId: last.categoryId,
        accountId: last.accountId,
      ),
    for (final t in place?.templates ?? const <QuickTemplate>[])
      QuickChoice(
        QuickKind.template,
        t.label ?? cat(t.categoryId),
        key: 'quick-tpl-${t.id}',
        amount: t.amount,
        currencyCode: t.currencyCode,
        categoryId: t.categoryId ?? place?.categoryId,
        templateId: t.id,
      ),
    QuickChoice(QuickKind.other, 'Số khác', key: 'quick-other', categoryId: place?.categoryId ?? last?.categoryId, accountId: last?.accountId),
  ];
}

/// Hàng chip ghi nhanh. [onPick] nhận lựa chọn (mở form mới hoặc điền vào form đang mở).
class QuickChips extends ConsumerWidget {
  const QuickChips({super.key, required this.choices, required this.hide, required this.onPick});
  final List<QuickChoice> choices;
  final bool hide;
  final void Function(QuickChoice) onPick;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final f = ref.read(financeProvider);
    return Wrap(
      spacing: 6,
      runSpacing: 4,
      children: [
        for (final c in choices)
          Semantics(
            button: true,
            label: c.amount == null ? c.label : '${c.label}, ${hide ? 'đã ẩn số tiền' : f.money(c.amount!, c.currencyCode)}',
            excludeSemantics: true,
            child: ActionChip(
              key: c.key == null ? null : ValueKey<String>(c.key!),
              avatar: Icon(switch (c.kind) {
                QuickKind.last => Icons.history_rounded,
                QuickKind.template => Icons.bolt_rounded,
                QuickKind.other => Icons.edit_rounded,
              }, size: 16),
              visualDensity: VisualDensity.compact,
              label: Text(
                c.amount == null ? c.label : '${c.label} ${hide ? '•••' : f.money(c.amount!, c.currencyCode)}',
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
              onPressed: () {
                Haptic.selectionClick();
                onPick(c);
              },
            ),
          ),
      ],
    );
  }
}

Map<String, AccountInfo> accountInfos(Finance f) => {for (final a in f.accounts) a.id: (archived: a.isArchived, currencyCode: a.currencyCode)};

/// Mở form giao dịch có sẵn bằng BẢN NHÁP MỚI (không ghi gì cho tới khi bấm Lưu; id do form cấp và giữ qua retry).
void openQuickDraft(BuildContext context, WidgetRef ref, QuickChoice c, {required String locationName, double? lat, double? lng, String? placeId}) {
  final preset = quickDraft(
    kind: c.kind,
    locationName: locationName,
    lat: lat,
    lng: lng,
    amount: c.amount,
    currencyCode: c.currencyCode,
    categoryId: c.categoryId,
    accountId: c.accountId,
    placeId: placeId,
    accounts: accountInfos(ref.read(financeProvider)),
  );
  Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => TransactionEditPage(preset: {...preset, 'noCamera': true})));
}

/// Giao dịch đã gán vào từng nơi quen (mỗi khoản tối đa một nơi).
Map<String, List<Txn>> placeHistory(Finance f, List<FavoritePlace> places) => places.isEmpty ? const {} : assignToPlaces(f.transactions, places);

/// Nội dung bảng một nơi quen: tổng tháng, số khoản, mức thường chi (gợi ý), ghi nhanh, sửa / xoá.
class PlaceQuickPanel extends ConsumerWidget {
  const PlaceQuickPanel({super.key, required this.place, required this.hide, this.onChanged});
  final FavoritePlace place;
  final bool hide;

  /// Sau khi sửa / xoá (null = đã xoá).
  final void Function(FavoritePlace?)? onChanged;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final f = ref.watch(financeProvider);
    final scheme = Theme.of(context).colorScheme;
    final muted = TextStyle(fontSize: 12, color: scheme.onSurfaceVariant);
    final repo = placesRepoOf(ref);
    final history = placeHistory(f, repo.all())[place.id] ?? const <Txn>[];
    final cur = f.defaultAccount()?.currencyCode ?? f.baseCurrency;
    final now = DateTime.now();
    final month = monthAtPlace(history, now, cur);
    final typical = typicalAmount(history, cur);
    String m(double v) => hide ? '••••••' : f.money(v, cur);
    final choices = quickChoices(f, place: place, history: history);
    final last = lastAtPlace(history);
    return Column(
      key: ValueKey('place-panel:${place.id}'),
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        Text('Tháng này: ${m(month.total)} · ${month.count} khoản', style: const TextStyle(fontSize: 13)),
        if (typical != null) Text('Thường chi khoảng ${m(typical)} — gợi ý theo trung vị tối đa 10 khoản gần nhất, không phải số lần ghé.', style: muted),
        const SizedBox(height: 8),
        QuickChips(
          choices: choices,
          hide: hide,
          onPick: (c) => openQuickDraft(context, ref, c, locationName: place.name, lat: place.lat, lng: place.lng, placeId: place.id),
        ),
        Wrap(
          spacing: 4,
          children: [
            if (QuickEntryRepo.enabled(ref.read(storeProvider)))
              TextButton.icon(
                key: const ValueKey('place-quick-entry'),
                onPressed: () => GoRouter.of(context).push('/tx/quick', extra: {'place': (name: place.name, lat: place.lat, lng: place.lng)}),
                icon: const Icon(Icons.bolt_rounded, size: 18),
                label: const Text('Nhập nhiều khoản'),
              ),
            if (last != null && place.templates.length < FavoritePlace.maxTemplates)
              TextButton.icon(
                onPressed: () {
                  final p = repo.save(
                    place.copyWith(
                      templates: [
                        ...place.templates,
                        QuickTemplate(id: newId(), amount: last.amount, currencyCode: last.currencyCode, categoryId: last.categoryId),
                      ],
                    ),
                  );
                  showToast(context, 'Đã ghim mẫu ghi nhanh');
                  onChanged?.call(p);
                },
                icon: const Icon(Icons.push_pin_outlined, size: 18),
                label: const Text('Ghim lần trước làm mẫu'),
              ),
            TextButton.icon(
              key: const ValueKey('place-edit'),
              onPressed: () async {
                final p = await showFavoriteEditor(context, ref, place: place);
                if (p != null) onChanged?.call(p);
              },
              icon: const Icon(Icons.edit_location_alt_rounded, size: 18),
              label: const Text('Sửa'),
            ),
            TextButton.icon(
              key: const ValueKey('place-delete'),
              onPressed: () async {
                final ok = await confirm(
                  context,
                  'Xoá nơi quen "${place.name}"?',
                  message: 'Giao dịch và lịch sử địa điểm vẫn giữ nguyên. Các mẫu ghi nhanh của nơi này sẽ bị bỏ.',
                  ok: 'Xoá',
                  danger: true,
                );
                if (!ok) return;
                repo.remove(place.id);
                onChanged?.call(null);
              },
              icon: const Icon(Icons.delete_outline_rounded, size: 18),
              label: const Text('Xoá'),
            ),
          ],
        ),
        Text(placesScope(ref), style: muted.copyWith(fontSize: 11)),
      ],
    );
  }
}

/// Bảng (modal) một nơi quen — mở từ danh bạ.
Future<void> showPlaceSheet(BuildContext context, WidgetRef ref, FavoritePlace place, {required bool hide}) => showModalBottomSheet<void>(
  context: context,
  isScrollControlled: true,
  showDragHandle: true,
  sheetAnimationStyle: kSheetAnim,
  builder: (ctx) => StatefulBuilder(
    builder: (ctx, setSheet) {
      var p = place;
      return SafeArea(
        child: SingleChildScrollView(
          padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              _PlaceHeader(place: p, hide: hide),
              const SizedBox(height: 8),
              PlaceQuickPanel(
                place: p,
                hide: hide,
                onChanged: (n) {
                  if (n == null) {
                    Navigator.of(ctx).pop();
                  } else {
                    setSheet(() => p = n);
                  }
                },
              ),
            ],
          ),
        ),
      );
    },
  ),
);

class _PlaceHeader extends StatelessWidget {
  const _PlaceHeader({required this.place, required this.hide});
  final FavoritePlace place;
  final bool hide;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final c = placeColorOf(place, scheme);
    return Row(
      children: [
        CircleAvatar(
          backgroundColor: c.withValues(alpha: 0.15),
          child: Icon(placeIconOf(place.icon), color: c),
        ),
        const SizedBox(width: 10),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                placeLabel(place, private: hide),
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 16),
              ),
              Text(
                '${place.hasCoord ? 'Bán kính ${place.radiusM} m' : 'Chưa có toạ độ — chỉ khớp theo tên'}${place.starred ? ' · yêu thích' : ''}',
                style: TextStyle(fontSize: 12, color: scheme.onSurfaceVariant),
              ),
            ],
          ),
        ),
      ],
    );
  }
}

/// Danh bạ nơi quen: tìm bỏ dấu, lọc Tất cả / Yêu thích / Gần đây / Gần điểm đã chọn. [onPick] null = mở bảng nơi quen.
Future<void> showFavoritesDirectory(
  BuildContext context,
  WidgetRef ref, {
  ({double lat, double lng})? near,
  required bool hide,
  void Function(FavoritePlace)? onPick,
}) {
  final f = ref.read(financeProvider);
  final repo = placesRepoOf(ref);
  var all = repo.all();
  var conflicts = repo.synced ? repo.conflicts() : const <String>[];
  final hist = placeHistory(f, all);
  final lastUsed = <String, DateTime>{
    for (final e in hist.entries)
      if (lastAtPlace(e.value) case final t?) e.key: t.occurredAt,
  };
  var query = '';
  var filter = PlaceFilter.all;
  return showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    showDragHandle: true,
    sheetAnimationStyle: kSheetAnim,
    builder: (ctx) => StatefulBuilder(
      builder: (ctx, setSheet) {
        final scheme = Theme.of(ctx).colorScheme;
        final list = searchFavorites(all, query, filter: filter, near: near, lastUsed: lastUsed);
        Widget chip(String label, PlaceFilter v, {bool enabled = true}) => Padding(
          padding: const EdgeInsets.only(right: 6),
          child: ChoiceChip(
            label: Text(label),
            selected: filter == v,
            visualDensity: VisualDensity.compact,
            onSelected: enabled ? (_) => setSheet(() => filter = v) : null,
          ),
        );
        return DraggableScrollableSheet(
          expand: false,
          initialChildSize: 0.7,
          maxChildSize: 0.95,
          builder: (ctx, s) => Padding(
            padding: EdgeInsets.only(bottom: MediaQuery.viewInsetsOf(ctx).bottom),
            child: ListView(
              controller: s,
              padding: const EdgeInsets.fromLTRB(16, 0, 16, 24),
              children: [
                const Text('Nơi quen', style: TextStyle(fontSize: 18, fontWeight: FontWeight.w800)),
                Text(placesScope(ref), style: TextStyle(fontSize: 12, color: scheme.onSurfaceVariant)),
                if (conflicts.isNotEmpty)
                  Container(
                    key: const ValueKey('places-conflicts'),
                    margin: const EdgeInsets.only(top: 8),
                    padding: const EdgeInsets.fromLTRB(12, 8, 4, 8),
                    decoration: BoxDecoration(color: scheme.secondaryContainer, borderRadius: BorderRadius.circular(12)),
                    child: Row(
                      children: [
                        Expanded(
                          child: Text(
                            'Đã lấy bản mới hơn từ máy khác cho: ${conflicts.toSet().take(3).join(', ')}'
                            '${conflicts.toSet().length > 3 ? '…' : ''}. Thay đổi cùng lúc trên máy này không được lưu.',
                            style: TextStyle(fontSize: 12, color: scheme.onSecondaryContainer),
                          ),
                        ),
                        TextButton(
                          onPressed: () => setSheet(() {
                            repo.clearConflicts();
                            conflicts = const [];
                          }),
                          child: const Text('Đã hiểu'),
                        ),
                      ],
                    ),
                  ),
                const SizedBox(height: 8),
                TextField(
                  key: const ValueKey('places-search'),
                  decoration: const InputDecoration(prefixIcon: Icon(Icons.search_rounded), hintText: 'Tìm tên nơi quen (không cần dấu)'),
                  onChanged: (v) => setSheet(() => query = v),
                ),
                const SizedBox(height: 6),
                SingleChildScrollView(
                  scrollDirection: Axis.horizontal,
                  child: Row(
                    children: [
                      chip('Tất cả', PlaceFilter.all),
                      chip('Yêu thích', PlaceFilter.starred),
                      chip('Gần đây', PlaceFilter.recent),
                      chip('Gần điểm đã chọn', PlaceFilter.near, enabled: near != null),
                    ],
                  ),
                ),
                if (list.isEmpty)
                  Padding(
                    padding: const EdgeInsets.only(top: 16),
                    child: EmptyState(
                      compact: true,
                      icon: Icons.bookmark_add_outlined,
                      title: all.isEmpty ? 'Chưa có nơi quen' : 'Không có nơi phù hợp',
                      subtitle: all.isEmpty ? 'Trên bản đồ chi tiêu: chạm ghim → "Lưu địa điểm", hoặc nhấn giữ một điểm.' : null,
                    ),
                  ),
                for (final (i, p) in list.indexed)
                  ListTile(
                    key: ValueKey('place-row:${p.id}'),
                    contentPadding: EdgeInsets.zero,
                    leading: CircleAvatar(
                      backgroundColor: placeColorOf(p, scheme).withValues(alpha: 0.15),
                      child: Icon(placeIconOf(p.icon), color: placeColorOf(p, scheme)),
                    ),
                    title: Text(placeLabel(p, private: hide), maxLines: 1, overflow: TextOverflow.ellipsis),
                    subtitle: Text(
                      [
                        if (p.hasCoord) 'Bán kính ${p.radiusM} m' else 'Chỉ có tên',
                        if (p.templates.isNotEmpty) '${p.templates.length} mẫu',
                        if (hist[p.id] != null) '${hist[p.id]!.length} khoản',
                      ].join(' · '),
                    ),
                    trailing: p.starred ? Icon(Icons.star_rounded, color: scheme.primary) : null,
                    onTap: () async {
                      if (onPick != null) {
                        Navigator.of(ctx).pop();
                        onPick(p);
                        return;
                      }
                      await showPlaceSheet(ctx, ref, p, hide: hide);
                      setSheet(() => all = repo.all());
                    },
                  ).stagger(i),
              ],
            ),
          ),
        );
      },
    ),
  );
}

/// Tạo / sửa nơi quen. Trả về bản đã lưu (null = huỷ).
Future<FavoritePlace?> showFavoriteEditor(
  BuildContext context,
  WidgetRef ref, {
  FavoritePlace? place,
  String? name,
  double? lat,
  double? lng,
  String? alias,
  String? categoryId,
}) async {
  final f = ref.read(financeProvider);
  final repo = placesRepoOf(ref);
  final nameCtl = TextEditingController(text: place?.name ?? name ?? '');
  var icon = place?.icon ?? 'place';
  int? color = place?.color;
  String? cat = place?.categoryId ?? categoryId;
  var radius = (place?.radiusM ?? FavoritePlace.defaultRadius).toDouble();
  var sensitive = place?.sensitive ?? false;
  var starred = place?.starred ?? false;
  var templates = [...?place?.templates];
  final cats = f.categories.where((c) => c.type == TxType.expense && c.parentId == null).toList();
  final hasCoord = place?.hasCoord ?? (lat != null && lng != null);
  final cur = f.defaultAccount()?.currencyCode ?? f.baseCurrency;
  String sig() => [nameCtl.text, icon, color, cat, radius, sensitive, starred, templates.length].join('|');
  final saved = await showModalBottomSheet<FavoritePlace>(
    context: context,
    isScrollControlled: true,
    showDragHandle: true,
    sheetAnimationStyle: kSheetAnim,
    builder: (ctx) => StatefulBuilder(
      builder: (ctx, setSheet) {
        final scheme = Theme.of(ctx).colorScheme;
        final muted = TextStyle(fontSize: 12, color: scheme.onSurfaceVariant);
        return FormSheetBody(
          dirty: sig,
          listen: [nameCtl],
          action: FilledButton.icon(
            key: const ValueKey('place-save'),
            onPressed: () {
              final n = nameCtl.text.trim();
              if (n.isEmpty) {
                showToast(ctx, 'Nhập tên nơi quen', error: true);
                return;
              }
              final r = radius.round();
              final p = place == null
                  ? repo.create(
                      name: n,
                      lat: lat,
                      lng: lng,
                      radiusM: r,
                      icon: icon,
                      color: color,
                      categoryId: cat,
                      sensitive: sensitive,
                      starred: starred,
                      aliases: [?alias],
                    )
                  : repo.save(
                      place.copyWith(
                        name: n,
                        radiusM: r,
                        icon: icon,
                        color: () => color,
                        categoryId: () => cat,
                        sensitive: sensitive,
                        starred: starred,
                        // Đổi tên: giữ tên cũ làm bí danh để vẫn khớp lịch sử giao dịch.
                        aliases: {...place.aliases, if (Fmt.fold(place.name) != Fmt.fold(n)) place.name}.toList(),
                        templates: templates,
                      ),
                    );
              final out = templates.isNotEmpty && place == null ? repo.save(p.copyWith(templates: templates)) : p;
              Haptic.lightImpact();
              Navigator.of(ctx).pop(out);
            },
            icon: const Icon(Icons.bookmark_added_rounded),
            label: const Text('Lưu nơi quen'),
          ),
          children: [
            Text(place == null ? 'Lưu nơi quen' : 'Sửa nơi quen', style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w800)),
            Text(placesScope(ref), style: muted),
            const SizedBox(height: 10),
            TextField(
              key: const ValueKey('place-name-field'),
              controller: nameCtl,
              textInputAction: TextInputAction.done,
              decoration: const InputDecoration(labelText: 'Tên', hintText: 'VD: Cà phê gần công ty'),
            ),
            if (!hasCoord)
              Padding(
                padding: const EdgeInsets.only(top: 4),
                child: Text('Chưa có toạ độ — chỉ khớp theo tên.', style: muted),
              ),
            const SizedBox(height: 12),
            const Text('Biểu tượng', style: TextStyle(fontWeight: FontWeight.w700)),
            Wrap(
              spacing: 4,
              runSpacing: 4,
              children: [
                for (final i in placeIcons)
                  ChoiceChip(
                    label: Icon(placeIconOf(i), size: 18),
                    selected: icon == i,
                    tooltip: i,
                    visualDensity: VisualDensity.compact,
                    onSelected: (_) => setSheet(() => icon = i),
                  ),
              ],
            ),
            const SizedBox(height: 10),
            const Text('Màu', style: TextStyle(fontWeight: FontWeight.w700)),
            Wrap(
              spacing: 6,
              runSpacing: 6,
              children: [
                ChoiceChip(label: const Text('Theo theme'), selected: color == null, onSelected: (_) => setSheet(() => color = null)),
                for (final c in placeColors)
                  Semantics(
                    label: 'Màu ${placeColors.indexOf(c) + 1}',
                    selected: color == c,
                    button: true,
                    child: InkWell(
                      customBorder: const CircleBorder(),
                      onTap: () => setSheet(() => color = c),
                      child: AnimatedContainer(
                        duration: Motion.d(ctx, const Duration(milliseconds: 200)),
                        width: 32,
                        height: 32,
                        decoration: BoxDecoration(
                          color: Color(c),
                          shape: BoxShape.circle,
                          border: Border.all(color: color == c ? scheme.onSurface : Colors.transparent, width: 2.5),
                        ),
                      ),
                    ),
                  ),
              ],
            ),
            const SizedBox(height: 10),
            const Text('Danh mục mặc định', style: TextStyle(fontWeight: FontWeight.w700)),
            Wrap(
              spacing: 6,
              runSpacing: 4,
              children: [
                ChoiceChip(label: const Text('Không'), selected: cat == null, onSelected: (_) => setSheet(() => cat = null)),
                for (final c in cats) ChoiceChip(label: Text(c.name), selected: cat == c.id, onSelected: (_) => setSheet(() => cat = c.id)),
              ],
            ),
            if (hasCoord) ...[
              const SizedBox(height: 10),
              Text('Bán kính nhận diện: ${radius.round()} m', style: const TextStyle(fontWeight: FontWeight.w700)),
              Slider(
                key: const ValueKey('place-radius'),
                value: radius,
                min: FavoritePlace.minRadius.toDouble(),
                max: FavoritePlace.maxRadius.toDouble(),
                divisions: (FavoritePlace.maxRadius - FavoritePlace.minRadius) ~/ 10,
                label: '${radius.round()} m',
                onChanged: (v) => setSheet(() => radius = v),
              ),
              Text('Đề xuất 50 m. Hai quán sát nhau nên để bán kính nhỏ để không lẫn.', style: muted),
            ],
            SwitchListTile(contentPadding: EdgeInsets.zero, value: starred, onChanged: (v) => setSheet(() => starred = v), title: const Text('Yêu thích')),
            SwitchListTile(
              contentPadding: EdgeInsets.zero,
              value: sensitive,
              onChanged: (v) => setSheet(() => sensitive = v),
              title: const Text('Tên nhạy cảm'),
              subtitle: const Text('Ẩn tên khi bật ẩn số tiền / chế độ riêng tư (vd nhà, cơ quan)'),
            ),
            const SizedBox(height: 6),
            Row(
              children: [
                Expanded(
                  child: Text('Mẫu ghi nhanh (${templates.length}/${FavoritePlace.maxTemplates})', style: const TextStyle(fontWeight: FontWeight.w700)),
                ),
                if (templates.length < FavoritePlace.maxTemplates)
                  TextButton.icon(
                    key: const ValueKey('place-add-template'),
                    onPressed: () async {
                      final t = await _templateDialog(ctx, cats, cur, cat);
                      if (t != null) setSheet(() => templates = [...templates, t]);
                    },
                    icon: const Icon(Icons.add_rounded, size: 18),
                    label: const Text('Thêm mẫu'),
                  ),
              ],
            ),
            for (final t in templates)
              ListTile(
                dense: true,
                contentPadding: EdgeInsets.zero,
                leading: const Icon(Icons.bolt_rounded),
                title: Text(t.label ?? f.category(t.categoryId)?.name ?? 'Khoản chi'),
                subtitle: Text(f.money(t.amount, t.currencyCode)),
                trailing: IconButton(
                  tooltip: 'Bỏ mẫu',
                  onPressed: () => setSheet(() => templates = templates.where((x) => x.id != t.id).toList()),
                  icon: const Icon(Icons.close_rounded),
                ),
              ),
          ],
        );
      },
    ),
  );
  nameCtl.dispose();
  return saved;
}

Future<QuickTemplate?> _templateDialog(BuildContext context, List<Category> cats, String currency, String? defaultCat) {
  final amountCtl = TextEditingController();
  final labelCtl = TextEditingController();
  String? cat = defaultCat;
  return showDialog<QuickTemplate>(
    context: context,
    builder: (c) => StatefulBuilder(
      builder: (c, setD) => AlertDialog(
        title: const Text('Mẫu ghi nhanh'),
        content: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              TextField(
                key: const ValueKey('tpl-amount'),
                controller: amountCtl,
                keyboardType: TextInputType.number,
                inputFormatters: const [ThousandsInputFormatter()],
                decoration: InputDecoration(labelText: 'Số tiền ($currency)'),
              ),
              TextField(
                controller: labelCtl,
                decoration: const InputDecoration(labelText: 'Tên ngắn (tuỳ chọn)', hintText: 'VD: Cà phê'),
              ),
              const SizedBox(height: 8),
              Wrap(
                spacing: 6,
                runSpacing: 4,
                children: [for (final x in cats) ChoiceChip(label: Text(x.name), selected: cat == x.id, onSelected: (_) => setD(() => cat = x.id))],
              ),
            ],
          ),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(c), child: const Text('Huỷ')),
          FilledButton(
            onPressed: () {
              final v = parseAmount(amountCtl.text);
              if (!v.isFinite || v <= 0) {
                showToast(c, 'Nhập số tiền', error: true);
                return;
              }
              Navigator.pop(
                c,
                QuickTemplate(
                  id: newId(),
                  amount: v,
                  currencyCode: currency,
                  categoryId: cat,
                  label: labelCtl.text.trim().isEmpty ? null : labelCtl.text.trim(),
                ),
              );
            },
            child: const Text('Thêm'),
          ),
        ],
      ),
    ),
  );
}

/// Thẻ gợi ý nơi quen trong form giao dịch mới (chỉ khi dịch vụ gợi ý trả về ứng viên). Không tự áp dụng.
class PlaceSuggestCard extends StatelessWidget {
  const PlaceSuggestCard({super.key, required this.suggestion, required this.hide, required this.onPick, required this.onDismiss});
  final PlaceSuggestion suggestion;
  final bool hide;
  final void Function(FavoritePlace) onPick;
  final VoidCallback onDismiss;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final many = suggestion.needsChoice;
    return Container(
      key: const ValueKey('place-suggest'),
      margin: const EdgeInsets.only(top: 6),
      padding: const EdgeInsets.fromLTRB(10, 6, 2, 8),
      decoration: BoxDecoration(color: scheme.secondaryContainer.withValues(alpha: 0.55), borderRadius: BorderRadius.circular(12)),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(Icons.bookmark_rounded, size: 16, color: scheme.onSecondaryContainer),
              const SizedBox(width: 6),
              Expanded(
                child: Text(
                  many ? 'Có ${suggestion.candidates.length} nơi quen gần đây — chọn đúng nơi' : 'Có phải bạn đang ở nơi quen này?',
                  style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w700, color: scheme.onSecondaryContainer),
                ),
              ),
              IconButton(tooltip: 'Bỏ gợi ý', visualDensity: VisualDensity.compact, onPressed: onDismiss, icon: const Icon(Icons.close_rounded, size: 16)),
            ],
          ),
          Wrap(
            spacing: 6,
            runSpacing: 4,
            children: [
              for (final c in suggestion.candidates)
                ActionChip(
                  key: ValueKey('suggest:${c.place.id}'),
                  avatar: Icon(placeIconOf(c.place.icon), size: 16),
                  label: Text('${placeLabel(c.place, private: hide)} · ${c.distanceM.round()} m', maxLines: 1, overflow: TextOverflow.ellipsis),
                  onPressed: () => onPick(c.place),
                ),
            ],
          ),
          Text('Gợi ý từ nơi quen lưu trên máy — chạm để dùng; không tự điền.', style: TextStyle(fontSize: 11, color: scheme.onSurfaceVariant)),
        ],
      ),
    );
  }
}
