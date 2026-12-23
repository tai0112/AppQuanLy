// Map V3 — dọn bản đồ (thuần Dart).
//
// Liệt kê khoản chi trong kỳ đang xem cần xem lại vị trí: thiếu vị trí, toạ độ đáng ngờ, tên trùng (cùng tên nhưng khác cách
// viết hoặc chỗ có ghim chỗ không), điểm do mẫu định kỳ chép sang. KHÔNG tự sửa gì: người dùng chọn nhiều khoản, xem trước số
// khoản + tổng, xác nhận rồi mới ghi; có hoàn tác.
// Chống ghi đè: mỗi khoản được chụp lại (updatedAt, revision, địa điểm) lúc liệt kê. Lúc ghi / hoàn tác, bản ghi đã đổi so với
// bản chụp (vừa sửa ở máy khác / trên web rồi đồng bộ về, hoặc đã xoá) → BỎ QUA khoản đó và báo lại. Bản ghi gửi lên giữ nguyên
// `revision` máy chủ nên máy chủ vẫn từ chối nếu bản web mới hơn (revision_conflict, xử lý sẵn ở LocalStore).
import '../../core/format.dart';
import '../local_store.dart';
import '../logic.dart' show matchesTemplateLocation;
import '../models.dart';
import '../report/report_engine.dart';
import 'coords.dart';

enum CleanupKind { missing, suspicious, duplicateName, template }

const cleanupKindLabels = {
  CleanupKind.missing: 'Thiếu vị trí',
  CleanupKind.suspicious: 'Toạ độ đáng ngờ',
  CleanupKind.duplicateName: 'Tên trùng',
  CleanupKind.template: 'Theo mẫu định kỳ',
};

/// Bản chụp các trường quyết định "đã bị sửa nơi khác hay chưa".
class TxnSnap {
  TxnSnap(Map<String, dynamic> m)
    : id = m['id'] as String,
      updatedAt = m['updatedAt']?.toString(),
      revision = (m['revision'] as num?)?.toInt() ?? 0,
      location = m['location'],
      latitude = m['latitude'],
      longitude = m['longitude'],
      deleted = m['deletedAt'] != null;
  final String id;
  final String? updatedAt;
  final int revision;
  final Object? location, latitude, longitude;
  final bool deleted;

  bool sameAs(Map<String, dynamic>? m) {
    if (m == null || m['deletedAt'] != null || deleted) return false;
    return m['updatedAt']?.toString() == updatedAt &&
        ((m['revision'] as num?)?.toInt() ?? 0) == revision &&
        m['location'] == location &&
        m['latitude'] == latitude &&
        m['longitude'] == longitude;
  }
}

class CleanupItem {
  CleanupItem(this.txn, this.kind, this.reason, this.value, {this.groupKey, this.groupLabel, this.knownPoint}) : snap = TxnSnap(txn.m);
  final Txn txn;
  final CleanupKind kind;
  final String reason;

  /// Giá trị đã quy đổi về tiền chính (null = thiếu tỷ giá; vẫn liệt kê nhưng không cộng vào tổng xem trước).
  final double? value;

  /// Nhóm "tên trùng": khoá tên bỏ dấu + nhãn hiển thị + toạ độ đã biết gần nhất của tên đó (gợi ý gắn).
  final String? groupKey, groupLabel;
  final ({double lat, double lng})? knownPoint;
  final TxnSnap snap;
}

class CleanupReport {
  CleanupReport(this.items);
  final Map<CleanupKind, List<CleanupItem>> items;
  int get total => items.values.fold(0, (s, l) => s + l.length);
}

/// Xem trước: số khoản + tổng (đã quy đổi) + số khoản thiếu tỷ giá.
({int count, double total, int missingRate}) cleanupPreview(Iterable<CleanupItem> picked) {
  final ids = <String>{};
  var total = 0.0;
  var miss = 0;
  for (final i in picked) {
    if (!ids.add(i.txn.id)) continue; // một khoản có thể nằm ở hai nhóm → chỉ tính một lần
    if (i.value == null) {
      miss++;
    } else {
      total += i.value!;
    }
  }
  return (count: ids.length, total: total, missingRate: miss);
}

CleanupReport buildCleanup(ReportEngine e, ReportFilter q) {
  final p = e.period(q);
  final out = {for (final k in CleanupKind.values) k: <CleanupItem>[]};
  final rules = {for (final r in e.f.store.all(E.recurringRules)) r['id'] as String: RecurringRule(r)};
  final byName = <String, List<Txn>>{};
  final txns = [
    for (final t in e.select(q, p.from, p.actualTo))
      if (t.type == TxType.expense) t,
  ]..sort((a, b) => b.occurredAt.compareTo(a.occurredAt));
  for (final t in txns) {
    final v = e.baseOf(t);
    final c = normalizeCoord(t.m['latitude'], t.m['longitude']);
    final name = t.location?.trim() ?? '';
    if (name.isEmpty && c.issue == CoordIssue.missing) {
      out[CleanupKind.missing]!.add(CleanupItem(t, CleanupKind.missing, 'Chưa có tên địa điểm và toạ độ', v));
    }
    final why = switch (c.issue) {
      CoordIssue.invalid => 'Toạ độ lỗi hoặc ngoài phạm vi',
      CoordIssue.nullIsland => 'Toạ độ (0, 0) — thường là giá trị mặc định lỗi',
      CoordIssue.ok when c.lat.abs() > mercatorMaxLat => 'Toạ độ gần cực, không vẽ được trên bản đồ',
      _ => null,
    };
    if (why != null) out[CleanupKind.suspicious]!.add(CleanupItem(t, CleanupKind.suspicious, why, v));
    final rule = rules[t.recurringRuleId];
    if (rule != null && matchesTemplateLocation(rule.template, t.location, t.latitude, t.longitude)) {
      out[CleanupKind.template]!.add(CleanupItem(t, CleanupKind.template, 'Địa điểm chép từ mẫu "${rule.name}"', v));
    }
    if (name.isNotEmpty) byName.putIfAbsent(Fmt.fold(name.toLowerCase()), () => []).add(t);
  }
  for (final MapEntry(key: k, value: list) in byName.entries) {
    if (list.length < 2) continue;
    final spellings = {for (final t in list) t.location!.trim()};
    final pinned = list.where((t) => txnCoord(t) != null).toList();
    final unpinned = list.length - pinned.length;
    if (spellings.length < 2 && (pinned.isEmpty || unpinned == 0)) continue;
    final known = pinned.isEmpty ? null : txnCoord(pinned.first); // mới nhất trước
    final label = list.first.location!.trim();
    final why = spellings.length > 1 ? '${spellings.length} cách viết: ${spellings.take(3).join(' / ')}' : '$unpinned / ${list.length} khoản chưa có ghim';
    for (final t in list) {
      out[CleanupKind.duplicateName]!.add(CleanupItem(t, CleanupKind.duplicateName, why, e.baseOf(t), groupKey: k, groupLabel: label, knownPoint: known));
    }
  }
  return CleanupReport(out);
}

/// Một khoản đã ghi trong lượt dọn — đủ để hoàn tác (giá trị cũ) và nhận ra bản ghi đã bị sửa tiếp sau đó.
class CleanupEntry {
  CleanupEntry(this.id, this.old, this.written);
  final String id;
  final Map<String, Object?> old;
  final TxnSnap written;
}

class CleanupResult {
  CleanupResult(this.entries, this.conflicts);
  final List<CleanupEntry> entries;

  /// Khoản bị bỏ qua vì đã đổi / đã xoá kể từ lúc xem trước.
  final List<String> conflicts;
  int get applied => entries.length;
}

/// Gắn địa điểm cho các khoản đã chọn (sau khi người dùng xác nhận). [lat]/[lng] null = bỏ toạ độ, giữ tên (nếu [name] null thì
/// giữ tên cũ). Khoản đã đổi so với bản chụp → bỏ qua.
CleanupResult applyCleanup(LocalStore store, List<TxnSnap> snaps, {String? name, double? lat, double? lng}) {
  final entries = <CleanupEntry>[];
  final conflicts = <String>[];
  final seen = <String>{};
  for (final s in snaps) {
    if (!seen.add(s.id)) continue;
    final cur = store.get(E.transactions, s.id);
    if (!s.sameAs(cur)) {
      conflicts.add(s.id);
      continue;
    }
    final old = {'location': cur!['location'], 'latitude': cur['latitude'], 'longitude': cur['longitude']};
    final rec = store.put(E.transactions, {'id': s.id, 'location': name ?? cur['location'], 'latitude': lat, 'longitude': lng}, notify: false);
    entries.add(CleanupEntry(s.id, old, TxnSnap(rec)));
  }
  if (entries.isNotEmpty) store.notifyListeners();
  return CleanupResult(entries, conflicts);
}

/// Hoàn tác một lượt dọn: chỉ trả lại khoản CHƯA bị sửa tiếp sau lượt đó; khoản đã đổi → bỏ qua và báo lại.
CleanupResult undoCleanup(LocalStore store, CleanupResult r) {
  final back = <CleanupEntry>[];
  final conflicts = <String>[];
  for (final e in r.entries) {
    final cur = store.get(E.transactions, e.id);
    if (!e.written.sameAs(cur)) {
      conflicts.add(e.id);
      continue;
    }
    final rec = store.put(E.transactions, {'id': e.id, ...e.old}, notify: false);
    back.add(CleanupEntry(e.id, const {}, TxnSnap(rec)));
  }
  if (back.isNotEmpty) store.notifyListeners();
  return CleanupResult(back, conflicts);
}
