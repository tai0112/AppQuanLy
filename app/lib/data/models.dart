import 'dart:convert';

// Mô hình dữ liệu dạng "extension type" bọc Map JSON: không tốn chi phí, dễ đồng bộ nguyên bản với server.
// Enum lưu số nguyên giống server (LHT.Domain.Enums).

// Bộ đệm đọc ngày giờ: cùng một chuỗi ISO chỉ parse 1 lần cho cả app (DateTime bất biến nên dùng chung an toàn).
// Màn Lịch trình / Giao dịch đọc lại ngày giờ rất nhiều lần mỗi khung hình → tiết kiệm đáng kể.
final _dtCache = <String, DateTime>{};
final _dCache = <String, DateTime>{};

DateTime? _cached(Map<String, DateTime> cache, String s, DateTime? Function(String) parse) {
  final hit = cache[s];
  if (hit != null) return hit;
  final p = parse(s);
  if (p != null) {
    if (cache.length > 50000) cache.clear();
    cache[s] = p;
  }
  return p;
}

DateTime? _dt(Object? v) => v == null ? null : _cached(_dtCache, v as String, (s) => DateTime.tryParse(s)?.toLocal());
DateTime? _d(Object? v) => v == null ? null : _cached(_dCache, v as String, (s) => DateTime.tryParse(s)?.toLocal());
double _num(Object? v) => v == null ? 0 : (v as num).toDouble();

class TxType {
  static const expense = 1, income = 2, transfer = 3;
}

/// Loại danh mục (khớp CategoryType phía server; chỉ thêm mới, không đổi số cũ).
class CatType {
  static const expense = 1, income = 2, event = 3, activity = 4, jar = 5;
}

class AccType {
  static const cash = 1, bank = 2, ewallet = 3, credit = 4, other = 99;
  static const names = {cash: 'Tiền mặt', bank: 'Ngân hàng', ewallet: 'Ví điện tử', credit: 'Thẻ tín dụng', other: 'Khác'};
  static const icons = {cash: 'payments', bank: 'account_balance', ewallet: 'phone_iphone', credit: 'credit_card', other: 'account_balance_wallet'};
}

extension type Currency(Map<String, dynamic> m) {
  String get id => m['id'];
  String get code => m['code'];
  String get name => m['name'] ?? code;
  String get symbol => m['symbol'] ?? code;
  int get decimals => (m['decimals'] as num?)?.toInt() ?? 0;
  bool get symbolBefore => m['symbolPosition'] == 2;
  bool get isBase => m['isBase'] == true;

  /// Máy chủ tự cập nhật tỷ giá hằng ngày cho tiền này (mặc định bật).
  bool get autoRate => m['autoRate'] != false;
}

extension type ExchangeRate(Map<String, dynamic> m) {
  String get from => m['fromCode'];
  String get to => m['toCode'];
  double get rate => _num(m['rate']);
  DateTime get effectiveDate => _d(m['effectiveDate']) ?? DateTime(2000);

  /// Do job tỷ giá tự động của máy chủ ghi (Vietcombank / open.er-api.com); 0 = nhập tay.
  bool get isAuto => (m['source'] as num?)?.toInt() == 1;
}

extension type Account(Map<String, dynamic> m) {
  String get id => m['id'];
  String get name => m['name'] ?? '';
  int get type => (m['type'] as num?)?.toInt() ?? 1;
  String? get icon => m['icon'];
  String? get color => m['color'];
  String get currencyCode => m['currencyCode'] ?? 'VND';
  double get openingBalance => _num(m['openingBalance']);
  bool get includeInTotal => m['includeInTotal'] != false;
  int get sortOrder => (m['sortOrder'] as num?)?.toInt() ?? 0;
  bool get isArchived => m['isArchived'] == true;
}

extension type Category(Map<String, dynamic> m) {
  String get id => m['id'];
  String get name => m['name'] ?? '';
  int get type => (m['type'] as num?)?.toInt() ?? 1;
  String? get parentId => m['parentId'];
  String? get icon => m['icon'];
  String? get color => m['color'];
  int get sortOrder => (m['sortOrder'] as num?)?.toInt() ?? 0;
}

extension type Txn(Map<String, dynamic> m) {
  String get id => m['id'];
  int get type => (m['type'] as num?)?.toInt() ?? 1;
  double get amount => _num(m['amount']);
  String get currencyCode => m['currencyCode'] ?? 'VND';
  String get accountId => m['accountId'];
  String? get toAccountId => m['toAccountId'];
  double? get toAmount => m['toAmount'] == null ? null : _num(m['toAmount']);
  String? get categoryId => m['categoryId'];
  String? get categoryName => m['categoryName'];
  String? get accountName => m['accountName'];
  DateTime get occurredAt => _dt(m['occurredAt']) ?? DateTime.now();
  String? get note => m['note'];
  String? get location => m['location'];
  double? get latitude => m['latitude'] == null ? null : _num(m['latitude']);
  double? get longitude => m['longitude'] == null ? null : _num(m['longitude']);
  String? get eventId => m['eventId'];
  String? get jarId => m['jarId'];

  /// Giao dịch chi từ hũ (cùng nghiệp vụ với lần rút hũ) → chỉ sửa / hoàn tác tại màn hũ.
  String? get operationId => m['operationId'];
  String? get recurringRuleId => m['recurringRuleId'];
}

/// Loại chủ của ảnh đính kèm — khớp AttachmentOwnerType phía server. Mọi tra cứu / xoá / đếm ảnh theo CẶP (loại, id chủ):
/// cùng một GUID có thể là giao dịch và khoản nợ.
abstract final class AttachmentOwner {
  static const transaction = 1;
  static const event = 2;
  static const post = 3;
  static const message = 4;
  static const electricityBill = 5;
  static const savingsJar = 6;
  static const debt = 7;
  static const debtPayment = 8;

  /// Loại ảnh của bản ghi [m] (bản cũ thiếu trường = ảnh giao dịch).
  static int of(Map<String, dynamic> m) => (m['ownerType'] as num?)?.toInt() ?? transaction;
  static String key(int ownerType, String ownerId) => '$ownerType|$ownerId';
}

extension type Attachment(Map<String, dynamic> m) {
  String get id => m['id'];
  int get ownerType => AttachmentOwner.of(m);
  String get ownerId => m['ownerId'];
  String get fileId => m['fileId'];
  int get sortOrder => (m['sortOrder'] as num?)?.toInt() ?? 0;

  /// Máy chủ từ chối liên kết ảnh (vd thanh toán cha bị từ chối, file lỗi) — ảnh vẫn giữ trên máy chờ người dùng xử lý.
  String? get syncError => m['_syncError'] as String?;
}

extension type Budget(Map<String, dynamic> m) {
  String get id => m['id'];
  String get name => m['name'] ?? '';
  int get scope => (m['scope'] as num?)?.toInt() ?? 1; // 1 tổng, 2 danh mục, 3 tài khoản
  String? get refId => m['refId'];
  int get period => (m['period'] as num?)?.toInt() ?? 3; // 1 ngày, 2 tuần, 3 tháng, 4 năm
  double get limit => _num(m['limitAmount']);
  String get currencyCode => m['currencyCode'] ?? 'VND';
  int get warnPercent => (m['warnPercent'] as num?)?.toInt() ?? 80;
  bool get isActive => m['isActive'] != false;
}

extension type Jar(Map<String, dynamic> m) {
  String get id => m['id'];
  String get name => m['name'] ?? '';
  String? get icon => m['icon'];
  String? get color => m['color'];
  double get target => _num(m['targetAmount']);
  String get currencyCode => m['currencyCode'] ?? 'VND';
  DateTime? get deadline => _d(m['deadline']);
  bool get isClosed => m['isClosed'] == true;
  String? get coverFileId => m['coverFileId'];

  /// Danh mục hũ (loại 5); null / đã xoá = "Chưa phân loại".
  String? get categoryId => m['categoryId'];
  String? get note => m['note'];
  bool get hasSpendingGoal => m['hasSpendingGoal'] == true;
  String? get productUrl => m['productUrl'];

  /// 1 thấp, 2 bình thường, 3 cao.
  int get priority => ((m['priority'] as num?)?.toInt() ?? 2).clamp(1, 3);
  double? get plannedMonthly => m['plannedMonthlyAmount'] == null ? null : _num(m['plannedMonthlyAmount']);
  bool get remindEnabled => m['remindEnabled'] == true;
  DateTime? get completedAt => _dt(m['completedAt']);
  double? get actualCost => m['actualCost'] == null ? null : _num(m['actualCost']);
  String? get completionOperationId => m['completionOperationId'];
  DateTime get createdAt => _dt(m['createdAt']) ?? DateTime.now();
}

extension type JarTxn(Map<String, dynamic> m) {
  String get id => m['id'];
  String get jarId => m['jarId'];
  String? get accountId => m['accountId'];
  double get amount => _num(m['amount']);
  String? get note => m['note'];
  DateTime get occurredAt => _dt(m['occurredAt']) ?? DateTime.now();

  /// Thuộc nghiệp vụ chi thực hiện mục tiêu (rút hũ + giao dịch chi cùng Id).
  String? get operationId => m['operationId'];
}

/// Hướng công nợ: 1 = Cho vay (phải thu), 2 = Đi vay (phải trả).
class DebtKind {
  static const lend = 1;
  static const borrow = 2;
  static const names = {lend: 'Cho vay', borrow: 'Đi vay'};
}

enum DebtStatus { open, dueSoon, overdue, settled }

extension type Debt(Map<String, dynamic> m) {
  String get id => m['id'];
  int get kind => (m['kind'] as num?)?.toInt() ?? DebtKind.lend;
  bool get isLend => kind == DebtKind.lend;
  bool get isBorrow => kind == DebtKind.borrow;
  String get person => (m['person'] as String?) ?? '';
  double get amount => _num(m['amount']);
  String get currencyCode => (m['currencyCode'] as String?) ?? 'VND';
  String? get accountId => m['accountId'] as String?;
  DateTime get occurredAt => _dt(m['occurredAt']) ?? DateTime.now();
  DateTime? get dueDate => _d(m['dueDate']);
  String? get note => m['note'] as String?;
  String? get syncError => m['_syncError'] as String?;
}

extension type DebtPayment(Map<String, dynamic> m) {
  String get id => m['id'];
  String get debtId => m['debtId'];
  double get amount => _num(m['amount']);
  String? get accountId => m['accountId'] as String?;
  DateTime get occurredAt => _dt(m['occurredAt']) ?? DateTime.now();
  String? get note => m['note'] as String?;
  String? get syncError => m['_syncError'] as String?;
}

extension type PriceTable(Map<String, dynamic> m) {
  String get id => m['id'];
  String get name => m['name'] ?? '';
  double get vat => _num(m['vatPercent']);
  double get fixedFee => _num(m['fixedFee']);
  bool get isDefault => m['isDefault'] == true;
}

extension type Tier(Map<String, dynamic> m) {
  String get id => m['id'];
  String get tableId => m['priceTableId'];
  int get order => (m['tierOrder'] as num?)?.toInt() ?? 0;
  int get from => (m['fromKwh'] as num?)?.toInt() ?? 0;
  int? get to => (m['toKwh'] as num?)?.toInt();
  double get price => _num(m['price']);
}

/// Công tơ điện của một tầng/phòng. kind: 1 = nhà dùng (khoản chi), 2 = cho thuê (khoản thu).
extension type Meter(Map<String, dynamic> m) {
  static const selfUse = 1, rented = 2;
  String get id => m['id'];
  String get name => m['name'] ?? '';
  int get kind => (m['kind'] as num?)?.toInt() ?? selfUse;
  bool get isRented => kind == rented;
  String? get tenantName => m['tenantName'];
  String get tableId => m['priceTableId'];
  int get initialIndex => (m['initialIndex'] as num?)?.toInt() ?? 0;
  String? get categoryId => m['categoryId'];
  String? get accountId => m['accountId'];
  int get sortOrder => (m['sortOrder'] as num?)?.toInt() ?? 0;
  bool get isArchived => m['isArchived'] == true;
  String? get note => m['note'];
}

extension type Bill(Map<String, dynamic> m) {
  String get id => m['id'];
  String? get meterId => m['meterId'];
  String get tableId => m['priceTableId'];
  DateTime get period => _d(m['period']) ?? DateTime.now();
  int? get oldIndex => (m['oldIndex'] as num?)?.toInt();
  int? get newIndex => (m['newIndex'] as num?)?.toInt();
  int get kwh => (m['kwh'] as num?)?.toInt() ?? 0;
  double get amount => _num(m['amount']);
  String? get transactionId => m['transactionId'];
}

extension type LoveCounter(Map<String, dynamic> m) {
  String get id => m['id'];
  DateTime get startDate => _d(m['startDate']) ?? DateTime.now();
  String get partnerName => m['partnerName'] ?? '';
  DateTime? get partnerBirthday => _d(m['partnerBirthday']);
  String? get myPhoto => m['myPhotoFileId'];
  String? get partnerPhoto => m['partnerPhotoFileId'];

  /// Tài khoản (trong bạn bè) của người ấy, nếu đã liên kết.
  String? get partnerUserId => m['partnerUserId'];
  int get reminderDays => (m['milestoneReminderDays'] as num?)?.toInt() ?? 3;
}

extension type CyclePeriod(Map<String, dynamic> m) {
  String get id => m['id'];
  int get subject => (m['subject'] as num?)?.toInt() ?? 1;
  DateTime get start => _d(m['startDate'])!;
  DateTime? get end => _d(m['endDate']);
  int? get flow => (m['flow'] as num?)?.toInt();
  String? get note => m['note'];
}

extension type CycleSettings(Map<String, dynamic> m) {
  String get id => m['id'];
  int get subject => (m['subject'] as num?)?.toInt() ?? 1;
  int get cycleDays => (m['defaultCycleDays'] as num?)?.toInt() ?? 28;
  int get periodDays => (m['defaultPeriodDays'] as num?)?.toInt() ?? 5;
  int get lutealDays => (m['lutealDays'] as num?)?.toInt() ?? 14;
  int get fertileBefore => (m['fertileDaysBefore'] as num?)?.toInt() ?? 5;
  int get fertileAfter => (m['fertileDaysAfter'] as num?)?.toInt() ?? 1;
  bool get syncEnabled => m['syncEnabled'] == true;

  Map<String, dynamic> get _rem {
    try {
      return (jsonDecode(m['remindersJson'] as String? ?? '{}') as Map).cast<String, dynamic>();
    } catch (_) {
      return {};
    }
  }

  /// Thông báo chu kỳ mỗi ngày (mặc định bật) lúc [remindHour]:[remindMinute].
  bool get dailyRemind => _rem['daily'] != false;
  int get remindHour => (_rem['hour'] as num?)?.toInt() ?? 8;
  int get remindMinute => (_rem['minute'] as num?)?.toInt() ?? 0;
}

extension type AppSettingsRec(Map<String, dynamic> m) {
  String get id => m['id'];
  String get theme => m['theme'] ?? 'system';
  String? get primaryColor => m['primaryColor'];
  String get baseCurrency => m['baseCurrencyCode'] ?? 'VND';
  int get monthStartDay => (m['financeMonthStartDay'] as num?)?.toInt() ?? 1;
  String? get menuLayoutJson => m['menuLayoutJson'];
  String? get defaultAccountId => m['defaultAccountId'];
  bool get rememberLastAccount => m['rememberLastAccount'] == true;
}

/// Nguồn tiền: tiền mặt hoặc tài khoản (ngân hàng / ví điện tử / thẻ / khác).
enum MoneySource { all, cash, account }

extension AccountSourceX on Account {
  bool get isCash => type == AccType.cash;
  bool matches(MoneySource s) => s == MoneySource.all || (s == MoneySource.cash) == isCash;
}

extension type EventRec(Map<String, dynamic> m) {
  String get id => m['id'];
  String get userId => m['userId'] ?? '';
  String get title => m['title'] ?? '';
  DateTime get startAt => _dt(m['startAt']) ?? DateTime.now();
  DateTime? get endAt => _dt(m['endAt']);
  bool get isAllDay => m['isAllDay'] == true;
  String? get location => m['location'];
  String? get note => m['note'];
  int get kind => (m['kind'] as num?)?.toInt() ?? 99; // cũ: 1 đi chơi, 2 công việc, 99 khác
  String? get categoryId => m['categoryId'];
  String? get color => m['color'];
  String? get rrule => m['rRule'];
  DateTime? get repeatUntil => _d(m['repeatUntil']);
  int? get remindBefore => (m['remindBeforeMinutes'] as num?)?.toInt();
  String? get coverFileId => m['coverFileId'];
  double? get estimatedCost => m['estimatedCost'] == null ? null : _num(m['estimatedCost']);

  // Ngày quan trọng (đọc an toàn cho dữ liệu cũ: thiếu / sai kiểu → mặc định)
  bool get isImportant => m['isImportant'] == true;
  int get countdownMode => (m['countdownMode'] as num?)?.toInt() == 2 ? 2 : 1; // 1 đếm ngược, 2 đếm xuôi
  int get calendarType => (m['calendarType'] as num?)?.toInt() == 2 ? 2 : 1; // 1 dương, 2 âm
  String? get lunarDateJson => m['lunarDateJson'] is String ? m['lunarDateJson'] as String : null;
  String? get reminderOffsetsJson => m['reminderOffsetsJson'] is String ? m['reminderOffsetsJson'] as String : null;
}

extension type EventPhoto(Map<String, dynamic> m) {
  String get id => m['id'];
  String get eventId => m['eventId'];
  DateTime? get occurrenceDate => _d(m['occurrenceDate']);
  String? get eventItemId => m['eventItemId'];
  String get fileId => m['fileId'];
  String? get caption => m['caption'];
}

extension type EventParticipant(Map<String, dynamic> m) {
  String get eventId => m['eventId'];
  String get userId => m['participantUserId'];
  int get status => (m['status'] as num?)?.toInt() ?? 1; // 1 mời, 2 đồng ý, 3 từ chối
  int get role => (m['role'] as num?)?.toInt() ?? 2;
}

/// Hoạt động theo giờ trong lịch trình (VD 07:00 Ăn sáng).
extension type EventItemRec(Map<String, dynamic> m) {
  String get id => m['id'];
  String get eventId => m['eventId'];
  String? get occurrenceDate => m['occurrenceDate'];
  String get title => m['title'] ?? '';
  String? get location => m['location'];
  String? get note => m['note'];
  String? get icon => m['icon'];
  double? get cost => m['cost'] == null ? null : _num(m['cost']);
  bool get isDone => m['isDone'] == true;

  /// "07:30:00" → (7, 30)
  (int, int) get start => parseTime(m['startTime'] as String?) ?? (0, 0);
  (int, int)? get end => parseTime(m['endTime'] as String?);
  int get startMinutes => start.$1 * 60 + start.$2;

  /// Số ngày giờ kết thúc lệch so với ngày của hoạt động (0 = cùng ngày, 1 = hôm sau…). Dữ liệu cũ thiếu → 0.
  int get endDayOffset {
    final v = m['endDayOffset'];
    return v is num && v.isFinite ? v.toInt().clamp(0, 7) : 0;
  }

  /// Phút kết thúc tính từ 00:00 ngày của hoạt động (> 1440 khi qua đêm). Không có giờ kết thúc → +60 phút.
  /// Dữ liệu cũ có kết thúc ≤ bắt đầu mà không có lệch ngày: KHÔNG tự suy thành qua đêm, chỉ vẽ tối thiểu 15 phút.
  int get endAbsMinutes {
    final e = end;
    if (e == null) return startMinutes + 60;
    final abs = e.$1 * 60 + e.$2 + endDayOffset * 24 * 60;
    return abs > startMinutes ? abs : startMinutes + 15;
  }
}

(int, int)? parseTime(String? s) {
  if (s == null || !s.contains(':')) return null;
  final p = s.split(':');
  return (int.tryParse(p[0]) ?? 0, int.tryParse(p[1]) ?? 0);
}

String timeStr((int, int) t) => '${t.$1.toString().padLeft(2, '0')}:${t.$2.toString().padLeft(2, '0')}';
String timeIso((int, int) t) => '${timeStr(t)}:00';

/// Cách lặp của nhắc nhở (khớp LHT.Domain.Enums.ReminderRepeat).
class ReminderRepeat {
  static const daily = 1, weekdays = 2, dates = 3;
}

/// Nhắc nhở tự đặt: một hoặc nhiều giờ trong ngày, lặp hằng ngày / theo thứ / từng ngày cụ thể.
extension type Reminder(Map<String, dynamic> m) {
  String get id => m['id'];
  String get title => m['title'] ?? '';
  String? get note => m['note'];
  String? get icon => m['icon'];
  String? get color => m['color'];
  int get repeatMode => (m['repeatMode'] as num?)?.toInt() ?? ReminderRepeat.daily;
  bool get isActive => m['isActive'] != false;
  int get sortOrder => (m['sortOrder'] as num?)?.toInt() ?? 0;

  /// "07:30,21:00" → [(7,30), (21,0)], đã sắp xếp.
  List<(int, int)> get times {
    final out = <(int, int)>[];
    for (final s in (m['times'] as String? ?? '').split(',')) {
      final t = parseTime(s.trim());
      if (t != null) out.add(t);
    }
    return out..sort((a, b) => (a.$1 * 60 + a.$2).compareTo(b.$1 * 60 + b.$2));
  }

  /// 1 = Thứ 2 ... 7 = Chủ nhật.
  Set<int> get weekdays => {
    for (final s in (m['weekdays'] as String? ?? '').split(','))
      if (int.tryParse(s.trim()) case final d? when d >= 1 && d <= 7) d,
  };

  /// Các ngày cụ thể (yyyy-MM-dd), đã sắp xếp.
  List<String> get dates => ((m['dates'] as String? ?? '').split(',').map((s) => s.trim()).where((s) => s.length == 10).toSet().toList())..sort();
}

/// Quy tắc giao dịch tự động định kỳ (hằng ngày, hằng tuần, hằng tháng, hằng năm).
extension type RecurringRule(Map<String, dynamic> m) {
  String get id => m['id'];
  String get name => m['name'] ?? '';
  String get templateJson => m['templateJson'] ?? '{}';
  String get rrule => m['rRule'] ?? m['rrule'] ?? '';
  DateTime get nextRunAt => _dt(m['nextRunAt']) ?? DateTime.now();
  bool get isActive => m['isActive'] != false;

  Map<String, dynamic> get template {
    try {
      return (jsonDecode(templateJson) as Map).cast<String, dynamic>();
    } catch (_) {
      return const {};
    }
  }

  int get type => (template['type'] as num?)?.toInt() ?? TxType.expense;
  double get amount => _num(template['amount']);
  String get currencyCode => template['currencyCode'] ?? 'VND';
  String? get accountId => template['accountId'];
  String? get toAccountId => template['toAccountId'];
  String? get categoryId => template['categoryId'];
  String? get note => template['note'];
}
