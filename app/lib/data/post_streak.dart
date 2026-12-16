import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/legacy.dart';

import 'local_store.dart' show newId;

import '../providers.dart';
import 'api.dart';
import 'background.dart';
import 'realtime.dart';
import 'sync.dart';

/// Trạng thái chuỗi đăng bài (bản máy chủ trả về — app KHÔNG tự tính, chỉ hiển thị).
class PostStreakState {
  PostStreakState(this.raw);
  final Map<String, dynamic> raw;

  int get currentDays => (raw['currentDays'] as num?)?.toInt() ?? 0;
  int get longestDays => (raw['longestDays'] as num?)?.toInt() ?? 0;
  bool get postedToday => raw['postedToday'] == true;
  int get recoveriesLeft => (raw['recoveriesLeft'] as num?)?.toInt() ?? 0;
  int get recoveriesUsed => (raw['recoveriesUsedThisMonth'] as num?)?.toInt() ?? 0;
  int get monthly => (raw['monthlyRecoveries'] as num?)?.toInt() ?? 5;
  String? get today => raw['today'] as String?;
  String? get lastPostDay => raw['lastPostDay'] as String?;

  /// Ngày bỏ lỡ có thể nối (yyyy-MM-dd) — chỉ có khi còn lượt và còn trong hạn.
  String? get recoverableMissedDay => raw['recoverableMissedDay'] as String?;
  DateTime? get recoverDeadline => DateTime.tryParse(raw['recoverDeadline'] as String? ?? '')?.toLocal();
  List<Map<String, dynamic>> get recoveries => ((raw['recoveries'] as List?) ?? const []).cast<Map<String, dynamic>>();
}

/// Chuỗi đăng bài của tài khoản đang đăng nhập. Cập nhật khi: mở màn (refresh), máy chủ xác nhận bài đang chờ đã đăng (outbox),
/// tín hiệu realtime "PostStreak" (máy khác đăng / khôi phục), kết nối lại realtime, app quay lại foreground (qua nửa đêm).
class PostStreakController extends ChangeNotifier with WidgetsBindingObserver {
  PostStreakController(this._api, Realtime rt, SyncEngine sync, {required this.userId}) {
    _subs.add(
      rt.events.listen((e) {
        if (e.method == 'PostStreak') _set(Map<String, dynamic>.from(e.data));
      }),
    );
    _subs.add(
      sync.outboxSent.listen((s) {
        if (s.kind == 'post') refresh();
      }),
    );
    var wasConnected = rt.connected;
    void onRt() {
      final c = rt.connected;
      if (c && !wasConnected) refresh(); // vừa kết nối lại → có thể đã lỡ tín hiệu
      wasConnected = c;
    }

    rt.addListener(onRt);
    _disposers.add(() => rt.removeListener(onRt));
    WidgetsBinding.instance.addObserver(this);
  }

  final ApiClient _api;
  final String? userId;
  final _subs = <StreamSubscription<dynamic>>[];
  final _disposers = <VoidCallback>[];

  PostStreakState? state;
  bool loading = false;
  String? error;
  bool recovering = false;

  /// Mã yêu cầu theo ngày bỏ lỡ: bấm lại / gửi lại sau mất mạng dùng CÙNG mã → máy chủ không trừ thêm lượt.
  final _requestIds = <String, String>{};
  bool _disposed = false;

  void _set(Map<String, dynamic> raw) {
    state = PostStreakState(raw);
    WidgetRuntimeCache.streak = state;
    error = null;
    if (!_disposed) notifyListeners();
  }

  Future<void> refresh() async {
    if (userId == null || loading) return;
    loading = true;
    if (!_disposed) notifyListeners();
    try {
      _set(await _api.get<Map<String, dynamic>>('/posts/streak'));
    } on ApiException catch (e) {
      error = e.offline ? 'Đang offline' : e.message;
    } catch (_) {
      error = 'Chưa tải được chuỗi đăng bài'; // máy chủ cũ chưa có API / dữ liệu lạ → chỉ ẩn thẻ
    } finally {
      loading = false;
      if (!_disposed) notifyListeners();
    }
  }

  /// Dùng một lượt khôi phục. Trả lỗi (chuỗi) để giao diện báo; null = thành công.
  Future<String?> recover(String missedDay) async {
    if (recovering) return null;
    recovering = true;
    notifyListeners();
    try {
      final id = _requestIds.putIfAbsent(missedDay, newId);
      _set(await _api.post<Map<String, dynamic>>('/posts/streak/recover', {'requestId': id, 'missedDay': missedDay}));
      return null;
    } on ApiException catch (e) {
      if (!e.offline) unawaited(refresh()); // hết hạn / hết lượt → lấy lại trạng thái đúng
      return e.offline ? 'Đang offline — chưa khôi phục được, thử lại khi có mạng' : e.message;
    } finally {
      recovering = false;
      if (!_disposed) notifyListeners();
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed && this.state != null) refresh(); // có thể đã qua nửa đêm
  }

  @override
  void dispose() {
    _disposed = true;
    WidgetsBinding.instance.removeObserver(this);
    for (final s in _subs) {
      s.cancel();
    }
    for (final d in _disposers) {
      d();
    }
    super.dispose();
  }
}

final postStreakProvider = ChangeNotifierProvider<PostStreakController>((ref) {
  final uid = ref.watch(sessionProvider.select((s) => s.userId));
  return PostStreakController(ref.read(apiProvider), ref.read(realtimeProvider), ref.read(syncProvider), userId: uid);
});
