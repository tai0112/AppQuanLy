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

/// <summary>Ngày quan trọng trên Event: client cũ/mới (S07–S09), quyền (S10), migration giữ dữ liệu (R01).</summary>
public sealed class ImportantDatesSyncTests : IAsyncLifetime
{
    private readonly string _dbName = $"LHT_IdTest_{Guid.NewGuid():N}";

    private AppDbContext CreateDb()
        => new(new DbContextOptionsBuilder<AppDbContext>()
            .UseSqlServer(TestDb.ConnStr(_dbName))
            .AddInterceptors(new AuditInterceptor(TimeProvider.System))
            .Options);

    private static SyncService Sync(AppDbContext db) => new(db, TimeProvider.System, new NoopRealtime(), new NoopFileStorage());
    private static JsonElement J(object o) => JsonSerializer.SerializeToElement(o, SyncService.Json);
    private static SyncPushRequest Req(params object[] events) => new(events.Select(e => new SyncChange("events", J(e))).ToList());

    private const string Lunar = "{\"v\":1,\"y\":2024,\"m\":1,\"d\":1,\"leap\":false,\"leapPolicy\":\"skip\"}";
    private const string Remind = "{\"v\":1,\"days\":[0,1,7],\"time\":\"09:00\"}";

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

    private static Dictionary<string, object?> NewEvent(Guid id) => new()
    {
        ["id"] = id,
        ["title"] = "Tết",
        ["startAt"] = new DateTimeOffset(2024, 2, 10, 0, 0, 0, TimeSpan.FromHours(7)),
        ["isAllDay"] = true,
        ["kind"] = 99,
        ["rRule"] = "FREQ=YEARLY",
        ["isImportant"] = true,
        ["countdownMode"] = 1,
        ["calendarType"] = 2,
        ["lunarDateJson"] = Lunar,
        ["reminderOffsetsJson"] = Remind,
    };

    [Fact]
    public async Task S07_S08_OldClientKeepsFields_NewClientExplicitFalseNullApplies()
    {
        await using var db = CreateDb();
        var me = await UserAsync(db, "id_old");
        var sync = Sync(db);
        var id = Guid.CreateVersion7();
        Assert.Single((await sync.PushAsync(me, Req(NewEvent(id)), CancellationToken.None)).Accepted);

        // App cũ: chỉ sửa tiêu đề, không biết các trường mới (không gửi) → giữ nguyên
        var old = NewEvent(id);
        foreach (var k in new[] { "isImportant", "countdownMode", "calendarType", "lunarDateJson", "reminderOffsetsJson" }) old.Remove(k);
        old["title"] = "Tết Nguyên đán";
        Assert.Single((await sync.PushAsync(me, Req(old), CancellationToken.None)).Accepted);
        var e = await db.Events.AsNoTracking().SingleAsync(x => x.Id == id);
        Assert.Equal("Tết Nguyên đán", e.Title);
        Assert.True(e.IsImportant);
        Assert.Equal(2, e.CalendarType);
        Assert.Equal(Lunar, e.LunarDateJson);
        Assert.Equal(Remind, e.ReminderOffsetsJson);

        // App cũ đổi NGÀY của lịch âm → từ chối (không âm thầm làm lệch ngày âm gốc)
        old["startAt"] = new DateTimeOffset(2024, 3, 1, 0, 0, 0, TimeSpan.FromHours(7));
        Assert.Equal("legacy_client_lunar", (await sync.PushAsync(me, Req(old), CancellationToken.None)).Rejected.Single().Reason);

        // App mới gửi false / null chủ ý → tắt đúng ý
        var off = NewEvent(id);
        off["isImportant"] = false;
        off["reminderOffsetsJson"] = null;
        off["calendarType"] = 1;
        off["lunarDateJson"] = null;
        Assert.Single((await sync.PushAsync(me, Req(off), CancellationToken.None)).Accepted);
        e = await db.Events.AsNoTracking().SingleAsync(x => x.Id == id);
        Assert.False(e.IsImportant);
        Assert.Null(e.ReminderOffsetsJson);
        Assert.Equal(1, e.CalendarType);
    }

    [Fact]
    public async Task S09_InvalidPayloadsRejected_OthersInBatchAccepted()
    {
        await using var db = CreateDb();
        var me = await UserAsync(db, "id_bad");
        var sync = Sync(db);
        Dictionary<string, object?> With(string k, object? v) { var e = NewEvent(Guid.CreateVersion7()); e[k] = v; return e; }
        var good = NewEvent(Guid.CreateVersion7());
        var r = await sync.PushAsync(me, Req(
            good,
            With("countdownMode", 5),
            With("calendarType", 3),
            With("lunarDateJson", "{bad json"),
            With("lunarDateJson", "{\"v\":1,\"y\":2024,\"m\":13,\"d\":1}"),
            With("lunarDateJson", "{\"v\":2,\"y\":2024,\"m\":1,\"d\":1}"),
            With("rRule", "FREQ=MONTHLY"), // âm lịch hằng tháng chưa hỗ trợ
            With("reminderOffsetsJson", "{\"v\":1,\"days\":[-1],\"time\":\"09:00\"}"),
            With("reminderOffsetsJson", "{\"v\":1,\"days\":[1,2,3,4,5,6,7,8,9,10,11],\"time\":\"09:00\"}"),
            With("reminderOffsetsJson", "{\"v\":1,\"days\":[1],\"time\":\"25:00\"}"),
            With("lunarDateJson", new string('x', 600))
        ), CancellationToken.None);
        Assert.Equal([(Guid)good["id"]!], r.Accepted);
        Assert.Equal(10, r.Rejected.Count);
        Assert.All(r.Rejected, x => Assert.Equal("invalid", x.Reason));
    }

    [Fact]
    public async Task S10_ViewerCannotEdit_OutsiderCannotPullOrEdit_EditorCan()
    {
        await using var db = CreateDb();
        var a = await UserAsync(db, "id_a");
        var b = await UserAsync(db, "id_b");
        var c = await UserAsync(db, "id_c");
        var d = await UserAsync(db, "id_d");
        var sync = Sync(db);
        var id = Guid.CreateVersion7();
        await sync.PushAsync(a, Req(NewEvent(id)), CancellationToken.None);
        db.Set<EventParticipant>().AddRange(
            new EventParticipant { Id = Guid.CreateVersion7(), EventId = id, ParticipantUserId = b, Status = ParticipantStatus.Accepted, Role = MemberRole.Viewer },
            new EventParticipant { Id = Guid.CreateVersion7(), EventId = id, ParticipantUserId = d, Status = ParticipantStatus.Accepted, Role = MemberRole.Editor });
        await db.SaveChangesAsync();

        var hack = NewEvent(id);
        hack["isImportant"] = false;
        Assert.Equal("forbidden", (await sync.PushAsync(b, Req(hack), CancellationToken.None)).Rejected.Single().Reason);
        Assert.Equal("forbidden", (await sync.PushAsync(c, Req(hack), CancellationToken.None)).Rejected.Single().Reason);
        Assert.True((await sync.PullAsync(b, null, CancellationToken.None)).Changes.ContainsKey("events"), "viewer vẫn xem được");
        Assert.False((await sync.PullAsync(c, null, CancellationToken.None)).Changes.ContainsKey("events"), "người ngoài không thấy");
        Assert.True((await db.Events.AsNoTracking().SingleAsync(x => x.Id == id)).IsImportant);

        var edit = NewEvent(id);
        edit["countdownMode"] = 2;
        Assert.Single((await sync.PushAsync(d, Req(edit), CancellationToken.None)).Accepted);
        var e = await db.Events.AsNoTracking().SingleAsync(x => x.Id == id);
        Assert.Equal(2, e.CountdownMode);
        Assert.Equal(a, e.UserId);
    }

    [Fact]
    public async Task R01_MigrationOnOldSchemaKeepsEventsPhotosParticipants_DefaultNotImportant()
    {
        var name = $"LHT_IdMig_{Guid.NewGuid():N}";
        var opts = new DbContextOptionsBuilder<AppDbContext>().UseSqlServer(TestDb.ConnStr(name)).Options;
        await using var db = new AppDbContext(opts);
        try
        {
            var migrator = db.GetService<IMigrator>();
            await migrator.MigrateAsync("20261205032320_QuanLyTaiSanRong"); // lược đồ trước khi có ngày quan trọng
            var uid = Guid.NewGuid();
            var other = Guid.NewGuid();
            var ev = Guid.NewGuid();
            var now = DateTimeOffset.UtcNow;
            await db.Database.ExecuteSqlInterpolatedAsync($@"
                INSERT INTO NguoiDung (Id, Email, TenDangNhap, MatKhauBam, TenHienThi, BiKhoa, NgayTao, NgayCapNhat) VALUES ({uid}, 'm@t.local', 'm', 'x', 'M', 0, {now}, {now});
                INSERT INTO NguoiDung (Id, Email, TenDangNhap, MatKhauBam, TenHienThi, BiKhoa, NgayTao, NgayCapNhat) VALUES ({other}, 'o@t.local', 'o', 'x', 'O', 0, {now}, {now});
                INSERT INTO LichTrinh (Id, NguoiDungId, TieuDe, BatDau, CaNgay, PhanLoai, QuyTacLap, NhacTruocPhut, ChiPhiDuKien, GhiChu, NgayTao, NgayCapNhat)
                  VALUES ({ev}, {uid}, N'Du lịch Đà Lạt', {now}, 0, 1, 'FREQ=YEARLY', 30, 1500000, N'ghi chú', {now}, {now});
                INSERT INTO NguoiThamGiaLichTrinh (Id, LichTrinhId, NguoiThamGiaId, TrangThai, VaiTro, NgayTao, NgayCapNhat) VALUES ({Guid.NewGuid()}, {ev}, {other}, 2, 3, {now}, {now});");

            await migrator.MigrateAsync(); // lên bản mới nhất
            var e = await db.Events.AsNoTracking().SingleAsync(x => x.Id == ev);
            Assert.Equal("Du lịch Đà Lạt", e.Title);
            Assert.Equal("FREQ=YEARLY", e.RRule);
            Assert.Equal(30, e.RemindBeforeMinutes);
            Assert.Equal(1_500_000m, e.EstimatedCost);
            Assert.Equal("ghi chú", e.Note);
            Assert.False(e.IsImportant);
            Assert.Equal(1, e.CountdownMode);
            Assert.Equal(1, e.CalendarType);
            Assert.Null(e.LunarDateJson);
            Assert.Equal(1, await db.Set<EventParticipant>().CountAsync(p => p.EventId == ev && p.Role == MemberRole.Viewer));
        }
        finally
        {
            await db.Database.EnsureDeletedAsync();
        }
    }
}
