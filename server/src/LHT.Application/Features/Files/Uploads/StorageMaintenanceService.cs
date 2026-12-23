using LHT.Application.Abstractions;
using LHT.Domain.Entities;
using LHT.Domain.Enums;
using Microsoft.EntityFrameworkCore;
using Microsoft.Extensions.Logging;
using Microsoft.Extensions.Options;

namespace LHT.Application.Features.Files.Uploads;

/// <summary>
/// Bảo trì lưu trữ ảnh — mọi thao tác ở đây hoặc CHỈ ĐỌC (báo cáo), hoặc chạy lại an toàn:
///  • <see cref="BackfillAsync"/>: tính số dư "đã lưu" ban đầu từ bảng tệp (gán, không cộng dồn) cho mọi người dùng có tệp.
///  • <see cref="ReconcileAsync"/>: đối soát số dư ↔ bảng tệp ↔ đĩa (chỉ báo cáo).
///  • <see cref="UnusedFilesReportAsync"/>: tệp chưa được tham chiếu, cũ hơn 48 giờ = ỨNG VIÊN dọn (chỉ báo cáo, không có chế độ xoá).
///  • <see cref="RunHousekeepingAsync"/>: hoàn giữ chỗ quá hạn + xoá tệp tạm mồ côi (không đụng tệp đã công bố).
/// </summary>
public sealed class StorageMaintenanceService(
    IAppDbContext db, IFileStorage storage, StorageQuotaService quota, UploadTempArea temp, IOptionsMonitor<UploadOptions> options,
    TimeProvider clock, ILogger<StorageMaintenanceService> log)
{
    public sealed record BackfillResult(int Users, long TotalStoredBytes);

    public async Task<BackfillResult> BackfillAsync(CancellationToken ct)
    {
        var users = await db.Set<StoredFile>().IgnoreQueryFilters().Select(f => f.UserId)
            .Union(db.Set<StorageQuota>().Select(q => q.UserId)).Distinct().ToListAsync(ct);
        long total = 0;
        foreach (var u in users) total += await quota.RecalculateAsync(u, ct);
        log.LogInformation("Backfill hạn mức lưu trữ: {Users} người dùng, {Bytes} byte", users.Count, total);
        return new BackfillResult(users.Count, total);
    }

    public sealed record QuotaMismatch(Guid UserId, long QuotaStoredBytes, long FileTableBytes, long ReservedBytes, int ReservedCount);

    public sealed record ReconcileReport(
        int UsersChecked, List<QuotaMismatch> Mismatches, int StaleReservations, bool DiskListed,
        List<string> DiskFilesWithoutRow, long DiskFilesWithoutRowBytes, List<Guid> RowsWithoutDiskFile);

    /// <summary>Đối soát (chỉ đọc). Sửa số dư lệch: chạy <see cref="BackfillAsync"/> (gán lại từ bảng tệp).</summary>
    public async Task<ReconcileReport> ReconcileAsync(int maxItems, CancellationToken ct)
    {
        var now = clock.GetUtcNow();
        var sums = await db.Set<StoredFile>().GroupBy(f => f.UserId).Select(g => new { g.Key, Sum = g.Sum(f => f.Size) }).ToDictionaryAsync(x => x.Key, x => x.Sum, ct);
        var quotas = await db.Set<StorageQuota>().AsNoTracking().ToListAsync(ct);
        var mismatches = new List<QuotaMismatch>();
        foreach (var q in quotas)
        {
            var sum = sums.GetValueOrDefault(q.UserId);
            if (sum != q.StoredBytes || q.ReservedBytes < 0 || q.ReservedCount < 0)
                mismatches.Add(new QuotaMismatch(q.UserId, q.StoredBytes, sum, q.ReservedBytes, q.ReservedCount));
        }
        var stale = await db.Set<UploadReservation>().CountAsync(r => r.ExpiresAt < now, ct);

        var orphanDisk = new List<string>();
        long orphanBytes = 0;
        var missing = new List<Guid>();
        if (storage.CanList)
        {
            var rows = await db.Set<StoredFile>().IgnoreQueryFilters().AsNoTracking()
                .Select(f => new { f.Id, f.Path, f.ThumbPath, f.DeletedAt }).ToListAsync(ct);
            var known = new HashSet<string>(rows.SelectMany(r => new[] { r.Path, r.ThumbPath }).Where(p => !string.IsNullOrEmpty(p))!, StringComparer.OrdinalIgnoreCase);
            var onDisk = new HashSet<string>(StringComparer.OrdinalIgnoreCase);
            await foreach (var o in storage.ListAsync(ct))
            {
                onDisk.Add(o.Path);
                if (known.Contains(o.Path)) continue;
                orphanBytes += o.Size;
                if (orphanDisk.Count < maxItems) orphanDisk.Add(o.Path);
            }
            missing.AddRange(rows.Where(r => r.DeletedAt == null && !onDisk.Contains(r.Path)).Select(r => r.Id).Take(maxItems));
        }
        return new ReconcileReport(quotas.Count, mismatches.Take(maxItems).ToList(), stale, storage.CanList, orphanDisk, orphanBytes, missing);
    }

    public sealed record UnusedFile(Guid FileId, Guid UserId, long Size, DateTimeOffset CreatedAt);
    public sealed record UnusedFilesReport(bool DryRun, DateTimeOffset CandidateBefore, int Count, long Bytes, List<UnusedFile> Items, string Note);

    /// <summary>
    /// Báo cáo tệp chưa dùng (LUÔN dry-run — không xoá gì). Ứng viên = tệp còn hiệu lực, tạo trước (now - 48h), KHÔNG có bất kỳ tham chiếu nào,
    /// kể cả tham chiếu đã xoá mềm (dấu xoá đồng bộ / khôi phục): đính kèm (giao dịch, bài viết, công nợ, hoá đơn điện, hũ…), ảnh lịch trình,
    /// ảnh đại diện người dùng / nhóm, ảnh bìa lịch trình / kế hoạch / hũ, đếm ngày yêu, ảnh công tơ / hoá đơn nhà trọ, tin nhắn ảnh,
    /// giữ chỗ đang tải. Thiếu bằng chứng an toàn → coi là đang dùng.
    /// </summary>
    public async Task<UnusedFilesReport> UnusedFilesReportAsync(int maxItems, CancellationToken ct)
    {
        var cutoff = clock.GetUtcNow().AddHours(-options.CurrentValue.UnusedCandidateAgeHours);
        var att = db.Set<Attachment>().IgnoreQueryFilters().Select(a => (Guid?)a.FileId);
        var photos = db.Set<EventPhoto>().IgnoreQueryFilters().Select(p => (Guid?)p.FileId);
        var avatars = db.Set<User>().IgnoreQueryFilters().Where(u => u.AvatarFileId != null).Select(u => u.AvatarFileId);
        var groupAvatars = db.Set<Conversation>().IgnoreQueryFilters().Where(c => c.AvatarFileId != null).Select(c => c.AvatarFileId);
        var eventCovers = db.Set<Event>().IgnoreQueryFilters().Where(e => e.CoverFileId != null).Select(e => e.CoverFileId);
        var planCovers = db.Set<Plan>().IgnoreQueryFilters().Where(p => p.CoverFileId != null).Select(p => p.CoverFileId);
        var jarCovers = db.Set<SavingsJar>().IgnoreQueryFilters().Where(j => j.CoverFileId != null).Select(j => j.CoverFileId);
        var love1 = db.Set<LoveCounter>().IgnoreQueryFilters().Where(l => l.MyPhotoFileId != null).Select(l => l.MyPhotoFileId);
        var love2 = db.Set<LoveCounter>().IgnoreQueryFilters().Where(l => l.PartnerPhotoFileId != null).Select(l => l.PartnerPhotoFileId);
        var readings = db.Set<RentalReading>().IgnoreQueryFilters().Where(r => r.FileId != null).Select(r => r.FileId);
        var bills = db.Set<RentalBill>().IgnoreQueryFilters().Where(b => b.FileId != null).Select(b => b.FileId);
        var pending = db.Set<UploadReservation>().IgnoreQueryFilters().Select(r => (Guid?)r.Id);

        var candidates = await db.Set<StoredFile>().AsNoTracking()
            .Where(f => f.CreatedAt < cutoff
                        && !att.Contains(f.Id) && !photos.Contains(f.Id) && !avatars.Contains(f.Id) && !groupAvatars.Contains(f.Id)
                        && !eventCovers.Contains(f.Id) && !planCovers.Contains(f.Id) && !jarCovers.Contains(f.Id)
                        && !love1.Contains(f.Id) && !love2.Contains(f.Id) && !readings.Contains(f.Id) && !bills.Contains(f.Id)
                        && !pending.Contains(f.Id))
            .OrderBy(f => f.CreatedAt)
            .Select(f => new UnusedFile(f.Id, f.UserId, f.Size, f.CreatedAt))
            .ToListAsync(ct);

        // Tin nhắn ảnh lưu Id tệp dạng chuỗi trong nội dung (kể cả tin đã thu hồi / xoá mềm) → loại theo lô, so khớp không phân biệt hoa thường
        var result = new List<UnusedFile>();
        foreach (var chunk in candidates.Chunk(500))
        {
            var texts = chunk.SelectMany(c => new[] { c.FileId.ToString(), c.FileId.ToString().ToUpperInvariant() }).ToList();
            var used = (await db.Set<Message>().IgnoreQueryFilters().Where(m => m.Type == MessageType.Image && m.Content != null && texts.Contains(m.Content))
                    .Select(m => m.Content!).ToListAsync(ct))
                .Select(s => Guid.TryParse(s, out var g) ? g : Guid.Empty).ToHashSet();
            result.AddRange(chunk.Where(c => !used.Contains(c.FileId)));
        }
        return new UnusedFilesReport(true, cutoff, result.Count, result.Sum(r => r.Size), result.Take(maxItems).ToList(),
            "Chỉ báo cáo. Bản phát hành này không có chế độ xoá thật; ảnh đang chờ đồng bộ từ máy offline lâu hơn 48 giờ có thể vẫn nằm trong danh sách.");
    }

    public sealed record HousekeepingResult(int ReleasedReservations, int TempFilesRemoved);

    public async Task<HousekeepingResult> RunHousekeepingAsync(CancellationToken ct)
    {
        var released = await quota.ReleaseStaleAsync(ct);
        var removed = temp.Sweep(TimeSpan.FromMinutes(options.CurrentValue.ReservationStaleMinutes), clock.GetUtcNow());
        if (removed > 0) log.LogInformation("Đã xoá {Count} tệp tạm upload mồ côi", removed);
        return new HousekeepingResult(released, removed);
    }
}
