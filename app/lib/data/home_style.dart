import 'dart:convert';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:flutter/painting.dart';
import 'package:hive_ce/hive.dart';
import 'package:image/image.dart' as img;
import 'package:uuid/uuid.dart';

import 'file_store.dart';

/// Phong cách giao diện (chỉ thẩm mỹ: bảng màu toàn app, nền, kiểu thẻ, lời chào) — KHÁC cấu hình bố cục [HomeLayout]
/// (đồng bộ qua CaiDat). Tên giữ "HomeStyle" để tương thích dữ liệu đã lưu; từ v2 áp dụng cho toàn ứng dụng.
/// Lưu trên máy theo từng tài khoản / khách, không đồng bộ, không đưa đường dẫn ảnh vào AppSettings.
@immutable
class HomeStyle {
  const HomeStyle({
    this.preset = classic,
    this.scope = scopeApp,
    this.cardStyle = cardSolid,
    this.overlay = 0.35,
    this.blur = 0.0,
    this.cardOpacity,
    this.wallpaperFit = fitCover,
    this.zoom = 1.0,
    this.wallpaperId,
    this.wallpaperW,
    this.wallpaperH,
    this.toneLo,
    this.toneHi,
    this.alignX = 0,
    this.alignY = 0,
    this.greeting = false,
    this.styleAccent = true,
    this.extra = const {},
  });

  /// v1: chỉ trang chủ (scope full/hero). v2: phạm vi app/home/hero + màu nhấn theo phong cách.
  static const version = 2;
  static const classic = 'classic', minimal = 'minimal', aurora = 'aurora', nature = 'nature', midnight = 'midnight', sunset = 'sunset', personal = 'personal';
  static const presets = [classic, minimal, aurora, nature, midnight, sunset, personal];
  /// Phạm vi NỀN TRANG TRÍ (hình preset / ảnh). Bảng màu, thẻ, thanh điều hướng luôn áp dụng toàn app.
  ///  - app: mọi trang; home: cả trang chủ; hero: vùng chào hỏi trên trang chủ.
  static const scopeApp = 'app', scopeHome = 'home', scopeHero = 'hero';
  static const scopes = [scopeApp, scopeHome, scopeHero];
  static const cardSolid = 'solid', cardSoft = 'soft', cardGlass = 'glass';
  static const fitCover = 'cover', fitContain = 'contain';
  static const maxOverlay = 0.8;
  static const maxBlur = 20.0;
  static const maxZoom = 2.5;
  static const personalDefaultOverlay = 0.10;
  static const personalDefaultCardAlpha = 0.85;

  /// Mặc định = Classic: người dùng cũ và mới thấy trang chủ y như trước.
  static const defaults = HomeStyle();

  final String preset;
  final String scope;
  final String cardStyle;

  /// Độ phủ (scrim) người dùng chọn cho ảnh cá nhân, 0–0.8.
  final double overlay;

  /// Độ mờ ảnh nền cá nhân (0–20). Mặc định 0 (rõ nét).
  final double blur;

  /// Độ đục thẻ tuỳ chỉnh (0.4–1.0). Null = theo kiểu thẻ.
  final double? cardOpacity;

  /// Chế độ hiển thị ảnh nền: 'cover' (lấp đầy) hoặc 'contain' (toàn ảnh).
  final String wallpaperFit;

  /// Mức thu phóng ảnh nền (1.0–2.5).
  final double zoom;

  /// Id ảnh nền trong kho ảnh nền riêng của tài khoản (không phải đường dẫn).
  final String? wallpaperId;
  final int? wallpaperW, wallpaperH;

  /// Độ sáng (xám sRGB 0–1) của vùng tối nhất / sáng nhất trong ảnh (phân vị 2% / 98%) — để tính scrim tối thiểu.
  final double? toneLo, toneHi;

  /// Vùng ảnh hiển thị (-1…1), không cắt ảnh gốc.
  final double alignX, alignY;

  /// Lời chào theo buổi (sáng/trưa/chiều/tối) — chỉ trang chủ.
  final bool greeting;

  /// Dùng màu nhấn riêng của phong cách (Aurora tím xanh, Nature xanh lá, Midnight vàng champagne, Sunset hồng cam).
  /// Tắt → dùng màu chủ đạo người dùng chọn trong Cài đặt. Không bao giờ sửa primaryColor đã đồng bộ.
  final bool styleAccent;

  /// Khoá lạ (bản mới hơn ghi) — giữ nguyên khi lưu lại.
  final Map<String, dynamic> extra;

  bool get isClassic => preset == classic;
  bool get isPersonal => preset == personal;

  /// Ảnh nhiều chi tiết (tương phản trong ảnh lớn) → nên chỉ dùng cho vùng chào hỏi.
  bool get busyWallpaper => toneLo != null && toneHi != null && toneHi! - toneLo! > 0.62;

  static const _known = {
    'version',
    'preset',
    'scope',
    'cardStyle',
    'overlay',
    'blur',
    'cardOpacity',
    'wallpaperFit',
    'zoom',
    'wallpaperLocalId',
    'wallpaperW',
    'wallpaperH',
    'toneLo',
    'toneHi',
    'alignX',
    'alignY',
    'greeting',
    'styleAccent',
  };

  /// Đọc an toàn: JSON hỏng, preset lạ, ảnh cá nhân thiếu id → Classic. Không bao giờ ném lỗi.
  factory HomeStyle.fromJson(Object? raw) {
    try {
      if (raw is String) raw = jsonDecode(raw);
      if (raw is! Map) return defaults;
      double num01(Object? v, double fallback, [double max = 1]) => v is num && v.isFinite ? v.toDouble().clamp(0.0, max) : fallback;
      double align(Object? v) => v is num && v.isFinite ? v.toDouble().clamp(-1.0, 1.0) : 0;
      int? size(Object? v) => v is num && v > 0 && v < 100000 ? v.toInt() : null;
      var preset = raw['preset'] is String && presets.contains(raw['preset']) ? raw['preset'] as String : classic;
      final wid = raw['wallpaperLocalId'] is String && (raw['wallpaperLocalId'] as String).isNotEmpty ? raw['wallpaperLocalId'] as String : null;
      if (preset == personal && wid == null) preset = classic;
      // Migration v1 → v2 (idempotent): "hero" giữ nguyên; "full" của preset = toàn app (đúng ý nghĩa mới),
      // "full" của ẢNH cá nhân = chỉ trang chủ (tôn trọng phạm vi cũ, người dùng tự chọn mở rộng).
      final v = raw['version'] is num ? (raw['version'] as num).toInt() : 1;
      final rawScope = raw['scope'];
      final String scope;
      if (rawScope == scopeHero) {
        scope = scopeHero;
      } else if (v >= 2 && scopes.contains(rawScope)) {
        scope = rawScope as String;
      } else {
        scope = preset == personal ? scopeHome : scopeApp;
      }
      return HomeStyle(
        preset: preset,
        scope: scope,
        cardStyle: const [cardSoft, cardGlass].contains(raw['cardStyle']) ? raw['cardStyle'] as String : cardSolid,
        overlay: num01(raw['overlay'], 0.35, maxOverlay),
        blur: num01(raw['blur'], 0.0, maxBlur),
        cardOpacity: raw['cardOpacity'] is num ? num01(raw['cardOpacity'], personalDefaultCardAlpha).clamp(0.4, 1.0) : null,
        wallpaperFit: raw['wallpaperFit'] == fitContain ? fitContain : fitCover,
        zoom: raw['zoom'] is num && (raw['zoom'] as num).isFinite ? (raw['zoom'] as num).toDouble().clamp(1.0, maxZoom) : 1.0,
        wallpaperId: wid,
        wallpaperW: size(raw['wallpaperW']),
        wallpaperH: size(raw['wallpaperH']),
        toneLo: raw['toneLo'] is num ? num01(raw['toneLo'], 0) : null,
        toneHi: raw['toneHi'] is num ? num01(raw['toneHi'], 1) : null,
        alignX: align(raw['alignX']),
        alignY: align(raw['alignY']),
        greeting: raw['greeting'] == true,
        styleAccent: raw['styleAccent'] != false,
        extra: {
          for (final e in raw.entries)
            if (e.key is String && !_known.contains(e.key)) e.key as String: e.value,
        },
      );
    } catch (_) {
      return defaults;
    }
  }

  Map<String, dynamic> toJson() => {
    ...extra,
    'version': version,
    'preset': preset,
    'scope': scope,
    'cardStyle': cardStyle,
    'overlay': double.parse(overlay.toStringAsFixed(2)),
    'blur': double.parse(blur.toStringAsFixed(1)),
    if (cardOpacity != null) 'cardOpacity': double.parse(cardOpacity!.toStringAsFixed(2)),
    'wallpaperFit': wallpaperFit,
    'zoom': double.parse(zoom.toStringAsFixed(2)),
    'wallpaperLocalId': wallpaperId,
    'wallpaperW': wallpaperW,
    'wallpaperH': wallpaperH,
    'toneLo': toneLo,
    'toneHi': toneHi,
    'alignX': double.parse(alignX.toStringAsFixed(3)),
    'alignY': double.parse(alignY.toStringAsFixed(3)),
    'greeting': greeting,
    'styleAccent': styleAccent,
  };

  HomeStyle copyWith({
    String? preset,
    String? scope,
    String? cardStyle,
    double? overlay,
    double? blur,
    double? cardOpacity,
    bool clearCardOpacity = false,
    String? wallpaperFit,
    double? zoom,
    double? alignX,
    double? alignY,
    bool? greeting,
    bool? styleAccent,
  }) => HomeStyle(
    preset: preset ?? this.preset,
    scope: scope ?? this.scope,
    cardStyle: cardStyle ?? this.cardStyle,
    overlay: overlay ?? this.overlay,
    blur: blur ?? this.blur,
    cardOpacity: clearCardOpacity ? null : (cardOpacity ?? this.cardOpacity),
    wallpaperFit: wallpaperFit ?? this.wallpaperFit,
    zoom: zoom ?? this.zoom,
    wallpaperId: wallpaperId,
    wallpaperW: wallpaperW,
    wallpaperH: wallpaperH,
    toneLo: toneLo,
    toneHi: toneHi,
    alignX: alignX ?? this.alignX,
    alignY: alignY ?? this.alignY,
    greeting: greeting ?? this.greeting,
    styleAccent: styleAccent ?? this.styleAccent,
    extra: extra,
  );

  /// Gắn ảnh mới (đã xử lý) và chuyển sang preset Cá nhân.
  /// Ảnh cá nhân mới bắt đầu với overlay 10%, blur 0, độ đục thẻ 85% để ảnh luôn rõ nét.
  HomeStyle withWallpaper(String id, ProcessedWallpaper p) => HomeStyle(
    preset: personal,
    // Ảnh mới không tự phủ toàn app: mặc định chỉ trang chủ (ảnh rối → vùng chào hỏi)
    scope: p.busy ? scopeHero : (isPersonal && scope == scopeApp ? scopeApp : scopeHome),
    cardStyle: cardStyle,
    overlay: isPersonal ? overlay : personalDefaultOverlay,
    blur: isPersonal ? blur : 0.0,
    cardOpacity: isPersonal ? (cardOpacity ?? personalDefaultCardAlpha) : personalDefaultCardAlpha,
    wallpaperFit: isPersonal ? wallpaperFit : fitCover,
    zoom: 1.0,
    wallpaperId: id,
    wallpaperW: p.width,
    wallpaperH: p.height,
    toneLo: p.lo,
    toneHi: p.hi,
    greeting: greeting,
    styleAccent: styleAccent,
    extra: extra,
  );

  /// Bỏ ảnh: về Classic (giữ lời chào / kiểu thẻ).
  HomeStyle withoutWallpaper() => HomeStyle(
    preset: isPersonal ? classic : preset,
    scope: isPersonal ? scopeApp : scope,
    cardStyle: cardStyle,
    overlay: overlay,
    blur: blur,
    cardOpacity: cardOpacity,
    wallpaperFit: wallpaperFit,
    zoom: zoom,
    greeting: greeting,
    styleAccent: styleAccent,
    extra: extra,
  );

  /// Có lớp nền trang trí không (preset có hình / ảnh đã chọn).
  bool get decorated => !isClassic && (!isPersonal || wallpaperId != null);

  /// Nền trang trí phủ mọi trang (không chỉ trang chủ).
  bool get decoratesApp => decorated && scope == scopeApp;

  @override
  bool operator ==(Object other) => other is HomeStyle && jsonEncode(other.toJson()) == jsonEncode(toJson());
  @override
  int get hashCode => jsonEncode(toJson()).hashCode;
}

/// Lời chào theo buổi. Khách (không tên) chỉ hiện lời chào.
String greetingText(DateTime now, String? name) {
  final h = now.hour;
  final part = h >= 5 && h < 11
      ? 'Chào buổi sáng'
      : h >= 11 && h < 13
      ? 'Chào buổi trưa'
      : h >= 13 && h < 18
      ? 'Chào buổi chiều'
      : 'Chào buổi tối';
  final n = name?.trim();
  return n == null || n.isEmpty ? '$part 👋' : '$part, $n 👋';
}

// ---------------------------------------------------------------- Tương phản (WCAG)

double contrastRatio(Color a, Color b) {
  final la = a.computeLuminance(), lb = b.computeLuminance();
  return (math.max(la, lb) + 0.05) / (math.min(la, lb) + 0.05);
}

/// Màu xám có cùng độ sáng sRGB [v] (0–1).
Color grayOf(double v) {
  final c = (v.clamp(0.0, 1.0) * 255).round();
  return Color.fromARGB(255, c, c, c);
}

/// Scrim & độ đặc thẻ thực tế sau khi tự tăng để chữ đọc được.
@immutable
class HomeTone {
  const HomeTone(this.scrim, this.cardAlpha);
  final double scrim;
  final double cardAlpha;
  @override
  bool operator ==(Object other) => other is HomeTone && other.scrim == scrim && other.cardAlpha == cardAlpha;
  @override
  int get hashCode => Object.hash(scrim, cardAlpha);
}

/// Tìm scrim nhỏ nhất (≥ [userScrim]) sao cho MỌI màu nền có thể xuất hiện ([samples]) sau khi phủ [scrimColor]
/// đủ tương phản với chữ / icon nằm thẳng trên nền ([onBackground]: màu + mức cần, vd chữ 4.5, icon 3); rồi độ đặc thẻ
/// nhỏ nhất (≥ [cardAlpha]) để mọi thứ trong thẻ ([onCard]) cũng đạt. Mức đòi hỏi của mỗi màu không vượt quá mức nó đạt
/// được trên nền trơn của theme (không đòi hơn Classic) → không phủ kín vô ích.
HomeTone computeTone({
  required List<Color> samples,
  required Color scrimColor,
  required List<(Color, double)> onBackground,
  required Color cardColor,
  required List<(Color, double)> onCard,
  double userScrim = 0,
  double cardAlpha = 1,
}) {
  final card = cardColor.withValues(alpha: 1);
  final bgNeeds = [for (final (c, t) in onBackground) (c, math.min(t, contrastRatio(c, scrimColor)))];
  final cardNeeds = [for (final (c, t) in onCard) (c, math.min(t, contrastRatio(c, card)))];
  bool ok(Iterable<Color> bgs, List<(Color, double)> needs) => bgs.every((bg) => needs.every((n) => contrastRatio(bg, n.$1) >= n.$2 - 0.005));
  Iterable<Color> scrimmed(double s) => samples.map((c) => Color.lerp(c, scrimColor, s)!);
  var s = userScrim.clamp(0.0, 0.95);
  while (s < 0.95 && !ok(scrimmed(s), bgNeeds)) {
    s = math.min(0.95, s + 0.01);
  }
  var a = cardAlpha.clamp(0.0, 1.0);
  final behind = scrimmed(s).toList();
  while (a < 1 && !ok(behind.map((c) => Color.lerp(c, card, a)!), cardNeeds)) {
    a = math.min(1.0, a + 0.02);
  }
  return HomeTone(double.parse(s.toStringAsFixed(2)), double.parse(a.toStringAsFixed(2)));
}

// ---------------------------------------------------------------- Xử lý ảnh nền

class ProcessedWallpaper {
  const ProcessedWallpaper(this.bytes, this.width, this.height, this.lo, this.hi);
  final Uint8List bytes;
  final int width, height;
  final double lo, hi;
  bool get busy => hi - lo > 0.62;
}

/// Tạo BẢN NỀN riêng từ ảnh gốc (không sửa ảnh gốc): xoay đúng theo EXIF, thu về ≤ [maxSide] px cạnh dài,
/// JPEG ≤ [maxBytes] (giảm chất lượng rồi kích thước nếu cần), bỏ toàn bộ metadata (EXIF/GPS/chú thích).
/// Chạy được trong isolate (compute). Ảnh không đọc được → null.
ProcessedWallpaper? processWallpaper(Uint8List raw, {int maxSide = 2560, int maxBytes = 4 * 1024 * 1024}) {
  img.Image? decoded;
  try {
    decoded = img.decodeImage(raw);
  } catch (_) {
    return null;
  }
  if (decoded == null || decoded.width < 8 || decoded.height < 8) return null;
  var im = img.bakeOrientation(decoded);
  img.Image fit(img.Image src, int side) {
    if (math.max(src.width, src.height) <= side) return src;
    return src.width >= src.height
        ? img.copyResize(src, width: side, interpolation: img.Interpolation.cubic)
        : img.copyResize(src, height: side, interpolation: img.Interpolation.cubic);
  }

  im = fit(im, maxSide);
  void strip(img.Image x) {
    x.exif = img.ExifData();
    x.textData = null;
    x.iccProfile = null;
  }

  strip(im);
  var quality = 90;
  var out = img.encodeJpg(im, quality: quality);
  while (out.length > maxBytes && quality > 68) {
    quality -= 6;
    out = img.encodeJpg(im, quality: quality);
  }
  var side = math.max(im.width, im.height);
  while (out.length > maxBytes && side > 1280) {
    side = (side * 0.85).round();
    im = fit(im, side);
    strip(im);
    out = img.encodeJpg(im, quality: quality);
  }
  // Độ sáng: thu nhỏ còn ~64px, đổi mỗi điểm sang độ sáng tương đối rồi về mức xám sRGB tương đương.
  final small = fit(im, 64);
  final values = <double>[];
  double lin(num c) {
    final v = c / 255;
    return v <= 0.04045 ? v / 12.92 : math.pow((v + 0.055) / 1.055, 2.4).toDouble();
  }

  double srgb(double l) => l <= 0.0031308 ? l * 12.92 : 1.055 * math.pow(l, 1 / 2.4) - 0.055;
  for (final p in small) {
    values.add(srgb(0.2126 * lin(p.r) + 0.7152 * lin(p.g) + 0.0722 * lin(p.b)).clamp(0.0, 1.0));
  }
  values.sort();
  double pct(double q) => values[((values.length - 1) * q).round()];
  return ProcessedWallpaper(out, im.width, im.height, double.parse(pct(0.02).toStringAsFixed(3)), double.parse(pct(0.98).toStringAsFixed(3)));
}

// ---------------------------------------------------------------- Lưu trên máy

/// Kho phong cách trang chủ trên máy: Hive box riêng (không bị đồng bộ, không nằm trong AppSettings)
/// + kho ảnh nền riêng cho từng tài khoản (thư mục `lht_money/wallpapers/<tài khoản>`; web: hộp IndexedDB riêng).
/// Không đụng tới kho ảnh giao dịch/hóa đơn.
class HomeStyleRepo {
  HomeStyleRepo._(this._box, this._openFiles);

  static HomeStyleRepo? instance;

  final Box<String> _box;
  final Future<FileStore> Function(String owner) _openFiles;
  final Map<String, Future<FileStore>> _files = {};

  static Future<HomeStyleRepo> open({String? filesRoot}) async {
    final box = await Hive.openBox<String>('home_style');
    return HomeStyleRepo._(box, (owner) => FileStore.open(dir: filesRoot == null ? null : '$filesRoot/$owner', name: 'wallpapers/$owner'));
  }

  static const guest = 'guest';
  static String ownerOf(String? userId) => userId == null || userId.isEmpty ? guest : userId.replaceAll(RegExp(r'[^A-Za-z0-9_-]'), '_');

  Future<FileStore> _store(String owner) => _files.putIfAbsent(owner, () => _openFiles(owner));

  HomeStyle load(String owner) => HomeStyle.fromJson(_box.get('style:$owner'));

  Set<String> _known(String owner) {
    try {
      return (jsonDecode(_box.get('files:$owner') ?? '[]') as List).whereType<String>().toSet();
    } catch (_) {
      return {};
    }
  }

  Future<void> _setKnown(String owner, Set<String> ids) => ids.isEmpty ? _box.delete('files:$owner') : _box.put('files:$owner', jsonEncode(ids.toList()));

  /// Lưu phong cách. Ảnh nền phải đã ghi xong (chỉ đổi tham chiếu khi file đã tồn tại) — ảnh thiếu → lưu Classic.
  Future<HomeStyle> save(String owner, HomeStyle style) async {
    var s = style;
    if (s.wallpaperId != null && await readWallpaper(owner, s.wallpaperId!) == null) s = s.withoutWallpaper();
    await _box.put('style:$owner', jsonEncode(s.toJson()));
    await cleanup(owner);
    return s;
  }

  /// Ghi ảnh nền mới (đăng ký id TRƯỚC khi ghi → app tắt giữa chừng thì lần dọn sau vẫn xoá được). Trả về id.
  Future<String> addWallpaper(String owner, Uint8List bytes) async {
    final id = const Uuid().v4();
    await _setKnown(owner, {..._known(owner), id});
    await (await _store(owner)).write(id, bytes); // ghi file tạm rồi đổi tên (atomic)
    return id;
  }

  Future<Uint8List?> readWallpaper(String owner, String id) async {
    try {
      return await (await _store(owner)).read(id);
    } catch (_) {
      return null;
    }
  }

  /// Xoá mọi ảnh nền của tài khoản không còn được phong cách đã lưu tham chiếu (bản xem trước đã huỷ, ảnh cũ đã đổi).
  Future<void> cleanup(String owner) async {
    final keep = load(owner).wallpaperId;
    final known = _known(owner);
    final drop = known.where((id) => id != keep).toList();
    if (drop.isEmpty) return;
    final files = await _store(owner);
    for (final id in drop) {
      try {
        await files.delete(id);
      } catch (_) {}
    }
    await _setKnown(owner, {...known}..removeAll(drop));
  }

  /// Xoá sạch phong cách + ảnh nền của tài khoản (xoá tài khoản).
  Future<void> purge(String owner) async {
    try {
      await (await _store(owner)).clear();
    } catch (_) {}
    await _box.delete('style:$owner');
    await _box.delete('files:$owner');
  }
}
