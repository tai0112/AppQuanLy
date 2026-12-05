import 'dart:async';

import 'package:flutter/widgets.dart';

import '../providers.dart';
import 'local_store.dart';
import 'logic.dart';
import 'net_worth.dart';
import 'session.dart';
import 'sync.dart';

/// Ghi mốc tài sản ròng HÔM NAY ở nền, không bao giờ trong build():
///  - khi dữ liệu tài chính đổi / đồng bộ xong / app quay lại → chờ 5 giây yên lặng (gộp nhiều thay đổi);
///  - tối đa 1 lần mỗi 10 phút (thay đổi trong lúc chờ được ghi ở lượt kế tiếp);
///  - bỏ qua khi đang đồng bộ, khi không có quyền Tài sản ròng.
/// Chỉ so sánh khoá phiên bản bảng (rẻ) — tính tài sản ròng dùng lại kết quả đã memo của Finance.
class NetWorthSnapshotter with WidgetsBindingObserver {
  NetWorthSnapshotter(this.s, {this.debounce = const Duration(seconds: 5), this.minInterval = const Duration(minutes: 10), DateTime Function()? clock})
    : _clock = clock ?? DateTime.now;

  final Services s;
  final Duration debounce;
  final Duration minInterval;
  final DateTime Function() _clock;

  Timer? _timer;
  DateTime? _lastRun;
  String? _lastKey;

  static const _tables = [...financeTables, E.netWorthSnapshots];

  void start() {
    s.store.addListener(_onStore);
    s.sync.addListener(_onStore);
    WidgetsBinding.instance.addObserver(this);
    trigger();
  }

  void dispose() {
    _timer?.cancel();
    s.store.removeListener(_onStore);
    s.sync.removeListener(_onStore);
    WidgetsBinding.instance.removeObserver(this);
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) trigger(force: true);
  }

  void _onStore() {
    final key = s.store.versionKey(_tables);
    if (key == _lastKey) return;
    trigger();
  }

  /// Hẹn một lượt ghi (gộp các lần gọi liên tiếp).
  void trigger({bool force = false}) {
    _timer?.cancel();
    var wait = debounce;
    final last = _lastRun;
    if (last != null && !force) {
      final next = last.add(minInterval).difference(_clock());
      if (next > wait) wait = next;
    }
    _timer = Timer(wait, runNow);
  }

  /// Ghi ngay (dùng trong test). Trả true nếu có ghi mốc.
  bool runNow() {
    _timer = null;
    if (!s.session.can(Perm.taiSanRong)) return false;
    if (s.sync.state == SyncState.syncing) {
      trigger();
      return false;
    }
    _lastRun = _clock();
    final wrote = NetWorthSnapshots.writeToday(Finance(s.store), userKey: s.session.userId ?? 'local', now: _clock());
    _lastKey = s.store.versionKey(_tables);
    return wrote;
  }
}
