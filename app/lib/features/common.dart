import 'dart:ui' as ui;

import 'package:flutter/foundation.dart' show SynchronousFuture, kIsWeb;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:image_picker/image_picker.dart';

import '../core/format.dart';
import '../core/theme.dart';
import '../core/ui.dart';
import '../data/image_prep.dart';
import '../data/local_store.dart';
import '../data/models.dart';
import '../data/time_config.dart';

import '../providers.dart';
import 'camera_capture.dart';
import 'media_viewer.dart';
import 'pickers.dart';
import '../core/motion.dart';

export 'pickers.dart';

/// Chọn / chụp ảnh → lưu vào máy, xếp hàng upload. Trả về danh sách fileId.
/// [keep] = false: chỉ lấy đường dẫn file tạm vào [outPaths] (để quét), KHÔNG lưu / upload ảnh.
/// Chỉ dùng trong test: thay bước chọn ảnh — trả (đường dẫn ảnh để quét, mã ảnh đã lưu sẵn trong kho hoặc null).
@visibleForTesting
Future<List<(String, String?)>> Function()? debugPickPhotos;

/// [maxBytes] / [limit]: bỏ ảnh vượt dung lượng, chỉ nhận tối đa [limit] ảnh (báo người dùng phần bị bỏ, không lưu / tải lên).
Future<List<String>> pickPhotos(
  BuildContext context,
  WidgetRef ref, {
  bool multiple = true,
  List<String>? outPaths,
  bool keep = true,
  int? maxBytes,
  int? limit,
}) async {
  final fake = debugPickPhotos;
  if (fake != null) {
    final ids = <String>[];
    for (final (path, id) in await fake()) {
      outPaths?.add(path);
      if (keep && id != null) ids.add(id);
    }
    return limit == null || ids.length <= limit ? ids : ids.sublist(0, limit);
  }
  if (limit != null && limit <= 0) {
    showToast(context, 'Đã đủ số ảnh tối đa cho mục này', error: true);
    return [];
  }
  final source = await showModalBottomSheet<ImageSource>(
    sheetAnimationStyle: kSheetAnim,
    context: context,
    builder: (c) => SafeArea(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          ListTile(
            leading: const Icon(Icons.photo_camera_rounded),
            title: const Text('Chụp ảnh'),
            subtitle: const Text('Chụp hoá đơn, ảnh kỷ niệm để đính kèm'),
            onTap: () => Navigator.pop(c, ImageSource.camera),
          ),
          ListTile(
            leading: const Icon(Icons.photo_library_rounded),
            title: const Text('Chọn từ thư viện'),
            subtitle: const Text('Chỉ những ảnh bạn chọn được đọc'),
            onTap: () => Navigator.pop(c, ImageSource.gallery),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 4, 16, 12),
            child: Text(
              'Ảnh chỉ dùng để đính kèm vào mục bạn đang sửa. Ứng dụng không tự chụp hay quét thư viện ảnh.',
              style: TextStyle(fontSize: 12, color: Theme.of(c).colorScheme.onSurfaceVariant),
            ),
          ),
        ],
      ),
    ),
  );
  if (source == null) return [];
  final store0 = ref.read(storeProvider);
  // Điện thoại: máy ảnh trong app, khung xem toàn màn hình, ảnh lưu đúng khung nhìn.
  // Web / không có camera / lỗi mở camera → quay về máy ảnh hệ thống như trước.
  var src = source;
  if (source == ImageSource.camera && !kIsWeb && context.mounted) {
    final r = await captureFullScreen(context);
    switch (r) {
      case null:
        return [];
      case CaptureDone(:final photo):
        outPaths?.add(photo.path);
        if (maxBytes != null && photo.bytes.length > maxBytes) {
          if (context.mounted) showToast(context, 'Ảnh vượt quá ${maxBytes ~/ (1024 * 1024)} MB nên không được thêm', error: true);
          return [];
        }
        if (!keep) return [];
        final added = await addPreparedPhoto(store0, photo.bytes, 'image/jpeg', photo.name);
        if (added.id == null && context.mounted) {
          showToast(context, added.reason ?? 'Ảnh quá lớn và không nén được xuống dưới giới hạn nên không được thêm', error: true);
        }
        return [?added.id];
      case CaptureUseGallery():
        src = ImageSource.gallery;
      case CaptureUnavailable(:final denied):
        if (denied) {
          if (context.mounted) showToast(context, 'Chưa có quyền dùng máy ảnh. Bật trong Cài đặt → LinTin → Máy ảnh.', error: true);
          return [];
        }
    }
  }
  if (!context.mounted) return [];
  return _pickWith(context, ref, src, multiple: multiple, outPaths: outPaths, keep: keep, maxBytes: maxBytes, limit: limit);
}

/// Lưu ảnh vừa chọn vào hàng chờ tải lên (P0.4): ≤ trần upload → giữ nguyên byte và định dạng thật (HEIC / GIF / PNG…);
/// lớn hơn → nén MỘT lần, bản nén lưu riêng để gửi, ảnh gốc giữ trên máy. Không nén được xuống dưới trần / GIF vượt trần → `id` null
/// (không thêm, không vào hàng đợi) kèm `reason` nếu có câu báo riêng. [maxBytes] / [reencode]: chỉ để test.
Future<({String? id, String? reason})> addPreparedPhoto(
  LocalStore store,
  Uint8List bytes,
  String mime,
  String name, {
  int? maxBytes,
  ImageReencoder? reencode,
}) async {
  final p = await prepareImageForUpload(bytes, mime: mime, maxBytes: maxBytes, reencode: reencode);
  if (p.tooLarge) return (id: null, reason: p.reason);
  if (!p.compressed) return (id: store.addFile(bytes, p.mime, name: name), reason: null);
  final id = store.addFile(
    bytes,
    sniffImageMime(bytes, fallback: mime),
    name: name,
    uploadBytes: p.bytes,
    uploadMime: p.mime,
  );
  return (id: id, reason: null);
}

/// Chọn ảnh từ thư viện (không hỏi nguồn). Huỷ → danh sách rỗng.
Future<List<String>> pickGalleryPhotos(BuildContext context, WidgetRef ref, {bool multiple = true, List<String>? outPaths, bool keep = true}) =>
    _pickWith(context, ref, ImageSource.gallery, multiple: multiple, outPaths: outPaths, keep: keep);

Future<List<String>> _pickWith(
  BuildContext context,
  WidgetRef ref,
  ImageSource src, {
  required bool multiple,
  List<String>? outPaths,
  required bool keep,
  int? maxBytes,
  int? limit,
}) async {
  final picker = ImagePicker();
  final files = <XFile>[];
  try {
    if (src == ImageSource.gallery && multiple) {
      // Không cho bộ chọn ảnh thu nhỏ / nén lại: ảnh ≤ trần upload giữ nguyên byte (HEIC, GIF động), ảnh lớn hơn được nén MỘT lần
      // trong [addPreparedPhoto] — tránh nén hai lần (bộ chọn + app).
      files.addAll(await picker.pickMultiImage(requestFullMetadata: false));
    } else {
      final f = await picker.pickImage(source: src, requestFullMetadata: false);
      if (f != null) files.add(f);
    }
  } on PlatformException catch (e) {
    // Người dùng đã từ chối quyền: hướng dẫn bật lại, không lỗi khó hiểu
    if (context.mounted) {
      final denied = e.code.contains('access_denied');
      showToast(
        context,
        denied
            ? (src == ImageSource.camera
                  ? 'Chưa có quyền dùng máy ảnh. Bật trong Cài đặt iPhone → LinTin → Máy ảnh.'
                  : 'Chưa có quyền truy cập ảnh. Bật trong Cài đặt iPhone → LinTin → Ảnh.')
            : 'Không mở được ảnh: ${e.message ?? e.code}',
        error: true,
      );
    }
    return [];
  } catch (e) {
    if (context.mounted) showToast(context, 'Không mở được ảnh: $e', error: true);
    return [];
  }
  final store = ref.read(storeProvider);
  final ids = <String>[];
  var tooBig = 0, overLimit = 0;
  String? gifReason; // GIF vượt trần: báo riêng để người dùng chọn GIF nhỏ hơn (các ảnh hợp lệ khác vẫn được thêm)
  for (final f in files) {
    outPaths?.add(f.path);
    if (!keep) continue;
    if (limit != null && ids.length >= limit) {
      overLimit++;
      continue;
    }
    if (maxBytes != null && await f.length() > maxBytes) {
      tooBig++;
      continue;
    }
    final bytes = await f.readAsBytes();
    final mime = f.mimeType ?? (f.name.toLowerCase().endsWith('.png') ? 'image/png' : 'image/jpeg');
    final added = await addPreparedPhoto(store, bytes, mime, f.name);
    final id = added.id;
    if (id == null) {
      if (added.reason != null) {
        gifReason = added.reason;
      } else {
        tooBig++;
      }
      continue;
    }
    ids.add(id);
  }
  if ((tooBig > 0 || overLimit > 0 || gifReason != null) && context.mounted) {
    final others = [if (tooBig > 0) '$tooBig ảnh quá lớn', if (overLimit > 0) '$overLimit ảnh vượt số lượng tối đa'];
    showToast(context, [?gifReason, if (others.isNotEmpty) '${others.join(', ')} nên không được thêm'].join(' '), error: true);
  }
  return ids;
}

/// Ảnh theo fileId: bản trên máy (chưa upload, đọc từ đĩa khi cần) hoặc tải từ server.
class FileImage2 extends ConsumerWidget {
  const FileImage2(this.fileId, {super.key, this.fit = BoxFit.cover, this.radius = 14});
  final String fileId;
  final BoxFit fit;
  final double radius;

  static final _inFlight = <String>{};
  static final _queue = <(WidgetRef, String)>[];
  static const _maxConcurrent = 3;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    // Chỉ dựng lại khi ảnh NÀY có / mất bản trên máy — không dựng lại mọi ảnh mỗi khi kho dữ liệu đổi (đồng bộ, thêm giao dịch…).
    final local = ref.watch(storeProvider.select((s) => s.hasLocalFile(fileId)));
    final store = ref.read(storeProvider);
    if (local) {
      return AppImage(image: StoredImage(fileId, store), fit: fit, radius: radius);
    }
    // Nếu chưa có trong cache phiên, kích hoạt nạp ngầm (giới hạn tối đa 3 tải song song) để lần tới mở xem có sẵn tức thì 0ms.
    if (!kIsWeb) {
      prefetch(ref, fileId);
    }
    return AppImage(url: ref.read(apiProvider).fileUrl(fileId), headers: ref.read(apiProvider).fileHeaders, fit: fit, radius: radius);
  }

  /// Nạp trước ảnh vào cache đĩa với hàng đợi giới hạn concurrency (chống tải trùng / bão request khi cuộn feed).
  static void prefetch(WidgetRef ref, String fid) {
    if (kIsWeb || fid.isEmpty || _inFlight.contains(fid)) return;
    if (ref.read(storeProvider).hasLocalFile(fid)) return;
    if (_queue.any((e) => e.$2 == fid)) return;
    if (_inFlight.length >= _maxConcurrent) {
      _queue.add((ref, fid));
      return;
    }
    _startDownload(ref, fid);
  }

  static void _startDownload(WidgetRef ref, String fid) {
    _inFlight.add(fid);
    final store = ref.read(storeProvider), epoch = store.epoch;
    ref
        .read(apiProvider)
        .download(fid)
        .then((f) async {
          if (f != null) {
            await store.saveDownloadedFile(fid, f.bytes, f.mime, epoch: epoch);
          }
        })
        .catchError((_) {})
        .whenComplete(() {
          _inFlight.remove(fid);
          while (_queue.isNotEmpty && _inFlight.length < _maxConcurrent) {
            final (nextRef, nextFid) = _queue.removeAt(0);
            if (!nextRef.context.mounted) continue;
            if (_inFlight.contains(nextFid) || nextRef.read(storeProvider).hasLocalFile(nextFid)) continue;
            _startDownload(nextRef, nextFid);
          }
        });
  }
}

/// Ảnh lưu trên máy: chỉ đọc nội dung từ đĩa khi Flutter cần vẽ, giải mã xong là bỏ bytes
/// (ảnh đã giải mã nằm trong bộ đệm ảnh chung của Flutter, có giới hạn) → không giữ ảnh gốc trong RAM.
class StoredImage extends ImageProvider<StoredImage> {
  const StoredImage(this.id, this.store);
  final String id;
  final LocalStore store;

  @override
  Future<StoredImage> obtainKey(ImageConfiguration configuration) => SynchronousFuture(this);

  @override
  ImageStreamCompleter loadImage(StoredImage key, ImageDecoderCallback decode) =>
      MultiFrameImageStreamCompleter(codec: _load(decode), scale: 1, debugLabel: 'StoredImage($id)');

  Future<ui.Codec> _load(ImageDecoderCallback decode) async {
    final bytes = await store.readFile(id);
    if (bytes == null) throw StateError('Không còn ảnh $id trên máy');
    return decode(await ui.ImmutableBuffer.fromUint8List(bytes));
  }

  @override
  bool operator ==(Object other) => other is StoredImage && other.id == id;

  @override
  int get hashCode => id.hashCode;
}

/// Lưới ảnh có thể xoá + nút thêm ảnh.
class PhotoGrid extends ConsumerWidget {
  const PhotoGrid({super.key, required this.fileIds, this.onAdd, this.onRemove, this.size = 92});
  final List<String> fileIds;
  final VoidCallback? onAdd;
  final void Function(String)? onRemove;
  final double size;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final scheme = Theme.of(context).colorScheme;
    return Wrap(
      spacing: 8,
      runSpacing: 8,
      children: [
        for (final (i, id) in fileIds.indexed)
          Stack(
            children: [
              Pressable(
                onTap: () => openGallery(context, fileIds, i),
                child: Hero(
                  tag: 'photo-$id',
                  child: SizedBox(width: size, height: size, child: FileImage2(id)),
                ),
              ),
              if (onRemove != null)
                Positioned(
                  right: 4,
                  top: 4,
                  child: Pressable(
                    onTap: () => onRemove!(id),
                    child: const CircleAvatar(
                      radius: 12,
                      backgroundColor: Colors.black54,
                      child: Icon(Icons.close, size: 14, color: Colors.white),
                    ),
                  ),
                ),
            ],
          ).stagger(i),
        if (onAdd != null)
          Pressable(
            onTap: onAdd,
            child: Container(
              width: size,
              height: size,
              decoration: BoxDecoration(
                color: scheme.surfaceContainerHighest.withValues(alpha: 0.5),
                borderRadius: BorderRadius.circular(16),
                border: Border.all(color: scheme.outlineVariant),
              ),
              child: Icon(Icons.add_a_photo_rounded, color: scheme.primary),
            ),
          ),
      ],
    );
  }
}

/// Xem ảnh toàn màn hình (trình xem dùng chung: phóng to, vuốt, bộ đếm, tải ảnh có kiểm tra quyền).
void openGallery(BuildContext context, List<String> ids, int index, {bool canDownload = true}) =>
    openMediaViewer(context, ids, index, canDownload: canDownload);

/// Ô nhập số tiền lớn.
class AmountField extends StatelessWidget {
  const AmountField({super.key, required this.controller, this.color, this.suffix, this.autofocus = false, this.label});
  final TextEditingController controller;
  final Color? color;
  final String? suffix;
  final bool autofocus;
  final String? label;

  @override
  Widget build(BuildContext context) => TextField(
    controller: controller,
    autofocus: autofocus,
    keyboardType: const TextInputType.numberWithOptions(decimal: true),
    inputFormatters: const [ThousandsInputFormatter()],
    style: TextStyle(fontSize: 30, fontWeight: FontWeight.w800, color: color),
    decoration: InputDecoration(labelText: label, hintText: '0', suffixText: suffix),
  );
}

/// Chọn danh mục dạng lưới (cấp 1, chạm để mở cấp 2).
Future<Category?> pickCategory(BuildContext context, WidgetRef ref, int type) {
  return showModalBottomSheet<Category>(
    sheetAnimationStyle: kSheetAnim,
    context: context,
    isScrollControlled: true,
    builder: (c) => DraggableScrollableSheet(
      expand: false,
      initialChildSize: 0.7,
      maxChildSize: 0.92,
      builder: (c, scroll) => _CategoryPicker(type: type, scroll: scroll),
    ),
  );
}

class _CategoryPicker extends ConsumerStatefulWidget {
  const _CategoryPicker({required this.type, required this.scroll});
  final int type;
  final ScrollController scroll;

  @override
  ConsumerState<_CategoryPicker> createState() => _CategoryPickerState();
}

class _CategoryPickerState extends ConsumerState<_CategoryPicker> {
  String? expanded;

  @override
  Widget build(BuildContext context) {
    final f = ref.watch(financeProvider);
    final cats = f.categories.where((c) => c.type == widget.type).toList();
    final roots = cats.where((c) => c.parentId == null).toList();
    return ListView(
      controller: widget.scroll,
      padding: const EdgeInsets.fromLTRB(16, 0, 16, 24),
      children: [
        const Text('Chọn danh mục', style: TextStyle(fontSize: 18, fontWeight: FontWeight.w700)),
        const SizedBox(height: 12),
        GridView.count(
          crossAxisCount: 4,
          shrinkWrap: true,
          physics: const NeverScrollableScrollPhysics(),
          childAspectRatio: 0.82,
          children: [
            for (final (i, c) in roots.indexed)
              Pressable(
                onTap: () {
                  final hasChildren = cats.any((x) => x.parentId == c.id);
                  if (hasChildren && expanded != c.id) {
                    setState(() => expanded = c.id);
                  } else {
                    Navigator.pop(context, c);
                  }
                },
                child: Column(
                  children: [
                    CircleIcon(icon: c.icon, color: hexColor(c.color), size: 52),
                    const SizedBox(height: 6),
                    Text(c.name, textAlign: TextAlign.center, maxLines: 2, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 12)),
                  ],
                ),
              ).stagger(i),
          ],
        ),
        AnimatedSize(
          duration: const Duration(milliseconds: 250),
          curve: Curves.easeOutCubic,
          child: expanded == null
              ? const SizedBox(width: double.infinity)
              : Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Divider(height: 24),
                    Text('Trong "${f.category(expanded)?.name}"', style: const TextStyle(fontWeight: FontWeight.w600)),
                    const SizedBox(height: 8),
                    Wrap(
                      spacing: 8,
                      runSpacing: 8,
                      children: [
                        ActionChip(label: Text('Chọn "${f.category(expanded)?.name}"'), onPressed: () => Navigator.pop(context, f.category(expanded))),
                        for (final c in cats.where((x) => x.parentId == expanded))
                          ActionChip(
                            avatar: Icon(Icons.subdirectory_arrow_right_rounded, size: 16, color: hexColor(c.color)),
                            label: Text(c.name),
                            onPressed: () => Navigator.pop(context, c),
                          ),
                      ],
                    ),
                  ],
                ),
        ),
      ],
    );
  }
}

/// Chọn tài khoản.
Future<Account?> pickAccount(BuildContext context, WidgetRef ref, {String? exclude}) {
  final f = ref.read(financeProvider);
  return showModalBottomSheet<Account>(
    sheetAnimationStyle: kSheetAnim,
    context: context,
    builder: (c) => SafeArea(
      child: ListView(
        shrinkWrap: true,
        children: [
          const Padding(
            padding: EdgeInsets.fromLTRB(20, 0, 20, 8),
            child: Text('Chọn tài khoản', style: TextStyle(fontSize: 18, fontWeight: FontWeight.w700)),
          ),
          for (final a in f.accounts.where((a) => !a.isArchived && a.id != exclude))
            ListTile(
              leading: CircleIcon(icon: a.icon, color: hexColor(a.color), size: 40),
              title: Text(a.name),
              subtitle: CountText(values: [f.balance(a)], text: (cv) => f.money(cv[0], a.currencyCode)),
              onTap: () => Navigator.pop(c, a),
            ),
        ],
      ),
    ),
  );
}

/// Hàng nút chọn nhanh nguồn tiền (Tiền mặt / Ngân hàng / Ví...). Chạm 1 lần là chọn.
class AccountChips extends ConsumerWidget {
  const AccountChips({super.key, required this.selected, required this.onChanged, this.exclude, this.label, this.currency});
  final String? selected;
  final ValueChanged<Account> onChanged;
  final String? exclude;
  final String? label;

  /// Chỉ hiện tài khoản của tiền tệ này (vd giỏ đi chợ: VND).
  final String? currency;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final f = ref.watch(financeProvider);
    final list = f.accounts.where((a) => !a.isArchived && a.id != exclude && (currency == null || a.currencyCode == currency)).toList()
      ..sort((a, b) => (a.isCash ? 0 : 1).compareTo(b.isCash ? 0 : 1)); // tiền mặt lên đầu
    final scheme = Theme.of(context).colorScheme;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (label != null)
          Padding(
            padding: const EdgeInsets.only(left: 4, bottom: 6),
            child: Text(label!, style: const TextStyle(fontWeight: FontWeight.w600)),
          ),
        SizedBox(
          // Chữ lớn → hàng cao theo (không tràn tên / số dư)
          height: MediaQuery.textScalerOf(context).scale(64).clamp(64.0, 104.0),
          child: ListView(
            scrollDirection: Axis.horizontal,
            children: [
              for (final (i, a) in list.indexed)
                Padding(
                  padding: const EdgeInsets.only(right: 8),
                  child: Pressable(
                    onTap: () => onChanged(a),
                    child: AnimatedContainer(
                      duration: const Duration(milliseconds: 250),
                      curve: Curves.easeOutCubic,
                      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                      decoration: BoxDecoration(
                        color: a.id == selected ? hexColor(a.color, scheme.primary).withValues(alpha: 0.18) : scheme.surfaceContainerLowest,
                        borderRadius: BorderRadius.circular(16),
                        border: Border.all(
                          color: a.id == selected ? hexColor(a.color, scheme.primary) : scheme.outlineVariant,
                          width: a.id == selected ? 2 : 1,
                        ),
                      ),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          CircleIcon(icon: a.icon, color: hexColor(a.color), size: 34),
                          const SizedBox(width: 8),
                          Column(
                            mainAxisAlignment: MainAxisAlignment.center,
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(a.name, style: const TextStyle(fontWeight: FontWeight.w700)),
                              CountText(
                                values: [f.balance(a)],
                                text: (cv) => f.money(cv[0], a.currencyCode),
                                style: TextStyle(fontSize: 11, color: scheme.onSurfaceVariant),
                              ),
                            ],
                          ),
                          AnimatedSize(
                            duration: const Duration(milliseconds: 200),
                            child: a.id == selected
                                ? Padding(
                                    padding: const EdgeInsets.only(left: 6),
                                    child: Icon(Icons.check_circle_rounded, size: 18, color: hexColor(a.color, scheme.primary)),
                                  )
                                : const SizedBox.shrink(),
                          ),
                        ],
                      ),
                    ),
                  ),
                ).stagger(i),
              Pressable(
                onTap: () => GoRouter.of(context).push('/accounts/edit'),
                child: Container(
                  width: 56,
                  decoration: BoxDecoration(
                    borderRadius: BorderRadius.circular(16),
                    border: Border.all(color: scheme.outlineVariant),
                  ),
                  child: Icon(Icons.add_rounded, color: scheme.primary),
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }
}

/// Chọn ngày (+ giờ nếu [withTime]) bằng bộ chọn hiện đại dùng chung toàn app.
Future<DateTime?> pickDateTime(BuildContext context, DateTime initial, {bool withTime = true, DateTime? firstDate, DateTime? lastDate, String? title}) =>
    showModernDatePicker(context, initial: initial, withTime: withTime, firstDate: firstDate, lastDate: lastDate, title: title);

/// Hàng thông tin dạng "nhãn — giá trị" có thể bấm.
class InfoTile extends StatelessWidget {
  const InfoTile({super.key, required this.icon, required this.label, required this.value, this.onTap, this.color});
  final IconData icon;
  final String label;
  final String value;
  final VoidCallback? onTap;
  final Color? color;

  @override
  Widget build(BuildContext context) => Pressable(
    onTap: onTap,
    scale: 0.98,
    child: Padding(
      padding: const EdgeInsets.symmetric(vertical: 10),
      child: Row(
        children: [
          Icon(icon, color: color ?? Theme.of(context).colorScheme.primary),
          const SizedBox(width: 14),
          Text(label, style: TextStyle(color: Theme.of(context).colorScheme.onSurfaceVariant)),
          const SizedBox(width: 12),
          Expanded(
            child: Text(
              value,
              textAlign: TextAlign.end,
              style: const TextStyle(fontWeight: FontWeight.w600),
              overflow: TextOverflow.ellipsis,
            ),
          ),
          if (onTap != null) const Icon(Icons.chevron_right_rounded),
        ],
      ),
    ),
  );
}

String dateLabel(DateTime d) => Fmt.date(d);

/// Chọn ngày đầu tuần (T2 … CN), lưu ngay vào cài đặt — mọi lịch trong app đổi theo.
class FirstDayPicker extends ConsumerWidget {
  const FirstDayPicker({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final store = ref.watchTables(const [E.appSettings]);
    final cfg = TimeConfig.of(store);
    final scheme = Theme.of(context).colorScheme;
    // 7 ô tròn chia đều bề ngang: màn hẹp thu nhỏ ô (tối đa 40) + chữ co theo ô → không tràn ở 320dp / chữ lớn
    return LayoutBuilder(
      builder: (context, c) {
        final d = ((c.maxWidth - 6 * 4) / 7).clamp(28.0, 40.0);
        return Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            for (var wd = 1; wd <= 7; wd++)
              Tooltip(
                message: Fmt.weekdays[wd - 1],
                child: Pressable(
                  onTap: () {
                    if (wd == cfg.firstDayOfWeek) return;
                    Haptic.selectionClick();
                    cfg.copyWith(firstDayOfWeek: wd).save(store);
                  },
                  child: AnimatedContainer(
                    duration: const Duration(milliseconds: 240),
                    curve: Curves.easeOutCubic,
                    width: d,
                    height: d,
                    alignment: Alignment.center,
                    padding: const EdgeInsets.all(4),
                    decoration: BoxDecoration(
                      shape: BoxShape.circle,
                      color: wd == cfg.firstDayOfWeek ? scheme.primary : scheme.surfaceContainerHighest.withValues(alpha: 0.7),
                    ),
                    child: FittedBox(
                      fit: BoxFit.scaleDown,
                      child: Text(
                        Fmt.weekdaysShort[wd - 1],
                        style: TextStyle(
                          fontSize: 13,
                          fontWeight: FontWeight.w700,
                          color: wd == cfg.firstDayOfWeek ? scheme.onPrimary : scheme.onSurfaceVariant,
                        ),
                      ),
                    ),
                  ),
                ),
              ),
          ],
        );
      },
    );
  }
}

/// Trạng thái tải lên của MỘT ảnh (đặt chồng lên ảnh xem trước): vòng tiến độ khi đang gửi, biểu tượng lỗi (chạm xem lý do + thử lại)
/// khi máy chủ từ chối / hết lượt thử, đồng hồ khi đang chờ gửi lại. Ảnh đã lên máy chủ → không hiện gì.
class UploadStatusBadge extends ConsumerWidget {
  const UploadStatusBadge(this.fileId, {super.key});
  final String fileId;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final progress = ref.watch(syncProvider.select((s) => s.uploadProgress[fileId]));
    final (pending, error, waiting) = ref.watch(
      storeProvider.select((s) {
        final at = s.uploadRetry(fileId).at;
        return (s.isPendingUpload(fileId), s.uploadError(fileId), at != null && at.isAfter(DateTime.now()));
      }),
    );
    if (!pending) return const SizedBox.shrink();
    const box = BoxDecoration(color: Colors.black54, shape: BoxShape.circle);
    if (error != null) {
      return Semantics(
        button: true,
        label: 'Ảnh chưa tải lên được: $error. Chạm để thử lại',
        child: GestureDetector(
          onTap: () {
            showToast(context, 'Ảnh chưa tải lên được: $error', error: true);
            final store = ref.read(storeProvider);
            if (!store.uploadRejected(fileId) && store.clearUploadError(fileId)) ref.read(syncProvider).schedule(const Duration(milliseconds: 100));
          },
          child: Container(
            key: const ValueKey('uploadError'),
            padding: const EdgeInsets.all(4),
            decoration: box,
            child: const Icon(Icons.error_rounded, size: 16, color: Color(0xFFFF6B6B)),
          ),
        ),
      );
    }
    if (progress != null) {
      return Container(
        key: const ValueKey('uploadProgress'),
        padding: const EdgeInsets.all(4),
        decoration: box,
        child: SizedBox.square(
          dimension: 16,
          child: CircularProgressIndicator(value: progress <= 0 ? null : progress, strokeWidth: 2.2, color: Colors.white),
        ),
      );
    }
    if (waiting) {
      return Container(
        key: const ValueKey('uploadWaiting'),
        padding: const EdgeInsets.all(4),
        decoration: box,
        child: const Icon(Icons.schedule_rounded, size: 16, color: Colors.white),
      );
    }
    return const SizedBox.shrink();
  }
}
