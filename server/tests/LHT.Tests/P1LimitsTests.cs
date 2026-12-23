using System.Text.Json;
using LHT.Api.Common.Limits;
using LHT.Application.Abstractions;
using LHT.Application.Common;
using LHT.Application.Features;
using LHT.Application.Features.Auth;
using LHT.Application.Features.Social;
using LHT.Application.Features.Sync;
using LHT.Domain.Entities;
using LHT.Domain.Enums;
using LHT.Infrastructure.Persistence;
using Microsoft.EntityFrameworkCore;
using Xunit;

namespace LHT.Tests;

/// <summary>
/// P1 (kế hoạch §4–§5): đăng nhập (giãn sau 5 lần sai, không lộ tài khoản), hồ sơ / bạn bè / nhóm (ký tự hiển thị gồm tiếng Việt + emoji,
/// đúng trần và vượt một, hạn mức ngày VN + qua ngày), giao dịch qua đồng bộ (ghi chú, số tiền), trần lô đồng bộ, pull chia trang tiếp tục
/// đúng chỗ, cầu dao dịch vụ ngoài. SQL Server test DB + đồng hồ giả.
/// </summary>
public sealed class P1LimitsTests : IAsyncLifetime
{
    private readonly string _dbName = $"LHT_P1_{Guid.NewGuid():N}";
    // 2026-12-23 16:30 UTC = 23:30 giờ VN (gần qua ngày)
    private readonly FakeClock _clock = new(new DateTimeOffset(2026, 12, 23, 16, 30, 0, TimeSpan.Zero));
    private readonly NoopRealtime _rt = new();

    private AppDbContext Db() => new(new DbContextOptionsBuilder<AppDbContext>()
        .UseSqlServer(TestDb.ConnStr(_dbName)).AddInterceptors(new AuditInterceptor(_clock)).Options);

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
        var id = Guid.CreateVersion7();
        await using var db = Db();
        db.Users.Add(new User { Id = id, Email = $"{tag}{id:N}@p1.local", Username = $"p{id:N}"[..20], PasswordHash = "x", DisplayName = tag });
        await db.SaveChangesAsync();
        return id;
    }

    private static string Repeat(string unit, int n) => string.Concat(Enumerable.Repeat(unit, n));

    private sealed class FakeTokens : ITokenService
    {
        public (string Token, DateTimeOffset ExpiresAt) CreateAccessToken(User user) => ("t", DateTimeOffset.UtcNow.AddMinutes(5));
    }

    // ───────────────────────────── Đăng nhập

    [Fact]
    public async Task A01_Login_UnknownUser_And_WrongPassword_SameCodeAndMessage()
    {
        await using var db = Db();
        var real = new User { Id = Guid.CreateVersion7(), Email = "real@p1.local", Username = "real_user", DisplayName = "Real" };
        real.PasswordHash = new Microsoft.AspNetCore.Identity.PasswordHasher<User>().HashPassword(real, "Dung-MatKhau-1");
        db.Users.Add(real);
        await db.SaveChangesAsync();
        var auth = new AuthService(db, new FakeTokens(), _clock, _rt);
        var unknown = await Assert.ThrowsAsync<AppException>(() => auth.LoginAsync(new LoginRequest("khong_ton_tai", "x"), default));
        var wrong = await Assert.ThrowsAsync<AppException>(() => auth.LoginAsync(new LoginRequest("real_user", "sai"), default));
        Assert.Equal(unknown.StatusCode, wrong.StatusCode);
        Assert.Equal(unknown.Code, wrong.Code);
        Assert.Equal(unknown.Message, wrong.Message);
        Assert.Equal(401, wrong.StatusCode);
    }

    [Fact]
    public void A02_LoginThrottle_FiveFailures_ThenBackoff_OtherIpFree_SuccessClears_NoPermanentLock()
    {
        var clock = new FakeClock(_clock.Now);
        var throttle = new LoginThrottle(new StaticMonitor<AuthLimitOptions>(new AuthLimitOptions()), new SlidingWindowLimiter(clock));
        for (var i = 0; i < 5; i++)
        {
            Assert.Null(throttle.Check("Alice", "10.0.0.1"));
            throttle.Failed("alice", "10.0.0.1");
        }
        var blocked = throttle.Check("ALICE ", "10.0.0.1");
        Assert.NotNull(blocked);
        Assert.Equal(429, blocked!.StatusCode);
        Assert.Equal(ErrorCodes.RateLimited, blocked.Code);
        Assert.InRange(blocked.RetryAfterSeconds!.Value, 1, 60);
        Assert.Null(throttle.Check("alice", "10.0.0.2")); // IP khác không bị chặn bởi khoá tài khoản + IP
        Assert.Null(throttle.Check("bob", "10.0.0.1"));
        clock.Now = clock.Now.AddSeconds(61); // hết cửa sổ → thử lại được (không khoá vĩnh viễn)
        Assert.Null(throttle.Check("alice", "10.0.0.1"));

        for (var i = 0; i < 4; i++) throttle.Failed("carol", "10.0.0.3");
        throttle.Succeeded("carol", "10.0.0.3");
        throttle.Failed("carol", "10.0.0.3");
        Assert.Null(throttle.Check("carol", "10.0.0.3")); // đăng nhập đúng xoá đếm của cặp
    }

    // ───────────────────────────── Hồ sơ / bạn bè / nhóm

    [Fact]
    public async Task S01_DisplayName50_Bio500_VietnameseAndEmoji_AtLimitOk_OneOverRejected()
    {
        var me = await UserAsync("s01");
        await using var db = Db();
        var auth = new AuthService(db, new FakeTokens(), _clock, _rt);
        await auth.UpdateProfileAsync(me, new UpdateProfileRequest(Repeat("👍", 50), Repeat("Việt", 125), null, null), default);
        await auth.UpdateProfileAsync(me, new UpdateProfileRequest(Repeat("ệ", 50), Repeat("ữ", 500), null, null), default);
        var name = await Assert.ThrowsAsync<LimitException>(() => auth.UpdateProfileAsync(me, new UpdateProfileRequest(Repeat("👍", 51), null, null, null), default));
        Assert.Equal(422, name.StatusCode);
        Assert.Equal("displayName", name.Field);
        db.ChangeTracker.Clear();
        var bio = await Assert.ThrowsAsync<LimitException>(() => auth.UpdateProfileAsync(me, new UpdateProfileRequest("Tên", Repeat("ữ", 501), null, null), default));
        Assert.Equal(422, bio.StatusCode);
        await Assert.ThrowsAsync<LimitException>(() => auth.RegisterAsync(new RegisterRequest("n@p1.local", "new_user", "Dung-MatKhau-1", Repeat("a", 51), true), default));
    }

    [Fact]
    public async Task S02_GroupName100_MembersPerRequest_GroupsPerDay10_ResetsAfterVnMidnight()
    {
        var me = await UserAsync("s02");
        var friend = await UserAsync("s02f");
        await using (var db = Db())
        {
            db.Set<Friendship>().Add(new Friendship { Id = Guid.CreateVersion7(), RequesterId = me, AddresseeId = friend, Status = FriendshipStatus.Accepted, AcceptedAt = _clock.Now });
            await db.SaveChangesAsync();
        }
        ChatService Chat(AppDbContext db) => new(db, new SocialLookup(db, _rt), _rt, clock: _clock);

        await using (var db = Db())
        {
            var tooLong = await Assert.ThrowsAsync<LimitException>(() => Chat(db).CreateGroupAsync(me, new CreateGroupRequest(Repeat("Đ", 101), [friend]), default));
            Assert.Equal(422, tooLong.StatusCode);
            var tooMany = await Assert.ThrowsAsync<LimitException>(() =>
                Chat(db).CreateGroupAsync(me, new CreateGroupRequest("G", [.. Enumerable.Range(0, 51).Select(_ => Guid.NewGuid())]), default));
            Assert.Equal(422, tooMany.StatusCode);
        }
        for (var i = 0; i < 10; i++)
        {
            await using var db = Db();
            await Chat(db).CreateGroupAsync(me, new CreateGroupRequest(i == 0 ? Repeat("Đ", 100) : $"Nhóm {i} 🎉", [friend]), default);
        }
        await using (var db = Db())
        {
            var daily = await Assert.ThrowsAsync<LimitException>(() => Chat(db).CreateGroupAsync(me, new CreateGroupRequest("Thứ 11", [friend]), default));
            Assert.Equal(429, daily.StatusCode);
            Assert.Equal(ErrorCodes.DailyLimitExceeded, daily.Code);
            Assert.InRange(daily.RetryAfterSeconds!.Value, 1, 30 * 60); // tới 00:00 giờ VN
        }
        _clock.Now = _clock.Now.AddMinutes(31); // 00:01 giờ VN hôm sau
        await using (var db = Db()) await Chat(db).CreateGroupAsync(me, new CreateGroupRequest("Ngày mới", [friend]), default);
    }

    [Fact]
    public async Task S03_FriendInvites30PerDay_31stRejected429()
    {
        var me = await UserAsync("s03");
        var targets = new List<Guid>();
        for (var i = 0; i < 31; i++) targets.Add(await UserAsync($"s03t{i}"));
        FriendService Friends(AppDbContext db)
        {
            var lookup = new SocialLookup(db, _rt);
            return new FriendService(db, lookup, new NotificationService(db, _rt, new V5SocialNoopPush(), lookup), _rt, _clock);
        }
        for (var i = 0; i < 30; i++)
        {
            await using var db = Db();
            await Friends(db).SendRequestAsync(me, targets[i], default);
        }
        await using (var db = Db())
        {
            var ex = await Assert.ThrowsAsync<LimitException>(() => Friends(db).SendRequestAsync(me, targets[30], default));
            Assert.Equal(429, ex.StatusCode);
            Assert.Equal(ErrorCodes.DailyLimitExceeded, ex.Code);
            // Gửi lại lời mời đã có (cùng cặp) không tính thêm, không lỗi
            await Friends(db).SendRequestAsync(me, targets[0], default);
        }
    }

    // ───────────────────────────── Giao dịch qua đồng bộ / trần lô / pull chia trang

    private static JsonElement J(object o) => JsonSerializer.SerializeToElement(o, SyncService.Json);

    private SyncService Sync(AppDbContext db) => new(db, _clock, _rt, new NoopFileStorage());

    [Fact]
    public async Task F01_SyncTransaction_Note2000_Amount_SignAndBounds()
    {
        var me = await UserAsync("f01");
        var acc = Guid.CreateVersion7();
        await using (var db = Db())
        {
            db.Set<Account>().Add(new Account { Id = acc, UserId = me, Name = "Ví", Type = AccountType.Cash, CurrencyCode = "VND" });
            await db.SaveChangesAsync();
        }
        async Task<SyncPushResponse> Push(object body)
        {
            await using var db = Db();
            return await Sync(db).PushAsync(me, new SyncPushRequest([new SyncChange("transactions", J(body))]), default);
        }
        object Tx(Guid id, decimal amount, string? note) => new { id, type = 1, amount, currencyCode = "VND", accountId = acc, occurredAt = _clock.Now, note };

        var ok = await Push(Tx(Guid.CreateVersion7(), 50_000m, Repeat("😀", 2000)));
        Assert.Single(ok.Accepted);
        Assert.Equal("too_long", (await Push(Tx(Guid.CreateVersion7(), 50_000m, Repeat("ê", 2001)))).Rejected.Single().Reason);
        Assert.Equal("invalid_amount", (await Push(Tx(Guid.CreateVersion7(), 0m, null))).Rejected.Single().Reason);
        Assert.Equal("invalid_amount", (await Push(Tx(Guid.CreateVersion7(), -5m, null))).Rejected.Single().Reason);
        Assert.Equal("invalid_amount", (await Push(Tx(Guid.CreateVersion7(), 1_000_000_000_000_000m, null))).Rejected.Single().Reason);

        var precise = Guid.CreateVersion7();
        Assert.Single((await Push(Tx(precise, 12.345678m, "làm tròn"))).Accepted);
        await using (var db = Db())
            Assert.Equal(12.3457m, (await db.Set<Transaction>().SingleAsync(t => t.Id == precise)).Amount);
    }

    [Fact]
    public async Task F02_SyncPush_501Changes_Rejected422_500Accepted()
    {
        var me = await UserAsync("f02");
        List<SyncChange> Cats(int n) => [.. Enumerable.Range(0, n).Select(i => new SyncChange("categories", J(new { id = Guid.CreateVersion7(), name = $"C{i}", type = 2 })))];
        await using (var db = Db())
        {
            var ex = await Assert.ThrowsAsync<LimitException>(() => Sync(db).PushAsync(me, new SyncPushRequest(Cats(501)), default));
            Assert.Equal(422, ex.StatusCode);
            Assert.Equal(ErrorCodes.TooManyItems, ex.Code);
        }
        await using (var db = Db())
            Assert.Equal(500, (await Sync(db).PushAsync(me, new SyncPushRequest(Cats(500)), default)).Accepted.Count);
    }

    [Fact]
    public async Task F03_PagedPull_ResumesFromSavedCursor_EveryRowExactlyOnce()
    {
        var me = await UserAsync("f03");
        var all = new HashSet<Guid>();
        await using (var db = Db())
        {
            for (var i = 0; i < 250; i++)
            {
                var c = new Category { Id = Guid.CreateVersion7(), UserId = me, Name = $"Danh mục {i}", Type = CategoryType.Expense };
                all.Add(c.Id);
                db.Add(c);
            }
            await db.SaveChangesAsync();
        }
        var seen = new List<Guid>();
        string? cursor = null;
        var pages = 0;
        bool more;
        do
        {
            // Mỗi trang dùng context mới = "mở lại app" giữa chừng, chỉ còn cursor đã lưu
            await using var db = Db();
            var r = await Sync(db).PullAsync(me, null, default, cursor, limit: 100);
            if (r.Changes.TryGetValue("categories", out var list)) seen.AddRange(list.Select(x => x.GetProperty("id").GetGuid()));
            cursor = r.Cursor;
            more = r.HasMore;
            pages++;
        } while (more && pages < 20);
        Assert.Equal(3, pages);
        Assert.Equal(seen.Count, seen.Distinct().Count());
        Assert.True(all.IsSubsetOf(seen));

        // Không chia trang (app cũ): một lượt, HasMore=false
        await using (var db = Db())
        {
            var legacy = await Sync(db).PullAsync(me, null, default);
            Assert.False(legacy.HasMore);
            Assert.True(all.IsSubsetOf(legacy.Changes["categories"].Select(x => x.GetProperty("id").GetGuid())));
        }
    }

    // ───────────────────────────── Dịch vụ ngoài

    [Fact]
    public void X01_CircuitBreaker_OpensAfter5_HalfOpenSingleTrial_BackoffDoubles_SuccessCloses()
    {
        var clock = new FakeClock(_clock.Now);
        var cb = new CircuitBreaker("test", clock);
        for (var i = 0; i < 5; i++)
        {
            Assert.True(cb.TryAcquire(out _));
            cb.Failure();
        }
        Assert.Equal(CircuitBreaker.State.Open, cb.Current);
        Assert.False(cb.TryAcquire(out var wait));
        Assert.InRange(wait.TotalSeconds, 1, 60);
        clock.Now = clock.Now.AddSeconds(61);
        Assert.True(cb.TryAcquire(out _)); // một lượt thử
        Assert.False(cb.TryAcquire(out _)); // lượt thứ hai chờ
        cb.Failure();
        Assert.False(cb.TryAcquire(out wait));
        Assert.InRange(wait.TotalSeconds, 61, 120); // mở lại lâu gấp đôi
        clock.Now = clock.Now.AddSeconds(121);
        Assert.True(cb.TryAcquire(out _));
        cb.Success();
        Assert.Equal(CircuitBreaker.State.Closed, cb.Current);
    }
}
