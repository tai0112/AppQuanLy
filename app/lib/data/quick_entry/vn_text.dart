// Chuẩn hoá tiếng Việt cho bộ phân tích câu: ghép dấu tổ hợp, bỏ dấu, tìm cụm từ có / không dấu. Dart thuần.

/// Mỗi hàng: chữ gốc rồi huyền, sắc, nặng, hỏi, ngã.
const _rows = ['aàáạảã', 'âầấậẩẫ', 'ăằắặẳẵ', 'eèéẹẻẽ', 'êềếệểễ', 'iìíịỉĩ', 'oòóọỏõ', 'ôồốộổỗ', 'ơờớợởỡ', 'uùúụủũ', 'ưừứựửữ', 'yỳýỵỷỹ'];
const _tones = [0x300, 0x301, 0x323, 0x309, 0x303];
const _bases = {'â': 'a', 'ă': 'a', 'ê': 'e', 'ô': 'o', 'ơ': 'o', 'ư': 'u'};
const _marks = {
  0x302: {'a': 'â', 'e': 'ê', 'o': 'ô'},
  0x306: {'a': 'ă'},
  0x31B: {'o': 'ơ', 'u': 'ư'},
};

final Map<String, (String, int)> _split = {
  for (final r in _rows)
    for (var i = 0; i < r.length; i++) r[i]: (r[0], i),
};
final Map<String, String> _rowOf = {for (final r in _rows) r[0]: r};
final Map<String, String> _fold = {'đ': 'd', for (final e in _split.entries) e.key: _bases[e.value.$1] ?? e.value.$1};

/// Ghép chữ + dấu tổ hợp (một số bàn phím iOS / văn bản dán) thành chữ dựng sẵn.
String composeVn(String s) {
  if (!s.contains(RegExp('[\u0300-\u036f]'))) return s;
  final out = <String>[];
  for (final u in s.codeUnits) {
    if (u < 0x300 || u > 0x36f || out.isEmpty) {
      out.add(String.fromCharCode(u));
      continue;
    }
    final prev = out.last;
    final low = prev.toLowerCase();
    final (base, tone) = _split[low] ?? (low, 0);
    String? next;
    final t = _tones.indexOf(u);
    if (t >= 0) {
      next = _rowOf[base]?[t + 1];
    } else if (_marks[u]?[base] case final m?) {
      next = _rowOf[m]![tone];
    }
    if (next != null) out.last = prev == low ? next : next.toUpperCase();
    // Dấu lạ: bỏ qua (không để lẫn vào chữ).
  }
  return out.join();
}

/// Chữ thường, giữ nguyên độ dài chuỗi.
String lowerVn(String s) {
  final b = StringBuffer();
  for (final u in s.codeUnits) {
    final c = String.fromCharCode(u), l = c.toLowerCase();
    b.write(l.length == 1 ? l : c);
  }
  return b.toString();
}

/// Bỏ dấu, chữ thường, giữ nguyên độ dài chuỗi.
String foldVn(String s) {
  final b = StringBuffer();
  for (final c in lowerVn(s).split('')) {
    b.write(_fold[c] ?? c);
  }
  return b.toString();
}

const _toneOld = ['òa', 'óa', 'ỏa', 'õa', 'ọa', 'òe', 'óe', 'ỏe', 'õe', 'ọe', 'ùy', 'úy', 'ủy', 'ũy', 'ụy'];
const _toneNew = ['oà', 'oá', 'oả', 'oã', 'oạ', 'oè', 'oé', 'oẻ', 'oẽ', 'oẹ', 'uỳ', 'uý', 'uỷ', 'uỹ', 'uỵ'];

/// "hóa đơn" và "hoá đơn" là một.
String normTone(String s) {
  for (var i = 0; i < _toneOld.length; i++) {
    s = s.replaceAll(_toneOld[i], _toneNew[i]);
  }
  return s;
}

/// Văn bản đã chuẩn hoá: ba chuỗi cùng độ dài nên vị trí dùng chung được.
class VnText {
  VnText(String raw) : text = composeVn(raw) {
    lower = normTone(lowerVn(text));
    fold = foldVn(text);
    accented = lower != fold;
  }

  final String text;
  late final String lower, fold;

  /// Người dùng có gõ dấu → từ không dấu đúng là không dấu ("con" không phải "còn").
  late final bool accented;

  static final _cache = <String, (RegExp, List<String>)>{};

  /// Tìm cụm [phrase] (viết có dấu) theo ranh giới từ. Từ gõ không dấu khớp khi cả câu không dấu, hoặc khi [loose].
  Iterable<(int, int)> find(String phrase, {int from = 0, int? to, bool loose = false}) sync* {
    final (re, words) = _cache.putIfAbsent(phrase, () {
      final w = normTone(lowerVn(phrase)).split(' ');
      return (RegExp('(?<![a-z0-9])${foldVn(phrase).split(' ').map(RegExp.escape).join(r'\s+')}(?![a-z0-9])'), w);
    });
    for (final m in re.allMatches(fold, from)) {
      if (to != null && m.end > to) break;
      final got = lower.substring(m.start, m.end).split(RegExp(r'\s+'));
      var ok = got.length == words.length;
      for (var i = 0; ok && i < words.length; i++) {
        ok = got[i] == words[i] || ((loose || !accented) && got[i] == foldVn(got[i]));
      }
      if (ok) yield (m.start, m.end);
    }
  }

  (int, int)? first(Iterable<String> phrases, {int from = 0, int? to, bool loose = false}) {
    (int, int)? best;
    for (final p in phrases) {
      for (final h in find(p, from: from, to: to, loose: loose)) {
        if (best == null || h.$1 < best.$1 || (h.$1 == best.$1 && h.$2 > best.$2)) best = h;
        break;
      }
    }
    return best;
  }
}
