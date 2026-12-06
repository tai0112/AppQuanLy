using System.Text.Json;
using LHT.Application.Features;
using LHT.Application.Features.Sync;
using LHT.Domain.Entities;
using LHT.Domain.Enums;
using LHT.Infrastructure.Persistence;
using Microsoft.EntityFrameworkCore;
using Xunit;

namespace LHT.Tests;

/// <summary>
/// V5 — bất biến số dư hũ trên máy chủ (ER02/ER03): rút quá / rút đúng toàn bộ (J01, J02), hai request đồng thời khác Id (J07),
/// gửi lại cùng Id (J09), chi kèm rút phần dư vượt số dư (J11), nhóm nghiệp vụ lỗi một phần (J12), xoá / sửa lần nạp làm âm (J13, J14),
/// mã từ chối + số dư authoritative (J23), độ chính xác tiền tệ (J04), tài khoản khác tiền tệ / lưu trữ (J19), hũ âm lịch sử (J16, J17).
/// </summary>
public sealed class V5Jar_LedgerInvariantTests : IAsyncLifetime
{
    private readonly string _dbName = $"LHT_V5Jar_{Guid.NewGuid():N}";

    private AppDbContext CreateDb()
        => new(new DbContextOptionsBuilder<AppDbContext>()
            .UseSqlServer(TestDb.ConnStr(_dbName))
            .AddInterceptors(new AuditInterceptor(TimeProvider.System))
            .Options);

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

    private sealed record Fx(Guid User, Guid Account, Guid Jar, Guid Deposit);

    /// <summary>Người dùng: VND (0 số lẻ), USD (2 số lẻ), ví VND 50tr, hũ VND đã nạp [deposit].</summary>
    private async Task<Fx> SetupAsync(string tag, decimal deposit = 5_000_000m)
    {
        await using var db = CreateDb();
        var me = Guid.CreateVersion7();
        db.Users.Add(new User { Id = me, Email = $"{tag}@v5jar.local", Username = $"v5jar_{tag}", PasswordHash = "x", DisplayName = tag });
        await db.SaveChangesAsync();
        var acc = Guid.CreateVersion7();
        var jar = Guid.CreateVersion7();
        var dep = Guid.CreateVersion7();
        var r = await Sync(db).PushAsync(me, Req(
            ("currencies", new { id = Guid.CreateVersion7(), code = "VND", name = "VND", symbol = "₫", decimals = 0, isBase = true }),
            ("currencies", new { id = Guid.CreateVersion7(), code = "USD", name = "USD", symbol = "$", decimals = 2 }),
            ("accounts", new { id = acc, name = "Ví", type = 1, currencyCode = "VND", openingBalance = 50_000_000m }),
            ("savingsJars", new { id = jar, name = "Quỹ", targetAmount = 0m, currencyCode = "VND" }),
            ("jarTransactions", new { id = dep, jarId = jar, accountId = acc, amount = deposit, occurredAt = DateTimeOffset.UtcNow })
        ), CancellationToken.None);
        Assert.Empty(r.Rejected);
        return new(me, acc, jar, dep);
    }

    private static object Move(Fx f, Guid id, decimal amount, Guid? account = null, DateTimeOffset? deletedAt = null)
        => new { id, jarId = f.Jar, accountId = account ?? f.Account, amount, occurredAt = DateTimeOffset.UtcNow, deletedAt };

    private async Task<SyncPushResponse> PushAsync(Fx f, params (string, object)[] items)
    {
        await using var db = CreateDb();
        return await Sync(db).PushAsync(f.User, Req(items), CancellationToken.None);
    }

    private async Task<decimal> JarBalance(Guid jar)
    {
        await using var db = CreateDb();
        return await db.Set<JarTransaction>().Where(x => x.JarId == jar).SumAsync(x => (decimal?)x.Amount) ?? 0;
    }

    private async Task<int> LedgerCount(Guid jar)
    {
        await using var db = CreateDb();
        return await db.Set<JarTransaction>().CountAsync(x => x.JarId == jar);
    }

    private async Task<decimal> AccountBalance(Guid acc)
    {
        await using var db = CreateDb();
        var opening = (await db.Set<Account>().AsNoTracking().SingleAsync(a => a.Id == acc)).OpeningBalance;
        var tx = await db.Set<Transaction>().Where(t => t.AccountId == acc).ToListAsync();
        var jt = await db.Set<JarTransaction>().Where(t => t.AccountId == acc).SumAsync(t => (decimal?)t.Amount) ?? 0;
        return opening + tx.Sum(t => t.Type == TransactionType.Income ? t.Amount : -t.Amount) - jt;
    }

    private async Task<decimal> IncomeExpense(Guid me)
    {
        await using var db = CreateDb();
        return await db.Set<Transaction>().Where(t => t.UserId == me && t.Type != TransactionType.Transfer).SumAsync(t => (decimal?)t.Amount) ?? 0;
    }

    [Fact]
    public async Task J01_WithdrawOneUnitOverBalance_Rejected_LedgerUnchanged()
    {
        var f = await SetupAsync("j01");
        var r = await PushAsync(f, ("jarTransactions", Move(f, Guid.CreateVersion7(), -5_000_001m)));
        Assert.Empty(r.Accepted);
        Assert.Equal("jar_insufficient", r.Rejected.Single().Reason);
        Assert.Equal(5_000_000m, await JarBalance(f.Jar));
        Assert.Equal(1, await LedgerCount(f.Jar));
        Assert.Equal(45_000_000m, await AccountBalance(f.Account));
    }

    [Fact]
    public async Task J02_J09_WithdrawExactBalance_ZeroOnce_RetrySameIdNoDuplicate()
    {
        var f = await SetupAsync("j02");
        var id = Guid.CreateVersion7();
        var move = Move(f, id, -5_000_000m);
        var r = await PushAsync(f, ("jarTransactions", move));
        Assert.Empty(r.Rejected);
        Assert.Equal(0m, await JarBalance(f.Jar));
        Assert.Equal(50_000_000m, await AccountBalance(f.Account)); // tài khoản tăng đúng một lần
        Assert.Equal(0m, await IncomeExpense(f.User)); // J24: nạp / rút là chuyển nội bộ, không thu chi

        // J09: gửi lại đúng bản ghi (mạng rớt sau khi server đã lưu) → không trùng, không bị coi là rút lần hai
        for (var i = 0; i < 3; i++)
        {
            r = await PushAsync(f, ("jarTransactions", move));
            Assert.Empty(r.Rejected);
            Assert.Equal(id, r.Accepted.Single());
        }
        Assert.Equal(2, await LedgerCount(f.Jar));
        Assert.Equal(0m, await JarBalance(f.Jar));
        Assert.Equal(50_000_000m, await AccountBalance(f.Account));
    }

    [Fact]
    public async Task J07_TwoConcurrentWithdrawalsDifferentIds_EachValidAloneButNotTogether_OnlyOneAccepted()
    {
        // Lặp vài vòng để bắt write skew (hai request cùng đọc 5tr rồi cùng ghi).
        for (var round = 0; round < 4; round++)
        {
            var f = await SetupAsync($"j07r{round}");
            var results = await Task.WhenAll(
                PushAsync(f, ("jarTransactions", Move(f, Guid.CreateVersion7(), -3_000_000m))),
                PushAsync(f, ("jarTransactions", Move(f, Guid.CreateVersion7(), -3_000_000m))));
            Assert.Equal(1, results.Count(x => x.Rejected.Count == 0 && x.Accepted.Count == 1));
            Assert.Equal(1, results.Count(x => x.Rejected.SingleOrDefault()?.Reason == "jar_insufficient"));
            Assert.Equal(2_000_000m, await JarBalance(f.Jar));
            Assert.Equal(48_000_000m, await AccountBalance(f.Account)); // 50 − 5 (nạp) + 3 (một lần rút)
        }
    }

    [Fact]
    public async Task J07b_ConcurrentWithdrawAndDepositDelete_NeverNegative()
    {
        // Thiết bị 1 rút 4tr, thiết bị 2 xoá lần nạp 5tr cùng lúc: tách riêng đều hợp lệ, cùng nhau làm hũ âm.
        var f = await SetupAsync("j07b");
        var results = await Task.WhenAll(
            PushAsync(f, ("jarTransactions", Move(f, Guid.CreateVersion7(), -4_000_000m))),
            PushAsync(f, ("jarTransactions", Move(f, f.Deposit, 5_000_000m, deletedAt: DateTimeOffset.UtcNow))));
        Assert.Equal(1, results.Count(x => x.Rejected.Count == 0));
        Assert.True(await JarBalance(f.Jar) >= 0);
    }

    [Fact]
    public async Task J11_SpendPlusRemainderOverBalance_RejectedAtomically()
    {
        var f = await SetupAsync("j11");
        var op = Guid.CreateVersion7();
        var now = DateTimeOffset.UtcNow;
        var r = await PushAsync(f,
            ("transactions", new { id = Guid.CreateVersion7(), type = 1, amount = 4_000_000m, currencyCode = "VND", accountId = f.Account, occurredAt = now, jarId = f.Jar, operationId = op }),
            ("jarTransactions", new { id = Guid.CreateVersion7(), jarId = f.Jar, accountId = f.Account, amount = -4_000_000m, occurredAt = now, operationId = op }),
            ("jarTransactions", new { id = Guid.CreateVersion7(), jarId = f.Jar, accountId = f.Account, amount = -1_000_001m, occurredAt = now, operationId = op }));
        Assert.Empty(r.Accepted);
        Assert.Equal(3, r.Rejected.Count);
        Assert.Contains(r.Rejected, x => x.Reason == "jar_insufficient");
        Assert.Equal(5_000_000m, await JarBalance(f.Jar));
        Assert.Equal(0m, await IncomeExpense(f.User));
        await using var db = CreateDb();
        Assert.Equal(0, await db.Set<Transaction>().CountAsync(t => t.OperationId == op));
    }

    [Fact]
    public async Task J12_OneRecordOfSpendGroupInvalid_WholeGroupRolledBack()
    {
        var f = await SetupAsync("j12");
        var op = Guid.CreateVersion7();
        var now = DateTimeOffset.UtcNow;
        var r = await PushAsync(f,
            ("savingsJars", new { id = f.Jar, name = "", targetAmount = 0m, currencyCode = "VND", completedAt = now, completionOperationId = op, operationId = op }),
            ("transactions", new { id = Guid.CreateVersion7(), type = 1, amount = 2_000_000m, currencyCode = "VND", accountId = f.Account, occurredAt = now, jarId = f.Jar, operationId = op }),
            ("jarTransactions", new { id = Guid.CreateVersion7(), jarId = f.Jar, accountId = f.Account, amount = -2_000_000m, occurredAt = now, operationId = op }));
        Assert.Empty(r.Accepted);
        Assert.Equal(3, r.Rejected.Count);
        Assert.Equal(5_000_000m, await JarBalance(f.Jar));
        Assert.Equal(0m, await IncomeExpense(f.User));
        await using var db = CreateDb();
        Assert.Null((await db.Set<SavingsJar>().AsNoTracking().SingleAsync(x => x.Id == f.Jar)).CompletedAt);
    }

    [Fact]
    public async Task J13_J14_DeleteOrShrinkDepositMakingJarNegative_Rejected()
    {
        var f = await SetupAsync("j13");
        Assert.Empty((await PushAsync(f, ("jarTransactions", Move(f, Guid.CreateVersion7(), -3_000_000m)))).Rejected);

        var r = await PushAsync(f, ("jarTransactions", Move(f, f.Deposit, 5_000_000m, deletedAt: DateTimeOffset.UtcNow)));
        Assert.Equal("jar_insufficient", r.Rejected.Single().Reason); // J13
        r = await PushAsync(f, ("jarTransactions", Move(f, f.Deposit, 2_999_999m)));
        Assert.Equal("jar_insufficient", r.Rejected.Single().Reason); // J14
        Assert.Equal(2_000_000m, await JarBalance(f.Jar));

        r = await PushAsync(f, ("jarTransactions", Move(f, f.Deposit, 3_000_000m))); // sửa còn đúng bằng số đã rút → về 0: hợp lệ
        Assert.Empty(r.Rejected);
        Assert.Equal(0m, await JarBalance(f.Jar));
    }

    [Fact]
    public async Task J23_RejectedWithdrawal_ReturnsCode_PullIsAuthoritative()
    {
        var f = await SetupAsync("j23");
        var other = Guid.CreateVersion7();
        Assert.Empty((await PushAsync(f, ("jarTransactions", Move(f, other, -4_000_000m)))).Rejected); // thiết bị B
        var mine = Guid.CreateVersion7();
        var r = await PushAsync(f, ("jarTransactions", Move(f, mine, -2_000_000m))); // thiết bị A offline, số dư cục bộ còn 5tr
        Assert.Equal(new SyncRejected("jarTransactions", mine, "jar_insufficient"), r.Rejected.Single());

        await using var db = CreateDb();
        var pull = await Sync(db).PullAsync(f.User, null, CancellationToken.None);
        var ledger = pull.Changes["jarTransactions"].Select(x => (Id: x.GetProperty("id").GetGuid(), Amount: x.GetProperty("amount").GetDecimal())).ToList();
        Assert.DoesNotContain(ledger, x => x.Id == mine);
        Assert.Equal(1_000_000m, ledger.Sum(x => x.Amount));
    }

    [Fact]
    public async Task J04_PrecisionFollowsJarCurrency_NoArbitraryEpsilon()
    {
        var f = await SetupAsync("j04");
        var r = await PushAsync(f, ("jarTransactions", Move(f, Guid.CreateVersion7(), 1000.5m)));
        Assert.Equal("invalid", r.Rejected.Single().Reason); // VND không có số lẻ

        // Hũ USD: 0,01 được; 0,001 bị chặn; rút đúng toàn bộ được, thừa 0,01 bị chặn
        var usdAcc = Guid.CreateVersion7();
        var usdJar = Guid.CreateVersion7();
        r = await PushAsync(f,
            ("accounts", new { id = usdAcc, name = "USD", type = 1, currencyCode = "USD", openingBalance = 100m }),
            ("savingsJars", new { id = usdJar, name = "USD", targetAmount = 0m, currencyCode = "USD" }),
            ("jarTransactions", new { id = Guid.CreateVersion7(), jarId = usdJar, accountId = usdAcc, amount = 10.01m, occurredAt = DateTimeOffset.UtcNow }));
        Assert.Empty(r.Rejected);
        r = await PushAsync(f, ("jarTransactions", new { id = Guid.CreateVersion7(), jarId = usdJar, accountId = usdAcc, amount = 0.001m, occurredAt = DateTimeOffset.UtcNow }));
        Assert.Equal("invalid", r.Rejected.Single().Reason);
        r = await PushAsync(f, ("jarTransactions", new { id = Guid.CreateVersion7(), jarId = usdJar, accountId = usdAcc, amount = -10.02m, occurredAt = DateTimeOffset.UtcNow }));
        Assert.Equal("jar_insufficient", r.Rejected.Single().Reason);
        r = await PushAsync(f, ("jarTransactions", new { id = Guid.CreateVersion7(), jarId = usdJar, accountId = usdAcc, amount = -10.01m, occurredAt = DateTimeOffset.UtcNow }));
        Assert.Empty(r.Rejected);
        Assert.Equal(0m, await JarBalance(usdJar));
    }

    [Fact]
    public async Task J19_AccountOtherCurrencyOrArchived_Rejected()
    {
        var f = await SetupAsync("j19");
        var usdAcc = Guid.CreateVersion7();
        var oldAcc = Guid.CreateVersion7();
        Assert.Empty((await PushAsync(f,
            ("accounts", new { id = usdAcc, name = "USD", type = 1, currencyCode = "USD", openingBalance = 100m }),
            ("accounts", new { id = oldAcc, name = "Cũ", type = 1, currencyCode = "VND", openingBalance = 0m, isArchived = true }))).Rejected);
        var r = await PushAsync(f, ("jarTransactions", Move(f, Guid.CreateVersion7(), 100m, usdAcc)));
        Assert.Equal("currency_mismatch", r.Rejected.Single().Reason);
        r = await PushAsync(f, ("jarTransactions", Move(f, Guid.CreateVersion7(), -100m, oldAcc)));
        Assert.Equal("account_invalid", r.Rejected.Single().Reason);
        // Dữ liệu cũ đã gắn tài khoản: sửa ghi chú (không đổi tiền / tài khoản) vẫn được
        r = await PushAsync(f, ("jarTransactions", new { id = f.Deposit, jarId = f.Jar, accountId = f.Account, amount = 5_000_000m, occurredAt = DateTimeOffset.UtcNow, note = "ghi chú" }));
        Assert.Empty(r.Rejected);
    }

    [Fact]
    public async Task J16_J17_HistoricalNegativeJar_WithdrawBlocked_DepositReducesShortfall()
    {
        var f = await SetupAsync("j16", deposit: 1_000_000m);
        // Dữ liệu cũ (trước khi có kiểm tra): hũ đã âm 2tr — ghi thẳng DB
        await using (var db = CreateDb())
        {
            db.Set<JarTransaction>().Add(new JarTransaction { Id = Guid.CreateVersion7(), UserId = f.User, JarId = f.Jar, AccountId = f.Account, Amount = -3_000_000m, OccurredAt = DateTimeOffset.UtcNow });
            await db.SaveChangesAsync();
        }
        Assert.Equal(-2_000_000m, await JarBalance(f.Jar));
        var r = await PushAsync(f, ("jarTransactions", Move(f, Guid.CreateVersion7(), -1m)));
        Assert.Equal("jar_insufficient", r.Rejected.Single().Reason);
        r = await PushAsync(f, ("jarTransactions", Move(f, Guid.CreateVersion7(), 500_000m)));
        Assert.Empty(r.Rejected);
        Assert.Equal(-1_500_000m, await JarBalance(f.Jar)); // không tự reset về 0, không tạo tiền
        Assert.Equal(52_000_000m - 500_000m, await AccountBalance(f.Account));
    }
}
