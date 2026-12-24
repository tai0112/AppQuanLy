// Tổng quan V1–V2, phần giao diện: công tắc độc lập, ẩn / hiện, ẩn tiền, quyền, xem trước, đổi tài khoản, nâng cấp cấu hình cũ.
// Dữ liệu giả, ngày cố định, không mạng. Đặt LHT_SHOTS=<thư mục> để chụp ảnh dữ liệu giả.
import 'dart:convert';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:hive_ce/hive.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'package:lht_money/core/theme.dart';
import 'package:lht_money/data/balance_overview.dart';
import 'package:lht_money/data/home_plan.dart';
import 'package:lht_money/data/local_store.dart';
import 'package:lht_money/data/logic.dart';
import 'package:lht_money/data/models.dart';
import 'package:lht_money/data/session.dart';
import 'package:lht_money/features/home.dart';
import 'package:lht_money/features/home_plan.dart';
import 'package:lht_money/features/home_settings.dart';
import 'package:lht_money/features/registry.dart';
import 'package:lht_money/features/report/report_pages.dart';
import 'package:lht_money/providers.dart';

final _shots = Platform.environment['LHT_SHOTS'];

class _Today extends TodayNotifier {
  @override
  DateTime build() => DateTime(2026, 12, 24);
}

void main() {
  late LocalStore store;
  late ProviderContainer container; // không dùng ProviderScope: huỷ scope sẽ huỷ luôn store / session dùng chung
  late String dir;
  const four = BalanceCardOptions(forecast: true, forecastDelta: true, forecastLow: true, forecastChart: true);
  final f0 = find.byKey(const ValueKey('balance-forecast'));

  setUpAll(() async {
    await initializeDateFormatting('vi');
    if (_shots == null) return;
    final root = Platform.environment['FLUTTER_ROOT'] ?? '${Platform.environment['HOME']}/flutter';
    for (final (family, files) in [
      ('Roboto', ['Roboto-Regular.ttf', 'Roboto-Medium.ttf', 'Roboto-Bold.ttf']),
      ('MaterialIcons', ['MaterialIcons-Regular.otf']),
    ]) {
      final l = FontLoader(family);
      for (final x in files) {
        l.addFont(File('$root/bin/cache/artifacts/material_fonts/$x').readAsBytes().then((b) => ByteData.view(b.buffer)));
      }
      await l.load();
    }
  });

  Future<void> open() async {
    // Kho trong bộ nhớ: testWidgets chạy thời gian giả, ghi xuống đĩa trong đó không bao giờ xong và treo ca sau.
    // Mở lại từ đĩa thật được kiểm ở home_plan_test.dart.
    await Hive.close();
    for (final b in ['records', 'meta', 'file_meta', 'local_files', 'outbox']) {
      await Hive.openBox<String>(b, bytes: Uint8List(0));
    }
    await Hive.openBox<int>('dirty', bytes: Uint8List(0));
    store = LocalStore();
    await store.initForTest(filesDir: '$dir/f');
    services = Services.forTest(store);
    container = ProviderContainer(overrides: [todayProvider.overrideWith(_Today.new)]);
  }

  void base() {
    store.put(E.appSettings, {'baseCurrencyCode': 'VND', 'financeMonthStartDay': 1});
    store.put(E.currencies, {'code': 'VND', 'name': 'VND', 'symbol': '₫', 'decimals': 0, 'isBase': true});
  }

  /// Dữ liệu ca 1 mục 4C (mức ngày 200.000, dự kiến 6.100.000).
  String seed({double opening = 14500000, double rent = 950000}) {
    base();
    final a = store.put(E.accounts, {'name': 'Ví chính', 'type': 2, 'currencyCode': 'VND', 'openingBalance': opening, 'includeInTotal': true})['id'] as String;
    for (var i = 1; i <= 40; i++) {
      store.put(E.transactions, {
        'type': TxType.expense,
        'amount': 150000,
        'currencyCode': 'VND',
        'accountId': a,
        'categoryName': 'Ăn uống',
        'occurredAt': DateTime(2026, 12, 24 - i, 12).toIso8601String(),
      });
    }
    void rule(String n, double v, int day) => store.put(E.recurringRules, {
      'name': n,
      'rRule': 'FREQ=MONTHLY',
      'nextRunAt': DateTime(2026, 12, day, 9).toIso8601String(),
      'isActive': true,
      'templateJson': jsonEncode({'type': TxType.expense, 'amount': v, 'currencyCode': 'VND', 'accountId': a}),
    });
    rule('Internet', 250000, 25);
    rule('Tiền nhà', rent, 28);
    const PlanConfig(reserve: 5700000, reserveCurrency: 'VND').save(store);
    return a;
  }

  void layout(Set<String> show, {BalanceCardOptions card = BalanceCardOptions.defaults, bool hideMoney = false}) => HomeLayout.defaults()
      .copyWith(hidden: {...HomeLayout.labels.keys.where((id) => !show.contains(id))}, balanceCard: card, hideMoney: hideMoney)
      .save(store);

  setUp(() async {
    dir = (await Directory.systemTemp.createTemp('lht_plan_ui')).path;
    Hive.init(dir);
    await open();
  });

  final boundary = GlobalKey();
  Widget app(Widget home, {double scale = 1, Brightness brightness = Brightness.light}) {
    final router = GoRouter(
      routes: [
        GoRoute(path: '/', builder: (_, _) => home),
        GoRoute(path: '/settings/home', builder: (_, _) => const HomeSettingsPage()),
        GoRoute(path: '/plan/forecast', builder: (_, _) => const PlanForecastPage()),
        GoRoute(path: '/plan/spend', builder: (_, _) => const PlanSpendPage()),
        GoRoute(path: '/plan/upcoming', builder: (_, _) => const PlanUpcomingPage()),
        for (final r in ['/recurring', '/accounts', '/debts/detail', '/jars/detail', '/currencies'])
          GoRoute(
            path: r,
            builder: (_, _) => Scaffold(body: Text('ROUTE $r')),
          ),
      ],
    );
    var theme = buildTheme(brightness, AppColors.seeds.first);
    if (_shots != null) {
      theme = theme.copyWith(
        textTheme: theme.textTheme.apply(fontFamily: 'Roboto'),
        appBarTheme: theme.appBarTheme.copyWith(titleTextStyle: theme.appBarTheme.titleTextStyle?.copyWith(fontFamily: 'Roboto')),
      );
    }
    return UncontrolledProviderScope(
      container: container,
      child: RepaintBoundary(
        key: boundary,
        child: MaterialApp.router(
          debugShowCheckedModeBanner: false,
          theme: theme,
          locale: const Locale('vi'),
          supportedLocales: const [Locale('vi')],
          localizationsDelegates: const [GlobalMaterialLocalizations.delegate, GlobalWidgetsLocalizations.delegate, GlobalCupertinoLocalizations.delegate],
          builder: (c, w) => MediaQuery(
            data: MediaQuery.of(c).copyWith(textScaler: TextScaler.linear(scale)),
            child: w!,
          ),
          routerConfig: router,
        ),
      ),
    );
  }

  Future<void> show(WidgetTester t, Widget w, {Size size = const Size(400, 2600)}) async {
    t.view.physicalSize = size;
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
    await t.pumpWidget(w);
    await t.pump(const Duration(seconds: 2));
    await t.pump(const Duration(seconds: 1));
  }

  Future<void> settle(WidgetTester t) async {
    for (var i = 0; i < 4; i++) {
      await t.pump(const Duration(milliseconds: 500));
    }
  }

  Future<void> shot(WidgetTester t, String name) async {
    if (_shots == null) return;
    await t.runAsync(() async {
      final img = await (boundary.currentContext!.findRenderObject()! as RenderRepaintBoundary).toImage(pixelRatio: 2);
      final data = await img.toByteData(format: ui.ImageByteFormat.png);
      Directory(_shots!).createSync(recursive: true);
      File('$_shots/$name.png').writeAsBytesSync(data!.buffer.asUint8List());
    });
  }

  bool has(String s) => find.textContaining(s).evaluate().isNotEmpty;

  testWidgets('Nâng cấp từ cấu hình cũ: không khối mới, không dòng dự báo; thứ tự và khối ẩn giữ nguyên', (t) async {
    seed();
    final old = {
      'order': ['recent', 'balance', 'quick'],
      'hidden': ['love'],
      'balanceCard': {'hero': 'cash', 'lend': false},
    };
    store.put(E.appSettings, {
      ...store.all(E.appSettings).first,
      'menuLayoutJson': jsonEncode({'tabs': MenuLayout.defaultTabs, 'shortcuts': [], 'home': old}),
    });
    final l = HomeLayout.of(store);
    expect(l.hidden, containsAll(['love', 'alert', 'spendtoday', 'upcoming']));
    expect(l.order.where(['recent', 'balance', 'quick'].contains), ['recent', 'balance', 'quick']);
    expect(l.balanceCard.lend, isFalse);
    expect(l.balanceCard.anyForecast, isFalse);
    await show(t, app(const HomePage()));
    expect(f0, findsNothing);
    expect(find.byType(SpendTodayCard), findsNothing);
    expect(find.byType(UpcomingCard), findsNothing);
    expect(find.byType(PlanAlertCard), findsNothing);
  });

  testWidgets('Bật đủ: đúng số của ca 1, thẻ nhập giao dịch vẫn ở trên', (t) async {
    seed();
    layout({'balance', 'alert', 'quick', 'spendtoday', 'upcoming'}, card: four);
    await show(t, app(const HomePage()), size: const Size(400, 900));
    expect(has('Dự kiến hết 31/12'), isTrue);
    expect(has('6.100.000'), isTrue);
    expect(has('200.000'), isTrue);
    expect(has('Giữ lại 5.700.000'), isTrue);
    expect(find.text('Internet'), findsOneWidget);
    expect(find.text('Chi tiền'), findsOneWidget);
    expect(t.takeException(), isNull);
    await shot(t, 'tong-quan');
  });

  testWidgets('Từng khối và từng dòng dự báo bật tắt độc lập', (t) async {
    seed(rent: 9000000); // âm giữa kỳ
    final cards = {'alert': find.byType(PlanAlertCard), 'spendtoday': find.byType(SpendTodayCard), 'upcoming': find.byType(UpcomingCard)};
    layout({'balance'});
    await show(t, app(const HomePage()));
    for (final id in cards.keys) {
      layout({'balance', id});
      await settle(t);
      for (final e in cards.entries) {
        expect(e.value, e.key == id ? findsOneWidget : findsNothing, reason: 'bật $id, xét ${e.key}');
      }
    }
    final rows = <String, (BalanceCardOptions, Finder)>{
      'dự báo': (const BalanceCardOptions(forecast: true), find.textContaining('Dự kiến hết')),
      'chênh lệch': (const BalanceCardOptions(forecastDelta: true), find.textContaining('Chênh lệch')),
      'thấp nhất': (const BalanceCardOptions(forecastLow: true), find.textContaining('Thấp nhất')),
      'biểu đồ': (const BalanceCardOptions(forecastChart: true), find.byType(PlanChart)),
    };
    for (final r in rows.entries) {
      layout({'balance'}, card: r.value.$1);
      await settle(t);
      for (final x in rows.entries) {
        expect(x.value.$2, x.key == r.key ? findsOneWidget : findsNothing, reason: 'bật ${r.key}, xét ${x.key}');
      }
    }
  });

  testWidgets('Ẩn cả thẻ rồi bật lại: lựa chọn bên trong còn nguyên', (t) async {
    seed();
    const pick = BalanceCardOptions(forecast: true, forecastLow: true, lend: false);
    layout({'balance', 'quick'}, card: pick);
    await show(t, app(const HomePage()));
    final l = HomeLayout.of(store);
    l.copyWith(hidden: {...l.hidden, 'balance'}).save(store);
    await settle(t);
    expect(f0, findsNothing);
    expect(HomeLayout.of(store).balanceCard, pick);
    l.save(store);
    await settle(t);
    expect(find.textContaining('Thấp nhất'), findsOneWidget);
    expect(find.byType(PlanChart), findsNothing);
  });

  testWidgets('Tắt cảnh báo khi dự báo âm: không khối nào khác nhắc lại', (t) async {
    seed(rent: 9000000);
    layout({'balance', 'alert', 'spendtoday', 'upcoming'}, card: four);
    await show(t, app(const HomePage()));
    expect(find.textContaining('có thể thiếu'), findsWidgets);
    await shot(t, 'canh-bao');
    layout({'balance', 'spendtoday', 'upcoming'}, card: four);
    await settle(t);
    expect(find.textContaining('có thể thiếu'), findsNothing);
    expect(find.byType(PlanAlertCard), findsNothing);
  });

  /// BIDV thiếu 100.000 ngày 25/12, sâu nhất 800.000 ngày 28/12, có lại tiền ngày 30/12; tổng các ví không âm.
  void bidv({double? reserve, double first = 1100000, double second = 700000}) {
    base();
    String acc(String n, double v) =>
        store.put(E.accounts, {'name': n, 'type': 2, 'currencyCode': 'VND', 'openingBalance': v, 'includeInTotal': true})['id'] as String;
    final a = acc('BIDV', 1000000);
    acc('Dự trữ', 3000000);
    for (final (n, type, v, day) in [
      ('Tiền nhà', TxType.expense, first, 25),
      ('Học phí', TxType.expense, second, 28),
      ('Hoàn tiền', TxType.income, 1000000, 30),
    ]) {
      store.put(E.recurringRules, {
        'name': n,
        'rRule': 'FREQ=MONTHLY',
        'nextRunAt': DateTime(2026, 12, day, 9).toIso8601String(),
        'isActive': true,
        'templateJson': jsonEncode({'type': type, 'amount': v, 'currencyCode': 'VND', 'accountId': a}),
      });
    }
    PlanConfig(reserve: reserve, reserveCurrency: reserve == null ? null : 'VND').save(store);
  }

  List<String> texts() => [for (final e in find.byType(RichText).evaluate()) (e.widget as RichText).text.toPlainText().replaceAll('\u00a0', ' ')];

  testWidgets('Ví thiếu (TQ-01): thẻ cảnh báo, Sắp tới và chi tiết ví đều gắn đúng số tiền với ngày', (t) async {
    bidv();
    layout({'alert', 'spendtoday', 'upcoming'});
    await show(t, app(const HomePage()));
    expect(texts(), contains('Ngày 25/12, BIDV có thể thiếu 100.000 ₫'));
    expect(texts().join('\n'), isNot(contains('800.000')));
    await shot(t, 'vi-thieu');

    // Dưới mức giữ lại đứng trước cảnh báo ví; ví thiếu nhắc ở Sắp tới
    const PlanConfig(reserve: 3500000, reserveCurrency: 'VND').save(store);
    await settle(t);
    expect(texts().join('\n'), contains('thấp hơn mức muốn giữ'));
    expect(texts(), contains('BIDV có thể thiếu 100.000 ₫ ngày 25/12'));

    layout({'spendtoday', 'upcoming'});
    await settle(t);
    expect(texts().join('\n'), isNot(contains('có thể thiếu')), reason: 'tắt cảnh báo thì không khối nào nhắc');

    await t.pumpWidget(const SizedBox());
    await show(t, app(const PlanSpendPage()));
    expect(texts().join('\n'), contains('Có thể thiếu 100.000 ₫ ngày 25/12'));
    expect(texts().join('\n'), contains('Thiếu nhiều nhất 800.000 ₫ ngày 28/12'));
    await shot(t, 'vi-thieu-chi-tiet');

    layout({'spendtoday', 'upcoming'}, hideMoney: true);
    await settle(t);
    expect(texts().join('\n'), contains('Thiếu nhiều nhất •••••• ngày 28/12'));
    expect(texts().join('\n'), isNot(contains('800.000')));
  });

  testWidgets('Ví thiếu một ngày duy nhất: chi tiết chỉ một dòng', (t) async {
    bidv(second: 0);
    await show(t, app(const PlanSpendPage()));
    expect(texts().join('\n'), contains('Có thể thiếu 100.000 ₫ ngày 25/12'));
    expect(texts().join('\n'), isNot(contains('Thiếu nhiều nhất')));
  });

  testWidgets('Sắp tới (TQ-02): thiếu tỷ giá báo đúng khung ngày đang chọn, không nói chắc là không có khoản', (t) async {
    base();
    store.put(E.currencies, {'code': 'USD', 'name': 'USD', 'symbol': r'$', 'decimals': 2});
    final vnd = store.put(E.accounts, {'name': 'Ví', 'type': 2, 'currencyCode': 'VND', 'openingBalance': 9000000, 'includeInTotal': true})['id'] as String;
    String usdRule(DateTime at) =>
        store.put(E.recurringRules, {
              'name': 'Máy chủ',
              'rRule': 'FREQ=YEARLY',
              'nextRunAt': at.toIso8601String(),
              'isActive': true,
              'templateJson': jsonEncode({'type': TxType.expense, 'amount': 10, 'currencyCode': 'USD', 'accountId': vnd}),
            })['id']
            as String;
    var id = usdRule(DateTime(2026, 12, 31, 9));
    void pick(int days) => PlanConfig.of(store).copyWith(upcomingDays: days).save(store);
    layout({'upcoming'});

    Future<void> both(void Function() check) async {
      await settle(t); // vẽ xong thay đổi vừa ghi rồi mới gỡ khung: gỡ giữa chừng thì các lần báo sau không tới được widget
      for (final page in <Widget>[const HomePage(), const PlanUpcomingPage()]) {
        await t.pumpWidget(const SizedBox());
        await show(t, app(page));
        check();
      }
    }

    void clear() {
      expect(texts().join('\n'), isNot(contains('USD')));
      expect(texts().join('\n').toLowerCase(), contains('không có khoản nào'));
    }

    void warned() {
      expect(texts().join('\n'), contains('USD'));
      expect(texts().join('\n'), contains('thiếu tỷ giá'));
      expect(texts().join('\n').toLowerCase(), isNot(contains('không có khoản nào')));
    }

    for (final (days, ok) in [(1, true), (7, true), (14, false), (30, false)]) {
      pick(days);
      await both(ok ? clear : warned);
    }
    await shot(t, 'sap-toi-thieu-ty-gia');

    // Khung 30 ngày = 24/12 … 22/1: ngày 22/1 có, ngày 23/1 (ngày thứ 31 của khoảng cũ) không
    for (final (at, ok) in [
      (DateTime(2027, 1, 22, 23, 59), false),
      (DateTime(2027, 1, 23), true),
      (DateTime(2027, 1, 23, 12), true),
      (DateTime(2026, 12, 20, 9), false), // quá hạn vẫn tính vào hôm nay
    ]) {
      store.remove(E.recurringRules, id);
      id = usdRule(at);
      await both(ok ? clear : warned);
    }

    // Có tỷ giá → hiện ngay, hết nhắc
    store.put(E.exchangeRates, {'fromCode': 'USD', 'toCode': 'VND', 'rate': 25000, 'effectiveDate': '2026-11-01'});
    await settle(t);
    expect(texts().join('\n'), contains('Máy chủ'));
    expect(texts().join('\n'), isNot(contains('thiếu tỷ giá')));
  });

  testWidgets('Lịch sử thiếu tỷ giá (TQ-05): vẫn có dự báo từ khoản có lịch, nêu rõ phần chưa tính và mở được chỗ bổ sung', (t) async {
    final a = seed();
    store.put(E.currencies, {'code': 'USD', 'name': 'USD', 'symbol': r'$', 'decimals': 2});
    store.put(E.transactions, {
      'type': TxType.expense,
      'amount': 3,
      'currencyCode': 'USD',
      'accountId': a,
      'categoryName': 'Ăn uống',
      'occurredAt': DateTime(2026, 12, 10, 12).toIso8601String(),
    });
    layout({'balance'}, card: four);
    await show(t, app(const HomePage()));
    expect(f0, findsOneWidget);
    expect(texts().join('\n'), contains('Chỉ tính khoản có lịch'));
    expect(texts().join('\n'), contains('USD'));
    await shot(t, 'lich-su-thieu-ty-gia');

    await t.pumpWidget(const SizedBox());
    await show(t, app(const PlanForecastPage()));
    expect(texts().join('\n'), contains('Chưa ước tính chi thường ngày do thiếu tỷ giá'));
    expect(texts().join('\n'), isNot(contains('Cần 30 ngày')));
    await shot(t, 'lich-su-thieu-ty-gia-chi-tiet');
    await t.tap(find.text('Bổ sung tỷ giá'));
    await settle(t);
    expect(find.text('ROUTE /currencies'), findsOneWidget);

    store.put(E.exchangeRates, {'fromCode': 'USD', 'toCode': 'VND', 'rate': 25000, 'effectiveDate': '2026-11-01'});
    await settle(t); // vẽ xong thay đổi vừa ghi rồi mới gỡ khung
    await t.pumpWidget(const SizedBox());
    await show(t, app(const PlanForecastPage()));
    expect(texts().join('\n'), isNot(contains('thiếu tỷ giá')));
    expect(find.text('Bổ sung tỷ giá'), findsNothing);
  });

  testWidgets('Quá hạn (TQ-03): khoản chi ghi "chưa ghi" dù tắt khoản cần xác nhận; khoản thu nói rõ chưa cộng', (t) async {
    final a = seed();
    for (final (name, type) in [('Tiền mạng tháng trước', TxType.expense), ('Lương cũ', TxType.income)]) {
      store.put(E.recurringRules, {
        'name': name,
        'rRule': 'FREQ=YEARLY',
        'nextRunAt': DateTime(2026, 12, 20, 9).toIso8601String(),
        'isActive': true,
        'templateJson': jsonEncode({'type': type, 'amount': 300000, 'currencyCode': 'VND', 'accountId': a}),
      });
    }
    PlanConfig.of(store).copyWith(includeUnconfirmed: false).save(store);
    await show(t, app(const PlanUpcomingPage()));
    expect(find.text('Quá hạn'), findsOneWidget);
    String note(String name) => texts().firstWhere((s) => s.contains('Quá hạn từ') && s.contains(name));
    expect(note('chưa ghi'), isNot(contains('cần xác nhận')));
    expect(note('chưa nhận'), contains('không tính vào dự báo'));
    await shot(t, 'qua-han');
    await t.pumpWidget(const SizedBox());
    await show(t, app(const PlanForecastPage()));
    expect(texts().join('\n'), contains('1 khoản thu quá hạn chưa nhận nên không được cộng.'));
  });

  testWidgets('Tắt tất cả rồi mở lại từ Cài đặt', (t) async {
    seed();
    layout({});
    await show(t, app(const HomePage()), size: const Size(400, 4200));
    for (final x in [find.byType(PlanAlertCard), find.byType(SpendTodayCard), find.byType(UpcomingCard), f0, find.text('Sắp tới')]) {
      expect(x, findsNothing);
    }
    await t.tap(find.byTooltip('Cấu hình trang chủ'));
    await settle(t);
    expect(find.byType(HomeSettingsPage), findsOneWidget);
    final tile = find.ancestor(of: find.text('Hôm nay còn có thể chi'), matching: find.byType(Row)).first;
    await t.tap(find.descendant(of: tile, matching: find.byType(Switch)));
    await settle(t);
    await t.tap(find.text('Lưu cấu hình'));
    await settle(t);
    expect(find.byType(SpendTodayCard), findsOneWidget);
    expect(find.byType(UpcomingCard), findsNothing);
  });

  testWidgets('Mẫu Tài chính thông minh: chỉ vào bản nháp, bỏ thì không đổi, lưu mới áp dụng', (t) async {
    seed();
    final before = HomeLayout.of(store).toJson().toString();
    await show(t, app(const HomePage()), size: const Size(400, 4200));
    await t.tap(find.byTooltip('Cấu hình trang chủ'));
    await settle(t);
    await shot(t, 'cau-hinh');
    await t.tap(find.text('Tài chính thông minh'));
    await settle(t);
    expect(HomeLayout.of(store).toJson().toString(), before);
    await t.tap(find.byTooltip('Xem trước').first);
    await settle(t);
    expect(find.byType(SpendTodayCard), findsWidgets);
    expect(has('6.100.000'), isFalse, reason: 'xem trước luôn ẩn tiền');
    await t.tap(find.byType(SpendTodayCard).last, warnIfMissed: false);
    await settle(t);
    expect(find.byType(PlanSpendPage), findsNothing, reason: 'xem trước không điều hướng');
    await t.binding.handlePopRoute();
    await settle(t);
    await t.binding.handlePopRoute();
    await settle(t);
    await t.tap(find.text('Bỏ thay đổi'));
    await settle(t);
    expect(HomeLayout.of(store).toJson().toString(), before);
    await t.tap(find.byTooltip('Cấu hình trang chủ'));
    await settle(t);
    await t.tap(find.text('Tài chính thông minh'));
    await settle(t);
    await t.tap(find.text('Lưu cấu hình'));
    await settle(t);
    expect(HomeLayout.of(store).balanceCard.forecastChart, isTrue);
    expect(find.byType(UpcomingCard), findsOneWidget);
  });

  testWidgets('Tuỳ chỉnh thẻ từ màn cấu hình: huỷ không ghi; lưu không mất bố cục nháp', (t) async {
    seed();
    await show(t, app(const HomePage()), size: const Size(400, 4200));
    await t.tap(find.byTooltip('Cấu hình trang chủ'));
    await settle(t);
    Finder sw(String s) => find.descendant(of: find.widgetWithText(SwitchListTile, s), matching: find.byType(Switch));
    final before = HomeLayout.of(store).toJson().toString();
    await t.tap(find.text('Tuỳ chỉnh thẻ số dư'));
    await settle(t);
    await t.tap(sw('Số dư dự kiến'));
    await settle(t);
    expect(find.textContaining('Dự kiến hết'), findsOneWidget, reason: 'xem trước cập nhật ngay');
    await t.tap(find.byTooltip('Huỷ'));
    await settle(t);
    await t.tap(find.text('Bỏ thay đổi').last);
    await settle(t);
    expect(HomeLayout.of(store).toJson().toString(), before);

    final tile = find.ancestor(of: find.text('Khoản sắp tới'), matching: find.byType(Row)).first;
    await t.tap(find.descendant(of: tile, matching: find.byType(Switch)));
    await settle(t);
    await t.tap(find.text('Tuỳ chỉnh thẻ số dư'));
    await settle(t);
    await t.tap(sw('Số dư dự kiến'));
    await settle(t);
    await t.tap(find.text('Lưu'));
    await settle(t);
    expect(HomeLayout.of(store).balanceCard.forecast, isTrue);
    expect(HomeLayout.of(store).hidden, contains('upcoming'), reason: 'bố cục nháp chưa lưu');
    await t.tap(find.text('Lưu cấu hình'));
    await settle(t);
    expect(HomeLayout.of(store).balanceCard.forecast, isTrue);
    expect(HomeLayout.of(store).hidden, isNot(contains('upcoming')));
  });

  testWidgets('Ẩn tiền: không số, không biểu đồ, nhãn trợ năng không đọc số (Tổng quan và ba màn chi tiết)', (t) async {
    seed(rent: 9000000);
    layout({'balance', 'alert', 'spendtoday', 'upcoming'}, card: four, hideMoney: true);
    final handle = t.ensureSemantics();
    final money = RegExp(r'\d{1,3}(\.\d{3})+');
    void check(String where) {
      for (final e in find.byType(RichText).evaluate()) {
        expect(money.hasMatch((e.widget as RichText).text.toPlainText()), isFalse, reason: '$where: ${(e.widget as RichText).text.toPlainText()}');
      }
      bool walk(SemanticsNode n) {
        expect(money.hasMatch('${n.label} ${n.value} ${n.hint} ${n.tooltip}'), isFalse, reason: '$where: ${n.label}');
        n.visitChildren(walk);
        return true;
      }

      walk(t.binding.renderViews.first.owner!.semanticsOwner!.rootSemanticsNode!);
      expect(find.byType(PlanChart), findsNothing, reason: where);
    }

    await show(t, app(const HomePage()));
    check('Tổng quan');
    for (final p in [const PlanForecastPage(), const PlanSpendPage(), const PlanUpcomingPage()]) {
      await t.pumpWidget(const SizedBox());
      await show(t, app(p));
      check('$p');
    }
    handle.dispose();
  });

  testWidgets('Đổi A → B → A và khách: cấu hình, số liệu tách riêng', (t) async {
    seed();
    layout({'balance', 'spendtoday'}, card: four);
    final aSettings = Map<String, dynamic>.from(store.all(E.appSettings).first);
    await show(t, app(const HomePage()));
    expect(has('Giữ lại 5.700.000'), isTrue);

    // A đăng xuất → máy trống: không khung hình nào còn số của A
    await t.runAsync(store.wipe);
    base();
    await t.pump();
    expect(has('5.700.000'), isFalse);
    expect(has('6.100.000'), isFalse);
    expect(find.byType(SpendTodayCard), findsNothing);
    expect(PlanConfig.of(store).reserve, isNull);

    // B có cấu hình riêng
    store.put(E.accounts, {'name': 'Ví B', 'type': 2, 'currencyCode': 'VND', 'openingBalance': 80000, 'includeInTotal': true});
    layout({'upcoming'});
    await settle(t);
    expect(find.byType(UpcomingCard), findsOneWidget);
    expect(find.byType(SpendTodayCard), findsNothing);

    // Về A: cấu hình của A tới qua đồng bộ
    await t.runAsync(store.wipe);
    store.applyRemote(E.appSettings, aSettings);
    store.notifyRemoteApplied();
    await settle(t);
    expect(HomeLayout.of(store).balanceCard, four);
    expect(PlanConfig.of(store).reserve, 5700000);
    expect(find.byType(SpendTodayCard), findsOneWidget);
    expect(find.byType(UpcomingCard), findsNothing);
  });

  testWidgets('Ghi, xoá giao dịch → Tổng quan cập nhật ngay', (t) async {
    final a = seed();
    layout({'balance', 'spendtoday'}, card: const BalanceCardOptions(forecast: true));
    await show(t, app(const HomePage()));
    final id =
        store.put(E.transactions, {
              'type': TxType.expense,
              'amount': 100000,
              'currencyCode': 'VND',
              'accountId': a,
              'occurredAt': DateTime(2026, 12, 24, 0, 1).toIso8601String(),
            })['id']
            as String;
    await settle(t);
    expect(find.text(Finance(store).money(100000)), findsOneWidget);
    expect(has('6.100.000'), isTrue);
    store.remove(E.transactions, id);
    await settle(t);
    expect(find.text(Finance(store).money(200000)), findsOneWidget);
  });

  testWidgets('Màn dự báo: đổi mốc chỉ xem thử, bấm áp dụng mới lưu; mở Mô phỏng cùng phạm vi', (t) async {
    seed();
    await show(t, app(const PlanForecastPage()));
    await shot(t, 'du-bao');
    expect(has('6.100.000'), isTrue);
    await t.tap(find.text('30 ngày'));
    await settle(t);
    expect(PlanConfig.of(store).horizon, PlanHorizon.period);
    await t.tap(find.text('Dùng mốc này trên Tổng quan'));
    await settle(t);
    expect(PlanConfig.of(store).horizon, PlanHorizon.d30);
    await t.tap(find.text('Cuối kỳ, cuối tháng'));
    await settle(t);
    await t.pump(const Duration(seconds: 4));
    await t.tap(find.text('Mô phỏng với các số này'));
    await settle(t);
    expect(find.byType(ScenarioPage), findsOneWidget);
    expect(find.text('Đến 31/12'), findsOneWidget);
  });

  testWidgets('Màn mức chi và sắp tới: công thức, theo ví, đổi khoảng xem, chạm khoản mở màn gốc', (t) async {
    seed();
    await show(t, app(const PlanSpendPage()));
    expect(has('Chia cho 8 ngày còn lại'), isTrue);
    expect(find.text('Ví chính'), findsOneWidget);
    await shot(t, 'muc-chi');
    await t.pumpWidget(const SizedBox());
    await show(t, app(const PlanUpcomingPage()));
    await shot(t, 'sap-toi');
    await t.tap(find.text('Hôm nay').first);
    await settle(t);
    expect(PlanConfig.of(store).upcomingDays, 1);
    expect(find.text('Internet'), findsNothing);
    await t.tap(find.text('14 ngày'));
    await settle(t);
    final count = store.all(E.transactions).length;
    await t.tap(find.text('Internet'));
    await settle(t);
    expect(find.text('ROUTE /recurring'), findsOneWidget);
    expect(store.all(E.transactions).length, count, reason: 'không tự ghi giao dịch');
  });

  testWidgets('Tuỳ chỉnh kế hoạch: nhập mức giữ lại và lưu', (t) async {
    seed();
    await show(t, app(const PlanSpendPage()));
    await t.tap(find.byTooltip('Mốc, ví và mức giữ lại'));
    await settle(t);
    await shot(t, 'tuy-chinh-ke-hoach');
    await t.enterText(find.byKey(const ValueKey('plan-reserve')), '6500000');
    await settle(t);
    await t.tap(find.text('Lưu'));
    await settle(t);
    expect(PlanConfig.of(store).reserve, 6500000);
    expect(has('Còn phân bổ được'), isTrue);
  });

  testWidgets('Không có quyền tài khoản / giao dịch: không khối, không số', (t) async {
    seed();
    layout({'balance', 'alert', 'spendtoday', 'upcoming'}, card: four);
    services.api.saveTokens({
      'accessToken': 'gia',
      'refreshToken': 'gia',
      'user': {'id': 'u1'},
    });
    Future<void> grant(Set<String> codes) async {
      services.session.codes = codes;
      services.session.updateUser({'id': 'u1', 'displayName': 'Thử'});
      await settle(t);
    }

    await show(t, app(const HomePage()));
    final parts = [find.byType(PlanAlertCard), find.byType(SpendTodayCard), find.byType(UpcomingCard), f0];
    for (final codes in <Set<String>>[
      {},
      {Perm.taiKhoan},
      {Perm.giaoDich},
    ]) {
      await grant(codes);
      expect(container.read(homePlanProvider), isNull, reason: '$codes');
      for (final x in parts) {
        expect(x, findsNothing, reason: '$codes');
      }
    }
    await grant({Perm.taiKhoan, Perm.giaoDich});
    expect(find.byType(SpendTodayCard), findsOneWidget);
    expect(f0, findsOneWidget);
    // Thiếu quyền công nợ: không nêu tên người
    store.put(E.debts, {
      'kind': DebtKind.borrow,
      'person': 'Tên Bí Mật',
      'amount': 1000,
      'currencyCode': 'VND',
      'occurredAt': DateTime(2026, 12, 1).toIso8601String(),
      'dueDate': DateTime(2026, 12, 26).toIso8601String(),
    });
    final p = HomePlan(Finance(store), PlanConfig.of(store), DateTime(2026, 12, 24), perms: const PlanPerms(debts: false, jars: false, budgets: false));
    expect(p.forecast.items.map(p.labelOf).any((l) => l.contains('Bí Mật')), isFalse);
    // Dừng bộ hẹn giờ dò thông báo của phiên đăng nhập giả
    await t.pumpWidget(const SizedBox());
    container.dispose();
  });

  for (final (name, size, scale, b) in const [('hep-chu-lon', Size(320, 3600), 1.6, Brightness.light), ('toi', Size(400, 2000), 1.0, Brightness.dark)]) {
    testWidgets('Không tràn: $name, số tiền dài', (t) async {
      seed(opening: 987654321000);
      layout({'balance', 'alert', 'quick', 'spendtoday', 'upcoming'}, card: four);
      for (final (i, w) in [const HomePage(), const PlanForecastPage(), const PlanSpendPage(), const PlanUpcomingPage()].indexed) {
        await t.pumpWidget(const SizedBox());
        await show(
          t,
          app(w, scale: scale, brightness: b),
          size: size,
        );
        expect(t.takeException(), isNull, reason: '$name $w');
        await shot(t, '$name-$i');
      }
    });
  }

  test('10.000 giao dịch: đo thời gian tính (tham khảo)', () {
    final a = seed();
    for (var i = 0; i < 10000; i++) {
      store.put(E.transactions, {
        'type': TxType.expense,
        'amount': 1000,
        'currencyCode': 'VND',
        'accountId': a,
        'occurredAt': DateTime(2026, 12, 23 - i % 300, 10).toIso8601String(),
      }, notify: false);
    }
    store.commit();
    final f = Finance(store)..totalBalance;
    f.transactions;
    final w = Stopwatch()..start();
    final p = HomePlan(f, PlanConfig.of(store), DateTime(2026, 12, 24));
    p
      ..forecast.endBalance
      ..spend.left
      ..alert
      ..upcoming();
    final core = w.elapsedMicroseconds / 1000;
    w.reset();
    p.history(14);
    // ignore: avoid_print
    print(
      '10.000 giao dịch: dự báo + mức chi + cảnh báo ${core.toStringAsFixed(1)} ms, lịch sử biểu đồ ${(w.elapsedMicroseconds / 1000).toStringAsFixed(1)} ms',
    );
    expect(core, lessThan(500));
  });
}
