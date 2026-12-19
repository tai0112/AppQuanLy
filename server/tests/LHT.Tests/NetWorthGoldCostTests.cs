using System.Text.Json;
using LHT.Application.Features;
using LHT.Application.Features.Sync;
using LHT.Domain.Entities;
using LHT.Infrastructure.Persistence;
using Microsoft.EntityFrameworkCore;
using Xunit;

namespace LHT.Tests;

/// <summary>Đợt 2C: giá vốn lô vàng — bắt buộc khi tạo vàng mới theo hợp đồng mới, app cũ không xoá trường mới, định giá không sửa vốn.</summary>
public sealed class NetWorthGoldCostTests : IAsyncLifetime
{
    private readonly string _dbName = $"LHT_GoldCost_{Guid.NewGuid():N}";

    private AppDbContext CreateDb()
        => new(new DbContextOptionsBuilder<AppDbContext>()
            .UseSqlServer(TestDb.ConnStr(_dbName))
            .AddInterceptors(new AuditInterceptor(TimeProvider.System))
            .Options);

    private static SyncService Sync(AppDbContext db) => new(db, TimeProvider.System, new NoopRealtime(), new NoopFileStorage());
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

    /// <summary>Gói của app mới: luôn có khoá costTotal (kể cả null).</summary>
    private static Dictionary<string, object?> NewGold(Guid id, decimal? costTotal, decimal? qty = 2m, string? unit = "chi", string mode = "total",
        decimal? unitPrice = null, string? priceUnit = null, decimal? fee = null, byte group = 1, decimal? initial = null)
        => new()
        {
            ["id"] = id, ["kind"] = 1, ["group"] = group, ["name"] = "Nhẫn tròn", ["currencyCode"] = "VND", ["initialValue"] = initial, ["includeInTotal"] = true,
            ["costTotal"] = costTotal, ["costQuantity"] = qty, ["costUnit"] = unit, ["costMode"] = mode, ["costUnitPrice"] = unitPrice,
            ["costPriceUnit"] = priceUnit, ["costFee"] = fee, ["costCurrency"] = "VND", ["purchaseDate"] = null,
        };

    /// <summary>Gói của app cũ: không biết các khoá giá vốn.</summary>
    private static object OldGold(Guid id, string name = "Vàng cũ", byte group = 1, decimal? initial = 18_000_000m)
        => new { id, kind = 1, group, name, currencyCode = "VND", initialValue = initial, includeInTotal = true };

    [Fact]
    public async Task NewGold_RequiresPositiveCost_WeightAndUnit()
    {
        await using var db = CreateDb();
        var me = await UserAsync(db, "gc_req");
        var r = await Sync(db).PushAsync(me, Req(
            ("netWorthItems", NewGold(Guid.CreateVersion7(), null)),
            ("netWorthItems", NewGold(Guid.CreateVersion7(), 0m)),
            ("netWorthItems", NewGold(Guid.CreateVersion7(), -1m)),
            ("netWorthItems", NewGold(Guid.CreateVersion7(), 16_200_000m, qty: 0m)),
            ("netWorthItems", NewGold(Guid.CreateVersion7(), 16_200_000m, qty: null)),
            ("netWorthItems", NewGold(Guid.CreateVersion7(), 16_200_000m, unit: "kg"))
        ), CancellationToken.None);
        Assert.Empty(r.Accepted);
        Assert.Equal(5, r.Rejected.Count(x => x.Reason == "gold_cost_required"));
        Assert.Single(r.Rejected, x => x.Reason == "invalid");
    }

    [Fact]
    public async Task UnitPrice_2Chi_x_8M_Plus_200k_Equals_Total_16_2M()
    {
        await using var db = CreateDb();
        var me = await UserAsync(db, "gc_unit");
        var a = Guid.CreateVersion7();
        var b = Guid.CreateVersion7();
        var c = Guid.CreateVersion7();
        var bad = Guid.CreateVersion7();
        var r = await Sync(db).PushAsync(me, Req(
            ("netWorthItems", NewGold(a, 16_200_000m, mode: "unit", unitPrice: 8_000_000m, priceUnit: "chi", fee: 200_000m)),
            ("netWorthItems", NewGold(b, 16_200_000m)),
            // Cùng món nhưng đơn giá theo lượng (80 triệu/lượng) → quy đổi bằng hệ số khối lượng
            ("netWorthItems", NewGold(c, 16_200_000m, mode: "unit", unitPrice: 80_000_000m, priceUnit: "luong", fee: 200_000m)),
            // Tổng không khớp đơn giá × khối lượng + phí → từ chối
            ("netWorthItems", NewGold(bad, 16_000_000m, mode: "unit", unitPrice: 8_000_000m, priceUnit: "chi", fee: 200_000m))
        ), CancellationToken.None);
        Assert.Equal(3, r.Accepted.Count);
        Assert.Equal("invalid", r.Rejected.Single().Reason);
        var items = await db.NetWorthItems.AsNoTracking().Where(i => i.Id == a || i.Id == b || i.Id == c).ToListAsync();
        Assert.All(items, i => Assert.Equal(16_200_000m, i.CostTotal));
        var byTotal = items.Single(i => i.Id == b);
        Assert.Null(byTotal.CostFee); // tổng hoá đơn đã gồm phí → không lưu phí riêng (không cộng hai lần)
        Assert.Null(byTotal.InitialValue); // không tự điền giá trị định giá từ giá vốn
    }

    [Fact]
    public async Task OldClient_CreatesGoldWithoutCost_And_DoesNotWipeCost()
    {
        await using var db = CreateDb();
        var me = await UserAsync(db, "gc_old");
        var legacy = Guid.CreateVersion7();
        var lot = Guid.CreateVersion7();
        var sync = Sync(db);
        var r = await sync.PushAsync(me, Req(("netWorthItems", OldGold(legacy)), ("netWorthItems", NewGold(lot, 16_200_000m))), CancellationToken.None);
        Assert.Equal(2, r.Accepted.Count);
        Assert.Null((await db.NetWorthItems.AsNoTracking().SingleAsync(i => i.Id == legacy)).CostTotal); // chưa có giá mua ≠ 0

        // App cũ sửa tên lô mới (gói thiếu khoá giá vốn) → giá vốn giữ nguyên
        var edit = await sync.PushAsync(me, Req(("netWorthItems", OldGold(lot, name: "Nhẫn đổi tên", initial: null))), CancellationToken.None);
        Assert.Single(edit.Accepted);
        var saved = await db.NetWorthItems.AsNoTracking().SingleAsync(i => i.Id == lot);
        Assert.Equal("Nhẫn đổi tên", saved.Name);
        Assert.Equal(16_200_000m, saved.CostTotal);
        Assert.Equal(2m, saved.CostQuantity);
        Assert.Equal("chi", saved.CostUnit);

        // Pull trả đủ trường giá vốn cho máy khác
        var pull = await sync.PullAsync(me, null, CancellationToken.None);
        var json = JsonSerializer.Serialize(pull.Changes["netWorthItems"], SyncService.Json);
        Assert.Contains("\"costTotal\":16200000", json);
        Assert.Contains("\"costUnit\":\"chi\"", json);
    }

    [Fact]
    public async Task LegacyGold_CanBeEdited_WithoutCost_And_CostAddedLater()
    {
        await using var db = CreateDb();
        var me = await UserAsync(db, "gc_legacy");
        var legacy = Guid.CreateVersion7();
        var sync = Sync(db);
        await sync.PushAsync(me, Req(("netWorthItems", OldGold(legacy))), CancellationToken.None);
        // App mới sửa ghi chú vàng cũ: không bắt nhập vốn
        var e1 = await sync.PushAsync(me, Req(("netWorthItems", NewGold(legacy, null, qty: null, unit: null, initial: 18_000_000m))), CancellationToken.None);
        Assert.Single(e1.Accepted);
        // Bổ sung giá mua sau
        var e2 = await sync.PushAsync(me, Req(("netWorthItems", NewGold(legacy, 16_200_000m, initial: 18_000_000m))), CancellationToken.None);
        Assert.Single(e2.Accepted);
        Assert.Equal(16_200_000m, (await db.NetWorthItems.AsNoTracking().SingleAsync(i => i.Id == legacy)).CostTotal);
    }

    [Fact]
    public async Task OtherAsset_NoCostRequired_ButTurningIntoGold_RequiresCost()
    {
        await using var db = CreateDb();
        var me = await UserAsync(db, "gc_other");
        var car = Guid.CreateVersion7();
        var sync = Sync(db);
        var r = await sync.PushAsync(me, Req(
            ("netWorthItems", NewGold(car, null, qty: null, unit: null, group: 2, initial: 300_000_000m)),
            // Tài sản không phải vàng không được mang giá vốn vàng
            ("netWorthItems", NewGold(Guid.CreateVersion7(), 16_200_000m, group: 2))
        ), CancellationToken.None);
        Assert.Single(r.Accepted);
        Assert.Equal("invalid", r.Rejected.Single().Reason);

        var toGold = await sync.PushAsync(me, Req(("netWorthItems", NewGold(car, null, qty: null, unit: null, group: 1, initial: 300_000_000m))), CancellationToken.None);
        Assert.Equal("gold_cost_required", toGold.Rejected.Single().Reason);
    }

    [Fact]
    public async Task Revaluation_DoesNotTouchCost()
    {
        await using var db = CreateDb();
        var me = await UserAsync(db, "gc_reval");
        var lot = Guid.CreateVersion7();
        var sync = Sync(db);
        await sync.PushAsync(me, Req(("netWorthItems", NewGold(lot, 16_200_000m))), CancellationToken.None);
        var r = await sync.PushAsync(me, Req(
            ("netWorthValuations", new { id = Guid.CreateVersion7(), itemId = lot, value = 18_000_000m, effectiveDate = Today }),
            ("netWorthValuations", new { id = Guid.CreateVersion7(), itemId = lot, value = 19_000_000m, effectiveDate = Today })
        ), CancellationToken.None);
        Assert.Equal(2, r.Accepted.Count);
        var saved = await db.NetWorthItems.AsNoTracking().SingleAsync(i => i.Id == lot);
        Assert.Equal(16_200_000m, saved.CostTotal);
        Assert.Equal(0, await db.Transactions.CountAsync()); // định giá không tạo thu chi
    }
}
