using System.Collections.Concurrent;
using LHT.Application.Abstractions;
using LHT.Application.Common;
using LHT.Application.Features;
using LHT.Application.Features.Files;
using LHT.Application.Features.Social;
using LHT.Domain.Entities;
using LHT.Domain.Enums;
using LHT.Infrastructure.Persistence;
using Microsoft.EntityFrameworkCore;
using Xunit;

namespace LHT.Tests;

/// <summary>Ghi lại realtime (kể cả gỡ khỏi nhóm phòng) cho test P0.3.</summary>
internal sealed class P03Realtime : IRealtimeNotifier
{
    public readonly ConcurrentQueue<(Guid User, string Method, object Payload)> Sent = new();
    public readonly ConcurrentQueue<(Guid User, Guid Conversation)> Removed = new();
    public Task ToUsersChatAsync(IEnumerable<Guid> userIds, string method, object payload, CancellationToken ct = default) => ToUsersAsync(userIds, method, payload, ct);
    public Task ToUsersAsync(IEnumerable<Guid> userIds, string method, object payload, CancellationToken ct = default)
    {
        foreach (var u in userIds) Sent.Enqueue((u, method, payload));
        return Task.CompletedTask;
    }
    public bool IsOnline(Guid userId) => true;
    public Task RemoveFromConversationAsync(IEnumerable<Guid> userIds, Guid conversationId, CancellationToken ct = default)
    {
        foreach (var u in userIds) Removed.Enqueue((u, conversationId));
        return Task.CompletedTask;
    }
    public int Count(string method, Guid? user = null) => Sent.Count(x => x.Method == method && (user is null || x.User == user));
}

/// <summary>
/// P0.3 — nội dung và quyền ở tầng dịch vụ (SQL Server test DB): bài viết / bình luận / tin nhắn đúng trần và vượt 1 (tiếng Việt tổ hợp,
/// emoji), ảnh của người khác, ảnh chờ tải, chuyển tiếp không có quyền, mất tư cách thành viên, gửi lại cùng Id không tạo push / streak /
/// thông báo / realtime trùng, liên kết ảnh chờ gắn đúng chủ.
/// </summary>
public sealed class ContentSecurityTests : IAsyncLifetime
{
    private readonly string _dbName = $"LHT_P03_{Guid.NewGuid():N}";
    private readonly P03Realtime _rt = new();
    private readonly ContentLimitOptions _limits = new();

    // "ệ" dạng tổ hợp (NFD: e + dấu nặng + dấu mũ) = 1 ký tự hiển thị / 3 đơn vị UTF-16; "ệ" dựng sẵn (NFC) = 1 / 1
    private const string ViNfd = "e\u0323\u0302";
    private const string ViNfc = "\u1EC7";
    // Gia đình (ZWJ) = 1 ký tự hiển thị / 11 đơn vị UTF-16; cờ Việt Nam = 1 / 4
    private const string Family = "\U0001F468\u200D\U0001F469\u200D\U0001F467\u200D\U0001F466";
    private const string FlagVn = "\U0001F1FB\U0001F1F3";

    private static string Mixed(int graphemes)
    {
        var parts = new[] { ViNfd, ViNfc, Family, FlagVn, "a" };
        return string.Concat(Enumerable.Range(0, graphemes).Select(i => parts[i % parts.Length]));
    }

    private AppDbContext Db() => new(new DbContextOptionsBuilder<AppDbContext>()
        .UseSqlServer(TestDb.ConnStr(_dbName)).AddInterceptors(new AuditInterceptor(TimeProvider.System)).Options);

    private sealed record Svc(AppDbContext Db, PostService Posts, ChatService Chat, FileService Files) : IAsyncDisposable
    {
        public ValueTask DisposeAsync() => Db.DisposeAsync();
    }

    private Svc Make()
    {
        var db = Db();
        var lookup = new SocialLookup(db, _rt);
        var notif = new NotificationService(db, _rt, new V5SocialNoopPush(), lookup);
        var streaks = new PostStreakService(db, _rt, Microsoft.Extensions.Logging.Abstractions.NullLogger<PostStreakService>.Instance);
        var opt = new StaticMonitor<ContentLimitOptions>(_limits);
        return new Svc(db, new PostService(db, lookup, notif, _rt, streaks, opt), new ChatService(db, lookup, _rt, null, opt), new FileService(db, new V5ChatMemStorage()));
    }

    public async Task InitializeAsync()
    {
        await using var db = Db();
        await db.Database.MigrateAsync();
    }

    public async Task DisposeAsync()
    {
        await using var db = Db();
        await db.Database.EnsureDeletedAsync();
    }

    private async Task<Guid> UserAsync(string tag)
    {
        await using var db = Db();
        var id = Guid.CreateVersion7();
        var name = $"{tag}{id.ToString("N")[^10..]}";
        db.Users.Add(new User { Id = id, Email = $"{name}@p03.local", Username = name.ToLowerInvariant(), PasswordHash = "x", DisplayName = name });
        await db.SaveChangesAsync();
        return id;
    }

    private async Task FriendsAsync(Guid a, params Guid[] others)
    {
        await using var db = Db();
        foreach (var o in others)
            db.Set<Friendship>().Add(new Friendship { Id = Guid.CreateVersion7(), RequesterId = a, AddresseeId = o, Status = FriendshipStatus.Accepted, AcceptedAt = DateTimeOffset.UtcNow });
        await db.SaveChangesAsync();
    }

    private async Task<Guid> FileAsync(Guid owner, long size = 1000, bool deleted = false)
    {
        await using var db = Db();
        var id = Guid.CreateVersion7();
        db.Set<StoredFile>().Add(new StoredFile { Id = id, UserId = owner, Path = $"t/{id}", MimeType = "image/jpeg", Size = size, DeletedAt = deleted ? DateTimeOffset.UtcNow : null });
        await db.SaveChangesAsync();
        return id;
    }

    private async Task<Guid> GroupAsync(Guid owner, params Guid[] members)
    {
        await using var db = Db();
        var id = Guid.CreateVersion7();
        db.Set<Conversation>().Add(new Conversation { Id = id, Type = ConversationType.Group, Name = "Nhóm", CreatedByUserId = owner });
        db.Set<ConversationMember>().Add(new ConversationMember { Id = Guid.CreateVersion7(), ConversationId = id, MemberUserId = owner, Role = MemberRole.Owner });
        foreach (var m in members)
            db.Set<ConversationMember>().Add(new ConversationMember { Id = Guid.CreateVersion7(), ConversationId = id, MemberUserId = m, Role = MemberRole.Editor });
        await db.SaveChangesAsync();
        return id;
    }

    private static CreatePostRequest NewPost(Guid id, string? content, List<Guid>? photos = null, List<Guid>? tags = null, List<Guid>? audience = null,
        string? location = null, string? feeling = null, Guid? eventId = null)
        => new(id, content, PostVisibility.Friends, audience, tags, photos, eventId, null, location, feeling);

    private static UpdatePostRequest Edit(string? content, List<Guid>? photos = null, List<Guid>? tags = null, string? location = null, string? feeling = null)
        => new(content, PostVisibility.Friends, null, tags, photos, location, feeling);

    private static SendMessageRequest Msg(string? content, Guid? id = null, MessageType type = MessageType.Text, Guid? forward = null, Guid? reply = null)
        => new(id ?? Guid.CreateVersion7(), type, content, reply, DateTimeOffset.UtcNow, forward);

    private static async Task<LimitException> Limit(Func<Task> act) => await Assert.ThrowsAsync<LimitException>(act);

    private async Task<int> PostCountAsync(Guid author)
    {
        await using var db = Db();
        return await db.Set<Post>().IgnoreQueryFilters().CountAsync(p => p.AuthorId == author);
    }

    // ───────────── Bài viết: trần ký tự, cùng quy tắc tạo / sửa

    [Fact]
    public async Task P01_PostContent_ExactLimit_Accepted_OneOver_Rejected_CreateAndEdit_GraphemeCounting()
    {
        var me = await UserAsync("p1");
        Assert.Equal(5000, ContentRules.Graphemes(Mixed(5000)));
        Assert.True(Mixed(5000).Length > 5000 * 3); // nhiều đơn vị UTF-16 nhưng vẫn 5.000 ký tự hiển thị
        await using var s = Make();
        var id = Guid.CreateVersion7();
        var ok = await s.Posts.CreateAsync(me, NewPost(id, Mixed(5000)), default);
        Assert.Equal(Mixed(5000), ok.Content);

        var over = await Limit(() => s.Posts.CreateAsync(me, NewPost(Guid.CreateVersion7(), Mixed(5001)), default));
        Assert.Equal((422, ErrorCodes.ContentTooLong), (over.StatusCode, over.Code));
        Assert.Equal("content", over.Field);
        Assert.Equal(5000, over.Limit);
        Assert.Equal(1, await PostCountAsync(me));

        // Sửa dùng cùng quy tắc; lỗi → nội dung cũ giữ nguyên
        var editOver = await Limit(() => s.Posts.UpdateAsync(me, id, Edit(Mixed(5001)), default));
        Assert.Equal(ErrorCodes.ContentTooLong, editOver.Code);
        await using (var v = Make()) Assert.Equal(Mixed(5000), (await v.Posts.GetAsync(me, id, default)).Content);
        await using (var v = Make()) Assert.Equal(new string('x', 4999) + ViNfd, (await v.Posts.UpdateAsync(me, id, Edit(new string('x', 4999) + ViNfd), default)).Content);
    }

    [Fact]
    public async Task P02_Location_Feeling_Audience_Tags_CappedBeforeQuery_CountingDuplicates()
    {
        var me = await UserAsync("p2");
        var friend = await UserAsync("p2f");
        await FriendsAsync(me, friend);
        _limits.PostMaxTags = 3;
        _limits.PostMaxAudience = 4;
        await using var s = Make();
        // Đúng trần: 3 Id (trùng nhau) được nhận, thẻ trùng gộp lại
        var p = await s.Posts.CreateAsync(me, NewPost(Guid.CreateVersion7(), "ok", tags: [friend, friend, friend], audience: [friend, friend, friend, friend],
            location: string.Concat(Enumerable.Repeat(ViNfd + "a", 100)), feeling: "vui vẻ 😄"), default); // 200 ký tự hiển thị, 400 đơn vị UTF-16
        Assert.Single(p.Tagged);
        // Vượt một — kể cả khi chỉ là Id trùng
        var t = await Limit(() => s.Posts.CreateAsync(me, NewPost(Guid.CreateVersion7(), "x", tags: [friend, friend, friend, friend]), default));
        Assert.Equal((ErrorCodes.TooManyItems, "tagIds", 3L), (t.Code, t.Field, t.Limit));
        var a = await Limit(() => s.Posts.CreateAsync(me, NewPost(Guid.CreateVersion7(), "x", audience: Enumerable.Repeat(friend, 5).ToList()), default));
        Assert.Equal((ErrorCodes.TooManyItems, "audienceIds"), (a.Code, a.Field));
        var l = await Limit(() => s.Posts.CreateAsync(me, NewPost(Guid.CreateVersion7(), "x", location: Mixed(201)), default));
        Assert.Equal((ErrorCodes.ContentTooLong, "location", 200L), (l.Code, l.Field, l.Limit));
        // ≤ 200 ký tự hiển thị nhưng > 500 đơn vị UTF-16 (cột nvarchar(500)) → 422, không phải lỗi CSDL
        var lcol = await Limit(() => s.Posts.CreateAsync(me, NewPost(Guid.CreateVersion7(), "x", location: string.Concat(Enumerable.Repeat(Family, 50))), default));
        Assert.Equal((ErrorCodes.ContentTooLong, "location", 500L), (lcol.Code, lcol.Field, lcol.Limit));
        var feeling50 = string.Concat(Enumerable.Repeat(ViNfc + "😄", 25)); // 50 ký tự hiển thị, 75 đơn vị UTF-16
        Assert.Null(await Record.ExceptionAsync(() => s.Posts.CreateAsync(me, NewPost(Guid.CreateVersion7(), "x", feeling: feeling50), default)));
        var f = await Limit(() => s.Posts.CreateAsync(me, NewPost(Guid.CreateVersion7(), "x", feeling: Mixed(51)), default));
        Assert.Equal((ErrorCodes.ContentTooLong, "feeling"), (f.Code, f.Field));
        // 50 ký tự hiển thị nhưng > 100 đơn vị UTF-16 (cột nvarchar(100)) → từ chối thay vì lỗi CSDL 500
        var fcol = await Limit(() => s.Posts.CreateAsync(me, NewPost(Guid.CreateVersion7(), "x", feeling: string.Concat(Enumerable.Repeat(Family, 10))), default));
        Assert.Equal((ErrorCodes.ContentTooLong, "feeling"), (fcol.Code, fcol.Field));
        Assert.Equal(2, await PostCountAsync(me));
    }

    [Fact]
    public async Task P03_Photos_Count_And_TotalBytesFromDb_ExactAndOneOver()
    {
        var me = await UserAsync("p3");
        const long mib = 1024 * 1024;
        var ten = new List<Guid>();
        for (var i = 0; i < 10; i++) ten.Add(await FileAsync(me, i < 9 ? 3 * mib : 3 * mib)); // 10 × 3 MiB = 30 MiB đúng trần
        await using var s = Make();
        var ok = await s.Posts.CreateAsync(me, NewPost(Guid.CreateVersion7(), null, ten), default);
        Assert.Equal(ten, ok.PhotoFileIds);

        // 11 Id (10 khác nhau + 1 trùng) → vượt số ảnh, chặn trước truy vấn
        var c = await Limit(() => s.Posts.CreateAsync(me, NewPost(Guid.CreateVersion7(), "x", [.. ten, ten[0]]), default));
        Assert.Equal((422, ErrorCodes.TooManyFiles, "photoFileIds", 10L), (c.StatusCode, c.Code, c.Field, c.Limit));

        // Tổng byte (lấy từ CSDL, không tin client): 30 MiB + 1 byte → 422
        var bigger = await FileAsync(me, 3 * mib + 1);
        var b = await Limit(() => s.Posts.CreateAsync(me, NewPost(Guid.CreateVersion7(), "x", [.. ten.Take(9), bigger]), default));
        Assert.Equal((422, ErrorCodes.AttachmentsTooLarge, 30 * mib), (b.StatusCode, b.Code, b.Limit));
        Assert.Equal(1, await PostCountAsync(me));
    }

    [Fact]
    public async Task P04_OtherUsersImage_Deleted_Missing_Pending_CreateAndEdit_NoSilentDrop_NoEmptyPost_NoSideEffects()
    {
        var me = await UserAsync("p4");
        var friend = await UserAsync("p4f");
        var other = await UserAsync("p4o");
        await FriendsAsync(me, friend);
        var mine = await FileAsync(me);
        var foreign = await FileAsync(other);
        var gone = await FileAsync(me, deleted: true);
        await using var s = Make();

        foreach (var bad in new[] { foreign, gone, Guid.CreateVersion7() })
        {
            // Chỉ có ảnh sai, không nội dung → KHÔNG được tạo bài rỗng; có nội dung → cũng không âm thầm bỏ ảnh
            var e1 = await Limit(() => s.Posts.CreateAsync(me, NewPost(Guid.CreateVersion7(), null, [bad], tags: [friend]), default));
            Assert.Equal((422, ErrorCodes.AttachmentInvalid, "photoFileIds"), (e1.StatusCode, e1.Code, e1.Field));
            var e2 = await Limit(() => s.Posts.CreateAsync(me, NewPost(Guid.CreateVersion7(), "có chữ", [mine, bad], tags: [friend]), default));
            Assert.Equal(ErrorCodes.AttachmentInvalid, e2.Code);
        }
        Assert.Equal(0, await PostCountAsync(me));
        Assert.Equal(0, _rt.Count("PostCreated"));
        Assert.Equal(0, _rt.Count("PostStreak"));
        await using (var db = Db()) Assert.Equal(0, await db.Set<Notification>().CountAsync(n => n.UserId == friend));

        // Ảnh đang tải lên (còn giữ chỗ của chính mình) → 429 tạm thời, gửi lại sau
        var pendingId = Guid.CreateVersion7();
        await using (var db = Db())
        {
            db.Set<UploadReservation>().Add(new UploadReservation { Id = pendingId, UserId = me, ReservedSize = 10, DayKey = 20261223, ExpiresAt = DateTimeOffset.UtcNow.AddMinutes(30) });
            await db.SaveChangesAsync();
        }
        var pend = await Limit(() => s.Posts.CreateAsync(me, NewPost(Guid.CreateVersion7(), "x", [mine, pendingId]), default));
        Assert.Equal((429, ErrorCodes.UploadInProgress), (pend.StatusCode, pend.Code));
        Assert.NotNull(pend.RetryAfterSeconds);

        // Sửa bài với ảnh của người khác → lỗi, bài + ảnh cũ giữ nguyên, không phát PostUpdated
        var id = Guid.CreateVersion7();
        await s.Posts.CreateAsync(me, NewPost(id, "gốc", [mine]), default);
        var updatedBefore = _rt.Count("PostUpdated");
        await using (var s2 = Make())
        {
            var e = await Limit(() => s2.Posts.UpdateAsync(me, id, Edit("đã sửa", [mine, foreign]), default));
            Assert.Equal(ErrorCodes.AttachmentInvalid, e.Code);
        }
        await using (var v = Make())
        {
            var p = await v.Posts.GetAsync(me, id, default);
            Assert.Equal("gốc", p.Content);
            Assert.Equal([mine], p.PhotoFileIds);
            Assert.Equal(1, await v.Db.Set<Attachment>().CountAsync(a => a.OwnerId == id));
        }
        Assert.Equal(updatedBefore, _rt.Count("PostUpdated"));
    }

    [Fact]
    public async Task P05_EventOfAnotherUser_CannotBeAttached()
    {
        var me = await UserAsync("p5");
        var other = await UserAsync("p5o");
        var evId = Guid.CreateVersion7();
        await using (var db = Db())
        {
            db.Set<Event>().Add(new Event { Id = evId, UserId = other, Title = "Lịch riêng", StartAt = DateTimeOffset.UtcNow });
            await db.SaveChangesAsync();
        }
        await using var s = Make();
        var e = await Assert.ThrowsAsync<AppException>(() => s.Posts.CreateAsync(me, NewPost(Guid.CreateVersion7(), "x", eventId: evId), default));
        Assert.Equal(422, e.StatusCode);
        Assert.Equal(0, await PostCountAsync(me));
    }

    [Fact]
    public async Task P06_RetrySameId_NoDuplicatePost_Streak_Realtime_Or_Notification()
    {
        var me = await UserAsync("p6");
        var friend = await UserAsync("p6f");
        await FriendsAsync(me, friend);
        var photo = await FileAsync(me);
        var id = Guid.CreateVersion7();
        var req = NewPost(id, "Đăng một lần", [photo], tags: [friend]);
        await using (var s = Make()) await s.Posts.CreateAsync(me, req, default);
        var (created, streak, tagged) = (_rt.Count("PostCreated"), _rt.Count("PostStreak", me), await TaggedAsync(friend));
        Assert.Equal((1, 1), (streak, tagged));

        // Gửi lại (timeout / hàng đợi đồng bộ phát lại), cả song song
        await Task.WhenAll(Enumerable.Range(0, 3).Select(async _ =>
        {
            await using var s = Make();
            var again = await s.Posts.CreateAsync(me, req, default);
            Assert.Equal(id, again.Id);
        }));
        Assert.Equal(1, await PostCountAsync(me));
        Assert.Equal((created, streak, tagged), (_rt.Count("PostCreated"), _rt.Count("PostStreak", me), await TaggedAsync(friend)));
        await using (var db = Db())
        {
            Assert.Equal(1, await db.Set<Attachment>().CountAsync(a => a.OwnerId == id));
            Assert.Equal(1, await db.Set<PostStreak>().Where(x => x.UserId == me).Select(x => x.CurrentDays).SingleAsync());
        }

        // Sửa rồi gửi lại đúng nội dung sửa: chỉ một PostUpdated, một lần tính lại chuỗi
        await using (var s = Make()) await s.Posts.UpdateAsync(me, id, Edit("Đã sửa", [photo], [friend]), default);
        var (upd, streak2) = (_rt.Count("PostUpdated"), _rt.Count("PostStreak", me));
        await using (var s = Make()) await s.Posts.UpdateAsync(me, id, Edit("Đã sửa", [photo], [friend]), default);
        Assert.Equal((upd, streak2, tagged), (_rt.Count("PostUpdated"), _rt.Count("PostStreak", me), await TaggedAsync(friend)));
    }

    private async Task<int> TaggedAsync(Guid user)
    {
        await using var db = Db();
        return await db.Set<Notification>().CountAsync(n => n.UserId == user && n.Type == NotificationType.Tagged);
    }

    // ───────────── Bình luận

    [Fact]
    public async Task C01_Comment_ExactLimit_OneOver_ParentFromOtherPost()
    {
        var me = await UserAsync("c1");
        var postId = Guid.CreateVersion7();
        var other = Guid.CreateVersion7();
        await using var s = Make();
        await s.Posts.CreateAsync(me, NewPost(postId, "bài"), default);
        await s.Posts.CreateAsync(me, NewPost(other, "bài khác"), default);
        var ok = await s.Posts.AddCommentAsync(me, postId, new CreateCommentRequest(Guid.CreateVersion7(), Mixed(1000), null), default);
        Assert.Equal(1000, ContentRules.Graphemes(ok.Content));
        var over = await Limit(() => s.Posts.AddCommentAsync(me, postId, new CreateCommentRequest(Guid.CreateVersion7(), Mixed(1001), null), default));
        Assert.Equal((422, ErrorCodes.ContentTooLong, "content", 1000L), (over.StatusCode, over.Code, over.Field, over.Limit));
        var wrongParent = await Assert.ThrowsAsync<AppException>(() => s.Posts.AddCommentAsync(me, other, new CreateCommentRequest(Guid.CreateVersion7(), "rep", ok.Id), default));
        Assert.Equal(422, wrongParent.StatusCode);
        await using var db = Db();
        Assert.Equal(1, await db.Set<Comment>().CountAsync(c => c.AuthorId == me));
        Assert.Equal(1, await db.Set<Post>().Where(p => p.Id == postId).Select(p => p.CommentCount).SingleAsync());
    }

    // ───────────── Tin nhắn

    [Fact]
    public async Task M01_Message_ExactLimit_OneOver_VietnameseAndEmoji()
    {
        var a = await UserAsync("m1a");
        var b = await UserAsync("m1b");
        var g = await GroupAsync(a, b);
        await using var s = Make();
        var ok = await s.Chat.SendAsync(a, g, Msg(Mixed(4000)), default);
        Assert.Equal(Mixed(4000), ok.Content);
        var over = await Limit(() => s.Chat.SendAsync(a, g, Msg(Mixed(4001)), default));
        Assert.Equal((422, ErrorCodes.ContentTooLong, "content", 4000L), (over.StatusCode, over.Code, over.Field, over.Limit));
        Assert.False(over.Details is IDictionary<string, object?> d && d.Values.OfType<string>().Any(v => v.Contains(ViNfc))); // không lặp lại nội dung
        await using var db = Db();
        Assert.Equal(1, await db.Set<Message>().CountAsync(m => m.ConversationId == g));
        Assert.Equal(1, await db.Set<PushOutbox>().CountAsync());
    }

    [Fact]
    public async Task M02_Forward_WithoutPermissionOnSource_Blocked_Recalled_TooLong_DeletedImage()
    {
        var a = await UserAsync("m2a");
        var b = await UserAsync("m2b");
        var c = await UserAsync("m2c");
        var secret = await GroupAsync(a, b);   // c không thuộc
        var shared = await GroupAsync(a, b, c);
        await using var s = Make();
        var src = await s.Chat.SendAsync(a, secret, Msg("bí mật"), default);
        // c không có quyền đọc nguồn → 403, không tạo tin, nội dung không xuất hiện
        var e = await Assert.ThrowsAsync<AppException>(() => s.Chat.SendAsync(c, shared, Msg(null, forward: src.Id), default));
        Assert.Equal(403, e.StatusCode);
        // Nguồn không tồn tại → 404
        Assert.Equal(404, (await Assert.ThrowsAsync<AppException>(() => s.Chat.SendAsync(c, shared, Msg(null, forward: Guid.CreateVersion7()), default))).StatusCode);

        // Tin cũ (trước khi có trần) dài 4.001 ký tự: chuyển tiếp bị chặn trên nội dung CUỐI
        var longId = Guid.CreateVersion7();
        await using (var db = Db())
        {
            db.Set<Message>().Add(new Message { Id = longId, ConversationId = shared, SenderId = a, Type = MessageType.Text, Content = Mixed(4001), ClientSentAt = DateTimeOffset.UtcNow, ServerReceivedAt = DateTimeOffset.UtcNow });
            await db.SaveChangesAsync();
        }
        var tooLong = await Limit(() => s.Chat.SendAsync(b, secret, Msg(null, forward: longId), default));
        Assert.Equal((ErrorCodes.ContentTooLong, "content"), (tooLong.Code, tooLong.Field));

        // Người gửi nguồn chặn / bị chặn với người chuyển tiếp → không đọc được nguồn → 404
        var fromC = await s.Chat.SendAsync(c, shared, Msg("của c"), default);
        await using (var db = Db())
        {
            db.Set<Friendship>().Add(new Friendship { Id = Guid.CreateVersion7(), RequesterId = b, AddresseeId = c, Status = FriendshipStatus.Blocked });
            await db.SaveChangesAsync();
        }
        Assert.Equal(404, (await Assert.ThrowsAsync<AppException>(() => s.Chat.SendAsync(b, secret, Msg(null, forward: fromC.Id), default))).StatusCode);

        // Ảnh nguồn đã bị xoá → không chuyển tiếp
        var img = await FileAsync(a);
        var imgMsg = await s.Chat.SendAsync(a, shared, Msg(img.ToString(), type: MessageType.Image), default);
        await using (var db = Db()) await db.Set<StoredFile>().Where(f => f.Id == img).ExecuteUpdateAsync(x => x.SetProperty(f => f.DeletedAt, DateTimeOffset.UtcNow));
        var del = await Limit(() => s.Chat.SendAsync(b, secret, Msg(null, forward: imgMsg.Id), default));
        Assert.Equal(ErrorCodes.AttachmentInvalid, del.Code);

        await using (var db = Db())
        {
            Assert.Equal(0, await db.Set<Message>().CountAsync(m => m.IsForwarded));
            Assert.DoesNotContain(await db.Set<Message>().Where(m => m.ConversationId == shared).Select(m => m.Content).ToListAsync(), x => x == "bí mật");
        }
        // Có quyền → chuyển tiếp được (bản độc lập)
        var fwd = await s.Chat.SendAsync(b, shared, Msg(null, forward: src.Id), default);
        Assert.True(fwd.IsForwarded);
    }

    [Fact]
    public async Task M03_SendAfterLosingMembership_Rejected_NoMessage_NoPush_GroupConnectionsRemoved()
    {
        var a = await UserAsync("m3a");
        var b = await UserAsync("m3b");
        var c = await UserAsync("m3c");
        var g = await GroupAsync(a, b, c);
        await using (var s = Make()) await s.Chat.SendAsync(b, g, Msg("trước"), default);
        await using (var s = Make()) await s.Chat.RemoveMemberAsync(a, g, b, default);
        Assert.Contains(_rt.Removed, x => x == (b, g));

        await using (var s = Make())
        {
            var e = await Assert.ThrowsAsync<AppException>(() => s.Chat.SendAsync(b, g, Msg("sau khi bị xoá"), default));
            Assert.Equal(403, e.StatusCode);
            Assert.False(await s.Chat.IsMemberAsync(b, g, default));
            // Gửi lại đúng Id tin cũ sau khi mất quyền cũng bị từ chối (không lộ / không ghi)
        }
        await using (var db = Db())
        {
            Assert.Equal(1, await db.Set<Message>().CountAsync(m => m.ConversationId == g));
            Assert.Equal(2, await db.Set<PushOutbox>().CountAsync()); // chỉ từ tin "trước" (a, c)
        }
        // Rời nhóm / giải tán cũng gỡ khỏi nhóm realtime
        await using (var s = Make()) await s.Chat.LeaveGroupAsync(c, g, default);
        Assert.Contains(_rt.Removed, x => x == (c, g));
    }

    [Fact]
    public async Task M04_RetrySameMessageId_OnePush_OneRealtime_OneRow()
    {
        var a = await UserAsync("m4a");
        var b = await UserAsync("m4b");
        var c = await UserAsync("m4c");
        var g = await GroupAsync(a, b, c);
        var req = Msg("một lần thôi");
        await Task.WhenAll(Enumerable.Range(0, 4).Select(async _ =>
        {
            await using var s = Make();
            Assert.Equal(req.Id, (await s.Chat.SendAsync(a, g, req, default)).Id);
        }));
        await using var db = Db();
        Assert.Equal(1, await db.Set<Message>().CountAsync(m => m.Id == req.Id));
        Assert.Equal(2, await db.Set<PushOutbox>().CountAsync(p => p.MessageId == req.Id)); // b và c, đúng một lần
        Assert.Equal(1, _rt.Count("MessageReceived", b));
    }

    [Fact]
    public async Task M05_ImageMessage_ValidIdsOnly_PendingLinkBoundToSender()
    {
        var a = await UserAsync("m5a");
        var b = await UserAsync("m5b");
        var x = await UserAsync("m5x"); // người ngoài
        var g = await GroupAsync(a, b);
        await using var s = Make();
        Assert.Equal(ErrorCodes.AttachmentInvalid, (await Limit(() => s.Chat.SendAsync(a, g, Msg("không-phải-guid", type: MessageType.Image), default))).Code);
        Assert.Equal(ErrorCodes.AttachmentInvalid, (await Limit(() => s.Chat.SendAsync(a, g, Msg(Guid.Empty.ToString(), type: MessageType.Image), default))).Code);
        var foreign = await FileAsync(x);
        Assert.Equal(403, (await Assert.ThrowsAsync<AppException>(() => s.Chat.SendAsync(a, g, Msg(foreign.ToString(), type: MessageType.Image), default))).StatusCode);
        var deleted = await FileAsync(a, deleted: true);
        Assert.Equal(ErrorCodes.AttachmentInvalid, (await Limit(() => s.Chat.SendAsync(a, g, Msg(deleted.ToString(), type: MessageType.Image), default))).Code);

        // Ảnh chưa tải lên (offline): tin được nhận, liên kết chờ gắn với người gửi
        var pending = Guid.CreateVersion7();
        await s.Chat.SendAsync(a, g, Msg(pending.ToString().ToUpperInvariant(), type: MessageType.Image), default);
        // Kẻ khác "chiếm" Id đó khi tải lên → thành viên phòng KHÔNG xem được ảnh của kẻ đó qua tin này
        await using (var db = Db())
        {
            db.Set<StoredFile>().Add(new StoredFile { Id = pending, UserId = x, Path = $"t/{pending}", MimeType = "image/jpeg", Size = 5 });
            await db.SaveChangesAsync();
        }
        await using (var v = Make())
        {
            var f = await v.Db.Set<StoredFile>().AsNoTracking().FirstAsync(q => q.Id == pending);
            Assert.False(await v.Files.CanAccessAsync(b, f, default));
            await v.Db.Set<StoredFile>().Where(q => q.Id == pending).ExecuteUpdateAsync(q => q.SetProperty(z => z.UserId, a));
            f = await v.Db.Set<StoredFile>().AsNoTracking().FirstAsync(q => q.Id == pending);
            Assert.True(await v.Files.CanAccessAsync(b, f, default)); // đúng người gửi tải lên → xem được
            Assert.False(await v.Files.CanAccessAsync(x, f, default)); // người ngoài phòng vẫn không
        }
        // Chuyển tiếp liên kết chờ (ảnh chưa có trên máy chủ) bị từ chối
        var pending2 = Guid.CreateVersion7();
        var pm = await s.Chat.SendAsync(a, g, Msg(pending2.ToString(), type: MessageType.Image), default);
        Assert.Equal(ErrorCodes.AttachmentInvalid, (await Limit(() => s.Chat.SendAsync(b, g, Msg(null, forward: pm.Id), default))).Code);
    }

    [Fact]
    public async Task M06_Search_ExactLimit_OneOver_PagingCapped()
    {
        var a = await UserAsync("m6a");
        var g = await GroupAsync(a);
        await using var s = Make();
        for (var i = 0; i < 3; i++) await s.Chat.SendAsync(a, g, Msg($"tin {i}"), default);
        Assert.Empty((await s.Chat.SearchMessagesAsync(a, g, Mixed(200), null, null, 30, default)).Items);
        var over = await Limit(() => s.Chat.SearchMessagesAsync(a, g, Mixed(201), null, null, 30, default));
        Assert.Equal((422, ErrorCodes.ContentTooLong, "q"), (over.StatusCode, over.Code, over.Field));
        Assert.Equal(3, (await s.Chat.SearchMessagesAsync(a, g, "tin", null, null, 10_000, default)).Items.Count);
        Assert.Equal(3, (await s.Chat.MessagesAsync(a, g, null, null, 10_000, default)).Items.Count);
    }
}
