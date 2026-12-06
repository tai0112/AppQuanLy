import 'dart:convert';

import 'local_store.dart';

/// Bản nháp bài viết lưu trên máy, theo từng tài khoản (khoá có userId; đăng xuất thì kho meta bị xoá sạch).
/// Không bao giờ tự đăng bản nháp.
class PostDraft {
  const PostDraft({
    this.content = '',
    this.photos = const [],
    this.visibility = 1,
    this.audience = const [],
    this.tags = const [],
    this.location,
    this.feeling,
    this.pendingId,
  });

  final String content;

  /// Mã tệp ảnh theo đúng thứ tự người dùng sắp xếp.
  final List<String> photos;
  final int visibility;
  final List<String> audience;
  final List<String> tags;

  /// Tên địa điểm người dùng đã xác nhận (không bao giờ là toạ độ).
  final String? location;
  final String? feeling;

  /// Mã bài đã bấm Đăng và đang nằm trong hàng đợi gửi. Gửi xong → bản nháp bị xoá; bị máy chủ từ chối → bản nháp còn để khôi phục.
  final String? pendingId;

  bool get isEmpty => content.trim().isEmpty && photos.isEmpty && (location ?? '').trim().isEmpty && feeling == null && tags.isEmpty;

  Map<String, dynamic> toJson() => {
    'content': content,
    'photos': photos,
    'visibility': visibility,
    'audience': audience,
    'tags': tags,
    'location': location,
    'feeling': feeling,
    'pendingId': pendingId,
  };

  static PostDraft fromJson(Map<String, dynamic> m) => PostDraft(
    content: m['content'] as String? ?? '',
    photos: (m['photos'] as List?)?.cast<String>() ?? const [],
    visibility: (m['visibility'] as num?)?.toInt() ?? 1,
    audience: (m['audience'] as List?)?.cast<String>() ?? const [],
    tags: (m['tags'] as List?)?.cast<String>() ?? const [],
    location: m['location'] as String?,
    feeling: m['feeling'] as String?,
    pendingId: m['pendingId'] as String?,
  );

  PostDraft withPending(String? id) =>
      PostDraft(content: content, photos: photos, visibility: visibility, audience: audience, tags: tags, location: location, feeling: feeling, pendingId: id);
}

abstract final class PostDrafts {
  static String _key(String owner) => 'postDraft.$owner';

  static PostDraft? load(LocalStore store, String? owner) {
    if (owner == null) return null;
    final raw = store.meta(_key(owner));
    if (raw == null) return null;
    try {
      return PostDraft.fromJson((jsonDecode(raw) as Map).cast<String, dynamic>());
    } catch (_) {
      return null;
    }
  }

  static void save(LocalStore store, String? owner, PostDraft d) {
    if (owner == null) return;
    store.setMeta(_key(owner), d.isEmpty && d.pendingId == null ? null : jsonEncode(d.toJson()));
  }

  static void clear(LocalStore store, String? owner) {
    if (owner != null) store.setMeta(_key(owner), null);
  }

  /// Hàng đợi đã gửi xong bài [postId] → xoá bản nháp tương ứng của tài khoản hiện tại.
  static void onSent(LocalStore store, String? postId) {
    final owner = store.meta('lastUserId');
    final d = load(store, owner);
    if (d != null && postId != null && d.pendingId == postId) clear(store, owner);
  }

  /// Bản nháp có bài đã bấm Đăng nhưng không còn trong hàng đợi (máy chủ từ chối) → cần khôi phục cho người dùng sửa.
  static bool failed(LocalStore store, PostDraft d) => d.pendingId != null && !store.outbox().any((o) => o.id == d.pendingId);
}
