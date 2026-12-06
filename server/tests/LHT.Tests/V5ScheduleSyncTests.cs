using System.Text.Json;
using LHT.Application.Features;
using LHT.Application.Features.Sync;
using LHT.Domain.Entities;
using LHT.Infrastructure.Persistence;
using Microsoft.EntityFrameworkCore;
using Xunit;

namespace LHT.Tests;

/// <summary>Lịch trình 24 giờ (ER18–ER22): timestamp ngoài giờ ưu tiên / qua đêm giữ nguyên qua sync (SC40),
/// hoạt động qua đêm có lệch ngày kết thúc, client cũ không làm mất trường mới (SC42).</summary>
public sealed class V5ScheduleSyncTests : IAsyncLifetime
{
    private readonly string _dbName = $"LHT_V5Schedule_{Guid.NewGuid():N}";

    private AppDbContext CreateDb()
        => new(new DbContextOptionsBuilder<AppDbContext>()
            .UseSqlServer(TestDb.ConnStr(_dbName))
            .AddInterceptors(new AuditInterceptor(TimeProvider.System))
            .Options);

    private static SyncService Sync(AppDbContext db) => new(db, TimeProvider.System, new NoopRealtime(), new NoopFileStorage());
    private static JsonElement J(object o) => JsonSerializer.SerializeToElement(o, SyncService.Json);
    private static SyncPushRequest Req(string entity, params object[] rows) => new(rows.Select(r => new SyncChange(entity, J(r))).ToList());

    private static readonly TimeSpan Vn = TimeSpan.FromHours(7);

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

    private static Dictionary<string, object?> Ev(Guid id, DateTimeOffset start, DateTimeOffset? end) => new()
    {
        ["id"] = id,
        ["title"] = "Ca đêm",
        ["startAt"] = start,
        ["endAt"] = end,
        ["isAllDay"] = false,
        ["kind"] = 99,
    };

    private static Dictionary<string, object?> Item(Guid id, Guid eventId, string start, string? end, int? offset)
    {
        var d = new Dictionary<string, object?>
        {
            ["id"] = id,
            ["eventId"] = eventId,
            ["occurrenceDate"] = "2026-12-06",
            ["startTime"] = start,
            ["endTime"] = end,
            ["title"] = "Trực",
            ["isDone"] = false,
            ["sortOrder"] = 0,
        };
        if (offset is not null) d["endDayOffset"] = offset;
        return d;
    }

    [Fact]
    public async Task SC40_EventTimestampsOutsidePriorityHours_RoundTripUnchanged()
    {
        await using var db = CreateDb();
        var me = await UserAsync(db, "v5sch_ts");
        var sync = Sync(db);
        var cases = new (DateTimeOffset s, DateTimeOffset? e)[]
        {
            (new(2026, 12, 6, 2, 0, 0, Vn), new(2026, 12, 6, 3, 0, 0, Vn)), // 02:00
            (new(2026, 12, 6, 0, 0, 0, Vn), new(2026, 12, 6, 0, 30, 0, Vn)), // 00:00
            (new(2026, 12, 6, 23, 59, 0, Vn), new(2026, 12, 7, 0, 0, 0, Vn)), // 23:59 → 00:00 hôm sau
            (new(2026, 12, 6, 23, 0, 0, Vn), new(2026, 12, 7, 2, 0, 0, Vn)), // qua đêm 3 giờ
            (new(2026, 12, 31, 23, 30, 0, Vn), new(2027, 1, 1, 1, 0, 0, Vn)), // qua năm
        };
        var ids = cases.Select(_ => Guid.CreateVersion7()).ToList();
        var r = await sync.PushAsync(me, Req("events", cases.Select((c, i) => (object)Ev(ids[i], c.s, c.e)).ToArray()), CancellationToken.None);
        Assert.Equal(cases.Length, r.Accepted.Count);

        var pulled = (await sync.PullAsync(me, null, CancellationToken.None)).Changes["events"];
        for (var i = 0; i < cases.Length; i++)
        {
            var row = pulled.Single(x => x.GetProperty("id").GetGuid() == ids[i]);
            Assert.Equal(cases[i].s, row.GetProperty("startAt").GetDateTimeOffset());
            Assert.Equal(cases[i].e, row.GetProperty("endAt").GetDateTimeOffset());
            Assert.Equal(cases[i].e!.Value - cases[i].s, row.GetProperty("endAt").GetDateTimeOffset() - row.GetProperty("startAt").GetDateTimeOffset());
        }
    }

    [Fact]
    public async Task SC28_SC42_OvernightItemOffset_RoundTrip_OldClientKeepsOffset_InvalidRejected()
    {
        await using var db = CreateDb();
        var me = await UserAsync(db, "v5sch_item");
        var sync = Sync(db);
        var ev = Guid.CreateVersion7();
        Assert.Single((await sync.PushAsync(me, Req("events", Ev(ev, new(2026, 12, 6, 22, 0, 0, Vn), new(2026, 12, 7, 3, 0, 0, Vn))), CancellationToken.None)).Accepted);

        // App mới: 23:00 → 02:00 hôm sau
        var it = Guid.CreateVersion7();
        Assert.Single((await sync.PushAsync(me, Req("eventItems", Item(it, ev, "23:00:00", "02:00:00", 1)), CancellationToken.None)).Accepted);
        var row = (await sync.PullAsync(me, null, CancellationToken.None)).Changes["eventItems"].Single();
        Assert.Equal(1, row.GetProperty("endDayOffset").GetInt32());
        Assert.Equal("02:00:00", row.GetProperty("endTime").GetString());

        // App cũ (không biết endDayOffset) sửa tên → giữ lệch ngày, không mất hoạt động qua đêm
        var old = Item(it, ev, "23:00:00", "02:00:00", null);
        old["title"] = "Trực đêm";
        Assert.Single((await sync.PushAsync(me, Req("eventItems", old), CancellationToken.None)).Accepted);
        var saved = await db.EventItems.AsNoTracking().SingleAsync(x => x.Id == it);
        Assert.Equal("Trực đêm", saved.Title);
        Assert.Equal(1, saved.EndDayOffset);

        // App mới chủ ý đưa về cùng ngày
        Assert.Single((await sync.PushAsync(me, Req("eventItems", Item(it, ev, "23:00:00", "23:30:00", 0)), CancellationToken.None)).Accepted);
        Assert.Equal(0, (await db.EventItems.AsNoTracking().SingleAsync(x => x.Id == it)).EndDayOffset);

        // Hoạt động cũ (tạo trước bản này) mặc định 0
        var legacy = Guid.CreateVersion7();
        Assert.Single((await sync.PushAsync(me, Req("eventItems", Item(legacy, ev, "02:00:00", "03:00:00", null)), CancellationToken.None)).Accepted);
        Assert.Equal(0, (await db.EventItems.AsNoTracking().SingleAsync(x => x.Id == legacy)).EndDayOffset);

        // Lệch ngày ngoài phạm vi → từ chối
        var bad = await sync.PushAsync(me, Req("eventItems", Item(Guid.CreateVersion7(), ev, "23:00:00", "01:00:00", 9), Item(Guid.CreateVersion7(), ev, "23:00:00", "01:00:00", -1)), CancellationToken.None);
        Assert.Equal(2, bad.Rejected.Count);
        Assert.All(bad.Rejected, x => Assert.Equal("invalid", x.Reason));
    }
}
