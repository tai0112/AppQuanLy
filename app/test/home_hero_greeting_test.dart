// Trang chủ: màu thẻ số dư cấu hình được (lưu theo tài khoản, giữ qua các lần lưu khác) + lời chào không mất chữ.
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:lht_money/data/home_style.dart';
import 'package:lht_money/core/theme.dart';
import 'package:lht_money/features/home.dart';
import 'package:lht_money/features/home_settings.dart';
import 'package:lht_money/features/registry.dart';

void main() {
  group('Màu thẻ số dư', () {
    test('mặc định theo màu chủ đạo; chọn màu → lưu #RRGGBB; giá trị hỏng → bỏ', () {
      final d = HomeLayout.defaults();
      expect(d.heroColor, isNull);
      final primary = AppColors.seeds.first;
      expect(d.heroGradient(primary).colors.first, HomeLayout.defaults().copyWith(heroColor: () => colorHex(primary)).heroGradient(Colors.red).colors.first);

      final red = d.copyWith(heroColor: () => '#E5484D');
      final back = HomeLayout.fromJson(red.toJson());
      expect(back.heroColor, '#E5484D');
      expect(back.heroGradient(primary).colors.first, isNot(d.heroGradient(primary).colors.first));

      expect(HomeLayout.fromJson({...red.toJson(), 'heroColor': 'đỏ'}).heroColor, isNull);
      expect(HomeLayout.fromJson({...red.toJson(), 'heroColor': 123}).heroColor, isNull);
      // Về "theo màu chủ đạo"
      expect(red.copyWith(heroColor: () => null).heroColor, isNull);
    });

    test('đổi tuỳ chọn khác (vd ẩn số tiền ở Tài sản ròng) không làm mất màu đã chọn', () {
      final l = HomeLayout.defaults().copyWith(heroColor: () => '#30A46C');
      final toggled = l.copyWith(hideMoney: true);
      expect(toggled.heroColor, '#30A46C');
      expect(toggled.hideMoney, isTrue);
    });

    test('màu nhạt vẫn được làm đậm → chữ trắng đọc rõ', () {
      for (final c in AppColors.palette) {
        final g = HomeLayout.defaults().copyWith(heroColor: () => colorHex(c)).heroGradient(Colors.teal);
        for (final stop in g.colors) {
          expect(contrastRatio(Colors.white, stop), greaterThanOrEqualTo(4.5), reason: colorHex(c));
        }
      }
    });

    testWidgets('bảng chọn: bấm màu → báo #RRGGBB; bấm "Theo màu chủ đạo" → null', (t) async {
      String? picked = 'x';
      await t.pumpWidget(
        MaterialApp(
          theme: buildTheme(Brightness.dark, AppColors.seeds.first),
          home: Scaffold(body: HeroColorPicker(value: null, onChanged: (v) => picked = v)),
        ),
      );
      await t.tap(find.bySemanticsLabel('Màu ${colorHex(AppColors.palette[2])}'));
      expect(picked, colorHex(AppColors.palette[2]));
      await t.tap(find.bySemanticsLabel('Theo màu chủ đạo'));
      expect(picked, isNull);
      expect(find.text('Tổng số dư'), findsOneWidget);
    });
  });

  group('Lời chào', () {
    Future<String> shown(WidgetTester t, double width, String? name, {bool timeOfDay = false}) async {
      await t.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Center(
              child: SizedBox(
                width: width,
                child: HomeGreeting(name: name, timeOfDay: timeOfDay),
              ),
            ),
          ),
        ),
      );
      await t.pump(const Duration(milliseconds: 300));
      return t.widget<Text>(find.byType(Text)).data!;
    }

    testWidgets('đủ chỗ → họ tên đầy đủ; hẹp → tên gọi trọn chữ (không "Lê Ngọc…")', (t) async {
      expect(await shown(t, 600, 'Lê Ngọc Tài'), 'Chào Lê Ngọc Tài 👋');
      final narrow = await shown(t, 150, 'Lê Ngọc Tài');
      expect(narrow, 'Chào Tài 👋');
      expect(find.text('Chào Lê Ngọc… 👋'), findsNothing);
      // Chào theo buổi cũng rút về tên gọi
      expect(await shown(t, 200, 'Lê Ngọc Tài', timeOfDay: true), endsWith('Tài 👋'));
      expect(await shown(t, 300, null), 'Xin chào 👋');
      expect(t.takeException(), isNull);
    });
  });
}
