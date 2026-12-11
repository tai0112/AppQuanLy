using System.Collections.Concurrent;
using LHT.Application.Abstractions;
using LHT.Application.Features;
using LHT.Application.Features.Social;
using LHT.Domain.Entities;
using LHT.Domain.Enums;
using LHT.Infrastructure.Persistence;
using Microsoft.EntityFrameworkCore;
using Xunit;

namespace LHT.Tests;

/// <summary>Nhà cung cấp push giả: ghi lại lần gửi; <see cref="Fail"/> chọn người nhận lỗi tạm thời, <see cref="Throw"/> mô phỏng sập kết nối.</summary>
internal sealed class OutboxPushRecorder : IPushSender
{
    public readonly ConcurrentQueue<(Guid UserId, string Title, string? Body, string MessageId)> Sent = new();
    public Func<Guid, bool> Fail { get; set; } = _ => false;
    public bool Throw { get; set; }
    public int Delay { get; set; }

    public Task SendAsync(Guid userId, string title, string? body, object? data, CancellationToken ct = default) => throw new NotSupportedException();

    public async Task<PushDelivery> DeliverAsync(IReadOnlyCollection<Guid> userIds, string title, string? body, IReadOnlyDictionary<string, string>? data = null, CancellationToken ct = default)
    {
        if (Delay > 0) await Task.Delay(Delay, ct);
        if (Throw) throw new HttpRequestException("FCM không phản hồi");
        var retry = userIds.Where(Fail).ToHashSet();
        foreach (var u in userIds.Where(u => !retry.Contains(u))) Sent.Enqueue((u, title, body, data!["messageId"]));
        return retry.Count == 0 ? PushDelivery.Ok : new PushDelivery(retry, "Unavailable: thử lại sau");
    }
}

internal sealed class ManualClock(DateTimeOffset now) : TimeProvider
{
    public DateTimeOffset Now { get; set; } = now;
    public override DateTimeOffset GetUtcNow() => Now;
}

/// <summary>
/// Mục 5 kế hoạch ổn định: thông báo đẩy tin nhắn qua SQL Outbox — ghi cùng giao dịch, nhận việc an toàn giữa nhiều worker,
/// thử lại khi FCM/APNs lỗi tạm thời, worker chết thì nhận lại, xét tắt tiếng / chặn / riêng tư lúc gửi.
/// </summary>
public sealed class ChatPushOutboxTests : IAsyncLifetime
{
    private readonly string _dbName = $"LHT_PushOutbox_{Guid.NewGuid():N}";
    private readonly V5ChatRecorder _rt = new();
    private readonly OutboxPushRecorder _push = new();
    private readonly ManualClock _clock = new(DateTimeOffset.UtcNow);

    private AppDbContext CreateDb()
        => new(new DbContextOptionsBuilder<AppDbContext>()
            .UseSqlServer(TestDb.ConnStr(_dbName))
            .AddInterceptors(new AuditInterceptor(TimeProvider.System))
            .Options);

    private ChatService Chat(AppDbContext db) => new(db, new SocialLookup(db, _rt), _rt);

    private async Task<int> RunAsync()
    {
        await using var db = CreateDb();
        return await new ChatPushDispatcher(db, _push, _clock).RunOnceAsync(default);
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

    private async Task<(Guid A, Guid B, Guid C, Guid Group)> SeedAsync()
    {
        Guid a, b, c;
        await using (var db = CreateDb())
        {
            Guid Add(string name)
            {
                var id = Guid.CreateVersion7();
                db.Users.Add(new User { Id = id, Email = $"{id:N}@t.local", Username = $"u{id:N}"[..20], PasswordHash = "x", DisplayName = name });
                return id;
            }
            (a, b, c) = (Add("An"), Add("Bình"), Add("Chi"));
            foreach (var (x, y) in new[] { (a, b), (a, c), (b, c) })
                db.Set<Friendship>().Add(new Friendship { Id = Guid.CreateVersion7(), RequesterId = x, AddresseeId = y, Status = FriendshipStatus.Accepted });
            await db.SaveChangesAsync();
        }
        await using var db2 = CreateDb();
        var g = await Chat(db2).CreateGroupAsync(a, new CreateGroupRequest("Team", [b, c]), default);
        return (a, b, c, g.Id);
    }

    private async Task<Guid> SendAsync(Guid me, Guid conv, string text = "Xin chào", Guid? id = null)
    {
        await using var db = CreateDb();
        var m = await Chat(db).SendAsync(me, conv, new SendMessageRequest(id ?? Guid.CreateVersion7(), MessageType.Text, text, null, DateTimeOffset.UtcNow), default);
        var real = DateTimeOffset.UtcNow;
        if (_clock.Now < real) _clock.Now = real; // đồng hồ worker không chậm hơn lúc tin vào hàng đợi
        return m.Id;
    }

    private async Task<List<PushOutbox>> RowsAsync(Guid messageId)
    {
        await using var db = CreateDb();
        return await db.Set<PushOutbox>().AsNoTracking().Where(o => o.MessageId == messageId).ToListAsync();
    }

    [Fact]
    public async Task P01_Outbox_rows_written_with_message_one_per_recipient_idempotent_on_resend()
    {
        var (a, b, c, g) = await SeedAsync();
        var id = await SendAsync(a, g);
        var rows = await RowsAsync(id);
        Assert.Equal(new[] { b, c }.OrderBy(x => x), rows.Select(r => r.RecipientUserId).OrderBy(x => x));
        Assert.All(rows, r => Assert.Null(r.SentAt));

        await SendAsync(a, g, id: id); // app gửi lại cùng Id (mất phản hồi) → không thêm dòng
        Assert.Equal(2, (await RowsAsync(id)).Count);
    }

    [Fact]
    public async Task P02_Rolled_back_transaction_leaves_neither_message_nor_outbox()
    {
        var (a, _, _, g) = await SeedAsync();
        var id = Guid.CreateVersion7();
        await using (var db = CreateDb())
        {
            await using var tx = await db.Database.BeginTransactionAsync();
            await Chat(db).SendAsync(a, g, new SendMessageRequest(id, MessageType.Text, "Sẽ huỷ", null, DateTimeOffset.UtcNow), default);
            await tx.RollbackAsync();
        }
        await using var check = CreateDb();
        Assert.False(await check.Set<Message>().IgnoreQueryFilters().AnyAsync(m => m.Id == id));
        Assert.Empty(await RowsAsync(id));
    }

    [Fact]
    public async Task P03_Dispatch_sends_once_then_marks_done()
    {
        var (a, b, c, g) = await SeedAsync();
        var id = await SendAsync(a, g, "Họp lúc 3h");
        Assert.Equal(2, await RunAsync());
        Assert.Equal(0, await RunAsync());
        var sent = _push.Sent.ToList();
        Assert.Equal(2, sent.Count);
        Assert.All(sent, s => Assert.Equal(("Team", "An: Họp lúc 3h"), (s.Title, s.Body)));
        Assert.All(await RowsAsync(id), r => { Assert.NotNull(r.SentAt); Assert.Null(r.ClaimToken); Assert.Equal(1, r.Attempts); });
    }

    [Fact]
    public async Task P04_Transient_failure_retries_only_failed_recipient_with_backoff()
    {
        var (a, b, c, g) = await SeedAsync();
        var id = await SendAsync(a, g);
        _push.Fail = u => u == c;
        await RunAsync();
        var rows = await RowsAsync(id);
        Assert.NotNull(rows.Single(r => r.RecipientUserId == b).SentAt);
        var rc = rows.Single(r => r.RecipientUserId == c);
        Assert.Null(rc.SentAt);
        Assert.Equal("Unavailable: thử lại sau", rc.LastError);
        Assert.Equal(_clock.Now + ChatPushDispatcher.Backoff(1), rc.NextAttemptAt);

        _push.Fail = _ => false;
        Assert.Equal(0, await RunAsync()); // chưa tới hạn
        _clock.Now += TimeSpan.FromSeconds(6);
        Assert.Equal(1, await RunAsync());
        Assert.Equal(1, _push.Sent.Count(s => s.UserId == b)); // B không bị báo lần hai
        Assert.Equal(1, _push.Sent.Count(s => s.UserId == c));
        Assert.Equal(2, (await RowsAsync(id)).Single(r => r.RecipientUserId == c).Attempts);
    }

    [Fact]
    public async Task P05_Provider_exception_keeps_rows_and_gives_up_after_max_attempts()
    {
        var (a, _, _, g) = await SeedAsync();
        var id = await SendAsync(a, g);
        _push.Throw = true;
        for (var i = 0; i < ChatPushDispatcher.MaxAttempts; i++)
        {
            Assert.Equal(2, await RunAsync());
            _clock.Now += TimeSpan.FromMinutes(31); // vượt backoff (tối đa 30 phút); 8 lượt vẫn chưa quá 6 giờ tuổi tin
        }
        var rows = await RowsAsync(id);
        Assert.All(rows, r => { Assert.NotNull(r.GaveUpAt); Assert.Null(r.SentAt); Assert.Equal(ChatPushDispatcher.MaxAttempts, r.Attempts); });
        _push.Throw = false;
        Assert.Equal(0, await RunAsync());
        Assert.Empty(_push.Sent);
    }

    [Fact]
    public async Task P06_Dead_worker_claim_expires_and_is_reclaimed_live_claim_is_not_touched()
    {
        var (a, b, c, g) = await SeedAsync();
        var id = await SendAsync(a, g);
        await using (var db = CreateDb())
        {
            // Worker X nhận việc dòng của B rồi chết (hết hạn giữ); worker Y đang giữ dòng của C (còn hạn)
            await db.Set<PushOutbox>().Where(o => o.MessageId == id && o.RecipientUserId == b)
                .ExecuteUpdateAsync(s => s.SetProperty(o => o.ClaimToken, Guid.NewGuid()).SetProperty(o => o.ClaimedUntil, _clock.Now.AddSeconds(-1)).SetProperty(o => o.Attempts, 1));
            await db.Set<PushOutbox>().Where(o => o.MessageId == id && o.RecipientUserId == c)
                .ExecuteUpdateAsync(s => s.SetProperty(o => o.ClaimToken, Guid.NewGuid()).SetProperty(o => o.ClaimedUntil, _clock.Now.AddMinutes(1)).SetProperty(o => o.Attempts, 1));
        }
        Assert.Equal(1, await RunAsync());
        Assert.Equal(b, _push.Sent.Single().UserId);
        var rows = await RowsAsync(id);
        Assert.Equal(2, rows.Single(r => r.RecipientUserId == b).Attempts);
        Assert.Null(rows.Single(r => r.RecipientUserId == c).SentAt);

        _clock.Now += ChatPushDispatcher.Lease; // Y cũng chết → hết hạn → nhận lại
        Assert.Equal(1, await RunAsync());
        Assert.Equal(1, _push.Sent.Count(s => s.UserId == c));
    }

    [Fact]
    public async Task P07_Concurrent_workers_never_send_the_same_row_twice()
    {
        var (a, _, _, g) = await SeedAsync();
        for (var i = 0; i < 120; i++) await SendAsync(a, g, $"Tin {i}"); // 240 dòng
        _push.Delay = 5;
        var workers = Enumerable.Range(0, 4).Select(_ => Task.Run(async () =>
        {
            while (await RunAsync() > 0) { }
        }));
        await Task.WhenAll(workers);
        var sent = _push.Sent.ToList();
        Assert.Equal(240, sent.Count);
        Assert.Equal(240, sent.Select(s => (s.UserId, s.MessageId)).Distinct().Count());
        await using var db = CreateDb();
        Assert.False(await db.Set<PushOutbox>().AnyAsync(o => o.SentAt == null));
    }

    [Fact]
    public async Task P08_Rules_are_applied_at_send_time_mute_block_disabled_privacy_recall()
    {
        var (a, b, c, g) = await SeedAsync();
        var recalled = await SendAsync(a, g, "Lỡ tay");
        await using (var db = CreateDb()) await Chat(db).RecallAsync(a, g, recalled, default);
        var id = await SendAsync(a, g, "Nội dung bí mật");
        await using (var db = CreateDb())
        {
            // Sau khi tin vào hàng đợi: B tắt tiếng phòng, C bật "ẩn nội dung trên màn khoá"
            await Chat(db).SetMuteAsync(b, g, true, default);
            db.Set<AppSettings>().Add(new AppSettings { Id = Guid.CreateVersion7(), UserId = c, NotificationJson = """{"enabled":true,"hideLockScreenPreview":true}""" });
            await db.SaveChangesAsync();
        }
        await RunAsync();
        var sent = _push.Sent.ToList();
        var only = Assert.Single(sent);
        Assert.Equal((c, "Team", "Có tin nhắn mới trong nhóm"), (only.UserId, only.Title, only.Body));
        Assert.All(await RowsAsync(recalled), r => Assert.StartsWith("Bỏ qua: tin đã thu hồi", r.LastError));
        Assert.StartsWith("Bỏ qua: người nhận", (await RowsAsync(id)).Single(r => r.RecipientUserId == b).LastError);

        // Chặn nhau sau khi gửi → không báo
        var id2 = await SendAsync(a, g, "Sau khi chặn");
        await using (var db = CreateDb())
        {
            await db.Set<Friendship>().Where(f => (f.RequesterId == a && f.AddresseeId == c) || (f.RequesterId == c && f.AddresseeId == a))
                .ExecuteUpdateAsync(s => s.SetProperty(f => f.Status, FriendshipStatus.Blocked));
        }
        _push.Sent.Clear();
        await RunAsync();
        Assert.Empty(_push.Sent);
        Assert.All(await RowsAsync(id2), r => Assert.NotNull(r.SentAt));
    }

    [Fact]
    public async Task P09_Stale_message_is_skipped_and_cleanup_removes_old_rows()
    {
        var (a, _, _, g) = await SeedAsync();
        var id = await SendAsync(a, g);
        _clock.Now += ChatPushDispatcher.MaxAge + TimeSpan.FromMinutes(1); // máy chủ dừng lâu
        await RunAsync();
        Assert.Empty(_push.Sent);
        Assert.All(await RowsAsync(id), r => Assert.Equal("Bỏ qua: tin quá cũ", r.LastError));

        _clock.Now += TimeSpan.FromDays(8);
        await using var db = CreateDb();
        Assert.Equal(2, await new ChatPushDispatcher(db, _push, _clock).CleanupAsync(TimeSpan.FromDays(7), default));
        Assert.Empty(await RowsAsync(id));
    }
}
