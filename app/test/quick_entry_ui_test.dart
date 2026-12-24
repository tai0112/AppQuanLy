// Nhập nhanh — giao diện qua đúng bảng route của app: 320 dp, chữ lớn, tối/sáng, bàn phím, luồng BIDV, form đầy đủ, công tắc tắt.
import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:hive_ce/hive.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'package:lht_money/app.dart' show router;
import 'package:lht_money/core/theme.dart';
import 'package:lht_money/core/ui.dart';
import 'package:lht_money/data/local_store.dart';
import 'package:lht_money/data/logic.dart';
import 'package:lht_money/data/models.dart';
import 'package:lht_money/data/quick_entry/quick_entry_repo.dart';
import 'package:lht_money/features/common.dart';
import 'package:lht_money/features/quick_entry.dart';
import 'package:lht_money/features/registry.dart';
import 'package:lht_money/features/transactions.dart';
import 'package:lht_money/providers.dart';

const sentence = 'Sáng nay ăn phở 45k, cà phê 30k, đổ xăng 100k bằng BIDV';

/// Kho của ca giao diện: ghi Hive thật nhưng báo "đã ghi" ngay, không chờ Future / flush của Hive. Lý do: sau ca testWidgets
/// đầu tiên, khoá ghi của các box Hive treo ở vùng giờ giả đã kết thúc (có từ 153a83a, đo bằng flush trong setUp) — chờ thật thì
/// mọi ca sau treo. Ngữ nghĩa xác nhận ghi đĩa (lỗi, quá 2 giây, mở lại) được kiểm bằng Hive thật trong quick_entry_save_test.
class _AckStore extends LocalStore {
  @override
  Future<void> boxPut<T>(Box<T> box, String key, T? value) {
    unawaited(super.boxPut(box, key, value).catchError((Object _) {}));
    return Future<void>.value();
  }

  @override
  Future<void> persistMeta() => Future<void>.value();

  @override
  Future<void> persistRecords() => Future<void>.value();
}

void main() {
  late Directory dir;
  late LocalStore store;
  late ProviderContainer box; // giữ suốt tệp: ProviderScope tự huỷ kho sau mỗi ca

  setUpAll(() async {
    await initializeDateFormatting('vi');
    dir = await Directory.systemTemp.createTemp('lht_quick_ui');
    Hive.init(dir.path);
    store = _AckStore();
    await store.initForTest(filesDir: '${dir.path}/f');
    services = Services.forTest(store);
    box = ProviderContainer();
  });
  tearDownAll(() {
    try {
      dir.deleteSync(recursive: true);
    } catch (_) {}
  });

  setUp(() {
    // Dọn đồng bộ: chờ Hive (wipe/close) sau một ca testWidgets có thể treo vì ghi đĩa bắt đầu trong vùng giờ giả.
    for (final x in store.all(E.transactions).toList()) {
      store.remove(E.transactions, x['id'] as String);
    }
    final repo = QuickEntryRepo(store, QuickEntryRepo.ownerOf(null));
    repo
      ..clearDraft()
      ..saveLast(null)
      ..forgetAll();
    QuickEntryRepo.setEnabled(store, true);
    store.setMeta('txAutoLocation', 'off');
    store.put(E.appSettings, {'id': 's', 'baseCurrencyCode': 'VND', 'financeMonthStartDay': 1, 'defaultAccountId': 'cash'});
    store.put(E.currencies, {'id': 'vnd', 'code': 'VND', 'symbol': '₫', 'decimals': 0, 'isBase': true});
    store.put(E.accounts, {'id': 'cash', 'name': 'Tiền mặt', 'type': 1, 'currencyCode': 'VND', 'openingBalance': 1000000, 'sortOrder': 1});
    store.put(E.accounts, {'id': 'bidv', 'name': 'BIDV', 'type': 2, 'currencyCode': 'VND', 'openingBalance': 1000000, 'sortOrder': 2});
    for (final (id, name, type) in [('an', 'Ăn uống', 1), ('cf', 'Cà phê', 1), ('xang', 'Xăng xe', 1), ('luong', 'Lương', 2)]) {
      store.put(E.categories, {'id': id, 'name': name, 'type': type});
    }
  });

  Future<void> settle(WidgetTester t, [int n = 16]) async {
    for (var i = 0; i < n; i++) {
      await t.pump(const Duration(milliseconds: 50));
    }
  }

  Future<GoRouter> open(WidgetTester t, {Size size = const Size(320, 640), double scale = 1, Brightness brightness = Brightness.light, Object? extra}) async {
    t.view.physicalSize = size;
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
    // Bảng route thật, trang đầu là một màn trống để kiểm tra "lưu xong thì đóng".
    final r = GoRouter(
      initialLocation: '/start',
      routes: [
        GoRoute(
          path: '/start',
          builder: (_, _) => const Scaffold(body: Text('trang trước')),
        ),
        ...router.configuration.routes,
      ],
    );
    addTearDown(r.dispose);
    await t.pumpWidget(
      UncontrolledProviderScope(
        container: box,
        child: MaterialApp.router(
          theme: buildTheme(brightness, AppColors.seeds.first),
          locale: const Locale('vi'),
          supportedLocales: const [Locale('vi')],
          localizationsDelegates: const [GlobalMaterialLocalizations.delegate, GlobalWidgetsLocalizations.delegate, GlobalCupertinoLocalizations.delegate],
          builder: (c, w) => MediaQuery(
            data: MediaQuery.of(c).copyWith(textScaler: TextScaler.linear(scale)),
            child: w!,
          ),
          routerConfig: r,
        ),
      ),
    );
    r.push('/tx/quick', extra: extra);
    await settle(t);
    return r;
  }

  Future<void> type(WidgetTester t, String s) async {
    await t.enterText(find.byKey(const ValueKey('quick-text')), s);
    await settle(t, 20);
    FocusManager.instance.primaryFocus?.unfocus();
    await settle(t, 6);
  }

  List<Txn> txns() => Finance(store).transactions;
  final saveBtn = find.byKey(const ValueKey('quick-save'));

  testWidgets('BIDV: ba dòng, tổng 175.000, áp cho cả ba, lưu một lần rồi đóng màn; chạm đúp không nhân đôi', (t) async {
    await open(t);
    await type(t, sentence);
    expect(t.takeException(), isNull);
    expect(find.descendant(of: find.byKey(const ValueKey('quick-summary')), matching: find.textContaining('175.000')), findsOneWidget);
    expect(find.text('Lưu 1/3 khoản'), findsOneWidget);
    expect(txns(), isEmpty);
    await t.tap(find.byKey(const ValueKey('hint-all-bidv')));
    await settle(t);
    expect(find.text('Lưu 3 khoản'), findsOneWidget);
    await t.tap(saveBtn);
    await t.tap(saveBtn, warnIfMissed: false);
    await t.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 100)));
    await settle(t, 60);
    expect(find.text('trang trước'), findsOneWidget);
    expect(find.byType(QuickEntryPage), findsNothing);
    expect(txns(), hasLength(3));
    expect(txns().every((x) => x.accountId == 'bidv'), isTrue);
    expect(QuickEntryRepo(store, QuickEntryRepo.ownerOf(null)).draft(), isNull);
    expect(t.takeException(), isNull);
  });

  for (final (scale, b) in [(1.0, Brightness.light), (1.6, Brightness.light), (2.0, Brightness.dark)]) {
    testWidgets('320 dp, chữ ×$scale, ${b.name}: không tràn, nút Lưu nằm trong màn', (t) async {
      await open(t, scale: scale, brightness: b);
      await type(t, 'Tiệc sinh nhật bạn cùng phòng ở nhà hàng rất xa trung tâm thành phố 1.250.000, cà phê, lương về 20 triệu, đổ xăng 100k bằng BIDV');
      expect(t.takeException(), isNull);
      final r = t.getRect(saveBtn);
      expect(r.left >= 0 && r.right <= 320 && r.bottom <= 640, isTrue, reason: '$r');
      await t.drag(find.byType(ListView).first, const Offset(0, -900));
      await settle(t);
      expect(t.takeException(), isNull);
    });
  }

  testWidgets('bàn phím mở thì nút Lưu ẩn, đóng thì hiện lại', (t) async {
    await open(t);
    await type(t, 'phở 45k');
    double shown() => t.widgetList<KeyboardHideable>(find.ancestor(of: saveBtn, matching: find.byType(KeyboardHideable))).isEmpty ? -1 : t.getRect(saveBtn).top;
    expect(saveBtn.hitTestable(), findsOneWidget, reason: '${shown()}');
    t.view.viewInsets = const FakeViewPadding(bottom: 280);
    await settle(t);
    expect(saveBtn.hitTestable(), findsNothing);
    t.view.viewInsets = FakeViewPadding.zero;
    await settle(t);
    expect(saveBtn.hitTestable(), findsOneWidget);
    expect(t.takeException(), isNull);
  });

  testWidgets('sửa một dòng trong bảng: số tiền đổi, bản nháp giữ, chưa ghi sổ', (t) async {
    await open(t, size: const Size(360, 800));
    await type(t, 'phở 45k');
    await t.tap(find.text('Phở'));
    await settle(t);
    await t.enterText(find.descendant(of: find.byType(AmountField), matching: find.byType(TextField)), '50000');
    FocusManager.instance.primaryFocus?.unfocus();
    await settle(t);
    await t.tap(find.byKey(const ValueKey('line-done')));
    await settle(t);
    expect(t.takeException(), isNull);
    final d = QuickEntryRepo(store, QuickEntryRepo.ownerOf(null)).draft()!;
    expect(d.lines.single.amount, 50000);
    expect(txns(), isEmpty);
  });

  testWidgets('mở form đầy đủ rồi lưu ở đó: cùng một ID, dòng được đánh dấu xong, không nhân đôi', (t) async {
    await open(t, size: const Size(390, 844));
    await type(t, 'phở 45k, cà phê 30k');
    final id = QuickEntryRepo(store, QuickEntryRepo.ownerOf(null)).draft()!.lines.first.id;
    await t.tap(find.text('Phở'));
    await settle(t);
    await t.ensureVisible(find.text('Mở form đầy đủ'));
    await settle(t, 4);
    await t.tap(find.text('Mở form đầy đủ'));
    await settle(t, 24);
    expect(find.byType(TransactionEditPage), findsOneWidget);
    expect(t.takeException(), isNull);
    FocusManager.instance.primaryFocus?.unfocus();
    await settle(t);
    await t.tap(find.descendant(of: find.byType(TransactionEditPage), matching: find.byIcon(Icons.check_rounded)).last);
    await t.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 100)));
    await settle(t, 60);
    expect(find.byType(TransactionEditPage), findsNothing);
    expect((txns().single.id, txns().single.amount, txns().single.location), (id, 45000, null));
    expect(find.text('Lưu 1 khoản'), findsOneWidget);
    await t.tap(saveBtn);
    await t.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 100)));
    await settle(t, 60);
    expect(txns(), hasLength(2));
  });

  testWidgets('mở lại màn khi còn nháp: câu và các dòng còn nguyên', (t) async {
    final r = await open(t);
    await type(t, sentence);
    r.pop();
    await settle(t);
    r.push('/tx/quick');
    await settle(t);
    expect(t.widget<TextField>(find.byKey(const ValueKey('quick-text'))).controller!.text, sentence);
    expect(find.textContaining('Đổ xăng'), findsWidgets);
    expect(t.takeException(), isNull);
  });

  testWidgets('quá 1.000 ký tự: báo rõ, không cắt, không cho lưu', (t) async {
    await open(t);
    final long = List.filled(150, 'phở 45k').join(', ');
    await type(t, long);
    expect(find.byKey(const ValueKey('quick-error')), findsOneWidget);
    expect(t.widget<TextField>(find.byKey(const ValueKey('quick-text'))).controller!.text, long);
    expect(txns(), isEmpty);
  });

  testWidgets('đủ 20 dòng (QE-03): tách, thêm dòng, hoàn tác đều báo hết chỗ và giữ nguyên; bỏ bớt một dòng thì hoàn tác được', (t) async {
    await open(t, size: const Size(400, 3200));
    await type(t, 'siêu thị 100k, ${[for (var i = 1; i < 20; i++) 'ăn phở ${i}k'].join(', ')}');
    final c = (t.state(find.byType(QuickEntryPage)) as dynamic).c;
    expect(c.lines, hasLength(20));
    Finder line(int i) => find.byKey(ValueKey('line-${c.lines[i].id}'));

    await t.tap(line(0));
    await settle(t);
    await t.tap(find.text('Tách dòng'));
    await settle(t);
    await t.enterText(find.byType(EditableText).last, '40000');
    FocusManager.instance.primaryFocus?.unfocus();
    await settle(t);
    await t.tap(find.text('Tách'));
    await settle(t);
    expect(find.textContaining('20 khoản'), findsWidgets);
    expect((c.lines.length, c.lines[0].amount), (20, 100000.0));
    await settle(t, 100);

    final gone = c.lines[4].id;
    await t.tap(line(4));
    await settle(t);
    await t.tap(find.text('Bỏ dòng'));
    await settle(t);
    expect(c.lines, hasLength(19));
    c.addLine();
    await settle(t);
    await t.tap(find.text('Hoàn tác'));
    await settle(t);
    expect(c.lines, hasLength(20));
    expect(find.textContaining('20 khoản'), findsWidgets);
    expect(find.text('Hoàn tác'), findsOneWidget, reason: 'nút còn đó để bớt một dòng rồi hoàn tác');
    c.removeLine(c.lines.last);
    await settle(t);
    await t.tap(find.text('Hoàn tác'));
    await settle(t);
    expect((c.lines.length, c.lines[4].id), (20, gone));
    expect(t.takeException(), isNull);
    await settle(t, 100);
  });

  testWidgets('tắt công tắc: màn báo đang tắt, giao dịch cũ còn nguyên', (t) async {
    store.put(E.transactions, {
      'id': 'x',
      'type': 1,
      'amount': 1000,
      'currencyCode': 'VND',
      'accountId': 'cash',
      'categoryId': 'an',
      'occurredAt': DateTime.now().toIso8601String(),
    });
    QuickEntryRepo.setEnabled(store, false);
    await open(t);
    expect(find.text('Nhập nhanh đang tắt'), findsOneWidget);
    expect(txns(), hasLength(1));
  });

  testWidgets('ví trùng tên khi đang ẩn số tiền: vẫn phân biệt được, không lộ số dư', (t) async {
    store.put(E.accounts, {'id': 'bidv2', 'name': 'BIDV', 'type': 2, 'currencyCode': 'VND', 'openingBalance': 7654321, 'sortOrder': 3});
    HomeLayout.of(store).copyWith(hideMoney: true).save(store);
    addTearDown(() {
      HomeLayout.of(store).copyWith(hideMoney: false).save(store);
      store.remove(E.accounts, 'bidv2');
    });
    await open(t);
    await type(t, 'đổ xăng 100k bằng BIDV');
    expect(find.textContaining('7.654.321'), findsNothing);
    expect(find.textContaining('BIDV · ví số'), findsNWidgets(2));
  });

  test('khối Tổng quan: người dùng cũ nhận khối ngay sau Lối tắt, vẫn ẩn được', () {
    final old = HomeLayout.fromJson({
      'order': [
        for (final k in HomeLayout.labels.keys)
          if (k != 'entry') k,
      ],
      'hidden': <String>[],
    });
    expect(old.order.indexOf('entry'), old.order.indexOf('quick') + 1);
    expect(HomeLayout.defaults().hidden, isNot(contains('entry')));
  });
}
