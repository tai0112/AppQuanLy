// Bấm widget "Nói để nhập" / "Gõ nhanh" → đúng bộ xử lý và router THẬT của app (widgetLaunch), cả lúc app đang ở màn khác, có nháp, có form dở.
// Bảng route thật của app, dịch vụ nhận diện GIẢ. Đây không phải bằng chứng về micro hay widget trên điện thoại.
import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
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
import 'package:lht_money/data/widget_launch.dart';
import 'package:lht_money/features/quick_entry.dart';
import 'package:lht_money/features/quick_entry_voice.dart';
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

  /// App thật (bảng route và khoá navigator của app), bắt đầu ở một màn nhẹ.
  Future<void> app(WidgetTester t, {String at = '/categories'}) async {
    t.view.physicalSize = const Size(390, 844);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
    router.go(at);
    await t.pumpWidget(
      UncontrolledProviderScope(
        container: box,
        child: MaterialApp.router(
          theme: buildTheme(Brightness.light, AppColors.seeds.first),
          locale: const Locale('vi'),
          supportedLocales: const [Locale('vi')],
          localizationsDelegates: const [GlobalMaterialLocalizations.delegate, GlobalWidgetsLocalizations.delegate, GlobalCupertinoLocalizations.delegate],
          routerConfig: router,
        ),
      ),
    );
    await settle(t);
  }

  /// Một lần bấm widget: iOS / Android có thể báo hai lần (lúc mở app và qua luồng sự kiện).
  Future<void> press(WidgetTester t, String id) async {
    widgetLaunch.clear(); // lần bấm mới, không phải lần báo trùng
    final u = WidgetActions.uriFor(id);
    final both = Future.wait([widgetLaunch.handle(u, source: 'initial'), widgetLaunch.handle(u)]);
    await settle(t);
    await both;
  }

  Future<void> type(WidgetTester t, String s) async {
    await t.enterText(find.byKey(const ValueKey('quick-text')), s);
    await settle(t, 20);
    FocusManager.instance.primaryFocus?.unfocus();
    await settle(t, 6);
  }

  List<Txn> txns() => Finance(store).transactions;

  Finder k(String key) => find.byKey(ValueKey(key));
  EntryDraft draft() => QuickEntryRepo(store, QuickEntryRepo.ownerOf(null)).draft()!;
  VoiceInput voice() => box.read(voiceInputProvider);

  Future<void> tap(WidgetTester t, Finder f) async {
    await t.ensureVisible(f);
    await settle(t, 8);
    await t.tap(f);
    await settle(t, 10);
  }

  final page = find.byType(QuickEntryPage);

  testWidgets('A mở bảng nói (chưa nghe), B mở ô gõ; bấm B khi A đang mở thì đổi tại chỗ', (t) async {
    await app(t);
    await press(t, 'quickVoice');
    expect(page, findsOneWidget);
    expect(k('voice-ready'), findsOneWidget);
    expect(mic.starts, 0);
    await press(t, 'quickText');
    expect(page, findsOneWidget);
    expect(k('voice-ready'), findsNothing);
    expect(t.widget<TextField>(k('quick-text')).focusNode!.hasFocus, isTrue);
    expect(mic.starts, 0);
  });

  testWidgets('đang có nháp: mở từ ngoài app không mất và không đổi ID', (t) async {
    await app(t);
    await press(t, 'quickText');
    await type(t, 'phở 45k');
    final id = draft().lines.single.id;
    router.go('/categories');
    await settle(t);
    await press(t, 'quickVoice');
    expect(find.textContaining('Nháp đang có 1 khoản'), findsOneWidget);
    await tap(t, k('voice-ready'));
    mic.last.onFinal('cà phê hai mươi lăm nghìn');
    await settle(t);
    expect([draft().lines.length, draft().lines.first.id], [2, id]);
    expect(txns(), isEmpty);
  });

  testWidgets('đang nghe: bấm widget không cắt lượt nói, không mở thêm màn', (t) async {
    await app(t);
    await press(t, 'quickVoice');
    await tap(t, k('voice-ready'));
    await press(t, 'quickVoice');
    expect((mic.starts, mic.cancels, voice().phase), (1, 0, VoicePhase.listening));
    expect(page, findsOneWidget);
    await voice().cancel();
    await settle(t);
  });

  testWidgets('còn đoạn chưa quyết định: bấm widget không làm mất đoạn đó', (t) async {
    await app(t);
    await press(t, 'quickVoice');
    await tap(t, k('voice-ready'));
    mic.last
      ..onPartial('ăn phở ba mươi lăm nghìn')
      ..onError(VoiceIssue.network);
    await settle(t);
    expect(voice().offer, isNotNull);
    await press(t, 'quickVoice');
    await press(t, 'quickText');
    expect(voice().offer?.text, 'ăn phở ba mươi lăm nghìn');
  });

  testWidgets('form giao dịch đang nhập dở: Nhập nhanh mở lên trên, không hỏi bỏ, form còn nguyên', (t) async {
    await app(t);
    unawaited(router.push('/tx/edit', extra: {'type': 1}));
    await settle(t);
    await t.enterText(find.byType(TextField).first, '12000');
    await settle(t);
    await press(t, 'quickVoice');
    expect(find.text('Đang nhập dở'), findsNothing);
    expect(page, findsOneWidget);
    router.pop();
    await settle(t);
    expect(t.widget<TextField>(find.byType(TextField).first).controller!.text, '12.000');
  });

  testWidgets('hai màn Nhập nhanh chồng nhau dùng chung nháp: sửa ở trên, dưới thấy ngay, đóng không ghi đè', (t) async {
    await app(t);
    await press(t, 'quickText');
    await type(t, 'phở 45k');
    unawaited(router.push('/categories'));
    await settle(t);
    await press(t, 'quickText');
    await type(t, 'phở 45k, cà phê 25k');
    router.pop();
    await settle(t);
    router.pop();
    await settle(t);
    expect(page, findsOneWidget);
    expect(t.widget<TextField>(k('quick-text')).controller!.text, 'phở 45k, cà phê 25k');
    expect(draft().lines.length, 2);
    expect(t.takeException(), isNull);
  });

  testWidgets('Nhập nhanh đang tắt: không nghe, màn nói rõ đang tắt', (t) async {
    QuickEntryRepo.setEnabled(store, false);
    await app(t);
    await press(t, 'quickVoice');
    expect(mic.starts, 0);
    expect(find.text('Nhập nhanh đang tắt'), findsOneWidget);
  });
}
