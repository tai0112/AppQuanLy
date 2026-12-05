using System.Text.Json;
using LHT.Application.Features;
using LHT.Application.Features.Sync;
using LHT.Domain.Entities;
using LHT.Domain.Enums;
using LHT.Infrastructure.Persistence;
using Microsoft.EntityFrameworkCore;
using Microsoft.EntityFrameworkCore.Infrastructure;
using Microsoft.EntityFrameworkCore.Migrations;
using Xunit;

namespace LHT.Tests;

/// <summary>
/// Hũ tiết kiệm & mục tiêu: danh mục hũ (CAT-04), app cũ không xoá trường mới (SYNC-04), validate (SEC-02),
/// chi từ hũ nguyên tử / idempotent / chống chi trùng 2 thiết bị (BUY-01,04,05,07,08,09), rút quá số dư (JAR-07), migration (DB-01).
/// </summary>
public sealed class SavingsGoalsSyncTests : IAsyncLifetime
{
    private readonly string _dbName = $"LHT_JarTest_{Guid.NewGuid():N}";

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

    private sealed record Fixture(Guid User, Guid Account, Guid Jar, Guid ExpenseCat);

    /// <summary>User có tài khoản VND, một hũ laptop mục tiêu 30tr đã nạp [deposit] từ tài khoản.</summary>
    private async Task<Fixture> SetupAsync(AppDbContext db, string tag, decimal deposit = 30_000_000m)
    {
        var me = Guid.CreateVersion7();
        db.Users.Add(new User { Id = me, Email = $"{tag}@test.local", Username = tag, PasswordHash = "x", DisplayName = tag });
        await db.SaveChangesAsync();
        var acc = Guid.CreateVersion7();
        var jar = Guid.CreateVersion7();
        var cat = Guid.CreateVersion7();
        var r = await Sync(db).PushAsync(me, Req(
            ("accounts", new { id = acc, name = "Ví", type = 1, currencyCode = "VND", openingBalance = 50_000_000m }),
            ("categories", new { id = cat, name = "Mua sắm (chi)", type = 1 }),
            ("savingsJars", new { id = jar, name = "Laptop", targetAmount = 30_000_000m, currencyCode = "VND", hasSpendingGoal = true }),
            ("jarTransactions", new { id = Guid.CreateVersion7(), jarId = jar, accountId = acc, amount = deposit, occurredAt = DateTimeOffset.UtcNow })
        ), CancellationToken.None);
        Assert.Empty(r.Rejected);
        return new(me, acc, jar, cat);
    }

    private static (string, object)[] SpendOp(Fixture f, Guid op, decimal amount, decimal rest = 0, Guid? txnId = null, Guid? jtId = null)
    {
        var now = DateTimeOffset.UtcNow;
        var list = new List<(string, object)>
        {
            ("savingsJars", new { id = f.Jar, name = "Laptop", targetAmount = 30_000_000m, currencyCode = "VND", hasSpendingGoal = true, completedAt = now, actualCost = amount, completionOperationId = op, operationId = op }),
            ("transactions", new { id = txnId ?? Det(op, 1), type = 1, amount, currencyCode = "VND", accountId = f.Account, categoryId = f.ExpenseCat, occurredAt = now, jarId = f.Jar, operationId = op }),
            ("jarTransactions", new { id = jtId ?? Det(op, 2), jarId = f.Jar, accountId = f.Account, amount = -amount, occurredAt = now, operationId = op }),
        };
        if (rest > 0) list.Add(("jarTransactions", new { id = Det(op, 3), jarId = f.Jar, accountId = f.Account, amount = -rest, occurredAt = now, operationId = op }));
        return list.ToArray();
    }

    private static Guid Det(Guid op, int n)
    {
        var b = op.ToByteArray();
        b[15] = (byte)n;
        return new Guid(b);
    }

    private static async Task<decimal> JarBalance(AppDbContext db, Guid jar) => await db.Set<JarTransaction>().Where(x => x.JarId == jar).SumAsync(x => (decimal?)x.Amount) ?? 0;

    private static async Task<decimal> AccountBalance(AppDbContext db, Guid acc)
    {
        var opening = (await db.Set<Account>().AsNoTracking().SingleAsync(a => a.Id == acc)).OpeningBalance;
        var tx = await db.Set<Transaction>().Where(t => t.AccountId == acc).ToListAsync();
        var jt = await db.Set<JarTransaction>().Where(t => t.AccountId == acc).SumAsync(t => (decimal?)t.Amount) ?? 0;
        return opening + tx.Sum(t => t.Type == TransactionType.Income ? t.Amount : -t.Amount) - jt;
    }

    private static async Task<decimal> Expense(AppDbContext db, Guid me) => await db.Set<Transaction>().Where(t => t.UserId == me && t.Type == TransactionType.Expense).SumAsync(t => (decimal?)t.Amount) ?? 0;

    [Fact]
    public async Task BUY01_02_05_SpendFromJar_Once_ThenRetryIdempotent_AccountAndExpenseCorrect()
    {
        await using var db = CreateDb();
        var f = await SetupAsync(db, "buy1");
        Assert.Equal(20_000_000m, await AccountBalance(db, f.Account)); // JAR-02: nạp làm giảm tài khoản, không phải chi
        Assert.Equal(0m, await Expense(db, f.User));

        var op = Guid.CreateVersion7();
        var r = await Sync(db).PushAsync(f.User, Req(SpendOp(f, op, 28_000_000m)), CancellationToken.None);
        Assert.Empty(r.Rejected);
        Assert.Equal(3, r.Accepted.Count);
        // BUY-05: gửi lại đúng nghiệp vụ (retry / bấm 2 lần) → không sinh giao dịch thứ hai
        db.ChangeTracker.Clear();
        r = await Sync(db).PushAsync(f.User, Req(SpendOp(f, op, 28_000_000m)), CancellationToken.None);
        Assert.Empty(r.Rejected);

        db.ChangeTracker.Clear();
        Assert.Equal(20_000_000m, await AccountBalance(db, f.Account));
        Assert.Equal(2_000_000m, await JarBalance(db, f.Jar));
        Assert.Equal(28_000_000m, await Expense(db, f.User));
        Assert.Equal(1, await db.Set<Transaction>().CountAsync(t => t.OperationId == op));
        var jar = await db.Set<SavingsJar>().AsNoTracking().SingleAsync(x => x.Id == f.Jar);
        Assert.NotNull(jar.CompletedAt);
        Assert.Equal(op, jar.CompletionOperationId);

        // BUY-02: rút phần dư 2tr về tài khoản (thao tác thường)
        r = await Sync(db).PushAsync(f.User, Req(("jarTransactions", new { id = Guid.CreateVersion7(), jarId = f.Jar, accountId = f.Account, amount = -2_000_000m, occurredAt = DateTimeOffset.UtcNow })), CancellationToken.None);
        Assert.Empty(r.Rejected);
        db.ChangeTracker.Clear();
        Assert.Equal(22_000_000m, await AccountBalance(db, f.Account));
        Assert.Equal(0m, await JarBalance(db, f.Jar));
        Assert.Equal(28_000_000m, await Expense(db, f.User));
    }

    [Fact]
    public async Task BUY03_SpendAll_WithRemainderWithdrawInSameOperation()
    {
        await using var db = CreateDb();
        var f = await SetupAsync(db, "buy3");
        var r = await Sync(db).PushAsync(f.User, Req(SpendOp(f, Guid.CreateVersion7(), 28_000_000m, rest: 2_000_000m)), CancellationToken.None);
        Assert.Empty(r.Rejected);
        db.ChangeTracker.Clear();
        Assert.Equal(22_000_000m, await AccountBalance(db, f.Account));
        Assert.Equal(0m, await JarBalance(db, f.Jar));
    }

    [Fact]
    public async Task BUY04_Overspend_RejectsWholeOperation_NothingSaved()
    {
        await using var db = CreateDb();
        var f = await SetupAsync(db, "buy4");
        var op = Guid.CreateVersion7();
        var r = await Sync(db).PushAsync(f.User, Req(SpendOp(f, op, 31_000_000m)), CancellationToken.None);
        Assert.Empty(r.Accepted);
        Assert.Equal(3, r.Rejected.Count);
        Assert.Contains(r.Rejected, x => x.Reason == "jar_insufficient");
        Assert.All(r.Rejected, x => Assert.Contains(x.Reason, new[] { "jar_insufficient", "operation_rejected" }));
        db.ChangeTracker.Clear();
        Assert.Equal(0, await db.Set<Transaction>().CountAsync(t => t.OperationId == op));
        Assert.Null((await db.Set<SavingsJar>().AsNoTracking().SingleAsync(x => x.Id == f.Jar)).CompletedAt);
        Assert.Equal(30_000_000m, await JarBalance(db, f.Jar));
    }

    [Fact]
    public async Task BUY06_IncompleteOperation_RejectedAtomically()
    {
        await using var db = CreateDb();
        var f = await SetupAsync(db, "buy6");
        var op = Guid.CreateVersion7();
        var all = SpendOp(f, op, 10_000_000m);
        // Mất bản rút hũ (mạng rớt giữa chừng / client lỗi) → chỉ có giao dịch chi → không được lưu một nửa
        var r = await Sync(db).PushAsync(f.User, Req(all[0], all[1]), CancellationToken.None);
        Assert.Empty(r.Accepted);
        db.ChangeTracker.Clear();
        Assert.Equal(0m, await Expense(db, f.User));
        // Số tiền chi khác số rút → sai nghiệp vụ
        var bad = SpendOp(f, op, 10_000_000m).ToList();
        bad[2] = ("jarTransactions", new { id = Det(op, 2), jarId = f.Jar, accountId = f.Account, amount = -9_000_000m, occurredAt = DateTimeOffset.UtcNow, operationId = op });
        r = await Sync(db).PushAsync(f.User, Req(bad.ToArray()), CancellationToken.None);
        Assert.Empty(r.Accepted);
        db.ChangeTracker.Clear();
        Assert.Equal(30_000_000m, await JarBalance(db, f.Jar));
    }

    [Fact]
    public async Task BUY07_TwoDevicesSpendSameJarConcurrently_OnlyOneSucceeds()
    {
        Fixture f;
        await using (var db0 = CreateDb()) f = await SetupAsync(db0, "buy7");
        // Thiết bị 1 và 2 đều thấy hũ 30tr và cùng chi 30tr cho hai nghiệp vụ khác nhau
        var jar = f.Jar;
        async Task<SyncPushResponse> Device(Guid op)
        {
            await using var db = CreateDb();
            var items = SpendOp(f, op, 30_000_000m).Skip(1).ToArray(); // không sửa hũ → chỉ tranh chấp số dư
            return await Sync(db).PushAsync(f.User, Req(items), CancellationToken.None);
        }
        var results = await Task.WhenAll(Device(Guid.CreateVersion7()), Device(Guid.CreateVersion7()));
        Assert.Equal(1, results.Count(x => x.Rejected.Count == 0));
        Assert.Equal(1, results.Count(x => x.Rejected.Any(r => r.Reason == "jar_insufficient")));
        await using var check = CreateDb();
        Assert.Equal(0m, await JarBalance(check, jar));
        Assert.Equal(30_000_000m, await Expense(check, f.User));
    }

    [Fact]
    public async Task BUY08_09_UndoRestores_PartialEditFromOldClientBlocked_JarDeleteAllowed()
    {
        await using var db = CreateDb();
        var f = await SetupAsync(db, "buy8");
        var op = Guid.CreateVersion7();
        Assert.Empty((await Sync(db).PushAsync(f.User, Req(SpendOp(f, op, 28_000_000m)), CancellationToken.None)).Rejected);
        db.ChangeTracker.Clear();
        var txn = await db.Set<Transaction>().AsNoTracking().SingleAsync(t => t.OperationId == op);
        var jt = await db.Set<JarTransaction>().AsNoTracking().SingleAsync(t => t.OperationId == op);

        // BUY-09: app cũ (không biết operationId) xoá / sửa số tiền giao dịch chi một mình → từ chối, không mồ côi
        var now = DateTimeOffset.UtcNow;
        var r = await Sync(db).PushAsync(f.User, Req(("transactions", new { id = txn.Id, type = 1, amount = 28_000_000m, currencyCode = "VND", accountId = f.Account, occurredAt = txn.OccurredAt, deletedAt = now })), CancellationToken.None);
        Assert.Equal("linked_operation", r.Rejected.Single().Reason);
        r = await Sync(db).PushAsync(f.User, Req(("transactions", new { id = txn.Id, type = 1, amount = 1m, currencyCode = "VND", accountId = f.Account, occurredAt = txn.OccurredAt })), CancellationToken.None);
        Assert.Equal("linked_operation", r.Rejected.Single().Reason);
        r = await Sync(db).PushAsync(f.User, Req(("jarTransactions", new { id = jt.Id, jarId = f.Jar, accountId = f.Account, amount = jt.Amount, occurredAt = jt.OccurredAt, deletedAt = now })), CancellationToken.None);
        Assert.Equal("linked_operation", r.Rejected.Single().Reason);
        // App cũ sửa ghi chú (không đổi tiền) → được, và không xoá liên kết
        r = await Sync(db).PushAsync(f.User, Req(("transactions", new { id = txn.Id, type = 1, amount = 28_000_000m, currencyCode = "VND", accountId = f.Account, occurredAt = txn.OccurredAt, note = "Laptop mới" })), CancellationToken.None);
        Assert.Empty(r.Rejected);
        db.ChangeTracker.Clear();
        var kept = await db.Set<Transaction>().AsNoTracking().SingleAsync(t => t.Id == txn.Id);
        Assert.Equal(op, kept.OperationId);
        Assert.Equal(f.Jar, kept.JarId);

        // BUY-08: hoàn tác trọn nghiệp vụ → hũ, tài khoản, chi tiêu về như trước
        r = await Sync(db).PushAsync(f.User, Req(
            ("savingsJars", new { id = f.Jar, name = "Laptop", targetAmount = 30_000_000m, currencyCode = "VND", completedAt = (DateTimeOffset?)null, completionOperationId = (Guid?)null, operationId = op }),
            ("transactions", new { id = txn.Id, type = 1, amount = 28_000_000m, currencyCode = "VND", accountId = f.Account, occurredAt = txn.OccurredAt, jarId = f.Jar, operationId = op, deletedAt = now }),
            ("jarTransactions", new { id = jt.Id, jarId = f.Jar, accountId = f.Account, amount = jt.Amount, occurredAt = jt.OccurredAt, operationId = op, deletedAt = now })
        ), CancellationToken.None);
        Assert.Empty(r.Rejected);
        db.ChangeTracker.Clear();
        Assert.Equal(30_000_000m, await JarBalance(db, f.Jar));
        Assert.Equal(20_000_000m, await AccountBalance(db, f.Account));
        Assert.Equal(0m, await Expense(db, f.User));
        Assert.Null((await db.Set<SavingsJar>().AsNoTracking().SingleAsync(x => x.Id == f.Jar)).CompletedAt);

        // Chi lại rồi xoá cả hũ: lịch sử hũ đi theo hũ, khoản chi vẫn còn
        var op2 = Guid.CreateVersion7();
        Assert.Empty((await Sync(db).PushAsync(f.User, Req(SpendOp(f, op2, 28_000_000m)), CancellationToken.None)).Rejected);
        db.ChangeTracker.Clear();
        var jts = await db.Set<JarTransaction>().AsNoTracking().Where(t => t.JarId == f.Jar).ToListAsync();
        var del = new List<(string, object)> { ("savingsJars", new { id = f.Jar, name = "Laptop", targetAmount = 30_000_000m, currencyCode = "VND", deletedAt = now, operationId = op2 }) };
        del.AddRange(jts.Select(t => ("jarTransactions", (object)new { id = t.Id, jarId = f.Jar, accountId = t.AccountId, amount = t.Amount, occurredAt = t.OccurredAt, deletedAt = now, operationId = t.OperationId })));
        r = await Sync(db).PushAsync(f.User, Req(del.ToArray()), CancellationToken.None);
        Assert.Empty(r.Rejected);
        db.ChangeTracker.Clear();
        Assert.Equal(28_000_000m, await Expense(db, f.User));
    }

    [Fact]
    public async Task JAR07_WithdrawOverBalance_Rejected_DepositDeleteCannotMakeNegative()
    {
        await using var db = CreateDb();
        var f = await SetupAsync(db, "jar7", deposit: 10_000_000m);
        var r = await Sync(db).PushAsync(f.User, Req(("jarTransactions", new { id = Guid.CreateVersion7(), jarId = f.Jar, accountId = f.Account, amount = -10_000_001m, occurredAt = DateTimeOffset.UtcNow })), CancellationToken.None);
        Assert.Equal("jar_insufficient", r.Rejected.Single().Reason);
        // Nạp + rút trong cùng lô (offline) theo thứ tự → hợp lệ
        r = await Sync(db).PushAsync(f.User, Req(
            ("jarTransactions", new { id = Guid.CreateVersion7(), jarId = f.Jar, accountId = f.Account, amount = 5_000_000m, occurredAt = DateTimeOffset.UtcNow }),
            ("jarTransactions", new { id = Guid.CreateVersion7(), jarId = f.Jar, accountId = f.Account, amount = -15_000_000m, occurredAt = DateTimeOffset.UtcNow })
        ), CancellationToken.None);
        Assert.Empty(r.Rejected);
        db.ChangeTracker.Clear();
        Assert.Equal(0m, await JarBalance(db, f.Jar));
    }

    [Fact]
    public async Task CAT04_SEC01_02_CategoryOwnershipType_ValidationAndForeignJar()
    {
        await using var db = CreateDb();
        var a = await SetupAsync(db, "cat_a");
        var b = await SetupAsync(db, "cat_b");
        var jarCatB = Guid.CreateVersion7();
        var jarCatA = Guid.CreateVersion7();
        Assert.Empty((await Sync(db).PushAsync(b.User, Req(("categories", new { id = jarCatB, name = "Du lịch", type = 5 })), CancellationToken.None)).Rejected);
        // SYNC-01: danh mục hũ + hũ mới tạo cùng lô offline
        var newJar = Guid.CreateVersion7();
        var r = await Sync(db).PushAsync(a.User, Req(
            ("categories", new { id = jarCatA, name = "Du lịch", type = 5 }),
            ("savingsJars", new { id = newJar, name = "Đà Lạt", targetAmount = 5_000_000m, currencyCode = "VND", categoryId = jarCatA })
        ), CancellationToken.None);
        Assert.Empty(r.Rejected);

        Dictionary<string, object?> Jar(params (string K, object? V)[] kv)
        {
            var d = new Dictionary<string, object?> { ["id"] = Guid.CreateVersion7(), ["name"] = "X", ["targetAmount"] = 1m, ["currencyCode"] = "VND" };
            foreach (var (k, v) in kv) d[k] = v;
            return d;
        }
        r = await Sync(db).PushAsync(a.User, Req(
            ("savingsJars", Jar(("categoryId", jarCatB))), // danh mục của người khác
            ("savingsJars", Jar(("categoryId", a.ExpenseCat))), // sai loại (danh mục chi)
            ("savingsJars", Jar(("targetAmount", -1m))),
            ("savingsJars", Jar(("plannedMonthlyAmount", 0m))),
            ("savingsJars", Jar(("priority", 9))),
            ("savingsJars", Jar(("productUrl", "javascript:alert(1)"))),
            ("savingsJars", Jar(("productUrl", "ftp://x.vn/a"))),
            ("savingsJars", Jar(("name", "  "))),
            ("savingsJars", Jar(("targetAmount", 1e18m))),
            ("savingsJars", Jar(("productUrl", "https://shop.vn/laptop?id=1"), ("priority", 3), ("plannedMonthlyAmount", 3_000_000m)))
        ), CancellationToken.None);
        Assert.Equal(9, r.Rejected.Count);
        Assert.Single(r.Accepted);

        // SEC-01: B nạp / rút / gắn giao dịch vào hũ của A → từ chối
        r = await Sync(db).PushAsync(b.User, Req(
            ("jarTransactions", new { id = Guid.CreateVersion7(), jarId = a.Jar, accountId = b.Account, amount = -1m, occurredAt = DateTimeOffset.UtcNow }),
            ("transactions", new { id = Guid.CreateVersion7(), type = 1, amount = 1m, currencyCode = "VND", accountId = b.Account, occurredAt = DateTimeOffset.UtcNow, jarId = a.Jar }),
            ("savingsJars", new { id = a.Jar, name = "Hack", targetAmount = 1m, currencyCode = "VND" })
        ), CancellationToken.None);
        Assert.Equal(3, r.Rejected.Count);
        Assert.All(r.Rejected, x => Assert.Equal("forbidden", x.Reason));
        Assert.DoesNotContain((await Sync(db).PullAsync(b.User, null, CancellationToken.None)).Changes["savingsJars"], j => j.GetProperty("id").GetGuid() == a.Jar);
    }

    [Fact]
    public async Task SYNC04_OldClientFullRowKeepsNewFields_CurrencyLockedWithHistory()
    {
        await using var db = CreateDb();
        var f = await SetupAsync(db, "old");
        var cat = Guid.CreateVersion7();
        var r = await Sync(db).PushAsync(f.User, Req(
            ("categories", new { id = cat, name = "Mua sắm", type = 5 }),
            ("savingsJars", new { id = f.Jar, name = "Laptop", targetAmount = 30_000_000m, currencyCode = "VND", categoryId = cat, hasSpendingGoal = true, productUrl = "https://a.vn", priority = 3, plannedMonthlyAmount = 3_000_000m, remindEnabled = true, note = "ghi chú" })
        ), CancellationToken.None);
        Assert.Empty(r.Rejected);
        // App cũ chỉ biết các cột cũ
        r = await Sync(db).PushAsync(f.User, Req(("savingsJars", new { id = f.Jar, name = "Laptop Pro", targetAmount = 35_000_000m, currencyCode = "VND", color = "#FF0000" })), CancellationToken.None);
        Assert.Empty(r.Rejected);
        db.ChangeTracker.Clear();
        var j = await db.Set<SavingsJar>().AsNoTracking().SingleAsync(x => x.Id == f.Jar);
        Assert.Equal("Laptop Pro", j.Name);
        Assert.Equal(cat, j.CategoryId);
        Assert.True(j.HasSpendingGoal);
        Assert.Equal("https://a.vn", j.ProductUrl);
        Assert.Equal(3, j.Priority);
        Assert.Equal(3_000_000m, j.PlannedMonthlyAmount);
        Assert.True(j.RemindEnabled);
        Assert.Equal("ghi chú", j.Note);

        r = await Sync(db).PushAsync(f.User, Req(("savingsJars", new { id = f.Jar, name = "Laptop Pro", targetAmount = 35_000_000m, currencyCode = "USD" })), CancellationToken.None);
        Assert.Equal("currency_locked", r.Rejected.Single().Reason);
    }

    [Fact]
    public async Task DB01_MigrationOnOldSchemaKeepsJarsAndHistory()
    {
        var name = $"LHT_JarMig_{Guid.NewGuid():N}";
        var opts = new DbContextOptionsBuilder<AppDbContext>().UseSqlServer(TestDb.ConnStr(name)).Options;
        await using var db = new AppDbContext(opts);
        try
        {
            var migrator = db.GetService<IMigrator>();
            await migrator.MigrateAsync("20261205034745_NgayQuanTrong");
            var uid = Guid.NewGuid();
            var jar = Guid.NewGuid();
            var now = DateTimeOffset.UtcNow;
            await db.Database.ExecuteSqlInterpolatedAsync($@"
                INSERT INTO NguoiDung (Id, Email, TenDangNhap, MatKhauBam, TenHienThi, BiKhoa, NgayTao, NgayCapNhat) VALUES ({uid}, 'j@t.local', 'j', 'x', 'J', 0, {now}, {now});
                INSERT INTO HuTietKiem (Id, NguoiDungId, Ten, SoTienMucTieu, MaTienTe, DaDong, NgayTao, NgayCapNhat) VALUES ({jar}, {uid}, N'Hũ cũ', 1000000, 'VND', 1, {now}, {now});");
            await migrator.MigrateAsync();
            var j = await db.Set<SavingsJar>().AsNoTracking().SingleAsync(x => x.Id == jar);
            Assert.Equal("Hũ cũ", j.Name);
            Assert.Equal(1_000_000m, j.TargetAmount);
            Assert.True(j.IsClosed);
            Assert.Null(j.CategoryId);
            Assert.Null(j.CompletedAt); // không tự biến hũ đã đóng thành "đã mua"
            Assert.Equal(2, j.Priority);
            Assert.False(j.HasSpendingGoal);
            Assert.Empty(await db.Database.GetPendingMigrationsAsync());
        }
        finally
        {
            await db.Database.EnsureDeletedAsync();
        }
    }
}
