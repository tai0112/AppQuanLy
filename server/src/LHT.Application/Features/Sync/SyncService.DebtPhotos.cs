using System.Text.Json;
using LHT.Application.Features.Files;
using LHT.Domain.Entities;
using LHT.Domain.Enums;
using Microsoft.EntityFrameworkCore;

namespace LHT.Application.Features.Sync;

/// <summary>
/// Ảnh chứng từ công nợ: Attachment với OwnerType = Debt (7, OwnerId = Debt.Id) hoặc DebtPayment (8, OwnerId = DebtPayment.Id).
/// - Cần quyền Công nợ cho mọi thao tác (thêm / sửa / xoá / kéo), kể cả khi lượt đẩy chỉ có ảnh.
/// - Tạo liên kết chỉ khi file thuộc chính người dùng, đúng là ảnh (kiểm chữ ký đầu file), và bản ghi cha (cùng chủ) còn hiệu lực;
///   ảnh thanh toán còn cần khoản nợ cha còn hiệu lực. Liên kết đã lưu không đổi chủ / file (kiểm theo bản đã lưu, không theo payload).
/// - Gỡ ảnh = xoá mềm liên kết. Xoá thanh toán / khoản nợ (kể cả từ app cũ) xoá mềm ảnh tương ứng tại server.
/// - Chỉ dọn file vật lý sau commit, khi không còn liên kết nào và file thuộc chính người dùng (xem CleanOrphanFilesAsync).
/// </summary>
public partial class SyncService
{
    /// <summary>Mã nội bộ: chấp nhận nhưng không ghi gì (xoá liên kết chưa từng lên server).</summary>
    private const string NoopReason = "\u0000noop";

    /// <summary>Lượt kéo của người không có quyền Công nợ: bỏ ảnh loại 7 / 8.</summary>
    private bool _hideDebtPhotos;

    public static bool IsDebtPhoto(AttachmentOwnerType t) => t is AttachmentOwnerType.Debt or AttachmentOwnerType.DebtPayment;

    private static bool IsDebtPhotoPayload(SyncChange c) =>
        c.Entity == "attachments" && c.Data.TryGetProperty("ownerType", out var t) && t.ValueKind == JsonValueKind.Number
        && t.TryGetInt32(out var v) && v is (int)AttachmentOwnerType.Debt or (int)AttachmentOwnerType.DebtPayment;

    private static bool IsDeletePayload(SyncChange c) => c.Data.TryGetProperty("deletedAt", out var d) && d.ValueKind != JsonValueKind.Null;

    /// <summary>Liên kết ảnh trong lượt đẩy thuộc công nợ: theo payload HOẶC theo bản đã lưu (payload cố đổi loại vẫn bị kiểm quyền).</summary>
    private async Task<HashSet<Guid>> StoredDebtPhotoIdsAsync(IEnumerable<(SyncChange Change, Guid Id)> items, CancellationToken ct)
    {
        var ids = items.Where(v => v.Change.Entity == "attachments").Select(v => v.Id).Distinct().ToList();
        if (ids.Count == 0) return [];
        var found = new HashSet<Guid>();
        foreach (var chunk in ids.Chunk(500))
            found.UnionWith(await db.Set<Attachment>().IgnoreQueryFilters().AsNoTracking()
                .Where(a => chunk.Contains(a.Id) && (a.OwnerType == AttachmentOwnerType.Debt || a.OwnerType == AttachmentOwnerType.DebtPayment))
                .Select(a => a.Id).ToListAsync(ct));
        return found;
    }

    private async Task<DebtPayment?> FindPaymentAsync(Guid id, CancellationToken ct)
        => db.Set<DebtPayment>().Local.FirstOrDefault(p => p.Id == id)
           ?? await db.Set<DebtPayment>().IgnoreQueryFilters().FirstOrDefaultAsync(p => p.Id == id, ct);

    /// <summary>
    /// Kiểm tra liên kết ảnh công nợ. null = hợp lệ; <see cref="NoopReason"/> = xoá liên kết server chưa từng có (bỏ qua, coi như xong).
    /// Mã lỗi: forbidden, parent_missing, debt_deleted, payment_deleted, file_missing, file_invalid.
    /// </summary>
    private async Task<string?> ValidateDebtPhotoAsync(Guid me, Attachment a, Attachment? existing, CancellationToken ct)
    {
        if (existing is not null)
        {
            if (existing.UserId != me) return "forbidden";
            // Không đổi chủ / file của liên kết đã lưu (gỡ rồi thêm liên kết mới thay vì sửa).
            if (existing.OwnerType != a.OwnerType || existing.OwnerId != a.OwnerId || existing.FileId != a.FileId) return "forbidden";
            if (a.DeletedAt is not null) return null;
            if (existing.DeletedAt is not null) return "forbidden"; // không hồi sinh liên kết đã gỡ (máy khác đã gỡ / xoá cha)
        }
        else if (a.DeletedAt is not null) return NoopReason;

        if (!IsDebtPhoto(a.OwnerType)) return "forbidden";

        if (a.OwnerType == AttachmentOwnerType.Debt)
        {
            var debt = await FindDebtAsync(a.OwnerId, ct);
            if (debt is null) return "parent_missing";
            if (debt.UserId != me) return "forbidden";
            if (debt.DeletedAt is not null) return "debt_deleted";
        }
        else
        {
            var pay = await FindPaymentAsync(a.OwnerId, ct);
            if (pay is null) return "parent_missing";
            if (pay.UserId != me) return "forbidden";
            if (pay.DeletedAt is not null) return "payment_deleted";
            var debt = await FindDebtAsync(pay.DebtId, ct);
            if (debt is null || debt.UserId != me) return "forbidden";
            if (debt.DeletedAt is not null) return "debt_deleted";
        }

        if (existing is not null) return null; // sửa thứ tự / chú thích: file đã kiểm lúc tạo

        var file = await db.Set<StoredFile>().IgnoreQueryFilters().AsNoTracking().FirstOrDefaultAsync(f => f.Id == a.FileId, ct);
        if (file is null || file.DeletedAt is not null) return "file_missing";
        if (file.UserId != me) return "forbidden";
        if (file.Size <= 0 || file.Size > FileService.LegacyReadMaxBytes || !file.MimeType.StartsWith("image/", StringComparison.OrdinalIgnoreCase)) return "file_invalid";
        // Cùng kiểm tra nội dung như ảnh giao dịch: chỉ ảnh raster đã biết theo chữ ký đầu file (không tin Content-Type lúc upload).
        await using var stream = await storage.OpenReadAsync(file.Path, ct);
        if (stream is null) return "file_missing";
        var head = new byte[16];
        var read = 0;
        while (read < head.Length)
        {
            var n = await stream.ReadAsync(head.AsMemory(read), ct);
            if (n == 0) break;
            read += n;
        }
        return FileService.SniffImage(head.AsSpan(0, read)) is null ? "file_invalid" : null;
    }

    /// <summary>
    /// Sau khi xoá mềm thanh toán / khoản nợ được chấp nhận: xoá mềm ảnh của chính nó (khoản nợ: cả ảnh của mọi thanh toán con).
    /// Chạy cả khi client cũ gửi lệnh xoá (không biết ảnh). Chỉ đụng liên kết công nợ của chính người dùng, không đụng loại khác cùng GUID.
    /// </summary>
    private async Task CascadeDebtPhotosAsync(Guid me, SyncChange change, Guid id, HashSet<Guid> candidateFileIds, CancellationToken ct)
    {
        if (change.Entity is not ("debts" or "debtPayments") || !IsDeletePayload(change)) return;
        List<Attachment> links;
        if (change.Entity == "debtPayments")
        {
            links = await db.Set<Attachment>().Where(a => a.UserId == me && a.OwnerType == AttachmentOwnerType.DebtPayment && a.OwnerId == id).ToListAsync(ct);
        }
        else
        {
            var payIds = db.Set<DebtPayment>().IgnoreQueryFilters().Where(p => p.DebtId == id && p.UserId == me).Select(p => p.Id);
            links = await db.Set<Attachment>().Where(a => a.UserId == me &&
                ((a.OwnerType == AttachmentOwnerType.Debt && a.OwnerId == id) || (a.OwnerType == AttachmentOwnerType.DebtPayment && payIds.Contains(a.OwnerId))))
                .ToListAsync(ct);
        }
        var now = clock.GetUtcNow();
        foreach (var a in links)
        {
            if (a.DeletedAt is not null) continue;
            a.DeletedAt = now;
            candidateFileIds.Add(a.FileId);
        }
    }
}
