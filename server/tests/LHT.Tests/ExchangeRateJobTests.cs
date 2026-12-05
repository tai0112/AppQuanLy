using LHT.Api.Services;
using LHT.Application.Features.ExchangeRates;
using LHT.Domain.Entities;
using LHT.Infrastructure.Persistence;
using Microsoft.EntityFrameworkCore;
using Xunit;

namespace LHT.Tests;

internal sealed class FakeRates(Dictionary<string, decimal> vnd) : IMarketRateSource
{
    public Dictionary<string, decimal> Vnd { get; } = vnd;
    public int Calls { get; private set; }
    public DateTimeOffset? AsOf { get; set; }

    public Task<IReadOnlyDictionary<string, VndQuote>> GetVndQuotesAsync(IReadOnlyCollection<string> codes, CancellationToken ct)
    {
        Calls++;
        IReadOnlyDictionary<string, VndQuote> r = codes.Where(Vnd.ContainsKey).ToDictionary(c => c, c => new VndQuote(Vnd[c], "Fake", AsOf));
        return Task.FromResult(r);
    }
}

internal sealed class FakeClock(DateTimeOffset now) : TimeProvider
{
    public DateTimeOffset Now { get; set; } = now;
    public override DateTimeOffset GetUtcNow() => Now;
}

/// <summary>Job tỷ giá tự động: ghi đúng cặp, chạy lại không sinh trùng, tôn trọng tỷ giá nhập tay và tiền tệ tắt tự động.</summary>
public sealed class ExchangeRateJobTests : IAsyncLifetime
{
    private readonly string _dbName = $"LHT_RateTest_{Guid.NewGuid():N}";

    private AppDbContext CreateDb(TimeProvider? clock = null) => new(new DbContextOptionsBuilder<AppDbContext>()
        .UseSqlServer(TestDb.ConnStr(_dbName))
        .AddInterceptors(new AuditInterceptor(clock ?? TimeProvider.System))
        .Options);

    public async Task InitializeAsync()
    {
        await using var db = CreateDb();
        await db.Database.MigrateAsync();
    }

    public async Task DisposeAsync()
    {
        await using var db = CreateDb();
        await db.Database.EnsureDeletedAsync();
    }

    private static async Task<Guid> SeedUserAsync(AppDbContext db, string tag, string baseCode, params (string Code, bool Auto)[] currencies)
    {
        var uid = Guid.CreateVersion7();
        db.Users.Add(new User { Id = uid, Email = $"{tag}@test.local", Username = tag, PasswordHash = "hash", DisplayName = tag });
        db.Set<AppSettings>().Add(new AppSettings { Id = Guid.CreateVersion7(), UserId = uid, BaseCurrencyCode = baseCode });
        foreach (var (code, auto) in currencies)
            db.Set<Currency>().Add(new Currency { Id = Guid.CreateVersion7(), UserId = uid, Code = code, Name = code, Symbol = code, IsBase = code == baseCode, AutoRate = auto });
        await db.SaveChangesAsync();
        return uid;
    }

    // 10:00 sáng 05/12/2026 giờ Việt Nam
    private static readonly DateTimeOffset Morning = new(2026, 12, 5, 3, 0, 0, TimeSpan.Zero);
    private static readonly DateOnly Day = new(2026, 12, 5);

    [Fact]
    public async Task WritesTodayRates_PerUserBase_AndRerunUpdatesInsteadOfDuplicating()
    {
        var clock = new FakeClock(Morning);
        var src = new FakeRates(new() { ["USD"] = 25_000m, ["EUR"] = 27_500m, ["JPY"] = 170m });
        Guid vndUser, usdUser, offUser;
        await using (var db = CreateDb(clock))
        {
            vndUser = await SeedUserAsync(db, "vnd", "VND", ("VND", true), ("USD", true), ("JPY", true));
            usdUser = await SeedUserAsync(db, "usd", "USD", ("USD", true), ("EUR", true), ("VND", true));
            offUser = await SeedUserAsync(db, "off", "VND", ("VND", true), ("USD", false));
        }

        await using (var db = CreateDb(clock))
        {
            var r = await new AutoExchangeRateService(db, src, clock, new NoopRealtime()).RunAsync(default);
            Assert.Equal(4, r.Created); // USD,JPY→VND ; EUR,VND→USD ; người tắt tự động: 0
            Assert.Empty(r.MissingCodes);
        }

        await using (var db = CreateDb(clock))
        {
            var rows = await db.Set<ExchangeRate>().AsNoTracking().ToListAsync();
            decimal Rate(Guid u, string f, string t) => rows.Single(x => x.UserId == u && x.FromCode == f && x.ToCode == t).Rate;
            Assert.Equal(25_000m, Rate(vndUser, "USD", "VND"));
            Assert.Equal(170m, Rate(vndUser, "JPY", "VND"));
            Assert.Equal(1.1m, Rate(usdUser, "EUR", "USD"));               // 27.500 / 25.000
            Assert.Equal(0.00004m, Rate(usdUser, "VND", "USD"));           // 1 / 25.000
            Assert.DoesNotContain(rows, x => x.UserId == offUser);
            Assert.All(rows, x => { Assert.Equal(AutoExchangeRateService.SourceAuto, x.Source); Assert.Equal(Day, x.EffectiveDate); });
        }

        // Chạy lại cùng ngày, USD tăng → cập nhật đúng bản ghi, không sinh thêm
        src.Vnd["USD"] = 25_100m;
        clock.Now = Morning.AddHours(3);
        await using (var db = CreateDb(clock))
        {
            var r = await new AutoExchangeRateService(db, src, clock, new NoopRealtime()).RunAsync(default);
            Assert.Equal(0, r.Created);
            Assert.Equal(3, r.Updated); // USD→VND, EUR→USD, VND→USD đổi; JPY→VND giữ nguyên
        }
        await using (var db = CreateDb(clock))
        {
            Assert.Equal(4, await db.Set<ExchangeRate>().CountAsync());
            Assert.Equal(25_100m, (await db.Set<ExchangeRate>().SingleAsync(x => x.UserId == vndUser && x.FromCode == "USD")).Rate);
        }

        // Sang ngày mới (00:30 giờ VN 06/12) → thêm bản ghi ngày mới, ngày cũ giữ nguyên làm lịch sử
        clock.Now = new DateTimeOffset(2026, 12, 5, 17, 30, 0, TimeSpan.Zero);
        await using (var db = CreateDb(clock))
        {
            var r = await new AutoExchangeRateService(db, src, clock, new NoopRealtime()).RunAsync(default);
            Assert.Equal(4, r.Created);
        }
        await using (var db = CreateDb(clock))
        {
            var usd = await db.Set<ExchangeRate>().Where(x => x.UserId == vndUser && x.FromCode == "USD").OrderBy(x => x.EffectiveDate).ToListAsync();
            Assert.Equal([Day, Day.AddDays(1)], usd.Select(x => x.EffectiveDate));
        }
    }

    [Fact]
    public async Task KeepsManualRate_RespectsDeletedAutoRow_ReportsMissingCodes()
    {
        var clock = new FakeClock(Morning);
        var src = new FakeRates(new() { ["USD"] = 25_000m, ["EUR"] = 27_000m });
        Guid uid;
        await using (var db = CreateDb(clock))
        {
            uid = await SeedUserAsync(db, "manual", "VND", ("VND", true), ("USD", true), ("EUR", true), ("XYZ", true));
            // Người dùng đã tự nhập USD hôm nay
            db.Set<ExchangeRate>().Add(new ExchangeRate { Id = Guid.CreateVersion7(), UserId = uid, FromCode = "USD", ToCode = "VND", Rate = 26_000m, EffectiveDate = Day });
            await db.SaveChangesAsync();
        }

        await using (var db = CreateDb(clock))
        {
            var r = await new AutoExchangeRateService(db, src, clock, new NoopRealtime()).RunAsync(default);
            Assert.Equal(1, r.Created);        // chỉ EUR
            Assert.Equal(1, r.SkippedManual);  // USD giữ 26.000 của người dùng
            Assert.Equal(["XYZ"], r.MissingCodes);
        }

        await using (var db = CreateDb(clock))
        {
            Assert.Equal(26_000m, (await db.Set<ExchangeRate>().SingleAsync(x => x.FromCode == "USD")).Rate);
            // Người dùng xoá bản EUR tự động của hôm nay
            var eur = await db.Set<ExchangeRate>().SingleAsync(x => x.FromCode == "EUR");
            eur.DeletedAt = clock.Now;
            await db.SaveChangesAsync();
        }

        await using (var db = CreateDb(clock))
        {
            var r = await new AutoExchangeRateService(db, src, clock, new NoopRealtime()).RunAsync(default);
            Assert.Equal(0, r.Created); // không tạo lại EUR trong ngày đã bị xoá
        }
    }

    [Fact]
    public async Task DeletedUser_IsSkipped()
    {
        var clock = new FakeClock(Morning);
        var src = new FakeRates(new() { ["USD"] = 25_000m });
        await using (var db = CreateDb(clock))
        {
            var uid = await SeedUserAsync(db, "gone", "VND", ("VND", true), ("USD", true));
            var u = await db.Users.SingleAsync(x => x.Id == uid);
            u.DeletedAt = clock.Now;
            await db.SaveChangesAsync();
        }
        await using (var db = CreateDb(clock))
        {
            var r = await new AutoExchangeRateService(db, src, clock, new NoopRealtime()).RunAsync(default);
            Assert.Equal(0, r.Created);
        }
    }

    [Fact]
    public void Parsers_ReadVietcombankXml_AndErApiJson()
    {
        const string xml = """
            <!--For reference only.-->
            <ExrateList>
              <DateTime>12/5/2026 8:50:23 AM</DateTime>
              <Exrate CurrencyCode="USD" CurrencyName="US DOLLAR" Buy="25,950.00" Transfer="25,980.00" Sell="26,340.00" />
              <Exrate CurrencyCode="DKK" CurrencyName="DANISH KRONE" Buy="-" Transfer="3,702.05" Sell="3,842.60" />
              <Exrate CurrencyCode="KWD" CurrencyName="KUWAITI DINAR" Buy="-" Transfer="-" Sell="88,000.00" />
              <Exrate CurrencyCode="ZZZ" CurrencyName="BROKEN" Buy="-" Transfer="-" Sell="-" />
            </ExrateList>
            """;
        var vcb = FxFeedClient.ParseVcb(xml).ToDictionary(r => r.Code);
        Assert.Equal(25_980m, vcb["USD"].BuyTransfer);   // giữ đủ 3 loại giá
        Assert.Equal(25_950m, vcb["USD"].BuyCash);
        Assert.Equal(26_340m, vcb["USD"].Sell);
        Assert.Null(vcb["DKK"].BuyCash);                  // "-" → thiếu, không tự điền từ cột khác
        Assert.Equal(3_702.05m, vcb["DKK"].BuyTransfer);
        Assert.Equal(88_000m, vcb["KWD"].Sell);           // chỉ có giá bán
        Assert.False(vcb.ContainsKey("ZZZ"));

        // Gốc USD: 1 X = rates[VND] / rates[X] VND
        const string json = """{"result":"success","time_last_update_unix":1796428951,"base_code":"USD","rates":{"USD":1,"VND":25000,"THB":32.5,"BAD":0}}""";
        var er = FxFeedClient.ParseErApi(json, DateTimeOffset.UnixEpoch);
        Assert.Equal(25_000m, er.VndPerUnit["USD"]);
        Assert.Equal(Math.Round(25_000m / 32.5m, 10), er.VndPerUnit["THB"]);
        Assert.False(er.VndPerUnit.ContainsKey("BAD"));
        Assert.False(er.VndPerUnit.ContainsKey("VND"));
        Assert.Equal(DateTimeOffset.FromUnixTimeSeconds(1796428951), er.PublishedAt);
        Assert.Throws<LHT.Application.Features.MarketPrices.MarketSourceException>(() => FxFeedClient.ParseErApi("""{"result":"error","rates":{}}""", DateTimeOffset.UnixEpoch));
    }
}
