// Đoán lúc người dùng ngừng nói. Dart thuần, không hẹn giờ: [VoiceInput] giữ đồng hồ, ở đây chỉ đọc mức âm thanh và chữ.
import 'dart:math' as math;

import 'vn_text.dart';

/// Phân biệt tiếng nói với tiếng nền qua mức âm thanh 0…1 của một lượt nghe. Không giữ âm thanh, chỉ giữ vài chục số gần nhất.
class SpeechLevelMeter {
  /// Số mẫu gần nhất dùng để tìm tiếng nền (tuỳ máy, khoảng 1,5 đến 6 giây).
  static const _window = 60;

  /// Chênh lệch tối thiểu giữa tiếng nói và tiếng nền. Nhỏ hơn (phòng ồn, máy không báo mức) thì không đủ tin để tự dừng.
  static const _range = 0.2;

  /// Số mẫu yên lặng liên tiếp tối thiểu, để biết máy vẫn đang gửi mức âm thanh.
  static const _alive = 4;

  final _last = <double>[];
  double? _smooth;
  double _peak = 0;
  int _calm = 0;

  double get _floor => _last.reduce(math.min);

  /// Thêm một mẫu. true = đang có tiếng nói.
  bool add(double level) {
    final v = level.isFinite ? level.clamp(0.0, 1.0) : 0.0;
    final s = _smooth = _smooth == null ? v : (_smooth! + v) / 2; // một tiếng gõ lẻ không thành đỉnh
    _last.add(s);
    if (_last.length > _window) _last.removeAt(0);
    _peak = math.max(_peak, s);
    final range = _peak - _floor;
    final loud = range >= _range && s > _floor + range * 0.35;
    _calm = loud ? 0 : _calm + 1;
    return loud;
  }

  /// Đủ tin để kết luận "đã ngừng nói": từng có tiếng nói rõ hơn hẳn tiếng nền, và máy vẫn gửi mẫu trong lúc yên.
  bool get silent => _last.isNotEmpty && _peak - _floor >= _range && _calm >= _alive;
}

const _numberWords = {
  'mot', 'hai', 'ba', 'bon', 'nam', 'sau', 'bay', 'tam', 'chin', 'muoi', 'tram', 'linh', 'le', 'lam', 'nham', 'moi', //
};
const _joiners = {
  'va', 'roi', 'con', 'voi', 'them', 'mua', 'het', 'la', 'bang', 'tu', 'gia', 'khoang', 'cho', 'tra', 'sang', 'thanh', 'xoa', 'sua', 'doi', 'khoan', 'tien', //
};
final _money = RegExp(r'(?<![a-z])(nghin|ngan|trieu|ty|ti|dong|k|tr|usd|do)(?![a-z])|\d[.,]\d{3}|\d(k|tr)\b');

/// Câu nghe còn dang dở ("ăn phở", "một trăm", "cà phê và"): nên đợi thêm trước khi tự dừng. Chỉ kéo dài thời gian chờ, không chặn dừng.
bool soundsUnfinished(String text) {
  final words = foldVn(composeVn(text)).split(RegExp(r'[^a-z0-9.,]+')).where((w) => w.isNotEmpty).toList();
  if (words.isEmpty) return true;
  final last = words.last.replaceAll(RegExp(r'[.,]+$'), '');
  if (_joiners.contains(last) || _numberWords.contains(last) || RegExp(r'^\d{1,3}$').hasMatch(last)) return true;
  // Lệnh sửa nháp không có số tiền ("xóa khoản cà phê") vẫn là câu đủ ý.
  if (words.length > 2 && const {'xoa', 'bo', 'doi', 'chuyen'}.contains(words.first)) return false;
  return !_money.hasMatch(words.join(' '));
}
