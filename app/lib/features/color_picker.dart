// Bộ chọn màu nâng cao (PC04–PC07, PC14): xem trước, bảng nhanh + pastel, ô SV 2D, thanh Hue, HEX / RGB / HSV đồng bộ hai chiều,
// sao chép / dán (chỉ khi bấm), màu gần đây (12) + yêu thích (24) theo tài khoản, Áp dụng / Huỷ. Chỉ dựng khi mở → không tốn khi không dùng.
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../core/theme.dart';
import '../core/ui.dart';
import '../data/banner_style.dart';
import '../data/local_store.dart';
import '../providers.dart';

/// Màu gần đây / yêu thích — lưu trên máy (meta) theo chủ sở hữu, không tải lên.
class ColorMemory {
  ColorMemory(this.store, String owner) : _owner = owner.isEmpty ? 'guest' : owner;
  final LocalStore store;
  final String _owner;
  static const maxRecent = 12, maxFavorites = 24;

  List<String> _read(String k) {
    try {
      final v = jsonDecode(store.meta('color.$k.$_owner') ?? '[]');
      return v is List ? v.whereType<String>().map(normalizeHex).whereType<String>().toList() : [];
    } catch (_) {
      return [];
    }
  }

  void _write(String k, List<String> v) => store.setMeta('color.$k.$_owner', jsonEncode(v));

  List<String> get recent => _read('recent');
  List<String> get favorites => _read('fav');

  void pushRecent(String hex) {
    final h = normalizeHex(hex);
    if (h == null) return;
    _write('recent', [h, ...recent.where((e) => e != h)].take(maxRecent).toList());
  }

  /// Trả về true nếu sau khi bấm màu đang là yêu thích. Đầy 24 → bỏ màu cũ nhất.
  bool toggleFavorite(String hex) {
    final h = normalizeHex(hex);
    if (h == null) return false;
    final f = favorites;
    if (f.remove(h)) {
      _write('fav', f);
      return false;
    }
    _write('fav', [h, ...f].take(maxFavorites).toList());
    return true;
  }
}

/// Mở bộ chọn màu; trả màu đã chọn khi bấm "Áp dụng", null khi huỷ / vuốt đóng (không ghi gì).
Future<Color?> showAdvancedColorPicker(BuildContext context, {required Color initial, String title = 'Chọn màu'}) => showModalBottomSheet<Color>(
  context: context,
  isScrollControlled: true,
  showDragHandle: true,
  useSafeArea: true,
  builder: (_) => AdvancedColorPicker(initial: initial, title: title),
);

class AdvancedColorPicker extends ConsumerStatefulWidget {
  const AdvancedColorPicker({super.key, required this.initial, this.title = 'Chọn màu'});
  final Color initial;
  final String title;

  @override
  ConsumerState<AdvancedColorPicker> createState() => _AdvancedColorPickerState();
}

class _AdvancedColorPickerState extends ConsumerState<AdvancedColorPicker> {
  late HSVColor hsv = HSVColor.fromColor(widget.initial.withValues(alpha: 1));
  late final memory = ColorMemory(ref.read(storeProvider), ref.read(sessionProvider).userId ?? '');
  late List<String> recent = memory.recent;
  late List<String> favorites = memory.favorites;

  final hexC = TextEditingController();
  final rgbC = [TextEditingController(), TextEditingController(), TextEditingController()];
  final hsvC = [TextEditingController(), TextEditingController(), TextEditingController()];
  String? hexError, rgbError, hsvError;

  Color get color => hsv.toColor();
  String get hex => colorHex(color);

  @override
  void initState() {
    super.initState();
    _syncFields();
  }

  @override
  void dispose() {
    for (final c in [hexC, ...rgbC, ...hsvC]) {
      c.dispose();
    }
    super.dispose();
  }

  /// Đổ lại ô nhập từ màu hiện tại, bỏ qua nhóm đang gõ (không giật con trỏ).
  void _syncFields({String? except}) {
    if (except != 'hex') hexC.text = hex;
    if (except != 'rgb') {
      final (r, g, b) = rgbOf(color);
      for (final (i, v) in [r, g, b].indexed) {
        rgbC[i].text = '$v';
      }
    }
    if (except != 'hsv') {
      hsvC[0].text = '${hsv.hue.round()}';
      hsvC[1].text = '${(hsv.saturation * 100).round()}';
      hsvC[2].text = '${(hsv.value * 100).round()}';
    }
  }

  void _set(HSVColor v, {String? from}) {
    setState(() {
      hsv = v;
      if (from != 'hex') hexError = null;
      if (from != 'rgb') rgbError = null;
      if (from != 'hsv') hsvError = null;
    });
    _syncFields(except: from);
  }

  void _setColor(Color c, {String? from}) {
    // Giữ sắc độ khi màu xám (s = 0) để thanh Hue không nhảy về đỏ.
    final n = HSVColor.fromColor(c);
    _set(n.saturation == 0 || n.value == 0 ? n.withHue(hsv.hue) : n, from: from);
  }

  void _onHex(String s) {
    final c = parseHex(s);
    if (c == null) {
      setState(() => hexError = 'HEX gồm 3 hoặc 6 ký tự 0–9, A–F');
      return;
    }
    _setColor(c, from: 'hex');
  }

  void _onRgb(String _) {
    final v = rgbC.map((c) => int.tryParse(c.text.trim())).toList();
    if (v.any((e) => e == null || e < 0 || e > 255)) {
      setState(() => rgbError = 'R, G, B là số nguyên 0–255');
      return;
    }
    _setColor(colorFromRgb(v[0]!, v[1]!, v[2]!), from: 'rgb');
  }

  void _onHsv(String _) {
    final v = hsvC.map((c) => double.tryParse(c.text.trim().replaceAll(',', '.'))).toList();
    if (v[0] == null || v[0]! < 0 || v[0]! > 360 || v.skip(1).any((e) => e == null || e < 0 || e > 100)) {
      setState(() => hsvError = 'H 0–360, S và V 0–100');
      return;
    }
    _set(HSVColor.fromAHSV(1, v[0]! % 360, v[1]! / 100, v[2]! / 100), from: 'hsv');
  }

  Future<void> _copy() async {
    await Clipboard.setData(ClipboardData(text: hex));
    if (mounted) showToast(context, 'Đã sao chép $hex');
  }

  /// Chỉ đọc bộ nhớ tạm khi người dùng bấm "Dán".
  Future<void> _paste() async {
    final data = await Clipboard.getData(Clipboard.kTextPlain);
    final c = parseHex(data?.text);
    if (!mounted) return;
    if (c == null) {
      showToast(context, 'Bộ nhớ tạm không chứa mã màu HEX hợp lệ', error: true);
      return;
    }
    _setColor(c);
  }

  void _apply() {
    memory.pushRecent(hex);
    Navigator.of(context).pop(color);
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final fg = pickForeground([color]);
    final fav = favorites.contains(hex);
    Widget swatch(Color c, {String? label}) {
      final selected = colorHex(c) == hex;
      return Semantics(
        button: true,
        selected: selected,
        label: label ?? 'Màu ${colorHex(c)}',
        child: Pressable(
          onTap: () => _setColor(c),
          child: AnimatedContainer(
            duration: const Duration(milliseconds: 200),
            curve: Curves.easeOutCubic,
            width: 34,
            height: 34,
            decoration: BoxDecoration(
              color: c,
              shape: BoxShape.circle,
              border: Border.all(color: selected ? scheme.onSurface : scheme.outlineVariant.withValues(alpha: 0.6), width: selected ? 2.5 : 1),
            ),
            child: selected ? Icon(Icons.check_rounded, size: 18, color: pickForeground([c]).fg) : null,
          ),
        ),
      );
    }

    Widget group(String title, List<Color> colors) => Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Padding(
          padding: const EdgeInsets.only(top: 14, bottom: 8),
          child: Text(
            title,
            style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700, color: scheme.onSurfaceVariant),
          ),
        ),
        Wrap(spacing: 10, runSpacing: 10, children: [for (final c in colors) swatch(c)]),
      ],
    );

    Widget field(TextEditingController c, String label, ValueChanged<String> on, {int? max}) => Expanded(
      child: TextField(
        controller: c,
        onChanged: on,
        keyboardType: TextInputType.number,
        inputFormatters: [FilteringTextInputFormatter.allow(RegExp(r'[0-9.,]')), LengthLimitingTextInputFormatter(max ?? 5)],
        decoration: InputDecoration(labelText: label, isDense: true),
      ),
    );

    return FormSheetBody(
      action: Row(
        children: [
          Expanded(
            child: OutlinedButton(
              style: OutlinedButton.styleFrom(
                minimumSize: const Size.fromHeight(FormTokens.ctaHeight),
                shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(FormTokens.radius)),
              ),
              onPressed: () => Navigator.of(context).pop(),
              child: const Text('Huỷ'),
            ),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: FormSaveButton(label: 'Áp dụng', onPressed: _apply),
          ),
        ],
      ),
      children: [
        Text(widget.title, style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w800)),
        const SizedBox(height: 12),
        // Xem trước: màu cũ | màu mới + mẫu chữ và tỉ lệ tương phản
        ClipRRect(
          borderRadius: BorderRadius.circular(AppRadius.md),
          child: SizedBox(
            height: 64,
            child: Row(
              children: [
                Container(
                  width: 56,
                  color: widget.initial,
                  alignment: Alignment.center,
                  child: Text('Cũ', style: TextStyle(color: pickForeground([widget.initial]).fg, fontSize: 12)),
                ),
                Expanded(
                  child: AnimatedContainer(
                    duration: const Duration(milliseconds: 120),
                    color: color,
                    padding: const EdgeInsets.symmetric(horizontal: 14),
                    child: Row(
                      children: [
                        Text(
                          'Aa',
                          style: TextStyle(color: fg.fg, fontSize: 22, fontWeight: FontWeight.w800),
                        ),
                        const SizedBox(width: 10),
                        Expanded(
                          child: Text(
                            '$hex · tương phản ${fg.ratio.toStringAsFixed(1)}:1${fg.ratio < 4.5 ? ' (thấp)' : ''}',
                            style: TextStyle(color: fg.muted, fontSize: 12),
                          ),
                        ),
                        IconButton(
                          tooltip: fav ? 'Bỏ yêu thích' : 'Thêm vào yêu thích',
                          onPressed: () => setState(() {
                            memory.toggleFavorite(hex);
                            favorites = memory.favorites;
                          }),
                          icon: Icon(fav ? Icons.star_rounded : Icons.star_outline_rounded, color: fg.fg),
                        ),
                      ],
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
        const SizedBox(height: 14),
        SvSquare(hsv: hsv, onChanged: (v) => _set(v)),
        const SizedBox(height: 12),
        HueBar(hue: hsv.hue, onChanged: (h) => _set(hsv.withHue(h))),
        const SizedBox(height: 14),
        Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Expanded(
              child: TextField(
                key: const ValueKey('hex'),
                controller: hexC,
                onChanged: _onHex,
                textCapitalization: TextCapitalization.characters,
                inputFormatters: [FilteringTextInputFormatter.allow(RegExp(r'[#0-9a-fA-F]')), LengthLimitingTextInputFormatter(7)],
                decoration: InputDecoration(labelText: 'HEX', isDense: true, errorText: hexError),
              ),
            ),
            IconButton(tooltip: 'Sao chép mã màu', onPressed: _copy, icon: const Icon(Icons.copy_rounded)),
            IconButton(tooltip: 'Dán mã màu', onPressed: _paste, icon: const Icon(Icons.content_paste_rounded)),
          ],
        ),
        const SizedBox(height: 10),
        Row(
          children: [
            field(rgbC[0], 'R', _onRgb, max: 3),
            const SizedBox(width: 8),
            field(rgbC[1], 'G', _onRgb, max: 3),
            const SizedBox(width: 8),
            field(rgbC[2], 'B', _onRgb, max: 3),
          ],
        ),
        if (rgbError != null)
          Padding(
            padding: const EdgeInsets.only(top: 4),
            child: Text(rgbError!, style: TextStyle(color: scheme.error, fontSize: 12)),
          ),
        const SizedBox(height: 10),
        Row(
          children: [
            field(hsvC[0], 'H°', _onHsv),
            const SizedBox(width: 8),
            field(hsvC[1], 'S %', _onHsv),
            const SizedBox(width: 8),
            field(hsvC[2], 'V %', _onHsv),
          ],
        ),
        if (hsvError != null)
          Padding(
            padding: const EdgeInsets.only(top: 4),
            child: Text(hsvError!, style: TextStyle(color: scheme.error, fontSize: 12)),
          ),
        group('Bảng màu', AppColors.palette),
        if (favorites.isNotEmpty) group('Yêu thích', [for (final h in favorites) parseHex(h)!]),
        if (recent.isNotEmpty) group('Gần đây', [for (final h in recent) parseHex(h)!]),
      ],
    );
  }
}

/// Ô bão hoà (ngang) × độ sáng (dọc) cho sắc độ hiện tại. Chạm / kéo để chọn.
class SvSquare extends StatelessWidget {
  const SvSquare({super.key, required this.hsv, required this.onChanged, this.height = 180});
  final HSVColor hsv;
  final ValueChanged<HSVColor> onChanged;
  final double height;

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, box) {
      final w = box.maxWidth;
      void at(Offset p) => onChanged(hsv.withSaturation((p.dx / w).clamp(0.0, 1.0)).withValue(1 - (p.dy / height).clamp(0.0, 1.0)));
      return Semantics(
        label: 'Ô chọn độ bão hoà và độ sáng',
        value: 'S ${(hsv.saturation * 100).round()}%, V ${(hsv.value * 100).round()}%',
        child: GestureDetector(
          onPanDown: (d) => at(d.localPosition),
          onPanUpdate: (d) => at(d.localPosition),
          child: RepaintBoundary(
            child: CustomPaint(size: Size(w, height), painter: _SvPainter(hsv)),
          ),
        ),
      );
    },
  );
}

class _SvPainter extends CustomPainter {
  _SvPainter(this.hsv);
  final HSVColor hsv;

  @override
  void paint(Canvas canvas, Size size) {
    final r = RRect.fromRectAndRadius(Offset.zero & size, const Radius.circular(14));
    final rect = Offset.zero & size;
    canvas.save();
    canvas.clipRRect(r);
    canvas.drawRect(rect, Paint()..shader = LinearGradient(colors: [Colors.white, HSVColor.fromAHSV(1, hsv.hue, 1, 1).toColor()]).createShader(rect));
    canvas.drawRect(
      rect,
      Paint()
        ..shader = const LinearGradient(begin: Alignment.topCenter, end: Alignment.bottomCenter, colors: [Colors.transparent, Colors.black]).createShader(rect),
    );
    canvas.restore();
    final p = Offset(hsv.saturation * size.width, (1 - hsv.value) * size.height);
    canvas.drawCircle(p, 11, Paint()..color = hsv.toColor());
    canvas.drawCircle(
      p,
      11,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 3
        ..color = Colors.white,
    );
    canvas.drawCircle(
      p,
      12.5,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1
        ..color = Colors.black26,
    );
  }

  @override
  bool shouldRepaint(_SvPainter old) => old.hsv != hsv;
}

/// Thanh sắc độ 0–360°.
class HueBar extends StatelessWidget {
  const HueBar({super.key, required this.hue, required this.onChanged});
  final double hue;
  final ValueChanged<double> onChanged;

  static final _colors = [for (var h = 0; h <= 360; h += 60) HSVColor.fromAHSV(1, h % 360, 1, 1).toColor()];

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, box) {
      final w = box.maxWidth;
      void at(Offset p) => onChanged(((p.dx / w).clamp(0.0, 1.0) * 360) % 360);
      return Semantics(
        label: 'Thanh sắc độ',
        value: '${hue.round()}°',
        child: GestureDetector(
          onPanDown: (d) => at(d.localPosition),
          onPanUpdate: (d) => at(d.localPosition),
          child: SizedBox(
            height: 28,
            child: Stack(
              clipBehavior: Clip.none,
              children: [
                Positioned.fill(
                  top: 4,
                  bottom: 4,
                  child: DecoratedBox(
                    decoration: BoxDecoration(
                      borderRadius: BorderRadius.circular(10),
                      gradient: LinearGradient(colors: _colors),
                    ),
                  ),
                ),
                Positioned(
                  left: (hue / 360 * w - 12).clamp(-4.0, w - 20),
                  top: 0,
                  child: Container(
                    width: 24,
                    height: 28,
                    decoration: BoxDecoration(
                      color: HSVColor.fromAHSV(1, hue, 1, 1).toColor(),
                      borderRadius: BorderRadius.circular(8),
                      border: Border.all(color: Colors.white, width: 3),
                      boxShadow: const [BoxShadow(color: Colors.black26, blurRadius: 3)],
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      );
    },
  );
}

/// Nút "Tuỳ chỉnh" mở bộ chọn nâng cao — đặt cuối các hàng chọn màu.
class CustomColorButton extends StatelessWidget {
  const CustomColorButton({super.key, required this.value, required this.onChanged, this.size = 30, this.selected = false});
  final Color value;
  final ValueChanged<Color> onChanged;
  final double size;

  /// Màu đang chọn không nằm trong bảng → hiện nó trong nút.
  final bool selected;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Semantics(
      button: true,
      label: 'Màu tuỳ chỉnh',
      child: Pressable(
        onTap: () async {
          final c = await showAdvancedColorPicker(context, initial: value);
          if (c != null) onChanged(c);
        },
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 220),
          curve: Curves.easeOutCubic,
          width: selected ? size + 6 : size,
          height: selected ? size + 6 : size,
          decoration: BoxDecoration(
            shape: BoxShape.circle,
            color: selected ? value : null,
            gradient: selected
                ? null
                : const SweepGradient(colors: [Colors.red, Colors.yellow, Colors.green, Colors.cyan, Colors.blue, Colors.purple, Colors.red]),
            border: Border.all(color: selected ? scheme.onSurface : scheme.surface, width: 2),
          ),
          child: Icon(selected ? Icons.check_rounded : Icons.add_rounded, size: 18, color: selected ? pickForeground([value]).fg : Colors.white),
        ),
      ),
    );
  }
}
