// Map V5 — giao diện địa điểm chia sẻ: chọn & gửi ghim tĩnh / điểm hẹn / bình chọn từ phòng chat, thẻ hiển thị trong chat,
// danh sách "Địa điểm chung" của nhóm, check-in gắn bài, bản đồ bạn bè và màn xem một điểm.
// Mọi dữ liệu là do người dùng tự chọn để gửi (nơi quen / chạm bản đồ / vị trí hiện tại một lần khi bấm). Không chia sẻ trực tiếp,
// không GPS nền, không gợi ý từ lịch sử chi tiêu. Điểm nằm trong vùng riêng tư (V4) bị chặn trước khi gửi.
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:latlong2/latlong.dart' show LatLng;

import '../../core/format.dart';
import '../../core/motion.dart';
import '../../core/theme.dart';
import '../../core/ui.dart';
import '../../data/api.dart';
import '../../data/local_store.dart' show E, newId;
import '../../data/map/favorite_places.dart';
import '../../data/map/map_tiles.dart';
import '../../data/map/regions.dart';
import '../../data/map/shared_places.dart';
import '../../data/map/trip_share.dart' show PrivateZones, PrivateZonesRepo;
import '../../providers.dart';
import 'live_share_ui.dart';
import 'location_picker.dart';
import 'map_base.dart';

String _err(Object e) => e is ApiException ? e.message : 'Không thực hiện được, thử lại sau';

IconData sharedKindIcon(int kind) => switch (kind) {
  SharedKind.meeting => Icons.event_available_rounded,
  SharedKind.vote => Icons.how_to_vote_rounded,
  SharedKind.checkIn => Icons.where_to_vote_rounded,
  SharedKind.groupPlace => Icons.bookmark_rounded,
  _ => Icons.place_rounded,
};

/// Vùng riêng tư của hồ sơ đang dùng (V4, chỉ trên máy).
PrivateZones currentPrivateZones(WidgetRef ref) {
  final store = ref.read(storeProvider);
  final uid = ref.read(sessionProvider).userId;
  return privateZonesOf(FavoritePlacesRepo(store, uid), RegionsRepo(store, uid), PrivateZonesRepo(store, uid).regionIds());
}

/// Chọn một địa điểm để chia sẻ: nơi quen, chạm bản đồ, hoặc vị trí hiện tại (xin quyền / lấy một lần khi bấm).
/// Không gợi ý địa điểm từ lịch sử giao dịch.
Future<PlaceDraft?> pickPlaceToShare(BuildContext context, {PlaceDraft? initial, CurrentLocationFetcher? fetchCurrent}) async {
  final r = await showLocationPicker(
    context,
    name: initial?.name,
    lat: initial?.lat,
    lng: initial?.lng,
    includeHistory: false,
    fetchCurrent: fetchCurrent,
    title: 'Chọn địa điểm chia sẻ',
  );
  if (r == null) return null;
  return PlaceDraft(name: r.name, lat: r.lat, lng: r.lng, precision: initial?.precision ?? PlacePrecision.exact);
}

// ───────────────────────────── Lối vào từ phòng chat

/// Bảng "Chia sẻ địa điểm" trong phòng chat. Trả về tin nhắn máy chủ vừa tạo (để phòng chat hiện ngay) hoặc null.
Future<Map<String, dynamic>?> showShareLocationMenu(BuildContext context, WidgetRef ref, Map<String, dynamic> conversation) async {
  final isGroup = conversation['type'] == 2;
  final pick = await showModalBottomSheet<String>(
    context: context,
    showDragHandle: true,
    useSafeArea: true,
    isScrollControlled: true,
    sheetAnimationStyle: kSheetAnim,
    builder: (c) {
      final scheme = Theme.of(c).colorScheme;
      Widget tile(String v, IconData icon, String title, String sub) => ListTile(
        key: ValueKey('share-menu:$v'),
        leading: Icon(icon, color: scheme.primary),
        title: Text(title, style: const TextStyle(fontWeight: FontWeight.w700)),
        subtitle: Text(sub),
        onTap: () => Navigator.pop(c, v),
      );
      return SafeArea(
        child: ListView(
          shrinkWrap: true,
          padding: const EdgeInsets.fromLTRB(4, 0, 4, 12),
          children: [
            const Padding(
              padding: EdgeInsets.fromLTRB(16, 0, 16, 4),
              child: Text('Chia sẻ địa điểm', style: TextStyle(fontWeight: FontWeight.w800, fontSize: 16)),
            ),
            tile('pin', Icons.place_rounded, 'Gửi ghim vị trí', 'Một điểm cố định do bạn chọn'),
            tile('live', Icons.share_location_rounded, 'Chia sẻ vị trí trực tiếp', '15 phút / 1 giờ / 8 giờ · dừng bất cứ lúc nào'),
            tile('meeting', Icons.event_available_rounded, 'Tạo điểm hẹn', 'Địa điểm + thời gian cho ${isGroup ? 'nhóm' : 'hai người'}'),
            tile('vote', Icons.how_to_vote_rounded, 'Bình chọn địa điểm', 'Mỗi người một phiếu, đổi được'),
            tile('places', Icons.bookmarks_rounded, 'Địa điểm chung', 'Danh sách nơi chung của cuộc trò chuyện'),
            tile('friends', Icons.people_alt_rounded, 'Bản đồ bạn bè', 'Chỉ nơi bạn bè đã chủ động chia sẻ'),
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
              child: Text(
                'Ghim / điểm hẹn / bình chọn là địa điểm tĩnh bạn tự chọn, không lấy từ lịch sử chi tiêu. Vị trí trực tiếp chỉ chạy khi '
                'bạn bắt đầu, có thời hạn và nút Dừng. Người nhận có thể đã xem hoặc chụp màn hình trước khi bạn thu hồi.',
                style: TextStyle(fontSize: 12, color: scheme.onSurfaceVariant),
              ),
            ),
          ],
        ),
      );
    },
  );
  if (pick == null || !context.mounted) return null;
  switch (pick) {
    case 'places':
      await Navigator.of(context).push(MaterialPageRoute(builder: (_) => GroupPlacesPage(conversation: conversation)));
      return null;
    case 'friends':
      await openFriendMap(context);
      return null;
    case 'live':
      await showLiveShareStartSheet(context, ref, conversation: conversation);
      return null;
  }
  final kind = switch (pick) {
    'meeting' => SharedKind.meeting,
    'vote' => SharedKind.vote,
    _ => SharedKind.pin,
  };
  return Navigator.of(context).push<Map<String, dynamic>>(
    MaterialPageRoute(
      fullscreenDialog: true,
      builder: (_) => SharePlaceComposePage(kind: kind, conversation: conversation),
    ),
  );
}

// ───────────────────────────── Soạn & gửi

/// Màn soạn: chọn địa điểm, mức chính xác, (thời gian / các lựa chọn), xem trước người nhận + nội dung, rồi mới gửi.
/// [conversation] cho ghim / điểm hẹn / bình chọn / địa điểm chung; [postId] cho check-in.
class SharePlaceComposePage extends ConsumerStatefulWidget {
  const SharePlaceComposePage({super.key, required this.kind, this.conversation, this.postId, this.initial, this.fetchCurrent});
  final int kind;
  final Map<String, dynamic>? conversation;
  final String? postId;
  final PlaceDraft? initial;

  /// Test thay bằng bản giả (không gọi GPS thật).
  final CurrentLocationFetcher? fetchCurrent;

  @override
  ConsumerState<SharePlaceComposePage> createState() => _SharePlaceComposePageState();
}

class _SharePlaceComposePageState extends ConsumerState<SharePlaceComposePage> {
  late PlaceDraft? place = widget.initial;
  int precision = PlacePrecision.exact;
  final title = TextEditingController();
  final note = TextEditingController();
  DateTime? meetAt;
  final List<PlaceDraft> options = [];
  bool busy = false;
  String? error;

  /// Mã của ý định gửi hiện tại: giữ nguyên qua mọi lần thử lại (kể cả khi đã sửa nội dung), chỉ đổi khi chủ động gửi thêm bản mới
  /// hoặc máy chủ báo mã đã bị thu hồi. Chỉ sống cùng màn soạn — đóng màn / tắt app là mất, không ghi toạ độ xuống máy.
  String _sendId = newId();

  /// Nội dung của các lần gửi mà không biết máy chủ đã nhận hay chưa.
  final List<Map<String, dynamic>> _unsure = [];

  /// Bản cũ máy chủ đã nhận từ lần gửi trước, khác nội dung đang soạn → chờ người dùng chọn.
  Map<String, dynamic>? _delivered;

  int get kind => widget.kind;
  bool get isVote => kind == SharedKind.vote;
  bool get isMeeting => kind == SharedKind.meeting;
  bool get needsCoord => kind == SharedKind.pin || kind == SharedKind.checkIn;

  @override
  void initState() {
    super.initState();
    precision = widget.initial?.precision ?? PlacePrecision.exact;
    if (isMeeting) {
      final n = DateTime.now().add(const Duration(days: 1));
      meetAt = DateTime(n.year, n.month, n.day, 19);
    }
  }

  @override
  void dispose() {
    title.dispose();
    note.dispose();
    super.dispose();
  }

  String get _heading => switch (kind) {
    SharedKind.meeting => 'Tạo điểm hẹn',
    SharedKind.vote => 'Bình chọn địa điểm',
    SharedKind.checkIn => 'Check-in bài viết',
    SharedKind.groupPlace => 'Thêm địa điểm chung',
    _ => 'Gửi ghim vị trí',
  };

  String get _recipients {
    final c = widget.conversation;
    if (c == null) return 'Người đang được xem bài viết (theo quyền xem hiện tại của bài)';
    final members = ((c['members'] as List?) ?? const []).length;
    final name = c['type'] == 2
        ? (c['name'] as String? ?? 'Nhóm')
        : (((c['members'] as List?) ?? const []).cast<Map>().where((m) => m['id'] != ref.read(sessionProvider).userId).firstOrNull?['displayName'] as String? ??
              'Cuộc trò chuyện');
    return '$name · $members thành viên hiện tại';
  }

  Future<void> _pick({int? optionIndex}) async {
    final init = optionIndex != null && optionIndex < options.length ? options[optionIndex] : (optionIndex == null ? place : null);
    final p = await pickPlaceToShare(context, initial: init, fetchCurrent: widget.fetchCurrent);
    if (p == null || !mounted) return;
    setState(() {
      error = null;
      if (optionIndex == null) {
        place = p;
      } else if (optionIndex < options.length) {
        options[optionIndex] = p;
      } else {
        options.add(p);
      }
    });
  }

  Future<void> _pickTime() async {
    final now = DateTime.now();
    final base = meetAt ?? now;
    final d = await showDatePicker(
      context: context,
      initialDate: base,
      firstDate: DateTime(now.year, now.month, now.day),
      lastDate: now.add(const Duration(days: 365)),
    );
    if (d == null || !mounted) return;
    final t = await showTimePicker(context: context, initialTime: TimeOfDay.fromDateTime(base));
    if (t == null || !mounted) return;
    setState(() => meetAt = DateTime(d.year, d.month, d.day, t.hour, t.minute));
  }

  /// Kiểm tra trên máy trước khi gửi (máy chủ kiểm lại). Trả câu lỗi hoặc null.
  String? _validate() {
    if ((isMeeting || isVote) && title.text.trim().isEmpty) return isVote ? 'Nhập câu hỏi bình chọn' : 'Nhập tên điểm hẹn';
    if (!isVote) {
      final p = place;
      if (p == null) return 'Chọn địa điểm';
      if (needsCoord && !p.hasCoord) return 'Chọn điểm trên bản đồ (ghim cần toạ độ)';
    }
    if (isMeeting && meetAt == null) return 'Chọn thời gian hẹn';
    if (isVote && options.length < 2) return 'Cần ít nhất 2 địa điểm để bình chọn';
    final zones = currentPrivateZones(ref);
    for (final d in [?place, ...options]) {
      final issue = privateZoneIssue(d.withPrecision(precision), zones);
      if (issue != null) return issue;
    }
    return null;
  }

  Future<void> _submit() async {
    if (busy) return; // chạm đúp trong cùng một khung hình: nút chưa kịp khoá
    final v = _validate();
    if (v != null) {
      setState(() => error = v);
      return;
    }
    setState(() {
      busy = true;
      error = null;
      _delivered = null;
    });
    final store = ref.read(sharedPlacesProvider);
    final p = (place ?? const PlaceDraft(name: '')).withPrecision(precision);
    final n = note.text.trim().isEmpty ? null : note.text.trim();
    final t = (isMeeting || isVote) ? title.text.trim() : null;
    final opts = [for (final o in options) o.withPrecision(precision)];
    final body = shareBody(kind, place: p, title: t, note: n, meetAt: meetAt, options: opts);
    try {
      final Map<String, dynamic> result;
      if (kind == SharedKind.checkIn) {
        result = (await store.setCheckIn(widget.postId!, p)).m;
      } else if (kind == SharedKind.groupPlace) {
        result = (await store.addGroupPlace(widget.conversation!['id'] as String, p, id: _sendId, note: n)).m;
      } else {
        result = await store.sendToRoom(widget.conversation!['id'] as String, kind, id: _sendId, place: p, title: t, note: n, meetAt: meetAt, options: opts);
      }
      if (!mounted) return;
      // Gửi lại cùng mã sau khi đã sửa: máy chủ có thể trả bản của lần gửi trước → nói rõ, không coi như đã gửi nội dung mới.
      final saved = SharedPlace.tryParse(kind == SharedKind.groupPlace ? result : result['sharedPlace']);
      final edited = _unsure.any((b) => jsonEncode(b) != jsonEncode(body));
      if (kind != SharedKind.checkIn && edited && saved != null && !sharedAsSent(saved, body)) {
        setState(() {
          busy = false;
          _delivered = result;
        });
        return;
      }
      Haptic.selectionClick();
      Navigator.of(context).pop(result);
    } catch (e) {
      if (!mounted) return;
      setState(() {
        busy = false;
        if (e is ApiException && e.status == 409 && _unsure.isNotEmpty) {
          // Lần gửi trước đã tới nơi rồi bị thu hồi: mã đó không dùng lại được.
          _newIntent();
          error = 'Lần gửi trước đã tới nơi và đã bị thu hồi. Bấm lại nếu muốn gửi bản mới.';
          return;
        }
        if (e is! ApiException || e.transient) _unsure.add(body);
        error = _err(e);
      });
    }
  }

  void _newIntent() {
    _sendId = newId();
    _unsure.clear();
    _delivered = null;
  }

  Widget _deliveredBar(ColorScheme scheme) => SafeArea(
    child: Padding(
      padding: const EdgeInsets.fromLTRB(14, 8, 14, 10),
      child: Column(
        key: const ValueKey('share-old-delivered'),
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            'Bản trước khi sửa đã được gửi. Nội dung vừa sửa chưa được gửi.',
            style: TextStyle(color: scheme.onSurface, fontWeight: FontWeight.w600),
          ),
          const SizedBox(height: 8),
          FilledButton(onPressed: () => Navigator.of(context).pop(_delivered), child: const Text('Giữ bản đã gửi')),
          TextButton(
            onPressed: () {
              if (busy) return;
              _newIntent();
              _submit();
            },
            child: const Text('Gửi thêm bản mới'),
          ),
        ],
      ),
    ),
  );

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final keyboard = MediaQuery.viewInsetsOf(context).bottom > 0;
    final p = place?.withPrecision(precision);
    return Scaffold(
      appBar: AppBar(
        title: Text(_heading),
        leading: IconButton(tooltip: 'Huỷ', onPressed: () => Navigator.of(context).pop(_delivered), icon: const Icon(Icons.close_rounded)),
      ),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(14, 8, 14, 24),
        children: [
          AppCard(
            child: Row(
              children: [
                Icon(Icons.group_rounded, color: scheme.primary),
                const SizedBox(width: 10),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text('Người nhận', style: TextStyle(fontSize: 12, color: scheme.onSurfaceVariant)),
                      Text(
                        _recipients,
                        key: const ValueKey('share-recipients'),
                        style: const TextStyle(fontWeight: FontWeight.w700),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 12),
          if (isMeeting || isVote) ...[
            TextField(
              key: const ValueKey('share-title'),
              controller: title,
              readOnly: busy,
              maxLength: 150,
              textCapitalization: TextCapitalization.sentences,
              decoration: InputDecoration(labelText: isVote ? 'Câu hỏi (vd: Tối thứ 7 đi đâu?)' : 'Tên điểm hẹn'),
            ),
            const SizedBox(height: 4),
          ],
          if (!isVote)
            AppCard(
              padding: EdgeInsets.zero,
              child: ListTile(
                key: const ValueKey('share-pick'),
                leading: Icon(sharedKindIcon(kind), color: scheme.primary),
                title: Text(p == null ? 'Chọn địa điểm' : p.name, maxLines: 2, overflow: TextOverflow.ellipsis),
                subtitle: Text(
                  p == null
                      ? 'Nơi quen · chạm bản đồ · vị trí hiện tại (một lần)'
                      : (p.hasCoord
                            ? '${p.sentLat!.toStringAsFixed(precision == PlacePrecision.approximate ? 2 : 5)}, ${p.sentLng!.toStringAsFixed(precision == PlacePrecision.approximate ? 2 : 5)}'
                            : 'Chỉ có tên, không có toạ độ'),
                ),
                trailing: Text(
                  p == null ? 'Chọn' : 'Đổi',
                  style: TextStyle(color: scheme.primary, fontWeight: FontWeight.w700),
                ),
                onTap: busy ? null : _pick,
              ),
            ),
          if (isVote) ...[
            SectionTitle('Các địa điểm (${options.length}/10)'),
            for (final (i, o) in options.indexed)
              AppCard(
                key: ValueKey('vote-opt:$i'),
                padding: EdgeInsets.zero,
                child: ListTile(
                  leading: CircleAvatar(radius: 14, child: Text('${i + 1}', style: const TextStyle(fontSize: 12))),
                  title: Text(o.name, maxLines: 2, overflow: TextOverflow.ellipsis),
                  subtitle: Text(o.hasCoord ? 'Có vị trí trên bản đồ' : 'Chỉ có tên'),
                  onTap: busy ? null : () => _pick(optionIndex: i),
                  trailing: IconButton(
                    tooltip: 'Bỏ địa điểm này',
                    onPressed: busy ? null : () => setState(() => options.removeAt(i)),
                    icon: const Icon(Icons.close_rounded),
                  ),
                ),
              ),
            if (options.length < 10)
              Align(
                alignment: Alignment.centerLeft,
                child: TextButton.icon(
                  key: const ValueKey('vote-add'),
                  onPressed: busy ? null : () => _pick(optionIndex: options.length),
                  icon: const Icon(Icons.add_location_alt_rounded),
                  label: const Text('Thêm địa điểm'),
                ),
              ),
          ],
          const SizedBox(height: 12),
          Text('Mức chính xác', style: TextStyle(fontSize: 12, color: scheme.onSurfaceVariant)),
          const SizedBox(height: 6),
          SegmentedButton<int>(
            key: const ValueKey('share-precision'),
            segments: const [
              ButtonSegment(value: PlacePrecision.exact, label: Text('Chính xác'), icon: Icon(Icons.my_location_rounded)),
              ButtonSegment(value: PlacePrecision.approximate, label: Text('Gần đúng ~1 km'), icon: Icon(Icons.blur_on_rounded)),
            ],
            selected: {precision},
            showSelectedIcon: false,
            onSelectionChanged: busy ? null : (s) => setState(() => precision = s.first),
          ),
          if (isMeeting) ...[
            const SizedBox(height: 12),
            AppCard(
              padding: EdgeInsets.zero,
              child: ListTile(
                key: const ValueKey('share-time'),
                leading: Icon(Icons.schedule_rounded, color: scheme.primary),
                title: Text(meetAt == null ? 'Chọn thời gian' : Fmt.dateTime(meetAt!)),
                subtitle: const Text('Thời gian hẹn'),
                onTap: busy ? null : _pickTime,
              ),
            ),
          ],
          const SizedBox(height: 12),
          TextField(
            controller: note,
            readOnly: busy,
            maxLength: 500,
            minLines: 1,
            maxLines: 3,
            textCapitalization: TextCapitalization.sentences,
            decoration: const InputDecoration(labelText: 'Ghi chú (không bắt buộc)'),
          ),
          const SizedBox(height: 8),
          Text('Người nhận sẽ thấy', style: TextStyle(fontSize: 12, color: scheme.onSurfaceVariant)),
          const SizedBox(height: 6),
          _PreviewCard(kind: kind, title: title.text.trim(), place: p, meetAt: meetAt, options: options),
          const SizedBox(height: 8),
          Text(
            'Không kèm số tiền, giao dịch, ảnh hay lịch sử nơi quen. Bạn thu hồi được bất cứ lúc nào.',
            style: TextStyle(fontSize: 12, color: scheme.onSurfaceVariant),
          ),
        ],
      ),
      // Nút xác nhận ghim đáy, ẩn khi đang mở bàn phím, hiện lại mượt khi đóng.
      bottomNavigationBar: AnimatedSwitcher(
        duration: Motion.d(context, const Duration(milliseconds: 180)),
        child: keyboard
            ? const SizedBox.shrink()
            : _delivered != null
            ? _deliveredBar(scheme)
            : SafeArea(
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(14, 6, 14, 10),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      // Ngay trên nút: màn soạn dài, để cuối danh sách thì không thấy là gửi hỏng
                      if (error != null)
                        Padding(
                          padding: const EdgeInsets.only(bottom: 8),
                          child: Text(
                            error!,
                            key: const ValueKey('share-error'),
                            style: TextStyle(color: scheme.error, fontWeight: FontWeight.w600),
                          ),
                        ),
                      FilledButton.icon(
                        key: const ValueKey('share-submit'),
                        onPressed: busy ? null : _submit,
                        icon: busy ? const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2)) : const Icon(Icons.send_rounded),
                        label: Text(kind == SharedKind.checkIn || kind == SharedKind.groupPlace ? 'Lưu' : 'Gửi'),
                      ),
                    ],
                  ),
                ),
              ),
      ),
    );
  }
}

class _PreviewCard extends StatelessWidget {
  const _PreviewCard({required this.kind, required this.title, required this.place, required this.meetAt, required this.options});
  final int kind;
  final String title;
  final PlaceDraft? place;
  final DateTime? meetAt;
  final List<PlaceDraft> options;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final p = place;
    return Container(
      key: const ValueKey('share-preview'),
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: scheme.surfaceContainerHigh,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: scheme.outlineVariant),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(sharedKindIcon(kind), size: 18, color: scheme.primary),
              const SizedBox(width: 6),
              Flexible(
                child: Text(
                  SharedKind.label(kind),
                  style: TextStyle(fontSize: 12, color: scheme.primary, fontWeight: FontWeight.w700),
                ),
              ),
            ],
          ),
          if (title.isNotEmpty) Text(title, style: const TextStyle(fontWeight: FontWeight.w800)),
          if (p != null && kind != SharedKind.vote) ...[
            Text(p.name, style: const TextStyle(fontWeight: FontWeight.w600)),
            if (p.hasCoord && p.precision == PlacePrecision.approximate)
              Text('Vị trí gần đúng (~1 km)', style: TextStyle(fontSize: 12, color: scheme.onSurfaceVariant)),
          ],
          if (meetAt != null) Text('🕒 ${Fmt.dateTime(meetAt!)}'),
          for (final o in options) Text('• ${o.name}'),
        ],
      ),
    );
  }
}

// ───────────────────────────── Một địa điểm sống theo kho

/// Trạng thái hiện tại của một địa điểm đang hiện trên màn (thẻ chat, màn bản đồ): đổi theo realtime, thu hồi thì mất ngay.
/// Ảnh chụp [snapshot] (kèm tin nhắn / bài) chỉ dùng khi kho chưa từng bỏ bản này; đã bỏ (kết nối lại / đổi quyền) thì hỏi lại máy chủ.
class _LivePlace extends ConsumerStatefulWidget {
  const _LivePlace({required this.snapshot, required this.builder});
  final SharedPlace snapshot;

  /// `place` null: `loading` = đang hỏi máy chủ, `retry` != null = hỏi lỗi, còn lại = không còn được chia sẻ.
  final Widget Function(BuildContext context, SharedPlace? place, {required bool loading, VoidCallback? retry}) builder;

  @override
  ConsumerState<_LivePlace> createState() => _LivePlaceState();
}

class _LivePlaceState extends ConsumerState<_LivePlace> {
  bool _fetching = false;
  int? _failedGen;

  void _fetch(SharedPlacesStore store, String id) {
    _fetching = true;
    final gen = store.generation;
    store.fetch(id).then<void>((_) {}, onError: (Object _) => _failedGen = gen).whenComplete(() {
      _fetching = false;
      if (mounted) setState(() {});
    });
  }

  @override
  Widget build(BuildContext context) {
    final store = ref.watch(sharedPlacesProvider);
    final id = widget.snapshot.id;
    if (store.isGone(id)) return widget.builder(context, null, loading: false);
    final cur = store.get(id);
    if (cur != null) return widget.builder(context, cur, loading: false);
    if (!store.needsRefetch(id)) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && store.get(id) == null && !store.isGone(id) && !store.needsRefetch(id)) store.put(widget.snapshot);
      });
      return widget.builder(context, widget.snapshot, loading: false);
    }
    if (!_fetching && _failedGen == store.generation) {
      return widget.builder(context, null, loading: false, retry: () => setState(() => _failedGen = null));
    }
    if (!_fetching) _fetch(store, id);
    return widget.builder(context, null, loading: true);
  }
}

// ───────────────────────────── Thẻ trong phòng chat

/// Thẻ của tin địa điểm (loại 4). Dữ liệu lấy từ kho trong RAM (cập nhật realtime); mất quyền / đã thu hồi → chỉ còn dòng thông báo.
class SharedPlaceBubble extends ConsumerStatefulWidget {
  const SharedPlaceBubble({super.key, required this.message});
  final Map<String, dynamic> message;

  @override
  ConsumerState<SharedPlaceBubble> createState() => _SharedPlaceBubbleState();
}

class _SharedPlaceBubbleState extends ConsumerState<SharedPlaceBubble> {
  bool busy = false;

  SharedPlace? get _initial => SharedPlace.tryParse(widget.message['sharedPlace']);

  Future<void> _run(Future<void> Function() f) async {
    if (busy) return;
    setState(() => busy = true);
    try {
      await f();
    } catch (e) {
      if (mounted) showToast(context, _err(e), error: true);
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final init = _initial;
    if (init == null) return _card(context, null, loading: false);
    return _LivePlace(snapshot: init, builder: _card);
  }

  Widget _card(BuildContext context, SharedPlace? p, {required bool loading, VoidCallback? retry}) {
    final scheme = Theme.of(context).colorScheme;
    final width = (MediaQuery.sizeOf(context).width * 0.72 - 6).clamp(180.0, 320.0);
    if (loading) {
      return Container(
        key: const ValueKey('place-loading'),
        width: width,
        height: 64,
        alignment: Alignment.center,
        decoration: BoxDecoration(color: scheme.surfaceContainerHigh, borderRadius: BorderRadius.circular(16)),
        child: const SizedBox(width: 20, height: 20, child: CircularProgressIndicator(strokeWidth: 2)),
      );
    }
    if (p == null && retry != null) {
      return Container(
        key: const ValueKey('place-failed'),
        width: width,
        padding: const EdgeInsets.fromLTRB(12, 4, 4, 4),
        decoration: BoxDecoration(color: scheme.surfaceContainerHigh, borderRadius: BorderRadius.circular(16)),
        child: Row(
          children: [
            Expanded(
              child: Text('Không tải được địa điểm', style: TextStyle(color: scheme.onSurfaceVariant)),
            ),
            TextButton(key: const ValueKey('place-retry'), onPressed: retry, child: const Text('Thử lại')),
          ],
        ),
      );
    }
    if (p == null) {
      return Container(
        key: const ValueKey('place-gone'),
        width: width,
        padding: const EdgeInsets.all(12),
        decoration: BoxDecoration(color: scheme.surfaceContainerHigh, borderRadius: BorderRadius.circular(16)),
        child: Row(
          children: [
            Icon(Icons.location_off_rounded, color: scheme.onSurfaceVariant),
            const SizedBox(width: 8),
            Expanded(
              child: Text(
                _initial == null ? (widget.message['content'] as String? ?? 'Địa điểm') : 'Địa điểm không còn được chia sẻ',
                style: TextStyle(color: scheme.onSurfaceVariant, fontStyle: FontStyle.italic),
              ),
            ),
          ],
        ),
      );
    }
    return Container(
      key: ValueKey('place-card:${p.id}'),
      width: width,
      padding: const EdgeInsets.fromLTRB(12, 10, 12, 6),
      decoration: BoxDecoration(color: scheme.surfaceContainerHigh, borderRadius: BorderRadius.circular(16)),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          Row(
            children: [
              Icon(sharedKindIcon(p.kind), size: 18, color: scheme.primary),
              const SizedBox(width: 6),
              Expanded(
                child: Text(
                  SharedKind.label(p.kind) + (p.kind == SharedKind.vote && p.closed ? ' · đã đóng' : ''),
                  style: TextStyle(fontSize: 12, color: scheme.primary, fontWeight: FontWeight.w700),
                ),
              ),
            ],
          ),
          const SizedBox(height: 4),
          Text(
            p.name,
            style: TextStyle(fontWeight: FontWeight.w800, color: scheme.onSurface, fontSize: 15),
          ),
          if (p.address != null) Text(p.address!, style: TextStyle(fontSize: 12.5, color: scheme.onSurfaceVariant)),
          if (p.hasCoord && p.approximate) Text('Vị trí gần đúng (~1 km)', style: TextStyle(fontSize: 12, color: scheme.onSurfaceVariant)),
          if (p.meetAt != null)
            Padding(
              padding: const EdgeInsets.only(top: 4),
              child: Text(
                '🕒 ${Fmt.dateTime(p.meetAt!)}',
                style: TextStyle(color: scheme.onSurface, fontWeight: FontWeight.w600),
              ),
            ),
          if (p.note != null)
            Padding(
              padding: const EdgeInsets.only(top: 4),
              child: Text(p.note!, style: TextStyle(color: scheme.onSurface)),
            ),
          if (p.kind == SharedKind.meeting) _rsvpRow(p, scheme),
          if (p.kind == SharedKind.vote) ..._voteRows(p, scheme),
          Wrap(
            spacing: 0,
            children: [
              if (p.hasCoord)
                TextButton.icon(onPressed: () => openPlaceMap(context, p), icon: const Icon(Icons.map_rounded, size: 18), label: const Text('Xem bản đồ')),
              if (p.kind == SharedKind.meeting && p.meetAt != null)
                TextButton.icon(
                  key: ValueKey('meeting-calendar:${p.id}'),
                  onPressed: () => addMeetingToSchedule(context, ref, p),
                  icon: const Icon(Icons.event_rounded, size: 18),
                  label: const Text('Thêm vào lịch trình'),
                ),
              if (p.kind == SharedKind.vote && p.canManage && !p.closed)
                TextButton(
                  key: ValueKey('vote-close:${p.id}'),
                  onPressed: busy ? null : () => _run(() => ref.read(sharedPlacesProvider).closeVote(p.id)),
                  child: const Text('Đóng bình chọn'),
                ),
              if (p.kind == SharedKind.meeting && p.canManage)
                TextButton(key: ValueKey('meeting-time:${p.id}'), onPressed: busy ? null : () => _changeTime(p), child: const Text('Đổi giờ')),
            ],
          ),
        ],
      ),
    );
  }

  Widget _rsvpRow(SharedPlace p, ColorScheme scheme) {
    final rs = p.rsvps;
    int count(int s) => rs.where((r) => r.status == s).length;
    return Padding(
      padding: const EdgeInsets.only(top: 6),
      child: Wrap(
        spacing: 6,
        runSpacing: 4,
        children: [
          for (final s in const [Rsvp.going, Rsvp.maybe, Rsvp.notGoing])
            ChoiceChip(
              key: ValueKey('rsvp:${p.id}:$s'),
              label: Text('${Rsvp.label(s)} ${count(s)}'),
              selected: p.myRsvp == s,
              onSelected: busy ? null : (on) => _run(() => ref.read(sharedPlacesProvider).rsvp(p.id, on ? s : null)),
            ),
        ],
      ),
    );
  }

  List<Widget> _voteRows(SharedPlace p, ColorScheme scheme) {
    final total = p.totalVotes;
    final leader = p.closed ? p.leader : null;
    return [
      const SizedBox(height: 6),
      for (final o in p.options)
        Semantics(
          button: !p.closed,
          selected: p.myVote == o.id,
          label: '${o.name}, ${o.votes} phiếu${p.myVote == o.id ? ', bạn đã chọn' : ''}',
          excludeSemantics: true,
          child: InkWell(
            key: ValueKey('vote-opt:${p.id}:${o.id}'),
            borderRadius: BorderRadius.circular(10),
            onTap: p.closed || busy ? null : () => _run(() => ref.read(sharedPlacesProvider).vote(p.id, p.myVote == o.id ? null : o.id)),
            child: Padding(
              padding: const EdgeInsets.symmetric(vertical: 4),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Icon(
                        p.myVote == o.id ? Icons.check_circle_rounded : Icons.radio_button_unchecked_rounded,
                        size: 18,
                        color: p.myVote == o.id ? scheme.primary : scheme.onSurfaceVariant,
                      ),
                      const SizedBox(width: 6),
                      Expanded(
                        child: Text(
                          o.name + (leader?.id == o.id ? ' 🏆' : ''),
                          style: TextStyle(color: scheme.onSurface, fontWeight: leader?.id == o.id ? FontWeight.w800 : FontWeight.w500),
                        ),
                      ),
                      Text(
                        '${o.votes}',
                        style: TextStyle(color: scheme.onSurfaceVariant, fontWeight: FontWeight.w700),
                      ),
                    ],
                  ),
                  const SizedBox(height: 3),
                  ClipRRect(
                    borderRadius: BorderRadius.circular(4),
                    child: LinearProgressIndicator(value: total == 0 ? 0 : o.votes / total, minHeight: 4, backgroundColor: scheme.surfaceContainerHighest),
                  ),
                ],
              ),
            ),
          ),
        ),
      Text(
        p.closed ? (leader != null ? 'Kết quả: ${leader.name}' : 'Bình chọn đã đóng') : '$total phiếu · mỗi người một phiếu, đổi được',
        style: TextStyle(fontSize: 12, color: scheme.onSurfaceVariant),
      ),
      if (!p.closed && p.options.length < 10)
        TextButton.icon(
          key: ValueKey('vote-add-opt:${p.id}'),
          onPressed: busy ? null : () => _addOption(p),
          icon: const Icon(Icons.add_location_alt_rounded, size: 18),
          label: const Text('Đề xuất địa điểm'),
        ),
    ];
  }

  Future<void> _addOption(SharedPlace p) async {
    final d = await pickPlaceToShare(context);
    if (d == null || !mounted) return;
    final issue = privateZoneIssue(d, currentPrivateZones(ref));
    if (issue != null) return showToast(context, issue, error: true);
    await _run(() => ref.read(sharedPlacesProvider).addOption(p.id, d));
  }

  Future<void> _changeTime(SharedPlace p) async {
    final base = p.meetAt ?? DateTime.now();
    final now = DateTime.now();
    final d = await showDatePicker(
      context: context,
      initialDate: base.isBefore(now) ? now : base,
      firstDate: DateTime(now.year, now.month, now.day),
      lastDate: now.add(const Duration(days: 365)),
    );
    if (d == null || !mounted) return;
    final t = await showTimePicker(context: context, initialTime: TimeOfDay.fromDateTime(base));
    if (t == null || !mounted) return;
    await _run(() => ref.read(sharedPlacesProvider).updateMeeting(p.id, meetAt: DateTime(d.year, d.month, d.day, t.hour, t.minute)));
  }
}

/// Lưu điểm hẹn vào lịch trình CỦA MÌNH (bản ghi lịch trình thường, đồng bộ như mọi lịch trình). Bấm lại không tạo trùng.
Future<void> addMeetingToSchedule(BuildContext context, WidgetRef ref, SharedPlace p) async {
  final store = ref.read(storeProvider);
  final key = 'map.meetingEvent.${p.id}';
  final existing = store.meta(key);
  if (existing != null && store.get(E.events, existing) != null) {
    showToast(context, 'Điểm hẹn đã có trong lịch trình');
    return;
  }
  final start = p.meetAt!;
  final rec = store.put(E.events, {
    'title': p.name,
    'startAt': toIso8601WithOffset(start),
    'endAt': toIso8601WithOffset(start.add(const Duration(hours: 1))),
    'isAllDay': false,
    'location': p.address ?? p.name,
    // V6: giữ toạ độ (đúng độ chính xác người gửi đã chọn) để lớp "Lịch trình sắp tới" trên bản đồ chi tiêu vẽ được.
    if (p.hasCoord) 'latitude': p.lat,
    if (p.hasCoord) 'longitude': p.lng,
    'note': p.note,
    'kind': 1,
  });
  store.setMeta(key, rec['id'] as String);
  if (context.mounted) showToast(context, 'Đã thêm vào lịch trình');
}

// ───────────────────────────── Xem một điểm trên bản đồ

Future<void> openPlaceMap(BuildContext context, SharedPlace p) => Navigator.of(context).push(MaterialPageRoute(builder: (_) => PlaceMapPage(place: p)));

/// Một điểm trên bản đồ (nền OSM theo công tắc / kill switch; gần đúng → vẽ vòng ~1 km thay vì ghim chính xác).
/// Đang mở mà điểm bị thu hồi / mất quyền → bỏ bản đồ và toạ độ ngay, chỉ còn dòng thông báo.
class PlaceMapPage extends ConsumerStatefulWidget {
  const PlaceMapPage({super.key, required this.place});
  final SharedPlace place;

  @override
  ConsumerState<PlaceMapPage> createState() => _PlaceMapPageState();
}

class _PlaceMapPageState extends ConsumerState<PlaceMapPage> {
  final ctrl = MapController();

  @override
  void dispose() {
    ctrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => _LivePlace(snapshot: widget.place, builder: _page);

  Widget _page(BuildContext context, SharedPlace? p, {required bool loading, VoidCallback? retry}) {
    if (p == null || !p.hasCoord) {
      return Scaffold(
        appBar: AppBar(title: const Text('Địa điểm')),
        body: loading
            ? const Center(child: CircularProgressIndicator())
            : retry != null
            ? EmptyState(
                icon: Icons.cloud_off_rounded,
                title: 'Không tải được địa điểm',
                action: TextButton(onPressed: retry, child: const Text('Thử lại')),
              )
            : EmptyState(icon: Icons.location_off_rounded, title: p == null ? 'Địa điểm không còn được chia sẻ' : 'Địa điểm không còn toạ độ'),
      );
    }
    final scheme = Theme.of(context).colorScheme;
    final store = ref.read(storeProvider);
    final tilesOn = MapTileConfig.enabled(store) && !TileClient.shared.tripped;
    final lat = p.lat!, lng = p.lng!;
    final point = LatLng(lat, lng);
    return Scaffold(
      appBar: AppBar(title: Text(p.name, maxLines: 1, overflow: TextOverflow.ellipsis)),
      body: Column(
        children: [
          Expanded(
            child: LhtMapView(
              controller: ctrl,
              tilesOn: tilesOn,
              options: MapOptions(
                initialCenter: point,
                initialZoom: p.approximate ? 13 : 16,
                minZoom: 3,
                maxZoom: 18,
                interactionOptions: const InteractionOptions(flags: InteractiveFlag.all & ~InteractiveFlag.rotate),
              ),
              children: [
                if (p.approximate)
                  CircleLayer(
                    circles: [
                      CircleMarker(
                        point: point,
                        radius: 700,
                        useRadiusInMeter: true,
                        color: scheme.primary.withValues(alpha: 0.18),
                        borderColor: scheme.primary,
                        borderStrokeWidth: 2,
                      ),
                    ],
                  )
                else
                  MarkerLayer(
                    markers: [
                      Marker(
                        point: point,
                        width: 40,
                        height: 40,
                        alignment: Alignment.topCenter,
                        child: Semantics(
                          label: p.name,
                          child: Icon(Icons.location_on_rounded, size: 40, color: scheme.primary),
                        ),
                      ),
                    ],
                  ),
              ],
            ),
          ),
          SafeArea(
            top: false,
            child: ListTile(
              leading: Icon(p.approximate ? Icons.blur_on_rounded : Icons.place_rounded, color: scheme.primary),
              title: Text(p.name, style: const TextStyle(fontWeight: FontWeight.w700)),
              subtitle: Text([?p.address, p.approximate ? 'Vị trí gần đúng (~1 km)' : '${lat.toStringAsFixed(5)}, ${lng.toStringAsFixed(5)}'].join(' · ')),
            ),
          ),
        ],
      ),
    );
  }
}

// ───────────────────────────── Địa điểm chung của nhóm

class GroupPlacesPage extends ConsumerStatefulWidget {
  const GroupPlacesPage({super.key, required this.conversation});
  final Map<String, dynamic> conversation;

  @override
  ConsumerState<GroupPlacesPage> createState() => _GroupPlacesPageState();
}

class _GroupPlacesPageState extends ConsumerState<GroupPlacesPage> {
  late final RoomPlaces live = RoomPlaces(ref.read(sharedPlacesProvider), widget.conversation['id'] as String);

  @override
  void initState() {
    super.initState();
    live.addListener(_changed);
  }

  void _changed() => setState(() {});

  @override
  void dispose() {
    live.dispose();
    super.dispose();
  }

  Future<void> _add() async {
    // Bản mới vào kho từ phản hồi API (và sự kiện) → danh sách tự có, không chèn tay
    await Navigator.of(context).push<Map<String, dynamic>>(
      MaterialPageRoute(
        fullscreenDialog: true,
        builder: (_) => SharePlaceComposePage(kind: SharedKind.groupPlace, conversation: widget.conversation),
      ),
    );
  }

  Future<void> _remove(SharedPlace p) async {
    if (!await confirm(context, 'Gỡ "${p.name}" khỏi địa điểm chung?', ok: 'Gỡ', danger: true)) return;
    try {
      await ref.read(sharedPlacesProvider).revoke(p.id);
    } catch (e) {
      if (mounted) showToast(context, _err(e), error: true);
    }
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final items = live.items;
    return Scaffold(
      appBar: AppBar(title: const Text('Địa điểm chung')),
      floatingActionButton: FloatingActionButton.extended(
        key: const ValueKey('group-place-add'),
        onPressed: _add,
        icon: const Icon(Icons.add_location_alt_rounded),
        label: const Text('Thêm'),
      ),
      body: live.error != null
          ? EmptyState(
              icon: Icons.lock_outline_rounded,
              title: 'Không tải được',
              subtitle: _err(live.error!),
              action: TextButton(onPressed: live.load, child: const Text('Thử lại')),
            )
          : !live.loaded || (items.isEmpty && live.loading)
          ? const Center(child: CircularProgressIndicator())
          : items.isEmpty
          ? const EmptyState(
              icon: Icons.bookmarks_rounded,
              title: 'Chưa có địa điểm chung',
              subtitle: 'Thêm nơi cả nhóm hay đến. Chỉ thành viên hiện tại thấy.',
            )
          : ListView(
              padding: const EdgeInsets.fromLTRB(12, 8, 12, 96),
              children: [
                for (final p in items)
                  AppCard(
                    key: ValueKey('group-place:${p.id}'),
                    padding: EdgeInsets.zero,
                    child: ListTile(
                      leading: Icon(Icons.bookmark_rounded, color: scheme.primary),
                      title: Text(p.name, style: const TextStyle(fontWeight: FontWeight.w700)),
                      subtitle: Text([?p.address, if (p.approximate) 'gần đúng ~1 km', if (!p.hasCoord) 'không có toạ độ'].join(' · ')),
                      onTap: p.hasCoord ? () => openPlaceMap(context, p) : null,
                      trailing: p.canManage ? IconButton(tooltip: 'Gỡ', onPressed: () => _remove(p), icon: const Icon(Icons.delete_outline_rounded)) : null,
                    ),
                  ),
              ],
            ),
    );
  }
}

// ───────────────────────────── Check-in gắn bài

/// Dòng check-in trên thẻ bài viết (chạm → xem bản đồ).
class CheckInChip extends StatelessWidget {
  const CheckInChip({super.key, required this.checkIn});
  final Map<String, dynamic> checkIn;

  @override
  Widget build(BuildContext context) {
    final p = SharedPlace(checkIn);
    final scheme = Theme.of(context).colorScheme;
    return Padding(
      padding: const EdgeInsets.only(top: 8),
      child: ActionChip(
        key: ValueKey('checkin:${p.id}'),
        avatar: Icon(Icons.where_to_vote_rounded, size: 18, color: scheme.primary),
        label: Text('Check-in · ${p.name}${p.approximate ? ' (gần đúng)' : ''}', maxLines: 2, overflow: TextOverflow.ellipsis),
        onPressed: p.hasCoord ? () => openPlaceMap(context, p) : null,
      ),
    );
  }
}

/// Gắn / đổi check-in cho bài của mình. Trả về DTO check-in mới (map) hoặc null.
Future<Map<String, dynamic>?> editPostCheckIn(BuildContext context, String postId, Map<String, dynamic>? current) {
  final cur = SharedPlace.tryParse(current);
  return Navigator.of(context).push<Map<String, dynamic>>(
    MaterialPageRoute(
      fullscreenDialog: true,
      builder: (_) => SharePlaceComposePage(
        kind: SharedKind.checkIn,
        postId: postId,
        initial: cur == null ? null : PlaceDraft(name: cur.name, address: cur.address, lat: cur.lat, lng: cur.lng, precision: cur.precision),
      ),
    ),
  );
}

// ───────────────────────────── Bản đồ bạn bè

Future<void> openFriendMap(BuildContext context) => Navigator.of(context).push(MaterialPageRoute(builder: (_) => const FriendMapPage()));

/// Bản đồ bạn bè: chỉ địa điểm bạn bè đã chủ động chia sẻ với mình — tải mới mỗi lần mở, không lưu xuống máy.
class FriendMapPage extends ConsumerStatefulWidget {
  const FriendMapPage({super.key});

  @override
  ConsumerState<FriendMapPage> createState() => _FriendMapPageState();
}

class _FriendMapPageState extends ConsumerState<FriendMapPage> {
  late final FriendMapPlaces live = FriendMapPlaces(ref.read(sharedPlacesProvider), ref.read(realtimeProvider));
  int? filter;
  String? selected;
  final ctrl = MapController();

  @override
  void initState() {
    super.initState();
    live.addListener(_changed);
  }

  void _changed() => setState(() {
    // Điểm đang chọn vừa bị thu hồi / mất quyền
    if (selected != null && !live.items.any((i) => i.id == selected)) selected = null;
  });

  @override
  void dispose() {
    live.dispose();
    ctrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final all = live.items;
    final shown = [
      for (final i in all)
        if (filter == null || i.kind == filter) i,
    ];
    final tilesOn = MapTileConfig.enabled(ref.read(storeProvider)) && !TileClient.shared.tripped;
    Widget chip(int? k, String label) => Padding(
      padding: const EdgeInsets.only(right: 6),
      child: ChoiceChip(key: ValueKey('fm-filter:${k ?? 0}'), label: Text(label), selected: filter == k, onSelected: (_) => setState(() => filter = k)),
    );
    final body = live.error != null
        ? EmptyState(
            icon: Icons.cloud_off_rounded,
            title: 'Không tải được bản đồ bạn bè',
            subtitle: _err(live.error!),
            action: TextButton(onPressed: live.load, child: const Text('Thử lại')),
          )
        : !live.loaded
        ? const Center(child: CircularProgressIndicator())
        : Column(
            children: [
              // Cuộn ngang, cao theo cỡ chữ (chữ lớn không bị cắt)
              SingleChildScrollView(
                scrollDirection: Axis.horizontal,
                padding: const EdgeInsets.fromLTRB(12, 6, 12, 6),
                child: Row(
                  children: [
                    chip(null, 'Tất cả'),
                    chip(SharedKind.pin, 'Ghim'),
                    chip(SharedKind.meeting, 'Điểm hẹn'),
                    chip(SharedKind.checkIn, 'Check-in'),
                    chip(SharedKind.groupPlace, 'Địa điểm chung'),
                  ],
                ),
              ),
              if (live.atLimit)
                Padding(
                  padding: const EdgeInsets.fromLTRB(14, 0, 14, 6),
                  child: Text(
                    'Hiển thị tối đa ${FriendMapPlaces.max} địa điểm gần nhất',
                    key: const ValueKey('fm-limit'),
                    style: TextStyle(fontSize: 12, color: scheme.onSurfaceVariant),
                  ),
                ),
              if (shown.isNotEmpty)
                Expanded(
                  flex: 5,
                  child: LhtMapView(
                    controller: ctrl,
                    tilesOn: tilesOn,
                    options: MapOptions(
                      initialCameraFit: shown.length == 1
                          ? null
                          : CameraFit.coordinates(coordinates: [for (final i in shown) LatLng(i.lat, i.lng)], padding: const EdgeInsets.all(36), maxZoom: 15),
                      initialCenter: LatLng(shown.first.lat, shown.first.lng),
                      initialZoom: 14,
                      minZoom: 3,
                      maxZoom: 18,
                      interactionOptions: const InteractionOptions(flags: InteractiveFlag.all & ~InteractiveFlag.rotate),
                    ),
                    children: [
                      MarkerLayer(
                        markers: [
                          for (final i in shown)
                            Marker(
                              point: LatLng(i.lat, i.lng),
                              width: 36,
                              height: 36,
                              alignment: Alignment.topCenter,
                              child: Semantics(
                                label: '${i.ownerName}: ${i.name}',
                                button: true,
                                child: GestureDetector(
                                  onTap: () => setState(() => selected = i.id),
                                  child: Icon(
                                    sharedKindIcon(i.kind),
                                    size: selected == i.id ? 36 : 30,
                                    color: selected == i.id ? scheme.tertiary : (i.approximate ? scheme.secondary : scheme.primary),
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
                flex: 6,
                child: shown.isEmpty
                    ? const EmptyState(
                        icon: Icons.people_alt_rounded,
                        title: 'Chưa có địa điểm nào',
                        subtitle: 'Khi bạn bè gửi ghim, điểm hẹn, địa điểm chung hoặc check-in cho bạn, chúng sẽ hiện ở đây.',
                      )
                    : ListView(
                        key: const ValueKey('fm-list'),
                        padding: const EdgeInsets.fromLTRB(8, 4, 8, 24),
                        children: [
                          for (final i in shown)
                            ListTile(
                              key: ValueKey('fm-item:${i.id}'),
                              selected: selected == i.id,
                              leading: Icon(sharedKindIcon(i.kind), color: scheme.primary),
                              title: Text(i.name, maxLines: 2, overflow: TextOverflow.ellipsis),
                              subtitle: Text(
                                [
                                  i.ownerName,
                                  SharedKind.label(i.kind),
                                  if (i.meetAt != null) Fmt.dateTime(i.meetAt!),
                                  if (i.approximate) 'gần đúng ~1 km',
                                ].join(' · '),
                              ),
                              onTap: () {
                                setState(() => selected = i.id);
                                ctrl.move(LatLng(i.lat, i.lng), 15);
                              },
                            ),
                        ],
                      ),
              ),
            ],
          );
    return Scaffold(
      appBar: AppBar(
        title: const Text('Bản đồ bạn bè'),
        actions: [
          // Map V6: vị trí trực tiếp là lớp RIÊNG (màn riêng), không trộn với ghim tĩnh ở đây.
          IconButton(
            key: const ValueKey('fm-live'),
            tooltip: 'Vị trí trực tiếp',
            onPressed: () => openLiveMap(context),
            icon: Badge(
              isLabelVisible: ref.watch(liveSharesProvider).visible().isNotEmpty,
              label: Text('${ref.watch(liveSharesProvider).visible().length}'),
              child: const Icon(Icons.share_location_rounded),
            ),
          ),
          PopupMenuButton<String>(
            tooltip: 'Tuỳ chọn',
            onSelected: (v) {
              if (v == 'live-start') showLiveShareStartSheet(context, ref);
            },
            itemBuilder: (_) => const [PopupMenuItem(value: 'live-start', child: Text('Chia sẻ vị trí trực tiếp với bạn bè…'))],
          ),
          IconButton(tooltip: 'Tải lại', onPressed: live.load, icon: const Icon(Icons.refresh_rounded)),
        ],
      ),
      body: Column(
        children: [
          Material(
            color: scheme.surfaceContainerHigh,
            child: Padding(
              padding: const EdgeInsets.fromLTRB(14, 8, 14, 8),
              child: Text(
                'Chỉ hiện nơi bạn bè chủ động chia sẻ với bạn (ghim, điểm hẹn, địa điểm chung, check-in). '
                'Vị trí trực tiếp ở màn riêng; không lấy từ chi tiêu, nơi quen, chuyến đi.',
                key: const ValueKey('fm-note'),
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
