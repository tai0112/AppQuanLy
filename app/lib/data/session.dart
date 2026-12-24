import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';

import 'api.dart';
import 'home_style.dart';
import 'background.dart';
import 'local_store.dart';
import 'realtime.dart';
import 'report/report_engine.dart';
import 'seed.dart';
import 'sync.dart';

/// Mã chức năng (khớp PermissionCatalog phía server).
class Perm {
  static const giaoDich = 'TAI_CHINH.GIAO_DICH';
  static const taiKhoan = 'TAI_CHINH.TAI_KHOAN';
  static const thongKe = 'TAI_CHINH.THONG_KE';
  static const danhMuc = 'TAI_CHINH.DANH_MUC';
  static const dinhMuc = 'TAI_CHINH.DINH_MUC';
  static const huTietKiem = 'TAI_CHINH.HU_TIET_KIEM';
  static const congNo = 'TAI_CHINH.CONG_NO';
  static const taiSanRong = 'TAI_CHINH.TAI_SAN_RONG';
  static const tienDien = 'TIEN_ICH.TIEN_DIEN';
  static const ngayYeu = 'TIEN_ICH.NGAY_YEU';
  static const chuKy = 'TIEN_ICH.CHU_KY';
  static const nhacNho = 'TIEN_ICH.NHAC_NHO';
  static const diCho = 'TIEN_ICH.DI_CHO';
  static const lichTrinh = 'LICH_TRINH.LICH';
  static const banBe = 'XA_HOI.BAN_BE';
  static const tinNhan = 'XA_HOI.TIN_NHAN';
  static const baiViet = 'XA_HOI.BAI_VIET';
  static const qtVaiTro = 'QUAN_TRI.VAI_TRO';
  static const qtNguoiDung = 'QUAN_TRI.NGUOI_DUNG';
  static const qtChucNang = 'QUAN_TRI.CHUC_NANG';
  static const qtBaoCao = 'QUAN_TRI.BAO_CAO';
  static const qtNhatKy = 'QUAN_TRI.NHAT_KY';
  static const qtGiaThiTruong = 'QUAN_TRI.GIA_THI_TRUONG';
  static const qtChuoiDangBai = 'QUAN_TRI.CHUOI_DANG_BAI';
  static const qtDiCho = 'QUAN_TRI.DI_CHO';
  static const qtDiChoDuyetMien = 'QUAN_TRI.DI_CHO_DUYET_MIEN';
  static const qtDiChoVanHanh = 'QUAN_TRI.DI_CHO_VAN_HANH';
  static const qtDiChoCongBo = 'QUAN_TRI.DI_CHO_CONG_BO';

  /// Chức năng cá nhân dùng được khi chưa đăng nhập (offline).
  static const offline = {giaoDich, taiKhoan, thongKe, danhMuc, dinhMuc, huTietKiem, congNo, taiSanRong, tienDien, ngayYeu, chuKy, nhacNho, lichTrinh};
}

/// Phiên đăng nhập + quyền động (menu do server trả về theo vai trò).
class Session extends ChangeNotifier {
  Session(this.store, this.api, this.sync, this.realtime) {
    api.onSessionExpired = () {
      expired = true;
      realtime.disconnect();
      notifyListeners();
    };
    _loadCached();
    _profileEvents = realtime.events.listen((e) {
      if (e.method == 'ProfileUpdated' && e.data['userId'] == userId) {
        unawaited(refreshProfile());
      }
    });
    realtime.addListener(_onRealtimeChanged);
  }

  final LocalStore store;
  final ApiClient api;
  final SyncEngine sync;
  final Realtime realtime;
  late final StreamSubscription<RtEvent> _profileEvents;
  bool _wasConnected = false;

  void _onRealtimeChanged() {
    final connected = realtime.connected;
    if (connected && !_wasConnected) unawaited(refreshProfile());
    _wasConnected = connected;
  }

  @override
  void dispose() {
    realtime.removeListener(_onRealtimeChanged);
    unawaited(_profileEvents.cancel());
    super.dispose();
  }

  Map<String, dynamic>? user;
  Set<String> codes = {};
  List<String> roles = [];
  List<Map<String, dynamic>> menu = [];
  bool expired = false;

  bool get isLoggedIn => api.isLoggedIn;
  String? get userId => user?['id'] as String?;

  /// Có quyền dùng chức năng? Chưa đăng nhập → chỉ chức năng cá nhân.
  bool can(String code) => isLoggedIn ? codes.contains(code) : Perm.offline.contains(code);
  bool get isAdmin => codes.any((c) => c.startsWith('QUAN_TRI.'));

  void _loadCached() {
    final u = store.meta('user');
    if (u != null) user = jsonDecode(u) as Map<String, dynamic>;
    final p = store.meta('perms');
    if (p != null) _applyPerms(jsonDecode(p) as Map<String, dynamic>);
  }

  void _applyPerms(Map<String, dynamic> p) {
    codes = (p['codes'] as List).cast<String>().toSet();
    roles = (p['roles'] as List).cast<String>();
    menu = (p['menu'] as List).cast<Map<String, dynamic>>();
  }

  /// Khởi động: kết nối realtime + làm mới quyền nếu đã đăng nhập.
  Future<void> boot() async {
    seedDefaults(store);
    if (!isLoggedIn) {
      ensureEventCategories(store);
      ensureActivityTemplates(store);
    }
    if (isLoggedIn) {
      unawaited(_connectRealtime());
      unawaited(refreshPermissions());
      unawaited(refreshProfile());
    }
  }

  Future<void> refreshProfile() async {
    final id = userId;
    if (!isLoggedIn || id == null) return;
    try {
      final profile = await api.get<Map<String, dynamic>>('/me');
      if (userId == id && profile['id'] == id) updateUser(profile);
    } on ApiException catch (_) {
      // Offline: giữ hồ sơ đã cache.
    }
  }

  Future<void> refreshPermissions() async {
    try {
      final p = await api.get<Map<String, dynamic>>('/me/permissions');
      store.setMeta('perms', jsonEncode(p));
      _applyPerms(p);
      notifyListeners();
    } on ApiException catch (_) {
      // offline: giữ quyền đã cache
    }
  }

  Future<void> _connectRealtime() => realtime.connect(api.baseUrl, () async => api.accessToken ?? '');

  Future<void> login(String login, String password) async {
    final r = await api.post<Map<String, dynamic>>('/auth/login', {'login': login, 'password': password});
    await _afterAuth(r);
  }

  Future<void> register(String email, String username, String password, String displayName, {required bool acceptTerms}) async {
    final r = await api.post<Map<String, dynamic>>('/auth/register', {
      'email': email,
      'username': username,
      'password': password,
      'displayName': displayName,
      'acceptTerms': acceptTerms,
    });
    await _afterAuth(r);
  }

  Future<void> _afterAuth(Map<String, dynamic> r) async {
    final previousUser = store.meta('lastUserId');
    final newUser = (r['user'] as Map)['id'] as String;
    // Đăng nhập tài khoản khác với dữ liệu đang có trên máy → xoá dữ liệu cũ.
    if (previousUser != null && previousUser != newUser) {
      sync.resetSession();
      await store.wipe();
      ReportEngine.clearCache();
    WidgetRuntimeCache.weather = null;
    WidgetRuntimeCache.weatherLabel = null;
    WidgetRuntimeCache.streak = null;
      seedDefaults(store);
    }
    api.saveTokens(r);
    store.setMeta('lastUserId', newUser);
    updateUser(Map<String, dynamic>.from(r['user'] as Map));
    expired = false;
    await refreshPermissions();
    notifyListeners();
    unawaited(_connectRealtime());
    await sync.firstSyncAfterLogin();
  }

  void updateUser(Map<String, dynamic> u) {
    user = u;
    store.setMeta('user', jsonEncode(u));
    notifyListeners();
  }

  /// Hook gọi trước khi xoá token đăng nhập (vd: thu hồi FCM push token).
  Future<void> Function()? onBeforeLogout;

  /// Các việc phải làm trước khi rời tài khoản (đăng xuất / xoá tài khoản) — vd. Map V6 dừng chia sẻ vị trí trực tiếp ngay.
  final List<Future<void> Function()> beforeSignOut = [];

  Future<void> _runBeforeSignOut() async {
    for (final f in List.of(beforeSignOut)) {
      try {
        await f();
      } catch (_) {}
    }
  }

  /// Xoá tài khoản vĩnh viễn trên máy chủ (cần mật khẩu), rồi xoá sạch dữ liệu trên máy. Không đẩy dữ liệu chờ lên nữa.
  Future<void> deleteAccount(String password) async {
    await _runBeforeSignOut();
    try {
      await onBeforeLogout?.call();
    } catch (_) {}
    await api.post('/me/delete', {'password': password});
    final deletedId = userId;
    if (deletedId != null) await HomeStyleRepo.instance?.purge(HomeStyleRepo.ownerOf(deletedId)); // ảnh nền / phong cách trên máy
    await realtime.disconnect();
    api.clearTokens();
    sync.resetSession();
    await store.wipe();
    ReportEngine.clearCache();
    WidgetRuntimeCache.weather = null;
    WidgetRuntimeCache.weatherLabel = null;
    WidgetRuntimeCache.streak = null;
    store.setMeta('lastUserId', null);
    user = null;
    codes = {};
    roles = [];
    menu = [];
    seedDefaults(store);
    notifyListeners();
  }

  /// Đăng xuất: đẩy nốt dữ liệu rồi xoá dữ liệu trên máy.
  /// Còn thay đổi chưa gửi được (mất mạng, máy chủ lỗi / từ chối) → KHÔNG đăng xuất, không xoá gì; trả về số thay đổi còn chờ
  /// để giao diện hỏi lại. [discardPending] = người dùng đã đồng ý bỏ các thay đổi đó. Trả về 0 khi đã đăng xuất.
  Future<int> logout({bool discardPending = false}) async {
    if (!discardPending) {
      try {
        await sync.flush();
        // Lượt đồng bộ có thể tự sinh bản ghi mặc định mới (mẫu hoạt động, danh mục lịch trình…) → đẩy thêm vài lượt khi mạng vẫn tốt.
        for (var i = 0; i < 2 && sync.pending > 0 && sync.state == SyncState.idle; i++) {
          await sync.sync();
        }
      } catch (_) {}
      final left = sync.pendingForLogout;
      if (left > 0) return left;
    }
    await _runBeforeSignOut();
    try {
      await onBeforeLogout?.call();
      final rt = api.refreshToken;
      if (rt != null) await api.post('/auth/logout', {'refreshToken': rt});
    } catch (_) {}
    await realtime.disconnect();
    api.clearTokens();
    sync.resetSession();
    await store.wipe();
    ReportEngine.clearCache();
    WidgetRuntimeCache.weather = null;
    WidgetRuntimeCache.weatherLabel = null;
    WidgetRuntimeCache.streak = null; // kết quả báo cáo nhớ theo phiên bản kho — kho mới có thể trùng phiên bản
    user = null;
    codes = {};
    roles = [];
    menu = [];
    seedDefaults(store);
    notifyListeners();
    return 0;
  }
}
