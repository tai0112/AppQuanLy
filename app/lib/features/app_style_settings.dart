import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:image_picker/image_picker.dart';

import '../core/app_style.dart';
import '../core/ui.dart';
import '../data/home_style.dart';
import '../providers.dart';
import 'home_style_view.dart';
import 'style_backdrop.dart';

/// Cài đặt › Giao diện & phong cách: chỉnh phong cách NHÁP (xem trước nhiều màn), Áp dụng mới ghi.
/// Chỉ lưu trên máy (HomeStyleRepo), không đổi dữ liệu / bố cục / chế độ Sáng-Tối của người dùng.
class AppStyleSettingsPage extends ConsumerStatefulWidget {
  const AppStyleSettingsPage({super.key});
  @override
  ConsumerState<AppStyleSettingsPage> createState() => _AppStyleSettingsPageState();
}

class _AppStyleSettingsPageState extends ConsumerState<AppStyleSettingsPage> {
  late HomeStyle style;
  late HomeStyle original;
  late String owner;
  PreviewScreen screen = PreviewScreen.home;
  bool saved = false;
  bool saving = false;
  bool picking = false;
  bool confirming = false;
  bool cleanView = false;
  bool get dirty => style != original;

  @override
  void initState() {
    super.initState();
    style = original = ref.read(homeStyleProvider);
    owner = ref.read(homeStyleOwnerProvider);
  }

  @override
  void dispose() {
    // Huỷ / đóng: xoá ảnh nền tạm đã chọn mà chưa áp dụng (chỉ kho ảnh nền, không đụng ảnh giao dịch)
    if (!saved) HomeStyleRepo.instance?.cleanup(owner);
    super.dispose();
  }

  void restyle(HomeStyle s) => setState(() => style = s);

  /// Chọn ảnh từ thư viện (người dùng chủ động). Huỷ chọn → không đổi gì.
  Future<void> pickWallpaper() async {
    final repo = HomeStyleRepo.instance;
    if (repo == null || picking) return;
    setState(() => picking = true);
    try {
      XFile? file;
      try {
        file = await ImagePicker().pickImage(source: ImageSource.gallery, requestFullMetadata: false);
      } on PlatformException catch (e) {
        if (mounted) {
          showToast(
            context,
            e.code.contains('access_denied') ? 'Chưa có quyền truy cập ảnh. Bật trong Cài đặt của máy.' : 'Không mở được ảnh: ${e.message ?? e.code}',
            error: true,
          );
        }
        return;
      }
      if (file == null || !mounted) return;
      final raw = await file.readAsBytes();
      // Bản nền riêng: xoay theo EXIF, ≤1920px, ≤2MB, bỏ metadata vị trí (ảnh gốc giữ nguyên)
      final processed = await compute(processWallpaper, raw);
      if (!mounted) return;
      if (processed == null) {
        showToast(context, 'Không đọc được ảnh này, hãy chọn ảnh khác', error: true);
        return;
      }
      final id = await repo.addWallpaper(owner, processed.bytes);
      if (!mounted) return;
      restyle(style.withWallpaper(id, processed));
      if (processed.busy) showToast(context, 'Ảnh nhiều chi tiết: đã chọn phạm vi "Vùng chào hỏi" cho dễ đọc');
    } catch (e) {
      if (mounted) showToast(context, 'Không dùng được ảnh: $e', error: true);
    } finally {
      if (mounted) setState(() => picking = false);
    }
  }

  Future<void> apply() async {
    setState(() => saving = true);
    try {
      await ref.read(homeStyleProvider.notifier).apply(style);
    } catch (e) {
      if (mounted) {
        setState(() => saving = false);
        showToast(context, 'Không lưu được phong cách: $e', error: true);
      }
      return;
    }
    if (!mounted) return;
    setState(() {
      saving = false;
      saved = true;
    });
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) Navigator.of(context).pop();
    });
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final store = ref.read(storeProvider);
    final tone = style.isPersonal && style.wallpaperId != null
        ? toneFor(style, appThemeFor(context, store, style), strict: style.scope == HomeStyle.scopeApp)
        : null;
    final hasAccent = presetAccent(style.preset, false) != null;
    Widget label(String text) => Padding(
      padding: const EdgeInsets.only(top: 14, bottom: 6),
      child: Text(
        text,
        style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w700, color: scheme.onSurfaceVariant),
      ),
    );
    Widget note(String text) => Padding(
      padding: const EdgeInsets.only(top: 6),
      child: Text(text, style: TextStyle(fontSize: 12, color: scheme.onSurfaceVariant)),
    );
    Widget chips(List<(String, String)> items, String value, ValueChanged<String> onSelected) => Wrap(
      spacing: 8,
      runSpacing: 4,
      children: [for (final (id, text) in items) ChoiceChip(label: Text(text), selected: value == id, onSelected: (_) => onSelected(id))],
    );

    return PopScope(
      canPop: saved || !dirty,
      onPopInvokedWithResult: (didPop, result) async {
        if (didPop || confirming) return;
        confirming = true;
        try {
          final discard = await confirm(context, 'Bỏ thay đổi?', message: 'Phong cách chưa được áp dụng.', ok: 'Bỏ thay đổi', danger: true);
          if (discard && mounted) {
            setState(() => saved = true);
            WidgetsBinding.instance.addPostFrameCallback((_) {
              if (mounted) Navigator.of(context).pop();
            });
          }
        } finally {
          confirming = false;
        }
      },
      child: Scaffold(
        appBar: AppBar(title: const Text('Giao diện & phong cách')),
        body: ListView(
          padding: const EdgeInsets.fromLTRB(16, 4, 16, 24),
          children: [
            SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  for (final info in HomePresetInfo.all)
                    Padding(
                      padding: const EdgeInsets.only(right: 4),
                      child: HomePresetTile(
                        info: info,
                        style: style,
                        selected: style.preset == info.id,
                        onTap: () {
                          if (info.id == HomeStyle.personal && style.wallpaperId == null) {
                            pickWallpaper();
                          } else {
                            restyle(style.copyWith(preset: info.id));
                          }
                        },
                      ),
                    ),
                ],
              ),
            ),
            const SizedBox(height: 10),
            AppStylePreview(
              style: style,
              screen: screen,
              cleanView: cleanView,
              onScreen: (s) => setState(() => screen = s),
              onAlign: (x, y) => restyle(style.copyWith(alignX: x, alignY: y)),
            ),
            if (style.isPersonal && style.wallpaperId != null)
              Padding(
                padding: const EdgeInsets.only(top: 6),
                child: Align(
                  alignment: Alignment.centerRight,
                  child: FilterChip(
                    avatar: Icon(cleanView ? Icons.visibility_off_outlined : Icons.visibility_outlined, size: 16),
                    label: Text(cleanView ? 'Hiện giao diện' : 'Xem ảnh thuần'),
                    selected: cleanView,
                    onSelected: (v) => setState(() => cleanView = v),
                  ),
                ),
              ),
            note('Chạm thanh điều hướng trong ô để xem từng màn. Số tiền luôn ẩn khi xem trước.'),
            if (picking) const Padding(padding: EdgeInsets.only(top: 8), child: LinearProgressIndicator()),
            if (forcesDark(style)) note('Midnight luôn dùng nền tối cho toàn ứng dụng; chọn phong cách khác để trở lại chế độ Sáng/Tối của bạn.'),
            const SizedBox(height: 8),
            AppCard(
              padding: const EdgeInsets.fromLTRB(12, 4, 12, 8),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  if (style.isPersonal) ...[
                    label('Ảnh nền'),
                    if (style.wallpaperId != null) note('Kéo trong ô xem trước để chọn vùng ảnh hiển thị.'),
                    Wrap(
                      spacing: 8,
                      children: [
                        TextButton.icon(
                          onPressed: picking ? null : pickWallpaper,
                          icon: const Icon(Icons.photo_library_outlined),
                          label: Text(style.wallpaperId == null ? 'Chọn ảnh' : 'Đổi ảnh'),
                        ),
                        if (style.wallpaperId != null) ...[
                          TextButton.icon(
                            onPressed: style.alignX == 0 && style.alignY == 0 ? null : () => restyle(style.copyWith(alignX: 0, alignY: 0)),
                            icon: const Icon(Icons.center_focus_strong_outlined),
                            label: const Text('Căn giữa'),
                          ),
                          TextButton.icon(
                            onPressed: () => restyle(style.withoutWallpaper()),
                            icon: const Icon(Icons.delete_outline_rounded),
                            label: const Text('Xóa ảnh'),
                          ),
                        ],
                      ],
                    ),
                    if (style.wallpaperId != null) ...[
                      label('Chế độ hiển thị'),
                      chips(
                        const [(HomeStyle.fitCover, 'Lấp đầy'), (HomeStyle.fitContain, 'Toàn ảnh')],
                        style.wallpaperFit,
                        (v) => restyle(style.copyWith(wallpaperFit: v)),
                      ),
                      label('Thu phóng: ${style.zoom.toStringAsFixed(1)}x'),
                      Slider(
                        value: style.zoom,
                        min: 1.0,
                        max: HomeStyle.maxZoom,
                        divisions: 15,
                        label: '${style.zoom.toStringAsFixed(1)}x',
                        onChanged: (v) => restyle(style.copyWith(zoom: v)),
                      ),
                      label('Vị trí ảnh'),
                      Row(
                        children: [
                          const Icon(Icons.swap_horiz_rounded, size: 18),
                          Expanded(
                            child: Slider(
                              value: style.alignX,
                              min: -1,
                              max: 1,
                              label: 'Ngang',
                              onChanged: (v) => restyle(style.copyWith(alignX: v)),
                            ),
                          ),
                          const Icon(Icons.swap_vert_rounded, size: 18),
                          Expanded(
                            child: Slider(
                              value: style.alignY,
                              min: -1,
                              max: 1,
                              label: 'Dọc',
                              onChanged: (v) => restyle(style.copyWith(alignY: v)),
                            ),
                          ),
                        ],
                      ),
                      label('Độ phủ nền: ${(style.overlay * 100).round()}%'),
                      Slider(
                        value: style.overlay,
                        max: HomeStyle.maxOverlay,
                        divisions: 16,
                        label: '${(style.overlay * 100).round()}%',
                        onChanged: (v) => restyle(style.copyWith(overlay: v)),
                      ),
                      label('Làm mờ nền: ${style.blur.round()}'),
                      Slider(
                        value: style.blur,
                        max: HomeStyle.maxBlur,
                        divisions: 20,
                        label: '${style.blur.round()}',
                        onChanged: (v) => restyle(style.copyWith(blur: v)),
                      ),
                      (() {
                        final curCardAlpha = (style.cardOpacity ?? HomeStyle.personalDefaultCardAlpha).clamp(0.4, 1.0);
                        return Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            label('Độ đục thẻ: ${(curCardAlpha * 100).round()}%'),
                            Slider(
                              value: curCardAlpha,
                              min: 0.4,
                              max: 1.0,
                              divisions: 12,
                              label: '${(curCardAlpha * 100).round()}%',
                              onChanged: (v) => restyle(style.copyWith(cardOpacity: v)),
                            ),
                            if (tone != null && tone.cardAlpha > curCardAlpha + 0.01)
                              note('Tự tăng độ đục thẻ lên ${(tone.cardAlpha * 100).round()}% để chữ trong thẻ đạt độ tương phản ≥ 4.5:1.'),
                          ],
                        );
                      })(),
                      Align(
                        alignment: Alignment.centerLeft,
                        child: TextButton.icon(
                          onPressed: () => restyle(
                            style.copyWith(
                              overlay: HomeStyle.personalDefaultOverlay,
                              blur: 0.0,
                              cardOpacity: HomeStyle.personalDefaultCardAlpha,
                              zoom: 1.0,
                              alignX: 0,
                              alignY: 0,
                              wallpaperFit: HomeStyle.fitCover,
                            ),
                          ),
                          icon: const Icon(Icons.restart_alt_rounded, size: 18),
                          label: const Text('Khôi phục đề xuất (10% phủ · 0 mờ · 85% thẻ)'),
                        ),
                      ),
                    ],
                  ],
                  if (!style.isClassic) ...[
                    label('Phạm vi nền'),
                    chips(
                      const [(HomeStyle.scopeApp, 'Toàn ứng dụng'), (HomeStyle.scopeHome, 'Chỉ trang chủ'), (HomeStyle.scopeHero, 'Vùng chào hỏi')],
                      style.scope,
                      (v) => restyle(style.copyWith(scope: v)),
                    ),
                    note(switch (style.scope) {
                      HomeStyle.scopeApp => 'Nền phủ mọi màn; bảng màu, thanh điều hướng và thẻ đồng bộ toàn ứng dụng.',
                      HomeStyle.scopeHome => 'Nền chỉ ở trang chủ; các màn khác dùng bảng màu của phong cách trên nền đặc.',
                      _ => 'Nền chỉ ở đầu trang chủ, phía dưới là nền đặc — dễ đọc nhất.',
                    }),
                    label('Kiểu thẻ'),
                    chips(
                      const [(HomeStyle.cardSolid, 'Đặc'), (HomeStyle.cardSoft, 'Mềm'), (HomeStyle.cardGlass, 'Kính nhẹ')],
                      style.cardStyle,
                      (v) => restyle(style.copyWith(cardStyle: v)),
                    ),
                    if (hasAccent)
                      SwitchListTile(
                        contentPadding: const EdgeInsets.symmetric(horizontal: 4),
                        title: const Text('Dùng màu nhấn của phong cách'),
                        subtitle: const Text('Tắt để giữ Màu chủ đạo bạn đã chọn'),
                        value: style.styleAccent,
                        onChanged: (v) => restyle(style.copyWith(styleAccent: v)),
                      ),
                  ],
                  SwitchListTile(
                    contentPadding: const EdgeInsets.symmetric(horizontal: 4),
                    title: const Text('Lời chào theo buổi'),
                    subtitle: const Text('Chào buổi sáng / trưa / chiều / tối'),
                    value: style.greeting,
                    onChanged: (v) => restyle(style.copyWith(greeting: v)),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 8),
            Align(
              alignment: Alignment.centerLeft,
              child: TextButton.icon(
                onPressed: style == HomeStyle.defaults ? null : () => restyle(HomeStyle.defaults),
                icon: const Icon(Icons.format_color_reset_outlined),
                label: const Text('Khôi phục phong cách mặc định'),
              ),
            ),
            note('Chỉ khôi phục phong cách; bố cục trang chủ, chế độ Sáng/Tối và Màu chủ đạo giữ nguyên.'),
          ],
        ),
        bottomNavigationBar: SafeArea(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(16, 8, 16, 12),
            child: Row(
              children: [
                OutlinedButton(onPressed: saving ? null : () => Navigator.of(context).maybePop(), child: const Text('Huỷ')),
                const SizedBox(width: 10),
                Expanded(
                  child: FilledButton(onPressed: saved || saving || picking || !dirty ? null : apply, child: const Text('Áp dụng')),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
