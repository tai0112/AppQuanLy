// Lệnh nói để sửa NHÁP đang mở ("xóa khoản cà phê", "sửa tiền phở thành 40 nghìn"). Phân tích tại chỗ, chỉ chạy trên kết quả đã chốt.
// Không đụng giao dịch đã lưu, không lưu hộ, không tạo ví hay danh mục. Không rõ nghĩa thì hỏi hoặc từ chối, nháp giữ nguyên.
import 'entry_draft.dart';
import 'quick_entry_controller.dart';
import 'quick_parser.dart';
import 'vn_text.dart';

final _tail = RegExp(r'[.!?…,\s]+$');
final _bulk = RegExp(r'^(tất cả|toàn bộ|hết|cả \S+ khoản|mọi khoản|các khoản)( các)?( khoản)?$');
final _label = RegExp(r'^(số tiền|tiền|giá|khoản|dòng)( tiền)?( của)?(\s+|$)');
final _remove = RegExp(r'^(xoá|bỏ|huỷ)( đi| bớt| giúp( tôi)?)? (.+)$');
final _change = RegExp(r'^(sửa|đổi|thay|chuyển)( lại)?(?: (.*?))? (thành|sang|qua|về|còn) (.+)$');
final _add = RegExp(r'^thêm( vào| cho tôi| giúp tôi)?( một| 1)?( khoản| dòng)? (?=\S)');
final _wallet = RegExp(r'^(ví|tài khoản|thẻ) ');

String _norm(String s) => VnText(s.trim().replaceAll(_tail, '').replaceAll(RegExp(r'\s+'), ' ')).lower;

/// "Thêm tiền gửi xe 5 nghìn" → "tiền gửi xe 5 nghìn". Câu không bắt đầu bằng "thêm" giữ nguyên.
String withoutAddVerb(String raw) {
  final text = composeVn(raw).trim();
  final m = _add.firstMatch(VnText(text).lower);
  return m == null ? raw : text.substring(m.end);
}

/// Đang nghe dở mà câu đã giống lệnh sửa nháp: chưa vẽ khoản tạm tính. Chưa làm gì cả, lệnh chỉ chạy khi có kết quả cuối.
bool soundsLikeCommand(String raw) {
  final t = _norm(raw);
  return _change.hasMatch(t) || RegExp(r'^(xoá( |$)|(sửa|đổi) (số tiền|tiền|giá|khoản|dòng)|(bỏ|huỷ) (khoản|dòng|tất cả|hết))').hasMatch(t);
}

/// Chạy lệnh trong [raw] trên nháp của [c]. null = không phải lệnh, câu là khoản thu chi bình thường.
VoiceAddResult? runVoiceCommand(QuickEntryController c, String raw) => _Command(c, _norm(raw)).run();

class _Command {
  _Command(this.c, this.text);
  final QuickEntryController c;
  final String text;
  late final QuickContext _ctx = c.contextFor().bare;

  List<DraftLine> get _open => [
    for (final l in c.lines)
      if (!l.status.locked) l,
  ];

  VoiceAddResult? run() {
    if (c.saving || !c.sessionValid) return null; // addSpoken báo lý do
    if (_remove.firstMatch(text) case final m?) return _removing(m[1]!, m[4]!);
    if (_change.firstMatch(text) case final m?) return _changing(m[1]!, (m[3] ?? '').trim(), m[4]!, m[5]!.trim());
    return null;
  }

  // ------------------------------------------------------------------ Xoá

  VoiceAddResult? _removing(String verb, String what) {
    if (_bulk.hasMatch(what)) {
      final n = _open.length;
      if (n == 0) return const VoiceAddResult.refused('Nháp không còn khoản nào để bỏ');
      return VoiceAddResult.ask('Bỏ cả $n khoản khỏi nháp?', [
        VoiceChoice('Bỏ $n khoản', () {
          c.takeOutAll();
          return VoiceAddResult.done('Đã bỏ $n khoản', c.undo);
        }),
      ]);
    }
    final (name, named) = _strip(what);
    final found = _find(name);
    // "Bỏ ống heo 50 nghìn", "xoá xăm 2 triệu": khoản chi thật, không phải lệnh.
    if (found.isEmpty && !named && (verb != 'xoá' || _hasMoney(what))) return null;
    if (verb != 'xoá' && !named) return null;
    return _on(found, name, 'Bỏ khoản nào?', (l) {
      final label = c.nameOf(l);
      c.takeOut(l);
      return VoiceAddResult.done('Đã bỏ $label', c.undo);
    });
  }

  // ------------------------------------------------------------------ Sửa

  VoiceAddResult? _changing(String verb, String what, String to, String value) {
    if (what.isNotEmpty && _hasMoney(what)) return null; // "đổi 100 đô sang 2 triệu rưỡi"
    final all = _bulk.hasMatch(what);
    final (name, named) = _strip(what);
    final found = all ? _open : _find(name);
    // Không nhắc "tiền / khoản" mà nháp cũng không có dòng đó: câu thường ("sửa xe còn 50 nghìn").
    if (found.isEmpty && what.isNotEmpty && !named && !all) return null;

    if (_amount(value) case final m?) {
      if (verb == 'chuyển' || all) return null;
      if (m.amount == null) return VoiceAddResult.refused('Chưa rõ số tiền “$value”. Nói đủ, ví dụ “bốn mươi nghìn”.');
      return _on(found, name, 'Sửa số tiền của khoản nào?', (l) {
        if (l.currency != m.currency) return VoiceAddResult.refused('Khoản này dùng ${l.currency}, lời nói là ${m.currency}');
        return _edit([l], 'Đã sửa số tiền của ${c.nameOf(l)}', () => c.setAmount(l, m.amount));
      });
    }
    if (_day(value) case final d?) {
      void move(DraftLine l) => c.setAt(l, DateTime(d.year, d.month, d.day, l.at.hour, l.at.minute));
      final day = '${d.day}/${d.month}/${d.year}';
      if (all) {
        if (found.isEmpty) return const VoiceAddResult.refused('Nháp chưa có khoản nào');
        return _sure('Chuyển ${found.length} khoản sang ngày $day?', found, 'Chuyển ${found.length} khoản', (now) {
          return _edit(now, 'Đã chuyển ${now.length} khoản sang $day', () => now.forEach(move));
        });
      }
      return _on(found, name, 'Đổi ngày của khoản nào?', (l) => _edit([l], 'Đã chuyển ${c.nameOf(l)} sang $day', () => move(l)));
    }
    return _toWallet(verb, what, name, found, value, all: all);
  }

  VoiceAddResult? _toWallet(String verb, String what, String name, List<DraftLine> found, String value, {required bool all}) {
    final said = _wallet.hasMatch('$value ');
    final ids = _accounts(value.replaceFirst(_wallet, ''));
    // "Chuyển tiền sang ví MoMo" là chuyển khoản, không phải đổi ví của một dòng.
    if (verb == 'chuyển' && !all && name.isEmpty && what.isNotEmpty) return null;
    if (ids.isEmpty) {
      return said && (what.isEmpty || found.isNotEmpty) ? VoiceAddResult.refused('Chưa có ví nào tên “${value.replaceFirst(_wallet, '')}”') : null;
    }
    VoiceAddResult put(List<DraftLine> list, String id) {
      final a = c.finance.account(id);
      final fit = [
        for (final l in list)
          if (a?.currencyCode == l.currency) l,
      ];
      if (a == null || fit.isEmpty) return const VoiceAddResult.refused('Ví này dùng loại tiền khác với khoản đang sửa');
      final skipped = list.length - fit.length;
      final done = fit.length == 1 && list.length == 1 ? 'Đã đổi ${c.nameOf(fit.single)} sang ví ${a.name}' : 'Đã đổi ${fit.length} khoản sang ví ${a.name}';
      return _edit(fit, skipped == 0 ? done : '$done, bỏ qua $skipped khoản khác tiền tệ', () {
        for (final l in fit) {
          c.setAccount(l, id);
        }
      });
    }

    VoiceAddResult pick(List<DraftLine> list) => ids.length == 1
        ? put(list, ids.single)
        : VoiceAddResult.ask('Có ${ids.length} ví trùng tên, chọn ví nào?', [
            for (final (i, id) in ids.indexed) VoiceChoice('${c.finance.account(id)?.name ?? 'Ví'} (ví thứ ${i + 1})', () => put(_still(list), id)),
          ]);
    if (all) {
      if (found.isEmpty) return const VoiceAddResult.refused('Nháp chưa có khoản nào');
      return _sure('Đổi ví của ${found.length} khoản?', found, 'Đổi ${found.length} khoản', pick);
    }
    return _on(found, name, 'Đổi ví của khoản nào?', (l) => pick([l]));
  }

  // ------------------------------------------------------------------ Chọn dòng

  /// Một dòng khớp thì chạy ngay, nhiều dòng thì hỏi, không có thì từ chối.
  VoiceAddResult _on(List<DraftLine> found, String name, String question, VoiceAddResult Function(DraftLine l) run) {
    if (_open.isEmpty) return const VoiceAddResult.refused('Nháp chưa có khoản nào để sửa');
    if (found.isEmpty) return VoiceAddResult.refused('Không thấy khoản “$name” trong nháp');
    if (found.length == 1) return run(found.single);
    return VoiceAddResult.ask(question, [
      for (final l in found)
        VoiceChoice(
          '${c.nameOf(l)} (dòng ${c.lines.indexOf(l) + 1})',
          () => _still([l]).isEmpty ? const VoiceAddResult.refused('Khoản này không còn trong nháp') : run(l),
        ),
    ]);
  }

  VoiceAddResult _sure(String question, List<DraftLine> list, String yes, VoiceAddResult Function(List<DraftLine> now) run) => VoiceAddResult.ask(question, [
    VoiceChoice(yes, () {
      final now = _still(list);
      return now.isEmpty ? const VoiceAddResult.refused('Các khoản này không còn trong nháp') : run(now);
    }),
  ]);

  /// Dòng còn sửa được vào lúc người dùng bấm chọn.
  List<DraftLine> _still(List<DraftLine> list) => [
    for (final l in list)
      if (_open.contains(l)) l,
  ];

  VoiceAddResult _edit(List<DraftLine> list, String message, void Function() run) {
    final before = [for (final l in list) l.toJson()];
    run();
    return VoiceAddResult.done(message, () => c.putBack(before));
  }

  /// Bỏ "tiền", "khoản"… ở đầu. true = có nhắc các từ đó.
  static (String, bool) _strip(String what) {
    var s = what, named = false;
    for (var m = _label.firstMatch(s); m != null && m.end > 0; m = _label.firstMatch(s)) {
      s = s.substring(m.end);
      named = true;
    }
    return (s.trim(), named);
  }

  /// Dòng có ghi chú hoặc danh mục chứa đủ các từ. Trùng khít tên thì ưu tiên; kèm số tiền thì lọc theo số tiền. Tên trống = mọi dòng.
  List<DraftLine> _find(String name) {
    if (name.isEmpty) return _open;
    final r = parseSpokenEntry(name, _ctx, newId: () => 'x').lines.singleOrNull;
    final amount = r?.amount;
    final key = ruleKey(amount == null ? name : r!.note);
    if (key.isEmpty) return const [];
    final words = key.split(' ').toSet();
    final f = c.finance;
    bool has(String s) => ruleKey(s).split(' ').toSet().containsAll(words);
    final hit = [
      for (final l in _open)
        if (has(l.note) || (l.note.isEmpty && has(f.category(l.categoryId)?.name ?? ''))) l,
    ];
    final exact = [
      for (final l in hit)
        if (ruleKey(l.note) == key) l,
    ];
    final by = exact.isEmpty ? hit : exact;
    return amount == null
        ? by
        : [
            for (final l in by)
              if (l.amount == amount) l,
          ];
  }

  // ------------------------------------------------------------------ Đọc giá trị bằng bộ phân tích có sẵn

  static const _probe = 'ăn phở', _probeKey = 'an pho';

  /// Dòng duy nhất của câu thử, và phần [value] không để lại chữ thừa nào trong ghi chú.
  DraftLine? _read(String sentence) {
    final l = parseSpokenEntry(sentence, _ctx, newId: () => 'x').lines.singleOrNull;
    return l != null && ruleKey(l.note) == _probeKey ? l : null;
  }

  bool _hasMoney(String s) => parseSpokenEntry(s, _ctx, newId: () => 'x').lines.any((l) => l.amount != null || l.amountChoices.isNotEmpty);

  /// [amount] = null: nghe ra số nhưng chưa rõ đơn vị.
  ({double? amount, String currency})? _amount(String value) {
    final l = _read('$_probe $value');
    if (l == null || (l.amount == null && l.amountChoices.isEmpty) || l.timeApprox || l.at != _ctx.now || l.accountId != null) return null;
    return (amount: l.amountChoices.isEmpty ? l.amount : null, currency: l.currency);
  }

  DateTime? _day(String value) {
    final l = _read('$_probe một nghìn $value');
    if (l == null || l.amount != 1000 || l.accountId != null || l.accountChoices.isNotEmpty) return null;
    return l.at != _ctx.now || value == 'hôm nay' ? l.at : null;
  }

  List<String> _accounts(String name) {
    final l = _read('$_probe một nghìn bằng $name');
    if (l == null || l.amount != 1000 || l.at != _ctx.now) return const [];
    return l.accountId != null ? [l.accountId!] : l.accountChoices;
  }
}
