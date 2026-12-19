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

/// Trạng thái hiển thị của một ảnh chứng từ.
enum DebtPhotoState { synced, pending, uploading, error }

/// Ảnh chứng từ công nợ: ảnh gốc của khoản nợ (loại [AttachmentOwner.debt], chủ = Debt.id) và ảnh riêng từng lần thu / trả
/// (loại [AttachmentOwner.debtPayment], chủ = DebtPayment.id — KHÔNG dùng debtId). Chỉ ghi liên kết ảnh, không đụng bản ghi tiền:
/// thêm / gỡ / thử lại ảnh không bao giờ gửi lại thanh toán.
class DebtPhotos {
  DebtPhotos._();

  /// Liên kết ảnh còn hiệu lực của một chủ (quét trực tiếp kho — dùng khi ghi; màn hình dùng chỉ mục [Finance.photosFor]).
  static List<Attachment> linksOf(LocalStore store, int ownerType, String ownerId) =>
      store.all(E.attachments).where((a) => a['ownerId'] == ownerId && AttachmentOwner.of(a) == ownerType).map(Attachment.new).toList()
        ..sort((a, b) => a.sortOrder != b.sortOrder ? a.sortOrder.compareTo(b.sortOrder) : a.id.compareTo(b.id));

  /// Đặt bộ ảnh của chủ theo đúng thứ tự [fileIds]: giữ nguyên ID liên kết cũ (chỉ ghi khi đổi thứ tự), gỡ (xoá mềm) ảnh bị bỏ,
  /// thêm liên kết mới cho ảnh mới. Trả về số liên kết đã thay đổi.
  static int setPhotos(LocalStore store, int ownerType, String ownerId, List<String> fileIds) {
    final existing = linksOf(store, ownerType, ownerId);
    final keep = fileIds.toSet();
    var changed = 0;
    for (final a in existing.where((a) => !keep.contains(a.fileId))) {
      store.remove(E.attachments, a.id, notify: false);
      store.cancelPendingUpload(a.fileId);
      changed++;
    }
    final byFile = {for (final a in existing) a.fileId: a};
    for (final (i, fid) in fileIds.indexed) {
      final old = byFile[fid];
      if (old == null) {
        store.put(E.attachments, {'ownerType': ownerType, 'ownerId': ownerId, 'fileId': fid, 'sortOrder': i}, notify: false);
        changed++;
      } else if (old.sortOrder != i) {
        store.put(E.attachments, {...old.m, 'sortOrder': i}, notify: false);
        changed++;
      }
    }
    if (changed > 0) store.commit();
    return changed;
  }

  /// Thêm ảnh vào cuối bộ ảnh hiện có (bổ sung chứng từ cho bản ghi cũ / đã tất toán).
  static void add(LocalStore store, int ownerType, String ownerId, List<String> fileIds) {
    if (fileIds.isEmpty) return;
    final cur = linksOf(store, ownerType, ownerId).map((a) => a.fileId).toList();
    setPhotos(store, ownerType, ownerId, [...cur, ...fileIds.where((f) => !cur.contains(f))]);
  }

  /// Gỡ một ảnh: chỉ xoá mềm liên kết (không đổi tiền / ngày của bản ghi), huỷ tải lên nếu ảnh chưa kịp lên máy chủ.
  static void remove(LocalStore store, Attachment link) {
    store.remove(E.attachments, link.id);
    store.cancelPendingUpload(link.fileId);
  }

  /// Thử lại MỘT ảnh: bỏ lỗi tải lên và đánh dấu liên kết chờ đồng bộ lại. Không đụng bản ghi thanh toán / khoản nợ.
  static void retry(LocalStore store, Attachment link) {
    store.clearUploadError(link.fileId);
    final cur = store.get(E.attachments, link.id);
    if (cur != null && (cur['_syncError'] != null || store.isDirty(E.attachments, link.id))) {
      store.put(E.attachments, {...cur}..remove('_syncError'));
    } else {
      store.commit();
    }
  }

  static DebtPhotoState stateOf(LocalStore store, Attachment link, {String? uploadingFileId}) {
    if (link.syncError != null || store.uploadError(link.fileId) != null) return DebtPhotoState.error;
    if (uploadingFileId == link.fileId) return DebtPhotoState.uploading;
    if (store.isPendingUpload(link.fileId) || store.isDirty(E.attachments, link.id)) return DebtPhotoState.pending;
    return DebtPhotoState.synced;
  }

  static String describeError(LocalStore store, Attachment link) {
    final up = store.uploadError(link.fileId);
    if (up != null) return 'Tải ảnh lên lỗi: $up';
    return switch (link.syncError) {
      'parent_missing' => 'Chờ bản ghi gốc được máy chủ nhận rồi mới gắn ảnh.',
      'debt_deleted' => 'Khoản nợ đã bị xoá trên thiết bị khác.',
      'payment_deleted' => 'Lần thanh toán đã bị xoá trên thiết bị khác.',
      'file_missing' => 'Máy chủ chưa có ảnh này — thử lại để tải lên lại.',
      'file_invalid' => 'Ảnh quá lớn hoặc không đúng định dạng ảnh.',
      final r? => 'Không gắn được ảnh ($r).',
      null => 'Ảnh chưa đồng bộ.',
    };
  }
}
