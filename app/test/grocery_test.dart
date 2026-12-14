// Đi chợ theo ngân sách — giao diện: màn hẹp / chữ lớn / sáng / tối / Midnight, trạng thái trống và ngoại tuyến, nội dung gợi ý
// (hộp 10 quả 39.000 thay vì 2 hộp 6), giỏ thiếu món, kế hoạch: đánh dấu đã mua gửi đúng revision, 409 → tải lại, cảnh báo vượt ngân sách.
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
import 'package:lht_money/data/home_style.dart';
import 'package:lht_money/data/local_store.dart';
import 'package:lht_money/data/session.dart';
import 'package:lht_money/features/grocery.dart';
import 'package:lht_money/features/grocery_admin.dart';
import 'package:lht_money/providers.dart';

Map<String, dynamic> _pick(String name, int packs, double qty, String unit, int price) => {
  'offerId': 'o-$name',
  'listingId': 'l-$name',
  'listingName': name,
  'packs': packs,
  'packQuantity': qty,
  'unit': unit,
  'unitPriceVnd': price,
  'costVnd': price * packs,
  'url': null,
};

Map<String, dynamic> _basket(String store, {bool complete = true, int remaining = 84000, bool verified = true}) => {
  'store': {
    'storeId': 's-$store',
    'storeName': store,
    'sourceKey': 'cho-a',
    'sourceName': 'Chợ mẫu A',
    'channel': 'online',
    'branchVerified': verified,
    'region': 'HCM',
  },
  'lines': [
    {
      'productKey': 'egg',
      'name': 'Trứng gà',
      'need': 10,
      'unit': 'piece',
      'required': true,
      'status': 'ok',
      'picks': [_pick('Trứng gà hộp 10 quả', 1, 10, 'piece', 39000)],
      'costVnd': 39000,
      'leftover': 0,
      'reference': false,
      'notes': <String>[],
      'alternatives': [_pick('Trứng gà hộp 6 quả', 2, 6, 'piece', 24000)],
    },
    {
      'productKey': 'leafy',
      'name': 'Rau lá',
      'need': 400,
      'unit': 'g',
      'required': true,
      'status': complete ? 'ok' : 'missing',
      'picks': complete ? [_pick('Cải ngọt bó 500g', 1, 500, 'g', 15000)] : <Object>[],
      'costVnd': complete ? 15000 : 0,
      'leftover': complete ? 100 : 0,
      'reference': false,
      'notes': complete ? ['Dư 100 g do mua nguyên gói'] : <String>[],
      'alternatives': <Object>[],
    },
  ],
  'certainTotalVnd': complete ? 54000 : 39000,
  'estimateTotalVnd': complete ? 54000 : 39000,
  'reserveVnd': 15000,
  'remainingVnd': remaining,
  'covered': complete ? 2 : 1,
  'requiredMissing': complete ? 0 : 1,
  'optionalMissing': 0,
  'complete': complete,
  'withinBudget': remaining >= 0,
  'isReference': !verified,
  'referenceReasons': verified ? <String>[] : ['Chưa xác minh chi nhánh — giá web mặc định'],
  'oldestPriceAt': DateTime.now().toUtc().subtract(const Duration(hours: 2)).toIso8601String(),
  'sources': ['cho-a'],
};

Map<String, dynamic> _plan({int revision = 1, bool bought = false, bool over = false, String? tx}) => {
  'id': 'p1',
  'name': 'Đi chợ Chi nhánh Quận 1',
  'budgetVnd': 150000,
  'reservePercent': 10,
  'storeId': 's-q1',
  'storeName': 'Chi nhánh Quận 1',
  'status': bought ? 'shopping' : 'planned',
  'transactionId': tx,
  'revision': revision,
  'priceSnapshotAt': '2026-12-13T01:00:00Z',
  'createdAt': '2026-12-13T03:00:00Z',
  'plannedVnd': 54000,
  'spentVnd': bought ? (over ? 160000 : 39000) : 0,
  'boughtPlannedVnd': bought ? 39000 : 0,
  'overBudget': over,
  'items': [
    {
      'id': 'i1',
      'productKey': 'egg',
      'name': 'Trứng gà hộp 10 quả',
      'packs': 1,
      'packLabel': '1× 10 quả/cái',
      'unitPriceVnd': 39000,
      'estimatedVnd': 39000,
      'actualVnd': over ? 160000 : null,
      'isBought': bought,
      'isEstimate': false,
      'sortOrder': 0,
    },
    {
      'id': 'i2',
      'productKey': 'leafy',
      'name': 'Cải ngọt bó 500g',
      'packs': 1,
      'packLabel': '1× 500 g',
      'unitPriceVnd': 15000,
      'estimatedVnd': 15000,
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
  bool offline = false;
  List<Map<String, dynamic>> stores = [
    {
      'id': 's-q1',
      'code': 'q1',
      'name': 'Chi nhánh Quận 1',
      'region': 'HCM',
      'channel': 'online',
      'branchVerified': true,
      'sourceKey': 'cho-a',
      'sourceName': 'Chợ mẫu A',
      'offerCount': 7,
      'latestAt': '2026-12-13T01:00:00Z',
    },
  ];
  Map<String, dynamic> Function() suggestion = () => {
    'budgetVnd': 150000,
    'reservePercent': 10,
    'reserveVnd': 15000,
    'people': 2,
    'meals': 1,
    'templateKey': 'com-nha',
    'templateNote': 'Mẫu thử',
    'needs': <Object>[],
    'pantry': ['rice'],
    'stores': [
      {'basket': _basket('Chi nhánh Quận 1'), 'maxMealsAffordable': 3},
      {'basket': _basket('Chi nhánh Quận 3', complete: false, remaining: 96000, verified: false), 'maxMealsAffordable': 0},
    ],
    'minShortfallVnd': null,
    'verdict': 'ok',
    'computedAt': '2026-12-13T03:00:00Z',
    'includesHidden': false,
  };
  Map<String, dynamic> plan = _plan();
  final requests = <(String, String, Object?)>[];
  int conflicts = 0;

  static const config = {
    'products': [
      {'key': 'egg', 'name': 'Trứng gà', 'group': 'egg', 'baseUnit': 'piece'},
      {'key': 'leafy', 'name': 'Rau lá', 'group': 'veg', 'baseUnit': 'g'},
      {'key': 'tofu', 'name': 'Đậu hũ', 'group': 'tofu', 'baseUnit': 'g'},
      {'key': 'rice', 'name': 'Gạo', 'group': 'rice', 'baseUnit': 'g'},
    ],
    'templates': [
      {
        'key': 'com-nha',
        'name': 'Bữa cơm nhà đơn giản',
        'note': 'Mẫu thử: mỗi người mỗi bữa 2 quả trứng, 200 g rau lá, 150 g đậu hũ.',
        'items': [
          {'productKey': 'egg', 'perPersonMeal': 2, 'unit': 'piece', 'optional': false},
          {'productKey': 'leafy', 'perPersonMeal': 200, 'unit': 'g', 'optional': false},
          {'productKey': 'tofu', 'perPersonMeal': 150, 'unit': 'g', 'optional': false},
        ],
        'assumedPantry': ['rice'],
      },
    ],
    'defaultReservePercent': 10,
    'staleHours': 24,
    'regions': ['HCM'],
  };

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
    requests.add((o.method, path, o.data));
    if (offline) throw DioException(requestOptions: o, type: DioExceptionType.connectionError);
    switch ((o.method, path)) {
      case ('GET', '/grocery/config'):
        return _ok(config);
      case ('GET', '/grocery/stores'):
        return _ok(stores);
      case ('GET', '/grocery/plans'):
        return _ok([plan]);
      case ('POST', '/grocery/suggestions'):
        return _ok(suggestion());
      case ('GET', '/grocery/plans/p1'):
        return _ok(plan);
      case ('PATCH', '/grocery/plans/p1'):
        final body = (o.data is String ? jsonDecode(o.data as String) : o.data) as Map;
        if (conflicts > 0 || body['revision'] != plan['revision']) {
          conflicts = 0;
          return ResponseBody.fromString(
            jsonEncode({
              'success': false,
              'data': null,
              'error': {'code': 'CONFLICT', 'message': 'Kế hoạch vừa được sửa ở nơi khác — đã tải lại bản mới'},
            }),
            409,
            headers: {
              Headers.contentTypeHeader: ['application/json'],
            },
          );
        }
        plan = _plan(revision: (plan['revision'] as int) + 1, bought: true);
        return _ok(plan);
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
    final dir = await Directory.systemTemp.createTemp('lht_grocery');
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

  group('Đi chợ — gợi ý', () {
    for (final w in [320.0, 390.0, 430.0]) {
      for (final s in [1.0, 2.0]) {
        for (final (name, b, style) in [
          ('sáng', Brightness.light, null),
          ('tối', Brightness.dark, null),
          ('Midnight', Brightness.dark, const HomeStyle(preset: HomeStyle.midnight)),
        ]) {
          testWidgets('GR01 ${w.toInt()}dp × chữ $s × $name: nhập tiền → gợi ý theo cửa hàng, không tràn', (t) async {
            t.view.physicalSize = Size(w * 3, 900 * 3);
            t.view.devicePixelRatio = 3;
            addTearDown(t.view.reset);
            await t.pumpWidget(app(const GroceryPage(), width: w, scale: s, brightness: b, style: style));
            await settle(t);
            expect(t.takeException(), isNull);
            expect(find.text('Gợi ý'), findsOneWidget);
            await t.tap(find.text('Gợi ý'));
            await settle(t, 30);
            expect(t.takeException(), isNull);
            await t.scrollUntilVisible(find.text('Chi nhánh Quận 1'), 200, scrollable: find.byType(Scrollable).first);
            await settle(t, 5);
            expect(find.text('Chi nhánh Quận 1'), findsOneWidget);
            expect(find.text('1× Trứng gà hộp 10 quả'), findsWidgets); // hộp 10 quả 39.000 thay vì 2 hộp 6
            expect(find.text('Đủ món'), findsOneWidget);
            await t.scrollUntilVisible(find.text('Chi nhánh Quận 3'), 200, scrollable: find.byType(Scrollable).first);
            await settle(t, 5);
            expect(find.text('Thiếu 1 món'), findsOneWidget);
            expect(find.text('Chưa xác minh chi nhánh'), findsOneWidget);
            expect(t.takeException(), isNull);
          });
        }
      }
    }

    testWidgets('GR02 gửi đúng ngân sách + mẫu, bỏ món đã có ở nhà', (t) async {
      await t.pumpWidget(app(const GroceryPage()));
      await settle(t);
      await t.enterText(find.byType(TextField).first, '200000');
      await t.tap(find.text('Gợi ý'));
      await settle(t, 20);
      final req = api.requests.lastWhere((r) => r.$2 == '/grocery/suggestions');
      final body = (req.$3 is String ? jsonDecode(req.$3 as String) : req.$3) as Map;
      expect(body['budgetVnd'], 200000);
      expect(body['reservePercent'], 10);
      expect((body['pantry'] as List), contains('rice'));
      expect([for (final i in body['items'] as List) i['productKey']], ['egg', 'leafy', 'tofu']);
    });

    testWidgets('GR03 chưa có cửa hàng nào → thông báo trống, không lỗi', (t) async {
      api.stores = [];
      await t.pumpWidget(app(const GroceryPage()));
      await settle(t);
      expect(find.text('Chưa có cửa hàng nào có giá để gợi ý'), findsOneWidget);
      expect(t.takeException(), isNull);
    });

    testWidgets('GR04 ngoại tuyến → báo lỗi + Thử lại, có mạng lại thì tải được', (t) async {
      api.offline = true;
      await t.pumpWidget(
        app(
          const GroceryPage(),
          brightness: Brightness.dark,
          style: const HomeStyle(preset: HomeStyle.midnight),
        ),
      );
      await settle(t);
      expect(find.text('Không tải được dữ liệu Đi chợ'), findsOneWidget);
      api.offline = false;
      await t.tap(find.text('Thử lại'));
      await settle(t);
      expect(find.text('Gợi ý'), findsOneWidget);
    });
  });

  group('Đi chợ — kế hoạch', () {
    testWidgets('GR05 đánh dấu đã mua gửi đúng revision; 409 → tải lại bản mới', (t) async {
      await t.pumpWidget(app(const GroceryPlanPage(id: 'p1'), width: 320, scale: 1.6));
      await settle(t);
      await t.scrollUntilVisible(find.textContaining('Tạo giao dịch chi'), 200, scrollable: find.byType(Scrollable).first);
      await settle(t, 5);
      expect(find.textContaining('Tạo giao dịch chi'), findsOneWidget);
      await t.scrollUntilVisible(find.byType(Checkbox).first, -200, scrollable: find.byType(Scrollable).first);
      await settle(t, 5);
      await t.tap(find.byType(Checkbox).first);
      await settle(t);
      final patch = api.requests.lastWhere((r) => r.$1 == 'PATCH');
      final body = (patch.$3 is String ? jsonDecode(patch.$3 as String) : patch.$3) as Map;
      expect(body['revision'], 1);
      expect((body['items'] as List).single, {'id': 'i1', 'isBought': true});
      await t.drag(find.byType(Scrollable).first, const Offset(0, 3000));
      await settle(t, 10);
      expect(find.textContaining('Đã chi 39.000 đ'), findsOneWidget);
      await t.scrollUntilVisible(find.text('Cải ngọt bó 500g'), 200, scrollable: find.byType(Scrollable).first);
      await settle(t, 5);

      api.conflicts = 1;
      await t.tap(find.byType(Checkbox).last);
      await settle(t);
      expect(find.textContaining('sửa ở nơi khác'), findsOneWidget);
      expect(api.requests.where((r) => r.$1 == 'GET' && r.$2 == '/grocery/plans/p1').length, 2); // tải lại
      expect(t.takeException(), isNull);
      await settle(t, 120); // toast tự ẩn
    });

    testWidgets('GR06 vượt ngân sách → cảnh báo; đã tạo giao dịch → không cho tạo lần hai', (t) async {
      api.plan = _plan(bought: true, over: true, tx: 'tx-1');
      await t.pumpWidget(
        app(
          const GroceryPlanPage(id: 'p1'),
          brightness: Brightness.dark,
          style: const HomeStyle(preset: HomeStyle.midnight),
        ),
      );
      await settle(t);
      expect(find.text('Đã chi + phần còn lại sẽ vượt ngân sách'), findsOneWidget);
      await t.scrollUntilVisible(find.text('Đã tạo giao dịch chi'), 200, scrollable: find.byType(Scrollable).first);
      expect(find.text('Đã tạo giao dịch chi'), findsOneWidget);
      expect(find.textContaining('Tạo giao dịch chi '), findsNothing);
      expect(t.takeException(), isNull);
    });
  });

  testWidgets('GR07 quản trị nguồn giá: người không có quyền thấy màn khoá', (t) async {
    await t.pumpWidget(app(const GroceryAdminPage()));
    await settle(t);
    expect(find.text('Bạn không có quyền quản trị nguồn giá'), findsOneWidget);
    expect(api.requests.where((r) => r.$2.startsWith('/admin/grocery')), isEmpty);
    expect(Perm.qtDiCho, 'QUAN_TRI.DI_CHO');
  });
}
