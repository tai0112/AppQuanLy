import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:lht_money/data/widget_actions.dart';
import 'package:lht_money/data/widget_icons.dart';

/// Android: mỗi biểu tượng tuỳ chọn (WidgetIcons) và mỗi thao tác nút (WidgetActions) có vector drawable + ánh xạ Kotlin.
void main() {
  const res = 'android/app/src/main/res/drawable';
  final kt = File('android/app/src/main/kotlin/vn/lht/lht_money/WidgetCharts.kt').readAsStringSync();

  Map<String, String> kMap(String name) {
    final start = kt.indexOf('val $name: Map<String, Int> = mapOf(');
    expect(start, greaterThanOrEqualTo(0), reason: name);
    final body = kt.substring(start, kt.indexOf('\n  )', start));
    return {for (final m in RegExp(r'"(\w+)" to R\.drawable\.(\w+)').allMatches(body)) m.group(1)!: m.group(2)!};
  }

  void expectVector(String drawable) {
    final f = File('$res/$drawable.xml');
    expect(f.existsSync(), isTrue, reason: drawable);
    final xml = f.readAsStringSync();
    expect(xml, contains('<vector'), reason: drawable);
    expect(xml, contains('android:pathData="M'), reason: drawable);
    expect(xml, contains('Apache License 2.0'), reason: drawable);
  }

  test('WidgetIconRes.ICONS khớp đúng bộ WidgetIcons.all và mọi drawable lht_wi_<id> tồn tại', () {
    final icons = kMap('ICONS');
    expect(icons.keys.toSet(), {for (final i in WidgetIcons.all) i.id});
    for (final i in WidgetIcons.all) {
      expect(icons[i.id], 'lht_wi_${i.id}', reason: i.id);
      expectVector('lht_wi_${i.id}');
    }
  });

  test('WidgetIconRes.ACTIONS có biểu tượng mặc định cho mọi thao tác, drawable tồn tại', () {
    final actions = kMap('ACTIONS');
    expect(actions.keys.toSet(), {for (final a in WidgetActions.all) a.id});
    for (final e in actions.entries) {
      expectVector(e.value);
    }
  });

  test('Kotlin đọc buttonIcons và ưu tiên biểu tượng tuỳ chỉnh rồi mới tới mặc định', () {
    final v3 = File('android/app/src/main/kotlin/vn/lht/lht_money/WidgetV3.kt').readAsStringSync();
    expect(v3, contains('"buttonIcons"'));
    expect(kt, contains('iconId?.let { ICONS[it] } ?: ACTIONS[actionId]'));
    expect(v3, contains('"setColorFilter", theme.accentColor'));
  });
}
