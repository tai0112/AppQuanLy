import 'dart:async';

import 'package:flutter/foundation.dart';

/// Tên hiển thị của 6 loại cảm xúc (khớp enum ReactionKind phía máy chủ: 1..6).
const reactionNames = {1: 'Thích', 2: 'Yêu thích', 3: 'Haha', 4: 'Wow', 5: 'Buồn', 6: 'Phẫn nộ'};

/// Trạng thái cảm xúc của một bài như người dùng đang thấy (đã gồm thao tác lạc quan chưa được máy chủ xác nhận).
@immutable
class ReactionView {
  const ReactionView({required this.mine, required this.total, required this.breakdown, this.pending = false});

  /// Cảm xúc của mình (1..6) hoặc null.
  final int? mine;
  final int total;

  /// Số theo loại (chỉ loại > 0). null = máy chủ cũ chưa trả thống kê theo loại → KHÔNG tự đoán.
  final Map<int, int>? breakdown;
  final bool pending;

  /// Các loại theo số lượng giảm dần (hoà thì theo mã loại).
  List<MapEntry<int, int>> get sorted {
    final b = breakdown;
    if (b == null) return const [];
    return b.entries.where((e) => e.value > 0).toList()..sort((x, y) => y.value != x.value ? y.value - x.value : x.key - y.key);
  }

  /// Tối đa [n] loại nhiều nhất để hiện cạnh tổng.
  List<int> top([int n = 3]) => sorted.take(n).map((e) => e.key).toList();

  static ReactionView fromPost(Map<String, dynamic> p) => ReactionView(
    mine: (p['myReaction'] as num?)?.toInt(),
    total: (p['reactionCount'] as num?)?.toInt() ?? 0,
    breakdown: parseBreakdown(p['reactionBreakdown']),
  );

  static Map<int, int>? parseBreakdown(Object? raw) {
    if (raw is! List) return null;
    return {
      for (final e in raw)
        if (e is Map && e['kind'] is num && e['count'] is num && (e['count'] as num) > 0) (e['kind'] as num).toInt(): (e['count'] as num).toInt(),
    };
  }

  @override
  bool operator ==(Object other) =>
      other is ReactionView && other.mine == mine && other.total == total && other.pending == pending && mapEquals(other.breakdown, breakdown);

  @override
  int get hashCode =>
      Object.hash(mine, total, pending, breakdown == null ? null : Object.hashAllUnordered(breakdown!.entries.map((e) => e.key * 1000003 + e.value)));
}

/// Gửi trạng thái mong muốn lên máy chủ (null = bỏ cảm xúc); trả về PostDto mới.
typedef ReactionSender = Future<Map<String, dynamic>> Function(String postId, int? kind);

/// Kho cảm xúc dùng chung cho Bảng tin / Trang cá nhân / Chi tiết bài (cùng số và cùng "của mình").
///
/// - Cập nhật lạc quan ngay khi bấm.
/// - Mỗi bài chỉ một request đang chạy; bấm liên tục thì chỉ giữ lựa chọn CUỐI (coalesce) và gửi sau khi request trước xong
///   → response cũ không thể ghi đè lựa chọn mới.
/// - Lỗi → quay về đúng trạng thái máy chủ đã xác nhận gần nhất.
class ReactionStore extends ChangeNotifier {
  ReactionStore(this._send, {this.onError});

  final ReactionSender _send;

  /// Báo lỗi cho giao diện (toast); trạng thái đã được hoàn tác trước khi gọi.
  void Function(String postId, Object error)? onError;

  final _server = <String, ReactionView>{};
  final _desired = <String, int?>{};
  final _inflight = <String>{};

  bool isPending(String postId) => _desired.containsKey(postId);
  bool knows(String postId) => _server.containsKey(postId);

  /// Trạng thái đang hiển thị của bài [post] (chưa có trong kho → lấy từ chính bài).
  ReactionView view(Map<String, dynamic> post) => viewOf(post['id'] as String, fallback: post);

  ReactionView viewOf(String postId, {Map<String, dynamic>? fallback}) {
    final base = _server[postId] ?? (fallback == null ? const ReactionView(mine: null, total: 0, breakdown: null) : ReactionView.fromPost(fallback));
    if (!_desired.containsKey(postId)) return base;
    return _apply(base, _desired[postId]);
  }

  static ReactionView _apply(ReactionView s, int? want) {
    if (want == s.mine) return ReactionView(mine: s.mine, total: s.total, breakdown: s.breakdown, pending: true);
    final total = s.total - (s.mine != null ? 1 : 0) + (want != null ? 1 : 0);
    Map<int, int>? b;
    if (s.breakdown != null) {
      b = {...s.breakdown!};
      if (s.mine != null) {
        final left = (b[s.mine!] ?? 1) - 1;
        left > 0 ? b[s.mine!] = left : b.remove(s.mine);
      }
      if (want != null) b[want] = (b[want] ?? 0) + 1;
    }
    return ReactionView(mine: want, total: total < 0 ? 0 : total, breakdown: b, pending: true);
  }

  /// Nạp dữ liệu từ máy chủ (trang bảng tin / hồ sơ / chi tiết). Bài đang chờ xác nhận thì bỏ qua — response của nó sẽ là nguồn chuẩn.
  void seedAll(Iterable<Map<String, dynamic>> posts, {bool notify = true}) {
    var changed = false;
    for (final p in posts) {
      final id = p['id'] as String?;
      if (id == null || _desired.containsKey(id)) continue;
      final v = ReactionView.fromPost(p);
      if (_server[id] != v) {
        _server[id] = v;
        changed = true;
      }
    }
    if (changed && notify) notifyListeners();
  }

  /// Sự kiện realtime "PostReactions": người khác thả cảm xúc → cập nhật số; chỉ sự kiện của chính mình (self) mới đổi "của mình".
  void applyRealtime(Map<String, dynamic> e) {
    final id = e['postId'] as String?;
    if (id == null) return;
    final cur = _server[id];
    if (cur == null) return; // bài không có trên màn nào → không giữ thêm bộ nhớ
    final self = e['self'] == true;
    if (self && _desired.containsKey(id)) return; // đang chờ request của chính máy này
    final v = ReactionView(
      mine: self ? (e['myReaction'] as num?)?.toInt() : cur.mine,
      total: (e['reactionCount'] as num?)?.toInt() ?? cur.total,
      breakdown: ReactionView.parseBreakdown(e['reactionBreakdown']) ?? cur.breakdown,
    );
    if (v != cur) {
      _server[id] = v;
      notifyListeners();
    }
  }

  final _waiters = <String, List<Completer<void>>>{};

  /// Đặt cảm xúc mong muốn (null = bỏ). Future xong khi bài này đã được máy chủ xác nhận; lỗi (đã hoàn tác) → ném lỗi.
  Future<void> set(String postId, int? kind, {Map<String, dynamic>? post}) {
    if (!_server.containsKey(postId) && post != null) _server[postId] = ReactionView.fromPost(post);
    _desired[postId] = kind;
    final c = Completer<void>();
    (_waiters[postId] ??= []).add(c);
    notifyListeners();
    _pump(postId);
    return c.future;
  }

  void _settle(String id, Object? error) {
    final list = _waiters.remove(id) ?? const [];
    for (final c in list) {
      error == null ? c.complete() : c.completeError(error);
    }
  }

  Future<void> _pump(String id) async {
    if (_inflight.contains(id)) return;
    _inflight.add(id);
    Object? failure;
    try {
      while (_desired.containsKey(id)) {
        final want = _desired[id];
        if (want == _server[id]?.mine) {
          _desired.remove(id);
          break;
        }
        try {
          final r = await _send(id, want);
          _server[id] = ReactionView.fromPost(r);
          if (_desired.containsKey(id) && _desired[id] == want) _desired.remove(id);
        } catch (e) {
          _desired.remove(id); // hoàn tác chính xác về trạng thái máy chủ đã xác nhận
          failure = e;
          onError?.call(id, e);
          break;
        }
      }
    } finally {
      _inflight.remove(id);
      notifyListeners();
      _settle(id, failure);
    }
  }

  /// Bài bị xoá / mất quyền xem → bỏ khỏi kho.
  void forget(String postId) {
    _server.remove(postId);
    _desired.remove(postId);
    notifyListeners();
  }
}
