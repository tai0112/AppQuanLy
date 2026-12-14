using System.Text.Json;
using LHT.Application.Abstractions;
using LHT.Domain.Entities;
using Microsoft.EntityFrameworkCore;
using static LHT.Application.Features.Grocery.GroceryConst;

namespace LHT.Application.Features.Grocery;

public sealed record PreviewItem(string Status, string? Sku, string? Variant, string? Name, long? PriceVnd, long? ListPriceVnd, string? Availability,
    decimal? PackQuantity, string? PackUnit, bool IsWeighed, string? ProductKey, string StoreCode, string StoreName, bool BranchVerified, string Url, string? Reason, string? StoreEcho,
    IReadOnlyDictionary<string, string?>? Raw = null, string? PriceIssue = null, DateTimeOffset? ValidUntil = null, string? Conditions = null);

public sealed record PreviewReport(string SourceKey, int ConfigVersion, string AdapterKey, string Outcome, string? StopCode, int Pages, int ValidItems, int ItemErrors,
    IReadOnlyList<PreviewItem> Items, DateTimeOffset StartedAt, DateTimeOffset FinishedAt, string Note);

public sealed record JobExecution(Guid JobId, string Status, string? ErrorCode, RunReport? Report);

/// <summary>Preview: chỉ giữ quyền giữ việc + nhật ký lỗi, KHÔNG ghi bảng giá / lịch sử / công bố.</summary>
internal sealed class PreviewSink(IAppDbContext db, GroceryJobQueue queue, Guid jobId, Guid sourceId, string owner, string parser, int urlCount) : IGroceryRunSink
{
    public (string?, string?) Validators(Uri url) => (null, null);

    public async Task<bool> OnPageAsync(PageResult page, int nextCheckpoint, RunCounters counters, CancellationToken ct)
    {
        if (!await queue.RenewAsync(jobId, owner, counters.ToProgress(nextCheckpoint, urlCount, parser), ct)) return false;
        if (page.Status == "error")
        {
            db.Set<GroceryIssue>().Add(new GroceryIssue
            {
                Id = Guid.CreateVersion7(), JobId = jobId, SourceId = sourceId, Url = page.Url.Length > 500 ? page.Url[..500] : page.Url,
                Code = page.ErrorCode ?? "UNKNOWN", Detail = "preview", OccurredAt = page.At,
            });
            await db.SaveChangesAsync(ct);
        }
        return true;
    }
}

/// <summary>
/// Chạy một lượt đã nhận theo PHIÊN BẢN CẤU HÌNH gắn với lượt (đọc từ SQL mỗi lượt → đổi cấu hình không cần khởi động lại worker).
///  • Thiếu cấu hình / thiếu bộ đọc / cấu hình hỏng → lượt lỗi riêng nguồn đó, worker vẫn chạy nguồn khác.
///  • crawl: nguồn phải đang bật thu thập và phiên bản lượt = phiên bản đang chạy (kiểm lại trước MỖI lần ghi).
///  • preview: tối đa 10 trang / 10 mặt hàng, lưu báo cáo tạm vào lượt, đánh dấu phiên bản đạt / không đạt.
/// </summary>
public sealed class GroceryJobExecutor(IAppDbContext db, GroceryJobQueue queue, GroceryIngestService ingest, GroceryRunner runner, TimeProvider clock)
{
    public const int PreviewMaxItems = 10;
    public Func<SourceConfigDoc, TimeSpan>? DelayOverride { get; set; }

    /// <summary>Worker đang đọc trang từ fixture (--fixture): mọi giá ghi ra đều là dữ liệu THỬ, kể cả lượt do API / lịch xếp.</summary>
    public bool FixtureMode { get; set; }

    private bool IsTest(GroceryJob job) => job.IsTest || FixtureMode;

    /// <summary>Lượt V3 (khảo sát, khám phá, cập nhật theo mục tiêu, chạy thử schema 2). null = worker cũ chưa hỗ trợ → lỗi riêng nguồn đó.</summary>
    public GroceryV3Executor? V3 { get; set; }

    /// <summary>Cổng chính sách miền / ngân sách / huỷ cho MỌI yêu cầu mạng (cả lượt schema 1). null = không SQL chính sách (test cũ).</summary>
    public GroceryHostGate? HostGate { get; set; }

    /// <summary>Ảnh sản phẩm (V3.4). null = worker không tải ảnh (test cũ) — lượt "images" lỗi riêng, giá không ảnh hưởng.</summary>
    public GroceryImageService? Images { get; set; }

    /// <summary>Bộ tải an toàn cho lượt ảnh.</summary>
    public IGroceryFetcher? Fetcher { get; set; }

    private static readonly string[] ActiveKinds = [GroceryV3.Kinds.Crawl, GroceryV3.Kinds.Refresh, GroceryV3.Kinds.Discover];

    public async Task<JobExecution> ExecuteAsync(GroceryJob job, string owner, CancellationToken ct)
    {
        var source = await db.Set<GrocerySource>().AsNoTracking().FirstOrDefaultAsync(s => s.Id == job.SourceId, ct);
        if (source is null) return await FinishAsync(job, owner, JobStatus.Failed, "SOURCE_MISSING", null, ct);
        if (job.CancelRequestedAt is not null) return await FinishAsync(job, owner, JobStatus.Canceled, GroceryV3.Err.Canceled, null, ct);
        if (job.Kind == GroceryV3.Kinds.Images)
        {
            if (Images is null || Fetcher is null || HostGate is null)
                return await FailSourceAsync(job, owner, source, GroceryV3.Err.SchemaUnsupported, "Worker chưa hỗ trợ tải ảnh (cập nhật worker)", ct);
            return await Images.CollectAsync(job, owner,
                (u, c) => HostGate.AcquireAsync(u, new GroceryHostGate.Context(job.Id, source.Id, null, false, Math.Max(5, source.MinDelaySeconds)), c), Fetcher, ct);
        }
        if (job.Kind == GroceryV3.Kinds.Inspect)
            return V3 is null ? await FailSourceAsync(job, owner, source, GroceryV3.Err.SchemaUnsupported, "Worker chưa hỗ trợ khảo sát (cập nhật worker)", ct)
                : await V3.InspectAsync(job, source, owner, ct);
        var version = job.ConfigVersion is { } cv
            ? await db.Set<GrocerySourceVersion>().AsNoTracking().FirstOrDefaultAsync(v => v.SourceId == source.Id && v.Version == cv, ct)
            : null;
        if (version is null) return await FailSourceAsync(job, owner, source, Err.ConfigMissing, "Nguồn chưa có cấu hình đang chạy — cần tạo nháp, chạy thử, kích hoạt", ct);
        var preview = job.Kind == "preview";
        if (ActiveKinds.Contains(job.Kind) && (!source.CollectEnabled || source.ActiveConfigVersion != version.Version))
            return await FinishAsync(job, owner, JobStatus.Canceled, source.CollectEnabled ? Err.ConfigChanged : Err.SourceDisabled, null, ct);
        var cfg = SourceConfigValidator.Parse(version.ConfigJson);
        if (cfg is null) return await FailSourceAsync(job, owner, source, Err.ConfigInvalid, "Cấu hình không đọc được", ct, version);
        var adapter = runner.AdapterFor(version.AdapterKey);
        if (adapter is null)
            return await FailSourceAsync(job, owner, source, Err.AdapterMissing, $"Chưa có bộ đọc '{version.AdapterKey}' trong worker — cần adapter riêng / cập nhật worker", ct, version);

        if (cfg.IsV2 || job.Kind is GroceryV3.Kinds.Discover or GroceryV3.Kinds.DiscoverPreview or GroceryV3.Kinds.Refresh)
        {
            if (V3 is null || !cfg.IsV2)
                return await FailSourceAsync(job, owner, source, GroceryV3.Err.SchemaUnsupported,
                    cfg.IsV2 ? "Worker chưa hỗ trợ schema 2 — cập nhật worker" : "Kiểu lượt này cần cấu hình schema 2", ct, version);
            return job.Kind switch
            {
                GroceryV3.Kinds.Preview => await V3.PreviewAsync(job, source, version, cfg, adapter, owner, ct),
                GroceryV3.Kinds.DiscoverPreview => await V3.DiscoverPreviewAsync(job, source, version, cfg, adapter, owner, ct),
                GroceryV3.Kinds.Discover => await V3.DiscoverAsync(job, source, version, cfg, adapter, owner, ct),
                _ => await AfterPriceAsync(source, await V3.RefreshAsync(job, source, version, cfg, adapter, owner, ct), ct), // crawl / refresh = cập nhật theo mục tiêu
            };
        }

        var scope = cfg.StoreOrDefault(job.ScopeKey);
        var paths = cfg.Paths.Take(Math.Max(1, cfg.MaxPages)).ToList();
        if (preview) paths = paths.Take(PreviewMaxItems).ToList();
        var urls = paths.Select(p => cfg.UrlFor(p, scope)).ToList();
        var delay = DelayOverride?.Invoke(cfg) ?? TimeSpan.FromSeconds(Math.Max(5, cfg.MinDelaySeconds));
        Func<Uri, CancellationToken, Task<string?>>? gate = HostGate is null ? null
            : (u, c) => HostGate.AcquireAsync(u, new GroceryHostGate.Context(job.Id, source.Id, version.Version, !preview, cfg.MinDelaySeconds), c);
        var req = new RunRequest(source.Key, version.AdapterKey, cfg, urls, preview ? 0 : job.Checkpoint, job.Limit, delay, IsTest(job) ? "fixture" : "live", job.RunKey,
            Gate: gate);

        if (preview) return await PreviewAsync(job, owner, source, version, cfg, scope, req, adapter.ParserVersion, ct);

        var store = await EnsureStoreAsync(source, scope, ct);
        var sink = new SqlRunSink(db, queue, ingest, source, store, job.Id, owner, job.RunKey, IsTest(job), adapter.ParserVersion, urls.Count, version.Version);
        var report = await runner.RunAsync(req, sink, ct);
        if (report.Outcome == "lease_lost" && sink.StopReason is Err.LeaseLost) return new JobExecution(job.Id, "lease_lost", Err.LeaseLost, report);

        var (status, code) = GroceryV3Executor.MapOutcome(report, sink.StopReason);
        var now = clock.GetUtcNow();
        await db.Set<GrocerySource>().Where(s => s.Id == source.Id).ExecuteUpdateAsync(u => u
            .SetProperty(s => s.LastRunAt, now)
            .SetProperty(s => s.LastSuccessAt, s => status == JobStatus.Succeeded || status == JobStatus.Partial ? now : s.LastSuccessAt)
            .SetProperty(s => s.LastErrorCode, code)
            .SetProperty(s => s.ParserVersion, adapter.ParserVersion)
            .SetProperty(s => s.PausedUntil, s => report.PauseUntil ?? s.PausedUntil)
            .SetProperty(s => s.PauseReason, s => report.PauseUntil != null ? report.StopCode : s.PauseReason)
            .SetProperty(s => s.UpdatedAt, now), ct);
        return await AfterPriceAsync(source, await FinishAsync(job, owner, status, code, report, ct, report.NextCheckpoint), ct);
    }

    /// <summary>Bước giá xong (đạt / một phần) → xếp lượt ảnh nếu nguồn bật tải ảnh. Mọi lỗi ở đây bị nuốt: ảnh không bao giờ làm lỗi lượt giá.</summary>
    private async Task<JobExecution> AfterPriceAsync(GrocerySource source, JobExecution price, CancellationToken ct)
    {
        if (Images is null || price.Status is not (JobStatus.Succeeded or JobStatus.Partial)) return price;
        try { await Images.EnqueueAfterPriceAsync(source.Id, ct); }
        catch (Exception ex) when (ex is not OperationCanceledException) { db.ChangeTracker.Clear(); }
        return price;
    }

    private async Task<JobExecution> PreviewAsync(GroceryJob job, string owner, GrocerySource source, GrocerySourceVersion version, SourceConfigDoc cfg, StoreScopeDoc scope,
        RunRequest req, string parser, CancellationToken ct)
    {
        await db.Set<GrocerySourceVersion>().Where(v => v.Id == version.Id && v.Status == "testing" && v.TestJobId == job.Id)
            .ExecuteUpdateAsync(u => u.SetProperty(v => v.UpdatedAt, clock.GetUtcNow()), ct);
        var sink = new PreviewSink(db, queue, job.Id, source.Id, owner, parser, req.Urls.Count);
        var report = await runner.RunAsync(req, sink, ct);
        if (report.Outcome == "lease_lost") return new JobExecution(job.Id, "lease_lost", Err.LeaseLost, report);

        var products = await db.Set<GroceryProduct>().AsNoTracking().ToListAsync(ct);
        var items = new List<PreviewItem>();
        foreach (var page in report.Pages)
        {
            if (page.Status != "ok")
            {
                items.Add(new PreviewItem("error", null, null, null, null, null, null, null, null, false, null, scope.Code, scope.Name, scope.BranchVerified, page.Url, page.ErrorCode, null));
                continue;
            }
            foreach (var l in page.Listings)
            {
                var key = GroceryCatalog.AutoMatch(l.Name, products.Select(p => (p.Key, p.Keywords, p.ExcludeKeywords)));
                var (q, u) = l.Pack.For(key is null ? null : products.First(p => p.Key == key).BaseUnit);
                items.Add(new PreviewItem("ok", l.Sku, l.Variant, l.Name, l.PriceVnd, l.ListPriceVnd, l.Availability, q, u, l.Pack.IsWeighed, key, scope.Code, scope.Name,
                    scope.BranchVerified, page.Url, key is null ? "Chưa ghép được nguyên liệu (duyệt thủ công)" : q is null ? "Thiếu quy cách — không tính vào giỏ" : null, l.StoreCodeEcho));
            }
            foreach (var e in page.ItemErrors ?? [])
                items.Add(new PreviewItem("error", null, null, null, null, null, null, null, null, false, null, scope.Code, scope.Name, scope.BranchVerified, page.Url, e.Code, null));
        }
        var valid = items.Count(i => i.Status == "ok");
        var shown = items.Take(PreviewMaxItems * 2).Where((x, i) => x.Status != "ok" || items.Take(i).Count(y => y.Status == "ok") < PreviewMaxItems).ToList();
        var passed = valid > 0 && report.Outcome is "succeeded" or "partial";
        var note = scope.BranchVerified
            ? "Phạm vi chi nhánh đã đánh dấu xác minh — hãy đối chiếu tay vài SKU trước khi kích hoạt"
            : "Phạm vi chưa xác minh chi nhánh: giá chỉ là tham khảo";
        var rep = new PreviewReport(source.Key, version.Version, version.AdapterKey, report.Outcome, report.StopCode, report.Pages.Count, valid,
            items.Count(i => i.Status == "error"), shown, report.StartedAt, report.FinishedAt, note);
        var json = JsonSerializer.Serialize(rep, SourceConfigValidator.Json);
        var now = clock.GetUtcNow();
        await db.Set<GroceryJob>().Where(j => j.Id == job.Id && j.LeaseOwner == owner).ExecuteUpdateAsync(u => u.SetProperty(j => j.ReportJson, json), ct);
        // Chỉ đánh dấu đúng phiên bản đã thử (bất biến, kèm mã băm) — phiên bản sửa sau phải thử lại
        var summary = $"{valid} mặt hàng đạt / {report.Pages.Count} trang, kết quả {report.Outcome}{(report.StopCode is null ? "" : " (" + report.StopCode + ")")}";
        await db.Set<GrocerySourceVersion>().Where(v => v.Id == version.Id && v.ConfigHash == version.ConfigHash && (v.Status == "testing" || v.Status == "draft" || v.Status == "failed" || v.Status == "passed"))
            .ExecuteUpdateAsync(u => u.SetProperty(v => v.Status, passed ? "passed" : "failed").SetProperty(v => v.TestJobId, job.Id)
                .SetProperty(v => v.TestedAt, now).SetProperty(v => v.TestSummary, summary.Length > 500 ? summary[..500] : summary).SetProperty(v => v.UpdatedAt, now), ct);
        return await FinishAsync(job, owner, passed ? JobStatus.Succeeded : JobStatus.Failed, passed ? null : report.StopCode ?? "NO_VALID_RECORD", report, ct, report.NextCheckpoint);
    }

    private async Task<GroceryStore> EnsureStoreAsync(GrocerySource source, StoreScopeDoc scope, CancellationToken ct)
    {
        var store = await db.Set<GroceryStore>().FirstOrDefaultAsync(s => s.SourceId == source.Id && s.Code == scope.Code, ct);
        if (store is null)
        {
            store = new GroceryStore { Id = Guid.CreateVersion7(), SourceId = source.Id, Code = scope.Code };
            db.Set<GroceryStore>().Add(store);
        }
        store.Name = string.IsNullOrWhiteSpace(scope.Name) ? scope.Code : scope.Name;
        store.Region = scope.Region;
        store.Channel = scope.Channel;
        store.BranchVerified = scope.BranchVerified;
        store.ExternalCode = scope.Query is { Count: > 0 } q ? string.Join('&', q.Select(kv => kv.Key + "=" + kv.Value)) : null;
        store.IsActive = true;
        await db.SaveChangesAsync(ct);
        db.ChangeTracker.Clear();
        return store;
    }

    private async Task<JobExecution> FailSourceAsync(GroceryJob job, string owner, GrocerySource source, string code, string detail, CancellationToken ct, GrocerySourceVersion? version = null)
    {
        var now = clock.GetUtcNow();
        db.Set<GroceryIssue>().Add(new GroceryIssue { Id = Guid.CreateVersion7(), JobId = job.Id, SourceId = source.Id, Code = code, Detail = detail, OccurredAt = now });
        await db.SaveChangesAsync(ct);
        if (job.Kind == "preview" && version is not null)
            await db.Set<GrocerySourceVersion>().Where(v => v.Id == version.Id && v.Status != "active" && v.Status != "retired")
                .ExecuteUpdateAsync(u => u.SetProperty(v => v.Status, "failed").SetProperty(v => v.TestJobId, job.Id).SetProperty(v => v.TestedAt, now)
                    .SetProperty(v => v.TestSummary, code + ": " + detail), ct);
        if (job.Kind != "preview")
            await db.Set<GrocerySource>().Where(s => s.Id == source.Id)
                .ExecuteUpdateAsync(u => u.SetProperty(s => s.LastErrorCode, code).SetProperty(s => s.LastRunAt, now).SetProperty(s => s.UpdatedAt, now), ct);
        return await FinishAsync(job, owner, JobStatus.Failed, code, null, ct);
    }

    private async Task<JobExecution> FinishAsync(GroceryJob job, string owner, string status, string? code, RunReport? report, CancellationToken ct, int? checkpoint = null)
    {
        var p = new JobProgress(checkpoint ?? job.Checkpoint, report?.Pages.Count ?? job.UrlCount, report?.Pages.Count ?? 0, report?.Ok ?? 0, report?.Failed ?? 0, 0, report?.ParserVersion);
        // Lượt chạy tiếp từ checkpoint: cộng dồn số đếm của các lần trước
        if (report is not null && job.Checkpoint > 0 && job.Kind != "preview")
            p = p with { Read = job.ReadCount + p.Read, Ok = job.OkCount + p.Ok, Failed = job.FailedCount + p.Failed };
        await queue.CompleteAsync(job.Id, owner, status, code, p, ct);
        return new JobExecution(job.Id, status, code, report);
    }
}
