import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

import '../core/config.dart';
import 'app_update_net_stub.dart' if (dart.library.io) 'app_update_net_io.dart' as net;
import 'local_store.dart';

/// Cài đặt → Cập nhật ứng dụng (Android phân phối APK trực tiếp).
/// Luồng: kiểm tra manifest (máy chủ phát hành chốt lúc build) → tải APK theo luồng vào thư mục riêng của app
/// → đối chiếu SHA-256 / dung lượng / package / versionCode / chứng chỉ ký → mở trình cài Android (người dùng xác nhận).
/// Chỉ chạy khi người dùng bấm; lỗi ở đâu thì app vẫn dùng bình thường và có thể thử lại.

/// Bản phát mới nhất đọc từ GET /api/v1/app-updates/android/latest.
@immutable
class AndroidRelease {
  const AndroidRelease({
    required this.versionCode,
    required this.versionName,
    required this.downloadUrl,
    required this.sizeBytes,
    required this.sha256,
    required this.publishedAt,
    this.releaseNotes,
    this.abi,
  });
  final int versionCode;
  final String versionName;
  final Uri downloadUrl;
  final int sizeBytes;
  final String sha256;
  final DateTime? publishedAt;
  final String? releaseNotes;

  /// APK riêng cho ABI này (nhẹ hơn); null = APK universal.
  final String? abi;
}

/// Bản đang cài (đọc từ PackageManager — nguồn duy nhất đáng tin về versionCode / chữ ký).
@immutable
class InstalledApp {
  const InstalledApp({required this.packageName, required this.versionCode, required this.versionName, required this.certSha256, this.abis = const []});
  final String packageName;
  final int versionCode;
  final String versionName;
  final List<String> certSha256;

  /// Build.SUPPORTED_ABIS (thứ tự ưu tiên của hệ điều hành).
  final List<String> abis;
}

/// Kết quả đọc APK đã tải (native).
@immutable
class ApkInfo {
  const ApkInfo({required this.sha256, required this.size, this.packageName, this.versionCode, this.certSha256 = const []});
  final String sha256;
  final int size;
  final String? packageName;
  final int? versionCode;
  final List<String> certSha256;
}

class UpdateException implements Exception {
  const UpdateException(this.message, {this.retryable = true});
  final String message;
  final bool retryable;
  @override
  String toString() => message;
}

final _hex64 = RegExp(r'^[0-9a-f]{64}$');

/// URL được phép tải: HTTPS (http chỉ khi bản debug) và host nằm trong danh sách tin cậy chốt lúc build.
bool isTrustedUpdateUrl(Uri u, {Set<String>? hosts, bool? allowHttp}) {
  final okScheme = u.scheme == 'https' || (u.scheme == 'http' && (allowHttp ?? AppConfig.updateAllowsHttp));
  return okScheme && u.host.isNotEmpty && (hosts ?? AppConfig.trustedUpdateHosts()).contains(u.host.toLowerCase()) && u.userInfo.isEmpty;
}

/// Đọc payload manifest. `data == null` → chưa có bản phát. Trường thiếu / sai kiểu / URL không tin cậy → lỗi.
/// [abis]: ABI máy hỗ trợ theo thứ tự ưu tiên → dùng APK theo ABI đầu tiên có trong `artifacts` (cùng versionCode,
/// nhẹ hơn); artifact lỗi / không có ABI phù hợp → APK universal.
AndroidRelease? parseRelease(Object? body, Uri manifestUrl, {List<String> abis = const [], Set<String>? hosts, bool? allowHttp}) {
  if (body is! Map || body['success'] != true) throw const UpdateException('Máy chủ trả dữ liệu cập nhật không hợp lệ');
  final d = body['data'];
  if (d == null) return null;
  if (d is! Map) throw const UpdateException('Máy chủ trả dữ liệu cập nhật không hợp lệ');
  final vc = d['versionCode'], name = d['versionName'], url = d['downloadUrl'], size = d['sizeBytes'], sha = d['sha256'];
  if (vc is! int || vc <= 0 || name is! String || name.isEmpty || url is! String || size is! int || size <= 0 || sha is! String) {
    throw const UpdateException('Thông tin bản cập nhật thiếu hoặc sai định dạng');
  }
  final hash = sha.toLowerCase();
  if (!_hex64.hasMatch(hash)) throw const UpdateException('Mã kiểm tra (SHA-256) của bản cập nhật không hợp lệ');
  final download = manifestUrl.resolve(url);
  if (!isTrustedUpdateUrl(download, hosts: hosts, allowHttp: allowHttp)) {
    throw const UpdateException('Địa chỉ tải bản cập nhật không thuộc máy chủ phát hành tin cậy', retryable: false);
  }
  final notes = d['releaseNotes'];
  final published = d['publishedAt'];
  var pick = (url: download, size: size, sha: hash, abi: null as String?);
  final arts = d['artifacts'];
  if (arts is List && abis.isNotEmpty) {
    final byAbi = <String, ({Uri url, int size, String sha})>{};
    for (final a in arts) {
      if (a is! Map) continue;
      final abi = a['abi'], aUrl = a['downloadUrl'], aSize = a['sizeBytes'], aSha = a['sha256'];
      if (abi is! String || aUrl is! String || aSize is! int || aSize <= 0 || aSha is! String) continue;
      final h = aSha.toLowerCase();
      final u = manifestUrl.resolve(aUrl);
      if (!_hex64.hasMatch(h) || !isTrustedUpdateUrl(u, hosts: hosts, allowHttp: allowHttp)) continue;
      byAbi[abi] = (url: u, size: aSize, sha: h);
    }
    for (final abi in abis) {
      final a = byAbi[abi];
      if (a != null) {
        pick = (url: a.url, size: a.size, sha: a.sha, abi: abi);
        break;
      }
    }
  }
  return AndroidRelease(
    versionCode: vc,
    versionName: name,
    downloadUrl: pick.url,
    sizeBytes: pick.size,
    sha256: pick.sha,
    publishedAt: published is String ? DateTime.tryParse(published)?.toLocal() : null,
    releaseNotes: notes is String && notes.trim().isNotEmpty ? notes.trim() : null,
    abi: pick.abi,
  );
}

/// Kiểm tra APK trước khi mở trình cài. Trả câu lỗi (null = đạt).
String? verifyApk(ApkInfo apk, AndroidRelease release, InstalledApp installed) {
  if (apk.size != release.sizeBytes) return 'Dung lượng tệp tải về khác thông tin bản phát';
  if (apk.sha256.toLowerCase() != release.sha256) return 'Tệp tải về không khớp mã kiểm tra SHA-256 — có thể bị hỏng khi tải';
  if (apk.packageName == null) return 'Tệp tải về không phải APK hợp lệ';
  if (apk.packageName != installed.packageName) return 'APK thuộc ứng dụng khác (${apk.packageName})';
  if (apk.versionCode != release.versionCode) return 'Phiên bản trong APK (${apk.versionCode}) khác thông tin bản phát (${release.versionCode})';
  if (apk.versionCode! <= installed.versionCode) return 'APK không mới hơn bản đang cài';
  // Chữ ký: chứng chỉ hiện tại của bản đang cài phải nằm trong chứng chỉ (hoặc lịch sử xoay khoá) của APK.
  // Thiết bị không đọc được chứng chỉ từ tệp (hiếm) → để trình cài Android kiểm, nó luôn từ chối chữ ký khác.
  if (installed.certSha256.isNotEmpty && apk.certSha256.isNotEmpty && !apk.certSha256.contains(installed.certSha256.last)) {
    return 'APK được ký bằng khoá khác bản đang cài — Android sẽ không cho cài đè. Hãy báo quản trị viên.';
  }
  return null;
}

String formatBytes(int b) {
  if (b >= 1024 * 1024) return '${(b / (1024 * 1024)).toStringAsFixed(1).replaceAll('.', ',')} MB';
  if (b >= 1024) return '${(b / 1024).round()} KB';
  return '$b B';
}

enum UpdatePhase { idle, checking, upToDate, available, downloading, verifying, ready, installing, error }

/// Bộ điều khiển dùng chung (một phiên tải tại một thời điểm, sống qua việc đóng/mở màn Cài đặt).
class AppUpdater extends ChangeNotifier {
  AppUpdater(this._store);
  final LocalStore _store;

  static const _channel = MethodChannel('vn.lht.lht_money/app_update');
  static const _pendingKey = 'appUpdate.pending';
  static const _doneKey = 'appUpdate.done';

  /// Mục chỉ có trên Android phân phối trực tiếp.
  static bool get supported => !kIsWeb && defaultTargetPlatform == TargetPlatform.android && AppConfig.directApkChannel;

  UpdatePhase phase = UpdatePhase.idle;
  InstalledApp? installed;
  AndroidRelease? release;
  int received = 0;
  String? error;
  bool errorRetryable = true;

  /// Phải bật "Cho phép cài từ nguồn này" trước khi mở trình cài.
  bool needsPermission = false;

  /// Thông báo nhẹ (VD đã huỷ cài) hiện dưới thẻ trạng thái.
  String? note;

  net.ApkDownload? _download;
  String? _apkPath;
  bool _handlerSet = false;
  DateTime _lastTick = DateTime.fromMillisecondsSinceEpoch(0);

  double get progress => release == null || release!.sizeBytes == 0 ? 0 : (received / release!.sizeBytes).clamp(0, 1);
  bool get busy => phase == UpdatePhase.checking || phase == UpdatePhase.downloading || phase == UpdatePhase.verifying;

  /// Lần cập nhật thành công gần nhất (ghi lúc mở app sau khi cài xong).
  String? get lastSuccess => _store.meta(_doneKey);

  void _set(UpdatePhase p, {String? err, bool retryable = true}) {
    phase = p;
    error = err;
    errorRetryable = retryable;
    notifyListeners();
  }

  void _ensureHandler() {
    if (_handlerSet) return;
    _handlerSet = true;
    _channel.setMethodCallHandler((call) async {
      if (call.method != 'onInstallStatus') return;
      final args = Map<String, dynamic>.from(call.arguments as Map);
      _onInstallStatus(args['status'] as String? ?? 'failure', args['message'] as String?);
    });
  }

  Future<InstalledApp> _installed() async {
    final m = Map<String, dynamic>.from(await _channel.invokeMethod<Map>('installed') ?? const {});
    return installed = InstalledApp(
      packageName: m['packageName'] as String,
      versionCode: (m['versionCode'] as num).toInt(),
      versionName: m['versionName'] as String? ?? '',
      certSha256: [for (final c in (m['certSha256'] as List? ?? const [])) c as String],
      abis: [for (final a in (m['abis'] as List? ?? const [])) a as String],
    );
  }

  /// Mở màn: đọc bản đang cài (để hiện phiên bản) — không gọi mạng.
  Future<void> load() async {
    if (!supported) return;
    _ensureHandler();
    try {
      await _installed();
      notifyListeners();
    } catch (_) {}
  }

  Future<void> check() async {
    if (!supported || busy || phase == UpdatePhase.installing) return;
    _ensureHandler();
    note = null;
    needsPermission = false;
    _set(UpdatePhase.checking);
    try {
      final app = await _installed();
      final manifest = Uri.parse(AppConfig.updateBaseUrl()).resolve('/api/v1/app-updates/android/latest');
      final body = await net.fetchJson(manifest, trusted: isTrustedUpdateUrl);
      final r = parseRelease(body, manifest, abis: app.abis);
      if (r == null || r.versionCode <= app.versionCode) {
        release = null;
        _set(UpdatePhase.upToDate);
        unawaited(net.cleanUpdateDir(keepVersionCode: null));
        return;
      }
      // Bản / tệp khác bản đang tải dở → bỏ tệp cũ
      if (release?.versionCode != r.versionCode || release?.sha256 != r.sha256) {
        received = 0;
        _apkPath = null;
      }
      release = r;
      _set(UpdatePhase.available);
    } on UpdateException catch (e) {
      _set(UpdatePhase.error, err: e.message, retryable: e.retryable);
    } catch (e) {
      _set(UpdatePhase.error, err: net.describeError(e));
    }
  }

  static const _hiddenKey = 'appUpdate.hiddenVersion';
  DateTime? _lastBackgroundCheck;

  /// Kiểm tra ngầm khi mở / quay lại app (thanh báo ở Tổng quan): mỗi lần mở app một lần, đang mở thì tối đa một lần mỗi [every];
  /// im lặng khi lỗi mạng. Chỉ một yêu cầu JSON nhỏ — không tải APK, không ghi đĩa.
  Future<void> checkInBackground({Duration every = const Duration(hours: 6)}) async {
    if (!supported || busy || phase != UpdatePhase.idle && phase != UpdatePhase.upToDate) return;
    final now = DateTime.now();
    final last = _lastBackgroundCheck;
    if (last != null && now.difference(last) < every && !now.isBefore(last)) return;
    _lastBackgroundCheck = now;
    await check();
    if (phase == UpdatePhase.error) _set(UpdatePhase.idle); // lỗi mạng khi chạy ngầm: không báo, lần sau thử lại
  }

  /// Có bản mới mà người dùng chưa ẩn thanh báo cho bản đó (đang tải / đã tải xong cũng tính).
  bool get showBanner {
    final r = release;
    if (r == null) return false;
    const shown = {UpdatePhase.available, UpdatePhase.downloading, UpdatePhase.verifying, UpdatePhase.ready};
    if (!shown.contains(phase)) return false;
    return _store.meta(_hiddenKey) != '${r.versionCode}' || phase != UpdatePhase.available;
  }

  /// Ẩn thanh báo cho bản này (bản mới hơn sẽ báo lại). Vẫn cập nhật được trong Cài đặt.
  void hideBanner() {
    final r = release;
    if (r == null) return;
    _store.setMeta(_hiddenKey, '${r.versionCode}');
    notifyListeners();
  }

  /// Bỏ qua lần này (không tải).
  void dismiss() {
    if (busy) return;
    note = null;
    _set(UpdatePhase.idle);
  }

  /// Đang trong download() (kể cả đoạn chuẩn bị trước khi phase = downloading). Đặt ĐỒNG BỘ trước await đầu tiên:
  /// bấm "Tải" nhanh 2 lần không mở 2 lượt tải cùng ghi một tệp .part.
  bool _downloadActive = false;
  bool _cancelRequested = false;

  @visibleForTesting
  bool get downloadActive => _downloadActive;

  Future<void> download() async {
    final r = release;
    if (r == null || _downloadActive || phase == UpdatePhase.downloading || phase == UpdatePhase.verifying || phase == UpdatePhase.installing) return;
    _downloadActive = true;
    _cancelRequested = false;
    note = null;
    needsPermission = false;
    try {
      final free = (await _channel.invokeMethod<num>('freeBytes'))?.toInt();
      // Cần chỗ cho tệp tải về + bản giải nén khi cài (≈ gấp đôi) + biên an toàn
      if (free != null && free < r.sizeBytes * 2 + 50 * 1024 * 1024) {
        _set(
          UpdatePhase.error,
          err: 'Máy còn ${formatBytes(free)} trống — cần khoảng ${formatBytes(r.sizeBytes * 2 + 50 * 1024 * 1024)}. Hãy giải phóng dung lượng rồi thử lại.',
        );
        return;
      }
      if (_cancelRequested) throw net.DownloadCancelled();
      await net.cleanUpdateDir(keepVersionCode: r.versionCode, keepSha256: r.sha256);
      if (_cancelRequested) throw net.DownloadCancelled();
      final d = _download = net.ApkDownload(r.downloadUrl, r.versionCode, r.sizeBytes, r.sha256, trusted: isTrustedUpdateUrl);
      received = await d.existingBytes();
      if (_cancelRequested) d.cancel();
      _set(UpdatePhase.downloading);
      final path = await d.run((got) {
        received = got;
        final now = DateTime.now();
        // Vẽ lại tối đa ~8 lần/giây — đủ mượt mà không tốn CPU
        if (now.difference(_lastTick).inMilliseconds >= 120) {
          _lastTick = now;
          notifyListeners();
        }
      });
      _download = null;
      received = r.sizeBytes;
      await _verify(path);
    } on net.DownloadCancelled {
      _download = null;
      received = 0;
      note = 'Đã huỷ tải.';
      _set(UpdatePhase.available);
    } on UpdateException catch (e) {
      _download = null;
      _set(UpdatePhase.error, err: e.message, retryable: e.retryable);
    } catch (e) {
      _download = null;
      _set(UpdatePhase.error, err: '${net.describeError(e)} Phần đã tải được giữ lại để tải tiếp.');
    } finally {
      _downloadActive = false;
    }
  }

  /// Huỷ tải: dừng kết nối và xoá tệp dở. Bấm huỷ khi còn đang chuẩn bị (chưa mở kết nối) cũng có tác dụng.
  void cancelDownload() {
    if (_downloadActive) _cancelRequested = true;
    _download?.cancel();
  }

  Future<void> _verify(String path) async {
    final r = release!;
    _set(UpdatePhase.verifying);
    final app = await _installed();
    final m = Map<String, dynamic>.from(await _channel.invokeMethod<Map>('inspect', {'path': path}) ?? const {});
    final apk = ApkInfo(
      sha256: m['sha256'] as String? ?? '',
      size: (m['size'] as num?)?.toInt() ?? -1,
      packageName: m['packageName'] as String?,
      versionCode: (m['versionCode'] as num?)?.toInt(),
      certSha256: [for (final c in (m['certSha256'] as List? ?? const [])) c as String],
    );
    final problem = verifyApk(apk, r, app);
    if (problem != null) {
      await net.deleteFile(path); // tệp sai thì không giữ lại
      _apkPath = null;
      received = 0;
      _set(UpdatePhase.error, err: problem, retryable: apk.sha256 != r.sha256 || apk.size != r.sizeBytes);
      return;
    }
    _apkPath = path;
    _set(UpdatePhase.ready);
    await install();
  }

  /// Mở trình cài Android. Thiếu quyền cài từ nguồn này → giải thích, chờ người dùng mở cài đặt hệ thống.
  Future<void> install() async {
    final path = _apkPath;
    if (path == null || release == null) return;
    note = null;
    final can = await _channel.invokeMethod<bool>('canInstall') ?? false;
    if (!can) {
      needsPermission = true;
      _set(UpdatePhase.ready);
      return;
    }
    needsPermission = false;
    if (!await net.fileExists(path)) {
      _apkPath = null;
      _set(UpdatePhase.available);
      return;
    }
    _store.setMeta(_pendingKey, '${release!.versionCode}|${release!.versionName}');
    _set(UpdatePhase.installing);
    try {
      await _channel.invokeMethod('install', {'path': path});
    } on PlatformException catch (e) {
      _set(UpdatePhase.error, err: 'Không mở được trình cài đặt: ${e.message ?? e.code}');
    }
  }

  Future<void> openInstallSettings() => _channel.invokeMethod('openInstallSettings');

  /// Quay lại app (từ cài đặt hệ thống / trình cài) → xem lại quyền.
  Future<void> onResume() async {
    if (!supported || phase != UpdatePhase.ready || !needsPermission) return;
    final can = await _channel.invokeMethod<bool>('canInstall') ?? false;
    if (can) {
      needsPermission = false;
      note = 'Đã cho phép — bấm Cài đặt để tiếp tục.';
      notifyListeners();
    }
  }

  void _onInstallStatus(String status, String? message) {
    switch (status) {
      case 'pendingUser':
        _set(UpdatePhase.installing);
      case 'success':
        note = 'Đã cài xong.';
        _set(UpdatePhase.installing);
      case 'aborted':
        _store.setMeta(_pendingKey, null);
        note = 'Đã huỷ cài đặt. LinTin vẫn dùng bản hiện tại — có thể cài lại bất cứ lúc nào.';
        _set(_apkPath == null ? UpdatePhase.available : UpdatePhase.ready);
      default:
        _store.setMeta(_pendingKey, null);
        final why = switch (status) {
          'conflict' => 'Android từ chối cài đè (khác chữ ký hoặc xung đột với bản đang cài).',
          'incompatible' => 'Bản cập nhật không tương thích với máy này.',
          'invalid' => 'Tệp cài đặt không hợp lệ.',
          'storage' => 'Không đủ dung lượng để cài.',
          'blocked' => 'Cài đặt bị chặn bởi chính sách của máy.',
          _ => 'Cài đặt không thành công.',
        };
        _set(UpdatePhase.error, err: message == null || message.isEmpty ? why : '$why ($message)');
    }
  }

  /// Gọi lúc mở app: nếu vừa cài xong bản đã chờ → ghi nhận thành công, dọn tệp tải. Không gọi mạng.
  static Future<void> onLaunch(LocalStore store) async {
    if (!supported) return;
    final pending = store.meta(_pendingKey);
    try {
      final m = Map<String, dynamic>.from(await _channel.invokeMethod<Map>('installed') ?? const {});
      final vc = (m['versionCode'] as num).toInt();
      if (pending != null) {
        final want = int.tryParse(pending.split('|').first) ?? 0;
        if (vc >= want) {
          store.setMeta(_doneKey, '${m['versionName'] ?? ''}|$vc|${DateTime.now().toIso8601String()}');
          store.setMeta(_pendingKey, null);
        }
      }
      await net.cleanUpdateDir(installedVersionCode: vc);
    } catch (_) {}
  }
}
