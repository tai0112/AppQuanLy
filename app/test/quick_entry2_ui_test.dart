// Quick Entry 2.0, giao diện: bỏ dòng, hoàn tác, sửa số tại chỗ, bảng gọn, mở từ widget, giữ nút + để nói, form, lịch, cài đặt.
// Bảng route thật của app, dịch vụ nhận diện GIẢ. Đây không phải bằng chứng về micro hay widget trên điện thoại.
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
import 'package:lht_money/data/local_store.dart';
import 'package:lht_money/data/logic.dart';
import 'package:lht_money/data/models.dart';
import 'package:lht_money/data/quick_entry/entry_draft.dart';
import 'package:lht_money/data/quick_entry/quick_entry_repo.dart';
import 'package:lht_money/data/quick_entry/quick_prefs.dart';
import 'package:lht_money/features/registry.dart' show HomeLayout;
import 'package:lht_money/data/quick_entry/voice_input.dart';
import 'package:lht_money/features/quick_entry.dart';
import 'package:lht_money/features/quick_entry_voice.dart';
import 'package:lht_money/features/quick_entry_form.dart';
import 'package:lht_money/features/quick_entry_open.dart';
import 'package:lht_money/features/quick_entry_settings.dart';
import 'package:lht_money/features/transactions.dart';
import 'package:lht_money/providers.dart';

import 'support/fake_speech.dart';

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
  final mic = FakeSpeech();

  setUpAll(() async {
    await initializeDateFormatting('vi');
    dir = await Directory.systemTemp.createTemp('lht_quick_ui');
    Hive.init(dir.path);
    store = _AckStore();
    await store.initForTest(filesDir: '${dir.path}/f');
    services = Services.forTest(store);
    box = ProviderContainer(overrides: [speechEngineProvider.overrideWithValue(mic)]);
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
    repo
      ..voice = true
      ..voiceButton = true
      ..voiceHome = false
      ..markVoiceIntroSeen();
    unawaited(box.read(voiceInputProvider).reset());
    box.invalidate(quickDraftHubProvider); // ca trước có thể kết thúc khi màn nháp còn mở
    mic
      ..runs.clear()
      ..starts = 0
      ..stops = 0
      ..cancels = 0
      ..fail = null
      ..gate = null
      ..supported = true;
    const QuickPrefs().save(repo);
    HomeLayout.of(store).copyWith(hideMoney: false).save(store);
    txAddDate.value = null;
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

  Future<GoRouter> open(
    WidgetTester t, {
    Size size = const Size(390, 844),
    double scale = 1,
    Brightness brightness = Brightness.light,
    Object? extra,
    String? path = '/tx/quick',
    Widget? start,
  }) async {
    t.view.physicalSize = size;
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
    // Bảng route thật, trang đầu là một màn trống để kiểm tra "lưu xong thì đóng".
    final r = GoRouter(
      initialLocation: '/start',
      routes: [
        GoRoute(
          path: '/start',
          builder: (_, _) => start ?? const Scaffold(body: Text('trang trước')),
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
    if (path != null) r.push(path, extra: extra);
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

  final micBtn = find.byKey(const ValueKey('quick-mic'));
  final panel = find.byKey(const ValueKey('voice-panel'));
  Finder k(String key) => find.byKey(ValueKey(key));
  EntryDraft draft() => QuickEntryRepo(store, QuickEntryRepo.ownerOf(null)).draft()!;
  VoiceInput voice() => box.read(voiceInputProvider);

  Future<void> tap(WidgetTester t, Finder f) async {
    await t.ensureVisible(f);
    await settle(t, 8);
    await t.tap(f);
    await settle(t, 10);
  }

  void prefs(QuickPrefs p) => p.save(QuickEntryRepo(store, QuickEntryRepo.ownerOf(null)));
  QuickEntryRepo repo() => QuickEntryRepo(store, QuickEntryRepo.ownerOf(null));
  Finder removeOf(String note) => k('remove-${draft().lines.firstWhere((l) => l.note == note).id}');
  Finder amountOf(String note) => k('amount-${draft().lines.firstWhere((l) => l.note == note).id}');

  /// Kết quả cuối của lượt đang nghe.
  Future<void> heard(WidgetTester t, String s) async {
    mic.last.onFinal(s);
    await settle(t);
  }

  group('màn duyệt', () {
    testWidgets('Lưu 3 khoản · 130.000 → bỏ Cà phê còn 105.000 → Hoàn tác về 130.000 đúng ID', (t) async {
      await open(t);
      await type(t, 'phở 45k, cà phê 25k, xăng 60k');
      final ids = [for (final l in draft().lines) l.id];
      expect(find.text('Lưu 3 khoản'), findsOneWidget);
      expect(find.descendant(of: saveBtn, matching: find.textContaining('130.000')), findsOneWidget);
      await tap(t, removeOf('Cà phê'));
      expect(find.text('Đã bỏ Cà phê'), findsOneWidget);
      expect(find.text('Lưu 2 khoản'), findsOneWidget);
      expect(find.descendant(of: saveBtn, matching: find.textContaining('105.000')), findsOneWidget);
      await tap(t, find.text('Hoàn tác'));
      expect(find.descendant(of: saveBtn, matching: find.textContaining('130.000')), findsOneWidget);
      expect([for (final l in draft().lines) l.id], ids);
      expect(txns(), isEmpty, reason: 'chưa bấm Lưu thì chưa ghi sổ');
    });

    testWidgets('lời báo ẩn sau 5 giây, nút Hoàn tác ở thanh trên vẫn lùi được nhiều bước', (t) async {
      await open(t);
      await type(t, 'phở 45k, cà phê 25k, xăng 60k');
      await tap(t, removeOf('Cà phê'));
      await tap(t, removeOf('Phở'));
      await t.pump(const Duration(seconds: 6));
      await settle(t);
      expect(k('undo-bar'), findsNothing);
      await tap(t, k('quick-undo'));
      expect(find.text('Còn hoàn tác được: Cà phê'), findsOneWidget);
      await tap(t, find.text('Hoàn tác'));
      expect([for (final l in draft().lines) l.note], ['Phở', 'Cà phê', 'Xăng']);
      expect(k('quick-undo'), findsNothing);
    });

    testWidgets('vuốt trái bỏ dòng, vuốt phải thì không; tắt trong cài đặt thì vuốt trái cũng không', (t) async {
      await open(t);
      await type(t, 'phở 45k, cà phê 25k');
      await t.drag(k('line-${draft().lines.first.id}'), const Offset(320, 0));
      await settle(t);
      expect(draft().lines.length, 2);
      await t.drag(k('line-${draft().lines.first.id}'), const Offset(-360, 0));
      await settle(t, 24);
      expect([for (final l in draft().lines) l.note], ['Cà phê']);
      expect(find.text('Đã bỏ Phở'), findsOneWidget);
      prefs(const QuickPrefs(swipeRemove: false));
      store.notifyRemoteApplied();
      await settle(t);
      await t.drag(k('line-${draft().lines.first.id}'), const Offset(-360, 0));
      await settle(t, 24);
      expect(draft().lines.length, 1);
    });

    testWidgets('nút × đủ 48, cách xa số tiền; hai nút không chồng nhau ở 320 dp chữ to', (t) async {
      await open(t, size: const Size(320, 640), scale: 1.6);
      await type(t, 'phở 45k');
      final x = t.getRect(removeOf('Phở')), a = t.getRect(amountOf('Phở'));
      expect(x.width >= 48 && x.height >= 48 && a.height >= 44, isTrue, reason: '$x $a');
      expect(x.overlaps(a), isFalse, reason: '$x $a');
      expect(t.takeException(), isNull);
    });

    testWidgets('chạm số tiền: sửa ngay tại chỗ, nút Lưu đổi theo, không mở bảng khác', (t) async {
      await open(t);
      await type(t, 'phở 45k, cà phê 25k');
      await tap(t, amountOf('Phở'));
      await t.enterText(k('amount-inline'), '50000');
      await settle(t, 4);
      expect(find.descendant(of: saveBtn, matching: find.textContaining('75.000')), findsOneWidget);
      expect(k('line-done'), findsNothing);
      await t.testTextInput.receiveAction(TextInputAction.done);
      await settle(t);
      expect(k('amount-inline'), findsNothing);
      expect(draft().lines.first.amount, 50000);
    });

    testWidgets('Bỏ lượt: giữ dòng đã sửa; bấm lần nữa phải xác nhận', (t) async {
      await open(t);
      await tap(t, micBtn);
      await heard(t, 'ăn phở ba mươi lăm nghìn, cà phê hai mươi lăm nghìn');
      await tap(t, amountOf('Ăn phở'));
      await t.enterText(k('amount-inline'), '40000');
      FocusManager.instance.primaryFocus?.unfocus();
      await settle(t);
      await tap(t, find.text('Bỏ lượt'));
      expect(find.text('Đã bỏ 1 khoản của lượt nói, giữ 1 khoản đã sửa'), findsOneWidget);
      expect(draft().lines.single.amount, 40000);
      await tap(t, find.text('Bỏ lượt'));
      expect(find.text('Bỏ cả khoản đã sửa?'), findsOneWidget);
      await tap(t, find.text('Huỷ'));
      expect(draft().lines.length, 1);
      await tap(t, find.text('Bỏ lượt'));
      await tap(t, find.text('Bỏ 1 khoản'));
      expect(repo().draft()?.lines ?? const [], isEmpty);
      await tap(t, find.text('Hoàn tác'));
      await tap(t, find.text('Hoàn tác'));
      expect([for (final l in draft().lines) l.amount], [40000, 25000]);
    });

    testWidgets('Bỏ hết phải xác nhận, hoàn tác được trong một lần', (t) async {
      await open(t);
      await type(t, 'phở 45k, cà phê 25k');
      await tap(t, find.byTooltip('Thêm'));
      await tap(t, find.text('Bỏ hết các khoản'));
      await tap(t, find.text('Huỷ'));
      expect(draft().lines.length, 2);
      await tap(t, find.byTooltip('Thêm'));
      await tap(t, find.text('Bỏ hết các khoản'));
      await tap(t, find.text('Bỏ hết'));
      await tap(t, find.text('Hoàn tác'));
      expect(draft().lines.length, 2);
    });

    testWidgets('ẩn số tiền: không lộ ở dòng, tóm tắt, nút Lưu, lời báo và nhãn trợ năng', (t) async {
      HomeLayout.of(store).copyWith(hideMoney: true).save(store);
      final sem = t.ensureSemantics();
      await open(t);
      await type(t, 'phở 45k, cà phê 25k');
      FocusManager.instance.primaryFocus?.unfocus();
      await tap(t, removeOf('Cà phê'));
      expect(find.textContaining('45.000'), findsNothing);
      expect(find.textContaining('25.000'), findsNothing);
      expect(find.bySemanticsLabel(RegExp(r'45\.000|25\.000')), findsNothing);
      expect(find.text('Lưu 1 khoản'), findsOneWidget);
      sem.dispose();
    });

    testWidgets('thu lẫn chi: nút Lưu không cộng chung, tóm tắt tách hai số', (t) async {
      await open(t);
      await type(t, 'phở 45k, lương về 20 triệu');
      expect(find.descendant(of: saveBtn, matching: find.textContaining('·')), findsNothing);
      expect(find.textContaining('Chi 45.000'), findsOneWidget);
    });

    testWidgets('Nói thêm ở thanh dưới nối vào nháp, không đổi dòng cũ', (t) async {
      await open(t);
      await type(t, 'phở 45k');
      final id = draft().lines.single.id;
      await tap(t, k('quick-more'));
      expect(mic.starts, 1);
      await heard(t, 'cà phê hai mươi lăm nghìn');
      expect([draft().lines.length, draft().lines.first.id], [2, id]);
    });

    testWidgets('hủy lượt A rồi nói B: kết quả trễ của A không vào nháp', (t) async {
      await open(t);
      await tap(t, micBtn);
      final a = mic.last;
      await tap(t, k('voice-cancel'));
      await tap(t, micBtn);
      a.onFinal('ăn phở ba mươi lăm nghìn');
      await settle(t);
      expect(repo().draft(), isNull);
      await heard(t, 'cà phê hai mươi lăm nghìn');
      expect(draft().lines.single.note, 'Cà phê');
    });
  });

  group('bảng gọn', () {
    testWidgets('mở ở 2/3 màn, mở rộng bằng nút, bàn phím mở thì nút Lưu ở trên bàn phím; kéo xuống là đóng và giữ nháp', (t) async {
      await open(t, extra: {'compact': true});
      double top() => t.getRect(k('quick-sheet')).top;
      expect(top(), greaterThan(200));
      await tap(t, k('quick-expand'));
      expect(top(), lessThan(5));
      await tap(t, k('quick-expand'));
      await type(t, 'phở 45k');
      t.view.viewInsets = const FakeViewPadding(bottom: 300);
      await settle(t);
      expect(top(), lessThan(5));
      expect(t.getRect(saveBtn).bottom, lessThanOrEqualTo(544));
      t.view.viewInsets = FakeViewPadding.zero;
      await tap(t, k('quick-expand'));
      await t.fling(find.text('Nhập nhanh').first, const Offset(0, 300), 1500);
      await settle(t, 20);
      expect(find.byType(QuickEntryPage), findsNothing);
      expect(draft().lines.single.amount, 45000);
      expect(t.takeException(), isNull);
    });

    testWidgets('nói xong: bảng cao thêm, phần chép lời còn một hàng, thấy trọn khoản đầu và nút Lưu', (t) async {
      await open(t, extra: {'compact': true, 'mode': 'voiceReady'});
      final before = t.getRect(k('quick-sheet')).top;
      await tap(t, k('voice-ready'));
      mic.last.onFinal('ăn sáng ba mươi lăm nghìn cà phê hai mươi lăm nghìn đổ xăng bảy mươi nghìn');
      await settle(t, 30);
      expect(t.getRect(k('quick-sheet')).top, lessThan(before - 100));
      expect(t.getRect(panel).height, lessThan(90));
      expect(t.getRect(k('swipe-${draft().lines.first.id}')).bottom, lessThan(t.getRect(k('quick-summary')).top));
      expect(k('quick-more').hitTestable(), findsOneWidget);
      expect(find.text('Bỏ lượt'), findsOneWidget);
      await tap(t, k('voice-dismiss'));
      expect(panel, findsNothing);
      expect(draft().lines.length, 3);
    });

    for (final (scale, b) in [(1.0, Brightness.light), (2.0, Brightness.dark)]) {
      testWidgets('320 dp, chữ ×$scale, ${b.name}: không tràn khi có dòng, lời báo hoàn tác, bảng nói lớn', (t) async {
        await open(t, size: const Size(320, 568), scale: scale, brightness: b, extra: {'compact': true, 'mode': 'voiceReady'});
        expect(k('voice-ready'), findsOneWidget);
        await type(t, 'Tiệc sinh nhật bạn cùng phòng ở nhà hàng xa 1.250.000, cà phê 25k, lương về 20 triệu');
        await t.scrollUntilVisible(
          removeOf('Cà phê'),
          80,
          scrollable: find.descendant(of: find.byType(ListView).first, matching: find.byType(Scrollable)).first,
        );
        await tap(t, removeOf('Cà phê'));
        expect(k('undo-bar'), findsOneWidget);
        expect(saveBtn.hitTestable(), findsOneWidget);
        expect(t.takeException(), isNull);
      });
    }
  });

  group('mở từ widget', () {
    testWidgets('Nói để nhập: hiện nút micro lớn, KHÔNG tự nghe; chạm mới nghe; nháp cũ còn nguyên', (t) async {
      final r = await open(t);
      await type(t, 'phở 45k');
      r.pop();
      await settle(t);
      r.push('/tx/quick', extra: quickExtra(store, QuickFrom.widget, mode: QuickEntryMode.voiceReady));
      await settle(t);
      expect(mic.starts, 0);
      expect(find.textContaining('Nháp đang có 1 khoản'), findsOneWidget);
      await tap(t, k('voice-ready'));
      expect(mic.starts, 1);
      await heard(t, 'cà phê hai mươi lăm nghìn');
      expect(draft().lines.length, 2);
    });

    testWidgets('màn đang mở: đổi cách nhập tại chỗ, không chồng màn, không tự nghe', (t) async {
      await open(t);
      expect(QuickEntryPage.deliver(QuickEntryMode.voiceReady), isTrue);
      await settle(t);
      expect(k('voice-ready'), findsOneWidget);
      expect(find.byType(QuickEntryPage), findsOneWidget);
      expect(QuickEntryPage.deliver(QuickEntryMode.text), isTrue);
      await settle(t);
      expect(k('voice-ready'), findsNothing);
      expect(t.widget<TextField>(k('quick-text')).focusNode!.hasFocus, isTrue);
      expect(mic.starts, 0);
    });

    testWidgets('giọng nói đang tắt mà widget cũ còn nút: mở ô gõ kèm lời báo', (t) async {
      repo().voice = false;
      await open(t, extra: quickExtra(store, QuickFrom.widget, mode: QuickEntryMode.voiceReady));
      expect(k('voice-off'), findsOneWidget);
      expect(k('voice-ready'), findsNothing);
      expect(t.widget<TextField>(k('quick-text')).focusNode!.hasFocus, isTrue);
    });

    testWidgets('mở lên trên form đang nhập dở: form còn nguyên khi quay lại', (t) async {
      final r = await open(t, path: '/tx/edit', extra: {'type': 1});
      await t.enterText(find.byType(TextField).first, '12000');
      await settle(t);
      expect(QuickEntryPage.deliver(QuickEntryMode.text), isFalse);
      r.push('/tx/quick', extra: quickExtra(store, QuickFrom.widget, mode: QuickEntryMode.text));
      await settle(t);
      r.pop();
      await settle(t);
      expect(t.widget<TextField>(find.byType(TextField).first).controller!.text, '12.000');
    });
  });

  group('nút +', () {
    Widget host({DateTime? day, bool mic = false}) => Scaffold(
      body: const Text('nền'),
      floatingActionButton: QuickAddFab(day: () => day, mic: mic),
    );
    final fab = find.byIcon(Icons.add_rounded);

    testWidgets('mặc định: chạm mở form, giữ không làm gì khác', (t) async {
      await open(t, path: null, start: host());
      await t.longPress(fab);
      await settle(t);
      expect(mic.starts, 0);
      if (find.byType(TransactionEditPage).evaluate().isEmpty) await tap(t, fab);
      expect(find.byType(TransactionEditPage), findsOneWidget);
    });

    testWidgets('ưu tiên nhập nhanh: chạm mở Nhập nhanh, không mở form', (t) async {
      prefs(const QuickPrefs().preferQuick(true));
      await open(t, path: null, start: host());
      await tap(t, fab);
      expect(find.byType(QuickEntryPage), findsOneWidget);
      expect(mic.starts, 0);
    });

    testWidgets('giữ để nói: nghe trong lúc giữ, thả là dừng, mở màn duyệt đúng một lần, không chạy chạm', (t) async {
      prefs(const QuickPrefs().preferQuick(true));
      await open(t, path: null, start: host(day: DateTime(2026, 12, 20)));
      final g = await t.startGesture(t.getCenter(fab));
      await settle(t);
      expect(mic.starts, 1);
      expect(k('hold-panel'), findsOneWidget);
      expect(find.byType(QuickEntryPage), findsNothing);
      await g.up();
      await settle(t);
      expect(mic.stops, 1);
      expect(k('hold-panel'), findsNothing);
      expect(find.byType(QuickEntryPage), findsOneWidget);
      await heard(t, 'ăn phở ba mươi lăm nghìn');
      expect(draft().lines.single.at.day, 20, reason: 'vào ngày đang chọn');
      expect(find.text('Lưu 1 khoản'), findsOneWidget);
    });

    testWidgets('thả trước khi micro mở: hủy, micro mở trễ cũng không nghe', (t) async {
      prefs(const QuickPrefs(fabHold: true));
      final gate = mic.gate = Completer<void>();
      await open(t, path: null, start: host());
      final g = await t.startGesture(t.getCenter(fab));
      await settle(t);
      await g.up();
      await settle(t);
      gate.complete();
      await settle(t);
      expect(voice().busy, isFalse);
      expect(mic.cancels, greaterThan(0));
      expect(find.byType(QuickEntryPage), findsNothing);
      expect(find.byType(TransactionEditPage), findsNothing);
      expect(repo().draft(), isNull);
    });

    testWidgets('kéo sang trái: hủy, không mở màn, kết quả trễ bị bỏ', (t) async {
      prefs(const QuickPrefs(fabHold: true));
      await open(t, path: null, start: host());
      final g = await t.startGesture(t.getCenter(fab));
      await settle(t);
      final late = mic.last;
      await g.moveBy(const Offset(-120, 0));
      await settle(t);
      await g.up();
      late.onFinal('ăn phở ba mươi lăm nghìn');
      await settle(t);
      expect(find.text('Đã hủy lượt nói'), findsOneWidget);
      expect(find.byType(QuickEntryPage), findsNothing);
      expect(repo().draft(), isNull);
    });

    testWidgets('chưa dùng micro lần nào: giữ mở bảng nói, chạm để nói, không nghe lúc đang giữ', (t) async {
      prefs(const QuickPrefs(fabHold: true));
      store.setMeta('quickEntry.voiceIntro.${QuickEntryRepo.ownerOf(null)}', null);
      await open(t, path: null, start: host());
      final g = await t.startGesture(t.getCenter(fab));
      await settle(t);
      await g.up();
      await settle(t);
      expect(mic.starts, 0);
      expect(k('voice-ready'), findsOneWidget);
    });

    testWidgets('vuốt lên: danh sách cách nhập', (t) async {
      prefs(const QuickPrefs(fabSwipe: true));
      await open(t, path: null, start: host());
      await t.drag(fab, const Offset(0, -80));
      await settle(t);
      expect(k('method-camera'), findsOneWidget);
      await tap(t, k('method-text'));
      expect(find.byType(QuickEntryPage), findsOneWidget);
    });

    testWidgets('micro ở Giao dịch: mặc định hiện, tắt là ẩn, một chạm là nghe', (t) async {
      await open(t, path: null, start: host(mic: true));
      expect(k('tx-quick-mic'), findsOneWidget);
      prefs(const QuickPrefs(voiceTx: false));
      store.notifyRemoteApplied();
      await settle(t);
      expect(k('tx-quick-mic'), findsNothing);
      prefs(const QuickPrefs());
      store.notifyRemoteApplied();
      await settle(t);
      await tap(t, k('tx-quick-mic'));
      expect(mic.starts, 1);
    });
  });

  group('form giao dịch', () {
    String amount(WidgetTester t) => t.widget<TextField>(find.byType(TextField).first).controller!.text;
    Future<GoRouter> form(WidgetTester t, {Map<String, Object?> extra = const {'type': 1}}) async {
      prefs(const QuickPrefs(voiceForm: true));
      final r = await open(t, path: '/tx/edit', extra: Map<String, dynamic>.of(extra));
      FocusManager.instance.primaryFocus?.unfocus();
      await settle(t);
      return r;
    }

    testWidgets('mặc định có micro trong form, đủ 48 điểm và có nhãn; đã tắt thì không có', (t) async {
      final r = await open(t, path: '/tx/edit', extra: {'type': 1});
      expect(k('form-mic'), findsOneWidget);
      expect(t.getSize(k('form-mic')).shortestSide, greaterThanOrEqualTo(48));
      expect(find.byTooltip('Nói để điền giao dịch'), findsOneWidget);
      expect(mic.starts, 0);
      r.pop();
      await settle(t);
      prefs(const QuickPrefs(voiceForm: false));
      unawaited(r.push('/tx/edit', extra: {'type': 1}));
      await settle(t);
      expect(k('form-mic'), findsNothing);
      expect(k('mic-hint'), findsNothing);
    });

    testWidgets('chỉ nói số tiền: điền 35.000, không đụng ghi chú; chưa lưu; hoàn tác được', (t) async {
      await form(t);
      await tap(t, k('form-mic'));
      await heard(t, 'ba mươi lăm nghìn');
      expect(amount(t), '35.000');
      expect(find.text('Đã điền: số tiền. Chưa lưu.'), findsOneWidget);
      expect(txns(), isEmpty);
      await t.tap(find.text('Hoàn tác'));
      await settle(t);
      expect(amount(t), '');
    });

    testWidgets('trường đã nhập: hỏi cũ → mới, mặc định giữ cũ; trường trống vẫn điền', (t) async {
      await form(t);
      await t.enterText(find.byType(TextField).first, '12000');
      await settle(t);
      await tap(t, k('form-mic'));
      await heard(t, 'ăn phở ba mươi lăm nghìn');
      expect(find.textContaining('12.000 ₫ → 35.000 ₫'), findsOneWidget);
      await tap(t, k('clash-apply'));
      expect(amount(t), '12.000');
      expect(find.textContaining('danh mục'), findsWidgets);
      ScaffoldMessenger.of(t.element(find.byType(TransactionEditPage))).clearSnackBars();
      await settle(t);
      await tap(t, k('form-mic'));
      await heard(t, 'ba mươi lăm nghìn');
      await tap(t, k('clash-0'));
      await tap(t, k('clash-apply'));
      expect(amount(t), '35.000');
    });

    testWidgets('nói tắt "ba lăm": hỏi lại, không tự đoán', (t) async {
      await form(t);
      await tap(t, k('form-mic'));
      await heard(t, 'ba lăm');
      expect(find.text('Số tiền là bao nhiêu?'), findsOneWidget);
      expect(amount(t), '');
    });

    testWidgets('nhiều khoản, chọn một: chỉ vào form, nháp không có gì', (t) async {
      await form(t);
      await tap(t, k('form-mic'));
      await heard(t, 'ăn phở ba mươi lăm nghìn, cà phê hai mươi lăm nghìn');
      await tap(t, k('many-1'));
      expect(amount(t), '25.000');
      expect(repo().draft(), isNull);
    });

    testWidgets('nhiều khoản, chuyển cả câu: chỉ vào nháp, form còn nguyên bên dưới', (t) async {
      final r = await form(t);
      await t.enterText(find.byType(TextField).first, '12000');
      await settle(t);
      await tap(t, k('form-mic'));
      await heard(t, 'ăn phở ba mươi lăm nghìn, cà phê hai mươi lăm nghìn');
      await tap(t, k('many-draft'));
      expect(find.byType(QuickEntryPage), findsOneWidget);
      expect([for (final l in draft().lines) l.amount], [35000, 25000]);
      r.pop();
      await settle(t);
      expect(amount(t), '12.000');
    });

    testWidgets('đã có nháp: nói rõ số khoản, nối thêm chứ không thay; quay lại thì không đổi gì', (t) async {
      repo().saveDraft(
        EntryDraft(
          batchId: 'b',
          source: EntrySource.text,
          createdAt: DateTime.now(),
          lines: [DraftLine(id: 'x1', at: DateTime.now(), amount: 9000, note: 'Trà', source: EntrySource.manual, accountId: 'cash', categoryId: 'an')],
        ),
      );
      await form(t);
      await tap(t, k('form-mic'));
      await heard(t, 'ăn phở ba mươi lăm nghìn, cà phê hai mươi lăm nghìn');
      expect(find.text('Nối vào nháp đang có 1 khoản'), findsOneWidget);
      await tap(t, find.text('Quay lại'));
      expect((draft().lines.length, amount(t)), (1, ''));
      await tap(t, k('form-mic'));
      await heard(t, 'ăn phở ba mươi lăm nghìn, cà phê hai mươi lăm nghìn');
      await tap(t, k('many-draft'));
      expect([for (final l in draft().lines) l.id].first, 'x1');
      expect(draft().lines.length, 3);
    });

    testWidgets('đang sửa giao dịch đã lưu: không có lối chuyển nhiều khoản sang nháp', (t) async {
      store.put(E.transactions, {
        'id': 't1',
        'type': 1,
        'amount': 9000,
        'currencyCode': 'VND',
        'accountId': 'cash',
        'categoryId': 'an',
        'occurredAt': DateTime.now().toIso8601String(),
      });
      await form(t, extra: {'id': 't1', 'type': 1});
      await tap(t, k('form-mic'));
      await heard(t, 'ăn phở ba mươi lăm nghìn, cà phê hai mươi lăm nghìn');
      expect(k('many-draft'), findsNothing);
      expect(k('many-0'), findsOneWidget);
    });
  });

  group('Voice 3.0', () {
    const three = 'Ăn phở 35 nghìn, cà phê 25 nghìn, đổ xăng 100 nghìn';
    String amount(WidgetTester t) => t.widget<TextField>(find.byType(TextField).first).controller!.text;
    Finder binOf(String note) => find.byTooltip('Bỏ $note');
    Finder total(String s) => find.descendant(of: k('spoken-totals'), matching: find.textContaining(s));

    Future<void> form(WidgetTester t, {Size size = const Size(390, 844), double scale = 1}) async {
      await open(t, path: '/tx/edit', extra: {'type': 1}, size: size, scale: scale);
      FocusManager.instance.primaryFocus?.unfocus();
      await settle(t);
    }

    Future<void> partial(WidgetTester t, String s) async {
      mic.last.onPartial(s);
      await settle(t);
    }

    testWidgets('A. mở form, chạm một lần, thấy tạm tính khi đang nói, xong thì điền 35.000, chưa lưu', (t) async {
      await form(t);
      await tap(t, k('form-mic'));
      await partial(t, 'ăn phở ba mươi lăm nghìn');
      expect(find.text('Tạm tính'), findsOneWidget);
      expect(find.descendant(of: k('spoken-preview'), matching: find.textContaining('35.000')), findsOneWidget);
      expect(amount(t), '', reason: 'bản tạm không ghi vào ô của form');
      await heard(t, 'ăn phở ba mươi lăm nghìn');
      expect(amount(t), '35.000');
      expect(k('spoken-preview'), findsNothing);
      expect(txns(), isEmpty);
    });

    testWidgets('D–G. form: ba khoản 160.000, xóa khi đang nói 135.000, bản cuối trễ không kéo về, hoàn tác 160.000', (t) async {
      await form(t);
      await tap(t, k('form-mic'));
      await partial(t, three);
      expect(total('160.000'), findsOneWidget);
      await tap(t, binOf('Cà phê'));
      expect(total('135.000'), findsOneWidget);
      await partial(t, '$three nhé');
      expect(total('135.000'), findsOneWidget);
      await heard(t, three);
      expect(find.text('Nghe được 2 khoản'), findsOneWidget);
      expect(total('135.000'), findsOneWidget);
      await tap(t, k('many-draft'));
      expect([for (final l in draft().lines) l.amount], [35000, 100000]);
      expect(txns(), isEmpty);
    });

    testWidgets('hoàn tác 5 giây khi đang nghe; hết 5 giây thì nút biến mất', (t) async {
      await form(t);
      await tap(t, k('form-mic'));
      await partial(t, three);
      await tap(t, binOf('Cà phê'));
      await tap(t, find.descendant(of: k('spoken-undo'), matching: find.text('Hoàn tác')));
      expect(total('160.000'), findsOneWidget);
      await t.ensureVisible(binOf('Cà phê'));
      await settle(t);
      await t.drag(find.descendant(of: k('spoken-preview'), matching: find.text('Cà phê')), const Offset(-360, 0));
      await settle(t);
      expect(total('135.000'), findsOneWidget);
      await t.pump(const Duration(seconds: 6));
      await settle(t);
      expect(k('spoken-undo'), findsNothing);
      await heard(t, three);
    });

    testWidgets('Hủy khi đang nói: form giữ nguyên', (t) async {
      await form(t);
      await t.enterText(find.byType(TextField).first, '12000');
      await settle(t);
      await tap(t, k('form-mic'));
      await partial(t, three);
      await voice().cancel();
      await settle(t);
      expect((amount(t), repo().draft()), ('12.000', null));
      expect(k('spoken-preview'), findsNothing);
    });

    testWidgets('máy không trả bản cuối: Dùng đoạn này / Nói lại', (t) async {
      await form(t);
      await tap(t, k('form-mic'));
      await partial(t, 'ăn phở ba mươi lăm nghìn');
      unawaited(voice().stop());
      await t.pump(const Duration(seconds: 4));
      await settle(t);
      expect(amount(t), '');
      await tap(t, k('voice-again'));
      expect(mic.starts, 2);
      await partial(t, 'ăn phở ba mươi lăm nghìn');
      unawaited(voice().stop());
      await t.pump(const Duration(seconds: 4));
      await settle(t);
      await tap(t, find.text('Dùng đoạn này'));
      expect(amount(t), '35.000');
    });

    testWidgets('màn Nhập nhanh: xóa khi đang nói, bản cuối vào đúng hai dòng', (t) async {
      await open(t);
      await tap(t, micBtn);
      await partial(t, three);
      expect(total('160.000'), findsOneWidget);
      await tap(t, binOf('Cà phê'));
      await heard(t, three);
      expect([for (final l in draft().lines) l.amount], [35000, 100000]);
    });

    testWidgets('màn Nhập nhanh: lệnh nói sửa nháp, hoàn tác', (t) async {
      await open(t);
      await type(t, 'phở 35k, cà phê 25k');
      await tap(t, micBtn);
      await heard(t, 'xóa khoản cà phê');
      expect(draft().lines.length, 1);
      expect(find.textContaining('Đã bỏ Cà phê'), findsWidgets);
      await tap(t, k('voice-done-undo'));
      expect(draft().lines.length, 2);
    });

    testWidgets('nói liên tục: nhãn riêng, Kết thúc là dừng', (t) async {
      prefs(const QuickPrefs(loop: true));
      await open(t);
      await tap(t, micBtn);
      expect(find.text('Đang nghe liên tục…'), findsOneWidget);
      await heard(t, 'ăn phở ba mươi nghìn');
      expect(mic.starts, 2);
      await tap(t, find.text('Kết thúc'));
      expect(mic.stops, 1);
      await heard(t, 'cà phê hai mươi nghìn');
      expect((mic.starts, draft().lines.length), (2, 2));
    });

    testWidgets('gợi ý micro cho người nâng cấp: Để sau thì thôi hẳn, Bật thì hiện ngay', (t) async {
      void upgraded() => store
        ..setMeta(repo().prefsKey, '{"swipeRemove":false}')
        ..setMeta('quickEntry.micHint.${repo().owner}', null);
      upgraded();
      addTearDown(() {
        store.setMeta('quickEntry.micHint.${repo().owner}', null);
      });
      await form(t);
      expect((k('form-mic').evaluate().length, k('mic-hint').evaluate().length), (0, 1));
      await tap(t, k('mic-hint-later'));
      expect((k('form-mic').evaluate().length, k('mic-hint').evaluate().length), (0, 0));
      upgraded();
      store.notifyRemoteApplied();
      await settle(t);
      await tap(t, k('mic-hint-yes'));
      expect((k('form-mic').evaluate().length, k('mic-hint').evaluate().length), (1, 0));
      expect(QuickPrefs.load(repo()).swipeRemove, isFalse);
      expect(mic.starts, 0);
    });

    for (final (size, scale) in [(const Size(320, 568), 1.0), (const Size(320, 568), 2.0), (const Size(390, 844), 2.0)]) {
      testWidgets('màn ${size.width.toInt()} chữ ×$scale, số dài: không tràn, micro vẫn bấm được', (t) async {
        await form(t, size: size, scale: scale);
        await t.enterText(find.byType(TextField).first, '123456789012');
        await settle(t);
        expect(t.getSize(k('form-mic')), const Size.square(48));
        await tap(t, k('form-mic'));
        await partial(t, 'Ăn phở 35 nghìn, lương 125 triệu 456 nghìn, đổ xăng 100 nghìn');
        expect(k('spoken-totals'), findsOneWidget);
        expect(t.takeException(), isNull);
        await heard(t, 'Ăn phở 35 nghìn, lương 125 triệu 456 nghìn, đổ xăng 100 nghìn');
        expect(t.takeException(), isNull);
      });
    }

    testWidgets('cài đặt: chọn nhịp tự dừng, tắt là mất chọn nhịp; Lưu thì có hiệu lực ngay', (t) async {
      await open(t, path: '/settings/quick-entry');
      Future<void> reach(Finder f) async {
        await t.scrollUntilVisible(f, 200, scrollable: find.byType(Scrollable).first);
        await settle(t);
      }

      await reach(k('qs-auto-stop'));
      await tap(t, k('qs-auto-stop'));
      expect(k('qs-silence-2500'), findsNothing);
      await tap(t, k('qs-auto-stop'));
      await reach(k('qs-silence-2500'));
      await tap(t, k('qs-silence-2500'));
      await tap(t, k('qs-save'));
      expect(QuickPrefs.of(store, null).silence, const Duration(milliseconds: 2500));
    });
  });

  test('SpokenFields: chỉ trường được nhắc tới mới có giá trị', () {
    final now = DateTime(2026, 12, 25, 10);
    SpokenFields f(String s) => SpokenFields.of(spokenForForm(s, Finance(store), repo(), now).lines.single, now);
    final bare = f('ba mươi lăm nghìn');
    expect((bare.amount, bare.type, bare.categoryId, bare.accountId, bare.at, bare.note), (35000, null, null, null, null, ''));
    final full = f('hôm qua ăn phở ba mươi lăm nghìn bằng BIDV');
    expect((full.amount, full.type, full.categoryId, full.accountId, full.at!.day, full.note), (35000, 1, 'an', 'bidv', 24, 'Ăn phở'));
  });

  group('màn cài đặt', () {
    testWidgets('sửa xem trước ngay, Hủy không ghi, Lưu mới ghi, Mặc định trả lại', (t) async {
      await open(t, path: '/settings/quick-entry');
      await tap(t, k('qs-prefer'));
      expect(find.textContaining('giữ để nói.'), findsOneWidget);
      expect(QuickPrefs.of(store, null), const QuickPrefs());
      await t.tap(k('qs-cancel'));
      await settle(t);
      await t.drag(find.byType(ListView).first, const Offset(0, 900));
      await settle(t);
      expect(find.textContaining('chạm mở form.'), findsOneWidget);
      await tap(t, k('qs-prefer'));
      await t.tap(k('qs-save'));
      await settle(t);
      expect(QuickPrefs.of(store, null).prefersQuick, isTrue);
      expect(find.byType(QuickEntrySettingsPage), findsNothing);
    });

    for (final scale in [1.0, 2.0]) {
      testWidgets('320 dp, chữ ×$scale: không tràn', (t) async {
        await open(t, size: const Size(320, 640), scale: scale, path: '/settings/quick-entry');
        for (var i = 0; i < 6; i++) {
          await t.drag(find.byType(ListView).first, const Offset(0, -500));
          await settle(t, 4);
        }
        expect(t.takeException(), isNull);
      });
    }
  });
}
