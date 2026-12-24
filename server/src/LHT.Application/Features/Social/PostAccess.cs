using LHT.Application.Abstractions;
using LHT.Domain.Entities;
using LHT.Domain.Enums;
using Microsoft.EntityFrameworkCore;

namespace LHT.Application.Features.Social;

/// <summary>Quyền xem bài viết — một nơi duy nhất cho bài viết và check-in gắn bài (Map V5).</summary>
internal static class PostAccess
{
    /// <summary>
    /// Quyền xem một bài: tác giả; hoặc bạn bè hiện tại (không chặn nhau) với bài "Bạn bè" / bài "Chọn người" có tên mình.
    /// Hủy kết bạn hay chặn → mất quyền xem kể cả khi còn trong danh sách "Chọn người" cũ.
    /// </summary>
    public static async Task<bool> CanViewAsync(IAppDbContext db, SocialLookup lookup, Guid me, Post post, CancellationToken ct)
    {
        if (post.AuthorId == me) return true;
        if (post.Visibility is not (PostVisibility.Friends or PostVisibility.Custom)) return false;
        if (!await lookup.AreFriendsAsync(me, post.AuthorId, ct) || await lookup.IsBlockedEitherWayAsync(me, post.AuthorId, ct)) return false;
        return post.Visibility == PostVisibility.Friends || await db.Set<PostAudience>().AnyAsync(a => a.PostId == post.Id && a.ViewerUserId == me, ct);
    }

    /// <summary>Người đang được xem bài (trừ tác giả): bạn bè không chặn nhau, lọc thêm danh sách "Chọn người".</summary>
    public static async Task<List<Guid>> ViewersAsync(IAppDbContext db, SocialLookup lookup, Post post, CancellationToken ct)
    {
        if (post.Visibility is not (PostVisibility.Friends or PostVisibility.Custom)) return [];
        var blocked = await lookup.BlockedIdsAsync(post.AuthorId, ct);
        var friends = (await lookup.FriendIdsAsync(post.AuthorId, ct)).Except(blocked).ToList();
        if (post.Visibility == PostVisibility.Friends) return friends;
        var audience = await db.Set<PostAudience>().AsNoTracking().Where(a => a.PostId == post.Id).Select(a => a.ViewerUserId).ToListAsync(ct);
        return friends.Intersect(audience).ToList();
    }
}
