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
/// Map V2a — GHI NHẬN sai khác (không sửa hành vi): máy chủ (RecurringRuleWorker) CHÉP location / latitude / longitude của mẫu
/// vào giao dịch sinh ra, còn thiết bị (runDueRecurringRules trong app/lib/data/logic.dart) KHÔNG chép
/// (xem app/test/recurring_location_parity_test.dart). Thống nhất quy tắc ở V2b.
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

    [Fact]
    public async Task Server_CopiesTemplateLocation_IntoGeneratedTransaction()
    {
        Guid uid, acc, ruleId;
        await using (var db = new AppDbContext(Opts))
        {
            uid = Guid.CreateVersion7();
            db.Users.Add(new User { Id = uid, Email = $"loc{uid:N}@test.local", Username = $"loc{uid:N}"[..20], PasswordHash = "h", DisplayName = "loc" });
            acc = Guid.CreateVersion7();
            db.Set<Account>().Add(new Account { Id = acc, UserId = uid, Name = "Ví thử", CurrencyCode = "VND" });
            var rule = new RecurringRule
            {
                Id = Guid.CreateVersion7(),
                UserId = uid,
                Name = "Gửi xe thử",
                RRule = "FREQ=MONTHLY",
                NextRunAt = DateTimeOffset.UtcNow.AddHours(-1),
                TemplateJson = JsonSerializer.Serialize(new { type = 1, amount = 120000, currencyCode = "VND", accountId = acc, location = "Bãi xe thử", latitude = 21.0285, longitude = 105.8542 }),
            };
            db.Set<RecurringRule>().Add(rule);
            await db.SaveChangesAsync();
            ruleId = rule.Id;
        }

        var s = new ServiceCollection();
        s.AddLogging();
        s.AddDbContext<AppDbContext>(o => o.UseSqlServer(TestDb.ConnStr(_dbName)).AddInterceptors(new AuditInterceptor(TimeProvider.System)));
        s.AddScoped<IAppDbContext>(p => p.GetRequiredService<AppDbContext>());
        using var sp = s.BuildServiceProvider();
        var worker = new RecurringRuleWorker(sp.GetRequiredService<IServiceScopeFactory>(), NullLogger<RecurringRuleWorker>.Instance);
        Assert.Equal(1, await worker.ProcessDueRulesAsync(CancellationToken.None));

        await using var check = new AppDbContext(Opts);
        var tx = await check.Set<Transaction>().SingleAsync(t => t.RecurringRuleId == ruleId);
        Assert.Equal("Bãi xe thử", tx.Location);
        Assert.Equal(21.0285, tx.Latitude);
        Assert.Equal(105.8542, tx.Longitude);
    }
}
