// Map V5 — dữ liệu địa điểm chia sẻ: làm tròn theo mức chính xác, vùng riêng tư, kho RAM dọn theo sự kiện quyền
// (thu hồi / rời nhóm / đổi vai trò / chặn / kết nối lại / đổi tài khoản), gọi API đúng tuyến, menu tin địa điểm.
import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hive_ce/hive.dart';
import 'package:lht_money/data/local_store.dart';
import 'package:lht_money/data/map/favorite_places.dart';
import 'package:lht_money/data/map/regions.dart';
import 'package:lht_money/data/map/shared_places.dart';
import 'package:lht_money/data/map/trip_share.dart' show PrivateZones, PrivateZonesRepo;
import 'package:lht_money/data/realtime.dart';
import 'package:lht_money/features/chat_actions.dart';
import 'package:lht_money/features/chat_room.dart' show messagePreview;
import 'package:lht_money/providers.dart';

/// Máy chủ giả cho /shared-places: ghi lại request, trả theo bảng [places] / [status].
class _Api implements HttpClientAdapter {
  final calls = <String>[];
  final bodies = <String, Object?>{};
  final places = <String, Map<String, dynamic>>{};
  final status = <String, int>{};
  List<Map<String, dynamic>> friendMap = [];
  Completer<void>? gate;

  @override
  Future<ResponseBody> fetch(RequestOptions o, Stream<Uint8List>? requestStream, Future<void>? cancelFuture) async {
    final path = o.uri.path.replaceFirst('/api/v1', '');
    calls.add('${o.method} $path');
    bodies['${o.method} $path'] = o.data;
    if (gate != null) await gate!.future;
    var code = status[path] ?? 200;
    Object? data;
    final seg = path.split('/');
    if (path == '/shared-places/friends-map') {
      data = friendMap;
    } else if (o.method == 'POST' && path.startsWith('/shared-places/conversations/') && seg.length == 5) {
      final b = (o.data as Map).cast<String, dynamic>();
      final kind = switch (seg[4]) {
        'meeting' => SharedKind.meeting,
        'vote' => SharedKind.vote,
        _ => SharedKind.pin,
      };
      final sp = {...b, 'id': b['id'], 'kind': kind, 'ownerId': 'me', 'conversationId': seg[3], 'messageId': 'm-${b['id']}', 'canManage': true};
      data = {'id': 'm-${b['id']}', 'conversationId': seg[3], 'senderId': 'me', 'type': 4, 'content': '📍 fallback', 'sharedPlace': sp};
    } else if (o.method == 'GET' && seg.length == 3) {
      final p = places[seg[2]];
      if (p == null) code = 404;
      data = p;
    } else {
      data = true;
    }
    return ResponseBody.fromString(
      jsonEncode({
        'success': code == 200,
        'data': code == 200 ? data : null,
        'error': code == 200 ? null : {'code': code == 404 ? 'NOT_FOUND' : 'FORBIDDEN', 'message': 'Không có quyền'},
      }),
      code,
      headers: {
        Headers.contentTypeHeader: ['application/json'],
      },
    );
  }

  @override
  void close({bool force = false}) {}
}

Map<String, dynamic> _sp(
  String id, {
  int kind = SharedKind.pin,
  String conv = 'c1',
  String owner = 'u2',
  String? msg,
  String updatedAt = '2026-12-24T01:00:00Z',
}) => {
  'id': id,
  'kind': kind,
  'ownerId': owner,
  'conversationId': conv,
  'messageId': msg ?? 'm-$id',
  'name': 'Quán $id',
  'latitude': 21.02851,
  'longitude': 105.85421,
  'precision': 1,
  'updatedAt': updatedAt,
};

void main() {
  late LocalStore store;
  late _Api api;
  late SharedPlacesStore sp;

  setUpAll(() async {
    final dir = await Directory.systemTemp.createTemp('lht_map_v5_data');
    Hive.init(dir.path);
  });

  setUp(() async {
    store = LocalStore();
    await store.initForTest(filesDir: '${Directory.systemTemp.path}/lht_map_v5_f');
    services = Services.forTest(store);
    services.api.saveTokens({
      'accessToken': 'a',
      'refreshToken': 'r',
      'user': {'id': 'me', 'displayName': 'Tôi'},
    });
    services.session.updateUser({'id': 'me', 'displayName': 'Tôi'});
    api = _Api();
    services.api.testAdapter = api;
    sp = SharedPlacesStore(services.api, services.session, services.realtime);
  });

  tearDown(() => sp.dispose());

  group('Làm tròn & vùng riêng tư', () {
    test('D01 chính xác 5 chữ số, gần đúng 2 chữ số (~1 km), giữ dấu; body gửi đi đã làm tròn', () {
      expect(roundCoord(21.0285123, PlacePrecision.exact), 21.02851);
      expect(roundCoord(21.0285123, PlacePrecision.approximate), 21.03);
      expect(roundCoord(-33.86789, PlacePrecision.approximate), -33.87);
      const d = PlaceDraft(name: 'Nhà hàng', lat: 21.0285123, lng: 105.8542199);
      expect(d.toJson(), {'name': 'Nhà hàng', 'address': null, 'latitude': 21.02851, 'longitude': 105.85422, 'precision': 1});
      final a = d.withPrecision(PlacePrecision.approximate).toJson();
      expect([a['latitude'], a['longitude'], a['precision']], [21.03, 105.85, 2]);
      expect(const PlaceDraft(name: 'Chỉ tên').toJson()['latitude'], isNull);
    });

    test('D02 điểm / tên trong vùng riêng tư (nơi quen nhạy cảm, vùng đánh dấu) bị chặn; ngoài vùng thì được', () {
      final fav = FavoritePlacesRepo(store, 'me').create(name: 'Nhà riêng', lat: 21.0285, lng: 105.8542, sensitive: true);
      FavoritePlacesRepo(store, 'me').create(name: 'Quán quen', lat: 21.05, lng: 105.80);
      final regions = RegionsRepo(store, 'me');
      final r = regions.save(MapRegion.circle(name: 'Khu cơ quan', lat: 10.7769, lng: 106.7009, radiusM: 300));
      final pz = PrivateZonesRepo(store, 'me')..setRegion(r.id, true);
      final zones = privateZonesOf(FavoritePlacesRepo(store, 'me'), regions, pz.regionIds());
      expect(zones.places.map((p) => p.id), [fav.id], reason: 'chỉ nơi quen nhạy cảm');
      expect(privateZoneIssue(const PlaceDraft(name: 'Gần nhà', lat: 21.02855, lng: 105.85425), zones), contains('vùng riêng tư'));
      expect(privateZoneIssue(const PlaceDraft(name: 'Cơ quan', lat: 10.7770, lng: 106.7010), zones), contains('vùng riêng tư'));
      expect(privateZoneIssue(const PlaceDraft(name: 'nhà riêng'), zones), contains('Tên nhạy cảm'));
      expect(privateZoneIssue(const PlaceDraft(name: 'Quán quen', lat: 21.05, lng: 105.80), zones), isNull);
      expect(privateZoneIssue(const PlaceDraft(name: 'Gần nhà'), PrivateZones.of(favorites: const [], regions: const [], privateRegionIds: const {})), isNull);
    });
  });

  group('Kho RAM theo quyền', () {
    test('D03 sự kiện: nhận / cập nhật mới hơn / bỏ bản cũ hơn / thu hồi / thu hồi tin / rời nhóm / đổi vai trò / chặn', () {
      sp.onEvent(RtEvent('MessageReceived', {'id': 'm-a', 'type': 4, 'sharedPlace': _sp('a')}));
      sp.onEvent(RtEvent('MessageReceived', {'id': 'm-b', 'type': 4, 'sharedPlace': _sp('b', conv: 'c2')}));
      sp.onEvent(RtEvent('MessageReceived', {'id': 'm-c', 'type': 4, 'sharedPlace': _sp('c', owner: 'u3', conv: 'c3')}));
      sp.onEvent(RtEvent('MessageReceived', {'id': 'm-d', 'type': 4, 'sharedPlace': _sp('d', conv: 'c4')}));
      sp.onEvent(RtEvent('MessageReceived', {'id': 'x', 'type': 1, 'content': 'hi'}));
      expect(sp.all.map((p) => p.id), ['a', 'b', 'c', 'd']);

      sp.onEvent(RtEvent('SharedPlaceUpdated', {..._sp('a', updatedAt: '2026-12-24T02:00:00Z'), 'totalVotes': 3}));
      expect(sp.get('a')!.totalVotes, 3);
      sp.onEvent(RtEvent('SharedPlaceUpdated', {..._sp('a', updatedAt: '2026-12-24T00:00:00Z'), 'totalVotes': 1}));
      expect(sp.get('a')!.totalVotes, 3, reason: 'bản cũ hơn không ghi đè');

      sp.onEvent(RtEvent('SharedPlaceRemoved', {'id': 'a'}));
      expect([sp.get('a'), sp.isGone('a')], [null, true]);
      sp.onEvent(RtEvent('MessageUpdated', {'id': 'm-d', 'isRecalled': true}));
      expect(sp.isGone('d'), isTrue, reason: 'thu hồi tin mang địa điểm');

      final g = sp.generation;
      sp.onEvent(RtEvent('ConversationRemoved', {'conversationId': 'c2'}));
      expect(sp.get('b'), isNull);
      expect(sp.generation, greaterThan(g), reason: 'widget đang mở biết để tải lại có kiểm quyền');
      sp.onEvent(RtEvent('RelationshipChanged', {'userId': 'u3', 'relation': 'blocked'}));
      expect(sp.get('c'), isNull);
      expect(sp.all, isEmpty);

      sp.onEvent(RtEvent('MessageReceived', {'id': 'm-e', 'type': 4, 'sharedPlace': _sp('e', conv: 'c5')}));
      sp.onEvent(RtEvent('ConversationMembersChanged', {'id': 'c5', 'members': <Object>[]}));
      expect(sp.get('e'), isNull, reason: 'đổi vai trò / thành viên → bỏ bản cũ của phòng');
    });

    test('D04 kết nối lại & đổi tài khoản → dọn sạch RAM (kể cả dấu "không còn")', () {
      sp.put(SharedPlace(_sp('a')));
      sp.markGone('z');
      final g = sp.generation;
      services.realtime.debugReconnected();
      expect([sp.get('a'), sp.isGone('z')], [null, false]);
      expect(sp.generation, g + 1);
      sp.put(SharedPlace(_sp('b')));
      services.session.updateUser({'id': 'other', 'displayName': 'Người khác'});
      expect(sp.get('b'), isNull);
    });

    test('D05 tải lại: 403/404 → ghi nhận "không còn"; yêu cầu trùng gộp một; kết quả sau khi dọn không ghi vào kho', () async {
      api.places['ok'] = _sp('ok');
      api.status['/shared-places/no'] = 403;
      expect((await sp.fetch('ok'))!.name, 'Quán ok');
      expect(await sp.fetch('no'), isNull);
      expect(sp.isGone('no'), isTrue);
      expect(await sp.fetch('missing'), isNull);
      expect(sp.isGone('missing'), isTrue);

      api.calls.clear();
      api.places['p'] = _sp('p');
      api.gate = Completer();
      final f1 = sp.fetch('p'), f2 = sp.fetch('p');
      sp.clear();
      api.gate!.complete();
      await Future.wait([f1, f2]);
      expect(api.calls.where((c) => c == 'GET /shared-places/p'), hasLength(1));
      expect(sp.get('p'), isNull, reason: 'trả về sau khi kho bị dọn → không đưa lại bản có thể đã mất quyền');
    });

    test('D06 gửi: đúng tuyến theo loại, toạ độ làm tròn, không kèm dữ liệu khác (giao dịch / ảnh / lịch sử)', () async {
      final m = await sp.sendToRoom('c1', SharedKind.pin, place: const PlaceDraft(name: 'Phở', lat: 21.0285123, lng: 105.8542199, precision: 2));
      expect(m['type'], 4);
      final body = (api.bodies['POST /shared-places/conversations/c1/pin'] as Map).cast<String, dynamic>();
      expect(body.keys.toSet(), {'id', 'name', 'address', 'latitude', 'longitude', 'precision', 'note', 'clientSentAt'});
      expect([body['latitude'], body['longitude']], [21.03, 105.85]);
      expect(sp.get(body['id'] as String), isNotNull);

      final at = DateTime.utc(2026, 12, 25, 12);
      await sp.sendToRoom(
        'c1',
        SharedKind.meeting,
        place: const PlaceDraft(name: 'Hồ Gươm', lat: 21.0288, lng: 105.8525),
        title: 'Cà phê',
        meetAt: at,
      );
      final mb = (api.bodies['POST /shared-places/conversations/c1/meeting'] as Map).cast<String, dynamic>();
      expect([mb['name'], mb['address'], mb['meetAt']], ['Cà phê', 'Hồ Gươm', '2026-12-25T12:00:00.000Z']);

      await sp.sendToRoom(
        'c1',
        SharedKind.vote,
        place: const PlaceDraft(name: ''),
        title: 'Đi đâu?',
        options: const [
          PlaceDraft(name: 'A', lat: 1.234567, lng: 2.345678),
          PlaceDraft(name: 'B'),
        ],
      );
      final vb = (api.bodies['POST /shared-places/conversations/c1/vote'] as Map).cast<String, dynamic>();
      expect(vb['name'], 'Đi đâu?');
      expect((vb['options'] as List).first, {'name': 'A', 'address': null, 'latitude': 1.23457, 'longitude': 2.34568, 'precision': 1});
    });

    test('D07 bản đồ bạn bè chỉ hiện đúng phần máy chủ trả (không tự ghép từ dữ liệu trên máy)', () async {
      store.put(E.transactions, {'type': 1, 'amount': 50000, 'latitude': 21.0, 'longitude': 105.8, 'location': 'Chi tiêu riêng'});
      api.friendMap = [
        {
          'id': 'f1',
          'kind': SharedKind.checkIn,
          'owner': {'id': 'u2', 'displayName': 'Bạn A'},
          'name': 'Cà phê sáng',
          'latitude': 21.03,
          'longitude': 105.85,
          'precision': 2,
          'createdAt': '2026-12-24T01:00:00Z',
        },
      ];
      final r = await sp.friendMap();
      expect(r.map((i) => (i.id, i.ownerName, i.approximate)), [('f1', 'Bạn A', true)]);
      expect(api.calls, ['GET /shared-places/friends-map']);
    });
  });

  group('Tin địa điểm trong chat', () {
    test('D08 menu: không sao chép / chuyển tiếp tin địa điểm; vẫn trả lời, thu hồi được', () {
      final a = messageActionsFor(mine: true, isImage: false, state: MsgState.sent, isPlace: true);
      expect(a, isNot(contains(MsgAction.copy)));
      expect(a, isNot(contains(MsgAction.forward)));
      expect(a, containsAll([MsgAction.reply, MsgAction.recall]));
      expect(messageActionsFor(mine: false, isImage: false, state: MsgState.sent), contains(MsgAction.forward));
    });

    test('D09 xem trước: loại 4 nêu loại + tên; thiếu dữ liệu → câu chung; thu hồi không lộ tên', () {
      expect(
        messagePreview({
          'type': 4,
          'content': 'x',
          'sharedPlace': {'kind': 2, 'name': 'Hồ Gươm'},
        }),
        '📍 Điểm hẹn: Hồ Gươm',
      );
      expect(messagePreview({'type': 4, 'content': 'x'}), '📍 Địa điểm');
      expect(
        messagePreview({
          'type': 4,
          'isRecalled': true,
          'sharedPlace': {'kind': 1, 'name': 'Bí mật'},
        }),
        'Tin nhắn đã được thu hồi',
      );
      expect(messagePreview({'type': 99, 'content': 'Loại mới'}), 'Loại mới', reason: 'loại chưa biết → hiện câu dự phòng');
    });

    test('D10 realtime: app đăng ký sự kiện địa điểm + nhóm (trước V5 các sự kiện nhóm không tới app)', () {
      expect(
        Realtime.chatMethods,
        containsAll(['SharedPlaceUpdated', 'SharedPlaceRemoved', 'ConversationRemoved', 'ConversationMembersChanged', 'ConversationUpdated']),
      );
    });
  });
}
