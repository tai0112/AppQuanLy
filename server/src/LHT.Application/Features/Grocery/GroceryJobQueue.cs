using LHT.Application.Abstractions;
using LHT.Domain.Entities;
using Microsoft.EntityFrameworkCore;
using static LHT.Application.Features.Grocery.GroceryConst;

namespace LHT.Application.Features.Grocery;

public sealed record EnqueueResult(Guid JobId, bool Created, string Status);

/// <summary>
/// Hàng đợi thu thập trên SQL Server.
///  • Xếp việc: khoá duy nhất (nguồn + phạm vi + kỳ chạy). Nguồn đang có lượt chờ / đang chạy → trả lượt đó (bấm lặp không tạo thêm).
///  • Nhận việc: UPDATE có điều kiện (đang chờ, hoặc đang chạy nhưng hết hạn giữ) — SQL Server kiểm lại điều kiện sau khi khoá dòng
///    nên hai worker không nhận cùng lượt; cùng nguồn không có hai lượt chạy song song.
///  • Gia hạn / checkpoint / kết thúc: chỉ ghi khi đúng chủ giữ việc (mất quyền giữ → dừng, không ghi đè kết quả của worker khác).
/// Không giữ transaction trong lúc gọi mạng.
/// </summary>
public sealed class GroceryJobQueue(IAppDbContext db, TimeProvider clock)
{
    public static readonly TimeSpan Lease = TimeSpan.FromMinutes(3);
    public const int MaxAttempts = 5;

    public async Task<EnqueueResult> EnqueueAsync(Guid sourceId, string scope, string runKey, string trigger, Guid? requestedBy, int? limit, bool isTest, CancellationToken ct,
        string kind = "crawl", int? configVersion = null, string? inputJson = null)
    {
        var active = await ActiveFor(sourceId, scope, kind).FirstOrDefaultAsync(ct);
        if (active is not null) return new EnqueueResult(active.Id, false, active.Status);
        var existing = await db.Set<GroceryJob>().AsNoTracking().FirstOrDefaultAsync(j => j.SourceId == sourceId && j.ScopeKey == scope && j.RunKey == runKey, ct);
        if (existing is not null) return new EnqueueResult(existing.Id, false, existing.Status);

        var job = new GroceryJob
        {
            Id = Guid.CreateVersion7(), SourceId = sourceId, ScopeKey = scope, RunKey = runKey, Trigger = trigger, Status = JobStatus.Queued,
            RequestedBy = requestedBy, Limit = limit, IsTest = isTest, Kind = kind, ConfigVersion = configVersion, InputJson = inputJson,
        };
        db.Set<GroceryJob>().Add(job);
        try
        {
            await db.SaveChangesAsync(ct);
            return new EnqueueResult(job.Id, true, job.Status);
        }
        catch (DbUpdateException)
        {
            // Hai yêu cầu cùng lúc: khoá duy nhất chặn bản thứ hai → trả lượt đã có
            db.ChangeTracker.Clear();
            var again = await ActiveFor(sourceId, scope, kind).FirstOrDefaultAsync(ct)
                ?? await db.Set<GroceryJob>().AsNoTracking().FirstAsync(j => j.SourceId == sourceId && j.ScopeKey == scope && j.RunKey == runKey, ct);
            return new EnqueueResult(again.Id, false, again.Status);
        }
    }

    private IQueryable<GroceryJob> ActiveFor(Guid sourceId, string scope, string kind) => db.Set<GroceryJob>().AsNoTracking()
        .Where(j => j.SourceId == sourceId && j.ScopeKey == scope && j.Kind == kind && (j.Status == JobStatus.Queued || j.Status == JobStatus.Running))
        .OrderBy(j => j.CreatedAt);

    private IQueryable<GroceryJob> Claimable(DateTimeOffset now, Guid? onlySource) => db.Set<GroceryJob>()
        .Where(j => (j.Status == JobStatus.Queued || (j.Status == JobStatus.Running && j.LeaseUntil < now)) && j.Attempts < MaxAttempts)
        .Where(j => onlySource == null || j.SourceId == onlySource)
        .Where(j => !db.Set<GroceryJob>().Any(o => o.Id != j.Id && o.SourceId == j.SourceId && o.Status == JobStatus.Running && o.LeaseUntil >= now));

    /// <summary>Nhận một lượt (cũ nhất trước). null = không có việc.</summary>
    public async Task<GroceryJob?> ClaimAsync(string owner, Guid? onlySource, CancellationToken ct)
    {
        var now = clock.GetUtcNow();
        // Lượt hết số lần thử → đánh dấu lỗi để không kẹt hàng đợi
        await db.Set<GroceryJob>()
            .Where(j => j.Status == JobStatus.Running && j.LeaseUntil < now && j.Attempts >= MaxAttempts)
            .ExecuteUpdateAsync(s => s.SetProperty(j => j.Status, JobStatus.Failed).SetProperty(j => j.ErrorCode, "MAX_ATTEMPTS")
                .SetProperty(j => j.FinishedAt, now).SetProperty(j => j.UpdatedAt, now), ct);

        var candidate = await Claimable(now, onlySource).OrderBy(j => j.CreatedAt).Select(j => j.Id).FirstOrDefaultAsync(ct);
        if (candidate == Guid.Empty) return null;
        var until = now + Lease;
        var n = await Claimable(now, onlySource).Where(j => j.Id == candidate)
            .ExecuteUpdateAsync(s => s
                .SetProperty(j => j.Status, JobStatus.Running)
                .SetProperty(j => j.LeaseOwner, owner)
                .SetProperty(j => j.LeaseUntil, until)
                .SetProperty(j => j.HeartbeatAt, now)
                .SetProperty(j => j.Attempts, j => j.Attempts + 1)
                .SetProperty(j => j.StartedAt, j => j.StartedAt ?? now)
                .SetProperty(j => j.UpdatedAt, now), ct);
        if (n == 0) return null; // worker khác nhận trước
        return await db.Set<GroceryJob>().AsNoTracking().FirstOrDefaultAsync(j => j.Id == candidate && j.LeaseOwner == owner, ct);
    }

    /// <summary>Gia hạn giữ việc + ghi checkpoint và số đếm. false = đã mất quyền giữ (dừng ngay).</summary>
    public async Task<bool> RenewAsync(Guid jobId, string owner, JobProgress p, CancellationToken ct)
    {
        var now = clock.GetUtcNow();
        var n = await db.Set<GroceryJob>().Where(j => j.Id == jobId && j.LeaseOwner == owner && j.Status == JobStatus.Running)
            .ExecuteUpdateAsync(s => s
                .SetProperty(j => j.LeaseUntil, now + Lease)
                .SetProperty(j => j.HeartbeatAt, now)
                .SetProperty(j => j.Checkpoint, p.Checkpoint)
                .SetProperty(j => j.UrlCount, p.UrlCount)
                .SetProperty(j => j.ReadCount, p.Read)
                .SetProperty(j => j.OkCount, p.Ok)
                .SetProperty(j => j.FailedCount, p.Failed)
                .SetProperty(j => j.SkippedCount, p.Skipped)
                .SetProperty(j => j.ParserVersion, p.ParserVersion)
                .SetProperty(j => j.UpdatedAt, now), ct);
        return n == 1;
    }

    public async Task<bool> CompleteAsync(Guid jobId, string owner, string status, string? errorCode, JobProgress p, CancellationToken ct)
    {
        var now = clock.GetUtcNow();
        var n = await db.Set<GroceryJob>().Where(j => j.Id == jobId && j.LeaseOwner == owner && j.Status == JobStatus.Running)
            .ExecuteUpdateAsync(s => s
                .SetProperty(j => j.Status, status)
                .SetProperty(j => j.ErrorCode, errorCode)
                .SetProperty(j => j.LeaseUntil, (DateTimeOffset?)null)
                .SetProperty(j => j.HeartbeatAt, now)
                .SetProperty(j => j.FinishedAt, now)
                .SetProperty(j => j.Checkpoint, p.Checkpoint)
                .SetProperty(j => j.UrlCount, p.UrlCount)
                .SetProperty(j => j.ReadCount, p.Read)
                .SetProperty(j => j.OkCount, p.Ok)
                .SetProperty(j => j.FailedCount, p.Failed)
                .SetProperty(j => j.SkippedCount, p.Skipped)
                .SetProperty(j => j.ParserVersion, p.ParserVersion)
                .SetProperty(j => j.UpdatedAt, now), ct);
        return n == 1;
    }

    /// <summary>
    /// Bộ lập lịch DUY NHẤT: duyệt nguồn đang bật thu thập + bật lịch + có cấu hình đang chạy (đọc từ SQL mỗi lần), không tạm dừng, đã qua giờ chạy (giờ VN)
    /// của hôm nay → xếp một lượt cho mỗi chi nhánh trong cấu hình. Kỳ chạy = ngày VN → gọi lại không tạo trùng.
    /// </summary>
    public async Task<int> EnqueueDueAsync(CancellationToken ct)
    {
        var now = clock.GetUtcNow();
        var local = now.ToOffset(VietnamOffset);
        var created = 0;
        var sources = await db.Set<GrocerySource>().AsNoTracking()
            .Where(s => s.CollectEnabled && s.ScheduleEnabled && s.ActiveConfigVersion != null && s.CollectStatus != "blocked" && (s.PausedUntil == null || s.PausedUntil <= now))
            .ToListAsync(ct);
        foreach (var s in sources)
        {
            var v = await db.Set<GrocerySourceVersion>().AsNoTracking().FirstOrDefaultAsync(x => x.SourceId == s.Id && x.Version == s.ActiveConfigVersion, ct);
            if (v is null || v.AdapterKey == "csv-manual" || SourceConfigValidator.Parse(v.ConfigJson) is not { } cfg) continue;
            if (cfg.IsV2) { created += await EnqueueDueV2Async(s, v.Version, cfg, now, ct); continue; }
            if (!TimeOnly.TryParseExact(s.ScheduleTime, "HH:mm", out var at) || TimeOnly.FromTimeSpan(local.TimeOfDay) < at) continue;
            foreach (var st in cfg.Stores)
            {
                var r = await EnqueueAsync(s.Id, st.Code, $"sched:{local:yyyy-MM-dd}", "schedule", null, null, false, ct, "crawl", v.Version);
                if (r.Created) created++;
            }
        }
        return created;
    }

    /// <summary>
    /// Schema 2: tìm sản phẩm (discoverAt, mỗi N ngày; hoặc ngay khi phiên bản chưa có mục tiêu) và cập nhật giá (refreshAt + rải đều RefreshRunsPerDay lượt / ngày)
    /// là HAI lịch riêng theo giờ VN. Chỉ xếp lượt gần nhất đã tới giờ (bỏ lượt lỡ, không dồn). Kỳ chạy theo ngày + số lượt → gọi lại không tạo trùng.
    /// </summary>
    private async Task<int> EnqueueDueV2Async(GrocerySource s, int version, SourceConfigDoc cfg, DateTimeOffset now, CancellationToken ct)
    {
        var local = now.ToOffset(VietnamOffset);
        var minutes = (int)local.TimeOfDay.TotalMinutes;
        var sch = cfg.Schedule ?? new ScheduleDoc();
        var created = 0;
        var listOnly = cfg.Discovery?.Type is null or GroceryV3.Discovery.List;
        foreach (var st in cfg.Stores)
        {
            var hasTargets = await db.Set<GroceryCrawlTarget>().AnyAsync(t => t.SourceId == s.Id && t.ScopeKey == st.Code && t.ConfigVersion == version, ct);
            if (!listOnly && TimeOnly.TryParseExact(sch.DiscoverAt, "HH:mm", out var da))
            {
                var dayNo = DateOnly.FromDateTime(local.DateTime).DayNumber;
                var dueToday = dayNo % Math.Max(1, sch.DiscoverEveryDays) == 0 && minutes >= da.Hour * 60 + da.Minute;
                if (dueToday || !hasTargets)
                {
                    var key = dueToday ? $"disc:{local:yyyy-MM-dd}" : $"disc:first:v{version}";
                    if ((await EnqueueAsync(s.Id, st.Code, key, "schedule", null, null, false, ct, GroceryV3.Kinds.Discover, version)).Created) created++;
                }
            }
            if (!hasTargets || !TimeOnly.TryParseExact(sch.RefreshAt, "HH:mm", out var ra)) continue;
            var runs = Math.Clamp(sch.RefreshRunsPerDay, 1, 24);
            var step = 1440 / runs;
            var start = ra.Hour * 60 + ra.Minute;
            int? latest = null;
            for (var n = 0; n < runs; n++)
            {
                var slot = (start + n * step) % 1440;
                if (slot <= minutes && (latest is null || slot > (start + latest.Value * step) % 1440)) latest = n;
            }
            if (latest is { } ln && (await EnqueueAsync(s.Id, st.Code, $"refresh:{local:yyyy-MM-dd}:{ln}", "schedule", null, null, false, ct, GroceryV3.Kinds.Refresh, version)).Created)
                created++;
        }
        return created;
    }

    /// <summary>Thời điểm UTC của lần chạy lịch kế tiếp (giờ VN) — để hiển thị, kiểm tra 05:30 VN = 22:30 UTC hôm trước.</summary>
    public static DateTimeOffset NextScheduledUtc(string hhmm, DateTimeOffset nowUtc)
    {
        var at = TimeOnly.ParseExact(hhmm, "HH:mm");
        var local = nowUtc.ToOffset(VietnamOffset);
        var candidate = new DateTimeOffset(DateOnly.FromDateTime(local.DateTime).ToDateTime(at), VietnamOffset);
        if (candidate <= local) candidate = candidate.AddDays(1);
        return candidate.ToUniversalTime();
    }
}

public sealed record JobProgress(int Checkpoint, int UrlCount, int Read, int Ok, int Failed, int Skipped, string? ParserVersion);
