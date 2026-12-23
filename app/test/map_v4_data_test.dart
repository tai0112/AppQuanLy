// Map V4 — phần dữ liệu thuần (plan §5, §8): chuyến đi qua hai tháng có vé đặt trước, ngoại tệ và ảnh đã xoá; gỡ chuyến không xoá
// giao dịch; mỗi ID tính một lần; gợi ý theo kỳ + vùng (lọc từng giao dịch); "Có giao dịch" khác "Đã ghé"; mua online không phải
// đã đến; thẻ tổng kết mặc định ẩn trường riêng tư, chọn trường, vùng riêng tư; xoá metadata ảnh PNG; đổi tài khoản; ẩn tiền;
// đối chiếu 300.000 ₫; phát lại chuyến đi. Dữ liệu giả hoàn toàn; không gọi mạng / GPS / OSM / geocoder.
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:archive/archive.dart' show getCrc32;
import 'package:flutter_test/flutter_test.dart';
import 'package:hive_ce/hive.dart';
import 'package:image/image.dart' as img;
import 'package:lht_money/data/local_store.dart';
import 'package:lht_money/data/logic.dart';
import 'package:lht_money/data/map/favorite_places.dart';
import 'package:lht_money/data/map/regions.dart';
import 'package:lht_money/data/map/replay.dart';
import 'package:lht_money/data/map/spend_map.dart';
import 'package:lht_money/data/map/trip_share.dart';
import 'package:lht_money/data/map/trips.dart';
import 'package:lht_money/data/models.dart';
import 'package:lht_money/data/report/report_engine.dart';

void main() {
  late LocalStore store;
  late String acc, food, travel;

  setUp(() async {
    final dir = await Directory.systemTemp.createTemp('lht_map_v4');
    Hive.init(dir.path);
    store = LocalStore();
    await store.initForTest(filesDir: '${dir.path}/f');
    store.put(E.appSettings, {'baseCurrencyCode': 'VND', 'financeMonthStartDay': 1});
    store.put(E.currencies, {'code': 'VND', 'name': 'VND', 'symbol': '₫', 'decimals': 0, 'isBase': true});
    store.put(E.currencies, {'code': 'USD', 'name': 'USD', 'symbol': r'$', 'decimals': 2});
    store.put(E.exchangeRates, {'fromCode': 'USD', 'toCode': 'VND', 'rate': 25000, 'effectiveDate': '2026-01-01'});
    acc = store.put(E.accounts, {'name': 'Ví', 'type': AccType.cash, 'currencyCode': 'VND', 'openingBalance': 0, 'includeInTotal': true})['id'] as String;
    food = store.put(E.categories, {'name': 'Ăn uống', 'type': TxType.expense})['id'] as String;
    travel = store.put(E.categories, {'name': 'Đi lại', 'type': TxType.expense})['id'] as String;
    ReportEngine.clearCache();
  });
  tearDown(() => Hive.close());

  Txn tx(double amount, DateTime at, {int type = TxType.expense, double? lat, double? lng, String? name, String cur = 'VND', String? cat}) => Txn(
    store.put(E.transactions, {
      'type': type,
      'amount': amount,
      'currencyCode': cur,
      'accountId': acc,
      'categoryId': type == TxType.transfer ? null : (cat ?? food),
      'occurredAt': at.toIso8601String(),
      'location': name,
      'latitude': lat,
      'longitude': lng,
    }),
  );

  String photo(String txnId, String fileId) =>
      store.put(E.attachments, {'ownerType': AttachmentOwner.transaction, 'ownerId': txnId, 'fileId': fileId, 'sortOrder': 0})['id'] as String;

  Finance fin() => Finance(store);

  /// Chuyến Đà Lạt 28/11 → 03/12/2026 (qua hai tháng): vé máy bay đặt trước 10/11 (mua online), một khoản USD, một ảnh đã xoá.
  ({Trip trip, Txn ticket, Txn usd, Txn hotel, Txn dinner, Txn market, String livePhoto, String deadPhoto}) daLat(TripsRepo repo) {
    final ticket = tx(1200000, DateTime(2026, 11, 10, 21), cat: travel, lat: 21.0285, lng: 105.8542, name: 'Nhà');
    final hotel = tx(800000, DateTime(2026, 11, 28, 14), lat: 11.9404, lng: 108.4583, name: 'Khách sạn Đồi Thông');
    final usd = tx(20, DateTime(2026, 11, 30, 19), cur: 'USD', lat: 11.9416, lng: 108.4381, name: 'Quán nướng');
    final dinner = tx(150000, DateTime(2026, 12, 1, 20), lat: 11.9420, lng: 108.4372, name: 'Lẩu gà lá é');
    final market = tx(95000, DateTime(2026, 12, 3, 8), name: 'Chợ Đà Lạt');
    photo(dinner.id, 'file-live');
    final deadId = photo(hotel.id, 'file-dead');
    store.remove(E.attachments, deadId);
    final t = repo.create(
      name: 'Đà Lạt',
      start: DateTime(2026, 11, 28),
      end: DateTime(2026, 12, 3),
      budget: 3000000,
      currencyCode: 'VND',
      txIds: [hotel.id, usd.id, dinner.id, market.id],
    );
    final withTicket = repo.save(t.withAdded([ticket.id], remote: true));
    return (trip: withTicket, ticket: ticket, usd: usd, hotel: hotel, dinner: dinner, market: market, livePhoto: 'file-live', deadPhoto: 'file-dead');
  }

  group('Chuyến đi qua hai tháng', () {
    test('vé đặt trước + ngoại tệ + ảnh đã xoá: tổng, từng ngày, đặt trước, địa điểm, album', () {
      store.setMeta('lastUserId', 'u1');
      final repo = TripsRepo(store, 'u1');
      final d = daLat(repo);
      final s = summarizeTrip(fin(), d.trip);
      expect(d.trip.days, 6);
      expect(s.total, 1200000 + 800000 + 20 * 25000 + 150000 + 95000);
      expect(s.coverage.complete, isTrue);
      expect(s.value[d.usd.id], 500000, reason: 'USD quy đổi theo tỷ giá ngày giao dịch');
      expect(s.outside.ids, [d.ticket.id], reason: 'vé đặt trước tính vào chuyến nhưng không thuộc ngày nào');
      expect([for (final x in s.days) x.total], [800000, 0, 500000, 150000, 0, 95000]);
      expect(Fmt2.days(s.days), ['28/11', '29/11', '30/11', '01/12', '02/12', '03/12']);
      expect(s.places, 4, reason: '3 nơi có toạ độ + 1 tên chợ; vé online (toạ độ ở nhà) không phải nơi đã đến');
      expect(s.averagePerDay, s.total / 6);
      expect(d.trip.effectiveDailyBudget, 500000);
      expect(s.budgetRatio, closeTo(2745000 / 3000000, 1e-9));

      final album = tripAlbum(fin(), s);
      expect(album.first.day, isNull, reason: 'nhóm đặt trước đứng đầu');
      expect(album.first.places.single.label, 'Đặt trước / mua online');
      expect(album.map((a) => a.day).whereType<DateTime>().length, 4, reason: 'chỉ ngày có khoản chi');
      final entries = [
        for (final a in album)
          for (final p in a.places) ...p.entries,
      ];
      expect(entries.firstWhere((e) => e.txn.id == d.hotel.id).photoIds, isEmpty, reason: 'ảnh đã xoá không còn thumbnail');
      expect(entries.firstWhere((e) => e.txn.id == d.dinner.id).photoIds, [d.livePhoto]);
      expect(album.fold(0.0, (a, x) => a + x.total), s.total);
    });

    test('gỡ / xoá chuyến đi không xoá hay sửa giao dịch', () {
      store.setMeta('lastUserId', 'u1');
      final repo = TripsRepo(store, 'u1');
      final d = daLat(repo);
      final before = {for (final id in d.trip.txIds) id: jsonEncode(store.get(E.transactions, id))};
      for (final id in d.trip.txIds) {
        store.markSynced(E.transactions, id);
      }
      repo.save(repo.byId(d.trip.id)!.withRemoved([d.market.id]));
      expect(repo.byId(d.trip.id)!.txIds, isNot(contains(d.market.id)));
      expect(repo.byId(d.trip.id)!.excludedIds, contains(d.market.id), reason: 'không gợi ý lại khoản đã bỏ');
      repo.remove(d.trip.id);
      expect(repo.all(), isEmpty);
      expect(repo.all(includeDeleted: true).single.deleted, isTrue, reason: 'xoá mềm để đồng bộ');
      for (final e in before.entries) {
        expect(jsonEncode(store.get(E.transactions, e.key)), e.value);
        expect(store.isDirty(E.transactions, e.key), isFalse, reason: 'không có thay đổi giao dịch nào chờ đồng bộ');
      }
      expect(fin().transactions.length, 5);
    });

    test('mỗi ID tính đúng một lần (ID lặp, thêm lại, bản ghi hỏng)', () {
      final a = tx(100000, DateTime(2026, 12, 1, 9));
      final b = tx(50000, DateTime(2026, 12, 1, 10));
      final income = tx(900000, DateTime(2026, 12, 1, 11), type: TxType.income);
      final t = Trip.fromJson({
        'id': 't',
        'name': 'Thử',
        'startDate': '2026-12-01',
        'endDate': '2026-12-01',
        'txIdsJson': jsonEncode([a.id, a.id, b.id, income.id, 'không-có']),
      })!;
      expect(t.txIds, [a.id, b.id, income.id, 'không-có']);
      final t2 = t.withAdded([a.id, b.id]);
      expect(t2.txIds, t.txIds, reason: 'thêm lại không nhân đôi');
      final s = summarizeTrip(fin(), t2);
      expect(s.total, 150000);
      expect(s.missing, 2, reason: 'thu nhập và ID không còn không được cộng');
      expect(s.days.single.count, 2);
    });
  });

  group('Gợi ý', () {
    test('theo kỳ + vùng V3: lọc từng giao dịch, khoản không toạ độ để riêng, bỏ thu nhập / khoản đã bỏ', () {
      final inA = tx(60000, DateTime(2026, 11, 29, 9), lat: 11.94, lng: 108.44, name: 'Cà phê');
      final outA = tx(70000, DateTime(2026, 11, 29, 10), lat: 10.77, lng: 106.70, name: 'Sài Gòn');
      final noCoord = tx(30000, DateTime(2026, 11, 29, 11), name: 'Chợ');
      tx(500000, DateTime(2026, 11, 29, 12), type: TxType.income, lat: 11.94, lng: 108.44);
      final dismissed = tx(10000, DateTime(2026, 11, 30, 9), lat: 11.941, lng: 108.441);
      tx(40000, DateTime(2026, 12, 5, 9), lat: 11.94, lng: 108.44); // sau chuyến
      final region = MapRegion.circle(name: 'Đà Lạt', lat: 11.94, lng: 108.44, radiusM: 5000);
      final s = suggestTripTxns(fin(), start: DateTime(2026, 11, 28), end: DateTime(2026, 12, 3), region: region, skip: {dismissed.id});
      expect(s.picked.map((t) => t.id), [inA.id]);
      expect(s.noCoord.map((t) => t.id), [noCoord.id]);
      final all = suggestTripTxns(fin(), start: DateTime(2026, 11, 28), end: DateTime(2026, 12, 3));
      expect(all.picked.map((t) => t.id).toSet(), {inA.id, outA.id, noCoord.id, dismissed.id});
      // Khoản đặt trước: trước ngày đi, tìm không dấu
      final ve = tx(1500000, DateTime(2026, 10, 1, 9), name: 'Vé máy bay Vietjet', cat: travel);
      final trip = Trip(
        id: 'x',
        name: 'Đà Lạt',
        start: DateTime(2026, 11, 28),
        end: DateTime(2026, 12, 3),
        createdAt: DateTime(2026),
        updatedAt: DateTime(2026),
      );
      expect(bookingCandidates(fin(), trip, query: 've may bay').map((t) => t.id), [ve.id]);
    });
  });

  group('Bản đồ Việt Nam', () {
    test('"Có giao dịch" chỉ từ khoản có toạ độ; "Đã ghé" chỉ do người dùng đánh dấu; mua online không phải đã đến', () {
      store.setMeta('lastUserId', 'u1');
      final repo = TripsRepo(store, 'u1');
      final d = daLat(repo);
      final trip = repo.save(
        repo
            .byId(d.trip.id)!
            .copyWith(
              visits: const [
                TripVisit(id: 'v1', name: 'Hồ Xuân Hương', lat: 11.9404, lng: 108.4419),
                TripVisit(id: 'v2', name: 'Thác Datanla'),
              ],
            ),
      );
      final m = vietnamMap(fin(), repo.all());
      final spotIds = {for (final s in m.spots) ...s.ids};
      expect(spotIds, {d.hotel.id, d.usd.id, d.dinner.id}, reason: 'chợ không toạ độ: không tô; vé online: không tô');
      expect(m.remoteSkipped, 1);
      expect(m.noCoord, 1);
      expect(m.visits.map((v) => v.visit.name), ['Hồ Xuân Hương', 'Thác Datanla'], reason: 'đã ghé KHÔNG suy từ giao dịch');
      expect(m.spots.every((s) => !(s.lat == 21.0285 && s.lng == 105.8542)), isTrue);
      // Bỏ đánh dấu "đặt trước" → vé (toạ độ ở nhà) thành "Có giao dịch" nhưng vẫn KHÔNG thành "Đã ghé".
      repo.save(repo.byId(trip.id)!.withRemote(d.ticket.id, false));
      final m2 = vietnamMap(fin(), repo.all());
      expect({for (final s in m2.spots) ...s.ids}, contains(d.ticket.id));
      expect(m2.visits.length, 2);
      // Chỉ trong chuyến đi
      tx(10000, DateTime(2026, 6, 1, 9), lat: 16.46, lng: 107.59, name: 'Huế');
      expect(vietnamMap(fin(), repo.all(), tripsOnly: true).spots.any((s) => s.label == 'Huế'), isFalse);
      expect(vietnamMap(fin(), repo.all()).spots.any((s) => s.label == 'Huế'), isTrue);
    });
  });

  group('Thẻ tổng kết', () {
    test('mặc định ẩn tiền / toạ độ chính xác / tên địa điểm; chọn trường; ẩn tiền thắng lựa chọn', () {
      store.setMeta('lastUserId', 'u1');
      final repo = TripsRepo(store, 'u1');
      final d = daLat(repo);
      final s = summarizeTrip(fin(), d.trip);
      final zones = PrivateZones.of(favorites: const [], regions: const [], privateRegionIds: const {});
      final def = buildTripCard(s, const TripCardOptions(), zones, hideMoney: false);
      expect(def.title, 'Đà Lạt');
      expect(def.total, isNull);
      expect(def.averagePerDay, isNull);
      expect(def.categories.every((c) => c.amount == null), isTrue);
      expect(def.categories.fold(0.0, (a, c) => a + c.share), closeTo(1, 1e-9));
      expect(def.placeNames, isEmpty);
      expect(def.points.every((p) => p.x >= 0 && p.x <= 1 && p.y >= 0 && p.y <= 1), isTrue, reason: 'chỉ toạ độ tương đối 0–1');
      expect(def.points.length, lessThan(3), reason: 'mặc định làm thô ~5 km → các quán sát nhau gộp một chấm');
      expect(def.places, 4);

      final all = buildTripCard(s, const TripCardOptions(amounts: true, placeNames: true, preciseMap: true), zones, hideMoney: false);
      expect(all.total, s.total);
      expect(all.placeNames, containsAll(['Khách sạn Đồi Thông', 'Lẩu gà lá é']));
      expect(all.placeNames, isNot(contains('Nhà')), reason: 'vé online không mang tên địa chỉ nhà');
      expect(all.points.length, 3);
      final hidden = buildTripCard(s, const TripCardOptions(amounts: true), zones, hideMoney: true);
      expect(hidden.total, isNull, reason: 'đang ẩn số tiền → không xuất tiền dù đã chọn');
      final none = buildTripCard(
        s,
        const TripCardOptions(title: false, dates: false, stats: false, categories: false, diagram: false),
        zones,
        hideMoney: false,
      );
      expect([none.title, none.dateLabel, none.days, none.places], [null, null, null, null]);
      expect(none.points, isEmpty);
      expect(none.categories, isEmpty);
    });

    test('vùng riêng tư: nơi quen "Tên nhạy cảm" và vùng V3 được đánh dấu bị loại khỏi sơ đồ, tên, số địa điểm', () {
      store.setMeta('lastUserId', 'u1');
      final repo = TripsRepo(store, 'u1');
      final d = daLat(repo);
      final s = summarizeTrip(fin(), d.trip);
      final home = FavoritePlacesRepo(store, 'u1').create(name: 'Khách sạn Đồi Thông', lat: 11.9404, lng: 108.4583, sensitive: true);
      final regions = RegionsRepo(store, 'u1');
      final r = regions.save(MapRegion.circle(name: 'Quanh quán nướng', lat: 11.9416, lng: 108.4381, radiusM: 50));
      final pz = PrivateZonesRepo(store, 'u1')..setRegion(r.id, true);
      expect(PrivateZonesRepo(store, 'u2').regionIds(), isEmpty, reason: 'theo hồ sơ');
      final zones = PrivateZones.of(favorites: [home], regions: regions.all(), privateRegionIds: pz.regionIds());
      final card = buildTripCard(s, const TripCardOptions(placeNames: true, preciseMap: true), zones, hideMoney: false);
      expect(card.placeNames, isNot(contains('Khách sạn Đồi Thông')));
      expect(card.placeNames, isNot(contains('Quán nướng')));
      expect(card.placeNames, containsAll(['Lẩu gà lá é', 'Chợ Đà Lạt']));
      expect(card.hiddenByPrivacy, 2);
      expect(card.points.length, 1, reason: 'chỉ còn quán lẩu (cách quán nướng ~130 m, ngoài vùng 50 m)');
      expect(card.places, 2);
    });

    test('ảnh xuất: bỏ mọi metadata (tEXt / eXIf / tIME…), ảnh vẫn giải mã được', () {
      final im = img.Image(width: 4, height: 3)..textData = {'Comment': 'GPS 11.94,108.44', 'Author': 'LinTin'};
      final png = Uint8List.fromList(img.encodePng(im));
      final withExif = _insertChunk(png, 'eXIf', Uint8List.fromList(utf8.encode('GPS 11.94 108.44')));
      final withTime = _insertChunk(withExif, 'tIME', Uint8List.fromList([7, 234, 12, 23, 10, 0, 0]));
      expect(pngChunkTypes(withTime), containsAll(['tEXt', 'eXIf', 'tIME']));
      final clean = stripPngMetadata(withTime);
      expect(pngChunkTypes(clean).toSet(), {'IHDR', 'IDAT', 'IEND'});
      expect(utf8.decode(clean, allowMalformed: true), isNot(contains('11.94')));
      final back = img.decodePng(clean)!;
      expect((back.width, back.height), (4, 3));
      expect(() => stripPngMetadata(Uint8List.fromList([1, 2, 3])), throwsFormatException);
    });
  });

  group('Tài khoản / khách / ẩn tiền', () {
    test('chuyến đi theo tài khoản; khách chỉ trên máy, không tự chép sang tài khoản; meta hỏng → sao lưu', () {
      store.setMeta('lastUserId', 'u1');
      TripsRepo(store, 'u1').create(name: 'Của u1', start: DateTime(2026, 12, 1), end: DateTime(2026, 12, 2), currencyCode: 'VND');
      TripsRepo(store, null).create(name: 'Của khách', start: DateTime(2026, 12, 1), end: DateTime(2026, 12, 2), currencyCode: 'VND');
      expect(TripsRepo(store, 'u1').all().map((t) => t.name), ['Của u1']);
      expect(TripsRepo(store, 'u2').all(), isEmpty, reason: 'đổi tài khoản không thấy chuyến của người khác');
      expect(TripsRepo(store, '').all().map((t) => t.name), ['Của khách']);
      expect(store.all(E.trips).length, 1, reason: 'khách không qua bảng đồng bộ');
      expect(TripsRepo(store, 'u1').synced, isTrue);
      expect(TripsRepo(store, null).synced, isFalse);
      store.setMeta(TripsRepo.keyOf('guest'), '{hỏng');
      expect(TripsRepo(store, null).all(), isEmpty);
      expect(store.meta('${TripsRepo.keyOf('guest')}.bak'), '{hỏng');
    });

    test('giữ khoá lạ của bản mới hơn; ID lạ / quá giới hạn bị bỏ, không hỏng cả chuyến', () {
      final t = Trip.fromJson({
        'id': 't',
        'name': ' Huế ',
        'startDate': '2026-12-01',
        'endDate': '2026-11-30',
        'futureField': 1,
        'txIdsJson': jsonEncode([for (var i = 0; i < Trip.maxIds + 5; i++) 'id$i']),
        'visitsJson': jsonEncode([
          {'id': 'v', 'name': 'Đại Nội', 'lat': 16.47, 'lng': 107.58, 'note': 'mới'},
          {'id': 'x', 'name': 'Lỗi', 'lat': 0, 'lng': 0},
          {'name': 'thiếu id'},
        ]),
      })!;
      expect(t.name, 'Huế');
      expect(t.end, t.start, reason: 'ngày kết thúc trước ngày đầu → kẹp');
      expect(t.txIds.length, Trip.maxIds);
      expect(t.visits.length, 2);
      expect(t.visits[1].hasCoord, isFalse, reason: '(0,0) không thành toạ độ');
      expect(t.toRecord()['futureField'], 1);
      expect(t.visits.first.toJson()['note'], 'mới');
      expect(Trip.fromJson({'id': 't', 'name': 'x', 'startDate': 'hỏng', 'endDate': '2026-12-01'}), isNull);
    });
  });

  test('Đối chiếu 300.000 ₫ vẫn đúng; chuyến đi chứa đủ các khoản cũng ra 300.000 ₫, không đổi báo cáo', () {
    final at = DateTime(2026, 12, 10, 12);
    final a = tx(80000, at, lat: 21.0285, lng: 105.8542, name: 'Quán A');
    final b = tx(120000, at, lat: 21.0286, lng: 105.8543, name: 'Quán A');
    final far = tx(50000, at, lat: 10.7769, lng: 106.7009, name: 'Sài Gòn');
    final nameOnly = tx(30000, at, name: 'Chợ');
    final none = tx(20000, at);
    final inc = tx(999000, at, type: TxType.income, lat: 21.0285, lng: 105.8542);
    final trans = tx(777000, at, type: TxType.transfer);
    final del = tx(55000, at, lat: 21.0285, lng: 105.8542);
    store.remove(E.transactions, del.id);
    final q = ReportFilter(anchor: DateTime(2026, 12, 20));
    final e = ReportEngine(fin(), asOf: DateTime(2026, 12, 20, 22), owner: 'u1');
    final m = SpendMapModel.from(e.locations(q));
    expect(m.total, 300000);
    expect(m.unpinnedTotal, 50000);
    expect(m.pinnedTotal, 250000);
    final trip = Trip(
      id: 'r',
      name: 'Đối chiếu',
      start: DateTime(2026, 12, 10),
      end: DateTime(2026, 12, 10),
      txIds: [a.id, b.id, far.id, nameOnly.id, none.id, inc.id, trans.id, del.id, a.id],
      createdAt: DateTime(2026),
      updatedAt: DateTime(2026),
    );
    final s = summarizeTrip(fin(), trip);
    expect(s.total, 300000);
    expect(s.missing, 3, reason: 'thu, chuyển khoản, khoản đã xoá không được cộng');
    expect(tripReplay(fin(), s).through(0).total, 300000, reason: 'phát lại chuyến = tổng chuyến');
    ReportEngine.clearCache();
    expect(SpendMapModel.from(ReportEngine(fin(), asOf: DateTime(2026, 12, 20, 22), owner: 'u1').locations(q)).total, 300000);
  });

  test('Phát lại chuyến đi: vé đặt trước vào bước đầu, không thành điểm; bước cuối = tổng chuyến', () {
    store.setMeta('lastUserId', 'u1');
    final d = daLat(TripsRepo(store, 'u1'));
    final s = summarizeTrip(fin(), d.trip);
    final r = tripReplay(fin(), s);
    expect(r.steps, 6);
    expect(r.through(0).total, 1200000 + 800000);
    expect(r.through(r.steps - 1).total, s.total);
    expect(r.visibleThrough(r.steps - 1).map((x) => x.id), isNot(contains(d.ticket.id)));
    final h = tripReplay(fin(), s, unit: ReplayUnit.hour);
    expect(h.steps, 24);
    expect(h.events.single.id, d.market.id, reason: 'mặc định ngày cuối có chi TRONG chuyến');
  });
}

/// Tiện ích test: nhãn ngày dd/MM.
class Fmt2 {
  static List<String> days(List<TripDay> d) => [for (final x in d) '${x.day.day.toString().padLeft(2, '0')}/${x.day.month.toString().padLeft(2, '0')}'];
}

/// Chèn một chunk PNG ngay sau IHDR (giả lập ảnh có metadata).
Uint8List _insertChunk(Uint8List png, String type, Uint8List data) {
  final ihdrEnd = 8 + 12 + 13;
  final typeBytes = Uint8List.fromList(type.codeUnits);
  final len = ByteData(4)..setUint32(0, data.length);
  final crc = ByteData(4)..setUint32(0, getCrc32([...typeBytes, ...data]));
  return Uint8List.fromList([
    ...png.sublist(0, ihdrEnd),
    ...len.buffer.asUint8List(),
    ...typeBytes,
    ...data,
    ...crc.buffer.asUint8List(),
    ...png.sublist(ihdrEnd),
  ]);
}
