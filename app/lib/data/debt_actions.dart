import '../core/format.dart';
import 'local_store.dart';
import 'logic.dart';
import 'models.dart';

/// Các thao tác nghiệp vụ & kiểm tra tính hợp lệ cho module Công nợ (tách riêng khỏi UI để kiểm thử trực tiếp).
class DebtActions {
  DebtActions._();

  static String? validateDebt(
    Finance f, {
    String? existingId,
    required int kind,
    required String person,
    required double amount,
    required String currencyCode,
    String? accountId,
    required DateTime occurredAt,
    DateTime? dueDate,
  }) {
    if (kind != DebtKind.lend && kind != DebtKind.borrow) return 'Loại công nợ không hợp lệ';
    final name = person.trim();
    if (name.isEmpty) return 'Nhập tên người vay / cho vay';
    if (name.length > 200) return 'Tên người liên quan tối đa 200 ký tự';
    if (!amount.isFinite || amount <= 0) return 'Số tiền phải lớn hơn 0';
    if (amount > Finance.maxDebtAmount) return 'Số tiền vượt quá giới hạn cho phép';
    if (Finance.toDebtUnits(amount) <= 0) return 'Số tiền phải lớn hơn 0';

    final cur = currencyCode.trim().toUpperCase();
    if (cur.isEmpty) return 'Chọn loại tiền tệ';

    if (dueDate != null && dateOnly(dueDate).isBefore(dateOnly(occurredAt))) {
      return 'Ngày hẹn trả không được trước ngày phát sinh';
    }

    if (accountId != null) {
      final acc = f.account(accountId);
      if (acc == null) return 'Không tìm thấy tài khoản liên kết';
      if (acc.currencyCode.toUpperCase() != cur) {
        return 'Tài khoản liên kết phải cùng loại tiền ($cur)';
      }
    }

    if (existingId != null) {
      final old = f.debt(existingId);
      if (old != null) {
        final paidUnits = f.debtPaidUnits(old.id);
        if (paidUnits > 0) {
          if (old.kind != kind || old.currencyCode.toUpperCase() != cur || old.accountId != accountId) {
            return 'Khoản nợ đã có lịch sử thanh toán — không thể đổi hướng nợ, tiền tệ hoặc tài khoản gốc';
          }
          if (Finance.toDebtUnits(amount) < paidUnits) {
            return 'Số tiền gốc không được nhỏ hơn số tiền đã thanh toán (${f.money(Finance.fromDebtUnits(paidUnits), cur)})';
          }
        }
      }
    }
    return null;
  }

  static String? validatePayment(
    Finance f, {
    required Debt debt,
    String? existingPaymentId,
    required double amount,
    String? accountId,
    required DateTime occurredAt,
  }) {
    if (!amount.isFinite || amount <= 0) return 'Số tiền thanh toán phải lớn hơn 0';
    if (amount > Finance.maxDebtAmount) return 'Số tiền vượt quá giới hạn cho phép';
    final amtUnits = Finance.toDebtUnits(amount);
    if (amtUnits <= 0) return 'Số tiền thanh toán phải lớn hơn 0';

    if (dateOnly(occurredAt).isBefore(dateOnly(debt.occurredAt))) {
      return 'Ngày thanh toán không được trước ngày phát sinh khoản nợ';
    }

    if (accountId != null) {
      final acc = f.account(accountId);
      if (acc == null) return 'Không tìm thấy tài khoản liên kết';
      if (acc.currencyCode.toUpperCase() != debt.currencyCode.toUpperCase()) {
        return 'Tài khoản nhận/trả phải cùng loại tiền (${debt.currencyCode})';
      }
    }

    final otherPaidUnits = f
        .debtPaymentsOf(debt.id)
        .where((p) => p.id != existingPaymentId)
        .fold<int>(0, (s, p) => s + Finance.toDebtUnits(p.amount));
    final principalUnits = Finance.toDebtUnits(debt.amount);
    if (otherPaidUnits + amtUnits > principalUnits) {
      final maxRemain = Finance.fromDebtUnits((principalUnits - otherPaidUnits).clamp(0, principalUnits));
      return 'Số tiền vượt quá dư nợ còn lại (${f.money(maxRemain, debt.currencyCode)})';
    }
    return null;
  }

  /// Tạo hoặc cập nhật khoản công nợ. Trả về bản ghi đã lưu.
  static Map<String, dynamic> saveDebt(
    LocalStore store, {
    String? id,
    required int kind,
    required String person,
    required double amount,
    required String currencyCode,
    String? accountId,
    required DateTime occurredAt,
    DateTime? dueDate,
    String? note,
  }) {
    final normalizedAmt = Finance.fromDebtUnits(Finance.toDebtUnits(amount));
    return store.put(E.debts, {
      if (id != null) 'id': id,
      'kind': kind,
      'person': person.trim(),
      'amount': normalizedAmt,
      'currencyCode': currencyCode.trim().toUpperCase(),
      'accountId': accountId,
      'occurredAt': toIso8601WithOffset(occurredAt),
      'dueDate': dueDate == null ? null : '${dueDate.year.toString().padLeft(4, '0')}-${dueDate.month.toString().padLeft(2, '0')}-${dueDate.day.toString().padLeft(2, '0')}',
      'note': note?.trim().isEmpty == true ? null : note?.trim(),
    });
  }

  /// Ghi nhận hoặc sửa một lần thu/trả nợ.
  static Map<String, dynamic> savePayment(
    LocalStore store, {
    String? id,
    required String debtId,
    required double amount,
    String? accountId,
    required DateTime occurredAt,
    String? note,
  }) {
    final normalizedAmt = Finance.fromDebtUnits(Finance.toDebtUnits(amount));
    return store.put(E.debtPayments, {
      if (id != null) 'id': id,
      'debtId': debtId,
      'amount': normalizedAmt,
      'accountId': accountId,
      'occurredAt': toIso8601WithOffset(occurredAt),
      'note': note?.trim().isEmpty == true ? null : note?.trim(),
    });
  }

  /// Xoá mềm khoản nợ cùng toàn bộ thanh toán con (1 lần commit duy nhất, không để payment mồ côi).
  static void deleteDebt(LocalStore store, String debtId) {
    final raw = store.get(E.debts, debtId);
    if (raw != null && raw['_syncError'] != null) {
      store.discardLocal(E.debts, debtId);
      return;
    }
    for (final p in store.all(E.debtPayments)) {
      if (p['debtId'] == debtId) {
        if (p['_syncError'] != null) {
          store.discardLocal(E.debtPayments, p['id'] as String);
        } else {
          store.remove(E.debtPayments, p['id'] as String, notify: false);
        }
      }
    }
    store.remove(E.debts, debtId, notify: false);
    store.commit();
  }

  /// Xoá mềm (hoặc bỏ cục bộ nếu bị server từ chối) một lần thanh toán.
  static void deletePayment(LocalStore store, String paymentId) {
    final raw = store.get(E.debtPayments, paymentId);
    if (raw != null && raw['_syncError'] != null) {
      store.discardLocal(E.debtPayments, paymentId);
      return;
    }
    store.remove(E.debtPayments, paymentId);
  }

  static String describeSyncError(String code) => switch (code) {
    'overpayment' => 'Bị từ chối: tổng thanh toán vượt quá số tiền gốc (có thể thiết bị khác đã thanh toán trước).',
    'locked_has_payments' => 'Bị từ chối: khoản nợ đã có thanh toán, không thể đổi hướng nợ, tiền tệ hoặc tài khoản gốc.',
    'amount_below_paid' => 'Bị từ chối: số tiền gốc mới nhỏ hơn số tiền đã thanh toán.',
    'currency_mismatch' => 'Bị từ chối: tài khoản không cùng loại tiền tệ với khoản nợ.',
    'debt_deleted' => 'Bị từ chối: khoản công nợ gốc đã bị xoá.',
    'invalid_date' => 'Bị từ chối: ngày thanh toán trước ngày phát sinh khoản nợ.',
    'invalid_due_date' => 'Bị từ chối: ngày hẹn trả trước ngày phát sinh.',
    _ => 'Không thể đồng bộ bản ghi này ($code).',
  };
}
