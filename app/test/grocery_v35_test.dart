// V3.5 — kịch bản nghiệm thu Đi chợ: dự phòng 10% (150k→200k ⇒ giới hạn 135k→180k, giỏ cũ không lưu được),
// ba giỏ ở giới hạn 135k (đủ 118k còn 17k · thiếu 96k chỉ tạm tính · đủ 148k vượt 13k), đổi + khoá sản phẩm,
// cùng tên khác SKU (ảnh theo đúng mặt hàng), nguồn tắt ảnh → minh họa, ảnh lỗi → minh họa, nhập giá thật không tự đánh dấu,
// quản trị ảnh (xem trước, duyệt). Bố cục kế hoạch 320/390/430 dp × chữ 100%/200% × sáng/tối/Midnight.
// Máy chủ giả qua HttpClientAdapter — không gọi mạng thật.
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hive_ce/hive.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'package:lht_money/core/theme.dart';
import 'package:lht_money/data/grocery.dart';
import 'package:lht_money/data/home_style.dart';
import 'package:lht_money/data/local_store.dart';
import 'package:lht_money/features/grocery.dart';
import 'package:lht_money/features/grocery_admin_images.dart';
import 'package:lht_money/features/grocery_art.dart';
import 'package:lht_money/providers.dart';

const _img = '/api/v1/grocery/images/0a0a0a0a0a0a0a0a0a0a0a0a0a0a0a0a/1.webp';
const _png1 = 'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mNk+M9QDwADhgGAWjR9awAAAABJRU5ErkJggg==';

Map<String, dynamic> _pick(String id, String name, int price, {int packs = 1, double qty = 10, String unit = 'piece', String? img}) => {
  'offerId': 'o-$id',
  'listingId': id,
  'listingName': name,
  'packs': packs,
  'packQuantity': qty,
  'unit': unit,
  'unitPriceVnd': price,
  'costVnd': price * packs,
  'url': null,
  'imageUrl': ?img,
};

Map<String, dynamic> _line(
  String key,
  String name,
  Map<String, dynamic>? pick, {
  List<Map<String, dynamic>> alts = const [],
  String unit = 'piece',
  double need = 10,
}) => {
  'productKey': key,
  'name': name,
  'need': need,
  'unit': unit,
  'required': true,
  'status': pick == null ? 'missing' : 'ok',
  'picks': [?pick],
  'costVnd': pick?['costVnd'] ?? 0,
  'leftover': 0,
  'reference': false,
  'notes': <String>[],
  'alternatives': alts,
};

/// Giỏ một cửa hàng; còn lại = ngân sách − dự phòng − tổng (như máy chủ).
Map<String, dynamic> _store(String name, List<Map<String, dynamic>> lines, int budget, int reserve) {
  final total = lines.fold<int>(0, (s, l) => s + (l['costVnd'] as int));
  final missing = lines.where((l) => l['status'] == 'missing').length;
  final remaining = budget - reserve - total;
  return {
    'basket': {
      'store': {
        'storeId': 's-$name',
        'storeName': name,
        'sourceKey': 'cho-a',
        'sourceName': 'Chợ mẫu A',
        'channel': 'online',
        'branchVerified': true,
        'region': 'HCM',
      },
      'lines': lines,
      'certainTotalVnd': total,
      'estimateTotalVnd': total,
      'reserveVnd': reserve,
      'remainingVnd': remaining,
      'covered': lines.length - missing,
      'requiredMissing': missing,
      'optionalMissing': 0,
      'complete': missing == 0,
      'withinBudget': remaining >= 0,
      'isReference': false,
      'referenceReasons': <String>[],
      'oldestPriceAt': DateTime.now().toUtc().subtract(const Duration(hours: 2)).toIso8601String(),
      'sources': ['cho-a'],
    },
    'maxMealsAffordable': missing == 0 ? 1 : 0,
  };
}

/// Ba giỏ ở giới hạn 135k: A đủ 118k (ảnh thật), B thiếu rau — đã biết 96k, C đủ 148k — cùng tên trứng nhưng SKU khác, không ảnh.
List<Map<String, dynamic>> _three(int budget, int reserve) => [
  _store(
    'Cửa hàng A',
    [
      _line(
        'egg',
        'Trứng gà',
        _pick('l-egg-A', 'Trứng gà hộp 10 quả', 39000, img: _img),
        alts: [_pick('l-egg-A6', 'Trứng gà hộp 6 quả', 24000, packs: 2, qty: 6)],
      ),
      _line('leafy', 'Rau lá', _pick('l-leafy-A', 'Cải ngọt bó 500g', 79000, qty: 500, unit: 'g'), unit: 'g', need: 400),
    ],
    budget,
    reserve,
  ),
  _store(
    'Cửa hàng B',
    [_line('egg', 'Trứng gà', _pick('l-egg-B', 'Trứng gà hộp 10 quả', 96000)), _line('leafy', 'Rau lá', null, unit: 'g', need: 400)],
    budget,
    reserve,
  ),
  _store(
    'Cửa hàng C',
    [
      _line('egg', 'Trứng gà', _pick('l-egg-C', 'Trứng gà hộp 10 quả', 41000)),
      _line('leafy', 'Rau lá', _pick('l-leafy-C', 'Cải ngọt bó 500g', 107000, qty: 500, unit: 'g'), unit: 'g', need: 400),
    ],
    budget,
    reserve,
  ),
];

Map<String, dynamic> _plan({int revision = 1}) => {
  'id': 'p1',
  'name': 'Đi chợ Cửa hàng A',
  'budgetVnd': 150000,
  'reservePercent': 10,
  'storeId': 's-A',
  'storeName': 'Cửa hàng A',
  'status': 'planned',
  'transactionId': null,
  'revision': revision,
  'priceSnapshotAt': '2026-12-13T01:00:00Z',
  'createdAt': '2026-12-13T03:00:00Z',
  'plannedVnd': 118000,
  'spentVnd': 0,
  'boughtPlannedVnd': 0,
  'overBudget': false,
  'items': [
    {
      'id': 'i1',
      'productKey': 'egg',
      'name': 'Trứng gà hộp 10 quả',
      'packs': 1,
      'packLabel': '1× 10 quả/cái',
      'unitPriceVnd': 39000,
      'estimatedVnd': 39000,
      'actualVnd': null,
      'isBought': false,
      'isEstimate': false,
      'sortOrder': 0,
      'imageUrl': _img,
    },
    {
      'id': 'i2',
      'productKey': 'leafy',
      'name': 'Cải ngọt bó 500g',
      'packs': 1,
      'packLabel': '1× 500 g',
      'unitPriceVnd': 79000,
      'estimatedVnd': 79000,
      'actualVnd': null,
      'isBought': false,
      'isEstimate': false,
      'sortOrder': 1,
    },
  ],
  'input': null,
  'result': null,
};

class _Api implements HttpClientAdapter {
  final requests = <(String, String, Map<String, dynamic>?)>[];
  Map<String, dynamic> plan = _plan();
  Map<String, dynamic> image = {
    'listingId': 'l-egg-A',
    'listingName': 'Trứng gà hộp 10 quả',
    'sku': 'SKU-10',
    'variant': '',
    'productKey': 'egg',
    'imageId': 'img-1',
    'status': 'pending',
    'origin': 'crawl',
    'version': 1,
    'sizeBytes': 2048,
    'width': 192,
    'height': 160,
    'errorCode': null,
    'sourceHost': 'cdn.example.vn',
    'fetchedAt': '2026-12-13T03:00:00Z',
    'reviewedAt': null,
  };

  static const config = {
    'products': [
      {'key': 'egg', 'name': 'Trứng gà', 'group': 'egg', 'baseUnit': 'piece'},
      {'key': 'leafy', 'name': 'Rau lá', 'group': 'veg', 'baseUnit': 'g'},
    ],
    'templates': [
      {
        'key': 'com-nha',
        'name': 'Bữa cơm nhà đơn giản',
        'note': 'Mẫu thử',
        'items': [
          {'productKey': 'egg', 'perPersonMeal': 5, 'unit': 'piece', 'optional': false},
          {'productKey': 'leafy', 'perPersonMeal': 200, 'unit': 'g', 'optional': false},
        ],
        'assumedPantry': <String>[],
      },
    ],
    'defaultReservePercent': 10,
    'staleHours': 24,
    'regions': ['HCM'],
  };

  static const stores = [
    {
      'id': 's-A',
      'code': 'a',
      'name': 'Cửa hàng A',
      'region': 'HCM',
      'channel': 'online',
      'branchVerified': true,
      'sourceKey': 'cho-a',
      'sourceName': 'Chợ mẫu A',
      'offerCount': 7,
      'latestAt': '2026-12-13T01:00:00Z',
    },
  ];

  ResponseBody _ok(Object? data) => ResponseBody.fromString(
    jsonEncode({'success': true, 'data': data, 'error': null}),
    200,
    headers: {
      Headers.contentTypeHeader: ['application/json'],
    },
  );

  @override
  Future<ResponseBody> fetch(RequestOptions o, Stream<Uint8List>? requestStream, Future<void>? cancelFuture) async {
    final path = o.uri.path.replaceFirst('/api/v1', '');
    final body = o.data is String ? jsonDecode(o.data as String) as Map<String, dynamic> : (o.data is Map ? Map<String, dynamic>.from(o.data as Map) : null);
    requests.add((o.method, path, body));
    switch ((o.method, path)) {
      case ('GET', '/grocery/config'):
        return _ok(config);
      case ('GET', '/grocery/stores'):
        return _ok(stores);
      case ('GET', '/grocery/plans'):
        return _ok([plan]);
      case ('GET', '/grocery/plans/p1'):
        return _ok(plan);
      case ('POST', '/grocery/suggestions'):
        final budget = body!['budgetVnd'] as int;
        final pct = body['reservePercent'] as int;
        final reserve = (budget * pct + 99) ~/ 100;
        return _ok({
          'budgetVnd': budget,
          'reservePercent': pct,
          'reserveVnd': reserve,
          'people': 2,
          'meals': 1,
          'templateKey': 'com-nha',
          'templateNote': 'Mẫu thử',
          'needs': <Object>[],
          'pantry': <String>[],
          'stores': _three(budget, reserve),
          'minShortfallVnd': null,
          'verdict': 'ok',
          'computedAt': '2026-12-13T03:00:00Z',
          'includesHidden': false,
        });
      case ('PATCH', '/grocery/plans/p1'):
        plan = {...plan, 'revision': (plan['revision'] as int) + 1};
        return _ok(plan);
      case ('GET', '/admin/grocery/sources/src-1/images'):
        return _ok({
          'sourceId': 'src-1',
          'imagesCollect': true,
          'imagesDisplay': false,
          'priceDisplay': true,
          'imageField': 'jsonld',
          'counts': {image['status']: 1},
          'items': [image],
        });
      case ('GET', '/admin/grocery/images/img-1/preview'):
        return _ok({
          'imageId': 'img-1',
          'version': 1,
          'contentType': 'image/webp',
          'dataBase64': _png1,
          'width': 192,
          'height': 160,
          'sizeBytes': 2048,
          'status': image['status'],
        });
      case ('POST', '/admin/grocery/images/img-1/review'):
        image = {...image, 'status': body!['action'] == 'approve' ? 'approved' : 'hidden'};
        return _ok(image);
    }
    throw DioException(requestOptions: o, type: DioExceptionType.connectionError);
  }

  @override
  void close({bool force = false}) {}
}

void main() {
  late _Api api;
  late LocalStore store;

  setUpAll(() async {
    await initializeDateFormatting('vi');
    final dir = await Directory.systemTemp.createTemp('lht_grocery35');
    Hive.init(dir.path);
  });

  setUp(() async {
    store = LocalStore();
    await store.initForTest();
    services = Services.forTest(store);
    services.api.saveTokens({
      'accessToken': 'a',
      'refreshToken': 'r',
      'user': {'id': 'me', 'displayName': 'Tôi'},
    });
    services.session.updateUser({'id': 'me', 'displayName': 'Tôi'});
    api = _Api();
    services.api.testAdapter = api;
  });

  Widget app(Widget child, {double width = 390, double scale = 1, Brightness brightness = Brightness.light, HomeStyle? style}) => ProviderScope(
    child: MaterialApp(
      theme: buildTheme(brightness, AppColors.seeds.first, style: style ?? HomeStyle.defaults),
      home: Builder(
        builder: (c) => MediaQuery(
          data: MediaQuery.of(c).copyWith(textScaler: TextScaler.linear(scale), size: Size(width, 900)),
          child: Align(
            alignment: Alignment.topLeft,
            child: SizedBox(width: width, height: 900, child: child),
          ),
        ),
      ),
    ),
  );

  Future<void> settle(WidgetTester t, [int n = 20]) async {
    for (var i = 0; i < n; i++) {
      await t.pump(const Duration(milliseconds: 30));
    }
  }

  Finder rich(String s) => find.textContaining(s, findRichText: true);
  Finder scroller() => find.byType(Scrollable).first;
  List<Map<String, dynamic>> suggestBodies() => [
    for (final r in api.requests)
      if (r.$2 == '/grocery/suggestions') r.$3!,
  ];

  /// Đưa phần tử lên giữa màn (tránh thanh "Gợi ý" ghim đáy che mất) rồi bấm.
  Future<void> tapIn(WidgetTester t, Finder f) async {
    await t.scrollUntilVisible(f, 200, scrollable: scroller());
    await Scrollable.ensureVisible(t.element(f), alignment: 0.4);
    await settle(t, 5);
    await t.tap(f);
    await settle(t, 20);
  }

  Future<void> suggestAt(WidgetTester t, String budget) async {
    await t.enterText(find.byType(TextField).first, budget);
    await settle(t, 5);
    await t.tap(find.text('Gợi ý'));
    await settle(t, 30);
  }

  group('V3.5 kịch bản ngân sách', () {
    testWidgets('S1 150k→200k, dự phòng 10% ⇒ giới hạn 135k→180k; đổi ngân sách làm giỏ cũ mất hiệu lực, không lưu được', (t) async {
      await t.pumpWidget(app(const GroceryPage()));
      await settle(t);
      await t.enterText(find.byType(TextField).first, '150000');
      await settle(t, 10);
      expect(rich('Có thể chi 135.000 đ'), findsOneWidget);
      expect(rich('Để dành 15.000 đ'), findsOneWidget);
      await t.tap(find.text('Gợi ý'));
      await settle(t, 30);
      expect(suggestBodies().last['budgetVnd'], 150000);
      expect(suggestBodies().last['reservePercent'], 10);
      await t.scrollUntilVisible(find.textContaining('Giới hạn chi 135.000 đ'), 200, scrollable: scroller());
      expect(find.textContaining('(để dành 15.000 đ)'), findsOneWidget);
      expect(find.text('Lưu kế hoạch'), findsOneWidget); // giỏ A mở sẵn

      // Đổi ngân sách: giới hạn mới hiện ngay, giỏ 150k biến mất → không có nút lưu kết quả cũ
      await t.drag(scroller(), const Offset(0, 3000));
      await settle(t, 10);
      await t.enterText(find.byType(TextField).first, '200000');
      await settle(t, 10);
      expect(rich('Có thể chi 180.000 đ'), findsOneWidget);
      expect(rich('Để dành 20.000 đ'), findsOneWidget);
      expect(find.textContaining('Giới hạn chi 135.000 đ'), findsNothing);
      expect(find.text('Lưu kế hoạch'), findsNothing);
      expect(api.requests.where((r) => r.$1 == 'POST' && r.$2 == '/grocery/plans'), isEmpty);

      await t.tap(find.text('Gợi ý'));
      await settle(t, 30);
      expect(suggestBodies().last['budgetVnd'], 200000);
      await t.scrollUntilVisible(find.textContaining('Giới hạn chi 180.000 đ'), 200, scrollable: scroller());
      expect(t.takeException(), isNull);
    });

    testWidgets('S2 giới hạn 135k: đủ 118k còn 17k · thiếu 96k chỉ tạm tính · đủ 148k vượt 13k', (t) async {
      await t.pumpWidget(app(const GroceryPage()));
      await settle(t);
      await suggestAt(t, '150000');
      await t.scrollUntilVisible(find.text('Cửa hàng A'), 200, scrollable: scroller());
      expect(rich('118.000 đ · còn 17.000 đ'), findsOneWidget);
      expect(find.text('Rẻ nhất'), findsWidgets); // A rẻ nhất trong 2 giỏ đủ món

      await t.scrollUntilVisible(find.text('Cửa hàng B'), 200, scrollable: scroller());
      expect(rich('Tổng đã biết 96.000 đ'), findsOneWidget);
      expect(rich('còn 39.000 đ'), findsNothing); // giỏ thiếu món không báo "còn" như tiền dư thật
      expect(find.text('Thiếu 1 món'), findsOneWidget);
      await tapIn(t, find.text('Cửa hàng B'));
      await t.scrollUntilVisible(find.textContaining('Còn tạm tính 39.000 đ'), 200, scrollable: scroller());
      expect(find.textContaining('chưa phải tiền dư thật'), findsOneWidget);
      expect(find.textContaining('Thiếu giá: Rau lá'), findsOneWidget);

      await t.scrollUntilVisible(find.text('Cửa hàng C'), 200, scrollable: scroller());
      expect(rich('148.000 đ · vượt 13.000 đ'), findsOneWidget);
      expect(t.takeException(), isNull);
    });
  });

  group('V3.5 đổi / khoá, ảnh theo mặt hàng', () {
    testWidgets('S3 đổi sản phẩm: bảng có chênh lệch, chọn → khoá đúng listing và tính lại; bỏ khoá → gửi lại không khoá', (t) async {
      await t.pumpWidget(app(const GroceryPage()));
      await settle(t);
      await suggestAt(t, '150000');
      await tapIn(t, find.byTooltip('Tuỳ chọn món').first);
      await t.tap(find.text('Đổi sản phẩm khác'));
      await settle(t, 20);
      expect(find.text('Đổi Trứng gà'), findsOneWidget);
      expect(find.text('+9.000 đ'), findsOneWidget); // 2× 24.000 − 39.000
      await t.tap(find.text('2× Trứng gà hộp 6 quả'));
      await settle(t, 30);
      expect(suggestBodies().last['locked'], {'egg': 'l-egg-A6'});
      expect(find.byIcon(Icons.lock_rounded), findsWidgets);

      await tapIn(t, find.byTooltip('Tuỳ chọn món').first);
      await t.tap(find.text('Bỏ khoá'));
      await settle(t, 30);
      expect(suggestBodies().last['locked'], isEmpty);
      expect(t.takeException(), isNull);
    });

    testWidgets('S4 cùng tên khác SKU: ảnh chỉ gắn mặt hàng có ảnh; nguồn tắt ảnh → minh họa; ảnh lỗi → minh họa, không lỗi', (t) async {
      await t.pumpWidget(app(const GroceryPage()));
      await settle(t);
      await suggestAt(t, '150000');
      await tapIn(t, find.text('Cửa hàng C'));
      final thumbs = t.widgetList<GroceryThumb>(find.byType(GroceryThumb, skipOffstage: false)).toList();
      final withImg = thumbs.where((g) => g.imageUrl != null).toList();
      // A: trứng l-egg-A có ảnh (URL đầy đủ theo máy chủ); C: cùng tên "Trứng gà hộp 10 quả" nhưng SKU khác → không mượn ảnh của A
      expect(withImg, hasLength(1));
      expect(withImg.single.imageUrl, '${services.api.baseUrl}$_img');
      expect(thumbs.where((g) => g.label == 'Trứng gà' && g.imageUrl == null), isNotEmpty);
      // Ảnh không tải được (môi trường test trả 400) → vẫn là ô minh họa, không ném lỗi
      await t.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 200)));
      await settle(t, 5);
      expect(t.takeException(), isNull);
      expect(find.bySemanticsLabel(RegExp('^Ảnh sản phẩm')), findsWidgets);
      expect(find.bySemanticsLabel(RegExp('^Hình minh họa')), findsWidgets);
    });

    test('S5 imageUrl: đường dẫn tương đối ghép gốc API, tuyệt đối giữ nguyên, rỗng → minh họa', () {
      groceryImageBase = () => 'https://lt.example.vn/';
      expect(groceryImageUrl(_img), 'https://lt.example.vn$_img');
      expect(groceryImageUrl('https://cdn.x/a.webp'), 'https://cdn.x/a.webp');
      expect(groceryImageUrl(''), isNull);
      expect(groceryImageUrl(null), isNull);
      final p = PackPick(_pick('l-1', 'A', 1000)); // máy chủ cũ / nguồn tắt ảnh: không có trường imageUrl
      expect(p.imageUrl, isNull);
    });
  });

  group('V3.5 kế hoạch', () {
    testWidgets('S6 bấm giá → hộp nhập giá thật, chưa đánh dấu đã mua; Lưu → gửi giá + revision', (t) async {
      await t.pumpWidget(app(const GroceryPlanPage(id: 'p1')));
      await settle(t);
      await t.tap(find.widgetWithText(TextButton, '39.000 đ').first);
      await settle(t, 15);
      expect(find.text('Giá thật đã trả'), findsOneWidget);
      expect(api.requests.where((r) => r.$1 == 'PATCH'), isEmpty); // bấm giá KHÔNG tự đánh dấu
      await t.enterText(find.descendant(of: find.byType(AlertDialog), matching: find.byType(TextField)), '41000');
      await t.tap(find.text('Lưu'));
      await settle(t, 15);
      final patch = api.requests.lastWhere((r) => r.$1 == 'PATCH').$3!;
      expect(patch['revision'], 1);
      expect((patch['items'] as List).single, {'id': 'i1', 'actualVnd': 41000, 'isBought': true});
      expect(t.takeException(), isNull);
    });

    for (final w in [320.0, 390.0, 430.0]) {
      for (final s in [1.0, 2.0]) {
        for (final (name, b, style) in [
          ('sáng', Brightness.light, null),
          ('tối', Brightness.dark, null),
          ('Midnight', Brightness.dark, const HomeStyle(preset: HomeStyle.midnight)),
        ]) {
          testWidgets('S7 kế hoạch ${w.toInt()}dp × chữ $s × $name: không tràn, có ảnh + minh họa', (t) async {
            t.view.physicalSize = Size(w * 3, 900 * 3);
            t.view.devicePixelRatio = 3;
            addTearDown(t.view.reset);
            await t.pumpWidget(
              app(
                const GroceryPlanPage(id: 'p1'),
                width: w,
                scale: s,
                brightness: b,
                style: style,
              ),
            );
            await settle(t);
            expect(t.takeException(), isNull);
            expect(find.textContaining('Đã mua 0/2'), findsOneWidget);
            await t.scrollUntilVisible(find.text('Cải ngọt bó 500g'), 200, scrollable: scroller());
            await t.drag(scroller(), const Offset(0, -3000));
            await settle(t, 5);
            expect(t.takeException(), isNull);
          });
        }
      }
    }
  });

  group('V3.5 quản trị ảnh', () {
    for (final (name, b, style) in [('sáng', Brightness.light, null), ('Midnight', Brightness.dark, const HomeStyle(preset: HomeStyle.midnight))]) {
      testWidgets('S8 $name: danh sách → xem trước base64 → Duyệt gửi đúng lệnh', (t) async {
        await t.pumpWidget(
          app(
            GroceryImagesAdminPage(api: GroceryAdminApi(services.api), source: const {'id': 'src-1', 'name': 'Chợ mẫu A', 'latest': null}),
            width: 320,
            brightness: b,
            style: style,
          ),
        );
        await settle(t);
        expect(find.text('jsonld'), findsOneWidget);
        expect(find.text('Chờ duyệt 1'), findsOneWidget);
        await t.scrollUntilVisible(find.text('Trứng gà hộp 10 quả'), 200, scrollable: scroller());
        await settle(t, 5);
        expect(find.text('Chờ duyệt'), findsOneWidget);
        await t.tap(find.text('Trứng gà hộp 10 quả'));
        await settle(t, 20);
        expect(api.requests.any((r) => r.$2 == '/admin/grocery/images/img-1/preview'), isTrue);
        await t.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 100)));
        await settle(t, 5);
        expect(find.textContaining('192×160 · 2.0 KB · v1'), findsOneWidget);
        await t.tap(find.text('Duyệt'));
        await settle(t, 20);
        expect(api.requests.lastWhere((r) => r.$2 == '/admin/grocery/images/img-1/review').$3, {'action': 'approve'});
        expect(find.textContaining('Đã duyệt'), findsWidgets);
        expect(t.takeException(), isNull);
      });
    }
  });
}
