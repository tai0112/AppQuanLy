import 'dart:async';
import 'dart:convert';
import 'dart:math';

import 'package:connectivity_plus/connectivity_plus.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart' show AppLifecycleListener;

import '../core/config.dart';
import 'api.dart';
import 'limits.dart';
import 'local_store.dart';
import 'logic.dart';
import 'map/favorite_places.dart';
import 'models.dart' show AttachmentOwner;
import 'post_draft.dart';
import 'seed.dart';

enum SyncState { idle, syncing, offline, error, localOnly }

/// Đồng bộ offline-first:
///  1. Upload ảnh đang chờ (tệp ảnh vẫn giữ trên máy)
///  2. Đẩy bản ghi đã sửa (push) → bỏ cờ "dirty"
///  3. Gửi bài viết / tin nhắn soạn lúc offline (outbox)
///  4. Lấy thay đổi từ server (pull) theo mốc thời gian
///  5. Tải về các ảnh còn thiếu trên máy, dọn tệp ảnh không còn dùng
/// Tự động đồng bộ (mặc định bật, cài đặt riêng từng máy): chạy khi mở app, có mạng trở lại, sau khi sửa dữ liệu (chờ 1,5s),
/// mỗi 60s, khi server báo SyncHint. Tắt → dữ liệu chỉ lưu trên máy, chỉ đồng bộ khi người dùng bấm "Đồng bộ"
/// (bài viết / tin nhắn vẫn gửi ngay vì là chức năng trực tuyến).
class SyncEngine extends ChangeNotifier {
  SyncEngine(this.store, this.api);

  final LocalStore store;
  final ApiClient api;

  SyncState state = SyncState.idle;
  String? lastError;
  DateTime? lastSyncedAt;
  bool _running = false;

  /// Bảng mới máy chủ chưa biết (bị từ chối "unknown_entity") — không gửi lại trong phiên này. Xem [E.optional].
  final _unsupported = <String>{};

  /// Yêu cầu đến lúc đang bận → gộp thành tối đa MỘT lượt kế tiếp. Lượt đó chỉ là "thủ công" nếu thật sự có yêu cầu thủ công đang chờ;
  /// forceFull gộp riêng bằng OR. Đọc rồi xoá ngay trước khi chạy.
  bool _queued = false;
  bool _queuedManual = false;
  bool _queuedForce = false;
  Timer? _queuedTimer;
  bool _disposed = false;
  Timer? _debounce;
  DateTime? _debounceDue;

  /// Hẹn giờ thử lại RIÊNG (không dùng chung với gom thay đổi / lượt chờ): luôn ở mốc hợp lệ sớm nhất của ảnh và hàng đợi.
  Timer? _retryTimer;
  DateTime? _retryDue;
  Timer? _timer;
  StreamSubscription<List<ConnectivityResult>>? _conn;

  /// Phát sự kiện khi bài viết/tin nhắn trong outbox được gửi (để màn hình làm mới).
  final _sent = StreamController<({String kind, Map<String, dynamic> result})>.broadcast();
  Stream<({String kind, Map<String, dynamic> result})> get outboxSent => _sent.stream;

  /// Tin nhắn bị máy chủ từ chối (hết quyền, bị chặn…): giữ lại dạng "message_failed" để người dùng Gửi lại / Hủy,
  /// không âm thầm bỏ mất tin. Phát (id, conversationId, lý do).
  final _failed = StreamController<({String id, String? conversationId, String message})>.broadcast();
  Stream<({String id, String? conversationId, String message})> get outboxFailed => _failed.stream;

  /// Tự động đồng bộ (lưu riêng trên máy này).
  bool get autoSync => store.meta('autoSync') != '0';

  set autoSync(bool v) {
    store.setMeta('autoSync', v ? null : '0');
    notifyListeners();
    _armRetry(); // tắt → bỏ mốc của ảnh (chỉ còn bài / tin); bật → hẹn lại cả ảnh
    if (v) schedule(const Duration(milliseconds: 200));
  }

  /// Ảnh tải về trong lần đồng bộ đang chạy: (đã xong, tổng).
  (int, int)? fileProgress;

  /// Ảnh đang được tải lên (để từng ảnh hiện trạng thái "đang tải") — ảnh bắt đầu gần nhất; đủ danh sách ở [uploadProgress].
  String? uploadingFileId;

  /// Tiến độ từng ảnh đang tải lên (0..1), tối đa [ClientLimits.uploadConcurrency] ảnh cùng lúc.
  final Map<String, double> uploadProgress = {};

  /// Đỉnh số ảnh tải lên song song (chỉ để test).
  @visibleForTesting
  int debugPeakUploads = 0;

  /// Giãn gửi tin ≤ 5 / giây (cả hàng đợi lẫn chuyển tiếp) — khớp chính sách chat.send của máy chủ.
  RateGate chatGate = RateGate(ClientLimits.chatSendsPerSecond, const Duration(seconds: 1));

  AppLifecycleListener? _lifecycle;

  /// Đồng hồ của bộ đồng bộ (test thay bằng đồng hồ giả).
  @visibleForTesting
  DateTime Function() now = DateTime.now;

  /// Tạo hẹn giờ một lần (test thay bằng hẹn giờ giả chạy theo đồng hồ giả).
  @visibleForTesting
  Timer Function(Duration, void Function()) newTimer = Timer.new;

  /// [platformHooks] = false (chỉ test): không tạo timer định kỳ / theo dõi mạng của nền tảng.
  void start({@visibleForTesting bool platformHooks = true}) {
    PublicLimits.loadCached(store);
    store.onLocalChange = schedule;
    if (platformHooks) {
      // App trở lại foreground → làm mới giới hạn công khai nếu bản đang dùng đã cũ (không chặn gì).
      _lifecycle = AppLifecycleListener(onResume: refreshLimits);
      _timer = Timer.periodic(AppConfig.syncInterval, (_) => _autoRun());
      _conn = Connectivity().onConnectivityChanged.listen((r) {
        if (r.any((x) => x != ConnectivityResult.none)) schedule(const Duration(milliseconds: 300));
      });
    }
    _armRetry(); // khôi phục lịch thử lại của hàng đợi còn lưu từ lần chạy trước
    refreshLimits(); // đầu phiên: dùng ngay bản đã lưu, làm mới ngầm
    _autoRun();
  }

  /// Làm mới giới hạn công khai khi cần (cache 5 phút, nghỉ 30 s sau lỗi, dùng chung request đang bay). Không bao giờ chặn đồng bộ.
  void refreshLimits() {
    if (!_disposed && api.isLoggedIn) unawaited(PublicLimits.refresh(api, store));
  }

  @override
  void dispose() {
    _disposed = true;
    _timer?.cancel();
    _debounce?.cancel();
    _conn?.cancel();
    _lifecycle?.dispose();
    _clearQueued();
    _cancelRetry();
    super.dispose();
  }

  /// Đổi phiên người dùng (đăng nhập tài khoản khác / đăng xuất / xoá tài khoản): bỏ các lượt đang chờ của phiên cũ.
  void resetSession() {
    _unsupported.clear();
    _debounce?.cancel();
    _clearQueued();
    _cancelRetry();
    PublicLimits.resetSession(); // phản hồi /limits của phiên cũ không ghi đè phiên mới
  }

  void _cancelRetry() {
    _retryTimer?.cancel();
    _retryTimer = null;
    _retryDue = null;
  }

  /// Mốc thử lại sớm nhất trong các mục ĐỦ ĐIỀU KIỆN cho lượt tự động (null = không có):
  ///  - ảnh: còn chờ, chưa bị từ chối / hết lượt thử; chỉ tính khi bật tự động đồng bộ (tắt → lượt tự động không tải ảnh rời);
  ///  - bài / tin: chỉ mục ĐẦU của mỗi làn (tin sau chờ tin trước cùng phòng — mốc riêng của nó không đánh thức gì, tránh hẹn 0 ms lặp).
  @visibleForTesting
  DateTime? get nextRetryAt {
    DateTime? best;
    void consider(DateTime? at) {
      if (at != null && (best == null || at.isBefore(best!))) best = at;
    }

    if (autoSync) {
      for (final f in store.pendingUploads()) {
        if (store.uploadError(f.id) == null) consider(store.uploadRetry(f.id).at);
      }
    }
    final retry = _retryItems();
    final lanes = <String>{};
    for (final item in store.outbox()) {
      if (item.kind == 'message_failed') continue;
      if (!lanes.add(_lane(item))) continue;
      consider(DateTime.tryParse(retry[item.id]?['at'] as String? ?? ''));
    }
    return best;
  }

  /// Mốc đã quá hạn mà lượt vừa chạy chưa xử lý (vd mất mạng giữa chừng) → hẹn sau ít nhất ngần này, không bao giờ 0 ms lặp.
  static const _overdueGap = Duration(seconds: 1);

  /// Tính lại và đặt hẹn giờ thử lại ở mốc sớm nhất (gọi sau mỗi lượt, khi huỷ mục, đổi cài đặt, khởi động).
  void _armRetry() {
    if (_disposed) return;
    final at = api.isLoggedIn ? nextRetryAt : null;
    if (at == null) return _cancelRetry();
    if (at == _retryDue && (_retryTimer?.isActive ?? false)) return;
    _retryTimer?.cancel();
    final d = at.difference(now());
    _retryDue = at;
    _retryTimer = newTimer(d > Duration.zero ? d : _overdueGap, () {
      _retryDue = null;
      unawaited(_autoRun()); // đang bận → ghi nhận lượt tự động chờ (mục 1)
    });
  }

  void _clearQueued() {
    _queuedTimer?.cancel();
    _queued = _queuedManual = _queuedForce = false;
  }

  void _queue({required bool manual, bool forceFull = false}) {
    _queued = true;
    _queuedManual |= manual;
    _queuedForce |= forceFull;
  }

  /// Hẹn một lượt tự động sau [delay] (gom thay đổi). Đã có lượt hẹn SỚM hơn thì giữ lượt đó — lịch muộn không đè lịch sớm.
  void schedule([Duration delay = const Duration(milliseconds: 1500)]) {
    final due = now().add(delay);
    final pending = _debounceDue;
    if (!(_debounce?.isActive ?? false) || pending == null || due.isBefore(pending)) {
      _debounce?.cancel();
      _debounceDue = due;
      _debounce = newTimer(delay, _autoRun);
    }
    notifyListeners();
  }

  /// Lần chạy tự động: bật tự động đồng bộ → đồng bộ đủ; tắt → chỉ gửi bài viết / tin nhắn đang chờ.
  /// Tự động thì tôn trọng thời gian chờ thử lại của hàng đợi (lỗi tạm thời trước đó); bấm "Đồng bộ" thì gửi ngay.
  Future<void> _autoRun() async {
    if (autoSync) return sync(manual: false);
    if (!api.isLoggedIn) return;
    refreshLimits(); // tắt tự động đồng bộ vẫn giữ giới hạn mới (timer 60 s gọi tới đây)
    if (_running) {
      _queue(manual: false); // tới hạn lúc đang bận → chạy lại sau, vẫn là lượt tự động
      return;
    }
    if (store.outbox().isEmpty) return;
    _running = true;
    try {
      await _sendOutbox(respectBackoff: true);
    } catch (_) {
      // mất mạng → lần sau gửi tiếp
    } finally {
      _running = false;
      _runQueued();
      _armRetry();
    }
  }

  /// Có yêu cầu đến lúc đang chạy → sau 200 ms chạy MỘT lượt kế tiếp đúng loại: có yêu cầu "Đồng bộ" (thủ công) → đồng bộ đầy đủ
  /// bỏ qua thời gian chờ như trước; chỉ có lượt tự động → lượt tự động (tôn trọng Retry-After; tắt tự động đồng bộ thì chỉ gửi hàng đợi).
  void _runQueued() {
    if (!_queued || _disposed || (_queuedTimer?.isActive ?? false)) return;
    _queuedTimer = newTimer(const Duration(milliseconds: 200), _fireQueued);
  }

  void _fireQueued() {
    if (!_queued || _disposed) return;
    final manual = _queuedManual, force = _queuedForce;
    _queued = _queuedManual = _queuedForce = false;
    if (manual || force) {
      unawaited(sync(manual: manual, forceFull: force));
    } else {
      unawaited(_autoRun());
    }
  }

  /// Số thay đổi chờ đồng bộ (không tính dữ liệu chu kỳ khi người dùng tắt đồng bộ chu kỳ).
  int get pending {
    final cycleOk = _cycleSyncEnabled;
    return store.dirtyCount(includeCycle: cycleOk) -
        store.dirtyCountOf(_unsupported) +
        store.pendingUploads().length +
        store.outbox().where((o) => o.kind != 'message_failed').length;
  }

  /// Số thay đổi chờ khi ĐĂNG XUẤT: như [pending] nhưng tính cả bảng [E.warnOnLogout] mà máy chủ cũ chưa nhận (chuyến đi) — đăng xuất
  /// sẽ hỏi lại thay vì âm thầm xoá.
  int get pendingForLogout => pending + store.dirtyCountOf(_unsupported.intersection(E.warnOnLogout));

  /// Đang có lượt đồng bộ chạy.
  bool get isRunning => _running;

  /// Chờ lượt đồng bộ đang chạy (nếu có, tối đa [wait]) rồi chạy một lượt đầy đủ — dùng trước khi xoá dữ liệu trên máy.
  Future<void> flush({Duration wait = const Duration(seconds: 60)}) async {
    final until = DateTime.now().add(wait);
    while (_running && DateTime.now().isBefore(until)) {
      await Future<void>.delayed(const Duration(milliseconds: 100));
    }
    await sync();
  }

  bool get _cycleSyncEnabled => store.all(E.cycleSettings).any((s) => s['syncEnabled'] == true);

  Future<void> sync({bool forceFull = false, bool manual = true}) async {
    if (!api.isLoggedIn) {
      _setState(SyncState.localOnly);
      return;
    }
    if (_running) {
      _queue(manual: manual, forceFull: forceFull);
      return;
    }
    _running = true;
    _setState(SyncState.syncing);
    try {
      runDueRecurringRules(store);
      // Map V2b: danh bạ nơi quen V2a của tài khoản đang đăng nhập → bản ghi đồng bộ (một lần; không bao giờ lấy dữ liệu khách).
      FavoritePlacesRepo.importLegacy(store, store.meta('lastUserId'));
      await _uploadFiles(retryFailed: manual, respectBackoff: !manual);
      await _push();
      await _sendOutbox(respectBackoff: !manual);
      // Thao tác tiền bị từ chối → kéo lại toàn bộ để số dư hũ / tài khoản khớp server
      final full = forceFull || store.meta('needFullPull') == '1';
      await _pull(forceFull: full);
      if (full) store.setMeta('needFullPull', null);
      _healOrphanTransactions();
      runDueRecurringRules(store);
      ensureActivityTemplates(store);
      ensureEventCategories(store); // tài khoản cũ chưa có danh mục lịch trình → tạo sau khi đã lấy dữ liệu server
      refreshLimits(); // làm mới khi bản đang dùng đã cũ; chạy ngầm, lỗi / máy chủ cũ → giữ số tốt gần nhất
      lastSyncedAt = now();
      lastError = null;
      _setState(SyncState.idle);

      // Tải ảnh ngầm không chặn luồng đăng nhập hay đồng bộ dữ liệu chính
      unawaited(_downloadFiles());
    } on ApiException catch (e) {
      lastError = e.message;
      _setState(e.offline ? SyncState.offline : SyncState.error);
    } catch (e) {
      lastError = '$e';
      _setState(SyncState.error);
    } finally {
      _running = false;
      _runQueued();
      _armRetry();
    }
  }

  /// Đặt lại mốc đồng bộ và kéo lại toàn bộ dữ liệu từ máy chủ.
  Future<void> resetAndPullAll() async {
    store.setMeta('lastPulledAt', null);
    store.setMeta(_cursorKey, null);
    await sync(forceFull: true);
  }

  /// Xoá sạch bộ nhớ máy và kéo mới 100% từ máy chủ (dùng khi dữ liệu máy bị lệch hoặc muốn đồng bộ sạch).
  Future<void> wipeAndResync() async {
    await store.wipe();
    seedDefaults(store);
    store.setMeta('lastPulledAt', null);
    store.setMeta(_cursorKey, null);
    await sync(forceFull: true);
  }

  /// Lần đầu đăng nhập: lấy dữ liệu server trước; nếu tài khoản đã có dữ liệu thì bỏ dữ liệu mặc định chưa sửa trên máy.
  Future<void> firstSyncAfterLogin() async {
    try {
      store.setMeta('lastPulledAt', null);
      store.setMeta(_cursorKey, null);
      final res = await api.get<Map<String, dynamic>>('/sync/pull');
      final changes = (res['changes'] as Map<String, dynamic>? ?? {});
      _remapLocalReferences(changes);
      if ((changes[E.categories] as List?)?.isNotEmpty == true || (changes[E.accounts] as List?)?.isNotEmpty == true) {
        store.dropUntouchedSeeds();
      }
      _apply(changes);
      await _commitPull(res);
      await sync();
    } catch (e) {
      debugPrint('firstSyncAfterLogin error: $e');
      // Không để lỗi đồng bộ ban đầu chặn luồng đăng nhập
    }
  }

  /// Ánh xạ lại ID danh mục / tài khoản cho các giao dịch local chưa sync trước khi dropUntouchedSeeds.
  void _remapLocalReferences(Map<String, dynamic> changes) {
    final rawCats = changes[E.categories] as List?;
    final rawAccs = changes[E.accounts] as List?;
    final serverCats = rawCats?.whereType<Map>().map((m) => Map<String, dynamic>.from(m)).toList() ?? [];
    final serverAccs = rawAccs?.whereType<Map>().map((m) => Map<String, dynamic>.from(m)).toList() ?? [];

    if (serverCats.isEmpty && serverAccs.isEmpty) return;
    final remappedOldAccIds = <String>{};

    for (final tx in store.all(E.transactions)) {
      var updated = false;
      final m = Map<String, dynamic>.from(tx);

      // 1. Ánh xạ Danh mục
      final catId = m['categoryId'] as String?;
      if (catId != null && serverCats.isNotEmpty) {
        final exact = serverCats.any((c) => c['id'] == catId);
        if (!exact) {
          final localCat = store.get(E.categories, catId);
          final catName = (m['categoryName'] ?? localCat?['name'])?.toString().trim().toLowerCase();
          final catType = localCat?['type'] ?? m['type'];
          if (catName != null && catName.isNotEmpty) {
            final match = serverCats.firstWhere(
              (c) => c['name']?.toString().trim().toLowerCase() == catName && (catType == null || c['type'] == null || c['type'] == catType),
              orElse: () => <String, dynamic>{},
            );
            if (match.isNotEmpty) {
              m['categoryId'] = match['id'];
              m['categoryName'] = match['name'];
              updated = true;
            }
          }
        }
      }

      // 2. Ánh xạ Tài khoản nguồn
      final accId = m['accountId'] as String?;
      if (accId != null && serverAccs.isNotEmpty) {
        final exact = serverAccs.any((a) => a['id'] == accId);
        if (!exact) {
          final localAcc = store.get(E.accounts, accId);
          final accName = (m['accountName'] ?? localAcc?['name'])?.toString().trim().toLowerCase();
          if (accName != null && accName.isNotEmpty) {
            final match = serverAccs.firstWhere((a) => a['name']?.toString().trim().toLowerCase() == accName, orElse: () => <String, dynamic>{});
            if (match.isNotEmpty) {
              m['accountId'] = match['id'];
              m['accountName'] = match['name'];
              remappedOldAccIds.add(accId);
              updated = true;
            }
          }
        }
      }

      // 3. Ánh xạ Tài khoản đích (chuyển khoản)
      final toAccId = m['toAccountId'] as String?;
      if (toAccId != null && serverAccs.isNotEmpty) {
        final exact = serverAccs.any((a) => a['id'] == toAccId);
        if (!exact) {
          final localToAcc = store.get(E.accounts, toAccId);
          final toAccName = (m['toAccountName'] ?? localToAcc?['name'])?.toString().trim().toLowerCase();
          if (toAccName != null && toAccName.isNotEmpty) {
            final match = serverAccs.firstWhere((a) => a['name']?.toString().trim().toLowerCase() == toAccName, orElse: () => <String, dynamic>{});
            if (match.isNotEmpty) {
              m['toAccountId'] = match['id'];
              m['toAccountName'] = match['name'];
              remappedOldAccIds.add(toAccId);
              updated = true;
            }
          }
        }
      }

      if (updated) {
        store.put(E.transactions, m, notify: false);
      }
    }

    // 4. Dọn dẹp tài khoản local cũ đã chuyển hết giao dịch sang tài khoản server
    for (final oldId in remappedOldAccIds) {
      final hasRemainingTxs = store.all(E.transactions).any((t) => t['accountId'] == oldId || t['toAccountId'] == oldId);
      if (!hasRemainingTxs) {
        store.remove(E.accounts, oldId);
      }
    }

    // 5. Nếu có tài khoản local trùng tên với tài khoản server mà không có bất kỳ giao dịch nào, tự động xoá
    if (serverAccs.isNotEmpty) {
      for (final localAcc in store.all(E.accounts)) {
        final localId = localAcc['id'] as String;
        final localName = localAcc['name']?.toString().trim().toLowerCase();
        if (localName == null || localName.isEmpty) continue;
        final serverMatch = serverAccs.firstWhere((s) => s['name']?.toString().trim().toLowerCase() == localName, orElse: () => <String, dynamic>{});
        if (serverMatch.isNotEmpty && serverMatch['id'] != localId) {
          final hasTxs = store.all(E.transactions).any((t) => t['accountId'] == localId || t['toAccountId'] == localId);
          if (!hasTxs) {
            store.remove(E.accounts, localId);
          }
        }
      }
    }
  }

  /// Tự động khắc phục các giao dịch có CategoryId hoặc AccountId không tồn tại trong store (orphan) bằng cách tìm theo tên.
  void _healOrphanTransactions() {
    final categories = store.all(E.categories);
    final accounts = store.all(E.accounts);
    if (categories.isEmpty && accounts.isEmpty) return;

    for (final tx in store.all(E.transactions)) {
      var updated = false;
      final m = Map<String, dynamic>.from(tx);

      final catId = m['categoryId'] as String?;
      if (catId != null && store.get(E.categories, catId) == null) {
        final catName = m['categoryName']?.toString().trim().toLowerCase();
        final catType = m['type'];
        if (catName != null && catName.isNotEmpty) {
          final match = categories.firstWhere(
            (c) => c['name']?.toString().trim().toLowerCase() == catName && (catType == null || c['type'] == null || c['type'] == catType),
            orElse: () => <String, dynamic>{},
          );
          if (match.isNotEmpty) {
            m['categoryId'] = match['id'];
            updated = true;
          }
        }
      }

      final accId = m['accountId'] as String?;
      if (accId != null && store.get(E.accounts, accId) == null) {
        final accName = m['accountName']?.toString().trim().toLowerCase();
        if (accName != null && accName.isNotEmpty) {
          final match = accounts.firstWhere((a) => a['name']?.toString().trim().toLowerCase() == accName, orElse: () => <String, dynamic>{});
          if (match.isNotEmpty) {
            m['accountId'] = match['id'];
            updated = true;
          }
        }
      }

      final toAccId = m['toAccountId'] as String?;
      if (toAccId != null && store.get(E.accounts, toAccId) == null) {
        final toAccName = m['toAccountName']?.toString().trim().toLowerCase();
        if (toAccName != null && toAccName.isNotEmpty) {
          final match = accounts.firstWhere((a) => a['name']?.toString().trim().toLowerCase() == toAccName, orElse: () => <String, dynamic>{});
          if (match.isNotEmpty) {
            m['toAccountId'] = match['id'];
            updated = true;
          }
        }
      }

      if (updated) {
        final wasDirty = store.isDirty(E.transactions, m['id'] as String);
        store.put(E.transactions, m, notify: false);
        if (!wasDirty) {
          store.markSynced(E.transactions, m['id'] as String);
        }
      }
    }
  }

  /// Tải lên các ảnh chờ, tối đa [ClientLimits.uploadConcurrency] ảnh song song (mỗi ảnh chỉ đọc từ đĩa lúc tới lượt).
  ///  - Máy chủ từ chối hẳn MỘT ảnh (413 kể cả trang HTML của proxy, 415, 422, 403…) → ghi lỗi cho riêng ảnh đó, đi tiếp.
  ///  - Lỗi tạm thời (429 / 503 / 5xx): hẹn lại riêng ảnh đó theo Retry-After / backoff có jitter, tối đa [ClientLimits.maxAttempts]
  ///    lần rồi đánh dấu lỗi (người dùng bấm thử lại). Các ảnh khác và phần còn lại của lượt đồng bộ vẫn chạy.
  ///  - Mất mạng → dừng nhận ảnh mới, ném lỗi offline (lượt sau / có mạng lại thì gửi tiếp), không tính vào số lần thử.
  /// Ảnh lỗi chỉ thử lại khi người dùng bấm thử lại hoặc đồng bộ thủ công ([retryFailed]). Ảnh không bao giờ bị xoá khỏi máy.
  Future<void> _uploadFiles({bool retryFailed = false, bool respectBackoff = false}) async {
    final t = now();
    final todo = [
      for (final f in store.pendingUploads())
        if ((retryFailed && !store.uploadRejected(f.id)) || store.uploadError(f.id) == null)
          if (!respectBackoff || !(store.uploadRetry(f.id).at?.isAfter(t) ?? false)) f.id,
    ];
    if (retryFailed) {
      for (final id in todo) {
        if (store.uploadError(id) != null) store.clearUploadError(id);
      }
    }
    await _runUploads(todo);
  }

  /// Chạy hàng đợi upload với tối đa 3 ảnh song song. Trả lỗi cuối cùng của từng ảnh (null = xong).
  Future<Map<String, ApiException?>> _runUploads(List<String> ids) async {
    final result = <String, ApiException?>{};
    if (ids.isEmpty) return result;
    var next = 0;
    var active = 0;
    ApiException? offline;

    Future<void> worker() async {
      while (offline == null && next < ids.length) {
        final id = ids[next++];
        if (!store.isPendingUpload(id)) continue;
        final bytes = await store.readUploadBytes(id);
        if (!store.isPendingUpload(id)) continue; // đã huỷ trong lúc chờ (bản ghi bị xoá)
        if (bytes == null) {
          await store.fileUploaded(id, missing: true); // mất file cũng bỏ khỏi hàng đợi, tránh kẹt mãi
          continue;
        }
        final f = store.pendingUploads().firstWhere((x) => x.id == id);
        active++;
        if (active > debugPeakUploads) debugPeakUploads = active;
        uploadingFileId = id;
        uploadProgress[id] = 0;
        notifyListeners();
        try {
          await api.upload(
            id,
            bytes,
            f.mime,
            f.name,
            onProgress: (sent, total) {
              if (total > 0) uploadProgress[id] = sent / total;
              notifyListeners();
            },
          );
          await store.fileUploaded(id);
          result[id] = null;
        } on ApiException catch (e) {
          result[id] = e;
          switch (e.kind) {
            case ErrorKind.offline || ErrorKind.canceled:
              offline ??= e;
            case ErrorKind.temporary:
              final n = store.uploadRetry(id).n + 1;
              if (n >= ClientLimits.maxAttempts) {
                store.markUploadFailed(id, '${e.message} (đã thử $n lần)', permanent: false);
              } else {
                store.markUploadRetry(id, n, now().add(retryDelay(n, retryAfter: e.retryAfter, jitter: _jitter())));
              }
            case ErrorKind.permanent:
              store.markUploadFailed(id, e.message);
          }
        } finally {
          active--;
          uploadProgress.remove(id);
          if (uploadingFileId == id) uploadingFileId = null;
          notifyListeners();
        }
      }
    }

    await Future.wait(List.generate(ClientLimits.uploadConcurrency, (_) => worker()));
    if (offline != null) throw offline!;
    return result;
  }

  static double _jitter() => (Random().nextDouble() - 0.5) * 0.4;

  /// Liên kết ảnh chưa nên gửi: file chưa lên máy chủ, hoặc bản ghi công nợ cha đang bị máy chủ từ chối (giữ chờ người dùng xử lý).
  bool _holdBackAttachment(Map<String, dynamic> a) {
    if (a['deletedAt'] != null) return false;
    if (store.isPendingUpload(a['fileId'] as String?)) return true;
    final owner = a['ownerId'] as String?;
    switch (AttachmentOwner.of(a)) {
      case AttachmentOwner.debt:
        return store.getAny(E.debts, owner ?? '')?['_syncError'] != null;
      case AttachmentOwner.debtPayment:
        final pay = store.getAny(E.debtPayments, owner ?? '');
        return pay?['_syncError'] != null || store.getAny(E.debts, pay?['debtId'] as String? ?? '')?['_syncError'] != null;
    }
    return false;
  }

  /// Đẩy lên máy chủ các ảnh (trong [ids]) còn chờ tải lên — dùng trước khi gửi nội dung tham chiếu tới ảnh (đăng / sửa bài).
  /// Tối đa 3 ảnh song song. Ảnh bị máy chủ từ chối hẳn → ném lỗi vĩnh viễn (bài giữ bản nháp, người dùng thay ảnh); ảnh đang chờ
  /// thử lại ([respectBackoff]) hoặc lỗi tạm thời → ném lỗi tạm thời kèm thời gian chờ để bài cũng hẹn lại; mất mạng → ném offline.
  Future<void> uploadOnly(Set<String> ids, {bool respectBackoff = false}) async {
    if (ids.isEmpty) return;
    final pending = store.pendingUploads().where((f) => ids.contains(f.id)).map((f) => f.id).toList();
    for (final id in pending) {
      if (store.uploadRejected(id)) {
        throw ApiException('Có ảnh không tải lên được: ${store.uploadError(id)}', code: 'ATTACHMENT_INVALID', status: 422);
      }
      final at = store.uploadRetry(id).at;
      if (respectBackoff && at != null && at.isAfter(now())) {
        throw ApiException('Ảnh đang chờ gửi lại', status: 503, retryAfter: at.difference(now()));
      }
      if (store.uploadError(id) != null) store.clearUploadError(id); // người dùng gửi bài → thử lại ảnh hết lượt
    }
    final Map<String, ApiException?> res;
    try {
      res = await _runUploads(pending);
    } finally {
      if (!_running) _armRetry(); // gọi ngoài lượt đồng bộ (sửa bài) → tự hẹn lại ảnh lỗi tạm thời
    }
    final errors = res.values.whereType<ApiException>();
    final permanent = errors.where((e) => e.kind == ErrorKind.permanent).firstOrNull;
    if (permanent != null) throw ApiException('Có ảnh không tải lên được: ${permanent.message}', code: permanent.code, status: permanent.status);
    final temp = errors.firstOrNull;
    if (temp != null) throw temp;
  }

  /// Tải về các ảnh còn thiếu cho Session Cache dưới nền (ưu tiên ảnh lịch giao dịch trước).
  Future<void> _downloadFiles() async {
    if (kIsWeb) {
      await store.pruneLocalFiles(immediate: true);
      return;
    }
    final epoch = store.epoch; // đăng xuất / đổi tài khoản giữa chừng → dừng, không lưu ảnh của người cũ
    final missing = store.prioritizedMissingFiles();
    final gone = (store.meta('goneFiles') ?? '').split(',').where((s) => s.isNotEmpty).toSet();
    final todo = missing.where((id) => !gone.contains(id)).toList();
    if (todo.isEmpty) {
      await store.pruneLocalFiles(immediate: true);
      return;
    }

    try {
      var done = 0;
      fileProgress = (0, todo.length);
      notifyListeners();

      const concurrency = 3;
      var index = 0;

      Future<void> worker() async {
        while (store.epoch == epoch) {
          final i = index++;
          if (i >= todo.length) break;
          final id = todo[i];
          try {
            final f = await api.download(id);
            if (store.epoch != epoch) break;
            if (f == null) {
              gone.add(id);
            } else {
              await store.saveDownloadedFile(id, f.bytes, f.mime, epoch: epoch);
            }
          } catch (_) {}
          done++;
          fileProgress = (done, todo.length);
          notifyListeners();
        }
      }

      await Future.wait(List.generate(concurrency, (_) => worker()));
    } finally {
      fileProgress = null;
      if (store.epoch == epoch) {
        store.setMeta('goneFiles', gone.isEmpty ? null : gone.join(','));
        if (todo.isNotEmpty) store.notifyRemoteApplied();
      }
    }
    if (store.epoch != epoch) return;
    await store.pruneLocalFiles(immediate: true);
  }

  Future<void> _push() async {
    final cycleOk = _cycleSyncEnabled;
    final dirty = store
        .dirtyRecords()
        .where(
          (r) => (cycleOk || !r.entity.startsWith('cycle')) && !(r.entity == E.attachments && _holdBackAttachment(r.data)) && !_unsupported.contains(r.entity),
        )
        .toList();
    // Chụp phiên bản sửa CÙNG lúc với nội dung sẽ gửi (không có await ở giữa): người dùng sửa tiếp trong lúc request đang bay
    // thì phiên bản đổi → phản hồi không bỏ cờ chờ đồng bộ của bản mới (không mất thay đổi).
    final seqs = {for (final r in dirty) '${r.entity}|${r.data['id']}': store.editSeq(r.entity, r.data['id'] as String)};
    // Phiên bản máy chủ gửi kèm (nơi quen) — chụp cùng lúc với nội dung gửi đi.
    final revs = {
      for (final r in dirty)
        if (E.deviceRevisioned.contains(r.entity)) '${r.entity}|${r.data['id']}': (r.data['revision'] as num?)?.toInt() ?? 0,
    };
    // Bản ghi cùng nghiệp vụ tiền (operationId) phải tới server trong CÙNG một lần đẩy → tách riêng, đẩy sau các bản ghi thường
    // (tài khoản / danh mục / hũ mới tạo offline đã có trên server trước).
    String? opOf(({String entity, Map<String, dynamic> data}) r) =>
        r.entity == E.transactions || r.entity == E.jarTransactions || r.entity == E.savingsJars ? r.data['operationId'] as String? : null;
    final plain = dirty.where((r) => opOf(r) == null).toList();
    final groups = <String, List<({String entity, Map<String, dynamic> data})>>{};
    for (final r in dirty) {
      final op = opOf(r);
      if (op != null) groups.putIfAbsent(op, () => []).add(r);
    }
    // Hũ nằm trong nhóm nghiệp vụ (vd tạo offline rồi chi ngay): gửi trước một bản KHÔNG kèm trường nghiệp vụ trong lô thường
    // để hũ có trên server trước các lần nạp thường; nhóm bị từ chối thì chỉ phần hoàn thành bị huỷ, hũ và lịch sử nạp không mất.
    // Bản gửi trước không đánh dấu đã đồng bộ — trạng thái cuối do nhóm quyết định.
    final preCreated = <String>{};
    for (final r in dirty) {
      if (r.entity == E.savingsJars && opOf(r) != null && r.data['deletedAt'] == null) {
        preCreated.add(r.data['id'] as String);
        plain.insert(0, (
          entity: r.entity,
          data: {
            for (final e in r.data.entries)
              if (!const {'operationId', 'completedAt', 'actualCost', 'completionOperationId'}.contains(e.key)) e.key: e.value,
          },
        ));
      }
    }
    final chunks = [for (var i = 0; i < plain.length; i += 200) plain.sublist(i, i + 200 > plain.length ? plain.length : i + 200), ...groups.values];
    final plainChunks = (plain.length + 199) ~/ 200;
    for (final (ci, chunk) in chunks.indexed) {
      final res = await api.post<Map<String, dynamic>>('/sync/push', {
        'changes': [
          for (final r in chunk) {'entity': r.entity, 'data': _prepareData(r.entity, r.data)},
        ],
      });
      final skipPre = ci < plainChunks && preCreated.isNotEmpty;
      final accepted = (res['accepted'] as List?)?.map((x) => x.toString()).toSet() ?? <String>{};
      for (final r in chunk) {
        if (skipPre && r.entity == E.savingsJars && preCreated.contains(r.data['id'])) continue;
        if (accepted.contains(r.data['id'])) {
          // Máy chủ tăng phiên bản khi nhận (nơi quen): cập nhật bản máy trước khi bỏ cờ, kể cả khi người dùng đã sửa tiếp.
          if (E.deviceRevisioned.contains(r.entity)) store.acceptRevision(r.entity, r.data['id'] as String, revs['${r.entity}|${r.data['id']}'] ?? 0);
          store.markSynced(r.entity, r.data['id'] as String, seq: seqs['${r.entity}|${r.data['id']}']);
        }
      }
      final rejList = res['rejected'] as List?;
      if (rejList != null) {
        for (final raw in rejList) {
          if (raw is Map) {
            final rej = Map<String, dynamic>.from(raw);
            if (skipPre && rej['entity'] == E.savingsJars && preCreated.contains(rej['id'])) continue;
            // Máy chủ cũ chưa có bảng mới → thôi gửi bảng đó trong phiên này (bản ghi vẫn chờ, không mất).
            if (rej['reason'] == 'unknown_entity' && E.optional.contains(rej['entity'])) _unsupported.add(rej['entity'] as String);
            store.markRejected(rej['entity'] as String, rej['id'] as String, rej['reason'] as String, seq: seqs['${rej['entity']}|${rej['id']}']);
          }
        }
      }
    }
  }

  Map<String, dynamic> _prepareData(String entity, Map<String, dynamic> data) {
    final clean = _clean(data);
    if (entity == E.transactions) {
      final catId = clean['categoryId'] as String?;
      if (catId != null) {
        final cat = store.get(E.categories, catId);
        if (cat != null) {
          clean['categoryName'] ??= cat['name'];
          clean['categoryIcon'] ??= cat['icon'];
          clean['categoryColor'] ??= cat['color'];
        }
      }
      final accId = clean['accountId'] as String?;
      if (accId != null) {
        final acc = store.get(E.accounts, accId);
        if (acc != null) clean['accountName'] ??= acc['name'];
      }
      final toAccId = clean['toAccountId'] as String?;
      if (toAccId != null) {
        final toAcc = store.get(E.accounts, toAccId);
        if (toAcc != null) clean['toAccountName'] ??= toAcc['name'];
      }
    }
    return clean;
  }

  /// Bỏ các trường chỉ dùng trên máy (bắt đầu bằng "_").
  Map<String, dynamic> _clean(Map<String, dynamic> m) => {
    for (final e in m.entries)
      if (!e.key.startsWith('_')) e.key: e.value,
  };

  static const _retryKey = 'outboxRetry';
  static const _cursorKey = 'syncCursor';

  /// Chờ trước lần thử lại thứ [attempt] (1, 2, …): 2s, 4s, 8s … tối đa 5 phút, lệch ngẫu nhiên ±20% để nhiều máy không dồn cùng lúc.
  /// Máy chủ gửi Retry-After → chờ ĐÚNG giá trị đó (không sớm hơn; tối đa 24 giờ — vd hết hạn mức ngày tới 0 giờ VN).
  @visibleForTesting
  static Duration retryDelay(int attempt, {Duration? retryAfter, double jitter = 0}) {
    const cap = Duration(minutes: 5);
    if (retryAfter != null) {
      const raCap = Duration(hours: 24);
      return retryAfter > raCap ? raCap : retryAfter;
    }
    final base = const Duration(seconds: 2) * (1 << (attempt - 1).clamp(0, 10));
    final d = base > cap ? cap : base;
    return d * (1 + jitter.clamp(-0.2, 0.2));
  }

  /// Trạng thái thử lại từng mục hàng đợi: id → {n: số lần lỗi tạm thời, at: mốc thử lại, error}. Định dạng cũ (một mốc chung) → bỏ.
  Map<String, Map<String, dynamic>> _retryItems() {
    final raw = store.meta(_retryKey);
    if (raw == null) return {};
    final items = (jsonDecode(raw) as Map)['items'];
    return items is Map ? {for (final e in items.entries) e.key as String: (e.value as Map).cast<String, dynamic>()} : {};
  }

  void _saveRetryItems(Map<String, Map<String, dynamic>> items) {
    final live = store.outbox().map((o) => o.id).toSet();
    items.removeWhere((k, _) => !live.contains(k));
    store.setMeta(_retryKey, items.isEmpty ? null : jsonEncode({'items': items}));
  }

  /// Lần thử lại hàng đợi sớm nhất (lỗi tạm thời trước đó), null = không mục nào đang chờ.
  DateTime? get outboxRetryAt {
    DateTime? best;
    for (final m in _retryItems().values) {
      final at = DateTime.tryParse(m['at'] as String? ?? '');
      if (at != null && (best == null || at.isBefore(best))) best = at;
    }
    return best;
  }

  /// Mốc thử lại của riêng mục [id] (null = không chờ).
  DateTime? outboxRetryAtFor(String id) => DateTime.tryParse(_retryItems()[id]?['at'] as String? ?? '');

  /// Người dùng huỷ một mục đang chờ gửi lại (bài / tin): bỏ khỏi hàng đợi; bài viết vẫn còn bản nháp để mở lại.
  void cancelOutbox(String id) {
    store.dequeue(id);
    final items = _retryItems()..remove(id);
    _saveRetryItems(items);
    _armRetry(); // mục đã huỷ không bật lại; mốc kế tiếp tính lại
    notifyListeners();
  }

  static String _lane(({String id, String kind, Map<String, dynamic> payload}) item) =>
      item.kind == 'message' ? 'c:${item.payload['conversationId']}' : 'p:${item.id}';

  /// Gửi bài viết / tin nhắn đang chờ theo đúng thứ tự soạn. ID do máy sinh nên gửi lại (kể cả khi máy chủ đã ghi nhưng
  /// phản hồi bị mất) không tạo bản trùng.
  ///  - Mỗi mục có lịch thử lại RIÊNG. Lỗi tạm thời (408/425/429/5xx, kể cả trang HTML của proxy) chỉ giữ chân các mục sau nó trong
  ///    CÙNG cuộc trò chuyện (không đảo thứ tự tin); bài viết và cuộc trò chuyện khác vẫn gửi tiếp. Tối đa [ClientLimits.maxAttempts]
  ///    lần → tin thành "message_failed" (Gửi lại / Hủy), bài viết bỏ khỏi hàng gửi nhưng còn bản nháp. Không bao giờ thử vô hạn.
  ///  - Lỗi vĩnh viễn (413 / 415 / 422 / 403 / 404 / 4xx khác): như trên, ngay lập tức.
  ///  - Mất mạng: dừng cả lượt, không tính lần thử; có mạng lại thì gửi tiếp.
  ///  - Mục của tài khoản khác (đổi tài khoản giữa chừng) → bỏ, không gửi dưới phiên hiện tại.
  /// Tin nhắn được giãn ≤ 5 / giây ([chatGate]).
  Future<void> _sendOutbox({bool respectBackoff = false}) async {
    final me = store.meta('lastUserId');
    final retry = _retryItems();
    final held = <String>{}; // làn đang chờ: 'c:{conversationId}' / 'p:{postId}'
    try {
      for (final item in store.outbox()) {
        if (item.kind == 'message_failed') continue; // chờ người dùng bấm Gửi lại
        final owner = store.outboxOwner(item.id);
        if (owner != null && me != null && owner != me) {
          store.dequeue(item.id);
          continue;
        }
        if (!store.outbox().any((o) => o.id == item.id)) continue; // người dùng vừa huỷ
        final lane = _lane(item);
        if (held.contains(lane)) continue;
        final at = DateTime.tryParse(retry[item.id]?['at'] as String? ?? '');
        if (respectBackoff && at != null && now().isBefore(at)) {
          held.add(lane);
          continue;
        }
        try {
          final Map<String, dynamic> result;
          if (item.kind == 'post') {
            // Ảnh của bài phải lên máy chủ TRƯỚC (kể cả khi tắt tự động đồng bộ), nếu không máy chủ từ chối bài.
            await uploadOnly(((item.payload['photoFileIds'] as List?) ?? const []).cast<String>().toSet(), respectBackoff: respectBackoff);
            result = await api.post<Map<String, dynamic>>('/posts', item.payload);
            PostDrafts.onSent(store, item.id);
          } else if (item.kind == 'message') {
            await chatGate.acquire();
            final p = Map<String, dynamic>.from(item.payload);
            final cid = p.remove('conversationId');
            result = await api.post<Map<String, dynamic>>('/conversations/$cid/messages', p);
          } else {
            result = {};
          }
          store.dequeue(item.id);
          retry.remove(item.id);
          _sent.add((kind: item.kind, result: result));
        } on ApiException catch (e) {
          if (e.kind == ErrorKind.offline || e.kind == ErrorKind.canceled) {
            final n = (retry[item.id]?['n'] as int?) ?? 0;
            retry[item.id] = {'n': n, 'at': now().add(retryDelay(n < 1 ? 1 : n, jitter: _jitter())).toIso8601String(), 'error': e.message};
            rethrow; // mất mạng: lượt đồng bộ báo "ngoại tuyến", có mạng lại sẽ tự chạy
          }
          if (e.kind == ErrorKind.temporary) {
            final n = ((retry[item.id]?['n'] as int?) ?? 0) + 1;
            if (n < ClientLimits.maxAttempts) {
              final wait = retryDelay(n, retryAfter: e.retryAfter, jitter: _jitter());
              retry[item.id] = {'n': n, 'at': now().add(wait).toIso8601String(), 'error': e.message};
              held.add(lane);
              continue;
            }
            _giveUp(item, '${e.message} (đã thử $n lần)');
          } else {
            _giveUp(item, e.message);
          }
          retry.remove(item.id);
        }
      }
    } finally {
      _saveRetryItems(retry);
    }
  }

  /// Bỏ mục khỏi hàng gửi mà KHÔNG mất dữ liệu: tin → "message_failed" (Gửi lại / Hủy, cùng Id); bài → bản nháp (có `pendingId`) còn nguyên.
  void _giveUp(({String id, String kind, Map<String, dynamic> payload}) item, String message) {
    store.dequeue(item.id);
    if (item.kind == 'message') {
      store.enqueue('message_failed', {...item.payload, '_error': message});
    }
    _failed.add((id: item.id, conversationId: item.payload['conversationId'] as String?, message: message));
  }

  /// Lưu cursor / mốc pull SAU KHI dữ liệu của lượt đó đã nằm trên đĩa (tắt app giữa chừng → lượt sau kéo lại, không mất).
  /// Máy chủ cũ không trả cursor → xoá cursor, dùng mốc giờ như trước.
  Future<void> _commitPull(Map<String, dynamic> res) async {
    await store.persistRecords();
    store.setMeta(_cursorKey, res['cursor'] as String?);
    store.setMeta('lastPulledAt', res['serverTime'] as String);
    await store.persistMeta();
  }

  Future<void> _pull({bool forceFull = false}) async {
    // Nếu máy chưa có giao dịch và tài khoản nào, tự động kéo toàn bộ (full pull) để tránh kẹt mốc since cũ
    final isEmpty = store.all(E.transactions).isEmpty && store.all(E.accounts).isEmpty;
    final shouldFullPull = forceFull || isEmpty;

    final since = shouldFullPull ? null : store.meta('lastPulledAt');
    // Cursor theo thứ tự commit (máy chủ mới). Gửi kèm since để máy chủ cũ (bỏ qua cursor) vẫn kéo theo mốc giờ, không kéo đầy đủ.
    final cursor = shouldFullPull ? null : store.meta(_cursorKey);
    final query = <String, dynamic>{
      if (cursor != null) 'cursor': cursor,
      if (since != null) 'since': since,
      if (shouldFullPull) 'full': 'true',
      'limit': pullPageSize,
    };
    var res = await api.get<Map<String, dynamic>>('/sync/pull', query: query);
    _apply(res['changes'] as Map<String, dynamic>? ?? {});
    await _commitPull(res);
    // Máy chủ mới chia trang (hasMore + cursor): kéo tiếp từ cursor vừa LƯU — tắt app giữa chừng thì lượt sau tiếp tục đúng chỗ.
    // Máy chủ cũ bỏ qua `limit`, không trả hasMore → một lượt như trước.
    for (var page = 1; res['hasMore'] == true && res['cursor'] is String && page < maxPullPages; page++) {
      res = await api.get<Map<String, dynamic>>('/sync/pull', query: {'cursor': res['cursor'], 'limit': pullPageSize});
      _apply(res['changes'] as Map<String, dynamic>? ?? {});
      await _commitPull(res);
    }
  }

  /// Số bản ghi tối đa / trang pull (máy chủ kẹp trong [100, SyncLimits:PullPageMax]).
  static const pullPageSize = 2000;

  /// Chặn vòng lặp vô hạn nếu máy chủ trả hasMore sai; phần còn lại kéo ở lượt đồng bộ sau.
  static const maxPullPages = 500;

  void _apply(Map<String, dynamic> changes) {
    if (changes.isEmpty) return;
    for (final e in changes.entries) {
      final list = e.value as List?;
      if (list == null) continue;
      for (final raw in list) {
        if (raw is Map) {
          store.applyRemote(e.key, Map<String, dynamic>.from(raw));
        }
      }
    }
    store.notifyRemoteApplied();
  }

  void _setState(SyncState s) {
    state = s;
    notifyListeners();
  }
}
