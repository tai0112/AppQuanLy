// Widget V3 — mục 0: hàng thao tác nhanh + số tiền dùng chung cho 8 loại, cấu hình theo profile × cỡ, số dư độc lập.
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:hive_ce/hive.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'package:lht_money/data/background.dart';
import 'package:lht_money/data/local_store.dart';
import 'package:lht_money/data/logic.dart';
import 'package:lht_money/data/models.dart';
import 'package:lht_money/data/widget_actions.dart';
import 'package:lht_money/data/widget_config.dart';
import 'package:lht_money/data/widget_layout.dart';
import 'package:lht_money/providers.dart';

void main() {
  late LocalStore store;
  late Services s;
  late Directory dir;
  final sample = WidgetData.sample();

  setUpAll(() => initializeDateFormatting('vi'));

  setUp(() async {
    dir = await Directory.systemTemp.createTemp('lht_widget_v3');
    Hive.init(dir.path);
    store = LocalStore();
    await store.initForTest(filesDir: '${dir.path}/f');
    s = Services.forTest(store);
    store.put(E.appSettings, {'baseCurrencyCode': 'VND', 'financeMonthStartDay': 1});
    store.put(E.currencies, {'code': 'VND', 'name': 'VND', 'symbol': '₫', 'decimals': 0, 'isBase': true});
  });
  tearDown(() async {
    await Hive.close();
    await dir.delete(recursive: true);
  });

  /// Lưu → đọc lại từ kho (mô phỏng đóng / mở lại app).
  WidgetProfile saveReload(WidgetProfile p) {
    WidgetConfigStore.save(store, [p]);
    return WidgetConfigStore.load(store).single;
  }

  List<String> ids(ResolvedWidgetLayout l) => [for (final b in l.buttons) b.actionId];
  List<String> money(ResolvedWidgetLayout l) => [for (final c in l.cards) c.slot.id];

  group('Nâng cấp cấu hình cũ', () {
    test('profile cũ thiếu `sizes` giữ nguyên hiển thị và đích cũ ở cả 8 loại; chỉ xem không ghi thêm khoá', () {
      for (final k in WidgetKind.values) {
        final old = {'id': 'p-${k.id}', 'name': k.title, 'kind': k.id, 'theme': 'midnight', 'quickAction': 'scan'};
        final p = WidgetProfile.fromJson(old);
        expect(p.sizes, isEmpty, reason: k.id);
        expect(p.toJson().containsKey('sizes'), isFalse, reason: 'chỉ mở xem không ghi đè ${k.id}');
        for (final size in WidgetSize.values) {
          final l = resolveWidgetLayout(p, size, data: sample);
          // Cấu hình cũ: không có hàng nút ghép, không có dòng số dư mới (trừ Tài chính vốn có số dư)
          if (k != WidgetKind.quickActions) expect(l.buttons, isEmpty, reason: '${k.id}/${size.id}');
          if (k != WidgetKind.finance) expect(l.balance, isNull, reason: '${k.id}/${size.id}');
        }
      }
      final ov = WidgetProfile.fromJson({'id': 'o', 'kind': 'overview'});
      expect(money(resolveWidgetLayout(ov, WidgetSize.medium, data: sample)), ['expense', 'income']);
      expect(money(resolveWidgetLayout(ov, WidgetSize.small, data: sample)), ['expense']);
      final qa = WidgetProfile.fromJson({'id': 'q', 'kind': 'quickActions', 'quickAction': 'event'});
      expect(ids(resolveWidgetLayout(qa, WidgetSize.medium, data: sample)), WidgetActions.legacyQuickIds);
      expect(resolveWidgetLayout(qa, WidgetSize.small, data: sample).background.actionId, 'event');
    });

    test('profile cũ chỉ có số dư → showBalance=true, showMoneyBlock=false (cấp profile và cấp cỡ)', () {
      final flat = WidgetProfile.fromJson({'id': 'b', 'kind': 'weather', 'moneyMetric': 'balance'});
      for (final size in [WidgetSize.medium, WidgetSize.large]) {
        final c = flat.sizeConfig(size);
        expect(c.showBalance, isTrue);
        expect(c.showMoneyBlock, isFalse);
        expect(c.moneyMetric, MoneyMetric.both);
      }
      expect(flat.sizeConfig(WidgetSize.small).moneyMetric, MoneyMetric.balance);
      expect(flat.sizeConfig(WidgetSize.small).showMoneyBlock, isTrue);

      final nested = WidgetProfile.fromJson({
        'id': 'n',
        'kind': 'overview',
        'sizes': {
          'medium': {'moneyMetric': 'balance'},
          'large': {'moneyMetric': 'balance', 'showBalance': false},
        },
      });
      expect(nested.sizeConfig(WidgetSize.medium).showBalance, isTrue);
      expect(nested.sizeConfig(WidgetSize.medium).showMoneyBlock, isFalse);
      // Người dùng đã tắt số dư rõ ràng → giữ lựa chọn
      expect(nested.sizeConfig(WidgetSize.large).showBalance, isFalse);
    });

    test('cấu hình mới mặc định tắt số dư, bật thu/chi + 4 nút Chi · Thu · Chụp · Thêm lịch', () {
      final p = WidgetProfile.fresh(id: 'new');
      for (final size in [WidgetSize.medium, WidgetSize.large]) {
        final c = p.sizeConfig(size);
        expect(c.showBalance, isFalse);
        expect(c.showMoneyBlock, isTrue);
        expect(c.showQuickActions, isTrue);
        expect(c.quickActionIds, ['expense', 'income', 'camera', 'event']);
      }
      expect(p.sizeConfig(WidgetSize.small).showBalance, isFalse);
    });

    test('ID lạ / trùng / đích sai bị lọc khi đọc; JSON hỏng → cấu hình mặc định', () {
      final p = WidgetProfile.fromJson({
        'id': 'x',
        'kind': 'overview',
        'sizes': {
          'medium': {
            'quickActionIds': ['camera', 'camera', 'evil', 'jarDetail', 'chat', 'grocery', 'stats', 'income'],
            'tapActionBySlot': {'main': 'https://evil', 'expense': 'stats', 'hack': 'home'},
            'defaultAction': 'lhtmoney://x',
            'moneyMetric': 'weird',
          },
        },
      });
      final c = p.sizeConfig(WidgetSize.medium);
      expect(c.quickActionIds, ['camera', 'chat', 'grocery', 'stats']);
      expect(c.tapActionBySlot, {'expense': 'stats'});
      expect(c.defaultAction, isNull);
      expect(c.moneyMetric, MoneyMetric.both);
      store.setMeta('widgetProfilesV1', '{not json');
      expect(WidgetConfigStore.load(store).single.id, 'default');
    });
  });

  group('Hai khối độc lập với loại nội dung', () {
    test('NGHIỆM THU: Tổng hợp đổi nút 2 → Tin nhắn; chuyển Lịch trình → Thời tiết → Hũ vẫn đủ 4 nút + Thu/Chi; '
        'đổi sang Số dư, đảo hàng nút, lưu & mở lại vẫn giữ; ẩn tiền che số', () {
      var p = WidgetProfile.fresh(id: 'acc', kind: WidgetKind.overview).materialized();
      final m = p.sizeConfig(WidgetSize.medium);
      p = p.withSize(WidgetSize.medium, m.copyWith(quickActionIds: ['expense', 'chat', 'camera', 'event']));
      const want = ['expense', 'chat', 'camera', 'event'];
      for (final k in [WidgetKind.overview, WidgetKind.schedule, WidgetKind.weather, WidgetKind.jars, WidgetKind.overview]) {
        p = p.copyWith(kind: k);
        final l = resolveWidgetLayout(p, WidgetSize.medium, data: sample);
        expect(ids(l), want, reason: k.id);
        expect(money(l), ['expense', 'income'], reason: k.id);
        expect(l.buttons[1].uri.toString(), 'lhtmoney://chat?homeWidget');
      }
      // Đổi sang số dư (tắt thu chi, bật số dư) + đưa hàng nút lên trên
      p = p.withSize(
        WidgetSize.medium,
        p.sizeConfig(WidgetSize.medium).copyWith(showBalance: true, showMoneyBlock: false, quickPlacement: QuickPlacement.above),
      );
      p = saveReload(p);
      for (final k in [WidgetKind.jars, WidgetKind.weather, WidgetKind.schedule]) {
        final l = resolveWidgetLayout(p.copyWith(kind: k), WidgetSize.medium, data: sample);
        expect(ids(l), want);
        expect(l.balance?.value, sample.balance);
        expect(l.balance?.tap.actionId, 'accounts');
        expect(l.cards, isEmpty);
        expect(l.buttonsAbove, isTrue);
      }
      // Cỡ lớn và cỡ nhỏ không bị ảnh hưởng
      expect(p.sizeConfig(WidgetSize.large).quickActionIds, ['expense', 'income', 'camera', 'event']);
      expect(p.sizeConfig(WidgetSize.large).showBalance, isFalse);
      // Ẩn tiền: che số + nhãn trợ năng, nút giữ nguyên
      final hidden = resolveWidgetLayout(saveReload(p.copyWith(hideMoney: true)), WidgetSize.medium, data: sample);
      expect(hidden.balance!.value, kWidgetMasked);
      expect(hidden.balance!.a11y, contains('đã ẩn'));
      expect(hidden.balance!.a11y, isNot(contains(sample.balance!)));
      expect(ids(hidden), want);
    });

    test('BẰNG CHỨNG: cùng profile, cỡ vừa nút 2 = Chụp, cỡ lớn nút 2 = Thu; lưu & mở lại đúng URI', () {
      var p = WidgetProfile.fresh(id: 'proof').materialized();
      p = p.withSize(WidgetSize.medium, p.sizeConfig(WidgetSize.medium).copyWith(quickActionIds: ['expense', 'camera', 'income', 'event']));
      p = p.withSize(WidgetSize.large, p.sizeConfig(WidgetSize.large).copyWith(quickActionIds: ['expense', 'income', 'camera', 'event']));
      final r = saveReload(p);
      final medium = resolveWidgetLayout(r, WidgetSize.medium, data: sample);
      final large = resolveWidgetLayout(r, WidgetSize.large, data: sample);
      expect(medium.buttons[1].actionId, 'camera');
      expect(large.buttons[1].actionId, 'income');
      expect(medium.buttons[1].uri.toString(), 'lhtmoney://tx/camera?homeWidget');
      expect(large.buttons[1].uri.toString(), 'lhtmoney://tx/add?type=2&homeWidget');
      // URI quay lại đúng ý định → đúng màn
      final now = DateTime(2026, 12, 18);
      final cam = WidgetActions.target(WidgetActions.parse(medium.buttons[1].uri)!, now);
      expect(cam.route, '/tx/edit');
      expect(cam.extra?['camera'], isTrue);
      final inc = WidgetActions.target(WidgetActions.parse(large.buttons[1].uri)!, now);
      expect(inc.extra?['type'], TxType.income);
      expect(inc.extra?['noCamera'], isTrue);
    });

    test('4 tổ hợp Hiện số dư × Hiện thu chi (vừa & lớn): lưu/mở lại đúng, nút và đích không đổi', () {
      for (final size in [WidgetSize.medium, WidgetSize.large]) {
        final base = WidgetProfile.fresh(id: 'combo').materialized();
        final baseButtons = [for (final b in resolveWidgetLayout(base, size, data: sample).buttons) b.uri.toString()];
        for (final bal in [false, true]) {
          for (final cash in [false, true]) {
            final p = saveReload(base.withSize(size, base.sizeConfig(size).copyWith(showBalance: bal, showMoneyBlock: cash)));
            expect(p.sizeConfig(size).showBalance, bal);
            expect(p.sizeConfig(size).showMoneyBlock, cash);
            final l = resolveWidgetLayout(p, size, data: sample);
            expect(l.balance != null, bal, reason: '${size.id} bal=$bal cash=$cash');
            expect(money(l), cash ? ['expense', 'income'] : isEmpty);
            expect([for (final b in l.buttons) b.uri.toString()], baseButtons, reason: 'bật số dư không đổi nút / đích');
            expect(l.headline, isNotEmpty);
            if (bal && cash && size == WidgetSize.medium) {
              expect(l.notices, isNotEmpty); // báo ẩn dòng phụ để đủ chỗ cho cả ba số và 4 nút
            }
            // Không lặp số dư
            final values = [if (l.balance != null) l.balance!.slot, ...l.cards.map((c) => c.slot)];
            expect(values.toSet().length, values.length);
          }
        }
      }
    });

    test('cỡ khác và profile khác độc lập; nhân bản không dính bản gốc', () {
      final a = WidgetProfile.fresh(id: 'a').materialized();
      final b = a.copyWith(id: 'b', name: 'Cuối tuần');
      final a2 = a.withSize(WidgetSize.medium, a.sizeConfig(WidgetSize.medium).copyWith(quickActionIds: ['grocery', 'chat']));
      WidgetConfigStore.save(store, [a2, b]);
      final loaded = WidgetConfigStore.load(store);
      expect(loaded.firstWhere((x) => x.id == 'a').sizeConfig(WidgetSize.medium).quickActionIds, ['grocery', 'chat']);
      expect(loaded.firstWhere((x) => x.id == 'b').sizeConfig(WidgetSize.medium).quickActionIds, ['expense', 'income', 'camera', 'event']);
      expect(loaded.firstWhere((x) => x.id == 'a').sizeConfig(WidgetSize.large).quickActionIds, ['expense', 'income', 'camera', 'event']);
    });
  });

  group('Số dư hiện tại', () {
    test('cùng nguồn với Tổng quan (Finance.totalBalance), không phải thu − chi tháng; thiếu tài khoản ≠ 0', () {
      // Chưa có tài khoản → THIẾU
      final p0 = jsonDecode(buildHomeWidgetPayload(s, now: DateTime(2026, 12, 16))['widget_payload_v2'] as String) as Map;
      expect(p0['finance']['balanceKnown'], isFalse);
      expect(WidgetData.fromStore(store, now: DateTime(2026, 12, 16)).balance, isNull);
      final missing = resolveWidgetLayout(
        WidgetProfile.fresh(id: 'm').withSize(WidgetSize.medium, WidgetSizeConfig.fresh(WidgetSize.medium).copyWith(showBalance: true)),
        WidgetSize.medium,
        data: WidgetData.fromStore(store, now: DateTime(2026, 12, 16)),
      );
      expect(missing.balance!.value, kWidgetNotSynced);
      expect(missing.buttons, hasLength(4)); // thiếu dữ liệu không chặn nút

      final acc = store.put(E.accounts, {'name': 'Ví', 'type': 1, 'currencyCode': 'VND', 'openingBalance': 5000000, 'includeInTotal': true})['id'];
      store.put(E.accounts, {'name': 'Ẩn', 'type': 1, 'currencyCode': 'VND', 'openingBalance': 9000000, 'includeInTotal': false});
      final now = DateTime(2026, 12, 16, 10);
      store.put(E.transactions, {'type': TxType.expense, 'amount': 250000, 'currencyCode': 'VND', 'accountId': acc, 'occurredAt': now.toIso8601String()});
      final f = Finance(store);
      final payload = jsonDecode(buildHomeWidgetPayload(s, now: now)['widget_payload_v2'] as String) as Map;
      expect(payload['finance']['balanceKnown'], isTrue);
      expect(payload['finance']['totalBalance'], f.money(f.totalBalance));
      expect(payload['finance']['totalBalance'], contains('4.750.000'));
      expect(payload['overview']['totalBalance'], payload['finance']['totalBalance']);
      // Không phải thu − chi trong tháng (= −250.000)
      expect(payload['finance']['totalBalance'], isNot(contains('250.000')));
      expect(WidgetData.fromStore(store, now: now).balance, f.money(f.totalBalance));
    });

    test('số dư 0 thật hiện 0, số âm và số dài giữ nguyên; ẩn tiền / riêng tư che cả ba giá trị', () {
      store.put(E.accounts, {'name': 'Ví', 'type': 1, 'currencyCode': 'VND', 'openingBalance': 0, 'includeInTotal': true});
      final zero = WidgetData.fromStore(store, now: DateTime(2026, 12, 16));
      expect(zero.balance, isNotNull);
      expect(zero.balance, contains('0'));
      final p = WidgetProfile.fresh(id: 'z').withSize(WidgetSize.medium, WidgetSizeConfig.fresh(WidgetSize.medium).copyWith(showBalance: true));
      final long = resolveWidgetLayout(p, WidgetSize.medium, data: WidgetData.sample(scenario: 2));
      expect(long.balance!.value, startsWith('-'));
      for (final masked in [p.copyWith(hideMoney: true), p.copyWith(privacyMode: true)]) {
        final l = resolveWidgetLayout(masked, WidgetSize.medium, data: sample);
        expect([l.balance!.value, ...l.cards.map((c) => c.value)], everyElement(kWidgetMasked));
        expect([l.balance!.a11y, ...l.cards.map((c) => c.a11y)], everyElement(contains('đã ẩn')));
      }
      final global = resolveWidgetLayout(
        p,
        WidgetSize.medium,
        data: WidgetData(now: DateTime(2026), balance: '1 ₫', globalHideMoney: true),
      );
      expect(global.balance!.value, kWidgetMasked);
    });

    test('Tài chính: số dư/thu/chi là nội dung chính, không vẽ cụm tiền thứ hai', () {
      final p = WidgetProfile.fromJson({'id': 'f', 'kind': 'finance'});
      final l = resolveWidgetLayout(p, WidgetSize.medium, data: sample);
      expect(l.moneyInMain, isTrue);
      expect(l.balance, isNotNull);
      expect(money(l), ['expense', 'income']);
      expect(l.builtInButtons, isTrue); // nút Thu/Chi cũ giữ khi hàng nút tắt
      expect(l.balance!.tap, l.background); // đích cũ của profile cũ
      final withRow = p.withSize(WidgetSize.medium, p.sizeConfig(WidgetSize.medium).copyWith(showQuickActions: true));
      expect(resolveWidgetLayout(withRow, WidgetSize.medium, data: sample).builtInButtons, isFalse); // không vẽ hai lần
    });
  });

  group('Fixture dùng chung Dart ↔ Swift', () {
    final fx = jsonDecode(File('test/fixtures/widget_v3_profiles.json').readAsStringSync()) as Map<String, dynamic>;
    final profiles = [for (final m in fx['profiles'] as List) WidgetProfile.fromJson(Map<String, dynamic>.from(m as Map))];

    test('resolveWidgetLayout khớp kết quả mong đợi của từng profile × cỡ', () {
      final expected = fx['expected'] as Map<String, dynamic>;
      for (final p in profiles) {
        for (final size in WidgetSize.values) {
          final e = expected[p.id][size.id] as Map<String, dynamic>;
          final l = resolveWidgetLayout(p, size, data: sample);
          final why = '${p.id}/${size.id}';
          expect(ids(l), e['buttons'], reason: why);
          expect(money(l), e['money'], reason: why);
          expect(l.balance != null, e['balance'], reason: why);
          expect(l.background.actionId, e['background'], reason: why);
          if (e.containsKey('buttonsAbove')) expect(l.buttonsAbove, e['buttonsAbove'], reason: why);
        }
      }
    });

    test('URI từng vùng của fixture', () {
      final uris = fx['uris'] as Map<String, dynamic>;
      final proof = profiles.firstWhere((p) => p.id == 'v3-proof');
      final m = resolveWidgetLayout(proof, WidgetSize.medium, data: sample);
      final l = resolveWidgetLayout(proof, WidgetSize.large, data: sample);
      expect(m.buttons[1].uri.toString(), uris['v3-proof.medium.button2']);
      expect(l.buttons[1].uri.toString(), uris['v3-proof.large.button2']);
      expect(m.balance!.tap.uri.toString(), uris['v3-proof.medium.balance']);
      expect(m.cards.first.tap.uri.toString(), uris['v3-proof.medium.expense']);
      expect(l.mainTap.uri.toString(), uris['v3-proof.large.main']);
    });

    test('Swift đọc cùng schema: khoá, ID mặc định, quy tắc chuyển đổi và fallback profile đã xoá', () {
      final swift = File('ios/LHTWidget/LHTWidget.swift').readAsStringSync();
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
        'showLunar',
        'balanceKnown',
      ]) {
        expect(swift, contains('"$key"'), reason: key);
      }
      for (final slot in WidgetSlot.values) {
        expect(swift, contains('"${slot.id}"'), reason: slot.id);
      }
      final legacy = RegExp(r'static let legacyIds = \[([^\]]*)\]').firstMatch(swift)!.group(1)!;
      expect(RegExp(r'"(\w+)"').allMatches(legacy).map((m) => m.group(1)).toList(), WidgetActions.legacyQuickIds);
      // "Chỉ số dư" cũ → showBalance=true, showMoneyBlock=false
      expect(swift, contains('if !small && c.moneyMetric == "balance" {'));
      expect(swift, contains('c.showMoneyBlock = false'));
      // Profile bị xoá → về profile Mặc định
      expect(swift, contains(r'profiles.first(where: { $0.id == defId })'));
      // Thiếu dữ liệu ≠ 0
      expect(swift, contains('"Chưa đồng bộ"'));
      expect(swift, isNot(contains('?? "0 ₫"\n        var income')));
      // Giới hạn nút 4 / 8 và lưới tối đa 4 cột
      expect(swift, contains('max: large ? 8 : 4'));
      expect(swift, contains('min(4, max(1, items.count))'));
      // Cỡ nhỏ: không Link (một đích chung)
      expect(swift, contains('if family == .systemSmall { return nil }'));
    });
  });
}
