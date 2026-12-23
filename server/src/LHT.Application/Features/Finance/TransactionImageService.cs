using LHT.Application.Abstractions;
using LHT.Application.Common;
using LHT.Application.Features.Files;
using LHT.Domain.Entities;
using LHT.Domain.Enums;
using Microsoft.EntityFrameworkCore;

namespace LHT.Application.Features.Finance;

/// <summary>
/// Ảnh đính kèm giao dịch đã đồng bộ, cho web cá nhân và quản trị (chủ dữ liệu do tầng gọi xác định).
/// Mỗi lần đọc kiểm tra lại: giao dịch thuộc chủ và còn hiệu lực, đính kèm loại giao dịch gắn đúng giao dịch, tệp còn tồn tại và cùng chủ.
/// Không nới quyền tải tệp toàn cục (FilesController giữ nguyên). Nội dung trả về được nhận diện theo chữ ký đầu file: chỉ ảnh raster
/// đã biết (JPEG / PNG / WEBP / GIF / HEIC) — không bao giờ trả HTML / SVG.
/// </summary>
public sealed class TransactionImageService(IAppDbContext db, IFileStorage storage, FinanceQueryService query)
{
    private async Task EnsureTransactionAsync(Guid owner, Guid transactionId, CancellationToken ct)
    {
        if (!await db.Set<Transaction>().AsNoTracking().AnyAsync(t => t.Id == transactionId && t.UserId == owner, ct))
            throw AppException.NotFound("Không tìm thấy giao dịch");
    }

    /// <summary>Danh sách ảnh của giao dịch (metadata). Available = tệp còn trên máy chủ.</summary>
    public async Task<List<TransactionImageDto>> ListAsync(Guid owner, Guid transactionId, CancellationToken ct)
    {
        await EnsureTransactionAsync(owner, transactionId, ct);
        var rows = await (from a in query.TransactionImages(owner)
                          join f in db.Set<StoredFile>().AsNoTracking() on a.FileId equals f.Id
                          where a.OwnerId == transactionId
                          orderby a.SortOrder, a.CreatedAt, a.Id
                          select new { a.Id, f.MimeType, f.Size, a.SortOrder, a.Caption, f.Path }).ToListAsync(ct);
        return rows.Select(r => new TransactionImageDto(r.Id, r.MimeType, r.Size, r.SortOrder, r.Caption, !string.IsNullOrEmpty(r.Path))).ToList();
    }

    /// <summary>Nội dung một ảnh. Sai chủ / sai giao dịch / đã xoá → 404 (không phân biệt để không lộ dữ liệu); tệp mất → 410.</summary>
    public async Task<(byte[] Bytes, string Mime)> OpenAsync(Guid owner, Guid transactionId, Guid attachmentId, CancellationToken ct)
    {
        await EnsureTransactionAsync(owner, transactionId, ct);
        var file = await (from a in query.TransactionImages(owner)
                          join f in db.Set<StoredFile>().AsNoTracking() on a.FileId equals f.Id
                          where a.Id == attachmentId && a.OwnerId == transactionId
                          select new { f.Path }).FirstOrDefaultAsync(ct)
                   ?? throw AppException.NotFound("Không tìm thấy ảnh của giao dịch này");
        await using var stream = await storage.OpenReadAsync(file.Path, ct)
                                 ?? throw new AppException("FILE_GONE", "Tệp ảnh không còn trên máy chủ", 410);
        using var ms = new MemoryStream();
        await stream.CopyToAsync(ms, ct);
        if (ms.Length > FileService.LegacyReadMaxBytes) throw new AppException("FILE_TOO_LARGE", "Ảnh vượt quá dung lượng cho phép", 422);
        var bytes = ms.ToArray();
        var mime = FileService.SniffImage(bytes) ?? throw new AppException("FILE_INVALID", "Tệp ảnh bị hỏng hoặc không đúng định dạng", 422);
        return (bytes, mime);
    }
}
