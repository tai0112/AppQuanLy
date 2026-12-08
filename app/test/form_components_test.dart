// Component form dùng chung UI 2.0 (SE20–SE21, SE27): FieldPair xếp dọc khi hẹp / chữ lớn (FM13),
// FormSaveButton khoá khi đang lưu — bấm liên tục không lưu trùng, lỗi thì mở khoá (FM29/FM30), SectionField có nhãn (FM02).
import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:lht_money/core/theme.dart';
import 'package:lht_money/core/ui.dart';

Widget _app(Widget child, {double width = 360, double scale = 1}) => MaterialApp(
  theme: buildTheme(Brightness.light, AppColors.seeds.first),
  home: MediaQuery(
    data: MediaQueryData(size: Size(width, 800), textScaler: TextScaler.linear(scale)),
    child: Scaffold(
      body: Center(
        child: SizedBox(width: width - 40, child: child),
      ),
    ),
  ),
);

void main() {
  const a = TextField(decoration: InputDecoration(labelText: 'Số tiền'));
  const b = TextField(decoration: InputDecoration(labelText: 'Tiền tệ'));

  testWidgets('FM13 FieldPair: đủ rộng → cạnh nhau; 320dp chữ 1.3 → xếp dọc, không tràn', (t) async {
    await t.pumpWidget(_app(const FieldPair(first: a, second: b)));
    expect(t.getTopLeft(find.text('Tiền tệ')).dy, moreOrLessEquals(t.getTopLeft(find.text('Số tiền')).dy, epsilon: 1));
    await t.pumpWidget(_app(const FieldPair(first: a, second: b), width: 320, scale: 1.3));
    await t.pump();
    expect(t.getTopLeft(find.text('Tiền tệ')).dy, greaterThan(t.getTopLeft(find.text('Số tiền')).dy + 20), reason: 'xếp dọc');
    expect(t.takeException(), isNull);
  });

  testWidgets('FM29/FM30 FormSaveButton: bấm liên tục khi đang lưu chỉ chạy một lần; lỗi → mở khoá để thử lại', (t) async {
    var calls = 0;
    var gate = Completer<void>();
    await t.pumpWidget(
      _app(
        FormSaveButton(
          label: 'Lưu',
          // Như các form thật: tự bắt lỗi (toast) — nút chỉ cần mở khoá lại
          onPressed: () async {
            calls++;
            try {
              await gate.future;
            } on StateError catch (_) {}
          },
        ),
      ),
    );
    await t.tap(find.byType(FilledButton));
    await t.pump();
    await t.tap(find.byType(FilledButton), warnIfMissed: false);
    await t.tap(find.byType(FilledButton), warnIfMissed: false);
    await t.pump();
    expect(calls, 1, reason: 'đang lưu → khoá');
    expect(find.byType(CircularProgressIndicator), findsOneWidget);
    expect(t.widget<FilledButton>(find.byType(FilledButton)).onPressed, isNull);
    gate.completeError(StateError('mất mạng'));
    await t.pump();
    await t.pump(const Duration(milliseconds: 300));
    expect(t.widget<FilledButton>(find.byType(FilledButton)).onPressed, isNotNull, reason: 'lỗi → mở lại nút');
    gate = Completer<void>()..complete();
    await t.tap(find.byType(FilledButton));
    await t.pump(const Duration(milliseconds: 300));
    expect(calls, 2);
  });

  testWidgets('FM02/FM04 SectionField có nhãn: nhãn còn sau khi nhập, không viền khi focus', (t) async {
    final c = TextEditingController();
    await t.pumpWidget(_app(SectionField(controller: c, hint: 'VD: Tiền điện', label: 'Tên')));
    await t.enterText(find.byType(TextField), 'Điện tháng 12');
    await t.pump();
    expect(find.text('Tên'), findsOneWidget);
    final deco = t.widget<TextField>(find.byType(TextField)).decoration!;
    expect(deco.focusedBorder, InputBorder.none);
    expect(deco.enabledBorder, InputBorder.none);
  });

  testWidgets('FormSheetHeader: tiêu đề dài xuống dòng ở 320dp chữ 2.0, nút đóng còn bấm được', (t) async {
    t.view.physicalSize = const Size(320 * 3, 800 * 3);
    t.view.devicePixelRatio = 3;
    addTearDown(t.view.reset);
    await t.pumpWidget(_app(const FormSheetHeader(title: 'Sửa khoản công nợ', icon: Icons.handshake_rounded), width: 320, scale: 2));
    expect(t.takeException(), isNull);
    expect(find.byTooltip('Đóng').hitTestable(), findsOneWidget);
  });
}
