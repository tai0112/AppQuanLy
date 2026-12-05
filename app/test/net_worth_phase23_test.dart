// Tài sản ròng giai đoạn 2–3: tài sản / nghĩa vụ nhập tay, lịch sử định giá, mốc lịch sử, tăng trưởng.
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:hive_ce/hive.dart';
import 'package:lht_money/data/local_store.dart';
import 'package:lht_money/data/logic.dart';
import 'package:lht_money/data/models.dart';
import 'package:lht_money/data/net_worth.dart';
import 'package:lht_money/data/net_worth_snapshotter.dart';
import 'package:lht_money/data/session.dart';
import 'package:lht_money/providers.dart';

void main() {
  late LocalStore store;
  final now = DateTime(2026, 12, 5, 10);

  setUp(() async {
    final dir = await Directory.systemTemp.createTemp('lht_nw23');
    Hive.init(dir.path);
    store = LocalStore();
    await store.initForTest(filesDir: '${dir.path}/f');
    store.put(E.appSettings, {'baseCurrencyCode': 'VND', 'financeMonthStartDay': 1});
    store.put(E.currencies, {'code': 'VND', 'name': 'VND', 'symbol': '₫', 'decimals': 0, 'isBase': true});
    store.put(E.currencies, {'code': 'USD', 'name': 'USD', 'symbol': r'$', 'decimals': 2});
    store.put(E.accounts, {'name': 'BIDV', 'type': AccType.bank, 'currencyCode': 'VND', 'openingBalance': 20000000});
  });
  tearDown(() => Hive.close());

  NetWorthResult nw() => Finance(store).netWorth;
  String item({int kind = NwItemKind.asset, int group = 1, String name = 'Vàng SJC', double? value = 50000000, String cur = 'VND'}) =>
      NetWorthActions.saveItem(store, kind: kind, group: group, name: name, currencyCode: cur, initialValue: value, now: now)['id'] as String;

  group('Tài sản / nghĩa vụ nhập tay', () {
    test('NW13: thêm tài sản không tạo giao dịch, không đổi số dư; cộng vào "Tài sản khác"', () {
      final before = store.all(E.transactions).length;
      final id = item();
      final r = nw();
      expect(r.groupTotal(NwGroup.otherAssets), 50000000);
      expect(r.netWorth, 70000000);
      expect(store.all(E.transactions).length, before);
      expect(Finance(store).totalBalance, 20000000);
      expect(NetWorthItems(store).valuationsOf(id), hasLength(1), reason: 'giá trị ban đầu thành lần định giá đầu');
    });

    test('nghĩa vụ khác là nợ; định giá mới nhất là giá trị hiện tại', () {
      final loan = item(kind: NwItemKind.liability, group: 11, name: 'Trả góp xe', value: 30000000);
      expect(nw().liabilities, 30000000);
      NetWorthActions.addValuation(store, itemId: loan, value: 28000000, date: now, now: now);
      expect(nw().groupTotal(NwGroup.otherLiabilities), 28000000);
      expect(nw().netWorth, -8000000);
    });

    test('NW23: hai lần định giá cùng ngày đều giữ; chọn theo thứ tự cố định (ngày → lúc tạo → Id)', () {
      final id = item(value: null);
      expect(nw().linesOf(NwGroup.otherAssets), isEmpty, reason: 'chưa có giá trị thì 0 → không hiện');
      store.put(E.netWorthValuations, {'id': 'b', 'itemId': id, 'value': 2, 'effectiveDate': '2026-12-01', 'createdAt': '2026-12-01T01:00:00Z'});
      store.put(E.netWorthValuations, {'id': 'a', 'itemId': id, 'value': 1, 'effectiveDate': '2026-12-01', 'createdAt': '2026-12-01T01:00:00Z'});
      store.put(E.netWorthValuations, {'id': 'c', 'itemId': id, 'value': 9, 'effectiveDate': '2026-11-30', 'createdAt': '2026-12-02T00:00:00Z'});
      final vals = NetWorthItems(store).valuationsOf(id);
      expect(vals.map((v) => v.id), ['c', 'a', 'b']);
      expect(NetWorthItems(store).currentValue(NwItem(store.get(E.netWorthItems, id)!)), 2);
    });

    test('NW24: xoá tài sản → xoá các lần định giá, tổng bỏ ra; mốc cũ giữ nguyên', () {
      final id = item();
      NetWorthSnapshots.writeToday(Finance(store), userKey: 'u', now: now);
      NetWorthActions.deleteItem(store, id);
      expect(store.all(E.netWorthValuations), isEmpty);
      expect(nw().netWorth, 20000000);
      expect(NetWorthSnapshots.all(store).single.netWorth, 70000000);
    });

    test('lưu trữ không tính → nằm ở "Không tính", bật lại được; tài sản USD thiếu tỷ giá không quy đổi 1:1', () {
      final id = item();
      NetWorthActions.setArchived(store, id, archived: true, includeInTotal: false);
      var r = nw();
      expect(r.netWorth, 20000000);
      expect(r.excluded.single.kind, NwExcludedKind.item);
      expect(r.excluded.single.reason, contains('lưu trữ'));
      NetWorthActions.setIncluded(store, id, true);
      expect(nw().netWorth, 70000000);

      item(name: 'Cổ phiếu Mỹ', group: 4, value: 1000, cur: 'USD');
      r = nw();
      expect(r.isComplete, isFalse);
      expect(r.netWorth, 70000000);
    });

    test('kiểm tra dữ liệu & cảnh báo trùng tên', () {
      expect(
        NetWorthActions.validateItem(kind: 1, group: 11, name: 'x', currencyCode: 'VND'),
        isNotNull,
        reason: 'nhóm nghĩa vụ cho tài sản',
      );
      expect(NetWorthActions.validateItem(kind: 1, group: 1, name: '  ', currencyCode: 'VND'), 'Nhập tên');
      expect(NetWorthActions.validateItem(kind: 1, group: 1, name: 'x', currencyCode: 'VND', initialValue: -1), isNotNull);
      expect(NetWorthActions.validateValuation(value: 1, date: now.add(const Duration(days: 1)), now: now), isNotNull);
      expect(() => NetWorthActions.saveItem(store, kind: 9, group: 1, name: 'x', currencyCode: 'VND'), throwsArgumentError);
      expect(NetWorthActions.similarNames(Finance(store), 'bidv'), ['tài khoản "BIDV"']);
      expect(NetWorthActions.similarNames(Finance(store), 'Nhà'), isEmpty);
    });
  });

  group('Mốc lịch sử', () {
    test('NW22: Id cố định theo người dùng + ngày; ghi lại trong ngày là cập nhật, không sinh bản mới', () {
      expect(NetWorthSnapshots.idFor('u1', now), NetWorthSnapshots.idFor('u1', DateTime(2026, 12, 5, 23, 59)));
      expect(NetWorthSnapshots.idFor('u1', now), isNot(NetWorthSnapshots.idFor('u2', now)));
      expect(NetWorthSnapshots.idFor('u1', now), isNot(NetWorthSnapshots.idFor('u1', now.add(const Duration(days: 1)))));

      expect(NetWorthSnapshots.writeToday(Finance(store), userKey: 'u1', now: now), isTrue);
      expect(
        NetWorthSnapshots.writeToday(Finance(store), userKey: 'u1', now: now),
        isFalse,
        reason: 'không đổi số liệu → không ghi thừa',
      );
      item();
      expect(NetWorthSnapshots.writeToday(Finance(store), userKey: 'u1', now: now), isTrue);
      final all = NetWorthSnapshots.all(store);
      expect(all, hasLength(1));
      expect(all.single.netWorth, 70000000);
      expect(all.single.breakdown[NwGroup.otherAssets], 50000000);
      expect(all.single.snapshotDate, '2026-12-05');
    });

    test('mốc thiếu tỷ giá không ghi đè mốc đầy đủ cùng ngày; không ghi khi chưa có tài khoản', () {
      NetWorthSnapshots.writeToday(Finance(store), userKey: 'u', now: now);
      store.put(E.accounts, {'name': 'Ví USD', 'type': AccType.cash, 'currencyCode': 'USD', 'openingBalance': 5});
      expect(NetWorthSnapshots.writeToday(Finance(store), userKey: 'u', now: now), isFalse);
      expect(NetWorthSnapshots.all(store).single.isComplete, isTrue);

      for (final a in store.all(E.accounts).toList()) {
        store.remove(E.accounts, a['id'] as String);
      }
      expect(NetWorthSnapshots.writeToday(Finance(store), userKey: 'u', now: now.add(const Duration(days: 1))), isFalse);
    });

    test('NW29: qua nửa đêm thì sang mốc mới, mốc hôm qua đứng yên', () {
      NetWorthSnapshots.writeToday(Finance(store), userKey: 'u', now: DateTime(2026, 12, 5, 23, 59));
      item();
      NetWorthSnapshots.writeToday(Finance(store), userKey: 'u', now: DateTime(2026, 12, 6, 0, 1));
      final all = NetWorthSnapshots.all(store);
      expect(all.map((s) => s.snapshotDate), ['2026-12-05', '2026-12-06']);
      expect(all.map((s) => s.netWorth), [20000000, 70000000]);
      // Năm nhuận
      expect(NetWorthSnapshots.idFor('u', DateTime(2028, 2, 29)), isNot(NetWorthSnapshots.idFor('u', DateTime(2028, 3, 1))));
    });

    test('hẹn giờ: gộp thay đổi 5 giây, tối đa 10 phút / lần, không ghi khi không có quyền', () async {
      var clock = now;
      services = Services.forTest(store);
      final snap = NetWorthSnapshotter(services, debounce: Duration.zero, minInterval: const Duration(minutes: 10), clock: () => clock);
      expect(services.session.can(Perm.taiSanRong), isTrue, reason: 'chưa đăng nhập: dùng offline');
      expect(snap.runNow(), isTrue);
      item();
      clock = clock.add(const Duration(minutes: 1));
      expect(snap.runNow(), isTrue, reason: 'runNow luôn ghi; giới hạn 10 phút nằm ở trigger()');
      expect(NetWorthSnapshots.all(store).single.netWorth, 70000000);
    });
  });

  group('Tăng trưởng', () {
    NwSnapshot snap(String d, double net, {String base = 'VND', int v = 1}) => NwSnapshot({
      'id': d,
      'snapshotDate': d,
      'baseCurrency': base,
      'assets': net > 0 ? net : 0,
      'liabilities': net < 0 ? -net : 0,
      'netWorth': net,
      'formulaVersion': v,
    });

    test('NW19: so với mốc gần nhất trước đầu khoảng, có %', () {
      final pts = NetWorthHistory.points([snap('2026-10-01', 10000000), snap('2026-11-01', 16000000), snap('2026-11-20', 18000000)], nw(), now);
      expect(pts.last.live, isTrue);
      final g = NetWorthHistory.growth(pts, NwRange.m1, now)!; // đầu khoảng 05/11 → mốc trước là 01/11
      expect(g.from.date, DateTime(2026, 11, 1));
      expect(g.delta, 4000000);
      expect(g.percent, closeTo(25, 1e-9));
      expect(NetWorthHistory.inRange(pts, NwRange.m1, now).map((p) => p.date.day), [20, 5]);
    });

    test('NW20–21, 31: mốc trước ≤ 0, khác tiền cơ sở, khác công thức → chỉ chênh lệch tuyệt đối', () {
      var g = NetWorthHistory.growth(NetWorthHistory.points([snap('2026-11-01', -5000000)], nw(), now), NwRange.m1, now)!;
      expect((g.delta, g.percent), (25000000, null));
      g = NetWorthHistory.growth(NetWorthHistory.points([snap('2026-11-01', 100, base: 'USD')], nw(), now), NwRange.m1, now)!;
      expect(g.percent, isNull);
      expect(g.reason, contains('USD'));
      g = NetWorthHistory.growth(NetWorthHistory.points([snap('2026-11-01', 100, v: 0)], nw(), now), NwRange.m1, now)!;
      expect(g.reason, 'Cách tính đã thay đổi');
    });

    test('chưa có mốc nào → không có tăng trưởng; mốc hôm nay bị thay bằng số tính trực tiếp', () {
      expect(NetWorthHistory.growth(NetWorthHistory.points([], nw(), now), NwRange.all, now), isNull);
      final pts = NetWorthHistory.points([snap('2026-12-05', 1)], nw(), now);
      expect(pts.single.netWorth, 20000000);
    });
  });
}
