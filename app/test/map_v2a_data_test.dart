// Map V2a — phần dữ liệu thuần (plan §3, §8): danh bạ nơi quen cục bộ theo tài khoản / khách, hai chi nhánh trùng tên,
// hai quán sát nhau, GPS yếu / trả muộn, lùi ngày, OCR có sẵn, chọn rồi xoá ghim, lưu đúp, xoá nơi quen, đổi tài khoản,
// trung vị mức thường chi, bản nháp "Như lần trước" và đối chiếu tổng 300.000 ₫.
// Dữ liệu giả hoàn toàn; không gọi mạng / GPS / OSM.
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:hive_ce/hive.dart';
import 'package:lht_money/data/local_store.dart';
import 'package:lht_money/data/logic.dart';
import 'package:lht_money/data/map/favorite_places.dart';
import 'package:lht_money/data/map/place_suggest.dart';
import 'package:lht_money/data/map/spend_map.dart';
import 'package:lht_money/data/models.dart';
import 'package:lht_money/data/report/report_engine.dart';

void main() {
  late LocalStore store;
  late String acc, food;
  final now = DateTime(2026, 12, 20, 12);

  setUp(() async {
    final dir = await Directory.systemTemp.createTemp('lht_map_v2a');
    Hive.init(dir.path);
    store = LocalStore();
    await store.initForTest(filesDir: '${dir.path}/f');
    store.put(E.appSettings, {'baseCurrencyCode': 'VND', 'financeMonthStartDay': 1});
    store.put(E.currencies, {'code': 'VND', 'name': 'VND', 'symbol': '₫', 'decimals': 0, 'isBase': true});
    acc = store.put(E.accounts, {'name': 'Ví', 'type': AccType.cash, 'currencyCode': 'VND', 'openingBalance': 0, 'includeInTotal': true})['id'] as String;
    food = store.put(E.categories, {'name': 'Ăn uống', 'type': TxType.expense})['id'] as String;
    ReportEngine.clearCache();
  });
  tearDown(() => Hive.close());

  Txn tx(double amount, {int type = TxType.expense, double? lat, double? lng, String? name, DateTime? at, String cur = 'VND', String? to}) => Txn(
    store.put(E.transactions, {
      'type': type,
      'amount': amount,
      'currencyCode': cur,
      'accountId': acc,
      'toAccountId': to,
      'categoryId': type == TxType.transfer ? null : food,
      'occurredAt': (at ?? DateTime(2026, 12, 10, 12)).toIso8601String(),
      'location': name,
      'latitude': lat,
      'longitude': lng,
    }),
  );

  // Hai chi nhánh "Cà phê Thử" cách nhau ~2 km; hai quán khác tên cách nhau ~30 m.
  const branch1 = (lat: 21.02850, lng: 105.85420), branch2 = (lat: 21.04650, lng: 105.85420);
  const shopA = (lat: 21.03000, lng: 105.80000), shopB = (lat: 21.03027, lng: 105.80000);

  group('Danh bạ nơi quen (tài khoản: bản ghi đồng bộ; khách: chỉ trên máy)', () {
    test('ID ổn định, hai chi nhánh trùng tên lưu độc lập, bán kính kẹp 20–300', () {
      final repo = FavoritePlacesRepo(store, 'u1');
      final a = repo.create(name: 'Cà phê Thử', lat: branch1.lat, lng: branch1.lng);
      final b = repo.create(name: 'Cà phê Thử', lat: branch2.lat, lng: branch2.lng, radiusM: 999);
      expect(a.id, isNot(b.id));
      expect(repo.all().length, 2);
      expect(repo.byId(b.id)!.radiusM, FavoritePlace.maxRadius);
      expect(repo.create(name: 'Nhỏ', radiusM: 1).radiusM, FavoritePlace.minRadius);
      // Sửa tên một chi nhánh không đụng chi nhánh kia
      repo.save(repo.byId(a.id)!.copyWith(name: 'Cà phê Thử – Hồ Gươm'));
      expect(repo.byId(b.id)!.name, 'Cà phê Thử');
      expect(repo.byId(a.id)!.name, 'Cà phê Thử – Hồ Gươm');
    });

    test('theo chủ sở hữu: tài khoản / khách tách biệt, không tự chép dữ liệu khách sang tài khoản', () {
      FavoritePlacesRepo(store, '').create(name: 'Nhà khách', lat: 10.1, lng: 106.1);
      FavoritePlacesRepo(store, 'u1').create(name: 'Quán U1', lat: 10.2, lng: 106.2);
      expect(FavoritePlacesRepo(store, null).all().map((p) => p.name), ['Nhà khách']);
      expect(FavoritePlacesRepo(store, 'u1').all().map((p) => p.name), ['Quán U1']);
      expect(FavoritePlacesRepo(store, 'u2').all(), isEmpty);
      expect(store.meta(FavoritePlacesRepo.keyOf('guest')), isNotNull);
    });

    test('khách (meta): giữ khoá lạ của bản mới hơn; JSON hỏng → sao lưu, bắt đầu rỗng; toạ độ lỗi không thành 0', () {
      store.setMeta(
        FavoritePlacesRepo.keyOf('guest'),
        jsonEncode({
          'v': 1,
          'future': 'x',
          'items': [
            {'id': 'p1', 'name': 'Có khoá lạ', 'lat': 'abc', 'lng': 106, 'syncVersion': 7, 'createdAt': '2026-12-01T00:00:00Z'},
            {'id': '', 'name': 'hỏng'},
          ],
        }),
      );
      final repo = FavoritePlacesRepo(store, null);
      final p = repo.all().single;
      expect(p.hasCoord, isFalse);
      repo.save(p.copyWith(starred: true));
      final raw = jsonDecode(store.meta(FavoritePlacesRepo.keyOf('guest'))!) as Map;
      expect(raw['future'], 'x');
      expect((raw['items'] as List).single['syncVersion'], 7);
      store.setMeta(FavoritePlacesRepo.keyOf('guest'), '{bad');
      expect(FavoritePlacesRepo(store, null).all(), isEmpty);
      expect(store.meta('${FavoritePlacesRepo.keyOf('guest')}.bak'), '{bad');
    });

    test('tài khoản (bản ghi đồng bộ): giữ khoá lạ, toạ độ lỗi không thành 0, mẫu / bí danh lưu dạng chuỗi JSON', () {
      store.applyRemote(E.favoritePlaces, {
        'id': 'p2',
        'userId': 'u1',
        'name': 'Từ máy chủ',
        'lat': 'abc',
        'lng': 106,
        'futureField': 'x',
        'revision': 4,
        'aliasesJson': '["Tên cũ"]',
        'templatesJson': '[{"id":"t","amount":35000,"currencyCode":"VND"}]',
        'createdAt': '2026-12-01T00:00:00Z',
      });
      final repo = FavoritePlacesRepo(store, 'u1');
      final p = repo.all().single;
      expect(p.hasCoord, isFalse);
      expect(p.revision, 4);
      expect(p.aliases, ['Tên cũ']);
      expect(p.templates.single.amount, 35000);
      repo.save(p.copyWith(starred: true));
      final rec = store.get(E.favoritePlaces, 'p2')!;
      expect(rec['futureField'], 'x');
      expect(rec['revision'], 4, reason: 'thiết bị không tự tăng phiên bản');
      expect(rec['templatesJson'], isA<String>());
      expect(store.isDirty(E.favoritePlaces, 'p2'), isTrue);
      expect(FavoritePlacesRepo(store, 'u2').all(), isEmpty, reason: 'bản ghi của u1 không hiện cho u2');
    });

    test('xoá nơi quen: ẩn khỏi danh bạ, giữ bia mộ, KHÔNG đụng giao dịch và lịch sử địa điểm', () {
      final repo = FavoritePlacesRepo(store, 'u1');
      final p = repo.create(name: 'Quán Xoá', lat: branch1.lat, lng: branch1.lng);
      repo.save(
        p.copyWith(
          templates: [const QuickTemplate(id: 't', amount: 35000, currencyCode: 'VND')],
        ),
      );
      final t = tx(35000, lat: branch1.lat, lng: branch1.lng, name: 'Quán Xoá');
      final before = Map.of(store.get(E.transactions, t.id)!);
      repo.remove(p.id);
      expect(repo.all(), isEmpty);
      final tomb = repo.all(includeDeleted: true).single;
      expect(tomb.deleted, isTrue);
      expect(tomb.templates, isEmpty);
      expect(store.get(E.transactions, t.id), before);
      expect(savedPlaces(Finance(store).transactions).map((s) => s.name), contains('Quán Xoá'));
    });

    test('tìm bỏ dấu (gồm tên cũ), lọc yêu thích / gần đây / gần điểm đã chọn', () {
      final repo = FavoritePlacesRepo(store, 'u1');
      final a = repo.create(name: 'Phở Bà Lan', lat: branch1.lat, lng: branch1.lng, aliases: ['Quán phở cũ'], starred: true);
      final b = repo.create(name: 'Bún chả', lat: shopA.lat, lng: shopA.lng);
      final all = repo.all();
      expect(searchFavorites(all, 'pho ba').single.id, a.id);
      expect(searchFavorites(all, 'QUAN PHO').single.id, a.id);
      expect(searchFavorites(all, '', filter: PlaceFilter.starred).single.id, a.id);
      expect(searchFavorites(all, '', filter: PlaceFilter.recent, lastUsed: {b.id: now}).single.id, b.id);
      expect(searchFavorites(all, '', filter: PlaceFilter.near, near: (lat: shopA.lat + 0.001, lng: shopA.lng)).single.id, b.id);
      expect(searchFavorites(all, '', filter: PlaceFilter.near), isEmpty, reason: 'chưa chọn điểm → không đoán');
    });
  });

  group('Gán giao dịch vào nơi quen', () {
    test('hai chi nhánh trùng tên: phân biệt bằng bán kính; tên trùng không toạ độ → không đoán', () {
      final repo = FavoritePlacesRepo(store, 'u1');
      final a = repo.create(name: 'Cà phê Thử', lat: branch1.lat, lng: branch1.lng);
      final b = repo.create(name: 'Cà phê Thử', lat: branch2.lat, lng: branch2.lng);
      tx(30000, lat: branch1.lat + 0.0001, lng: branch1.lng, name: 'Cà phê Thử');
      tx(40000, lat: branch2.lat, lng: branch2.lng + 0.0001, name: 'ca phe thu');
      tx(50000, name: 'Cà phê Thử');
      final m = assignToPlaces(Finance(store).transactions, repo.all());
      expect(m[a.id]!.map((t) => t.amount), [30000]);
      expect(m[b.id]!.map((t) => t.amount), [40000]);
    });

    test('hai quán sát nhau (~30 m) khác tên: không gộp; khoản không tên về nơi gần nhất', () {
      final repo = FavoritePlacesRepo(store, 'u1');
      final a = repo.create(name: 'Quán A', lat: shopA.lat, lng: shopA.lng);
      final b = repo.create(name: 'Quán B', lat: shopB.lat, lng: shopB.lng);
      tx(10000, lat: shopA.lat, lng: shopA.lng, name: 'Quán A');
      tx(20000, lat: shopA.lat, lng: shopA.lng, name: 'Quán B'); // tên B dù điểm đo lệch về A
      tx(30000, lat: shopB.lat + 0.00002, lng: shopB.lng);
      final m = assignToPlaces(Finance(store).transactions, repo.all());
      expect(m[a.id]!.map((t) => t.amount), [10000]);
      expect(m[b.id]!.map((t) => t.amount).toSet(), {20000, 30000});
    });
  });

  group('Dịch vụ gợi ý', () {
    const svc = PlaceSuggestService();
    late List<FavoritePlace> places;
    setUp(() {
      final repo = FavoritePlacesRepo(store, 'u1');
      repo.create(name: 'Quán A', lat: shopA.lat, lng: shopA.lng);
      repo.create(name: 'Quán B', lat: shopB.lat, lng: shopB.lng);
      repo.create(name: 'Cà phê Thử', lat: branch1.lat, lng: branch1.lng);
      repo.create(name: 'Cà phê Thử', lat: branch2.lat, lng: branch2.lng);
      places = repo.all();
    });
    PlaceSuggestion run({GpsFix? fix, DateTime? date, bool auto = true, bool editing = false, bool manual = false, bool cleared = false}) =>
        svc.suggest(places: places, fix: fix, txnDate: date ?? now, now: now, autoLocationOn: auto, editing: editing, manualChosen: manual, cleared: cleared);
    GpsFix at(({double lat, double lng}) p, {double? acc = 10, Duration age = Duration.zero}) => GpsFix(p.lat, p.lng, accuracyM: acc, at: now.subtract(age));

    test('hai quán sát nhau → danh sách ngắn để chọn, không tự chọn', () {
      final s = run(fix: at((lat: (shopA.lat + shopB.lat) / 2, lng: shopA.lng)));
      expect(s.needsChoice, isTrue);
      expect(s.candidates.map((c) => c.place.name).toSet(), {'Quán A', 'Quán B'});
    });

    test('đứng ở chi nhánh 2 → chỉ gợi ý chi nhánh 2 (chi nhánh trùng tên ở xa không lẫn)', () {
      final s = run(fix: at(branch2));
      expect(s.candidates.single.place.lat, branch2.lat);
    });

    test('GPS yếu / cũ (trả muộn) / không có → không gợi ý, để tìm tay', () {
      expect(run(fix: at(shopA, acc: 250)).blocked, SuggestBlock.weakFix);
      expect(run(fix: at(shopA, age: const Duration(minutes: 5))).blocked, SuggestBlock.staleFix);
      expect(run().blocked, SuggestBlock.noFix);
      expect(
        run(fix: GpsFix(0, 0, at: now)).blocked,
        SuggestBlock.noFix,
        reason: '(0,0) là toạ độ lỗi',
      );
    });

    test('lùi ngày, sửa giao dịch cũ, tắt "Vị trí giao dịch" → không gợi ý', () {
      expect(run(fix: at(shopA), date: now.subtract(const Duration(days: 1))).blocked, SuggestBlock.notToday);
      expect(run(fix: at(shopA), editing: true).blocked, SuggestBlock.editing);
      expect(run(fix: at(shopA), auto: false).blocked, SuggestBlock.autoOff);
    });

    test('đã tự chọn địa điểm, hoặc chọn rồi xoá ghim → GPS về sau không gợi ý / không ghi đè', () {
      expect(run(fix: at(shopA), manual: true).blocked, SuggestBlock.manualChosen);
      expect(run(fix: at(shopA), cleared: true).blocked, SuggestBlock.cleared);
    });

    test('nơi đã xoá không được gợi ý', () {
      final repo = FavoritePlacesRepo(store, 'u1');
      for (final p in repo.all().where((p) => p.name == 'Quán B')) {
        repo.remove(p.id);
      }
      places = repo.all();
      expect(run(fix: at(shopB)).candidates.map((c) => c.place.name), ['Quán A']);
    });
  });

  group('Mức thường chi (trung vị) và "Như lần trước"', () {
    test('trung vị của tối đa 10 khoản gần nhất cùng tiền tệ, cần ≥ 3 mẫu', () {
      final ts = <Txn>[tx(30000, at: DateTime(2026, 12, 1)), tx(35000, at: DateTime(2026, 12, 2))];
      expect(typicalAmount(ts, 'VND'), isNull, reason: 'chưa đủ 3 mẫu');
      ts.add(tx(100000, at: DateTime(2026, 12, 3)));
      expect(typicalAmount(ts, 'VND'), 35000);
      ts.add(tx(45000, at: DateTime(2026, 12, 4)));
      expect(typicalAmount(ts, 'VND'), 40000, reason: 'số chẵn mẫu → trung bình hai số giữa');
      ts.add(tx(5, at: DateTime(2026, 12, 5), cur: 'USD'));
      expect(typicalAmount(ts, 'VND'), 40000, reason: 'khác tiền tệ không tính');
      // 11 khoản: khoản cũ nhất (30.000) bị bỏ khỏi cửa sổ 10
      for (var i = 0; i < 7; i++) {
        ts.add(tx(50000, at: DateTime(2026, 12, 6 + i)));
      }
      expect(typicalAmount(ts, 'VND'), 50000);
      expect(lastAtPlace(ts)!.amount, 50000);
    });

    test('bản nháp mới: không mang id / ghi chú / ảnh / liên kết; tài khoản lưu trữ hoặc khác tiền tệ bị bỏ', () {
      final accounts = <String, AccountInfo>{
        'ok': (archived: false, currencyCode: 'VND'),
        'old': (archived: true, currencyCode: 'VND'),
        'usd': (archived: false, currencyCode: 'USD'),
      };
      Map<String, dynamic> d(String accId, {QuickKind kind = QuickKind.last}) => quickDraft(
        kind: kind,
        locationName: 'Quán A',
        lat: shopA.lat,
        lng: shopA.lng,
        amount: 35000,
        currencyCode: 'VND',
        categoryId: food,
        accountId: accId,
        accounts: accounts,
      );
      final ok = d('ok');
      expect(ok['amount'], 35000);
      expect(ok['accountId'], 'ok');
      expect(ok['location'], 'Quán A');
      expect(ok['latitude'], shopA.lat);
      for (final k in ['id', 'newId', 'note', 'photos', 'eventId', 'recurringRuleId', 'debtId', 'jarId', 'operationId', 'date']) {
        expect(ok.containsKey(k), isFalse, reason: k);
      }
      expect(d('old').containsKey('accountId'), isFalse);
      expect(d('usd').containsKey('accountId'), isFalse);
      expect(d('ok', kind: QuickKind.other).containsKey('amount'), isFalse, reason: '"Số khác" để trống số tiền');
    });
  });

  group('Lưu đúp', () {
    test('cùng số tiền + tài khoản + nơi trong 2 phút → hỏi; khác nơi / khác số / quá 2 phút / đã xoá → không', () {
      final t = tx(35000, lat: shopA.lat, lng: shopA.lng, name: 'Quán A', at: now.subtract(const Duration(seconds: 30)));
      Txn? dup({double amount = 35000, String name = 'Quán A', ({double lat, double lng}) p = shopA, DateTime? at}) => recentDuplicate(
        Finance(store).transactions,
        amount: amount,
        accountId: acc,
        location: name,
        lat: p.lat,
        lng: p.lng,
        at: at ?? now,
        now: now.add(const Duration(days: 30)), // bản ghi tạo "lâu rồi" → chỉ xét thời điểm giao dịch
      );
      expect(dup()!.id, t.id);
      expect(dup(name: 'quan a'), isNotNull, reason: 'bỏ dấu / hoa thường');
      expect(dup(amount: 36000), isNull);
      expect(
        dup(name: 'Quán B', p: shopB),
        isNull,
        reason: 'quán bên cạnh là nơi khác',
      );
      expect(dup(at: now.add(const Duration(minutes: 3))), isNull);
      store.remove(E.transactions, t.id);
      expect(dup(), isNull);
    });

    test('vừa tạo bản ghi (dù ngày giao dịch khác) vẫn được hỏi; chi nhánh trùng tên ở xa thì không', () {
      tx(35000, lat: branch1.lat, lng: branch1.lng, name: 'Cà phê Thử', at: DateTime(2026, 11, 1));
      Txn? dup(({double lat, double lng}) p) => recentDuplicate(
        Finance(store).transactions,
        amount: 35000,
        accountId: acc,
        location: 'Cà phê Thử',
        lat: p.lat,
        lng: p.lng,
        at: now,
        now: DateTime.now(),
      );
      expect(dup(branch1), isNotNull);
      expect(dup(branch2), isNull);
    });
  });

  group('Ưu tiên khi áp mẫu', () {
    test('OCR / người dùng đã có số tiền → giữ; ô trống → điền; danh mục người dùng chọn → giữ', () {
      final ocr = mergeTemplate(
        currentAmount: 120000,
        amountByUser: false,
        amountByOcr: true,
        currentCategoryId: null,
        categoryByUser: false,
        categoryByOcr: false,
        templateAmount: 35000,
        templateCategoryId: food,
      );
      expect(ocr.amount, isNull);
      expect(ocr.keptAmount, isTrue);
      expect(ocr.categoryId, food);
      final user = mergeTemplate(
        currentAmount: 50000,
        amountByUser: true,
        amountByOcr: false,
        currentCategoryId: 'x',
        categoryByUser: true,
        categoryByOcr: false,
        templateAmount: 35000,
        templateCategoryId: food,
      );
      expect(user.amount, isNull);
      expect(user.categoryId, isNull);
      final empty = mergeTemplate(
        currentAmount: 0,
        amountByUser: false,
        amountByOcr: false,
        currentCategoryId: null,
        categoryByUser: false,
        categoryByOcr: false,
        templateAmount: 35000,
        templateCategoryId: food,
      );
      expect(empty.amount, 35000);
      expect(empty.keptAmount, isFalse);
    });
  });

  test('đối chiếu 300.000 ₫ (plan §8): nơi quen không đổi tổng; bản đồ 250k + chưa ghim 50k = báo cáo 300k', () {
    final asOf = DateTime(2026, 12, 20, 10);
    tx(80000, lat: 21.02850, lng: 105.85420, name: 'Quán phở');
    tx(120000, lat: 21.02870, lng: 105.85440, name: 'Quán phở');
    tx(50000, lat: 10.77600, lng: 106.70100, name: 'Cà phê');
    tx(30000, name: 'Chợ');
    tx(20000);
    tx(9000000, type: TxType.income, lat: 21.0285, lng: 105.8542, name: 'Quán phở');
    final acc2 = store.put(E.accounts, {'name': 'Ví 2', 'type': AccType.cash, 'currencyCode': 'VND', 'openingBalance': 0})['id'] as String;
    tx(70000, type: TxType.transfer, to: acc2, lat: 21.0285, lng: 105.8542, name: 'Quán phở');
    final gone = tx(60000, lat: 21.0285, lng: 105.8542, name: 'Quán phở');
    store.remove(E.transactions, gone.id);

    final repo = FavoritePlacesRepo(store, 'u1');
    final pho = repo.create(name: 'Quán phở', lat: 21.02850, lng: 105.85420, radiusM: 60);
    final cafe = repo.create(name: 'Cà phê', lat: 10.77600, lng: 106.70100);
    final cho = repo.create(name: 'Chợ');

    final r = ReportEngine(Finance(store), asOf: asOf, owner: 'u1').locations(ReportFilter(anchor: asOf));
    final m = SpendMapModel.from(r);
    expect(r.total, 300000);
    expect(m.pinnedTotal, 250000);
    expect(m.unpinnedTotal, 50000);
    expect(m.pinnedTotal + m.unpinnedTotal, r.total);

    final by = assignToPlaces(Finance(store).transactions, repo.all());
    double sum(String id) => (by[id] ?? const []).fold(0.0, (s, t) => s + t.amount);
    expect(sum(pho.id), 200000, reason: 'thu / chuyển khoản / đã xoá không cộng');
    expect(sum(cafe.id), 50000);
    expect(sum(cho.id), 30000);
    final ids = [for (final l in by.values) ...l.map((t) => t.id)];
    expect(ids.toSet().length, ids.length, reason: 'mỗi khoản thuộc tối đa một nơi');
    expect(monthAtPlace(by[pho.id]!, asOf, 'VND'), (total: 200000.0, count: 2));
  });
}
