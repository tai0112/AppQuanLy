// Thao tác trên từng tin nhắn (ER29–ER33): menu theo loại / tác giả / trạng thái, sao chép, liên kết, cảm xúc,
// chuyển tiếp, nháp theo phòng + tài khoản. Phần logic thuần (không phụ thuộc giao diện) có test riêng.
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:url_launcher/url_launcher.dart';

import '../core/linkify.dart';
import '../core/theme.dart';
import '../core/ui.dart';
import '../data/local_store.dart';

// ───────────────────────────────────────────── Trạng thái & menu

/// Trạng thái hiển thị của một tin: đã gửi (máy chủ xác nhận), đang gửi (trong hàng đợi), lỗi (máy chủ từ chối), đã thu hồi.
enum MsgState { sent, pending, failed, recalled }

MsgState msgStateOf(Map<String, dynamic> m) {
  if (m['isRecalled'] == true) return MsgState.recalled;
  if (m['_failed'] == true) return MsgState.failed;
  if (m['_pending'] == true) return MsgState.pending;
  return MsgState.sent;
}

enum MsgAction { copy, selectText, openLink, copyLink, reply, forward, react, saveImage, retry, cancelSend, hideForMe, recall, report }

/// Thao tác hợp lệ theo loại tin, tác giả và trạng thái — không hiện thao tác không thực hiện được.
/// [isPlace] = tin địa điểm (Map V5): không sao chép / chọn văn bản / chuyển tiếp (máy chủ cũng từ chối chuyển tiếp).
List<MsgAction> messageActionsFor({required bool mine, required bool isImage, required MsgState state, bool hasLinks = false, bool isPlace = false}) {
  switch (state) {
    case MsgState.recalled:
      return const [MsgAction.hideForMe]; // không còn nội dung để sao chép / trả lời / chuyển tiếp
    case MsgState.pending:
      return [if (!isImage) MsgAction.copy, MsgAction.cancelSend];
    case MsgState.failed:
      return [MsgAction.retry, if (!isImage) MsgAction.copy, MsgAction.cancelSend];
    case MsgState.sent:
      return [
        if (!isImage && !isPlace) ...[MsgAction.copy, MsgAction.selectText],
        if (!isImage && !isPlace && hasLinks) ...[MsgAction.openLink, MsgAction.copyLink],
        if (isImage) MsgAction.saveImage,
        MsgAction.reply,
        if (!isPlace) MsgAction.forward,
        MsgAction.hideForMe,
        if (mine) MsgAction.recall,
        if (!mine) MsgAction.report,
      ];
  }
}

/// Thả cảm xúc chỉ cho tin đã gửi, chưa thu hồi.
bool canReact(MsgState s) => s == MsgState.sent;

String msgActionLabel(MsgAction a) => switch (a) {
  MsgAction.copy => 'Sao chép',
  MsgAction.selectText => 'Chọn văn bản',
  MsgAction.openLink => 'Mở liên kết',
  MsgAction.copyLink => 'Sao chép liên kết',
  MsgAction.reply => 'Trả lời',
  MsgAction.forward => 'Chuyển tiếp',
  MsgAction.react => 'Cảm xúc',
  MsgAction.saveImage => 'Lưu ảnh',
  MsgAction.retry => 'Gửi lại',
  MsgAction.cancelSend => 'Hủy gửi',
  MsgAction.hideForMe => 'Xóa phía tôi',
  MsgAction.recall => 'Thu hồi',
  MsgAction.report => 'Báo cáo / chặn',
};

IconData msgActionIcon(MsgAction a) => switch (a) {
  MsgAction.copy => Icons.copy_rounded,
  MsgAction.selectText => Icons.text_fields_rounded,
  MsgAction.openLink => Icons.open_in_new_rounded,
  MsgAction.copyLink => Icons.link_rounded,
  MsgAction.reply => Icons.reply_rounded,
  MsgAction.forward => Icons.forward_rounded,
  MsgAction.react => Icons.add_reaction_outlined,
  MsgAction.saveImage => Icons.download_rounded,
  MsgAction.retry => Icons.refresh_rounded,
  MsgAction.cancelSend => Icons.cancel_outlined,
  MsgAction.hideForMe => Icons.delete_outline_rounded,
  MsgAction.recall => Icons.undo_rounded,
  MsgAction.report => Icons.flag_outlined,
};

bool _destructive(MsgAction a) => a == MsgAction.recall || a == MsgAction.hideForMe || a == MsgAction.cancelSend;

/// Sáu cảm xúc (giống bài viết, khớp enum ReactionKind phía máy chủ).
const messageReactions = <(int, String, String)>[
  (1, '👍', 'Thích'),
  (2, '❤️', 'Yêu thích'),
  (3, '😆', 'Haha'),
  (4, '😮', 'Ngạc nhiên'),
  (5, '😢', 'Buồn'),
  (6, '😡', 'Phẫn nộ'),
];

String reactionEmojiOf(int kind) => messageReactions.firstWhere((r) => r.$1 == kind, orElse: () => messageReactions.first).$2;

/// Số đếm cảm xúc sau khi đổi lựa chọn của mình từ [from] sang [to] (null = chưa / bỏ) — không âm, sắp theo kind.
List<Map<String, dynamic>> shiftMyReaction(List<dynamic>? reactions, int? from, int? to) {
  final counts = <int, int>{
    for (final r in reactions ?? const [])
      if (r is Map) (r['kind'] as num).toInt(): (r['count'] as num).toInt(),
  };
  if (from != to) {
    if (from != null) counts[from] = (counts[from] ?? 0) - 1;
    if (to != null) counts[to] = (counts[to] ?? 0) + 1;
  }
  return [
    for (final e in (counts.entries.toList()..sort((a, b) => a.key.compareTo(b.key))))
      if (e.value > 0) {'kind': e.key, 'count': e.value},
  ];
}

/// Đồng bộ cảm xúc CỦA MÌNH cho một tin: giữ trạng thái máy chủ đã xác nhận ([reactions], [kind]) tách khỏi ý định
/// mới nhất ([desired]). Giao diện luôn hiện = đã xác nhận + phần chênh của mình → không cộng lặp khi sự kiện của chính
/// mình về, phản hồi cũ không đè lựa chọn mới, lỗi chỉ hoàn tác phần của mình (giữ cảm xúc người khác vừa thả).
/// Mỗi tin chỉ một yêu cầu đang bay; đổi liên tiếp chỉ gửi ý định cuối.
class ReactionSync {
  ReactionSync({required List<dynamic>? reactions, required this.kind}) : reactions = reactions ?? const [], desired = kind;

  /// Trạng thái máy chủ mới nhất đã biết.
  List<dynamic> reactions;
  int? kind;

  /// Lựa chọn người dùng muốn.
  int? desired;
  bool inFlight = false;

  List<Map<String, dynamic>> get display => shiftMyReaction(reactions, kind, desired);
  bool get needsSend => !inFlight && desired != kind;
  bool get settled => !inFlight && desired == kind;

  /// Người dùng chọn / bỏ. Trả về true nếu cần gửi ngay (chưa có yêu cầu nào đang bay).
  bool choose(int? k) {
    desired = k;
    return needsSend;
  }

  /// Máy chủ trả lời yêu cầu vừa gửi (trạng thái sau khi áp). Trả về true nếu ý định đã đổi tiếp → gửi lượt sau.
  bool confirmed(List<dynamic>? r, int? mine) {
    inFlight = false;
    reactions = r ?? const [];
    kind = mine;
    return needsSend;
  }

  /// Sự kiện thời gian thực: cập nhật số đếm; của chính mình thì cập nhật lựa chọn đã xác nhận.
  /// Trả về true nếu sự kiện (cũ, đến muộn) làm lệch khỏi ý định → gửi lại ý định (PUT là idempotent).
  bool event(List<dynamic>? r, {required bool mine, int? k}) {
    reactions = r ?? const [];
    if (mine) kind = k;
    return needsSend;
  }

  /// Gửi lỗi: bỏ ý định của mình, quay về trạng thái đã xác nhận.
  void failed() {
    inFlight = false;
    desired = kind;
  }
}

/// Kết quả menu: một thao tác, hoặc chọn cảm xúc ([reaction] = 0 nghĩa là bỏ cảm xúc).
typedef MsgMenuResult = ({MsgAction action, int? reaction});

/// Bảng thao tác gọn (dưới cùng, tránh bàn phím / tai thỏ) cho một tin.
Future<MsgMenuResult?> showMessageActions(BuildContext context, {required List<MsgAction> actions, bool reactions = false, int? myReaction, String? preview}) {
  return showModalBottomSheet<MsgMenuResult>(
    context: context,
    showDragHandle: true,
    useSafeArea: true,
    isScrollControlled: true,
    sheetAnimationStyle: kSheetAnim,
    builder: (c) {
      final scheme = Theme.of(c).colorScheme;
      return SafeArea(
        child: SingleChildScrollView(
          padding: const EdgeInsets.fromLTRB(12, 0, 12, 12),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              if (preview != null && preview.isNotEmpty)
                Padding(
                  padding: const EdgeInsets.fromLTRB(8, 0, 8, 10),
                  child: Text(
                    preview,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(color: scheme.onSurfaceVariant, fontSize: 13),
                  ),
                ),
              if (reactions)
                Padding(
                  padding: const EdgeInsets.only(bottom: 8),
                  child: Wrap(
                    alignment: WrapAlignment.spaceEvenly,
                    spacing: 4,
                    runSpacing: 4,
                    children: [
                      for (final (kind, emoji, label) in messageReactions)
                        Semantics(
                          button: true,
                          selected: myReaction == kind,
                          label: myReaction == kind ? 'Bỏ cảm xúc $label' : 'Thả cảm xúc $label',
                          child: InkResponse(
                            radius: 26,
                            onTap: () => Navigator.pop(c, (action: MsgAction.react, reaction: myReaction == kind ? 0 : kind)),
                            child: AnimatedContainer(
                              duration: const Duration(milliseconds: 180),
                              padding: const EdgeInsets.all(8),
                              decoration: BoxDecoration(shape: BoxShape.circle, color: myReaction == kind ? scheme.primaryContainer : Colors.transparent),
                              child: ExcludeSemantics(child: Text(emoji, style: const TextStyle(fontSize: 26))),
                            ),
                          ),
                        ),
                    ],
                  ),
                ),
              for (final a in actions)
                ListTile(
                  dense: true,
                  leading: Icon(msgActionIcon(a), color: _destructive(a) ? scheme.error : null),
                  title: Text(
                    msgActionLabel(a),
                    style: TextStyle(color: _destructive(a) ? scheme.error : null, fontWeight: FontWeight.w600),
                  ),
                  onTap: () => Navigator.pop(c, (action: a, reaction: null)),
                ),
            ],
          ),
        ),
      );
    },
  );
}

// ───────────────────────────────────────────── Sao chép

/// Ghi văn bản nguyên văn vào clipboard. Chỉ báo "đã sao chép" khi hệ điều hành nhận thành công; không đọc lại clipboard.
Future<bool> copyToClipboard(BuildContext context, String text, {String done = 'Đã sao chép'}) async {
  try {
    await Clipboard.setData(ClipboardData(text: text));
  } catch (_) {
    if (context.mounted) showToast(context, 'Không sao chép được · thử lại', error: true);
    return false;
  }
  if (context.mounted) showToast(context, done);
  return true;
}

/// Bảng chọn một phần văn bản (giữ Unicode, xuống dòng) để sao chép đúng đoạn cần.
Future<void> showSelectableMessage(BuildContext context, String text) => showModalBottomSheet<void>(
  context: context,
  showDragHandle: true,
  useSafeArea: true,
  isScrollControlled: true,
  sheetAnimationStyle: kSheetAnim,
  builder: (c) => SafeArea(
    child: ConstrainedBox(
      constraints: BoxConstraints(maxHeight: MediaQuery.sizeOf(c).height * 0.7),
      child: SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(20, 0, 20, 24),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text('Giữ và kéo để chọn đoạn cần sao chép', style: TextStyle(fontSize: 12.5, color: Theme.of(c).colorScheme.onSurfaceVariant)),
            const SizedBox(height: 10),
            SelectableText(text, style: const TextStyle(fontSize: 16, height: 1.4)),
          ],
        ),
      ),
    ),
  ),
);

// ───────────────────────────────────────────── Liên kết

/// Mở liên kết bằng trình duyệt hệ thống. Thay trong test.
Future<bool> Function(Uri uri) chatLinkLauncher = (uri) => launchUrl(uri, mode: LaunchMode.externalApplication);

/// Mở liên kết an toàn: chỉ http/https có host; liên kết đáng ngờ hiện tên miền thật để người dùng quyết định.
/// Không gắn token, không tải xem trước. Lỗi trình duyệt / ngoại tuyến → báo rõ, không mất nháp / vị trí cuộn.
Future<bool> openChatLink(BuildContext context, String href) async {
  final uri = safeLinkUri(href);
  if (uri == null) {
    showToast(context, 'Liên kết này không được hỗ trợ', error: true);
    return false;
  }
  if (isSuspiciousLink(uri)) {
    final ok = await confirm(
      context,
      'Mở liên kết này?',
      message: 'Liên kết thực sự dẫn tới: ${uri.host}\nHãy chắc chắn bạn tin tưởng trang này trước khi mở.',
      ok: 'Vẫn mở',
    );
    if (!ok) return false;
  }
  var opened = false;
  try {
    opened = await chatLinkLauncher(uri);
  } catch (_) {
    opened = false;
  }
  if (!opened && context.mounted) {
    showToast(context, 'Không mở được liên kết · kiểm tra mạng hoặc sao chép liên kết để mở thủ công', error: true);
  }
  return opened;
}

/// Văn bản tin nhắn có liên kết bấm được (gạch chân, phân biệt màu). Nhấn giữ vẫn thuộc về bong bóng tin (mở menu),
/// nên không xung đột chọn chữ / cuộn. Liên kết dài tự xuống dòng, không tràn ở màn 320dp.
class LinkifiedText extends StatefulWidget {
  const LinkifiedText(this.text, {super.key, this.style, this.linkColor});
  final String text;
  final TextStyle? style;
  final Color? linkColor;

  @override
  State<LinkifiedText> createState() => _LinkifiedTextState();
}

class _LinkifiedTextState extends State<LinkifiedText> {
  late List<LinkSegment> _segments;
  final _recognizers = <TapGestureRecognizer>[];

  @override
  void initState() {
    super.initState();
    _parse();
  }

  @override
  void didUpdateWidget(LinkifiedText old) {
    super.didUpdateWidget(old);
    if (old.text != widget.text) _parse();
  }

  void _parse() {
    for (final r in _recognizers) {
      r.dispose();
    }
    _recognizers.clear();
    _segments = parseLinks(widget.text);
    for (final s in _segments) {
      if (s.href != null) _recognizers.add(TapGestureRecognizer()..onTap = () => openChatLink(context, s.href!));
    }
  }

  @override
  void dispose() {
    for (final r in _recognizers) {
      r.dispose();
    }
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (_recognizers.isEmpty) return Text(widget.text, style: widget.style);
    final color = widget.linkColor ?? Theme.of(context).colorScheme.primary;
    var i = 0;
    return Text.rich(
      TextSpan(
        style: widget.style,
        children: [
          for (final s in _segments)
            if (s.href == null)
              TextSpan(text: s.text)
            else
              TextSpan(
                text: s.text,
                recognizer: _recognizers[i++],
                semanticsLabel: 'Liên kết ${s.url!.host}',
                style: TextStyle(color: color, decoration: TextDecoration.underline, decorationColor: color, fontWeight: FontWeight.w600),
              ),
        ],
      ),
    );
  }
}

// ───────────────────────────────────────────── Nháp theo phòng + tài khoản

/// Nháp tin nhắn lưu trên máy theo đúng tài khoản + phòng (không trộn phòng / tài khoản; đăng xuất xoá cùng meta).
abstract final class ChatDrafts {
  static String key(String uid, String conversationId) => 'chat.draft.$uid.$conversationId';

  static String read(LocalStore store, String? uid, String conversationId) => uid == null ? '' : store.meta(key(uid, conversationId)) ?? '';

  static void write(LocalStore store, String? uid, String conversationId, String text) {
    if (uid == null) return;
    final k = key(uid, conversationId);
    final v = text.trim().isEmpty ? null : text;
    if (store.meta(k) != v) store.setMeta(k, v);
  }
}

// ───────────────────────────────────────────── Hàng đợi gửi (outbox)

/// Gộp tin trong hàng đợi (đang gửi / lỗi) của phòng vào danh sách tải từ máy chủ — không trùng: tin máy chủ đã có
/// (ack) thắng bản chờ cùng Id. Trả về danh sách mới → cũ.
List<Map<String, dynamic>> mergeOutbox(
  List<Map<String, dynamic>> server,
  Iterable<({String id, String kind, Map<String, dynamic> payload})> outbox, {
  required String conversationId,
  required String? me,
}) {
  final ids = {for (final m in server) m['id']};
  final pending = <Map<String, dynamic>>[
    for (final o in outbox)
      if ((o.kind == 'message' || o.kind == 'message_failed') && o.payload['conversationId'] == conversationId && !ids.contains(o.payload['id']))
        {...o.payload, 'senderId': me, if (o.kind == 'message') '_pending': true, if (o.kind == 'message_failed') '_failed': true},
  ];
  if (pending.isEmpty) return server;
  pending.sort((a, b) => (b['clientSentAt'] as String? ?? '').compareTo(a['clientSentAt'] as String? ?? ''));
  return [...pending, ...server];
}

/// Áp một tin từ máy chủ (ack / realtime) lên bản cùng Id trong [list] (kể cả bản chờ) — thay tại chỗ, không thêm bản sao.
/// Tin đã thu hồi không bị "hồi sinh" bởi phản hồi cũ đến muộn. Trả về true nếu Id đã có trong danh sách.
bool replaceMessage(List<Map<String, dynamic>> list, Map<String, dynamic> incoming) {
  final i = list.indexWhere((m) => m['id'] == incoming['id']);
  if (i < 0) return false;
  if (list[i]['isRecalled'] == true && incoming['isRecalled'] != true) return true;
  list[i] = incoming;
  return true;
}
