import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../core/motion.dart';
import '../core/ui.dart';
import '../data/background.dart' show refreshHomeWidgetNow;
import '../data/quick_entry/quick_entry_repo.dart';
import '../data/quick_entry/quick_prefs.dart';
import '../data/session.dart';
import '../providers.dart';
import 'quick_entry.dart' show quickEntryRepoOf;
import 'quick_entry_voice.dart';

/// Cài đặt Nhập nhanh và giọng nói của tài khoản đang dùng (khách tách riêng). Sửa trên bản nháp, xem trước tại chỗ, bấm Lưu mới ghi.
class QuickEntrySettingsPage extends ConsumerStatefulWidget {
  const QuickEntrySettingsPage({super.key});

  @override
  ConsumerState<QuickEntrySettingsPage> createState() => _QuickEntrySettingsPageState();
}

class _QuickEntrySettingsPageState extends ConsumerState<QuickEntrySettingsPage> {
  late final QuickEntryRepo _repo = quickEntryRepoOf(ref);
  late QuickPrefs _saved = QuickPrefs.load(_repo), p = _saved;

  bool get _dirty => p != _saved;
  void _set(QuickPrefs v) => setState(() => p = v);

  Future<void> _save() async {
    if (_repo.owner != QuickEntryRepo.ownerOf(ref.read(sessionProvider).userId)) {
      showToast(context, 'Tài khoản đã đổi, hãy mở lại màn này', error: true);
      return;
    }
    p.save(_repo);
    setState(() => _saved = p);
    ref.read(storeProvider).notifyRemoteApplied(); // các màn phía sau dựng lại, lượt đang nghe tự hủy, widget gửi dữ liệu mới
    unawaited(refreshHomeWidgetNow(services));
    showToast(context, 'Đã lưu cài đặt Nhập nhanh');
    await WidgetsBinding.instance.endOfFrame; // PopScope biết là không còn thay đổi
    if (mounted) await Navigator.of(context).maybePop();
  }

  Widget _switch(String id, String title, String subtitle, bool value, ValueChanged<bool>? onChanged) => SwitchListTile(
    key: ValueKey('qs-$id'),
    contentPadding: const EdgeInsets.symmetric(horizontal: 14),
    value: value,
    onChanged: onChanged,
    title: Text(title),
    subtitle: Text(subtitle, style: const TextStyle(fontSize: 12.5)),
  );

  Widget _group(String title, List<Widget> children) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      const SizedBox(height: 14),
      SectionTitle(title),
      AppCard(
        padding: const EdgeInsets.symmetric(vertical: 4),
        child: Column(children: children),
      ),
    ],
  );

  @override
  Widget build(BuildContext context) {
    final session = ref.watch(sessionProvider);
    final voiceable = ref.watch(speechEngineProvider).supported;
    final scheme = Theme.of(context).colorScheme;
    if (!session.can(Perm.giaoDich)) {
      return Scaffold(
        appBar: AppBar(title: const Text('Nhập nhanh')),
        body: const EmptyState(icon: Icons.lock_outline_rounded, title: 'Tài khoản này chưa có quyền ghi giao dịch'),
      );
    }
    final voice = voiceable && p.voice;
    ValueChanged<bool>? on(bool ok, QuickPrefs Function(bool) next) => ok ? (v) => _set(next(v)) : null;
    return PopScope(
      canPop: !_dirty,
      onPopInvokedWithResult: (didPop, _) async {
        if (didPop) return;
        if (await confirm(context, 'Bỏ thay đổi?', message: 'Cài đặt chưa được lưu.', ok: 'Bỏ thay đổi', danger: true) && context.mounted) {
          setState(() => p = _saved);
          await WidgetsBinding.instance.endOfFrame;
          if (context.mounted) await Navigator.of(context).maybePop();
        }
      },
      child: Scaffold(
        appBar: AppBar(
          title: const Text('Nhập nhanh'),
          actions: [TextButton(key: const ValueKey('qs-reset'), onPressed: () => _set(const QuickPrefs()), child: const Text('Mặc định'))],
        ),
        bottomNavigationBar: SafeArea(
          minimum: const EdgeInsets.fromLTRB(16, 8, 16, 12),
          child: Row(
            children: [
              Expanded(
                child: OutlinedButton(
                  key: const ValueKey('qs-cancel'),
                  style: OutlinedButton.styleFrom(minimumSize: const Size(64, 52)),
                  onPressed: _dirty ? () => _set(_saved) : null,
                  child: const Text('Hủy'),
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                flex: 2,
                child: FormSaveButton(key: const ValueKey('qs-save'), label: 'Lưu', onPressed: _dirty ? _save : null),
              ),
            ],
          ),
        ),
        body: ListView(
          padding: const EdgeInsets.fromLTRB(16, 4, 16, 24),
          children: [
            _Preview(p: p, voice: voice),
            _group('Nút +', [
              _switch(
                'prefer',
                'Ưu tiên nhập nhanh',
                'Chạm nút + để gõ nhanh, giữ để nói. Tắt thì nút + mở form như trước',
                p.prefersQuick,
                (v) => _set(p.preferQuick(v)),
              ),
              _switch('fab-quick', 'Chạm mở Nhập nhanh', 'Thay cho form giao dịch', p.fabQuick, (v) => _set(p.copyWith(fabQuick: v))),
              _switch(
                'fab-hold',
                'Giữ để nói',
                'Thả tay để dừng, kéo sang trái để hủy. Lần đầu dùng cách chạm để cấp quyền micro',
                p.fabHold,
                on(voice, (v) => p.copyWith(fabHold: v)),
              ),
              _switch('fab-swipe', 'Vuốt lên để chọn cách nhập', 'Gõ, nói, chi, thu, chuyển tiền, chụp đơn', p.fabSwipe, (v) => _set(p.copyWith(fabSwipe: v))),
            ]),
            if (voiceable)
              _group('Giọng nói', [
                _switch(
                  'voice',
                  'Nhập bằng giọng nói',
                  'Công tắc chung: tắt thì mọi nút nói đều tắt, kể cả trên widget',
                  p.voice,
                  (v) => _set(p.copyWith(voice: v)),
                ),
                _switch(
                  'voice-button',
                  'Micro trong Nhập nhanh',
                  'Nút nói cạnh ô gõ và nút Nói thêm',
                  p.voiceButton,
                  on(voice, (v) => p.copyWith(voiceButton: v)),
                ),
                _switch('voice-home', 'Micro ở Tổng quan', 'Trên thẻ Nhập nhanh', p.voiceHome, on(voice, (v) => p.copyWith(voiceHome: v))),
                _switch('voice-tx', 'Micro ở Giao dịch', 'Cạnh nút thêm trong danh sách và lịch', p.voiceTx, on(voice, (v) => p.copyWith(voiceTx: v))),
                _switch(
                  'voice-form',
                  'Micro trong form giao dịch',
                  'Cạnh số tiền. Chỉ điền ô trống, ô đã nhập thì hỏi trước',
                  p.voiceForm,
                  on(voice, (v) => p.copyWith(voiceForm: v)),
                ),
                _switch(
                  'auto-stop',
                  'Tự dừng khi ngừng nói',
                  'Khi chạm để nói. Nếu hay bị cắt câu, chọn Chậm hoặc tắt; nút Dừng luôn có',
                  p.autoStop,
                  on(voice, (v) => p.copyWith(autoStop: v)),
                ),
                if (p.autoStop)
                  Padding(
                    padding: const EdgeInsets.fromLTRB(14, 0, 14, 8),
                    child: Wrap(
                      spacing: 8,
                      runSpacing: 4,
                      children: [
                        for (final e in QuickPrefs.silences.entries)
                          ChoiceChip(
                            key: ValueKey('qs-silence-${e.key}'),
                            label: Text(e.value),
                            selected: p.silenceMs == e.key,
                            onSelected: voice ? (_) => _set(p.copyWith(silenceMs: e.key)) : null,
                          ),
                      ],
                    ),
                  ),
                _switch('preview', 'Xem trước khi đang nói', 'Hiện khoản tạm tính ngay trong lúc nghe', p.preview, on(voice, (v) => p.copyWith(preview: v))),
                _switch(
                  'loop',
                  'Nói liên tục trong Nhập nhanh',
                  'Xong một câu thì nghe câu tiếp, tối đa 60 giây. Dừng khi bấm Kết thúc hoặc không ai nói',
                  p.loop,
                  on(voice, (v) => p.copyWith(loop: v)),
                ),
                _switch(
                  'commands',
                  'Sửa nháp bằng lời',
                  'Ví dụ “xóa khoản cà phê”, “sửa tiền phở thành 40 nghìn”. Chỉ sửa nháp, không đụng khoản đã lưu',
                  p.commands,
                  on(voice, (v) => p.copyWith(commands: v)),
                ),
                _switch('hold', 'Giữ nút micro để nói', 'Chạm để nói vẫn dùng được', p.holdToTalk, on(voice, (v) => p.copyWith(holdToTalk: v))),
              ]),
            _group('Widget', [
              if (voiceable) ...[
                _switch(
                  'widget-home',
                  'Nói từ widget màn hình chính',
                  'Chỉ có tác dụng khi widget có nút Nói để nhập',
                  p.voiceWidgetHome,
                  on(voice, (v) => p.copyWith(voiceWidgetHome: v)),
                ),
                _switch(
                  'widget-lock',
                  'Nói từ widget màn hình khóa',
                  'Bấm widget sẽ mở LinTin, bạn chạm thêm một lần để nói',
                  p.voiceWidgetLock,
                  on(voice, (v) => p.copyWith(voiceWidgetLock: v)),
                ),
              ],
              ListTile(
                key: const ValueKey('qs-widgets'),
                contentPadding: const EdgeInsets.symmetric(horizontal: 14),
                title: const Text('Cấu hình widget'),
                subtitle: const Text('Thêm nút Nói để nhập, Gõ nhanh vào widget', style: TextStyle(fontSize: 12.5)),
                trailing: const Icon(Icons.chevron_right_rounded),
                onTap: () => context.push('/settings/widgets'),
              ),
            ]),
            _group('Màn Nhập nhanh', [
              Padding(
                padding: const EdgeInsets.fromLTRB(14, 10, 14, 4),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    const Text('Khung hiển thị', style: TextStyle(fontSize: 16)),
                    const SizedBox(height: 8),
                    Wrap(
                      spacing: 8,
                      runSpacing: 4,
                      children: [
                        for (final m in QuickSheetMode.values)
                          ChoiceChip(
                            key: ValueKey('qs-sheet-${m.name}'),
                            label: Text(m.label),
                            selected: p.sheet == m,
                            onSelected: (_) => _set(p.copyWith(sheet: m)),
                          ),
                      ],
                    ),
                    const SizedBox(height: 4),
                    Text(p.sheet.hint, style: TextStyle(fontSize: 12.5, color: scheme.onSurfaceVariant)),
                  ],
                ),
              ),
              _switch(
                'keyboard',
                'Tự mở bàn phím',
                'Khi nháp đang trống. Nút Gõ nhanh của widget luôn mở bàn phím',
                p.autoKeyboard,
                (v) => _set(p.copyWith(autoKeyboard: v)),
              ),
              _switch(
                'swipe',
                'Vuốt trái để bỏ dòng',
                'Nút thùng rác luôn có. Bỏ nhầm thì bấm Hoàn tác',
                p.swipeRemove,
                (v) => _set(p.copyWith(swipeRemove: v)),
              ),
              _switch('group', 'Nhóm theo lượt nói', 'Bỏ cả lượt nói trong một lần bấm', p.groupSegments, (v) => _set(p.copyWith(groupSegments: v))),
              _switch('haptics', 'Rung khi thao tác', 'Bắt đầu nói, bỏ dòng, lưu xong', p.haptics, (v) => _set(p.copyWith(haptics: v))),
            ]),
          ],
        ),
      ),
    );
  }
}

/// Xem trước: chỗ nào sẽ có nút, nút + làm gì. Không bấm được.
class _Preview extends StatelessWidget {
  const _Preview({required this.p, required this.voice});
  final QuickPrefs p;
  final bool voice;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    Widget spot(String label, bool on) => AnimatedOpacity(
      duration: Motion.d(context, const Duration(milliseconds: 350)),
      opacity: on ? 1 : 0.35,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          AnimatedContainer(
            duration: Motion.d(context, const Duration(milliseconds: 350)),
            curve: Curves.easeOutCubic,
            width: 44,
            height: 44,
            decoration: BoxDecoration(color: on ? scheme.primary : scheme.surfaceContainerHighest, shape: BoxShape.circle),
            child: Icon(on ? Icons.mic_rounded : Icons.mic_off_rounded, size: 22, color: on ? scheme.onPrimary : scheme.onSurfaceVariant),
          ),
          const SizedBox(height: 4),
          Text(label, style: const TextStyle(fontSize: 12)),
        ],
      ),
    );
    return AppCard(
      key: const ValueKey('qs-preview'),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Wrap(
            spacing: 18,
            runSpacing: 10,
            children: [
              spot('Nhập nhanh', voice && p.voiceButton),
              spot('Tổng quan', voice && p.voiceHome),
              spot('Giao dịch', voice && p.voiceTx),
              spot('Form', voice && p.voiceForm),
              spot('Widget', voice && (p.voiceWidgetHome || p.voiceWidgetLock)),
            ],
          ),
          const SizedBox(height: 12),
          Text(
            'Nút +: chạm ${p.fabQuick ? 'mở Nhập nhanh' : 'mở form'}'
            '${voice && p.fabHold ? ', giữ để nói' : ''}${p.fabSwipe ? ', vuốt lên chọn cách nhập' : ''}.',
            style: TextStyle(color: scheme.onSurfaceVariant),
          ),
        ],
      ),
    );
  }
}
