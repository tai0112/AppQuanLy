import 'package:flutter_test/flutter_test.dart';

import '../lib/features/registry.dart';

void main() {
  test('defaults show chart and hide savings jars', () {
    final layout = HomeLayout.defaults();
    expect(layout.compact, isTrue);
    expect(layout.recentCount, 6);
    // Biểu đồ thu chi hiện mặc định; các khối thêm sau (Công nợ, Tỷ giá, Tài sản ròng) mặc định ẩn để không đổi bố cục
    expect(layout.hidden, {'jars', 'debts', 'rental', 'rates', 'networth', 'important', 'weather', 'alert', 'spendtoday', 'upcoming'});
    expect(layout.hidden, isNot(contains('chart')));
    expect(layout.order.toSet(), HomeLayout.labels.keys.toSet());
  });
  test('old layouts normalize duplicates and unknown IDs', () {
    final layout = HomeLayout.fromJson({
      'order': ['recent', 'recent', 'unknown'],
      'hidden': ['love'],
      'recentCount': 6.0,
    });
    expect(layout.order.first, 'recent');
    expect(layout.order.length, HomeLayout.labels.length);
    expect(layout.hidden, containsAll(['love', 'jars']));
    expect(layout.hidden, isNot(contains('chart')));
    expect(layout.recentCount, 6);
  });
  test('explicitly hidden chart stays hidden', () {
    final layout = HomeLayout.fromJson({
      'order': HomeLayout.labels.keys.toList(),
      'hidden': ['chart'],
    });
    expect(layout.hidden, contains('chart'));
  });
  test('round trip preserves preferences', () {
    final layout = HomeLayout(
      order: HomeLayout.labels.keys.toList().reversed.toList(),
      hidden: {'love'},
      compact: false,
      detailed: true,
      hideMoney: true,
      recentCount: 10,
    );
    expect(HomeLayout.fromJson(layout.toJson()).toJson(), layout.toJson());
  });
  test('invalid configuration falls back to defaults', () {
    expect(HomeLayout.fromJson('invalid').toJson(), HomeLayout.defaults().toJson());
  });
}
