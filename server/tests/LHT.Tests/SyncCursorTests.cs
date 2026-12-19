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
/// Cursor /sync/pull theo thứ tự COMMIT (rowversion + MIN_ACTIVE_ROWVERSION) trên SQL Server thật:
/// giao dịch ghi trước nhưng commit sau một lượt pull vẫn được kéo ở lượt kế tiếp (mốc giờ đơn thuần làm mất bản ghi này),
/// xoá mềm, ghi ngoài SyncService (SQL trực tiếp không đổi UpdatedAt), quyền lịch trình mới cấp, cursor không hợp lệ, app cũ.
/// </summary>
public sealed class SyncCursorTests : IAsyncLifetime
{
    private readonly string _dbName = $"LHT_Cursor_{Guid.NewGuid():N}";

    private AppDbContext CreateDb()
        => new(new DbContextOptionsBuilder<AppDbContext>()
            .UseSqlServer(TestDb.ConnStr(_dbName))
            .AddInterceptors(new AuditInterceptor(TimeProvider.System))
            .Options);

    private static SyncService Sync(AppDbContext db) => new(db, TimeProvider.System, new NoopRealtime(), new NoopFileStorage());
    private static JsonElement J(object o) => JsonSerializer.SerializeToElement(o, SyncService.Json);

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

    private async Task<Guid> UserAsync(string tag)
    {
        await using var db = CreateDb();
        var id = Guid.CreateVersion7();
        db.Users.Add(new User { Id = id, Email = $"{tag}@cursor.local", Username = $"cur_{tag}", PasswordHash = "x", DisplayName = tag });
        await db.SaveChangesAsync();
        return id;
    }

    private async Task<SyncPullResponse> PullAsync(Guid me, string? cursor = null, DateTimeOffset? since = null)
    {
        await using var db = CreateDb();
        return await Sync(db).PullAsync(me, since, CancellationToken.None, cursor);
    }

    private static IEnumerable<Guid> Ids(SyncPullResponse r, string entity) =>
        r.Changes.TryGetValue(entity, out var list) ? list.Select(x => x.GetProperty("id").GetGuid()) : [];

    private static Category NewCategory(Guid me, string name) =>
        new() { Id = Guid.CreateVersion7(), UserId = me, Name = name, Type = CategoryType.Expense };

    [Fact]
    public async Task Late_commit_is_pulled_on_next_cursor_pull_but_pure_timestamp_would_miss_it()
    {
        var me = await UserAsync("late");
        var c0 = (await PullAsync(me)).Cursor;
        Assert.NotNull(c0);

        // Kết nối A: ghi (SaveChanges gán UpdatedAt) nhưng CHƯA commit
        await using var a = CreateDb();
        await using var tx = await a.Database.BeginTransactionAsync();
        var late = NewCategory(me, "Commit muộn");
        a.Add(late);
        await a.SaveChangesAsync();

        // Kết nối B pull trong lúc A chưa commit (có thể bị khoá dòng chặn tới khi A commit — kết quả vẫn phải đúng)
        var first = Task.Run(() => PullAsync(me, c0));
        await Task.Delay(800);
        await tx.CommitAsync();
        var r1 = await first;
        Assert.DoesNotContain(late.Id, Ids(r1, "categories")); // chưa commit lúc chốt mốc → không thuộc lượt này

        // UpdatedAt của bản ghi NHỎ hơn mốc giờ lượt 1 đã trả → pull theo since = ServerTime (không lùi) sẽ bỏ sót vĩnh viễn
        Assert.True(late.UpdatedAt < r1.ServerTime);

        var r2 = await PullAsync(me, r1.Cursor);
        Assert.Contains(late.Id, Ids(r2, "categories"));
        var r3 = await PullAsync(me, r2.Cursor);
        Assert.DoesNotContain(late.Id, Ids(r3, "categories")); // đã qua → không lặp lại
        Assert.False(r2.Reset);
    }

    [Fact]
    public async Task Soft_delete_and_direct_sql_update_without_UpdatedAt_are_pulled()
    {
        var me = await UserAsync("del");
        var (keep, gone) = (NewCategory(me, "Giữ"), NewCategory(me, "Xoá"));
        await using (var db = CreateDb())
        {
            db.AddRange(keep, gone);
            await db.SaveChangesAsync();
        }
        var c = (await PullAsync(me)).Cursor;

        await using (var db = CreateDb())
        {
            db.Remove(await db.Set<Category>().SingleAsync(x => x.Id == gone.Id)); // interceptor → xoá mềm
            await db.SaveChangesAsync();
            // Worker / SQL trực tiếp: không qua interceptor, UpdatedAt không đổi
            await db.Set<Category>().Where(x => x.Id == keep.Id).ExecuteUpdateAsync(s => s.SetProperty(x => x.Name, "Đổi bằng SQL"));
        }

        var r = await PullAsync(me, c);
        var cats = r.Changes["categories"].ToDictionary(x => x.GetProperty("id").GetGuid());
        Assert.True(cats[gone.Id].GetProperty("deletedAt").ValueKind != JsonValueKind.Null);
        Assert.Equal("Đổi bằng SQL", cats[keep.Id].GetProperty("name").GetString());
    }

    [Fact]
    public async Task Many_rows_committed_together_all_pulled_once()
    {
        var me = await UserAsync("bulk");
        var c = (await PullAsync(me)).Cursor;
        var ids = new List<Guid>();
        await using (var db = CreateDb())
        {
            for (var i = 0; i < 250; i++)
            {
                var x = NewCategory(me, $"C{i}");
                ids.Add(x.Id);
                db.Add(x);
            }
            await db.SaveChangesAsync(); // cùng một UpdatedAt
        }
        var r = await PullAsync(me, c);
        Assert.Equal(ids.Order(), Ids(r, "categories").Order());
        Assert.Empty(Ids(await PullAsync(me, r.Cursor), "categories"));
    }

    [Fact]
    public async Task Newly_granted_shared_event_brings_its_older_items()
    {
        var owner = await UserAsync("owner");
        var guest = await UserAsync("guest");
        var ev = Guid.CreateVersion7();
        var item = Guid.CreateVersion7();
        await using (var db = CreateDb())
        {
            var res = await Sync(db).PushAsync(owner, new SyncPushRequest([
                new("events", J(new { id = ev, title = "Đà Lạt", startAt = DateTimeOffset.UtcNow, endAt = DateTimeOffset.UtcNow.AddDays(2) })),
                new("eventItems", J(new { id = item, eventId = ev, title = "Ăn sáng", dayIndex = 0 })),
            ]), CancellationToken.None);
            Assert.Empty(res.Rejected);
        }
        var c = (await PullAsync(guest)).Cursor; // khách chưa thấy gì

        // Chủ mời khách (bản ghi tham gia mới); lịch trình + hoạt động cũ hơn cursor của khách
        await using (var db = CreateDb())
        {
            db.Add(new EventParticipant { Id = Guid.CreateVersion7(), EventId = ev, ParticipantUserId = guest, Status = ParticipantStatus.Accepted, Role = MemberRole.Editor });
            await db.SaveChangesAsync();
        }
        var r = await PullAsync(guest, c);
        Assert.Contains(ev, Ids(r, "events"));
        Assert.Contains(item, Ids(r, "eventItems"));
        Assert.Single(Ids(r, "eventParticipants"));
    }

    [Fact]
    public async Task Cursor_ahead_of_database_returns_full_snapshot_with_reset()
    {
        var me = await UserAsync("reset");
        var cat = NewCategory(me, "Có sẵn");
        await using (var db = CreateDb())
        {
            db.Add(cat);
            await db.SaveChangesAsync();
        }
        var r = await PullAsync(me, SyncService.FormatCursor(long.MaxValue - 1));
        Assert.True(r.Reset);
        Assert.Contains(cat.Id, Ids(r, "categories"));
        Assert.NotNull(r.Cursor);
    }

    [Fact]
    public async Task Legacy_since_still_works_and_overlaps_recent_writes()
    {
        var me = await UserAsync("legacy");
        var r0 = await PullAsync(me);
        var cat = NewCategory(me, "Cũ");
        await using (var db = CreateDb())
        {
            db.Add(cat);
            await db.SaveChangesAsync();
        }
        // App cũ: since = ServerTime lượt trước → vẫn nhận; gửi since sau thời điểm ghi vài giây vẫn nhận nhờ khoảng lùi
        Assert.Contains(cat.Id, Ids(await PullAsync(me, since: r0.ServerTime), "categories"));
        Assert.Contains(cat.Id, Ids(await PullAsync(me, since: cat.UpdatedAt.AddSeconds(5)), "categories"));
        Assert.DoesNotContain(cat.Id, Ids(await PullAsync(me, since: cat.UpdatedAt + SyncService.LegacySinceOverlap + TimeSpan.FromSeconds(1)), "categories"));
    }

    [Theory]
    [InlineData(null)]
    [InlineData("")]
    [InlineData("rv1:-5")]
    [InlineData("rv1:abc")]
    [InlineData("xyz")]
    public void Invalid_cursor_is_ignored(string? cursor) => Assert.Null(SyncService.ParseCursor(cursor));

    // ------------------------------------------------------------------ Đợt 1: biên since của app cũ

    [Fact]
    public void Legacy_since_floor_clamps_at_min_value_and_normalizes_utc()
    {
        Assert.Equal(DateTimeOffset.MinValue, SyncService.LegacySinceFloor(DateTimeOffset.MinValue));
        Assert.Equal(DateTimeOffset.MinValue, SyncService.LegacySinceFloor(DateTimeOffset.MinValue.AddSeconds(10))); // sát biên
        Assert.Equal(DateTimeOffset.MinValue, SyncService.LegacySinceFloor(DateTimeOffset.MinValue + SyncService.LegacySinceOverlap));
        Assert.Equal(DateTimeOffset.MinValue.AddTicks(1), SyncService.LegacySinceFloor(DateTimeOffset.MinValue + SyncService.LegacySinceOverlap + TimeSpan.FromTicks(1)));
        var vn = new DateTimeOffset(2026, 12, 1, 7, 0, 30, TimeSpan.FromHours(7));
        var floor = SyncService.LegacySinceFloor(vn);
        Assert.Equal(TimeSpan.Zero, floor.Offset);
        Assert.Equal(new DateTimeOffset(2026, 12, 1, 0, 0, 0, TimeSpan.Zero), floor);
    }

    [Fact]
    public async Task Legacy_since_min_value_and_near_boundary_pull_everything_instead_of_500()
    {
        var me = await UserAsync("minsince");
        var cat = NewCategory(me, "Biên");
        await using (var db = CreateDb())
        {
            db.Add(cat);
            await db.SaveChangesAsync();
        }
        Assert.Contains(cat.Id, Ids(await PullAsync(me, since: DateTimeOffset.MinValue), "categories"));
        Assert.Contains(cat.Id, Ids(await PullAsync(me, since: DateTimeOffset.MinValue.AddSeconds(1)), "categories"));
        // Mốc thường giữ nguyên hành vi lùi 30 giây
        Assert.Contains(cat.Id, Ids(await PullAsync(me, since: cat.UpdatedAt.AddSeconds(5)), "categories"));
    }

    [Fact]
    public async Task Valid_cursor_wins_over_min_value_since()
    {
        var me = await UserAsync("cursorwins");
        var old = NewCategory(me, "Cũ");
        await using (var db = CreateDb())
        {
            db.Add(old);
            await db.SaveChangesAsync();
        }
        var c = (await PullAsync(me)).Cursor;
        var fresh = NewCategory(me, "Mới");
        await using (var db = CreateDb())
        {
            db.Add(fresh);
            await db.SaveChangesAsync();
        }
        var r = await PullAsync(me, c, since: DateTimeOffset.MinValue);
        var ids = Ids(r, "categories").ToList();
        Assert.Contains(fresh.Id, ids);
        Assert.DoesNotContain(old.Id, ids); // theo cursor, không kéo lại từ đầu
        Assert.False(r.Reset);
    }
}
