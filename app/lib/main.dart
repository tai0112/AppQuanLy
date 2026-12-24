import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/date_symbol_data_local.dart';

import 'app.dart';
import 'core/http_overrides.dart';
import 'data/app_update.dart';
import 'data/background.dart';
import 'data/home_style.dart';
import 'data/logic.dart';
import 'data/push_service.dart';
import 'data/savings_goals.dart';
import 'data/widget_launch.dart';
import 'providers.dart';
import 'core/motion.dart';

Future<void> main() async {
  // Bắt mọi lỗi bất đồng bộ (vd SignalR rớt kết nối khi mất mạng) để app không bị crash.
  await runZonedGuarded(() async {
    WidgetsFlutterBinding.ensureInitialized();
    setupHttpOverrides();
    await initializeDateFormatting('vi');
    services = await Services.create();
    try {
      HomeStyleRepo.instance = await HomeStyleRepo.open(); // phong cách trang chủ (trên máy) — lỗi thì dùng Classic
    } catch (e) {
      debugPrint('Không mở được kho phong cách trang chủ: $e');
    }
    await services.session.boot();
    Motion.load(services.store); // giảm chuyển động / rung phản hồi (cài đặt theo máy)
    GoalActions.recover(services.store); // hoàn tất nghiệp vụ hũ bị ngắt giữa chừng (journal)
    runDueRecurringRules(services.store);
    services.sync.start();
    startBackgroundTasks(services);
    unawaited(AppUpdater.onLaunch(services.store)); // vừa cài bản cập nhật APK → ghi nhận + dọn tệp tải (không gọi mạng)
    runApp(const ProviderScope(child: LhtApp()));
    listenHomeWidgetLaunch();
    // Bấm thông báo ngày quan trọng → mở đúng lịch trình (cả khi app đang tắt).
    services.notifier.onTap = openNotificationPayload;
    listenNotifySession();
    unawaited(PushService(services).init());
    services.notifier.launchPayload().then((p) {
      if (p != null) openNotificationPayload(p);
    });
    // Bản phát hành chỉ ghi loại lỗi: nội dung lỗi có thể kèm dữ liệu đang xử lý (câu nói, câu gõ) và log máy thì app khác cũng đọc được.
  }, (error, stack) => debugPrint('Lỗi không xử lý: ${kReleaseMode ? error.runtimeType : error}'));
}
