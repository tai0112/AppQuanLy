// Trình chỉnh sửa widget (mục 5): bản nháp, preview cập nhật ngay, cấu hình riêng từng cỡ, Thử chạm không điều hướng,
// hoàn tác, huỷ không ghi kho, chỉ ghi khi Lưu.
import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hive_ce/hive.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'package:lht_money/data/local_store.dart';
import 'package:lht_money/data/widget_config.dart';
import 'package:lht_money/data/widget_layout.dart';
import 'package:lht_money/features/widget_editor.dart';
import 'package:lht_money/features/widget_preview.dart';
import 'package:lht_money/providers.dart';

/// pumpAndSettle có giới hạn (báo lỗi rõ thay vì treo nếu có hoạt ảnh lặp).
Future<void> settle(WidgetTester t) => t.pumpAndSettle(const Duration(milliseconds: 100), EnginePhase.sendSemanticsUpdate, const Duration(seconds: 10));

/// Ghi Hive trong vùng thời gian giả cần cả IO thật lẫn microtask giả mới hoàn tất — xả trước khi đóng Hive.
Future<void> flushIo(WidgetTester t) async {
  for (var i = 0; i < 8; i++) {
    await t.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 15)));
    await t.pump();
  }
}

void main() {
  late LocalStore store;
  late Directory dir;

  setUpAll(() => initializeDateFormatting('vi'));
  setUp(() async {
    dir = await Directory.systemTemp.createTemp('lht_widget_editor');
    Hive.init(dir.path);
    store = LocalStore();
    await store.initForTest(filesDir: '${dir.path}/f');
    services = Services.forTest(store);
    store.put(E.appSettings, {'baseCurrencyCode': 'VND', 'financeMonthStartDay': 1});
    store.put(E.currencies, {'code': 'VND', 'name': 'VND', 'symbol': '₫', 'decimals': 0, 'isBase': true});
  });
  tearDown(() async {
    await Hive.close();
    await dir.delete(recursive: true);
  });

  /// Trang chủ giả mở trình chỉnh sửa — giữ lại kết quả pop để kiểm tra.
  Future<List<Object?>> open(WidgetTester t, WidgetProfile p, {bool isNew = false}) async {
    t.view.physicalSize = const Size(1200, 2600);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
    final results = <Object?>[];
    await t.pumpWidget(
      ProviderScope(
        child: MaterialApp(
          locale: const Locale('vi'),
          supportedLocales: const [Locale('vi')],
          localizationsDelegates: const [GlobalMaterialLocalizations.delegate, GlobalWidgetsLocalizations.delegate, GlobalCupertinoLocalizations.delegate],
          home: Builder(
            builder: (c) => Scaffold(
              body: Center(
                child: TextButton(
                  onPressed: () async => results.add(
                    await Navigator.of(c).push(
                      MaterialPageRoute(
                        builder: (_) => WidgetEditorPage(initial: p, isNew: isNew),
                      ),
                    ),
                  ),
                  child: const Text('open'),
                ),
              ),
            ),
          ),
        ),
      ),
    );
    await t.tap(find.text('open'));
    await settle(t);
    return results;
  }

  WidgetEditorPageState st(WidgetTester t) => t.state<WidgetEditorPageState>(find.byType(WidgetEditorPage));
  List<String> previewButtons(WidgetTester t) {
    final s = st(t);
    return [for (final b in resolveWidgetLayout(s.draft, s.size, data: WidgetData.sample()).buttons) b.actionId];
  }

  testWidgets('Bảng chọn rộng trên điện thoại, đóng giữ nguyên và mặc định xóa đích riêng', (t) async {
    await open(t, WidgetProfile.fresh(id: 'picker', name: 'Picker'));
    t.view.physicalSize = const Size(390, 1000);
    await settle(t);

    Future<void> tapKey(String key) async {
      final target = find.byKey(Key(key));
      if (target.evaluate().isEmpty) {
        final list = find.byKey(const Key('we-list'));
        await t.scrollUntilVisible(
          target,
          200,
          scrollable: find.descendant(of: list, matching: find.byType(Scrollable)).first,
        );
      }
      await t.ensureVisible(target);
      await settle(t);
      await t.tap(target);
      await settle(t);
    }

    await tapKey('we-btn-0');
    final search = find.byKey(const Key('we-pick-search'));
    expect(t.getSize(search).width, greaterThan(320));
    await t.enterText(search, 'chup don');
    await settle(t);
    expect(find.byKey(const Key('we-pick-camera')), findsOneWidget);
    await t.tap(find.byTooltip('Đóng').last);
    await settle(t);
    expect(previewButtons(t).first, 'expense');

    await tapKey('we-tap-bg');
    await tapKey('we-pick-income');
    expect(st(t).cfg.defaultAction, 'income');
    await tapKey('we-tap-bg');
    await tapKey('we-pick-default');
    expect(st(t).cfg.defaultAction, isNull);
    expect(t.takeException(), isNull);
  });

  testWidgets('BẰNG CHỨNG qua UI: vừa nút 2 = Chụp, lớn nút 2 = Thu; nháp giữ khi đổi cỡ; chỉ ghi kho khi Lưu', (t) async {
    final p = WidgetProfile.fresh(id: 'proof', name: 'Proof');
    await t.runAsync(() async => WidgetConfigStore.save(store, [p]));
    final before = store.meta('widgetProfilesV1');
    final results = await open(t, p);

    // Cỡ vừa: đổi nút 2 thành Chụp
    await t.tap(find.byKey(const Key('we-btn-1')));
    await settle(t);
    await t.tap(find.byKey(const Key('we-pick-camera')));
    await settle(t);
    expect(previewButtons(t), ['expense', 'camera', 'income', 'event']); // hoán đổi, không trùng
    expect(find.byKey(const ValueKey('wp-button2')), findsOneWidget);
    expect(store.meta('widgetProfilesV1'), before, reason: 'không ghi kho khi đang chỉnh');

    // Sang cỡ lớn: nút 2 vẫn là Thu (cấu hình riêng cỡ)
    await t.tap(find.byKey(const Key('we-size-large')));
    await settle(t);
    expect(previewButtons(t)[1], 'income');
    // Quay lại cỡ vừa: nháp còn nguyên
    await t.tap(find.byKey(const Key('we-size-medium')));
    await settle(t);
    expect(previewButtons(t)[1], 'camera');

    // Thử chạm: báo đích, không điều hướng, không ghi
    await t.tap(find.byKey(const Key('we-mode-try')));
    await settle(t);
    await t.tap(find.byKey(const ValueKey('wp-button2')));
    await settle(t);
    expect(find.byKey(const Key('we-hint')), findsOneWidget);
    expect(t.widget<Text>(find.byKey(const Key('we-hint'))).data, allOf(contains('Chụp hoá đơn'), contains('/tx/edit')));
    expect(find.byType(WidgetEditorPage), findsOneWidget);
    expect(store.meta('widgetProfilesV1'), before);

    await t.runAsync(() => st(t).save()); // Lưu (ghi Hive thật ngoài vùng thời gian giả)
    await settle(t);
    expect(find.byType(WidgetEditorPage), findsNothing);
    expect(results.single, isA<WidgetProfile>());
    final saved = WidgetConfigStore.load(store).single;
    final m = resolveWidgetLayout(saved, WidgetSize.medium, data: WidgetData.sample());
    final l = resolveWidgetLayout(saved, WidgetSize.large, data: WidgetData.sample());
    expect(m.buttons[1].uri.toString(), 'lhtmoney://tx/camera?homeWidget');
    expect(l.buttons[1].uri.toString(), 'lhtmoney://tx/add?type=2&homeWidget');
    await flushIo(t);
  });

  testWidgets('NGHIỆM THU qua UI: Tin nhắn ở nút 2, đổi loại Lịch trình → Thời tiết → Hũ vẫn 4 nút + Thu/Chi; số dư; đảo hàng nút; lưu', (t) async {
    final p = WidgetProfile.fresh(id: 'acc', name: 'Tổng hợp');
    await open(t, p, isNew: true);
    st(t).setButton(1, 'chat');
    await t.pump();
    for (final k in ['schedule', 'weather', 'jars', 'overview']) {
      await t.tap(find.byKey(Key('we-kind-$k')));
      await settle(t);
      expect(previewButtons(t), ['expense', 'chat', 'camera', 'event'], reason: k);
      for (var i = 1; i <= 4; i++) {
        expect(find.byKey(ValueKey('wp-button$i')), findsOneWidget, reason: '$k nút $i');
      }
      expect(find.byKey(const ValueKey('wp-expense')), findsOneWidget, reason: k);
      expect(find.byKey(const ValueKey('wp-income')), findsOneWidget, reason: k);
    }
    // Bật số dư (giữ cả hai thẻ + 4 nút)
    await t.tap(find.byKey(const Key('we-balance')));
    await settle(t);
    expect(find.byKey(const ValueKey('wp-balance')), findsOneWidget);
    expect(find.byKey(const ValueKey('wp-expense')), findsOneWidget);
    expect(find.byKey(const ValueKey('wp-button4')), findsOneWidget);
    // Chỉ số dư
    await t.tap(find.byKey(const Key('we-money')));
    await settle(t);
    expect(find.byKey(const ValueKey('wp-expense')), findsNothing);
    expect(find.byKey(const ValueKey('wp-balance')), findsOneWidget);
    // Đảo hàng nút lên trên
    await t.tap(find.text('Trên số tiền'));
    await settle(t);
    final yBtn = t.getTopLeft(find.byKey(const ValueKey('wp-button1'))).dy;
    final yBal = t.getTopLeft(find.byKey(const ValueKey('wp-balance'))).dy;
    expect(yBtn, lessThan(yBal));
    // Ẩn tiền
    await t.tap(find.byKey(const Key('we-hide')));
    await settle(t);
    expect(find.descendant(of: find.byKey(const Key('we-preview')), matching: find.text('••••••')), findsOneWidget);

    await t.runAsync(() => st(t).save()); // Lưu (ghi Hive thật ngoài vùng thời gian giả)
    await settle(t);
    final saved = WidgetConfigStore.load(store).firstWhere((x) => x.id == 'acc');
    final c = saved.sizeConfig(WidgetSize.medium);
    expect(c.quickActionIds, ['expense', 'chat', 'camera', 'event']);
    expect(c.showBalance, isTrue);
    expect(c.showMoneyBlock, isFalse);
    expect(c.quickPlacement, QuickPlacement.above);
    expect(saved.hideMoney, isTrue);
    expect(saved.kind, WidgetKind.overview);
    await flushIo(t);
  });

  testWidgets('hoàn tác, đóng khi có thay đổi hỏi Bỏ thay đổi / Tiếp tục chỉnh; huỷ không ghi kho', (t) async {
    final p = WidgetProfile.fresh(id: 'u', name: 'U');
    await t.runAsync(() async => WidgetConfigStore.save(store, [p]));
    final before = store.meta('widgetProfilesV1');
    final results = await open(t, p);
    expect(st(t).dirty, isFalse);
    st(t).setButton(0, 'grocery');
    await t.pump();
    expect(previewButtons(t).first, 'grocery');
    await t.tap(find.byKey(const Key('we-undo')));
    await settle(t);
    expect(previewButtons(t).first, 'expense');
    expect(st(t).dirty, isFalse);

    st(t).addButton('chat'); // 5 nút ở cỡ vừa → không vượt giới hạn 4
    await t.pump();
    expect(st(t).cfg.quickActionIds, hasLength(4));
    st(t).removeButton(3);
    st(t).moveButton(0, 2);
    await t.pump();
    expect(st(t).cfg.quickActionIds, ['income', 'camera', 'expense']);

    await t.tap(find.byKey(const Key('we-close')));
    await settle(t);
    expect(find.text('Bỏ thay đổi?'), findsOneWidget);
    await t.tap(find.text('Tiếp tục chỉnh'));
    await settle(t);
    expect(find.byType(WidgetEditorPage), findsOneWidget);
    await t.tap(find.byKey(const Key('we-close')));
    await settle(t);
    await t.tap(find.widgetWithText(FilledButton, 'Bỏ thay đổi'));
    await settle(t);
    expect(find.byType(WidgetEditorPage), findsNothing);
    expect(results.single, isNull);
    expect(store.meta('widgetProfilesV1'), before);
    await flushIo(t);
  });

  testWidgets('mẫu Nhập nhanh: đủ nút ba cỡ; màn hình khóa đổi được, huỷ không ghi, Lưu mới ghi; cấu hình có sẵn không đổi', (t) async {
    final old = WidgetProfile.fresh(id: 'old', name: 'Cũ');
    await t.runAsync(() async => WidgetConfigStore.save(store, [old]));
    final before = store.meta('widgetProfilesV1');
    final kept = jsonEncode(WidgetConfigStore.load(store).single.toJson());
    final mine = WidgetTemplate.quickEntryProfile('q');

    Future<void> pick(String key) async {
      final f = find.byKey(Key(key));
      await t.scrollUntilVisible(
        f,
        300,
        scrollable: find.descendant(of: find.byKey(const Key('we-list')), matching: find.byType(Scrollable)).first,
      );
      await t.tap(f);
      await settle(t);
    }

    await open(t, mine, isNew: true);
    expect(previewButtons(t), ['quickVoice', 'quickText', 'camera', 'expense']);
    expect(st(t).draft.sizeConfig(WidgetSize.small).defaultAction, 'quickVoice');
    expect(st(t).draft.sizeConfig(WidgetSize.large).quickActionIds.take(2), ['quickVoice', 'quickText']);
    await pick('we-lock-quickText');
    expect(st(t).draft.lockAction, 'quickText');
    await t.tap(find.byKey(const Key('we-close')));
    await settle(t);
    await t.tap(find.widgetWithText(FilledButton, 'Bỏ thay đổi'));
    await settle(t);
    expect(store.meta('widgetProfilesV1'), before);

    await t.tap(find.text('open'));
    await settle(t);
    await pick('we-lock-quickText');
    await t.runAsync(() => st(t).save()); // Lưu (ghi Hive thật ngoài vùng thời gian giả)
    await settle(t);
    final saved = WidgetConfigStore.load(store);
    expect(saved.firstWhere((p) => p.id == 'q').lockAction, 'quickText');
    expect(jsonEncode(saved.firstWhere((p) => p.id == 'old').toJson()), kept);
    await flushIo(t);
  });

  testWidgets('sao chép sang cỡ khác có xác nhận; đặt lại cỡ; cỡ nhỏ một đích chung; đổi nền giữ thứ tự nút', (t) async {
    final p = WidgetProfile.fresh(id: 'c', name: 'C');
    await open(t, p, isNew: true);
    st(t).setButton(1, 'camera');
    await t.pump();
    await t.tap(find.byKey(const Key('we-copy-large')));
    await settle(t);
    expect(find.text('Sao chép sang cỡ Lớn?'), findsOneWidget);
    await t.tap(find.text('Thay thế'));
    await settle(t);
    expect(st(t).draft.sizeConfig(WidgetSize.large).quickActionIds[1], 'camera');

    // Đổi nền không đổi thứ tự nút
    // Danh sách tuỳ chọn dài hơn (thứ tự nhóm, kỳ thu/chi) → mục Giao diện có thể nằm ngoài màn: cuộn tới (đã dựng sẵn nhờ cacheExtent).
    await t.ensureVisible(find.byKey(const Key('we-theme-sakura'), skipOffstage: false));
    await settle(t);
    await t.tap(find.byKey(const Key('we-theme-sakura')));
    await settle(t);
    expect(st(t).draft.theme, WidgetThemeId.sakura);
    expect(previewButtons(t)[1], 'camera');

    await t.tap(find.byKey(const Key('we-reset-size')));
    await settle(t);
    expect(previewButtons(t)[1], 'income');

    await t.tap(find.byKey(const Key('we-size-small')));
    await settle(t);
    expect(find.byKey(const ValueKey('wp-button1')), findsNothing);
    await t.tap(find.byKey(const Key('we-mode-try')));
    await settle(t);
    await t.tap(find.byKey(const ValueKey('wp-background')));
    await settle(t);
    expect(t.widget<Text>(find.byKey(const Key('we-hint'))).data, contains('Tổng quan'));
    await flushIo(t);
  });

  testWidgets('dữ liệu của tôi: thiếu tài khoản → "Chưa đồng bộ", nút vẫn hiện; không gọi mạng', (t) async {
    final p = WidgetProfile.fresh(id: 'r', name: 'R');
    await open(t, p, isNew: true);
    await t.tap(find.byKey(const Key('we-balance')));
    await t.tap(find.byKey(const Key('we-data')));
    await settle(t);
    expect(st(t).sampleData, isFalse);
    expect(find.descendant(of: find.byKey(const Key('we-preview')), matching: find.text(kWidgetNotSynced)), findsOneWidget);
    expect(find.byKey(const ValueKey('wp-button4')), findsOneWidget);
    expect(find.byType(WidgetPreviewCard), findsOneWidget);
    await flushIo(t);
  });

  testWidgets('loại theo cỡ, giao diện, tuỳ chọn loại và vùng chạm ngày qua UI: preview cập nhật ngay, chỉ ghi kho khi Lưu', (t) async {
    final p = WidgetProfile.fresh(id: 'g', name: 'G');
    await t.runAsync(() async => WidgetConfigStore.save(store, [p]));
    final before = store.meta('widgetProfilesV1');
    await open(t, p);

    // Cỡ vừa → Thời tiết; cỡ lớn vẫn Tổng hợp
    await t.tap(find.byKey(const Key('we-kind-weather')));
    await settle(t);
    expect(st(t).draft.kindFor(WidgetSize.medium), WidgetKind.weather);
    expect(st(t).draft.kindFor(WidgetSize.large), WidgetKind.overview);
    expect(previewButtons(t), hasLength(4));

    // Giao diện: cỡ chữ lớn + màu nhấn (preview vẽ lại, không ghi kho)
    // Danh sách chỉnh dựng lười: từ de7e3bc (bảng chọn thao tác rộng) khối nút cao hơn ⇒ cuộn tới mục trước khi chạm
    final list = find.descendant(of: find.byKey(const Key('we-list')), matching: find.byType(Scrollable)).first;
    for (final k in ['we-font', 'we-accent-sky']) {
      await t.scrollUntilVisible(find.byKey(Key(k)), 200, scrollable: list);
      await t.ensureVisible(find.byKey(Key(k)));
      await settle(t);
    }
    await t.tap(find.descendant(of: find.byKey(const Key('we-font')), matching: find.text('Lớn')));
    await settle(t);
    await t.scrollUntilVisible(find.byKey(const Key('we-accent-sky')), 200, scrollable: list);
    await t.tap(find.byKey(const Key('we-accent-sky')));
    await settle(t);
    expect(st(t).cfg.style.font, WidgetFontScale.large);
    expect(st(t).cfg.style.accent, WidgetAccent.sky);
    expect(store.meta('widgetProfilesV1'), before, reason: 'không ghi kho khi đang chỉnh');

    // Tuỳ chọn Thời tiết (Cao / thấp) và vùng chạm ngày ở cỡ lớn (Tổng hợp)
    st(t).setOption('weather.minMax', true);
    await t.tap(find.byKey(const Key('we-size-large')));
    await settle(t);
    st(t).updateSize(st(t).cfg.withSlot(WidgetSlot.date, 'schedule'));
    await t.pump();
    await t.tap(find.byKey(const Key('we-mode-try')));
    await settle(t);
    await t.tap(find.byKey(const ValueKey('wp-date')));
    await settle(t);
    expect(t.widget<Text>(find.byKey(const Key('we-hint'))).data, contains('/schedule'));
    expect(store.meta('widgetProfilesV1'), before);

    // Hoàn tác bước cuối (vùng ngày) rồi lưu
    st(t).undo();
    await t.pump();
    expect(st(t).cfg.tapActionBySlot.containsKey('date'), isFalse);
    await t.runAsync(() => st(t).save());
    await settle(t);
    final saved = WidgetConfigStore.load(store).single;
    expect(saved.kindFor(WidgetSize.medium), WidgetKind.weather);
    expect(saved.kindFor(WidgetSize.large), WidgetKind.overview);
    expect(saved.sizeConfig(WidgetSize.medium).style.accent, WidgetAccent.sky);
    expect(saved.sizeConfig(WidgetSize.medium).flag('weather.minMax'), isTrue);
    await flushIo(t);
  });
}
