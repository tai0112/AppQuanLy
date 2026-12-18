import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:lht_money/app.dart' show redirectAppLinks;
import 'package:lht_money/data/models.dart';
import 'package:lht_money/data/widget_launch.dart';

/// Router thu nhỏ cùng hình dạng app: trang chủ + form giao dịch / lịch + vài màn danh sách.
GoRouter _router({String initial = '/', GoRouterRedirect? redirect}) {
  String label(GoRouterState s) {
    final e = (s.extra as Map?) ?? const {};
    final mode = e['camera'] == true
        ? 'camera'
        : e['scan'] == true
        ? 'scan'
        : 'form';
    return 'FORM ${e['type']} $mode';
  }

  return GoRouter(
    initialLocation: initial,
    redirect: redirect,
    routes: [
      GoRoute(
        path: '/',
        builder: (c, s) => const Scaffold(body: Text('HOME')),
      ),
      GoRoute(
        path: '/tx/edit',
        builder: (c, s) => Scaffold(body: Text(label(s))),
      ),
      GoRoute(
        path: '/schedule/edit',
        builder: (c, s) => const Scaffold(body: Text('EVENT FORM')),
      ),
      GoRoute(
        path: '/chat',
        builder: (c, s) => const Scaffold(body: Text('CHAT')),
      ),
      GoRoute(
        path: '/accounts',
        builder: (c, s) => const Scaffold(body: Text('ACCOUNTS')),
      ),
    ],
  );
}

Uri u(String s) => Uri.parse(s);
String? idOf(String s) => WidgetActions.parse(u(s))?.action.id;

void main() {
  group('parser: URI cũ (iOS / Android) và URI mới có marker', () {
    test('Chi / Thu: type số (iOS cũ) và chữ (Android), có/không marker, thứ tự query bất kỳ', () {
      for (final s in [
        'lhtmoney://tx/add?type=1',
        'lhtmoney://tx/add?type=1&homeWidget',
        'lhtmoney://tx/add?homeWidget&type=1',
        'lhtmoney://tx/add?homeWidget=&type=1',
        'lhtmoney://app/tx/add?type=expense',
        'lhtmoney://tx/add', // thiếu type → khoản chi (hợp đồng cũ)
        'lhtmoney://tx/add?type=abc',
        'lhtmoney://tx/add?type=3', // chuyển khoản không mở từ widget
      ]) {
        expect(idOf(s), 'expense', reason: s);
      }
      for (final s in ['lhtmoney://tx/add?type=2', 'lhtmoney://tx/add?type=2&homeWidget', 'lhtmoney://app/tx/add?type=income']) {
        expect(idOf(s), 'income', reason: s);
      }
    });

    test('quét / máy ảnh / lịch / màn khác — kể cả link cũ', () {
      const cases = {
        'lhtmoney://tx/scan': 'scan',
        'lhtmoney://tx/add?scan=1': 'scan', // link cũ
        'lhtmoney://app/tx/scan': 'scan',
        'lhtmoney://tx/camera?homeWidget': 'camera',
        'lhtmoney://schedule/add': 'event',
        'lhtmoney://app/schedule/add': 'event',
        'lhtmoney://schedule': 'schedule',
        'lhtmoney://schedule/open': 'schedule',
        'lhtmoney://app/schedule/open': 'schedule',
        'lhtmoney://home': 'home',
        'lhtmoney:///': 'home',
        'lhtmoney://app/home': 'home',
        'lhtmoney://tx/list': 'transactions',
        'lhtmoney://app/tx/list': 'transactions',
        'lhtmoney://love': 'love',
        'lhtmoney://weather': 'weather',
        'lhtmoney://streak': 'feed',
        'lhtmoney://app/streak': 'feed',
        'lhtmoney://streak/compose': 'compose',
        'lhtmoney://jars': 'jars',
        'lhtmoney://jars/detail?id=j1': 'jarDetail',
        'lhtmoney://jars/deposit?id=j1': 'jarDeposit',
        'lhtmoney://app/jars/deposit?id=abc': 'jarDeposit',
        'lhtmoney://chat?homeWidget': 'chat',
        'lhtmoney://accounts?homeWidget': 'accounts',
        'lhtmoney://stats?homeWidget': 'stats',
        'lhtmoney://grocery?homeWidget': 'grocery',
      };
      cases.forEach((s, id) => expect(idOf(s), id, reason: s));
    });

    test('từ chối URI lạ', () {
      for (final s in [
        'https://tx/add?type=1',
        'http://evil.example/tx/add',
        'lhtmoney://tx/edit?type=1',
        'lhtmoney://tx/remove?type=1',
        'lhtmoney://other/add',
        'lhtmoney://app/unknown/evil',
        'lhtmoney://settings/delete-account',
        'lhtmoney://admin',
        'lhtmoney://jars/detail?id=../../x',
        'lhtmoney://jars/deposit?id=a%20b',
        'lhtmoney://user:pw@tx/add?type=1',
        'lhtmoney://tx:99/add?type=1',
        'lhtmoney://tx/add?type=1#frag',
        'lhtmoney://chat/room?id=abc', // không nhận đường dẫn điều hướng tùy ý
        'garbage',
      ]) {
        expect(WidgetActions.parse(u(s)), isNull, reason: s);
      }
      expect(WidgetActions.parse(null), isNull);
      expect(WidgetActions.parse(u('lhtmoney://tx/add?type=1&x=${'a' * 600}')), isNull, reason: 'quá dài');
    });

    test('khoá chống trùng chuẩn hoá: cùng ý định → cùng khoá', () {
      final a = WidgetActions.parse(u('lhtmoney://tx/add?type=1&homeWidget'))!;
      final b = WidgetActions.parse(u('lhtmoney://app/tx/add?homeWidget&type=expense'))!;
      expect(a.key, b.key);
      expect(a, b);
      expect(WidgetActions.parse(u('lhtmoney://jars/detail?id=a'))!.key, isNot(WidgetActions.parse(u('lhtmoney://jars/detail?id=b'))!.key));
    });
  });

  group('URI chuẩn (widget tạo)', () {
    test('mọi thao tác: đúng một marker homeWidget, đọc lại đúng ID', () {
      for (final a in WidgetActions.all) {
        final uri = WidgetActions.uriFor(a.id, jarId: a.needsJar ? 'j1' : null);
        expect(uri.scheme, 'lhtmoney');
        expect('homeWidget'.allMatches(uri.query).length, 1, reason: '$uri');
        expect(uri.queryParametersAll.keys.where((k) => k == 'homeWidget').length, 1);
        expect(WidgetActions.parse(uri)?.action.id, a.id, reason: '$uri');
        if (a.needsJar) expect(WidgetActions.parse(uri)?.jarId, 'j1');
      }
    });
    test('chuỗi URI cố định (khớp Swift LHTLink.url)', () {
      expect(WidgetActions.uriFor('expense').toString(), 'lhtmoney://tx/add?type=1&homeWidget');
      expect(WidgetActions.uriFor('income').toString(), 'lhtmoney://tx/add?type=2&homeWidget');
      expect(WidgetActions.uriFor('camera').toString(), 'lhtmoney://tx/camera?homeWidget');
      expect(WidgetActions.uriFor('scan').toString(), 'lhtmoney://tx/scan?homeWidget');
      expect(WidgetActions.uriFor('event').toString(), 'lhtmoney://schedule/add?homeWidget');
      expect(WidgetActions.uriFor('home').toString(), 'lhtmoney://home?homeWidget');
      expect(WidgetActions.uriFor('jarDeposit', jarId: 'j_1').toString(), 'lhtmoney://jars/deposit?id=j_1&homeWidget');
      expect(() => WidgetActions.uriFor('nope'), throwsArgumentError);
    });
  });

  group('route / extra', () {
    final now = DateTime(2026, 12, 18, 21, 45);
    WidgetTarget t(String id, {String? jar}) => WidgetActions.target(WidgetIntent(WidgetActions.byId(id)!, jarId: jar), now);

    test('Chi / Thu → form nhập tay đúng loại (noCamera), loại do người dùng chọn', () {
      expect(t('expense').route, '/tx/edit');
      expect(t('expense').extra, containsPair('type', TxType.expense));
      expect(t('expense').extra, containsPair('noCamera', true));
      expect(t('expense').extra, containsPair('typeChosen', true));
      expect(t('income').extra, containsPair('type', TxType.income));
      expect(t('income').extra, containsPair('noCamera', true));
      expect(t('expense').extra!['scan'], isNull);
      expect(t('expense').extra!['camera'], isNull);
    });
    test('Chụp đơn → khoản chi mới mở máy ảnh; Từ ảnh → form + chọn ảnh, không máy ảnh', () {
      expect(t('camera').route, '/tx/edit');
      expect(t('camera').extra, allOf(containsPair('type', TxType.expense), containsPair('camera', true)));
      expect(t('camera').extra!['noCamera'], isNull);
      expect(t('scan').extra, allOf(containsPair('type', TxType.expense), containsPair('scan', true), containsPair('noCamera', true)));
    });
    test('Thêm lịch → form lịch mới, ngày hôm nay theo giờ địa phương (0h)', () {
      expect(t('event').route, '/schedule/edit');
      expect(t('event').extra!['date'], DateTime(2026, 12, 18));
      expect(t('event').extra!['id'], isNull);
    });
    test('hũ: chi tiết / nạp mang đúng mã', () {
      expect(t('jarDeposit', jar: 'j1').route, '/jars/detail');
      expect(t('jarDeposit', jar: 'j1').extra, {'id': 'j1', 'deposit': true});
      expect(t('jarDetail', jar: 'j1').route, '/jars/detail');
      expect(t('jarDetail', jar: 'j1').extra, {'id': 'j1'});
    });
    test('màn khác', () {
      const routes = {
        'transactions': '/transactions',
        'stats': '/stats',
        'accounts': '/accounts',
        'budgets': '/budgets',
        'jars': '/jars',
        'debts': '/debts',
        'rental': '/rental',
        'schedule': '/schedule',
        'important': '/schedule/important',
        'love': '/love',
        'weather': '/weather',
        'grocery': '/grocery',
        'reminders': '/reminders',
        'chat': '/chat',
        'notifications': '/notifications',
        'feed': '/feed',
        'compose': '/feed/compose',
        'home': '/',
      };
      routes.forEach((id, r) => expect(t(id).route, r, reason: id));
    });
  });

  group('decideWidgetOpen', () {
    WidgetTarget tg(String id) => WidgetActions.target(WidgetIntent(WidgetActions.byId(id)!), DateTime(2026, 12, 18));
    WidgetTop form(String id) => (path: '/tx/edit', extra: tg(id).extra);
    const plusExpense = (path: '/tx/edit', extra: {'type': 1}); // nút "+" trong app

    test('trang chủ → go; chưa đọc được màn → push', () {
      expect(decideWidgetOpen(tg('home'), null), WidgetOpen.go);
      expect(decideWidgetOpen(tg('expense'), null), WidgetOpen.push);
      expect(decideWidgetOpen(tg('expense'), (path: '/', extra: null)), WidgetOpen.push);
    });
    test('bấm lại đúng nút khi form đang mở → giữ nguyên (không chồng, không mất nháp)', () {
      for (final id in ['expense', 'income', 'camera', 'scan']) {
        expect(decideWidgetOpen(tg(id), form(id), topDirty: true), WidgetOpen.skip, reason: id);
        expect(decideWidgetOpen(tg(id), form(id), topDirty: false), WidgetOpen.skip, reason: id);
      }
      expect(decideWidgetOpen(tg('expense'), plusExpense, topDirty: false), WidgetOpen.skip);
      expect(decideWidgetOpen(tg('event'), (path: '/schedule/edit', extra: tg('event').extra), topDirty: true), WidgetOpen.skip);
    });
    test('form khác đang mở: chưa nhập → thay; có nháp / chưa rõ → hỏi', () {
      expect(decideWidgetOpen(tg('income'), form('expense'), topDirty: false), WidgetOpen.replace);
      expect(decideWidgetOpen(tg('camera'), plusExpense, topDirty: false), WidgetOpen.replace);
      expect(decideWidgetOpen(tg('scan'), form('expense'), topDirty: false), WidgetOpen.replace);
      expect(decideWidgetOpen(tg('event'), form('expense'), topDirty: false), WidgetOpen.replace);
      expect(decideWidgetOpen(tg('income'), form('expense'), topDirty: true), WidgetOpen.ask);
      expect(decideWidgetOpen(tg('income'), form('expense')), WidgetOpen.ask);
    });
    test('sửa giao dịch cũ không bị coi là form mới', () {
      expect(decideWidgetOpen(tg('expense'), (path: '/tx/edit', extra: {'id': 'x', 'type': 1}), topDirty: false), WidgetOpen.push);
    });
    test('màn thường: đang ở đúng màn → giữ; khác → push (form bên dưới giữ nguyên nháp)', () {
      expect(decideWidgetOpen(tg('chat'), (path: '/chat', extra: null)), WidgetOpen.skip);
      expect(decideWidgetOpen(tg('chat'), form('expense'), topDirty: true), WidgetOpen.push);
      expect(decideWidgetOpen((route: '/jars/detail', extra: {'id': 'b'}), (path: '/jars/detail', extra: {'id': 'a'})), WidgetOpen.push);
    });
  });

  group('WidgetLaunchHandler', () {
    late List<String> opened;
    late DateTime clock;
    late String? user;
    WidgetLaunchHandler make({Future<void> Function()? ready, Future<bool> Function(WidgetIntent, WidgetTarget)? open}) => WidgetLaunchHandler(
      ready: ready ?? () async {},
      now: () => clock,
      account: () => user,
      trace: (_, _, _) {},
      open:
          open ??
          (i, t) async {
            opened.add(i.action.id);
            return true;
          },
    );

    setUp(() {
      opened = [];
      clock = DateTime(2026, 12, 11, 9);
      user = 'u1';
    });

    test('initial + stream cùng một lần bấm (kể cả thứ tự query khác) → chỉ mở một lần', () async {
      final h = make();
      await Future.wait([
        h.handle(u('lhtmoney://tx/add?type=1&homeWidget'), source: 'initial'),
        h.handle(u('lhtmoney://tx/add?homeWidget&type=1'), source: 'stream'),
      ]);
      expect(opened, ['expense']);
    });

    test('bấm lại sau cửa sổ chống trùng → mở lại (không nuốt lần bấm hợp lệ)', () async {
      final h = make();
      expect(await h.handle(u('lhtmoney://tx/add?type=2&homeWidget')), isTrue);
      clock = clock.add(const Duration(seconds: 5));
      expect(await h.handle(u('lhtmoney://tx/add?type=2&homeWidget')), isTrue);
      expect(opened, ['income', 'income']);
    });

    test('hai nút khác nhau liên tiếp → mỗi nút một lần', () async {
      final h = make();
      await h.handle(u('lhtmoney://tx/add?type=1'));
      await h.handle(u('lhtmoney://tx/camera?homeWidget'));
      expect(opened, ['expense', 'camera']);
    });

    test('khởi động chậm: đợi router sẵn sàng rồi mới mở; callback trùng lúc đang chờ bị bỏ dù đã quá cửa sổ', () async {
      final gate = Completer<void>();
      final h = make(ready: () => gate.future);
      final f = h.handle(u('lhtmoney://tx/camera?homeWidget'), source: 'initial');
      await Future<void>.delayed(Duration.zero);
      expect(opened, isEmpty);
      clock = clock.add(const Duration(seconds: 3));
      expect(await h.handle(u('lhtmoney://tx/camera?homeWidget'), source: 'stream'), isFalse);
      gate.complete();
      expect(await f, isTrue);
      expect(opened, ['camera']);
    });

    test('đang chờ mà bấm nút khác → chỉ mở nút mới nhất', () async {
      final gate = Completer<void>();
      final h = make(ready: () => gate.future);
      final f1 = h.handle(u('lhtmoney://tx/add?type=1&homeWidget'));
      final f2 = h.handle(u('lhtmoney://schedule/add?homeWidget'));
      gate.complete();
      expect(await f1, isFalse);
      expect(await f2, isTrue);
      expect(opened, ['event']);
    });

    test('đổi / thoát tài khoản trong lúc chờ → bỏ ý định', () async {
      final gate = Completer<void>();
      final h = make(ready: () => gate.future);
      final f = h.handle(u('lhtmoney://tx/add?type=1&homeWidget'));
      user = 'u2';
      gate.complete();
      expect(await f, isFalse);
      final gate2 = Completer<void>();
      final h2 = make(ready: () => gate2.future);
      final f2 = h2.handle(u('lhtmoney://chat?homeWidget'));
      h2.clear();
      gate2.complete();
      expect(await f2, isFalse);
      expect(opened, isEmpty);
    });

    test('ý định quá hạn (app không hiện lại kịp) → bỏ, không bật lên sau thao tác khác', () async {
      final gate = Completer<void>();
      final h = make(ready: () => gate.future);
      final f = h.handle(u('lhtmoney://tx/add?type=1&homeWidget'));
      clock = clock.add(const Duration(minutes: 5));
      gate.complete();
      expect(await f, isFalse);
      expect(opened, isEmpty);
    });

    test('lỗi khi mở → dọn dấu, bấm lại chạy được ngay', () async {
      var fail = true;
      final h = make(
        open: (i, t) async {
          if (fail) throw StateError('router');
          opened.add(i.action.id);
          return true;
        },
      );
      expect(await h.handle(u('lhtmoney://tx/add?type=1&homeWidget')), isFalse);
      fail = false;
      expect(await h.handle(u('lhtmoney://tx/add?type=1&homeWidget')), isTrue);
      expect(opened, ['expense']);
    });

    test('URI lạ / rỗng (Android trả "" khi không mở từ widget) → không mở gì, không ném lỗi', () async {
      final h = make();
      expect(await h.handle(u('lhtmoney://tx/remove?type=1')), isFalse);
      expect(await h.handle(u('https://evil.example/tx/add')), isFalse);
      expect(await h.handle(u('')), isFalse);
      expect(await h.handle(null), isFalse);
      expect(opened, isEmpty);
    });
  });

  group('GoRouter + URI widget', () {
    testWidgets('URI thô lọt vào router (deep link nền tảng) → trang chủ, không trang lỗi', (t) async {
      final r = _router(initial: 'lhtmoney://tx/add?type=1', redirect: redirectAppLinks);
      await t.pumpWidget(MaterialApp.router(routerConfig: r));
      await t.pumpAndSettle();
      expect(find.text('HOME'), findsOneWidget);
      expect(find.textContaining('GoException'), findsNothing);
    });

    testWidgets('trùng callback / bấm lại / đổi nút: không chồng form; Back một lần về trang chủ', (t) async {
      var clock = DateTime(2026, 12, 11, 9);
      bool? dirty = false;
      var asked = 0;
      var answer = false;
      final r = _router(redirect: redirectAppLinks);
      final h = WidgetLaunchHandler(
        ready: () async {},
        now: () => clock,
        trace: (_, _, _) {},
        open: (i, target) => navigateWidgetTarget(
          r,
          target,
          topDirty: dirty,
          confirmReplace: () async {
            asked++;
            return answer;
          },
        ),
      );
      await t.pumpWidget(MaterialApp.router(routerConfig: r));
      await t.pumpAndSettle();
      Future<void> tap(String id) async {
        clock = clock.add(const Duration(seconds: 3));
        await h.handle(WidgetActions.uriFor(id));
        await t.pumpAndSettle();
      }

      // initial + stream cùng lần bấm
      final uri = WidgetActions.uriFor('expense');
      await h.handle(uri, source: 'initial');
      await h.handle(uri, source: 'stream');
      await t.pumpAndSettle();
      expect(find.text('FORM 1 form'), findsOneWidget);

      // bấm lại Chi khi form chi đang mở → giữ nguyên
      await tap('expense');
      // đổi sang Chụp đơn khi form chưa nhập → thay form (không chồng)
      await tap('camera');
      expect(find.text('FORM 1 camera'), findsOneWidget);
      // form có nháp → hỏi; chọn Huỷ → giữ nháp
      dirty = true;
      await tap('income');
      expect(asked, 1);
      expect(find.text('FORM 1 camera'), findsOneWidget);
      // đồng ý → thay bằng form thu
      answer = true;
      await tap('income');
      expect(find.text('FORM 2 form'), findsOneWidget);

      r.pop();
      await t.pumpAndSettle();
      expect(find.text('HOME'), findsOneWidget, reason: 'chỉ còn một form trên trang chủ');

      // đóng form rồi bấm lại → mở lại
      dirty = false;
      await tap('scan');
      expect(find.text('FORM 1 scan'), findsOneWidget);
      // màn không phải form: mở phía trên, form bên dưới giữ nguyên
      await tap('accounts');
      expect(find.text('ACCOUNTS'), findsOneWidget);
      await tap('accounts');
      r.pop();
      await t.pumpAndSettle();
      expect(find.text('FORM 1 scan'), findsOneWidget);
      // Tổng quan → về trang chủ
      await tap('home');
      expect(find.text('HOME'), findsOneWidget);
      expect(r.canPop(), isFalse);
    });
  });
}
