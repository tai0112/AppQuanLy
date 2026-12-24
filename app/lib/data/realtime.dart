import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:signalr_netcore/signalr_client.dart';

import 'limits.dart';

/// Một sự kiện realtime từ server.
class RtEvent {
  RtEvent(this.method, this.data);
  final String method;
  final Map<String, dynamic> data;
}

/// Kết nối SignalR tới /hubs/chat và /hubs/notifications (tự kết nối lại khi rớt mạng).
class Realtime extends ChangeNotifier {
  HubConnection? _chat;
  HubConnection? _notify;
  final _events = StreamController<RtEvent>.broadcast();
  final Set<String> online = {};
  final Map<String, String?> avatarUpdates = {};

  Stream<RtEvent> get events => _events.stream;
  bool get connected => _notify?.state == HubConnectionState.Connected;

  /// Tăng mỗi lần (kết nối lại) một hub — sự kiện trong lúc rớt mạng có thể đã lỡ, nơi giữ dữ liệu theo quyền nên bỏ bản cũ.
  int connectionEpoch = 0;

  /// Phải gồm mọi tên máy chủ gửi qua ChatHub (kể cả qua hàm bọc SafeRealtimeAsync / SafeChatAsync): thiếu tên nào thì listener
  /// tương ứng không chạy — trước Map V5 các sự kiện nhóm (đổi quyền / rời / bị xoá) không tới app.
  @visibleForTesting
  static const chatMethods = [
    'MessageReceived',
    'MessageRead',
    'Typing',
    'ConversationCreated',
    'MessageUpdated',
    'MessageHidden',
    'MessageReactions',
    'ConversationUpdated',
    'ConversationMembersChanged',
    'ConversationRemoved',
    'SharedPlaceUpdated', // Map V5: địa điểm chia sẻ đổi (bình chọn, trả lời, sửa điểm hẹn, check-in)
    'SharedPlaceRemoved', // Map V5: thu hồi / xoá — app bỏ ngay khỏi RAM
    'LiveShareUpdated', // Map V6: điểm mới nhất / tạm dừng / phiên mới của người chia sẻ với mình
    'LiveShareEnded', // Map V6: dừng / hết hạn / mất quyền — app bỏ ngay khỏi RAM (người chia sẻ: dừng lấy vị trí)
  ];

  /// Phải khớp tên máy chủ gửi qua NotificationHub (IRealtimeNotifier.ToUsersAsync) — thiếu tên nào thì listener tương ứng không bao giờ chạy.
  @visibleForTesting
  static const notifyMethods = [
    'Notification',
    'PostCreated',
    'PostUpdated',
    'PostReactions',
    'PostStreak', // chuỗi đăng bài của chính mình (chỉ gửi tới chủ tài khoản, mọi máy)
    'RelationshipChanged',
    'SyncHint',
    'PresenceChanged',
    'ProfileUpdated',
  ];

  Future<void> connect(String baseUrl, Future<String> Function() token) async {
    await disconnect();
    HubConnection build(String path) => HubConnectionBuilder()
        .withUrl('$baseUrl$path', options: HttpConnectionOptions(accessTokenFactory: token))
        .withAutomaticReconnect(retryDelays: [0, 2000, 5000, 10000, 20000, 30000])
        .build();

    _chat = build('/hubs/chat');
    _notify = build('/hubs/notifications');
    for (final m in chatMethods) {
      _chat!.on(m, (args) => _emit(m, args));
    }
    for (final m in notifyMethods) {
      _notify!.on(m, (args) => _emit(m, args));
    }
    for (final c in [_chat!, _notify!]) {
      c.onreconnected(({connectionId}) {
        connectionEpoch++;
        notifyListeners();
      });
      c.onclose(({error}) => notifyListeners());
    }
    try {
      await Future.wait([_chat!.start()!, _notify!.start()!]);
    } catch (e) {
      debugPrint('SignalR: $e');
    }
    connectionEpoch++;
    notifyListeners();
  }

  void _emit(String method, List<Object?>? args) {
    final raw = args != null && args.isNotEmpty ? args.first : null;
    final data = raw is Map ? Map<String, dynamic>.from(raw) : <String, dynamic>{};
    if (method == 'PresenceChanged') {
      final id = data['userId'] as String?;
      if (id != null) data['isOnline'] == true ? online.add(id) : online.remove(id);
      notifyListeners();
    }
    if (method == 'ProfileUpdated') {
      final id = data['userId'] as String?;
      if (id != null && data.containsKey('avatarFileId')) {
        avatarUpdates[id] = data['avatarFileId'] as String?;
        notifyListeners();
      }
    }
    _events.add(RtEvent(method, data));
  }

  /// Chỉ dùng trong test: giả lập một sự kiện từ máy chủ.
  @visibleForTesting
  void debugEmit(String method, Map<String, dynamic> data) => _emit(method, [data]);

  /// Chỉ dùng trong test: giả lập một lần kết nối lại.
  @visibleForTesting
  void debugReconnected() {
    connectionEpoch++;
    notifyListeners();
  }

  Future<void> disconnect() async {
    final c = _chat, n = _notify;
    _chat = _notify = null;
    avatarUpdates.clear();
    try {
      await c?.stop();
      await n?.stop();
    } catch (_) {}
    notifyListeners();
  }

  Future<void> joinConversation(String id) async {
    if (_chat?.state == HubConnectionState.Connected) await _chat!.invoke('JoinConversation', args: [id]);
  }

  Future<void> leaveConversation(String id) async {
    if (_chat?.state == HubConnectionState.Connected) await _chat!.invoke('LeaveConversation', args: [id]);
  }

  /// "Đang gõ" ≤ 2 sự kiện / giây (máy chủ bỏ lặng lẽ phần dư): vượt thì gộp — chỉ gửi trạng thái CUỐI khi có suất,
  /// nên trạng thái "ngừng gõ" không bao giờ bị mất.
  @visibleForTesting
  RateGate typingGate = RateGate(ClientLimits.typingPerSecond, const Duration(seconds: 1));
  (String, bool)? _typingLatest;
  Timer? _typingFlush;

  /// Gửi sự kiện thật (tách ra để test đếm).
  @visibleForTesting
  Future<void> Function(String conversationId, bool isTyping)? debugSendTyping;

  Future<void> typing(String conversationId, bool isTyping) async {
    _typingLatest = (conversationId, isTyping);
    if (_typingFlush != null) return; // đã hẹn gửi trạng thái mới nhất
    if (!typingGate.tryAcquire()) {
      _typingFlush = Timer(typingGate.wait, () {
        _typingFlush = null;
        final l = _typingLatest;
        if (l != null) typing(l.$1, l.$2);
      });
      return;
    }
    _typingLatest = null;
    final send = debugSendTyping;
    if (send != null) return send(conversationId, isTyping);
    if (_chat?.state == HubConnectionState.Connected) {
      await _chat!.send('Typing', args: [conversationId, isTyping]);
    }
  }
}
