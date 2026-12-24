// Hàm giải quyết bố cục widget (Dart) — ma trận 8 loại × 3 cỡ × 5 nền × các tổ hợp khối được hỗ trợ,
// và bản xem trước Flutter vẽ đủ ma trận không tràn khung.
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:lht_money/data/widget_actions.dart';
import 'package:lht_money/data/widget_config.dart';
import 'package:lht_money/data/widget_layout.dart';
import 'package:lht_money/features/widget_preview.dart';

/// Các tổ hợp khối hỗ trợ cho một cỡ.
Map<String, WidgetSizeConfig> combos(WidgetSize size) => {
  'legacy': const WidgetSizeConfig(), // thay bằng legacy theo loại khi dựng profile
  'fresh': WidgetSizeConfig.fresh(size),
  'all-on-8': WidgetSizeConfig.fresh(size).copyWith(
    showBalance: true,
    quickActionIds: const ['expense', 'income', 'camera', 'scan', 'event', 'grocery', 'chat', 'jarDeposit'],
    quickPlacement: QuickPlacement.above,
  ),
  'balance-only': WidgetSizeConfig.fresh(size)
      .copyWith(showBalance: true, showMoneyBlock: false, moneyMetric: size == WidgetSize.small ? MoneyMetric.balance : null),
  'all-off': WidgetSizeConfig.fresh(size).copyWith(showBalance: false, showMoneyBlock: false, showQuickActions: false),
  'buttons-only': WidgetSizeConfig.fresh(size).copyWith(showMoneyBlock: false),
};

WidgetProfile profileFor(WidgetKind k, WidgetThemeId th, WidgetSize size, String combo) {
  final base = WidgetProfile(id: 'm', name: 'M', kind: k, theme: th, jarId: 'sample-jar');
  if (combo == 'legacy') return base;
  return base.materialized().withSize(size, combos(size)[combo]!);
}

void main() {
  final datasets = {
    'sample': WidgetData.sample(),
    'empty': WidgetData.sample(scenario: 1),
    'long': WidgetData.sample(scenario: 2),
    'missing': WidgetData.sample(scenario: 3),
  };

  test('ma trận 8 loại × 3 cỡ × 5 nền × 6 tổ hợp × 4 bộ dữ liệu: bất biến bố cục', () {
    var cases = 0;
    for (final k in WidgetKind.values) {
      for (final size in WidgetSize.values) {
        for (final th in WidgetThemeId.values) {
          for (final combo in combos(size).keys) {
            final p = profileFor(k, th, size, combo);
            final c = p.sizeConfig(size);
            for (final d in datasets.entries) {
              final why = '${k.id}/${size.id}/${th.id}/$combo/${d.key}';
              final l = resolveWidgetLayout(p, size, data: d.value);
              cases++;
              expect(l.theme, th, reason: why);
              // Không bao giờ để widget trống hoàn toàn
              expect(l.headline.trim(), isNotEmpty, reason: why);
              // Giới hạn nút theo cỡ, tối đa 4 cột × 2 hàng
              expect(l.buttons.length, lessThanOrEqualTo(size.maxButtons), reason: why);
              expect(l.columns, lessThanOrEqualTo(4), reason: why);
              expect(l.rows, lessThanOrEqualTo(2), reason: why);
              // Thiếu dữ liệu không chặn nút: nút chỉ phụ thuộc cấu hình
              expect(l.buttons.length, resolveWidgetLayout(p, size, data: datasets['sample']!).buttons.length, reason: why);
              if (c.showQuickActions && size != WidgetSize.small) expect(l.buttons, isNotEmpty, reason: why);
              if (size == WidgetSize.small) {
                // Cỡ nhỏ: một chỉ số + một đích chung
                expect(l.buttons, isEmpty, reason: why);
                expect([if (l.balance != null) 1, ...l.cards].length, lessThanOrEqualTo(1), reason: why);
                expect(l.regions, hasLength(1), reason: why);
              }
              // Không suy diễn 0 khi thiếu dữ liệu
              for (final a in [?l.balance, ...l.cards]) {
                expect(a.value, a.missing ? kWidgetNotSynced : isNot(kWidgetNotSynced), reason: why);
                expect(a.value, isNot('0 ₫'), reason: why);
              }
              // Không lặp số dư / thẻ
              final slots = [if (l.balance != null) l.balance!.slot, ...l.cards.map((x) => x.slot)];
              expect(slots.toSet().length, slots.length, reason: why);
              expect(l.moneyInMain, k == WidgetKind.finance, reason: why);
              // Mọi vùng có URI hợp lệ (marker đúng một lần) và quay lại đúng ý định
              for (final r in l.regions) {
                final uri = r.tap.uri;
                expect('homeWidget'.allMatches(uri.toString()).length, 1, reason: '$why ${r.region}');
                expect(WidgetActions.parse(uri)?.action.id, r.tap.actionId, reason: '$why ${r.region}');
              }
              // Dòng số dư mặc định mở Tài khoản (trừ Tài chính — số dư là nội dung chính)
              if (l.balance != null && size != WidgetSize.small && k != WidgetKind.finance && c.tapActionBySlot['balance'] == null) {
                expect(l.balance!.tap.actionId, 'accounts', reason: why);
              }
            }
          }
        }
      }
    }
    expect(cases, 8 * 3 * 5 * 6 * 4);
  });

  test('cỡ vừa chật: ẩn lịch hẹn / dòng phụ trước và báo ngay, giữ cả ba số và 4 nút', () {
    final p = profileFor(WidgetKind.overview, WidgetThemeId.midnight, WidgetSize.medium, 'fresh');
    final both = p.withSize(WidgetSize.medium, p.sizeConfig(WidgetSize.medium).copyWith(showBalance: true));
    final l = resolveWidgetLayout(both, WidgetSize.medium, data: WidgetData.sample());
    expect(l.compactMain, isTrue);
    expect(l.agenda, isEmpty);
    expect(l.hidden, contains('Lịch hẹn'));
    expect(l.notices.single, contains('Đổi sang cỡ lớn'));
    expect(l.balance, isNotNull);
    expect(l.cards, hasLength(2));
    expect(l.buttons, hasLength(4));
    // Cỡ lớn 8 nút + tiền → 1 lịch hẹn, có báo
    final big = profileFor(WidgetKind.overview, WidgetThemeId.midnight, WidgetSize.large, 'all-on-8');
    final lb = resolveWidgetLayout(big, WidgetSize.large, data: WidgetData.sample());
    expect(lb.rows, 2);
    expect(lb.agenda, hasLength(1));
    expect(lb.notices, isNotEmpty);
  });

  test('hũ bị xoá / thiếu thời tiết: trạng thái thay thế đúng vùng, nút vẫn dùng được, nạp hũ về danh sách', () {
    final p = profileFor(WidgetKind.jars, WidgetThemeId.midnight, WidgetSize.large, 'all-on-8').copyWith(jarId: () => 'deleted');
    final l = resolveWidgetLayout(p, WidgetSize.large, data: WidgetData.sample());
    expect(l.mainPlaceholder, contains('không còn'));
    expect(l.buttons.last.actionId, 'jars'); // jarDeposit + hũ mất → danh sách hũ
    final w = profileFor(WidgetKind.weather, WidgetThemeId.morning, WidgetSize.medium, 'fresh');
    final lw = resolveWidgetLayout(w, WidgetSize.medium, data: WidgetData.sample(scenario: 3));
    expect(lw.mainPlaceholder, isNotNull);
    expect(lw.buttons, hasLength(4));
  });

  group('Xem trước Flutter', () {
    setUpAll(() async {
      // Font thật của app để đo tràn chữ sát thực tế (như responsive_test)
      final loader = FontLoader('BeVietnamPro');
      for (final w in ['Regular', 'Medium', 'SemiBold', 'Bold', 'ExtraBold']) {
        loader.addFont(Future.value(ByteData.sublistView(File('assets/fonts/BeVietnamPro-$w.ttf').readAsBytesSync())));
      }
      await loader.load();
    });
    Widget host(Widget child) => MaterialApp(
      theme: ThemeData(fontFamily: 'BeVietnamPro'),
      home: Scaffold(body: Center(child: child)),
    );

    testWidgets('vẽ đủ 8 loại × 3 cỡ × 5 nền (cấu hình dày nhất + số dài + thiếu dữ liệu) không tràn khung', (t) async {
      for (final k in WidgetKind.values) {
        for (final size in WidgetSize.values) {
          for (final th in WidgetThemeId.values) {
            for (final combo in ['legacy', 'all-on-8']) {
              for (final d in [datasets['long']!, datasets['missing']!]) {
                await t.pumpWidget(host(WidgetPreviewCard(profile: profileFor(k, th, size, combo), size: size, data: d)));
                expect(t.takeException(), isNull, reason: '${k.id}/${size.id}/${th.id}/$combo');
              }
            }
          }
        }
      }
    });

    testWidgets('Thử chạm báo đích từng vùng; cỡ nhỏ mọi phần cùng một đích', (t) async {
      final hits = <String>[];
      var p = WidgetProfile.fresh(id: 'p').materialized();
      p = p.withSize(WidgetSize.medium, p.sizeConfig(WidgetSize.medium).copyWith(showBalance: true, quickActionIds: ['expense', 'camera', 'income', 'event']));
      await t.pumpWidget(
        host(
          WidgetPreviewCard(
            profile: p,
            size: WidgetSize.medium,
            data: WidgetData.sample(),
            mode: WidgetPreviewMode.tryTap,
            onRegionTap: (r, tap) => hits.add('$r=${tap.actionId}'),
          ),
        ),
      );
      await t.tap(find.byKey(const ValueKey('wp-button2')));
      await t.tap(find.byKey(const ValueKey('wp-balance')));
      await t.tap(find.byKey(const ValueKey('wp-expense')));
      expect(hits, ['button2=camera', 'balance=accounts', 'expense=transactions']);

      hits.clear();
      await t.pumpWidget(
        host(
          WidgetPreviewCard(
            profile: p.withSize(WidgetSize.small, p.sizeConfig(WidgetSize.small).copyWith(defaultAction: () => 'camera', showQuickActions: true)),
            size: WidgetSize.small,
            data: WidgetData.sample(),
            mode: WidgetPreviewMode.tryTap,
            onRegionTap: (r, tap) => hits.add('$r=${tap.actionId}'),
          ),
        ),
      );
      expect(find.byKey(const ValueKey('wp-button1')), findsNothing);
      await t.tap(find.text('Chụp đơn'));
      await t.tapAt(t.getTopLeft(find.byKey(const ValueKey('wp-background'))) + const Offset(80, 30)); // chạm tiêu đề → cùng đích
      expect(hits, ['background=camera', 'background=camera']);
    });

    testWidgets('ẩn tiền che số trên preview và nhãn trợ năng', (t) async {
      final p = WidgetProfile.fresh(id: 'h').materialized();
      final shown = p.withSize(WidgetSize.medium, p.sizeConfig(WidgetSize.medium).copyWith(showBalance: true)).copyWith(hideMoney: true);
      final handle = t.ensureSemantics();
      await t.pumpWidget(host(WidgetPreviewCard(profile: shown, size: WidgetSize.medium, data: WidgetData.sample())));
      expect(find.text('••••••'), findsNWidgets(3));
      expect(find.textContaining('41.746.372'), findsNothing);
      expect(find.bySemanticsLabel(RegExp('Số dư hiện tại: đã ẩn')), findsOneWidget);
      handle.dispose();
    });

    /// Tự nạp ảnh nền: không dựa vào ca chạy trước đã nạp hộ (chạy riêng / chia phần sẽ thiếu ảnh).
    Future<void> loadArt(WidgetTester t) async {
      await t.runAsync(() async {
        for (final e in find.byType(Image).evaluate().toList()) {
          await precacheImage((e.widget as Image).image, e);
        }
      });
      await t.pumpAndSettle();
    }

    // Golden các ca rủi ro: cỡ vừa đủ ba số + 4 nút, cỡ lớn 8 nút + số dài.
    testWidgets('golden: Tổng hợp vừa (số dư + thu/chi + 4 nút) và lớn (8 nút, số dài)', (t) async {
      var p = WidgetProfile.fresh(id: 'g').materialized();
      p = p.withSize(WidgetSize.medium, p.sizeConfig(WidgetSize.medium).copyWith(showBalance: true));
      await t.pumpWidget(
        host(
          RepaintBoundary(
            child: WidgetPreviewCard(profile: p, size: WidgetSize.medium, data: WidgetData.sample()),
          ),
        ),
      );
      await loadArt(t);
      await expectLater(find.byType(WidgetPreviewCard), matchesGoldenFile('goldens/widget_overview_medium_all.png'));
      final big = profileFor(WidgetKind.overview, WidgetThemeId.nightCat, WidgetSize.large, 'all-on-8');
      await t.pumpWidget(
        host(
          RepaintBoundary(
            child: WidgetPreviewCard(profile: big, size: WidgetSize.large, data: WidgetData.sample(scenario: 2)),
          ),
        ),
      );
      await loadArt(t);
      await expectLater(find.byType(WidgetPreviewCard), matchesGoldenFile('goldens/widget_overview_large_8.png'));
    });
  });
}
