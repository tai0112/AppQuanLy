using System.Globalization;
using LHT.Application.Common;
using LHT.Application.Features.Social;
using LHT.Domain.Entities;
using LHT.Domain.Enums;
using LHT.Infrastructure.Persistence;
using Microsoft.EntityFrameworkCore;
using Microsoft.Extensions.Logging.Abstractions;
using Xunit;

namespace LHT.Tests;

/// <summary>
/// Đợt 1 • Phân trang lịch sử chat, tìm kiếm, kho ảnh và bảng tin khi nhiều bản ghi trùng thời điểm (SQL Server thật):
/// con trỏ mới (thời điểm + Id) trả đủ mọi Id không trùng; <c>before</c> cũ và NextCursor ISO giữ nguyên cho app đã phát hành.
/// </summary>
public sealed class SocialCursorPagingTests : IAsyncLifetime
{
    private readonly string _dbName = $"LHT_SocialPage_{Guid.NewGuid():N}";
    private readonly V5ChatRecorder _rt = new();
    private static readonly DateTimeOffset Tie = new(2026, 12, 1, 9, 0, 0, TimeSpan.Zero);

    private AppDbContext Db() => new(new DbContextOptionsBuilder<AppDbContext>()
        .UseSqlServer(TestDb.ConnStr(_dbName)).AddInterceptors(new AuditInterceptor(TimeProvider.System)).Options);

    private ChatService Chat(AppDbContext db) => new(db, new SocialLookup(db, _rt), _rt);

    private PostService Posts(AppDbContext db)
    {
        var lookup = new SocialLookup(db, _rt);
        return new PostService(db, lookup, new NotificationService(db, _rt, new V5ChatNoPush(), lookup), _rt,
            new PostStreakService(db, _rt, NullLogger<PostStreakService>.Instance));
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

    private async Task<(Guid A, Guid B, Guid Conv)> SetupAsync()
    {
        await using var db = Db();
        Guid U(string n)
        {
            var id = Guid.CreateVersion7();
            db.Users.Add(new User { Id = id, Email = $"{n}{id:N}@t.local", Username = $"{n}{id:N}"[..20], PasswordHash = "x", DisplayName = n });
            return id;
        }
        var a = U("a");
        var b = U("b");
        db.Set<Friendship>().Add(new Friendship { Id = Guid.CreateVersion7(), RequesterId = a, AddresseeId = b, Status = FriendshipStatus.Accepted });
        await db.SaveChangesAsync();
        var conv = (await Chat(db).GetOrCreateDirectAsync(a, b, default)).Id;
        return (a, b, conv);
    }

    /// <summary>7 tin cùng thời điểm (Id ngẫu nhiên — thứ tự uniqueidentifier SQL Server khác thứ tự chuỗi) + 2 tin cũ hơn.</summary>
    private async Task<HashSet<Guid>> SeedMessagesAsync(Guid conv, Guid sender, MessageType type, string content)
    {
        await using var db = Db();
        var ids = new HashSet<Guid>();
        for (var i = 0; i < 9; i++)
        {
            var at = i < 7 ? Tie : Tie.AddMinutes(-i);
            var m = new Message
            {
                Id = Guid.NewGuid(), ConversationId = conv, SenderId = sender, Type = type, Content = type == MessageType.Text ? $"{content} {i}" : Guid.NewGuid().ToString(),
                ClientSentAt = at, ServerReceivedAt = at,
            };
            db.Add(m);
            ids.Add(m.Id);
        }
        await db.SaveChangesAsync();
        return ids;
    }

    private static async Task<List<Guid>> DrainAsync<T>(Func<string?, Task<CursorPage<T>>> page, Func<T, Guid> id)
    {
        var all = new List<Guid>();
        string? key = null;
        for (var guard = 0; guard < 20; guard++)
        {
            var p = await page(key);
            all.AddRange(p.Items.Select(id));
            if (p.NextCursor is not null)
            {
                // Định dạng cũ giữ nguyên: ISO-8601 parse được cho tham số before
                Assert.True(DateTimeOffset.TryParse(p.NextCursor, CultureInfo.InvariantCulture, DateTimeStyles.RoundtripKind, out _));
                Assert.NotNull(p.NextKey);
            }
            if (p.NextKey is null) break;
            key = p.NextKey;
        }
        return all;
    }

    [Fact]
    public async Task Chat_history_with_7_tied_messages_paged_by_3_returns_all_unique_ids()
    {
        var (a, b, conv) = await SetupAsync();
        var seeded = await SeedMessagesAsync(conv, b, MessageType.Text, "xin chào");
        await using var db = Db();
        var got = await DrainAsync(k => Chat(db).MessagesAsync(a, conv, null, k, 3, default), m => m.Id);
        Assert.Equal(9, got.Count);
        Assert.Equal(seeded, got.ToHashSet());
        // Tin cũ hơn đứng sau các tin trùng thời điểm (thứ tự giảm dần theo thời điểm)
        Assert.Equal(7, got.Take(7).Count(id => seeded.Contains(id)));
    }

    [Fact]
    public async Task Chat_search_and_media_with_tied_timestamps_return_all_unique_ids()
    {
        var (a, b, conv) = await SetupAsync();
        var text = await SeedMessagesAsync(conv, b, MessageType.Text, "quan trọng");
        var images = await SeedMessagesAsync(conv, b, MessageType.Image, "");
        await using var db = Db();
        var found = await DrainAsync(k => Chat(db).SearchMessagesAsync(a, conv, "quan trọng", null, k, 3, default), m => m.Id);
        Assert.Equal(text, found.ToHashSet());
        Assert.Equal(9, found.Count);
        var media = await DrainAsync(k => Chat(db).MediaAsync(a, conv, null, k, 3, default), m => m.Id);
        Assert.Equal(images, media.ToHashSet());
        Assert.Equal(9, media.Count);
    }

    [Fact]
    public async Task Legacy_before_parameter_and_invalid_cursor_keep_old_behaviour()
    {
        var (a, b, conv) = await SetupAsync();
        await SeedMessagesAsync(conv, b, MessageType.Text, "cũ");
        await using var db = Db();
        var first = await Chat(db).MessagesAsync(a, conv, null, 3, default); // chữ ký cũ vẫn dùng được
        Assert.Equal(3, first.Items.Count);
        var before = DateTimeOffset.Parse(first.NextCursor!, CultureInfo.InvariantCulture, DateTimeStyles.RoundtripKind);
        // App cũ gửi before: ngữ nghĩa cũ (< thời điểm) giữ nguyên → nhận 2 tin cũ hơn.
        var old = await Chat(db).MessagesAsync(a, conv, before, 3, default);
        Assert.Equal(2, old.Items.Count);
        Assert.All(old.Items, m => Assert.True(m.ServerReceivedAt < Tie));
        // Con trỏ sai định dạng → dùng before
        var bad = await Chat(db).MessagesAsync(a, conv, before, "not-a-cursor", 3, default);
        Assert.Equal(old.Items.Select(m => m.Id), bad.Items.Select(m => m.Id));
    }

    [Fact]
    public async Task Feed_and_profile_with_7_tied_posts_paged_by_3_return_all_unique_ids()
    {
        var (a, b, _) = await SetupAsync();
        var seeded = new HashSet<Guid>();
        await using (var db = Db())
        {
            for (var i = 0; i < 7; i++)
            {
                var p = new Post { Id = Guid.NewGuid(), AuthorId = b, Content = $"bài {i}", Visibility = PostVisibility.Friends, CreatedAt = Tie };
                db.Add(p);
                seeded.Add(p.Id);
            }
            await db.SaveChangesAsync();
        }
        await using var db2 = Db();
        var feed = await DrainAsync(k => Posts(db2).FeedAsync(a, null, k, 3, default), p => p.Id);
        Assert.Equal(7, feed.Count);
        Assert.Equal(seeded, feed.ToHashSet());
        var profile = await DrainAsync(k => Posts(db2).ByUserAsync(a, b, null, k, 3, default), p => p.Id);
        Assert.Equal(seeded, profile.ToHashSet());
        Assert.Equal(7, profile.Count);
    }

    [Fact]
    public void Cursor_round_trips_and_rejects_garbage()
    {
        var id = Guid.NewGuid();
        var at = new DateTimeOffset(2026, 1, 2, 3, 4, 5, TimeSpan.FromHours(7)).AddTicks(7);
        Assert.True(TimeIdCursor.TryParse(TimeIdCursor.Encode(at, id), out var at2, out var id2));
        Assert.Equal(at, at2);
        Assert.Equal(id, id2);
        Assert.False(TimeIdCursor.TryParse("2026-01-01T00:00:00Z", out _, out _));
        Assert.False(TimeIdCursor.TryParse($"{long.MaxValue}_{id:N}", out _, out _));
        Assert.False(TimeIdCursor.TryParse("-1_" + id.ToString("N"), out _, out _));
    }
}
