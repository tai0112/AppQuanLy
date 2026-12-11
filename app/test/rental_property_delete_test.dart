// Xoá nhà cho thuê: chỉ nhà nhập nhầm / chưa sử dụng; chờ máy chủ xác nhận; mất mạng / bị từ chối không xoá dở;
// kỳ đang mở chặn (mở đúng kỳ); có lịch sử → lưu trữ; không đụng người thuê / nhà khác / giao dịch.
import 'dart:io';

import 'package:dio/dio.dart' show CancelToken;
import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hive_ce/hive.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'package:lht_money/core/theme.dart';
import 'package:lht_money/data/api.dart';
import 'package:lht_money/data/local_store.dart';
import 'package:lht_money/data/logic.dart';
import 'package:lht_money/data/rental.dart';
import 'package:lht_money/data/rental_actions.dart';
import 'package:lht_money/features/rental.dart';
import 'package:lht_money/providers.dart';

/// Máy chủ giả cho /sync/push: [respond] quyết định chấp nhận / từ chối; [error] mô phỏng mất mạng / 5xx.
class _FakeApi extends ApiClient {
  _FakeApi(super.store);
  ApiException? error;
  String? rejectReason;
  final pushes = <List<Map<String, dynamic>>>[];

  @override
  bool get isLoggedIn => true;

  @override
  Future<T> post<T>(String path, [Object? body]) async {
    final changes = ((body as Map)['changes'] as List).cast<Map<String, dynamic>>();
    pushes.add(changes);
    if (error != null) throw error!;
    final ids = changes.map((c) => (c['data'] as Map)['id'] as String).toList();
    return <String, dynamic>{
      'accepted': rejectReason == null ? ids : <String>[],
      'rejected': rejectReason == null
          ? <dynamic>[]
          : [
              for (final id in ids) {'entity': changes.first['entity'], 'id': id, 'reason': rejectReason},
            ],
    } as T;
  }

  @override
  Future<T> get<T>(String path, {Map<String, dynamic>? query, CancelToken? cancelToken}) async => <String, dynamic>{} as T;
}

void main() {
  late LocalStore store;
  late RentalActions a;
  late _FakeApi api;
  final now = DateTime.now();
  final month = DateTime(now.year, now.month);

  late String filesDir;

  setUpAll(() async {
    await initializeDateFormatting('vi');
    final dir = await Directory.systemTemp.createTemp('lht_rental_del');
    Hive.init(dir.path);
    filesDir = '${dir.path}/f';
  });

  setUp(() async {
    // Không đóng Hive giữa các ca: widget test để lại lệnh ghi chờ trong vùng thời gian giả → Hive.close() chờ mãi.
    store = LocalStore();
    await store.initForTest(filesDir: filesDir);
    services = Services.forTest(store);
    for (final entity in [...rentalTables, E.appSettings]) {
      for (final rec in store.all(entity, includeDeleted: true).toList()) {
        store.discardLocal(entity, rec['id'] as String);
      }
    }
    for (final k in ['needFullPull', 'rental.property']) {
      store.setMeta(k, null);
    }
    store.put(E.appSettings, {'baseCurrencyCode': 'VND', 'financeMonthStartDay': 1, 'firstDayOfWeek': 1});
    a = RentalActions(store);
    api = _FakeApi(store);
  });

  /// Nhà tạo nhanh (3 tầng, 3 công tơ, 5 khoản phí) đã đồng bộ — chưa dùng.
  String fresh(String name) {
    final pid = a.createProperty(name: name, floorNames: ['T1', 'T2', 'T3'], fees: RentalActions.starterFees());
    for (final e in [E.rentalProperties, E.rentalFloors, E.rentalMeters, E.rentalFeeTemplates]) {
      for (final r in store.all(e)) {
        store.markSynced(e, r['id'] as String);
      }
    }
    return pid;
  }

  int alive(String entity, String pid) => store.all(entity).where((r) => r['propertyId'] == pid).length;

  test('DEL01: nhà mới chỉ có cấu hình tạo sẵn → máy chủ chấp nhận → xoá nhà + tầng + công tơ + phí; nhà khác, người thuê giữ nguyên', () async {
    final pid = fresh('Nhà nhầm');
    final other = fresh('Nhà khác');
    final tenant = store.put(E.rentalTenants, {'name': 'Chị Lan'})['id'] as String;
    final deps = a.propertyDeps(pid);
    expect(deps.removal, PropertyRemoval.delete);
    expect(deps.configSummary, '3 tầng, 3 công tơ, 5 khoản phí');

    expect(await a.deleteProperty(pid, api), PropertyDeleteResult.deleted);
    expect(api.pushes.single.single['entity'], E.rentalProperties, reason: 'chỉ gửi tombstone nhà — máy chủ xoá cấu hình con cùng lần lưu');
    expect(api.pushes.single.single['data']['deletedAt'], isNotNull);
    expect(store.get(E.rentalProperties, pid), isNull);
    for (final e in [E.rentalFloors, E.rentalMeters, E.rentalFeeTemplates]) {
      expect(alive(e, pid), 0, reason: e);
      expect(alive(e, other), greaterThan(0), reason: 'nhà khác: $e');
    }
    expect(store.get(E.rentalTenants, tenant), isNotNull);
    expect(store.dirtyRecords().where((r) => r.data['propertyId'] == pid || r.data['id'] == pid), isEmpty, reason: 'không đẩy lặp');

    // Bấm lại / gửi lại: không lỗi, không gửi thêm
    expect(await a.deleteProperty(pid, api), PropertyDeleteResult.deleted);
    expect(api.pushes.length, 1);
  });

  test('DEL02: mất mạng / 5xx → chưa xoá gì, thử lại được', () async {
    final pid = fresh('Nhà nhầm');
    for (final err in [ApiException('Không kết nối được máy chủ', offline: true), ApiException('Lỗi máy chủ (503)', status: 503)]) {
      api.error = err;
      expect(await a.deleteProperty(pid, api), PropertyDeleteResult.offline);
      expect(store.get(E.rentalProperties, pid), isNotNull);
      expect(alive(E.rentalFloors, pid), 3);
      expect(store.isDirty(E.rentalProperties, pid), isFalse, reason: 'không để lại tombstone chờ đẩy');
    }
    api.error = null;
    expect(await a.deleteProperty(pid, api), PropertyDeleteResult.deleted);
  });

  test('DEL03: máy chủ từ chối (thiết bị khác vừa ghi dữ liệu / mở kỳ) → không xoá dở, kéo lại', () async {
    final pid = fresh('Nhà nhầm');
    for (final (reason, result) in [('rental_in_use', PropertyDeleteResult.inUse), ('rental_period_open', PropertyDeleteResult.periodOpen)]) {
      api.rejectReason = reason;
      store.setMeta('needFullPull', null);
      expect(await a.deleteProperty(pid, api), result);
      expect(store.get(E.rentalProperties, pid), isNotNull);
      expect(alive(E.rentalMeters, pid), 3);
      expect(store.meta('needFullPull'), '1');
    }
  });

  test('DEL04: kỳ đang mở chặn — chỉ ra đúng kỳ; xoá kỳ nháp rồi xoá nhà được', () async {
    final pid = fresh('Nhà nhầm');
    final per = a.ensurePeriod(RProperty(store.get(E.rentalProperties, pid)!), month);
    final deps = a.propertyDeps(pid);
    expect(deps.removal, PropertyRemoval.periodOpen);
    expect(deps.blockingPeriod!.id, per.id);
    expect(await a.deleteProperty(pid, api), PropertyDeleteResult.periodOpen);
    expect(api.pushes, isEmpty, reason: 'chặn ngay trên máy, không gửi');

    a.deletePeriod(per);
    expect(a.propertyDeps(pid).removal, PropertyRemoval.delete);
    expect(await a.deleteProperty(pid, api), PropertyDeleteResult.deleted);
  });

  test('DEL05: có lịch sử (phạm vi thuê / chỉ số) → chỉ lưu trữ; lưu trữ giữ nguyên dữ liệu', () async {
    final pid = fresh('Nhà đang cho thuê');
    final floor = store.all(E.rentalFloors).firstWhere((f) => f['propertyId'] == pid)['id'] as String;
    final meter = store.all(E.rentalMeters).firstWhere((m) => m['propertyId'] == pid)['id'] as String;
    a.saveReading(meterId: meter, day: month, milli: 1000000);
    expect(a.propertyDeps(pid).removal, PropertyRemoval.archiveOnly);
    expect(a.propertyDeps(pid).historyReasons, ['1 chỉ số công tơ đã ghi']);
    final tid = store.put(E.rentalTenants, {'name': 'Anh B'})['id'] as String;
    store.put(E.rentalOccupancies, {'tenantId': tid, 'propertyId': pid, 'floorId': floor, 'effectiveFrom': isoDay(month), 'headcount': 1});
    expect(a.propertyDeps(pid).historyReasons, ['1 phạm vi thuê', '1 chỉ số công tơ đã ghi']);
    expect(await a.deleteProperty(pid, api), PropertyDeleteResult.inUse);
    expect(api.pushes, isEmpty);

    a.archive(E.rentalProperties, pid);
    expect(RProperty(store.get(E.rentalProperties, pid)!).archived, isTrue);
    expect(store.all(E.rentalReadings).length, 1);
  });

  test('DEL06: chưa đăng nhập (dùng trên máy) → xoá ngay trên máy', () async {
    final pid = a.createProperty(name: 'Nhà thử', floorNames: ['T1']);
    expect(await a.deleteProperty(pid, null), PropertyDeleteResult.deleted);
    expect(store.get(E.rentalProperties, pid), isNull);
    expect(alive(E.rentalFloors, pid), 0);
  });

  test('DEL07: tombstone nhà đi qua đồng bộ thường bị từ chối → bỏ bản máy, kéo lại (không kẹt nhà đã xoá trên máy)', () {
    final pid = fresh('Nhà');
    store.remove(E.rentalProperties, pid);
    store.markRejected(E.rentalProperties, pid, 'rental_in_use');
    expect(store.isDirty(E.rentalProperties, pid), isFalse);
    expect(store.meta('needFullPull'), '1');
  });

  Widget app(Widget home) => ProviderScope(
    child: MaterialApp(
      theme: buildTheme(Brightness.light, AppColors.seeds.first),
      locale: const Locale('vi'),
      supportedLocales: const [Locale('vi')],
      localizationsDelegates: const [GlobalMaterialLocalizations.delegate, GlobalWidgetsLocalizations.delegate, GlobalCupertinoLocalizations.delegate],
      home: home,
    ),
  );

  Future<void> frames(WidgetTester t, [int n = 30]) async {
    for (var i = 0; i < n; i++) {
      await t.pump(const Duration(milliseconds: 16));
    }
  }

  testWidgets('DEL-UI: xoá phải gõ đúng tên nhà; tách khỏi Lưu trữ; xong quay lại và nhà biến mất', (t) async {
    t.view.physicalSize = const Size(360 * 3, 780 * 3);
    t.view.devicePixelRatio = 3;
    addTearDown(t.view.reset);
    final pid = a.createProperty(name: 'Nhà nhầm', floorNames: ['T1'], fees: RentalActions.starterFees());
    await t.pumpWidget(
      app(
        Builder(
          builder: (c) => Scaffold(
            body: Center(
              child: TextButton(
                onPressed: () => Navigator.of(c).push(
                  MaterialPageRoute<void>(
                    builder: (_) => RentalSettingsPage(propertyId: pid, section: 'house'),
                  ),
                ),
                child: const Text('mở'),
              ),
            ),
          ),
        ),
      ),
    );
    await t.tap(find.text('mở'));
    await frames(t);
    await t.scrollUntilVisible(find.byKey(const ValueKey('deleteProperty')), 300, scrollable: find.byType(Scrollable).first);
    await t.drag(find.byType(Scrollable).first, const Offset(0, -300));
    await frames(t);
    expect(find.text('Lưu trữ nhà'), findsOneWidget);
    expect(find.textContaining('Xoá cả 1 tầng, 1 công tơ, 5 khoản phí'), findsOneWidget);
    await t.tap(find.byKey(const ValueKey('deleteProperty')));
    await frames(t);
    FilledButton okBtn() => t.widget<FilledButton>(find.widgetWithText(FilledButton, 'Xoá nhà'));
    expect(okBtn().onPressed, isNull, reason: 'chưa gõ tên');
    await t.enterText(find.byKey(const ValueKey('deletePropertyName')), 'Nhà khác');
    await t.pump();
    expect(okBtn().onPressed, isNull);
    await t.enterText(find.byKey(const ValueKey('deletePropertyName')), 'Nhà nhầm');
    await t.pump();
    await t.tap(find.widgetWithText(FilledButton, 'Xoá nhà'));
    await frames(t, 60);
    expect(store.get(E.rentalProperties, pid), isNull);
    expect(find.text('mở'), findsOneWidget, reason: 'quay lại màn trước');
    expect(t.takeException(), isNull);
  });

  testWidgets('DEL-UI2: kỳ đang mở → hiện kỳ chặn + nút Mở kỳ; có lịch sử → Xoá bị khoá, gợi ý Lưu trữ', (t) async {
    t.view.physicalSize = const Size(360 * 3, 780 * 3);
    t.view.devicePixelRatio = 3;
    addTearDown(t.view.reset);
    final pid = a.createProperty(name: 'Nhà có kỳ', floorNames: ['T1']);
    a.ensurePeriod(RProperty(store.get(E.rentalProperties, pid)!), month);
    await t.pumpWidget(app(RentalSettingsPage(propertyId: pid, section: 'house')));
    await frames(t);
    await t.scrollUntilVisible(find.byKey(const ValueKey('deleteProperty')), 300, scrollable: find.byType(Scrollable).first);
    await t.drag(find.byType(Scrollable).first, const Offset(0, -300));
    await frames(t);
    expect(find.textContaining('Tháng ${month.month}/${month.year} đang mở'), findsOneWidget);
    expect(find.widgetWithText(TextButton, 'Mở kỳ'), findsOneWidget);
    expect(t.widget<ListTile>(find.byKey(const ValueKey('deleteProperty'))).onTap, isNull);

    final meter = store.all(E.rentalMeters).first['id'] as String;
    a.saveReading(meterId: meter, day: month, milli: 5000);
    await frames(t);
    expect(find.textContaining('dùng Lưu trữ để giữ lịch sử'), findsOneWidget);
    expect(find.widgetWithText(TextButton, 'Mở kỳ'), findsNothing);
  });
}
