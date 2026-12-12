import 'dart:math' as math;

import '../core/format.dart';

/// Một địa điểm chọn tay: tỉnh / thành phố, dự báo cho ĐIỂM ĐẠI DIỆN là trung tâm hành chính của tỉnh.
class WeatherPlace {
  const WeatherPlace(this.code, this.name, this.center, this.lat, this.lon, [this.formerly = '']);

  /// Mã ổn định (lưu trong lựa chọn của người dùng). Không đổi khi sửa tên hiển thị.
  final String code;
  final String name;

  /// Trung tâm hành chính — nơi đặt điểm dự báo đại diện.
  final String center;

  /// Tọa độ đại diện, đã làm tròn 0,01°.
  final double lat;
  final double lon;

  /// Tên các tỉnh cũ đã sáp nhập (tìm không dấu theo tên cũ vẫn ra).
  final String formerly;

  String get searchKey => Fmt.fold('$name $center $formerly');
}

/// Danh mục 34 đơn vị hành chính cấp tỉnh của Việt Nam.
///
/// Nguồn danh mục: Nghị quyết 202/2025/QH15 về sắp xếp đơn vị hành chính cấp tỉnh (hiệu lực 01/07/2025), gồm tên tỉnh và nơi đặt
/// trung tâm hành chính – chính trị. Tọa độ: trung tâm đô thị của nơi đặt trụ sở tỉnh theo gazetteer công khai (GeoNames), làm tròn
/// 0,01° (≈1 km). Cập nhật danh mục: 12/12/2026. Khi danh mục hoặc trụ sở thay đổi, giữ nguyên [WeatherPlace.code] cũ nếu là cùng tỉnh.
/// Lưu ý: tọa độ là điểm đại diện để xem dự báo, không phải ranh giới hành chính; người quản lý nên đối chiếu lại trước phát hành.
const weatherPlacesSource = 'Danh mục 34 tỉnh, thành theo Nghị quyết 202/2025/QH15; tọa độ trung tâm hành chính tham chiếu GeoNames. Cập nhật 12/12/2026.';

const weatherPlaces = <WeatherPlace>[
  WeatherPlace('vn-hanoi', 'Hà Nội', 'Hà Nội', 21.03, 105.85),
  WeatherPlace('vn-hcm', 'TP. Hồ Chí Minh', 'TP. Hồ Chí Minh', 10.78, 106.70, 'Bình Dương, Bà Rịa - Vũng Tàu'),
  WeatherPlace('vn-haiphong', 'Hải Phòng', 'Hải Phòng', 20.86, 106.68, 'Hải Dương'),
  WeatherPlace('vn-danang', 'Đà Nẵng', 'Đà Nẵng', 16.05, 108.21, 'Quảng Nam'),
  WeatherPlace('vn-hue', 'Huế', 'Huế', 16.46, 107.59, 'Thừa Thiên Huế'),
  WeatherPlace('vn-cantho', 'Cần Thơ', 'Cần Thơ', 10.03, 105.79, 'Sóc Trăng, Hậu Giang'),
  WeatherPlace('vn-laichau', 'Lai Châu', 'Lai Châu', 22.40, 103.46),
  WeatherPlace('vn-dienbien', 'Điện Biên', 'Điện Biên Phủ', 21.39, 103.02),
  WeatherPlace('vn-sonla', 'Sơn La', 'Sơn La', 21.33, 103.91),
  WeatherPlace('vn-langson', 'Lạng Sơn', 'Lạng Sơn', 21.85, 106.76),
  WeatherPlace('vn-quangninh', 'Quảng Ninh', 'Hạ Long', 20.95, 107.08),
  WeatherPlace('vn-thanhhoa', 'Thanh Hóa', 'Thanh Hóa', 19.81, 105.78),
  WeatherPlace('vn-nghean', 'Nghệ An', 'Vinh', 18.68, 105.68),
  WeatherPlace('vn-hatinh', 'Hà Tĩnh', 'Hà Tĩnh', 18.34, 105.91),
  WeatherPlace('vn-caobang', 'Cao Bằng', 'Cao Bằng', 22.67, 106.26),
  WeatherPlace('vn-tuyenquang', 'Tuyên Quang', 'Tuyên Quang', 21.82, 105.21, 'Hà Giang'),
  WeatherPlace('vn-laocai', 'Lào Cai', 'Yên Bái', 21.72, 104.91, 'Yên Bái'),
  WeatherPlace('vn-thainguyen', 'Thái Nguyên', 'Thái Nguyên', 21.59, 105.85, 'Bắc Kạn'),
  WeatherPlace('vn-phutho', 'Phú Thọ', 'Việt Trì', 21.32, 105.40, 'Vĩnh Phúc, Hòa Bình'),
  WeatherPlace('vn-bacninh', 'Bắc Ninh', 'Bắc Giang', 21.27, 106.19, 'Bắc Giang'),
  WeatherPlace('vn-hungyen', 'Hưng Yên', 'Hưng Yên', 20.65, 106.05, 'Thái Bình'),
  WeatherPlace('vn-ninhbinh', 'Ninh Bình', 'Ninh Bình', 20.25, 105.97, 'Hà Nam, Nam Định'),
  WeatherPlace('vn-quangtri', 'Quảng Trị', 'Đồng Hới', 17.47, 106.62, 'Quảng Bình'),
  WeatherPlace('vn-quangngai', 'Quảng Ngãi', 'Quảng Ngãi', 15.12, 108.80, 'Kon Tum'),
  WeatherPlace('vn-gialai', 'Gia Lai', 'Quy Nhơn', 13.78, 109.22, 'Bình Định'),
  WeatherPlace('vn-khanhhoa', 'Khánh Hòa', 'Nha Trang', 12.24, 109.19, 'Ninh Thuận'),
  WeatherPlace('vn-lamdong', 'Lâm Đồng', 'Đà Lạt', 11.94, 108.44, 'Đắk Nông, Bình Thuận'),
  WeatherPlace('vn-daklak', 'Đắk Lắk', 'Buôn Ma Thuột', 12.67, 108.04, 'Phú Yên'),
  WeatherPlace('vn-dongnai', 'Đồng Nai', 'Biên Hòa', 10.95, 106.82, 'Bình Phước'),
  WeatherPlace('vn-tayninh', 'Tây Ninh', 'Tân An', 10.54, 106.41, 'Long An'),
  WeatherPlace('vn-vinhlong', 'Vĩnh Long', 'Vĩnh Long', 10.25, 105.97, 'Bến Tre, Trà Vinh'),
  WeatherPlace('vn-dongthap', 'Đồng Tháp', 'Mỹ Tho', 10.36, 106.36, 'Tiền Giang'),
  WeatherPlace('vn-camau', 'Cà Mau', 'Cà Mau', 9.18, 105.15, 'Bạc Liêu'),
  WeatherPlace('vn-angiang', 'An Giang', 'Rạch Giá', 10.01, 105.08, 'Kiên Giang'),
];

WeatherPlace? weatherPlaceByCode(String? code) => code == null ? null : weatherPlaces.where((p) => p.code == code).firstOrNull;

/// Tìm không dấu, nhiều từ, theo tên tỉnh / trung tâm / tên tỉnh cũ. Chỉ tìm trong danh mục đóng gói — không gửi gì ra mạng.
List<WeatherPlace> searchWeatherPlaces(String query) {
  final words = Fmt.fold(query).split(RegExp(r'\s+')).where((w) => w.isNotEmpty).toList();
  if (words.isEmpty) return weatherPlaces;
  return [
    for (final p in weatherPlaces)
      if (words.every(p.searchKey.contains)) p,
  ];
}

/// Điểm danh mục gần nhất trong [maxKm] (để ghi "Gần …" cho vị trí GPS mà không cần tra địa chỉ qua dịch vụ khác).
WeatherPlace? nearestWeatherPlace(double lat, double lon, {double maxKm = 30}) {
  WeatherPlace? best;
  var bestKm = double.infinity;
  for (final p in weatherPlaces) {
    final km = _km(lat, lon, p.lat, p.lon);
    if (km < bestKm) {
      bestKm = km;
      best = p;
    }
  }
  return bestKm <= maxKm ? best : null;
}

double _km(double lat1, double lon1, double lat2, double lon2) {
  const r = 6371.0;
  double rad(double d) => d * math.pi / 180;
  final dLat = rad(lat2 - lat1), dLon = rad(lon2 - lon1);
  final a = math.pow(math.sin(dLat / 2), 2) + math.cos(rad(lat1)) * math.cos(rad(lat2)) * math.pow(math.sin(dLon / 2), 2);
  return 2 * r * math.asin(math.sqrt(a.toDouble()));
}
