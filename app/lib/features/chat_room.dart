// Phòng chat: realtime, đang nhập, đã xem (theo xác nhận thật), hàng đợi gửi (đang gửi / lỗi / gửi lại / hủy),
// nháp theo phòng + tài khoản, giữ vị trí đọc khi có tin mới / tải tin cũ, thao tác từng tin (ER11, ER29–ER33).
import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/semantics.dart';
import 'package:flutter/services.dart';
import 'package:flutter_animate/flutter_animate.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../core/app_style.dart';
import '../core/format.dart';
import '../core/linkify.dart';
import '../core/motion.dart';
import '../core/theme.dart';
import '../core/ui.dart';
import '../core/limit_counter.dart';
import '../data/limits.dart';
import '../data/api.dart';
import '../data/local_store.dart';
import '../data/map/shared_places.dart' show SharedKind, SharedPlace;
import '../data/realtime.dart';
import '../providers.dart';
import 'chat_actions.dart';
import 'chat_gestures.dart';
import 'common.dart';
import 'map/live_share_ui.dart' show LiveShareRoomStrip;
import 'map/social_places_ui.dart';
import 'group_info.dart';
import 'media_viewer.dart';
import 'moderation.dart';
import 'post_streak_badge.dart';
import 'social.dart';

/// Thời gian hoạt động / đăng nhập cuối dễ đọc.
String _lastSeenLabel(String? iso) {
  if (iso == null || iso.isEmpty) return 'Ngoại tuyến';
  final d = DateTime.tryParse(iso)?.toLocal();
  if (d == null) return 'Ngoại tuyến';
  final diff = DateTime.now().difference(d);
  if (diff.inMinutes < 1) return 'Hoạt động vừa xong';
  if (diff.inMinutes < 60) return 'Hoạt động ${diff.inMinutes} phút trước';
  if (diff.inHours < 24 && dateOnly(DateTime.now()) == dateOnly(d)) return 'Hoạt động ${diff.inHours} giờ trước';
  if (dateOnly(DateTime.now()).difference(dateOnly(d)).inDays == 1) return 'Hoạt động hôm qua ${Fmt.time(d)}';
  return 'Hoạt động ${Fmt.dateShort(d)} ${Fmt.time(d)}';
}

/// Câu xem trước ngắn của một tin (menu, trích dẫn) — không bao giờ lộ nội dung đã thu hồi.
String messagePreview(Map<String, dynamic>? m) {
  if (m == null) return '';
  if (m['isRecalled'] == true) return 'Tin nhắn đã được thu hồi';
  if (m['type'] == 2) return '📷 Hình ảnh';
  if (m['type'] == 4) {
    final sp = m['sharedPlace'];
    return sp is Map ? '📍 ${SharedKind.label((sp['kind'] as num?)?.toInt() ?? SharedKind.pin)}: ${sp['name'] ?? ''}' : '📍 Địa điểm';
  }
  return (m['content'] as String? ?? '').replaceAll('\n', ' ');
}

/// Phòng chat.
class ChatRoomPage extends ConsumerStatefulWidget {
  const ChatRoomPage({super.key, required this.conversation, this.highlightMessageId, this.offline = false});
  final Map<String, dynamic> conversation;

  /// Tin cần làm nổi bật (mở từ thông báo). Không tìm thấy trong vài trang gần nhất → hiện tin mới nhất và báo nhẹ.
  final String? highlightMessageId;

  /// Mở từ bản lưu trên máy khi mất mạng.
  final bool offline;

  @override
  ConsumerState<ChatRoomPage> createState() => _ChatRoomPageState();
}

class _ChatRoomPageState extends ConsumerState<ChatRoomPage> {
  final text = TextEditingController();
  final _focus = FocusNode();
  final scroll = ScrollController();
  final _centerKey = UniqueKey();

  /// Tin tải từ máy chủ lúc mở phòng + các trang cũ hơn (mới → cũ). Nằm ở sliver trung tâm, mọc lên trên.
  List<Map<String, dynamic>> _older = [];

  /// Tin đến sau khi mở phòng (cũ → mới). Nằm dưới sliver trung tâm, mọc xuống dưới → thêm tin không đẩy lệch chỗ đang đọc.
  final List<Map<String, dynamic>> _newer = [];
  List<Map<String, dynamic>>? _allCache;

  String? cursor;

  /// Con trỏ ổn định (thời điểm + Id) từ máy chủ mới — không bỏ sót tin trùng thời điểm; máy chủ cũ không trả thì chỉ dùng before.
  String? cursorKey;
  bool _loadingMore = false;
  final Set<String> typing = {};
  final Map<String, String> readBy = {}; // userId → messageId (chỉ từ sự kiện "đã xem" thật của máy chủ)
  final Map<String, DateTime> _fresh = {}; // tin vừa đến: hiệu ứng xuất hiện đúng một lần
  final Set<String> _cancelled = {};
  StreamSubscription? _sub;
  StreamSubscription? _sentSub;
  StreamSubscription? _failSub;
  Timer? _typingTimer;
  Timer? _draftTimer;
  late final Realtime _rt = ref.read(realtimeProvider);
  late final _unread = ref.read(unreadChatProvider);
  late final _notifier = ref.read(notifierProvider);
  late final LocalStore _store = ref.read(storeProvider);
  late final String? _me = ref.read(sessionProvider).userId;
  bool _iAmTyping = false;
  String? _highlight;
  int _seekPages = 0;
  int _seekLimit = 2;
  final _highlightKey = GlobalKey();
  Map<String, dynamic>? _replyTo;

  /// Thanh cảm xúc đang mở (một thanh mỗi lần) và tin nó gắn vào.
  ReactionBarSession? _bar;
  String? _barFor;
  final _barOpen = ValueNotifier<bool>(false);

  /// Đồng bộ cảm xúc của mình theo từng tin (chỉ khi vừa thao tác) + hẹn giờ dọn sau khi đã khớp.
  final Map<String, ReactionSync> _reactSync = {};
  final Map<String, Timer> _reactGc = {};
  late Map<String, dynamic> _conv = widget.conversation;
  bool _atBottom = true;
  int _unseen = 0;

  String get id => _conv['id'] as String;
  String? get me => _me;

  List<Map<String, dynamic>> get messages => _allCache ??= [..._newer.reversed, ..._older];
  int? _lastMineCache;

  /// Vị trí tin đã gửi gần nhất của mình (để hiện "Đã gửi / Đã xem") — tính một lần mỗi khi danh sách đổi.
  int get _lastMineIndex => _lastMineCache ??= messages.indexWhere((x) => x['senderId'] == me && msgStateOf(x) == MsgState.sent);
  void _changed() {
    _allCache = null;
    _lastMineCache = null;
  }

  @override
  void initState() {
    super.initState();
    _highlight = widget.highlightMessageId;
    text.text = ChatDrafts.read(_store, _me, id);
    _load();
    if (widget.offline) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) showToast(context, 'Đang ngoại tuyến · hiện thông tin đã lưu');
      });
    }
    _rt.joinConversation(id);
    _notifier.activeConversation = id;
    // Phòng riêng (kể cả mở từ thông báo trước khi danh sách tải xong): hỏi huy hiệu chuỗi của đối phương
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) wantStreakBadges(ref, [_otherId]);
    });
    _sub = _rt.events.listen(_onEvent);
    final sync = ref.read(syncProvider);
    _sentSub = sync.outboxSent.listen((s) {
      if (s.kind == 'message' && s.result['conversationId'] == id && mounted) _apply(s.result);
    });
    _failSub = sync.outboxFailed.listen((f) {
      if (f.conversationId != id || !mounted) return;
      setState(() {
        for (final l in [_newer, _older]) {
          final i = l.indexWhere((m) => m['id'] == f.id);
          if (i >= 0) l[i] = {...l[i], '_failed': true, '_pending': false, '_error': f.message};
        }
        _changed();
      });
    });
    scroll.addListener(_onScroll);
    _focus.addListener(_syncKeyboardBar);
  }

  void _syncKeyboardBar() {
    if (_focus.hasFocus) {
      keyboardSuppressDoneForFocus.value = _focus;
    } else if (keyboardSuppressDoneForFocus.value == _focus) {
      keyboardSuppressDoneForFocus.value = null;
    }
  }

  @override
  void dispose() {
    _focus.removeListener(_syncKeyboardBar);
    if (keyboardSuppressDoneForFocus.value == _focus) keyboardSuppressDoneForFocus.value = null;
    if (_notifier.activeConversation == id) _notifier.activeConversation = null;
    _rt.leaveConversation(id); // dùng tham chiếu giữ từ initState (không gọi ref sau khi màn bị huỷ)
    _sub?.cancel();
    _sentSub?.cancel();
    _failSub?.cancel();
    _typingTimer?.cancel();
    _bar?.close(animate: false); // rời / đổi phòng → đóng ngay, lựa chọn cũ vô hiệu
    _barOpen.dispose();
    for (final t in _reactGc.values) {
      t.cancel();
    }
    if (_draftTimer?.isActive == true) ChatDrafts.write(_store, _me, id, text.text);
    _draftTimer?.cancel();
    text.dispose();
    _focus.dispose();
    scroll.dispose();
    super.dispose();
  }

  // ───────────────────────────── Cuộn

  bool get _isAtBottom => !scroll.hasClients || scroll.position.pixels <= scroll.position.minScrollExtent + 80;

  void _onScroll() {
    final p = scroll.position;
    if (p.pixels > p.maxScrollExtent - 300 && cursor != null) _load(more: true);
    final atBottom = _isAtBottom;
    if (atBottom != _atBottom) setState(() => _atBottom = atBottom);
    if (atBottom && _unseen > 0) setState(() => _unseen = 0);
  }

  /// Về tin mới nhất (nút "Tin mới"): cuộn tới đáy rồi gộp tin mới vào danh sách chính.
  void _scrollToBottom() {
    WidgetsBinding.instance.addPostFrameCallback((_) async {
      if (!mounted || !scroll.hasClients) return;
      await scroll.animateTo(scroll.position.minScrollExtent, duration: Motion.d(context, const Duration(milliseconds: 280)), curve: Curves.easeOutCubic);
      if (mounted) setState(_fold);
    });
  }

  /// Gộp các tin "đến khi đang đọc tin cũ" vào danh sách chính và giữ nguyên chỗ đang nhìn (bù đúng độ lệch, cùng một khung hình).
  /// Sau khi gộp, đáy danh sách = vị trí 0 → tin mới tiếp theo tự hiện ở đáy như danh sách đảo ngược thông thường.
  void _fold() {
    if (_newer.isEmpty) return;
    final fromBottom = scroll.hasClients ? scroll.position.pixels - scroll.position.minScrollExtent : 0.0;
    _older.insertAll(0, _newer.reversed);
    _newer.clear();
    _unseen = 0;
    _changed();
    if (scroll.hasClients) scroll.jumpTo(fromBottom < 0 ? 0 : fromBottom);
  }

  /// Thêm một tin mới: đang ở đáy (hoặc là tin mình gửi) → vào đáy danh sách chính, hiện ngay;
  /// đang đọc tin cũ → vào vùng "tin mới" phía dưới, không đẩy lệch chỗ đang đọc, tăng bộ đếm nút "Tin mới".
  void _addNew(Map<String, dynamic> m, {required bool follow}) {
    _fresh[m['id'] as String] = DateTime.now();
    if (follow) {
      _fold();
      _older.insert(0, m);
      if (scroll.hasClients && scroll.position.pixels > 1) {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (mounted && scroll.hasClients) scroll.animateTo(0, duration: Motion.d(context, const Duration(milliseconds: 260)), curve: Curves.easeOutCubic);
        });
      }
    } else {
      _newer.add(m);
      _unseen++;
    }
    _changed();
  }

  // ───────────────────────────── Dữ liệu

  Future<void> _load({bool more = false}) async {
    if (more && (_loadingMore || cursor == null)) return;
    _loadingMore = more;
    final places = ref.read(sharedPlacesProvider);
    final start = places.begin();
    try {
      final r = await ref
          .read(apiProvider)
          .get<Map<String, dynamic>>(
            '/conversations/$id/messages',
            query: {if (more) 'before': cursor, if (more && cursorKey != null) 'cursor': cursorKey, 'limit': 30},
          );
      final items = (r['items'] as List).cast<Map<String, dynamic>>();
      if (!mounted) return;
      places.adopt([for (final m in items) ?SharedPlace.tryParse(m['sharedPlace'])], start);
      setState(() {
        if (more) {
          final known = {for (final m in messages) m['id']};
          _older.addAll(items.where((m) => !known.contains(m['id'])));
        } else {
          // Tin còn trong hàng đợi (đang gửi / lỗi) của phòng này hiện kèm, không trùng tin máy chủ đã nhận
          final known = {for (final m in _newer) m['id']};
          _older = mergeOutbox(items, _store.outbox(), conversationId: id, me: me).where((m) => !known.contains(m['id'])).toList();
        }
        cursor = r['nextCursor'] as String?;
        cursorKey = cursor == null ? null : r['nextKey'] as String?;
        _changed();
      });
      // Chỉ đánh dấu đã đọc SAU KHI tải và hiển thị được tin (không đánh dấu khi chỉ nhận / bấm thông báo)
      final lastOther = items.where((m) => m['senderId'] != me).firstOrNull;
      if (!more && lastOther != null) _markRead(lastOther['id'] as String);
      _seekHighlight();
    } catch (_) {
      if (!more && mounted && _older.isEmpty) {
        setState(() {
          _older = mergeOutbox(const [], _store.outbox(), conversationId: id, me: me);
          _changed();
        });
      }
      if (_highlight != null && mounted) {
        setState(() => _highlight = null);
        showToast(context, 'Chưa tải được tin nhắn · kiểm tra kết nối');
      }
    } finally {
      _loadingMore = false;
    }
  }

  /// Tìm tin cần làm nổi bật / tin gốc được trích dẫn: tải thêm tối đa vài trang; thấy → cuộn tới; không thấy → báo nhẹ.
  void _seekHighlight() {
    final h = _highlight;
    if (h == null || !mounted) return;
    final i = messages.indexWhere((m) => m['id'] == h);
    if (i < 0) {
      if (cursor != null && _seekPages < _seekLimit) {
        _seekPages++;
        _load(more: true);
      } else {
        setState(() => _highlight = null);
        showToast(context, 'Không tìm thấy tin nhắn đó');
      }
      return;
    }
    WidgetsBinding.instance.addPostFrameCallback((_) async {
      if (!mounted || !scroll.hasClients) return;
      // Cao không đều: nhảy gần đúng rồi căn chính xác khi ô đã dựng
      final j = _older.indexWhere((m) => m['id'] == h);
      final approx = j >= 0 ? j * 64.0 : scroll.position.minScrollExtent + (_newer.length - 1 - _newer.indexWhere((m) => m['id'] == h)) * 64.0;
      await scroll.animateTo(
        approx.clamp(scroll.position.minScrollExtent, scroll.position.maxScrollExtent),
        duration: Motion.d(context, const Duration(milliseconds: 350)),
        curve: Curves.easeOutCubic,
      );
      final c = _highlightKey.currentContext;
      if (c != null && c.mounted) await Scrollable.ensureVisible(c, alignment: 0.5, duration: Motion.d(context, const Duration(milliseconds: 250)));
      Future.delayed(const Duration(seconds: 3), () {
        if (mounted && _highlight == h) setState(() => _highlight = null);
      });
    });
  }

  void _jumpTo(String messageId) {
    _seekPages = 0;
    _seekLimit = 10;
    setState(() => _highlight = messageId);
    _seekHighlight();
  }

  void _markRead(String messageId) =>
      ref.read(apiProvider).post('/conversations/$id/read', {'messageId': messageId}).then((_) => _unread.refresh()).catchError((_) => null);

  /// Áp tin từ máy chủ: thay bản cùng Id (ack thay bản chờ), không thêm bản sao. Trả về true nếu là tin mới.
  bool _apply(Map<String, dynamic> m, {bool? follow}) {
    var isNew = false;
    if (m['isRecalled'] == true) {
      _closeBarFor(m['id'] as String?);
      _reactSync.remove(m['id']);
    }
    setState(() {
      if (!replaceMessage(_newer, m) && !replaceMessage(_older, m)) {
        _addNew(m, follow: follow ?? (_isAtBottom || m['senderId'] == me));
        isNew = true;
      }
      _changed();
    });
    return isNew;
  }

  void _onEvent(RtEvent e) {
    if (!mounted) return;
    if ((e.method == 'ConversationUpdated' || e.method == 'ConversationMembersChanged') && e.data['id'] == id) {
      setState(() => _conv = Map<String, dynamic>.from(e.data));
      return;
    }
    if (e.method == 'ConversationRemoved' && e.data['conversationId'] == id) {
      showToast(context, 'Bạn không còn trong nhóm trò chuyện này', error: true);
      Navigator.of(context).maybePop();
      return;
    }
    if (e.data['conversationId'] != id) return;
    switch (e.method) {
      case 'MessageReceived':
        final mine = e.data['senderId'] == me;
        typing.remove(e.data['senderId']);
        // Đang ở cuối → theo tin mới; đang đọc tin cũ → giữ nguyên chỗ, hiện nút "Tin mới"
        _apply(e.data);
        if (mine && _cancelled.remove(e.data['id'])) {
          showToast(context, 'Tin đã gửi đi trước khi kịp hủy · bạn có thể thu hồi');
        }
        if (!mine) _markRead(e.data['id'] as String);
      case 'MessageUpdated':
        if (e.data['isRecalled'] == true) _evictRecalledImage(e.data['id'] as String);
        _apply(e.data);
        if (e.data['isRecalled'] == true) _scrubReplies(e.data['id'] as String);
      case 'MessageHidden':
        _removeLocal(e.data['messageId'] as String?);
      case 'MessageReactions':
        _applyReactions(e.data);
      case 'Typing':
        setState(() => e.data['isTyping'] == true ? typing.add(e.data['userId'] as String) : typing.remove(e.data['userId']));
      case 'MessageRead':
        setState(() => readBy[e.data['userId'] as String] = e.data['messageId'] as String);
    }
  }

  /// Ảnh của tin bị thu hồi: bỏ bản đệm đã tải về trên máy (không giữ lại nội dung đã thu hồi).
  void _evictRecalledImage(String messageId) {
    final old = messages.where((m) => m['id'] == messageId).firstOrNull;
    if (old != null && old['type'] == 2 && old['isRecalled'] != true && old['content'] is String) {
      _store.evictDownloadedFile(old['content'] as String);
    }
  }

  /// Tin gốc bị thu hồi → mọi trích dẫn tới nó chỉ còn placeholder (không giữ nội dung cũ trong bộ nhớ).
  void _scrubReplies(String recalledId) {
    setState(() {
      for (final l in [_newer, _older]) {
        for (var i = 0; i < l.length; i++) {
          final r = l[i]['replyTo'];
          if (r is Map && r['id'] == recalledId) {
            l[i] = {
              ...l[i],
              'replyTo': {...r, 'content': null, 'isRecalled': true, 'type': 1},
            };
          }
        }
      }
      if (_replyTo?['id'] == recalledId) _replyTo = null;
      _changed();
    });
  }

  void _removeLocal(String? messageId) {
    if (messageId == null) return;
    _closeBarFor(messageId);
    _reactSync.remove(messageId);
    setState(() {
      _newer.removeWhere((m) => m['id'] == messageId);
      _older.removeWhere((m) => m['id'] == messageId);
      if (_replyTo?['id'] == messageId) _replyTo = null;
      _changed();
    });
  }

  void _applyReactions(Map<String, dynamic> d) {
    final mid = d['messageId'] as String?;
    final sync = mid == null ? null : _reactSync[mid];
    if (sync != null) {
      // Vừa thao tác trên tin này: sự kiện chỉ cập nhật phần đã xác nhận, lựa chọn mới nhất của mình vẫn giữ
      final resend = sync.event(d['reactions'] as List?, mine: d['userId'] == me, k: (d['kind'] as num?)?.toInt());
      _patch(mid!, {'reactions': sync.display, 'myReaction': sync.desired});
      if (resend) _sendReaction(mid);
      return;
    }
    setState(() {
      for (final l in [_newer, _older]) {
        final i = l.indexWhere((m) => m['id'] == mid);
        if (i < 0) continue;
        if (l[i]['isRecalled'] == true) continue;
        l[i] = {...l[i], 'reactions': d['reactions'], if (d['userId'] == me) 'myReaction': d['kind']};
      }
      _changed();
    });
  }

  /// Tin hiện tại theo Id (đúng phòng này) — kiểm tra lại ngay trước khi thực hiện thao tác.
  Map<String, dynamic>? _byId(String? mid) {
    if (mid == null) return null;
    for (final l in [_newer, _older]) {
      for (final m in l) {
        if (m['id'] == mid) return m;
      }
    }
    return null;
  }

  void _closeBarFor(String? mid) {
    if (mid != null && _barFor == mid) {
      _bar?.close();
      _bar = null;
      _barFor = null;
    }
  }

  /// Bắt đầu trả lời — dùng chung cho vuốt, thanh cảm xúc, menu và trợ năng. Giữ nguyên nháp + vùng chọn, không cuộn.
  void _startReply(String mid) {
    final m = _byId(mid);
    if (m == null || msgStateOf(m) != MsgState.sent || !mounted) return;
    setState(() => _replyTo = m);
    _focus.requestFocus();
  }

  /// Giữ trên bong bóng: tin đã gửi → thanh cảm xúc gắn sát tin; tin khác (đang gửi / lỗi / thu hồi) → menu hợp lệ.
  ReactionBarSession? _hold(String mid, Rect anchor) {
    final m = _byId(mid);
    if (m == null) return null;
    if (!canReact(msgStateOf(m))) {
      _openMenu(m);
      return null;
    }
    _bar?.close();
    Haptic.mediumImpact();
    final bar = showReactionBar(
      context,
      anchor: anchor,
      mine: m['senderId'] == me,
      myReaction: m['myReaction'] as int?,
      onPick: (k) => _react(mid, k),
      onReply: () => _startReply(mid),
      onMore: () {
        final cur = _byId(mid);
        if (cur != null) _openMenu(cur, more: true);
      },
    );
    _bar = bar;
    _barFor = mid;
    _barOpen.value = true;
    bar.open.addListener(() {
      if (!bar.open.value && _bar == bar && mounted) {
        _bar = null;
        _barFor = null;
        _barOpen.value = false;
      }
    });
    return bar;
  }

  // ───────────────────────────── Gửi

  void _send() {
    final content = text.text.trim();
    if (content.isEmpty) return;
    final n = graphemeLength(content);
    if (n > PublicLimits.current.messageMaxChars) {
      // Không tự chia tin / cắt chữ: giữ nguyên nội dung trong ô để người dùng rút gọn.
      showToast(context, overLimitMessage('Tin nhắn', n, PublicLimits.current.messageMaxChars), error: true);
      return;
    }
    Haptic.lightImpact();
    final reply = _replyTo;
    _enqueue({'type': 1, 'content': content}, reply: reply);
    text.clear();
    _draftTimer?.cancel();
    ChatDrafts.write(_store, _me, id, '');
    setState(() => _replyTo = null);
    _setTyping(false);
  }

  void _enqueue(Map<String, dynamic> body, {Map<String, dynamic>? reply}) {
    final msg = {
      'id': newId(),
      ...body,
      'clientSentAt': DateTime.now().toUtc().toIso8601String(),
      'conversationId': id,
      if (reply != null) 'replyToMessageId': reply['id'],
    };
    _store.enqueue('message', msg);
    ref.read(syncProvider).schedule(const Duration(milliseconds: 50));
    setState(
      () => _addNew({
        ...msg,
        'senderId': me,
        '_pending': true,
        if (reply != null) 'replyTo': {'id': reply['id'], 'senderId': reply['senderId'], 'type': reply['type'], 'content': reply['content']},
      }, follow: true),
    );
  }

  /// Map V5: chia sẻ địa điểm tĩnh (ghim / điểm hẹn / bình chọn) — gửi trực tuyến qua API riêng, không qua hàng đợi ngoại tuyến.
  Future<void> _shareLocation() async {
    final msg = await showShareLocationMenu(context, ref, _conv);
    if (msg != null && mounted) _apply(msg, follow: true);
  }

  Future<void> _sendPhoto() async {
    final ids = await pickPhotos(context, ref, multiple: true);
    if (ids.isEmpty || !mounted) return;
    final reply = _replyTo;
    for (final (i, f) in ids.indexed) {
      _enqueue({'type': 2, 'content': f}, reply: i == 0 ? reply : null);
    }
    setState(() => _replyTo = null);
  }

  void _retry(Map<String, dynamic> m) {
    final mid = m['id'] as String;
    final item = _store.outbox().where((o) => o.id == mid).firstOrNull;
    final payload = {
      for (final e in (item?.payload ?? m).entries)
        if (!e.key.startsWith('_') && e.key != 'senderId' && e.key != 'replyTo') e.key: e.value,
      'conversationId': id,
    };
    _store.dequeue(mid);
    _store.enqueue('message', payload); // cùng Id → máy chủ không tạo bản trùng
    ref.read(syncProvider).schedule(const Duration(milliseconds: 50));
    setState(() {
      for (final l in [_newer, _older]) {
        final i = l.indexWhere((x) => x['id'] == mid);
        if (i >= 0) l[i] = {...l[i], '_pending': true, '_failed': false, '_error': null};
      }
      _changed();
    });
  }

  void _cancelSend(Map<String, dynamic> m) {
    final mid = m['id'] as String;
    _store.dequeue(mid);
    // Nếu yêu cầu đang bay và máy chủ kịp ghi, sự kiện realtime sẽ đưa tin trở lại (đối soát), kèm lời báo.
    if (m['_pending'] == true) _cancelled.add(mid);
    _removeLocal(mid);
  }

  void _setTyping(bool v) {
    if (_iAmTyping == v) return;
    _iAmTyping = v;
    _rt.typing(id, v);
  }

  void _onTextChanged(String v) {
    _setTyping(v.isNotEmpty);
    _typingTimer?.cancel();
    _typingTimer = Timer(const Duration(seconds: 3), () => _setTyping(false));
    _draftTimer?.cancel();
    _draftTimer = Timer(const Duration(milliseconds: 400), () => ChatDrafts.write(_store, _me, id, v));
  }

  // ───────────────────────────── Thao tác từng tin

  String _nameOf(String uid) {
    final members = (_conv['members'] as List).cast<Map<String, dynamic>>();
    if (uid == me) return 'Bạn';
    return members.firstWhere((m) => m['id'] == uid, orElse: () => {'displayName': 'Người dùng'})['displayName'] as String;
  }

  Future<void> _openGroupInfo() async {
    final res = await Navigator.push<Map<String, dynamic>>(context, MaterialPageRoute(builder: (_) => GroupInfoPage(conversation: _conv)));
    if (!mounted || res == null) return;
    if (res['removed'] == true) {
      Navigator.of(context).maybePop();
    } else {
      setState(() => _conv = res);
    }
  }

  /// Menu đầy đủ (chuột phải / trợ năng / tin chưa gửi xong). [more] = mở từ nút "Thêm" của thanh cảm xúc → bỏ phần
  /// cảm xúc và Trả lời đã có sẵn trên thanh.
  Future<void> _openMenu(Map<String, dynamic> m, {bool more = false}) async {
    final mid = m['id'] as String;
    final state = msgStateOf(m);
    final isImage = m['type'] == 2 && state != MsgState.recalled;
    final isPlace = m['type'] == 4;
    final content = m['content'] as String? ?? '';
    final links = state == MsgState.sent && !isImage && !isPlace ? extractLinks(content) : const <String>[];
    final mine = m['senderId'] == me;
    Haptic.mediumImpact();
    final r = await showMessageActions(
      context,
      actions: [
        for (final a in messageActionsFor(mine: mine, isImage: isImage, state: state, hasLinks: links.isNotEmpty, isPlace: isPlace))
          if (!more || a != MsgAction.reply) a,
      ],
      reactions: !more && canReact(state),
      myReaction: m['myReaction'] as int?,
      preview: messagePreview(m),
    );
    if (r == null || !mounted) return;
    // Trong lúc menu mở, tin có thể bị thu hồi / ẩn / gửi xong → kiểm tra lại theo Id và trạng thái hiện tại
    final cur = _byId(mid);
    if (cur == null) return;
    final nowState = msgStateOf(cur);
    final stillValid = r.action == MsgAction.react
        ? canReact(nowState)
        : messageActionsFor(
            mine: mine,
            isImage: cur['type'] == 2 && nowState != MsgState.recalled,
            state: nowState,
            hasLinks: links.isNotEmpty,
            isPlace: isPlace,
          ).contains(r.action);
    if (!stillValid) {
      showToast(context, 'Tin nhắn vừa thay đổi · thao tác không còn áp dụng');
      return;
    }
    switch (r.action) {
      case MsgAction.copy:
        await copyToClipboard(context, content, done: 'Đã sao chép tin nhắn');
      case MsgAction.selectText:
        await showSelectableMessage(context, content);
      case MsgAction.openLink:
        final href = await _pickLink(links, 'Mở liên kết');
        if (href != null && mounted) await openChatLink(context, href);
      case MsgAction.copyLink:
        final href = await _pickLink(links, 'Sao chép liên kết');
        if (href != null && mounted) await copyToClipboard(context, href, done: 'Đã sao chép liên kết');
      case MsgAction.reply:
        _startReply(mid);
      case MsgAction.forward:
        await _forward(m);
      case MsgAction.react:
        _react(mid, r.reaction == 0 ? null : r.reaction);
      case MsgAction.saveImage:
        await saveImageWithFeedback(context, ref, content);
      case MsgAction.retry:
        _retry(m);
      case MsgAction.cancelSend:
        _cancelSend(m);
      case MsgAction.hideForMe:
        await _hide(m);
      case MsgAction.recall:
        await _recall(m);
      case MsgAction.report:
        final hide = await showContentActions(
          context,
          ref,
          type: ReportTarget.message,
          id: m['id'] as String,
          userId: m['senderId'] as String,
          userName: _nameOf(m['senderId'] as String),
        );
        if (hide && mounted) _removeLocal(m['id'] as String);
    }
  }

  Future<String?> _pickLink(List<String> links, String title) async {
    if (links.length == 1) return links.first;
    return showModalBottomSheet<String>(
      context: context,
      showDragHandle: true,
      useSafeArea: true,
      sheetAnimationStyle: kSheetAnim,
      builder: (c) => SafeArea(
        child: ListView(
          shrinkWrap: true,
          padding: const EdgeInsets.fromLTRB(8, 0, 8, 12),
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(12, 0, 12, 8),
              child: Text(title, style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 16)),
            ),
            for (final l in links)
              ListTile(
                leading: const Icon(Icons.link_rounded),
                title: Text(l, maxLines: 3, overflow: TextOverflow.ellipsis),
                onTap: () => Navigator.pop(c, l),
              ),
          ],
        ),
      ),
    );
  }

  Future<void> _recall(Map<String, dynamic> m) async {
    final ok = await confirm(
      context,
      'Thu hồi tin nhắn?',
      message:
          'Tin nhắn sẽ được thu hồi với mọi người trong cuộc trò chuyện và hiện "Tin nhắn đã được thu hồi". '
          'Người nhận có thể đã đọc, sao chép hoặc lưu ảnh trước đó.',
      ok: 'Thu hồi',
      danger: true,
    );
    if (!ok || !mounted) return;
    try {
      final dto = await ref.read(apiProvider).post<Map<String, dynamic>>('/conversations/$id/messages/${m['id']}/recall');
      if (!mounted) return;
      _evictRecalledImage(m['id'] as String);
      _apply(dto);
      _scrubReplies(m['id'] as String);
      showToast(context, 'Đã thu hồi tin nhắn');
    } on ApiException catch (e) {
      if (mounted) showToast(context, e.offline ? 'Cần kết nối mạng để thu hồi · tin nhắn chưa được thu hồi' : e.message, error: true);
    }
  }

  Future<void> _hide(Map<String, dynamic> m) async {
    final ok = await confirm(
      context,
      'Xóa phía bạn?',
      message: 'Tin nhắn chỉ bị xóa khỏi các thiết bị của bạn. Những người khác trong cuộc trò chuyện vẫn thấy tin này.',
      ok: 'Xóa phía tôi',
      danger: true,
    );
    if (!ok || !mounted) return;
    try {
      await ref.read(apiProvider).post('/conversations/$id/messages/${m['id']}/hide');
      if (!mounted) return;
      _removeLocal(m['id'] as String);
      showToast(context, 'Đã xóa tin nhắn phía bạn');
    } on ApiException catch (e) {
      if (mounted) showToast(context, e.offline ? 'Cần kết nối mạng để xóa · tin nhắn vẫn còn' : e.message, error: true);
    }
  }

  /// Thả / đổi / bỏ cảm xúc: hiện ngay trên máy; mỗi tin một yêu cầu đang bay, đổi liên tiếp chỉ gửi ý định cuối
  /// (xem [ReactionSync]). Lỗi → chỉ hoàn tác phần của mình về trạng thái đã xác nhận.
  void _react(String mid, int? kind) {
    final m = _byId(mid);
    if (m == null || !canReact(msgStateOf(m))) return;
    _reactGc.remove(mid)?.cancel();
    final sync = _reactSync[mid] ??= ReactionSync(reactions: m['reactions'] as List?, kind: m['myReaction'] as int?);
    final send = sync.choose(kind);
    _patch(mid, {'reactions': sync.display, 'myReaction': sync.desired});
    if (send) _sendReaction(mid);
  }

  Future<void> _sendReaction(String mid) async {
    final sync = _reactSync[mid];
    if (sync == null || !sync.needsSend) return;
    sync.inFlight = true;
    final kind = sync.desired;
    try {
      final r = await ref.read(apiProvider).put<Map<String, dynamic>>('/conversations/$id/messages/$mid/reaction', {'kind': kind});
      if (!mounted || _reactSync[mid] != sync) return;
      final again = sync.confirmed(r['reactions'] as List?, (r['myReaction'] as num?)?.toInt());
      _patch(mid, {'reactions': sync.display, 'myReaction': sync.desired});
      if (again) {
        unawaited(_sendReaction(mid));
      } else {
        _scheduleReactGc(mid);
      }
    } on ApiException catch (e) {
      if (!mounted || _reactSync[mid] != sync) return;
      sync.failed();
      _patch(mid, {'reactions': sync.display, 'myReaction': sync.desired});
      _scheduleReactGc(mid);
      showToast(context, e.offline ? 'Cần kết nối mạng để thả cảm xúc' : e.message, error: true);
    }
  }

  /// Giữ bộ đồng bộ thêm ít giây sau khi khớp để sự kiện của chính mình đến muộn không đè lựa chọn mới.
  void _scheduleReactGc(String mid) {
    _reactGc.remove(mid)?.cancel();
    _reactGc[mid] = Timer(const Duration(seconds: 4), () {
      _reactGc.remove(mid);
      final sync = _reactSync[mid];
      if (sync != null && sync.settled) _reactSync.remove(mid);
    });
  }

  void _patch(String mid, Map<String, dynamic> fields) {
    setState(() {
      for (final l in [_newer, _older]) {
        final i = l.indexWhere((x) => x['id'] == mid);
        if (i >= 0 && l[i]['isRecalled'] != true) l[i] = {...l[i], ...fields}; // tin đã thu hồi không nhận cảm xúc
      }
      _changed();
    });
  }

  /// Chuyển tiếp: chọn phòng → xác nhận → mỗi phòng một tin mới (Id ổn định → thử lại không trùng); báo lỗi từng phòng.
  Future<void> _forward(Map<String, dynamic> m) async {
    final api = ref.read(apiProvider);
    List<Map<String, dynamic>> convs;
    try {
      convs = (await api.get<List<dynamic>>('/conversations')).cast<Map<String, dynamic>>();
    } on ApiException catch (e) {
      if (mounted) showToast(context, e.offline ? 'Cần kết nối mạng để chuyển tiếp' : e.message, error: true);
      return;
    }
    if (!mounted) return;
    final targets = await showModalBottomSheet<List<Map<String, dynamic>>>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      sheetAnimationStyle: kSheetAnim,
      builder: (_) => _ForwardSheet(conversations: convs, me: me, preview: messagePreview(m)),
    );
    if (targets == null || targets.isEmpty || !mounted) return;
    final ids = {for (final t in targets) t['id'] as String: newId()};
    var pending = targets;
    while (pending.isNotEmpty && mounted) {
      final failed = <(Map<String, dynamic>, String)>[];
      for (final t in pending) {
        try {
          await ref.read(syncProvider).chatGate.acquire(); // chuyển tiếp nhiều phòng: giãn ≤ 5 tin / giây
          final dto = await api.post<Map<String, dynamic>>('/conversations/${t['id']}/messages', {
            'id': ids[t['id']],
            'type': m['type'],
            'content': null,
            'forwardFromMessageId': m['id'],
            'clientSentAt': DateTime.now().toUtc().toIso8601String(),
          });
          if (t['id'] == id && mounted) {
            _apply(dto, follow: true);
          }
        } on ApiException catch (e) {
          failed.add((t, e.message));
        }
      }
      if (!mounted) return;
      final okCount = pending.length - failed.length;
      if (failed.isEmpty) {
        showToast(context, okCount == 1 ? 'Đã chuyển tiếp' : 'Đã chuyển tiếp tới $okCount cuộc trò chuyện');
        return;
      }
      final retry = await confirm(
        context,
        okCount > 0 ? 'Đã chuyển tiếp $okCount, lỗi ${failed.length}' : 'Chưa chuyển tiếp được',
        message: failed.map((f) => '• ${_convTitle(f.$1)}: ${f.$2}').join('\n'),
        ok: 'Thử lại',
      );
      if (!retry) return;
      pending = [for (final f in failed) f.$1];
    }
  }

  String _convTitle(Map<String, dynamic> c) {
    if (c['type'] == 2) return c['name'] as String? ?? 'Nhóm';
    final others = (c['members'] as List).cast<Map<String, dynamic>>().where((x) => x['id'] != me);
    return others.firstOrNull?['displayName'] as String? ?? 'Trò chuyện';
  }

  /// Tin được mở từ thông báo / tin gốc của trích dẫn: viền sáng dịu trong vài giây.
  Widget highlighted(Map<String, dynamic> m, Widget child) {
    if (m['id'] != _highlight) return child;
    final scheme = Theme.of(context).colorScheme;
    return AnimatedContainer(
      key: _highlightKey,
      duration: Motion.d(context, const Duration(milliseconds: 300)),
      padding: const EdgeInsets.all(2),
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(22),
        border: Border.all(color: scheme.primary, width: 2),
        boxShadow: [BoxShadow(color: scheme.primary.withValues(alpha: 0.3), blurRadius: 12)],
      ),
      child: Semantics(label: 'Tin nhắn được chọn', child: child),
    );
  }

  static DateTime _at(Map<String, dynamic> m) => DateTime.tryParse((m['serverReceivedAt'] ?? m['clientSentAt'] ?? '') as String)?.toLocal() ?? DateTime.now();

  // ───────────────────────────── Giao diện

  Widget _item(BuildContext context, int i) {
    final all = messages;
    final m = all[i];
    final mid = m['id'] as String;
    final members = (_conv['members'] as List).cast<Map<String, dynamic>>();
    final isGroup = _conv['type'] == 2;
    final scheme = Theme.of(context).colorScheme;
    Map<String, dynamic> userOf(String uid) => members.firstWhere((x) => x['id'] == uid, orElse: () => {'displayName': '?'});
    final mine = m['senderId'] == me;
    final state = msgStateOf(m);
    final at = _at(m);
    // Liền kề (cũ hơn = i+1, mới hơn = i-1): gom nhóm tin cùng người, cách nhau < 5 phút
    bool sameGroup(Map<String, dynamic>? o) =>
        o != null && o['senderId'] == m['senderId'] && _at(o).difference(at).inMinutes.abs() < 5 && dateOnly(_at(o)) == dateOnly(at);
    final older = i + 1 < all.length ? all[i + 1] : null;
    final newer = i > 0 ? all[i - 1] : null;
    final first = !sameGroup(older);
    final lastOfGroup = !sameGroup(newer);
    final newDay = older == null || dateOnly(_at(older)) != dateOnly(at);
    final lastMine = i == _lastMineIndex;
    final seen = lastMine && readBy.values.contains(mid);

    final bubble = _Bubble(
      message: m,
      mine: mine,
      first: first,
      lastOfGroup: lastOfGroup,
      state: state,
      nameOf: _nameOf,
      onMenu: () {
        final cur = _byId(mid);
        if (cur != null) _openMenu(cur);
      },
      onReply: () => _startReply(mid),
      onHold: (rect) => _hold(mid, rect),
      onOpenImage: () => openGallery(context, [m['content'] as String], 0, canDownload: state == MsgState.sent),
      onTapQuote: (rid) => _jumpTo(rid),
    );

    Widget row = Column(
      children: [
        if (newDay)
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 12),
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
              decoration: BoxDecoration(color: scheme.surfaceContainerHigh, borderRadius: BorderRadius.circular(12)),
              child: Text(
                Fmt.dayHeader(at),
                style: TextStyle(fontSize: 11, fontWeight: FontWeight.w600, color: scheme.onSurfaceVariant),
              ),
            ),
          ),
        Padding(
          padding: EdgeInsets.only(top: first ? 8 : 2),
          child: Column(
            crossAxisAlignment: mine ? CrossAxisAlignment.end : CrossAxisAlignment.start,
            children: [
              if (isGroup && !mine && first)
                Padding(
                  padding: const EdgeInsets.only(left: 44, bottom: 3),
                  child: Text(
                    _nameOf(m['senderId'] as String),
                    style: TextStyle(fontSize: 11, fontWeight: FontWeight.w700, color: avatarColor(_nameOf(m['senderId'] as String))),
                  ),
                ),
              Row(
                mainAxisAlignment: mine ? MainAxisAlignment.end : MainAxisAlignment.start,
                crossAxisAlignment: CrossAxisAlignment.end,
                children: [
                  // Avatar cạnh cụm tin của người khác → hồ sơ đúng người gửi (vùng riêng, không giành cử chỉ của bong bóng)
                  if (!mine) SizedBox(width: 36, child: lastOfGroup ? _SenderAvatar(user: userOf(m['senderId'] as String)) : null),
                  if (mine && state == MsgState.pending)
                    Padding(
                      padding: const EdgeInsets.only(right: 4, bottom: 4),
                      child: Semantics(
                        label: 'Đang gửi',
                        child: Icon(Icons.schedule_rounded, size: 13, color: scheme.onSurfaceVariant),
                      ),
                    ),
                  if (mine && state == MsgState.failed)
                    IconButton(
                      tooltip: 'Gửi lỗi · bấm để gửi lại',
                      visualDensity: VisualDensity.compact,
                      onPressed: () => _retry(m),
                      icon: Icon(Icons.error_rounded, size: 20, color: scheme.error),
                    ),
                  Flexible(child: highlighted(m, bubble)),
                ],
              ),
              if (state == MsgState.failed)
                Padding(
                  padding: const EdgeInsets.only(top: 3, right: 4),
                  child: Text(
                    'Chưa gửi được${m['_error'] is String ? ': ${m['_error']}' : ''} · nhấn giữ để gửi lại hoặc hủy',
                    textAlign: TextAlign.end,
                    style: TextStyle(fontSize: 11, color: scheme.error),
                  ),
                )
              else if (lastOfGroup)
                Padding(
                  padding: EdgeInsets.only(top: 3, left: mine ? 0 : 44, right: 4),
                  child: Wrap(
                    crossAxisAlignment: WrapCrossAlignment.center,
                    children: [
                      Text(Fmt.time(at), style: TextStyle(fontSize: 10, color: scheme.onSurfaceVariant)),
                      if (lastMine) ...[
                        const SizedBox(width: 4),
                        Icon(seen ? Icons.done_all_rounded : Icons.done_rounded, size: 14, color: seen ? scheme.primary : scheme.onSurfaceVariant),
                        const SizedBox(width: 2),
                        Text(seen ? 'Đã xem' : 'Đã gửi', style: TextStyle(fontSize: 10, color: seen ? scheme.primary : scheme.onSurfaceVariant)),
                      ],
                    ],
                  ),
                ),
            ],
          ),
        ),
      ],
    );
    // Hiệu ứng xuất hiện chỉ cho tin vừa đến (một lần), không phát lại khi cuộn qua lại
    final born = _fresh[mid];
    if (born != null && DateTime.now().difference(born) < const Duration(milliseconds: 700)) {
      row = row
          .fx(key: ValueKey('fx$mid'))
          .fadeIn(duration: 220.ms)
          .slideY(begin: 0.25, end: 0, duration: 260.ms, curve: Curves.easeOutCubic)
          .scaleXY(begin: 0.96, end: 1, alignment: mine ? Alignment.bottomRight : Alignment.bottomLeft, duration: 260.ms);
    } else if (born != null) {
      _fresh.remove(mid);
    }
    return KeyedSubtree(key: ValueKey(mid), child: row);
  }

  /// Người còn lại của phòng riêng (null với nhóm / phòng thiếu đối phương).
  String? get _otherId =>
      _conv['type'] == 2 ? null : ((_conv['members'] as List?) ?? const []).cast<Map>().where((m) => m['id'] != me).firstOrNull?['id'] as String?;

  @override
  Widget build(BuildContext context) {
    final members = (_conv['members'] as List).cast<Map<String, dynamic>>();
    final others = members.where((m) => m['id'] != me).toList();
    final isGroup = _conv['type'] == 2;
    final title = isGroup ? _conv['name'] as String? ?? 'Nhóm' : others.firstOrNull?['displayName'] as String? ?? '';
    final groupAvatarId = isGroup ? _conv['avatarFileId'] as String? : null;
    final online = others.any((o) => ref.watch(realtimeProvider).online.contains(o['id']) || o['isOnline'] == true);
    final scheme = Theme.of(context).colorScheme;

    // Thanh cảm xúc đang mở → Back chỉ đóng thanh, không rời phòng
    return ValueListenableBuilder<bool>(
      valueListenable: _barOpen,
      builder: (context, barOpen, child) => PopScope(
        canPop: !barOpen,
        onPopInvokedWithResult: (didPop, _) {
          if (!didPop) _bar?.close();
        },
        child: child!,
      ),
      child: Scaffold(
        appBar: AppBar(
          titleSpacing: 0,
          title: InkWell(
            // Nhóm → thông tin nhóm (như cũ); chat riêng → hồ sơ người kia
            onTap: isGroup ? _openGroupInfo : (others.isNotEmpty && others.first['id'] != null ? () => openProfile(context, others.first) : null),
            borderRadius: BorderRadius.circular(10),
            child: Row(
              children: [
                if (!isGroup && others.isNotEmpty)
                  UserAvatar(others.first, radius: 19)
                else if (groupAvatarId != null)
                  ClipOval(child: SizedBox.square(dimension: 38, child: FileImage2(groupAvatarId, radius: 19)))
                else
                  CircleAvatar(
                    radius: 19,
                    backgroundColor: whiteReadable(avatarColor(title)),
                    child: const Icon(Icons.groups_rounded, color: Colors.white, size: 20),
                  ),
                const SizedBox(width: 10),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      StreakName(
                        userId: isGroup ? null : others.firstOrNull?['id'] as String?,
                        name: title,
                        style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w700),
                      ),
                      AnimatedSwitcher(
                        duration: const Duration(milliseconds: 200),
                        child: Text(
                          typing.isNotEmpty
                              ? '${typing.map(_nameOf).join(', ')} đang nhập...'
                              : (isGroup
                                    ? '${members.length} thành viên'
                                    : (online ? 'Đang hoạt động' : _lastSeenLabel(others.firstOrNull?['lastSeenAt'] as String?))),
                          key: ValueKey('${typing.length}$online'),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontSize: 12,
                            color: typing.isNotEmpty ? scheme.primary : (online ? AppColors.income : scheme.onSurfaceVariant),
                            fontWeight: FontWeight.normal,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
          actions: [
            if (isGroup) IconButton(tooltip: 'Thông tin nhóm', onPressed: _openGroupInfo, icon: const Icon(Icons.info_outline_rounded)),
            if (!isGroup && others.isNotEmpty)
              PopupMenuButton<String>(
                icon: const Icon(Icons.more_vert_rounded),
                itemBuilder: (_) => const [
                  PopupMenuItem(
                    value: 'report',
                    child: Row(
                      children: [
                        Icon(Icons.flag_rounded, size: 20, color: AppColors.warning),
                        SizedBox(width: 10),
                        Text('Báo cáo người dùng'),
                      ],
                    ),
                  ),
                  PopupMenuItem(
                    value: 'block',
                    child: Row(
                      children: [
                        Icon(Icons.block_rounded, size: 20, color: AppColors.expense),
                        SizedBox(width: 10),
                        Text('Chặn'),
                      ],
                    ),
                  ),
                ],
                onSelected: (v) async {
                  final o = others.first;
                  if (v == 'report') {
                    await reportContent(context, type: ReportTarget.user, id: o['id'] as String, userName: o['displayName'] as String);
                  } else if (await blockUser(context, ref, userId: o['id'] as String, name: o['displayName'] as String) && context.mounted) {
                    context.pop();
                  }
                },
              ),
          ],
        ),
        body: Container(
          // Nền trang trí toàn app phía sau → không phủ gradient đục lên trên
          decoration: BoxDecoration(
            gradient: BackdropSkin.decorated(context)
                ? null
                : LinearGradient(
                    begin: Alignment.topCenter,
                    end: Alignment.bottomCenter,
                    colors: [scheme.surface, Color.lerp(scheme.surface, scheme.primary, 0.05)!],
                  ),
          ),
          child: Column(
            children: [
              // Map V6: ai đang chia sẻ vị trí trực tiếp với mình trong phòng này ("Cập nhật lần cuối …" / "Tạm dừng")
              LiveShareRoomStrip(
                conversationId: id,
                directOwners: {
                  if (!isGroup)
                    for (final o in others)
                      if (o['id'] is String) o['id'] as String,
                },
              ),
              Expanded(
                child: messages.isEmpty
                    ? Center(
                        child: SingleChildScrollView(
                          child: Column(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              if (!isGroup && others.isNotEmpty)
                                Semantics(
                                  button: others.first['id'] != null,
                                  label: 'Xem trang cá nhân của ${others.first['displayName'] ?? ''}',
                                  child: Pressable(
                                    key: const ValueKey('emptyChatAvatar'),
                                    onTap: () => openProfile(context, others.first),
                                    child: UserAvatar(others.first, radius: 40),
                                  ),
                                ),
                              const SizedBox(height: 12),
                              Text(
                                title,
                                textAlign: TextAlign.center,
                                style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w800),
                              ),
                              const SizedBox(height: 4),
                              Text('Gửi lời chào để bắt đầu 👋', style: TextStyle(color: scheme.onSurfaceVariant)),
                            ],
                          ),
                        ).fx().fadeIn(duration: 300.ms).scale(begin: const Offset(0.9, 0.9)),
                      )
                    : Stack(
                        children: [
                          NotificationListener<ScrollEndNotification>(
                            // Người dùng tự cuộn về đáy → gộp tin mới (không gộp giữa lúc đang kéo để không ngắt thao tác)
                            onNotification: (_) {
                              if (_newer.isNotEmpty && _isAtBottom) setState(_fold);
                              return false;
                            },
                            child: CustomScrollView(
                              controller: scroll,
                              reverse: true,
                              center: _centerKey,
                              keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
                              slivers: [
                                // Trước sliver trung tâm = phía dưới (mọc xuống): đang nhập… (dưới cùng), rồi tin mới đến
                                SliverPadding(
                                  padding: const EdgeInsets.fromLTRB(10, 0, 12, 8),
                                  sliver: SliverToBoxAdapter(child: typing.isNotEmpty ? const _TypingBubble() : const SizedBox.shrink()),
                                ),
                                SliverPadding(
                                  padding: const EdgeInsets.symmetric(horizontal: 10).copyWith(right: 12),
                                  sliver: SliverList(
                                    delegate: SliverChildBuilderDelegate(
                                      (c, k) => _item(c, _newer.length - 1 - k),
                                      childCount: _newer.length,
                                      findChildIndexCallback: (key) {
                                        final k = _newer.indexWhere((m) => ValueKey(m['id']) == key);
                                        return k < 0 ? null : k;
                                      },
                                    ),
                                  ),
                                ),
                                SliverPadding(
                                  key: _centerKey,
                                  padding: const EdgeInsets.fromLTRB(10, 12, 12, 0),
                                  sliver: SliverList(
                                    delegate: SliverChildBuilderDelegate(
                                      (c, j) => _item(c, _newer.length + j),
                                      childCount: _older.length,
                                      findChildIndexCallback: (key) {
                                        final j = _older.indexWhere((m) => ValueKey(m['id']) == key);
                                        return j < 0 ? null : j;
                                      },
                                    ),
                                  ),
                                ),
                              ],
                            ),
                          ),
                          // Nút về tin mới nhất (khi đang đọc tin cũ)
                          Positioned(
                            right: 14,
                            bottom: 12,
                            child: IgnorePointer(
                              ignoring: _atBottom,
                              child: AnimatedScale(
                                scale: _atBottom ? 0.6 : 1,
                                duration: Motion.d(context, const Duration(milliseconds: 200)),
                                curve: Curves.easeOutBack,
                                child: AnimatedOpacity(
                                  opacity: _atBottom ? 0 : 1,
                                  duration: Motion.d(context, const Duration(milliseconds: 180)),
                                  child: _unseen > 0
                                      ? FilledButton.icon(
                                          onPressed: _scrollToBottom,
                                          icon: const Icon(Icons.arrow_downward_rounded, size: 18),
                                          label: Text(_unseen == 1 ? 'Tin mới' : '$_unseen tin mới'),
                                        )
                                      : IconButton.filledTonal(
                                          tooltip: 'Về tin mới nhất',
                                          onPressed: _scrollToBottom,
                                          icon: const Icon(Icons.keyboard_arrow_down_rounded),
                                        ),
                                ),
                              ),
                            ),
                          ),
                        ],
                      ),
              ),
              _composer(scheme),
            ],
          ),
        ),
      ),
    );
  }

  bool get _enterSends =>
      kIsWeb ||
      defaultTargetPlatform == TargetPlatform.windows ||
      defaultTargetPlatform == TargetPlatform.macOS ||
      defaultTargetPlatform == TargetPlatform.linux;

  /// Ô soạn tin: luôn nằm trên bàn phím / vùng an toàn, nhiều dòng; web/desktop Enter để gửi, Shift+Enter xuống dòng.
  Widget _composer(ColorScheme scheme) {
    final reply = _replyTo;
    return SafeArea(
      top: false,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(10, 6, 10, 10),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            AnimatedSize(
              duration: Motion.d(context, const Duration(milliseconds: 200)),
              curve: Curves.easeOutCubic,
              alignment: Alignment.bottomCenter,
              child: reply == null
                  ? const SizedBox(width: double.infinity)
                  : Container(
                      width: double.infinity,
                      margin: const EdgeInsets.only(bottom: 6),
                      padding: const EdgeInsets.fromLTRB(12, 6, 4, 6),
                      decoration: BoxDecoration(
                        color: scheme.surfaceContainerHigh,
                        borderRadius: BorderRadius.circular(14),
                        border: Border(left: BorderSide(color: scheme.primary, width: 3)),
                      ),
                      child: Row(
                        children: [
                          Icon(Icons.reply_rounded, size: 18, color: scheme.primary),
                          const SizedBox(width: 8),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  'Trả lời ${_nameOf(reply['senderId'] as String)}',
                                  style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700, color: scheme.primary),
                                ),
                                Text(
                                  messagePreview(reply),
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: TextStyle(fontSize: 12.5, color: scheme.onSurfaceVariant),
                                ),
                              ],
                            ),
                          ),
                          IconButton(
                            tooltip: 'Bỏ trả lời',
                            visualDensity: VisualDensity.compact,
                            onPressed: () => setState(() => _replyTo = null),
                            icon: const Icon(Icons.close_rounded, size: 18),
                          ),
                        ],
                      ),
                    ),
            ),
            Row(
              crossAxisAlignment: CrossAxisAlignment.end,
              children: [
                Expanded(
                  child: Container(
                    decoration: BoxDecoration(
                      color: scheme.surfaceContainerHigh,
                      borderRadius: BorderRadius.circular(26),
                      border: Border.all(color: scheme.outlineVariant.withValues(alpha: 0.4)),
                    ),
                    child: Row(
                      crossAxisAlignment: CrossAxisAlignment.end,
                      children: [
                        IconButton(
                          tooltip: 'Gửi ảnh',
                          onPressed: _sendPhoto,
                          icon: Icon(Icons.add_photo_alternate_rounded, color: scheme.primary),
                        ),
                        if (!widget.offline)
                          IconButton(
                            key: const ValueKey('chat-share-place'),
                            tooltip: 'Chia sẻ địa điểm',
                            visualDensity: VisualDensity.compact,
                            onPressed: _shareLocation,
                            icon: Icon(Icons.add_location_alt_rounded, color: scheme.primary),
                          ),
                        Expanded(
                          child: Focus(
                            onKeyEvent: (_, e) {
                              if (_enterSends &&
                                  e is KeyDownEvent &&
                                  (e.logicalKey == LogicalKeyboardKey.enter || e.logicalKey == LogicalKeyboardKey.numpadEnter) &&
                                  !HardwareKeyboard.instance.isShiftPressed) {
                                _send();
                                return KeyEventResult.handled;
                              }
                              return KeyEventResult.ignored;
                            },
                            child: TextField(
                              controller: text,
                              focusNode: _focus,
                              minLines: 1,
                              maxLines: 6,
                              keyboardType: TextInputType.multiline,
                              textInputAction: TextInputAction.newline,
                              textCapitalization: TextCapitalization.sentences,
                              onChanged: _onTextChanged,
                              decoration: const InputDecoration(
                                hintText: 'Nhắn tin...',
                                filled: false,
                                border: InputBorder.none,
                                enabledBorder: InputBorder.none,
                                focusedBorder: InputBorder.none,
                                contentPadding: EdgeInsets.fromLTRB(0, 12, 12, 12),
                              ),
                            ),
                          ),
                        ),
                        // Ô chat chật: bộ đếm chỉ hiện khi đã gần chạm trần (≥ 80%).
                        Padding(
                          padding: const EdgeInsets.only(right: 12, bottom: 14),
                          child: LimitCounter(controller: text, maxOf: (l) => l.messageMaxChars, showFromFraction: 0.8),
                        ),
                      ],
                    ),
                  ),
                ),
                const SizedBox(width: 8),
                // Chỉ nút gửi dựng lại theo nội dung ô nhập (không dựng lại cả danh sách tin mỗi lần gõ)
                ValueListenableBuilder<TextEditingValue>(
                  valueListenable: text,
                  builder: (_, v, _) {
                    final hasText = v.text.trim().isNotEmpty;
                    return AnimatedScale(
                      scale: hasText ? 1 : 0.85,
                      duration: const Duration(milliseconds: 200),
                      curve: Curves.easeOutBack,
                      child: AnimatedOpacity(
                        opacity: hasText ? 1 : 0.5,
                        duration: const Duration(milliseconds: 200),
                        child: Container(
                          width: 48,
                          height: 48,
                          decoration: BoxDecoration(
                            shape: BoxShape.circle,
                            gradient: LinearGradient(colors: [scheme.primary, accentOf(scheme.primary)]),
                          ),
                          child: IconButton(
                            tooltip: 'Gửi',
                            onPressed: hasText ? _send : null,
                            icon: Icon(Icons.send_rounded, color: scheme.onPrimary, size: 22),
                          ),
                        ),
                      ),
                    );
                  },
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

/// Một bong bóng tin: chữ có liên kết, ảnh, trích dẫn, nhãn chuyển tiếp, cảm xúc, trạng thái thu hồi.
/// Nhấn giữ / chuột phải / thao tác trợ năng → menu thao tác.
class _Bubble extends StatelessWidget {
  const _Bubble({
    required this.message,
    required this.mine,
    required this.first,
    required this.lastOfGroup,
    required this.state,
    required this.nameOf,
    required this.onMenu,
    required this.onReply,
    required this.onHold,
    required this.onOpenImage,
    required this.onTapQuote,
  });
  final Map<String, dynamic> message;
  final bool mine, first, lastOfGroup;
  final MsgState state;
  final String Function(String uid) nameOf;
  final VoidCallback onMenu, onReply, onOpenImage;
  final ReactionBarSession? Function(Rect anchor) onHold;
  final void Function(String id) onTapQuote;

  @override
  Widget build(BuildContext context) {
    final m = message;
    final scheme = Theme.of(context).colorScheme;
    final recalled = state == MsgState.recalled;
    final isImage = m['type'] == 2 && !recalled;
    // Map V5: tin địa điểm (loại 4) vẽ thẻ riêng; bản app cũ không biết loại này sẽ hiện câu dự phòng trong content.
    final isPlace = m['type'] == 4 && !recalled;
    const r = Radius.circular(20), rs = Radius.circular(6);
    final radius = BorderRadius.only(
      topLeft: !mine && !first ? rs : r,
      bottomLeft: !mine && !lastOfGroup ? rs : (mine ? r : rs),
      topRight: mine && !first ? rs : r,
      bottomRight: mine && !lastOfGroup ? rs : (mine ? rs : r),
    );
    final onBubble = mine && !recalled ? scheme.onPrimary : scheme.onSurface;
    final reply = m['replyTo'] is Map ? (m['replyTo'] as Map).cast<String, dynamic>() : null;

    Widget content;
    if (recalled) {
      content = Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(Icons.undo_rounded, size: 15, color: scheme.onSurfaceVariant),
          const SizedBox(width: 6),
          Flexible(
            child: Text(
              'Tin nhắn đã được thu hồi',
              style: TextStyle(fontStyle: FontStyle.italic, color: scheme.onSurfaceVariant, fontSize: 14),
            ),
          ),
        ],
      );
    } else if (isImage) {
      content = Pressable(
        onTap: onOpenImage,
        child: Semantics(
          image: true,
          label: 'Ảnh · chạm để xem',
          child: ClipRRect(
            borderRadius: radius,
            child: SizedBox(width: 210, height: 210, child: FileImage2(m['content'] as String, radius: 0)),
          ),
        ),
      );
    } else if (isPlace) {
      content = SharedPlaceBubble(key: ValueKey('place-bubble:${m['id']}'), message: m);
    } else {
      content = LinkifiedText(
        m['content'] as String? ?? '',
        style: TextStyle(color: onBubble, fontSize: 15, height: 1.3),
        linkColor: mine ? scheme.onPrimary : scheme.primary,
      );
    }

    final quote = reply == null
        ? null
        : GestureDetector(
            onTap: () => onTapQuote(reply['id'] as String),
            child: Container(
              margin: EdgeInsets.fromLTRB(isImage || isPlace ? 6 : 0, isImage || isPlace ? 6 : 0, isImage || isPlace ? 6 : 0, 6),
              padding: const EdgeInsets.fromLTRB(8, 4, 8, 4),
              decoration: BoxDecoration(
                color: (mine ? scheme.onPrimary : scheme.primary).withValues(alpha: 0.12),
                borderRadius: BorderRadius.circular(10),
                border: Border(left: BorderSide(color: mine ? scheme.onPrimary : scheme.primary, width: 3)),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    nameOf(reply['senderId'] as String? ?? ''),
                    style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.w700, color: onBubble),
                  ),
                  Text(
                    reply['isRecalled'] == true
                        ? 'Tin nhắn đã được thu hồi'
                        : reply['isHidden'] == true
                        ? 'Tin nhắn không còn hiển thị'
                        : messagePreview(reply),
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(fontSize: 12.5, color: onBubble.withValues(alpha: 0.85)),
                  ),
                ],
              ),
            ),
          );

    final box = Container(
      constraints: BoxConstraints(maxWidth: MediaQuery.sizeOf(context).width * 0.72),
      padding: isImage || isPlace ? const EdgeInsets.all(3) : const EdgeInsets.symmetric(horizontal: 14, vertical: 9),
      decoration: BoxDecoration(
        gradient: mine && !recalled
            ? LinearGradient(begin: Alignment.topLeft, end: Alignment.bottomRight, colors: [scheme.primary, accentOf(scheme.primary)])
            : null,
        color: recalled ? Colors.transparent : (mine ? null : scheme.surfaceContainerHighest),
        border: recalled ? Border.all(color: scheme.outlineVariant) : null,
        borderRadius: radius,
        boxShadow: mine && !recalled ? [BoxShadow(color: scheme.primary.withValues(alpha: 0.18), blurRadius: 8, offset: const Offset(0, 3))] : null,
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          if (m['isForwarded'] == true && !recalled)
            Padding(
              padding: EdgeInsets.fromLTRB(isImage || isPlace ? 8 : 0, isImage || isPlace ? 4 : 0, 0, 4),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(Icons.forward_rounded, size: 13, color: onBubble.withValues(alpha: 0.75)),
                  const SizedBox(width: 4),
                  Text(
                    'Đã chuyển tiếp',
                    style: TextStyle(fontSize: 11, fontStyle: FontStyle.italic, color: onBubble.withValues(alpha: 0.75)),
                  ),
                ],
              ),
            ),
          ?quote,
          content,
        ],
      ),
    );

    final reactions = recalled ? const [] : (m['reactions'] as List? ?? const []);
    final myReaction = m['myReaction'] as int?;
    final withReactions = reactions.isEmpty
        ? box
        : Column(
            crossAxisAlignment: mine ? CrossAxisAlignment.end : CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              box,
              Transform.translate(
                offset: const Offset(0, -4),
                child: Semantics(
                  button: true,
                  label: 'Cảm xúc: ${reactions.map((r) => '${reactionEmojiOf((r['kind'] as num).toInt())} ${r['count']}').join(', ')}',
                  excludeSemantics: true,
                  child: Builder(
                    // Chạm cụm cảm xúc → mở ngay thanh chọn, không cần giữ
                    builder: (c) => GestureDetector(
                      onTap: () => c.findAncestorStateOfType<MessageGesturesState>()?.openBar(),
                      child: Container(
                        constraints: const BoxConstraints(minHeight: 24),
                        padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
                        decoration: BoxDecoration(
                          color: scheme.surfaceContainerHigh,
                          borderRadius: BorderRadius.circular(12),
                          border: Border.all(color: myReaction != null ? scheme.primary : scheme.outlineVariant.withValues(alpha: 0.5)),
                        ),
                        child: Wrap(
                          spacing: 4,
                          children: [
                            for (final r in reactions)
                              Text(
                                '${reactionEmojiOf((r['kind'] as num).toInt())}${(r['count'] as num) > 1 ? ' ${r['count']}' : ''}',
                                style: const TextStyle(fontSize: 12.5),
                              ),
                          ],
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ],
          );

    final canReply = state == MsgState.sent;
    return Semantics(
      // Lối thay thế không cần vuốt / giữ (TalkBack, VoiceOver, bàn phím)
      customSemanticsActions: {
        const CustomSemanticsAction(label: 'Thao tác tin nhắn'): onMenu,
        if (canReply) const CustomSemanticsAction(label: 'Trả lời'): onReply,
      },
      child: MessageGestures(canReply: canReply, mine: mine, onReply: onReply, onMenu: onMenu, onHold: onHold, child: withReactions),
    );
  }
}

/// Bảng chọn cuộc trò chuyện để chuyển tiếp — chọn nhiều, xác nhận rõ trước khi gửi.
class _ForwardSheet extends StatefulWidget {
  const _ForwardSheet({required this.conversations, required this.me, required this.preview});
  final List<Map<String, dynamic>> conversations;
  final String? me;
  final String preview;

  @override
  State<_ForwardSheet> createState() => _ForwardSheetState();
}

class _ForwardSheetState extends State<_ForwardSheet> {
  final _selected = <String>{};
  String _filter = '';

  String _title(Map<String, dynamic> c) {
    if (c['type'] == 2) return c['name'] as String? ?? 'Nhóm';
    final others = (c['members'] as List).cast<Map<String, dynamic>>().where((x) => x['id'] != widget.me);
    return others.firstOrNull?['displayName'] as String? ?? 'Trò chuyện';
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final key = Fmt.fold(_filter);
    final list = [
      for (final c in widget.conversations)
        if (key.isEmpty || Fmt.fold(_title(c)).contains(key)) c,
    ];
    return FormSheetBody(
      padding: const EdgeInsets.fromLTRB(16, 8, 16, 16),
      action: FilledButton.icon(
        style: FilledButton.styleFrom(minimumSize: const Size.fromHeight(50)),
        onPressed: _selected.isEmpty
            ? null
            : () => Navigator.pop(context, [
                for (final c in widget.conversations)
                  if (_selected.contains(c['id'])) c,
              ]),
        icon: const Icon(Icons.forward_rounded),
        label: Text(_selected.isEmpty ? 'Chọn cuộc trò chuyện' : 'Chuyển tiếp (${_selected.length})'),
      ),
      children: [
        Row(
          children: [
            const Expanded(
              child: Text('Chuyển tiếp tới', style: TextStyle(fontSize: 18, fontWeight: FontWeight.w800)),
            ),
            IconButton(tooltip: 'Đóng', onPressed: () => Navigator.pop(context), icon: const Icon(Icons.close_rounded)),
          ],
        ),
        Container(
          padding: const EdgeInsets.all(10),
          margin: const EdgeInsets.only(bottom: 10),
          decoration: BoxDecoration(color: scheme.surfaceContainerHigh, borderRadius: BorderRadius.circular(12)),
          child: Text(
            widget.preview,
            maxLines: 3,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(color: scheme.onSurfaceVariant),
          ),
        ),
        PillSearchField(hint: 'Tìm cuộc trò chuyện', onChanged: (v) => setState(() => _filter = v)),
        const SizedBox(height: 8),
        ConstrainedBox(
          constraints: BoxConstraints(maxHeight: MediaQuery.sizeOf(context).height * 0.45),
          child: ListView(
            shrinkWrap: true,
            children: [
              if (list.isEmpty)
                const Padding(
                  padding: EdgeInsets.all(16),
                  child: Center(child: Text('Không có cuộc trò chuyện phù hợp')),
                ),
              for (final c in list)
                CheckboxListTile(
                  contentPadding: const EdgeInsets.symmetric(horizontal: 4),
                  value: _selected.contains(c['id']),
                  onChanged: (v) => setState(() => v == true ? _selected.add(c['id'] as String) : _selected.remove(c['id'])),
                  title: Text(
                    _title(c),
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(fontWeight: FontWeight.w600),
                  ),
                  secondary: Icon(c['type'] == 2 ? Icons.groups_rounded : Icons.person_rounded),
                ),
            ],
          ),
        ),
      ],
    );
  }
}

/// Bong bóng "đang nhập..." với 3 chấm nhấp nháy.
class _TypingBubble extends StatelessWidget {
  const _TypingBubble();

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Align(
      alignment: Alignment.centerLeft,
      child: Container(
        margin: const EdgeInsets.only(left: 36, top: 8),
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
        decoration: BoxDecoration(color: scheme.surfaceContainerHighest, borderRadius: BorderRadius.circular(18)),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            for (var i = 0; i < 3; i++)
              Container(
                    width: 7,
                    height: 7,
                    margin: const EdgeInsets.symmetric(horizontal: 2),
                    decoration: BoxDecoration(color: scheme.onSurfaceVariant, shape: BoxShape.circle),
                  )
                  .animate(onPlay: (c) => Motion.reduced ? null : c.repeat())
                  .fadeIn(delay: (i * 150).ms, duration: 300.ms)
                  .moveY(begin: 0, end: -4, duration: 300.ms, curve: Curves.easeOut)
                  .then()
                  .moveY(begin: 0, end: 4, duration: 300.ms, curve: Curves.easeIn),
          ],
        ),
      ),
    ).fx().fadeIn(duration: 200.ms).scale(begin: const Offset(0.8, 0.8), alignment: Alignment.bottomLeft);
  }
}

/// Avatar người gửi cạnh cụm tin: chạm → trang cá nhân của đúng người đó. Không rõ người (đã rời nhóm, thiếu Id) → chỉ hiển thị.
class _SenderAvatar extends StatelessWidget {
  const _SenderAvatar({required this.user});
  final Map<String, dynamic> user;

  @override
  Widget build(BuildContext context) {
    final avatar = UserAvatar(user, radius: 14);
    if (user['id'] == null) return avatar;
    return Semantics(
      button: true,
      label: 'Xem trang cá nhân của ${user['displayName'] ?? ''}',
      excludeSemantics: true,
      child: Pressable(key: ValueKey('senderAvatar:${user['id']}'), onTap: () => openProfile(context, user), child: avatar),
    );
  }
}
