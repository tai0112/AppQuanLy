using LHT.Application.Abstractions;
using LHT.Application.Common;
using LHT.Domain.Entities;
using Microsoft.EntityFrameworkCore;
using Microsoft.Extensions.Logging;
using Microsoft.Extensions.Options;

namespace LHT.Application.Features.Files.Uploads;

/// <summary>
/// Luồng ghi ảnh mới (đường ghi DUY NHẤT vào bảng tệp):
///  1. Id đã có → kiểm tra chủ → trả kết quả cũ (kể cả khi hết hạn mức); không bao giờ ghi đè nội dung tệp cũ. Tệp của người khác → 403.
///  2. MIME khai báo phải thuộc danh sách hỗ trợ (415), Content-Length (nếu có) ≤ trần (413), còn chỗ trống ở đĩa (503).
///  3. Chép vào vùng tạm có trần byte thực đọc (413).
///  4. Giữ chỗ hạn mức nguyên tử (422 hết dung lượng / 429 hết hạn mức ngày / 429 cùng Id đang tải).
///  5. Giải mã có giới hạn (ngân sách chung tiến trình, trần kích thước / khung / thời gian): định dạng thật = chữ ký = bộ giải mã.
///  6. Chép vào kho với tên do server sinh, quyết toán byte thực + thêm dòng tệp trong một transaction, rồi mới trả kết quả.
///  Lỗi / huỷ ở bất kỳ bước nào sau 4 → hoàn giữ chỗ, xoá tệp đã chép; tệp tạm luôn bị xoá.
/// Lưu NGUYÊN BẢN đã xác thực (không giải mã lại / nén lại): giữ HEIC, ảnh động GIF / WebP và tính năng tải ảnh gốc về máy.
/// </summary>
public sealed class ImageUploadService(
    IAppDbContext db, IFileStorage storage, StorageQuotaService quota, ImageValidator validator, UploadTempArea temp,
    IOptionsMonitor<UploadOptions> options, TimeProvider clock, ILogger<ImageUploadService> log)
{
    /// <summary>Id đã có: trả kết quả cũ nếu đúng chủ, 403 nếu của người khác, null nếu chưa có.</summary>
    public async Task<FileDto?> FindExistingAsync(Guid me, Guid id, CancellationToken ct)
    {
        var existing = await db.Set<StoredFile>().IgnoreQueryFilters().AsNoTracking().FirstOrDefaultAsync(f => f.Id == id, ct);
        if (existing is null) return null;
        if (existing.UserId != me) throw AppException.Forbidden();
        return FileService.ToDto(existing);
    }

    /// <summary>Kiểm tra trước khi đọc nội dung tệp: MIME khai báo, Content-Length, chỗ trống. Trả MIME đã chuẩn hoá.</summary>
    public string Precheck(string? declaredContentType, long? declaredLength)
    {
        EnsureNotPaused();
        var mime = ValidateDeclared(declaredContentType);
        var max = options.CurrentValue.MaxImageBytes;
        if (declaredLength > max)
            throw new LimitException(ErrorCodes.FileTooLarge, $"Ảnh tối đa {max / UploadOptions.MiB} MB", 413, "file", max, "bytes");
        temp.EnsureWritable(storage.LocalRoot); // kho không phải ổ đĩa (LocalRoot null) → chỉ đo vùng tạm
        return mime;
    }

    /// <summary>P1: quản trị đang tạm dừng nhận ảnh mới → 503 UPLOADS_PAUSED + Retry-After (gửi lại Id đã có vẫn được trả kết quả cũ trước bước này).</summary>
    public void EnsureNotPaused()
    {
        if (options.CurrentValue.PausedUntil is not { } until) return;
        var now = clock.GetUtcNow();
        if (until <= now) return;
        var wait = (int)Math.Min(int.MaxValue, Math.Ceiling((until - now).TotalSeconds));
        throw new LimitException(ErrorCodes.UploadsPaused, "Máy chủ đang tạm dừng nhận ảnh mới, vui lòng thử lại sau", 503, "file", retryAfterSeconds: Math.Max(1, wait));
    }

    private static string ValidateDeclared(string? contentType)
        => ImageValidator.NormalizeDeclared(contentType)
           ?? throw new LimitException(ErrorCodes.UnsupportedMediaType, "Chỉ hỗ trợ ảnh JPG, PNG, WEBP, GIF, HEIC", 415, "file");

    /// <summary>Chép luồng nội dung vào vùng tạm (trần = MaxImageBytes).</summary>
    public Task<TempUpload> StageAsync(Stream content, CancellationToken ct) => temp.StageAsync(content, options.CurrentValue.MaxImageBytes, ct);

    /// <summary>Bước 4–6 cho tệp đã nằm ở vùng tạm. Không xoá [staged] (tầng gọi Dispose).</summary>
    public async Task<FileDto> CommitAsync(Guid me, Guid? fileId, TempUpload staged, string? fileName, string declaredMime, CancellationToken ct)
    {
        var id = fileId is { } g && g != Guid.Empty ? g : Guid.CreateVersion7();
        if (await FindExistingAsync(me, id, ct) is { } old) return old;
        if (staged.Size <= 0) throw new LimitException(ErrorCodes.FileInvalid, "Tệp ảnh rỗng", 422, "file");
        EnsureNotPaused();

        for (var attempt = 0; ; attempt++)
        {
            StorageQuotaService.ReserveResult reserved;
            try
            {
                reserved = await quota.ReserveAsync(me, id, staged.Size, ct);
            }
            catch (Exception ex) when (ex is not AppException and not OperationCanceledException)
            {
                // Không đọc / ghi được số dư hạn mức → không biết còn chỗ hay không: tạm dừng ghi, đọc vẫn chạy
                log.LogError(ex, "Không xác định được hạn mức lưu trữ của {User}", me);
                throw new LimitException(ErrorCodes.StorageUnavailable, "Chưa xác định được hạn mức lưu trữ, vui lòng thử lại sau", 503, retryAfterSeconds: 30);
            }
            if (reserved == StorageQuotaService.ReserveResult.Reserved) break;
            if (reserved == StorageQuotaService.ReserveResult.AlreadyPublished && attempt > 0)
                throw new LimitException(ErrorCodes.UploadInProgress, "Ảnh này đang được tải lên, vui lòng thử lại sau giây lát", 429, "file", retryAfterSeconds: 2);

            // Cùng Id: request khác vừa công bố xong → trả kết quả cũ; còn đang chạy → báo thử lại (không ghi lần hai)
            if (await FindExistingAsync(me, id, ct) is { } done) return done;
            var holder = await db.Set<UploadReservation>().AsNoTracking().Where(r => r.Id == id).Select(r => (Guid?)r.UserId).FirstOrDefaultAsync(ct);
            if (holder is { } h && h != me) throw AppException.Forbidden();
            if (holder is null && attempt == 0) continue; // giữ chỗ kia vừa được hoàn → thử giữ lại một lần
            throw new LimitException(ErrorCodes.UploadInProgress, "Ảnh này đang được tải lên, vui lòng thử lại sau giây lát", 429, "file", retryAfterSeconds: 2);
        }

        string? savedPath = null;
        var published = false;
        try
        {
            var image = await validator.ValidateAsync(staged.Path, declaredMime, ct);
            var mime = image.Mime!;
            await using (var src = new FileStream(staged.Path, FileMode.Open, FileAccess.Read, FileShare.Read, 81920, FileOptions.Asynchronous))
                savedPath = await storage.SaveAsync(me, id, ImageValidator.Extensions[mime], src, ct);
            var file = new StoredFile
            {
                Id = id, UserId = me, Path = savedPath, MimeType = mime, Size = staged.Size, Width = image.Width, Height = image.Height,
                OriginalName = SafeName(fileName), CreatedAt = clock.GetUtcNow(),
            };
            if (!await quota.SettleAsync(me, file, ct))
            {
                // Request cùng Id đã công bố trước: không ghi lần hai; finally hoàn giữ chỗ (tệp đã chép trùng đường dẫn thì không xoá)
                log.LogInformation("upload.same_id_settled_elsewhere file={File}", id);
                return await FindExistingAsync(me, id, CancellationToken.None)
                       ?? throw new LimitException(ErrorCodes.UploadInProgress, "Ảnh này đang được tải lên, vui lòng thử lại sau giây lát", 429, "file", retryAfterSeconds: 2);
            }
            published = true;
            return FileService.ToDto(file);
        }
        finally
        {
            if (!published)
            {
                // Không dùng token của request: request bị huỷ vẫn phải hoàn giữ chỗ và dọn tệp
                try { await quota.ReleaseAsync(id, CancellationToken.None); }
                catch (Exception ex) { log.LogError(ex, "Không hoàn được giữ chỗ upload {File} (bảo trì sẽ hoàn khi quá hạn)", id); }
                if (savedPath is not null)
                {
                    try
                    {
                        if (!await quota.IsPathPublishedAsync(savedPath, CancellationToken.None))
                            await storage.DeleteAsync(savedPath, CancellationToken.None);
                    }
                    catch (Exception ex) { log.LogError(ex, "Không xoá được tệp chưa công bố {File}", id); }
                }
            }
        }
    }

    /// <summary>Tiện ích một bước (luồng không phải multipart / test): kiểm tra trước → chép tạm → ghi.</summary>
    public async Task<FileDto> UploadAsync(Guid me, Guid? fileId, Stream content, string? fileName, string contentType, long? length, CancellationToken ct)
    {
        if (fileId is { } g && g != Guid.Empty && await FindExistingAsync(me, g, ct) is { } old) return old;
        var mime = Precheck(contentType, length);
        using var staged = await StageAsync(content, ct);
        return await CommitAsync(me, fileId, staged, fileName, mime, ct);
    }

    /// <summary>Tên gốc chỉ để hiển thị: bỏ đường dẫn, ký tự điều khiển, cắt 200 ký tự. Không dùng làm tên lưu.</summary>
    private static string? SafeName(string? name)
    {
        if (string.IsNullOrWhiteSpace(name)) return null;
        var n = System.IO.Path.GetFileName(name.Replace('\\', '/'));
        n = new string(n.Where(c => !char.IsControl(c)).ToArray()).Trim();
        return n.Length == 0 ? null : n.Length > 200 ? n[..200] : n;
    }
}
