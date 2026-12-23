// Đồng bộ toạ độ giao dịch (plan §2, §8): sửa rồi xoá vị trí khi offline → lượt đẩy gửi đúng trạng thái cuối (cả 3 trường null),
// kéo về bản máy chủ không làm toạ độ cũ sống lại; thiết bị khác nhận đúng toạ độ / trạng thái đã xoá. Máy chủ giả, không mạng thật.
import 'dart:io';

import 'package:dio/dio.dart' show CancelToken;
import 'package:flutter_test/flutter_test.dart';
import 'package:hive_ce/hive.dart';
import 'package:lht_money/data/api.dart';
import 'package:lht_money/data/local_store.dart';
import 'package:lht_money/data/sync.dart';

/// Máy chủ giả tối giản: giữ bản ghi giao dịch theo id (thay nguyên bản như SetValues phía server), trả lại khi kéo.
class _Server {
  final txns = <String, Map<String, dynamic>>{};
  var rev = 0;
}

class _Api extends ApiClient {
  _Api(super.store, this.server);
  final _Server server;
  bool offline = false;
  final pushed = <Map<String, dynamic>>[];

  @override
  bool get isLoggedIn => true;

  @override
  Future<T> post<T>(String path, [Object? body]) async {
    if (offline) throw ApiException('Không kết nối được máy chủ', offline: true);
    final accepted = <String>[];
    if (path == '/sync/push') {
      for (final c in ((body as Map)['changes'] as List).cast<Map>()) {
        final data = Map<String, dynamic>.from(c['data'] as Map);
        if (c['entity'] == E.transactions) {
          pushed.add(data);
          server.txns[data['id'] as String] = {...data, 'updatedAt': '2026-12-23T00:00:${(++server.rev).toString().padLeft(2, '0')}Z'};
        }
        accepted.add(data['id'] as String);
      }
    }
    return <String, dynamic>{'accepted': accepted, 'rejected': <dynamic>[]} as T;
  }

  @override
  Future<T> get<T>(String path, {Map<String, dynamic>? query, CancelToken? cancelToken}) async {
    if (offline) throw ApiException('Không kết nối được máy chủ', offline: true);
    if (path != '/sync/pull') return <String, dynamic>{} as T;
    return <String, dynamic>{
      'changes': {
        'transactions': [for (final t in server.txns.values) Map<String, dynamic>.from(t)],
      },
      'serverTime': '2026-12-23T00:01:00Z',
      'cursor': 'rv1:${server.rev}',
      'hasMore': false,
    } as T;
  }
}

void main() {
  late Directory dir;
  late _Server server;

  setUp(() async {
    await Hive.close();
    dir = await Directory.systemTemp.createTemp('lht_map_sync');
    server = _Server();
  });
  tearDown(() async {
    await Hive.close();
    try {
      dir.deleteSync(recursive: true);
    } catch (_) {}
  });

  Future<(LocalStore, _Api, SyncEngine)> device(String name) async {
    await Hive.close();
    Hive.init('${dir.path}/$name');
    final s = LocalStore();
    await s.initForTest(filesDir: '${dir.path}/$name/f');
    s.setMeta('lastUserId', 'u1');
    final api = _Api(s, server);
    return (s, api, SyncEngine(s, api));
  }

  test('sửa rồi xoá vị trí khi offline → đẩy trạng thái cuối (null cả 3 trường), kéo về không sống lại; máy khác nhận đúng', () async {
    final (store, api, sync) = await device('a');
    final accId = store.put(E.accounts, {'name': 'Ví thử', 'type': 1, 'currencyCode': 'VND', 'openingBalance': 0})['id'];
    final id =
        store.put(E.transactions, {
              'type': 1,
              'amount': 50000,
              'currencyCode': 'VND',
              'accountId': accId,
              'occurredAt': '2026-12-20T12:00:00+07:00',
              'location': 'Quán thử',
              'latitude': 21.0285,
              'longitude': 105.8542,
            })['id']
            as String;
    await sync.sync();
    expect(server.txns[id]!['latitude'], 21.0285);

    // Offline: đổi điểm rồi bỏ hẳn vị trí (đúng như form ghi: location / latitude / longitude = null).
    api.offline = true;
    store.put(E.transactions, {'id': id, 'location': 'Chỗ khác', 'latitude': 10.77, 'longitude': 106.70});
    store.put(E.transactions, {'id': id, 'location': null, 'latitude': null, 'longitude': null});
    await sync.sync();
    expect(store.isDirty(E.transactions, id), isTrue, reason: 'chưa gửi được thì vẫn chờ đồng bộ');

    api.offline = false;
    api.pushed.clear();
    await sync.sync();
    final sent = api.pushed.where((p) => p['id'] == id).last;
    expect(sent.containsKey('latitude'), isTrue, reason: 'trường null vẫn được gửi để máy chủ xoá');
    expect(sent['location'], isNull);
    expect(sent['latitude'], isNull);
    expect(sent['longitude'], isNull);
    expect(server.txns[id]!['latitude'], isNull);

    // Lượt kéo sau: không có toạ độ cũ quay lại.
    await sync.sync(forceFull: true);
    final local = store.get(E.transactions, id)!;
    expect(local['location'], isNull);
    expect(local['latitude'], isNull);
    expect(local['longitude'], isNull);

    // Đăng nhập trên thiết bị khác: kéo toàn bộ → đúng trạng thái cuối.
    final (store2, _, sync2) = await device('b');
    await sync2.sync(forceFull: true);
    final other = store2.get(E.transactions, id)!;
    expect(other['latitude'], isNull);
    expect(other['location'], isNull);
  });

  test('toạ độ (kể cả một trục = 0) đi qua đẩy / kéo nguyên vẹn', () async {
    final (store, _, sync) = await device('c');
    final accId = store.put(E.accounts, {'name': 'Ví thử', 'type': 1, 'currencyCode': 'VND', 'openingBalance': 0})['id'];
    final id =
        store.put(E.transactions, {
              'type': 1,
              'amount': 1000,
              'currencyCode': 'VND',
              'accountId': accId,
              'occurredAt': '2026-12-20T12:00:00+07:00',
              'location': 'Xích đạo',
              'latitude': 0.0,
              'longitude': 32.5825,
            })['id']
            as String;
    await sync.sync();
    final (store2, _, sync2) = await device('d');
    await sync2.sync(forceFull: true);
    final r = store2.get(E.transactions, id)!;
    expect(r['latitude'], 0.0);
    expect(r['longitude'], 32.5825);
    expect(r['location'], 'Xích đạo');
  });
}
