using LHT.Application.Common;
using LHT.Application.Features.Grocery;
using LHT.Application.Features.Permissions;
using LHT.Domain.Entities;
using LHT.Infrastructure.Grocery;
using LHT.Infrastructure.Persistence;
using Microsoft.EntityFrameworkCore;
using Microsoft.Extensions.Caching.Memory;
using Microsoft.Extensions.Options;
using Xunit;
using static LHT.Application.Features.Grocery.GroceryConst;

namespace LHT.Tests;

/// <summary>
/// Đi chợ với SQL Server thật (DB riêng mỗi lớp test, xoá khi xong): nguồn cấu hình qua quản trị (nháp → chạy thử → kích hoạt),
/// hai nguồn chung bộ đọc css, hai chi nhánh cùng SKU, chạy lại không trùng lịch sử, 304, giá bất thường chờ duyệt, hàng đợi lease,
/// đổi cấu hình / tắt nguồn giữa lượt, rollback, thiếu bộ đọc, lịch 05:30 VN, kế hoạch theo chủ sở hữu, CSV, quyền.
/// </summary>
public sealed class GroceryIntegrationTests : IAsyncLifetime
{
    private readonly string _dbName = $"LHT_Grocery_{Guid.NewGuid():N}";
    private readonly ManualClock _clock = new(new DateTimeOffset(2026, 12, 13, 3, 0, 0, TimeSpan.Zero));
    private readonly Guid _admin = Guid.CreateVersion7();

    private AppDbContext CreateDb() => new(new DbContextOptionsBuilder<AppDbContext>()
        .UseSqlServer(TestDb.ConnStr(_dbName), sql => sql.EnableRetryOnFailure()).AddInterceptors(new AuditInterceptor(TimeProvider.System)).Options);

    private sealed class Monitor(GroceryOptions o) : IOptionsMonitor<GroceryOptions>
    {
        public GroceryOptions CurrentValue => o;
        public GroceryOptions Get(string? name) => o;
        public IDisposable? OnChange(Action<GroceryOptions, string?> listener) => null;
    }

    private static readonly GroceryOptions Options = new() { ShowTestData = true, ApprovedHosts = [.. GroceryFixtures.Hosts], MaxChangePercent = 50 };

    private sealed record Svc(AppDbContext Db, GroceryJobQueue Queue, GroceryAdminService Admin, GroceryJobExecutor Exec, GroceryQueryService Query) : IAsyncDisposable
    {
        public ValueTask DisposeAsync() => Db.DisposeAsync();
    }

    private Svc Make(FakeFetcher f, IEnumerable<IGrocerySourceAdapter>? adapters = null)
    {
        var db = CreateDb();
        var queue = new GroceryJobQueue(db, _clock);
        var ingest = new GroceryIngestService(db, _clock) { MaxChangePercent = 50 };
        var runner = new GroceryRunner(f, adapters ?? GroceryRegistration.Adapters, _clock, (_, _) => Task.CompletedTask);
        return new Svc(db, queue, new GroceryAdminService(db, queue, new Monitor(Options), _clock, new AngleSharpSelectorChecker()),
            new GroceryJobExecutor(db, queue, ingest, runner, _clock) { DelayOverride = _ => TimeSpan.Zero }, new GroceryQueryService(db, new Monitor(Options), _clock));
    }

    public async Task InitializeAsync()
    {
        await using var db = CreateDb();
        await db.Database.MigrateAsync();
        await new GrocerySeeder(db).SeedAsync(default);
        // V3: miền đã duyệt nằm trong chính sách miền SQL (chuyển một lần từ Grocery:ApprovedHosts)
        await new GroceryHostPolicyService(db, new Monitor(Options), _clock).SeedFromSettingsAsync(GroceryFixtures.Hosts, default);
    }

    public async Task DisposeAsync()
    {
        await using var db = CreateDb();
        await db.Database.EnsureDeletedAsync();
    }

    private async Task<Guid> UserAsync(string tag = "u")
    {
        await using var db = CreateDb();
        var id = Guid.CreateVersion7();
        var name = $"{tag}{id.ToString("N")[^10..]}";
        db.Users.Add(new User { Id = id, Email = $"{name}@test.local", Username = name.ToLowerInvariant(), PasswordHash = "x", DisplayName = name });
        await db.SaveChangesAsync();
        return id;
    }

    /// <summary>Chạy hết các lượt đang chờ của một nguồn (như worker).</summary>
    private static async Task<List<JobExecution>> DrainAsync(Svc s, Guid sourceId, string owner = "w1")
    {
        var done = new List<JobExecution>();
        while (await s.Queue.ClaimAsync(owner, sourceId, default) is { } job) done.Add(await s.Exec.ExecuteAsync(job, owner, default));
        return done;
    }

    /// <summary>Tạo nguồn qua quản trị rồi đi đủ luồng: nháp → chạy thử → kích hoạt → bật thu thập.</summary>
    private async Task<Guid> CreateActiveAsync(FakeFetcher f, string key, SourceConfigDoc cfg)
    {
        await using var s = Make(f);
        var dto = await s.Admin.CreateAsync(_admin, new CreateSourceRequest { Key = key, Name = key, AdapterKey = "css", Config = cfg }, default);
        Assert.Equal("draft", dto.Latest!.Status);
        Assert.False(dto.CollectEnabled);
        Assert.False(dto.DisplayEnabled);
        await s.Admin.PreviewAsync(dto.Id, 1, _admin, default);
        var r = Assert.Single(await DrainAsync(s, dto.Id));
        Assert.Equal(JobStatus.Succeeded, r.Status);
        await s.Admin.ActivateAsync(dto.Id, 1, _admin, default);
        await s.Admin.PatchAsync(dto.Id, _admin, new PatchSourceRequest { CollectEnabled = true }, default);
        return dto.Id;
    }

    private async Task<(int Listings, int Offers, int History)> CountsAsync(Guid? sourceId = null)
    {
        await using var db = CreateDb();
        var listings = db.Set<GroceryListing>().Where(l => sourceId == null || l.SourceId == sourceId);
        var offers = db.Set<GroceryOffer>().Where(o => listings.Any(l => l.Id == o.ListingId));
        return (await listings.CountAsync(), await offers.CountAsync(), await db.Set<GroceryPriceHistory>().CountAsync(h => offers.Any(o => o.Id == h.OfferId)));
    }

    // ─────────────────────────────────────────────────────────────

    [Fact]
    public async Task GI01_Two_sources_share_css_adapter_two_branches_same_sku_preview_writes_no_prices()
    {
        var f = FakeFetcher.FromFixtures();
        var a = await CreateActiveAsync(f, "cho-a", GroceryFixtures.ConfigA());
        var b = await CreateActiveAsync(f, "cho-b", GroceryFixtures.ConfigB());
        Assert.Equal((0, 0, 0), await CountsAsync()); // chạy thử chỉ lưu báo cáo, không ghi giá / lịch sử

        await using (var db = CreateDb())
        {
            var preview = await db.Set<GroceryJob>().Where(j => j.SourceId == a && j.Kind == "preview").SingleAsync();
            Assert.NotNull(preview.ReportJson);
            Assert.Contains("A-EGG10", preview.ReportJson);
            Assert.Equal(1, preview.ConfigVersion);
        }

        await using (var s = Make(f))
        {
            var run = await s.Admin.RunNowAsync(a, _admin, default);
            Assert.Equal(2, run.JobIds.Count); // một lượt mỗi chi nhánh
            Assert.False(run.WorkerOnline);
            Assert.Contains("worker", run.Message, StringComparison.OrdinalIgnoreCase);
            var again = await s.Admin.RunNowAsync(a, _admin, default); // bấm lại → không tạo trùng
            Assert.False(again.Created);
            Assert.Equal(run.JobIds.OrderBy(x => x), again.JobIds.OrderBy(x => x));
            Assert.All(await DrainAsync(s, a), r => Assert.Equal(JobStatus.Succeeded, r.Status));
            await s.Admin.RunNowAsync(b, _admin, default);
            Assert.All(await DrainAsync(s, b), r => Assert.Equal(JobStatus.Succeeded, r.Status));
        }

        var ca = await CountsAsync(a);
        Assert.Equal(7, ca.Listings);
        Assert.Equal(12, ca.Offers); // 7 ở Q1 + 5 ở Q3
        Assert.Equal(5, (await CountsAsync(b)).Listings);
        await using (var db = CreateDb())
        {
            var egg = await db.Set<GroceryListing>().SingleAsync(l => l.SourceId == a && l.SourceSku == "A-EGG10");
            var prices = await db.Set<GroceryOffer>().Where(o => o.ListingId == egg.Id).Join(db.Set<GroceryStore>(), o => o.StoreId, st => st.Id, (o, st) => new { st.Code, o.PriceVnd })
                .OrderBy(x => x.Code).ToListAsync();
            Assert.Equal([("q1", 39000L), ("q3", 41000L)], prices.Select(p => (p.Code, p.PriceVnd)).ToList());
            Assert.Equal("auto", egg.MatchStatus);
            Assert.True(await db.Set<GroceryJob>().Where(j => j.Kind == "crawl").AllAsync(j => j.ConfigVersion == 1));
        }

        // Nguồn chưa bật hiển thị → người dùng không thấy; quản trị xem được
        await using (var s = Make(f))
        {
            Assert.DoesNotContain(await s.Query.GetStoresAsync(null, false, default), x => x.SourceKey == "cho-a");
            Assert.Contains(await s.Query.GetStoresAsync(null, true, default), x => x.SourceKey == "cho-a");
            // Gợi ý thật từ SQL (quản trị xem trước): trứng 10 quả → hộp 10 (39.000), không hai hộp 6
            var sug = await s.Query.SuggestAsync(new SuggestRequest { BudgetVnd = 150000, People = 1, Meals = 5, Items = [new SuggestItemInput { ProductKey = "egg", PerPersonMeal = 2, Unit = Units.Piece }] }, true, default);
            var q1 = sug.Stores.Select(x => x.Basket).Single(x => x.Store.StoreName.Contains("Quận 1"));
            var pick = Assert.Single(Assert.Single(q1.Lines).Picks);
            Assert.Equal(39000, pick.UnitPriceVnd);
            Assert.Equal(1, pick.Packs);
        }
    }

    [Fact]
    public async Task GI02_Two_runs_no_duplicate_history_304_confirms_change_adds_history_anomaly_pending()
    {
        var f = new FakeFetcher();
        f.Html(GroceryFixtures.UrlAq1, GroceryFixtures.PageA(("E10", "Trứng gà hộp 10 quả", "39.000₫"), ("C1", "Cải ngọt 500g", "15.000₫")));
        f.Html(GroceryFixtures.UrlAq3, GroceryFixtures.PageA(("E10", "Trứng gà hộp 10 quả", "40.000₫")));
        var a = await CreateActiveAsync(f, "cho-a", GroceryFixtures.ConfigA());

        async Task RunAsync()
        {
            await using var s = Make(f);
            await s.Admin.RunNowAsync(a, _admin, default);
            Assert.All(await DrainAsync(s, a), r => Assert.Equal(JobStatus.Succeeded, r.Status));
            _clock.Now = _clock.Now.AddMinutes(2); // runKey thủ công theo phút
        }

        await RunAsync();
        Assert.Equal((2, 3, 3), await CountsAsync(a));
        await RunAsync(); // 304 (ETag) → chỉ cập nhật thời điểm xác nhận
        Assert.Equal((2, 3, 3), await CountsAsync(a));
        f.UseEtag = false;
        await RunAsync(); // tải lại nhưng giá không đổi → không thêm lịch sử
        Assert.Equal((2, 3, 3), await CountsAsync(a));
        await using (var db = CreateDb())
            Assert.True(await db.Set<GroceryOffer>().AllAsync(o => o.ConfirmedAt > o.ObservedAt));

        f.Html(GroceryFixtures.UrlAq1, GroceryFixtures.PageA(("E10", "Trứng gà hộp 10 quả", "41.000₫"), ("C1", "Cải ngọt 500g", "45.000₫")));
        await RunAsync();
        var (_, _, hist) = await CountsAsync(a);
        Assert.Equal(4, hist); // trứng đổi giá nhỏ → +1 lịch sử; cải tăng 200% → chờ duyệt, không ghi
        await using (var db = CreateDb())
        {
            var cai = await db.Set<GroceryOffer>().Join(db.Set<GroceryListing>().Where(l => l.SourceSku == "C1"), o => o.ListingId, l => l.Id, (o, l) => o).SingleAsync();
            Assert.Equal(15000, cai.PriceVnd);
            Assert.Equal(45000, cai.PendingPriceVnd);
            Assert.True(await db.Set<GroceryIssue>().AnyAsync(i => i.Code == Err.PriceAnomaly));
        }

        // Duyệt giá chờ → áp dụng + lịch sử
        await using (var s = Make(f))
        {
            var pending = Assert.Single(await s.Admin.PendingAsync(default));
            await s.Admin.ReviewOfferAsync(pending.Id, true, _admin, default);
        }
        Assert.Equal(5, (await CountsAsync(a)).History);

        // Chạy lại đúng một job đã xong (cùng runKey) không nhân đôi lịch sử
        await using (var db = CreateDb())
        {
            var dup = await db.Set<GroceryPriceHistory>().GroupBy(h => new { h.OfferId, h.RunKey }).CountAsync(g => g.Count() > 1);
            Assert.Equal(0, dup);
        }
    }

    [Fact]
    public async Task GI03_Editing_draft_does_not_touch_running_config_and_needs_retest()
    {
        var f = FakeFetcher.FromFixtures();
        var a = await CreateActiveAsync(f, "cho-a", GroceryFixtures.ConfigA());
        await using var s = Make(f);
        var edited = await s.Admin.PatchAsync(a, _admin, new PatchSourceRequest { Config = GroceryFixtures.ConfigA(".price-old"), ChangeNote = "đổi selector" }, default);
        Assert.Equal(1, edited.ActiveConfigVersion); // bản đang chạy giữ nguyên
        Assert.Equal(2, edited.Latest!.Version);
        Assert.Equal("draft", edited.Latest.Status);
        var ex = await Assert.ThrowsAsync<AppException>(() => s.Admin.ActivateAsync(a, 2, _admin, default));
        Assert.Equal(409, ex.StatusCode);

        // Lượt crawl vẫn chạy bằng v1 (đọc cấu hình từ SQL mỗi lượt, không cần khởi động lại)
        await s.Admin.RunNowAsync(a, _admin, default);
        Assert.All(await DrainAsync(s, a), r => Assert.Equal(JobStatus.Succeeded, r.Status));
        Assert.Equal(12, (await CountsAsync(a)).Offers);

        // Bản nháp lỗi (selector giá trỏ vào giá gốc → phần lớn mặt hàng thiếu giá) không ghi đè bản đang chạy
        var badCfg = GroceryFixtures.ConfigA(".khong-ton-tai");
        var bad = await s.Admin.PatchAsync(a, _admin, new PatchSourceRequest { Config = badCfg }, default);
        await s.Admin.PreviewAsync(a, bad.Latest!.Version, _admin, default);
        Assert.Equal(JobStatus.Failed, Assert.Single(await DrainAsync(s, a)).Status);
        var after = await s.Admin.GetAsync(a, default);
        Assert.Equal(1, after.ActiveConfigVersion);
        Assert.Equal("failed", after.Versions!.Single(v => v.Version == bad.Latest.Version).Status);
        await Assert.ThrowsAsync<AppException>(() => s.Admin.ActivateAsync(a, bad.Latest.Version, _admin, default));
    }

    [Fact]
    public async Task GI04_Config_changed_after_claim_aborts_before_write_and_rollback_keeps_prices()
    {
        var f = FakeFetcher.FromFixtures();
        var a = await CreateActiveAsync(f, "cho-a", GroceryFixtures.ConfigA());
        await using (var s = Make(f))
        {
            await s.Admin.RunNowAsync(a, _admin, default);
            Assert.All(await DrainAsync(s, a), r => Assert.Equal(JobStatus.Succeeded, r.Status));
        }
        var before = await CountsAsync(a);

        // v2: thử đạt, rồi một lượt v1 đã được nhận thì v2 được kích hoạt → lượt v1 dừng trước khi ghi
        await using (var s = Make(f))
        {
            var v2 = await s.Admin.PatchAsync(a, _admin, new PatchSourceRequest { Config = GroceryFixtures.ConfigA(".price-now", "/danh-muc/di-cho", "/danh-muc/khac") }, default);
            await s.Admin.PreviewAsync(a, 2, _admin, default);
            Assert.Equal(JobStatus.Succeeded, Assert.Single(await DrainAsync(s, a)).Status);
            _clock.Now = _clock.Now.AddMinutes(2);
            await s.Admin.RunNowAsync(a, _admin, default);
            var job = (await s.Queue.ClaimAsync("w1", a, default))!;
            Assert.Equal(1, job.ConfigVersion);
            f.UseEtag = false;
            f.Html(GroceryFixtures.UrlAq1, GroceryFixtures.PageA(("A-EGG10", "Trứng gà hộp 10 quả", "40.000₫")));
            await using (var other = Make(f)) await other.Admin.ActivateAsync(a, 2, _admin, default);
            var r = await s.Exec.ExecuteAsync(job, "w1", default);
            Assert.NotEqual(JobStatus.Succeeded, r.Status);
            Assert.True(r.ErrorCode is Err.ConfigChanged or Err.ConfigMissing || r.Status == JobStatus.Canceled, $"{r.Status} {r.ErrorCode}");
        }
        await using (var db = CreateDb())
        {
            var egg = await db.Set<GroceryOffer>().Join(db.Set<GroceryListing>().Where(l => l.SourceId == a && l.SourceSku == "A-EGG10"), o => o.ListingId, l => l.Id, (o, l) => o)
                .Join(db.Set<GroceryStore>().Where(st => st.Code == "q1"), o => o.StoreId, st => st.Id, (o, st) => o).SingleAsync();
            Assert.Equal(39000, egg.PriceVnd); // lượt v1 không ghi sau khi cấu hình đổi
            Assert.False(await db.Set<GroceryJob>().AnyAsync(j => j.SourceId == a && j.Kind == "crawl" && j.ConfigVersion == 1 && j.Status == JobStatus.Queued));
        }

        // Rollback về v1: ghi người + thời điểm, không xoá giá cũ
        await using (var s = Make(f))
        {
            var rb = await s.Admin.RollbackAsync(a, _admin, default);
            Assert.Equal(1, rb.ActiveConfigVersion);
            var v1 = rb.Versions!.Single(v => v.Version == 1);
            Assert.Equal("active", v1.Status);
            Assert.Equal(_admin, v1.ActivatedBy);
            Assert.Equal("retired", rb.Versions!.Single(v => v.Version == 2).Status);
        }
        var after = await CountsAsync(a);
        Assert.True(after.Offers >= before.Offers && after.History >= before.History);
    }

    [Fact]
    public async Task GI05_Disabling_source_mid_job_stops_before_next_write()
    {
        var f = FakeFetcher.FromFixtures();
        f.Html("https://fixture-b.lintin.test/bang-gia-2.html", GroceryFixtures.PageA(("X", "y", "1.000₫")));
        var b = await CreateActiveAsync(f, "cho-b", GroceryFixtures.ConfigB("/bang-gia.html", "/bang-gia-2.html"));
        f.BeforeFetch = (url, _) =>
        {
            if (!url.EndsWith("bang-gia-2.html")) return;
            using var db = CreateDb();
            var admin = new GroceryAdminService(db, new GroceryJobQueue(db, _clock), new Monitor(Options), _clock);
            admin.PatchAsync(b, _admin, new PatchSourceRequest { CollectEnabled = false }, default).GetAwaiter().GetResult();
        };
        await using var s = Make(f);
        await s.Admin.RunNowAsync(b, _admin, default);
        var r = Assert.Single(await DrainAsync(s, b));
        Assert.Equal(Err.SourceDisabled, r.ErrorCode);
        Assert.NotEqual(JobStatus.Succeeded, r.Status);
        Assert.Equal(5, (await CountsAsync(b)).Listings); // trang 1 đã ghi; trang 2 không ghi
    }

    [Fact]
    public async Task GI06_Missing_adapter_fails_only_that_source_and_worker_continues()
    {
        var f = FakeFetcher.FromFixtures();
        var a = await CreateActiveAsync(f, "cho-a", GroceryFixtures.ConfigA());
        await using var noCss = Make(f, [new WinMartNextAdapter(), new JsonLdAdapter()]); // worker cũ chưa có bộ đọc css
        await noCss.Admin.RunNowAsync(a, _admin, default);
        var rs = await DrainAsync(noCss, a);
        Assert.All(rs, r => Assert.Equal(Err.AdapterMissing, r.ErrorCode));
        Assert.Equal(0, (await CountsAsync(a)).Offers);
        // Nguồn có bộ đọc vẫn chạy bình thường với cùng tiến trình
        var csv = await noCss.Db.Set<GrocerySource>().SingleAsync(x => x.Key == "csv");
        Assert.Equal("csv-manual", csv.AdapterKey);
    }

    [Fact]
    public async Task GI07_Queue_two_workers_one_claim_lease_expiry_resume_and_owner_check()
    {
        var f = FakeFetcher.FromFixtures();
        var a = await CreateActiveAsync(f, "cho-a", GroceryFixtures.ConfigA());
        await using var s1 = Make(f);
        await using var s2 = Make(f);
        await s1.Admin.RunNowAsync(a, _admin, default);
        var c1 = s1.Queue.ClaimAsync("w1", a, default);
        var c2 = s2.Queue.ClaimAsync("w2", a, default);
        var claims = await Task.WhenAll(c1, c2);
        Assert.Single(claims, c => c is not null); // một nguồn chỉ một lượt chạy cùng lúc
        var job = claims.Single(c => c is not null)!;
        var owner = claims[0] is not null ? "w1" : "w2";
        var other = owner == "w1" ? "w2" : "w1";

        _clock.Now = _clock.Now.Add(GroceryJobQueue.Lease).AddSeconds(5); // worker chết, lease hết hạn
        await using var s3 = Make(f);
        var resumed = await s3.Queue.ClaimAsync(other, a, default);
        Assert.Equal(job.Id, resumed!.Id);
        Assert.Equal(2, resumed.Attempts);
        Assert.False(await s1.Queue.RenewAsync(job.Id, owner, new JobProgress(0, 1, 0, 0, 0, 0, null), default)); // chủ cũ mất quyền
        Assert.Equal(JobStatus.Succeeded, (await s3.Exec.ExecuteAsync(resumed, other, default)).Status);
    }

    [Fact]
    public async Task GI08_429_pauses_source_and_scheduler_enqueues_once_at_0530_VN()
    {
        var f = FakeFetcher.FromFixtures();
        var a = await CreateActiveAsync(f, "cho-a", GroceryFixtures.ConfigA());
        await using (var s = Make(f))
        {
            await s.Admin.PatchAsync(a, _admin, new PatchSourceRequest { ScheduleEnabled = true, ScheduleTime = "05:30" }, default);
            _clock.Now = new DateTimeOffset(2026, 12, 13, 22, 29, 0, TimeSpan.Zero); // 05:29 VN
            Assert.Equal(0, await s.Queue.EnqueueDueAsync(default));
            _clock.Now = new DateTimeOffset(2026, 12, 13, 22, 31, 0, TimeSpan.Zero); // 05:31 VN ngày 14
            Assert.Equal(2, await s.Queue.EnqueueDueAsync(default));
            Assert.Equal(0, await s.Queue.EnqueueDueAsync(default)); // không trùng trong ngày
            Assert.True(await s.Db.Set<GroceryJob>().AnyAsync(j => j.RunKey == "sched:2026-12-14"));

            f.Status(GroceryFixtures.UrlAq1, 429);
            f.Status(GroceryFixtures.UrlAq3, 429);
            var r = (await DrainAsync(s, a)).First();
            Assert.Equal(JobStatus.Deferred, r.Status);
        }
        await using (var db = CreateDb())
        {
            var src = await db.Set<GrocerySource>().SingleAsync(x => x.Id == a);
            Assert.True(src.PausedUntil >= _clock.Now.AddMinutes(30));
            Assert.Equal(Err.RateLimited, src.PauseReason);
        }
    }

    [Fact]
    public async Task GI09_Admin_validation_unapproved_domain_bad_selector_clone_and_needs_config()
    {
        var f = new FakeFetcher();
        await using var s = Make(f);
        var evil = GroceryFixtures.ConfigA();
        evil.Host = "evil.example.com";
        var e1 = await Assert.ThrowsAsync<AppException>(() => s.Admin.CreateAsync(_admin, new CreateSourceRequest { Key = "evil", Name = "x", AdapterKey = "css", Config = evil }, default));
        Assert.Equal(422, e1.StatusCode);
        var e2 = await Assert.ThrowsAsync<AppException>(() => s.Admin.CreateAsync(_admin,
            new CreateSourceRequest { Key = "bad-sel", Name = "x", AdapterKey = "css", Config = GroceryFixtures.ConfigA("span[") }, default));
        Assert.Equal(422, e2.StatusCode);
        var e3 = await Assert.ThrowsAsync<AppException>(() => s.Admin.CreateAsync(_admin, new CreateSourceRequest { Key = "dll", Name = "x", AdapterKey = "plugin.dll", Config = GroceryFixtures.ConfigA() }, default));
        Assert.Equal(422, e3.StatusCode);
        Assert.False(await s.Db.Set<GrocerySource>().AnyAsync(x => x.Key == "evil" || x.Key == "bad-sel" || x.Key == "dll"));

        var a = await CreateActiveAsync(FakeFetcher.FromFixtures(), "cho-a", GroceryFixtures.ConfigA());
        var clone = await s.Admin.CloneAsync(a, _admin, new CloneSourceRequest { Key = "cho-a2", Name = "Chợ A bản sao" }, default);
        Assert.NotEqual(a, clone.Id);
        Assert.False(clone.CollectEnabled);
        Assert.False(clone.DisplayEnabled);
        Assert.Null(clone.ActiveConfigVersion);
        Assert.Equal("draft", clone.Latest!.Status);
        Assert.Equal(0, clone.Listings);

        // Nguồn cũ chưa có phiên bản cấu hình → "cần cấu hình", không mặc định thành WinMart
        var legacy = new GrocerySource { Id = Guid.CreateVersion7(), Key = "legacy", Name = "Nguồn cũ", AdapterKey = "", CollectStatus = "pilot", DisplayStatus = "unverified" };
        s.Db.Set<GrocerySource>().Add(legacy);
        await s.Db.SaveChangesAsync();
        var dto = await s.Admin.GetAsync(legacy.Id, default);
        Assert.True(dto.NeedsConfig);
        Assert.NotEqual("winmart-next", dto.AdapterKey);
        var e4 = await Assert.ThrowsAsync<AppException>(() => s.Admin.PatchAsync(legacy.Id, _admin, new PatchSourceRequest { CollectEnabled = true }, default));
        Assert.True(e4.StatusCode is 409 or 422);
    }

    [Fact]
    public async Task GI10_Plans_owner_only_snapshot_from_db_revision_409_and_single_transaction()
    {
        var f = FakeFetcher.FromFixtures();
        var a = await CreateActiveAsync(f, "cho-a", GroceryFixtures.ConfigA());
        await using (var s = Make(f))
        {
            await s.Admin.RunNowAsync(a, _admin, default);
            await DrainAsync(s, a);
        }
        var me = await UserAsync("me");
        var other = await UserAsync("ot");
        await using var db = CreateDb();
        var plans = new ShoppingPlanService(db, _clock);
        var offer = await db.Set<GroceryOffer>().Join(db.Set<GroceryListing>().Where(l => l.SourceSku == "A-EGG10"), o => o.ListingId, l => l.Id, (o, l) => o).OrderBy(o => o.PriceVnd).FirstAsync();
        var plan = await plans.CreateAsync(me, new CreatePlanRequest
        {
            BudgetVnd = 150000, ReservePercent = 10, StoreId = offer.StoreId,
            Items = [new PlanItemInput { ProductKey = "egg", OfferId = offer.Id, Packs = 1, EstimatedVnd = 1 }, new PlanItemInput { ProductKey = "pork", Name = "Thịt (tự nhập)", Packs = 0, EstimatedVnd = 50000, IsEstimate = true }],
        }, default);
        Assert.Equal(39000, plan.Items[0].EstimatedVnd); // không tin giá client gửi
        Assert.Equal(89000, plan.PlannedVnd);

        Assert.Equal(404, (await Assert.ThrowsAsync<AppException>(() => plans.GetAsync(other, plan.Id, default))).StatusCode);
        Assert.Equal(404, (await Assert.ThrowsAsync<AppException>(() => plans.PatchAsync(other, plan.Id, new PatchPlanRequest { Revision = plan.Revision, Name = "x" }, default))).StatusCode);
        Assert.Empty(await plans.ListAsync(other, default));

        var p2 = await plans.PatchAsync(me, plan.Id, new PatchPlanRequest { Revision = plan.Revision, Items = [new PlanItemPatch { Id = plan.Items[0].Id, IsBought = true, ActualVnd = 120000 }] }, default);
        Assert.Equal("shopping", p2.Status);
        Assert.True(p2.OverBudget); // 120.000 + 50.000 > 150.000 → cảnh báo
        var stale = await Assert.ThrowsAsync<AppException>(() => plans.PatchAsync(me, plan.Id, new PatchPlanRequest { Revision = plan.Revision, Name = "cũ" }, default));
        Assert.Equal(409, stale.StatusCode);

        var tx = Guid.CreateVersion7();
        var p3 = await plans.PatchAsync(me, plan.Id, new PatchPlanRequest { Revision = p2.Revision, TransactionId = tx }, default);
        Assert.Equal("done", p3.Status);
        var again = await plans.PatchAsync(me, plan.Id, new PatchPlanRequest { Revision = p3.Revision, TransactionId = tx }, default); // gửi lại cùng giao dịch: an toàn
        Assert.Equal(tx, again.TransactionId);
        var dup = await Assert.ThrowsAsync<AppException>(() => plans.PatchAsync(me, plan.Id, new PatchPlanRequest { Revision = again.Revision, TransactionId = Guid.CreateVersion7() }, default));
        Assert.Equal(409, dup.StatusCode); // không tạo chi lần hai

        await plans.DeleteAsync(me, plan.Id, default);
        Assert.Empty(await plans.ListAsync(me, default));
    }

    [Fact]
    public async Task NV03_Link_is_idempotent_after_lost_response_and_conflicts_clearly_across_devices()
    {
        var me = await UserAsync("nv03");
        await using var db = CreateDb();
        var plans = new ShoppingPlanService(db, _clock);
        var plan = await plans.CreateAsync(me, new CreatePlanRequest
        {
            BudgetVnd = 150000, ReservePercent = 10,
            Items = [new PlanItemInput { ProductKey = "pork", Name = "Thịt (tự nhập)", Packs = 0, EstimatedVnd = 50000, IsEstimate = true }],
        }, default);
        var tx = Guid.CreateVersion7();

        // Máy khác đánh dấu món → phiên bản tăng; gắn giao dịch với phiên bản cũ vẫn được (chỉ gắn, kế hoạch chưa gắn).
        var bumped = await plans.PatchAsync(me, plan.Id, new PatchPlanRequest { Revision = plan.Revision, Items = [new PlanItemPatch { Id = plan.Items[0].Id, IsBought = true }] }, default);
        var linked = await plans.PatchAsync(me, plan.Id, new PatchPlanRequest { Revision = plan.Revision, TransactionId = tx }, default);
        Assert.Equal(tx, linked.TransactionId);
        Assert.Equal(bumped.Revision + 1, linked.Revision);

        // Mất phản hồi: gửi lại cùng giao dịch với phiên bản cũ → kết quả cũ, không 409, không tăng phiên bản.
        var retry = await plans.PatchAsync(me, plan.Id, new PatchPlanRequest { Revision = plan.Revision, TransactionId = tx }, default);
        Assert.Equal(tx, retry.TransactionId);
        Assert.Equal(linked.Revision, retry.Revision);

        // Máy thứ hai gắn giao dịch KHÁC → 409 rõ ràng, kèm bản hiện tại (giao dịch đã gắn), không ghi đè.
        var other = await Assert.ThrowsAsync<AppException>(() => plans.PatchAsync(me, plan.Id, new PatchPlanRequest { Revision = linked.Revision, TransactionId = Guid.CreateVersion7() }, default));
        Assert.Equal(409, other.StatusCode);
        Assert.Contains("giao dịch chi khác", other.Message);
        Assert.Equal(tx, (await plans.GetAsync(me, plan.Id, default)).TransactionId);

        // Sửa thông thường với phiên bản cũ vẫn bị chặn như trước.
        Assert.Equal(409, (await Assert.ThrowsAsync<AppException>(() => plans.PatchAsync(me, plan.Id, new PatchPlanRequest { Revision = plan.Revision, Name = "x" }, default))).StatusCode);
    }

    [Fact]
    public async Task GI11_Csv_import_preview_errors_write_nothing_then_confirm_and_reimport_idempotent()
    {
        await using var db = CreateDb();
        var csv = new GroceryCsvImportService(db, new GroceryIngestService(db, _clock), _clock);
        var bad = "source,store,channel,sku,name,packQuantity,unit,priceVnd,observedAt,availability\n" +
                  "csv,cho,instore,S1,Trứng 10,10,piece,0,2026-12-12T07:00:00+07:00,in_stock\n" +
                  "csv,cho,instore,S2,Đậu,300,g,10000,2027-01-01T07:00:00+07:00,in_stock\n" +
                  "winmart,cho,instore,S3,Cải,500,g,15000,2026-12-12T07:00:00+07:00,in_stock\n" +
                  "csv,cho,instore,S4,Rau,1,bó?,5000,2026-12-12T07:00:00+07:00,in_stock\n";
        var r = await csv.ImportAsync(new CsvImportRequest { Csv = bad, Confirm = true }, default);
        Assert.False(r.Confirmed);
        Assert.Equal(4, r.Invalid);
        Assert.Contains("priceVnd", r.Rows[0].Errors.Keys);
        Assert.Contains("observedAt", r.Rows[1].Errors.Keys);
        Assert.Contains("source", r.Rows[2].Errors.Keys);
        Assert.Contains("unit", r.Rows[3].Errors.Keys);
        Assert.Equal(0, await db.Set<GroceryOffer>().CountAsync());

        var sample = GroceryFixtures.Read("sample-prices.csv");
        var preview = await csv.ImportAsync(new CsvImportRequest { Csv = sample, Confirm = false }, default);
        Assert.Equal(4, preview.Valid);
        Assert.Equal(0, await db.Set<GroceryOffer>().CountAsync());
        var ok = await csv.ImportAsync(new CsvImportRequest { Csv = sample, Confirm = true }, default);
        Assert.True(ok.Confirmed);
        Assert.Equal(4, ok.Created);
        var again = await new GroceryCsvImportService(db, new GroceryIngestService(db, _clock), _clock).ImportAsync(new CsvImportRequest { Csv = sample, Confirm = true }, default);
        Assert.Equal(0, again.Created);
        Assert.Equal(4, await db.Set<GroceryPriceHistory>().CountAsync());
        Assert.True(await db.Set<GroceryListing>().Where(l => l.SourceSku.StartsWith("CM-")).AllAsync(l => l.MatchStatus == "confirmed"));
    }

    [Fact]
    public async Task GI12_Normal_user_lacks_admin_permission_admin_has_it()
    {
        await using var db = CreateDb();
        await new PermissionSeeder(db).SeedAsync();
        var userRole = await db.Set<Role>().SingleAsync(r => r.Code == Perm.RoleUser);
        var adminRole = await db.Set<Role>().SingleAsync(r => r.Code == Perm.RoleAdmin);
        var u = await UserAsync("nu");
        var ad = await UserAsync("ad");
        db.Set<UserRole>().Add(new UserRole { Id = Guid.CreateVersion7(), MemberUserId = u, RoleId = userRole.Id });
        db.Set<UserRole>().Add(new UserRole { Id = Guid.CreateVersion7(), MemberUserId = ad, RoleId = adminRole.Id });
        await db.SaveChangesAsync();
        var perms = new PermissionService(db, new MemoryCache(new MemoryCacheOptions()));
        Assert.True(await perms.HasAsync(u, Perm.DiCho));
        Assert.False(await perms.HasAsync(u, Perm.QuanTriDiCho));
        Assert.True(await perms.HasAsync(ad, Perm.QuanTriDiCho));
        // V3: bốn quyền tách — người dùng thường không có quyền nào; quản trị cá nhân (ADMIN) có đủ cả bốn
        foreach (var code in new[] { Perm.QuanTriDiChoDuyetMien, Perm.QuanTriDiChoVanHanh, Perm.QuanTriDiChoCongBo })
        {
            Assert.False(await perms.HasAsync(u, code));
            Assert.True(await perms.HasAsync(ad, code));
        }
    }
    [Fact]
    public async Task GI13_All_read_endpoints_translate_to_sql()
    {
        var f = FakeFetcher.FromFixtures();
        var a = await CreateActiveAsync(f, "cho-a", GroceryFixtures.ConfigA());
        await using var s = Make(f);
        await s.Admin.RunNowAsync(a, _admin, default);
        await DrainAsync(s, a);
        Assert.NotEmpty((await s.Query.GetConfigAsync(default)).Products);
        var offers = await s.Query.GetOffersAsync(null, "HCM", null, "egg", 48, true, 1, 50, default);
        Assert.Equal(4, offers.TotalCount); // trứng 10 + 6 ở hai chi nhánh
        Assert.Empty((await s.Query.GetOffersAsync(null, null, null, null, null, false, 1, 50, default)).Items); // chưa bật hiển thị
        var ov = await s.Admin.OverviewAsync(default);
        Assert.Contains(ov.Sources, x => x.Key == "cho-a" && x.UsableOffers > 0);
        Assert.False(ov.WorkerOnline);
        Assert.NotEmpty(await s.Admin.JobsAsync(a, 20, default));
        var job = (await s.Admin.JobsAsync(a, 20, default)).First(j => j.Kind == "preview");
        Assert.NotNull((await s.Admin.JobAsync(job.Id, default)).Report);
        Assert.NotNull(await s.Admin.IssuesAsync(a, null, 20, default));
        Assert.NotEmpty(await s.Admin.ListingsAsync(null, a, 50, default));
        Assert.NotNull(await s.Admin.WorkersAsync(default));
        var listing = (await s.Admin.ListingsAsync(null, a, 50, default)).First();
        await s.Admin.MatchListingAsync(listing.Id, null, true, null, null, default);
    }
}
