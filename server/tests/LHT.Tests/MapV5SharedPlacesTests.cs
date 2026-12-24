using LHT.Application.Common;
using LHT.Application.Features;
using LHT.Application.Features.Social;
using LHT.Domain.Entities;
using LHT.Domain.Enums;
using LHT.Infrastructure.Persistence;
using Microsoft.EntityFrameworkCore;
using Xunit;

namespace LHT.Tests;

/// <summary>
/// Map V5 — địa điểm chia sẻ với SQL Server thật và ba tài khoản A, B, C (+ người ngoài D): chặn, thu hồi, đổi quyền, rời nhóm / bị xoá;
/// mỗi tình huống kiểm API đọc, realtime (ai nhận gì) và tải lại sau khi lỡ sự kiện (client kết nối lại chỉ gọi API — không được trả lại
/// dữ liệu đã mất quyền). Thêm: bình chọn, quyền điểm hẹn, bản đồ bạn bè không lấy dữ liệu tài chính, app cũ gặp tin loại mới.
/// </summary>
public sealed class MapV5SharedPlacesTests : IAsyncLifetime
{
    private readonly string _dbName = $"LHT_MapV5_{Guid.NewGuid():N}";
    private readonly V5SocialRecordingRealtime _rt = new();

    private AppDbContext CreateDb() => new(new DbContextOptionsBuilder<AppDbContext>()
        .UseSqlServer(TestDb.ConnStr(_dbName)).AddInterceptors(new AuditInterceptor(TimeProvider.System)).Options);

    private sealed record Svc(AppDbContext Db, SharedPlaceService Places, ChatService Chat, PostService Posts, ModerationService Moderation, FriendService Friends) : IAsyncDisposable
    {
        public ValueTask DisposeAsync() => Db.DisposeAsync();
    }

    private Svc Make()
    {
        var db = CreateDb();
        var lookup = new SocialLookup(db, _rt);
        var notif = new NotificationService(db, _rt, new V5SocialNoopPush(), lookup);
        var streaks = new PostStreakService(db, _rt, Microsoft.Extensions.Logging.Abstractions.NullLogger<PostStreakService>.Instance);
        return new Svc(db, new SharedPlaceService(db, lookup, _rt), new ChatService(db, lookup, _rt), new PostService(db, lookup, notif, _rt, streaks),
            new ModerationService(db, lookup, TimeProvider.System, _rt, streaks), new FriendService(db, lookup, notif, _rt));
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
        db.Users.Add(new User { Id = id, Email = $"{name}@mapv5.local", Username = name.ToLowerInvariant(), PasswordHash = "x", DisplayName = name });
        await db.SaveChangesAsync();
        return id;
    }

    private async Task FriendsAsync(Guid a, params Guid[] others)
    {
        await using var db = CreateDb();
        foreach (var o in others)
            db.Set<Friendship>().Add(new Friendship { Id = Guid.CreateVersion7(), RequesterId = a, AddresseeId = o, Status = FriendshipStatus.Accepted, AcceptedAt = DateTimeOffset.UtcNow });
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

    /// <summary>Ba tài khoản bạn bè của nhau trong một nhóm (A trưởng nhóm) + D bạn của A, ngoài nhóm.</summary>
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

    private static SharePlaceRequest Pin(string name = "Cà phê Góc Phố", double lat = 21.0285114, double lng = 105.8542219, PlacePrecision p = PlacePrecision.Exact)
        => new(Guid.CreateVersion7(), name, "Hoàn Kiếm", lat, lng, p);

    private async Task<MessageDto> SharePinAsync(Guid me, Guid room, SharePlaceRequest? req = null)
    {
        await using var s = Make();
        return await s.Places.SharePinAsync(me, room, req ?? Pin(), default);
    }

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

    private int Events(Guid user, string method) => _rt.Sent.Count(x => x.User == user && x.Method == method);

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

    // ───────────────────────────── Ghim tĩnh: đọc, realtime, idempotent, làm tròn

    [Fact]
    public async Task P01_Pin_MembersOnly_Realtime_Idempotent_Rounded_FallbackForOldClients()
    {
        var (a, b, c, d, g) = await TrioAsync();
        var req = Pin(p: PlacePrecision.Approximate);
        var sent = await SharePinAsync(a, g, req);
        Assert.Equal(MessageType.Location, sent.Type);
        Assert.Equal(SharedPlaceService.PinFallback, sent.Content); // app cũ hiện câu này như tin chữ
        Assert.DoesNotContain("Góc Phố", sent.Content);
        Assert.DoesNotContain("21.0", sent.Content);
        Assert.Equal(21.03, sent.SharedPlace!.Latitude); // gần đúng → máy chủ làm tròn ~1 km
        Assert.Equal(105.85, sent.SharedPlace.Longitude);
        Assert.True(sent.SharedPlace.CanManage);

        // Realtime: A, B, C đều nhận đúng một tin; D (ngoài nhóm) không nhận
        foreach (var u in new[] { a, b, c }) Assert.Equal(1, Events(u, "MessageReceived"));
        Assert.Equal(0, Events(d, "MessageReceived"));
        var toB = _rt.Sent.Single(x => x.User == b && x.Method == "MessageReceived").Payload as MessageDto;
        Assert.False(toB!.SharedPlace!.CanManage);

        // Gửi lại cùng Id: không tạo trùng, không phát lại
        var again = await SharePinAsync(a, g, req);
        Assert.Equal(sent.Id, again.Id);
        Assert.Equal(1, Events(b, "MessageReceived"));

        // Đọc: thành viên thấy qua trang tin + danh sách phòng + từng địa điểm; người ngoài bị chặn ở mọi lối
        var page = await As(s => s.Chat.MessagesAsync(b, g, null, 30, default));
        Assert.Equal("Cà phê Góc Phố", page.Items.Single().SharedPlace!.Name);
        Assert.Single(await As(s => s.Places.ListForConversationAsync(c, g, null, default)));
        Assert.Equal(403, await StatusOf(() => As(s => s.Places.GetAsync(d, sent.SharedPlace.Id, default))));
        Assert.Equal(403, await StatusOf(() => As(s => s.Places.ListForConversationAsync(d, g, null, default))));
        Assert.Equal(403, await StatusOf(() => SharePinAsync(d, g)));

        // Không chuyển tiếp / gửi tay được tin loại địa điểm (chỉ qua API chia sẻ có kiểm tra)
        var forward = new SendMessageRequest(Guid.CreateVersion7(), MessageType.Text, null, null, null, sent.Id);
        Assert.Equal(422, await StatusOf(() => As(s => s.Chat.SendAsync(b, g, forward, default))));
        Assert.Equal(422, await StatusOf(() => As(s => s.Chat.SendAsync(b, g, new SendMessageRequest(Guid.CreateVersion7(), MessageType.Location, "x", null, null), default))));
    }

    [Fact]
    public async Task P02_Validation_Coordinates_Name_Lengths()
    {
        var (a, _, _, _, g) = await TrioAsync();
        Assert.Equal(422, await StatusOf(() => SharePinAsync(a, g, Pin(lat: 0, lng: 0))));
        Assert.Equal(422, await StatusOf(() => SharePinAsync(a, g, Pin(lat: 91))));
        Assert.Equal(422, await StatusOf(() => SharePinAsync(a, g, Pin(lat: double.NaN))));
        Assert.Equal(422, await StatusOf(() => SharePinAsync(a, g, Pin(name: "   "))));
        Assert.Equal(422, await StatusOf(() => SharePinAsync(a, g, Pin(name: new string('a', 151)))));
        Assert.Equal(422, await StatusOf(() => SharePinAsync(a, g, new SharePlaceRequest(Guid.CreateVersion7(), "Không toạ độ"))));
        Assert.Equal(422, await StatusOf(() => SharePinAsync(a, g, Pin() with { Precision = (PlacePrecision)9 })));
        var exact = await SharePinAsync(a, g, Pin(lat: 21.0285114, lng: 105.8542219));
        Assert.Equal(21.02851, exact.SharedPlace!.Latitude); // chính xác: 5 chữ số (~1 m), không lưu chi tiết hơn
    }

    // ───────────────────────────── Chặn

    [Fact]
    public async Task B01_Block_HidesBothWays_NoRealtime_NoDirectShare_Backfill()
    {
        var (a, b, c, _, g) = await TrioAsync();
        var old = await SharePinAsync(a, g);
        var meeting = await As(s => s.Places.CreateMeetingAsync(a, g, new SharePlaceRequest(Guid.CreateVersion7(), "Ăn tối", MeetAt: DateTimeOffset.UtcNow.AddDays(2)), default));
        await Do(s => s.Places.RsvpAsync(c, meeting.SharedPlace!.Id, RsvpStatus.Going, default));
        var direct = await RoomAsync(ConversationType.Direct, a, c);

        // C chặn A (C "offline" — không nhận sự kiện nào về việc này)
        await Do(s => s.Moderation.BlockAsync(c, a, default));
        var before = _rt.Sent.Count;

        // Ghim mới của A: B nhận, C không; ghim của C: A không nhận
        await SharePinAsync(a, g);
        var after = _rt.Sent.Skip(before).ToList();
        Assert.Contains(after, x => x.User == b && x.Method == "MessageReceived");
        Assert.DoesNotContain(after, x => x.User == c);
        var mark = _rt.Sent.Count;
        await SharePinAsync(c, g);
        Assert.DoesNotContain(_rt.Sent.Skip(mark), x => x.User == a);
        Assert.Contains(_rt.Sent.Skip(mark), x => x.User == b);

        // Tải lại sau khi chặn (C kết nối lại): không còn thấy gì của A ở mọi lối đọc
        Assert.Equal(404, await StatusOf(() => As(s => s.Places.GetAsync(c, old.SharedPlace!.Id, default))));
        Assert.DoesNotContain(await As(s => s.Places.ListForConversationAsync(c, g, null, default)), x => x.OwnerId == a);
        Assert.DoesNotContain((await As(s => s.Chat.MessagesAsync(c, g, null, 50, default))).Items, m => m.SenderId == a);
        Assert.DoesNotContain(await As(s => s.Places.FriendMapAsync(c, default)), x => x.Owner.Id == a);
        Assert.DoesNotContain(await As(s => s.Places.FriendMapAsync(a, default)), x => x.Owner.Id == c);
        // Phía A cũng không thấy C: trả lời điểm hẹn của C bị ẩn khỏi danh sách A xem (B vẫn thấy)
        Assert.DoesNotContain((await As(s => s.Places.GetAsync(a, meeting.SharedPlace!.Id, default))).Rsvps!, r => r.UserId == c);
        Assert.Contains((await As(s => s.Places.GetAsync(b, meeting.SharedPlace!.Id, default))).Rsvps!, r => r.UserId == c);
        // Phòng 1-1 có chặn: không gửi được (cả hai chiều)
        Assert.Equal(403, await StatusOf(() => SharePinAsync(a, direct)));
        Assert.Equal(403, await StatusOf(() => SharePinAsync(c, direct)));
    }

    // ───────────────────────────── Thu hồi

    [Fact]
    public async Task R01_Revoke_RemovesForRecipients_Realtime_Backfill_RecallPath_Permissions()
    {
        var (a, b, c, _, g) = await TrioAsync();
        var pin = await SharePinAsync(a, g);
        var id = pin.SharedPlace!.Id;
        Assert.Contains(await As(s => s.Places.FriendMapAsync(b, default)), x => x.Id == id);

        // B (thành viên thường) không thu hồi được của A
        Assert.Equal(403, await StatusOf(() => Do(s => s.Places.RevokeAsync(b, id, default))));

        await Do(s => s.Places.RevokeAsync(a, id, default));
        foreach (var u in new[] { a, b, c })
        {
            Assert.Equal(1, Events(u, "SharedPlaceRemoved"));
            Assert.Contains(_rt.Sent, x => x.User == u && x.Method == "MessageUpdated" && x.Payload is MessageDto { IsRecalled: true });
        }
        // Tải lại (kể cả người lỡ sự kiện): không còn địa điểm, tin chỉ còn dấu "đã thu hồi"
        Assert.Equal(404, await StatusOf(() => As(s => s.Places.GetAsync(b, id, default))));
        Assert.Empty(await As(s => s.Places.ListForConversationAsync(c, g, null, default)));
        var msg = (await As(s => s.Chat.MessagesAsync(c, g, null, 30, default))).Items.Single();
        Assert.True(msg.IsRecalled);
        Assert.Null(msg.SharedPlace);
        Assert.Equal(ChatService.RecalledText, msg.Content);
        Assert.DoesNotContain(await As(s => s.Places.FriendMapAsync(b, default)), x => x.Id == id);
        await using (var db = CreateDb())
            Assert.NotNull((await db.Set<SharedPlace>().IgnoreQueryFilters().SingleAsync(x => x.Id == id)).DeletedAt); // xoá mềm

        // Thu hồi qua "thu hồi tin nhắn" thường cũng thu hồi địa điểm
        var pin2 = await SharePinAsync(b, g);
        await Do(s => s.Chat.RecallAsync(b, g, pin2.Id, default));
        Assert.Equal(404, await StatusOf(() => As(s => s.Places.GetAsync(c, pin2.SharedPlace!.Id, default))));
        Assert.Equal(2, Events(c, "SharedPlaceRemoved"));
    }

    // ───────────────────────────── Đổi quyền

    [Fact]
    public async Task G01_RoleChange_AdminCanManage_DemotedLosesImmediately()
    {
        var (a, b, c, _, g) = await TrioAsync();
        var vote = await As(s => s.Places.CreateVoteAsync(a, g, VoteReq(), default));
        var pinB = await SharePinAsync(b, g);
        var meeting = await As(s => s.Places.CreateMeetingAsync(a, g, new SharePlaceRequest(Guid.CreateVersion7(), "Họp lớp", MeetAt: DateTimeOffset.UtcNow.AddDays(3)), default));

        // C thành viên thường: không đóng / sửa / thu hồi của người khác
        Assert.Equal(403, await StatusOf(() => As(s => s.Places.CloseVoteAsync(c, vote.SharedPlace!.Id, default))));
        Assert.Equal(403, await StatusOf(() => As(s => s.Places.UpdateMeetingAsync(c, meeting.SharedPlace!.Id, new UpdateMeetingRequest(Name: "Đổi"), default))));
        Assert.Equal(403, await StatusOf(() => Do(s => s.Places.RevokeAsync(c, pinB.SharedPlace!.Id, default))));
        Assert.False((await As(s => s.Places.GetAsync(c, vote.SharedPlace!.Id, default))).CanManage);

        // A cấp quản trị cho C → có hiệu lực ngay ở API đọc + thao tác
        await Do(s => s.Chat.SetMemberRoleAsync(a, g, c, new SetMemberRoleRequest(MemberRole.Admin), default));
        Assert.True((await As(s => s.Places.GetAsync(c, vote.SharedPlace!.Id, default))).CanManage);
        var renamed = await As(s => s.Places.UpdateMeetingAsync(c, meeting.SharedPlace!.Id, new UpdateMeetingRequest(Name: "Họp lớp 12A"), default));
        Assert.Equal("Họp lớp 12A", renamed.Name);
        Assert.Contains(_rt.Sent, x => x.User == b && x.Method == "SharedPlaceUpdated" && x.Payload is SharedPlaceDto { Name: "Họp lớp 12A", CanManage: false });

        // Thu hồi quyền → mất ngay (không cần đăng nhập lại / kết nối lại)
        await Do(s => s.Chat.SetMemberRoleAsync(a, g, c, new SetMemberRoleRequest(MemberRole.Editor), default));
        Assert.False((await As(s => s.Places.GetAsync(c, vote.SharedPlace!.Id, default))).CanManage);
        Assert.Equal(403, await StatusOf(() => As(s => s.Places.CloseVoteAsync(c, vote.SharedPlace!.Id, default))));
        Assert.Equal(403, await StatusOf(() => Do(s => s.Places.RevokeAsync(c, pinB.SharedPlace!.Id, default))));
        // Trưởng nhóm vẫn quản lý được nội dung của người khác
        await Do(s => s.Places.RevokeAsync(a, pinB.SharedPlace!.Id, default));
        Assert.Equal(404, await StatusOf(() => As(s => s.Places.GetAsync(b, pinB.SharedPlace!.Id, default))));
    }

    // ───────────────────────────── Rời nhóm / bị xoá khỏi nhóm + kết nối lại

    [Fact]
    public async Task L01_LeaveAndKick_NoEvents_ReconnectGetsNothing_VotesNoLongerCount_OwnerCanStillRevoke()
    {
        var (a, b, c, d, g) = await TrioAsync();
        var vote = await As(s => s.Places.CreateVoteAsync(a, g, VoteReq(), default));
        var vid = vote.SharedPlace!.Id;
        var opt = vote.SharedPlace.Options![0].Id;
        await Do(s => s.Places.CastVoteAsync(b, vid, opt, default));
        await Do(s => s.Places.CastVoteAsync(c, vid, opt, default));
        var pinB = await SharePinAsync(b, g);
        var oldA = await SharePinAsync(a, g);

        // B rời nhóm (đang offline: lỡ mọi sự kiện sau đó)
        await Do(s => s.Chat.LeaveGroupAsync(b, g, default));
        var mark = _rt.Sent.Count;
        await SharePinAsync(a, g);
        await Do(s => s.Places.CastVoteAsync(c, vid, vote.SharedPlace.Options[1].Id, default));
        Assert.DoesNotContain(_rt.Sent.Skip(mark), x => x.User == b);

        // B kết nối lại: mọi lối đọc / ghi bị từ chối, không lấy lại được địa điểm cũ
        Assert.Equal(403, await StatusOf(() => As(s => s.Places.GetAsync(b, oldA.SharedPlace!.Id, default))));
        Assert.Equal(403, await StatusOf(() => As(s => s.Places.ListForConversationAsync(b, g, null, default))));
        Assert.Equal(403, await StatusOf(() => As(s => s.Chat.MessagesAsync(b, g, null, 30, default))));
        Assert.Equal(403, await StatusOf(() => Do(s => s.Chat.EnsureMemberAsync(b, g, default)))); // ChatHub.JoinConversation
        Assert.Equal(403, await StatusOf(() => As(s => s.Places.CastVoteAsync(b, vid, opt, default))));
        Assert.DoesNotContain(await As(s => s.Places.FriendMapAsync(b, default)), x => x.ConversationId == g);
        // Phiếu của B không còn được tính
        var now = await As(s => s.Places.GetAsync(a, vid, default));
        Assert.Equal(1, now.TotalVotes);
        // Người tạo vẫn thu hồi được dữ liệu của mình sau khi rời; thành viên còn lại nhận sự kiện
        await Do(s => s.Places.RevokeAsync(b, pinB.SharedPlace!.Id, default));
        Assert.Equal(1, Events(c, "SharedPlaceRemoved"));
        Assert.Equal(404, await StatusOf(() => As(s => s.Places.GetAsync(c, pinB.SharedPlace!.Id, default))));

        // C bị trưởng nhóm xoá khỏi nhóm: giống rời nhóm
        await Do(s => s.Chat.RemoveMemberAsync(a, g, c, default));
        mark = _rt.Sent.Count;
        await As(s => s.Places.AddGroupPlaceAsync(a, g, new SharePlaceRequest(Guid.CreateVersion7(), "Quán bún", null, 21.03, 105.85), default));
        Assert.DoesNotContain(_rt.Sent.Skip(mark), x => x.User == c);
        Assert.Equal(403, await StatusOf(() => As(s => s.Places.ListForConversationAsync(c, g, SharedPlaceKind.GroupPlace, default))));
        Assert.Equal(403, await StatusOf(() => As(s => s.Places.GetAsync(c, vid, default))));
        Assert.Equal(0, Events(d, "SharedPlaceUpdated"));
    }

    // ───────────────────────────── Bình chọn

    private static SharePlaceRequest VoteReq() => new(Guid.CreateVersion7(), "Tối thứ 7 đi đâu?", Options:
    [
        new PlaceInput("Lẩu nấm", null, 21.02, 105.80),
        new PlaceInput("Bún chả", "Hàng Mành", null, null),
    ]);

    [Fact]
    public async Task V01_Vote_OnePerMember_Change_Withdraw_AddOption_Close()
    {
        var (a, b, c, _, g) = await TrioAsync();
        var vote = (await As(s => s.Places.CreateVoteAsync(a, g, VoteReq(), default))).SharedPlace!;
        Assert.Equal(2, vote.Options!.Count);
        Assert.Null(vote.Latitude);
        var (o1, o2) = (vote.Options[0].Id, vote.Options[1].Id);

        await Do(s => s.Places.CastVoteAsync(b, vote.Id, o1, default));
        var changed = await As(s => s.Places.CastVoteAsync(b, vote.Id, o2, default)); // đổi phiếu, không thêm phiếu
        Assert.Equal(1, changed.TotalVotes);
        Assert.Equal(o2, changed.MyVoteOptionId);
        Assert.Equal([0, 1], changed.Options!.Select(o => o.Votes));
        await Do(s => s.Places.CastVoteAsync(b, vote.Id, o2, default)); // bầu lại y hệt: vẫn một phiếu
        var withC = await As(s => s.Places.CastVoteAsync(c, vote.Id, o2, default));
        Assert.Equal(2, withC.TotalVotes);
        Assert.Null((await As(s => s.Places.GetAsync(a, vote.Id, default))).MyVoteOptionId);
        await using (var db = CreateDb())
            Assert.Equal(1, await db.Set<SharedPlaceVote>().CountAsync(v => v.SharedPlaceId == vote.Id && v.VoterUserId == b));
        // Rút phiếu
        Assert.Equal(1, (await As(s => s.Places.CastVoteAsync(b, vote.Id, null, default))).TotalVotes);

        // Lựa chọn của bình chọn khác → 422; thành viên thêm địa điểm
        var other = (await As(s => s.Places.CreateVoteAsync(a, g, VoteReq(), default))).SharedPlace!;
        Assert.Equal(422, await StatusOf(() => As(s => s.Places.CastVoteAsync(b, vote.Id, other.Options![0].Id, default))));
        var added = await As(s => s.Places.AddVoteOptionAsync(c, vote.Id, new PlaceInput("Phở cuốn", null, 21.04, 105.84, PlacePrecision.Approximate), default));
        Assert.Equal(3, added.Options!.Count);
        Assert.Contains(_rt.Sent, x => x.User == b && x.Method == "SharedPlaceUpdated");

        // Đóng (người tạo): không bầu / đổi / thêm nữa; đóng lần hai không lỗi
        var closed = await As(s => s.Places.CloseVoteAsync(a, vote.Id, default));
        Assert.NotNull(closed.ClosedAt);
        Assert.Equal(409, await StatusOf(() => As(s => s.Places.CastVoteAsync(b, vote.Id, o1, default))));
        Assert.Equal(409, await StatusOf(() => As(s => s.Places.AddVoteOptionAsync(b, vote.Id, new PlaceInput("Thêm"), default))));
        Assert.Equal(closed.ClosedAt, (await As(s => s.Places.CloseVoteAsync(a, vote.Id, default))).ClosedAt);

        // Số lựa chọn: 2–10
        Assert.Equal(422, await StatusOf(() => As(s => s.Places.CreateVoteAsync(a, g, new SharePlaceRequest(Guid.CreateVersion7(), "Ít", Options: [new PlaceInput("Một")]), default))));
        var eleven = Enumerable.Range(1, 11).Select(i => new PlaceInput($"Nơi {i}")).ToList();
        Assert.Equal(422, await StatusOf(() => As(s => s.Places.CreateVoteAsync(a, g, new SharePlaceRequest(Guid.CreateVersion7(), "Nhiều", Options: eleven), default))));
    }

    // ───────────────────────────── Điểm hẹn

    [Fact]
    public async Task M01_Meeting_Permissions_Rsvp_TimeValidation()
    {
        var (a, b, c, d, g) = await TrioAsync();
        Assert.Equal(422, await StatusOf(() => As(s => s.Places.CreateMeetingAsync(a, g, new SharePlaceRequest(Guid.CreateVersion7(), "Không giờ"), default))));
        Assert.Equal(422, await StatusOf(() => As(s => s.Places.CreateMeetingAsync(a, g, new SharePlaceRequest(Guid.CreateVersion7(), "Xa quá", MeetAt: DateTimeOffset.UtcNow.AddYears(2)), default))));
        var at = DateTimeOffset.UtcNow.AddDays(1);
        var m = (await As(s => s.Places.CreateMeetingAsync(b, g, new SharePlaceRequest(Guid.CreateVersion7(), "Cafe sáng", "Nhà Thờ", 21.0288, 105.8490, MeetAt: at), default))).SharedPlace!;
        Assert.Equal(SharedPlaceKind.Meeting, m.Kind);
        Assert.Equal(SharedPlaceService.MeetingFallback, (await As(s => s.Chat.MessagesAsync(c, g, null, 30, default))).Items[0].Content);

        // Người tạo (B) và trưởng nhóm (A) sửa được; C không; người ngoài không đọc / trả lời được
        Assert.Equal(403, await StatusOf(() => As(s => s.Places.UpdateMeetingAsync(c, m.Id, new UpdateMeetingRequest(MeetAt: at.AddHours(1)), default))));
        var moved = await As(s => s.Places.UpdateMeetingAsync(b, m.Id, new UpdateMeetingRequest(MeetAt: at.AddHours(2)), default));
        Assert.Equal(at.AddHours(2).ToUnixTimeSeconds(), moved.MeetAt!.Value.ToUnixTimeSeconds());
        await Do(s => s.Places.UpdateMeetingAsync(a, m.Id, new UpdateMeetingRequest(ClearCoordinates: true), default));
        Assert.Null((await As(s => s.Places.GetAsync(c, m.Id, default))).Latitude);
        Assert.Equal(403, await StatusOf(() => As(s => s.Places.RsvpAsync(d, m.Id, RsvpStatus.Going, default))));

        // Trả lời: mỗi người một trạng thái, đổi được, bỏ được
        await Do(s => s.Places.RsvpAsync(c, m.Id, RsvpStatus.Maybe, default));
        var r = await As(s => s.Places.RsvpAsync(c, m.Id, RsvpStatus.Going, default));
        Assert.Equal(RsvpStatus.Going, r.MyRsvp);
        Assert.Single(r.Rsvps!);
        await Do(s => s.Places.RsvpAsync(a, m.Id, RsvpStatus.NotGoing, default));
        Assert.Equal(2, (await As(s => s.Places.GetAsync(b, m.Id, default))).Rsvps!.Count);
        Assert.Empty((await As(s => s.Places.RsvpAsync(c, m.Id, null, default))).Rsvps!.Where(x => x.UserId == c));
        // Sai loại
        Assert.Equal(409, await StatusOf(() => As(s => s.Places.CastVoteAsync(c, m.Id, null, default))));
    }

    // ───────────────────────────── Check-in gắn bài

    [Fact]
    public async Task C01_CheckIn_FollowsPostAudience_DeletePostRemoves()
    {
        var (a, b, c, _, _) = await TrioAsync();
        var postId = Guid.CreateVersion7();
        await Do(s => s.Posts.CreateAsync(a, new CreatePostRequest(postId, "Đi Đà Lạt", PostVisibility.Custom, [b], null, null, null, null, "Đà Lạt", null), default));
        Assert.Equal(403, await StatusOf(() => As(s => s.Places.SetCheckInAsync(b, postId, Pin("Hồ Xuân Hương", 11.9404, 108.4383), default))));
        var ci = await As(s => s.Places.SetCheckInAsync(a, postId, Pin("Hồ Xuân Hương", 11.9404, 108.4383), default));
        Assert.Equal(1, Events(b, "SharedPlaceUpdated"));
        Assert.Equal(0, Events(c, "SharedPlaceUpdated"));
        Assert.Equal("Hồ Xuân Hương", (await As(s => s.Posts.GetAsync(b, postId, default))).CheckIn!.Name);
        Assert.Equal(404, await StatusOf(() => As(s => s.Places.GetAsync(c, ci.Id, default))));
        Assert.Contains(await As(s => s.Places.FriendMapAsync(b, default)), x => x.Id == ci.Id && x.PostId == postId);
        Assert.DoesNotContain(await As(s => s.Places.FriendMapAsync(c, default)), x => x.Id == ci.Id);

        // Đổi đối tượng → C thấy; đổi lại → C mất ngay
        await Do(s => s.Posts.UpdateAsync(a, postId, new UpdatePostRequest("Đi Đà Lạt", PostVisibility.Friends, null, null, null, "Đà Lạt", null), default));
        Assert.Equal("Hồ Xuân Hương", (await As(s => s.Places.GetAsync(c, ci.Id, default))).Name);
        await Do(s => s.Posts.UpdateAsync(a, postId, new UpdatePostRequest("Đi Đà Lạt", PostVisibility.Private, null, null, null, "Đà Lạt", null), default));
        Assert.Equal(404, await StatusOf(() => As(s => s.Places.GetAsync(c, ci.Id, default))));
        Assert.Equal(404, await StatusOf(() => As(s => s.Places.GetAsync(b, ci.Id, default))));
        await Do(s => s.Posts.UpdateAsync(a, postId, new UpdatePostRequest("Đi Đà Lạt", PostVisibility.Friends, null, null, null, "Đà Lạt", null), default));

        // Xoá bài → check-in biến mất với mọi người (API + bản đồ bạn bè)
        await Do(s => s.Posts.DeleteAsync(a, postId, default));
        Assert.Equal(404, await StatusOf(() => As(s => s.Places.GetAsync(b, ci.Id, default))));
        Assert.DoesNotContain(await As(s => s.Places.FriendMapAsync(b, default)), x => x.Id == ci.Id);
    }

    // ───────────────────────────── Bản đồ bạn bè

    [Fact]
    public async Task F01_FriendMap_OnlyExplicitShares_NeverFinancialHistory_FriendsOnly()
    {
        var (a, b, _, _, g) = await TrioAsync();
        var stranger = await UserAsync("S");
        await using (var db = CreateDb())
        {
            // Lịch sử tài chính của A có toạ độ: giao dịch, nơi quen, chuyến đi — KHÔNG được xuất hiện trên bản đồ bạn bè
            var acc = Guid.CreateVersion7();
            db.Set<Account>().Add(new Account { Id = acc, UserId = a, Name = "Ví", Type = AccountType.Cash, CurrencyCode = "VND" });
            db.Set<Transaction>().Add(new Transaction
            {
                Id = Guid.CreateVersion7(), UserId = a, AccountId = acc, Type = TransactionType.Expense, Amount = 80_000, CurrencyCode = "VND",
                OccurredAt = DateTimeOffset.UtcNow, Location = "Nhà riêng", Latitude = 21.01, Longitude = 105.81,
            });
            db.Set<FavoritePlace>().Add(new FavoritePlace { Id = Guid.CreateVersion7(), UserId = a, Name = "Công ty", Lat = 21.02, Lng = 105.82 });
            db.Set<Trip>().Add(new Trip { Id = Guid.CreateVersion7(), UserId = a, Name = "Huế", StartDate = new DateOnly(2026, 12, 1), EndDate = new DateOnly(2026, 12, 3), VisitsJson = "[{\"name\":\"Đại Nội\",\"lat\":16.47,\"lng\":107.58}]" });
            // Người lạ (không phải bạn của B) trong cùng nhóm
            db.Set<ConversationMember>().Add(new ConversationMember { Id = Guid.CreateVersion7(), ConversationId = g, MemberUserId = stranger, Role = MemberRole.Editor });
            await db.SaveChangesAsync();
        }
        Assert.Empty(await As(s => s.Places.FriendMapAsync(b, default)));

        var pin = await SharePinAsync(a, g);
        var place = await As(s => s.Places.AddGroupPlaceAsync(a, g, new SharePlaceRequest(Guid.CreateVersion7(), "Quán quen nhóm", null, 21.04, 105.86, PlacePrecision.Approximate), default));
        await As(s => s.Places.AddGroupPlaceAsync(a, g, new SharePlaceRequest(Guid.CreateVersion7(), "Không toạ độ"), default)); // không có trên bản đồ
        await As(s => s.Places.CreateVoteAsync(a, g, VoteReq(), default)); // bình chọn: đề xuất, không phải điểm đã chia sẻ
        var strangerPin = await SharePinAsync(stranger, g);

        var map = await As(s => s.Places.FriendMapAsync(b, default));
        Assert.Equal(new[] { pin.SharedPlace!.Id, place.Id }.OrderBy(x => x), map.Select(x => x.Id).OrderBy(x => x));
        Assert.DoesNotContain(map, x => x.Name is "Nhà riêng" or "Công ty" or "Đại Nội");
        Assert.DoesNotContain(map, x => x.Id == strangerPin.SharedPlace!.Id); // vẫn thấy trong chat, không lên bản đồ bạn bè
        Assert.Equal(21.04, map.Single(x => x.Id == place.Id).Latitude);
        Assert.Contains((await As(s => s.Chat.MessagesAsync(b, g, null, 30, default))).Items, m => m.SharedPlace?.Id == strangerPin.SharedPlace!.Id);

        // Huỷ kết bạn → mất khỏi bản đồ bạn bè ngay
        await Do(s => s.Friends.UnfriendAsync(b, a, default));
        Assert.Empty(await As(s => s.Places.FriendMapAsync(b, default)));
    }

    // ───────────────────────────── Gửi lại sau khi mất phản hồi (M5-01)

    private async Task<(int Places, int Messages, int Push, int Events)> SideEffectsAsync(Guid room)
    {
        await using var db = CreateDb();
        var messages = await db.Set<Message>().Where(m => m.ConversationId == room).Select(m => m.Id).ToListAsync();
        return (await db.Set<SharedPlace>().CountAsync(s => s.ConversationId == room), messages.Count,
            await db.Set<PushOutbox>().CountAsync(o => messages.Contains(o.MessageId)),
            _rt.Sent.Count(x => x.Method is "MessageReceived" or "SharedPlaceUpdated"));
    }

    [Theory]
    [InlineData(SharedPlaceKind.Pin)]
    [InlineData(SharedPlaceKind.Meeting)]
    [InlineData(SharedPlaceKind.Vote)]
    [InlineData(SharedPlaceKind.GroupPlace)]
    public async Task S01_RetrySameId_StoredOnce_NoRepeatedSideEffects_NewIdIsANewShare(SharedPlaceKind kind)
    {
        var (a, _, _, _, g) = await TrioAsync();
        SharePlaceRequest Req() => kind switch
        {
            SharedPlaceKind.Vote => VoteReq(),
            SharedPlaceKind.Meeting => Pin("Họp lớp") with { MeetAt = DateTimeOffset.UtcNow.AddDays(2) },
            _ => Pin(),
        };
        Task<SharedPlaceDto> Send(SharePlaceRequest r) => As(async s => kind switch
        {
            SharedPlaceKind.Meeting => (await s.Places.CreateMeetingAsync(a, g, r, default)).SharedPlace!,
            SharedPlaceKind.Vote => (await s.Places.CreateVoteAsync(a, g, r, default)).SharedPlace!,
            SharedPlaceKind.GroupPlace => await s.Places.AddGroupPlaceAsync(a, g, r, default),
            _ => (await s.Places.SharePinAsync(a, g, r, default)).SharedPlace!,
        });

        var req = Req();
        var first = await Send(req);
        var once = await SideEffectsAsync(g);
        Assert.Equal((1, kind == SharedPlaceKind.GroupPlace ? 0 : 1, kind == SharedPlaceKind.GroupPlace ? 0 : 2), (once.Places, once.Messages, once.Push));

        // Gửi lại cùng Id (kể cả đã sửa nội dung): trả bản đã lưu, không thêm bản ghi / tin / thông báo đẩy / sự kiện
        Assert.Equal(first.Id, (await Send(req)).Id);
        Assert.Equal(first.Name, (await Send(req with { Name = "Tên đã sửa" })).Name);
        Assert.Equal(once, await SideEffectsAsync(g));

        // Hai yêu cầu cùng Id song song → vẫn một bản
        var par = Req();
        var both = await Task.WhenAll(Send(par), Send(par));
        Assert.Equal(both[0].Id, both[1].Id);
        var twice = await SideEffectsAsync(g);
        Assert.Equal((once.Places * 2, once.Messages * 2, once.Push * 2, once.Events * 2), twice);

        // Chủ ý gửi lại cùng nội dung bằng Id mới → bản thứ ba hợp lệ
        await Send(par with { Id = Guid.CreateVersion7() });
        Assert.Equal(3, (await SideEffectsAsync(g)).Places);
    }

    [Fact]
    public async Task S02_CheckIn_PutIsPerPost_RetryUpdatesInPlace()
    {
        var (a, _, _, _, _) = await TrioAsync();
        var postId = Guid.CreateVersion7();
        await using (var db = CreateDb())
        {
            db.Set<Post>().Add(new Post { Id = postId, AuthorId = a, Content = "x", Visibility = PostVisibility.Friends });
            await db.SaveChangesAsync();
        }
        var first = await As(s => s.Places.SetCheckInAsync(a, postId, Pin("Lần 1"), default));
        var second = await As(s => s.Places.SetCheckInAsync(a, postId, Pin("Lần 2"), default));
        Assert.Equal((first.Id, "Lần 2"), (second.Id, second.Name));
        await using var check = CreateDb();
        Assert.Equal(1, await check.Set<SharedPlace>().CountAsync(s => s.PostId == postId));
    }

    [Fact]
    public async Task S05_CheckIn_NarrowedOrDeletedPost_TellsOnlyThoseWhoLostAccess()
    {
        var (a, b, c, d, _) = await TrioAsync();
        var postId = Guid.CreateVersion7();
        await using (var db = CreateDb())
        {
            db.Set<Post>().Add(new Post { Id = postId, AuthorId = a, Content = "x", Visibility = PostVisibility.Friends });
            await db.SaveChangesAsync();
        }
        await As(s => s.Places.SetCheckInAsync(a, postId, Pin(), default));
        const string removed = "SharedPlaceRemoved";
        await As(s => s.Posts.UpdateAsync(a, postId, new UpdatePostRequest("x", PostVisibility.Custom, [b], null, null, null, null), default));
        Assert.Equal((0, 1, 1), (Events(b, removed), Events(c, removed), Events(d, removed)));
        Assert.DoesNotContain("Góc Phố", System.Text.Json.JsonSerializer.Serialize(_rt.Sent.Where(x => x.Method == removed).Select(x => x.Payload)));
        await Do(s => s.Posts.DeleteAsync(a, postId, default));
        Assert.Equal((1, 1, 1), (Events(b, removed), Events(c, removed), Events(d, removed)));
    }

    // ───────────────────────────── Trần 200 / 500 (M5-04, M5-05)

    private async Task SeedAsync(Guid owner, Guid room, SharedPlaceKind kind, int n, DateTimeOffset at)
    {
        await using var db = CreateDb();
        for (var i = 0; i < n; i++)
            db.Set<SharedPlace>().Add(new SharedPlace
            {
                Id = Guid.NewGuid(), UserId = owner, ConversationId = room, Kind = kind, Name = $"Nơi {i}", Latitude = 21.02, Longitude = 105.85,
                Precision = PlacePrecision.Exact, CreatedAt = at,
            });
        await db.SaveChangesAsync();
    }

    [Fact]
    public async Task S03_GroupLimit200_ClearError_RetryOfStoredOneStillAnswers()
    {
        var (a, _, _, _, g) = await TrioAsync();
        await SeedAsync(a, g, SharedPlaceKind.GroupPlace, 199, DateTimeOffset.UtcNow.AddDays(-1));
        var last = Pin("Thứ 200");
        await As(s => s.Places.AddGroupPlaceAsync(a, g, last, default));
        Assert.Equal(422, await StatusOf(() => As(s => s.Places.AddGroupPlaceAsync(a, g, Pin("Thứ 201"), default))));
        Assert.Equal(last.Id, (await As(s => s.Places.AddGroupPlaceAsync(a, g, last, default))).Id); // mất phản hồi đúng lúc chạm trần
        var list = await As(s => s.Places.ListForConversationAsync(a, g, SharedPlaceKind.GroupPlace, default));
        Assert.Equal(200, list.Count);
        Assert.DoesNotContain(list, x => x.Name == "Thứ 201");
    }

    [Fact]
    public async Task S04_FriendMap_499_500_501_EqualTimes_StableNewestFirst()
    {
        var (a, b, _, _, g) = await TrioAsync();
        var at = new DateTimeOffset(2026, 12, 20, 1, 0, 0, TimeSpan.Zero);
        Task<List<FriendMapItemDto>> Map() => As(s => s.Places.FriendMapAsync(b, default));
        await SeedAsync(a, g, SharedPlaceKind.GroupPlace, 499, at);
        Assert.Equal(499, (await Map()).Count);
        // Check-in cùng thời điểm: hai nguồn gộp lại vẫn một thứ tự
        await using (var db = CreateDb())
        {
            for (var i = 0; i < 2; i++)
            {
                var post = Guid.CreateVersion7();
                db.Set<Post>().Add(new Post { Id = post, AuthorId = a, Content = "x", Visibility = PostVisibility.Friends });
                db.Set<SharedPlace>().Add(new SharedPlace
                {
                    Id = Guid.NewGuid(), UserId = a, PostId = post, Kind = SharedPlaceKind.CheckIn, Name = "Check-in", Latitude = 21.02, Longitude = 105.85,
                    Precision = PlacePrecision.Exact, CreatedAt = at,
                });
                await db.SaveChangesAsync();
                Assert.Equal(500, (await Map()).Count); // 500 rồi 501 bản ghi
            }
        }
        await SeedAsync(a, g, SharedPlaceKind.Pin, 60, at);
        var newest = (await SharePinAsync(a, g)).SharedPlace!.Id;

        // Thứ tự chuẩn của SQL Server cho (thời điểm, Id) trên toàn bộ dữ liệu → trần phải cắt đúng 500 dòng đầu
        List<Guid> expected;
        await using (var db = CreateDb())
            expected = await db.Set<SharedPlace>().Where(s => s.UserId == a).OrderByDescending(s => s.CreatedAt).ThenByDescending(s => s.Id)
                .Take(SharedPlaceService.FriendMapMax).Select(s => s.Id).ToListAsync();
        var got = (await Map()).Select(x => x.Id).ToList();
        Assert.Equal(newest, got[0]);
        Assert.Equal(expected, got);
    }
}
