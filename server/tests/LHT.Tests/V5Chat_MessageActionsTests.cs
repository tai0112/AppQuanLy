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

/// <summary>Ghi lại sự kiện realtime để kiểm tra phạm vi người nhận.</summary>
internal sealed class V5ChatRecorder : IRealtimeNotifier
{
    public readonly ConcurrentQueue<(string Method, List<Guid> Users, object Payload)> Events = new();
    public Task ToUsersChatAsync(IEnumerable<Guid> userIds, string method, object payload, CancellationToken ct = default)
    {
        Events.Enqueue((method, userIds.ToList(), payload));
        return Task.CompletedTask;
    }
    public Task ToUsersAsync(IEnumerable<Guid> userIds, string method, object payload, CancellationToken ct = default) => Task.CompletedTask;
    public bool IsOnline(Guid userId) => true;
    public List<(string Method, List<Guid> Users, object Payload)> Of(string method) => Events.Where(e => e.Method == method).ToList();
}

internal sealed class V5ChatNoPush : IPushSender
{
    public Task SendAsync(Guid userId, string title, string? body, object? data, CancellationToken ct = default) => Task.CompletedTask;
}

internal sealed class V5ChatMemStorage : IFileStorage
{
    public readonly ConcurrentDictionary<string, byte[]> Files = new();
    public Task<string> SaveAsync(Guid userId, Guid fileId, string extension, Stream content, CancellationToken ct = default)
    {
        using var ms = new MemoryStream();
        content.CopyTo(ms);
        var path = $"{userId}/{fileId}{extension}";
        Files[path] = ms.ToArray();
        return Task.FromResult(path);
    }
    public Task<Stream?> OpenReadAsync(string path, CancellationToken ct = default)
        => Task.FromResult<Stream?>(Files.TryGetValue(path, out var b) ? new MemoryStream(b) : null);
    public Task DeleteAsync(string path, CancellationToken ct = default) => Task.CompletedTask;
}

/// <summary>
/// Thao tác tin nhắn (ER29–ER33) + quyền tải ảnh (ER10): idempotency gửi (M02/M03), thu hồi (MI19–21, MI25, MI29),
/// xoá phía tôi (MI22, MI23, MI43), ảnh thu hồi / không có quyền (MI26, M20), trả lời khác phòng (MI35),
/// chuyển tiếp (MI36, MI38, MI39), cảm xúc (MI40–42), chặn lúc ghi (MI44).
/// </summary>
public sealed class V5Chat_MessageActionsTests : IAsyncLifetime
{
    private readonly string _dbName = $"LHT_V5Chat_{Guid.NewGuid():N}";
    private readonly V5ChatRecorder _rt = new();
    private readonly V5ChatMemStorage _storage = new();

    private AppDbContext CreateDb()
        => new(new DbContextOptionsBuilder<AppDbContext>()
            .UseSqlServer(TestDb.ConnStr(_dbName))
            .AddInterceptors(new AuditInterceptor(TimeProvider.System))
            .Options);

    private ChatService Chat(AppDbContext db) => new(db, new SocialLookup(db, _rt), _rt, new V5ChatNoPush());
    private FileService Files(AppDbContext db) => new(db, _storage);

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

    private sealed record World(Guid A, Guid B, Guid C, Guid Direct, Guid Group, Guid DirectAC);

    /// <summary>A, B, C là bạn của nhau; phòng 1-1 A–B, A–C và nhóm A,B,C.</summary>
    private async Task<World> SetupAsync()
    {
        await using var db = CreateDb();
        Guid U(string n)
        {
            var id = Guid.CreateVersion7();
            db.Users.Add(new User { Id = id, Email = $"{n}{id:N}@t.local", Username = $"{n}{id:N}"[..20], PasswordHash = "x", DisplayName = n });
            return id;
        }
        var a = U("a"); var b = U("b"); var c = U("c");
        foreach (var (x, y) in new[] { (a, b), (a, c), (b, c) })
            db.Set<Friendship>().Add(new Friendship { Id = Guid.CreateVersion7(), RequesterId = x, AddresseeId = y, Status = FriendshipStatus.Accepted });
        await db.SaveChangesAsync();
        var chat = Chat(db);
        var direct = (await chat.GetOrCreateDirectAsync(a, b, default)).Id;
        var directAc = (await chat.GetOrCreateDirectAsync(a, c, default)).Id;
        var group = (await chat.CreateGroupAsync(a, new CreateGroupRequest("Nhóm", [b, c]), default)).Id;
        return new World(a, b, c, direct, group, directAc);
    }

    private static SendMessageRequest Text(string content, Guid? id = null, Guid? replyTo = null, Guid? forward = null)
        => new(id ?? Guid.CreateVersion7(), MessageType.Text, content, replyTo, DateTimeOffset.UtcNow, forward);

    private static async Task<AppException> Throws(Func<Task> f) => await Assert.ThrowsAsync<AppException>(f);

    // ───────────── M02 / M03 / M05: idempotency

    [Fact]
    public async Task M02_SameClientId_SentTwice_And_Concurrently_CreatesExactlyOneMessage()
    {
        var w = await SetupAsync();
        var id = Guid.CreateVersion7();
        // Hai yêu cầu song song cùng Id (hai DbContext như hai request thật)
        await using var db1 = CreateDb();
        await using var db2 = CreateDb();
        var r = await Task.WhenAll(Chat(db1).SendAsync(w.A, w.Direct, Text("xin chào", id), default),
                                   Chat(db2).SendAsync(w.A, w.Direct, Text("xin chào", id), default));
        Assert.All(r, d => Assert.Equal(id, d.Id));
        // Gửi lại sau (retry sau reconnect)
        await using var db3 = CreateDb();
        var again = await Chat(db3).SendAsync(w.A, w.Direct, Text("xin chào", id), default);
        Assert.Equal(id, again.Id);
        Assert.Equal(1, await db3.Messages.CountAsync(m => m.Id == id));
        Assert.Single(_rt.Of("MessageReceived"), e => ((MessageDto)e.Payload).Id == id);
    }

    [Fact]
    public async Task M02_ReusingAnotherUsersMessageId_IsRejected_NotLeaked()
    {
        var w = await SetupAsync();
        await using var db = CreateDb();
        var sent = await Chat(db).SendAsync(w.A, w.Group, Text("bí mật"), default);
        var ex = await Throws(() => Chat(db).SendAsync(w.C, w.DirectAC, Text("x", sent.Id), default));
        Assert.Equal(409, ex.StatusCode);
    }

    // ───────────── Thu hồi

    [Fact]
    public async Task MI19_AuthorRecall_BothSidesSeePlaceholder_ContentGone_LastPreviewUpdated()
    {
        var w = await SetupAsync();
        await using var db = CreateDb();
        var chat = Chat(db);
        var m = await chat.SendAsync(w.A, w.Direct, Text("nội dung riêng"), default);
        var rec = await chat.RecallAsync(w.A, w.Direct, m.Id, default);
        Assert.True(rec.IsRecalled);
        Assert.Equal(ChatService.RecalledText, rec.Content);

        foreach (var u in new[] { w.A, w.B })
        {
            var page = await chat.MessagesAsync(u, w.Direct, null, 30, default);
            var x = Assert.Single(page.Items);
            Assert.True(x.IsRecalled);
            Assert.Equal(ChatService.RecalledText, x.Content);
            var conv = (await chat.ListAsync(u, default)).First(c => c.Id == w.Direct);
            Assert.True(conv.LastMessage!.IsRecalled);
            Assert.DoesNotContain("nội dung riêng", conv.LastMessage.Content);
        }
        Assert.Null((await db.Messages.AsNoTracking().FirstAsync(x => x.Id == m.Id)).Content);
        var ev = Assert.Single(_rt.Of("MessageUpdated"));
        Assert.Equal(new[] { w.A, w.B }.OrderBy(x => x), ev.Users.OrderBy(x => x));
    }

    [Fact]
    public async Task MI20_RecipientCannotRecall()
    {
        var w = await SetupAsync();
        await using var db = CreateDb();
        var m = await Chat(db).SendAsync(w.A, w.Direct, Text("hi"), default);
        var ex = await Throws(() => Chat(db).RecallAsync(w.B, w.Direct, m.Id, default));
        Assert.Equal(403, ex.StatusCode);
        // Người ngoài phòng cũng không
        Assert.Equal(403, (await Throws(() => Chat(db).RecallAsync(w.C, w.Direct, m.Id, default))).StatusCode);
        Assert.False((await Chat(db).MessagesAsync(w.B, w.Direct, null, 30, default)).Items[0].IsRecalled);
    }

    [Fact]
    public async Task MI21_MI29_GroupRecall_ReachesAllMembers_Once()
    {
        var w = await SetupAsync();
        await using var db = CreateDb();
        var m = await Chat(db).SendAsync(w.A, w.Group, Text("nhóm"), default);
        await Chat(db).RecallAsync(w.A, w.Group, m.Id, default);
        await Chat(db).RecallAsync(w.A, w.Group, m.Id, default); // bấm hai lần / gửi lại
        var ev = Assert.Single(_rt.Of("MessageUpdated"));
        Assert.Equal(3, ev.Users.Count);
        foreach (var u in new[] { w.A, w.B, w.C })
            Assert.True((await Chat(db).MessagesAsync(u, w.Group, null, 30, default)).Items.Single().IsRecalled);
    }

    [Fact]
    public async Task MI25_RecalledContent_NotLeakedViaReplyPreview_And_CannotReplyOrForward()
    {
        var w = await SetupAsync();
        await using var db = CreateDb();
        var chat = Chat(db);
        var orig = await chat.SendAsync(w.A, w.Group, Text("gốc nhạy cảm"), default);
        var reply = await chat.SendAsync(w.B, w.Group, Text("trả lời", replyTo: orig.Id), default);
        Assert.Equal("gốc nhạy cảm", reply.ReplyTo!.Content);

        await chat.RecallAsync(w.A, w.Group, orig.Id, default);
        var items = (await chat.MessagesAsync(w.C, w.Group, null, 30, default)).Items;
        var r = items.Single(x => x.Id == reply.Id);
        Assert.True(r.ReplyTo!.IsRecalled);
        Assert.Null(r.ReplyTo.Content);
        Assert.DoesNotContain(items, x => x.Content == "gốc nhạy cảm");

        Assert.Equal(409, (await Throws(() => chat.SendAsync(w.B, w.Group, Text("x", replyTo: orig.Id), default))).StatusCode);
        Assert.Equal(409, (await Throws(() => chat.SendAsync(w.B, w.Direct, Text("", forward: orig.Id), default))).StatusCode);
    }

    // ───────────── Xoá phía tôi

    [Fact]
    public async Task MI22_MI23_MI43_HideForMe_OnlyAffectsMe_SyncedAcrossMyDevices_NoFanOut()
    {
        var w = await SetupAsync();
        await using var db = CreateDb();
        var m1 = await Chat(db).SendAsync(w.B, w.Group, Text("một"), default);
        var m2 = await Chat(db).SendAsync(w.B, w.Group, Text("hai"), default);

        // Thiết bị 1 của A ẩn tin cuối; thiết bị 2 (request khác) ẩn lại cùng tin → không lỗi, không trùng
        await using (var d1 = CreateDb()) await Chat(d1).HideAsync(w.A, w.Group, m2.Id, default);
        await using (var d2 = CreateDb()) await Chat(d2).HideAsync(w.A, w.Group, m2.Id, default);
        Assert.Equal(1, await db.MessageHides.CountAsync(h => h.MessageId == m2.Id));

        await using var dev2 = CreateDb();
        var mine = (await Chat(dev2).MessagesAsync(w.A, w.Group, null, 30, default)).Items;
        Assert.Equal(new[] { m1.Id }, mine.Select(x => x.Id));
        var conv = (await Chat(dev2).ListAsync(w.A, default)).First(c => c.Id == w.Group);
        Assert.Equal(m1.Id, conv.LastMessage!.Id); // tin cuối hiển thị = tin còn thấy được

        foreach (var u in new[] { w.B, w.C })
            Assert.Equal(2, (await Chat(db).MessagesAsync(u, w.Group, null, 30, default)).Items.Count);

        // Sự kiện ẩn chỉ đến chính A (mọi thiết bị của A), không đến B/C
        Assert.All(_rt.Of("MessageHidden"), e => Assert.Equal(new[] { w.A }, e.Users));
        Assert.Equal(403, (await Throws(() => Chat(db).HideAsync(w.B, w.DirectAC, m1.Id, default))).StatusCode);
    }

    // ───────────── Trả lời

    [Fact]
    public async Task MI35_ReplyToMessageFromAnotherRoom_IsRejected()
    {
        var w = await SetupAsync();
        await using var db = CreateDb();
        var other = await Chat(db).SendAsync(w.A, w.Group, Text("phòng khác"), default);
        var ex = await Throws(() => Chat(db).SendAsync(w.A, w.Direct, Text("rep", replyTo: other.Id), default));
        Assert.Equal(422, ex.StatusCode);
        Assert.Equal(0, await db.Messages.CountAsync(m => m.ConversationId == w.Direct));
    }

    // ───────────── Chuyển tiếp

    [Fact]
    public async Task MI36_MI39_Forward_CreatesIndependentMessage_RetryNoDuplicate()
    {
        var w = await SetupAsync();
        await using var db = CreateDb();
        var src = await Chat(db).SendAsync(w.B, w.Group, Text("xem https://example.com/a?b=1#c"), default);
        var fid = Guid.CreateVersion7();
        var f1 = await Chat(db).SendAsync(w.A, w.DirectAC, new SendMessageRequest(fid, MessageType.Text, "bị bỏ qua", null, null, src.Id), default);
        var f2 = await Chat(db).SendAsync(w.A, w.DirectAC, new SendMessageRequest(fid, MessageType.Text, "bị bỏ qua", null, null, src.Id), default);
        Assert.Equal(f1.Id, f2.Id);
        Assert.True(f1.IsForwarded);
        Assert.Equal(w.A, f1.SenderId);
        Assert.Equal(src.Content, f1.Content);
        Assert.Equal(1, await db.Messages.CountAsync(m => m.ConversationId == w.DirectAC));
        // Thu hồi tin gốc không thu hồi bản đã chuyển tiếp
        await Chat(db).RecallAsync(w.B, w.Group, src.Id, default);
        Assert.False((await Chat(db).MessagesAsync(w.C, w.DirectAC, null, 30, default)).Items.Single().IsRecalled);
    }

    [Fact]
    public async Task MI38_MI44_ForwardOrSendOrReact_IntoBlockedDirect_RejectedAtCommit()
    {
        var w = await SetupAsync();
        await using var db = CreateDb();
        var src = await Chat(db).SendAsync(w.B, w.Group, Text("nguồn"), default);
        var inDirect = await Chat(db).SendAsync(w.C, w.DirectAC, Text("trước khi chặn"), default);
        // C chặn A sau khi A đã mở phòng
        var f = await db.Set<Friendship>().FirstAsync(x => (x.RequesterId == w.A && x.AddresseeId == w.C) || (x.RequesterId == w.C && x.AddresseeId == w.A));
        f.Status = FriendshipStatus.Blocked;
        f.RequesterId = w.C;
        f.AddresseeId = w.A;
        await db.SaveChangesAsync();

        Assert.Equal(403, (await Throws(() => Chat(db).SendAsync(w.A, w.DirectAC, new SendMessageRequest(Guid.CreateVersion7(), MessageType.Text, null, null, null, src.Id), default))).StatusCode);
        Assert.Equal(403, (await Throws(() => Chat(db).SendAsync(w.A, w.DirectAC, Text("hi"), default))).StatusCode);
        Assert.Equal(403, (await Throws(() => Chat(db).ReactAsync(w.A, w.DirectAC, inDirect.Id, ReactionKind.Love, default))).StatusCode);
        // Người không thuộc phòng nguồn không chuyển tiếp được
        var gone = await Chat(db).SendAsync(w.A, w.Direct, Text("A-B riêng"), default);
        Assert.Equal(403, (await Throws(() => Chat(db).SendAsync(w.C, w.Group, Text("", forward: gone.Id), default))).StatusCode);
    }

    // ───────────── Cảm xúc

    [Fact]
    public async Task MI40_MI41_MI42_Reactions_AddChangeRemove_Concurrent_Recalled()
    {
        var w = await SetupAsync();
        await using var db = CreateDb();
        var m = await Chat(db).SendAsync(w.A, w.Group, Text("vui"), default);

        await Chat(db).ReactAsync(w.B, w.Group, m.Id, ReactionKind.Love, default);
        await Chat(db).ReactAsync(w.C, w.Group, m.Id, ReactionKind.Love, default);
        var r = await Chat(db).ReactAsync(w.C, w.Group, m.Id, ReactionKind.Haha, default); // đổi
        Assert.Equal(new[] { (ReactionKind.Love, 1), (ReactionKind.Haha, 1) }, r.Reactions.Select(x => (x.Kind, x.Count)));
        r = await Chat(db).ReactAsync(w.B, w.Group, m.Id, null, default); // bỏ
        Assert.Equal(new[] { (ReactionKind.Haha, 1) }, r.Reactions.Select(x => (x.Kind, x.Count)));

        // Hai thiết bị của A cùng thả lần đầu → đúng một bản ghi
        await using var d1 = CreateDb();
        await using var d2 = CreateDb();
        await Task.WhenAll(Chat(d1).ReactAsync(w.A, w.Group, m.Id, ReactionKind.Wow, default),
                           Chat(d2).ReactAsync(w.A, w.Group, m.Id, ReactionKind.Like, default));
        await using var d3 = CreateDb();
        Assert.Equal(1, await d3.Reactions.CountAsync(x => x.TargetType == ReactionTarget.Message && x.TargetId == m.Id && x.ReactorUserId == w.A));

        var page = (await Chat(d3).MessagesAsync(w.A, w.Group, null, 30, default)).Items.Single();
        Assert.Equal(2, page.Reactions!.Sum(x => x.Count));
        Assert.NotNull(page.MyReaction);
        Assert.All(_rt.Of("MessageReactions"), e => Assert.Equal(3, e.Users.Count));

        await Chat(d3).RecallAsync(w.A, w.Group, m.Id, default);
        Assert.Equal(409, (await Throws(() => Chat(d3).ReactAsync(w.B, w.Group, m.Id, ReactionKind.Sad, default))).StatusCode);
        Assert.Empty((await Chat(d3).MessagesAsync(w.B, w.Group, null, 30, default)).Items.Single().Reactions!);
    }

    // ───────────── Quyền tải ảnh

    private static readonly byte[] Jpeg = [0xFF, 0xD8, 0xFF, 0xE0, 0, 0x10, (byte)'J', (byte)'F', (byte)'I', (byte)'F', 0, 1, 1, 0, 0, 1];

    private async Task<Guid> UploadAsync(AppDbContext db, Guid owner, byte[] bytes, string mime = "image/jpeg")
    {
        var id = Guid.CreateVersion7();
        await Files(db).UploadAsync(owner, id, new MemoryStream(bytes), "IMG secret chat.jpg", mime, bytes.Length, default);
        return id;
    }

    [Fact]
    public async Task MI26_M20_ImageDownload_RequiresLivePermission()
    {
        var w = await SetupAsync();
        await using var db = CreateDb();
        var fid = await UploadAsync(db, w.A, Jpeg);
        var msg = await Chat(db).SendAsync(w.A, w.Direct, new SendMessageRequest(Guid.CreateVersion7(), MessageType.Image, fid.ToString(), null, null), default);

        var ok = await Files(db).OpenForDownloadAsync(w.B, fid, default);
        Assert.Equal("image/jpeg", ok.Mime);
        Assert.Equal(Jpeg, ok.Bytes);
        // C không thuộc phòng → từ chối (404, không lộ sự tồn tại)
        Assert.Equal(404, (await Throws(() => Files(db).OpenForDownloadAsync(w.C, fid, default))).StatusCode);

        // Thu hồi → B không còn quyền qua tin đó; chủ ảnh vẫn tải được
        await Chat(db).RecallAsync(w.A, w.Direct, msg.Id, default);
        Assert.Equal(404, (await Throws(() => Files(db).OpenForDownloadAsync(w.B, fid, default))).StatusCode);
        Assert.Equal(Jpeg, (await Files(db).OpenForDownloadAsync(w.A, fid, default)).Bytes);

        // B không gửi được ảnh của người khác bằng cách gắn mã file
        Assert.Equal(403, (await Throws(() => Chat(db).SendAsync(w.B, w.Direct, new SendMessageRequest(Guid.CreateVersion7(), MessageType.Image, fid.ToString(), null, null), default))).StatusCode);
    }

    [Fact]
    public async Task M20_PostImage_Download_FollowsAudience_And_Block()
    {
        var w = await SetupAsync();
        await using var db = CreateDb();
        var fid = await UploadAsync(db, w.A, Jpeg);
        var post = new Post { Id = Guid.CreateVersion7(), AuthorId = w.A, Visibility = PostVisibility.Custom };
        db.Set<Post>().Add(post);
        db.Set<PostAudience>().Add(new PostAudience { Id = Guid.CreateVersion7(), PostId = post.Id, ViewerUserId = w.B });
        db.Set<Attachment>().Add(new Attachment { Id = Guid.CreateVersion7(), UserId = w.A, OwnerType = AttachmentOwnerType.Post, OwnerId = post.Id, FileId = fid });
        await db.SaveChangesAsync();

        Assert.NotNull((await Files(db).OpenForDownloadAsync(w.B, fid, default)).Bytes);
        Assert.Equal(404, (await Throws(() => Files(db).OpenForDownloadAsync(w.C, fid, default))).StatusCode);
        var f = await db.Set<Friendship>().FirstAsync(x => (x.RequesterId == w.A && x.AddresseeId == w.B) || (x.RequesterId == w.B && x.AddresseeId == w.A));
        f.Status = FriendshipStatus.Blocked;
        await db.SaveChangesAsync();
        Assert.Equal(404, (await Throws(() => Files(db).OpenForDownloadAsync(w.B, fid, default))).StatusCode);
    }

    [Fact]
    public async Task M23_CorruptFile_IsRejected_NotServedAsImage()
    {
        var w = await SetupAsync();
        await using var db = CreateDb();
        var fid = await UploadAsync(db, w.A, "<html>not an image</html>"u8.ToArray());
        var ex = await Throws(() => Files(db).OpenForDownloadAsync(w.A, fid, default));
        Assert.Equal(422, ex.StatusCode);
        Assert.Equal("image/png", FileService.SniffImage([0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A]));
        Assert.Null(FileService.SniffImage([0x00, 0x01]));
    }
}
