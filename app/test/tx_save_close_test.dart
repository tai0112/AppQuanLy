// Bấm Lưu → form giao dịch phải TỰ ĐÓNG, về đúng màn đã mở, đúng MỘT giao dịch trong kho.
//
// Lỗi gốc (bản 1.1.1+17 … 1.1.2+19): nút + / thẻ mở form bằng OpenContainer không ghi kiểu → Dart suy luận route `Never`; form đóng bằng
// maybePop(id) → TypeError giữa lúc Navigator xử lý → giao dịch đã ghi nhưng form kẹt. Test cũ mở form bằng MaterialPageRoute nên không thấy.
// Vì vậy các ca dưới chạy trên app thật: LhtApp + bảng route GoRouter thật + khung tab, giả lập iOS.
import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hive_ce/hive.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'package:lht_money/app.dart';
import 'package:lht_money/data/grocery.dart';
import 'package:lht_money/data/local_store.dart';
import 'package:lht_money/data/models.dart';
import 'package:lht_money/data/ocr.dart';
import 'package:lht_money/data/tx_save_trace.dart';
import 'package:lht_money/features/common.dart';
import 'package:lht_money/features/nav_bar.dart';
import 'package:lht_money/features/transactions.dart';
import 'package:lht_money/providers.dart';
import 'package:table_calendar/table_calendar.dart';

/// Kho thật, chen được lỗi / hành động ngay trước khi ghi một bảng.
class FaultyStore extends LocalStore {
  void Function(String entity)? beforePut;
  bool failCommit = false;

  @override
  Map<String, dynamic> put(String entity, Map<String, dynamic> data, {bool notify = true, bool localOnly = false}) {
    beforePut?.call(entity);
    return super.put(entity, data, notify: notify, localOnly: localOnly);
  }

  @override
  void commit() {
    if (failCommit) throw StateError('commit');
    super.commit();
  }
}

class _Net implements HttpClientAdapter {
  _Net(this.reply);
  final Future<ResponseBody> Function(RequestOptions o) reply;
  int calls = 0;
  @override
  Future<ResponseBody> fetch(RequestOptions o, Stream<Uint8List>? s, Future<void>? c) {
    calls++;
    return reply(o);
  }

  @override
  void close({bool force = false}) {}
}

late FaultyStore store;
late ProviderContainer container; // dùng chung: huỷ ProviderScope sẽ dispose luôn LocalStore
late Directory dir;
late String bank;
final form = find.byType(TransactionEditPage);

int count() => store.all(E.transactions).length;
List<Map<String, dynamic>> withAmount(num v) => store.all(E.transactions).where((m) => m['amount'] == v).toList();

Future<void> frames(WidgetTester t, [int n = 60]) async {
  for (var i = 0; i < n; i++) {
    await t.pump(const Duration(milliseconds: 16));
  }
}

/// Luồng có đọc / ghi file thật: xen nhịp thời gian thật.
Future<void> settleIo(WidgetTester t, [int n = 40]) async {
  for (var i = 0; i < n; i++) {
    await t.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 5)));
    await t.pump(const Duration(milliseconds: 16));
  }
}

Future<void> openApp(WidgetTester t) async {
  t.view.physicalSize = const Size(390, 844) * 3;
  t.view.devicePixelRatio = 3;
  addTearDown(t.view.reset);
  router.go('/');
  await t.pumpWidget(UncontrolledProviderScope(container: container, child: const LhtApp()));
  await frames(t);
}

Future<void> goTab(WidgetTester t, String name) async {
  await t.tap(find.descendant(of: find.byType(StyledNavBar), matching: find.text(name)));
  await frames(t);
}

Finder inForm(Finder f) => find.descendant(of: form, matching: f);
Finder get saveButton => inForm(find.byIcon(Icons.check_rounded)).last;

Future<void> tapIn(WidgetTester t, Finder f) async {
  await t.ensureVisible(f);
  await frames(t, 20);
  await t.tap(f);
  await frames(t, 20);
}

Future<void> fill(WidgetTester t, num amount, {String? pick = 'Ăn uống'}) async {
  expect(form, findsOneWidget);
  await t.enterText(inForm(find.byType(TextField)).first, '$amount');
  FocusManager.instance.primaryFocus?.unfocus();
  await frames(t, 20);
  if (pick != null) await tapIn(t, inForm(find.text(pick)).first);
}

/// Bấm Lưu [taps] lần rồi kiểm: form đóng thật (sau khi hiệu ứng kết thúc), đúng một giao dịch, có đủ mốc nhật ký.
Future<void> saveAndCheck(WidgetTester t, num amount, {int added = 1, int taps = 1}) async {
  final route = ModalRoute.of(t.element(form))!;
  final n = count();
  for (var i = 0; i < taps; i++) {
    await t.tap(saveButton, warnIfMissed: false);
  }
  await frames(t, 90);
  expect(t.takeException(), isNull);
  expect(form, findsNothing, reason: 'form phải tự đóng');
  expect(route.isActive, isFalse);
  expect(route.animation!.status, AnimationStatus.dismissed, reason: 'hiệu ứng đóng đã chạy xong');
  expect(count(), n + added);
  expect(withAmount(amount), hasLength(1));
  final trace = TxSaveTrace.last!;
  for (final s in [TxSaveStage.written, TxSaveStage.navStart, TxSaveStage.navDone, TxSaveStage.committed, TxSaveStage.finished]) {
    expect(trace.has(s), isTrue, reason: s.label);
  }
}

Future<void> openRouter(WidgetTester t, {int type = 1, Map<String, dynamic> extra = const {}}) async {
  await openApp(t);
  unawaited(router.push('/tx/edit', extra: {'type': type, ...extra}));
  await frames(t);
}

void main() {
  final ios = TargetPlatformVariant.only(TargetPlatform.iOS);
  final logs = <String>[];

  setUpAll(() async {
    await initializeDateFormatting('vi');
    dir = await Directory.systemTemp.createTemp('lht_tx_close');
    Hive.init(dir.path);
    store = FaultyStore();
    await store.initForTest(filesDir: '${dir.path}/files');
    services = Services.forTest(store);
    container = ProviderContainer();
    store.put(E.appSettings, {'id': 's', 'baseCurrencyCode': 'VND', 'financeMonthStartDay': 1, 'firstDayOfWeek': 1});
    store.put(E.currencies, {'id': 'c', 'code': 'VND', 'name': 'VND', 'symbol': '₫', 'decimals': 0, 'symbolPosition': 1, 'isBase': true});
    final cash = store.put(E.accounts, {'name': 'Tiền mặt', 'type': 1, 'currencyCode': 'VND', 'openingBalance': 0, 'sortOrder': 0})['id'];
    store.put(E.appSettings, {'id': 's', 'defaultAccountId': cash});
    bank = store.put(E.accounts, {'name': 'Ngân hàng', 'type': 2, 'currencyCode': 'VND', 'openingBalance': 0, 'sortOrder': 1})['id'] as String;
    store.put(E.categories, {'name': 'Ăn uống', 'type': 1, 'icon': 'restaurant', 'sortOrder': 0});
    store.put(E.categories, {'name': 'Đi chợ', 'type': 1, 'icon': 'shopping_cart', 'sortOrder': 1});
    store.put(E.categories, {'name': 'Lương', 'type': 2, 'icon': 'payments', 'sortOrder': 0});
    store.setMeta('transactionsView', 'calendar');
    store.setMeta('txAutoLocation', 'off');
  });

  setUp(() {
    logs.clear();
  });
  tearDown(() {
    store
      ..beforePut = null
      ..failCommit = false
      ..onLocalChange = null;
    OcrService.debugScan = null;
    debugPickPhotos = null;
  });

  /// testWidgets kiểm `debugPrint` đã trả lại như cũ ngay khi thân test xong → đặt / trả lại trong thân.
  void app(String name, Future<void> Function(WidgetTester t) body) => testWidgets(name, (t) async {
    final realPrint = debugPrint;
    debugPrint = (m, {wrapWidth}) => logs.add(m ?? '');
    try {
      await body(t);
    } finally {
      debugPrint = realPrint;
    }
  }, variant: ios);

  group('Mở từ từng nơi', () {
    app('#5 #21 nút + ở Tổng quan (OpenContainer)', (t) async {
      await openApp(t);
      await t.tap(find.byIcon(Icons.add_rounded).last);
      await frames(t);
      await fill(t, 11000);
      await saveAndCheck(t, 11000);
      expect(t.widget<StyledNavBar>(find.byType(StyledNavBar)).selected, 0);
    });

    app('#6 nút + ở lịch: về đúng tháng, ngày, vị trí cuộn; số liệu cập nhật', (t) async {
      await openApp(t);
      await goTab(t, 'Giao dịch');
      await t.tap(find.byIcon(Icons.chevron_left_rounded).first); // xem tháng trước
      await frames(t);
      await t.drag(find.byType(TableCalendar<Txn>), const Offset(0, -120));
      await frames(t);
      TableCalendar<Txn> cal() => t.widget(find.byType(TableCalendar<Txn>));
      double offset() => Scrollable.of(t.element(find.byType(TableCalendar<Txn>))).position.pixels;
      final focused = cal().focusedDay, scroll = offset();
      final now = DateTime.now();
      expect((focused.year, focused.month), (DateTime(now.year, now.month - 1).year, DateTime(now.year, now.month - 1).month));
      expect(scroll, greaterThan(0));
      await t.tap(find.byIcon(Icons.add_rounded).last);
      await frames(t);
      await fill(t, 12000);
      await saveAndCheck(t, 12000);
      expect(cal().focusedDay, focused);
      expect(offset(), scroll);
      expect(container.read(financeProvider).transactions.any((x) => x.amount == 12000), isTrue);
    });

    app('#7 thẻ "Thêm" trong bảng ngày: về lại bảng ngày, thấy giao dịch mới đúng ngày', (t) async {
      await openApp(t);
      await goTab(t, 'Giao dịch');
      await t.tap(find.text('10').first);
      await frames(t);
      await t.tap(find.textContaining('Thêm').last);
      await frames(t);
      await fill(t, 13000);
      await saveAndCheck(t, 13000);
      expect(find.byType(BottomSheet), findsOneWidget, reason: 'bảng ngày vẫn mở');
      expect(find.descendant(of: find.byType(BottomSheet), matching: find.textContaining('13.000')), findsWidgets);
      expect(DateTime.parse(withAmount(13000).single['occurredAt'] as String).toLocal().day, 10);
    });

    app('#22 MaterialPageRoute', (t) async {
      await openApp(t);
      unawaited(services.notifier.navigatorKey.currentState!.push(MaterialPageRoute<void>(builder: (_) => const TransactionEditPage())));
      await frames(t);
      await fill(t, 14000);
      await saveAndCheck(t, 14000);
    });

    app('#1 #23 GoRouter /tx/edit, khoản chi', (t) async {
      await openRouter(t);
      await fill(t, 15000);
      await saveAndCheck(t, 15000);
      expect(router.state.uri.path, '/');
    });

    app('route kiểu Never (OpenContainer không ghi kiểu ở nơi khác) vẫn đóng được', (t) async {
      await openApp(t);
      unawaited(services.notifier.navigatorKey.currentState!.push(MaterialPageRoute<Never>(builder: (_) => const TransactionEditPage())));
      await frames(t);
      await fill(t, 15500);
      await saveAndCheck(t, 15500);
    });

    app('mọi OpenContainer mở form đều có kiểu nhận được kết quả bất kỳ', (t) async {
      await openApp(t);
      await t.tap(find.byIcon(Icons.add_rounded).last);
      await frames(t);
      final route = ModalRoute.of(t.element(form))!;
      services.notifier.navigatorKey.currentState!.pop<Object?>('kết quả');
      await frames(t);
      expect(t.takeException(), isNull);
      expect(route.isActive, isFalse);
      expect(await route.popped, 'kết quả');
    });
  });

  group('Loại giao dịch', () {
    app('#2 thu nhập', (t) async {
      await openRouter(t, type: TxType.income);
      await fill(t, 21000, pick: 'Lương');
      await saveAndCheck(t, 21000);
      expect(withAmount(21000).single['type'], TxType.income);
    });

    app('#3 chuyển khoản', (t) async {
      await openRouter(t, type: TxType.transfer);
      await fill(t, 22000, pick: null);
      await tapIn(t, inForm(find.text('Ngân hàng')).last);
      await saveAndCheck(t, 22000);
      expect(withAmount(22000).single['toAccountId'], bank);
    });

    app('#4 sửa giao dịch (mở từ thẻ trong bảng ngày)', (t) async {
      await openApp(t);
      await goTab(t, 'Giao dịch');
      await t.tap(find.text('10').first);
      await frames(t);
      await t.tap(find.descendant(of: find.byType(BottomSheet), matching: find.textContaining('13.000')).last);
      await frames(t);
      expect(find.text('Sửa giao dịch'), findsOneWidget);
      await fill(t, 23000, pick: null);
      await saveAndCheck(t, 23000, added: 0);
      expect(withAmount(13000), isEmpty);
    });

    app('#17 giao dịch định kỳ: đúng một quy tắc lặp', (t) async {
      await openRouter(t);
      await fill(t, 24000);
      await tapIn(t, inForm(find.text('Hằng tuần')));
      final n = store.all(E.recurringRules).length;
      await saveAndCheck(t, 24000);
      expect(store.all(E.recurringRules), hasLength(n + 1));
    });

    app('#16 vượt định mức: cảnh báo, form vẫn đóng', (t) async {
      final b = store.put(E.budgets, {
        'name': 'Tháng',
        'scope': 1,
        'limitAmount': 1000,
        'period': 2,
        'currencyCode': 'VND',
        'warnPercent': 80,
        'isActive': true,
      });
      await openRouter(t);
      await fill(t, 25000);
      await t.tap(saveButton);
      await frames(t, 40);
      expect(find.textContaining('Đã vượt định mức'), findsWidgets);
      await frames(t, 60);
      expect(form, findsNothing);
      expect(withAmount(25000), hasLength(1));
      expect(TxSaveTrace.last!.has(TxSaveStage.budget), isTrue);
      store.remove(E.budgets, b['id'] as String);
      await frames(t, 300);
    });

    app('#8 đi chợ: lưu → về kế hoạch → liên kết đúng id giao dịch', (t) async {
      Map<String, dynamic>? patched;
      Map<String, dynamic> plan() => {
        'id': 'p1',
        'name': 'Chợ cuối tuần',
        'revision': patched == null ? 1 : 2,
        'status': patched == null ? 'shopping' : 'done',
        'transactionId': patched?['transactionId'],
        'items': <Object>[],
        'budgetVnd': 26000,
      };
      final net = _Net((o) async {
        if (o.method == 'PATCH') patched = (o.data as Map).cast<String, dynamic>();
        if (!o.uri.path.contains('/grocery/plans/p1')) throw const SocketException('off');
        return ResponseBody.fromString(
          jsonEncode({'data': plan()}),
          200,
          headers: {
            Headers.contentTypeHeader: [Headers.jsonContentType],
          },
        );
      });
      services.api.testAdapter = net;
      await openApp(t);
      unawaited(router.push('/grocery/plan/p1'));
      await frames(t);
      final create = find.textContaining('Tạo giao dịch chi');
      await t.ensureVisible(create);
      await frames(t, 10);
      await t.tap(create);
      await frames(t);
      await fill(t, 26000, pick: null);
      await saveAndCheck(t, 26000);
      expect(router.state.uri.path, '/grocery/plan/p1');
      expect(withAmount(26000).single['id'], planTxId('p1'));
      expect(patched?['transactionId'], planTxId('p1'));
      expect(find.text('Đã lưu giao dịch chi, chưa liên kết'), findsNothing);
    });
  });

  group('Ảnh, OCR, vị trí, bàn phím', () {
    Future<(String, String)> image(WidgetTester t, int seed) async {
      final path = '${dir.path}/img_$seed.jpg';
      late String id;
      await t.runAsync(() async {
        final bytes = Uint8List.fromList([0xFF, 0xD8, 0xFF, ...List.generate(500, (i) => (i * 7 + seed * 31) % 256)]);
        await File(path).writeAsBytes(bytes);
        id = store.addFile(bytes, 'image/jpeg', name: 'a.jpg');
        await Future<void>.delayed(const Duration(milliseconds: 20));
      });
      return (path, id);
    }

    app('#9 #10 ảnh hoá đơn + OCR điền số tiền → lưu kèm đúng một ảnh, form đóng', (t) async {
      final (path, id) = await image(t, 1);
      OcrService.debugScan = (_) async =>
          const OcrResult(bestAmount: 31000, candidates: [31000], rawText: 'x', kind: ReceiptKind.bankTransfer, direction: MoneyDirection.outflow);
      debugPickPhotos = () async => [(path, id)];
      await openRouter(t);
      await tapIn(t, inForm(find.text('Quét ảnh')));
      await settleIo(t);
      await tapIn(t, inForm(find.text('Ăn uống')).first);
      await saveAndCheck(t, 31000);
      final tx = withAmount(31000).single['id'];
      expect(store.all(E.attachments).where((a) => a['ownerId'] == tx).map((a) => a['fileId']), [id]);
    });

    app('#10b lưu khi OCR còn chạy: form đóng ngay, kết quả về muộn bị bỏ', (t) async {
      final (path, id) = await image(t, 2);
      final gate = Completer<OcrResult?>();
      OcrService.debugScan = (_) => gate.future;
      debugPickPhotos = () async => [(path, id)];
      await openRouter(t);
      await fill(t, 32000);
      await tapIn(t, inForm(find.text('Quét ảnh')));
      await settleIo(t, 10);
      await saveAndCheck(t, 32000);
      gate.complete(const OcrResult(bestAmount: 99, candidates: [99], rawText: 'x', kind: ReceiptKind.bankTransfer, direction: MoneyDirection.outflow));
      await settleIo(t, 10);
      expect(t.takeException(), isNull);
      expect(withAmount(32000), hasLength(1));
    });

    for (final late_ in [false, true]) {
      app('#11 vị trí tự động ${late_ ? 'về SAU khi lưu → gắn thêm, không mở lại / không nhân đôi' : 'về trước khi lưu'}', (t) async {
        final gate = Completer<bool>();
        if (!late_) gate.complete(true);
        const ch = MethodChannel('flutter.baseflow.com/geolocator');
        t.binding.defaultBinaryMessenger.setMockMethodCallHandler(
          ch,
          (c) async => switch (c.method) {
            'isLocationServiceEnabled' => await gate.future,
            'checkPermission' => 2,
            'getLastKnownPosition' => {'latitude': 10.5, 'longitude': 106.5, 'timestamp': DateTime.now().millisecondsSinceEpoch},
            _ => null,
          },
        );
        store.setMeta('txAutoLocation', null);
        addTearDown(() {
          store.setMeta('txAutoLocation', 'off');
          t.binding.defaultBinaryMessenger.setMockMethodCallHandler(ch, null);
        });
        final amount = late_ ? 34000 : 33000;
        await openRouter(t);
        await fill(t, amount);
        await saveAndCheck(t, amount);
        if (late_) {
          expect(withAmount(amount).single['latitude'], isNull);
          gate.complete(true);
          await frames(t);
        }
        expect(withAmount(amount).single['latitude'], 10.5);
      });
    }

    app('#12 bàn phím đang mở (nút Lưu ẩn theo thiết kế): đóng bàn phím rồi lưu ngay khi ô tiền còn focus', (t) async {
      await openRouter(t);
      await fill(t, 35000);
      await t.showKeyboard(inForm(find.byType(TextField)).first);
      t.view.viewInsets = const FakeViewPadding(bottom: 336 * 3);
      await frames(t, 30);
      t.view.viewInsets = FakeViewPadding.zero;
      await frames(t, 30);
      await saveAndCheck(t, 35000);
    });
  });

  group('Mạng', () {
    for (final (name, hang) in [('#14 mất Internet', false), ('#15 máy chủ không phản hồi', true)]) {
      app('$name: form đóng, không chờ đồng bộ', (t) async {
        final net = _Net((o) => hang ? Completer<ResponseBody>().future : Future.error(const SocketException('off')));
        services.api.testAdapter = net;
        await t.runAsync(
          () async => services.api.saveTokens({
            'accessToken': 'a',
            'refreshToken': 'r',
            'user': {'id': 'u1', 'displayName': 'A'},
          }),
        );
        store.onLocalChange = services.sync.schedule;
        final amount = hang ? 42000 : 41000;
        await openRouter(t);
        await fill(t, amount);
        await saveAndCheck(t, amount);
        await frames(t, 130); // qua mốc hẹn đồng bộ 1,5 giây
        expect(net.calls, greaterThan(0), reason: 'đồng bộ có thật sự thử gọi máy chủ');
        expect(form, findsNothing);
        expect(store.isDirty(E.transactions, withAmount(amount).single['id'] as String), isTrue, reason: 'vẫn chờ đồng bộ');
        store.onLocalChange = null;
        services.api.clearTokens();
        await t.pump(const Duration(seconds: 30));
      });
    }
  });

  group('Một lần, lỗi giữa chừng, bị che', () {
    app('#18 bấm Lưu liên tục 6 lần → một giao dịch', (t) async {
      await openApp(t);
      await t.tap(find.byIcon(Icons.add_rounded).last);
      await frames(t);
      await fill(t, 51000);
      await saveAndCheck(t, 51000, taps: 6);
    });

    app('#19 Lưu và thêm tiếp: form ở lại, trống; lưu tiếp là giao dịch khác', (t) async {
      await openApp(t);
      await t.tap(find.byIcon(Icons.add_rounded).last);
      await frames(t);
      await fill(t, 52000);
      await t.tap(inForm(find.text('Lưu và thêm tiếp')));
      await frames(t);
      expect(form, findsOneWidget);
      expect(t.widget<TextField>(inForm(find.byType(TextField)).first).controller!.text, '');
      await fill(t, 53000);
      await saveAndCheck(t, 53000);
      expect(withAmount(52000), hasLength(1));
    });

    app('giao dịch có thể trùng: Huỷ → ở lại, bấm lại được; Vẫn lưu → đóng', (t) async {
      for (final ok in ['Huỷ', 'Vẫn lưu']) {
        if (ok == 'Huỷ') {
          await openRouter(t);
          await fill(t, 53000);
        }
        await t.tap(saveButton);
        await frames(t, 30);
        expect(find.text('Giao dịch có thể bị trùng'), findsOneWidget);
        await t.tap(find.text(ok));
        await frames(t, 90);
        expect(form, ok == 'Huỷ' ? findsOneWidget : findsNothing);
        expect(withAmount(53000), hasLength(ok == 'Huỷ' ? 1 : 2));
      }
    });

    app('bỏ thay đổi khi chưa lưu: vẫn hỏi; Huỷ giữ nguyên', (t) async {
      await openRouter(t);
      await fill(t, 54000);
      await t.binding.handlePopRoute();
      await frames(t, 30);
      expect(find.text('Bỏ thay đổi?'), findsOneWidget);
      await t.tap(find.text('Huỷ'));
      await frames(t, 30);
      expect(form, findsOneWidget);
      expect(withAmount(54000), isEmpty);
    });

    app('lỗi TRƯỚC khi ghi: giữ dữ liệu, bấm lại được, đúng một giao dịch', (t) async {
      await openRouter(t);
      await fill(t, 55000);
      store.beforePut = (e) => e == E.transactions ? throw StateError('đĩa đầy') : null;
      await t.tap(saveButton);
      await frames(t, 30);
      expect(form, findsOneWidget);
      expect(find.textContaining('Chưa lưu được giao dịch'), findsWidgets);
      expect(withAmount(55000), isEmpty);
      expect(t.widget<TextField>(inForm(find.byType(TextField)).first).controller!.text, contains('55'));
      expect(TxSaveTrace.last!.has(TxSaveStage.error), isTrue);
      store.beforePut = null;
      await saveAndCheck(t, 55000);
    });

    app('#24 lỗi SAU khi ghi (quy tắc lặp, commit): vẫn đóng, không ghi lại, có SAVE_ERROR + stack', (t) async {
      await openRouter(t);
      await fill(t, 56000);
      await tapIn(t, inForm(find.text('Hằng tuần')));
      store
        ..beforePut = ((e) => e == E.recurringRules ? throw StateError('số bí mật 56000') : null)
        ..failCommit = true;
      await t.tap(saveButton);
      await frames(t, 90);
      expect(t.takeException(), isNull);
      expect(form, findsNothing);
      expect(withAmount(56000), hasLength(1));
      final out = logs.where((l) => l.contains('[tx-save')).join('\n');
      expect(out, contains('SAVE_ERROR recurring StateError'));
      expect(out, contains('SAVE_ERROR commit StateError'));
      expect(out, contains('_runSave'), reason: 'có stack trace');
      expect(out, isNot(contains('56000')), reason: 'nhật ký không lộ số tiền / nội dung lỗi');
    });

    app('#24 lỗi khi đính kèm ảnh sau khi ghi: báo người dùng, form đóng', (t) async {
      const id = 'file-x';
      OcrService.debugScan = (_) async => null;
      debugPickPhotos = () async => [('${dir.path}/khong-co.jpg', id)];
      await openRouter(t);
      await fill(t, 57000);
      await tapIn(t, inForm(find.text('Quét ảnh')));
      await settleIo(t);
      store.beforePut = (e) => e == E.attachments ? throw StateError('x') : null;
      await t.tap(saveButton);
      await frames(t, 40);
      expect(find.textContaining('chưa đính kèm được ảnh'), findsWidgets);
      await frames(t, 60);
      expect(form, findsNothing);
      expect(withAmount(57000), hasLength(1));
    });

    app('#25 form bị hộp thoại che lúc lưu: không đóng nhầm hộp thoại; đóng hộp thoại xong form tự đóng', (t) async {
      await openApp(t);
      await t.tap(find.byIcon(Icons.add_rounded).last);
      await frames(t);
      await fill(t, 58000);
      final nav = services.notifier.navigatorKey.currentState!;
      store.beforePut = (e) {
        if (e != E.transactions) return;
        store.beforePut = null;
        showDialog<void>(
          context: nav.context,
          builder: (_) => const AlertDialog(content: Text('CHE')),
        );
      };
      await t.tap(saveButton);
      await frames(t, 60);
      expect(find.text('CHE'), findsOneWidget, reason: 'không đóng nhầm hộp thoại');
      expect(form, findsOneWidget);
      expect(withAmount(58000), hasLength(1));
      nav.pop();
      await frames(t, 120);
      expect(t.takeException(), isNull);
      expect(find.text('CHE'), findsNothing);
      expect(form, findsNothing, reason: 'form tự đóng khi hiện lại trên cùng');
      expect(withAmount(58000), hasLength(1));
      expect(find.byType(StyledNavBar), findsOneWidget);
    });

    app('#25 banner (OverlayEntry) phía trên không cản việc đóng', (t) async {
      await openRouter(t);
      await fill(t, 59000);
      final entry = OverlayEntry(
        builder: (_) => const Align(alignment: Alignment.topCenter, child: Text('BANNER')),
      );
      services.notifier.navigatorKey.currentState!.overlay!.insert(entry);
      await frames(t, 5);
      await saveAndCheck(t, 59000);
      entry.remove();
      entry.dispose();
    });
  });

  group('#20 dữ liệu lớn', () {
    var total = 0;
    for (final n in [1000, 10000, 50000]) {
      app('$n giao dịch', (t) async {
        final accs = store.all(E.accounts), cats = store.all(E.categories).where((c) => c['type'] == 1).toList();
        final now = DateTime.now();
        for (; total < n; total++) {
          store.put(E.transactions, notify: false, {
            'type': 1,
            'amount': 1,
            'currencyCode': 'VND',
            'accountId': accs[total % accs.length]['id'],
            'categoryId': cats[total % cats.length]['id'],
            'occurredAt': now.subtract(Duration(minutes: total * 13)).toUtc().toIso8601String(),
          });
        }
        store.put(E.budgets, {
          'id': 'big',
          'name': 'To',
          'scope': 1,
          'limitAmount': 1e9,
          'period': 2,
          'currencyCode': 'VND',
          'warnPercent': 80,
          'isActive': true,
        });
        await openApp(t);
        await goTab(t, 'Giao dịch');
        await t.tap(find.byIcon(Icons.add_rounded).last);
        await frames(t);
        await fill(t, 60000 + n);
        await saveAndCheck(t, 60000 + n);
        // ignore: avoid_print
        print('$n giao dịch: ${[for (final e in TxSaveTrace.last!.entries) '${e.stage.label}=${e.ms}ms'].join(' ')}');
      });
    }
  });
}
