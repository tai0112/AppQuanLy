import 'dart:async';
import 'dart:convert';

import 'package:flutter/widgets.dart';
import 'package:geolocator/geolocator.dart';

import 'api.dart';
import 'background.dart';
import 'local_store.dart';
import 'weather_places.dart';

// ───────────────────────── Dữ liệu máy chủ trả về (POST /weather/forecast) ─────────────────────────

double? _d(Object? v) => v is num && v.isFinite ? v.toDouble() : null;
int? _i(Object? v) => v is num && v.isFinite ? v.round() : null;
DateTime? _t(Object? v) => v is String ? DateTime.tryParse(v)?.toUtc() : null;

class WeatherNow {
  WeatherNow(Map<String, dynamic> m)
    : time = _t(m['timeUtc']),
      temperature = _d(m['temperatureC']),
      feelsLike = _d(m['feelsLikeC']),
      humidity = _i(m['humidityPct']),
      wind = _d(m['windKmh']),
      precipitation = _d(m['precipitationMm']),
      condition = m['condition'] as String? ?? 'unknown',
      description = m['descriptionVi'] as String? ?? 'Chưa rõ',
      isDay = m['isDay'] as bool?;
  final DateTime? time;
  final double? temperature, feelsLike, wind, precipitation;
  final int? humidity;
  final String condition, description;
  final bool? isDay;
}

class WeatherHour {
  WeatherHour(Map<String, dynamic> m)
    : time = _t(m['timeUtc'])!,
      temperature = _d(m['temperatureC']),
      rainChance = _i(m['rainChancePct']),
      condition = m['condition'] as String? ?? 'unknown',
      description = m['descriptionVi'] as String? ?? 'Chưa rõ',
      isDay = m['isDay'] as bool?;
  final DateTime time;
  final double? temperature;
  final int? rainChance;
  final String condition, description;
  final bool? isDay;
}

class WeatherDay {
  WeatherDay(Map<String, dynamic> m)
    : date = DateTime.parse(m['dateLocal'] as String),
      min = _d(m['minC']),
      max = _d(m['maxC']),
      rainChance = _i(m['rainChanceMaxPct']),
      uvMax = _d(m['uvMax']),
      sunrise = _t(m['sunriseUtc']),
      sunset = _t(m['sunsetUtc']),
      condition = m['condition'] as String? ?? 'unknown',
      description = m['descriptionVi'] as String? ?? 'Chưa rõ';

  /// Ngày tại điểm dự báo (chỉ dùng năm / tháng / ngày).
  final DateTime date;
  final double? min, max, uvMax;
  final int? rainChance;
  final DateTime? sunrise, sunset;
  final String condition, description;
}

class WeatherForecast {
  WeatherForecast(Map<String, dynamic> m)
    : timezone = m['timezone'] as String? ?? '',
      utcOffset = Duration(seconds: _i(m['utcOffsetSeconds']) ?? 0),
      fetchedAt = _t(m['fetchedAtUtc']) ?? DateTime.now().toUtc(),
      isStale = m['isStale'] == true,
      sourceName = (m['source'] as Map?)?['name'] as String? ?? 'Open-Meteo',
      sourceUrl = (m['source'] as Map?)?['url'] as String? ?? 'https://open-meteo.com/',
      current = m['current'] is Map ? WeatherNow((m['current'] as Map).cast<String, dynamic>()) : null,
      hourly = [
        for (final h in (m['hourly'] as List? ?? const []))
          if (h is Map && h['timeUtc'] is String) WeatherHour(h.cast<String, dynamic>()),
      ],
      daily = [
        for (final d in (m['daily'] as List? ?? const []))
          if (d is Map && d['dateLocal'] is String) WeatherDay(d.cast<String, dynamic>()),
      ];
  final String timezone;

  /// Độ lệch giờ của ĐIỂM DỰ BÁO — mọi giờ hiển thị theo độ lệch này, không theo múi giờ của máy.
  final Duration utcOffset;
  final DateTime fetchedAt;
  final bool isStale;
  final String sourceName, sourceUrl;
  final WeatherNow? current;
  final List<WeatherHour> hourly;
  final List<WeatherDay> daily;

  /// Giờ "đồng hồ treo tường" tại điểm dự báo (đọc .hour / .minute / .day của kết quả; kết quả là DateTime UTC giả).
  DateTime local(DateTime utc) => utc.toUtc().add(utcOffset);

  WeatherDay? get today => daily.firstOrNull;
}

// ───────────────────────── Lựa chọn của người dùng (theo tài khoản, chỉ trên máy) ─────────────────────────

enum WeatherMode { none, gps, manual }

/// Phiên bản nội dung thông báo đồng ý. Đổi mục đích / bên nhận / thời hạn lưu → tăng số để hỏi lại trước khi gửi vị trí.
const weatherConsentVersion = 1;

/// Nội dung đồng ý (giữ khớp với docs/WEATHER.md và chính sách quyền riêng tư).
const weatherConsentText =
    'LinTin sẽ gửi vị trí gần đúng qua máy chủ LinTin đến Open-Meteo để xem dự báo khi bạn mở mục Thời tiết hoặc thẻ thời tiết trên '
    'Trang chủ. Open-Meteo có thể lưu tọa độ trong nhật ký kỹ thuật đến 90 ngày. Bạn có thể đổi sang chọn địa điểm bất cứ lúc nào.';

/// Lựa chọn: chế độ, mã địa điểm chọn tay, phiên bản thông báo đã đồng ý. KHÔNG lưu tọa độ GPS.
class WeatherPrefs {
  const WeatherPrefs({this.mode = WeatherMode.none, this.placeCode, this.consentVersion = 0});
  final WeatherMode mode;
  final String? placeCode;
  final int consentVersion;

  bool get consented => consentVersion >= weatherConsentVersion;

  static String keyOf(String userId) => 'weather.prefs.$userId';

  factory WeatherPrefs.load(LocalStore store, String? userId) {
    if (userId == null) return const WeatherPrefs();
    try {
      final m = jsonDecode(store.meta(keyOf(userId)) ?? '{}') as Map<String, dynamic>;
      final mode = WeatherMode.values.where((x) => x.name == m['mode']).firstOrNull ?? WeatherMode.none;
      return WeatherPrefs(mode: mode, placeCode: m['place'] as String?, consentVersion: m['consent'] is int ? m['consent'] as int : 0);
    } catch (_) {
      return const WeatherPrefs();
    }
  }

  void save(LocalStore store, String userId) => store.setMeta(keyOf(userId), jsonEncode({'mode': mode.name, 'place': placeCode, 'consent': consentVersion}));
}

// ───────────────────────── Lấy vị trí (tách ra để kiểm thử) ─────────────────────────

/// Kết quả xin / kiểm tra quyền, rút gọn từ geolocator.
enum WeatherPermission { granted, denied, deniedForever }

/// Định vị một lần cho thời tiết. Không theo dõi liên tục, không định vị nền.
abstract class WeatherLocator {
  Future<bool> serviceEnabled();

  /// Chỉ kiểm tra — KHÔNG hiện hộp thoại.
  Future<WeatherPermission> check();

  /// Hiện hộp thoại quyền "khi dùng ứng dụng" của hệ điều hành (chỉ gọi sau khi người dùng đã đồng ý và bấm).
  Future<WeatherPermission> request();

  /// Một mẫu vị trí, chấp nhận vị trí gần đúng.
  Future<({double lat, double lon})> current(Duration timeout);
  Future<void> openAppSettings();
  Future<void> openLocationSettings();
}

class GeoWeatherLocator implements WeatherLocator {
  static WeatherPermission _map(LocationPermission p) => switch (p) {
    LocationPermission.always || LocationPermission.whileInUse => WeatherPermission.granted,
    LocationPermission.deniedForever => WeatherPermission.deniedForever,
    _ => WeatherPermission.denied,
  };

  @override
  Future<bool> serviceEnabled() => Geolocator.isLocationServiceEnabled();
  @override
  Future<WeatherPermission> check() async => _map(await Geolocator.checkPermission());
  @override
  Future<WeatherPermission> request() async => _map(await Geolocator.requestPermission());
  @override
  Future<({double lat, double lon})> current(Duration timeout) async {
    // Độ chính xác thấp (cỡ km): đủ cho dự báo, nhanh, dùng được khi người dùng chỉ cấp vị trí gần đúng.
    final p = await Geolocator.getCurrentPosition(
      locationSettings: LocationSettings(accuracy: LocationAccuracy.low, timeLimit: timeout),
    );
    return (lat: p.latitude, lon: p.longitude);
  }

  @override
  Future<void> openAppSettings() => Geolocator.openAppSettings();
  @override
  Future<void> openLocationSettings() => Geolocator.openLocationSettings();
}

/// Làm tròn 2 chữ số thập phân NGAY TRÊN MÁY trước khi gửi (≈1 km). -0 → 0.
double weatherRound(double v) => double.parse(v.toStringAsFixed(2)) + 0.0;

// ───────────────────────── Kho dùng chung (thẻ Trang chủ + màn chi tiết) ─────────────────────────

/// Trạng thái cần người dùng xử lý / lỗi hiển thị.
enum WeatherIssue { none, needConsent, gpsOff, denied, deniedForever, locateFailed, offline, unavailable, disabled, oldServer, rateLimited, error }

/// Nơi đang xem: chọn tay hoặc ô GPS đã làm tròn.
class WeatherSpot {
  const WeatherSpot({required this.lat, required this.lon, required this.label, this.place, this.gps = false, this.sampledAt});
  final double lat, lon;
  final String label;

  /// Chọn tay: tỉnh trong danh mục (dự báo cho điểm đại diện [WeatherPlace.center]).
  final WeatherPlace? place;
  final bool gps;
  final DateTime? sampledAt;

  String get key => '${gps ? 'g' : 'm'}:${lat.toStringAsFixed(2)},${lon.toStringAsFixed(2)}';
}

/// Thời tiết của một tài khoản (provider tạo kho mới khi đổi tài khoản → không lẫn dữ liệu).
/// - Không tự gọi GPS hay mạng: chỉ khi màn chi tiết / thẻ Trang chủ đang hiện gọi [ensure], hoặc người dùng bấm.
/// - GPS: chỉ sau khi đồng ý đúng phiên bản thông báo; [ensure] không bao giờ hiện hộp thoại quyền.
/// - Kết quả trả về muộn của nơi cũ (đổi A → B, đổi chế độ, huỷ đồng ý) bị bỏ qua nhờ số thứ tự yêu cầu.
/// - Dự báo chỉ giữ trong RAM; không ghi tọa độ GPS vào Hive / nhật ký.
class WeatherStore extends ChangeNotifier with WidgetsBindingObserver {
  WeatherStore(this._api, this._store, {required this.userId, WeatherLocator? locator, DateTime Function()? clock, bool observeLifecycle = true})
    : _locator = locator ?? GeoWeatherLocator(),
      _clock = clock ?? DateTime.now,
      _observe = observeLifecycle {
    prefs = WeatherPrefs.load(_store, userId);
    if (prefs.mode == WeatherMode.manual) _spot = _manualSpot(prefs.placeCode);
    if (_observe) WidgetsBinding.instance.addObserver(this);
  }

  final ApiClient _api;
  final LocalStore _store;
  final String? userId;
  final WeatherLocator _locator;
  final DateTime Function() _clock;
  final bool _observe;

  /// Dự báo được coi là mới trong khoảng này (máy chủ cũng cache 15 phút theo ô).
  static const fresh = Duration(minutes: 15);

  /// Mẫu GPS cũ hơn khoảng này → lấy lại khi mở màn.
  static const sampleMaxAge = Duration(minutes: 15);
  static const locateTimeout = Duration(seconds: 8);

  late WeatherPrefs prefs;
  WeatherSpot? _spot;
  WeatherForecast? _forecast;
  String? _forecastKey;
  DateTime? _receivedAt;
  WeatherIssue issue = WeatherIssue.none;
  bool locating = false;
  bool loading = false;
  int _seq = 0;
  bool _disposed = false;

  /// Số yêu cầu dự báo đã gửi (kiểm thử).
  int requests = 0;

  WeatherSpot? get spot => _spot;

  /// Dự báo của ĐÚNG nơi đang xem (không bao giờ trả dữ liệu của nơi khác).
  WeatherForecast? get forecast => _spot != null && _forecastKey == _spot!.key ? _forecast : null;
  bool get busy => locating || loading;
  bool get needsSetup => userId != null && prefs.mode == WeatherMode.none;

  WeatherSpot? _manualSpot(String? code) {
    final p = weatherPlaceByCode(code);
    return p == null ? null : WeatherSpot(lat: p.lat, lon: p.lon, label: p.name, place: p);
  }

  void _notify() {
    if (!_disposed) notifyListeners();
  }

  void _savePrefs(WeatherPrefs p) {
    prefs = p;
    if (userId != null) p.save(_store, userId!);
  }

  /// Gọi khi màn / thẻ hiện (sau khung hình đầu), khi quay lại app, khi kéo làm mới ([force]).
  /// Không có lựa chọn → không làm gì. GPS chưa đồng ý → báo cần đồng ý, không đụng tới vị trí.
  Future<void> ensure({bool force = false}) async {
    if (_disposed || userId == null) return;
    switch (prefs.mode) {
      case WeatherMode.none:
        return;
      case WeatherMode.manual:
        final s = _spot ?? _manualSpot(prefs.placeCode);
        if (s == null) {
          _savePrefs(WeatherPrefs(consentVersion: prefs.consentVersion));
          _notify();
          return;
        }
        _spot = s;
        if (force || _isStale(s)) await _fetch(s);
      case WeatherMode.gps:
        if (!prefs.consented) {
          _dropGps(WeatherIssue.needConsent);
          return;
        }
        await _locateAndFetch(ask: false, force: force);
    }
  }

  bool _isStale(WeatherSpot s) => _forecastKey != s.key || _receivedAt == null || _clock().difference(_receivedAt!) >= fresh;

  /// Người dùng vừa bấm "Đồng ý và dùng vị trí": lưu đồng ý + chế độ, rồi mới kiểm tra dịch vụ / xin quyền (một lần).
  Future<void> useGps() async {
    if (_disposed || userId == null) return;
    _savePrefs(WeatherPrefs(mode: WeatherMode.gps, placeCode: prefs.placeCode, consentVersion: weatherConsentVersion));
    if (_spot?.gps != true) _spot = null;
    issue = WeatherIssue.none;
    _notify();
    await _locateAndFetch(ask: true, force: true);
  }

  /// Chọn tỉnh / thành: không cần quyền vị trí, không tự quay lại GPS khi mở lại.
  Future<void> chooseManual(String code) async {
    final s = _manualSpot(code);
    if (_disposed || userId == null || s == null) return;
    _seq++; // bỏ mọi kết quả đang chờ của nơi cũ
    locating = false;
    _savePrefs(WeatherPrefs(mode: WeatherMode.manual, placeCode: code, consentVersion: prefs.consentVersion));
    _spot = s;
    issue = WeatherIssue.none;
    _notify();
    await _fetch(s);
  }

  /// Ngừng dùng vị trí (thu hồi đồng ý): ngừng GPS, bỏ kết quả đến muộn, xoá mẫu vị trí + dự báo theo GPS trong RAM.
  /// Chuyển về địa điểm chọn tay gần nhất nếu có, không thì về màn chọn. Không đụng quyền / dữ liệu của giao dịch, lịch trình.
  Future<void> stopUsingLocation() async {
    if (_disposed || userId == null) return;
    final manual = _manualSpot(prefs.placeCode);
    _savePrefs(WeatherPrefs(mode: manual == null ? WeatherMode.none : WeatherMode.manual, placeCode: prefs.placeCode));
    _dropGps(WeatherIssue.none);
    if (manual != null) {
      _spot = manual;
      await _fetch(manual);
    }
  }

  void _dropGps(WeatherIssue why) {
    _seq++;
    locating = false;
    loading = false;
    if (_spot?.gps == true || prefs.mode != WeatherMode.manual) _spot = null;
    if (_forecastKey?.startsWith('g:') ?? false) {
      _forecast = null;
      _forecastKey = null;
      _receivedAt = null;
    }
    issue = why;
    _notify();
  }

  Future<void> openAppSettings() => _locator.openAppSettings();
  Future<void> openLocationSettings() => _locator.openLocationSettings();

  Future<void> _locateAndFetch({required bool ask, required bool force}) async {
    final seq = ++_seq;
    bool current() => !_disposed && seq == _seq && prefs.mode == WeatherMode.gps && prefs.consented;
    try {
      if (!await _locator.serviceEnabled()) {
        if (current()) _dropGps(WeatherIssue.gpsOff);
        return;
      }
      var perm = await _locator.check();
      if (!current()) return;
      if (perm == WeatherPermission.denied && ask) perm = await _locator.request();
      if (!current()) return;
      if (perm != WeatherPermission.granted) {
        // Quyền bị thu hồi / từ chối: ngừng dùng GPS, xoá mẫu + dự báo theo GPS; giữ chế độ người dùng đã chọn.
        _dropGps(perm == WeatherPermission.deniedForever ? WeatherIssue.deniedForever : WeatherIssue.denied);
        return;
      }
      var s = _spot;
      final sampleOld = s == null || !s.gps || s.sampledAt == null || _clock().difference(s.sampledAt!) >= sampleMaxAge;
      if (force || sampleOld) {
        locating = true;
        issue = WeatherIssue.none;
        _notify();
        final pos = await _locator.current(locateTimeout).timeout(locateTimeout + const Duration(seconds: 1));
        if (!current()) return;
        locating = false;
        final lat = weatherRound(pos.lat), lon = weatherRound(pos.lon);
        final near = nearestWeatherPlace(lat, lon);
        s = WeatherSpot(lat: lat, lon: lon, label: near == null ? 'Khu vực hiện tại' : 'Gần ${near.center}', gps: true, sampledAt: _clock());
        // Ô mới khác ô cũ → đổi ngay (dự báo cũ không còn hiện vì khác khoá).
        _spot = s;
        _notify();
      }
      if (force || _isStale(s)) await _fetch(s, seq: seq);
    } catch (_) {
      if (!current()) return;
      locating = false;
      issue = WeatherIssue.locateFailed;
      _notify();
    }
  }

  Future<void> _fetch(WeatherSpot s, {int? seq}) async {
    final my = seq ?? ++_seq;
    loading = true;
    _notify();
    try {
      requests++;
      final data = await _api.post<Map<String, dynamic>>('/weather/forecast', {'latitude': s.lat, 'longitude': s.lon});
      if (_disposed || my != _seq || _spot?.key != s.key) return;
      _forecast = WeatherForecast(data);
      WidgetRuntimeCache.weather = _forecast;
      WidgetRuntimeCache.weatherLabel = s.label;
      _forecastKey = s.key;
      _receivedAt = _clock();
      issue = WeatherIssue.none;
    } on ApiException catch (e) {
      if (_disposed || my != _seq) return;
      issue = switch (e) {
        _ when e.offline => WeatherIssue.offline,
        _ when e.code == 'WEATHER_DISABLED' => WeatherIssue.disabled,
        _ when e.status == 404 => WeatherIssue.oldServer,
        _ when e.status == 429 => WeatherIssue.rateLimited,
        _ when e.status == 503 || (e.status ?? 0) >= 500 => WeatherIssue.unavailable,
        _ => WeatherIssue.error,
      };
    } catch (_) {
      if (_disposed || my != _seq) return;
      issue = WeatherIssue.error;
    } finally {
      if (!_disposed && my == _seq) {
        loading = false;
        _notify();
      }
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    // Quay lại app khi đang có màn / thẻ thời tiết: kiểm tra lại quyền + độ mới (không hỏi quyền).
    if (state == AppLifecycleState.resumed && hasListeners) unawaited(ensure());
  }

  @override
  void dispose() {
    _disposed = true;
    _seq++;
    if (_observe) WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }
}
