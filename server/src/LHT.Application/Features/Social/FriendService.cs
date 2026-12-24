using LHT.Application.Abstractions;
using LHT.Application.Common;
using LHT.Domain.Entities;
using LHT.Domain.Enums;
using Microsoft.EntityFrameworkCore;

namespace LHT.Application.Features.Social;

public class FriendService(IAppDbContext db, SocialLookup lookup, NotificationService notifications, IRealtimeNotifier realtime,
    TimeProvider? clock = null, Microsoft.Extensions.Options.IOptionsMonitor<ContentLimitOptions>? contentLimits = null)
{
    public const int SearchPageSize = 30;

    /// <summary>Thông báo trung tính khi không thể gửi lời mời (không cho biết có bị chặn hay không).</summary>
    public const string CannotInvite = "Không thể gửi lời mời kết bạn cho người này";

    /// <summary>
    /// Tìm người theo tên đăng nhập / tên hiển thị (không tìm theo email/số điện thoại, không trả các trường riêng tư).
    /// Bỏ người chặn mình / mình chặn. Phân trang ổn định theo (Username, Id) với skip/take.
    /// </summary>
    public async Task<List<UserSearchItem>> SearchAsync(Guid me, string q, CancellationToken ct, int skip = 0, int take = SearchPageSize)
    {
        q = q.Trim().ToLowerInvariant();
        if (q.StartsWith('@')) q = q[1..];
        if (q.Length < 2) return [];
        skip = Math.Max(0, skip);
        take = Math.Clamp(take, 1, 50);
        var blocked = await lookup.BlockedIdsAsync(me, ct);
        var users = await db.Set<User>().AsNoTracking()
            .Where(u => u.Id != me && !blocked.Contains(u.Id) && (u.Username.Contains(q) || u.DisplayName.Contains(q)))
            .OrderBy(u => u.Username).ThenBy(u => u.Id).Skip(skip).Take(take).Select(u => u.Id).ToListAsync(ct);
        if (users.Count == 0) return [];
        var summaries = await lookup.UsersAsync(users, ct);
        var rels = await db.Set<Friendship>().AsNoTracking()
            .Where(f => f.Status != FriendshipStatus.Blocked &&
                ((f.RequesterId == me && users.Contains(f.AddresseeId)) || (f.AddresseeId == me && users.Contains(f.RequesterId))))
            .ToListAsync(ct);
        var relByOther = rels.ToDictionary(r => r.RequesterId == me ? r.AddresseeId : r.RequesterId);
        return users.Where(summaries.ContainsKey).Select(id =>
        {
            var f = relByOther.GetValueOrDefault(id);
            return new UserSearchItem(summaries[id], RelationOf(me, f), f?.Id);
        }).ToList();
    }

    private static string RelationOf(Guid me, Friendship? f) => f is null ? "none"
        : f.Status == FriendshipStatus.Accepted ? "friend"
        : f.Status == FriendshipStatus.Blocked ? (f.RequesterId == me ? "blocked" : "none")
        : f.RequesterId == me ? "outgoing" : "incoming";

    /// <summary>Quan hệ chuẩn hiện tại với một người (client dùng để đối soát sau mỗi thao tác / khi nhận sự kiện realtime).</summary>
    public async Task<RelationDto> RelationAsync(Guid me, Guid other, CancellationToken ct)
    {
        if (other == me) return new RelationDto(other, "self", null);
        var rows = await db.Set<Friendship>().AsNoTracking()
            .Where(f => (f.RequesterId == me && f.AddresseeId == other) || (f.RequesterId == other && f.AddresseeId == me)).ToListAsync(ct);
        // Mình chặn → "blocked"; người kia chặn mình → "none" (không tiết lộ).
        if (rows.Any(r => r.Status == FriendshipStatus.Blocked && r.RequesterId == me)) return new RelationDto(other, "blocked", null);
        if (rows.Any(r => r.Status == FriendshipStatus.Blocked)) return new RelationDto(other, "none", null);
        var f = rows.FirstOrDefault();
        return new RelationDto(other, RelationOf(me, f), f?.Id);
    }

    public async Task<List<UserSummary>> ListFriendsAsync(Guid me, CancellationToken ct)
    {
        var ids = await lookup.FriendIdsAsync(me, ct);
        return (await lookup.UsersAsync(ids, ct)).Values
            .OrderByDescending(u => u.IsOnline)
            .ThenBy(u => u.DisplayName)
            .ThenBy(u => u.Id)
            .ToList();
    }

    public async Task<List<FriendRequestItem>> ListRequestsAsync(Guid me, CancellationToken ct)
    {
        var reqs = await db.Set<Friendship>().AsNoTracking()
            .Where(f => f.Status == FriendshipStatus.Pending && (f.RequesterId == me || f.AddresseeId == me))
            .Where(f => db.Set<User>().Any(u => u.Id == (f.RequesterId == me ? f.AddresseeId : f.RequesterId))) // bỏ người đã xoá tài khoản
            .OrderByDescending(f => f.CreatedAt)
            .ThenBy(f => f.Id)
            .ToListAsync(ct);
        var users = await lookup.UsersAsync(reqs.Select(r => r.RequesterId == me ? r.AddresseeId : r.RequesterId), ct);
        return reqs.Select(r =>
        {
            var other = r.RequesterId == me ? r.AddresseeId : r.RequesterId;
            return new FriendRequestItem(r.Id, users[other], r.AddresseeId == me, r.CreatedAt);
        }).ToList();
    }

    /// <summary>
    /// Gửi lời mời. Idempotent: bấm nhiều lần / retry / hai thiết bị cùng lúc → một lời mời duy nhất (khoá theo cặp).
    /// Lời mời giao nhau (người kia đã mời mình) → chấp nhận luôn theo chính sách hiện có. Chặn (bất kỳ chiều) → từ chối trung tính.
    /// </summary>
    public async Task<Guid> SendRequestAsync(Guid me, Guid target, CancellationToken ct)
    {
        if (me == target) throw AppException.Validation(new { userId = "Không thể kết bạn với chính mình" });
        if (!await db.Set<User>().AnyAsync(u => u.Id == target, ct)) throw AppException.NotFound("Không tìm thấy người dùng");

        var (id, outcome) = await lookup.InPairLockAsync(me, target, async () =>
        {
            var rows = await db.Set<Friendship>().Where(f =>
                (f.RequesterId == me && f.AddresseeId == target) || (f.RequesterId == target && f.AddresseeId == me)).ToListAsync(ct);
            if (rows.Any(r => r.Status == FriendshipStatus.Blocked)) throw new AppException(ErrorCodes.Forbidden, CannotInvite, 403);
            var existing = rows.FirstOrDefault();
            if (existing is not null)
            {
                if (existing.Status == FriendshipStatus.Accepted) return (existing.Id, "friend");
                if (existing.AddresseeId == me) { await AcceptLockedAsync(existing, ct); return (existing.Id, "accepted"); }
                return (existing.Id, "exists");
            }
            // P1: ≤ FriendInvitesPerDay lời mời MỚI / ngày VN / người gửi — đếm bền (kể cả lời mời đã thu hồi / bị từ chối),
            // khoá theo người gửi (sau khoá cặp, cùng thứ tự ở mọi request → không deadlock).
            if (db.IsRelationalDatabase) await db.AcquireAppLockAsync($"invites:{me:N}", ct);
            var max = ContentRules.Current(contentLimits).FriendInvitesPerDay;
            var now = (clock ?? TimeProvider.System).GetUtcNow();
            var start = ContentRules.VnDayStart(now);
            var sentToday = await db.Set<Friendship>().IgnoreQueryFilters()
                .CountAsync(x => x.RequesterId == me && x.CreatedAt >= start && x.Status != FriendshipStatus.Blocked, ct);
            if (sentToday >= max)
                throw ContentRules.DailyLimit("userId", $"Mỗi ngày chỉ gửi được {max} lời mời kết bạn, vui lòng thử lại vào ngày mai", max, now);
            var f = new Friendship { Id = Guid.CreateVersion7(), RequesterId = me, AddresseeId = target };
            db.Set<Friendship>().Add(f);
            await db.SaveChangesAsync(ct);
            return (f.Id, "new");
        }, ct);

        if (outcome is "new" or "accepted")
        {
            var meUser = await lookup.UserAsync(me, ct);
            if (outcome == "new")
                await notifications.NotifyAsync(target, NotificationType.FriendRequest, me, "Lời mời kết bạn",
                    $"{meUser.DisplayName} muốn kết bạn với bạn", new { friendshipId = id, userId = me }, ct);
            else
                await notifications.NotifyAsync(target, NotificationType.FriendAccepted, me, "Đã chấp nhận kết bạn",
                    $"{meUser.DisplayName} đã chấp nhận lời mời kết bạn", new { userId = me }, ct);
            await ChangedAsync(me, target, ct);
        }
        return id;
    }

    private async Task AcceptLockedAsync(Friendship f, CancellationToken ct)
    {
        f.Status = FriendshipStatus.Accepted;
        f.AcceptedAt = DateTimeOffset.UtcNow;
        await db.SaveChangesAsync(ct);
    }

    /// <summary>Chấp nhận lời mời đến. Đã là bạn → không làm gì. Lời mời đã bị thu hồi / bị chặn → 404 để client tải lại trạng thái.</summary>
    public async Task AcceptAsync(Guid me, Guid friendshipId, CancellationToken ct)
    {
        var other = await db.Set<Friendship>().AsNoTracking().Where(x => x.Id == friendshipId && x.AddresseeId == me)
            .Select(x => (Guid?)x.RequesterId).FirstOrDefaultAsync(ct) ?? throw AppException.NotFound("Lời mời không còn hiệu lực");
        var accepted = await lookup.InPairLockAsync(me, other, async () =>
        {
            var f = await db.Set<Friendship>().FirstOrDefaultAsync(x => x.Id == friendshipId && x.AddresseeId == me, ct)
                ?? throw AppException.NotFound("Lời mời không còn hiệu lực");
            if (f.Status == FriendshipStatus.Accepted) return false;
            if (f.Status != FriendshipStatus.Pending || await lookup.IsBlockedEitherWayAsync(me, other, ct))
                throw AppException.NotFound("Lời mời không còn hiệu lực");
            await AcceptLockedAsync(f, ct);
            return true;
        }, ct);
        if (!accepted) return;
        var meUser = await lookup.UserAsync(me, ct);
        await notifications.NotifyAsync(other, NotificationType.FriendAccepted, me, "Đã chấp nhận kết bạn",
            $"{meUser.DisplayName} đã chấp nhận lời mời kết bạn", new { userId = me }, ct);
        await ChangedAsync(me, other, ct);
    }

    /// <summary>
    /// Từ chối (lời mời đến) / thu hồi (lời mời đã gửi). Chỉ tác động lời mời đang chờ: không xoá được quan hệ bạn bè hay bản ghi chặn.
    /// Idempotent: lời mời đã không còn → coi như xong. Đã được chấp nhận trước đó → 409 để client tải lại.
    /// </summary>
    public async Task RemoveAsync(Guid me, Guid friendshipId, CancellationToken ct)
    {
        var row = await db.Set<Friendship>().AsNoTracking().Where(x => x.Id == friendshipId && (x.AddresseeId == me || x.RequesterId == me))
            .Select(x => new { x.RequesterId, x.AddresseeId }).FirstOrDefaultAsync(ct);
        if (row is null) return;
        var other = row.RequesterId == me ? row.AddresseeId : row.RequesterId;
        var removed = await lookup.InPairLockAsync(me, other, async () =>
        {
            var f = await db.Set<Friendship>().FirstOrDefaultAsync(x => x.Id == friendshipId, ct);
            if (f is null || f.Status == FriendshipStatus.Blocked) return false;
            if (f.Status == FriendshipStatus.Accepted) throw new AppException(ErrorCodes.Conflict, "Hai bạn đã là bạn bè", 409);
            db.Set<Friendship>().Remove(f);
            await db.SaveChangesAsync(ct);
            return true;
        }, ct);
        if (removed) await ChangedAsync(me, other, ct);
    }

    /// <summary>Hủy kết bạn. Chỉ xoá quan hệ bạn bè (không đụng bản ghi chặn, giữ lịch sử chat/ảnh). Không còn là bạn → coi như xong.</summary>
    public async Task UnfriendAsync(Guid me, Guid other, CancellationToken ct)
    {
        var removed = await lookup.InPairLockAsync(me, other, async () =>
        {
            var f = await db.Set<Friendship>().FirstOrDefaultAsync(x => x.Status == FriendshipStatus.Accepted &&
                ((x.RequesterId == me && x.AddresseeId == other) || (x.RequesterId == other && x.AddresseeId == me)), ct);
            if (f is null) return false;
            db.Set<Friendship>().Remove(f);
            await db.SaveChangesAsync(ct);
            return true;
        }, ct);
        if (removed)
        {
            await ChangedAsync(me, other, ct);
            await LiveShareService.OnRelationshipLostAsync(db, realtime, me, other, blocked: false, ct); // Map V6: hết là bạn → mất phiên "bạn bè chọn riêng"
        }
    }

    /// <summary>Báo cả hai phía tải lại quan hệ (chỉ mang mã người kia, không mang trạng thái).</summary>
    private async Task ChangedAsync(Guid me, Guid other, CancellationToken ct)
    {
        await realtime.ToUsersAsync([me], "RelationshipChanged", new { userId = other }, ct);
        await realtime.ToUsersAsync([other], "RelationshipChanged", new { userId = me }, ct);
    }

    // ================================================================ Cặp đôi (xác nhận hai chiều)

    private Task<Friendship?> FriendshipAsync(Guid me, Guid other, CancellationToken ct)
        => db.Set<Friendship>().FirstOrDefaultAsync(x => x.Status == FriendshipStatus.Accepted &&
            ((x.RequesterId == me && x.AddresseeId == other) || (x.RequesterId == other && x.AddresseeId == me)), ct);

    private Task<bool> HasPartnerAsync(Guid user, CancellationToken ct)
        => db.Set<Friendship>().AnyAsync(x => x.CoupleStatus == CoupleStatus.Accepted && (x.RequesterId == user || x.AddresseeId == user), ct);

    /// <summary>Người yêu hiện tại + lời mời đến / đã gửi.</summary>
    public async Task<CoupleState> GetCoupleAsync(Guid me, CancellationToken ct)
    {
        var rows = await db.Set<Friendship>().AsNoTracking()
            .Where(x => x.Status == FriendshipStatus.Accepted && x.CoupleStatus != null && (x.RequesterId == me || x.AddresseeId == me))
            .Where(x => db.Set<User>().Any(u => u.Id == (x.RequesterId == me ? x.AddresseeId : x.RequesterId))) // bỏ người đã xoá tài khoản
            .ToListAsync(ct);
        Guid Other(Friendship f) => f.RequesterId == me ? f.AddresseeId : f.RequesterId;
        var users = await lookup.UsersAsync(rows.Select(Other), ct);
        var accepted = rows.FirstOrDefault(r => r.CoupleStatus == CoupleStatus.Accepted);
        var incoming = rows.Where(r => r.CoupleStatus == CoupleStatus.Pending && r.CoupleRequesterId != me)
            .Select(r => new CoupleRequestItem(r.Id, users[Other(r)], r.UpdatedAt)).ToList();
        var outgoing = rows.Where(r => r.CoupleStatus == CoupleStatus.Pending && r.CoupleRequesterId == me)
            .Select(r => new CoupleRequestItem(r.Id, users[Other(r)], r.UpdatedAt)).FirstOrDefault();
        return new CoupleState(accepted is null ? null : users[Other(accepted)], accepted?.CoupleSince, incoming, outgoing);
    }

    /// <summary>Mời một người bạn làm người yêu. Nếu người đó đã mời mình trước → xác nhận luôn.</summary>
    public async Task RequestCoupleAsync(Guid me, Guid other, CancellationToken ct)
    {
        var f = await FriendshipAsync(me, other, ct) ?? throw new AppException(ErrorCodes.Conflict, "Hai bạn cần là bạn bè trước", 409);
        if (f.CoupleStatus == CoupleStatus.Accepted) return;
        if (f.CoupleStatus == CoupleStatus.Pending && f.CoupleRequesterId == other) { await AcceptCoupleAsync(me, other, ct); return; }
        if (await HasPartnerAsync(me, ct)) throw new AppException(ErrorCodes.Conflict, "Bạn đang có người yêu rồi", 409);
        if (await HasPartnerAsync(other, ct)) throw new AppException(ErrorCodes.Conflict, "Người này đang có người yêu", 409);

        // Chỉ giữ một lời mời đang chờ do mình gửi
        var mine = await db.Set<Friendship>().Where(x => x.CoupleStatus == CoupleStatus.Pending && x.CoupleRequesterId == me && x.Id != f.Id).ToListAsync(ct);
        foreach (var m in mine) { m.CoupleStatus = null; m.CoupleRequesterId = null; }

        f.CoupleStatus = CoupleStatus.Pending;
        f.CoupleRequesterId = me;
        await db.SaveChangesAsync(ct);
        var meUser = await lookup.UserAsync(me, ct);
        await notifications.NotifyAsync(other, NotificationType.CoupleRequest, me, "Lời mời làm người yêu ❤️",
            $"{meUser.DisplayName} muốn xác nhận hai bạn là người yêu", new { userId = me }, ct);
    }

    public async Task AcceptCoupleAsync(Guid me, Guid other, CancellationToken ct)
    {
        var f = await FriendshipAsync(me, other, ct) ?? throw AppException.NotFound();
        if (f.CoupleStatus != CoupleStatus.Pending || f.CoupleRequesterId != other) throw AppException.NotFound("Không có lời mời nào");
        if (await HasPartnerAsync(me, ct) || await HasPartnerAsync(other, ct))
            throw new AppException(ErrorCodes.Conflict, "Một trong hai người đang có người yêu", 409);

        f.CoupleStatus = CoupleStatus.Accepted;
        f.CoupleSince = DateTimeOffset.UtcNow;
        // Đã thành đôi → huỷ các lời mời đang chờ khác của cả hai
        var others = await db.Set<Friendship>().Where(x => x.Id != f.Id && x.CoupleStatus == CoupleStatus.Pending &&
            (x.RequesterId == me || x.AddresseeId == me || x.RequesterId == other || x.AddresseeId == other)).ToListAsync(ct);
        foreach (var o in others) { o.CoupleStatus = null; o.CoupleRequesterId = null; }
        await db.SaveChangesAsync(ct);
        var meUser = await lookup.UserAsync(me, ct);
        await notifications.NotifyAsync(other, NotificationType.CoupleAccepted, me, "Đã xác nhận người yêu ❤️",
            $"{meUser.DisplayName} đã đồng ý, hai bạn chính thức là một đôi", new { userId = me }, ct);
    }

    /// <summary>Từ chối / huỷ lời mời / kết thúc cặp đôi.</summary>
    public async Task EndCoupleAsync(Guid me, Guid other, CancellationToken ct)
    {
        var f = await FriendshipAsync(me, other, ct) ?? throw AppException.NotFound();
        if (f.CoupleStatus is null) return;
        var wasCouple = f.CoupleStatus == CoupleStatus.Accepted;
        var declined = f.CoupleStatus == CoupleStatus.Pending && f.CoupleRequesterId == other;
        f.CoupleStatus = null;
        f.CoupleRequesterId = null;
        f.CoupleSince = null;
        await db.SaveChangesAsync(ct);
        if (wasCouple || declined)
        {
            var meUser = await lookup.UserAsync(me, ct);
            await notifications.NotifyAsync(other, NotificationType.CoupleEnded, me,
                wasCouple ? "Đã huỷ liên kết người yêu" : "Lời mời người yêu bị từ chối",
                wasCouple ? $"{meUser.DisplayName} đã huỷ liên kết người yêu" : $"{meUser.DisplayName} đã từ chối lời mời", new { userId = me }, ct);
        }
    }
}
