using System.Net;
using System.Text;
using System.Text.Json;
using LHT.Application.Common;
using LHT.Application.Features.Grocery;
using LHT.Domain.Entities;
using LHT.Infrastructure.Grocery;
using LHT.Infrastructure.Persistence;
using Microsoft.EntityFrameworkCore;
using Microsoft.Extensions.DependencyInjection;
using Microsoft.Extensions.Options;
using Xunit;
using static LHT.Application.Features.Grocery.GroceryConst;

namespace LHT.Tests;

/// <summary>Bộ tải giả theo hàm (fixture tất định): đường dẫn + tham số → nội dung. Đếm lượt gọi để kiểm checkpoint / ngân sách.</summary>
internal sealed class RouteFetcher(Func<Uri, FetchResult?> route) : IGroceryFetcher
{
    public readonly List<string> Calls = [];
    public Func<Uri, int, Exception?>? Crash;

    public static FetchResult Html(string html) => new(FetchStatus.Ok, 200, html, "\"e" + html.GetHashCode().ToString("x") + "\"", null, null, null);

    public Task<FetchResult> FetchAsync(Uri url, string? etag, string? lastModified, CancellationToken ct)
    {
        if (Crash?.Invoke(url, Calls.Count) is { } ex) throw ex;
        Calls.Add(url.ToString());
        return Task.FromResult(route(url) ?? FetchResult.Error(FetchStatus.NotFound, Err.NotFound, 404));
    }
}

/// <summary>
/// Đi chợ V3 — quản trị nguồn hoàn toàn qua luồng quản trị (không code theo tên siêu thị, không khởi động lại):
/// chính sách miền SQL, schema 2 + bộ đọc chung, khảo sát, chạy thử, kích hoạt, khám phá, cập nhật theo lô có checkpoint, huỷ, thu hồi miền, 429.
/// Mọi trang là fixture tất định trong bộ nhớ (miền *.lintin.test) — kết quả ở đây là kết quả FIXTURE, không phải live.
/// </summary>
public sealed class GroceryV3Tests : IAsyncLifetime
{
    private readonly string _dbName = $"LHT_GroceryV3_{Guid.NewGuid():N}";
    private readonly ManualClock _clock = new(new DateTimeOffset(2026, 12, 13, 3, 0, 0, TimeSpan.Zero));
    private readonly Guid _admin = Guid.CreateVersion7();

    private sealed class Mon(GroceryOptions o) : IOptionsMonitor<GroceryOptions>
    {
        public GroceryOptions CurrentValue => o;
        public GroceryOptions Get(string? name) => o;
        public IDisposable? OnChange(Action<GroceryOptions, string?> listener) => null;
    }

    private readonly GroceryOptions _options = new() { ShowTestData = true, ApprovedHosts = ["winmart.vn"], MaxChangePercent = 50, BlockedHosts = ["blocked.lintin.test"] };

    private AppDbContext CreateDb() => new(new DbContextOptionsBuilder<AppDbContext>()
        .UseSqlServer(TestDb.ConnStr(_dbName), sql => sql.EnableRetryOnFailure()).AddInterceptors(new AuditInterceptor(TimeProvider.System)).Options);

    private sealed record Svc(AppDbContext Db, GroceryJobQueue Queue, GroceryAdminService Admin, GroceryJobExecutor Exec, GroceryHostPolicyService Hosts,
        GroceryHostAllowList Allow) : IAsyncDisposable
    {
        public ValueTask DisposeAsync() => Db.DisposeAsync();
    }

    private Svc Make(IGroceryFetcher f, bool withV3 = true)
    {
        var db = CreateDb();
        var mon = new Mon(_options);
        var queue = new GroceryJobQueue(db, _clock);
        var ingest = new GroceryIngestService(db, _clock) { MaxChangePercent = 50 };
        var runner = new GroceryRunner(f, GroceryRegistration.Adapters, _clock, (_, _) => Task.CompletedTask);
        var allow = new GroceryHostAllowList();
        var gate = new GroceryHostGate(db, mon, _clock, allow, (_, _) => Task.CompletedTask);
        var v3 = new GroceryV3Executor(db, queue, ingest, runner, f, gate, new AngleSharpGroceryHtml(), _clock) { DelayOverride = _ => TimeSpan.Zero };
        var exec = new GroceryJobExecutor(db, queue, ingest, runner, _clock) { DelayOverride = _ => TimeSpan.Zero, V3 = withV3 ? v3 : null, HostGate = gate };
        return new Svc(db, queue, new GroceryAdminService(db, queue, mon, _clock, new AngleSharpSelectorChecker()), exec, new GroceryHostPolicyService(db, mon, _clock), allow);
    }

    public async Task InitializeAsync()
    {
        await using var db = CreateDb();
        await db.Database.MigrateAsync();
        await new GrocerySeeder(db).SeedAsync(default);
    }

    public async Task DisposeAsync()
    {
        await using var db = CreateDb();
        await db.Database.EnsureDeletedAsync();
    }

    private static async Task<List<JobExecution>> DrainAsync(Svc s, Guid sourceId, string owner = "w1")
    {
        var done = new List<JobExecution>();
        while (await s.Queue.ClaimAsync(owner, sourceId, default) is { } job) done.Add(await s.Exec.ExecuteAsync(job, owner, default));
        return done;
    }

    private async Task<Guid> ApproveHostAsync(Svc s, string host, int perDay = 5000, List<string>? prefixes = null)
    {
        var p = await s.Hosts.RequestAsync(_admin, new HostPolicyRequest { Host = host, PathPrefixes = prefixes, Reason = "nguồn mới" }, default);
        Assert.Equal(GroceryHostPolicyService.Pending, p.Status);
        var ok = await s.Hosts.ApproveAsync(p.Id, _admin, new HostPolicyRequest { Host = host, Basis = "fixture: đã đọc robots + điều khoản", MaxRequestsPerDay = perDay }, default);
        Assert.Equal(GroceryHostPolicyService.Approved, ok.Status);
        return p.Id;
    }

    /// <summary>Đúng luồng màn hình: duyệt miền → tạo nháp (bộ đọc chung) → khảo sát URL mẫu → chạy thử → kích hoạt (xác nhận giá) → bật thu thập.</summary>
    private async Task<Guid> OnboardAsync(IGroceryFetcher f, string key, SourceConfigDoc cfg, string sampleUrl, bool approveHost = true)
    {
        await using var s = Make(f);
        if (approveHost) await ApproveHostAsync(s, cfg.Host);
        var dto = await s.Admin.CreateAsync(_admin, new CreateSourceRequest { Key = key, Name = key, Config = cfg, Reason = "test" }, default);
        Assert.Equal(GroceryV3.GenericAdapter, dto.AdapterKey);
        Assert.Equal("draft", dto.Latest!.Status);
        Assert.False(dto.CollectEnabled);
        Assert.False(dto.DisplayEnabled);

        var ins = await s.Admin.InspectAsync(dto.Id, _admin, new GroceryAdminService.InspectRequest { Urls = [sampleUrl] }, default);
        Assert.Equal(JobStatus.Succeeded, Assert.Single(await DrainAsync(s, dto.Id)).Status);
        var insJob = await s.Admin.JobAsync(ins.JobIds[0], default);
        Assert.True(insJob.Report!.Value.GetProperty("pages")[0].GetProperty("techniques").GetArrayLength() > 0, insJob.Report.Value.ToString()[..Math.Min(600, insJob.Report.Value.ToString().Length)]);

        await s.Admin.PreviewAsync(dto.Id, 1, _admin, default);
        var pv = Assert.Single(await DrainAsync(s, dto.Id));
        Assert.True(pv.Status == JobStatus.Succeeded, $"chạy thử {key}: {pv.Status} {pv.ErrorCode}");
        await s.Admin.ActivateAsync(dto.Id, 1, _admin, default, new ActivateRequest { ConfirmPrices = true, Reason = "đã đối chiếu mẫu" });
        await s.Admin.PatchAsync(dto.Id, _admin, new PatchSourceRequest { CollectEnabled = true }, default);
        return dto.Id;
    }

    /// <summary>Chạy ngay (discover nếu chưa có mục tiêu) rồi cập nhật giá.</summary>
    private async Task<List<JobExecution>> RunAsync(IGroceryFetcher f, Guid id)
    {
        await using var s = Make(f);
        await s.Admin.RunNowAsync(id, _admin, default);
        var r = await DrainAsync(s, id);
        _clock.Now = _clock.Now.AddMinutes(1);
        return r;
    }

    private async Task<long?> PriceAsync(Guid sourceId, string sku, string store)
    {
        await using var db = CreateDb();
        return await (from o in db.Set<GroceryOffer>() join l in db.Set<GroceryListing>() on o.ListingId equals l.Id join st in db.Set<GroceryStore>() on o.StoreId equals st.Id
                      where l.SourceId == sourceId && l.SourceSku == sku && st.Code == store select (long?)o.PriceVnd).FirstOrDefaultAsync();
    }

    // ───────────── Fixture HTML: ba website khác cấu trúc, không có code riêng ─────────────

    private const string HostC = "cho-c.lintin.test", HostD = "cho-d.lintin.test", HostE = "cho-e.lintin.test", HostF = "cho-f.lintin.test";

    private static string Card(string sku, string name, string price, string? old = null) =>
        $"<div class=\"card\" data-sku=\"{sku}\"><h3 class=\"title\">{name}</h3><span class=\"now\">{price}</span>{(old is null ? "" : $"<del class=\"old\">{old}</del>")}<a class=\"go\" href=\"/p/{sku.ToLowerInvariant()}\">Xem</a></div>";

    private static string Page(string body) => $"<!doctype html><html><head><title>t</title><script>window.x=1</script></head><body><main>{body}</main></body></html>";

    /// <summary>Nguồn C: trang danh mục HTML, đọc thẳng thẻ sản phẩm (CSS), phân trang ?page=, chi nhánh qua ?branch=.</summary>
    private static FetchResult? SiteC(Uri u, Dictionary<string, long>? q2Prices = null)
    {
        if (u.Host != HostC || u.AbsolutePath != "/danh-muc/thit") return null;
        var q = System.Web.HttpUtility.ParseQueryString(u.Query);
        var branch = q["branch"];
        var page = q["page"] ?? "1";
        var p1 = branch == "q2" ? 92000 : 89000;
        return page switch
        {
            "1" => RouteFetcher.Html(Page("<div class=\"grid\">" + Card("C1", "Thịt ba rọi heo 500g", $"{p1:N0}đ".Replace(',', '.'), "99.000đ") + Card("C2", "Sườn non heo 500g", "120.000đ")
                + Card("C3", "Thịt nạc dăm heo 300g", "Liên hệ") + "</div>")),
            "2" => RouteFetcher.Html(Page("<div class=\"grid\">" + Card("C4", "Thịt bò thăn 250g", "150.000đ") + Card("C5", "Ức gà phi lê 500g", "65.000đ") + "</div>")),
            _ => RouteFetcher.Html(Page("<div class=\"grid\"><p>Hết sản phẩm</p></div>")),
        };
    }

    private static SourceConfigDoc ConfigC()
    {
        var c = GroceryTemplates.Base(HostC);
        c.Stores =
        [
            new StoreScopeDoc { Code = "q1", Name = "Chi nhánh Q1", Region = "HCM", Channel = "online", Query = new() { ["branch"] = "q1" }, BranchVerified = true },
            new StoreScopeDoc { Code = "q2", Name = "Chi nhánh Q2", Region = "HCM", Channel = "online", Query = new() { ["branch"] = "q2" }, BranchVerified = true },
        ];
        c.Discovery = new DiscoveryDoc { Type = GroceryV3.Discovery.Category, Seeds = ["/danh-muc/thit"], Pagination = new PaginationDoc { Type = GroceryV3.Paging.PageParam, Param = "page", Start = 2, Max = 5 } };
        c.Extract = new ExtractDoc
        {
            From = GroceryV3.ExtractFrom.List, Type = GroceryV3.ExtractType.Css, Item = ".card",
            Fields = new() { ["sku"] = "@data-sku", ["name"] = ".title", ["price"] = ".now", ["listPrice"] = ".old", ["link"] = "a.go@href" },
        };
        return c;
    }

    /// <summary>Nguồn D: danh mục → trang chi tiết (CSS khác hẳn C), phân trang bằng liên kết "tiếp", link có utm và link ra miền khác.</summary>
    private static FetchResult? SiteD(Uri u)
    {
        if (u.Host != HostD) return null;
        string Detail(string sku, string name, string price) =>
            Page($"<section id=\"pd\" data-sku=\"{sku}\"><h1 class=\"pd-name\">{name}</h1><b class=\"pd-price\">{price}</b><span class=\"pd-stock\">Còn hàng</span></section>");
        return u.PathAndQuery switch
        {
            "/nhom/sua" => RouteFetcher.Html(Page("<ul><li><a class=\"sp\" href=\"/sp/sua-tuoi-1l?utm_source=fb\">Sữa</a></li><li><a class=\"sp\" href=\"/sp/sua-chua-4-hop\">SC</a></li>"
                + "<li><a href=\"/gioi-thieu\">GT</a></li></ul><a rel=\"next\" href=\"/nhom/sua?trang=2\">Sau</a>")),
            "/nhom/sua?trang=2" => RouteFetcher.Html(Page("<ul><li><a class=\"sp\" href=\"/sp/sua-dau-nanh-1l\">SDN</a></li><li><a class=\"sp\" href=\"https://evil.example/sp/x\">X</a></li>"
                + "<li><a class=\"sp\" href=\"/sp/sua-tuoi-1l\">trùng</a></li></ul><a rel=\"next\" href=\"/nhom/sua\">Về đầu</a>")),
            "/sp/sua-tuoi-1l" => RouteFetcher.Html(Detail("D77", "Sữa tươi không đường hộp 1L", "32.500 ₫")),
            "/sp/sua-chua-4-hop" => RouteFetcher.Html(Detail("D78", "Sữa chua có đường lốc 4 hộp x 100g", "24.000 ₫")),
            "/sp/sua-dau-nanh-1l" => RouteFetcher.Html(Detail("D79", "Sữa đậu nành chai 1L", "28.000 ₫")),
            _ => null,
        };
    }

    private static SourceConfigDoc ConfigD()
    {
        var c = GroceryTemplates.Base(HostD);
        c.Discovery = new DiscoveryDoc
        {
            Type = GroceryV3.Discovery.Category, Seeds = ["/nhom/sua"], ProductLink = "a.sp@href", IncludePathPrefixes = ["/sp/"],
            Pagination = new PaginationDoc { Type = GroceryV3.Paging.NextLink, Selector = "a[rel=next]@href" },
        };
        c.Extract = new ExtractDoc
        {
            From = GroceryV3.ExtractFrom.Detail, Type = GroceryV3.ExtractType.Css, Item = "section#pd", InStockText = "Còn hàng", OutOfStockText = "Hết hàng",
            Fields = new() { ["sku"] = "@data-sku", ["name"] = "h1.pd-name", ["price"] = ".pd-price", ["stock"] = ".pd-stock" },
        };
        return c;
    }

    /// <summary>Nguồn E: sitemap XML → trang chi tiết JSON-LD Product/Offer.</summary>
    private static FetchResult? SiteE(Uri u, int count = 3, Func<int, long>? price = null)
    {
        if (u.Host != HostE && u.Host != "cho-g.lintin.test") return null;
        var host = u.Host;
        if (u.AbsolutePath == "/sitemap.xml")
        {
            var sb = new StringBuilder("<?xml version=\"1.0\"?><urlset xmlns=\"http://www.sitemaps.org/schemas/sitemap/0.9\">");
            for (var i = 1; i <= count; i++) sb.Append($"<url><loc>https://{host}/p/mat-hang-{i}</loc></url>");
            sb.Append("<url><loc>https://evil.example/p/1</loc></url>");
            sb.Append($"<url><loc>https://{host}/p/mat-hang-1?utm_campaign=x</loc></url></urlset>");
            return RouteFetcher.Html(sb.ToString());
        }
        if (u.AbsolutePath.StartsWith("/p/mat-hang-") && int.TryParse(u.AbsolutePath["/p/mat-hang-".Length..], out var n) && n >= 1 && n <= count)
        {
            var ld = JsonSerializer.Serialize(new Dictionary<string, object>
            {
                ["@context"] = "https://schema.org", ["@type"] = "Product", ["name"] = $"Gạo thơm túi 5kg loại {n}", ["sku"] = $"E-{n}",
                ["offers"] = new Dictionary<string, object> { ["@type"] = "Offer", ["price"] = (price?.Invoke(n) ?? 150000 + n).ToString(), ["priceCurrency"] = "VND", ["availability"] = "https://schema.org/InStock" },
            });
            return RouteFetcher.Html(Page($"<script type=\"application/ld+json\">{ld}</script><h1>Gạo {n}</h1>"));
        }
        return null;
    }

    private static SourceConfigDoc ConfigE(string host = HostE, int perRun = 200)
    {
        var c = GroceryTemplates.Base(host);
        c.Discovery = new DiscoveryDoc { Type = GroceryV3.Discovery.Sitemap, Seeds = ["/sitemap.xml"], IncludePathPrefixes = ["/p/"] };
        c.Extract = new ExtractDoc { From = GroceryV3.ExtractFrom.Detail, Type = GroceryV3.ExtractType.JsonLd };
        c.Limits = new LimitsDoc { MaxDetailPagesPerRun = perRun, MaxRequestsPerDay = 5000 };
        return c;
    }

    // ───────────────────────────── Ma trận kiểm thử mục 4 ─────────────────────────────

    [Fact]
    public async Task V3_CaiDat_luu_SQL_uu_tien_hon_appsettings()
    {
        await using var db = CreateDb();
        var mon = new Mon(_options);
        var svc = new GrocerySettingsService(db, mon, _clock);
        var d = await svc.GetAsync(default);
        Assert.False(d.FromDatabase);
        Assert.Equal(50, d.MaxChangePercent);
        await Assert.ThrowsAsync<AppException>(() => svc.UpdateAsync(_admin, new GrocerySettingsRequest { StaleHours = 0, MaxChangePercent = 50 }, default));
        await Assert.ThrowsAsync<AppException>(() => svc.UpdateAsync(_admin, new GrocerySettingsRequest { StaleHours = 24, MaxChangePercent = 1 }, default));

        Assert.True((await svc.UpdateAsync(_admin, new GrocerySettingsRequest { StaleHours = 48, MaxChangePercent = 20 }, default)).FromDatabase);
        Assert.Equal(48, (await new GroceryQueryService(db, mon, _clock).GetConfigAsync(default)).StaleHours);
        var ingest = new GroceryIngestService(db, _clock) { MaxChangePercent = 50, UseDbSettings = true };
        Assert.Equal(20, await GrocerySettingsService.MaxChangePercentAsync(db, ingest.MaxChangePercent, default));

        await svc.UpdateAsync(_admin, new GrocerySettingsRequest { StaleHours = 12, MaxChangePercent = 30 }, default);
        Assert.Equal(1, await db.Set<GrocerySettings>().CountAsync());
        Assert.Equal(2, await db.Set<GroceryAuditEvent>().CountAsync(a => a.Action == "settings.update"));
    }

    [Fact]
    public async Task V3_AutoEnableDefaults_bat_san_WinMart_mot_lan_va_lap_lich_ngay()
    {
        await using var db = CreateDb();
        var on = Options.Create(new GroceryOptions { AutoEnableDefaults = true });
        // Máy chủ cũ: quản trị đã bấm "Chạy thử" v1 (không còn "draft") nhưng chưa kích hoạt → vẫn được bật
        var wmId = (await db.Set<GrocerySource>().FirstAsync(x => x.Key == "winmart")).Id;
        await db.Set<GrocerySourceVersion>().Where(v => v.SourceId == wmId).ExecuteUpdateAsync(u => u.SetProperty(v => v.Status, "failed"));
        await new GrocerySeeder(db, on).SeedAsync(default);
        var wm = await db.Set<GrocerySource>().AsNoTracking().FirstAsync(x => x.Key == "winmart");
        Assert.True(wm.CollectEnabled && wm.ScheduleEnabled && wm.DisplayEnabled);
        Assert.Equal(1, wm.ActiveConfigVersion);
        Assert.Equal("active", (await db.Set<GrocerySourceVersion>().AsNoTracking().FirstAsync(v => v.SourceId == wm.Id)).Status);
        // GO! / BHX cần JavaScript → không bật
        Assert.False((await db.Set<GrocerySource>().AsNoTracking().FirstAsync(x => x.Key == "go")).CollectEnabled);

        // Quản trị tắt → khởi động lại không bật lại
        var tracked = await db.Set<GrocerySource>().FirstAsync(x => x.Key == "winmart");
        tracked.CollectEnabled = false;
        await db.SaveChangesAsync();
        db.ChangeTracker.Clear();
        await new GrocerySeeder(db, on).SeedAsync(default);
        Assert.False((await db.Set<GrocerySource>().AsNoTracking().FirstAsync(x => x.Key == "winmart")).CollectEnabled);
    }

    [Fact]
    public async Task V3_01_Three_new_sources_different_html_and_jsonld_configured_only_through_admin_flow()
    {
        var f = new RouteFetcher(u => SiteC(u) ?? SiteD(u) ?? SiteE(u));
        var c = await OnboardAsync(f, "cho-c", ConfigC(), $"https://{HostC}/danh-muc/thit?branch=q1");
        var d = await OnboardAsync(f, "cho-d", ConfigD(), $"https://{HostD}/sp/sua-tuoi-1l");
        var e = await OnboardAsync(f, "cho-e", ConfigE(), $"https://{HostE}/p/mat-hang-1");

        // Nguồn C: 2 chi nhánh — lượt 1 khám phá, lượt 2 cập nhật giá
        Assert.All(await RunAsync(f, c), r => Assert.Equal(JobStatus.Succeeded, r.Status));
        Assert.All(await RunAsync(f, c), r => Assert.Contains(r.Status, new[] { JobStatus.Succeeded, JobStatus.Partial }));
        Assert.Equal(89000, await PriceAsync(c, "C1", "q1"));
        Assert.Equal(92000, await PriceAsync(c, "C1", "q2")); // cùng SKU, hai chi nhánh, hai giá riêng
        Assert.Equal(65000, await PriceAsync(c, "C5", "q1"));  // trang 2 (phân trang ?page=)

        // Nguồn D: danh mục → chi tiết; link utm trùng, link ngoài miền, vòng "Về đầu" bị chặn
        await RunAsync(f, d);
        await using (var db = CreateDb())
        {
            var targets = await db.Set<GroceryCrawlTarget>().Where(t => t.SourceId == d).Select(t => t.Url).ToListAsync();
            Assert.Equal(3, targets.Count);
            Assert.DoesNotContain(targets, t => t.Contains("utm_") || t.Contains("evil.example") || t.Contains("gioi-thieu"));
        }
        var dr = await RunAsync(f, d);
        await using (var db = CreateDb())
        {
            var iss = await db.Set<GroceryIssue>().Where(i => i.SourceId == d).Select(i => i.Code + " " + i.Url + " " + i.Detail).ToListAsync();
            Assert.True(await PriceAsync(d, "D77", WebDefaultScope) == 32500, string.Join(" | ", dr.Select(r => r.Status + ":" + r.ErrorCode)) + " || " + string.Join(" | ", iss));
        }
        Assert.Equal(24000, await PriceAsync(d, "D78", WebDefaultScope));

        // Nguồn E: sitemap + JSON-LD
        await RunAsync(f, e);
        await RunAsync(f, e);
        Assert.Equal(150001, await PriceAsync(e, "E-1", WebDefaultScope));
        Assert.Equal(150003, await PriceAsync(e, "E-3", WebDefaultScope));
        await using (var db = CreateDb())
        {
            Assert.Equal(3, await db.Set<GroceryCrawlTarget>().CountAsync(t => t.SourceId == e)); // ngoài miền + utm trùng bị loại
            // Nhật ký quản trị: ai / lúc nào / phiên bản cho tạo, chạy thử, kích hoạt
            var audit = await db.Set<GroceryAuditEvent>().Where(a => a.SourceId == e).Select(a => a.Action).ToListAsync();
            Assert.Contains("source.create", audit);
            Assert.Contains("version.activate", audit);
            Assert.All(await db.Set<GroceryAuditEvent>().Where(a => a.SourceId == e).ToListAsync(), a => Assert.Equal(_admin, a.ActorUserId));
        }
    }

    [Fact]
    public async Task V3_02_Missing_price_saves_catalog_only_never_price_zero_and_catalog_only_mode()
    {
        var f = new RouteFetcher(u => SiteC(u) ?? (u.Host == HostF ? RouteFetcher.Html(Page(
            "<div class=\"product\" data-sku=\"F1\"><p class=\"name\">Cải ngọt Đà Lạt 300g</p><p class=\"price\"></p></div>"
            + "<div class=\"product\" data-sku=\"F2\"><p class=\"name\">Cà chua bi 250g</p><p class=\"price\">Liên hệ</p></div>"
            + "<div class=\"product\" data-sku=\"F3\"><p class=\"name\">Hành lá 100g</p><p class=\"price\">0đ</p></div>")) : null));
        // Kiểu FujiMart: chỉ danh mục — không cần xác nhận giá, không sinh giá
        var cfgF = GroceryTemplates.Base(HostF);
        cfgF.Mode = GroceryV3.Modes.CatalogOnly;
        cfgF.Discovery = new DiscoveryDoc { Type = GroceryV3.Discovery.List, Seeds = ["/hang/rau"] };
        cfgF.Extract = new ExtractDoc { From = GroceryV3.ExtractFrom.List, Type = GroceryV3.ExtractType.Css, Item = ".product", Fields = new() { ["sku"] = "@data-sku", ["name"] = ".name", ["price"] = ".price" } };
        var fid = await OnboardAsync(f, "cho-f", cfgF, $"https://{HostF}/hang/rau");
        var runs = await RunAsync(f, fid);
        Assert.Equal(JobStatus.Succeeded, Assert.Single(runs).Status); // danh sách cố định → nạp mục tiêu, cập nhật ngay
        await using (var db = CreateDb())
        {
            Assert.Equal(3, await db.Set<GroceryListing>().CountAsync(l => l.SourceId == fid));
            Assert.Equal(0, await db.Set<GroceryOffer>().CountAsync(o => db.Set<GroceryListing>().Any(l => l.Id == o.ListingId && l.SourceId == fid)));
        }

        // Chế độ có giá: "Liên hệ" của nguồn C → lưu danh mục C3, không có giá, không vào giỏ
        var c = await OnboardAsync(f, "cho-c", ConfigC(), $"https://{HostC}/danh-muc/thit?branch=q1");
        await RunAsync(f, c);
        await RunAsync(f, c);
        await using (var db = CreateDb())
        {
            Assert.True(await db.Set<GroceryListing>().AnyAsync(l => l.SourceId == c && l.SourceSku == "C3"));
            Assert.Null(await PriceAsync(c, "C3", "q1"));
            Assert.False(await db.Set<GroceryOffer>().AnyAsync(o => o.PriceVnd <= 0));
            Assert.False(await db.Set<GroceryPriceHistory>().AnyAsync(h => h.PriceVnd <= 0));
        }
    }

    [Fact]
    public async Task V3_03_1200_urls_at_200_per_run_cover_all_in_6_runs_with_crash_and_resume_mid_run()
    {
        const int total = 1200;
        var f = new RouteFetcher(u => SiteE(u, total));
        var id = await OnboardAsync(f, "cho-g", ConfigE("cho-g.lintin.test", 200), "https://cho-g.lintin.test/p/mat-hang-1");
        var disc = Assert.Single(await RunAsync(f, id));
        Assert.Equal(JobStatus.Succeeded, disc.Status);
        await using (var db = CreateDb()) Assert.Equal(total, await db.Set<GroceryCrawlTarget>().CountAsync(t => t.SourceId == id));

        for (var run = 1; run <= 6; run++)
        {
            await using var s = Make(f);
            var acc = await s.Admin.RunNowAsync(id, _admin, default);
            var job = await s.Queue.ClaimAsync("w1", id, default);
            Assert.NotNull(job);
            Assert.Equal(GroceryV3.Kinds.Refresh, job!.Kind);
            var before = f.Calls.Count;
            if (run == 2)
            {
                // Worker chết giữa lượt (sau 50 trang): lượt giữ nguyên danh sách cố định, chạy tiếp từ checkpoint, không làm lại từ đầu
                f.Crash = (_, n) => n == before + 50 ? new OperationCanceledException("kill") : null;
                await Assert.ThrowsAnyAsync<OperationCanceledException>(() => s.Exec.ExecuteAsync(job, "w1", default));
                f.Crash = null;
                _clock.Now = _clock.Now.Add(GroceryJobQueue.Lease).AddSeconds(5);
                await using var s2 = Make(f);
                var resumed = await s2.Queue.ClaimAsync("w2", id, default);
                Assert.Equal(job.Id, resumed!.Id);
                var r2 = await s2.Exec.ExecuteAsync(resumed, "w2", default);
                Assert.Equal(JobStatus.Succeeded, r2.Status);
                Assert.Equal(200, f.Calls.Count - before); // 50 trước khi chết + 150 sau khi tiếp tục — không tải lại 50 trang đầu
                Assert.Equal(200, f.Calls.Skip(before).Distinct().Count());
            }
            else
            {
                var r = await s.Exec.ExecuteAsync(job, "w1", default);
                Assert.Equal(JobStatus.Succeeded, r.Status);
                Assert.Equal(200, f.Calls.Count - before);
            }
            _clock.Now = _clock.Now.AddMinutes(1);
        }
        await using (var db = CreateDb())
        {
            Assert.Equal(total, await db.Set<GroceryCrawlTarget>().CountAsync(t => t.SourceId == id && t.LastSuccessAt != null));
            Assert.Equal(total, await db.Set<GroceryListing>().CountAsync(l => l.SourceId == id));
            var items = await db.Set<GroceryRunItem>().CountAsync(i => db.Set<GroceryJob>().Any(j => j.Id == i.JobId && j.SourceId == id));
            Assert.Equal(total, items); // mỗi mục tiêu đúng một lần trong 6 lượt
        }
        // Lượt 7: chưa mục nào đến hạn → không tải gì
        var before7 = f.Calls.Count;
        var r7 = Assert.Single(await RunAsync(f, id));
        Assert.Equal(GroceryV3.Err.NoTargets, r7.ErrorCode);
        Assert.Equal(before7, f.Calls.Count);
    }

    [Fact]
    public async Task V3_04_Rerun_no_duplicate_history_fetch_error_does_not_extend_old_price_and_429_pauses()
    {
        var down = false;
        var f = new RouteFetcher(u => down && u.AbsolutePath == "/p/mat-hang-2" ? FetchResult.Error(FetchStatus.Transient, Err.Transient, 503) : SiteE(u));
        var e = await OnboardAsync(f, "cho-e", ConfigE(), $"https://{HostE}/p/mat-hang-1");
        await RunAsync(f, e);
        await RunAsync(f, e);
        int history;
        DateTimeOffset confirmed2;
        await using (var db = CreateDb())
        {
            history = await db.Set<GroceryPriceHistory>().CountAsync();
            confirmed2 = await (from o in db.Set<GroceryOffer>() join l in db.Set<GroceryListing>() on o.ListingId equals l.Id where l.SourceSku == "E-2" select o.ConfirmedAt).FirstAsync();
        }
        // Một ngày sau: chạy lại (cùng giá) → không thêm lịch sử; trang E-2 lỗi → KHÔNG gia hạn thời điểm xác nhận giá cũ
        _clock.Now = _clock.Now.AddHours(23);
        down = true;
        var rr = Assert.Single(await RunAsync(f, e));
        Assert.Equal(JobStatus.Partial, rr.Status);
        await using (var db = CreateDb())
        {
            Assert.Equal(history, await db.Set<GroceryPriceHistory>().CountAsync());
            var c2 = await (from o in db.Set<GroceryOffer>() join l in db.Set<GroceryListing>() on o.ListingId equals l.Id where l.SourceSku == "E-2" select o.ConfirmedAt).FirstAsync();
            Assert.Equal(confirmed2, c2);
            var c1 = await (from o in db.Set<GroceryOffer>() join l in db.Set<GroceryListing>() on o.ListingId equals l.Id where l.SourceSku == "E-1" select o.ConfirmedAt).FirstAsync();
            Assert.True(c1 > confirmed2);
            Assert.True(await db.Set<GroceryCrawlTarget>().AnyAsync(t => t.SourceId == e && t.ErrorCount == 1 && t.LastErrorCode == Err.Transient)); // lùi hạn, không xoá
            Assert.Equal(3, await db.Set<GroceryListing>().CountAsync(l => l.SourceId == e)); // lỗi mạng không xoá sản phẩm
            Assert.Equal(36, (await db.Set<GrocerySource>().FirstAsync(x => x.Id == e)).MaxPriceAgeHours); // giá quá 36 giờ không được dùng
        }

        // 429 → lượt hoãn, nguồn tạm dừng; cổng chặn mọi yêu cầu kế tiếp
        _clock.Now = _clock.Now.AddHours(23);
        down = false;
        var f429 = new RouteFetcher(u => FetchResult.Error(FetchStatus.RateLimited, Err.RateLimited, 429, TimeSpan.FromMinutes(45)));
        var r429 = Assert.Single(await RunAsync(f429, e));
        Assert.Equal(JobStatus.Deferred, r429.Status);
        Assert.Single(f429.Calls); // dừng ngay sau 429, không thử tiếp các URL khác
        await using (var db = CreateDb()) Assert.True((await db.Set<GrocerySource>().FirstAsync(x => x.Id == e)).PausedUntil > _clock.Now);
    }

    [Fact]
    public async Task V3_05_Unapproved_and_blocked_domain_revoke_mid_run_and_cancel_job()
    {
        var f = new RouteFetcher(u => SiteE(u, 50));
        await using (var s = Make(f))
        {
            // Miền chưa duyệt: không lưu được cấu hình (lỗi đúng trường)
            var ex = await Assert.ThrowsAsync<AppException>(() => s.Admin.CreateAsync(_admin, new CreateSourceRequest { Key = "cho-x", Name = "x", Config = ConfigE() }, default));
            Assert.Contains("host", JsonSerializer.Serialize(ex.Details));
            // Miền bị cấm cấp máy chủ: không gửi duyệt được trong app
            await Assert.ThrowsAsync<AppException>(() => s.Hosts.RequestAsync(_admin, new HostPolicyRequest { Host = "blocked.lintin.test" }, default));
            // IP / localhost / cổng riêng không phải tên miền công khai
            await Assert.ThrowsAsync<AppException>(() => s.Hosts.RequestAsync(_admin, new HostPolicyRequest { Host = "127.0.0.1" }, default));
            await Assert.ThrowsAsync<AppException>(() => s.Hosts.RequestAsync(_admin, new HostPolicyRequest { Host = "localhost" }, default));
            // Duyệt cần căn cứ
            var p = await s.Hosts.RequestAsync(_admin, new HostPolicyRequest { Host = HostE }, default);
            await Assert.ThrowsAsync<AppException>(() => s.Hosts.ApproveAsync(p.Id, _admin, new HostPolicyRequest { Host = HostE }, default));
            await s.Hosts.ApproveAsync(p.Id, _admin, new HostPolicyRequest { Host = HostE, Basis = "fixture", MaxRequestsPerDay = 5000 }, default);
        }
        var e = await OnboardAsync(f, "cho-e", ConfigE(HostE, 40), $"https://{HostE}/p/mat-hang-1", approveHost: false);
        await RunAsync(f, e); // khám phá 50 mục tiêu

        // Thu hồi miền GIỮA lượt: dừng trước yêu cầu mạng kế tiếp, không ghi thêm
        await using (var s = Make(f))
        {
            await s.Admin.RunNowAsync(e, _admin, default);
            var job = (await s.Queue.ClaimAsync("w1", e, default))!;
            var policyId = (await s.Hosts.ListAsync(default)).Single(x => x.Host == HostE).Id;
            var start = f.Calls.Count;
            var revoked = false;
            f.Crash = (_, n) =>
            {
                if (n == start + 5 && !revoked)
                {
                    revoked = true;
                    var s2 = Make(f);
                    s2.Hosts.RevokeAsync(policyId, _admin, "điều khoản thay đổi", default).GetAwaiter().GetResult();
                    s2.Db.Dispose();
                }
                return null;
            };
            var r = await s.Exec.ExecuteAsync(job, "w1", default);
            f.Crash = null;
            Assert.Equal(JobStatus.Canceled, r.Status);
            Assert.Contains(r.ErrorCode, new[] { GroceryV3.Err.Canceled, GroceryV3.Err.HostRevoked });
            Assert.Equal(6, f.Calls.Count - start); // trang thứ 6 đã gửi trước khi thu hồi; không có yêu cầu thứ 7
            // Miền đã thu hồi: chạy ngay / kích hoạt bị từ chối; khởi động lại (seed từ cấu hình) KHÔNG duyệt lại
            await Assert.ThrowsAnyAsync<AppException>(() => s.Admin.RunNowAsync(e, _admin, default));
            Assert.Equal(0, await s.Hosts.SeedFromSettingsAsync([HostE], default));
            Assert.Equal(GroceryHostPolicyService.Revoked, (await s.Hosts.ListAsync(default)).Single(x => x.Host == HostE).Status);
        }
        await using (var db = CreateDb())
        {
            var written = await db.Set<GroceryRunItem>().CountAsync(i => i.Status == "ok");
            Assert.True(written <= 5, $"đã ghi {written} mục");
            Assert.True(await db.Set<GroceryAuditEvent>().AnyAsync(a => a.Action == "host.revoke" && a.Reason == "điều khoản thay đổi"));
        }
    }

    [Fact]
    public async Task V3_06_Cancel_queued_and_running_job_pause_and_missing_reader_keeps_others_running()
    {
        var f = new RouteFetcher(u => SiteE(u, 30) ?? SiteD(u));
        var e = await OnboardAsync(f, "cho-e", ConfigE(HostE, 30), $"https://{HostE}/p/mat-hang-1");
        var d = await OnboardAsync(f, "cho-d", ConfigD(), $"https://{HostD}/sp/sua-tuoi-1l");
        await RunAsync(f, e);
        await using (var s = Make(f))
        {
            // Huỷ lượt đang chờ
            var q = await s.Admin.RunNowAsync(e, _admin, default);
            var dto = await s.Admin.CancelJobAsync(q.JobIds[0], _admin, "thử huỷ", default);
            Assert.Equal(JobStatus.Canceled, dto.Status);
            Assert.Null(await s.Queue.ClaimAsync("w1", e, default));
            // Huỷ lượt đang chạy: dừng trước yêu cầu kế tiếp
            _clock.Now = _clock.Now.AddMinutes(1);
            var q2 = await s.Admin.RunNowAsync(e, _admin, default, new RunRequestDto { RequestKey = "huy-dang-chay-01" });
            var job = (await s.Queue.ClaimAsync("w1", e, default))!;
            var start = f.Calls.Count;
            f.Crash = (_, n) =>
            {
                if (n == start + 3) { var s2 = Make(f); s2.Admin.CancelJobAsync(q2.JobIds[0], _admin, "dừng", default).GetAwaiter().GetResult(); s2.Db.Dispose(); }
                return null;
            };
            var r = await s.Exec.ExecuteAsync(job, "w1", default);
            f.Crash = null;
            Assert.Equal(JobStatus.Canceled, r.Status);
            Assert.Equal(4, f.Calls.Count - start);
            // Tạm dừng: không chạy ngay được, bỏ lượt chờ
            await s.Admin.PatchAsync(e, _admin, new PatchSourceRequest { Pause = true, Reason = "bảo trì" }, default);
            await Assert.ThrowsAsync<AppException>(() => s.Admin.RunNowAsync(e, _admin, default));
            await s.Admin.PatchAsync(e, _admin, new PatchSourceRequest { Resume = true }, default);
        }

        // Worker cũ chưa có bộ V3 / bộ đọc chung: lượt của nguồn đó lỗi rõ nguyên nhân, nguồn khác vẫn chạy
        _clock.Now = _clock.Now.AddMinutes(1);
        await using (var old = Make(f, withV3: false))
        {
            await old.Admin.RunNowAsync(d, _admin, default);
            var r = Assert.Single(await DrainAsync(old, d));
            Assert.Equal(JobStatus.Failed, r.Status);
            Assert.Equal(GroceryV3.Err.SchemaUnsupported, r.ErrorCode);
        }
        _clock.Now = _clock.Now.AddMinutes(1);
        Assert.All(await RunAsync(f, e), r => Assert.Contains(r.Status, new[] { JobStatus.Succeeded, JobStatus.Partial }));
        // Worker không hoạt động / không có bộ đọc → cảnh báo trên màn hình quản trị
        await using (var s = Make(f))
        {
            var src = await s.Admin.GetAsync(e, default);
            Assert.Contains(src.Warnings, w => w.Contains("orker", StringComparison.OrdinalIgnoreCase));
        }
    }

    [Fact]
    public async Task V3_07_Bad_selector_reports_field_draft_edit_does_not_touch_active_retest_rollback_and_old_version()
    {
        var f = new RouteFetcher(u => SiteC(u));
        var c = await OnboardAsync(f, "cho-c", ConfigC(), $"https://{HostC}/danh-muc/thit?branch=q1");
        await using var s = Make(f);
        // Selector sai: báo đúng trường, không tạo phiên bản
        var bad = ConfigC();
        bad.Extract!.Fields["price"] = "div[[";
        var ex = await Assert.ThrowsAsync<AppException>(() => s.Admin.PatchAsync(c, _admin, new PatchSourceRequest { Config = bad, BaseVersion = 1 }, default));
        Assert.Contains("extract.fields.price", JsonSerializer.Serialize(ex.Details));

        // Sửa nháp (v2) với selector giá trỏ sai chỗ: bản đang chạy vẫn v1; chạy thử v2 trượt → không kích hoạt được
        var wrong = ConfigC();
        wrong.Extract!.Fields["price"] = ".khong-co";
        var dto = await s.Admin.PatchAsync(c, _admin, new PatchSourceRequest { Config = wrong, BaseVersion = 1, ChangeNote = "đổi selector" }, default);
        Assert.Equal(1, dto.ActiveConfigVersion);
        Assert.Equal(2, dto.Latest!.Version);
        // Hai người cùng sửa từ v1 → 409
        await Assert.ThrowsAsync<AppException>(() => s.Admin.PatchAsync(c, _admin, new PatchSourceRequest { Config = ConfigC(), BaseVersion = 1 }, default));
        await Assert.ThrowsAsync<AppException>(() => s.Admin.ActivateAsync(c, 2, _admin, default, new ActivateRequest { ConfirmPrices = true }));
        await s.Admin.PreviewAsync(c, 2, _admin, default);
        var pv = Assert.Single(await DrainAsync(s, c));
        Assert.Equal(JobStatus.Failed, pv.Status);
        var job = await s.Admin.JobAsync(pv.JobId, default);
        Assert.False(job.Report!.Value.GetProperty("passed").GetBoolean());
        // Báo cáo chạy thử có giá trị gốc + giá trị chuẩn hoá + lý do
        Assert.Contains(job.Report.Value.GetProperty("items").EnumerateArray(), i => i.GetProperty("priceIssue").GetString() == Err.PriceMissing);

        // v3 đúng → chạy thử đạt; kích hoạt có giá cần xác nhận
        var good = ConfigC();
        good.Extract!.Fields["pack"] = ".title";
        await s.Admin.PatchAsync(c, _admin, new PatchSourceRequest { Config = good, BaseVersion = 2 }, default);
        await s.Admin.PreviewAsync(c, 3, _admin, default);
        Assert.Equal(JobStatus.Succeeded, Assert.Single(await DrainAsync(s, c)).Status);
        await Assert.ThrowsAsync<AppException>(() => s.Admin.ActivateAsync(c, 3, _admin, default, new ActivateRequest { ConfirmPrices = false }));
        var act = await s.Admin.ActivateAsync(c, 3, _admin, default, new ActivateRequest { ConfirmPrices = true });
        Assert.Equal(3, act.ActiveConfigVersion);
        // Quay lại bản tốt cũ (v1) — được phép vì từng chạy tốt
        var rb = await s.Admin.RollbackAsync(c, _admin, default, 1);
        Assert.Equal(1, rb.ActiveConfigVersion);
        // Kích hoạt lại v3 (bản cũ từng được kích hoạt) không cần chạy thử lại
        Assert.Equal(3, (await s.Admin.ActivateAsync(c, 3, _admin, default, new ActivateRequest { ConfirmPrices = true })).ActiveConfigVersion);
    }

    [Fact]
    public async Task V3_08_Settings_seed_is_idempotent_and_schema1_still_validates_against_sql_policy()
    {
        await using var s = Make(new RouteFetcher(_ => null));
        Assert.Equal(1, await s.Hosts.SeedFromSettingsAsync(["winmart.vn"], default));
        Assert.Equal(0, await s.Hosts.SeedFromSettingsAsync(["winmart.vn", "WINMART.vn"], default));
        Assert.Contains("winmart.vn", await s.Hosts.ApprovedHostsAsync(default));
        // Schema 1 + winmart-next vẫn tạo nháp được như trước (không đổi hash cấu hình cũ)
        var cfg1 = new SourceConfigDoc
        {
            Host = "winmart.vn", Paths = ["/products/vi-du--s10000000"], MaxPages = 1,
            Stores = [new StoreScopeDoc { Code = WebDefaultScope, Name = "Web", Region = "VN", Channel = "online" }],
        };
        var hashBefore = SourceConfigValidator.Hash("winmart-next", cfg1);
        Assert.DoesNotContain("discovery", SourceConfigValidator.Serialize(cfg1));
        var dto = await s.Admin.CreateAsync(_admin, new CreateSourceRequest { Key = "wm-test", Name = "WM", AdapterKey = "winmart-next", Config = cfg1 }, default);
        Assert.Equal("winmart-next", dto.AdapterKey);
        Assert.Equal(hashBefore, SourceConfigValidator.Hash("winmart-next", cfg1));
        // Schema 1 không được trộn quy tắc schema 2
        var mixed = new SourceConfigDoc { Host = "winmart.vn", Paths = ["/x"], Stores = cfg1.Stores, Discovery = new DiscoveryDoc() };
        Assert.Contains("schema", SourceConfigValidator.Validate("winmart-next", mixed, ["winmart.vn"], null).Keys);
    }

    // ───────────────────────────── Đơn vị (không SQL) ─────────────────────────────

    [Fact]
    public void V3_U1_Generic_reader_normalizes_and_never_turns_missing_or_struck_price_into_a_price()
    {
        var a = new GenericRulesAdapter();
        var cfg = ConfigC();
        var html = Page(Card("A1", "Dầu ăn chai 1L", "45.000đ", "50.000đ") + Card("A2", "Nước mắm lốc 6 chai x 500ml", "")
            + "<div class=\"card\" data-sku=\"A3\"><h3 class=\"title\">Bột ngọt gói 1kg</h3><del><span class=\"now\">70.000đ</span></del></div>"
            + Card("A4", "Đường cát 1kg", "Liên hệ") + "<div class=\"card\"><h3 class=\"title\">Không mã</h3><span class=\"now\">1.000đ</span></div>");
        var r = a.Parse(html, new Uri($"https://{HostC}/danh-muc/thit?branch=q1"), cfg);
        var bySku = r.Listings.ToDictionary(l => l.Sku);
        Assert.True(bySku["A1"].HasPrice);
        Assert.Equal(45000, bySku["A1"].PriceVnd);
        Assert.Equal(50000, bySku["A1"].ListPriceVnd);
        Assert.Equal($"https://{HostC}/p/a1", bySku["A1"].DetailUrl);
        Assert.Equal(1000, bySku["A1"].Pack.Ml);
        Assert.False(bySku["A2"].HasPrice);
        Assert.Equal(Err.PriceMissing, bySku["A2"].PriceIssue);
        Assert.Equal(6, bySku["A2"].Pack.PackCount); // lốc 6
        Assert.Equal("PRICE_STRIKETHROUGH", bySku["A3"].PriceIssue); // chỉ có giá gạch ngang
        Assert.Equal(1000, bySku["A3"].Pack.Grams);                // kg → g
        Assert.Equal(Err.PriceInvalid, bySku["A4"].PriceIssue);
        Assert.All(r.Listings.Where(l => !l.HasPrice), l => Assert.Equal(0, l.PriceVnd));
        Assert.Contains(r.ItemErrors, e => e.Code == Err.SkuMissing); // báo lỗi theo từng mặt hàng
        Assert.Equal("45.000đ", bySku["A1"].Raw!["price"]);          // giá trị gốc cạnh giá trị chuẩn hoá

        // Chế độ giá + missingPrice = reject → lỗi mặt hàng, không sinh listing
        cfg.Normalize = new NormalizeDoc { MissingPrice = "reject" };
        Assert.DoesNotContain(a.Parse(html, new Uri($"https://{HostC}/x"), cfg).Listings, l => l.Sku == "A2");

        // Giá có điều kiện + hạn khuyến mãi
        var cond = ConfigC();
        cond.Extract!.Fields["conditions"] = ".cond";
        cond.Extract.Fields["validUntil"] = ".until";
        var lc = Assert.Single(a.Parse(Page("<div class=\"card\" data-sku=\"K1\"><h3 class=\"title\">Trứng gà hộp 10 quả</h3><span class=\"now\">30.000đ</span>"
            + "<i class=\"cond\">Mua 2 tặng 1</i><i class=\"until\">31/12/2026</i></div>"), new Uri($"https://{HostC}/x"), cond).Listings);
        Assert.Equal("Mua 2 tặng 1", lc.Conditions);
        Assert.Equal(new DateTimeOffset(2026, 12, 31, 23, 59, 59, VietnamOffset), lc.ValidUntil);
    }

    [Fact]
    public void V3_U2_Embedded_json_and_jsonld_readers_and_placeholder_and_currency()
    {
        var a = new GenericRulesAdapter();
        var cfg = GroceryTemplates.All().Single(t => t.Key == "nextjs-detail").Config;
        cfg.Host = "shop.lintin.test";
        var next = "{\"props\":{\"pageProps\":{\"product\":{\"sku\":\"N1\",\"name\":\"Bánh mì sandwich gói 300g\",\"uom\":\"Gói\",\"salePrice\":25000,\"price\":28000,\"quantity\":12}}}}";
        var l = Assert.Single(a.Parse($"<html><body><script id=\"__NEXT_DATA__\" type=\"application/json\">{next}</script></body></html>", new Uri("https://shop.lintin.test/p/n1"), cfg).Listings);
        Assert.Equal(25000, l.PriceVnd);
        Assert.Equal(28000, l.ListPriceVnd);
        Assert.Equal(Avail.InStock, l.Availability);
        Assert.Equal(300, l.Pack.Grams);

        var ld = GroceryTemplates.Base("shop.lintin.test");
        var usd = "<script type=\"application/ld+json\">{\"@type\":\"Product\",\"name\":\"Táo Mỹ 1kg\",\"sku\":\"U1\",\"offers\":{\"price\":\"5\",\"priceCurrency\":\"USD\"}}</script>";
        Assert.Contains(a.Parse(usd, new Uri("https://shop.lintin.test/p/u1"), ld).ItemErrors, e => e.Code == Err.Currency);
        var ph = "<script type=\"application/ld+json\">{\"@type\":\"Product\",\"name\":\"Sản phẩm\",\"sku\":\"P1\",\"offers\":{\"price\":\"1000\"}}</script>";
        Assert.Contains(a.Parse(ph, new Uri("https://shop.lintin.test/p/p1"), ld).ItemErrors, e => e.Code == Err.Placeholder);
        Assert.Equal(Err.Captcha, a.Parse("<html><body><div class=\"g-recaptcha\"></div>captcha</body></html>", new Uri("https://shop.lintin.test/"), ld).ErrorCode);
    }

    [Fact]
    public void V3_U3_Inspect_suggests_regions_fields_jsonld_embedded_and_sanitized_tree()
    {
        var h = new AngleSharpGroceryHtml();
        var list = Page("<div class=\"grid\">" + Card("C1", "Thịt ba rọi heo 500g", "89.000đ", "99.000đ") + Card("C2", "Sườn non heo 500g", "120.000đ")
            + Card("C3", "Thịt bò thăn 250g", "150.000đ") + "</div><a rel=\"next\" href=\"/danh-muc/thit?page=2\">Sau</a><form><input name=\"q\"></form><iframe src=\"https://x\"></iframe>");
        var p = h.Inspect(list, new Uri($"https://{HostC}/danh-muc/thit"), HostC, 200);
        Assert.Contains("css", p.Techniques);
        var region = p.Regions[0];
        Assert.Equal("div.card", region.Item);
        Assert.Contains(region.Fields, f => f.Field == "price" && f.Rule == "span.now" && f.Normalized == GroceryText.Vnd(89000));
        Assert.Contains(region.Fields, f => f.Field == "listPrice");
        Assert.Contains(region.Fields, f => f.Field == "sku" && f.Rule == "@data-sku");
        Assert.Contains(region.Fields, f => f.Field == "name");
        Assert.Contains(p.Pagination, x => x.Rule == "a[rel=next]@href");
        var tree = JsonSerializer.Serialize(p.Tree);
        Assert.DoesNotContain("window.x", tree);
        Assert.DoesNotContain("iframe", tree);
        Assert.DoesNotContain("input", tree);

        var ld = h.Inspect(SiteE(new Uri($"https://{HostE}/p/mat-hang-1"))!.Body!, new Uri($"https://{HostE}/p/mat-hang-1"), HostE, 200);
        Assert.Contains("jsonld", ld.Techniques);
        Assert.Contains(ld.JsonLd, f => f.Field == "price" && f.Samples[0] == "150001");

        var next = "<script id=\"__NEXT_DATA__\" type=\"application/json\">{\"props\":{\"pageProps\":{\"items\":[{\"sku\":\"a\",\"name\":\"Táo\",\"price\":10000},{\"sku\":\"b\",\"name\":\"Lê\",\"price\":20000}]}}}</script>";
        var em = h.Inspect($"<html><body>{next}</body></html>", new Uri("https://shop.lintin.test/"), "shop.lintin.test", 200);
        var cand = Assert.Single(em.Embedded);
        Assert.Equal("props.pageProps.items[*]", cand.Root);
        Assert.Equal(2, cand.Count);
        Assert.Contains(cand.Fields, f => f.Field == "price" && f.Rule == "price");
        Assert.Equal(Err.JsRequired, h.Inspect("<html><body><div id=\"root\"></div><script src=\"/app.js\"></script></body></html>", new Uri("https://shop.lintin.test/"), "shop.lintin.test", 200).ErrorCode);
    }

    [Fact]
    public void V3_U4_Url_canonicalization_and_sitemap_safety()
    {
        Assert.Equal($"https://{HostC}/p/1?a=1&b=2", UrlCanon.Normalize(null, $"https://{HostC}:443/p/1?b=2&utm_source=x&a=1&fbclid=z#frag", HostC));
        Assert.Null(UrlCanon.Normalize(null, $"http://{HostC}/p/1", HostC));          // chỉ https
        Assert.Null(UrlCanon.Normalize(null, "https://evil.example/p/1", HostC));      // ngoài miền
        Assert.Null(UrlCanon.Normalize(null, $"https://{HostC}:8443/p/1", HostC));     // cổng riêng
        Assert.Null(UrlCanon.Normalize(new Uri($"https://{HostC}/"), "javascript:alert(1)", HostC));
        Assert.Equal($"https://{HostC}/p/2", UrlCanon.Normalize(new Uri($"https://{HostC}/a/b"), "/p/2", HostC));
        Assert.Equal($"https://{HostC}/p/1?variant=2", UrlCanon.Normalize(null, $"https://{HostC}/p/1?variant=2&sid=1", HostC, ["sid"])); // giữ tham số biến thể

        var xxe = "<?xml version=\"1.0\"?><!DOCTYPE x [<!ENTITY e SYSTEM \"file:///etc/passwd\">]><urlset><url><loc>&e;</loc></url></urlset>";
        Assert.NotNull(SitemapReader.Read(xxe, 100).Error);
        var deep = "<a>" + string.Concat(Enumerable.Repeat("<b>", 20)) + string.Concat(Enumerable.Repeat("</b>", 20)) + "</a>";
        Assert.NotNull(SitemapReader.Read(deep, 100).Error);
        var idx = "<sitemapindex><sitemap><loc>https://x.test/s1.xml</loc></sitemap></sitemapindex>";
        Assert.Single(SitemapReader.Read(idx, 100).Sitemaps);
        var big = "<urlset>" + string.Concat(Enumerable.Range(0, 50).Select(i => $"<url><loc>https://x.test/{i}</loc></url>")) + "</urlset>";
        Assert.Equal(10, SitemapReader.Read(big, 10).Locs.Count);
    }

    [Fact]
    public async Task V3_U5_Fetcher_in_sql_mode_only_allows_gate_opened_hosts_and_blocks_off_domain_redirect()
    {
        var allow = new GroceryHostAllowList();
        var handler = new RedirectHandler();
        var opt = new GroceryFetchOptions { ApprovedHosts = [HostC], AllowList = allow, RespectRobots = false, BlockedHosts = ["blocked.lintin.test"] };
        var f = new SafeGroceryFetcher(new HttpClient(handler), opt, TimeProvider.System);
        // Có trong ApprovedHosts cục bộ nhưng cổng SQL chưa mở → từ chối (SQL là nguồn sự thật)
        Assert.Equal(Err.HostNotAllowed, (await f.FetchAsync(new Uri($"https://{HostC}/a"), null, null, default)).ErrorCode);
        allow.Allow(HostC);
        Assert.Equal(FetchStatus.Ok, (await f.FetchAsync(new Uri($"https://{HostC}/ok"), null, null, default)).Status);
        Assert.Equal(Err.RedirectOut, (await f.FetchAsync(new Uri($"https://{HostC}/redirect"), null, null, default)).ErrorCode);
        allow.Allow("blocked.lintin.test");
        Assert.Equal(Err.HostNotAllowed, (await f.FetchAsync(new Uri("https://blocked.lintin.test/a"), null, null, default)).ErrorCode); // cấm cấp máy chủ luôn thắng
        Assert.Equal(2, handler.Requests); // không gửi yêu cầu nào tới miền chưa mở / bị cấm / đích chuyển hướng ngoài miền
    }

    private sealed class RedirectHandler : HttpMessageHandler
    {
        public int Requests;
        protected override Task<HttpResponseMessage> SendAsync(HttpRequestMessage request, CancellationToken ct)
        {
            Requests++;
            if (request.RequestUri!.AbsolutePath == "/redirect")
            {
                var r = new HttpResponseMessage(HttpStatusCode.Found);
                r.Headers.Location = new Uri("https://evil.example/steal");
                return Task.FromResult(r);
            }
            return Task.FromResult(new HttpResponseMessage(HttpStatusCode.OK) { Content = new StringContent("<html><body>ok</body></html>", Encoding.UTF8, "text/html") });
        }
    }

    [Fact]
    public void V3_U6_Templates_validate_and_capabilities_list_generic_reader_and_disabled_browser_ocr()
    {
        foreach (var t in GroceryTemplates.All())
        {
            var c = t.Config;
            c.Host = "shop.lintin.test";
            var errs = SourceConfigValidator.Validate(GroceryV3.GenericAdapter, c, ["shop.lintin.test"], new AngleSharpSelectorChecker());
            Assert.True(errs.Count == 0, t.Key + ": " + string.Join("; ", errs.Select(kv => kv.Key + "=" + kv.Value)));
        }
        var caps = GroceryV3.Capabilities(GroceryRegistration.Adapters.Select(a => a.AdapterKey));
        Assert.Contains(GroceryV3.GenericAdapter, caps.Adapters);
        Assert.False(caps.Browser);
        Assert.False(caps.Ocr);
        // Không có nhánh theo tên siêu thị trong luồng chung V3
        var shared = new[] { "GroceryV3Executor.cs", "GrocerySchema2.cs", "GroceryHostPolicies.cs", "GroceryInspect.cs" };
        var root = Path.GetFullPath(Path.Combine(AppContext.BaseDirectory, "../../../../../src/LHT.Application/Features/Grocery"));
        foreach (var file in shared)
        {
            var text = File.ReadAllText(Path.Combine(root, file)).ToLowerInvariant();
            Assert.DoesNotContain("winmart", text);
            Assert.DoesNotContain("fujimart", text);
        }
        var generic = File.ReadAllText(Path.GetFullPath(Path.Combine(root, "../../../LHT.Infrastructure/Grocery/GroceryGeneric.cs"))).ToLowerInvariant();
        Assert.DoesNotContain("winmart", generic);
    }
}

/// <summary>Quyền tách ở API: chỉ có quyền cấu hình thì không kích hoạt, không chạy, không duyệt miền, không bật hiển thị, không nhập CSV.</summary>
public sealed class GroceryV3PermissionTests
{
    private sealed class FakePerms(params string[] codes) : LHT.Application.Features.Permissions.IPermissionService
    {
        public Task<HashSet<string>> GetCodesAsync(Guid userId, CancellationToken ct = default) => Task.FromResult(codes.ToHashSet());
        public Task<bool> HasAsync(Guid userId, string code, CancellationToken ct = default) => Task.FromResult(codes.Contains(code));
        public Task<LHT.Application.Features.Permissions.MyPermissions> GetMineAsync(Guid userId, CancellationToken ct = default) => throw new NotSupportedException();
        public void InvalidateAll() { }
    }

    private sealed class User(Guid id) : LHT.Application.Abstractions.ICurrentUser
    {
        public Guid? UserId => id;
        public bool IsAuthenticated => true;
        public Guid RequireUserId() => id;
    }

    private static LHT.Api.Controllers.GroceryAdminController Controller(params string[] codes)
    {
        var services = new Microsoft.Extensions.DependencyInjection.ServiceCollection();
        services.AddSingleton<LHT.Application.Abstractions.ICurrentUser>(new User(Guid.CreateVersion7()));
        var ctl = new LHT.Api.Controllers.GroceryAdminController(null!, null!, null!, new FakePerms(codes), null!, null!);
        ctl.ControllerContext = new Microsoft.AspNetCore.Mvc.ControllerContext
        {
            HttpContext = new Microsoft.AspNetCore.Http.DefaultHttpContext { RequestServices = Microsoft.Extensions.DependencyInjection.ServiceCollectionContainerBuilderExtensions.BuildServiceProvider(services) },
        };
        return ctl;
    }

    [Fact]
    public async Task Config_only_admin_cannot_activate_run_approve_publish_or_import()
    {
        var c = Controller(LHT.Application.Features.Permissions.Perm.QuanTriDiCho);
        var id = Guid.NewGuid();
        async Task Forbidden(Func<Task> call)
        {
            var ex = await Assert.ThrowsAsync<AppException>(call);
            Assert.Equal(403, ex.StatusCode);
        }
        await Forbidden(() => c.Activate(id, 1, new ActivateRequest { ConfirmPrices = true }, default));
        await Forbidden(() => c.Rollback(id, null, default));
        await Forbidden(() => c.Run(id, null, default));
        await Forbidden(() => c.CancelJob(id, null, default));
        await Forbidden(() => c.ApproveHost(id, new HostPolicyRequest { Host = "x.lintin.test", Basis = "b" }, default));
        await Forbidden(() => c.RevokeHost(id, new("lý do"), default));
        await Forbidden(() => c.Patch(id, new PatchSourceRequest { DisplayEnabled = true }, default));
        await Forbidden(() => c.Patch(id, new PatchSourceRequest { CollectEnabled = true }, default));
        await Forbidden(() => c.Import(new CsvImportRequest { Csv = "" }, default));
        await Forbidden(() => c.Review(id, new(true), default));
        await Forbidden(() => c.SaveSettings(new GrocerySettingsRequest { StaleHours = 24, MaxChangePercent = 50 }, default));
    }
}
