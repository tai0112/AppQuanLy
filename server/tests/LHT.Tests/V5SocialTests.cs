using System.Collections.Concurrent;
using System.Data.Common;
using LHT.Application.Abstractions;
using LHT.Application.Common;
using LHT.Application.Features;
using LHT.Application.Features.Social;
using LHT.Domain.Entities;
using LHT.Domain.Enums;
using LHT.Infrastructure.Persistence;
using Microsoft.EntityFrameworkCore;
using Microsoft.EntityFrameworkCore.Diagnostics;
using Xunit;

namespace LHT.Tests;

/// <summary>Ghi lại sự kiện realtime để kiểm tra ai nhận gì.</summary>
internal sealed class V5SocialRecordingRealtime : IRealtimeNotifier
{
    public readonly ConcurrentQueue<(Guid User, string Method, object Payload)> Sent = new();
    public Task ToUsersChatAsync(IEnumerable<Guid> userIds, string method, object payload, CancellationToken ct = default) => ToUsersAsync(userIds, method, payload, ct);
    public Task ToUsersAsync(IEnumerable<Guid> userIds, string method, object payload, CancellationToken ct = default)
    {
        foreach (var u in userIds) Sent.Enqueue((u, method, payload));
        return Task.CompletedTask;
    }
    public bool IsOnline(Guid userId) => true; // không đi đường push
}

internal sealed class V5SocialNoopPush : IPushSender
{
    public Task SendAsync(Guid userId, string title, string? body, object? data, CancellationToken ct = default) => Task.CompletedTask;
}

/// <summary>Đếm số câu lệnh SQL (kiểm tra không N+1).</summary>
internal sealed class V5SocialCommandCounter : DbCommandInterceptor
{
    public int Count;
    public override ValueTask<InterceptionResult<DbDataReader>> ReaderExecutingAsync(DbCommand command, CommandEventData eventData, InterceptionResult<DbDataReader> result, CancellationToken ct = default)
    {
        Interlocked.Increment(ref Count);
        return base.ReaderExecutingAsync(command, eventData, result, ct);
    }
}

/// <summary>
/// V5 — Bảng tin/cảm xúc (F01–F07, F13, F14, F18) và Bạn bè/chặn (FB05–FB07, FB12, FB13, FB20–FB23, FB27) chạy với SQL Server thật.
/// </summary>
public sealed class V5SocialTests : IAsyncLifetime
{
    private readonly string _dbName = $"LHT_V5Social_{Guid.NewGuid():N}";
    private readonly V5SocialRecordingRealtime _rt = new();

    private AppDbContext CreateDb(V5SocialCommandCounter? counter = null)
    {
        var b = new DbContextOptionsBuilder<AppDbContext>()
            .UseSqlServer(TestDb.ConnStr(_dbName))
            .AddInterceptors(new AuditInterceptor(TimeProvider.System));
        if (counter is not null) b.AddInterceptors(counter);
        return new AppDbContext(b.Options);
    }

    private sealed record Svc(AppDbContext Db, PostService Posts, FriendService Friends, ModerationService Moderation, ChatService Chat) : IAsyncDisposable
    {
        public ValueTask DisposeAsync() => Db.DisposeAsync();
    }

    private Svc Make(V5SocialCommandCounter? counter = null)
    {
        var db = CreateDb(counter);
        var lookup = new SocialLookup(db, _rt);
        var notif = new NotificationService(db, _rt, new V5SocialNoopPush(), lookup);
        var streaks = new PostStreakService(db, _rt, Microsoft.Extensions.Logging.Abstractions.NullLogger<PostStreakService>.Instance);
        return new Svc(db, new PostService(db, lookup, notif, _rt, streaks), new FriendService(db, lookup, notif, _rt),
            new ModerationService(db, lookup, TimeProvider.System, _rt, streaks), new ChatService(db, lookup, _rt));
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

    private async Task<Guid> UserAsync(string tag)
    {
        await using var db = CreateDb();
        var id = Guid.CreateVersion7();
        var name = $"{tag}{id.ToString("N")[^10..]}";
        db.Users.Add(new User { Id = id, Email = $"{name}@test.local", Username = name.ToLowerInvariant(), PasswordHash = "x", DisplayName = name });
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

    private async Task<Guid> PostAsync(Guid author, PostVisibility vis = PostVisibility.Friends, List<Guid>? audience = null)
    {
        await using var s = Make();
        var id = Guid.CreateVersion7();
        await s.Posts.CreateAsync(author, new CreatePostRequest(id, "Xin chào", vis, audience, null, null, null, null, null, null), default);
        return id;
    }

    private async Task<int> StoredCountAsync(Guid postId)
    {
        await using var db = CreateDb();
        return await db.Set<Post>().Where(p => p.Id == postId).Select(p => p.ReactionCount).SingleAsync();
    }

    // ============================================================ Cảm xúc

    [Fact]
    public async Task F01_Breakdown_Totals_Match_And_Sorted_By_Count()
    {
        var author = await UserAsync("au");
        var plan = new[] { (ReactionKind.Like, 12), (ReactionKind.Love, 8), (ReactionKind.Haha, 5), (ReactionKind.Wow, 2), (ReactionKind.Sad, 1) };
        var reactors = new List<(Guid, ReactionKind)>();
        foreach (var (k, n) in plan)
            for (var i = 0; i < n; i++) reactors.Add((await UserAsync("r"), k));
        await FriendsAsync(author, reactors.Select(r => r.Item1).ToArray());
        var post = await PostAsync(author);
        foreach (var (u, k) in reactors)
        {
            await using var s = Make();
            await s.Posts.ReactAsync(u, post, k, default);
        }
        await using var v = Make();
        var dto = await v.Posts.GetAsync(author, post, default);
        Assert.Equal(28, dto.ReactionCount);
        Assert.Equal(28, await StoredCountAsync(post));
        Assert.Equal(plan.Select(p => (p.Item1, p.Item2)), dto.ReactionBreakdown!.Select(b => (b.Kind, b.Count)));
        Assert.Null(dto.MyReaction);
    }

    [Fact]
    public async Task F02_F03_F04_Add_Switch_Remove_Keep_Count_Consistent()
    {
        var author = await UserAsync("au");
        var me = await UserAsync("me");
        await FriendsAsync(author, me);
        var post = await PostAsync(author);
        await using var s = Make();

        var d = await s.Posts.ReactAsync(me, post, ReactionKind.Like, default);
        Assert.Equal(1, d.ReactionCount);
        Assert.Equal(ReactionKind.Like, d.MyReaction);
        Assert.Equal([new ReactionCountDto(ReactionKind.Like, 1)], d.ReactionBreakdown);

        d = await s.Posts.ReactAsync(me, post, ReactionKind.Love, default);
        Assert.Equal(1, d.ReactionCount); // đổi loại không tăng tổng
        Assert.Equal([new ReactionCountDto(ReactionKind.Love, 1)], d.ReactionBreakdown);

        d = await s.Posts.ReactAsync(me, post, null, default);
        Assert.Equal(0, d.ReactionCount);
        Assert.Empty(d.ReactionBreakdown!);
        d = await s.Posts.ReactAsync(me, post, null, default); // bỏ lần nữa không âm
        Assert.Equal(0, d.ReactionCount);
        Assert.Equal(0, await StoredCountAsync(post));
        Assert.Null(d.MyReaction);
    }

    [Fact]
    public async Task F05_F06_Rapid_And_Parallel_Reactions_End_Consistent()
    {
        var author = await UserAsync("au");
        var me = await UserAsync("me");
        await FriendsAsync(author, me);
        var post = await PostAsync(author);
        // F05: bấm liên tục 6 loại → trạng thái cuối là loại cuối cùng
        await using (var s = Make())
            foreach (var k in Enum.GetValues<ReactionKind>()) await s.Posts.ReactAsync(me, post, k, default);
        // F06: hai thiết bị cùng lúc (nhiều request song song) → đúng một cảm xúc của mình
        var tasks = Enumerable.Range(0, 8).Select(async i =>
        {
            await using var s = Make();
            await s.Posts.ReactAsync(me, post, i % 2 == 0 ? ReactionKind.Like : ReactionKind.Wow, default);
        });
        await Task.WhenAll(tasks);
        await using var db = CreateDb();
        Assert.Equal(1, await db.Set<Reaction>().CountAsync(r => r.TargetId == post && r.ReactorUserId == me));
        Assert.Equal(1, await StoredCountAsync(post));
    }

    [Fact]
    public async Task F07_Retry_Does_Not_Inflate_Or_Spam_Notifications()
    {
        var author = await UserAsync("au");
        var me = await UserAsync("me");
        await FriendsAsync(author, me);
        var post = await PostAsync(author);
        await using (var s = Make())
        {
            for (var i = 0; i < 3; i++) await s.Posts.ReactAsync(me, post, ReactionKind.Love, default); // retry cùng trạng thái
            await s.Posts.ReactAsync(me, post, null, default);
            await s.Posts.ReactAsync(me, post, ReactionKind.Like, default); // bỏ rồi thả lại
        }
        await using var db = CreateDb();
        Assert.Equal(1, await StoredCountAsync(post));
        Assert.Equal(1, await db.Set<Notification>().CountAsync(n => n.UserId == author && n.Type == NotificationType.NewReaction));
    }

    [Fact]
    public async Task F11_Realtime_Does_Not_Leak_MyReaction_To_Other_Viewers()
    {
        var author = await UserAsync("au");
        var me = await UserAsync("me");
        var other = await UserAsync("ot");
        await FriendsAsync(author, me, other);
        var post = await PostAsync(author);
        await using var s = Make();
        await s.Posts.ReactAsync(me, post, ReactionKind.Haha, default);
        var events = _rt.Sent.Where(e => e.Method == "PostReactions").ToList();
        var toOther = events.Single(e => e.User == other).Payload;
        Assert.Null(toOther.GetType().GetProperty("myReaction"));
        var toMe = events.Single(e => e.User == me).Payload;
        Assert.Equal(ReactionKind.Haha, toMe.GetType().GetProperty("myReaction")!.GetValue(toMe));
        Assert.Contains(events, e => e.User == author);
    }

    [Fact]
    public async Task F13_Reactor_Pagination_No_Duplicates_Or_Gaps_And_Kind_Filter()
    {
        var author = await UserAsync("au");
        var reactors = new List<Guid>();
        for (var i = 0; i < 23; i++) reactors.Add(await UserAsync("r"));
        await FriendsAsync(author, reactors.ToArray());
        var post = await PostAsync(author);
        for (var i = 0; i < reactors.Count; i++)
        {
            await using var s = Make();
            await s.Posts.ReactAsync(reactors[i], post, i % 3 == 0 ? ReactionKind.Love : ReactionKind.Like, default);
        }
        await using var v = Make();
        var seen = new List<Guid>();
        string? cursor = null;
        do
        {
            var page = await v.Posts.ReactorsAsync(author, post, null, cursor, 5, default);
            seen.AddRange(page.Items.Select(i => i.User.Id));
            cursor = page.NextCursor;
        } while (cursor is not null);
        Assert.Equal(reactors.Count, seen.Count);
        Assert.Equal(reactors.OrderBy(x => x), seen.OrderBy(x => x));

        var loves = await v.Posts.ReactorsAsync(author, post, ReactionKind.Love, null, 50, default);
        Assert.Equal(8, loves.Items.Count);
        Assert.All(loves.Items, i => Assert.Equal(ReactionKind.Love, i.Kind));
        Assert.Null(loves.NextCursor);
    }

    [Fact]
    public async Task F14_Reactor_List_Respects_Visibility_And_Blocks()
    {
        var author = await UserAsync("au");
        var friend = await UserAsync("fr");
        var stranger = await UserAsync("st");
        var blockedByViewer = await UserAsync("bl");
        await FriendsAsync(author, friend, blockedByViewer);
        var post = await PostAsync(author);
        var priv = await PostAsync(author, PostVisibility.Private);
        await using var s = Make();
        await s.Posts.ReactAsync(blockedByViewer, post, ReactionKind.Like, default);
        await s.Posts.ReactAsync(friend, post, ReactionKind.Like, default);

        await Assert.ThrowsAsync<AppException>(() => s.Posts.ReactorsAsync(stranger, post, null, null, 20, default));
        await Assert.ThrowsAsync<AppException>(() => s.Posts.ReactorsAsync(friend, priv, null, null, 20, default));

        await s.Moderation.BlockAsync(friend, blockedByViewer, default);
        var list = await s.Posts.ReactorsAsync(friend, post, null, null, 20, default);
        Assert.DoesNotContain(list.Items, i => i.User.Id == blockedByViewer);

        // Chặn tác giả → không còn đọc được danh sách
        await s.Moderation.BlockAsync(author, friend, default);
        await Assert.ThrowsAsync<AppException>(() => s.Posts.ReactorsAsync(friend, post, null, null, 20, default));
    }

    [Fact]
    public async Task F18_Feed_Page_Uses_Constant_Number_Of_Queries()
    {
        var author = await UserAsync("au");
        var me = await UserAsync("me");
        await FriendsAsync(author, me);
        for (var i = 0; i < 50; i++)
        {
            var p = await PostAsync(author);
            await using var s = Make();
            await s.Posts.ReactAsync(me, p, (ReactionKind)(i % 6 + 1), default);
        }
        async Task<int> Measure(int limit)
        {
            var c = new V5SocialCommandCounter();
            await using var s = Make(c);
            var page = await s.Posts.FeedAsync(me, null, limit, default);
            Assert.Equal(limit, page.Items.Count);
            Assert.All(page.Items, it => Assert.Equal(it.ReactionCount, it.ReactionBreakdown!.Sum(b => b.Count)));
            return c.Count;
        }
        var small = await Measure(5);
        var big = await Measure(50);
        Assert.Equal(small, big);
        Assert.True(big <= 12, $"feed dùng {big} truy vấn");
    }

    [Fact]
    public async Task Custom_Audience_Loses_Access_After_Unfriend_Or_Block()
    {
        var author = await UserAsync("au");
        var viewer = await UserAsync("vi");
        await FriendsAsync(author, viewer);
        var post = await PostAsync(author, PostVisibility.Custom, [viewer]);
        await using var s = Make();
        Assert.NotNull(await s.Posts.GetAsync(viewer, post, default));
        await s.Friends.UnfriendAsync(author, viewer, default);
        await Assert.ThrowsAsync<AppException>(() => s.Posts.GetAsync(viewer, post, default));
        await Assert.ThrowsAsync<AppException>(() => s.Posts.ReactAsync(viewer, post, ReactionKind.Like, default));
    }

    [Fact]
    public async Task Create_Post_And_Comment_Are_Idempotent_By_Client_Id()
    {
        var author = await UserAsync("au");
        var other = await UserAsync("ot");
        await FriendsAsync(author, other);
        var id = Guid.CreateVersion7();
        var req = new CreatePostRequest(id, "Một lần", PostVisibility.Friends, null, null, null, null, null, "Hồ Tây", null);
        await Task.WhenAll(Enumerable.Range(0, 4).Select(async _ =>
        {
            await using var s = Make();
            await s.Posts.CreateAsync(author, req, default);
        }));
        await using var v = Make();
        Assert.Equal(1, await v.Db.Set<Post>().CountAsync(p => p.AuthorId == author));
        // Trùng Id bài của người khác → không trả nội dung của họ
        var ex = await Assert.ThrowsAsync<AppException>(() => v.Posts.CreateAsync(other, req, default));
        Assert.Equal(409, ex.StatusCode);

        var cid = Guid.CreateVersion7();
        await v.Posts.AddCommentAsync(other, id, new CreateCommentRequest(cid, "hay", null), default);
        await v.Posts.AddCommentAsync(other, id, new CreateCommentRequest(cid, "hay", null), default);
        Assert.Equal(1, await v.Db.Set<Comment>().CountAsync(c => c.PostId == id));
        Assert.Equal(1, (await v.Posts.GetAsync(author, id, default)).CommentCount);
    }

    // ============================================================ Bạn bè & chặn

    [Fact]
    public async Task FB13_FB20_No_Self_Request_Or_Self_Block_And_Block_Is_Idempotent()
    {
        var me = await UserAsync("me");
        var other = await UserAsync("ot");
        await using var s = Make();
        await Assert.ThrowsAsync<AppException>(() => s.Friends.SendRequestAsync(me, me, default));
        await Assert.ThrowsAsync<AppException>(() => s.Moderation.BlockAsync(me, me, default));
        await s.Moderation.BlockAsync(me, other, default);
        await s.Moderation.BlockAsync(me, other, default);
        await Task.WhenAll(Enumerable.Range(0, 4).Select(async _ =>
        {
            await using var x = Make();
            await x.Moderation.BlockAsync(me, other, default);
        }));
        Assert.Equal(1, await s.Db.Set<Friendship>().CountAsync(f => f.RequesterId == me && f.AddresseeId == other && f.Status == FriendshipStatus.Blocked));
        Assert.Equal("blocked", (await s.Friends.RelationAsync(me, other, default)).Relation);
        Assert.Equal("none", (await s.Friends.RelationAsync(other, me, default)).Relation); // không lộ ai chặn
    }

    [Fact]
    public async Task FB21_FB26_Block_Rejects_Requests_Both_Ways_With_Neutral_Message_And_No_Notification()
    {
        var me = await UserAsync("me");
        var other = await UserAsync("ot");
        await using var s = Make();
        var fid = await s.Friends.SendRequestAsync(other, me, default); // lời mời đang chờ
        await s.Moderation.BlockAsync(me, other, default);
        var before = await s.Db.Set<Notification>().CountAsync(n => n.UserId == other);
        var a = await Assert.ThrowsAsync<AppException>(() => s.Friends.SendRequestAsync(other, me, default));
        var b = await Assert.ThrowsAsync<AppException>(() => s.Friends.SendRequestAsync(me, other, default));
        Assert.Equal(FriendService.CannotInvite, a.Message);
        Assert.Equal(a.Message, b.Message);
        await Assert.ThrowsAsync<AppException>(() => s.Friends.AcceptAsync(me, fid, default)); // lời mời cũ không vượt chặn
        Assert.Equal(before, await s.Db.Set<Notification>().CountAsync(n => n.UserId == other));
        Assert.Empty(await s.Friends.SearchAsync(other, (await s.Db.Users.FindAsync(me))!.Username, default));
        // Người bị chặn không tự gỡ chặn được bằng hủy kết bạn / xoá lời mời
        await s.Friends.UnfriendAsync(other, me, default);
        var blockRow = await s.Db.Set<Friendship>().AsNoTracking().SingleAsync(f => f.Status == FriendshipStatus.Blocked && f.RequesterId == me);
        await s.Friends.RemoveAsync(other, blockRow.Id, default);
        Assert.True(await s.Db.Set<Friendship>().AnyAsync(f => f.Id == blockRow.Id));
        // Bỏ chặn: không tự kết bạn / hồi sinh lời mời
        await s.Moderation.UnblockAsync(me, other, default);
        Assert.Equal("none", (await s.Friends.RelationAsync(me, other, default)).Relation);
    }

    [Fact]
    public async Task FB22_Block_Rejects_Direct_Chat_Send()
    {
        var me = await UserAsync("me");
        var other = await UserAsync("ot");
        await FriendsAsync(me, other);
        await using var s = Make();
        var conv = await s.Chat.GetOrCreateDirectAsync(me, other, default);
        await s.Moderation.BlockAsync(other, me, default);
        await Assert.ThrowsAsync<AppException>(() =>
            s.Chat.SendAsync(me, conv.Id, new SendMessageRequest(Guid.CreateVersion7(), MessageType.Text, "chào", null, null), default));
    }

    [Fact]
    public async Task FB23_Block_Prevents_React_Comment_And_Tag()
    {
        var author = await UserAsync("au");
        var x = await UserAsync("x");
        await FriendsAsync(author, x);
        var post = await PostAsync(author);
        await using var s = Make();
        await s.Moderation.BlockAsync(author, x, default);
        await Assert.ThrowsAsync<AppException>(() => s.Posts.ReactAsync(x, post, ReactionKind.Like, default));
        await Assert.ThrowsAsync<AppException>(() => s.Posts.AddCommentAsync(x, post, new CreateCommentRequest(null, "hi", null), default));
        var p2 = Guid.CreateVersion7();
        var dto = await s.Posts.CreateAsync(author, new CreatePostRequest(p2, "tag", PostVisibility.Friends, null, [x], null, null, null, null, null), default);
        Assert.Empty(dto.Tagged);
        Assert.Equal(0, await s.Db.Set<Notification>().CountAsync(n => n.UserId == x && n.Type == NotificationType.Tagged));
    }

    [Fact]
    public async Task FB05_FB06_FB07_Concurrent_And_Crossing_Requests_Give_One_Relationship()
    {
        var a = await UserAsync("a");
        var b = await UserAsync("b");
        await Task.WhenAll(Enumerable.Range(0, 6).Select(async _ =>
        {
            await using var s = Make();
            await s.Friends.SendRequestAsync(a, b, default);
        }));
        await using (var db = CreateDb())
        {
            Assert.Equal(1, await db.Set<Friendship>().CountAsync(f => (f.RequesterId == a && f.AddresseeId == b) || (f.RequesterId == b && f.AddresseeId == a)));
            Assert.Equal(1, await db.Set<Notification>().CountAsync(n => n.UserId == b && n.Type == NotificationType.FriendRequest));
        }

        var c = await UserAsync("c");
        var d = await UserAsync("d");
        await Task.WhenAll(
            Task.Run(async () => { await using var s = Make(); await s.Friends.SendRequestAsync(c, d, default); }),
            Task.Run(async () => { await using var s = Make(); await s.Friends.SendRequestAsync(d, c, default); }));
        await using var v = CreateDb();
        var rows = await v.Set<Friendship>().Where(f => (f.RequesterId == c && f.AddresseeId == d) || (f.RequesterId == d && f.AddresseeId == c)).ToListAsync();
        Assert.Single(rows);
        Assert.Equal(FriendshipStatus.Accepted, rows[0].Status); // giao nhau → chấp nhận theo chính sách hiện có
    }

    [Fact]
    public async Task FB12_FB27_Races_Never_Commit_Invalid_State()
    {
        for (var i = 0; i < 5; i++)
        {
            // block ↔ gửi lời mời / chấp nhận: sau khi cả hai xong, chỉ còn bản ghi chặn
            var a = await UserAsync("a");
            var b = await UserAsync("b");
            Guid fid;
            await using (var s = Make()) fid = await s.Friends.SendRequestAsync(b, a, default);
            await Task.WhenAll(
                Task.Run(async () => { await using var s = Make(); await s.Moderation.BlockAsync(a, b, default); }),
                Task.Run(async () => { await using var s = Make(); try { await s.Friends.AcceptAsync(a, fid, default); } catch (AppException) { } }),
                Task.Run(async () => { await using var s = Make(); try { await s.Friends.SendRequestAsync(b, a, default); } catch (AppException) { } }));
            await using (var db = CreateDb())
            {
                var rows = await db.Set<Friendship>().Where(f => (f.RequesterId == a && f.AddresseeId == b) || (f.RequesterId == b && f.AddresseeId == a)).ToListAsync();
                Assert.Single(rows);
                Assert.Equal(FriendshipStatus.Blocked, rows[0].Status);
            }

            // chấp nhận ↔ thu hồi: kết quả là bạn bè HOẶC không còn gì, không bao giờ lời mời mồ côi / hai bản ghi
            var c = await UserAsync("c");
            var d = await UserAsync("d");
            Guid rid;
            await using (var s = Make()) rid = await s.Friends.SendRequestAsync(c, d, default);
            await Task.WhenAll(
                Task.Run(async () => { await using var s = Make(); try { await s.Friends.AcceptAsync(d, rid, default); } catch (AppException) { } }),
                Task.Run(async () => { await using var s = Make(); try { await s.Friends.RemoveAsync(c, rid, default); } catch (AppException) { } }));
            await using var v = CreateDb();
            var left = await v.Set<Friendship>().Where(f => (f.RequesterId == c && f.AddresseeId == d) || (f.RequesterId == d && f.AddresseeId == c)).ToListAsync();
            Assert.True(left.Count == 0 || (left.Count == 1 && left[0].Status == FriendshipStatus.Accepted));
        }
    }

    [Fact]
    public async Task FB01_FB14_Search_By_Name_Paged_Without_Email_Lookup()
    {
        var me = await UserAsync("me");
        var tag = $"zq{Guid.NewGuid().ToString("N")[..6]}";
        var ids = new List<Guid>();
        for (var i = 0; i < 7; i++) ids.Add(await UserAsync(tag));
        await using var s = Make();
        var p1 = await s.Friends.SearchAsync(me, tag, default, 0, 4);
        var p2 = await s.Friends.SearchAsync(me, tag, default, 4, 4);
        Assert.Equal(4, p1.Count);
        Assert.Equal(3, p2.Count);
        Assert.Equal(ids.OrderBy(x => x), p1.Concat(p2).Select(x => x.User.Id).OrderBy(x => x));
        var email = (await s.Db.Users.FindAsync(ids[0]))!.Email;
        Assert.Empty(await s.Friends.SearchAsync(me, email, default)); // không tra theo email
    }

    // ============================================================ Sửa bài đã đăng

    private async Task<Guid> FileAsync(Guid owner)
    {
        await using var db = CreateDb();
        var id = Guid.CreateVersion7();
        db.Set<StoredFile>().Add(new StoredFile { Id = id, UserId = owner, Path = $"t/{id}", MimeType = "image/jpeg", Size = 1 });
        await db.SaveChangesAsync();
        return id;
    }

    [Fact]
    public async Task Edit_Post_Updates_Content_Photos_Tags_Keeps_Reactions()
    {
        var author = await UserAsync("au");
        var friend = await UserAsync("fr");
        var newbie = await UserAsync("nb");
        var stranger = await UserAsync("st");
        await FriendsAsync(author, friend, newbie);
        var f1 = await FileAsync(author);
        var f2 = await FileAsync(author);
        var f3 = await FileAsync(author);
        var foreign = await FileAsync(stranger);
        var id = Guid.CreateVersion7();
        await using (var s0 = Make())
            await s0.Posts.CreateAsync(author, new CreatePostRequest(id, "Bản đầu", PostVisibility.Friends, null, [friend], [f1, f2], null, null, "Hồ Tây", null), default);
        await using var s = Make();
        await s.Posts.ReactAsync(friend, id, ReactionKind.Love, default);
        var countBefore = _rt.Sent.Count(x => x.Method == "Notification" && x.User == friend);

        // P0.3: ảnh của người khác KHÔNG còn bị âm thầm bỏ qua — cả lần sửa bị từ chối (422), bài và ảnh cũ giữ nguyên.
        var rejected = await Assert.ThrowsAsync<LimitException>(() => s.Posts.UpdateAsync(author, id,
            new UpdatePostRequest("  Đã sửa  ", PostVisibility.Friends, null, [newbie, stranger], [f3, f2, foreign], null, "😄 vui"), default));
        Assert.Equal((422, ErrorCodes.AttachmentInvalid), (rejected.StatusCode, rejected.Code));
        await using (var chk = Make())
        {
            var kept = await chk.Posts.GetAsync(author, id, default);
            Assert.Equal("Bản đầu", kept.Content);
            Assert.Equal([f1, f2], kept.PhotoFileIds);
        }

        // Bỏ f1, đổi thứ tự, thêm f3. Bỏ thẻ friend, thêm thẻ newbie + stranger (không phải bạn → bỏ qua).
        var dto = await s.Posts.UpdateAsync(author, id,
            new UpdatePostRequest("  Đã sửa  ", PostVisibility.Friends, null, [newbie, stranger], [f3, f2], null, "😄 vui"), default);
        Assert.Equal("Đã sửa", dto.Content);
        Assert.Equal([f3, f2], dto.PhotoFileIds);
        Assert.Equal([newbie], dto.Tagged.Select(t => t.Id));
        Assert.Null(dto.Location);
        Assert.Equal("😄 vui", dto.Feeling);
        Assert.Equal(1, dto.ReactionCount); // cảm xúc giữ nguyên

        await using var v = Make();
        var fresh = await v.Posts.GetAsync(friend, id, default);
        Assert.Equal("Đã sửa", fresh.Content);
        Assert.Equal([f3, f2], fresh.PhotoFileIds);
        Assert.Equal(ReactionKind.Love, fresh.MyReaction);
        Assert.Contains(_rt.Sent, x => x.Method == "PostUpdated" && x.User == friend);
        Assert.Equal(countBefore, _rt.Sent.Count(x => x.Method == "Notification" && x.User == friend)); // người bị bỏ thẻ không bị báo

        // Sửa lần nữa giữ nguyên thẻ newbie → không báo lại
        var tagNotes = await v.Db.Set<Notification>().CountAsync(n => n.UserId == newbie && n.Type == NotificationType.Tagged);
        await v.Posts.UpdateAsync(author, id, new UpdatePostRequest("Lần 3", PostVisibility.Friends, null, [newbie], [f2], null, null), default);
        Assert.Equal(tagNotes, await v.Db.Set<Notification>().CountAsync(n => n.UserId == newbie && n.Type == NotificationType.Tagged));
        Assert.Equal([f2], (await v.Posts.GetAsync(author, id, default)).PhotoFileIds);
    }

    [Fact]
    public async Task Edit_Post_Only_Author_And_Not_Empty_And_Custom_Audience_Round_Trips()
    {
        var author = await UserAsync("au");
        var a = await UserAsync("va");
        var b = await UserAsync("vb");
        await FriendsAsync(author, a, b);
        var id = await PostAsync(author, PostVisibility.Custom, [a]);
        await using var s = Make();
        Assert.Equal([a], (await s.Posts.GetAsync(author, id, default)).AudienceIds);
        Assert.Null((await s.Posts.GetAsync(a, id, default)).AudienceIds); // người xem không thấy danh sách

        var forbidden = await Assert.ThrowsAsync<AppException>(() =>
            s.Posts.UpdateAsync(a, id, new UpdatePostRequest("Hack", PostVisibility.Friends, null, null, null, null, null), default));
        Assert.Equal(403, forbidden.StatusCode);
        await Assert.ThrowsAsync<AppException>(() =>
            s.Posts.UpdateAsync(author, id, new UpdatePostRequest("   ", PostVisibility.Custom, [a], null, [], null, null), default));

        // Đổi người xem: a → b
        var dto = await s.Posts.UpdateAsync(author, id, new UpdatePostRequest("Xin chào", PostVisibility.Custom, [b], null, null, null, null), default);
        Assert.Equal([b], dto.AudienceIds);
        await using var v = Make();
        await Assert.ThrowsAsync<AppException>(() => v.Posts.GetAsync(a, id, default));
        Assert.NotNull(await v.Posts.GetAsync(b, id, default));
        Assert.Equal("Xin chào", (await v.Posts.GetAsync(author, id, default)).Content);
    }
}
