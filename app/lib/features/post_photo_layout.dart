import 'dart:math' as math;

/// Một ô ảnh đã tính kích thước cụ thể (không âm, không tràn chiều rộng).
class PostPhotoSlot {
  const PostPhotoSlot({
    required this.index,
    required this.width,
    required this.height,
    this.isLastPreview = false,
  });

  final int index;
  final double width;
  final double height;
  final bool isLastPreview;
}

/// Một dải bố cục trong lưới ảnh bài viết:
/// - [slots]: danh sách ô xếp ngang (1, 2, hoặc 3 ô).
/// - [splitRight]: nếu khác rỗng, dải này là dạng `1 ảnh lớn bên trái ([slots.first]) + 2 ảnh xếp dọc bên phải ([splitRight])`.
class PostPhotoBand {
  const PostPhotoBand({
    required this.slots,
    required this.height,
    this.splitRight = const [],
  });

  final List<PostPhotoSlot> slots;
  final List<PostPhotoSlot> splitRight;
  final double height;

  bool get isSplit => splitRight.isNotEmpty;
}

/// Kết quả tính bố cục thích ứng cho `PostPhotoGallery`.
class PostPhotoLayoutPlan {
  const PostPhotoLayoutPlan({
    required this.bands,
    required this.visibleCount,
    required this.hiddenCount,
  });

  final List<PostPhotoBand> bands;
  final int visibleCount;
  final int hiddenCount;
}

/// Bộ tính bố cục ảnh bài viết thuần:
/// - 1 ảnh: khung theo tỷ lệ thực tế (không crop, không nền đen).
/// - ≥ 2 ảnh: collage lấp bề rộng card, khe đều, ô cố định (xem [collage]).
class PostPhotoLayoutResolver {
  const PostPhotoLayoutResolver._();

  /// Số ảnh xem trước tối đa khi chưa mở rộng (bài ≥ 5 ảnh: 4 ô, ô cuối có nhãn +N).
  static const int defaultPreviewLimit = 4;

  /// Chuẩn hoá tỷ lệ `width / height`: bỏ NaN/0/âm, fallback về `fallback`.
  static double sanitizeRatio(double? r, {double fallback = 4 / 3}) {
    if (r == null || !r.isFinite || r <= 0) return fallback;
    return r.clamp(0.15, 8.0);
  }

  static PostPhotoLayoutPlan resolve({
    required double availableWidth,
    required double viewportHeight,
    required List<double?> ratios,
    double gap = 3.0,
    int previewLimit = defaultPreviewLimit,
    bool expanded = false,
  }) {
    final total = ratios.length;
    if (total == 0 || !availableWidth.isFinite || availableWidth <= 0) {
      return const PostPhotoLayoutPlan(bands: [], visibleCount: 0, hiddenCount: 0);
    }

    final w = availableWidth;
    final vpH = viewportHeight.isFinite && viewportHeight > 0 ? viewportHeight : 800.0;
    final maxSingleH = (vpH * 0.72).clamp(240.0, 560.0);

    // 1 ảnh: khung vừa khít tỷ lệ ảnh (không tạo vệt đen hai bên khi ảnh dọc/dài chạm maxSingleH).
    if (total == 1) {
      final r = sanitizeRatio(ratios[0], fallback: 4 / 3);
      final rawH = w / r;
      final double tileW;
      final double tileH;
      if (rawH <= maxSingleH) {
        tileW = w;
        tileH = rawH.clamp(72.0, maxSingleH);
      } else {
        tileH = maxSingleH;
        tileW = (maxSingleH * r).clamp(math.min(110.0, w), w);
      }
      return PostPhotoLayoutPlan(
        bands: [
          PostPhotoBand(
            slots: [PostPhotoSlot(index: 0, width: tileW, height: tileH)],
            height: tileH,
          ),
        ],
        visibleCount: 1,
        hiddenCount: 0,
      );
    }

    // ≥ 2 ảnh: collage lấp kín bề rộng, khe đều [gap], kích thước ô KHÔNG phụ thuộc tỷ lệ ảnh (biết trước khi ảnh tải xong →
    // placeholder cùng kích thước, card không nhảy chiều cao). Ô xem trước cắt vừa (cover); trình xem vẫn hiện đủ ảnh gốc.
    return collage(availableWidth: w, total: total, gap: gap, expanded: expanded, previewLimit: previewLimit);
  }

  /// Bố cục collage (2 / 3 / 4 / 5+ ảnh):
  /// - 2 ảnh: chia đôi, ô vuông vức nhẹ (cao = 0.9 × rộng ô).
  /// - 3 ảnh: một lớn trái (≈ 62%) + hai nhỏ xếp dọc phải.
  /// - 4 ảnh: lưới 2×2.
  /// - 5+ ảnh: lưới 2×2 xem trước, ô thứ 4 phủ nhãn +N; mở rộng → các ảnh còn lại theo hàng 2 ô (lẻ → ô cuối rộng hết hàng).
  static PostPhotoLayoutPlan collage({required double availableWidth, required int total, double gap = 3.0, bool expanded = false, int previewLimit = defaultPreviewLimit}) {
    final w = availableWidth;
    final half = (w - gap) / 2;
    if (total == 2) {
      final h = (half * 0.9).floorToDouble();
      return PostPhotoLayoutPlan(
        bands: [
          PostPhotoBand(
            slots: [
              PostPhotoSlot(index: 0, width: half, height: h),
              PostPhotoSlot(index: 1, width: half, height: h),
            ],
            height: h,
          ),
        ],
        visibleCount: 2,
        hiddenCount: 0,
      );
    }
    if (total == 3) {
      final big = ((w - gap) * 0.62).floorToDouble();
      final side = w - gap - big;
      final h = (big * 0.95).floorToDouble();
      final top = ((h - gap) / 2).floorToDouble();
      return PostPhotoLayoutPlan(
        bands: [
          PostPhotoBand(
            slots: [PostPhotoSlot(index: 0, width: big, height: h)],
            splitRight: [
              PostPhotoSlot(index: 1, width: side, height: top),
              PostPhotoSlot(index: 2, width: side, height: h - gap - top),
            ],
            height: h,
          ),
        ],
        visibleCount: 3,
        hiddenCount: 0,
      );
    }
    final limit = previewLimit.clamp(4, total);
    final visible = expanded ? total : math.min(total, limit);
    final hidden = total - visible;
    final cellH = (half * 0.8).floorToDouble();
    final bands = <PostPhotoBand>[];
    for (var i = 0; i < visible; i += 2) {
      if (i + 1 < visible) {
        bands.add(
          PostPhotoBand(
            slots: [
              PostPhotoSlot(index: i, width: half, height: cellH),
              PostPhotoSlot(index: i + 1, width: half, height: cellH, isLastPreview: hidden > 0 && i + 1 == visible - 1),
            ],
            height: cellH,
          ),
        );
      } else {
        bands.add(PostPhotoBand(slots: [PostPhotoSlot(index: i, width: w, height: cellH)], height: cellH));
      }
    }
    return PostPhotoLayoutPlan(bands: bands, visibleCount: visible, hiddenCount: hidden);
  }
}
