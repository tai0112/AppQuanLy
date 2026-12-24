// Map V6 — giao diện chia sẻ vị trí trực tiếp: bảng bắt đầu (người nhận, độ chính xác, thời hạn, chạy nền — rồi mới xác nhận),
// thanh "Đang chia sẻ" luôn hiện ở mọi màn (thời gian còn lại + Dừng), dải trong phòng chat cho người nhận ("Cập nhật lần cuối …" /
// "Tạm dừng"), màn bản đồ vị trí trực tiếp (lớp bạn bè, tách khỏi bản đồ chi tiêu cá nhân).
import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:latlong2/latlong.dart' show LatLng;

import '../../core/theme.dart' show kSheetAnim;
import '../../core/ui.dart';
import '../../data/api.dart';
import '../../data/map/live_share.dart';
import '../../data/map/map_tiles.dart';
import '../../data/map/shared_places.dart' show PlacePrecision;
import '../../providers.dart';
import '../relationship_action.dart' show friendsProvider;
import 'map_base.dart';

// ───────────────────────────── Bảng bắt đầu

/// Mở bảng bắt đầu chia sẻ. [conversation] = chia sẻ với cả phòng; không có → chọn bạn bè ([friends] cho test, null = tải danh sách).
/// Trả về true khi đã bắt đầu.
Future<bool> showLiveShareStartSheet(BuildContext context, WidgetRef ref, {Map<String, dynamic>? conversation, List<Map<String, dynamic>>? friends}) async {
  final ok = await showModalBottomSheet<bool>(
    context: context,
    showDragHandle: true,
    useSafeArea: true,
    isScrollControlled: true,
    sheetAnimationStyle: kSheetAnim,
    builder: (_) => LiveShareStartSheet(conversation: conversation, friends: friends),
  );
  return ok == true;
}

class LiveShareStartSheet extends ConsumerStatefulWidget {
  const LiveShareStartSheet({super.key, this.conversation, this.friends});
  final Map<String, dynamic>? conversation;
  final List<Map<String, dynamic>>? friends;

  @override
  ConsumerState<LiveShareStartSheet> createState() => _LiveShareStartSheetState();
}

class _LiveShareStartSheetState extends ConsumerState<LiveShareStartSheet> {
  LiveShareConfig? config;
  String? loadError;
  List<Map<String, dynamic>>? friends;
  final picked = <String>{};
  int precision = PlacePrecision.exact;
  int? minutes;
  bool background = false;
  bool busy = false;
  String? error;

  /// Đặt khi đã bấm Bắt đầu mà chưa thành công — đóng bảng lúc này là huỷ.
  LiveShareController? _pendingStart;

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    final c = _pendingStart;
    // Đóng bảng khi máy chủ chưa trả lời (hoặc vừa lỗi mạng): phản hồi muộn không được tự bật chia sẻ, phiên lỡ tạo thì dừng.
    if (c != null) scheduleMicrotask(c.cancelStart);
    super.dispose();
  }

  Future<void> _load() async {
    final ctl = ref.read(liveShareControllerProvider);
    try {
      final c = await ctl.loadConfig();
      final f = widget.conversation != null ? null : (widget.friends ?? await ref.read(friendsProvider).ensureFriends());
      if (!mounted) return;
      setState(() {
        config = c;
        friends = f;
        minutes = c.durations.isEmpty ? null : c.durations.first; // mặc định thời hạn ngắn nhất
        loadError = null;
      });
    } catch (e) {
      if (mounted) setState(() => loadError = e is ApiException ? e.message : 'Không tải được cấu hình chia sẻ vị trí');
    }
  }

  String get _roomLabel {
    final c = widget.conversation!;
    if (c['type'] == 2) return c['name'] as String? ?? 'Nhóm';
    final me = ref.read(sessionProvider).userId;
    final other = ((c['members'] as List?) ?? const []).cast<Map>().where((m) => m['id'] != me).firstOrNull;
    return other?['displayName'] as String? ?? 'Cuộc trò chuyện';
  }

  int get _roomCount => (((widget.conversation?['members'] as List?) ?? const []).length - 1).clamp(0, 9999);

  Future<void> _start() async {
    final c = config;
    final m = minutes;
    if (c == null || m == null || busy) return;
    if (widget.conversation == null && picked.isEmpty) {
      setState(() => error = 'Chọn ít nhất một người bạn');
      return;
    }
    setState(() {
      busy = true;
      error = null;
    });
    final ctl = ref.read(liveShareControllerProvider);
    _pendingStart = ctl;
    final err = await ctl.start(
      conversationId: widget.conversation?['id'] as String?,
      recipientIds: picked.toList(),
      precision: precision,
      minutes: m,
      background: background,
    );
    if (!mounted) return;
    if (err == null) {
      _pendingStart = null;
      Navigator.pop(context, true);
      showToast(context, 'Đang chia sẻ vị trí ${liveDurationLabel(m)}');
    } else {
      setState(() {
        busy = false;
        error = err;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final c = config;
    final ctl = ref.read(liveShareControllerProvider);
    final small = TextStyle(fontSize: 12, color: scheme.onSurfaceVariant);
    if (loadError != null) {
      return SafeArea(
        child: EmptyState(
          icon: Icons.cloud_off_rounded,
          title: 'Không mở được chia sẻ vị trí',
          subtitle: loadError,
          action: TextButton(onPressed: _load, child: const Text('Thử lại')),
        ),
      );
    }
    if (c == null) return const SizedBox(height: 220, child: Center(child: CircularProgressIndicator()));
    if (!c.enabled) {
      return const SafeArea(
        child: EmptyState(icon: Icons.location_disabled_rounded, title: 'Chia sẻ vị trí trực tiếp đang tạm tắt', subtitle: 'Vui lòng thử lại sau.'),
      );
    }
    final bgSupported = c.backgroundAllowed && liveBackgroundSupported(ctl.platform);
    final bgHint = switch (ctl.platform) {
      LivePlatform.android => 'Trong lúc chia sẻ sẽ có thông báo cố định "LinTin đang chia sẻ vị trí". Tắt: chỉ cập nhật khi đang mở LinTin.',
      LivePlatform.ios => 'Thanh trạng thái hiện biểu tượng vị trí màu xanh trong lúc chia sẻ. Tắt: chỉ cập nhật khi đang mở LinTin.',
      _ => 'Thiết bị / trình duyệt này không hỗ trợ cập nhật khi thoát ứng dụng.',
    };
    Widget section(String t) => Padding(
      padding: const EdgeInsets.only(top: 14, bottom: 6),
      child: Text(t, style: const TextStyle(fontWeight: FontWeight.w800)),
    );
    return FormSheetBody(
      action: FilledButton.icon(
        key: const ValueKey('live-start'),
        onPressed: busy ? null : _start,
        icon: busy ? const SizedBox.square(dimension: 18, child: CircularProgressIndicator(strokeWidth: 2)) : const Icon(Icons.share_location_rounded),
        label: const Text('Bắt đầu chia sẻ'),
      ),
      children: [
        const Text('Chia sẻ vị trí trực tiếp', style: TextStyle(fontWeight: FontWeight.w800, fontSize: 18)),
        const SizedBox(height: 4),
        Text(
          'Người nhận thấy vị trí MỚI NHẤT của bạn tới khi hết hạn hoặc bạn bấm Dừng. LinTin không lưu đường đi. '
          'Người nhận có thể đã xem hoặc chụp màn hình trước khi bạn dừng.',
          style: small,
        ),
        section('Người nhận'),
        if (widget.conversation != null)
          ListTile(
            key: const ValueKey('live-recipient-room'),
            contentPadding: EdgeInsets.zero,
            leading: Icon(widget.conversation!['type'] == 2 ? Icons.groups_rounded : Icons.person_rounded, color: scheme.primary),
            title: Text(_roomLabel, maxLines: 2, overflow: TextOverflow.ellipsis),
            subtitle: Text(widget.conversation!['type'] == 2 ? 'Thành viên hiện tại của nhóm ($_roomCount người, trừ người có chặn)' : 'Cuộc trò chuyện riêng'),
          )
        else if ((friends ?? const []).isEmpty)
          Text('Bạn chưa có bạn bè nào để chia sẻ.', style: small)
        else
          ConstrainedBox(
            constraints: const BoxConstraints(maxHeight: 260),
            child: ListView(
              shrinkWrap: true,
              children: [
                for (final f in friends!)
                  CheckboxListTile(
                    key: ValueKey('live-friend:${f['id']}'),
                    dense: true,
                    contentPadding: EdgeInsets.zero,
                    value: picked.contains(f['id']),
                    title: Text(f['displayName'] as String? ?? '', maxLines: 1, overflow: TextOverflow.ellipsis),
                    onChanged: (v) => setState(() => v == true ? picked.add(f['id'] as String) : picked.remove(f['id'])),
                  ),
              ],
            ),
          ),
        section('Độ chính xác'),
        RadioGroup<int>(
          groupValue: precision,
          onChanged: (v) => setState(() => precision = v ?? precision),
          child: Column(
            children: [
              RadioListTile<int>(
                key: const ValueKey('live-prec:1'),
                contentPadding: EdgeInsets.zero,
                value: PlacePrecision.exact,
                title: const Text('Chính xác'),
                subtitle: const Text('Vị trí theo GPS'),
              ),
              RadioListTile<int>(
                key: const ValueKey('live-prec:2'),
                contentPadding: EdgeInsets.zero,
                value: PlacePrecision.approximate,
                title: const Text('Gần đúng (~1 km)'),
                subtitle: const Text('Làm tròn trên máy chủ, tiết kiệm pin hơn'),
              ),
            ],
          ),
        ),
        section('Thời hạn'),
        Wrap(
          spacing: 8,
          runSpacing: 6,
          children: [
            for (final d in c.durations)
              ChoiceChip(
                key: ValueKey('live-dur:$d'),
                label: Text(liveDurationLabel(d)),
                selected: minutes == d,
                onSelected: (_) => setState(() => minutes = d),
              ),
          ],
        ),
        const SizedBox(height: 8),
        SwitchListTile(
          key: const ValueKey('live-bg'),
          contentPadding: EdgeInsets.zero,
          value: background && bgSupported,
          onChanged: bgSupported ? (v) => setState(() => background = v) : null,
          title: const Text('Tiếp tục cập nhật khi thoát app'),
          subtitle: Text(bgHint),
        ),
        if (error != null)
          Padding(
            padding: const EdgeInsets.only(top: 8),
            child: Text(
              error!,
              key: const ValueKey('live-error'),
              style: TextStyle(color: scheme.error),
            ),
          ),
      ],
    );
  }
}

// ───────────────────────────── Thanh "Đang chia sẻ" (mọi màn)

/// Bọc toàn app (MaterialApp.builder): khi có phiên / yêu cầu dừng chờ gửi / thông báo kết thúc → thanh trạng thái phía trên.
/// Không có gì → trả nguyên [child] (không tốn gì thêm).
class LiveShareSenderShell extends ConsumerWidget {
  const LiveShareSenderShell({super.key, required this.child});
  final Widget child;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final ctl = ref.watch(liveShareControllerProvider);
    // Tạo sẵn kho người nhận (không theo dõi → không dựng lại cả app): nhận LiveShareUpdated ngay từ đầu phiên.
    ref.read(liveSharesProvider);
    final show = ctl.state != LiveSendState.idle || ctl.endedNote != null || ctl.stopUnconfirmedAfterSignOut;
    if (!show) return child;
    return Column(
      children: [
        LiveShareSenderBar(controller: ctl),
        Expanded(
          child: MediaQuery.removePadding(context: context, removeTop: true, child: child),
        ),
      ],
    );
  }
}

class LiveShareSenderBar extends StatefulWidget {
  const LiveShareSenderBar({super.key, required this.controller});
  final LiveShareController controller;

  @override
  State<LiveShareSenderBar> createState() => _LiveShareSenderBarState();
}

class _LiveShareSenderBarState extends State<LiveShareSenderBar> {
  Timer? _t;

  @override
  void initState() {
    super.initState();
    // Đếm ngược theo phút: dựng lại 15 giây / lần (nhẹ), chỉ khi thanh đang hiện.
    _t = Timer.periodic(const Duration(seconds: 15), (_) {
      if (mounted) setState(() {});
    });
  }

  @override
  void dispose() {
    _t?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final ctl = widget.controller;
    final scheme = Theme.of(context).colorScheme;
    // Vừa đăng xuất / đổi tài khoản khi máy chủ chưa xác nhận dừng (MAP-02): cảnh báo ở mọi màn kể cả màn đăng nhập, tới khi Đóng / có xác nhận
    // / phiên hết hạn / có người đăng nhập.
    final unconfirmed = ctl.state == LiveSendState.idle && ctl.endedNote == null && ctl.stopUnconfirmedAfterSignOut;
    final (Color bg, Color fg) = switch (ctl.state) {
      LiveSendState.sharing => (scheme.primaryContainer, scheme.onPrimaryContainer),
      LiveSendState.stopping => (scheme.errorContainer, scheme.onErrorContainer),
      _ when unconfirmed => (scheme.errorContainer, scheme.onErrorContainer),
      _ => (scheme.surfaceContainerHighest, scheme.onSurface),
    };
    final String title;
    String? sub;
    Widget? action;
    switch (ctl.state) {
      case LiveSendState.sharing:
        title = 'Đang chia sẻ vị trí · ${liveRemainingLabel(ctl.remaining)}';
        sub = switch (ctl.issue) {
          LiveSendIssue.gpsOff => 'GPS đang tắt — người nhận thấy "Tạm dừng". Bật GPS để tiếp tục.',
          LiveSendIssue.permissionDenied => 'Không có quyền vị trí — người nhận thấy "Tạm dừng".',
          LiveSendIssue.offline => 'Mất mạng — vị trí chưa gửi được (không gửi lại vị trí cũ).',
          LiveSendIssue.backgroundUnavailable => 'Không chạy nền được — chỉ cập nhật khi đang mở LinTin.',
          LiveSendIssue.inBackground => 'Đã tạm dừng khi thoát ứng dụng.',
          LiveSendIssue.none =>
            ctl.backgroundActive
                ? 'Tiếp tục cập nhật khi thoát app${ctl.active?.approximate == true ? ' · gần đúng ~1 km' : ''}'
                : 'Chỉ cập nhật khi đang mở LinTin${ctl.active?.approximate == true ? ' · gần đúng ~1 km' : ''}',
        };
        action = FilledButton.tonal(
          key: const ValueKey('live-stop'),
          style: FilledButton.styleFrom(visualDensity: VisualDensity.compact),
          onPressed: () => unawaited(ctl.stop()),
          child: const Text('Dừng'),
        );
      case LiveSendState.stopping:
        title = 'Đã dừng lấy vị trí trên máy';
        sub = 'Máy chủ chưa xác nhận dừng — sẽ tự gửi lại yêu cầu dừng khi có mạng.';
        action = TextButton(key: const ValueKey('live-retry-stop'), onPressed: () => unawaited(ctl.flushPendingStop()), child: const Text('Thử lại'));
      case LiveSendState.idle when unconfirmed:
        title = LiveShareController.signOutWarningTitle;
        sub = LiveShareController.signOutWarningBody;
        action = TextButton(key: const ValueKey('live-dismiss'), onPressed: ctl.dismissNote, child: const Text('Đóng'));
      case LiveSendState.ended:
      case LiveSendState.idle:
        title = ctl.endedNote ?? 'Đã dừng chia sẻ vị trí';
        // Thanh nằm NGOÀI Navigator (MaterialApp.builder) → không có Overlay: không dùng Tooltip / IconButton có tooltip.
        action = TextButton(key: const ValueKey('live-dismiss'), onPressed: ctl.dismissNote, child: const Text('Đóng'));
    }
    final icon = Icon(ctl.state == LiveSendState.sharing ? Icons.share_location_rounded : Icons.location_off_rounded, color: fg);
    final texts = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        Text(
          title,
          key: const ValueKey('live-sender-title'),
          style: TextStyle(color: fg, fontWeight: FontWeight.w800),
        ),
        if (sub != null)
          Text(
            sub,
            key: const ValueKey('live-sender-sub'),
            style: TextStyle(color: fg, fontSize: 12),
          ),
      ],
    );
    final mq = MediaQuery.of(context);
    // Màn hẹp / chữ lớn: nút xuống dòng riêng (không bóp chữ thành cột hẹp); thanh tối đa ~1/3 màn, dư thì cuộn.
    final narrow = mq.size.width < 360 || mq.textScaler.scale(10) > 13;
    final Widget body = narrow
        ? Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  icon,
                  const SizedBox(width: 10),
                  Expanded(child: texts),
                ],
              ),
              Align(alignment: AlignmentDirectional.centerEnd, child: action),
            ],
          )
        : Row(
            children: [
              icon,
              const SizedBox(width: 10),
              Expanded(child: texts),
              const SizedBox(width: 6),
              action,
            ],
          );
    return Material(
      key: const ValueKey('live-sender-bar'),
      color: bg,
      child: SafeArea(
        bottom: false,
        child: Semantics(
          liveRegion: true,
          child: ConstrainedBox(
            constraints: BoxConstraints(maxHeight: mq.size.height * 0.34),
            child: SingleChildScrollView(padding: const EdgeInsets.fromLTRB(12, 6, 8, 6), child: body),
          ),
        ),
      ),
    );
  }
}

// ───────────────────────────── Người nhận: dải trong phòng chat

/// Dải trên đầu phòng chat: ai đang chia sẻ vị trí trực tiếp với mình trong phòng này + trạng thái ("Cập nhật lần cuối …" / "Tạm dừng").
/// Không có phiên nào → không chiếm chỗ.
class LiveShareRoomStrip extends ConsumerStatefulWidget {
  const LiveShareRoomStrip({super.key, required this.conversationId, this.directOwners = const {}});
  final String conversationId;

  /// Phòng 1-1: người kia — hiện cả phiên "bạn bè chọn riêng" của họ có mình.
  final Set<String> directOwners;

  @override
  ConsumerState<LiveShareRoomStrip> createState() => _LiveShareRoomStripState();
}

class _LiveShareRoomStripState extends ConsumerState<LiveShareRoomStrip> {
  int _gen = -1;
  Timer? _t;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => _load());
  }

  @override
  void dispose() {
    _t?.cancel();
    super.dispose();
  }

  Future<void> _load() async {
    if (!mounted) return;
    final store = ref.read(liveSharesProvider);
    _gen = store.generation;
    try {
      await store.load(conversationId: widget.conversationId, directOwners: widget.directOwners);
    } catch (_) {
      // Offline / mất quyền: không hiện gì (không hiện dữ liệu cũ).
    }
  }

  @override
  Widget build(BuildContext context) {
    final store = ref.watch(liveSharesProvider);
    if (_gen >= 0 && store.generation != _gen) {
      _gen = store.generation;
      WidgetsBinding.instance.addPostFrameCallback((_) => _load());
    }
    final list = store.visible(conversationId: widget.conversationId);
    // Trạng thái theo thời gian ("x phút trước", hết hạn) → dựng lại 30 giây / lần khi có phiên.
    if (list.isEmpty) {
      _t?.cancel();
      _t = null;
    } else {
      _t ??= Timer.periodic(const Duration(seconds: 30), (_) {
        if (mounted) setState(() {});
      });
    }
    final scheme = Theme.of(context).colorScheme;
    final content = list.isEmpty
        ? const SizedBox(width: double.infinity)
        : Material(
            key: const ValueKey('live-room-strip'),
            color: scheme.secondaryContainer,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                for (final s in list.take(3))
                  ListTile(
                    key: ValueKey('live-room:${s.id}'),
                    dense: true,
                    leading: Icon(Icons.share_location_rounded, color: scheme.onSecondaryContainer),
                    title: Text(
                      '${s.ownerName} đang chia sẻ vị trí',
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(color: scheme.onSecondaryContainer, fontWeight: FontWeight.w700),
                    ),
                    subtitle: Text(
                      liveViewerStatus(s, store.now()).label,
                      key: ValueKey('live-status:${s.id}'),
                      style: TextStyle(color: scheme.onSecondaryContainer),
                    ),
                    trailing: TextButton(
                      onPressed: () => openLiveMap(context, conversationId: widget.conversationId, directOwners: widget.directOwners, focus: s.id),
                      child: const Text('Xem'),
                    ),
                  ),
              ],
            ),
          );
    // Giảm chuyển động: hiện / ẩn ngay (AnimatedSize thời lượng 0 tự làm bẩn layout của chính nó).
    if (MediaQuery.of(context).disableAnimations) return content;
    return AnimatedSize(duration: const Duration(milliseconds: 280), curve: Curves.easeOutCubic, alignment: Alignment.topCenter, child: content);
  }
}

// ───────────────────────────── Bản đồ vị trí trực tiếp (lớp bạn bè)

Future<void> openLiveMap(BuildContext context, {String? conversationId, Set<String> directOwners = const {}, String? focus}) => Navigator.of(context).push(
  MaterialPageRoute(
    builder: (_) => LiveMapPage(conversationId: conversationId, directOwners: directOwners, focus: focus),
  ),
);

/// Vị trí trực tiếp người khác đang chia sẻ với mình — màn riêng (không trộn với bản đồ chi tiêu cá nhân hay ghim tĩnh).
class LiveMapPage extends ConsumerStatefulWidget {
  const LiveMapPage({super.key, this.conversationId, this.directOwners = const {}, this.focus});
  final String? conversationId;
  final Set<String> directOwners;
  final String? focus;

  @override
  ConsumerState<LiveMapPage> createState() => _LiveMapPageState();
}

class _LiveMapPageState extends ConsumerState<LiveMapPage> {
  final ctrl = MapController();
  bool loading = true;
  String? error;
  int _gen = -1;

  /// Lượt dữ liệu ([LiveSharesStore.generation]) đã tải xong — chỉ khi đó "không thấy phiên" mới có nghĩa là đã hết.
  int _loadedGen = -1;
  Timer? _t;
  late String? selected = widget.focus;

  @override
  void initState() {
    super.initState();
    _t = Timer.periodic(const Duration(seconds: 30), (_) {
      if (mounted) setState(() {});
    });
    WidgetsBinding.instance.addPostFrameCallback((_) => _load());
  }

  @override
  void dispose() {
    _t?.cancel();
    ctrl.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    if (!mounted) return;
    final store = ref.read(liveSharesProvider);
    _gen = store.generation;
    try {
      final gen = store.generation;
      final list = await store.load(conversationId: widget.conversationId, directOwners: widget.directOwners);
      if (!mounted) return;
      setState(() {
        error = null;
        if (_loadedGen < 0) selected ??= list.where((s) => s.hasPoint).firstOrNull?.id;
        if (gen == store.generation) _loadedGen = gen;
      });
    } catch (e) {
      if (mounted) setState(() => error = e is ApiException ? e.message : 'Không tải được vị trí trực tiếp');
    } finally {
      if (mounted) setState(() => loading = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final store = ref.watch(liveSharesProvider);
    if (_gen >= 0 && store.generation != _gen) {
      _gen = store.generation;
      WidgetsBinding.instance.addPostFrameCallback((_) => _load());
    }
    final scheme = Theme.of(context).colorScheme;
    final all = store.visible(conversationId: widget.conversationId);
    final withPoint = [
      for (final s in all)
        if (s.hasPoint) s,
    ];
    // Phiên đang chọn đã kết thúc / mất quyền → bỏ chọn, không lặng lẽ chuyển dấu chọn sang người khác.
    if (selected != null && _loadedGen == store.generation && !all.any((s) => s.id == selected)) selected = null;
    final tilesOn = MapTileConfig.enabled(ref.read(storeProvider)) && !TileClient.shared.tripped;
    final focus = withPoint.where((s) => s.id == selected).firstOrNull ?? withPoint.firstOrNull;
    Widget body;
    if (error != null && all.isEmpty) {
      body = EmptyState(
        icon: Icons.cloud_off_rounded,
        title: 'Không tải được vị trí trực tiếp',
        subtitle: error,
        action: TextButton(onPressed: _load, child: const Text('Thử lại')),
      );
    } else if (loading && all.isEmpty) {
      body = const Center(child: CircularProgressIndicator());
    } else if (all.isEmpty) {
      body = const EmptyState(
        icon: Icons.location_searching_rounded,
        title: 'Chưa có ai chia sẻ vị trí trực tiếp với bạn',
        subtitle: 'Khi bạn bè bắt đầu chia sẻ (15 phút, 1 giờ hoặc 8 giờ), vị trí mới nhất của họ hiện ở đây.',
      );
    } else {
      body = Column(
        children: [
          if (focus != null)
            Expanded(
              flex: 5,
              child: LhtMapView(
                controller: ctrl,
                tilesOn: tilesOn,
                options: MapOptions(
                  initialCenter: LatLng(focus.lat!, focus.lng!),
                  initialZoom: focus.approximate ? 13 : 15,
                  minZoom: 3,
                  maxZoom: 18,
                  interactionOptions: const InteractionOptions(flags: InteractiveFlag.all & ~InteractiveFlag.rotate),
                ),
                children: [
                  CircleLayer(
                    circles: [
                      for (final s in withPoint)
                        if (s.approximate)
                          CircleMarker(
                            point: LatLng(s.lat!, s.lng!),
                            radius: 700,
                            useRadiusInMeter: true,
                            color: scheme.secondary.withValues(alpha: 0.16),
                            borderColor: scheme.secondary,
                            borderStrokeWidth: 2,
                          ),
                    ],
                  ),
                  MarkerLayer(
                    markers: [
                      for (final s in withPoint)
                        if (!s.approximate)
                          Marker(
                            point: LatLng(s.lat!, s.lng!),
                            width: 40,
                            height: 40,
                            alignment: Alignment.topCenter,
                            child: Semantics(
                              label: '${s.ownerName}: ${liveViewerStatus(s, store.now()).label}',
                              button: true,
                              child: GestureDetector(
                                onTap: () => setState(() => selected = s.id),
                                child: Icon(
                                  Icons.person_pin_circle_rounded,
                                  size: selected == s.id ? 40 : 34,
                                  color: liveViewerStatus(s, store.now()).state == LiveViewerState.live ? scheme.primary : scheme.outline,
                                ),
                              ),
                            ),
                          ),
                    ],
                  ),
                ],
              ),
            ),
          Expanded(
            flex: 4,
            child: ListView(
              padding: const EdgeInsets.fromLTRB(8, 4, 8, 24),
              children: [
                for (final s in all)
                  ListTile(
                    key: ValueKey('live-item:${s.id}'),
                    selected: s.id == selected,
                    leading: Icon(
                      Icons.share_location_rounded,
                      color: liveViewerStatus(s, store.now()).state == LiveViewerState.live ? scheme.primary : scheme.outline,
                    ),
                    title: Text(s.ownerName, maxLines: 1, overflow: TextOverflow.ellipsis),
                    subtitle: Text(
                      [
                        liveViewerStatus(s, store.now()).label,
                        if (s.approximate) 'gần đúng ~1 km',
                        'đến ${TimeOfDay.fromDateTime(s.expiresLocal()).format(context)}',
                      ].join(' · '),
                    ),
                    onTap: s.hasPoint
                        ? () {
                            setState(() => selected = s.id);
                            ctrl.move(LatLng(s.lat!, s.lng!), s.approximate ? 13 : 15);
                          }
                        : null,
                  ),
              ],
            ),
          ),
        ],
      );
    }
    return Scaffold(
      appBar: AppBar(
        title: const Text('Vị trí trực tiếp'),
        actions: [IconButton(tooltip: 'Tải lại', onPressed: _load, icon: const Icon(Icons.refresh_rounded))],
      ),
      body: Column(
        children: [
          Material(
            color: scheme.surfaceContainerHigh,
            child: Padding(
              padding: const EdgeInsets.fromLTRB(14, 8, 14, 8),
              child: Text(
                'Chỉ vị trí mới nhất người khác đang chủ động chia sẻ với bạn, tới khi họ dừng hoặc hết hạn. Không có đường đi, '
                'không trộn với bản đồ chi tiêu của bạn.',
                style: TextStyle(fontSize: 12, color: scheme.onSurfaceVariant),
              ),
            ),
          ),
          Expanded(child: body),
        ],
      ),
    );
  }
}
