import 'dart:typed_data';
import 'dart:ui' as ui;
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:image_picker/image_picker.dart';
import '../providers.dart';
import 'package:uuid/uuid.dart';
import 'package:image/image.dart' as img;
import '../core/ui.dart';

/// Chọn ảnh, căn khung vuông và lưu trực tiếp lên máy chủ.
Future<void> editAvatar(BuildContext context, WidgetRef ref) async {
  final session = ref.read(sessionProvider);
  final api = ref.read(apiProvider);
  final user = session.user;
  if (user == null) return;
  final action = await showModalBottomSheet<String>(
    context: context,
    builder: (ctx) => SafeArea(child: Column(mainAxisSize: MainAxisSize.min, children: [
      ListTile(leading: const Icon(Icons.camera_alt), title: const Text('Chụp ảnh'), onTap: () => Navigator.pop(ctx, 'camera')),
      ListTile(leading: const Icon(Icons.photo_library), title: const Text('Chọn từ thư viện'), onTap: () => Navigator.pop(ctx, 'gallery')),
      if (user['avatarFileId'] != null)
        ListTile(leading: const Icon(Icons.delete_outline), title: const Text('Xóa ảnh đại diện'), onTap: () => Navigator.pop(ctx, 'remove')),
    ])),
  );
  if (action == null || !context.mounted) return;
  try {
    String? fid;
    if (action != 'remove') {
      final file = await ImagePicker().pickImage(source: action == 'camera' ? ImageSource.camera : ImageSource.gallery, maxWidth: 1600, maxHeight: 1600, imageQuality: 85);
      if (file == null || !context.mounted) return;
      final bytes = await file.readAsBytes();
      if (!context.mounted) return;
      final cropped = await showDialog<Uint8List>(context: context, builder: (_) => _AvatarCrop(bytes));
      if (cropped == null || !context.mounted || session.userId != user['id']) return;
      fid = const Uuid().v7();
      await api.upload(fid, cropped, 'image/jpeg', 'avatar.jpg');
    }
    if (session.userId != user['id']) return;
    final current = session.user!;
    final updated = await api.put<Map<String, dynamic>>('/me', {
      'displayName': current['displayName'],
      'bio': current['bio'],
      'birthday': current['birthday'],
      'avatarFileId': fid,
    });
    if (session.userId == user['id']) session.updateUser(updated);
    if (context.mounted) showToast(context, 'Đã cập nhật ảnh đại diện');
  } catch (_) {
    if (context.mounted) showToast(context, 'Không thể cập nhật ảnh. Vui lòng thử lại.', error: true);
  }
}

class _AvatarCrop extends StatefulWidget {
  const _AvatarCrop(this.bytes);
  final Uint8List bytes;
  @override
  State<_AvatarCrop> createState() => _AvatarCropState();
}

class _AvatarCropState extends State<_AvatarCrop> {
  double x = .5, y = .5, zoom = 1;
  ui.Image? image;
  bool saving = false;
  @override
  void initState() {
    super.initState();
    _decode();
  }
  Future<void> _decode() async {
    try {
      final codec = await ui.instantiateImageCodec(widget.bytes);
      final frame = await codec.getNextFrame();
      codec.dispose();
      if (!mounted) { frame.image.dispose(); return; }
      setState(() => image = frame.image);
    } catch (_) {
      if (mounted) Navigator.pop(context);
    }
  }
  Rect get source {
    final im = image!;
    final side = (im.width < im.height ? im.width : im.height) / zoom;
    return Rect.fromLTWH((im.width - side) * x, (im.height - side) * y, side, side);
  }
  Future<void> _save() async {
    setState(() => saving = true);
    try {
      final recorder = ui.PictureRecorder();
      final canvas = Canvas(recorder);
      canvas.drawImageRect(image!, source, const Rect.fromLTWH(0, 0, 512, 512), Paint()..filterQuality = FilterQuality.high);
      final picture = recorder.endRecording();
      final output = await picture.toImage(512, 512);
      picture.dispose();
      final data = await output.toByteData(format: ui.ImageByteFormat.png);
      output.dispose();
      final decoded = data == null ? null : img.decodePng(data.buffer.asUint8List());
      if (decoded == null) throw StateError('Không thể xử lý ảnh');
      final jpeg = img.encodeJpg(decoded, quality: 85);
      if (mounted) Navigator.pop(context, jpeg);
    } catch (_) {
      if (mounted) setState(() => saving = false);
    }
  }
  @override
  void dispose() { image?.dispose(); super.dispose(); }
  @override
  Widget build(BuildContext context) => AlertDialog(
    title: const Text('Căn chỉnh ảnh đại diện'),
    content: SizedBox(width: 300, child: image == null ? const Center(child: CircularProgressIndicator()) : SingleChildScrollView(child: Column(mainAxisSize: MainAxisSize.min, children: [
      AspectRatio(aspectRatio: 1, child: CustomPaint(painter: _CropPreview(image!, source))),
      const Text('Vị trí ngang'), Slider(value: x, onChanged: saving ? null : (v) => setState(() => x = v)),
      const Text('Vị trí dọc'), Slider(value: y, onChanged: saving ? null : (v) => setState(() => y = v)),
      const Text('Thu phóng'), Slider(value: zoom, min: 1, max: 4, onChanged: saving ? null : (v) => setState(() => zoom = v)),
    ]))),
    actions: [
      TextButton(onPressed: saving ? null : () => Navigator.pop(context), child: const Text('Hủy')),
      FilledButton(onPressed: image == null || saving ? null : _save, child: const Text('Sử dụng ảnh')),
    ],
  );
}
class _CropPreview extends CustomPainter {
  _CropPreview(this.image, this.source);
  final ui.Image image;
  final Rect source;
  @override
  void paint(Canvas canvas, Size size) => canvas.drawImageRect(image, source, Offset.zero & size, Paint()..filterQuality = FilterQuality.high);
  @override
  bool shouldRepaint(_CropPreview oldDelegate) => oldDelegate.image != image || oldDelegate.source != source;
}
