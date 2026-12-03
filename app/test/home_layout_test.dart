import 'package:flutter_test/flutter_test.dart';
import '../lib/features/registry.dart';

void main() {
  test('defaults keep optional finance blocks hidden', () {
    final layout = HomeLayout.defaults();
    expect(layout.compact, isTrue);
    expect(layout.recentCount, 6);
    expect(layout.hidden, containsAll(['chart', 'jars']));
    expect(layout.order.toSet(), HomeLayout.labels.keys.toSet());
  });
  test('old layouts normalize duplicates and unknown IDs', () {
    final layout = HomeLayout.fromJson({'order': ['recent', 'recent', 'unknown'], 'hidden': ['love'], 'recentCount': 6.0});
    expect(layout.order.first, 'recent');
    expect(layout.order.length, HomeLayout.labels.length);
    expect(layout.hidden, containsAll(['love', 'chart', 'jars']));
    expect(layout.recentCount, 6);
  });
  test('round trip preserves preferences', () {
    final layout = HomeLayout(order: HomeLayout.labels.keys.toList().reversed.toList(), hidden: {'love'}, compact: false, detailed: true, hideMoney: true, recentCount: 10);
    expect(HomeLayout.fromJson(layout.toJson()).toJson(), layout.toJson());
  });
  test('invalid configuration falls back to defaults', () {
    expect(HomeLayout.fromJson('invalid').toJson(), HomeLayout.defaults().toJson());
  });
}
