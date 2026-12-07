// Áp kết quả quét ảnh vào form giao dịch (OCR giả lập — không cần ML Kit / camera thật):
// không tự cộng tiền nhiều ảnh, không ghi đè thứ người dùng sửa, đổi Thu/Chi đối xứng khi loại còn là mặc định,
// chỉ gợi ý khi người dùng đã chọn loại, chọn một giao dịch khi ảnh có nhiều giao dịch, ảnh trùng không quét lại,
// cảnh báo giao dịch thất bại, dừng đọc rồi lưu tay, chưa lưu thì không đổi số dư.
import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hive_ce/hive.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'package:lht_money/core/theme.dart';
import 'package:lht_money/data/local_store.dart';
import 'package:lht_money/data/logic.dart';
import 'package:lht_money/data/models.dart';
import 'package:lht_money/data/ocr.dart';
import 'package:lht_money/data/tx_entry.dart';
import 'package:lht_money/features/common.dart';
import 'package:lht_money/features/transactions.dart';
import 'package:lht_money/providers.dart';

void main() {
  late LocalStore store;
  late Directory dir;
  late String accountId;
  setUpAll(() => initializeDateFormatting('vi'));
  setUp(() async {
    dir = await Directory.systemTemp.createTemp('lht_receipt_form');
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
    accountId = store.put(E.accounts, {'name': 'Ví', 'type': 1, 'currencyCode': 'VND', 'openingBalance': 20000000})['id'] as String;
    store.put(E.categories, {'name': 'Ăn uống', 'type': CatType.expense});
    store.put(E.categories, {'name': 'Lương', 'type': CatType.income});
    store.setMeta('txAutoLocation', 'off');
  });
  tearDown(() {
    OcrService.debugScan = null;
    debugPickPhotos = null;
  });

  var fileNo = 0;
  final idOf = <String, String>{};

  /// Ảnh giả (file thật + đã lưu sẵn trong kho, ghi ngoài vùng thời gian giả lập của test).
  Future<String> image(WidgetTester t) async {
    late String path;
    await t.runAsync(() async {
      path = '${dir.path}/img_${fileNo++}.jpg';
      final bytes = [0xFF, 0xD8, 0xFF, ...List.generate(500, (i) => (i * 7 + fileNo * 31) % 256)];
      await File(path).writeAsBytes(bytes);
      idOf[path] = store.addFile(Uint8List.fromList(bytes), 'image/jpeg', name: 'img.jpg');
      await Future<void>.delayed(const Duration(milliseconds: 20));
    });
    return path;
  }

  OcrResult res(
    double? amount, {
    MoneyDirection dir = MoneyDirection.outflow,
    DateTime? date,
    String? note,
    Set<ReceiptWarning> warnings = const {},
    List<OcrResult> docs = const [],
  }) => OcrResult(
    bestAmount: amount,
    candidates: [?amount],
    rawText: 'x',
    kind: ReceiptKind.bankTransfer,
    date: date,
    hasTime: date != null,
    note: note,
    direction: dir,
    warnings: warnings,
    documents: docs,
  );

  Widget wrap(Widget home) => ProviderScope(
    child: MaterialApp(
      theme: buildTheme(Brightness.light, AppColors.seeds.first),
      locale: const Locale('vi'),
      supportedLocales: const [Locale('vi')],
      localizationsDelegates: const [GlobalMaterialLocalizations.delegate, GlobalWidgetsLocalizations.delegate, GlobalCupertinoLocalizations.delegate],
      home: home,
    ),
  );

  /// Luồng quét có đọc file thật (chữ ký ảnh, bytes): xen nhịp thời gian thật để từng bước I/O hoàn tất.
  Future<void> settle(WidgetTester t, [int n = 40]) async {
    for (var i = 0; i < n; i++) {
      await t.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 5)));
      await t.pump(const Duration(milliseconds: 16));
    }
  }

  Future<void> frames(WidgetTester t, [int n = 30]) async {
    for (var i = 0; i < n; i++) {
      await t.pump(const Duration(milliseconds: 16));
    }
  }

  Future<void> open(WidgetTester t, {Map<String, dynamic> preset = const {}, String? id, int type = TxType.expense}) async {
    t.view.physicalSize = const Size(400 * 3, 2400 * 3);
    t.view.devicePixelRatio = 3;
    addTearDown(t.view.reset);
    OcrService.debugScan ??= (_) async => null; // máy "hỗ trợ" quét → có nút Quét ảnh
    await t.pumpWidget(wrap(TransactionEditPage(type: type, id: id, preset: preset)));
    await frames(t);
  }

  /// Bấm "Quét ảnh" với các ảnh [paths]; OCR trả theo [scan] (Future điều khiển được).
  Future<void> scan(WidgetTester t, List<String> paths, Future<OcrResult?> Function(String path) fn) async {
    debugPickPhotos = () async => [for (final p in paths) (p, idOf[p])];
    OcrService.debugScan = fn;
    await t.tap(find.text('Quét ảnh'));
    await settle(t);
    await frames(t, 20);
  }

  String amountField(WidgetTester t) => t.widget<TextField>(find.byType(TextField).first).controller!.text;

  testWidgets('U07 một chứng từ rõ: điền số tiền, ngày, ghi chú — không màn trung gian', (t) async {
    await open(t);
    final p = await image(t);
    await scan(t, [p], (_) async => res(90000, date: DateTime(2026, 12, 3, 8, 11), note: 'TEST NOTE'));
    expect(amountField(t), '90.000');
    expect(find.text('TEST NOTE'), findsOneWidget);
    expect(find.textContaining('Lưu khoản chi'), findsOneWidget);
    expect(find.byType(BottomSheet), findsNothing);
  });

  testWidgets('Một lối vào ảnh: chưa có ảnh chỉ "Quét ảnh"; có ảnh rồi chỉ ô + trong dải ảnh', (t) async {
    await open(t);
    // Chưa có ảnh: chỉ nút "Quét ảnh" (chọn / chụp, đính kèm ảnh) — không thêm nút máy ảnh cạnh ghi chú
    expect(find.text('Quét ảnh'), findsOneWidget);
    expect(find.byIcon(Icons.add_a_photo_rounded), findsNothing);
    await scan(t, [await image(t)], (_) async => res(90000));
    await frames(t, 20);
    expect(find.byIcon(Icons.add_a_photo_rounded), findsOneWidget); // ô "+" trong dải ảnh
  });

  testWidgets('Tắt "Tự điền ghi chú từ ảnh": quét vẫn điền số tiền, ghi chú để trống', (t) async {
    await t.runAsync(() async => TxEntry.setScanFillsNote(store, false)); // ghi Hive ngoài thời gian giả
    await open(t);
    await scan(t, [await image(t)], (_) async => res(90000, note: 'TEST NOTE'));
    expect(amountField(t), '90.000');
    expect(find.text('TEST NOTE'), findsNothing);
  });

  testWidgets('PASTE02/03 loại còn mặc định + ảnh tiền vào → tự đổi sang khoản thu (đối xứng)', (t) async {
    await open(t);
    await scan(t, [await image(t)], (_) async => res(90000, dir: MoneyDirection.inflow));
    expect(find.textContaining('Lưu khoản thu'), findsOneWidget);
    expect(find.text('Ảnh cho thấy tiền vào'), findsOneWidget);
  });

  testWidgets('PASTE03 mở khoản thu mặc định (không chọn chủ động) + ảnh tiền ra → đổi sang khoản chi', (t) async {
    await open(t, type: TxType.income);
    await scan(t, [await image(t)], (_) async => res(50000, dir: MoneyDirection.outflow));
    expect(find.textContaining('Lưu khoản chi'), findsOneWidget);
  });

  testWidgets('PASTE04 người dùng đã chọn Chi + ảnh tiền vào → giữ Chi, gợi ý đổi một chạm', (t) async {
    await open(t, preset: {'typeChosen': true});
    await scan(t, [await image(t)], (_) async => res(90000, dir: MoneyDirection.inflow));
    expect(find.textContaining('Lưu khoản chi'), findsOneWidget);
    expect(find.text('Đổi sang Thu'), findsOneWidget);
    await t.tap(find.text('Đổi sang Thu'));
    await frames(t);
    expect(find.textContaining('Lưu khoản thu'), findsOneWidget);
  });

  testWidgets('PASTE12 người dùng đổi loại trong lúc đang đọc → kết quả không tự đổi loại', (t) async {
    await open(t);
    final c = Completer<OcrResult?>();
    await scan(t, [await image(t)], (_) => c.future);
    await t.tap(find.text('Thu').first);
    await frames(t);
    await t.tap(find.text('Chi').first);
    await frames(t);
    c.complete(res(90000, dir: MoneyDirection.inflow));
    await settle(t, 8);
    await frames(t);
    expect(find.textContaining('Lưu khoản chi'), findsOneWidget);
    expect(find.text('Đổi sang Thu'), findsOneWidget);
  });

  testWidgets('PASTE08 chưa rõ thu hay chi → giữ loại, báo chưa xác định', (t) async {
    await open(t);
    await scan(t, [await image(t)], (_) async => res(90000, dir: MoneyDirection.unknown));
    expect(find.textContaining('Lưu khoản chi'), findsOneWidget);
    expect(find.text('Chưa xác định thu hay chi'), findsOneWidget);
  });

  testWidgets('U10 sửa số tiền trong lúc đang đọc → số người dùng thắng', (t) async {
    await open(t);
    final c = Completer<OcrResult?>();
    await scan(t, [await image(t)], (_) => c.future);
    await t.enterText(find.byType(TextField).first, '55.000');
    await frames(t, 5);
    c.complete(res(90000));
    await settle(t, 8);
    await frames(t);
    expect(amountField(t), '55.000');
    expect(find.widgetWithText(ChoiceChip, '90.000 ₫'), findsOneWidget, reason: 'số đọc được thành gợi ý');
  });

  testWidgets('U15 dừng đọc rồi lưu tay → kết quả về muộn bị bỏ, lưu đúng một giao dịch', (t) async {
    await open(t);
    final c = Completer<OcrResult?>();
    await scan(t, [await image(t)], (_) => c.future);
    await t.tap(find.text('Đang đọc · Dừng'));
    await frames(t, 5);
    await t.enterText(find.byType(TextField).first, '30.000');
    c.complete(res(90000, note: 'MUON'));
    await settle(t, 8);
    await frames(t);
    expect(amountField(t), '30.000');
    expect(find.text('MUON'), findsNothing);
  });

  testWidgets('U19 hoá đơn 150k + biên lai 150k cùng một khoản → 150k, không 300k', (t) async {
    await open(t);
    final a = await image(t), b = await image(t);
    await scan(t, [a, b], (_) async => res(150000));
    expect(amountField(t), '150.000');
    expect(find.textContaining('300.000'), findsNothing);
  });

  testWidgets('U20/U21 hai hoá đơn 40k + 60k → không tự cộng; chạm "Gộp" mới thành 100k', (t) async {
    await open(t);
    final a = await image(t), b = await image(t);
    await scan(t, [a, b], (p) async => res(p == a ? 40000 : 60000));
    expect(amountField(t), '');
    expect(find.textContaining('số tiền khác nhau'), findsWidgets);
    await t.tap(find.textContaining('Gộp 2 ảnh'));
    await frames(t);
    expect(amountField(t), '100.000');
  });

  testWidgets('U22 gỡ ảnh không đổi số tiền đã có', (t) async {
    await open(t);
    final a = await image(t), b = await image(t);
    await scan(t, [a, b], (p) async => res(p == a ? 40000 : 60000));
    await t.enterText(find.byType(TextField).first, '70.000');
    await frames(t, 5);
    await t.tap(find.byIcon(Icons.close).first);
    await frames(t);
    expect(amountField(t), '70.000');
  });

  testWidgets('U23 quét lại cùng một ảnh → không quét / đính kèm lần hai', (t) async {
    await open(t);
    final a = await image(t);
    var calls = 0;
    await scan(t, [a], (_) async {
      calls++;
      return res(90000);
    });
    await scan(t, [a], (_) async {
      calls++;
      return res(90000);
    });
    expect(calls, 1);
    expect(find.text('Ảnh này đã quét rồi'), findsOneWidget);
    expect(find.byIcon(Icons.close), findsOneWidget, reason: 'chỉ một ảnh đính kèm');
  });

  testWidgets('U08 ảnh có nhiều giao dịch → chọn một, điền đúng giao dịch đã chọn', (t) async {
    await open(t);
    final docs = [res(90000, note: 'AN SANG'), res(1500000, dir: MoneyDirection.inflow, note: 'LUONG')];
    await scan(t, [await image(t)], (_) async => res(90000, note: 'AN SANG', docs: docs));
    expect(find.text('Ảnh có 2 giao dịch'), findsOneWidget);
    await t.tap(find.textContaining('LUONG'));
    await frames(t);
    expect(amountField(t), '1.500.000');
    expect(find.textContaining('Lưu khoản thu'), findsOneWidget);
    expect(find.textContaining('1.590.000'), findsNothing, reason: 'không cộng các giao dịch');
  });

  testWidgets('B22 giao dịch thất bại → không tự điền số tiền, có lưu ý', (t) async {
    await open(t);
    await scan(t, [await image(t)], (_) async => res(500000, warnings: {ReceiptWarning.failed}));
    expect(amountField(t), '');
    expect(find.textContaining('không thành công'), findsWidgets);
  });

  testWidgets('U17 sửa giao dịch cũ + quét ảnh → không tự đổi tiền / ngày / loại', (t) async {
    late String txId;
    await t.runAsync(() async {
      txId =
          store.put(E.transactions, {
                'type': TxType.expense,
                'amount': 20000,
                'accountId': accountId,
                'currencyCode': 'VND',
                'occurredAt': DateTime(2026, 11, 1, 10).toUtc().toIso8601String(),
              })['id']
              as String;
      await Future<void>.delayed(const Duration(milliseconds: 20));
    });
    await open(t, id: txId);
    await scan(t, [await image(t)], (_) async => res(90000, dir: MoneyDirection.inflow, date: DateTime(2026, 12, 3, 8, 11)));
    expect(amountField(t), '20.000');
    expect(find.textContaining('Lưu khoản chi'), findsOneWidget);
    expect(find.text('Đổi sang Thu'), findsOneWidget);
  });

  testWidgets('F01/F02 quét chưa lưu không đổi số dư; lưu chi 90.000 từ 20 triệu → 19.910.000, một giao dịch', (t) async {
    t.view.physicalSize = const Size(400 * 3, 2400 * 3);
    t.view.devicePixelRatio = 3;
    addTearDown(t.view.reset);
    OcrService.debugScan = (_) async => null;
    await t.pumpWidget(
      wrap(
        Builder(
          builder: (c) => Scaffold(
            body: Center(
              child: FilledButton(
                onPressed: () => Navigator.of(c).push(MaterialPageRoute<void>(builder: (_) => const TransactionEditPage(type: TxType.expense))),
                child: const Text('Mở'),
              ),
            ),
          ),
        ),
      ),
    );
    await t.tap(find.text('Mở'));
    await frames(t);
    await scan(t, [await image(t)], (_) async => res(90000));
    expect(store.all(E.transactions), isEmpty);
    expect(Finance(store).balance(Finance(store).account(accountId)!), 20000000);
    await t.tap(find.text('Ăn uống').first);
    await frames(t);
    await t.tap(find.textContaining('Lưu khoản chi'));
    await t.tap(find.textContaining('Lưu khoản chi'), warnIfMissed: false); // bấm đúp
    await frames(t, 60);
    final txns = store.all(E.transactions).map(Txn.new).toList();
    expect(txns, hasLength(1));
    expect((txns.single.amount, txns.single.type), (90000, TxType.expense));
    expect(Finance(store).balance(Finance(store).account(accountId)!), 19910000);
  });
}
