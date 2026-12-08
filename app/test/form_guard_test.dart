// Rời form đang sửa dở (FM32–FM34): chưa đổi → back không hỏi; đã gõ → hỏi "Bỏ thay đổi?" (Ở lại giữ nguyên chữ / Bỏ thay đổi
// rời trang, không ghi dữ liệu); lưu xong rời trang không hỏi. Áp dụng: Nhắc nhở, Lịch trình, Tài khoản, Công nợ.
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:hive_ce/hive.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'package:lht_money/core/theme.dart';
import 'package:lht_money/data/local_store.dart';
import 'package:lht_money/features/accounts.dart';
import 'package:lht_money/features/debts.dart';
import 'package:lht_money/features/reminders.dart';
import 'package:lht_money/features/schedule.dart';
import 'package:lht_money/providers.dart';

late LocalStore store;
late ProviderContainer container;

/// Trang gốc có nút mở form → kiểm tra form đã rời (về trang gốc) hay chưa.
Future<GoRouter> _open(WidgetTester t, Widget form) async {
  t.view.physicalSize = const Size(390 * 3, 844 * 3);
  t.view.devicePixelRatio = 3;
  addTearDown(t.view.reset);
  final r = GoRouter(
    routes: [
      GoRoute(
        path: '/',
        builder: (c, _) => Scaffold(
          body: Center(
            child: TextButton(onPressed: () => c.push('/form'), child: const Text('GỐC')),
          ),
        ),
      ),
      GoRoute(path: '/form', builder: (_, _) => form),
    ],
  );
  await t.pumpWidget(
    UncontrolledProviderScope(
      container: container,
      child: MaterialApp.router(
        theme: buildTheme(Brightness.light, AppColors.seeds.first),
        locale: const Locale('vi'),
        supportedLocales: const [Locale('vi')],
        localizationsDelegates: const [GlobalMaterialLocalizations.delegate, GlobalWidgetsLocalizations.delegate, GlobalCupertinoLocalizations.delegate],
        routerConfig: r,
      ),
    ),
  );
  await _frames(t);
  await t.tap(find.text('GỐC'));
  await _frames(t, 60);
  return r;
}

Future<void> _frames(WidgetTester t, [int n = 40]) async {
  for (var i = 0; i < n; i++) {
    await t.pump(const Duration(milliseconds: 16));
  }
}

Future<void> _back(WidgetTester t) async {
  await t.binding.handlePopRoute();
  await _frames(t, 40);
}

Future<void> _close(WidgetTester t, GoRouter r) async {
  await t.pumpWidget(const SizedBox());
  await t.pump(const Duration(seconds: 2));
  r.dispose();
}

bool _onForm(WidgetTester t) => find.text('GỐC').hitTestable().evaluate().isEmpty;

void main() {
  setUpAll(() async {
    await initializeDateFormatting('vi');
    final dir = await Directory.systemTemp.createTemp('lht_form_guard');
    Hive.init(dir.path);
    store = LocalStore();
    await store.initForTest();
    services = Services.forTest(store);
    container = ProviderContainer();
    store.put(E.appSettings, {'id': 's1', 'baseCurrencyCode': 'VND', 'financeMonthStartDay': 1, 'firstDayOfWeek': 1});
    store.put(E.currencies, {'id': 'cur-vnd', 'code': 'VND', 'name': 'VND', 'symbol': '₫', 'decimals': 0, 'symbolPosition': 1, 'isBase': true});
    store.put(E.accounts, {'id': 'acc-1', 'name': 'Ví', 'type': 1, 'currencyCode': 'VND', 'openingBalance': 0, 'sortOrder': 0});
  });

  final forms = <(String, Widget Function())>[
    ('Nhắc nhở', () => const ReminderEditPage()),
    ('Lịch trình', () => const EventEditPage()),
    ('Tài khoản', () => const AccountEditPage()),
    ('Công nợ', () => const DebtEditPage()),
  ];

  for (final (name, form) in forms) {
    testWidgets('FM33 $name: chưa đổi gì → back rời trang ngay, không hỏi', (t) async {
      final r = await _open(t, form());
      expect(_onForm(t), isTrue);
      await _back(t);
      expect(find.text('Bỏ thay đổi?'), findsNothing);
      expect(_onForm(t), isFalse);
      await _close(t, r);
    });

    testWidgets('FM32/FM34 $name: đã gõ → hỏi; Ở lại giữ chữ; Bỏ thay đổi rời trang, không ghi dữ liệu', (t) async {
      final before = {
        for (final e in [E.reminders, E.events, E.accounts, E.debts]) e: store.all(e).length,
      };
      final r = await _open(t, form());
      await t.enterText(find.byType(TextField).first, 'Đang nhập dở');
      await _frames(t, 10);
      await _back(t);
      expect(find.text('Bỏ thay đổi?'), findsOneWidget);
      await t.tap(find.text('Ở lại'));
      await _frames(t, 30);
      expect(_onForm(t), isTrue);
      expect(find.text('Đang nhập dở'), findsOneWidget, reason: 'giữ giá trị đang nhập');
      await _back(t);
      await t.tap(find.widgetWithText(FilledButton, 'Bỏ thay đổi'));
      await _frames(t, 60);
      expect(_onForm(t), isFalse);
      for (final e in before.entries) {
        expect(store.all(e.key).length, e.value, reason: 'huỷ không ghi ${e.key}');
      }
      await _close(t, r);
    });
  }

  // FM21: bấm lưu khi thiếu trường bắt buộc → báo lỗi, cuộn tới và đặt con trỏ vào đúng ô lỗi (không chỉ hiện thông báo).
  final saves = <(String, Widget Function(), String, String)>[
    ('Nhắc nhở', () => const ReminderEditPage(), 'Lưu nhắc nhở', 'VD: Uống nước, Uống thuốc'),
    ('Lịch trình', () => const EventEditPage(), 'Tạo lịch trình', 'Tên lịch trình…'),
    ('Tài khoản', () => const AccountEditPage(), 'Lưu', 'Tên tài khoản'),
    ('Công nợ', () => const DebtEditPage(), 'Lưu khoản công nợ', 'Người vay'),
  ];
  for (final (name, form, save, field) in saves) {
    testWidgets('FM21 $name: lưu khi trống → con trỏ về ô lỗi đầu tiên, không ghi dữ liệu', (t) async {
      final before = {
        for (final e in [E.reminders, E.events, E.accounts, E.debts]) e: store.all(e).length,
      };
      final r = await _open(t, form());
      FocusManager.instance.primaryFocus?.unfocus();
      await _frames(t, 10);
      await t.tap(find.text(save).last);
      await _frames(t, 60);
      final ef = find.ancestor(of: find.text(field).first, matching: find.byType(EditableText)).evaluate().isNotEmpty
          ? find.ancestor(of: find.text(field).first, matching: find.byType(EditableText))
          : find.descendant(
              of: find.ancestor(of: find.text(field).first, matching: find.byType(TextField)),
              matching: find.byType(EditableText),
            );
      final focused = t.widget<EditableText>(ef.first).focusNode.hasFocus;
      expect(focused, isTrue, reason: '$name: ô "$field" phải được focus');
      expect(_onForm(t), isTrue);
      for (final e in before.entries) {
        expect(store.all(e.key).length, e.value);
      }
      await _close(t, r);
    });
  }

  // FM41/FM42 (gần đúng tự động — chưa thay được TalkBack/VoiceOver thật): mọi ô nhập có nhãn hoặc gợi ý để trình đọc màn hình
  // đọc được, mọi nút chỉ có biểu tượng có tooltip (= nhãn ngữ nghĩa), nút lưu là "button" có nhãn; ô đầu tiên một dòng
  // dùng phím Next để chuyển tiếp thay vì đóng bàn phím.
  for (final (name, form, save, _) in saves) {
    testWidgets('FM41/FM42 $name: nhãn ngữ nghĩa ô nhập / nút biểu tượng / nút lưu, phím Next ở ô đầu', (t) async {
      final sem = t.ensureSemantics();
      final r = await _open(t, form());
      for (final e in find.byType(TextField).evaluate()) {
        final d = (e.widget as TextField).decoration;
        final named = (d?.labelText ?? d?.hintText ?? d?.label?.toString() ?? '').trim().isNotEmpty;
        expect(named, isTrue, reason: '$name: ô nhập thiếu nhãn/gợi ý');
      }
      for (final e in find.byType(IconButton).evaluate()) {
        final b = e.widget as IconButton;
        expect((b.tooltip ?? '').isNotEmpty, isTrue, reason: '$name: nút biểu tượng thiếu tooltip (${b.icon})');
      }
      final node = t.getSemantics(find.text(save).last);
      expect(node.label.contains(save) || node.getSemanticsData().label.contains(save), isTrue);
      final first = t.widget<TextField>(find.byType(TextField).first);
      if ((first.maxLines ?? 1) == 1) {
        expect(first.textInputAction, TextInputAction.next, reason: '$name: ô đầu nên dùng Next');
      }
      await _close(t, r);
      sem.dispose();
    });
  }
}
