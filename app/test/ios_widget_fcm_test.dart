// Kiểm thử dữ liệu Home Widget, ẩn tiền, và retry APNs token trước FCM getToken trên iOS.
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hive_ce/hive.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'package:lht_money/data/background.dart';
import 'package:lht_money/data/local_store.dart';
import 'package:lht_money/data/models.dart';
import 'package:lht_money/data/push_service.dart';
import 'package:lht_money/features/registry.dart';
import 'package:lht_money/providers.dart';

void main() {
  late LocalStore store;
  late Services s;

  setUpAll(() => initializeDateFormatting('vi'));

  setUp(() async {
    final dir = await Directory.systemTemp.createTemp('lht_widget_fcm');
    Hive.init(dir.path);
    for (final b in ['records', 'meta', 'file_meta', 'local_files', 'outbox']) {
      if (Hive.isBoxOpen(b)) await Hive.box<String>(b).clear();
    }
    if (Hive.isBoxOpen('dirty')) await Hive.box<int>('dirty').clear();
    store = LocalStore();
    await store.initForTest(filesDir: '${dir.path}/f');
    s = Services.forTest(store);
    store.put(E.appSettings, {'baseCurrencyCode': 'VND', 'financeMonthStartDay': 1});
    store.put(E.currencies, {'code': 'VND', 'name': 'VND', 'symbol': '₫', 'decimals': 0, 'isBase': true});
  });

  test('buildHomeWidgetPayload đồng bộ love_start, events, month_end và ẩn tiền', () {
    final now = DateTime(2026, 12, 16, 10, 0);
    final acc = store.put(E.accounts, {'name': 'Ví', 'type': 1, 'currencyCode': 'VND', 'openingBalance': 0})['id'] as String;
    store.put(E.transactions, {
      'type': TxType.expense,
      'amount': 250000,
      'currencyCode': 'VND',
      'accountId': acc,
      'occurredAt': now.toIso8601String(),
    });
    store.put(E.loveCounters, {'startDate': '2026-01-01', 'partnerName': 'A'});
    store.put(E.events, {
      'title': 'Họp nhóm',
      'startAt': DateTime(2026, 12, 16, 9, 30).toIso8601String(),
      'allDay': false,
    });

    final p1 = buildHomeWidgetPayload(s, now: now);
    expect(p1['love_start'], '2026-01-01');
    expect(p1['month_end'], '2027-01-01');
    expect(p1['hide_money'], false);
    expect(p1['month_expense'], contains('250.000'));
    expect(p1['events'], contains('2026-12-16|09:30|Họp nhóm'));

    // Bật ẩn tiền → widget che số và xoá daily_expense
    HomeLayout.defaults().copyWith(hideMoney: true).save(store);
    final p2 = buildHomeWidgetPayload(s, now: now);
    expect(p2['hide_money'], true);
    expect(p2['month_expense'], '••••••');
    expect(p2['month_income'], '••••••');
    expect(p2['daily_expense'], '');
  });

  test('resolveFcmTokenWithApnsRetry chờ APNs trên iOS và bỏ qua trên Android', () async {
    var apnsCalls = 0;
    final iosToken = await resolveFcmTokenWithApnsRetry(
      platform: TargetPlatform.iOS,
      delays: const [Duration.zero, Duration.zero, Duration.zero],
      getApnsToken: () async {
        apnsCalls++;
        return apnsCalls >= 3 ? 'apns-ok' : null;
      },
      getFcmToken: () async => 'fcm-ios',
    );
    expect(iosToken, 'fcm-ios');
    expect(apnsCalls, 3);

    // APNs không bao giờ có → dừng hữu hạn và trả null
    var failCalls = 0;
    final none = await resolveFcmTokenWithApnsRetry(
      platform: TargetPlatform.iOS,
      delays: const [Duration.zero, Duration.zero],
      getApnsToken: () async {
        failCalls++;
        return null;
      },
      getFcmToken: () async => 'should-not-call',
    );
    expect(none, isNull);
    expect(failCalls, 3);

    // Android lấy thẳng FCM token không gọi APNs
    var androidApns = 0;
    final androidToken = await resolveFcmTokenWithApnsRetry(
      platform: TargetPlatform.android,
      delays: const [Duration.zero],
      getApnsToken: () async {
        androidApns++;
        return null;
      },
      getFcmToken: () async => 'fcm-android',
    );
    expect(androidToken, 'fcm-android');
    expect(androidApns, 0);
  });

  test('tryClaimMessageNotice chống trùng thông báo SignalR & FCM', () {
    expect(tryClaimMessageNotice('msg-unique-1'), isTrue);
    expect(tryClaimMessageNotice('msg-unique-1'), isFalse);
  });
}
