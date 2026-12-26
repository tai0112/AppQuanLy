import 'dart:math' as math;

import 'package:flutter/foundation.dart';

import 'entry_draft.dart';
import 'quick_parser.dart' show ruleKey;

/// Một đoạn đã nghe trong lượt nói. [key] và [amount] là lời NGHE được, không phải giá trị người dùng đã sửa.
class _Slot {
  _Slot(this.line, {this.dropped = false}) : key = ruleKey(line.note), amount = line.amount;
  DraftLine line;
  String key;
  double? amount;
  bool dropped;
}

/// Các khoản tạm tính của MỘT lượt nói. Mỗi bản chữ tạm thay cả câu trước đó, nên phải ghép lại với dòng cũ: cùng đoạn thì giữ ID, giữ
/// trường đã sửa tay, và đoạn người dùng đã xoá thì không hiện lại, kể cả khi bản cuối đến muộn. Chỉ nằm trong bộ nhớ.
class SpokenTurn extends ChangeNotifier {
  var _slots = <_Slot>[];
  final _undo = <String>[];

  /// Câu đang nghe giống một lệnh sửa nháp: không vẽ khoản tạm tính.
  bool command = false;

  List<DraftLine> get lines => [
    for (final s in _slots)
      if (!s.dropped) s.line,
  ];

  /// Các dòng đã xoá trong lúc nghe, theo thứ tự xoá, kèm vị trí trong câu.
  List<({DraftLine line, int index})> get removed => [
    for (final id in _undo)
      for (final (i, s) in _slots.indexed)
        if (s.line.id == id) (line: s.line, index: _slots.take(i).where((x) => !x.dropped).length),
  ];

  bool get canUndo => _undo.isNotEmpty;

  /// Ghép kết quả phân tích mới nhất. [last]: đây là bản cuối. Trả về số khoản không ghép chắc chắn được với dòng người dùng đã sửa: dòng
  /// đã sửa được giữ, các khoản đó được thêm nhưng CHƯA chọn để lưu.
  int update(List<DraftLine> parsed, {bool last = false}) {
    final old = _slots;
    final pair = _align(old, parsed);
    final out = <_Slot>[];
    var unsure = 0, i = 0, j = 0;
    while (i < old.length || j < parsed.length) {
      // Các đoạn chưa ghép được, nằm giữa hai cặp đã ghép.
      var keptEdit = false;
      while (i < old.length && pair[i] == null) {
        final o = old[i++];
        if (!o.dropped && o.line.edited.isEmpty) continue; // máy đổi ý, người dùng chưa đụng tới
        keptEdit |= !o.dropped;
        out.add(o);
      }
      final stop = i < old.length ? pair[i]! : parsed.length;
      while (j < stop) {
        final n = _Slot(parsed[j++]);
        if (last && keptEdit) {
          n.line.selected = false;
          unsure++;
        }
        out.add(n);
      }
      if (i < old.length) {
        final o = old[i++], n = _Slot(parsed[j++], dropped: o.dropped);
        carryEdits(n.line, o.line);
        out.add(n);
      }
    }
    _slots = out;
    notifyListeners();
    return unsure;
  }

  _Slot? _of(String id) => _slots.where((s) => s.line.id == id).firstOrNull;

  void remove(String id) {
    final s = _of(id);
    if (s == null || s.dropped) return;
    s.dropped = true;
    _undo.add(id);
    notifyListeners();
  }

  void undo() {
    if (_undo.isEmpty) return;
    _of(_undo.removeLast())?.dropped = false;
    notifyListeners();
  }

  void setAmount(String id, double v) {
    final l = _of(id)?.line;
    if (l == null) return;
    l
      ..amount = v.isFinite && v > 0 ? v : null
      ..amountChoices = []
      ..markEdited(DraftField.amount);
    if (l.amount == null) l.needs[DraftNeed.amount] = 'Chưa có số tiền';
    notifyListeners();
  }

  /// Ghép đúng thứ tự hai chuỗi đoạn sao cho tổng độ giống lớn nhất. Trả về đoạn cũ → vị trí mới.
  static Map<int, int> _align(List<_Slot> old, List<DraftLine> now) {
    final n = old.length, m = now.length;
    if (n == 0 || m == 0) return const {};
    final keys = [for (final l in now) ruleKey(l.note)];
    final like = [
      for (final o in old) [for (var j = 0; j < m; j++) _like(o, keys[j], now[j].amount)],
    ];
    final best = List.generate(n + 1, (_) => List.filled(m + 1, 0));
    for (var i = n - 1; i >= 0; i--) {
      for (var j = m - 1; j >= 0; j--) {
        final skip = math.max(best[i + 1][j], best[i][j + 1]);
        best[i][j] = like[i][j] == 0 ? skip : math.max(skip, like[i][j] + best[i + 1][j + 1]);
      }
    }
    final out = <int, int>{};
    for (var i = 0, j = 0; i < n && j < m;) {
      if (like[i][j] > 0 && best[i][j] == like[i][j] + best[i + 1][j + 1]) {
        out[i++] = j++;
      } else if (best[i][j] == best[i + 1][j]) {
        i++;
      } else {
        j++;
      }
    }
    return out;
  }

  static int _like(_Slot o, String key, double? amount) {
    final sameAmount = amount != null && amount == o.amount;
    if (key.isNotEmpty && key == o.key) return sameAmount ? 10 : 8;
    if (key.isNotEmpty && o.key.isNotEmpty) {
      if (key.startsWith(o.key) || o.key.startsWith(key)) return sameAmount ? 8 : 6;
      final a = key.split(' ').toSet(), b = o.key.split(' ').toSet();
      if (a.intersection(b).length * 2 >= a.union(b).length) return sameAmount ? 7 : 5;
    }
    if (sameAmount) return 4;
    // Khác cả chữ lẫn số: chỉ nối ID theo vị trí khi người dùng chưa xoá, chưa sửa dòng cũ.
    return o.dropped || o.line.edited.isNotEmpty ? 0 : 1;
  }
}
