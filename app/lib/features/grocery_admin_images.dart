// Quản trị ẢNH SẢN PHẨM của một nguồn Đi chợ (V3.4).
// Mặc định tắt. Bật "Tải ảnh" → worker tải sau bước giá (qua chính sách miền đã duyệt); ảnh mới ở trạng thái Chờ duyệt.
// Bật "Hiện ảnh" + duyệt → người dùng thấy ảnh thật; tắt / thu hồi → app quay về hình minh họa ngay (URL ngừng phục vụ).
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:image_picker/image_picker.dart';

import '../core/theme.dart';
import '../core/ui.dart';
import '../data/api.dart';
import '../data/grocery.dart';
import 'grocery_art.dart';

const imageStatusLabel = {
  'none': 'Chưa có ảnh',
  'queued': 'Chờ tải',
  'pending': 'Chờ duyệt',
  'approved': 'Đã duyệt',
  'hidden': 'Đã ẩn',
  'failed': 'Lỗi',
  'revoked': 'Đã thu hồi',
};

Color imageStatusColor(String s, ColorScheme scheme) => switch (s) {
  'approved' => AppColors.income,
  'pending' || 'queued' => AppColors.warning,
  'failed' || 'revoked' => scheme.error,
  _ => scheme.onSurfaceVariant,
};

class GroceryImagesAdminPage extends StatefulWidget {
  const GroceryImagesAdminPage({super.key, required this.api, required this.source});
  final GroceryAdminApi api;
  final Map<String, dynamic> source;

  @override
  State<GroceryImagesAdminPage> createState() => _GroceryImagesAdminPageState();
}

class _GroceryImagesAdminPageState extends State<GroceryImagesAdminPage> {
  Map<String, dynamic>? _p;
  String? _status;
  bool _busy = false;
  String get _id => widget.source['id'] as String;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    try {
      final p = await widget.api.images(_id, status: _status);
      if (mounted) setState(() => _p = p);
    } on ApiException catch (e) {
      if (mounted) showToast(context, e.message, error: true);
    }
  }

  Future<void> _do(Future<Object?> Function() f, {String? ok}) async {
    setState(() => _busy = true);
    try {
      await f();
      if (mounted && ok != null) showToast(context, ok);
      await _load();
    } on ApiException catch (e) {
      if (mounted) showToast(context, e.fieldErrors.values.firstOrNull ?? e.message, error: true);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  /// Sửa quy tắc trường ảnh = tạo phiên bản cấu hình NHÁP mới (chạy thử + kích hoạt như mọi thay đổi cấu hình khác).
  Future<void> _editField() async {
    final latest = widget.source['latest'] as Map?;
    final cfg = Map<String, dynamic>.from((latest?['config'] as Map?) ?? const {});
    final cur = (cfg['images'] as Map?)?['field'] as String? ?? '';
    final ctl = TextEditingController(text: cur);
    final v = await showDialog<String>(
      context: context,
      builder: (c) => AlertDialog(
        title: const Text('Trường ảnh'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            TextField(
              controller: ctl,
              autofocus: true,
              decoration: const InputDecoration(labelText: 'Quy tắc', hintText: 'jsonld · meta:og:image · css:img.main@src · json:props.image'),
            ),
            const SizedBox(height: 8),
            const Text(
              'Chỉ áp dụng cho trang ra đúng MỘT mặt hàng (trang chi tiết) — ảnh luôn gắn đúng nguồn + SKU + biến thể. '
              'Để trống để bỏ. Lưu sẽ tạo phiên bản nháp mới, cần chạy thử và kích hoạt.',
              style: TextStyle(fontSize: 12.5),
            ),
          ],
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(c), child: const Text('Huỷ')),
          FilledButton(onPressed: () => Navigator.pop(c, ctl.text.trim()), child: const Text('Tạo bản nháp')),
        ],
      ),
    );
    ctl.dispose();
    if (v == null || v == cur) return;
    if (v.isEmpty) {
      cfg.remove('images');
    } else {
      cfg['images'] = {'field': v};
    }
    await _do(
      () => widget.api.patch(_id, {'config': cfg, 'baseVersion': latest?['version'], 'changeNote': v.isEmpty ? 'Bỏ trường ảnh' : 'Trường ảnh: $v'}),
      ok: 'Đã tạo phiên bản nháp — chạy thử rồi kích hoạt',
    );
  }

  Future<void> _revoke() async {
    final reason = TextEditingController();
    final ok = await showDialog<bool>(
      context: context,
      builder: (c) => AlertDialog(
        title: const Text('Thu hồi toàn bộ ảnh?'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Text('Tắt tải + hiện ảnh, ngừng phục vụ mọi ảnh của nguồn và xoá tệp không còn dùng. App quay về hình minh họa.'),
            TextField(
              controller: reason,
              decoration: const InputDecoration(labelText: 'Lý do'),
            ),
          ],
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(c), child: const Text('Huỷ')),
          FilledButton(
            style: FilledButton.styleFrom(backgroundColor: Theme.of(c).colorScheme.error),
            onPressed: () => Navigator.pop(c, true),
            child: const Text('Thu hồi'),
          ),
        ],
      ),
    );
    if (ok == true) await _do(() => widget.api.revokeImages(_id, reason.text.trim()), ok: 'Đã thu hồi ảnh của nguồn');
    reason.dispose();
  }

  Future<void> _open(Map<String, dynamic> it) async {
    final changed = await showModalBottomSheet<bool>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      builder: (_) => _ImageSheet(api: widget.api, item: it),
    );
    if (changed == true) await _load();
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final muted = TextStyle(fontSize: 12.5, color: scheme.onSurfaceVariant);
    final p = _p;
    final counts = Map<String, dynamic>.from((p?['counts'] as Map?) ?? const {});
    final items = [for (final i in (p?['items'] as List? ?? const [])) Map<String, dynamic>.from(i as Map)];
    return Scaffold(
      appBar: AppBar(title: Text('Ảnh · ${widget.source['name']}')),
      body: p == null
          ? const SkeletonList()
          : RefreshIndicator(
              onRefresh: _load,
              child: ListView(
                padding: const EdgeInsets.fromLTRB(16, 8, 16, 32),
                children: [
                  Text(
                    p['imagesCollect'] == true
                        ? (p['imagesDisplay'] == true ? 'Đang tải và hiện ảnh đã duyệt.' : 'Đang tải ảnh — chưa hiện cho người dùng.')
                        : 'Tải ảnh đang tắt — người dùng thấy hình minh họa.',
                    style: muted,
                  ),
                  ListTile(
                    contentPadding: EdgeInsets.zero,
                    leading: const Icon(Icons.rule_rounded),
                    title: const Text('Trường ảnh'),
                    subtitle: Text(p['imageField'] as String? ?? 'Chưa đặt — chỉ dùng JSON-LD / trường image của mục', style: muted),
                    trailing: const Icon(Icons.edit_rounded),
                    onTap: _busy ? null : _editField,
                  ),
                  Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    children: [
                      FilledButton.tonalIcon(
                        onPressed: _busy || p['imagesCollect'] != true ? null : () => _do(() => widget.api.collectImages(_id), ok: 'Đã xếp lượt tải ảnh'),
                        icon: const Icon(Icons.download_rounded),
                        label: const Text('Tải ảnh ngay'),
                      ),
                      OutlinedButton.icon(
                        onPressed: _busy || (counts['pending'] ?? 0) == 0
                            ? null
                            : () async {
                                if (await confirm(context, 'Duyệt ${counts['pending']} ảnh đang chờ?')) {
                                  await _do(() => widget.api.approveAllImages(_id), ok: 'Đã duyệt');
                                }
                              },
                        icon: const Icon(Icons.done_all_rounded),
                        label: const Text('Duyệt tất cả'),
                      ),
                      OutlinedButton.icon(
                        style: OutlinedButton.styleFrom(foregroundColor: scheme.error),
                        onPressed: _busy ? null : _revoke,
                        icon: const Icon(Icons.block_rounded),
                        label: const Text('Thu hồi'),
                      ),
                    ],
                  ),
                  const SizedBox(height: 12),
                  Wrap(
                    spacing: 6,
                    runSpacing: 6,
                    children: [
                      ChoiceChip(
                        label: const Text('Có ảnh / URL'),
                        selected: _status == null,
                        onSelected: (_) {
                          setState(() => _status = null);
                          _load();
                        },
                      ),
                      for (final e in imageStatusLabel.entries)
                        ChoiceChip(
                          label: Text('${e.value} ${counts[e.key] ?? 0}'),
                          selected: _status == e.key,
                          onSelected: (_) {
                            setState(() => _status = e.key);
                            _load();
                          },
                        ),
                    ],
                  ),
                  const SizedBox(height: 8),
                  if (items.isEmpty)
                    Padding(
                      padding: const EdgeInsets.all(16),
                      child: Text('Không có mặt hàng nào', style: muted),
                    ),
                  for (final it in items)
                    ListTile(
                      contentPadding: EdgeInsets.zero,
                      leading: GroceryThumb(productKey: it['productKey'] as String?, size: 40, label: it['listingName'] as String?),
                      title: Text('${it['listingName']}', maxLines: 2, overflow: TextOverflow.ellipsis),
                      subtitle: Text(
                        'SKU ${it['sku']}${(it['variant'] as String? ?? '').isEmpty ? '' : ' · ${it['variant']}'}'
                        '${it['sourceHost'] == null ? '' : ' · ${it['sourceHost']}'}'
                        '${it['errorCode'] == null ? '' : ' · ${it['errorCode']}'}',
                        style: muted,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                      ),
                      trailing: Text(
                        imageStatusLabel[it['status']] ?? '${it['status']}',
                        style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w600, color: imageStatusColor(it['status'] as String, scheme)),
                      ),
                      onTap: () => _open(it),
                    ),
                ],
              ),
            ),
    );
  }
}

/// Xem trước (base64 — ảnh chưa duyệt không có URL công khai) + duyệt / ẩn / tải lại / thay bằng ảnh tải lên.
class _ImageSheet extends StatefulWidget {
  const _ImageSheet({required this.api, required this.item});
  final GroceryAdminApi api;
  final Map<String, dynamic> item;

  @override
  State<_ImageSheet> createState() => _ImageSheetState();
}

class _ImageSheetState extends State<_ImageSheet> {
  late Map<String, dynamic> _it = widget.item;
  Map<String, dynamic>? _pv;
  bool _busy = false, _changed = false;
  String? _err;

  @override
  void initState() {
    super.initState();
    _preview();
  }

  Future<void> _preview() async {
    final id = _it['imageId'] as String?;
    if (id == null || _it['sizeBytes'] == 0) return;
    try {
      final pv = await widget.api.previewImage(id);
      if (mounted) setState(() => _pv = pv);
    } on ApiException catch (e) {
      if (mounted) setState(() => _err = e.message);
    }
  }

  Future<void> _act(Future<Map<String, dynamic>> Function() f) async {
    setState(() => _busy = true);
    try {
      final r = await f();
      _changed = true;
      if (!mounted) return;
      setState(() {
        _it = r;
        _pv = null;
        _err = null;
      });
      await _preview();
    } on ApiException catch (e) {
      if (mounted) showToast(context, e.fieldErrors.values.firstOrNull ?? e.message, error: true);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _upload() async {
    final f = await ImagePicker().pickImage(source: ImageSource.gallery, maxWidth: 1024, maxHeight: 1024, imageQuality: 90, requestFullMetadata: false);
    if (f == null) return;
    final bytes = await f.readAsBytes();
    if (bytes.length > 3 * 1024 * 1024) {
      if (mounted) showToast(context, 'Ảnh quá 3 MB', error: true);
      return;
    }
    await _act(() => widget.api.uploadImage(_it['listingId'] as String, base64Encode(bytes)));
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final muted = TextStyle(fontSize: 12.5, color: scheme.onSurfaceVariant);
    final st = _it['status'] as String;
    final id = _it['imageId'] as String?;
    final pv = _pv;
    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (did, _) {
        if (!did) Navigator.pop(context, _changed);
      },
      child: SafeArea(
        child: SingleChildScrollView(
          padding: const EdgeInsets.fromLTRB(20, 0, 20, 20),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text('${_it['listingName']}', style: Theme.of(context).textTheme.titleMedium),
              Text(
                'SKU ${_it['sku']} · ${imageStatusLabel[st] ?? st}${switch (_it['origin']) {
                  'upload' => ' · ảnh tải lên',
                  'crawl' => ' · tự tải từ nguồn',
                  _ => '',
                }}',
                style: muted,
              ),
              const SizedBox(height: 12),
              Center(
                child: Container(
                  width: 192,
                  height: 192,
                  decoration: BoxDecoration(
                    color: Colors.white,
                    borderRadius: BorderRadius.circular(20),
                    border: Border.all(color: scheme.outlineVariant),
                  ),
                  clipBehavior: Clip.antiAlias,
                  child: pv != null
                      ? Image.memory(base64Decode(pv['dataBase64'] as String), fit: BoxFit.contain, gaplessPlayback: true)
                      : Center(
                          child: _err != null || id == null || _it['sizeBytes'] == 0
                              ? GroceryThumb(productKey: _it['productKey'] as String?, size: 120)
                              : const CircularProgressIndicator(),
                        ),
                ),
              ),
              if (pv != null)
                Padding(
                  padding: const EdgeInsets.only(top: 6),
                  child: Center(
                    child: Text(
                      '${pv['width']}×${pv['height']} · ${((pv['sizeBytes'] as num) / 1024).toStringAsFixed(1)} KB · v${pv['version']}',
                      style: muted,
                    ),
                  ),
                ),
              if (_err != null) Center(child: Text(_err!, style: muted)),
              if (_it['errorCode'] != null)
                Center(
                  child: Text('Lỗi: ${_it['errorCode']}', style: TextStyle(color: scheme.error)),
                ),
              const SizedBox(height: 16),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  if (id != null && st != 'approved' && _it['sizeBytes'] != 0)
                    FilledButton.icon(
                      onPressed: _busy ? null : () => _act(() => widget.api.reviewImage(id, 'approve')),
                      icon: const Icon(Icons.check_rounded),
                      label: const Text('Duyệt'),
                    ),
                  if (id != null && st != 'hidden')
                    OutlinedButton.icon(
                      onPressed: _busy ? null : () => _act(() => widget.api.reviewImage(id, 'hide')),
                      icon: const Icon(Icons.visibility_off_rounded),
                      label: const Text('Ẩn'),
                    ),
                  if (id != null && _it['origin'] != 'upload')
                    OutlinedButton.icon(
                      onPressed: _busy ? null : () => _act(() => widget.api.reviewImage(id, 'refetch')),
                      icon: const Icon(Icons.refresh_rounded),
                      label: const Text('Tải lại'),
                    ),
                  OutlinedButton.icon(
                    onPressed: _busy ? null : _upload,
                    icon: const Icon(Icons.upload_rounded),
                    label: Text(id == null ? 'Tải ảnh lên' : 'Thay bằng ảnh tải lên'),
                  ),
                ],
              ),
              const SizedBox(height: 8),
              Text('Ảnh tải lên được thu nhỏ về WebP ~192 px, duyệt luôn và worker không ghi đè.', style: muted),
            ],
          ),
        ),
      ),
    );
  }
}
