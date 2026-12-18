// Widget V3 — phần còn thiếu của mục 5 kế hoạch: loại nội dung theo cỡ, vùng chạm ngày / thời tiết / ngày yêu / lịch hẹn,
// giao diện (cỡ chữ, mật độ, màu nhấn, độ phủ) và tuỳ chọn theo loại (bảng 5.2). Kiểm tra nâng cấp cấu hình cũ, lưu / mở lại,
// hàm giải quyết bố cục, URI từng vùng, payload App Group và đối chiếu Dart ↔ Swift.
import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hive_ce/hive.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'package:lht_money/data/background.dart';
import 'package:lht_money/data/local_store.dart';
import 'package:lht_money/data/widget_config.dart';
import 'package:lht_money/data/widget_layout.dart';
import 'package:lht_money/features/widget_preview.dart';
import 'package:lht_money/providers.dart';

void main() {
  late LocalStore store;
  late Services s;
  late Directory dir;
  final sample = WidgetData.sample();
  final swift = File('ios/LHTWidget/LHTWidget.swift').readAsStringSync();
  final fx = jsonDecode(File('test/fixtures/widget_v3_profiles.json').readAsStringSync()) as Map<String, dynamic>;
  final fxProfiles = [for (final m in fx['profiles'] as List) WidgetProfile.fromJson(Map<String, dynamic>.from(m as Map))];
  // Cấu hình trước bản bổ sung này (không có khoá mới)
  final oldProfiles = fxProfiles.where((p) => p.id != 'v3-gaps').toList();

  setUpAll(() => initializeDateFormatting('vi'));
  setUp(() async {
    dir = await Directory.systemTemp.createTemp('lht_widget_gaps');
    Hive.init(dir.path);
    store = LocalStore();
    await store.initForTest(filesDir: '${dir.path}/f');
    s = Services.forTest(store);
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

  /// Ảnh chụp bố cục đã giải quyết (để so "hiển thị y như trước").
  Map<String, Object?> snap(ResolvedWidgetLayout l) => {
    'kind': l.kind.id,
    'bg': l.background.uri.toString(),
    'main': l.mainTap.uri.toString(),
    'headline': l.headline,
    'detail': l.detail,
    'agenda': l.agenda,
    'balance': l.balance?.value,
    'cards': [for (final c in l.cards) '${c.slot.id}=${c.value}'],
    'buttons': [for (final b in l.buttons) b.uri.toString()],
    'columns': l.columns,
    'builtIns': [for (final b in l.builtIns) b.actionId],
    'extras': l.extras,
    'sub': {for (final e in l.subTaps.entries) e.key.id: e.value.uri.toString()},
    'overlay': l.style.overlayFor(l.kind),
    'font': l.style.font.factor,
    'density': l.style.density.spacing,
    'accent': l.style.accent,
  };

  group('Nâng cấp: cấu hình cũ hiển thị y như trước', () {
    test('profile cũ / bản trung gian: loại theo cỡ = loại chung, giao diện mặc định, vùng con theo vùng chính, JSON không thêm khoá', () {
      for (final p in oldProfiles) {
        for (final size in WidgetSize.values) {
          final l = resolveWidgetLayout(p, size, data: sample);
          final why = '${p.id}/${size.id}';
          expect(p.kindFor(size), p.kind, reason: why);
          expect(l.kind, p.kind, reason: why);
          expect(l.style.isDefault, isTrue, reason: why);
          expect(l.style.overlayFor(l.kind), p.kind == WidgetKind.overview ? 0 : 0.32, reason: why);
          for (final t in l.subTaps.values) {
            expect(t, l.mainTap, reason: '$why: vùng con chưa gán → đích vùng chính (đích cũ)');
          }
          expect(l.cards.map((c) => c.value).every((v) => !v.contains('tr')), isTrue, reason: '$why: số đầy đủ');
          expect(l.showButtonLabels, isTrue, reason: why);
        }
        final json = p.toJson();
        for (final s in (json['sizes'] as Map? ?? const {}).values) {
          for (final k in ['kind', 'style', 'options', 'incomeFirst', 'compactMoney', 'buttonLabels', 'templateId']) {
            expect((s as Map).containsKey(k), isFalse, reason: '${p.id}: $k');
          }
        }
      }
    });

    test('mở trình chỉnh sửa (materialized) và lưu không đổi gì → bố cục từng cỡ giống hệt bản cũ', () {
      for (final p in oldProfiles) {
        final round = saveReload(p.materialized());
        for (final size in WidgetSize.values) {
          expect(
            snap(resolveWidgetLayout(round, size, data: sample)),
            snap(resolveWidgetLayout(p, size, data: sample)),
            reason: '${p.id}/${size.id}',
          );
        }
      }
    });

    test('bản trung gian có `kind` ở cấp profile không bị hiểu nhầm thành loại riêng của cỡ', () {
      final p = WidgetProfile.fromJson({'id': 'x', 'kind': 'weather', 'moneyMetric': 'balance'});
      for (final size in WidgetSize.values) {
        expect(p.sizes[size]!.kind, isNull);
        expect(p.kindFor(size), WidgetKind.weather);
      }
      expect(swift, contains('if perSize, let k = m["kind"] as? String'));
      expect(swift, contains('perSize: false)'));
    });
  });

  group('Loại nội dung theo cỡ', () {
    test('fixture dùng chung v3-gaps: loại từng cỡ, thứ tự thẻ, nhãn nút, giao diện, URI vùng ngày / lịch hẹn', () {
      final p = fxProfiles.firstWhere((x) => x.id == 'v3-gaps');
      final expected = (fx['expected'] as Map)['v3-gaps'] as Map;
      for (final size in WidgetSize.values) {
        final e = expected[size.id] as Map;
        final l = resolveWidgetLayout(p, size, data: sample);
        expect(l.kind.id, e['kind'], reason: size.id);
        expect([for (final b in l.buttons) b.actionId], e['buttons'], reason: size.id);
        expect([for (final c in l.cards) c.slot.id], e['money'], reason: size.id);
        expect(l.balance != null, e['balance'], reason: size.id);
        expect(l.background.actionId, e['background'], reason: size.id);
      }
      final m = resolveWidgetLayout(p, WidgetSize.medium, data: sample);
      expect(m.buttonLabel(2), 'Bill');
      expect(m.cards.first.value, '16.3tr');
      expect(m.style.toJson(), {'font': 'large', 'density': 'compact', 'accent': 'sky', 'overlay': 15});
      final uris = fx['uris'] as Map;
      final l = resolveWidgetLayout(p, WidgetSize.large, data: sample);
      expect(l.subTaps[WidgetSlot.date]!.uri.toString(), uris['v3-gaps.large.date']);
      expect(l.subTaps[WidgetSlot.agenda]!.uri.toString(), uris['v3-gaps.large.agenda']);
      expect(l.mainTap.uri.toString(), uris['v3-gaps.large.main']);
      expect(l.agenda, hasLength(4), reason: 'Số dòng tối đa 5, mẫu có 4 lịch');
    });

    test('đổi loại cỡ vừa → cỡ nhỏ / lớn giữ loại; hai khối, giao diện và tuỳ chọn giữ nguyên; lưu & mở lại đúng', () {
      var p = WidgetProfile.fresh(id: 'k', kind: WidgetKind.overview);
      p = withCfg(p, WidgetSize.medium, (c) => c.copyWith(style: const WidgetStyle(accent: WidgetAccent.sky)).withOption('weather.minMax', true));
      final before = p.sizeConfig(WidgetSize.medium);
      p = p.withKind(WidgetSize.medium, WidgetKind.weather);
      expect(p.kindFor(WidgetSize.medium), WidgetKind.weather);
      expect(p.kindFor(WidgetSize.small), WidgetKind.overview);
      expect(p.kindFor(WidgetSize.large), WidgetKind.overview);
      expect(p.kind, WidgetKind.weather, reason: 'loại chung = loại cỡ vừa (danh sách / Android)');
      final after = p.sizeConfig(WidgetSize.medium);
      expect(after.quickActionIds, before.quickActionIds);
      expect(after.showMoneyBlock, before.showMoneyBlock);
      expect(after.style.accent, WidgetAccent.sky);

      final round = saveReload(p);
      expect([for (final s in WidgetSize.values) round.kindFor(s)], [WidgetKind.overview, WidgetKind.weather, WidgetKind.overview]);
      expect(resolveWidgetLayout(round, WidgetSize.medium, data: sample).kind, WidgetKind.weather);
      // Tắt hai khối (cỡ vừa không còn chật) → dòng phụ hiện Cao / thấp theo tuỳ chọn Thời tiết của cỡ vừa
      final open = withCfg(round, WidgetSize.medium, (c) => c.copyWith(showQuickActions: false, showMoneyBlock: false));
      expect(resolveWidgetLayout(open, WidgetSize.medium, data: sample).detail, contains('16° / 13°'));
      expect(resolveWidgetLayout(round, WidgetSize.large, data: sample).kind, WidgetKind.overview);

      // Đổi lại Tổng hợp rồi về Thời tiết: tuỳ chọn của loại cũ còn nguyên
      final back = round.withKind(WidgetSize.medium, WidgetKind.overview).withKind(WidgetSize.medium, WidgetKind.weather);
      expect(back.sizeConfig(WidgetSize.medium).flag('weather.minMax'), isTrue);
    });

    test('lịch âm theo loại CỦA CỠ; đích nền theo loại của cỡ', () {
      final p = WidgetProfile.fresh(id: 'l', kind: WidgetKind.weather).withKind(WidgetSize.large, WidgetKind.schedule);
      expect(resolveWidgetLayout(p, WidgetSize.medium, data: sample).lunar, isNull);
      expect(resolveWidgetLayout(p, WidgetSize.large, data: sample).lunar, isNotNull);
      expect(resolveWidgetLayout(p, WidgetSize.large, data: sample).background.actionId, 'schedule');
      expect(resolveWidgetLayout(p, WidgetSize.medium, data: sample).background.actionId, 'weather');
    });
  });

  group('Vùng chạm ngày / thời tiết / ngày yêu / lịch hẹn', () {
    test('gán đích riêng → URI đúng, mỗi URI đúng một homeWidget; lưu & mở lại giữ; cỡ nhỏ vẫn một đích', () {
      var p = WidgetProfile.fresh(id: 't');
      p = withCfg(
        p,
        WidgetSize.medium,
        (c) => c
            .withSlot(WidgetSlot.date, 'schedule')
            .withSlot(WidgetSlot.weather, 'weather')
            .withSlot(WidgetSlot.love, 'love')
            .withSlot(WidgetSlot.agenda, 'event')
            .copyWith(showQuickActions: false, showMoneyBlock: false),
      );
      p = saveReload(p);
      final l = resolveWidgetLayout(p, WidgetSize.medium, data: sample);
      final uris = {for (final r in l.regions) r.region: r.tap.uri.toString()};
      expect(uris['date'], 'lhtmoney://schedule/open?homeWidget');
      expect(uris['weather'], 'lhtmoney://weather?homeWidget');
      expect(uris['love'], 'lhtmoney://love?homeWidget');
      expect(uris['agenda'], 'lhtmoney://schedule/add?homeWidget');
      expect(uris['main'], 'lhtmoney://home?homeWidget');
      expect(uris['background'], 'lhtmoney://home?homeWidget');
      for (final u in uris.values) {
        expect(RegExp('homeWidget').allMatches(u), hasLength(1), reason: u);
      }
      final small = resolveWidgetLayout(p, WidgetSize.small, data: sample);
      expect(small.regions, hasLength(1));
      expect(small.subTaps, isEmpty);
    });

    test('chưa gán → theo "Nội dung chính"; vùng ẩn (thời tiết tắt / thiếu) không có vùng chạm; Lịch trình chỉ có ngày + lịch hẹn', () {
      var p = withCfg(WidgetProfile.fresh(id: 'u'), WidgetSize.large, (c) => c.withSlot(WidgetSlot.main, 'stats'));
      var l = resolveWidgetLayout(p, WidgetSize.large, data: sample);
      expect(l.subTaps[WidgetSlot.date]!.actionId, 'stats');
      expect(l.subTaps[WidgetSlot.agenda]!.actionId, 'stats');
      p = p.copyWith(showWeatherOnOverview: false);
      l = resolveWidgetLayout(p, WidgetSize.large, data: WidgetData.sample(scenario: 3));
      expect(l.subTaps.containsKey(WidgetSlot.weather), isFalse);
      expect(l.subTaps.containsKey(WidgetSlot.love), isFalse);
      final sch = resolveWidgetLayout(p.withKind(WidgetSize.large, WidgetKind.schedule), WidgetSize.large, data: sample);
      expect(sch.subTaps.keys.toSet(), {WidgetSlot.date, WidgetSlot.agenda});
      expect(widgetSubSlots(WidgetKind.jars), isEmpty);
    });

    test('đích lạ bị lọc khi đọc', () {
      final c = WidgetSizeConfig.fromJson(
        {
          'tapActionBySlot': {'date': 'schedule', 'weather': 'http://x', 'nope': 'home'},
        },
        WidgetSize.medium,
        const WidgetSizeConfig(),
      );
      expect(c.tapActionBySlot, {'date': 'schedule'});
    });

    testWidgets('Thử chạm trên preview: vùng ngày đã gán báo đúng đích', (t) async {
      final p = withCfg(WidgetProfile.fresh(id: 'v'), WidgetSize.large, (c) => c.withSlot(WidgetSlot.date, 'schedule'));
      String? hit;
      await t.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: WidgetPreviewCard(
              profile: p,
              size: WidgetSize.large,
              data: sample,
              mode: WidgetPreviewMode.tryTap,
              onRegionTap: (r, tap) => hit = '$r:${tap.actionId}',
            ),
          ),
        ),
      );
      await t.tap(find.byKey(const ValueKey('wp-date')));
      expect(hit, 'date:schedule');
    });
  });

  test('kịch bản dữ liệu mẫu: 1 lịch, tháng âm nhuận (nhãn "nhuận" từ LunarCalendar)', () {
    expect(WidgetData.sampleScenarios, hasLength(6));
    expect(WidgetData.sample(scenario: 4).events, hasLength(1));
    final leap = WidgetData.sample(scenario: 5);
    expect(leap.lunarShort, contains('nhuận'));
    expect(leap.lunarLabel, contains('nhuận'));
  });

  group('Giao diện theo cỡ', () {
    test('mặc định không ghi khoá style; lưu & mở lại; độ phủ giới hạn 0–60; màu nhấn lạ bị bỏ', () {
      expect(const WidgetSizeConfig().toJson().containsKey('style'), isFalse);
      const st = WidgetStyle(font: WidgetFontScale.large, density: WidgetDensity.compact, accent: WidgetAccent.gold, overlay: 45);
      final p = saveReload(withCfg(WidgetProfile.fresh(id: 's'), WidgetSize.large, (c) => c.copyWith(style: st)));
      final got = p.sizeConfig(WidgetSize.large).style;
      expect(got.toJson(), st.toJson());
      expect(p.sizeConfig(WidgetSize.medium).style.isDefault, isTrue, reason: 'cỡ khác độc lập');
      expect(WidgetStyle.fromJson({'overlay': 95, 'accent': 'neon', 'font': 'huge'}).toJson(), {'font': 'normal', 'density': 'normal', 'overlay': 60});
      expect(resolveWidgetLayout(p, WidgetSize.large, data: sample).style.overlayFor(WidgetKind.overview), 0.45);
    });

    test('Swift khớp hệ số cỡ chữ, mật độ, màu nhấn, độ phủ mặc định', () {
      for (final a in WidgetAccent.values) {
        String hex(int v) => '0x${v.toRadixString(16).toUpperCase().padLeft(8, '0')}';
        expect(swift, contains('"${a.id}": (${hex(a.darkHex)}, ${hex(a.lightHex)})'), reason: a.id);
      }
      expect(swift, contains('font == "small" ? 0.9 : (font == "large" ? 1.12 : 1.0)'));
      expect(WidgetFontScale.small.factor, 0.9);
      expect(WidgetFontScale.large.factor, 1.12);
      expect(swift, contains('density == "compact" ? 0.7 : (density == "roomy" ? 1.3 : 1.0)'));
      expect(WidgetDensity.compact.spacing, 0.7);
      expect(WidgetDensity.roomy.spacing, 1.3);
      expect(swift, contains('density == "roomy" ? 4 : 0'));
      expect(swift, contains('return kind == .overview ? 0 : 0.32'));
      expect(swift, contains('.modifier(WidgetBackgroundCompat(overlay: cfg.style.overlayFor(kind), palette: p))'));
      expect(swift, contains('.withAccent(cfg.style.accent)'));
    });

    testWidgets('preview vẽ được mọi tổ hợp giao diện × 3 cỡ không tràn', (t) async {
      for (final f in WidgetFontScale.values) {
        for (final d in WidgetDensity.values) {
          for (final size in WidgetSize.values) {
            final p = withCfg(
              WidgetProfile.fresh(id: 'p'),
              size,
              (c) => c.copyWith(
                style: WidgetStyle(font: f, density: d, accent: WidgetAccent.rose, overlay: 60),
                showBalance: true,
              ),
            );
            await t.pumpWidget(
              MaterialApp(
                home: Scaffold(
                  body: WidgetPreviewCard(profile: p, size: size, data: WidgetData.sample(scenario: 2)),
                ),
              ),
            );
            expect(t.takeException(), isNull, reason: '${f.id}/${d.id}/${size.id}');
          }
        }
      }
    });
  });

  group('Tuỳ chọn theo loại (bảng 5.2)', () {
    test('lưu & mở lại; giá trị mặc định không ghi khoá; khoá lạ / sai kiểu bị bỏ', () {
      var c = const WidgetSizeConfig().withOption('schedule.lines', '5').withOption('weather.minMax', true).withOption('love.name', true);
      expect(c.options, {'schedule.lines': '5', 'weather.minMax': true});
      c = c.withOption('schedule.lines', '9'); // ngoài danh sách → bỏ qua
      expect(c.option('schedule.lines'), '5');
      final back = WidgetSizeConfig.fromJson(
        {
          ...c.toJson(),
          'options': {...c.options, 'x.y': true, 'jars.deposit': 'yes'},
        },
        WidgetSize.large,
        const WidgetSizeConfig(),
      );
      expect(back.options, {'schedule.lines': '5', 'weather.minMax': true});
    });

    test('Lịch trình: ẩn đã qua, ưu tiên sắp tới, ẩn giờ / tiêu đề, số dòng tối đa (lớn)', () {
      final data = WidgetData(
        now: DateTime(2026, 12, 14, 12),
        events: const [('08:00', 'Sáng'), ('09:30', 'Họp'), ('14:00', 'Chiều'), ('19:00', 'Tối'), ('20:00', 'Khuya'), ('21:00', 'Đêm')],
      );
      var p = WidgetProfile.fresh(id: 'sch', kind: WidgetKind.schedule);
      p = withCfg(p, WidgetSize.large, (c) => c.copyWith(showQuickActions: false, showMoneyBlock: false));
      ResolvedWidgetLayout lay() => resolveWidgetLayout(p, WidgetSize.large, data: data);
      expect(lay().agenda, ['08:00 · Sáng', '09:30 · Họp', '14:00 · Chiều · +3'], reason: 'mặc định 3 dòng như trước');
      p = withCfg(p, WidgetSize.large, (c) => c.withOption('schedule.hidePast', true));
      expect(lay().agenda.first, '14:00 · Chiều');
      p = withCfg(p, WidgetSize.large, (c) => c.withOption('schedule.hidePast', false).withOption('schedule.upcoming', true).withOption('schedule.lines', '5'));
      expect(lay().agenda, ['14:00 · Chiều', '19:00 · Tối', '20:00 · Khuya', '21:00 · Đêm', '08:00 · Sáng · +1']);
      p = withCfg(p, WidgetSize.large, (c) => c.withOption('schedule.time', false).withOption('schedule.titles', false).withOption('schedule.lines', '1'));
      expect(lay().agenda, ['Có lịch trình · +5']);
    });

    test('Thời tiết, Ngày yêu, Chuỗi, Hũ, Tài chính: dòng phụ và nút có sẵn theo tuỳ chọn', () {
      ResolvedWidgetLayout lay(WidgetKind k, WidgetSize size, WidgetSizeConfig Function(WidgetSizeConfig c) f, {WidgetData? data, bool hide = false}) {
        final p = withCfg(
          WidgetProfile.fresh(id: k.id, kind: k).copyWith(hideMoney: hide),
          size,
          (c) => f(c.copyWith(showQuickActions: false, showMoneyBlock: false)),
        );
        return resolveWidgetLayout(p, size, data: data ?? sample);
      }

      expect(lay(WidgetKind.weather, WidgetSize.large, (c) => c.withOption('weather.temp', false)).headline, 'Hà Nội');
      expect(lay(WidgetKind.weather, WidgetSize.large, (c) => c.withOption('weather.cond', false).withOption('weather.minMax', true)).detail, '16° / 13°');
      expect(lay(WidgetKind.love, WidgetSize.large, (c) => c.withOption('love.name', false)).detail, 'Bên nhau');
      expect(lay(WidgetKind.love, WidgetSize.large, (c) => c).extras, ['1000 ngày · còn 22 ngày']);
      expect(lay(WidgetKind.love, WidgetSize.large, (c) => c.withOption('love.milestone', false)).extras, isEmpty);
      final streak = lay(WidgetKind.streak, WidgetSize.medium, (c) => c.withOption('streak.compose', true).withOption('streak.longest', false));
      expect(streak.detail, isNull);
      expect(streak.builtIns.single.uri.toString(), 'lhtmoney://feed/compose?homeWidget');
      final jar = lay(WidgetKind.jars, WidgetSize.large, (c) => c.withOption('jars.remaining', true).withOption('jars.progress', false));
      expect(jar.extras, ['Mục tiêu 5.000.000 ₫', 'Còn thiếu 1.900.000 ₫']);
      expect(jar.showProgress, isFalse);
      expect(jar.builtIns.single.uri.toString(), 'lhtmoney://jars/deposit?id=sample-jar&homeWidget');
      expect(lay(WidgetKind.jars, WidgetSize.large, (c) => c.withOption('jars.deposit', false)).builtIns, isEmpty);
      expect(lay(WidgetKind.jars, WidgetSize.large, (c) => c.withOption('jars.remaining', true), hide: true).extras, ['Mục tiêu ••••••', 'Còn thiếu ••••••']);
      // Chênh lệch tháng là dòng riêng (thu − chi THÁNG), không thay số dư; ẩn tiền → che
      final fin = lay(WidgetKind.finance, WidgetSize.large, (c) => c.withOption('finance.net', true).copyWith(showBalance: true));
      expect(fin.extras, ['Chênh lệch tháng: -1.223.623 ₫']);
      expect(fin.balance!.value, '41.746.372 ₫');
      expect(fin.showChart, isTrue);
      expect(lay(WidgetKind.finance, WidgetSize.large, (c) => c.withOption('finance.net', true), hide: true).extras, ['Chênh lệch tháng: ••••••']);
      expect(lay(WidgetKind.finance, WidgetSize.large, (c) => c.withOption('finance.chart', false)).showChart, isFalse);
      expect(lay(WidgetKind.finance, WidgetSize.large, (c) => c.withOption('finance.net', true), data: WidgetData.sample(scenario: 3)).extras, [
        'Chênh lệch tháng: Chưa đồng bộ',
      ], reason: 'thiếu dữ liệu ≠ 0');
      expect(lay(WidgetKind.overview, WidgetSize.large, (c) => c.withOption('overview.agenda', false)).agenda, isEmpty);
    });

    test('Thao tác nhanh: kiểu xếp, nhãn, nhãn ngắn tuỳ chỉnh (lọc ≤ 12 ký tự)', () {
      var p = WidgetProfile.fresh(id: 'q', kind: WidgetKind.quickActions);
      p = withCfg(p, WidgetSize.large, (c) => c.copyWith(showMoneyBlock: false));
      expect(resolveWidgetLayout(p, WidgetSize.large, data: sample).columns, 2, reason: 'mặc định 2 × 2 như mẫu cũ (Swift)');
      p = withCfg(p, WidgetSize.large, (c) => c.withOption('quick.layout', 'row'));
      expect(resolveWidgetLayout(p, WidgetSize.large, data: sample).columns, 4);
      p = withCfg(p, WidgetSize.large, (c) => c.withOption('quick.labels', false).withButtonLabel('camera', 'Quét bill\nnhanh lắm luôn'));
      p = saveReload(p);
      final l = resolveWidgetLayout(p, WidgetSize.large, data: sample);
      expect(l.showButtonLabels, isFalse);
      expect(l.buttonLabel(2), 'Quét bill nh');
      expect(p.sizeConfig(WidgetSize.large).withButtonLabel('camera', '').buttonLabels, isEmpty);
      expect(p.sizeConfig(WidgetSize.medium).buttonLabels, isEmpty, reason: 'cỡ khác độc lập');
    });

    test('Đổi vị trí thu/chi + số rút gọn (trợ năng vẫn đọc số đầy đủ); 4 tổ hợp số dư × thu chi vẫn đúng', () {
      for (final bal in [false, true]) {
        for (final mon in [false, true]) {
          var p = WidgetProfile.fresh(id: 'm');
          p = withCfg(p, WidgetSize.medium, (c) => c.copyWith(showBalance: bal, showMoneyBlock: mon, incomeFirst: true, compactMoney: true));
          p = saveReload(p);
          final l = resolveWidgetLayout(p, WidgetSize.medium, data: sample);
          expect(l.buttons, hasLength(4), reason: '$bal/$mon');
          expect(l.balance != null, bal);
          expect([for (final c in l.cards) c.slot.id], mon ? ['income', 'expense'] : <String>[]);
          if (bal) {
            expect(l.balance!.value, '41.7tr');
            expect(l.balance!.a11y, 'Số dư hiện tại: 41.746.372 ₫');
            expect(l.balance!.tap.actionId, 'accounts');
          }
        }
      }
    });

    test('Swift có cùng khoá + mặc định tuỳ chọn, cùng khoá vùng chạm và đọc các khoá mới', () {
      for (final o in WidgetOptions.all) {
        if (o.isBool) {
          expect(swift, contains('"${o.key}": ${o.defaultValue}'), reason: o.key);
        } else {
          final choices = o.choices!.map((c) => '"$c"').join(', ');
          expect(swift, contains('"${o.key}": ("${o.defaultValue}", [$choices])'), reason: o.key);
        }
      }
      final boolCount = RegExp(r'^\s+"\w+\.\w+": (true|false),?$', multiLine: true).allMatches(swift).length;
      expect(boolCount, WidgetOptions.all.where((o) => o.isBool).length, reason: 'không có khoá thừa bên Swift');
      final slots = RegExp(r'static let slots = \[([^\]]*)\]').firstMatch(swift)!.group(1)!;
      expect(RegExp(r'"(\w+)"').allMatches(slots).map((m) => m.group(1)).toList(), [for (final s in WidgetSlot.values) s.id]);
      for (final key in ['kind', 'style', 'options', 'incomeFirst', 'compactMoney', 'buttonLabels', 'font', 'density', 'accent', 'overlay']) {
        expect(swift, contains('"$key"'), reason: key);
      }
      for (final slot in ['date', 'weather', 'love', 'agenda']) {
        expect(swift, contains('part("$slot")'), reason: slot);
      }
      for (final key in ['monthExpenseShort', 'monthIncomeShort', 'totalBalanceShort', 'monthNet', 'monthNetShort', 'remainingText']) {
        expect(swift, contains('"$key"'), reason: key);
      }
      // Chỉ tách vùng con khi đã gán riêng — không lồng Link
      expect(swift, contains('private var splitMain: Bool'));
      expect(swift, contains('private var mainURL: URL? { splitMain ? nil : slotURL("main") }'));
      expect(swift, contains('tappable(mainURL)'));
      // Nhãn nút / nhãn trợ năng: nhãn ngắn tuỳ chỉnh chỉ ở chữ hiển thị, VoiceOver giữ nhãn đầy đủ
      expect(swift, contains('Text(cfg.label(act))'));
      expect(swift, contains('.accessibilityLabel(act.a11y)'));
    });
  });

  group('Payload App Group', () {
    test('ghi số rút gọn / chênh lệch; profile mang cấu hình cỡ mới (loại, giao diện, tuỳ chọn)', () {
      final p = withCfg(
        WidgetProfile.fresh(id: 'pay').withKind(WidgetSize.large, WidgetKind.jars),
        WidgetSize.large,
        (c) => c.copyWith(style: const WidgetStyle(density: WidgetDensity.roomy), compactMoney: true).withOption('jars.remaining', true),
      );
      WidgetConfigStore.save(store, [p]);
      final v2 = jsonDecode(buildHomeWidgetPayload(s)['widget_payload_v2'] as String) as Map<String, dynamic>;
      expect(v2['overview']['monthExpenseShort'], isA<String>());
      expect(v2['finance']['monthNet'], isA<String>());
      final large = (v2['profiles'] as List).single['sizes']['large'] as Map;
      expect(large['kind'], 'jars');
      expect(large['style'], {'font': 'normal', 'density': 'roomy'});
      expect(large['options'], {'jars.remaining': true});
      expect(large['compactMoney'], isTrue);
    });

    test('khoá cho Android được ghi chú trong background.dart', () {
      final src = File('lib/data/background.dart').readAsStringSync();
      for (final k in ['tapActionBySlot', 'style?', 'options?', 'compactMoney?', 'monthNetShort', 'remainingText', 'date|weather|love|agenda']) {
        expect(src, contains(k), reason: k);
      }
    });
  });
}
