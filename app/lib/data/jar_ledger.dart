import 'dart:convert';

import 'package:flutter/foundation.dart' show visibleForTesting;

import '../core/format.dart';
import 'local_store.dart';
import 'models.dart';

/// Kết quả kiểm tra / ghi nghiệp vụ tiền của hũ (null = hợp lệ / đã ghi).
typedef JarError = String?;

/// Một dòng của màn đối soát hũ (chỉ đọc).
class JarAuditEntry {
  const JarAuditEntry({
    required this.rec,
    required this.units,
    required this.running,
    required this.deleted,
    required this.pending,
    required this.linked,
    required this.firstNegative,
  });

  final JarTxn rec;

  /// Số tiền (đơn vị 1e-4, dương = nạp).
  final BigInt units;

  /// Số dư sau dòng này (chỉ tính bản ghi còn hiệu lực).
  final BigInt running;
  final bool deleted;

  /// Chưa đồng bộ lên máy chủ.
  final bool pending;

  /// Thuộc nghiệp vụ chi mục tiêu.
  final bool linked;

  /// Dòng làm hũ âm lần đầu.
  final bool firstNegative;
}

/// Bất biến số dư hũ & lệnh ghi DÙNG CHUNG cho mọi thao tác tiền của hũ (nạp / rút / sửa / xoá lịch sử; chi mục tiêu dùng
/// [balanceUnits] + [checkAmount] qua `GoalActions`).
///
/// - Tiền tính bằng số nguyên đơn vị 1e-4 (khớp decimal(19,4) máy chủ, BigInt → không sai số dấu phẩy động, không epsilon):
///   rút đúng toàn bộ được, thừa 1 đơn vị nhỏ nhất của tiền tệ bị chặn.
/// - Luôn ĐỌC LẠI hũ / tài khoản / sổ trong kho tại lúc ghi (không tin số dư chụp lúc mở form).
/// - Khoá đồng bộ theo hũ trước mọi bước async (bấm 2 lần / hai luồng không chen nhau).
/// - Id bản ghi do form cấp một lần (UUID v5 theo operationId) → bấm lưu lại / gửi lại chỉ ghi đè đúng bản cũ.
/// - Phiên kho ([LocalStore.epoch]) đổi (đăng xuất giữa chừng) → huỷ, không ghi vào chủ sở hữu mới.
class JarLedger {
  JarLedger._();

  static const scale = 4;
  static final BigInt _ten = BigInt.from(10);
  static final BigInt one = _ten.pow(scale);

  /// Giới hạn máy chủ (999.999.999.999.999).
  static final BigInt maxUnits = BigInt.parse('999999999999999') * one;

  /// Số dư lớn nhất mà một số double còn biểu diễn chính xác (web dùng double cho mọi số) — chặn nhập vượt.
  static final BigInt _maxSafe = BigInt.parse('9007199254740991');

  /// (đơn vị 1e-4, đúng chính xác không cần làm tròn). null = NaN / vô cực / không phải số.
  /// Đọc theo chuỗi thập phân ngắn nhất của số (giống chuỗi JSON máy chủ nhận) → khớp tuyệt đối với decimal phía server.
  static (BigInt, bool)? _parse(Object? v) {
    if (v == null) return (BigInt.zero, true);
    if (v is! num || !v.isFinite) return null;
    var s = v.toString();
    final neg = s.startsWith('-');
    if (neg) s = s.substring(1);
    var exp = 0;
    final ei = s.indexOf(RegExp('[eE]'));
    if (ei >= 0) {
      exp = int.parse(s.substring(ei + 1));
      s = s.substring(0, ei);
    }
    final dot = s.indexOf('.');
    final digits = dot < 0 ? s : s.substring(0, dot) + s.substring(dot + 1);
    final frac = (dot < 0 ? 0 : s.length - dot - 1) - exp;
    final d = BigInt.parse(digits.isEmpty ? '0' : digits);
    final shift = scale - frac;
    BigInt r;
    var exact = true;
    if (shift >= 0) {
      r = d * _ten.pow(shift);
    } else {
      final div = _ten.pow(-shift);
      r = d ~/ div;
      final rem = d.remainder(div);
      if (rem != BigInt.zero) exact = false;
      if (rem * BigInt.two >= div) r += BigInt.one; // làm tròn nửa lên như SQL Server khi ép decimal(19,4)
    }
    return (neg ? -r : r, exact);
  }

  /// Số tiền (JSON) → đơn vị 1e-4. null = không hợp lệ (NaN / vô cực).
  static BigInt? units(Object? v) => _parse(v)?.$1;

  static double toDouble(BigInt u) => u.toDouble() / one.toDouble();

  /// Bước nhỏ nhất của tiền tệ có [decimals] số lẻ, tính theo đơn vị 1e-4.
  static BigInt step(int decimals) => _ten.pow(scale - decimals.clamp(0, scale));

  static int decimalsOf(LocalStore store, String code) {
    for (final c in store.all(E.currencies)) {
      if (c['code'] == code) return Currency(c).decimals.clamp(0, scale);
    }
    return 0;
  }

  /// Kiểm tra số tiền nhập: hữu hạn, > 0, không vượt giới hạn, đúng số lẻ của tiền tệ.
  static JarError checkAmount(Object? amount, {required int decimals, String currency = ''}) {
    final p = _parse(amount);
    if (amount == null || p == null) return 'Số tiền không hợp lệ';
    final (u, exact) = p;
    if (u <= BigInt.zero) return 'Nhập số tiền lớn hơn 0';
    if (u > maxUnits || u ~/ one > _maxSafe) return 'Số tiền vượt giới hạn cho phép';
    if (!exact || u.remainder(step(decimals)) != BigInt.zero) {
      return decimals == 0 ? '${currency.isEmpty ? 'Tiền tệ này' : currency} không có phần lẻ' : 'Tối đa $decimals chữ số thập phân';
    }
    return null;
  }

  /// Số dư khả dụng theo sổ (bản ghi còn hiệu lực), đọc trực tiếp từ kho; bỏ qua bản ghi [except].
  static BigInt balanceUnits(LocalStore store, String jarId, {String? except}) {
    var sum = BigInt.zero;
    for (final r in store.all(E.jarTransactions)) {
      if (r['jarId'] != jarId || r['id'] == except) continue;
      sum += units(r['amount']) ?? BigInt.zero;
    }
    return sum;
  }

  static double balance(LocalStore store, String jarId) => toDouble(balanceUnits(store, jarId));

  /// Hũ âm (dữ liệu lịch sử trước khi có kiểm tra, hoặc đang chờ đối soát).
  static bool isNegative(LocalStore store, String jarId) => balanceUnits(store, jarId) < BigInt.zero;

  /// [percent]% số dư, làm tròn XUỐNG theo bước tiền tệ (không bao giờ vượt số dư); 100% = đúng toàn bộ.
  static BigInt portion(BigInt balance, int decimals, int percent) {
    if (balance <= BigInt.zero || percent <= 0) return BigInt.zero;
    if (percent >= 100) return balance;
    final st = step(decimals);
    return (balance * BigInt.from(percent) ~/ BigInt.from(100)) ~/ st * st;
  }

  /// Chuỗi nhập liệu ("1.234.567,89") cho [u] — chính xác, không qua double.
  static String textOf(BigInt u, int decimals) {
    if (u <= BigInt.zero) return '';
    final ip = u ~/ one;
    var frac = u.remainder(one).toString().padLeft(scale, '0').substring(0, decimals.clamp(0, scale));
    frac = frac.replaceFirst(RegExp(r'0+$'), '');
    return ThousandsInputFormatter.format(frac.isEmpty ? '$ip' : '$ip,$frac');
  }

  // ------------------------------------------------------------------ Khoá

  static final Set<String> _busy = {};

  /// Đang có thao tác ghi trên hũ này.
  static bool isBusy(String jarId) => _busy.contains(jarId);

  static JarError _locked(String jarId, JarError Function() body) {
    if (!_busy.add(jarId)) return 'Đang xử lý thao tác trước đó';
    try {
      return body();
    } finally {
      _busy.remove(jarId);
    }
  }

  /// Chạy thao tác async (vd hỏi xác nhận rồi ghi) giữ khoá hũ từ TRƯỚC lần await đầu tiên.
  static Future<JarError> guard(String jarId, Future<JarError> Function() body) async {
    if (!_busy.add(jarId)) return 'Đang xử lý thao tác trước đó';
    try {
      return await body();
    } finally {
      _busy.remove(jarId);
    }
  }

  // ------------------------------------------------------------------ Lệnh ghi

  static JarError _checkAccount(LocalStore store, Jar jar, String? accountId) {
    final rec = store.get(E.accounts, accountId);
    if (rec == null) return 'Chọn tài khoản';
    final a = Account(rec);
    if (a.isArchived) return 'Tài khoản "${a.name}" đã lưu trữ';
    if (a.currencyCode != jar.currencyCode) return 'Tài khoản phải cùng tiền tệ với hũ (${jar.currencyCode})';
    return null;
  }

  static String _money(LocalStore store, BigInt u, String code) {
    final d = decimalsOf(store, code);
    final c = store.all(E.currencies).where((x) => x['code'] == code).map(Currency.new).firstOrNull;
    return Fmt.money(toDouble(u), symbol: c?.symbol ?? code, decimals: d, before: c?.symbolBefore ?? false);
  }

  /// Kiểm tra (không ghi) một lần nạp / rút mới với dữ liệu hiện tại của kho.
  static JarError checkMove(LocalStore store, {required String jarId, required bool deposit, required Object? amount, String? accountId, String? id}) {
    final rec = store.get(E.savingsJars, jarId);
    if (rec == null) return 'Hũ không còn tồn tại';
    final jar = Jar(rec);
    final decimals = decimalsOf(store, jar.currencyCode);
    final amtErr = checkAmount(amount, decimals: decimals, currency: jar.currencyCode);
    if (amtErr != null) return amtErr;
    final accErr = _checkAccount(store, jar, accountId);
    if (accErr != null) return accErr;
    if (deposit && jar.isClosed) return 'Hũ đang lưu trữ — bỏ lưu trữ để nạp thêm';
    if (!deposit) {
      final bal = balanceUnits(store, jarId, except: id);
      final u = units(amount)!;
      if (bal <= BigInt.zero) return bal < BigInt.zero ? 'Hũ đang âm ${_money(store, -bal, jar.currencyCode)} — chỉ có thể nạp thêm' : 'Hũ đã hết tiền';
      if (u > bal) return 'Vượt số dư ${_money(store, u - bal, jar.currencyCode)} — hũ chỉ còn ${_money(store, bal, jar.currencyCode)}';
    }
    return null;
  }

  /// Nạp ([deposit]) / rút khỏi hũ — bản ghi Id [id] (cố định theo lần mở form). Đọc lại kho, kiểm tra bất biến rồi mới ghi.
  /// Gọi lại cùng [id] với cùng nội dung → không ghi gì thêm (idempotent).
  static JarError move(
    LocalStore store, {
    required String id,
    required String jarId,
    required bool deposit,
    required Object? amount,
    required String? accountId,
    String? note,
    DateTime? at,
    int? epoch,
  }) {
    if (epoch != null && epoch != store.epoch) return 'Phiên đăng nhập đã thay đổi — thao tác bị huỷ';
    return _locked(jarId, () {
      final err = checkMove(store, jarId: jarId, deposit: deposit, amount: amount, accountId: accountId, id: id);
      if (err != null) return err;
      final u = units(amount)!;
      final signed = deposit ? u : -u;
      final old = store.get(E.jarTransactions, id);
      if (old != null) {
        if (old['jarId'] != jarId || old['operationId'] != null) return 'Thao tác không hợp lệ';
        if (units(old['amount']) == signed && old['accountId'] == accountId) return null; // bấm lưu lần 2 / gửi lại
      }
      final text = note?.trim();
      store.put(E.jarTransactions, {
        ...?old,
        'id': id,
        'jarId': jarId,
        'accountId': accountId,
        'amount': toDouble(signed),
        'note': text == null || text.isEmpty ? null : text,
        'occurredAt': old?['occurredAt'] ?? toIso8601WithOffset(at ?? DateTime.now()),
      });
      return null;
    });
  }

  /// Sửa một lần nạp / rút thường (không thuộc nghiệp vụ chi). [amount] là độ lớn (dương), giữ chiều nạp / rút cũ.
  static JarError edit(LocalStore store, String id, {required Object? amount, required String? accountId, String? note, int? epoch}) {
    if (epoch != null && epoch != store.epoch) return 'Phiên đăng nhập đã thay đổi — thao tác bị huỷ';
    final old = store.get(E.jarTransactions, id);
    if (old == null) return 'Bản ghi không còn tồn tại';
    final t = JarTxn(old);
    return _locked(t.jarId, () {
      if (t.operationId != null) return 'Thuộc nghiệp vụ chi mục tiêu — chỉ hoàn tác tại màn hũ';
      final rec = store.get(E.savingsJars, t.jarId);
      if (rec == null) return 'Hũ không còn tồn tại';
      final jar = Jar(rec);
      final amtErr = checkAmount(amount, decimals: decimalsOf(store, jar.currencyCode), currency: jar.currencyCode);
      if (amtErr != null) return amtErr;
      if (accountId != t.accountId) {
        final accErr = _checkAccount(store, jar, accountId);
        if (accErr != null) return accErr;
      }
      final oldU = units(old['amount']) ?? BigInt.zero;
      final newU = oldU >= BigInt.zero ? units(amount)! : -units(amount)!;
      final bal = balanceUnits(store, t.jarId, except: id);
      if (newU < oldU && bal + newU < BigInt.zero) {
        return 'Không sửa được: hũ sẽ âm ${_money(store, -(bal + newU), jar.currencyCode)} (tiền này đã được rút / chi)';
      }
      final text = note?.trim();
      store.put(E.jarTransactions, {...old, 'amount': toDouble(newU), 'accountId': accountId, 'note': text == null || text.isEmpty ? null : text});
      return null;
    });
  }

  /// Kiểm tra xoá một lần nạp / rút thường (không ghi).
  static JarError checkDelete(LocalStore store, String id) {
    final old = store.get(E.jarTransactions, id);
    if (old == null) return 'Bản ghi không còn tồn tại';
    final t = JarTxn(old);
    if (t.operationId != null) return 'Thuộc nghiệp vụ chi mục tiêu — chỉ hoàn tác tại màn hũ';
    final u = units(old['amount']) ?? BigInt.zero;
    if (u > BigInt.zero) {
      final after = balanceUnits(store, t.jarId) - u;
      final code = Jar(store.get(E.savingsJars, t.jarId) ?? const <String, dynamic>{}).currencyCode;
      if (after < BigInt.zero) return 'Không xoá được: hũ sẽ âm ${_money(store, -after, code)} (tiền này đã được rút / chi)';
    }
    return null;
  }

  /// Xoá (mềm) một lần nạp / rút thường — không cho làm hũ âm.
  static JarError delete(LocalStore store, String id, {int? epoch}) {
    if (epoch != null && epoch != store.epoch) return 'Phiên đăng nhập đã thay đổi — thao tác bị huỷ';
    final old = store.get(E.jarTransactions, id);
    if (old == null) return null; // đã xoá (bấm 2 lần)
    return _locked(old['jarId'] as String, () {
      final err = checkDelete(store, id);
      if (err != null) return err;
      store.remove(E.jarTransactions, id);
      return null;
    });
  }

  // ------------------------------------------------------------------ Đối soát (chỉ đọc)

  /// Toàn bộ sổ của hũ theo thời gian (gồm bản đã xoá), số dư chạy, trạng thái đồng bộ, dòng làm âm đầu tiên.
  static List<JarAuditEntry> audit(LocalStore store, String jarId) {
    final rows = store.all(E.jarTransactions, includeDeleted: true).where((r) => r['jarId'] == jarId).map(JarTxn.new).toList()
      ..sort((a, b) => a.occurredAt.compareTo(b.occurredAt));
    var running = BigInt.zero;
    var flagged = false;
    final out = <JarAuditEntry>[];
    for (final r in rows) {
      final deleted = r.m['deletedAt'] != null;
      final u = units(r.m['amount']) ?? BigInt.zero;
      if (!deleted) running += u;
      final first = !deleted && !flagged && running < BigInt.zero;
      if (first) flagged = true;
      out.add(
        JarAuditEntry(
          rec: r,
          units: u,
          running: running,
          deleted: deleted,
          pending: store.isDirty(E.jarTransactions, r.id),
          linked: r.operationId != null,
          firstNegative: first,
        ),
      );
    }
    return out;
  }

  /// Thao tác của hũ bị máy chủ từ chối (mới nhất trước) — giữ để người dùng xem, không tự gửi lại.
  static List<Map<String, dynamic>> rejections(LocalStore store, String jarId) {
    try {
      final list = jsonDecode(store.meta(LocalStore.jarRejectionsKey) ?? '[]') as List;
      return [
        for (final e in list)
          if (e is Map && e['jarId'] == jarId) Map<String, dynamic>.from(e),
      ];
    } catch (_) {
      return const [];
    }
  }

  /// Người dùng đã xem: bỏ các mục từ chối của hũ.
  static void dismissRejections(LocalStore store, String jarId) {
    try {
      final list = jsonDecode(store.meta(LocalStore.jarRejectionsKey) ?? '[]') as List;
      list.removeWhere((e) => e is Map && e['jarId'] == jarId);
      store.setMeta(LocalStore.jarRejectionsKey, list.isEmpty ? null : jsonEncode(list));
    } catch (_) {
      store.setMeta(LocalStore.jarRejectionsKey, null);
    }
    final legacy = store.meta('jarSyncError');
    if (legacy != null && legacy.contains(jarId)) store.setMeta('jarSyncError', null);
    store.notifyRemoteApplied();
  }

  @visibleForTesting
  static void resetLocks() => _busy.clear();
}
