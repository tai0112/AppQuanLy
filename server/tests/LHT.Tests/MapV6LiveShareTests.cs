using System.Collections.Concurrent;
using System.Security.Cryptography;
using System.Text;
using System.Text.Json;
using LHT.Api.Common;
using LHT.Application.Abstractions;
using LHT.Application.Common;
using LHT.Application.Features;
using LHT.Application.Features.AccountDeletion;
using LHT.Application.Features.Auth;
using LHT.Application.Features.Social;
using LHT.Domain.Entities;
using LHT.Domain.Enums;
using LHT.Infrastructure.Persistence;
using Microsoft.EntityFrameworkCore;
using Microsoft.Extensions.Logging;
using Microsoft.Extensions.Logging.Abstractions;
using Xunit;

namespace LHT.Tests;

internal sealed class LivePushRecorder : IPushSender
{
    public readonly ConcurrentQueue<(Guid User, string Title, string? Body, string Data)> Sent = new();
    public Task SendAsync(Guid userId, string title, string? body, object? data, CancellationToken ct = default)
    {
        Sent.Enqueue((userId, title, body, JsonSerializer.Serialize(data)));
        return Task.CompletedTask;
    }
}

internal sealed class LiveLogRecorder : ILogger<LiveShareService>
{
    public readonly ConcurrentQueue<string> Lines = new();
    public IDisposable? BeginScope<TState>(TState state) where TState : notnull => null;
    public bool IsEnabled(LogLevel logLevel) => true;
    public void Log<TState>(LogLevel logLevel, EventId eventId, TState state, Exception? exception, Func<TState, Exception?, string> formatter)
        => Lines.Enqueue(formatter(state, exception) + " " + JsonSerializer.Serialize(state?.ToString()));
}

/// <summary>
/// Map V6 — chia sẻ vị trí trực tiếp với SQL Server thật, đồng hồ giả và ba tài khoản A, B, C trong một nhóm (+ D bạn của A ở ngoài nhóm):
/// hạn cuối 15 phút / 1 giờ / 8 giờ (kể cả khi job dọn dẹp trễ và khi app offline rồi kết nối lại), chỉ giữ điểm mới nhất, bỏ gói cũ /
/// sai thứ tự, dừng khi offline rồi gửi lại (không phát lại hàng đợi), thu hồi / chặn / rời nhóm / bị xoá / đổi vai trò / huỷ kết bạn
/// (API đọc, realtime, kết nối lại), đăng xuất / xoá tài khoản, công tắc tắt từ xa, không toạ độ trong thông báo đẩy / nhật ký.
/// </summary>
public sealed class MapV6LiveShareTests : IAsyncLifetime
{
    private static readonly DateTimeOffset T0 = new(2026, 12, 24, 3, 0, 0, TimeSpan.Zero);
    private readonly string _dbName = $"LHT_MapV6_{Guid.NewGuid():N}";
    private readonly V5SocialRecordingRealtime _rt = new();
    private readonly ManualClock _clock = new(T0);
    private readonly LivePushRecorder _push = new();
    private readonly LiveLogRecorder _log = new();
    private readonly TestOptionsMonitor<LiveShareOptions> _opt = new(new LiveShareOptions());

    private AppDbContext CreateDb() => new(new DbContextOptionsBuilder<AppDbContext>()
        .UseSqlServer(TestDb.ConnStr(_dbName)).AddInterceptors(new AuditInterceptor(_clock)).Options);

    private sealed record Svc(AppDbContext Db, LiveShareService Live, ChatService Chat, ModerationService Moderation, FriendService Friends) : IAsyncDisposable
    {
        public ValueTask DisposeAsync() => Db.DisposeAsync();
    }

    private Svc Make()
    {
        var db = CreateDb();
        var lookup = new SocialLookup(db, _rt);
        var notif = new NotificationService(db, _rt, new V5SocialNoopPush(), lookup);
        var streaks = new PostStreakService(db, _rt, NullLogger<PostStreakService>.Instance);
        return new Svc(db, new LiveShareService(db, lookup, _rt, _opt, _push, _clock, _log), new ChatService(db, lookup, _rt),
            new ModerationService(db, lookup, _clock, _rt, streaks), new FriendService(db, lookup, notif, _rt));
    }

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

    // ───────────────────────────── Dữ liệu mẫu

    private async Task<Guid> UserAsync(string tag)
    {
        await using var db = CreateDb();
        var id = Guid.CreateVersion7();
        var name = $"{tag}{id.ToString("N")[^10..]}";
        db.Users.Add(new User { Id = id, Email = $"{name}@mapv6.local", Username = name.ToLowerInvariant(), PasswordHash = "x", DisplayName = name });
        await db.SaveChangesAsync();
        return id;
    }

    private async Task FriendsAsync(Guid a, params Guid[] others)
    {
        await using var db = CreateDb();
        foreach (var o in others)
            db.Set<Friendship>().Add(new Friendship { Id = Guid.CreateVersion7(), RequesterId = a, AddresseeId = o, Status = FriendshipStatus.Accepted, AcceptedAt = T0 });
        await db.SaveChangesAsync();
    }

    private async Task<Guid> RoomAsync(ConversationType type, Guid owner, params Guid[] members)
    {
        await using var db = CreateDb();
        var id = Guid.CreateVersion7();
        db.Set<Conversation>().Add(new Conversation { Id = id, Type = type, Name = type == ConversationType.Group ? "Nhóm đi chơi" : null, CreatedByUserId = owner });
        foreach (var (m, role) in members.Select(m => (m, MemberRole.Editor)).Prepend((owner, MemberRole.Owner)))
            db.Set<ConversationMember>().Add(new ConversationMember { Id = Guid.CreateVersion7(), ConversationId = id, MemberUserId = m, Role = role });
        await db.SaveChangesAsync();
        return id;
    }

    private async Task<(Guid A, Guid B, Guid C, Guid D, Guid G)> TrioAsync()
    {
        var a = await UserAsync("A");
        var b = await UserAsync("B");
        var c = await UserAsync("C");
        var d = await UserAsync("D");
        await FriendsAsync(a, b, c, d);
        await FriendsAsync(b, c);
        return (a, b, c, d, await RoomAsync(ConversationType.Group, a, b, c));
    }

    private static StartLiveShareRequest InRoom(Guid room, int minutes = 60, PlacePrecision p = PlacePrecision.Exact, bool background = false)
        => new(Guid.CreateVersion7(), room, null, p, minutes, background);

    private async Task<T> As<T>(Func<Svc, Task<T>> f)
    {
        await using var s = Make();
        return await f(s);
    }

    private async Task Do(Func<Svc, Task> f)
    {
        await using var s = Make();
        await f(s);
    }

    private Task<LiveShareDto> StartAsync(Guid me, StartLiveShareRequest req) => As(s => s.Live.StartAsync(me, req, default));

    private Task<LiveSharePointResult> PointAsync(Guid me, Guid id, long seq, double lat = 21.0285114, double lng = 105.8542219, long ageMs = 0)
        => As(s => s.Live.UpdatePointAsync(me, id, new LiveSharePointRequest(seq, lat, lng, 8.5, ageMs), default));

    private int Events(Guid user, string method) => _rt.Sent.Count(x => x.User == user && x.Method == method);
    private int Mark => _rt.Sent.Count;
    private List<(Guid User, string Method, object Payload)> Since(int mark) => _rt.Sent.Skip(mark).ToList();

    private static async Task<int> StatusOf(Func<Task> f)
    {
        try
        {
            await f();
            return 200;
        }
        catch (AppException e)
        {
            return e.StatusCode;
        }
    }

    private static Guid EndedId(object payload) => (Guid)payload.GetType().GetProperty("id")!.GetValue(payload)!;

    // ───────────────────────────── Bắt đầu: kiểm tra, idempotent, người nhận, realtime, thông báo đẩy

    [Fact]
    public async Task S01_Start_Validation_Idempotent_RoomAudienceOnly_Realtime_Push()
    {
        var (a, b, c, d, g) = await TrioAsync();
        Assert.Equal(422, await StatusOf(() => StartAsync(a, InRoom(g, minutes: 30)))); // chỉ 15 / 60 / 480
        Assert.Equal(422, await StatusOf(() => StartAsync(a, new StartLiveShareRequest(Guid.CreateVersion7(), null, null, PlacePrecision.Exact, 60))));
        Assert.Equal(422, await StatusOf(() => StartAsync(a, new StartLiveShareRequest(Guid.CreateVersion7(), g, [b], PlacePrecision.Exact, 60))));
        Assert.Equal(422, await StatusOf(() => StartAsync(a, InRoom(g) with { Precision = (PlacePrecision)9 })));
        Assert.Equal(403, await StatusOf(() => StartAsync(d, InRoom(g)))); // người ngoài phòng
        var outsider = await UserAsync("X");
        Assert.Equal(403, await StatusOf(() => StartAsync(a, new StartLiveShareRequest(Guid.CreateVersion7(), null, [outsider], PlacePrecision.Exact, 15)))); // không phải bạn

        var req = InRoom(g);
        var started = await StartAsync(a, req);
        Assert.Equal(T0.AddMinutes(60), started.ExpiresAt);
        Assert.Null(started.Latitude);
        Assert.Equal(1, Events(b, "LiveShareUpdated"));
        Assert.Equal(1, Events(c, "LiveShareUpdated"));
        Assert.Equal(0, Events(d, "LiveShareUpdated"));
        Assert.Equal(0, Events(a, "LiveShareUpdated"));
        Assert.Equal(new[] { b, c }.Order(), _push.Sent.Select(x => x.User).Order());

        // Gửi lại cùng Id: không tạo trùng, không phát lại
        var again = await StartAsync(a, req);
        Assert.Equal(started.Id, again.Id);
        Assert.Equal(1, Events(b, "LiveShareUpdated"));
        await using (var db = CreateDb()) Assert.Equal(1, await db.Set<LiveShare>().CountAsync());

        // Điểm đầu tiên: thành viên nhận, người ngoài không; đọc lại theo quyền
        Assert.True((await PointAsync(a, started.Id, 1)).Accepted);
        var toB = _rt.Sent.Last(x => x.User == b && x.Method == "LiveShareUpdated").Payload as LiveShareDto;
        Assert.Equal(21.02851, toB!.Latitude); // chính xác: 5 chữ số
        Assert.Null(toB.RecipientIds); // danh sách người nhận chỉ người chia sẻ thấy
        Assert.Equal(0, Events(d, "LiveShareUpdated"));
        Assert.Single(await As(s => s.Live.VisibleAsync(b, g, default)));
        Assert.Single(await As(s => s.Live.VisibleAsync(c, null, default)));
        Assert.Empty(await As(s => s.Live.VisibleAsync(d, null, default)));
        Assert.Empty(await As(s => s.Live.VisibleAsync(a, g, default))); // không tự thấy mình ở danh sách người nhận
        Assert.Single(await As(s => s.Live.MineAsync(a, default)));
        Assert.Equal(403, await StatusOf(() => As(s => s.Live.VisibleAsync(d, g, default))));
        Assert.Equal(404, await StatusOf(() => As(s => s.Live.GetAsync(d, started.Id, default))));
        Assert.Equal(404, await StatusOf(() => PointAsync(b, started.Id, 2))); // chỉ người chia sẻ gửi điểm

        // Bắt đầu phiên mới → phiên cũ dừng (thay thế), người nhận được báo
        var next = await StartAsync(a, InRoom(g, 15));
        Assert.Contains(_rt.Sent, x => x.User == b && x.Method == "LiveShareEnded" && EndedId(x.Payload) == started.Id);
        Assert.Equal(next.Id, (await As(s => s.Live.MineAsync(a, default))).Single().Id);
    }

    /// <summary>
    /// App mất phản hồi rồi gửi lại cùng Id (T08): một phiên, một lần báo, hạn không đổi; hai yêu cầu đồng thời cũng vậy; phiên đã bị máy khác thay
    /// → 409 và KHÔNG đá phiên của máy kia; huỷ trước khi máy chủ biết phiên → 404.
    /// </summary>
    [Fact]
    public async Task S02_RetrySameId_NoExtension_Concurrent_SecondDevice()
    {
        var (a, b, _, _, g) = await TrioAsync();
        var req = InRoom(g, 15);
        Assert.Equal(404, await StatusOf(() => Do(x => x.Live.StopAsync(a, req.Id, default))));
        var first = await StartAsync(a, req);
        _clock.Now = T0.AddMinutes(2);
        var retry = await StartAsync(a, req);
        Assert.Equal((first.Id, T0.AddMinutes(15)), (retry.Id, retry.ExpiresAt));
        Assert.Single(_push.Sent, x => x.User == b);

        // Máy thứ hai bắt đầu phiên khác → máy đầu gửi lại Id cũ: 409, phiên máy hai vẫn chạy
        var second = await StartAsync(a, InRoom(g, 60));
        Assert.Equal(409, await StatusOf(() => StartAsync(a, req)));
        Assert.Equal(second.Id, (await As(x => x.Live.MineAsync(a, default))).Single().Id);

        // Hai yêu cầu cùng Id đồng thời (app hết giờ chờ rồi gửi lại khi máy chủ còn xử lý yêu cầu đầu): một phiên còn chạy, một thông báo.
        // Trước khi sửa: yêu cầu thứ hai dừng luôn phiên vừa tạo rồi lỗi 500.
        for (var i = 0; i < 6; i++)
        {
            var pushes = _push.Sent.Count(x => x.User == b);
            var twin = InRoom(g, 60);
            var both = await Task.WhenAll(StartAsync(a, twin), StartAsync(a, twin));
            Assert.All(both, x => Assert.Equal(twin.Id, x.Id));
            Assert.Equal(pushes + 1, _push.Sent.Count(x => x.User == b));
            Assert.Equal(twin.Id, (await As(x => x.Live.MineAsync(a, default))).Single().Id);
        }
    }

    /// <summary>Phiên đã dừng không nhận lại điểm / tạm dừng; lệnh tạm dừng tới sau điểm mới giữ "Tạm dừng" tới điểm kế tiếp (nên app phải gửi tuần tự).</summary>
    [Fact]
    public async Task P02_LatePauseAndPointAfterStop()
    {
        var (a, b, _, _, g) = await TrioAsync();
        var s = await StartAsync(a, InRoom(g));
        Assert.True((await PointAsync(a, s.Id, 1)).Accepted);
        await Do(x => x.Live.PauseAsync(a, s.Id, LiveSharePauseReason.AppInBackground, default)); // lệnh cũ tới muộn
        Assert.NotNull((await As(x => x.Live.VisibleAsync(b, g, default))).Single().PausedAt);
        _clock.Now = T0.AddSeconds(20);
        Assert.True((await PointAsync(a, s.Id, 2)).Accepted);
        Assert.Null((await As(x => x.Live.VisibleAsync(b, g, default))).Single().PausedAt);

        await Do(x => x.Live.StopAsync(a, s.Id, default));
        var mark = Mark;
        _clock.Now = T0.AddSeconds(40);
        Assert.Equal(410, await StatusOf(() => PointAsync(a, s.Id, 3)));
        Assert.Equal(410, await StatusOf(() => As(x => x.Live.PauseAsync(a, s.Id, LiveSharePauseReason.AppInBackground, default))));
        Assert.Empty(Since(mark));
        await using var db = CreateDb();
        var row = await db.Set<LiveShare>().SingleAsync();
        Assert.Null(row.Latitude);
        Assert.Equal(LiveShareStopReason.Stopped, row.StopReason);
    }

    // ───────────────────────────── Chỉ điểm mới nhất, bỏ gói cũ / sai thứ tự

    [Fact]
    public async Task P01_OnlyLatestPoint_Stored_StaleAndOutOfOrderDropped_ApproximateRounded()
    {
        var (a, b, _, _, g) = await TrioAsync();
        var s = await StartAsync(a, InRoom(g));
        Assert.True((await PointAsync(a, s.Id, 1, 21.001, 105.001)).Accepted);
        _clock.Now = T0.AddSeconds(20);
        Assert.True((await PointAsync(a, s.Id, 2, 21.002, 105.002)).Accepted);
        _clock.Now = T0.AddSeconds(40);
        Assert.True((await PointAsync(a, s.Id, 3, 21.003, 105.003)).Accepted);
        var before = Events(b, "LiveShareUpdated");

        // Gói đến muộn / gửi lại / sai thứ tự: bỏ, không phát
        var late = await PointAsync(a, s.Id, 2, 21.9, 105.9);
        Assert.False(late.Accepted);
        Assert.Equal("out_of_order", late.Reason);
        Assert.Equal("out_of_order", (await PointAsync(a, s.Id, 3, 21.9, 105.9)).Reason);
        // Điểm đo đã cũ hơn 2 phút (hàng đợi offline): bỏ — không bao giờ phát lại toạ độ cũ
        var stale = await PointAsync(a, s.Id, 4, 21.9, 105.9, ageMs: 150_000);
        Assert.False(stale.Accepted);
        Assert.Equal("stale", stale.Reason);
        // Seq mới hơn nhưng thời điểm đo cũ hơn điểm đang giữ → cũng bỏ
        Assert.Equal("out_of_order", (await PointAsync(a, s.Id, 5, 21.9, 105.9, ageMs: 30_000)).Reason);
        Assert.Equal(before, Events(b, "LiveShareUpdated"));

        // Chỉ một dòng / phiên, đúng điểm mới nhất; không có bảng nào khác chứa toạ độ của phiên
        await using (var db = CreateDb())
        {
            var row = await db.Set<LiveShare>().SingleAsync();
            Assert.Equal((21.003, 105.003, 3L), (row.Latitude!.Value, row.Longitude!.Value, row.PointSeq));
            Assert.Equal(T0.AddSeconds(40), row.PointAt);
            Assert.Equal(0, await db.Set<LiveShareRecipient>().CountAsync()); // phiên phòng: không có dòng người nhận
        }
        var seen = (await As(x => x.Live.VisibleAsync(b, g, default))).Single();
        Assert.Equal(21.003, seen.Latitude);

        // Gần đúng: máy chủ làm tròn ~1 km, không lộ sai số thật
        var approx = await StartAsync(a, InRoom(g, p: PlacePrecision.Approximate));
        Assert.True((await PointAsync(a, approx.Id, 1, 21.0285114, 105.8542219)).Accepted);
        var ap = (await As(x => x.Live.VisibleAsync(b, g, default))).Single();
        Assert.Equal((21.03, 105.85), (ap.Latitude!.Value, ap.Longitude!.Value));
        Assert.Null(ap.AccuracyMeters);
        Assert.Equal(422, await StatusOf(() => PointAsync(a, approx.Id, 2, 0, 0)));
        Assert.Equal(422, await StatusOf(() => PointAsync(a, approx.Id, 3, double.NaN, 105)));
    }

    // ───────────────────────────── Hết hạn 15 phút / 1 giờ / 8 giờ (đồng hồ giả, job dọn dẹp KHÔNG chạy)

    [Theory]
    [InlineData(15)]
    [InlineData(60)]
    [InlineData(480)]
    public async Task E01_Expiry_AtBoundary_RejectedWithoutSweep(int minutes)
    {
        var (a, b, _, _, g) = await TrioAsync();
        _clock.Now = T0;
        var s = await StartAsync(a, InRoom(g, minutes));
        Assert.Equal(T0.AddMinutes(minutes), s.ExpiresAt);

        _clock.Now = T0.AddMinutes(minutes).AddSeconds(-1);
        Assert.True((await PointAsync(a, s.Id, 1)).Accepted);
        Assert.Single(await As(x => x.Live.VisibleAsync(b, g, default)));

        _clock.Now = T0.AddMinutes(minutes); // đúng hạn: đã hết
        Assert.Empty(await As(x => x.Live.VisibleAsync(b, g, default))); // đọc: đã hết (chưa có job nào chạy)
        Assert.Equal(404, await StatusOf(() => As(x => x.Live.GetAsync(b, s.Id, default))));
        var ex = await Assert.ThrowsAsync<AppException>(() => PointAsync(a, s.Id, 2));
        Assert.Equal((410, ErrorCodes.LiveShareEnded), (ex.StatusCode, ex.Code));
        await using var db = CreateDb();
        var row = await db.Set<LiveShare>().SingleAsync();
        Assert.Equal(LiveShareStopReason.Expired, row.StopReason);
        Assert.Equal(T0.AddMinutes(minutes), row.StoppedAt);
        Assert.Null(row.Latitude); // dừng → xoá toạ độ
        Assert.Contains(_rt.Sent, x => x.User == b && x.Method == "LiveShareEnded");
    }

    [Fact]
    public async Task E02_ExpiredWhileClientOffline_Reconnect_NoData_ServerRejects_SweepNotifies()
    {
        var (a, b, c, _, g) = await TrioAsync();
        var s = await StartAsync(a, InRoom(g, 15));
        Assert.True((await PointAsync(a, s.Id, 1)).Accepted);

        // A mất mạng; hạn trôi qua, job dọn dẹp chưa chạy
        _clock.Now = T0.AddMinutes(16);
        // B / C kết nối lại → chỉ đọc qua API: không còn gì (không có toạ độ cũ)
        Assert.Empty(await As(x => x.Live.VisibleAsync(b, null, default)));
        Assert.Empty(await As(x => x.Live.VisibleAsync(c, g, default)));
        Assert.Empty(await As(x => x.Live.MineAsync(a, default)));
        // A có mạng lại, app gửi điểm (đo mới) → 410, máy chủ dừng phiên
        var mark = Mark;
        Assert.Equal(410, await StatusOf(() => PointAsync(a, s.Id, 2)));
        Assert.Equal(410, await StatusOf(() => As(x => x.Live.PauseAsync(a, s.Id, LiveSharePauseReason.NoSignal, default))));
        Assert.DoesNotContain(Since(mark), x => x.Method == "LiveShareUpdated");

        // Phiên khác hết hạn mà không ai gọi: job dọn dẹp dừng + báo người nhận + xoá toạ độ
        _clock.Now = T0.AddHours(1);
        var s2 = await StartAsync(a, InRoom(g, 15));
        Assert.True((await PointAsync(a, s2.Id, 1)).Accepted);
        _clock.Now = T0.AddHours(1).AddMinutes(20);
        mark = Mark;
        Assert.Equal(1, await As(x => x.Live.SweepAsync(default)));
        Assert.Contains(Since(mark), x => x.User == b && x.Method == "LiveShareEnded" && EndedId(x.Payload) == s2.Id);
        Assert.Contains(Since(mark), x => x.User == a && x.Method == "LiveShareEnded"); // máy của người chia sẻ dừng theo
        await using (var db = CreateDb())
        {
            var row = await db.Set<LiveShare>().SingleAsync(x => x.Id == s2.Id);
            Assert.Equal((LiveShareStopReason.Expired, T0.AddHours(1).AddMinutes(15)), (row.StopReason!.Value, row.StoppedAt!.Value));
            Assert.Null(row.Longitude);
        }
        Assert.Equal(0, await As(x => x.Live.SweepAsync(default))); // chạy lại: không còn gì

        // Phiên đã dừng lâu → xoá hẳn
        _clock.Now = T0.AddDays(9);
        await As(x => x.Live.SweepAsync(default));
        await using (var db = CreateDb()) Assert.Equal(0, await db.Set<LiveShare>().IgnoreQueryFilters().CountAsync());
    }

    // ───────────────────────────── Dừng khi offline → gửi lại sau, không phát lại hàng đợi

    [Fact]
    public async Task O01_OfflineStop_RevokeSentLater_Idempotent_NoBacklogReplay()
    {
        var (a, b, _, _, g) = await TrioAsync();
        var s = await StartAsync(a, InRoom(g, 60));
        Assert.True((await PointAsync(a, s.Id, 1)).Accepted);
        // A bấm Dừng khi mất mạng: app ngừng lấy vị trí ngay (máy chủ chưa biết). 5 phút sau có mạng → app gửi yêu cầu dừng.
        _clock.Now = T0.AddMinutes(5);
        var mark = Mark;
        await Do(x => x.Live.StopAsync(a, s.Id, default));
        Assert.Contains(Since(mark), x => x.User == b && x.Method == "LiveShareEnded");
        await Do(x => x.Live.StopAsync(a, s.Id, default)); // gửi lại lần nữa: vẫn OK
        Assert.Equal(404, await StatusOf(() => Do(x => x.Live.StopAsync(b, s.Id, default)))); // người khác không dừng được
        // Nếu app lỡ còn gói cũ: máy chủ từ chối, người nhận không thấy gì
        mark = Mark;
        Assert.Equal(410, await StatusOf(() => PointAsync(a, s.Id, 2, ageMs: 60_000)));
        Assert.DoesNotContain(Since(mark), x => x.Method == "LiveShareUpdated");
        Assert.Empty(await As(x => x.Live.VisibleAsync(b, g, default)));
        await using (var db = CreateDb())
        {
            var row = await db.Set<LiveShare>().SingleAsync();
            Assert.Equal(LiveShareStopReason.Stopped, row.StopReason);
            Assert.Null(row.Latitude);
        }
        // Yêu cầu dừng tới sau khi phiên đã hết hạn: vẫn OK (không lỗi cho app)
        var s2 = await StartAsync(a, InRoom(g, 15));
        _clock.Now = T0.AddHours(2);
        await Do(x => x.Live.StopAsync(a, s2.Id, default));
    }

    // ───────────────────────────── Ba tài khoản: thu hồi, chặn, rời nhóm, bị xoá, đổi vai trò, huỷ kết bạn

    [Fact]
    public async Task R01_Revoke_Block_ThreeAccounts_Api_Realtime_Reconnect()
    {
        var (a, b, c, _, g) = await TrioAsync();
        var s = await StartAsync(a, InRoom(g));
        Assert.True((await PointAsync(a, s.Id, 1)).Accepted);

        // C chặn A: C nhận LiveShareEnded ngay; điểm sau chỉ tới B; C đọc lại (kết nối lại) không thấy
        var mark = Mark;
        await Do(x => x.Moderation.BlockAsync(c, a, default));
        Assert.Contains(Since(mark), x => x.User == c && x.Method == "LiveShareEnded" && EndedId(x.Payload) == s.Id);
        mark = Mark;
        _clock.Now = T0.AddSeconds(30);
        Assert.True((await PointAsync(a, s.Id, 2)).Accepted);
        Assert.Contains(Since(mark), x => x.User == b && x.Method == "LiveShareUpdated");
        Assert.DoesNotContain(Since(mark), x => x.User == c);
        Assert.Empty(await As(x => x.Live.VisibleAsync(c, g, default)));
        Assert.Equal(404, await StatusOf(() => As(x => x.Live.GetAsync(c, s.Id, default))));
        // C (đã chặn A) cũng không bắt đầu được phiên trong phòng 1-1 với A
        var direct = await RoomAsync(ConversationType.Direct, a, c);
        Assert.Equal(403, await StatusOf(() => StartAsync(c, InRoom(direct))));
        Assert.Equal(403, await StatusOf(() => StartAsync(a, InRoom(direct))));
        // Phiên của C không tới A (chặn hai chiều)
        var sc = await StartAsync(c, InRoom(g, 15));
        mark = Mark;
        Assert.True((await PointAsync(c, sc.Id, 1)).Accepted);
        Assert.DoesNotContain(Since(mark), x => x.User == a);
        Assert.Contains(Since(mark), x => x.User == b);
        Assert.DoesNotContain(await As(x => x.Live.VisibleAsync(a, g, default)), v => v.Id == sc.Id);

        // A thu hồi (Dừng): B nhận LiveShareEnded, đọc lại không còn
        mark = Mark;
        await Do(x => x.Live.StopAsync(a, s.Id, default));
        Assert.Contains(Since(mark), x => x.User == b && x.Method == "LiveShareEnded" && EndedId(x.Payload) == s.Id);
        Assert.DoesNotContain(await As(x => x.Live.VisibleAsync(b, g, default)), v => v.Id == s.Id);
    }

    [Fact]
    public async Task L01_LeaveKickRoleChange_ThreeAccounts_Api_Realtime_Reconnect()
    {
        var (a, b, c, _, g) = await TrioAsync();
        var sa = await StartAsync(a, InRoom(g, 480));
        var sb = await StartAsync(b, InRoom(g, 60));
        Assert.True((await PointAsync(a, sa.Id, 1)).Accepted);
        Assert.True((await PointAsync(b, sb.Id, 1)).Accepted);

        // Đổi vai trò: C lên quản trị viên không dừng / gửi được phiên của A; hạ lại vẫn xem như thành viên
        await Do(x => x.Chat.SetMemberRoleAsync(a, g, c, new SetMemberRoleRequest(MemberRole.Admin), default));
        Assert.Equal(404, await StatusOf(() => Do(x => x.Live.StopAsync(c, sa.Id, default))));
        Assert.Equal(404, await StatusOf(() => PointAsync(c, sa.Id, 5)));
        await Do(x => x.Chat.SetMemberRoleAsync(a, g, c, new SetMemberRoleRequest(MemberRole.Editor), default));
        Assert.Equal(2, (await As(x => x.Live.VisibleAsync(c, g, default))).Count);

        // B rời nhóm: phiên của B vào nhóm dừng ngay (C, A nhận Ended); B nhận Ended cho phiên của A; điểm sau không tới B
        var mark = Mark;
        await Do(x => x.Chat.LeaveGroupAsync(b, g, default));
        Assert.Contains(Since(mark), x => x.User == c && x.Method == "LiveShareEnded" && EndedId(x.Payload) == sb.Id);
        Assert.Contains(Since(mark), x => x.User == b && x.Method == "LiveShareEnded" && EndedId(x.Payload) == sa.Id);
        Assert.Equal(410, await StatusOf(() => PointAsync(b, sb.Id, 2)));
        mark = Mark;
        _clock.Now = T0.AddSeconds(30);
        Assert.True((await PointAsync(a, sa.Id, 2)).Accepted);
        Assert.DoesNotContain(Since(mark), x => x.User == b);
        Assert.Contains(Since(mark), x => x.User == c && x.Method == "LiveShareUpdated");
        // B kết nối lại: phòng 403, danh sách chung trống, đọc lẻ 404
        Assert.Equal(403, await StatusOf(() => As(x => x.Live.VisibleAsync(b, g, default))));
        Assert.Empty(await As(x => x.Live.VisibleAsync(b, null, default)));
        Assert.Equal(404, await StatusOf(() => As(x => x.Live.GetAsync(b, sa.Id, default))));

        // A xoá C khỏi nhóm: C nhận Ended, không còn nhận điểm / đọc lại được
        mark = Mark;
        await Do(x => x.Chat.RemoveMemberAsync(a, g, c, default));
        Assert.Contains(Since(mark), x => x.User == c && x.Method == "LiveShareEnded" && EndedId(x.Payload) == sa.Id);
        mark = Mark;
        _clock.Now = T0.AddSeconds(60);
        Assert.True((await PointAsync(a, sa.Id, 3)).Accepted);
        Assert.DoesNotContain(Since(mark), x => x.User == c);
        Assert.Empty(await As(x => x.Live.VisibleAsync(c, null, default)));
    }

    [Fact]
    public async Task F01_FriendsTarget_Unfriend_Block_DirectRoomView()
    {
        var (a, b, c, d, _) = await TrioAsync();
        var s = await StartAsync(a, new StartLiveShareRequest(Guid.CreateVersion7(), null, [b, d, d], PlacePrecision.Exact, 60));
        Assert.Equal(new[] { b, d }.Order(), s.RecipientIds!.Order()); // trùng → một
        Assert.True((await PointAsync(a, s.Id, 1)).Accepted);
        Assert.Equal(0, Events(c, "LiveShareUpdated")); // C là bạn nhưng không được chọn
        Assert.Single(await As(x => x.Live.VisibleAsync(d, null, default)));
        Assert.Empty(await As(x => x.Live.VisibleAsync(c, null, default)));
        // Phòng 1-1 giữa A và B: hiện phiên "bạn bè chọn riêng" của A
        var dm = await RoomAsync(ConversationType.Direct, a, b);
        Assert.Single(await As(x => x.Live.VisibleAsync(b, dm, default)));

        // A huỷ kết bạn với D → D nhận Ended, không còn nhận / đọc
        var mark = Mark;
        await Do(x => x.Friends.UnfriendAsync(a, d, default));
        Assert.Contains(Since(mark), x => x.User == d && x.Method == "LiveShareEnded");
        mark = Mark;
        _clock.Now = T0.AddSeconds(30);
        Assert.True((await PointAsync(a, s.Id, 2)).Accepted);
        Assert.DoesNotContain(Since(mark), x => x.User == d);
        Assert.Contains(Since(mark), x => x.User == b);
        Assert.Empty(await As(x => x.Live.VisibleAsync(d, null, default)));
        // A chặn B → B mất ngay
        mark = Mark;
        await Do(x => x.Moderation.BlockAsync(a, b, default));
        Assert.Contains(Since(mark), x => x.User == b && x.Method == "LiveShareEnded");
        Assert.Empty(await As(x => x.Live.VisibleAsync(b, null, default)));
    }

    // ───────────────────────────── Đăng xuất / xoá tài khoản / công tắc tắt / tạm dừng

    [Fact]
    public async Task X01_Logout_And_AccountDeletion_StopSessions()
    {
        var (a, b, c, _, g) = await TrioAsync();
        var s = await StartAsync(a, InRoom(g));
        Assert.True((await PointAsync(a, s.Id, 1)).Accepted);
        const string raw = "refresh-token-cua-a";
        await using (var db = CreateDb())
        {
            db.Set<RefreshToken>().Add(new RefreshToken
            {
                Id = Guid.CreateVersion7(), UserId = a, ExpiresAt = T0.AddDays(30),
                TokenHash = Convert.ToHexString(SHA256.HashData(Encoding.UTF8.GetBytes(raw))),
            });
            await db.SaveChangesAsync();
        }
        var mark = Mark;
        await using (var db = CreateDb()) await new AuthService(db, new LiveFakeTokens(), _clock, _rt).LogoutAsync(raw, default);
        Assert.Contains(Since(mark), x => x.User == b && x.Method == "LiveShareEnded");
        Assert.Empty(await As(x => x.Live.VisibleAsync(b, g, default)));
        Assert.Equal(410, await StatusOf(() => PointAsync(a, s.Id, 2)));

        // Xoá tài khoản (xoá mềm): phiên của C dừng, toạ độ xoá
        var sc = await StartAsync(c, InRoom(g, 15));
        Assert.True((await PointAsync(c, sc.Id, 1)).Accepted);
        mark = Mark;
        await using (var db = CreateDb()) await new AccountService(db, new NoopFileStorage(), _clock, NullLogger<AccountService>.Instance, _rt).SoftDeleteAsync(c, default);
        Assert.Contains(Since(mark), x => x.User == b && x.Method == "LiveShareEnded" && EndedId(x.Payload) == sc.Id);
        await using (var db = CreateDb())
        {
            var row = await db.Set<LiveShare>().SingleAsync(x => x.Id == sc.Id);
            Assert.Equal(LiveShareStopReason.AccountDeleted, row.StopReason);
            Assert.Null(row.Latitude);
        }
    }

    [Fact]
    public async Task K01_KillSwitch_And_BackgroundFlag_And_Pause()
    {
        var (a, b, _, _, g) = await TrioAsync();
        _opt.CurrentValue = new LiveShareOptions { BackgroundAllowed = false };
        var fg = await StartAsync(a, InRoom(g, background: true));
        Assert.False(fg.Background); // máy chủ không cho chạy nền → ghi nhận foreground
        Assert.False(await As(x => Task.FromResult(x.Live.Config().BackgroundAllowed)));
        _opt.CurrentValue = new LiveShareOptions();
        var bg = await StartAsync(a, InRoom(g, background: true));
        Assert.True(bg.Background);

        // Tạm dừng (thoát app / tắt GPS): người nhận thấy trạng thái, điểm mới xoá tạm dừng
        Assert.True((await PointAsync(a, bg.Id, 1)).Accepted);
        var mark = Mark;
        await Do(x => x.Live.PauseAsync(a, bg.Id, LiveSharePauseReason.GpsOff, default));
        var paused = Since(mark).Single(x => x.User == b).Payload as LiveShareDto;
        Assert.Equal(LiveSharePauseReason.GpsOff, paused!.PauseReason);
        Assert.Equal(21.02851, paused.Latitude); // vẫn là điểm cuối, kèm giờ cập nhật cuối
        _clock.Now = T0.AddSeconds(30);
        Assert.True((await PointAsync(a, bg.Id, 2)).Accepted);
        Assert.Null((await As(x => x.Live.VisibleAsync(b, g, default))).Single().PausedAt);

        // Tắt từ xa: không bắt đầu được, cập nhật bị từ chối, job dừng phiên đang chạy
        _opt.CurrentValue = new LiveShareOptions { Enabled = false };
        var ex = await Assert.ThrowsAsync<AppException>(() => StartAsync(a, InRoom(g)));
        Assert.Equal((403, ErrorCodes.LiveShareDisabled), (ex.StatusCode, ex.Code));
        Assert.Empty(await As(x => x.Live.VisibleAsync(b, g, default)));
        Assert.Equal(1, await As(x => x.Live.SweepAsync(default)));
        await using (var db = CreateDb()) Assert.Equal(LiveShareStopReason.Disabled, (await db.Set<LiveShare>().SingleAsync(x => x.Id == bg.Id)).StopReason);
        _opt.CurrentValue = new LiveShareOptions();
        Assert.Equal(410, await StatusOf(() => PointAsync(a, bg.Id, 3)));
    }

    // ───────────────────────────── Không toạ độ trong thông báo đẩy / nhật ký

    [Fact]
    public async Task N01_NoCoordinatesInPushPayloads_Logs_Or_ApiLogBodies()
    {
        var (a, b, c, d, g) = await TrioAsync();
        var s = await StartAsync(a, InRoom(g));
        var f = await StartAsync(a, new StartLiveShareRequest(Guid.CreateVersion7(), null, [d], PlacePrecision.Approximate, 15));
        Assert.True((await PointAsync(a, f.Id, 1, 21.0285114, 105.8542219)).Accepted);
        _clock.Now = T0.AddMinutes(20);
        await As(x => x.Live.SweepAsync(default));
        Assert.NotEmpty(_push.Sent);
        Assert.NotEmpty(_log.Lines);
        var texts = _push.Sent.SelectMany(p => new[] { p.Title, p.Body ?? "", p.Data }).Concat(_log.Lines).ToList();
        foreach (var t in texts)
        {
            Assert.DoesNotContain("21.0", t);
            Assert.DoesNotContain("21,0", t);
            Assert.DoesNotContain("105.8", t);
            Assert.DoesNotContain("105,8", t);
            Assert.DoesNotContain("atitude", t);
            Assert.DoesNotContain("ongitude", t);
        }
        Assert.All(_push.Sent, p => Assert.Equal(LiveShareService.PushTitle, p.Title));
        Assert.Contains(_push.Sent, p => p.User == d && p.Data.Contains(f.Id.ToString()));
        Assert.DoesNotContain(_push.Sent, p => p.User == a); // không tự báo mình
        _ = (b, c, s);

        // Nhật ký API: không lưu body của live-shares / shared-places kể cả khi cấu hình ghi đè NoBodyPaths
        var o = new ApiLogOptions { NoBodyPaths = ["/api/v1/khac"] };
        Assert.True(o.IsNoBody($"/api/v1/live-shares/{s.Id}/point"));
        Assert.True(o.IsNoBody("/api/v1/live-shares"));
        Assert.True(o.IsNoBody("/api/v1/shared-places/conversations/x/pin"));
    }

    private sealed class LiveFakeTokens : ITokenService
    {
        public (string Token, DateTimeOffset ExpiresAt) CreateAccessToken(User user) => ("t", DateTimeOffset.UtcNow.AddMinutes(5));
    }
}
