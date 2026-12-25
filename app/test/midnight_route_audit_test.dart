// Kiểm định "Midnight Experience" theo từng route (MR): mọi GoRoute trong app.dart dựng qua đúng bảng route thật,
// Midnight + phạm vi toàn ứng dụng (và Classic để chống hồi quy), màn 360×800 dp:
//  - không ngoại lệ / tràn bố cục
//  - đúng một lớp nền StyleBackdrop (/legal/:doc: không có — nền đặc có chủ đích)
//  - Scaffold trong suốt (Midnight) / đặc (Classic, /legal)
//  - chữ trên AppBar ≥ 4.5:1 (icon ≥ 3:1) so với bề mặt ghép thật (nền preset + scrim, hoặc nền AppBar nếu có)
//  - không có lớp nền đục phủ gần hết thân trang che mất nền trang trí
// Route không dựng được trong test (cần mạng thật…) ghi BLOCKED kèm lý do, không giả là đạt.
import 'dart:convert';
import 'dart:io';

import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:hive_ce/hive.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'package:lht_money/app.dart' show router;
import 'package:lht_money/core/app_style.dart';
import 'package:lht_money/core/theme.dart';
import 'package:lht_money/data/debt_actions.dart';
import 'package:lht_money/data/home_style.dart';
import 'package:lht_money/data/local_store.dart';
import 'package:lht_money/data/models.dart';
import 'package:lht_money/data/net_worth.dart';
import 'package:lht_money/data/session.dart';
import 'package:lht_money/features/style_backdrop.dart';
import 'package:lht_money/providers.dart';

const _w = 360.0, _h = 800.0;
const _user = {'id': 'u1', 'displayName': 'Tôi', 'email': 'toi@example.com'};
const _friend = {'id': 'u2', 'displayName': 'Bạn A'};

/// Máy chủ giả: Thị trường trả cấu hình + giá; mọi đường khác như đang mất mạng (trạng thái thật mà app phải chịu được).
class _Api implements HttpClientAdapter {
  static final _inst = {
    'id': 'fx:vcb:USD',
    'kind': 'fx',
    'code': 'USD',
    'name': 'Đô la Mỹ',
    'aliases': '',
    'source': 'vcb',
    'sourceName': 'Vietcombank',
    'region': null,
    'currency': 'VND',
    'unit': '1 USD',
    'unitFactor': 1,
    'sides': ['buyCash', 'buyTransfer', 'sell'],
    'isReference': false,
    'active': true,
  };
  static Map<String, dynamic> _q(String side, double v) => {
    'instrumentId': 'fx:vcb:USD',
    'side': side,
    'value': v,
    'currency': 'VND',
    'unit': '',
    'publishedAt': null,
    'effectiveAt': null,
    'observedAt': '2026-12-05T12:58:08Z',
    'fetchedAt': '2026-12-05T12:58:08Z',
    'source': 'vcb',
    'freshness': 'fresh',
    'previousValue': v + 20,
    'previousAt': '2026-12-04T12:00:00Z',
    'cross': false,
  };
  static final config = {
    'version': 'v1',
    'enabled': true,
    'baseCode': 'VND',
    'groups': [
      {
        'kind': 'fx',
        'enabled': true,
        'available': true,
        'note': null,
        'officialUrl': null,
        'preferredSide': 'sell',
        'displayUnit': null,
        'instruments': [_inst],
        'missing': <String>[],
      },
    ],
    'sources': [
      {'key': 'vcb', 'name': 'Vietcombank', 'url': 'https://www.vietcombank.com.vn', 'attribution': null, 'isReference': false},
    ],
    'home': [
      {'kind': 'fx', 'enabled': true, 'limit': 4},
    ],
  };
  static final latest = {
    'version': 'v1',
    'baseCode': 'VND',
    'quotes': [_q('buyCash', 25870), _q('buyTransfer', 25900), _q('sell', 26280)],
    'missing': <String>[],
    'sources': [
      {'source': 'vcb', 'status': 'ok', 'freshness': 'fresh', 'lastSuccessAt': '2026-12-05T12:58:08Z'},
    ],
  };

  @override
  Future<ResponseBody> fetch(RequestOptions o, Stream<Uint8List>? requestStream, Future<void>? cancelFuture) async {
    final path = o.uri.path;
    final Object? data = path.endsWith('/market/config')
        ? config
        : path.endsWith('/market/latest')
        ? latest
        : path.contains('/market/history')
        ? {'side': o.uri.queryParameters['side'], 'unit': '', 'currency': 'VND', 'points': <Object>[]}
        : null;
    if (data == null) throw DioException(requestOptions: o, type: DioExceptionType.connectionError);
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

/// Mã mẫu (cố định) cho route có tham số.
const _jarId = 'jar-1', _eventId = 'event-1', _accId = 'acc-1', _catId = 'cat-1', _txId = 'tx-1';
late String _debtId, _nwId;

final _cases = <(String path, String location, Map<String, dynamic>? Function() extra, String note)>[
  ('/', '/', () => null, 'AppShell · tab Trang chủ'),
  ('/login', '/login', () => null, ''),
  ('/register', '/register', () => null, ''),
  ('/transactions', '/transactions', () => null, ''),
  ('/tx/quick', '/tx/quick', () => null, 'nhập nhanh, chưa có bản nháp'),
  ('/settings/quick-entry', '/settings/quick-entry', () => null, ''),
  ('/tx/edit', '/tx/edit', () => {'id': _txId}, 'sửa giao dịch có sẵn'),
  ('/stats', '/stats', () => null, ''),
  ('/accounts', '/accounts', () => null, ''),
  ('/accounts/edit', '/accounts/edit', () => {'id': _accId}, 'sửa tài khoản có sẵn'),
  ('/currencies', '/currencies', () => null, ''),
  ('/plan/forecast', '/plan/forecast', () => null, ''),
  ('/plan/spend', '/plan/spend', () => null, ''),
  ('/plan/upcoming', '/plan/upcoming', () => null, ''),
  ('/market', '/market', () => null, 'máy chủ giả trả cấu hình + giá'),
  ('/market/:id', '/market/fx:vcb:USD', () => null, 'mã fx:vcb:USD'),
  ('/categories', '/categories', () => null, ''),
  ('/budgets', '/budgets', () => null, ''),
  ('/jars', '/jars', () => null, ''),
  ('/debts', '/debts', () => null, ''),
  ('/net-worth', '/net-worth', () => null, ''),
  ('/net-worth/item/:id', '/net-worth/item/{nw}', () => null, 'tài sản mẫu'),
  ('/debts/edit', '/debts/edit', () => {'id': _debtId}, 'sửa khoản nợ mẫu'),
  ('/debts/detail', '/debts/detail', () => {'id': _debtId}, 'khoản nợ mẫu'),
  ('/recurring', '/recurring', () => null, ''),
  ('/jars/detail', '/jars/detail', () => {'id': _jarId}, 'hũ mẫu'),
  ('/electricity', '/electricity', () => null, ''),
  ('/rental', '/rental', () => null, ''),
  ('/love', '/love', () => null, ''),
  ('/cycle', '/cycle', () => null, ''),
  ('/reminders', '/reminders', () => null, ''),
  ('/reminders/edit', '/reminders/edit', () => null, 'nhắc mới'),
  ('/schedule', '/schedule', () => null, ''),
  ('/schedule/edit', '/schedule/edit', () => {'id': _eventId}, 'sửa lịch mẫu'),
  ('/schedule/important', '/schedule/important', () => null, ''),
  ('/schedule/detail', '/schedule/detail', () => {'id': _eventId}, 'lịch mẫu'),
  ('/feed', '/feed', () => null, 'ngoại tuyến (API giả)'),
  ('/profile', '/profile', () => {'user': _friend}, 'hồ sơ bạn, ngoại tuyến'),
  ('/feed/compose', '/feed/compose', () => null, ''),
  ('/friends', '/friends', () => null, 'ngoại tuyến'),
  ('/post', '/post', () => {'id': 'p1'}, 'ngoại tuyến'),
  ('/notifications', '/notifications', () => null, 'ngoại tuyến'),
  ('/chat', '/chat', () => null, 'ngoại tuyến'),
  (
    '/chat/room',
    '/chat/room',
    () => {
      'id': 'c1',
      'type': 1,
      'name': null,
      'members': [_user, _friend],
    },
    'phòng có sẵn, ngoại tuyến',
  ),
  ('/settings', '/settings', () => null, ''),
  ('/settings/home', '/settings/home', () => null, ''),
  ('/settings/style', '/settings/style', () => null, ''),
  ('/settings/banner', '/settings/banner', () => null, ''),
  ('/settings/app-update', '/settings/app-update', () => null, ''),
  ('/settings/menu', '/settings/menu', () => null, ''),
  ('/settings/widgets', '/settings/widgets', () => null, ''),
  ('/settings/sync', '/settings/sync', () => null, ''),
  ('/settings/import-mm', '/settings/import-mm', () => null, ''),
  ('/settings/notifications', '/settings/notifications', () => null, ''),
  ('/settings/time', '/settings/time', () => null, ''),
  ('/settings/holidays', '/settings/holidays', () => null, ''),
  ('/settings/g/:id', '/settings/g/tx', () => null, 'nhóm Giao dịch'),
  ('/admin', '/admin', () => null, 'ngoại tuyến'),
  ('/admin/market', '/admin/market', () => null, ''),
  ('/admin/reports', '/admin/reports', () => null, 'ngoại tuyến'),
  ('/admin/logs', '/admin/logs', () => null, 'ngoại tuyến'),
  ('/admin/system-logs', '/admin/system-logs', () => null, ''),
  ('/admin/streaks', '/admin/streaks', () => null, 'ngoại tuyến'),
  ('/weather', '/weather', () => null, 'chưa chọn nơi — không GPS, không mạng'),
  ('/grocery', '/grocery', () => null, 'ngoại tuyến'),
  ('/grocery/plan/:id', '/grocery/plan/p1', () => null, 'ngoại tuyến'),
  ('/admin/grocery', '/admin/grocery', () => null, 'ngoại tuyến'),
  ('/admin/grocery/source/:id', '/admin/grocery/source/s1', () => null, 'ngoại tuyến'),
  ('/admin/grocery/new', '/admin/grocery/new', () => null, 'ngoại tuyến'),
  ('/admin/grocery/source/:id/wizard', '/admin/grocery/source/s1/wizard', () => null, 'ngoại tuyến'),
  ('/legal/:doc', '/legal/privacy', () => null, 'decorate: false (nền đặc)'),
  ('/settings/blocked', '/settings/blocked', () => null, 'ngoại tuyến'),
  ('/settings/delete-account', '/settings/delete-account', () => null, ''),
];

/// Route không dựng được trong test: path → lý do.
const _blocked = <String, String>{};

/// Ghi chú của ca đang chạy (kiểm không áp dụng được, ô xem trước…).
final _notes = <String>[];

/// Kết quả từng ca (in bảng tóm tắt cuối file).
final _results = <String, String>{};

void main() {
  late LocalStore store;
  late Directory dir;

  setUpAll(() async {
    await initializeDateFormatting('vi');
    final loader = FontLoader('BeVietnamPro');
    for (final w in ['Regular', 'Medium', 'SemiBold', 'Bold', 'ExtraBold']) {
      loader.addFont(Future.value(ByteData.sublistView(File('assets/fonts/BeVietnamPro-$w.ttf').readAsBytesSync())));
    }
    await loader.load();
    // Hive mở MỘT lần, không đóng giữa các ca: đóng Hive trong testWidgets có thể chờ mãi vì ghi đĩa dở dang của trang
    dir = await Directory.systemTemp.createTemp('lht_midnight_audit');
    Hive.init(dir.path);
    HomeStyleRepo.instance = await HomeStyleRepo.open(filesRoot: '${dir.path}/wallpapers');
  });

  // ProviderScope của mỗi ca huỷ các ChangeNotifier (kho, phiên…) khi tháo cây → mỗi ca dựng Services mới trên cùng các box
  setUp(() async {
    store = LocalStore();
    await store.initForTest(filesDir: '${dir.path}/files');
    // Đã đăng nhập, đủ quyền (gồm quản trị) → route xã hội / quản trị hiện đúng giao diện thật, không bị chặn
    store.setMeta('accessToken', 'x');
    store.setMeta('refreshToken', 'x');
    store.setMeta('user', jsonEncode(_user));
    store.setMeta(
      'perms',
      jsonEncode({
        'codes': [
          ...Perm.offline,
          Perm.banBe,
          Perm.tinNhan,
          Perm.baiViet,
          Perm.qtVaiTro,
          Perm.qtNguoiDung,
          Perm.qtChucNang,
          Perm.qtBaoCao,
          Perm.qtNhatKy,
          Perm.qtGiaThiTruong,
          Perm.diCho,
          Perm.qtDiCho,
        ],
        'roles': ['admin'],
        'menu': <Object>[],
      }),
    );
    services = Services.forTest(store);
    services.api.testAdapter = _Api();
    _seed(store);
  });

  tearDownAll(() => HomeStyleRepo.instance = null);

  tearDownAll(() {
    final buf = StringBuffer('\nMidnight route audit (360×800)\n');
    for (final e in _results.entries) {
      buf.writeln('${e.key.padRight(42)} ${e.value}');
    }
    // ignore: avoid_print
    print(buf);
  });

  test('MR00 mọi GoRoute trong app.dart đều có ca kiểm (thêm route mới → thêm ca)', () {
    final declared = <String>[];
    void walk(List<RouteBase> rs) {
      for (final r in rs) {
        if (r is GoRoute) declared.add(r.path);
        walk(r.routes);
      }
    }

    walk(router.configuration.routes);
    expect(declared.toSet(), _cases.map((c) => c.$1).toSet());
    expect(declared.length, _cases.length, reason: 'mỗi route đúng một ca');
  });

  for (final (path, location, extra, note) in _cases) {
    for (final preset in [HomeStyle.midnight, HomeStyle.classic]) {
      final name = '$path · $preset';
      final reason = _blocked[path];
      testWidgets('MR $name${note.isEmpty ? '' : ' ($note)'}', skip: reason != null, timeout: const Timeout(Duration(seconds: 90)), (t) async {
        t.view.physicalSize = const Size(_w * 3, _h * 3);
        t.view.devicePixelRatio = 3;
        addTearDown(t.view.reset);
        final style = HomeStyle(preset: preset, scope: HomeStyle.scopeApp);
        final loc = location.replaceAll('{nw}', _nwId);
        final issues = await _audit(t, store, loc, extra(), style, decorate: path != '/legal/:doc');
        final notes = _notes.toSet().join('; ');
        _results[name] = (issues.isEmpty ? 'PASS' : 'FAIL: ${issues.join('; ')}') + (notes.isEmpty ? '' : ' [$notes]');
        expect(issues, isEmpty, reason: name);
      });
    }
  }
}

void _seed(LocalStore store) {
  final now = DateTime.now();
  String iso(DateTime d) => d.toUtc().toIso8601String();
  store.put(E.appSettings, {
    'id': 'settings-1',
    'baseCurrencyCode': 'VND',
    'financeMonthStartDay': 1,
    'firstDayOfWeek': 1,
    'theme': 'light',
    'primaryColor': '#3E63DD',
  });
  store.put(E.currencies, {'id': 'cur-vnd', 'code': 'VND', 'name': 'VND', 'symbol': '₫', 'decimals': 0, 'symbolPosition': 1, 'isBase': true});
  store.put(E.accounts, {
    'id': _accId,
    'name': 'Ví tiền mặt',
    'type': AccType.cash,
    'icon': 'payments',
    'color': '#30A46C',
    'currencyCode': 'VND',
    'openingBalance': 5000000,
    'includeInTotal': true,
    'sortOrder': 0,
  });
  store.put(E.categories, {'id': _catId, 'name': 'Ăn uống', 'type': 1, 'icon': 'restaurant', 'color': '#F76B15', 'sortOrder': 0});
  store.put(E.categories, {'id': 'cat-2', 'name': 'Lương', 'type': 2, 'icon': 'payments', 'color': '#30A46C', 'sortOrder': 1});
  for (var i = 0; i < 12; i++) {
    store.put(E.transactions, {
      'id': i == 0 ? _txId : 'tx-${i + 1}',
      'type': i % 4 == 0 ? 2 : 1,
      'amount': 50000 + i * 10000,
      'currencyCode': 'VND',
      'accountId': _accId,
      'categoryId': _catId,
      'occurredAt': iso(now.subtract(Duration(hours: i * 20))),
      'note': 'Giao dịch $i',
    });
  }
  store.put(E.budgets, {
    'id': 'budget-1',
    'name': 'Ăn uống',
    'scope': 1,
    'period': 3,
    'limitAmount': 3000000,
    'currencyCode': 'VND',
    'warnPercent': 80,
    'isActive': true,
  });
  store.put(E.savingsJars, {'id': _jarId, 'name': 'Du lịch', 'targetAmount': 20000000, 'currencyCode': 'VND', 'color': '#E5484D'});
  store.put(E.jarTransactions, {
    'id': 'jartx-1',
    'jarId': _jarId,
    'accountId': _accId,
    'amount': 1000000,
    'occurredAt': iso(now.subtract(const Duration(days: 3))),
  });
  _debtId =
      DebtActions.saveDebt(
            store,
            id: 'debt-1',
            kind: DebtKind.lend,
            person: 'Nguyễn Văn A',
            amount: 2000000,
            currencyCode: 'VND',
            accountId: _accId,
            occurredAt: now,
          )['id']
          as String;
  _nwId =
      NetWorthActions.saveItem(
            store,
            id: 'nw-1',
            kind: NwItemKind.asset,
            group: 1,
            name: 'Vàng SJC',
            currencyCode: 'VND',
            initialValue: 50000000,
            now: now,
          )['id']
          as String;
  final day = DateTime(now.year, now.month, now.day);
  store.put(E.events, {
    'id': _eventId,
    'title': 'Họp nhóm',
    'startAt': iso(day.add(const Duration(hours: 9))),
    'endAt': iso(day.add(const Duration(hours: 11))),
    'color': '#0090FF',
  });
  store.put(E.loveCounters, {'id': 'love-1', 'startDate': '2024-06-20', 'partnerName': 'Lan', 'milestoneReminderDays': 3});
  store.put(E.cyclePeriods, {
    'id': 'cycle-1',
    'subject': 1,
    'startDate': iso(day.subtract(const Duration(days: 10))).substring(0, 10),
    'endDate': iso(day.subtract(const Duration(days: 6))).substring(0, 10),
    'flow': 2,
  });
}

/// Dựng [location] qua đúng bảng route của app (GoRouter riêng mỗi ca, cùng danh sách route), root như LhtApp.
Future<List<String>> _audit(WidgetTester t, LocalStore store, String location, Map<String, dynamic>? extra, HomeStyle style, {required bool decorate}) async {
  final errors = <String>[];
  _notes.clear();
  final prevOnError = FlutterError.onError;
  FlutterError.onError = (d) {
    errors.add(d.exceptionAsString().split('\n').first);
    if (Platform.environment['MR_DEBUG'] == '1') debugPrint('$d');
  };
  final issues = <String>[];
  try {
    final r = GoRouter(routes: router.configuration.routes, initialLocation: location, initialExtra: extra);
    await t.pumpWidget(
      ProviderScope(
        // Phong cách đã áp dụng (như đọc từ HomeStyleRepo) — cố định, không ghi đĩa trong test
        overrides: [homeStyleProvider.overrideWith(() => _FixedStyle(style))],
        child: Consumer(
          builder: (context, ref, _) {
            final st = ref.watch(homeStyleProvider);
            final seed = seedOf(store);
            return MaterialApp.router(
              theme: buildTheme(Brightness.light, seed, style: st),
              darkTheme: buildTheme(Brightness.dark, seed, style: st),
              themeMode: forcesDark(st) ? ThemeMode.dark : ThemeMode.light,
              locale: const Locale('vi'),
              supportedLocales: const [Locale('vi')],
              localizationsDelegates: const [GlobalMaterialLocalizations.delegate, GlobalWidgetsLocalizations.delegate, GlobalCupertinoLocalizations.delegate],
              routerConfig: r,
            );
          },
        ),
      ),
    );
    for (var i = 0; i < 90; i++) {
      await t.pump(const Duration(milliseconds: 16));
    }
    final ex = t.takeException();
    if (ex != null) errors.add('$ex'.split('\n').first);
    issues.addAll(errors.map((e) => 'lỗi: $e'));
    issues.addAll(_inspect(t, style, decorate: decorate));
    if (style.preset == HomeStyle.midnight && decorate) issues.addAll(await _scrolledHeader(t));
    // Dọn: tháo cây, chạy hết bộ hẹn giờ còn chờ (thông báo, hiệu ứng)
    await t.pumpWidget(const SizedBox());
    await t.pump(const Duration(seconds: 3));
    r.dispose();
  } finally {
    FlutterError.onError = prevOnError;
  }
  return issues;
}

/// Cuộn nội dung lên: đầu trang (AppBar) không được thành nền đặc che nền trang trí (trước đây ~94% → đen đi ở Midnight).
/// AppBar tự đặt màu riêng (vd hero chi tiết lịch) là thiết kế → bỏ qua.
Future<List<String>> _scrolledHeader(WidgetTester t) async {
  final scroll = find.byWidgetPredicate((w) => w is Scrollable && axisDirectionToAxis(w.axisDirection) == Axis.vertical);
  if (scroll.evaluate().isEmpty) return const [];
  await t.drag(scroll.first, const Offset(0, -400), warnIfMissed: false);
  for (var i = 0; i < 20; i++) {
    await t.pump(const Duration(milliseconds: 16));
  }
  final issues = <String>[];
  for (final e in find.byType(AppBar).evaluate()) {
    final bar = e.widget as AppBar;
    if (bar.backgroundColor != null && bar.backgroundColor is! WidgetStateColor && bar.backgroundColor!.a > 0.5) continue;
    final mat = find.descendant(of: find.byWidget(bar), matching: find.byType(Material)).evaluate().firstOrNull?.widget as Material?;
    final c = mat?.color;
    if (c != null && c.a > 0.5) issues.add('AppBar đặc khi cuộn (${(c.a * 100).round()}%)');
  }
  return issues;
}

List<String> _inspect(WidgetTester t, HomeStyle style, {required bool decorate}) {
  final issues = <String>[];
  final scaffolds = find.byType(Scaffold);
  if (scaffolds.evaluate().isEmpty) return ['không thấy Scaffold'];
  final ctx = t.element(scaffolds.first);
  final theme = Theme.of(ctx);
  final scheme = theme.colorScheme;
  final midnight = style.preset == HomeStyle.midnight;
  final framed = midnight && decorate;

  // 1. Lớp nền
  // Lớp nền của route = StyleBackdrop bao ngoài Scaffold; ô xem trước bên trong trang (vd màn Phong cách) không tính
  final backdrops = find.ancestor(of: scaffolds.first, matching: find.byType(StyleBackdrop)).evaluate().length;
  final previews = find.descendant(of: scaffolds.first, matching: find.byType(StyleBackdrop)).evaluate().length;
  if (previews > 0) _notes.add('$previews ô xem trước StyleBackdrop trong trang');
  final wantBackdrops = framed ? 1 : 0;
  if (backdrops != wantBackdrops) issues.add('StyleBackdrop = $backdrops (cần $wantBackdrops)');
  if (midnight && theme.brightness != Brightness.dark) issues.add('Midnight nhưng theme sáng');

  // 2. Scaffold trong suốt (khung toàn app) / đặc (Classic, /legal)
  for (final e in scaffolds.evaluate()) {
    final s = e.widget as Scaffold;
    final bg = s.backgroundColor ?? Theme.of(e).scaffoldBackgroundColor;
    if (framed && bg.a > 0) issues.add('Scaffold nền ${_hex(bg)} che lớp nền');
    if (!framed && e == scaffolds.evaluate().first && bg.a < 1) issues.add('Scaffold không có nền đặc (${_hex(bg)})');
  }

  // Bề mặt ghép phía sau nội dung trang (bỏ qua chấm sao 1–2px như samples của preset)
  final List<Color> composite;
  if (framed) {
    final tone = toneFor(style, theme, strict: true);
    final look = presetLook(style.preset, true)!;
    composite = [for (final c in look.samples) Color.alphaBlend(scheme.surface.withValues(alpha: tone.scrim), c)];
  } else {
    composite = [_opaque(Theme.of(ctx).scaffoldBackgroundColor, scheme.surface)];
  }

  // 3. Tương phản chữ / icon trên AppBar
  for (final bar in find.byType(AppBar).evaluate()) {
    final mat = find.descendant(of: find.byWidget(bar.widget), matching: find.byType(Material)).evaluate().firstOrNull?.widget as Material?;
    final barColor = mat?.color ?? Colors.transparent;
    for (final rt in find.descendant(of: find.byWidget(bar.widget), matching: find.byType(RichText)).evaluate()) {
      final w = rt.widget as RichText;
      final box = rt.renderObject as RenderBox?;
      if (box == null || !box.hasSize || box.size.isEmpty) continue;
      // Nền thật dưới chữ: các lớp có màu giữa chữ và AppBar (vd ô avatar, viên thuốc) phủ lên nền AppBar
      final fills = <Color>[];
      String? unknownBg;
      Element prev = rt;
      rt.visitAncestorElements((a) {
        if (identical(a.widget, bar.widget)) return false;
        final wd = a.widget;
        // Chữ nằm trên lớp anh em vẽ trước trong Stack (vd viên chỉ báo trượt, dải màu hero) → nền không nằm trên chuỗi tổ tiên
        if (wd is Stack && wd.children.indexOf(prev.widget) > 0) unknownBg ??= 'nền do lớp anh em trong Stack vẽ (${_owner(a)})';
        prev = a;
        // Nền không xác định được bằng một màu: chỉ báo tab do TabBar tự vẽ (không phải widget), dải gradient trang trí
        if (wd is TabBar) unknownBg = 'nhãn tab (chỉ báo do TabBar vẽ)';
        if (wd is DecoratedBox && wd.decoration is BoxDecoration && (wd.decoration as BoxDecoration).gradient != null) {
          unknownBg ??= 'chữ trên gradient trang trí (${_owner(a)})';
        }
        final c = _fillOf(a);
        if (c != null) fills.add(c);
        return true;
      });
      if (unknownBg != null) {
        _notes.add('bỏ qua: $unknownBg');
        continue;
      }
      final bgs = [for (final c in composite) fills.reversed.fold(Color.alphaBlend(barColor, c), (bg, f) => Color.alphaBlend(f, bg))];
      final icon = (w.text.style?.fontFamily ?? '').contains('MaterialIcons');
      final need = icon ? 3.0 : 4.5;
      final colors = <Color>{};
      w.text.visitChildren((span) {
        final c = span.style?.color ?? w.text.style?.color;
        if (c != null) colors.add(c);
        return true;
      });
      final label = icon ? 'icon AppBar' : 'chữ AppBar "${w.text.toPlainText().trim()}"';
      for (final fg in colors) {
        // Nút bị vô hiệu (alpha thấp) được WCAG miễn
        if (fg.a < 0.5) continue;
        for (final bg in bgs) {
          final ratio = contrastRatio(Color.alphaBlend(fg, bg), bg);
          if (ratio < need) {
            issues.add('$label ${_hex(fg)} trên ${_hex(bg)} = ${ratio.toStringAsFixed(2)}:1 (< $need)');
            break;
          }
        }
      }
    }
  }

  // 4. Lớp nền đục phủ gần hết thân trang (che nền trang trí) — chỉ khi có khung toàn app
  if (framed) {
    final body = find.descendant(of: scaffolds.first, matching: find.byWidgetPredicate((w) => w is ColoredBox || w is DecoratedBox || w is Material));
    final seen = <String>{};
    for (final e in body.evaluate()) {
      final w = e.widget;
      final ro = e.renderObject;
      if (ro is! RenderBox || !ro.hasSize || !ro.attached) continue;
      final c = _fillOf(e);
      if (c == null || c.a < 0.99) continue;
      final rect = ro.localToGlobal(Offset.zero) & ro.size;
      final visible = rect.intersect(const Rect.fromLTWH(0, 0, _w, _h));
      // Chỉ lớp phủ tràn mép (thẻ có lề 16dp là bề mặt nội dung, không phải nền trang)
      if (visible.width < _w - 8 || visible.height < _h * 0.4) continue;
      final key = '${w.runtimeType} ${_hex(c)}';
      if (seen.add(key)) issues.add('nền đục phủ thân trang: $key ${visible.width.round()}×${visible.height.round()} (${_owner(e)})');
    }
  }
  return issues;
}

/// Màu nền mà widget của [e] tự vẽ (ColoredBox / DecoratedBox / Material không trong suốt), null nếu không vẽ.
Color? _fillOf(Element e) => switch (e.widget) {
  ColoredBox(:final color) => color,
  DecoratedBox(decoration: BoxDecoration(:final color, :final gradient)) =>
    color ?? (gradient != null && gradient.colors.every((x) => x.a >= 1) ? gradient.colors.first : null),
  Material(:final type, :final color) when type != MaterialType.transparency =>
    color ?? (type == MaterialType.card ? Theme.of(e).cardColor : Theme.of(e).canvasColor),
  _ => null,
};

class _FixedStyle extends HomeStyleNotifier {
  _FixedStyle(this.style);
  final HomeStyle style;
  @override
  HomeStyle build() => style;
}

Color _opaque(Color c, Color fallback) => c.a >= 1 ? c : Color.alphaBlend(c, fallback);

String _hex(Color c) => '#${c.toARGB32().toRadixString(16).padLeft(8, '0').toUpperCase()}';

/// Chuỗi widget công khai gần nhất phía trên (tới màn …Page / …Shell) — để biết lớp nền đến từ đâu.
String _owner(Element e) {
  final names = <String>[e.widget.runtimeType.toString()];
  e.visitAncestorElements((a) {
    final n = a.widget.runtimeType.toString();
    if (!n.startsWith('_') && names.length < 4) names.add(n);
    if (n.endsWith('Page') || n.endsWith('Shell')) {
      if (names.last != n) names.add(n);
      return false;
    }
    return true;
  });
  return names.join(' < ');
}
