import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/legacy.dart';

import '../data/post_streak.dart';
import '../data/post_streak_badges.dart';
import '../providers.dart';
import 'relationship_action.dart' show relationshipProvider;

/// Kho huy hiệu chuỗi theo tài khoản (đổi tài khoản → kho mới: huỷ hẹn giờ, bỏ cache và phản hồi của phiên cũ).
final postStreakBadgesProvider = ChangeNotifierProvider<PostStreakBadges>((ref) {
  final uid = ref.watch(sessionProvider.select((s) => s.userId));
  final store = PostStreakBadges(ref.read(apiProvider), userId: uid);
  final rt = ref.read(realtimeProvider);
  final sub = rt.events.listen((e) {
    // Máy chủ phát PostCreated SAU khi đã tính lại chuỗi tác giả → đọc lại số của tác giả (kể cả khi đang có số cũ)
    if (e.method == 'PostCreated') {
      final a = (e.data['author'] as Map?)?['id'];
      if (a is String) store.invalidate(a);
    }
    if (e.method == 'RelationshipChanged') {
      final id = e.data['userId'];
      if (id is String) store.invalidate(id);
    }
  });
  var wasConnected = rt.connected;
  void onRt() {
    final c = rt.connected;
    if (c && !wasConnected) store.onReconnect();
    wasConnected = c;
  }

  rt.addListener(onRt);
  // Chính mình: lấy số từ trạng thái chuỗi đầy đủ máy chủ đã xác nhận (không cộng dự đoán khi bài còn chờ gửi)
  ref.listen(postStreakProvider.select((c) => c.state?.currentDays), (_, d) => store.setSelf(d), fireImmediately: true);
  // Huỷ bạn / chặn ngay trên máy này → gỡ số ngay, không chờ máy chủ
  ref.listen(relationshipProvider, (_, rel) {
    for (final id in store.knownIds.toList()) {
      final r = rel.of(id);
      if (r != null && r.kind != 'friend' && r.kind != 'self') store.drop(id);
    }
  });
  ref.onDispose(() {
    unawaited(sub.cancel());
    rt.removeListener(onRt);
  });
  return store;
});

/// Màn hình báo các người đang hiển thị (gọi ngoài build: sau khi tải trang / danh sách đổi).
void wantStreakBadges(WidgetRef ref, Iterable<String?> userIds, {bool force = false}) {
  if (!ref.read(sessionProvider).isLoggedIn) return;
  ref.read(postStreakBadgesProvider).want(userIds, force: force);
}

/// Số ngày (> 0) của một người — hàng chỉ dựng lại khi số CỦA NGƯỜI ĐÓ đổi.
int? watchStreakDays(WidgetRef ref, String? userId) => userId == null ? null : ref.watch(postStreakBadgesProvider.select((b) => b.daysOf(userId)));

/// 1024 → "1.024".
String formatStreakDays(int days) {
  final s = days.toString();
  final b = StringBuffer();
  for (var i = 0; i < s.length; i++) {
    if (i > 0 && (s.length - i) % 3 == 0) b.write('.');
    b.write(s[i]);
  }
  return b.toString();
}

String streakSemantics(String name, int days) => '$name, chuỗi đăng bài ${formatStreakDays(days)} ngày';

/// Cách hiện huy hiệu sau khi đo chỗ: có nền (đủ chỗ) hay gọn (chỉ lửa + số), và nhãn (số thật hoặc 999+).
@immutable
class StreakBadgeFit {
  const StreakBadgeFit(this.compact, this.label);
  final bool compact;
  final String label;
}

class PostStreakBadge extends StatelessWidget {
  const PostStreakBadge({super.key, required this.days, this.compact = false, this.label});
  final int days;
  final bool compact;

  /// Nhãn đã rút gọn (vd "999+"); null = số thật.
  final String? label;

  static const gap = 4.0;
  static const iconSize = 12.5;
  static const fontSize = 11.5;
  static const padH = 4.0;

  static TextStyle textStyle(Color color) => TextStyle(fontSize: fontSize, fontWeight: FontWeight.w700, color: color, height: 1.15);

  /// Cam hổ phách đọc rõ trên nền sáng và nền tối (gồm Midnight).
  static Color colorOf(BuildContext context) => Theme.of(context).brightness == Brightness.dark ? const Color(0xFFFFB35C) : const Color(0xFFC2410C);

  /// Bề rộng huy hiệu (không gồm khoảng cách với tên).
  static double widthOf(BuildContext context, String label, {required bool compact}) {
    final tp = TextPainter(
      text: TextSpan(text: label, style: textStyle(Colors.black)),
      textDirection: Directionality.of(context),
      textScaler: MediaQuery.textScalerOf(context),
      maxLines: 1,
    )..layout();
    final w = iconSize + 1 + tp.width + (compact ? 0 : padH * 2);
    tp.dispose();
    return w.ceilToDouble() + 1;
  }

  static double heightOf(BuildContext context) => math.max(iconSize, MediaQuery.textScalerOf(context).scale(fontSize) * 1.15) + 2;

  /// Nhãn theo thứ tự ưu tiên: số thật trước, "999+" khi từ 1.000 và không đủ chỗ.
  static List<String> labelsFor(int days) => days > 999 ? ['$days', '999+'] : ['$days'];

  @override
  Widget build(BuildContext context) {
    final color = colorOf(context);
    final dark = Theme.of(context).brightness == Brightness.dark;
    final text = label ?? '$days';
    Widget badge = Container(
      padding: compact ? EdgeInsets.zero : const EdgeInsets.symmetric(horizontal: padH, vertical: 1),
      decoration: compact
          ? null
          : BoxDecoration(
              color: color.withValues(alpha: dark ? 0.18 : 0.12),
              borderRadius: BorderRadius.circular(6),
            ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(Icons.local_fire_department_rounded, size: iconSize, color: color),
          const SizedBox(width: 1),
          Text(text, maxLines: 1, softWrap: false, style: textStyle(color)),
        ],
      ),
    );
    // Số đã rút gọn: nhấn giữ xem số đầy đủ (không chiếm thao tác chạm của hàng)
    if (text != '$days') {
      badge = Tooltip(message: 'Chuỗi đăng bài ${formatStreakDays(days)} ngày', triggerMode: TooltipTriggerMode.longPress, child: badge);
    }
    return ExcludeSemantics(child: badge);
  }
}

/// Chọn dạng huy hiệu cho một hàng một dòng: tên [nameWidth], chỗ có [maxWidth].
/// Ưu tiên: có nền + số thật không cắt tên → gọn + không cắt tên → gọn khi tên cắt nhưng còn ≥ 64dp (hoặc trọn tên) → ẩn.
StreakBadgeFit? fitStreakBadge(BuildContext context, {required double nameWidth, required int days, required double maxWidth}) {
  final labels = PostStreakBadge.labelsFor(days);
  if (!maxWidth.isFinite) return StreakBadgeFit(false, labels.first);
  const gap = PostStreakBadge.gap;
  for (final l in labels) {
    if (nameWidth + gap + PostStreakBadge.widthOf(context, l, compact: false) <= maxWidth) return StreakBadgeFit(false, l);
  }
  for (final l in labels) {
    if (nameWidth + gap + PostStreakBadge.widthOf(context, l, compact: true) <= maxWidth) return StreakBadgeFit(true, l);
  }
  final minName = math.min(nameWidth, 64.0);
  for (final l in labels) {
    if (maxWidth - gap - PostStreakBadge.widthOf(context, l, compact: true) >= minName) return StreakBadgeFit(true, l);
  }
  return null;
}

/// Tên một dòng kèm huy hiệu chuỗi ngay sau tên (bạn bè, chat riêng, tiêu đề phòng). Không có chuỗi → đúng như Text cũ.
class StreakName extends ConsumerWidget {
  const StreakName({super.key, required this.userId, required this.name, this.style, this.maxLines = 1});
  final String? userId;
  final String name;
  final TextStyle? style;

  /// Số dòng khi KHÔNG có huy hiệu (giữ như cũ); có huy hiệu luôn một dòng (không tăng chiều cao hàng).
  final int? maxLines;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final days = watchStreakDays(ref, userId);
    Text plain() => Text(name, maxLines: maxLines, overflow: maxLines == null ? null : TextOverflow.ellipsis, style: style);
    if (days == null) return plain();
    return LayoutBuilder(
      builder: (context, box) {
        final effective = DefaultTextStyle.of(context).style.merge(style);
        final tp = TextPainter(
          text: TextSpan(text: name, style: effective),
          textDirection: Directionality.of(context),
          textScaler: MediaQuery.textScalerOf(context),
          maxLines: 1,
        )..layout();
        final nameWidth = tp.width;
        tp.dispose();
        final fit = fitStreakBadge(context, nameWidth: nameWidth, days: days, maxWidth: box.maxWidth);
        final sem = streakSemantics(name, days);
        if (fit == null) return Semantics(label: sem, excludeSemantics: true, child: plain());
        return Semantics(
          label: sem,
          excludeSemantics: true,
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Flexible(
                child: Text(name, maxLines: 1, overflow: TextOverflow.ellipsis, style: style),
              ),
              const SizedBox(width: PostStreakBadge.gap),
              PostStreakBadge(key: ValueKey('streakBadge:$userId'), days: days, compact: fit.compact, label: fit.label == '$days' ? null : fit.label),
            ],
          ),
        );
      },
    );
  }
}

/// Dòng tiêu đề bài viết: tên tác giả (chạm mở hồ sơ) + huy hiệu + "đang cảm thấy" + "cùng ...". Giữ Text.rich, đo số dòng bằng
/// TextPainter: huy hiệu không làm tiêu đề tăng dòng và không rơi riêng xuống dòng mới (thử có nền → gọn → bỏ).
class PostHeadline extends ConsumerWidget {
  const PostHeadline({super.key, required this.authorId, required this.name, required this.onNameTap, this.feeling, this.tagged = const []});
  final String? authorId;
  final String name;
  final VoidCallback onNameTap;
  final String? feeling;
  final List<String> tagged;

  static const nameStyle = TextStyle(fontWeight: FontWeight.w700);

  List<InlineSpan> _rest() => [
    if (feeling != null) TextSpan(text: ' đang cảm thấy $feeling'),
    if (tagged.isNotEmpty) TextSpan(text: ' cùng ${tagged.join(', ')}'),
  ];

  Widget _rich({Widget? badge, String? semantics}) => Text.rich(
    TextSpan(
      children: [
        TextSpan(text: name, style: nameStyle, recognizer: TapGestureRecognizer()..onTap = onNameTap, semanticsLabel: semantics),
        if (badge != null) WidgetSpan(alignment: PlaceholderAlignment.middle, child: badge),
        ..._rest(),
      ],
    ),
  );

  /// Huy hiệu dạng [fit] có giữ nguyên số dòng và nằm cùng dòng với cuối tên không.
  static bool fits(BuildContext context, {required String name, required List<InlineSpan> rest, required double width, required double maxWidth}) {
    final base = DefaultTextStyle.of(context).style;
    final dir = Directionality.of(context);
    final scaler = MediaQuery.textScalerOf(context);
    final plain = TextPainter(
      text: TextSpan(
        style: base,
        children: [
          TextSpan(text: name, style: nameStyle),
          ...rest,
        ],
      ),
      textDirection: dir,
      textScaler: scaler,
    )..layout(maxWidth: maxWidth);
    final baseLines = plain.computeLineMetrics().length;
    plain.dispose();
    final h = PostStreakBadge.heightOf(context);
    final withBadge = TextPainter(
      text: TextSpan(
        style: base,
        children: [
          TextSpan(text: name, style: nameStyle),
          const WidgetSpan(alignment: PlaceholderAlignment.middle, child: SizedBox()),
          ...rest,
        ],
      ),
      textDirection: dir,
      textScaler: scaler,
    );
    withBadge.setPlaceholderDimensions([PlaceholderDimensions(size: Size(width, h), alignment: PlaceholderAlignment.middle)]);
    withBadge.layout(maxWidth: maxWidth);
    final lines = withBadge.computeLineMetrics().length;
    var sameLine = true;
    final ph = withBadge.inlinePlaceholderBoxes;
    if (name.isNotEmpty && ph != null && ph.isNotEmpty) {
      final end = withBadge.getBoxesForSelection(TextSelection(baseOffset: name.length - 1, extentOffset: name.length));
      if (end.isNotEmpty) {
        final c = (ph.first.top + ph.first.bottom) / 2;
        sameLine = c >= end.last.top - 1 && c <= end.last.bottom + 1;
      }
    }
    withBadge.dispose();
    return lines == baseLines && sameLine;
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final days = watchStreakDays(ref, authorId);
    if (days == null) return _rich();
    return LayoutBuilder(
      builder: (context, box) {
        final sem = streakSemantics(name, days);
        if (box.maxWidth.isFinite) {
          for (final compact in [false, true]) {
            for (final l in PostStreakBadge.labelsFor(days)) {
              final w = PostStreakBadge.gap + PostStreakBadge.widthOf(context, l, compact: compact);
              if (fits(context, name: name, rest: _rest(), width: w, maxWidth: box.maxWidth)) {
                return _rich(
                  semantics: sem,
                  badge: Padding(
                    padding: const EdgeInsets.only(left: PostStreakBadge.gap),
                    child: PostStreakBadge(key: ValueKey('streakBadge:$authorId'), days: days, compact: compact, label: l == '$days' ? null : l),
                  ),
                );
              }
            }
          }
          return _rich(semantics: sem); // quá hẹp → ẩn huy hiệu, vẫn đọc được số ngày
        }
        return _rich(
          semantics: sem,
          badge: Padding(
            padding: const EdgeInsets.only(left: PostStreakBadge.gap),
            child: PostStreakBadge(key: ValueKey('streakBadge:$authorId'), days: days),
          ),
        );
      },
    );
  }
}
