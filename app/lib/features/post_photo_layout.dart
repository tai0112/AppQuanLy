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

/// Bộ tính bố cục ảnh bài viết thuần (PL02–PL05):
/// - Tự thích ứng theo số lượng (1, 2, 3, 4, 5+) và tỷ lệ `width / height` thực tế.
/// - Không crop mặc định, không kéo méo, không dùng nền đen cố định.
class PostPhotoLayoutResolver {
  const PostPhotoLayoutResolver._();

  static const int defaultPreviewLimit = 5;

  /// Chuẩn hoá tỷ lệ `width / height`: bỏ NaN/0/âm, fallback về `fallback`.
  static double sanitizeRatio(double? r, {double fallback = 4 / 3}) {
    if (r == null || !r.isFinite || r <= 0) return fallback;
    return r.clamp(0.15, 8.0);
  }

  static PostPhotoLayoutPlan resolve({
    required double availableWidth,
    required double viewportHeight,
    required List<double?> ratios,
    double gap = 4.0,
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

    // 2 ảnh: cạnh nhau nếu hợp lý, hoặc trên-dưới nếu cả hai đều ngang rộng / tỷ lệ lệch mạnh.
    if (total == 2) {
      final r0 = sanitizeRatio(ratios[0], fallback: 1.0);
      final r1 = sanitizeRatio(ratios[1], fallback: 1.0);
      final sideH = (w - gap) / (r0 + r1);
      final ratioDiff = math.max(r0 / r1, r1 / r0);
      final stackTwo = (r0 > 1.35 && r1 > 1.35) || sideH < 110.0 || ratioDiff > 2.3;
      if (!stackTwo) {
        final h = sideH.clamp(120.0, maxSingleH * 0.72);
        final w0 = (h * r0).clamp(60.0, w - gap - 60.0);
        final w1 = w - gap - w0;
        return PostPhotoLayoutPlan(
          bands: [
            PostPhotoBand(
              slots: [
                PostPhotoSlot(index: 0, width: w0, height: h),
                PostPhotoSlot(index: 1, width: w1, height: h),
              ],
              height: h,
            ),
          ],
          visibleCount: 2,
          hiddenCount: 0,
        );
      }
      return PostPhotoLayoutPlan(
        bands: [
          _singleBand(0, r0, w, maxSingleH * 0.52),
          _singleBand(1, r1, w, maxSingleH * 0.52),
        ],
        visibleCount: 2,
        hiddenCount: 0,
      );
    }

    // 3 ảnh: ảnh đầu dọc → 1 lớn trái + 2 nhỏ phải; ảnh đầu ngang/vuông → 1 lớn trên + 2 dưới.
    if (total == 3) {
      final r0 = sanitizeRatio(ratios[0], fallback: 1.0);
      final r1 = sanitizeRatio(ratios[1], fallback: 1.0);
      final r2 = sanitizeRatio(ratios[2], fallback: 1.0);
      if (r0 < 0.9 && w >= 260) {
        final wL = ((w - gap) * 0.54).floorToDouble();
        final wR = w - gap - wL;
        final hR0 = (wR / r1).clamp(80.0, maxSingleH * 0.36);
        final hR1 = (wR / r2).clamp(80.0, maxSingleH * 0.36);
        final totalH = (hR0 + gap + hR1).clamp(164.0, maxSingleH * 0.85);
        final adjR0 = (totalH - gap) * (hR0 / (hR0 + hR1));
        final adjR1 = totalH - gap - adjR0;
        return PostPhotoLayoutPlan(
          bands: [
            PostPhotoBand(
              slots: [PostPhotoSlot(index: 0, width: wL, height: totalH)],
              splitRight: [
                PostPhotoSlot(index: 1, width: wR, height: adjR0),
                PostPhotoSlot(index: 2, width: wR, height: adjR1),
              ],
              height: totalH,
            ),
          ],
          visibleCount: 3,
          hiddenCount: 0,
        );
      }
      final topBand = _singleBand(0, r0, w, maxSingleH * 0.54);
      final botPair = _pairBand(1, r1, 2, r2, w, gap, maxSingleH * 0.44);
      return PostPhotoLayoutPlan(
        bands: [topBand, ...botPair],
        visibleCount: 3,
        hiddenCount: 0,
      );
    }

    // 4 ảnh: lưới 2×2 thích ứng.
    if (total == 4) {
      final r0 = sanitizeRatio(ratios[0], fallback: 1.0);
      final r1 = sanitizeRatio(ratios[1], fallback: 1.0);
      final r2 = sanitizeRatio(ratios[2], fallback: 1.0);
      final r3 = sanitizeRatio(ratios[3], fallback: 1.0);
      return PostPhotoLayoutPlan(
        bands: [
          ..._pairBand(0, r0, 1, r1, w, gap, maxSingleH * 0.45),
          ..._pairBand(2, r2, 3, r3, w, gap, maxSingleH * 0.45),
        ],
        visibleCount: 4,
        hiddenCount: 0,
      );
    }

    // 5+ ảnh: hiển thị tối đa previewLimit (5) ảnh (2 + 3 hoặc 3 + 2), phần còn lại mở rộng dọc khi expanded.
    final visible = expanded ? total : math.min(total, previewLimit);
    final hidden = total - visible;
    final r = [for (var i = 0; i < visible; i++) sanitizeRatio(ratios[i], fallback: 1.0)];

    final bands = <PostPhotoBand>[];
    final hasHidden = hidden > 0;
    // 5 ảnh đầu tiên: 2 trên + 3 dưới (hoặc 3 + 2 nếu 3 ảnh đầu gọn hơn).
    final firstTwoWide = (r[0] + r[1]) >= (r[2] + r[3] + r[4]) * 0.65;
    if (firstTwoWide) {
      bands.addAll(_pairBand(0, r[0], 1, r[1], w, gap, maxSingleH * 0.44));
      bands.add(_row3Band(2, r[2], 3, r[3], 4, r[4], w, gap, maxSingleH * 0.36, lastIsMore: !expanded && hasHidden));
    } else {
      bands.add(_row3Band(0, r[0], 1, r[1], 2, r[2], w, gap, maxSingleH * 0.36));
      bands.addAll(_pairBand(3, r[3], 4, r[4], w, gap, maxSingleH * 0.44, lastIsMore: !expanded && hasHidden));
    }

    // Các ảnh mở rộng (từ ảnh thứ 6 trở đi): xếp thành các hàng 2 ảnh thích ứng (hoặc 1 ảnh nếu lẻ).
    if (expanded && visible > 5) {
      var idx = 5;
      while (idx < visible) {
        if (idx + 1 < visible) {
          bands.addAll(_pairBand(idx, r[idx], idx + 1, r[idx + 1], w, gap, maxSingleH * 0.44));
          idx += 2;
        } else {
          bands.add(_singleBand(idx, r[idx], w, maxSingleH * 0.52));
          idx += 1;
        }
      }
    }

    return PostPhotoLayoutPlan(bands: bands, visibleCount: visible, hiddenCount: hidden);
  }

  static PostPhotoBand _singleBand(int index, double r, double w, double maxH) {
    final rawH = w / r;
    final tileW = (rawH <= maxH ? w : (maxH * r).clamp(math.min(110.0, w), w)).toDouble();
    final tileH = (rawH <= maxH ? rawH.clamp(72.0, maxH) : maxH).toDouble();
    return PostPhotoBand(
      slots: [PostPhotoSlot(index: index, width: tileW, height: tileH)],
      height: tileH,
    );
  }

  static List<PostPhotoBand> _pairBand(
    int i0,
    double r0,
    int i1,
    double r1,
    double w,
    double gap,
    double maxH, {
    bool lastIsMore = false,
  }) {
    final h = ((w - gap) / (r0 + r1)).clamp(92.0, maxH);
    final w0 = (h * r0).clamp(56.0, w - gap - 56.0);
    final w1 = w - gap - w0;
    return [
      PostPhotoBand(
        slots: [
          PostPhotoSlot(index: i0, width: w0, height: h),
          PostPhotoSlot(index: i1, width: w1, height: h, isLastPreview: lastIsMore),
        ],
        height: h,
      ),
    ];
  }

  static PostPhotoBand _row3Band(
    int i0,
    double r0,
    int i1,
    double r1,
    int i2,
    double r2,
    double w,
    double gap,
    double maxH, {
    bool lastIsMore = false,
  }) {
    final avail = w - gap * 2;
    final h = (avail / (r0 + r1 + r2)).clamp(84.0, maxH);
    final w0 = (h * r0).clamp(48.0, avail - 96.0);
    final w1 = (h * r1).clamp(48.0, avail - w0 - 48.0);
    final w2 = avail - w0 - w1;
    return PostPhotoBand(
      slots: [
        PostPhotoSlot(index: i0, width: w0, height: h),
        PostPhotoSlot(index: i1, width: w1, height: h),
        PostPhotoSlot(index: i2, width: w2, height: h, isLastPreview: lastIsMore),
      ],
      height: h,
    );
  }
}
