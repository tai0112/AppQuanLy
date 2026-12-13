using System.Text.Json;
using LHT.Application.Abstractions;
using LHT.Domain.Entities;
using Microsoft.EntityFrameworkCore;
using static LHT.Application.Features.Grocery.GroceryConst;

namespace LHT.Application.Features.Grocery;

public sealed record ExcludedLink(string Url, string Reason);

public sealed record DiscoveryResult(IReadOnlyList<string> Targets, string TargetKind, int PagesFetched, int Duplicates, IReadOnlyList<ExcludedLink> Excluded,
    IReadOnlyList<string> PagesVisited, string? StopCode, int? EstimatedIndexPages, IReadOnlyDictionary<string, int> PerSeed);

public sealed record DiscoverPreviewReport(string SourceKey, int ConfigVersion, string Scope, string Type, int PagesFetched, int UniqueTargets, int Duplicates,
    IReadOnlyList<string> Samples, IReadOnlyList<ExcludedLink> Excluded, IReadOnlyList<string> PagesVisited, string? StopCode, int? EstimatedIndexPages,
    IReadOnlyDictionary<string, int> PerSeed, string TargetKind, DateTimeOffset StartedAt, DateTimeOffset FinishedAt, string Note);

public sealed record PriceDiff(string Sku, string Name, long? ActivePrice, long? PreviewPrice);

public sealed record PreviewV2Report(string SourceKey, int ConfigVersion, string AdapterKey, string Mode, string Scope, string Outcome, string? StopCode, int Pages,
    int ValidItems, int ItemErrors, int UniqueSkus, int ValidPrices, int CatalogOnly, int UsableForBasket, double ValidRatio, bool Passed, bool RequiresPriceConfirmation,
    IReadOnlyList<PreviewItem> Items, IReadOnlyList<PriceDiff> Differences, int DiscoveredLinks, DateTimeOffset StartedAt, DateTimeOffset FinishedAt, string Note);

/// <summary>
/// Lượt V3 (schema 2 + kiểu lượt mới) dùng chung hàng đợi SQL, lease, heartbeat, checkpoint của V2:
///  • inspect — khảo sát URL mẫu (không ghi dữ liệu);  • dpreview — xem thử tìm liên kết (không ghi mục tiêu);
///  • discover — tìm URL → bảng mục tiêu (không xoá hàng loạt khi lỗi);  • refresh — cập nhật theo lô mục đến hạn, danh sách lượt cố định trước khi chạy;
///  • preview (schema 2) — tối đa 10 mặt hàng từ nhiều trang, chỉ lưu báo cáo tạm.
/// MỌI yêu cầu mạng đi qua <see cref="GroceryHostGate"/> (huỷ, nguồn, phiên bản, miền, phạm vi đường dẫn, ngân sách ngày, giãn cách chung).
/// </summary>
public sealed class GroceryV3Executor(IAppDbContext db, GroceryJobQueue queue, GroceryIngestService ingest, GroceryRunner runner, IGroceryFetcher fetcher,
    GroceryHostGate gate, IGroceryHtml html, TimeProvider clock)
{
    public const int PreviewMaxItems = 10;
    public const int PreviewIndexPages = 3;
    public const int DiscoverPreviewPages = 5;
    public const int InspectMaxUrls = 3;

    public Func<SourceConfigDoc, TimeSpan>? DelayOverride { get; set; }
    public bool FixtureMode { get; set; }

    private bool IsTest(GroceryJob job) => job.IsTest || FixtureMode;

    private TimeSpan Delay(SourceConfigDoc cfg) => DelayOverride?.Invoke(cfg) ?? TimeSpan.FromSeconds(Math.Max(5, cfg.EffectiveDelaySeconds));

    private Func<Uri, CancellationToken, Task<string?>> Gate(GroceryJob job, SourceConfigDoc? cfg, bool requireActive) =>
        (u, ct) => gate.AcquireAsync(u, new GroceryHostGate.Context(job.Id, job.SourceId, job.ConfigVersion, requireActive, cfg?.EffectiveDelaySeconds ?? 5), ct);

    private async Task<FetchResult> GetAsync(Uri url, Func<Uri, CancellationToken, Task<string?>> g, CancellationToken ct)
    {
        for (var attempt = 0; ; attempt++)
        {
            if (await g(url, ct) is { } stop) return FetchResult.Error(FetchStatus.Failed, stop);
            var r = await fetcher.FetchAsync(url, null, null, ct);
            if (r.Status != FetchStatus.Transient || attempt >= 2) return r;
        }
    }

    // ───────────────────────────── Khảo sát ─────────────────────────────

    public sealed class InspectInput
    {
        public List<string> Urls { get; set; } = [];
    }

    public async Task<JobExecution> InspectAsync(GroceryJob job, GrocerySource source, string owner, CancellationToken ct)
    {
        var started = clock.GetUtcNow();
        var input = Parse<InspectInput>(job.InputJson) ?? new InspectInput();
        var pages = new List<InspectPage>();
        var g = Gate(job, null, false);
        string? stop = null;
        foreach (var raw in input.Urls.Take(InspectMaxUrls))
        {
            if (!Uri.TryCreate(raw, UriKind.Absolute, out var url) || url.Scheme != "https")
            {
                pages.Add(Empty(raw, 0, GroceryV3.Err.OutOfScope));
                continue;
            }
            var fr = await GetAsync(url, g, ct);
            if (GroceryRunner.GateStop(fr.ErrorCode) is not null) { stop = fr.ErrorCode; pages.Add(Empty(raw, 0, fr.ErrorCode)); break; }
            if (fr.Status != FetchStatus.Ok) { pages.Add(Empty(raw, fr.HttpStatus, fr.ErrorCode ?? Err.Http)); continue; }
            InspectPage page;
            try { page = html.Inspect(fr.Body ?? "", url, url.Host, fr.HttpStatus); }
            catch (Exception ex) when (ex is not OperationCanceledException) { page = Empty(raw, fr.HttpStatus, Err.ParseError); }
            pages.Add(page);
            if (!await queue.RenewAsync(job.Id, owner, new JobProgress(pages.Count, input.Urls.Count, pages.Count, pages.Count(p => p.ErrorCode is null), pages.Count(p => p.ErrorCode is not null), 0, "inspect/1"), ct))
                return new JobExecution(job.Id, "lease_lost", Err.LeaseLost, null);
        }
        var suggestions = Suggest(pages);
        var rep = new InspectReport("inspect", pages, suggestions, started, clock.GetUtcNow());
        await SaveReportAsync(job, owner, rep, ct);
        var ok = pages.Any(p => p.ErrorCode is null);
        return await FinishAsync(job, owner, stop == GroceryV3.Err.Canceled ? JobStatus.Canceled : ok ? JobStatus.Succeeded : JobStatus.Failed,
            ok ? null : stop ?? pages.FirstOrDefault()?.ErrorCode ?? "NO_VALID_RECORD", pages.Count, pages.Count(p => p.ErrorCode is null), pages.Count(p => p.ErrorCode is not null), ct);
    }

    private static InspectPage Empty(string url, int http, string? code) => new(url, http, code, [], [], [], [], [], [], null, []);

    private static List<string> Suggest(List<InspectPage> pages)
    {
        var s = new List<string>();
        if (pages.Any(p => p.JsonLd.Count > 0)) s.Add("jsonld: trang chi tiết có JSON-LD Product/Offer — nên đọc trang chi tiết bằng JSON-LD");
        if (pages.Any(p => p.Embedded.Count > 0)) s.Add("embedded-json: có JSON công khai nhúng trong HTML — đọc bằng đường dẫn JSON");
        if (pages.Any(p => p.Regions.Count > 0)) s.Add("css: có vùng lặp giống thẻ sản phẩm — đọc trực tiếp trang danh sách bằng CSS");
        if (pages.Any(p => p.ErrorCode == Err.JsRequired || p.Notes.Any(n => n.Contains(Err.JsRequired))))
            s.Add("Trang cần JavaScript: chưa hỗ trợ trình duyệt cô lập — chỉ dùng được nếu có sitemap / JSON công khai");
        if (s.Count == 0) s.Add("Không thấy dữ liệu sản phẩm đọc được trong HTML tĩnh");
        return s;
    }

    // ───────────────────────────── Khám phá ─────────────────────────────

    /// <summary>Tìm URL theo cấu hình. maxIndexPages: số trang chỉ mục / sitemap tối đa (đã tính vào ngân sách miền qua cổng).</summary>
    public async Task<DiscoveryResult> DiscoverAsync(SourceConfigDoc cfg, StoreScopeDoc scope, int maxIndexPages, Func<Uri, CancellationToken, Task<string?>> g,
        IGrocerySourceAdapter adapter, CancellationToken ct)
    {
        var d = cfg.Discovery ?? new DiscoveryDoc();
        var x = cfg.Extract ?? new ExtractDoc();
        var kind = x.From == GroceryV3.ExtractFrom.List ? "page" : "product";
        var host = cfg.Host.ToLowerInvariant();
        var drop = d.DropParams;
        var scopeParams = scope.Query ?? [];
        var targets = new List<string>();
        var seen = new HashSet<string>(StringComparer.Ordinal);
        var excluded = new List<ExcludedLink>();
        var visited = new List<string>();
        var visitedSet = new HashSet<string>(StringComparer.Ordinal);
        var prints = new HashSet<string>(StringComparer.Ordinal);
        var perSeed = new Dictionary<string, int>(StringComparer.Ordinal);
        var dup = 0;
        string? stop = null;
        int? estimate = null;
        var max = Math.Max(1, d.MaxTargets);

        string? Canon(Uri? baseUri, string href) => UrlCanon.Normalize(baseUri, href, host, drop);
        bool Add(string? canonical, string raw, string seed)
        {
            if (canonical is null) { if (excluded.Count < 200) excluded.Add(new ExcludedLink(raw.Length > 200 ? raw[..200] : raw, GroceryV3.Err.OutOfScope)); return false; }
            var u = new Uri(canonical);
            if (!UrlCanon.InPrefixes(u.PathAndQuery, d.IncludePathPrefixes, d.ExcludePathPrefixes))
            {
                if (excluded.Count < 200) excluded.Add(new ExcludedLink(canonical, "EXCLUDED_PREFIX"));
                return false;
            }
            var withScope = scopeParams.Count > 0 ? UrlCanon.WithParams(canonical, scopeParams, host) : canonical;
            if (!seen.Add(withScope)) { dup++; return false; }
            if (targets.Count >= max) { stop ??= "MAX_TARGETS"; return false; }
            targets.Add(withScope);
            perSeed[seed] = perSeed.GetValueOrDefault(seed) + 1;
            return true;
        }

        if (d.Type == GroceryV3.Discovery.List)
        {
            foreach (var seed in d.Seeds) Add(Canon(null, cfg.UrlFor(seed, scope).ToString()), seed, seed);
            return new DiscoveryResult(targets, kind, 0, dup, excluded, visited, stop, 0, perSeed);
        }

        var pagesFetched = 0;
        if (d.Type == GroceryV3.Discovery.Sitemap)
        {
            var queueMaps = new Queue<(string Url, int Depth, string Seed)>(d.Seeds.Select(s => (cfg.UrlFor(s, null).ToString(), 0, s)));
            while (queueMaps.Count > 0 && pagesFetched < maxIndexPages && stop is null)
            {
                ct.ThrowIfCancellationRequested();
                var (mapUrl, depth, seed) = queueMaps.Dequeue();
                if (Canon(null, mapUrl) is not { } mu || !visitedSet.Add(mu)) continue;
                var fr = await GetAsync(new Uri(mu), g, ct);
                pagesFetched++;
                visited.Add(mu);
                if (GroceryRunner.GateStop(fr.ErrorCode) is not null || fr.Status is FetchStatus.RateLimited or FetchStatus.Blocked) { stop = fr.ErrorCode; break; }
                if (fr.Status != FetchStatus.Ok) { excluded.Add(new ExcludedLink(mu, fr.ErrorCode ?? Err.Http)); continue; }
                var sm = SitemapReader.Read(fr.Body ?? "", Math.Max(1, max - targets.Count + 1000));
                if (sm.Error is not null) { excluded.Add(new ExcludedLink(mu, sm.Error)); continue; }
                foreach (var loc in sm.Locs) Add(Canon(null, loc), loc, seed);
                if (depth < 2) foreach (var child in sm.Sitemaps) queueMaps.Enqueue((child, depth + 1, seed));
            }
            if (queueMaps.Count > 0 && stop is null) stop = "INDEX_PAGE_LIMIT";
            return new DiscoveryResult(targets, kind, pagesFetched, dup, excluded, visited, stop, pagesFetched + queueMaps.Count, perSeed);
        }

        // Danh mục: mỗi trang bắt đầu được chia đều số trang chỉ mục; phân trang dừng khi hết kết quả mới / gặp vòng / trang lặp
        var pg = d.Pagination ?? new PaginationDoc();
        var perSeedBudget = Math.Max(1, maxIndexPages / Math.Max(1, d.Seeds.Count));
        if (pg.Type == GroceryV3.Paging.PageParam) estimate = d.Seeds.Count * (pg.Max - pg.Start + 2);
        foreach (var seed in d.Seeds)
        {
            if (stop is not null || pagesFetched >= maxIndexPages) break;
            var start = Canon(null, cfg.UrlFor(seed, scope).ToString());
            if (start is null) { excluded.Add(new ExcludedLink(seed, GroceryV3.Err.OutOfScope)); continue; }
            var current = start;
            var n = pg.Start;
            for (var k = 0; k < perSeedBudget && current is not null && pagesFetched < maxIndexPages; k++)
            {
                ct.ThrowIfCancellationRequested();
                if (!visitedSet.Add(current)) { excluded.Add(new ExcludedLink(current, GroceryV3.Err.LoopDetected)); break; }
                var fr = await GetAsync(new Uri(current), g, ct);
                pagesFetched++;
                visited.Add(current);
                if (GroceryRunner.GateStop(fr.ErrorCode) is not null || fr.Status is FetchStatus.RateLimited or FetchStatus.Blocked) { stop = fr.ErrorCode; break; }
                if (fr.Status != FetchStatus.Ok) { excluded.Add(new ExcludedLink(current, fr.ErrorCode ?? Err.Http)); break; }
                var body = fr.Body ?? "";
                if (!prints.Add(html.Fingerprint(body))) { excluded.Add(new ExcludedLink(current, GroceryV3.Err.DuplicatePage)); break; }
                var fresh = 0;
                if (kind == "page")
                {
                    ParseOutcome po;
                    try { po = adapter.Parse(body, new Uri(current), cfg); }
                    catch (Exception ex) when (ex is not OperationCanceledException) { po = ParseOutcome.Fail(Err.ParseError, ex.GetType().Name); }
                    if (po.Listings.Count + po.ItemErrors.Count > 0 && Add(current, current, seed)) fresh = po.Listings.Count + po.ItemErrors.Count;
                }
                else
                {
                    foreach (var href in html.Select(body, d.ProductLink ?? "a@href", 2000))
                        if (Add(Canon(new Uri(current), href), href, seed)) fresh++;
                }
                if (fresh == 0 && k > 0) break; // hết kết quả mới → dừng phân trang
                current = pg.Type switch
                {
                    GroceryV3.Paging.NextLink => html.Select(body, pg.Selector ?? "a[rel=next]@href", 1).FirstOrDefault() is { } nx ? Canon(new Uri(current), nx) : null,
                    GroceryV3.Paging.PageParam => n <= pg.Max ? UrlCanon.WithParams(start, [new(pg.Param ?? "page", (n++).ToString(System.Globalization.CultureInfo.InvariantCulture))], host) : null,
                    _ => null,
                };
                if (current is not null && visitedSet.Contains(current)) { excluded.Add(new ExcludedLink(current, GroceryV3.Err.LoopDetected)); current = null; }
            }
        }
        if (stop is null && pagesFetched >= maxIndexPages) stop = "INDEX_PAGE_LIMIT";
        return new DiscoveryResult(targets, kind, pagesFetched, dup, excluded, visited, stop, estimate, perSeed);
    }

    public async Task<JobExecution> DiscoverPreviewAsync(GroceryJob job, GrocerySource source, GrocerySourceVersion version, SourceConfigDoc cfg, IGrocerySourceAdapter adapter,
        string owner, CancellationToken ct)
    {
        var started = clock.GetUtcNow();
        var scope = cfg.StoreOrDefault(job.ScopeKey);
        var max = Math.Min(DiscoverPreviewPages, cfg.Discovery?.MaxIndexPagesPerRun ?? DiscoverPreviewPages);
        var r = await DiscoverAsync(cfg, scope, max, Gate(job, cfg, false), adapter, ct);
        var rep = new DiscoverPreviewReport(source.Key, version.Version, scope.Code, cfg.Discovery?.Type ?? "-", r.PagesFetched, r.Targets.Count, r.Duplicates,
            r.Targets.Take(30).ToList(), r.Excluded.Take(30).ToList(), r.PagesVisited.Take(30).ToList(), r.StopCode, r.EstimatedIndexPages, r.PerSeed, r.TargetKind,
            started, clock.GetUtcNow(), "Xem thử tìm liên kết: KHÔNG ghi mục tiêu, giá hay lịch sử. Số liên kết tìm được không phải số giá đã xác minh.");
        await SaveReportAsync(job, owner, rep, ct);
        var ok = r.Targets.Count > 0;
        return await FinishAsync(job, owner, r.StopCode == GroceryV3.Err.Canceled ? JobStatus.Canceled : ok ? JobStatus.Succeeded : JobStatus.Failed,
            ok ? null : r.StopCode ?? "NO_LINKS", r.PagesFetched, r.Targets.Count, r.Excluded.Count, ct);
    }

    public async Task<JobExecution> DiscoverAsync(GroceryJob job, GrocerySource source, GrocerySourceVersion version, SourceConfigDoc cfg, IGrocerySourceAdapter adapter,
        string owner, CancellationToken ct)
    {
        var scope = cfg.StoreOrDefault(job.ScopeKey);
        var max = Math.Max(1, cfg.Discovery?.MaxIndexPagesPerRun ?? 30);
        var r = await DiscoverAsync(cfg, scope, max, Gate(job, cfg, true), adapter, ct);
        if (GroceryRunner.GateStop(r.StopCode) is "canceled" or "stopped")
            return await FinishAsync(job, owner, JobStatus.Canceled, r.StopCode, r.PagesFetched, r.Targets.Count, r.Excluded.Count, ct);
        // Kiểm lại ngay trước khi ghi mục tiêu: nguồn còn bật, đúng phiên bản, miền còn được duyệt
        if (await WriteBlockAsync(source.Id, version.Version, cfg.Host, ct) is { } block)
            return await FinishAsync(job, owner, JobStatus.Canceled, block, r.PagesFetched, r.Targets.Count, r.Excluded.Count, ct);
        var (added, seen) = await UpsertTargetsAsync(source.Id, scope.Code, version.Version, r.TargetKind, r.Targets, IsTest(job), ct);
        foreach (var e in r.Excluded.Where(e => e.Reason is not ("EXCLUDED_PREFIX" or GroceryV3.Err.OutOfScope)).Take(50))
            db.Set<GroceryIssue>().Add(new GroceryIssue { Id = Guid.CreateVersion7(), JobId = job.Id, SourceId = source.Id, Url = Trunc(e.Url, 500), Code = Trunc(e.Reason, 40)!, Detail = "discover", OccurredAt = clock.GetUtcNow() });
        await db.SaveChangesAsync(ct);
        var report = new { added, seen, total = r.Targets.Count, r.PagesFetched, r.Duplicates, excluded = r.Excluded.Count, r.StopCode, r.PerSeed };
        await SaveReportAsync(job, owner, report, ct);
        var status = r.Targets.Count == 0 ? JobStatus.Failed : r.StopCode is null or "INDEX_PAGE_LIMIT" or "MAX_TARGETS" ? JobStatus.Succeeded
            : r.StopCode == GroceryV3.Err.DailyBudget ? JobStatus.Deferred : JobStatus.Partial;
        // Lỗi một lượt KHÔNG xoá mục tiêu cũ; mục tiêu không thấy lại vẫn được giữ với ThayLanCuoiLuc cũ
        return await FinishAsync(job, owner, status, r.Targets.Count == 0 ? r.StopCode ?? "NO_LINKS" : r.StopCode is "INDEX_PAGE_LIMIT" or "MAX_TARGETS" ? null : r.StopCode,
            r.PagesFetched, r.Targets.Count, r.Excluded.Count, ct);
    }

    /// <summary>Thêm mục tiêu mới (đến hạn ngay), đánh dấu thấy lại mục đã có. Không xoá gì.</summary>
    public async Task<(int Added, int Seen)> UpsertTargetsAsync(Guid sourceId, string scope, int version, string kind, IReadOnlyList<string> urls, bool isTest, CancellationToken ct)
    {
        var now = clock.GetUtcNow();
        var existing = await db.Set<GroceryCrawlTarget>().AsNoTracking().Where(t => t.SourceId == sourceId && t.ScopeKey == scope && t.ConfigVersion == version)
            .Select(t => new { t.Id, t.UrlHash }).ToListAsync(ct);
        var byHash = existing.ToDictionary(x => x.UrlHash, x => x.Id, StringComparer.Ordinal);
        var seenIds = new List<Guid>();
        var added = 0;
        foreach (var u in urls)
        {
            var h = UrlCanon.Hash(u);
            if (byHash.TryGetValue(h, out var id)) { seenIds.Add(id); continue; }
            var t = new GroceryCrawlTarget
            {
                Id = Guid.CreateVersion7(), SourceId = sourceId, ScopeKey = scope, ConfigVersion = version, TargetKind = kind, Url = u, UrlHash = h,
                Status = "active", FirstSeenAt = now, LastSeenAt = now, NextDueAt = now, IsTest = isTest,
            };
            db.Set<GroceryCrawlTarget>().Add(t);
            byHash[h] = t.Id;
            added++;
            if (added % 500 == 0) { await db.SaveChangesAsync(ct); db.ChangeTracker.Clear(); }
        }
        await db.SaveChangesAsync(ct);
        db.ChangeTracker.Clear();
        foreach (var chunk in seenIds.Chunk(1000))
            await db.Set<GroceryCrawlTarget>().Where(t => chunk.Contains(t.Id)).ExecuteUpdateAsync(s => s.SetProperty(t => t.LastSeenAt, now).SetProperty(t => t.UpdatedAt, now), ct);
        return (added, seenIds.Count);
    }

    private async Task<string?> WriteBlockAsync(Guid sourceId, int version, string host, CancellationToken ct)
    {
        var cur = await db.Set<GrocerySource>().AsNoTracking().Where(x => x.Id == sourceId).Select(x => new { x.CollectEnabled, x.ActiveConfigVersion }).FirstOrDefaultAsync(ct);
        if (cur is null || !cur.CollectEnabled) return Err.SourceDisabled;
        if (cur.ActiveConfigVersion != version) return Err.ConfigChanged;
        var st = await db.Set<GroceryHostPolicy>().AsNoTracking().Where(p => p.Host == host.ToLowerInvariant()).Select(p => p.Status).FirstOrDefaultAsync(ct);
        return st == GroceryHostPolicyService.Approved ? null : GroceryV3.Err.HostRevoked;
    }

    // ───────────────────────────── Cập nhật theo lô ─────────────────────────────

    public static TimeSpan RefreshInterval(SourceConfigDoc cfg) => TimeSpan.FromHours(Math.Max(1, 24.0 / Math.Clamp(cfg.Schedule?.RefreshRunsPerDay ?? 1, 1, 24) * 0.9));

    public async Task<JobExecution> RefreshAsync(GroceryJob job, GrocerySource source, GrocerySourceVersion version, SourceConfigDoc cfg, IGrocerySourceAdapter adapter,
        string owner, CancellationToken ct)
    {
        var scope = cfg.StoreOrDefault(job.ScopeKey);
        // Danh sách mục của lượt được CỐ ĐỊNH lần đầu chạy (chạy tiếp sau khi ngắt dùng đúng danh sách cũ)
        var items = await db.Set<GroceryRunItem>().AsNoTracking().Where(i => i.JobId == job.Id).OrderBy(i => i.Position).ToListAsync(ct);
        if (items.Count == 0)
        {
            var now = clock.GetUtcNow();
            var take = Math.Clamp(job.Limit ?? cfg.Limits?.MaxDetailPagesPerRun ?? 200, 1, 5000);
            var due = await db.Set<GroceryCrawlTarget>().AsNoTracking()
                .Where(t => t.SourceId == source.Id && t.ScopeKey == scope.Code && t.ConfigVersion == version.Version && t.Status == "active" && t.NextDueAt <= now)
                .OrderBy(t => t.NextDueAt).ThenBy(t => t.Id).Take(take).Select(t => new { t.Id, t.Url }).ToListAsync(ct);
            if (due.Count == 0) return await FinishAsync(job, owner, JobStatus.Succeeded, null, 0, 0, 0, ct, note: GroceryV3.Err.NoTargets);
            var pos = 0;
            foreach (var t in due)
                db.Set<GroceryRunItem>().Add(new GroceryRunItem { Id = Guid.CreateVersion7(), JobId = job.Id, Position = pos++, TargetId = t.Id, Url = t.Url, Status = "pending" });
            await db.SaveChangesAsync(ct);
            db.ChangeTracker.Clear();
            items = await db.Set<GroceryRunItem>().AsNoTracking().Where(i => i.JobId == job.Id).OrderBy(i => i.Position).ToListAsync(ct);
        }
        var urls = items.Select(i => new Uri(i.Url)).ToList();
        var store = await EnsureStoreAsync(source, scope, ct);
        var targetIds = items.Where(i => i.TargetId != null).Select(i => i.TargetId!.Value).ToList();
        var validators = await db.Set<GroceryCrawlTarget>().AsNoTracking().Where(t => targetIds.Contains(t.Id)).Select(t => new { t.Url, t.Etag, t.LastModifiedHeader })
            .ToListAsync(ct);
        var sink = new TargetRunSink(db, queue, ingest, source, store, cfg, job.Id, owner, job.RunKey, IsTest(job), adapter.ParserVersion, items,
            validators.GroupBy(v => v.Url).ToDictionary(gk => gk.Key, gk => (gk.First().Etag, gk.First().LastModifiedHeader)), version.Version, clock);
        var req = new RunRequest(source.Key, version.AdapterKey, cfg, urls, job.Checkpoint, null, Delay(cfg), IsTest(job) ? "fixture" : "live", job.RunKey,
            Gate: Gate(job, cfg, true));
        var report = await runner.RunAsync(req, sink, ct);
        if (report.Outcome == "lease_lost" && sink.StopReason is Err.LeaseLost) return new JobExecution(job.Id, "lease_lost", Err.LeaseLost, report);
        var (status, code) = MapOutcome(report, sink.StopReason);
        var at = clock.GetUtcNow();
        await db.Set<GrocerySource>().Where(s => s.Id == source.Id).ExecuteUpdateAsync(u => u
            .SetProperty(s => s.LastRunAt, at)
            .SetProperty(s => s.LastSuccessAt, s => status == JobStatus.Succeeded || status == JobStatus.Partial ? at : s.LastSuccessAt)
            .SetProperty(s => s.LastErrorCode, code)
            .SetProperty(s => s.ParserVersion, adapter.ParserVersion)
            .SetProperty(s => s.PausedUntil, s => report.PauseUntil ?? s.PausedUntil)
            .SetProperty(s => s.PauseReason, s => report.PauseUntil != null ? report.StopCode : s.PauseReason)
            .SetProperty(s => s.UpdatedAt, at), ct);
        var p = new JobProgress(report.NextCheckpoint, items.Count, job.ReadCount + report.Pages.Count(x => x.HttpStatus > 0), job.OkCount + report.Ok, job.FailedCount + report.Failed,
            0, adapter.ParserVersion);
        await queue.CompleteAsync(job.Id, owner, status, code, p, ct);
        return new JobExecution(job.Id, status, code, report);
    }

    public static (string Status, string? Code) MapOutcome(RunReport report, string? sinkStop) => report.Outcome switch
    {
        "lease_lost" => (JobStatus.Canceled, sinkStop),
        "succeeded" => (JobStatus.Succeeded, null),
        "partial" => (JobStatus.Partial, null),
        "deferred" => (JobStatus.Deferred, report.StopCode),
        "canceled" => (JobStatus.Canceled, report.StopCode ?? GroceryV3.Err.Canceled),
        "stopped" => (JobStatus.Canceled, report.StopCode),
        "blocked_policy" => (JobStatus.Canceled, report.StopCode),
        _ => (JobStatus.Failed, report.StopCode),
    };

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

    // ───────────────────────────── Chạy thử schema 2 ─────────────────────────────

    public sealed class PreviewInput
    {
        public string? Scope { get; set; }
        public int? Sample { get; set; }
    }

    public async Task<JobExecution> PreviewAsync(GroceryJob job, GrocerySource source, GrocerySourceVersion version, SourceConfigDoc cfg, IGrocerySourceAdapter adapter,
        string owner, CancellationToken ct)
    {
        var started = clock.GetUtcNow();
        var input = Parse<PreviewInput>(job.InputJson) ?? new PreviewInput();
        var scope = cfg.StoreOrDefault(input.Scope ?? job.ScopeKey);
        var sample = Math.Clamp(input.Sample ?? PreviewMaxItems, 1, PreviewMaxItems);
        var g = Gate(job, cfg, false);
        var disc = await DiscoverAsync(cfg, scope, PreviewIndexPages, g, adapter, ct);
        if (GroceryRunner.GateStop(disc.StopCode) is not null && disc.Targets.Count == 0)
            return await FailPreviewAsync(job, owner, version, disc.StopCode!, ct);
        // Lấy mẫu rải đều theo trang bắt đầu (nhiều danh mục / nhiều trang), không lấy 10 mục đầu của một trang
        var bySeed = new List<string>();
        var groups = cfg.Discovery?.Type == GroceryV3.Discovery.List ? disc.Targets.Select(t => new[] { t }).ToList() : Spread(disc.Targets, Math.Max(1, disc.PerSeed.Count));
        var maxUrls = disc.TargetKind == "page" ? Math.Min(3, sample) : sample;
        for (var round = 0; bySeed.Count < maxUrls && groups.Any(gr => gr.Length > round); round++)
            foreach (var gr in groups) if (gr.Length > round && bySeed.Count < maxUrls) bySeed.Add(gr[round]);
        if (bySeed.Count == 0) return await FailPreviewAsync(job, owner, version, disc.StopCode ?? "NO_LINKS", ct);

        await db.Set<GrocerySourceVersion>().Where(v => v.Id == version.Id && v.Status == "testing" && v.TestJobId == job.Id)
            .ExecuteUpdateAsync(u => u.SetProperty(v => v.UpdatedAt, clock.GetUtcNow()), ct);
        var sink = new PreviewSink(db, queue, job.Id, source.Id, owner, adapter.ParserVersion, bySeed.Count);
        var req = new RunRequest(source.Key, version.AdapterKey, cfg, bySeed.Select(u => new Uri(u)).ToList(), 0, null, Delay(cfg), IsTest(job) ? "fixture" : "live", job.RunKey, Gate: g);
        var report = await runner.RunAsync(req, sink, ct);
        if (report.Outcome == "lease_lost") return new JobExecution(job.Id, "lease_lost", Err.LeaseLost, report);

        var products = await db.Set<GroceryProduct>().AsNoTracking().ToListAsync(ct);
        var items = new List<PreviewItem>();
        var all = new List<ParsedListing>();
        foreach (var page in report.Pages)
        {
            if (page.Status != "ok")
            {
                items.Add(new PreviewItem("error", null, null, null, null, null, null, null, null, false, null, scope.Code, scope.Name, scope.BranchVerified, page.Url, page.ErrorCode, null));
                continue;
            }
            foreach (var l in page.Listings)
            {
                all.Add(l);
                var key = GroceryCatalog.AutoMatch(l.Name, products.Select(p => (p.Key, p.Keywords, p.ExcludeKeywords)));
                var (q, u) = l.Pack.For(key is null ? null : products.First(p => p.Key == key).BaseUnit);
                var reason = !l.HasPrice ? (cfg.CatalogOnly ? "Chỉ danh mục" : $"Thiếu giá ({l.PriceIssue}) — chỉ lưu danh mục, không vào giỏ")
                    : l.Conditions is not null ? "Giá có điều kiện — không dùng làm giá mua"
                    : key is null ? "Chưa ghép được nguyên liệu (duyệt thủ công)" : q is null ? "Thiếu quy cách — không tính vào giỏ" : null;
                items.Add(new PreviewItem(l.HasPrice ? "ok" : "catalog", l.Sku, l.Variant, l.Name, l.HasPrice ? l.PriceVnd : null, l.ListPriceVnd, l.Availability, q, u,
                    l.Pack.IsWeighed, key, scope.Code, scope.Name, scope.BranchVerified, l.DetailUrl ?? page.Url, reason, l.StoreCodeEcho, l.Raw, l.PriceIssue, l.ValidUntil, l.Conditions));
            }
            foreach (var e in page.ItemErrors ?? [])
                items.Add(new PreviewItem("error", null, null, null, null, null, null, null, null, false, null, scope.Code, scope.Name, scope.BranchVerified, page.Url,
                    e.Code + (e.Detail is null ? "" : $" ({e.Detail})"), null));
        }
        var valid = items.Count(i => i.Status is "ok" or "catalog");
        var validPrices = all.Count(l => l.HasPrice);
        var usable = items.Count(i => i.Status == "ok" && i.ProductKey is not null && i.PackQuantity is not null && i.Reason is null);
        var denominator = Math.Max(1, valid + items.Count(i => i.Status == "error"));
        var ratio = cfg.CatalogOnly ? 1 : (double)validPrices / denominator;
        var passed = report.Outcome is "succeeded" or "partial" && (cfg.CatalogOnly ? valid > 0 : validPrices > 0 && ratio >= (cfg.Quality?.MinValidRatio ?? 0.5));

        // Khác biệt so với bản đang chạy: so giá mẫu với giá hiện hành đã lưu của cùng SKU / phạm vi
        var skus = all.Select(l => l.Sku).Distinct().ToList();
        var current = await (from o in db.Set<GroceryOffer>().AsNoTracking()
                             join l in db.Set<GroceryListing>() on o.ListingId equals l.Id
                             join st in db.Set<GroceryStore>() on o.StoreId equals st.Id
                             where l.SourceId == source.Id && st.Code == scope.Code && skus.Contains(l.SourceSku) && o.PriceType == PriceTypes.Regular
                             select new { l.SourceSku, l.Name, o.PriceVnd }).ToListAsync(ct);
        var diffs = all.Select(l => new PriceDiff(l.Sku, l.Name, current.FirstOrDefault(c => c.SourceSku == l.Sku)?.PriceVnd, l.HasPrice ? l.PriceVnd : null))
            .Where(d => d.ActivePrice is not null && d.ActivePrice != d.PreviewPrice).Take(10).ToList();
        var shown = items.Where(i => i.Status == "error").Take(PreviewMaxItems).Concat(items.Where(i => i.Status != "error").Take(PreviewMaxItems)).ToList();
        var note = (scope.BranchVerified ? "Phạm vi chi nhánh đã đánh dấu xác minh — đối chiếu tay vài SKU trước khi kích hoạt. "
                : "Phạm vi chưa xác minh chi nhánh: giá chỉ là tham khảo, không gán cho cửa hàng cụ thể. ")
            + "Chạy thử KHÔNG ghi danh mục, giá hay lịch sử.";
        var rep = new PreviewV2Report(source.Key, version.Version, version.AdapterKey, cfg.Mode ?? "-", scope.Code, report.Outcome, report.StopCode, report.Pages.Count, valid,
            items.Count(i => i.Status == "error"), all.Select(l => l.Sku + "|" + l.Variant).Distinct().Count(), validPrices, all.Count(l => !l.HasPrice), usable, Math.Round(ratio, 2),
            passed, !cfg.CatalogOnly, shown, diffs, disc.Targets.Count, started, clock.GetUtcNow(), note);
        var json = JsonSerializer.Serialize(rep, SourceConfigValidator.Json);
        var now = clock.GetUtcNow();
        await db.Set<GroceryJob>().Where(j => j.Id == job.Id && j.LeaseOwner == owner).ExecuteUpdateAsync(u => u.SetProperty(j => j.ReportJson, json), ct);
        var summary = $"{valid} mặt hàng đọc được ({validPrices} có giá, tỷ lệ {ratio:P0}) / {report.Pages.Count} trang, {report.Outcome}{(report.StopCode is null ? "" : " (" + report.StopCode + ")")}";
        await db.Set<GrocerySourceVersion>().Where(v => v.Id == version.Id && v.ConfigHash == version.ConfigHash && (v.Status == "testing" || v.Status == "draft" || v.Status == "failed" || v.Status == "passed"))
            .ExecuteUpdateAsync(u => u.SetProperty(v => v.Status, passed ? "passed" : "failed").SetProperty(v => v.TestJobId, job.Id)
                .SetProperty(v => v.TestedAt, now).SetProperty(v => v.TestSummary, summary.Length > 500 ? summary[..500] : summary).SetProperty(v => v.UpdatedAt, now), ct);
        var (jobStatus, code) = report.Outcome is "canceled" or "stopped" or "blocked_policy" ? (JobStatus.Canceled, report.StopCode)
            : passed ? (JobStatus.Succeeded, (string?)null) : (JobStatus.Failed, report.StopCode ?? "NO_VALID_RECORD");
        return await FinishAsync(job, owner, jobStatus, code, report.Pages.Count, report.Ok, report.Failed, ct);
    }

    private async Task<JobExecution> FailPreviewAsync(GroceryJob job, string owner, GrocerySourceVersion version, string code, CancellationToken ct)
    {
        var now = clock.GetUtcNow();
        await db.Set<GrocerySourceVersion>().Where(v => v.Id == version.Id && (v.Status == "testing" || v.Status == "draft" || v.Status == "failed" || v.Status == "passed"))
            .ExecuteUpdateAsync(u => u.SetProperty(v => v.Status, "failed").SetProperty(v => v.TestJobId, job.Id).SetProperty(v => v.TestedAt, now)
                .SetProperty(v => v.TestSummary, "Không lấy được trang mẫu: " + code), ct);
        await SaveReportAsync(job, owner, new { outcome = "failed", stopCode = code, note = "Không lấy được trang mẫu — xem mục Lỗi" }, ct);
        return await FinishAsync(job, owner, code == GroceryV3.Err.Canceled ? JobStatus.Canceled : JobStatus.Failed, code, 0, 0, 0, ct);
    }

    private static List<string[]> Spread(IReadOnlyList<string> targets, int groups)
    {
        // Mục tiêu đã theo thứ tự trang bắt đầu → chia thành các khối liên tiếp rồi lấy luân phiên
        var size = Math.Max(1, (int)Math.Ceiling(targets.Count / (double)groups));
        return targets.Chunk(size).ToList();
    }

    // ───────────────────────────── Tiện ích ─────────────────────────────

    private async Task SaveReportAsync(GroceryJob job, string owner, object report, CancellationToken ct)
    {
        var json = JsonSerializer.Serialize(report, SourceConfigValidator.Json);
        if (json.Length > 900_000) json = JsonSerializer.Serialize(new { truncated = true, note = "Báo cáo quá lớn" }, SourceConfigValidator.Json);
        await db.Set<GroceryJob>().Where(j => j.Id == job.Id && j.LeaseOwner == owner).ExecuteUpdateAsync(u => u.SetProperty(j => j.ReportJson, json), ct);
    }

    private async Task<JobExecution> FinishAsync(GroceryJob job, string owner, string status, string? code, int read, int ok, int failed, CancellationToken ct, string? note = null)
    {
        await queue.CompleteAsync(job.Id, owner, status, code ?? note, new JobProgress(read, read, read, ok, failed, 0, "v3/1"), ct);
        return new JobExecution(job.Id, status, code ?? note, null);
    }

    private static T? Parse<T>(string? json) where T : class
    {
        if (string.IsNullOrWhiteSpace(json)) return null;
        try { return JsonSerializer.Deserialize<T>(json, SourceConfigValidator.Json); }
        catch (JsonException) { return null; }
    }

    private static string? Trunc(string? s, int n) => s is null ? null : s.Length <= n ? s : s[..n];
}

/// <summary>
/// Ghi kết quả lượt cập nhật theo mục tiêu: mỗi trang một transaction — gia hạn lease, kiểm nguồn / phiên bản / miền, ghi danh mục / giá,
/// cập nhật mục tiêu (hạn kế tiếp, lỗi, ETag, SKU), đánh dấu mục của lượt, checkpoint — commit cùng nhau (chạy lại không ghi trùng).
/// </summary>
public sealed class TargetRunSink(IAppDbContext db, GroceryJobQueue queue, GroceryIngestService ingest, GrocerySource source, GroceryStore store, SourceConfigDoc cfg,
    Guid jobId, string owner, string runKey, bool isTest, string parserVersion, IReadOnlyList<GroceryRunItem> items,
    IReadOnlyDictionary<string, (string? Etag, string? LastModified)> validators, int configVersion, TimeProvider clock) : IGroceryRunSink
{
    public string? StopReason { get; private set; }
    private readonly TimeSpan _interval = GroceryV3Executor.RefreshInterval(cfg);

    public (string? Etag, string? LastModified) Validators(Uri url) => validators.GetValueOrDefault(url.ToString());

    public async Task<bool> OnPageAsync(PageResult page, int nextCheckpoint, RunCounters counters, CancellationToken ct)
    {
        var strategy = db.Database.CreateExecutionStrategy();
        return await strategy.ExecuteAsync(async () =>
        {
            db.ChangeTracker.Clear();
            await using var tx = await db.Database.BeginTransactionAsync(ct);
            if (!await queue.RenewAsync(jobId, owner, counters.ToProgress(nextCheckpoint, items.Count, parserVersion), ct))
            {
                await tx.RollbackAsync(ct);
                StopReason = Err.LeaseLost;
                return false;
            }
            var cur = await db.Set<GrocerySource>().AsNoTracking().Where(x => x.Id == source.Id).Select(x => new { x.CollectEnabled, x.ActiveConfigVersion }).FirstOrDefaultAsync(ct);
            var host = await db.Set<GroceryHostPolicy>().AsNoTracking().Where(p => p.Host == cfg.Host.ToLowerInvariant()).Select(p => p.Status).FirstOrDefaultAsync(ct);
            if (cur is null || !cur.CollectEnabled || cur.ActiveConfigVersion != configVersion || host != GroceryHostPolicyService.Approved)
            {
                await tx.RollbackAsync(ct);
                StopReason = cur is null || !cur.CollectEnabled ? Err.SourceDisabled : cur.ActiveConfigVersion != configVersion ? Err.ConfigChanged : GroceryV3.Err.HostRevoked;
                return false;
            }
            var now = clock.GetUtcNow();
            var item = page.Index < items.Count ? items[page.Index] : null;
            var target = item?.TargetId is { } tid ? await db.Set<GroceryCrawlTarget>().FirstOrDefaultAsync(t => t.Id == tid, ct) : null;
            string itemStatus;
            if (page.Status == "error")
            {
                itemStatus = "failed";
                db.Set<GroceryIssue>().Add(new GroceryIssue
                {
                    Id = Guid.CreateVersion7(), JobId = jobId, SourceId = source.Id, Url = page.Url.Length > 500 ? page.Url[..500] : page.Url,
                    Code = page.ErrorCode ?? "UNKNOWN", Detail = page.Detail is { Length: > 500 } d ? d[..500] : page.Detail, OccurredAt = page.At,
                });
                if (target is not null)
                {
                    target.LastAttemptAt = now;
                    target.ErrorCount++;
                    target.LastErrorCode = page.ErrorCode;
                    // Lỗi tải KHÔNG xoá sản phẩm, không coi là hết hàng: lùi hạn theo cấp số (tối đa 1 ngày); 404 liên tiếp nhiều lần → ngừng lấy URL này
                    target.NextDueAt = now + TimeSpan.FromHours(Math.Min(24, Math.Pow(2, Math.Min(target.ErrorCount, 5))));
                    if (page.ErrorCode == Err.NotFound && target.ErrorCount >= 5) target.Status = "error";
                }
            }
            else
            {
                itemStatus = "ok";
                var r = await ingest.ApplyAsync(source, store, page, runKey, isTest, "crawl", ct, cfg.CatalogOnly);
                // Lỗi từng mặt hàng (thiếu trường bắt buộc) → giữ lại để duyệt (quarantine) — không ghi giá
                if (cfg.Quality?.OnMissingRequiredField != "skip")
                    foreach (var e in (page.ItemErrors ?? []).Take(20))
                        db.Set<GroceryIssue>().Add(new GroceryIssue
                        {
                            Id = Guid.CreateVersion7(), JobId = jobId, SourceId = source.Id, Url = page.Url.Length > 500 ? page.Url[..500] : page.Url,
                            Code = e.Code, Detail = "quarantine" + (e.Detail is null ? "" : ": " + (e.Detail.Length > 100 ? e.Detail[..100] : e.Detail)), OccurredAt = now,
                        });
                if (target is not null)
                {
                    target.LastAttemptAt = now;
                    target.LastSuccessAt = now;
                    target.ErrorCount = 0;
                    target.LastErrorCode = null;
                    target.NextDueAt = now + _interval;
                    if (page.Status == "ok") { target.Etag = page.Etag?.Length > 120 ? null : page.Etag; target.LastModifiedHeader = page.LastModified?.Length > 60 ? null : page.LastModified; }
                    var sku = page.Listings.Count == 1 ? page.Listings[0].Sku : null;
                    if (sku is not null && target.TargetKind == "product")
                    {
                        target.Sku = sku.Length > 60 ? sku[..60] : sku;
                        // Hợp nhất URL cùng mã trong một nguồn / phạm vi / phiên bản: giữ mục cũ nhất, mục sau đánh dấu trùng (không tải lại)
                        var others = await db.Set<GroceryCrawlTarget>().AsNoTracking().Where(t => t.SourceId == target.SourceId && t.ScopeKey == target.ScopeKey
                            && t.ConfigVersion == target.ConfigVersion && t.Sku == target.Sku && t.Id != target.Id && t.Status == "active")
                            .Select(t => new { t.Id, t.FirstSeenAt }).Take(20).ToListAsync(ct);
                        if (others.Any(o => o.FirstSeenAt < target.FirstSeenAt || (o.FirstSeenAt == target.FirstSeenAt && o.Id.CompareTo(target.Id) < 0)))
                            target.Status = "duplicate";
                    }
                }
            }
            if (item is not null)
                await db.Set<GroceryRunItem>().Where(i => i.Id == item.Id).ExecuteUpdateAsync(u => u.SetProperty(i => i.Status, itemStatus)
                    .SetProperty(i => i.Attempts, i => i.Attempts + 1).SetProperty(i => i.ErrorCode, page.ErrorCode).SetProperty(i => i.FinishedAt, now)
                    .SetProperty(i => i.UpdatedAt, now), ct);
            await db.SaveChangesAsync(ct);
            await tx.CommitAsync(ct);
            return true;
        });
    }
}
