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
/// Map V4 — đồng bộ chuyến đi ("trips"): chủ sở hữu, phiên bản / xung đột khi hai máy sửa / xoá offline, xoá mềm thắng, gửi lại
/// (retry) không thành xung đột, app cũ thiếu trường, kiểm tra dữ liệu, xoá chuyến đi KHÔNG xoá giao dịch. Dữ liệu giả, CSDL thử riêng.
/// </summary>
public sealed class TripSyncTests : IAsyncLifetime
{
    private readonly string _dbName = $"LHT_TripTest_{Guid.NewGuid():N}";

    private AppDbContext CreateDb()
        => new(new DbContextOptionsBuilder<AppDbContext>()
            .UseSqlServer(TestDb.ConnStr(_dbName))
            .AddInterceptors(new AuditInterceptor(TimeProvider.System))
            .Options);

    private static SyncService Sync(AppDbContext db) => new(db, TimeProvider.System, new NoopRealtime(), new NoopFileStorage());
    private static JsonElement J(object o) => JsonSerializer.SerializeToElement(o, SyncService.Json);
    private static SyncPushRequest Req(params object[] trips) => new(trips.Select(t => new SyncChange("trips", J(t))).ToList());
    private static string Ids(params Guid[] ids) => JsonSerializer.Serialize(ids.Select(i => i.ToString()));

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

    private static object Trip(Guid id, string name, int revision = 0, string? deletedAt = null, string? txIds = null, string? visits = null,
        string start = "2026-11-28", string end = "2026-12-03", decimal? budget = 5_000_000m)
        => new
        {
            id, name, startDate = start, endDate = end, budget, dailyBudget = (decimal?)null, currencyCode = "VND",
            txIdsJson = txIds ?? "[]", excludedIdsJson = "[]", remoteIdsJson = "[]",
            visitsJson = visits ?? "[{\"id\":\"v1\",\"name\":\"Hồ Xuân Hương\",\"lat\":11.94,\"lng\":108.44,\"day\":\"2026-11-29\"}]",
            regionJson = (string?)null, revision, deletedAt,
        };

    private static async Task<Trip> Stored(AppDbContext db, Guid id)
    {
        db.ChangeTracker.Clear();
        return await db.Trips.IgnoreQueryFilters().AsNoTracking().SingleAsync(x => x.Id == id);
    }

    [Fact]
    public async Task Create_PullRoundTrip_OwnerIsolated_OtherUsersIdForbidden()
    {
        await using var db = CreateDb();
        var a = await UserAsync(db, "tr_rt_a");
        var b = await UserAsync(db, "tr_rt_b");
        var id = Guid.CreateVersion7();
        var tx = Guid.CreateVersion7();
        var r = await Sync(db).PushAsync(a, Req(Trip(id, "  Đà Lạt  ", txIds: Ids(tx))), CancellationToken.None);
        Assert.Empty(r.Rejected);

        var pulled = (await Sync(db).PullAsync(a, null, CancellationToken.None)).Changes["trips"].Single();
        Assert.Equal("Đà Lạt", pulled.GetProperty("name").GetString());
        Assert.Equal("2026-11-28", pulled.GetProperty("startDate").GetString());
        Assert.Equal("2026-12-03", pulled.GetProperty("endDate").GetString());
        Assert.Equal(1, pulled.GetProperty("revision").GetInt32());
        Assert.Equal(5_000_000m, pulled.GetProperty("budget").GetDecimal());
        Assert.Contains(tx.ToString(), pulled.GetProperty("txIdsJson").GetString());
        Assert.Equal(a, pulled.GetProperty("userId").GetGuid());
        Assert.False((await Sync(db).PullAsync(b, null, CancellationToken.None)).Changes.ContainsKey("trips"));

        // B chép Id của A: sửa / xoá kể cả gửi revision lớn → forbidden, không ghi gì.
        foreach (var attempt in new[] { Trip(id, "Chiếm", revision: 99), Trip(id, "Đà Lạt", revision: 99, deletedAt: DateTimeOffset.UtcNow.ToString("O")) })
            Assert.Equal("forbidden", (await Sync(db).PushAsync(b, Req(attempt), CancellationToken.None)).Rejected.Single().Reason);
        var s = await Stored(db, id);
        Assert.Equal((a, "Đà Lạt"), (s.UserId, s.Name));
        Assert.Null(s.DeletedAt);
        // Bảng nằm sau "transactions" (chỉ liên kết ID giao dịch).
        var names = SyncService.Entities.Select(e => e.Name).ToList();
        Assert.True(names.IndexOf("trips") > names.IndexOf("transactions"));
    }

    [Fact]
    public async Task TwoDevicesEditOffline_SecondConflicts_RetryNoop_DeleteWins_NoResurrect()
    {
        await using var db = CreateDb();
        var me = await UserAsync(db, "tr_conf");
        var id = Guid.CreateVersion7();
        Assert.Empty((await Sync(db).PushAsync(me, Req(Trip(id, "Đà Lạt")), CancellationToken.None)).Rejected); // 1
        Assert.Empty((await Sync(db).PushAsync(me, Req(Trip(id, "Đà Lạt – cả nhà", revision: 1)), CancellationToken.None)).Rejected); // 2 (máy A)
        Assert.Equal("conflict", (await Sync(db).PushAsync(me, Req(Trip(id, "Đà Lạt 2026", revision: 1)), CancellationToken.None)).Rejected.Single().Reason);
        // Máy A mất phản hồi → gửi lại đúng bản đó: nhận, không tăng phiên bản.
        Assert.Empty((await Sync(db).PushAsync(me, Req(Trip(id, "Đà Lạt – cả nhà", revision: 1)), CancellationToken.None)).Rejected);
        Assert.Equal(2, (await Stored(db, id)).Revision);

        // Máy B (chỉ biết revision 1) xoá → xoá thắng, bia mộ giữ nội dung mới nhất.
        Assert.Empty((await Sync(db).PushAsync(me, Req(Trip(id, "Đà Lạt", revision: 1, deletedAt: DateTimeOffset.UtcNow.ToString("O"))), CancellationToken.None)).Rejected);
        var s = await Stored(db, id);
        Assert.NotNull(s.DeletedAt);
        Assert.Equal("Đà Lạt – cả nhà", s.Name);
        // Máy A sửa tiếp bản cũ → conflict, không hồi sinh; xoá lại → nhận.
        Assert.Equal("conflict", (await Sync(db).PushAsync(me, Req(Trip(id, "Sửa", revision: 2)), CancellationToken.None)).Rejected.Single().Reason);
        Assert.Empty((await Sync(db).PushAsync(me, Req(Trip(id, "Đà Lạt", deletedAt: DateTimeOffset.UtcNow.ToString("O"))), CancellationToken.None)).Rejected);
        Assert.NotNull((await Stored(db, id)).DeletedAt);
        var pulled = (await Sync(db).PullAsync(me, null, CancellationToken.None)).Changes["trips"].Single();
        Assert.NotEqual(JsonValueKind.Null, pulled.GetProperty("deletedAt").ValueKind);
    }

    [Fact]
    public async Task DeleteTrip_KeepsLinkedTransactions()
    {
        await using var db = CreateDb();
        var me = await UserAsync(db, "tr_keep");
        var acc = Guid.CreateVersion7();
        db.Set<Account>().Add(new Account { Id = acc, UserId = me, Name = "Ví", Type = AccountType.Cash, CurrencyCode = "VND" });
        await db.SaveChangesAsync();
        var t1 = Guid.CreateVersion7();
        var t2 = Guid.CreateVersion7();
        var push = await Sync(db).PushAsync(me, new SyncPushRequest([
            new SyncChange("transactions", J(new { id = t1, type = 1, amount = 1_200_000m, currencyCode = "VND", accountId = acc, occurredAt = DateTimeOffset.Parse("2026-11-10T09:00:00+07:00") })),
            new SyncChange("transactions", J(new { id = t2, type = 1, amount = 85_000m, currencyCode = "VND", accountId = acc, occurredAt = DateTimeOffset.Parse("2026-11-29T12:00:00+07:00") })),
        ]), CancellationToken.None);
        Assert.Empty(push.Rejected);
        var id = Guid.CreateVersion7();
        Assert.Empty((await Sync(db).PushAsync(me, Req(Trip(id, "Đà Lạt", txIds: Ids(t1, t2))), CancellationToken.None)).Rejected);
        Assert.Empty((await Sync(db).PushAsync(me, Req(Trip(id, "Đà Lạt", revision: 1, txIds: Ids(t1, t2), deletedAt: DateTimeOffset.UtcNow.ToString("O"))), CancellationToken.None)).Rejected);
        db.ChangeTracker.Clear();
        var live = await db.Transactions.AsNoTracking().Where(t => t.Id == t1 || t.Id == t2).ToListAsync();
        Assert.Equal(2, live.Count);
        Assert.All(live, t => Assert.Null(t.DeletedAt));
    }

    [Fact]
    public async Task OldClient_MissingFieldsPreserved_MissingRevisionConflicts()
    {
        await using var db = CreateDb();
        var me = await UserAsync(db, "tr_old");
        var id = Guid.CreateVersion7();
        var tx = Guid.CreateVersion7();
        Assert.Empty((await Sync(db).PushAsync(me, Req(Trip(id, "Huế", txIds: Ids(tx))), CancellationToken.None)).Rejected);
        Assert.Equal("conflict", (await Sync(db).PushAsync(me, new SyncPushRequest([new SyncChange("trips", J(new { id, name = "Ghi đè mù", startDate = "2026-11-28", endDate = "2026-12-03" }))]), CancellationToken.None)).Rejected.Single().Reason);
        // Bản sau bỏ bớt trường → giữ giá trị đang lưu.
        Assert.Empty((await Sync(db).PushAsync(me, new SyncPushRequest([new SyncChange("trips", J(new { id, name = "Huế 2026", revision = 1 }))]), CancellationToken.None)).Rejected);
        var s = await Stored(db, id);
        Assert.Equal("Huế 2026", s.Name);
        Assert.Equal(new DateOnly(2026, 11, 28), s.StartDate);
        Assert.Equal(5_000_000m, s.Budget);
        Assert.Contains(tx.ToString(), s.TxIdsJson);
        Assert.Contains("Hồ Xuân Hương", s.VisitsJson);
    }

    [Fact]
    public async Task Validation()
    {
        await using var db = CreateDb();
        var me = await UserAsync(db, "tr_val");
        string Reject(SyncPushResponse r) => r.Rejected.Single().Reason;
        async Task<string> Push(object t) => Reject(await Sync(db).PushAsync(me, Req(t), CancellationToken.None));
        var g = Guid.CreateVersion7();
        Assert.Equal("invalid", await Push(Trip(Guid.CreateVersion7(), "  ")));
        Assert.Equal("invalid", await Push(Trip(Guid.CreateVersion7(), "Ngược", start: "2026-12-05", end: "2026-12-01")));
        Assert.Equal("invalid", await Push(Trip(Guid.CreateVersion7(), "Quá dài", start: "2025-01-01", end: "2026-06-01")));
        Assert.Equal("invalid", await Push(Trip(Guid.CreateVersion7(), "Âm", budget: -1m)));
        Assert.Equal("invalid", await Push(Trip(Guid.CreateVersion7(), "ID trùng", txIds: Ids(g, g))));
        Assert.Equal("invalid", await Push(Trip(Guid.CreateVersion7(), "ID hỏng", txIds: "[\"abc\"]")));
        Assert.Equal("invalid", await Push(Trip(Guid.CreateVersion7(), "Quá nhiều", txIds: Ids([.. Enumerable.Range(0, SyncService.MaxTripIds + 1).Select(_ => Guid.CreateVersion7())]))));
        Assert.Equal("invalid", await Push(Trip(Guid.CreateVersion7(), "Ghé lỗi", visits: "[{\"id\":\"v\",\"name\":\"X\",\"lat\":0,\"lng\":0}]")));
        Assert.Equal("invalid", await Push(Trip(Guid.CreateVersion7(), "Ghé nửa", visits: "[{\"id\":\"v\",\"name\":\"X\",\"lat\":11.9}]")));
        Assert.Equal("invalid", await Push(Trip(Guid.CreateVersion7(), "Ghé trùng", visits: "[{\"id\":\"v\",\"name\":\"X\"},{\"id\":\"v\",\"name\":\"Y\"}]")));
        Assert.Equal("invalid", await Push(Trip(Guid.CreateVersion7(), "Ngày hỏng", visits: "[{\"id\":\"v\",\"name\":\"X\",\"day\":\"29/11\"}]")));
        // Ngân sách 0 → không đặt; nơi ghé chỉ có tên hợp lệ.
        var ok = Guid.CreateVersion7();
        Assert.Empty((await Sync(db).PushAsync(me, Req(Trip(ok, "Chỉ tên", budget: 0m, visits: "[{\"id\":\"v\",\"name\":\"Chợ đêm\"}]")), CancellationToken.None)).Rejected);
        Assert.Null((await Stored(db, ok)).Budget);
    }
}
