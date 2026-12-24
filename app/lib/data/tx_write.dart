import '../core/format.dart';
import 'local_store.dart';
import 'logic.dart';
import 'models.dart';

/// Dữ liệu một giao dịch thu / chi / chuyển trước khi ghi — MỘT chỗ kiểm tra và dựng bản ghi cho mọi màn nhập
/// (form giao dịch, Nhập nhanh; sau này là giọng nói và biên lai).
class TxnInput {
  const TxnInput({
    required this.type,
    required this.amount,
    required this.account,
    this.toAccount,
    this.toAmountText = '',
    this.category,
    required this.at,
    this.note = '',
    this.location,
    this.latitude,
    this.longitude,
    this.eventId,
  });
  final int type;
  final double amount;
  final Account? account;
  final Account? toAccount;

  /// Số tiền nhận nhập tay khi chuyển khác tiền tệ (trống = quy đổi theo tỷ giá).
  final String toAmountText;
  final Category? category;
  final DateTime at;
  final String note;
  final String? location;
  final double? latitude;
  final double? longitude;
  final String? eventId;

  bool get isTransfer => type == TxType.transfer;
}

/// Kiểm tra trước khi ghi. [TransferToAmount.error] ≠ null → chưa ghi được, kèm lý do để hiện cho người dùng.
TransferToAmount checkTxn(Finance f, TxnInput i) {
  if (!i.amount.isFinite || i.amount <= 0) return const TransferToAmount.error('Nhập số tiền');
  if (i.account == null) return const TransferToAmount.error('Chọn tài khoản');
  if (!i.isTransfer) return i.category == null ? const TransferToAmount.error('Chọn danh mục') : const TransferToAmount.none();
  if (i.toAccount == null || i.toAccount!.id == i.account!.id) return const TransferToAmount.error('Chọn tài khoản nhận khác tài khoản nguồn');
  // NV01: chuyển khác tiền tệ phải có số tiền nhận hợp lệ (nhập tay hoặc tỷ giá tới ngày giao dịch).
  return f.transferToAmount(amount: i.amount, from: i.account!.currencyCode, to: i.toAccount!.currencyCode, manualText: i.toAmountText, at: i.at);
}

/// Bản ghi giao dịch (chưa có id). [toAmount] lấy từ kết quả [checkTxn].
Map<String, dynamic> txnRecord(TxnInput i, {double? toAmount}) {
  final note = i.note.trim(), location = (i.location ?? '').trim();
  return {
    'type': i.type,
    'amount': i.amount,
    'currencyCode': i.account!.currencyCode,
    'accountId': i.account!.id,
    'accountName': i.account!.name,
    'toAccountId': i.isTransfer ? i.toAccount!.id : null,
    'toAccountName': i.isTransfer ? i.toAccount!.name : null,
    'toAmount': toAmount,
    'categoryId': i.isTransfer ? null : i.category!.id,
    'categoryName': i.isTransfer ? null : i.category!.name,
    'occurredAt': toIso8601WithOffset(i.at),
    'note': note.isEmpty ? null : note,
    'location': location.isEmpty ? null : location,
    'latitude': location.isEmpty ? null : i.latitude,
    'longitude': location.isEmpty ? null : i.longitude,
    'eventId': i.eventId,
  };
}

/// Ghi giao dịch xuống kho trên máy, CHƯA báo cho các màn khác (gọi [LocalStore.commit] sau). Ghi lại cùng [id] chỉ cập nhật
/// đúng bản ghi đó. Lỗi giữa chừng → trả bản ghi về như trước rồi ném lỗi; [onRollbackError] nhận lỗi của bước hoàn tác.
Map<String, dynamic> writeTxn(LocalStore store, String id, Map<String, dynamic> data, {void Function(Object, StackTrace)? onRollbackError}) {
  final before = store.getAny(E.transactions, id);
  final dirty = store.isDirty(E.transactions, id);
  try {
    return store.put(E.transactions, {...data, 'id': id}, notify: false);
  } catch (_) {
    try {
      store.restoreLocal(E.transactions, id, before, dirty: dirty);
    } catch (e, st) {
      onRollbackError?.call(e, st);
    }
    rethrow;
  }
}

/// Như [writeTxn] nhưng trả kèm kết quả ghi đĩa THẬT ([LocalStore.written]: Future của put bản ghi và cờ chờ đồng bộ), không suy ra
/// từ bộ nhớ đệm hay flush. Ghi đĩa lỗi → trả bản ghi trong bộ nhớ về như trước (nếu chưa ai sửa tiếp, cùng phiên dữ liệu) để số dư
/// không tính khoản chưa lưu được; thử lại cùng [id] chỉ ghi đúng bản ghi đó.
({Map<String, dynamic> rec, Future<bool> written}) writeTxnTracked(LocalStore store, String id, Map<String, dynamic> data) {
  final before = store.getAny(E.transactions, id);
  final dirty = store.isDirty(E.transactions, id);
  final rec = writeTxn(store, id, data);
  final seq = store.editSeq(E.transactions, id), epoch = store.epoch;
  final written = store.written(E.transactions, id).then((ok) {
    if (!ok && store.epoch == epoch && store.editSeq(E.transactions, id) == seq) store.restoreLocal(E.transactions, id, before, dirty: dirty);
    return ok;
  });
  return (rec: rec, written: written);
}
