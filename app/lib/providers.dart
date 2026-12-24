import 'dart:async';
import 'dart:typed_data';

import 'package:flutter/painting.dart' show PaintingBinding;
import 'package:flutter/widgets.dart' show AppLifecycleListener;

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/legacy.dart';

import 'data/app_update.dart';
import 'data/api.dart';
import 'data/couple.dart';
import 'data/home_plan.dart';
import 'data/home_style.dart';
import 'data/local_store.dart';
import 'data/logic.dart';
import 'data/map/live_share.dart';
import 'data/map/shared_places.dart';
import 'data/lunar.dart';
import 'data/notifications.dart';
import 'data/notify_prefs.dart';
import 'data/quick_entry/quick_entry_repo.dart';
import 'data/realtime.dart';
import 'data/session.dart';
import 'data/sync.dart';
import 'data/unread.dart';

/// Các service dùng chung, khởi tạo một lần trong main().
class Services {
  Services._(this.store, this.api, this.sync, this.realtime, this.session, this.notifier);

  final LocalStore store;
  final ApiClient api;
  final SyncEngine sync;
  final Realtime realtime;
  final Session session;
  final LocalNotifier notifier;

  static Future<Services> create() async {
    final store = LocalStore();
    await store.init();
    final api = ApiClient(store);
    final sync = SyncEngine(store, api);
    final realtime = Realtime();
    final session = Session(store, api, sync, realtime);
    store.onDeletedDropped = QuickEntryRepo.deletionHook(store, () => session.userId);
    final notifier = LocalNotifier()..prefs = () => NotifyPrefs.of(store);
    await notifier.init();
    return Services._(store, api, sync, realtime, session, notifier);
  }

  /// Dùng trong test: không gọi plugin (thông báo, đường dẫn máy), không mạng.
  static Services forTest(LocalStore store) {
    final api = ApiClient(store);
    final sync = SyncEngine(store, api);
    final realtime = Realtime();
    final session = Session(store, api, sync, realtime);
    store.onDeletedDropped = QuickEntryRepo.deletionHook(store, () => session.userId);
    final notifier = LocalNotifier()..prefs = () => NotifyPrefs.of(store);
    return Services._(store, api, sync, realtime, session, notifier);
  }
}

late Services services;

final storeProvider = ChangeNotifierProvider<LocalStore>((ref) => services.store);
final syncProvider = ChangeNotifierProvider<SyncEngine>((ref) => services.sync);
final realtimeProvider = ChangeNotifierProvider<Realtime>((ref) => services.realtime);
final sessionProvider = ChangeNotifierProvider<Session>((ref) => services.session);
final apiProvider = Provider<ApiClient>((ref) => services.api);

/// Cài đặt → Cập nhật ứng dụng (Android APK trực tiếp): một bộ điều khiển dùng chung, giữ tiến độ tải khi rời màn.
final appUpdaterProvider = ChangeNotifierProvider<AppUpdater>((ref) => AppUpdater(services.store));
final notifierProvider = Provider<LocalNotifier>((ref) => services.notifier);

/// Truy vấn tài chính, tự tính lại khi dữ liệu local thay đổi.
/// Nhóm bảng của màn Lịch trình.
const scheduleTables = [E.appSettings, E.events, E.eventItems, E.eventPhotos, E.eventParticipants, E.categories, E.plans];

extension WatchTables on WidgetRef {
  /// Chỉ dựng lại khi các bảng [tables] thực sự đổi (thay cho ref.watch(storeProvider) — vốn dựng lại với MỌI thay đổi).
  LocalStore watchTables(List<String> tables) {
    watch(storeProvider.select((s) => s.versionKey(tables)));
    return read(storeProvider);
  }
}

/// Bảng mà Finance đọc — chỉ khi một trong các bảng này đổi thì màn tài chính mới dựng lại
/// (đồng bộ xong, sửa lịch trình, chat... không làm màn Giao dịch / Thống kê vẽ lại).
/// Có cả quy tắc định kỳ: thiếu bảng này thì thêm / sửa / xoá / bật tắt quy tắc không làm màn Giao dịch định kỳ vẽ lại.
const financeTables = [
  E.appSettings,
  E.currencies,
  E.exchangeRates,
  E.accounts,
  E.categories,
  E.transactions,
  E.attachments,
  E.jarTransactions,
  E.savingsJars,
  E.debts,
  E.debtPayments,
  E.netWorthItems,
  E.netWorthValuations,
  E.budgets,
  E.recurringRules,
];

final financeProvider = Provider<Finance>((ref) {
  ref.watch(storeProvider.select((s) => s.versionKey(financeTables)));
  return Finance(ref.read(storeProvider));
});

/// Ngày hôm nay theo lịch máy; đổi khi qua 0 giờ hoặc khi mở lại app sang ngày khác. Chỉ chạy khi có màn đang dùng.
final todayProvider = NotifierProvider.autoDispose<TodayNotifier, DateTime>(TodayNotifier.new);

class TodayNotifier extends Notifier<DateTime> {
  Timer? _timer;

  @override
  DateTime build() {
    final life = AppLifecycleListener(onResume: _check);
    ref.onDispose(() {
      _timer?.cancel();
      life.dispose();
    });
    _arm();
    final now = DateTime.now();
    return DateTime(now.year, now.month, now.day);
  }

  void _arm() {
    _timer?.cancel();
    final now = DateTime.now();
    _timer = Timer(DateTime(now.year, now.month, now.day + 1).difference(now) + const Duration(seconds: 1), _check);
  }

  void _check() {
    final now = DateTime.now(), d = DateTime(now.year, now.month, now.day);
    if (d != state) state = d;
    _arm();
  }
}

/// Dự báo + mức chi + cảnh báo của Tổng quan: một kết quả dùng chung cho mọi khối, tính lại khi dữ liệu tài chính, cấu hình,
/// ngày hoặc quyền đổi. Không giữ bản cũ khi đổi tài khoản. null = không có quyền xem tài khoản + giao dịch.
final homePlanProvider = Provider.autoDispose<HomePlan?>((ref) {
  final f = ref.watch(financeProvider);
  final today = ref.watch(todayProvider);
  final (ok, debts, jars, budgets, _) = ref.watch(
    sessionProvider.select((s) => (s.can(Perm.taiKhoan) && s.can(Perm.giaoDich), s.can(Perm.congNo), s.can(Perm.huTietKiem), s.can(Perm.dinhMuc), s.userId)),
  );
  if (!ok) return null;
  return HomePlan(f, PlanConfig.of(f.store), today, perms: PlanPerms(debts: debts, jars: jars, budgets: budgets));
});

/// Số tin nhắn chưa đọc (huy hiệu trên menu "Tin nhắn").
final unreadChatProvider = ChangeNotifierProvider<UnreadCounter>(
  (ref) => UnreadCounter(
    services.api,
    services.session,
    services.realtime,
    events: const {'MessageReceived', 'ConversationCreated'},
    load: (api) async {
      final list = await api.get<List<dynamic>>('/conversations');
      return list.fold<int>(0, (s, c) => s + (((c as Map)['unreadCount'] as num?)?.toInt() ?? 0));
    },
  ),
);

/// Số thông báo chưa đọc (huy hiệu trên menu "Thông báo").
final unreadNotificationsProvider = ChangeNotifierProvider<UnreadCounter>(
  (ref) => UnreadCounter(
    services.api,
    services.session,
    services.realtime,
    events: const {'Notification'},
    load: (api) async => ((await api.get<num>('/notifications/unread-count'))).toInt(),
  ),
);

/// Người yêu xác nhận hai chiều + lời mời.
/// Map V5: địa điểm chia sẻ trong phiên (chỉ RAM, tự dọn khi đổi tài khoản / kết nối lại / mất quyền).
final sharedPlacesProvider = ChangeNotifierProvider<SharedPlacesStore>((ref) => SharedPlacesStore(services.api, services.session, services.realtime));

/// Map V6 — phiên người khác chia sẻ vị trí trực tiếp với mình (chỉ RAM).
final liveSharesProvider = ChangeNotifierProvider<LiveSharesStore>((ref) => LiveSharesStore(services.api, services.session, services.realtime));

/// Map V6 — phiên chia sẻ vị trí của chính mình (lấy vị trí chỉ khi phiên đang chạy).
final liveShareControllerProvider = ChangeNotifierProvider<LiveShareController>(
  (ref) => LiveShareController(services.api, services.session, services.realtime, services.store),
);
final coupleProvider = ChangeNotifierProvider<CoupleStore>((ref) => CoupleStore(services.api, services.session, services.realtime, services.store));

/// Số đếm hiện trên ô chức năng (0 = không hiện).
int featureCount(WidgetRef ref, String featureId) => switch (featureId) {
  'chat' => ref.watch(unreadChatProvider).count,
  'notifications' => ref.watch(unreadNotificationsProvider).count,
  'friends' || 'love' => ref.watch(coupleProvider).incoming.length,
  _ => 0,
};

/// Chủ sở hữu phong cách trang chủ trên máy: id tài khoản đang đăng nhập hoặc "guest".
final homeStyleOwnerProvider = Provider<String>((ref) => HomeStyleRepo.ownerOf(ref.watch(sessionProvider.select((s) => s.userId))));

/// Phong cách trang chủ đã áp dụng (lưu trên máy, theo tài khoản). Chưa mở kho (test) → Classic.
final homeStyleProvider = NotifierProvider<HomeStyleNotifier, HomeStyle>(HomeStyleNotifier.new);

class HomeStyleNotifier extends Notifier<HomeStyle> {
  String? _lastOwner;

  @override
  HomeStyle build() {
    final owner = ref.watch(homeStyleOwnerProvider);
    // Đổi tài khoản: bỏ ảnh nền đã giải mã của người trước khỏi bộ nhớ đệm ảnh (không để lộ / tốn RAM)
    if (_lastOwner != null && _lastOwner != owner) PaintingBinding.instance.imageCache.clear();
    _lastOwner = owner;
    final repo = HomeStyleRepo.instance;
    if (repo == null) return HomeStyle.defaults;
    Future.microtask(() => repo.cleanup(owner)); // dọn ảnh nền mồ côi (xem trước bị huỷ khi app tắt…)
    return repo.load(owner);
  }

  /// Áp dụng & lưu. Trả về phong cách thực sự được lưu (ảnh thiếu → Classic).
  Future<HomeStyle> apply(HomeStyle style) async {
    final repo = HomeStyleRepo.instance;
    if (repo == null) return state = style;
    return state = await repo.save(ref.read(homeStyleOwnerProvider), style);
  }
}

/// Nội dung ảnh nền (đọc từ kho ảnh nền của tài khoản). Tự giải phóng khi không còn màn nào hiển thị.
final wallpaperBytesProvider = FutureProvider.autoDispose.family<Uint8List?, (String, String)>((ref, key) async {
  return HomeStyleRepo.instance?.readWallpaper(key.$1, key.$2);
});

/// Tuỳ chọn hiển thị âm lịch (reactive theo từng màn hình, không làm rebuild toàn bộ LocalStore).
final lunarPrefsProvider = NotifierProvider<LunarPrefsNotifier, LunarPrefs>(LunarPrefsNotifier.new);

class LunarPrefsNotifier extends Notifier<LunarPrefs> {
  @override
  LunarPrefs build() {
    final store = ref.read(storeProvider);
    void onSave(LocalStore s, LunarPrefs prefs) {
      if (identical(s, store) && state != prefs) state = prefs;
    }

    LunarPrefs.addListener(onSave);
    ref.onDispose(() => LunarPrefs.removeListener(onSave));
    return LunarPrefs.of(store);
  }

  void setShowTx(bool v) => update((p) => p.copyWith(showTx: v));
  void setShowSchedule(bool v) => update((p) => p.copyWith(showSchedule: v));
  void setShowHome(bool v) => update((p) => p.copyWith(showHome: v));

  void update(LunarPrefs Function(LunarPrefs current) transform) {
    final next = transform(state);
    if (next == state) return;
    state = next;
    next.save(ref.read(storeProvider));
  }
}
