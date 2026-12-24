import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter/foundation.dart';
import 'package:hive_ce_flutter/hive_flutter.dart';
import 'package:uuid/uuid.dart';

import 'file_store.dart';
import 'models.dart' show AttachmentOwner;

/// Tên bảng đồng bộ (khớp SyncService.Entities phía server).
class E {
  static const appSettings = 'appSettings';
  static const currencies = 'currencies';
  static const exchangeRates = 'exchangeRates';
  static const accounts = 'accounts';
  static const categories = 'categories';
  static const savingsJars = 'savingsJars';
  static const plans = 'plans';
  static const events = 'events';
  static const eventParticipants = 'eventParticipants';
  static const eventPhotos = 'eventPhotos';
  static const eventItems = 'eventItems';
  static const recurringRules = 'recurringRules';
  static const transactions = 'transactions';
  static const jarTransactions = 'jarTransactions';
  static const debts = 'debts';
  static const debtPayments = 'debtPayments';
  static const netWorthItems = 'netWorthItems';
  static const netWorthValuations = 'netWorthValuations';
  static const netWorthSnapshots = 'netWorthSnapshots';
  static const budgets = 'budgets';
  static const attachments = 'attachments';
  static const priceTables = 'electricityPriceTables';
  static const tiers = 'electricityTiers';
  static const meters = 'electricityMeters';
  static const bills = 'electricityBills';
  static const loveCounters = 'loveCounters';
  static const cycleSettings = 'cycleSettings';
  static const cyclePeriods = 'cyclePeriods';
  static const cycleLogs = 'cycleLogs';
  static const reminders = 'reminders';
  // Nhà cho thuê & quyết toán dịch vụ
  static const rentalProperties = 'rentalProperties';
  static const rentalFloors = 'rentalFloors';
  static const rentalTenants = 'rentalTenants';
  static const rentalMeters = 'rentalMeters';
  static const rentalReadings = 'rentalReadings';
  static const rentalOccupancies = 'rentalOccupancies';
  static const rentalFeeTemplates = 'rentalFeeTemplates';
  static const rentalPeriods = 'rentalPeriods';
  static const rentalStatements = 'rentalStatements';
  static const rentalBills = 'rentalBills';
  static const rentalAllocations = 'rentalAllocations';

  /// Map V2b — nơi quen + mẫu ghi nhanh (đồng bộ theo tài khoản; hồ sơ khách vẫn chỉ trên máy, không qua bảng này).
  static const favoritePlaces = 'favoritePlaces';

  /// Map V4 — chuyến đi (liên kết ID giao dịch, không sao chép; đồng bộ theo tài khoản; khách chỉ trên máy, không qua bảng này).
  static const trips = 'trips';

  /// Thứ tự đẩy lên server (bảng cha trước).
  static const pushOrder = [
    appSettings,
    currencies,
    exchangeRates,
    accounts,
    categories,
    savingsJars,
    plans,
    events,
    eventPhotos,
    eventItems,
    recurringRules,
    transactions,
    jarTransactions,
    debts,
    debtPayments,
    netWorthItems,
    netWorthValuations,
    netWorthSnapshots,
    budgets,
    attachments,
    priceTables,
    tiers,
    meters,
    bills,
    loveCounters,
    cycleSettings,
    cyclePeriods,
    cycleLogs,
    reminders,
    rentalProperties,
    rentalFloors,
    rentalTenants,
    rentalMeters,
    rentalReadings,
    rentalOccupancies,
    rentalFeeTemplates,
    rentalPeriods,
    rentalStatements,
    rentalBills,
    rentalAllocations,
    favoritePlaces,
    trips,
  ];

  /// Bảng mới mà máy chủ CŨ có thể chưa biết: bị từ chối "unknown_entity" thì giữ nguyên chờ đồng bộ (không bỏ sau 5 lần),
  /// không gửi lại trong phiên này và không tính là "còn thay đổi chờ gửi" khi đăng xuất.
  static const optional = {favoritePlaces, trips};

  /// Bảng có phiên bản máy chủ "revision" tăng theo mỗi lần ghi từ thiết bị (xem SyncService.Places.cs).
  static const deviceRevisioned = {favoritePlaces, trips};

  /// Bảng [optional] mà máy chủ cũ chưa nhận: vẫn tính là "còn thay đổi chờ gửi" KHI ĐĂNG XUẤT (để hỏi người dùng trước khi xoá
  /// dữ liệu máy — chuyến đi là dữ liệu người dùng tự tạo, không âm thầm mất).
  static const warnOnLogout = {trips};

  /// Bảng nhà cho thuê (lỗi nghiệp vụ khi đồng bộ → giữ bản nháp, báo xung đột).
  static const rental = {
    rentalProperties,
    rentalFloors,
    rentalTenants,
    rentalMeters,
    rentalReadings,
    rentalOccupancies,
    rentalFeeTemplates,
    rentalPeriods,
    rentalStatements,
    rentalBills,
    rentalAllocations,
  };

  /// Bảng chỉ đọc từ server.
  static const pullOnly = {eventParticipants};
}

const _uuid = Uuid();
String newId() => _uuid.v7();

/// Kho dữ liệu trên máy (offline-first). Mọi màn hình đọc/ghi ở đây; SyncEngine lo đẩy lên server.
///  - records: dữ liệu (JSON) theo "bảng|id"
///  - dirty:   bản ghi đã sửa chưa đồng bộ (giá trị = số lần thử lỗi)
///  - files:   ảnh chụp/chọn chưa upload → nội dung nằm trong FileStore (file trên đĩa / IndexedDB, KHÔNG nạp vào RAM),
///             ở đây chỉ giữ mô tả (file_meta). Upload xong thì xoá (dọn cache)
///  - outbox:  hàng đợi bài viết / tin nhắn soạn lúc offline
///  - meta:    token, mốc đồng bộ, cài đặt máy
class LocalStore extends ChangeNotifier {
  /// Tăng mỗi khi dữ liệu thay đổi — dùng để biết khi nào cần dựng lại các chỉ mục/bộ đệm.
  int version = 0;

  /// Phiên bản riêng từng bảng: thêm 1 giao dịch thì chỉ phần tính toán liên quan giao dịch phải làm lại,
  /// lịch trình / danh mục / tài khoản… giữ nguyên kết quả đã tính.
  final _entityVer = <String, int>{};
  int _epoch = 0; // tăng khi xoá sạch dữ liệu

  /// Phiên dữ liệu: đổi khi xoá sạch (đăng xuất) → form mở từ phiên cũ không được ghi vào phiên mới.
  int get epoch => _epoch;
  int entityVersion(String entity) => (_entityVer[entity] ?? 0) + _epoch * 1000000;
  void _bump(String entity) => _entityVer[entity] = (_entityVer[entity] ?? 0) + 1;

  /// Khoá phiên bản cho nhiều bảng (dùng làm khoá bộ đệm).
  String versionKey(List<String> entities) => '${identityHashCode(this)}:${entities.map(entityVersion).join(',')}';

  @override
  void notifyListeners() {
    version++;
    super.notifyListeners();
  }

  late Box<String> _records;
  late Box<int> _dirty;

  /// Số lần sửa của từng bản ghi chờ đồng bộ (chỉ trong bộ nhớ). [SyncEngine] chụp số này lúc gửi; phản hồi về mà số đã đổi
  /// (người dùng sửa tiếp trong lúc request đang bay) → KHÔNG bỏ cờ chờ đồng bộ, lần sau đẩy bản mới.
  final Map<String, int> _editSeq = {};

  Future<void> _markDirty(String key, {bool keepTries = false}) {
    _editSeq[key] = (_editSeq[key] ?? 0) + 1;
    return boxPut(_dirty, key, keepTries ? (_dirty.get(key) ?? 0) : 0);
  }

  /// Phiên bản sửa hiện tại của bản ghi (để so khi nhận phản hồi đồng bộ).
  int editSeq(String entity, String id) => _editSeq['$entity|$id'] ?? 0;

  /// Bản ghi đã bị sửa tiếp sau lần chụp [seq] chưa.
  bool _changedSince(String key, int? seq) => seq != null && (_editSeq[key] ?? 0) != seq;
  late Box<String> _meta;
  late FileStore _blobs;

  /// Ảnh vừa chọn đang được ghi xuống đĩa (vài trăm ms) — giữ tạm để hiển thị/tải lên ngay, ghi xong thì bỏ.
  final Map<String, Uint8List> _writing = {};
  final Map<String, Future<void>> _writes = {};
  final Set<Future<void>> _diskJobs = {}; // mọi lượt ghi nội dung ảnh đang chạy (thêm ảnh, tải về) — [wipe] chờ xong rồi mới xoá

  Future<void> _writeBlob(String id, Uint8List bytes) {
    final job = _blobs.write(id, bytes);
    _diskJobs.add(job);
    return job.whenComplete(() => _diskJobs.remove(job));
  }

  late Box<String> _fileMeta; // ảnh chờ tải lên
  late Box<String> _localFiles; // ảnh đã có trong tệp trên máy (đã tải lên hoặc tải về) — id → "mime|thời điểm lưu (ms)"
  late Box<String> _outbox;

  final Map<String, Map<String, Map<String, dynamic>>> _cache = {};

  /// Lần ghi đĩa còn dở của [put] / [restoreLocal] theo "bảng|id" (bản ghi + cờ chờ đồng bộ), và các khoá có lần ghi gần nhất bị lỗi.
  /// Hive đổi bộ nhớ của box ngay rồi mới ghi tệp: lỗi ghi CHỈ hiện ở Future của put (box tự quay về giá trị cũ, [_cache] thì không),
  /// còn flush vẫn thành công. Vì vậy [exists] / [getAny] / [persistRecords] không chứng minh được đã ghi — dùng [written].
  final Map<String, Future<void>> _diskWrites = {};
  final Set<String> _diskFailed = {};

  void _track(String key, Future<void> write) {
    _diskFailed.remove(key);
    late final Future<void> t;
    t = write
        .then<void>(
          (_) {},
          onError: (Object e) {
            debugPrint('Kho: ghi đĩa lỗi ${e.runtimeType}'); // không ghi nội dung
            if (identical(_diskWrites[key], t)) _diskFailed.add(key);
          },
        )
        .whenComplete(() {
          if (identical(_diskWrites[key], t)) _diskWrites.remove(key);
        });
    _diskWrites[key] = t;
  }

  /// Bản ghi còn lần ghi đĩa đang dở trong phiên chạy này.
  bool writePending(String entity, String id) => _diskWrites.containsKey('$entity|$id');

  /// Lần ghi gần nhất trong phiên chạy này của bản ghi bị lỗi (bộ nhớ còn, tệp không có).
  bool writeFailed(String entity, String id) => _diskFailed.contains('$entity|$id');

  /// Chờ các lần ghi đĩa đang dở của bản ghi rồi trả kết quả THẬT: true = bản ghi (và cờ chờ đồng bộ) đã được Hive ghi vào tệp
  /// không lỗi, hoặc bản ghi đọc từ đĩa lúc mở kho mà phiên này chưa ghi lại; false = lỗi ghi hoặc không còn bản ghi.
  Future<bool> written(String entity, String id) async {
    final key = '$entity|$id';
    for (var w = _diskWrites[key]; w != null; w = _diskWrites[key]) {
      await w;
    }
    return !_diskFailed.contains(key) && exists(entity, id);
  }

  /// Chỗ ghi một khoá xuống box Hive cho bản ghi, cờ chờ đồng bộ và [setMetaDurable] (null = xoá). Test thay để mô phỏng đĩa
  /// chậm / lỗi bất đồng bộ.
  @protected
  Future<void> boxPut<T>(Box<T> box, String key, T? value) => value == null ? box.delete(key) : box.put(key, value);

  /// Gọi khi có thay đổi local cần đồng bộ (SyncEngine đăng ký).
  VoidCallback? onLocalChange;

  Future<void> init() async {
    await Hive.initFlutter('lht_money');
    await _open();
  }

  /// Dùng trong test: Hive.init(path) đã được gọi trước.
  @visibleForTesting
  Future<void> initForTest({String? filesDir}) => _open(filesDir: filesDir);

  Future<void> _open({String? filesDir}) async {
    _records = await Hive.openBox<String>('records');
    _dirty = await Hive.openBox<int>('dirty');
    _meta = await Hive.openBox<String>('meta');
    _blobs = await FileStore.open(dir: filesDir);
    _fileMeta = await Hive.openBox<String>('file_meta');
    _localFiles = await Hive.openBox<String>('local_files');
    _outbox = await Hive.openBox<String>('outbox');
    await _migrateOldFilesBox();
    for (final key in _records.keys.cast<String>()) {
      final i = key.indexOf('|');
      final entity = key.substring(0, i);
      _cache.putIfAbsent(entity, () => {})[key.substring(i + 1)] = jsonDecode(_records.get(key)!) as Map<String, dynamic>;
    }
  }

  /// Bản cũ để nội dung ảnh trong Hive box 'files' (nạp hết vào RAM khi mở app) → chuyển sang FileStore một lần rồi xoá box.
  Future<void> _migrateOldFilesBox() async {
    try {
      if (!await Hive.boxExists('files')) return;
      final old = await Hive.openBox<Uint8List>('files');
      for (final id in old.keys.cast<String>().toList()) {
        final b = old.get(id);
        if (b != null) await _blobs.write(id, b);
      }
      await old.deleteFromDisk();
    } catch (e) {
      debugPrint('Chuyển kho ảnh cũ lỗi: $e'); // lần mở sau thử lại, không chặn app
    }
  }

  // ------------------------------------------------------------------ Đọc

  List<Map<String, dynamic>> all(String entity, {bool includeDeleted = false}) {
    final m = _cache[entity];
    if (m == null) return [];
    return includeDeleted ? m.values.toList() : m.values.where((r) => r['deletedAt'] == null).toList();
  }

  Map<String, dynamic>? get(String entity, String? id) {
    if (id == null) return null;
    final r = _cache[entity]?[id];
    return r == null || r['deletedAt'] != null ? null : r;
  }

  bool isDirty(String entity, String id) => _dirty.containsKey('$entity|$id');
  int get pendingCount => _dirty.length + _fileMeta.length + _outbox.length;

  // ------------------------------------------------------------------ Ghi

  /// Thêm/sửa bản ghi (đánh dấu cần đồng bộ). Trả về bản ghi đã lưu.
  /// [localOnly] = chỉ lưu trên máy, không bao giờ tự đẩy lên server (kể cả khi sửa sau này) cho tới khi gọi [promoteLocalOnly].
  Map<String, dynamic> put(String entity, Map<String, dynamic> data, {bool notify = true, bool localOnly = false}) {
    final now = DateTime.now().toUtc().toIso8601String();
    final id = (data['id'] as String?) ?? newId();
    final existing = _cache[entity]?[id];
    final rec = <String, dynamic>{...?existing, ...data, 'id': id, 'updatedAt': now};
    rec.remove('_syncError');
    rec['createdAt'] ??= now;
    if (localOnly) rec[kLocalOnly] = true;
    final disk = _write(entity, rec);
    if (rec[kLocalOnly] == true) {
      _track('$entity|$id', disk);
      if (notify) notifyListeners();
      return rec;
    }
    _track('$entity|$id', Future.wait([disk, _markDirty('$entity|$id')]));
    _unmarkSeed('$entity|$id');
    if (notify) _changed();
    return rec;
  }

  /// Báo thay đổi sau một loạt put(notify: false).
  void commit() => _changed();

  void putAll(String entity, Iterable<Map<String, dynamic>> items) {
    for (final i in items) {
      put(entity, i, notify: false);
    }
    _changed();
  }

  /// Xoá mềm (đồng bộ việc xoá lên server).
  /// [notify] = false: ghi ngay nhưng chưa báo (gọi [commit] sau), như [put].
  void remove(String entity, String id, {bool notify = true}) {
    final existing = _cache[entity]?[id];
    if (existing == null) return;
    put(entity, {...existing, 'deletedAt': DateTime.now().toUtc().toIso8601String()}, notify: notify);
    // Tự động xoá mềm các bản ghi con đính kèm ảnh — theo CẶP (loại chủ, id): GUID trùng ở loại khác không bị đụng.
    final photoOwner = switch (entity) {
      E.transactions => AttachmentOwner.transaction,
      E.debts => AttachmentOwner.debt,
      E.debtPayments => AttachmentOwner.debtPayment,
      _ => null,
    };
    if (photoOwner != null) {
      final atts = all(E.attachments).where((a) => a['ownerId'] == id && AttachmentOwner.of(a) == photoOwner).toList();
      for (final a in atts) {
        remove(E.attachments, a['id'] as String, notify: notify);
      }
      // Ảnh công nợ chưa kịp tải lên mà không còn ai dùng → huỷ tải lên (không đẩy ảnh của bản ghi đã xoá lên máy chủ).
      if (photoOwner != AttachmentOwner.transaction) {
        for (final a in atts) {
          cancelPendingUpload(a['fileId'] as String?);
        }
      }
    } else if (entity == E.savingsJars) {
      // Xoá hũ → xoá luôn lịch sử nạp / rút của hũ: tiền đã nạp quay về số dư tài khoản nguồn
      final moves = all(E.jarTransactions).where((j) => j['jarId'] == id).toList();
      for (final j in moves) {
        remove(E.jarTransactions, j['id'] as String, notify: notify);
      }
    } else if (entity == E.events) {
      final photos = all(E.eventPhotos).where((p) => p['eventId'] == id).toList();
      for (final p in photos) {
        remove(E.eventPhotos, p['id'] as String, notify: notify);
      }
    }
  }

  Future<void> _write(String entity, Map<String, dynamic> rec) {
    _bump(entity);
    _cache.putIfAbsent(entity, () => {})[rec['id'] as String] = rec;
    return boxPut(_records, '$entity|${rec['id']}', jsonEncode(rec));
  }

  /// Gọi khi bản ghi đang mang dấu xoá mềm bị bỏ hẳn khỏi máy (máy chủ từ chối, dọn bản ghi…), TRƯỚC khi bỏ: nơi cần nhớ
  /// "người dùng đã xoá" (biên nhận Nhập nhanh) ghi lại theo ID, để khoản đã xoá không bị coi là "không còn trong sổ".
  void Function(String entity, String id)? onDeletedDropped;

  void _dropping(String entity, String id) {
    if (_cache[entity]?[id]?['deletedAt'] != null) onDeletedDropped?.call(entity, id);
  }

  void _changed() {
    notifyListeners();
    onLocalChange?.call();
  }

  // ------------------------------------------------------------------ Đồng bộ

  /// Đếm nhanh số bản ghi chờ đẩy (không dựng danh sách), tuỳ chọn bỏ qua dữ liệu chu kỳ.
  int dirtyCount({bool includeCycle = true}) {
    if (includeCycle) return _dirty.length;
    var n = 0;
    for (final k in _dirty.keys) {
      if (!(k as String).startsWith('cycle')) n++;
    }
    return n;
  }

  /// Danh sách thay đổi chờ đẩy lên, theo thứ tự phụ thuộc.
  List<({String entity, Map<String, dynamic> data})> dirtyRecords() {
    final out = <({String entity, Map<String, dynamic> data})>[];
    final byEntity = <String, List<String>>{};
    for (final k in _dirty.keys.cast<String>()) {
      final i = k.indexOf('|');
      (byEntity[k.substring(0, i)] ??= []).add(k.substring(i + 1));
    }
    for (final entity in E.pushOrder) {
      for (final id in byEntity[entity] ?? const <String>[]) {
        final rec = _cache[entity]?[id];
        if (rec != null) out.add((entity: entity, data: rec));
      }
    }
    return out;
  }

  /// Bỏ cờ chờ đồng bộ. [seq] = phiên bản sửa lúc gửi: bản ghi đã bị sửa tiếp thì giữ cờ để lần sau đẩy bản mới.
  void markSynced(String entity, String id, {int? seq}) {
    final key = '$entity|$id';
    if (_changedSince(key, seq)) return;
    _dirty.delete(key);
    _editSeq.remove(key);
    if (entity == E.attachments) {
      final rec = _cache[entity]?[id];
      if (rec != null && rec['_syncError'] != null) {
        _write(entity, {...rec}..remove('_syncError'));
        notifyListeners();
      }
    }
  }

  // ------------------------------------------------------------------ Chỉ lưu trên máy

  /// Trường đánh dấu bản ghi chỉ lưu trên máy (không gửi lên server; trường bắt đầu bằng "_" cũng bị lọc khi đẩy).
  static const kLocalOnly = '_localOnly';

  /// Số bản ghi (chưa xoá) đang chỉ lưu trên máy, theo bảng.
  Map<String, int> localOnlyCounts() {
    final out = <String, int>{};
    for (final e in _cache.entries) {
      final n = e.value.values.where((r) => r[kLocalOnly] == true && r['deletedAt'] == null).length;
      if (n > 0) out[e.key] = n;
    }
    return out;
  }

  /// Đưa mọi bản ghi "chỉ lưu trên máy" vào hàng đợi đồng bộ, kèm ảnh của chúng (xếp hàng tải lên).
  void promoteLocalOnly() {
    final files = <String>{};
    for (final entity in E.pushOrder) {
      for (final rec in (_cache[entity]?.values ?? const <Map<String, dynamic>>[]).where((r) => r[kLocalOnly] == true).toList()) {
        final copy = {...rec}..remove(kLocalOnly);
        _write(entity, copy);
        _markDirty('$entity|${copy['id']}');
        if (copy['deletedAt'] == null) {
          for (final e in copy.entries) {
            if (e.value is String && (e.key == 'fileId' || e.key.endsWith('FileId'))) files.add(e.value as String);
          }
        }
      }
    }
    files.forEach(queueUpload);
    _changed();
  }

  /// Xếp hàng tải lên một ảnh đã có trong tệp trên máy.
  void queueUpload(String id) {
    final local = _localFiles.get(id);
    if (local == null || _fileMeta.containsKey(id)) return;
    final mime = local.split('|').first;
    _fileMeta.put(id, jsonEncode({'mime': mime, 'name': mime == 'image/png' ? 'photo.png' : 'photo.jpg'}));
  }

  /// Có bản ghi [id] trên máy không (kể cả đã xoá).
  bool exists(String entity, String id) => _cache[entity]?.containsKey(id) ?? false;

  /// Lưu ảnh vào tệp trên máy mà KHÔNG xếp hàng tải lên (dữ liệu chỉ lưu trên máy).
  Future<void> saveLocalFile(String id, Uint8List bytes, String mime) => saveDownloadedFile(id, bytes, mime);

  /// Xoá hẳn bản ghi cục bộ (chỉ dùng để dọn bản ghi bị server từ chối chưa bao giờ lên server).
  void discardLocal(String entity, String id) {
    final key = '$entity|$id';
    _dropping(entity, id);
    _diskWrites.remove(key);
    _diskFailed.remove(key);
    _dirty.delete(key);
    _cache[entity]?.remove(id);
    _bump(entity);
    _records.delete(key);
    // Bản ghi công nợ bị bỏ (chưa từng được máy chủ nhận) → bỏ luôn liên kết ảnh của nó trên máy, huỷ ảnh chờ tải lên.
    final photoOwner = entity == E.debts ? AttachmentOwner.debt : (entity == E.debtPayments ? AttachmentOwner.debtPayment : null);
    if (photoOwner != null) {
      for (final a
          in (_cache[E.attachments]?.values ?? const <Map<String, dynamic>>[])
              .where((a) => a['ownerId'] == id && AttachmentOwner.of(a) == photoOwner)
              .toList()) {
        final aKey = '${E.attachments}|${a['id']}';
        _dirty.delete(aKey);
        _cache[E.attachments]!.remove(a['id']);
        _records.delete(aKey);
        _bump(E.attachments);
        cancelPendingUpload(a['fileId'] as String?);
      }
    }
    notifyListeners();
  }

  /// Bản ghi [id] kể cả đã xoá mềm (null = chưa từng có trên máy).
  Map<String, dynamic>? getAny(String entity, String id) => _cache[entity]?[id];

  /// Trả bản ghi về đúng ảnh chụp trước đó (rollback nhóm ghi lỗi giữa chừng): [old] null = bỏ hẳn bản mới tạo.
  void restoreLocal(String entity, String id, Map<String, dynamic>? old, {required bool dirty}) {
    if (old == null) {
      discardLocal(entity, id);
      return;
    }
    final key = '$entity|$id';
    _track(key, Future.wait([_write(entity, old), dirty ? _markDirty(key, keepTries: true) : _dirty.delete(key)]));
  }

  /// Bản ghi bị server từ chối: với lỗi nghiệp vụ công nợ thì gắn cờ `_syncError` để UI hiển thị & loại khỏi số dư;
  /// các lỗi conflict/forbidden thì bỏ bản local chờ pull; lỗi khác thử lại tối đa 5 lần.
  /// Lý do server từ chối thao tác tiền của hũ (xem SyncService phía server).
  static const rentalRejections = {
    'revision_conflict',
    'rental_invalid',
    'rental_ref',
    'rental_total',
    'rental_cycle',
    'allocation_exceeds',
    'rental_locked',
    'rental_deleted',
  };

  /// Lý do máy chủ từ chối liên kết ảnh công nợ (xem SyncService.DebtPhotos phía server).
  static const debtPhotoRejections = {'parent_missing', 'debt_deleted', 'payment_deleted', 'file_missing', 'file_invalid'};
  static const ledgerRejections = {'jar_insufficient', 'linked_operation', 'operation_rejected', 'currency_locked', 'currency_mismatch', 'account_invalid'};

  /// Nhật ký thao tác hũ bị máy chủ từ chối (giữ để người dùng xem / xử lý, KHÔNG tự gửi lại). Tối đa 20 mục mới nhất.
  static const jarRejectionsKey = 'jarRejections';

  /// Bản nháp giao dịch bị máy chủ từ chối vì bản web mới hơn (revision_conflict). Tối đa 20 mục mới nhất, giữ tới khi người dùng xử lý.
  static const txnConflictsKey = 'txnConflicts';

  void _logTxnConflict(Map<String, dynamic> draft) {
    final list = txnConflicts()..removeWhere((e) => e['id'] == draft['id']);
    list.insert(0, {
      for (final e in draft.entries)
        if (!e.key.startsWith('_')) e.key: e.value,
      '_conflictAt': DateTime.now().toIso8601String(),
    });
    setMeta(txnConflictsKey, jsonEncode(list.take(20).toList()));
  }

  /// Danh sách bản nháp giao dịch xung đột (mới nhất trước).
  List<Map<String, dynamic>> txnConflicts() {
    try {
      return (jsonDecode(meta(txnConflictsKey) ?? '[]') as List).whereType<Map>().map((m) => Map<String, dynamic>.from(m)).toList();
    } catch (_) {
      return [];
    }
  }

  /// Bỏ bản nháp xung đột (giữ bản máy chủ).
  void dismissTxnConflict(String id) {
    final list = txnConflicts()..removeWhere((e) => e['id'] == id);
    setMeta(txnConflictsKey, list.isEmpty ? null : jsonEncode(list));
    notifyListeners();
  }

  /// Áp dụng lại bản nháp lên bản máy chủ HIỆN TẠI (giữ revision máy chủ → lần đẩy sau được chấp nhận như một lần sửa mới).
  /// Trả false nếu máy chưa có bản máy chủ (chưa kéo xong) — thử lại sau khi đồng bộ.
  bool reapplyTxnConflict(String id) {
    final draft = txnConflicts().where((e) => e['id'] == id).firstOrNull;
    final server = _cache[E.transactions]?[id];
    if (draft == null || server == null) return false;
    const editable = {'type', 'amount', 'currencyCode', 'accountId', 'categoryId', 'occurredAt', 'note', 'deletedAt', 'location', 'latitude', 'longitude'};
    put(E.transactions, {
      ...server,
      for (final k in editable)
        if (draft.containsKey(k)) k: draft[k],
    });
    dismissTxnConflict(id);
    return true;
  }

  void _logJarRejection(String entity, String id, String reason, Map<String, dynamic>? rec, String jarId) {
    List<dynamic> list;
    try {
      list = jsonDecode(meta(jarRejectionsKey) ?? '[]') as List;
    } catch (_) {
      list = [];
    }
    list.removeWhere((e) => e is Map && e['id'] == id);
    list.insert(0, {
      'id': id,
      'entity': entity,
      'jarId': jarId,
      'reason': reason,
      'amount': rec?['amount'],
      'note': rec?['note'],
      'accountId': rec?['accountId'],
      'occurredAt': rec?['occurredAt'],
      'operationId': rec?['operationId'],
      'at': DateTime.now().toIso8601String(),
    });
    setMeta(jarRejectionsKey, jsonEncode(list.take(20).toList()));
  }

  void markRejected(String entity, String id, String reason, {int? seq}) {
    final key = '$entity|$id';
    // Bị từ chối là bản CŨ; người dùng đã sửa tiếp → giữ bản mới để lần sau gửi lại, không áp lỗi của bản cũ.
    if (_changedSince(key, seq)) return;
    // Máy chủ cũ chưa biết bảng mới (deploy API trước app): giữ nguyên bản chờ đồng bộ, không tính lần thử.
    if (reason == 'unknown_entity' && E.optional.contains(entity)) return;
    // Nơi quen đã bị máy khác sửa / xoá trước (phiên bản cũ hơn): lấy bản máy chủ, ghi lại tên để báo người dùng, kéo lại đầy đủ
    // (bản máy chủ có thể nằm trước cursor đã lưu nếu lần kéo trước bị bỏ qua vì bản máy đang chờ đẩy).
    if ((entity == E.favoritePlaces || entity == E.trips) && reason == 'conflict') {
      final draft = _cache[entity]?[id];
      _dirty.delete(key);
      if (draft != null) _logPlaceConflict(draft, entity == E.trips ? tripConflictsKey : placeConflictsKey);
      _cache[entity]?.remove(id);
      _bump(entity);
      _records.delete(key);
      setMeta('needFullPull', '1');
      notifyListeners();
      return;
    }
    const debtErrors = {'overpayment', 'locked_has_payments', 'amount_below_paid', 'currency_mismatch', 'debt_deleted', 'invalid_date', 'invalid_due_date'};
    // Ảnh chứng từ công nợ bị từ chối: KHÔNG bỏ ảnh trên máy — gắn lỗi để người dùng thử lại / gỡ.
    if (entity == E.attachments && debtPhotoRejections.contains(reason)) {
      final existing = _cache[entity]?[id];
      if (existing != null && AttachmentOwner.of(existing) >= AttachmentOwner.debt) {
        final fid = existing['fileId'] as String?;
        // Máy chủ chưa có file mà máy còn ảnh → xếp hàng tải lại, giữ liên kết chờ đồng bộ.
        if (reason == 'file_missing' && fid != null && _localFiles.containsKey(fid)) queueUpload(fid);
        final retry = reason == 'parent_missing' || (reason == 'file_missing' && fid != null && _fileMeta.containsKey(fid));
        final tries = (_dirty.get(key) ?? 0) + 1;
        if (!retry || tries >= 5) {
          _dirty.delete(key);
        } else {
          _dirty.put(key, tries);
        }
        _write(entity, {...existing, '_syncError': reason});
        notifyListeners();
        return;
      }
    }
    if ((entity == E.debts || entity == E.debtPayments) && debtErrors.contains(reason)) {
      _dirty.delete(key);
      final existing = _cache[entity]?[id];
      if (existing != null) {
        _write(entity, {...existing, '_syncError': reason});
        notifyListeners();
      }
      return;
    }
    if (ledgerRejections.contains(reason) && (entity == E.jarTransactions || entity == E.transactions || entity == E.savingsJars)) {
      // Thao tác tiền của hũ bị server từ chối (số dư không đủ do thiết bị khác đã rút/chi, nghiệp vụ không trọn vẹn…):
      // bỏ bản local, ghi lỗi để màn hũ báo người dùng, và kéo lại toàn bộ để số dư khớp server (không giữ số dư sai).
      final rec = _cache[entity]?[id];
      final jarId = entity == E.savingsJars ? id : rec?['jarId'] as String?;
      _dropping(entity, id);
      _dirty.delete(key);
      _cache[entity]?.remove(id);
      _bump(entity);
      _records.delete(key);
      if (jarId != null) {
        setMeta('jarSyncError', jsonEncode({'jarId': jarId, 'reason': reason, 'at': DateTime.now().toIso8601String()}));
        _logJarRejection(entity, id, reason, rec, jarId);
      }
      setMeta('needFullPull', '1');
      notifyListeners();
      return;
    }
    // Giao dịch đã được sửa trên web (bởi chính mình hoặc quản trị viên) SAU lần máy này đồng bộ: máy chủ giữ bản web (revision mới hơn).
    // Không ghi đè, không bỏ mất bản nháp: lưu bản nháp vào danh sách xung đột để người dùng đối chiếu / áp dụng lại, lấy bản máy chủ.
    if (entity == E.transactions && reason == 'revision_conflict') {
      final draft = _cache[entity]?[id];
      _dirty.delete(key);
      if (draft != null) _logTxnConflict(draft);
      _cache[entity]?.remove(id);
      _bump(entity);
      _records.delete(key);
      setMeta('needFullPull', '1');
      notifyListeners();
      return;
    }
    // Nhà cho thuê: xung đột phiên bản / dữ liệu không hợp lệ → KHÔNG bỏ bản máy (không LWW mù): gắn cờ để màn hình hiện xung đột,
    // người dùng chọn giữ bản nháp hoặc lấy bản máy chủ.
    if (E.rental.contains(entity) && rentalRejections.contains(reason)) {
      _dirty.delete(key);
      final existing = _cache[entity]?[id];
      if (existing != null) {
        _write(entity, {...existing, '_syncError': reason});
        notifyListeners();
      }
      return;
    }
    // Xoá nhà bị máy chủ từ chối (máy chủ có lịch sử / kỳ đang mở mà máy này chưa thấy) → bỏ tombstone, kéo lại bản máy chủ.
    final propertyDeleteRejected = entity == E.rentalProperties && (reason == 'rental_in_use' || reason == 'rental_period_open');
    if (propertyDeleteRejected) setMeta('needFullPull', '1');
    if (reason == 'conflict' || reason == 'forbidden' || propertyDeleteRejected) {
      // Server đã có bản khác → bỏ bản local, lần pull tới sẽ lấy bản server.
      _dropping(entity, id);
      _dirty.delete(key);
      _cache[entity]?.remove(id);
      _bump(entity);
      _records.delete(key);
      notifyListeners();
      return;
    }
    final tries = (_dirty.get(key) ?? 0) + 1;
    if (tries >= 5) {
      _dirty.delete(key);
    } else {
      _dirty.put(key, tries);
    }
  }

  /// Danh sách nơi quen có thay đổi trên máy bị thay bằng bản mới hơn từ máy khác (tối đa 20 mục mới nhất).
  static const placeConflictsKey = 'map.places.conflicts';

  /// Như [placeConflictsKey] cho chuyến đi (Map V4).
  static const tripConflictsKey = 'map.trips.conflicts';

  void _logPlaceConflict(Map<String, dynamic> draft, String key) {
    List list;
    try {
      list = jsonDecode(meta(key) ?? '[]') as List;
    } catch (_) {
      list = [];
    }
    list.insert(0, {'id': draft['id'], 'name': draft['name'], 'at': DateTime.now().toUtc().toIso8601String()});
    setMeta(key, jsonEncode(list.take(20).toList()));
  }

  /// Máy chủ đã nhận bản gửi với phiên bản [sent] → phiên bản máy chủ giờ là sent + 1 (bảng [E.deviceRevisioned]).
  /// Chỉ đổi trường `revision` (không đánh dấu chờ đồng bộ, không đổi cờ hiện có), để lần sửa kế tiếp không tự xung đột với chính mình.
  void acceptRevision(String entity, String id, int sent) {
    final rec = _cache[entity]?[id];
    if (rec == null) return;
    final cur = (rec['revision'] as num?)?.toInt() ?? 0;
    if (cur != sent) return;
    _write(entity, {...rec, 'revision': sent + 1});
  }

  /// Số bản ghi chờ đẩy của các bảng [entities].
  int dirtyCountOf(Set<String> entities) {
    if (entities.isEmpty) return 0;
    var n = 0;
    for (final k in _dirty.keys) {
      final key = k as String;
      if (entities.contains(key.substring(0, key.indexOf('|')))) n++;
    }
    return n;
  }

  /// Ghi dữ liệu từ server. Bỏ qua nếu local đang có sửa đổi chưa đẩy lên.
  void applyRemote(String entity, Map<String, dynamic> data) {
    final id = data['id'] as String;
    if (_dirty.containsKey('$entity|$id')) return;
    // Server trả về đúng bản máy vừa đẩy lên (chỉ khác mốc thời gian / định dạng) → giữ nguyên, KHÔNG tăng phiên bản bảng:
    // tránh mọi màn tính lại lần nữa vài giây sau mỗi lần lưu.
    final cur = _cache[entity]?[id];
    if (cur != null && sameContent(cur, data)) return;
    _write(entity, data);
  }

  static const _ignoredOnCompare = {'updatedAt', 'createdAt', 'userId'};

  /// [remote] có cùng nội dung với [local] không (bỏ qua mốc thời gian, `userId`; số so theo giá trị, ngày giờ so theo thời điểm).
  /// Trường chỉ có ở máy (vd `accountName`) không tính.
  @visibleForTesting
  static bool sameContent(Map<String, dynamic> local, Map<String, dynamic> remote) {
    for (final e in remote.entries) {
      if (_ignoredOnCompare.contains(e.key)) continue;
      if (!_sameValue(local[e.key], e.value)) return false;
    }
    return true;
  }

  static bool _sameValue(Object? a, Object? b) {
    if (a == b) return true;
    if (a is num && b is num) return a.toDouble() == b.toDouble();
    if (a is String && b is String && a.length >= 19 && b.length >= 19 && a[4] == '-' && b[4] == '-') {
      final da = DateTime.tryParse(a), db = DateTime.tryParse(b);
      return da != null && db != null && da.isAtSameMomentAs(db);
    }
    if (a is List && b is List) {
      if (a.length != b.length) return false;
      for (var i = 0; i < a.length; i++) {
        if (!_sameValue(a[i], b[i])) return false;
      }
      return true;
    }
    if (a is Map && b is Map) {
      if (a.length != b.length) return false;
      for (final k in b.keys) {
        if (!_sameValue(a[k], b[k])) return false;
      }
      return true;
    }
    return false;
  }

  void notifyRemoteApplied() => notifyListeners();

  // ------------------------------------------------------------------ Seed

  Set<String> get _seedKeys => (jsonDecode(_meta.get('seedKeys') ?? '[]') as List).cast<String>().toSet();

  void markSeed(Iterable<String> keys) => _meta.put('seedKeys', jsonEncode({..._seedKeys, ...keys}.toList()));

  void _unmarkSeed(String key) {
    final s = _seedKeys;
    if (s.remove(key)) _meta.put('seedKeys', jsonEncode(s.toList()));
  }

  /// Xoá dữ liệu mặc định chưa sửa (khi đăng nhập vào tài khoản đã có dữ liệu trên server).
  void dropUntouchedSeeds() {
    for (final key in _seedKeys) {
      final i = key.indexOf('|');
      _cache[key.substring(0, i)]?.remove(key.substring(i + 1));
      _bump(key.substring(0, i));
      _records.delete(key);
      _dirty.delete(key);
    }
    _meta.delete('seedKeys');
  }

  /// Xoá toàn bộ dữ liệu người dùng trên máy (đăng xuất).
  Future<void> wipe() async {
    _cache.clear();
    _diskWrites.clear();
    _diskFailed.clear();
    _epoch++;
    await _records.clear();
    await _dirty.clear();
    _editSeq.clear();
    _writing.clear();
    // Ảnh đang ghi dở phải ghi xong rồi mới xoá: xoá trước thì lượt ghi đó đặt ảnh của người cũ trở lại máy.
    while (_diskJobs.isNotEmpty) {
      await Future.wait([for (final j in _diskJobs.toList()) j.then((_) {}, onError: (_) {})]);
    }
    await _blobs.clear();
    await _fileMeta.clear();
    await _localFiles.clear();
    await _outbox.clear();
    for (final k in _meta.keys.cast<String>().where((k) => k != 'apiUrl').toList()) {
      await _meta.delete(k);
    }
    notifyListeners();
  }

  // ------------------------------------------------------------------ Meta

  String? meta(String key) => _meta.get(key);
  void setMeta(String key, String? value) => value == null ? _meta.delete(key) : _meta.put(key, value);

  /// Như [setMeta] nhưng chờ ghi đĩa thật (put / delete của Hive rồi flush). false = chưa ghi được (lỗi đĩa, kho đã đóng) —
  /// Hive tự trả box về giá trị cũ. Không ghi nhật ký nội dung.
  Future<bool> setMetaDurable(String key, String? value) async {
    try {
      await boxPut(_meta, key, value);
      await persistMeta();
      return true;
    } catch (e) {
      debugPrint('Kho: ghi meta lỗi ${e.runtimeType}');
      return false;
    }
  }

  // ------------------------------------------------------------------ File ảnh

  /// Lưu ảnh mới (chưa upload) và xếp hàng upload. Trả về fileId dùng ngay được.
  /// Nội dung ghi xuống đĩa (FileStore), không giữ trong RAM.
  /// [uploadBytes] (P0.4): ảnh gốc vượt trần đã được nén MỘT lần → bản nén lưu riêng (`{id}_up`) và là thứ được tải lên ở mọi lần
  /// gửi lại (không nén lặp); [bytes] — ảnh GỐC — vẫn là bản xem trên máy. Tải xong thì bỏ bản nén.
  String addFile(Uint8List bytes, String mime, {String? name, Uint8List? uploadBytes, String? uploadMime}) {
    final id = newId();
    _writing[id] = bytes;
    _fileMeta.put(
      id,
      jsonEncode({
        'mime': mime,
        'name': name ?? 'photo.jpg',
        'size': uploadBytes?.length ?? bytes.length,
        if (uploadBytes != null) ...{'up': true, 'upMime': uploadMime ?? 'image/jpeg', 'origSize': bytes.length},
      }),
    );
    final writes = [_writeBlob(id, bytes), if (uploadBytes != null) _writeBlob(_upKey(id), uploadBytes)];
    _writes[id] = Future.wait(writes).whenComplete(() {
      _writing.remove(id);
      _writes.remove(id);
      onLocalChange?.call(); // ghi xong mới báo đồng bộ → lúc upload chắc chắn đọc được file
    });
    return id;
  }

  static String _upKey(String id) => '${id}_up';

  Map<String, dynamic>? _pendingMeta(String? id) {
    final raw = id == null ? null : _fileMeta.get(id);
    return raw == null ? null : (jsonDecode(raw) as Map).cast<String, dynamic>();
  }

  /// Nội dung sẽ TẢI LÊN cho ảnh [id]: bản đã nén (nếu ảnh gốc vượt trần) hoặc chính ảnh gốc. Không bao giờ nén lại ở đây.
  Future<Uint8List?> readUploadBytes(String id) async {
    await _writes[id];
    if (_pendingMeta(id)?['up'] == true) {
      final up = await _blobs.read(_upKey(id));
      if (up != null) return up;
    }
    return readFile(id);
  }

  /// Số byte sẽ tải lên của ảnh đang chờ (null = mục cũ chưa ghi kích thước / không còn chờ).
  int? uploadSize(String? id) => (_pendingMeta(id)?['size'] as num?)?.toInt();

  /// Ảnh [id] đã được nén một lần trước khi tải lên.
  bool isCompressedUpload(String? id) => _pendingMeta(id)?['up'] == true;

  /// Lần thử lại kế tiếp của ảnh (lỗi tạm thời): số lần đã thử và mốc được thử lại.
  ({int n, DateTime? at}) uploadRetry(String id) {
    final m = _pendingMeta(id);
    return (n: (m?['n'] as num?)?.toInt() ?? 0, at: DateTime.tryParse(m?['at'] as String? ?? ''));
  }

  void markUploadRetry(String id, int n, DateTime at) {
    final m = _pendingMeta(id);
    if (m == null) return;
    _fileMeta.put(id, jsonEncode({...m, 'n': n, 'at': at.toIso8601String()}));
  }

  /// Ảnh này có bản trong tệp trên máy không (chờ tải lên, đã tải lên hoặc đã tải về).
  /// Không đọc nội dung → rẻ, gọi trong build() thoải mái.
  bool hasLocalFile(String? id) => id != null && (_fileMeta.containsKey(id) || _localFiles.containsKey(id));

  /// Số ảnh đang lưu trong tệp trên máy.
  int get localFileCount => _localFiles.length + _fileMeta.length;

  /// Đọc nội dung ảnh trên máy (từ đĩa / IndexedDB), null nếu không có.
  Future<Uint8List?> readFile(String id) async => _writing[id] ?? await _blobs.read(id);

  List<({String id, String mime, String name})> pendingUploads() => [
    for (final id in _fileMeta.keys.cast<String>())
      if (jsonDecode(_fileMeta.get(id)!) as Map case final m)
        (id: id, mime: (m['up'] == true ? m['upMime'] : m['mime']) as String, name: m['up'] == true ? 'photo.jpg' : m['name'] as String),
  ];

  /// Ảnh [id] đang chờ tải lên (chưa lên máy chủ).
  bool isPendingUpload(String? id) => id != null && _fileMeta.containsKey(id);

  /// Lỗi tải lên gần nhất của ảnh (máy chủ từ chối: quá lớn / sai định dạng…), null = chưa lỗi.
  String? uploadError(String? id) {
    final raw = id == null ? null : _fileMeta.get(id);
    return raw == null ? null : (jsonDecode(raw) as Map)['error'] as String?;
  }

  /// Ghi lỗi tải lên (không bỏ ảnh): lượt đồng bộ tự động bỏ qua ảnh này cho tới khi người dùng thử lại / đồng bộ thủ công.
  /// [permanent] = máy chủ từ chối hẳn (413 / 415 / 422…) — gửi lại y nguyên vô ích; false = hết lượt thử lại lỗi tạm thời.
  void markUploadFailed(String id, String error, {bool permanent = true}) {
    final raw = _fileMeta.get(id);
    if (raw == null) return;
    _fileMeta.put(id, jsonEncode({...(jsonDecode(raw) as Map), 'error': error, 'permanent': permanent}));
    notifyListeners();
  }

  /// Ảnh bị máy chủ từ chối hẳn (không phải hết lượt thử lại).
  bool uploadRejected(String? id) => _pendingMeta(id)?['permanent'] == true && _pendingMeta(id)?['error'] != null;

  /// Bỏ lỗi tải lên để lượt đồng bộ sau thử lại. Trả true nếu ảnh còn trong hàng chờ.
  bool clearUploadError(String id) {
    final raw = _fileMeta.get(id);
    if (raw == null) return false;
    final m = Map<String, dynamic>.from(jsonDecode(raw) as Map)
      ..remove('error')
      ..remove('permanent')
      ..remove('n')
      ..remove('at');
    _fileMeta.put(id, jsonEncode(m));
    notifyListeners();
    return true;
  }

  /// Huỷ tải lên ảnh [id] nếu không còn bản ghi nào dùng (ảnh vừa chọn rồi bỏ / bản ghi đã xoá trước khi kịp tải lên).
  /// Tệp trên máy được dọn sau theo [pruneLocalFiles] (giữ thời gian chờ như mọi ảnh khác).
  void cancelPendingUpload(String? id) {
    if (id == null || !_fileMeta.containsKey(id) || referencedFileIds().contains(id)) return;
    final m = _fileMeta.get(id);
    _fileMeta.delete(id);
    _blobs.delete(_upKey(id));
    _localFiles.put(id, '${m == null ? 'image/jpeg' : (jsonDecode(m) as Map)['mime']}|${DateTime.now().millisecondsSinceEpoch}');
  }

  /// Upload xong: bỏ khỏi hàng đợi nhưng GIỮ tệp trên máy (xem được khi không có mạng).
  /// [missing] = ảnh đã mất trên máy (không còn gì để tải) → chỉ bỏ khỏi hàng đợi, tránh kẹt mãi.
  Future<void> fileUploaded(String id, {bool missing = false}) async {
    await _writes[id]; // còn đang ghi thì đợi xong
    final m = _fileMeta.get(id);
    // Không còn trong hàng đợi: đã huỷ tải (tệp đã ghi nhận lúc huỷ) hoặc đã đăng xuất trong lúc tải lên (tệp đã xoá).
    if (m == null && !missing) return;
    final e = _epoch;
    await _fileMeta.delete(id);
    if (e != _epoch) return;
    if (m != null && (jsonDecode(m) as Map)['up'] == true) await _blobs.delete(_upKey(id)); // bản nén chỉ để gửi; ảnh gốc giữ lại
    if (e != _epoch) return;
    if (missing) {
      await _blobs.delete(id);
    } else {
      await _localFiles.put(id, '${m == null ? 'image/jpeg' : (jsonDecode(m) as Map)['mime']}|${DateTime.now().millisecondsSinceEpoch}');
    }
    notifyListeners();
  }

  /// Ảnh tải về từ server → lưu vào tệp trên máy.
  /// [epoch] = [LocalStore.epoch] lúc BẮT ĐẦU tải: dữ liệu đã bị xoá từ đó (đăng xuất, đổi tài khoản) → bỏ ảnh, không lưu.
  Future<void> saveDownloadedFile(String id, Uint8List bytes, String mime, {int? epoch}) async {
    final e = epoch ?? _epoch;
    if (e != _epoch) return;
    await _writeBlob(id, bytes);
    if (e != _epoch) return; // xoá trong lúc ghi: [wipe] đã chờ lượt ghi này rồi xoá tệp
    await _localFiles.put(id, '$mime|${DateTime.now().millisecondsSinceEpoch}');
  }

  /// Bỏ bản đệm của ảnh đã TẢI VỀ từ máy chủ (vd ảnh trong tin vừa bị thu hồi). Không đụng ảnh của mình đang chờ tải lên.
  /// Lần sau cần xem, ảnh được tải lại qua máy chủ (có kiểm tra quyền).
  Future<void> evictDownloadedFile(String id) async {
    if (_fileMeta.containsKey(id) || !_localFiles.containsKey(id)) return;
    await _localFiles.delete(id);
    await _blobs.delete(id);
    notifyListeners();
  }

  /// Các ảnh dữ liệu cá nhân đang dùng: mọi trường "fileId" / "...FileId" của bản ghi chưa xoá.
  Set<String> referencedFileIds() {
    // Chỉ quét lại khi dữ liệu đổi (phiên bản các bảng chỉ tăng) → lượt đồng bộ định kỳ không tốn CPU.
    final sig = _epoch * 1000000 + _entityVer.values.fold<int>(0, (a, b) => a + b);
    if (sig == _refSig) return _refCache;
    final out = <String>{};
    for (final entry in _cache.entries) {
      final entityName = entry.key;
      for (final rec in entry.value.values) {
        if (rec['deletedAt'] != null) continue;
        if (entityName == E.attachments) {
          final ownerId = rec['ownerId'] as String?;
          final parentTable = switch (AttachmentOwner.of(rec)) {
            AttachmentOwner.transaction => E.transactions,
            AttachmentOwner.debt => E.debts,
            AttachmentOwner.debtPayment => E.debtPayments,
            _ => null,
          };
          if (parentTable != null && ownerId != null && get(parentTable, ownerId) == null) continue;
        } else if (entityName == E.eventPhotos) {
          final eventId = rec['eventId'] as String?;
          if (eventId != null) {
            final ev = get(E.events, eventId);
            if (ev == null) continue;
          }
        }
        for (final e in rec.entries) {
          if (e.value is String && (e.key == 'fileId' || e.key.endsWith('FileId'))) out.add(e.value as String);
        }
      }
    }
    _refSig = sig;
    return _refCache = out;
  }

  int _refSig = -1;
  Set<String> _refCache = const {};

  /// Ảnh cần tải về: đang được dùng nhưng chưa có trong tệp trên máy.
  List<String> missingFiles() => [
    for (final id in referencedFileIds())
      if (!hasLocalFile(id)) id,
  ];

  /// Danh sách fileId cần tải về theo thứ tự ưu tiên:
  /// 1. Ảnh của các giao dịch trong 60 ngày gần nhất (tháng này và tháng trước để lướt lịch mượt 100%).
  /// 2. Toàn bộ các ảnh còn lại.
  List<String> prioritizedMissingFiles() {
    final missing = missingFiles().toSet();
    if (missing.isEmpty) return const [];

    final priority = <String>[];
    final now = DateTime.now();
    final cutoff = now.subtract(const Duration(days: 60));

    // 1. Ảnh của các giao dịch gần đây (cho Lịch giao dịch)
    for (final a in all(E.attachments)) {
      final fid = a['fileId'] as String?;
      if (fid != null && missing.contains(fid) && AttachmentOwner.of(a) == AttachmentOwner.transaction) {
        final tx = get(E.transactions, a['ownerId'] as String? ?? '');
        if (tx != null) {
          final date = DateTime.tryParse(tx['occurredAt'] as String? ?? '');
          if (date != null && date.isAfter(cutoff)) {
            priority.add(fid);
            missing.remove(fid);
          }
        }
      }
    }

    // 2. Các ảnh còn lại
    priority.addAll(missing);
    return priority;
  }

  /// Xoá tệp ảnh không còn bản ghi nào dùng (bản ghi đã xoá). Ảnh chờ tải lên luôn được giữ.
  Future<void> pruneLocalFiles({bool immediate = true}) async {
    final used = referencedFileIds();
    // Dọn ngay các ảnh không còn bản ghi nào tham chiếu (vd giao dịch đã xoá) — TRỪ ảnh mới lưu trong [_freshGrace]:
    // ảnh vừa chọn trong form (chưa bấm Lưu nên chưa có bản ghi dùng) có thể đã được đồng bộ tải lên giữa chừng;
    // xoá nó lúc này sẽ làm ảnh biến mất khỏi form (nhất là khi offline).
    final cutoff = DateTime.now().subtract(immediate ? _freshGrace : const Duration(minutes: 30)).millisecondsSinceEpoch;
    for (final id in _localFiles.keys.cast<String>().toList()) {
      if (_fileMeta.containsKey(id)) continue; // ảnh đang chờ upload luôn giữ
      final at = int.tryParse(_localFiles.get(id)!.split('|').last) ?? 0;
      if (!used.contains(id) && at < cutoff) {
        await _localFiles.delete(id);
        await _blobs.delete(id);
      }
    }
  }

  /// Ảnh mới lưu trong khoảng này chưa bị dọn dù chưa có bản ghi nào dùng (đang nằm trong form chưa bấm Lưu).
  static const _freshGrace = Duration(minutes: 10);

  /// Có lưu ảnh ngoại tuyến trên máy không (mặc định false: chỉ dùng server để tiết kiệm dung lượng).
  bool get offlineImages => meta('offlineImages') == 'true';
  void setOfflineImages(bool enable) {
    setMeta('offlineImages', enable ? 'true' : 'false');
    notifyListeners();
  }

  /// Dọn sạch toàn bộ ảnh đã lưu trong máy (chỉ giữ lại ảnh mới tạo đang chờ tải lên server).
  Future<void> clearDownloadedFiles() async {
    for (final id in _localFiles.keys.cast<String>().toList()) {
      if (_fileMeta.containsKey(id)) continue;
      await _localFiles.delete(id);
      await _blobs.delete(id);
    }
    notifyListeners();
  }

  // ------------------------------------------------------------------ Outbox (bài viết/tin nhắn offline)

  void enqueue(String kind, Map<String, dynamic> payload) {
    final id = payload['id'] as String? ?? newId();
    // Gắn tài khoản soạn: mục của tài khoản khác không bao giờ được gửi dưới phiên hiện tại.
    _outbox.put(id, jsonEncode({'kind': kind, 'payload': payload, 'owner': meta('lastUserId')}));
    // Người dùng vừa gửi → thử ngay, không chờ hết lượt backoff của lần lỗi trước (lỗi lại thì backoff tiếp tục tăng)
    final retry = meta('outboxRetry');
    if (retry != null) {
      final items = (jsonDecode(retry) as Map)['items'];
      setMeta(
        'outboxRetry',
        items is Map
            ? jsonEncode({
                'items': {
                  for (final e in items.entries) e.key: {...(e.value as Map), 'at': null},
                },
              })
            : null, // định dạng cũ (một mốc chung) → bỏ
      );
    }
    notifyListeners();
    onLocalChange?.call();
  }

  List<({String id, String kind, Map<String, dynamic> payload})> outbox() => [
    for (final k in _outbox.keys.cast<String>())
      () {
        final m = jsonDecode(_outbox.get(k)!) as Map<String, dynamic>;
        return (id: k, kind: m['kind'] as String, payload: m['payload'] as Map<String, dynamic>);
      }(),
  ];

  /// Tài khoản đã soạn mục [id] trong hàng đợi (null = mục tạo trước khi có trường này).
  String? outboxOwner(String id) {
    final raw = _outbox.get(id);
    return raw == null ? null : (jsonDecode(raw) as Map<String, dynamic>)['owner'] as String?;
  }

  /// Đợi mọi bản ghi đã ghi (applyRemote / put) và cờ chờ đồng bộ nằm hẳn trên đĩa — gọi trước khi tiến cursor đồng bộ.
  /// Chỉ là flush: lỗi của một lần put trước đó KHÔNG làm flush lỗi (xem [written]).
  Future<void> persistRecords() => Future.wait([_records.flush(), _dirty.flush()]);

  /// Đợi meta (cursor đồng bộ…) nằm hẳn trên đĩa.
  Future<void> persistMeta() => _meta.flush();

  void dequeue(String id) {
    _outbox.delete(id);
    notifyListeners();
  }
}
