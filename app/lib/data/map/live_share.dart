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
import 'dart:convert';

import 'package:dio/dio.dart' show CancelToken;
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
/// [timeLimit] chỉ cho một lần đo: quá giờ thì plugin tự huỷ yêu cầu ở hệ điều hành.
/// [background] = false: Android không có thông báo / service; iOS TẮT allowBackgroundLocationUpdates (mặc định của plugin là bật).
LocationSettings buildLiveLocationSettings({
  required LivePlatform platform,
  required bool background,
  required bool approximate,
  required DateTime endsAtLocal,
  Duration? timeLimit,
}) {
  final accuracy = approximate ? LocationAccuracy.low : LocationAccuracy.high;
  final distance = approximate ? 500 : 50;
  final bg = background && liveBackgroundSupported(platform);
  switch (platform) {
    case LivePlatform.android:
      return AndroidSettings(
        accuracy: accuracy,
        distanceFilter: distance,
        timeLimit: timeLimit,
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
        timeLimit: timeLimit,
        activityType: ActivityType.other,
        pauseLocationUpdatesAutomatically: !bg,
        allowBackgroundLocationUpdates: bg,
        showBackgroundLocationIndicator: bg,
      );
    case LivePlatform.web:
    case LivePlatform.other:
      return LocationSettings(accuracy: accuracy, distanceFilter: distance, timeLimit: timeLimit);
  }
}

// ───────────────────────────── Người chia sẻ

enum LiveSendState { idle, sharing, stopping, ended }

/// Vấn đề hiện tại của phiên đang chia sẻ (hiện rõ cho người chia sẻ).
enum LiveSendIssue { none, gpsOff, permissionDenied, offline, backgroundUnavailable, inBackground }

/// Một phiên đang chạy. Mọi bộ đếm, khoá, bộ hẹn giờ và điểm chờ nằm Ở ĐÂY (không ở controller), nên tác vụ của phiên cũ không thể
/// đụng tới phiên mới: sau mỗi await phải qua [LiveShareController._alive] / [LiveShareController._holds].
class _LiveRun {
  _LiveRun(this.share, {required this.background, required this.downgraded});
  LiveShare share;
  String get id => share.id;

  /// Còn được chạy nền: người dùng chọn + nền tảng hỗ trợ + máy chủ xác nhận + dịch vụ chưa lỗi.
  bool background;

  /// Đã mở được luồng nền lúc app đang hiện (hệ điều hành không cho khởi động dịch vụ vị trí từ nền).
  bool established = false;

  /// Người dùng bật nền nhưng phải hạ về "chỉ khi mở app".
  bool downgraded;

  int seq = 0, sent = 0;

  /// [sentAt] = lần máy chủ CHẤP NHẬN gần nhất; [triedAt] = lần thử gửi gần nhất (giữ nhịp kể cả khi lỗi / bị từ chối).
  DateTime? sentAt, triedAt, notBefore, nextMeasure, restartAt;
  int misses = 0, restarts = 0;
  bool sending = false, checking = false, pausing = false;
  CancelToken? put;

  /// Chỉ một điểm mới nhất chờ tới lượt — không có hàng đợi.
  LiveFix? waiting;
  Timer? timer;
  int? reportedPause, nextPause;

  LiveSendIssue get restingIssue => downgraded ? LiveSendIssue.backgroundUnavailable : LiveSendIssue.none;
}

/// Một lần người dùng xác nhận "Bắt đầu chia sẻ". Giữ nguyên [id] khi thử lại cùng nội dung.
class _LiveIntent {
  _LiveIntent(this.user, this.conversationId, this.recipients, this.precision, this.minutes, this.background, this.wantsBackground, this.at);
  String id = newId();
  final String? user, conversationId;
  final List<String> recipients;
  final int precision, minutes;
  final bool background, wantsBackground;
  DateTime at;

  /// Đã gửi mà chưa biết máy chủ có tạo phiên không (hết thời gian chờ, mất mạng, 5xx).
  bool unsure = false;
  bool cancelled = false, ended = false;

  bool sameAs(_LiveIntent o) =>
      user == o.user &&
      conversationId == o.conversationId &&
      setEquals(recipients.toSet(), o.recipients.toSet()) &&
      precision == o.precision &&
      minutes == o.minutes &&
      wantsBackground == o.wantsBackground;

  /// Phiên máy chủ trả về có đúng nội dung này không.
  bool matches(LiveShare s) =>
      s.id == id &&
      s.conversationId == conversationId &&
      s.precision == precision &&
      s.durationMinutes == minutes &&
      (s.m['recipientIds'] == null || setEquals(s.recipientIds.toSet(), recipients.toSet()));
}

/// Yêu cầu dừng chưa được máy chủ xác nhận (chỉ có mã phiên, không bao giờ có toạ độ).
class _PendingStop {
  _PendingStop(this.id, this.until, {required this.owner, this.loud = true, this.unsure = false});
  final String id;

  /// Chủ phiên. Chỉ gửi khi chính người này đang đăng nhập (không bao giờ dùng phiên đăng nhập của người khác).
  final String owner;

  /// Quá mốc này phiên chắc chắn đã hết hạn trên máy chủ → thôi gửi lại.
  final DateTime until;

  /// Hiện trên thanh trạng thái. false = lần bắt đầu bị huỷ, chưa từng chia sẻ.
  bool loud;

  /// Chưa chắc máy chủ có phiên này: 404 có thể chỉ vì lệnh bắt đầu tới sau → hỏi lại vài lần.
  bool unsure;
  int fails = 0, absent = 0;
  DateTime? next;
  Future<bool>? flight;
}

/// Giãn cách thử lại: [base] giây, gấp đôi mỗi lần, tối đa [cap] giây.
Duration _backoff(int fails, {required int base, required int cap}) {
  var s = base;
  for (var i = 1; i < fails && s < cap; i++) {
    s *= 2;
  }
  return Duration(seconds: s > cap ? cap : s);
}

/// Điều khiển phiên chia sẻ của chính mình. Một phiên / lúc (máy chủ cũng chỉ giữ một: bắt đầu phiên mới thay phiên cũ).
///
/// Quy tắc bất đồng bộ: [_LiveRun] = một phiên; [_lease] = một lượt thu GPS (đổi mỗi lần mở / đóng luồng: Dừng, về Home, lỗi GPS, đổi
/// tài khoản). Điểm, lỗi, bộ hẹn giờ, phản hồi HTTP và finally chỉ có tác dụng khi phiên và lượt thu của nó vẫn hiện hành.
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
    this.signOutWait = const Duration(seconds: 8),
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
    _loadParked();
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

  /// Đăng xuất chờ máy chủ xác nhận dừng tối đa chừng này rồi đi tiếp (không chặn đăng xuất).
  final Duration signOutWait;
  bool _observing = false, _disposed = false;
  StreamSubscription<RtEvent>? _sub;
  String? _user;
  int _epoch = 0;

  LiveSendState state = LiveSendState.idle;
  LiveSendIssue issue = LiveSendIssue.none;

  _LiveRun? _run;

  /// Phiên đang chạy (bản của người chia sẻ).
  LiveShare? get active => _run?.share;

  /// Câu kết thúc gần nhất (hết hạn, máy chủ dừng…) — hiện một lần trên thanh trạng thái.
  String? endedNote;

  /// Phiên còn được chạy nền (người dùng bật, nền tảng hỗ trợ, máy chủ xác nhận); [backgroundActive] = đang thật sự chạy nền.
  bool get backgroundWanted => _run?.background ?? false;
  bool backgroundActive = false;

  final Map<String, _PendingStop> _stops = {};

  /// Mã chưa xác nhận dừng của các chủ KHÔNG đang đăng nhập (đã đăng xuất / đổi tài khoản): chỉ giữ, không gửi, cho tới khi chính chủ đăng
  /// nhập lại, máy chủ xác nhận (phản hồi tới muộn) hoặc phiên chắc chắn đã hết hạn.
  final Map<String, Map<String, _PendingStop>> _parked = {};

  /// Chủ vừa rời tài khoản khi máy chủ CHƯA xác nhận dừng phiên của họ → thanh cảnh báo (nằm ngoài Navigator nên đọc được cả ở màn đăng nhập).
  String? _signedOutOwner;

  /// Máy đã ngừng gửi vị trí nhưng máy chủ chưa xác nhận dừng phiên của tài khoản vừa rời.
  bool get stopUnconfirmedAfterSignOut => _signedOutOwner != null;

  static const signOutWarningTitle = 'Máy này đã ngừng gửi vị trí.';
  static const signOutWarningBody = 'Máy chủ chưa xác nhận dừng chia sẻ. Người nhận có thể vẫn thấy vị trí cuối đến khi phiên hết hạn.';

  /// Mã phiên đang chờ máy chủ xác nhận dừng (bấm Dừng lúc mất mạng). Lưu trên máy để gửi lại cả sau khi mở lại app.
  String? get pendingStopId => _stops.keys.firstOrNull;

  /// Lần bắt đầu đang xử lý / chưa rõ kết quả.
  ({_LiveIntent intent, Future<String?> done})? _starting;
  _LiveIntent? _unresolved;

  LiveShareConfig config = const LiveShareConfig();
  DateTime? get lastSentAt => _run?.sentAt;
  DateTime? lastFixAt;
  int _lease = 0;
  int? _measuring;
  bool _collecting = false;
  StreamSubscription<LiveFix>? _fixes;
  Future<void>? _closing;
  Timer? _tick, _expiry;
  bool _inForeground = true;

  /// Số điểm máy chủ đã chấp nhận trong phiên này (test / chẩn đoán).
  @visibleForTesting
  int get sentCount => _run?.sent ?? 0;

  bool get isSharing => state == LiveSendState.sharing;
  bool get collecting => _collecting;

  DateTime? get expiresLocal => active?.expiresLocal();
  Duration get remaining {
    final e = expiresLocal;
    return e == null ? Duration.zero : e.difference(_clock());
  }

  bool _alive(_LiveRun r) => !_disposed && identical(_run, r);

  /// Phiên còn hiện hành VÀ vẫn là lượt thu GPS đó.
  bool _holds(_LiveRun r, int lease) => _alive(r) && _lease == lease;

  /// Được lấy / gửi vị trí lúc này: app đang hiện, hoặc phiên có chế độ nền hợp lệ đã khởi động được.
  bool _canRun(_LiveRun r) => _inForeground || (r.background && r.established);

  static String _key(String what, String? user) => 'live.$what.v1.${user ?? 'guest'}';

  @override
  void notifyListeners() {
    if (!_disposed) super.notifyListeners();
  }

  @override
  void dispose() {
    _disposed = true;
    _session.removeListener(_onSession);
    _session.beforeSignOut.remove(_beforeSignOut);
    _realtime.removeListener(_onRealtime);
    _sub?.cancel();
    if (_observing) WidgetsBinding.instance.removeObserver(this);
    _stopCollecting();
    _tick?.cancel();
    _expiry?.cancel();
    super.dispose();
  }

  /// Hạn cuối (giờ máy, đã bù lệch theo máy chủ) + cờ "im lặng" của từng mã, theo chủ. Cũng là danh mục các chủ còn mã chờ (đọc lại khi mở
  /// app lúc chưa đăng nhập, và ghi lại sau khi kho bị xoá lúc đăng xuất / đăng nhập tài khoản khác). Danh sách mã vẫn ở khoá
  /// `live.pendingStop.v1.<uid>` như bản trước (bản cũ đọc được).
  static const _untilKey = 'live.pendingStopUntil.v1';
  static const _signedOutKey = 'live.signedOutUnconfirmed.v1';

  /// Ghi các mã cần dừng (kể cả lần bắt đầu chưa rõ kết quả: app bị tắt giữa chừng thì lần sau vẫn dừng được).
  void _saveStops() {
    final ids = {..._stops.keys, ?_unresolved?.id};
    _store.setMeta(_key('pendingStop', _user), ids.isEmpty ? null : ids.join(','));
    _saveIndex();
  }

  void _saveIndex() {
    final all = <String, Map<String, Object>>{};
    void put(String owner, String id, DateTime until, bool loud) => (all[owner] ??= {})[id] = {'u': until.millisecondsSinceEpoch, if (!loud) 'q': 1};
    for (final e in _parked.entries) {
      for (final s in e.value.values) {
        put(e.key, s.id, s.until, s.loud);
      }
    }
    final u = _user;
    if (u != null) {
      for (final s in _stops.values) {
        put(u, s.id, s.until, s.loud);
      }
      final it = _unresolved;
      if (it != null) put(u, it.id, it.at.add(Duration(minutes: it.minutes + 1)), false);
      final run = _run;
      if (run != null) put(u, run.id, run.share.expiresLocal(), true);
    }
    _store.setMeta(_untilKey, all.isEmpty ? null : jsonEncode(all));
    _store.setMeta(_signedOutKey, _signedOutOwner);
  }

  /// Ghi lại mã của các chủ đang chờ (kho có thể vừa bị xoá khi đăng xuất / đăng nhập tài khoản khác).
  void _saveParked() {
    for (final e in _parked.entries) {
      _store.setMeta(_key('pendingStop', e.key), e.value.isEmpty ? null : e.value.keys.join(','));
    }
    _saveIndex();
  }

  /// {chủ: {mã: (hạn cuối, ồn)}} đã lưu.
  Map<String, Map<String, (DateTime, bool)>> _savedIndex() {
    try {
      final raw = _store.meta(_untilKey);
      if (raw == null) return {};
      return {
        for (final o in (jsonDecode(raw) as Map<String, dynamic>).entries)
          o.key: {
            for (final x in (o.value as Map<String, dynamic>).entries)
              x.key: (DateTime.fromMillisecondsSinceEpoch(((x.value as Map)['u'] as num).toInt()), (x.value as Map)['q'] == null),
          },
      };
    } catch (_) {
      return {};
    }
  }

  /// Mở app: nạp mã chờ của các chủ KHÁC người đang đăng nhập (bỏ mã đã chắc chắn hết hạn).
  void _loadParked() {
    final now = _clock();
    for (final o in _savedIndex().entries) {
      if (o.key == _user) continue;
      final ids = (_store.meta(_key('pendingStop', o.key)) ?? '').split(',').where((x) => x.isNotEmpty);
      for (final id in ids) {
        final (until, loud) = o.value[id] ?? (now.add(const Duration(hours: 24)), true);
        if (now.isBefore(until)) (_parked[o.key] ??= {})[id] = _PendingStop(id, until, owner: o.key, loud: loud);
      }
    }
    final who = _store.meta(_signedOutKey);
    if (_user == null && who != null && (_parked[who]?.values.any((s) => s.loud) ?? false)) {
      _signedOutOwner = who;
      _ensureTick();
    }
  }

  /// Bỏ mã chờ của chủ khác đã chắc chắn hết hạn; hết mã "ồn" của chủ vừa rời → thôi cảnh báo.
  void _pruneParked() {
    final now = _clock();
    var changed = false;
    for (final m in _parked.values) {
      final before = m.length;
      m.removeWhere((_, s) => !now.isBefore(s.until));
      changed |= m.length != before;
    }
    final empty = [
      for (final e in _parked.entries)
        if (e.value.isEmpty) e.key,
    ];
    for (final o in empty) {
      _parked.remove(o);
      _store.setMeta(_key('pendingStop', o), null);
    }
    if (changed || empty.isNotEmpty) _afterParkedChange();
  }

  void _afterParkedChange() {
    final who = _signedOutOwner;
    if (who != null && !(_parked[who]?.values.any((s) => s.loud) ?? false)) _signedOutOwner = null;
    _saveParked();
    notifyListeners();
  }

  /// Trạng thái khi không có phiên nào chạy.
  LiveSendState get _restState => _stops.values.any((s) => s.loud) ? LiveSendState.stopping : LiveSendState.idle;

  // ───── Khởi động lại app: phiên còn mở từ lần trước KHÔNG tự chạy lại — gửi yêu cầu dừng (an toàn riêng tư).
  void _restore() {
    final u = _user;
    if (u == null) return;
    // Mã của chính chủ này đang được giữ trong RAM (đăng xuất rồi đăng nhập lại cùng lúc chạy app): dùng lại đúng đối tượng (giữ yêu cầu đang bay).
    final parked = _parked.remove(u) ?? const <String, _PendingStop>{};
    final ids = {
      for (final x in (_store.meta(_key('pendingStop', u)) ?? '').split(','))
        if (x.isNotEmpty) x,
      ...parked.keys,
    };
    final left = _store.meta(_key('active', u));
    if (left != null) {
      if (ids.isEmpty) endedNote = 'Phiên chia sẻ vị trí còn mở từ lần trước đã được dừng.';
      ids.add(left);
    }
    final saved = _savedIndex()[u] ?? const {};
    final fallback = _clock().add(const Duration(hours: 24)); // không rõ hạn cuối: thời hạn dài nhất máy chủ cho phép
    for (final id in ids) {
      final (until, loud) = saved[id] ?? (fallback, true);
      _stops[id] = parked[id] ?? _PendingStop(id, until, owner: u, loud: loud);
    }
    _saveStops();
    _store.setMeta(_key('active', u), null);
    if (_stops.isNotEmpty) {
      state = LiveSendState.stopping;
      _ensureTick();
      unawaited(flushPendingStop());
    }
  }

  void _onSession() {
    final u = _session.isLoggedIn ? _session.userId : null;
    if (u == _user) return;
    // Đổi tài khoản / đăng xuất: dừng lấy vị trí NGAY (máy chủ cũng dừng phiên khi đăng xuất). Mã chưa xác nhận dừng ghi lại cho CHỦ CŨ
    // (kho có thể vừa bị xoá khi đăng xuất) — chỉ gửi khi họ đăng nhập lại, không dùng phiên đăng nhập của người khác.
    final old = _user;
    if (old != null) {
      final it = _unresolved, run = _run;
      final left = <_PendingStop>[
        ..._stops.values,
        if (it != null) _PendingStop(it.id, it.at.add(Duration(minutes: it.minutes + 1)), owner: old, loud: false, unsure: true),
        if (run != null) _PendingStop(run.id, run.share.expiresLocal(), owner: old),
      ];
      final m = _parked[old] ??= {};
      for (final s in left) {
        m[s.id] ??= s;
      }
      if (m.isEmpty) _parked.remove(old);
    }
    _close(LiveSendState.idle);
    _stops.clear();
    _unresolved = null;
    // Rời tài khoản mà máy chủ chưa xác nhận dừng → cảnh báo (đọc được sau khi chuyển màn); có người đăng nhập → thôi (chủ cũ đăng nhập lại
    // thì thanh "Đã dừng lấy vị trí trên máy" của chính họ thay thế).
    _signedOutOwner = u == null && old != null && (_parked[old]?.values.any((s) => s.loud) ?? false) ? old : null;
    _user = u;
    _restore();
    _saveParked();
    if (_signedOutOwner != null) _ensureTick();
    notifyListeners();
  }

  Future<void> _beforeSignOut() async {
    final run = _run;
    _close(LiveSendState.idle);
    if (run != null) _queueStop(run.id, until: run.share.expiresLocal());
    // Lệnh bắt đầu còn bay: chờ một chút để biết có phiên hay không rồi dừng bằng chính phiên đăng nhập này.
    final s = _starting;
    if (s != null) {
      s.intent.cancelled = true;
      await s.done.timeout(const Duration(seconds: 6), onTimeout: () => null);
    }
    cancelStart();
    await flushPendingStop().timeout(signOutWait, onTimeout: () {});
    // Chưa xác nhận được thì GIỮ mã (đăng xuất thất bại → vẫn gửi lại; đăng xuất xong → [_onSession] ghi cho chủ cũ).
    // Máy chủ cũng dừng mọi phiên khi nhận /auth/logout; còn sót thì tự hết hạn theo UTC.
    if (_run == null) state = _restState;
    notifyListeners();
  }

  void _onRealtime() {
    final e = _realtime.connectionEpoch;
    if (e == _epoch) return;
    _epoch = e;
    unawaited(flushPendingStop());
    final run = _run;
    if (run == null) return;
    if (issue == LiveSendIssue.offline) {
      run.misses = 0;
      run.nextMeasure = null;
    }
    unawaited(_verifyStillLive(run));
  }

  /// Kết nối lại: có thể đã lỡ LiveShareEnded (thu hồi ở máy khác, rời phòng…) → hỏi lại máy chủ.
  Future<void> _verifyStillLive(_LiveRun run) async {
    try {
      final mine = await _api.get<List<dynamic>>('/live-shares/mine');
      if (_alive(run) && !mine.any((x) => x is Map && x['id'] == run.id)) _ended('Phiên chia sẻ đã kết thúc.');
    } catch (_) {}
  }

  @visibleForTesting
  void onEvent(RtEvent e) {
    if (e.method != 'LiveShareEnded') return;
    final id = e.data['id'];
    if (id == null) return;
    final stop = _stops[id];
    if (stop != null) _confirmStopped(stop); // máy chủ đã báo dừng: không cần chờ phản hồi HTTP
    if (_starting?.intent.id == id) _starting!.intent.ended = true;
    if (id == active?.id) {
      final reason = (e.data['reason'] as num?)?.toInt();
      _ended(switch (reason) {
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

  /// Kiểm tra GPS + quyền. [ask] = được mở hộp xin quyền "khi dùng ứng dụng" (chỉ khi người dùng vừa bấm; nhịp tự động không hỏi).
  /// Trả về câu lỗi hoặc null.
  Future<String?> checkLocationReady({bool ask = true}) async {
    try {
      if (!await _source.serviceEnabled()) return 'GPS / dịch vụ vị trí đang tắt. Hãy bật lên rồi thử lại.';
      var perm = await _source.checkPermission();
      if (ask && perm == LocationPermission.denied) perm = await _source.requestPermission();
      if (perm == LocationPermission.deniedForever) return 'Quyền vị trí đang bị chặn. Mở Cài đặt của máy để cho phép LinTin dùng vị trí.';
      if (perm != LocationPermission.whileInUse && perm != LocationPermission.always) return 'Chưa được cấp quyền vị trí.';
      return null;
    } catch (_) {
      return 'Không kiểm tra được quyền vị trí trên thiết bị này.';
    }
  }

  static const _startCancelled = 'Đã huỷ bắt đầu chia sẻ.';

  /// Bắt đầu phiên (người dùng đã xác nhận). Trả về câu lỗi hoặc null khi đã bắt đầu.
  /// Kiểm GPS / quyền TRƯỚC khi tạo phiên trên máy chủ — bị từ chối thì không tạo gì.
  /// Một ý định = một mã phiên: nhấn đúp dùng chung một yêu cầu; mất phản hồi rồi bấm lại cùng nội dung → gửi lại đúng mã cũ (máy chủ trả
  /// phiên đã tạo, không báo lại, không gia hạn); đổi nội dung → dừng lần cũ trước rồi mới tạo mã mới.
  Future<String?> start({String? conversationId, List<String> recipientIds = const [], required int precision, required int minutes, bool background = false}) {
    final want = _LiveIntent(
      _user,
      conversationId,
      conversationId == null ? List.of(recipientIds) : const [],
      precision,
      minutes,
      background && config.backgroundAllowed && liveBackgroundSupported(platform),
      background,
      _clock(),
    );
    final cur = _starting;
    if (cur != null && !cur.intent.cancelled && cur.intent.sameAs(want)) return cur.done;
    final done = _start(want, cur?.done);
    _starting = (intent: want, done: done);
    unawaited(
      done.whenComplete(() {
        if (identical(_starting?.intent, want)) _starting = null;
      }),
    );
    return done;
  }

  /// Người dùng đóng bảng khi chưa bắt đầu xong: phản hồi về muộn không được bật chia sẻ; phiên máy chủ lỡ tạo thì dừng.
  void cancelStart() {
    _starting?.intent.cancelled = true;
    final u = _unresolved;
    if (_starting == null && u != null) _abandon(u);
  }

  /// Bỏ một lần bắt đầu chưa rõ kết quả: dừng đúng mã đó (im lặng — chưa từng lấy vị trí).
  void _abandon(_LiveIntent it) {
    if (identical(_unresolved, it)) _unresolved = null;
    _queueStop(it.id, until: it.at.add(Duration(minutes: it.minutes + 1)), loud: false, unsure: true);
    unawaited(_flush(it.id));
  }

  Future<String?> _start(_LiveIntent want, Future<String?>? after) async {
    bool gone() => _disposed || want.cancelled || _user != want.user;
    if (after != null) await after;
    if (gone()) return _startCancelled;
    final issueText = await checkLocationReady();
    if (gone()) return _startCancelled;
    if (issueText != null) return issueText;

    final prev = _unresolved;
    if (prev != null) {
      if (prev.sameAs(want) && _clock().isBefore(prev.at.add(Duration(minutes: prev.minutes)))) {
        want
          ..id = prev.id
          ..at = prev.at
          ..unsure = true;
      } else {
        _abandon(prev);
      }
    }
    // Lần bắt đầu trước (nội dung khác / đã huỷ) phải được đối soát xong, nếu không hai phiên với hai nhóm người nhận có thể lẫn nhau.
    for (final s in _stops.values.where((s) => s.unsure && s.absent == 0).toList()) {
      if (!await _flush(s.id, force: true)) return 'Chưa xác nhận được lần chia sẻ trước đã dừng. Kiểm tra mạng rồi thử lại.';
      if (gone()) return _startCancelled;
    }

    _unresolved = want;
    _saveStops();
    // Mốc quy đổi giờ máy chủ lấy lúc GỬI: phản hồi chậm không làm máy tưởng phiên dài hơn hạn thật.
    final sentAt = _clock();
    String? error;
    LiveShare? share;
    try {
      final r = await _api
          .post<dynamic>('/live-shares', {
            'id': want.id,
            'conversationId': ?want.conversationId,
            if (want.conversationId == null) 'recipientIds': want.recipients,
            'precision': want.precision,
            'durationMinutes': want.minutes,
            'background': want.background,
          })
          .timeout(const Duration(seconds: 35));
      share = LiveShare.tryParse(r, receivedAt: sentAt);
      if (share == null) {
        want.unsure = true;
        error = 'Phản hồi không hợp lệ từ máy chủ. Hãy thử lại.';
      }
    } on ApiException catch (e) {
      if (e.status == 409) {
        // Mã này đã dừng / hết hạn / bị phiên ở máy khác thay. Không tự tạo phiên mới (sẽ đá phiên kia) — người dùng bấm lại mới là ý định mới.
        want.unsure = false;
        error = 'Lần chia sẻ trước đã kết thúc. Bấm "Bắt đầu chia sẻ" lần nữa để tạo phiên mới.';
      } else {
        if (e.status == null || e.status == 408 || e.status! >= 500) want.unsure = true;
        error = e.offline ? 'Cần có mạng để bắt đầu chia sẻ vị trí.' : e.message;
      }
    } catch (_) {
      want.unsure = true;
      error = 'Máy chủ chưa trả lời. Hãy thử lại.';
    }
    // Đổi tài khoản / tắt app giữa chừng: mã đã được ghi cho chủ cũ, không đụng gì tới tài khoản hiện tại.
    if (_disposed || _user != want.user) return _startCancelled;
    if (share == null) {
      if (!want.unsure) {
        _unresolved = null;
        _saveStops();
      } else if (want.cancelled) {
        _abandon(want);
      }
      return error;
    }

    final mismatch = !want.matches(share);
    if (want.cancelled || mismatch) {
      _unresolved = null;
      _queueStop(share.id, until: share.expiresLocal(), loud: false);
      await _flush(share.id, force: true);
      return mismatch ? 'Máy chủ trả về phiên chia sẻ khác với lựa chọn của bạn. Hãy thử lại.' : _startCancelled;
    }
    if (want.ended || !_clock().isBefore(share.expiresLocal())) {
      _unresolved = null;
      _saveStops();
      return 'Phiên chia sẻ đã kết thúc.';
    }
    _stopCollecting(); // phiên trước (nếu có) đã được máy chủ thay bằng phiên này
    final run = _LiveRun(share, background: want.background && share.background, downgraded: want.wantsBackground && !(want.background && share.background));
    _run = run;
    lastFixAt = null;
    endedNote = null;
    issue = run.restingIssue;
    state = LiveSendState.sharing;
    _store.setMeta(_key('active', _user), run.id);
    _unresolved = null;
    _saveStops();
    _armExpiry(run);
    _ensureTick();
    if (_inForeground) {
      _startCollecting(run);
      unawaited(_measure(run));
    } else {
      // Về Home trong lúc chờ máy chủ: chưa lấy vị trí, chờ mở lại app (dịch vụ nền cũng không khởi động được từ nền).
      issue = LiveSendIssue.inBackground;
      unawaited(_pause(run, LivePause.background));
    }
    notifyListeners();
    return null;
  }

  // ───── Lấy vị trí

  LocationSettings _settings(_LiveRun run, {required bool background, Duration? timeLimit}) => buildLiveLocationSettings(
    platform: platform,
    background: background,
    approximate: run.share.approximate,
    endsAtLocal: run.share.expiresLocal(),
    timeLimit: timeLimit,
  );

  void _startCollecting(_LiveRun run) {
    if (!_alive(run) || _collecting || !_canRun(run)) return;
    final lease = ++_lease;
    _collecting = true;
    void open() {
      if (!_holds(run, lease) || !_canRun(run)) return;
      backgroundActive = run.background;
      if (run.background) run.established = true;
      try {
        _fixes = _source
            .watch(_settings(run, background: run.background))
            .listen(
              (f) {
                if (_holds(run, lease)) _onFix(run, f);
              },
              onError: (Object e) {
                if (_holds(run, lease)) _onFixError(run, e);
              },
            );
      } catch (e) {
        _onFixError(run, e);
      }
    }

    // geolocator giữ một luồng dùng chung: mở khi luồng cũ chưa huỷ xong sẽ nhận lại luồng cũ với thiết lập cũ (vd. còn chế độ nền).
    final closing = _closing;
    closing == null ? open() : unawaited(closing.then((_) => open()));
  }

  /// Vô hiệu hoá lượt thu hiện tại TRƯỚC, rồi mới huỷ luồng, bộ hẹn giờ, điểm chờ và PUT đang bay.
  void _stopCollecting() {
    _lease++;
    _collecting = false;
    backgroundActive = false;
    final run = _run;
    if (run != null) {
      run.timer?.cancel();
      run.timer = null;
      run.waiting = null;
      run.put?.cancel(); // không rút lại được gói đã rời máy, nhưng chặn việc gửi lại sau khi làm mới token
      run.put = null;
    }
    final f = _fixes;
    _fixes = null;
    if (f == null) return;
    late final Future<void> closing;
    closing = Future.wait([?_closing, f.cancel()]).then<void>((_) {}, onError: (_) {}).timeout(const Duration(seconds: 5), onTimeout: () {}).whenComplete(() {
      if (identical(_closing, closing)) _closing = null;
    });
    _closing = closing;
  }

  void _onFixError(_LiveRun run, Object e) {
    final wasBackground = backgroundActive;
    _stopCollecting();
    run.restarts++;
    run.restartAt = run.restarts < 2 ? null : _clock().add(_backoff(run.restarts - 1, base: 5, cap: 60));
    if (e is LocationServiceDisabledException) {
      _setIssue(run, LiveSendIssue.gpsOff, LivePause.gpsOff);
    } else if (e is PermissionDeniedException) {
      _setIssue(run, LiveSendIssue.permissionDenied, LivePause.permission);
    } else if (wasBackground) {
      // Không chạy được foreground service / cập nhật nền (bị hệ thống chặn) → hạ về chỉ cập nhật khi mở app, không tự bật nền lại.
      run
        ..background = false
        ..downgraded = true;
      issue = LiveSendIssue.backgroundUnavailable;
      if (_inForeground) {
        _startCollecting(run);
      } else {
        unawaited(_pause(run, LivePause.background));
      }
      notifyListeners();
    } else {
      _setIssue(run, LiveSendIssue.gpsOff, LivePause.noSignal);
    }
  }

  void _setIssue(_LiveRun run, LiveSendIssue i, int pause) {
    issue = i;
    notifyListeners();
    unawaited(_pause(run, pause));
  }

  void _onFix(_LiveRun run, LiveFix f) {
    if (!_checkExpiry()) return;
    lastFixAt = _clock();
    run.restarts = 0;
    if (issue == LiveSendIssue.gpsOff || issue == LiveSendIssue.permissionDenied) {
      issue = run.restingIssue;
      notifyListeners();
    }
    run.waiting = f; // chỉ giữ điểm MỚI NHẤT chờ tới lượt — không xếp hàng
    _pump(run);
  }

  /// Gửi điểm đang chờ khi tới lượt: đủ khoảng cách từ lần THỬ trước (kể cả lần lỗi), hết Retry-After, không có PUT / pause đang chạy.
  void _pump(_LiveRun run) {
    run.timer?.cancel();
    run.timer = null;
    final f = run.waiting;
    if (f == null || run.sending || run.pausing) return;
    final now = _clock();
    var wait = Duration.zero;
    final tried = run.triedAt, nb = run.notBefore;
    if (tried != null) {
      final d = Duration(seconds: config.minIntervalSeconds) - now.difference(tried);
      if (d > wait) wait = d;
    }
    if (nb != null && nb.difference(now) > wait) wait = nb.difference(now);
    if (wait > Duration.zero) {
      run.timer = Timer(wait, () {
        if (_alive(run)) _pump(run);
      });
      return;
    }
    run.waiting = null;
    unawaited(_send(run, f));
  }

  /// Đo một lần (điểm đầu, mở lại app, giữ nhịp khi đứng yên). Tối đa một lượt đang chờ cho mỗi lượt thu; thử lại thưa dần khi không có kết quả.
  Future<void> _measure(_LiveRun run) async {
    final lease = _lease;
    if (!_alive(run) || !_collecting || !_canRun(run) || _measuring == lease) return;
    _measuring = lease;
    run.misses++;
    run.nextMeasure = _clock().add(_backoff(run.misses, base: 15, cap: 120));
    try {
      const limit = Duration(seconds: 40);
      final f = await _source.current(_settings(run, background: false, timeLimit: limit)).timeout(limit + const Duration(seconds: 2));
      if (f != null && _holds(run, lease)) _onFix(run, f);
    } catch (e) {
      // Một lần đo hụt (hết giờ, sóng yếu) không phải lỗi của luồng: chỉ GPS tắt / mất quyền mới dừng lượt thu.
      if (_holds(run, lease) && (e is LocationServiceDisabledException || e is PermissionDeniedException)) _onFixError(run, e);
    } finally {
      if (_measuring == lease) _measuring = null;
    }
  }

  /// Gửi một điểm. Mất mạng / bị từ chối → bỏ điểm này (không xếp hàng, không gửi lại); 410 → máy chủ đã dừng phiên → dừng ngay.
  @visibleForTesting
  Future<void> sendFix(LiveFix f) async {
    final run = _run;
    if (run != null) await _send(run, f);
  }

  Future<void> _send(_LiveRun run, LiveFix f) async {
    if (!_alive(run) || run.sending || !_canRun(run) || !_checkExpiry()) return;
    final now = _clock();
    final age = now.difference(f.at).inMilliseconds;
    if (age > config.staleAfterSeconds * 1000) return; // điểm cũ: bỏ ngay trên máy
    final token = run.put = CancelToken();
    run
      ..sending = true
      ..triedAt = now;
    try {
      final r = await _api
          .put<dynamic>('/live-shares/${run.id}/point', {
            'seq': ++run.seq,
            'latitude': f.lat,
            'longitude': f.lng,
            'accuracyMeters': f.accuracy,
            'ageMs': age < 0 ? 0 : age,
          }, token)
          .timeout(const Duration(seconds: 30));
      if (!_alive(run)) return;
      if (issue == LiveSendIssue.offline) issue = run.restingIssue;
      if (r is Map && r['accepted'] == true) {
        run
          ..sent += 1
          ..sentAt = now
          ..misses = 0
          ..reportedPause = null;
      }
      // accepted = false (stale / out_of_order) hoặc thiếu trường: điểm bị bỏ, KHÔNG tính là đã cập nhật và không gửi lại.
      _syncClock(run, r, now);
      notifyListeners();
    } on ApiException catch (e) {
      if (!_alive(run) || e.canceled) return;
      if (e.status == 410 || e.status == 404) {
        _ended(e.message);
      } else if (e.transient) {
        final ra = e.retryAfter;
        if (ra != null) run.notBefore = _clock().add(ra);
        issue = LiveSendIssue.offline;
        notifyListeners();
      }
    } catch (_) {
      token.cancel();
      if (!_alive(run)) return;
      issue = LiveSendIssue.offline;
      notifyListeners();
    } finally {
      run.sending = false;
      if (identical(run.put, token)) run.put = null;
      if (_alive(run)) _pump(run);
    }
  }

  /// Máy chủ kèm giờ của nó trong mỗi phản hồi: chỉnh lại độ lệch (người dùng / mạng đổi giờ máy giữa phiên). Phản hồi chậm thì bỏ qua.
  void _syncClock(_LiveRun run, Object? r, DateTime sentAt) {
    if (r is! Map || r['serverNow'] is! String || r['expiresAt'] is! String) return;
    if (_clock().difference(sentAt) > const Duration(seconds: 3)) return;
    run.share = LiveShare({...run.share.m, 'serverNow': r['serverNow'], 'expiresAt': r['expiresAt']}, receivedAt: sentAt);
    _armExpiry(run);
  }

  /// Báo tạm dừng — một lần cho mỗi lý do, tối đa một yêu cầu đang chạy. Điểm mới chờ yêu cầu này xong ([_pump]) để lệnh tạm dừng cũ không
  /// tới máy chủ sau điểm mới rồi giữ người nhận ở "Tạm dừng".
  Future<void> _pause(_LiveRun run, int reason) async {
    if (run.pausing) {
      run.nextPause = reason;
      return;
    }
    if (run.reportedPause == reason) return;
    run.pausing = true;
    try {
      await _api.post<dynamic>('/live-shares/${run.id}/pause', {'reason': reason}).timeout(const Duration(seconds: 10));
      run.reportedPause = reason;
    } on ApiException catch (e) {
      if (_alive(run) && (e.status == 410 || e.status == 404)) _ended(e.message);
    } catch (_) {
    } finally {
      run.pausing = false;
      final next = run.nextPause;
      run.nextPause = null;
      if (_alive(run)) next == null ? _pump(run) : unawaited(_pause(run, next));
    }
  }

  // ───── Hết hạn / kết thúc

  /// Còn hạn? Hết (theo giờ máy đã bù lệch máy chủ) → dừng lấy vị trí ngay. Trả về true nếu còn chạy.
  bool _checkExpiry() {
    final run = _run;
    if (run == null) return false;
    if (_clock().isBefore(run.share.expiresLocal())) return true;
    _ended('Đã hết thời gian chia sẻ vị trí.');
    return false;
  }

  /// Bộ hẹn giờ riêng cho hạn cuối: không phụ thuộc nhịp 5 giây, mạng hay việc giờ máy bị chỉnh lùi.
  void _armExpiry(_LiveRun run) {
    _expiry?.cancel();
    if (!autoTimers) return;
    final left = run.share.expiresLocal().difference(_clock());
    _expiry = Timer(left.isNegative ? Duration.zero : left, () {
      if (_alive(run)) _ended('Đã hết thời gian chia sẻ vị trí.');
    });
  }

  /// Gỡ phiên hiện hành: từ đây mọi tác vụ của nó mất tác dụng.
  void _close(LiveSendState next, {String? note}) {
    _stopCollecting();
    _expiry?.cancel();
    _run = null;
    _store.setMeta(_key('active', _user), null);
    state = next;
    issue = LiveSendIssue.none;
    endedNote = note;
  }

  void _ended(String note) {
    _close(LiveSendState.ended, note: note);
    notifyListeners();
  }

  /// Nhịp kiểm tra (mỗi 5 giây khi có phiên / yêu cầu dừng chờ gửi). Hạn cuối kiểm TRƯỚC và không chờ mạng.
  @visibleForTesting
  Future<void> tick() async {
    _checkExpiry();
    if (_parked.isNotEmpty) _pruneParked();
    for (final id in _stops.keys.toList()) {
      unawaited(_flush(id));
    }
    final run = _run;
    if (run == null) {
      if (_stops.isEmpty && _signedOutOwner == null) {
        _tick?.cancel();
        _tick = null;
      }
      return;
    }
    if (!_canRun(run)) return;
    if (!_collecting) return _recover(run);
    final now = _clock(), last = run.sentAt, nm = run.nextMeasure;
    final due = last == null || now.difference(last) >= const Duration(minutes: 2);
    if (due && (nm == null || !now.isBefore(nm))) unawaited(_measure(run));
  }

  /// GPS / quyền đã có lại → thu tiếp. Không bao giờ mở hộp xin quyền từ nhịp tự động.
  Future<void> _recover(_LiveRun run) async {
    final ra = run.restartAt;
    if (run.checking || (ra != null && _clock().isBefore(ra))) return;
    run.checking = true;
    String? err;
    try {
      err = await checkLocationReady(ask: false).timeout(const Duration(seconds: 10));
    } on TimeoutException {
      err = 'timeout';
    } finally {
      run.checking = false;
    }
    if (err != null || !_alive(run) || _collecting || !_canRun(run) || !_checkExpiry()) return;
    issue = run.restingIssue;
    _startCollecting(run);
    notifyListeners();
    unawaited(_measure(run));
  }

  void _ensureTick() {
    if (!autoTimers || _tick != null) return;
    _tick = Timer.periodic(const Duration(seconds: 5), (_) => unawaited(tick()));
  }

  // ───── Dừng (kể cả khi mất mạng)

  /// Người dùng bấm Dừng: ngừng lấy vị trí NGAY trên máy, rồi gửi yêu cầu dừng; mất mạng → ghi nhớ, cảnh báo, gửi lại khi có mạng.
  Future<void> stop() async {
    final run = _run;
    if (run == null) {
      state = _restState;
      issue = LiveSendIssue.none;
      notifyListeners();
      return;
    }
    _queueStop(run.id, until: run.share.expiresLocal()); // ghi mã cần dừng trước khi xoá dấu phiên đang chạy
    _close(LiveSendState.stopping);
    notifyListeners();
    await _flush(run.id, force: true);
  }

  void _queueStop(String id, {required DateTime until, bool loud = true, bool unsure = false}) {
    final u = _user;
    if (u == null) return;
    _stops[id] ??= _PendingStop(id, until, owner: u, loud: loud, unsure: unsure);
    _saveStops();
    _ensureTick();
  }

  /// Gửi mọi yêu cầu dừng còn chờ ngay (người dùng bấm Thử lại / kết nối lại / mở lại app). Không bao giờ kèm toạ độ.
  Future<void> flushPendingStop() async {
    await Future.wait([for (final id in _stops.keys.toList()) _flush(id, force: true)]);
  }

  /// Tối đa một yêu cầu đang chạy cho mỗi mã; tự động thì giãn cách, [force] bỏ qua giãn cách. Trả về true khi máy chủ không còn phiên đó.
  Future<bool> _flush(String id, {bool force = false}) {
    final s = _stops[id];
    if (s == null) return Future.value(true);
    final flight = s.flight;
    if (flight != null) return flight;
    final now = _clock();
    if (!now.isBefore(s.until)) {
      _confirmStopped(s);
      return Future.value(true);
    }
    final next = s.next;
    if (!force && next != null && now.isBefore(next)) return Future.value(false);
    return s.flight = _sendStop(s).whenComplete(() => s.flight = null);
  }

  Future<bool> _sendStop(_PendingStop s) async {
    ApiException? error;
    var ok = false;
    try {
      await _api.post<dynamic>('/live-shares/${s.id}/stop').timeout(const Duration(seconds: 30));
      ok = true;
    } on ApiException catch (e) {
      error = e;
    } catch (_) {}
    if (_disposed) return true;
    if (!identical(_stops[s.id], s)) {
      // Đổi tài khoản / đã xác nhận bằng đường khác. Phản hồi tới muộn của chủ cũ vẫn là xác nhận thật (đã gửi bằng phiên của họ).
      final gone = ok || ((error?.status == 404 || error?.status == 410) && !s.unsure);
      final m = _parked[s.owner];
      if (gone && m != null && identical(m[s.id], s)) {
        m.remove(s.id);
        if (m.isEmpty) {
          _parked.remove(s.owner);
          _store.setMeta(_key('pendingStop', s.owner), null);
        }
        _afterParkedChange();
      }
      return true;
    }
    if (error?.status == 404 || error?.status == 410) {
      ok = true;
      if (s.unsure && ++s.absent < 3) {
        s.next = _clock().add(_backoff(s.absent, base: 15, cap: 60));
        return true;
      }
    }
    if (ok) {
      _confirmStopped(s);
      return true;
    }
    s.fails++;
    final wait = _backoff(s.fails, base: 10, cap: 60), ra = error?.retryAfter;
    s.next = _clock().add(ra != null && ra > wait ? ra : wait);
    if (!s.unsure) s.loud = true; // chắc chắn có phiên trên máy chủ → phải nói cho người dùng biết là chưa dừng xong
    if (_run == null && state != LiveSendState.ended) state = _restState;
    if (state == LiveSendState.stopping && (error == null || error.transient)) issue = LiveSendIssue.offline;
    notifyListeners();
    return false;
  }

  void _confirmStopped(_PendingStop s) {
    if (!identical(_stops[s.id], s)) return;
    _stops.remove(s.id);
    _saveStops();
    // Chỉ đổi trạng thái khi không có phiên khác đang chạy: dừng A xong không đụng cảnh báo của B.
    if (state == LiveSendState.stopping) {
      state = _restState;
      if (state == LiveSendState.idle) issue = LiveSendIssue.none;
    }
    notifyListeners();
  }

  /// Bỏ câu kết thúc (người dùng đóng thanh trạng thái).
  void dismissNote() {
    endedNote = null;
    if (_signedOutOwner != null) {
      _signedOutOwner = null;
      _saveIndex();
    }
    if (state == LiveSendState.ended) state = _restState;
    notifyListeners();
  }

  // ───── Vòng đời app: không bật chạy nền → thoát app là tạm dừng (báo người nhận), mở lại là tiếp tục.

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) => onLifecycle(state);

  @visibleForTesting
  void onLifecycle(AppLifecycleState s) {
    final run = _run;
    switch (s) {
      case AppLifecycleState.resumed:
        _inForeground = true;
        unawaited(flushPendingStop());
        if (run != null && _checkExpiry()) {
          run.nextPause = null;
          if (issue == LiveSendIssue.inBackground) issue = run.restingIssue;
          _startCollecting(run);
          notifyListeners();
          unawaited(_measure(run));
        }
      case AppLifecycleState.paused:
      case AppLifecycleState.hidden:
        if (!_inForeground) return;
        _inForeground = false;
        if (run != null && !_canRun(run)) {
          _stopCollecting();
          issue = LiveSendIssue.inBackground;
          unawaited(_pause(run, LivePause.background));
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
/// rời / bị xoá khỏi phòng (ConversationRemoved), chặn / huỷ kết bạn (RelationshipChanged), hết hạn (bộ hẹn giờ, không cần SignalR).
///
/// Thứ tự: mỗi lần tải và mỗi thay đổi nhận một số thứ tự ([_seq]). Phản hồi HTTP bắt đầu TRƯỚC một thay đổi không được đè lên thay đổi đó.
/// Phiên đã kết thúc được nhớ ([_ended]) để gói đến muộn không làm nó sống lại; mất quyền (rời phòng, chặn — có thể được cấp lại) thì khác:
/// gói sau đó chỉ được nhận khi máy chủ xác nhận qua API ([_verify]).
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
  bool _disposed = false;

  int _seq = 0;

  /// Lần gần nhất có bằng chứng phiên còn sống (sự kiện, hoặc lần tải có nó).
  final Map<String, int> _seen = {};

  /// Phiên đã kết thúc hẳn. Mã không dùng lại nên giữ qua lần kết nối lại; giới hạn số lượng.
  final Set<String> _ended = {};

  /// Mất quyền xem (có thể được cấp lại) → số thứ tự lúc mất.
  final Map<String, int> _lost = {}, _lostRooms = {}, _lostOwners = {};

  /// Lần tải mới nhất đã áp dụng: toàn bộ / từng phòng.
  int _allAt = 0;
  final Map<String, int> _roomAt = {};
  final Set<String> _verifying = {};
  Timer? _expiry;
  static const _maxMarks = 256;

  DateTime now() => _clock();

  /// Phiên còn hạn (theo đồng hồ máy chủ suy ra) — hết hạn mà chưa nhận sự kiện (offline) cũng không hiện.
  /// Phòng 1-1: thêm phiên "bạn bè chọn riêng" của người kia (không gồm phiên họ chia sẻ vào phòng khác) — như máy chủ.
  List<LiveShare> visible({String? conversationId}) => [
    for (final s in _byId.values)
      if ((conversationId == null || _inRoom(s, conversationId)) && !_expired(s)) s,
  ];

  final Map<String, Set<String>> _directOwners = {};

  bool _inRoom(LiveShare s, String room) => s.conversationId == room || (s.conversationId == null && (_directOwners[room]?.contains(s.ownerId) ?? false));
  bool _expired(LiveShare s) => liveViewerStatus(s, _clock()).state == LiveViewerState.ended;

  LiveShare? get(String id) => _byId[id];

  @override
  void dispose() {
    _disposed = true;
    _session.removeListener(_onSession);
    _realtime.removeListener(_onRealtime);
    _sub?.cancel();
    _expiry?.cancel();
    super.dispose();
  }

  void _onSession() {
    final u = _session.isLoggedIn ? _session.userId : null;
    if (u != _user) {
      _user = u;
      _ended.clear();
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
    generation++; // mọi phản hồi / xác nhận đang chờ của lượt trước bị bỏ
    _byId.clear();
    _directOwners.clear();
    for (final m in [_seen, _lost, _lostRooms, _lostOwners, _roomAt]) {
      m.clear();
    }
    _verifying.clear();
    _allAt = 0;
    _changed();
  }

  void _changed() {
    if (_disposed) return;
    _seen.removeWhere((id, _) => !_byId.containsKey(id));
    // Hết hạn phải tự biến mất (kể cả số đếm) khi mất SignalR: hẹn đúng phiên hết hạn sớm nhất.
    _expiry?.cancel();
    _expiry = null;
    if (_byId.isNotEmpty) {
      final t = _clock();
      final left = _byId.values.map((s) => s.expiresLocal().difference(t)).reduce((a, b) => a < b ? a : b) + const Duration(milliseconds: 50);
      const least = Duration(milliseconds: 100);
      _expiry = Timer(left < least ? least : left, () {
        final n = _byId.length;
        _byId.removeWhere((_, s) => _expired(s));
        _byId.length == n ? _armAgain() : _changed();
      });
    }
    notifyListeners();
  }

  /// Bộ hẹn giờ chạy sớm hơn giờ máy (giờ bị chỉnh lùi): thử lại sau 1 phút, không báo gì.
  void _armAgain() => _expiry = Timer(const Duration(minutes: 1), _changed);

  static void _mark(Map<String, int> m, String id, int seq) {
    m.remove(id);
    m[id] = seq;
    if (m.length > _maxMarks) m.remove(m.keys.first);
  }

  /// Bỏ các phiên khớp [test]; trả về mã đã bỏ.
  List<String> _remove(bool Function(LiveShare s) test) {
    final ids = [
      for (final s in _byId.values)
        if (test(s)) s.id,
    ];
    ids.forEach(_byId.remove);
    if (ids.isNotEmpty) _changed();
    return ids;
  }

  /// [inc] không cũ hơn [cur]? Trong một phiên, điểm chỉ tiến; cùng một điểm thì chỉ có thể chuyển sang (hoặc đổi lý do) tạm dừng —
  /// muốn hết tạm dừng phải có điểm mới. Vì vậy không cần tin thứ tự gói đến.
  static bool _newer(LiveShare inc, LiveShare cur) {
    final a = inc.pointAt, b = cur.pointAt;
    if (a != b) return b == null || (a != null && a.isAfter(b));
    final p = inc.pausedAt, q = cur.pausedAt;
    return q == null || (p != null && !p.isBefore(q));
  }

  /// Phiên thuộc diện vừa mất quyền: chưa xác nhận lại thì không hiện.
  bool _doubtful(LiveShare s) =>
      !_byId.containsKey(s.id) && (_lost.containsKey(s.id) || _lostRooms.containsKey(s.conversationId) || _lostOwners.containsKey(s.ownerId));

  /// Mất quyền SAU thời điểm [at]?
  bool _lostSince(LiveShare s, int at) => (_lost[s.id] ?? 0) > at || (_lostRooms[s.conversationId] ?? 0) > at || (_lostOwners[s.ownerId] ?? 0) > at;

  bool _put(LiveShare s, int at) {
    if (_ended.contains(s.id) || _expired(s) || _lostSince(s, at)) return false;
    _lost.remove(s.id);
    final cur = _byId[s.id];
    if ((_seen[s.id] ?? 0) < at) _seen[s.id] = at;
    if (cur != null && !_newer(s, cur)) return false;
    _byId[s.id] = s;
    return true;
  }

  @visibleForTesting
  void onEvent(RtEvent e) {
    if (_user == null) return;
    switch (e.method) {
      case 'LiveShareUpdated':
        final s = LiveShare.tryParse(e.data, receivedAt: _clock());
        if (s == null || _ended.contains(s.id)) return;
        if (_doubtful(s)) {
          unawaited(_verify(s.id));
        } else if (_put(s, ++_seq)) {
          _changed();
        }
      case 'LiveShareEnded':
        final id = e.data['id'];
        if (id is! String) return;
        if (e.data['reason'] == null) {
          _mark(_lost, id, ++_seq); // chỉ mình mất quyền; phiên có thể vẫn chạy với người khác
        } else {
          _ended.add(id);
          if (_ended.length > _maxMarks) _ended.remove(_ended.first);
        }
        _remove((s) => s.id == id);
      case 'ConversationRemoved':
        final cid = e.data['conversationId'];
        if (cid is! String) return;
        _mark(_lostRooms, cid, ++_seq);
        _directOwners.remove(cid);
        _remove((s) => s.conversationId == cid);
      case 'RelationshipChanged':
        final uid = e.data['userId'];
        if (uid is! String) return;
        _mark(_lostOwners, uid, ++_seq);
        // Sự kiện không nói quan hệ đổi thế nào: ẩn ngay, phiên nào còn quyền (vd. trong nhóm chung) thì máy chủ xác nhận và hiện lại.
        for (final id in _remove((s) => s.ownerId == uid)) {
          unawaited(_verify(id));
        }
    }
  }

  /// Hỏi lại máy chủ (kiểm quyền + hạn) trước khi hiện lại một phiên từng mất quyền.
  Future<void> _verify(String id) async {
    if (!_verifying.add(id)) return;
    final gen = generation, at = ++_seq, sent = _clock();
    try {
      final s = LiveShare.tryParse(await _api.get<dynamic>('/live-shares/$id'), receivedAt: sent);
      if (gen == generation && !_disposed && s != null && _put(s, at)) _changed();
    } catch (_) {
      // 404 = không còn quyền / đã dừng; lỗi mạng: giữ ẩn, gói sau sẽ hỏi lại.
    } finally {
      if (gen == generation) _verifying.remove(id);
    }
  }

  /// Lần tải mới nhất đã áp dụng có phạm vi gồm [s].
  int _loadedAt(LiveShare s) {
    var at = _allAt;
    for (final e in _roomAt.entries) {
      if (e.value > at && _inRoom(s, e.key)) at = e.value;
    }
    return at;
  }

  /// Tải lại (mở phòng / bản đồ / sau khi kết nối lại). [conversationId] → chỉ phòng đó (403 → bỏ mọi phiên của phòng).
  Future<List<LiveShare>> load({String? conversationId, Set<String> directOwners = const {}}) async {
    final gen = generation, at = ++_seq, sent = _clock();
    final List<dynamic> r;
    try {
      r = await _api.get<List<dynamic>>('/live-shares/visible', query: {'conversationId': ?conversationId});
    } on ApiException catch (e) {
      if (gen == generation && !_disposed && e.status == 403 && conversationId != null && at > (_roomAt[conversationId] ?? 0)) {
        _roomAt[conversationId] = at;
        _mark(_lostRooms, conversationId, at);
        _remove((s) => s.conversationId == conversationId);
      }
      rethrow;
    }
    if (gen != generation || _disposed) return const []; // tài khoản / kết nối trước
    if (conversationId != null) {
      if (at < (_roomAt[conversationId] ?? 0)) return visible(conversationId: conversationId); // đã có lần tải mới hơn của phòng này
      if (directOwners.isNotEmpty) _directOwners[conversationId] = directOwners;
      if ((_lostRooms[conversationId] ?? at) < at) _lostRooms.remove(conversationId); // máy chủ vừa xác nhận còn ở phòng
    }
    final list = [for (final x in r) ?LiveShare.tryParse(x, receivedAt: sent)];
    final ids = {for (final s in list) s.id};
    // Phiên trong phạm vi mà phản hồi không có (mất quyền / đã dừng) → bỏ, trừ khi có tin mới hơn lần tải này.
    _byId.removeWhere((id, s) => !ids.contains(id) && (conversationId == null || _inRoom(s, conversationId)) && (_seen[id] ?? 0) < at && _loadedAt(s) < at);
    for (final s in list) {
      if (!_byId.containsKey(s.id) && _loadedAt(s) > at) continue; // lần tải mới hơn đã không còn phiên này
      _put(s, at);
    }
    if (conversationId == null) {
      if (at > _allAt) _allAt = at;
    } else {
      _roomAt[conversationId] = at;
    }
    _changed();
    return visible(conversationId: conversationId);
  }
}
