import 'dart:async';
import 'dart:convert';
import 'dart:math';

import 'package:connectivity_plus/connectivity_plus.dart';
import 'package:flutter/foundation.dart';

import '../core/config.dart';
import 'api.dart';
import 'local_store.dart';
import 'logic.dart';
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
  bool _again = false;
  Timer? _debounce;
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
    if (v) schedule(const Duration(milliseconds: 200));
  }

  /// Ảnh tải về trong lần đồng bộ đang chạy: (đã xong, tổng).
  (int, int)? fileProgress;

  /// Ảnh đang được tải lên (để từng ảnh hiện trạng thái "đang tải").
  String? uploadingFileId;

  void start() {
    store.onLocalChange = schedule;
    _timer = Timer.periodic(AppConfig.syncInterval, (_) => _autoRun());
    _conn = Connectivity().onConnectivityChanged.listen((r) {
      if (r.any((x) => x != ConnectivityResult.none)) schedule(const Duration(milliseconds: 300));
    });
    _autoRun();
  }

  @override
  void dispose() {
    _timer?.cancel();
    _debounce?.cancel();
    _conn?.cancel();
    super.dispose();
  }

  void schedule([Duration delay = const Duration(milliseconds: 1500)]) {
    _debounce?.cancel();
    _debounce = Timer(delay, _autoRun);
    notifyListeners();
  }

  /// Lần chạy tự động: bật tự động đồng bộ → đồng bộ đủ; tắt → chỉ gửi bài viết / tin nhắn đang chờ.
  /// Tự động thì tôn trọng thời gian chờ thử lại của hàng đợi (lỗi tạm thời trước đó); bấm "Đồng bộ" thì gửi ngay.
  Future<void> _autoRun() async {
    if (autoSync) return sync(manual: false);
    if (!api.isLoggedIn || _running || store.outbox().isEmpty) return;
    _running = true;
    try {
      await _sendOutbox(respectBackoff: true);
    } catch (_) {
      // mất mạng → lần sau gửi tiếp
    } finally {
      _running = false;
      _runQueued();
    }
  }

  /// Có yêu cầu "Đồng bộ" đến lúc đang chạy → chạy lại đồng bộ ĐẦY ĐỦ (yêu cầu tường minh, không phụ thuộc tự động).
  void _runQueued() {
    if (!_again) return;
    _again = false;
    _debounce?.cancel();
    _debounce = Timer(const Duration(milliseconds: 200), sync);
  }

  /// Số thay đổi chờ đồng bộ (không tính dữ liệu chu kỳ khi người dùng tắt đồng bộ chu kỳ).
  int get pending {
    final cycleOk = _cycleSyncEnabled;
    return store.dirtyCount(includeCycle: cycleOk) + store.pendingUploads().length + store.outbox().where((o) => o.kind != 'message_failed').length;
  }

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
      _again = true;
      return;
    }
    _running = true;
    _setState(SyncState.syncing);
    try {
      runDueRecurringRules(store);
      await _uploadFiles(retryFailed: manual);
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
      lastSyncedAt = DateTime.now();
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

  /// Tải lên từng ảnh chờ. Máy chủ từ chối MỘT ảnh (quá lớn / sai định dạng…) → ghi lỗi cho riêng ảnh đó rồi đi tiếp
  /// (không chặn cả lượt đồng bộ); ảnh lỗi chỉ thử lại khi người dùng bấm thử lại hoặc đồng bộ thủ công ([retryFailed]).
  /// Mất mạng / lỗi tạm thời → dừng như trước, lượt sau thử lại.
  Future<void> _uploadFiles({bool retryFailed = false}) async {
    for (final f in store.pendingUploads()) {
      if (!retryFailed && store.uploadError(f.id) != null) continue;
      // Đọc từng ảnh từ đĩa ngay lúc tải lên → mỗi lúc chỉ 1 ảnh nằm trong RAM.
      final bytes = await store.readFile(f.id);
      if (!store.isPendingUpload(f.id)) continue; // đã huỷ trong lúc chờ (bản ghi bị xoá)
      if (bytes != null) {
        uploadingFileId = f.id;
        notifyListeners();
        try {
          await api.upload(f.id, bytes, f.mime, f.name);
        } on ApiException catch (e) {
          if (e.transient) rethrow;
          store.markUploadFailed(f.id, e.message);
          continue;
        } finally {
          uploadingFileId = null;
          notifyListeners();
        }
      }
      await store.fileUploaded(f.id, missing: bytes == null); // mất file cũng bỏ khỏi hàng đợi, tránh kẹt mãi
    }
  }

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

  /// Chỉ tải lên các ảnh [ids] còn trong hàng đợi (lỗi mạng → ném lỗi để bài chờ lần sau, giữ nguyên thứ tự ảnh).
  /// Đẩy lên máy chủ các ảnh (trong [ids]) còn chờ tải lên — dùng trước khi gửi nội dung tham chiếu tới ảnh (đăng / sửa bài).
  Future<void> uploadOnly(Set<String> ids) async {
    if (ids.isEmpty) return;
    for (final f in store.pendingUploads().where((f) => ids.contains(f.id))) {
      final bytes = await store.readFile(f.id);
      if (bytes != null) await api.upload(f.id, bytes, f.mime, f.name);
      await store.fileUploaded(f.id, missing: bytes == null);
    }
  }

  /// Tải về các ảnh còn thiếu cho Session Cache dưới nền (ưu tiên ảnh lịch giao dịch trước).
  Future<void> _downloadFiles() async {
    if (kIsWeb) {
      await store.pruneLocalFiles(immediate: true);
      return;
    }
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
        while (true) {
          final i = index++;
          if (i >= todo.length) break;
          final id = todo[i];
          try {
            final f = await api.download(id);
            if (f == null) {
              gone.add(id);
            } else {
              await store.saveDownloadedFile(id, f.bytes, f.mime);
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
      store.setMeta('goneFiles', gone.isEmpty ? null : gone.join(','));
      if (todo.isNotEmpty) store.notifyRemoteApplied();
    }
    await store.pruneLocalFiles(immediate: true);
  }

  Future<void> _push() async {
    final cycleOk = _cycleSyncEnabled;
    final dirty = store
        .dirtyRecords()
        .where((r) => (cycleOk || !r.entity.startsWith('cycle')) && !(r.entity == E.attachments && _holdBackAttachment(r.data)))
        .toList();
    // Chụp phiên bản sửa CÙNG lúc với nội dung sẽ gửi (không có await ở giữa): người dùng sửa tiếp trong lúc request đang bay
    // thì phiên bản đổi → phản hồi không bỏ cờ chờ đồng bộ của bản mới (không mất thay đổi).
    final seqs = {for (final r in dirty) '${r.entity}|${r.data['id']}': store.editSeq(r.entity, r.data['id'] as String)};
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
        if (accepted.contains(r.data['id'])) store.markSynced(r.entity, r.data['id'] as String, seq: seqs['${r.entity}|${r.data['id']}']);
      }
      final rejList = res['rejected'] as List?;
      if (rejList != null) {
        for (final raw in rejList) {
          if (raw is Map) {
            final rej = Map<String, dynamic>.from(raw);
            if (skipPre && rej['entity'] == E.savingsJars && preCreated.contains(rej['id'])) continue;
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
  /// Máy chủ gửi Retry-After → dùng giá trị đó (tối đa 5 phút).
  @visibleForTesting
  static Duration retryDelay(int attempt, {Duration? retryAfter, double jitter = 0}) {
    const cap = Duration(minutes: 5);
    if (retryAfter != null) return retryAfter > cap ? cap : retryAfter;
    final base = Duration(seconds: 2) * (1 << (attempt - 1).clamp(0, 10));
    final d = base > cap ? cap : base;
    return d * (1 + jitter.clamp(-0.2, 0.2));
  }

  /// Lần thử lại hàng đợi kế tiếp (lỗi tạm thời trước đó), null = gửi được ngay.
  DateTime? get outboxRetryAt {
    final raw = store.meta(_retryKey);
    if (raw == null) return null;
    final m = jsonDecode(raw) as Map<String, dynamic>;
    return DateTime.tryParse(m['at'] as String? ?? '');
  }

  /// Gửi bài viết / tin nhắn đang chờ theo đúng thứ tự soạn. ID do máy sinh nên gửi lại (kể cả khi máy chủ đã ghi nhưng
  /// phản hồi bị mất) không tạo bản trùng.
  ///  - Lỗi tạm thời (mất mạng, timeout, 408/425/429/5xx): GIỮ mục và mọi mục sau nó, hẹn thử lại theo backoff / Retry-After.
  ///  - Lỗi nghiệp vụ (4xx khác): bỏ khỏi hàng gửi — tin nhắn thành "message_failed" (Gửi lại / Hủy), bài viết còn bản nháp.
  ///  - Mục của tài khoản khác (đổi tài khoản giữa chừng) → bỏ, không gửi dưới phiên hiện tại.
  Future<void> _sendOutbox({bool respectBackoff = false}) async {
    final waitUntil = outboxRetryAt;
    if (respectBackoff && waitUntil != null && DateTime.now().isBefore(waitUntil)) return;
    final me = store.meta('lastUserId');
    for (final item in store.outbox()) {
      if (item.kind == 'message_failed') continue; // chờ người dùng bấm Gửi lại
      final owner = store.outboxOwner(item.id);
      if (owner != null && me != null && owner != me) {
        store.dequeue(item.id);
        continue;
      }
      try {
        final Map<String, dynamic> result;
        if (item.kind == 'post') {
          // Ảnh của bài phải lên máy chủ TRƯỚC (kể cả khi tắt tự động đồng bộ), nếu không máy chủ bỏ ảnh chưa có → bài mất ảnh.
          await uploadOnly(((item.payload['photoFileIds'] as List?) ?? const []).cast<String>().toSet());
          result = await api.post<Map<String, dynamic>>('/posts', item.payload);
          PostDrafts.onSent(store, item.id);
        } else if (item.kind == 'message') {
          final p = Map<String, dynamic>.from(item.payload);
          final cid = p.remove('conversationId');
          result = await api.post<Map<String, dynamic>>('/conversations/$cid/messages', p);
        } else {
          result = {};
        }
        store.dequeue(item.id);
        store.setMeta(_retryKey, null);
        _sent.add((kind: item.kind, result: result));
      } on ApiException catch (e) {
        if (e.transient) {
          // Giữ nguyên hàng đợi (cả các mục sau, để không đảo thứ tự tin nhắn), hẹn lần thử lại
          final prev = store.meta(_retryKey);
          final attempt = (prev == null ? 0 : ((jsonDecode(prev) as Map)['n'] as int? ?? 0)) + 1;
          final wait = retryDelay(attempt, retryAfter: e.retryAfter, jitter: (Random().nextDouble() - 0.5) * 0.4);
          store.setMeta(_retryKey, jsonEncode({'n': attempt, 'at': DateTime.now().add(wait).toIso8601String(), 'error': e.message}));
          if (e.offline) rethrow; // mất mạng: lượt đồng bộ báo "ngoại tuyến", có mạng lại sẽ tự chạy
          _debounce?.cancel();
          _debounce = Timer(wait, _autoRun);
          return;
        }
        store.dequeue(item.id); // lỗi nghiệp vụ (vd hết quyền) → bỏ khỏi hàng gửi, tránh kẹt hàng đợi
        if (item.kind == 'message') {
          store.enqueue('message_failed', {...item.payload, '_error': e.message});
          _failed.add((id: item.id, conversationId: item.payload['conversationId'] as String?, message: e.message));
        }
      }
    }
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
    final query = <String, dynamic>{if (cursor != null) 'cursor': cursor, if (since != null) 'since': since, if (shouldFullPull) 'full': 'true'};
    final res = await api.get<Map<String, dynamic>>('/sync/pull', query: query.isEmpty ? null : query);
    _apply(res['changes'] as Map<String, dynamic>? ?? {});
    await _commitPull(res);
  }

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
