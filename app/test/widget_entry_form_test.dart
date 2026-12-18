// Thêm khoản chi "Mở máy ảnh trước": chỉ áp dụng cho khoản chi MỚI theo cài đặt; Nhập tay dùng được ngay khi máy ảnh còn đang mở;
// máy không có camera → về form; X / back = huỷ, không tạo gì; "Nhớ cách nhập gần nhất" chỉ cập nhật khi lưu thành công;
// kết quả quét không ghi đè thứ người dùng đã tự sửa / chọn.
import 'dart:async';
import 'dart:io';

import 'package:camera/camera.dart';
import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hive_ce/hive.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'package:lht_money/core/theme.dart';
import 'package:lht_money/data/local_store.dart';
import 'package:lht_money/data/models.dart';
import 'package:lht_money/data/tx_entry.dart';
import 'package:lht_money/features/camera_capture.dart';
import 'package:lht_money/features/transactions.dart';
import 'package:lht_money/providers.dart';
import 'package:lht_money/core/open_drafts.dart';
import 'package:lht_money/data/widget_actions.dart';
import 'package:lht_money/features/common.dart' show debugPickPhotos;

void main() {
  late LocalStore store;
  final original = CameraView.loadCameras;
  setUpAll(() => initializeDateFormatting('vi'));
  setUp(() async {
    final dir = await Directory.systemTemp.createTemp('lht_widget_entry');
    Hive.init(dir.path);
    for (final b in ['records', 'meta', 'file_meta', 'local_files', 'outbox']) {
      if (Hive.isBoxOpen(b)) await Hive.box<String>(b).clear();
    }
    if (Hive.isBoxOpen('dirty')) await Hive.box<int>('dirty').clear();
    store = LocalStore();
    await store.initForTest(filesDir: '${dir.path}/f');
    services = Services.forTest(store);
    store.put(E.appSettings, {'baseCurrencyCode': 'VND', 'financeMonthStartDay': 1});
    store.put(E.currencies, {'code': 'VND', 'name': 'VND', 'symbol': '₫', 'decimals': 0, 'isBase': true});
    store.put(E.accounts, {'name': 'Ví', 'type': 1, 'currencyCode': 'VND', 'openingBalance': 1000000});
    store.put(E.categories, {'name': 'Ăn uống', 'type': CatType.expense});
    store.setMeta('txAutoLocation', 'off');
    // Máy ảnh "đang khởi động" mãi → kiểm tra các nút dùng được khi chưa có camera
    CameraView.loadCameras = () => Completer<List<CameraDescription>>().future;
  });
  tearDown(() {
    CameraView.loadCameras = original;
    debugPickPhotos = null;
  });

  Widget wrap(Widget home) => ProviderScope(
    child: MaterialApp(
      theme: buildTheme(Brightness.light, AppColors.seeds.first),
      locale: const Locale('vi'),
      supportedLocales: const [Locale('vi')],
      localizationsDelegates: const [GlobalMaterialLocalizations.delegate, GlobalWidgetsLocalizations.delegate, GlobalCupertinoLocalizations.delegate],
      home: home,
    ),
  );

  Future<void> frames(WidgetTester t, [int n = 40]) async {
    for (var i = 0; i < n; i++) {
      await t.pump(const Duration(milliseconds: 16));
    }
  }

  void phone(WidgetTester t, {double w = 360, double h = 2000}) {
    t.view.physicalSize = Size(w * 3, h * 3);
    t.view.devicePixelRatio = 3;
    addTearDown(t.view.reset);
  }

  /// Màn gốc có nút mở "Thêm khoản chi" (để kiểm tra X / back quay về đúng màn gốc).
  Widget launcher(Widget page) => Builder(
    builder: (c) => Scaffold(
      body: Center(
        child: FilledButton(
          onPressed: () => Navigator.of(c).push(MaterialPageRoute<void>(builder: (_) => page)),
          child: const Text('Mở'),
        ),
      ),
    ),
  );

  /// Extra mà thao tác widget đưa vào /tx/edit (đúng như router truyền cho TransactionEditPage).
  Map<String, dynamic> preset(String id) => WidgetActions.target(WidgetIntent(WidgetActions.byId(id)!), DateTime.now()).extra!;
  TransactionEditPage page(String id) => TransactionEditPage(type: preset(id)['type'] as int, preset: preset(id));

  group('quyết định mở máy ảnh theo thao tác widget', () {
    test('Chụp đơn: luôn mở máy ảnh, kể cả cài đặt "Mở biểu mẫu"; chỉ cho khoản chi mới', () {
      for (final m in TxEntryMode.values) {
        TxEntry.setMode(store, m);
        expect(
          TxEntry.opensCamera(store, id: null, type: TxType.expense, preset: preset('camera')),
          isTrue,
          reason: m.key,
        );
      }
      expect(TxEntry.opensCamera(store, id: 'x', type: TxType.expense, preset: preset('camera')), isFalse);
      expect(TxEntry.opensCamera(store, id: null, type: TxType.income, preset: preset('camera')), isFalse);
    });
    test('Thêm chi / Thêm thu / Từ ảnh: không mở máy ảnh dù cài đặt "Mở máy ảnh trước"', () {
      TxEntry.setMode(store, TxEntryMode.camera);
      for (final id in ['expense', 'income', 'scan']) {
        expect(
          TxEntry.opensCamera(store, id: null, type: preset(id)['type'] as int, preset: preset(id)),
          isFalse,
          reason: id,
        );
      }
      // Ép nhập tay chỉ áp dụng cho thao tác widget: nút + thường vẫn theo cài đặt
      expect(TxEntry.opensCamera(store, id: null, type: TxType.expense), isTrue);
    });
  });

  testWidgets('Thêm chi (cài đặt mở máy ảnh trước) → biểu mẫu nhập tay, focus số tiền, đăng ký trạng thái nháp', (t) async {
    phone(t);
    await t.runAsync(() async => TxEntry.setMode(store, TxEntryMode.camera));
    await t.pumpWidget(wrap(page('expense')));
    await frames(t);
    expect(find.byType(CameraView), findsNothing);
    expect(find.text('Thêm giao dịch'), findsOneWidget);
    expect(t.widget<TextField>(find.byType(TextField).first).focusNode?.hasFocus, isTrue);
    expect(OpenDrafts.topDirty, isFalse);
    await t.enterText(find.byType(TextField).first, '12000');
    await frames(t, 2);
    expect(OpenDrafts.topDirty, isTrue, reason: 'có nháp → thao tác widget khác phải hỏi trước');
    await t.pumpWidget(const SizedBox());
    await frames(t, 5);
    expect(OpenDrafts.topDirty, isNull, reason: 'đóng form → gỡ đăng ký');
  });

  testWidgets('Chụp đơn (cài đặt mở biểu mẫu) → vào thẳng CameraView', (t) async {
    phone(t);
    await t.pumpWidget(wrap(page('camera')));
    await frames(t);
    expect(find.byType(CameraView), findsOneWidget);
    expect(find.text('Nhập tay'), findsOneWidget);
    await t.pumpWidget(const SizedBox());
    await frames(t, 5);
  });

  testWidgets('Chụp đơn khi máy không mở được máy ảnh → về biểu mẫu, không mở lại máy ảnh', (t) async {
    phone(t);
    CameraView.loadCameras = () async => const <CameraDescription>[];
    await t.pumpWidget(wrap(page('camera')));
    await frames(t);
    expect(find.byType(CameraView), findsNothing);
    expect(find.text('Thêm giao dịch'), findsOneWidget);
    await frames(t, 60);
    expect(find.byType(CameraView), findsNothing);
    await frames(t, 300);
  });

  testWidgets('Chụp đơn rồi bấm X → về màn trước, không tạo giao dịch', (t) async {
    phone(t);
    await t.pumpWidget(wrap(launcher(page('camera'))));
    await t.tap(find.text('Mở'));
    await frames(t);
    await t.tap(find.byTooltip('Đóng'));
    await frames(t);
    expect(find.text('Mở'), findsOneWidget);
    expect(store.all(E.transactions), isEmpty);
  });

  testWidgets('Từ ảnh → trình chọn ảnh mở đúng một lần, không máy ảnh, không bàn phím', (t) async {
    phone(t);
    await t.runAsync(() async => TxEntry.setMode(store, TxEntryMode.camera));
    var picks = 0;
    debugPickPhotos = () async {
      picks++;
      return const <(String, String?)>[]; // huỷ chọn ảnh
    };
    await t.pumpWidget(wrap(page('scan')));
    await frames(t, 80);
    expect(picks, 1);
    expect(find.byType(CameraView), findsNothing);
    expect(t.widget<TextField>(find.byType(TextField).first).focusNode?.hasFocus, isFalse);
    expect(store.all(E.transactions), isEmpty, reason: 'không tự ghi dữ liệu');
  });

  testWidgets('Thêm thu → lưu một lần đúng một giao dịch và tự đóng form', (t) async {
    phone(t, h: 2600);
    store.put(E.categories, {'name': 'Lương', 'type': CatType.income});
    await t.pumpWidget(wrap(launcher(page('income'))));
    await t.tap(find.text('Mở'));
    await frames(t);
    await t.enterText(find.byType(TextField).first, '500000');
    await t.tap(find.text('Lương').first);
    await frames(t);
    await t.tap(find.textContaining('Lưu khoản thu'));
    await frames(t, 60);
    final txs = store.all(E.transactions);
    expect(txs.length, 1);
    expect(txs.single['type'], TxType.income);
    expect(txs.single['amount'], 500000);
    expect(find.text('Mở'), findsOneWidget, reason: 'form tự đóng sau khi lưu');
    expect(OpenDrafts.topDirty, isNull);
  });
}
