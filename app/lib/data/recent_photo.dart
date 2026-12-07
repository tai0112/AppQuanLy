import 'dart:convert';
import 'dart:io' show File, Platform;

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

import 'local_store.dart';

/// Quyền đọc ảnh cho gợi ý "ảnh gần nhất" (tách khỏi quyền của trình chọn ảnh hệ thống —
/// chọn ảnh qua picker KHÔNG cho phép đọc thư viện).
enum PhotoPermission {
  /// Đọc được toàn bộ ảnh (iOS readWrite đầy đủ).
  full,

  /// Chỉ đọc được những ảnh người dùng đã cấp (iOS "Ảnh được chọn").
  limited,

  /// Từ chối / bị hạn chế / chỉ có quyền thêm ảnh (add-only không đủ để đọc).
  denied,

  /// Chưa hỏi.
  notDetermined,

  /// Nền tảng không đọc thư viện trực tiếp (Android không xin quyền đọc rộng, web) → dùng trình chọn ảnh.
  unsupported;

  bool get canRead => this == full || this == limited;

  static PhotoPermission parse(Object? v) => switch (v) {
    'full' || 'authorized' => full,
    'limited' => limited,
    'notDetermined' => notDetermined,
    'denied' || 'restricted' || 'addOnly' => denied,
    _ => unsupported,
  };
}

/// Thông tin một ảnh trong thư viện (KHÔNG có điểm ảnh). Thời điểm là thời điểm TẠO / CHỤP — không dùng thời điểm sửa.
@immutable
class RecentPhotoMeta {
  const RecentPhotoMeta({required this.id, this.createdAt, this.screenshot = false, this.width = 0, this.height = 0});
  final String id;
  final DateTime? createdAt;
  final bool screenshot;
  final int width, height;

  /// Dữ liệu lạ từ native: thiếu id → null; thời điểm sai kiểu → coi như không có.
  static RecentPhotoMeta? fromMap(Object? raw) {
    if (raw is! Map) return null;
    final id = raw['id'];
    if (id is! String || id.isEmpty) return null;
    final ms = raw['created'];
    return RecentPhotoMeta(
      id: id,
      createdAt: ms is num && ms > 0 ? DateTime.fromMillisecondsSinceEpoch(ms.toInt()) : null,
      screenshot: raw['screenshot'] == true,
      width: (raw['w'] as num?)?.toInt() ?? 0,
      height: (raw['h'] as num?)?.toInt() ?? 0,
    );
  }
}

/// Ứng viên đã xếp hạng (+ đã từng dùng cho giao dịch lưu thành công chưa).
@immutable
class RecentPhotoCandidate {
  const RecentPhotoCandidate(this.meta, {this.used = false});
  final RecentPhotoMeta meta;
  final bool used;

  String get label => meta.screenshot ? 'Ảnh chụp màn hình' : 'Ảnh gần nhất';
}

/// Chọn ảnh để gợi ý — thuần, không I/O (kiểm thử được).
class RecentPhotoRanker {
  /// Cửa sổ thời gian mặc định: ảnh tạo trong 15 phút gần đây.
  static const window = Duration(minutes: 15);

  /// Lệch đồng hồ cho phép; ảnh có thời điểm ở tương lai xa hơn (ảnh nhập từ máy khác, metadata sai) bị bỏ.
  static const futureSlack = Duration(minutes: 2);

  /// Ảnh trong cửa sổ, thứ tự ổn định: chưa dùng trước → ảnh chụp màn hình trước → mới hơn trước → theo id.
  /// Ảnh thiếu thời điểm / thời điểm tương lai / ngoài cửa sổ không được gợi ý.
  static List<RecentPhotoCandidate> rank(
    Iterable<RecentPhotoMeta> items, {
    required DateTime now,
    Set<String> used = const {},
    Duration window = window,
    int max = 3,
  }) {
    final seen = <String>{};
    final ok = <RecentPhotoCandidate>[];
    for (final m in items) {
      final c = m.createdAt;
      if (c == null || !seen.add(m.id)) continue;
      if (c.isAfter(now.add(futureSlack))) continue;
      if (now.difference(c) > window) continue;
      ok.add(RecentPhotoCandidate(m, used: used.contains(RecentPhotoPrefs.hashId(m.id))));
    }
    ok.sort((a, b) {
      if (a.used != b.used) return a.used ? 1 : -1;
      if (a.meta.screenshot != b.meta.screenshot) return a.meta.screenshot ? -1 : 1;
      final t = b.meta.createdAt!.compareTo(a.meta.createdAt!);
      return t != 0 ? t : a.meta.id.compareTo(b.meta.id);
    });
    return ok.take(max).toList();
  }

  /// "vừa xong", "3 phút trước" (thời điểm tương lai trong mức lệch cho phép → "vừa xong").
  static String ago(DateTime at, DateTime now) {
    final m = now.difference(at).inMinutes;
    return m < 1 ? 'vừa xong' : '$m phút trước';
  }
}

/// Cài đặt (theo máy) + danh sách ảnh đã dùng (theo TÀI KHOẢN, chỉ lưu mã băm — không lưu id ảnh gốc).
class RecentPhotoPrefs {
  static const _key = 'recentPhotoSuggest';
  static const _maxUsed = 60;

  /// Mặc định TẮT (opt-in).
  static bool enabled(LocalStore s) => s.meta(_key) == 'on';
  static void setEnabled(LocalStore s, bool v) => s.setMeta(_key, v ? 'on' : 'off');

  static String _usedKey(String? userId) => 'recentPhotoUsed:${userId ?? 'local'}';

  /// FNV-1a 64 bit dạng hex: đủ để nhận lại cùng một ảnh, không lộ id thư viện ảnh.
  static String hashId(String id) {
    var h = BigInt.parse('cbf29ce484222325', radix: 16);
    final prime = BigInt.parse('100000001b3', radix: 16), mask = (BigInt.one << 64) - BigInt.one;
    for (final b in utf8.encode(id)) {
      h = ((h ^ BigInt.from(b)) * prime) & mask;
    }
    return h.toRadixString(16);
  }

  static Set<String> used(LocalStore s, String? userId) {
    try {
      final v = jsonDecode(s.meta(_usedKey(userId)) ?? '[]');
      return v is List
          ? {
              for (final x in v)
                if (x is String) x,
            }
          : {};
    } catch (_) {
      return {};
    }
  }

  /// Ghi nhận ảnh đã dùng cho một giao dịch LƯU THÀNH CÔNG (xem / OCR lỗi / huỷ không gọi hàm này).
  static void markUsed(LocalStore s, String? userId, String assetId) {
    final h = hashId(assetId);
    final list = [...used(s, userId).where((x) => x != h), h];
    s.setMeta(_usedKey(userId), jsonEncode(list.length > _maxUsed ? list.sublist(list.length - _maxUsed) : list));
  }
}

/// Lỗi khi lấy ảnh để quét: `gone` (ảnh đã bị xoá), `cloud` (ảnh trên iCloud chưa tải được), `denied` (quyền bị thu hồi), `failed`.
class RecentPhotoError implements Exception {
  const RecentPhotoError(this.code);
  final String code;

  String get message => switch (code) {
    'gone' => 'Ảnh không còn trong thư viện — chọn ảnh khác',
    'cloud' => 'Chưa tải được ảnh từ iCloud — kiểm tra mạng hoặc chọn ảnh khác',
    'denied' => 'Quyền đọc ảnh đã bị tắt — chọn ảnh bằng nút Thư viện',
    _ => 'Không mở được ảnh — chọn ảnh khác hoặc nhập tay',
  };

  @override
  String toString() => 'RecentPhotoError($code)';
}

/// Nguồn ảnh gần nhất — tách khỏi giao diện, thay được bằng bản giả trong kiểm thử.
abstract class RecentPhotoSource {
  /// Đọc được thư viện trực tiếp để hiện thẻ gợi ý (chỉ iOS). Ngoài ra: trình chọn ảnh hệ thống.
  bool get inlineSupported;

  /// Trạng thái quyền hiện tại — KHÔNG hiện hộp thoại.
  Future<PhotoPermission> permission();

  /// Xin quyền (chỉ gọi khi người dùng chủ động bật gợi ý).
  Future<PhotoPermission> request();

  /// Vài ảnh tĩnh mới nhất trong tập được phép đọc (không có video), mới → cũ theo thời điểm tạo.
  Future<List<RecentPhotoMeta>> latest({int limit = 12});

  /// Ảnh thu nhỏ (JPEG nhỏ, chỉ ảnh đã có trên máy — không tải iCloud). null = chưa có.
  Future<Uint8List?> thumbnail(String id, {int size = 180});

  /// Xuất ảnh đủ nét để quét (đã xoay đúng chiều, JPEG) ra file tạm → đường dẫn. Lỗi: [RecentPhotoError].
  Future<String> exportForOcr(String id);

  /// iOS quyền giới hạn: mở màn hệ thống để cấp thêm ảnh.
  Future<void> manageLimited();
}

/// Bản thật qua kênh native `lht/recent_photo` (iOS PhotoKit). Android / web: không đọc thư viện.
class ChannelRecentPhotoSource implements RecentPhotoSource {
  static const _ch = MethodChannel('lht/recent_photo');

  @override
  bool get inlineSupported => !kIsWeb && Platform.isIOS;

  Future<T?> _call<T>(String m, [Object? args]) async {
    try {
      return await _ch.invokeMethod<T>(m, args);
    } on MissingPluginException {
      return null;
    }
  }

  @override
  Future<PhotoPermission> permission() async => inlineSupported ? PhotoPermission.parse(await _call<String>('status')) : PhotoPermission.unsupported;

  @override
  Future<PhotoPermission> request() async => inlineSupported ? PhotoPermission.parse(await _call<String>('request')) : PhotoPermission.unsupported;

  @override
  Future<List<RecentPhotoMeta>> latest({int limit = 12}) async {
    if (!inlineSupported) return const [];
    final raw = await _call<List<Object?>>('latest', {'limit': limit});
    return [for (final r in raw ?? const []) ?RecentPhotoMeta.fromMap(r)];
  }

  @override
  Future<Uint8List?> thumbnail(String id, {int size = 180}) async {
    if (!inlineSupported) return null;
    try {
      return await _call<Uint8List>('thumbnail', {'id': id, 'size': size});
    } on PlatformException {
      return null;
    }
  }

  @override
  Future<String> exportForOcr(String id) async {
    if (!inlineSupported) throw const RecentPhotoError('failed');
    try {
      final p = await _call<String>('export', {'id': id, 'maxSide': 2200});
      if (p == null || !await File(p).exists()) throw const RecentPhotoError('failed');
      return p;
    } on PlatformException catch (e) {
      throw RecentPhotoError(const {'gone', 'cloud', 'denied'}.contains(e.code) ? e.code : 'failed');
    }
  }

  @override
  Future<void> manageLimited() async {
    if (inlineSupported) await _call<void>('manageLimited');
  }
}

/// Nguồn đang dùng (kiểm thử thay bằng bản giả).
RecentPhotoSource recentPhotoSource = ChannelRecentPhotoSource();
