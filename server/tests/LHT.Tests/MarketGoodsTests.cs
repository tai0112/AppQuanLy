using LHT.Application.Common;
using LHT.Application.Features.MarketPrices;
using LHT.Domain.Entities;
using LHT.Infrastructure.Persistence;
using Microsoft.EntityFrameworkCore;
using Microsoft.Extensions.Caching.Memory;
using Microsoft.Extensions.Logging.Abstractions;
using Xunit;

namespace LHT.Tests;

/// <summary>Cấu hình danh mục vàng / xăng dầu (không CSDL).</summary>
public sealed class MarketGoodsConfigTests
{
    private static readonly string[] Keys = ["vcb", "erapi", .. ManualMarketSources.All.Select(s => s.Key)];

    [Fact]
    public void BE03_ProductCatalog_Validated()
    {
        var o = new MarketPricesOptions
        {
            Gold = new GoodsOptions
            {
                Enabled = true, Sources = ["sjc"], DisplayUnit = "luong",
                Products =
                [
                    new() { Source = "sjc", Code = "SJC_1L", Name = "Miếng", Unit = "luong", Regions = ["HCM"] },
                    new() { Source = "sjc", Code = "SJC_1L", Name = "Trùng", Unit = "luong" },          // trùng mã
                    new() { Source = "petrolimex", Code = "X", Name = "Sai nhóm", Unit = "luong" },     // nguồn xăng trong nhóm vàng
                    new() { Source = "doji", Code = "D", Name = "Chưa bật nguồn", Unit = "luong" },     // nguồn chưa có trong Sources → chỉ cảnh báo
                    new() { Source = "sjc", Code = "L", Name = "Lít", Unit = "lit" },                   // đơn vị sai nhóm
                    new() { Source = "sjc", Code = "R", Name = "Bán lẻ", Unit = "chi", Sides = ["retail"] },
                ],
            },
        };
        var errors = MarketConfig.Validate(o, new HashSet<string>(Keys));
        Assert.Contains(errors, e => e.Contains("trùng sản phẩm"));
        Assert.Contains(errors, e => e.Contains("không thuộc nhóm Gold"));
        Assert.DoesNotContain(errors, e => e.Contains("'doji'")); // nguồn chưa bật: chỉ cảnh báo, sản phẩm tạm ẩn
        Assert.Contains(MarketConfig.Warnings(o, new HashSet<string>(Keys)), w => w.Contains("'doji'"));
        Assert.Contains(errors, e => e.Contains("đơn vị 'lit'"));
        Assert.Contains(errors, e => e.Contains("loại giá 'retail'"));

        // Cấu hình sai sau khi đang chạy → giữ bản hợp lệ trước
        var cfg = new MarketConfig(new MarketPricesOptions(), Keys);
        var v = cfg.Version;
        Assert.False(cfg.Apply(o));
        Assert.Equal(v, cfg.Version);
    }

    [Fact]
    public void Defaults_SidesFilledPerKind()
    {
        var cfg = new MarketConfig(new MarketPricesOptions
        {
            Fuel = new GoodsOptions { Enabled = true, Sources = ["petrolimex"], Products = [new() { Source = "petrolimex", Code = "RON95_III", Name = "RON 95-III", Unit = "lit", Regions = ["1", "2"] }] },
        }, Keys);
        Assert.Empty(cfg.LastErrors);
        Assert.Equal(["retail"], cfg.Current.Fuel.Products[0].Sides);
        Assert.Equal("retail", cfg.Current.Fuel.PreferredSide);
        Assert.Equal("sell", cfg.Current.Gold.PreferredSide);
    }
}

/// <summary>Nhập giá vàng / xăng dầu bởi quản trị viên + đọc lại cho app (SQL Server).</summary>
public sealed class MarketGoodsTests : IAsyncLifetime
{
    private readonly string _dbName = $"LHT_MarketGoods_{Guid.NewGuid():N}";
    private static readonly DateTimeOffset T0 = new(2026, 12, 5, 3, 0, 0, TimeSpan.Zero);
    private static readonly Guid Admin = Guid.CreateVersion7();
    private readonly FakeClock _clock = new(T0);
    private readonly IMarketQuoteProvider[] _providers = [.. ManualMarketProvider.CreateAll()];
    private MarketConfig _config = null!;

    private AppDbContext CreateDb() => new(new DbContextOptionsBuilder<AppDbContext>()
        .UseSqlServer(TestDb.ConnStr(_dbName), sql => sql.EnableRetryOnFailure()) // giống máy chủ thật
        .AddInterceptors(new AuditInterceptor(_clock))
        .Options);

    private static MarketPricesOptions Opts(string goldUnit = "luong", bool valuation = false) => new()
    {
        Fx = new FxOptions { Enabled = false },
        Gold = new GoodsOptions
        {
            Enabled = true, Sources = ["sjc", "doji"], DisplayUnit = goldUnit, StaleAfterMinutes = 1440, MaxDeviationPct = 10, ValuationEnabled = valuation,
            Products =
            [
                new() { Source = "sjc", Code = "SJC_1L", Name = "Vàng miếng SJC", Unit = "luong", Regions = ["HCM", "HN"] },
                new() { Source = "sjc", Code = "NHAN", Name = "Nhẫn tròn 9999", Unit = "chi", Regions = ["HCM"] },
                new() { Source = "doji", Code = "NHAN", Name = "Nhẫn tròn 9999", Unit = "luong", Regions = ["HN"] },
                new() { Source = "sjc", Code = "CU", Name = "Sản phẩm cũ", Unit = "luong", Active = false },
            ],
        },
        Fuel = new GoodsOptions
        {
            Enabled = true, Sources = ["petrolimex"], StaleAfterMinutes = 10080,
            Products =
            [
                new() { Source = "petrolimex", Code = "RON95_III", Name = "Xăng RON 95-III", Unit = "lit", Regions = ["1", "2"] },
                new() { Source = "petrolimex", Code = "E5_RON92", Name = "Xăng E5 RON 92-II", Unit = "lit", Regions = ["1", "2"] },
                new() { Source = "petrolimex", Code = "FO", Name = "Mazut No2B", Unit = "kg", Regions = ["1"] },
            ],
        },
    };

    public async Task InitializeAsync()
    {
        await using var db = CreateDb();
        await db.Database.MigrateAsync();
        MarketRefreshService.ResetForTests();
        _config = new MarketConfig(Opts(), ["vcb", "erapi", .. ManualMarketSources.All.Select(s => s.Key)]);
        Assert.Empty(_config.LastErrors);
    }

    public async Task DisposeAsync()
    {
        await using var db = CreateDb();
        await db.Database.EnsureDeletedAsync();
    }

    private async Task<ManualEntryResult> Submit(ManualEntryRequest req)
    {
        await using var db = CreateDb();
        var refresh = new MarketRefreshService(db, _providers, _config, _clock, NullLogger<MarketRefreshService>.Instance);
        return await new MarketManualEntryService(db, _providers, _config, refresh, _clock, NullLogger<MarketManualEntryService>.Instance).SubmitAsync(req, Admin, default);
    }

    private static ManualEntryRequest Gold(string source, params ManualEntryItem[] items) => new(MarketKinds.Gold, source, T0, null, [.. items]);

    private MarketQueryService Query(AppDbContext db) => new(db, _config, _providers, _clock, new MemoryCache(new MemoryCacheOptions()));

    private async Task<(MarketConfigDto Cfg, MarketLatestDto Latest)> Read()
    {
        await using var db = CreateDb();
        var q = Query(db);
        return (await q.GetConfigAsync(default), await q.GetLatestAsync(null, null, default));
    }

    [Fact]
    public async Task G01_G05_G06_G07_BuySellPerBrandAndRegion_NoFakeSide()
    {
        var res = await Submit(Gold("sjc",
            new ManualEntryItem("SJC_1L", "HCM", "buy", 150_000_000m), new ManualEntryItem("SJC_1L", "HCM", "sell", 152_000_000m),
            new ManualEntryItem("SJC_1L", "HN", "buy", 150_100_000m), new ManualEntryItem("SJC_1L", "HN", "sell", 152_100_000m),
            new ManualEntryItem("NHAN", "HCM", "buy", 14_800_000m))); // chỉ có giá mua
        Assert.True(res.Saved);
        Assert.Equal(5, res.Inserted);
        await Submit(Gold("doji", new ManualEntryItem("NHAN", "HN", "buy", 148_500_000m), new ManualEntryItem("NHAN", "HN", "sell", 151_000_000m)));

        var (cfg, latest) = await Read();
        var gold = cfg.Groups.Single(g => g.Kind == MarketKinds.Gold);
        Assert.True(gold.Available);
        // Cùng tên khác thương hiệu → hai mã riêng; khác vùng → hai chuỗi riêng; đúng thứ tự danh mục
        Assert.Equal(["gold:sjc:SJC_1L:HCM", "gold:sjc:SJC_1L:HN", "gold:sjc:NHAN:HCM", "gold:doji:NHAN:HN"], gold.Instruments.Select(i => i.Id));
        Assert.All(gold.Instruments, i => Assert.True(i.Manual));
        var hcm = latest.Quotes.Where(q => q.InstrumentId == "gold:sjc:SJC_1L:HCM").ToDictionary(q => q.Side);
        Assert.Equal(150_000_000m, hcm["buy"].Value);   // doanh nghiệp mua vào
        Assert.Equal(152_000_000m, hcm["sell"].Value);  // doanh nghiệp bán ra (spread 2 triệu)
        Assert.Equal(T0, hcm["buy"].PublishedAt);
        Assert.Equal(150_100_000m, latest.Quotes.Single(q => q.InstrumentId == "gold:sjc:SJC_1L:HN" && q.Side == "buy").Value);
        // Chỉ có giá mua → không có dòng bán
        Assert.DoesNotContain(latest.Quotes, q => q.InstrumentId == "gold:sjc:NHAN:HCM" && q.Side == "sell");
        // Sản phẩm chưa có giá → nằm trong missing, không hiện 0
        Assert.DoesNotContain(gold.Instruments, i => i.Code == "CU");
        Assert.Contains("Sản phẩm cũ", gold.Missing);
    }

    [Fact]
    public async Task G03_DisplayUnit_ConvertsFromNativeUnit_WithoutRounding()
    {
        await Submit(Gold("sjc", new ManualEntryItem("NHAN", "HCM", "buy", 14_800_000m))); // niêm yết theo chỉ
        var (cfg, latest) = await Read();
        var inst = cfg.Groups.Single(g => g.Kind == MarketKinds.Gold).Instruments.Single(i => i.Id == "gold:sjc:NHAN:HCM");
        Assert.Equal("luong", inst.Unit);
        Assert.Equal("chi", inst.NativeUnit);
        Assert.Equal(148_000_000m, latest.Quotes.Single(q => q.InstrumentId == inst.Id).Value); // 1 lượng = 10 chỉ

        await using var db = CreateDb();
        Assert.Equal(14_800_000m, (await db.Set<MarketQuote>().SingleAsync()).Value); // lưu đúng giá gốc theo đơn vị niêm yết
    }

    [Fact]
    public async Task G08_G10_ManyUpdatesPerDay_Snapshots_AndPreviousSameSeries()
    {
        await Submit(Gold("sjc", new ManualEntryItem("SJC_1L", "HCM", "sell", 152_000_000m)));
        _clock.Now = T0.AddHours(2);
        await Submit(Gold("sjc", new ManualEntryItem("SJC_1L", "HCM", "sell", 152_000_000m)) with { PublishedAt = _clock.Now }); // không đổi → không thêm
        _clock.Now = T0.AddHours(4);
        await Submit(Gold("sjc", new ManualEntryItem("SJC_1L", "HCM", "sell", 153_500_000m)) with { PublishedAt = _clock.Now });
        await using (var db = CreateDb()) Assert.Equal(2, await db.Set<MarketQuote>().CountAsync());

        var (_, latest) = await Read();
        var q = latest.Quotes.Single(x => x.InstrumentId == "gold:sjc:SJC_1L:HCM");
        Assert.Equal(153_500_000m, q.Value);
        Assert.Equal(152_000_000m, q.PreviousValue);
        Assert.Equal(T0, q.PreviousAt);
        Assert.Equal("fresh", q.Freshness);

        // Quá StaleAfterMinutes chưa nhập lại → dữ liệu cũ, vẫn giữ giá cuối
        _clock.Now = T0.AddDays(2);
        var (_, later) = await Read();
        Assert.Equal("stale", later.Quotes.Single(x => x.InstrumentId == "gold:sjc:SJC_1L:HCM").Freshness);
        Assert.Equal(153_500_000m, later.Quotes.Single(x => x.InstrumentId == "gold:sjc:SJC_1L:HCM").Value);
    }

    [Fact]
    public async Task Deviation_RequiresConfirmation_InvalidRowsRejected()
    {
        await Submit(Gold("sjc", new ManualEntryItem("SJC_1L", "HCM", "sell", 152_000_000m)));
        // Gõ thừa một số 0 → lệch 900% → không lưu, trả về để xác nhận
        var r = await Submit(Gold("sjc", new ManualEntryItem("SJC_1L", "HCM", "sell", 1_520_000_000m)));
        Assert.False(r.Saved);
        Assert.Single(r.Deviations);
        await using (var db = CreateDb()) Assert.Equal(1, await db.Set<MarketQuote>().CountAsync());
        Assert.True((await Submit(Gold("sjc", new ManualEntryItem("SJC_1L", "HCM", "sell", 160_000_000m)) with { ConfirmDeviation = true })).Saved);

        // FX11 / G-sai: giá 0, sản phẩm lạ, sai vùng, sai loại giá, ngừng niêm yết, nguồn không bật
        foreach (var bad in new[]
        {
            new ManualEntryItem("SJC_1L", "HCM", "sell", 0m),
            new ManualEntryItem("KHONG_CO", null, "sell", 1m),
            new ManualEntryItem("SJC_1L", "DN", "sell", 1m),
            new ManualEntryItem("SJC_1L", "HCM", "retail", 1m),
            new ManualEntryItem("CU", null, "sell", 1m),
        })
            await Assert.ThrowsAsync<AppException>(() => Submit(Gold("sjc", bad)));
        await Assert.ThrowsAsync<AppException>(() => Submit(Gold("pnj", new ManualEntryItem("X", null, "sell", 1m))));
        await Assert.ThrowsAsync<AppException>(() => Submit(new ManualEntryRequest(MarketKinds.Fx, "vcb", null, null, [new ManualEntryItem("USD", null, "sell", 1m)])));
    }

    [Fact]
    public async Task F01_F02_F04_F05_F06_F07_F08_FuelRegions_Units_UpcomingPrice()
    {
        ManualEntryRequest Fuel(DateTimeOffset? eff, params ManualEntryItem[] items) => new(MarketKinds.Fuel, "petrolimex", _clock.Now, eff, [.. items]);
        await Submit(Fuel(T0,
            new ManualEntryItem("RON95_III", "1", "retail", 20_500m), new ManualEntryItem("RON95_III", "2", "retail", 20_900m),
            new ManualEntryItem("E5_RON92", "1", "retail", 19_600m), new ManualEntryItem("FO", "1", "retail", 15_200m)));

        // Kỳ điều chỉnh mới công bố lúc 15:00 cho tương lai
        _clock.Now = T0.AddHours(5);
        var eff = T0.AddHours(12);
        await Submit(Fuel(eff, new ManualEntryItem("RON95_III", "1", "retail", 21_000m), new ManualEntryItem("RON95_III", "2", "retail", 21_400m)));

        var (cfg, latest) = await Read();
        var fuel = cfg.Groups.Single(g => g.Kind == MarketKinds.Fuel);
        Assert.Equal("kg", fuel.Instruments.Single(i => i.Code == "FO").Unit);          // mazut theo kg, không đổi sang lít
        Assert.NotEqual(fuel.Instruments.Single(i => i.Id == "fuel:petrolimex:E5_RON92:1").Id, fuel.Instruments.Single(i => i.Id == "fuel:petrolimex:RON95_III:1").Id);
        // Chưa tới giờ hiệu lực → giá hiện hành vẫn là giá cũ; giá mới nằm ở "sắp áp dụng"
        Assert.Equal(20_500m, latest.Quotes.Single(q => q.InstrumentId == "fuel:petrolimex:RON95_III:1").Value);
        Assert.Equal(20_900m, latest.Quotes.Single(q => q.InstrumentId == "fuel:petrolimex:RON95_III:2").Value);
        var up = latest.Upcoming!.Single(q => q.InstrumentId == "fuel:petrolimex:RON95_III:1");
        Assert.Equal(21_000m, up.Value);
        Assert.Equal(eff, up.EffectiveAt);

        // Tới giờ hiệu lực → giá mới, so với kỳ trước cùng vùng
        _clock.Now = eff.AddMinutes(1);
        var (_, after) = await Read();
        var v1 = after.Quotes.Single(q => q.InstrumentId == "fuel:petrolimex:RON95_III:1");
        Assert.Equal(21_000m, v1.Value);
        Assert.Equal(20_500m, v1.PreviousValue);
        Assert.Equal(20_900m, after.Quotes.Single(q => q.InstrumentId == "fuel:petrolimex:RON95_III:2").PreviousValue);
        Assert.Empty(after.Upcoming!);

        // Nhiều ngày không điều chỉnh → lịch sử không có điểm giả
        _clock.Now = eff.AddDays(9);
        await using var db = CreateDb();
        var h = (await Query(db).GetHistoryAsync("fuel:petrolimex:RON95_III:1", null, 30, default))!;
        Assert.Equal([20_500m, 21_000m], h.Points.Select(p => p.Value));
        Assert.Equal(eff, h.Points[1].At); // mốc theo giờ áp dụng
    }

    [Fact]
    public async Task H11_H12_H13_History_UsesBusinessTime_NoUpcoming_LastCorrectionWins()
    {
        // H11: giá nhập hồi tố (công bố 10 ngày trước, máy chủ ghi nhận hôm nay) → nằm đúng mốc công bố, ngoài khoảng 7 ngày thì chỉ là giá đầu kỳ
        await Submit(Gold("sjc", new ManualEntryItem("SJC_1L", "HCM", "sell", 150_000_000m)) with { PublishedAt = T0.AddDays(-10) });
        // H13: nhập sửa cùng mốc công bố → bản ghi nhận sau cùng có hiệu lực, không ra hai điểm cùng mốc
        _clock.Now = T0.AddMinutes(5);
        await Submit(Gold("sjc", new ManualEntryItem("SJC_1L", "HCM", "sell", 151_000_000m)) with { PublishedAt = T0.AddHours(-1) });
        _clock.Now = T0.AddMinutes(10);
        await Submit(Gold("sjc", new ManualEntryItem("SJC_1L", "HCM", "sell", 151_500_000m)) with { PublishedAt = T0.AddHours(-1) });
        // H12: giá xăng sắp áp dụng không vào lịch sử hiện hành
        await Submit(new ManualEntryRequest(MarketKinds.Fuel, "petrolimex", _clock.Now, T0.AddHours(12), [new ManualEntryItem("RON95_III", "1", "retail", 21_000m)]));

        await using var db = CreateDb();
        var h7 = (await Query(db).GetHistoryAsync("gold:sjc:SJC_1L:HCM", "sell", 7, default))!;
        Assert.Equal([(T0.AddDays(-10), 150_000_000m, true), (T0.AddHours(-1), 151_500_000m, false)], h7.Points.Select(p => (p.At, p.Value, p.Baseline)));
        Assert.All(h7.Points.Where(p => !p.Baseline), p => Assert.True(p.At >= h7.From)); // không điểm nào ngoài khoảng
        Assert.Equal((151_500_000m, 151_500_000m, 1), (h7.Min, h7.Max, h7.RealPoints));

        var h30 = (await Query(db).GetHistoryAsync("gold:sjc:SJC_1L:HCM", "sell", 30, default))!;
        Assert.Equal([150_000_000m, 151_500_000m], h30.Points.Select(p => p.Value));
        Assert.DoesNotContain(h30.Points, p => p.Baseline);
        Assert.Equal((150_000_000m, 151_500_000m), (h30.Min, h30.Max));

        var fuel = (await Query(db).GetHistoryAsync("fuel:petrolimex:RON95_III:1", null, 30, default))!;
        Assert.Empty(fuel.Points);
    }

    [Fact]
    public async Task F11_DiscontinuedProduct_KeepsHistory_MarkedInactive()
    {
        await Submit(new ManualEntryRequest(MarketKinds.Gold, "sjc", T0, null, [new ManualEntryItem("SJC_1L", "HCM", "sell", 152_000_000m)]));
        var o = Opts();
        o.Gold.Products[0].Active = false;
        Assert.True(_config.Apply(o));
        var (cfg, latest) = await Read();
        var inst = cfg.Groups.Single(g => g.Kind == MarketKinds.Gold).Instruments.Single(i => i.Id == "gold:sjc:SJC_1L:HCM");
        Assert.False(inst.Active);
        Assert.Equal(152_000_000m, latest.Quotes.Single(q => q.InstrumentId == inst.Id).Value);
        await Assert.ThrowsAsync<AppException>(() => Submit(new ManualEntryRequest(MarketKinds.Gold, "sjc", T0, null, [new ManualEntryItem("SJC_1L", "HCM", "sell", 153_000_000m)])));
    }

    [Fact]
    public async Task BE08_UnitChangedInConfig_DoesNotMergeHistory()
    {
        await Submit(Gold("sjc", new ManualEntryItem("SJC_1L", "HCM", "sell", 152_000_000m)));
        var o = Opts();
        o.Gold.Products[0].Unit = "chi";
        Assert.True(_config.Apply(o));
        var (cfg, _) = await Read();
        Assert.DoesNotContain(cfg.Groups.Single(g => g.Kind == MarketKinds.Gold).Instruments, i => i.Code == "SJC_1L");
        await Assert.ThrowsAsync<AppException>(() => Submit(Gold("sjc", new ManualEntryItem("SJC_1L", "HCM", "sell", 15_200_000m))));
    }

    [Fact]
    public async Task Capability_GoldValuation_FollowsServerConfig_AndFormListsCatalog()
    {
        var (cfg, _) = await Read();
        Assert.DoesNotContain("goldValuation", cfg.Capabilities!);
        Assert.True(_config.Apply(Opts(valuation: true)));
        (cfg, _) = await Read();
        Assert.Contains("goldValuation", cfg.Capabilities!);

        await Submit(Gold("sjc", new ManualEntryItem("SJC_1L", "HCM", "sell", 152_000_000m)));
        await using var db = CreateDb();
        var refresh = new MarketRefreshService(db, _providers, _config, _clock, NullLogger<MarketRefreshService>.Instance);
        var form = await new MarketManualEntryService(db, _providers, _config, refresh, _clock, NullLogger<MarketManualEntryService>.Instance).GetFormAsync(MarketKinds.Gold, default);
        Assert.Equal(["sjc", "doji"], form.Sources.Select(s => s.Key));
        Assert.Equal(5, form.Products.Count); // SJC_1L × 2 vùng + nhẫn SJC + nhẫn DOJI + sản phẩm ngừng niêm yết
        Assert.Equal(152_000_000m, form.Products.First(p => p.Code == "SJC_1L" && p.Region == "HCM").Last["sell"].Value);
    }
}
