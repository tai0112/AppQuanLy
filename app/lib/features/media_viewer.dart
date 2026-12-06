// Trình xem ảnh toàn màn hình dùng chung (chat, bảng tin, lịch trình…): phóng to / kéo, vuốt qua lại, bộ đếm,
// nút tải ảnh có tiến độ / huỷ / thử lại, chống bấm đúp tạo nhiều bản sao.
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../core/motion.dart';
import '../core/ui.dart';
import '../data/media_download.dart';
import '../data/media_saver.dart';
import '../providers.dart';
import 'common.dart' show FileImage2;

/// Mở trình xem. [canDownload] = false cho ảnh chưa đồng bộ / không thuộc quyền tải (vd ảnh đang chờ gửi).
void openMediaViewer(BuildContext context, List<String> ids, int index, {bool canDownload = true}) {
  if (ids.isEmpty) return;
  Navigator.of(context).push(
    PageRouteBuilder(
      opaque: false,
      barrierColor: Colors.black,
      pageBuilder: (_, _, _) => MediaViewerPage(ids: ids, index: index.clamp(0, ids.length - 1), canDownload: canDownload),
      transitionsBuilder: (_, a, _, child) => FadeTransition(opacity: a, child: child),
    ),
  );
}

enum _DlPhase { idle, loading, saved, failed }

class _Dl {
  _DlPhase phase = _DlPhase.idle;
  double? progress;
  CancelToken? cancel;
}

class MediaViewerPage extends ConsumerStatefulWidget {
  const MediaViewerPage({super.key, required this.ids, required this.index, this.canDownload = true});
  final List<String> ids;
  final int index;
  final bool canDownload;

  @override
  ConsumerState<MediaViewerPage> createState() => _MediaViewerPageState();
}

class _MediaViewerPageState extends ConsumerState<MediaViewerPage> {
  late final PageController _pages = PageController(initialPage: widget.index);
  late int _index = widget.index;
  bool _zoomed = false;
  final _dl = <String, _Dl>{};

  @override
  void dispose() {
    // Đóng trình xem khi đang tải → huỷ yêu cầu, giải phóng bộ nhớ
    for (final d in _dl.values) {
      d.cancel?.cancel();
    }
    _pages.dispose();
    super.dispose();
  }

  String get _id => widget.ids[_index];

  Future<void> _download() async {
    final id = _id;
    final d = _dl.putIfAbsent(id, _Dl.new);
    if (d.phase == _DlPhase.loading) return; // đang tải: bấm thêm không tạo yêu cầu / bản sao thứ hai
    if (d.phase == _DlPhase.saved) {
      final again = await confirm(context, 'Lưu thêm một bản?', message: 'Ảnh này đã được lưu trước đó.', ok: 'Lưu thêm');
      if (!again || !mounted) return;
    }
    Haptic.selectionClick();
    final cancel = CancelToken();
    setState(() {
      d.phase = _DlPhase.loading;
      d.progress = null;
      d.cancel = cancel;
    });
    try {
      final msg = await downloadAndSaveImage(
        ref.read(apiProvider),
        id,
        cancel: cancel,
        pendingLocal: _pendingLocal(ref),
        onProgress: (p) {
          if (mounted && (p - (d.progress ?? 0)).abs() > 0.04) setState(() => d.progress = p);
        },
      );
      if (!mounted) return;
      setState(() => d.phase = _DlPhase.saved);
      showToast(context, msg);
    } on MediaDownloadException catch (e) {
      if (!mounted) return;
      setState(() => d.phase = e.cancelled ? _DlPhase.idle : _DlPhase.failed);
      if (e.denied) {
        await _offerFilesFallback(id);
      } else if (!e.cancelled) {
        showToast(context, e.message, error: true);
      }
    } finally {
      d.cancel = null;
    }
  }

  Future<void> _offerFilesFallback(String id) async {
    final d = _dl.putIfAbsent(id, _Dl.new);
    final saved = await offerSaveToFiles(
      context,
      ref,
      id,
      onBusy: (busy) {
        if (mounted) setState(() => d.phase = busy ? _DlPhase.loading : _DlPhase.failed);
      },
    );
    if (mounted) setState(() => d.phase = saved ? _DlPhase.saved : _DlPhase.failed);
  }

  void _cancel() => _dl[_id]?.cancel?.cancel();

  Widget _downloadButton() {
    final d = _dl[_id];
    final phase = d?.phase ?? _DlPhase.idle;
    final Widget child = switch (phase) {
      _DlPhase.loading => IconButton(
        key: const ValueKey('loading'),
        tooltip: 'Hủy tải ảnh',
        onPressed: _cancel,
        icon: SizedBox(
          width: 26,
          height: 26,
          child: Stack(
            alignment: Alignment.center,
            children: [
              CircularProgressIndicator(value: d?.progress, strokeWidth: 2.5, color: Colors.white),
              const Icon(Icons.close_rounded, size: 14, color: Colors.white),
            ],
          ),
        ),
      ),
      _DlPhase.saved => IconButton(
        key: const ValueKey('saved'),
        tooltip: 'Đã lưu · lưu thêm bản khác',
        onPressed: _download,
        icon: const Icon(Icons.download_done_rounded, color: Colors.white),
      ),
      _DlPhase.failed => IconButton(
        key: const ValueKey('failed'),
        tooltip: 'Tải lại ảnh',
        onPressed: _download,
        icon: const Icon(Icons.refresh_rounded, color: Colors.white),
      ),
      _DlPhase.idle => IconButton(
        key: const ValueKey('idle'),
        tooltip: 'Tải ảnh',
        onPressed: _download,
        icon: const Icon(Icons.download_rounded, color: Colors.white),
      ),
    };
    return AnimatedSwitcher(duration: Motion.d(context, const Duration(milliseconds: 200)), child: child);
  }

  @override
  Widget build(BuildContext context) {
    final many = widget.ids.length > 1;
    return Scaffold(
      backgroundColor: Colors.black,
      appBar: AppBar(
        backgroundColor: Colors.black,
        foregroundColor: Colors.white,
        title: many
            ? Semantics(
                label: 'Ảnh ${_index + 1} trên ${widget.ids.length}',
                excludeSemantics: true,
                child: Text('${_index + 1} / ${widget.ids.length}', style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w600)),
              )
            : null,
        actions: [if (widget.canDownload) _downloadButton(), const SizedBox(width: 4)],
      ),
      body: PageView.builder(
        controller: _pages,
        physics: _zoomed ? const NeverScrollableScrollPhysics() : const PageScrollPhysics(),
        itemCount: widget.ids.length,
        onPageChanged: (i) => setState(() {
          _index = i;
          _zoomed = false;
        }),
        itemBuilder: (_, i) => _ZoomablePhoto(
          id: widget.ids[i],
          onZoomChanged: (z) {
            if (z != _zoomed) setState(() => _zoomed = z);
          },
        ),
      ),
    );
  }
}

/// Một ảnh: chụm để phóng to, chạm đúp để phóng / thu, kéo khi đã phóng to (khi đó vuốt ngang không đổi ảnh).
class _ZoomablePhoto extends StatefulWidget {
  const _ZoomablePhoto({required this.id, required this.onZoomChanged});
  final String id;
  final ValueChanged<bool> onZoomChanged;

  @override
  State<_ZoomablePhoto> createState() => _ZoomablePhotoState();
}

class _ZoomablePhotoState extends State<_ZoomablePhoto> with SingleTickerProviderStateMixin {
  final _tc = TransformationController();
  late final AnimationController _anim = AnimationController(vsync: this, duration: const Duration(milliseconds: 220));
  Animation<Matrix4>? _tween;
  TapDownDetails? _tap;

  @override
  void initState() {
    super.initState();
    _anim.addListener(() {
      if (_tween != null) _tc.value = _tween!.value;
    });
  }

  @override
  void dispose() {
    _anim.dispose();
    _tc.dispose();
    super.dispose();
  }

  void _report() => widget.onZoomChanged(_tc.value.getMaxScaleOnAxis() > 1.01);

  void _toggleZoom() {
    final zoomed = _tc.value.getMaxScaleOnAxis() > 1.01;
    final p = _tap?.localPosition ?? Offset.zero;
    final target = zoomed
        ? Matrix4.identity()
        : (Matrix4.identity()
            ..translateByDouble(-p.dx * 1.5, -p.dy * 1.5, 0, 1)
            ..scaleByDouble(2.5, 2.5, 1, 1));
    _tween = Matrix4Tween(begin: _tc.value, end: target).animate(CurvedAnimation(parent: _anim, curve: Curves.easeOutCubic));
    _anim.duration = Motion.d(context, const Duration(milliseconds: 220));
    _anim.forward(from: 0).whenComplete(_report);
  }

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      onDoubleTapDown: (d) => _tap = d,
      onDoubleTap: _toggleZoom,
      child: InteractiveViewer(
        transformationController: _tc,
        minScale: 1,
        maxScale: 5,
        onInteractionEnd: (_) => _report(),
        child: Center(
          child: Hero(
            tag: 'photo-${widget.id}',
            child: FileImage2(widget.id, fit: BoxFit.contain, radius: 0),
          ),
        ),
      ),
    );
  }
}

/// Không được phép ghi Thư viện ảnh → hướng dẫn bật quyền hoặc lưu vào Tệp; không báo đã lưu khi chưa lưu. Trả về true nếu đã lưu.
Future<bool> offerSaveToFiles(BuildContext context, WidgetRef ref, String id, {ValueChanged<bool>? onBusy}) async {
  final toFiles = await confirm(
    context,
    'Chưa được phép lưu vào Thư viện ảnh',
    message: 'Bạn có thể bật quyền trong Cài đặt của máy (Ảnh → Chỉ thêm ảnh), hoặc lưu ảnh vào Tệp ngay bây giờ.',
    ok: 'Lưu vào Tệp',
  );
  if (!toFiles || !context.mounted) return false;
  onBusy?.call(true);
  try {
    final f = await fetchImageForSave(ref.read(apiProvider), id);
    final msg = await MediaSaver.instance.saveToFiles(f.bytes, safeImageFileName(DateTime.now(), f.mime), f.mime);
    if (msg != null && context.mounted) showToast(context, msg);
    return msg != null;
  } on MediaDownloadException catch (e) {
    if (context.mounted) showToast(context, e.message, error: true);
    return false;
  } finally {
    onBusy?.call(false);
  }
}

final _savingIds = <String>{};

/// "Lưu ảnh" từ menu tin nhắn / bài viết: tải qua kênh xác thực rồi lưu; bấm lặp khi đang lưu không tạo bản sao.
/// Chỉ báo thành công khi nền tảng xác nhận đã ghi.
Future<void> saveImageWithFeedback(BuildContext context, WidgetRef ref, String fileId) async {
  if (!_savingIds.add(fileId)) {
    showToast(context, 'Đang lưu ảnh này…');
    return;
  }
  showToast(context, 'Đang tải ảnh…');
  try {
    final msg = await downloadAndSaveImage(ref.read(apiProvider), fileId, pendingLocal: _pendingLocal(ref));
    if (context.mounted) showToast(context, msg);
  } on MediaDownloadException catch (e) {
    if (!context.mounted) return;
    if (e.denied) {
      await offerSaveToFiles(context, ref, fileId);
    } else if (!e.cancelled) {
      showToast(context, e.message, error: true);
    }
  } finally {
    _savingIds.remove(fileId);
  }
}

/// Đọc ảnh của chính mình còn chờ tải lên (chỉ ảnh chưa có trên máy chủ — không dùng bộ đệm ảnh của người khác để lách kiểm tra quyền).
Future<Uint8List?> Function(String) _pendingLocal(WidgetRef ref) => (id) async {
  final store = ref.read(storeProvider);
  return store.pendingUploads().any((u) => u.id == id) ? store.readFile(id) : null;
};
