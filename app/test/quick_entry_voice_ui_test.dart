// Nhập nhanh bằng giọng nói — giao diện qua đúng bảng route của app, dịch vụ nhận diện GIẢ (không mở micro thật).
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
import 'package:lht_money/data/quick_entry/voice_input.dart';
import 'package:lht_money/features/common.dart';
import 'package:lht_money/features/quick_entry.dart';
import 'package:lht_money/features/quick_entry_voice.dart';
import 'package:lht_money/features/settings.dart';
import 'package:lht_money/providers.dart';

import 'support/fake_speech.dart';

const spoken = 'Sáng ăn phở ba mươi lăm nghìn, trưa ăn cơm năm mươi nghìn, chiều đổ xăng một trăm nghìn';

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
    mic
      ..runs.clear()
      ..starts = 0
      ..stops = 0
      ..cancels = 0
      ..fail = null
      ..gate = null
      ..supported = true;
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

  /// Một lượt nói trọn: bấm micro, có bản tạm, bấm Dừng, nhận bản cuối.
  Future<void> say(WidgetTester t, String s) async {
    await tap(t, micBtn);
    mic.last.onPartial(s.substring(0, s.length ~/ 2));
    await settle(t, 2);
    await tap(t, k('voice-stop'));
    mic.last.onFinal(s);
    await settle(t);
  }

  testWidgets('câu mẫu: đúng 3 khoản chi, tổng 185.000; Dừng không lưu; bấm Lưu mới ghi sổ, chạm đúp không nhân đôi', (t) async {
    await open(t);
    expect(mic.starts, 0, reason: 'mở màn không tự nghe');
    await tap(t, micBtn);
    expect(find.text('Đang nghe…'), findsOneWidget);
    mic.last.onPartial('sáng ăn phở');
    await settle(t, 2);
    expect(find.text('sáng ăn phở'), findsOneWidget);
    expect(QuickEntryRepo(store, QuickEntryRepo.ownerOf(null)).draft()?.lines ?? const [], isEmpty, reason: 'bản tạm không vào nháp');
    await tap(t, k('voice-stop'));
    expect(mic.stops, 1);
    mic.last.onFinal(spoken);
    await settle(t);
    final d = draft();
    expect(d.lines.map((l) => l.amount).toList(), [35000, 50000, 100000]);
    expect(d.lines.every((l) => l.type == TxType.expense && l.source == EntrySource.voice), isTrue);
    expect(find.descendant(of: k('quick-summary'), matching: find.textContaining('185.000')), findsOneWidget);
    expect(find.text('Lưu 3 khoản'), findsOneWidget);
    expect(txns(), isEmpty);
    await t.tap(saveBtn);
    await t.tap(saveBtn, warnIfMissed: false);
    await t.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 100)));
    await settle(t, 60);
    expect(find.text('trang trước'), findsOneWidget);
    expect(txns(), hasLength(3));
    expect(txns().fold<double>(0, (a, x) => a + x.amount), 185000);
    expect(t.takeException(), isNull);
  });

  testWidgets('bỏ chọn một khoản rồi lưu: chỉ ghi khoản còn chọn', (t) async {
    await open(t, size: const Size(360, 1400));
    await say(t, spoken);
    await tap(t, find.byType(Checkbox).last);
    expect(find.text('Lưu 2 khoản'), findsOneWidget);
    expect(txns(), isEmpty);
    await t.tap(saveBtn);
    await t.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 100)));
    await settle(t, 60);
    expect(txns().map((x) => x.amount).toSet(), {35000, 50000});
  });

  testWidgets('lần đầu: giải thích trước, "Để sau" thì không mở micro; "Tiếp tục" mới nghe', (t) async {
    store.setMeta('quickEntry.voiceIntro.${QuickEntryRepo.ownerOf(null)}', null);
    expect(QuickEntryRepo(store, QuickEntryRepo.ownerOf(null)).voiceIntroSeen, isFalse);
    await open(t);
    await tap(t, micBtn);
    expect(find.textContaining('có thể gửi âm thanh'), findsWidgets);
    expect(mic.starts, 0);
    await tap(t, find.text('Để sau, tôi gõ chữ'));
    expect(mic.starts, 0);
    await tap(t, micBtn);
    await tap(t, k('voice-intro-ok'));
    await settle(t);
    expect(mic.starts, 1);
    expect(find.text('Đang nghe…'), findsOneWidget);
    await tap(t, k('voice-cancel'));
  });

  testWidgets('đang có nháp gõ và dòng đã sửa: Nói thêm giữ nguyên dòng, ID, nguồn; Bỏ đoạn vừa nói chỉ bỏ dòng nói', (t) async {
    await open(t, size: const Size(360, 800));
    await type(t, 'phở 45k');
    await tap(t, find.text('Phở'));
    await t.enterText(find.descendant(of: find.byType(AmountField), matching: find.byType(TextField)), '50000');
    FocusManager.instance.primaryFocus?.unfocus();
    await settle(t);
    await tap(t, k('line-done'));
    final before = draft().lines.single;
    expect(find.byTooltip('Nói thêm'), findsOneWidget);
    await say(t, 'đổ xăng một trăm nghìn');
    final d = draft();
    expect(d.lines, hasLength(2));
    expect((d.lines.first.id, d.lines.first.amount, d.lines.first.source), (before.id, 50000, before.source));
    expect((d.lines.last.amount, d.lines.last.source), (100000, EntrySource.voice));
    expect(d.text, 'phở 45k', reason: 'câu gõ không bị thay');
    await tap(t, k('voice-undo'));
    expect(draft().lines.single.id, before.id);
    expect(panel, findsNothing);
  });

  testWidgets('nói lặp một khoản: cảnh báo, giữ cả hai hoặc bỏ', (t) async {
    await open(t, size: const Size(360, 1400));
    await say(t, 'đổ xăng một trăm nghìn');
    await say(t, 'đổ xăng một trăm nghìn');
    final id = draft().lines.last.id;
    expect(k('repeat-$id'), findsOneWidget);
    await tap(t, find.text('Giữ cả hai'));
    expect(k('repeat-$id'), findsNothing);
    expect(draft().lines, hasLength(2));
  });

  testWidgets('số mơ hồ: dòng bị chặn lưu tới khi xác nhận', (t) async {
    await open(t, size: const Size(360, 900));
    await say(t, 'ăn phở ba lăm');
    expect(draft().lines, hasLength(1));
    expect(find.text('Xem khoản cần sửa'), findsOneWidget);
    await t.tap(saveBtn);
    await settle(t, 60);
    expect(find.byType(QuickEntryPage), findsOneWidget);
    expect(txns(), isEmpty);
  });

  testWidgets('không nghe được gì, từ chối quyền: báo riêng, vẫn gõ được', (t) async {
    await open(t);
    await tap(t, micBtn);
    mic.last.onFinal('');
    await settle(t);
    expect(find.text(VoiceIssue.noSpeech.title), findsOneWidget);
    mic.fail = VoiceIssue.permission;
    await tap(t, k('voice-retry'));
    expect(find.text(VoiceIssue.permission.title), findsOneWidget);
    expect(find.text('Mở Cài đặt'), findsOneWidget);
    await tap(t, k('voice-dismiss'));
    expect(panel, findsNothing);
    await type(t, 'phở 45k');
    expect(draft().lines.single.amount, 45000);
  });

  testWidgets('Hủy: kết quả tới trễ bị bỏ', (t) async {
    await open(t);
    await tap(t, micBtn);
    final late_ = mic.last;
    await tap(t, k('voice-cancel'));
    late_.onFinal(spoken);
    await settle(t);
    expect(mic.cancels, 1);
    expect(panel, findsNothing);
    expect(QuickEntryRepo(store, QuickEntryRepo.ownerOf(null)).draft()?.lines ?? const [], isEmpty);
  });

  testWidgets('hết giờ chờ bản cuối: hỏi dùng đoạn tạm, chưa chọn thì không lưu được', (t) async {
    await open(t);
    await type(t, 'phở 45k');
    await tap(t, micBtn);
    mic.last.onPartial('đổ xăng một trăm nghìn');
    await settle(t, 2);
    await tap(t, k('voice-stop'));
    await settle(t, 80);
    expect(k('voice-use'), findsOneWidget);
    expect(draft().lines, hasLength(1));
    await t.tap(saveBtn);
    await settle(t);
    expect(txns(), isEmpty);
    await tap(t, k('voice-use'));
    expect(draft().lines, hasLength(2));
    await settle(t, 80);
  });

  testWidgets('còn đoạn chờ (lỗi mạng kèm bản tạm): nút micro khóa, không có "Thử lại"; dùng một lần rồi nói tiếp', (t) async {
    await open(t, size: const Size(360, 900));
    await tap(t, micBtn);
    mic.last
      ..onPartial('ăn phở ba mươi nghìn')
      ..onError(VoiceIssue.network);
    await settle(t);
    expect(find.text(VoiceIssue.network.title), findsOneWidget);
    expect(k('voice-retry'), findsNothing);
    expect(find.text('Dùng đoạn này'), findsOneWidget);
    expect(find.text('Bỏ qua'), findsOneWidget);
    for (var i = 0; i < 4; i++) {
      await t.tap(micBtn, warnIfMissed: false);
      await t.pump(const Duration(milliseconds: 30));
    }
    await settle(t);
    expect(mic.starts, 1);
    expect(find.textContaining('ăn phở ba mươi nghìn'), findsOneWidget);
    await tap(t, k('voice-use'));
    expect(draft().lines.map((l) => l.amount), [30000]);
    expect(txns(), isEmpty);
    await tap(t, micBtn);
    expect(mic.starts, 2);
    await tap(t, k('voice-cancel'));
  });

  testWidgets('sửa nháp trong lúc nói: "Nối thêm" hoặc "Bỏ qua"; bỏ qua giữ nguyên nháp và mở lại micro', (t) async {
    await open(t, size: const Size(360, 900));
    await type(t, 'cà phê 20k');
    await tap(t, micBtn);
    await type(t, 'cà phê 25k');
    mic.last.onFinal('ăn phở ba mươi nghìn');
    await settle(t);
    expect(find.text('Nối thêm'), findsOneWidget);
    await t.tap(micBtn, warnIfMissed: false);
    await settle(t);
    expect((mic.starts, voice().offer?.text), (1, 'ăn phở ba mươi nghìn'));
    await tap(t, find.text('Bỏ qua'));
    expect(draft().lines.map((l) => l.amount), [25000]);
    await tap(t, micBtn);
    expect(mic.starts, 2);
    await tap(t, k('voice-cancel'));
  });

  testWidgets('không nối được: nêu lý do, bỏ bớt dòng rồi "Thử nối lại" thì vào nháp', (t) async {
    await open(t, size: const Size(360, 900));
    await type(t, [for (var i = 1; i <= 20; i++) 'món$i ${i}0k'].join(', '));
    await tap(t, micBtn);
    mic.last.onFinal('ăn phở ba mươi nghìn');
    await settle(t);
    expect(find.textContaining('tối đa 20 khoản'), findsOneWidget);
    expect(find.text('Bỏ qua'), findsOneWidget);
    await tap(t, find.text('Thử nối lại'));
    expect((voice().offer?.text, draft().lines.length), ('ăn phở ba mươi nghìn', 20));
    final page = t.state(find.byType(QuickEntryPage)) as dynamic;
    page.c.removeLine(page.c.lines.last);
    await settle(t);
    await tap(t, find.text('Thử nối lại'));
    expect((voice().offer, draft().lines.last.amount), (null, 30000));
    expect((mic.starts, txns().length), (1, 0));
    await settle(t, 80);
  });

  testWidgets('lối tắt micro mở thêm một màn khi màn dưới còn đoạn chờ: không nghe, đoạn cũ còn khi quay lại', (t) async {
    final r = await open(t, size: const Size(360, 900));
    await tap(t, micBtn);
    mic.last
      ..onPartial('ăn phở ba mươi nghìn')
      ..onError(VoiceIssue.network);
    await settle(t);
    unawaited(r.push('/tx/quick', extra: {'voice': true}));
    await settle(t);
    expect(mic.starts, 1);
    expect(find.textContaining('chưa quyết định'), findsOneWidget);
    r.pop();
    await settle(t, 80);
    expect(k('voice-use'), findsOneWidget);
    expect(voice().offer?.text, 'ăn phở ba mươi nghìn');
  });

  testWidgets('đang nghe mà rời màn: hủy, quay lại không tự nghe', (t) async {
    final r = await open(t);
    await tap(t, micBtn);
    r.pop();
    await settle(t);
    expect(voice().busy, isFalse);
    expect(mic.cancels, 1);
    unawaited(r.push('/tx/quick'));
    await settle(t);
    expect(mic.starts, 1);
    expect(panel, findsNothing);
  });

  testWidgets('mở trang khác đè lên: hủy và báo bị ngắt', (t) async {
    final r = await open(t);
    await tap(t, micBtn);
    unawaited(r.push('/settings'));
    await settle(t);
    expect(voice().phase, VoicePhase.idle);
    expect(voice().issue, VoiceIssue.interrupted);
  });

  testWidgets('ẩn nút, tắt giọng nói, tắt khi đang nghe', (t) async {
    final repo = QuickEntryRepo(store, QuickEntryRepo.ownerOf(null));
    await open(t);
    expect(micBtn, findsOneWidget);
    repo.voiceButton = false;
    store.notifyRemoteApplied();
    await settle(t);
    expect(micBtn, findsNothing);
    repo.voiceButton = true;
    store.notifyRemoteApplied();
    await settle(t);
    await tap(t, micBtn);
    repo.voice = false;
    store.notifyRemoteApplied();
    await settle(t);
    expect(voice().busy, isFalse, reason: 'tắt giọng nói lúc đang nghe thì hủy');
    expect(mic.cancels, 1);
    expect(micBtn, findsNothing);
    expect(panel, findsNothing);
    expect(find.text('Phân tích ngay trên máy, câu gõ không gửi đi đâu.'), findsOneWidget);
  });

  testWidgets('mở bằng lối tắt micro: nghe đúng một lượt', (t) async {
    await open(t, extra: {'voice': true});
    expect(mic.starts, 1);
    expect(find.text('Đang nghe…'), findsOneWidget);
    mic.last.onFinal('đổ xăng một trăm nghìn');
    await settle(t, 40);
    expect(mic.starts, 1);
    expect(draft().lines.single.amount, 100000);
  });

  Future<void> show(WidgetTester t, Widget w) async {
    t.view.physicalSize = const Size(360, 2400);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
    await t.pumpWidget(
      UncontrolledProviderScope(
        container: box,
        child: MaterialApp(theme: buildTheme(Brightness.light, AppColors.seeds.first), home: w),
      ),
    );
    await settle(t);
  }

  testWidgets('thẻ Tổng quan: mặc định không có micro, bật mới có', (t) async {
    await show(t, const Scaffold(body: QuickEntryHomeCard()));
    expect(k('home-quick-mic'), findsNothing);
    QuickEntryRepo(store, QuickEntryRepo.ownerOf(null)).voiceHome = true;
    store.notifyRemoteApplied();
    await settle(t);
    expect(k('home-quick-mic'), findsOneWidget);
    QuickEntryRepo(store, QuickEntryRepo.ownerOf(null)).voice = false;
    store.notifyRemoteApplied();
    await settle(t);
    expect(k('home-quick-mic'), findsNothing);
  });

  testWidgets('Cài đặt → Giao dịch: tắt giọng nói ẩn hai nút con, tắt Nhập nhanh ẩn hết; máy không hỗ trợ thì không hiện', (t) async {
    await show(t, const SettingsGroupPage(id: 'tx'));
    expect(find.text('Nhập bằng giọng nói'), findsOneWidget);
    expect(find.text('Nút micro trong Nhập nhanh'), findsOneWidget);
    expect(find.text('Nút micro ở Tổng quan'), findsOneWidget);
    await tap(t, find.text('Nhập bằng giọng nói'));
    expect(QuickEntryRepo(store, QuickEntryRepo.ownerOf(null)).voice, isFalse);
    expect(find.text('Nút micro trong Nhập nhanh'), findsNothing);
    await tap(t, find.text('Nhập nhanh bằng câu'));
    expect(find.text('Nhập bằng giọng nói'), findsNothing);
    await tap(t, find.text('Nhập nhanh bằng câu'));
    expect(find.text('Nhập bằng giọng nói'), findsOneWidget);
    mic.supported = false;
    await show(t, const SizedBox());
    await show(t, const SettingsGroupPage(id: 'tx'));
    expect(find.text('Nhập bằng giọng nói'), findsNothing);
  });

  for (final b in Brightness.values) {
    testWidgets('320 dp, chữ ×2, ${b.name}: nghe, lỗi, đoạn chờ, đã thêm đều không tràn', (t) async {
      await open(t, scale: 2, brightness: b);
      await tap(t, micBtn);
      mic.last.onPartial(spoken);
      await settle(t, 4);
      expect(t.takeException(), isNull);
      mic.last.onError(VoiceIssue.network);
      await settle(t);
      expect(k('voice-use'), findsOneWidget);
      expect(t.takeException(), isNull);
      await tap(t, k('voice-use'));
      expect(t.takeException(), isNull);
      expect(draft().lines, hasLength(3));
    });
  }
}
