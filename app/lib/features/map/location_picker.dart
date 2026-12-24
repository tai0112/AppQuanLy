// Chọn địa điểm cho giao dịch: chạm / kéo ghim trên bản đồ, nhập tên tay, tìm trong tên địa điểm ĐÃ LƯU trên máy,
// hoặc lấy vị trí hiện tại (chỉ xin quyền GPS khi bấm nút đó). Mở màn và đặt ghim tay KHÔNG cần quyền vị trí.
// Không dùng dịch vụ tìm địa chỉ trực tuyến (không Nominatim / autocomplete). Huỷ = giữ nguyên trạng thái trước.
import 'package:flutter/material.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:latlong2/latlong.dart' show LatLng;

import '../../core/motion.dart';
import '../../core/ui.dart';
import '../../data/location.dart';
import '../../data/map/map_tiles.dart';
import '../../data/map/favorite_places.dart';
import '../../data/map/spend_map.dart';
import '../../providers.dart';
import 'favorite_places_ui.dart';
import 'map_base.dart';

/// Kết quả chọn: [name] luôn có (tên nhập / tên đã lưu / nhãn toạ độ); [lat]/[lng] null = chỉ có tên.
/// [placeId] = đã chọn một nơi quen (đồng bộ theo tài khoản; khách: chỉ trên máy) và giữ nguyên tên của nơi đó.
class PickedLocation {
  const PickedLocation(this.name, this.lat, this.lng, {this.placeId});
  final String name;
  final double? lat, lng;
  final String? placeId;
}

/// Lấy vị trí hiện tại khi người dùng bấm (test thay bằng bản giả).
typedef CurrentLocationFetcher = Future<LocationResult?> Function(BuildContext context);

/// [includeHistory] = false (Map V5, chia sẻ cho người khác): KHÔNG gợi ý địa điểm lấy từ lịch sử giao dịch — chỉ nơi quen,
/// điểm chạm trên bản đồ hoặc vị trí hiện tại một lần khi bấm.
Future<PickedLocation?> showLocationPicker(
  BuildContext context, {
  String? name,
  double? lat,
  double? lng,
  CurrentLocationFetcher? fetchCurrent,
  bool includeHistory = true,
  String title = 'Chọn địa điểm',
}) {
  Haptic.selectionClick();
  return Navigator.of(context).push<PickedLocation>(
    MaterialPageRoute(
      fullscreenDialog: true,
      builder: (_) =>
          LocationPickerPage(name: name, lat: lat, lng: lng, fetchCurrent: fetchCurrent ?? fetchCurrentLocation, includeHistory: includeHistory, title: title),
    ),
  );
}

class LocationPickerPage extends ConsumerStatefulWidget {
  const LocationPickerPage({super.key, this.name, this.lat, this.lng, required this.fetchCurrent, this.includeHistory = true, this.title = 'Chọn địa điểm'});
  final String? name;
  final double? lat, lng;
  final CurrentLocationFetcher fetchCurrent;
  final bool includeHistory;
  final String title;

  @override
  ConsumerState<LocationPickerPage> createState() => _LocationPickerPageState();
}

class _LocationPickerPageState extends ConsumerState<LocationPickerPage> {
  late final nameCtl = TextEditingController(text: widget.name ?? '');
  final _nameFocus = FocusNode();
  final ctrl = MapController();
  LatLng? pin;
  bool _gpsBusy = false;
  bool _searching = false;

  /// Mỗi thao tác tay tăng số này → kết quả GPS về muộn của lượt trước bị bỏ (không ghi đè lựa chọn tay).
  int _gen = 0;
  late final List<SavedPlace> places = widget.includeHistory ? savedPlaces(ref.read(financeProvider).transactions) : const [];

  /// Nơi quen (đồng bộ theo tài khoản; khách: chỉ trên máy) của tài khoản / khách đang dùng — tìm được cả khi mất GPS.
  late final List<FavoritePlace> favorites = placesRepoOf(ref).all();
  FavoritePlace? _fav;

  @override
  void initState() {
    super.initState();
    final c = normalizeCoord(widget.lat, widget.lng);
    if (c.issue == CoordIssue.ok) pin = LatLng(c.lat, c.lng);
    _nameFocus.addListener(() => setState(() => _searching = _nameFocus.hasFocus));
  }

  @override
  void dispose() {
    nameCtl.dispose();
    _nameFocus.dispose();
    ctrl.dispose();
    super.dispose();
  }

  void _setPin(LatLng p, {bool move = false}) {
    _gen++;
    if (!move) _fav = null; // chạm / kéo ghim tay → không còn đúng toạ độ nơi quen
    setState(() => pin = p);
    if (move) ctrl.move(p, ctrl.camera.zoom < 15 ? 16 : ctrl.camera.zoom);
  }

  void _useFavorite(FavoritePlace p) {
    _gen++;
    nameCtl.text = p.name;
    _nameFocus.unfocus();
    _fav = p;
    if (p.hasCoord) {
      _setPin(LatLng(p.lat!, p.lng!), move: true);
    } else {
      setState(() {});
    }
  }

  void _usePlace(SavedPlace p) {
    _gen++;
    _fav = null;
    nameCtl.text = p.name;
    _nameFocus.unfocus();
    if (p.hasCoord) {
      _setPin(LatLng(p.lat!, p.lng!), move: true);
    } else {
      setState(() {});
    }
  }

  Future<void> _current() async {
    final gen = ++_gen;
    setState(() => _gpsBusy = true);
    final r = await widget.fetchCurrent(context);
    if (!mounted) return;
    setState(() => _gpsBusy = false);
    // Người dùng đã tự chọn / kéo / bỏ ghim trong lúc chờ → bỏ kết quả GPS.
    if (r == null || gen != _gen) return;
    final c = normalizeCoord(r.latitude, r.longitude);
    if (c.issue != CoordIssue.ok) return;
    if (nameCtl.text.trim().isEmpty) nameCtl.text = r.address;
    _fav = null;
    _setPin(LatLng(c.lat, c.lng), move: true);
    _gen = gen; // chính kết quả này là lựa chọn hiện tại
  }

  void _clearPin() {
    _gen++;
    _fav = null;
    setState(() => pin = null);
  }

  void _done() {
    var name = nameCtl.text.trim();
    final p = pin;
    if (name.isEmpty && p == null) {
      showToast(context, 'Chạm bản đồ để đặt ghim hoặc nhập tên địa điểm', error: true);
      return;
    }
    if (name.isEmpty) name = coordLabel(p!.latitude, p.longitude);
    final fav = _fav != null && _fav!.name == name ? _fav!.id : null;
    Navigator.of(context).pop(PickedLocation(name, p?.latitude, p?.longitude, placeId: fav));
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final store = ref.read(storeProvider);
    final tilesWanted = MapTileConfig.enabled(store);
    final start = pin ?? places.where((p) => p.hasCoord).map((p) => LatLng(p.lat!, p.lng!)).firstOrNull;
    final favMatches = _searching ? searchFavorites(favorites, nameCtl.text, limit: 4) : const <FavoritePlace>[];
    final matches = _searching ? searchPlaces(places, nameCtl.text, limit: 6) : const <SavedPlace>[];
    return Scaffold(
      appBar: AppBar(
        title: Text(widget.title),
        leading: IconButton(tooltip: 'Huỷ', onPressed: () => Navigator.of(context).pop(), icon: const Icon(Icons.close_rounded)),
      ),
      body: Column(
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(12, 8, 12, 4),
            child: TextField(
              key: const ValueKey('place-name'),
              controller: nameCtl,
              focusNode: _nameFocus,
              textInputAction: TextInputAction.done,
              onChanged: (_) => setState(() {}),
              decoration: InputDecoration(
                labelText: 'Tên địa điểm',
                hintText: 'Nhập tên hoặc tìm trong địa điểm đã lưu',
                prefixIcon: const Icon(Icons.search_rounded),
                suffixIcon: nameCtl.text.isEmpty
                    ? null
                    : IconButton(tooltip: 'Xoá tên', onPressed: () => setState(nameCtl.clear), icon: const Icon(Icons.clear_rounded)),
              ),
            ),
          ),
          AnimatedSize(
            duration: const Duration(milliseconds: 250),
            curve: Curves.easeOutCubic,
            alignment: Alignment.topCenter,
            child: matches.isEmpty && favMatches.isEmpty
                ? const SizedBox(width: double.infinity)
                : ConstrainedBox(
                    constraints: const BoxConstraints(maxHeight: 260),
                    child: ListView(
                      shrinkWrap: true,
                      children: [
                        for (final p in favMatches)
                          ListTile(
                            key: ValueKey('picker-fav:${p.id}'),
                            dense: true,
                            leading: Icon(placeIconOf(p.icon), color: placeColorOf(p, scheme)),
                            title: Text(p.name, maxLines: 1, overflow: TextOverflow.ellipsis),
                            subtitle: Text('Nơi quen${p.hasCoord ? '' : ' · chưa có toạ độ'}'),
                            trailing: p.starred ? Icon(Icons.star_rounded, size: 18, color: scheme.primary) : null,
                            onTap: () => _useFavorite(p),
                          ),
                        for (final p in matches)
                          ListTile(
                            dense: true,
                            leading: Icon(p.hasCoord ? Icons.place_rounded : Icons.label_outline_rounded),
                            title: Text(p.name, maxLines: 1, overflow: TextOverflow.ellipsis),
                            subtitle: Text('${p.count} lần${p.hasCoord ? '' : ' · chưa có toạ độ'}'),
                            onTap: () => _usePlace(p),
                          ),
                      ],
                    ),
                  ),
          ),
          Expanded(
            child: LhtMapView(
              controller: ctrl,
              tilesOn: tilesWanted && !TileClient.shared.tripped,
              options: MapOptions(
                initialCenter: start ?? const LatLng(16, 106),
                initialZoom: pin != null ? 16 : (start != null ? 13 : 5),
                minZoom: 2,
                maxZoom: 18,
                interactionOptions: const InteractionOptions(flags: InteractiveFlag.all & ~InteractiveFlag.rotate),
                onTap: (_, p) {
                  Haptic.selectionClick();
                  _nameFocus.unfocus();
                  _setPin(p);
                },
              ),
              overlays: [
                if (pin == null)
                  Positioned(
                    left: 12,
                    right: 12,
                    top: 8,
                    child: IgnorePointer(
                      child: Material(
                        color: scheme.surface.withValues(alpha: 0.9),
                        borderRadius: BorderRadius.circular(10),
                        child: const Padding(
                          padding: EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                          child: Text('Chạm vào bản đồ để đặt ghim, kéo ghim để chỉnh', textAlign: TextAlign.center, style: TextStyle(fontSize: 12)),
                        ),
                      ),
                    ),
                  ),
              ],
              children: [
                if (pin != null)
                  MarkerLayer(
                    markers: [
                      Marker(
                        point: pin!,
                        width: 48,
                        height: 48,
                        alignment: Alignment.topCenter,
                        child: Semantics(
                          label: 'Ghim địa điểm đã chọn, kéo để chỉnh',
                          child: GestureDetector(
                            key: const ValueKey('picker-pin'),
                            onPanUpdate: (d) {
                              final cam = ctrl.camera;
                              _setPin(cam.screenOffsetToLatLng(cam.latLngToScreenOffset(pin!) + d.delta));
                            },
                            child: Icon(Icons.location_on_rounded, size: 48, color: scheme.error),
                          ),
                        ),
                      ),
                    ],
                  ),
              ],
            ),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(12, 6, 12, 0),
            child: Wrap(
              spacing: 8,
              runSpacing: 4,
              alignment: WrapAlignment.center,
              children: [
                OutlinedButton.icon(
                  key: const ValueKey('picker-gps'),
                  onPressed: _gpsBusy ? null : _current,
                  icon: _gpsBusy
                      ? const SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2))
                      : const Icon(Icons.my_location_rounded, size: 18),
                  label: const Text('Vị trí hiện tại'),
                ),
                if (pin != null)
                  OutlinedButton.icon(onPressed: _clearPin, icon: const Icon(Icons.wrong_location_rounded, size: 18), label: const Text('Bỏ ghim')),
              ],
            ),
          ),
        ],
      ),
      bottomNavigationBar: KeyboardAvoidBottomBar(
        minimum: const EdgeInsets.fromLTRB(12, 8, 12, 12),
        child: FilledButton.icon(
          key: const ValueKey('picker-done'),
          onPressed: _done,
          icon: const Icon(Icons.check_rounded),
          label: Text(pin == null ? 'Dùng tên này (không ghim)' : 'Dùng địa điểm này'),
        ),
      ),
    );
  }
}
