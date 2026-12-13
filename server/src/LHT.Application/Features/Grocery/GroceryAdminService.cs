using System.Text.Json;
using LHT.Application.Abstractions;
using LHT.Application.Common;
using LHT.Domain.Entities;
using Microsoft.EntityFrameworkCore;
using Microsoft.Extensions.Options;
using static LHT.Application.Features.Grocery.GroceryConst;

namespace LHT.Application.Features.Grocery;

public sealed record SourceVersionDto(int Version, string AdapterKey, string Status, string ConfigHash, SourceConfigDoc? Config, Guid? TestJobId, DateTimeOffset? TestedAt,
    string? TestSummary, Guid? CreatedBy, DateTimeOffset CreatedAt, Guid? ActivatedBy, DateTimeOffset? ActivatedAt, string? ChangeNote);

public sealed record SourceAdminDto(Guid Id, string Key, string Name, string AdapterKey, int? ActiveConfigVersion, bool NeedsConfig, string? HomeUrl, string? TermsUrl,
    bool CollectEnabled, bool DisplayEnabled, string CollectStatus, string DisplayStatus, string? EvidenceNote, DateTimeOffset? CheckedAt, bool ScheduleEnabled,
    string ScheduleTime, DateTimeOffset? NextRunUtc, DateTimeOffset? PausedUntil, string? PauseReason, DateTimeOffset? LastRunAt, DateTimeOffset? LastSuccessAt,
    string? LastErrorCode, string? ParserVersion, int Listings, int MatchedListings, int UsableOffers, int PendingOffers, int StoreCount, int IssuesLast7d,
    SourceVersionDto? Latest, IReadOnlyList<SourceVersionDto>? Versions);

public sealed record JobDto(Guid Id, Guid SourceId, string SourceKey, string Kind, string ScopeKey, string RunKey, string Trigger, string Status, int? ConfigVersion,
    int Checkpoint, int UrlCount, int ReadCount, int OkCount, int FailedCount, int SkippedCount, int Attempts, string? ErrorCode, DateTimeOffset CreatedAt,
    DateTimeOffset? StartedAt, DateTimeOffset? FinishedAt, DateTimeOffset? HeartbeatAt, string? ParserVersion, bool IsTest, JsonElement? Report);

public sealed record IssueDto(Guid Id, Guid? JobId, string SourceKey, string? Url, string Code, string? Detail, DateTimeOffset OccurredAt);
public sealed record WorkerDto(string InstanceId, string HostName, string? Version, string? Os, string Mode, DateTimeOffset StartedAt, DateTimeOffset HeartbeatAt, bool Online);
public sealed record AdminOverviewDto(IReadOnlyList<SourceAdminDto> Sources, IReadOnlyList<WorkerDto> Workers, bool WorkerOnline, IReadOnlyList<string> ApprovedHosts,
    IReadOnlyList<string> Adapters);
public sealed record RunAcceptedDto(IReadOnlyList<Guid> JobIds, bool Created, bool WorkerOnline, string Message);

public sealed class CreateSourceRequest
{
    public string Key { get; set; } = "";
    public string Name { get; set; } = "";
    public string AdapterKey { get; set; } = "";
    public SourceConfigDoc? Config { get; set; }
    public string? HomeUrl { get; set; }
    public string? TermsUrl { get; set; }
    public string? ChangeNote { get; set; }
}

public sealed class PatchSourceRequest
{
    public bool ExpandWinMart { get; set; }
    public string? Name { get; set; }
    public bool? CollectEnabled { get; set; }
    public bool? DisplayEnabled { get; set; }
    public string? CollectStatus { get; set; }
    public string? DisplayStatus { get; set; }
    public string? EvidenceNote { get; set; }
    public string? TermsUrl { get; set; }
    public bool? ScheduleEnabled { get; set; }
    public string? ScheduleTime { get; set; }
    public bool Resume { get; set; }
    public string? AdapterKey { get; set; }
    public SourceConfigDoc? Config { get; set; }
    public string? ChangeNote { get; set; }
}

public sealed class CloneSourceRequest
{
    public string Key { get; set; } = "";
    public string Name { get; set; } = "";
}

public sealed record ListingAdminDto(Guid Id, string SourceKey, string SourceSku, string Variant, string Name, string? Brand, decimal? PackQuantity, string? PackUnit,
    bool IsWeighed, string MatchStatus, string? ProductKey, string? Url, bool IsTest);

public sealed record PendingOfferDto(Guid Id, string SourceKey, string StoreName, string ListingName, long PriceVnd, long PendingPriceVnd, string? PendingReason,
    DateTimeOffset? PendingAt, string? Url);

/// <summary>
/// Quản trị Đi chợ. Luồng nguồn: Tạo nháp → Chạy thử (job preview do worker chạy, API không gọi website) → Xem trước → Kích hoạt đúng phiên bản đã thử đạt.
/// Sửa cấu hình luôn tạo phiên bản mới — không đụng cấu hình đang chạy. Quay lại = kích hoạt lại phiên bản tốt gần nhất. Không xoá giá cũ.
/// </summary>
public sealed class GroceryAdminService(IAppDbContext db, GroceryJobQueue queue, IOptionsMonitor<GroceryOptions> options, TimeProvider clock, ICssSelectorChecker? css = null)
{
    private GroceryOptions Opt => options.CurrentValue;
    private static readonly string[] CollectStatuses = ["pilot", "approved", "blocked", "js_required", "manual_only"];
    private static readonly string[] DisplayStatuses = ["unverified", "approved", "denied"];

    public async Task<AdminOverviewDto> OverviewAsync(CancellationToken ct)
    {
        var sources = await db.Set<GrocerySource>().AsNoTracking().OrderBy(s => s.Name).ToListAsync(ct);
        var list = new List<SourceAdminDto>();
        foreach (var s in sources) list.Add(await BuildAsync(s, false, ct));
        var workers = await WorkersAsync(ct);
        return new AdminOverviewDto(list, workers, workers.Any(w => w.Online), Opt.ApprovedHosts, SourceConfigValidator.AllAdapters);
    }

    public async Task<SourceAdminDto> GetAsync(Guid id, CancellationToken ct)
        => await BuildAsync(await db.Set<GrocerySource>().AsNoTracking().FirstOrDefaultAsync(s => s.Id == id, ct) ?? throw AppException.NotFound("Không tìm thấy nguồn"), true, ct);

    private async Task<SourceAdminDto> BuildAsync(GrocerySource s, bool withVersions, CancellationToken ct)
    {
        var now = clock.GetUtcNow();
        var listings = db.Set<GroceryListing>().Where(l => l.SourceId == s.Id);
        var stores = db.Set<GroceryStore>().Where(x => x.SourceId == s.Id).Select(x => x.Id);
        var offers = db.Set<GroceryOffer>().Where(o => stores.Contains(o.StoreId));
        var usable = from o in offers join l in db.Set<GroceryListing>() on o.ListingId equals l.Id
            where o.PriceVnd > 0 && l.ProductId != null && l.PackQuantity != null && (l.MatchStatus == "auto" || l.MatchStatus == "confirmed") select o.Id;
        var since = now.AddDays(-7);
        var versions = await db.Set<GrocerySourceVersion>().AsNoTracking().Where(v => v.SourceId == s.Id).OrderByDescending(v => v.Version).ToListAsync(ct);
        DateTimeOffset? next = s.CollectEnabled && s.ScheduleEnabled && s.ActiveConfigVersion != null && TimeOnly.TryParseExact(s.ScheduleTime, "HH:mm", out _)
            ? GroceryJobQueue.NextScheduledUtc(s.ScheduleTime, now) : null;
        return new SourceAdminDto(s.Id, s.Key, s.Name, s.AdapterKey, s.ActiveConfigVersion, s.ActiveConfigVersion is null && s.AdapterKey != "csv-manual",
            s.HomeUrl, s.TermsUrl, s.CollectEnabled, s.DisplayEnabled, s.CollectStatus, s.DisplayStatus, s.EvidenceNote, s.CheckedAt, s.ScheduleEnabled, s.ScheduleTime, next,
            s.PausedUntil, s.PauseReason, s.LastRunAt, s.LastSuccessAt, s.LastErrorCode, s.ParserVersion,
            await listings.CountAsync(ct), await listings.CountAsync(l => l.ProductId != null && l.MatchStatus != "rejected", ct),
            await usable.CountAsync(ct), await offers.CountAsync(o => o.PendingPriceVnd != null, ct), await stores.CountAsync(ct),
            await db.Set<GroceryIssue>().CountAsync(i => i.SourceId == s.Id && i.OccurredAt >= since, ct),
            versions.Select(ToDto).FirstOrDefault(), withVersions ? versions.Select(ToDto).ToList() : null);
    }

    private static SourceVersionDto ToDto(GrocerySourceVersion v) => new(v.Version, v.AdapterKey, v.Status, v.ConfigHash, SourceConfigValidator.Parse(v.ConfigJson),
        v.TestJobId, v.TestedAt, v.TestSummary, v.CreatedBy, v.CreatedAt, v.ActivatedBy, v.ActivatedAt, v.ChangeNote);

    public async Task<List<WorkerDto>> WorkersAsync(CancellationToken ct)
    {
        var limit = clock.GetUtcNow().AddMinutes(-Opt.WorkerOfflineMinutes);
        return await db.Set<GroceryWorker>().AsNoTracking().OrderByDescending(w => w.HeartbeatAt).Take(10)
            .Select(w => new WorkerDto(w.InstanceId, w.HostName, w.Version, w.Os, w.Mode, w.StartedAt, w.HeartbeatAt, w.HeartbeatAt >= limit && w.Mode == "loop")).ToListAsync(ct);
    }

    private async Task<bool> WorkerOnlineAsync(CancellationToken ct)
    {
        var limit = clock.GetUtcNow().AddMinutes(-Opt.WorkerOfflineMinutes);
        return await db.Set<GroceryWorker>().AnyAsync(w => w.HeartbeatAt >= limit && w.Mode == "loop", ct);
    }

    private Dictionary<string, string> ValidateConfig(string? adapterKey, SourceConfigDoc? cfg) => SourceConfigValidator.Validate(adapterKey, cfg, Opt.ApprovedHosts, css);

    public async Task<SourceAdminDto> CreateAsync(Guid userId, CreateSourceRequest req, CancellationToken ct)
    {
        var errors = ValidateConfig(req.AdapterKey, req.Config);
        var key = (req.Key ?? "").Trim().ToLowerInvariant();
        if (!System.Text.RegularExpressions.Regex.IsMatch(key, "^[a-z0-9][a-z0-9-]{1,29}$")) errors["key"] = "Mã nguồn: 2–30 ký tự chữ thường, số, -";
        else if (await db.Set<GrocerySource>().IgnoreQueryFilters().AnyAsync(s => s.Key == key && s.DeletedAt == null, ct)) errors["key"] = "Mã nguồn đã tồn tại";
        if (string.IsNullOrWhiteSpace(req.Name) || req.Name.Length > 120) errors["name"] = "Cần tên (≤ 120 ký tự)";
        if (UrlError(req.TermsUrl) is { } te) errors["termsUrl"] = te;
        if (UrlError(req.HomeUrl) is { } he) errors["homeUrl"] = he;
        if (errors.Count > 0) throw AppException.Validation(errors, "Cấu hình nguồn chưa hợp lệ");

        var src = new GrocerySource
        {
            Id = Guid.CreateVersion7(), Key = key, Name = req.Name.Trim(), AdapterKey = req.AdapterKey, HomeUrl = req.HomeUrl, TermsUrl = req.TermsUrl,
            AllowedHosts = req.Config!.Host, CollectEnabled = false, DisplayEnabled = false,
            CollectStatus = req.AdapterKey == "csv-manual" ? "manual_only" : "pilot", DisplayStatus = "unverified",
            ScheduleEnabled = false, ScheduleTime = req.Config.ScheduleTime, MinDelaySeconds = req.Config.MinDelaySeconds,
        };
        db.Set<GrocerySource>().Add(src);
        db.Set<GrocerySourceVersion>().Add(NewVersion(src.Id, 1, req.AdapterKey, req.Config, userId, req.ChangeNote ?? "Tạo nháp"));
        await db.SaveChangesAsync(ct);
        return await GetAsync(src.Id, ct);
    }

    private static GrocerySourceVersion NewVersion(Guid sourceId, int version, string adapter, SourceConfigDoc cfg, Guid? user, string? note) => new()
    {
        Id = Guid.CreateVersion7(), SourceId = sourceId, Version = version, AdapterKey = adapter, ConfigJson = SourceConfigValidator.Serialize(cfg),
        ConfigHash = SourceConfigValidator.Hash(adapter, cfg), Status = "draft", CreatedBy = user, ChangeNote = note is { Length: > 300 } ? note[..300] : note,
    };

    public async Task<SourceAdminDto> PatchAsync(Guid id, Guid userId, PatchSourceRequest req, CancellationToken ct)
    {
        var s = await db.Set<GrocerySource>().FirstOrDefaultAsync(x => x.Id == id, ct) ?? throw AppException.NotFound("Không tìm thấy nguồn");
        var errors = new Dictionary<string, string>();
        if (req.Config is not null || req.AdapterKey is not null || req.ExpandWinMart)
        {
            // Sửa cấu hình = phiên bản nháp MỚI; cấu hình đang chạy giữ nguyên tới khi bản mới chạy thử đạt và được kích hoạt
            var adapter = req.AdapterKey ?? s.AdapterKey;
            var cfg = req.Config ?? await LatestConfigAsync(s.Id, ct);
            foreach (var (k, v) in ValidateConfig(adapter, cfg)) errors[k] = v;
            if (req.ExpandWinMart && errors.Count == 0)
            {
                if (cfg!.Host != "winmart.vn" || adapter != "winmart-next")
                    errors["config"] = "Chỉ mở rộng cấu hình winmart-next của winmart.vn";
                else
                    WinMartCatalog.Extend(cfg, WinMartCatalog.Bundled());
            }
            if (errors.Count == 0)
            {
                var max = await db.Set<GrocerySourceVersion>().Where(v => v.SourceId == s.Id).MaxAsync(v => (int?)v.Version, ct) ?? 0;
                var hash = SourceConfigValidator.Hash(adapter, cfg!);
                var same = await db.Set<GrocerySourceVersion>().AnyAsync(v => v.SourceId == s.Id && v.Version == max && v.ConfigHash == hash, ct);
                if (!same) db.Set<GrocerySourceVersion>().Add(NewVersion(s.Id, max + 1, adapter, cfg!, userId, req.ChangeNote));
            }
        }
        if (req.Name is not null) { if (string.IsNullOrWhiteSpace(req.Name) || req.Name.Length > 120) errors["name"] = "Cần tên (≤ 120 ký tự)"; else s.Name = req.Name.Trim(); }
        if (req.CollectStatus is not null) { if (!CollectStatuses.Contains(req.CollectStatus)) errors["collectStatus"] = "Không hợp lệ"; else s.CollectStatus = req.CollectStatus; }
        if (req.DisplayStatus is not null) { if (!DisplayStatuses.Contains(req.DisplayStatus)) errors["displayStatus"] = "Không hợp lệ"; else s.DisplayStatus = req.DisplayStatus; }
        if (req.EvidenceNote is not null) s.EvidenceNote = req.EvidenceNote.Length > 2000 ? req.EvidenceNote[..2000] : req.EvidenceNote;
        if (req.TermsUrl is not null) { if (UrlError(req.TermsUrl) is { } te) errors["termsUrl"] = te; else s.TermsUrl = req.TermsUrl; }
        if (req.ScheduleTime is not null) { if (!TimeOnly.TryParseExact(req.ScheduleTime, "HH:mm", out _)) errors["scheduleTime"] = "Dạng HH:mm"; else s.ScheduleTime = req.ScheduleTime; }
        if (req.ScheduleEnabled is { } se) s.ScheduleEnabled = se;
        if (req.Resume) { s.PausedUntil = null; s.PauseReason = null; }
        if (req.CollectEnabled is { } ce)
        {
            if (ce && s.ActiveConfigVersion is null) errors["collectEnabled"] = "Chưa có cấu hình đã kích hoạt (chạy thử đạt rồi kích hoạt trước)";
            else if (ce && s.AdapterKey == "csv-manual") errors["collectEnabled"] = "Nguồn nhập tay không thu thập tự động";
            else if (ce && s.CollectStatus is "blocked" or "js_required") errors["collectEnabled"] = $"Trạng thái thu thập '{s.CollectStatus}' không cho bật";
            else s.CollectEnabled = ce;
        }
        if (req.DisplayEnabled is { } de)
        {
            if (de && s.DisplayStatus != "approved") errors["displayEnabled"] = "Chỉ bật hiển thị khi đã xác minh quyền hiển thị (trạng thái hiển thị = approved)";
            else s.DisplayEnabled = de;
        }
        if (errors.Count > 0) throw AppException.Validation(errors, "Cập nhật nguồn chưa hợp lệ");
        if (!s.CollectEnabled)
        {
            // Tắt thu thập: huỷ lượt đang chờ; lượt đang chạy tự dừng ở lần ghi kế tiếp (kiểm lại trước khi ghi)
            var now = clock.GetUtcNow();
            await db.Set<GroceryJob>().Where(j => j.SourceId == s.Id && j.Kind == "crawl" && j.Status == JobStatus.Queued)
                .ExecuteUpdateAsync(u => u.SetProperty(j => j.Status, JobStatus.Canceled).SetProperty(j => j.ErrorCode, Err.SourceDisabled)
                    .SetProperty(j => j.FinishedAt, now).SetProperty(j => j.UpdatedAt, now), ct);
        }
        await db.SaveChangesAsync(ct);
        return await GetAsync(id, ct);
    }

    private async Task<SourceConfigDoc?> LatestConfigAsync(Guid sourceId, CancellationToken ct)
    {
        var json = await db.Set<GrocerySourceVersion>().Where(v => v.SourceId == sourceId).OrderByDescending(v => v.Version).Select(v => v.ConfigJson).FirstOrDefaultAsync(ct);
        return SourceConfigValidator.Parse(json);
    }

    /// <summary>Nhân bản: mã mới, chưa kích hoạt, tắt thu thập / hiển thị, KHÔNG sao chép lịch sử giá hay quyền công bố.</summary>
    public async Task<SourceAdminDto> CloneAsync(Guid id, Guid userId, CloneSourceRequest req, CancellationToken ct)
    {
        var s = await db.Set<GrocerySource>().AsNoTracking().FirstOrDefaultAsync(x => x.Id == id, ct) ?? throw AppException.NotFound("Không tìm thấy nguồn");
        var v = await db.Set<GrocerySourceVersion>().AsNoTracking().Where(x => x.SourceId == id)
            .OrderByDescending(x => x.Version == s.ActiveConfigVersion).ThenByDescending(x => x.Version).FirstOrDefaultAsync(ct);
        var cfg = SourceConfigValidator.Parse(v?.ConfigJson) ?? new SourceConfigDoc();
        return await CreateAsync(userId, new CreateSourceRequest
        {
            Key = req.Key, Name = req.Name, AdapterKey = v?.AdapterKey ?? s.AdapterKey, Config = cfg, HomeUrl = s.HomeUrl, TermsUrl = s.TermsUrl,
            ChangeNote = $"Nhân bản từ {s.Key} v{v?.Version}",
        }, ct);
    }

    /// <summary>Chạy thử một phiên bản: xếp job preview (tối đa 10 mặt hàng) cho worker. API không gọi website.</summary>
    public async Task<RunAcceptedDto> PreviewAsync(Guid id, int version, Guid userId, CancellationToken ct)
    {
        var s = await db.Set<GrocerySource>().AsNoTracking().FirstOrDefaultAsync(x => x.Id == id, ct) ?? throw AppException.NotFound("Không tìm thấy nguồn");
        var v = await db.Set<GrocerySourceVersion>().FirstOrDefaultAsync(x => x.SourceId == id && x.Version == version, ct) ?? throw AppException.NotFound("Không có phiên bản này");
        if (v.AdapterKey == "csv-manual") throw new AppException(ErrorCodes.Validation, "Nguồn nhập tay không có gì để chạy thử");
        var cfg = SourceConfigValidator.Parse(v.ConfigJson);
        var errors = ValidateConfig(v.AdapterKey, cfg);
        if (errors.Count > 0) throw AppException.Validation(errors, "Phiên bản này không còn hợp lệ (miền / selector) — sửa thành bản mới");
        var r = await queue.EnqueueAsync(s.Id, cfg!.Stores[0].Code, $"preview:v{version}:{clock.GetUtcNow():yyyyMMddHHmmss}", "manual", userId, GroceryJobExecutor.PreviewMaxItems,
            false, ct, "preview", version);
        if (r.Created && v.Status is "draft" or "failed" or "passed")
        {
            v.Status = "testing";
            v.TestJobId = r.JobId;
            await db.SaveChangesAsync(ct);
        }
        var online = await WorkerOnlineAsync(ct);
        return new RunAcceptedDto([r.JobId], r.Created, online, Msg(r.Created, online, "Đã xếp chạy thử"));
    }

    public async Task<SourceAdminDto> ActivateAsync(Guid id, int version, Guid userId, CancellationToken ct)
    {
        var s = await db.Set<GrocerySource>().FirstOrDefaultAsync(x => x.Id == id, ct) ?? throw AppException.NotFound("Không tìm thấy nguồn");
        var v = await db.Set<GrocerySourceVersion>().FirstOrDefaultAsync(x => x.SourceId == id && x.Version == version, ct) ?? throw AppException.NotFound("Không có phiên bản này");
        // Kết quả chạy thử do worker ghi bằng ExecuteUpdate → đọc lại từ CSDL, không tin bản đang theo dõi trong context
        await db.Entry(v).ReloadAsync(ct);
        await db.Entry(s).ReloadAsync(ct);
        if (v.Status != "passed" && !(v.Status == "retired" && v.ActivatedAt != null))
            throw new AppException(ErrorCodes.Conflict, "Chỉ kích hoạt phiên bản đã chạy thử ĐẠT (hoặc phiên bản từng chạy tốt)", 409);
        var cfg = SourceConfigValidator.Parse(v.ConfigJson);
        if (cfg is null || SourceConfigValidator.Hash(v.AdapterKey, cfg) != v.ConfigHash)
            throw new AppException(ErrorCodes.Conflict, "Cấu hình đã thay đổi sau khi chạy thử — cần chạy thử lại", 409);
        await ActivateCoreAsync(s, v, cfg, userId, ct);
        return await GetAsync(id, ct);
    }

    /// <summary>Quay lại cấu hình tốt gần nhất (phiên bản từng được kích hoạt trước bản hiện tại).</summary>
    public async Task<SourceAdminDto> RollbackAsync(Guid id, Guid userId, CancellationToken ct)
    {
        var s = await db.Set<GrocerySource>().FirstOrDefaultAsync(x => x.Id == id, ct) ?? throw AppException.NotFound("Không tìm thấy nguồn");
        var prev = await db.Set<GrocerySourceVersion>().Where(v => v.SourceId == id && v.Status == "retired" && v.ActivatedAt != null && v.Version != s.ActiveConfigVersion)
            .OrderByDescending(v => v.ActivatedAt).FirstOrDefaultAsync(ct) ?? throw new AppException(ErrorCodes.Conflict, "Không có cấu hình tốt trước đó để quay lại", 409);
        var cfg = SourceConfigValidator.Parse(prev.ConfigJson) ?? throw new AppException(ErrorCodes.Conflict, "Cấu hình cũ không đọc được", 409);
        await ActivateCoreAsync(s, prev, cfg, userId, ct);
        return await GetAsync(id, ct);
    }

    private async Task ActivateCoreAsync(GrocerySource s, GrocerySourceVersion v, SourceConfigDoc cfg, Guid userId, CancellationToken ct)
    {
        var now = clock.GetUtcNow();
        var old = s.ActiveConfigVersion;
        await db.Set<GrocerySourceVersion>().Where(x => x.SourceId == s.Id && x.Status == "active")
            .ExecuteUpdateAsync(u => u.SetProperty(x => x.Status, "retired").SetProperty(x => x.UpdatedAt, now), ct);
        v.Status = "active";
        v.ActivatedBy = userId;
        v.ActivatedAt = now;
        s.ActiveConfigVersion = v.Version;
        s.AdapterKey = v.AdapterKey;
        s.AllowedHosts = cfg.Host;
        s.ScheduleTime = cfg.ScheduleTime;
        s.MinDelaySeconds = Math.Max(5, cfg.MinDelaySeconds);
        await db.SaveChangesAsync(ct);
        // Lượt crawl đang chờ của phiên bản cũ: huỷ (lượt đang chạy tự dừng trước lần ghi kế tiếp)
        if (old != v.Version)
            await db.Set<GroceryJob>().Where(j => j.SourceId == s.Id && j.Kind == "crawl" && j.Status == JobStatus.Queued && j.ConfigVersion != v.Version)
                .ExecuteUpdateAsync(u => u.SetProperty(j => j.Status, JobStatus.Canceled).SetProperty(j => j.ErrorCode, Err.ConfigChanged)
                    .SetProperty(j => j.FinishedAt, now).SetProperty(j => j.UpdatedAt, now), ct);
    }

    /// <summary>"Chạy ngay": xếp một lượt crawl cho mỗi chi nhánh của cấu hình đang chạy (202). Bấm lặp trả lượt đang chờ / đang chạy.</summary>
    public async Task<RunAcceptedDto> RunNowAsync(Guid id, Guid userId, CancellationToken ct)
    {
        var s = await db.Set<GrocerySource>().AsNoTracking().FirstOrDefaultAsync(x => x.Id == id, ct) ?? throw AppException.NotFound("Không tìm thấy nguồn");
        if (!s.CollectEnabled) throw new AppException(ErrorCodes.Conflict, "Nguồn đang tắt thu thập", 409);
        if (s.PausedUntil is { } pu && pu > clock.GetUtcNow()) throw new AppException(ErrorCodes.Conflict, $"Nguồn đang tạm dừng ({s.PauseReason}) — bấm Tiếp tục trước", 409);
        var v = await db.Set<GrocerySourceVersion>().AsNoTracking().FirstOrDefaultAsync(x => x.SourceId == id && x.Version == s.ActiveConfigVersion, ct)
            ?? throw new AppException(ErrorCodes.Conflict, "Nguồn chưa có cấu hình đang chạy", 409);
        var cfg = SourceConfigValidator.Parse(v.ConfigJson) ?? throw new AppException(ErrorCodes.Conflict, "Cấu hình đang chạy không đọc được", 409);
        var ids = new List<Guid>();
        var created = false;
        foreach (var st in cfg.Stores)
        {
            var r = await queue.EnqueueAsync(s.Id, st.Code, $"manual:{clock.GetUtcNow():yyyyMMddHHmm}", "manual", userId, null, false, ct, "crawl", v.Version);
            ids.Add(r.JobId);
            created |= r.Created;
        }
        var online = await WorkerOnlineAsync(ct);
        return new RunAcceptedDto(ids, created, online, Msg(created, online, "Đã xếp lượt thu thập"));
    }

    private static string Msg(bool created, bool online, string ok) =>
        (created ? ok : "Đã có lượt đang chờ / đang chạy — không tạo thêm") + (online ? "" : ". Worker đang NGỪNG chạy: lượt sẽ chờ tới khi worker hoạt động");

    public async Task<List<JobDto>> JobsAsync(Guid? sourceId, int take, CancellationToken ct)
    {
        var q = from j in db.Set<GroceryJob>().AsNoTracking() join s in db.Set<GrocerySource>() on j.SourceId equals s.Id
            where sourceId == null || j.SourceId == sourceId orderby j.CreatedAt descending select new { j, s.Key };
        var rows = await q.Take(Math.Clamp(take, 1, 200)).ToListAsync(ct);
        return rows.Select(x => ToJob(x.j, x.Key, false)).ToList();
    }

    public async Task<JobDto> JobAsync(Guid id, CancellationToken ct)
    {
        var x = await (from j in db.Set<GroceryJob>().AsNoTracking() join s in db.Set<GrocerySource>() on j.SourceId equals s.Id where j.Id == id select new { j, s.Key })
            .FirstOrDefaultAsync(ct) ?? throw AppException.NotFound("Không tìm thấy lượt");
        return ToJob(x.j, x.Key, true);
    }

    private static JobDto ToJob(GroceryJob j, string key, bool report) => new(j.Id, j.SourceId, key, j.Kind, j.ScopeKey, j.RunKey, j.Trigger, j.Status, j.ConfigVersion,
        j.Checkpoint, j.UrlCount, j.ReadCount, j.OkCount, j.FailedCount, j.SkippedCount, j.Attempts, j.ErrorCode, j.CreatedAt, j.StartedAt, j.FinishedAt, j.HeartbeatAt,
        j.ParserVersion, j.IsTest, report && j.ReportJson is { } r ? JsonDocument.Parse(r).RootElement.Clone() : null);

    public async Task<List<IssueDto>> IssuesAsync(Guid? sourceId, Guid? jobId, int take, CancellationToken ct)
        => await (from i in db.Set<GroceryIssue>().AsNoTracking() join s in db.Set<GrocerySource>() on i.SourceId equals s.Id
                where (sourceId == null || i.SourceId == sourceId) && (jobId == null || i.JobId == jobId)
                orderby i.OccurredAt descending
                select new IssueDto(i.Id, i.JobId, s.Key, i.Url, i.Code, i.Detail, i.OccurredAt)).Take(Math.Clamp(take, 1, 500)).ToListAsync(ct);

    public async Task<List<ListingAdminDto>> ListingsAsync(string? match, Guid? sourceId, int take, CancellationToken ct)
        => await (from l in db.Set<GroceryListing>().AsNoTracking() join s in db.Set<GrocerySource>() on l.SourceId equals s.Id
                join p in db.Set<GroceryProduct>() on l.ProductId equals p.Id into pj from p in pj.DefaultIfEmpty()
                where (match == null || l.MatchStatus == match) && (sourceId == null || l.SourceId == sourceId)
                orderby l.UpdatedAt descending
                select new ListingAdminDto(l.Id, s.Key, l.SourceSku, l.Variant, l.Name, l.Brand, l.PackQuantity, l.PackUnit, l.IsWeighed, l.MatchStatus, p == null ? null : p.Key, l.Url, l.IsTest))
            .Take(Math.Clamp(take, 1, 500)).ToListAsync(ct);

    /// <summary>Duyệt ghép SKU: productKey = null + reject → không dùng cho giỏ. Quy cách nhập tay (packQuantity / packUnit) khi trang không ghi rõ.</summary>
    public async Task<ListingAdminDto> MatchListingAsync(Guid id, string? productKey, bool reject, decimal? packQuantity, string? packUnit, CancellationToken ct)
    {
        var l = await db.Set<GroceryListing>().FirstOrDefaultAsync(x => x.Id == id, ct) ?? throw AppException.NotFound("Không tìm thấy sản phẩm");
        if (reject) { l.MatchStatus = "rejected"; l.ProductId = null; }
        else
        {
            var p = await db.Set<GroceryProduct>().FirstOrDefaultAsync(x => x.Key == productKey, ct) ?? throw new AppException(ErrorCodes.Validation, "Nguyên liệu không tồn tại");
            l.ProductId = p.Id;
            l.MatchStatus = "confirmed";
            if (packQuantity is { } q)
            {
                if (q <= 0 || q > 1_000_000 || packUnit != p.BaseUnit) throw new AppException(ErrorCodes.Validation, $"Quy cách phải > 0 và theo đơn vị {p.BaseUnit}");
                l.PackQuantity = q;
                l.PackUnit = packUnit;
            }
        }
        await db.SaveChangesAsync(ct);
        return (await ListingsAsync(null, null, 500, ct)).First(x => x.Id == id);
    }

    public async Task<List<PendingOfferDto>> PendingAsync(CancellationToken ct)
        => await (from o in db.Set<GroceryOffer>().AsNoTracking() join l in db.Set<GroceryListing>() on o.ListingId equals l.Id
                join st in db.Set<GroceryStore>() on o.StoreId equals st.Id join s in db.Set<GrocerySource>() on st.SourceId equals s.Id
                where o.PendingPriceVnd != null orderby o.PendingAt descending
                select new PendingOfferDto(o.Id, s.Key, st.Name, l.Name, o.PriceVnd, o.PendingPriceVnd!.Value, o.PendingReason, o.PendingAt, l.Url)).Take(200).ToListAsync(ct);

    /// <summary>Duyệt giá nghi bất thường: chấp nhận → thành giá hiện hành + 1 dòng lịch sử; từ chối → bỏ, giữ giá cũ.</summary>
    public async Task ReviewOfferAsync(Guid offerId, bool approve, Guid userId, CancellationToken ct)
    {
        var o = await db.Set<GroceryOffer>().FirstOrDefaultAsync(x => x.Id == offerId, ct) ?? throw AppException.NotFound("Không tìm thấy giá");
        if (o.PendingPriceVnd is not { } np) throw new AppException(ErrorCodes.Conflict, "Giá này không còn chờ duyệt", 409);
        var now = clock.GetUtcNow();
        if (approve)
        {
            o.PriceVnd = np;
            o.ObservedAt = o.PendingAt ?? now;
            o.ConfirmedAt = o.PendingAt ?? now;
            db.Set<GroceryPriceHistory>().Add(new GroceryPriceHistory
            {
                Id = Guid.CreateVersion7(), OfferId = o.Id, PriceVnd = np, ListPriceVnd = o.ListPriceVnd, Availability = o.Availability, Conditions = o.Conditions,
                ObservedAt = o.ObservedAt, RunKey = $"review:{userId:N}:{now:yyyyMMddHHmmss}",
            });
        }
        o.PendingPriceVnd = null; o.PendingReason = null; o.PendingAt = null;
        await db.SaveChangesAsync(ct);
    }

    private static string? UrlError(string? url)
    {
        if (string.IsNullOrEmpty(url)) return null;
        return url.Length <= 300 && Uri.TryCreate(url, UriKind.Absolute, out var u) && u.Scheme == "https" ? null : "Phải là URL https (≤ 300 ký tự)";
    }
}
