// Map V6 — MAP-02: yêu cầu dừng chia sẻ của tài khoản A nhận 401 SAU khi A đã đăng xuất và B đã đăng nhập → không được làm mới token / gửi lại
// bằng phiên của B. Chạy qua HTTP thật tới máy chủ giả trên loopback (đường làm mới token dùng Dio riêng nên không giả bằng adapter được;
// tệp riêng vì TestWidgetsFlutterBinding chặn HttpClient thật).
import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:hive_ce/hive.dart';
import 'package:lht_money/data/api.dart';
import 'package:lht_money/data/local_store.dart';

void main() {
  group('S10 401 của yêu cầu dừng của A đến sau khi B đã đăng nhập (HTTP loopback)', () {
    late HttpServer server;
    final seen = <String>[];

    setUp(() async {
      seen.clear();
      server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    });
    tearDown(() => server.close(force: true));

    test('không làm mới token bằng phiên của B, không gửi lại yêu cầu bằng token B', () async {
      final gate = Completer<void>();
      server.listen((r) async {
        await utf8.decoder.bind(r).join();
        seen.add('${r.uri.path} ${r.headers.value('authorization')}');
        var code = 200;
        Object? data = true;
        if (r.uri.path.endsWith('/auth/refresh')) {
          data = {
            'accessToken': 'token-b2',
            'refreshToken': 'r-b2',
            'user': {'id': 'b'},
          };
        } else if (r.headers.value('authorization') == 'Bearer token-me') {
          await gate.future;
          code = 401; // token A đã hết hạn
        }
        r.response
          ..statusCode = code
          ..headers.contentType = ContentType.json
          ..write(
            jsonEncode({
              'success': code == 200,
              'data': code == 200 ? data : null,
              'error': code == 200 ? null : {'message': 'x'},
            }),
          );
        await r.response.close();
      });
      final dir = await Directory.systemTemp.createTemp('lht_map_v6_401');
      Hive.init(dir.path);
      final s = LocalStore();
      await s.initForTest(filesDir: '${dir.path}/f');
      final client = ApiClient(s)
        ..baseUrl = 'http://127.0.0.1:${server.port}'
        ..saveTokens({
          'accessToken': 'token-me',
          'refreshToken': 'r-me',
          'user': {'id': 'me'},
        });
      final f = client.post<dynamic>('/live-shares/x/stop').then<Object?>((v) => v, onError: (Object e) => e);
      while (seen.isEmpty) {
        await Future<void>.delayed(const Duration(milliseconds: 5));
      }
      // A đăng xuất, B đăng nhập trong lúc yêu cầu của A còn treo
      client.clearTokens();
      client.saveTokens({
        'accessToken': 'token-b',
        'refreshToken': 'r-b',
        'user': {'id': 'b'},
      });
      gate.complete();
      expect(await f, isA<ApiException>().having((e) => e.status, 'status', 401));
      await Future<void>.delayed(const Duration(milliseconds: 200));
      expect(seen, ['/api/v1/live-shares/x/stop Bearer token-me']);
      expect(client.accessToken, 'token-b', reason: 'phiên đăng nhập của B không bị đụng');
    });
  });
}
