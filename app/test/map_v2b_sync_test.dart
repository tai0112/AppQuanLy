// Map V2b — đồng bộ nơi quen + mẫu ghi nhanh qua SyncEngine (plan §3.1, §3.3, §8). Máy chủ GIẢ làm đúng hợp đồng của
// SyncService.Places.cs (chủ sở hữu, revision, xoá thắng, gửi lại không xung đột, máy chủ cũ "unknown_entity"); hợp đồng thật
// được kiểm ở server/tests/LHT.Tests/FavoritePlaceSyncTests.cs. Không mạng thật, không GPS, dữ liệu giả.
import 'dart:convert';
import 'dart:io';

import 'package:dio/dio.dart' show CancelToken;
import 'package:flutter_test/flutter_test.dart';
import 'package:hive_ce/hive.dart';
import 'package:lht_money/data/api.dart';
import 'package:lht_money/data/local_store.dart';
import 'package:lht_money/data/logic.dart';
import 'package:lht_money/data/map/favorite_places.dart';
import 'package:lht_money/data/map/spend_map.dart';
import 'package:lht_money/data/models.dart';
import 'package:lht_money/data/report/report_engine.dart';
import 'package:lht_money/data/sync.dart';

/// Máy chủ giả: bản ghi theo (bảng, id) kèm chủ sở hữu + "rowversion" để kéo theo cursor.
class _Server {
  final rows = <String, Map<String, Map<String, dynamic>>>{};
  final ver = <String, int>{};
  var rv = 0;
  bool knowsPlaces = true;

  void _save(String entity, Map<String, dynamic> rec) {
    (rows[entity] ??= {})[rec['id'] as String] = rec;
    ver['$entity|${rec['id']}'] = ++rv;
  }

  static const _content = ['name', 'lat', 'lng', 'radiusM', 'icon', 'color', 'categoryId', 'sensitive', 'starred', 'aliasesJson', 'templatesJson'];
  static bool _same(Map a, Map b) => _content.every((k) => a[k] == b[k]) && (a['deletedAt'] == null) == (b['deletedAt'] == null);

  /// Trả về lý do từ chối (null = nhận).
  String? push(String user, String entity, Map<String, dynamic> data) {
    final id = data['id'] as String;
    final existing = rows[entity]?[id];
    if (existing != null && existing['userId'] != user) return 'forbidden';
    if (entity != E.favoritePlaces) {
      _save(entity, {...data, 'userId': user});
      return null;
    }
    if (!knowsPlaces) return 'unknown_entity';
    final sent = (data['revision'] as num?)?.toInt() ?? 0;
    final stored = (existing?['revision'] as num?)?.toInt() ?? 0;
    final deleting = data['deletedAt'] != null;
    var rec = {...data};
    if (existing != null) {
      if (existing['deletedAt'] != null) {
        if (deleting) return null;
        if (sent < stored) return 'conflict';
      } else if (deleting) {
        if (sent < stored) rec = {...existing, 'deletedAt': data['deletedAt']};
      } else if (sent < stored) {
        return _same(existing, data) ? null : 'conflict';
      }
    }
    _save(entity, {...rec, 'userId': user, 'revision': stored + 1});
    return null;
  }

  Map<String, dynamic> pull(String user, int after) {
    final changes = <String, List<Map<String, dynamic>>>{};
    for (final e in rows.entries) {
      if (e.key == E.favoritePlaces && !knowsPlaces) continue;
      for (final r in e.value.values) {
        if (r['userId'] == user && (ver['${e.key}|${r['id']}'] ?? 0) > after) (changes[e.key] ??= []).add(Map<String, dynamic>.from(r));
      }
    }
    return {'changes': changes, 'serverTime': '2026-12-23T00:00:00Z', 'cursor': 'rv1:$rv', 'hasMore': false};
  }

  Map<String, dynamic>? place(String id) => rows[E.favoritePlaces]?[id];
}

class _Api extends ApiClient {
  _Api(super.store, this.server, this.user);
  final _Server server;
  final String user;
  bool offline = false;
  final pushedPlaces = <Map<String, dynamic>>[];

  @override
  bool get isLoggedIn => true;

  @override
  Future<T> post<T>(String path, [Object? body]) async {
    if (offline) throw ApiException('Không kết nối được máy chủ', offline: true);
    final accepted = <String>[];
    final rejected = <Map<String, dynamic>>[];
    if (path == '/sync/push') {
      for (final c in ((body as Map)['changes'] as List).cast<Map>()) {
        final data = Map<String, dynamic>.from(c['data'] as Map);
        final entity = c['entity'] as String;
        if (entity == E.favoritePlaces) pushedPlaces.add(data);
        final reason = server.push(user, entity, data);
        if (reason == null) {
          accepted.add(data['id'] as String);
        } else {
          rejected.add({'entity': entity, 'id': data['id'], 'reason': reason});
        }
      }
    }
    return <String, dynamic>{'accepted': accepted, 'rejected': rejected, 'serverTime': '2026-12-23T00:00:00Z'} as T;
  }

  @override
  Future<T> get<T>(String path, {Map<String, dynamic>? query, CancelToken? cancelToken}) async {
    if (offline) throw ApiException('Không kết nối được máy chủ', offline: true);
    if (path != '/sync/pull') return <String, dynamic>{} as T;
    final cursor = query?['full'] == 'true' ? null : query?['cursor'] as String?;
    return server.pull(user, cursor == null ? 0 : int.parse(cursor.substring(4))) as T;
  }
}

typedef _Device = ({LocalStore store, _Api api, SyncEngine sync, FavoritePlacesRepo repo});

void main() {
  late Directory dir;
  late _Server server;

  setUp(() async {
    await Hive.close();
    dir = await Directory.systemTemp.createTemp('lht_map_v2b');
    server = _Server();
    ReportEngine.clearCache();
  });
  tearDown(() async {
    await Hive.close();
    try {
      dir.deleteSync(recursive: true);
    } catch (_) {}
  });

  /// Mở (hoặc mở lại) thiết bị [name] đăng nhập tài khoản [user]. Hive chỉ mở một thiết bị một lúc.
  Future<_Device> device(String name, {String user = 'u1', bool login = true}) async {
    await Hive.close();
    Hive.init('${dir.path}/$name');
    final s = LocalStore();
    await s.initForTest(filesDir: '${dir.path}/$name/f');
    if (login) s.setMeta('lastUserId', user);
    final api = _Api(s, server, user);
    return (store: s, api: api, sync: SyncEngine(s, api), repo: FavoritePlacesRepo(s, login ? user : null));
  }

  group('hai thiết bị offline', () {
    test('cùng đổi tên một nơi: máy đồng bộ trước thắng; máy sau nhận bản máy chủ, báo xung đột, không tự xung đột với chính mình', () async {
      var a = await device('a');
      final p = a.repo.create(name: 'Quán A', lat: 21.0285, lng: 105.8542);
      a.repo.save(
        a.repo
            .byId(p.id)!
            .copyWith(
              templates: [const QuickTemplate(id: 't1', amount: 35000, currencyCode: 'VND', label: 'Cà phê')],
            ),
      );
      await a.sync.sync();
      expect(server.place(p.id)!['revision'], 1);
      expect(a.repo.byId(p.id)!.revision, 1, reason: 'máy biết phiên bản máy chủ ngay sau khi được nhận');
      // Máy A sửa tiếp (không chờ kéo) → không tự xung đột.
      a.repo.save(a.repo.byId(p.id)!.copyWith(starred: true));
      await a.sync.sync();
      expect(server.place(p.id)!['revision'], 2);
      expect(server.place(p.id)!['starred'], isTrue);

      var b = await device('b');
      await b.sync.sync();
      expect(b.repo.byId(p.id)!.templates.single.amount, 35000, reason: 'mẫu ghi nhanh đi kèm nơi quen');
      // Cả hai offline cùng đổi tên.
      b.api.offline = true;
      b.repo.save(b.repo.byId(p.id)!.copyWith(name: 'Quán A (Hồ Gươm)'));
      await b.sync.sync();
      a = await device('a');
      a.api.offline = true;
      a.repo.save(a.repo.byId(p.id)!.copyWith(name: 'Quán A – cơ sở 1'));
      await a.sync.sync();
      a.api.offline = false;
      await a.sync.sync();
      expect(server.place(p.id)!['name'], 'Quán A – cơ sở 1');

      b = await device('b');
      await b.sync.sync();
      expect(b.repo.byId(p.id)!.name, 'Quán A – cơ sở 1', reason: 'máy sau lấy bản máy chủ, không ghi đè mù');
      expect(b.store.isDirty(E.favoritePlaces, p.id), isFalse);
      expect(b.repo.conflicts(), ['Quán A (Hồ Gươm)'], reason: 'báo người dùng thay đổi nào bị thay');
      b.repo.clearConflicts();
      expect(b.repo.conflicts(), isEmpty);
      // Sau xung đột, máy B sửa tiếp bình thường.
      b.repo.save(b.repo.byId(p.id)!.copyWith(radiusM: 80));
      await b.sync.sync();
      expect(server.place(p.id)!['radiusM'], 80);
      expect(server.place(p.id)!['name'], 'Quán A – cơ sở 1');
    });

    test('một máy xoá, máy kia sửa bản cũ: xoá thắng ở cả hai máy; giao dịch không bị đụng', () async {
      var a = await device('a');
      final accId = a.store.put(E.accounts, {'name': 'Ví', 'type': 1, 'currencyCode': 'VND', 'openingBalance': 0})['id'];
      final txId =
          a.store.put(E.transactions, {
                'type': 1,
                'amount': 45000,
                'currencyCode': 'VND',
                'accountId': accId,
                'occurredAt': '2026-12-20T12:00:00+07:00',
                'location': 'Quán B',
                'latitude': 21.03,
                'longitude': 105.80,
              })['id']
              as String;
      final p = a.repo.create(name: 'Quán B', lat: 21.03, lng: 105.80);
      await a.sync.sync();
      var b = await device('b');
      await b.sync.sync();
      b.api.offline = true;
      b.repo.save(b.repo.byId(p.id)!.copyWith(name: 'Quán B mới'));
      await b.sync.sync();

      a = await device('a');
      a.repo.remove(p.id);
      await a.sync.sync();
      expect(server.place(p.id)!['deletedAt'], isNotNull);

      b = await device('b');
      await b.sync.sync();
      expect(b.repo.byId(p.id), isNull, reason: 'sửa bản cũ không hồi sinh nơi đã xoá');
      expect(b.repo.all(includeDeleted: true).single.deleted, isTrue);
      expect(b.store.get(E.transactions, txId)!['location'], 'Quán B', reason: 'giao dịch giữ bản chụp tên / toạ độ');
    });

    test('một máy đổi tên, máy kia (bản cũ) xoá: xoá được nhận, bia mộ giữ tên mới nhất', () async {
      var a = await device('a');
      final p = a.repo.create(name: 'Quán C');
      await a.sync.sync();
      var b = await device('b');
      await b.sync.sync();
      b.api.offline = true;
      b.repo.remove(p.id);
      await b.sync.sync();
      a = await device('a');
      a.repo.save(a.repo.byId(p.id)!.copyWith(name: 'Quán C mới'));
      await a.sync.sync();
      b = await device('b');
      await b.sync.sync();
      expect(server.place(p.id)!['deletedAt'], isNotNull);
      expect(server.place(p.id)!['name'], 'Quán C mới');
      a = await device('a');
      await a.sync.sync();
      expect(a.repo.byId(p.id), isNull, reason: 'máy kia xoá theo khi kéo về');
    });
  });

  test('máy chủ cũ chưa biết bảng (unknown_entity): giữ chờ, không gửi lại trong phiên, không chặn đăng xuất; máy chủ mới → đẩy lên', () async {
    server.knowsPlaces = false;
    final a = await device('a');
    final p = a.repo.create(name: 'Quán D');
    await a.sync.sync();
    expect(a.store.isDirty(E.favoritePlaces, p.id), isTrue, reason: 'không bỏ sau khi bị từ chối');
    expect(a.sync.pending, a.store.dirtyCount() - 1, reason: 'không tính là thay đổi chờ gửi (đăng xuất không bị chặn mãi)');
    final sent = a.api.pushedPlaces.length;
    await a.sync.sync();
    await a.sync.sync();
    expect(a.api.pushedPlaces.length, sent, reason: 'không gửi lại liên tục trong phiên');
    expect(a.repo.byId(p.id)!.name, 'Quán D');
    // Máy chủ đã cập nhật (deploy API) → phiên mới gửi lên.
    server.knowsPlaces = true;
    a.sync.resetSession();
    await a.sync.sync();
    expect(server.place(p.id)!['name'], 'Quán D');
    expect(a.store.isDirty(E.favoritePlaces, p.id), isFalse);
  });

  test('Id nơi quen của tài khoản khác: máy chủ từ chối, không ghi đè; bản trên máy bị bỏ', () async {
    final other = await device('o', user: 'u2');
    final p = other.repo.create(name: 'Nhà riêng u2');
    await other.sync.sync();
    final me = await device('m');
    me.store.put(E.favoritePlaces, {...p.copyWith(name: 'Chiếm', revision: 99).toRecord(), '_owner': 'u1'});
    await me.sync.sync();
    expect(server.place(p.id)!['name'], 'Nhà riêng u2');
    expect(server.place(p.id)!['userId'], 'u2');
    expect(me.repo.byId(p.id), isNull);
    expect(me.store.isDirty(E.favoritePlaces, p.id), isFalse);
  });

  group('nhập dữ liệu V2a đúng một lần', () {
    String legacy(List<Map<String, dynamic>> items) => jsonEncode({'v': 1, 'items': items});
    Map<String, dynamic> item(String id, String name, {String? deletedAt}) => {
      'id': id,
      'name': name,
      'lat': 21.0,
      'lng': 105.8,
      'templates': [
        {'id': 't-$id', 'amount': 30000, 'currencyCode': 'VND'},
      ],
      'createdAt': '2026-12-01T00:00:00Z',
      'deletedAt': ?deletedAt,
    };

    test('tài khoản: nhập một lần rồi đẩy lên; chạy lại / meta đổi không nhập lại; nơi đã xoá không nhập', () async {
      final a = await device('a');
      a.store.setMeta(
        FavoritePlacesRepo.keyOf('u1'),
        legacy([item('p1', 'Quán cũ 1'), item('p2', 'Quán cũ 2'), item('p3', 'Đã xoá', deletedAt: '2026-12-05T00:00:00Z')]),
      );
      await a.sync.sync();
      expect(server.place('p1')!['name'], 'Quán cũ 1');
      expect(jsonDecode(server.place('p2')!['templatesJson'] as String), hasLength(1));
      expect(server.place('p3'), isNull);
      expect(a.store.meta(FavoritePlacesRepo.importedKeyOf('u1')), isNotNull);
      expect(a.store.meta(FavoritePlacesRepo.keyOf('u1')), isNotNull, reason: 'meta V2a giữ nguyên để quay lui');
      // Xoá một nơi rồi chạy lại: không hồi sinh từ meta cũ.
      a.repo.remove('p1');
      a.store.setMeta(FavoritePlacesRepo.keyOf('u1'), legacy([item('p1', 'Quán cũ 1'), item('p9', 'Thêm sau')]));
      expect(FavoritePlacesRepo.importLegacy(a.store, 'u1'), 0);
      await a.sync.sync();
      expect(a.repo.byId('p1'), isNull);
      expect(a.repo.byId('p9'), isNull);
      expect(server.place('p1')!['deletedAt'], isNotNull);
    });

    test('dữ liệu khách KHÔNG nhập vào tài khoản; chỉ nhập cho đúng tài khoản đang đăng nhập', () async {
      final g = await device('g', login: false);
      g.repo.create(name: 'Nhà khách');
      expect(g.store.meta(FavoritePlacesRepo.keyOf('guest')), isNotNull);
      expect(g.store.all(E.favoritePlaces), isEmpty, reason: 'khách không dùng bảng đồng bộ');
      // Meta V2a của tài khoản khác còn sót: không nhập dưới phiên u1.
      g.store.setMeta(FavoritePlacesRepo.keyOf('u2'), legacy([item('x2', 'Của u2')]));
      // Đăng nhập u1 trên máy này.
      g.store.setMeta('lastUserId', 'u1');
      await g.sync.sync();
      final u1 = FavoritePlacesRepo(g.store, 'u1');
      expect(u1.all(), isEmpty);
      expect(server.rows[E.favoritePlaces] ?? const {}, isEmpty, reason: 'không đẩy dữ liệu khách / tài khoản khác lên');
      expect(FavoritePlacesRepo.importLegacy(g.store, 'u2'), 0, reason: 'u2 không phải tài khoản đang đăng nhập');
      expect(FavoritePlacesRepo(g.store, null).all().single.name, 'Nhà khách', reason: 'khách vẫn giữ trên máy');
    });
  });

  test('đăng xuất + đổi tài khoản: đẩy nốt rồi xoá trên máy; tài khoản mới chỉ thấy nơi quen của mình', () async {
    final a = await device('a');
    final p = a.repo.create(name: 'Quán u1');
    expect(a.sync.pending, greaterThan(0));
    // Như Session.logout: đẩy nốt (thêm tối đa 2 lượt cho bản ghi mặc định sinh trong lượt đồng bộ) rồi mới xoá.
    await a.sync.flush();
    for (var i = 0; i < 2 && a.sync.pending > 0; i++) {
      await a.sync.sync();
    }
    expect(server.place(p.id)!['name'], 'Quán u1');
    expect(a.sync.pending, 0);
    a.sync.resetSession();
    await a.store.wipe(); // Session.logout / đổi tài khoản
    expect(a.repo.all(), isEmpty);

    final u2Place = server.rows[E.favoritePlaces]!.length; // chỉ có của u1
    expect(u2Place, 1);
    final b = await device('a', user: 'u2'); // cùng máy, tài khoản u2
    b.repo.create(name: 'Quán u2');
    await b.sync.sync();
    expect(b.repo.all().map((x) => x.name), ['Quán u2']);
    expect(FavoritePlacesRepo(b.store, 'u1').all(), isEmpty);
    // u1 đăng nhập lại ở máy khác → kéo đúng của mình.
    final c = await device('c');
    await c.sync.sync();
    expect(c.repo.all().map((x) => x.name), ['Quán u1']);
  });

  test('đối chiếu 300.000 ₫ (plan §8) trên máy thứ hai sau đồng bộ: nơi quen không đổi tổng', () async {
    final a = await device('a');
    final s = a.store;
    s.put(E.appSettings, {'baseCurrencyCode': 'VND', 'financeMonthStartDay': 1});
    s.put(E.currencies, {'code': 'VND', 'name': 'VND', 'symbol': '₫', 'decimals': 0, 'isBase': true});
    final acc = s.put(E.accounts, {'name': 'Ví', 'type': AccType.cash, 'currencyCode': 'VND', 'openingBalance': 0, 'includeInTotal': true})['id'];
    final acc2 = s.put(E.accounts, {'name': 'Ví 2', 'type': AccType.cash, 'currencyCode': 'VND', 'openingBalance': 0})['id'];
    final food = s.put(E.categories, {'name': 'Ăn uống', 'type': TxType.expense})['id'];
    String tx(double amount, {int type = TxType.expense, double? lat, double? lng, String? name, Object? to}) =>
        s.put(E.transactions, {
              'type': type,
              'amount': amount,
              'currencyCode': 'VND',
              'accountId': acc,
              'toAccountId': to,
              'categoryId': type == TxType.transfer ? null : food,
              'occurredAt': DateTime(2026, 12, 10, 12).toIso8601String(),
              'location': name,
              'latitude': lat,
              'longitude': lng,
            })['id']
            as String;
    tx(80000, lat: 21.02850, lng: 105.85420, name: 'Quán phở');
    tx(120000, lat: 21.02870, lng: 105.85440, name: 'Quán phở');
    tx(50000, lat: 10.77600, lng: 106.70100, name: 'Cà phê');
    tx(30000, name: 'Chợ');
    tx(20000);
    tx(9000000, type: TxType.income, lat: 21.0285, lng: 105.8542, name: 'Quán phở');
    tx(70000, type: TxType.transfer, to: acc2, lat: 21.0285, lng: 105.8542, name: 'Quán phở');
    s.remove(E.transactions, tx(60000, lat: 21.0285, lng: 105.8542, name: 'Quán phở'));
    final pho = a.repo.create(name: 'Quán phở', lat: 21.02850, lng: 105.85420, radiusM: 60);
    final cafe = a.repo.create(name: 'Cà phê', lat: 10.77600, lng: 106.70100);
    final cho = a.repo.create(name: 'Chợ');
    await a.sync.sync();

    final b = await device('b');
    await b.sync.sync();
    ReportEngine.clearCache();
    final asOf = DateTime(2026, 12, 20, 10);
    final f = Finance(b.store);
    final r = ReportEngine(f, asOf: asOf, owner: 'u1').locations(ReportFilter(anchor: asOf));
    final m = SpendMapModel.from(r);
    expect(r.total, 300000);
    expect(m.pinnedTotal, 250000);
    expect(m.unpinnedTotal, 50000);
    final by = assignToPlaces(f.transactions, b.repo.all());
    double sum(String id) => (by[id] ?? const []).fold(0.0, (s, t) => s + t.amount);
    expect(sum(pho.id), 200000, reason: 'thu / chuyển khoản / đã xoá không cộng');
    expect(sum(cafe.id), 50000);
    expect(sum(cho.id), 30000);
    final ids = [for (final l in by.values) ...l.map((t) => t.id)];
    expect(ids.toSet().length, ids.length, reason: 'mỗi khoản thuộc tối đa một nơi');
  });
}
