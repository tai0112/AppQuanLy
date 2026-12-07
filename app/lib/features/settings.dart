import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_animate/flutter_animate.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../core/config.dart';
import '../core/format.dart';
import '../core/theme.dart';
import '../core/ui.dart';
import '../data/api.dart';
import '../data/local_store.dart';
import '../data/models.dart';
import '../data/session.dart';
import '../data/sync.dart';
import '../data/calendar_look.dart';
import '../data/holidays.dart';
import '../data/recent_photo.dart';
import '../data/post_location.dart' show PostLocationPrefs;
import '../data/time_config.dart';
import '../data/tx_entry.dart';
import '../providers.dart';
import 'common.dart';
import 'avatar_editor.dart';
import 'registry.dart';
import 'shell.dart';
import 'social.dart';
import '../core/motion.dart';
import 'banner_settings.dart';
import 'color_picker.dart';
import '../data/banner_style.dart' show parseHex;
import '../core/app_style.dart' show presetAccent;
import 'schedule.dart' show ScheduleRangeToggle;

/// Một dòng cài đặt (dữ liệu) — để lọc theo ô tìm kiếm.
class _S {
  const _S({
    required this.icon,
    required this.color,
    required this.title,
    this.subtitle,
    this.value,
    this.onTap,
    this.switchValue,
    this.onSwitch,
    this.danger = false,
    this.keywords = '',
  });
  final IconData icon;
  final Color color;
  final String title;
  final String? subtitle;
  final String? value;
  final VoidCallback? onTap;
  final bool? switchValue;
  final ValueChanged<bool>? onSwitch;
  final bool danger;
  final String keywords;

  bool matches(String q) => q.isEmpty || Fmt.fold('$title ${subtitle ?? ''} ${value ?? ''} $keywords').contains(q);
}

class SettingsPage extends ConsumerStatefulWidget {
  const SettingsPage({super.key});

  @override
  ConsumerState<SettingsPage> createState() => _SettingsPageState();
}

class _SettingsPageState extends ConsumerState<SettingsPage> {
  final search = TextEditingController();
  String q = '';

  /// Bật gợi ý ảnh gần nhất: chỉ lúc này mới xin quyền đọc ảnh (iOS). Từ chối → giữ tắt, trình chọn ảnh vẫn dùng được.
  Future<void> _toggleRecentPhoto(LocalStore store, bool on) async {
    if (!on) {
      setState(() => RecentPhotoPrefs.setEnabled(store, false));
      return;
    }
    final src = recentPhotoSource;
    if (!src.inlineSupported) {
      setState(() => RecentPhotoPrefs.setEnabled(store, true));
      return;
    }
    var p = await src.permission();
    if (p == PhotoPermission.notDetermined) p = await src.request();
    if (!mounted) return;
    if (!p.canRead) {
      setState(() => RecentPhotoPrefs.setEnabled(store, false));
      showToast(context, 'Chưa có quyền đọc ảnh nên chưa bật gợi ý. Vẫn chọn ảnh bằng nút Thư viện; muốn bật: Cài đặt → LinTin → Ảnh.', error: true);
      return;
    }
    setState(() => RecentPhotoPrefs.setEnabled(store, true));
    if (p == PhotoPermission.limited) showToast(context, 'Đã bật — chỉ gợi ý trong những ảnh bạn đã cấp cho LinTin');
  }

  @override
  void dispose() {
    search.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final store = ref.watchTables(const [E.appSettings]);
    final session = ref.watch(sessionProvider);
    final f = ref.watch(financeProvider);
    final settings = AppSettingsRec(store.all(E.appSettings).firstOrNull ?? {});
    void update(Map<String, dynamic> v) => store.put(E.appSettings, {...settings.m, ...v});
    final seed = hexColor(settings.primaryColor, AppColors.seeds.first);
    final homeStyle = ref.watch(homeStyleProvider);
    final styleAccentColor = homeStyle.isClassic ? null : presetAccent(homeStyle.preset, Theme.of(context).brightness == Brightness.dark);
    final scheme = Theme.of(context).colorScheme;
    final host = Uri.tryParse(ref.read(apiProvider).baseUrl)?.authority ?? ref.read(apiProvider).baseUrl;

    final groups = <(String, List<_S>)>[
      (
        'Tài chính',
        [
          _S(
            icon: Icons.currency_exchange_rounded,
            color: const Color(0xFF30A46C),
            title: 'Tiền tệ & tỷ giá',
            value: f.baseCurrency,
            keywords: 'tien te ty gia currency',
            onTap: () => context.push('/currencies'),
          ),
          _S(
            icon: Icons.category_rounded,
            color: const Color(0xFFF76B15),
            title: 'Danh mục thu / chi',
            keywords: 'danh muc',
            onTap: () => context.push('/categories'),
          ),
          _S(
            icon: Icons.account_balance_wallet_rounded,
            color: const Color(0xFF0090FF),
            title: 'Nguồn tiền mặc định',
            subtitle: 'Chọn sẵn khi thêm giao dịch',
            value: f.account(settings.defaultAccountId)?.name ?? 'Tài khoản đầu tiên',
            keywords: 'tai khoan tien mat vi',
            onTap: () async {
              final v = await pickFromList<String>(
                context,
                title: 'Nguồn tiền mặc định',
                selected: settings.defaultAccountId ?? '',
                items: [
                  ('', 'Tài khoản đầu tiên', Icons.looks_one_rounded),
                  for (final a in f.accounts.where((a) => !a.isArchived)) (a.id, a.name, a.isCash ? Icons.payments_rounded : Icons.account_balance_rounded),
                ],
              );
              if (v != null) update({'defaultAccountId': v.isEmpty ? null : v});
            },
          ),
          _S(
            icon: Icons.history_rounded,
            color: const Color(0xFF8E4EC6),
            title: 'Nhớ nguồn tiền lần trước',
            subtitle: 'Tự chọn tài khoản / tiền mặt vừa dùng',
            keywords: 'nho tai khoan',
            switchValue: settings.rememberLastAccount,
            onSwitch: (v) => update({'rememberLastAccount': v}),
          ),
          _S(
            icon: Icons.photo_camera_rounded,
            color: const Color(0xFF3E63DD),
            title: 'Khi thêm khoản chi',
            subtitle: TxEntry.mode(store).hint,
            value: TxEntry.mode(store).label,
            keywords: 'may anh camera chup hoa don quet ocr nhap nhanh them chi tieu',
            onTap: () async {
              final v = await pickFromList<TxEntryMode>(
                context,
                title: 'Khi thêm khoản chi',
                selected: TxEntry.mode(store),
                items: [
                  (TxEntryMode.form, TxEntryMode.form.label, Icons.edit_note_rounded),
                  (TxEntryMode.camera, TxEntryMode.camera.label, Icons.photo_camera_rounded),
                  (TxEntryMode.last, TxEntryMode.last.label, Icons.history_rounded),
                ],
              );
              if (v != null) setState(() => TxEntry.setMode(store, v));
            },
          ),
          _S(
            icon: Icons.attach_file_rounded,
            color: const Color(0xFF12A594),
            title: 'Đính kèm ảnh đã quét',
            subtitle: 'Tắt = ảnh hoá đơn chỉ dùng để đọc số tiền, không lưu vào giao dịch',
            keywords: 'anh hoa don dinh kem quet ocr chung tu',
            switchValue: TxEntry.attachScans(store),
            onSwitch: (v) => setState(() => TxEntry.setAttachScans(store, v)),
          ),
          _S(
            icon: Icons.notes_rounded,
            color: const Color(0xFF8E4EC6),
            title: 'Tự điền ghi chú từ ảnh',
            subtitle: 'Khi quét ảnh, điền nội dung chuyển khoản / tên cửa hàng vào ghi chú (chỉ khi ghi chú đang trống)',
            keywords: 'ghi chu noi dung chuyen khoan quet anh ocr tu dien',
            switchValue: TxEntry.scanFillsNote(store),
            onSwitch: (v) => setState(() => TxEntry.setScanFillsNote(store, v)),
          ),
          _S(
            icon: Icons.screenshot_monitor_rounded,
            color: const Color(0xFF0090FF),
            title: 'Gợi ý ảnh gần nhất',
            subtitle: recentPhotoSource.inlineSupported
                ? 'Khi thêm giao dịch, gợi ý ảnh chụp màn hình vừa chụp (15 phút). Chỉ đọc số tiền khi bạn bấm "Dùng ảnh này"'
                : 'Khi thêm giao dịch, có nút mở nhanh ảnh gần đây (ảnh mới nhất nằm đầu). Không xin quyền đọc cả thư viện ảnh',
            keywords: 'anh gan nhat chup man hinh screenshot chuyen khoan quet ocr goi y thu vien',
            switchValue: RecentPhotoPrefs.enabled(store),
            onSwitch: (v) => _toggleRecentPhoto(store, v),
          ),
          _S(
            icon: Icons.event_repeat_rounded,
            color: const Color(0xFFE5484D),
            title: 'Ngày bắt đầu tháng',
            subtitle: 'Ví dụ: ngày nhận lương',
            value: 'Ngày ${settings.monthStartDay}',
            keywords: 'thang tai chinh luong ky',
            onTap: () async {
              final v = await pickFromList<int>(
                context,
                title: 'Tháng tài chính bắt đầu từ',
                selected: settings.monthStartDay,
                items: [for (var i = 1; i <= 28; i++) (i, 'Ngày $i hằng tháng', null)],
              );
              if (v != null) update({'financeMonthStartDay': v});
            },
          ),
        ],
      ),
      (
        'Lịch trình & thông báo',
        [
          _S(
            icon: Icons.schedule_rounded,
            color: const Color(0xFF0090FF),
            title: 'Thời gian & nhắc nhở',
            subtitle: 'Mốc nhắc, khung giờ, ngày đầu tuần, màu lịch',
            keywords: 'gio nhac nho tuan lich vien mau',
            onTap: () => context.push('/settings/time'),
          ),
          _S(
            icon: Icons.celebration_rounded,
            color: const Color(0xFFC2410C),
            title: 'Ngày nghỉ lễ',
            subtitle: 'Ngày lễ Việt Nam, ngày nghỉ riêng trên lịch',
            keywords: 'ngay le nghi le tet quoc khanh nghi bu holiday am lich',
            onTap: () => context.push('/settings/holidays'),
          ),
          _S(
            icon: Icons.label_rounded,
            color: const Color(0xFF12A594),
            title: 'Danh mục lịch trình',
            subtitle: 'Loại lịch trình & mẫu hoạt động',
            keywords: 'danh muc mau hoat dong',
            onTap: () => context.push('/categories', extra: {'type': 3}),
          ),
          _S(
            icon: Icons.notifications_active_rounded,
            color: const Color(0xFFFFB224),
            title: 'Âm thanh thông báo',
            subtitle: 'Âm từng loại, rung, giờ yên lặng',
            keywords: 'thong bao am thanh rung',
            onTap: () => context.push('/settings/notifications'),
          ),
        ],
      ),
      (
        'Trải nghiệm',
        [
          _S(
            icon: Icons.animation_rounded,
            color: const Color(0xFF8E4EC6),
            title: 'Giảm chuyển động',
            subtitle: Motion.system
                ? 'Máy đang bật Giảm chuyển động — app tự giảm theo'
                : 'Bỏ hiệu ứng trượt, đếm số, xuất hiện lần lượt; chuyển màn nhanh gọn',
            keywords: 'hieu ung animation chuyen dong nhanh tre giat',
            switchValue: Motion.reducedIn(store),
            onSwitch: (v) => setState(() => Motion.setReduced(store, v)),
          ),
          _S(
            icon: Icons.vibration_rounded,
            color: const Color(0xFF0090FF),
            title: 'Rung phản hồi',
            subtitle: 'Rung nhẹ khi bấm, lưu, chọn',
            keywords: 'rung haptic phan hoi',
            switchValue: Motion.hapticsIn(store),
            onSwitch: (v) => setState(() => Motion.setHaptics(store, v)),
          ),
        ],
      ),
      (
        'Ứng dụng',
        [
          _S(
            icon: Icons.location_on_outlined,
            color: const Color(0xFF168C78),
            title: 'Tự động lấy vị trí giao dịch',
            subtitle: 'Chỉ lấy khi mở màn hình thêm giao dịch',
            keywords: 'vi tri giao dich gps',
            switchValue: store.meta('txAutoLocation') != 'off',
            onSwitch: (v) => setState(() => store.setMeta('txAutoLocation', v ? 'on' : 'off')),
          ),
          if (session.isLoggedIn)
            _S(
              icon: Icons.add_location_alt_outlined,
              color: const Color(0xFFF0605D),
              title: 'Tự lấy vị trí khi tạo bài',
              subtitle: 'Mặc định tắt · chỉ gợi ý tên khu vực khi mở màn tạo bài mới, bạn chọn mới thêm vào bài',
              keywords: 'vi tri bai viet dang bai gps dia diem',
              switchValue: PostLocationPrefs.autoSuggest(store, session.userId),
              onSwitch: (v) => setState(() => PostLocationPrefs.setAutoSuggest(store, session.userId, v)),
            ),
          _S(
            icon: Icons.palette_outlined,
            color: const Color(0xFF8E4EC6),
            title: 'Giao diện & phong cách',
            subtitle: 'Bảng màu, nền, kiểu thẻ cho toàn ứng dụng',
            keywords: 'phong cach nen hinh nen anh aurora midnight sunset nature minimal giao dien style',
            onTap: () => context.push('/settings/style'),
          ),
          _S(
            icon: Icons.home_outlined,
            color: const Color(0xFF168C78),
            title: 'Cấu hình trang chủ',
            subtitle: 'Bật tắt và sắp xếp các khối nội dung',
            keywords: 'home trang chu giao dien',
            onTap: () => context.push('/settings/home'),
          ),
          _S(
            icon: Icons.dashboard_customize_rounded,
            color: const Color(0xFF3E63DD),
            title: 'Tuỳ chỉnh menu',
            subtitle: 'Thanh điều hướng & lối tắt trang chủ',
            keywords: 'menu tab loi tat',
            onTap: () => context.push('/settings/menu'),
          ),
          _S(
            icon: Icons.cloud_sync_rounded,
            color: const Color(0xFF12A594),
            title: 'Đồng bộ & bộ nhớ đệm',
            keywords: 'dong bo sync offline',
            onTap: () => context.push('/settings/sync'),
          ),
          _S(
            icon: Icons.move_to_inbox_rounded,
            color: const Color(0xFFF76B15),
            title: 'Nhập từ Money Manager',
            subtitle: 'Giao dịch, tài khoản, danh mục & ảnh từ file .mmbackup',
            keywords: 'nhap import money manager mmbackup sao luu khoi phuc chuyen du lieu',
            onTap: () => context.push('/settings/import-mm'),
          ),
          _S(
            icon: Icons.dns_rounded,
            color: const Color(0xFF6F6E77),
            title: 'Địa chỉ máy chủ',
            value: host,
            keywords: 'server may chu',
            onTap: () => _serverUrl(context, ref),
          ),
        ],
      ),
      (
        'Quyền riêng tư',
        [
          if (session.isLoggedIn)
            _S(
              icon: Icons.block_rounded,
              color: const Color(0xFFE5484D),
              title: 'Người đã chặn',
              keywords: 'chan',
              onTap: () => context.push('/settings/blocked'),
            ),
          _S(
            icon: Icons.privacy_tip_rounded,
            color: const Color(0xFF30A46C),
            title: 'Chính sách quyền riêng tư',
            keywords: 'rieng tu privacy',
            onTap: () => context.push('/legal/privacy'),
          ),
          _S(
            icon: Icons.gavel_rounded,
            color: const Color(0xFF6F6E77),
            title: 'Điều khoản sử dụng',
            keywords: 'dieu khoan terms',
            onTap: () => context.push('/legal/terms'),
          ),
        ],
      ),
      if (session.isAdmin)
        (
          'Quản trị',
          [
            if (session.can(Perm.qtVaiTro) || session.can(Perm.qtNguoiDung))
              _S(
                icon: Icons.admin_panel_settings_rounded,
                color: const Color(0xFF3E63DD),
                title: 'Người dùng & phân quyền',
                subtitle: 'Tạo tài khoản, vai trò, quyền, khoá / mở khoá',
                keywords: 'quan tri admin nguoi dung vai tro phan quyen role',
                onTap: () => context.push('/admin'),
              ),
            if (session.can(Perm.qtGiaThiTruong))
              _S(
                icon: Icons.price_change_rounded,
                color: const Color(0xFFD6409F),
                title: 'Nhập giá vàng, xăng dầu',
                subtitle: 'Nhập bảng giá theo công bố chính thức cho tiện ích Thị trường',
                keywords: 'gia vang xang dau thi truong nhap gia sjc petrolimex quan tri',
                onTap: () => context.push('/admin/market'),
              ),
            if (session.can(Perm.qtBaoCao))
              _S(
                icon: Icons.flag_rounded,
                color: AppColors.warning,
                title: 'Báo cáo vi phạm',
                subtitle: 'Xử lý trong vòng 24 giờ',
                keywords: 'bao cao vi pham quan tri',
                onTap: () => context.push('/admin/reports'),
              ),
            if (session.can(Perm.qtNhatKy) || session.isAdmin)
              _S(
                icon: Icons.history_rounded,
                color: const Color(0xFF10B981),
                title: 'Nhật ký hệ thống & API',
                subtitle: 'Xem lịch sử gọi API, thời gian xử lý, lỗi và IP',
                keywords: 'nhat ky he thong log api audit system',
                onTap: () => context.push('/admin/logs'),
              ),
            if (session.can(Perm.qtNhatKy) || session.isAdmin)
              _S(
                icon: Icons.bug_report_rounded,
                color: const Color(0xFFDC2626),
                title: 'Log hệ thống (máy chủ)',
                subtitle: 'Đọc file log lỗi trên máy chủ: lỗi khởi động, tác vụ nền, CSDL',
                keywords: 'log he thong loi file server may chu error',
                onTap: () => context.push('/admin/system-logs'),
              ),
          ],
        ),
      if (session.isLoggedIn)
        (
          'Tài khoản',
          [
            _S(
              icon: Icons.password_rounded,
              color: const Color(0xFF0090FF),
              title: 'Đổi mật khẩu',
              subtitle: 'Các thiết bị khác sẽ bị đăng xuất',
              keywords: 'doi mat khau password',
              onTap: () => _changePassword(context, ref),
            ),
            _S(
              icon: Icons.logout_rounded,
              color: AppColors.expense,
              title: 'Đăng xuất',
              subtitle: 'Đẩy dữ liệu lên máy chủ rồi xoá khỏi máy này',
              keywords: 'dang xuat',
              onTap: () async {
                if (await confirm(
                  context,
                  'Đăng xuất?',
                  message: 'Thay đổi chưa đồng bộ sẽ được đẩy lên trước khi xoá dữ liệu trên máy.',
                  ok: 'Đăng xuất',
                  danger: true,
                )) {
                  final router = GoRouter.of(context);
                  await ref.read(sessionProvider).logout();
                  // Về thẳng trang Tổng quan (đóng các màn đang mở chồng lên)
                  router.go('/');
                  final ctx = router.routerDelegate.navigatorKey.currentContext;
                  if (ctx != null && ctx.mounted) showToast(ctx, 'Đã đăng xuất');
                }
              },
            ),
            _S(
              icon: Icons.delete_forever_rounded,
              color: AppColors.expense,
              title: 'Xoá tài khoản',
              subtitle: 'Xoá vĩnh viễn tài khoản và toàn bộ dữ liệu',
              keywords: 'xoa tai khoan delete',
              danger: true,
              onTap: () => context.push('/settings/delete-account'),
            ),
          ],
        ),
    ];

    final key = Fmt.fold(q.trim());
    final showLook = key.isEmpty || Fmt.fold('giao dien sang toi mau chu dao theme').contains(key);
    final visible = [
      for (final (title, items) in groups)
        if (items.where((s) => s.matches(key)).toList() case final list when list.isNotEmpty) (title, list),
    ];

    return Scaffold(
      appBar: AppBar(title: const Text('Cài đặt')),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(16, 4, 16, 32),
        children: [
          _ProfileCard(onEdit: () => _editProfile(context, ref)),
          const SizedBox(height: 12),
          const LiveSyncBanner(),
          const SizedBox(height: 4),
          // Tìm nhanh một cài đặt
          TextField(
            controller: search,
            onChanged: (v) => setState(() => q = v),
            decoration: InputDecoration(
              hintText: 'Tìm cài đặt',
              prefixIcon: const Icon(Icons.search_rounded, size: 20),
              suffixIcon: q.isEmpty
                  ? null
                  : IconButton(
                      tooltip: 'Xoá tìm kiếm',
                      icon: const Icon(Icons.close_rounded, size: 18),
                      onPressed: () => setState(() {
                        search.clear();
                        q = '';
                      }),
                    ),
              isDense: true,
              filled: true,
              contentPadding: const EdgeInsets.symmetric(vertical: 12),
              border: OutlineInputBorder(borderRadius: BorderRadius.circular(10), borderSide: BorderSide.none),
              enabledBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(10), borderSide: BorderSide.none),
            ),
          ),
          AnimatedSize(
            duration: const Duration(milliseconds: 280),
            curve: Curves.easeOutCubic,
            alignment: Alignment.topCenter,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                if (showLook) ...[
                  const _GroupTitle('Giao diện'),
                  AppCard(
                    padding: const EdgeInsets.all(12),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          children: [
                            for (final (i, (v, label)) in const [('system', 'Tự động'), ('light', 'Sáng'), ('dark', 'Tối')].indexed) ...[
                              if (i > 0) const SizedBox(width: 10),
                              Expanded(
                                child: _ThemeOption(mode: v, label: label, selected: settings.theme == v, accent: seed, onTap: () => update({'theme': v})),
                              ),
                            ],
                          ],
                        ),
                        const SizedBox(height: 14),
                        Text(
                          'Màu chủ đạo',
                          style: TextStyle(fontSize: 13, fontWeight: FontWeight.w600, color: scheme.onSurfaceVariant),
                        ),
                        // Màu nhấn: theo phong cách (preset) hoặc màu riêng — một nguồn với "Giao diện & phong cách"
                        if (styleAccentColor != null) ...[
                          const SizedBox(height: 8),
                          Wrap(
                            spacing: 8,
                            children: [
                              ChoiceChip(
                                avatar: CircleAvatar(backgroundColor: styleAccentColor, radius: 8),
                                label: const Text('Theo phong cách'),
                                selected: homeStyle.styleAccent,
                                onSelected: (_) => ref.read(homeStyleProvider.notifier).apply(homeStyle.copyWith(styleAccent: true)),
                              ),
                              ChoiceChip(
                                avatar: CircleAvatar(backgroundColor: seed, radius: 8),
                                label: const Text('Màu riêng'),
                                selected: !homeStyle.styleAccent,
                                onSelected: (_) => ref.read(homeStyleProvider.notifier).apply(homeStyle.copyWith(styleAccent: false)),
                              ),
                            ],
                          ),
                        ],
                        const SizedBox(height: 8),
                        ColorPickerRow(
                          value: seed,
                          onChanged: (c) {
                            update({'primaryColor': colorHex(c)});
                            // Chọn màu riêng khi đang theo phong cách → chuyển sang màu riêng (nếu không, màu chọn không có tác dụng)
                            if (styleAccentColor != null && homeStyle.styleAccent) {
                              ref.read(homeStyleProvider.notifier).apply(homeStyle.copyWith(styleAccent: false));
                            }
                          },
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(height: 10),
                  BannerLinkCard(onTap: () => context.push('/settings/banner')),
                ],
                for (final (title, items) in visible) ...[
                  _GroupTitle(title),
                  AppCard(
                    padding: const EdgeInsets.symmetric(vertical: 4),
                    child: Column(
                      children: [
                        for (final (i, s) in items.indexed) ...[
                          if (i > 0) Divider(height: 1, indent: 62, color: scheme.outlineVariant.withValues(alpha: 0.35)),
                          _SettingRow(s),
                        ],
                      ],
                    ),
                  ),
                ],
                if (!showLook && visible.isEmpty)
                  const Padding(
                    padding: EdgeInsets.only(top: 24),
                    child: EmptyState(icon: Icons.search_off_rounded, title: 'Không tìm thấy cài đặt'),
                  ),
              ],
            ),
          ),
          const SizedBox(height: 24),
          Center(
            child: Column(
              children: [
                Text(
                  AppConfig.appName,
                  style: TextStyle(fontWeight: FontWeight.w800, color: scheme.onSurfaceVariant),
                ),
                Text('Lưu trên máy · đồng bộ khi có mạng', style: TextStyle(fontSize: 12, color: scheme.onSurfaceVariant)),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Future<void> _changePassword(BuildContext context, WidgetRef ref) async {
    final current = TextEditingController(), next = TextEditingController(), again = TextEditingController();
    var hideCurrent = true, hideNext = true, hideAgain = true;
    String? error;

    final ok = await showModalBottomSheet<bool>(
      sheetAnimationStyle: kSheetAnim,
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, set) {
          final scheme = Theme.of(ctx).colorScheme;
          return FormSheetBody(
            padding: const EdgeInsets.only(left: 20, right: 20, top: 8, bottom: 24),
            action: FilledButton(
              style: FilledButton.styleFrom(
                minimumSize: const Size.fromHeight(52),
                shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
              ),
              onPressed: () {
                if (current.text.isEmpty) {
                  return set(() => error = 'Vui lòng nhập mật khẩu hiện tại');
                }
                if (next.text.length < 6) {
                  return set(() => error = 'Mật khẩu mới tối thiểu 6 ký tự');
                }
                if (next.text != again.text) {
                  return set(() => error = 'Mật khẩu nhập lại không khớp');
                }
                Navigator.pop(ctx, true);
              },
              child: const Text('Xác nhận đổi mật khẩu', style: TextStyle(fontWeight: FontWeight.w700, fontSize: 16)),
            ),
            children: [
              Row(
                children: [
                  Container(
                    padding: const EdgeInsets.all(10),
                    decoration: BoxDecoration(color: scheme.primary.withValues(alpha: 0.12), shape: BoxShape.circle),
                    child: Icon(Icons.lock_reset_rounded, color: scheme.primary, size: 24),
                  ),
                  const SizedBox(width: 14),
                  const Expanded(
                    child: Text('Đổi mật khẩu', style: TextStyle(fontSize: 20, fontWeight: FontWeight.w800)),
                  ),
                  IconButton(tooltip: 'Đóng', onPressed: () => Navigator.pop(ctx, false), icon: const Icon(Icons.close_rounded)),
                ],
              ),
              const SizedBox(height: 20),
              TextField(
                controller: current,
                obscureText: hideCurrent,
                decoration: InputDecoration(
                  labelText: 'Mật khẩu hiện tại',
                  prefixIcon: const Icon(Icons.lock_outline_rounded),
                  suffixIcon: IconButton(
                    tooltip: 'Hiện / ẩn mật khẩu',
                    icon: Icon(hideCurrent ? Icons.visibility_off_rounded : Icons.visibility_rounded),
                    onPressed: () => set(() => hideCurrent = !hideCurrent),
                  ),
                ),
              ),
              const SizedBox(height: 14),
              TextField(
                controller: next,
                obscureText: hideNext,
                decoration: InputDecoration(
                  labelText: 'Mật khẩu mới (tối thiểu 6 ký tự)',
                  prefixIcon: const Icon(Icons.key_rounded),
                  suffixIcon: IconButton(
                    tooltip: 'Hiện / ẩn mật khẩu',
                    icon: Icon(hideNext ? Icons.visibility_off_rounded : Icons.visibility_rounded),
                    onPressed: () => set(() => hideNext = !hideNext),
                  ),
                ),
              ),
              const SizedBox(height: 14),
              TextField(
                controller: again,
                obscureText: hideAgain,
                decoration: InputDecoration(
                  labelText: 'Nhập lại mật khẩu mới',
                  errorText: error,
                  prefixIcon: const Icon(Icons.check_circle_outline_rounded),
                  suffixIcon: IconButton(
                    tooltip: 'Hiện / ẩn mật khẩu',
                    icon: Icon(hideAgain ? Icons.visibility_off_rounded : Icons.visibility_rounded),
                    onPressed: () => set(() => hideAgain = !hideAgain),
                  ),
                ),
              ),
            ],
          );
        },
      ),
    );
    if (ok == true) {
      final api = ref.read(apiProvider);
      try {
        await api.post('/me/password', {'currentPassword': current.text, 'newPassword': next.text, 'refreshToken': api.refreshToken});
        if (context.mounted) showToast(context, 'Đã đổi mật khẩu');
      } on ApiException catch (e) {
        if (context.mounted) showToast(context, e.message, error: true);
      }
    }
    for (final c in [current, next, again]) {
      c.dispose();
    }
  }

  Future<void> _serverUrl(BuildContext context, WidgetRef ref) async {
    final api = ref.read(apiProvider);
    final c = TextEditingController(text: api.baseUrl);
    final ok = await showModalBottomSheet<bool>(
      sheetAnimationStyle: kSheetAnim,
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      builder: (ctx) => FormSheetBody(
        padding: const EdgeInsets.only(left: 20, right: 20, top: 8, bottom: 24),
        action: Row(
          children: [
            Expanded(
              child: OutlinedButton(
                style: OutlinedButton.styleFrom(minimumSize: const Size.fromHeight(50)),
                onPressed: () {
                  c.text = '';
                  Navigator.pop(ctx, true);
                },
                child: const Text('Mặc định'),
              ),
            ),
            const SizedBox(width: 12),
            Expanded(
              flex: 2,
              child: FilledButton(
                style: FilledButton.styleFrom(minimumSize: const Size.fromHeight(50)),
                onPressed: () => Navigator.pop(ctx, true),
                child: const Text('Lưu kết nối'),
              ),
            ),
          ],
        ),
        children: [
          Row(
            children: [
              Container(
                padding: const EdgeInsets.all(10),
                decoration: BoxDecoration(color: Theme.of(ctx).colorScheme.primary.withValues(alpha: 0.12), shape: BoxShape.circle),
                child: Icon(Icons.dns_rounded, color: Theme.of(ctx).colorScheme.primary, size: 24),
              ),
              const SizedBox(width: 14),
              const Expanded(
                child: Text('Địa chỉ máy chủ', style: TextStyle(fontSize: 20, fontWeight: FontWeight.w800)),
              ),
              IconButton(tooltip: 'Đóng', onPressed: () => Navigator.pop(ctx, false), icon: const Icon(Icons.close_rounded)),
            ],
          ),
          const SizedBox(height: 20),
          TextField(
            controller: c,
            keyboardType: TextInputType.url,
            decoration: const InputDecoration(
              labelText: 'URL API Máy chủ',
              hintText: AppConfig.prodApiUrl,
              helperText: 'Để trống = dùng máy chủ mặc định',
              prefixIcon: Icon(Icons.link_rounded),
            ),
          ),
        ],
      ),
    );
    if (ok == true) {
      if (c.text.trim().isEmpty) {
        ref.read(storeProvider).setMeta('apiUrl', null); // về địa chỉ mặc định của bản build
      } else {
        api.baseUrl = c.text.trim();
      }
      final alive = await api.ping();
      if (context.mounted) showToast(context, alive ? 'Kết nối máy chủ thành công' : 'Không kết nối được máy chủ', error: !alive);
    }
  }

  Future<void> _editProfile(BuildContext context, WidgetRef ref) async {
    final session = ref.read(sessionProvider);
    final user = session.user ?? {};
    final name = TextEditingController(text: user['displayName'] as String?);
    final bio = TextEditingController(text: user['bio'] as String?);

    final ok = await showModalBottomSheet<bool>(
      sheetAnimationStyle: kSheetAnim,
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, set) {
          final scheme = Theme.of(ctx).colorScheme;
          return FormSheetBody(
            padding: const EdgeInsets.only(left: 20, right: 20, top: 8, bottom: 24),
            action: FilledButton(
              style: FilledButton.styleFrom(
                minimumSize: const Size.fromHeight(52),
                shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
              ),
              onPressed: () => Navigator.pop(ctx, true),
              child: const Text('Lưu thay đổi', style: TextStyle(fontWeight: FontWeight.w700, fontSize: 16)),
            ),
            children: [
              Row(
                children: [
                  Container(
                    padding: const EdgeInsets.all(10),
                    decoration: BoxDecoration(color: scheme.primary.withValues(alpha: 0.12), shape: BoxShape.circle),
                    child: Icon(Icons.person_rounded, color: scheme.primary, size: 24),
                  ),
                  const SizedBox(width: 14),
                  const Expanded(
                    child: Text('Hồ sơ cá nhân', style: TextStyle(fontSize: 20, fontWeight: FontWeight.w800)),
                  ),
                  IconButton(tooltip: 'Đóng', onPressed: () => Navigator.pop(ctx, false), icon: const Icon(Icons.close_rounded)),
                ],
              ),
              const SizedBox(height: 20),
              // Avatar đổi ảnh
              Center(
                child: Stack(
                  children: [
                    Container(
                      padding: const EdgeInsets.all(3),
                      decoration: BoxDecoration(
                        shape: BoxShape.circle,
                        border: Border.all(color: scheme.primary.withValues(alpha: 0.3), width: 2),
                      ),
                      child: UserAvatar(session.user ?? user, radius: 40),
                    ),
                    Positioned(
                      right: 0,
                      bottom: 0,
                      child: GestureDetector(
                        onTap: () async {
                          await editAvatar(ctx, ref);
                          if (ctx.mounted) set(() {});
                        },
                        child: Container(
                          padding: const EdgeInsets.all(8),
                          decoration: BoxDecoration(
                            color: scheme.primary,
                            shape: BoxShape.circle,
                            boxShadow: [BoxShadow(color: Colors.black.withValues(alpha: 0.2), blurRadius: 6, offset: const Offset(0, 2))],
                          ),
                          child: const Icon(Icons.camera_alt_rounded, size: 18, color: Colors.white),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 20),
              TextField(
                controller: name,
                decoration: const InputDecoration(labelText: 'Tên hiển thị', prefixIcon: Icon(Icons.badge_outlined)),
              ),
              const SizedBox(height: 14),
              TextField(
                controller: bio,
                maxLines: 3,
                minLines: 1,
                decoration: const InputDecoration(labelText: 'Giới thiệu bản thân', prefixIcon: Icon(Icons.edit_note_rounded)),
              ),
              const SizedBox(height: 14),
              AppCard(
                padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
                child: Row(
                  children: [
                    const Icon(Icons.alternate_email_rounded, size: 20),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Text('${user['username']} · ${user['email']}', style: TextStyle(fontSize: 13, color: scheme.onSurfaceVariant)),
                    ),
                    Icon(Icons.verified_user_rounded, size: 18, color: scheme.primary),
                  ],
                ),
              ),
            ],
          );
        },
      ),
    );

    if (ok != true) return;
    try {
      final u = await ref.read(apiProvider).put<Map<String, dynamic>>('/me', {
        'displayName': name.text.trim().isEmpty ? user['displayName'] : name.text.trim(),
        'bio': bio.text.trim(),
        'avatarFileId': session.user?['avatarFileId'],
        'birthday': session.user?['birthday'],
      });
      session.updateUser(u);
      if (context.mounted) showToast(context, 'Đã cập nhật hồ sơ');
    } on ApiException catch (e) {
      if (context.mounted) showToast(context, e.message, error: true);
    }
  }
}

/// Thẻ hồ sơ đầu trang: đã đăng nhập → tên, tài khoản, nút sửa; chưa → lời mời đăng nhập.
class _ProfileCard extends ConsumerWidget {
  const _ProfileCard({required this.onEdit});
  final VoidCallback onEdit;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final session = ref.watch(sessionProvider);
    // Màu banner toàn ứng dụng (một nguồn); chữ sáng / tối theo tương phản
    final t = bannerTokensOf(ref, context);
    final hero = t.fill;
    final gradient = t.gradient;
    if (!session.isLoggedIn) {
      return AppCard(
        gradient: gradient,
        padding: const EdgeInsets.all(16),
        child: Column(
          children: [
            Row(
              children: [
                Container(
                  width: 48,
                  height: 48,
                  decoration: BoxDecoration(color: t.insetSurface, borderRadius: BorderRadius.circular(10)),
                  child: Icon(Icons.cloud_off_rounded, color: t.foreground),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        'Đang dùng offline',
                        style: TextStyle(color: t.foreground, fontSize: 16, fontWeight: FontWeight.w800),
                      ),
                      Text('Đăng nhập để sao lưu, đồng bộ nhiều máy và kết nối bạn bè', style: TextStyle(color: t.mutedForeground, fontSize: 12)),
                    ],
                  ),
                ),
              ],
            ),
            const SizedBox(height: 12),
            Row(
              children: [
                Expanded(
                  child: OutlinedButton(
                    style: OutlinedButton.styleFrom(
                      foregroundColor: t.foreground,
                      side: BorderSide(color: t.mutedForeground),
                      minimumSize: const Size(64, 42),
                    ),
                    onPressed: () => context.push('/register'),
                    child: const Text('Tạo tài khoản', style: TextStyle(fontWeight: FontWeight.w700)),
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: FilledButton(
                    style: FilledButton.styleFrom(backgroundColor: t.foreground, foregroundColor: hero, minimumSize: const Size(64, 42)),
                    onPressed: () => context.push('/login'),
                    child: const Text('Đăng nhập', style: TextStyle(fontWeight: FontWeight.w800)),
                  ),
                ),
              ],
            ),
          ],
        ),
      );
    }
    final u = session.user ?? {};
    return AppCard(
      gradient: gradient,
      padding: const EdgeInsets.all(16),
      onTap: onEdit,
      child: Row(
        children: [
          Container(
            padding: const EdgeInsets.all(2),
            decoration: BoxDecoration(color: t.foreground, shape: BoxShape.circle),
            child: UserAvatar(u, radius: 26),
          ),
          const SizedBox(width: 14),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  u['displayName'] as String? ?? '',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(color: t.foreground, fontSize: 18, fontWeight: FontWeight.w800),
                ),
                Text(
                  '@${u['username']} · ${u['email']}',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(color: t.mutedForeground, fontSize: 12),
                ),
                if (session.roles.isNotEmpty) ...[
                  const SizedBox(height: 6),
                  Wrap(
                    spacing: 6,
                    children: [
                      for (final r in session.roles)
                        Container(
                          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
                          decoration: BoxDecoration(color: t.insetSurface, borderRadius: BorderRadius.circular(6)),
                          child: Text(
                            r,
                            style: TextStyle(color: t.foreground, fontSize: 11, fontWeight: FontWeight.w700),
                          ),
                        ),
                    ],
                  ),
                ],
              ],
            ),
          ),
          Container(
            width: 36,
            height: 36,
            decoration: BoxDecoration(color: t.insetSurface, borderRadius: BorderRadius.circular(10)),
            child: Icon(Icons.edit_rounded, color: t.foreground, size: 18),
          ),
        ],
      ),
    );
  }
}

class _GroupTitle extends StatelessWidget {
  const _GroupTitle(this.title);
  final String title;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.fromLTRB(6, 20, 6, 8),
    child: Text(
      title.toUpperCase(),
      style: TextStyle(fontSize: 12, fontWeight: FontWeight.w800, letterSpacing: 0.8, color: Theme.of(context).colorScheme.onSurfaceVariant),
    ),
  );
}

/// Dòng cài đặt: ô icon màu · tiêu đề (+ mô tả) · giá trị / công tắc / mũi tên.
class _SettingRow extends StatelessWidget {
  const _SettingRow(this.s);
  final _S s;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final isSwitch = s.switchValue != null;
    final row = Padding(
      padding: const EdgeInsets.fromLTRB(12, 10, 10, 10),
      child: Row(
        children: [
          Container(
            width: 36,
            height: 36,
            decoration: BoxDecoration(
              gradient: LinearGradient(
                colors: [Color.lerp(s.color, Colors.white, 0.1)!, Color.lerp(s.color, Colors.black, 0.15)!],
                begin: Alignment.topLeft,
                end: Alignment.bottomRight,
              ),
              borderRadius: BorderRadius.circular(9),
            ),
            child: Icon(s.icon, size: 19, color: Colors.white),
          ),
          const SizedBox(width: 14),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  s.title,
                  style: TextStyle(fontSize: 15, fontWeight: s.danger ? FontWeight.w800 : FontWeight.w600, color: s.danger ? AppColors.expense : null),
                ),
                if (s.subtitle != null)
                  Text(
                    s.subtitle!,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(fontSize: 12, color: scheme.onSurfaceVariant),
                  ),
              ],
            ),
          ),
          if (s.value != null) ...[
            const SizedBox(width: 8),
            ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 130),
              child: AnimatedSwitcher(
                duration: const Duration(milliseconds: 250),
                transitionBuilder: (c, a) => FadeTransition(opacity: a, child: c),
                child: Text(
                  s.value!,
                  key: ValueKey(s.value),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(fontSize: 13, fontWeight: FontWeight.w700, color: scheme.primary),
                ),
              ),
            ),
          ],
          if (isSwitch)
            Switch(value: s.switchValue!, onChanged: s.onSwitch)
          else
            Icon(Icons.chevron_right_rounded, color: scheme.onSurfaceVariant.withValues(alpha: 0.7)),
        ],
      ),
    );
    if (isSwitch) {
      return GestureDetector(behavior: HitTestBehavior.opaque, onTap: () => s.onSwitch?.call(!s.switchValue!), child: row);
    }
    return Pressable(scale: 0.98, onTap: s.onTap, child: row);
  }
}

/// Thẻ chọn giao diện có hình xem trước (sáng / tối / tự động).
class _ThemeOption extends StatelessWidget {
  const _ThemeOption({required this.mode, required this.label, required this.selected, required this.accent, required this.onTap});
  final String mode;
  final String label;
  final bool selected;
  final Color accent;
  final VoidCallback onTap;

  Widget _mock(bool dark) {
    final bg = dark ? const Color(0xFF15181C) : const Color(0xFFF4F5F7);
    final card = dark ? const Color(0xFF262A30) : Colors.white;
    final line = dark ? const Color(0xFF3A3F46) : const Color(0xFFDDE0E4);
    return Container(
      color: bg,
      padding: const EdgeInsets.all(6),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Container(
            height: 14,
            decoration: BoxDecoration(color: accent, borderRadius: BorderRadius.circular(3)),
          ),
          const SizedBox(height: 4),
          Container(
            height: 18,
            decoration: BoxDecoration(color: card, borderRadius: BorderRadius.circular(3)),
            padding: const EdgeInsets.all(4),
            child: Container(color: line),
          ),
          const SizedBox(height: 4),
          Row(
            children: [
              Expanded(
                child: Container(
                  height: 8,
                  decoration: BoxDecoration(color: line, borderRadius: BorderRadius.circular(2)),
                ),
              ),
              const SizedBox(width: 4),
              Container(
                width: 8,
                height: 8,
                decoration: BoxDecoration(color: accent, shape: BoxShape.circle),
              ),
            ],
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final preview = switch (mode) {
      'light' => _mock(false),
      'dark' => _mock(true),
      _ => Row(
        children: [
          Expanded(child: ClipRect(child: _mock(false))),
          Expanded(child: ClipRect(child: _mock(true))),
        ],
      ),
    };
    return Pressable(
      scale: 0.95,
      onTap: () {
        Haptic.selectionClick();
        onTap();
      },
      child: Column(
        children: [
          AnimatedContainer(
            duration: const Duration(milliseconds: 250),
            curve: Curves.easeOutCubic,
            height: 72,
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(10),
              border: Border.all(color: selected ? scheme.primary : scheme.outlineVariant.withValues(alpha: 0.5), width: selected ? 2.5 : 1),
              boxShadow: selected ? [BoxShadow(color: scheme.primary.withValues(alpha: 0.3), blurRadius: 10, offset: const Offset(0, 3))] : null,
            ),
            child: ClipRRect(
              borderRadius: BorderRadius.circular(8),
              child: Stack(
                fit: StackFit.expand,
                children: [
                  preview,
                  Positioned(
                    right: 4,
                    bottom: 4,
                    child: AnimatedScale(
                      scale: selected ? 1 : 0,
                      duration: const Duration(milliseconds: 250),
                      curve: Curves.easeOutBack,
                      child: Container(
                        width: 18,
                        height: 18,
                        decoration: BoxDecoration(color: scheme.primary, shape: BoxShape.circle),
                        child: Icon(Icons.check_rounded, size: 13, color: scheme.onPrimary),
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
          const SizedBox(height: 6),
          Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Icon(
                switch (mode) {
                  'light' => Icons.light_mode_rounded,
                  'dark' => Icons.dark_mode_rounded,
                  _ => Icons.brightness_auto_rounded,
                },
                size: 14,
                color: selected ? scheme.primary : scheme.onSurfaceVariant,
              ),
              const SizedBox(width: 4),
              Flexible(
                child: Text(
                  label,
                  textAlign: TextAlign.center,
                  style: TextStyle(fontSize: 13, fontWeight: selected ? FontWeight.w800 : FontWeight.w600, color: selected ? scheme.primary : null),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

/// Đăng nhập / đăng ký.
class AuthPage extends ConsumerStatefulWidget {
  const AuthPage({super.key, this.startWithRegister = false});

  /// Mở thẳng vào form đăng ký (nút "Tạo tài khoản").
  final bool startWithRegister;

  @override
  ConsumerState<AuthPage> createState() => _AuthPageState();
}

class _AuthPageState extends ConsumerState<AuthPage> {
  late bool register = widget.startWithRegister;
  bool busy = false;
  bool hide = true;
  bool agree = false;
  final login = TextEditingController();
  final email = TextEditingController();
  final username = TextEditingController();
  final name = TextEditingController();
  final password = TextEditingController();

  Future<void> _submit() async {
    setState(() => busy = true);
    // Lấy trước khi chờ: trong lúc đăng nhập, theme / khung trang có thể đổi theo tài khoản mới.
    final router = GoRouter.of(context);
    try {
      final s = ref.read(sessionProvider);
      if (register) {
        await s.register(email.text.trim(), username.text.trim(), password.text, name.text.trim(), acceptTerms: agree);
      } else {
        await s.login(login.text.trim(), password.text);
      }
      // Đăng nhập thành công thì luôn về trang chủ, kể cả khi màn này đã được dựng lại
      final ctx = mounted ? context : router.routerDelegate.navigatorKey.currentContext;
      if (ctx != null && ctx.mounted) showToast(ctx, 'Xin chào ${s.user?['displayName']} 👋');
      router.go('/');
    } on ApiException catch (e) {
      if (mounted) showToast(context, e.message, error: true);
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Scaffold(
      appBar: AppBar(),
      body: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 420),
          child: ListView(
            shrinkWrap: true,
            padding: const EdgeInsets.all(24),
            children: [
              Icon(Icons.account_balance_wallet_rounded, size: 64, color: scheme.primary).fx().scale(duration: 500.ms, curve: Curves.easeOutBack),
              const SizedBox(height: 12),
              Text(
                AppConfig.appName,
                textAlign: TextAlign.center,
                style: const TextStyle(fontSize: 28, fontWeight: FontWeight.w800),
              ),
              Text(register ? 'Tạo tài khoản mới' : 'Đăng nhập để đồng bộ dữ liệu', textAlign: TextAlign.center),
              const SizedBox(height: 24),
              AnimatedSize(
                duration: const Duration(milliseconds: 300),
                curve: Curves.easeOutCubic,
                child: Column(
                  children: [
                    if (register) ...[
                      TextField(
                        controller: name,
                        decoration: const InputDecoration(labelText: 'Tên hiển thị', prefixIcon: Icon(Icons.badge_rounded)),
                      ),
                      const SizedBox(height: 12),
                      TextField(
                        controller: email,
                        keyboardType: TextInputType.emailAddress,
                        decoration: const InputDecoration(labelText: 'Email', prefixIcon: Icon(Icons.email_rounded)),
                      ),
                      const SizedBox(height: 12),
                      TextField(
                        controller: username,
                        decoration: const InputDecoration(
                          labelText: 'Tên đăng nhập',
                          helperText: 'Chữ thường, số, dấu _ hoặc .',
                          prefixIcon: Icon(Icons.alternate_email_rounded),
                        ),
                      ),
                    ] else
                      TextField(
                        controller: login,
                        decoration: const InputDecoration(labelText: 'Email hoặc tên đăng nhập', prefixIcon: Icon(Icons.person_rounded)),
                      ),
                  ],
                ),
              ),
              const SizedBox(height: 12),
              TextField(
                controller: password,
                obscureText: hide,
                onSubmitted: (_) => _submit(),
                decoration: InputDecoration(
                  labelText: 'Mật khẩu',
                  prefixIcon: const Icon(Icons.lock_rounded),
                  suffixIcon: IconButton(
                    tooltip: 'Hiện / ẩn mật khẩu',
                    onPressed: () => setState(() => hide = !hide),
                    icon: Icon(hide ? Icons.visibility_rounded : Icons.visibility_off_rounded),
                  ),
                ),
              ),
              // Bắt buộc đồng ý điều khoản khi đăng ký (App Store 1.2: không dung thứ nội dung phản cảm)
              AnimatedSize(
                duration: const Duration(milliseconds: 250),
                curve: Curves.easeOutCubic,
                child: !register
                    ? const SizedBox(width: double.infinity)
                    : Padding(
                        padding: const EdgeInsets.only(top: 12),
                        child: Row(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Checkbox(value: agree, onChanged: (v) => setState(() => agree = v ?? false)),
                            Expanded(
                              child: Padding(
                                padding: const EdgeInsets.only(top: 12),
                                child: Wrap(
                                  children: [
                                    const Text('Tôi đồng ý '),
                                    GestureDetector(
                                      onTap: () => context.push('/legal/terms'),
                                      child: Text(
                                        'Điều khoản sử dụng',
                                        style: TextStyle(color: Theme.of(context).colorScheme.primary, fontWeight: FontWeight.w700),
                                      ),
                                    ),
                                    const Text(' và '),
                                    GestureDetector(
                                      onTap: () => context.push('/legal/privacy'),
                                      child: Text(
                                        'Chính sách quyền riêng tư',
                                        style: TextStyle(color: Theme.of(context).colorScheme.primary, fontWeight: FontWeight.w700),
                                      ),
                                    ),
                                    const Text('. Không đăng nội dung phản cảm hay lạm dụng người khác.'),
                                  ],
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
              ),
              const SizedBox(height: 20),
              FilledButton(
                onPressed: busy || (register && !agree) ? null : _submit,
                child: busy
                    ? const SizedBox(width: 22, height: 22, child: CircularProgressIndicator(strokeWidth: 2.5))
                    : Text(register ? 'Đăng ký' : 'Đăng nhập'),
              ),
              TextButton(
                onPressed: () => setState(() => register = !register),
                child: Text(register ? 'Đã có tài khoản? Đăng nhập' : 'Chưa có tài khoản? Đăng ký'),
              ),
              const SizedBox(height: 8),
              Text(
                'Máy chủ: ${ref.read(apiProvider).baseUrl}',
                textAlign: TextAlign.center,
                style: TextStyle(fontSize: 12, color: scheme.onSurfaceVariant),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Tuỳ chỉnh menu: tab dưới cùng (tối đa 4) và tiện ích trang chủ, kéo thả để sắp xếp.
class MenuConfigPage extends ConsumerStatefulWidget {
  const MenuConfigPage({super.key});

  @override
  ConsumerState<MenuConfigPage> createState() => _MenuConfigPageState();
}

class _MenuConfigPageState extends ConsumerState<MenuConfigPage> {
  late MenuLayout layout = MenuLayout.of(ref.read(storeProvider));
  late List<String> tabs = [...layout.tabs];
  late List<String> shortcuts = [...layout.shortcuts];

  @override
  Widget build(BuildContext context) {
    final session = ref.watch(sessionProvider);
    final available = features.where((f) => f.visible(session)).toList();
    return Scaffold(
      appBar: AppBar(
        title: const Text('Tuỳ chỉnh menu'),
        actions: [
          TextButton(
            onPressed: () {
              MenuLayout(tabs, shortcuts).save(ref.read(storeProvider));
              showToast(context, 'Đã lưu menu');
              Navigator.of(context).maybePop();
            },
            child: const Text('Lưu'),
          ),
        ],
      ),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          const SectionTitle('Thanh điều hướng (tối đa 4 + Menu)'),
          ReorderableListView(
            shrinkWrap: true,
            buildDefaultDragHandles: false,
            proxyDecorator: liftOnDrag,
            physics: const NeverScrollableScrollPhysics(),
            onReorder: (o, n) => setState(() {
              final x = tabs.removeAt(o);
              tabs.insert(n > o ? n - 1 : n, x);
            }),
            children: [
              for (final (i, id) in tabs.indexed)
                ListTile(
                  key: ValueKey('tab-$id'),
                  leading: Icon(featureById(id)?.icon),
                  title: Text(featureById(id)?.title ?? id),
                  trailing: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      IconButton(tooltip: 'Xoá', onPressed: () => setState(() => tabs.remove(id)), icon: const Icon(Icons.remove_circle_outline_rounded)),
                      DragHandle(index: i),
                    ],
                  ),
                ),
            ],
          ),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              for (final f in available.where((f) => !tabs.contains(f.id) && f.id != 'settings'))
                ActionChip(avatar: Icon(f.icon, size: 18), label: Text(f.title), onPressed: tabs.length >= 4 ? null : () => setState(() => tabs.add(f.id))),
            ],
          ),
          SectionTitle(
            'Tiện ích trang chủ',
            trailing: TextButton(
              onPressed: () => setState(() => shortcuts.addAll(available.where((f) => f.id != 'home' && !shortcuts.contains(f.id)).map((f) => f.id))),
              child: const Text('Thêm tất cả'),
            ),
          ),
          AnimatedSize(
            duration: const Duration(milliseconds: 250),
            curve: Curves.easeOutCubic,
            child: shortcuts.isEmpty
                ? Padding(
                    padding: const EdgeInsets.fromLTRB(4, 0, 4, 10),
                    child: Text(
                      'Chưa ghim tiện ích nào — trang chủ sẽ tự hiện các chức năng chưa có trên thanh điều hướng. Mọi chức năng luôn mở được qua ô "Tất cả".',
                      style: TextStyle(color: Theme.of(context).colorScheme.onSurfaceVariant, fontSize: 13),
                    ),
                  )
                : const SizedBox(width: double.infinity),
          ),
          ReorderableListView(
            shrinkWrap: true,
            buildDefaultDragHandles: false,
            proxyDecorator: liftOnDrag,
            physics: const NeverScrollableScrollPhysics(),
            onReorder: (o, n) => setState(() {
              final x = shortcuts.removeAt(o);
              shortcuts.insert(n > o ? n - 1 : n, x);
            }),
            children: [
              for (final (i, id) in shortcuts.indexed)
                ListTile(
                  key: ValueKey('sc-$id'),
                  leading: Icon(featureById(id)?.icon),
                  title: Text(featureById(id)?.title ?? id),
                  trailing: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      IconButton(tooltip: 'Xoá', onPressed: () => setState(() => shortcuts.remove(id)), icon: const Icon(Icons.remove_circle_outline_rounded)),
                      DragHandle(index: i),
                    ],
                  ),
                ),
            ],
          ),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              for (final f in available.where((f) => !shortcuts.contains(f.id) && f.id != 'home'))
                ActionChip(avatar: Icon(f.icon, size: 18), label: Text(f.title), onPressed: () => setState(() => shortcuts.add(f.id))),
            ],
          ),
          const SizedBox(height: 12),
          TextButton(
            onPressed: () => setState(() {
              tabs = [...MenuLayout.defaultTabs];
              shortcuts = [...MenuLayout.defaultShortcuts];
            }),
            child: const Text('Khôi phục mặc định'),
          ),
        ],
      ),
    );
  }
}

/// Trạng thái đồng bộ, hàng đợi offline, dọn bộ nhớ đệm.
class SyncStatusPage extends ConsumerWidget {
  const SyncStatusPage({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final sync = ref.watch(syncProvider);
    final store = ref.watch(storeProvider);
    final rt = ref.watch(realtimeProvider);
    final scheme = Theme.of(context).colorScheme;
    final dirty = store.dirtyRecords();
    final uploads = store.pendingUploads();
    final outbox = store.outbox();

    final (statusColor, statusIcon, statusTitle, statusSub) = switch (sync.state) {
      SyncState.syncing => (scheme.primary, Icons.sync_rounded, 'Đang đồng bộ...', 'Đang trao đổi dữ liệu với máy chủ'),
      SyncState.error => (AppColors.expense, Icons.cloud_off_rounded, 'Đồng bộ gặp lỗi', sync.lastError ?? 'Chưa kết nối được máy chủ'),
      _ => (
        AppColors.income,
        Icons.cloud_done_rounded,
        dirty.isEmpty && uploads.isEmpty && outbox.isEmpty ? 'Đã đồng bộ' : 'Có thay đổi chờ đồng bộ',
        sync.lastSyncedAt == null ? 'Chưa đồng bộ lần nào' : 'Lần cuối lúc ${Fmt.time(sync.lastSyncedAt!)}',
      ),
    };

    Future<void> clearCache() async {
      final confirm = await showDialog<bool>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: const Text('Dọn sạch bộ nhớ đệm ảnh?'),
          content: const Text(
            'Toàn bộ ảnh lưu tạm trong phiên này sẽ được dọn sạch để giải phóng dung lượng. '
            'Khi đăng xuất, hệ thống cũng tự động dọn sạch hoàn toàn các ảnh này. '
            'Dữ liệu thu chi không bị ảnh hưởng.',
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Huỷ')),
            FilledButton(
              style: FilledButton.styleFrom(backgroundColor: Theme.of(context).colorScheme.error),
              onPressed: () => Navigator.pop(ctx, true),
              child: const Text('Dọn sạch'),
            ),
          ],
        ),
      );
      if (confirm == true) {
        await store.clearDownloadedFiles();
        if (context.mounted) {
          ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Đã dọn sạch ảnh trên máy, giải phóng dung lượng')));
        }
      }
    }

    Widget statTile(IconData icon, Color color, String label, int count, {Widget? trailing}) => AppCard(
      padding: const EdgeInsets.all(14),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Container(
                width: 34,
                height: 34,
                decoration: BoxDecoration(color: color.withValues(alpha: 0.14), borderRadius: BorderRadius.circular(10)),
                child: Icon(icon, size: 18, color: color),
              ),
              const Spacer(),
              ?trailing,
            ],
          ),
          const SizedBox(height: 10),
          Text(
            '$count',
            style: TextStyle(fontSize: 22, fontWeight: FontWeight.w800, color: count > 0 ? color : scheme.onSurface),
          ),
          const SizedBox(height: 2),
          Text(
            label,
            style: TextStyle(fontSize: 12.5, color: scheme.onSurfaceVariant, fontWeight: FontWeight.w500),
          ),
        ],
      ),
    );

    return Scaffold(
      appBar: AppBar(title: const Text('Đồng bộ')),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(16, 8, 16, 28),
        children: [
          // Thẻ trạng thái tổng quan nổi bật
          Container(
            padding: const EdgeInsets.all(18),
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(22),
              gradient: LinearGradient(
                begin: Alignment.topLeft,
                end: Alignment.bottomRight,
                colors: [statusColor.withValues(alpha: 0.16), statusColor.withValues(alpha: 0.05)],
              ),
              border: Border.all(color: statusColor.withValues(alpha: 0.28)),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Container(
                      width: 48,
                      height: 48,
                      decoration: BoxDecoration(color: statusColor.withValues(alpha: 0.18), shape: BoxShape.circle),
                      child: Icon(statusIcon, color: statusColor, size: 26),
                    ),
                    const SizedBox(width: 14),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            statusTitle,
                            style: TextStyle(fontSize: 17, fontWeight: FontWeight.w800, color: statusColor),
                          ),
                          const SizedBox(height: 2),
                          Text(statusSub, style: TextStyle(fontSize: 12.5, color: scheme.onSurfaceVariant)),
                        ],
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 14),
                Wrap(
                  spacing: 8,
                  runSpacing: 6,
                  children: [
                    Container(
                      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
                      decoration: BoxDecoration(color: scheme.surface.withValues(alpha: 0.85), borderRadius: BorderRadius.circular(999)),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Icon(Icons.circle, size: 8, color: rt.connected ? AppColors.income : scheme.outline),
                          const SizedBox(width: 6),
                          Text(
                            rt.connected ? 'Realtime: Đã kết nối' : 'Realtime: Chưa kết nối',
                            style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w600),
                          ),
                        ],
                      ),
                    ),
                    Container(
                      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
                      decoration: BoxDecoration(color: scheme.surface.withValues(alpha: 0.85), borderRadius: BorderRadius.circular(999)),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Icon(Icons.history_rounded, size: 14, color: scheme.primary),
                          const SizedBox(width: 5),
                          Text(
                            sync.lastSyncedAt == null ? 'Chưa đồng bộ' : 'Gần nhất: ${Fmt.time(sync.lastSyncedAt!)}',
                            style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w600),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),
          const SizedBox(height: 12),
          // Bật/tắt tự động đồng bộ
          AppCard(
            padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 6),
            child: SwitchListTile(
              value: sync.autoSync,
              onChanged: (v) => sync.autoSync = v,
              secondary: Container(
                width: 40,
                height: 40,
                decoration: BoxDecoration(color: scheme.primary.withValues(alpha: 0.12), borderRadius: BorderRadius.circular(12)),
                child: Icon(sync.autoSync ? Icons.cloud_sync_rounded : Icons.phone_iphone_rounded, color: scheme.primary),
              ),
              title: const Text('Tự động đồng bộ', style: TextStyle(fontWeight: FontWeight.w700)),
              subtitle: AnimatedSwitcher(
                duration: const Duration(milliseconds: 250),
                child: Text(
                  sync.autoSync
                      ? 'Mọi thay đổi tự đẩy lên máy chủ và tải về từ các máy khác.'
                      : 'Dữ liệu và ảnh chỉ lưu trên máy này. Bấm "Đồng bộ ngay" khi muốn đồng bộ.',
                  key: ValueKey(sync.autoSync),
                  style: TextStyle(fontSize: 12.5, color: scheme.onSurfaceVariant),
                ),
              ),
            ),
          ),
          const SizedBox(height: 12),
          // Lưới 2x2 hàng đợi & bộ nhớ đệm
          Row(
            children: [
              Expanded(child: statTile(Icons.edit_note_rounded, scheme.primary, 'Bản ghi chờ đẩy', dirty.length)),
              const SizedBox(width: 10),
              Expanded(child: statTile(Icons.cloud_upload_rounded, AppColors.transfer, 'Ảnh chờ tải lên', uploads.length)),
            ],
          ),
          const SizedBox(height: 10),
          Row(
            children: [
              Expanded(child: statTile(Icons.outbox_rounded, AppColors.income, 'Bài / tin chờ gửi', outbox.length)),
              const SizedBox(width: 10),
              Expanded(
                child: statTile(
                  Icons.photo_library_rounded,
                  const Color(0xFFF59E0B),
                  'Ảnh đệm phiên này',
                  store.localFileCount,
                  trailing: store.localFileCount > 0
                      ? InkWell(
                          borderRadius: BorderRadius.circular(8),
                          onTap: clearCache,
                          child: Container(
                            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                            decoration: BoxDecoration(color: AppColors.expense.withValues(alpha: 0.12), borderRadius: BorderRadius.circular(8)),
                            child: const Text(
                              'Dọn',
                              style: TextStyle(color: AppColors.expense, fontSize: 11.5, fontWeight: FontWeight.w700),
                            ),
                          ),
                        )
                      : null,
                ),
              ),
            ],
          ),
          const SizedBox(height: 16),
          // Nút thao tác chính
          Row(
            children: [
              Expanded(
                child: FilledButton.icon(
                  style: FilledButton.styleFrom(
                    minimumSize: const Size(0, 48),
                    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
                  ),
                  onPressed: sync.state == SyncState.syncing ? null : () => sync.sync(),
                  icon: const Icon(Icons.sync_rounded),
                  label: const Text('Đồng bộ ngay', style: TextStyle(fontWeight: FontWeight.w700)),
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: OutlinedButton.icon(
                  style: OutlinedButton.styleFrom(
                    minimumSize: const Size(0, 48),
                    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
                  ),
                  onPressed: sync.state == SyncState.syncing
                      ? null
                      : () async {
                          final confirm = await showDialog<bool>(
                            context: context,
                            builder: (ctx) => AlertDialog(
                              title: const Text('Đồng bộ lại toàn bộ?'),
                              content: const Text(
                                'App sẽ đặt lại mốc thời gian và kéo lại toàn bộ dữ liệu từ máy chủ về máy này. Các dữ liệu chưa đẩy lên vẫn được bảo lưu.',
                              ),
                              actions: [
                                TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Huỷ')),
                                FilledButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('Đồng ý')),
                              ],
                            ),
                          );
                          if (confirm == true) {
                            await sync.resetAndPullAll();
                            if (context.mounted) {
                              ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Đã đồng bộ lại toàn bộ dữ liệu')));
                            }
                          }
                        },
                  icon: const Icon(Icons.cloud_download_rounded),
                  label: const Text('Tải lại toàn bộ', style: TextStyle(fontWeight: FontWeight.w700)),
                ),
              ),
            ],
          ),
          const SizedBox(height: 10),
          Center(
            child: TextButton.icon(
              style: TextButton.styleFrom(foregroundColor: AppColors.expense),
              onPressed: sync.state == SyncState.syncing
                  ? null
                  : () async {
                      final confirm = await showDialog<bool>(
                        context: context,
                        builder: (ctx) => AlertDialog(
                          title: const Text('Làm sạch máy & tải lại?'),
                          content: const Text(
                            'Toàn bộ bộ nhớ đệm trên máy sẽ được dọn sạch và tải lại dữ liệu mới nhất từ máy chủ. '
                            'Dùng khi dữ liệu máy bị lệch hoặc bạn vừa xoá dữ liệu trên máy chủ.',
                          ),
                          actions: [
                            TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Huỷ')),
                            FilledButton(
                              style: FilledButton.styleFrom(backgroundColor: Theme.of(context).colorScheme.error),
                              onPressed: () => Navigator.pop(ctx, true),
                              child: const Text('Xoá & Tải lại'),
                            ),
                          ],
                        ),
                      );
                      if (confirm == true) {
                        await sync.wipeAndResync();
                        if (context.mounted) {
                          ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Đã làm sạch máy và tải lại dữ liệu từ máy chủ')));
                        }
                      }
                    },
              icon: const Icon(Icons.cleaning_services_rounded, size: 18),
              label: const Text('Làm sạch máy & tải lại từ máy chủ'),
            ),
          ),
          if (dirty.isNotEmpty) ...[
            const SizedBox(height: 12),
            const SectionTitle('Chi tiết chờ đồng bộ'),
            AppCard(
              padding: const EdgeInsets.symmetric(vertical: 4),
              child: Column(
                children: [
                  for (final d in dirty.take(50))
                    ListTile(
                      dense: true,
                      leading: Icon(Icons.pending_actions_rounded, size: 18, color: scheme.primary),
                      title: Text(d.entity, style: const TextStyle(fontWeight: FontWeight.w600)),
                      subtitle: Text(d.data['id'] as String, style: const TextStyle(fontSize: 11.5)),
                    ),
                ],
              ),
            ),
          ],
          const SizedBox(height: 12),
          Container(
            padding: const EdgeInsets.all(14),
            decoration: BoxDecoration(color: scheme.surfaceContainerHighest.withValues(alpha: 0.45), borderRadius: BorderRadius.circular(14)),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Icon(Icons.info_outline_rounded, size: 18, color: scheme.onSurfaceVariant),
                const SizedBox(width: 10),
                Expanded(
                  child: Text(
                    'Dữ liệu và ảnh luôn được lưu trong máy nên dùng được cả khi không có mạng. Khi đồng bộ, app đẩy thay đổi và ảnh mới lên máy chủ, '
                    'đồng thời tải về dữ liệu và ảnh còn thiếu (vd ảnh thêm từ máy khác). Ảnh của bản ghi đã xoá sẽ được dọn khỏi máy.',
                    style: TextStyle(fontSize: 12.5, height: 1.45, color: scheme.onSurfaceVariant),
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

/// Cấu hình mọi giá trị thời gian (không cố định trong code): mốc nhắc, nhắc mặc định, khung giờ timeline...
class TimeSettingsPage extends ConsumerWidget {
  const TimeSettingsPage({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final store = ref.watchTables(const [E.appSettings]);
    final cfg = TimeConfig.of(store);
    final scheme = Theme.of(context).colorScheme;
    void save(TimeConfig c) => c.save(store);

    Future<void> addRemind() async {
      final value = TextEditingController();
      var unit = 1; // 1 phút, 60 giờ, 1440 ngày
      final r = await showDialog<int>(
        context: context,
        builder: (c) => StatefulBuilder(
          builder: (c, set) => AlertDialog(
            title: const Text('Thêm mốc nhắc'),
            content: Row(
              children: [
                Expanded(
                  child: TextField(
                    controller: value,
                    autofocus: true,
                    keyboardType: TextInputType.number,
                    decoration: const InputDecoration(labelText: 'Trước'),
                  ),
                ),
                const SizedBox(width: 8),
                DropdownButton<int>(
                  value: unit,
                  items: const [
                    DropdownMenuItem(value: 1, child: Text('phút')),
                    DropdownMenuItem(value: 60, child: Text('giờ')),
                    DropdownMenuItem(value: 1440, child: Text('ngày')),
                  ],
                  onChanged: (v) => set(() => unit = v!),
                ),
              ],
            ),
            actions: [
              TextButton(onPressed: () => Navigator.pop(c), child: const Text('Huỷ')),
              FilledButton(onPressed: () => Navigator.pop(c, (int.tryParse(value.text) ?? -1) * unit), child: const Text('Thêm')),
            ],
          ),
        ),
      );
      if (r != null && r >= 0 && !cfg.remindOptions.contains(r)) save(cfg.copyWith(remindOptions: [...cfg.remindOptions, r]..sort()));
    }

    Widget remindPicker(String label, int? value, ValueChanged<int?> onChanged) => ValueTile(
      icon: Icons.notifications_active_rounded,
      title: label,
      value: TimeConfig.remindLabel(value),
      onTap: () async {
        final v = await pickFromList<int>(
          context,
          title: label,
          selected: value ?? -1,
          items: [
            (-1, 'Không nhắc', Icons.notifications_off_rounded),
            for (final m in {...cfg.remindOptions, ?value}) (m, TimeConfig.remindLabel(m), Icons.alarm_rounded),
          ],
        );
        if (v != null) onChanged(v == -1 ? null : v);
      },
    );

    return Scaffold(
      appBar: AppBar(title: const Text('Thời gian & nhắc nhở')),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(16, 0, 16, 40),
        children: [
          FormSection(
            title: 'Các mốc nhắc trước',
            padding: const EdgeInsets.all(14),
            children: [
              SizedBox(
                width: double.infinity,
                child: Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    for (final m in cfg.remindOptions)
                      InputChip(
                        label: Text(TimeConfig.remindLabel(m)),
                        onDeleted: cfg.remindOptions.length <= 1
                            ? null
                            : () => save(cfg.copyWith(remindOptions: cfg.remindOptions.where((x) => x != m).toList())),
                      ),
                    ActionChip(avatar: const Icon(Icons.add_rounded, size: 18), label: const Text('Thêm mốc'), onPressed: addRemind),
                  ],
                ),
              ),
            ],
          ),
          FormSection(
            title: 'Nhắc nhở mặc định',
            children: [
              remindPicker('Lịch trình mới', cfg.defaultRemind, (v) => save(cfg.copyWith(defaultRemind: v))),
              remindPicker('Từng hoạt động theo giờ', cfg.itemRemindMinutes, (v) => save(cfg.copyWith(itemRemindMinutes: v))),
            ],
          ),
          FormSection(
            title: 'Timeline trong ngày',
            padding: const EdgeInsets.all(14),
            children: [
              Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text('Giờ ưu tiên: ${cfg.priorityStartHour}:00 → ${cfg.priorityEndHour}:00'),
                  Text(
                    'Chỉ là khung hiển thị gọn trên lịch ngày/tuần — vẫn tạo, sửa, kéo lịch ở mọi giờ 00:00–24:00 và nhắc nhở không bị tắt ngoài khung.',
                    style: TextStyle(fontSize: 12, color: Theme.of(context).colorScheme.onSurfaceVariant),
                  ),
                  if (!cfg.priorityValid)
                    Text(
                      'Cấu hình đã lưu không hợp lệ (${cfg.dayStartHour}–${cfg.dayEndHour}) — đang dùng khung mặc định. Kéo thanh dưới để đặt lại.',
                      style: TextStyle(fontSize: 12, color: Theme.of(context).colorScheme.error),
                    ),
                  RangeSlider(
                    values: RangeValues(cfg.priorityStartHour.toDouble(), cfg.priorityEndHour.toDouble()),
                    min: 0,
                    max: 24,
                    divisions: 24,
                    labels: RangeLabels('${cfg.priorityStartHour}:00', '${cfg.priorityEndHour}:00'),
                    onChanged: (v) {
                      if (v.end - v.start >= 3) save(cfg.copyWith(dayStartHour: v.start.round(), dayEndHour: v.end.round()));
                    },
                  ),
                  const Padding(padding: EdgeInsets.only(top: 4, bottom: 6), child: Text('Trục giờ trên lịch')),
                  const ScheduleRangeToggle(),
                ],
              ),
              Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Padding(padding: EdgeInsets.only(top: 8, bottom: 6), child: Text('Chạm vào trục giờ sẽ làm tròn theo')),
                  Wrap(
                    spacing: 8,
                    children: [
                      for (final m in [5, 10, 15, 30, 60])
                        ChoiceChip(
                          label: Text('$m phút'),
                          selected: cfg.snapMinutes == m,
                          onSelected: (_) => save(cfg.copyWith(snapMinutes: m)),
                        ),
                    ],
                  ),
                ],
              ),
              Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Padding(padding: const EdgeInsets.only(top: 12), child: Text('Thời lượng mặc định của hoạt động mới: ${cfg.defaultActivityMinutes} phút')),
                  Slider(
                    value: cfg.defaultActivityMinutes.toDouble(),
                    min: 15,
                    max: 240,
                    divisions: 15,
                    label: '${cfg.defaultActivityMinutes} phút',
                    onChanged: (v) => save(cfg.copyWith(defaultActivityMinutes: v.round())),
                  ),
                ],
              ),
            ],
          ),
          const CalendarLookSection(),
          FormSection(
            title: 'Ngày nghỉ lễ',
            children: [
              ValueTile(
                icon: Icons.celebration_rounded,
                title: 'Ngày lễ trên lịch',
                value: HolidayPrefs.of(store).anyActive ? 'Đang bật' : 'Tắt',
                subtitle: 'Bộ ngày lễ Việt Nam, ngày nghỉ riêng, màu đánh dấu',
                onTap: () => context.push('/settings/holidays'),
              ),
            ],
          ),
          FormSection(
            title: 'Lịch',
            children: [
              const Padding(
                padding: EdgeInsets.fromLTRB(16, 12, 16, 14),
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [Text('Ngày đầu tuần'), SizedBox(height: 10), FirstDayPicker()]),
              ),
            ],
          ),
          const SizedBox(height: 16),
          Text('Mọi thay đổi được lưu ngay và đồng bộ sang các máy khác của bạn.', style: TextStyle(color: scheme.onSurfaceVariant, fontSize: 13)),
          TextButton(onPressed: () => save(TimeConfig.defaults()), child: const Text('Khôi phục mặc định')),
        ],
      ),
    );
  }
}

/// Cấu hình giao diện ô lịch: màu viền ô thường / hôm nay / đang chọn, độ dày viền, màu Thứ 7 & Chủ nhật. Có xem trước.
class CalendarLookSection extends ConsumerWidget {
  const CalendarLookSection({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final store = ref.watchTables(const [E.appSettings]);
    final look = CalendarLook.of(store);
    final scheme = Theme.of(context).colorScheme;
    void save(CalendarLook l) => l.save(store);

    Widget colorRow(String label, String value, ValueChanged<String> onChanged, {bool allowNone = false}) {
      Widget dot({required bool selected, Color? color, required VoidCallback onTap, Widget? child}) => Pressable(
        onTap: onTap,
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 220),
          curve: Curves.easeOutCubic,
          width: selected ? 32 : 28,
          height: selected ? 32 : 28,
          margin: const EdgeInsets.only(right: 8),
          decoration: BoxDecoration(
            color: color,
            borderRadius: BorderRadius.circular(12),
            border: Border.all(color: selected ? scheme.onSurface : scheme.outlineVariant, width: selected ? 2.5 : 1),
          ),
          child: child,
        ),
      );
      return Padding(
        padding: const EdgeInsets.symmetric(vertical: 8),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(label, style: const TextStyle(fontWeight: FontWeight.w600)),
            const SizedBox(height: 8),
            SizedBox(
              height: 34,
              child: ListView(
                scrollDirection: Axis.horizontal,
                children: [
                  dot(
                    selected: value == 'auto',
                    onTap: () => onChanged('auto'),
                    child: const Center(
                      child: Text('A', style: TextStyle(fontWeight: FontWeight.w800, fontSize: 12)),
                    ),
                  ),
                  if (allowNone)
                    dot(
                      selected: value == 'none',
                      onTap: () => onChanged('none'),
                      child: Icon(Icons.block_rounded, size: 16, color: scheme.onSurfaceVariant),
                    ),
                  for (final c in AppColors.palette) dot(selected: value.toUpperCase() == colorHex(c), color: c, onTap: () => onChanged(colorHex(c))),
                  dot(selected: value.toUpperCase() == '#FFFFFF', color: Colors.white, onTap: () => onChanged('#FFFFFF')),
                  // Màu tuỳ chỉnh (bộ chọn nâng cao)
                  Center(
                    child: CustomColorButton(
                      value: parseHex(value) ?? scheme.primary,
                      size: 28,
                      selected:
                          parseHex(value) != null && value.toUpperCase() != '#FFFFFF' && !AppColors.palette.any((c) => colorHex(c) == value.toUpperCase()),
                      onChanged: (c) => onChanged(colorHex(c)),
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      );
    }

    // Xem trước 1 tuần
    final now = DateTime.now();
    final monday = DateTime(now.year, now.month, now.day).subtract(Duration(days: now.weekday - 1));
    final preview = Column(
      children: [
        Row(
          children: [
            for (var i = 0; i < 7; i++)
              Expanded(
                child: SizedBox(height: 28, child: calendarDow(context, monday.add(Duration(days: i)), look)),
              ),
          ],
        ),
        const SizedBox(height: 4),
        Row(
          children: [
            for (var i = 0; i < 7; i++)
              Expanded(
                child: AspectRatio(
                  aspectRatio: 1,
                  child: Builder(
                    builder: (c) {
                      final d = monday.add(Duration(days: i));
                      final isToday = d.day == now.day;
                      final selected = i == (now.weekday % 7); // ô kế bên hôm nay làm ví dụ "đang chọn"
                      return AnimatedContainer(
                        duration: const Duration(milliseconds: 250),
                        margin: const EdgeInsets.all(1.5),
                        decoration: BoxDecoration(
                          color: selected ? scheme.primary.withValues(alpha: 0.18) : scheme.surfaceContainerHighest.withValues(alpha: 0.3),
                          borderRadius: BorderRadius.circular(6),
                          border: Border.all(
                            color: selected
                                ? look.selectedBorderColor(scheme)
                                : isToday
                                ? look.todayBorderColor(scheme)
                                : (look.cellBorderColor(scheme) ?? Colors.transparent),
                            width: selected || isToday ? look.borderWidth + 0.6 : look.borderWidth,
                          ),
                        ),
                        alignment: Alignment.center,
                        child: Text(
                          '${d.day}',
                          style: TextStyle(fontWeight: FontWeight.w700, color: look.weekdayColor(d.weekday, scheme) ?? scheme.onSurface),
                        ),
                      );
                    },
                  ),
                ),
              ),
          ],
        ),
      ],
    );

    return FormSection(
      title: 'Giao diện lịch',
      padding: const EdgeInsets.all(14),
      children: [
        preview,
        colorRow('Viền ô ngày', look.cellBorder, (v) => save(look.copyWith(cellBorder: v)), allowNone: true),
        colorRow('Viền ô hôm nay', look.todayBorder, (v) => save(look.copyWith(todayBorder: v)), allowNone: true),
        colorRow('Viền ô đang chọn', look.selectedBorder, (v) => save(look.copyWith(selectedBorder: v)), allowNone: true),
        Padding(
          padding: const EdgeInsets.only(top: 8),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text('Độ dày viền: ${look.borderWidth.toStringAsFixed(1)}', style: const TextStyle(fontWeight: FontWeight.w600)),
              Slider(
                value: look.borderWidth,
                min: 0.5,
                max: 3,
                divisions: 5,
                onChanged: (v) => save(look.copyWith(borderWidth: v)),
              ),
            ],
          ),
        ),
        colorRow('Màu chữ Thứ 7', look.saturdayColor, (v) => save(look.copyWith(saturdayColor: v)), allowNone: true),
        colorRow('Màu chữ Chủ nhật', look.sundayColor, (v) => save(look.copyWith(sundayColor: v)), allowNone: true),
        Padding(
          padding: const EdgeInsets.only(top: 6),
          child: Text('A = theo giao diện · ⦸ = không viền / màu chữ thường', style: TextStyle(fontSize: 12, color: scheme.onSurfaceVariant)),
        ),
      ],
    );
  }
}
