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

void main() {
  late LocalStore store;
  final original = CameraView.loadCameras;
  setUpAll(() => initializeDateFormatting('vi'));
  setUp(() async {
    final dir = await Directory.systemTemp.createTemp('lht_cam_first');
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
  tearDown(() => CameraView.loadCameras = original);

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

  group('quyết định mở máy ảnh', () {
    test('mặc định giữ biểu mẫu (không tự xin quyền khi nâng cấp)', () {
      expect(TxEntry.mode(store), TxEntryMode.form);
      expect(TxEntry.opensCamera(store, id: null, type: TxType.expense), isFalse);
    });
    test('bật máy ảnh trước: chỉ khoản chi mới, không kèm số tiền sẵn', () {
      TxEntry.setMode(store, TxEntryMode.camera);
      expect(TxEntry.opensCamera(store, id: null, type: TxType.expense), isTrue);
      expect(
        TxEntry.opensCamera(store, id: null, type: TxType.expense, preset: {'date': DateTime(2026, 12, 1)}),
        isTrue,
        reason: 'giữ ngày đang chọn',
      );
      expect(TxEntry.opensCamera(store, id: null, type: TxType.income), isFalse);
      expect(TxEntry.opensCamera(store, id: null, type: TxType.transfer), isFalse);
      expect(
        TxEntry.opensCamera(store, id: 'x', type: TxType.expense),
        isFalse,
        reason: 'sửa không mở máy ảnh',
      );
      expect(
        TxEntry.opensCamera(store, id: null, type: TxType.expense, preset: {'amount': 120000}),
        isFalse,
        reason: 'tiền điện / chi phí lịch',
      );
    });
    test('nhớ cách nhập gần nhất', () {
      TxEntry.setMode(store, TxEntryMode.last);
      expect(TxEntry.opensCamera(store, id: null, type: TxType.expense), isFalse);
      TxEntry.remember(store, usedCamera: true);
      expect(TxEntry.opensCamera(store, id: null, type: TxType.expense), isTrue);
      TxEntry.remember(store, usedCamera: false);
      expect(TxEntry.opensCamera(store, id: null, type: TxType.expense), isFalse);
    });
    test('đính kèm ảnh đã quét mặc định bật', () {
      expect(TxEntry.attachScans(store), isTrue);
      TxEntry.setAttachScans(store, false);
      expect(TxEntry.attachScans(store), isFalse);
    });
  });

  group('kết quả quét không ghi đè thứ người dùng đã chọn', () {
    test('số tiền', () {
      expect(scanFillsAmount(current: 0, editedDuringScan: true, explicit: false, multiple: false, userSet: true), isTrue, reason: 'ô trống');
      expect(scanFillsAmount(current: 50000, editedDuringScan: true, explicit: true, multiple: false, userSet: true), isFalse, reason: 'sửa trong lúc quét');
      expect(scanFillsAmount(current: 50000, editedDuringScan: false, explicit: true, multiple: false, userSet: true), isTrue, reason: 'bấm Quét ảnh');
      expect(scanFillsAmount(current: 50000, editedDuringScan: false, explicit: false, multiple: false, userSet: true), isFalse, reason: 'thêm ảnh thường');
      expect(scanFillsAmount(current: 50000, editedDuringScan: false, explicit: false, multiple: true, userSet: true), isTrue, reason: 'cộng nhiều ảnh');
    });
    test('ngày', () {
      expect(scanSetsDate(userChose: false, editedDuringScan: false), isTrue);
      expect(scanSetsDate(userChose: true, editedDuringScan: false), isFalse, reason: 'ngày chọn từ lịch');
      expect(scanSetsDate(userChose: false, editedDuringScan: true), isFalse);
    });
  });

  testWidgets('mở máy ảnh trước: Nhập tay dùng được ngay khi máy ảnh đang khởi động → form, focus số tiền', (t) async {
    phone(t);
    await t.runAsync(() async => TxEntry.setMode(store, TxEntryMode.camera));
    await t.pumpWidget(wrap(const TransactionEditPage(type: TxType.expense)));
    await frames(t);
    expect(find.byType(CameraView), findsOneWidget);
    expect(find.text('Thư viện'), findsOneWidget);
    expect(find.text('Thêm giao dịch'), findsNothing);
    await t.tap(find.text('Nhập tay'));
    await frames(t);
    expect(find.byType(CameraView), findsNothing);
    expect(find.text('Thêm giao dịch'), findsOneWidget);
    final field = t.widget<TextField>(find.byType(TextField).first);
    expect(field.focusNode?.hasFocus, isTrue);
    expect(t.takeException(), isNull);
    await t.pumpWidget(const SizedBox());
    await frames(t, 5);
  });

  testWidgets('máy không có camera → vào form ngay, có giải thích', (t) async {
    phone(t);
    await t.runAsync(() async => TxEntry.setMode(store, TxEntryMode.camera));
    CameraView.loadCameras = () async => const <CameraDescription>[];
    await t.pumpWidget(wrap(const TransactionEditPage(type: TxType.expense)));
    await frames(t);
    expect(find.byType(CameraView), findsNothing);
    expect(find.text('Thêm giao dịch'), findsOneWidget);
    expect(find.textContaining('Không mở được máy ảnh'), findsOneWidget);
    await frames(t, 300); // toast tự ẩn
  });

  testWidgets('thu / sửa / biểu mẫu: không mở máy ảnh', (t) async {
    phone(t);
    await t.runAsync(() async => TxEntry.setMode(store, TxEntryMode.camera));
    await t.pumpWidget(wrap(const TransactionEditPage(type: TxType.income)));
    await frames(t);
    expect(find.byType(CameraView), findsNothing);
    await t.runAsync(() async => TxEntry.setMode(store, TxEntryMode.form));
    await t.pumpWidget(wrap(const TransactionEditPage(key: ValueKey(2), type: TxType.expense)));
    await frames(t);
    expect(find.byType(CameraView), findsNothing);
  });

  testWidgets('X trên máy ảnh = huỷ: về màn gốc, không tạo giao dịch', (t) async {
    phone(t);
    await t.runAsync(() async => TxEntry.setMode(store, TxEntryMode.camera));
    await t.pumpWidget(wrap(launcher(const TransactionEditPage(type: TxType.expense))));
    await t.tap(find.text('Mở'));
    await frames(t);
    expect(find.byType(CameraView), findsOneWidget);
    await t.tap(find.byTooltip('Đóng'));
    await frames(t);
    expect(find.byType(CameraView), findsNothing);
    expect(find.text('Mở'), findsOneWidget);
    expect(store.all(E.transactions), isEmpty);
    expect(t.takeException(), isNull);
  });

  testWidgets('màn máy ảnh hẹp 320dp, chữ lớn 1.5: không tràn', (t) async {
    phone(t, w: 320, h: 640);
    await t.runAsync(() async => TxEntry.setMode(store, TxEntryMode.camera));
    await t.pumpWidget(
      wrap(
        MediaQuery(
          data: const MediaQueryData(size: Size(320, 640), textScaler: TextScaler.linear(1.5)),
          child: const TransactionEditPage(type: TxType.expense),
        ),
      ),
    );
    await frames(t);
    expect(find.text('Nhập tay'), findsOneWidget);
    expect(t.takeException(), isNull);
  });

  testWidgets('nhớ cách nhập: lưu khoản chi nhập tay từ máy ảnh → lần sau mở biểu mẫu', (t) async {
    phone(t, h: 2600);
    await t.runAsync(() async => TxEntry.setMode(store, TxEntryMode.last));
    await t.runAsync(() async => TxEntry.remember(store, usedCamera: true));
    await t.pumpWidget(wrap(launcher(const TransactionEditPage(type: TxType.expense))));
    await t.tap(find.text('Mở'));
    await frames(t);
    await t.tap(find.text('Nhập tay'));
    await frames(t);
    await t.enterText(find.byType(TextField).first, '85000');
    await t.tap(find.text('Ăn uống').first);
    await frames(t);
    await t.tap(find.textContaining('Lưu khoản chi'));
    await frames(t, 60);
    expect(store.all(E.transactions).length, 1);
    expect(store.all(E.transactions).single['amount'], 85000);
    expect(store.meta('txEntryLast'), 'form');
    expect(find.text('Mở'), findsOneWidget);
  });
}
