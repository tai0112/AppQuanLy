import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/legacy.dart';
import 'package:go_router/go_router.dart';
import 'package:url_launcher/url_launcher.dart';

import '../core/app_style.dart';
import '../core/ui.dart';
import '../data/weather.dart';
import '../data/weather_places.dart';
import '../providers.dart';

/// Tạo bộ định vị cho thời tiết (kiểm thử thay bằng bản giả).
WeatherLocator Function() weatherLocatorFactory = GeoWeatherLocator.new;

/// Mở liên kết nguồn (kiểm thử thay thế).
Future<bool> Function(Uri uri) weatherLinkLauncher = (uri) => launchUrl(uri, mode: LaunchMode.externalApplication);

/// Một kho thời tiết theo tài khoản, dùng chung giữa thẻ Trang chủ và màn chi tiết. Đổi tài khoản / đăng xuất → kho mới (kho cũ huỷ,
/// kết quả đến muộn của kho cũ bị bỏ).
final weatherProvider = ChangeNotifierProvider<WeatherStore>((ref) {
  final uid = ref.watch(sessionProvider.select((s) => s.userId));
  return WeatherStore(ref.read(apiProvider), ref.read(storeProvider), userId: uid, locator: weatherLocatorFactory());
});

// ───────────────────────── Biểu tượng / định dạng ─────────────────────────

IconData weatherIcon(String condition, bool? isDay) {
  final night = isDay == false;
  return switch (condition) {
    'clear' => night ? Icons.nightlight_round : Icons.wb_sunny_rounded,
    'mostly_clear' || 'partly_cloudy' => night ? Icons.nights_stay_rounded : Icons.wb_cloudy_rounded,
    'overcast' => Icons.cloud_rounded,
    'fog' => Icons.foggy,
    'drizzle' || 'freezing_drizzle' => Icons.grain_rounded,
    'rain' || 'freezing_rain' || 'showers' => Icons.umbrella_rounded,
    'snow' || 'snow_grains' || 'snow_showers' => Icons.ac_unit_rounded,
    'thunderstorm' || 'thunderstorm_hail' => Icons.thunderstorm_rounded,
    _ => Icons.help_outline_rounded,
  };
}

/// Màu biểu tượng: đủ tương phản cả nền sáng và tối (gồm Midnight).
Color weatherTint(String condition, bool? isDay, bool dark) {
  final night = isDay == false;
  return switch (condition) {
    'clear' || 'mostly_clear' || 'partly_cloudy' when night => dark ? const Color(0xFFB4BCFF) : const Color(0xFF4F46E5),
    'clear' || 'mostly_clear' => dark ? const Color(0xFFFFC857) : const Color(0xFFC2410C),
    'partly_cloudy' => dark ? const Color(0xFFFFD27A) : const Color(0xFFB45309),
    'rain' || 'showers' || 'drizzle' || 'freezing_rain' || 'freezing_drizzle' => dark ? const Color(0xFF7CC4FF) : const Color(0xFF0369A1),
    'thunderstorm' || 'thunderstorm_hail' => dark ? const Color(0xFFD0A8FF) : const Color(0xFF7E22CE),
    'snow' || 'snow_grains' || 'snow_showers' => dark ? const Color(0xFFBFE8FF) : const Color(0xFF0E7490),
    _ => dark ? const Color(0xFFCBD5E1) : const Color(0xFF475569),
  };
}

String fmtTemp(double? v) => v == null ? '—' : '${v.round()}°';
String fmtPct(int? v) => v == null ? '—' : '$v%';
String _two(int v) => v.toString().padLeft(2, '0');
String _hm(DateTime t) => '${_two(t.hour)}:${_two(t.minute)}';
const _weekdays = ['T2', 'T3', 'T4', 'T5', 'T6', 'T7', 'CN'];

String _dayLabel(WeatherDay d, int i) => i == 0 ? 'Hôm nay' : '${_weekdays[d.date.weekday - 1]} ${_two(d.date.day)}/${_two(d.date.month)}';

/// Mưa giờ kế tiếp (thẻ gọn).
String? _nextRain(WeatherForecast f) {
  final h = f.hourly.firstOrNull;
  if (h == null || h.rainChance == null) return null;
  return 'Mưa ${h.rainChance}% lúc ${_hm(f.local(h.time))}';
}

// ───────────────────────── Luồng chọn nơi ─────────────────────────

/// Hộp giải thích trước khi dùng vị trí (hiện cả khi hệ điều hành đã cấp quyền cho giao dịch / lịch trình).
/// true = đồng ý dùng vị trí; false = chọn địa điểm; null = quay lại.
Future<bool?> showWeatherConsent(BuildContext context) => showModalBottomSheet<bool>(
  context: context,
  isScrollControlled: true,
  showDragHandle: true,
  builder: (c) => SafeArea(
    child: SingleChildScrollView(
      padding: const EdgeInsets.fromLTRB(20, 0, 20, 16),
      child: Column(
        key: const ValueKey('weatherConsent'),
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          const Text('Dùng vị trí cho thời tiết', style: TextStyle(fontSize: 18, fontWeight: FontWeight.w800)),
          const SizedBox(height: 10),
          const Text(weatherConsentText),
          const SizedBox(height: 8),
          Text(
            'Thiết bị làm tròn tọa độ (khoảng 1 km) trước khi gửi. Chỉ lấy vị trí khi bạn đang mở ứng dụng, không theo dõi dưới nền. '
            'Mục đích này tách riêng với vị trí của giao dịch và lịch trình.',
            style: TextStyle(fontSize: 13, color: Theme.of(c).colorScheme.onSurfaceVariant),
          ),
          const SizedBox(height: 16),
          FilledButton.icon(
            onPressed: () => Navigator.pop(c, true),
            icon: const Icon(Icons.my_location_rounded, size: 18),
            label: const Text('Đồng ý và dùng vị trí'),
          ),
          const SizedBox(height: 8),
          OutlinedButton.icon(onPressed: () => Navigator.pop(c, false), icon: const Icon(Icons.place_outlined, size: 18), label: const Text('Chọn địa điểm')),
          TextButton(onPressed: () => Navigator.pop(c), child: const Text('Quay lại')),
        ],
      ),
    ),
  ),
);

/// Chọn tỉnh / thành từ danh mục đóng gói, tìm không dấu. Không xin GPS, không gọi mạng.
Future<String?> pickWeatherPlace(BuildContext context, {String? selected}) => showModalBottomSheet<String>(
  context: context,
  isScrollControlled: true,
  showDragHandle: true,
  builder: (c) => _PlacePicker(selected: selected),
);

class _PlacePicker extends StatefulWidget {
  const _PlacePicker({this.selected});
  final String? selected;

  @override
  State<_PlacePicker> createState() => _PlacePickerState();
}

class _PlacePickerState extends State<_PlacePicker> {
  var _q = '';

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final list = searchWeatherPlaces(_q);
    return SizedBox(
      height: MediaQuery.sizeOf(context).height * 0.85,
      child: Column(
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
            child: TextField(
              key: const ValueKey('weatherPlaceSearch'),
              autofocus: false,
              decoration: const InputDecoration(prefixIcon: Icon(Icons.search_rounded), hintText: 'Tìm tỉnh, thành phố (không cần dấu)'),
              onChanged: (v) => setState(() => _q = v),
            ),
          ),
          Expanded(
            child: list.isEmpty
                ? const EmptyState(icon: Icons.search_off_rounded, title: 'Không tìm thấy địa điểm', compact: true)
                : ListView.builder(
                    itemCount: list.length,
                    itemBuilder: (_, i) {
                      final p = list[i];
                      return ListTile(
                        key: ValueKey('place:${p.code}'),
                        leading: Icon(p.code == widget.selected ? Icons.check_circle_rounded : Icons.place_outlined, color: scheme.primary),
                        title: Text(p.name),
                        subtitle: Text('Dự báo tại ${p.center}${p.formerly.isEmpty ? '' : ' · gồm ${p.formerly}'}'),
                        onTap: () => Navigator.pop(context, p.code),
                      );
                    },
                  ),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 4, 16, 12),
            child: Text(
              weatherPlacesSource,
              style: TextStyle(fontSize: 11, color: scheme.onSurfaceVariant),
              textAlign: TextAlign.center,
            ),
          ),
        ],
      ),
    );
  }
}

Future<void> chooseWeatherPlace(BuildContext context, WidgetRef ref) async {
  final store = ref.read(weatherProvider);
  final code = await pickWeatherPlace(context, selected: store.prefs.placeCode);
  if (code != null) await ref.read(weatherProvider).chooseManual(code);
}

/// "Dùng vị trí hiện tại": giải thích + đồng ý trước, rồi mới xin quyền (một lần). Chọn "Chọn địa điểm" trong hộp → mở danh mục.
Future<void> useCurrentLocation(BuildContext context, WidgetRef ref) async {
  final ok = await showWeatherConsent(context);
  if (!context.mounted || ok == null) return;
  if (ok) {
    await ref.read(weatherProvider).useGps();
  } else {
    await chooseWeatherPlace(context, ref);
  }
}

// ───────────────────────── Màn chi tiết ─────────────────────────

class WeatherPage extends ConsumerStatefulWidget {
  const WeatherPage({super.key});

  @override
  ConsumerState<WeatherPage> createState() => _WeatherPageState();
}

class _WeatherPageState extends ConsumerState<WeatherPage> {
  @override
  void initState() {
    super.initState();
    // Không gọi mạng / vị trí trong build: chỉ sau khung hình đầu.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) ref.read(weatherProvider).ensure();
    });
  }

  @override
  Widget build(BuildContext context) {
    final w = ref.watch(weatherProvider);
    final scheme = Theme.of(context).colorScheme;
    final loggedIn = ref.watch(sessionProvider.select((s) => s.isLoggedIn));
    final f = w.forecast;
    final Widget body;
    if (!loggedIn) {
      body = const EmptyState(icon: Icons.lock_outline_rounded, title: 'Đăng nhập để xem thời tiết');
    } else if (w.needsSetup) {
      body = const _Setup(key: ValueKey('setup'));
    } else {
      body = ListView(
        key: const ValueKey('content'),
        padding: const EdgeInsets.fromLTRB(16, 4, 16, 32),
        physics: const AlwaysScrollableScrollPhysics(),
        children: [
          _IssueBanner(store: w, hasData: f != null),
          if (f != null) ...[
            _NowCard(forecast: f, spot: w.spot!, busy: w.busy),
            const SizedBox(height: 12),
            _Metrics(forecast: f),
            SectionTitle('24 giờ tới', trailing: f.isStale ? const _StaleChip() : null),
            _HourStrip(forecast: f),
            const SectionTitle('7 ngày'),
            _DayList(forecast: f),
            const SizedBox(height: 12),
            _SourceFooter(forecast: f),
          ] else if (w.busy)
            const Padding(padding: EdgeInsets.only(top: 8), child: SkeletonList(count: 4))
          else if (w.issue == WeatherIssue.none)
            const SizedBox.shrink(),
        ],
      );
    }
    return Scaffold(
      appBar: AppBar(
        title: const Text('Thời tiết'),
        actions: [
          if (loggedIn && !w.needsSetup) ...[
            IconButton(tooltip: 'Cập nhật', onPressed: w.busy ? null : () => w.ensure(force: true), icon: const Icon(Icons.refresh_rounded)),
            PopupMenuButton<String>(
              tooltip: 'Đổi địa điểm',
              icon: const Icon(Icons.edit_location_alt_rounded),
              onSelected: (v) async {
                switch (v) {
                  case 'place':
                    await chooseWeatherPlace(context, ref);
                  case 'gps':
                    await useCurrentLocation(context, ref);
                  case 'stop':
                    await w.stopUsingLocation();
                    if (context.mounted) showToast(context, 'Đã ngừng dùng vị trí cho thời tiết');
                }
              },
              itemBuilder: (_) => [
                const PopupMenuItem(
                  value: 'place',
                  child: ListTile(contentPadding: EdgeInsets.zero, leading: Icon(Icons.place_outlined), title: Text('Chọn địa điểm')),
                ),
                if (w.prefs.mode != WeatherMode.gps)
                  const PopupMenuItem(
                    value: 'gps',
                    child: ListTile(contentPadding: EdgeInsets.zero, leading: Icon(Icons.my_location_rounded), title: Text('Dùng vị trí hiện tại')),
                  ),
                if (w.prefs.consented)
                  const PopupMenuItem(
                    value: 'stop',
                    child: ListTile(contentPadding: EdgeInsets.zero, leading: Icon(Icons.location_off_rounded), title: Text('Ngừng dùng vị trí')),
                  ),
              ],
            ),
          ],
        ],
      ),
      backgroundColor: BackdropSkin.decorated(context) ? null : scheme.surface,
      body: RefreshIndicator(
        onRefresh: () => w.ensure(force: true),
        child: AnimatedSwitcher(duration: const Duration(milliseconds: 260), switchInCurve: Curves.easeOutCubic, child: body),
      ),
    );
  }
}

class _Setup extends ConsumerWidget {
  const _Setup({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final scheme = Theme.of(context).colorScheme;
    Widget option(IconData icon, String title, String sub, VoidCallback onTap, Key key) => AppCard(
      key: key,
      onTap: onTap,
      child: Row(
        children: [
          CircleAvatar(
            backgroundColor: scheme.primaryContainer,
            child: Icon(icon, color: scheme.onPrimaryContainer),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(title, style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 16)),
                const SizedBox(height: 2),
                Text(sub, style: TextStyle(fontSize: 13, color: scheme.onSurfaceVariant)),
              ],
            ),
          ),
          const Icon(Icons.chevron_right_rounded),
        ],
      ),
    );
    return ListView(
      padding: const EdgeInsets.fromLTRB(16, 8, 16, 32),
      physics: const AlwaysScrollableScrollPhysics(),
      children: [
        const Padding(padding: EdgeInsets.fromLTRB(4, 4, 4, 12), child: Text('Xem thời tiết hiện tại, 24 giờ tới và 7 ngày. Chọn cách xác định nơi xem:')),
        option(
          Icons.my_location_rounded,
          'Dùng vị trí hiện tại',
          'Cần bạn đồng ý; tọa độ được làm tròn trên máy trước khi gửi',
          () => useCurrentLocation(context, ref),
          const ValueKey('setupGps'),
        ),
        const SizedBox(height: 10),
        option(
          Icons.place_outlined,
          'Chọn địa điểm',
          'Chọn tỉnh, thành phố — không cần quyền vị trí',
          () => chooseWeatherPlace(context, ref),
          const ValueKey('setupManual'),
        ),
      ],
    );
  }
}

class _StaleChip extends StatelessWidget {
  const _StaleChip();

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
      decoration: BoxDecoration(color: scheme.tertiaryContainer, borderRadius: BorderRadius.circular(999)),
      child: Text(
        'Dữ liệu cũ',
        style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700, color: scheme.onTertiaryContainer),
      ),
    );
  }
}

/// Thông báo cần xử lý (bằng chữ + nút hành động), hiện cả khi vẫn còn dự báo cùng nơi.
class _IssueBanner extends ConsumerWidget {
  const _IssueBanner({required this.store, required this.hasData});
  final WeatherStore store;
  final bool hasData;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final retry = TextButton(onPressed: () => store.ensure(force: true), child: const Text('Thử lại'));
    final pick = TextButton(onPressed: () => chooseWeatherPlace(context, ref), child: const Text('Chọn địa điểm'));
    final (IconData icon, String title, String? sub, List<Widget> actions) = switch (store.issue) {
      WeatherIssue.none => (Icons.check, '', null, const <Widget>[]),
      WeatherIssue.needConsent => (
        Icons.privacy_tip_outlined,
        'Cần bạn đồng ý trước khi dùng vị trí',
        'Nội dung thông báo đã thay đổi. Đọc và đồng ý lại, hoặc chọn địa điểm.',
        [TextButton(onPressed: () => useCurrentLocation(context, ref), child: const Text('Xem và đồng ý')), pick],
      ),
      WeatherIssue.gpsOff => (
        Icons.location_disabled_rounded,
        'Dịch vụ vị trí đang tắt',
        'Bật vị trí trên máy hoặc chọn địa điểm.',
        [TextButton(onPressed: store.openLocationSettings, child: const Text('Mở cài đặt vị trí')), retry, pick],
      ),
      WeatherIssue.denied => (
        Icons.location_off_rounded,
        'Chưa có quyền vị trí',
        'Cho phép vị trí khi dùng ứng dụng, hoặc chọn địa điểm.',
        [TextButton(onPressed: store.useGps, child: const Text('Cho phép vị trí')), pick],
      ),
      WeatherIssue.deniedForever => (
        Icons.location_off_rounded,
        'Quyền vị trí đang bị chặn',
        'Mở Cài đặt để cho phép, hoặc chọn địa điểm.',
        [TextButton(onPressed: store.openAppSettings, child: const Text('Mở Cài đặt')), pick],
      ),
      WeatherIssue.locateFailed => (Icons.gps_not_fixed_rounded, 'Không lấy được vị trí', 'Thử lại hoặc chọn địa điểm.', [retry, pick]),
      WeatherIssue.offline => (Icons.wifi_off_rounded, hasData ? 'Đang ngoại tuyến' : 'Chưa tải được thời tiết', 'Kiểm tra kết nối mạng.', [retry]),
      WeatherIssue.unavailable ||
      WeatherIssue.error => (Icons.cloud_off_rounded, hasData ? 'Chưa cập nhật được' : 'Chưa tải được thời tiết', 'Nguồn dữ liệu đang gặp sự cố.', [retry]),
      WeatherIssue.rateLimited => (Icons.hourglass_bottom_rounded, 'Bạn vừa cập nhật nhiều lần', 'Vui lòng thử lại sau ít phút.', const <Widget>[]),
      WeatherIssue.disabled => (Icons.pause_circle_outline_rounded, 'Thời tiết đang tạm tắt', 'Máy chủ tạm ngừng tính năng này.', const <Widget>[]),
      WeatherIssue.oldServer => (Icons.update_rounded, 'Máy chủ chưa hỗ trợ thời tiết', 'Tính năng sẽ có sau khi máy chủ được cập nhật.', const <Widget>[]),
    };
    return AnimatedSize(
      duration: const Duration(milliseconds: 220),
      curve: Curves.easeOutCubic,
      alignment: Alignment.topCenter,
      child: store.issue == WeatherIssue.none
          ? const SizedBox(width: double.infinity)
          : Padding(
              padding: const EdgeInsets.only(bottom: 12),
              child: AppCard(
                key: ValueKey('weatherIssue:${store.issue.name}'),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Icon(icon, color: Theme.of(context).colorScheme.primary),
                        const SizedBox(width: 10),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(title, style: const TextStyle(fontWeight: FontWeight.w800)),
                              if (sub != null) Text(sub, style: TextStyle(fontSize: 13, color: Theme.of(context).colorScheme.onSurfaceVariant)),
                            ],
                          ),
                        ),
                      ],
                    ),
                    if (actions.isNotEmpty) Wrap(alignment: WrapAlignment.end, spacing: 4, children: actions),
                  ],
                ),
              ),
            ),
    );
  }
}

class _NowCard extends StatelessWidget {
  const _NowCard({required this.forecast, required this.spot, this.busy = false});
  final WeatherForecast forecast;
  final WeatherSpot spot;
  final bool busy;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final dark = theme.brightness == Brightness.dark;
    final c = forecast.current;
    final today = forecast.today;
    final cond = c?.condition ?? today?.condition ?? 'unknown';
    final fetched = forecast.fetchedAt.toLocal();
    return AppCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(spot.gps ? Icons.near_me_rounded : Icons.place_rounded, size: 18, color: scheme.primary),
              const SizedBox(width: 6),
              Expanded(
                child: Text(
                  spot.label,
                  style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 16),
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                ),
              ),
              if (busy) const SizedBox.square(dimension: 16, child: CircularProgressIndicator(strokeWidth: 2)),
            ],
          ),
          if (spot.place != null) Text('Dự báo cho điểm đại diện: ${spot.place!.center}', style: TextStyle(fontSize: 12, color: scheme.onSurfaceVariant)),
          const SizedBox(height: 10),
          Row(
            children: [
              Icon(weatherIcon(cond, c?.isDay), size: 56, color: weatherTint(cond, c?.isDay, dark), semanticLabel: c?.description),
              const SizedBox(width: 14),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(fmtTemp(c?.temperature), style: const TextStyle(fontSize: 44, fontWeight: FontWeight.w800, height: 1.05)),
                    Text(c?.description ?? today?.description ?? 'Chưa rõ', style: const TextStyle(fontWeight: FontWeight.w700)),
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: 8),
          Wrap(
            spacing: 12,
            runSpacing: 4,
            children: [Text('Cao ${fmtTemp(today?.max)} · Thấp ${fmtTemp(today?.min)}'), if (c?.feelsLike != null) Text('Cảm nhận ${fmtTemp(c!.feelsLike)}')],
          ),
          const SizedBox(height: 6),
          Text(
            'Cập nhật lúc ${_hm(fetched)}${c?.time != null ? ' · số liệu lúc ${_hm(forecast.local(c!.time!))} giờ địa phương' : ''}',
            style: TextStyle(fontSize: 12, color: scheme.onSurfaceVariant),
          ),
          if (forecast.isStale)
            Padding(
              padding: const EdgeInsets.only(top: 4),
              child: Text(
                'Dữ liệu cũ: chưa lấy được bản mới, đang hiện bản tải lúc ${_hm(fetched)}',
                style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700, color: scheme.tertiary),
              ),
            ),
        ],
      ),
    );
  }
}

class _Metrics extends StatelessWidget {
  const _Metrics({required this.forecast});
  final WeatherForecast forecast;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final c = forecast.current;
    final t = forecast.today;
    String? at(DateTime? v) => v == null ? null : _hm(forecast.local(v));
    final items = <(IconData, String, String)>[
      (Icons.thermostat_rounded, 'Cảm nhận', fmtTemp(c?.feelsLike)),
      (Icons.water_drop_outlined, 'Độ ẩm', fmtPct(c?.humidity)),
      (Icons.air_rounded, 'Gió', c?.wind == null ? '—' : '${c!.wind!.round()} km/h'),
      (Icons.grain_rounded, 'Lượng mưa', c?.precipitation == null ? '—' : '${c!.precipitation} mm'),
      (Icons.wb_sunny_outlined, 'UV cao nhất hôm nay', t?.uvMax == null ? '—' : t!.uvMax!.toStringAsFixed(t.uvMax! % 1 == 0 ? 0 : 1)),
      (Icons.wb_twilight_rounded, 'Bình minh', at(t?.sunrise) ?? '—'),
      (Icons.nights_stay_outlined, 'Hoàng hôn', at(t?.sunset) ?? '—'),
    ];
    return LayoutBuilder(
      builder: (context, box) {
        final cols = box.maxWidth < 330 || MediaQuery.textScalerOf(context).scale(1) >= 1.3 ? 1 : 2;
        final w = (box.maxWidth - (cols - 1) * 8) / cols;
        return Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            for (final (icon, label, value) in items)
              SizedBox(
                width: w,
                child: AppCard(
                  padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                  child: Semantics(
                    label: '$label: $value',
                    excludeSemantics: true,
                    child: Row(
                      children: [
                        Icon(icon, size: 20, color: scheme.primary),
                        const SizedBox(width: 8),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(label, style: TextStyle(fontSize: 12, color: scheme.onSurfaceVariant)),
                              Text(value, style: const TextStyle(fontWeight: FontWeight.w800)),
                            ],
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
          ],
        );
      },
    );
  }
}

class _HourStrip extends StatelessWidget {
  const _HourStrip({required this.forecast});
  final WeatherForecast forecast;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final dark = theme.brightness == Brightness.dark;
    if (forecast.hourly.isEmpty) {
      return const EmptyState(icon: Icons.schedule_rounded, title: 'Chưa có dự báo theo giờ', compact: true);
    }
    return AppCard(
      padding: const EdgeInsets.symmetric(vertical: 12),
      child: SingleChildScrollView(
        key: const ValueKey('weatherHours'),
        scrollDirection: Axis.horizontal,
        padding: const EdgeInsets.symmetric(horizontal: 8),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            for (final h in forecast.hourly)
              Semantics(
                label: '${_hm(forecast.local(h.time))}, ${h.description}, ${fmtTemp(h.temperature)}, mưa ${fmtPct(h.rainChance)}',
                excludeSemantics: true,
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 8),
                  child: Column(
                    children: [
                      Text(_hm(forecast.local(h.time)), style: TextStyle(fontSize: 12, color: scheme.onSurfaceVariant)),
                      const SizedBox(height: 6),
                      Icon(weatherIcon(h.condition, h.isDay), color: weatherTint(h.condition, h.isDay, dark), size: 24),
                      const SizedBox(height: 6),
                      Text(fmtTemp(h.temperature), style: const TextStyle(fontWeight: FontWeight.w800)),
                      Text(fmtPct(h.rainChance), style: TextStyle(fontSize: 11, color: weatherTint('rain', true, dark))),
                    ],
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }
}

class _DayList extends StatelessWidget {
  const _DayList({required this.forecast});
  final WeatherForecast forecast;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final dark = theme.brightness == Brightness.dark;
    if (forecast.daily.isEmpty) return const EmptyState(icon: Icons.date_range_rounded, title: 'Chưa có dự báo theo ngày', compact: true);
    return AppCard(
      padding: const EdgeInsets.symmetric(vertical: 4),
      child: Column(
        children: [
          for (final (i, d) in forecast.daily.indexed)
            Semantics(
              label: '${_dayLabel(d, i)}: ${d.description}, thấp ${fmtTemp(d.min)}, cao ${fmtTemp(d.max)}, mưa ${fmtPct(d.rainChance)}',
              excludeSemantics: true,
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
                child: Row(
                  children: [
                    Expanded(
                      flex: 3,
                      child: Text(_dayLabel(d, i), style: TextStyle(fontWeight: i == 0 ? FontWeight.w800 : FontWeight.w600)),
                    ),
                    Icon(weatherIcon(d.condition, true), color: weatherTint(d.condition, true, dark), size: 22),
                    const SizedBox(width: 6),
                    Expanded(
                      flex: 2,
                      child: Text(fmtPct(d.rainChance), style: TextStyle(fontSize: 12, color: weatherTint('rain', true, dark))),
                    ),
                    Flexible(
                      flex: 3,
                      child: Text(
                        '${fmtTemp(d.min)} – ${fmtTemp(d.max)}',
                        textAlign: TextAlign.end,
                        style: TextStyle(fontWeight: FontWeight.w700, color: scheme.onSurface),
                      ),
                    ),
                  ],
                ),
              ),
            ).stagger(i),
        ],
      ),
    );
  }
}

class _SourceFooter extends StatelessWidget {
  const _SourceFooter({required this.forecast});
  final WeatherForecast forecast;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final style = TextStyle(fontSize: 12, color: scheme.onSurfaceVariant);
    return Column(
      children: [
        TextButton.icon(
          key: const ValueKey('weatherSource'),
          onPressed: () => weatherLinkLauncher(Uri.parse(forecast.sourceUrl)),
          icon: const Icon(Icons.open_in_new_rounded, size: 16),
          label: Text('Weather data by ${forecast.sourceName}'),
        ),
        Text(
          'Mô tả tiếng Việt do LinTin chuyển từ mã thời tiết WMO và tổng hợp theo giờ địa phương của điểm dự báo. Dự báo có thể khác thực tế.',
          style: style,
          textAlign: TextAlign.center,
        ),
      ],
    );
  }
}

// ───────────────────────── Thẻ Trang chủ ─────────────────────────

/// Khối "Thời tiết" trên Trang chủ (mặc định tắt). [preview] = bản xem trước bố cục: mẫu tĩnh, không GPS, không mạng.
class WeatherHomeBlock extends ConsumerStatefulWidget {
  const WeatherHomeBlock({super.key, this.preview = false});
  final bool preview;

  @override
  ConsumerState<WeatherHomeBlock> createState() => _WeatherHomeBlockState();
}

class _WeatherHomeBlockState extends ConsumerState<WeatherHomeBlock> {
  @override
  void initState() {
    super.initState();
    if (!widget.preview) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) ref.read(weatherProvider).ensure();
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final title = SectionTitle(
      'Thời tiết',
      trailing: TextButton(onPressed: widget.preview ? null : () => context.push('/weather'), child: const Text('Chi tiết')),
    );
    if (widget.preview) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          title,
          _CompactCard(forecast: _previewSample(), label: 'Hà Nội', gps: false, onTap: null),
        ],
      );
    }
    final w = ref.watch(weatherProvider);
    final f = w.forecast;
    final scheme = Theme.of(context).colorScheme;
    void open() => context.push('/weather');
    final Widget card;
    if (w.needsSetup) {
      card = AppCard(
        key: const ValueKey('weatherHomeSetup'),
        onTap: open,
        child: _CardRow(
          icon: Icon(Icons.wb_sunny_rounded, color: weatherTint('clear', true, Theme.of(context).brightness == Brightness.dark)),
          text: 'Chọn nơi để xem thời tiết',
          action: FilledButton.tonal(onPressed: open, child: const Text('Thiết lập')),
        ),
      );
    } else if (f != null) {
      card = _CompactCard(key: const ValueKey('weatherHomeData'), forecast: f, label: w.spot!.label, gps: w.spot!.gps, onTap: open);
    } else if (w.busy) {
      card = const AppCard(
        key: ValueKey('weatherHomeLoading'),
        child: Row(
          children: [
            SizedBox.square(dimension: 18, child: CircularProgressIndicator(strokeWidth: 2)),
            SizedBox(width: 12),
            Expanded(child: Text('Đang tải thời tiết…')),
          ],
        ),
      );
    } else {
      final msg = switch (w.issue) {
        WeatherIssue.needConsent || WeatherIssue.denied || WeatherIssue.deniedForever || WeatherIssue.gpsOff => 'Cần quyền vị trí hoặc chọn địa điểm',
        WeatherIssue.disabled => 'Thời tiết đang tạm tắt',
        WeatherIssue.oldServer => 'Máy chủ chưa hỗ trợ thời tiết',
        _ => 'Chưa tải được thời tiết',
      };
      final canRetry = !{
        WeatherIssue.disabled,
        WeatherIssue.oldServer,
        WeatherIssue.needConsent,
        WeatherIssue.denied,
        WeatherIssue.deniedForever,
      }.contains(w.issue);
      card = AppCard(
        key: const ValueKey('weatherHomeIssue'),
        onTap: open,
        child: _CardRow(
          icon: Icon(Icons.cloud_off_rounded, color: scheme.onSurfaceVariant),
          text: msg,
          action: canRetry ? TextButton(onPressed: () => w.ensure(force: true), child: const Text('Thử lại')) : null,
        ),
      );
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        title,
        AnimatedSwitcher(duration: const Duration(milliseconds: 240), switchInCurve: Curves.easeOutCubic, child: card),
      ],
    );
  }
}

/// Hàng icon + chữ + nút; hẹp / chữ lớn thì nút tự xuống dòng (không tràn).
class _CardRow extends StatelessWidget {
  const _CardRow({required this.icon, required this.text, this.action});
  final Widget icon;
  final String text;
  final Widget? action;

  @override
  Widget build(BuildContext context) => Row(
    children: [
      icon,
      const SizedBox(width: 12),
      Expanded(
        child: Wrap(
          alignment: WrapAlignment.spaceBetween,
          crossAxisAlignment: WrapCrossAlignment.center,
          spacing: 8,
          runSpacing: 4,
          children: [Text(text), ?action],
        ),
      ),
    ],
  );
}

/// Mẫu tĩnh cho xem trước bố cục (không phải số liệu thật, không gọi mạng).
WeatherForecast _previewSample() {
  final now = DateTime.now().toUtc();
  final h = DateTime.utc(now.year, now.month, now.day, now.hour + 1);
  return WeatherForecast({
    'timezone': 'Asia/Ho_Chi_Minh',
    'utcOffsetSeconds': 25200,
    'fetchedAtUtc': now.toIso8601String(),
    'isStale': false,
    'source': {'name': 'Open-Meteo', 'url': 'https://open-meteo.com/'},
    'current': {'timeUtc': now.toIso8601String(), 'temperatureC': 26, 'condition': 'partly_cloudy', 'descriptionVi': 'Có mây', 'isDay': true},
    'hourly': [
      {'timeUtc': h.toIso8601String(), 'temperatureC': 26, 'rainChancePct': 20, 'condition': 'partly_cloudy', 'descriptionVi': 'Có mây', 'isDay': true},
    ],
    'daily': [
      {'dateLocal': '2026-01-01', 'minC': 21, 'maxC': 28, 'rainChanceMaxPct': 30, 'condition': 'partly_cloudy', 'descriptionVi': 'Có mây'},
    ],
  });
}

class _CompactCard extends StatelessWidget {
  const _CompactCard({super.key, required this.forecast, required this.label, required this.gps, required this.onTap});
  final WeatherForecast forecast;
  final String label;
  final bool gps;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final dark = theme.brightness == Brightness.dark;
    final c = forecast.current;
    final t = forecast.today;
    final cond = c?.condition ?? t?.condition ?? 'unknown';
    final rain = _nextRain(forecast);
    return AppCard(
      onTap: onTap,
      child: Row(
        children: [
          Icon(weatherIcon(cond, c?.isDay), size: 44, color: weatherTint(cond, c?.isDay, dark), semanticLabel: c?.description),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Icon(gps ? Icons.near_me_rounded : Icons.place_rounded, size: 14, color: scheme.primary),
                    const SizedBox(width: 4),
                    Expanded(
                      child: Text(
                        label,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(fontSize: 13, color: scheme.onSurfaceVariant),
                      ),
                    ),
                  ],
                ),
                Wrap(
                  crossAxisAlignment: WrapCrossAlignment.end,
                  spacing: 8,
                  children: [
                    Text(fmtTemp(c?.temperature), style: const TextStyle(fontSize: 28, fontWeight: FontWeight.w800, height: 1.1)),
                    Padding(
                      padding: const EdgeInsets.only(bottom: 4),
                      child: Text(c?.description ?? t?.description ?? 'Chưa rõ', style: const TextStyle(fontWeight: FontWeight.w700)),
                    ),
                  ],
                ),
                Text(
                  'Cao ${fmtTemp(t?.max)} · Thấp ${fmtTemp(t?.min)}${rain == null ? '' : ' · $rain'}${forecast.isStale ? ' · Dữ liệu cũ' : ''}',
                  style: TextStyle(fontSize: 12, color: scheme.onSurfaceVariant),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
