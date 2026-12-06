import 'dart:async';

import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:geocoding/geocoding.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:geolocator/geolocator.dart';

import 'local_store.dart';

/// Trạng thái quyền vị trí (không bao giờ xin quyền nền).
enum LocPerm { granted, denied, deniedForever, serviceOff }

/// Lý do không gợi ý được địa điểm.
enum PlaceFailure { serviceOff, denied, deniedForever, timeout, noName, error }

/// Kết quả gợi ý: chỉ TÊN khu vực (phường/quận/tỉnh), không số nhà, không toạ độ.
class PlaceResult {
  const PlaceResult(this.suggestions, [this.failure]);
  const PlaceResult.fail(PlaceFailure f) : this(const [], f);
  final List<String> suggestions;
  final PlaceFailure? failure;
}

/// Lớp truy cập vị trí cho màn đăng bài (thay được trong test).
abstract class PlaceLocator {
  /// Trạng thái hiện tại, KHÔNG hiện hộp thoại xin quyền.
  Future<LocPerm> status();

  /// Xin quyền "khi dùng app" — chỉ gọi sau khi người dùng bấm cho phép.
  Future<LocPerm> request();

  /// Lấy vị trí hiện tại và đổi ra tên khu vực. Không đổi được tên (offline, web, lỗi tra cứu) → [PlaceFailure.noName], KHÔNG trả toạ độ.
  Future<PlaceResult> lookup({Duration timeout = const Duration(seconds: 10)});

  /// Mở cài đặt ứng dụng (quyền bị chặn vĩnh viễn).
  Future<void> openSettings();
}

class DevicePlaceLocator implements PlaceLocator {
  const DevicePlaceLocator();

  static LocPerm _map(LocationPermission p) => switch (p) {
    LocationPermission.always || LocationPermission.whileInUse => LocPerm.granted,
    LocationPermission.deniedForever => LocPerm.deniedForever,
    _ => LocPerm.denied,
  };

  @override
  Future<LocPerm> status() async {
    try {
      if (!await Geolocator.isLocationServiceEnabled()) return LocPerm.serviceOff;
      return _map(await Geolocator.checkPermission());
    } catch (_) {
      return LocPerm.denied;
    }
  }

  @override
  Future<LocPerm> request() async {
    try {
      if (!await Geolocator.isLocationServiceEnabled()) return LocPerm.serviceOff;
      return _map(await Geolocator.requestPermission());
    } catch (_) {
      return LocPerm.denied;
    }
  }

  @override
  Future<PlaceResult> lookup({Duration timeout = const Duration(seconds: 10)}) async {
    final Position pos;
    try {
      pos = await Geolocator.getCurrentPosition(
        locationSettings: LocationSettings(accuracy: LocationAccuracy.low, timeLimit: timeout),
      ).timeout(timeout + const Duration(seconds: 2));
    } on TimeoutException {
      return const PlaceResult.fail(PlaceFailure.timeout);
    } on LocationServiceDisabledException {
      return const PlaceResult.fail(PlaceFailure.serviceOff);
    } on PermissionDeniedException {
      return const PlaceResult.fail(PlaceFailure.denied);
    } catch (_) {
      return const PlaceResult.fail(PlaceFailure.error);
    }
    if (kIsWeb) return const PlaceResult.fail(PlaceFailure.noName); // web không tra ngược tên được
    try {
      final marks = await placemarkFromCoordinates(pos.latitude, pos.longitude).timeout(const Duration(seconds: 8));
      final s = areaSuggestions(marks.map((p) => (sub: p.subLocality, city: p.locality, area: p.subAdministrativeArea, province: p.administrativeArea)));
      return s.isEmpty ? const PlaceResult.fail(PlaceFailure.noName) : PlaceResult(s);
    } catch (_) {
      return const PlaceResult.fail(PlaceFailure.noName);
    }
  }

  @override
  Future<void> openSettings() async {
    try {
      await Geolocator.openAppSettings();
    } catch (_) {}
  }
}

/// Gợi ý tên ở cấp khu vực từ kết quả tra ngược (cố ý KHÔNG dùng số nhà / tên đường để tránh lộ địa chỉ nhà).
List<String> areaSuggestions(Iterable<({String? sub, String? city, String? area, String? province})> marks) {
  String? t(String? s) => s == null || s.trim().isEmpty ? null : s.trim();
  final out = <String>[];
  void add(List<String?> parts) {
    final seen = <String>{};
    final p = parts.map(t).whereType<String>().where(seen.add).toList();
    if (p.isEmpty) return;
    final s = p.join(', ');
    if (!out.contains(s)) out.add(s);
  }

  for (final m in marks.take(2)) {
    final district = t(m.city) ?? t(m.area);
    add([m.sub, district]);
    add([district, m.province]);
    add([m.province]);
  }
  return out.take(3).toList();
}

/// Cài đặt "Tự lấy vị trí khi tạo bài": mặc định TẮT (cả người dùng cũ lẫn mới), lưu theo tài khoản.
abstract final class PostLocationPrefs {
  static String _key(String owner) => 'postAutoLocation.$owner';
  static bool autoSuggest(LocalStore store, String? owner) => owner != null && store.meta(_key(owner)) == 'on';
  static void setAutoSuggest(LocalStore store, String? owner, bool on) {
    if (owner != null) store.setMeta(_key(owner), on ? 'on' : null);
  }
}

/// Bộ lấy vị trí cho màn đăng bài (test thay bằng bản giả).
final placeLocatorProvider = Provider<PlaceLocator>((ref) => const DevicePlaceLocator());

/// Câu thông báo cho từng lý do (luôn cho phép nhập tay).
String placeFailureText(PlaceFailure f) => switch (f) {
  PlaceFailure.serviceOff => 'Dịch vụ vị trí (GPS) đang tắt. Bạn vẫn có thể nhập địa điểm.',
  PlaceFailure.denied => 'Chưa được cấp quyền vị trí. Bạn vẫn có thể nhập địa điểm.',
  PlaceFailure.deniedForever => 'Quyền vị trí đang bị chặn trong Cài đặt. Bạn vẫn có thể nhập địa điểm.',
  PlaceFailure.timeout => 'Lấy vị trí quá lâu. Hãy thử lại hoặc nhập địa điểm.',
  PlaceFailure.noName => 'Không xác định được tên khu vực (có thể do offline). Hãy nhập địa điểm.',
  PlaceFailure.error => 'Không lấy được vị trí. Hãy nhập địa điểm.',
};
