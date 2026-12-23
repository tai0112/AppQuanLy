using System.Text.Json;
using LHT.Application.Features;
using LHT.Application.Features.Sync;
using LHT.Domain.Entities;
using LHT.Infrastructure.Persistence;
using Microsoft.EntityFrameworkCore;
using Xunit;

namespace LHT.Tests;

/// <summary>
/// Map V2b — đồng bộ nơi quen + mẫu ghi nhanh ("favoritePlaces"): chủ sở hữu, phiên bản / xung đột khi hai máy sửa / xoá offline,
/// xoá mềm thắng, gửi lại (retry) không thành xung đột, app cũ / bản cũ thiếu trường, kiểm tra dữ liệu. Dữ liệu giả, CSDL thử riêng.
/// </summary>
public sealed class FavoritePlaceSyncTests : IAsyncLifetime
{
    private readonly string _dbName = $"LHT_PlaceTest_{Guid.NewGuid():N}";

    private AppDbContext CreateDb()
        => new(new DbContextOptionsBuilder<AppDbContext>()
            .UseSqlServer(TestDb.ConnStr(_dbName))
            .AddInterceptors(new AuditInterceptor(TimeProvider.System))
            .Options);

    private static SyncService Sync(AppDbContext db) => new(db, TimeProvider.System, new NoopRealtime(), new NoopFileStorage());
    private static JsonElement J(object o) => JsonSerializer.SerializeToElement(o, SyncService.Json);
    private static SyncPushRequest Req(params object[] places) => new(places.Select(p => new SyncChange("favoritePlaces", J(p))).ToList());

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
        var me = Guid.CreateVersion7();
        db.Users.Add(new User { Id = me, Email = $"{tag}@test.local", Username = tag, PasswordHash = "x", DisplayName = tag });
        await db.SaveChangesAsync();
        return me;
    }

    private static string Templates(params (string Id, decimal Amount)[] t)
        => JsonSerializer.Serialize(t.Select(x => new { id = x.Id, amount = x.Amount, currencyCode = "VND", label = "Mẫu " + x.Id }));

    private static object Place(Guid id, string name, int revision = 0, string? deletedAt = null, string? templates = null, double? lat = 21.0285, double? lng = 105.8542,
        Guid? categoryId = null)
        => new
        {
            id, name, lat, lng, radiusM = 50, icon = "local_cafe", color = 0xFF1B8A3AL, categoryId, sensitive = false, starred = true,
            aliasesJson = "[\"Quán cũ\"]", templatesJson = templates ?? Templates(("t1", 35000m)), revision, deletedAt,
        };

    private static async Task<FavoritePlace> Stored(AppDbContext db, Guid id)
    {
        db.ChangeTracker.Clear();
        return await db.FavoritePlaces.IgnoreQueryFilters().AsNoTracking().SingleAsync(x => x.Id == id);
    }

    [Fact]
    public async Task Create_PullRoundTrip_OwnerIsolated()
    {
        await using var db = CreateDb();
        var a = await UserAsync(db, "pl_rt_a");
        var b = await UserAsync(db, "pl_rt_b");
        var id = Guid.CreateVersion7();
        var r = await Sync(db).PushAsync(a, Req(Place(id, "  Cà phê Thử  ")), CancellationToken.None);
        Assert.Empty(r.Rejected);
        Assert.Contains(id, r.Accepted);

        var pulled = (await Sync(db).PullAsync(a, null, CancellationToken.None)).Changes["favoritePlaces"].Single();
        Assert.Equal("Cà phê Thử", pulled.GetProperty("name").GetString());
        Assert.Equal(1, pulled.GetProperty("revision").GetInt32());
        Assert.Equal(21.0285, pulled.GetProperty("lat").GetDouble());
        Assert.Equal(0xFF1B8A3AL, pulled.GetProperty("color").GetInt64());
        Assert.Equal(a, pulled.GetProperty("userId").GetGuid());
        var tpl = JsonDocument.Parse(pulled.GetProperty("templatesJson").GetString()!).RootElement;
        Assert.Equal(35000m, tpl[0].GetProperty("amount").GetDecimal());
        // Người khác không kéo được
        Assert.False((await Sync(db).PullAsync(b, null, CancellationToken.None)).Changes.ContainsKey("favoritePlaces"));
    }

    [Fact]
    public async Task OtherUsersPlaceId_Forbidden_NotOverwritten()
    {
        await using var db = CreateDb();
        var a = await UserAsync(db, "pl_own_a");
        var b = await UserAsync(db, "pl_own_b");
        var id = Guid.CreateVersion7();
        Assert.Empty((await Sync(db).PushAsync(a, Req(Place(id, "Nhà A")), CancellationToken.None)).Rejected);
        // B đoán / chép Id của A: sửa, xoá, kể cả gửi revision rất lớn → đều bị từ chối
        foreach (var attempt in new[] { Place(id, "Chiếm", revision: 99), Place(id, "Nhà A", revision: 99, deletedAt: DateTimeOffset.UtcNow.ToString("O")) })
        {
            var r = await Sync(db).PushAsync(b, Req(attempt), CancellationToken.None);
            Assert.Equal("forbidden", r.Rejected.Single().Reason);
        }
        var s = await Stored(db, id);
        Assert.Equal(a, s.UserId);
        Assert.Equal("Nhà A", s.Name);
        Assert.Null(s.DeletedAt);
    }

    [Fact]
    public async Task TwoDevicesRenameOffline_FirstWins_SecondGetsConflict_RetryIsNoop()
    {
        await using var db = CreateDb();
        var me = await UserAsync(db, "pl_ren");
        var id = Guid.CreateVersion7();
        Assert.Empty((await Sync(db).PushAsync(me, Req(Place(id, "Quán A")), CancellationToken.None)).Rejected); // revision 1
        // Cả hai máy đã kéo revision 1, cùng đổi tên lúc offline.
        var devA = await Sync(db).PushAsync(me, Req(Place(id, "Quán A – cơ sở 1", revision: 1)), CancellationToken.None);
        Assert.Empty(devA.Rejected);
        var devB = await Sync(db).PushAsync(me, Req(Place(id, "Quán A (Hồ Gươm)", revision: 1)), CancellationToken.None);
        Assert.Equal("conflict", devB.Rejected.Single().Reason);
        var s = await Stored(db, id);
        Assert.Equal("Quán A – cơ sở 1", s.Name);
        Assert.Equal(2, s.Revision);
        // Máy A mất phản hồi → gửi lại đúng bản đó (revision 1): nhận, không tăng phiên bản, không xung đột.
        var retry = await Sync(db).PushAsync(me, Req(Place(id, "Quán A – cơ sở 1", revision: 1)), CancellationToken.None);
        Assert.Empty(retry.Rejected);
        Assert.Equal(2, (await Stored(db, id)).Revision);
        // Máy B kéo bản mới (revision 2) rồi sửa tiếp → nhận.
        Assert.Empty((await Sync(db).PushAsync(me, Req(Place(id, "Quán A (Hồ Gươm)", revision: 2)), CancellationToken.None)).Rejected);
        Assert.Equal(("Quán A (Hồ Gươm)", 3), ((await Stored(db, id)).Name, (await Stored(db, id)).Revision));
    }

    [Fact]
    public async Task DeleteOnOtherDevice_DeleteWins_StaleEditConflict_UndeleteNeedsFreshRevision()
    {
        await using var db = CreateDb();
        var me = await UserAsync(db, "pl_del");
        var id = Guid.CreateVersion7();
        Assert.Empty((await Sync(db).PushAsync(me, Req(Place(id, "Quán B")), CancellationToken.None)).Rejected); // 1
        Assert.Empty((await Sync(db).PushAsync(me, Req(Place(id, "Quán B mới", revision: 1)), CancellationToken.None)).Rejected); // 2 (máy A đổi tên)
        // Máy B (chỉ biết revision 1) xoá → xoá thắng, nhưng bia mộ giữ nội dung mới nhất.
        var del = await Sync(db).PushAsync(me, Req(Place(id, "Quán B", revision: 1, deletedAt: DateTimeOffset.UtcNow.ToString("O"))), CancellationToken.None);
        Assert.Empty(del.Rejected);
        var s = await Stored(db, id);
        Assert.NotNull(s.DeletedAt);
        Assert.Equal("Quán B mới", s.Name);
        Assert.Equal(3, s.Revision);
        // Máy A sửa tiếp bản cũ (revision 2) → không hồi sinh.
        Assert.Equal("conflict", (await Sync(db).PushAsync(me, Req(Place(id, "Quán B sửa", revision: 2)), CancellationToken.None)).Rejected.Single().Reason);
        Assert.NotNull((await Stored(db, id)).DeletedAt);
        // Xoá lại (máy khác cũng xoá) → nhận, không đổi.
        Assert.Empty((await Sync(db).PushAsync(me, Req(Place(id, "Quán B", revision: 0, deletedAt: DateTimeOffset.UtcNow.ToString("O"))), CancellationToken.None)).Rejected);
        Assert.Equal(3, (await Stored(db, id)).Revision);
        // Khôi phục khi đã thấy dấu xoá (revision 3) → nhận.
        Assert.Empty((await Sync(db).PushAsync(me, Req(Place(id, "Quán B khôi phục", revision: 3)), CancellationToken.None)).Rejected);
        Assert.Null((await Stored(db, id)).DeletedAt);
        // Tạo rồi xoá ngay khi offline (máy chủ chưa từng thấy) → lưu bia mộ, không lỗi.
        var ghost = Guid.CreateVersion7();
        Assert.Empty((await Sync(db).PushAsync(me, Req(Place(ghost, "Tạm", deletedAt: DateTimeOffset.UtcNow.ToString("O"))), CancellationToken.None)).Rejected);
        Assert.NotNull((await Stored(db, ghost)).DeletedAt);
        // Kéo về có cả dấu xoá để máy khác xoá theo
        var pulled = (await Sync(db).PullAsync(me, null, CancellationToken.None)).Changes["favoritePlaces"];
        Assert.Contains(pulled, x => x.GetProperty("id").GetGuid() == ghost && x.GetProperty("deletedAt").ValueKind != JsonValueKind.Null);
    }

    [Fact]
    public async Task StaleOrOldClient_MissingRevisionConflicts_MissingFieldsPreserved()
    {
        await using var db = CreateDb();
        var me = await UserAsync(db, "pl_old");
        var id = Guid.CreateVersion7();
        Assert.Empty((await Sync(db).PushAsync(me, Req(Place(id, "Quán C", templates: Templates(("t1", 35000m), ("t2", 45000m)))), CancellationToken.None)).Rejected);
        Assert.Empty((await Sync(db).PushAsync(me, Req(Place(id, "Quán C2", revision: 1)), CancellationToken.None)).Rejected); // 2
        // Bản thiếu "revision" (coi là 0) trên nơi đã sửa → conflict, không ghi đè.
        var stale = await Sync(db).PushAsync(me, new SyncPushRequest([new SyncChange("favoritePlaces", J(new { id, name = "Ghi đè mù" }))]), CancellationToken.None);
        Assert.Equal("conflict", stale.Rejected.Single().Reason);
        // Bản mới nhưng thiếu trường (bản app sau có thể bỏ / chưa có) → giữ giá trị đang lưu, không xoá mẫu / toạ độ.
        Assert.Empty((await Sync(db).PushAsync(me, new SyncPushRequest([new SyncChange("favoritePlaces", J(new { id, name = "Quán C3", revision = 2 }))]), CancellationToken.None)).Rejected);
        var s = await Stored(db, id);
        Assert.Equal("Quán C3", s.Name);
        Assert.Equal(21.0285, s.Lat);
        Assert.True(s.Starred);
        Assert.Equal(1, JsonDocument.Parse(s.TemplatesJson).RootElement.GetArrayLength()); // bản revision 1 chỉ còn 1 mẫu
        Assert.Contains("Quán cũ", s.AliasesJson);
        // Bảng nằm sau "categories" trong thứ tự đồng bộ (danh mục mặc định tạo offline đến trước).
        var names = SyncService.Entities.Select(e => e.Name).ToList();
        Assert.True(names.IndexOf("favoritePlaces") > names.IndexOf("categories"));
    }

    [Fact]
    public async Task Validation_TemplatesCoordsRadiusCategory()
    {
        await using var db = CreateDb();
        var me = await UserAsync(db, "pl_val");
        var other = await UserAsync(db, "pl_val_o");
        var otherCat = Guid.CreateVersion7();
        var myCat = Guid.CreateVersion7();
        Assert.Empty((await Sync(db).PushAsync(other, new SyncPushRequest([new SyncChange("categories", J(new { id = otherCat, name = "Của người khác", type = 1 }))]), CancellationToken.None)).Rejected);
        Assert.Empty((await Sync(db).PushAsync(me, new SyncPushRequest([new SyncChange("categories", J(new { id = myCat, name = "Cà phê", type = 1 }))]), CancellationToken.None)).Rejected);

        string Reject(SyncPushResponse r) => r.Rejected.Single().Reason;
        // > 3 mẫu, mẫu số tiền 0, id trùng, JSON hỏng → invalid
        Assert.Equal("invalid", Reject(await Sync(db).PushAsync(me, Req(Place(Guid.CreateVersion7(), "Q", templates: Templates(("a", 1), ("b", 2), ("c", 3), ("d", 4)))), CancellationToken.None)));
        Assert.Equal("invalid", Reject(await Sync(db).PushAsync(me, Req(Place(Guid.CreateVersion7(), "Q", templates: Templates(("a", 0)))), CancellationToken.None)));
        Assert.Equal("invalid", Reject(await Sync(db).PushAsync(me, Req(Place(Guid.CreateVersion7(), "Q", templates: Templates(("a", 1), ("a", 2)))), CancellationToken.None)));
        Assert.Equal("invalid", Reject(await Sync(db).PushAsync(me, Req(Place(Guid.CreateVersion7(), "Q", templates: "{bad")), CancellationToken.None)));
        // Tên rỗng, toạ độ ngoài phạm vi / thiếu một trục → invalid
        Assert.Equal("invalid", Reject(await Sync(db).PushAsync(me, Req(Place(Guid.CreateVersion7(), "   ")), CancellationToken.None)));
        Assert.Equal("invalid", Reject(await Sync(db).PushAsync(me, Req(Place(Guid.CreateVersion7(), "Q", lat: 95)), CancellationToken.None)));
        Assert.Equal("invalid", Reject(await Sync(db).PushAsync(me, Req(Place(Guid.CreateVersion7(), "Q", lng: null)), CancellationToken.None)));

        // (0,0) → bỏ toạ độ; danh mục của người khác → bỏ; danh mục của mình → giữ; bán kính kẹp.
        var z = Guid.CreateVersion7();
        var mine = Guid.CreateVersion7();
        var r = await Sync(db).PushAsync(me, new SyncPushRequest([
            new SyncChange("favoritePlaces", J(new { id = z, name = "Lỗi GPS", lat = 0.0, lng = 0.0, radiusM = 5000, categoryId = otherCat, templatesJson = "[]", aliasesJson = "[]" })),
            new SyncChange("favoritePlaces", J(new { id = mine, name = "Chỉ tên", radiusM = 1, categoryId = myCat })),
        ]), CancellationToken.None);
        Assert.Empty(r.Rejected);
        var sz = await Stored(db, z);
        Assert.Null(sz.Lat);
        Assert.Null(sz.CategoryId);
        Assert.Equal(300, sz.RadiusM);
        var sm = await Stored(db, mine);
        Assert.Equal(myCat, sm.CategoryId);
        Assert.Equal(20, sm.RadiusM);
        Assert.Equal("[]", sm.TemplatesJson);
    }
}
