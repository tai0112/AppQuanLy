using LHT.Application.Abstractions;
using LHT.Domain.Entities;
using LHT.Infrastructure.Persistence;

namespace LHT.Tests;

/// <summary>
/// Tệp có sẵn từ các bản trước (ghi thẳng kho + dòng tệp, KHÔNG qua kiểm tra upload mới) — để test luồng đọc / đồng bộ / quyền
/// với cả dữ liệu cũ hỏng hoặc lớn hơn trần ghi mới. Upload mới luôn đi qua ImageUploadService (xem UploadSecurityTests).
/// </summary>
internal static class LegacyFiles
{
    public static async Task<Guid> SeedAsync(AppDbContext db, IFileStorage storage, Guid owner, byte[] bytes, string mime = "image/jpeg", Guid? id = null, string? name = "a.jpg")
    {
        var fid = id ?? Guid.CreateVersion7();
        var ext = mime switch { "image/png" => ".png", "image/gif" => ".gif", "image/webp" => ".webp", "image/heic" => ".heic", _ => ".jpg" };
        var path = await storage.SaveAsync(owner, fid, ext, new MemoryStream(bytes));
        db.Set<StoredFile>().Add(new StoredFile { Id = fid, UserId = owner, Path = path, OriginalName = name, MimeType = mime, Size = bytes.Length });
        await db.SaveChangesAsync();
        return fid;
    }
}
