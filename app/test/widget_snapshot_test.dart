// Widget màn hình chính (iOS/Android): dữ liệu snapshot, riêng tư, đăng xuất, bộ ghi nối tiếp, mở app từ widget.
// WI-021/022/023/024/025/027/028/029/030/032/033/034/048/049/050/051/054/058/059/060/061/062/063/064/065.
import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:hive_ce/hive.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'package:lht_money/data/important_dates.dart';
import 'package:lht_money/data/local_store.dart';
import 'package:lht_money/data/models.dart';
import 'package:lht_money/data/widget_launch.dart';
import 'package:lht_money/data/widget_snapshot.dart';

/// Cổng ghi giả: lưu vào bộ nhớ, có thể chèn lỗi / trễ ở từng bước.
class FakePort implements WidgetPort {
  final data = <String, Object?>{};
  final log = <String>[];
  int reloads = 0;
  bool failGroup = false, failSave = false, failReload = false;
  Completer<void>? gate;

  @override
  Future<void> setGroup(String groupId) async {
    if (failGroup) throw StateError('group');
    log.add('group:$groupId');
  }

  @override
  Future<void> save(String key, Object? value) async {
    if (gate != null) await gate!.future;
    if (failSave) throw StateError('save');
    data[key] = value;
  }

  @override
  Future<void> reload() async {
    if (failReload) throw StateError('reload');
    reloads++;
  }

  Map<String, dynamic> get snap => jsonDecode(data[WidgetSnapshot.key] as String) as Map<String, dynamic>;
}

void main() {
  late LocalStore store;
  late String acc, cat;
  final now = DateTime(2026, 12, 7, 15);
  String iso(DateTime d) => d.toIso8601String();

  setUpAll(() => initializeDateFormatting('vi'));

  setUp(() async {
    final dir = await Directory.systemTemp.createTemp('lht_widget_snap');
    Hive.init(dir.path);
    for (final b in ['records', 'meta', 'file_meta', 'local_files', 'outbox']) {
      if (Hive.isBoxOpen(b)) await Hive.box<String>(b).clear();
    }
    if (Hive.isBoxOpen('dirty')) await Hive.box<int>('dirty').clear();
    store = LocalStore();
    await store.initForTest(filesDir: '${dir.path}/f');
    store.put(E.appSettings, {'baseCurrencyCode': 'VND', 'financeMonthStartDay': 1, 'firstDayOfWeek': 1});
    store.put(E.currencies, {'code': 'VND', 'name': 'VND', 'symbol': '₫', 'decimals': 0, 'symbolPosition': 1, 'isBase': true});
    acc = store.put(E.accounts, {'name': 'Tiền mặt', 'type': 1, 'currencyCode': 'VND', 'openingBalance': 0})['id'] as String;
    cat = store.put(E.categories, {'name': 'Ăn uống', 'type': 1})['id'] as String;
  });

  void tx(int type, num amount, DateTime at) =>
      store.put(E.transactions, {'type': type, 'amount': amount, 'currencyCode': 'VND', 'accountId': acc, 'categoryId': cat, 'occurredAt': iso(at)});

  group('Snapshot', () {
    test('WI-023/027/028/029/030 thu chi khớp Finance, lịch theo ngày, ngày yêu, ngày quan trọng', () {
      tx(1, 250000, DateTime(2026, 12, 7, 9));
      tx(1, 50000, DateTime(2026, 12, 2, 9));
      tx(2, 15000000, DateTime(2026, 12, 1, 9));
      tx(1, 999, DateTime(2026, 11, 30, 9)); // kỳ trước — không tính
      store.put(E.events, {'title': 'Họp | nhóm\n😀', 'startAt': iso(DateTime(2026, 12, 7, 9)), 'endAt': iso(DateTime(2026, 12, 7, 10))});
      store.put(E.events, {'title': 'Ngày mai', 'startAt': iso(DateTime(2026, 12, 8, 10)), 'endAt': iso(DateTime(2026, 12, 8, 11))});
      store.put(E.loveCounters, {'startDate': '2025-12-07', 'partnerName': 'A'});
      store.put(E.events, {
        'title': 'Sinh nhật',
        'startAt': iso(DateTime(1990, 12, 20)),
        'isAllDay': true,
        'kind': 99,
        'rRule': 'FREQ=YEARLY',
        'isImportant': true,
        'countdownMode': 1,
        'calendarType': 1,
      });
      final s = WidgetSnapshot.build(store, now: now, loggedIn: true);
      final j = s.snapshot;
      expect(j['schemaVersion'], 1);
      expect(j['state'], 'ready');
      expect(j['validUntil'], '2027-01-01');
      expect((j['month'] as Map)['expense'], '300.000 ₫');
      expect((j['month'] as Map)['income'], '15.000.000 ₫');
      final events = (j['events'] as List).cast<Map>();
      expect(events.first['d'], '2026-12-07');
      expect(events.first['title'], 'Họp nhóm 😀', reason: 'bỏ ký tự phân cách, giữ Unicode');
      expect(events.any((e) => e['d'] == '2026-12-08'), isTrue, reason: 'lịch ngày mai có ngày riêng, widget tự lọc hôm nay');
      expect(j['loveStart'], '2025-12-07');
      final imp = j['important'] as Map;
      expect(imp['title'], 'Sinh nhật');
      expect((imp['next'] as List).first, '2026-12-20');
      // Android vẫn đọc khoá rời cũ, cùng giá trị
      expect(s.legacy['month_expense'], '300.000 ₫');
      expect((s.legacy['events'] as String).split('\n').first, '2026-12-07|09:00|Họp nhóm 😀');
      expect(s.legacy['important'], startsWith('Sinh nhật|1|'));
      expect(s.legacy['daily_expense'], contains('2026-12-07|250000'));
      expect(s.entries['love_days'], isNull, reason: 'xoá khoá iOS đời cũ');
    });

    test('WI-025 kỳ tài chính bắt đầu ngày 25 → kỳ và hạn đúng', () {
      store.put(E.appSettings, {...store.all(E.appSettings).first, 'financeMonthStartDay': 25});
      tx(1, 1000, DateTime(2026, 11, 26, 9));
      final j = WidgetSnapshot.build(store, now: now, loggedIn: true).snapshot;
      expect((j['period'] as Map)['start'], '2026-11-25');
      expect(j['validUntil'], '2026-12-25');
      expect((j['month'] as Map)['expense'], '1.000 ₫');
    });

    test('WI-024 tiền tệ gốc khác VND theo cấu hình người dùng', () {
      store.put(E.currencies, {'code': 'USD', 'name': 'USD', 'symbol': r'$', 'decimals': 2, 'symbolPosition': 0, 'isBase': false});
      store.put(E.appSettings, {...store.all(E.appSettings).first, 'baseCurrencyCode': 'USD'});
      final s = WidgetSnapshot.build(store, now: now, loggedIn: true);
      expect((s.snapshot['currency'] as Map)['symbol'], r'$');
      expect(s.legacy['cur_decimals'], 2);
    });

    test('WI-021/022 chưa có giao dịch → empty; có lịch sử nhưng kỳ này 0 → số 0 thật', () {
      expect(WidgetSnapshot.build(store, now: now, loggedIn: true).snapshot['state'], 'empty');
      tx(1, 1000, DateTime(2026, 10, 1, 9));
      final j = WidgetSnapshot.build(store, now: now, loggedIn: true).snapshot;
      expect(j['state'], 'ready');
      expect((j['month'] as Map)['expense'], '0 ₫');
    });

    test('WI-059 chưa đăng nhập và không có dữ liệu → signedOut, không số nào', () {
      final s = WidgetSnapshot.build(store, now: now, loggedIn: false);
      expect(s.snapshot['state'], 'signedOut');
      expect(s.snapshot.containsKey('month'), isFalse);
      expect(s.legacy.values.every((v) => v == null), isTrue);
    });

    test('WI-061/062 ẩn số tiền (kể cả biểu đồ), ẩn tiêu đề lịch, ẩn tên ngày quan trọng', () {
      tx(1, 250000, DateTime(2026, 12, 7, 9));
      store.put(E.events, {'title': 'Khám bệnh riêng', 'startAt': iso(DateTime(2026, 12, 7, 9)), 'endAt': iso(DateTime(2026, 12, 7, 10))});
      store.put(E.events, {
        'title': 'Kỷ niệm bí mật',
        'startAt': iso(DateTime(2020, 12, 20)),
        'isAllDay': true,
        'kind': 99,
        'rRule': 'FREQ=YEARLY',
        'isImportant': true,
        'countdownMode': 1,
        'calendarType': 1,
      });
      WidgetPrefs.save(store, hideAmounts: true, hideEvents: true);
      ImportantPrefs.of(store).copyWith(privateWidget: true).save(store);
      final s = WidgetSnapshot.build(store, now: now, loggedIn: true);
      final raw = jsonEncode(s.entries);
      expect(raw.contains('250'), isFalse, reason: 'không có số tiền nào (kể cả theo ngày)');
      expect(raw.contains('Khám bệnh'), isFalse);
      expect(raw.contains('bí mật'), isFalse);
      expect((s.snapshot['month'] as Map)['expense'], WidgetSnapshot.masked);
      expect(s.snapshot['daily'], isEmpty);
      expect(s.legacy['hide_amounts'], isTrue);
      expect((s.snapshot['privacy'] as Map)['hideAmounts'], isTrue);
    });

    test('Trang chủ ẩn số tiền → widget cũng ẩn', () {
      tx(1, 250000, DateTime(2026, 12, 7, 9));
      store.put(E.appSettings, {
        ...store.all(E.appSettings).first,
        'menuLayoutJson': jsonEncode({
          'home': {'hideMoney': true},
        }),
      });
      expect(WidgetPrefs.of(store).hideAmounts, isTrue);
      expect(WidgetPrefs.homeHidesMoney(store), isTrue);
      expect((WidgetSnapshot.build(store, now: now, loggedIn: true).snapshot['month'] as Map)['expense'], WidgetSnapshot.masked);
    });

    test('WI-063 không có token / mật khẩu trong dữ liệu widget', () {
      store.setMeta('accessToken', 'SECRET-TOKEN');
      store.setMeta('refreshToken', 'SECRET-REFRESH');
      tx(1, 1000, DateTime(2026, 12, 7, 9));
      final raw = jsonEncode(WidgetSnapshot.build(store, now: now, loggedIn: true).entries);
      expect(raw.contains('SECRET'), isFalse);
    });

    test('Fixture dùng chung Flutter ↔ Swift: cùng cấu trúc với snapshot thật, và trùng nguyên văn bản trong test Swift', () {
      final fixture = File('test/fixtures/widget_snapshot_v1.json').readAsStringSync().trim();
      final swift = File('ios/RunnerTests/WidgetSnapshotTests.swift').readAsStringSync();
      expect(swift.contains('#"""\n$fixture\n"""#'), isTrue, reason: 'FIXTURE trong WidgetSnapshotTests.swift phải trùng file fixture');
      tx(1, 1000, DateTime(2026, 12, 7, 9));
      final real = WidgetSnapshot.build(store, now: now, loggedIn: true).snapshot;
      final f = jsonDecode(fixture) as Map<String, dynamic>;
      expect(real.keys.toSet(), f.keys.toSet());
      for (final k in ['privacy', 'currency', 'period', 'month']) {
        expect((real[k] as Map).keys.toSet(), (f[k] as Map).keys.toSet(), reason: k);
      }
    });
  });

  group('Publisher', () {
    WidgetPublisher make(FakePort port, {bool Function()? loggedIn}) =>
        WidgetPublisher(port: port, store: store, loggedIn: loggedIn ?? () => true, now: () => now);

    test('WI-051/054 ghi đủ khoá + reload; lần sau không đổi → bỏ qua (không reload thừa)', () async {
      final port = FakePort();
      final p = make(port);
      tx(1, 1000, DateTime(2026, 12, 7, 9));
      expect(await p.publish(), WidgetPublishOutcome.written);
      expect(port.log, ['group:group.vn.lht.money']);
      expect(port.snap['state'], 'ready');
      expect(port.reloads, 1);
      expect(await p.publish(), WidgetPublishOutcome.unchanged);
      expect(port.reloads, 1);
      tx(1, 2000, DateTime(2026, 12, 7, 10));
      expect(await p.publish(), WidgetPublishOutcome.written);
      expect((port.snap['month'] as Map)['expense'], '3.000 ₫');
    });

    test('WI-058 nhiều yêu cầu dồn dập: chỉ bản mới nhất được ghi, bản cũ không ghi đè', () async {
      final port = FakePort()..gate = Completer<void>();
      final p = make(port);
      tx(1, 1000, DateTime(2026, 12, 7, 9));
      final first = p.publish();
      tx(1, 2000, DateTime(2026, 12, 7, 10));
      final second = p.publish();
      port.gate!.complete();
      port.gate = null;
      final r = await Future.wait([first, second]);
      expect(r.first, WidgetPublishOutcome.superseded);
      expect(r.last, WidgetPublishOutcome.written);
      expect((port.snap['month'] as Map)['expense'], '3.000 ₫');
    });

    test('WI-059/060 đăng xuất giữa lúc đang ghi → bản của người cũ bị huỷ, App Group chỉ còn signedOut', () async {
      final port = FakePort()..gate = Completer<void>();
      final p = make(port);
      tx(1, 777000, DateTime(2026, 12, 7, 9));
      final pending = p.publish();
      await Future<void>.delayed(Duration.zero);
      await store.wipe(); // đăng xuất: kho đổi epoch
      final cleared = p.clear();
      port.gate!.complete();
      port.gate = null;
      expect(await pending, WidgetPublishOutcome.superseded);
      expect(await cleared, WidgetPublishOutcome.written);
      expect(port.snap['state'], 'signedOut');
      expect(jsonEncode(port.data).contains('777'), isFalse);
      expect(port.data['month_expense'], isNull);
      expect(port.data['events'], isNull);
    });

    test('WI-064/065 lỗi được phân loại; reload lỗi không báo "đã ghi"; ghi dở thì lần sau ghi lại đủ', () async {
      tx(1, 1000, DateTime(2026, 12, 7, 9));
      final port = FakePort()..failGroup = true;
      final p = make(port);
      expect(await p.publish(), WidgetPublishOutcome.failed);
      expect(p.lastError, WidgetPublishError.appGroup);
      port
        ..failGroup = false
        ..failSave = true;
      expect(await p.publish(), WidgetPublishOutcome.failed);
      expect(p.lastError, WidgetPublishError.write);
      port
        ..failSave = false
        ..failReload = true;
      expect(await p.publish(), WidgetPublishOutcome.failed);
      expect(p.lastError, WidgetPublishError.reload);
      port.failReload = false;
      tx(1, 1, DateTime(2026, 12, 7, 11));
      expect(await p.publish(), WidgetPublishOutcome.written);
      expect(p.lastError, isNull);
    });
  });

  group('Mở app từ widget', () {
    test('WI-042/043/045/046/047 các đích hợp lệ; tham số homeWidget của iOS bị bỏ qua', () {
      final add = widgetRouteFor(Uri.parse('lhtmoney://tx/add?type=1&homeWidget'))!;
      expect(add.location, '/tx/edit');
      expect(add.extra, {'type': TxType.expense});
      expect(widgetRouteFor(Uri.parse('lhtmoney://tx/add?type=2'))!.extra, {'type': TxType.income}, reason: 'Android cũ (không có homeWidget)');
      expect(widgetRouteFor(Uri.parse('lhtmoney://home?homeWidget'))!.replace, isTrue);
      expect(widgetRouteFor(Uri.parse('lhtmoney://schedule?homeWidget'))!.location, '/schedule');
      expect(widgetRouteFor(Uri.parse('lhtmoney://stats?homeWidget'))!.location, '/stats');
      expect(widgetRouteFor(Uri.parse('lhtmoney://important?homeWidget'))!.location, '/schedule/important');
    });

    test('WI-044/048 URI lạ / route quản trị / scheme khác bị từ chối; không có đích tạo giao dịch tự động', () {
      for (final u in [
        'lhtmoney://admin',
        'lhtmoney://tx/delete?id=1',
        'https://evil.example/tx/add',
        'lhtmoney://settings/delete-account',
        'lhtmoney://tx/add/../admin',
      ]) {
        expect(widgetRouteFor(Uri.parse(u)), isNull, reason: u);
      }
      expect(widgetRouteFor(null), isNull);
      // Kiểu lạ → mặc định khoản chi, chỉ mở form (người dùng tự lưu)
      expect(widgetRouteFor(Uri.parse('lhtmoney://tx/add?type=99'))!.extra, {'type': TxType.expense});
    });

    test('WI-049 bấm liên tục / khởi động nguội + sự kiện bấm cùng lúc → chỉ mở một lần', () {
      var t = DateTime(2026, 12, 7, 9);
      final d = WidgetLaunchDedup(now: () => t);
      final u = Uri.parse('lhtmoney://tx/add?type=1&homeWidget');
      expect(d.accept(u), isTrue);
      expect(d.accept(u), isFalse);
      t = t.add(const Duration(seconds: 2));
      expect(d.accept(u), isTrue);
      expect(d.accept(Uri.parse('lhtmoney://schedule?homeWidget')), isTrue);
    });
  });
}
