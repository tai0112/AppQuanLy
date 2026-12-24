// Đọc số tiền NÓI BẰNG CHỮ trong bản chữ nhận diện giọng nói ("ba mươi lăm nghìn", "một triệu hai"). Dart thuần, chạy trên máy.
//
// Chỉ dùng cho đoạn giọng nói đã được chấp nhận (parseSpokenEntry); nhập gõ không đi qua đây.
// Nguyên tắc: chỉ cụm có đơn vị tiền rõ và đúng ngữ pháp số đếm mới thành một số tiền chắc chắn. Có từ hai cách hiểu, thiếu đơn vị,
// tiền tệ lạ, nói ước chừng ("mấy trăm nghìn") → để người dùng xác nhận, kèm đúng cụm đã nghe. Ngày, giờ, thứ, năm, tháng, tên riêng,
// số lượng, dãy số (điện thoại, tài khoản) không phải tiền.
import 'vn_text.dart';

/// Một cụm tiền trong [SpokenText.text], vị trí [start, end).
class SpokenMoney {
  const SpokenMoney(this.start, this.end, this.values, {this.currency, this.reason});
  final int start, end;

  /// Chắc chắn: đúng một giá trị và [reason] null. Mơ hồ: các cách hiểu (có thể rỗng khi không đọc được).
  final List<double> values;

  /// null = tiền tệ chính của sổ.
  final String? currency;
  final String? reason;
  bool get certain => reason == null && values.length == 1;
}

class SpokenText {
  const SpokenText(this.text, this.moneys);

  /// Câu gốc, chỉ đổi giờ / ngày / tháng nói bằng chữ sang chữ số để bộ phân tích ngày giờ đọc được. Cụm tiền giữ nguyên lời.
  final String text;
  final List<SpokenMoney> moneys;
}

SpokenText readSpokenMoney(String raw) => _Reader(VnText(raw)).run();

/// "được thối 15 nghìn", "tiền thừa": câu kể cả tiền đưa và tiền thối → nhiều số nhưng một khoản.
(int, int)? changeCue(VnText t, {int from = 0, int? to}) =>
    t.first(t.accented ? const ['thối', 'tiền thừa', 'thừa lại'] : const ['được thối', 'thối lại', 'tiền thừa'], from: from, to: to);

/// Trên mức này coi như nghe nhầm (cùng giới hạn với bộ phân tích câu gõ).
const _maxAmount = 1e13;

const _digits = {
  'không': 0,
  'một': 1,
  'mốt': 1,
  'hai': 2,
  'ba': 3,
  'bốn': 4,
  'tư': 4,
  'năm': 5,
  'lăm': 5,
  'nhăm': 5,
  'sáu': 6,
  'bảy': 7,
  'bẩy': 7,
  'tám': 8,
  'chín': 9,
};

/// Chỉ đứng sau hàng chục: "hai mốt", "ba lăm", "hai tư".
const _tailOnly = {'mốt', 'lăm', 'nhăm', 'tư'};
const _scales = {'nghìn': 1e3, 'ngàn': 1e3, 'triệu': 1e6, 'tỷ': 1e9, 'tỉ': 1e9};

/// Danh từ đếm sau số → số lượng, không phải tiền. Khớp đúng dấu ("quả" không phải "qua").
const _counters = {
  'kg', 'ký', 'kí', 'cân', 'lạng', 'g', 'gram', 'gam', 'km', 'cây', 'mét', 'm', 'ml', 'lít', 'cái', 'ly', 'cốc', 'chai', 'lon', 'hộp', 'gói', 'bát', //
  'tô', 'dĩa', 'đĩa', 'quả', 'trái', 'con', 'chiếc', 'đôi', 'bộ', 'vé', 'người', 'phần', 'suất', 'cuốn', 'quyển', 'thùng', 'túi', 'món', 'lần',
  'tháng', 'ngày', 'giờ', 'tiếng', 'phút', 'tuần', 'năm', 'viên', 'bịch', 'bao', 'xiên', 'miếng', 'củ', 'bó', 'mớ', 'tuổi', 'chỗ', 'đứa', 'bạn', 'phần trăm',
};

/// Đứng trước số → số thứ tự, địa chỉ, ngày tháng; không phải tiền.
const _ordinals = {
  'thứ',
  'số',
  'phòng',
  'tầng',
  'lớp',
  'khoá',
  'khóa',
  'quận',
  'tổ',
  'ngõ',
  'hôm',
  'ngày',
  'mùng',
  'mồng',
  'tháng',
  'lô',
  'tập',
  'chương',
  'bài',
};

/// Người nhận → "ba", "năm"… ngay sau là tên hoặc cách gọi.
const _titles = {'anh', 'chị', 'cô', 'chú', 'bác', 'ông', 'bà', 'dì', 'cậu', 'mợ', 'dượng', 'thím', 'em'};
const _givers = {'cho', 'biếu', 'tặng', 'đưa', 'gửi', 'trả', 'với', 'của', 'mừng', 'nhờ'};
const _vague = {'mấy', 'vài', 'dăm'};
const _range = {'đến', 'tới', 'hoặc', 'hay'};

/// Từ đứng sau mà cụm số vẫn coi như kết thúc khoản.
const _closers = {
  'và', 'rồi', 'bằng', 'từ', 'qua', 'lúc', 'vào', 'sau', 'hôm', 'sáng', 'trưa', 'chiều', 'tối', 'đêm', 'xong', 'hết', 'thôi', 'nhé', 'nha', 'ạ', 'trả', //
  'được', 'thối', 'còn', 'tiền',
};

/// Tiền tệ app chưa đọc được từ lời nói: không coi là đồng, không quy đổi.
const _foreign = {'euro', 'won', 'yên', 'tệ', 'bảng', 'bạt', 'baht', 'kíp', 'riel', 'rúp', 'ơ rô', 'nhân dân tệ'};

class _Tok {
  _Tok(this.start, this.end, this.lower, this.fold);
  final int start, end;
  final String lower, fold;
  bool get numeral => fold.codeUnitAt(0) >= 0x30 && fold.codeUnitAt(0) <= 0x39;

  /// Số nguyên 1–3 chữ số đứng riêng (máy trả "35 nghìn", "1 triệu 2").
  late final int? small = numeral && fold.length <= 3 ? int.tryParse(fold) : null;
}

/// Nhóm dưới 1.000. [values] nhiều hơn một = nhiều cách đọc.
class _Group {
  _Group(this.values, this.end, {this.soft = false, this.pair = false});
  final List<int> values;
  final int end;

  /// Đọc được một cách nhưng chưa chắc.
  final bool soft;

  /// Nói tắt hai chữ số: "ba lăm", "hai tư".
  final bool pair;
}

class _Amount {
  _Amount(this.values, this.end, {this.soft = false, this.lastScale = 0, this.pair = false});
  final List<double> values;
  final int end;
  final bool soft;

  /// 0 = không có đơn vị (nghìn, triệu, tỷ).
  final double lastScale;
  final bool pair;
  bool get scaled => lastScale > 0;
}

class _Reader {
  _Reader(this.t) {
    for (final m in RegExp(r'\d[\w.,:/\-%₫]*|[a-z]+').allMatches(t.fold)) {
      var end = m.end;
      while (end > m.start + 1 && '.,:/-'.contains(t.fold[end - 1])) {
        end--;
      }
      toks.add(_Tok(m.start, end, t.lower.substring(m.start, end), t.fold.substring(m.start, end)));
    }
  }

  final VnText t;
  final toks = <_Tok>[];
  final out = <SpokenMoney>[];
  final edits = <(int, int, String)>[];

  // ---------------------------------------------------------------- Từ

  /// Từ thứ [i] đúng là [word]; câu không dấu thì so bỏ dấu.
  bool _is(int i, String word) {
    if (i < 0 || i >= toks.length) return false;
    final w = toks[i];
    return w.lower == normTone(word) || (!t.accented && w.fold == foldVn(word));
  }

  bool _any(int i, Iterable<String> words) => words.any((w) {
    final parts = w.split(' ');
    for (var k = 0; k < parts.length; k++) {
      if (!_is(i + k, parts[k]) || (k > 0 && !_near(i + k - 1))) return false;
    }
    return true;
  });

  /// Giữa từ [i] và từ kế tiếp chỉ có khoảng trắng.
  bool _near(int i) => i >= 0 && i + 1 < toks.length && t.fold.substring(toks[i].end, toks[i + 1].start).trim().isEmpty;

  /// Vị trí từ kế tiếp nếu liền mạch, không thì cuối danh sách (không khớp gì).
  int _next(int i) => _near(i) ? i + 1 : toks.length;

  /// Ngay sau cụm kết thúc ở [end] (không gồm) có liền mạch không.
  int _after(int end) => end > 0 ? _next(end - 1) : end;

  int? _digit(int i) {
    if (i >= toks.length) return null;
    for (final e in _digits.entries) {
      if (_is(i, e.key)) return e.value;
    }
    return null;
  }

  bool _isTail(int i) => _any(i, _tailOnly) && !(!t.accented && _is(i, 'một'));
  bool _isTen(int i) => _any(i, const ['mươi', 'trăm', 'chục']);

  double? _scale(int i) {
    if (i >= toks.length) return null;
    if (toks[i].fold == 'k') return 1e3;
    if (toks[i].fold == 'tr') return 1e6;
    if (!t.accented && ((toks[i].fold == 'ti' && _is(i + 1, 'vi')) || (toks[i].fold == 'ngan' && _is(i + 1, 'hang')))) return null;
    for (final e in _scales.entries) {
      if (_is(i, e.key)) return e.value;
    }
    return null;
  }

  // ---------------------------------------------------------------- Ngữ pháp số

  /// Hàng chục – đơn vị ngay sau hàng trăm hoặc đứng đầu nhóm.
  _Group? _tens(int i) {
    final small = i < toks.length ? toks[i].small : null;
    if (small != null) {
      if (small < 10 && _any(_next(i), const ['chục', 'mươi'])) return _Group([small * 10], i + 2);
      return _Group([small], i + 1);
    }
    if (_is(i, 'mười')) {
      final n = _next(i), d = _digit(n);
      if (d == null || d == 0 || _isTen(_next(n))) return _Group([10], i + 1);
      // "mười năm nghìn": lăm nghe thành năm.
      return _Group([10 + d], n + 1, soft: t.accented && _is(n, 'năm'));
    }
    final d = _digit(i);
    if (d == null || d == 0 || _isTail(i)) return null;
    final n = _next(i);
    if (_is(n, 'chục')) return _Group([d * 10], n + 1);
    if (_is(n, 'mươi')) {
      final u = _next(n), e = _digit(u);
      if (e == null || e == 0 || _isTen(_next(u))) return _Group([d * 10], n + 1);
      return _Group([d * 10 + e], u + 1, soft: t.accented && _is(u, 'năm'));
    }
    final e = _digit(n);
    if (e == null || e == 0 || _isTen(_next(n))) return _Group([d], i + 1);
    if (_isTail(n)) return _Group([d * 10 + e], n + 1, pair: true);
    // "ba hai nghìn", "ba bốn nghìn": 32, hay 3 – 4, hay từ trước là tên / số khác.
    if (_digit(_next(n)) != null) return _Group([d], i + 1);
    return _Group([d * 10 + e, d, e], n + 1, pair: true);
  }

  _Group? _group(int i, {bool inner = false}) {
    int? h;
    var at = i, soft = false;
    if (i < toks.length && _is(_next(i), 'trăm')) {
      h = toks[i].small ?? _digit(i);
      if (h != null && (h > 9 || _isTail(i) || (h == 0 && !inner))) h = null;
      at = _next(i);
    } else if (_is(i, 'trăm') && (_scale(_next(i)) != null || _is(_next(i), 'rưỡi'))) {
      h = 1;
      soft = true;
    }
    if (h == null) return _tens(i);
    final n = _next(at), base = h * 100;
    if (_is(n, 'rưỡi')) return _Group([base + 50], n + 1, soft: soft);
    if (_any(n, const ['linh', 'lẻ'])) {
      final d = _digit(_next(n)) ?? (_next(n) < toks.length ? toks[_next(n)].small : null);
      if (d != null && d > 0 && d < 10) return _Group([base + d], n + 2, soft: soft);
      return _Group([base], at + 1, soft: soft);
    }
    if (n < toks.length && !_is(_next(n), 'trăm')) {
      final r = _tens(n);
      if (r != null && r.values.first < 100 && toks[n].small == null) {
        // "hai trăm hai" = 220 hay 202.
        if (r.end == n + 1 && r.values.first < 10) {
          if (_any(_next(n), _counters)) return _Group([base], at + 1, soft: soft);
          return _Group([base + r.values.first * 10, base + r.values.first], r.end, soft: true);
        }
        return _Group([for (final v in r.values) base + v], r.end, soft: soft || r.soft || r.pair);
      }
    }
    return _Group([base], at + 1, soft: soft);
  }

  /// "một phẩy năm triệu".
  _Amount? _decimal(int i, _Group g) {
    final p = _after(g.end);
    if (g.values.length != 1 || !_any(p, const ['phẩy', 'chấm'])) return null;
    var j = _next(p);
    final frac = StringBuffer();
    while (j < toks.length && frac.length < 3) {
      final d = _digit(j) ?? toks[j].small;
      if (d == null) break;
      frac.write(d);
      j = _next(j);
      if (_scale(j) case final s?) return _Amount([double.parse('${g.values.single}.$frac') * s], j + 1, lastScale: s);
    }
    return null;
  }

  /// Cụm số bắt đầu ĐÚNG ở từ [i].
  _Amount? _amount(int i) {
    var totals = <double>[0];
    var last = double.infinity;
    var j = i, soft = false, scaled = false;
    while (j < toks.length) {
      var at = j;
      if (scaled && _any(j, const ['linh', 'lẻ'])) at = _next(j);
      var g = _group(at, inner: scaled);
      // "triệu rưỡi", "chục nghìn": thiếu số đứng đầu.
      if (g == null && !scaled) {
        if (_scale(j) != null && _is(_next(j), 'rưỡi')) {
          g = _Group([1], j, soft: true);
        } else if (_is(j, 'chục') && _scale(_next(j)) != null) {
          g = _Group([10], j + 1, soft: true);
        }
      }
      if (g == null) break;
      if (!scaled) {
        if (_decimal(j, g) case final d?) return d;
      }
      final s = g.end == j ? j : _after(g.end);
      final scale = _scale(s);
      if (scale != null) {
        if (scale >= last) break;
        soft |= g.soft || g.values.length > 1;
        var unit = scale, end = s + 1;
        // "nghìn tỷ": quá lớn cho một khoản, gần như chắc là nghe nhầm.
        if (_scale(_after(end)) case final up? when up > scale) {
          unit *= up;
          end = _after(end) + 1;
          soft = true;
        }
        totals = [
          for (final a in totals)
            for (final v in g.values) a + v * unit,
        ];
        last = scale;
        scaled = true;
        j = end;
        if (_is(_after(end), 'rưỡi')) {
          return _Amount([for (final a in totals) a + scale / 2], _after(end) + 1, soft: soft, lastScale: scale);
        }
        j = _after(end);
        if (j >= toks.length) return _Amount(totals, end, soft: soft, lastScale: last);
        continue;
      }
      if (!scaled) return _Amount([for (final v in g.values) v.toDouble()], g.end, soft: g.soft || g.values.length > 1, pair: g.pair);
      // Phần đuôi không có đơn vị sau nghìn / triệu / tỷ.
      final n = _after(g.end);
      if (_any(n, _counters)) break; // "một triệu hai cái"
      final v = g.values.first;
      if (last == 1e3) {
        // "hai nghìn năm trăm"
        if (v >= 100 || (_is(j, 'không') && _is(_next(j), 'trăm'))) {
          return _Amount([for (final a in totals) a + v], g.end, soft: soft || g.soft, lastScale: last);
        }
        if (v < 10 && _closed(g.end)) {
          return _Amount(
            [
              for (final a in totals) ...[a + v * 100, a],
            ],
            g.end,
            soft: true,
            lastScale: last,
          );
        }
        break;
      }
      // "một triệu hai", "một triệu hai trăm", "một triệu hai mươi lăm": nói tắt, luôn hỏi.
      final short = v < 10 ? v / 10 : (v < 100 ? v / 100 : v / 1000);
      return _Amount(
        {
          for (final a in totals) ...[a + (short * last).roundToDouble(), v < 100 ? a + v * last / 1000 : a + v, if (!_closed(g.end)) a],
        }.toList(),
        g.end,
        soft: true,
        lastScale: last,
      );
    }
    return scaled ? _Amount(totals, j, soft: soft, lastScale: last) : null;
  }

  /// Sau cụm kết thúc ở [end] là hết đoạn, dấu câu hoặc từ nối.
  bool _closed(int end) {
    final n = _after(end);
    return n >= toks.length || _any(n, _closers);
  }

  // ---------------------------------------------------------------- Quét câu

  SpokenText run() {
    final deal = changeCue(t) != null;
    final each = t.first(const ['mỗi']) != null;
    var i = 0;
    while (i < toks.length) {
      i = _step(i, deal: deal, each: each);
    }
    // Đổi giờ, ngày sang chữ số rồi dời vị trí các cụm tiền theo.
    edits.sort((a, b) => a.$1.compareTo(b.$1));
    final b = StringBuffer();
    var from = 0;
    for (final (s, e, r) in edits) {
      b
        ..write(t.text.substring(from, s))
        ..write(r);
      from = e;
    }
    b.write(t.text.substring(from));
    int moved(int p) {
      var d = 0;
      for (final (s, e, r) in edits) {
        if (e <= p) d += r.length - (e - s);
      }
      return p + d;
    }

    return SpokenText(b.toString(), [for (final m in out) SpokenMoney(moved(m.start), moved(m.end), m.values, currency: m.currency, reason: m.reason)]);
  }

  String _said(int i, int end) => t.text.substring(toks[i].start, toks[end - 1].end).replaceAll(RegExp(r'\s+'), ' ');

  /// Xử lý từ [i], trả vị trí đọc tiếp.
  int _step(int i, {required bool deal, required bool each}) {
    final prev = i - 1;
    final hasPrev = _near(prev);

    // "mấy trăm nghìn", "vài triệu": ước chừng.
    if (_any(i, _vague)) {
      var j = _next(i);
      while (_isTen(j)) {
        j = _next(j);
      }
      if (_scale(j) != null) return _add(i, j + 1, const [], reason: '“${_said(i, j + 1)}” chưa phải một số cụ thể — nhập số tiền');
      return i + 1;
    }
    // Đọc cả dấu câu: "ba mươi nghìn phẩy trưa ăn cơm".
    if (hasPrev && _is(i, 'phẩy') && (_scale(prev) != null || _digit(prev) != null || _isTen(prev) || toks[prev].numeral)) {
      edits.add((toks[i].start, toks[i].end, ','));
      return i + 1;
    }
    // Số viết kiểu máy ("50.000", "50k") + tiền tệ lạ.
    final tok = toks[i];
    if (tok.numeral && tok.small == null) {
      final n = _next(i), f = _scale(n) == null ? n : _next(n);
      if (_any(f, _foreign)) return _add(i, f + 1, const [], reason: _foreignReason(i, f + 1));
      return i + 1;
    }
    if (tok.numeral && (_idNumber(i - 1) && hasPrev || _idNumber(_next(i))) && _scale(_next(i)) == null) return i + 1; // "0912 345 678"

    final a = _amount(i);
    if (a == null) return i + 1;

    // Năm lịch: "năm hai nghìn không trăm hai mươi sáu", "năm 2026".
    if (_is(i, 'năm') && _near(i)) {
      final y = _amount(i + 1);
      if (y != null && y.values.length == 1 && y.values.first >= 1900 && y.values.first <= 2100 && _calendarYear(i, y.end)) {
        edits.add((toks[i + 1].start, toks[y.end - 1].end, '${y.values.first.toInt()}'));
        return y.end;
      }
      if (_any(i + 1, const ['nay', 'ngoái', 'trước', 'sau', 'tới', 'học', 'mới'])) return i + 1;
    }

    if (!a.scaled) {
      final done = _clock(i, a) ?? _calendar(i, a);
      if (done != null) return done;
      final run = _digitRun(i);
      if (run - i >= 3 && _scale(_after(run)) == null && !_isTen(_after(run))) return run; // dãy số: điện thoại, tài khoản
      if (_lead(i, a) case final j?) return j;
      return _bare(i, a, deal: deal, each: each);
    }

    // "tháng năm ba triệu", "quận ba hai trăm nghìn": chữ số đầu là tháng / số thứ tự.
    if (hasPrev && _any(prev, _ordinals) && _digit(i) != null && _near(i)) {
      if (_amount(i + 1) case final r? when r.scaled && !r.soft) return i + 1;
    }
    // "tháng mười hai triệu": tháng 10 lương 2 triệu, hay 12 triệu.
    var values = a.values, soft = a.soft;
    if (hasPrev && _is(prev, 'tháng') && _is(i, 'mười') && _digit(_next(i)) != null) {
      if (_amount(i + 1) case final r? when r.scaled && r.end == a.end) {
        values = {...values, ...r.values}.toList();
        soft = true;
      }
    }
    return _money(i, a, values, soft);
  }

  /// Ghi cụm có đơn vị, kèm chữ tiền tệ đứng sau.
  int _money(int i, _Amount a, List<double> values, bool soft, {int? from}) {
    final start = from ?? i;
    final (end, currency, foreign) = _currency(a.end);
    if (foreign) return _add(start, end, const [], reason: _foreignReason(start, end));
    // "năm mươi nghìn đến sáu mươi nghìn": một khoản ước chừng, không phải hai khoản.
    if (_any(_after(end), _range) && _near(_after(end))) {
      if (_amount(_after(end) + 1) case final hi? when hi.scaled) return _money(_after(end) + 1, hi, [...values, ...hi.values], true, from: start);
    }
    final ok = values.where((v) => v > 0 && v < _maxAmount).toSet().toList();
    return _add(
      start,
      end,
      ok,
      currency: currency,
      reason: ok.isEmpty ? '“${_said(start, end)}” nằm ngoài giới hạn — nhập lại số tiền' : (soft || ok.length > 1 ? _ask(start, end) : null),
    );
  }

  int _add(int i, int end, List<double> values, {String? currency, String? reason}) {
    out.add(SpokenMoney(toks[i].start, toks[end - 1].end, values, currency: currency, reason: reason));
    return end;
  }

  String _ask(int i, int end) => 'Nghe là “${_said(i, end)}” — chọn hoặc nhập lại số tiền';
  String _foreignReason(int i, int end) => '“${_said(i, end)}” là tiền tệ khác — nhập số tiền theo ví';

  /// (vị trí kết thúc, mã tiền, tiền tệ lạ).
  (int, String?, bool) _currency(int end) {
    final n = _after(end);
    if (_any(n, const ['việt nam đồng'])) return (n + 3, 'VND', false);
    if (_any(n, const ['đồng', 'đ', 'vnd', 'vnđ'])) return (n + 1, 'VND', false);
    if (_any(n, const ['đô la', 'đô mỹ'])) return (n + 2, 'USD', false);
    if (_is(n, 'usd') || (t.accented && _is(n, 'đô'))) return (n + 1, 'USD', false);
    if (_any(n, _foreign)) return (n + (_any(n, const ['nhân dân tệ']) ? 3 : (_any(n, const ['ơ rô']) ? 2 : 1)), null, true);
    return (end, null, false);
  }

  /// "năm hai nghìn không trăm hai mươi sáu" hoặc "tháng … năm hai nghìn …": năm lịch, không phải 52 nghìn.
  bool _calendarYear(int i, int end) {
    for (var k = i + 1; k < end; k++) {
      if (_is(k, 'không')) return true;
    }
    for (var k = i - 1; k >= 0 && k >= i - 4 && _near(k); k--) {
      if (_is(k, 'tháng')) return true;
    }
    return false;
  }

  bool _idNumber(int i) => i >= 0 && i < toks.length && toks[i].numeral && _scale(_next(i)) == null;

  int _digitRun(int i) {
    var j = i;
    while (j < toks.length && _digit(j) != null) {
      if (!_near(j)) return j + 1;
      j++;
    }
    return j;
  }

  /// Giờ: "bảy giờ ba mươi", "7 giờ rưỡi" → chữ số.
  int? _clock(int i, _Amount a) {
    final g = _after(a.end);
    if (!_is(g, 'giờ') || a.values.length != 1 || a.values.single > 24) return null;
    if (toks[i].small == null) edits.add((toks[i].start, toks[a.end - 1].end, '${a.values.single.toInt()}'));
    final m = _next(g);
    if (_is(m, 'rưỡi')) {
      edits.add((toks[m].start, toks[m].end, '30'));
      return m + 1;
    }
    final min = m < toks.length ? _amount(m) : null;
    // "bảy giờ ba mươi nghìn": 30.000, không phải 7:30. "hai giờ ba cái": số lượng.
    if (min == null || min.scaled || min.values.length != 1 || min.values.single > 59 || (_any(_after(min.end), _counters) && !_is(_after(min.end), 'phút'))) {
      return g + 1;
    }
    if (toks[m].small == null) edits.add((toks[m].start, toks[min.end - 1].end, min.values.single.toInt().toString().padLeft(2, '0')));
    return min.end;
  }

  /// "ngày hai mươi tháng mười hai", "thứ năm", "tầng ba".
  int? _calendar(int i, _Amount a) {
    if (!_near(i - 1) || !_any(i - 1, _ordinals)) return null;
    final v = a.values.first;
    final day = _any(i - 1, const ['ngày', 'hôm', 'mùng', 'mồng']), month = _is(i - 1, 'tháng');
    // "tháng năm ba triệu", "thứ tư năm mươi nghìn": chỉ lấy một chữ số, phần sau là tiền.
    if (_near(i)) {
      if (_amount(i + 1) case final r? when r.scaled) return i + 1;
    }
    if (((day && v <= 31) || (month && v <= 12)) && a.values.length == 1 && toks[i].small == null) {
      edits.add((toks[i].start, toks[a.end - 1].end, '${v.toInt()}'));
    }
    return a.end;
  }

  /// Số lẻ đứng ngay trước một cụm tiền: khoảng ("ba bốn mươi nghìn", "ba mươi đến bốn mươi nghìn"), tên ("anh Ba năm mươi nghìn").
  int? _lead(int i, _Amount a) {
    final n = _after(a.end), v = a.values.first;
    if (n >= toks.length) return null;
    final ranged = _any(n, _range);
    final at = ranged ? _next(n) : n;
    final r = _amount(at);
    if (r == null || !r.scaled) return null;
    final hi = r.values.first;
    if (ranged || v >= 10) {
      final lo = v * r.lastScale;
      return _money(at, r, lo < hi ? [lo, hi] : [hi], true, from: i);
    }
    // "ba bốn mươi nghìn" → 30 hoặc 40 nghìn.
    final step = hi / (v + 1);
    if (r.values.length == 1 && (step == 1e4 || step == 1e5 || step == 1e6 || step == 1e7)) return _money(at, r, [step * v, hi], true, from: i);
    final named = _near(i - 1) && (_any(i - 1, _titles) || (_is(i, 'ba') && _any(i - 1, _givers)));
    return named ? at : _money(at, r, r.values, true, from: i);
  }

  /// Số không có đơn vị: chỉ là tiền khi nói tắt kiểu "ba lăm" hoặc đứng cuối khoản; luôn hỏi lại.
  int _bare(int i, _Amount a, {required bool deal, required bool each}) {
    final n = _after(a.end), v = a.values.first;
    final (end, currency, foreign) = _currency(a.end);
    if (foreign) return end; // "năm mươi euro": để dòng báo thiếu số tiền
    if (currency == 'USD') return _add(i, end, a.values, currency: 'USD', reason: a.soft ? _ask(i, end) : null);
    if (currency == 'VND') {
      if (a.values.length == 1 && !a.soft && v >= 500) return _add(i, end, a.values, currency: 'VND');
      return _add(
        i,
        end,
        {
          for (final x in a.values) ...[x, x * 1000],
        }.toList(),
        currency: 'VND',
        reason: _ask(i, end),
      );
    }
    if (_any(n, _counters)) {
      if (each && toks[i].small == null && a.values.length == 1) edits.add((toks[i].start, toks[a.end - 1].end, '${v.toInt()}')); // "hai ly … mỗi ly"
      return a.end;
    }
    if (_near(i - 1) && _any(i - 1, _ordinals)) return a.end;
    if (_is(n, 'rưỡi') && v < 10 && _closed(n + 1) && !_is(i - 1, 'lúc') && !_any(_after(n + 1), const ['sáng', 'trưa', 'chiều', 'tối', 'đêm'])) {
      return _add(i, n + 1, [(v + 0.5) * 1e6, (v + 0.5) * 1e3], reason: _ask(i, n + 1)); // "ba rưỡi"
    }
    if (deal) return _add(i, a.end, [for (final x in a.values) x * 1000], reason: _ask(i, a.end));
    if (v < 10) return a.end; // một chữ số: số lượng, tên gọi…
    if (!a.pair && !_closed(a.end) && _clauseHasMoney(i)) return a.end;
    return _add(i, a.end, {for (final x in a.values) x * 1000, v < 100 ? v * 1e6 : v}.toList(), reason: _ask(i, a.end));
  }

  /// Trong cùng vế câu (tới dấu câu) có cụm tiền rõ đơn vị khác.
  bool _clauseHasMoney(int i) {
    var a = i, b = i;
    while (_near(a - 1)) {
      a--;
    }
    while (_near(b)) {
      b++;
    }
    for (var k = a; k <= b; k++) {
      if (k > a && _scale(k) != null && (toks[k - 1].numeral || _digit(k - 1) != null || _isTen(k - 1) || _is(k - 1, 'mười'))) return true;
      if (RegExp(r'^\d[\d.,]*(?:k|tr|d|₫)$|^\d{1,3}(?:[.,]\d{3})+$').hasMatch(toks[k].fold)) return true;
    }
    return false;
  }
}
