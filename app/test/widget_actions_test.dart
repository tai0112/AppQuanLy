import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:lht_money/data/widget_actions.dart';
import 'package:lht_money/features/registry.dart' show featureById;

/// Danh mục thao tác widget: Dart ↔ Swift ↔ router phải khớp nhau (mỗi nút có đích thật).
void main() {
  final swift = File('ios/LHTWidget/LHTWidget.swift').readAsStringSync();
  final appDart = File('lib/app.dart').readAsStringSync();

  /// `case .expense: return ("tx/add", ["type": "1"])` → {expense: (tx/add, {type: 1})}
  Map<String, (String, Map<String, String>)> swiftRoutes() {
    final out = <String, (String, Map<String, String>)>{};
    final re = RegExp(r'case \.(\w+): return \("([^"]*)", \[([^\]]*)\]\)');
    for (final m in re.allMatches(swift)) {
      final q = <String, String>{};
      for (final kv in RegExp(r'"([^"]+)":\s*"([^"]*)"').allMatches(m.group(3)!)) {
        q[kv.group(1)!] = kv.group(2)!;
      }
      out[m.group(1)!] = (m.group(2)!, q);
    }
    return out;
  }

  Map<String, String> swiftTable(String start, String end) {
    final body = swift.substring(swift.indexOf(start));
    final stop = body.indexOf(end);
    return {for (final m in RegExp(r'case \.(\w+): return "([^"]*)"').allMatches(body.substring(0, stop))) m.group(1)!: m.group(2)!};
  }

  Map<String, String> swiftLabels() => swiftTable('var label: String {', 'var a11y: String {');

  test('ID ổn định, không trùng; nút chọn được có nhãn ngắn và nhãn trợ năng', () {
    final ids = WidgetActions.all.map((a) => a.id).toList();
    expect(ids.toSet().length, ids.length);
    for (final a in WidgetActions.all) {
      expect(a.label, isNotEmpty);
      expect(a.a11y.length, greaterThanOrEqualTo(a.label.length), reason: a.id);
    }
    // Những ID này đã ghi vào cấu hình (quickAction) — không được mất
    for (final id in ['expense', 'income', 'scan', 'event']) {
      expect(WidgetActions.byId(id), isNotNull);
    }
  });

  test('Swift WidgetActionCode khớp Dart: cùng ID, đường dẫn, query, nhãn', () {
    final routes = swiftRoutes();
    final labels = swiftLabels();
    expect(routes.keys.toSet(), WidgetActions.all.map((a) => a.id).toSet());
    for (final a in WidgetActions.all) {
      expect(routes[a.id]!.$1, a.path, reason: a.id);
      expect(routes[a.id]!.$2, a.query, reason: a.id);
      expect(labels[a.id], a.label, reason: a.id);
    }
    // Nhãn VoiceOver đầy đủ cũng khớp (nút widget đọc cùng câu với preview Flutter)
    final a11y = swiftTable('var a11y: String {', 'var isButton: Bool');
    for (final a in WidgetActions.all) {
      expect(a11y[a.id], a.a11y, reason: a.id);
    }
  });

  test('Swift: mọi điểm chạm đi qua WidgetActionCode / LHTLink (có marker homeWidget), không còn URL thô thiếu marker', () {
    final raw = RegExp(r'"lhtmoney://[^"]*"').allMatches(swift).map((m) => m.group(0)!).toList();
    for (final s in raw) {
      expect(s, contains('homeWidget'), reason: s);
    }
    expect(swift, contains('static let marker = "homeWidget"'));
    expect(swift, contains('.widgetURL(primaryURL)'));
    // Link dùng được từ iOS 14 — không chặn hàng nút trên iOS 15.5–16
    expect(RegExp(r'if #available\(iOS 17\.0, \*\) \{\s*Link').hasMatch(swift), isFalse);
  });

  test('mỗi thao tác có màn thật trong router và quyền chức năng tồn tại', () {
    final paths = RegExp(r"path: '([^']+)'").allMatches(appDart).map((m) => m.group(1)!).toSet();
    final now = DateTime(2026, 12, 18);
    for (final a in WidgetActions.all) {
      final t = WidgetActions.target(WidgetIntent(a, jarId: a.needsJar ? 'j1' : null), now);
      expect(paths, contains(t.route), reason: '${a.id} → ${t.route}');
      if (a.featureId != null) expect(featureById(a.featureId!), isNotNull, reason: a.id);
    }
  });

  test('cấu hình nút: lọc ID lạ / trùng / không phải nút, giữ thứ tự, rỗng → mặc định cũ', () {
    expect(WidgetActions.sanitizeIds(['camera', 'nope', 'camera', 'jarDetail', 'chat', 3]), ['camera', 'chat']);
    expect(WidgetActions.sanitizeIds(null), WidgetActions.legacyQuickIds);
    expect(WidgetActions.sanitizeIds(const []), WidgetActions.legacyQuickIds);
    expect(WidgetActions.sanitizeIds(['expense', 'income', 'camera', 'event', 'chat'], max: 4), ['expense', 'income', 'camera', 'event']);
    expect(WidgetActions.legacyQuickAction('scan'), 'scan');
    expect(WidgetActions.legacyQuickAction('schedule'), 'event');
    expect(WidgetActions.legacyQuickAction(null), 'expense');
    expect(WidgetActions.legacyQuickAction('weird'), 'expense');
  });

  test('iOS Runner: đăng ký scheme lhtmoney, tắt deep link mặc định của Flutter (một luồng xử lý)', () {
    final plist = File('ios/Runner/Info.plist').readAsStringSync();
    expect(plist, contains('<string>lhtmoney</string>'));
    expect(RegExp(r'<key>FlutterDeepLinkingEnabled</key>\s*<false/>').hasMatch(plist), isTrue);
  });

  test('Android: nút widget dùng action của plugin home_widget (ACTION_VIEW bị plugin bỏ qua)', () {
    final kt = File('android/app/src/main/kotlin/vn/lht/lht_money/LHTWidgetProvider.kt').readAsStringSync();
    expect(kt, contains('HomeWidgetLaunchIntent.HOME_WIDGET_LAUNCH_ACTION'));
    expect(kt, isNot(contains('Intent(Intent.ACTION_VIEW')));
    for (final m in RegExp(r'"(lhtmoney://app/[^"$]*)').allMatches(kt)) {
      final s = m.group(1)!;
      if (s.endsWith('=')) continue; // id nối thêm lúc chạy
      expect(WidgetActions.parse(Uri.parse(s)), isNotNull, reason: s);
    }
  });
}
