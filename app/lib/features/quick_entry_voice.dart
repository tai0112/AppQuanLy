import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:geolocator/geolocator.dart' show Geolocator;

import '../core/motion.dart';
import '../core/theme.dart' show kSheetAnim;
import '../core/ui.dart';
import '../data/local_store.dart';
import '../data/quick_entry/quick_entry_repo.dart';
import '../data/quick_entry/speech_engine_device.dart';
import '../data/quick_entry/voice_input.dart';
import '../data/session.dart';
import '../providers.dart';

/// Dịch vụ nhận diện của điện thoại (test thay bằng bản giả). Tạo đối tượng không mở micro, không xin quyền.
final speechEngineProvider = Provider<SpeechEngine>((_) => DeviceSpeechEngine());

/// Một lượt nghe cho cả app: Tổng quan và màn Nhập nhanh dùng chung.
final voiceInputProvider = Provider<VoiceInput>((ref) {
  final voice = VoiceInput(ref.watch(speechEngineProvider));
  final life = AppLifecycleListener(onStateChange: voice.onLifecycle);
  final session = ref.read(sessionProvider);
  final store = ref.read(storeProvider);
  var user = session.userId;
  // Nghe trực tiếp phiên và kho: đổi tài khoản, mất quyền, tắt tính năng đều hủy, kể cả khi màn đang bị che.
  void changed() {
    final same = session.userId == user;
    user = session.userId;
    if (!voice.visible || (same && voiceEnabled(store, session, voice.engine))) return;
    unawaited(voice.reset());
  }

  session.addListener(changed);
  store.addListener(changed);
  ref.onDispose(() {
    session.removeListener(changed);
    store.removeListener(changed);
    life.dispose();
    voice.dispose();
  });
  return voice;
});

/// Nhập bằng giọng nói dùng được: đúng nền tảng, Nhập nhanh đang bật, có quyền giao dịch, tài khoản này chưa tắt giọng nói.
bool voiceEnabled(LocalStore store, Session session, SpeechEngine engine) =>
    engine.supported && QuickEntryRepo.enabled(store) && session.can(Perm.giaoDich) && QuickEntryRepo(store, QuickEntryRepo.ownerOf(session.userId)).voice;

/// Giải thích trước lần dùng đầu, TRƯỚC hộp thoại xin quyền của hệ điều hành. true = tiếp tục.
Future<bool> showVoiceIntro(BuildContext context) async =>
    await showModalBottomSheet<bool>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      sheetAnimationStyle: kSheetAnim,
      builder: (ctx) => SafeArea(
        child: SingleChildScrollView(
          padding: const EdgeInsets.fromLTRB(20, 0, 20, 16),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              const FormSheetHeader(title: 'Nhập bằng giọng nói', icon: Icons.mic_rounded),
              const Text(
                'LinTin dùng micro để chuyển lời nói thành nội dung thu chi. Tùy thiết bị, dịch vụ nhận diện của hệ điều hành có thể gửi âm thanh '
                'qua mạng. LinTin không lưu tệp âm thanh. Bạn có thể kiểm tra và sửa trước khi lưu.',
                style: TextStyle(height: 1.45),
              ),
              const SizedBox(height: 16),
              FilledButton(key: const ValueKey('voice-intro-ok'), onPressed: () => Navigator.pop(ctx, true), child: const Text('Tiếp tục')),
              TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Để sau, tôi gõ chữ')),
            ],
          ),
        ),
      ),
    ) ??
    false;

/// Khung trạng thái của lượt nói: đang nghe, lỗi, đoạn chờ quyết định, đoạn vừa thêm.
class VoicePanel extends StatelessWidget {
  const VoicePanel({super.key, required this.voice, required this.onRetry, required this.onUndo, this.lean = false});
  final VoiceInput voice;

  /// Nói thêm và Bỏ lượt đã có sẵn trên màn: đoạn vừa thêm chỉ còn một hàng, nhường chỗ cho danh sách.
  final bool lean;
  final VoidCallback onRetry;

  /// Bỏ các dòng của lượt nói (mã lượt).
  final ValueChanged<String> onUndo;

  static const _small = Size(64, 44);

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final v = voice;
    final issue = v.issue, offer = v.offer, added = v.added;
    if (lean && added != null && issue == null && offer == null && !v.busy) return _addedRow(context, added.count, added.text);
    return Container(
      key: const ValueKey('voice-panel'),
      margin: const EdgeInsets.only(top: 10),
      padding: const EdgeInsets.fromLTRB(12, 12, 12, 8),
      decoration: BoxDecoration(color: scheme.primaryContainer.withValues(alpha: 0.45), borderRadius: BorderRadius.circular(16)),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (v.busy) ..._listening(context),
          if (issue != null) ...[
            _head(context, Icons.mic_off_rounded, issue.title, color: scheme.error),
            const SizedBox(height: 4),
            Text(issue.hint, style: const TextStyle(fontSize: 13)),
          ],
          if (offer != null) ...[
            if (issue != null) const SizedBox(height: 10),
            _head(context, Icons.help_outline_rounded, switch (offer.why) {
              VoiceOfferWhy.partialOnly => 'Mới nghe được một phần — kiểm tra rồi chọn',
              VoiceOfferWhy.draftChanged => 'Bản nháp đã đổi trong lúc nghe — nối thêm đoạn này?',
              VoiceOfferWhy.refused => offer.message ?? 'Không nối được đoạn này',
            }),
            _quote(offer.text),
          ],
          if (added != null) ...[_head(context, Icons.check_circle_rounded, 'Đã thêm ${added.count} khoản vào nháp, chưa lưu'), _quote(added.text, lines: 2)],
          if (!v.busy)
            Wrap(
              spacing: 4,
              children: [
                if (offer != null)
                  FilledButton(
                    key: const ValueKey('voice-use'),
                    style: FilledButton.styleFrom(minimumSize: _small),
                    onPressed: () {
                      v.useOffer();
                      // Vẫn không nối được: khung không đổi nên phải báo, nếu không nút trông như hỏng.
                      if (v.offer?.message case final why? when offer.why == VoiceOfferWhy.refused) showToast(context, why, error: true);
                    },
                    child: Text(switch (offer.why) {
                      VoiceOfferWhy.partialOnly => 'Dùng đoạn này',
                      VoiceOfferWhy.draftChanged => 'Nối thêm',
                      VoiceOfferWhy.refused => 'Thử nối lại',
                    }),
                  ),
                if (issue == VoiceIssue.permission) const TextButton(onPressed: Geolocator.openAppSettings, child: Text('Mở Cài đặt')),
                // Còn đoạn chờ quyết định: nói lại sẽ làm mất đoạn đó → chỉ có dùng hoặc bỏ
                if (issue != null && offer == null) TextButton(key: const ValueKey('voice-retry'), onPressed: onRetry, child: const Text('Thử lại')),
                if (added != null && offer == null) TextButton(key: const ValueKey('voice-more'), onPressed: onRetry, child: const Text('Nói thêm')),
                if (added != null)
                  TextButton(
                    key: const ValueKey('voice-undo'),
                    onPressed: () {
                      onUndo(added.segment);
                      v.dismiss();
                    },
                    child: const Text('Bỏ đoạn vừa nói'),
                  ),
                TextButton(key: const ValueKey('voice-dismiss'), onPressed: v.dismiss, child: Text(offer != null ? 'Bỏ qua' : 'Đóng')),
              ],
            ),
        ],
      ),
    );
  }

  Widget _addedRow(BuildContext context, int count, String text) {
    final scheme = Theme.of(context).colorScheme;
    return Container(
      key: const ValueKey('voice-panel'),
      margin: const EdgeInsets.only(top: 4),
      padding: const EdgeInsets.only(left: 12),
      decoration: BoxDecoration(color: scheme.primaryContainer.withValues(alpha: 0.45), borderRadius: BorderRadius.circular(14)),
      child: Row(
        children: [
          Expanded(
            child: Padding(
              padding: const EdgeInsets.symmetric(vertical: 6),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Semantics(
                    liveRegion: true,
                    child: Text('Đã thêm $count khoản, chưa lưu', style: const TextStyle(fontSize: 13.5, fontWeight: FontWeight.w700)),
                  ),
                  Text(
                    '“$text”',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(fontSize: 12.5, color: scheme.onSurfaceVariant),
                  ),
                ],
              ),
            ),
          ),
          IconButton(
            key: const ValueKey('voice-dismiss'),
            tooltip: 'Ẩn lời vừa nói',
            constraints: const BoxConstraints(minWidth: 48, minHeight: 48),
            onPressed: voice.dismiss,
            icon: const Icon(Icons.expand_less_rounded),
          ),
        ],
      ),
    );
  }

  List<Widget> _listening(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final on = voice.phase == VoicePhase.listening;
    return [
      Row(
        children: [
          _Pulse(active: on),
          const SizedBox(width: 10),
          Expanded(
            child: Semantics(
              liveRegion: true,
              child: Text(switch (voice.phase) {
                VoicePhase.listening => 'Đang nghe…',
                VoicePhase.finishing => 'Đã dừng, chờ kết quả…',
                _ => 'Đang mở micro…',
              }, style: const TextStyle(fontWeight: FontWeight.w700)),
            ),
          ),
        ],
      ),
      const SizedBox(height: 8),
      Text(
        voice.partial.isEmpty ? 'Ví dụ: “Sáng ăn phở ba mươi lăm nghìn, chiều đổ xăng một trăm nghìn”' : voice.partial,
        key: const ValueKey('voice-partial'),
        style: TextStyle(height: 1.4, color: voice.partial.isEmpty ? scheme.onSurfaceVariant : null),
      ),
      const SizedBox(height: 8),
      Wrap(
        spacing: 8,
        children: [
          if (on)
            FilledButton.icon(
              key: const ValueKey('voice-stop'),
              style: FilledButton.styleFrom(minimumSize: _small),
              onPressed: voice.stop,
              icon: const Icon(Icons.stop_rounded),
              label: const Text('Dừng'),
            ),
          TextButton(key: const ValueKey('voice-cancel'), onPressed: voice.cancel, child: const Text('Hủy')),
        ],
      ),
    ];
  }

  Widget _head(BuildContext context, IconData icon, String text, {Color? color}) => Row(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      Icon(icon, size: 20, color: color ?? Theme.of(context).colorScheme.primary),
      const SizedBox(width: 8),
      Expanded(
        child: Semantics(
          liveRegion: true,
          child: Text(
            text,
            style: TextStyle(fontWeight: FontWeight.w700, color: color),
          ),
        ),
      ),
    ],
  );

  static Widget _quote(String text, {int lines = 6}) => Padding(
    padding: const EdgeInsets.only(top: 6, bottom: 2),
    child: Text('“$text”', maxLines: lines, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 13.5, height: 1.4)),
  );
}

/// Chấm micro "thở" khi đang nghe. Chỉ chạy lúc micro mở; tôn trọng "Giảm chuyển động".
class _Pulse extends StatefulWidget {
  const _Pulse({required this.active});
  final bool active;

  @override
  State<_Pulse> createState() => _PulseState();
}

class _PulseState extends State<_Pulse> with SingleTickerProviderStateMixin {
  late final _a = AnimationController(vsync: this, duration: const Duration(milliseconds: 900));

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _sync();
  }

  @override
  void didUpdateWidget(_Pulse old) {
    super.didUpdateWidget(old);
    _sync();
  }

  void _sync() {
    if (widget.active && !Motion.of(context)) {
      if (!_a.isAnimating) _a.repeat(reverse: true);
    } else {
      _a.stop();
      _a.value = 0;
    }
  }

  @override
  void dispose() {
    _a.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return RepaintBoundary(
      child: ScaleTransition(
        scale: Tween(begin: 1.0, end: 1.18).animate(CurvedAnimation(parent: _a, curve: Curves.easeInOut)),
        child: Container(
          width: 36,
          height: 36,
          decoration: BoxDecoration(color: widget.active ? scheme.error : scheme.primary, shape: BoxShape.circle),
          child: Icon(widget.active ? Icons.mic_rounded : Icons.hourglass_top_rounded, size: 20, color: widget.active ? scheme.onError : scheme.onPrimary),
        ),
      ),
    );
  }
}
