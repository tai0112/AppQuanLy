import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:camera/camera.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:image/image.dart' as img;
import 'package:path_provider/path_provider.dart';

import '../core/ui.dart';
import '../core/motion.dart';

/// Ảnh chụp từ màn máy ảnh trong app: bytes JPEG (để đính kèm) + file tạm (để quét hoá đơn).
/// Chế độ hoá đơn: file tạm là ảnh GỐC độ phân giải đầy đủ (không cắt theo khung, không nén lại) để chữ nhỏ không mất nét;
/// bytes đính kèm giữ toàn khung, nén riêng. Nơi nhận xoá file tạm sau khi quét ([discardCapturedFile]).
class CapturedPhoto {
  const CapturedPhoto(this.bytes, this.path, this.name);
  final Uint8List bytes;
  final String path;
  final String name;
}

/// Xoá file tạm của ảnh chụp (khi ảnh chỉ dùng để quét, không đính kèm).
void discardCapturedFile(String path) {
  if (kIsWeb) return;
  File(path).delete().catchError((_) => File(path));
}

/// Kết quả màn chụp: ảnh, hoặc người dùng muốn chuyển sang chọn từ thư viện.
sealed class CaptureResult {}

class CaptureDone extends CaptureResult {
  CaptureDone(this.photo);
  final CapturedPhoto photo;
}

class CaptureUseGallery extends CaptureResult {}

/// Không mở được camera (không có / lỗi) → nơi gọi quay về máy ảnh hệ thống.
class CaptureUnavailable extends CaptureResult {
  CaptureUnavailable({this.denied = false});
  final bool denied;
}

/// Mở màn chụp toàn màn hình (có bước xem lại "Chụp lại / Dùng ảnh"). null = người dùng đóng.
Future<CaptureResult?> captureFullScreen(BuildContext context) async {
  if (kIsWeb) return CaptureUnavailable();
  List<CameraDescription> cams;
  try {
    cams = await CameraView.loadCameras();
  } catch (_) {
    return CaptureUnavailable();
  }
  if (cams.isEmpty || !context.mounted) return CaptureUnavailable();
  return Navigator.of(context).push<CaptureResult>(
    PageRouteBuilder(
      opaque: true,
      transitionDuration: const Duration(milliseconds: 320),
      reverseTransitionDuration: const Duration(milliseconds: 260),
      pageBuilder: (c, _, _) => CameraView(
        cameras: cams,
        onDone: (p) => Navigator.of(c).pop(CaptureDone(p)),
        onGallery: () => Navigator.of(c).pop(CaptureUseGallery()),
        onClose: () => Navigator.of(c).pop(),
        onUnavailable: (denied) => Navigator.of(c).pop(CaptureUnavailable(denied: denied)),
      ),
      transitionsBuilder: (_, a, _, child) => FadeTransition(
        opacity: CurvedAnimation(parent: a, curve: Curves.easeOutCubic),
        child: ScaleTransition(
          scale: Tween(begin: 1.04, end: 1.0).animate(CurvedAnimation(parent: a, curve: Curves.easeOutCubic)),
          child: child,
        ),
      ),
    ),
  );
}

/// Xoay đúng chiều theo EXIF → cắt phần giữa theo tỉ lệ [aspect] (rộng / cao, đúng như khung xem phủ màn hình;
/// null = giữ toàn khung) → thu nhỏ cạnh rộng tối đa [maxWidth] → JPEG [quality]. Chạy trong isolate (qua [compute]).
Uint8List cropToAspect(Uint8List bytes, double? aspect, {int maxWidth = 1600, int quality = 80, bool mirror = false}) {
  final decoded = img.decodeImage(bytes);
  if (decoded == null) return bytes;
  var image = img.bakeOrientation(decoded);
  if (mirror) image = img.flipHorizontal(image);
  final w = image.width, h = image.height;
  var cw = w, ch = h;
  if (aspect == null) {
    // giữ toàn khung
  } else if (w / h > aspect) {
    cw = (h * aspect).round(); // ảnh rộng hơn khung → cắt hai bên
  } else {
    ch = (w / aspect).round(); // ảnh cao hơn khung → cắt trên dưới
  }
  image = img.copyCrop(image, x: (w - cw) ~/ 2, y: (h - ch) ~/ 2, width: cw, height: ch);
  if (image.width > maxWidth) image = img.copyResize(image, width: maxWidth, interpolation: img.Interpolation.average);
  return Uint8List.fromList(img.encodeJpg(image, quality: quality));
}

Uint8List _cropJob((Uint8List, double?, bool) a) => cropToAspect(a.$1, a.$2, mirror: a.$3);

/// Khung máy ảnh toàn màn hình, nhúng được vào màn khác (Thêm khoản chi mở máy ảnh trước) hoặc mở như một màn riêng.
/// [onManual] khác null → chế độ hoá đơn: khung căn nhẹ, gợi ý, nút "Nhập tay" (dùng được ngay cả khi máy ảnh đang khởi động).
/// [review] = có bước xem lại "Chụp lại / Dùng ảnh"; tắt thì chụp xong trả ảnh luôn.
class CameraView extends StatefulWidget {
  const CameraView({
    super.key,
    this.cameras,
    required this.onDone,
    required this.onClose,
    this.onGallery,
    this.onManual,
    this.onUnavailable,
    this.review = true,
  });
  final List<CameraDescription>? cameras;
  final ValueChanged<CapturedPhoto> onDone;
  final VoidCallback onClose;
  final VoidCallback? onGallery;
  final VoidCallback? onManual;
  final void Function(bool denied)? onUnavailable;
  final bool review;

  /// Danh sách camera của máy (thay được trong test).
  static Future<List<CameraDescription>> Function() loadCameras = availableCameras;

  @override
  State<CameraView> createState() => _CameraPageState();
}

class _CameraPageState extends State<CameraView> with WidgetsBindingObserver, TickerProviderStateMixin {
  CameraController? _ctrl;
  List<CameraDescription> _cams = const [];
  int _camIndex = 0;
  FlashMode _flash = FlashMode.off;
  double _zoom = 1, _minZoom = 1, _maxZoom = 1, _zoomStart = 1;
  Offset? _focusAt;
  bool _busy = false;
  CapturedPhoto? _shot;
  late final _flashAnim = AnimationController(vsync: this, duration: const Duration(milliseconds: 260));
  late final _focusAnim = AnimationController(vsync: this, duration: const Duration(milliseconds: 700));

  int _backIndex() {
    final i = _cams.indexWhere((c) => c.lensDirection == CameraLensDirection.back);
    return i < 0 ? 0 : i;
  }

  bool get _receipt => widget.onManual != null;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    SystemChrome.setSystemUIOverlayStyle(SystemUiOverlayStyle.light);
    _load();
  }

  Future<void> _load() async {
    var cams = widget.cameras;
    if (cams == null) {
      try {
        cams = kIsWeb ? const <CameraDescription>[] : await CameraView.loadCameras();
      } catch (_) {
        cams = const [];
      }
    }
    if (!mounted) return;
    if (cams.isEmpty) return widget.onUnavailable?.call(false);
    _cams = cams;
    _camIndex = _backIndex();
    await _open();
  }

  Future<void> _open() async {
    final old = _ctrl;
    _ctrl = null;
    if (mounted) setState(() {});
    await old?.dispose();
    if (_cams.isEmpty) return;
    final c = CameraController(_cams[_camIndex], ResolutionPreset.veryHigh, enableAudio: false, imageFormatGroup: ImageFormatGroup.jpeg);
    try {
      await c.initialize();
      await c.setFlashMode(_flash).catchError((_) {});
      _minZoom = await c.getMinZoomLevel().catchError((_) => 1.0);
      _maxZoom = (await c.getMaxZoomLevel().catchError((_) => 1.0)).clamp(1.0, 8.0);
      _zoom = _minZoom;
    } on CameraException catch (e) {
      await c.dispose();
      if (!mounted) return;
      final denied = e.code.contains('ccess') || e.code.contains('ermission');
      widget.onUnavailable?.call(denied);
      return;
    }
    if (!mounted) {
      await c.dispose();
      return;
    }
    setState(() => _ctrl = c);
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    // Theo hướng dẫn gói camera: vào nền thì trả camera cho hệ thống, quay lại thì mở lại.
    if (state == AppLifecycleState.inactive || state == AppLifecycleState.paused) {
      final c = _ctrl;
      _ctrl = null;
      c?.dispose();
      if (mounted) setState(() {});
    } else if (state == AppLifecycleState.resumed && _ctrl == null && _shot == null) {
      _open();
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _ctrl?.dispose();
    _flashAnim.dispose();
    _focusAnim.dispose();
    super.dispose();
  }

  Future<void> _capture() async {
    final c = _ctrl;
    if (c == null || !c.value.isInitialized || _busy || c.value.isTakingPicture) return;
    Haptic.mediumImpact();
    setState(() => _busy = true);
    _flashAnim.forward(from: 0).then((_) => _flashAnim.reverse());
    try {
      final file = await c.takePicture();
      final raw = await file.readAsBytes();
      final size = MediaQuery.sizeOf(context);
      final front = _cams[_camIndex].lensDirection == CameraLensDirection.front;
      final name = 'IMG_${DateTime.now().millisecondsSinceEpoch}.jpg';
      final Uint8List bytes;
      final String path;
      if (_receipt) {
        // Hoá đơn: không cắt, không lật gương (ảnh gốc của camera trước vốn không bị lật — chữ đọc xuôi)
        bytes = await compute(_cropJob, (raw, null, false));
        path = file.path;
      } else {
        bytes = await compute(_cropJob, (raw, size.width / size.height, front));
        final dir = await getTemporaryDirectory();
        path = '${dir.path}/$name';
        await File(path).writeAsBytes(bytes, flush: true);
        unawaited(File(file.path).delete().catchError((_) => File(file.path)));
      }
      if (!mounted) return;
      final shot = CapturedPhoto(bytes, path, name);
      if (widget.review) {
        setState(() => _shot = shot);
      } else {
        Haptic.lightImpact();
        widget.onDone(shot);
      }
    } catch (e) {
      if (mounted) showToast(context, 'Không chụp được ảnh: $e', error: true);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  void _retake() {
    final p = _shot?.path;
    setState(() => _shot = null);
    if (p != null) File(p).delete().catchError((_) => File(p));
  }

  Future<void> _toggleFlash() async {
    final next = switch (_flash) {
      FlashMode.off => FlashMode.auto,
      FlashMode.auto => FlashMode.always,
      _ => FlashMode.off,
    };
    Haptic.selectionClick();
    setState(() => _flash = next);
    await _ctrl?.setFlashMode(next).catchError((_) {});
  }

  Future<void> _switchCamera() async {
    if (_cams.length < 2) return;
    Haptic.selectionClick();
    final dir = _cams[_camIndex].lensDirection;
    var i = _cams.indexWhere((c) => c.lensDirection != dir);
    if (i < 0) i = (_camIndex + 1) % _cams.length;
    _camIndex = i;
    await _open();
  }

  void _focus(TapUpDetails d, BoxConstraints box) {
    final c = _ctrl;
    if (c == null) return;
    final p = Offset((d.localPosition.dx / box.maxWidth).clamp(0, 1), (d.localPosition.dy / box.maxHeight).clamp(0, 1));
    c.setFocusPoint(p).catchError((_) {});
    c.setExposurePoint(p).catchError((_) {});
    setState(() => _focusAt = d.localPosition);
    _focusAnim.forward(from: 0);
  }

  @override
  Widget build(BuildContext context) {
    final pad = MediaQuery.paddingOf(context);
    return PopScope(
      canPop: _shot == null,
      onPopInvokedWithResult: (did, _) {
        if (!did && _shot != null) _retake();
      },
      child: Scaffold(
        backgroundColor: Colors.black,
        body: Stack(
          fit: StackFit.expand,
          children: [
            _preview(),
            // Chớp trắng khi bấm chụp
            IgnorePointer(
              child: FadeTransition(
                opacity: Tween(begin: 0.0, end: 0.55).animate(_flashAnim),
                child: const ColoredBox(color: Colors.white),
              ),
            ),
            // Ảnh vừa chụp: xem lại toàn màn hình
            AnimatedSwitcher(
              duration: const Duration(milliseconds: 280),
              switchInCurve: Curves.easeOutCubic,
              child: _shot == null
                  ? const SizedBox.shrink()
                  : ColoredBox(
                      key: ValueKey(_shot!.path),
                      color: Colors.black,
                      child: Image.memory(_shot!.bytes, fit: BoxFit.cover, gaplessPlayback: true),
                    ),
            ),
            // Chế độ hoá đơn: khung căn nhẹ + gợi ý (chỉ hướng dẫn, không cắt ảnh theo khung)
            if (_receipt && _shot == null)
              IgnorePointer(
                child: AnimatedOpacity(
                  opacity: _ctrl?.value.isInitialized == true ? 1 : 0,
                  duration: const Duration(milliseconds: 300),
                  child: Padding(
                    padding: EdgeInsets.fromLTRB(26, pad.top + 76, 26, pad.bottom + 150),
                    child: Column(
                      children: [
                        Container(
                          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
                          decoration: BoxDecoration(color: Colors.black45, borderRadius: BorderRadius.circular(14)),
                          child: const Text(
                            'Chụp rõ dòng tổng tiền',
                            style: TextStyle(color: Colors.white, fontSize: 13, fontWeight: FontWeight.w600),
                          ),
                        ),
                        const SizedBox(height: 10),
                        Expanded(
                          child: DecoratedBox(
                            decoration: BoxDecoration(
                              borderRadius: BorderRadius.circular(22),
                              border: Border.all(color: Colors.white38, width: 1.5),
                            ),
                            child: const SizedBox.expand(),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            // Thanh trên
            Positioned(
              top: pad.top + 8,
              left: 12,
              right: 12,
              child: Row(
                children: [
                  _RoundBtn(icon: Icons.close_rounded, tooltip: 'Đóng', onTap: () => _shot != null ? _retake() : widget.onClose()),
                  const Spacer(),
                  if (_receipt && _cams.length > 1) ...[
                    _RoundBtn(icon: Icons.cameraswitch_rounded, tooltip: 'Đổi camera', onTap: _switchCamera),
                    const SizedBox(width: 10),
                  ],
                  AnimatedOpacity(
                    opacity: _shot == null ? 1 : 0,
                    duration: const Duration(milliseconds: 200),
                    child: IgnorePointer(
                      ignoring: _shot != null,
                      child: _RoundBtn(
                        icon: switch (_flash) {
                          FlashMode.auto => Icons.flash_auto_rounded,
                          FlashMode.always => Icons.flash_on_rounded,
                          _ => Icons.flash_off_rounded,
                        },
                        tooltip: 'Đèn flash',
                        active: _flash != FlashMode.off,
                        onTap: _toggleFlash,
                      ),
                    ),
                  ),
                ],
              ),
            ),
            // Thanh dưới
            Positioned(
              left: 0,
              right: 0,
              bottom: pad.bottom + 20,
              child: AnimatedSwitcher(
                duration: const Duration(milliseconds: 260),
                transitionBuilder: (c, a) => FadeTransition(
                  opacity: a,
                  child: SlideTransition(
                    position: Tween(begin: const Offset(0, 0.25), end: Offset.zero).animate(a),
                    child: c,
                  ),
                ),
                child: _shot == null ? _shootBar() : _reviewBar(),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _preview() {
    final c = _ctrl;
    if (c == null || !c.value.isInitialized) {
      return const Center(
        child: SizedBox.square(dimension: 28, child: CircularProgressIndicator(strokeWidth: 2.5, color: Colors.white54)),
      );
    }
    // previewSize là chiều ngang của cảm biến → khi cầm dọc thì đảo lại; phủ kín màn hình (cắt phần thừa)
    final ps = c.value.previewSize ?? const Size(1920, 1080);
    return LayoutBuilder(
      builder: (context, box) => GestureDetector(
        onTapUp: (d) => _focus(d, box),
        onScaleStart: (_) => _zoomStart = _zoom,
        onScaleUpdate: (d) {
          if (d.pointerCount < 2) return;
          final z = (_zoomStart * d.scale).clamp(_minZoom, _maxZoom);
          if ((z - _zoom).abs() < 0.01) return;
          setState(() => _zoom = z);
          c.setZoomLevel(z).catchError((_) {});
        },
        child: Stack(
          fit: StackFit.expand,
          children: [
            ClipRect(
              child: FittedBox(
                fit: BoxFit.cover,
                child: SizedBox(width: ps.height, height: ps.width, child: CameraPreview(c)),
              ),
            ),
            if (_focusAt != null)
              AnimatedBuilder(
                animation: _focusAnim,
                builder: (_, __) {
                  final t = _focusAnim.value;
                  final size = 86 - 22 * Curves.easeOutBack.transform((t * 2).clamp(0, 1));
                  return Positioned(
                    left: _focusAt!.dx - size / 2,
                    top: _focusAt!.dy - size / 2,
                    child: Opacity(
                      opacity: t < 0.75 ? 1 : (1 - (t - 0.75) * 4).clamp(0, 1),
                      child: Container(
                        width: size,
                        height: size,
                        decoration: BoxDecoration(
                          shape: BoxShape.circle,
                          border: Border.all(color: const Color(0xFFFFD54F), width: 1.6),
                        ),
                      ),
                    ),
                  );
                },
              ),
            if (_maxZoom > _minZoom + 0.05)
              Positioned(
                left: 0,
                right: 0,
                bottom: MediaQuery.paddingOf(context).bottom + 130,
                child: Center(
                  child: AnimatedOpacity(
                    opacity: _zoom > _minZoom + 0.05 ? 1 : 0,
                    duration: const Duration(milliseconds: 200),
                    child: Container(
                      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                      decoration: BoxDecoration(color: Colors.black54, borderRadius: BorderRadius.circular(12)),
                      child: Text(
                        '${_zoom.toStringAsFixed(1)}×',
                        style: const TextStyle(color: Colors.white, fontWeight: FontWeight.w700, fontSize: 12),
                      ),
                    ),
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }

  Widget _shootBar() {
    if (_receipt) {
      return Padding(
        key: const ValueKey('shoot'),
        padding: const EdgeInsets.symmetric(horizontal: 20),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.center,
          children: [
            Expanded(
              child: widget.onGallery == null
                  ? const SizedBox.shrink()
                  : _LabeledBtn(icon: Icons.photo_library_rounded, label: 'Thư viện', onTap: widget.onGallery!),
            ),
            _Shutter(busy: _busy || _ctrl == null, onTap: _capture),
            Expanded(
              child: _LabeledBtn(icon: Icons.keyboard_rounded, label: 'Nhập tay', onTap: widget.onManual!),
            ),
          ],
        ),
      );
    }
    return Padding(
      key: const ValueKey('shoot'),
      padding: const EdgeInsets.symmetric(horizontal: 32),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: [
          Opacity(
            opacity: widget.onGallery == null ? 0 : 1,
            child: _RoundBtn(icon: Icons.photo_library_rounded, tooltip: 'Chọn từ thư viện', size: 50, onTap: () => widget.onGallery?.call()),
          ),
          _Shutter(busy: _busy, onTap: _capture),
          Opacity(
            opacity: _cams.length > 1 ? 1 : 0,
            child: _RoundBtn(icon: Icons.cameraswitch_rounded, tooltip: 'Đổi camera', size: 50, onTap: _switchCamera),
          ),
        ],
      ),
    );
  }

  Widget _reviewBar() => Padding(
    key: const ValueKey('review'),
    padding: const EdgeInsets.symmetric(horizontal: 20),
    child: Row(
      children: [
        Expanded(
          child: OutlinedButton.icon(
            style: OutlinedButton.styleFrom(
              foregroundColor: Colors.white,
              side: const BorderSide(color: Colors.white54),
              backgroundColor: Colors.black38,
              minimumSize: const Size.fromHeight(52),
              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
            ),
            onPressed: _retake,
            icon: const Icon(Icons.refresh_rounded),
            label: const Text('Chụp lại', style: TextStyle(fontWeight: FontWeight.w700)),
          ),
        ),
        const SizedBox(width: 12),
        Expanded(
          child: FilledButton.icon(
            style: FilledButton.styleFrom(
              minimumSize: const Size.fromHeight(52),
              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
            ),
            onPressed: () {
              Haptic.lightImpact();
              widget.onDone(_shot!);
            },
            icon: const Icon(Icons.check_rounded),
            label: const Text('Dùng ảnh', style: TextStyle(fontWeight: FontWeight.w700)),
          ),
        ),
      ],
    ),
  );
}

/// Nút chụp: vòng trắng, nhún khi bấm, hiện vòng xoay khi đang xử lý.
class _Shutter extends StatefulWidget {
  const _Shutter({required this.busy, required this.onTap});
  final bool busy;
  final VoidCallback onTap;

  @override
  State<_Shutter> createState() => _ShutterState();
}

class _ShutterState extends State<_Shutter> {
  bool _down = false;

  @override
  Widget build(BuildContext context) => Semantics(
    button: true,
    label: 'Chụp',
    child: GestureDetector(
      onTapDown: (_) => setState(() => _down = true),
      onTapCancel: () => setState(() => _down = false),
      onTapUp: (_) {
        setState(() => _down = false);
        widget.onTap();
      },
      child: Container(
        width: 78,
        height: 78,
        padding: const EdgeInsets.all(5),
        decoration: BoxDecoration(
          shape: BoxShape.circle,
          border: Border.all(color: Colors.white, width: 4),
        ),
        child: AnimatedScale(
          scale: _down ? 0.84 : 1,
          duration: const Duration(milliseconds: 140),
          curve: Curves.easeOutCubic,
          child: Container(
            decoration: const BoxDecoration(shape: BoxShape.circle, color: Colors.white),
            child: widget.busy
                ? const Padding(
                    padding: EdgeInsets.all(20),
                    child: CircularProgressIndicator(strokeWidth: 2.5, color: Colors.black54),
                  )
                : null,
          ),
        ),
      ),
    ),
  );
}

class _RoundBtn extends StatelessWidget {
  const _RoundBtn({required this.icon, required this.tooltip, required this.onTap, this.size = 44, this.active = false});
  final IconData icon;
  final String tooltip;
  final VoidCallback onTap;
  final double size;
  final bool active;

  @override
  Widget build(BuildContext context) => Tooltip(
    message: tooltip,
    child: Pressable(
      onTap: onTap,
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 200),
        width: size,
        height: size,
        decoration: BoxDecoration(shape: BoxShape.circle, color: active ? const Color(0xFFFFD54F) : Colors.black45),
        child: Icon(icon, color: active ? Colors.black87 : Colors.white, size: size * 0.48),
      ),
    ),
  );
}

/// Nút tròn có nhãn bên dưới (Thư viện / Nhập tay) — vùng chạm rộng, đọc được bằng trình đọc màn hình.
class _LabeledBtn extends StatelessWidget {
  const _LabeledBtn({required this.icon, required this.label, required this.onTap});
  final IconData icon;
  final String label;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => Semantics(
    button: true,
    label: label,
    excludeSemantics: true,
    child: Pressable(
      onTap: onTap,
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 4),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Container(
              width: 52,
              height: 52,
              decoration: const BoxDecoration(shape: BoxShape.circle, color: Colors.black45),
              child: Icon(icon, color: Colors.white, size: 25),
            ),
            const SizedBox(height: 6),
            Text(
              label,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(color: Colors.white, fontSize: 12.5, fontWeight: FontWeight.w700),
            ),
          ],
        ),
      ),
    ),
  );
}
