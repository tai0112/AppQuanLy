// Sửa hồi quy đồng bộ (LinTin_Sync_Fixes_Plan): Test A — giữ đúng loại yêu cầu khi đồng bộ chồng nhau; Test B — chọn đúng mốc thử lại.
// Máy chủ giả, đồng hồ + hẹn giờ giả (không chờ thời gian thật), dữ liệu cục bộ trong thư mục tạm. Timer định kỳ 60 s không được tạo.
import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hive_ce/hive.dart';
import 'package:lht_money/data/api.dart';
import 'package:lht_money/data/limits.dart';
import 'package:lht_money/data/local_store.dart';
import 'package:lht_money/data/post_draft.dart';
import 'package:lht_money/data/sync.dart';

/// Máy chủ giả: lỗi theo id, có thể giữ một request bằng Completer, ghi lại truy vấn pull.
class _Api extends ApiClient {
  _Api(super.store);
  final failFor = <String, ApiException>{};
  final sent = <String>[];
  final uploadCalls = <String>[];
  final pullQueries = <Map<String, dynamic>>[];

  /// Giữ lần tải lên kế tiếp tới khi Completer hoàn tất (lỗi / thành công).
  Completer<void>? holdUpload;

  @override
  bool get isLoggedIn => true;

  @override
  Future<T> post<T>(String path, [Object? body]) async {
    if (path == '/sync/push') return <String, dynamic>{'accepted': <String>[], 'rejected': <dynamic>[]} as T;
    final id = (body as Map)['id'] as String;
    sent.add(id);
    final e = failFor[id];
    if (e != null) throw e;
    return <String, dynamic>{'id': id} as T;
  }

  @override
  Future<T> get<T>(String path, {Map<String, dynamic>? query, CancelToken? cancelToken}) async {
    if (path == '/sync/pull') pullQueries.add({...?query});
    if (path == '/limits') throw ApiException('Không tìm thấy', status: 404);
    return <String, dynamic>{'changes': <String, dynamic>{}, 'serverTime': '2026-12-23T00:00:00Z'} as T;
  }

  @override
  Future<Map<String, dynamic>> upload(String id, Uint8List bytes, String mime, String name, {ProgressCallback? onProgress, CancelToken? cancelToken}) async {
    uploadCalls.add(id);
    final hold = holdUpload;
    if (hold != null) {
      holdUpload = null;
      await hold.future;
    }
    final e = failFor[id];
    if (e != null) throw e;
    return {'id': id};
  }
}

/// Hẹn giờ giả: chỉ chạy khi [_Clock.advance] đi qua mốc.
class _FakeTimer implements Timer {
  _FakeTimer(this.due, this.cb);
  final DateTime due;
  final void Function() cb;
  bool _active = true;
  int _tick = 0;

  @override
  void cancel() => _active = false;

  @override
  bool get isActive => _active;

  @override
  int get tick => _tick;
}

class _Clock {
  DateTime t = DateTime(2026, 12, 23, 8);
  final timers = <_FakeTimer>[];

  DateTime now() => t;

  Timer newTimer(Duration d, void Function() cb) {
    final f = _FakeTimer(t.add(d.isNegative ? Duration.zero : d), cb);
    timers.add(f);
    return f;
  }

  List<_FakeTimer> get active => timers.where((x) => x.isActive).toList();

  /// Mốc của các hẹn giờ còn sống (giây tính từ [from]).
  List<double> activeAt(DateTime from) => [for (final x in active) x.due.difference(from).inMilliseconds / 1000]..sort();

  /// Đi tới [d] sau hiện tại, chạy lần lượt mọi hẹn giờ tới hạn (đúng thứ tự mốc); sau mỗi lần chạy chờ việc bất đồng bộ lắng xuống.
  Future<void> advance(Duration d, {required bool Function() busy}) async {
    final end = t.add(d);
    while (true) {
      final due = active.where((x) => !x.due.isAfter(end)).toList()..sort((a, b) => a.due.compareTo(b.due));
      if (due.isEmpty) break;
      final x = due.first;
      if (x.due.isAfter(t)) t = x.due;
      x._active = false;
      x._tick++;
      x.cb();
      await settle(busy);
    }
    t = end;
    await settle(busy);
  }
}

/// Chờ việc bất đồng bộ (đọc tệp thật, microtask) xong; [busy] = còn lượt đồng bộ đang chạy (trừ khi đang bị giữ có chủ đích).
Future<void> settle(bool Function() busy) async {
  for (var i = 0; i < 20; i++) {
    await Future<void>.delayed(Duration.zero);
  }
  for (var i = 0; i < 400 && busy(); i++) {
    await Future<void>.delayed(const Duration(milliseconds: 5));
  }
}

void main() {
  late Directory dir;
  late LocalStore store;
  late _Api api;
  late _Clock clock;
  late SyncEngine engine;
  late DateTime t0;
  var held = false; // lượt đầu đang bị giữ có chủ đích (không chờ nó xong khi tiến đồng hồ)

  SyncEngine newEngine() => SyncEngine(store, api)
    ..now = clock.now
    ..newTimer = clock.newTimer;

  Future<void> advance(Duration d) => clock.advance(d, busy: () => !held && engine.isRunning);
  Future<void> advanceTo(Duration sinceT0) => advance(t0.add(sinceT0).difference(clock.t));

  setUp(() async {
    await Hive.close();
    dir = await Directory.systemTemp.createTemp('lht_sync_fixes');
    Hive.init(dir.path);
    store = LocalStore();
    await store.initForTest(filesDir: '${dir.path}/f');
    api = _Api(store);
    clock = _Clock();
    t0 = clock.t;
    held = false;
    engine = newEngine();
    store.setMeta('lastUserId', 'u1');
    store.put(E.accounts, {'name': 'Ví', 'type': 1, 'currencyCode': 'VND', 'openingBalance': 0});
  });

  tearDown(() async {
    engine.dispose();
    await Hive.close();
  });

  Future<String> addPhoto(int n) async {
    final id = store.addFile(Uint8List.fromList(List.filled(n, 7)), 'image/jpeg');
    await store.readUploadBytes(id);
    return id;
  }

  void enqueuePost(String id) {
    PostDrafts.save(store, 'u1', PostDraft(content: 'Bài $id', pendingId: id));
    store.enqueue('post', {'id': id, 'content': 'Bài $id', 'photoFileIds': const <String>[]});
  }

  ApiException rateLimited(int seconds) => ApiException(
    'Quá nhanh',
    status: 429,
    code: 'RATE_LIMITED',
    retryAfter: Duration(seconds: seconds),
  );

  /// Lượt đầu tải ảnh [photo] bị giữ; trong lúc giữ chạy [during]; thả ra với 429 Retry-After 30 s rồi chờ lượt đầu xong.
  Future<void> firstRunHeld(String photo, {required bool manual, required Future<void> Function() during}) async {
    final gate = Completer<void>();
    api.holdUpload = gate;
    api.failFor[photo] = rateLimited(30);
    held = true;
    final first = engine.sync(manual: manual);
    await settle(() => false);
    expect(api.uploadCalls, [photo], reason: 'lượt đầu đang tải ảnh');
    await during();
    held = false;
    gate.complete();
    await first;
    await settle(() => engine.isRunning);
  }

  // ============================================================ Test A
  group('A · gộp yêu cầu đồng bộ khi đang bận', () {
    test('A1: hai lượt TỰ ĐỘNG đến lúc bận không biến thành thủ công — tôn trọng Retry-After 30 s, tới hạn gửi lại đúng một lần cùng Id', () async {
      final photo = await addPhoto(100);
      await firstRunHeld(
        photo,
        manual: false,
        during: () async {
          engine.schedule(Duration.zero);
          await advance(Duration.zero);
          engine.schedule(Duration.zero);
          await advance(Duration.zero);
        },
      );
      expect(store.uploadRetry(photo).at, t0.add(const Duration(seconds: 30)));
      api.failFor.clear();
      await advance(const Duration(milliseconds: 200));
      expect(api.uploadCalls, [photo], reason: 'lượt chờ là tự động → không gửi lại trước Retry-After');
      await advanceTo(const Duration(seconds: 29));
      expect(api.uploadCalls, [photo]);
      await advanceTo(const Duration(seconds: 30));
      expect(api.uploadCalls, [photo, photo], reason: 'tới hạn: gửi lại một lần, cùng Id');
      expect(store.isPendingUpload(photo), isFalse);
      await advanceTo(const Duration(seconds: 120));
      expect(api.uploadCalls, [photo, photo]);
    });

    test('A2: có yêu cầu THỦ CÔNG xen giữa các lượt tự động → lượt chờ là thủ công (gửi ngay, giữ hành vi bấm "Đồng bộ")', () async {
      final photo = await addPhoto(100);
      await firstRunHeld(
        photo,
        manual: false,
        during: () async {
          engine.schedule(Duration.zero);
          await advance(Duration.zero);
          unawaited(engine.sync()); // người dùng bấm "Đồng bộ"
          engine.schedule(Duration.zero);
          await advance(Duration.zero);
        },
      );
      api.failFor.clear();
      await advance(const Duration(milliseconds: 200));
      expect(api.uploadCalls, [photo, photo], reason: 'thủ công: bỏ qua thời gian chờ như trước');
      await advanceTo(const Duration(seconds: 60));
      expect(api.uploadCalls, [photo, photo], reason: 'chỉ một lượt chờ, không gửi trùng');
    });

    test('A3: forceFull được gộp bằng OR nhưng lượt vẫn là tự động (kéo toàn bộ, không bỏ qua Retry-After)', () async {
      final photo = await addPhoto(100);
      await firstRunHeld(
        photo,
        manual: false,
        during: () async {
          unawaited(engine.sync(forceFull: true, manual: false));
          engine.schedule(Duration.zero);
          await advance(Duration.zero);
        },
      );
      api.pullQueries.clear();
      await advance(const Duration(milliseconds: 200));
      expect(api.pullQueries, hasLength(1), reason: 'đúng một lượt chờ');
      expect(api.pullQueries.single['full'], 'true', reason: 'giữ forceFull');
      expect(api.uploadCalls, [photo], reason: 'tự động: chưa tới Retry-After');
    });

    test('A4: tắt tự động đồng bộ — lượt tự động đến lúc bận chỉ gửi bài/tin đang chờ, không mở lại ảnh, tôn trọng Retry-After', () async {
      final photo = await addPhoto(100);
      enqueuePost('p1');
      api.failFor['p1'] = rateLimited(30);
      engine.autoSync = false;
      await advance(const Duration(milliseconds: 300)); // lượt hẹn khi đổi cài đặt (tắt thì chỉ gửi hàng đợi)
      api.sent.clear();
      await firstRunHeld(
        photo,
        manual: true,
        during: () async {
          engine.schedule(Duration.zero);
          await advance(Duration.zero);
          engine.schedule(Duration.zero);
          await advance(Duration.zero);
        },
      );
      expect(api.sent, ['p1']);
      api.failFor.clear();
      await advance(const Duration(milliseconds: 200));
      await advanceTo(const Duration(seconds: 29, milliseconds: 500));
      expect(api.sent, ['p1'], reason: 'bài chưa tới Retry-After');
      expect(api.uploadCalls, [photo]);
      await advanceTo(const Duration(seconds: 31));
      expect(api.sent, ['p1', 'p1'], reason: 'tới hạn: chỉ gửi lại bài, cùng Id');
      expect(api.uploadCalls, [photo], reason: 'tắt tự động đồng bộ → không đánh thức đồng bộ ảnh');
    });

    test('A5: lượt tự động chờ KHÔNG mở lại ảnh đã hết số lần thử', () async {
      final spent = await addPhoto(50);
      store.markUploadFailed(spent, 'Bận (đã thử ${ClientLimits.maxAttempts} lần)', permanent: false);
      final photo = await addPhoto(100);
      await firstRunHeld(
        photo,
        manual: false,
        during: () async {
          engine.schedule(Duration.zero);
          await advance(Duration.zero);
        },
      );
      await advance(const Duration(milliseconds: 200));
      await advanceTo(const Duration(seconds: 60));
      expect(api.uploadCalls.where((x) => x == spent), isEmpty, reason: 'ảnh hết lượt chỉ thử lại khi người dùng bấm');
      expect(store.uploadError(spent), contains('đã thử'));
    });

    test('A6: đổi phiên người dùng khi còn lượt chờ → bỏ lượt chờ của phiên cũ (không chạy, không gửi)', () async {
      final photo = await addPhoto(100);
      await firstRunHeld(
        photo,
        manual: false,
        during: () async {
          unawaited(engine.sync()); // lượt thủ công chờ
        },
      );
      expect(clock.active, isNotEmpty);
      api.failFor.clear();
      api.pullQueries.clear();
      engine.resetSession();
      await advance(const Duration(milliseconds: 200));
      expect(api.pullQueries, isEmpty, reason: 'lượt chờ của phiên cũ đã bị huỷ');
      expect(api.uploadCalls, [photo]);
    });
  });
}
