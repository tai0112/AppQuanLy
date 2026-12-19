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
    SourceVersionDto? Latest, IReadOnlyList<SourceVersionDto>? Versions, int Schema = 1, string? Mode = null, string? Host = null, string? HostStatus = null,
    int Targets = 0, SourceEstimateDto? Estimate = null, IReadOnlyList<string>? Warnings = null, int? MaxPriceAgeHours = null, bool ImagesCollect = false,
    bool ImagesDisplay = false);

/// <summary>Ước tính vận hành (schema 2): đủ làm mới toàn bộ mục tiêu trước khi giá hết hạn không, ngân sách ngày có đủ không.</summary>
public sealed record SourceEstimateDto(int Stores, int Targets, int DueNow, int PerRun, int RunsPerDay, int PagesPerDay, int RequestBudget, double DaysToRefreshAll,
    double HoursOfFetchingPerDay, int MaxPriceAgeHours, DateTimeOffset? NextDiscoverUtc, DateTimeOffset? NextRefreshUtc);

public sealed record JobDto(Guid Id, Guid SourceId, string SourceKey, string Kind, string ScopeKey, string RunKey, string Trigger, string Status, int? ConfigVersion,
    int Checkpoint, int UrlCount, int ReadCount, int OkCount, int FailedCount, int SkippedCount, int Attempts, string? ErrorCode, DateTimeOffset CreatedAt,
    DateTimeOffset? StartedAt, DateTimeOffset? FinishedAt, DateTimeOffset? HeartbeatAt, string? ParserVersion, bool IsTest, JsonElement? Report,
    DateTimeOffset? CancelRequestedAt = null);

public sealed record IssueDto(Guid Id, Guid? JobId, string SourceKey, string? Url, string Code, string? Detail, DateTimeOffset OccurredAt);
public sealed record WorkerDto(string InstanceId, string HostName, string? Version, string? Os, string Mode, DateTimeOffset StartedAt, DateTimeOffset HeartbeatAt, bool Online,
    CapabilitiesDto? Capabilities = null);
public sealed record AdminOverviewDto(IReadOnlyList<SourceAdminDto> Sources, IReadOnlyList<WorkerDto> Workers, bool WorkerOnline, IReadOnlyList<string> ApprovedHosts,
    IReadOnlyList<string> Adapters, CapabilitiesDto? Capabilities = null);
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
    public string? Reason { get; set; }
}

public sealed class ActivateRequest
{
    /// <summary>Chế độ có giá: quản trị xác nhận đã đối chiếu mẫu giá (bắt buộc).</summary>
    public bool ConfirmPrices { get; set; }
    public string? Reason { get; set; }
}

public sealed class PreviewRequest
{
    public string? Scope { get; set; }
    public int? Sample { get; set; }
    public string? RequestKey { get; set; }
}

public sealed class RunRequestDto
{
    /// <summary>crawl (schema 1) / refresh / discover (schema 2). Mặc định: refresh, hoặc discover khi chưa có mục tiêu.</summary>
    public string? Kind { get; set; }
    public string? RequestKey { get; set; }
}

public sealed class PatchSourceRequest
{
    /// <summary>Phiên bản mới nhất người sửa đang xem — khác phiên bản mới nhất trong SQL → 409 (hai quản trị viên cùng sửa).</summary>
    public int? BaseVersion { get; set; }
    public bool Pause { get; set; }
    public string? Reason { get; set; }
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

    /// <summary>Quyền vận hành: cho worker tải ảnh (mặc định tắt).</summary>
    public bool? ImagesCollect { get; set; }

    /// <summary>Quyền công bố: cho app hiện ảnh đã duyệt (tách riêng hiện giá).</summary>
    public bool? ImagesDisplay { get; set; }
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
    private GroceryHostPolicyService? _hosts;
    private GroceryHostPolicyService Hosts => _hosts ??= new GroceryHostPolicyService(db, options, clock);
    public static readonly DateTimeOffset ManualPause = new(9000, 1, 1, 0, 0, 0, TimeSpan.Zero);
    private static readonly string[] CollectStatuses = ["pilot", "approved", "blocked", "js_required", "manual_only"];
    private static readonly string[] DisplayStatuses = ["unverified", "approved", "denied"];

    public async Task<AdminOverviewDto> OverviewAsync(CancellationToken ct)
    {
        var sources = await db.Set<GrocerySource>().AsNoTracking().OrderBy(s => s.Name).ToListAsync(ct);
        var list = new List<SourceAdminDto>();
        foreach (var s in sources) list.Add(await BuildAsync(s, false, ct));
        var workers = await WorkersAsync(ct);
        return new AdminOverviewDto(list, workers, workers.Any(w => w.Online), await Hosts.ApprovedHostsAsync(ct), SourceConfigValidator.AllAdapters,
            GroceryV3.Capabilities(SourceConfigValidator.AllAdapters.Where(a => a != "csv-manual")));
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
        var latestCfg = versions.Count > 0 ? SourceConfigValidator.Parse((versions.FirstOrDefault(v => v.Version == s.ActiveConfigVersion) ?? versions[0]).ConfigJson) : null;
        var host = latestCfg?.Host is { Length: > 0 } h ? h.ToLowerInvariant() : s.AllowedHosts;
        var hostStatus = host is null ? null : await Hosts.StatusAsync(host, ct) ?? "none";
        var targets = s.ActiveConfigVersion is { } av ? await db.Set<GroceryCrawlTarget>().CountAsync(t => t.SourceId == s.Id && t.ConfigVersion == av && t.Status == "active", ct) : 0;
        var warnings = new List<string>();
        SourceEstimateDto? estimate = null;
        var activeCfg = versions.FirstOrDefault(v => v.Version == s.ActiveConfigVersion) is { } actv ? SourceConfigValidator.Parse(actv.ConfigJson) : null;
        if (activeCfg is { IsV2: true }) estimate = await EstimateAsync(s, activeCfg, warnings, ct);
        if (s.AdapterKey != "csv-manual" && hostStatus is not null and not "approved") warnings.Add($"Miền {host} đang ở trạng thái '{hostStatus}' — worker sẽ không tải");
        if (s.PausedUntil is { } pu && pu > now) warnings.Add(pu >= ManualPause ? "Nguồn đang tạm dừng thủ công" : $"Nguồn tạm dừng tới {pu:u} ({s.PauseReason})");
        if (!await WorkerOnlineAsync(ct) && s.CollectEnabled) warnings.Add("Worker đang offline — lượt sẽ chờ tới khi worker chạy");
        var latestAdapter = versions.FirstOrDefault()?.AdapterKey;
        if (latestAdapter is not null && latestAdapter != "csv-manual" && !await WorkerSupportsAsync(latestAdapter, latestCfg?.Schema ?? 1, ct))
            warnings.Add($"Worker đang chạy chưa hỗ trợ bộ đọc '{latestAdapter}' / schema {latestCfg?.Schema} — cập nhật worker");
        return new SourceAdminDto(s.Id, s.Key, s.Name, s.AdapterKey, s.ActiveConfigVersion, s.ActiveConfigVersion is null && s.AdapterKey != "csv-manual",
            s.HomeUrl, s.TermsUrl, s.CollectEnabled, s.DisplayEnabled, s.CollectStatus, s.DisplayStatus, s.EvidenceNote, s.CheckedAt, s.ScheduleEnabled, s.ScheduleTime, next,
            s.PausedUntil, s.PauseReason, s.LastRunAt, s.LastSuccessAt, s.LastErrorCode, s.ParserVersion,
            await listings.CountAsync(ct), await listings.CountAsync(l => l.ProductId != null && l.MatchStatus != "rejected", ct),
            await usable.CountAsync(ct), await offers.CountAsync(o => o.PendingPriceVnd != null, ct), await stores.CountAsync(ct),
            await db.Set<GroceryIssue>().CountAsync(i => i.SourceId == s.Id && i.OccurredAt >= since, ct),
            versions.Select(ToDto).FirstOrDefault(), withVersions ? versions.Select(ToDto).ToList() : null, latestCfg?.Schema ?? 1, latestCfg?.Mode, host, hostStatus, targets,
            estimate, warnings, s.MaxPriceAgeHours, s.ImagesCollect, s.ImagesDisplay);
    }

    /// <summary>Ước tính: số trang mỗi ngày, số ngày để làm mới toàn bộ mục tiêu, so với thời hạn giá và ngân sách miền → cảnh báo.</summary>
    private async Task<SourceEstimateDto> EstimateAsync(GrocerySource s, SourceConfigDoc cfg, List<string> warnings, CancellationToken ct)
    {
        var now = clock.GetUtcNow();
        var targets = await db.Set<GroceryCrawlTarget>().Where(t => t.SourceId == s.Id && t.ConfigVersion == s.ActiveConfigVersion && t.Status == "active").CountAsync(ct);
        var due = await db.Set<GroceryCrawlTarget>().Where(t => t.SourceId == s.Id && t.ConfigVersion == s.ActiveConfigVersion && t.Status == "active" && t.NextDueAt <= now).CountAsync(ct);
        var stores = Math.Max(1, cfg.Stores.Count);
        var perRun = cfg.Limits?.MaxDetailPagesPerRun ?? 200;
        var runs = Math.Clamp(cfg.Schedule?.RefreshRunsPerDay ?? 1, 1, 24);
        var discPages = cfg.Discovery?.Type is null or GroceryV3.Discovery.List ? 0 : (cfg.Discovery?.MaxIndexPagesPerRun ?? 30) / Math.Max(1, cfg.Schedule?.DiscoverEveryDays ?? 1);
        var pagesPerDay = perRun * runs * stores + discPages * stores;
        var hostPolicy = await db.Set<GroceryHostPolicy>().AsNoTracking().FirstOrDefaultAsync(p => p.Host == cfg.Host.ToLowerInvariant(), ct);
        var budget = Math.Min(cfg.Limits?.MaxRequestsPerDay ?? 600, hostPolicy?.MaxRequestsPerDay ?? int.MaxValue);
        var perStore = targets / (double)stores;
        var days = perStore == 0 ? 0 : Math.Ceiling(perStore / Math.Max(1, perRun * runs));
        var delay = Math.Max(cfg.Limits?.MinDelaySeconds ?? 5, hostPolicy?.MinDelaySeconds ?? 5);
        var hours = Math.Min(pagesPerDay, budget) * delay / 3600.0;
        var maxAge = cfg.Quality?.MaxPriceAgeHours ?? 36;
        if (days * 24 > maxAge) warnings.Add($"Cần khoảng {days:0} ngày để làm mới {targets} mục tiêu nhưng giá hết hạn sau {maxAge} giờ — tăng số trang mỗi lượt / số lượt mỗi ngày hoặc thời hạn giá");
        if (pagesPerDay > budget) warnings.Add($"Kế hoạch cần ~{pagesPerDay} yêu cầu/ngày, vượt ngân sách {budget} (nguồn / miền) — lượt sẽ bị hoãn khi hết ngân sách");
        if (hours > 20) warnings.Add($"Với giãn cách {delay}s, một ngày cần ~{hours:0.#} giờ tải — không kịp trong ngày");
        DateTimeOffset? nextDisc = cfg.Discovery?.Type is null or GroceryV3.Discovery.List || !s.CollectEnabled || !s.ScheduleEnabled ? null
            : TimeOnly.TryParseExact(cfg.Schedule?.DiscoverAt, "HH:mm", out _) ? GroceryJobQueue.NextScheduledUtc(cfg.Schedule!.DiscoverAt, now) : null;
        DateTimeOffset? nextRefresh = !s.CollectEnabled || !s.ScheduleEnabled ? null
            : TimeOnly.TryParseExact(cfg.Schedule?.RefreshAt, "HH:mm", out _) ? GroceryJobQueue.NextScheduledUtc(cfg.Schedule!.RefreshAt, now) : null;
        return new SourceEstimateDto(stores, targets, due, perRun, runs, pagesPerDay, budget, days, Math.Round(hours, 1), maxAge, nextDisc, nextRefresh);
    }

    /// <summary>Worker đang chạy có hỗ trợ bộ đọc / schema không (theo khả năng worker ghi ở nhịp sống). Không có worker → coi như chưa biết (true).</summary>
    private async Task<bool> WorkerSupportsAsync(string adapter, int schema, CancellationToken ct)
    {
        var limit = clock.GetUtcNow().AddMinutes(-Opt.WorkerOfflineMinutes);
        var caps = await db.Set<GroceryWorker>().AsNoTracking().Where(w => w.HeartbeatAt >= limit && w.Mode == "loop").Select(w => w.CapabilitiesJson).ToListAsync(ct);
        if (caps.Count == 0) return true;
        foreach (var c in caps)
        {
            if (c is null) { if (schema == 1 && SourceConfigValidator.CrawlAdapters.Contains(adapter)) return true; continue; }
            try
            {
                var d = JsonSerializer.Deserialize<CapabilitiesDto>(c, SourceConfigValidator.Json);
                if (d is not null && d.Adapters.Contains(adapter) && d.Schemas.Contains(schema)) return true;
            }
            catch (JsonException) { }
        }
        return false;
    }

    private static SourceVersionDto ToDto(GrocerySourceVersion v) => new(v.Version, v.AdapterKey, v.Status, v.ConfigHash, SourceConfigValidator.Parse(v.ConfigJson),
        v.TestJobId, v.TestedAt, v.TestSummary, v.CreatedBy, v.CreatedAt, v.ActivatedBy, v.ActivatedAt, v.ChangeNote);

    public async Task<List<WorkerDto>> WorkersAsync(CancellationToken ct)
    {
        var limit = clock.GetUtcNow().AddMinutes(-Opt.WorkerOfflineMinutes);
        return await db.Set<GroceryWorker>().AsNoTracking().OrderByDescending(w => w.HeartbeatAt).Take(10)
            .Select(w => new { w, Online = w.HeartbeatAt >= limit && w.Mode == "loop" }).ToListAsync(ct) is var rows
            ? rows.Select(x => new WorkerDto(x.w.InstanceId, x.w.HostName, x.w.Version, x.w.Os, x.w.Mode, x.w.StartedAt, x.w.HeartbeatAt, x.Online, Caps(x.w.CapabilitiesJson))).ToList()
            : [];
    }

    private async Task<bool> WorkerOnlineAsync(CancellationToken ct)
    {
        var limit = clock.GetUtcNow().AddMinutes(-Opt.WorkerOfflineMinutes);
        return await db.Set<GroceryWorker>().AnyAsync(w => w.HeartbeatAt >= limit && w.Mode == "loop", ct);
    }

    private static CapabilitiesDto? Caps(string? json)
    {
        if (json is null) return null;
        try { return JsonSerializer.Deserialize<CapabilitiesDto>(json, SourceConfigValidator.Json); }
        catch (JsonException) { return null; }
    }

    /// <summary>Kiểm cấu hình theo miền ĐÃ DUYỆT trong SQL (trừ danh sách cấm cấp máy chủ) + phạm vi đường dẫn của miền.</summary>
    private async Task<Dictionary<string, string>> ValidateConfigAsync(string? adapterKey, SourceConfigDoc? cfg, CancellationToken ct)
        => SourceConfigValidator.Validate(adapterKey, cfg, await Hosts.ApprovedHostsAsync(ct), css, await Hosts.PathScopesAsync(ct));

    public async Task<SourceAdminDto> CreateAsync(Guid userId, CreateSourceRequest req, CancellationToken ct)
    {
        // Schema 2: bộ đọc chung theo quy tắc — người dùng không phải chọn / biết tên bộ đọc
        if (req.Config?.IsV2 == true && string.IsNullOrWhiteSpace(req.AdapterKey)) req.AdapterKey = GroceryV3.GenericAdapter;
        var errors = await ValidateConfigAsync(req.AdapterKey, req.Config, ct);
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
            ScheduleEnabled = false, ScheduleTime = req.Config.IsV2 ? req.Config.Schedule!.RefreshAt : req.Config.ScheduleTime,
            MinDelaySeconds = Math.Max(5, req.Config.EffectiveDelaySeconds),
        };
        db.Set<GrocerySource>().Add(src);
        db.Set<GrocerySourceVersion>().Add(NewVersion(src.Id, 1, req.AdapterKey, req.Config, userId, req.ChangeNote ?? "Tạo nháp"));
        GroceryAudit.Add(db, clock.GetUtcNow(), userId, "source.create", src.Id, 1, req.Reason ?? req.ChangeNote,
            new { key, req.AdapterKey, schema = req.Config.Schema, host = req.Config.Host, collect = false, display = false });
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
        var changes = new Dictionary<string, object?>();
        int? newVersion = null;
        if (req.Config is not null || req.AdapterKey is not null || req.ExpandWinMart)
        {
            // Sửa cấu hình = phiên bản nháp MỚI; cấu hình đang chạy giữ nguyên tới khi bản mới chạy thử đạt và được kích hoạt
            var latest = await db.Set<GrocerySourceVersion>().Where(v => v.SourceId == s.Id).MaxAsync(v => (int?)v.Version, ct) ?? 0;
            if (req.BaseVersion is { } bv && bv != latest)
                throw new AppException(ErrorCodes.Conflict, $"Cấu hình vừa được người khác sửa (bản mới nhất v{latest}, bạn đang sửa từ v{bv}) — tải lại rồi sửa tiếp", 409);
            var adapter = req.AdapterKey ?? (req.Config?.IsV2 == true ? GroceryV3.GenericAdapter : s.AdapterKey);
            var cfg = req.Config ?? await LatestConfigAsync(s.Id, ct);
            foreach (var (k, v) in await ValidateConfigAsync(adapter, cfg, ct)) errors[k] = v;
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
                if (!same)
                {
                    db.Set<GrocerySourceVersion>().Add(NewVersion(s.Id, max + 1, adapter, cfg!, userId, req.ChangeNote));
                    newVersion = max + 1;
                    changes["version"] = max + 1;
                }
            }
        }
        if (req.Name is not null) { if (string.IsNullOrWhiteSpace(req.Name) || req.Name.Length > 120) errors["name"] = "Cần tên (≤ 120 ký tự)"; else s.Name = req.Name.Trim(); }
        if (req.CollectStatus is not null) { if (!CollectStatuses.Contains(req.CollectStatus)) errors["collectStatus"] = "Không hợp lệ"; else s.CollectStatus = req.CollectStatus; }
        if (req.DisplayStatus is not null) { if (!DisplayStatuses.Contains(req.DisplayStatus)) errors["displayStatus"] = "Không hợp lệ"; else s.DisplayStatus = req.DisplayStatus; }
        if (req.EvidenceNote is not null) s.EvidenceNote = req.EvidenceNote.Length > 2000 ? req.EvidenceNote[..2000] : req.EvidenceNote;
        if (req.TermsUrl is not null) { if (UrlError(req.TermsUrl) is { } te) errors["termsUrl"] = te; else s.TermsUrl = req.TermsUrl; }
        if (req.ScheduleTime is not null) { if (!TimeOnly.TryParseExact(req.ScheduleTime, "HH:mm", out _)) errors["scheduleTime"] = "Dạng HH:mm"; else s.ScheduleTime = req.ScheduleTime; }
        if (req.ScheduleEnabled is { } se) { s.ScheduleEnabled = se; changes["scheduleEnabled"] = se; }
        if (req.Resume) { s.PausedUntil = null; s.PauseReason = null; changes["resume"] = true; }
        if (req.Pause) { s.PausedUntil = ManualPause; s.PauseReason = "MANUAL"; changes["pause"] = true; }
        if (req.CollectEnabled is { } ce)
        {
            if (ce && s.ActiveConfigVersion is null) errors["collectEnabled"] = "Chưa có cấu hình đã kích hoạt (chạy thử đạt rồi kích hoạt trước)";
            else if (ce && s.AdapterKey == "csv-manual") errors["collectEnabled"] = "Nguồn nhập tay không thu thập tự động";
            else if (ce && s.CollectStatus is "blocked" or "js_required") errors["collectEnabled"] = $"Trạng thái thu thập '{s.CollectStatus}' không cho bật";
            else { s.CollectEnabled = ce; changes["collectEnabled"] = ce; }
        }
        if (req.DisplayEnabled is { } de)
        {
            if (de && s.DisplayStatus != "approved") errors["displayEnabled"] = "Chỉ bật hiển thị khi đã xác minh quyền hiển thị (trạng thái hiển thị = approved)";
            else { s.DisplayEnabled = de; changes["displayEnabled"] = de; }
        }
        if (req.ImagesCollect is { } ic)
        {
            if (ic && s.AdapterKey == "csv-manual") errors["imagesCollect"] = "Nguồn nhập tay không tải ảnh tự động (dùng Tải ảnh lên)";
            else if (ic && s.CollectStatus is "blocked") errors["imagesCollect"] = "Nguồn đang bị chặn thu thập";
            else { s.ImagesCollect = ic; changes["imagesCollect"] = ic; }
        }
        if (req.ImagesDisplay is { } idp)
        {
            if (idp && s.DisplayStatus != "approved") errors["imagesDisplay"] = "Chỉ hiện ảnh khi đã xác minh quyền hiển thị của nguồn (trạng thái hiển thị = approved)";
            else { s.ImagesDisplay = idp; changes["imagesDisplay"] = idp; }
        }
        if (req.Name is not null) changes["name"] = s.Name;
        if (req.CollectStatus is not null) changes["collectStatus"] = s.CollectStatus;
        if (req.DisplayStatus is not null) changes["displayStatus"] = s.DisplayStatus;
        if (req.ScheduleTime is not null) changes["scheduleTime"] = s.ScheduleTime;
        if (errors.Count > 0) throw AppException.Validation(errors, "Cập nhật nguồn chưa hợp lệ");
        var at = clock.GetUtcNow();
        if (changes.Count > 0) GroceryAudit.Add(db, at, userId, newVersion is null ? "source.update" : "version.create", s.Id, newVersion ?? s.ActiveConfigVersion, req.Reason ?? req.ChangeNote, changes);
        if (!s.CollectEnabled || req.Pause)
        {
            // Tắt thu thập / tạm dừng: huỷ lượt đang chờ; lượt đang chạy dừng trước yêu cầu mạng kế tiếp (cổng) và trước lần ghi kế tiếp
            var code = req.Pause ? GroceryV3.Err.SourcePaused : Err.SourceDisabled;
            await db.Set<GroceryJob>().Where(j => j.SourceId == s.Id && (j.Kind == "crawl" || j.Kind == GroceryV3.Kinds.Refresh || j.Kind == GroceryV3.Kinds.Discover) && j.Status == JobStatus.Queued)
                .ExecuteUpdateAsync(u => u.SetProperty(j => j.Status, JobStatus.Canceled).SetProperty(j => j.ErrorCode, code)
                    .SetProperty(j => j.FinishedAt, at).SetProperty(j => j.UpdatedAt, at), ct);
        }
        if (!s.ImagesCollect)
            await db.Set<GroceryJob>().Where(j => j.SourceId == s.Id && j.Kind == GroceryV3.Kinds.Images && j.Status == JobStatus.Queued)
                .ExecuteUpdateAsync(u => u.SetProperty(j => j.Status, JobStatus.Canceled).SetProperty(j => j.ErrorCode, Err.SourceDisabled)
                    .SetProperty(j => j.FinishedAt, at).SetProperty(j => j.UpdatedAt, at), ct);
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
            ChangeNote = $"Nhân bản từ {s.Key} v{v?.Version}", Reason = $"clone:{s.Key}",
        }, ct);
    }

    /// <summary>Chạy thử một phiên bản: xếp job preview (tối đa 10 mặt hàng) cho worker. API không gọi website.</summary>
    public async Task<RunAcceptedDto> PreviewAsync(Guid id, int version, Guid userId, CancellationToken ct, PreviewRequest? input = null)
    {
        var s = await db.Set<GrocerySource>().AsNoTracking().FirstOrDefaultAsync(x => x.Id == id, ct) ?? throw AppException.NotFound("Không tìm thấy nguồn");
        var v = await db.Set<GrocerySourceVersion>().FirstOrDefaultAsync(x => x.SourceId == id && x.Version == version, ct) ?? throw AppException.NotFound("Không có phiên bản này");
        if (v.AdapterKey == "csv-manual") throw new AppException(ErrorCodes.Validation, "Nguồn nhập tay không có gì để chạy thử");
        var cfg = SourceConfigValidator.Parse(v.ConfigJson);
        var errors = await ValidateConfigAsync(v.AdapterKey, cfg, ct);
        if (errors.Count > 0) throw AppException.Validation(errors, "Phiên bản này không còn hợp lệ (miền / selector) — sửa thành bản mới");
        var scope = input?.Scope is { } sc && cfg!.Stores.Any(x => x.Code == sc) ? sc : cfg!.Stores[0].Code;
        var r = await queue.EnqueueAsync(s.Id, scope, RunKey(input?.RequestKey, $"preview:v{version}"), "manual", userId, GroceryJobExecutor.PreviewMaxItems,
            false, ct, "preview", version, input is null ? null : JsonSerializer.Serialize(new { scope, input.Sample }, SourceConfigValidator.Json));
        if (r.Created && v.Status is "draft" or "failed" or "passed")
        {
            v.Status = "testing";
            v.TestJobId = r.JobId;
        }
        if (r.Created) GroceryAudit.Add(db, clock.GetUtcNow(), userId, "version.preview", s.Id, version, null, new { jobId = r.JobId, scope });
        await db.SaveChangesAsync(ct);
        var online = await WorkerOnlineAsync(ct);
        return new RunAcceptedDto([r.JobId], r.Created, online, Msg(r.Created, online, "Đã xếp chạy thử"));
    }

    public async Task<SourceAdminDto> ActivateAsync(Guid id, int version, Guid userId, CancellationToken ct, ActivateRequest? req = null)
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
        await EnsureHostApprovedAsync(cfg, ct);
        if (cfg.IsV2 && !cfg.CatalogOnly && req?.ConfirmPrices != true)
            throw new AppException(ErrorCodes.Conflict, "Chế độ thu thập giá cần xác nhận đã đối chiếu mẫu giá trong báo cáo chạy thử", 409);
        await ActivateCoreAsync(s, v, cfg, userId, ct, "version.activate", req?.Reason);
        return await GetAsync(id, ct);
    }

    /// <summary>Quay lại cấu hình tốt gần nhất (phiên bản từng được kích hoạt trước bản hiện tại).</summary>
    public async Task<SourceAdminDto> RollbackAsync(Guid id, Guid userId, CancellationToken ct, int? toVersion = null)
    {
        var s = await db.Set<GrocerySource>().FirstOrDefaultAsync(x => x.Id == id, ct) ?? throw AppException.NotFound("Không tìm thấy nguồn");
        var prev = await db.Set<GrocerySourceVersion>().Where(v => v.SourceId == id && v.Status == "retired" && v.ActivatedAt != null && v.Version != s.ActiveConfigVersion
                && (toVersion == null || v.Version == toVersion))
            .OrderByDescending(v => v.ActivatedAt).FirstOrDefaultAsync(ct) ?? throw new AppException(ErrorCodes.Conflict, "Không có cấu hình tốt trước đó để quay lại", 409);
        var cfg = SourceConfigValidator.Parse(prev.ConfigJson) ?? throw new AppException(ErrorCodes.Conflict, "Cấu hình cũ không đọc được", 409);
        // Khôi phục không được bỏ qua chính sách miền vừa thu hồi
        await EnsureHostApprovedAsync(cfg, ct);
        await ActivateCoreAsync(s, prev, cfg, userId, ct, "source.rollback", null);
        return await GetAsync(id, ct);
    }

    private async Task EnsureHostApprovedAsync(SourceConfigDoc cfg, CancellationToken ct)
    {
        if (string.IsNullOrEmpty(cfg.Host)) return; // nguồn nhập tay
        var st = await Hosts.StatusAsync(cfg.Host.ToLowerInvariant(), ct);
        if (st != GroceryHostPolicyService.Approved)
            throw new AppException(ErrorCodes.Conflict, $"Miền {cfg.Host} đang '{st ?? "chưa gửi duyệt"}' — duyệt lại miền trước khi kích hoạt / khôi phục", 409);
    }

    private async Task ActivateCoreAsync(GrocerySource s, GrocerySourceVersion v, SourceConfigDoc cfg, Guid userId, CancellationToken ct, string action = "version.activate",
        string? reason = null)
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
        s.ScheduleTime = cfg.IsV2 ? cfg.Schedule?.RefreshAt ?? "05:30" : cfg.ScheduleTime;
        s.MinDelaySeconds = Math.Max(5, cfg.EffectiveDelaySeconds);
        s.MaxPriceAgeHours = cfg.IsV2 ? cfg.Quality?.MaxPriceAgeHours : null;
        GroceryAudit.Add(db, now, userId, action, s.Id, v.Version, reason, new { from = old, to = v.Version, v.ConfigHash, mode = cfg.Mode, confirmPrices = cfg.IsV2 && !cfg.CatalogOnly });
        await db.SaveChangesAsync(ct);
        if (cfg.IsV2) await SeedListTargetsAsync(s.Id, v.Version, cfg, ct);
        // Lượt crawl đang chờ của phiên bản cũ: huỷ (lượt đang chạy tự dừng trước lần ghi kế tiếp)
        if (old != v.Version)
            await db.Set<GroceryJob>().Where(j => j.SourceId == s.Id && (j.Kind == "crawl" || j.Kind == GroceryV3.Kinds.Refresh || j.Kind == GroceryV3.Kinds.Discover)
                    && j.Status == JobStatus.Queued && j.ConfigVersion != v.Version)
                .ExecuteUpdateAsync(u => u.SetProperty(j => j.Status, JobStatus.Canceled).SetProperty(j => j.ErrorCode, Err.ConfigChanged)
                    .SetProperty(j => j.FinishedAt, now).SetProperty(j => j.UpdatedAt, now), ct);
    }

    /// <summary>"Chạy ngay": xếp một lượt crawl cho mỗi chi nhánh của cấu hình đang chạy (202). Bấm lặp trả lượt đang chờ / đang chạy.</summary>
    /// <summary>Danh sách URL cố định (discovery.type = list): ghi thẳng thành mục tiêu khi kích hoạt — không cần tải trang.</summary>
    private async Task SeedListTargetsAsync(Guid sourceId, int version, SourceConfigDoc cfg, CancellationToken ct)
    {
        if (cfg.Discovery is not { Type: GroceryV3.Discovery.List } d) return;
        var kind = cfg.Extract?.From == GroceryV3.ExtractFrom.List ? "page" : "product";
        var now = clock.GetUtcNow();
        foreach (var st in cfg.Stores)
        {
            var have = (await db.Set<GroceryCrawlTarget>().Where(t => t.SourceId == sourceId && t.ScopeKey == st.Code && t.ConfigVersion == version)
                .Select(t => t.UrlHash).ToListAsync(ct)).ToHashSet(StringComparer.Ordinal);
            foreach (var seed in d.Seeds)
            {
                if (UrlCanon.Normalize(null, cfg.UrlFor(seed, st).ToString(), cfg.Host, d.DropParams) is not { } u) continue;
                var h = UrlCanon.Hash(u);
                if (!have.Add(h)) continue;
                db.Set<GroceryCrawlTarget>().Add(new GroceryCrawlTarget
                {
                    Id = Guid.CreateVersion7(), SourceId = sourceId, ScopeKey = st.Code, ConfigVersion = version, TargetKind = kind, Url = u, UrlHash = h,
                    Status = "active", FirstSeenAt = now, LastSeenAt = now, NextDueAt = now,
                });
            }
        }
        await db.SaveChangesAsync(ct);
    }

    private static string RunKey(string? requestKey, string prefix)
    {
        if (requestKey is null) return $"{prefix}:{Guid.CreateVersion7():N}"[..Math.Min(80, prefix.Length + 33)];
        if (!System.Text.RegularExpressions.Regex.IsMatch(requestKey, "^[A-Za-z0-9-]{8,40}$")) throw AppException.Validation(new Dictionary<string, string> { ["requestKey"] = "8–40 ký tự chữ, số, -" }, "Khoá yêu cầu không hợp lệ");
        return $"req:{requestKey}";
    }

    public async Task<RunAcceptedDto> RunNowAsync(Guid id, Guid userId, CancellationToken ct, RunRequestDto? input = null)
    {
        var s = await db.Set<GrocerySource>().AsNoTracking().FirstOrDefaultAsync(x => x.Id == id, ct) ?? throw AppException.NotFound("Không tìm thấy nguồn");
        if (!s.CollectEnabled) throw new AppException(ErrorCodes.Conflict, "Nguồn đang tắt thu thập", 409);
        if (s.PausedUntil is { } pu && pu > clock.GetUtcNow()) throw new AppException(ErrorCodes.Conflict, $"Nguồn đang tạm dừng ({s.PauseReason}) — bấm Tiếp tục trước", 409);
        var v = await db.Set<GrocerySourceVersion>().AsNoTracking().FirstOrDefaultAsync(x => x.SourceId == id && x.Version == s.ActiveConfigVersion, ct)
            ?? throw new AppException(ErrorCodes.Conflict, "Nguồn chưa có cấu hình đang chạy", 409);
        var cfg = SourceConfigValidator.Parse(v.ConfigJson) ?? throw new AppException(ErrorCodes.Conflict, "Cấu hình đang chạy không đọc được", 409);
        await EnsureHostApprovedAsync(cfg, ct);
        var ids = new List<Guid>();
        var created = false;
        foreach (var st in cfg.Stores)
        {
            var kind = GroceryV3.Kinds.Crawl;
            if (cfg.IsV2)
            {
                var hasTargets = await db.Set<GroceryCrawlTarget>().AnyAsync(t => t.SourceId == s.Id && t.ScopeKey == st.Code && t.ConfigVersion == v.Version, ct);
                kind = input?.Kind is GroceryV3.Kinds.Discover || !hasTargets ? GroceryV3.Kinds.Discover : GroceryV3.Kinds.Refresh;
                if (kind == GroceryV3.Kinds.Discover && cfg.Discovery?.Type == GroceryV3.Discovery.List) { await SeedListTargetsAsync(s.Id, v.Version, cfg, ct); kind = GroceryV3.Kinds.Refresh; }
            }
            var key = input?.RequestKey is { } rk ? RunKey(rk, "manual") + (cfg.Stores.Count > 1 ? ":" + st.Code : "")
                : $"manual:{kind}:{clock.GetUtcNow():yyyyMMddHHmm}";
            var r = await queue.EnqueueAsync(s.Id, st.Code, key.Length > 80 ? key[..80] : key, "manual", userId, null, false, ct, kind, v.Version);
            ids.Add(r.JobId);
            created |= r.Created;
        }
        if (created) { GroceryAudit.Add(db, clock.GetUtcNow(), userId, "run.enqueue", s.Id, v.Version, null, new { jobs = ids, input?.Kind }); await db.SaveChangesAsync(ct); }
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
        j.ParserVersion, j.IsTest, report && j.ReportJson is { } r ? JsonDocument.Parse(r).RootElement.Clone() : null, j.CancelRequestedAt);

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
        var srcId = await (from st in db.Set<GroceryStore>() where st.Id == o.StoreId select (Guid?)st.SourceId).FirstOrDefaultAsync(ct);
        GroceryAudit.Add(db, now, userId, approve ? "offer.approve" : "offer.reject", srcId, null, null, new { offerId, price = np });
        await db.SaveChangesAsync(ct);
    }

    // ───────────────────────────── V3: khảo sát, xem thử tìm liên kết, mục tiêu, huỷ ─────────────────────────────

    public sealed class InspectRequest
    {
        public List<string> Urls { get; set; } = [];
        public string? RequestKey { get; set; }
    }

    /// <summary>Khảo sát URL mẫu: API chỉ xếp lượt (worker tải). URL phải là https trên miền đã duyệt của nguồn — không nhận URL tuỳ ý ngoài miền.</summary>
    public async Task<RunAcceptedDto> InspectAsync(Guid id, Guid userId, InspectRequest req, CancellationToken ct)
    {
        var s = await db.Set<GrocerySource>().AsNoTracking().FirstOrDefaultAsync(x => x.Id == id, ct) ?? throw AppException.NotFound("Không tìm thấy nguồn");
        var cfg = await LatestConfigAsync(s.Id, ct);
        var host = (cfg?.Host is { Length: > 0 } h ? h : s.AllowedHosts ?? "").ToLowerInvariant();
        var errors = new Dictionary<string, string>();
        if (req.Urls.Count is 0 or > GroceryV3Executor.InspectMaxUrls) errors["urls"] = $"Nhập 1–{GroceryV3Executor.InspectMaxUrls} URL mẫu";
        var clean = new List<string>();
        for (var i = 0; i < Math.Min(req.Urls.Count, GroceryV3Executor.InspectMaxUrls); i++)
        {
            var u = UrlCanon.Normalize(null, req.Urls[i], host);
            if (u is null) errors[$"urls[{i}]"] = $"Phải là URL https trên miền {host}";
            else clean.Add(u);
        }
        if (errors.Count > 0) throw AppException.Validation(errors, "URL mẫu chưa hợp lệ");
        await EnsureHostApprovedAsync(new SourceConfigDoc { Host = host }, ct);
        var r = await queue.EnqueueAsync(s.Id, "inspect", RunKey(req.RequestKey, "inspect"), "manual", userId, null, false, ct, GroceryV3.Kinds.Inspect, null,
            JsonSerializer.Serialize(new { urls = clean }, SourceConfigValidator.Json));
        if (r.Created) { GroceryAudit.Add(db, clock.GetUtcNow(), userId, "source.inspect", s.Id, null, null, new { urls = clean, jobId = r.JobId }); await db.SaveChangesAsync(ct); }
        var online = await WorkerOnlineAsync(ct);
        return new RunAcceptedDto([r.JobId], r.Created, online, Msg(r.Created, online, "Đã xếp khảo sát"));
    }

    public async Task<RunAcceptedDto> DiscoverPreviewAsync(Guid id, int version, Guid userId, PreviewRequest? req, CancellationToken ct)
    {
        var s = await db.Set<GrocerySource>().AsNoTracking().FirstOrDefaultAsync(x => x.Id == id, ct) ?? throw AppException.NotFound("Không tìm thấy nguồn");
        var v = await db.Set<GrocerySourceVersion>().AsNoTracking().FirstOrDefaultAsync(x => x.SourceId == id && x.Version == version, ct) ?? throw AppException.NotFound("Không có phiên bản này");
        var cfg = SourceConfigValidator.Parse(v.ConfigJson);
        if (cfg is not { IsV2: true }) throw new AppException(ErrorCodes.Validation, "Xem thử tìm liên kết cần cấu hình schema 2");
        var errors = await ValidateConfigAsync(v.AdapterKey, cfg, ct);
        if (errors.Count > 0) throw AppException.Validation(errors, "Phiên bản này không còn hợp lệ — sửa thành bản mới");
        var scope = req?.Scope is { } sc && cfg.Stores.Any(x => x.Code == sc) ? sc : cfg.Stores[0].Code;
        var r = await queue.EnqueueAsync(s.Id, scope, RunKey(req?.RequestKey, $"dprev:v{version}"), "manual", userId, null, false, ct, GroceryV3.Kinds.DiscoverPreview, version);
        if (r.Created) { GroceryAudit.Add(db, clock.GetUtcNow(), userId, "version.discover-preview", s.Id, version, null, new { jobId = r.JobId, scope }); await db.SaveChangesAsync(ct); }
        var online = await WorkerOnlineAsync(ct);
        return new RunAcceptedDto([r.JobId], r.Created, online, Msg(r.Created, online, "Đã xếp xem thử tìm liên kết"));
    }

    public sealed record TargetDto(Guid Id, string ScopeKey, int ConfigVersion, string TargetKind, string Url, string? Sku, string Status, DateTimeOffset FirstSeenAt,
        DateTimeOffset LastSeenAt, DateTimeOffset? LastSuccessAt, DateTimeOffset NextDueAt, int ErrorCount, string? LastErrorCode);

    public async Task<PagedResult<TargetDto>> TargetsAsync(Guid id, string? scope, string? status, int? version, int page, int pageSize, CancellationToken ct)
    {
        var s = await db.Set<GrocerySource>().AsNoTracking().FirstOrDefaultAsync(x => x.Id == id, ct) ?? throw AppException.NotFound("Không tìm thấy nguồn");
        var ver = version ?? s.ActiveConfigVersion;
        page = Math.Max(1, page);
        pageSize = Math.Clamp(pageSize, 1, 200);
        var offset = Paging.Offset(page, pageSize);
        var q = db.Set<GroceryCrawlTarget>().AsNoTracking().Where(t => t.SourceId == id && (ver == null || t.ConfigVersion == ver)
            && (scope == null || t.ScopeKey == scope) && (status == null || t.Status == status));
        var total = await q.CountAsync(ct);
        var items = await q.OrderBy(t => t.NextDueAt).ThenBy(t => t.Id).Skip(offset).Take(pageSize)
            .Select(t => new TargetDto(t.Id, t.ScopeKey, t.ConfigVersion, t.TargetKind, t.Url, t.Sku, t.Status, t.FirstSeenAt, t.LastSeenAt, t.LastSuccessAt, t.NextDueAt,
                t.ErrorCount, t.LastErrorCode)).ToListAsync(ct);
        return new PagedResult<TargetDto>(items, page, pageSize, total);
    }

    /// <summary>Huỷ lượt: đang chờ → huỷ ngay; đang chạy → yêu cầu dừng (worker dừng trước yêu cầu mạng kế tiếp).</summary>
    public async Task<JobDto> CancelJobAsync(Guid jobId, Guid userId, string? reason, CancellationToken ct)
    {
        var now = clock.GetUtcNow();
        var j = await db.Set<GroceryJob>().AsNoTracking().FirstOrDefaultAsync(x => x.Id == jobId, ct) ?? throw AppException.NotFound("Không tìm thấy lượt");
        if (j.Status == JobStatus.Queued)
            await db.Set<GroceryJob>().Where(x => x.Id == jobId && x.Status == JobStatus.Queued).ExecuteUpdateAsync(u => u.SetProperty(x => x.Status, JobStatus.Canceled)
                .SetProperty(x => x.ErrorCode, GroceryV3.Err.Canceled).SetProperty(x => x.FinishedAt, now).SetProperty(x => x.UpdatedAt, now), ct);
        else if (j.Status == JobStatus.Running)
            await db.Set<GroceryJob>().Where(x => x.Id == jobId && x.CancelRequestedAt == null).ExecuteUpdateAsync(u => u.SetProperty(x => x.CancelRequestedAt, now)
                .SetProperty(x => x.UpdatedAt, now), ct);
        else throw new AppException(ErrorCodes.Conflict, $"Lượt đã kết thúc ({j.Status})", 409);
        GroceryAudit.Add(db, now, userId, "job.cancel", j.SourceId, j.ConfigVersion, reason, new { jobId, j.Kind, j.Status });
        await db.SaveChangesAsync(ct);
        return await JobAsync(jobId, ct);
    }

    private static string? UrlError(string? url)
    {
        if (string.IsNullOrEmpty(url)) return null;
        return url.Length <= 300 && Uri.TryCreate(url, UriKind.Absolute, out var u) && u.Scheme == "https" ? null : "Phải là URL https (≤ 300 ký tự)";
    }
}
