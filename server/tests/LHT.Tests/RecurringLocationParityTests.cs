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

/// <summary>
/// Map V2b — quy tắc địa điểm cố định của mẫu định kỳ đã THỐNG NHẤT giữa máy chủ (RecurringRuleWorker) và thiết bị
/// (runDueRecurringRules trong app/lib/data/logic.dart). Cả hai đọc cùng fixture Fixtures/recurring_location_parity.json
/// (app: app/test/recurring_location_parity_test.dart) và phải cho cùng kết quả. Giao dịch đã sinh trước đây không bị sửa.
/// </summary>
public sealed class RecurringLocationParityTests : IAsyncLifetime
{
    private readonly string _dbName = $"LHT_RecLoc_{Guid.NewGuid():N}";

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

    internal static JsonElement Fixture()
        => JsonDocument.Parse(File.ReadAllText(Path.Combine(AppContext.BaseDirectory, "Fixtures", "recurring_location_parity.json"))).RootElement;

    private static double? Num(JsonElement e, string key) => e.GetProperty(key).ValueKind == JsonValueKind.Null ? null : e.GetProperty(key).GetDouble();

    private RecurringRuleWorker Worker(ServiceProvider sp) => new(sp.GetRequiredService<IServiceScopeFactory>(), NullLogger<RecurringRuleWorker>.Instance);

    private ServiceProvider Services()
    {
        var s = new ServiceCollection();
        s.AddLogging();
        s.AddDbContext<AppDbContext>(o => o.UseSqlServer(TestDb.ConnStr(_dbName)).AddInterceptors(new AuditInterceptor(TimeProvider.System)));
        s.AddScoped<IAppDbContext>(p => p.GetRequiredService<AppDbContext>());
        return s.BuildServiceProvider();
    }

    [Fact]
    public void TemplateLocation_MatchesSharedFixture()
    {
        foreach (var c in Fixture().GetProperty("cases").EnumerateArray())
        {
            var (loc, lat, lng) = RecurringRuleWorker.TemplateLocation(c.GetProperty("template"));
            var exp = c.GetProperty("expect");
            var name = c.GetProperty("name").GetString();
            Assert.True(exp.GetProperty("location").ValueKind == JsonValueKind.Null ? loc is null : loc == exp.GetProperty("location").GetString(), name);
            Assert.True(Num(exp, "latitude") == lat, name);
            Assert.True(Num(exp, "longitude") == lng, name);
        }
    }

    [Fact]
    public async Task Server_GeneratesOccurrences_WithSharedRule_AndKeepsHistory()
    {
        var cases = Fixture().GetProperty("cases").EnumerateArray().ToList();
        Guid uid, acc, oldTx;
        var rules = new Dictionary<Guid, JsonElement>();
        await using (var db = new AppDbContext(Opts))
        {
            uid = Guid.CreateVersion7();
            db.Users.Add(new User { Id = uid, Email = $"loc{uid:N}@test.local", Username = $"loc{uid:N}"[..20], PasswordHash = "h", DisplayName = "loc" });
            acc = Guid.CreateVersion7();
            db.Set<Account>().Add(new Account { Id = acc, UserId = uid, Name = "Ví thử", CurrencyCode = "VND" });
            foreach (var c in cases)
            {
                var tpl = new Dictionary<string, object?> { ["type"] = 1, ["amount"] = 120000, ["currencyCode"] = "VND", ["accountId"] = acc };
                foreach (var p in c.GetProperty("template").EnumerateObject()) tpl[p.Name] = p.Value;
                var rule = new RecurringRule
                {
                    Id = Guid.CreateVersion7(),
                    UserId = uid,
                    Name = "Mẫu " + c.GetProperty("name").GetString(),
                    RRule = "FREQ=MONTHLY",
                    NextRunAt = DateTimeOffset.UtcNow.AddHours(-1),
                    TemplateJson = JsonSerializer.Serialize(tpl),
                };
                db.Set<RecurringRule>().Add(rule);
                rules[rule.Id] = c.GetProperty("expect");
            }
            // Kỳ cũ sinh trước V2b, không địa điểm → không được "suy đoán lại" khi mẫu có địa điểm.
            oldTx = Guid.CreateVersion7();
            db.Set<Transaction>().Add(new Transaction
            {
                Id = oldTx, UserId = uid, Type = Domain.Enums.TransactionType.Expense, Amount = 120000, CurrencyCode = "VND", AccountId = acc,
                OccurredAt = DateTimeOffset.UtcNow.AddMonths(-1), RecurringRuleId = rules.Keys.First(),
            });
            await db.SaveChangesAsync();
        }

        using var sp = Services();
        Assert.Equal(cases.Count, await Worker(sp).ProcessDueRulesAsync(CancellationToken.None));

        await using var check = new AppDbContext(Opts);
        foreach (var (ruleId, exp) in rules)
        {
            var tx = await check.Set<Transaction>().SingleAsync(t => t.RecurringRuleId == ruleId && t.Id != oldTx);
            Assert.Equal(exp.GetProperty("location").ValueKind == JsonValueKind.Null ? null : exp.GetProperty("location").GetString(), tx.Location);
            Assert.Equal(Num(exp, "latitude"), tx.Latitude);
            Assert.Equal(Num(exp, "longitude"), tx.Longitude);
        }
        var old = await check.Set<Transaction>().SingleAsync(t => t.Id == oldTx);
        Assert.Null(old.Location);
        Assert.Null(old.Latitude);
    }
}
