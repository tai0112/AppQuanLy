import 'package:flutter_test/flutter_test.dart';
import 'package:lht_money/data/background.dart';
import 'package:lht_money/data/widget_config.dart';
import 'package:lht_money/data/widget_launch.dart';

void main() {
  group('WidgetConfig & Themes', () {
    test('has 8 widget kinds and 5 approved themes (A, B, D, G, H)', () {
      expect(WidgetKind.values.length, 8);
      expect(WidgetThemeId.values.map((e) => e.code).toList(), ['A', 'B', 'D', 'G', 'H']);
    });

    test('WidgetProfile resolves fixed and auto light/dark themes', () {
      const fixed = WidgetProfile(
        id: 'p1',
        name: 'Anh đào',
        kind: WidgetKind.love,
        themeMode: WidgetThemeMode.fixed,
        theme: WidgetThemeId.sakura,
      );
      expect(fixed.resolveTheme(isDark: false), WidgetThemeId.sakura);
      expect(fixed.resolveTheme(isDark: true), WidgetThemeId.sakura);

      const auto = WidgetProfile(
        id: 'p2',
        name: 'Tự động',
        kind: WidgetKind.overview,
        themeMode: WidgetThemeMode.auto,
        lightTheme: WidgetThemeId.morning,
        darkTheme: WidgetThemeId.nightCat,
      );
      expect(auto.resolveTheme(isDark: false), WidgetThemeId.morning);
      expect(auto.resolveTheme(isDark: true), WidgetThemeId.nightCat);
    });

    test('WidgetProfile toJson/fromJson round-trip preserves fields', () {
      const original = WidgetProfile(
        id: 'jar_1',
        name: 'Hũ du lịch',
        kind: WidgetKind.jars,
        themeMode: WidgetThemeMode.fixed,
        theme: WidgetThemeId.midnight,
        hideMoney: true,
        privacyMode: true,
        jarId: 'j_123',
        quickAction: 'scan',
      );
      final restored = WidgetProfile.fromJson(original.toJson());
      expect(restored.id, original.id);
      expect(restored.name, original.name);
      expect(restored.kind, WidgetKind.jars);
      expect(restored.theme, WidgetThemeId.midnight);
      expect(restored.hideMoney, isTrue);
      expect(restored.privacyMode, isTrue);
      expect(restored.jarId, 'j_123');
      expect(restored.quickAction, 'scan');
    });
  });

  group('WidgetLaunchHandler whitelist', () {
    test('accepts whitelisted lhtmoney://app/* routes and rejects unknown', () {
      expect(WidgetLaunchHandler.parseAllowedRoute(Uri.parse('lhtmoney://app/home')), isNotNull);
      expect(WidgetLaunchHandler.parseAllowedRoute(Uri.parse('lhtmoney://app/tx/add?type=expense')), isNotNull);
      expect(WidgetLaunchHandler.parseAllowedRoute(Uri.parse('lhtmoney://app/tx/scan')), isNotNull);
      expect(WidgetLaunchHandler.parseAllowedRoute(Uri.parse('lhtmoney://app/jars/deposit?id=abc')), isNotNull);
      expect(WidgetLaunchHandler.parseAllowedRoute(Uri.parse('lhtmoney://app/schedule/open')), isNotNull);
      expect(WidgetLaunchHandler.parseAllowedRoute(Uri.parse('lhtmoney://app/unknown/evil')), isNull);
      expect(WidgetLaunchHandler.parseAllowedRoute(Uri.parse('https://evil.example/tx/add')), isNull);
    });
  });

  group('WidgetRuntimeCache', () {
    test('stores and resets cached weatherLabel', () {
      WidgetRuntimeCache.weatherLabel = 'Hà Nội';
      expect(WidgetRuntimeCache.weatherLabel, 'Hà Nội');
      WidgetRuntimeCache.weatherLabel = null;
      WidgetRuntimeCache.weather = null;
      WidgetRuntimeCache.streak = null;
      expect(WidgetRuntimeCache.weather, isNull);
      expect(WidgetRuntimeCache.weatherLabel, isNull);
      expect(WidgetRuntimeCache.streak, isNull);
    });
  });
}
