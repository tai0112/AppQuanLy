import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:lht_money/data/widget_actions.dart';
import 'package:lht_money/data/widget_config.dart';

/// Android (Kotlin) ↔ Dart: cùng bảng thao tác, cùng URI, cùng khoá payload — mỗi nút trên widget Android có đích thật.
void main() {
  final dir = 'android/app/src/main/kotlin/vn/lht/lht_money';
  final v3 = File('$dir/WidgetV3.kt').readAsStringSync();
  final provider = File('$dir/LHTWidgetProvider.kt').readAsStringSync();
  final kotlin = '$v3\n$provider';

  Map<String, String> parseMap(String s) => {for (final m in RegExp(r'"([^"]*)" to "([^"]*)"').allMatches(s)) m.group(1)!: m.group(2)!};

  List<String> kList(String name) {
    final m = RegExp('val $name = listOf\\(([^)]*)\\)').firstMatch(v3);
    expect(m, isNotNull, reason: name);
    return [for (final x in RegExp(r'"([^"]*)"').allMatches(m!.group(1)!)) x.group(1)!];
  }

  final routeRe = RegExp(r'"(\w+)" to WidgetRoute\("([^"]*)", mapOf\(([^)]*)\), "([^"]*)"([^)]*)\)');

  test('Kotlin WidgetActionCodes.ROUTES khớp WidgetActions.all: ID, đường dẫn, query, nhãn, needsJar, button (cùng thứ tự)', () {
    final ms = routeRe.allMatches(v3).toList();
    expect([for (final m in ms) m.group(1)], [for (final a in WidgetActions.all) a.id]);
    for (final m in ms) {
      final a = WidgetActions.byId(m.group(1)!)!;
      expect(m.group(2), a.path, reason: a.id);
      expect(parseMap(m.group(3)!), a.query, reason: a.id);
      expect(m.group(4), a.label, reason: a.id);
      expect(m.group(5)!.contains('needsJar = true'), a.needsJar, reason: a.id);
      expect(m.group(5)!.contains('button = false'), !a.button, reason: a.id);
    }
  });

  test('Hằng số, nút mặc định, vùng chạm, kỳ, nhóm Tổng hợp, quickAction cũ khớp Dart', () {
    expect(v3, contains('const val SCHEME = "${WidgetActions.scheme}"'));
    expect(v3, contains('const val MARKER = "${WidgetActions.marker}"'));
    expect(kList('LEGACY_IDS'), WidgetActions.legacyQuickIds);
    expect(kList('SLOTS'), [for (final s in WidgetSlot.values) s.id]);
    expect(kList('PERIODS'), MoneyPeriod.all);
    expect(kList('SECTIONS'), OverviewSection.all);
    expect(v3, contains('listOf("date", "weather", "love", "agenda", "quick", "money")'));
    expect(OverviewSection.defaults(QuickPlacement.above), ['date', 'weather', 'love', 'agenda', 'quick', 'money']);
    final body = v3.substring(v3.indexOf('fun legacy(v: String?)'));
    final legacy = body.substring(0, body.indexOf('}'));
    for (final v in [null, '', 'expense', 'income', 'scan', 'event', 'schedule', 'camera', 'weird']) {
      final want = WidgetActions.legacyQuickAction(v);
      final arm = RegExp(
        r'^\s*(.+?) -> "(\w+)"$',
        multiLine: true,
      ).allMatches(legacy).firstWhere((m) => m.group(1) == 'else' || RegExp(r'"([^"]*)"').allMatches(m.group(1)!).any((x) => x.group(1) == v));
      expect(arm.group(2), want, reason: '$v');
    }
  });

  test('OPTION_DEFAULTS của Kotlin khớp mặc định WidgetOptions', () {
    final start = v3.indexOf('val OPTION_DEFAULTS');
    final body = v3.substring(start, v3.indexOf('\n    )', start));
    final ms = RegExp(r'"([\w.]+)" to ("([^"]*)"|true|false)').allMatches(body).toList();
    expect(ms, isNotEmpty);
    for (final m in ms) {
      final spec = WidgetOptions.byKey(m.group(1)!);
      expect(spec, isNotNull, reason: m.group(1));
      final v = m.group(3) ?? (m.group(2) == 'true');
      expect(v, spec!.defaultValue, reason: m.group(1));
    }
  });

  test('Thuật toán uriFor của Kotlin (mô phỏng) cho đúng URI như WidgetActions.uriFor', () {
    // Mô phỏng nguyên văn: query theo khoá đã sắp xếp, URLEncoder (UTF-8, dấu cách → +), marker cuối, host = đoạn đầu đường dẫn.
    String enc(String s) => Uri.encodeQueryComponent(s);
    String kUri(String id, String? jar) {
      final m = routeRe.allMatches(v3).firstWhere((m) => m.group(1) == id);
      final q = parseMap(m.group(3)!);
      if (m.group(5)!.contains('needsJar = true') && jar != null && jar.isNotEmpty) q['id'] = jar;
      final keys = q.keys.toList()..sort();
      final parts = [for (final k in keys) '${enc(k)}=${enc(q[k]!)}', 'homeWidget'];
      final p = m.group(2)!;
      final slash = p.indexOf('/');
      final host = slash < 0 ? p : p.substring(0, slash);
      final path = slash < 0 ? '' : p.substring(slash);
      return 'lhtmoney://$host$path?${parts.join('&')}';
    }

    // Đoạn mã Kotlin đúng như mô phỏng
    expect(v3, contains(r'q.keys.sorted().map { "${enc(it)}=${enc(q.getValue(it))}" } + MARKER'));
    expect(v3, contains(r'return "$SCHEME://$host$path?${parts.joinToString("&")}"'));
    expect(v3, contains('URLEncoder.encode(s, "UTF-8")'));
    expect(v3, contains('ROUTES[id] ?: ROUTES.getValue("home")'));
    for (final a in WidgetActions.all) {
      expect(kUri(a.id, null), WidgetActions.uriFor(a.id).toString(), reason: a.id);
      expect(WidgetActions.parse(Uri.parse(kUri(a.id, 'j_1')))?.action.id, a.id, reason: a.id);
      if (a.needsJar) expect(kUri(a.id, 'j_1'), WidgetActions.uriFor(a.id, jarId: 'j_1').toString(), reason: a.id);
    }
  });

  test('Android: mọi điểm chạm mở qua HOME_WIDGET_LAUNCH_ACTION + WidgetActionCodes.uriFor, không URI viết tay', () {
    expect(kotlin, isNot(contains('lhtmoney://app/')));
    expect(kotlin, isNot(contains('Intent.ACTION_VIEW')), reason: 'plugin bỏ qua ACTION_VIEW');
    expect(provider, contains('HOME_WIDGET_LAUNCH_ACTION'));
    expect(RegExp(r'WidgetActionCodes\.uriFor\(').allMatches(kotlin).length, greaterThan(5));
    expect(v3, contains('WidgetActionCodes.uriFor('));
  });

  test('Android đọc đúng tên khoá payload V3 mà Dart ghi', () {
    final json = WidgetProfile.fresh(id: 'k').copyWith().toJson().toString();
    expect(json, contains('sizes'));
    for (final key in [
      'sizes',
      'showQuickActions',
      'quickActionIds',
      'quickPlacement',
      'showMoneyBlock',
      'showBalance',
      'moneyMetric',
      'tapActionBySlot',
      'defaultAction',
      'incomeFirst',
      'compactMoney',
      'buttonLabels',
      'moneyPeriod',
      'sectionOrder',
      'disabledActions',
      'periods',
      'from',
      'until',
      'lunar',
      'byDate',
      'showLunar',
      'globalHideMoney',
      'hideMoney',
      'privacyMode',
      'balanceKnown',
      'monthEnd',
    ]) {
      expect(kotlin, contains('"$key"'), reason: key);
    }
    for (final key in ['showQuickActions', 'quickActionIds', 'quickPlacement', 'showMoneyBlock', 'showBalance', 'moneyMetric']) {
      expect(json, contains(key), reason: 'Dart ghi $key');
    }
  });
}
