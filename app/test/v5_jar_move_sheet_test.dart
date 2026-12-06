// V5 — UX nạp / rút hũ (ER04): sheet có số dư hiện tại, 25/50/75% + Rút tất cả, xem trước số dư sau, lỗi inline không đóng sheet,
// số dư đổi do đồng bộ → cập nhật giới hạn & giữ bản nháp, bấm 2 lần chỉ ghi một lần, ẩn số tiền, hũ âm / hết tiền khoá rút.
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hive_ce/hive.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'package:lht_money/core/theme.dart';
import 'package:lht_money/data/jar_ledger.dart';
import 'package:lht_money/data/local_store.dart';
import 'package:lht_money/features/jar_move_sheet.dart';
import 'package:lht_money/features/jars.dart';
import 'package:lht_money/features/registry.dart';
import 'package:lht_money/providers.dart';

void main() {
  late LocalStore store;
  late String acc, jarId;
  setUpAll(() => initializeDateFormatting('vi'));
  setUp(() async {
    final dir = await Directory.systemTemp.createTemp('lht_v5jar_ui');
    Hive.init(dir.path);
    for (final b in ['records', 'meta', 'file_meta', 'local_files', 'outbox']) {
      if (Hive.isBoxOpen(b)) await Hive.box<String>(b).clear();
    }
    if (Hive.isBoxOpen('dirty')) await Hive.box<int>('dirty').clear();
    store = LocalStore();
    await store.initForTest(filesDir: '${dir.path}/f');
    services = Services.forTest(store);
    JarLedger.resetLocks();
    store.put(E.appSettings, {'baseCurrencyCode': 'VND', 'financeMonthStartDay': 1});
    store.put(E.currencies, {'code': 'VND', 'name': 'VND', 'symbol': '₫', 'decimals': 0, 'isBase': true});
    acc = store.put(E.accounts, {'name': 'Ví', 'type': 1, 'currencyCode': 'VND', 'openingBalance': 100000000})['id'] as String;
    jarId = store.put(E.savingsJars, {'name': 'Quỹ', 'targetAmount': 0, 'currencyCode': 'VND'})['id'] as String;
    store.put(E.jarTransactions, {'jarId': jarId, 'accountId': acc, 'amount': 5000000, 'occurredAt': DateTime.now().toIso8601String()});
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

  void phone(WidgetTester t, {double w = 360, double h = 1600}) {
    t.view.physicalSize = Size(w * 3, h * 3);
    t.view.devicePixelRatio = 3;
    addTearDown(t.view.reset);
    // Nhãn InfoTile dùng chung tràn với font giả Ahem trong test — không phải lỗi thật; bỏ qua riêng lỗi tràn.
    final old = FlutterError.onError;
    FlutterError.onError = (d) {
      if (!d.toString().contains('overflowed')) old?.call(d);
    };
    addTearDown(() => FlutterError.onError = old);
  }

  /// Mở sheet từ một nút (giống luồng thật), trả về kết quả qua [result].
  Widget opener({required bool deposit, List<bool>? result}) => Scaffold(
    body: Builder(
      builder: (c) => Center(
        child: TextButton(
          onPressed: () async {
            final r = await showJarMoveSheet(c, jarId: jarId, deposit: deposit);
            result?.add(r);
          },
          child: const Text('mở'),
        ),
      ),
    ),
  );

  Finder field() => find.descendant(of: find.byType(JarMoveSheet), matching: find.byType(TextField)).first;
  Finder submit() => find.descendant(of: find.byType(JarMoveSheet), matching: find.byType(FilledButton));
  String text(Key k) => (find.byKey(k).evaluate().single.widget as Text).data!;
  BigInt bal() => JarLedger.balanceUnits(store, jarId);

  /// Ghi Hive (đĩa thật) phải chạy ngoài fake-async của testWidgets: ghi trong fake-async để lại tác vụ dở làm test sau treo khi xoá hộp.
  Future<void> real(WidgetTester t, void Function() write) => t.runAsync(() async {
    write();
    await Future<void>.delayed(const Duration(milliseconds: 20));
  });

  Future<void> closeSheet(WidgetTester t) async {
    Navigator.of(t.element(find.byType(JarMoveSheet))).pop();
    await frames(t);
  }

  testWidgets('J01/J21: số dư hiện tại, nhập vượt → lỗi inline & nút khoá; Rút tất cả → xem trước về 0, lưu đúng toàn bộ', (t) async {
    phone(t);
    final result = <bool>[];
    await t.pumpWidget(wrap(opener(deposit: false, result: result)));
    await t.tap(find.text('mở'));
    await frames(t);
    expect(text(const ValueKey('jar-move-balance')), contains('5.000.000'));

    await t.enterText(field(), '5000001');
    await frames(t, 10);
    expect(find.byKey(const ValueKey('jar-move-error')), findsOneWidget);
    expect(t.widget<FilledButton>(submit()).onPressed, isNull);

    await t.tap(find.text('Rút tất cả'));
    await frames(t, 10);
    expect((t.widget<TextField>(field())).controller!.text, '5.000.000');
    expect(find.byKey(const ValueKey('jar-move-error')), findsNothing);
    expect(text(const ValueKey('jar-move-after')), endsWith('→ 0 ₫'));

    await t.tap(find.text('50%'));
    await frames(t, 10);
    expect((t.widget<TextField>(field())).controller!.text, '2.500.000');

    await t.tap(find.text('Rút tất cả'));
    await frames(t, 10);
    await real(t, () => t.widget<FilledButton>(submit()).onPressed!());
    await frames(t);
    expect(find.byType(JarMoveSheet), findsNothing);
    expect(result, [true]);
    expect(bal(), BigInt.zero);
  });

  testWidgets('J05: thiết bị khác rút khi sheet đang mở → giới hạn cập nhật ngay, giữ bản nháp, chặn lưu', (t) async {
    phone(t);
    await t.pumpWidget(wrap(opener(deposit: false)));
    await t.tap(find.text('mở'));
    await frames(t);
    await t.enterText(field(), '3000000');
    await frames(t, 10);
    expect(find.byKey(const ValueKey('jar-move-error')), findsNothing);

    await real(t, () {
      store.applyRemote(E.jarTransactions, {
        'id': 'remote-wd',
        'jarId': jarId,
        'accountId': acc,
        'amount': -4000000,
        'occurredAt': DateTime.now().toIso8601String(),
      });
      store.notifyRemoteApplied();
    });
    await frames(t, 20);
    expect(text(const ValueKey('jar-move-balance')), contains('1.000.000'));
    expect(find.textContaining('Số dư vừa thay đổi'), findsOneWidget);
    expect((t.widget<TextField>(field())).controller!.text, '3.000.000', reason: 'bản nháp giữ nguyên');
    expect(find.byKey(const ValueKey('jar-move-error')), findsOneWidget);
    expect(t.widget<FilledButton>(submit()).onPressed, isNull);
    expect(bal(), BigInt.from(1000000) * JarLedger.one);
    await closeSheet(t);
  });

  testWidgets('J06: chạm Rút 2 lần liền → đúng một bản ghi', (t) async {
    phone(t);
    await t.pumpWidget(wrap(opener(deposit: false)));
    await t.tap(find.text('mở'));
    await frames(t);
    await t.enterText(field(), '1000000');
    await frames(t, 10);
    final btn = t.widget<FilledButton>(submit());
    await real(t, () {
      btn.onPressed!();
      btn.onPressed!(); // cùng khung hình, trước khi sheet đóng
    });
    await frames(t);
    expect(store.all(E.jarTransactions).length, 2);
    expect(bal(), BigInt.from(4000000) * JarLedger.one);
  });

  testWidgets('J22: ẩn số tiền → sheet không lộ số dư / xem trước', (t) async {
    phone(t);
    await real(t, () => HomeLayout.of(store).copyWith(hideMoney: true).save(store));
    await t.pumpWidget(wrap(opener(deposit: false)));
    await t.tap(find.text('mở'));
    await frames(t);
    await t.enterText(field(), '1000000');
    await frames(t, 10);
    expect(text(const ValueKey('jar-move-balance')), '••••••');
    expect(text(const ValueKey('jar-move-after')), '•••••• → ••••••');
    expect(find.textContaining('5.000.000'), findsNothing);
    expect(find.textContaining('4.000.000'), findsNothing);
    await closeSheet(t);
  });

  testWidgets('J22: màn hũ khi ẩn số tiền — banner, danh sách lịch sử không lộ số', (t) async {
    phone(t, h: 2400);
    await real(t, () => HomeLayout.of(store).copyWith(hideMoney: true).save(store));
    await t.pumpWidget(wrap(const JarsPage()));
    await frames(t);
    expect(find.textContaining('5.000.000'), findsNothing);
    await t.pumpWidget(wrap(JarDetailPage(id: jarId)));
    await frames(t);
    expect(find.textContaining('5.000.000'), findsNothing);
    expect(find.text('••••••'), findsWidgets);
  });

  testWidgets('J16: hũ âm lịch sử → cảnh báo, Rút khoá có giải thích, Nạp vẫn mở; đối soát chỉ đọc', (t) async {
    phone(t, h: 2400);
    await real(
      t,
      () => store.applyRemote(E.jarTransactions, {
        'id': 'legacy',
        'jarId': jarId,
        'accountId': acc,
        'amount': -7000000,
        'occurredAt': DateTime.now().toIso8601String(),
      }),
    );
    await t.pumpWidget(wrap(JarDetailPage(id: jarId)));
    await frames(t);
    expect(find.byKey(const ValueKey('jar-negative-warning')), findsOneWidget);
    expect(t.widget<OutlinedButton>(find.byKey(const ValueKey('jar-withdraw'))).onPressed, isNull);
    expect(t.widget<FilledButton>(find.byKey(const ValueKey('jar-deposit'))).onPressed, isNotNull);
    expect(find.textContaining('tạm khoá rút'), findsWidgets);
    await t.tap(find.text('Xem đối soát'));
    await frames(t);
    expect(find.text('Đối soát số dư hũ'), findsOneWidget);
    expect(find.text('Bắt đầu âm'), findsOneWidget);
    expect(store.all(E.jarTransactions).length, 2, reason: 'không đổi dữ liệu');
    expect(t.takeException(), isNull);
  });

  // Giữ test này CUỐI file: lệnh xoá chạy sau hộp xác nhận (trong fake-async) — xem ghi chú ở [real].
  testWidgets('hũ hết tiền → Rút khoá kèm giải thích; xoá lịch sử chỉ trong menu có xác nhận', (t) async {
    phone(t, h: 2400);
    await real(t, () => store.put(E.jarTransactions, {'jarId': jarId, 'accountId': acc, 'amount': -5000000, 'occurredAt': DateTime.now().toIso8601String()}));
    await t.pumpWidget(wrap(JarDetailPage(id: jarId)));
    await frames(t);
    expect(t.widget<OutlinedButton>(find.byKey(const ValueKey('jar-withdraw'))).onPressed, isNull);
    expect(find.textContaining('chưa có tiền'), findsOneWidget);
    expect(find.byType(Dismissible), findsNothing, reason: 'không vuốt để xoá');
    // Xoá lần nạp 5tr sẽ làm hũ âm → báo lỗi, không ghi
    await t.tap(find.byTooltip('Thao tác').last);
    await frames(t);
    await t.tap(find.text('Xoá lần nạp'));
    await frames(t);
    expect(find.textContaining('Không xoá được'), findsOneWidget);
    expect(store.all(E.jarTransactions).length, 2);
    // Xoá lần rút → có hộp xác nhận mô tả tác động
    await frames(t, 120);
    await t.tap(find.byTooltip('Thao tác').first);
    await frames(t);
    await t.tap(find.text('Xoá lần rút'));
    await frames(t);
    expect(find.text('Xoá lần rút này?'), findsOneWidget);
    expect(find.textContaining('Không ảnh hưởng thu / chi'), findsOneWidget);
    await t.tap(find.text('Xoá'));
    await frames(t);
    expect(bal(), BigInt.from(5000000) * JarLedger.one);
  });
}
