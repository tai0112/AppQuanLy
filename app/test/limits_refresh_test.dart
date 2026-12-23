// Test D (LinTin_Sync_Fixes_Plan mục 4): làm mới giới hạn công khai khi app đang mở — cache 5 phút từ lần tải thành công, nghỉ 30 s
// sau lỗi, dùng chung một request đang bay, giữ cấu hình tốt gần nhất, không chặn đồng bộ chính, bỏ phản hồi của phiên cũ,
// màn hình đang mở cập nhật ngưỡng mà không mất bản nháp. Máy chủ giả, đồng hồ giả, không mạng.
import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hive_ce/hive.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'package:lht_money/data/api.dart';
import 'package:lht_money/data/limits.dart';
import 'package:lht_money/data/local_store.dart';
import 'package:lht_money/data/post_draft.dart';
import 'package:lht_money/data/sync.dart';
import 'package:lht_money/features/social.dart';
import 'package:lht_money/providers.dart';

const mib = 1024 * 1024;

Map<String, dynamic> limitsJson({int photoBytes = 5 * mib, int messageChars = 4000}) => {
  ...PublicLimits.defaults.toJson(),
  'post': {...(PublicLimits.defaults.toJson()['post'] as Map), 'maxPhotoBytes': photoBytes},
  'message': {'maxChars': messageChars},
};

/// Máy chủ giả: mỗi GET /limits lấy phản hồi kế tiếp từ [replies] (Future để giữ request đang bay).
class _Api extends ApiClient {
  _Api(super.store);
  int limitCalls = 0;
  final replies = <Future<Map<String, dynamic>> Function()>[];

  @override
  bool get isLoggedIn => true;

  @override
  Future<T> post<T>(String path, [Object? body]) async => <String, dynamic>{'accepted': <String>[], 'rejected': <dynamic>[]} as T;

  @override
  Future<T> get<T>(String path, {Map<String, dynamic>? query, CancelToken? cancelToken}) async {
    if (path == '/limits') {
      limitCalls++;
      final next = replies.isEmpty ? () async => limitsJson() : replies.removeAt(0);
      return await next() as T;
    }
    return <String, dynamic>{'changes': <String, dynamic>{}, 'serverTime': '2026-12-23T00:00:00Z'} as T;
  }

  @override
  Future<Map<String, dynamic>> upload(String id, Uint8List bytes, String mime, String name, {ProgressCallback? onProgress, CancelToken? cancelToken}) async => {
    'id': id,
  };
}

void resetLimits() => PublicLimits.debugReset();

void main() {
  late Directory dir;
  late LocalStore store;
  late _Api api;
  var widgetTest = false; // ghi Hive trong vùng thời gian giả của testWidgets không bao giờ xong → không đóng Hive ở tearDown

  setUp(() async {
    widgetTest = false;
    await Hive.close();
    dir = await Directory.systemTemp.createTemp('lht_limits');
    Hive.init(dir.path);
    store = LocalStore();
    await store.initForTest(filesDir: '${dir.path}/f');
    api = _Api(store);
    resetLimits();
  });

  tearDown(() async {
    resetLimits();
    if (!widgetTest) await Hive.close();
  });

  test('D1: hai nơi gọi đồng thời → MỘT request; cả hai nhận cùng kết quả', () async {
    final gate = Completer<Map<String, dynamic>>();
    api.replies.add(() => gate.future);
    final a = PublicLimits.refresh(api, store);
    final b = PublicLimits.refresh(api, store);
    gate.complete(limitsJson(photoBytes: 3 * mib));
    await Future.wait([a, b]);
    expect(api.limitCalls, 1);
    expect(PublicLimits.current.postMaxPhotoBytes, 3 * mib);
  });

  test('D2: trước khi hết hạn cache không tải lặp', () async {
    await PublicLimits.refresh(api, store);
    await PublicLimits.refresh(api, store);
    await PublicLimits.refresh(api, store);
    expect(api.limitCalls, 1);
  });

  test('D3: lỗi → giữ cấu hình tốt gần nhất, KHÔNG thử lại ngay (nghỉ sau lỗi)', () async {
    PublicLimits.current = PublicLimits.fromJson(limitsJson(photoBytes: 4 * mib));
    api.replies.add(() async => throw ApiException('Bận', status: 503));
    await PublicLimits.refresh(api, store);
    expect(PublicLimits.current.postMaxPhotoBytes, 4 * mib);
    await PublicLimits.refresh(api, store);
    await PublicLimits.refresh(api, store);
    expect(api.limitCalls, 1, reason: 'đang trong thời gian nghỉ sau lỗi');
  });

  test('D4: phản hồi không hợp lệ (thiếu nhóm / sai kiểu) → giữ cấu hình tốt gần nhất, không ghi đè bằng mặc định', () async {
    PublicLimits.current = PublicLimits.fromJson(limitsJson(photoBytes: 4 * mib));
    store.setMeta(PublicLimits.metaKey, jsonEncode(PublicLimits.current.toJson()));
    api.replies.add(() async => {'unexpected': true});
    await PublicLimits.refresh(api, store);
    expect(PublicLimits.current.postMaxPhotoBytes, 4 * mib);
    expect(jsonDecode(store.meta(PublicLimits.metaKey)!)['post']['maxPhotoBytes'], 4 * mib);
  });

  test('D5: offline → giữ cấu hình tốt gần nhất', () async {
    PublicLimits.current = PublicLimits.fromJson(limitsJson(photoBytes: 4 * mib));
    api.replies.add(() async => throw ApiException('Mất mạng', offline: true));
    await PublicLimits.refresh(api, store);
    expect(PublicLimits.current.postMaxPhotoBytes, 4 * mib);
  });

  test('D6: tải cấu hình treo / lỗi KHÔNG chặn đồng bộ dữ liệu chính', () async {
    store.setMeta('lastUserId', 'u1');
    final engine = SyncEngine(store, api);
    addTearDown(engine.dispose);
    final gate = Completer<Map<String, dynamic>>();
    api.replies.add(() => gate.future);
    await engine.sync(manual: false).timeout(const Duration(seconds: 5), onTimeout: () => fail('đồng bộ bị chặn bởi /limits'));
    expect(engine.state, SyncState.idle);
    expect(engine.lastError, isNull);
    gate.complete(limitsJson(photoBytes: 3 * mib));
    await Future<void>.delayed(Duration.zero);
  });

  group('theo thời gian (đồng hồ giả)', () {
    late DateTime now;
    setUp(() {
      now = DateTime(2026, 12, 23, 8);
      PublicLimits.clock = () => now;
    });

    test('D8: hết hạn cache 5 phút → tải lại đúng một lần; trước đó không tải lặp', () async {
      await PublicLimits.refresh(api, store);
      now = now.add(const Duration(minutes: 4, seconds: 59));
      await PublicLimits.refresh(api, store);
      expect(api.limitCalls, 1);
      now = now.add(const Duration(seconds: 1));
      api.replies.add(() async => limitsJson(photoBytes: 3 * mib));
      await Future.wait([PublicLimits.refresh(api, store), PublicLimits.refresh(api, store)]);
      expect(api.limitCalls, 2);
      expect(PublicLimits.current.postMaxPhotoBytes, 3 * mib);
    });

    test('D9: lần đầu lỗi, lần sau thành công trong CÙNG phiên (qua lượt đồng bộ) — nghỉ 30 s, không chặn đồng bộ', () async {
      store.setMeta('lastUserId', 'u1');
      final engine = SyncEngine(store, api)..now = () => now;
      addTearDown(engine.dispose);
      api.replies.add(() async => throw ApiException('Bận', status: 503));
      await engine.sync(manual: false);
      await Future<void>.delayed(Duration.zero);
      expect((api.limitCalls, engine.state), (1, SyncState.idle));
      now = now.add(const Duration(seconds: 29));
      await engine.sync(manual: false);
      expect(api.limitCalls, 1, reason: 'đang nghỉ sau lỗi');
      now = now.add(const Duration(seconds: 1));
      api.replies.add(() async => limitsJson(photoBytes: 3 * mib));
      await engine.sync(manual: false);
      await Future<void>.delayed(Duration.zero);
      expect(api.limitCalls, 2);
      expect(PublicLimits.current.postMaxPhotoBytes, 3 * mib);
      await engine.sync(manual: false);
      expect(api.limitCalls, 2, reason: 'thành công → cache 5 phút');
    });

    test('D10: đổi tài khoản giữa lúc tải → phản hồi của phiên cũ bị bỏ, phiên mới tải lại', () async {
      store.setMeta('lastUserId', 'u1');
      final engine = SyncEngine(store, api)..now = () => now;
      addTearDown(engine.dispose);
      final old = Completer<Map<String, dynamic>>();
      api.replies.add(() => old.future);
      final first = PublicLimits.refresh(api, store);
      engine.resetSession(); // Session gọi khi đăng nhập tài khoản khác / đăng xuất
      api.replies.add(() async => limitsJson(photoBytes: 4 * mib));
      await PublicLimits.refresh(api, store);
      expect(PublicLimits.current.postMaxPhotoBytes, 4 * mib);
      old.complete(limitsJson(photoBytes: 1 * mib));
      await first;
      expect(PublicLimits.current.postMaxPhotoBytes, 4 * mib, reason: 'phản hồi phiên cũ không ghi đè');
      expect(api.limitCalls, 2);
    });

    test('D11: phản hồi thiếu một trường → giữ số của bản tốt gần nhất cho trường đó (không về mặc định)', () async {
      PublicLimits.current = PublicLimits.fromJson(limitsJson(photoBytes: 4 * mib, messageChars: 2000));
      api.replies.add(
        () async => {
          'post': {'maxChars': 3000},
        },
      );
      await PublicLimits.refresh(api, store);
      expect(PublicLimits.current.postMaxChars, 3000);
      expect(PublicLimits.current.postMaxPhotoBytes, 4 * mib);
      expect(PublicLimits.current.messageMaxChars, 2000);
    });
  });

  group('màn hình đang mở', () {
    setUpAll(() => initializeDateFormatting('vi'));

    testWidgets('D7: soạn bài đang mở — máy chủ hạ trần ảnh 5 → 3 MiB: bộ đếm cập nhật + báo đỏ, bản nháp (chữ + ảnh) giữ nguyên', (t) async {
      widgetTest = true;
      services = Services.forTest(store);
      services.api.testAdapter = _Adapter();
      services.session.updateUser({'id': 'u1', 'displayName': 'Tôi'});
      final photo = await t.runAsync(() async {
        final id = store.addFile(Uint8List.fromList(List.filled(4 * mib, 1)), 'image/jpeg');
        await store.readUploadBytes(id);
        return id;
      });
      PostDrafts.save(store, 'u1', PostDraft(content: 'Bản nháp dài', photos: [photo!]));
      PublicLimits.current = PublicLimits.fromJson(limitsJson(photoBytes: 5 * mib));
      t.view.physicalSize = const Size(390 * 2, 900 * 2);
      t.view.devicePixelRatio = 2;
      addTearDown(t.view.reset);
      await t.pumpWidget(const ProviderScope(child: MaterialApp(home: ComposePostPage())));
      await t.pump(const Duration(milliseconds: 300));
      Text counter() => t.widget<Text>(find.byKey(const ValueKey('photoLimitCounter')));
      expect(counter().data, '1/10 ảnh · 4,0/5 MB');

      // Lần làm mới sau khi hết hạn cache: máy chủ trả trần mới 3 MiB.
      api.replies.add(() async => limitsJson(photoBytes: 3 * mib));
      await t.runAsync(() => PublicLimits.refresh(api, store));
      await t.pump();
      expect(counter().data, '1/10 ảnh · 4,0/3 MB', reason: 'màn hình đang mở cập nhật ngay');
      expect(counter().style!.color, Theme.of(t.element(find.byType(ComposePostPage))).colorScheme.error, reason: 'báo trường cần chỉnh');
      expect(find.text('Bản nháp dài'), findsOneWidget, reason: 'không mất chữ');
      expect(PostDrafts.load(store, 'u1')!.photos, [photo], reason: 'không xoá ảnh chờ chỉ vì hạn mức giảm');
      expect(store.isPendingUpload(photo), isTrue);
      await t.pumpWidget(const SizedBox());
      await t.pump(const Duration(seconds: 1));
    });
  });
}

/// HTTP giả cho ApiClient thật của Services (màn hình gọi danh sách bạn bè…): mọi request trả rỗng thành công, không mạng.
class _Adapter implements HttpClientAdapter {
  @override
  Future<ResponseBody> fetch(RequestOptions o, Stream<Uint8List>? requestStream, Future<void>? cancelFuture) async => ResponseBody.fromString(
    jsonEncode({'success': true, 'data': o.uri.path.endsWith('/friends') ? <dynamic>[] : null, 'error': null}),
    200,
    headers: {
      Headers.contentTypeHeader: ['application/json'],
    },
  );

  @override
  void close({bool force = false}) {}
}
