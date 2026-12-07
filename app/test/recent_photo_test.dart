// Gợi ý ảnh gần nhất khi thêm giao dịch (RP01–RP05) với nguồn ảnh giả — không cần PhotoKit / thiết bị thật.
// Phần chạy trên iOS thật (PhotoKit, quyền limited / add-only, iCloud, HEIC) cần kiểm trên máy — xem báo cáo.
import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hive_ce/hive.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'package:lht_money/core/theme.dart';
import 'package:lht_money/data/local_store.dart';
import 'package:lht_money/data/models.dart';
import 'package:lht_money/data/ocr.dart';
import 'package:lht_money/data/recent_photo.dart';
import 'package:lht_money/features/common.dart';
import 'package:lht_money/features/recent_photo_card.dart';
import 'package:lht_money/features/transactions.dart';
import 'package:lht_money/providers.dart';

class FakeSource implements RecentPhotoSource {
  bool inline = true;
  PhotoPermission perm = PhotoPermission.full;
  List<RecentPhotoMeta> items = [];
  Completer<List<RecentPhotoMeta>>? gate;
  Completer<String>? exportGate;
  Object? exportError;
  final paths = <String>[];
  int permCalls = 0, requestCalls = 0, latestCalls = 0, thumbCalls = 0, exportCalls = 0, limitedCalls = 0;

  @override
  bool get inlineSupported => inline;
  @override
  Future<PhotoPermission> permission() async {
    permCalls++;
    return perm;
  }

  @override
  Future<PhotoPermission> request() async {
    requestCalls++;
    return perm;
  }

  @override
  Future<List<RecentPhotoMeta>> latest({int limit = 12}) {
    latestCalls++;
    return gate?.future ?? Future.value(items);
  }

  @override
  Future<Uint8List?> thumbnail(String id, {int size = 180}) async {
    thumbCalls++;
    return null;
  }

  @override
  Future<String> exportForOcr(String id) async {
    exportCalls++;
    if (exportError != null) throw exportError!;
    if (exportGate != null) return exportGate!.future;
    return paths.removeAt(0);
  }

  @override
  Future<void> manageLimited() async => limitedCalls++;
}

void main() {
  final now = DateTime.now();
  RecentPhotoMeta m(String id, {int minsAgo = 1, bool shot = false, DateTime? at}) => RecentPhotoMeta(
    id: id,
    createdAt: at ?? now.subtract(Duration(minutes: minsAgo)),
    screenshot: shot,
  );

  group('Xếp hạng (thuần)', () {
    List<String> ids(List<RecentPhotoCandidate> l) => [for (final c in l) c.meta.id];

    test('RP-001/RP-002 ảnh chụp màn hình trong cửa sổ đứng đầu; không có thì ảnh thường mới nhất', () {
      expect(ids(RecentPhotoRanker.rank([m('p', minsAgo: 1), m('s', minsAgo: 5, shot: true)], now: now)), ['s', 'p']);
      final r = RecentPhotoRanker.rank([m('p1', minsAgo: 4), m('p2', minsAgo: 2)], now: now);
      expect(ids(r), ['p2', 'p1']);
      expect(r.first.label, 'Ảnh gần nhất');
      expect(RecentPhotoRanker.rank([m('s', shot: true)], now: now).first.label, 'Ảnh chụp màn hình');
    });

    test('RP-003 ảnh chụp màn hình ngoài 15 phút không được gợi ý', () {
      expect(ids(RecentPhotoRanker.rank([m('old', minsAgo: 16, shot: true), m('p', minsAgo: 3)], now: now)), ['p']);
      expect(RecentPhotoRanker.rank([m('old', minsAgo: 40, shot: true)], now: now), isEmpty);
    });

    test('RP-004 nhiều ảnh gần nhau: thứ tự ổn định (cùng thời điểm → theo id), tối đa 3, không trùng id', () {
      final t = now.subtract(const Duration(minutes: 2));
      final input = [m('c', at: t, shot: true), m('a', at: t, shot: true), m('b', at: t, shot: true), m('d', at: t, shot: true), m('a', at: t, shot: true)];
      expect(ids(RecentPhotoRanker.rank(input, now: now)), ['a', 'b', 'c']);
      expect(ids(RecentPhotoRanker.rank(input.reversed, now: now)), ['a', 'b', 'c']);
    });

    test('RP-006 thiếu thời điểm / thời điểm tương lai → bỏ; lệch đồng hồ nhỏ vẫn nhận', () {
      final r = RecentPhotoRanker.rank([
        const RecentPhotoMeta(id: 'none', screenshot: true),
        m('future', at: now.add(const Duration(hours: 3)), shot: true),
        m('skew', at: now.add(const Duration(seconds: 40))),
      ], now: now);
      expect(ids(r), ['skew']);
      expect(RecentPhotoRanker.ago(now.add(const Duration(seconds: 40)), now), 'vừa xong');
      expect(RecentPhotoRanker.ago(now.subtract(const Duration(minutes: 7)), now), '7 phút trước');
    });

    test('RP-029 ảnh đã dùng xếp sau (không bị loại)', () {
      final used = {RecentPhotoPrefs.hashId('s')};
      final r = RecentPhotoRanker.rank([m('s', shot: true), m('p', minsAgo: 3)], now: now, used: used);
      expect(ids(r), ['p', 's']);
      expect(r.last.used, isTrue);
    });

    test('Dữ liệu native lạ: thiếu id / sai kiểu → bỏ an toàn; quyền lạ → không đọc', () {
      expect(RecentPhotoMeta.fromMap({'created': 1}), isNull);
      expect(RecentPhotoMeta.fromMap('x'), isNull);
      final x = RecentPhotoMeta.fromMap({'id': 'a', 'created': 'abc', 'screenshot': 1})!;
      expect(x.createdAt, isNull);
      expect(x.screenshot, isFalse);
      expect(PhotoPermission.parse('addOnly').canRead, isFalse); // RP-013 add-only không phải quyền đọc
      expect(PhotoPermission.parse('restricted'), PhotoPermission.denied);
      expect(PhotoPermission.parse(null), PhotoPermission.unsupported);
      expect(PhotoPermission.parse('limited').canRead, isTrue);
    });
  });

  late LocalStore store;
  late Directory dir;
  late FakeSource src;
  setUpAll(() => initializeDateFormatting('vi'));
  setUp(() async {
    dir = await Directory.systemTemp.createTemp('lht_recent_photo');
    Hive.init(dir.path);
    for (final b in ['records', 'meta', 'file_meta', 'local_files', 'outbox']) {
      if (Hive.isBoxOpen(b)) await Hive.box<String>(b).clear();
    }
    if (Hive.isBoxOpen('dirty')) await Hive.box<int>('dirty').clear();
    store = LocalStore();
    await store.initForTest(filesDir: '${dir.path}/f');
    services = Services.forTest(store);
    store.put(E.appSettings, {'baseCurrencyCode': 'VND', 'financeMonthStartDay': 1});
    store.put(E.currencies, {'code': 'VND', 'name': 'VND', 'symbol': '₫', 'decimals': 0, 'isBase': true});
    store.put(E.accounts, {'name': 'Ví', 'type': 1, 'currencyCode': 'VND', 'openingBalance': 20000000});
    store.put(E.categories, {'name': 'Ăn uống', 'type': CatType.expense});
    store.setMeta('txAutoLocation', 'off');
    RecentPhotoPrefs.setEnabled(store, true);
    src = FakeSource();
    recentPhotoSource = src;
  });
  tearDown(() {
    OcrService.debugScan = null;
    debugPickPhotos = null;
    recentPhotoSource = ChannelRecentPhotoSource();
  });

  test('RP-015 mặc định TẮT; đã dùng lưu theo tài khoản, chỉ mã băm', () async {
    store.setMeta('recentPhotoSuggest', null); // máy chưa từng cài đặt
    expect(RecentPhotoPrefs.enabled(store), isFalse);
    RecentPhotoPrefs.markUsed(store, 'u1', 'ABC-123/L0/001');
    expect(RecentPhotoPrefs.used(store, 'u1'), {RecentPhotoPrefs.hashId('ABC-123/L0/001')});
    expect(RecentPhotoPrefs.used(store, 'u2'), isEmpty);
    expect(store.meta('recentPhotoUsed:u1'), isNot(contains('ABC-123')));
  });

  var fileNo = 0;
  Future<String> file(WidgetTester t) async {
    late String path;
    await t.runAsync(() async {
      path = '${dir.path}/shot_${fileNo++}.jpg';
      await File(path).writeAsBytes([0xFF, 0xD8, 0xFF, ...List.generate(400, (i) => (i * 13 + fileNo * 17) % 256)]);
    });
    return path;
  }

  OcrResult res(double? amount) =>
      OcrResult(bestAmount: amount, candidates: [?amount], rawText: 'x', kind: ReceiptKind.bankTransfer, direction: MoneyDirection.outflow);

  Widget wrap(Widget home, {Brightness b = Brightness.light, double textScale = 1}) => ProviderScope(
    child: MaterialApp(
      theme: buildTheme(b, AppColors.seeds.first),
      locale: const Locale('vi'),
      supportedLocales: const [Locale('vi')],
      localizationsDelegates: const [GlobalMaterialLocalizations.delegate, GlobalWidgetsLocalizations.delegate, GlobalCupertinoLocalizations.delegate],
      builder: (c, child) => MediaQuery(
        data: MediaQuery.of(c).copyWith(textScaler: TextScaler.linear(textScale)),
        child: child!,
      ),
      home: home,
    ),
  );

  Future<void> frames(WidgetTester t, [int n = 30]) async {
    for (var i = 0; i < n; i++) {
      await t.pump(const Duration(milliseconds: 16));
    }
  }

  Future<void> settle(WidgetTester t, [int n = 40]) async {
    for (var i = 0; i < n; i++) {
      await t.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 5)));
      await t.pump(const Duration(milliseconds: 16));
    }
  }

  Future<void> open(WidgetTester t, {double w = 400, Brightness b = Brightness.light, double textScale = 1}) async {
    t.view.physicalSize = Size(w * 3, 2400 * 3);
    t.view.devicePixelRatio = 3;
    addTearDown(t.view.reset);
    OcrService.debugScan ??= (_) async => null;
    await t.pumpWidget(
      wrap(
        const TransactionEditPage(type: TxType.expense),
        b: b,
        textScale: textScale,
      ),
    );
    await frames(t);
  }

  String amountField(WidgetTester t) => t.widget<TextField>(find.byType(TextField).first).controller!.text;

  testWidgets('RP-015 tắt gợi ý: không hỏi quyền, không truy vấn, không có thẻ', (t) async {
    await t.runAsync(() async => RecentPhotoPrefs.setEnabled(store, false)); // ghi Hive ngoài thời gian giả
    src.items = [m('s', shot: true)];
    await open(t);
    expect(src.permCalls + src.requestCalls + src.latestCalls, 0);
    expect(find.byType(RecentPhotoCard), findsNothing);
  });

  testWidgets('RP-005 không có ảnh phù hợp: thẻ ẩn, form giữ nguyên (Quét ảnh, nhập tay)', (t) async {
    src.items = [m('old', minsAgo: 30, shot: true)];
    await open(t);
    expect(src.latestCalls, 1);
    expect(src.requestCalls, 0); // không tự xin quyền
    expect(find.text('Dùng ảnh này'), findsNothing);
    expect(find.text('Quét ảnh'), findsOneWidget);
  });

  testWidgets('RP-001/RP-024/RP-025 thẻ hiện ảnh chụp màn hình; OCR chỉ chạy khi bấm Dùng ảnh này và điền số tiền', (t) async {
    src.items = [m('p', minsAgo: 1), m('s', minsAgo: 3, shot: true)];
    var scans = 0;
    OcrService.debugScan = (_) async {
      scans++;
      return res(939160);
    };
    src.paths.add(await file(t));
    await open(t);
    expect(find.text('Ảnh chụp màn hình'), findsOneWidget);
    expect(find.text('Dùng ảnh này'), findsOneWidget);
    expect(find.text('Chọn ảnh khác'), findsOneWidget);
    expect(src.exportCalls, 0);
    expect(scans, 0);
    await t.tap(find.text('Dùng ảnh này'));
    await settle(t);
    await frames(t);
    expect(src.exportCalls, 1);
    expect(scans, 1);
    expect(amountField(t), '939.160');
    expect(find.text('Đang dùng ảnh gần nhất'), findsOneWidget);
    expect(find.text('Dùng ảnh này'), findsNothing);
  });

  testWidgets('RP-031 bấm đúp Dùng ảnh này → lấy ảnh / quét đúng một lần', (t) async {
    src.items = [m('s', shot: true)];
    src.exportGate = Completer<String>();
    var scans = 0;
    OcrService.debugScan = (_) async {
      scans++;
      return res(50000);
    };
    final p = await file(t);
    await open(t);
    await t.tap(find.text('Dùng ảnh này'));
    await t.pump();
    expect(find.text('Đang lấy ảnh…'), findsOneWidget);
    await t.tap(find.text('Đang lấy ảnh…'), warnIfMissed: false);
    src.exportGate!.complete(p);
    await settle(t);
    await frames(t);
    expect(src.exportCalls, 1);
    expect(scans, 1);
  });

  testWidgets('RP-028 dùng ảnh rồi huỷ: không lưu ảnh vào máy / hàng đợi tải lên, không có giao dịch', (t) async {
    src.items = [m('s', shot: true)];
    OcrService.debugScan = (_) async => res(90000);
    src.paths.add(await file(t));
    await open(t);
    await t.tap(find.text('Dùng ảnh này'));
    await settle(t);
    await frames(t);
    expect(amountField(t), '90.000');
    expect(store.pendingUploads(), isEmpty);
    expect(store.localFileCount, 0);
    await t.pumpWidget(const SizedBox()); // đóng màn
    await frames(t, 5);
    expect(store.all(E.transactions), isEmpty);
    expect(store.pendingUploads(), isEmpty);
    expect(RecentPhotoPrefs.used(store, null), isEmpty);
  });

  testWidgets('RP-029 lưu thành công: đính kèm ảnh đúng một lần, đánh dấu đã dùng → lần sau xếp sau', (t) async {
    src.items = [m('s', shot: true)];
    OcrService.debugScan = (_) async => res(90000);
    src.paths.add(await file(t));
    await open(t);
    await t.tap(find.text('Dùng ảnh này'));
    await settle(t);
    await frames(t);
    await t.tap(find.text('Ăn uống').first);
    await frames(t);
    await t.runAsync(() async {
      await t.tap(find.textContaining('Lưu khoản chi'));
      await t.tap(find.textContaining('Lưu khoản chi'), warnIfMissed: false);
      await Future<void>.delayed(const Duration(milliseconds: 50));
    });
    await settle(t, 60);
    final txns = store.all(E.transactions).map(Txn.new).toList();
    expect(txns, hasLength(1));
    expect(txns.single.amount, 90000);
    expect(store.all(E.attachments).where((a) => a['ownerId'] == txns.single.id), hasLength(1));
    expect(RecentPhotoPrefs.used(store, null), {RecentPhotoPrefs.hashId('s')});
  });

  testWidgets('RP-027 OCR lỗi: số tiền tự nhập giữ nguyên, lưu không đánh dấu ảnh đã dùng', (t) async {
    src.items = [m('s', shot: true)];
    OcrService.debugScan = (_) async => throw Exception('ocr');
    src.paths.add(await file(t));
    await open(t);
    await t.enterText(find.byType(TextField).first, '45000');
    await frames(t, 5);
    await t.tap(find.text('Dùng ảnh này'));
    await settle(t);
    await frames(t);
    expect(amountField(t), '45.000');
    await t.tap(find.text('Ăn uống').first);
    await frames(t);
    await t.runAsync(() async {
      await t.tap(find.textContaining('Lưu khoản chi'));
      await Future<void>.delayed(const Duration(milliseconds: 50));
    });
    await settle(t, 60);
    expect(store.all(E.transactions), hasLength(1));
    expect(RecentPhotoPrefs.used(store, null), isEmpty);
  });

  testWidgets('RP-021 ảnh đã bị xoá trước lúc chọn: báo lỗi, thẻ làm mới, vẫn chọn được ảnh khác', (t) async {
    src.items = [m('s', shot: true)];
    src.exportError = const RecentPhotoError('gone');
    await open(t);
    src.items = []; // ảnh đã bị xoá khỏi thư viện (lần truy vấn sau không còn)
    await t.tap(find.text('Dùng ảnh này'));
    await frames(t, 40);
    expect(find.text('Ảnh không còn trong thư viện — chọn ảnh khác'), findsOneWidget);
    expect(src.latestCalls, 2);
    expect(find.text('Dùng ảnh này'), findsNothing);
    expect(find.text('Quét ảnh'), findsOneWidget);
  });

  testWidgets('RP-009 đóng màn trong lúc truy vấn: không setState sau dispose, không lỗi', (t) async {
    src.gate = Completer();
    await open(t);
    expect(src.latestCalls, 1);
    await t.pumpWidget(const SizedBox());
    src.gate!.complete([m('s', shot: true)]);
    await frames(t, 10);
    expect(t.takeException(), isNull);
    expect(src.thumbCalls, 0);
  });

  testWidgets('RP-007 lưu và thêm tiếp: thẻ truy vấn lại (ảnh mới chụp sau đó được gợi ý)', (t) async {
    src.items = [];
    await open(t);
    expect(src.latestCalls, 1);
    src.items = [m('new', shot: true)];
    await t.enterText(find.byType(TextField).first, '10000');
    await t.tap(find.text('Ăn uống').first);
    await frames(t);
    await t.runAsync(() async {
      await t.tap(find.text('Lưu và thêm tiếp'));
      await Future<void>.delayed(const Duration(milliseconds: 50));
    });
    await frames(t, 40);
    expect(src.latestCalls, 2);
    expect(find.text('Ảnh chụp màn hình'), findsOneWidget);
  });

  Widget card({String? uid = 'a', VoidCallback? onPickOther, VoidCallback? onPickGallery}) => wrap(
    Scaffold(
      body: RecentPhotoCard(
        userId: uid,
        used: const {},
        source: src,
        startDelay: Duration.zero,
        onUse: (p, c) async {},
        onPickOther: onPickOther ?? () {},
        onPickGallery: onPickGallery ?? () {},
        onDismiss: () {},
      ),
    ),
  );

  testWidgets('RP-008 resume khi đang mở: giữ ảnh người dùng đã chọn dù có ảnh mới hơn', (t) async {
    src.items = [m('s1', minsAgo: 2, shot: true), m('s2', minsAgo: 4, shot: true)];
    await t.pumpWidget(card());
    await frames(t);
    final thumbs = find.descendant(of: find.byType(Wrap).first, matching: find.byType(GestureDetector));
    expect(thumbs, findsNWidgets(2));
    await t.tap(thumbs.at(1));
    await frames(t, 5);
    expect(find.textContaining('4 phút trước'), findsOneWidget);
    src.items = [m('s0', minsAgo: 0, shot: true), ...src.items];
    t.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await frames(t);
    expect(src.latestCalls, 2);
    expect(find.textContaining('4 phút trước'), findsOneWidget); // vẫn là s2
  });

  testWidgets('RP-018 thu hồi quyền khi resume: ẩn thẻ, không giữ ảnh cũ', (t) async {
    src.items = [m('s', shot: true)];
    await t.pumpWidget(card());
    await frames(t);
    expect(find.text('Dùng ảnh này'), findsOneWidget);
    src.perm = PhotoPermission.denied;
    t.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await frames(t);
    expect(find.text('Dùng ảnh này'), findsNothing);
    expect(src.requestCalls, 0);
  });

  testWidgets('RP-010 đổi tài khoản trong lúc truy vấn: ảnh của phiên trước biến mất ngay', (t) async {
    src.items = [m('s', shot: true)];
    await t.pumpWidget(card(uid: 'a'));
    await frames(t);
    expect(find.text('Ảnh chụp màn hình'), findsOneWidget);
    src.gate = Completer();
    await t.pumpWidget(card(uid: 'b'));
    await frames(t);
    expect(find.text('Ảnh chụp màn hình'), findsNothing);
    src.gate!.complete([]);
    await frames(t);
    expect(find.text('Dùng ảnh này'), findsNothing);
  });

  testWidgets('RP-012 iOS quyền giới hạn, chưa thấy ảnh mới: cho Cấp thêm ảnh / Chọn ảnh', (t) async {
    src.perm = PhotoPermission.limited;
    src.items = [];
    var picked = 0;
    await t.pumpWidget(card(onPickOther: () => picked++));
    await frames(t);
    expect(find.text('LinTin chỉ thấy những ảnh bạn đã cấp'), findsOneWidget);
    await t.tap(find.text('Cấp thêm ảnh'));
    await frames(t);
    expect(src.limitedCalls, 1);
    expect(src.latestCalls, 2);
    await t.tap(find.text('Chọn ảnh'));
    expect(picked, 1);
  });

  testWidgets('RP-014 bị từ chối: không có thẻ, không hỏi lại', (t) async {
    src.perm = PhotoPermission.denied;
    src.items = [m('s', shot: true)];
    await t.pumpWidget(card());
    await frames(t);
    expect(find.text('Dùng ảnh này'), findsNothing);
    expect(src.latestCalls, 0);
    expect(src.requestCalls, 0);
  });

  testWidgets('RP-017 Android (không đọc thư viện): thẻ gọn mở trình chọn ảnh hệ thống, không truy vấn', (t) async {
    src.inline = false;
    var gallery = 0;
    await t.pumpWidget(card(onPickGallery: () => gallery++));
    await frames(t);
    expect(src.permCalls + src.latestCalls, 0);
    await t.tap(find.text('Chọn ảnh gần đây'));
    expect(gallery, 1);
  });

  for (final (w, b, s) in [(320.0, Brightness.light, 1.3), (320.0, Brightness.dark, 1.3), (360.0, Brightness.dark, 1.0)]) {
    testWidgets('RP-032/RP-033 ${w.toInt()}dp ${b.name} chữ ${s}x: thẻ không tràn, nút Lưu còn thấy', (t) async {
      src.items = [m('a', shot: true), m('b', minsAgo: 2), m('c', minsAgo: 3)];
      await open(t, w: w, b: b, textScale: s);
      expect(t.takeException(), isNull);
      expect(find.text('Dùng ảnh này'), findsOneWidget);
      expect(find.textContaining('Lưu khoản chi'), findsOneWidget);
    });
  }
}
