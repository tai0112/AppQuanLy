using LHT.Application.Abstractions;
using LHT.Domain.Entities;
using LHT.Domain.Enums;
using Microsoft.EntityFrameworkCore;

namespace LHT.Application.Features.Social;

/// <summary>Hàm dùng chung: tra cứu thông tin người dùng, danh sách bạn bè.</summary>
public class SocialLookup(IAppDbContext db, IRealtimeNotifier realtime)
{
    public async Task<Dictionary<Guid, UserSummary>> UsersAsync(IEnumerable<Guid> ids, CancellationToken ct)
    {
        var list = ids.Distinct().ToList();
        if (list.Count == 0) return [];
        // Gồm cả người dùng đã xoá (mềm): bạn bè, tin nhắn, bài viết, lịch chung của họ vẫn còn nên phải tra được,
        // nhưng chỉ hiện "Người dùng đã xoá", không ảnh, không trạng thái trực tuyến.
        var rows = await db.Set<User>().IgnoreQueryFilters().AsNoTracking().Where(u => list.Contains(u.Id))
            .Select(u => new { u.Id, u.Username, u.DisplayName, u.AvatarFileId, u.LastSeenAt, u.DeletedAt })
            .ToListAsync(ct);
        return rows.ToDictionary(
            u => u.Id,
            u => u.DeletedAt is null
                ? new UserSummary(u.Id, u.Username, u.DisplayName, u.AvatarFileId, realtime.IsOnline(u.Id), u.LastSeenAt)
                : new UserSummary(u.Id, "?", "Người dùng đã xoá", null, false));
    }

    public async Task<UserSummary> UserAsync(Guid id, CancellationToken ct)
        => (await UsersAsync([id], ct)).GetValueOrDefault(id) ?? new UserSummary(id, "?", "Người dùng", null, false);

    public Task TouchLastSeenAsync(Guid userId, CancellationToken ct)
        => db.Set<User>().Where(u => u.Id == userId)
            .ExecuteUpdateAsync(s => s.SetProperty(u => u.LastSeenAt, DateTimeOffset.UtcNow), ct);

    /// <summary>Người mình chặn + người chặn mình (ẩn nội dung hai chiều).</summary>
    public Task<List<Guid>> BlockedIdsAsync(Guid userId, CancellationToken ct)
        => db.Set<Friendship>().AsNoTracking()
            .Where(f => f.Status == FriendshipStatus.Blocked && (f.RequesterId == userId || f.AddresseeId == userId))
            .Select(f => f.RequesterId == userId ? f.AddresseeId : f.RequesterId)
            .ToListAsync(ct);

    /// <summary>
    /// Hai người có chặn nhau (bất kỳ chiều nào) không. Dùng để kiểm tra NGAY trước khi ghi (kết bạn, nhắn trực tiếp,
    /// cảm xúc, bình luận, gắn thẻ, thông báo) — không tiết lộ ai chặn ai cho phía bị chặn.
    /// </summary>
    public Task<bool> IsBlockedEitherWayAsync(Guid a, Guid b, CancellationToken ct = default)
        => a == b ? Task.FromResult(false) : db.Set<Friendship>().AnyAsync(f => f.Status == FriendshipStatus.Blocked &&
            ((f.RequesterId == a && f.AddresseeId == b) || (f.RequesterId == b && f.AddresseeId == a)), ct);

    /// <summary>Khoá tuần tự cho một cặp người dùng (không phụ thuộc thứ tự) trong transaction hiện tại: kết bạn / chấp nhận / chặn không chạy chéo nhau.</summary>
    public Task LockPairAsync(Guid a, Guid b, CancellationToken ct)
    {
        var (x, y) = a.CompareTo(b) <= 0 ? (a, b) : (b, a);
        return db.AcquireAppLockAsync($"pair:{x:N}:{y:N}", ct);
    }

    /// <summary>
    /// Chạy [body] trong một transaction đã giữ khoá cặp (a, b). Mọi thay đổi quan hệ giữa hai người (mời, chấp nhận, thu hồi,
    /// hủy kết bạn, chặn) đi qua đây nên không thể chạy chéo: trạng thái commit sau cùng luôn hợp lệ.
    /// </summary>
    public async Task<T> InPairLockAsync<T>(Guid a, Guid b, Func<Task<T>> body, CancellationToken ct)
    {
        if (!db.IsRelationalDatabase) return await body();
        var strategy = db.Database.CreateExecutionStrategy();
        return await strategy.ExecuteAsync(async () =>
        {
            db.ChangeTracker.Clear();
            await using var tx = await db.Database.BeginTransactionAsync(ct);
            await LockPairAsync(a, b, ct);
            var r = await body();
            await tx.CommitAsync(ct);
            return r;
        });
    }

    /// <summary>Bạn bè còn hoạt động (bỏ người đã xoá tài khoản: bảng người dùng lọc sẵn bản ghi đã xoá mềm).</summary>
    public Task<List<Guid>> FriendIdsAsync(Guid userId, CancellationToken ct)
        => db.Set<Friendship>().AsNoTracking()
            .Where(f => f.Status == FriendshipStatus.Accepted && (f.RequesterId == userId || f.AddresseeId == userId))
            .Select(f => f.RequesterId == userId ? f.AddresseeId : f.RequesterId)
            .Where(id => db.Set<User>().Any(u => u.Id == id))
            .ToListAsync(ct);

    public Task<bool> AreFriendsAsync(Guid a, Guid b, CancellationToken ct)
        => db.Set<Friendship>().AnyAsync(f => f.Status == FriendshipStatus.Accepted &&
            ((f.RequesterId == a && f.AddresseeId == b) || (f.RequesterId == b && f.AddresseeId == a)), ct);
}
