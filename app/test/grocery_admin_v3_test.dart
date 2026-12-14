// Đi chợ V3 — quy trình 6 bước thêm nguồn giá qua giao diện (máy chủ giả, không gọi mạng):
// worker không chạy → cảnh báo rõ; chọn miền đã duyệt (miền chờ duyệt không chọn được, không có quyền duyệt → không có nút Duyệt);
// lưu nháp + khảo sát gửi đúng cấu hình schema 2 (không JSON tay); kết quả khảo sát chỉ hiện chữ đã làm sạch; áp dụng vùng gợi ý → ánh xạ trường.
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
import 'package:lht_money/features/grocery_admin.dart';
import 'package:lht_money/features/grocery_admin_wizard.dart';
import 'package:lht_money/providers.dart';

class _AdminApi implements HttpClientAdapter {
  final requests = <(String, String, Object?)>[];
  Map<String, dynamic>? created;

  ResponseBody _ok(Object? data) => ResponseBody.fromString(
    jsonEncode({'success': true, 'data': data, 'error': null}),
    200,
    headers: {
      Headers.contentTypeHeader: ['application/json'],
    },
  );

  static Map<String, dynamic> _host(String id, String host, String status) => {
    'id': id,
    'host': host,
    'status': status,
    'blockedByServer': false,
    'pathPrefixes': <String>[],
    'minDelaySeconds': 5,
    'maxRequestsPerDay': 1000,
    'usedToday': 0,
    'createdFrom': 'admin',
    'createdAt': '2026-12-13T03:00:00Z',
    'sources': <String>[],
  };

  Map<String, dynamic> _source(Map<String, dynamic> cfg) => {
    'id': 's1',
    'key': 'cho-c',
    'name': 'Chợ C',
    'adapterKey': 'generic',
    'activeConfigVersion': null,
    'collectEnabled': false,
    'displayEnabled': false,
    'schema': 2,
    'warnings': ['Worker đang không chạy'],
    'latest': {'version': 1, 'status': 'draft', 'adapterKey': 'generic', 'config': cfg},
    'versions': <Object>[],
  };

  static const _inspect = {
    'id': 'j1',
    'status': 'succeeded',
    'kind': 'inspect',
    'report': {
      'kind': 'inspect',
      'suggestions': ['css: có vùng lặp giống thẻ sản phẩm — đọc trực tiếp trang danh sách bằng CSS'],
      'pages': [
        {
          'url': 'https://cho-c.lintin.test/danh-muc/thit',
          'httpStatus': 200,
          'errorCode': null,
          'techniques': ['css'],
          'jsonLd': <Object>[],
          'embedded': <Object>[],
          'regions': [
            {
              'item': 'div.card',
              'count': 3,
              'score': 9,
              'fields': [
                {
                  'field': 'sku',
                  'rule': '@data-sku',
                  'samples': ['C1', 'C2'],
                  'normalized': 'C1',
                  'hits': 3,
                },
                {
                  'field': 'name',
                  'rule': 'h3.title',
                  'samples': ['Thịt ba rọi heo 500g'],
                  'normalized': '500 g',
                  'hits': 3,
                },
                {
                  'field': 'price',
                  'rule': 'span.now',
                  'samples': ['89.000đ'],
                  'normalized': '89.000 ₫',
                  'hits': 3,
                },
              ],
            },
          ],
          'links': <Object>[],
          'pagination': <Object>[],
          'tree': {
            'tag': 'div',
            'cls': 'grid',
            'text': null,
            'rule': 'div.grid',
            'children': [
              {'tag': 'h3', 'cls': 'title', 'text': 'Thịt ba rọi heo 500g', 'rule': 'h3.title', 'children': <Object>[]},
            ],
          },
          'notes': <String>[],
        },
      ],
    },
  };

  @override
  Future<ResponseBody> fetch(RequestOptions o, Stream<Uint8List>? requestStream, Future<void>? cancelFuture) async {
    final path = o.uri.path.replaceFirst('/api/v1', '');
    final body = o.data is String ? jsonDecode(o.data as String) : o.data;
    requests.add((o.method, path, body));
    switch ((o.method, path)) {
      case ('GET', '/admin/grocery/sources'):
        return _ok({
          'sources': <Object>[],
          'workers': <Object>[],
          'workerOnline': false,
          'approvedHosts': ['cho-c.lintin.test'],
          'adapters': ['generic', 'css', 'jsonld'],
        });
      case ('GET', '/admin/grocery/host-policies'):
        return _ok([_host('h1', 'cho-c.lintin.test', 'approved'), _host('h2', 'moi.lintin.test', 'pending')]);
      case ('GET', '/admin/grocery/templates'):
        return _ok(<Object>[]);
      case ('POST', '/admin/grocery/sources'):
        created = Map<String, dynamic>.from(body as Map);
        return _ok(_source(Map<String, dynamic>.from(created!['config'] as Map)));
      case ('POST', '/admin/grocery/sources/s1/inspect'):
        return _ok({
          'jobIds': ['j1'],
          'created': true,
          'workerOnline': true,
          'message': 'Đã xếp khảo sát',
        });
      case ('GET', '/admin/grocery/jobs/j1'):
        return _ok(_inspect);
      case ('GET', '/admin/grocery/settings'):
        return _ok({'staleHours': 24, 'maxChangePercent': 50, 'fromDatabase': false});
      case ('PUT', '/admin/grocery/settings'):
        final m = Map<String, dynamic>.from(body as Map);
        return _ok({...m, 'fromDatabase': true});
    }
    throw DioException(requestOptions: o, type: DioExceptionType.connectionError);
  }

  @override
  void close({bool force = false}) {}
}

void main() {
  late _AdminApi api;

  setUpAll(() async {
    await initializeDateFormatting('vi');
    final dir = await Directory.systemTemp.createTemp('lht_grocery_v3');
    Hive.init(dir.path);
  });

  setUp(() async {
    final store = LocalStore();
    await store.initForTest();
    services = Services.forTest(store);
    services.api.saveTokens({
      'accessToken': 'a',
      'refreshToken': 'r',
      'user': {'id': 'me', 'displayName': 'Tôi'},
    });
    services.session.updateUser({'id': 'me', 'displayName': 'Tôi'});
    api = _AdminApi();
    services.api.testAdapter = api;
  });

  Widget app(Widget child, {double width = 390, double scale = 1, Brightness brightness = Brightness.light}) => ProviderScope(
    child: MaterialApp(
      theme: buildTheme(brightness, AppColors.seeds.first, style: HomeStyle.defaults),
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

  // Danh sách dọc của bước hiện tại (ô nhập cũng chứa Scrollable nên không dùng .last)
  final body = find.byWidgetPredicate((w) => w is Scrollable && w.axisDirection == AxisDirection.down).first;

  Future<void> settle(WidgetTester t, [int n = 20]) async {
    for (var i = 0; i < n; i++) {
      await t.pump(const Duration(milliseconds: 30));
    }
  }

  for (final (w, s, b) in [(390.0, 1.0, Brightness.light), (320.0, 2.0, Brightness.dark)]) {
    testWidgets('GV01 ${w.toInt()}dp × chữ $s: miền → khảo sát → áp dụng vùng gợi ý, không JSON tay, không HTML gốc', (t) async {
      t.view.physicalSize = Size(w * 3, 900 * 3);
      t.view.devicePixelRatio = 3;
      addTearDown(t.view.reset);
      await t.pumpWidget(app(const GroceryWizardPage(), width: w, scale: s, brightness: b));
      await settle(t);
      expect(t.takeException(), isNull);
      // Worker không chạy → báo rõ ngay đầu quy trình
      expect(find.textContaining('Worker đang KHÔNG chạy'), findsOneWidget);
      // Chưa nhập mã / tên / miền → nút tiếp bị khoá kèm lý do
      expect(find.text('Chọn miền đã duyệt'), findsOneWidget);
      // Không có quyền duyệt miền → không có nút Duyệt cho miền đang chờ
      expect(find.text('Duyệt'), findsNothing);

      await t.enterText(find.byType(TextField).at(0), 'cho-c');
      await t.enterText(find.byType(TextField).at(1), 'Chợ C');
      await t.scrollUntilVisible(find.text('cho-c.lintin.test'), 150, scrollable: body);
      await settle(t, 5);
      await t.tap(find.text('cho-c.lintin.test'));
      await settle(t);
      await t.tap(find.text('Tiếp'));
      await settle(t, 30);
      expect(t.takeException(), isNull);

      // Bước 2: khảo sát (tạo nháp schema 2 qua API, không nhập JSON)
      await t.scrollUntilVisible(find.text('Lưu nháp & khảo sát'), 150, scrollable: body);
      await settle(t, 5);
      expect(find.text('Lưu nháp & khảo sát'), findsOneWidget);
      await t.tap(find.text('Lưu nháp & khảo sát'));
      await settle(t, 40);
      expect(t.takeException(), isNull);
      final cfg = api.created!['config'] as Map;
      expect(cfg['schema'], 2);
      expect(cfg['host'], 'cho-c.lintin.test');
      expect(api.created!.containsKey('adapterKey'), isFalse); // bộ đọc chung do máy chủ chọn
      expect(api.requests.any((r) => r.$1 == 'POST' && r.$2 == '/admin/grocery/sources/s1/inspect'), isTrue);

      await t.scrollUntilVisible(find.text('Vùng div.card × 3'), 200, scrollable: body);
      await settle(t, 5);
      expect(find.text('Vùng div.card × 3'), findsOneWidget);
      expect(find.textContaining('<'), findsNothing); // không hiển thị HTML gốc
      await t.tap(find.text('Dùng').first);
      await settle(t, 10);
      expect(t.takeException(), isNull);

      // Bước 3 → 4: trường đã ánh xạ từ vùng gợi ý
      await t.tap(find.text('Tiếp'));
      await settle(t, 30);
      expect(find.text('URL cố định'), findsOneWidget);
      expect(t.takeException(), isNull);
      await settle(t, 200); // toast tự ẩn
    });
  }

  testWidgets('GV02 cài đặt chung: đọc giá trị máy chủ, sửa giờ giá cũ + ngưỡng lệch → PUT đúng', (t) async {
    services.session.codes = {Perm.qtDiCho, Perm.qtDiChoVanHanh};
    await t.pumpWidget(app(const GroceryAdminPage()));
    await t.pumpAndSettle();
    await t.tap(find.byTooltip('Cài đặt chung'));
    await t.pumpAndSettle();
    expect(find.text('Cài đặt chung'), findsWidgets);
    expect(find.textContaining('mặc định của máy chủ'), findsOneWidget);
    final fields = find.byType(TextField);
    expect(t.widget<TextField>(fields.at(0)).controller!.text, '24');
    expect(t.widget<TextField>(fields.at(1)).controller!.text, '50');
    await t.enterText(fields.at(0), '48');
    await t.enterText(fields.at(1), '30');
    FocusManager.instance.primaryFocus?.unfocus();
    await t.pumpAndSettle();
    await t.tap(find.text('Lưu cài đặt'));
    await t.pumpAndSettle();
    final put = api.requests.where((r) => r.$1 == 'PUT' && r.$2 == '/admin/grocery/settings').single;
    expect(put.$3, {'staleHours': 48.0, 'maxChangePercent': 30.0});
    expect(find.text('Lưu cài đặt'), findsNothing);
  });
}
