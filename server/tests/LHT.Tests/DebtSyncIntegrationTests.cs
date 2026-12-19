using System.Text.Json;
using LHT.Application.Abstractions;
using LHT.Application.Features;
using LHT.Application.Features.AccountDeletion;
using LHT.Application.Features.Sync;
using LHT.Domain.Entities;
using LHT.Infrastructure.Persistence;
using Microsoft.EntityFrameworkCore;
using Microsoft.EntityFrameworkCore.Infrastructure;
using Microsoft.EntityFrameworkCore.Migrations;
using Microsoft.Extensions.Logging.Abstractions;
using Xunit;

namespace LHT.Tests;

internal sealed class NoopRealtime : IRealtimeNotifier
{
    public Task ToUsersChatAsync(IEnumerable<Guid> userIds, string method, object payload, CancellationToken ct = default) => Task.CompletedTask;
    public Task ToUsersAsync(IEnumerable<Guid> userIds, string method, object payload, CancellationToken ct = default) => Task.CompletedTask;
    public bool IsOnline(Guid userId) => false;
}

internal sealed class NoopFileStorage : IFileStorage
{
    public Task<string> SaveAsync(Guid userId, Guid fileId, string extension, Stream content, CancellationToken ct = default) => Task.FromResult("");
    public Task<Stream?> OpenReadAsync(string path, CancellationToken ct = default) => Task.FromResult<Stream?>(null);
    public Task DeleteAsync(string path, CancellationToken ct = default) => Task.CompletedTask;
}

public sealed partial class DebtSyncIntegrationTests : IAsyncLifetime
{
    private readonly string _dbName = $"LHT_DebtTest_{Guid.NewGuid():N}";
    private static string ConnStr(string db) => TestDb.ConnStr(db);

    private AppDbContext CreateDb(string? dbName = null)
    {
        var opts = new DbContextOptionsBuilder<AppDbContext>()
            .UseSqlServer(ConnStr(dbName ?? _dbName))
            .AddInterceptors(new AuditInterceptor(TimeProvider.System))
            .Options;
        return new AppDbContext(opts);
    }

    private SyncService CreateSync(AppDbContext db)
        => new(db, TimeProvider.System, new NoopRealtime(), new NoopFileStorage());

    private static JsonElement ToJson(object obj) => JsonSerializer.SerializeToElement(obj, SyncService.Json);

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

    private async Task<(Guid userId, Guid accVndId, Guid accUsdId)> SeedUserAsync(AppDbContext db, string tag)
    {
        var uid = Guid.CreateVersion7();
        var user = new User
        {
            Id = uid,
            Email = $"{tag}@test.local",
            Username = tag,
            PasswordHash = "hash",
            DisplayName = tag,
        };
        var accVnd = new Account
        {
            Id = Guid.CreateVersion7(),
            UserId = uid,
            Name = $"Ví VND {tag}",
            Type = LHT.Domain.Enums.AccountType.Cash,
            CurrencyCode = "VND",
            OpeningBalance = 20_000_000m,
            IncludeInTotal = true,
        };
        var accUsd = new Account
        {
            Id = Guid.CreateVersion7(),
            UserId = uid,
            Name = $"Ví USD {tag}",
            Type = LHT.Domain.Enums.AccountType.Bank,
            CurrencyCode = "USD",
            OpeningBalance = 1_000m,
            IncludeInTotal = true,
        };
        db.Users.Add(user);
        db.Accounts.AddRange(accVnd, accUsd);
        await db.SaveChangesAsync();
        return (uid, accVnd.Id, accUsd.Id);
    }

    /// <summary>
    /// NV03: khoản chi của kế hoạch đi chợ dùng id tất định theo kế hoạch → hai máy (hoặc gửi lại sau khi mất phản hồi)
    /// cùng đẩy một id chỉ tạo MỘT giao dịch; gửi lại đúng dữ liệu cũ trả kết quả như cũ. Giữ số lẻ toAmount (NV07).
    /// </summary>
    [Fact]
    public async Task NV03_SameTransactionIdFromTwoDevices_StoresOneRow()
    {
        Guid userId, accVnd, accUsd;
        await using (var setupDb = CreateDb())
            (userId, accVnd, accUsd) = await SeedUserAsync(setupDb, "nv03_tx");
        var txId = Guid.NewGuid();
        var at = DateTimeOffset.UtcNow;
        object Body(decimal amount) => new { id = txId, type = 1, amount, currencyCode = "VND", accountId = accVnd, occurredAt = at, note = "Đi chợ 14/12" };

        foreach (var amount in new[] { 250_000m, 250_000m, 260_000m }) // máy A, gửi lại y hệt (mất phản hồi), máy B
        {
            await using var db = CreateDb();
            var res = await CreateSync(db).PushAsync(userId, new SyncPushRequest([new SyncChange("transactions", ToJson(Body(amount)))]), CancellationToken.None);
            Assert.Single(res.Accepted);
            Assert.Empty(res.Rejected);
        }
        await using (var check = CreateDb())
        {
            var rows = await check.Set<Transaction>().IgnoreQueryFilters().Where(t => t.Id == txId).ToListAsync();
            Assert.Single(rows);
            Assert.Equal(260_000m, rows[0].Amount);
        }

        // NV07: chuyển VND → USD giữ 12,75 qua đồng bộ (cột decimal(19,4)).
        var tId = Guid.NewGuid();
        await using (var db = CreateDb())
        {
            var res = await CreateSync(db).PushAsync(userId, new SyncPushRequest([new SyncChange("transactions", ToJson(new
            {
                id = tId, type = 3, amount = 318_750m, currencyCode = "VND", accountId = accVnd, toAccountId = accUsd, toAmount = 12.75m, occurredAt = at,
            }))]), CancellationToken.None);
            Assert.Single(res.Accepted);
        }
        await using (var check = CreateDb())
            Assert.Equal(12.75m, (await check.Set<Transaction>().SingleAsync(t => t.Id == tId)).ToAmount);
    }

    [Fact]
    public async Task Concurrency_TwoDevicesPay4MOn5MDebtSimultaneously_OnlyOneAcceptedOtherOverpayment()
    {
        Guid userId, accVnd;
        var debtId = Guid.CreateVersion7();
        var now = DateTimeOffset.UtcNow;

        await using (var setupDb = CreateDb())
        {
            (userId, accVnd, _) = await SeedUserAsync(setupDb, "conc_u");
            var sync = CreateSync(setupDb);
            var res = await sync.PushAsync(userId, new SyncPushRequest([
                new SyncChange("debts", ToJson(new
                {
                    id = debtId,
                    kind = 1,
                    person = "Nguyễn Văn A",
                    amount = 5_000_000m,
                    currencyCode = "VND",
                    accountId = accVnd,
                    occurredAt = now,
                })),
            ]), CancellationToken.None);
            Assert.Single(res.Accepted);
            Assert.Empty(res.Rejected);
        }

        // Hai thiết bị độc lập cùng lúc gửi thanh toán 4.000.000 cho khoản nợ 5.000.000
        async Task<SyncPushResponse> PushPaymentAsync(Guid payId)
        {
            await using var db = CreateDb();
            var sync = CreateSync(db);
            return await sync.PushAsync(userId, new SyncPushRequest([
                new SyncChange("debtPayments", ToJson(new
                {
                    id = payId,
                    debtId,
                    amount = 4_000_000m,
                    accountId = accVnd,
                    occurredAt = now,
                })),
            ]), CancellationToken.None);
        }

        var results = await Task.WhenAll(PushPaymentAsync(Guid.CreateVersion7()), PushPaymentAsync(Guid.CreateVersion7()));
        var totalAccepted = results.Sum(r => r.Accepted.Count);
        var totalOverpayment = results.SelectMany(r => r.Rejected).Count(x => x.Reason == "overpayment");

        Assert.Equal(1, totalAccepted);
        Assert.Equal(1, totalOverpayment);

        // Kiểm tra DB thật: tổng thanh toán = 4.000.000 (không vượt 5.000.000)
        await using var verifyDb = CreateDb();
        var totalPaid = await verifyDb.DebtPayments.Where(p => p.DebtId == debtId).SumAsync(p => p.Amount);
        Assert.Equal(4_000_000m, totalPaid);
    }

    [Fact]
    public async Task Ownership_UserBCannotPullEditOrReferenceUserA()
    {
        await using var db = CreateDb();
        var (userA, accA, _) = await SeedUserAsync(db, "owner_a");
        var (userB, accB, accUsdB) = await SeedUserAsync(db, "owner_b");
        var sync = CreateSync(db);
        var debtA = Guid.CreateVersion7();
        var now = DateTimeOffset.UtcNow;

        // User A tạo khoản nợ
        var rA = await sync.PushAsync(userA, new SyncPushRequest([
            new SyncChange("debts", ToJson(new { id = debtA, kind = 1, person = "Khách A", amount = 5_000_000m, currencyCode = "VND", accountId = accA, occurredAt = now })),
        ]), CancellationToken.None);
        Assert.Single(rA.Accepted);

        // User B không thể pull dữ liệu của User A
        var pullB = await sync.PullAsync(userB, null, CancellationToken.None);
        Assert.False(pullB.Changes.ContainsKey("debts"));

        // User B cố sửa khoản nợ của A, cố tạo thanh toán vào nợ của A, cố tạo nợ trỏ vào tài khoản của A, và cố tạo nợ sai tiền tệ
        var badB = await sync.PushAsync(userB, new SyncPushRequest([
            new SyncChange("debts", ToJson(new { id = debtA, kind = 1, person = "Hack", amount = 1m, currencyCode = "VND", accountId = accB, occurredAt = now })),
            new SyncChange("debtPayments", ToJson(new { id = Guid.CreateVersion7(), debtId = debtA, amount = 1_000_000m, accountId = accB, occurredAt = now })),
            new SyncChange("debts", ToJson(new { id = Guid.CreateVersion7(), kind = 1, person = "Steal Acc", amount = 1_000_000m, currencyCode = "VND", accountId = accA, occurredAt = now })),
            new SyncChange("debts", ToJson(new { id = Guid.CreateVersion7(), kind = 1, person = "Wrong Cur", amount = 1_000_000m, currencyCode = "VND", accountId = accUsdB, occurredAt = now })),
        ]), CancellationToken.None);

        Assert.Empty(badB.Accepted);
        Assert.Equal(4, badB.Rejected.Count);
        Assert.Equal(3, badB.Rejected.Count(r => r.Reason == "forbidden"));
        Assert.Equal(1, badB.Rejected.Count(r => r.Reason == "currency_mismatch"));
    }

    [Fact]
    public async Task IdempotencyRetry_SoftDeleteCascade_And_AccountPurge()
    {
        await using var db = CreateDb();
        var (uid, accId, _) = await SeedUserAsync(db, "purge_u");
        var sync = CreateSync(db);
        var debtId = Guid.CreateVersion7();
        var payId = Guid.CreateVersion7();
        var now = DateTimeOffset.UtcNow;

        var batch = new SyncPushRequest([
            new SyncChange("debts", ToJson(new { id = debtId, kind = 2, person = "Chủ nợ", amount = 10_000_000m, currencyCode = "VND", accountId = accId, occurredAt = now })),
            new SyncChange("debtPayments", ToJson(new { id = payId, debtId, amount = 4_000_000m, accountId = accId, occurredAt = now })),
        ]);

        // Gửi 2 lần cùng ID (retry) -> cả 2 lần đều được chấp nhận, không nhân đôi
        var p1 = await sync.PushAsync(uid, batch, CancellationToken.None);
        var p2 = await sync.PushAsync(uid, batch, CancellationToken.None);
        Assert.Equal(2, p1.Accepted.Count);
        Assert.Equal(2, p2.Accepted.Count);
        Assert.Equal(1, await db.DebtPayments.CountAsync(x => x.DebtId == debtId));

        // Xoá mềm khoản nợ -> tự động xoá mềm thanh toán con (không còn payment mồ côi)
        var del = await sync.PushAsync(uid, new SyncPushRequest([
            new SyncChange("debts", ToJson(new { id = debtId, kind = 2, person = "Chủ nợ", amount = 10_000_000m, currencyCode = "VND", accountId = accId, occurredAt = now, deletedAt = now })),
        ]), CancellationToken.None);
        Assert.Single(del.Accepted);
        Assert.Equal(0, await db.DebtPayments.CountAsync(x => x.DebtId == debtId));

        // AccountService.PurgeAsync xoá sạch không vướng FK
        var accountSvc = new AccountService(db, new NoopFileStorage(), TimeProvider.System, NullLogger<AccountService>.Instance);
        await accountSvc.PurgeAsync(uid, CancellationToken.None);
        Assert.Equal(0, await db.Debts.IgnoreQueryFilters().CountAsync(x => x.UserId == uid));
        Assert.Equal(0, await db.DebtPayments.IgnoreQueryFilters().CountAsync(x => x.UserId == uid));
        Assert.Equal(0, await db.Accounts.IgnoreQueryFilters().CountAsync(x => x.UserId == uid));
    }

    [Fact]
    public async Task MigrationUpgrade_FromPreviousSchema_PreservesExistingData()
    {
        var upDbName = $"LHT_DebtUpgrade_{Guid.NewGuid():N}";
        await using var db = CreateDb(upDbName);
        try
        {
            var migrator = db.GetService<IMigrator>();
            // 1. Migrate tới phiên bản trước QuanLyCongNo
            await migrator.MigrateAsync("20261125093500_ViTriGiaoDich");
            // Chèn bằng SQL theo lược đồ CŨ (model hiện tại có thêm cột mà DB cũ chưa có, VD PhienBanDongBo)
            var now = DateTimeOffset.UtcNow;
            var uid = Guid.CreateVersion7();
            var accId = Guid.CreateVersion7();
            db.Users.Add(new User { Id = uid, Email = "upgrade_u@test.local", Username = "upgrade_u", PasswordHash = "hash", DisplayName = "upgrade_u" });
            await db.SaveChangesAsync();
            foreach (var (id, name, cur, bal) in new[] { (accId, "Ví VND", "VND", 20_000_000m), (Guid.CreateVersion7(), "Ví USD", "USD", 1_000m) })
                await db.Database.ExecuteSqlInterpolatedAsync($@"
                    INSERT INTO TaiKhoan (Id, NguoiDungId, Ten, Loai, MaTienTe, SoDuBanDau, TinhVaoTong, DaLuuTru, ThuTu, NgayTao, NgayCapNhat)
                    VALUES ({id}, {uid}, {name}, 1, {cur}, {bal}, 1, 0, 0, {now}, {now})");
            await db.Database.ExecuteSqlInterpolatedAsync($@"
                INSERT INTO HuTietKiem (Id, NguoiDungId, Ten, SoTienMucTieu, MaTienTe, DaDong, NgayTao, NgayCapNhat)
                VALUES ({Guid.CreateVersion7()}, {uid}, N'Hũ cũ', 1000000, 'VND', 0, {now}, {now})");

            // 2. Nâng cấp lên schema mới nhất (QuanLyCongNo)
            await migrator.MigrateAsync();

            // 3. Kiểm tra dữ liệu cũ còn nguyên & bảng CongNo hoạt động
            Assert.Equal(1, await db.SavingsJars.CountAsync(j => j.UserId == uid));
            Assert.Equal(2, await db.Accounts.CountAsync(a => a.UserId == uid));
            db.Debts.Add(new Debt
            {
                Id = Guid.CreateVersion7(),
                UserId = uid,
                Kind = 1,
                Person = "Sau nâng cấp",
                Amount = 500_000m,
                CurrencyCode = "VND",
                AccountId = accId,
                OccurredAt = DateTimeOffset.UtcNow,
            });
            await db.SaveChangesAsync();
            Assert.Equal(1, await db.Debts.CountAsync(d => d.UserId == uid));
        }
        finally
        {
            await db.Database.EnsureDeletedAsync();
        }
    }
}
