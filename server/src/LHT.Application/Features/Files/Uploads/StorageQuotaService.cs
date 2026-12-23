using LHT.Application.Abstractions;
using LHT.Application.Common;
using LHT.Domain.Entities;
using Microsoft.EntityFrameworkCore;
using Microsoft.Extensions.Logging;
using Microsoft.Extensions.Options;

namespace LHT.Application.Features.Files.Uploads;

/// <summary>
/// Hạn mức lưu trữ BỀN (SQL Server, còn nguyên qua restart IIS) theo tài khoản:
///  • Giữ chỗ = MỘT lệnh UPDATE có điều kiện (đã lưu + đang giữ + mới ≤ trần, bộ đếm ngày VN còn chỗ) trong cùng transaction với dòng
///    giữ chỗ (khoá chính = Id tệp) → hai request đồng thời không thể cùng vượt trần, cùng Id không thể giữ chỗ hai lần.
///  • Quyết toán byte thực TRƯỚC khi công bố: xoá dòng giữ chỗ + thêm dòng tệp + chuyển byte từ "đang giữ" sang "đã lưu" trong một transaction.
///  • Hoàn giữ chỗ khi lỗi / huỷ: chỉ lệnh xoá được dòng giữ chỗ mới được trừ số dư → gọi lặp lại an toàn.
///  • Quota ngày không hoàn khi xoá ảnh; chỉ hoàn khi upload thất bại (không có gì được lưu). Dung lượng chỉ hoàn khi byte đã bị xoá thật.
/// </summary>
public sealed class StorageQuotaService(IAppDbContext db, IOptionsMonitor<UploadOptions> options, TimeProvider clock, ILogger<StorageQuotaService> log)
{
    private static readonly TimeSpan VnOffset = TimeSpan.FromHours(7); // Việt Nam không có giờ mùa hè

    public static int VnDayKey(DateTimeOffset utc)
    {
        var d = utc.ToOffset(VnOffset);
        return d.Year * 10000 + d.Month * 100 + d.Day;
    }

    /// <summary>Số giây tới 0 giờ ngày Việt Nam kế tiếp (Retry-After của hạn mức ngày).</summary>
    public static int SecondsToNextVnDay(DateTimeOffset utc)
    {
        var local = utc.ToOffset(VnOffset);
        var next = new DateTimeOffset(local.Date.AddDays(1), VnOffset);
        return Math.Max(1, (int)Math.Ceiling((next - utc).TotalSeconds));
    }

    private UploadOptions O => options.CurrentValue;

    /// <summary>Tạo dòng số dư nếu chưa có, khởi tạo đã lưu = tổng byte các tệp còn hiệu lực của người dùng (backfill lười).</summary>
    public async Task EnsureRowAsync(Guid user, CancellationToken ct)
    {
        if (await db.Set<StorageQuota>().AsNoTracking().AnyAsync(q => q.UserId == user, ct)) return;
        await RecalculateAsync(user, ct);
    }

    /// <summary>
    /// Tính lại số byte đã lưu từ bảng tệp (backfill / đối soát). Chạy lại bao nhiêu lần cũng ra cùng kết quả (gán, không cộng dồn).
    /// Khoá ứng dụng quota:{user} → không chen giữa một lần quyết toán. Phần đang giữ chỗ / bộ đếm ngày giữ nguyên.
    /// </summary>
    public async Task<long> RecalculateAsync(Guid user, CancellationToken ct)
    {
        var strategy = db.Database.CreateExecutionStrategy();
        return await strategy.ExecuteAsync(async () =>
        {
            db.ChangeTracker.Clear();
            await using var tx = await db.Database.BeginTransactionAsync(ct);
            await db.AcquireAppLockAsync($"quota:{user:N}", ct);
            var sum = await db.Set<StoredFile>().Where(f => f.UserId == user).SumAsync(f => (long?)f.Size, ct) ?? 0;
            var now = clock.GetUtcNow();
            var updated = await db.Set<StorageQuota>().Where(q => q.UserId == user)
                .ExecuteUpdateAsync(s => s.SetProperty(q => q.StoredBytes, sum).SetProperty(q => q.RecalculatedAt, now).SetProperty(q => q.UpdatedAt, now), ct);
            if (updated == 0)
            {
                db.Set<StorageQuota>().Add(new StorageQuota
                {
                    Id = Guid.CreateVersion7(), UserId = user, StoredBytes = sum, DayKey = VnDayKey(now), RecalculatedAt = now,
                });
                await db.SaveChangesAsync(ct);
            }
            await tx.CommitAsync(ct);
            db.ChangeTracker.Clear();
            return sum;
        });
    }

    /// <summary>Reserved = đã giữ chỗ; InProgress = cùng Id đang tải ở request khác; AlreadyPublished = Id đã có dòng tệp (request khác vừa công bố).</summary>
    public enum ReserveResult { Reserved, InProgress, AlreadyPublished }

    /// <summary>Giữ chỗ [size] byte cho tệp [fileId]. Hết chỗ → LimitException (422 lưu trữ / 429 ngày). Cùng Id đang giữ → InProgress.</summary>
    public async Task<ReserveResult> ReserveAsync(Guid user, Guid fileId, long size, CancellationToken ct)
    {
        await EnsureRowAsync(user, ct);
        var o = O;
        var strategy = db.Database.CreateExecutionStrategy();
        var outcome = await strategy.ExecuteAsync(async () =>
        {
            db.ChangeTracker.Clear();
            var now = clock.GetUtcNow();
            var today = VnDayKey(now);
            await using var tx = await db.Database.BeginTransactionAsync(ct);
            db.Set<UploadReservation>().Add(new UploadReservation
            {
                Id = fileId, UserId = user, ReservedSize = size, DayKey = today, ExpiresAt = now.AddMinutes(o.ReservationStaleMinutes),
            });
            try
            {
                await db.SaveChangesAsync(ct);
            }
            catch (DbUpdateException)
            {
                // Khoá chính trùng: cùng Id đang được tải lên ở request khác
                await tx.RollbackAsync(CancellationToken.None);
                db.ChangeTracker.Clear();
                return (ReserveResult?)ReserveResult.InProgress;
            }
            // Request cùng Id vừa quyết toán xong (xoá giữ chỗ + thêm tệp trong một transaction đã commit) → lệnh INSERT ở trên chỉ chạy
            // được SAU commit đó, nên kiểm tra ở đây luôn thấy dòng tệp: không giữ chỗ lần hai, không ghi đè tệp đã công bố.
            if (await db.Set<StoredFile>().IgnoreQueryFilters().AnyAsync(f => f.Id == fileId, ct))
            {
                await tx.RollbackAsync(CancellationToken.None);
                db.ChangeTracker.Clear();
                return ReserveResult.AlreadyPublished;
            }
            var rows = await db.Set<StorageQuota>()
                .Where(q => q.UserId == user
                            && q.StoredBytes + q.ReservedBytes + size <= o.StoredMaxBytes
                            && (q.DayKey == today ? q.DayImages : 0) + 1 <= o.DailyMaxImages
                            && (q.DayKey == today ? q.DayBytes : 0) + size <= o.DailyMaxBytes)
                .ExecuteUpdateAsync(s => s
                    .SetProperty(q => q.DayImages, q => (q.DayKey == today ? q.DayImages : 0) + 1)
                    .SetProperty(q => q.DayBytes, q => (q.DayKey == today ? q.DayBytes : 0) + size)
                    .SetProperty(q => q.DayKey, today)
                    .SetProperty(q => q.ReservedBytes, q => q.ReservedBytes + size)
                    .SetProperty(q => q.ReservedCount, q => q.ReservedCount + 1)
                    .SetProperty(q => q.UpdatedAt, now), ct);
            if (rows == 0)
            {
                await tx.RollbackAsync(CancellationToken.None);
                db.ChangeTracker.Clear();
                return null;
            }
            await tx.CommitAsync(ct);
            db.ChangeTracker.Clear();
            return ReserveResult.Reserved;
        });
        if (outcome is { } r) return r;
        throw await DiagnoseAsync(user, size, ct);
    }

    private async Task<LimitException> DiagnoseAsync(Guid user, long size, CancellationToken ct)
    {
        var o = O;
        var now = clock.GetUtcNow();
        var today = VnDayKey(now);
        var q = await db.Set<StorageQuota>().AsNoTracking().FirstOrDefaultAsync(x => x.UserId == user, ct);
        if (q is null)
            return new LimitException(ErrorCodes.StorageUnavailable, "Chưa xác định được hạn mức lưu trữ, vui lòng thử lại sau", 503, retryAfterSeconds: 5);
        if (q.StoredBytes + q.ReservedBytes + size > o.StoredMaxBytes)
            return new LimitException(ErrorCodes.StorageQuotaExceeded,
                $"Đã dùng hết {o.StoredMaxBytes / (1024 * UploadOptions.MiB)} GB lưu trữ ảnh. Hãy xoá bớt ảnh cũ để tải ảnh mới",
                422, "file", o.StoredMaxBytes, "bytes", retryable: false);
        var wait = SecondsToNextVnDay(now);
        var images = q.DayKey == today ? q.DayImages : 0;
        if (images + 1 > o.DailyMaxImages)
            return new LimitException(ErrorCodes.DailyQuotaExceeded, $"Hôm nay đã tải lên {o.DailyMaxImages} ảnh, vui lòng thử lại vào ngày mai",
                429, "file", o.DailyMaxImages, "images", wait);
        return new LimitException(ErrorCodes.DailyQuotaExceeded, $"Hôm nay đã tải lên {o.DailyMaxBytes / UploadOptions.MiB} MB ảnh, vui lòng thử lại vào ngày mai",
            429, "file", o.DailyMaxBytes, "bytes", wait);
    }

    /// <summary>
    /// Quyết toán + công bố trong MỘT transaction: xoá dòng giữ chỗ, thêm dòng tệp (byte thực), chuyển byte sang "đã lưu".
    /// Dòng giữ chỗ đã mất (bị bảo trì hoàn vì quá hạn) → 503, tầng gọi xoá tệp đã chép.
    /// </summary>
    /// <returns>false nếu Id đã có dòng tệp (request khác đã công bố) — không ghi gì, tầng gọi hoàn giữ chỗ và trả kết quả cũ.</returns>
    public async Task<bool> SettleAsync(Guid user, StoredFile file, CancellationToken ct)
    {
        var strategy = db.Database.CreateExecutionStrategy();
        return await strategy.ExecuteAsync(async () =>
        {
            db.ChangeTracker.Clear();
            await using var tx = await db.Database.BeginTransactionAsync(ct);
            await db.AcquireAppLockAsync($"quota:{user:N}", ct);
            if (await db.Set<StoredFile>().IgnoreQueryFilters().AnyAsync(f => f.Id == file.Id, ct))
            {
                await tx.RollbackAsync(CancellationToken.None);
                db.ChangeTracker.Clear();
                return false;
            }
            var r = await db.Set<UploadReservation>().AsNoTracking().FirstOrDefaultAsync(x => x.Id == file.Id && x.UserId == user, ct);
            if (r is null || await db.Set<UploadReservation>().Where(x => x.Id == file.Id && x.UserId == user).ExecuteDeleteAsync(ct) == 0)
                throw new LimitException(ErrorCodes.StorageUnavailable, "Phiên tải ảnh đã hết hạn, vui lòng thử lại", 503, retryAfterSeconds: 2);
            var now = clock.GetUtcNow();
            db.Set<StoredFile>().Add(file);
            try
            {
                await db.SaveChangesAsync(ct);
            }
            catch (DbUpdateException)
            {
                // Lưới an toàn: khoá chính trùng (Id vừa được công bố ở chỗ khác) → không ghi, rollback trả lại dòng giữ chỗ
                db.ChangeTracker.Clear();
                var exists = await FileRowExistsAsync(file.Id);
                await tx.RollbackAsync(CancellationToken.None);
                if (exists) return false;
                throw;
            }
            await db.Set<StorageQuota>().Where(q => q.UserId == user).ExecuteUpdateAsync(s => s
                .SetProperty(q => q.ReservedBytes, q => q.ReservedBytes >= r.ReservedSize ? q.ReservedBytes - r.ReservedSize : 0)
                .SetProperty(q => q.ReservedCount, q => q.ReservedCount > 0 ? q.ReservedCount - 1 : 0)
                .SetProperty(q => q.StoredBytes, q => q.StoredBytes + file.Size)
                .SetProperty(q => q.UpdatedAt, now), ct);
            await tx.CommitAsync(ct);
            db.ChangeTracker.Clear();
            return true;
        });
    }

    private async Task<bool> FileRowExistsAsync(Guid id)
    {
        try
        {
            // Kết nối riêng không cần: lệnh trong transaction hiện tại vẫn đọc được dòng đã commit của request khác
            return await db.Set<StoredFile>().IgnoreQueryFilters().AsNoTracking().AnyAsync(f => f.Id == id, CancellationToken.None);
        }
        catch { return false; }
    }

    /// <summary>Đường dẫn lưu trữ đã thuộc một dòng tệp đã công bố? (không xoá nhầm tệp của request khác khi dọn tệp chưa công bố)</summary>
    public Task<bool> IsPathPublishedAsync(string path, CancellationToken ct)
        => db.Set<StoredFile>().IgnoreQueryFilters().AsNoTracking().AnyAsync(f => f.Path == path, ct);

    /// <summary>Hoàn giữ chỗ (lỗi / huỷ / quá hạn). Gọi lặp an toàn: chỉ lần xoá được dòng giữ chỗ mới trừ số dư. Bộ đếm ngày chỉ hoàn nếu cùng ngày.</summary>
    public async Task<bool> ReleaseAsync(Guid fileId, CancellationToken ct = default)
    {
        var strategy = db.Database.CreateExecutionStrategy();
        return await strategy.ExecuteAsync(async () =>
        {
            db.ChangeTracker.Clear();
            await using var tx = await db.Database.BeginTransactionAsync(ct);
            var r = await db.Set<UploadReservation>().AsNoTracking().FirstOrDefaultAsync(x => x.Id == fileId, ct);
            if (r is null || await db.Set<UploadReservation>().Where(x => x.Id == fileId).ExecuteDeleteAsync(ct) == 0)
            {
                await tx.RollbackAsync(CancellationToken.None);
                return false;
            }
            var now = clock.GetUtcNow();
            await db.Set<StorageQuota>().Where(q => q.UserId == r.UserId).ExecuteUpdateAsync(s => s
                .SetProperty(q => q.ReservedBytes, q => q.ReservedBytes >= r.ReservedSize ? q.ReservedBytes - r.ReservedSize : 0)
                .SetProperty(q => q.ReservedCount, q => q.ReservedCount > 0 ? q.ReservedCount - 1 : 0)
                .SetProperty(q => q.DayImages, q => q.DayKey == r.DayKey && q.DayImages > 0 ? q.DayImages - 1 : q.DayImages)
                .SetProperty(q => q.DayBytes, q => q.DayKey == r.DayKey ? (q.DayBytes >= r.ReservedSize ? q.DayBytes - r.ReservedSize : 0) : q.DayBytes)
                .SetProperty(q => q.UpdatedAt, now), ct);
            await tx.CommitAsync(ct);
            return true;
        });
    }

    /// <summary>Hoàn các giữ chỗ quá hạn (tiến trình chết giữa upload). Trả số giữ chỗ đã hoàn.</summary>
    public async Task<int> ReleaseStaleAsync(CancellationToken ct)
    {
        var now = clock.GetUtcNow();
        var ids = await db.Set<UploadReservation>().AsNoTracking().Where(r => r.ExpiresAt < now).Select(r => r.Id).Take(500).ToListAsync(ct);
        var n = 0;
        foreach (var id in ids)
            if (await ReleaseAsync(id, ct)) n++;
        if (n > 0) log.LogWarning("Đã hoàn {Count} giữ chỗ upload quá hạn", n);
        return n;
    }

    /// <summary>
    /// Hoàn dung lượng "đã lưu" sau khi byte của tệp ĐÃ bị xoá thật khỏi kho (không hoàn bộ đếm ngày).
    /// Tĩnh để luồng xoá (đồng bộ) gọi mà không cần thêm phụ thuộc. Không âm.
    /// </summary>
    public static Task<int> RefundStoredAsync(IAppDbContext db, Guid user, long bytes, CancellationToken ct)
        => bytes <= 0 ? Task.FromResult(0)
            : db.Set<StorageQuota>().Where(q => q.UserId == user).ExecuteUpdateAsync(s => s
                .SetProperty(q => q.StoredBytes, q => q.StoredBytes >= bytes ? q.StoredBytes - bytes : 0), ct);

    public Task<StorageQuota?> GetAsync(Guid user, CancellationToken ct)
        => db.Set<StorageQuota>().AsNoTracking().FirstOrDefaultAsync(q => q.UserId == user, ct);
}
