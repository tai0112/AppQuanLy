// Bộ đọc hoá đơn / biên lai từ văn bản OCR (thuần Dart, chạy trên máy, không gửi dữ liệu đi đâu).
//
// Cách làm:
// 1. Chuẩn hoá (dấu trừ Unicode, dấu tổ hợp), tách dòng thành các "đoạn nhãn" (vd "Số tiền GD: -90,000 Số dư: 1,000,000"
//    → hai đoạn) để mỗi con số chỉ mang vai trò của nhãn đứng trước nó.
// 2. Tách ảnh có NHIỀU giao dịch (nhiều thẻ thông báo biến động, danh sách lịch sử) thành từng phần; mỗi trường chỉ đọc
//    trong phần của nó — không bao giờ mượn số tiền / ngày của thẻ bên cạnh. Thẻ bị cắt (thiếu số tiền) = chưa đủ.
// 3. Nhận dạng LOẠI chứng từ rồi chấm điểm từng con số theo nhãn (so không dấu để chịu được OCR sai dấu).
//    Số dư, số tài khoản, mã giao dịch, mã tham chiếu, điện thoại… KHÔNG BAO GIỜ thành số tiền.
//    Không có số tiền đáng tin → để trống (thà bỏ trống còn hơn đoán sai).
// 4. Ngày giờ xếp hạng theo nhãn: "Thời gian giao dịch" > nhãn ngày khác > ngày không nhãn > ngày tiêu đề nhóm;
//    bỏ hạn thanh toán / ngày in / kỳ hoá đơn. Phân biệt có giờ thật (kể cả 00:00) với chỉ có ngày.
// 5. Chiều tiền 3 trạng thái (vào / ra / chưa rõ) theo dấu gắn với đúng số tiền đã chọn + nhãn ghi nợ/ghi có, tiền vào/ra;
//    mâu thuẫn → chưa rõ. Kèm cảnh báo: giao dịch thất bại / đang xử lý / chưa thanh toán / hoàn tiền / nạp-rút ví.
// Đo trên 866 hoá đơn bán lẻ thật (bộ MC-OCR 2021, khi có dữ liệu): xem test/receipt_bench_test.dart.

/// Loại chứng từ nhận dạng được.
enum ReceiptKind { bankTransfer, eWallet, retail, foodDrink, eInvoice, utility, rideFood, fuel, generic }

/// Chiều tiền trên chứng từ (độc lập với loại giao dịch Thu / Chi của app).
enum MoneyDirection { inflow, outflow, unknown }

/// Cảnh báo kèm kết quả đọc.
enum ReceiptWarning {
  /// Giao dịch thất bại / bị huỷ.
  failed,

  /// Đang xử lý / chờ duyệt.
  pending,

  /// Hoá đơn / mã QR yêu cầu thanh toán, chưa trả.
  unpaid,

  /// Hoàn tiền / đảo giao dịch — cần người dùng xác nhận loại.
  refund,

  /// Nạp / rút ví — không tự coi là thu hay chi.
  walletMove,

  /// Dấu số tiền và nhãn ghi nợ / ghi có mâu thuẫn.
  directionConflict,

  /// Nhiều số tiền điểm ngang nhau, không có nhãn đủ mạnh.
  ambiguousAmount,

  /// Số tiền bằng chữ không khớp số tiền đọc được.
  wordsMismatch,
}

/// Kết quả đọc một chứng từ.
class ReceiptInfo {
  const ReceiptInfo({
    required this.amount,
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

  /// Tổng tiền tốt nhất (null = không tìm thấy / không đủ tin cậy). Luôn dương; chiều tiền ở [direction].
  final double? amount;

  /// Các số tiền khác (xếp theo độ tin cậy) để người dùng chọn. Không chứa số dư / mã / số tài khoản.
  final List<double> candidates;
  final String rawText;
  final ReceiptKind kind;

  /// Thời điểm giao dịch đọc được trên chứng từ.
  final DateTime? date;

  /// [date] có giờ đọc được thật (kể cả 00:00); false = chỉ có ngày.
  final bool hasTime;

  /// Nội dung chuyển khoản / ghi chú (đọc qua chỗ xuống dòng, dừng trước nhãn kế tiếp).
  final String? note;

  /// Nơi bán (hoá đơn) hoặc người nhận / người chuyển (biên lai chuyển khoản).
  final String? merchant;

  /// Tên danh mục gợi ý (khớp tên danh mục mặc định của app: "Cà phê", "Đi chợ", "Xăng xe"…).
  final String? categoryHint;

  /// Tiền vào / tiền ra / chưa rõ.
  final MoneyDirection direction;

  /// Mã tiền tệ khi chứng từ ghi rõ ngoại tệ (USD, EUR…); null = tiền Việt / không ghi.
  final String? currency;

  /// Mã giao dịch / số tham chiếu (chỉ để đối chiếu trùng, không phải số tiền).
  final String? reference;
  final Set<ReceiptWarning> warnings;

  /// Ảnh có từ 2 giao dịch đầy đủ trở lên: danh sách để người dùng chọn (kết quả chính = phần tử đầu).
  final List<ReceiptInfo> documents;

  /// Số giao dịch bị cắt / thiếu số tiền trong ảnh (đã bỏ qua).
  final int incomplete;

  bool get isIncome => direction == MoneyDirection.inflow;

  /// Được tự điền số tiền vào form (không có cảnh báo chặn).
  bool get autoFill =>
      amount != null &&
      !warnings.contains(ReceiptWarning.failed) &&
      !warnings.contains(ReceiptWarning.pending) &&
      !warnings.contains(ReceiptWarning.unpaid) &&
      !warnings.contains(ReceiptWarning.wordsMismatch);

  ReceiptInfo copyWith({String? rawText, List<ReceiptInfo>? documents, int? incomplete, Set<ReceiptWarning>? warnings}) => ReceiptInfo(
    amount: amount,
    candidates: candidates,
    rawText: rawText ?? this.rawText,
    kind: kind,
    date: date,
    hasTime: hasTime,
    note: note,
    merchant: merchant,
    categoryHint: categoryHint,
    direction: direction,
    currency: currency,
    reference: reference,
    warnings: warnings ?? this.warnings,
    documents: documents ?? this.documents,
    incomplete: incomplete ?? this.incomplete,
  );
}

class ReceiptReader {
  ReceiptReader._();

  // ------------------------------------------------------------------ Chuẩn hoá

  static const _from = 'àáạảãâầấậẩẫăằắặẳẵèéẹẻẽêềếệểễìíịỉĩòóọỏõôồốộổỗơờớợởỡùúụủũưừứựửữỳýỵỷỹđ';
  static const _to = 'aaaaaaaaaaaaaaaaaeeeeeeeeeeeiiiiiooooooooooooooooouuuuuuuuuuuyyyyyd';

  /// Chữ thường, bỏ dấu, gộp khoảng trắng → so từ khoá chịu được OCR sai dấu ("TỔNG TIẾN" = "tong tien").
  static String fold(String s) {
    final b = StringBuffer();
    for (final r in s.toLowerCase().runes) {
      final ch = String.fromCharCode(r);
      final i = _from.indexOf(ch);
      b.write(i < 0 ? ch : _to[i]);
    }
    return b.toString().replaceAll(RegExp(r'\s+'), ' ').trim();
  }

  /// Như [fold] nhưng giữ nguyên độ dài (mỗi ký tự → một ký tự, không gộp khoảng trắng) để cắt chuỗi gốc theo vị trí.
  static String _foldKeep(String s) {
    final b = StringBuffer();
    for (var i = 0; i < s.length; i++) {
      final ch = s[i];
      final low = ch.toLowerCase();
      final c = low.length == 1 ? low : ch;
      final k = _from.indexOf(c);
      b.write(k < 0 ? c : _to[k]);
    }
    return b.toString();
  }

  /// Chuẩn hoá văn bản OCR: bỏ dấu tổ hợp rời (chữ chưa dựng sẵn), dấu trừ / gạch Unicode → "-", dấu cộng toàn khổ → "+".
  static String normalize(String s) => s
      .replaceAll(RegExp('[\u0300-\u036f]'), '')
      .replaceAll(RegExp('[\u2212\u2012\u2013\u2014\uFE63\uFF0D]'), '-')
      .replaceAll('\uFF0B', '+')
      .replaceAll(RegExp('[\u00A0\u2007\u202F]'), ' ')
      .replaceAll('\r', '');

  // Chữ O / o bị đọc nhầm thay cho số 0 (chữ số đậm, tròn): chỉ sửa khi đứng sát chữ số / dấu phân cách của một số.
  static final _oAfterDigit = RegExp(r'(?<=\d[.,]?\s?)[Oo]');
  static final _oBeforeDigit = RegExp(r'[Oo](?=[Oo]*[.,]?\d)');

  static String _fixDigits(String line) {
    var out = line;
    for (var i = 0; i < 6; i++) {
      final next = out.replaceAll(_oAfterDigit, '0').replaceAll(_oBeforeDigit, '0');
      if (next == out) break;
      out = next;
    }
    return out;
  }

  // ------------------------------------------------------------------ Mẫu số

  static final _dateRe = RegExp(r'\b\d{1,2}\s?[/.-]\s?\d{1,2}\s?[/.-]\s?\d{2,4}\b|\b\d{4}[/-]\d{1,2}[/-]\d{1,2}\b');
  static final _timeRe = RegExp(r'\b\d{1,2}[:h]\d{2}(:\d{2})?\b');
  static final _phoneRe = RegExp(r'(\+84|0)\s?(2\d|3|5|7|8|9)\d[\d .]{6,10}\d');
  // Số tài khoản / số thẻ: nhiều cụm 4 chữ số cách nhau bằng khoảng trắng, hoặc thẻ che XXXX
  static final _accountNumRe = RegExp(r'\b\d{4}(?:\s+\d{2,4}){1,3}\b|[Xx*]{4,}\d*');
  // 150.000 / 150,000 / 150 000 / 150, 000 · kèm đơn vị k / đ / d / vnd / vnđ / ₫ / dong · có thể có dấu +/- phía trước
  static final _numRe = RegExp(
    r'([+-]\s?)?(\d{1,3}(?:[.,]\s?\d{3})+(?:[.,]\d{1,2})?|\d{1,3}(?:\s\d{3})+(?![.,]\d)|\d{4,9}|\d{1,4})\s*(k|đ|d|vnd|vnđ|₫|dong|đồng)?(?=$|[\s.,;:!?()/\-*"\x27\u201D\u2019])',
    caseSensitive: false,
  );

  // ------------------------------------------------------------------ Từ khoá (đã bỏ dấu)

  /// Dòng tổng cuối cùng (phải trả) — mạnh nhất.
  static const _finalTotal = [
    'tong tien phai thanh toan',
    'tong tien phai t',
    'phai thanh toan',
    'phai t.toan',
    'phai t toan',
    'khach phai tra',
    'khach can tra',
    'tong thanh toan',
    'tong tien thanh toan',
    'tong cong tien thanh toan',
    'tong so tien thanh toan',
    'so tien thanh toan',
    'so tien can thanh toan',
    'can thanh toan',
    'tong tien phai tra',
    'thanh toan',
    'total due',
    'amount due',
    'grand total',
    'total payment',
    'tong phai tra',
  ];

  /// Dòng tổng thường.
  static const _total = ['tong cong', 'tong tien', 'tong so tien', 'tong gia tri', 'cong thanh tien', 'total', 'tong:', 'tong '];

  /// Số tiền trên biên lai chuyển khoản / ví.
  static const _transfer = [
    'so tien',
    'amount',
    'giao dich thanh cong',
    'chuyen tien thanh cong',
    'chuyen khoan thanh cong',
    'thanh toan thanh cong',
    'gd thanh cong',
    'ban da chuyen',
    'so tien gd',
    'so tien giao dich',
    'bien dong',
    'gd:',
    'ps:',
    'ghi no',
    'ghi co',
    'transaction amount',
    'tien vao',
    'tien ra',
    'da chuyen',
    'transfer successful',
    'successful',
  ];

  /// Tạm tính / tiền hàng (trước giảm giá, thuế) — yếu.
  static const _subtotal = ['cong tien hang', 'tam tinh', 'tong tien hang', 'thanh tien', 'subtotal', 'sub total', 'tien hang'];

  /// Dòng chắc chắn KHÔNG phải tổng tiền.
  static final _negative = RegExp(
    r'tien khach dua|khach dua|tien thu\b|tien nhan\b|tien khach tra|khach tra\b|tien thua|tien thoi|tra lai|\bthoi lai|change\b|tien mat|cash\b|'
    r'giam gia|da giam|giam\b|chiet khau|khuyen mai|discount|voucher|uu dai|'
    r'so du|balance|hotline|dien thoai|\bdt\b|\bsdt\b|\btel\b|\bfax\b|\bmst\b|ma so thue|tax code|'
    r'ma gd|ma giao dich|so tham chieu|ma tham chieu|ma don|so hd|so hoa don|so phieu|so ct|ky hieu|mau so|'
    r'diem\b|tich luy|tich diem|point|'
    r'\bphi\b|phi giao dich|phi dich vu|\bfee\b|\bvat\b|thue gtgt|tien thue|thue suat|'
    r'so luong|tong so luong|tong sl|\bsl\b|\bqty\b|so lit|don gia|\bdg\b|'
    r'tai khoan|\bstk\b|so the|the khach hang|\bvisa\b|master|\bid\b|kwh|chi so',
  );

  static final _inclVat = RegExp(r'(da|bao)?\s?gom\s?(vat|thue)|incl\.?\s?vat|\(-?\s?vat\)|\(vat\)|vat incl');

  // ------------------------------------------------------------------ Nhận dạng loại chứng từ

  static const _kindKeys = <ReceiptKind, List<String>>{
    ReceiptKind.bankTransfer: [
      'vietcombank',
      'vcb',
      'techcombank',
      'tcb',
      'bidv',
      'vietinbank',
      'agribank',
      'mbbank',
      'mb bank',
      'tpbank',
      'vpbank',
      'acb',
      'sacombank',
      'hdbank',
      'vib',
      'shb',
      'ocb',
      'msb',
      'seabank',
      'eximbank',
      'lpbank',
      'nam a bank',
      'bac a bank',
      'abbank',
      'pvcombank',
      'kienlongbank',
      'cake',
      'timo',
      'vikki',
      'ngan hang',
      'chuyen tien',
      'chuyen khoan',
      'so tham chieu',
      'nguoi nhan',
      'nguoi huong',
      'thu huong',
      'tai khoan nhan',
      'noi dung',
      'napas',
      'giao dich thanh cong',
      'xin thong bao',
      'so tien gd',
      'so du cuoi',
      'bien dong so du',
      'thoi gian giao dich',
    ],
    ReceiptKind.eWallet: ['momo', 'zalopay', 'shopeepay', 'vnpay', 'viettel money', 'vnpt money', 'moca', 'payoo', 'vi dien tu'],
    ReceiptKind.retail: [
      'hoa don ban hang',
      'phieu thanh toan',
      'sieu thi',
      'mart',
      'circle k',
      'gs25',
      '7-eleven',
      'familymart',
      'bach hoa xanh',
      'coop',
      'co.op',
      'winmart',
      'vinmart',
      'lotte',
      'aeon',
      'emart',
      'big c',
      'go!',
      'mega market',
      'tien khach dua',
      'tien thua',
      'ma vach',
      'quay',
      'thu ngan',
      'nvbh',
    ],
    ReceiptKind.foodDrink: [
      'ban so',
      'ban:',
      'phuc vu',
      'order',
      'tra sua',
      'cafe',
      'coffee',
      'ca phe',
      'nha hang',
      'quan an',
      'lau',
      'nuong',
      'bia',
      'highlands',
      'phuc long',
      'starbucks',
      'katinat',
      'the coffee house',
      'trung nguyen',
      'gong cha',
      'tocotoco',
      'phe la',
      'service charge',
      'phi phuc vu',
      'so khach',
    ],
    ReceiptKind.eInvoice: [
      'hoa don gia tri gia tang',
      'hoa don dien tu',
      'ma so thue',
      'ky hieu',
      'mau so',
      'tien thue gtgt',
      'cong tien hang',
      'bang chu',
      'viet bang chu',
      'ma tra cuu',
      'tra cuu hoa don',
    ],
    ReceiptKind.utility: [
      'evn',
      'dien luc',
      'tien dien',
      'kwh',
      'chi so',
      'nuoc sach',
      'cap nuoc',
      'tien nuoc',
      'ky hoa don',
      'viettel',
      'vnpt',
      'fpt telecom',
      'cuoc vien thong',
      'cuoc internet',
      'truyen hinh',
    ],
    ReceiptKind.rideFood: [
      'grab',
      'xanh sm',
      'gojek',
      'be group',
      'shopeefood',
      'baemin',
      'grabfood',
      'gia cuoc',
      'cuoc phi',
      'phi giao hang',
      'diem don',
      'diem den',
      'quang duong',
    ],
    ReceiptKind.fuel: ['xang', 'ron 95', 'ron95', 'e5', 'dau do', 'diesel', 'petrolimex', 'pvoil', 'cua hang xang dau', 'so lit', 'lit'],
  };

  static final _bankStruct = RegExp(r'so tien gd|so du cuoi|xin thong bao|bien dong so du|\bsd tk\b');
  static final _walletBrand = RegExp(r'\bmomo\b|zalopay|shopeepay|vnpay|viettel money|vnpt money|\bmoca\b');

  static ReceiptKind _detectKind(String folded) {
    // Thông báo biến động ngân hàng (cấu trúc nhãn) thắng tên ví trong nội dung; còn lại tên ví là dấu hiệu chắc chắn
    if (_bankStruct.hasMatch(folded)) return ReceiptKind.bankTransfer;
    if (_walletBrand.hasMatch(folded)) return ReceiptKind.eWallet;
    var best = ReceiptKind.generic;
    var bestScore = 0;
    _kindKeys.forEach((kind, keys) {
      var score = 0;
      for (final k in keys) {
        if (folded.contains(k)) score += k.length > 6 ? 2 : 1;
      }
      if (score > bestScore) {
        bestScore = score;
        best = kind;
      }
    });
    return bestScore >= 2 ? best : ReceiptKind.generic;
  }

  // ------------------------------------------------------------------ Gợi ý danh mục

  static const _categoryKeys = <String, List<String>>{
    'Cà phê': ['cafe', 'coffee', 'ca phe', 'highlands', 'phuc long', 'starbucks', 'katinat', 'trung nguyen', 'phe la', 'cong ca phe'],
    'Đi chợ': [
      'winmart',
      'vinmart',
      'coopmart',
      'co.op',
      'bach hoa xanh',
      'circle k',
      'gs25',
      '7-eleven',
      'familymart',
      'ministop',
      'lotte mart',
      'aeon',
      'emart',
      'big c',
      'go!',
      'mega market',
      'sieu thi',
      'cho ',
    ],
    'Xăng xe': ['xang', 'ron 95', 'ron95', 'petrolimex', 'pvoil', 'diesel', 'dau do'],
    'Điện': ['evn', 'dien luc', 'tien dien', 'kwh'],
    'Nước': ['nuoc sach', 'cap nuoc', 'tien nuoc', 'sawaco'],
    'Internet': ['fpt telecom', 'viettel', 'vnpt', 'internet', 'cuoc vien thong'],
    'Taxi/Grab': ['grab', 'xanh sm', 'gojek', 'taxi', 'mai linh', 'vinasun', 'gia cuoc'],
    'Thuốc': ['nha thuoc', 'pharmacity', 'long chau', 'an khang', 'duoc pham'],
    'Phim ảnh': ['cgv', 'lotte cinema', 'galaxy cinema', 'bhd', 'beta cinemas', 've xem phim'],
    'Quần áo': ['uniqlo', 'zara', 'h&m', 'canifa', 'thoi trang', 'quan ao'],
    'Ăn uống': [
      'tra sua',
      'gong cha',
      'tocotoco',
      'nha hang',
      'quan an',
      'com ',
      'pho ',
      'bun ',
      'lau',
      'nuong',
      'kfc',
      'lotteria',
      'jollibee',
      'mcdonald',
      'pizza',
      'shopeefood',
      'baemin',
      'grabfood',
      'banh mi',
    ],
  };

  static String? _categoryHint(String folded, ReceiptKind kind, {String head = ''}) {
    // Phần đầu chứng từ (tên cửa hàng / dịch vụ) quyết định trước, rồi mới tới toàn bộ nội dung (tên món hàng…)
    for (final text in [head, folded]) {
      if (text.isEmpty) continue;
      for (final e in _categoryKeys.entries) {
        for (final k in e.value) {
          if (text.contains(k)) return e.key;
        }
      }
    }
    return switch (kind) {
      ReceiptKind.fuel => 'Xăng xe',
      ReceiptKind.retail => 'Đi chợ',
      ReceiptKind.foodDrink => 'Ăn uống',
      _ => null,
    };
  }

  // ------------------------------------------------------------------ Số tiền bằng chữ

  static const _digitWords = {'khong': 0, 'mot': 1, 'hai': 2, 'ba': 3, 'bon': 4, 'tu': 4, 'nam': 5, 'lam': 5, 'sau': 6, 'bay': 7, 'tam': 8, 'chin': 9};

  /// "Sáu mươi nghìn đồng" → 60000. Trả null nếu không đọc được.
  static double? wordsToAmount(String text) {
    final words = fold(text).replaceAll(RegExp(r'[^a-z ]'), ' ').split(' ').where((w) => w.isNotEmpty).toList();
    var total = 0.0, group = 0.0, cur = 0.0;
    var any = false;
    for (var i = 0; i < words.length; i++) {
      final w = words[i];
      final d = _digitWords[w];
      if (d != null) {
        cur = cur * 1 + d; // chữ số đơn vị (hoặc hàng chục khi đứng trước "muoi")
        any = true;
      } else if (w == 'muoi' || w == 'chuc') {
        // "mười" (10) khi đứng đầu cụm, "mươi" (×10) khi sau một chữ số
        cur = cur == 0 ? 10 : cur * 10;
        any = true;
      } else if (w == 'tram') {
        group += (cur == 0 ? 1 : cur) * 100;
        cur = 0;
        any = true;
      } else if (w == 'linh' || w == 'le') {
        continue;
      } else if (w == 'nghin' || w == 'ngan') {
        total += (group + cur == 0 ? 1 : group + cur) * 1000;
        group = 0;
        cur = 0;
        any = true;
      } else if (w == 'trieu') {
        total += (group + cur == 0 ? 1 : group + cur) * 1000000;
        group = 0;
        cur = 0;
        any = true;
      } else if (w == 'ty') {
        total = (total + group + cur == 0 ? 1 : total + group + cur) * 1000000000;
        group = 0;
        cur = 0;
        any = true;
      } else if (any && (w == 'dong' || w == 'vnd' || w == 'chan')) {
        break;
      }
    }
    final v = total + group + cur;
    return any && v >= 1000 ? v : null;
  }

  // ------------------------------------------------------------------ Ngày giờ

  static final _dmy = RegExp(r'(\d{1,2})\s?[/.-]\s?(\d{1,2})\s?[/.-]\s?(\d{4}|\d{2})(?!\d)');
  static final _ymd = RegExp(r'(?<![\d\w])(\d{4})[/-](\d{1,2})[/-](\d{1,2})(?!\d)');
  static final _words = RegExp(r'ngay\s*(\d{1,2})\s*thang\s*(\d{1,2})\s*nam\s*(\d{4})');
  static final _hm = RegExp(r'(?<![\d,/]|\d\.)(\d{1,2})[:h](\d{2})(?::(\d{2}))?(?![\d,/]|\.\d)');
  static final _timeOnly = RegExp(r'^\s*\d{1,2}[:h]\d{2}(:\d{2})?\s*$');
  static final _dateOnly = RegExp(r'^\s*\d{1,2}\s?[/.-]\s?\d{1,2}\s?[/.-]\s?\d{2,4}\s*$');

  /// Nhãn chỉ đúng thời điểm giao dịch.
  static final _txDateLabel = RegExp(
    r'thoi gian giao dich|ngay giao dich|thoi gian gd|ngay gd|transaction (date|time)|thoi gian thanh toan|ngay thanh toan|'
    r'thoi gian chuyen|ngay chuyen|ngay ban|ngay mua|ngay hoa don|ngay lap|\bluc\b',
  );

  /// Ngày KHÔNG phải ngày giao dịch (hạn, ngày in, kỳ, ngày sinh…).
  static final _dateForbidden = RegExp(
    r'han thanh toan|han dong|han chot|het han|ngay in|in luc|ngay sinh|ky hoa don|ky thanh toan|tu ngay|den ngay|due\b|expir|ngay cap|hieu luc|bao hanh',
  );

  /// Mọi bộ (ngày, tháng, năm) đọc được trong đoạn — chỉ bắt đầu ở đầu một số, không dính chữ (mã tham chiếu).
  static Iterable<(int, int, int)> _dateParts(String line, String folded) sync* {
    final c = _words.firstMatch(folded);
    if (c != null) yield (int.parse(c[3]!), int.parse(c[2]!), int.parse(c[1]!));
    for (final b in _ymd.allMatches(line)) {
      yield (int.parse(b[1]!), int.parse(b[2]!), int.parse(b[3]!));
    }
    for (var i = 0; i < line.length; i++) {
      if (i > 0 && RegExp(r'[\dA-Za-z]').hasMatch(line[i - 1])) continue;
      final a = _dmy.matchAsPrefix(line, i);
      if (a == null) continue;
      var y = int.parse(a[3]!);
      if (y < 100) y += 2000;
      yield (y, int.parse(a[2]!), int.parse(a[1]!));
    }
  }

  static int _dateRank(String raw, String f) {
    if (_dateForbidden.hasMatch(f) || _refLabel.hasMatch(f)) return -1;
    if (_txDateLabel.hasMatch(f)) return 100;
    if (RegExp(r'ngay|thoi gian|date|time').hasMatch(f)) return 60;
    if (RegExp(r'hom nay|hom qua').hasMatch(f)) return 20;
    final letters = RegExp(r'[a-z]').allMatches(f.replaceAll(RegExp(r'\d{1,2}[:h]\d{2}'), '')).length;
    return letters < 3 ? 30 : 40;
  }

  /// Ngày giờ giao dịch: chọn ứng viên có nhãn mạnh nhất; giờ trên cùng đoạn, rồi đoạn kề chỉ chứa giờ
  /// (không lấy dòng đầu ảnh = giờ thanh trạng thái). Trả (thời điểm, có giờ thật).
  static (DateTime, bool)? _findDate(List<String> lines, DateTime now, {bool firstIsTop = true}) {
    (DateTime, bool)? best;
    var bestRank = -1;
    for (var i = 0; i < lines.length; i++) {
      final line = lines[i];
      final f = fold(line);
      final rank = _dateRank(line, f);
      if (rank <= bestRank) continue;
      for (final (y, m, d) in _dateParts(line, f)) {
        if (m < 1 || m > 12 || d < 1 || d > 31 || y < 2000 || y > now.year + 1) continue;
        final day = DateTime(y, m, d);
        if (day.month != m || day.day != d || day.isAfter(now.add(const Duration(days: 2)))) continue; // 31/02 → loại
        (int, int, int)? hms;
        // Mẫu giờ cần ':' / 'h' và không dính '/', '.', ',' nên không lẫn với ngày hay số tiền
        final cands = [
          line,
          if (i + 1 < lines.length && _timeOnly.hasMatch(lines[i + 1])) lines[i + 1],
          if (i > 0 && (i > 1 || !firstIsTop) && _timeOnly.hasMatch(lines[i - 1])) lines[i - 1],
        ];
        for (final l in cands) {
          final t = _hm.firstMatch(l);
          if (t == null) continue;
          final hh = int.parse(t[1]!), mm = int.parse(t[2]!), ss = int.tryParse(t[3] ?? '') ?? 0;
          if (hh < 24 && mm < 60 && ss < 60) {
            hms = (hh, mm, ss);
            break;
          }
        }
        best = hms == null ? (day, false) : (DateTime(y, m, d, hms.$1, hms.$2, hms.$3), true);
        bestRank = rank;
        break;
      }
    }
    return best;
  }

  // ------------------------------------------------------------------ Trường dạng "Nhãn: giá trị"

  /// Đầu một dòng nhãn khác (dừng đọc nội dung nhiều dòng).
  static final _labelStart = RegExp(
    r'^(so tien|so du|sd\b|ma |so tham chieu|tham chieu|ref\b|trace|thoi gian|ngay|tai khoan|tk\b|stk|phi\b|fee|nguoi |den\b|tu\b|tai\b|'
    r'ngan hang|noi dung|loi nhan|ghi chu|dien giai|trang thai|loai giao dich|kenh|ve trang chu|giao dich moi|chia se|luu anh|tai anh|'
    r'so giao dich|description|amount|balance|status|don vi|xin thong bao|quy khach|hom nay|hom qua)',
  );

  static bool _isLabelLine(String raw) {
    final f = fold(raw);
    if (_labelStart.hasMatch(f)) return true;
    final colon = f.indexOf(':');
    if (colon > 0 && colon <= 30 && !RegExp(r'\d').hasMatch(f.substring(0, colon)) && f.substring(0, colon).split(' ').length <= 5) return true;
    return _timeOnly.hasMatch(raw) || _dateOnly.hasMatch(raw);
  }

  /// Giá trị sau nhãn ("Nội dung: ABC" hoặc nhãn một dòng, giá trị dòng dưới). [more] = số dòng nối tiếp tối đa.
  /// Trả (giá trị, chỉ số các dòng giá trị).
  static (String, Set<int>)? _fieldAt(List<String> lines, List<String> labels, {int more = 0}) {
    for (var i = 0; i < lines.length; i++) {
      final f = fold(lines[i]);
      for (final l in labels) {
        if (!f.startsWith(l)) continue;
        final raw = lines[i];
        final colon = raw.indexOf(':');
        final after = colon >= 0 ? raw.substring(colon + 1).trim() : raw.substring(raw.length.clamp(0, l.length)).trim();
        var j = i;
        var value = after;
        final idx = <int>{};
        if (value.isEmpty && i + 1 < lines.length && !_isLabelLine(lines[i + 1])) {
          j = i + 1;
          value = lines[j].trim();
          idx.add(j);
        } else if (value.isNotEmpty) {
          idx.add(i);
        }
        if (value.isEmpty) continue;
        for (var k = 0; k < more && j + 1 < lines.length && !_isLabelLine(lines[j + 1]); k++) {
          j++;
          value = '$value ${lines[j].trim()}';
          idx.add(j);
        }
        if (value.length <= 200) return (value, idx);
      }
    }
    return null;
  }

  static String? _field(List<String> lines, List<String> labels) => _fieldAt(lines, labels)?.$1;

  static const _noteLabels = ['noi dung', 'loi nhan', 'ghi chu', 'dien giai', 'description', 'message', 'memo', 'nd:'];
  static const _refLabels = ['ma giao dich', 'ma gd', 'so tham chieu', 'ma tham chieu', 'ref', 'trace', 'so giao dich'];
  static final _refLabel = RegExp(r'ma giao dich|ma gd\b|so tham chieu|ma tham chieu|\bref\b|trace|so giao dich');
  static const _payeeLabels = [
    'den:',
    'den tai khoan',
    'nguoi nhan',
    'ten nguoi nhan',
    'nguoi thu huong',
    'ten nguoi thu huong',
    'tai khoan nhan',
    'chuyen den',
    'beneficiary',
    'to:',
    'nguoi huong',
  ];
  static const _payerLabels = ['tu:', 'nguoi chuyen', 'ten nguoi chuyen', 'tu tai khoan', 'from:'];

  static final _headerWords = RegExp(
    r'hoa don|phieu|bill|receipt|welcome|xin chao|cam on|giao dich|thanh cong|chuyen tien|ngay|so:|so hd|lien|ban hang|tam tinh',
  );

  /// Tên nơi bán: dòng đầu có nhiều chữ cái, không phải tiêu đề / ngày / số.
  static String? _merchant(List<String> lines) {
    for (final l in lines.take(6)) {
      final f = fold(l);
      final letters = RegExp(r'[a-z]').allMatches(f).length;
      if (letters < 3 || letters < f.length * 0.5 || _headerWords.hasMatch(f) || RegExp(r'\d{3,}').hasMatch(f)) continue;
      return l.trim();
    }
    return null;
  }

  /// Vài dòng đầu (thường là tên cửa hàng / dịch vụ) + các dòng "Dịch vụ:", "Cửa hàng:", "Đơn vị:".
  static String _head(List<String> lines) {
    final picked = [
      ...lines.take(3),
      for (final l in lines)
        if (RegExp(r'^(dich vu|cua hang|don vi|merchant|noi thanh toan|thanh toan cho)').hasMatch(fold(l))) l,
    ];
    return fold(picked.join(' '));
  }

  // ------------------------------------------------------------------ Tách đoạn nhãn trong một dòng

  /// Nhãn mở đầu một vai trò mới giữa dòng (chỉ cắt khi phía trước đã có chữ số — "Tổng số tiền" không bị cắt).
  static final _splitLabels = RegExp(
    r'so tien gd|so tien giao dich|so tien|so du|\bsd\b|\bgd\s?:|\bps\s?:|ma gd|ma giao dich|so tham chieu|\bref\b|noi dung|\bnd\s?:|thoi gian|\bluc\b|phi giao dich|available balance',
  );

  static List<String> _spans(String raw) {
    final f = _foldKeep(raw);
    if (f.length != raw.length) return [raw];
    final cuts = <int>[];
    for (final m in _splitLabels.allMatches(f)) {
      final i = m.start;
      if (i == 0 || RegExp(r'[a-z0-9]').hasMatch(f[i - 1])) continue;
      if (!RegExp(r'\d').hasMatch(f.substring(cuts.isEmpty ? 0 : cuts.last, i))) continue;
      cuts.add(i);
    }
    if (cuts.isEmpty) return [raw];
    final out = <String>[];
    var from = 0;
    for (final c in cuts) {
      out.add(raw.substring(from, c).trim());
      from = c;
    }
    out.add(raw.substring(from).trim());
    return out..removeWhere((s) => s.isEmpty);
  }

  // ------------------------------------------------------------------ Vai trò số

  /// Đoạn có nhãn này → số trong đoạn KHÔNG BAO GIỜ là số tiền giao dịch (trừ số có dấu +/- gắn trực tiếp).
  static final _noAmount = RegExp(
    r'so du|\bsd\b|balance|tai khoan|\btk\b|\bstk\b|so the\b|^the\s?:|\bcard\b|ma gd|ma giao dich|so tham chieu|ma tham chieu|\bref\b|trace|ma don|ma hd\b|so hd\b|'
    r'so hoa don|\botp\b|ma xac thuc|hotline|dien thoai|\bsdt\b|\bdt\b|\btel\b|\bfax\b|\bmst\b|ma so thue|tax code|ma tra cuu|don vi thu huong|so giao dich',
  );

  // Ngoại tệ: "12.34 USD", "$12.34", "1.234,56 EUR"
  static const _fxUnits = r'usd|eur|jpy|gbp|sgd|thb|krw|cny|aud|cad|\$|€|¥|£';
  static final _fxAfter = RegExp('([+-]\\s?)?(\\d[\\d.,]*\\d|\\d)\\s?($_fxUnits)(?![a-z])', caseSensitive: false);
  static final _fxBefore = RegExp('($_fxUnits)\\s?([+-]\\s?)?(\\d[\\d.,]*\\d|\\d)', caseSensitive: false);
  static const _fxCode = {r'$': 'USD', '€': 'EUR', '¥': 'JPY', '£': 'GBP'};

  /// Số ngoại tệ có phần thập phân. null = không đọc chắc được dấu thập phân.
  static double? parseForeign(String s, String code) {
    final noDecimals = code == 'JPY' || code == 'KRW';
    final dots = '.'.allMatches(s).length, commas = ','.allMatches(s).length;
    String norm;
    if (dots > 0 && commas > 0) {
      final dec = s.lastIndexOf('.') > s.lastIndexOf(',') ? '.' : ',';
      final grp = dec == '.' ? ',' : '.';
      norm = s.replaceAll(grp, '').replaceAll(dec, '.');
    } else if (dots + commas == 0) {
      norm = s;
    } else {
      final sep = dots > 0 ? '.' : ',';
      final tail = s.substring(s.lastIndexOf(sep) + 1);
      if ((dots + commas) > 1) {
        if (tail.length != 3) return null;
        norm = s.replaceAll(sep, '');
      } else if (noDecimals) {
        if (tail.length != 3) return null;
        norm = s.replaceAll(sep, '');
      } else if (tail.length <= 2) {
        norm = s.replaceAll(sep, '.');
      } else {
        return null; // "1.234 USD": nghìn hay thập phân? → không đoán
      }
    }
    final v = double.tryParse(norm);
    return v == null || !v.isFinite || v <= 0 ? null : v;
  }

  // ------------------------------------------------------------------ Chiều tiền & trạng thái

  static final _inRe = RegExp(
    r'nhan tien|ban da nhan|ban nhan duoc|da nhan duoc|nhan duoc tien|nhan chuyen khoan|tien ve|tien vao|ghi co|\bcredit\b|received|so tien nhan|\bps co\b',
  );
  static final _outRe = RegExp(
    r'chuyen tien thanh cong|chuyen khoan thanh cong|ban da chuyen|da chuyen tien|thanh toan thanh cong|da thanh toan|\bdebit\b|ghi no|tien ra|'
    r'so tien chuyen|paid to|sent to|giao dich thanh toan|\bps no\b',
  );
  static final _failedRe = RegExp(r'that bai|khong thanh cong|\bfailed\b|bi tu choi|da huy|huy giao dich|\bcancel+ed\b|\bdeclined\b');
  static final _pendingRe = RegExp(r'dang xu ly|cho xu ly|\bpending\b|\bprocessing\b|cho duyet|dang cho');
  static final _unpaidRe = RegExp(
    r'chua thanh toan|cho thanh toan|quet ma de thanh toan|quet ma qr de thanh toan|scan to pay|yeu cau thanh toan|thanh toan khi nhan hang|\bunpaid\b',
  );
  static final _refundRe = RegExp(r'hoan tien|hoan tra|\brefund|dao giao dich|\breversal|tra lai tien');
  static final _walletMoveRe = RegExp(r'nap tien vao vi|nap vi\b|nap tien tu|rut tien ve|rut tien tu vi|rut tien mat|rut tien atm');
  static const _purchaseKinds = {ReceiptKind.retail, ReceiptKind.foodDrink, ReceiptKind.eInvoice, ReceiptKind.utility, ReceiptKind.rideFood, ReceiptKind.fuel};

  // ------------------------------------------------------------------ Tách nhiều giao dịch

  static final _cardHeader = RegExp(r'xin thong bao|thong bao bien dong|bien dong so du|bien dong tai khoan');
  static final _txTimeAnchor = RegExp(r'^(thoi gian giao dich|ngay giao dich)');
  static final _amountAnchor = RegExp(r'^(so tien gd|so tien giao dich)');
  static final _signedAmountLine = RegExp(r'(^|\s)[+-]\s?\d{1,3}(?:[.,]\s?\d{3})+\s*(vnd|vnđ|đ|d|₫)?\s*$', caseSensitive: false);

  /// Ranh giới các thẻ giao dịch (chỉ số dòng bắt đầu mỗi phần), hoặc null nếu chỉ một giao dịch.
  static List<int>? _cardStarts(List<String> lines) {
    final folded = [for (final l in lines) fold(l)];
    for (final anchor in [_cardHeader, _txTimeAnchor, _amountAnchor]) {
      final idx = [
        for (var i = 0; i < lines.length; i++)
          if (anchor.hasMatch(folded[i])) i,
      ];
      if (idx.length < 2) continue;
      final starts = <int>[0];
      for (var k = 1; k < idx.length; k++) {
        var s = idx[k];
        // Lùi qua tiêu đề nhóm ngày / giờ thông báo / tên ngân hàng đứng ngay trên thẻ
        for (var back = 0; back < 3 && s - 1 > idx[k - 1]; back++) {
          final p = lines[s - 1];
          final pf = folded[s - 1];
          final headerish =
              _timeOnly.hasMatch(p) ||
              _dateOnly.hasMatch(p) ||
              RegExp(r'^(hom nay|hom qua)').hasMatch(pf) ||
              (anchor != _cardHeader && _cardHeader.hasMatch(pf)) ||
              (anchor != _cardHeader && !pf.contains(':') && !RegExp(r'\d').hasMatch(pf) && pf.split(' ').length <= 3);
          if (!headerish) break;
          s--;
        }
        starts.add(s);
      }
      return starts;
    }
    return null;
  }

  /// Danh sách lịch sử giao dịch (mỗi giao dịch kết thúc bằng một dòng số tiền có dấu, không có nhãn số tiền).
  static List<int>? _historyEnds(List<String> lines) {
    final folded = fold(lines.join(' '));
    if (RegExp(r'tong |tong:|so tien gd|so tien giao dich|so tien:').hasMatch(folded)) return null;
    final ends = [
      for (var i = 0; i < lines.length; i++)
        if (_signedAmountLine.hasMatch(lines[i]) && !RegExp(r'giam|voucher|khuyen mai|chiet khau|uu dai|discount').hasMatch(fold(lines[i]))) i,
    ];
    return ends.length >= 2 ? ends : null;
  }

  // ------------------------------------------------------------------ Đọc

  static int _keyScore(String f, ReceiptKind kind) {
    var best = 0;
    for (final k in _finalTotal) {
      if (f.contains(k)) {
        best = 150;
        break;
      }
    }
    if (best == 0) {
      for (final k in _total) {
        if (f.contains(k)) {
          best = 110;
          break;
        }
      }
    }
    if (best < 120 && (kind == ReceiptKind.bankTransfer || kind == ReceiptKind.eWallet)) {
      for (final k in _transfer) {
        if (f.contains(k)) {
          best = 140;
          break;
        }
      }
    }
    if (best == 0) {
      for (final k in _subtotal) {
        if (f.contains(k)) {
          // Đổ xăng: "Thành tiền" chính là tổng
          best = kind == ReceiptKind.fuel ? 130 : 45;
          break;
        }
      }
    }
    return best;
  }

  static ReceiptInfo read(String text, {DateTime? now}) {
    final today = now ?? DateTime.now();
    final norm = normalize(text);
    if (norm.trim().isEmpty) return ReceiptInfo(amount: null, candidates: const [], rawText: text);
    final lines = <String>[
      for (final l in norm.split('\n'))
        if (l.trim().isNotEmpty) ..._spans(l.trim()),
    ];

    // Nhiều thẻ thông báo / danh sách lịch sử → đọc từng phần
    final starts = _cardStarts(lines);
    List<List<String>>? parts;
    if (starts != null) {
      parts = [for (var k = 0; k < starts.length; k++) lines.sublist(starts[k], k + 1 < starts.length ? starts[k + 1] : lines.length)];
    } else {
      final ends = _historyEnds(lines);
      if (ends != null) {
        parts = [];
        var from = 0;
        for (final e in ends) {
          parts.add(lines.sublist(from, e + 1));
          from = e + 1;
        }
        if (from < lines.length && parts.isNotEmpty) parts.last = [...parts.last, ...lines.sublist(from)];
      }
    }
    if (parts == null || parts.length < 2) return _readPart(lines, today).copyWith(rawText: text);

    final docs = <ReceiptInfo>[];
    var missing = 0;
    (DateTime, bool)? lastDate;
    for (var k = 0; k < parts.length; k++) {
      var r = _readPart(parts[k], today, firstIsTop: k == 0, fallbackDate: lastDate, history: starts == null);
      if (r.date != null) lastDate = (r.date!, r.hasTime);
      if (r.amount == null) {
        missing++;
      } else {
        docs.add(r);
      }
    }
    if (docs.isEmpty) return _readPart(parts.first, today).copyWith(rawText: text, incomplete: missing);
    return docs.first.copyWith(rawText: text, documents: docs.length > 1 ? docs : const [], incomplete: missing);
  }

  static ReceiptInfo _readPart(List<String> lines, DateTime today, {bool firstIsTop = true, (DateTime, bool)? fallbackDate, bool history = false}) {
    // Nội dung (có thể nhiều dòng) — tách ra để tên ví / thương hiệu trong lời nhắn không làm sai loại chứng từ
    final noteHit = _fieldAt(lines, _noteLabels, more: 2);
    final detectText = fold(
      [
        for (var i = 0; i < lines.length; i++)
          if (!(noteHit?.$2.contains(i) ?? false)) lines[i],
      ].join(' '),
    );
    final folded = fold(lines.join(' '));
    final kind = _detectKind(detectText);
    final transferLike = kind == ReceiptKind.bankTransfer || kind == ReceiptKind.eWallet;

    final scores = <double, int>{};
    final signs = <double, String>{};
    final spanOf = <double, String>{};
    final fx = <double, String>{};
    var carry = 0, carryLeft = 0;
    var blockNext = false;
    var firstUnitAmount = true;
    double? words;

    void put(double value, int score, String sign, String f, String? code) {
      final prev = scores[value];
      if (prev == null || score > prev) {
        scores[value] = score;
        spanOf[value] = f;
        if (sign.isNotEmpty) signs[value] = sign;
        if (code != null) fx[value] = code;
      }
    }

    for (var li = 0; li < lines.length; li++) {
      final raw = lines[li];
      final f = fold(raw);

      // Số tiền bằng chữ: dùng để xác nhận tổng tiền
      if (words == null && (f.contains('bang chu') || RegExp(r'(nghin|ngan|trieu|tram).*dong').hasMatch(f))) {
        words = wordsToAmount(f.contains(':') ? f.substring(f.indexOf(':') + 1) : f);
      }

      // Số dư / số tài khoản / mã giao dịch / điện thoại: không bao giờ là số tiền (nhãn ở dòng trên → chặn cả dòng dưới)
      final forbidden = _noAmount.hasMatch(f) || blockNext;
      final wasBlocked = blockNext;
      blockNext = false;

      var cleaned = _fixDigits(raw).replaceAll(_dateRe, ' ').replaceAll(_timeRe, ' ').replaceAll(_phoneRe, ' ').replaceAll(_accountNumRe, ' ');
      // "Tổng cộng (đã gồm VAT)" là dòng tổng, không phải dòng thuế
      final negative = _negative.hasMatch(f.replaceAll(_inclVat, ' '));
      final key = _keyScore(f, kind);
      // Dòng vừa có từ khoá tổng vừa có từ phủ định (vd "Tổng tiền đã giảm", "Tổng số lượng") → không phải tổng
      final lineBonus = negative ? (key >= 150 && !RegExp(r'giam|so luong|\bsl\b|diem').hasMatch(f) ? key - 40 : -80) : key;
      final effective = lineBonus != 0 ? lineBonus : carry;
      var matched = false;

      // Ngoại tệ trước (để "12.34 USD" không bị đọc thành 1.234 đồng)
      for (final (re, numG, unitG, signG) in [(_fxAfter, 2, 3, 1), (_fxBefore, 3, 1, 2)]) {
        for (final m in re.allMatches(cleaned)) {
          final unit = m[unitG]!.toUpperCase();
          final code = _fxCode[unit] ?? unit;
          final v = parseForeign(m[numG]!, code);
          cleaned = cleaned.replaceFirst(m[0]!, ' ');
          if (v == null) continue;
          final sign = (m[signG] ?? '').trim();
          if (forbidden && sign.isEmpty) continue;
          matched = true;
          put(v, (forbidden ? 110 : effective) + 35 + (sign.isNotEmpty && transferLike ? 30 : 0), sign, f, code);
        }
      }

      for (final m in _numRe.allMatches(cleaned)) {
        final sign = (m[1] ?? '').trim();
        final rawNum = m[2] ?? '';
        final unit = (m[3] ?? '').toLowerCase();
        final hasGrouping = RegExp(r'[.,\s]\d{3}').hasMatch(rawNum);
        // Phần lẻ ",50" / ".5" → bỏ; tiền Việt không có phần lẻ
        final whole = rawNum.replaceAll(RegExp(r'[.,]\d{1,2}$'), '');
        final digits = whole.replaceAll(RegExp(r'[.,\s]'), '');
        final parsed = double.tryParse(digits);
        if (parsed == null || !parsed.isFinite) continue;
        final value = unit == 'k' ? parsed * 1000 : parsed;
        if (value <= 0) continue;
        // Đoạn số dư / mã / tài khoản: chỉ nhận số có dấu +/- gắn trực tiếp (vd "SD TK 0071 +2,000,000VND")
        // (dấu phải đứng sau khoảng trắng / đầu dòng — "26-778899" là gạch nối trong mã, không phải số âm)
        final signOk = sign.isNotEmpty && (m.start == 0 || RegExp(r'[\s:]').hasMatch(cleaned[m.start - 1]));
        if (forbidden && (!signOk || wasBlocked || !(hasGrouping || unit.isNotEmpty))) continue;
        final strong = forbidden ? 110 : effective;

        // Tiền nhỏ (< 1.000) chỉ khi có đơn vị và nhãn số tiền rõ; tiền rất lớn chỉ khi có phân tách nhóm + đơn vị / nhãn
        if (value < 1000 && !(unit.isNotEmpty && unit != 'k' && strong >= 100)) continue;
        if (value > 500000000 && !(hasGrouping && (unit.isNotEmpty || strong >= 100) && value <= 1e12)) continue;
        // Năm 1990–2100 đứng một mình
        if (!hasGrouping && unit.isEmpty && value >= 1990 && value <= 2100) continue;
        // Số 6–9 chữ số không phân tách, không đơn vị: dễ là mã → chỉ giữ khi dòng có từ khoá tổng
        if (!hasGrouping && unit.isEmpty && digits.length >= 6 && strong <= 0) continue;
        // Số không phân tách, dính chữ (mã vạch, mã hàng) → bỏ
        if (!hasGrouping && digits.length >= 8) continue;

        matched = true;
        var score = strong;
        if (hasGrouping) score += 25;
        if (unit.isNotEmpty) score += 35;
        if (sign.isNotEmpty && transferLike) score += 30;
        // Biên lai chuyển khoản: số tiền có đơn vị đầu tiên (chữ to ở đầu) thường là số tiền giao dịch
        if (transferLike && unit.isNotEmpty && firstUnitAmount && !negative && !forbidden) {
          score += 60;
          firstUnitAmount = false;
        }
        put(value, score, sign, f, null);
      }
      // Nhãn đứng riêng một dòng ("Số dư cuối:") → giá trị ở dòng dưới cũng bị chặn
      if (forbidden && !wasBlocked && !RegExp(r'\d').hasMatch(raw)) blockNext = true;
      // Nhãn ở dòng trên, số ở dòng dưới (OCR hay xếp lệch): chuyển điểm xuống tối đa 2 dòng
      if (!matched && lineBonus > 0 && !forbidden) {
        carry = (lineBonus * 0.7).round();
        carryLeft = 2;
      } else if (carryLeft > 1 && !matched) {
        carry = (carry * 0.7).round();
        carryLeft--;
      } else if (carryLeft > 1 && lineBonus < 0) {
        carry = (carry * 0.7).round(); // dòng chen giữa là dòng phủ định có số → vẫn chuyển tiếp cho dòng sau
        carryLeft--;
      } else {
        carry = 0;
        carryLeft = 0;
      }
    }

    final warnings = <ReceiptWarning>{};
    // Số tiền bằng chữ khớp một số trên hoá đơn → gần như chắc chắn là tổng
    if (words != null && scores.containsKey(words)) scores[words] = scores[words]! + 200;

    final statusText = detectText;
    if (_failedRe.hasMatch(statusText)) warnings.add(ReceiptWarning.failed);
    if (_pendingRe.hasMatch(statusText)) warnings.add(ReceiptWarning.pending);
    if (_unpaidRe.hasMatch(statusText)) warnings.add(ReceiptWarning.unpaid);
    if (_refundRe.hasMatch(statusText)) warnings.add(ReceiptWarning.refund);
    if (_walletMoveRe.hasMatch(statusText)) warnings.add(ReceiptWarning.walletMove);

    var dt = _findDate(lines, today, firstIsTop: firstIsTop);
    if (dt == null && history && fallbackDate != null) dt = (fallbackDate.$1, fallbackDate.$2);
    final note = noteHit?.$1 ?? (history ? _historyNote(lines) : null);
    final reference = _field(lines, _refLabels);
    final head = _head(lines);

    final sorted = scores.entries.toList()
      ..sort((a, b) {
        final c = b.value.compareTo(a.value);
        return c != 0 ? c : b.key.compareTo(a.key);
      });
    double? best = sorted.isEmpty || sorted.first.value <= 0 ? null : sorted.first.key;
    // Nhiều số điểm ngang nhau mà không có nhãn tổng / số tiền → không tự chọn số lớn nhất
    if (best != null && sorted.length > 1 && sorted[1].value == sorted.first.value && sorted.first.value < 100) {
      best = null;
      warnings.add(ReceiptWarning.ambiguousAmount);
    }
    best ??= words != null && scores.isEmpty ? words : null;
    if (best != null && words != null && words != best && sorted.first.value < 200) warnings.add(ReceiptWarning.wordsMismatch);

    // Chiều tiền: dấu gắn với số tiền đã chọn > nhãn trong đoạn của nó > từ khoá trong phần (ngoài lời nhắn)
    var direction = MoneyDirection.unknown;
    if (best != null) {
      final sign = signs[best];
      final span = spanOf[best] ?? '';
      final spanIn = RegExp(r'ghi co|\bcredit\b|tien vao|\bps co\b').hasMatch(span);
      final spanOut = RegExp(r'ghi no|\bdebit\b|tien ra|\bps no\b').hasMatch(span);
      final kwIn = _inRe.hasMatch(statusText), kwOut = _outRe.hasMatch(statusText);
      final MoneyDirection fromSign = sign == '+' ? MoneyDirection.inflow : (sign == '-' ? MoneyDirection.outflow : MoneyDirection.unknown);
      final MoneyDirection fromLabel = spanIn && !spanOut
          ? MoneyDirection.inflow
          : spanOut && !spanIn
          ? MoneyDirection.outflow
          : (kwIn && !kwOut ? MoneyDirection.inflow : (kwOut && !kwIn ? MoneyDirection.outflow : MoneyDirection.unknown));
      if (fromSign != MoneyDirection.unknown && fromLabel != MoneyDirection.unknown && fromSign != fromLabel) {
        warnings.add(ReceiptWarning.directionConflict);
      } else if (fromSign != MoneyDirection.unknown) {
        direction = fromSign;
      } else if (fromLabel != MoneyDirection.unknown) {
        direction = fromLabel;
      } else if (_purchaseKinds.contains(kind) || (kind == ReceiptKind.eWallet && !kwIn)) {
        direction = MoneyDirection.outflow; // hoá đơn mua hàng / thanh toán ví đã trả
      }
      if (warnings.contains(ReceiptWarning.walletMove) || warnings.contains(ReceiptWarning.unpaid)) direction = MoneyDirection.unknown;
    }
    final income = direction == MoneyDirection.inflow;

    return ReceiptInfo(
      amount: best,
      candidates: [for (final e in sorted.where((e) => e.value > 0).take(6)) e.key],
      rawText: lines.join('\n'),
      kind: kind,
      date: dt?.$1,
      hasTime: dt?.$2 ?? false,
      note: note,
      merchant: transferLike ? (income ? _field(lines, _payerLabels) : _field(lines, _payeeLabels)) : (history ? null : _merchant(lines)),
      categoryHint: income ? null : _categoryHint(folded, kind, head: head),
      direction: direction,
      currency: best == null ? null : fx[best],
      reference: reference,
      warnings: warnings,
    );
  }

  /// Danh sách lịch sử: mô tả = các dòng chữ của giao dịch (bỏ ngày, giờ, số tiền).
  static String? _historyNote(List<String> lines) {
    final text = [
      for (final l in lines)
        if (!_timeOnly.hasMatch(l) && !_dateOnly.hasMatch(l) && !_signedAmountLine.hasMatch(l) && RegExp(r'[A-Za-zÀ-ỹ]{2,}').hasMatch(l)) l.trim(),
    ].join(' ');
    return text.isEmpty ? null : text;
  }
}
