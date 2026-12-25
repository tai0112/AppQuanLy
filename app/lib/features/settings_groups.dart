part of 'settings.dart';

// Cài đặt phân cấp (SE01–SE12): một REGISTRY duy nhất mô tả mọi mục cài đặt — trang chính chỉ hiện các nhóm,
// trang con hiện mục của nhóm, ô tìm kiếm quét toàn bộ registry (kể cả tên cũ, không dấu) rồi mở đúng trang + làm nổi mục.
// Mỗi mục có ID ổn định (không phụ thuộc nhãn hiển thị); khoá lưu trữ / handler giữ nguyên như trước.

/// Phiên bản do Flutter gắn lúc build (`--build-name` / pubspec) — rỗng khi chạy test → ẩn dòng phiên bản.
const _buildName = String.fromEnvironment('FLUTTER_BUILD_NAME');
const _buildNumber = String.fromEnvironment('FLUTTER_BUILD_NUMBER');
String? get appVersionLabel => _buildName.isEmpty ? null : (_buildNumber.isEmpty ? _buildName : '$_buildName ($_buildNumber)');

/// Một nhóm cài đặt. [route] ≠ null → nhóm chỉ có một màn sẵn có, bấm mở thẳng màn đó (không thêm cấp).
class _SettingGroup {
  const _SettingGroup({required this.id, required this.title, required this.icon, required this.color, this.items = const [], this.route, this.keywords = ''});
  final String id;
  final String title;
  final IconData icon;
  final Color color;
  final List<_S> items;
  final String? route;
  final String keywords;
}

/// Kết quả tìm kiếm: mục + nhóm chứa nó.
typedef _Hit = (_SettingGroup, _S);

/// Tìm nhiều từ, không dấu: mọi từ phải có mặt trong tên / mô tả / từ khoá (gồm tên cũ) / tên nhóm. Ưu tiên khớp ở tên.
List<_Hit> _searchSettings(List<_SettingGroup> groups, String query) {
  final words = Fmt.fold(query.trim()).split(RegExp(r'\s+')).where((w) => w.isNotEmpty).toList();
  if (words.isEmpty) return const [];
  final hits = <(int, _Hit)>[];
  final seen = <String>{};
  for (final g in groups) {
    for (final s in g.items) {
      if (!s.searchable || !seen.add(s.id)) continue;
      final hay = Fmt.fold('${s.title} ${s.subtitle ?? ''} ${s.keywords} ${s.section ?? ''} ${g.title} ${g.keywords}');
      if (!words.every(hay.contains)) continue;
      final title = Fmt.fold(s.title);
      final score = words.every(title.contains) ? 0 : (words.any(title.contains) ? 1 : 2);
      hits.add((score, (g, s)));
    }
  }
  // Ổn định: điểm trước, rồi thứ tự trong registry
  final ordered = [for (final (i, h) in hits.indexed) (h.$1, i, h.$2)]..sort((a, b) => a.$1 != b.$1 ? a.$1 - b.$1 : a.$2 - b.$2);
  return [for (final h in ordered) h.$3];
}

/// Mở đúng nơi của một mục: nhóm có màn riêng → màn đó; mục trỏ màn con → màn con; còn lại → trang nhóm, cuộn tới + làm nổi.
/// Không bao giờ tự bật công tắc / xin quyền.
void _openHit(BuildContext context, _Hit h) {
  final (g, s) = h;
  if (g.route != null) {
    context.push(s.route ?? g.route!);
  } else if (s.searchOnly && s.route != null) {
    context.push(s.route!);
  } else {
    context.push('/settings/g/${g.id}?focus=${s.anchor ?? s.id}');
  }
}

/// Bật gợi ý ảnh gần nhất: chỉ lúc này mới xin quyền đọc ảnh (iOS). Từ chối → giữ tắt, trình chọn ảnh vẫn dùng được.
Future<void> _toggleRecentPhoto(BuildContext context, LocalStore store, bool on, VoidCallback refresh) async {
  if (!on) {
    RecentPhotoPrefs.setEnabled(store, false);
    refresh();
    return;
  }
  final src = recentPhotoSource;
  if (!src.inlineSupported) {
    RecentPhotoPrefs.setEnabled(store, true);
    refresh();
    return;
  }
  var p = await src.permission();
  if (p == PhotoPermission.notDetermined) p = await src.request();
  if (!context.mounted) return;
  if (!p.canRead) {
    RecentPhotoPrefs.setEnabled(store, false);
    refresh();
    showToast(context, 'Chưa có quyền đọc ảnh nên chưa bật gợi ý. Vẫn chọn ảnh bằng nút Thư viện; muốn bật: Cài đặt → LinTin → Ảnh.', error: true);
    return;
  }
  RecentPhotoPrefs.setEnabled(store, true);
  refresh();
  if (p == PhotoPermission.limited) showToast(context, 'Đã bật — chỉ gợi ý trong những ảnh bạn đã cấp cho LinTin');
}

/// REGISTRY: mọi mục cài đặt. Đọc trạng thái bằng `ref.read` — trang hiển thị tự `watch` nguồn dữ liệu nó cần.
/// [refresh] gọi sau khi ghi meta cục bộ (không phát sự kiện bảng) để trang vẽ lại.
List<_SettingGroup> _settingGroups(BuildContext context, WidgetRef ref, VoidCallback refresh) {
  final store = ref.read(storeProvider);
  final session = ref.read(sessionProvider);
  final f = ref.read(financeProvider);
  final settings = AppSettingsRec(store.all(E.appSettings).firstOrNull ?? {});
  void update(Map<String, dynamic> v) => store.put(E.appSettings, {...settings.m, ...v});
  final mode = TxEntry.mode(store);
  final version = appVersionLabel;
  // Nhập bằng giọng nói: riêng từng tài khoản (khách tách riêng), chỉ có nghĩa khi Nhập nhanh đang bật và được ghi giao dịch.
  final quick = QuickEntryRepo(store, QuickEntryRepo.ownerOf(session.userId));
  final voiceable = ref.read(speechEngineProvider).supported && QuickEntryRepo.enabled(store) && session.can(Perm.giaoDich);
  // Báo kho đổi: Tổng quan dựng lại, lượt đang nghe tự hủy (voiceInputProvider theo dõi).
  void voiceChanged() {
    store.notifyRemoteApplied();
    refresh();
  }

  return [
    _SettingGroup(
      id: 'account',
      title: 'Tài khoản',
      icon: Icons.person_rounded,
      color: const Color(0xFF0090FF),
      keywords: 'ho so tai khoan',
      items: [
        if (session.isLoggedIn) ...[
          _S(
            id: 'profile',
            icon: Icons.badge_rounded,
            color: const Color(0xFF0090FF),
            title: 'Hồ sơ',
            value: session.user?['displayName'] as String?,
            keywords: 'ten hien thi gioi thieu avatar anh dai dien ho so ca nhan',
            onTap: () => _editProfile(context, ref),
          ),
          _S(
            id: 'password',
            icon: Icons.password_rounded,
            color: const Color(0xFF3E63DD),
            title: 'Đổi mật khẩu',
            subtitle: 'Các thiết bị khác sẽ bị đăng xuất',
            keywords: 'doi mat khau password',
            onTap: () => _changePassword(context, ref),
          ),
          _S(
            id: 'logout',
            icon: Icons.logout_rounded,
            color: AppColors.expense,
            title: 'Đăng xuất',
            subtitle: 'Đẩy dữ liệu lên máy chủ rồi xoá khỏi máy này',
            keywords: 'dang xuat thoat',
            section: 'Phiên đăng nhập',
            onTap: () async {
              if (await confirm(
                context,
                'Đăng xuất?',
                message: 'Thay đổi chưa đồng bộ sẽ được đẩy lên trước khi xoá dữ liệu trên máy.',
                ok: 'Đăng xuất',
                danger: true,
              )) {
                final router = GoRouter.of(context);
                final session = ref.read(sessionProvider);
                final left = await session.logout();
                if (left > 0) {
                  // Chưa đẩy được hết (mất mạng / máy chủ lỗi): chưa xoá gì; chỉ xoá khi người dùng chấp nhận mất các thay đổi này.
                  if (!context.mounted) return;
                  final discard = await confirm(
                    context,
                    'Còn $left thay đổi chưa đồng bộ',
                    message: 'Chưa gửi được lên máy chủ (mất mạng, máy chủ đang lỗi hoặc phiên đăng nhập đã hết hạn). Đăng xuất bây giờ sẽ XOÁ VĨNH VIỄN các thay đổi này khỏi máy.\n\nNên kết nối mạng rồi đăng xuất lại.',
                    ok: 'Vẫn đăng xuất',
                    danger: true,
                  );
                  if (!discard) return;
                  await session.logout(discardPending: true);
                }
                // Về thẳng trang Tổng quan (đóng các màn đang mở chồng lên)
                router.go('/');
                final ctx = router.routerDelegate.navigatorKey.currentContext;
                if (ctx != null && ctx.mounted) showToast(ctx, 'Đã đăng xuất');
              }
            },
          ),
          _S(
            id: 'delete-account',
            icon: Icons.delete_forever_rounded,
            color: AppColors.expense,
            title: 'Xoá tài khoản',
            subtitle: 'Xoá vĩnh viễn tài khoản và toàn bộ dữ liệu',
            keywords: 'xoa tai khoan delete',
            section: 'Phiên đăng nhập',
            danger: true,
            onTap: () => context.push('/settings/delete-account'),
          ),
        ] else ...[
          _S(
            id: 'login',
            icon: Icons.login_rounded,
            color: const Color(0xFF0090FF),
            title: 'Đăng nhập',
            subtitle: 'Sao lưu, đồng bộ nhiều máy, kết nối bạn bè',
            keywords: 'dang nhap login',
            onTap: () => context.push('/login'),
          ),
          _S(
            id: 'register',
            icon: Icons.person_add_alt_1_rounded,
            color: const Color(0xFF30A46C),
            title: 'Tạo tài khoản',
            keywords: 'dang ky tao tai khoan register',
            onTap: () => context.push('/register'),
          ),
        ],
      ],
    ),
    _SettingGroup(
      id: 'tx',
      title: 'Giao dịch',
      icon: Icons.receipt_long_rounded,
      color: const Color(0xFF30A46C),
      keywords: 'tai chinh thu chi',
      items: [
        _S(
          id: 'default-account',
          icon: Icons.account_balance_wallet_rounded,
          color: const Color(0xFF0090FF),
          title: 'Tài khoản mặc định',
          subtitle: 'Chọn sẵn khi thêm giao dịch',
          value: f.account(settings.defaultAccountId)?.name ?? 'Tài khoản đầu tiên',
          keywords: 'nguon tien mac dinh tai khoan tien mat vi',
          onTap: () async {
            final v = await pickFromList<String>(
              context,
              title: 'Tài khoản mặc định',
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
          id: 'remember-account',
          icon: Icons.history_rounded,
          color: const Color(0xFF8E4EC6),
          title: 'Nhớ tài khoản',
          subtitle: 'Tự chọn tài khoản vừa dùng lần trước',
          keywords: 'nho nguon tien lan truoc tai khoan',
          switchValue: settings.rememberLastAccount,
          onSwitch: (v) => update({'rememberLastAccount': v}),
        ),
        _S(
          id: 'entry-mode',
          icon: Icons.photo_camera_rounded,
          color: const Color(0xFF3E63DD),
          title: 'Cách nhập khoản chi',
          subtitle: mode.hint,
          value: mode.label,
          keywords: 'khi them khoan chi may anh camera chup hoa don quet ocr nhap nhanh them chi tieu',
          onTap: () async {
            final v = await pickFromList<TxEntryMode>(
              context,
              title: 'Cách nhập khoản chi',
              selected: TxEntry.mode(store),
              items: [
                (TxEntryMode.form, TxEntryMode.form.label, Icons.edit_note_rounded),
                (TxEntryMode.camera, TxEntryMode.camera.label, Icons.photo_camera_rounded),
                (TxEntryMode.last, TxEntryMode.last.label, Icons.history_rounded),
              ],
            );
            if (v != null) {
              TxEntry.setMode(store, v);
              refresh();
            }
          },
        ),
        _S(
          id: 'month-start',
          icon: Icons.event_repeat_rounded,
          color: const Color(0xFFE5484D),
          title: 'Tháng tài chính',
          subtitle: 'Ngày bắt đầu tháng, ví dụ ngày nhận lương',
          value: 'Ngày ${settings.monthStartDay}',
          keywords: 'ngay bat dau thang tai chinh luong ky',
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
        _S(
          id: 'currency',
          icon: Icons.currency_exchange_rounded,
          color: const Color(0xFF30A46C),
          title: 'Tiền tệ & tỷ giá',
          value: f.baseCurrency,
          keywords: 'tien te ty gia currency',
          onTap: () => context.push('/currencies'),
        ),
        _S(
          id: 'categories',
          icon: Icons.category_rounded,
          color: const Color(0xFFF76B15),
          title: 'Danh mục',
          subtitle: 'Danh mục thu / chi',
          keywords: 'danh muc thu chi',
          onTap: () => context.push('/categories'),
        ),
        _S(
          id: 'quick-entry',
          icon: Icons.bolt_rounded,
          color: const Color(0xFF3E63DD),
          title: 'Nhập nhanh bằng câu',
          subtitle: 'Gõ một câu, duyệt rồi lưu nhiều khoản. Tắt: ẩn lối vào, dữ liệu giữ nguyên',
          keywords: 'nhap nhanh nhieu giao dich mot cau tieng viet',
          switchValue: QuickEntryRepo.enabled(store),
          onSwitch: (v) {
            QuickEntryRepo.setEnabled(store, v);
            voiceChanged(); // Tổng quan đang mở phía sau dựng lại, không đánh dấu cần đồng bộ; đang nghe thì hủy
          },
        ),
        if (voiceable)
          _S(
            id: 'quick-voice',
            icon: Icons.mic_rounded,
            color: const Color(0xFF8E4EC6),
            title: 'Nhập bằng giọng nói',
            subtitle: 'Nói thành câu trong Nhập nhanh rồi duyệt. Dịch vụ nhận diện của hệ điều hành có thể gửi âm thanh qua mạng',
            keywords: 'giong noi micro mic noi ghi am voice nhap nhanh',
            switchValue: quick.voice,
            onSwitch: (v) {
              quick.voice = v;
              voiceChanged();
            },
          ),
        if (voiceable && quick.voice) ...[
          _S(
            id: 'quick-voice-button',
            icon: Icons.keyboard_voice_outlined,
            color: const Color(0xFF8E4EC6),
            title: 'Nút micro trong Nhập nhanh',
            subtitle: 'Hiện nút nói cạnh ô gõ',
            keywords: 'giong noi micro mic nut nhap nhanh',
            switchValue: quick.voiceButton,
            onSwitch: (v) {
              quick.voiceButton = v;
              voiceChanged();
            },
          ),
          _S(
            id: 'quick-voice-home',
            icon: Icons.home_outlined,
            color: const Color(0xFF8E4EC6),
            title: 'Nút micro ở Tổng quan',
            subtitle: 'Bấm micro trên thẻ Nhập nhanh để mở và nói ngay',
            keywords: 'giong noi micro mic nut tong quan loi tat',
            switchValue: quick.voiceHome,
            onSwitch: (v) {
              quick.voiceHome = v;
              voiceChanged();
            },
          ),
        ],
        if (QuickEntryRepo.enabled(store) && session.can(Perm.giaoDich))
          _S(
            id: 'quick-more',
            icon: Icons.tune_rounded,
            color: const Color(0xFF3E63DD),
            title: 'Tùy chỉnh Nhập nhanh và giọng nói',
            subtitle: 'Nút +, micro ở Giao dịch, form, widget, giữ để nói',
            keywords: 'nhap nhanh giong noi micro mic nut cong giu de noi widget vuot bo dong rung ban phim uu tien',
            onTap: () => context.push('/settings/quick-entry').then((_) => refresh()),
          ),
        _S(
          id: 'tx-location',
          icon: Icons.location_on_outlined,
          color: const Color(0xFF168C78),
          title: 'Vị trí giao dịch',
          subtitle: 'Tự lấy vị trí khi mở màn thêm giao dịch',
          keywords: 'tu dong lay vi tri giao dich gps',
          switchValue: store.meta('txAutoLocation') != 'off',
          onSwitch: (v) {
            store.setMeta('txAutoLocation', v ? 'on' : 'off');
            refresh();
          },
        ),
        _S(
          id: 'scan-attach',
          icon: Icons.attach_file_rounded,
          color: const Color(0xFF12A594),
          title: 'Lưu ảnh hoá đơn',
          subtitle: 'Tắt: ảnh quét chỉ dùng để đọc số tiền, không lưu vào giao dịch',
          keywords: 'dinh kem anh da quet hoa don ocr chung tu luu anh',
          section: 'Quét hoá đơn',
          switchValue: TxEntry.attachScans(store),
          onSwitch: (v) {
            TxEntry.setAttachScans(store, v);
            refresh();
          },
        ),
        _S(
          id: 'scan-note',
          icon: Icons.notes_rounded,
          color: const Color(0xFF8E4EC6),
          title: 'Gợi ý ghi chú',
          subtitle: 'Điền nội dung chuyển khoản / tên cửa hàng khi ghi chú đang trống',
          keywords: 'tu dien ghi chu tu anh noi dung chuyen khoan quet anh ocr',
          section: 'Quét hoá đơn',
          switchValue: TxEntry.scanFillsNote(store),
          onSwitch: (v) {
            TxEntry.setScanFillsNote(store, v);
            refresh();
          },
        ),
        _S(
          id: 'recent-photo',
          icon: Icons.screenshot_monitor_rounded,
          color: const Color(0xFF0090FF),
          title: 'Ảnh gần nhất',
          subtitle: recentPhotoSource.inlineSupported
              ? 'Gợi ý ảnh chụp màn hình trong 15 phút; chỉ đọc khi bạn bấm "Dùng ảnh này"'
              : 'Nút mở nhanh ảnh gần đây; không xin quyền đọc cả thư viện',
          keywords: 'goi y anh gan nhat chup man hinh screenshot chuyen khoan quet ocr thu vien',
          section: 'Quét hoá đơn',
          switchValue: RecentPhotoPrefs.enabled(store),
          onSwitch: (v) => _toggleRecentPhoto(context, store, v, refresh),
        ),
      ],
    ),
    _SettingGroup(
      id: 'look',
      title: 'Giao diện',
      icon: Icons.palette_rounded,
      color: const Color(0xFF8E4EC6),
      keywords: 'theme mau sac',
      items: [
        _S(
          id: 'theme',
          icon: Icons.brightness_6_rounded,
          color: const Color(0xFF6F6E77),
          title: 'Sáng / tối',
          keywords: 'giao dien che do sang toi tu dong dark light theme',
          builder: (_) => const _AppearanceCard(),
        ),
        _S(
          id: 'accent',
          anchor: 'theme',
          icon: Icons.color_lens_rounded,
          color: const Color(0xFFD6409F),
          title: 'Màu nhấn',
          keywords: 'mau chu dao mau nhan mau rieng theo phong cach accent',
          searchOnly: true,
        ),
        _S(
          id: 'banner',
          icon: Icons.gradient_rounded,
          color: const Color(0xFFF76B15),
          title: 'Banner',
          keywords: 'mau banner the dau trang nen gradient',
          builder: (c) => BannerLinkCard(onTap: () => c.push('/settings/banner')),
        ),
        _S(
          id: 'style',
          icon: Icons.auto_awesome_rounded,
          color: const Color(0xFF8E4EC6),
          title: 'Phong cách',
          subtitle: 'Bảng màu, nền, kiểu thẻ',
          keywords: 'giao dien phong cach nen hinh nen anh aurora midnight sunset nature minimal style',
          section: 'Bố cục',
          onTap: () => context.push('/settings/style'),
        ),
        _S(
          id: 'home',
          icon: Icons.home_outlined,
          color: const Color(0xFF168C78),
          title: 'Trang chủ',
          subtitle: 'Bật tắt, sắp xếp các khối',
          keywords: 'cau hinh trang chu home giao dien khoi',
          section: 'Bố cục',
          onTap: () => context.push('/settings/home'),
        ),
        _S(
          id: 'menu',
          icon: Icons.dashboard_customize_rounded,
          color: const Color(0xFF3E63DD),
          title: 'Menu',
          subtitle: 'Thanh điều hướng & lối tắt',
          keywords: 'tuy chinh menu tab loi tat thanh dieu huong',
          section: 'Bố cục',
          onTap: () => context.push('/settings/menu'),
        ),
        _S(
          id: 'widgets',
          icon: Icons.widgets_rounded,
          color: const Color(0xFF12A594),
          title: 'Widget',
          subtitle: '8 loại widget · 5 chủ đề · xem trước 3 cỡ',
          keywords: 'widget man hinh chinh midnight suong mai anh dao meo dem',
          section: 'Bố cục',
          onTap: () => context.push('/settings/widgets'),
        ),
        _S(
          id: 'reduce-motion',
          icon: Icons.animation_rounded,
          color: const Color(0xFF8E4EC6),
          title: 'Giảm chuyển động',
          subtitle: Motion.system ? 'Máy đang bật Giảm chuyển động — app tự giảm theo' : 'Bỏ hiệu ứng trượt, đếm số; chuyển màn nhanh gọn',
          keywords: 'hieu ung animation chuyen dong nhanh tre giat',
          section: 'Chuyển động & rung',
          switchValue: Motion.reducedIn(store),
          onSwitch: (v) {
            Motion.setReduced(store, v);
            refresh();
          },
        ),
        _S(
          id: 'haptics',
          icon: Icons.vibration_rounded,
          color: const Color(0xFF0090FF),
          title: 'Rung phản hồi',
          subtitle: 'Rung nhẹ khi bấm, lưu, chọn (khác rung thông báo)',
          keywords: 'rung haptic phan hoi thao tac',
          section: 'Chuyển động & rung',
          switchValue: Motion.hapticsIn(store),
          onSwitch: (v) {
            Motion.setHaptics(store, v);
            refresh();
          },
        ),
      ],
    ),
    _SettingGroup(
      id: 'calendar',
      title: 'Lịch & nhắc nhở',
      icon: Icons.event_note_rounded,
      color: const Color(0xFF0090FF),
      keywords: 'lich trinh thoi gian',
      items: [
        _S(
          id: 'time',
          icon: Icons.schedule_rounded,
          color: const Color(0xFF0090FF),
          title: 'Thời gian & lịch',
          subtitle: 'Khung giờ, ngày đầu tuần, mốc nhắc, màu lịch',
          keywords: 'thoi gian nhac nho gio tuan lich vien mau',
          onTap: () => context.push('/settings/time'),
        ),
        for (final (id, title, kw) in const [
          ('time-range', 'Khung giờ hiển thị', 'khung gio hien thi lich trinh 24h'),
          ('week-start', 'Ngày đầu tuần', 'ngay dau tuan thu hai chu nhat'),
          ('remind-offsets', 'Mốc nhắc mặc định', 'moc nhac nho truoc phut gio'),
          ('cal-look', 'Màu & kiểu lịch', 'mau lich vien lich am'),
        ])
          _S(
            id: id,
            icon: Icons.schedule_rounded,
            color: const Color(0xFF0090FF),
            title: title,
            keywords: kw,
            route: '/settings/time',
            searchOnly: true,
            onTap: () => context.push('/settings/time'),
          ),
        _S(
          id: 'holidays',
          icon: Icons.celebration_rounded,
          color: const Color(0xFFC2410C),
          title: 'Ngày nghỉ lễ',
          subtitle: 'Ngày lễ Việt Nam, ngày nghỉ riêng',
          keywords: 'ngay le nghi le tet quoc khanh nghi bu holiday am lich',
          onTap: () => context.push('/settings/holidays'),
        ),
        _S(
          id: 'schedule-categories',
          icon: Icons.label_rounded,
          color: const Color(0xFF12A594),
          title: 'Danh mục lịch trình',
          subtitle: 'Loại lịch trình & mẫu hoạt động',
          keywords: 'danh muc mau hoat dong',
          onTap: () => context.push('/categories', extra: {'type': 3}),
        ),
      ],
    ),
    _SettingGroup(
      id: 'notify',
      title: 'Thông báo',
      icon: Icons.notifications_active_rounded,
      color: const Color(0xFFFFB224),
      route: '/settings/notifications',
      keywords: 'thong bao',
      items: [
        _S(
          id: 'notify-sound',
          icon: Icons.notifications_active_rounded,
          color: const Color(0xFFFFB224),
          title: 'Âm thông báo',
          keywords: 'am thanh thong bao tung loai',
        ),
        _S(id: 'notify-vibrate', icon: Icons.vibration_rounded, color: const Color(0xFFFFB224), title: 'Rung thông báo', keywords: 'rung thong bao'),
        _S(id: 'quiet-hours', icon: Icons.bedtime_rounded, color: const Color(0xFFFFB224), title: 'Giờ yên lặng', keywords: 'gio yen lang khong lam phien dem'),
        _S(
          id: 'notify-diag',
          icon: Icons.troubleshoot_rounded,
          color: const Color(0xFFFFB224),
          title: 'Chẩn đoán thông báo',
          keywords: 'chan doan kiem tra thong bao loi',
        ),
      ],
    ),
    _SettingGroup(
      id: 'privacy',
      title: 'Quyền riêng tư',
      icon: Icons.shield_rounded,
      color: const Color(0xFF30A46C),
      keywords: 'rieng tu bao mat',
      items: [
        if (session.isLoggedIn)
          _S(
            id: 'post-location',
            icon: Icons.add_location_alt_outlined,
            color: const Color(0xFFF0605D),
            title: 'Vị trí bài viết',
            subtitle: 'Gợi ý khu vực khi tạo bài mới · mặc định tắt; bạn chọn mới thêm vào bài',
            keywords: 'tu lay vi tri khi tao bai bai viet dang bai gps dia diem',
            switchValue: PostLocationPrefs.autoSuggest(store, session.userId),
            onSwitch: (v) {
              PostLocationPrefs.setAutoSuggest(store, session.userId, v);
              refresh();
            },
          ),
        if (session.isLoggedIn)
          _S(
            id: 'blocked',
            icon: Icons.block_rounded,
            color: const Color(0xFFE5484D),
            title: 'Người đã chặn',
            keywords: 'chan',
            onTap: () => context.push('/settings/blocked'),
          ),
        _S(
          id: 'privacy-policy-link',
          icon: Icons.privacy_tip_rounded,
          color: const Color(0xFF30A46C),
          title: 'Chính sách quyền riêng tư',
          searchable: false,
          onTap: () => context.push('/legal/privacy'),
        ),
      ],
    ),
    _SettingGroup(
      id: 'data',
      title: 'Dữ liệu & đồng bộ',
      icon: Icons.cloud_sync_rounded,
      color: const Color(0xFF12A594),
      keywords: 'du lieu',
      items: [
        _S(
          id: 'sync',
          icon: Icons.cloud_sync_rounded,
          color: const Color(0xFF12A594),
          title: 'Đồng bộ',
          subtitle: 'Trạng thái, đồng bộ tự động, bộ nhớ đệm ảnh',
          keywords: 'dong bo bo nho dem cache anh sync offline',
          onTap: () => context.push('/settings/sync'),
        ),
        _S(
          id: 'import',
          icon: Icons.move_to_inbox_rounded,
          color: const Color(0xFFF76B15),
          title: 'Nhập dữ liệu',
          subtitle: 'Từ Money Manager (.mmbackup)',
          keywords: 'nhap tu money manager import mmbackup sao luu khoi phuc chuyen du lieu',
          onTap: () => context.push('/settings/import-mm'),
        ),
      ],
    ),
    _SettingGroup(
      id: 'about',
      title: 'Giới thiệu',
      icon: Icons.info_rounded,
      color: const Color(0xFF6F6E77),
      keywords: 'thong tin ung dung',
      items: [
        if (version != null)
          _S(id: 'version', icon: Icons.verified_rounded, color: const Color(0xFF0090FF), title: 'Phiên bản', value: version, keywords: 'phien ban version'),
        if (AppUpdater.supported)
          _S(
            id: 'app-update',
            icon: Icons.system_update_rounded,
            color: const Color(0xFF30A46C),
            title: 'Cập nhật ứng dụng',
            subtitle: 'Kiểm tra và cài bản LinTin mới',
            keywords: 'cap nhat ung dung phien ban moi apk tai ve update nang cap',
            onTap: () => context.push('/settings/app-update'),
          ),
        _S(
          id: 'terms',
          icon: Icons.gavel_rounded,
          color: const Color(0xFF6F6E77),
          title: 'Điều khoản sử dụng',
          keywords: 'dieu khoan terms',
          onTap: () => context.push('/legal/terms'),
        ),
        _S(
          id: 'privacy-policy',
          icon: Icons.privacy_tip_rounded,
          color: const Color(0xFF30A46C),
          title: 'Chính sách quyền riêng tư',
          keywords: 'rieng tu privacy chinh sach',
          onTap: () => context.push('/legal/privacy'),
        ),
      ],
    ),
    if (session.isAdmin)
      _SettingGroup(
        id: 'admin',
        title: 'Quản trị',
        icon: Icons.admin_panel_settings_rounded,
        color: const Color(0xFF3E63DD),
        keywords: 'quan tri admin',
        items: [
          if (session.can(Perm.qtVaiTro) || session.can(Perm.qtNguoiDung))
            _S(
              id: 'admin-users',
              icon: Icons.admin_panel_settings_rounded,
              color: const Color(0xFF3E63DD),
              title: 'Phân quyền',
              subtitle: 'Người dùng, vai trò, quyền, khoá / mở khoá',
              keywords: 'nguoi dung & phan quyen quan tri admin vai tro role tao tai khoan',
              onTap: () => context.push('/admin'),
            ),
          if (session.can(Perm.qtGiaThiTruong))
            _S(
              id: 'admin-market',
              icon: Icons.price_change_rounded,
              color: const Color(0xFFD6409F),
              title: 'Giá thị trường',
              subtitle: 'Nhập giá vàng, xăng dầu theo công bố chính thức',
              keywords: 'nhap gia vang xang dau thi truong sjc petrolimex quan tri',
              onTap: () => context.push('/admin/market'),
            ),
          if (session.can(Perm.qtDiCho))
            _S(
              id: 'admin-grocery',
              icon: Icons.shopping_basket_rounded,
              color: const Color(0xFF30A46C),
              title: 'Nguồn giá Đi chợ',
              subtitle: 'Nguồn thu thập, chạy thử, kích hoạt, nhập CSV, duyệt giá',
              keywords: 'di cho nguon gia crawl thu thap sieu thi winmart csv quan tri',
              onTap: () => context.push('/admin/grocery'),
            ),
          if (session.can(Perm.qtBaoCao))
            _S(
              id: 'admin-reports',
              icon: Icons.flag_rounded,
              color: AppColors.warning,
              title: 'Báo cáo vi phạm',
              subtitle: 'Xử lý trong vòng 24 giờ',
              keywords: 'bao cao vi pham quan tri',
              onTap: () => context.push('/admin/reports'),
            ),
          if (session.can(Perm.qtChuoiDangBai))
            _S(
              id: 'admin-streaks',
              icon: Icons.local_fire_department_rounded,
              color: const Color(0xFFF76B15),
              title: 'Chuỗi đăng bài',
              subtitle: 'Xem chuỗi, lượt khôi phục, tính lại có ghi nhật ký',
              keywords: 'chuoi dang bai streak khoi phuc tinh lai quan tri',
              onTap: () => context.push('/admin/streaks'),
            ),
          if (session.can(Perm.qtNhatKy) || session.isAdmin)
            _S(
              id: 'admin-api-logs',
              icon: Icons.history_rounded,
              color: const Color(0xFF10B981),
              title: 'Nhật ký hệ thống & API',
              subtitle: 'Lịch sử gọi API, thời gian xử lý, lỗi, IP',
              keywords: 'nhat ky he thong log api audit system',
              onTap: () => context.push('/admin/logs'),
            ),
          if (session.can(Perm.qtNhatKy) || session.isAdmin)
            _S(
              id: 'admin-server-logs',
              icon: Icons.bug_report_rounded,
              color: const Color(0xFFDC2626),
              title: 'Log máy chủ',
              subtitle: 'File log lỗi: khởi động, tác vụ nền, CSDL',
              keywords: 'log he thong may chu loi file server error',
              onTap: () => context.push('/admin/system-logs'),
            ),
        ],
      ),
  ];
}

/// Thẻ Sáng / Tối / Tự động + màu nhấn (một nguồn với "Phong cách").
class _AppearanceCard extends ConsumerWidget {
  const _AppearanceCard();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final store = ref.watchTables(const [E.appSettings]);
    final settings = AppSettingsRec(store.all(E.appSettings).firstOrNull ?? {});
    void update(Map<String, dynamic> v) => store.put(E.appSettings, {...settings.m, ...v});
    final seed = hexColor(settings.primaryColor, AppColors.seeds.first);
    final homeStyle = ref.watch(homeStyleProvider);
    final styleAccentColor = homeStyle.isClassic ? null : presetAccent(homeStyle.preset, Theme.of(context).brightness == Brightness.dark);
    final scheme = Theme.of(context).colorScheme;
    return AppCard(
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
            'Màu nhấn',
            style: TextStyle(fontSize: 13, fontWeight: FontWeight.w600, color: scheme.onSurfaceVariant),
          ),
          // Màu nhấn: theo phong cách (preset) hoặc màu riêng — một nguồn với "Phong cách"
          if (styleAccentColor != null) ...[
            const SizedBox(height: 8),
            Wrap(
              spacing: 8,
              runSpacing: 4,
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
    );
  }
}

/// Trạng thái đồng bộ gọn: chỉ hiện khi cần chú ý (đang đồng bộ, chờ, lỗi, mất mạng, tắt tự động). Đã đồng bộ / chưa đăng nhập → ẩn.
class _CompactSync extends ConsumerWidget {
  const _CompactSync();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final sync = ref.watch(syncProvider);
    final quiet = sync.state == SyncState.localOnly || (sync.state == SyncState.idle && sync.autoSync && sync.pending == 0);
    return AnimatedSize(
      duration: const Duration(milliseconds: 260),
      curve: Curves.easeOutCubic,
      alignment: Alignment.topCenter,
      child: quiet
          ? const SizedBox(width: double.infinity)
          : Padding(
              padding: const EdgeInsets.only(bottom: 12),
              child: SyncBanner(sync: sync),
            ),
    );
  }
}

/// Khối các mục (một thẻ, chia dòng) — không lồng thẻ trong thẻ.
class _SettingsBlock extends StatelessWidget {
  const _SettingsBlock({super.key, required this.rows});
  final List<Widget> rows;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return AppCard(
      padding: const EdgeInsets.symmetric(vertical: 4),
      child: Column(
        children: [
          for (final (i, r) in rows.indexed) ...[if (i > 0) Divider(height: 1, indent: 62, color: scheme.outlineVariant.withValues(alpha: 0.35)), r],
        ],
      ),
    );
  }
}

/// Dòng điều hướng tới một nhóm ở trang chính.
class _GroupRow extends StatelessWidget {
  const _GroupRow(this.g);
  final _SettingGroup g;

  @override
  Widget build(BuildContext context) =>
      _SettingRow(_S(id: 'group-${g.id}', icon: g.icon, color: g.color, title: g.title, onTap: () => context.push(g.route ?? '/settings/g/${g.id}')));
}

/// Dòng kết quả tìm kiếm: tên ngắn + đường dẫn nhóm. Chỉ điều hướng, không bật công tắc.
class _HitRow extends StatelessWidget {
  const _HitRow(this.hit);
  final _Hit hit;

  @override
  Widget build(BuildContext context) {
    final (g, s) = hit;
    return _SettingRow(
      _S(
        id: 'hit-${s.id}',
        icon: s.icon,
        color: s.color,
        title: s.title,
        subtitle: [g.title, ?s.section].join(' › '),
        danger: s.danger,
        onTap: () => _openHit(context, hit),
      ),
    );
  }
}

/// Trang con của một nhóm cài đặt: các mục chia theo tiểu mục; `focus` → cuộn tới mục đó sau khi dựng xong và làm nổi nhẹ.
class SettingsGroupPage extends ConsumerStatefulWidget {
  const SettingsGroupPage({super.key, required this.id, this.focus});
  final String id;
  final String? focus;

  @override
  ConsumerState<SettingsGroupPage> createState() => _SettingsGroupPageState();
}

class _SettingsGroupPageState extends ConsumerState<SettingsGroupPage> {
  final _keys = <String, GlobalKey>{};
  String? _flash;

  @override
  void initState() {
    super.initState();
    final f = widget.focus;
    if (f != null) {
      // Đợi trang dựng + chuyển cảnh xong rồi mới cuộn (vị trí đã ổn định)
      WidgetsBinding.instance.addPostFrameCallback((_) async {
        await Future<void>.delayed(Duration(milliseconds: Motion.of(context) ? 120 : 320));
        final ctx = _keys[f]?.currentContext;
        if (!mounted || ctx == null || !ctx.mounted) return;
        await Scrollable.ensureVisible(ctx, duration: const Duration(milliseconds: 380), curve: Curves.easeOutCubic, alignment: 0.3);
        if (!mounted) return;
        setState(() => _flash = f);
        await Future<void>.delayed(const Duration(milliseconds: 1400));
        if (mounted) setState(() => _flash = null);
      });
    }
  }

  Widget _anchor(String id, Widget child) {
    final scheme = Theme.of(context).colorScheme;
    return AnimatedContainer(
      key: _keys.putIfAbsent(id, GlobalKey.new),
      duration: const Duration(milliseconds: 450),
      curve: Curves.easeOutCubic,
      decoration: BoxDecoration(
        color: _flash == id ? scheme.primary.withValues(alpha: 0.14) : scheme.primary.withValues(alpha: 0),
        borderRadius: BorderRadius.circular(14),
      ),
      child: child,
    );
  }

  @override
  Widget build(BuildContext context) {
    // Watch đúng nguồn dữ liệu các mục hiển thị; meta cục bộ → refresh bằng setState.
    ref.watchTables(const [E.appSettings, E.accounts]);
    ref.watch(sessionProvider);
    ref.watch(financeProvider);
    final groups = _settingGroups(context, ref, () {
      if (mounted) setState(() {});
    });
    final g = groups.where((g) => g.id == widget.id).firstOrNull;
    if (g == null) {
      return Scaffold(
        appBar: AppBar(title: const Text('Cài đặt')),
        body: const EmptyState(icon: Icons.lock_outline_rounded, title: 'Không có mục cài đặt này', subtitle: 'Có thể cần đăng nhập hoặc quyền phù hợp'),
      );
    }
    // Gom theo tiểu mục, giữ thứ tự xuất hiện
    final sections = <(String?, List<_S>)>[];
    for (final s in g.items.where((s) => !s.searchOnly)) {
      if (sections.isEmpty || sections.last.$1 != s.section) sections.add((s.section, []));
      sections.last.$2.add(s);
    }
    final children = <Widget>[];
    for (final (title, items) in sections) {
      if (title != null) children.add(_GroupTitle(title));
      if (children.isNotEmpty && title == null) children.add(const SizedBox(height: 12));
      var rows = <Widget>[];
      void flush() {
        if (rows.isNotEmpty) children.add(_SettingsBlock(rows: rows));
        rows = [];
      }

      for (final s in items) {
        if (s.builder != null) {
          flush();
          if (children.isNotEmpty && children.last is! _GroupTitle) children.add(const SizedBox(height: 12));
          children.add(_anchor(s.id, Builder(builder: s.builder!)));
        } else {
          rows.add(_anchor(s.id, _SettingRow(s)));
        }
      }
      flush();
    }
    return Scaffold(
      appBar: AppBar(title: Text(g.title)),
      body: ListView(
        // Cần cuộn tới một mục: dựng cả khối nằm ngoài màn, nếu không thì chưa có vị trí để cuộn.
        cacheExtent: widget.focus == null ? null : 3000,
        padding: const EdgeInsets.fromLTRB(16, 8, 16, 32),
        children: children,
      ),
    );
  }
}
