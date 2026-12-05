using System.Text;
using LHT.Api.Services;
using LHT.Application.Features.ExchangeRates;
using LHT.Application.Features.MarketPrices;
using LHT.Domain.Entities;
using LHT.Infrastructure.Persistence;
using Microsoft.EntityFrameworkCore;
using Microsoft.Extensions.Caching.Memory;
using Microsoft.Extensions.Logging.Abstractions;
using Xunit;

namespace LHT.Tests;

/// <summary>Nguồn giá giả (không gọi mạng trong test).</summary>
internal sealed class FakeMarketProvider(string key, bool reference, params string[] sides) : IMarketQuoteProvider
{
    public string SourceKey => key;
    public string Kind => MarketKinds.Fx;
    public string DisplayName => key.ToUpperInvariant();
    public string? SourceUrl => $"https://{key}.example";
    public string? Attribution => reference ? "Ghi công nguồn" : null;
    public bool IsReference => reference;
    public IReadOnlyList<string> Sides { get; } = sides;
    public Func<MarketBatch>? Next { get; set; }
    public Exception? Throw { get; set; }
    public int Calls;
    public TimeSpan Delay { get; set; }

    public async Task<MarketBatch> FetchAsync(CancellationToken ct)
    {
        Interlocked.Increment(ref Calls);
        if (Delay > TimeSpan.Zero) await Task.Delay(Delay, ct);
        if (Throw is not null) throw Throw;
        return Next!();
    }
}

/// <summary>Kiểm thử thuần (không CSDL): cấu hình, bộ đọc nguồn, chuẩn hoá đơn vị, lọc giá sai.</summary>
public sealed class MarketPureTests
{
    private static readonly HashSet<string> Providers = ["vcb", "erapi"];

    private static MarketPricesOptions Good() => new()
    {
        Fx = new FxOptions { Codes = ["USD", "EUR", "JPY"], Sources = ["vcb", "erapi"] },
    };

    [Fact]
    public void BE03_InvalidConfig_IsRejected_AndLastKnownGoodKept()
    {
        var cfg = new MarketConfig(Good(), Providers);
        var version = cfg.Version;
        Assert.Equal(["USD", "EUR", "JPY"], cfg.Current.Fx.Codes);

        var dup = Good(); dup.Fx.Codes = ["USD", "usd"];
        Assert.False(cfg.Apply(dup));
        Assert.Contains(cfg.LastErrors, e => e.Contains("trùng"));
        var bad = Good(); bad.Fx.Codes = ["US"]; bad.Fx.Sources = ["sjc-secret"]; bad.Home.FxLimit = 99;
        Assert.False(cfg.Apply(bad));
        Assert.Equal(3, cfg.LastErrors.Count);
        var baseInList = Good(); baseInList.Fx.BaseCode = "USD";
        Assert.False(cfg.Apply(baseInList));
        // Giữ nguyên bản hợp lệ trước đó
        Assert.Equal(version, cfg.Version);
        Assert.Equal(["USD", "EUR", "JPY"], cfg.Current.Fx.Codes);

        // Ngay từ đầu đã sai → tắt hẳn, không đoán
        var off = new MarketConfig(bad, Providers);
        Assert.False(off.Current.Enabled);
    }

    [Fact]
    public void FX02_ConfigChange_ChangesVersion_AndEmptyListIsNotAll()
    {
        var cfg = new MarketConfig(Good(), Providers);
        var v1 = cfg.Version;
        var next = Good(); next.Fx.Codes = ["GBP", "EUR", "JPY"];
        Assert.True(cfg.Apply(next));
        Assert.NotEqual(v1, cfg.Version);
        Assert.Equal(["GBP", "EUR", "JPY"], cfg.Current.Fx.Codes);

        var empty = new MarketConfig(new MarketPricesOptions(), Providers);
        Assert.Empty(empty.Current.Fx.Codes); // rỗng = không công bố mã nào
        Assert.Contains("Fx bật nhưng Fx.Codes rỗng → không công bố mã nào", MarketConfig.Warnings(empty.Current, Providers));
        Assert.Contains(MarketConfig.Warnings(new MarketPricesOptions { Gold = new GoodsOptions { Enabled = true, Sources = ["sjc"] } }, Providers),
            w => w.StartsWith("Gold bật nhưng chưa có nguồn đã duyệt"));
    }

    [Fact]
    public void FX06_FX07_Vcb_KeepsThreeSides_MissingColumnStaysMissing()
    {
        const string xml = """
            <ExrateList>
              <DateTime>12/5/2026 7:35:47 PM</DateTime>
              <Exrate CurrencyCode="USD" CurrencyName="US DOLLAR " Buy="25,870.00" Transfer="25,900.00" Sell="26,280.00" />
              <Exrate CurrencyCode="KRW" CurrencyName="KOREAN WON" Buy="17.05" Transfer="18.95" Sell="20.56" />
              <Exrate CurrencyCode="DKK" CurrencyName="DANISH KRONE" Buy="-" Transfer="3,702.07" Sell="3,843.67" />
              <Exrate CurrencyCode="KWD" CurrencyName="KUWAITI DINAR" Buy="-" Transfer="-" Sell="88,000.00" />
            </ExrateList>
            """;
        var rows = VcbMarketProvider.ToRows(FxFeedClient.ParseVcb(xml));
        Assert.Equal(25_870m, rows.Single(r => r.ProductCode == "USD" && r.Side == MarketSides.BuyCash).Value);
        Assert.Equal(25_900m, rows.Single(r => r.ProductCode == "USD" && r.Side == MarketSides.BuyTransfer).Value);
        Assert.Equal(26_280m, rows.Single(r => r.ProductCode == "USD" && r.Side == MarketSides.Sell).Value);
        Assert.Equal(18.95m, rows.Single(r => r.ProductCode == "KRW" && r.Side == MarketSides.BuyTransfer).Value); // FX12 đủ chữ số
        Assert.DoesNotContain(rows, r => r.ProductCode == "DKK" && r.Side == MarketSides.BuyCash);
        Assert.Equal([MarketSides.Sell], rows.Where(r => r.ProductCode == "KWD").Select(r => r.Side));
    }

    [Fact]
    public void FX05_ListedPer100Units_NormalizedToOne()
    {
        var r = MarketRow.Listed("JPY", MarketSides.Sell, 17_000m, 100m);
        Assert.Equal(170m, r.Value);
        Assert.Equal(100m, r.UnitFactor);
    }

    [Fact]
    public void FX11_ZeroNegativeAndJunk_Rejected()
    {
        var (rows, rejected) = MarketRefreshService.Clean([
            new("USD", MarketSides.Sell, 26_000m),
            new("EUR", MarketSides.Sell, 0m),
            new("JPY", MarketSides.Sell, -1m),
            new("<x>", MarketSides.Sell, 5m),
            new("GBP", "midnight", 5m),
            new("USD", MarketSides.Sell, 27_000m), // trùng → giữ dòng đầu
        ]);
        Assert.Equal(["USD"], rows.Select(r => r.ProductCode));
        Assert.Equal(26_000m, rows[0].Value);
        Assert.Equal(5, rejected);
    }

    [Fact]
    public void ErApi_UsdBase_KeepsPrecision()
    {
        const string json = """{"result":"success","time_last_update_unix":1796428951,"rates":{"USD":1,"VND":25900,"AUD":1.5383,"KRW":1366.8}}""";
        var s = FxFeedClient.ParseErApi(json, DateTimeOffset.UnixEpoch);
        Assert.Equal(Math.Round(25_900m / 1.5383m, 10), s.VndPerUnit["AUD"]); // ~16 837, không phải 17 241 như gốc VND làm tròn
        Assert.InRange(s.VndPerUnit["KRW"], 18.94m, 18.96m);
        Assert.Equal("1796428951", s.Revision?.ToString());
    }

    [Fact]
    public void S05_SchemaChange_IsRejected()
    {
        Assert.Throws<MarketSourceException>(() => FxFeedClient.ParseErApi("""{"result":"success","rates":{"USD":1}}""", DateTimeOffset.UnixEpoch));
        Assert.Throws<System.Xml.XmlException>(() => FxFeedClient.ParseVcb("<html><body>Bảo trì</body>"));
        Assert.Empty(FxFeedClient.ParseVcb("<ExrateList><Other/></ExrateList>"));
    }

    [Fact]
    public async Task S17_DtdAndOversizedPayload_Rejected()
    {
        const string xxe = """<?xml version="1.0"?><!DOCTYPE x [<!ENTITY e SYSTEM "file:///etc/passwd">]><ExrateList><Exrate CurrencyCode="USD" Sell="&e;"/></ExrateList>""";
        Assert.Throws<System.Xml.XmlException>(() => FxFeedClient.ParseVcb(xxe));
        var big = new MemoryStream(Encoding.UTF8.GetBytes(new string('a', 5000)));
        var ex = await Assert.ThrowsAsync<MarketSourceException>(() => FxFeedClient.ReadLimitedAsync(big, 4096, default));
        Assert.Equal("TOO_LARGE", ex.Code);
    }

    [Fact]
    public void G02_G03_G04_GoldUnits()
    {
        Assert.Equal(10_000_000m, GoldUnits.ConvertPrice(100_000_000m, "luong", "chi"));   // 1 lượng = 10 chỉ
        Assert.Equal(100_000_000m / 37.5m, GoldUnits.ConvertPrice(100_000_000m, "luong", "g"));
        // Sản phẩm 5 chỉ nhưng niêm yết theo lượng: giá 5 chỉ = nửa giá lượng, không chia 5
        Assert.Equal(50_000_000m, GoldUnits.ConvertPrice(100_000_000m, "luong", "chi") * 5);
        Assert.Equal(31.1034768m / 37.5m, GoldUnits.ConvertPrice(1m, "luong", "ozt"), 12);
    }

    [Fact]
    public void S04_Backoff_GrowsAndIsCapped()
    {
        var first = MarketRefreshService.Backoff(1, 60);
        var later = MarketRefreshService.Backoff(10, 60);
        Assert.InRange(first.TotalMinutes, 4, 6.1);
        Assert.InRange(later.TotalMinutes, 288, 432); // tối đa 6 giờ ± nhiễu
    }
}

/// <summary>Kiểm thử tích hợp SQL Server: ghi lịch sử, nguồn lỗi, phạm vi công bố, tính chéo, lịch sử biểu đồ.</summary>
public sealed class MarketPricesTests : IAsyncLifetime
{
    private readonly string _dbName = $"LHT_MarketTest_{Guid.NewGuid():N}";
    private static readonly DateTimeOffset T0 = new(2026, 12, 5, 3, 0, 0, TimeSpan.Zero); // 10:00 giờ VN

    private AppDbContext CreateDb(TimeProvider? clock = null) => new(new DbContextOptionsBuilder<AppDbContext>()
        .UseSqlServer(TestDb.ConnStr(_dbName), sql => sql.EnableRetryOnFailure()) // giống máy chủ thật
        .AddInterceptors(new AuditInterceptor(clock ?? TimeProvider.System))
        .Options);

    public async Task InitializeAsync()
    {
        await using var db = CreateDb();
        await db.Database.MigrateAsync();
        MarketRefreshService.ResetForTests();
    }

    public async Task DisposeAsync()
    {
        await using var db = CreateDb();
        await db.Database.EnsureDeletedAsync();
    }

    private static MarketPricesOptions Opts(params string[] codes) => new()
    {
        Fx = new FxOptions { Codes = [.. codes], Sources = ["vcb", "erapi"], StaleAfterMinutes = 240 },
    };

    private sealed class Rig
    {
        public required FakeClock Clock;
        public required MarketConfig Config;
        public required FakeMarketProvider Vcb;
        public required FakeMarketProvider Er;
        public IMarketQuoteProvider[] All => [Vcb, Er];
    }

    private static Rig NewRig(MarketPricesOptions o)
    {
        var vcb = new FakeMarketProvider("vcb", false, MarketSides.BuyCash, MarketSides.BuyTransfer, MarketSides.Sell);
        var er = new FakeMarketProvider("erapi", true, MarketSides.Reference);
        return new Rig { Clock = new FakeClock(T0), Config = new MarketConfig(o, ["vcb", "erapi"]), Vcb = vcb, Er = er };
    }

    private static MarketBatch VcbBatch(DateTimeOffset at, decimal usdSell, decimal eurSell = 28_900m) => new([
        new("USD", MarketSides.BuyCash, usdSell - 400), new("USD", MarketSides.BuyTransfer, usdSell - 380), new("USD", MarketSides.Sell, usdSell),
        new("EUR", MarketSides.BuyTransfer, eurSell - 1_100), new("EUR", MarketSides.Sell, eurSell),
        new("JPY", MarketSides.BuyTransfer, 157.55m), new("JPY", MarketSides.Sell, 166.72m),
        new("DKK", MarketSides.Sell, 3_843m), // không công bố → không lưu
    ], null, null, at);

    private static MarketBatch ErBatch(DateTimeOffset at, decimal twd = 820m) => new([
        new("USD", MarketSides.Reference, 25_910m), new("TWD", MarketSides.Reference, twd), new("EUR", MarketSides.Reference, 27_700m),
    ], at.AddHours(-3), "1796428951", at);

    private async Task<List<MarketRefreshService.SourceResult>> RefreshAsync(Rig r, bool force = false, MarketRefreshService.Mode mode = MarketRefreshService.Mode.Scheduled)
    {
        await using var db = CreateDb(r.Clock);
        return await new MarketRefreshService(db, r.All, r.Config, r.Clock, NullLogger<MarketRefreshService>.Instance).RunAsync(default, force, mode);
    }

    private MarketQueryService Query(AppDbContext db, Rig r) => new(db, r.Config, r.All, r.Clock, new MemoryCache(new MemoryCacheOptions()));

    [Fact]
    public async Task S12_S13_S08_HistoryOnlyGrowsOnRealChange_AndOnlyPublishedCodesStored()
    {
        var r = NewRig(Opts("USD", "EUR", "JPY", "TWD"));
        r.Vcb.Next = () => VcbBatch(r.Clock.GetUtcNow(), 26_280m);
        r.Er.Next = () => ErBatch(r.Clock.GetUtcNow());

        var res = await RefreshAsync(r);
        Assert.All(res, x => Assert.Equal("ok", x.Status));
        await using (var db = CreateDb())
        {
            Assert.DoesNotContain(await db.Set<MarketInstrument>().Select(i => i.ProductCode).ToListAsync(), c => c == "DKK");
            Assert.Equal(7 + 3, await db.Set<MarketQuote>().CountAsync());
            Assert.Equal("observed", (await db.Set<MarketQuote>().Join(db.Set<MarketInstrument>().Where(i => i.SourceKey == "vcb"), x => x.InstrumentId, i => i.Id, (x, i) => x).FirstAsync()).TimestampQuality);
        }

        // Chạy lại (khởi động lại job), giá y nguyên → không sinh lịch sử giả
        r.Clock.Now = T0.AddHours(1);
        await RefreshAsync(r);
        await using (var db = CreateDb()) Assert.Equal(10, await db.Set<MarketQuote>().CountAsync());

        // USD bán đổi trong ngày → chỉ thêm đúng các chuỗi đổi
        r.Clock.Now = T0.AddHours(2);
        r.Vcb.Next = () => VcbBatch(r.Clock.GetUtcNow(), 26_300m);
        var again = await RefreshAsync(r);
        Assert.Equal(3, again.Single(x => x.Source == "vcb").Inserted);
        await using (var db = CreateDb())
        {
            var status = await db.Set<MarketSourceStatus>().SingleAsync(s => s.SourceKey == "erapi");
            Assert.Equal(T0.AddHours(-3).AddHours(2), status.LastPublishedAt);
        }
    }

    [Fact]
    public async Task S04_S06_S07_S03_FailingSource_KeepsData_OtherSourceStillUpdates_RetryAfterHonored()
    {
        var r = NewRig(Opts("USD", "TWD"));
        r.Vcb.Next = () => VcbBatch(r.Clock.GetUtcNow(), 26_280m);
        r.Er.Next = () => ErBatch(r.Clock.GetUtcNow());
        await RefreshAsync(r);

        // VCB trả lô rỗng; ER vẫn tốt và có giá mới
        r.Clock.Now = T0.AddHours(1);
        r.Vcb.Next = () => new MarketBatch([], null, null, r.Clock.GetUtcNow());
        r.Er.Next = () => ErBatch(r.Clock.GetUtcNow(), twd: 830m);
        var res = await RefreshAsync(r);
        Assert.Equal("EMPTY", res.Single(x => x.Source == "vcb").ErrorCode);
        Assert.Equal(1, res.Single(x => x.Source == "erapi").Inserted);
        await using (var db = CreateDb())
        {
            var st = await db.Set<MarketSourceStatus>().SingleAsync(s => s.SourceKey == "vcb");
            Assert.Equal("error", st.Status);
            Assert.Equal(T0, st.LastSuccessAt); // không dời giờ thành công khi lỗi
            Assert.Equal(1, st.ConsecutiveFailures);
            Assert.NotNull(st.RetryAfter);
            Assert.Equal(3, await db.Set<MarketQuote>().CountAsync(q => db.Set<MarketInstrument>().Any(i => i.Id == q.InstrumentId && i.SourceKey == "vcb")));
        }

        // 429 với Retry-After 2 giờ → các lượt trong 2 giờ không gọi nguồn
        r.Clock.Now = T0.AddHours(3);
        r.Vcb.Throw = new MarketSourceException("HTTP_429", TimeSpan.FromHours(2));
        await RefreshAsync(r);
        var calls = r.Vcb.Calls;
        r.Clock.Now = T0.AddHours(4);
        var skipped = await RefreshAsync(r);
        Assert.Equal("skipped", skipped.Single(x => x.Source == "vcb").Status);
        Assert.Equal(calls, r.Vcb.Calls);
        r.Clock.Now = T0.AddHours(5).AddMinutes(1);
        r.Vcb.Throw = null;
        r.Vcb.Next = () => VcbBatch(r.Clock.GetUtcNow(), 26_280m);
        Assert.Equal("ok", (await RefreshAsync(r)).Single(x => x.Source == "vcb").Status);
        await using (var db = CreateDb())
            Assert.Equal(0, (await db.Set<MarketSourceStatus>().SingleAsync(s => s.SourceKey == "vcb")).ConsecutiveFailures);
    }

    [Fact]
    public async Task Schedule_30MinFromLastFetch_ManualButtonHasCooldown_AndResetsSchedule()
    {
        var o = Opts("USD");
        o.IntervalMinutes = 30;
        o.ManualCooldownMinutes = 5;
        var r = NewRig(o);
        r.Vcb.Next = () => VcbBatch(r.Clock.GetUtcNow(), 26_280m);
        r.Er.Next = () => ErBatch(r.Clock.GetUtcNow());
        Assert.All(await RefreshAsync(r), x => Assert.Equal("ok", x.Status));

        // Job chạy mỗi phút: chưa đủ 30 phút → không gọi nguồn
        r.Clock.Now = T0.AddMinutes(29);
        var early = await RefreshAsync(r);
        Assert.All(early, x => Assert.Equal("skipped", x.Status));
        Assert.Equal(T0.AddMinutes(30), early.Single(x => x.Source == "vcb").NextAt);
        Assert.Equal(1, r.Vcb.Calls);

        // Bấm "Lấy giá ngay" lần 1 (đã qua 5 phút) → lấy ngay
        var manual = await RefreshAsync(r, mode: MarketRefreshService.Mode.Manual);
        Assert.Equal("ok", manual.Single(x => x.Source == "vcb").Status);
        Assert.Equal(2, r.Vcb.Calls);

        // Bấm lại sau 2 phút → chưa cho, báo giờ bấm lại được
        r.Clock.Now = T0.AddMinutes(31);
        var again = await RefreshAsync(r, mode: MarketRefreshService.Mode.Manual);
        Assert.Equal("skipped", again.Single(x => x.Source == "vcb").Status);
        Assert.Equal(T0.AddMinutes(34), again.Single(x => x.Source == "vcb").NextAt);
        Assert.Equal(2, r.Vcb.Calls);

        // Lịch tự động tính lại từ lần bấm tay (phút 29) → phút 50 chưa tới, phút 59 tới lượt
        r.Clock.Now = T0.AddMinutes(50);
        Assert.Equal("skipped", (await RefreshAsync(r)).Single(x => x.Source == "vcb").Status);
        r.Clock.Now = T0.AddMinutes(59);
        Assert.Equal("ok", (await RefreshAsync(r)).Single(x => x.Source == "vcb").Status);
        Assert.Equal(3, r.Vcb.Calls);
    }

    [Fact]
    public async Task S02_ConcurrentRefresh_SingleFlight()
    {
        var r = NewRig(Opts("USD"));
        r.Vcb.Delay = TimeSpan.FromMilliseconds(300);
        r.Vcb.Next = () => VcbBatch(r.Clock.GetUtcNow(), 26_280m);
        r.Er.Next = () => ErBatch(r.Clock.GetUtcNow());
        await Task.WhenAll(Enumerable.Range(0, 20).Select(_ => RefreshAsync(r)));
        Assert.Equal(1, r.Vcb.Calls);
        await using var db = CreateDb();
        Assert.Equal(3, await db.Set<MarketQuote>().CountAsync(q => db.Set<MarketInstrument>().Any(i => i.Id == q.InstrumentId && i.SourceKey == "vcb")));
    }

    [Fact]
    public async Task FX01_FX02_FX18_BE05_Config_OrderSourcePriority_Missing_Scope()
    {
        var r = NewRig(Opts("USD", "TWD", "EUR", "XAF"));
        r.Vcb.Next = () => VcbBatch(r.Clock.GetUtcNow(), 26_280m);
        r.Er.Next = () => ErBatch(r.Clock.GetUtcNow());
        await RefreshAsync(r);

        await using (var db = CreateDb())
        {
            var cfg = await Query(db, r).GetConfigAsync(default);
            var fx = cfg.Groups.Single(g => g.Kind == MarketKinds.Fx);
            Assert.Equal(["fx:vcb:USD", "fx:erapi:TWD", "fx:vcb:EUR"], fx.Instruments.Select(i => i.Id)); // đúng thứ tự, VCB ưu tiên, TWD lấy nguồn tham chiếu
            Assert.Equal(["XAF"], fx.Missing);                                                         // không có nguồn → báo thiếu, không giả 1:1
            Assert.Equal("Yên Nhật", CurrencyNames.NameOf("JPY"));
            Assert.Equal("Đài tệ", fx.Instruments[1].Name);
            Assert.True(fx.Instruments[1].IsReference);
            Assert.Contains(cfg.Sources, s => s.Key == "erapi" && s.Attribution == "Ghi công nguồn");
            var gold = cfg.Groups.Single(g => g.Kind == MarketKinds.Gold);
            Assert.False(gold.Available);
            Assert.Equal("https://sjc.com.vn/gia-vang-online", gold.OfficialUrl);
            Assert.Equal(["fx", "gold", "fuel"], cfg.Home.Select(h => h.Kind));
            Assert.True(cfg.Home[0].Enabled);
            Assert.False(cfg.Home[1].Enabled);

            // Yêu cầu mã ngoài danh sách công bố → không trả, ghi vào missing
            var latest = await Query(db, r).GetLatestAsync(null, ["fx:vcb:USD", "fx:vcb:DKK", "fx:erapi:JPY"], default);
            Assert.All(latest.Quotes, q => Assert.Equal("fx:vcb:USD", q.InstrumentId));
            Assert.Equal(["fx:vcb:DKK", "fx:erapi:JPY"], latest.Missing);
        }

        // Máy chủ đổi danh sách: bỏ USD, thêm GBP (chưa có), đổi thứ tự → phiên bản đổi, không cần cập nhật app
        await using (var db = CreateDb())
        {
            var v1 = (await Query(db, r).GetConfigAsync(default)).Version;
            var o = Opts("EUR", "TWD", "GBP");
            Assert.True(r.Config.Apply(o));
            var cfg = await Query(db, r).GetConfigAsync(default);
            Assert.NotEqual(v1, cfg.Version);
            Assert.Equal(["fx:vcb:EUR", "fx:erapi:TWD"], cfg.Groups[0].Instruments.Select(i => i.Id));
            Assert.Equal(["GBP"], cfg.Groups[0].Missing);
        }
    }

    [Fact]
    public async Task Latest_PreviousComparable_Freshness_AndCrossBase()
    {
        var r = NewRig(Opts("USD", "EUR"));
        r.Vcb.Next = () => VcbBatch(r.Clock.GetUtcNow(), 26_280m, eurSell: 28_900m);
        r.Er.Next = () => ErBatch(r.Clock.GetUtcNow());
        await RefreshAsync(r);
        r.Clock.Now = T0.AddHours(1);
        r.Vcb.Next = () => VcbBatch(r.Clock.GetUtcNow(), 26_300m, eurSell: 28_900m);
        await RefreshAsync(r);

        await using (var db = CreateDb())
        {
            var latest = await Query(db, r).GetLatestAsync(MarketKinds.Fx, null, default);
            var usdSell = latest.Quotes.Single(q => q.InstrumentId == "fx:vcb:USD" && q.Side == MarketSides.Sell);
            Assert.Equal(26_300m, usdSell.Value);
            Assert.Equal(26_280m, usdSell.PreviousValue); // kỳ trước cùng nguồn, cùng mã, cùng loại giá
            Assert.Equal("fresh", usdSell.Freshness);
            var eurSell = latest.Quotes.Single(q => q.InstrumentId == "fx:vcb:EUR" && q.Side == MarketSides.Sell);
            Assert.Null(eurSell.PreviousValue);           // chưa từng đổi → không có kỳ trước (app hiện —)
            Assert.DoesNotContain(latest.Quotes, q => q.InstrumentId == "fx:vcb:EUR" && q.Side == MarketSides.BuyCash); // thiếu cột → không giả
        }

        // S10: quá 4 giờ không lấy được → dữ liệu cũ
        r.Clock.Now = T0.AddHours(6);
        await using (var db = CreateDb())
        {
            var latest = await Query(db, r).GetLatestAsync(MarketKinds.Fx, null, default);
            Assert.All(latest.Quotes, q => Assert.Equal("stale", q.Freshness));
        }

        // FX04 / FX09: đồng đối chiếu EUR → tỷ giá chéo từ giá chuyển khoản cùng nguồn
        var o = Opts("USD");
        o.Fx.BaseCode = "EUR";
        Assert.True(r.Config.Apply(o));
        r.Clock.Now = T0.AddHours(7);
        await RefreshAsync(r);
        await using (var db = CreateDb())
        {
            var latest = await Query(db, r).GetLatestAsync(MarketKinds.Fx, null, default);
            var usd = Assert.Single(latest.Quotes);
            Assert.Equal("EUR", latest.BaseCode);
            Assert.True(usd.Cross);
            Assert.Equal(MarketSides.Reference, usd.Side);
            Assert.Equal(Math.Round((26_300m - 380) / (28_900m - 1_100), 10), usd.Value);
        }
    }

    [Fact]
    public async Task History_RealPointsOnly_WithBaseline_AndScope()
    {
        var r = NewRig(Opts("USD"));
        r.Er.Next = () => ErBatch(r.Clock.GetUtcNow());
        var prices = new[] { 26_100m, 26_200m, 26_200m, 26_250m };
        for (var d = 0; d < prices.Length; d++)
        {
            r.Clock.Now = T0.AddDays(-40 + d * 15); // ngày -40, -25, -10, +5 (giá ngày -10 trùng → không có điểm)
            var p = prices[d];
            r.Vcb.Next = () => VcbBatch(r.Clock.GetUtcNow(), p);
            await RefreshAsync(r, force: true);
        }
        r.Clock.Now = T0.AddDays(6);
        await using var db = CreateDb();
        var h = (await Query(db, r).GetHistoryAsync("fx:vcb:USD", MarketSides.Sell, 30, default))!;
        Assert.Equal([26_200m, 26_250m], h.Points.Select(p => p.Value)); // điểm trước khoảng (ngày -25) làm mốc đầu kỳ
        Assert.True(h.Points[0].Baseline);
        Assert.False(h.Points[1].Baseline);
        Assert.True(h.Points.Zip(h.Points.Skip(1)).All(x => x.First.At < x.Second.At));
        var h7 = (await Query(db, r).GetHistoryAsync("fx:vcb:USD", MarketSides.Sell, 7, default))!;
        Assert.Equal(2, h7.Points.Count);
        Assert.Null(await Query(db, r).GetHistoryAsync("fx:vcb:DKK", null, 30, default));          // ngoài phạm vi
        Assert.Null(await Query(db, r).GetHistoryAsync("fx:vcb:USD", MarketSides.Reference, 30, default)); // VCB không có loại giá này
    }

    [Fact]
    public async Task FX15_StaleQuote_NotWrittenAsTodayAccountingRate()
    {
        var clock = new FakeClock(T0);
        Guid uid;
        await using (var db = CreateDb(clock))
        {
            uid = Guid.CreateVersion7();
            db.Users.Add(new User { Id = uid, Email = "stale@test.local", Username = "stale", PasswordHash = "x", DisplayName = "stale" });
            db.Set<AppSettings>().Add(new AppSettings { Id = Guid.CreateVersion7(), UserId = uid, BaseCurrencyCode = "VND" });
            db.Set<Currency>().Add(new Currency { Id = Guid.CreateVersion7(), UserId = uid, Code = "USD", Name = "USD", Symbol = "$", AutoRate = true });
            await db.SaveChangesAsync();
        }
        // Nguồn lỗi từ hôm qua, chỉ còn bản đệm 20 giờ trước
        var src = new FakeRates(new() { ["USD"] = 25_000m }) { AsOf = T0.AddHours(-20) };
        await using (var db = CreateDb(clock))
        {
            var res = await new AutoExchangeRateService(db, src, clock, new NoopRealtime()).RunAsync(default);
            Assert.Equal(0, res.Created);
            Assert.Equal(["USD"], res.MissingCodes);
        }
        src.AsOf = T0.AddMinutes(-5);
        await using (var db = CreateDb(clock))
            Assert.Equal(1, (await new AutoExchangeRateService(db, src, clock, new NoopRealtime()).RunAsync(default)).Created);
    }
}
