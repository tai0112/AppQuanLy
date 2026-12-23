// Khối "Địa điểm" (id `locations`) mặc định HIỆN từ 12/2026; lối tắt Tổng quan `spendmap` vẫn mặc định ẩn.
// Cấu hình báo cáo lưu trong meta máy theo chủ sở hữu ('report.config.<id>' hoặc 'report.config.guest').
// Không bao giờ ghi đè lựa chọn tắt chủ động; bố cục cũ không phân biệt được thì giữ nguyên (xem ReportConfig.chosen).
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:hive_ce/hive.dart';
import 'package:lht_money/data/local_store.dart';
import 'package:lht_money/data/report/report_config.dart';

void main() {
  late LocalStore store;

  setUp(() async {
    final dir = await Directory.systemTemp.createTemp('lht_report_loc_default');
    Hive.init(dir.path);
    store = LocalStore();
    await store.initForTest(filesDir: '${dir.path}/f');
  });
  tearDown(() => Hive.close());

  final allIds = [for (final b in ReportBlocks.all) b.id];

  test('người dùng mới (tài khoản và khách): khối Địa điểm hiện, lối tắt bản đồ vẫn ẩn', () {
    for (final owner in ['u1', '']) {
      final c = ReportConfigRepo(store, owner).load();
      expect(c.visible('locations'), isTrue, reason: 'owner "$owner"');
      expect(c.blocksOf(1).map((b) => b.id), contains('locations'));
      expect(c.visible('spendmap'), isFalse);
    }
  });

  test('bố cục đã lưu nhưng chỉ sắp xếp (không có danh sách ẩn) → dùng mặc định mới, Địa điểm hiện', () {
    final repo = ReportConfigRepo(store, 'u1');
    repo.save(ReportConfig({}).withLayout(order: allIds.reversed.toList()));
    final c = repo.load();
    expect(c.raw.containsKey('hidden'), isFalse);
    expect(c.visible('locations'), isTrue);
    expect(c.visible('spendmap'), isFalse);
  });

  test('bố cục lưu ở bản này, chỉ tắt khối khác → Địa điểm vẫn hiện (chưa từng chọn)', () {
    final repo = ReportConfigRepo(store, 'u1');
    repo.save(repo.load().withVisible('kpi', false));
    final c = repo.load();
    expect(c.visible('kpi'), isFalse);
    expect(c.visible('locations'), isTrue);
    expect(c.chosen, {'kpi'});
    expect(c.visible('spendmap'), isFalse);
  });

  test('bố cục cũ đã lưu, danh sách ẩn không có Địa điểm → hiện', () {
    store.setMeta(
      'report.config.u1',
      jsonEncode({
        'v': 1,
        'order': allIds,
        'hidden': ['sankey'],
      }),
    );
    final c = ReportConfigRepo(store, 'u1').load();
    expect(c.visible('locations'), isTrue);
    expect(c.visible('sankey'), isFalse);
  });

  test('chủ động tắt Địa điểm → giữ tắt qua lưu / đọc lại và khi đổi khối khác', () {
    final repo = ReportConfigRepo(store, 'u1');
    repo.save(repo.load().withVisible('locations', false));
    expect(repo.load().visible('locations'), isFalse);
    expect(repo.load().chosen, contains('locations'));
    repo.save(repo.load().withVisible('kpi', false));
    repo.save(repo.load().withVisible('kpi', true));
    expect(repo.load().visible('locations'), isFalse, reason: 'không bật lại khối người dùng đã tắt');
    // Bật lại cũng là lựa chọn chủ động
    repo.save(repo.load().withVisible('locations', true));
    expect(repo.load().visible('locations'), isTrue);
  });

  test('bố cục cũ có Địa điểm trong danh sách ẩn (không phân biệt được mặc định cũ hay chủ động tắt) → giữ nguyên', () {
    store.setMeta(
      'report.config.u1',
      jsonEncode({
        'v': 1,
        'order': allIds,
        'hidden': ['locations', 'kpi'],
      }),
    );
    final c = ReportConfigRepo(store, 'u1').load();
    expect(c.raw.containsKey('chosen'), isFalse);
    expect(c.visible('locations'), isFalse, reason: 'không ghi đè lựa chọn có thể là chủ động');
    expect(c.visible('kpi'), isFalse);
    // Người dùng tự bật trong Tuỳ chỉnh, hoặc bấm "Mặc định"
    expect(c.withVisible('locations', true).visible('locations'), isTrue);
    expect(c.resetLayout().visible('locations'), isTrue);
    expect(c.resetLayout().raw.containsKey('chosen'), isFalse);
  });

  test('mẫu bố cục là lựa chọn chủ động: "Cơ bản" ẩn Địa điểm, "Phân tích sâu" hiện', () {
    final basic = ReportConfig({}).withPreset(ReportBlocks.presets['Cơ bản']!);
    expect(basic.visible('locations'), isFalse);
    expect(basic.chosen, containsAll(['locations', 'spendmap']));
    final deep = ReportConfig({}).withPreset(ReportBlocks.presets['Phân tích sâu']!);
    expect(deep.visible('locations'), isTrue);
  });

  test('theo chủ sở hữu: tắt ở tài khoản u1 không ảnh hưởng khách và u2', () {
    final u1 = ReportConfigRepo(store, 'u1');
    u1.save(u1.load().withVisible('locations', false));
    expect(ReportConfigRepo(store, '').load().visible('locations'), isTrue);
    expect(ReportConfigRepo(store, 'u2').load().visible('locations'), isTrue);
    expect(ReportConfigRepo(store, 'u1').load().visible('locations'), isFalse);
  });
}
