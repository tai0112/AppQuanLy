// Mục 4 kế hoạch đồng bộ: mọi sự kiện máy chủ phát qua SignalR phải được app đăng ký (thiếu → listener không bao giờ chạy,
// như PostUpdated / PostReactions / RelationshipChanged trước đây).
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:lht_money/data/realtime.dart';

void main() {
  test('app đăng ký đủ sự kiện realtime máy chủ phát', () {
    final src = Directory('../server/src');
    if (!src.existsSync()) return markTestSkipped('không có mã máy chủ cạnh app');
    final call = RegExp(r'ToUsers(Chat)?Async\([^;]*?"([A-Za-z]+)"');
    // Bọc an toàn (nuốt lỗi realtime) của ChatService / SharedPlaceService — đều gửi qua ChatHub.
    final safeChat = RegExp(r'Safe(?:Realtime|Chat)Async\([^;]*?"([A-Za-z]+)"');
    final notify = <String>{}, chat = <String>{};
    for (final f in src.listSync(recursive: true).whereType<File>().where((f) => f.path.endsWith('.cs'))) {
      final text = f.readAsStringSync();
      for (final m in call.allMatches(text)) {
        (m.group(1) == null ? notify : chat).add(m.group(2)!);
      }
      for (final m in safeChat.allMatches(text)) {
        chat.add(m.group(1)!);
      }
    }
    expect(chat, containsAll(['SharedPlaceUpdated', 'SharedPlaceRemoved', 'LiveShareUpdated', 'LiveShareEnded']));
    expect(notify, isNotEmpty);
    expect(notify.difference(Realtime.notifyMethods.toSet()), isEmpty, reason: 'NotificationHub');
    expect(chat.difference(Realtime.chatMethods.toSet()), isEmpty, reason: 'ChatHub');
  });
}
