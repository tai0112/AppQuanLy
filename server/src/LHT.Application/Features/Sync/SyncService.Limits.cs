using System.Text.Json;
using LHT.Application.Common;
using LHT.Domain.Entities;

namespace LHT.Application.Features.Sync;

/// <summary>
/// P1 — trần nội dung / tiền cho bản ghi đồng bộ. Lý do từ chối RIÊNG bản ghi (app đánh dấu bản ghi đó, các bản ghi khác vẫn lưu):
///  • "too_large" — JSON một bản ghi vượt SyncLimits:MaxRecordBytes;
///  • "too_long" — ghi chú giao dịch > ContentLimits:TransactionNoteMaxChars, ghi chú (mô tả) lịch trình > EventDescriptionMaxChars;
///  • "invalid_amount" — số tiền giao dịch ≤ 0, vượt trần 999.999.999.999.999 hoặc số tiền nhận (chuyển khoản) sai dấu.
/// Chỉ kiểm tra khi tạo mới hoặc khi chính trường đó ĐỔI (dữ liệu cũ vượt trần vẫn sửa được trường khác / xoá được). Lệnh xoá không bị kiểm tra.
/// Độ chính xác: làm tròn 4 chữ số thập phân (decimal(19,4) — trước đây SQL Server tự làm tròn), không từ chối số lẻ do double của app.
/// Quy tắc chuyển khoản / chi từ hũ / hoàn tác giữ nguyên (ResolveTransactionReferencesAsync, PrepareTransactionLinkAsync, nhóm nghiệp vụ).
/// </summary>
public partial class SyncService
{
    private ContentLimitOptions ContentLimits => ContentRules.Current(contentLimits);
    private SyncLimitOptions SyncLimits => syncLimits?.CurrentValue ?? DefaultSyncLimits;
    private static readonly SyncLimitOptions DefaultSyncLimits = new();

    private static bool IsDelete(JsonElement data) => data.TryGetProperty("deletedAt", out var d) && d.ValueKind != JsonValueKind.Null;

    private static decimal Round4(decimal v) => decimal.Round(v, 4, MidpointRounding.AwayFromZero);

    internal string? CheckTransactionLimits(Transaction t, Transaction? existing, JsonElement data)
    {
        if (IsDelete(data)) return null;
        if (existing is null || !string.Equals(existing.Note, t.Note, StringComparison.Ordinal))
            if (t.Note is { } note && note.Length > ContentLimits.TransactionNoteMaxChars && ContentRules.Graphemes(note) > ContentLimits.TransactionNoteMaxChars)
                return "too_long";
        t.Amount = Round4(t.Amount);
        if (t.ToAmount is { } ta) t.ToAmount = Round4(ta);
        var amountChanged = existing is null || existing.Amount != t.Amount || existing.ToAmount != t.ToAmount || existing.DeletedAt is not null;
        if (!amountChanged) return null;
        if (t.Amount <= 0 || t.Amount > MaxMoney) return "invalid_amount";
        if (t.ToAmount is { } to && (to <= 0 || to > MaxMoney)) return "invalid_amount";
        return null;
    }

    internal string? CheckEventLimits(Event e, Event? existing, JsonElement data)
    {
        if (IsDelete(data)) return null;
        if (existing is not null && string.Equals(existing.Note, e.Note, StringComparison.Ordinal)) return null;
        var max = ContentLimits.EventDescriptionMaxChars;
        return e.Note is { } note && note.Length > max && ContentRules.Graphemes(note) > max ? "too_long" : null;
    }
}
