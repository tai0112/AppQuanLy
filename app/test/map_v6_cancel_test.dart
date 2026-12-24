// Map V6 — PUT điểm gặp 401 (token hết hạn): nếu người dùng bấm Dừng trong lúc app làm mới token thì interceptor KHÔNG được gửi lại toạ độ.
// Chạy qua HTTP thật tới máy chủ giả trên loopback (đường làm mới token dùng Dio riêng nên không giả bằng adapter được).
import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:dio/dio.dart' show CancelToken;
import 'package:flutter_test/flutter_test.dart';
import 'package:hive_ce/hive.dart';
import 'package:lht_money/data/api.dart';
import 'package:lht_money/data/local_store.dart';

void main() {
  late HttpServer server;
  late ApiClient api;
  late Completer<void> refreshAsked, refreshGo;
  var puts = 0;

  setUp(() async {
    puts = 0;
    refreshAsked = Completer<void>();
    refreshGo = Completer<void>();
    server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    server.listen((r) async {
      await utf8.decoder.bind(r).join();
      var code = 200;
      Object? data = {'accepted': true};
      if (r.uri.path.endsWith('/auth/refresh')) {
        refreshAsked.complete();
        await refreshGo.future;
        data = {
          'accessToken': 'moi',
          'refreshToken': 'r2',
          'user': {'id': 'me'},
        };
      } else {
        puts++;
        if (r.headers.value('authorization') != 'Bearer moi') code = 401;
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
    final dir = await Directory.systemTemp.createTemp('lht_map_v6_cancel');
    Hive.init(dir.path);
    final store = LocalStore();
    await store.initForTest(filesDir: '${dir.path}/f');
    api = ApiClient(store)
      ..baseUrl = 'http://127.0.0.1:${server.port}'
      ..saveTokens({
        'accessToken': 'cu',
        'refreshToken': 'r',
        'user': {'id': 'me'},
      });
  });

  tearDown(() => server.close(force: true));

  test('không huỷ → gửi lại một lần với token mới', () async {
    refreshGo.complete();
    expect(await api.put<dynamic>('/live-shares/a/point', {}, CancelToken()), {'accepted': true});
    expect(puts, 2);
  });

  test('huỷ trong lúc làm mới token → không gửi lại', () async {
    final t = CancelToken();
    final f = expectLater(api.put<dynamic>('/live-shares/a/point', {}, t), throwsA(isA<ApiException>().having((e) => e.canceled, 'canceled', isTrue)));
    await refreshAsked.future;
    t.cancel();
    refreshGo.complete();
    await f;
    await Future<void>.delayed(const Duration(milliseconds: 400));
    expect(puts, 1);
  });
}
