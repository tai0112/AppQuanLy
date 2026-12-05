import 'dart:convert';
import 'dart:math' as math;

import 'package:uuid/uuid.dart';

import '../core/format.dart';
import 'local_store.dart';
import 'logic.dart';
import 'models.dart';

/// Trạng thái hiển thị của hũ — SUY RA từ số dư sổ hũ, mục tiêu và mốc hoàn thành (không lưu trạng thái song song dễ lệch).
enum JarStatus {
  wish('Mong muốn'),
  saving('Đang tích luỹ'),
  reached('Đã đạt'),
  completed('Đã hoàn thành'),
  closed('Đã lưu trữ');

  const JarStatus(this.label);
  final String label;
}

/// Kế hoạch tích luỹ của một hũ tại một thời điểm. S = số dư theo sổ, T = mục tiêu, M = mức dự kiến mỗi tháng (cùng tiền tệ hũ).
class JarPlan {
  const JarPlan({
    required this.saved,
    required this.target,
    required this.status,
    required this.overdue,
    this.monthly,
    this.periodsByPlan,
    this.periodsToDeadline,
    this.perPeriodForDeadline,
  });

  final double saved;
  final double target;
  final JarStatus status;

  /// Quá hạn: sau hạn, chưa hoàn thành và CHƯA đủ tiền (đủ tiền thì hiện "Đã đạt", không cảnh báo thiếu).
  final bool overdue;
  final double? monthly;

  /// Số kỳ (tháng) cần theo mức dự kiến: ceil(R / M). Null = chưa có kế hoạch hoặc đã đủ.
  final int? periodsByPlan;

  /// Số kỳ nạp còn lại tới hạn (0 = hạn đã qua). Null = không đặt hạn.
  final int? periodsToDeadline;

  /// Số cần nạp mỗi kỳ để kịp hạn (làm tròn LÊN theo số lẻ tiền tệ). Nếu không còn kỳ: = R (cần bổ sung ngay).
  final double? perPeriodForDeadline;

  bool get hasTarget => target > 0;

  /// Còn thiếu R = max(T − S, 0).
  double get remaining => hasTarget ? math.max(target - saved, 0) : 0;

  /// Tiến độ 0..1 cho thanh progress (null khi không có mục tiêu — không hiện % vô nghĩa).
  double? get progress => hasTarget ? (saved / target).clamp(0.0, 1.0) : null;

  /// % thực (có thể > 100) để hiện riêng phần vượt mục tiêu.
  double? get percent => hasTarget ? saved / target * 100 : null;

  double get surplus => hasTarget ? math.max(saved - target, 0) : 0;
}

/// Bộ tính dùng chung cho danh sách, chi tiết, trang chủ, nhắc và test.
class SavingsGoals {
  SavingsGoals._();

  static DateTime _date(DateTime d) => DateTime(d.year, d.month, d.day);

  /// Kỳ nạp thứ [k] tính từ [start]: cùng ngày trong tháng, tháng thiếu ngày → ngày cuối tháng; luôn tính từ ngày gốc nên không trôi (31 → 28/2 → 31/3).
  static DateTime periodDate(DateTime start, int k) {
    final first = DateTime(start.year, start.month + k, 1);
    final last = DateTime(first.year, first.month + 1, 0).day;
    return DateTime(first.year, first.month, math.min(start.day, last));
  }

  /// Chính sách: kỳ nạp = mỗi tháng một lần, kỳ đầu là HÔM NAY, các kỳ sau cùng ngày các tháng tiếp theo.
  /// Số kỳ còn lại = số kỳ có ngày ≤ hạn (hạn hôm nay → 1 kỳ; hạn đã qua → 0).
  static int periodsUntil(DateTime today, DateTime deadline) {
    final t = _date(today), d = _date(deadline);
    if (d.isBefore(t)) return 0;
    var n = 0;
    while (!periodDate(t, n).isAfter(d) && n < 12 * 200) {
      n++;
    }
    return n;
  }

  /// Làm tròn lên theo số lẻ tiền tệ (0 / 2 / 4…) để tổng các kỳ không hụt mục tiêu vì làm tròn.
  static double ceilTo(double v, int decimals) {
    final f = math.pow(10, decimals).toDouble();
    final scaled = v * f;
    final r = scaled.roundToDouble();
    // Bỏ nhiễu dấu phẩy động (vd 6000000.0000001) trước khi làm tròn lên
    return ((scaled - r).abs() < 1e-6 ? r : scaled.ceilToDouble()) / f;
  }

  static JarStatus status(Jar j, double saved) {
    if (j.completedAt != null) return JarStatus.completed;
    if (j.isClosed) return JarStatus.closed;
    if (j.target > 0 && saved >= j.target - 1e-9) return JarStatus.reached;
    if (saved <= 0) return JarStatus.wish;
    return JarStatus.saving;
  }

  static JarPlan plan(Jar j, double saved, {DateTime? today, int decimals = 0}) {
    final now = today ?? DateTime.now();
    final st = status(j, saved);
    final target = j.target > 0 ? j.target : 0.0;
    final r = target > 0 ? math.max(target - saved, 0.0) : 0.0;
    final m = (j.plannedMonthly ?? 0) > 0 ? j.plannedMonthly : null;
    int? byPlan;
    if (r > 1e-9 && m != null) byPlan = (r / m - 1e-9).ceil();
    int? left;
    double? per;
    if (j.deadline != null && target > 0 && r > 1e-9 && st != JarStatus.completed) {
      left = periodsUntil(now, j.deadline!);
      per = left == 0 ? ceilTo(r, decimals) : ceilTo(r / left, decimals);
    }
    final overdue =
        j.deadline != null && _date(now).isAfter(_date(j.deadline!)) && st != JarStatus.completed && st != JarStatus.reached && st != JarStatus.closed;
    return JarPlan(
      saved: saved,
      target: target,
      status: st,
      overdue: overdue,
      monthly: m,
      periodsByPlan: byPlan,
      periodsToDeadline: left,
      perPeriodForDeadline: per,
    );
  }

  static String periodsText(int n) => n >= 12 && n % 12 == 0 ? '${n ~/ 12} năm' : (n > 12 ? '${n ~/ 12} năm ${n % 12} tháng' : '$n tháng');

  /// Danh mục hũ gợi ý khi người dùng chưa có — chỉ tạo khi người dùng bấm (không tự seed → không hồi sinh danh mục đã xoá).
  static const suggestedCategories = <(String, String, String)>[
    ('Tiết kiệm thông thường', 'savings', '#F5A524'),
    ('Mua sắm', 'shopping_bag', '#E93D82'),
    ('Du lịch', 'flight', '#0090FF'),
    ('Quỹ dự phòng', 'shield', '#30A46C'),
    ('Học tập', 'school', '#8E4EC6'),
    ('Mua nhà', 'home', '#F76B15'),
    ('Mua xe', 'directions_car', '#12A594'),
    ('Kết hôn', 'favorite', '#E5484D'),
  ];

  /// Tạo các danh mục gợi ý còn thiếu (so theo tên, không phân biệt hoa thường). Trả số danh mục đã tạo.
  static int createSuggested(LocalStore store) {
    final have = store.all(E.categories).map(Category.new).where((c) => c.type == CatType.jar).map((c) => Fmt.fold(c.name)).toSet();
    var n = 0, order = store.all(E.categories).length * 100;
    for (final (name, icon, color) in suggestedCategories) {
      if (have.contains(Fmt.fold(name))) continue;
      store.put(E.categories, {'name': name, 'type': CatType.jar, 'icon': icon, 'color': color, 'sortOrder': order += 10}, notify: false);
      n++;
    }
    if (n > 0) store.commit();
    return n;
  }
}

/// Kết quả kiểm tra trước khi ghi nghiệp vụ tiền (null = hợp lệ).
typedef GoalError = String?;

/// Nghiệp vụ tiền của hũ. Nguyên tắc hạch toán CHI TỪ HŨ (phương án 2 của đặc tả — engine giao dịch bắt buộc có tài khoản):
///   lần rút hũ về đúng tài khoản thanh toán (−X hũ, +X tài khoản) + giao dịch CHI từ chính tài khoản đó (−X tài khoản, chi tiêu +X),
///   cùng một operationId. Tác động ròng: tài khoản 0, hũ −X, chi tiêu +X đúng một lần; nạp/rút không tính thu/chi.
/// Id các bản ghi là UUID v5 theo operationId → bấm lưu 2 lần / gửi lại chỉ ghi đè đúng bản cũ.
/// Ghi local qua journal: lưu ý định trước, ghi xong mới xoá; mở app thấy journal dở → ghi lại (idempotent).
class GoalActions {
  GoalActions._();

  static const _journalKey = 'jarOpJournal';
  static const _ns = '6f1c2b0e-8d5a-5b6e-9a51-3c1f0d7e2a44';

  static String newOperationId() => newId();
  static String idFor(String op, String part) => const Uuid().v5(_ns, '$op|$part');

  /// Ghi nhiều bản ghi như một đơn vị: journal → ghi → xoá journal. [records]: (bảng, dữ liệu).
  static void _apply(LocalStore store, List<(String, Map<String, dynamic>)> records) {
    store.setMeta(
      _journalKey,
      jsonEncode([
        for (final (e, d) in records) {'e': e, 'd': d},
      ]),
    );
    for (final (e, d) in records) {
      store.put(e, d, notify: false);
    }
    store.setMeta(_journalKey, null);
    store.commit();
  }

  /// Gọi khi mở app: hoàn tất nghiệp vụ bị ngắt giữa chừng (tắt app / hết pin giữa các lần ghi).
  static bool recover(LocalStore store) {
    final raw = store.meta(_journalKey);
    if (raw == null || raw.isEmpty) return false;
    try {
      final list = (jsonDecode(raw) as List).cast<Map>();
      _apply(store, [for (final m in list) (m['e'] as String, Map<String, dynamic>.from(m['d'] as Map))]);
      return true;
    } catch (_) {
      store.setMeta(_journalKey, null);
      return false;
    }
  }

  /// Kiểm tra chi từ hũ. Cùng tiền tệ bắt buộc (v1): tài khoản thanh toán phải cùng tiền tệ với hũ.
  static GoalError checkSpend(Finance f, Jar j, {required double amount, double withdrawRemainder = 0, required String? accountId}) {
    if (!(amount > 0) || amount.isInfinite) return 'Nhập số tiền chi thực tế';
    if (withdrawRemainder < 0) return 'Số tiền rút không hợp lệ';
    final acc = f.account(accountId);
    if (acc == null) return 'Chọn tài khoản thanh toán';
    if (acc.currencyCode != j.currencyCode) return 'Tài khoản phải cùng tiền tệ với hũ (${j.currencyCode})';
    final saved = f.jarSaved(j.id);
    if (amount + withdrawRemainder > saved + 1e-9) {
      return 'Hũ chỉ còn ${f.money(saved, j.currencyCode)} — thiếu ${f.money(amount + withdrawRemainder - saved, j.currencyCode)}. Nạp thêm trước khi chi.';
    }
    if (j.completionOperationId != null && j.completedAt != null) return 'Mục tiêu đã được thực hiện — hoàn tác trước nếu muốn ghi lại';
    return null;
  }

  /// Chi thực hiện mục tiêu từ hũ (+ tuỳ chọn rút phần dư về cùng tài khoản trong cùng nghiệp vụ).
  static GoalError spend(
    LocalStore store,
    Finance f,
    Jar j, {
    required String operationId,
    required double amount,
    required String accountId,
    String? expenseCategoryId,
    DateTime? at,
    String? note,
    double withdrawRemainder = 0,
  }) {
    final err = checkSpend(f, j, amount: amount, withdrawRemainder: withdrawRemainder, accountId: accountId);
    if (err != null) return err;
    final when = toIso8601WithOffset(at ?? DateTime.now());
    final text = (note == null || note.trim().isEmpty) ? 'Thực hiện mục tiêu: ${j.name}' : note.trim();
    final cat = f.category(expenseCategoryId);
    _apply(store, [
      (
        E.jarTransactions,
        {
          'id': idFor(operationId, 'jar'),
          'jarId': j.id,
          'accountId': accountId,
          'amount': -amount,
          'note': text,
          'occurredAt': when,
          'operationId': operationId,
        },
      ),
      if (withdrawRemainder > 0)
        (
          E.jarTransactions,
          {
            'id': idFor(operationId, 'rest'),
            'jarId': j.id,
            'accountId': accountId,
            'amount': -withdrawRemainder,
            'note': 'Rút phần dư sau khi thực hiện mục tiêu',
            'occurredAt': when,
            'operationId': operationId,
          },
        ),
      (
        E.transactions,
        {
          'id': idFor(operationId, 'txn'),
          'type': TxType.expense,
          'amount': amount,
          'currencyCode': j.currencyCode,
          'accountId': accountId,
          'categoryId': cat?.id,
          'categoryName': cat?.name,
          'occurredAt': when,
          'note': text,
          'jarId': j.id,
          'operationId': operationId,
        },
      ),
      (E.savingsJars, {...j.m, 'completedAt': when, 'actualCost': amount, 'completionOperationId': operationId, 'operationId': operationId}),
    ]);
    return null;
  }

  /// Chỉ đánh dấu hoàn thành (đã mua bên ngoài…): KHÔNG trừ tiền, không tạo chi. Tiền còn trong hũ vẫn là tài sản.
  static void markCompleted(LocalStore store, Jar j, {double? actualCost, DateTime? at}) {
    store.put(E.savingsJars, {
      ...j.m,
      'completedAt': toIso8601WithOffset(at ?? DateTime.now()),
      'actualCost': actualCost,
      'completionOperationId': null,
      'operationId': null,
    });
  }

  /// Giao dịch chi có thể liên kết: chi, cùng tiền tệ, chưa thuộc nghiệp vụ hũ và chưa gắn hũ khác.
  static List<Txn> linkable(Finance f, Jar j) => f.transactions
      .where((t) => t.type == TxType.expense && t.currencyCode == j.currencyCode && t.operationId == null && (t.jarId == null || t.jarId == j.id))
      .toList();

  /// Liên kết chi tiêu ĐÃ ghi nhận: chỉ gắn nhãn hũ + đánh dấu hoàn thành; không tạo chi mới, không trừ hũ.
  static GoalError linkExisting(LocalStore store, Finance f, Jar j, String txnId) {
    final rec = store.get(E.transactions, txnId);
    if (rec == null) return 'Giao dịch không còn tồn tại';
    final t = Txn(rec);
    if (t.type != TxType.expense) return 'Chỉ liên kết được khoản chi';
    if (t.operationId != null) return 'Giao dịch này đã thuộc một nghiệp vụ chi từ hũ';
    if (t.jarId != null && t.jarId != j.id) return 'Giao dịch đã liên kết với hũ khác';
    if (t.currencyCode != j.currencyCode) return 'Giao dịch khác tiền tệ với hũ';
    _apply(store, [
      (E.transactions, {...rec, 'jarId': j.id}),
      (E.savingsJars, {...j.m, 'completedAt': toIso8601WithOffset(t.occurredAt), 'actualCost': t.amount, 'completionOperationId': null, 'operationId': null}),
    ]);
    return null;
  }

  /// Hoàn tác thực hiện mục tiêu: xoá (mềm) các bản ghi của nghiệp vụ chi + bỏ mốc hoàn thành, gửi cùng operationId.
  /// Liên kết giao dịch có sẵn thì chỉ gỡ nhãn hũ (giao dịch giữ nguyên).
  static void undo(LocalStore store, Jar j) {
    final op = j.completionOperationId;
    final now = DateTime.now().toUtc().toIso8601String();
    _apply(store, [
      if (op != null) ...[
        for (final r in store.all(E.jarTransactions).where((x) => x['operationId'] == op)) (E.jarTransactions, {...r, 'deletedAt': now}),
        for (final r in store.all(E.transactions).where((x) => x['operationId'] == op)) (E.transactions, {...r, 'deletedAt': now}),
      ] else
        for (final r in store.all(E.transactions).where((x) => x['jarId'] == j.id && x['operationId'] == null)) (E.transactions, {...r, 'jarId': null}),
      (E.savingsJars, {...j.m, 'completedAt': null, 'actualCost': null, 'completionOperationId': null, 'operationId': op}),
    ]);
  }

  /// Rút thường: không cho rút quá số dư (không làm hũ âm bằng chức năng mới).
  static GoalError checkWithdraw(Finance f, Jar j, double amount) {
    if (!(amount > 0)) return 'Nhập số tiền';
    final saved = f.jarSaved(j.id);
    if (amount > saved + 1e-9) return 'Hũ chỉ còn ${f.money(saved, j.currencyCode)}';
    return null;
  }
}

/// Giao dịch thuộc nghiệp vụ chi từ hũ (hũ còn tồn tại) → khoá sửa / xoá ở màn giao dịch, chỉ hoàn tác tại màn hũ
/// (tránh xoá một nửa nghiệp vụ làm lệch số dư). Hũ đã xoá thì giao dịch là chi tiêu bình thường.
bool isJarLinked(LocalStore store, Txn t) => t.operationId != null && t.jarId != null && store.get(E.savingsJars, t.jarId) != null;

/// Nhắc hũ (tuỳ chọn, bật theo từng hũ): trước hạn 7 ngày + đúng hạn; nhắc nạp theo kế hoạch tháng (2 kỳ tới).
/// Id ổn định 900000–989999 theo hũ + loại mốc + ngày → lập lại không trùng; nội dung không lộ số tiền.
class JarReminders {
  JarReminders._();

  static int _fnv(String s) {
    var h = 0x811c9dc5;
    for (final c in utf8.encode(s)) {
      h ^= c;
      h = (h * 0x01000193) & 0xffffffff;
    }
    return h;
  }

  static int idFor(String jarId, String kind, DateTime day) => 900000 + _fnv('$jarId|$kind|${Fmt.isoDate(day)}') % 90000;

  static List<({DateTime at, int id, Jar jar, String title, String body})> plan(Finance f, DateTime now, {int limit = 8}) {
    final out = <({DateTime at, int id, Jar jar, String title, String body})>[];
    for (final j in f.store.all(E.savingsJars).map(Jar.new)) {
      if (!j.remindEnabled || j.isClosed || j.completedAt != null) continue;
      final saved = f.jarSaved(j.id);
      final reached = j.target > 0 && saved >= j.target;
      if (j.deadline != null && !reached) {
        final d = j.deadline!;
        for (final (off, kind) in const [(7, 'd7'), (0, 'd0')]) {
          final day = DateTime(d.year, d.month, d.day - off);
          final at = DateTime(day.year, day.month, day.day, 9);
          if (at.isAfter(now)) {
            out.add((
              at: at,
              id: idFor(j.id, kind, day),
              jar: j,
              title: '🐷 ${j.name}',
              body: off == 0 ? 'Hôm nay là hạn của mục tiêu' : 'Còn $off ngày tới hạn mục tiêu',
            ));
          }
        }
      }
      if ((j.plannedMonthly ?? 0) > 0 && !reached) {
        final base = j.createdAt;
        var k = 0;
        var added = 0;
        while (added < 2 && k < 12 * 50) {
          final day = SavingsGoals.periodDate(DateTime(base.year, base.month, base.day), k++);
          final at = DateTime(day.year, day.month, day.day, 9);
          if (!at.isAfter(now)) continue;
          out.add((at: at, id: idFor(j.id, 'm', day), jar: j, title: '🐷 ${j.name}', body: 'Đến kỳ nạp tiền theo kế hoạch'));
          added++;
        }
      }
    }
    out.sort((a, b) => a.at.compareTo(b.at));
    return out.take(limit).toList();
  }
}
