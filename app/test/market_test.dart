// Thị trường: app chỉ đọc cấu hình + giá máy chủ công bố (giả lập HTTP, không gọi mạng thật).
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hive_ce/hive.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'package:lht_money/core/format.dart';
import 'package:lht_money/core/theme.dart';
import 'package:lht_money/data/local_store.dart';
import 'package:lht_money/data/market.dart';
import 'package:lht_money/features/market.dart';
import 'package:lht_money/features/registry.dart';
import 'package:lht_money/providers.dart';

Map<String, dynamic> _inst(String code, String name, {String source = 'vcb', bool reference = false, String aliases = ''}) => {
  'id': 'fx:$source:$code',
  'kind': 'fx',
  'code': code,
  'name': name,
  'aliases': aliases,
  'source': source,
  'sourceName': source == 'vcb' ? 'Vietcombank' : 'ExchangeRate-API (tham chiếu)',
  'region': null,
  'currency': 'VND',
  'unit': '1 $code',
  'unitFactor': 1,
  'sides': reference ? ['reference'] : ['buyCash', 'buyTransfer', 'sell'],
  'isReference': reference,
  'active': true,
};

Map<String, dynamic> config({List<String> codes = const ['USD', 'JPY', 'KRW', 'TWD'], String version = 'v1', String base = 'VND', int fxLimit = 4}) {
  final all = {
    'USD': _inst('USD', 'Đô la Mỹ', aliases: 'do la my dollar us'),
    'EUR': _inst('EUR', 'Euro'),
    'GBP': _inst('GBP', 'Bảng Anh', aliases: 'bang anh pound'),
    'JPY': _inst('JPY', 'Yên Nhật', aliases: 'yen nhat yen'),
    'KRW': _inst('KRW', 'Won Hàn Quốc', aliases: 'won han quoc korea'),
    'TWD': _inst('TWD', 'Đài tệ', source: 'erapi', reference: true, aliases: 'dai te dai loan'),
  };
  return {
    'version': version,
    'enabled': true,
    'baseCode': base,
    'groups': [
      {
        'kind': 'fx',
        'enabled': true,
        'available': true,
        'note': null,
        'officialUrl': null,
        'preferredSide': 'sell',
        'displayUnit': null,
        'instruments': [for (final c in codes) all[c]],
        'missing': ['XAF'],
      },
      {
        'kind': 'gold',
        'enabled': false,
        'available': false,
        'note': 'Chưa có nguồn dữ liệu được duyệt quyền sử dụng',
        'officialUrl': 'https://sjc.com.vn/gia-vang-online',
        'preferredSide': 'sell',
        'displayUnit': 'luong',
        'instruments': [],
        'missing': [],
      },
      {
        'kind': 'fuel',
        'enabled': false,
        'available': false,
        'note': 'Chưa có nguồn dữ liệu được duyệt quyền sử dụng',
        'officialUrl': 'https://www.petrolimex.com.vn',
        'preferredSide': 'sell',
        'displayUnit': 'lit',
        'instruments': [],
        'missing': [],
      },
    ],
    'sources': [
      {'key': 'vcb', 'name': 'Vietcombank', 'url': 'https://www.vietcombank.com.vn', 'attribution': null, 'isReference': false},
      {
        'key': 'erapi',
        'name': 'ExchangeRate-API (tham chiếu)',
        'url': 'https://www.exchangerate-api.com',
        'attribution': 'Rates By Exchange Rate API',
        'isReference': true,
      },
    ],
    'home': [
      {'kind': 'fx', 'enabled': true, 'limit': fxLimit},
      {'kind': 'gold', 'enabled': false, 'limit': 2},
      {'kind': 'fuel', 'enabled': false, 'limit': 3},
    ],
  };
}

Map<String, dynamic> q(String id, String side, double v, {double? prev, String fresh = 'fresh', bool cross = false}) => {
  'instrumentId': id,
  'side': side,
  'value': v,
  'currency': 'VND',
  'unit': '',
  'publishedAt': null,
  'effectiveAt': null,
  'observedAt': '2026-12-05T12:58:08Z',
  'fetchedAt': '2026-12-05T12:58:08Z',
  'source': id.split(':')[1],
  'freshness': fresh,
  'previousValue': prev,
  'previousAt': prev == null ? null : '2026-12-04T12:00:00Z',
  'cross': cross,
};

Map<String, dynamic> latest({String fresh = 'fresh'}) => {
  'version': 'v1',
  'baseCode': 'VND',
  'quotes': [
    q('fx:vcb:USD', 'buyCash', 25870, fresh: fresh),
    q('fx:vcb:USD', 'buyTransfer', 25900, prev: 25880, fresh: fresh),
    q('fx:vcb:USD', 'sell', 26280, prev: 26300, fresh: fresh),
    q('fx:vcb:JPY', 'sell', 166.72, fresh: fresh),
    q('fx:vcb:KRW', 'sell', 20.56, prev: 20.56, fresh: fresh),
    q('fx:vcb:GBP', 'sell', 34253.38, fresh: fresh),
    q('fx:erapi:TWD', 'reference', 789.7838773573, fresh: fresh),
  ],
  'missing': [],
  'sources': [
    {'source': 'vcb', 'status': 'ok', 'freshness': fresh, 'lastSuccessAt': '2026-12-05T12:58:08Z'},
  ],
};

Map<String, dynamic> _goods(
  String kind,
  String source,
  String sourceName,
  String code,
  String name,
  String? region,
  String unit,
  List<String> sides, {
  String? nativeUnit,
}) => {
  'id': region == null ? '$kind:$source:$code' : '$kind:$source:$code:$region',
  'kind': kind,
  'code': code,
  'name': name,
  'aliases': '',
  'source': source,
  'sourceName': sourceName,
  'region': region,
  'currency': 'VND',
  'unit': unit,
  'unitFactor': 1,
  'sides': sides,
  'isReference': false,
  'active': true,
  'nativeUnit': nativeUnit ?? unit,
  'manual': true,
};

/// Cấu hình có vàng (SJC, DOJI cùng tên nhẫn) và xăng dầu (2 vùng, mazut theo kg), bật định giá vàng.
Map<String, dynamic> goodsConfig() {
  final c = config();
  final groups = (c['groups'] as List).cast<Map<String, dynamic>>();
  groups[1] = {
    ...groups[1],
    'enabled': true,
    'available': true,
    'note': null,
    'instruments': [
      _goods('gold', 'sjc', 'SJC', 'SJC_1L', 'Vàng miếng SJC', 'HCM', 'luong', ['buy', 'sell']),
      _goods('gold', 'doji', 'DOJI', 'NHAN', 'Nhẫn tròn 9999', 'HN', 'luong', ['buy', 'sell'], nativeUnit: 'chi'),
    ],
    'missing': ['Nhẫn PNJ'],
  };
  groups[2] = {
    ...groups[2],
    'enabled': true,
    'available': true,
    'note': null,
    'preferredSide': 'retail',
    'instruments': [
      _goods('fuel', 'petrolimex', 'Petrolimex', 'RON95_III', 'Xăng RON 95-III', '1', 'lit', ['retail']),
      _goods('fuel', 'petrolimex', 'Petrolimex', 'RON95_III', 'Xăng RON 95-III', '2', 'lit', ['retail']),
      _goods('fuel', 'petrolimex', 'Petrolimex', 'FO', 'Mazut No2B', '1', 'kg', ['retail']),
    ],
  };
  c['sources'] = [
    ...c['sources'] as List,
    {
      'key': 'sjc',
      'name': 'SJC',
      'url': 'https://sjc.com.vn/gia-vang-online',
      'attribution': 'Giá do quản trị viên LinTin nhập theo bảng công bố của SJC',
      'isReference': false,
    },
    {'key': 'petrolimex', 'name': 'Petrolimex', 'url': 'https://www.petrolimex.com.vn', 'attribution': null, 'isReference': false},
  ];
  c['capabilities'] = ['goldValuation'];
  return c;
}

Map<String, dynamic> goodsLatest() {
  final l = latest();
  l['quotes'] = [
    ...l['quotes'] as List,
    q('gold:sjc:SJC_1L:HCM', 'buy', 150000000, prev: 149000000),
    q('gold:sjc:SJC_1L:HCM', 'sell', 152000000, prev: 151000000),
    q('gold:doji:NHAN:HN', 'buy', 148000000), // chỉ có giá mua
    q('fuel:petrolimex:RON95_III:1', 'retail', 20000, prev: 20500),
    q('fuel:petrolimex:RON95_III:2', 'retail', 20400),
    q('fuel:petrolimex:FO:1', 'retail', 15200),
  ];
  l['upcoming'] = [
    {...q('fuel:petrolimex:RON95_III:1', 'retail', 21000), 'effectiveAt': '2026-12-05T08:00:00Z'},
  ];
  return l;
}

class _Fake implements HttpClientAdapter {
  final requested = <String>[];
  Map<String, dynamic> cfg = config();
  Map<String, dynamic> lat = latest();
  Map<String, dynamic> Function(Uri)? history;
  List<Map<String, dynamic>> refreshResult = [
    {'source': 'vcb', 'status': 'ok', 'inserted': 3, 'errorCode': null, 'nextAt': null},
    {'source': 'erapi', 'status': 'ok', 'inserted': 0, 'errorCode': null, 'nextAt': null},
  ];
  int status = 200;
  bool offline = false;

  @override
  Future<ResponseBody> fetch(RequestOptions o, Stream<Uint8List>? requestStream, Future<void>? cancelFuture) async {
    requested.add(o.uri.toString());
    if (offline) throw DioException(requestOptions: o, type: DioExceptionType.connectionError);
    if (status != 200) {
      return ResponseBody.fromString(
        jsonEncode({
          'success': false,
          'data': null,
          'error': {'code': 'NOT_FOUND', 'message': 'Không tìm thấy'},
        }),
        status,
        headers: {
          Headers.contentTypeHeader: ['application/json'],
        },
      );
    }
    final path = o.uri.path;
    final Object data = path.endsWith('/market/refresh')
        ? refreshResult
        : path.endsWith('/market/config')
        ? cfg
        : path.endsWith('/market/latest')
        ? lat
        : history!(o.uri);
    return ResponseBody.fromString(
      jsonEncode({'success': true, 'data': data, 'error': null}),
      200,
      headers: {
        Headers.contentTypeHeader: ['application/json'],
      },
    );
  }

  @override
  void close({bool force = false}) {}
}

Future<void> _settle(WidgetTester t, [int n = 20]) async {
  for (var i = 0; i < n; i++) {
    await t.pump(const Duration(milliseconds: 50));
  }
}

void main() {
  late _Fake fake;
  late LocalStore store;

  setUpAll(() => initializeDateFormatting('vi'));
  setUp(() async {
    final dir = await Directory.systemTemp.createTemp('lht_market');
    Hive.init(dir.path);
    store = LocalStore();
    await store.initForTest(filesDir: '${dir.path}/f');
    services = Services.forTest(store);
    store.setMeta('accessToken', 'x');
    store.setMeta('refreshToken', 'x');
    // Hive giữ box đang mở giữa các test → xoá bản lưu Thị trường của test trước
    store.setMeta(MarketRepository.cacheKey, null);
    fake = _Fake();
    services.api.testAdapter = fake;
  });

  group('Mô hình & định dạng', () {
    test('FX03 tìm yen / yên / JPY / won (không dấu, có dấu)', () {
      final cfg = MarketConfig(config());
      final fx = cfg.group('fx')!;
      List<String> find(String s) => [
        for (final i in fx.instruments)
          if (i.matches(Fmt.fold(s))) i.code,
      ];
      expect(find('yen'), ['JPY']);
      expect(find('Yên'), ['JPY']);
      expect(find('jpy'), ['JPY']);
      expect(find('won han'), ['KRW']);
      expect(find('đài'), ['TWD']);
      expect(find(''), ['USD', 'JPY', 'KRW', 'TWD']);
    });

    test('FX12 định dạng đủ chữ số cho KRW/JPY, tỷ giá chéo nhỏ', () {
      expect(marketPrice(26280), '26.280');
      expect(marketPrice(166.72), '166,72');
      expect(marketPrice(20.56), '20,56');
      expect(marketPrice(0.9339), '0,9339');
      expect(marketPrice(0.0057142), '0,005714');
    });

    test('biến động: cùng chuỗi, không có kỳ trước → null (hiện —); giá trước 0 → không chia', () {
      final l = MarketLatest(latest());
      final usd = l.of('fx:vcb:USD');
      expect(usd['sell']!.change, -20);
      expect(usd['sell']!.changePct!.toStringAsFixed(3), '-0.076');
      expect(usd['buyCash']!.change, isNull);
      expect(MarketQuote(q('x:y:Z', 'sell', 10, prev: 0)).changePct, isNull);
      // Dòng tóm tắt dùng loại giá ưu tiên; thiếu thì loại đầu tiên có giá
      final cfg = MarketConfig(config());
      expect(l.primary(cfg.instrument('fx:vcb:USD')!, 'sell')!.side, 'sell');
      expect(l.primary(cfg.instrument('fx:erapi:TWD')!, 'sell')!.side, 'reference');
    });

    test('BE07 không có khối cấu hình Thị trường trong Cấu hình trang chủ', () {
      expect(HomeLayout.labels.keys.where((k) => k.contains('market')), isEmpty);
      expect(features.where((f) => f.id == 'market').single.route, '/market');
    });
  });

  group('Kho dữ liệu', () {
    test('Lấy giá ngay: câu báo cho các trường hợp vừa lấy / lỗi / không có nguồn tự động', () {
      final cfg = MarketConfig(config());
      final next = DateTime(2026, 12, 5, 20, 34);
      expect(
        MarketRepository.fetchNowMessage([
          {'source': 'vcb', 'status': 'skipped', 'nextAt': next.toUtc().toIso8601String()},
        ], cfg),
        'Vừa lấy giá xong · bấm lại được lúc 20:34',
      );
      expect(
        MarketRepository.fetchNowMessage([
          {'source': 'vcb', 'status': 'error', 'errorCode': 'HTTP_503'},
        ], cfg),
        'Vietcombank đang lỗi (HTTP_503), giữ giá lấy lần trước',
      );
      expect(
        MarketRepository.fetchNowMessage([
          {'source': 'vcb', 'status': 'ok', 'inserted': 0},
        ], cfg),
        contains('giá không đổi'),
      );
      expect(MarketRepository.fetchNowMessage([], cfg), startsWith('Không có nguồn tự động'));
    });

    test('U05 tải → lưu bản đọc trên máy (không vào hàng đợi đồng bộ); offline vẫn hiện bản lưu', () async {
      final repo = MarketRepository(services.api, store);
      await repo.refresh();
      expect(repo.config!.group('fx')!.instruments.map((i) => i.code), ['USD', 'JPY', 'KRW', 'TWD']);
      expect(store.dirtyCount(), 0);
      expect(store.meta(MarketRepository.cacheKey), isNotNull);

      // Mở lại app khi mất mạng: dữ liệu có ngay từ bản lưu
      fake.offline = true;
      final again = MarketRepository(services.api, store);
      expect(again.hasData, isTrue);
      expect(again.latest!.of('fx:vcb:USD')['sell']!.value, 26280);
      await again.refresh(force: true);
      expect(again.issue, MarketIssue.offline);
      expect(again.hasData, isTrue, reason: 'lỗi không xoá bản đang có');
    });

    test('U06 offline không có bản lưu → chưa có dữ liệu', () async {
      fake.offline = true;
      final repo = MarketRepository(services.api, store);
      await repo.refresh();
      expect(repo.hasData, isFalse);
      expect(repo.issue, MarketIssue.offline);
    });

    test('U07 máy chủ cũ trả 404 → báo chưa hỗ trợ, không lỗi', () async {
      fake.status = 404;
      final repo = MarketRepository(services.api, store);
      await repo.refresh();
      expect(repo.issue, MarketIssue.unsupported);
      expect(repo.hasData, isFalse);
    });

    test('FX02/U03/BE06 máy chủ đổi danh sách & thứ tự → app theo phiên bản mới, không cần cập nhật app', () async {
      final repo = MarketRepository(services.api, store);
      await repo.refresh();
      fake.cfg = config(codes: ['GBP', 'JPY'], version: 'v2');
      await repo.refresh(); // trong 5 phút → không gọi lại
      expect(repo.config!.version, 'v1');
      await repo.refresh(force: true);
      expect(repo.config!.version, 'v2');
      expect(repo.config!.group('fx')!.instruments.map((i) => i.code), ['GBP', 'JPY']);
      // Khởi động lại app: giữ đúng thứ tự mới
      expect(MarketRepository(services.api, store).config!.group('fx')!.instruments.map((i) => i.code), ['GBP', 'JPY']);
    });

    test('S02 làm mới dồn dập trong lúc đang tải chỉ gọi máy chủ một lượt', () async {
      final repo = MarketRepository(services.api, store);
      await Future.wait([repo.refresh(force: true), repo.refresh(force: true), repo.refresh(force: true)]);
      expect(fake.requested.where((u) => u.contains('/market/config')).length, 1);
    });

    test('U08 chưa đăng nhập → không gọi máy chủ', () async {
      store.setMeta('refreshToken', null);
      final repo = MarketRepository(services.api, store);
      await repo.refresh();
      expect(repo.issue, MarketIssue.needLogin);
      expect(fake.requested, isEmpty);
    });
  });

  group('Giao diện', () {
    Widget app(Widget home) => ProviderScope(
      child: MaterialApp(theme: buildTheme(Brightness.light, AppColors.seeds.first), home: home),
    );

    testWidgets('U01/U02/BE02 ba tab: tỷ giá đúng thứ tự máy chủ, vàng/xăng chưa khả dụng kèm trang chính thức; quay lại giữ tab', (t) async {
      t.view.physicalSize = const Size(800 * 3, 1400 * 3);
      t.view.devicePixelRatio = 3;
      addTearDown(t.view.reset);
      await t.pumpWidget(app(const MarketPage()));
      await _settle(t);

      expect(find.text('Đô la Mỹ'), findsOneWidget);
      expect(find.text('Yên Nhật'), findsOneWidget);
      expect(find.text('26.280'), findsOneWidget);
      expect(find.text('166,72'), findsOneWidget);
      // Đài tệ chỉ có giá tham chiếu, ghi rõ nguồn và ghi công
      expect(find.textContaining('ExchangeRate-API (tham chiếu)'), findsWidgets);
      expect(find.textContaining('Rates By Exchange Rate API'), findsOneWidget);
      expect(find.textContaining('Chưa có nguồn hợp lệ cho: XAF'), findsOneWidget);
      // Biến động có mũi tên + dấu, không chỉ màu; không có kỳ trước → —
      expect(find.text('▼ −0,08%'), findsOneWidget);
      expect(find.text('▲ +0,08%'), findsOneWidget);
      expect(find.text('—'), findsWidgets);
      final dy = t.getTopLeft(find.text('Đô la Mỹ')).dy;
      expect(dy < t.getTopLeft(find.text('Yên Nhật')).dy, isTrue);

      await t.tap(find.text('Vàng'));
      await _settle(t);
      expect(find.text('Vàng chưa khả dụng'), findsOneWidget);
      expect(find.text('https://sjc.com.vn/gia-vang-online'), findsOneWidget);
      expect(find.text('Đô la Mỹ'), findsNothing);

      // Rời trang rồi mở lại → vẫn ở tab Vàng
      await t.pumpWidget(app(const SizedBox()));
      await t.pumpWidget(app(const MarketPage()));
      await _settle(t);
      expect(find.text('Vàng chưa khả dụng'), findsOneWidget);
      await t.tap(find.text('Tỷ giá'));
      await _settle(t);
      expect(t.takeException(), isNull);
    });

    testWidgets('Lấy giá ngay: gọi máy chủ lấy nguồn rồi tải lại, báo kết quả; tab không có nguồn tự động thì không hiện nút', (t) async {
      t.view.physicalSize = const Size(800 * 3, 1400 * 3);
      t.view.devicePixelRatio = 3;
      addTearDown(t.view.reset);
      await t.pumpWidget(app(const MarketPage()));
      await _settle(t);
      expect(find.textContaining('tự lấy lại mỗi 30 phút'), findsOneWidget);
      final configCalls = fake.requested.where((u) => u.contains('/market/config')).length;

      await t.tap(find.text('Lấy giá ngay'));
      await _settle(t);
      expect(fake.requested.where((u) => u.contains('/market/refresh')).length, 1);
      expect(fake.requested.where((u) => u.contains('/market/config')).length, configCalls + 1, reason: 'tải lại bản mới sau khi lấy');
      expect(find.textContaining('3 giá thay đổi'), findsOneWidget);

      await t.tap(find.text('Vàng'));
      await _settle(t);
      expect(find.text('Lấy giá ngay'), findsNothing);
      await t.tap(find.text('Tỷ giá')); // tab được nhớ trong phiên → trả về cho test sau
      await _settle(t);
      expect(t.takeException(), isNull);
    });

    testWidgets('S10 dữ liệu cũ hiện bằng chữ', (t) async {
      fake.lat = latest(fresh: 'stale');
      await t.pumpWidget(app(const MarketPage()));
      await _settle(t);
      expect(find.textContaining('Dữ liệu cũ'), findsOneWidget);
    });

    testWidgets('U11/U12 biểu đồ: 1 điểm → không vẽ đường giả; đổi khoảng → gọi đúng khoảng & loại giá', (t) async {
      t.view.physicalSize = const Size(600 * 3, 1600 * 3);
      t.view.devicePixelRatio = 3;
      addTearDown(t.view.reset);
      final asked = <String>[];
      fake.history = (u) {
        asked.add('${u.queryParameters['side']}|${u.queryParameters['days']}');
        final days = u.queryParameters['days'];
        return {
          'instrumentId': 'fx:vcb:USD',
          'side': u.queryParameters['side'],
          'currency': 'VND',
          'unit': '1 USD',
          'source': 'vcb',
          'downsampled': false,
          'points': days == '30'
              ? [
                  {'at': '2026-12-05T12:58:08Z', 'value': 26280, 'baseline': false},
                ]
              : [
                  {'at': '2026-11-01T02:00:00Z', 'value': 26100, 'baseline': true},
                  {'at': '2026-11-20T02:00:00Z', 'value': 26200, 'baseline': false},
                  {'at': '2026-12-05T12:58:08Z', 'value': 26280, 'baseline': false},
                ],
        };
      };
      final container = ProviderContainer();
      addTearDown(container.dispose);
      await t.runAsync(() => container.read(marketProvider).refresh());
      await t.pumpWidget(
        UncontrolledProviderScope(
          container: container,
          child: MaterialApp(
            theme: buildTheme(Brightness.light, AppColors.seeds.first),
            home: const MarketDetailPage(id: 'fx:vcb:USD'),
          ),
        ),
      );
      await _settle(t);
      expect(asked, ['sell|30']);
      expect(find.textContaining('Cần ít nhất 2 điểm'), findsOneWidget);
      expect(find.text('Mua tiền mặt'), findsOneWidget);
      expect(find.text('Mua chuyển khoản'), findsOneWidget);
      expect(find.text('Quy đổi thử'), findsOneWidget);
      expect(find.textContaining('Máy chủ ghi nhận'), findsWidgets); // nguồn không có giờ công bố → không giả giờ

      await t.tap(find.text('90 ngày'));
      await _settle(t);
      expect(asked.last, 'sell|90');
      expect(find.textContaining('Cần ít nhất 2 điểm'), findsNothing);

      await t.tap(find.widgetWithText(ChoiceChip, 'Mua CK').first); // chip của biểu đồ (chip thứ hai thuộc máy tính quy đổi)
      await _settle(t);
      expect(asked.last, 'buyTransfer|90');
      expect(t.takeException(), isNull);
    });

    testWidgets('U14/U15 khối trang chủ: theo giới hạn máy chủ, bỏ mã khối Tỷ giá đang hiện; bản xem trước không gọi mạng', (t) async {
      fake.cfg = config(codes: ['USD', 'JPY', 'KRW', 'TWD'], fxLimit: 2);
      final container = ProviderContainer();
      addTearDown(container.dispose);
      await t.pumpWidget(
        UncontrolledProviderScope(
          container: container,
          child: MaterialApp(
            theme: buildTheme(Brightness.light, AppColors.seeds.first),
            home: const Scaffold(
              body: SingleChildScrollView(child: MarketHomeBlocks(exclude: {'USD'}, interactive: false)),
            ),
          ),
        ),
      );
      await _settle(t);
      expect(fake.requested, isEmpty, reason: 'xem trước không gọi mạng');
      expect(find.text('Tỷ giá thị trường'), findsNothing);

      await t.runAsync(() => container.read(marketProvider).refresh());
      await _settle(t);
      expect(find.text('Tỷ giá thị trường'), findsOneWidget);
      expect(find.text('Đô la Mỹ'), findsNothing); // đã có ở khối Tỷ giá
      expect(find.text('Yên Nhật'), findsOneWidget);
      expect(find.text('Won Hàn Quốc'), findsOneWidget);
      expect(find.text('Đài tệ'), findsNothing); // giới hạn 2 dòng
    });
  });

  group('Vàng & xăng dầu', () {
    test('G02/G12 định giá vàng: 2 chỉ theo giá mua/lượng = giá × 0,2; đơn vị lạ hoặc giá 0 → không tính (không ghi 0)', () {
      expect(GoldMath.value(pricePerUnit: 100000000, priceUnit: 'luong', quantity: 2, qtyUnit: 'chi'), closeTo(20000000, 1e-6));
      expect(GoldMath.value(pricePerUnit: 100000000, priceUnit: 'luong', quantity: 1, qtyUnit: 'luong'), 100000000);
      expect(GoldMath.value(pricePerUnit: 10000000, priceUnit: 'chi', quantity: 37.5, qtyUnit: 'g'), closeTo(100000000, 1e-6));
      expect(GoldMath.value(pricePerUnit: 0, priceUnit: 'luong', quantity: 1, qtyUnit: 'chi'), isNull);
      expect(GoldMath.value(pricePerUnit: 1, priceUnit: 'ozt', quantity: 1, qtyUnit: 'chi'), isNull);
    });

    test('F09/F10 chi phí nhiên liệu: 20 lít × 20.000 = 400.000; 100 km × 6 lít/100km = 6 lít', () {
      expect(FuelMath.cost(20, 20000), 400000);
      expect(FuelMath.litersFor(100, 6), 6);
      expect(FuelMath.cost(FuelMath.litersFor(100, 6), 20000), 120000);
    });

    test('F05 giá sắp áp dụng tách riêng, không thay giá hiện hành; khả năng định giá vàng theo máy chủ', () {
      final l = MarketLatest(goodsLatest());
      expect(l.of('fuel:petrolimex:RON95_III:1')['retail']!.value, 20000);
      expect(l.upcomingOf('fuel:petrolimex:RON95_III:1')['retail']!.value, 21000);
      expect(l.upcomingOf('fuel:petrolimex:RON95_III:2'), isEmpty);
      final cfg = MarketConfig(goodsConfig());
      expect(cfg.goldValuation, isTrue);
      expect(MarketConfig(config()).goldValuation, isFalse);
      expect(cfg.instrument('gold:doji:NHAN:HN')!.nativeUnit, 'chi');
      expect(cfg.instrument('gold:doji:NHAN:HN')!.manual, isTrue);
    });

    Widget app(Widget home) => ProviderScope(
      child: MaterialApp(theme: buildTheme(Brightness.light, AppColors.seeds.first), home: home),
    );

    testWidgets('U01/G01/G07/F01/F04/F05 tab vàng & xăng: mua/bán, thiếu giá bán → —, vùng, đơn vị kg, sắp áp dụng', (t) async {
      t.view.physicalSize = const Size(800 * 3, 1600 * 3);
      t.view.devicePixelRatio = 3;
      addTearDown(t.view.reset);
      fake.cfg = goodsConfig();
      fake.lat = goodsLatest();
      await t.pumpWidget(app(const MarketPage()));
      await _settle(t);
      await t.tap(find.text('Vàng'));
      await _settle(t);
      expect(find.text('Vàng miếng SJC'), findsOneWidget);
      expect(find.text('Nhẫn tròn 9999'), findsOneWidget);
      expect(find.textContaining('Khu vực HCM'), findsOneWidget);
      expect(find.text('150.000.000'), findsOneWidget);
      expect(find.text('152.000.000'), findsOneWidget);
      expect(find.text('148.000.000'), findsOneWidget);
      expect(find.textContaining('Chưa có giá: Nhẫn PNJ'), findsOneWidget);
      expect(find.textContaining('quản trị viên LinTin nhập theo bảng công bố của SJC'), findsOneWidget);

      await t.tap(find.text('Xăng dầu'));
      await _settle(t);
      expect(find.textContaining('Vùng 1'), findsNWidgets(2));
      expect(find.textContaining('Vùng 2'), findsOneWidget);
      expect(find.textContaining('Vùng 1 · VND/kg'), findsOneWidget); // mazut theo kg
      expect(find.text('20.000'), findsOneWidget); // giá hiện hành giữ nguyên
      expect(find.textContaining('Sắp áp dụng: 21.000'), findsOneWidget);
      expect(t.takeException(), isNull);
    });

    testWidgets('F09 chi tiết xăng: máy tính chi phí 20 lít × 20.000 = 400.000; chi tiết vàng có chênh lệch mua – bán', (t) async {
      t.view.physicalSize = const Size(800 * 3, 2200 * 3);
      t.view.devicePixelRatio = 3;
      addTearDown(t.view.reset);
      fake.cfg = goodsConfig();
      fake.lat = goodsLatest();
      fake.history = (u) => {'side': 'retail', 'unit': 'lit', 'currency': 'VND', 'points': <Object>[]};
      final container = ProviderContainer();
      addTearDown(container.dispose);
      await t.runAsync(() => container.read(marketProvider).refresh(force: true));
      Widget page(String id) => UncontrolledProviderScope(
        container: container,
        child: MaterialApp(
          theme: buildTheme(Brightness.light, AppColors.seeds.first),
          home: MarketDetailPage(id: id),
        ),
      );
      await t.pumpWidget(page('fuel:petrolimex:RON95_III:1'));
      await _settle(t);
      expect(find.text('Tính chi phí nhiên liệu'), findsOneWidget);
      expect(find.text('400.000 VND'), findsOneWidget);
      expect(find.textContaining('Sắp áp dụng (giá bán lẻ)'), findsOneWidget);

      await t.pumpWidget(page('fuel:petrolimex:FO:1'));
      await _settle(t);
      expect(find.text('Tính chi phí nhiên liệu'), findsNothing, reason: 'mazut tính theo kg, không quy đổi sang lít');

      fake.history = (u) => {'side': 'sell', 'unit': 'luong', 'currency': 'VND', 'points': <Object>[]};
      await t.pumpWidget(page('gold:sjc:SJC_1L:HCM'));
      await _settle(t);
      expect(find.text('Chênh lệch mua – bán'), findsOneWidget);
      expect(find.text('2.000.000'), findsOneWidget);
      expect(t.takeException(), isNull);
    });
  });
}
