// Đợt 2B / 2C: thẻ số dư, vàng trong tài sản ròng, giá vốn & lãi/lỗ vàng — đúng các ví dụ và bảng "Kiểm thử đối chiếu bắt buộc".
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:hive_ce/hive.dart';
import 'package:lht_money/data/balance_overview.dart';
import 'package:lht_money/data/debt_actions.dart';
import 'package:lht_money/data/gold_holdings.dart';
import 'package:lht_money/data/local_store.dart';
import 'package:lht_money/data/logic.dart';
import 'package:lht_money/data/market.dart';
import 'package:lht_money/data/models.dart';
import 'package:lht_money/data/net_worth.dart';
import 'package:lht_money/features/registry.dart';

void main() {
  late LocalStore store;
  final now = DateTime(2026, 12, 5, 10);

  setUp(() async {
    final dir = await Directory.systemTemp.createTemp('lht_gold');
    Hive.init(dir.path);
    store = LocalStore();
    await store.initForTest(filesDir: '${dir.path}/f');
    store.put(E.appSettings, {'baseCurrencyCode': 'VND', 'financeMonthStartDay': 1});
    store.put(E.currencies, {'code': 'VND', 'name': 'VND', 'symbol': '₫', 'decimals': 0, 'isBase': true});
    store.put(E.currencies, {'code': 'USD', 'name': 'USD', 'symbol': r'$', 'decimals': 2});
  });
  tearDown(() => Hive.close());

  String account(String name, double opening, {bool include = true}) =>
      store.put(E.accounts, {
            'name': name,
            'type': AccType.bank,
            'currencyCode': 'VND',
            'openingBalance': opening,
            'includeInTotal': include,
            'isArchived': false,
          })['id']
          as String;
  Finance fin() => Finance(store);
  NetWorthResult nw() => fin().netWorth;

  const cost16 = GoldCost(total: 16200000, quantity: 2, unit: 'chi', currency: 'VND');

  /// Bảng đối chiếu: TK 36.746.372, cho vay còn 5tr, đi vay còn 2tr, hũ 2tr — tất cả gắn cùng tài khoản đang tính.
  ({String acc, String lend}) baseline() {
    final a = account('BIDV', 41746372);
    final lend =
        DebtActions.saveDebt(store, kind: DebtKind.lend, person: 'Người A', amount: 5000000, currencyCode: 'VND', accountId: a, occurredAt: now)['id']
            as String;
    DebtActions.saveDebt(store, kind: DebtKind.borrow, person: 'Người B', amount: 2000000, currencyCode: 'VND', accountId: a, occurredAt: now);
    final j = store.put(E.savingsJars, {'name': 'Dự phòng', 'targetAmount': 10000000, 'currencyCode': 'VND'})['id'] as String;
    store.put(E.jarTransactions, {'jarId': j, 'accountId': a, 'amount': 2000000, 'occurredAt': now.toIso8601String()});
    return (acc: a, lend: lend);
  }

  /// 2 chỉ vàng sẵn có, định giá theo giá mua vào 90 triệu/lượng = 18 triệu.
  String gold({GoldCost? cost = cost16, bool include = true, String name = 'Nhẫn 2 chỉ'}) {
    final v = GoldMath.value(pricePerUnit: 90000000, priceUnit: 'luong', quantity: 2, qtyUnit: 'chi')!;
    return NetWorthActions.saveItem(
          store,
          kind: NwItemKind.asset,
          group: NwItemGroup.gold,
          name: name,
          currencyCode: 'VND',
          initialValue: v,
          includeInTotal: include,
          cost: cost,
          now: now,
        )['id']
        as String;
  }

  void revalue(String id, double pricePerLuong) {
    final v = GoldMath.value(pricePerUnit: pricePerLuong, priceUnit: 'luong', quantity: 2, qtyUnit: 'chi')!;
    NetWorthActions.addValuation(store, itemId: id, value: v.roundToDouble(), date: now, now: now);
  }

  void setGoldOption(bool include) => NetWorthOptions.of(store).copyWith(includeGoldInNetWorth: include).save(store);

  group('Bảng kiểm thử đối chiếu bắt buộc', () {
    test('41.746.372 → thu 1 triệu giữ nguyên → vàng 18tr 59.746.372 → 95tr/lượng 60.746.372', () {
      final b = baseline();
      expect(fin().totalBalance, 36746372);
      expect(nw().netWorth, 41746372);

      DebtActions.savePayment(store, debtId: b.lend, amount: 1000000, accountId: b.acc, occurredAt: now);
      expect(fin().totalBalance, 37746372);
      expect(nw().groupTotal(NwGroup.receivables), 4000000);
      expect(nw().netWorth, 41746372, reason: 'thu gốc vào tài khoản đang tính: ròng giữ nguyên');

      final g = gold();
      final o = BalanceOverview.of(fin());
      expect(o.gold.counted, 18000000);
      expect(nw().netWorth, 59746372);
      // Vàng đã nằm trong otherAssets: chỉ tách dòng, tổng không tăng lần hai
      expect(nw().groupTotal(NwGroup.otherAssets), 18000000);
      expect(o.gold.otherAssetsExGold, 0);
      expect(o.stepsTotal, o.netWorth);

      // Xem trước giá mới 95tr/lượng: chưa lưu → 18tr (huỷ = không ghi gì)
      final preview = GoldMath.value(pricePerUnit: 95000000, priceUnit: 'luong', quantity: 2, qtyUnit: 'chi')!;
      expect(preview, 19000000);
      expect(nw().netWorth, 59746372);
      revalue(g, 95000000);
      expect(nw().netWorth, 60746372, reason: 'xác nhận tăng đúng 1 triệu');
      expect(NetWorthItems(store).valuationsOf(g).length, 2, reason: 'xác nhận một lần → đúng một bản định giá mới');
    });

    test('ẩn dòng vàng giữ nguyên tổng; bỏ chọn tính vàng ở màn tài sản mới loại 19 triệu', () {
      baseline();
      final g = gold();
      revalue(g, 95000000);
      expect(nw().netWorth, 60746372);
      // Ẩn dòng vàng trên thẻ (trình bày)
      HomeLayout.of(store).copyWith(balanceCard: const BalanceCardOptions(gold: false)).save(store);
      expect(nw().netWorth, 60746372);
      // Bỏ chọn tính vào tổng ở màn tài sản
      NetWorthActions.setIncluded(store, g, false);
      expect(nw().netWorth, 41746372);
    });

    test('khoản chỉ theo dõi, tài khoản âm, hũ nạp ngoài, ngoại tệ thiếu tỷ giá, món nhập tay, tài khoản bị loại: các bước cộng đúng tài sản ròng', () {
      final a = account('BIDV', 20000000);
      account('Ví cũ', 3000000, include: false);
      store.put(E.accounts, {
        'name': 'Thẻ',
        'type': AccType.credit,
        'currencyCode': 'VND',
        'openingBalance': -1500000,
        'includeInTotal': true,
        'isArchived': false,
      });
      DebtActions.saveDebt(store, kind: DebtKind.lend, person: 'Chỉ theo dõi', amount: 4000000, currencyCode: 'VND', occurredAt: now);
      DebtActions.saveDebt(store, kind: DebtKind.lend, person: 'Gắn TK', amount: 1000000, currencyCode: 'VND', accountId: a, occurredAt: now);
      final j = store.put(E.savingsJars, {'name': 'Hũ', 'targetAmount': 10000000, 'currencyCode': 'VND'})['id'] as String;
      store.put(E.jarTransactions, {'jarId': j, 'amount': 700000, 'occurredAt': now.toIso8601String()});
      NetWorthActions.saveItem(store, kind: NwItemKind.asset, group: 2, name: 'Xe', currencyCode: 'VND', initialValue: 30000000, now: now);
      NetWorthActions.saveItem(store, kind: NwItemKind.asset, group: 4, name: 'Quỹ USD', currencyCode: 'USD', initialValue: 100, now: now);
      NetWorthActions.saveItem(store, kind: NwItemKind.liability, group: 11, name: 'Trả góp', currencyCode: 'VND', initialValue: 2000000, now: now);
      gold();

      final o = BalanceOverview.of(fin());
      final r = o.result;
      expect(r.isComplete, isFalse, reason: 'thiếu tỷ giá USD không bị quy 1:1');
      expect(r.missingRateCurrencies, ['USD']);
      expect(o.stepsTotal, r.netWorth, reason: 'không trùng, không mất dòng');
      expect(o.lend.total, 5000000);
      expect(o.lend.trackOnly, 4000000);
      expect(o.lend.linked, 1000000);
      expect(o.lend.counted, 5000000);
      expect(r.excluded.map((e) => e.name), contains('Ví cũ'));
      // Tài khoản âm nằm trong phần tài khoản (không trừ lần hai)
      expect(o.steps.where((s) => s.label.contains('âm')), isEmpty);
      expect(o.gold.otherAssetsExGold, 30000000, reason: 'Tài sản khác ngoài vàng (USD thiếu tỷ giá không tính)');
    });
  });

  group('Công tắc "Tính vàng vào tài sản ròng"', () {
    test('cấu hình cũ (không có khoá) → mặc định bật, không đổi tổng', () {
      store.put(E.appSettings, {
        ...store.all(E.appSettings).first,
        'menuLayoutJson': jsonEncode({
          'netWorth': {'excludedDebts': <String>[]},
          'home': {
            'order': ['balance'],
            'hidden': <String>[],
          },
        }),
      });
      expect(NetWorthOptions.of(store).includeGoldInNetWorth, isTrue);
      expect(HomeLayout.of(store).balanceCard, BalanceCardOptions.defaults);
      baseline();
      gold();
      expect(nw().netWorth, 59746372);
    });

    test('tắt → 41.746.372; định giá lại 19tr khi tắt vẫn 41.746.372; bật lại 60.746.372; lô bỏ chọn riêng vẫn bị loại', () {
      baseline();
      final g = gold();
      setGoldOption(false);
      expect(nw().netWorth, 41746372);
      expect(nw().excluded.where((e) => e.kind == NwExcludedKind.gold).single.sourceId, g);
      revalue(g, 95000000);
      expect(nw().netWorth, 41746372, reason: 'đổi giá khi tắt chỉ ảnh hưởng phần theo dõi vàng');
      final tracked = GoldHoldings.of(fin());
      expect(tracked.counted, 0);
      expect(tracked.tracked, 19000000);
      // Thêm lô mới khi đang tắt → cũng bị loại
      final lot2 = gold(
        name: 'Lô mới',
        cost: const GoldCost(total: 9000000, quantity: 1, unit: 'chi', currency: 'VND'),
      );
      expect(nw().netWorth, 41746372);
      NetWorthActions.setIncluded(store, lot2, false);
      setGoldOption(true);
      expect(nw().netWorth, 60746372, reason: 'bật lại: tôn trọng includeInTotal từng món');
      expect(nw().excluded.where((e) => e.sourceId == lot2).single.kind, NwExcludedKind.item);
      expect(NetWorthItems(store).item(g)!.cost!.total, 16200000, reason: 'đổi chế độ không sửa vốn');
    });

    test('bốn tổ hợp hiện/ẩn × tính/không tính', () {
      baseline();
      gold();
      for (final show in [true, false]) {
        for (final include in [true, false]) {
          HomeLayout.of(store).copyWith(balanceCard: BalanceCardOptions(gold: show)).save(store);
          setGoldOption(include);
          final o = BalanceOverview.of(fin());
          expect(o.netWorth, include ? 59746372 : 41746372, reason: 'show=$show include=$include');
          expect(o.gold.counted, include ? 18000000 : 0);
          expect(o.gold.tracked, include ? 0 : 18000000, reason: 'không tính nhưng vẫn theo dõi riêng');
          expect(o.stepsTotal, o.netWorth);
          expect(HomeLayout.of(store).balanceCard.gold, show);
          expect(NetWorthOptions.of(store).includeGoldInNetWorth, include, reason: 'hai tuỳ chọn độc lập');
        }
      }
    });

    test('copyWith / cacheKey / giữ khoá lạ khi lưu', () {
      store.put(E.appSettings, {
        ...store.all(E.appSettings).first,
        'menuLayoutJson': jsonEncode({
          'netWorth': {'futureKey': 1},
        }),
      });
      const a = NetWorthOptions();
      final b = a.copyWith(includeGoldInNetWorth: false);
      expect(a.cacheKey == b.cacheKey, isFalse);
      expect(b.copyWith(excludedDebts: {'x'}).includeGoldInNetWorth, isFalse);
      b.save(store);
      final raw = (jsonDecode(store.all(E.appSettings).first['menuLayoutJson'] as String) as Map)['netWorth'] as Map;
      expect(raw['futureKey'], 1);
      expect(raw['includeGold'], false);
    });
  });

  group('Giá vốn & lãi/lỗ vàng', () {
    test('2 chỉ × 8 triệu/chỉ + 200.000 phí = nhập tổng 16.200.000', () {
      expect(GoldCost.totalFromUnit(unitPrice: 8000000, priceUnit: 'chi', quantity: 2, qtyUnit: 'chi', fee: 200000), 16200000);
      expect(GoldCost.totalFromUnit(unitPrice: 80000000, priceUnit: 'luong', quantity: 2, qtyUnit: 'chi', fee: 200000), 16200000);
      expect(GoldCost.totalFromUnit(unitPrice: 8000000, priceUnit: 'chi', quantity: 7.5, qtyUnit: 'g', fee: 200000), 16200000);
    });

    test('bỏ trống, 0 hoặc âm bị chặn khi tạo vàng mới; tài sản khác không bắt nhập vốn', () {
      expect(GoldCost.validate(total: null, quantity: 2, unit: 'chi'), isNotNull);
      expect(GoldCost.validate(total: 0, quantity: 2, unit: 'chi'), isNotNull);
      expect(GoldCost.validate(total: -1, quantity: 2, unit: 'chi'), isNotNull);
      expect(GoldCost.validate(total: 16200000, quantity: 0, unit: 'chi'), isNotNull);
      expect(GoldCost.validate(total: 16200000, quantity: 2, unit: null), isNotNull);
      expect(GoldCost.validate(total: 16200000, quantity: 2, unit: 'chi'), isNull);
      expect(
        () => NetWorthActions.saveItem(
          store,
          kind: NwItemKind.asset,
          group: NwItemGroup.gold,
          name: 'Vàng',
          currencyCode: 'VND',
          initialValue: 1,
          now: now,
          requireGoldCost: true,
        ),
        throwsArgumentError,
      );
      expect(
        NetWorthActions.saveItem(store, kind: NwItemKind.asset, group: 2, name: 'Xe', currencyCode: 'VND', initialValue: 1, now: now)['costTotal'],
        isNull,
      );
    });

    test('18tr → Lãi 1.800.000 (+11,11%); 19tr → Lãi 2.800.000 (+17,28%), biến động kỳ này +1tr; vốn giữ nguyên', () {
      final g = gold();
      var lot = GoldHoldings.of(fin()).lots.single;
      expect(lot.pnl!.amount, 1800000);
      expect(goldPercentText(lot.pnl!.percent), '+11,11%');
      expect(lot.pnl!.label, 'Lãi');
      revalue(g, 95000000);
      lot = GoldHoldings.of(fin()).lots.single;
      expect(lot.pnl!.amount, 2800000);
      expect(goldPercentText(lot.pnl!.percent), '+17,28%');
      expect(lot.change, 1000000);
      expect(lot.item.cost!.total, 16200000);
    });

    test('15tr → Lỗ −1.200.000 (−7,41%); định giá độc lập 16.200.000 → Hòa vốn', () {
      final g = gold();
      NetWorthActions.addValuation(store, itemId: g, value: 15000000, date: now, now: now);
      var p = GoldHoldings.of(fin()).lots.single.pnl!;
      expect((p.amount, p.label, goldPercentText(p.percent)), (-1200000, 'Lỗ', '−7,41%'));
      NetWorthActions.addValuation(store, itemId: g, value: 16200000, date: now, now: now);
      p = GoldHoldings.of(fin()).lots.single.pnl!;
      expect((p.amount, p.label, goldPercentText(p.percent)), (0, 'Hòa vốn', '0,00%'));
    });

    test('chỉ có giá vốn → tạm tính theo giá mua, chưa có lãi/lỗ; tính vào ròng đúng một lần', () {
      account('BIDV', 1000000);
      final id =
          NetWorthActions.saveItem(store, kind: NwItemKind.asset, group: NwItemGroup.gold, name: 'Lô mới', currencyCode: 'VND', cost: cost16, now: now)['id']
              as String;
      expect(NetWorthItems(store).valuationsOf(id), isEmpty, reason: 'không tạo định giá giả');
      final lot = GoldHoldings.of(fin()).lots.single;
      expect(lot.provisional, isTrue);
      expect(lot.pnl, isNull);
      expect(lot.value, 16200000);
      expect(nw().netWorth, 17200000);
    });

    test('vàng cũ thiếu vốn (app cũ) → "Chưa có giá mua", sửa được không bắt vốn, bổ sung vốn riêng không đổi định giá', () {
      final id =
          store.put(E.netWorthItems, {'kind': 1, 'group': 1, 'name': 'Vàng cũ', 'currencyCode': 'VND', 'initialValue': 18000000, 'includeInTotal': true})['id']
              as String;
      NetWorthActions.addValuation(store, itemId: id, value: 18000000, date: now, now: now);
      expect(NetWorthItems(store).item(id)!.cost, isNull);
      expect(GoldHoldings.of(fin()).lots.single.pnl, isNull);
      NetWorthActions.saveItem(store, id: id, kind: 1, group: 1, name: 'Vàng cũ (sửa)', currencyCode: 'VND', initialValue: 18000000, now: now);
      NetWorthActions.setGoldCost(store, id, cost16, now: now);
      final lot = GoldHoldings.of(fin()).lots.single;
      expect(lot.pnl!.amount, 1800000);
      expect(NetWorthItems(store).valuationsOf(id).length, 1, reason: 'bổ sung vốn không đụng lịch sử định giá');
    });

    test('hai lô khác giá: % gộp = tổng lãi/lỗ ÷ tổng vốn đủ điều kiện, ghi x/y lô', () {
      final a = gold(); // 16,2tr → 18tr
      gold(
        name: 'Lô 2',
        cost: const GoldCost(total: 17000000, quantity: 2, unit: 'chi', currency: 'VND'),
      ); // 17tr → 18tr
      store.put(E.netWorthItems, {'kind': 1, 'group': 1, 'name': 'Chưa vốn', 'currencyCode': 'VND', 'initialValue': 5000000, 'includeInTotal': true});
      revalue(a, 90000000);
      final h = GoldHoldings.of(fin());
      final s = GoldHoldings.summarize(fin(), h.lots, 'VND');
      expect((s.eligible, s.total), (2, 3));
      expect(s.pnl!.amount, 2800000);
      expect(goldPercentText(s.pnl!.percent), '+8,43%', reason: '2,8tr / 33,2tr; trung bình % sẽ là 8,50% — sai');
    });

    test('đổi đơn vị khối lượng hiển thị không đổi vốn; app cũ gửi thiếu khoá không xoá vốn trên máy', () {
      final g = gold();
      final raw = Map<String, dynamic>.from(store.get(E.netWorthItems, g)!)..removeWhere((k, _) => k.startsWith('cost'));
      // Bản ghi từ app cũ đè lên (giả lập máy chủ giữ vốn → pull trả lại đủ khoá)
      store.put(E.netWorthItems, {...raw, ...cost16.toMap()});
      expect(NetWorthItems(store).item(g)!.cost!.total, 16200000);
      expect(GoldMath.value(pricePerUnit: 90000000, priceUnit: 'luong', quantity: 7.5, qtyUnit: 'g'), 18000000);
    });
  });

  group('Tuỳ chọn thẻ số dư', () {
    test('đọc cấu hình cũ, đặt lại mặc định, khoá lạ trong home được giữ', () {
      expect(BalanceCardOptions.fromJson(null), BalanceCardOptions.defaults);
      expect(BalanceCardOptions.fromJson({'hero': 'xyz', 'lend': 'x'}), BalanceCardOptions.defaults);
      final o = BalanceCardOptions.fromJson({'hero': 'net', 'lend': false, 'openExplain': true});
      expect((o.hero, o.lend, o.openExplain, o.owe), ('net', false, true, true));
      store.put(E.appSettings, {
        ...store.all(E.appSettings).first,
        'menuLayoutJson': jsonEncode({
          'home': {'futureKey': 'x'},
        }),
      });
      HomeLayout.of(store).copyWith(balanceCard: o).save(store);
      final home = (jsonDecode(store.all(E.appSettings).first['menuLayoutJson'] as String) as Map)['home'] as Map;
      expect(home['futureKey'], 'x');
      expect(HomeLayout.of(store).balanceCard, o);
    });
  });
}
