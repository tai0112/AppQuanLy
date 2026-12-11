using System.Text.Json;
using LHT.Application.Common;
using LHT.Application.Features;
using LHT.Application.Features.Sync;
using LHT.Domain.Entities;
using LHT.Infrastructure.Persistence;
using Microsoft.EntityFrameworkCore;
using Xunit;

namespace LHT.Tests;

/// <summary>
/// Khoá ứng dụng SQL Server (sp_getapplock) phải đọc MÃ TRẢ VỀ: kết nối A giữ khoá → kết nối B hết giờ chờ
/// thì B KHÔNG được ghi (trước đây mã -1 bị bỏ qua, B vẫn ghi như đã có khoá). Chạy trên SQL Server thật, hai kết nối.
/// </summary>
public sealed class AppLockTests : IAsyncLifetime
{
    private readonly string _dbName = $"LHT_AppLock_{Guid.NewGuid():N}";

    private AppDbContext CreateDb(int lockTimeoutMs = 10_000)
        => new(new DbContextOptionsBuilder<AppDbContext>()
            .UseSqlServer(TestDb.ConnStr(_dbName))
            .AddInterceptors(new AuditInterceptor(TimeProvider.System))
            .Options) { AppLockTimeoutMs = lockTimeoutMs };

    private static SyncService Sync(AppDbContext db) => new(db, TimeProvider.System, new NoopRealtime(), new NoopFileStorage());
    private static JsonElement J(object o) => JsonSerializer.SerializeToElement(o, SyncService.Json);
    private static SyncPushRequest Req(params (string Entity, object Data)[] items) => new(items.Select(x => new SyncChange(x.Entity, J(x.Data))).ToList());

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

    private sealed record Fx(Guid User, Guid Account, Guid Jar, Guid Debt);

    /// <summary>Ví VND 50tr, hũ đã nạp 5tr, khoản cho vay 5tr.</summary>
    private async Task<Fx> SetupAsync(string tag)
    {
        await using var db = CreateDb();
        var me = Guid.CreateVersion7();
        db.Users.Add(new User { Id = me, Email = $"{tag}@lock.local", Username = $"lock_{tag}", PasswordHash = "x", DisplayName = tag });
        await db.SaveChangesAsync();
        var (acc, jar, debt) = (Guid.CreateVersion7(), Guid.CreateVersion7(), Guid.CreateVersion7());
        var r = await Sync(db).PushAsync(me, Req(
            ("currencies", new { id = Guid.CreateVersion7(), code = "VND", name = "VND", symbol = "₫", decimals = 0, isBase = true }),
            ("accounts", new { id = acc, name = "Ví", type = 1, currencyCode = "VND", openingBalance = 50_000_000m }),
            ("savingsJars", new { id = jar, name = "Quỹ", targetAmount = 0m, currencyCode = "VND" }),
            ("jarTransactions", new { id = Guid.CreateVersion7(), jarId = jar, accountId = acc, amount = 5_000_000m, occurredAt = DateTimeOffset.UtcNow }),
            ("debts", new { id = debt, kind = 1, person = "A", amount = 5_000_000m, currencyCode = "VND", accountId = acc, occurredAt = DateTimeOffset.UtcNow })
        ), CancellationToken.None);
        Assert.Empty(r.Rejected);
        return new(me, acc, jar, debt);
    }

    /// <summary>Kết nối A: mở transaction và giữ khoá [resource] cho tới khi dispose.</summary>
    private async Task<IAsyncDisposable> HoldLockAsync(string resource)
    {
        var db = CreateDb();
        var tx = await db.Database.BeginTransactionAsync();
        await db.AcquireAppLockAsync(resource);
        return new Holder(db, tx);
    }

    private sealed class Holder(AppDbContext db, Microsoft.EntityFrameworkCore.Storage.IDbContextTransaction tx) : IAsyncDisposable
    {
        public async ValueTask DisposeAsync()
        {
            await tx.RollbackAsync();
            await tx.DisposeAsync();
            await db.DisposeAsync();
        }
    }

    private async Task<(int Count, decimal Sum)> JarLedger(Guid jar)
    {
        await using var db = CreateDb();
        var q = db.Set<JarTransaction>().Where(x => x.JarId == jar);
        return (await q.CountAsync(), await q.SumAsync(x => (decimal?)x.Amount) ?? 0);
    }

    private async Task<decimal> Paid(Guid debt)
    {
        await using var db = CreateDb();
        return await db.Set<DebtPayment>().Where(p => p.DebtId == debt).SumAsync(p => (decimal?)p.Amount) ?? 0;
    }

    [Fact]
    public async Task Jar_lock_timeout_on_B_writes_nothing_then_retry_succeeds()
    {
        var f = await SetupAsync("jar");
        var withdraw = Guid.CreateVersion7();
        var item = ("jarTransactions", (object)new { id = withdraw, jarId = f.Jar, accountId = f.Account, amount = -1_000_000m, occurredAt = DateTimeOffset.UtcNow });

        await using (await HoldLockAsync($"jar:{f.User:N}"))
        {
            await using var b = CreateDb(lockTimeoutMs: 300);
            var ex = await Assert.ThrowsAsync<AppLockException>(() => Sync(b).PushAsync(f.User, Req(item), CancellationToken.None));
            Assert.Equal(-1, ex.LockResult);
            Assert.Equal(503, ex.StatusCode);
            Assert.Equal(ErrorCodes.Busy, ex.Code);
        }
        Assert.Equal((1, 5_000_000m), await JarLedger(f.Jar)); // B không ghi gì

        // A nhả khoá → app gửi lại đúng bản ghi (cùng Id) → được nhận một lần
        await using var retry = CreateDb(lockTimeoutMs: 300);
        var r = await Sync(retry).PushAsync(f.User, Req(item), CancellationToken.None);
        Assert.Equal(withdraw, Assert.Single(r.Accepted));
        Assert.Equal((2, 4_000_000m), await JarLedger(f.Jar));
    }

    [Fact]
    public async Task Debt_lock_timeout_on_B_writes_nothing()
    {
        var f = await SetupAsync("debt");
        await using (await HoldLockAsync($"debt:{f.User:N}"))
        {
            await using var b = CreateDb(lockTimeoutMs: 300);
            await Assert.ThrowsAsync<AppLockException>(() => Sync(b).PushAsync(f.User, Req(
                ("debtPayments", new { id = Guid.CreateVersion7(), debtId = f.Debt, amount = 1_000_000m, accountId = f.Account, occurredAt = DateTimeOffset.UtcNow })
            ), CancellationToken.None));
        }
        Assert.Equal(0m, await Paid(f.Debt));
    }

    [Fact]
    public async Task Two_concurrent_payments_over_remaining_debt_only_one_commits()
    {
        for (var round = 0; round < 3; round++)
        {
            var f = await SetupAsync($"pay{round}");
            async Task<SyncPushResponse> Pay()
            {
                await using var db = CreateDb();
                return await Sync(db).PushAsync(f.User, Req(
                    ("debtPayments", new { id = Guid.CreateVersion7(), debtId = f.Debt, amount = 3_000_000m, accountId = f.Account, occurredAt = DateTimeOffset.UtcNow })
                ), CancellationToken.None);
            }
            var results = await Task.WhenAll(Pay(), Pay());
            Assert.Equal(1, results.Sum(r => r.Accepted.Count));
            Assert.Equal("overpayment", results.SelectMany(r => r.Rejected).Single().Reason);
            Assert.Equal(3_000_000m, await Paid(f.Debt));
        }
    }

    [Fact]
    public async Task Two_concurrent_withdrawals_over_jar_balance_only_one_commits()
    {
        for (var round = 0; round < 3; round++)
        {
            var f = await SetupAsync($"wd{round}");
            async Task<SyncPushResponse> Withdraw()
            {
                await using var db = CreateDb();
                return await Sync(db).PushAsync(f.User, Req(
                    ("jarTransactions", new { id = Guid.CreateVersion7(), jarId = f.Jar, accountId = f.Account, amount = -3_000_000m, occurredAt = DateTimeOffset.UtcNow })
                ), CancellationToken.None);
            }
            var results = await Task.WhenAll(Withdraw(), Withdraw());
            Assert.Equal(1, results.Sum(r => r.Accepted.Count));
            Assert.Equal(2_000_000m, (await JarLedger(f.Jar)).Sum);
        }
    }

    [Fact]
    public async Task Lock_without_transaction_is_a_programming_error()
    {
        await using var db = CreateDb();
        await Assert.ThrowsAsync<InvalidOperationException>(() => db.AcquireAppLockAsync("x"));
    }

    [Fact]
    public async Task Lock_free_returns_normally()
    {
        await using var db = CreateDb(lockTimeoutMs: 300);
        await using var tx = await db.Database.BeginTransactionAsync();
        await db.AcquireAppLockAsync("free:resource");
        await db.AcquireAppLockAsync("free:resource"); // cùng transaction lấy lại khoá đang giữ → vẫn được (mã 0)
        await tx.RollbackAsync();
    }
}
