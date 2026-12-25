// Widget V3 — phần còn lại của kế hoạch: thứ tự nhóm Tổng hợp theo cỡ, biểu tượng tuỳ chỉnh từng nút (Material ↔ SF Symbol),
// kỳ thu/chi (tháng / tuần / hôm nay / năm) và ẩn thao tác của chức năng tắt / không có quyền. Kiểm tra nâng cấp cấu hình cũ,
// lưu / mở lại, hàm giải quyết bố cục, preview, payload App Group và đối chiếu Dart ↔ Swift.
import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hive_ce/hive.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'package:lht_money/data/background.dart';
import 'package:lht_money/data/local_store.dart';
import 'package:lht_money/data/logic.dart';
import 'package:lht_money/data/models.dart';
import 'package:lht_money/data/time_config.dart';
import 'package:lht_money/data/widget_actions.dart';
import 'package:lht_money/data/widget_config.dart';
import 'package:lht_money/data/widget_icons.dart';
import 'package:lht_money/data/widget_layout.dart';
import 'package:lht_money/features/registry.dart' show featureById;
import 'package:lht_money/features/widget_editor.dart';
import 'package:lht_money/features/widget_preview.dart';
import 'package:lht_money/providers.dart';

void main() {
  late LocalStore store;
  late Services s;
  late Directory dir;
  final swift = File('ios/LHTWidget/LHTWidget.swift').readAsStringSync();
  final fx = jsonDecode(File('test/fixtures/widget_v3_profiles.json').readAsStringSync()) as Map<String, dynamic>;
  final fxRaw = [for (final m in fx['profiles'] as List) Map<String, dynamic>.from(m as Map)];

  setUpAll(() => initializeDateFormatting('vi'));
  setUp(() async {
    dir = await Directory.systemTemp.createTemp('lht_widget_more');
    Hive.init(dir.path);
    store = LocalStore();
    await store.initForTest(filesDir: '${dir.path}/f');
    s = Services.forTest(store);
    services = s;
    store.put(E.appSettings, {'baseCurrencyCode': 'VND', 'financeMonthStartDay': 1});
    store.put(E.currencies, {'code': 'VND', 'name': 'VND', 'symbol': '₫', 'decimals': 0, 'isBase': true});
  });
  tearDown(() async {
    await Hive.close();
    await dir.delete(recursive: true);
  });

  WidgetProfile saveReload(WidgetProfile p) {
    WidgetConfigStore.save(store, [p]);
    return WidgetConfigStore.load(store).single;
  }

  WidgetProfile withCfg(WidgetProfile p, WidgetSize size, WidgetSizeConfig Function(WidgetSizeConfig c) f) => p.withSize(size, f(p.sizeConfig(size)));

  final sample = WidgetData.sample();

  group('Nâng cấp: cấu hình cũ y như trước', () {
    test('profile trong fixture (cũ / trung gian / V3): JSON không thêm khoá mới; kỳ = tháng; không đổi thứ tự; không biểu tượng riêng', () {
      for (final raw in fxRaw) {
        final p = WidgetProfile.fromJson(raw);
        for (final k in ['buttonIcons', 'moneyPeriod', 'sectionOrder']) {
          expect(jsonEncode(p.materialized().toJson()), isNot(contains('"$k"')), reason: '${p.id}: $k');
        }
        for (final size in WidgetSize.values) {
          final c = p.sizeConfig(size);
          expect(c.moneyPeriod, MoneyPeriod.month);
          expect(c.customSectionOrder, isFalse);
          final l = resolveWidgetLayout(p, size, data: sample);
          expect(l.customOrder, isFalse, reason: '${p.id}/${size.id}');
          expect(l.notices.where((n) => n.contains('chức năng đang tắt')), isEmpty);
        }
      }
    });

    test('payload cũ không có disabledActions / periods → không bỏ nút, thẻ tháng như cũ', () {
      final p = WidgetProfile.fresh(id: 'x');
      final l = resolveWidgetLayout(p, WidgetSize.medium, data: sample);
      expect([for (final b in l.buttons) b.actionId], WidgetSizeConfig.defaultIds);
      expect(l.cards.first.label, 'Chi tháng 12');
      expect(l.cards.first.value, '17.552.778 ₫');
    });
  });

  group('1. Thứ tự nhóm Tổng hợp theo cỡ', () {
    test('lọc thứ tự: bỏ ID lạ / trùng, thêm ID thiếu; không phải danh sách → mặc định', () {
      expect(OverviewSection.sanitize(['money', 'x', 'money', 'date', 3]), ['money', 'date', 'weather', 'love', 'agenda', 'quick']);
      expect(OverviewSection.sanitize('date'), isNull);
      final c = WidgetSizeConfig.fromJson({'sectionOrder': 'oops'}, WidgetSize.medium, WidgetSizeConfig.fresh(WidgetSize.medium));
      expect(c.sectionOrder, isNull);
      expect(c.effectiveSectionOrder, OverviewSection.all);
    });

    test('thứ tự ↔ vị trí hàng nút đồng bộ; lưu & mở lại; đặt lại → bố cục cũ', () {
      var c = WidgetSizeConfig.fresh(WidgetSize.medium).withSectionOrder(['quick', 'date', 'agenda', 'money', 'weather', 'love']);
      expect(c.quickPlacement, QuickPlacement.above);
      expect(c.customSectionOrder, isTrue);
      c = c.withQuickPlacement(QuickPlacement.below);
      expect(c.sectionOrder, ['money', 'date', 'agenda', 'quick', 'weather', 'love']);
      // Thứ tự = mặc định của vị trí → coi như không đổi
      expect(WidgetSizeConfig.fresh(WidgetSize.medium).withSectionOrder(OverviewSection.all).customSectionOrder, isFalse);
      expect(
        WidgetSizeConfig.fresh(WidgetSize.medium)
            .withQuickPlacement(QuickPlacement.above)
            .withSectionOrder(OverviewSection.defaults(QuickPlacement.above))
            .customSectionOrder,
        isFalse,
      );

      final p = withCfg(WidgetProfile.fresh(id: 'o'), WidgetSize.large, (_) => c);
      final back = saveReload(p);
      expect(back.sizeConfig(WidgetSize.large).sectionOrder, c.sectionOrder);
      expect(back.sizeConfig(WidgetSize.medium).sectionOrder, isNull, reason: 'mỗi cỡ độc lập');
      final reset = back.withSize(WidgetSize.large, back.sizeConfig(WidgetSize.large).withSectionOrder(null));
      expect(jsonEncode(reset.toJson()), isNot(contains('sectionOrder')));
    });

    test('khối dọc: thời tiết / ngày yêu ngay sau ngày → huy hiệu; chỗ khác → dòng riêng; khoảng trống trước dãy tiền / nút cuối', () {
      final def = widgetOverviewBlocks(OverviewSection.all);
      expect([for (final b in def) b.id], ['date', 'agenda', 'money', 'quick']);
      expect(def.first.badges, ['weather', 'love']);
      expect(widgetOverviewSpacerAt(def), 2);

      final custom = widgetOverviewBlocks(['money', 'date', 'love', 'agenda', 'weather', 'quick']);
      expect([for (final b in custom) b.id], ['money', 'date', 'agenda', 'weather', 'quick']);
      expect(custom[1].badges, ['love']);
      expect(widgetOverviewSpacerAt(custom), 4);
      expect(
        widgetOverviewSpacerAt(widgetOverviewBlocks(['quick', 'money', 'date', 'weather', 'love', 'agenda'])),
        4,
        reason: 'không có dãy tiền / nút ở cuối → khoảng trống ở cuối',
      );
    });

    test('resolver: chỉ Tổng hợp vừa/lớn dùng thứ tự; cỡ nhỏ / loại khác giữ bố cục; nút, tiền và đích không đổi', () {
      final order = ['date', 'love', 'money', 'agenda', 'weather', 'quick'];
      var p = WidgetProfile.fresh(id: 'r');
      for (final size in WidgetSize.values) {
        p = withCfg(p, size, (c) => c.withSectionOrder(order));
      }
      final before = WidgetProfile.fresh(id: 'r');
      for (final size in [WidgetSize.medium, WidgetSize.large]) {
        final l = resolveWidgetLayout(p, size, data: sample);
        final b = resolveWidgetLayout(before, size, data: sample);
        expect(l.customOrder, isTrue);
        expect(l.sections, order);
        expect([for (final x in l.regions) '${x.region}=${x.tap.uri}'], [for (final x in b.regions) '${x.region}=${x.tap.uri}']);
      }
      expect(resolveWidgetLayout(p, WidgetSize.small, data: sample).customOrder, isFalse);
      final sched = p.withKind(WidgetSize.medium, WidgetKind.schedule);
      expect(resolveWidgetLayout(sched, WidgetSize.medium, data: sample).customOrder, isFalse);
    });

    test('Swift: cùng nhóm, cùng mặc định, cùng quy tắc khối & khoảng trống; đọc sectionOrder', () {
      final secs = RegExp(r'static let sections = \[([^\]]*)\]').firstMatch(swift)!.group(1)!;
      expect(RegExp(r'"(\w+)"').allMatches(secs).map((m) => m.group(1)).toList(), OverviewSection.all);
      expect(swift, contains('["date", "weather", "love", "agenda", "quick", "money"]'));
      expect(swift, contains('m["sectionOrder"] as? [Any]'));
      expect(swift, contains('static func overviewBlocks('));
      expect(swift, contains('static func overviewSpacerAt('));
      expect(swift, contains('} else if cfg.customSectionOrder {'));
    });
  });

  group('2. Biểu tượng tuỳ chỉnh từng nút', () {
    test('bộ biểu tượng: ID ổn định không trùng, đủ Material + SF Symbol', () {
      final ids = WidgetIcons.all.map((i) => i.id).toList();
      expect(ids.toSet().length, ids.length);
      expect(ids.length, greaterThanOrEqualTo(20));
      for (final i in WidgetIcons.all) {
        expect(i.sf, isNotEmpty);
        expect(i.label, isNotEmpty);
      }
    });

    test('Swift WidgetIconCode.symbols khớp Dart (cùng ID, cùng SF Symbol)', () {
      final start = swift.indexOf('static let symbols: [String: String] = [');
      final body = swift.substring(start, swift.indexOf(']', swift.indexOf('"chat"', start)));
      final table = {for (final m in RegExp(r'"(\w+)": "([^"]+)"').allMatches(body)) m.group(1)!: m.group(2)!};
      expect(table, {for (final i in WidgetIcons.all) i.id: i.sf});
      expect(swift, contains('func symbol(_ a: WidgetActionCode) -> String'));
      expect(swift, contains('Image(systemName: cfg.symbol(act))'));
      expect(swift, contains('m["buttonIcons"] as? [String: Any]'));
      // Không dùng lại act.symbol trực tiếp ở nút (bỏ qua biểu tượng tuỳ chỉnh)
      expect(swift, isNot(contains('Image(systemName: act.symbol)')));
    });

    test('lưu & mở lại theo cỡ; biểu tượng / ID nút lạ bị lọc; Mặc định bỏ khoá', () {
      var p = withCfg(WidgetProfile.fresh(id: 'i'), WidgetSize.medium, (c) => c.withButtonIcon('expense', 'coffee').withButtonIcon('camera', 'nope'));
      expect(p.sizeConfig(WidgetSize.medium).buttonIcons, {'expense': 'coffee'});
      p = saveReload(p);
      expect(p.sizeConfig(WidgetSize.medium).buttonIcon('expense'), 'coffee');
      expect(p.sizeConfig(WidgetSize.large).buttonIcons, isEmpty);
      final dirty = WidgetSizeConfig.fromJson(
        {
          'buttonIcons': {'expense': 'cart', 'ghost': 'cart', 'income': 'xyz', 'camera': 3},
        },
        WidgetSize.medium,
        WidgetSizeConfig.fresh(WidgetSize.medium),
      );
      expect(dirty.buttonIcons, {'expense': 'cart'});
      expect(p.sizeConfig(WidgetSize.medium).withButtonIcon('expense', null).toJson().containsKey('buttonIcons'), isFalse);
      final l = resolveWidgetLayout(p, WidgetSize.medium, data: sample);
      expect(l.buttonIcon(0), 'coffee');
      expect(widgetButtonIcon('expense', 'coffee'), Icons.local_cafe_rounded);
      expect(widgetButtonIcon('expense', null), widgetActionIcon('expense'));
      expect(widgetButtonIcon('expense', 'bad'), widgetActionIcon('expense'));
    });

    testWidgets('preview vẽ biểu tượng đã chọn trên nút', (t) async {
      final p = withCfg(WidgetProfile.fresh(id: 'i'), WidgetSize.medium, (c) => c.withButtonIcon('camera', 'gift'));
      await t.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: WidgetPreviewCard(profile: p, size: WidgetSize.medium, data: sample),
          ),
        ),
      );
      expect(find.descendant(of: find.byKey(const ValueKey('wp-button3')), matching: find.byIcon(Icons.card_giftcard_rounded)), findsOneWidget);
      expect(t.takeException(), isNull);
    });
  });

  group('3. Kỳ thu/chi', () {
    test('kỳ lạ → tháng; lưu & mở lại; tháng không ghi khoá', () {
      expect(MoneyPeriod.of('decade'), MoneyPeriod.month);
      final p = saveReload(withCfg(WidgetProfile.fresh(id: 'k'), WidgetSize.medium, (c) => c.copyWith(moneyPeriod: MoneyPeriod.week)));
      expect(p.sizeConfig(WidgetSize.medium).moneyPeriod, MoneyPeriod.week);
      expect(p.sizeConfig(WidgetSize.large).moneyPeriod, MoneyPeriod.month);
      expect(WidgetSizeConfig.fresh(WidgetSize.medium).toJson().containsKey('moneyPeriod'), isFalse);
      expect(WidgetSizeConfig.fromJson({'moneyPeriod': 'x'}, WidgetSize.small, WidgetSizeConfig.fresh(WidgetSize.small)).moneyPeriod, MoneyPeriod.month);
    });

    test('resolver: nhãn & số theo kỳ; số dư không theo kỳ; thiếu kỳ → "Chưa đồng bộ" (không 0); ẩn tiền che cả trợ năng', () {
      WidgetProfile pick(String period, {WidgetKind kind = WidgetKind.overview}) =>
          withCfg(WidgetProfile.fresh(id: 'k', kind: kind), WidgetSize.medium, (c) => c.copyWith(moneyPeriod: period, showBalance: true));
      final week = resolveWidgetLayout(pick(MoneyPeriod.week), WidgetSize.medium, data: sample);
      expect([for (final c in week.cards) '${c.label}=${c.value}'], ['Chi tuần này=3.420.000 ₫', 'Thu tuần này=1.250.000 ₫']);
      expect(week.balance!.value, '41.746.372 ₫');
      expect(week.periodLabel, 'Tuần này');
      final year = resolveWidgetLayout(pick(MoneyPeriod.year), WidgetSize.medium, data: sample);
      expect(year.cards.first.label, 'Chi năm 2026');
      final today = resolveWidgetLayout(pick(MoneyPeriod.today), WidgetSize.medium, data: sample);
      expect(today.cards.last.value, '0 ₫', reason: '0 thật của kỳ vẫn hiện 0');

      final missing = resolveWidgetLayout(
        pick(MoneyPeriod.week),
        WidgetSize.medium,
        data: WidgetData(now: DateTime(2026, 12, 18), expense: '1 ₫', income: '2 ₫'),
      );
      expect(missing.cards.map((c) => c.value), everyElement(kWidgetNotSynced));
      expect(missing.cards.first.a11y, contains('chưa đồng bộ'));
      expect(missing.cards.first.missing, isTrue);

      final hidden = resolveWidgetLayout(pick(MoneyPeriod.week).copyWith(hideMoney: true), WidgetSize.medium, data: sample);
      expect(hidden.cards.map((c) => c.value), everyElement(kWidgetMasked));
      expect(hidden.cards.first.a11y, contains('đã ẩn'));

      // Tài chính: tiêu đề + chênh lệch theo kỳ; cỡ nhỏ: một chỉ số theo kỳ
      final fin = resolveWidgetLayout(
        withCfg(
          pick(MoneyPeriod.year, kind: WidgetKind.finance),
          WidgetSize.large,
          (c) => c.copyWith(moneyPeriod: MoneyPeriod.year).withOption('finance.net', true),
        ),
        WidgetSize.large,
        data: sample,
      );
      expect(fin.headline, 'Tài chính · Năm 2026');
      expect(fin.extras.first, 'Chênh lệch năm 2026: +7.470.000 ₫');
      final small = resolveWidgetLayout(
        withCfg(WidgetProfile.fresh(id: 's'), WidgetSize.small, (c) => c.copyWith(moneyPeriod: MoneyPeriod.today, moneyMetric: MoneyMetric.expense)),
        WidgetSize.small,
        data: sample,
      );
      expect(small.cards.single.label, 'Chi hôm nay');
    });

    test('payload: tuần / hôm nay / năm cùng nguồn Finance.totalsIn như Tổng quan, khoảng [from, until); ẩn tiền che', () {
      final acc = store.put(E.accounts, {'name': 'Ví', 'type': 1, 'currencyCode': 'VND', 'openingBalance': 0, 'includeInTotal': true})['id'];
      void tx(int type, num amount, DateTime at) =>
          store.put(E.transactions, {'type': type, 'amount': amount, 'currencyCode': 'VND', 'accountId': acc, 'occurredAt': at.toIso8601String()});
      final now = DateTime(2026, 12, 18, 9); // Thứ Sáu
      tx(TxType.expense, 100000, DateTime(2026, 12, 18, 8)); // hôm nay
      tx(TxType.expense, 50000, DateTime(2026, 12, 14, 8)); // Thứ Hai cùng tuần
      tx(TxType.income, 300000, DateTime(2026, 12, 13, 8)); // Chủ nhật tuần trước
      tx(TxType.expense, 70000, DateTime(2026, 3, 1, 8)); // đầu năm
      final payload = jsonDecode(buildHomeWidgetPayload(s, now: now)['widget_payload_v2'] as String) as Map;
      final periods = payload['periods'] as Map;
      expect(periods['today']['expense'], contains('100.000'));
      expect(periods['today']['income'], contains('0'));
      expect(periods['week']['expense'], contains('150.000'));
      expect(periods['week']['from'], '2026-12-14');
      expect(periods['week']['until'], '2026-12-21');
      expect(periods['year']['expense'], contains('220.000'));
      expect(periods['year']['income'], contains('300.000'));
      expect(periods['year']['label'], 'Năm 2026');
      // Cùng số với Finance.totalsIn trên khoảng của TimeConfig (ngày đầu tuần cấu hình)
      final f = Finance(store);
      final (wf, wu) = widgetPeriodRange(MoneyPeriod.week, f, TimeConfig.of(store), now);
      expect(periods['week']['expense'], f.money(f.totalsIn(wf, wu).expense));
      // WidgetData.fromStore dùng cùng hàm
      expect(WidgetData.fromStore(store, now: now).periods[MoneyPeriod.week]!.expense, periods['week']['expense']);

      // Ẩn tiền toàn app → che
      final s2 = store.all(E.appSettings).first;
      store.put(E.appSettings, {
        ...s2,
        'menuLayoutJson': jsonEncode({
          'home': {'hideMoney': true},
        }),
      });
      final hidden = jsonDecode(buildHomeWidgetPayload(s, now: now)['widget_payload_v2'] as String) as Map;
      expect(hidden['periods']['week']['expense'], '••••••');
    });

    test('Swift đọc periods + kiểm tra ngày trong [from, until) (quá kỳ → "Chưa đồng bộ"); nhãn kỳ; số dư không theo kỳ', () {
      expect(swift, contains('json?["periods"] as? [String: Any]'));
      expect(swift, contains('entry.dayKey >= from && entry.dayKey < until'));
      expect(swift, contains('static let periods = ["month", "week", "today", "year"]'));
      expect(swift, contains('(periodField("expense") ?? "Chưa đồng bộ")'));
      expect(swift, contains('Text("Tài chính · \\(periodLabel)")'));
    });
  });

  group('4. Thao tác của chức năng tắt / không có quyền', () {
    test('disabledIds theo registry; khách (chưa đăng nhập) không có Tin nhắn / Bảng tin', () {
      expect(WidgetActions.disabledIds((_) => true), isEmpty);
      final off = WidgetActions.disabledIds((f) => f != 'chat');
      expect(off, {'chat'});
      final guest = WidgetActions.disabledIds((fid) => featureById(fid)!.allowed(s.session));
      expect(guest, containsAll(['chat', 'feed', 'compose']));
      expect(guest, isNot(contains('expense')));
    });

    test('resolver: bỏ nút (không đích chết), vùng chạm / nền / mặc định loại về đích hợp lệ, nút có sẵn bị bỏ', () {
      var p = withCfg(
        WidgetProfile.fresh(id: 'd'),
        WidgetSize.medium,
        (c) => c
            .copyWith(quickActionIds: ['expense', 'chat', 'camera', 'event'], showBalance: true, defaultAction: () => 'feed')
            .withSlot(WidgetSlot.income, 'chat'),
      );
      final data = WidgetData(
        now: DateTime(2026, 12, 18),
        expense: '1 ₫',
        income: '2 ₫',
        balance: '3 ₫',
        disabledActions: const {'chat', 'feed', 'compose', 'accounts'},
      );
      final l = resolveWidgetLayout(p, WidgetSize.medium, data: data);
      expect([for (final b in l.buttons) b.actionId], ['expense', 'camera', 'event']);
      expect(l.notices.any((n) => n.contains('Đã ẩn 1 nút')), isTrue);
      expect(l.background.actionId, 'home', reason: 'đích nền feed bị tắt → mặc định của loại');
      expect(l.cards.firstWhere((c) => c.slot == WidgetSlot.income).tap.actionId, 'home');
      expect(l.balance!.tap.actionId, 'home', reason: 'Tài khoản tắt → đích nền');
      for (final r in l.regions) {
        expect(data.disabledActions, isNot(contains(r.tap.actionId)), reason: r.region);
      }

      // Loại có chức năng tắt: đích chính về Tổng quan; nút có sẵn bị bỏ
      p = WidgetProfile.fresh(id: 'f', kind: WidgetKind.finance).materialized();
      p = withCfg(p, WidgetSize.large, (c) => c.copyWith(showQuickActions: false));
      final fin = resolveWidgetLayout(
        p,
        WidgetSize.large,
        data: WidgetData(now: DateTime(2026, 12, 18), disabledActions: const {'transactions', 'income', 'expense'}),
      );
      expect(fin.background.actionId, 'home');
      expect(fin.builtIns, isEmpty);
      final streak = withCfg(
        WidgetProfile.fresh(id: 's', kind: WidgetKind.streak),
        WidgetSize.medium,
        (c) => c.copyWith(showQuickActions: false).withOption('streak.compose', true),
      );
      expect(
        resolveWidgetLayout(
          streak,
          WidgetSize.medium,
          data: WidgetData(now: DateTime(2026, 12, 18), disabledActions: const {'feed', 'compose'}),
        ).builtIns,
        isEmpty,
      );
      expect(
        resolveWidgetLayout(
          streak,
          WidgetSize.medium,
          data: WidgetData(now: DateTime(2026, 12, 18), disabledActions: const {'feed', 'compose'}),
        ).background.actionId,
        'home',
      );
    });

    test('payload ghi disabledActions theo quyền phiên; Swift bỏ nút / đích của chức năng tắt', () {
      final v2 = jsonDecode(buildHomeWidgetPayload(s)['widget_payload_v2'] as String) as Map;
      expect(v2['disabledActions'], containsAll(['chat', 'feed']));
      expect(v2['disabledActions'], isNot(contains('expense')));
      expect(swift, contains('json?["disabledActions"] as? [String]'));
      expect(swift, contains(r'.filter { enabled($0) }'));
      expect(swift, contains('if !enabled(kindPrimary) { return WidgetActionCode.home.url() }'));
      expect(swift, contains('let a = WidgetActionCode(rawValue: id), enabled(a) { return actionURL(a) }'));
    });
  });

  group('Preview & trình chỉnh sửa', () {
    testWidgets('preview Tổng hợp theo thứ tự: ngày yêu đặt sau lịch hẹn → dòng riêng; mặc định không có dòng riêng; không tràn', (t) async {
      Widget host(WidgetProfile p, WidgetSize size) => MaterialApp(
        home: Scaffold(
          body: Center(
            child: WidgetPreviewCard(profile: p, size: size, data: sample),
          ),
        ),
      );
      final base = WidgetProfile.fresh(id: 'pv');
      await t.pumpWidget(host(base, WidgetSize.medium));
      expect(find.byKey(const Key('wp-line-love')), findsNothing);
      for (final size in [WidgetSize.medium, WidgetSize.large]) {
        final p = withCfg(base, size, (c) => c.withSectionOrder(['quick', 'date', 'weather', 'agenda', 'love', 'money']));
        await t.pumpWidget(host(p, size));
        expect(t.takeException(), isNull, reason: size.id);
        expect(find.byKey(const Key('wp-line-love')), findsOneWidget, reason: size.id);
        // Hàng nút lên trên cùng: nút 1 nằm trên dòng ngày
        expect(t.getTopLeft(find.byKey(const ValueKey('wp-button1'))).dy, lessThan(t.getTopLeft(find.byKey(const ValueKey('wp-main'))).dy + 1));
      }
    });

    Future<WidgetEditorPageState> openEditor(WidgetTester t, WidgetProfile p) async {
      t.view.physicalSize = const Size(1200, 2600);
      t.view.devicePixelRatio = 1;
      addTearDown(t.view.reset);
      await t.pumpWidget(
        ProviderScope(
          child: MaterialApp(
            locale: const Locale('vi'),
            supportedLocales: const [Locale('vi')],
            localizationsDelegates: const [GlobalMaterialLocalizations.delegate, GlobalWidgetsLocalizations.delegate, GlobalCupertinoLocalizations.delegate],
            home: WidgetEditorPage(initial: p, isNew: true),
          ),
        ),
      );
      await t.pumpAndSettle();
      return t.state<WidgetEditorPageState>(find.byType(WidgetEditorPage));
    }

    testWidgets('trình chỉnh sửa: đổi thứ tự nhóm, biểu tượng nút, kỳ thu/chi; thao tác của chức năng tắt hiện mờ, không chọn được', (t) async {
      final st = await openEditor(t, WidgetProfile.fresh(id: 'ed'));

      // Kỳ thu/chi
      await t.tap(find.descendant(of: find.byKey(const Key('we-period')), matching: find.text('Tuần này')));
      await t.pumpAndSettle();
      expect(st.draft.sizeConfig(WidgetSize.medium).moneyPeriod, MoneyPeriod.week);
      expect(resolveWidgetLayout(st.draft, WidgetSize.medium, data: sample).cards.first.label, 'Chi tuần này');

      // Biểu tượng nút 1
      await t.ensureVisible(find.byKey(const Key('we-btn-icon-0'), skipOffstage: false));
      await t.tap(find.byKey(const Key('we-btn-icon-0')));
      await t.pumpAndSettle();
      await t.tap(find.byKey(const Key('we-icon-coffee')));
      await t.pumpAndSettle();
      expect(st.draft.sizeConfig(WidgetSize.medium).buttonIcons, {'expense': 'coffee'});

      // Thứ tự nhóm: đưa "Ngày yêu" xuống dưới "Lịch hẹn"
      await t.ensureVisible(find.byKey(const Key('we-order-tile'), skipOffstage: false));
      await t.tap(find.byKey(const Key('we-order-tile')));
      await t.pumpAndSettle();
      await t.ensureVisible(find.byKey(const Key('we-order-down-love'), skipOffstage: false));
      await t.tap(find.byKey(const Key('we-order-down-love')));
      await t.pumpAndSettle();
      expect(st.draft.sizeConfig(WidgetSize.medium).sectionOrder, ['date', 'weather', 'agenda', 'love', 'money', 'quick']);
      expect(st.draft.sizeConfig(WidgetSize.large).sectionOrder, isNull, reason: 'riêng từng cỡ');
      await t.tap(find.byKey(const Key('we-order-reset')));
      await t.pumpAndSettle();
      expect(st.draft.sizeConfig(WidgetSize.medium).sectionOrder, isNull);

      // Khách chưa đăng nhập: Tin nhắn không có quyền → mục tìm kiếm mờ, chạm không chọn
      // Từ de7e3bc: chạm chính dòng nút mở bảng chọn rộng có ô tìm (bỏ nút kính lúp riêng)
      await t.ensureVisible(find.byKey(const Key('we-btn-1'), skipOffstage: false));
      await t.pump(); // vị trí cuộn mới chỉ có hiệu lực sau một khung hình
      // Đưa dòng nút ra giữa vùng cuộn (mép trên bị preview ghim che)
      await Scrollable.ensureVisible(t.element(find.byKey(const Key('we-btn-1'))), alignment: 0.5);
      await t.pumpAndSettle();
      await t.tap(find.byKey(const Key('we-btn-1')));
      await t.pumpAndSettle();
      await t.enterText(find.byKey(const Key('we-pick-search')), 'tin nhắn');
      await t.pumpAndSettle();
      expect(t.widget<ListTile>(find.byKey(const Key('we-pick-chat'))).enabled, isFalse);
      await t.tap(find.byKey(const Key('we-pick-chat')));
      await t.pumpAndSettle();
      expect(find.byKey(const Key('we-pick-chat')), findsOneWidget, reason: 'không đóng hộp thoại, không chọn');
      await t.tap(find.byTooltip('Đóng').last);
      await t.pumpAndSettle();
      expect(st.draft.sizeConfig(WidgetSize.medium).quickActionIds, isNot(contains('chat')));

      // Đã có nút không khả dụng trong cấu hình (VD từ máy khác) → cảnh báo, "Dữ liệu của tôi" bỏ nút đó
      st.setButton(1, 'chat');
      await t.pumpAndSettle();
      expect(find.byKey(const Key('we-btn-off'), skipOffstage: false), findsOneWidget);
      expect(st.dataFor().disabledActions, isEmpty, reason: 'Mẫu minh hoạ đủ nút');
      st.sampleData = false;
      final mine = resolveWidgetLayout(st.draft, WidgetSize.medium, data: st.dataFor());
      expect([for (final b in mine.buttons) b.actionId], isNot(contains('chat')));
    });
  });
}
