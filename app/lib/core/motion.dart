import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_animate/flutter_animate.dart';

import '../data/local_store.dart';

/// Cài đặt trải nghiệm theo từng máy (meta cục bộ, không đồng bộ): giảm chuyển động & rung phản hồi.
/// Mặc định giữ nguyên như trước (đầy đủ hiệu ứng, có rung). Máy bật "Giảm chuyển động" của hệ điều hành → luôn giảm.
class Motion {
  static const _motionKey = 'motion', _hapticKey = 'haptics';

  /// Lựa chọn trong app (Cài đặt › Giao diện). Thay đổi → app dựng lại với MediaQuery.disableAnimations tương ứng.
  static final reducedSetting = ValueNotifier<bool>(false);

  /// Hệ điều hành đang bật giảm chuyển động (cập nhật mỗi lần app dựng lại).
  static bool system = false;

  /// Đang giảm chuyển động (theo cài đặt app HOẶC hệ điều hành).
  static bool get reduced => reducedSetting.value || system;

  static bool of(BuildContext context) => reduced || (MediaQuery.maybeDisableAnimationsOf(context) ?? false);

  static void load(LocalStore s) {
    reducedSetting.value = s.meta(_motionKey) == 'reduced';
    Haptic.enabled = s.meta(_hapticKey) != 'off';
  }

  static bool reducedIn(LocalStore s) => s.meta(_motionKey) == 'reduced';
  static void setReduced(LocalStore s, bool v) {
    s.setMeta(_motionKey, v ? 'reduced' : 'full');
    reducedSetting.value = v;
  }

  static bool hapticsIn(LocalStore s) => s.meta(_hapticKey) != 'off';
  static void setHaptics(LocalStore s, bool v) {
    s.setMeta(_hapticKey, v ? 'on' : 'off');
    Haptic.enabled = v;
  }

  /// Thời lượng hiệu ứng: giảm chuyển động → 0 (hiện ngay).
  static Duration d(BuildContext context, Duration normal) => of(context) ? Duration.zero : normal;
}

/// Rung phản hồi dùng chung — tắt được trong Cài đặt. Cùng tên hàm với [HapticFeedback].
class Haptic {
  static bool enabled = true;
  static Future<void> selectionClick() => enabled ? HapticFeedback.selectionClick() : Future.value();
  static Future<void> lightImpact() => enabled ? HapticFeedback.lightImpact() : Future.value();
  static Future<void> mediumImpact() => enabled ? HapticFeedback.mediumImpact() : Future.value();
  static Future<void> heavyImpact() => enabled ? HapticFeedback.heavyImpact() : Future.value();
  static Future<void> vibrate() => enabled ? HapticFeedback.vibrate() : Future.value();
}

/// Hiệu ứng xuất hiện (flutter_animate) tôn trọng "Giảm chuyển động": khi giảm thì hiện ngay trạng thái cuối.
extension MotionFx on Widget {
  Animate fx({Key? key, Duration? delay}) => Motion.reduced ? animate(key: key, autoPlay: false, value: 1) : animate(key: key, delay: delay);
}
