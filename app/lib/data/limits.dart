import 'dart:convert';

import 'package:characters/characters.dart';
import 'package:flutter/foundation.dart';

import 'api.dart';
import 'local_store.dart';

/// Số ký tự HIỂN THỊ (extended grapheme cluster, UAX #29) — cùng quy ước với máy chủ (`StringInfo`) và web (`Intl.Segmenter`):
/// "ệ" dựng sẵn hay tổ hợp, emoji ZWJ, cờ, màu da đều là 1. Chỉ đếm, không bao giờ cắt chữ.
int graphemeLength(String s) => s.isEmpty ? 0 : s.characters.length;

/// Giới hạn công khai (P0.4): chỉ các con số người dùng thấy cạnh ô nhập. Mặc định cài sẵn = hợp đồng chung
/// `docs/security/public-limits.json` (test đồng bộ với backend và web); khi có mạng thì lấy bản máy chủ qua `GET /limits`
/// và làm mới khi cần ([refresh]: cache [ttl], nghỉ [errorCooldown] sau lỗi). Máy chủ vẫn là nơi quyết định — số ở client chỉ để báo sớm.
class PublicLimits {
  const PublicLimits({
    required this.postMaxChars,
    required this.postMaxPhotos,
    required this.postMaxPhotoBytes,
    required this.postLocationMaxChars,
    required this.commentMaxChars,
    required this.messageMaxChars,
    required this.searchMaxChars,
    required this.uploadMaxImageBytes,
  });

  final int postMaxChars;
  final int postMaxPhotos;
  final int postMaxPhotoBytes;
  final int postLocationMaxChars;
  final int commentMaxChars;
  final int messageMaxChars;
  final int searchMaxChars;
  final int uploadMaxImageBytes;

  static const version = 1;

  static const defaults = PublicLimits(
    postMaxChars: 5000,
    postMaxPhotos: 10,
    postMaxPhotoBytes: 30 * 1024 * 1024,
    postLocationMaxChars: 200,
    commentMaxChars: 1000,
    messageMaxChars: 4000,
    searchMaxChars: 200,
    uploadMaxImageBytes: 5 * 1024 * 1024,
  );

  static final _value = ValueNotifier<PublicLimits>(defaults);

  /// Giới hạn đang dùng (mặc định cài sẵn cho tới khi lấy được bản máy chủ).
  static PublicLimits get current => _value.value;
  static set current(PublicLimits v) => _value.value = v;

  /// Báo khi ngưỡng đổi (màn hình đang mở cập nhật bộ đếm; không đụng tới chữ / ảnh người dùng đang soạn).
  static ValueListenable<PublicLimits> get listenable => _value;

  static const metaKey = 'publicLimits';

  /// Đọc từ JSON máy chủ / bộ đệm; trường thiếu / sai kiểu / ≤ 0 → giữ số của [fallback] (mặc định cài sẵn; khi làm mới là
  /// bản tốt gần nhất) — máy chủ cũ, dữ liệu hỏng.
  factory PublicLimits.fromJson(Map<String, dynamic> m, {PublicLimits fallback = defaults}) {
    int pick(String group, String key, int fallback) {
      final g = m[group];
      final v = g is Map ? g[key] : null;
      return v is num && v > 0 ? v.toInt() : fallback;
    }

    final d = fallback;
    return PublicLimits(
      postMaxChars: pick('post', 'maxChars', d.postMaxChars),
      postMaxPhotos: pick('post', 'maxPhotos', d.postMaxPhotos),
      postMaxPhotoBytes: pick('post', 'maxPhotoBytes', d.postMaxPhotoBytes),
      postLocationMaxChars: pick('post', 'locationMaxChars', d.postLocationMaxChars),
      commentMaxChars: pick('comment', 'maxChars', d.commentMaxChars),
      messageMaxChars: pick('message', 'maxChars', d.messageMaxChars),
      searchMaxChars: pick('search', 'maxChars', d.searchMaxChars),
      uploadMaxImageBytes: pick('upload', 'maxImageBytes', d.uploadMaxImageBytes),
    );
  }

  Map<String, dynamic> toJson() => {
    'version': version,
    'post': {'maxChars': postMaxChars, 'maxPhotos': postMaxPhotos, 'maxPhotoBytes': postMaxPhotoBytes, 'locationMaxChars': postLocationMaxChars},
    'comment': {'maxChars': commentMaxChars},
    'message': {'maxChars': messageMaxChars},
    'search': {'maxChars': searchMaxChars},
    'upload': {'maxImageBytes': uploadMaxImageBytes},
  };

  @override
  bool operator ==(Object other) => other is PublicLimits && jsonEncode(other.toJson()) == jsonEncode(toJson());

  @override
  int get hashCode =>
      Object.hash(postMaxChars, postMaxPhotos, postMaxPhotoBytes, postLocationMaxChars, commentMaxChars, messageMaxChars, searchMaxChars, uploadMaxImageBytes);

  /// Nạp bản đã lưu lần trước (mở app offline vẫn dùng đúng số của máy chủ).
  static void loadCached(LocalStore store) {
    final raw = store.meta(metaKey);
    if (raw == null) return;
    try {
      current = PublicLimits.fromJson((jsonDecode(raw) as Map).cast<String, dynamic>());
    } catch (_) {}
  }

  /// Bản máy chủ còn mới trong ngần này kể từ lần tải THÀNH CÔNG gần nhất.
  static const ttl = Duration(minutes: 5);

  /// Lỗi tải (mất mạng, máy chủ cũ, phản hồi hỏng) → chỉ thử lại ở lần kích hoạt sau ngần này.
  static const errorCooldown = Duration(seconds: 30);

  /// Đồng hồ (test thay bằng đồng hồ giả).
  @visibleForTesting
  static DateTime Function() clock = DateTime.now;

  static DateTime? _okAt;
  static DateTime? _failAt;
  static Future<void>? _inFlight;
  static int _epoch = 0;

  /// Làm mới khi cần (đầu phiên, app trở lại, mỗi lượt đồng bộ): còn trong [ttl] / đang nghỉ sau lỗi → không gọi; nhiều nơi gọi
  /// cùng lúc → dùng chung MỘT request. Lỗi / phản hồi không hợp lệ → giữ bản tốt gần nhất. Không bao giờ ném lỗi.
  static Future<void> refresh(ApiClient api, LocalStore store) {
    final running = _inFlight;
    if (running != null) return running;
    final now = clock();
    final ok = _okAt, fail = _failAt;
    if (ok != null && now.difference(ok) < ttl) return Future.value();
    if (fail != null && now.difference(fail) < errorCooldown) return Future.value();
    final epoch = _epoch;
    late final Future<void> f;
    f = _fetch(api, store, epoch).whenComplete(() {
      if (identical(_inFlight, f)) _inFlight = null;
    });
    _inFlight = f;
    return f;
  }

  static Future<void> _fetch(ApiClient api, LocalStore store, int epoch) async {
    try {
      final m = await api.get<Map<String, dynamic>>('/limits');
      if (epoch != _epoch) return; // phản hồi của phiên cũ → bỏ
      if (!const ['post', 'comment', 'message', 'search', 'upload'].any((k) => m[k] is Map)) throw const FormatException('Phản hồi /limits không hợp lệ');
      final next = PublicLimits.fromJson(m, fallback: current);
      _okAt = clock();
      _failAt = null;
      current = next;
      final json = jsonEncode(next.toJson());
      if (store.meta(metaKey) != json) store.setMeta(metaKey, json);
    } catch (_) {
      if (epoch == _epoch) _failAt = clock(); // giữ số đang dùng
    }
  }

  /// Đổi phiên người dùng: bỏ request đang bay của phiên cũ (phản hồi về sẽ bị bỏ qua), lần kích hoạt sau tải lại.
  static void resetSession() {
    _epoch++;
    _inFlight = null;
    _okAt = null;
    _failAt = null;
  }

  /// Chỉ test: về trạng thái ban đầu.
  @visibleForTesting
  static void debugReset() {
    resetSession();
    clock = DateTime.now;
    current = defaults;
  }
}

/// Giới hạn chỉ ở phía client (không công khai từ máy chủ): giãn tốc độ cho khớp chính sách máy chủ, không retry vô hạn.
abstract final class ClientLimits {
  /// Số ảnh tải lên song song.
  static const uploadConcurrency = 3;

  /// Gửi tin: tối đa 5 tin / giây (máy chủ: 5 / giây + 60 / phút).
  static const chatSendsPerSecond = 5;

  /// Sự kiện "đang gõ": tối đa 2 / giây (máy chủ bỏ lặng lẽ phần dư).
  static const typingPerSecond = 2;

  /// Số lần thử lại tối đa cho một mục (ảnh / bài / tin) khi máy chủ báo lỗi tạm thời. Hết lượt → đánh dấu lỗi, chờ người dùng.
  static const maxAttempts = 8;

  /// Ảnh lớn hơn trần upload mới nén lại (một lần, lúc chọn ảnh); ảnh nhỏ hơn giữ nguyên byte (HEIC / GIF động không bị đổi).
  static int get compressAboveBytes => PublicLimits.current.uploadMaxImageBytes;
}

/// Cửa sổ trượt phía client: [acquire] chờ tới khi còn suất (không bao giờ bỏ mục), [tryAcquire] trả false khi hết suất.
class RateGate {
  RateGate(this.max, this.window, {DateTime Function()? now, Future<void> Function(Duration)? sleep})
    : _now = now ?? DateTime.now,
      _sleep = sleep ?? ((d) => Future<void>.delayed(d));

  final int max;
  final Duration window;
  final DateTime Function() _now;
  final Future<void> Function(Duration) _sleep;
  final _stamps = <DateTime>[];

  void _evict(DateTime now) => _stamps.removeWhere((t) => !now.isBefore(t.add(window)));

  bool tryAcquire() {
    final now = _now();
    _evict(now);
    if (_stamps.length >= max) return false;
    _stamps.add(now);
    return true;
  }

  /// Thời gian còn phải chờ để có suất (zero = có ngay).
  Duration get wait {
    final now = _now();
    _evict(now);
    return _stamps.length < max ? Duration.zero : _stamps.first.add(window).difference(now);
  }

  Future<void> acquire() async {
    while (!tryAcquire()) {
      await _sleep(wait);
    }
  }
}
