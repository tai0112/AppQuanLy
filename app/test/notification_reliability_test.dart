// Độ tin cậy nhắc ngày quan trọng (plan NT01–NT17): resolver hiệu lực, lập lịch dài hạn, allocator toàn nhóm,
// id ổn định, reconcile bằng diff lịch chờ (không cancelAll), single-flight, đổi owner, kết quả có kiểu, UI chi tiết.
// Clock giả 06/12/2026 (Asia/Ho_Chi_Minh, không DST). Lịch chờ của OS được giả lập bằng FakePort — KHÔNG chứng minh
// thiết bị thật đã giao thông báo (phần đó cần kiểm thử trên máy thật, xem docs/notification-reliability.md).
import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hive_ce/hive.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'package:lht_money/core/format.dart';
import 'package:lht_money/data/important_dates.dart';
import 'package:lht_money/data/local_store.dart';
import 'package:lht_money/data/models.dart';
import 'package:lht_money/data/notifications.dart';
import 'package:lht_money/data/notify_intent.dart';
import 'package:lht_money/data/notify_prefs.dart';
import 'package:lht_money/data/reminder_coordinator.dart';
import 'package:lht_money/data/reminder_engine.dart';
import 'package:lht_money/features/important_dates.dart';

/// Lịch chờ giả của hệ điều hành.
class FakePort implements NotifierPort {
  final pending = <int, ({DateTime at, String title, String? payload})>{};
  final log = <String>[];
  var permissionState = NotifyPermission.granted;
  bool pendingReadable = true;
  Set<int> failIds = {};
  Set<int> dropIds = {}; // OS nhận nhưng không giữ (pending thiếu id)
  Completer<void>? gate; // chặn lần schedule đầu để giả lập await chậm
  int scheduleCalls = 0, cancelCalls = 0, cancelAllCalls = 0;
  @override
  String? lastError;

  @override
  Future<ScheduleResult> schedule(int id, DateTime when, String title, String body, {String kind = NotifyKind.reminder, String? payload}) async {
    scheduleCalls++;
    final g = gate;
    if (g != null) {
      gate = null;
      await g.future;
    }
    if (failIds.contains(id)) {
      lastError = 'PlatformException(fake)';
      return ScheduleResult.failed;
    }
    log.add('S$id');
    if (!dropIds.contains(id)) pending[id] = (at: when, title: title, payload: payload);
    return ScheduleResult.accepted;
  }

  @override
  Future<Set<int>?> pendingIds() async => pendingReadable ? pending.keys.toSet() : null;

  @override
  Future<bool> cancel(int id) async {
    cancelCalls++;
    log.add('C$id');
    pending.remove(id);
    return true;
  }

  @override
  Future<void> cancelAll() async {
    cancelAllCalls++;
    pending.clear();
  }

  @override
  Future<NotifyPermission> permission() async => permissionState;

  @override
  Future<ScheduleResult> scheduleTest(int id, {Duration delay = const Duration(seconds: 10)}) async {
    pending.remove(id);
    pending[id] = (at: DateTime.now().add(delay), title: 'test', payload: null);
    return ScheduleResult.accepted;
  }
}

void main() {
  final now = DateTime(2026, 12, 6, 8);
  var n = 0;
  String d(DateTime x) => isoDay(x);
  String hm(DateTime x) => '${d(x)} ${x.hour.toString().padLeft(2, '0')}:${x.minute.toString().padLeft(2, '0')}';
  EventRec ev(
    String start, {
    String? rrule = 'FREQ=YEARLY',
    String? remind,
    int? legacy,
    bool important = true,
    String? until,
    LunarSpec? lunar,
    String? id,
    String title = 'Sinh nhật mẹ',
  }) => EventRec({
    'id': id ?? 'e${n++}',
    'title': title,
    'startAt': '${start}T00:00:00.000+07:00',
    'isAllDay': true,
    'isImportant': important,
    'rRule': rrule,
    'repeatUntil': until,
    'countdownMode': 1,
    'calendarType': lunar == null ? 1 : 2,
    'lunarDateJson': lunar?.encode(),
    'reminderOffsetsJson': remind,
    'remindBeforeMinutes': legacy,
  });
  final spec7109 = const ReminderSpec(days: [7, 1, 0]).encode();
  List<ReminderCandidate> imp(List<EventRec> es, [DateTime? at]) => ImportantPlanner.candidates(es, at ?? now, fmt: Fmt.date);
  List<ReminderCandidate> legacyOf(List<EventRec> es, [DateTime? at]) => EventPlanner.candidates(es, at ?? now, timeFmt: Fmt.time);

  setUpAll(() => initializeDateFormatting('vi'));

  group('NT01–NT03 resolver hiệu lực', () {
    test('N01: quan trọng + legacy 30 phút + 7/1/0 → chỉ 7/1/0, không thêm 30 phút', () {
      final e = ev('2026-12-05', remind: spec7109, legacy: 30);
      final eff = EffectiveEventReminder.of(e);
      expect(eff.mode, ReminderMode.multi);
      expect(eff.describe((m) => 'Trước $m phút'), 'Trước 7 ngày, Trước 1 ngày, Đúng ngày · 09:00');
      expect(legacyOf([e]), isEmpty, reason: 'không lập nhắc 30 phút');
      expect(imp([e]).map((c) => hm(c.at)), ['2027-11-28 09:00', '2027-12-04 09:00', '2027-12-05 09:00']);
    });
    test('N02: quan trọng + [] + legacy → tắt, không fallback', () {
      final e = ev('2026-12-05', remind: const ReminderSpec(days: []).encode(), legacy: 30);
      expect(EffectiveEventReminder.of(e).mode, ReminderMode.off);
      expect(imp([e]), isEmpty);
      expect(legacyOf([e]), isEmpty);
    });
    test('N03: quan trọng + null + legacy → nhắc kiểu cũ, nhãn rõ "(kiểu cũ)", vẫn có lần tới dù xa hơn 14 ngày', () {
      final e = ev('2026-12-05', legacy: 30);
      final eff = EffectiveEventReminder.of(e);
      expect(eff.mode, ReminderMode.legacy);
      expect(eff.describe((m) => 'Trước $m phút'), 'Trước 30 phút (kiểu cũ)');
      expect(legacyOf([e]).map((c) => hm(c.at)), ['2027-12-04 23:30']);
    });
    test('N04: lịch thường còn lưu spec cũ → chỉ legacy', () {
      final e = ev('2026-12-10', rrule: null, remind: spec7109, legacy: 60, important: false);
      expect(EffectiveEventReminder.of(e).mode, ReminderMode.legacy);
      expect(imp([e]), isEmpty);
      expect(legacyOf([e]).map((c) => hm(c.at)), ['2026-12-09 23:00']);
    });
    test('N05–N06: JSON hỏng / phiên bản lạ → không crash, không nhắc, không rơi về legacy; dữ liệu thô giữ nguyên', () {
      for (final raw in ['{bad', '{"v":1,"days":[1],"time":"25:99"}', '[]']) {
        final e = ev('2026-12-10', remind: raw, legacy: 30);
        expect(EffectiveEventReminder.of(e).mode, ReminderMode.invalid, reason: raw);
        expect(imp([e]), isEmpty);
        expect(legacyOf([e]), isEmpty);
        expect(e.reminderOffsetsJson, raw);
      }
      final v2 = ev('2026-12-10', remind: '{"v":2,"days":[1],"time":"09:00","x":1}', legacy: 30);
      expect(inspectReminderSpec(v2.reminderOffsetsJson).status, SpecStatus.unsupported);
      expect(EffectiveEventReminder.of(v2).describe((_) => ''), contains('chưa hỗ trợ'));
    });
    test('N09: bỏ cờ rồi bật lại → giữ spec, không nhắc kép', () {
      final on = ev('2026-12-05', remind: spec7109, legacy: 30);
      final off = EventRec({...on.m, 'isImportant': false});
      expect(EffectiveEventReminder.of(off).mode, ReminderMode.legacy);
      final back = EventRec({...off.m, 'isImportant': true});
      expect(imp([back]).length, 3);
      expect(legacyOf([back]), isEmpty);
    });
    test('N10: null / [] / spec giữ nguyên qua mã hoá (sync roundtrip của chuỗi)', () {
      expect(inspectReminderSpec(null).status, SpecStatus.absent);
      final off = const ReminderSpec(days: []).encode();
      expect(inspectReminderSpec(off).spec!.days, isEmpty);
      expect(inspectReminderSpec(off).status, SpecStatus.ok);
      expect(inspectReminderSpec(spec7109).spec!.encode(), spec7109);
    });
    test('N11–N12: mốc trùng gộp; mốc ngoài 0–365 bỏ; giờ sai → lỗi (không đoán giờ)', () {
      final r = inspectReminderSpec('{"v":1,"days":[1,1,0,999,-3],"time":"07:30"}');
      expect(r.spec!.days, [0, 1]);
      expect(r.spec!.hour, 7);
      expect(inspectReminderSpec('{"v":1,"days":[1],"time":"7h"}').status, SpecStatus.invalid);
    });
  });

  group('NT04, NT11–NT12 tính ngày & lịch dài hạn', () {
    test('N16–N17: sinh nhật 05/12 tại 06/12/2026 → 28/11, 04/12, 05/12/2027 lúc 09:00 (xa hơn 45 ngày vẫn lập)', () {
      final e = ev('2026-12-05', remind: spec7109);
      final c = imp([e]);
      expect(c.take(3).map((x) => hm(x.at)), ['2027-11-28 09:00', '2027-12-04 09:00', '2027-12-05 09:00']);
      expect(c.first.payload, 'event:${e.id}|2027-12-05');
      expect(c.first.key, ImportantPlanner.keyFor(e.id, DateTime(2027, 12, 5), 7));
    });
    test('N18–N20: trước 30 ngày đúng ngày dân sự; đúng ngày 09:00; mốc hôm nay đã qua không lập lại', () {
      final e = ev('2027-01-10', rrule: null, remind: const ReminderSpec(days: [30, 0]).encode());
      expect(imp([e]).map((x) => hm(x.at)), ['2026-12-11 09:00', '2027-01-10 09:00']);
      final today = ev('2026-12-06', rrule: null, remind: const ReminderSpec(days: [0]).encode());
      expect(imp([today], DateTime(2026, 12, 6, 10)), isEmpty);
      expect(imp([today], DateTime(2026, 12, 6, 8)).map((x) => hm(x.at)), ['2026-12-06 09:00']);
    });
    test('N21: mốc qua năm mới', () {
      final e = ev('2027-01-02', rrule: null, remind: const ReminderSpec(days: [7]).encode());
      expect(imp([e]).map((x) => hm(x.at)), ['2026-12-26 09:00']);
    });
    test('N22–N24: 29/2 lặp năm, cuối tháng lặp tháng, RepeatUntil', () {
      final feb = ev('2024-02-29', remind: const ReminderSpec(days: [0]).encode());
      expect(d(imp([feb]).first.at), '2027-02-28');
      final eom = ev(
        '2026-10-31',
        rrule: 'FREQ=MONTHLY',
        remind: const ReminderSpec(days: [0]).encode(),
      );
      expect(imp([eom]).map((x) => d(x.at)), ['2026-12-31', '2027-01-31', '2027-02-28']);
      final until = ev('2020-12-12', until: '2026-12-01', remind: spec7109);
      expect(imp([until]), isEmpty);
    });
    test('N25: một lần đã qua → không sinh lần giả', () {
      expect(imp([ev('2026-11-01', rrule: null, remind: spec7109)]), isEmpty);
    });
    test('N26–N28: âm lịch khớp engine (mùng 1 Tết 2027 = 06/02/2027)', () {
      final tet = ev(
        '2024-02-10',
        lunar: const LunarSpec(day: 1, month: 1, year: 2024),
        remind: const ReminderSpec(days: [1, 0]).encode(),
      );
      expect(imp([tet]).take(2).map((x) => hm(x.at)), ['2027-02-05 09:00', '2027-02-06 09:00']);
    });
    test('N29: ngoài phạm vi âm lịch → không sinh nhắc giả', () {
      final e = ev('2099-01-21', lunar: const LunarSpec(day: 1, month: 1, year: 2099), remind: spec7109);
      expect(imp([e], DateTime(2100, 6, 1)), isEmpty);
    });
    test('N31–N32: ngày dân sự không trôi (DateTime(y, m, d − n), không trừ 24 giờ)', () {
      final at = EffectiveEventReminder.atFor(DateTime(2027, 3, 14), 1, const ReminderSpec(days: [1]));
      expect(hm(at), '2027-03-13 09:00');
      final e = EventRec({
        ...ev('2026-12-12').m,
        'startAt': '2026-12-12T00:00:00.000-08:00',
        'reminderOffsetsJson': const ReminderSpec(days: [0]).encode(),
      });
      expect(d(imp([e]).first.at), '2026-12-12');
    });
    test('N15: chi tiết lần đã qua → mốc của lần tới', () {
      final e = ev('2026-12-05', remind: spec7109);
      expect(d(ImportantPlanner.nextWithFutureMark(e, const ReminderSpec(), now)!), '2027-12-05');
    });
  });

  group('NT05, NT16 allocator toàn nhóm', () {
    ReminderCandidate c(String feature, int dayOffset, {String? entity, int i = 0}) => ReminderCandidate(
      key: '$feature|${entity ?? i}|$dayOffset|$i',
      feature: feature,
      entityId: entity,
      at: now.add(Duration(days: dayOffset, minutes: i)),
      title: 't',
      body: 'b',
    );
    test('N33: thứ tự xác định, tổng trong ngân sách', () {
      final all = [for (var i = 0; i < 200; i++) c(ReminderFeature.event, i % 14, i: i)];
      final a = ReminderAllocator.allocate(all.reversed.toList(), 60);
      final b = ReminderAllocator.allocate(all, 60);
      expect(a.scheduled.map((x) => x.key), b.scheduled.map((x) => x.key));
      expect(a.scheduled, hasLength(60));
      expect(a.deferred, hasLength(140));
    });
    test('N34–N35: nhóm khác vượt cap không chiếm hết slot của ngày quan trọng xa; phần thừa báo hoãn', () {
      final near = [for (var i = 0; i < 100; i++) c(ReminderFeature.custom, 1, i: i)];
      final far = [for (var i = 0; i < 5; i++) c(ReminderFeature.important, 300 + i, entity: 'ev$i')];
      final a = ReminderAllocator.allocate([...near, ...far], 60);
      expect(a.scheduled.where((x) => x.feature == ReminderFeature.important), hasLength(5));
      expect(a.scheduled, hasLength(60));
      expect(a.deferred.every((x) => x.feature == ReminderFeature.custom), isTrue);
    });
    test('N06 cũ: 300 ngày quan trọng nhiều mốc → hữu hạn, mốc gần nhất của từng sự kiện được ưu tiên', () {
      final many = [
        for (var i = 0; i < 300; i++)
          ev(
            d(now.add(Duration(days: 1 + i % 40))),
            rrule: null,
            remind: const ReminderSpec(days: [0, 1, 3, 7, 15, 30]).encode(),
          ),
      ];
      final a = ReminderAllocator.allocate(imp(many), 60);
      expect(a.scheduled, hasLength(60));
      expect(a.scheduled.map((x) => x.key).toSet(), hasLength(60));
    });
  });

  group('NT06 id ổn định & reconcile', () {
    test('N48–N49: id ổn định qua lần chạy; va chạm hash → id riêng', () {
      final keys = ['a', 'b', 'c'];
      final first = ReminderIds.assign(keys, {});
      expect(ReminderIds.assign(keys, first), first);
      final collide = ReminderIds.assign(['x', 'y'], {}, hash: (_) => 42);
      expect(collide.values.toSet(), hasLength(2));
      expect(collide.values.every((id) => ReminderIds.managed(id)), isTrue);
      expect(ReminderIds.managed(ReminderIds.testId), isFalse);
      expect(ReminderIds.managed(250000), isFalse, reason: 'dải thông báo chat');
    });
    test('N41–N44, N37: không đổi → không đụng OS; đổi giờ → lập lại cùng id; key bỏ → hủy; lịch ngoài nhóm giữ nguyên', () {
      final prev = {'k1': ScheduledMeta(1000001, 'fp1', now, 'x'), 'k2': ScheduledMeta(1000002, 'fp2', now, 'x')};
      final same = ReminderReconciler.diff(
        desired: {'k1': (id: 1000001, fp: 'fp1'), 'k2': (id: 1000002, fp: 'fp2')},
        previous: prev,
        pending: {1000001, 1000002, 55},
      );
      expect(same.schedule, isEmpty);
      expect(same.cancel, isEmpty);
      final changed = ReminderReconciler.diff(desired: {'k1': (id: 1000001, fp: 'fp1b')}, previous: prev, pending: {1000001, 1000002, 55, 800123});
      expect(changed.schedule, ['k1']);
      expect(changed.cancel, {1000002, 800123}, reason: 'k2 bỏ + id dải cũ; 55 (ngoài nhóm) giữ');
      final lost = ReminderReconciler.diff(desired: {'k1': (id: 1000001, fp: 'fp1')}, previous: prev, pending: {});
      expect(lost.schedule, ['k1'], reason: 'OS mất lịch → lập lại');
    });
  });

  group('Coordinator (FakePort + kho thật)', () {
    late LocalStore store;
    late FakePort port;
    var owner = 'u1';
    ReminderCoordinator make({DateTime? at}) =>
        ReminderCoordinator(store: store, port: port, owner: () => owner, prefs: () => NotifyPrefs.of(store), clock: () => at ?? now, mobile: true);

    setUp(() async {
      final dir = await Directory.systemTemp.createTemp('lht_notify');
      Hive.init(dir.path);
      store = LocalStore();
      await store.initForTest(filesDir: '${dir.path}/f');
      for (final e in store.all(E.events).toList()) {
        store.remove(E.events, e['id'] as String);
      }
      store.setMeta(ReminderCoordinator.metaKey, null);
      store.setMeta(ReminderConfig.metaKey, null);
      // Hộp Hive dùng chung giữa các test → đặt lại cấu hình thông báo / riêng tư.
      NotifyPrefs({}).save(store);
      const ImportantPrefs().save(store);
      port = FakePort();
      owner = 'u1';
    });

    Map<String, dynamic> putEvent(EventRec e) => store.put(E.events, {...e.m, 'deletedAt': null});

    test('N16/N62 logic: lập lịch xa, xác minh pending; chạy lại không đổi → không cancel/schedule dư (N41, N54)', () async {
      final e = ev('2026-12-05', remind: spec7109, legacy: 30, id: 'mom');
      putEvent(e);
      final c = make();
      await c.runNow();
      final keys = [
        for (final off in [7, 1, 0]) ImportantPlanner.keyFor('mom', DateTime(2027, 12, 5), off),
      ];
      for (final k in keys) {
        expect(c.statusOf(k)!.result, ScheduleResult.pendingVerified);
      }
      expect(port.pending.values.map((p) => hm(p.at)).toSet(), containsAll(['2027-11-28 09:00', '2027-12-04 09:00', '2027-12-05 09:00']));
      expect(port.pending.values.where((p) => p.title.contains('Sắp tới')), isEmpty, reason: 'không có nhắc 30 phút');
      final calls = (port.scheduleCalls, port.cancelCalls);
      store.put(E.transactions, {'amount': 1, 'type': 1});
      await c.runNow();
      expect((port.scheduleCalls, port.cancelCalls), calls);
      expect(port.cancelAllCalls, 0);
      c.dispose();
    });

    test('N42–N45: đổi giờ → cùng id; đổi ngày → hủy key cũ; xóa → hủy; tắt nhóm → hủy đúng scope', () async {
      putEvent(ev('2026-12-05', remind: spec7109, id: 'mom'));
      final c = make();
      await c.runNow();
      final k0 = ImportantPlanner.keyFor('mom', DateTime(2027, 12, 5), 0);
      final id0 = c.statusOf(k0)!.id!;
      putEvent(
        ev(
          '2026-12-05',
          remind: const ReminderSpec(days: [7, 1, 0], hour: 7).encode(),
          id: 'mom',
        ),
      );
      await c.runNow();
      expect(c.statusOf(k0)!.id, id0);
      expect(hm(port.pending[id0]!.at), '2027-12-05 07:00');
      putEvent(ev('2026-12-20', remind: spec7109, id: 'mom'));
      await c.runNow();
      expect(port.pending.containsKey(id0), isFalse);
      expect(port.pending.values.where((p) => d(p.at).endsWith('-12-05') || d(p.at).endsWith('-11-28')), isEmpty, reason: 'key ngày cũ đã hủy');
      expect(port.pending.values.map((p) => d(p.at)), containsAll(['2026-12-13', '2026-12-19', '2026-12-20']));
      store.remove(E.events, 'mom');
      await c.runNow();
      expect(port.pending, isEmpty);
      putEvent(ev('2026-12-20', remind: spec7109, id: 'mom'));
      NotifyPrefs.of(store).withKind(NotifyKind.reminder, {'enabled': false}).save(store);
      await c.runNow();
      expect(port.pending, isEmpty);
      expect(c.statuses.every((s) => s.result == ScheduleResult.disabled), isTrue);
      c.dispose();
    });

    test('N37: lịch ngoài nhóm quản lý không bị xóa và được tính vào ngân sách', () async {
      for (var i = 0; i < 58; i++) {
        port.pending[3000000 + i] = (at: now, title: 'x', payload: null);
      }
      putEvent(ev('2026-12-05', remind: spec7109, id: 'mom'));
      final c = make();
      await c.runNow();
      expect(c.budget, 2);
      expect(port.pending.keys.where((id) => id >= 3000000), hasLength(58));
      expect(c.statuses.where((s) => s.result == ScheduleResult.capacityDeferred), hasLength(1));
      expect(c.statuses.firstWhere((s) => s.result == ScheduleResult.capacityDeferred).label, contains('vượt giới hạn'));
      c.dispose();
    });

    test('N38–N40: plugin lỗi → không báo thành công; OS không giữ id → không verified; pending không đọc được → chỉ "đã gửi"', () async {
      putEvent(
        ev(
          '2026-12-05',
          remind: const ReminderSpec(days: [0]).encode(),
          id: 'mom',
        ),
      );
      final key = ImportantPlanner.keyFor('mom', DateTime(2027, 12, 5), 0);
      final id = ReminderIds.assign([key], {})[key]!;
      port.failIds = {id};
      final c = make();
      await c.runNow();
      expect(c.statusOf(key)!.result, ScheduleResult.failed);
      expect(c.lastError, isNotNull);
      expect(c.lastSuccessAt, isNull);
      port
        ..failIds = {}
        ..dropIds = {id};
      await c.runNow();
      expect(c.statusOf(key)!.result, ScheduleResult.failed);
      expect(c.statusOf(key)!.reason, contains('OS'));
      port
        ..dropIds = {}
        ..pendingReadable = false;
      await c.runNow();
      expect(c.statusOf(key)!.result, ScheduleResult.accepted);
      c.dispose();
    });

    test('N46–N47: hai lần chạy chồng nhau / kho đổi giữa await → lượt mới thắng, không trùng lịch', () async {
      putEvent(
        ev(
          '2026-12-05',
          remind: const ReminderSpec(days: [0]).encode(),
          id: 'mom',
        ),
      );
      final c = make();
      final gate = Completer<void>();
      port.gate = gate;
      final first = c.runNow();
      await Future<void>.delayed(Duration.zero);
      putEvent(
        ev(
          '2026-12-20',
          remind: const ReminderSpec(days: [0]).encode(),
          id: 'mom',
        ),
      );
      final second = c.runNow();
      gate.complete();
      await Future.wait([first, second]);
      expect(port.pending.values.map((p) => d(p.at)).toList()..sort(), ['2026-12-20', '2027-12-20'], reason: 'chỉ lịch của dữ liệu mới, không trùng');
      c.dispose();
    });

    test('N50–N51: đổi tài khoản → lịch của owner cũ bị hủy, không lộ thông báo cũ', () async {
      putEvent(ev('2026-12-05', remind: spec7109, id: 'mom'));
      final c = make();
      await c.runNow();
      expect(port.pending, hasLength(3));
      owner = 'u2';
      store.remove(E.events, 'mom');
      await c.runNow();
      expect(port.pending, isEmpty);
      c.dispose();
    });

    test('N50 (pending không đọc được): registry owner cũ vẫn bị hủy theo metadata', () async {
      putEvent(ev('2026-12-05', remind: spec7109, id: 'mom'));
      final c = make();
      await c.runNow();
      port.pendingReadable = false;
      owner = 'u2';
      store.remove(E.events, 'mom');
      await c.runNow();
      expect(port.pending, isEmpty);
      c.dispose();
    });

    test('N55: quyền bị từ chối → không lập, báo đúng lý do; N56 cấp lại → lập', () async {
      putEvent(ev('2026-12-05', remind: spec7109, id: 'mom'));
      port.permissionState = NotifyPermission.denied;
      final c = make();
      await c.runNow();
      expect(port.pending, isEmpty);
      expect(c.statuses.every((s) => s.result == ScheduleResult.permissionDenied), isTrue);
      port.permissionState = NotifyPermission.granted;
      await c.runNow();
      expect(port.pending, hasLength(3));
      c.dispose();
    });

    test('N90: nâng cấp từ bộ lập lịch cũ → dọn id dải cũ, không nhắc kép', () async {
      port.pending[800123] = (at: now, title: 'old', payload: null);
      port.pending[1005] = (at: now, title: 'old', payload: null);
      putEvent(ev('2026-12-05', remind: spec7109, id: 'mom'));
      final c = make();
      await c.runNow();
      expect(port.pending.keys.where((id) => id < ReminderIds.base), isEmpty);
      expect(port.pending, hasLength(3));
      c.dispose();
    });

    test('N59: chế độ riêng tư → tiêu đề không lộ tên sự kiện', () async {
      const ImportantPrefs(privateNotify: true).save(store);
      putEvent(ev('2026-12-05', remind: spec7109, id: 'mom'));
      final c = make();
      await c.runNow();
      expect(port.pending.values.every((p) => !p.title.contains('Sinh nhật')), isTrue);
      c.dispose();
    });

    test('N60–N61: thông báo thử dùng id riêng, thử hai lần không tích tụ, không đụng lịch thật', () async {
      putEvent(ev('2026-12-05', remind: spec7109, id: 'mom'));
      final c = make();
      await c.runNow();
      await c.sendTest();
      await c.sendTest();
      expect(port.pending.keys.where((id) => id == ReminderIds.testId), hasLength(1));
      expect(port.pending, hasLength(4));
      await c.runNow();
      expect(port.pending.containsKey(ReminderIds.testId), isTrue, reason: 'reconcile không hủy thông báo thử');
      c.dispose();
    });

    test('Cấu hình chung (máy chủ): ngân sách, số lần lập trước, mốc mặc định — áp cho mọi tài khoản trên máy', () async {
      ReminderConfig.store(store, {
        'version': 'abc',
        'importantDefaultDays': [3, 0],
        'importantDefaultTime': '08:15',
        'importantMaxOccurrences': 1,
        'maxPending': 10,
      });
      for (var i = 0; i < 8; i++) {
        port.pending[3000000 + i] = (at: now, title: 'x', payload: null);
      }
      expect(ReminderConfig.of(store).defaultSpec.encode(), const ReminderSpec(days: [0, 3], hour: 8, minute: 15).encode());
      putEvent(ev('2026-12-05', remind: spec7109, id: 'mom'));
      final c = ReminderCoordinator(store: store, port: port, owner: () => owner, prefs: () => NotifyPrefs.of(store), clock: () => now, mobile: true);
      await c.runNow();
      expect(c.cap, 10);
      expect(port.pending.keys.where(ReminderIds.managed), hasLength(2), reason: 'ngân sách 10 − 8 lịch ngoài nhóm');
      owner = 'u2';
      expect(c.config.version, 'abc', reason: 'cấu hình lưu theo máy, không theo tài khoản');
      store.setMeta(ReminderConfig.metaKey, null);
      c.dispose();
    });

    test('Cấu hình chung sai khung → từng trường về mặc định (không tin mù dữ liệu mạng)', () {
      final c = ReminderConfig.fromJson({
        'maxPending': 500,
        'importantDefaultTime': '99:00',
        'importantDefaultDays': 'x',
        'importantDayOptions': [],
        'retryBackoffSeconds': [1],
      });
      expect(c.maxPending, 60);
      expect(c.defaultHour, 9);
      expect(c.defaultDays, [7, 1, 0]);
      expect(c.dayOptions, [0, 1, 3, 7, 15, 30]);
      expect(c.retryBackoffSeconds, isEmpty);
    });

    test('N82: lịch thường nhắc 30 phút vẫn hoạt động', () async {
      putEvent(
        EventRec({...ev('2026-12-07', rrule: null, legacy: 30, important: false, id: 'meet').m, 'startAt': '2026-12-07T10:00:00.000+07:00', 'isAllDay': false}),
      );
      final c = make();
      await c.runNow();
      expect(port.pending.values.map((p) => hm(p.at)), ['2026-12-07 09:30']);
      c.dispose();
    });

    test('N89: 1000 sự kiện → planner + allocator hữu hạn, nhanh', () {
      final many = [for (var i = 0; i < 1000; i++) ev(d(now.add(Duration(days: i % 365))), remind: spec7109, legacy: 30)];
      final sw = Stopwatch()..start();
      final cands = [...imp(many), ...legacyOf(many)];
      final a = ReminderAllocator.allocate(cands, 60);
      sw.stop();
      expect(a.scheduled, hasLength(60));
      // Ngưỡng rộng cho máy CI; số đo thật in ra để theo dõi (không coi là số đo thiết bị).
      // ignore: avoid_print
      print('N89: ${cands.length} ứng viên, ${sw.elapsedMilliseconds} ms');
      expect(sw.elapsedMilliseconds, lessThan(3000));
    });
  });

  group('NT15 điều hướng payload', () {
    test('N76/N79: payload event giữ id + ngày, không chứa nội dung', () {
      final e = ev('2026-12-05', remind: spec7109, id: 'mom');
      final p = imp([e]).first.payload!;
      expect(p, 'event:mom|2027-12-05');
      expect(p.contains('Sinh nhật'), isFalse);
      expect(NotifyIntent.parse(p), isNotNull);
    });
  });

  group('NT01, NT08 UI chi tiết', () {
    Widget wrap(Widget w) => MaterialApp(
      home: Scaffold(body: SingleChildScrollView(child: w)),
    );
    testWidgets('N13: chi tiết sinh nhật 7/1/0 + legacy 30 phút → không có dòng 30 phút, liệt kê ngày giờ từng mốc', (t) async {
      final e = ev('2026-12-05', remind: spec7109, legacy: 30);
      await t.pumpWidget(wrap(ImportantCountdownBlock(event: e, color: Colors.pink, now: now)));
      expect(find.textContaining('30 phút'), findsNothing);
      expect(find.text('Trước 7 ngày, Trước 1 ngày, Đúng ngày · 09:00'), findsOneWidget);
      expect(find.textContaining('28/11/2027'), findsOneWidget);
      expect(find.textContaining('Đã lưu · chưa lập lịch trên máy này'), findsNWidgets(3));
      expect(find.textContaining('Đã gửi'), findsNothing);
    });
    testWidgets('N02 UI: đã tắt hiển thị rõ; N15: lần đang xem đã qua', (t) async {
      await t.pumpWidget(
        wrap(
          ImportantCountdownBlock(
            event: ev('2026-12-05', remind: const ReminderSpec(days: []).encode()),
            color: Colors.pink,
            now: now,
          ),
        ),
      );
      expect(find.text('Đã tắt'), findsOneWidget);
      await t.pumpWidget(
        wrap(
          ImportantCountdownBlock(
            event: ev('2026-12-05', remind: spec7109),
            color: Colors.pink,
            now: now,
            occurrence: DateTime(2026, 12, 5),
          ),
        ),
      );
      expect(find.textContaining('đã qua'), findsOneWidget);
      expect(find.textContaining('05/12/2027'), findsWidgets);
    });
    testWidgets('N85: 320dp, cỡ chữ ×2 không tràn', (t) async {
      t.view.physicalSize = const Size(320, 1400);
      t.view.devicePixelRatio = 1;
      addTearDown(t.view.reset);
      await t.pumpWidget(
        MediaQuery(
          data: const MediaQueryData(size: Size(320, 1400), textScaler: TextScaler.linear(2)),
          child: wrap(
            ImportantCountdownBlock(
              event: ev('2026-12-05', remind: spec7109, title: 'Sinh nhật mẹ rất rất dài dài dài'),
              color: Colors.pink,
              now: now,
            ),
          ),
        ),
      );
      expect(t.takeException(), isNull);
    });
  });
}
