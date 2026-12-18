/// Các form nhập đang mở (theo thứ tự mở) và trạng thái nháp của chúng.
///
/// Dùng khi một thao tác từ widget màn hình chính tới lúc đang có form nhập ở trên cùng: form chưa sửa → thay bằng form mới;
/// đang có nháp → hỏi trước, không âm thầm bỏ dữ liệu người dùng đã nhập. Chỉ giữ hàm đọc trạng thái (không giữ dữ liệu form).
class OpenDrafts {
  OpenDrafts._();

  static final _stack = <(Object, bool Function())>[];

  static void add(Object owner, bool Function() dirty) {
    _stack.removeWhere((e) => identical(e.$1, owner));
    _stack.add((owner, dirty));
  }

  static void remove(Object owner) => _stack.removeWhere((e) => identical(e.$1, owner));

  /// Form mở gần nhất có nháp chưa lưu không; null = không có form nào đăng ký (coi như chưa biết → hỏi).
  static bool? get topDirty => _stack.isEmpty ? null : _stack.last.$2();

  static void reset() => _stack.clear();
}
