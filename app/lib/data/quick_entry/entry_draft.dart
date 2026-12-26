// Bản nháp nhập nhiều giao dịch, dùng chung cho văn bản (đợt 1A), giọng nói (1B) và ảnh (đợt 2).
// Dart thuần: không phụ thuộc Flutter, kho dữ liệu hay mạng.

/// Nguồn của bản nháp / của từng dòng.
enum EntrySource { text, voice, image, manual }

/// Trường cần người dùng xác nhận trước khi được ghi sổ (kèm lý do hiển thị).
enum DraftNeed { amount, type, date, account, toAccount, category }

/// Trường người dùng đã tự sửa — phân tích lại câu không được ghi đè.
enum DraftField { type, amount, date, account, toAccount, category, note }

enum DraftStatus {
  /// Chưa ghi.
  draft,

  /// Đã ghi vào kho trên máy (id giao dịch = id dòng) và đã xác nhận ghi đĩa.
  saved,

  /// Đã gửi lệnh ghi nhưng quá 2 giây chưa xác nhận: "Đang xác nhận lưu", tiếp tục theo dõi đúng thao tác đó, không ghi chồng.
  pending,

  /// Người dùng chọn dùng khoản đã có ([DraftLine.linkedId]) — không ghi thêm.
  linked,

  /// Lần ghi gần nhất lỗi — thử lại đúng dòng này.
  failed;

  bool get done => this == saved || this == linked;

  /// Không sửa, không ghi lại được: đã xong hoặc đang chờ xác nhận ghi.
  bool get locked => done || this == pending;
}

/// Một dòng nháp. [id] cấp một lần, cũng là ID giao dịch sẽ ghi → ghi lại bao nhiêu lần cũng chỉ một bản ghi.
class DraftLine {
  DraftLine({
    required this.id,
    this.source = EntrySource.text,
    this.sourceKey = '',
    this.type = 1,
    this.amount,
    this.currency = 'VND',
    List<double>? amountChoices,
    required this.at,
    this.timeApprox = false,
    this.accountId,
    List<String>? accountChoices,
    this.toAccountId,
    List<String>? toAccountChoices,
    this.categoryId,
    this.note = '',
    this.debtLike = false,
    Map<DraftNeed, String>? needs,
    Set<DraftField>? edited,
    this.selected = true,
    this.status = DraftStatus.draft,
    this.linkedId,
    this.duplicateOk = false,
    this.segment = '',
    Map<String, String>? keptWith,
  }) : amountChoices = amountChoices ?? [],
       accountChoices = accountChoices ?? [],
       toAccountChoices = toAccountChoices ?? [],
       needs = needs ?? {},
       edited = edited ?? {},
       keptWith = keptWith ?? {};

  String id;
  final EntrySource source;

  /// Đoạn câu (bỏ dấu, gọn khoảng trắng) sinh ra dòng này — chỉ để khớp dòng khi phân tích lại.
  String sourceKey;

  /// 1 chi, 2 thu, 3 chuyển giữa hai ví (khớp TxType).
  int type;

  /// null = chưa biết (không bao giờ thay bằng 0).
  double? amount;
  String currency;
  List<double> amountChoices;
  DateTime at;

  /// Giờ chỉ là đề xuất ("sáng nay", "hôm qua"), không phải giờ người dùng nói.
  bool timeApprox;
  String? accountId;
  List<String> accountChoices;
  String? toAccountId;
  List<String> toAccountChoices;
  String? categoryId;
  String note;

  /// Giống khoản vay / nợ → gợi ý mở Công nợ.
  bool debtLike;
  final Map<DraftNeed, String> needs;
  final Set<DraftField> edited;
  bool selected;
  DraftStatus status;
  String? linkedId;

  /// Người dùng đã xem cảnh báo nghi trùng và chọn "Vẫn lưu".
  bool duplicateOk;

  /// Lượt nói sinh ra dòng này (chỉ dòng nguồn giọng nói). Dùng để so trùng giữa các lượt và bỏ lại cả lượt vừa nói.
  String segment;

  /// Các dòng khác trong nháp mà người dùng đã xem cảnh báo giống và chọn giữ cả hai: ID dòng kia → dữ liệu dùng để so lúc xác nhận.
  /// Dữ liệu một trong hai dòng đổi thì xác nhận không còn hiệu lực. Tách khỏi [duplicateOk] (trùng với sổ).
  /// Nháp cũ chỉ có cờ "repeatOk", không biết đã giữ cặp nào → không đọc, dòng còn giống thì hỏi lại.
  final Map<String, String> keptWith;

  /// Người dùng đặt [f] → gỡ yêu cầu xác nhận tương ứng.
  void markEdited(DraftField f) {
    edited.add(f);
    needs.remove(_needOf[f]);
  }

  static const _needOf = {
    DraftField.type: DraftNeed.type,
    DraftField.amount: DraftNeed.amount,
    DraftField.date: DraftNeed.date,
    DraftField.account: DraftNeed.account,
    DraftField.toAccount: DraftNeed.toAccount,
    DraftField.category: DraftNeed.category,
  };

  Map<String, dynamic> toJson() => {
    'id': id,
    'source': source.name,
    'sourceKey': sourceKey,
    'type': type,
    'amount': amount,
    'currency': currency,
    'amountChoices': amountChoices,
    'at': at.toIso8601String(),
    'timeApprox': timeApprox,
    'accountId': accountId,
    'accountChoices': accountChoices,
    'toAccountId': toAccountId,
    'toAccountChoices': toAccountChoices,
    'categoryId': categoryId,
    'note': note,
    'debtLike': debtLike,
    'needs': {for (final e in needs.entries) e.key.name: e.value},
    'edited': [for (final e in edited) e.name],
    'selected': selected,
    'status': status.name,
    'linkedId': linkedId,
    'duplicateOk': duplicateOk,
    if (segment.isNotEmpty) 'segment': segment,
    if (keptWith.isNotEmpty) 'keptWith': keptWith,
  };

  static DraftLine fromJson(Map<String, dynamic> m) => DraftLine(
    id: m['id'] as String,
    source: EntrySource.values.asNameMap()[m['source']] ?? EntrySource.text,
    sourceKey: m['sourceKey'] as String? ?? '',
    type: (m['type'] as num?)?.toInt() ?? 1,
    amount: (m['amount'] as num?)?.toDouble(),
    currency: m['currency'] as String? ?? 'VND',
    amountChoices: [for (final v in m['amountChoices'] as List? ?? const []) (v as num).toDouble()],
    at: DateTime.parse(m['at'] as String),
    timeApprox: m['timeApprox'] == true,
    accountId: m['accountId'] as String?,
    accountChoices: (m['accountChoices'] as List?)?.cast<String>().toList(),
    toAccountId: m['toAccountId'] as String?,
    toAccountChoices: (m['toAccountChoices'] as List?)?.cast<String>().toList(),
    categoryId: m['categoryId'] as String?,
    note: m['note'] as String? ?? '',
    debtLike: m['debtLike'] == true,
    needs: {for (final e in (m['needs'] as Map? ?? const {}).entries) ?DraftNeed.values.asNameMap()[e.key]: e.value as String},
    edited: {for (final e in m['edited'] as List? ?? const []) ?DraftField.values.asNameMap()[e]},
    selected: m['selected'] != false,
    status: DraftStatus.values.asNameMap()[m['status']] ?? DraftStatus.draft,
    linkedId: m['linkedId'] as String?,
    duplicateOk: m['duplicateOk'] == true,
    segment: m['segment'] as String? ?? '',
    keptWith: {
      if (m['keptWith'] case final Map k)
        for (final e in k.entries)
          if (e.value case final String v) '${e.key}': v,
    },
  );
}

/// Câu nhắc MỘT ví / MỘT ngày cho nhiều khoản mà không rõ phạm vi → hỏi "Áp dụng … cho cả N khoản".
class BatchHint {
  const BatchHint.account(this.accountIds, this.lineIds) : day = null;
  const BatchHint.date(DateTime this.day, this.lineIds) : accountIds = const [];
  const BatchHint._(this.accountIds, this.day, this.lineIds);

  /// Các ví khớp tên (nhiều hơn một = trùng tên, phải chọn).
  final List<String> accountIds;
  final DateTime? day;
  final List<String> lineIds;

  DraftNeed get need => day == null ? DraftNeed.account : DraftNeed.date;

  Map<String, dynamic> toJson() => {'accountIds': accountIds, 'day': day?.toIso8601String(), 'lineIds': lineIds};
  static BatchHint fromJson(Map<String, dynamic> m) => BatchHint._(
    (m['accountIds'] as List).cast<String>(),
    m['day'] == null ? null : DateTime.parse(m['day'] as String),
    (m['lineIds'] as List).cast<String>(),
  );
}

/// Địa điểm người dùng chủ động mang vào (mở từ nơi quen) — không bao giờ là GPS tự lấy.
typedef DraftPlace = ({String name, double? lat, double? lng});

/// Đoạn câu gõ mà người dùng đã bỏ: ID dòng cũ và khoá đoạn ([DraftLine.sourceKey]).
typedef DroppedText = ({String id, String key});

/// Phần chữ của một đoạn, bỏ số tiền: "cà phê 25k" và "cà phê 30k" là cùng một đoạn đang được sửa số.
String segmentWords(String sourceKey) => sourceKey.replaceAll(RegExp(r'[\d.,]+\w*'), '').trim();

/// Bỏ khỏi [parsed] các đoạn đã bị người dùng bỏ dòng. Mỗi dấu chỉ bỏ MỘT đoạn (gõ thêm "cà phê 25k" lần nữa là khoản mới).
/// Trả các dòng còn lại và những dấu vẫn còn khớp với câu.
(List<DraftLine>, List<DroppedText>) skipDropped(List<DraftLine> parsed, List<DroppedText> dropped) {
  if (dropped.isEmpty) return (parsed, dropped);
  final left = [...parsed];
  final keep = <DroppedText>[];
  final loose = <DroppedText>[];
  for (final d in dropped) {
    final i = left.indexWhere((l) => l.sourceKey == d.key);
    if (i < 0) {
      loose.add(d);
      continue;
    }
    left.removeAt(i);
    keep.add(d);
  }
  for (final d in loose) {
    final w = segmentWords(d.key);
    final i = w.isEmpty ? -1 : left.indexWhere((l) => segmentWords(l.sourceKey) == w);
    if (i < 0) continue; // đoạn không còn trong câu
    keep.add((id: d.id, key: left.removeAt(i).sourceKey));
  }
  return (left, keep);
}

/// Một đợt nhập.
class EntryDraft {
  EntryDraft({
    required this.batchId,
    required this.source,
    required this.createdAt,
    this.text = '',
    this.textWaiting = false,
    List<DraftLine>? lines,
    List<BatchHint>? hints,
    this.place,
    Set<String>? deletedIds,
    List<DroppedText>? dropped,
    this.day,
  }) : lines = lines ?? [],
       hints = hints ?? [],
       deletedIds = deletedIds ?? {},
       dropped = dropped ?? [];

  final String batchId;
  final EntrySource source;
  final DateTime createdAt;

  /// Câu đang gõ (để mở lại ô nhập). Chỉ nằm trong bản nháp trên máy, không ghi nhật ký, không gửi đi.
  String text;

  /// Câu gõ chưa vào được [lines] (lỗi, hoặc quá số dòng): các dòng là của câu trước đó, chưa được lưu.
  bool textWaiting;
  List<DraftLine> lines;
  List<BatchHint> hints;
  DraftPlace? place;

  /// Chỉ dùng trong biên nhận: ID các khoản người dùng đã xoá (dấu xoá tối thiểu), giữ cả khi kho đã bỏ bản ghi xoá mềm.
  Set<String> deletedIds;

  /// Các đoạn của [text] mà người dùng đã bỏ dòng: phân tích lại câu (sửa chỗ khác, nói thêm, mở lại) không được dựng lại chúng.
  /// Đoạn không còn trong câu thì dấu cũng hết.
  List<DroppedText> dropped;

  /// Ngày đang chọn ở lịch lúc bắt đầu gõ: khoản không nhắc ngày thì vào ngày này. null = hôm nay.
  DateTime? day;

  bool get isEmpty => text.trim().isEmpty && lines.isEmpty;
  Iterable<DraftLine> get pending => lines.where((l) => !l.status.done);

  Map<String, dynamic> toJson() => {
    'v': 1,
    'batchId': batchId,
    'source': source.name,
    'createdAt': createdAt.toIso8601String(),
    'text': text,
    if (textWaiting) 'textWaiting': true,
    'lines': [for (final l in lines) l.toJson()],
    'hints': [for (final h in hints) h.toJson()],
    'place': place == null ? null : {'name': place!.name, 'lat': place!.lat, 'lng': place!.lng},
    if (deletedIds.isNotEmpty) 'deleted': deletedIds.toList(),
    if (dropped.isNotEmpty)
      'dropped': [
        for (final d in dropped) {'id': d.id, 'key': d.key},
      ],
    if (day != null) 'day': day!.toIso8601String(),
  };

  static EntryDraft fromJson(Map<String, dynamic> m) => EntryDraft(
    batchId: m['batchId'] as String,
    source: EntrySource.values.asNameMap()[m['source']] ?? EntrySource.text,
    createdAt: DateTime.parse(m['createdAt'] as String),
    text: m['text'] as String? ?? '',
    textWaiting: m['textWaiting'] == true,
    lines: [for (final l in m['lines'] as List? ?? const []) DraftLine.fromJson((l as Map).cast<String, dynamic>())],
    hints: [for (final h in m['hints'] as List? ?? const []) BatchHint.fromJson((h as Map).cast<String, dynamic>())],
    place: switch (m['place']) {
      final Map p => (name: p['name'] as String, lat: (p['lat'] as num?)?.toDouble(), lng: (p['lng'] as num?)?.toDouble()),
      _ => null,
    },
    deletedIds: {for (final id in m['deleted'] as List? ?? const []) ?(id is String ? id : null)},
    dropped: [
      for (final d in m['dropped'] as List? ?? const [])
        if (d case {'id': final String id, 'key': final String key}) (id: id, key: key),
    ],
    day: m['day'] is String ? DateTime.tryParse(m['day'] as String) : null,
  );
}

/// Ghép kết quả phân tích lại [parsed] vào các dòng đang có [old]: giữ ID, giữ mọi trường người dùng đã sửa, không đụng dòng đã ghi.
/// Dòng cũ không còn trong câu: đã ghi / đã sửa tay / tự thêm → giữ; chưa đụng tới → bỏ.
/// Dòng không sinh ra từ câu gõ (giọng nói, tự thêm) không bao giờ bị khớp, thay hay bỏ ở đây.
List<DraftLine> mergeParsed(List<DraftLine> old, List<DraftLine> parsed) {
  final fromText = old.where((l) => l.source == EntrySource.text).toList();
  final match = <DraftLine, DraftLine>{}; // mới → cũ
  final used = <DraftLine>{};
  void pair(bool Function(DraftLine n, DraftLine o) same) {
    for (final n in parsed) {
      if (match.containsKey(n)) continue;
      final o = fromText.where((o) => !used.contains(o) && same(n, o)).firstOrNull;
      if (o == null) continue;
      match[n] = o;
      used.add(o);
    }
  }

  String words(DraftLine l) => segmentWords(l.sourceKey);
  pair((n, o) => n.sourceKey == o.sourceKey);
  pair((n, o) => words(n).isNotEmpty && words(n) == words(o));
  // Cùng số dòng: đang gõ dở / sửa chữ trong một khoản → khớp theo vị trí.
  if (parsed.length == fromText.length) pair((n, o) => parsed.indexOf(n) == fromText.indexOf(o));

  final out = <DraftLine>[];
  for (final n in parsed) {
    final o = match[n];
    if (o == null) {
      out.add(n);
      continue;
    }
    if (o.status.locked) {
      out.add(o);
      continue;
    }
    n
      ..id = o.id
      ..selected = o.selected
      ..status = o.status
      ..duplicateOk = o.duplicateOk && n.amount == o.amount;
    _keepEdits(n, o);
    out.add(n);
  }
  out.addAll(old.where((o) => !used.contains(o) && (o.status.locked || o.edited.isNotEmpty || o.source != EntrySource.text)));
  return out;
}

/// [n] là bản phân tích mới của đúng dòng [o]: giữ ID, lựa chọn và mọi trường người dùng đã sửa.
void carryEdits(DraftLine n, DraftLine o) {
  n
    ..id = o.id
    ..selected = o.selected;
  _keepEdits(n, o);
}

void _keepEdits(DraftLine n, DraftLine o) {
  for (final f in o.edited) {
    switch (f) {
      case DraftField.type:
        n.type = o.type;
      case DraftField.amount:
        n
          ..amount = o.amount
          ..currency = o.currency
          ..amountChoices = [];
      case DraftField.date:
        n
          ..at = o.at
          ..timeApprox = o.timeApprox;
      case DraftField.account:
        n
          ..accountId = o.accountId
          ..accountChoices = [];
      case DraftField.toAccount:
        n
          ..toAccountId = o.toAccountId
          ..toAccountChoices = [];
      case DraftField.category:
        n.categoryId = o.categoryId;
      case DraftField.note:
        n.note = o.note;
    }
    n.markEdited(f);
  }
  // Loại do người dùng chọn: danh mục đoán theo loại khác không còn đúng.
  if (o.edited.contains(DraftField.type) && !o.edited.contains(DraftField.category)) n.categoryId = o.categoryId;
}
