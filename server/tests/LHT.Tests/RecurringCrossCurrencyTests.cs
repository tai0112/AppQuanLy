using System.Text.Json;
using LHT.Api.Services;
using LHT.Application.Abstractions;
using LHT.Domain.Entities;
using LHT.Infrastructure.Persistence;
using Microsoft.EntityFrameworkCore;
using Microsoft.Extensions.DependencyInjection;
using Microsoft.Extensions.Logging.Abstractions;
using Xunit;

namespace LHT.Tests;

/// <summary>NV02 / NV06: chuyển định kỳ khác tiền tệ quy đổi theo tỷ giá ngày đến hạn, thiếu tỷ giá thì kỳ chờ; neo ngày tháng.</summary>
public sealed class RecurringCrossCurrencyTests : IAsyncLifetime
{
    private readonly string _dbName = $"LHT_RecFx_{Guid.NewGuid():N}";
    private static readonly TimeSpan Vn = TimeSpan.FromHours(7);

    private DbContextOptions<AppDbContext> Opts => new DbContextOptionsBuilder<AppDbContext>()
        .UseSqlServer(TestDb.ConnStr(_dbName))
        .AddInterceptors(new AuditInterceptor(TimeProvider.System))
        .Options;

    public async Task InitializeAsync()
    {
        await using var db = new AppDbContext(Opts);
        await db.Database.MigrateAsync();
    }

    public async Task DisposeAsync()
    {
        await using var db = new AppDbContext(Opts);
        await db.Database.EnsureDeletedAsync();
    }

    private RecurringRuleWorker Worker(out ServiceProvider sp)
    {
        var s = new ServiceCollection();
        s.AddLogging();
        s.AddDbContext<AppDbContext>(o => o.UseSqlServer(TestDb.ConnStr(_dbName)).AddInterceptors(new AuditInterceptor(TimeProvider.System)));
        s.AddScoped<IAppDbContext>(p => p.GetRequiredService<AppDbContext>());
        sp = s.BuildServiceProvider();
        return new RecurringRuleWorker(sp.GetRequiredService<IServiceScopeFactory>(), NullLogger<RecurringRuleWorker>.Instance);
    }

    private sealed record Seed(Guid User, Guid Usd, Guid Vnd, Guid Rule, DateTimeOffset Due1, DateTimeOffset Due2);

    /// <summary>Quy tắc 100 USD → ví VND, hằng tháng, kỳ 1 cách đây 40 ngày (kỳ 2 cũng đã đến hạn, kỳ 3 chưa).</summary>
    private async Task<Seed> SeedAsync(Guid? toOverride = null, string? currency = "USD")
    {
        await using var db = new AppDbContext(Opts);
        var uid = Guid.CreateVersion7();
        db.Users.Add(new User { Id = uid, Email = $"fx{uid:N}@test.local", Username = $"fx{uid:N}"[..20], PasswordHash = "h", DisplayName = "fx" });
        var usd = Guid.CreateVersion7();
        var vnd = Guid.CreateVersion7();
        db.Set<Account>().Add(new Account { Id = usd, UserId = uid, Name = "Ví USD", CurrencyCode = "USD" });
        db.Set<Account>().Add(new Account { Id = vnd, UserId = uid, Name = "Ví VND", CurrencyCode = "VND" });
        db.Set<Currency>().Add(new Currency { Id = Guid.CreateVersion7(), UserId = uid, Code = "VND", Name = "VND", Symbol = "₫", Decimals = 0 });
        var nowVn = DateTimeOffset.UtcNow.ToOffset(Vn);
        var due1 = new DateTimeOffset(nowVn.Year, nowVn.Month, nowVn.Day, 8, 0, 0, Vn).AddDays(-40);
        var due2 = RecurringRuleWorker.NextOccurrence($"FREQ=MONTHLY;BYMONTHDAY={due1.Day}", due1);
        var rule = new RecurringRule
        {
            Id = Guid.CreateVersion7(),
            UserId = uid,
            Name = "Gửi tiền nhà",
            RRule = $"FREQ=MONTHLY;BYMONTHDAY={due1.Day}",
            NextRunAt = due1,
            TemplateJson = JsonSerializer.Serialize(new { type = 3, amount = 100, currencyCode = currency, accountId = usd, toAccountId = toOverride ?? vnd }),
        };
        db.Set<RecurringRule>().Add(rule);
        await db.SaveChangesAsync();
        return new Seed(uid, usd, vnd, rule.Id, due1, due2);
    }

    private async Task AddRateAsync(Guid uid, string from, string to, decimal rate, DateTimeOffset day)
    {
        await using var db = new AppDbContext(Opts);
        db.Set<ExchangeRate>().Add(new ExchangeRate { Id = Guid.CreateVersion7(), UserId = uid, FromCode = from, ToCode = to, Rate = rate, EffectiveDate = DateOnly.FromDateTime(day.DateTime) });
        await db.SaveChangesAsync();
    }

    private async Task<List<Transaction>> TxsAsync(Guid rule)
    {
        await using var db = new AppDbContext(Opts);
        return await db.Set<Transaction>().Where(t => t.RecurringRuleId == rule).OrderBy(t => t.OccurredAt).ToListAsync();
    }

    [Fact]
    public async Task TwoPeriods_UseRateOfEachDueDate()
    {
        var s = await SeedAsync();
        await AddRateAsync(s.User, "USD", "VND", 25000m, s.Due1);
        await AddRateAsync(s.User, "USD", "VND", 25500m, s.Due2);
        var worker = Worker(out var sp);
        using var _ = sp;
        Assert.Equal(2, await worker.ProcessDueRulesAsync(CancellationToken.None));
        var txs = await TxsAsync(s.Rule);
        Assert.Equal(2, txs.Count);
        Assert.Equal(2_500_000m, txs[0].ToAmount);
        Assert.Equal(2_550_000m, txs[1].ToAmount);
        Assert.All(txs, t => Assert.Equal(100m, t.Amount));
        Assert.Equal(0, await worker.ProcessDueRulesAsync(CancellationToken.None)); // chạy lại không trùng
    }

    [Fact]
    public async Task InverseRate_IsUsed_AndFutureRateIsNot()
    {
        var s = await SeedAsync();
        // Chỉ có tỷ giá VND→USD (chiều ngược) cho kỳ 1; tỷ giá cho kỳ 2 nằm ở NGÀY MAI → kỳ 2 phải chờ, không dùng tỷ giá tương lai.
        await AddRateAsync(s.User, "VND", "USD", 1m / 25000m, s.Due1);
        await AddRateAsync(s.User, "USD", "VND", 99999m, DateTimeOffset.UtcNow.ToOffset(Vn).AddDays(1));
        var worker = Worker(out var sp);
        using var _ = sp;
        await worker.ProcessDueRulesAsync(CancellationToken.None);
        var txs = await TxsAsync(s.Rule);
        Assert.Equal(2, txs.Count);
        Assert.All(txs, t => Assert.Equal(2_500_000m, t.ToAmount));
    }

    [Fact]
    public async Task MissingRate_KeepsPeriodPending_ThenRunsOnceEach()
    {
        var s = await SeedAsync();
        // Một quy tắc khác (VND, khoản chi) của cùng người dùng không bị chặn.
        Guid other;
        await using (var db = new AppDbContext(Opts))
        {
            var r = new RecurringRule
            {
                Id = Guid.CreateVersion7(),
                UserId = s.User,
                Name = "Điện",
                RRule = "FREQ=MONTHLY",
                NextRunAt = DateTimeOffset.UtcNow.AddHours(-1),
                TemplateJson = JsonSerializer.Serialize(new { type = 1, amount = 1000, accountId = s.Vnd }),
            };
            db.Set<RecurringRule>().Add(r);
            await db.SaveChangesAsync();
            other = r.Id;
        }
        var worker = Worker(out var sp);
        using var _ = sp;
        Assert.Equal(1, await worker.ProcessDueRulesAsync(CancellationToken.None)); // chỉ quy tắc VND
        Assert.Empty(await TxsAsync(s.Rule));
        Assert.Single(await TxsAsync(other));
        await using (var db = new AppDbContext(Opts))
        {
            var r = await db.Set<RecurringRule>().SingleAsync(x => x.Id == s.Rule);
            Assert.Equal(s.Due1, r.NextRunAt); // kỳ 1 vẫn chờ, không bị bỏ qua
        }
        Assert.Equal(0, await worker.ProcessDueRulesAsync(CancellationToken.None)); // không vòng lặp, không ghi nửa vời

        await AddRateAsync(s.User, "USD", "VND", 25000m, s.Due1);
        Assert.Equal(2, await worker.ProcessDueRulesAsync(CancellationToken.None));
        Assert.Equal(0, await worker.ProcessDueRulesAsync(CancellationToken.None));
        var txs = await TxsAsync(s.Rule);
        Assert.Equal(2, txs.Count);
        Assert.Equal(2, txs.Select(t => t.Id).Distinct().Count());
    }

    [Fact]
    public async Task InvalidDestination_Waits()
    {
        var same = await SeedAsync(toOverride: null, currency: "VND"); // mẫu ghi VND nhưng tài khoản nguồn là USD
        var worker = Worker(out var sp);
        using var _ = sp;
        await AddRateAsync(same.User, "USD", "VND", 25000m, same.Due1);
        Assert.Equal(0, await worker.ProcessDueRulesAsync(CancellationToken.None));
        Assert.Empty(await TxsAsync(same.Rule));
    }

    [Theory]
    [InlineData("FREQ=MONTHLY;BYMONTHDAY=31", "2027-01-31", "2027-02-28", "2027-03-31", "2027-04-30")]
    [InlineData("FREQ=MONTHLY;BYMONTHDAY=31", "2027-12-31", "2028-01-31", "2028-02-29", "2028-03-31")]
    [InlineData("FREQ=MONTHLY;BYMONTHDAY=30", "2027-01-30", "2027-02-28", "2027-03-30", "2027-04-30")]
    [InlineData("FREQ=MONTHLY;BYMONTHDAY=29", "2028-01-29", "2028-02-29", "2028-03-29", "2028-04-29")]
    [InlineData("FREQ=MONTHLY;INTERVAL=2;BYMONTHDAY=31", "2027-12-31", "2028-02-29", "2028-04-30", "2028-06-30")]
    [InlineData("FREQ=MONTHLY", "2027-01-31", "2027-02-28", "2027-03-28", "2027-04-28")] // quy tắc cũ không có neo: giữ cách cũ
    public void MonthlyAnchor_DoesNotDrift(string rrule, string start, string n1, string n2, string n3)
    {
        var d = DateTimeOffset.Parse(start + "T08:00:00+07:00");
        var got = new List<string>();
        for (var i = 0; i < 3; i++)
        {
            d = RecurringRuleWorker.NextOccurrence(rrule, d);
            Assert.Equal(8, d.Hour);
            Assert.Equal(Vn, d.Offset);
            got.Add(d.ToString("yyyy-MM-dd"));
        }
        Assert.Equal([n1, n2, n3], got);
    }
}
