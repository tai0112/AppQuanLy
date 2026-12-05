import 'dart:async';
import 'dart:io' show Directory, File, Platform;
import 'dart:typed_data';

import 'package:flutter/foundation.dart' show kIsWeb, visibleForTesting;
import 'package:google_mlkit_text_recognition/google_mlkit_text_recognition.dart';

import 'ocr_layout.dart';
import 'receipt_reader.dart';

export 'receipt_reader.dart' show ReceiptKind, MoneyDirection, ReceiptWarning;

/// Kết quả đọc ảnh hoá đơn / biên lai chuyển khoản (số tiền + thông tin kèm theo).
class OcrResult {
  const OcrResult({
    required this.bestAmount,
    required this.candidates,
    required this.rawText,
    this.kind = ReceiptKind.generic,
    this.date,
    this.hasTime = false,
    this.note,
    this.merchant,
    this.categoryHint,
    this.direction = MoneyDirection.unknown,
    this.currency,
    this.reference,
    this.warnings = const {},
    this.documents = const [],
    this.incomplete = 0,
  });

  factory OcrResult.fromInfo(ReceiptInfo r) => OcrResult(
    bestAmount: r.amount,
    candidates: r.candidates,
    rawText: r.rawText,
    kind: r.kind,
    date: r.date,
    hasTime: r.hasTime,
    note: r.note,
    merchant: r.merchant,
    categoryHint: r.categoryHint,
    direction: r.direction,
    currency: r.currency,
    reference: r.reference,
    warnings: r.warnings,
    documents: [for (final d in r.documents) OcrResult.fromInfo(d)],
    incomplete: r.incomplete,
  );

  final double? bestAmount;
  final List<double> candidates;
  final String rawText;
  final ReceiptKind kind;
  final DateTime? date;

  /// [date] có giờ đọc được thật (kể cả 00:00).
  final bool hasTime;
  final String? note;
  final String? merchant;
  final String? categoryHint;
  final MoneyDirection direction;
  final String? currency;
  final String? reference;
  final Set<ReceiptWarning> warnings;

  /// Ảnh có từ 2 giao dịch đầy đủ trở lên → người dùng chọn một.
  final List<OcrResult> documents;

  /// Số giao dịch bị cắt / thiếu số tiền (đã bỏ qua).
  final int incomplete;

  bool get isIncome => direction == MoneyDirection.inflow;

  /// Được tự điền số tiền (không có cảnh báo thất bại / đang xử lý / chưa thanh toán / số bằng chữ lệch).
  bool get autoFill =>
      bestAmount != null &&
      !warnings.contains(ReceiptWarning.failed) &&
      !warnings.contains(ReceiptWarning.pending) &&
      !warnings.contains(ReceiptWarning.unpaid) &&
      !warnings.contains(ReceiptWarning.wordsMismatch);
}

/// Phân tích văn bản OCR (xem [ReceiptReader] — nhận dạng loại chứng từ + nhiều kỹ năng đọc).
class OcrNumberParser {
  static OcrResult parseReceiptText(String text, {DateTime? now}) => OcrResult.fromInfo(ReceiptReader.read(text, now: now));

  /// Đọc theo bố cục (dòng ghép theo hàng); không ra số tiền thì thử lại văn bản gốc theo thứ tự của ML Kit.
  static OcrResult parseLayout(String rawText, List<OcrLineBox> boxes, {DateTime? now}) {
    if (boxes.isEmpty) return parseReceiptText(rawText, now: now);
    final byLayout = ReceiptReader.read(layoutText(boxes), now: now);
    if (byLayout.amount != null || byLayout.documents.isNotEmpty) return OcrResult.fromInfo(byLayout.copyWith(rawText: rawText));
    final byText = ReceiptReader.read(rawText, now: now);
    return OcrResult.fromInfo((byText.amount != null ? byText : byLayout).copyWith(rawText: rawText));
  }
}

/// Dịch vụ nhận diện chữ & số trực tiếp trên thiết bị (On-Device Google ML Kit). Không gửi ảnh / chữ đi đâu.
/// Bộ nhận dạng được dùng lại giữa các lượt quét liền nhau và tự giải phóng sau một lúc không dùng (giữ app nhẹ);
/// các lượt quét chạy lần lượt (không chồng nhau).
class OcrService {
  static bool get isSupported => debugScan != null || (!kIsWeb && (Platform.isAndroid || Platform.isIOS));

  /// Chỉ dùng trong test: thay ML Kit bằng hàm trả kết quả (có thể chậm / lỗi) theo đường dẫn ảnh.
  @visibleForTesting
  static Future<OcrResult?> Function(String path)? debugScan;

  static TextRecognizer? _recognizer;
  static Timer? _idle;
  static Future<void> _queue = Future.value();
  static const _idleClose = Duration(seconds: 45);

  static Future<T> _serial<T>(Future<T> Function() job) {
    final done = Completer<T>();
    _queue = _queue.then((_) async {
      try {
        done.complete(await job());
      } catch (e, s) {
        done.completeError(e, s);
      }
    });
    return done.future;
  }

  static TextRecognizer _acquire() {
    _idle?.cancel();
    return _recognizer ??= TextRecognizer(script: TextRecognitionScript.latin);
  }

  static void _release() {
    _idle?.cancel();
    _idle = Timer(_idleClose, () {
      final r = _recognizer;
      _recognizer = null;
      r?.close();
    });
  }

  static Future<OcrResult?> scanImagePath(String path) async {
    if (!isSupported) return null;
    final fake = debugScan;
    if (fake != null) return fake(path);
    final file = File(path);
    if (!file.existsSync()) throw Exception('Không tìm thấy tệp ảnh trên thiết bị');
    if (file.lengthSync() == 0) return null; // tệp rỗng → không có chữ
    return _serial(() async {
      final recognizer = _acquire();
      try {
        final recognized = await recognizer.processImage(InputImage.fromFilePath(path));
        final boxes = [
          for (final b in recognized.blocks)
            for (final l in b.lines) OcrLineBox(l.text, l.boundingBox.left, l.boundingBox.top, l.boundingBox.right, l.boundingBox.bottom),
        ];
        return OcrNumberParser.parseLayout(recognized.text, boxes);
      } finally {
        _release();
      }
    });
  }

  /// Đuôi tệp theo nội dung thật (JPEG / PNG / WebP / HEIC) để bộ giải mã của máy đọc đúng.
  static String imageExtension(Uint8List b) {
    if (b.length >= 3 && b[0] == 0xFF && b[1] == 0xD8 && b[2] == 0xFF) return 'jpg';
    if (b.length >= 8 && b[0] == 0x89 && b[1] == 0x50 && b[2] == 0x4E && b[3] == 0x47) return 'png';
    if (b.length >= 12 && String.fromCharCodes(b.sublist(0, 4)) == 'RIFF' && String.fromCharCodes(b.sublist(8, 12)) == 'WEBP') return 'webp';
    if (b.length >= 12 && String.fromCharCodes(b.sublist(4, 8)) == 'ftyp') {
      final brand = String.fromCharCodes(b.sublist(8, 12));
      if (brand.startsWith('hei') || brand.startsWith('hev') || brand == 'mif1' || brand == 'msf1') return 'heic';
    }
    return 'jpg';
  }

  /// Quét ảnh từ dữ liệu bytes (ảnh đã lưu sẵn trên máy). File tạm luôn được xoá sau khi quét.
  static Future<OcrResult?> scanImageBytes(Uint8List bytes) async {
    if (!isSupported || bytes.isEmpty) return null;
    final tmp = File('${Directory.systemTemp.path}${Platform.pathSeparator}ocr_${DateTime.now().microsecondsSinceEpoch}.${imageExtension(bytes)}');
    try {
      await tmp.writeAsBytes(bytes, flush: true);
      return await scanImagePath(tmp.path);
    } finally {
      if (tmp.existsSync()) {
        try {
          tmp.deleteSync();
        } catch (_) {}
      }
    }
  }
}
