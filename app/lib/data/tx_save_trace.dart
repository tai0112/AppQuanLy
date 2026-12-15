import 'package:flutter/foundation.dart';

import 'local_store.dart' show newId;

/// Các mốc của một lần lưu giao dịch.
enum TxSaveStage {
  start('SAVE_START'),
  validated('VALIDATION_COMPLETED'),
  duplicateChecked('DUPLICATE_CHECK_COMPLETED'),
  written('LOCAL_WRITE_COMPLETED'),
  attachments('ATTACHMENT_COMPLETED'),
  budget('BUDGET_CHECK_COMPLETED'),
  navStart('NAVIGATION_START'),
  navDone('NAVIGATION_COMPLETED'),
  committed('STORE_COMMIT_COMPLETED'),
  error('SAVE_ERROR'),
  finished('SAVE_FINISHED');

  const TxSaveStage(this.label);
  final String label;
}

/// Nhật ký thời gian của MỘT lần bấm Lưu (mã riêng + mốc tính bằng mili giây từ lúc bấm).
///
/// Chỉ ghi tên mốc, thời gian, loại lỗi và stack trace — KHÔNG ghi số tiền, nội dung, ảnh, toạ độ, token. Vì nội dung lỗi có thể
/// chứa dữ liệu người dùng (vd FormatException kèm chuỗi nhập), chỉ [TypeError] (chỉ gồm tên kiểu) được ghi nguyên văn.
///
/// Debug / profile: in mọi lần lưu. Release: chỉ in lần lưu có lỗi hoặc chậm hơn [slowMs]; build với
/// `--dart-define=TX_SAVE_TRACE=true` để in tất cả khi cần điều tra trên máy thật.
class TxSaveTrace {
  TxSaveTrace() {
    mark(TxSaveStage.start);
  }

  static const _always = bool.fromEnvironment('TX_SAVE_TRACE');
  static const slowMs = 1500;

  /// Lần lưu gần nhất (dùng trong test / gỡ lỗi).
  static TxSaveTrace? last;

  final String id = newId();
  final _watch = Stopwatch()..start();
  final List<({TxSaveStage stage, int ms, String? note})> entries = [];
  bool _failed = false, _done = false;

  bool has(TxSaveStage s) => entries.any((e) => e.stage == s);

  void mark(TxSaveStage stage, {String? note}) {
    if (_done) return;
    last = this;
    entries.add((stage: stage, ms: _watch.elapsedMilliseconds, note: note));
  }

  void error(Object e, StackTrace st, {required String during}) {
    _failed = true;
    mark(TxSaveStage.error, note: '$during ${e is TypeError ? e : e.runtimeType}\n$st');
  }

  /// Kết thúc lần lưu và in nhật ký (một lần).
  void finish([String? note]) {
    if (_done) return;
    mark(TxSaveStage.finished, note: note);
    _done = true;
    if (!kReleaseMode || _always || _failed || _watch.elapsedMilliseconds > slowMs) debugPrint(toString());
  }

  @override
  String toString() => [for (final e in entries) '[tx-save $id] +${e.ms}ms ${e.stage.label}${e.note == null ? '' : ' ${e.note}'}'].join('\n');
}
