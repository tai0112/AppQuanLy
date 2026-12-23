// Map V4 — đồng bộ chuyến đi qua SyncEngine (cùng mẫu V2b). Máy chủ GIẢ làm đúng hợp đồng của SyncService.Trips.cs (chủ sở hữu,
// revision, xoá thắng, gửi lại không xung đột, máy chủ cũ "unknown_entity"); hợp đồng thật kiểm ở
// server/tests/LHT.Tests/TripSyncTests.cs. Không mạng thật, không GPS, dữ liệu giả.
import 'dart:io';

import 'package:dio/dio.dart' show CancelToken;
import 'package:flutter_test/flutter_test.dart';
import 'package:hive_ce/hive.dart';
import 'package:lht_money/data/api.dart';
import 'package:lht_money/data/local_store.dart';
import 'package:lht_money/data/logic.dart';
import 'package:lht_money/data/map/trips.dart';
import 'package:lht_money/data/report/report_engine.dart';
import 'package:lht_money/data/sync.dart';

class _Server {
  final rows = <String, Map<String, Map<String, dynamic>>>{};
  final ver = <String, int>{};
  var rv = 0;
  bool knowsTrips = true;

  void _save(String entity, Map<String, dynamic> rec) {
    (rows[entity] ??= {})[rec['id'] as String] = rec;
    ver['$entity|${rec['id']}'] = ++rv;
  }

  static const _content = [
    'name',
    'startDate',
    'endDate',
    'budget',
    'dailyBudget',
    'currencyCode',
    'txIdsJson',
    'excludedIdsJson',
    'remoteIdsJson',
    'visitsJson',
    'regionJson',
  ];
  static bool _same(Map a, Map b) => _content.every((k) => a[k] == b[k]) && (a['deletedAt'] == null) == (b['deletedAt'] == null);

  String? push(String user, String entity, Map<String, dynamic> data) {
    final id = data['id'] as String;
    final existing = rows[entity]?[id];
    if (existing != null && existing['userId'] != user) return 'forbidden';
    if (entity != E.trips) {
      _save(entity, {...data, 'userId': user});
      return null;
    }
    if (!knowsTrips) return 'unknown_entity';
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
      if (e.key == E.trips && !knowsTrips) continue;
      for (final r in e.value.values) {
        if (r['userId'] == user && (ver['${e.key}|${r['id']}'] ?? 0) > after) (changes[e.key] ??= []).add(Map<String, dynamic>.from(r));
      }
    }
    return {'changes': changes, 'serverTime': '2026-12-23T00:00:00Z', 'cursor': 'rv1:$rv', 'hasMore': false};
  }

  Map<String, dynamic>? trip(String id) => rows[E.trips]?[id];
}

class _Api extends ApiClient {
  _Api(super.store, this.server, this.user);
  final _Server server;
  final String user;
  bool offline = false;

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

typedef _Device = ({LocalStore store, _Api api, SyncEngine sync, TripsRepo repo});

void main() {
  late Directory dir;
  late _Server server;

  setUp(() async {
    await Hive.close();
    dir = await Directory.systemTemp.createTemp('lht_map_v4_sync');
    server = _Server();
    ReportEngine.clearCache();
  });
  tearDown(() async {
    await Hive.close();
    try {
      dir.deleteSync(recursive: true);
    } catch (_) {}
  });

  Future<_Device> device(String name, {String user = 'u1'}) async {
    await Hive.close();
    Hive.init('${dir.path}/$name');
    final s = LocalStore();
    await s.initForTest(filesDir: '${dir.path}/$name/f');
    s.setMeta('lastUserId', user);
    final api = _Api(s, server, user);
    return (store: s, api: api, sync: SyncEngine(s, api), repo: TripsRepo(s, user));
  }

  test('hai máy sửa cùng chuyến khi offline: máy đồng bộ trước thắng; máy sau lấy bản máy chủ, báo xung đột; sửa liên tiếp không tự xung đột', () async {
    var a = await device('a');
    final t = a.repo.create(name: 'Đà Lạt', start: DateTime(2026, 11, 28), end: DateTime(2026, 12, 3), currencyCode: 'VND', txIds: ['tx-1']);
    await a.sync.sync();
    expect(server.trip(t.id)!['revision'], 1);
    a.repo.save(a.repo.byId(t.id)!.copyWith(budget: () => 3000000));
    await a.sync.sync();
    expect(server.trip(t.id)!['revision'], 2, reason: 'sửa liên tiếp trên cùng máy không tự xung đột');

    var b = await device('b');
    await b.sync.sync();
    expect(b.repo.byId(t.id)!.budget, 3000000);
    b.api.offline = true;
    b.repo.save(b.repo.byId(t.id)!.copyWith(name: 'Đà Lạt 2026'));
    await b.sync.sync();
    a = await device('a');
    a.api.offline = true;
    a.repo.save(a.repo.byId(t.id)!.withAdded(['tx-2']));
    await a.sync.sync();
    a.api.offline = false;
    await a.sync.sync();
    expect(server.trip(t.id)!['txIdsJson'], '["tx-1","tx-2"]');

    b = await device('b');
    await b.sync.sync();
    expect(b.repo.byId(t.id)!.name, 'Đà Lạt', reason: 'máy sau lấy bản máy chủ, không ghi đè mù');
    expect(b.repo.byId(t.id)!.txIds, ['tx-1', 'tx-2']);
    expect(b.store.isDirty(E.trips, t.id), isFalse);
    expect(b.repo.conflicts(), ['Đà Lạt 2026']);
    b.repo.clearConflicts();
    b.repo.save(b.repo.byId(t.id)!.copyWith(name: 'Đà Lạt 2026'));
    await b.sync.sync();
    expect(server.trip(t.id)!['name'], 'Đà Lạt 2026');
  });

  test('xoá mềm thắng: máy khác sửa bản cũ không hồi sinh; giao dịch liên kết không bị đụng', () async {
    var a = await device('a');
    final accId = a.store.put(E.accounts, {'name': 'Ví', 'type': 1, 'currencyCode': 'VND', 'openingBalance': 0})['id'] as String;
    final txId =
        a.store.put(E.transactions, {'type': 1, 'amount': 85000, 'currencyCode': 'VND', 'accountId': accId, 'occurredAt': '2026-11-29T12:00:00+07:00'})['id']
            as String;
    final t = a.repo.create(name: 'Huế', start: DateTime(2026, 11, 28), end: DateTime(2026, 11, 30), currencyCode: 'VND', txIds: [txId]);
    await a.sync.sync();
    var b = await device('b');
    await b.sync.sync();
    expect(b.repo.byId(t.id)!.txIds, [txId]);
    b.api.offline = true;
    b.repo.save(b.repo.byId(t.id)!.copyWith(name: 'Huế cũ'));
    await b.sync.sync();

    a = await device('a');
    a.repo.remove(t.id);
    await a.sync.sync();
    expect(server.trip(t.id)!['deletedAt'], isNotNull);
    expect(server.rows[E.transactions]![txId]!['deletedAt'], isNull);

    b = await device('b');
    b.api.offline = false;
    await b.sync.sync();
    await b.sync.sync();
    expect(b.repo.byId(t.id), isNull, reason: 'xoá thắng, không hồi sinh');
    expect(server.trip(t.id)!['deletedAt'], isNotNull);
    expect(Finance(b.store).transactions.map((x) => x.id), contains(txId), reason: 'gỡ chuyến đi không xoá giao dịch');
  });

  test('máy chủ cũ (unknown_entity): giữ chờ, không gửi lại trong phiên; ĐĂNG XUẤT phải hỏi (không âm thầm mất); máy chủ mới → đẩy lên', () async {
    server.knowsTrips = false;
    final a = await device('a');
    final t = a.repo.create(name: 'Sa Pa', start: DateTime(2026, 12, 1), end: DateTime(2026, 12, 2), currencyCode: 'VND');
    await a.sync.sync();
    expect(a.store.isDirty(E.trips, t.id), isTrue);
    expect(a.sync.pending, a.store.dirtyCount() - 1, reason: 'biểu tượng đồng bộ không kẹt "đang chờ"');
    expect(a.sync.pendingForLogout, a.sync.pending + 1, reason: 'đăng xuất phải hỏi trước khi xoá chuyến đi chưa lên máy chủ');
    server.knowsTrips = true;
    a.sync.resetSession();
    await a.sync.sync();
    expect(server.trip(t.id)!['name'], 'Sa Pa');
    expect(a.sync.pendingForLogout, 0);
  });

  test('Id chuyến đi của tài khoản khác: máy chủ từ chối, bản trên máy bị bỏ; tài khoản khác không kéo được', () async {
    final a = await device('a');
    final t = a.repo.create(name: 'Của A', start: DateTime(2026, 12, 1), end: DateTime(2026, 12, 1), currencyCode: 'VND');
    await a.sync.sync();
    final b = await device('b', user: 'u2');
    b.store.put(E.trips, {...a.repo.byId(t.id)!.copyWith(name: 'Chiếm').toRecord(), 'revision': 99, '_owner': 'u2'});
    await b.sync.sync();
    expect(server.trip(t.id)!['name'], 'Của A');
    expect(b.repo.all(), isEmpty);
    expect(TripsRepo(b.store, 'u2').all(), isEmpty);
  });
}
