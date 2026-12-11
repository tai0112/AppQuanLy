import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:lht_money/app.dart' show redirectAppLinks;
import 'package:lht_money/data/models.dart';
import 'package:lht_money/data/widget_launch.dart' show WidgetLaunchHandler;

/// Router thu nhỏ cùng hình dạng app: trang chủ + form `/tx/edit` (extra {'type'}).
GoRouter _router({String initial = '/', GoRouterRedirect? redirect}) => GoRouter(
  initialLocation: initial,
  redirect: redirect,
  routes: [
    GoRoute(
      path: '/',
      builder: (c, s) => const Scaffold(body: Text('HOME')),
    ),
    GoRoute(
      path: '/tx/edit',
      builder: (c, s) => Scaffold(body: Text('FORM ${(s.extra as Map?)?['type']}')),
    ),
  ],
);

WidgetLaunchHandler _handlerFor(GoRouter r, DateTime Function() now) => WidgetLaunchHandler(
  ready: () async {},
  now: now,
  topIsNewTxForm: (type) {
    final st = r.state;
    final extra = st.extra;
    return st.uri.path == '/tx/edit' && extra is Map && extra['id'] == null && extra['type'] == type;
  },
  push: (type) => r.push('/tx/edit', extra: {'type': type}),
);

void main() {
  group('parseAddType', () {
    test('chi / thu đúng loại', () {
      expect(WidgetLaunchHandler.parseAddType(Uri.parse('lhtmoney://tx/add?type=1')), TxType.expense);
      expect(WidgetLaunchHandler.parseAddType(Uri.parse('lhtmoney://tx/add?type=2')), TxType.income);
    });
    test('thiếu / sai type → mặc định khoản chi; chuyển khoản không mở từ widget', () {
      expect(WidgetLaunchHandler.parseAddType(Uri.parse('lhtmoney://tx/add')), TxType.expense);
      expect(WidgetLaunchHandler.parseAddType(Uri.parse('lhtmoney://tx/add?type=abc')), TxType.expense);
      expect(WidgetLaunchHandler.parseAddType(Uri.parse('lhtmoney://tx/add?type=3')), TxType.expense);
    });
    test('URI không phải lệnh thêm giao dịch → null (app mở bình thường)', () {
      for (final u in ['lhtmoney:///', 'lhtmoney://tx/edit?type=1', 'lhtmoney://other/add', 'https://tx/add?type=1', 'garbage']) {
        expect(WidgetLaunchHandler.parseAddType(Uri.parse(u)), isNull, reason: u);
      }
      expect(WidgetLaunchHandler.parseAddType(null), isNull);
    });
  });

  group('WidgetLaunchHandler', () {
    late List<int> pushed;
    late DateTime clock;
    late bool formOnTop;
    WidgetLaunchHandler make({Future<void> Function()? ready}) =>
        WidgetLaunchHandler(ready: ready ?? () async {}, now: () => clock, topIsNewTxForm: (_) => formOnTop, push: pushed.add);

    setUp(() {
      pushed = [];
      clock = DateTime(2026, 12, 11, 9);
      formOnTop = false;
    });

    test('lần mở đầu + stream cùng trả về một lần bấm → chỉ mở một form', () async {
      final h = make();
      final uri = Uri.parse('lhtmoney://tx/add?type=1');
      await Future.wait([h.handle(uri), h.handle(uri)]);
      expect(pushed, [TxType.expense]);
    });

    test('bấm lại sau khi đóng form → mở lại', () async {
      final h = make();
      final uri = Uri.parse('lhtmoney://tx/add?type=2');
      expect(await h.handle(uri), isTrue);
      clock = clock.add(const Duration(seconds: 5));
      expect(await h.handle(uri), isTrue);
      expect(pushed, [TxType.income, TxType.income]);
    });

    test('hai nút khác nhau liên tiếp → mỗi nút một form đúng loại', () async {
      final h = make();
      await h.handle(Uri.parse('lhtmoney://tx/add?type=1'));
      await h.handle(Uri.parse('lhtmoney://tx/add?type=2'));
      expect(pushed, [TxType.expense, TxType.income]);
    });

    test('form thêm cùng loại đang ở trên cùng → không chồng form thứ hai', () async {
      final h = make();
      formOnTop = true;
      expect(await h.handle(Uri.parse('lhtmoney://tx/add?type=1')), isFalse);
      expect(pushed, isEmpty);
    });

    test('đợi router sẵn sàng rồi mới mở form', () async {
      final gate = Completer<void>();
      final h = make(ready: () => gate.future);
      final f = h.handle(Uri.parse('lhtmoney://tx/add?type=1'));
      await Future<void>.delayed(Duration.zero);
      expect(pushed, isEmpty);
      gate.complete();
      await f;
      expect(pushed, [TxType.expense]);
    });

    test('URI sai → không mở gì, không ném lỗi', () async {
      final h = make();
      expect(await h.handle(Uri.parse('lhtmoney://tx/remove?type=1')), isFalse);
      expect(await h.handle(null), isFalse);
      expect(pushed, isEmpty);
    });
  });

  group('GoRouter + URI widget', () {
    testWidgets('trước khi sửa: URI thô vào GoRouter → trang lỗi "no routes for location"', (t) async {
      final r = _router(initial: 'lhtmoney://tx/add?type=1');
      await t.pumpWidget(MaterialApp.router(routerConfig: r));
      await t.pumpAndSettle();
      expect(find.textContaining('no routes for location'), findsOneWidget);
      expect(find.text('HOME'), findsNothing);
    });

    testWidgets('có redirectAppLinks: URI thô (cold start) → trang chủ, không có trang lỗi', (t) async {
      final r = _router(initial: 'lhtmoney://tx/add?type=1', redirect: redirectAppLinks);
      await t.pumpWidget(MaterialApp.router(routerConfig: r));
      await t.pumpAndSettle();
      expect(find.text('HOME'), findsOneWidget);
      expect(find.textContaining('GoException'), findsNothing);
      // warm start: engine đẩy URI khi đang mở app
      r.go('lhtmoney://tx/add?type=2');
      await t.pumpAndSettle();
      expect(find.text('HOME'), findsOneWidget);
    });

    testWidgets('bấm (gửi trùng) → một form; Back về trang chủ; bấm lại → mở lại', (t) async {
      var clock = DateTime(2026, 12, 11, 9);
      final r = _router(redirect: redirectAppLinks);
      final h = _handlerFor(r, () => clock);
      await t.pumpWidget(MaterialApp.router(routerConfig: r));
      await t.pumpAndSettle();

      final uri = Uri.parse('lhtmoney://tx/add?type=1');
      await h.handle(uri);
      await h.handle(uri); // initial + stream cùng một lần bấm
      await t.pumpAndSettle();
      expect(find.text('FORM 1'), findsOneWidget);

      r.pop();
      await t.pumpAndSettle();
      expect(find.text('HOME'), findsOneWidget, reason: 'Back một lần về trang trước, không còn form thứ hai');

      clock = clock.add(const Duration(seconds: 3));
      await h.handle(uri);
      await t.pumpAndSettle();
      expect(find.text('FORM 1'), findsOneWidget);

      // Đang mở form chi, bấm lại nút chi sau khi hết cửa sổ chống trùng → vẫn không chồng form
      clock = clock.add(const Duration(seconds: 3));
      expect(await h.handle(uri), isFalse);
      // Bấm nút thu → mở form thu
      await h.handle(Uri.parse('lhtmoney://tx/add?type=2'));
      await t.pumpAndSettle();
      expect(find.text('FORM 2'), findsOneWidget);
    });
  });
}
