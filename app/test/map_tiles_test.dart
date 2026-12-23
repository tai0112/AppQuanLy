// Nguồn tile bản đồ (plan §6): một URL HTTPS, định danh ứng dụng thật, client riêng không mang JWT / cookie, 403 / 429 thì
// ngắt mạch (không gọi lặp, tôn trọng Retry-After), thử lại có kiểm soát. Chỉ dùng client giả — không gọi OSM thật.
import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:lht_money/data/map/map_tiles.dart';

void main() {
  test('cấu hình mặc định: URL HTTPS duy nhất, không subdomain, nhãn và liên kết bản quyền OSM', () {
    const c = MapTileConfig.osm;
    expect(c.urlTemplate, 'https://tile.openstreetmap.org/{z}/{x}/{y}.png');
    expect(c.urlTemplate.contains('{s}'), isFalse);
    expect(c.attribution, '© OpenStreetMap contributors');
    expect(c.copyrightUrl, 'https://www.openstreetmap.org/copyright');
    expect(MapTileConfig.buildEnabled, isTrue);
  });

  test('định danh ứng dụng theo từng nền tảng, không dùng tên mặc định của thư viện', () {
    expect(MapTileConfig.packageName(TargetPlatform.android), 'vn.lht.lht_money');
    expect(MapTileConfig.packageName(TargetPlatform.iOS), 'vn.lht.lintin');
    expect(MapTileConfig.userAgent(TargetPlatform.iOS), 'LinTin/1 (vn.lht.lintin)');
    expect(MapTileConfig.userAgent(TargetPlatform.android).toLowerCase().contains('flutter_map'), isFalse);
    expect(MapTileConfig.userAgent(TargetPlatform.android).contains('com.example'), isFalse);
  });

  test('client tile bỏ Authorization / Cookie / Referer và gửi User-Agent LinTin', () async {
    late http.BaseRequest seen;
    final c = TileClient(
      inner: MockClient((r) async {
        seen = r;
        return http.Response.bytes([0], 200);
      }),
    );
    final req = http.Request('GET', Uri.parse('https://tile.openstreetmap.org/3/4/2.png'))
      ..headers['Authorization'] = 'Bearer secret'
      ..headers['Cookie'] = 'a=b'
      ..headers['Referer'] = 'https://example'
      ..headers['User-Agent'] = 'Dart/3.0 (dart:io)';
    await c.send(req);
    expect(seen.headers.keys.map((k) => k.toLowerCase()), isNot(contains('authorization')));
    expect(seen.headers.keys.map((k) => k.toLowerCase()), isNot(contains('cookie')));
    expect(seen.headers.keys.map((k) => k.toLowerCase()), isNot(contains('referer')));
    expect(seen.headers['User-Agent'], MapTileConfig.userAgent());
    expect(seen.url.toString(), 'https://tile.openstreetmap.org/3/4/2.png');
  });

  test('429 + Retry-After: ngắt mạch, không gửi thêm yêu cầu, chỉ mở lại khi người dùng thử sau thời hạn', () async {
    var now = DateTime(2026, 12, 23, 9);
    var calls = 0;
    final c = TileClient(
      clock: () => now,
      inner: MockClient((r) async {
        calls++;
        return http.Response('', 429, headers: {'retry-after': '120'});
      }),
    );
    final r1 = await c.send(http.Request('GET', Uri.parse('https://tile.openstreetmap.org/1/0/0.png')));
    expect(r1.statusCode, 429);
    expect(c.health.value, TileHealth.blocked);
    expect(c.tripped, isTrue);
    for (var i = 0; i < 20; i++) {
      final r = await c.send(http.Request('GET', Uri.parse('https://tile.openstreetmap.org/1/0/$i.png')));
      expect(r.statusCode, 503);
    }
    expect(calls, 1, reason: 'không gọi lặp khi bị chặn');
    expect(c.tryReset(), isFalse, reason: 'chưa qua Retry-After');
    now = now.add(const Duration(seconds: 121));
    // Hết hạn chờ nhưng chưa ai bấm Thử lại → vẫn không tự gọi.
    await c.send(http.Request('GET', Uri.parse('https://tile.openstreetmap.org/1/1/1.png')));
    expect(calls, 1);
    expect(c.tryReset(), isTrue);
    expect(c.health.value, TileHealth.ok);
  });

  test('403: chặn với thời gian chờ tối thiểu 60 giây', () async {
    final now = DateTime(2026, 12, 23, 9);
    final c = TileClient(clock: () => now, inner: MockClient((r) async => http.Response('', 403)));
    await c.send(http.Request('GET', Uri.parse('https://tile.openstreetmap.org/1/0/0.png')));
    expect(c.lastStatus, 403);
    expect(c.retryAt, now.add(const Duration(seconds: 60)));
  });

  test('mất mạng → offline; tải lại được thì về bình thường', () async {
    var fail = true;
    final c = TileClient(
      inner: MockClient((r) async {
        if (fail) throw http.ClientException('offline');
        return http.Response.bytes([0], 200);
      }),
    );
    await expectLater(c.send(http.Request('GET', Uri.parse('https://tile.openstreetmap.org/1/0/0.png'))), throwsA(isA<http.ClientException>()));
    expect(c.health.value, TileHealth.offline);
    fail = false;
    await c.send(http.Request('GET', Uri.parse('https://tile.openstreetmap.org/1/0/0.png')));
    expect(c.health.value, TileHealth.ok);
  });
}
