import 'dart:async';
import 'dart:typed_data';

import 'package:flutter/material.dart';

import '../core/motion.dart';
import '../core/ui.dart';
import '../data/recent_photo.dart';

/// Thẻ "Ảnh gần nhất" trên đầu màn thêm giao dịch.
///
/// - Chỉ dựng khi người dùng đã bật gợi ý (opt-in) — thẻ không xin quyền, không tự mở trình chọn ảnh.
/// - Truy vấn bất đồng bộ sau khi màn đã trượt vào; kết quả về muộn (đóng màn, đổi tài khoản, lượt mới) bị bỏ theo mã phiên.
/// - Chỉ giữ vài ảnh thu nhỏ trong bộ nhớ; ảnh đủ nét để quét chỉ được lấy khi bấm "Dùng ảnh này".
/// - Không có ảnh phù hợp / không có quyền → ẩn (Máy ảnh, Thư viện, nhập tay vẫn như cũ).
/// - Android / máy không đọc thư viện trực tiếp: thẻ gọn mở trình chọn ảnh hệ thống (ảnh mới nhất nằm đầu).
class RecentPhotoCard extends StatefulWidget {
  const RecentPhotoCard({
    super.key,
    required this.userId,
    required this.used,
    required this.onUse,
    required this.onPickOther,
    required this.onPickGallery,
    required this.onDismiss,
    this.source,
    this.startDelay = const Duration(milliseconds: 280),
  });

  /// Tài khoản đang đăng nhập — đổi tài khoản thì xoá ngay ảnh thu nhỏ cũ và truy vấn lại.
  final String? userId;

  /// Mã băm các ảnh đã dùng cho giao dịch lưu thành công (của tài khoản này) → xếp sau.
  final Set<String> used;

  /// Người dùng bấm "Dùng ảnh này": [path] là file tạm đủ nét để quét (bên nhận xoá sau khi quét).
  final Future<void> Function(String path, RecentPhotoCandidate photo) onUse;

  /// "Chọn ảnh khác" → trình chọn ảnh / máy ảnh sẵn có.
  final VoidCallback onPickOther;

  /// Mở thẳng trình chọn ảnh hệ thống (Android Photo Picker — ảnh mới nhất nằm đầu, không cần quyền đọc thư viện).
  final VoidCallback onPickGallery;
  final VoidCallback onDismiss;
  final RecentPhotoSource? source;
  final Duration startDelay;

  @override
  State<RecentPhotoCard> createState() => _RecentPhotoCardState();
}

class _RecentPhotoCardState extends State<RecentPhotoCard> with WidgetsBindingObserver {
  RecentPhotoSource get _src => widget.source ?? recentPhotoSource;

  /// Mã phiên truy vấn: mọi kết quả async so lại mã này trước khi dùng.
  int _gen = 0;
  bool _ready = false;
  PhotoPermission _perm = PhotoPermission.notDetermined;
  List<RecentPhotoCandidate> _items = const [];
  final Map<String, Uint8List> _thumbs = {};
  String? _sel;
  bool _busy = false;
  Timer? _start;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    if (!_src.inlineSupported) {
      _ready = true; // trình chọn ảnh hệ thống: không truy vấn gì
      return;
    }
    // Đợi màn trượt vào xong: truy vấn không chen vào hiệu ứng mở.
    _start = Timer(widget.startDelay, _refresh);
  }

  @override
  void didUpdateWidget(RecentPhotoCard old) {
    super.didUpdateWidget(old);
    if (old.userId != widget.userId) {
      // Đổi tài khoản: không để lộ ảnh thu nhỏ / lựa chọn của phiên trước.
      _gen++;
      _clear();
      if (_src.inlineSupported) _refresh();
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    // Quay lại app (vừa chụp màn hình / đổi quyền trong Cài đặt) → làm mới. Đang lấy ảnh để quét thì giữ nguyên.
    if (state == AppLifecycleState.resumed && _src.inlineSupported && !_busy) _refresh();
  }

  @override
  void dispose() {
    _gen++;
    _start?.cancel();
    WidgetsBinding.instance.removeObserver(this);
    _thumbs.clear();
    super.dispose();
  }

  void _clear() {
    _items = const [];
    _thumbs.clear();
    _sel = null;
    _busy = false;
  }

  Future<void> _refresh() async {
    final gen = ++_gen;
    bool stale() => !mounted || gen != _gen;
    try {
      final perm = await _src.permission();
      if (stale()) return;
      if (!perm.canRead) {
        // Quyền bị thu hồi / chưa cấp: không giữ ảnh cũ, không hỏi lại ở đây.
        setState(() {
          _perm = perm;
          _clear();
          _ready = true;
        });
        return;
      }
      final metas = await _src.latest(limit: 12);
      if (stale()) return;
      final items = RecentPhotoRanker.rank(metas, now: DateTime.now(), used: widget.used);
      final thumbs = <String, Uint8List>{};
      await Future.wait([
        for (final c in items)
          _src.thumbnail(c.meta.id).then((b) {
            if (b != null && b.isNotEmpty) thumbs[c.meta.id] = b;
          }, onError: (_) {}),
      ]);
      if (stale()) return;
      // Ảnh chưa có bản thu nhỏ trên máy vẫn gợi ý được (hiện biểu tượng); giữ ảnh người dùng đang chọn nếu còn.
      setState(() {
        _perm = perm;
        _items = items;
        _thumbs
          ..clear()
          ..addAll(thumbs);
        if (!items.any((c) => c.meta.id == _sel)) _sel = items.firstOrNull?.meta.id;
        _ready = true;
      });
    } catch (_) {
      if (stale()) return;
      setState(() {
        _clear();
        _ready = true;
      });
    }
  }

  RecentPhotoCandidate? get _current => _items.where((c) => c.meta.id == _sel).firstOrNull;

  Future<void> _use() async {
    final c = _current;
    if (c == null || _busy) return; // chống bấm hai lần
    setState(() => _busy = true);
    final gen = _gen;
    try {
      final path = await _src.exportForOcr(c.meta.id);
      if (!mounted || gen != _gen) return;
      await widget.onUse(path, c);
    } on RecentPhotoError catch (e) {
      if (!mounted) return;
      showToast(context, e.message, error: true);
      if (e.code == 'gone' || e.code == 'denied') unawaited(_refresh());
    } catch (_) {
      if (mounted) showToast(context, const RecentPhotoError('failed').message, error: true);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _manageLimited() async {
    await _src.manageLimited();
    if (mounted) unawaited(_refresh());
  }

  @override
  Widget build(BuildContext context) {
    final Widget child;
    if (!_ready) {
      child = const SizedBox(width: double.infinity, key: ValueKey('none'));
    } else if (!_src.inlineSupported) {
      child = _fallback(context);
    } else if (_items.isNotEmpty) {
      child = _card(context);
    } else if (_perm == PhotoPermission.limited) {
      child = _limited(context);
    } else {
      child = const SizedBox(width: double.infinity, key: ValueKey('none'));
    }
    final reduced = Motion.of(context);
    return AnimatedSize(
      duration: reduced ? Duration.zero : const Duration(milliseconds: 260),
      curve: Curves.easeOutCubic,
      alignment: Alignment.topCenter,
      child: AnimatedSwitcher(duration: reduced ? Duration.zero : const Duration(milliseconds: 220), child: child),
    );
  }

  Widget _shell(BuildContext context, {required Key key, required Widget child}) => Padding(
    key: key,
    padding: const EdgeInsets.only(bottom: 10),
    child: AppCard(padding: const EdgeInsets.fromLTRB(12, 10, 4, 10), child: child),
  );

  Widget _close() => IconButton(
    tooltip: 'Bỏ qua gợi ý',
    visualDensity: VisualDensity.compact,
    icon: const Icon(Icons.close_rounded, size: 20),
    onPressed: _busy ? null : widget.onDismiss,
  );

  Widget _thumb(BuildContext context, String id, double size, {bool selected = false}) {
    final scheme = Theme.of(context).colorScheme;
    final bytes = _thumbs[id];
    final px = (size * MediaQuery.devicePixelRatioOf(context)).round();
    return AnimatedContainer(
      duration: const Duration(milliseconds: 180),
      width: size,
      height: size,
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(10),
        color: scheme.surfaceContainerHighest,
        border: Border.all(color: selected ? scheme.primary : Colors.transparent, width: 2),
      ),
      clipBehavior: Clip.antiAlias,
      child: bytes == null
          ? Icon(Icons.image_outlined, color: scheme.onSurfaceVariant, size: size * 0.45)
          : Image.memory(bytes, fit: BoxFit.cover, cacheWidth: px, gaplessPlayback: true, excludeFromSemantics: true),
    );
  }

  Widget _card(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final c = _current ?? _items.first;
    final now = DateTime.now();
    final sub = [
      RecentPhotoRanker.ago(c.meta.createdAt!, now),
      if (c.used) 'đã dùng cho một giao dịch',
      if (_perm == PhotoPermission.limited) 'trong ảnh đã cấp',
    ].join(' · ');
    return _shell(
      context,
      key: const ValueKey('card'),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Semantics(label: '${c.label}, $sub', image: true, child: _thumb(context, c.meta.id, 56)),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(c.label, style: const TextStyle(fontWeight: FontWeight.w800)),
                    const SizedBox(height: 2),
                    Text(sub, style: TextStyle(fontSize: 12, color: scheme.onSurfaceVariant)),
                    if (_items.length > 1) ...[
                      const SizedBox(height: 6),
                      Wrap(
                        spacing: 6,
                        children: [
                          for (final o in _items)
                            Semantics(
                              button: true,
                              selected: o.meta.id == c.meta.id,
                              label: '${o.label} ${RecentPhotoRanker.ago(o.meta.createdAt!, now)}',
                              child: GestureDetector(
                                onTap: _busy ? null : () => setState(() => _sel = o.meta.id),
                                child: _thumb(context, o.meta.id, 30, selected: o.meta.id == c.meta.id),
                              ),
                            ),
                        ],
                      ),
                    ],
                  ],
                ),
              ),
              _close(),
            ],
          ),
          const SizedBox(height: 8),
          Wrap(
            spacing: 8,
            runSpacing: 4,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              FilledButton.tonalIcon(
                onPressed: _busy ? null : _use,
                icon: _busy
                    ? const SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2))
                    : const Icon(Icons.document_scanner_rounded, size: 18),
                label: Text(_busy ? 'Đang lấy ảnh…' : 'Dùng ảnh này'),
              ),
              TextButton(onPressed: _busy ? null : widget.onPickOther, child: const Text('Chọn ảnh khác')),
            ],
          ),
        ],
      ),
    );
  }

  Widget _limited(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return _shell(
      context,
      key: const ValueKey('limited'),
      child: Row(
        children: [
          Icon(Icons.photo_library_outlined, color: scheme.onSurfaceVariant),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Text('Chưa thấy ảnh mới', style: TextStyle(fontWeight: FontWeight.w700)),
                Text('LinTin chỉ thấy những ảnh bạn đã cấp', style: TextStyle(fontSize: 12, color: scheme.onSurfaceVariant)),
                Wrap(
                  spacing: 4,
                  children: [
                    TextButton(onPressed: _manageLimited, child: const Text('Cấp thêm ảnh')),
                    TextButton(onPressed: widget.onPickOther, child: const Text('Chọn ảnh')),
                  ],
                ),
              ],
            ),
          ),
          _close(),
        ],
      ),
    );
  }

  /// Android / không đọc thư viện trực tiếp: mở trình chọn ảnh hệ thống (không cần quyền đọc thư viện).
  Widget _fallback(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return _shell(
      context,
      key: const ValueKey('fallback'),
      child: Row(
        children: [
          Icon(Icons.screenshot_monitor_rounded, color: scheme.primary),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Text('Vừa chụp màn hình chuyển khoản?', style: TextStyle(fontWeight: FontWeight.w700)),
                Text('Ảnh mới nhất nằm đầu trình chọn ảnh', style: TextStyle(fontSize: 12, color: scheme.onSurfaceVariant)),
                Align(
                  alignment: AlignmentDirectional.centerStart,
                  child: TextButton.icon(
                    onPressed: widget.onPickGallery,
                    icon: const Icon(Icons.photo_library_rounded, size: 18),
                    label: const Text('Chọn ảnh gần đây'),
                  ),
                ),
              ],
            ),
          ),
          _close(),
        ],
      ),
    );
  }
}
