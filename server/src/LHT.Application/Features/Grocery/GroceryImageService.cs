using LHT.Application.Abstractions;
using LHT.Application.Common;
using LHT.Domain.Entities;
using Microsoft.EntityFrameworkCore;
using static LHT.Application.Features.Grocery.GroceryConst;
using S = LHT.Application.Features.Grocery.GroceryImages.Status;

namespace LHT.Application.Features.Grocery;

public sealed record ImageItemDto(Guid ListingId, string ListingName, string Sku, string Variant, string? ProductKey, Guid? ImageId, string Status, string? Origin,
    int Version, int SizeBytes, int Width, int Height, string? ErrorCode, string? SourceHost, DateTimeOffset? FetchedAt, DateTimeOffset? ReviewedAt);

public sealed record ImagesPageDto(Guid SourceId, bool ImagesCollect, bool ImagesDisplay, bool PriceDisplay, string? ImageField, Dictionary<string, int> Counts,
    List<ImageItemDto> Items);

public sealed record ImagePreviewDto(Guid ImageId, int Version, string ContentType, string DataBase64, int Width, int Height, int SizeBytes, string Status);

public sealed record ImageRunReport(int Candidates, int Ok, int Failed, int Skipped, string? StopCode);

/// <summary>
/// Ảnh sản phẩm Đi chợ (V3.4):
///  • Worker tải SAU bước giá (lượt riêng "images"): chỉ nguồn bật tải ảnh, chỉ URL đọc từ đúng mặt hàng (nguồn + SKU + biến thể),
///    qua cổng chính sách miền (miền ảnh / CDN cũng phải được duyệt), bộ tải an toàn và bộ xử lý ảnh (định dạng thật, giới hạn điểm ảnh) → WebP ~192 px.
///    Lỗi ảnh chỉ đánh dấu ảnh đó, KHÔNG làm lỗi lượt giá.
///  • Ảnh mới tải = chờ duyệt; app chỉ thấy ảnh đã duyệt của nguồn bật "hiện ảnh" VÀ "hiện giá".
///  • Quản trị: duyệt / ẩn / tải lại / tải ảnh của mình lên; thu hồi nguồn = ngừng phục vụ + xoá tệp.
/// </summary>
public sealed class GroceryImageService(IAppDbContext db, IGroceryImageProcessor processor, GroceryJobQueue queue, TimeProvider clock)
{
    public const string JobScope = "images";

    // ───────────────────────────── App: URL + phục vụ ảnh ─────────────────────────────

    /// <summary>listingId → đường dẫn ảnh đã duyệt (chỉ nguồn bật hiện ảnh + hiện giá). Mặt hàng không có → không có khoá (app dùng hình minh họa).</summary>
    public Task<Dictionary<Guid, string>> UrlsAsync(IReadOnlyCollection<Guid> listingIds, CancellationToken ct) => UrlsAsync(db, listingIds, ct);

    public static async Task<Dictionary<Guid, string>> UrlsAsync(IAppDbContext db, IReadOnlyCollection<Guid> listingIds, CancellationToken ct)
    {
        if (listingIds.Count == 0) return [];
        var ids = listingIds.Distinct().ToList();
        var rows = await (from i in db.Set<GroceryImage>().AsNoTracking()
                          join s in db.Set<GrocerySource>().AsNoTracking() on i.SourceId equals s.Id
                          where ids.Contains(i.ListingId) && i.Status == S.Approved && i.Hash != null && s.ImagesDisplay && s.DisplayEnabled
                          select new { i.ListingId, i.Id, i.Version }).ToListAsync(ct);
        return rows.ToDictionary(r => r.ListingId, r => GroceryImages.PublicPath(r.Id, r.Version));
    }

    /// <summary>Nội dung ảnh công khai: đúng phiên bản, đã duyệt, nguồn đang cho hiện ảnh + giá. Thu hồi / ẩn → null (404).</summary>
    public async Task<(byte[] Bytes, string ContentType, string Hash)?> GetPublicAsync(Guid imageId, int version, CancellationToken ct)
    {
        var img = await (from i in db.Set<GroceryImage>().AsNoTracking()
                         join s in db.Set<GrocerySource>().AsNoTracking() on i.SourceId equals s.Id
                         where i.Id == imageId && i.Version == version && i.Status == S.Approved && i.Hash != null && s.ImagesDisplay && s.DisplayEnabled
                         select new { i.Hash }).FirstOrDefaultAsync(ct);
        if (img is null) return null;
        var blob = await db.Set<GroceryImageBlob>().AsNoTracking().Where(b => b.Hash == img.Hash).Select(b => new { b.Bytes, b.ContentType }).FirstOrDefaultAsync(ct);
        return blob is null ? null : (blob.Bytes, blob.ContentType, img.Hash!);
    }

    // ───────────────────────────── Quản trị ─────────────────────────────

    public async Task<ImagesPageDto> ListAsync(Guid sourceId, string? status, int take, CancellationToken ct)
    {
        var src = await db.Set<GrocerySource>().AsNoTracking().FirstOrDefaultAsync(s => s.Id == sourceId, ct)
            ?? throw new AppException(ErrorCodes.NotFound, "Không tìm thấy nguồn", 404);
        string? field = null;
        if (src.ActiveConfigVersion is { } av)
        {
            var json = await db.Set<GrocerySourceVersion>().AsNoTracking().Where(v => v.SourceId == sourceId && v.Version == av).Select(v => v.ConfigJson).FirstOrDefaultAsync(ct);
            var cfg = SourceConfigValidator.Parse(json);
            field = cfg?.Images?.Field ?? (cfg?.Extract?.Fields.TryGetValue("image", out var f) == true ? "fields.image: " + f : null);
        }
        var q = from l in db.Set<GroceryListing>().AsNoTracking()
                where l.SourceId == sourceId && !l.IsTest
                join i0 in db.Set<GroceryImage>().AsNoTracking() on l.Id equals i0.ListingId into gi
                from i in gi.DefaultIfEmpty()
                join p0 in db.Set<GroceryProduct>().AsNoTracking() on l.ProductId equals p0.Id into gp
                from p in gp.DefaultIfEmpty()
                select new { L = l, I = i, ProductKey = p == null ? null : p.Key };
        // "none" = mọi mặt hàng chưa có ảnh (kể cả chưa đọc được URL) → quản trị vẫn tải ảnh của mình lên được
        var all = await q.Select(x => new { Status = x.I == null ? "none" : x.I.Status }).ToListAsync(ct);
        var counts = all.GroupBy(x => x.Status).ToDictionary(g => g.Key, g => g.Count());
        q = string.IsNullOrEmpty(status) ? q.Where(x => x.L.ImageSourceUrl != null || x.I != null)
            : status == "none" ? q.Where(x => x.I == null) : q.Where(x => x.I != null && x.I.Status == status);
        var rows = await q.OrderBy(x => x.ProductKey == null).ThenBy(x => x.L.Name).Take(Math.Clamp(take, 1, 200)).ToListAsync(ct);
        var items = rows.Select(x => new ImageItemDto(x.L.Id, x.L.Name, x.L.SourceSku, x.L.Variant, x.ProductKey, x.I?.Id, x.I?.Status ?? "none", x.I?.Origin,
            x.I?.Version ?? 0, x.I?.SizeBytes ?? 0, x.I?.Width ?? 0, x.I?.Height ?? 0, x.I?.ErrorCode,
            Host(x.I?.SourceUrl ?? x.L.ImageSourceUrl), x.I?.FetchedAt, x.I?.ReviewedAt)).ToList();
        return new ImagesPageDto(sourceId, src.ImagesCollect, src.ImagesDisplay, src.DisplayEnabled, field, counts, items);
    }

    private static string? Host(string? url) => url is not null && Uri.TryCreate(url, UriKind.Absolute, out var u) ? u.Host : null;

    /// <summary>Xem trước cho quản trị (mọi trạng thái có tệp) — trả base64 trong JSON, không mở URL công khai cho ảnh chưa duyệt.</summary>
    public async Task<ImagePreviewDto> PreviewAsync(Guid imageId, CancellationToken ct)
    {
        var img = await db.Set<GroceryImage>().AsNoTracking().FirstOrDefaultAsync(i => i.Id == imageId, ct)
            ?? throw new AppException(ErrorCodes.NotFound, "Không tìm thấy ảnh", 404);
        if (img.Hash is null) throw new AppException(ErrorCodes.NotFound, "Ảnh chưa có tệp (chưa tải hoặc tải lỗi)", 404);
        var blob = await db.Set<GroceryImageBlob>().AsNoTracking().FirstOrDefaultAsync(b => b.Hash == img.Hash, ct)
            ?? throw new AppException(ErrorCodes.NotFound, "Tệp ảnh đã bị xoá", 404);
        return new ImagePreviewDto(img.Id, img.Version, blob.ContentType, Convert.ToBase64String(blob.Bytes), blob.Width, blob.Height, blob.SizeBytes, img.Status);
    }

    /// <summary>approve / hide / refetch (tải lại từ URL hiện tại của mặt hàng ở lượt ảnh kế tiếp).</summary>
    public async Task<ImageItemDto> ReviewAsync(Guid imageId, string action, Guid userId, CancellationToken ct)
    {
        var img = await db.Set<GroceryImage>().FirstOrDefaultAsync(i => i.Id == imageId, ct) ?? throw new AppException(ErrorCodes.NotFound, "Không tìm thấy ảnh", 404);
        var now = clock.GetUtcNow();
        switch (action)
        {
            case "approve":
                if (img.Hash is null || img.Status is S.Revoked or S.Queued) throw new AppException(ErrorCodes.Conflict, "Ảnh chưa có tệp hợp lệ để duyệt", 409);
                img.Status = S.Approved;
                break;
            case "hide":
                img.Status = S.Hidden;
                break;
            case "refetch":
                var url = await db.Set<GroceryListing>().Where(l => l.Id == img.ListingId).Select(l => l.ImageSourceUrl).FirstOrDefaultAsync(ct);
                if (url is null) throw new AppException(ErrorCodes.Conflict, "Mặt hàng chưa có URL ảnh từ nguồn (bật tải ảnh + chọn trường ảnh, chạy lượt giá trước)", 409);
                img.Origin = "crawl";
                img.Status = S.Queued;
                img.NextAttemptAt = null;
                img.ErrorCode = null;
                break;
            default:
                throw new AppException(ErrorCodes.Validation, "Thao tác phải là approve, hide hoặc refetch");
        }
        img.ReviewedBy = userId;
        img.ReviewedAt = now;
        img.UpdatedAt = now;
        GroceryAudit.Add(db, now, userId, "image." + action, img.SourceId, detail: new { img.ListingId, img.Version });
        await db.SaveChangesAsync(ct);
        return await ItemAsync(img.ListingId, ct);
    }

    public async Task<int> ApproveAllAsync(Guid sourceId, Guid userId, CancellationToken ct)
    {
        var now = clock.GetUtcNow();
        var n = await db.Set<GroceryImage>().Where(i => i.SourceId == sourceId && i.Status == S.Pending && i.Hash != null)
            .ExecuteUpdateAsync(u => u.SetProperty(i => i.Status, S.Approved).SetProperty(i => i.ReviewedBy, userId).SetProperty(i => i.ReviewedAt, now)
                .SetProperty(i => i.UpdatedAt, now), ct);
        GroceryAudit.Add(db, now, userId, "image.approve-all", sourceId, detail: new { count = n });
        await db.SaveChangesAsync(ct);
        return n;
    }

    /// <summary>Quản trị tải ảnh của mình lên cho ĐÚNG một mặt hàng nguồn: qua cùng bộ xử lý (định dạng thật, giới hạn), duyệt luôn.</summary>
    public async Task<ImageItemDto> UploadAsync(Guid listingId, byte[] bytes, Guid userId, CancellationToken ct)
    {
        if (bytes.Length == 0 || bytes.Length > GroceryImages.MaxDownloadBytes) throw new AppException(ErrorCodes.Validation, "Ảnh rỗng hoặc lớn hơn 3 MB");
        var listing = await db.Set<GroceryListing>().AsNoTracking().FirstOrDefaultAsync(l => l.Id == listingId, ct)
            ?? throw new AppException(ErrorCodes.NotFound, "Không tìm thấy mặt hàng", 404);
        var (thumb, err) = processor.Process(bytes);
        if (thumb is null) throw new AppException(ErrorCodes.Validation, "Ảnh không hợp lệ: " + err);
        var now = clock.GetUtcNow();
        var img = await db.Set<GroceryImage>().FirstOrDefaultAsync(i => i.ListingId == listingId, ct);
        if (img is null)
        {
            img = new GroceryImage { Id = Guid.CreateVersion7(), ListingId = listingId, SourceId = listing.SourceId };
            db.Set<GroceryImage>().Add(img);
        }
        await StoreAsync(img, thumb, now, ct);
        img.Origin = "upload";
        img.SourceUrl = null;
        img.Status = S.Approved;
        img.ReviewedBy = userId;
        img.ReviewedAt = now;
        GroceryAudit.Add(db, now, userId, "image.upload", listing.SourceId, detail: new { listingId, img.Version, thumb.Width, thumb.Height, size = thumb.Bytes.Length });
        await db.SaveChangesAsync(ct);
        await CleanupBlobsAsync(ct);
        return await ItemAsync(listingId, ct);
    }

    /// <summary>Thu hồi ảnh của nguồn: tắt tải + hiện ảnh, mọi ảnh → revoked (ngừng phục vụ ngay), xoá URL ảnh đã đọc, xoá tệp không còn dùng.</summary>
    public async Task<int> RevokeSourceAsync(Guid sourceId, Guid userId, string? reason, CancellationToken ct)
    {
        var now = clock.GetUtcNow();
        await db.Set<GrocerySource>().Where(s => s.Id == sourceId)
            .ExecuteUpdateAsync(u => u.SetProperty(s => s.ImagesCollect, false).SetProperty(s => s.ImagesDisplay, false).SetProperty(s => s.UpdatedAt, now), ct);
        var n = await db.Set<GroceryImage>().Where(i => i.SourceId == sourceId && i.Status != S.Revoked)
            .ExecuteUpdateAsync(u => u.SetProperty(i => i.Status, S.Revoked).SetProperty(i => i.Hash, (string?)null).SetProperty(i => i.SizeBytes, 0)
                .SetProperty(i => i.Version, i => i.Version + 1).SetProperty(i => i.UpdatedAt, now), ct);
        await db.Set<GroceryListing>().Where(l => l.SourceId == sourceId && l.ImageSourceUrl != null)
            .ExecuteUpdateAsync(u => u.SetProperty(l => l.ImageSourceUrl, (string?)null), ct);
        // Lượt tải ảnh còn chờ → huỷ (lượt đang chạy tự dừng ghi vì ảnh đã revoked)
        await db.Set<GroceryJob>().Where(j => j.SourceId == sourceId && j.Kind == GroceryV3.Kinds.Images && j.Status == GroceryConst.JobStatus.Queued)
            .ExecuteUpdateAsync(u => u.SetProperty(j => j.Status, GroceryConst.JobStatus.Canceled).SetProperty(j => j.ErrorCode, GroceryConst.Err.SourceDisabled)
                .SetProperty(j => j.FinishedAt, now).SetProperty(j => j.UpdatedAt, now), ct);
        GroceryAudit.Add(db, now, userId, "image.revoke", sourceId, reason: reason, detail: new { count = n });
        await db.SaveChangesAsync(ct);
        await CleanupBlobsAsync(ct);
        return n;
    }

    /// <summary>Xoá hẳn tệp ảnh không còn ảnh nào tham chiếu (sau thu hồi / thay ảnh).</summary>
    public Task<int> CleanupBlobsAsync(CancellationToken ct) => db.Set<GroceryImageBlob>()
        .Where(b => !db.Set<GroceryImage>().Any(i => i.Hash == b.Hash))
        .ExecuteDeleteAsync(ct);

    /// <summary>Xếp lượt tải ảnh (API chỉ xếp việc; worker tải). Nguồn chưa bật tải ảnh → từ chối.</summary>
    public async Task<EnqueueResult> EnqueueAsync(Guid sourceId, string trigger, Guid? userId, CancellationToken ct)
    {
        var src = await db.Set<GrocerySource>().AsNoTracking().FirstOrDefaultAsync(s => s.Id == sourceId, ct)
            ?? throw new AppException(ErrorCodes.NotFound, "Không tìm thấy nguồn", 404);
        if (!src.ImagesCollect) throw new AppException(ErrorCodes.Conflict, "Nguồn chưa bật tải ảnh", 409);
        var now = clock.GetUtcNow();
        // Kỳ chạy duy nhất (lượt đang chờ / chạy của nguồn vẫn được dùng lại nhờ ActiveFor — bấm lặp không tạo thêm)
        return await queue.EnqueueAsync(sourceId, JobScope, $"img-{now:yyyyMMddHHmm}-{Guid.CreateVersion7():N}"[..40], trigger, userId, GroceryImages.MaxPerRun, false, ct, kind: GroceryV3.Kinds.Images);
    }

    /// <summary>Sau lượt giá: nguồn bật tải ảnh và còn mặt hàng cần ảnh → xếp lượt ảnh. Lỗi ở đây không ảnh hưởng lượt giá.</summary>
    public async Task<bool> EnqueueAfterPriceAsync(Guid sourceId, CancellationToken ct)
    {
        var on = await db.Set<GrocerySource>().AsNoTracking().Where(s => s.Id == sourceId).Select(s => s.ImagesCollect).FirstOrDefaultAsync(ct);
        if (!on || await CandidatesAsync(sourceId, 1, ct) is { Count: 0 }) return false;
        await EnqueueAsync(sourceId, "after-price", null, ct);
        return true;
    }

    private async Task<ImageItemDto> ItemAsync(Guid listingId, CancellationToken ct)
    {
        var x = await (from l in db.Set<GroceryListing>().AsNoTracking()
                       where l.Id == listingId
                       join i0 in db.Set<GroceryImage>().AsNoTracking() on l.Id equals i0.ListingId into gi
                       from i in gi.DefaultIfEmpty()
                       join p0 in db.Set<GroceryProduct>().AsNoTracking() on l.ProductId equals p0.Id into gp
                       from p in gp.DefaultIfEmpty()
                       select new { L = l, I = i, ProductKey = p == null ? null : p.Key }).FirstAsync(ct);
        return new ImageItemDto(x.L.Id, x.L.Name, x.L.SourceSku, x.L.Variant, x.ProductKey, x.I?.Id, x.I?.Status ?? "none", x.I?.Origin, x.I?.Version ?? 0,
            x.I?.SizeBytes ?? 0, x.I?.Width ?? 0, x.I?.Height ?? 0, x.I?.ErrorCode, Host(x.I?.SourceUrl ?? x.L.ImageSourceUrl), x.I?.FetchedAt, x.I?.ReviewedAt);
    }

    // ───────────────────────────── Worker ─────────────────────────────

    private sealed record Candidate(Guid ListingId, string Url);

    /// <summary>
    /// Mặt hàng cần tải ảnh: có URL ảnh từ nguồn và (chưa có ảnh / URL đổi / được yêu cầu tải lại / lỗi đã tới hạn thử lại).
    /// Ảnh quản trị tải lên, ảnh đã ẩn hoặc đã thu hồi không bao giờ bị worker ghi đè.
    /// </summary>
    private async Task<List<Candidate>> CandidatesAsync(Guid sourceId, int take, CancellationToken ct)
    {
        var now = clock.GetUtcNow();
        var rows = await (from l in db.Set<GroceryListing>().AsNoTracking()
                          where l.SourceId == sourceId && l.ImageSourceUrl != null && !l.IsTest
                          join i0 in db.Set<GroceryImage>().AsNoTracking() on l.Id equals i0.ListingId into gi
                          from i in gi.DefaultIfEmpty()
                          where i == null
                                || (i.Origin == "crawl" && i.Status == S.Queued)
                                || (i.Origin == "crawl" && (i.Status == S.Pending || i.Status == S.Approved) && i.SourceUrl != l.ImageSourceUrl)
                                || (i.Origin == "crawl" && i.Status == S.Failed && (i.SourceUrl != l.ImageSourceUrl || i.NextAttemptAt == null || i.NextAttemptAt <= now))
                          orderby l.ProductId == null, l.UpdatedAt descending
                          select new Candidate(l.Id, l.ImageSourceUrl!)).Take(take).ToListAsync(ct);
        return rows;
    }

    /// <summary>Lượt "images": tải tối đa job.Limit ảnh (mặc định 40). gate = cổng chính sách miền (mỗi yêu cầu), fetcher = bộ tải an toàn.</summary>
    public async Task<JobExecution> CollectAsync(GroceryJob job, string owner, Func<Uri, CancellationToken, Task<string?>> gate, IGroceryFetcher fetcher, CancellationToken ct)
    {
        var take = Math.Clamp(job.Limit ?? GroceryImages.MaxPerRun, 1, 200);
        var list = await CandidatesAsync(job.SourceId, take, ct);
        int ok = 0, failed = 0, skipped = 0, read = 0;
        string? stop = null;
        foreach (var c in list)
        {
            var src = await db.Set<GrocerySource>().AsNoTracking().Where(s => s.Id == job.SourceId).Select(s => new { s.ImagesCollect, s.PausedUntil }).FirstOrDefaultAsync(ct);
            if (src is null || !src.ImagesCollect) { stop = Err.SourceDisabled; break; }
            if (src.PausedUntil is { } pu && pu > clock.GetUtcNow()) { stop = GroceryV3.Err.SourcePaused; break; }
            if (!await queue.RenewAsync(job.Id, owner, new JobProgress(read, list.Count, read, ok, failed, skipped, "images"), ct)) { stop = Err.LeaseLost; break; }
            read++;
            string? error;
            ImageThumb? thumb = null;
            if (!Uri.TryCreate(c.Url, UriKind.Absolute, out var url) || url.Scheme != Uri.UriSchemeHttps) error = GroceryImages.Err.BadUrl;
            else if (await gate(url, ct) is { } g)
            {
                // Miền ảnh chưa duyệt / hết ngân sách → đánh dấu ảnh này, đi tiếp; huỷ / dừng → kết thúc lượt
                if (g is GroceryV3.Err.Canceled or GroceryV3.Err.DailyBudget) { stop = g; break; }
                error = g;
            }
            else
            {
                var r = await fetcher.FetchImageAsync(url, GroceryImages.MaxDownloadBytes, ct);
                if (r.Bytes is null) error = r.ErrorCode ?? "IMAGE_FETCH_FAILED";
                else (thumb, error) = processor.Process(r.Bytes);
            }
            await SaveResultAsync(job.SourceId, c, thumb, error, ct);
            if (thumb is not null) ok++; else failed++;
        }
        skipped = list.Count - read;
        if (stop == Err.LeaseLost) return new JobExecution(job.Id, "lease_lost", Err.LeaseLost, null);
        await CleanupBlobsAsync(ct);
        var status = stop is not null && stop != GroceryV3.Err.DailyBudget ? JobStatus.Canceled
            : failed > 0 && ok == 0 && read > 0 ? JobStatus.Failed
            : failed > 0 || skipped > 0 ? JobStatus.Partial : JobStatus.Succeeded;
        await queue.CompleteAsync(job.Id, owner, status, stop, new JobProgress(read, list.Count, read, ok, failed, skipped, "images"), ct);
        return new JobExecution(job.Id, status, stop, null);
    }

    private async Task SaveResultAsync(Guid sourceId, Candidate c, ImageThumb? thumb, string? error, CancellationToken ct)
    {
        var now = clock.GetUtcNow();
        db.ChangeTracker.Clear();
        var img = await db.Set<GroceryImage>().FirstOrDefaultAsync(i => i.ListingId == c.ListingId, ct);
        if (img is null)
        {
            img = new GroceryImage { Id = Guid.CreateVersion7(), ListingId = c.ListingId, SourceId = sourceId, Origin = "crawl", Status = S.Queued };
            db.Set<GroceryImage>().Add(img);
        }
        if (img.Origin != "crawl" || img.Status is S.Hidden or S.Revoked) return; // quản trị đã đổi trong lúc tải
        img.SourceUrl = c.Url;
        img.Attempts++;
        img.FetchedAt = now;
        img.UpdatedAt = now;
        if (thumb is null)
        {
            img.ErrorCode = error is { Length: > 40 } e ? e[..40] : error;
            // Lỗi: giữ tệp cũ (nếu có) nhưng không phục vụ ảnh khác URL; thử lại lùi dần tối đa 7 ngày
            img.Status = S.Failed;
            img.NextAttemptAt = now + TimeSpan.FromHours(Math.Min(24 * 7, 6 * Math.Pow(2, Math.Min(img.Attempts, 5))));
        }
        else
        {
            var wasApproved = img.Status == S.Approved && img.Hash == thumb.Hash;
            await StoreAsync(img, thumb, now, ct);
            img.ErrorCode = null;
            img.NextAttemptAt = null;
            img.Attempts = 0;
            img.Status = wasApproved ? S.Approved : S.Pending; // nội dung mới → chờ duyệt lại
        }
        await db.SaveChangesAsync(ct);
    }

    private async Task StoreAsync(GroceryImage img, ImageThumb thumb, DateTimeOffset now, CancellationToken ct)
    {
        if (!await db.Set<GroceryImageBlob>().AnyAsync(b => b.Hash == thumb.Hash, ct))
            db.Set<GroceryImageBlob>().Add(new GroceryImageBlob
            {
                Id = Guid.CreateVersion7(), Hash = thumb.Hash, Bytes = thumb.Bytes, Width = thumb.Width, Height = thumb.Height, SizeBytes = thumb.Bytes.Length,
            });
        if (img.Hash != thumb.Hash) img.Version++;
        img.Hash = thumb.Hash;
        img.Width = thumb.Width;
        img.Height = thumb.Height;
        img.SizeBytes = thumb.Bytes.Length;
        img.UpdatedAt = now;
    }
}
