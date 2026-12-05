import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';
import 'package:home_widget/home_widget.dart';

import '../app.dart';
import 'models.dart';

/// Nút trên widget màn hình chính mở app bằng URI `lhtmoney://tx/add?type=1|2`
/// → mở thẳng màn thêm giao dịch (ngày mặc định là hôm nay).
void listenHomeWidgetLaunch() {
  if (kIsWeb || defaultTargetPlatform != TargetPlatform.android) return;
  HomeWidget.initiallyLaunchedFromHomeWidget()
      .then((uri) {
        if (uri != null) WidgetsBinding.instance.addPostFrameCallback((_) => _open(uri));
      })
      .catchError((_) {});
  HomeWidget.widgetClicked.listen(_open, onError: (_) {});
}

/// Mở lịch trình từ payload thông báo "event:<id>|<yyyy-MM-dd>" (lịch đã xoá → trang chi tiết tự báo không còn tồn tại).
void openNotificationPayload(String payload) {
  if (payload.startsWith('jar:')) {
    final id = payload.substring(4);
    if (id.isNotEmpty) WidgetsBinding.instance.addPostFrameCallback((_) => router.push('/jars/detail', extra: {'id': id}));
    return;
  }
  if (!payload.startsWith('event:')) return;
  final parts = payload.substring(6).split('|');
  if (parts.first.isEmpty) return;
  final occ = parts.length > 1 ? DateTime.tryParse(parts[1]) : null;
  WidgetsBinding.instance.addPostFrameCallback((_) => router.push('/schedule/detail', extra: {'id': parts.first, 'occurrence': occ}));
}

void _open(Uri? uri) {
  if (uri == null || uri.host != 'tx' || uri.path != '/add') return;
  final type = int.tryParse(uri.queryParameters['type'] ?? '') ?? TxType.expense;
  router.push('/tx/edit', extra: {'type': type == TxType.income ? TxType.income : TxType.expense});
}
