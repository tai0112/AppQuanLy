using System.Text.Json;
using LHT.Application.Abstractions;
using LHT.Application.Common;
using LHT.Domain.Entities;
using LHT.Domain.Enums;
using Microsoft.EntityFrameworkCore;
using Microsoft.Extensions.Logging;

namespace LHT.Application.Features.Social;

/// <summary>Kết quả tính chuỗi (thuần, không phụ thuộc DB).</summary>
public sealed record StreakCalc(
    int CurrentDays, int LongestDays, DateOnly? LastPostDay, int PostDays, bool PostedToday,
    DateOnly? CurrentStart, DateOnly? RecoverableMissedDay);

/// <summary>
/// Quy tắc chuỗi đăng bài — MỘT bộ tính dùng chung cho API, tính lại toàn bộ và quản trị.
/// <list type="bullet">
/// <item>Ngày hợp lệ = có ít nhất một bài (chưa xoá / chưa bị kiểm duyệt gỡ) do máy chủ ghi nhận trong ngày theo giờ Việt Nam (UTC+7). Nhiều bài một ngày tính một.</item>
/// <item>Ngày khôi phục chỉ là CẦU NỐI hai đoạn: không cộng vào số ngày; số chuỗi = số ngày thực sự đăng trong đoạn liền nhau.</item>
/// <item>Chuỗi hiện tại = đoạn chứa hôm nay, hoặc hôm qua (hôm nay vẫn còn thời gian đăng tiếp).</item>
/// <item>Khôi phục được khi: hôm nay đã đăng, hôm qua bỏ lỡ (chưa đăng, chưa khôi phục), hôm kia thuộc chuỗi. Bỏ lỡ hai ngày liền → không.</item>
/// </list>
/// </summary>
public static class StreakRules
{
    public const int MonthlyRecoveries = 5;
    public static readonly TimeSpan VnOffset = TimeSpan.FromHours(7);

    public static DateOnly VnDay(DateTimeOffset at) => DateOnly.FromDateTime(at.ToOffset(VnOffset).DateTime);
    public static int MonthKey(DateOnly d) => d.Year * 100 + d.Month;

    /// <summary>Hết ngày Việt Nam [d] (mốc UTC) — hạn bấm khôi phục.</summary>
    public static DateTimeOffset EndOfVnDay(DateOnly d) => new DateTimeOffset(d.AddDays(1).ToDateTime(TimeOnly.MinValue), VnOffset).ToUniversalTime();

    public static StreakCalc Compute(IEnumerable<DateOnly> postDays, IEnumerable<DateOnly> recovered, DateOnly today)
    {
        var posts = new HashSet<DateOnly>(postDays.Where(d => d <= today));
        var bridges = new HashSet<DateOnly>(recovered.Where(d => !posts.Contains(d) && d <= today));
        var covered = posts.Concat(bridges).Distinct().Order().ToList();

        // Gom đoạn liền nhau; đếm ngày thực sự đăng trong mỗi đoạn
        var longest = 0;
        int? current = null;
        DateOnly? currentStart = null;
        var i = 0;
        while (i < covered.Count)
        {
            var start = covered[i];
            var count = 0;
            var j = i;
            while (j < covered.Count && (j == i || covered[j] == covered[j - 1].AddDays(1)))
            {
                if (posts.Contains(covered[j])) count++;
                j++;
            }
            var end = covered[j - 1];
            longest = Math.Max(longest, count);
            if (end >= today.AddDays(-1))
            {
                current = count;
                currentStart = start;
            }
            i = j;
        }

        var yesterday = today.AddDays(-1);
        DateOnly? recoverable = posts.Contains(today) && !posts.Contains(yesterday) && !bridges.Contains(yesterday) &&
            (posts.Contains(yesterday.AddDays(-1)) || bridges.Contains(yesterday.AddDays(-1)))
            ? yesterday
            : null;

        return new StreakCalc(current ?? 0, longest, posts.Count == 0 ? null : posts.Max(), posts.Count, posts.Contains(today), currentStart, recoverable);
    }
}

public sealed record StreakRecoveryDto(DateOnly MissedDay, DateOnly ClaimDay, int MonthKey, DateTimeOffset CreatedAt);

/// <summary>Trạng thái chuỗi gửi cho app (chỉ của chính mình) / quản trị.</summary>
public sealed record PostStreakDto(
    int CurrentDays, int LongestDays, DateOnly? LastPostDay, int PostDays, bool PostedToday, DateOnly Today,
    int RecoveriesUsedThisMonth, int RecoveriesLeft, int MonthlyRecoveries,
    DateOnly? RecoverableMissedDay, DateTimeOffset? RecoverDeadline, List<StreakRecoveryDto> Recoveries);

public sealed record RecoverStreakRequest(Guid RequestId, DateOnly MissedDay);

/// <summary>Đọc huy hiệu chuỗi (🔥N cạnh tên) theo lô — tối đa <see cref="PostStreakService.MaxBadgeIds"/> người.</summary>
public sealed record StreakBadgesRequest(List<Guid>? UserIds);

/// <summary>Chỉ số ngày hiện tại (dương) — không ngày đăng, không lượt / lịch sử khôi phục.</summary>
public sealed record StreakBadgeItem(Guid UserId, int CurrentDays);

/// <summary>Thiếu một ID đã hỏi trong <see cref="Items"/> = không hiện huy hiệu cho người đó (0, hết chuỗi, không được xem…).</summary>
public sealed record StreakBadgesDto(DateOnly AsOfVnDay, List<StreakBadgeItem> Items);

public sealed record AdminStreakRow(Guid UserId, string DisplayName, string? Username, int CurrentDays, int LongestDays, DateOnly? LastPostDay,
    int RecoveriesUsedThisMonth, DateTimeOffset? ComputedAt);

public sealed record AdminStreakAuditDto(Guid Id, Guid? UserId, Guid ActorUserId, string? ActorName, string Action, string? Reason,
    string? BeforeJson, string? AfterJson, DateTimeOffset CreatedAt);

public sealed record AdminStreakDetail(AdminStreakRow Row, PostStreakDto State, List<AdminStreakAuditDto> Audits);

public sealed record AdminRecomputeRequest(string? Reason);

public sealed record BackfillRequest(bool DryRun = true, int BatchSize = 200, Guid? RunId = null, string? Reason = null);

public sealed record BackfillResult(Guid RunId, bool DryRun, int Processed, int Changed, int BatchProcessed, int BatchChanged, bool Finished,
    Guid? CursorUserId, List<BackfillSample> Samples);

public sealed record BackfillSample(Guid UserId, int? OldCurrent, int? OldLongest, int NewCurrent, int NewLongest);

/// <summary>
/// Chuỗi đăng bài: tính từ nguồn (bài viết + khôi phục), lưu bản tóm tắt, khôi phục có giới hạn lượt / tháng,
/// tính lại cho một người hoặc toàn bộ (theo lô, chạy thử, điểm dừng, chạy lại an toàn).
/// Mọi lần GHI bản tóm tắt / khôi phục của một người chạy dưới khoá <c>streak:{userId}</c> và tính từ dữ liệu nguồn ĐỌC TRONG khoá
/// → đăng bài / xoá bài / tính lại đồng thời không ghi đè nhau bằng kết quả cũ (người tính sau luôn thấy bài mới nhất đã commit).
/// </summary>
public class PostStreakService(IAppDbContext db, IRealtimeNotifier realtime, ILogger<PostStreakService> log)
{
    /// <summary>Đồng hồ (test đổi để thử nửa đêm / sang tháng).</summary>
    public Func<DateTimeOffset> Now { get; set; } = () => DateTimeOffset.UtcNow;

    private DateOnly Today => StreakRules.VnDay(Now());

    private async Task<StreakCalc> CalcAsync(Guid userId, DateOnly today, CancellationToken ct)
    {
        // Chỉ đọc mốc giờ (chỉ mục Tác giả + Ngày tạo), không đọc nội dung bài → không lộ bài riêng tư
        var times = await db.Set<Post>().AsNoTracking().Where(p => p.AuthorId == userId).Select(p => p.CreatedAt).ToListAsync(ct);
        var bridges = await db.Set<PostStreakRecovery>().AsNoTracking().Where(r => r.UserId == userId).Select(r => r.MissedDay).ToListAsync(ct);
        return StreakRules.Compute(times.Select(StreakRules.VnDay), bridges, today);
    }

    private async Task<PostStreakDto> StateAsync(Guid userId, StreakCalc c, DateOnly today, CancellationToken ct)
    {
        var month = StreakRules.MonthKey(today);
        var recoveries = await db.Set<PostStreakRecovery>().AsNoTracking().Where(r => r.UserId == userId)
            .OrderByDescending(r => r.MissedDay).Take(30).ToListAsync(ct);
        var used = await db.Set<PostStreakRecovery>().CountAsync(r => r.UserId == userId && r.MonthKey == month, ct);
        var left = Math.Max(0, StreakRules.MonthlyRecoveries - used);
        var canRecover = c.RecoverableMissedDay is not null && left > 0;
        return new PostStreakDto(c.CurrentDays, c.LongestDays, c.LastPostDay, c.PostDays, c.PostedToday, today, used, left, StreakRules.MonthlyRecoveries,
            canRecover ? c.RecoverableMissedDay : null, canRecover ? StreakRules.EndOfVnDay(today) : null,
            recoveries.Select(r => new StreakRecoveryDto(r.MissedDay, r.ClaimDay, r.MonthKey, r.CreatedAt)).ToList());
    }

    /// <summary>Ghi bản tóm tắt nếu khác (gọi trong khoá). Trả về bản cũ để ghi nhật ký.</summary>
    private async Task<(PostStreak? before, bool changed)> UpsertAsync(Guid userId, StreakCalc c, CancellationToken ct)
    {
        var row = await db.Set<PostStreak>().FirstOrDefaultAsync(s => s.UserId == userId, ct);
        PostStreak? before = row is null ? null : new PostStreak
        {
            UserId = row.UserId, CurrentDays = row.CurrentDays, LongestDays = row.LongestDays, LastPostDay = row.LastPostDay, PostDays = row.PostDays, ComputedAt = row.ComputedAt,
        };
        var changed = row is null || row.CurrentDays != c.CurrentDays || row.LongestDays != c.LongestDays || row.LastPostDay != c.LastPostDay || row.PostDays != c.PostDays;
        if (row is null)
        {
            row = new PostStreak { Id = Guid.CreateVersion7(), UserId = userId };
            db.Set<PostStreak>().Add(row);
        }
        row.CurrentDays = c.CurrentDays;
        row.LongestDays = c.LongestDays;
        row.LastPostDay = c.LastPostDay;
        row.PostDays = c.PostDays;
        row.ComputedAt = Now();
        await db.SaveChangesAsync(ct);
        return (before, changed);
    }

    private async Task<T> LockedAsync<T>(Guid userId, Func<Task<T>> body, CancellationToken ct)
    {
        if (!db.IsRelationalDatabase) return await body();
        var strategy = db.Database.CreateExecutionStrategy();
        return await strategy.ExecuteAsync(async () =>
        {
            db.ChangeTracker.Clear();
            await using var tx = await db.Database.BeginTransactionAsync(ct);
            await db.AcquireAppLockAsync($"streak:{userId:N}", ct);
            var r = await body();
            await tx.CommitAsync(ct);
            return r;
        });
    }

    public const int MaxBadgeIds = 100;

    /// <summary>
    /// Huy hiệu chuỗi cho nhiều người một lần (bảng tin, bạn bè, chat riêng). Chỉ trả cho CHÍNH MÌNH hoặc BẠN BÈ đã chấp nhận,
    /// không chặn nhau (chiều nào cũng vậy), tài khoản chưa xoá; người khác bị bỏ qua lặng lẽ (không nêu lý do → không dò được quan hệ).
    /// Đọc bản tóm tắt theo tập ID — số truy vấn cố định, không tính lại lịch sử, không ghi DB. Chuỗi còn hiệu lực khi ngày đăng cuối
    /// là hôm nay hoặc hôm qua (giờ Việt Nam). Số ngày có thể gồm cả ngày chỉ đăng bài riêng tư (chủ tài khoản được báo ở màn chuỗi).
    /// </summary>
    public async Task<StreakBadgesDto> BadgesAsync(Guid me, StreakBadgesRequest req, CancellationToken ct)
    {
        var raw = req.UserIds ?? [];
        if (raw.Count > MaxBadgeIds) throw new AppException(ErrorCodes.Validation, $"Tối đa {MaxBadgeIds} người mỗi lần", 400);
        var today = Today;
        var ids = raw.Where(id => id != Guid.Empty).Distinct().ToList();
        if (ids.Count == 0) return new StreakBadgesDto(today, []);

        var others = ids.Where(id => id != me).ToList();
        var allowed = new HashSet<Guid>();
        if (ids.Contains(me)) allowed.Add(me);
        if (others.Count > 0)
        {
            // Một truy vấn cho mọi quan hệ giữa mình và các ID được hỏi (chấp nhận / chặn, mỗi cặp có thể có nhiều dòng)
            var rel = await db.Set<Friendship>().AsNoTracking()
                .Where(f => (f.Status == FriendshipStatus.Accepted || f.Status == FriendshipStatus.Blocked) &&
                            ((f.RequesterId == me && others.Contains(f.AddresseeId)) || (f.AddresseeId == me && others.Contains(f.RequesterId))))
                .Select(f => new { Other = f.RequesterId == me ? f.AddresseeId : f.RequesterId, f.Status })
                .ToListAsync(ct);
            var blocked = rel.Where(r => r.Status == FriendshipStatus.Blocked).Select(r => r.Other).ToHashSet();
            foreach (var r in rel)
                if (r.Status == FriendshipStatus.Accepted && !blocked.Contains(r.Other)) allowed.Add(r.Other);
        }
        if (allowed.Count == 0) return new StreakBadgesDto(today, []);

        var yesterday = today.AddDays(-1);
        var list = allowed.ToList();
        // Nối Người dùng (bộ lọc xoá mềm) → tài khoản đã xoá không có huy hiệu
        var items = await (
                from s in db.Set<PostStreak>().AsNoTracking()
                join u in db.Set<User>() on s.UserId equals u.Id
                where list.Contains(s.UserId) && s.CurrentDays > 0 && s.LastPostDay != null && s.LastPostDay >= yesterday && s.LastPostDay <= today
                select new StreakBadgeItem(s.UserId, s.CurrentDays))
            .ToListAsync(ct);
        return new StreakBadgesDto(today, items);
    }

    /// <summary>Trạng thái chuỗi của chính mình (tính từ nguồn, cập nhật bản tóm tắt nếu lệch → dùng được cả khi chưa chạy tính lại toàn bộ).</summary>
    public async Task<PostStreakDto> GetAsync(Guid me, CancellationToken ct)
    {
        var today = Today;
        var c = await LockedAsync(me, async () =>
        {
            var calc = await CalcAsync(me, today, ct);
            await UpsertAsync(me, calc, ct);
            return calc;
        }, ct);
        return await StateAsync(me, c, today, ct);
    }

    /// <summary>
    /// Sau khi bài được lưu / xoá / bị gỡ: tính lại và báo riêng cho chủ tài khoản (mọi máy đang mở) qua realtime "PostStreak".
    /// Lỗi ở đây không làm hỏng thao tác chính (bản tóm tắt sẽ được sửa ở lần xem / tính lại sau).
    /// </summary>
    public async Task RefreshAfterPostChangeAsync(Guid userId, CancellationToken ct)
    {
        try
        {
            var today = Today;
            var c = await LockedAsync(userId, async () =>
            {
                var calc = await CalcAsync(userId, today, ct);
                await UpsertAsync(userId, calc, ct);
                return calc;
            }, ct);
            await realtime.ToUsersAsync([userId], "PostStreak", await StateAsync(userId, c, today, ct), ct);
        }
        catch (Exception e) when (e is not OperationCanceledException)
        {
            log.LogWarning(e, "Không cập nhật được chuỗi đăng bài của {UserId}", userId);
        }
    }

    /// <summary>
    /// Dùng một lượt khôi phục cho ngày bỏ lỡ [req.MissedDay]. Kiểm tra lại toàn bộ điều kiện TRONG khoá + transaction:
    /// gửi lại cùng mã yêu cầu / máy khác đã khôi phục đúng ngày đó → trả trạng thái hiện tại, không trừ thêm lượt;
    /// hai yêu cầu khác nhau tranh lượt cuối → một thành công, một báo hết lượt (không âm).
    /// </summary>
    public async Task<PostStreakDto> RecoverAsync(Guid me, RecoverStreakRequest req, CancellationToken ct)
    {
        if (req.RequestId == Guid.Empty) throw AppException.Validation(new { requestId = "Bắt buộc" });
        var today = Today;
        var c = await LockedAsync(me, async () =>
        {
            var done = await db.Set<PostStreakRecovery>().AsNoTracking()
                .AnyAsync(r => r.UserId == me && (r.RequestId == req.RequestId || r.MissedDay == req.MissedDay), ct);
            var calc = await CalcAsync(me, today, ct);
            if (done) return calc; // đã khôi phục (gửi lại / máy khác) → không trừ lượt lần nữa

            if (calc.RecoverableMissedDay != req.MissedDay)
                throw new AppException("STREAK_NOT_RECOVERABLE",
                    calc.PostedToday ? "Ngày này không còn khôi phục được (chỉ nối được hôm qua, trong hôm nay)" : "Cần đăng một bài hôm nay trước khi khôi phục chuỗi", 409);
            var month = StreakRules.MonthKey(today);
            var used = await db.Set<PostStreakRecovery>().CountAsync(r => r.UserId == me && r.MonthKey == month, ct);
            if (used >= StreakRules.MonthlyRecoveries)
                throw new AppException("STREAK_NO_RECOVERIES", $"Tháng này đã dùng hết {StreakRules.MonthlyRecoveries} lượt khôi phục", 409);

            db.Set<PostStreakRecovery>().Add(new PostStreakRecovery
            {
                Id = Guid.CreateVersion7(), UserId = me, MissedDay = req.MissedDay, ClaimDay = today, MonthKey = month, RequestId = req.RequestId,
            });
            await db.SaveChangesAsync(ct);
            calc = await CalcAsync(me, today, ct);
            await UpsertAsync(me, calc, ct);
            return calc;
        }, ct);
        var state = await StateAsync(me, c, today, ct);
        await realtime.ToUsersAsync([me], "PostStreak", state, ct);
        return state;
    }

    // ───────────────────────────── Quản trị

    public async Task<PagedResult<AdminStreakRow>> AdminListAsync(string? q, int page, int pageSize, CancellationToken ct)
    {
        page = Math.Max(1, page);
        pageSize = Math.Clamp(pageSize, 1, 100);
        var offset = Paging.Offset(page, pageSize);
        var month = StreakRules.MonthKey(Today);
        var users = db.Set<User>().AsNoTracking();
        if (!string.IsNullOrWhiteSpace(q))
        {
            var s = q.Trim();
            users = users.Where(u => u.DisplayName.Contains(s) || u.Username.Contains(s) || u.Email.Contains(s));
        }
        var query = from u in users
                    join st in db.Set<PostStreak>().AsNoTracking() on u.Id equals st.UserId into g
                    from st in g.DefaultIfEmpty()
                    select new { u.Id, u.DisplayName, u.Username, Cur = st == null ? 0 : st.CurrentDays, Long = st == null ? 0 : st.LongestDays, Last = st == null ? null : st.LastPostDay, At = st == null ? (DateTimeOffset?)null : st.ComputedAt };
        var total = await query.CountAsync(ct);
        var rows = await query.OrderByDescending(x => x.Cur).ThenByDescending(x => x.Long).ThenBy(x => x.DisplayName)
            .Skip(offset).Take(pageSize).ToListAsync(ct);
        var ids = rows.Select(r => r.Id).ToList();
        var used = await db.Set<PostStreakRecovery>().AsNoTracking().Where(r => ids.Contains(r.UserId) && r.MonthKey == month)
            .GroupBy(r => r.UserId).Select(g => new { g.Key, N = g.Count() }).ToDictionaryAsync(x => x.Key, x => x.N, ct);
        return new PagedResult<AdminStreakRow>(rows.Select(r => new AdminStreakRow(r.Id, r.DisplayName, r.Username, r.Cur, r.Long, r.Last,
            used.GetValueOrDefault(r.Id), r.At)).ToList(), page, pageSize, total);
    }

    public async Task<AdminStreakDetail> AdminDetailAsync(Guid userId, CancellationToken ct)
    {
        var u = await db.Set<User>().AsNoTracking().FirstOrDefaultAsync(x => x.Id == userId, ct) ?? throw AppException.NotFound("Không tìm thấy người dùng");
        var today = Today;
        // Xem: tính từ nguồn nhưng KHÔNG ghi (ghi chỉ qua "Tính lại" có lý do + nhật ký)
        var c = await CalcAsync(userId, today, ct);
        var st = await db.Set<PostStreak>().AsNoTracking().FirstOrDefaultAsync(s => s.UserId == userId, ct);
        var state = await StateAsync(userId, c, today, ct);
        var audits = await AuditsAsync(userId, ct);
        return new AdminStreakDetail(new AdminStreakRow(u.Id, u.DisplayName, u.Username, st?.CurrentDays ?? 0, st?.LongestDays ?? 0, st?.LastPostDay,
            state.RecoveriesUsedThisMonth, st?.ComputedAt), state, audits);
    }

    private async Task<List<AdminStreakAuditDto>> AuditsAsync(Guid? userId, CancellationToken ct)
    {
        var rows = await db.Set<PostStreakAudit>().AsNoTracking().Where(a => a.UserId == userId).OrderByDescending(a => a.CreatedAt).Take(50).ToListAsync(ct);
        var actorIds = rows.Select(r => r.ActorUserId).Distinct().ToList();
        var names = await db.Set<User>().AsNoTracking().IgnoreQueryFilters().Where(x => actorIds.Contains(x.Id)).ToDictionaryAsync(x => x.Id, x => x.DisplayName, ct);
        return rows.Select(a => new AdminStreakAuditDto(a.Id, a.UserId, a.ActorUserId, names.GetValueOrDefault(a.ActorUserId), a.Action, a.Reason, a.BeforeJson, a.AfterJson, a.CreatedAt)).ToList();
    }

    private static string Snap(int cur, int lng, DateOnly? last, int days) =>
        JsonSerializer.Serialize(new { currentDays = cur, longestDays = lng, lastPostDay = last, postDays = days }, JsonSerializerOptions.Web);

    /// <summary>Tính lại một người từ dữ liệu nguồn, ghi nhật ký (ai, lúc nào, lý do, trước / sau).</summary>
    public async Task<AdminStreakDetail> AdminRecomputeAsync(Guid actor, Guid userId, string? reason, CancellationToken ct)
    {
        if (string.IsNullOrWhiteSpace(reason)) throw AppException.Validation(new { reason = "Nhập lý do tính lại" });
        _ = await db.Set<User>().AsNoTracking().FirstOrDefaultAsync(x => x.Id == userId, ct) ?? throw AppException.NotFound("Không tìm thấy người dùng");
        var today = Today;
        await LockedAsync(userId, async () =>
        {
            var calc = await CalcAsync(userId, today, ct);
            var (before, _) = await UpsertAsync(userId, calc, ct);
            db.Set<PostStreakAudit>().Add(new PostStreakAudit
            {
                Id = Guid.CreateVersion7(), UserId = userId, ActorUserId = actor, Action = "recompute", Reason = reason.Trim(),
                BeforeJson = before is null ? null : Snap(before.CurrentDays, before.LongestDays, before.LastPostDay, before.PostDays),
                AfterJson = Snap(calc.CurrentDays, calc.LongestDays, calc.LastPostDay, calc.PostDays),
            });
            await db.SaveChangesAsync(ct);
            return true;
        }, ct);
        return await AdminDetailAsync(userId, ct);
    }

    /// <summary>
    /// Tính lại chuỗi cho toàn bộ người dùng theo lô (thứ tự Id). Chạy thử: chỉ so sánh, không ghi. Mỗi lời gọi xử lý một lô và lưu điểm dừng
    /// vào đợt chạy; gọi lại với <c>RunId</c> để chạy tiếp. Chạy lại cả đợt mới cho cùng kết quả (tính từ nguồn, mỗi người trong khoá riêng).
    /// </summary>
    public async Task<BackfillResult> BackfillAsync(Guid actor, BackfillRequest req, CancellationToken ct)
    {
        var batch = Math.Clamp(req.BatchSize, 1, 1000);
        PostStreakBackfillRun run;
        if (req.RunId is { } rid)
        {
            run = await db.Set<PostStreakBackfillRun>().FirstOrDefaultAsync(r => r.Id == rid, ct) ?? throw AppException.NotFound("Không tìm thấy đợt tính lại");
            if (run.FinishedAt is not null) throw new AppException(ErrorCodes.Conflict, "Đợt này đã hoàn tất — tạo đợt mới để chạy lại", 409);
        }
        else
        {
            run = new PostStreakBackfillRun { Id = Guid.CreateVersion7(), DryRun = req.DryRun, StartedBy = actor };
            db.Set<PostStreakBackfillRun>().Add(run);
            db.Set<PostStreakAudit>().Add(new PostStreakAudit
            {
                Id = Guid.CreateVersion7(), ActorUserId = actor, Action = req.DryRun ? "backfill-dry-run" : "backfill", Reason = req.Reason?.Trim(),
                AfterJson = JsonSerializer.Serialize(new { runId = run.Id }, JsonSerializerOptions.Web),
            });
            await db.SaveChangesAsync(ct);
        }

        var cursor = run.CursorUserId;
        var ids = await db.Set<User>().AsNoTracking().Where(u => cursor == null || u.Id.CompareTo(cursor.Value) > 0)
            .OrderBy(u => u.Id).Select(u => u.Id).Take(batch).ToListAsync(ct);
        var today = Today;
        var changed = 0;
        var samples = new List<BackfillSample>();
        foreach (var id in ids)
        {
            var diff = await LockedAsync(id, async () =>
            {
                var calc = await CalcAsync(id, today, ct);
                var old = await db.Set<PostStreak>().AsNoTracking().FirstOrDefaultAsync(s => s.UserId == id, ct);
                var differs = old is null ? calc.PostDays > 0 : old.CurrentDays != calc.CurrentDays || old.LongestDays != calc.LongestDays || old.LastPostDay != calc.LastPostDay;
                if (!run.DryRun) await UpsertAsync(id, calc, ct);
                return differs ? new BackfillSample(id, old?.CurrentDays, old?.LongestDays, calc.CurrentDays, calc.LongestDays) : null;
            }, ct);
            if (diff is null) continue;
            changed++;
            if (samples.Count < 20) samples.Add(diff);
        }

        db.ChangeTracker.Clear();
        run = await db.Set<PostStreakBackfillRun>().FirstAsync(r => r.Id == run.Id, ct);
        run.Processed += ids.Count;
        run.Changed += changed;
        if (ids.Count > 0) run.CursorUserId = ids[^1];
        if (ids.Count < batch) run.FinishedAt = Now();
        await db.SaveChangesAsync(ct);
        return new BackfillResult(run.Id, run.DryRun, run.Processed, run.Changed, ids.Count, changed, run.FinishedAt is not null, run.CursorUserId, samples);
    }

    public Task<List<AdminStreakAuditDto>> SystemAuditsAsync(CancellationToken ct) => AuditsAsync(null, ct);
}
