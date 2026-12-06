import 'dart:async';
import 'dart:convert';

/// Ý định mở màn khi bấm thông báo — dùng chung cho thông báo trên máy, banner trong app và trung tâm thông báo.
///
/// Payload mới có phiên bản: `{"v":1,"kind":"chat","conversationId":"…","messageId":"…","recipientUserId":"…"}`.
/// KHÔNG chứa nội dung tin nhắn / token. Payload cũ `jar:<id>` và `event:<id>|<yyyy-MM-dd>` vẫn được hiểu.
/// Payload không hợp lệ / loại lạ → [UnknownIntent] (bỏ qua an toàn, không đoán).
sealed class NotifyIntent {
  const NotifyIntent();

  static final _id = RegExp(r'^[0-9A-Za-z-]{1,64}$');

  static NotifyIntent parse(String? raw) {
    if (raw == null || raw.isEmpty || raw.length > 2048) return const UnknownIntent();
    if (raw.startsWith('jar:')) {
      final id = raw.substring(4);
      return _id.hasMatch(id) ? JarIntent(id) : const UnknownIntent();
    }
    if (raw.startsWith('rental:')) {
      final id = raw.substring(7);
      return _id.hasMatch(id) ? RentalIntent(id) : const UnknownIntent();
    }
    if (raw.startsWith('event:')) {
      final parts = raw.substring(6).split('|');
      if (!_id.hasMatch(parts.first)) return const UnknownIntent();
      return EventIntent(parts.first, parts.length > 1 ? DateTime.tryParse(parts[1]) : null);
    }
    if (!raw.startsWith('{')) return const UnknownIntent();
    try {
      final m = jsonDecode(raw);
      if (m is! Map || m['v'] != 1) return const UnknownIntent();
      if (m['kind'] == 'chat') {
        final cid = m['conversationId'];
        String? opt(Object? v) => v is String && _id.hasMatch(v) ? v : null;
        // Loại chat nhưng thiếu / sai mã phòng → về danh sách trò chuyện, không đoán phòng
        if (cid is! String || !_id.hasMatch(cid)) return const ChatIntent(null);
        // Có ghi người nhận nhưng sai định dạng → không tin được thông báo này là của ai → bỏ qua (không mở phòng)
        if (m['recipientUserId'] != null && opt(m['recipientUserId']) == null) return const UnknownIntent();
        return ChatIntent(cid, messageId: opt(m['messageId']), recipientUserId: opt(m['recipientUserId']));
      }
    } catch (_) {}
    return const UnknownIntent();
  }
}

class ChatIntent extends NotifyIntent {
  const ChatIntent(this.conversationId, {this.messageId, this.recipientUserId});

  /// null = biết là tin nhắn nhưng thiếu mã phòng → mở danh sách trò chuyện.
  final String? conversationId;
  final String? messageId;

  /// Tài khoản nhận thông báo — chỉ mở khi đúng tài khoản đang đăng nhập.
  final String? recipientUserId;

  String encode() => jsonEncode({'v': 1, 'kind': 'chat', 'conversationId': ?conversationId, 'messageId': ?messageId, 'recipientUserId': ?recipientUserId});

  @override
  bool operator ==(Object o) => o is ChatIntent && o.conversationId == conversationId && o.messageId == messageId && o.recipientUserId == recipientUserId;
  @override
  int get hashCode => Object.hash(conversationId, messageId, recipientUserId);
}

class JarIntent extends NotifyIntent {
  const JarIntent(this.id);
  final String id;
}

class RentalIntent extends NotifyIntent {
  const RentalIntent(this.propertyId);
  final String propertyId;
}

class EventIntent extends NotifyIntent {
  const EventIntent(this.id, this.occurrence);
  final String id;
  final DateTime? occurrence;
}

class UnknownIntent extends NotifyIntent {
  const UnknownIntent();
}

/// Điều phối ý định thông báo: chờ router sẵn sàng (theo khung hình, không chờ cố định), gộp bấm trùng / khởi động nguội,
/// giữ ý định chat khi chưa đăng nhập rồi tiếp tục ĐÚNG tài khoản; đăng xuất / đổi tài khoản thì huỷ ý định cũ.
class NotifyDispatcher {
  NotifyDispatcher({
    required this.isLoggedIn,
    required this.userId,
    required this.activeConversation,
    required this.navigate,
    required this.ready,
    DateTime Function()? now,
  }) : _now = now ?? DateTime.now;

  final bool Function() isLoggedIn;
  final String? Function() userId;
  final String? Function() activeConversation;

  /// Điều hướng: (đường dẫn, extra).
  final void Function(String location, Object? extra) navigate;

  /// Hoàn tất khi router / khung hình đầu đã sẵn sàng.
  final Future<void> Function() ready;
  final DateTime Function() _now;

  /// Ý định chat đang chờ đăng nhập (tối đa 1 — cái mới thay cái cũ).
  ChatIntent? pending;
  String? _lastKey;
  DateTime? _lastAt;

  /// Bấm trùng cùng một thông báo (vd sự kiện bấm + chi tiết khởi động nguội) trong khoảng này → bỏ qua.
  static const dedupWindow = Duration(seconds: 2);

  Future<void> handle(String? raw) async {
    final intent = NotifyIntent.parse(raw);
    if (intent is UnknownIntent) return;
    final now = _now();
    if (raw == _lastKey && _lastAt != null && now.difference(_lastAt!) < dedupWindow) return;
    _lastKey = raw;
    _lastAt = now;
    await ready();
    _dispatch(intent);
  }

  void _dispatch(NotifyIntent intent) {
    switch (intent) {
      case JarIntent(:final id):
        navigate('/jars/detail', {'id': id});
      case RentalIntent(:final propertyId):
        navigate('/rental', {'propertyId': propertyId});
      case EventIntent(:final id, :final occurrence):
        navigate('/schedule/detail', {'id': id, 'occurrence': occurrence});
      case ChatIntent():
        _chat(intent);
      case UnknownIntent():
        break;
    }
  }

  void _chat(ChatIntent c) {
    if (!isLoggedIn()) {
      pending = c; // tiếp tục sau khi đăng nhập
      navigate('/login', null);
      return;
    }
    if (c.recipientUserId != null && c.recipientUserId != userId()) return; // thông báo của tài khoản khác: không mở
    final id = c.conversationId;
    if (id == null) {
      navigate('/chat', null);
      return;
    }
    if (activeConversation() == id) return; // đang ở đúng phòng: không mở trùng
    navigate('/chat/room', {'id': id, 'messageId': ?c.messageId});
  }

  /// Gọi khi phiên đăng nhập thay đổi. Đăng nhập đúng tài khoản nhận → mở phòng đang chờ; sai tài khoản / đăng xuất → huỷ.
  void onSessionChanged() {
    final p = pending;
    if (p == null) return;
    if (!isLoggedIn()) return; // vẫn đang chờ đăng nhập
    pending = null;
    if (p.recipientUserId != null && p.recipientUserId != userId()) return;
    scheduleMicrotask(() => _chat(p));
  }

  /// Đăng xuất: bỏ mọi ý định đang chờ của phiên cũ.
  void clear() {
    pending = null;
    _lastKey = null;
    _lastAt = null;
  }
}
