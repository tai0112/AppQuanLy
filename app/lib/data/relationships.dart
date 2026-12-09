import 'package:flutter/foundation.dart';

import 'api.dart';

/// Quan hệ với một người: none / outgoing (mình đã mời) / incoming (họ mời mình) / friend / blocked (mình chặn) / self.
/// Người chặn mình luôn hiện "none" (máy chủ không tiết lộ).
@immutable
class Relation {
  const Relation(this.kind, [this.friendshipId]);
  final String kind;
  final String? friendshipId;

  static const none = Relation('none');

  @override
  bool operator ==(Object other) => other is Relation && other.kind == kind && other.friendshipId == friendshipId;
  @override
  int get hashCode => Object.hash(kind, friendshipId);
  @override
  String toString() => 'Relation($kind)';
}

/// Kho quan hệ dùng chung cho tìm kiếm, hồ sơ, danh sách bạn, lời mời, chat, bảng tin.
///
/// - Khoá thao tác theo từng người (bấm liên tục không gửi trùng).
/// - Không báo thành công khi máy chủ chưa xác nhận; sau mỗi thao tác (kể cả lỗi / timeout) tải lại trạng thái CHUẨN từ máy chủ.
/// - [revision] tăng mỗi khi quan hệ đổi → các danh sách (bạn bè, lời mời) biết để tải lại.
class RelationshipStore extends ChangeNotifier {
  RelationshipStore(this._api);
  final ApiClient _api;

  final _rel = <String, Relation>{};
  final _busy = <String>{};
  int revision = 0;

  Relation? of(String userId) => _rel[userId];
  bool isBusy(String userId) => _busy.contains(userId);

  /// Nạp từ danh sách máy chủ trả về (tìm kiếm, lời mời, bạn bè). Người đang thao tác thì giữ nguyên.
  void seed(String userId, String kind, [String? friendshipId]) {
    if (_busy.contains(userId)) return;
    final r = Relation(kind, friendshipId);
    if (_rel[userId] == r) return;
    _rel[userId] = r;
    notifyListeners();
  }

  /// Tải trạng thái chuẩn của một người.
  Future<Relation> refresh(String userId) async {
    final m = await _api.get<Map<String, dynamic>>('/friends/relation/$userId');
    final r = Relation(m['relation'] as String? ?? 'none', m['friendshipId'] as String?);
    _rel[userId] = r;
    notifyListeners();
    return r;
  }

  /// Sự kiện realtime "RelationshipChanged": tải lại người đó (nếu đang hiện) và báo các danh sách.
  Future<void> onRemoteChange(String userId) => onRemoteBatch([userId]);

  /// Gom nhiều sự kiện realtime "RelationshipChanged" thành một lần tăng revision và đối soát theo user.
  Future<void> onRemoteBatch(Iterable<String> userIds) async {
    revision++;
    notifyListeners();
    final targets = userIds.toSet().where((id) => _rel.containsKey(id) && !_busy.contains(id)).toList();
    for (final id in targets) {
      try {
        await refresh(id);
      } catch (_) {}
    }
  }

  Future<void> _run(String userId, Future<void> Function() call, Relation expected) async {
    if (_busy.contains(userId)) return; // đang xử lý người này → bỏ thao tác trùng
    _busy.add(userId);
    notifyListeners();
    Object? error;
    try {
      await call();
      _rel[userId] = expected;
    } catch (e) {
      error = e;
    }
    try {
      await refresh(userId); // đối soát trạng thái chuẩn (lời mời giao nhau, đã bị thu hồi, timeout...)
    } catch (_) {}
    _busy.remove(userId);
    revision++;
    notifyListeners();
    if (error != null) throw error;
  }

  Future<String?> _fid(String userId) async => _rel[userId]?.friendshipId ?? (await refresh(userId)).friendshipId;

  Future<void> sendRequest(String userId) => _run(userId, () => _api.post('/friends/requests', {'userId': userId}), const Relation('outgoing'));

  /// Thu hồi lời mình đã gửi / từ chối lời mời đến (không chặn).
  Future<void> cancelRequest(String userId) => _run(userId, () async {
    final id = await _fid(userId);
    if (id != null) await _api.delete('/friends/requests/$id');
  }, Relation.none);

  Future<void> accept(String userId) => _run(userId, () async {
    final id = await _fid(userId);
    if (id == null) throw ApiException('Lời mời không còn hiệu lực');
    await _api.post('/friends/requests/$id/accept');
  }, const Relation('friend'));

  Future<void> unfriend(String userId) => _run(userId, () => _api.delete('/friends/$userId'), Relation.none);
  Future<void> block(String userId) => _run(userId, () => _api.post('/blocks/$userId'), const Relation('blocked'));
  Future<void> unblock(String userId) => _run(userId, () => _api.delete('/blocks/$userId'), Relation.none);
}
