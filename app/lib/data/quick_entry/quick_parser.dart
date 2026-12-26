// Phân tích câu tiếng Việt thành các dòng giao dịch nháp. Dart thuần, chạy trên máy, không mạng, không AI.
//
// Nguyên tắc: điều gì không chắc (đơn vị tiền, ví, ngày, loại giao dịch) thì để trống + ghi vào [DraftLine.needs] cho người dùng
// xác nhận ở màn duyệt. Không tự tạo ví / danh mục. Không ghi câu gốc vào nhật ký.
import 'entry_draft.dart';
import 'spoken_amount.dart';
import 'vn_text.dart';

class QuickAccount {
  const QuickAccount(this.id, this.name, this.currency, {this.isCash = false});
  final String id, name, currency;
  final bool isCash;
}

class QuickCategory {
  const QuickCategory(this.id, this.name, this.type, {this.parentId});
  final String id, name;
  final int type;
  final String? parentId;
}

/// Buổi trong ngày → giờ ĐỀ XUẤT (phút từ 0h). Người dùng đổi được trong màn Nhập nhanh.
enum DayPart {
  morning('sáng', 8 * 60),
  noon('trưa', 12 * 60),
  afternoon('chiều', 16 * 60),
  evening('tối', 19 * 60),
  night('đêm', 22 * 60);

  const DayPart(this.label, this.defaultMinutes);
  final String label;
  final int defaultMinutes;

  static DayPart? of(String fold) => switch (fold) {
    'sang' => morning,
    'trua' => noon,
    'chieu' => afternoon,
    'toi' => evening,
    'dem' => night,
    _ => null,
  };
}

class QuickContext {
  const QuickContext({
    required this.now,
    required this.accounts,
    required this.categories,
    this.defaultAccountId,
    this.baseCurrency = 'VND',
    this.rules = const {},
    this.partMinutes = const {},
    this.defaultDay,
  });
  final DateTime now;

  /// Ngày cho khoản không nhắc ngày (ngày đang chọn ở lịch). null = hôm nay.
  final DateTime? defaultDay;

  /// Chỉ ví đang dùng (không gồm ví đã lưu trữ).
  final List<QuickAccount> accounts;
  final List<QuickCategory> categories;
  final String? defaultAccountId;
  final String baseCurrency;

  /// Quy tắc người dùng chủ động nhớ: cụm từ bỏ dấu → id danh mục.
  final Map<String, String> rules;
  final Map<DayPart, int> partMinutes;

  /// Không tự điền ví mặc định: ví chỉ có khi câu nhắc tới.
  QuickContext get bare => QuickContext(
    now: now,
    defaultDay: defaultDay,
    accounts: accounts,
    categories: categories,
    defaultAccountId: null,
    baseCurrency: baseCurrency,
    rules: rules,
    partMinutes: partMinutes,
  );
}

class QuickParse {
  const QuickParse(this.lines, {this.hints = const [], this.error});
  final List<DraftLine> lines;
  final List<BatchHint> hints;

  /// Vượt giới hạn: không phân tích gì (không cắt âm thầm).
  final String? error;
}

const quickMaxChars = 1000, quickMaxLines = 20;

QuickParse parseQuickEntry(String text, QuickContext c, {required String Function() newId}) {
  if (text.length > quickMaxChars) {
    return QuickParse(const [], error: 'Câu dài ${text.length} ký tự, tối đa 1.000 — hãy chia làm nhiều lượt');
  }
  if (text.trim().isEmpty) return const QuickParse([]);
  return _Parser(VnText(text), c, newId).run();
}

/// Phân tích một đoạn GIỌNG NÓI đã được chấp nhận: đọc thêm số tiền nói bằng chữ và hỏi lại các cách nói tắt, rồi dùng cùng bộ phân tích.
/// Dòng tạo ra mang nguồn [EntrySource.voice].
QuickParse parseSpokenEntry(String transcript, QuickContext c, {required String Function() newId}) {
  if (transcript.length > quickMaxChars) {
    return QuickParse(const [], error: 'Đoạn nói dài ${transcript.length} ký tự, tối đa 1.000 — hãy chia làm nhiều lượt');
  }
  if (transcript.trim().isEmpty) return const QuickParse([]);
  final s = readSpokenMoney(transcript);
  return _Parser(VnText(s.text), c, newId, spoken: s.moneys).run();
}

// ───────────────────────────────────────────────────────── Từ điển

const _brands = [
  ['BIDV'],
  ['Vietcombank', 'VCB'],
  ['Techcombank', 'TCB', 'Techcom'],
  ['VietinBank', 'Vietin'],
  ['Agribank'],
  ['MB Bank', 'MBBank', 'MB'],
  ['VPBank'],
  ['TPBank'],
  ['ACB'],
  ['Sacombank'],
  ['VIB'],
  ['SHB'],
  ['HDBank'],
  ['OCB'],
  ['MSB'],
  ['Timo'],
  ['Cake'],
  ['MoMo'],
  ['ZaloPay', 'Zalo Pay'],
  ['VNPay'],
  ['ShopeePay', 'Shopee Pay'],
  ['Viettel Money', 'ViettelPay'],
];

/// Từ chung trong tên ví, bỏ khi so khớp ("Ví MoMo" ~ "momo").
const _genericNameWords = {'vi', 'the', 'tk', 'tai', 'khoan', 'ngan', 'hang'};

/// Từ khoá → tên danh mục mặc định, ưu tiên từ trái sang. Chỉ dùng danh mục người dùng ĐANG CÓ.
const _expenseWords = <String, List<String>>{
  'cà phê|cafe|cf|trà sữa|trà đá|nước mía|sinh tố|trà chanh': ['Cà phê', 'Ăn uống'],
  'ăn sáng': ['Ăn sáng', 'Ăn uống'],
  'ăn trưa|cơm trưa': ['Ăn trưa', 'Ăn uống'],
  'phở|bún|bánh mì|cơm|xôi|miến|mì|lẩu|nhậu|bia|ăn|ăn tối|ăn vặt|trà|chè|bánh|kem|nước ngọt|gà rán|pizza': ['Ăn uống'],
  'đi chợ|siêu thị|rau|thịt|trứng|trái cây|hoa quả|gạo': ['Đi chợ', 'Ăn uống'],
  'xăng|đổ xăng|dầu xe': ['Xăng xe', 'Đi lại'],
  'gửi xe|vé xe|đỗ xe': ['Gửi xe', 'Đi lại'],
  'taxi|grab|xanh sm|xe ôm|be bike': ['Taxi/Grab', 'Đi lại'],
  'xe buýt|xe khách|vé tàu|sửa xe|rửa xe|thay nhớt': ['Đi lại'],
  'tiền nhà|thuê nhà|tiền trọ|tiền phòng': ['Tiền nhà', 'Nhà cửa'],
  'tiền điện|hoá đơn điện|điện tháng': ['Điện', 'Nhà cửa'],
  'tiền nước|hoá đơn nước|nước tháng': ['Nước', 'Nhà cửa'],
  'điện thoại|tiền điện thoại|thẻ cào|nạp thẻ|4g|5g': ['Điện thoại'],
  'internet|wifi|tiền mạng|cáp quang': ['Internet', 'Nhà cửa'],
  'quần|áo|váy|giày|dép|quần áo|túi xách': ['Quần áo', 'Mua sắm'],
  'đồ gia dụng|nồi|chảo|quạt|bát đĩa': ['Đồ gia dụng', 'Mua sắm'],
  'mua sắm|shopee|lazada|tiki': ['Mua sắm'],
  'xem phim|vé phim|phim|rạp': ['Phim ảnh', 'Giải trí'],
  'khách sạn|vé máy bay|du lịch|homestay': ['Du lịch', 'Giải trí'],
  'game|karaoke|đi chơi|giải trí': ['Giải trí'],
  'quà|quà tặng|hoa tặng': ['Quà tặng', 'Hẹn hò'],
  'thuốc|nhà thuốc': ['Thuốc', 'Sức khoẻ'],
  'khám bệnh|bệnh viện|nha khoa|khám': ['Sức khoẻ'],
  'gym|phòng gym|thể thao|bơi|sân bóng|cầu lông': ['Thể thao', 'Sức khoẻ'],
  'sách|vở|học phí|khoá học|học thêm|bút': ['Học tập'],
};
const _incomeWords = <String, List<String>>{
  'lương': ['Lương'],
  'thưởng': ['Thưởng'],
  'bán': ['Bán đồ'],
  'được tặng|lì xì|mừng tuổi|được cho': ['Được tặng'],
  'lãi|tiền lãi|cổ tức|thu nhập': ['Thu khác'],
};

const _payVerbs = [
  'mua', 'trả', 'đóng', 'tặng', 'gửi', 'phát', 'đổ', 'ăn', 'uống', 'sửa', 'thuê', 'nộp', 'thanh toán', 'biếu', 'mừng', //
];
const _incomeHead = ['nhận', 'bán', 'thu', 'được', 'lãi', 'thưởng', 'lương'];
const _incomeAny = [
  'nhận lương',
  'tiền lương',
  'lương tháng',
  'lương',
  'nhận thưởng',
  'tiền thưởng',
  'được tặng',
  'được cho',
  'được thưởng',
  'thu nhập',
  'cổ tức',
  'tiền lãi',
  'lãi tiết kiệm',
  'nhận tiền',
]; //
const _notIncome = ['lương thực', 'lương khô', 'thưởng thức', 'thu mua'];
const _debt = ['cho vay', 'vay', 'trả nợ', 'cho mượn', 'mượn', 'đòi nợ', 'thu nợ', 'ghi nợ', 'nợ'];
const _debtIn = ['thu nợ', 'đòi nợ', 'trả lại tiền'];
const _refund = ['hoàn tiền', 'được hoàn', 'hoàn lại', 'refund'];
const _split = ['chia tiền', 'chia đều', 'chia bill', 'chia hoá đơn', 'share bill'];
const _notTransfer = ['vận chuyển', 'chuyển nhà', 'chuyển phát', 'phí chuyển', 'chuyển trọ', 'chuyển đồ'];

/// Từ không mang nội dung: đoạn chỉ có những từ này thì không thành dòng.
const _fillers = {
  'tieu',
  'chi',
  'het',
  'mat',
  'ton',
  'tong',
  'cong',
  'va',
  'roi',
  'thi',
  'la',
  'da',
  'minh',
  'toi',
  'nay',
  'bang',
  'tu',
  'qua',
  'luc',
  'vao',
  'sau',
  'do',
  'xong',
  'gia',
  'khoang', //
};
const _leading = ['và', 'rồi', 'sau đó', 'thì', 'xong', 'còn', 'với', 'hết', 'là', 'tiêu', 'của'];
const _trailing = ['hết', 'mất', 'tốn', 'giá', 'là', 'lúc', 'vào', 'bằng', 'từ', 'qua', 'khoảng', 'và', 'rồi', 'của', 'hồi', 'với', 'tổng', 'sang'];

const _measure =
    r'(?:kg|g|gram|km|m|cm|ml|l|lit|cai|ly|coc|chai|lon|hop|goi|bat|to|dia|qua|con|chiec|doi|bo|ve|nguoi|phan|suat|cuon|quyen|cay|thung|tui|mon|lan|thang|ngay|gio|phut|chi|vien|bia|gia|ket|hu|bich|bao|xien)';
const _num = r'(?:\d{1,3}(?:[.,]\d{3})+(?!\d)(?:[.,]\d{1,2}(?!\d))?|\d+(?:[.,]\d+)?)';

enum _K { money, time, date, account, code }

class _Money {
  _Money(this.start, this.end, this.value, this.currency, {this.choices = const [], this.reason, this.times});
  final int start, end;
  final double? value;
  final String? currency;
  final List<double> choices;
  final String? reason;

  /// "50k x 3" → 3.
  final int? times;
}

class _Date {
  _Date(this.start, this.end, {this.day, this.part, this.reason});
  final int start, end;
  final DateTime? day;
  final DayPart? part;
  final String? reason;
}

class _Time {
  _Time(this.start, this.end, this.minutes);
  final int start, end, minutes;
}

enum _Role { none, from, to, via }

class _Mention {
  _Mention(this.start, this.end, this.label, this.ids, this.role);
  final int start, end;
  final String label;
  final List<String> ids;
  final _Role role;
}

class _Seg {
  _Seg(this.start, this.end);
  final int start, end;
}

// ───────────────────────────────────────────────────────── Bộ phân tích

class _Parser {
  _Parser(this.t, this.c, this.newId, {this.spoken}) : f = t.fold, l = t.lower, mask = List.filled(t.text.length, null);

  final VnText t;
  final QuickContext c;
  final String Function() newId;

  /// Các cụm tiền đã đọc từ lời nói; null = câu gõ (mọi nhánh riêng cho giọng nói đều tắt).
  final List<SpokenMoney>? spoken;
  final String f, l;
  final List<_K?> mask;
  final moneys = <_Money>[];
  final dates = <_Date>[];
  final times = <_Time>[];
  final mentions = <_Mention>[];
  late final DateTime today = DateTime(c.now.year, c.now.month, c.now.day);

  bool _free(int a, int b) {
    for (var i = a; i < b; i++) {
      if (mask[i] != null) return false;
    }
    return true;
  }

  void _mark(int a, int b, _K k) {
    for (var i = a; i < b; i++) {
      mask[i] = k;
    }
  }

  QuickParse run() {
    for (final m in spoken ?? const <SpokenMoney>[]) {
      moneys.add(_Money(m.start, m.end, m.certain ? m.values.single : null, m.currency, choices: m.certain ? const [] : m.values, reason: m.reason));
      _mark(m.start, m.end, _K.money);
    }
    _codes();
    _times();
    _unitMoney();
    _dates();
    _plainMoney();
    _accounts();
    return _build(_segments());
  }

  // ---------------------------------------------------------------- Mã, số tài khoản

  static final _codeRe = RegExp(
    r'(?<![a-z0-9])(?:(?:ma(?:\s+(?:gd|giao dich|hd|hoa don|don|don hang|tham chieu|van don))?|stk|so tk|so tai khoan|tk|so the|sdt|ref)\s*[:#.]?\s*[a-z]{0,6}\d[\w\-]*|#\s*\w+|(?!vnd|usd)[a-z]{2,}\d{3,}\w*|\d{8,}\w*|0\d{7,}|\d+(?:[.,]\d+)?\s*%)',
  );
  static final _unitTail = RegExp(r'\d(?:k|tr|trieu|nghin|ngan|d|dong|vnd|ty)\d{0,3}$');

  void _codes() {
    for (final m in _codeRe.allMatches(f)) {
      final s = m[0]!;
      if (_unitTail.hasMatch(s) || !_free(m.start, m.end)) continue;
      // 10000000 (gõ đủ số 0) là tiền, không phải mã.
      if (RegExp(r'^[1-9]\d{0,3}0{6,}$').hasMatch(s) && s.length <= 10) continue;
      _mark(m.start, m.end, _K.code);
    }
  }

  // ---------------------------------------------------------------- Giờ

  static final _timeRe = RegExp(
    r'(?<![\w.,:/])(luc\s+|khoang\s+)?(\d{1,2})(?:\s*(?:h|gio)(?:\s*(\d{2})(?![\w]))?|g(\d{2})|:(\d{2}))(?![\w:])(?:\s*(sang|trua|chieu|toi|dem)(?![a-z]))?',
  );

  void _times() {
    for (final m in _timeRe.allMatches(f)) {
      if (!_free(m.start, m.end)) continue;
      final raw = l.substring(m.start, m.end);
      if (raw.contains('giỏ')) continue;
      var end = m.end;
      var part = m[6] == null ? null : DayPart.of(m[6]!);
      if (part != null && !_strictWord(end - m[6]!.length, end, part.label)) {
        part = null;
        end -= m[6]!.length;
      }
      var h = int.parse(m[2]!);
      final min = int.parse(m[3] ?? m[4] ?? m[5] ?? '0');
      if (h > 24 || min > 59) continue;
      // "gửi xe 2h": có thể là thời lượng → không coi là giờ phát sinh, cũng không phải tiền.
      if (m[1] == null && part == null && m[3] == null && m[4] == null && m[5] == null) continue;
      if ((part == DayPart.afternoon || part == DayPart.evening) && h < 12) h += 12;
      if (part == DayPart.noon && h < 5) h += 12;
      if (part == DayPart.night && h >= 8 && h < 12) h += 12;
      if (part == DayPart.night && h == 12) h = 0;
      times.add(_Time(m.start, end, (h % 24) * 60 + min));
      _mark(m.start, end, _K.time);
    }
  }

  /// Đoạn [a, b) đúng là từ [word] (có dấu), hoặc cả câu không dấu.
  bool _strictWord(int a, int b, String word) => l.substring(a, b) == word || (!t.accented && f.substring(a, b) == foldVn(word));

  // ---------------------------------------------------------------- Tiền

  static final _unitRe = RegExp(
    '(?<![\\w.,/])($_num)\\s*(?:(tram)\\s*)?(?:(ty|ti|trieu|tr|nghin|ngan|k)(?![a-z])|(dong|vnd|d|₫|usd|us\\\$|\\\$|dollar|do la|do)(?![a-z0-9]))',
  );
  static final _prefixRe = RegExp('(?<![\\w])(vnd|usd|us\\\$|\\\$)\\s*($_num)(?![\\w])');
  static final _hundredRe = RegExp('(?<![\\w.,/])(\\d)\\s*tram(?![a-z])(?!\\s*(?:gram|met|ml|km))');

  /// Đọc số: nhiều nhóm 3 chữ số → phân cách hàng nghìn; 1–2 chữ số sau dấu → thập phân.
  /// Đúng một nhóm 3 chữ số đi với đơn vị nhân ("1,250 triệu") thì hai cách đọc đều có thể → trả cả hai.
  List<double> _read(String s, {required bool scaled}) {
    final seps = RegExp(r'[.,]').allMatches(s).toList();
    if (seps.isEmpty) return [double.parse(s)];
    final last = seps.last;
    final tail = s.length - last.end;
    double grouped(String x) => double.parse(x.replaceAll(RegExp(r'[.,]'), ''));
    final decimal = seps.length > 1 && tail < 3
        ? double.parse('${s.substring(0, last.start).replaceAll(RegExp(r'[.,]'), '')}.${s.substring(last.end)}')
        : (seps.length == 1 ? double.parse(s.replaceFirst(',', '.')) : null);
    if (tail != 3) return [decimal ?? grouped(s)];
    if (scaled && seps.length == 1) return [decimal!, grouped(s)];
    return [grouped(s)];
  }

  void _unitMoney() {
    for (final m in _prefixRe.allMatches(f)) {
      if (!_free(m.start, m.end)) continue;
      final cur = m[1] == 'vnd' ? 'VND' : 'USD';
      final v = _read(m[2]!, scaled: cur == 'USD');
      _addMoney(m.start, m.end, v, cur);
    }
    var from = 0;
    while (true) {
      final m = _unitRe.allMatches(f, from).firstOrNull;
      if (m == null) break;
      from = m.end;
      if (!_free(m.start, m.end)) continue;
      final unit = m[3], cur = m[4];
      if (unit == null) {
        final at = f.lastIndexOf(cur!, m.end);
        final word = l.substring(at, m.end);
        final isUsd = const {'usd', r'us$', r'$', 'dollar', 'đô', 'đô la'}.contains(word);
        if ((cur == 'do' || cur == 'do la') && !isUsd) {
          from = m.start + m[1]!.length; // "20 đổ xăng"
          continue;
        }
        if (cur == 'dong' && word != 'đồng' && !(word == 'dong' && !t.accented)) continue;
        if (m[2] != null) continue; // "2 trăm đồng": hiếm và dễ nhầm
        final v = _read(m[1]!, scaled: isUsd);
        // "50đ" gần như chắc là gõ tắt nghìn → hỏi lại.
        if (!isUsd && v.length == 1 && v.single < 500) {
          _addMoney(m.start, m.end, [v.single, v.single * 1000], 'VND');
        } else {
          _addMoney(m.start, m.end, v, isUsd ? 'USD' : 'VND');
        }
        continue;
      }
      final uAt = f.lastIndexOf(unit, m.end), word = l.substring(uAt, m.end);
      final ok = switch (unit) {
        'ty' => const {'tỷ', 'ty'}.contains(word),
        'ti' => const {'tỉ', 'ti'}.contains(word) && !f.startsWith(RegExp(r'\s*vi\b'), m.end),
        'trieu' => const {'triệu', 'trieu'}.contains(word),
        'nghin' => const {'nghìn', 'nghin'}.contains(word),
        'ngan' => const {'ngàn', 'ngan'}.contains(word) && !f.startsWith(RegExp(r'\s*hang\b'), m.end),
        _ => true,
      };
      if (!ok) continue;
      final mult = switch (unit) {
        'ty' || 'ti' => 1e9,
        'trieu' || 'tr' => 1e6,
        _ => 1e3,
      };
      final hundred = m[2] == null ? 1 : 100;
      final values = [for (final v in _read(m[1]!, scaled: true)) v * mult * hundred];
      if (values.length > 1) {
        from = _addMoney(m.start, m.end, values, 'VND');
        continue;
      }
      from = _tail(m.start, m.end, values.single, mult);
    }
    for (final m in _hundredRe.allMatches(f)) {
      if (!_free(m.start, m.end)) continue;
      final n = double.parse(m[1]!) * 100;
      _addMoney(m.start, m.end, [n * 1000, n], null, reason: '“${t.text.substring(m.start, m.end)}” là bao nhiêu tiền?');
    }
  }

  static final _tailGlued = RegExp(r'(\d{1,3})(?![\d.,/%]*\d)(?:\s*(k|nghin|ngan)(?![a-z]))?(?![a-z0-9])');
  static final _tailUnit = RegExp(r'\s+(\d{1,3})\s*(trieu|tr|k|nghin|ngan)(?![a-z0-9])');
  static final _tailHalf = RegExp(r'\s*ruoi(?![a-z])');
  static final _tailBare = RegExp(r'\s+(\d)(?![\w.,/:]*\d)(?![\w%])');
  static final _tailEnd = RegExp(r'\s*(?:$|[,;.+&\n]|(?:va|bang|tu|qua|luc)(?![a-z]))');

  /// Phần lẻ sau đơn vị: 1tr2 · 1tr250k · 1 triệu 250 nghìn · 1 triệu rưỡi · 1 triệu 2.
  int _tail(int start, int end, double main, double mult) {
    double frac(String d) => double.parse(d) * mult / [10, 100, 1000][d.length - 1];
    if (_tailGlued.matchAsPrefix(f, end) case final m?) {
      return _addMoney(start, m.end, [main + (m[2] == null ? frac(m[1]!) : double.parse(m[1]!) * 1000)], 'VND');
    }
    if (_tailUnit.matchAsPrefix(f, end) case final m?) {
      final small = double.parse(m[1]!) * (m[2]!.startsWith('tr') ? 1e6 : 1e3);
      if (small < mult) return _addMoney(start, m.end, [main + small], 'VND');
    }
    if (_tailHalf.matchAsPrefix(f, end) case final m? when const {'rưỡi', 'ruoi'}.contains(l.substring(end, m.end).trim())) {
      return _addMoney(start, m.end, [main + mult / 2], 'VND');
    }
    if (mult >= 1e6) {
      if (_tailBare.matchAsPrefix(f, end) case final m? when _free(end, m.end)) {
        if (_tailEnd.matchAsPrefix(f, m.end) != null) return _addMoney(start, m.end, [main + frac(m[1]!)], 'VND');
        // "1 triệu 2 cái": số lượng. "1 triệu 2 <chữ khác>": có thể là 1,2 triệu → hỏi.
        if (!f.startsWith(RegExp('\\s*$_measure(?![a-z])'), m.end)) return _addMoney(start, m.end, [main, main + frac(m[1]!)], 'VND');
      }
    }
    return _addMoney(start, end, [main], 'VND');
  }

  int _addMoney(int start, int end, List<double> values, String? currency, {String? reason}) {
    // Chữ tiền tệ theo sau: "45k đ", "1 triệu đồng".
    if (currency == 'VND') {
      final m = RegExp(r'\s*(?:dong|vnd|d|₫)(?![a-z0-9])').matchAsPrefix(f, end);
      if (m != null && const {'đồng', 'dong', 'vnd', 'vnđ', 'đ', 'd', '₫'}.contains(l.substring(end, m.end).trim())) end = m.end;
    }
    values = values.where((v) => v > 0 && v < 1e13).toList();
    // "30-40k"
    if (values.length == 1) {
      final r = RegExp(r'(?<![\w.,/])(\d{1,3})\s*(?:-|–|den)\s*$').firstMatch(f.substring(0, start));
      if (r != null && _free(r.start, r.end)) {
        final unitMult = values.single >= 1e6 ? 1e6 : 1e3;
        final low = double.parse(r[1]!) * unitMult;
        if (low < values.single) {
          values = [low, values.single];
          start = r.start;
        }
      }
    }
    int? times;
    final after = RegExp(r'\s*[x×*]\s*(\d{1,3})(?!\w)').matchAsPrefix(f, end);
    if (after != null) {
      times = int.parse(after[1]!);
      end = after.end;
    } else {
      final before = RegExp(r'(?<![\w.,/])(\d{1,3})\s*[x×*]\s*$').firstMatch(f.substring(0, start));
      if (before != null) {
        times = int.parse(before[1]!);
        start = before.start;
      }
    }
    final certain = values.length == 1 && times == null && reason == null;
    final choices = certain ? const <double>[] : {...values, if (times != null) ...values.map((v) => v * times!)}.toList();
    moneys.add(
      _Money(
        start,
        end,
        certain ? values.single : null,
        currency,
        choices: choices,
        reason: certain ? null : (reason ?? '“${t.text.substring(start, end)}” có nhiều cách hiểu — chọn số tiền đúng'),
        times: times,
      ),
    );
    _mark(start, end, _K.money);
    return end;
  }

  static final _groupRe = RegExp('(?<![\\w.,/])(\\d{1,3}(?:[.,]\\d{3})+)(?![\\d\\w/])(?!\\s*$_measure(?![a-z]))');
  static final _zerosRe = RegExp('(?<![\\w.,/])([1-9]\\d{0,6}000)(?![\\w/]|[.,]\\d)(?!\\s*$_measure(?![a-z]))');

  /// Số viết đủ không kèm đơn vị: 45.000 · 45000 (tròn nghìn).
  void _plainMoney() {
    for (final re in [_groupRe, _zerosRe]) {
      for (final m in re.allMatches(f)) {
        if (!_free(m.start, m.end)) continue;
        if (RegExp(r'(?<![a-z])nam\s*$').hasMatch(f.substring(0, m.start))) continue; // "năm 2000"
        _addMoney(m.start, m.end, _read(m[1]!, scaled: false), null);
      }
    }
    moneys.sort((a, b) => a.start.compareTo(b.start));
  }

  // ---------------------------------------------------------------- Ngày

  void _date(int a, int b, {DateTime? day, DayPart? part, String? reason}) {
    if (!_free(a, b)) return;
    dates.add(_Date(a, b, day: day, part: part, reason: reason));
    _mark(a, b, _K.date);
  }

  static const _vague = 'Chưa rõ ngày nào — chọn ngày';

  void _dates() {
    // "tối qua", "sáng nay", "chiều hôm qua", "đêm mai"
    for (final part in DayPart.values) {
      for (final (word, delta) in const [('hôm nay', 0), ('nay', 0), ('hôm qua', -1), ('qua', -1), ('hôm kia', -2), ('mai', 1)]) {
        for (final (a, b) in t.find('${part.label} $word')) {
          _date(a, b, day: _plus(delta), part: part, reason: delta > 0 ? _future : null);
        }
      }
    }
    for (final (word, delta) in const [
      ('hôm nay', 0), ('ngày hôm nay', 0), ('vừa nãy', 0), ('lúc nãy', 0), ('ban nãy', 0), ('vừa xong', 0), //
      ('ngày hôm qua', -1), ('hôm qua', -1), ('hôm kia', -2), ('ngày mai', 1),
    ]) {
      for (final (a, b) in t.find(word)) {
        _date(a, b, day: _plus(delta), reason: delta > 0 ? _future : null);
      }
    }
    // Thứ trong tuần → lần gần nhất đã qua. Trùng thứ hôm nay hoặc kèm "tuần trước" ở đầu tuần → hỏi lại.
    final wd = RegExp(
      r'(?<![a-z])(?:(?:hom\s+)?thu\s+(hai|ba|tu|nam|sau|bay|[2-7])|(chu nhat|cn))(?![\w]|[.,]\d)(\s+tuan\s+(?:truoc|roi)|\s+vua\s+(?:roi|qua))?',
    );
    for (final m in wd.allMatches(f)) {
      if (m[1] != null && !RegExp(t.accented ? r'thứ' : r'thu').hasMatch(l.substring(m.start, m.end))) continue;
      final w = m[1] == null ? 7 : (const {'hai': 1, 'ba': 2, 'tu': 3, 'nam': 4, 'sau': 5, 'bay': 6}[m[1]] ?? int.parse(m[1]!) - 1);
      final last = m[3]?.contains('tuan') ?? false;
      final monday = _plus(1 - today.weekday);
      final day = last ? DateTime(monday.year, monday.month, monday.day - 7 + w - 1) : _plus(-((today.weekday - w + 7) % 7));
      _date(m.start, m.end, day: day, reason: !last && day == today ? 'Hôm nay hay tuần trước? Chọn ngày' : null);
    }
    for (final m in RegExp(r'(?<![\w.,/])(\d{1,2}|mot|hai|ba|may|vai)\s+(ngay|hom|tuan|thang)\s+truoc(?![a-z])').allMatches(f)) {
      final n = const {'mot': 1, 'hai': 2, 'ba': 3}[m[1]] ?? int.tryParse(m[1]!);
      final exact = n != null && (m[2] == 'ngay' || m[2] == 'hom');
      _date(m.start, m.end, day: exact ? _plus(-n) : null, reason: exact ? null : _vague);
    }
    // 20/12 · 20/12/2026 · ngày 20 tháng 12 · ngày 20
    final dm = RegExp(
      r'(?<![\w.,/])(?:(ngay|hom)\s+)?(\d{1,2})\s*(?:/|-(?=\d{1,2}[-/]\d{2,4})|\s+thang\s+)\s*(\d{1,2})(?:\s*(?:/|-|\s+nam\s+)\s*(\d{4}|\d{2}))?(?![\w/]|[.,]\d)',
    );
    for (final m in dm.allMatches(f)) {
      if (f.startsWith(RegExp('\\s*$_measure(?![a-z])'), m.end) && m[1] == null) continue; // "1/2 kg"
      final d = int.parse(m[2]!), mo = int.parse(m[3]!);
      final y = m[4] == null ? null : (m[4]!.length == 2 ? 2000 + int.parse(m[4]!) : int.parse(m[4]!));
      final day = DateTime(y ?? today.year, mo, d);
      if (mo < 1 || mo > 12 || day.day != d) continue;
      _date(m.start, m.end, day: day, reason: day.isAfter(today) ? _future : null);
    }
    for (final m in RegExp(r'(?<![a-z])(?:ngay|hom|mung|mong)\s+(\d{1,2})(?![\w/]|[.,]\d)').allMatches(f)) {
      final d = int.parse(m[1]!);
      if (d < 1 || d > 31) continue;
      if (f.startsWith(RegExp(r'm[uo]ng'), m.start)) {
        _date(m.start, m.end, reason: _vague); // mùng = âm lịch
        continue;
      }
      var day = DateTime(today.year, today.month, d);
      if (day.isAfter(today)) day = DateTime(today.year, today.month - 1, d);
      if (day.day != d) {
        _date(m.start, m.end, reason: _vague);
      } else {
        _date(m.start, m.end, day: day);
      }
    }
    for (final w in const [
      'tuần trước',
      'tuần rồi',
      'tháng trước',
      'tháng rồi',
      'năm ngoái',
      'hôm trước',
      'hôm nọ',
      'cuối tuần',
      'đầu tháng',
      'cuối tháng',
      'dạo trước',
    ]) {
      for (final (a, b) in t.find(w)) {
        _date(a, b, reason: _vague);
      }
    }
    dates.sort((a, b) => a.start.compareTo(b.start));
  }

  static const _future = 'Ngày trong tương lai — kiểm tra lại';
  DateTime _plus(int days) => DateTime(today.year, today.month, today.day + days);

  // ---------------------------------------------------------------- Ví

  static List<String> _core(String fold) {
    final w = fold.split(RegExp(r'[^a-z0-9]+')).where((x) => x.isNotEmpty).toList();
    final core = w.where((x) => !_genericNameWords.contains(x)).toList();
    return core.isEmpty ? w : core;
  }

  /// Ví khớp [key]: trùng cả tên trước; không có thì ví chứa đủ các từ.
  List<String> _match(List<String> keys) {
    final exact = <String>[], partial = <String>[];
    for (final a in c.accounts) {
      final name = _core(foldVn(composeVn(a.name)));
      for (final k in keys) {
        final kw = _core(foldVn(k));
        if (name.join() == kw.join()) {
          exact.add(a.id);
          break;
        }
        if (kw.every(name.contains) || name.contains(kw.join())) {
          partial.add(a.id);
          break;
        }
      }
    }
    return exact.isNotEmpty ? exact : partial;
  }

  static const _preps = <String, _Role>{
    'bằng': _Role.via,
    'từ': _Role.from,
    'qua': _Role.via,
    'trong': _Role.via,
    'sang': _Role.to,
    'vào': _Role.to,
    'đến': _Role.to,
    'tới': _Role.to,
    'về': _Role.to,
    'thẻ': _Role.none,
    'ví': _Role.none,
    'tk': _Role.none,
    'tài khoản': _Role.none,
    'ngân hàng': _Role.none,
  };

  void _accounts() {
    final keys = <(String key, List<String> ids, String label, bool brand)>[];
    for (final b in _brands) {
      final ids = _match(b);
      for (final k in b) {
        keys.add((foldVn(k), ids, b.first, true));
      }
    }
    final cash = c.accounts.where((a) => foldVn(composeVn(a.name)) == 'tien mat').map((a) => a.id).toList();
    keys.add((
      'tien mat',
      cash.isNotEmpty
          ? cash
          : [
              for (final a in c.accounts)
                if (a.isCash) a.id,
            ],
      'Tiền mặt',
      true,
    ));
    for (final a in c.accounts) {
      final fold = foldVn(composeVn(a.name)).trim();
      for (final k in {fold, _core(fold).join(' ')}) {
        if (k.length >= 2) keys.add((k, _match([a.name]), a.name, false));
      }
    }
    keys.sort((a, b) => b.$1.length.compareTo(a.$1.length));
    for (final (key, ids, label, brand) in keys) {
      final re = RegExp('(?<![a-z0-9])${key.split(RegExp(r'\s+')).map(RegExp.escape).join(r'\s+')}(?![a-z0-9])');
      for (final m in re.allMatches(f)) {
        if (!_free(m.start, m.end)) continue;
        // Tên ví tự đặt phải đúng dấu ("Ví đô" không khớp "đổ xăng").
        if (!brand && !_sameName(label, m.start, m.end)) continue;
        var start = m.start;
        var role = _Role.none;
        var prep = false;
        // Lùi qua chuỗi giới từ / từ chung: "từ tài khoản BIDV"
        for (var moved = true; moved;) {
          moved = false;
          for (final p in _preps.entries) {
            final before = RegExp('(?<![a-z0-9])${foldVn(p.key).replaceAll(' ', r'\s+')}\\s*\$').firstMatch(f.substring(0, start));
            if (before == null || !_free(before.start, before.end)) continue;
            final word = l.substring(before.start, before.end).trim();
            if (word != p.key && (t.accented || word != foldVn(p.key))) continue;
            start = before.start;
            prep = true;
            moved = true;
            if (role == _Role.none) role = p.value;
            break;
          }
        }
        final arrow = RegExp(r'(?:->|→|=>)\s*$').firstMatch(f.substring(0, start));
        if (arrow != null) {
          start = arrow.start;
          role = _Role.to;
          prep = true;
        }
        final left = f.substring(0, start).trimRight();
        final afterMoney = left.isNotEmpty && mask[left.length - 1] != null;
        // Tên ví tự đặt trùng chữ thường ("Lương", "Ăn uống") chỉ nhận khi có giới từ hoặc đứng ngay sau số tiền.
        if (!prep && !brand && (!afterMoney || key.length < 3)) continue;
        if (ids.isEmpty && !prep) continue; // nhắc tên app / ngân hàng nhưng không phải nguồn tiền
        mentions.add(_Mention(start, m.end, ids.isEmpty ? label : t.text.substring(m.start, m.end), ids, role));
        _mark(start, m.end, _K.account);
      }
    }
    mentions.sort((a, b) => a.start.compareTo(b.start));
  }

  bool _sameName(String name, int a, int b) {
    if (!t.accented) return true;
    final own = normTone(lowerVn(composeVn(name))).split(RegExp(r'\s+'));
    return l.substring(a, b).split(RegExp(r'\s+')).every(own.contains);
  }

  // ---------------------------------------------------------------- Tách khoản

  bool _hasMoney(int a, int b) => moneys.any((m) => m.start >= a && m.end <= b);

  /// Chữ còn lại trong đoạn (không tính tiền, ngày, giờ, ví, mã).
  String _content(int a, int b) {
    final s = StringBuffer();
    for (var i = a; i < b; i++) {
      s.write(mask[i] == null ? f[i] : ' ');
    }
    return s.toString();
  }

  bool _hasContent(int a, int b) => _content(a, b).split(RegExp(r'[^a-z0-9]+')).any((w) => w.isNotEmpty && !_fillers.contains(w));

  List<_Seg> _segments() {
    // Dấu ngắt rõ
    final cuts = <(int, int)>[];
    for (final m in RegExp(r'[\n;,+&•]|\.(?=\s|$)').allMatches(f)) {
      if (_free(m.start, m.end)) cuts.add((m.start, m.end));
    }
    final hard = <_Seg>[];
    var a = 0;
    for (final (s, e) in cuts) {
      hard.add(_Seg(a, s));
      a = e;
    }
    hard.add(_Seg(a, f.length));

    if (spoken != null) _joinChange(hard);

    // "và", "rồi": chỉ ngắt khi hai bên đều có tiền ("phở và trà đá 60k" là một khoản)
    final soft = <_Seg>[];
    for (final h in hard) {
      if (_change(h.start, h.end)) {
        soft.add(h);
        continue;
      }
      var s = h.start;
      final joins = [
        for (final w in const ['và', 'rồi', 'sau đó', 'xong']) ...t.find(w, from: h.start, to: h.end),
      ]..sort((x, y) => x.$1.compareTo(y.$1));
      for (final (x, y) in joins) {
        if (x < s || !_free(x, y) || !_hasMoney(s, x) || !_hasMoney(y, h.end)) continue;
        soft.add(_Seg(s, x));
        s = y;
      }
      soft.add(_Seg(s, h.end));
    }

    // Nhiều số tiền không có dấu ngắt: "phở 45k cà phê 30k"
    final out = <_Seg>[];
    for (final s in soft) {
      final ms = moneys.where((m) => m.start >= s.start && m.end <= s.end).toList();
      if (ms.length < 2 || _oneDeal(s, ms)) {
        out.add(s);
        continue;
      }
      final descFirst = _hasContent(s.start, ms.first.start);
      // Nói liền không dấu câu: đoạn mở đầu bằng mốc thời gian thì mốc kế tiếp cũng mở đầu khoản sau.
      final dateFirst = spoken != null && _startsWithWhen(s.start);
      var from = s.start;
      for (var i = 0; i < ms.length - 1; i++) {
        var cut = descFirst ? ms[i].end : ms[i + 1].start;
        if (descFirst) {
          // Ví / giờ / ngày đứng ngay sau số tiền thuộc về khoản đó
          while (cut < s.end &&
              (f[cut] == ' ' || (mask[cut] != null && mask[cut] != _K.money && !(dateFirst && (mask[cut] == _K.date || mask[cut] == _K.time))))) {
            cut++;
          }
        }
        out.add(_Seg(from, cut));
        from = cut;
      }
      out.add(_Seg(from, s.end));
    }
    return out;
  }

  /// Lời nói kể cả tiền thối lại trong [a, b).
  bool _change(int a, int b) => spoken != null && changeCue(t, from: a, to: b) != null;

  /// "ăn phở 35 nghìn, trả 50 nghìn, thối lại 15 nghìn": vế chỉ nói trả / thối nhập vào khoản đứng trước.
  void _joinChange(List<_Seg> segs) {
    const words = {'tra', 'dua', 'thoi', 'lai', 'duoc', 'thua', 'tien', 'nguoi', 'ta', 'ho'};
    bool only(_Seg s) => _content(s.start, s.end).split(RegExp(r'[^a-z0-9]+')).every((w) => w.isEmpty || words.contains(w) || _fillers.contains(w));
    for (var i = segs.length - 1; i > 0; i--) {
      if (!_change(segs[i].start, segs[i].end) || !only(segs[i])) continue;
      segs[i - 1] = _Seg(segs[i - 1].start, segs[i].end);
      segs.removeAt(i);
    }
  }

  bool _startsWithWhen(int a) {
    var i = a;
    while (i < f.length && f[i] == ' ') {
      i++;
    }
    return i < f.length && (mask[i] == _K.date || mask[i] == _K.time || RegExp(r'(?:sang|trua|chieu|toi|dem)(?![a-z])').matchAsPrefix(f, i) != null);
  }

  /// Nhiều số tiền nhưng cùng một khoản (giảm giá, tổng, còn lại…): không cộng, không đoán.
  bool _oneDeal(_Seg s, List<_Money> ms) {
    if (_change(s.start, s.end)) return true;
    final words = t.first(
      const ['giảm', 'giảm còn', 'còn', 'tổng', 'tổng cộng', 'sale', 'khuyến mãi', 'số dư', 'thối lại', 'trả lại'],
      from: s.start,
      to: s.end,
    );
    return words != null || f.substring(s.start, s.end).contains('=');
  }

  // ---------------------------------------------------------------- Dựng dòng

  QuickParse _build(List<_Seg> segs) {
    final lines = <DraftLine>[];
    final byLine = <DraftLine, List<_Mention>>{};
    final loose = <_Mention>[]; // ví nằm trong đoạn không có khoản nào
    final noDate = <DraftLine>[];
    DateTime? curDay;
    DayPart? curPart;
    DateTime? trailingDay;
    DayPart? trailingPart;
    var seenDate = false;

    for (final s in segs) {
      final ms = moneys.where((m) => m.start >= s.start && m.end <= s.end).toList();
      final ds = dates.where((d) => d.start >= s.start && d.end <= s.end).toList();
      final ts = times.where((d) => d.start >= s.start && d.end <= s.end).firstOrNull;
      final acc = mentions.where((d) => d.start >= s.start && d.end <= s.end).toList();
      final bare = ms.isEmpty ? _bareNumber(s) : null;
      if (bare != null) ms.add(bare);
      final content = _hasContent(s.start, s.end);
      var date = ds.firstOrNull;
      final head = date != null && ms.every((m) => m.start > date.start) && !_hasContent(s.start, date.start);
      // "trưa cơm 50k": chỉ có buổi, đứng đầu đoạn
      if (date == null) {
        final m = RegExp(r'^\W*(sang|trua|chieu|toi|dem)(?![a-z])').firstMatch(f.substring(s.start, s.end));
        final p = m == null ? null : DayPart.of(m[1]!);
        if (p != null) {
          final a = s.start + m!.end - m[1]!.length, b = s.start + m.end;
          if (_free(a, b) && _strictWord(a, b, p.label)) {
            _mark(a, b, _K.date);
            curPart = p;
            curDay ??= c.defaultDay ?? today;
          }
        }
      }

      if (ms.isEmpty && !content) {
        // Đoạn chỉ có ngày / ví: "Hôm nay, …" hoặc "…, bằng BIDV"
        loose.addAll(acc);
        if (date != null && lines.isEmpty) {
          curDay = date.day ?? curDay;
          curPart = date.part ?? curPart;
          seenDate = true;
        } else if (date != null) {
          trailingDay = date.day;
          trailingPart = date.part;
        }
        continue;
      }
      if (lines.length >= quickMaxLines) {
        return const QuickParse([], error: 'Nhiều hơn 20 khoản trong một lượt — hãy chia làm nhiều lượt');
      }

      final line = DraftLine(
        id: newId(),
        source: spoken == null ? EntrySource.text : EntrySource.voice,
        at: c.now,
        sourceKey: f.substring(s.start, s.end).replaceAll(RegExp(r'\s+'), ' ').trim(),
      );
      _amount(line, ms, s);

      // Ngày
      String? dateReason;
      DateTime? day;
      DayPart? part;
      if (date != null) {
        day = date.day;
        part = date.part;
        dateReason = date.reason;
        if (head) {
          curDay = date.day;
          curPart = date.part;
          seenDate = true;
        } else if (date.day != null) {
          trailingDay ??= date.day;
          trailingPart ??= date.part;
        }
      } else {
        day = curDay;
        part = curPart;
        if (!seenDate && curDay == null) noDate.add(line);
      }
      _setDate(line, day, part, ts?.minutes);
      if (dateReason != null) line.needs[DraftNeed.date] = dateReason;

      line.note = _note(s);
      _type(line, s, acc);
      _category(line);
      lines.add(line);
      byLine[line] = acc;
    }

    final hints = <BatchHint>[];
    if (trailingDay != null && noDate.isNotEmpty && lines.length > 1) {
      for (final x in noDate) {
        x.needs[DraftNeed.date] = 'Khoản này cũng vào ngày ${trailingDay.day}/${trailingDay.month}?';
      }
      hints.add(
        BatchHint.date(trailingDay, [
          for (final x in lines)
            if (noDate.contains(x) || _sameDay(x.at, trailingDay)) x.id,
        ]),
      );
    } else if (trailingDay != null && noDate.isNotEmpty) {
      _setDate(lines.single, trailingDay, trailingPart, lines.single.timeApprox ? null : lines.single.at.hour * 60 + lines.single.at.minute);
    }
    _assignAccounts(lines, byLine, loose, hints);
    return QuickParse(lines, hints: hints);
  }

  static bool _sameDay(DateTime a, DateTime b) => a.year == b.year && a.month == b.month && a.day == b.day;

  void _setDate(DraftLine line, DateTime? day, DayPart? part, int? minutes) {
    final d = day ?? c.defaultDay ?? today;
    if (minutes != null) {
      line.at = DateTime(d.year, d.month, d.day, minutes ~/ 60, minutes % 60);
      line.timeApprox = false;
      if (line.at.isAfter(c.now)) line.needs.putIfAbsent(DraftNeed.date, () => 'Giờ này chưa tới — kiểm tra lại ngày');
      return;
    }
    if (part == null && d == today) {
      line.at = c.now;
      return;
    }
    final min = part == null ? c.now.hour * 60 + c.now.minute : (c.partMinutes[part] ?? part.defaultMinutes);
    line.at = DateTime(d.year, d.month, d.day, min ~/ 60, min % 60);
    if (d == today && line.at.isAfter(c.now)) line.at = c.now;
    line.timeApprox = true;
  }

  /// "Ăn trưa 50": số trần ở cuối đoạn → có thể là tiền thiếu đơn vị. "2 ly cà phê": số lượng.
  _Money? _bareNumber(_Seg s) {
    for (final m in RegExp(r'(?<![\w.,/:-])(\d{1,7}(?:[.,]\d{1,3})?)(?![\w/%:]|[.,]\d)').allMatches(f.substring(s.start, s.end)).toList().reversed) {
      final a = s.start + m.start, b = s.start + m.end;
      if (!_free(a, b)) continue;
      if (_hasContent(b, s.end) || !_hasContent(s.start, a)) continue;
      final n = _read(m[1]!, scaled: false).first;
      if (n <= 0) continue;
      final choices = n < 1000 ? [n * 1000, n * 1e6] : [n, n * 1000];
      _mark(a, b, _K.money);
      return _Money(a, b, null, null, choices: choices, reason: 'Chưa rõ “${m[1]}” là bao nhiêu tiền — chọn hoặc nhập lại');
    }
    return null;
  }

  void _amount(DraftLine line, List<_Money> ms, _Seg s) {
    if (ms.isEmpty) {
      line.currency = c.baseCurrency;
      line.needs[DraftNeed.amount] = 'Chưa có số tiền';
      return;
    }
    final m = ms.first;
    line.currency = m.currency ?? c.baseCurrency;
    if (_change(s.start, s.end)) {
      final all = {
        for (final x in ms) ...[?x.value, ...x.choices],
      }.toList();
      line.amountChoices = all.length == 2 && all[0] != all[1] ? [(all[0] - all[1]).abs(), ...all] : all;
      line.needs[DraftNeed.amount] = 'Có tiền thối lại trong câu — chọn số thực trả';
      return;
    }
    if (ms.length > 1) {
      line.amountChoices = {
        for (final x in ms) ...[?x.value, ...x.choices],
      }.toList();
      line.needs[DraftNeed.amount] = 'Có nhiều số tiền trong một khoản — chọn số đã trả';
      return;
    }
    if (m.value == null) {
      line.amountChoices = [...m.choices];
      line.needs[DraftNeed.amount] = m.reason!;
      return;
    }
    // "2 ly cà phê mỗi ly 30k", "30k/ly": đơn giá hay tổng?
    final each = t.first(const ['mỗi', 'mỗi người', 'một người'], from: s.start, to: s.end) != null || f.startsWith(RegExp(r'\s*/\s*[a-z]'), m.end);
    if (each) {
      final q = RegExp(r'(?<![\w.,/])(\d{1,3})(?=\s+[a-z])').firstMatch(_content(s.start, s.end));
      final n = q == null ? 1 : int.parse(q[1]!);
      line.amountChoices = {m.value!, m.value! * n}.toList();
      line.needs[DraftNeed.amount] = 'Đây là đơn giá hay tổng tiền?';
      return;
    }
    line.amount = m.value;
  }

  String _note(_Seg s) {
    final b = StringBuffer();
    for (var i = s.start; i < s.end; i++) {
      b.write(mask[i] == null ? t.text[i] : ' ');
    }
    var x = b.toString().replaceAll(RegExp(r'\s+'), ' ').trim();
    String strip(String v) => v.replaceAll(RegExp(r'^[\s:;,.\-–•*/=]+|[\s:;,.\-–•*/=(]+$'), '');
    x = strip(x);
    for (var again = true; again;) {
      again = false;
      final lower = normTone(lowerVn(x)), fold = foldVn(x);
      bool same(String part, String partFold, String w) => part == w || (!t.accented && partFold == foldVn(w));
      for (final w in _leading) {
        final n = w.length;
        if (x.length > n && x[n] == ' ' && same(lower.substring(0, n), fold.substring(0, n), w)) {
          x = strip(x.substring(n));
          again = true;
          break;
        }
      }
      if (again) continue;
      for (final w in _trailing) {
        final at = x.length - w.length;
        if (at < 0 || (at > 0 && x[at - 1] != ' ')) continue;
        if (!same(lower.substring(at), fold.substring(at), w)) continue;
        x = strip(x.substring(0, at));
        again = true;
        break;
      }
    }
    if (foldVn(x).split(RegExp(r'[^a-z0-9]+')).every((w) => w.isEmpty || _fillers.contains(w))) return ''; // "chi 200k"
    return x[0].toUpperCase() + x.substring(1);
  }

  void _type(DraftLine line, _Seg s, List<_Mention> acc) {
    (int, int)? find(List<String> w) => t.first(w, from: s.start, to: s.end);
    bool isHead((int, int)? h) => h != null && !_hasContent(s.start, h.$1);
    final pay = find(_payVerbs);
    bool paidBefore((int, int) h) => pay != null && pay.$1 < h.$1;

    // Chuyển / rút / nạp
    final verb = find(const ['chuyển khoản', 'chuyển tiền', 'chuyển', 'ck', 'rút tiền', 'rút', 'nạp tiền', 'nạp']);
    if (verb != null && find(_notTransfer) == null && !paidBefore(verb)) {
      final v = f.substring(verb.$1, verb.$2);
      final from = acc.where((m) => m.role == _Role.from).firstOrNull ?? acc.where((m) => m.role == _Role.via || m.role == _Role.none).firstOrNull;
      final to = acc.where((m) => m.role == _Role.to).firstOrNull ?? (acc.length > 1 ? acc.where((m) => m != from).lastOrNull : null);
      final someone = find(const ['cho', 'tặng', 'biếu', 'trả']) != null;
      if (isHead(verb) && !someone) {
        if (v.startsWith('rut')) return _transfer(line, from ?? to, from == null ? null : to, cashTo: true);
        if (v.startsWith('nap') && (to ?? from) != null) return _transfer(line, to == null ? null : from, to ?? from);
        if (v.startsWith(RegExp('chuyen|ck')) && to != null) return _transfer(line, from, to);
      }
      if (!v.startsWith('nap')) {
        final incoming = find(const ['được chuyển', 'nhận']) != null;
        line.type = incoming ? 2 : 1;
        line.needs[DraftNeed.type] = incoming ? 'Tiền người khác chuyển tới — đúng là khoản thu?' : 'Chuyển cho người khác — đúng là khoản chi?';
        return;
      }
    }

    final debt = find(_debt);
    if (debt != null && !(find(const ['mua']) != null && find(const ['cho vay', 'trả nợ', 'nợ']) == null && !t.accented)) {
      line.type = find(_debtIn) != null ? 2 : 1;
      line.debtLike = true;
      line.needs[DraftNeed.type] = 'Khoản vay / nợ nên ghi ở Công nợ — vẫn ghi là ${line.type == 2 ? 'khoản thu' : 'khoản chi'}?';
      return;
    }
    if (find(_refund) != null) {
      line.type = 2;
      line.needs[DraftNeed.type] = 'Tiền hoàn lại — ghi là khoản thu?';
      return;
    }
    if (find(_split) != null) {
      line.type = 1;
      line.needs[DraftNeed.type] = 'Hoá đơn chia nhiều người — số này là phần bạn chi?';
      return;
    }

    // "mẹ cho 500k": có thể là được cho.
    if (RegExp(r'\scho$').hasMatch(foldVn(line.note)) && pay == null) {
      line.type = 2;
      line.needs[DraftNeed.type] = 'Bạn được cho — đúng là khoản thu?';
      return;
    }

    final income = find(_incomeAny);
    final headIncome = find(_incomeHead);
    if (find(_notIncome) == null) {
      if (isHead(headIncome) || (income != null && !paidBefore(income))) {
        line.type = 2;
        return;
      }
    }
    line.type = 1;
  }

  void _transfer(DraftLine line, _Mention? from, _Mention? to, {bool cashTo = false}) {
    line.type = 3;
    if (from == null) {
      line.needs[DraftNeed.account] = 'Chuyển từ ví nào?';
    } else {
      _pick(from, line.currency, (id, choices, why) {
        line
          ..accountId = id
          ..accountChoices = choices;
        if (why != null) line.needs[DraftNeed.account] = why;
      });
    }
    if (to == null) {
      if (cashTo) {
        line.toAccountChoices = [
          for (final a in c.accounts)
            if (a.isCash && a.id != line.accountId) a.id,
        ];
      }
      line.needs[DraftNeed.toAccount] = cashTo ? 'Rút về ví nào?' : 'Chuyển tới ví nào?';
    } else {
      _pick(to, null, (id, choices, why) {
        line
          ..toAccountId = id
          ..toAccountChoices = choices;
        if (why != null) line.needs[DraftNeed.toAccount] = why;
      });
      if (line.toAccountId != null && line.toAccountId == line.accountId) {
        line.toAccountId = null;
        line.needs[DraftNeed.toAccount] = 'Ví nhận phải khác ví nguồn';
      }
    }
  }

  void _pick(_Mention m, String? currency, void Function(String? id, List<String> choices, String? why) set) {
    if (m.ids.isEmpty) return set(null, const [], 'Chưa có ví “${m.label}” — chọn ví khác');
    if (m.ids.length > 1) return set(null, [...m.ids], 'Có ${m.ids.length} ví khớp “${m.label}” — chọn một');
    final a = c.accounts.firstWhere((x) => x.id == m.ids.single);
    if (currency != null && a.currency != currency) return set(null, const [], 'Ví ${a.name} dùng ${a.currency}, khoản này là $currency');
    set(a.id, const [], null);
  }

  void _assignAccounts(List<DraftLine> lines, Map<DraftLine, List<_Mention>> byLine, List<_Mention> loose, List<BatchHint> hints) {
    final normal = lines.where((x) => x.type != 3).toList();
    final missing = <DraftLine>[];
    _Mention? only;
    var distinct = 0;
    for (final m in [...normal.expand((x) => byLine[x]!), ...loose]) {
      if (only == null || m.ids.join() != only.ids.join() || m.label.toLowerCase() != only.label.toLowerCase()) distinct++;
      only = m;
    }
    for (final x in normal) {
      // "chuyển 500k cho Nam từ BIDV": ví nguồn đứng trước ví nhận
      final own = byLine[x]!.where((m) => m.role != _Role.to).firstOrNull ?? byLine[x]!.firstOrNull;
      if (own != null) {
        _pick(own, x.currency, (id, choices, why) {
          x
            ..accountId = id
            ..accountChoices = choices;
          if (why != null) x.needs[DraftNeed.account] = why;
        });
      } else {
        missing.add(x);
      }
    }
    if (missing.isEmpty) return;
    if (only == null) {
      final d = c.accounts.where((a) => a.id == c.defaultAccountId).firstOrNull;
      for (final x in missing) {
        if (d != null && d.currency == x.currency) {
          x.accountId = d.id;
        } else {
          x.needs[DraftNeed.account] = c.accounts.any((a) => a.currency == x.currency) ? 'Chọn ví ${x.currency}' : 'Chưa có ví ${x.currency}';
        }
      }
      return;
    }
    // Một khoản duy nhất + ví ở đoạn riêng ("phở 45k, bằng BIDV") thì không có gì phải hỏi.
    if (normal.length == 1 && distinct == 1) {
      _pick(only, normal.single.currency, (id, choices, why) {
        normal.single
          ..accountId = id
          ..accountChoices = choices;
        if (why != null) normal.single.needs[DraftNeed.account] = why;
      });
      return;
    }
    for (final x in missing) {
      x.needs[DraftNeed.account] = distinct == 1 ? 'Khoản này cũng dùng ${only.label}?' : 'Chưa rõ dùng ví nào';
    }
    if (distinct == 1 && only.ids.isNotEmpty) {
      final cur = {
        for (final a in c.accounts)
          if (only.ids.contains(a.id)) a.currency,
      };
      hints.add(
        BatchHint.account(only.ids, [
          for (final x in normal)
            if (cur.contains(x.currency)) x.id,
        ]),
      );
    }
  }

  // ---------------------------------------------------------------- Danh mục

  void _category(DraftLine line) {
    if (line.type == 3) return;
    line.categoryId = guessCategory(line.note, line.type, c);
    if (line.categoryId == null) line.needs[DraftNeed.category] = 'Chọn danh mục';
  }
}

/// Đoán danh mục cho [note]: quy tắc người dùng nhớ → tên danh mục đang có → từ khoá có sẵn. null = không chắc.
String? guessCategory(String note, int type, QuickContext c) {
  final t = VnText(note);
  final cats = c.categories.where((x) => x.type == type).toList();
  final fold = ' ${ruleKey(note)} ';
  String? hit;
  var best = 0;
  for (final r in c.rules.entries) {
    if (r.key.length > best && fold.contains(' ${r.key} ') && cats.any((x) => x.id == r.value)) {
      best = r.key.length;
      hit = r.value;
    }
  }
  if (hit != null) return hit;

  String? named(String name) {
    final same = cats.where((x) => foldVn(composeVn(x.name)) == foldVn(name)).toList();
    return same.length == 1 ? same.single.id : null; // trùng tên → không đoán
  }

  for (final x in cats) {
    final words = x.name.trim().split(RegExp(r'\s+'));
    final at = t.find(composeVn(x.name.trim())).firstOrNull;
    if (at == null) continue;
    // Tên một chữ ("Điện", "Nước") không được khớp giữa chừng: "điện thoại", "nước ngọt".
    if (words.length == 1 && !(at.$1 == 0 && at.$2 == t.fold.length)) continue;
    if (x.name.length * 2 <= best) continue;
    best = x.name.length * 2;
    hit = named(x.name);
  }
  for (final e in (type == 2 ? _incomeWords : _expenseWords).entries) {
    for (final k in e.key.split('|')) {
      if (k.length <= best || t.find(k).isEmpty) continue;
      // Từ khoá dài nhất quyết định, kể cả khi chưa có danh mục phù hợp ("tiền điện thoại" không rơi về "Điện").
      best = k.length;
      hit = e.value.map(named).nonNulls.firstOrNull;
    }
  }
  return hit;
}

/// Khoá quy tắc phân loại: bỏ dấu, bỏ số, gọn khoảng trắng.
String ruleKey(String note) => foldVn(composeVn(note)).split(RegExp(r'[^a-z0-9]+')).where((w) => w.isNotEmpty && !RegExp(r'^\d').hasMatch(w)).join(' ');
