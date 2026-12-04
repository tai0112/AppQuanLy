// Màn "Log hệ thống": tải danh sách file → mặc định mở file lỗi mới nhất, hiện bản ghi + mức; bấm mở chi tiết (stack trace);
// đổi sang "Toàn bộ" thì tải file app và hiện bộ lọc mức.
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hive_ce/hive.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'package:lht_money/core/theme.dart';
import 'package:lht_money/data/local_store.dart';
import 'package:lht_money/data/session.dart';
import 'package:lht_money/features/system_logs.dart';
import 'package:lht_money/providers.dart';

class _FakeAdapter implements HttpClientAdapter {
  final requested = <String>[];

  @override
  Future<ResponseBody> fetch(RequestOptions o, Stream<Uint8List>? requestStream, Future<void>? cancelFuture) async {
    requested.add(o.uri.toString());
    final path = o.uri.path;
    Object data;
    if (path.endsWith('/admin/system-logs/files')) {
      data = [
        {'name': 'app-20261204.log', 'kind': 'app', 'date': '2026-12-04T00:00:00', 'size': 4096, 'modifiedAt': '2026-12-04T07:00:00Z'},
        {'name': 'errors-20261204.log', 'kind': 'errors', 'date': '2026-12-04T00:00:00', 'size': 900, 'modifiedAt': '2026-12-04T07:00:00Z'},
        {'name': 'errors-20261203.log', 'kind': 'errors', 'date': '2026-12-03T00:00:00', 'size': 100, 'modifiedAt': '2026-12-03T07:00:00Z'},
      ];
    } else if (path.endsWith('errors-20261204.log')) {
      data = {
        'file': 'errors-20261204.log',
        'size': 900,
        'truncated': false,
        'total': 2,
        'items': [
          {
            'time': '2026-12-04T14:00:01+07:00',
            'level': 'FTL',
            'source': 'LHT.Api.Program',
            'message': 'Ứng dụng dừng vì lỗi không xử lý được',
            'detail': null,
          },
          {
            'time': '2026-12-04T14:00:00+07:00',
            'level': 'ERR',
            'source': 'LHT.Api.Common.ExceptionMiddleware',
            'message': 'Lỗi không xử lý được: POST /api/v1/auth/login',
            'detail':
                'Microsoft.Data.SqlClient.SqlException (0x80131904): Cannot open database "QuanLy" requested by the login. The login failed.\n   at Foo.Bar()',
          },
        ],
      };
    } else {
      data = {
        'file': 'app-20261204.log',
        'size': 4096,
        'truncated': false,
        'total': 1,
        'items': [
          {'time': '2026-12-04T13:00:00+07:00', 'level': 'INF', 'source': 'Microsoft.Hosting.Lifetime', 'message': 'Application started.', 'detail': null},
        ],
      };
    }
    return ResponseBody.fromString(
      jsonEncode({'success': true, 'data': data, 'error': null}),
      200,
      headers: {
        Headers.contentTypeHeader: ['application/json'],
      },
    );
  }

  @override
  void close({bool force = false}) {}
}

void main() {
  setUpAll(() => initializeDateFormatting('vi'));
  setUp(() async {
    final dir = await Directory.systemTemp.createTemp('lht_syslog');
    Hive.init(dir.path);
    final store = LocalStore();
    await store.initForTest(filesDir: '${dir.path}/f');
    services = Services.forTest(store);
    store.setMeta('accessToken', 'x');
    store.setMeta('refreshToken', 'x');
    services.session.codes = {Perm.qtNhatKy};
  });

  testWidgets('Log hệ thống: mở file lỗi mới nhất, xem chi tiết, đổi sang toàn bộ', (t) async {
    // Font giả trong test vẽ mỗi ký tự thành ô vuông → chip rộng hơn thật; khung rộng để cả 3 chip mức cùng hiện
    t.view.physicalSize = const Size(600 * 3, 760 * 3);
    t.view.devicePixelRatio = 3;
    addTearDown(t.view.reset);

    final fake = _FakeAdapter();
    services.api.testAdapter = fake;

    await t.pumpWidget(
      ProviderScope(
        child: MaterialApp(theme: buildTheme(Brightness.light, AppColors.seeds.first), home: const SystemLogsPage()),
      ),
    );
    for (var i = 0; i < 30; i++) {
      await t.pump(const Duration(milliseconds: 50));
    }

    expect(fake.requested.any((u) => u.contains('errors-20261204.log')), isTrue, reason: 'mặc định mở file lỗi mới nhất');
    final today = DateTime.now();
    final isToday = today.year == 2026 && today.month == 12 && today.day == 4;
    expect(find.text(isToday ? 'Hôm nay' : '04/12/2026'), findsOneWidget);
    expect(find.text('03/12/2026'), findsOneWidget);
    expect(find.text('Nghiêm trọng'), findsOneWidget);
    expect(find.text('Lỗi'), findsOneWidget);
    expect(find.textContaining('POST /api/v1/auth/login'), findsOneWidget);
    expect(find.widgetWithText(ChoiceChip, 'Tất cả'), findsNothing, reason: 'file lỗi không cần lọc mức');

    await t.tap(find.textContaining('POST /api/v1/auth/login'));
    for (var i = 0; i < 20; i++) {
      await t.pump(const Duration(milliseconds: 50));
    }
    expect(find.text('Chi tiết'), findsOneWidget);
    expect(find.textContaining('SqlException'), findsWidgets);
    Navigator.of(t.element(find.text('Chi tiết'))).pop();
    for (var i = 0; i < 20; i++) {
      await t.pump(const Duration(milliseconds: 50));
    }

    await t.tap(find.text('Toàn bộ · 1'));
    for (var i = 0; i < 20; i++) {
      await t.pump(const Duration(milliseconds: 50));
    }
    expect(fake.requested.last, contains('app-20261204.log'));
    expect(find.widgetWithText(ChoiceChip, 'Tất cả'), findsOneWidget);
    expect(find.text('Application started.'), findsOneWidget);

    await t.tap(find.widgetWithText(ChoiceChip, 'Lỗi'));
    for (var i = 0; i < 20; i++) {
      await t.pump(const Duration(milliseconds: 50));
    }
    expect(fake.requested.last, contains('level=ERR'));
    expect(t.takeException(), isNull);
  });
}
