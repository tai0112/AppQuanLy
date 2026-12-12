using LHT.Application.Common;
using LHT.Application.Features;
using LHT.Application.Features.Permissions;
using LHT.Application.Features.Social;
using LHT.Domain.Entities;
using LHT.Domain.Enums;
using LHT.Infrastructure.Persistence;
using Microsoft.EntityFrameworkCore;
using Microsoft.Extensions.Logging.Abstractions;
using Xunit;

namespace LHT.Tests;

/// <summary>Chuỗi đăng bài — quy tắc thuần (không DB).</summary>
public sealed class PostStreakRulesTests
{
    private static DateOnly D(int day, int month = 12) => new(2026, month, day);

    [Fact]
    public void ST01_example_post_1_2_miss_3_post_4_then_recover_gives_3_days()
    {
        var before = StreakRules.Compute([D(1), D(2), D(4)], [], D(4));
        Assert.Equal(1, before.CurrentDays);
        Assert.Equal(D(3), before.RecoverableMissedDay);
        var after = StreakRules.Compute([D(1), D(2), D(4)], [D(3)], D(4));
        Assert.Equal(3, after.CurrentDays); // ngày khôi phục chỉ nối, không cộng
        Assert.Equal(3, after.LongestDays);
        Assert.Null(after.RecoverableMissedDay);
    }

    [Fact]
    public void ST02_many_posts_same_day_count_once_and_yesterday_keeps_streak()
    {
        var c = StreakRules.Compute([D(1), D(1), D(2), D(2), D(2)], [], D(3));
        Assert.Equal(2, c.CurrentDays); // bài cuối là hôm qua → hôm nay vẫn còn thời gian
        Assert.False(c.PostedToday);
        Assert.Equal(2, c.PostDays);
        Assert.Equal(0, StreakRules.Compute([D(1), D(2)], [], D(4)).CurrentDays); // bỏ lỡ hôm qua → chuỗi hiện tại 0
        Assert.Equal(2, StreakRules.Compute([D(1), D(2)], [], D(4)).LongestDays);
    }

    [Fact]
    public void ST03_not_recoverable_without_post_today_or_after_two_missed_days()
    {
        Assert.Null(StreakRules.Compute([D(1), D(2)], [], D(4)).RecoverableMissedDay); // chưa đăng hôm nay
        Assert.Null(StreakRules.Compute([D(1), D(2), D(5)], [], D(5)).RecoverableMissedDay); // bỏ lỡ 3 và 4
        Assert.Null(StreakRules.Compute([D(5)], [], D(5)).RecoverableMissedDay); // không có chuỗi trước đó để nối
    }

    [Fact]
    public void ST04_vietnam_midnight_boundary()
    {
        // 16:59:59Z = 23:59:59 ngày 1 (giờ VN); 17:00:00Z = 00:00 ngày 2
        Assert.Equal(D(1), StreakRules.VnDay(new DateTimeOffset(2026, 12, 1, 16, 59, 59, TimeSpan.Zero)));
        Assert.Equal(D(2), StreakRules.VnDay(new DateTimeOffset(2026, 12, 1, 17, 0, 0, TimeSpan.Zero)));
        // Giao năm: 31/12 17:00Z → 1/1 năm sau
        Assert.Equal(new DateOnly(2027, 1, 1), StreakRules.VnDay(new DateTimeOffset(2026, 12, 31, 17, 0, 0, TimeSpan.Zero)));
        Assert.Equal(202701, StreakRules.MonthKey(new DateOnly(2027, 1, 1)));
        Assert.Equal(new DateTimeOffset(2026, 12, 4, 17, 0, 0, TimeSpan.Zero), StreakRules.EndOfVnDay(D(4)));
    }

    [Fact]
    public void ST05_longest_keeps_old_broken_streak_and_bridge_survives_deleted_post()
    {
        var c = StreakRules.Compute([D(1), D(2), D(3), D(4), D(10), D(11)], [], D(11));
        Assert.Equal(2, c.CurrentDays);
        Assert.Equal(4, c.LongestDays);
        // Đã khôi phục 3 rồi xoá bài ngày 4 (ngày sau khôi phục) → còn 1,2 nối qua 3 (cầu), hôm nay 4 chưa đăng
        var d = StreakRules.Compute([D(1), D(2)], [D(3)], D(4));
        Assert.Equal(2, d.CurrentDays);
    }
}

/// <summary>Chuỗi đăng bài với SQL Server thật: đăng / retry / xoá / gỡ, khôi phục + lượt, đồng thời, tính lại toàn bộ, quản trị.</summary>
public sealed class PostStreakTests : IAsyncLifetime
{
    private readonly string _dbName = $"LHT_Streak_{Guid.NewGuid():N}";
    private readonly V5SocialRecordingRealtime _rt = new();

    private AppDbContext CreateDb() => new(new DbContextOptionsBuilder<AppDbContext>()
        .UseSqlServer(TestDb.ConnStr(_dbName)).AddInterceptors(new AuditInterceptor(TimeProvider.System)).Options);

    private sealed record Svc(AppDbContext Db, PostService Posts, PostStreakService Streaks, ModerationService Moderation) : IAsyncDisposable
    {
        public ValueTask DisposeAsync() => Db.DisposeAsync();
    }

    private Svc Make(DateTimeOffset? now = null)
    {
        var db = CreateDb();
        var lookup = new SocialLookup(db, _rt);
        var notif = new NotificationService(db, _rt, new V5SocialNoopPush(), lookup);
        var streaks = new PostStreakService(db, _rt, NullLogger<PostStreakService>.Instance);
        if (now is not null) streaks.Now = () => now.Value;
        return new Svc(db, new PostService(db, lookup, notif, _rt, streaks), streaks, new ModerationService(db, lookup, TimeProvider.System, _rt, streaks));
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

    private async Task<Guid> UserAsync(string tag = "u")
    {
        await using var db = CreateDb();
        var id = Guid.CreateVersion7();
        var name = $"{tag}{id.ToString("N")[^10..]}";
        db.Users.Add(new User { Id = id, Email = $"{name}@test.local", Username = name.ToLowerInvariant(), PasswordHash = "x", DisplayName = name });
        await db.SaveChangesAsync();
        return id;
    }

    /// <summary>12:00 giờ VN của ngày [day] tháng 12/2026 (hoặc tháng khác).</summary>
    private static DateTimeOffset Vn(int day, int month = 12, int hour = 12) => new DateTimeOffset(2026, month, day, hour, 0, 0, TimeSpan.FromHours(7)).ToUniversalTime();

    /// <summary>Bài lịch sử với mốc giờ máy chủ cho trước (dữ liệu cũ / dựng kịch bản theo ngày).</summary>
    private async Task<Guid> PostAtAsync(Guid author, DateTimeOffset at, PostVisibility vis = PostVisibility.Friends)
    {
        await using var db = CreateDb();
        var id = Guid.CreateVersion7();
        db.Set<Post>().Add(new Post { Id = id, AuthorId = author, Content = "x", Visibility = vis, CreatedAt = at });
        await db.SaveChangesAsync();
        return id;
    }

    private async Task<PostStreakDto> StateAsync(Guid u, DateTimeOffset now)
    {
        await using var s = Make(now);
        return await s.Streaks.GetAsync(u, default);
    }

    private async Task<PostStreakDto> RecoverAsync(Guid u, DateTimeOffset now, DateOnly missed, Guid? req = null)
    {
        await using var s = Make(now);
        return await s.Streaks.RecoverAsync(u, new RecoverStreakRequest(req ?? Guid.NewGuid(), missed), default);
    }

    [Fact]
    public async Task SS01_create_counts_once_retry_does_not_add_private_counts_owner_gets_realtime()
    {
        var u = await UserAsync();
        var id = Guid.CreateVersion7();
        await using (var s = Make())
            await s.Posts.CreateAsync(u, new CreatePostRequest(id, "riêng tư", PostVisibility.Private, null, null, null, null, null, null, null), default);
        await using (var s = Make()) // retry cùng Id (offline / timeout)
            await s.Posts.CreateAsync(u, new CreatePostRequest(id, "riêng tư", PostVisibility.Private, null, null, null, null, null, null, null), default);
        await using (var s = Make())
            await s.Posts.CreateAsync(u, new CreatePostRequest(Guid.CreateVersion7(), "bài 2 cùng ngày", PostVisibility.Friends, null, null, null, null, null, null, null), default);
        var st = await StateAsync(u, DateTimeOffset.UtcNow);
        Assert.Equal(1, st.CurrentDays);
        Assert.Equal(1, st.PostDays);
        Assert.True(st.PostedToday);
        Assert.Contains(_rt.Sent, e => e.User == u && e.Method == "PostStreak");
        Assert.All(_rt.Sent.Where(e => e.Method == "PostStreak"), e => Assert.Equal(u, e.User)); // chỉ chủ tài khoản
        await using var db = CreateDb();
        Assert.Equal(1, await db.Set<PostStreak>().Where(x => x.UserId == u).Select(x => x.CurrentDays).SingleAsync());
    }

    [Fact]
    public async Task SS02_recover_example_and_idempotent_retry_and_second_device()
    {
        var u = await UserAsync();
        foreach (var d in new[] { 1, 2, 4 }) await PostAtAsync(u, Vn(d));
        var st = await StateAsync(u, Vn(4, hour: 20));
        Assert.Equal(1, st.CurrentDays);
        Assert.Equal(new DateOnly(2026, 12, 3), st.RecoverableMissedDay);
        Assert.Equal(StreakRules.EndOfVnDay(new DateOnly(2026, 12, 4)), st.RecoverDeadline);

        var req = Guid.NewGuid();
        var r1 = await RecoverAsync(u, Vn(4, hour: 21), new DateOnly(2026, 12, 3), req);
        Assert.Equal(3, r1.CurrentDays);
        Assert.Equal(4, r1.RecoveriesLeft);
        var r2 = await RecoverAsync(u, Vn(4, hour: 21), new DateOnly(2026, 12, 3), req); // gửi lại cùng mã
        var r3 = await RecoverAsync(u, Vn(4, hour: 22), new DateOnly(2026, 12, 3)); // máy khác, mã khác, cùng ngày
        Assert.Equal(4, r2.RecoveriesLeft);
        Assert.Equal(4, r3.RecoveriesLeft);
        await using var db = CreateDb();
        Assert.Equal(1, await db.Set<PostStreakRecovery>().CountAsync(r => r.UserId == u));
    }

    [Fact]
    public async Task SS03_window_closes_at_vietnam_midnight_and_needs_post_today()
    {
        var u = await UserAsync();
        await PostAtAsync(u, Vn(1));
        await PostAtAsync(u, Vn(2));
        // Ngày 4 chưa đăng → chưa được khôi phục
        var e1 = await Assert.ThrowsAsync<AppException>(() => RecoverAsync(u, Vn(4, hour: 9), new DateOnly(2026, 12, 3)));
        Assert.Equal("STREAK_NOT_RECOVERABLE", e1.Code);
        // Đăng 23:59 ngày 4 (16:59Z) rồi bấm 23:59:30 → được
        await PostAtAsync(u, new DateTimeOffset(2026, 12, 4, 16, 59, 0, TimeSpan.Zero));
        var ok = await RecoverAsync(u, new DateTimeOffset(2026, 12, 4, 16, 59, 30, TimeSpan.Zero), new DateOnly(2026, 12, 3));
        Assert.Equal(3, ok.CurrentDays);

        // Người khác: đăng ngày 4 nhưng bấm sau nửa đêm (đã sang ngày 5) → hết hạn
        var v = await UserAsync();
        foreach (var d in new[] { 1, 2, 4 }) await PostAtAsync(v, Vn(d));
        var e2 = await Assert.ThrowsAsync<AppException>(() => RecoverAsync(v, new DateTimeOffset(2026, 12, 4, 17, 0, 1, TimeSpan.Zero), new DateOnly(2026, 12, 3)));
        Assert.Equal("STREAK_NOT_RECOVERABLE", e2.Code);
        var st = await StateAsync(v, new DateTimeOffset(2026, 12, 4, 17, 0, 1, TimeSpan.Zero));
        Assert.Equal(1, st.CurrentDays); // chuỗi mới từ ngày thực sự đăng
        Assert.Equal(2, st.LongestDays);
        Assert.Null(st.RecoverableMissedDay);
    }

    [Fact]
    public async Task SS04_five_per_month_sixth_refused_resets_next_month()
    {
        var u = await UserAsync();
        // Đăng 1; mỗi lần: bỏ lỡ một ngày, đăng ngày kế tiếp và khôi phục → 1,(2),3,(4),5,(6),7,(8),9,(10),11,(12),13
        await PostAtAsync(u, Vn(1));
        for (var k = 0; k < 6; k++)
        {
            var day = 3 + k * 2;
            await PostAtAsync(u, Vn(day));
            if (k < 5)
            {
                var st = await RecoverAsync(u, Vn(day, hour: 20), new DateOnly(2026, 12, day - 1));
                Assert.Equal(4 - k, st.RecoveriesLeft);
                Assert.Equal(k + 2, st.CurrentDays);
            }
            else
            {
                var e = await Assert.ThrowsAsync<AppException>(() => RecoverAsync(u, Vn(day, hour: 20), new DateOnly(2026, 12, day - 1)));
                Assert.Equal("STREAK_NO_RECOVERIES", e.Code);
                var st = await StateAsync(u, Vn(day, hour: 20));
                Assert.Equal(0, st.RecoveriesLeft);
                Assert.Null(st.RecoverableMissedDay); // hết lượt → không mời khôi phục
                Assert.Equal(1, st.CurrentDays);
                Assert.Equal(6, st.LongestDays);
            }
        }
        // Sang tháng 1/2027: lượt mới
        var w = await UserAsync();
        await PostAtAsync(w, new DateTimeOffset(2026, 12, 30, 12, 0, 0, TimeSpan.FromHours(7)));
        await PostAtAsync(w, new DateTimeOffset(2027, 1, 1, 12, 0, 0, TimeSpan.FromHours(7)));
        var jan = await RecoverAsync(w, new DateTimeOffset(2027, 1, 1, 20, 0, 0, TimeSpan.FromHours(7)), new DateOnly(2026, 12, 31));
        Assert.Equal(2, jan.CurrentDays);
        Assert.Equal(4, jan.RecoveriesLeft);
        await using var db = CreateDb();
        Assert.Equal(202701, await db.Set<PostStreakRecovery>().Where(r => r.UserId == w).Select(r => r.MonthKey).SingleAsync()); // trừ lượt theo tháng lúc xác nhận
    }

    [Fact]
    public async Task SS05_concurrent_two_devices_last_slot_never_negative()
    {
        for (var round = 0; round < 4; round++)
        {
            var u = await UserAsync();
            // Đã dùng 4 lượt trong tháng (dựng sẵn bằng dữ liệu)
            await using (var db = CreateDb())
            {
                for (var i = 0; i < 4; i++)
                    db.Set<PostStreakRecovery>().Add(new PostStreakRecovery
                    {
                        Id = Guid.CreateVersion7(), UserId = u, MissedDay = new DateOnly(2026, 11, 1 + i), ClaimDay = new DateOnly(2026, 12, 1), MonthKey = 202612, RequestId = Guid.NewGuid(),
                    });
                await db.SaveChangesAsync();
            }
            foreach (var d in new[] { 10, 11, 13 }) await PostAtAsync(u, Vn(d));
            var now = Vn(13, hour: 20);
            var tasks = Enumerable.Range(0, 6).Select(_ => Task.Run(async () =>
            {
                try { return (await RecoverAsync(u, now, new DateOnly(2026, 12, 12))).RecoveriesLeft; }
                catch (AppException e) { return e.Code == "STREAK_NO_RECOVERIES" ? -1 : -2; }
            })).ToList();
            var results = await Task.WhenAll(tasks);
            Assert.DoesNotContain(-2, results);
            await using var check = CreateDb();
            Assert.Equal(5, await check.Set<PostStreakRecovery>().CountAsync(r => r.UserId == u && r.MonthKey == 202612));
            Assert.Equal(3, (await StateAsync(u, now)).CurrentDays);
        }
    }

    [Fact]
    public async Task SS06_delete_and_moderation_recompute_other_post_same_day_keeps_day()
    {
        var u = await UserAsync();
        var reporter = await UserAsync("r");
        var today = DateTimeOffset.UtcNow;
        Guid a, b;
        await using (var s = Make())
        {
            a = (await s.Posts.CreateAsync(u, new CreatePostRequest(Guid.CreateVersion7(), "a", PostVisibility.Friends, null, null, null, null, null, null, null), default)).Id;
            b = (await s.Posts.CreateAsync(u, new CreatePostRequest(Guid.CreateVersion7(), "b", PostVisibility.Friends, null, null, null, null, null, null, null), default)).Id;
        }
        await PostAtAsync(u, today.AddDays(-1));
        Assert.Equal(2, (await StateAsync(u, today)).CurrentDays);
        await using (var s = Make()) await s.Posts.DeleteAsync(u, a, default);
        Assert.Equal(2, (await StateAsync(u, today)).CurrentDays); // còn bài b cùng ngày
        // Gỡ bài b qua kiểm duyệt → hôm nay không còn bài, chuỗi vẫn giữ nhờ hôm qua (hôm nay còn thời gian)
        await using (var s = Make())
        {
            var rid = await s.Moderation.ReportAsync(reporter, new CreateReportRequest(ReportTarget.Post, b, ReportReason.Spam, null), default);
            await s.Moderation.ResolveAsync(reporter, rid, true, default);
        }
        await using var db = CreateDb();
        var row = await db.Set<PostStreak>().SingleAsync(x => x.UserId == u);
        Assert.Equal(1, row.CurrentDays); // bản tóm tắt đã tính lại ngay khi gỡ
        Assert.Equal(1, row.PostDays);
    }

    [Fact]
    public async Task SS07_backfill_dry_run_batches_checkpoint_rerun_same_and_posts_between_batches()
    {
        var admin = await UserAsync("admin");
        var none = await UserAsync("none");
        var broken = await UserAsync("broken");
        var ongoing = await UserAsync("ongoing");
        var now = DateTimeOffset.UtcNow;
        foreach (var d in new[] { 40, 39, 38 }) await PostAtAsync(broken, now.AddDays(-d));
        await PostAtAsync(broken, now.AddDays(-10));
        foreach (var d in new[] { 3, 2, 1 }) await PostAtAsync(ongoing, now.AddDays(-d));

        await using (var s = Make())
        {
            // Chạy thử: không ghi
            BackfillResult r;
            Guid? run = null;
            do
            {
                r = await s.Streaks.BackfillAsync(admin, new BackfillRequest(DryRun: true, BatchSize: 2, RunId: run), default);
                run = r.RunId;
            } while (!r.Finished);
            Assert.True(r.Changed >= 2);
        }
        await using (var db = CreateDb())
            Assert.Equal(0, await db.Set<PostStreak>().CountAsync(x => x.UserId == broken || x.UserId == ongoing));

        // Chạy thật: lô 2 người; giữa hai lô có bài mới (người đã xử lý + người chưa xử lý)
        Guid runId;
        await using (var s = Make())
        {
            var first = await s.Streaks.BackfillAsync(admin, new BackfillRequest(DryRun: false, BatchSize: 2), default);
            runId = first.RunId;
            Assert.False(first.Finished);
            Assert.NotNull(first.CursorUserId);
        }
        await using (var s = Make())
        {
            await s.Posts.CreateAsync(ongoing, new CreatePostRequest(Guid.CreateVersion7(), "mới giữa hai lô", PostVisibility.Friends, null, null, null, null, null, null, null), default);
            await s.Posts.CreateAsync(none, new CreatePostRequest(Guid.CreateVersion7(), "lần đầu", PostVisibility.Private, null, null, null, null, null, null, null), default);
        }
        await using (var s = Make())
        {
            BackfillResult r;
            do r = await s.Streaks.BackfillAsync(admin, new BackfillRequest(DryRun: false, BatchSize: 2, RunId: runId), default);
            while (!r.Finished);
        }
        await using (var db = CreateDb())
        {
            var rows = await db.Set<PostStreak>().ToDictionaryAsync(x => x.UserId);
            Assert.Equal(4, rows[ongoing].CurrentDays);
            Assert.Equal(1, rows[none].CurrentDays);
            Assert.Equal(0, rows[broken].CurrentDays);
            Assert.Equal(3, rows[broken].LongestDays);
            Assert.Equal(0, rows[admin].PostDays);
        }
        // Chạy lại đợt mới → cùng kết quả, không thay đổi gì
        await using (var s = Make())
        {
            BackfillResult r;
            Guid? run = null;
            var changed = 0;
            do
            {
                r = await s.Streaks.BackfillAsync(admin, new BackfillRequest(DryRun: false, BatchSize: 3, RunId: run), default);
                run = r.RunId;
                changed += r.BatchChanged;
            } while (!r.Finished);
            Assert.Equal(0, changed);
            var done = await Assert.ThrowsAsync<AppException>(() => s.Streaks.BackfillAsync(admin, new BackfillRequest(DryRun: false, RunId: run), default));
            Assert.Equal(409, done.StatusCode);
        }
    }

    [Fact]
    public async Task SS08_admin_recompute_needs_reason_writes_audit_and_endpoints_need_permission()
    {
        var admin = await UserAsync("admin");
        var u = await UserAsync();
        await PostAtAsync(u, DateTimeOffset.UtcNow);
        await using (var s = Make())
        {
            var bad = await Assert.ThrowsAsync<AppException>(() => s.Streaks.AdminRecomputeAsync(admin, u, " ", default));
            Assert.Equal(422, bad.StatusCode);
            var detail = await s.Streaks.AdminRecomputeAsync(admin, u, "Người dùng báo sai số", default);
            Assert.Equal(1, detail.Row.CurrentDays);
            var audit = Assert.Single(detail.Audits);
            Assert.Equal(admin, audit.ActorUserId);
            Assert.Equal("recompute", audit.Action);
            Assert.Equal("Người dùng báo sai số", audit.Reason);
            Assert.Contains("\"currentDays\":1", audit.AfterJson);
            var list = await s.Streaks.AdminListAsync(u.ToString("N")[^10..], 1, 20, default);
            Assert.Equal(u, Assert.Single(list.Items).UserId);
        }
        // Quyền: mọi API quản trị chuỗi gắn quyền riêng, không cấp cho vai trò người dùng thường
        var methods = typeof(LHT.Api.Controllers.AdminController).GetMethods().Where(m => m.Name.Contains("Streak")).ToList();
        Assert.Equal(5, methods.Count);
        Assert.All(methods, m => Assert.Contains(m.GetCustomAttributes(true), a => a.GetType().Name == "HasPermissionAttribute" &&
            ((Microsoft.AspNetCore.Authorization.AuthorizeAttribute)a).Policy!.EndsWith(Perm.QuanTriChuoiDangBai)));
        var op = PermissionCatalog.Modules.SelectMany(m => m.Operations).Single(o => o.Code == Perm.QuanTriChuoiDangBai);
        Assert.False(op.ForUser);
    }

    // ─────────────────────────── Huy hiệu 🔥N theo lô (POST /posts/streak/badges)

    private async Task FriendAsync(Guid a, Guid b, FriendshipStatus status = FriendshipStatus.Accepted)
    {
        await using var db = CreateDb();
        db.Set<Friendship>().Add(new Friendship
        {
            Id = Guid.CreateVersion7(), RequesterId = a, AddresseeId = b, Status = status,
            AcceptedAt = status == FriendshipStatus.Accepted ? DateTimeOffset.UtcNow : null,
        });
        await db.SaveChangesAsync();
    }

    /// <summary>Người có bài ở các ngày [days] (tháng 12/2026) và bản tóm tắt đã tính tại [asOf].</summary>
    private async Task<Guid> StreakerAsync(DateTimeOffset asOf, params int[] days)
    {
        var u = await UserAsync("s");
        foreach (var d in days) await PostAtAsync(u, Vn(d), PostVisibility.Private);
        await StateAsync(u, asOf);
        return u;
    }

    private async Task<Dictionary<Guid, int>> BadgesAsync(Guid me, DateTimeOffset now, IEnumerable<Guid> ids, V5SocialCommandCounter? counter = null)
    {
        var b = new DbContextOptionsBuilder<AppDbContext>().UseSqlServer(TestDb.ConnStr(_dbName)).AddInterceptors(new AuditInterceptor(TimeProvider.System));
        if (counter is not null) b.AddInterceptors(counter);
        await using var db = new AppDbContext(b.Options);
        var svc = new PostStreakService(db, _rt, NullLogger<PostStreakService>.Instance) { Now = () => now };
        var r = await svc.BadgesAsync(me, new StreakBadgesRequest(ids.ToList()), default);
        Assert.Equal(StreakRules.VnDay(now), r.AsOfVnDay);
        Assert.All(r.Items, i => Assert.True(i.CurrentDays > 0));
        return r.Items.ToDictionary(i => i.UserId, i => i.CurrentDays);
    }

    [Fact]
    public async Task SB01_badges_only_self_and_accepted_friends_not_blocked_either_way_not_deleted()
    {
        var at = Vn(12);
        var me = await StreakerAsync(at, 11, 12);
        var friend = await StreakerAsync(at, 10, 11, 12);
        var stranger = await StreakerAsync(at, 12);
        var pending = await StreakerAsync(at, 12);
        var iBlocked = await StreakerAsync(at, 12);
        var blockedMe = await StreakerAsync(at, 12);
        var deleted = await StreakerAsync(at, 12);
        var friendZero = await UserAsync("z"); // bạn nhưng chưa có chuỗi
        await FriendAsync(me, friend);
        await FriendAsync(pending, me, FriendshipStatus.Pending);
        await FriendAsync(iBlocked, me); // còn dòng bạn bè (chiều kia) + dòng chặn → vẫn ẩn
        await FriendAsync(me, iBlocked, FriendshipStatus.Blocked);
        await FriendAsync(me, blockedMe);
        await FriendAsync(blockedMe, me, FriendshipStatus.Blocked);
        await FriendAsync(deleted, me);
        await FriendAsync(me, friendZero);
        await using (var db = CreateDb())
        {
            var u = await db.Users.SingleAsync(x => x.Id == deleted);
            u.DeletedAt = DateTimeOffset.UtcNow;
            await db.SaveChangesAsync();
        }

        var r = await BadgesAsync(me, at, [me, friend, stranger, pending, iBlocked, blockedMe, deleted, friendZero, Guid.NewGuid()]);
        Assert.Equal(new Dictionary<Guid, int> { [me] = 2, [friend] = 3 }, r);
        // Phía bị chặn / người lạ gọi trực tiếp bằng ID cũng không thấy gì
        Assert.Empty(await BadgesAsync(stranger, at, [me, friend]));
        Assert.Empty(await BadgesAsync(iBlocked, at, [me]));
        Assert.Empty(await BadgesAsync(blockedMe, at, [me]));
        // Bạn bè thấy chính mình theo chiều ngược lại (quan hệ hai chiều)
        Assert.Equal(new Dictionary<Guid, int> { [me] = 2, [friend] = 3 }, await BadgesAsync(friend, at, [me, friend]));
    }

    [Fact]
    public async Task SB02_validation_limit_duplicates_empty()
    {
        var at = Vn(12);
        var me = await StreakerAsync(at, 12);
        Assert.Empty(await BadgesAsync(me, at, []));
        Assert.Empty(await BadgesAsync(me, at, [Guid.Empty]));
        Assert.Equal(1, (await BadgesAsync(me, at, [me, me, me]))[me]);
        var hundred = Enumerable.Range(0, 99).Select(_ => Guid.NewGuid()).Append(me).ToList();
        Assert.Single(await BadgesAsync(me, at, hundred));
        var ex = await Assert.ThrowsAsync<AppException>(() => BadgesAsync(me, at, hundred.Append(Guid.NewGuid())));
        Assert.Equal(400, ex.StatusCode);
        Assert.Equal(ErrorCodes.Validation, ex.Code);
        await using var db = CreateDb();
        var svc = new PostStreakService(db, _rt, NullLogger<PostStreakService>.Instance);
        Assert.Empty((await svc.BadgesAsync(me, new StreakBadgesRequest(null), default)).Items);
    }

    [Fact]
    public async Task SB03_valid_today_and_yesterday_vn_expires_after_midnight_without_writes()
    {
        var me = await StreakerAsync(Vn(11), 10, 11);
        var friend = await StreakerAsync(Vn(11), 9, 10, 11);
        await FriendAsync(me, friend);
        Assert.Equal(3, (await BadgesAsync(me, Vn(11), [friend]))[friend]);
        // Hôm sau chưa đăng: vẫn giữ trong cả ngày 12, kể cả 23:59 giờ VN
        Assert.Equal(3, (await BadgesAsync(me, Vn(12, hour: 23).AddMinutes(59), [friend]))[friend]);
        // 00:00 ngày 13 (VN) — mới 17:00 UTC ngày 12 — đã hết hiệu lực
        var midnight = new DateTimeOffset(2026, 12, 13, 0, 0, 0, TimeSpan.FromHours(7));
        Assert.Empty(await BadgesAsync(me, midnight, [friend]));
        Assert.Equal(3, (await BadgesAsync(me, midnight.AddSeconds(-1), [friend]))[friend]);
        // Đọc huy hiệu không ghi DB: bản tóm tắt cũ giữ nguyên
        await using var db = CreateDb();
        Assert.Equal(3, (await db.Set<PostStreak>().SingleAsync(x => x.UserId == friend)).CurrentDays);
    }

    [Fact]
    public async Task SB04_matches_compute_after_post_same_day_delete_moderation_recovery()
    {
        var me = await UserAsync("m");
        var friend = await UserAsync("f");
        var reporter = await UserAsync("r");
        await FriendAsync(me, friend);
        var now = DateTimeOffset.UtcNow;
        await PostAtAsync(friend, now.AddDays(-2));
        await PostAtAsync(friend, now.AddDays(-1));
        await StateAsync(friend, now);
        async Task<int> Badge() => (await BadgesAsync(me, DateTimeOffset.UtcNow, [friend])).GetValueOrDefault(friend);
        async Task<int> Truth() => (await StateAsync(friend, DateTimeOffset.UtcNow)).CurrentDays;
        Assert.Equal(2, await Badge());

        // Đăng bài đầu ngày → +1 (tóm tắt cập nhật ngay trong CreateAsync); bài thứ hai và gửi lại cùng Id không cộng thêm
        Guid first, second;
        await using (var s = Make())
        {
            first = (await s.Posts.CreateAsync(friend, new CreatePostRequest(Guid.CreateVersion7(), "1", PostVisibility.Friends, null, null, null, null, null, null, null), default)).Id;
            Assert.Equal(3, await Badge());
            second = (await s.Posts.CreateAsync(friend, new CreatePostRequest(Guid.CreateVersion7(), "2", PostVisibility.Private, null, null, null, null, null, null, null), default)).Id;
        }
        await using (var s = Make())
            await s.Posts.CreateAsync(friend, new CreatePostRequest(second, "2", PostVisibility.Private, null, null, null, null, null, null, null), default);
        Assert.Equal(3, await Badge());
        Assert.Equal(await Truth(), await Badge());

        // Xoá một bài: còn bài kia cùng ngày → giữ; gỡ bài còn lại qua kiểm duyệt → hôm nay trống, còn 2 (hôm qua vẫn hiệu lực)
        await using (var s = Make()) await s.Posts.DeleteAsync(friend, first, default);
        Assert.Equal(3, await Badge());
        await using (var s = Make())
        {
            var rid = await s.Moderation.ReportAsync(reporter, new CreateReportRequest(ReportTarget.Post, second, ReportReason.Spam, null), default);
            await s.Moderation.ResolveAsync(reporter, rid, true, default);
        }
        Assert.Equal(2, await Badge());
        Assert.Equal(await Truth(), await Badge());
    }

    [Fact]
    public async Task SB05_recovery_counts_real_post_days_only()
    {
        // Ví dụ trong kế hoạch: đăng 1, 2; lỡ 3; đăng 4 và khôi phục → 3 ngày đăng
        var me = await UserAsync("m");
        var friend = await StreakerAsync(Vn(4), 1, 2, 4);
        await FriendAsync(friend, me);
        Assert.Equal(1, (await BadgesAsync(me, Vn(4), [friend]))[friend]);
        await RecoverAsync(friend, Vn(4), new DateOnly(2026, 12, 3));
        Assert.Equal(3, (await BadgesAsync(me, Vn(4), [friend]))[friend]);
        Assert.Equal(3, (await BadgesAsync(me, Vn(5), [friend]))[friend]);
        Assert.Empty(await BadgesAsync(me, Vn(6), [friend]));
    }

    [Fact]
    public async Task SB06_query_count_constant_regardless_of_people_and_endpoint_contract()
    {
        var at = Vn(12);
        var me = await StreakerAsync(at, 12);
        var friends = new List<Guid>();
        for (var i = 0; i < 8; i++)
        {
            var f = await StreakerAsync(at, 11, 12);
            await FriendAsync(i % 2 == 0 ? me : f, i % 2 == 0 ? f : me);
            friends.Add(f);
        }
        var c2 = new V5SocialCommandCounter();
        Assert.Equal(2, (await BadgesAsync(me, at, friends.Take(2), c2)).Count);
        var c8 = new V5SocialCommandCounter();
        Assert.Equal(9, (await BadgesAsync(me, at, friends.Append(me), c8)).Count);
        Assert.Equal(c2.Count, c8.Count);
        Assert.True(c8.Count <= 2, $"{c8.Count} truy vấn");

        // Hợp đồng: POST streak/badges trên PostsController (quyền BaiViet ở mức controller)
        var m = typeof(LHT.Api.Controllers.PostsController).GetMethod("StreakBadges")!;
        var post = m.GetCustomAttributes(true).OfType<Microsoft.AspNetCore.Mvc.HttpPostAttribute>().Single();
        Assert.Equal("streak/badges", post.Template);
        Assert.Contains(typeof(LHT.Api.Controllers.PostsController).GetCustomAttributes(true), a => a.GetType().Name == "HasPermissionAttribute" &&
            ((Microsoft.AspNetCore.Authorization.AuthorizeAttribute)a).Policy!.EndsWith(Perm.BaiViet));
    }
}
