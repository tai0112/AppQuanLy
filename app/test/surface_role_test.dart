// Bề mặt lồng nhau: một nhóm (AppCard) = MỘT lớp nền; dòng bên trong (OpenCard / AppCard lồng) phẳng, không chồng thêm
// lớp nền mờ — trên mọi phong cách × kiểu thẻ × sáng/tối. Thẻ độc lập, thẻ có màu riêng và vai trò chỉ định rõ giữ nguyên.
import 'package:animations/animations.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:lht_money/core/app_style.dart';
import 'package:lht_money/core/theme.dart';
import 'package:lht_money/core/ui.dart';
import 'package:lht_money/data/home_style.dart';

const _row = Key('row'), _nested = Key('nested'), _forced = Key('forced'), _colored = Key('colored'), _alone = Key('alone'), _group = Key('group');

Widget _screen(ThemeData theme) => MaterialApp(
  theme: theme,
  home: Scaffold(
    body: ListView(
      padding: const EdgeInsets.all(16),
      children: [
        AppCard(
          key: _group,
          padding: const EdgeInsets.symmetric(vertical: 8),
          child: Column(
            children: [
              const Text('Hôm nay'),
              const OpenCard(key: _row, page: Text('sửa'), child: Text('Dòng giao dịch')),
              const AppCard(key: _nested, child: Text('Thẻ lồng')),
              const OpenCard(key: _forced, role: SurfaceRole.standalone, page: Text('x'), child: Text('Thẻ riêng trong nhóm')),
              OpenCard(key: _colored, color: Colors.amber.withValues(alpha: 0.2), page: const Text('x'), child: const Text('Ô màu riêng')),
            ],
          ),
        ),
        const SizedBox(height: 12),
        const OpenCard(key: _alone, page: Text('x'), child: Text('Thẻ độc lập')),
      ],
    ),
  ),
);

OpenContainer _oc(WidgetTester t, Key k) =>
    t.widget<OpenContainer<Object?>>(find.descendant(of: find.byKey(k), matching: find.byWidgetPredicate((w) => w is OpenContainer)));

/// Các lớp có nền (BoxDecoration có màu / gradient) bên trong [k], không tính chính nó.
int _fills(WidgetTester t, Key k) => find
    .descendant(of: find.byKey(k), matching: find.byType(Container))
    .evaluate()
    .map((e) => (e.widget as Container).decoration)
    .whereType<BoxDecoration>()
    .where((d) => (d.color != null && d.color!.a > 0) || d.gradient != null)
    .length;

void main() {
  for (final preset in HomeStyle.presets) {
    for (final card in [HomeStyle.cardSolid, HomeStyle.cardSoft, HomeStyle.cardGlass]) {
      for (final b in Brightness.values) {
        final style = HomeStyle(preset: preset, cardStyle: card);
        // Midnight luôn tối theo chính sách hiện có → tổ hợp sáng thực chất là tối (vẫn kiểm, ghi rõ trong tên)
        final eff = forcesDark(style) ? '${b.name}→dark' : b.name;
        testWidgets('T01/T11 $preset · $card · $eff: nhóm một lớp nền, dòng phẳng', (t) async {
          final theme = buildTheme(b, AppColors.seeds.first, style: style);
          await t.pumpWidget(_screen(theme));
          await t.pump();

          // Dòng trong nhóm: không nền, nhưng màu chuyển cảnh là màu ĐẶC của nhóm (không lộ nền trong suốt khi biến hình)
          final row = _oc(t, _row);
          expect(row.closedColor, Colors.transparent);
          expect(row.middleColor!.a, 1.0);
          final fill = SurfaceScope.maybeOf(t.element(find.text('Dòng giao dịch')))!.fill;
          expect(row.middleColor, fill);
          expect(row.openColor.a, 1.0);

          // Thẻ lồng: không chồng thêm lớp nền / viền / bóng
          expect(_fills(t, _nested), 0);

          // Chỉ định rõ / màu riêng: giữ nguyên
          expect(_oc(t, _forced).closedColor.a, greaterThan(0));
          expect(_oc(t, _colored).closedColor, Colors.amber.withValues(alpha: 0.2));

          // Thẻ độc lập ngoài nhóm: vẫn là thẻ (có nền theo kiểu thẻ), chuyển cảnh nền đặc
          final alone = _oc(t, _alone);
          expect(alone.closedColor.a, greaterThan(0));
          expect(alone.middleColor!.a, 1.0);

          // T35: chữ trên nền nhóm (đã trộn lên nền trang) đủ tương phản
          expect(contrastRatio(theme.colorScheme.onSurface, fill), greaterThanOrEqualTo(4.5));
          expect(t.takeException(), isNull);
        });
      }
    }
  }

  testWidgets('T23/T25 bấm dòng nhúng vẫn mở đúng trang; bấm nhanh hai lần không mở trùng', (t) async {
    await t.pumpWidget(
      _screen(
        buildTheme(
          Brightness.dark,
          AppColors.seeds.first,
          style: const HomeStyle(preset: HomeStyle.midnight, cardStyle: HomeStyle.cardGlass),
        ),
      ),
    );
    await t.tap(find.text('Dòng giao dịch'));
    await t.pump(const Duration(milliseconds: 20));
    await t.tap(find.text('Dòng giao dịch'), warnIfMissed: false);
    await t.pumpAndSettle();
    expect(find.text('sửa'), findsOneWidget);
    // Quay lại: thu về đúng chỗ, dòng vẫn phẳng
    Navigator.of(t.element(find.text('sửa'))).pop();
    await t.pumpAndSettle();
    expect(find.text('sửa'), findsNothing);
    expect(_oc(t, _row).closedColor, Colors.transparent);
    expect(t.takeException(), isNull);
  });

  testWidgets('Hộp thoại mở từ trong nhóm là bề mặt mới (không bị coi là dòng nhúng)', (t) async {
    await t.pumpWidget(_screen(buildTheme(Brightness.light, AppColors.seeds.first)));
    showDialog<void>(
      context: t.element(find.text('Dòng giao dịch')),
      builder: (_) => const Dialog(
        child: OpenCard(key: Key('dlg'), page: Text('x'), child: Text('Trong hộp thoại')),
      ),
    );
    await t.pumpAndSettle();
    expect(_oc(t, const Key('dlg')).closedColor.a, greaterThan(0));
  });

  testWidgets('Nhóm có nền một lớp duy nhất (không có lớp con nào vẽ nền)', (t) async {
    await t.pumpWidget(
      _screen(
        buildTheme(
          Brightness.dark,
          AppColors.seeds.first,
          style: const HomeStyle(preset: HomeStyle.aurora, cardStyle: HomeStyle.cardSoft),
        ),
      ),
    );
    await t.pump();
    // Lớp nền có màu trong nhóm: chỉ của nhóm + thẻ được chỉ định riêng / màu riêng (OpenContainer vẽ bằng Material, không đếm ở đây)
    expect(_fills(t, _group), 1);
  });
}
