using System.Text.Json;
using LHT.Application.Features;
using LHT.Application.Features.Permissions;
using LHT.Application.Features.Sync;
using LHT.Domain.Entities;
using LHT.Infrastructure.Persistence;
using Microsoft.EntityFrameworkCore;
using Xunit;

namespace LHT.Tests;

/// <summary>Quyền giả: chỉ những mã được liệt kê.</summary>
internal sealed class FakePerms(params string[] codes) : IPermissionService
{
    public Task<HashSet<string>> GetCodesAsync(Guid userId, CancellationToken ct = default) => Task.FromResult(codes.ToHashSet());
    public Task<bool> HasAsync(Guid userId, string code, CancellationToken ct = default) => Task.FromResult(codes.Contains(code));
    public Task<MyPermissions> GetMineAsync(Guid userId, CancellationToken ct = default) => throw new NotSupportedException();
    public void InvalidateAll() { }
}

/// <summary>Tài sản ròng giai đoạn 2–3: tài sản khác, định giá, mốc lịch sử (NW13, 22–24, 34, 35).</summary>
public sealed class NetWorthSyncIntegrationTests : IAsyncLifetime
{
    private readonly string _dbName = $"LHT_NwTest_{Guid.NewGuid():N}";

    private AppDbContext CreateDb()
        => new(new DbContextOptionsBuilder<AppDbContext>()
            .UseSqlServer(TestDb.ConnStr(_dbName))
            .AddInterceptors(new AuditInterceptor(TimeProvider.System))
            .Options);

    private static SyncService Sync(AppDbContext db, IPermissionService? perms = null)
        => new(db, TimeProvider.System, new NoopRealtime(), new NoopFileStorage(), perms);

    private static JsonElement J(object o) => JsonSerializer.SerializeToElement(o, SyncService.Json);
    private static SyncPushRequest Req(params (string entity, object data)[] changes) => new(changes.Select(c => new SyncChange(c.entity, J(c.data))).ToList());
    private static DateOnly Today => DateOnly.FromDateTime(DateTimeOffset.UtcNow.ToOffset(TimeSpan.FromHours(7)).DateTime);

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

    private static async Task<Guid> UserAsync(AppDbContext db, string tag)
    {
        var id = Guid.CreateVersion7();
        db.Users.Add(new User { Id = id, Email = $"{tag}@test.local", Username = tag, PasswordHash = "x", DisplayName = tag });
        await db.SaveChangesAsync();
        return id;
    }

    private static object Item(Guid id, byte kind = 1, byte group = 1, string name = "Vàng SJC", decimal? initial = 50_000_000m)
        => new { id, kind, group, name, currencyCode = "vnd", initialValue = initial, includeInTotal = true };

    [Fact]
    public async Task Item_And_Valuations_Validate_And_KeepEveryValuation()
    {
        await using var db = CreateDb();
        var me = await UserAsync(db, "nw_item");
        var sync = Sync(db);
        var item = Guid.CreateVersion7();
        var v1 = Guid.CreateVersion7();
        var v2 = Guid.CreateVersion7();

        var r = await sync.PushAsync(me, Req(
            ("netWorthItems", Item(item)),
            // NW23: hai máy offline cùng định giá → cả hai bản ghi đều được giữ
            ("netWorthValuations", new { id = v1, itemId = item, value = 52_000_000m, effectiveDate = Today }),
            ("netWorthValuations", new { id = v2, itemId = item, value = 53_000_000m, effectiveDate = Today }),
            // Không hợp lệ
            ("netWorthItems", Item(Guid.CreateVersion7(), kind: 1, group: 11)),
            ("netWorthItems", Item(Guid.CreateVersion7(), kind: 3)),
            ("netWorthItems", Item(Guid.CreateVersion7(), name: "  ")),
            ("netWorthItems", Item(Guid.CreateVersion7(), initial: -1)),
            ("netWorthValuations", new { id = Guid.CreateVersion7(), itemId = item, value = -5m, effectiveDate = Today }),
            ("netWorthValuations", new { id = Guid.CreateVersion7(), itemId = item, value = 5m, effectiveDate = Today.AddDays(5) }),
            ("netWorthValuations", new { id = Guid.CreateVersion7(), itemId = Guid.CreateVersion7(), value = 5m, effectiveDate = Today })
        ), CancellationToken.None);

        Assert.Equal(3, r.Accepted.Count);
        Assert.Equal(7, r.Rejected.Count);
        Assert.Equal(4, r.Rejected.Count(x => x.Entity == "netWorthItems" && x.Reason == "invalid"));
        Assert.Contains(r.Rejected, x => x.Reason == "invalid_date");
        Assert.Contains(r.Rejected, x => x.Reason == "forbidden");
        Assert.Equal("VND", (await db.NetWorthItems.SingleAsync(i => i.Id == item)).CurrencyCode);
        Assert.Equal(2, await db.NetWorthValuations.CountAsync(v => v.ItemId == item));
    }

    [Fact]
    public async Task NW34_OtherUser_CannotPull_Edit_Or_Valuate()
    {
        await using var db = CreateDb();
        var a = await UserAsync(db, "nw_a");
        var b = await UserAsync(db, "nw_b");
        var sync = Sync(db);
        var item = Guid.CreateVersion7();
        Assert.Single((await sync.PushAsync(a, Req(("netWorthItems", Item(item))), CancellationToken.None)).Accepted);

        var pullB = await sync.PullAsync(b, null, CancellationToken.None);
        Assert.False(pullB.Changes.ContainsKey("netWorthItems"));

        var bad = await sync.PushAsync(b, Req(
            ("netWorthItems", Item(item, name: "Hack")),
            ("netWorthValuations", new { id = Guid.CreateVersion7(), itemId = item, value = 1m, effectiveDate = Today })
        ), CancellationToken.None);
        Assert.Empty(bad.Accepted);
        Assert.All(bad.Rejected, x => Assert.Equal("forbidden", x.Reason));
        Assert.Equal("Vàng SJC", (await db.NetWorthItems.AsNoTracking().SingleAsync(i => i.Id == item)).Name);
    }

    [Fact]
    public async Task NW24_DeleteItem_SoftDeletesValuations_KeepsSnapshots_BlocksNewValuation()
    {
        await using var db = CreateDb();
        var me = await UserAsync(db, "nw_del");
        var sync = Sync(db);
        var item = Guid.CreateVersion7();
        var snap = Guid.CreateVersion7();
        await sync.PushAsync(me, Req(
            ("netWorthItems", Item(item)),
            ("netWorthValuations", new { id = Guid.CreateVersion7(), itemId = item, value = 60_000_000m, effectiveDate = Today }),
            ("netWorthSnapshots", new { id = snap, snapshotDate = Today, baseCurrency = "VND", assets = 60_000_000m, liabilities = 0m, netWorth = 60_000_000m, isComplete = true, formulaVersion = 1 })
        ), CancellationToken.None);

        var del = await sync.PushAsync(me, Req(("netWorthItems", new { id = item, kind = 1, group = 1, name = "Vàng SJC", currencyCode = "VND", deletedAt = DateTimeOffset.UtcNow })), CancellationToken.None);
        Assert.Single(del.Accepted);
        Assert.Equal(0, await db.NetWorthValuations.CountAsync(v => v.ItemId == item));
        Assert.Equal(1, await db.NetWorthSnapshots.CountAsync(s => s.Id == snap));

        var late = await sync.PushAsync(me, Req(("netWorthValuations", new { id = Guid.CreateVersion7(), itemId = item, value = 1m, effectiveDate = Today })), CancellationToken.None);
        Assert.Equal("item_deleted", late.Rejected.Single().Reason);
    }

    [Fact]
    public async Task Snapshots_Validate_Lock_And_Conflict()
    {
        await using var db = CreateDb();
        var me = await UserAsync(db, "nw_snap");
        var sync = Sync(db);
        var today = Guid.CreateVersion7();
        object Snap(Guid id, DateOnly d, decimal a, decimal l, decimal? net = null)
            => new { id, snapshotDate = d, baseCurrency = "VND", assets = a, liabilities = l, netWorth = net ?? a - l, isComplete = true, formulaVersion = 1 };

        var r = await sync.PushAsync(me, Req(
            ("netWorthSnapshots", Snap(today, Today, 100m, 30m)),
            ("netWorthSnapshots", Snap(Guid.CreateVersion7(), Today.AddDays(-1), 100m, 30m, net: 50m)), // ròng ≠ tài sản − nợ
            ("netWorthSnapshots", Snap(Guid.CreateVersion7(), Today.AddDays(-10), 100m, 0m)), // ngày cũ đã chốt
            ("netWorthSnapshots", Snap(Guid.CreateVersion7(), Today.AddDays(3), 100m, 0m)), // tương lai
            ("netWorthSnapshots", Snap(Guid.CreateVersion7(), Today.AddDays(-1), -1m, 0m))
        ), CancellationToken.None);
        Assert.Single(r.Accepted);
        Assert.Equal(["invalid", "snapshot_locked", "invalid_date", "invalid"], r.Rejected.Select(x => x.Reason).ToArray());

        // Cập nhật mốc hôm nay (cùng Id) được; mốc khác Id cùng ngày → conflict (NW22)
        var upd = await sync.PushAsync(me, Req(("netWorthSnapshots", Snap(today, Today, 120m, 30m))), CancellationToken.None);
        Assert.Single(upd.Accepted);
        Assert.Equal(90m, (await db.NetWorthSnapshots.AsNoTracking().SingleAsync(s => s.Id == today)).NetWorth);
        var dup = await sync.PushAsync(me, Req(("netWorthSnapshots", Snap(Guid.CreateVersion7(), Today, 1m, 0m))), CancellationToken.None);
        Assert.Equal("conflict", dup.Rejected.Single().Reason);

        // Mốc cũ trong DB không sửa được nữa
        var old = Guid.CreateVersion7();
        db.NetWorthSnapshots.Add(new NetWorthSnapshot { Id = old, UserId = me, SnapshotDate = Today.AddDays(-5), BaseCurrency = "VND", Assets = 1, NetWorth = 1 });
        await db.SaveChangesAsync();
        var edit = await sync.PushAsync(me, Req(("netWorthSnapshots", Snap(old, Today.AddDays(-5), 999m, 0m))), CancellationToken.None);
        Assert.Equal("snapshot_locked", edit.Rejected.Single().Reason);
    }

    [Fact]
    public async Task NW35_WithoutPermission_PushRejected_PullHidden()
    {
        await using var db = CreateDb();
        var me = await UserAsync(db, "nw_perm");
        var withPerm = Sync(db, new FakePerms(Perm.TaiSanRong));
        var item = Guid.CreateVersion7();
        Assert.Single((await withPerm.PushAsync(me, Req(("netWorthItems", Item(item))), CancellationToken.None)).Accepted);

        var noPerm = Sync(db, new FakePerms(Perm.TaiKhoan));
        var r = await noPerm.PushAsync(me, Req(("netWorthItems", Item(Guid.CreateVersion7()))), CancellationToken.None);
        Assert.Equal("forbidden", r.Rejected.Single().Reason);
        Assert.False((await noPerm.PullAsync(me, null, CancellationToken.None)).Changes.ContainsKey("netWorthItems"));
        Assert.True((await withPerm.PullAsync(me, null, CancellationToken.None)).Changes.ContainsKey("netWorthItems"));
    }

    [Fact]
    public void Catalog_Has_NetWorth_Permission_For_Users()
    {
        var op = PermissionCatalog.Modules.SelectMany(m => m.Operations).Single(o => o.Code == Perm.TaiSanRong);
        Assert.True(op.ForUser);
        Assert.Equal("/net-worth", op.Route);
    }
}
