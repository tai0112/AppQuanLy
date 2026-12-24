using System.Globalization;
using System.Text.Json;
using LHT.Application.Abstractions;
using LHT.Application.Common;
using LHT.Domain.Entities;
using LHT.Domain.Enums;
using Microsoft.EntityFrameworkCore;

namespace LHT.Application.Features.Social;

public class PostService(IAppDbContext db, SocialLookup lookup, NotificationService notifications, IRealtimeNotifier realtime, PostStreakService streaks,
    Microsoft.Extensions.Options.IOptionsMonitor<ContentLimitOptions>? contentLimits = null)
{
    private ContentLimitOptions Limits => ContentRules.Current(contentLimits);

    /// <summary>Bảng tin: bài của mình + bài bạn bè mình được phép xem (bỏ người chặn / bị chặn).</summary>
    public Task<CursorPage<PostDto>> FeedAsync(Guid me, DateTimeOffset? before, int limit, CancellationToken ct) => FeedAsync(me, before, null, limit, ct);

    /// <param name="cursor">Con trỏ ổn định (NextKey của trang trước) — ưu tiên hơn <paramref name="before"/>; sai định dạng → dùng before.</param>
    public async Task<CursorPage<PostDto>> FeedAsync(Guid me, DateTimeOffset? before, string? cursor, int limit, CancellationToken ct)
    {
        var blocked = await lookup.BlockedIdsAsync(me, ct);
        var friends = (await lookup.FriendIdsAsync(me, ct)).Except(blocked).ToList();
        var q = db.Set<Post>().AsNoTracking().Where(p =>
            !db.Set<Report>().Any(r => r.ReporterId == me && r.TargetType == ReportTarget.Post && r.TargetId == p.Id)).Where(p =>
            p.AuthorId == me ||
            (friends.Contains(p.AuthorId) && (p.Visibility == PostVisibility.Friends ||
                (p.Visibility == PostVisibility.Custom && db.Set<PostAudience>().Any(a => a.PostId == p.Id && a.ViewerUserId == me)))));
        return await PageAsync(me, q, before, cursor, limit, ct);
    }

    public Task<CursorPage<PostDto>> ByUserAsync(Guid me, Guid userId, DateTimeOffset? before, int limit, CancellationToken ct)
        => ByUserAsync(me, userId, before, null, limit, ct);

    public async Task<CursorPage<PostDto>> ByUserAsync(Guid me, Guid userId, DateTimeOffset? before, string? cursor, int limit, CancellationToken ct)
    {
        var isFriend = userId == me || (await lookup.AreFriendsAsync(me, userId, ct) && !await lookup.IsBlockedEitherWayAsync(me, userId, ct));
        var q = db.Set<Post>().AsNoTracking().Where(p => p.AuthorId == userId && (userId == me ||
            (isFriend && (p.Visibility == PostVisibility.Friends ||
                (p.Visibility == PostVisibility.Custom && db.Set<PostAudience>().Any(a => a.PostId == p.Id && a.ViewerUserId == me))))));
        return await PageAsync(me, q, before, cursor, limit, ct);
    }

    /// <summary>Một bài viết (mở từ thông báo); áp dụng cùng quyền xem như bảng tin.</summary>
    public async Task<PostDto> GetAsync(Guid me, Guid id, CancellationToken ct)
    {
        var p = await db.Set<Post>().AsNoTracking().FirstOrDefaultAsync(x => x.Id == id, ct)
            ?? throw AppException.NotFound("Bài viết không còn tồn tại");
        if (!await CanViewAsync(me, p, ct)) throw AppException.NotFound("Bài viết không còn tồn tại");
        return (await MapAsync(me, [p], ct))[0];
    }

    /// <summary>
    /// Đăng bài. Idempotent theo Id do client sinh: gửi lại (retry sau timeout, hàng đợi offline) trả về đúng bài đã tạo, không tạo bài trùng.
    /// </summary>
    public async Task<PostDto> CreateAsync(Guid me, CreatePostRequest req, CancellationToken ct)
    {
        if (req.Id == Guid.Empty) throw AppException.Validation(new { id = "Bắt buộc" });
        // Trần đầu vào (không truy vấn) TRƯỚC mọi thao tác CSDL — cùng quy tắc với sửa bài.
        var input = CheckInput(req.Content, req.AudienceIds, req.TagIds, req.PhotoFileIds, req.Location, req.Feeling);
        var existing = await db.Set<Post>().AsNoTracking().IgnoreQueryFilters().FirstOrDefaultAsync(p => p.Id == req.Id, ct);
        if (existing is not null) return await ExistingAsync(me, existing, ct);
        var photoIds = await CheckPhotosAsync(me, input.Photos, [], ct);
        await CheckLinksAsync(me, req.EventId, req.JarId, ct);

        var blocked = await lookup.BlockedIdsAsync(me, ct);
        var friends = (await lookup.FriendIdsAsync(me, ct)).Except(blocked).ToList();
        var post = new Post
        {
            Id = req.Id, AuthorId = me, Content = input.Content, Visibility = req.Visibility,
            EventId = req.EventId, JarId = req.JarId, Location = input.Location, Feeling = input.Feeling,
        };
        db.Set<Post>().Add(post);

        var audience = req.Visibility == PostVisibility.Custom ? (req.AudienceIds ?? []).Where(friends.Contains).Distinct().ToList() : [];
        foreach (var a in audience)
            db.Set<PostAudience>().Add(new PostAudience { Id = Guid.CreateVersion7(), PostId = post.Id, ViewerUserId = a });
        // Chỉ gắn thẻ bạn bè hiện tại, không chặn nhau.
        var tags = (req.TagIds ?? []).Where(friends.Contains).Distinct().ToList();
        foreach (var t in tags)
            db.Set<PostTag>().Add(new PostTag { Id = Guid.CreateVersion7(), PostId = post.Id, TaggedUserId = t });

        var order = 0;
        foreach (var fid in photoIds)
            db.Set<Attachment>().Add(new Attachment
            {
                Id = Guid.CreateVersion7(), UserId = me, OwnerType = AttachmentOwnerType.Post, OwnerId = post.Id, FileId = fid, SortOrder = order++,
            });
        try
        {
            await db.SaveChangesAsync(ct);
        }
        catch (DbUpdateException)
        {
            // Hai request cùng Id chạy song song (retry) → bản kia đã ghi trước: trả về bài đó, không báo lỗi / không tạo trùng.
            db.ChangeTracker.Clear();
            var again = await db.Set<Post>().AsNoTracking().IgnoreQueryFilters().FirstOrDefaultAsync(p => p.Id == req.Id, ct);
            if (again is null) throw;
            return await ExistingAsync(me, again, ct);
        }

        var dto = (await MapAsync(me, [post], ct))[0];
        // Chuỗi đăng bài: chỉ bài MỚI được lưu (gửi lại cùng Id ở nhánh trên không tính thêm); ngày theo giờ máy chủ ghi nhận
        await streaks.RefreshAfterPostChangeAsync(me, ct);
        var viewers = post.Visibility switch
        {
            PostVisibility.Friends => friends,
            PostVisibility.Custom => audience,
            _ => [],
        };
        await realtime.ToUsersAsync(viewers, "PostCreated", dto, ct);
        foreach (var t in tags)
            await notifications.NotifyAsync(t, NotificationType.Tagged, me, "Bạn được gắn thẻ",
                $"{dto.Author.DisplayName} đã gắn thẻ bạn trong một bài viết", new { postId = post.Id }, ct);
        return dto;
    }

    private async Task<PostDto> ExistingAsync(Guid me, Post existing, CancellationToken ct)
    {
        // Trùng Id với bài của người khác / bài đã xoá: không trả nội dung của họ.
        if (existing.AuthorId != me || existing.DeletedAt is not null)
            throw new AppException(ErrorCodes.Conflict, "Bài viết đã tồn tại", 409);
        return (await MapAsync(me, [existing], ct))[0];
    }

    /// <summary>
    /// Sửa bài đã đăng (chỉ tác giả): nội dung, ảnh (thêm / bỏ / đổi thứ tự), quyền xem, người xem, gắn thẻ, địa điểm, cảm xúc.
    /// Cảm xúc / bình luận giữ nguyên. Chỉ gắn thẻ / cho xem bạn bè hiện tại; chỉ người MỚI được gắn thẻ nhận thông báo.
    /// </summary>
    public async Task<PostDto> UpdateAsync(Guid me, Guid postId, UpdatePostRequest req, CancellationToken ct)
    {
        // Cùng kiểm tra với đăng bài; mọi kiểm tra chạy TRƯỚC khi đổi bất cứ gì → lỗi thì bài và ảnh cũ giữ nguyên.
        var input = CheckInput(req.Content, req.AudienceIds, req.TagIds, req.PhotoFileIds, req.Location, req.Feeling);
        var post = await db.Set<Post>().FirstOrDefaultAsync(p => p.Id == postId, ct) ?? throw AppException.NotFound("Bài viết không còn tồn tại");
        if (post.AuthorId != me) throw AppException.Forbidden();
        var oldPhotos = await db.Set<Attachment>().Where(a => a.OwnerType == AttachmentOwnerType.Post && a.OwnerId == postId).ToListAsync(ct);
        var keep = await CheckPhotosAsync(me, input.Photos, oldPhotos.Select(o => o.FileId).ToHashSet(), ct);

        var blocked = await lookup.BlockedIdsAsync(me, ct);
        var friends = (await lookup.FriendIdsAsync(me, ct)).Except(blocked).ToList();
        var oldVisibility = post.Visibility;
        post.Content = input.Content;
        post.Visibility = req.Visibility;
        post.Location = input.Location;
        post.Feeling = input.Feeling;

        // Người xem (bài "chọn người"): so khác biệt — giữ dòng còn dùng, bỏ dòng thừa, thêm dòng mới.
        var audience = req.Visibility == PostVisibility.Custom ? (req.AudienceIds ?? []).Where(friends.Contains).Distinct().ToList() : [];
        var oldAudience = await db.Set<PostAudience>().Where(a => a.PostId == postId).ToListAsync(ct);
        db.Set<PostAudience>().RemoveRange(oldAudience.Where(a => !audience.Contains(a.ViewerUserId)));
        foreach (var a in audience.Except(oldAudience.Select(x => x.ViewerUserId)))
            db.Set<PostAudience>().Add(new PostAudience { Id = Guid.CreateVersion7(), PostId = postId, ViewerUserId = a });

        // Gắn thẻ: người đã gắn mà vẫn còn trong danh sách thì giữ (kể cả không còn là bạn), người mới phải là bạn hiện tại.
        var oldTags = await db.Set<PostTag>().Where(t => t.PostId == postId).ToListAsync(ct);
        var wanted = (req.TagIds ?? []).Distinct().ToList();
        db.Set<PostTag>().RemoveRange(oldTags.Where(t => !wanted.Contains(t.TaggedUserId)));
        var newTags = wanted.Except(oldTags.Select(t => t.TaggedUserId)).Where(friends.Contains).ToList();
        foreach (var t in newTags)
            db.Set<PostTag>().Add(new PostTag { Id = Guid.CreateVersion7(), PostId = postId, TaggedUserId = t });

        // Ảnh: đã kiểm tra ở trên (ảnh của mình / đang gắn bài này, còn hiệu lực, tổng byte); ảnh cũ bị bỏ thì gỡ khỏi bài
        // (file vẫn còn trong kho), thứ tự theo danh sách gửi lên.
        db.Set<Attachment>().RemoveRange(oldPhotos.Where(o => !keep.Contains(o.FileId)));
        var order = 0;
        foreach (var fid in keep)
        {
            var existing = oldPhotos.FirstOrDefault(o => o.FileId == fid);
            if (existing is not null) existing.SortOrder = order++;
            else
                db.Set<Attachment>().Add(new Attachment
                {
                    Id = Guid.CreateVersion7(), UserId = me, OwnerType = AttachmentOwnerType.Post, OwnerId = postId, FileId = fid, SortOrder = order++,
                });
        }
        // Gửi lại đúng nội dung đã lưu (retry / hàng đợi đồng bộ): không ghi, không phát realtime / thông báo lần nữa.
        var changed = db.ChangeTracker.HasChanges();
        if (changed) await db.SaveChangesAsync(ct);

        var dto = (await MapAsync(me, [post], ct))[0];
        if (!changed) return dto;
        // Chuỗi đăng bài được tính lại từ bảng bài viết (idempotent), chỉ sau khi ghi thành công
        await streaks.RefreshAfterPostChangeAsync(me, ct);
        var viewers = post.Visibility switch
        {
            PostVisibility.Friends => friends,
            PostVisibility.Custom => audience,
            _ => [],
        };
        // Người đang xem bài cập nhật ngay; bản gửi cho người khác không kèm danh sách người xem.
        await realtime.ToUsersAsync(viewers, "PostUpdated", dto with { AudienceIds = null }, ct);
        // Map V5: người vừa mất quyền xem bài → check-in biến mất ngay ở màn đang mở (quyền có thể được mở lại nên không phải thu hồi hẳn)
        if (dto.CheckIn is { } checkIn)
            await CheckInHiddenAsync(Viewers(oldVisibility, friends, oldAudience).Except(viewers).ToList(), checkIn.Id, postId, accessLost: true, ct);
        foreach (var t in newTags)
            await notifications.NotifyAsync(t, NotificationType.Tagged, me, "Bạn được gắn thẻ",
                $"{dto.Author.DisplayName} đã gắn thẻ bạn trong một bài viết", new { postId = post.Id }, ct);
        return dto;
    }

    public async Task DeleteAsync(Guid me, Guid postId, CancellationToken ct)
    {
        var post = await db.Set<Post>().FirstOrDefaultAsync(p => p.Id == postId, ct) ?? throw AppException.NotFound();
        if (post.AuthorId != me) throw AppException.Forbidden();
        var friends = (await lookup.FriendIdsAsync(me, ct)).Except(await lookup.BlockedIdsAsync(me, ct)).ToList();
        var viewers = Viewers(post.Visibility, friends, await db.Set<PostAudience>().AsNoTracking().Where(a => a.PostId == postId).ToListAsync(ct));
        db.Set<Post>().Remove(post);
        // Map V5: check-in gắn bài bị gỡ cùng bài (người xem mất ngay, kể cả khi tải lại / kết nối lại)
        var checkIns = await db.Set<SharedPlace>().Where(x => x.PostId == postId).ToListAsync(ct);
        db.Set<SharedPlace>().RemoveRange(checkIns);
        await db.SaveChangesAsync(ct);
        await streaks.RefreshAfterPostChangeAsync(me, ct);
        foreach (var c in checkIns) await CheckInHiddenAsync(viewers, c.Id, postId, accessLost: false, ct);
    }

    private static List<Guid> Viewers(PostVisibility visibility, List<Guid> friends, List<PostAudience> audience) => visibility switch
    {
        PostVisibility.Friends => friends,
        PostVisibility.Custom => audience.Select(a => a.ViewerUserId).Where(friends.Contains).ToList(),
        _ => [],
    };

    /// <summary>Báo check-in không còn xem được: chỉ mã, không tên / toạ độ. Lỗi SignalR không làm hỏng thao tác đã ghi.</summary>
    private async Task CheckInHiddenAsync(List<Guid> users, Guid id, Guid postId, bool accessLost, CancellationToken ct)
    {
        if (users.Count == 0) return;
        try
        {
            await realtime.ToUsersChatAsync(users, "SharedPlaceRemoved",
                new { id, kind = SharedPlaceKind.CheckIn, conversationId = (Guid?)null, postId, messageId = (Guid?)null, accessLost }, ct);
        }
        catch
        {
            // Client tải lại qua API (kiểm quyền) khi kết nối lại.
        }
    }

    /// <summary>
    /// Đặt / đổi / bỏ cảm xúc của mình trên một bài. Idempotent (gửi lại cùng trạng thái = không đổi gì, không thông báo lại);
    /// tuần tự theo bài bằng khoá ứng dụng trong transaction, tổng được đếm lại từ bảng cảm xúc nên không lệch / không âm.
    /// Quyền xem và chặn được kiểm tra lại ngay trước khi ghi (chống race chặn ↔ thả cảm xúc).
    /// </summary>
    public async Task<PostDto> ReactAsync(Guid me, Guid postId, ReactionKind? kind, CancellationToken ct)
    {
        if (kind is not null && !Enum.IsDefined(kind.Value)) throw AppException.Validation(new { kind = "Loại cảm xúc không hợp lệ" });
        var post = await db.Set<Post>().AsNoTracking().FirstOrDefaultAsync(p => p.Id == postId, ct) ?? throw AppException.NotFound();
        if (!await CanViewAsync(me, post, ct)) throw AppException.NotFound();

        var (changed, isNew) = (false, false);
        if (db.IsRelationalDatabase)
        {
            var strategy = db.Database.CreateExecutionStrategy();
            await strategy.ExecuteAsync(async () =>
            {
                db.ChangeTracker.Clear();
                await using var tx = await db.Database.BeginTransactionAsync(ct);
                if (post.AuthorId != me) await lookup.LockPairAsync(me, post.AuthorId, ct);
                await db.AcquireAppLockAsync($"react:{postId:N}", ct);
                (changed, isNew) = await ApplyReactionAsync(me, postId, kind, ct);
                await tx.CommitAsync(ct);
            });
        }
        else (changed, isNew) = await ApplyReactionAsync(me, postId, kind, ct);

        var fresh = await db.Set<Post>().AsNoTracking().FirstAsync(p => p.Id == postId, ct);
        var dto = (await MapAsync(me, [fresh], ct))[0];
        if (!changed) return dto;

        if (isNew && post.AuthorId != me)
        {
            // Mỗi người chỉ tạo MỘT thông báo cảm xúc cho một bài: bỏ / thả lại nhiều lần không gửi lại.
            var payload = JsonSerializer.Serialize(new { postId }, JsonSerializerOptions.Web);
            var notified = await db.Set<Notification>().AnyAsync(n => n.UserId == post.AuthorId && n.Type == NotificationType.NewReaction &&
                n.ActorUserId == me && n.PayloadJson == payload, ct);
            if (!notified)
            {
                var meUser = await lookup.UserAsync(me, ct);
                await notifications.NotifyAsync(post.AuthorId, NotificationType.NewReaction, me, "Cảm xúc mới",
                    $"{meUser.DisplayName} đã bày tỏ cảm xúc về bài viết của bạn", new { postId }, ct);
            }
        }
        await BroadcastReactionsAsync(me, fresh, dto, ct);
        return dto;
    }

    /// <returns>(có thay đổi, là cảm xúc mới).</returns>
    private async Task<(bool, bool)> ApplyReactionAsync(Guid me, Guid postId, ReactionKind? kind, CancellationToken ct)
    {
        // Kiểm tra lại tại thời điểm ghi: bài còn, còn quyền xem, chưa chặn nhau.
        var post = await db.Set<Post>().AsNoTracking().FirstOrDefaultAsync(p => p.Id == postId, ct) ?? throw AppException.NotFound();
        if (!await CanViewAsync(me, post, ct)) throw AppException.NotFound();

        var r = await db.Set<Reaction>().FirstOrDefaultAsync(x => x.TargetType == ReactionTarget.Post && x.TargetId == postId && x.ReactorUserId == me, ct);
        bool changed = false, isNew = false;
        if (kind is null)
        {
            if (r is not null) { db.Set<Reaction>().Remove(r); changed = true; }
        }
        else if (r is null)
        {
            db.Set<Reaction>().Add(new Reaction { Id = Guid.CreateVersion7(), TargetType = ReactionTarget.Post, TargetId = postId, ReactorUserId = me, Kind = kind.Value });
            changed = isNew = true;
        }
        else if (r.Kind != kind.Value)
        {
            r.Kind = kind.Value;
            changed = true;
        }
        if (!changed) return (false, false);
        await db.SaveChangesAsync(ct);
        // Đếm lại từ nguồn chuẩn (tự sửa lệch cũ nếu có), không cộng/trừ dồn.
        var now = DateTimeOffset.UtcNow;
        await db.Set<Post>().Where(p => p.Id == postId).ExecuteUpdateAsync(s => s
            .SetProperty(p => p.ReactionCount, p => db.Set<Reaction>().Count(x => x.TargetType == ReactionTarget.Post && x.TargetId == p.Id))
            .SetProperty(p => p.UpdatedAt, now), ct);
        return (true, isNew);
    }

    /// <summary>
    /// Đẩy số cảm xúc mới tới người đang được xem bài. Người xem khác KHÔNG nhận cảm xúc của người thao tác (myReaction);
    /// chỉ các máy của chính người thao tác nhận myReaction của mình.
    /// </summary>
    private async Task BroadcastReactionsAsync(Guid me, Post post, PostDto dto, CancellationToken ct)
    {
        var breakdown = dto.ReactionBreakdown ?? [];
        var viewers = new HashSet<Guid> { post.AuthorId };
        if (post.Visibility != PostVisibility.Private)
        {
            var blocked = await lookup.BlockedIdsAsync(post.AuthorId, ct);
            var friends = (await lookup.FriendIdsAsync(post.AuthorId, ct)).Except(blocked);
            if (post.Visibility == PostVisibility.Custom)
            {
                var audience = await db.Set<PostAudience>().AsNoTracking().Where(a => a.PostId == post.Id).Select(a => a.ViewerUserId).ToListAsync(ct);
                friends = friends.Intersect(audience);
            }
            viewers.UnionWith(friends);
        }
        viewers.Remove(me);
        if (viewers.Count > 0)
            await realtime.ToUsersAsync(viewers, "PostReactions", new { postId = post.Id, reactionCount = dto.ReactionCount, reactionBreakdown = breakdown }, ct);
        await realtime.ToUsersAsync([me], "PostReactions",
            new { postId = post.Id, reactionCount = dto.ReactionCount, reactionBreakdown = breakdown, myReaction = dto.MyReaction, self = true }, ct);
    }

    /// <summary>
    /// Danh sách người đã bày tỏ cảm xúc (phân trang theo con trỏ ổn định: thời điểm giảm dần + Id), lọc theo loại.
    /// Chỉ người xem được bài mới gọi được; ẩn người mình chặn / chặn mình.
    /// </summary>
    public async Task<CursorPage<ReactorItem>> ReactorsAsync(Guid me, Guid postId, ReactionKind? kind, string? cursor, int limit, CancellationToken ct)
    {
        if (kind is not null && !Enum.IsDefined(kind.Value)) throw AppException.Validation(new { kind = "Loại cảm xúc không hợp lệ" });
        var post = await db.Set<Post>().AsNoTracking().FirstOrDefaultAsync(p => p.Id == postId, ct) ?? throw AppException.NotFound();
        if (!await CanViewAsync(me, post, ct)) throw AppException.NotFound();
        limit = Math.Clamp(limit, 1, 50);
        var blocked = await lookup.BlockedIdsAsync(me, ct);

        var q = db.Set<Reaction>().AsNoTracking().Where(r => r.TargetType == ReactionTarget.Post && r.TargetId == postId && !blocked.Contains(r.ReactorUserId));
        if (kind is not null) q = q.Where(r => r.Kind == kind);
        if (TimeIdCursor.TryParse(cursor, out var at, out var lastId))
            q = q.Where(r => r.CreatedAt < at || (r.CreatedAt == at && r.Id.CompareTo(lastId) < 0));
        var rows = await q.OrderByDescending(r => r.CreatedAt).ThenByDescending(r => r.Id).Take(limit)
            .Select(r => new { r.Id, r.ReactorUserId, r.Kind, r.CreatedAt }).ToListAsync(ct);
        var users = await lookup.UsersAsync(rows.Select(r => r.ReactorUserId), ct);
        var next = rows.Count == limit ? TimeIdCursor.Encode(rows[^1].CreatedAt, rows[^1].Id) : null;
        return new CursorPage<ReactorItem>(rows.Where(r => users.ContainsKey(r.ReactorUserId))
            .Select(r => new ReactorItem(users[r.ReactorUserId], r.Kind, r.CreatedAt)).ToList(), next);
    }

    public async Task<List<CommentDto>> CommentsAsync(Guid me, Guid postId, CancellationToken ct)
    {
        await EnsureVisibleAsync(me, postId, ct);
        // Ẩn bình luận của người đã chặn / bị chặn và bình luận mình đã báo cáo
        var blocked = await lookup.BlockedIdsAsync(me, ct);
        var items = await db.Set<Comment>().AsNoTracking()
            .Where(c => c.PostId == postId && !blocked.Contains(c.AuthorId) &&
                !db.Set<Report>().Any(r => r.ReporterId == me && r.TargetType == ReportTarget.Comment && r.TargetId == c.Id))
            .OrderBy(c => c.CreatedAt).ToListAsync(ct);
        var users = await lookup.UsersAsync(items.Select(i => i.AuthorId), ct);
        return items.Select(c => new CommentDto(c.Id, c.PostId, users[c.AuthorId], c.ParentId, c.Content, c.CreatedAt)).ToList();
    }

    /// <summary>Bình luận. Idempotent theo Id client gửi kèm: gửi lại sau lỗi mạng không tạo bình luận / thông báo trùng.</summary>
    public async Task<CommentDto> AddCommentAsync(Guid me, Guid postId, CreateCommentRequest req, CancellationToken ct)
    {
        if (req.Id is { } cid)
        {
            var dup = await db.Set<Comment>().AsNoTracking().IgnoreQueryFilters().FirstOrDefaultAsync(c => c.Id == cid, ct);
            if (dup is not null)
            {
                if (dup.AuthorId != me || dup.PostId != postId || dup.DeletedAt is not null) throw new AppException(ErrorCodes.Conflict, "Bình luận đã tồn tại", 409);
                return new CommentDto(dup.Id, postId, await lookup.UserAsync(me, ct), dup.ParentId, dup.Content, dup.CreatedAt);
            }
        }
        if (string.IsNullOrWhiteSpace(req.Content)) throw AppException.Validation(new { content = "Bình luận trống" });
        var text = req.Content.Trim();
        ContentRules.MaxChars(text, Limits.CommentMaxChars, "content", "Bình luận");
        var post = await EnsureVisibleAsync(me, postId, ct);
        // Trả lời bình luận: bình luận gốc phải thuộc cùng bài (không gắn vào bài khác / bình luận đã xoá)
        if (req.ParentId is { } parentId && !await db.Set<Comment>().AnyAsync(x => x.Id == parentId && x.PostId == postId, ct))
            throw AppException.Validation(new { parentId = "Bình luận được trả lời không thuộc bài viết này" });
        var c = new Comment { Id = req.Id ?? Guid.CreateVersion7(), PostId = postId, AuthorId = me, ParentId = req.ParentId, Content = text };
        db.Set<Comment>().Add(c);
        db.Entry(post).State = EntityState.Unchanged; // đếm bằng câu lệnh nguyên tử bên dưới, không ghi đè số cũ
        try
        {
            await db.SaveChangesAsync(ct);
        }
        catch (DbUpdateException) when (req.Id is not null)
        {
            db.ChangeTracker.Clear();
            var dup = await db.Set<Comment>().AsNoTracking().FirstOrDefaultAsync(x => x.Id == c.Id && x.AuthorId == me, ct);
            if (dup is null) throw;
            return new CommentDto(dup.Id, postId, await lookup.UserAsync(me, ct), dup.ParentId, dup.Content, dup.CreatedAt);
        }
        await db.Set<Post>().Where(p => p.Id == postId).ExecuteUpdateAsync(s => s.SetProperty(p => p.CommentCount, p => p.CommentCount + 1), ct);
        var author = await lookup.UserAsync(me, ct);
        var dto = new CommentDto(c.Id, postId, author, c.ParentId, c.Content, c.CreatedAt);
        await notifications.NotifyAsync(post.AuthorId, NotificationType.NewComment, me, "Bình luận mới",
            $"{author.DisplayName}: {c.Content}", new { postId }, ct);
        return dto;
    }

    private sealed record PostInput(string? Content, List<Guid> Photos, string? Location, string? Feeling);

    /// <summary>
    /// Kiểm tra KHÔNG truy vấn, dùng chung cho đăng / sửa: số phần tử của từng danh sách (TÍNH CẢ Id TRÙNG), độ dài hiển thị của
    /// nội dung / địa điểm / cảm xúc, bài không rỗng. Trả dữ liệu đã chuẩn hoá (trim, ảnh bỏ trùng giữ thứ tự).
    /// </summary>
    private PostInput CheckInput(string? content, List<Guid>? audience, List<Guid>? tags, List<Guid>? photos, string? location, string? feeling)
    {
        var o = Limits;
        ContentRules.MaxItems(photos, o.PostMaxPhotos, "photoFileIds", "Ảnh của bài viết", ErrorCodes.TooManyFiles);
        ContentRules.MaxItems(audience, o.PostMaxAudience, "audienceIds", "Danh sách người xem");
        ContentRules.MaxItems(tags, o.PostMaxTags, "tagIds", "Danh sách gắn thẻ");
        var text = string.IsNullOrWhiteSpace(content) ? null : content.Trim();
        ContentRules.MaxChars(text, o.PostMaxChars, "content", "Bài viết");
        var loc = string.IsNullOrWhiteSpace(location) ? null : location.Trim();
        ContentRules.MaxChars(loc, o.PostLocationMaxChars, "location", "Địa điểm");
        if (loc is { Length: > ContentLimitOptions.LocationColumnLength })
            throw new LimitException(ErrorCodes.ContentTooLong, "Địa điểm quá dài", 422, "location", ContentLimitOptions.LocationColumnLength, "utf16", retryable: false);
        var feel = string.IsNullOrWhiteSpace(feeling) ? null : feeling.Trim();
        ContentRules.MaxChars(feel, o.PostFeelingMaxChars, "feeling", "Cảm xúc");
        if (feel is { Length: > ContentLimitOptions.FeelingColumnLength })
            throw new LimitException(ErrorCodes.ContentTooLong, "Cảm xúc quá dài", 422, "feeling", ContentLimitOptions.FeelingColumnLength, "utf16", retryable: false);
        var ids = (photos ?? []).Distinct().ToList();
        if (ids.Contains(Guid.Empty)) throw new LimitException(ErrorCodes.AttachmentInvalid, "Ảnh không hợp lệ", 422, "photoFileIds", retryable: false);
        if (text is null && ids.Count == 0) throw AppException.Validation(new { content = "Bài viết cần có nội dung hoặc ảnh" });
        return new PostInput(text, ids, loc, feel);
    }

    /// <summary>
    /// Mọi ảnh phải tồn tại (bản ghi tệp còn hiệu lực, là ảnh) và thuộc người gửi — hoặc đang gắn chính bài này (sửa bài).
    /// Ảnh đang tải lên dở (còn giữ chỗ) → 429 UPLOAD_IN_PROGRESS (gửi lại sau); ảnh không tồn tại / của người khác / đã xoá → 422
    /// ATTACHMENT_INVALID cho CẢ bài (không âm thầm bỏ ảnh rồi đăng bài thiếu / rỗng). Tổng byte lấy từ CSDL ≤ PostMaxPhotoBytes.
    /// </summary>
    private async Task<List<Guid>> CheckPhotosAsync(Guid me, List<Guid> ids, HashSet<Guid> attachedToThisPost, CancellationToken ct)
    {
        if (ids.Count == 0) return ids;
        var files = await db.Set<StoredFile>().AsNoTracking().Where(f => ids.Contains(f.Id))
            .Select(f => new { f.Id, f.UserId, f.Size, f.MimeType }).ToListAsync(ct);
        var ok = files.Where(f => (f.UserId == me || attachedToThisPost.Contains(f.Id)) && f.MimeType.StartsWith("image/")).ToDictionary(f => f.Id, f => f.Size);
        var bad = ids.Where(id => !ok.ContainsKey(id)).ToList();
        if (bad.Count > 0)
        {
            var known = files.Select(f => f.Id).ToHashSet();
            var pending = bad.Where(id => !known.Contains(id)).ToList();
            if (pending.Count == bad.Count &&
                await db.Set<UploadReservation>().AsNoTracking().CountAsync(r => pending.Contains(r.Id) && r.UserId == me, ct) == pending.Count)
                throw new LimitException(ErrorCodes.UploadInProgress, "Ảnh của bài viết đang được tải lên, vui lòng thử lại sau", 429, "photoFileIds", retryAfterSeconds: 2);
            throw new LimitException(ErrorCodes.AttachmentInvalid, "Có ảnh không hợp lệ hoặc chưa tải lên xong; vui lòng chọn lại ảnh", 422, "photoFileIds", retryable: false);
        }
        var total = ok.Values.Sum();
        if (total > Limits.PostMaxPhotoBytes)
            throw new LimitException(ErrorCodes.AttachmentsTooLarge, $"Tổng dung lượng ảnh của bài viết tối đa {Limits.PostMaxPhotoBytes / (1024 * 1024)} MB", 422,
                "photoFileIds", Limits.PostMaxPhotoBytes, "bytes", retryable: false);
        return ids;
    }

    /// <summary>
    /// Lịch trình / hũ gắn kèm bài: nếu đã có trên máy chủ thì phải là của mình (lịch trình: chủ hoặc người tham gia chưa từ chối) —
    /// tránh gắn lịch trình của người khác để lộ tiêu đề / địa điểm / ảnh bìa cho người xem bài. Chưa có (đang chờ đồng bộ) → giữ như cũ.
    /// </summary>
    private async Task CheckLinksAsync(Guid me, Guid? eventId, Guid? jarId, CancellationToken ct)
    {
        if (eventId is { } eid)
        {
            var ev = await db.Set<Event>().IgnoreQueryFilters().AsNoTracking().Where(e => e.Id == eid).Select(e => new { e.UserId }).FirstOrDefaultAsync(ct);
            if (ev is not null && ev.UserId != me &&
                !await db.Set<EventParticipant>().AnyAsync(p => p.EventId == eid && p.ParticipantUserId == me && p.Status != ParticipantStatus.Declined, ct))
                throw AppException.Validation(new { eventId = "Không thể gắn lịch trình này" });
        }
        if (jarId is { } jid && await db.Set<SavingsJar>().IgnoreQueryFilters().AsNoTracking().AnyAsync(j => j.Id == jid && j.UserId != me, ct))
            throw AppException.Validation(new { jarId = "Không thể gắn hũ này" });
    }

    /// <summary>
    /// Quyền xem một bài: tác giả; hoặc bạn bè hiện tại (không chặn nhau) với bài "Bạn bè" / bài "Chọn người" có tên mình.
    /// Hủy kết bạn hay chặn → mất quyền xem kể cả khi còn trong danh sách "Chọn người" cũ.
    /// </summary>
    private Task<bool> CanViewAsync(Guid me, Post post, CancellationToken ct) => PostAccess.CanViewAsync(db, lookup, me, post, ct);

    private async Task<Post> EnsureVisibleAsync(Guid me, Guid postId, CancellationToken ct)
    {
        var post = await db.Set<Post>().FirstOrDefaultAsync(p => p.Id == postId, ct) ?? throw AppException.NotFound();
        return await CanViewAsync(me, post, ct) ? post : throw AppException.NotFound();
    }

    private async Task<CursorPage<PostDto>> PageAsync(Guid me, IQueryable<Post> q, DateTimeOffset? before, string? cursor, int limit, CancellationToken ct)
    {
        limit = Math.Clamp(limit, 1, 50);
        if (TimeIdCursor.TryParse(cursor, out var at, out var lastId))
            q = q.Where(p => p.CreatedAt < at || (p.CreatedAt == at && p.Id.CompareTo(lastId) < 0));
        else if (before is not null) q = q.Where(p => p.CreatedAt < before);
        var posts = await q.OrderByDescending(p => p.CreatedAt).ThenByDescending(p => p.Id).Take(limit).ToListAsync(ct);
        var full = posts.Count == limit;
        return new CursorPage<PostDto>(await MapAsync(me, posts, ct), full ? posts[^1].CreatedAt.ToString("O") : null,
            full ? TimeIdCursor.Encode(posts[^1].CreatedAt, posts[^1].Id) : null);
    }

    /// <summary>Dựng DTO cho cả trang bằng một số truy vấn cố định (không N+1): ảnh, thẻ, cảm xúc của mình, thống kê cảm xúc theo loại, lịch trình, người dùng.</summary>
    private async Task<List<PostDto>> MapAsync(Guid me, List<Post> posts, CancellationToken ct)
    {
        var ids = posts.Select(p => p.Id).ToList();
        var photos = await db.Set<Attachment>().AsNoTracking()
            .Where(a => a.OwnerType == AttachmentOwnerType.Post && ids.Contains(a.OwnerId)).OrderBy(a => a.SortOrder).ToListAsync(ct);
        var tags = await db.Set<PostTag>().AsNoTracking().Where(t => ids.Contains(t.PostId)).ToListAsync(ct);
        var mine = await db.Set<Reaction>().AsNoTracking()
            .Where(r => r.TargetType == ReactionTarget.Post && ids.Contains(r.TargetId) && r.ReactorUserId == me)
            .ToDictionaryAsync(r => r.TargetId, r => r.Kind, ct);
        var counts = (await db.Set<Reaction>().AsNoTracking()
                .Where(r => r.TargetType == ReactionTarget.Post && ids.Contains(r.TargetId))
                .GroupBy(r => new { r.TargetId, r.Kind })
                .Select(g => new { g.Key.TargetId, g.Key.Kind, Count = g.Count() })
                .ToListAsync(ct))
            .GroupBy(x => x.TargetId)
            .ToDictionary(g => g.Key, g => g.OrderByDescending(x => x.Count).ThenBy(x => x.Kind).Select(x => new ReactionCountDto(x.Kind, x.Count)).ToList());
        var eventIds = posts.Where(p => p.EventId != null).Select(p => p.EventId!.Value).ToList();
        var events = await db.Set<Event>().AsNoTracking().IgnoreQueryFilters().Where(e => eventIds.Contains(e.Id))
            .ToDictionaryAsync(e => e.Id, e => new EventBrief(e.Id, e.Title, e.StartAt, e.Location, e.CoverFileId), ct);
        var users = await lookup.UsersAsync(posts.Select(p => p.AuthorId).Concat(tags.Select(t => t.TaggedUserId)), ct);
        var checkIns = await SharedPlaceService.CheckInsForPostsAsync(db, ids, ct);
        var customMine = posts.Where(p => p.AuthorId == me && p.Visibility == PostVisibility.Custom).Select(p => p.Id).ToList();
        var audiences = customMine.Count == 0 ? [] : await db.Set<PostAudience>().AsNoTracking()
            .Where(a => customMine.Contains(a.PostId)).Select(a => new { a.PostId, a.ViewerUserId }).ToListAsync(ct);

        return posts.Select(p =>
        {
            var breakdown = counts.GetValueOrDefault(p.Id) ?? [];
            return new PostDto(p.Id, users[p.AuthorId], p.Content, p.Visibility,
                photos.Where(a => a.OwnerId == p.Id).Select(a => a.FileId).ToList(),
                tags.Where(t => t.PostId == p.Id && users.ContainsKey(t.TaggedUserId)).Select(t => users[t.TaggedUserId]).ToList(),
                p.EventId is { } e && events.TryGetValue(e, out var ev) ? ev : null,
                p.Location, p.Feeling, breakdown.Sum(b => b.Count), p.CommentCount,
                mine.TryGetValue(p.Id, out var k) ? k : null, p.CreatedAt, breakdown,
                customMine.Contains(p.Id) ? audiences.Where(a => a.PostId == p.Id).Select(a => a.ViewerUserId).ToList() : null,
                checkIns.GetValueOrDefault(p.Id));
        }).ToList();
    }
}
