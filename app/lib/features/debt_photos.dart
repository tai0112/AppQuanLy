import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../core/config.dart';
import '../core/theme.dart';
import '../core/ui.dart';
import '../data/debt_actions.dart';
import '../data/local_store.dart';
import '../data/models.dart';
import '../providers.dart';
import 'common.dart';

/// Chọn ảnh chứng từ (máy ảnh / nhiều ảnh thư viện) có giới hạn số lượng & 15 MiB mỗi ảnh. Trả fileId đã lưu trên máy (chờ tải lên).
Future<List<String>> pickDebtPhotos(BuildContext context, WidgetRef ref, {required int already}) =>
    pickPhotos(context, ref, maxBytes: AppConfig.maxPhotoBytes, limit: AppConfig.maxPhotosPerRecord - already);

/// Mục ảnh trong form (tạo / sửa khoản nợ, thu / trả): xem trước, bỏ chọn trước khi lưu. Chưa ghi gì vào bản ghi cho tới khi Lưu.
class DebtPhotoField extends ConsumerWidget {
  const DebtPhotoField({super.key, required this.title, required this.fileIds, required this.onChanged});
  final String title;
  final List<String> fileIds;
  final ValueChanged<List<String>> onChanged;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final scheme = Theme.of(context).colorScheme;
    final full = fileIds.length >= AppConfig.maxPhotosPerRecord;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            Expanded(
              child: Text(title, style: const TextStyle(fontWeight: FontWeight.w700)),
            ),
            Text('${fileIds.length}/${AppConfig.maxPhotosPerRecord}', style: TextStyle(fontSize: 12, color: scheme.onSurfaceVariant)),
          ],
        ),
        const SizedBox(height: 8),
        PhotoGrid(
          size: 76,
          fileIds: fileIds,
          onAdd: full
              ? null
              : () async {
                  final ids = await pickDebtPhotos(context, ref, already: fileIds.length);
                  if (ids.isNotEmpty) onChanged([...fileIds, ...ids]);
                },
          onRemove: (id) => onChanged([...fileIds]..remove(id)),
        ),
        const SizedBox(height: 4),
        Text('Ảnh lưu trên máy và tự tải lên khi có mạng — không cần chờ tải xong.', style: TextStyle(fontSize: 11.5, color: scheme.onSurfaceVariant)),
      ],
    );
  }
}

/// Ảnh mới chọn trong form nhưng không được lưu (huỷ form / bỏ chọn) → không tải lên. Ảnh cũ / đã lưu không bị đụng.
void discardUnsavedPhotos(LocalStore store, Iterable<String> picked) {
  for (final id in picked) {
    store.cancelPendingUpload(id);
  }
}

/// Dải ảnh của MỘT bản ghi (ảnh gốc khoản nợ / ảnh một lần thu trả) ở chi tiết & lịch sử: số ảnh, ảnh thu nhỏ (chỉ ảnh đã có trên máy —
/// không tải ảnh gốc theo từng dòng), trạng thái từng ảnh, chạm để phóng to / vuốt, nút quản lý (thêm, gỡ có xác nhận, thử lại).
class DebtPhotoStrip extends ConsumerWidget {
  const DebtPhotoStrip({super.key, required this.ownerType, required this.ownerId, required this.title, this.paymentSaved = false});
  final int ownerType;
  final String ownerId;
  final String title;

  /// Dòng lịch sử thanh toán đã lưu: ảnh lỗi → "Đã lưu thanh toán. Có ảnh chưa đồng bộ."
  final bool paymentSaved;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final links = ref.watch(financeProvider.select((f) => f.photosFor(ownerType, ownerId)));
    final uploading = ref.watch(syncProvider.select((s) => s.uploadingFileId));
    final store = ref.watch(storeProvider);
    final scheme = Theme.of(context).colorScheme;
    final states = [for (final a in links) DebtPhotos.stateOf(store, a, uploadingFileId: uploading)];
    final failed = [
      for (final (i, a) in links.indexed)
        if (states[i] == DebtPhotoState.error) a,
    ];
    final full = links.length >= AppConfig.maxPhotosPerRecord;

    Future<void> add() async {
      final ids = await pickDebtPhotos(context, ref, already: links.length);
      if (ids.isEmpty) return;
      DebtPhotos.add(ref.read(storeProvider), ownerType, ownerId, ids);
      ref.read(syncProvider).schedule();
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            Icon(Icons.photo_library_outlined, size: 16, color: scheme.onSurfaceVariant),
            const SizedBox(width: 6),
            Expanded(
              child: Text(
                links.isEmpty ? '$title: chưa có' : '$title (${links.length})',
                style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w600, color: scheme.onSurfaceVariant),
              ),
            ),
            if (links.isNotEmpty)
              TextButton(
                style: TextButton.styleFrom(visualDensity: VisualDensity.compact),
                onPressed: () => showDebtPhotoManager(context, ownerType: ownerType, ownerId: ownerId, title: title),
                child: const Text('Quản lý'),
              ),
            IconButton(
              tooltip: full ? 'Đã đủ ${AppConfig.maxPhotosPerRecord} ảnh' : 'Thêm ảnh',
              visualDensity: VisualDensity.compact,
              icon: const Icon(Icons.add_a_photo_outlined, size: 19),
              onPressed: full ? null : add,
            ),
          ],
        ),
        if (links.isNotEmpty)
          SizedBox(
            height: 56,
            child: ListView.separated(
              scrollDirection: Axis.horizontal,
              itemCount: links.length,
              separatorBuilder: (_, _) => const SizedBox(width: 6),
              itemBuilder: (context, i) => _Thumb(
                link: links[i],
                state: states[i],
                size: 56,
                onTap: () => openGallery(context, [for (final a in links) a.fileId], i, canDownload: states[i] == DebtPhotoState.synced),
              ),
            ),
          ),
        if (failed.isNotEmpty)
          Padding(
            padding: const EdgeInsets.only(top: 4),
            child: Row(
              children: [
                Icon(Icons.cloud_off_rounded, size: 15, color: scheme.error),
                const SizedBox(width: 4),
                Expanded(
                  child: Text(
                    paymentSaved ? 'Đã lưu thanh toán. Có ảnh chưa đồng bộ.' : 'Có ảnh chưa đồng bộ.',
                    style: TextStyle(fontSize: 12, color: scheme.error, fontWeight: FontWeight.w600),
                  ),
                ),
                TextButton(
                  style: TextButton.styleFrom(visualDensity: VisualDensity.compact),
                  onPressed: () {
                    final store = ref.read(storeProvider);
                    for (final a in failed) {
                      DebtPhotos.retry(store, a);
                    }
                    ref.read(syncProvider).schedule(Duration.zero);
                  },
                  child: const Text('Thử lại ảnh'),
                ),
              ],
            ),
          ),
      ],
    );
  }
}

class _Thumb extends ConsumerWidget {
  const _Thumb({required this.link, required this.state, required this.size, this.onTap});
  final Attachment link;
  final DebtPhotoState state;
  final double size;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final scheme = Theme.of(context).colorScheme;
    final local = ref.watch(storeProvider.select((s) => s.hasLocalFile(link.fileId)));
    final badge = switch (state) {
      DebtPhotoState.synced => null,
      DebtPhotoState.pending => Icon(Icons.schedule_rounded, size: 13, color: scheme.onSecondaryContainer),
      DebtPhotoState.uploading => const SizedBox(width: 11, height: 11, child: CircularProgressIndicator(strokeWidth: 1.6)),
      DebtPhotoState.error => Icon(Icons.error_rounded, size: 13, color: scheme.error),
    };
    return Semantics(
      button: true,
      label: switch (state) {
        DebtPhotoState.synced => 'Ảnh chứng từ',
        DebtPhotoState.pending => 'Ảnh chờ tải lên',
        DebtPhotoState.uploading => 'Ảnh đang tải lên',
        DebtPhotoState.error => 'Ảnh lỗi đồng bộ',
      },
      child: Pressable(
        onTap: onTap,
        child: SizedBox(
          width: size,
          height: size,
          child: Stack(
            fit: StackFit.expand,
            children: [
              // Chỉ vẽ ảnh đã có trên máy (đồng bộ tải nền); chưa có → ô trống, chạm mở trình xem mới tải ảnh.
              if (local)
                AppImage(image: StoredImage(link.fileId, ref.read(storeProvider)), radius: 10)
              else
                DecoratedBox(
                  decoration: BoxDecoration(color: scheme.surfaceContainerHighest, borderRadius: BorderRadius.circular(10)),
                  child: Icon(Icons.image_outlined, size: 20, color: scheme.onSurfaceVariant),
                ),
              if (badge != null)
                Positioned(
                  right: 3,
                  bottom: 3,
                  child: Container(
                    padding: const EdgeInsets.all(2),
                    decoration: BoxDecoration(color: scheme.surface.withValues(alpha: 0.9), shape: BoxShape.circle),
                    child: badge,
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Bảng quản lý ảnh của một bản ghi: lưới ảnh có trạng thái, chạm để phóng to (vuốt qua lại), thêm, gỡ có xác nhận, thử lại từng ảnh.
Future<void> showDebtPhotoManager(BuildContext context, {required int ownerType, required String ownerId, required String title}) => showModalBottomSheet<void>(
  context: context,
  isScrollControlled: true,
  showDragHandle: true,
  useSafeArea: true,
  sheetAnimationStyle: kSheetAnim,
  builder: (_) => _DebtPhotoManager(ownerType: ownerType, ownerId: ownerId, title: title),
);

class _DebtPhotoManager extends ConsumerWidget {
  const _DebtPhotoManager({required this.ownerType, required this.ownerId, required this.title});
  final int ownerType;
  final String ownerId;
  final String title;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final links = ref.watch(financeProvider.select((f) => f.photosFor(ownerType, ownerId)));
    final uploading = ref.watch(syncProvider.select((s) => s.uploadingFileId));
    final store = ref.watch(storeProvider);
    final scheme = Theme.of(context).colorScheme;
    final full = links.length >= AppConfig.maxPhotosPerRecord;
    final ids = [for (final a in links) a.fileId];

    return SingleChildScrollView(
      padding: const EdgeInsets.fromLTRB(16, 0, 16, 24),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          Text('$title (${links.length}/${AppConfig.maxPhotosPerRecord})', style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w800)),
          const SizedBox(height: 4),
          Text('Thêm / gỡ ảnh không đổi số tiền, ngày hay số dư.', style: TextStyle(fontSize: 12, color: scheme.onSurfaceVariant)),
          const SizedBox(height: 12),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              for (final (i, a) in links.indexed)
                () {
                  final st = DebtPhotos.stateOf(store, a, uploadingFileId: uploading);
                  return SizedBox(
                    width: 96,
                    child: Column(
                      children: [
                        Stack(
                          children: [
                            _Thumb(
                              link: a,
                              state: st,
                              size: 96,
                              onTap: () => openGallery(context, ids, i, canDownload: st == DebtPhotoState.synced),
                            ),
                            Positioned(
                              right: 4,
                              top: 4,
                              child: Pressable(
                                onTap: () async {
                                  final ok = await confirm(
                                    context,
                                    'Gỡ ảnh này?',
                                    message: 'Chỉ gỡ ảnh, không đổi số tiền hay lịch sử.',
                                    ok: 'Gỡ ảnh',
                                    danger: true,
                                  );
                                  if (ok) DebtPhotos.remove(ref.read(storeProvider), a);
                                },
                                child: const CircleAvatar(
                                  radius: 12,
                                  backgroundColor: Colors.black54,
                                  child: Icon(Icons.close, size: 14, color: Colors.white),
                                ),
                              ),
                            ),
                          ],
                        ),
                        if (st == DebtPhotoState.error)
                          TextButton(
                            style: TextButton.styleFrom(visualDensity: VisualDensity.compact),
                            onPressed: () {
                              DebtPhotos.retry(ref.read(storeProvider), a);
                              ref.read(syncProvider).schedule(Duration.zero);
                            },
                            child: const Text('Thử lại'),
                          ),
                        if (st == DebtPhotoState.error)
                          Text(
                            DebtPhotos.describeError(store, a),
                            maxLines: 3,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(fontSize: 10.5, color: scheme.error),
                          ),
                      ],
                    ),
                  );
                }(),
              if (!full)
                Pressable(
                  onTap: () async {
                    final picked = await pickDebtPhotos(context, ref, already: links.length);
                    if (picked.isEmpty) return;
                    DebtPhotos.add(ref.read(storeProvider), ownerType, ownerId, picked);
                    ref.read(syncProvider).schedule();
                  },
                  child: Container(
                    width: 96,
                    height: 96,
                    decoration: BoxDecoration(
                      color: scheme.surfaceContainerHighest.withValues(alpha: 0.5),
                      borderRadius: BorderRadius.circular(16),
                      border: Border.all(color: scheme.outlineVariant),
                    ),
                    child: Icon(Icons.add_a_photo_rounded, color: scheme.primary),
                  ),
                ),
            ],
          ),
        ],
      ),
    );
  }
}
