// Map V6 — chia sẻ vị trí trực tiếp có thời hạn (15 phút / 1 giờ / 8 giờ).
//
// Người chia sẻ ([LiveShareController]): mặc định tắt; chỉ bắt đầu khi người dùng chọn người nhận, độ chính xác, thời hạn và xác nhận.
// Chỉ lấy vị trí trong lúc phiên còn chạy; dừng ngay khi bấm Dừng, hết hạn (đồng hồ máy + hạn của máy chủ), máy chủ báo kết thúc
// (thu hồi / rời phòng / đăng xuất ở máy khác), đăng xuất, đổi tài khoản. Không bao giờ xếp hàng toạ độ: mất mạng → bỏ điểm đó
// (điểm sau sẽ là điểm mới nhất). Bấm Dừng lúc mất mạng → ngừng lấy vị trí ngay, ghi nhớ yêu cầu dừng và gửi lại khi có mạng.
// Chạy nền (tuỳ chọn từng phiên, mặc định tắt): Android dùng foreground service loại location của geolocator (thông báo cố định),
// iOS bật allowsBackgroundLocationUpdates + chỉ báo xanh — CHỈ trong phiên; không xin quyền "Luôn cho phép".
//
// Người nhận ([LiveSharesStore]): chỉ giữ trong RAM (không ghi Hive), dọn khi kết nối lại / đổi tài khoản / rời phòng / chặn;
// đọc lại qua API (máy chủ kiểm quyền + hạn cuối) nên không hiện lại vị trí đã mất quyền hoặc đã hết hạn.
import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart' show AppLifecycleState, WidgetsBinding, WidgetsBindingObserver;
import 'package:geolocator/geolocator.dart';

import '../api.dart';
import '../local_store.dart' show LocalStore, newId;
import '../realtime.dart';
import '../session.dart';
import 'shared_places.dart' show PlacePrecision;

// ───────────────────────────── Mô hình (khớp DTO máy chủ)

/// Lý do tạm dừng app báo — khớp enum máy chủ.
abstract final class LivePause {
  static const background = 1, gpsOff = 2, permission = 3, noSignal = 4;

  static String label(int? r) => switch (r) {
    background => 'đã thoát ứng dụng',
    gpsOff => 'GPS đang tắt',
    permission => 'không có quyền vị trí',
    _ => 'mất tín hiệu',
  };
}

/// Cấu hình máy chủ (công tắc tắt từ xa, cho phép chạy nền, các thời hạn).
class LiveShareConfig {
  const LiveShareConfig({
    this.enabled = true,
    this.backgroundAllowed = true,
    this.durations = const [15, 60, 480],
    this.minIntervalSeconds = 15,
    this.staleAfterSeconds = 120,
    this.pausedAfterSeconds = 300,
  });

  factory LiveShareConfig.fromJson(Map<String, dynamic> m) => LiveShareConfig(
    enabled: m['enabled'] != false,
    backgroundAllowed: m['backgroundAllowed'] == true,
    durations: [
      for (final d in (m['durationsMinutes'] as List?) ?? const [15, 60, 480]) (d as num).toInt(),
    ],
    minIntervalSeconds: (m['minIntervalSeconds'] as num?)?.toInt() ?? 15,
    staleAfterSeconds: (m['staleAfterSeconds'] as num?)?.toInt() ?? 120,
    pausedAfterSeconds: (m['pausedAfterSeconds'] as num?)?.toInt() ?? 300,
  );

  final bool enabled, backgroundAllowed;
  final List<int> durations;
  final int minIntervalSeconds, staleAfterSeconds, pausedAfterSeconds;
}

String liveDurationLabel(int minutes) => minutes % 60 == 0 ? '${minutes ~/ 60} giờ' : '$minutes phút';

String _hm(DateTime d) => '${d.hour.toString().padLeft(2, '0')}:${d.minute.toString().padLeft(2, '0')}';

/// Thời gian còn lại dạng ngắn: "còn 14 phút", "còn 7 giờ 59 phút", "còn dưới 1 phút".
String liveRemainingLabel(Duration left) {
  if (left <= Duration.zero) return 'đã hết hạn';
  final m = (left.inSeconds / 60).ceil();
  if (m <= 1 && left.inSeconds < 60) return 'còn dưới 1 phút';
  if (m < 60) return 'còn $m phút';
  final h = m ~/ 60, r = m % 60;
  return r == 0 ? 'còn $h giờ' : 'còn $h giờ $r phút';
}

/// Một phiên như người xem hiện tại thấy (máy chủ đã lọc theo quyền).
class LiveShare {
  LiveShare(this.m, {DateTime? receivedAt}) : receivedAt = receivedAt ?? DateTime.now();
  final Map<String, dynamic> m;

  /// Giờ máy lúc nhận — cùng `serverNow` để bù lệch đồng hồ.
  final DateTime receivedAt;

  static LiveShare? tryParse(Object? o, {DateTime? receivedAt}) =>
      o is Map && o['id'] is String ? LiveShare(o.cast<String, dynamic>(), receivedAt: receivedAt) : null;

  static DateTime? _t(Object? v) => v is String ? DateTime.tryParse(v)?.toUtc() : null;

  String get id => m['id'] as String;
  Map<String, dynamic> get owner => ((m['owner'] as Map?) ?? const {}).cast<String, dynamic>();
  String get ownerId => owner['id'] as String? ?? '';
  String get ownerName => owner['displayName'] as String? ?? '';
  String? get conversationId => m['conversationId'] as String?;
  int get precision => (m['precision'] as num?)?.toInt() ?? PlacePrecision.exact;
  bool get approximate => precision == PlacePrecision.approximate;
  int get durationMinutes => (m['durationMinutes'] as num?)?.toInt() ?? 0;
  bool get background => m['background'] == true;
  DateTime get expiresAt => _t(m['expiresAt']) ?? DateTime.utc(2000);
  double? get lat => (m['latitude'] as num?)?.toDouble();
  double? get lng => (m['longitude'] as num?)?.toDouble();
  bool get hasPoint => lat != null && lng != null;
  double? get accuracy => (m['accuracyMeters'] as num?)?.toDouble();
  DateTime? get pointAt => _t(m['pointAt']);
  DateTime? get pausedAt => _t(m['pausedAt']);
  int? get pauseReason => (m['pauseReason'] as num?)?.toInt();
  List<String> get recipientIds => [for (final x in (m['recipientIds'] as List?) ?? const []) x as String];

  /// Lệch đồng hồ máy chủ − máy (lúc nhận).
  Duration get skew {
    final s = _t(m['serverNow']);
    return s == null ? Duration.zero : s.difference(receivedAt.toUtc());
  }

  /// "Bây giờ" theo đồng hồ máy chủ.
  DateTime serverNow(DateTime localNow) => localNow.toUtc().add(skew);

  /// Hạn cuối quy về giờ máy (để đếm ngược / tự dừng không lệ thuộc giờ máy sai).
  DateTime expiresLocal() => expiresAt.subtract(skew).toLocal();
}

/// Trạng thái người nhận thấy.
enum LiveViewerState { waiting, live, stale, paused, ended }

/// Trạng thái + câu hiển thị cho người nhận. Hết hạn (theo đồng hồ máy chủ suy ra) → ended dù chưa nhận sự kiện (app offline).
({LiveViewerState state, String label}) liveViewerStatus(LiveShare s, DateTime localNow, {int pausedAfterSeconds = 300}) {
  final now = s.serverNow(localNow);
  if (!now.isBefore(s.expiresAt)) return (state: LiveViewerState.ended, label: 'Đã kết thúc');
  final at = s.pointAt;
  final last = at == null ? null : _hm(at.toLocal());
  if (s.pausedAt != null) {
    return (state: LiveViewerState.paused, label: 'Tạm dừng (${LivePause.label(s.pauseReason)})${last == null ? '' : ' · Cập nhật lần cuối $last'}');
  }
  if (at == null) return (state: LiveViewerState.waiting, label: 'Đang chờ vị trí đầu tiên');
  final age = now.difference(at);
  if (age.inSeconds >= pausedAfterSeconds) {
    return (state: LiveViewerState.stale, label: 'Tạm dừng · Cập nhật lần cuối $last (${age.inMinutes} phút trước)');
  }
  return (state: LiveViewerState.live, label: 'Cập nhật lần cuối $last');
}

// ───────────────────────────── Nguồn vị trí (tách ra để test, không cần máy thật)

/// Một lần đo vị trí.
class LiveFix {
  const LiveFix(this.lat, this.lng, {this.accuracy, required this.at});
  final double lat, lng;
  final double? accuracy;
  final DateTime at;
}

/// Nguồn vị trí — bản thật bọc geolocator; test dùng bản giả.
abstract class LiveLocationSource {
  Future<bool> serviceEnabled();
  Future<LocationPermission> checkPermission();
  Future<LocationPermission> requestPermission();
  Stream<LiveFix> watch(LocationSettings settings);
  Future<LiveFix?> current(LocationSettings settings);
}

class GeolocatorLiveSource implements LiveLocationSource {
  const GeolocatorLiveSource();
  static LiveFix _fix(Position p) => LiveFix(p.latitude, p.longitude, accuracy: p.accuracy, at: p.timestamp);
  @override
  Future<bool> serviceEnabled() => Geolocator.isLocationServiceEnabled();
  @override
  Future<LocationPermission> checkPermission() => Geolocator.checkPermission();
  @override
  Future<LocationPermission> requestPermission() => Geolocator.requestPermission();
  @override
  Stream<LiveFix> watch(LocationSettings settings) => Geolocator.getPositionStream(locationSettings: settings).map(_fix);
  @override
  Future<LiveFix?> current(LocationSettings settings) async => _fix(await Geolocator.getCurrentPosition(locationSettings: settings));
}

/// Nền tảng chạy (tách để test settings builder).
enum LivePlatform { android, ios, web, other }

LivePlatform currentLivePlatform() {
  if (kIsWeb) return LivePlatform.web;
  return switch (defaultTargetPlatform) {
    TargetPlatform.android => LivePlatform.android,
    TargetPlatform.iOS => LivePlatform.ios,
    _ => LivePlatform.other,
  };
}

/// Nền tảng có chạy nền được không (web / desktop: không).
bool liveBackgroundSupported(LivePlatform p) => p == LivePlatform.android || p == LivePlatform.ios;

/// Thiết lập geolocator cho một phiên. Tiết kiệm pin: lọc 50 m (gần đúng 500 m), khoảng tối thiểu 15 giây (gần đúng 60 giây),
/// gần đúng dùng độ chính xác thấp. [background] = true:
///  - Android: foreground service loại location (thông báo cố định "LinTin đang chia sẻ vị trí · đến HH:mm");
///  - iOS: allowBackgroundLocationUpdates + showBackgroundLocationIndicator, không tự tạm dừng.
/// [background] = false: Android không có thông báo / service; iOS TẮT allowBackgroundLocationUpdates (mặc định của plugin là bật).
LocationSettings buildLiveLocationSettings({
  required LivePlatform platform,
  required bool background,
  required bool approximate,
  required DateTime endsAtLocal,
}) {
  final accuracy = approximate ? LocationAccuracy.low : LocationAccuracy.high;
  final distance = approximate ? 500 : 50;
  final bg = background && liveBackgroundSupported(platform);
  switch (platform) {
    case LivePlatform.android:
      return AndroidSettings(
        accuracy: accuracy,
        distanceFilter: distance,
        intervalDuration: Duration(seconds: approximate ? 60 : 15),
        foregroundNotificationConfig: bg
            ? ForegroundNotificationConfig(
                notificationTitle: 'LinTin đang chia sẻ vị trí',
                notificationText: 'Đến ${_hm(endsAtLocal)} · mở LinTin để dừng',
                notificationChannelName: 'Chia sẻ vị trí trực tiếp',
                setOngoing: true,
              )
            : null,
      );
    case LivePlatform.ios:
      return AppleSettings(
        accuracy: accuracy,
        distanceFilter: distance,
        activityType: ActivityType.other,
        pauseLocationUpdatesAutomatically: !bg,
        allowBackgroundLocationUpdates: bg,
        showBackgroundLocationIndicator: bg,
      );
    case LivePlatform.web:
    case LivePlatform.other:
      return LocationSettings(accuracy: accuracy, distanceFilter: distance);
  }
}

// ───────────────────────────── Người chia sẻ

enum LiveSendState { idle, sharing, stopping, ended }

/// Vấn đề hiện tại của phiên đang chia sẻ (hiện rõ cho người chia sẻ).
enum LiveSendIssue { none, gpsOff, permissionDenied, offline, backgroundUnavailable, inBackground }

/// Điều khiển phiên chia sẻ của chính mình. Một phiên / lúc (máy chủ cũng chỉ giữ một: bắt đầu phiên mới thay phiên cũ).
class LiveShareController extends ChangeNotifier with WidgetsBindingObserver {
  LiveShareController(
    this._api,
    this._session,
    this._realtime,
    this._store, {
    LiveLocationSource? source,
    DateTime Function()? clock,
    LivePlatform? platform,
    bool observeLifecycle = true,
    this.autoTimers = true,
  }) : _source = source ?? const GeolocatorLiveSource(),
       _clock = clock ?? DateTime.now,
       platform = platform ?? currentLivePlatform() {
    _user = _session.isLoggedIn ? _session.userId : null;
    _epoch = _realtime.connectionEpoch;
    _session.addListener(_onSession);
    _session.beforeSignOut.add(_beforeSignOut);
    _realtime.addListener(_onRealtime);
    _sub = _realtime.events.listen(onEvent);
    if (observeLifecycle) {
      WidgetsBinding.instance.addObserver(this);
      _observing = true;
    }
    _restore();
  }

  final ApiClient _api;
  final Session _session;
  final Realtime _realtime;
  final LocalStore _store;
  final LiveLocationSource _source;
  final DateTime Function() _clock;
  final LivePlatform platform;

  /// Tự chạy nhịp kiểm tra 5 giây (test tắt và gọi [tick] tay với đồng hồ giả).
  final bool autoTimers;
  bool _observing = false;
  StreamSubscription<RtEvent>? _sub;
  String? _user;
  int _epoch = 0;

  LiveSendState state = LiveSendState.idle;
  LiveSendIssue issue = LiveSendIssue.none;

  /// Phiên đang chạy (bản của người chia sẻ).
  LiveShare? active;

  /// Câu kết thúc gần nhất (hết hạn, máy chủ dừng…) — hiện một lần trên thanh trạng thái.
  String? endedNote;

  /// Người dùng chọn chạy nền và nền tảng hỗ trợ; [backgroundActive] = đang thật sự chạy nền (false khi đã hạ về foreground).
  bool backgroundWanted = false;
  bool backgroundActive = false;

  /// Mã phiên đang chờ gửi yêu cầu dừng (bấm Dừng lúc mất mạng). Lưu trên máy để gửi lại cả sau khi mở lại app.
  String? pendingStopId;

  LiveShareConfig config = const LiveShareConfig();
  DateTime? lastSentAt;
  DateTime? lastFixAt;
  int _seq = 0;
  StreamSubscription<LiveFix>? _fixes;
  Timer? _tick;
  LiveFix? _waiting;
  Timer? _waitTimer;
  bool _sending = false;
  bool _inForeground = true;

  /// Số lần đã gửi điểm (test / chẩn đoán).
  @visibleForTesting
  int sentCount = 0;

  bool get isSharing => state == LiveSendState.sharing;
  bool get collecting => _fixes != null;

  DateTime? get expiresLocal => active?.expiresLocal();
  Duration get remaining {
    final e = expiresLocal;
    return e == null ? Duration.zero : e.difference(_clock());
  }

  String _metaKey(String what) => 'live.$what.v1.${_user ?? 'guest'}';

  @override
  void dispose() {
    _session.removeListener(_onSession);
    _session.beforeSignOut.remove(_beforeSignOut);
    _realtime.removeListener(_onRealtime);
    _sub?.cancel();
    if (_observing) WidgetsBinding.instance.removeObserver(this);
    _stopCollecting();
    _tick?.cancel();
    super.dispose();
  }

  // ───── Khởi động lại app: phiên còn mở từ lần trước KHÔNG tự chạy lại — gửi yêu cầu dừng (an toàn riêng tư).
  void _restore() {
    if (_user == null) return;
    pendingStopId = _store.meta(_metaKey('pendingStop'));
    final left = _store.meta(_metaKey('active'));
    if (left != null && pendingStopId == null) {
      pendingStopId = left;
      _store.setMeta(_metaKey('pendingStop'), left);
      endedNote = 'Phiên chia sẻ vị trí còn mở từ lần trước đã được dừng.';
    }
    _store.setMeta(_metaKey('active'), null);
    if (pendingStopId != null) {
      state = LiveSendState.stopping;
      _ensureTick();
      unawaited(flushPendingStop());
    }
  }

  void _onSession() {
    final u = _session.isLoggedIn ? _session.userId : null;
    if (u == _user) return;
    // Đổi tài khoản / đăng xuất: dừng lấy vị trí NGAY (máy chủ cũng dừng phiên khi đăng xuất).
    _stopCollecting();
    active = null;
    state = LiveSendState.idle;
    issue = LiveSendIssue.none;
    pendingStopId = null;
    endedNote = null;
    _user = u;
    _restore();
    notifyListeners();
  }

  Future<void> _beforeSignOut() async {
    final a = active;
    _stopCollecting();
    if (a != null) {
      try {
        await _api.post('/live-shares/${a.id}/stop');
      } catch (_) {
        // Máy chủ cũng dừng mọi phiên khi nhận /auth/logout; còn sót thì tự hết hạn theo UTC.
      }
    }
    _store.setMeta(_metaKey('active'), null);
    _store.setMeta(_metaKey('pendingStop'), null);
    active = null;
    state = LiveSendState.idle;
  }

  void _onRealtime() {
    final e = _realtime.connectionEpoch;
    if (e == _epoch) return;
    _epoch = e;
    unawaited(flushPendingStop());
    final a = active;
    if (a != null && state == LiveSendState.sharing) unawaited(_verifyStillLive(a.id));
  }

  /// Kết nối lại: có thể đã lỡ LiveShareEnded (thu hồi ở máy khác, rời phòng…) → hỏi lại máy chủ.
  Future<void> _verifyStillLive(String id) async {
    try {
      final mine = await _api.get<List<dynamic>>('/live-shares/mine');
      if (active?.id == id && !mine.any((x) => x is Map && x['id'] == id)) _endedByServer('Phiên chia sẻ đã kết thúc.');
    } catch (_) {}
  }

  @visibleForTesting
  void onEvent(RtEvent e) {
    if (e.method != 'LiveShareEnded') return;
    final id = e.data['id'];
    if (id != null && id == active?.id) {
      final reason = (e.data['reason'] as num?)?.toInt();
      _endedByServer(switch (reason) {
        2 => 'Đã hết thời gian chia sẻ vị trí.',
        3 => 'Phiên này đã được thay bằng phiên mới.',
        4 => 'Bạn không còn ở cuộc trò chuyện này — đã dừng chia sẻ.',
        5 => 'Đã dừng do đăng xuất.',
        7 => 'Chia sẻ vị trí trực tiếp đang tạm tắt.',
        _ => 'Đã dừng chia sẻ vị trí.',
      });
    }
  }

  // ───── Cấu hình + bắt đầu

  Future<LiveShareConfig> loadConfig() async {
    config = LiveShareConfig.fromJson(await _api.get<Map<String, dynamic>>('/live-shares/config'));
    return config;
  }

  /// Kiểm tra GPS + quyền (xin quyền "khi dùng ứng dụng" nếu chưa hỏi). Trả về câu lỗi hoặc null.
  Future<String?> checkLocationReady() async {
    try {
      if (!await _source.serviceEnabled()) return 'GPS / dịch vụ vị trí đang tắt. Hãy bật lên rồi thử lại.';
      var perm = await _source.checkPermission();
      if (perm == LocationPermission.denied) perm = await _source.requestPermission();
      if (perm == LocationPermission.deniedForever) return 'Quyền vị trí đang bị chặn. Mở Cài đặt của máy để cho phép LinTin dùng vị trí.';
      if (perm != LocationPermission.whileInUse && perm != LocationPermission.always) return 'Chưa được cấp quyền vị trí.';
      return null;
    } catch (_) {
      return 'Không kiểm tra được quyền vị trí trên thiết bị này.';
    }
  }

  /// Bắt đầu phiên (người dùng đã xác nhận). Trả về câu lỗi hoặc null khi đã bắt đầu.
  /// Kiểm GPS / quyền TRƯỚC khi tạo phiên trên máy chủ — bị từ chối thì không tạo gì.
  Future<String?> start({
    String? conversationId,
    List<String> recipientIds = const [],
    required int precision,
    required int minutes,
    bool background = false,
  }) async {
    final issueText = await checkLocationReady();
    if (issueText != null) return issueText;
    final wantBg = background && config.backgroundAllowed && liveBackgroundSupported(platform);
    final Map<String, dynamic> r;
    try {
      r = await _api.post<Map<String, dynamic>>('/live-shares', {
        'id': newId(),
        'conversationId': ?conversationId,
        if (conversationId == null) 'recipientIds': recipientIds,
        'precision': precision,
        'durationMinutes': minutes,
        'background': wantBg,
      });
    } on ApiException catch (e) {
      return e.offline ? 'Cần có mạng để bắt đầu chia sẻ vị trí.' : e.message;
    }
    _stopCollecting();
    active = LiveShare(r, receivedAt: _clock());
    _seq = 0;
    lastSentAt = null;
    lastFixAt = null;
    endedNote = null;
    issue = LiveSendIssue.none;
    backgroundWanted = wantBg;
    state = LiveSendState.sharing;
    _store.setMeta(_metaKey('active'), active!.id);
    _startCollecting();
    _ensureTick();
    notifyListeners();
    unawaited(_sendCurrent());
    return null;
  }

  // ───── Lấy vị trí

  LocationSettings _settings({required bool background}) =>
      buildLiveLocationSettings(platform: platform, background: background, approximate: active?.approximate ?? false, endsAtLocal: expiresLocal ?? _clock());

  void _startCollecting() {
    if (active == null || _fixes != null) return;
    final bg = backgroundWanted && liveBackgroundSupported(platform);
    backgroundActive = bg;
    _fixes = _source.watch(_settings(background: bg)).listen(_onFix, onError: _onFixError);
  }

  void _stopCollecting() {
    _fixes?.cancel();
    _fixes = null;
    _waitTimer?.cancel();
    _waitTimer = null;
    _waiting = null;
    backgroundActive = false;
  }

  void _onFixError(Object e) {
    if (active == null) return;
    _fixes?.cancel();
    _fixes = null;
    if (e is LocationServiceDisabledException) {
      _setIssue(LiveSendIssue.gpsOff, pause: LivePause.gpsOff);
    } else if (e is PermissionDeniedException) {
      _setIssue(LiveSendIssue.permissionDenied, pause: LivePause.permission);
    } else if (backgroundActive) {
      // Không chạy được foreground service / cập nhật nền (bị hệ thống chặn) → hạ về chỉ cập nhật khi mở app.
      backgroundWanted = false;
      issue = LiveSendIssue.backgroundUnavailable;
      notifyListeners();
      if (_inForeground) _startCollecting();
    } else {
      _setIssue(LiveSendIssue.gpsOff, pause: LivePause.noSignal);
    }
  }

  void _setIssue(LiveSendIssue i, {int? pause}) {
    issue = i;
    notifyListeners();
    final a = active;
    if (a != null && pause != null) unawaited(_pause(a.id, pause));
  }

  void _onFix(LiveFix f) {
    if (!_checkExpiry()) return;
    lastFixAt = _clock();
    if (issue == LiveSendIssue.gpsOff || issue == LiveSendIssue.permissionDenied) {
      issue = LiveSendIssue.none;
      notifyListeners();
    }
    final last = lastSentAt;
    final gap = Duration(seconds: config.minIntervalSeconds);
    if (last != null && _clock().difference(last) < gap) {
      // Chỉ giữ điểm MỚI NHẤT chờ tới lượt — không xếp hàng.
      _waiting = f;
      _waitTimer ??= Timer(gap - _clock().difference(last), () {
        _waitTimer = null;
        final w = _waiting;
        _waiting = null;
        if (w != null) unawaited(sendFix(w));
      });
      return;
    }
    unawaited(sendFix(f));
  }

  Future<void> _sendCurrent() async {
    try {
      final f = await _source.current(_settings(background: false));
      if (f != null) _onFix(f);
    } catch (e) {
      _onFixError(e);
    }
  }

  /// Gửi một điểm. Mất mạng → bỏ điểm này (không xếp hàng, không gửi lại); 410 → máy chủ đã dừng phiên → dừng ngay.
  @visibleForTesting
  Future<void> sendFix(LiveFix f) async {
    final a = active;
    if (a == null || state != LiveSendState.sharing || _sending) return;
    final now = _clock();
    final age = now.difference(f.at).inMilliseconds;
    if (age > config.staleAfterSeconds * 1000) return; // điểm cũ: bỏ ngay trên máy
    _sending = true;
    try {
      await _api.put<Map<String, dynamic>>('/live-shares/${a.id}/point', {
        'seq': ++_seq,
        'latitude': f.lat,
        'longitude': f.lng,
        'accuracyMeters': f.accuracy,
        'ageMs': age < 0 ? 0 : age,
      });
      sentCount++;
      lastSentAt = now;
      if (issue == LiveSendIssue.offline) issue = LiveSendIssue.none;
      notifyListeners();
    } on ApiException catch (e) {
      if (e.status == 410 || e.status == 404) {
        _endedByServer(e.message);
      } else if (e.offline || e.transient) {
        issue = LiveSendIssue.offline;
        notifyListeners();
      }
    } finally {
      _sending = false;
    }
  }

  Future<void> _pause(String id, int reason) async {
    try {
      await _api.post('/live-shares/$id/pause', {'reason': reason});
    } on ApiException catch (e) {
      if (e.status == 410 || e.status == 404) _endedByServer(e.message);
    } catch (_) {}
  }

  // ───── Hết hạn / kết thúc

  /// Còn hạn? Hết (theo giờ máy đã bù lệch máy chủ) → dừng lấy vị trí ngay. Trả về true nếu còn chạy.
  bool _checkExpiry() {
    final a = active;
    if (a == null || state != LiveSendState.sharing) return false;
    if (_clock().isBefore(a.expiresLocal())) return true;
    _stopCollecting();
    _store.setMeta(_metaKey('active'), null);
    active = null;
    state = LiveSendState.ended;
    endedNote = 'Đã hết thời gian chia sẻ vị trí.';
    notifyListeners();
    return false;
  }

  void _endedByServer(String note) {
    _stopCollecting();
    _store.setMeta(_metaKey('active'), null);
    active = null;
    state = LiveSendState.ended;
    issue = LiveSendIssue.none;
    endedNote = note;
    notifyListeners();
  }

  /// Nhịp kiểm tra (mỗi 5 giây khi có phiên / yêu cầu dừng chờ gửi): hết hạn, GPS bật lại, gửi lại yêu cầu dừng, giữ nhịp 2 phút / lần.
  @visibleForTesting
  Future<void> tick() async {
    if (pendingStopId != null) await flushPendingStop();
    if (state != LiveSendState.sharing) {
      if (pendingStopId == null) {
        _tick?.cancel();
        _tick = null;
      }
      return;
    }
    if (!_checkExpiry()) return;
    final canRun = _inForeground || backgroundActive;
    if (!canRun) return;
    if (_fixes == null && (issue == LiveSendIssue.gpsOff || issue == LiveSendIssue.permissionDenied)) {
      if (await checkLocationReady() == null) {
        issue = LiveSendIssue.none;
        _startCollecting();
        notifyListeners();
        unawaited(_sendCurrent());
      }
      return;
    }
    final last = lastSentAt;
    if (last == null || _clock().difference(last) >= const Duration(minutes: 2)) unawaited(_sendCurrent());
  }

  void _ensureTick() {
    if (!autoTimers || _tick != null) return;
    _tick = Timer.periodic(const Duration(seconds: 5), (_) => unawaited(tick()));
  }

  // ───── Dừng (kể cả khi mất mạng)

  /// Người dùng bấm Dừng: ngừng lấy vị trí NGAY trên máy, rồi gửi yêu cầu dừng; mất mạng → ghi nhớ, cảnh báo, gửi lại khi có mạng.
  Future<void> stop() async {
    final a = active;
    _stopCollecting();
    _store.setMeta(_metaKey('active'), null);
    active = null;
    issue = LiveSendIssue.none;
    if (a == null) {
      state = pendingStopId == null ? LiveSendState.idle : LiveSendState.stopping;
      notifyListeners();
      return;
    }
    pendingStopId = a.id;
    _store.setMeta(_metaKey('pendingStop'), a.id);
    state = LiveSendState.stopping;
    endedNote = null;
    notifyListeners();
    _ensureTick();
    await flushPendingStop();
  }

  /// Gửi yêu cầu dừng còn chờ (khi có mạng lại / kết nối lại / mở lại app). Không bao giờ gửi kèm toạ độ cũ.
  Future<void> flushPendingStop() async {
    final id = pendingStopId;
    if (id == null) return;
    try {
      await _api.post('/live-shares/$id/stop');
    } on ApiException catch (e) {
      if (!(e.status == 404 || e.status == 410)) {
        if (e.offline || e.transient) {
          issue = LiveSendIssue.offline;
          notifyListeners();
        }
        return;
      }
    } catch (_) {
      return;
    }
    if (pendingStopId != id) return;
    pendingStopId = null;
    _store.setMeta(_metaKey('pendingStop'), null);
    if (state == LiveSendState.stopping) state = LiveSendState.idle;
    issue = LiveSendIssue.none;
    notifyListeners();
  }

  /// Bỏ câu kết thúc (người dùng đóng thanh trạng thái).
  void dismissNote() {
    endedNote = null;
    if (state == LiveSendState.ended) state = LiveSendState.idle;
    notifyListeners();
  }

  // ───── Vòng đời app: không bật chạy nền → thoát app là tạm dừng (báo người nhận), mở lại là tiếp tục.

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) => onLifecycle(state);

  @visibleForTesting
  void onLifecycle(AppLifecycleState s) {
    switch (s) {
      case AppLifecycleState.resumed:
        _inForeground = true;
        unawaited(flushPendingStop());
        if (state == LiveSendState.sharing && _checkExpiry()) {
          if (issue == LiveSendIssue.inBackground) issue = LiveSendIssue.none;
          _startCollecting();
          notifyListeners();
          unawaited(_sendCurrent());
        }
      case AppLifecycleState.paused:
      case AppLifecycleState.hidden:
        if (!_inForeground) return;
        _inForeground = false;
        if (state == LiveSendState.sharing && !backgroundActive) {
          _stopCollecting();
          issue = LiveSendIssue.inBackground;
          final a = active;
          if (a != null) unawaited(_pause(a.id, LivePause.background));
          notifyListeners();
        }
      case AppLifecycleState.inactive:
      case AppLifecycleState.detached:
        break;
    }
  }
}

// ───────────────────────────── Người nhận

/// Kho phiên người khác chia sẻ với mình (RAM). Dọn khi: đổi tài khoản, kết nối lại (tải lại qua API có kiểm quyền), LiveShareEnded,
/// rời / bị xoá khỏi phòng (ConversationRemoved), chặn / huỷ kết bạn (RelationshipChanged).
class LiveSharesStore extends ChangeNotifier {
  LiveSharesStore(this._api, this._session, this._realtime, {DateTime Function()? clock}) : _clock = clock ?? DateTime.now {
    _user = _session.isLoggedIn ? _session.userId : null;
    _epoch = _realtime.connectionEpoch;
    _session.addListener(_onSession);
    _realtime.addListener(_onRealtime);
    _sub = _realtime.events.listen(onEvent);
  }

  final ApiClient _api;
  final Session _session;
  final Realtime _realtime;
  final DateTime Function() _clock;
  StreamSubscription<RtEvent>? _sub;
  String? _user;
  int _epoch = 0;
  final Map<String, LiveShare> _byId = {};

  /// Tăng mỗi lần dọn toàn bộ — màn đang mở tải lại.
  int generation = 0;
  int pausedAfterSeconds = 300;

  DateTime now() => _clock();

  /// Phiên còn hạn (theo đồng hồ máy chủ suy ra) — hết hạn mà chưa nhận sự kiện (offline) cũng không hiện.
  List<LiveShare> visible({String? conversationId}) => [
    for (final s in _byId.values)
      if ((conversationId == null || s.conversationId == conversationId || _directOwners[conversationId]?.contains(s.ownerId) == true) &&
          liveViewerStatus(s, _clock()).state != LiveViewerState.ended)
        s,
  ];

  final Map<String, Set<String>> _directOwners = {};

  LiveShare? get(String id) => _byId[id];

  @override
  void dispose() {
    _session.removeListener(_onSession);
    _realtime.removeListener(_onRealtime);
    _sub?.cancel();
    super.dispose();
  }

  void _onSession() {
    final u = _session.isLoggedIn ? _session.userId : null;
    if (u != _user) {
      _user = u;
      clear();
    }
  }

  void _onRealtime() {
    final e = _realtime.connectionEpoch;
    if (e == _epoch) return;
    _epoch = e;
    clear();
  }

  void clear() {
    generation++;
    _byId.clear();
    _directOwners.clear();
    notifyListeners();
  }

  void _remove(bool Function(LiveShare s) test) {
    final before = _byId.length;
    _byId.removeWhere((_, s) => test(s));
    if (_byId.length != before) notifyListeners();
  }

  @visibleForTesting
  void onEvent(RtEvent e) {
    switch (e.method) {
      case 'LiveShareUpdated':
        final s = LiveShare.tryParse(e.data, receivedAt: _clock());
        if (s == null) return;
        final cur = _byId[s.id];
        // Bỏ bản cũ hơn bản đang có (gói realtime đến trễ)
        if (cur != null && (cur.pointAt?.isAfter(s.pointAt ?? DateTime.utc(2000)) ?? false)) return;
        _byId[s.id] = s;
        notifyListeners();
      case 'LiveShareEnded':
        final id = e.data['id'];
        _remove((s) => s.id == id);
      case 'ConversationRemoved':
        final cid = e.data['conversationId'];
        _remove((s) => s.conversationId == cid);
        _directOwners.remove(cid);
      case 'RelationshipChanged':
        final uid = e.data['userId'];
        _remove((s) => s.ownerId == uid);
    }
  }

  /// Tải lại (mở phòng / bản đồ / sau khi kết nối lại). [conversationId] → chỉ phòng đó (403 → bỏ mọi phiên của phòng).
  Future<List<LiveShare>> load({String? conversationId, Set<String> directOwners = const {}}) async {
    final gen = generation;
    final List<dynamic> r;
    try {
      r = await _api.get<List<dynamic>>('/live-shares/visible', query: {'conversationId': ?conversationId});
    } on ApiException catch (e) {
      if (e.status == 403 && conversationId != null) _remove((s) => s.conversationId == conversationId);
      rethrow;
    }
    final at = _clock();
    final list = [for (final x in r) LiveShare((x as Map).cast<String, dynamic>(), receivedAt: at)];
    if (gen != generation) return list;
    final ids = list.map((s) => s.id).toSet();
    // Phiên không còn trong phản hồi (mất quyền / đã dừng) → bỏ
    _byId.removeWhere((id, s) => !ids.contains(id) && (conversationId == null || s.conversationId == conversationId));
    if (conversationId != null && directOwners.isNotEmpty) _directOwners[conversationId] = directOwners;
    for (final s in list) {
      _byId[s.id] = s;
    }
    notifyListeners();
    return list;
  }
}
