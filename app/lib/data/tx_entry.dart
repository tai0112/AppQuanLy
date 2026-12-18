import 'package:flutter/foundation.dart' show kIsWeb;

import 'local_store.dart';

/// Cách mở màn "Thêm khoản chi" — cài đặt theo từng máy (camera / quyền khác nhau giữa các máy), lưu trong meta cục bộ.
enum TxEntryMode {
  form('form', 'Mở biểu mẫu', 'Nhập tay như trước, chụp hoá đơn bằng nút Quét ảnh'),
  camera('camera', 'Mở máy ảnh trước', 'Chụp hoá đơn ngay, có nút Thư viện và Nhập tay'),
  last('last', 'Nhớ cách nhập gần nhất', 'Lần trước chụp hoá đơn thì mở máy ảnh, nhập tay thì mở biểu mẫu');

  const TxEntryMode(this.key, this.label, this.hint);
  final String key;
  final String label;
  final String hint;
}

class TxEntry {
  static const _modeKey = 'txEntryMode', _lastKey = 'txEntryLast', _attachKey = 'txAttachScan', _noteKey = 'txScanNote';

  /// Mặc định giữ hành vi cũ (biểu mẫu) cho cả người nâng cấp lẫn cài mới — không tự xin quyền máy ảnh.
  static TxEntryMode mode(LocalStore s) => TxEntryMode.values.where((m) => m.key == s.meta(_modeKey)).firstOrNull ?? TxEntryMode.form;
  static void setMode(LocalStore s, TxEntryMode m) => s.setMeta(_modeKey, m.key);

  /// Ảnh dùng để quét có được đính kèm vào giao dịch không (mặc định có — như trước, không mất chứng từ).
  static bool attachScans(LocalStore s) => s.meta(_attachKey) != 'off';
  static void setAttachScans(LocalStore s, bool v) => s.setMeta(_attachKey, v ? 'on' : 'off');

  /// Quét ảnh có tự điền ghi chú (nội dung chuyển khoản / tên cửa hàng) không — mặc định có, như trước.
  static bool scanFillsNote(LocalStore s) => s.meta(_noteKey) != 'off';
  static void setScanFillsNote(LocalStore s, bool v) => s.setMeta(_noteKey, v ? 'on' : 'off');

  /// Màn thêm khoản chi MỚI có mở máy ảnh trước không. Sửa / thu / chuyển / mở kèm số tiền sẵn (tiền điện, chi phí lịch) → không.
  /// `camera: true` (nút "Chụp đơn" của widget) → luôn mở máy ảnh, ưu tiên hơn cài đặt; `noCamera: true` (nút Chi/Thu/Từ ảnh) → không.
  static bool opensCamera(LocalStore s, {required String? id, required int type, Map<String, dynamic> preset = const {}}) {
    if (kIsWeb || id != null || type != 1) return false;
    if (preset['camera'] == true) return true;
    if (preset['noCamera'] == true || preset['amount'] != null) return false;
    return switch (mode(s)) {
      TxEntryMode.form => false,
      TxEntryMode.camera => true,
      TxEntryMode.last => s.meta(_lastKey) == 'camera',
    };
  }

  /// Ghi nhớ cách nhập của lần LƯU thành công gần nhất (huỷ / lỗi máy ảnh / sửa / thu / chuyển không tính).
  static void remember(LocalStore s, {required bool usedCamera}) => s.setMeta(_lastKey, usedCamera ? 'camera' : 'form');
}
