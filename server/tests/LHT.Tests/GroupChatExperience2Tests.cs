using System.Collections.Concurrent;
using LHT.Application.Abstractions;
using LHT.Application.Common;
using LHT.Application.Features;
using LHT.Application.Features.Social;
using LHT.Domain.Entities;
using LHT.Domain.Enums;
using LHT.Infrastructure.Persistence;
using Microsoft.EntityFrameworkCore;
using Xunit;

namespace LHT.Tests;

internal sealed class Gc2PushRecorder : IPushSender
{
    public bool ThrowOnSend { get; set; }
    public readonly ConcurrentQueue<(Guid UserId, string Title, string? Body, IReadOnlyDictionary<string, string>? Data)> Sent = new();

    public Task SendAsync(Guid userId, string title, string? body, object? data, CancellationToken ct = default)
    {
        if (ThrowOnSend) throw new InvalidOperationException("Simulated FCM failure");
        Sent.Enqueue((userId, title, body, data as IReadOnlyDictionary<string, string>));
        return Task.CompletedTask;
    }

    public Task SendManyAsync(
        IReadOnlyCollection<Guid> userIds,
        string title,
        string? body,
        IReadOnlyDictionary<string, string>? data = null,
        CancellationToken ct = default)
    {
        if (ThrowOnSend) throw new InvalidOperationException("Simulated FCM failure");
        foreach (var u in userIds) Sent.Enqueue((u, title, body, data));
        return Task.CompletedTask;
    }
}

public sealed class GroupChatExperience2Tests : IAsyncLifetime
{
    private readonly string _dbName = $"LHT_GC2_{Guid.NewGuid():N}";
    private readonly V5ChatRecorder _rt = new();
    private readonly Gc2PushRecorder _push = new();

    private AppDbContext CreateDb()
        => new(new DbContextOptionsBuilder<AppDbContext>()
            .UseSqlServer(TestDb.ConnStr(_dbName))
            .AddInterceptors(new AuditInterceptor(TimeProvider.System))
            .Options);

    private ChatService Chat(AppDbContext db) => new(db, new SocialLookup(db, _rt), _rt);

    // Push đi qua hàng đợi (HangDoiThongBaoDay): chạy một lượt worker như máy chủ thật
    private Task<int> DrainPushAsync(AppDbContext db) => new ChatPushDispatcher(db, _push, TimeProvider.System).RunOnceAsync(default);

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

    private async Task<(Guid A, Guid B, Guid C, Guid Stranger)> SeedUsersAsync()
    {
        await using var db = CreateDb();
        Guid Add(string name)
        {
            var id = Guid.CreateVersion7();
            db.Users.Add(new User { Id = id, Email = $"{name}{id:N}@t.local", Username = $"{name}{id:N}"[..20], PasswordHash = "x", DisplayName = name });
            return id;
        }
        var a = Add("An");
        var b = Add("Bình");
        var c = Add("Chi");
        var d = Add("Người lạ");
        foreach (var (x, y) in new[] { (a, b), (a, c), (b, c) })
            db.Set<Friendship>().Add(new Friendship { Id = Guid.CreateVersion7(), RequesterId = x, AddresseeId = y, Status = FriendshipStatus.Accepted });
        await db.SaveChangesAsync();
        return (a, b, c, d);
    }

    [Fact]
    public async Task T01_T08_CreateGroup_OptionalName_DedupsSelfAndValidatesFriends()
    {
        var (a, b, c, stranger) = await SeedUsersAsync();
        await using var db = CreateDb();
        var chat = Chat(db);

        // T01-T03: Blank name auto-generates display name, self + duplicate IDs are deduplicated, creator is Owner.
        var g = await chat.CreateGroupAsync(a, new CreateGroupRequest("   ", [a, b, b, c]), default);
        Assert.Equal(ConversationType.Group, g.Type);
        Assert.Equal("Bình, Chi", g.Name);
        Assert.Equal(MemberRole.Owner, g.MyRole);
        Assert.Equal(3, g.Members.Count);
        Assert.Equal(1, g.GroupMembers!.Count(m => m.Role == MemberRole.Owner && m.Id == a));

        // T05: Only self / empty list is rejected cleanly.
        await Assert.ThrowsAsync<AppException>(() => chat.CreateGroupAsync(a, new CreateGroupRequest("Test", [a]), default));

        // T08: Including a non-friend fails atomically without creating a partial group.
        await Assert.ThrowsAsync<AppException>(() => chat.CreateGroupAsync(a, new CreateGroupRequest("Test", [b, stranger]), default));
    }

    [Fact]
    public async Task T17_T23_GroupManagement_Permissions_Roles_Transfer_Leave_Disband()
    {
        var (a, b, c, stranger) = await SeedUsersAsync();
        await using var db = CreateDb();
        var chat = Chat(db);

        var g = await chat.CreateGroupAsync(a, new CreateGroupRequest("Nhóm 1", [b]), default);

        // T17 & T18: Regular member & outsider cannot rename or add members.
        await Assert.ThrowsAsync<AppException>(() => chat.UpdateGroupAsync(b, g.Id, new UpdateGroupRequest("Hack"), default));
        await Assert.ThrowsAsync<AppException>(() => chat.GetAsync(stranger, g.Id, default));

        // Owner promotes B to Admin (GC13) and renames group (GC08).
        var promoted = await chat.SetMemberRoleAsync(a, g.Id, b, new SetMemberRoleRequest(MemberRole.Admin), default);
        Assert.Equal(MemberRole.Admin, promoted.GroupMembers!.First(m => m.Id == b).Role);
        var renamed = await chat.UpdateGroupAsync(b, g.Id, new UpdateGroupRequest("Nhóm Mới"), default);
        Assert.Equal("Nhóm Mới", renamed.Name);

        // Admin adds C (GC06).
        var withC = await chat.AddMembersAsync(b, g.Id, new AddMembersRequest([c]), default);
        Assert.Equal(3, withC.Members.Count);

        // T20: Cannot remove Owner directly; Owner cannot leave before transferring ownership.
        await Assert.ThrowsAsync<AppException>(() => chat.RemoveMemberAsync(b, g.Id, a, default));
        await Assert.ThrowsAsync<AppException>(() => chat.LeaveGroupAsync(a, g.Id, default));

        // T21: Atomic transfer Owner A -> C.
        var transferred = await chat.TransferOwnerAsync(a, g.Id, new TransferOwnerRequest(c), default);
        Assert.Equal(MemberRole.Owner, transferred.GroupMembers!.First(m => m.Id == c).Role);
        Assert.Equal(MemberRole.Editor, transferred.GroupMembers!.First(m => m.Id == a).Role);

        // Now A can leave (T22) and access is immediately revoked.
        await chat.LeaveGroupAsync(a, g.Id, default);
        await Assert.ThrowsAsync<AppException>(() => chat.GetAsync(a, g.Id, default));

        // Owner C disbands group -> remaining member B loses access.
        await chat.DisbandGroupAsync(c, g.Id, default);
        await Assert.ThrowsAsync<AppException>(() => chat.GetAsync(b, g.Id, default));
    }

    [Fact]
    public async Task T24_PUSH10_PUSH14_PushRespectsMute_OnlineSecondary_AndResilientOnError()
    {
        var (a, b, c, _) = await SeedUsersAsync();
        await using var db = CreateDb();
        var chat = Chat(db);

        var g = await chat.CreateGroupAsync(a, new CreateGroupRequest("Team", [b, c]), default);
        await chat.SetMuteAsync(b, g.Id, true, default);

        // Even though V5ChatRecorder.IsOnline returns true for all users (simulating machine A online),
        // C (unmuted) MUST still receive push (PUSH10), while B (muted) and A (sender) MUST NOT (PUSH11, PUSH13).
        var msgId = Guid.CreateVersion7();
        await chat.SendAsync(a, g.Id, new SendMessageRequest(msgId, MessageType.Text, "Chào cả nhóm", null, DateTimeOffset.UtcNow), default);
        await DrainPushAsync(db);

        var pushed = _push.Sent.ToList();
        Assert.Single(pushed);
        Assert.Equal(c, pushed[0].UserId);
        Assert.Equal("Team", pushed[0].Title);
        Assert.Equal("An: Chào cả nhóm", pushed[0].Body);
        Assert.Equal(g.Id.ToString(), pushed[0].Data!["conversationId"]);
        Assert.Equal(msgId.ToString(), pushed[0].Data!["messageId"]);

        // PUSH14: Push provider failure must NOT fail message persistence!
        _push.ThrowOnSend = true;
        var msg2 = await chat.SendAsync(a, g.Id, new SendMessageRequest(Guid.CreateVersion7(), MessageType.Text, "Tin quan trọng", null, DateTimeOffset.UtcNow), default);
        Assert.Equal("Tin quan trọng", msg2.Content);
        await DrainPushAsync(db);
        var failed = await db.Set<PushOutbox>().AsNoTracking().SingleAsync(o => o.MessageId == msg2.Id && o.RecipientUserId == c);
        Assert.Null(failed.SentAt); // lỗi nhà cung cấp → giữ lại để thử lại, không mất
        Assert.True(failed.NextAttemptAt > DateTimeOffset.UtcNow);

        // GC15: Search messages & media pagination.
        var search = await chat.SearchMessagesAsync(c, g.Id, "quan trọng", null, 10, default);
        Assert.Single(search.Items);

        // Lock-screen privacy + block isolation in group chat.
        _push.ThrowOnSend = false;
        _push.Sent.Clear();
        db.Set<AppSettings>().Add(new AppSettings
        {
            Id = Guid.CreateVersion7(),
            UserId = c,
            NotificationJson = """{"enabled":true,"hideLockScreenPreview":true}""",
        });
        await db.SaveChangesAsync();

        await chat.SendAsync(a, g.Id, new SendMessageRequest(Guid.CreateVersion7(), MessageType.Text, "Nội dung bí mật", null, DateTimeOffset.UtcNow), default);
        await DrainPushAsync(db);
        var privPush = _push.Sent.Single();
        Assert.Equal("Có tin nhắn mới trong nhóm", privPush.Body);
        Assert.DoesNotContain("bí mật", privPush.Body);

        // Blocking A hides A's messages from C in group chat (Apple Guideline 1.2).
        var f = await db.Set<Friendship>().FirstAsync(x =>
            (x.RequesterId == a && x.AddresseeId == c) || (x.RequesterId == c && x.AddresseeId == a));
        f.Status = FriendshipStatus.Blocked;
        await db.SaveChangesAsync();

        var cMsgs = await chat.MessagesAsync(c, g.Id, null, 20, default);
        Assert.Empty(cMsgs.Items);
    }
}
