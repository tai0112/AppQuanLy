using LHT.Application.Abstractions;
using LHT.Application.Common;
using LHT.Domain.Entities;
using LHT.Domain.Enums;
using Microsoft.EntityFrameworkCore;

namespace LHT.Application.Features.Social;

/// <summary>
/// Tin nhắn. Quy tắc thao tác từng tin (đối chiếu ở mọi lối HTTP/Hub, kiểm tra lại lúc ghi):
///  - Gửi / trả lời / chuyển tiếp: phải là thành viên; 1-1 bị chặn (bất kỳ chiều nào) → từ chối; idempotent theo Id do app sinh.
///  - Thu hồi: chỉ người gửi, không giới hạn thời gian (quyết định sản phẩm: không áp hạn tuỳ tiện). Server xoá nội dung,
///    giữ Id/thứ tự/mốc giờ làm dấu vết; mọi API/realtime/trích dẫn/tin cuối chỉ còn "Tin nhắn đã được thu hồi".
///  - Xoá phía tôi: chỉ ẩn với chính người thao tác (bảng riêng theo người + tin), đồng bộ mọi thiết bị của họ, không báo cho người khác.
///  - Cảm xúc: một cảm xúc / người / tin, đổi hoặc bỏ được; không cho tin đã thu hồi; không gửi thông báo đẩy (tránh spam).
/// </summary>
public class ChatService(IAppDbContext db, SocialLookup lookup, IRealtimeNotifier realtime, IPushSender push)
{
    public const string RecalledText = "Tin nhắn đã được thu hồi";
    private const int ReplyPreviewMax = 200;

    public async Task<List<ConversationDto>> ListAsync(Guid me, CancellationToken ct)
    {
        var memberships = await db.Set<ConversationMember>().AsNoTracking().Where(m => m.MemberUserId == me).ToListAsync(ct);
        if (memberships.Count == 0) return [];
        var convIds = memberships.Select(m => m.ConversationId).ToList();
        var convs = await db.Set<Conversation>().AsNoTracking().Where(c => convIds.Contains(c.Id))
            .OrderByDescending(c => c.LastMessageAt).ToListAsync(ct);
        return await BuildConversationDtosAsync(me, convs, memberships, ct);
    }

    private async Task<List<ConversationDto>> BuildConversationDtosAsync(
        Guid me,
        List<Conversation> convs,
        List<ConversationMember> myMemberships,
        CancellationToken ct)
    {
        if (convs.Count == 0) return [];
        var convIds = convs.Select(c => c.Id).ToList();
        var allMembers = await db.Set<ConversationMember>().AsNoTracking().Where(m => convIds.Contains(m.ConversationId)).ToListAsync(ct);
        var users = await lookup.UsersAsync(allMembers.Select(m => m.MemberUserId), ct);

        var lastIds = convs.Where(c => c.LastMessageId != null).Select(c => c.LastMessageId!.Value).Distinct().ToList();
        var lasts = lastIds.Count == 0
            ? new Dictionary<Guid, Message>()
            : await db.Set<Message>().AsNoTracking().Where(m => lastIds.Contains(m.Id)).ToDictionaryAsync(m => m.Id, ct);
        var hiddenLast = lastIds.Count == 0
            ? new HashSet<Guid>()
            : (await Hidden(me).Where(h => lastIds.Contains(h.MessageId)).Select(h => h.MessageId).ToListAsync(ct)).ToHashSet();

        // Batch đếm tin chưa đọc cho toàn bộ danh sách hội thoại (không N+1)
        var unreadMap = await (
            from m in Visible(me, db.Set<Message>().AsNoTracking())
            join cm in db.Set<ConversationMember>().AsNoTracking().Where(x => x.MemberUserId == me && convIds.Contains(x.ConversationId))
                on m.ConversationId equals cm.ConversationId
            join lr in db.Set<Message>().AsNoTracking()
                on cm.LastReadMessageId equals lr.Id into lrJoin
            from lr in lrJoin.DefaultIfEmpty()
            where m.SenderId != me && (lr == null || m.ServerReceivedAt > lr.ServerReceivedAt)
            group m by m.ConversationId into g
            select new { ConversationId = g.Key, Count = g.Count() }
        ).ToDictionaryAsync(x => x.ConversationId, x => x.Count, ct);

        // Chỉ truy vấn tin hiển thị gần nhất cho các phòng mà tin cuối đã bị "xoá phía tôi"
        var hiddenConvIds = convs
            .Where(c => c.LastMessageId is { } li && hiddenLast.Contains(li))
            .Select(c => c.Id)
            .ToList();
        var fallbackLasts = hiddenConvIds.Count == 0
            ? new Dictionary<Guid, Message>()
            : await Visible(me, db.Set<Message>().AsNoTracking())
                .Where(m => hiddenConvIds.Contains(m.ConversationId))
                .GroupBy(m => m.ConversationId)
                .Select(g => g.OrderByDescending(m => m.ServerReceivedAt).First())
                .ToDictionaryAsync(m => m.ConversationId, ct);

        var membersByConv = allMembers
            .GroupBy(m => m.ConversationId)
            .ToDictionary(g => g.Key, g => g.Select(m => users[m.MemberUserId]).ToList());

        var result = new List<ConversationDto>(convs.Count);
        foreach (var c in convs)
        {
            Message? last = c.LastMessageId is { } li && lasts.TryGetValue(li, out var lm) ? lm : null;
            if (last is not null && hiddenLast.Contains(last.Id))
                last = fallbackLasts.GetValueOrDefault(c.Id);
            var unread = unreadMap.GetValueOrDefault(c.Id);
            var memberList = membersByConv.GetValueOrDefault(c.Id) ?? [];
            result.Add(new ConversationDto(c.Id, c.Type, c.Name, c.AvatarFileId, memberList, last is null ? null : ToDto(last), unread, c.LastMessageAt));
        }
        return result;
    }

    public async Task<ConversationDto> GetOrCreateDirectAsync(Guid me, Guid other, CancellationToken ct)
    {
        if (!await lookup.AreFriendsAsync(me, other, ct)) throw AppException.Forbidden("Chỉ nhắn tin được với bạn bè");
        var existing = await lookup.InPairLockAsync(me, other, async () =>
        {
            var id = await (from c in db.Set<Conversation>().AsNoTracking()
                            where c.Type == ConversationType.Direct
                                  && db.Set<ConversationMember>().Any(m => m.ConversationId == c.Id && m.MemberUserId == me)
                                  && db.Set<ConversationMember>().Any(m => m.ConversationId == c.Id && m.MemberUserId == other)
                            select c.Id).FirstOrDefaultAsync(ct);
            if (id != Guid.Empty) return id;
            id = Guid.CreateVersion7();
            db.Set<Conversation>().Add(new Conversation { Id = id, Type = ConversationType.Direct, CreatedByUserId = me });
            db.Set<ConversationMember>().Add(new ConversationMember { Id = Guid.CreateVersion7(), ConversationId = id, MemberUserId = me, Role = MemberRole.Owner });
            db.Set<ConversationMember>().Add(new ConversationMember { Id = Guid.CreateVersion7(), ConversationId = id, MemberUserId = other });
            await db.SaveChangesAsync(ct);
            return id;
        }, ct);

        var conv = await db.Set<Conversation>().AsNoTracking().FirstAsync(c => c.Id == existing, ct);
        var mine = await db.Set<ConversationMember>().AsNoTracking().FirstAsync(m => m.ConversationId == existing && m.MemberUserId == me, ct);
        return (await BuildConversationDtosAsync(me, [conv], [mine], ct))[0];
    }

    public async Task<ConversationDto> CreateGroupAsync(Guid me, CreateGroupRequest req, CancellationToken ct)
    {
        if (string.IsNullOrWhiteSpace(req.Name)) throw AppException.Validation(new { name = "Bắt buộc" });
        var friends = await lookup.FriendIdsAsync(me, ct);
        var members = req.MemberIds.Where(friends.Contains).Distinct().ToList();
        if (members.Count == 0) throw AppException.Validation(new { memberIds = "Chọn ít nhất 1 người bạn" });

        var id = Guid.CreateVersion7();
        var conv = new Conversation { Id = id, Type = ConversationType.Group, Name = req.Name.Trim(), CreatedByUserId = me };
        var ownerMember = new ConversationMember { Id = Guid.CreateVersion7(), ConversationId = id, MemberUserId = me, Role = MemberRole.Owner };
        db.Set<Conversation>().Add(conv);
        db.Set<ConversationMember>().Add(ownerMember);
        foreach (var m in members)
            db.Set<ConversationMember>().Add(new ConversationMember { Id = Guid.CreateVersion7(), ConversationId = id, MemberUserId = m });
        await db.SaveChangesAsync(ct);
        var dto = (await BuildConversationDtosAsync(me, [conv], [ownerMember], ct))[0];
        await realtime.ToUsersChatAsync(members, "ConversationCreated", dto, ct);
        return dto;
    }

    /// <summary>Một trang tin (mới → cũ). Bỏ tin mình đã xoá phía mình; trích dẫn + cảm xúc nạp theo lô cho cả trang (không N+1).</summary>
    public async Task<CursorPage<MessageDto>> MessagesAsync(Guid me, Guid conversationId, DateTimeOffset? before, int limit, CancellationToken ct)
    {
        await EnsureMemberAsync(me, conversationId, ct);
        limit = Math.Clamp(limit, 1, 100);
        var q = Visible(me, db.Set<Message>().AsNoTracking()).Where(m => m.ConversationId == conversationId);
        if (before is not null) q = q.Where(m => m.ServerReceivedAt < before);
        var items = await q.OrderByDescending(m => m.ServerReceivedAt).Take(limit).ToListAsync(ct);
        var next = items.Count == limit ? items[^1].ServerReceivedAt.ToString("O") : null;
        return new CursorPage<MessageDto>(await MapAsync(me, items, ct), next);
    }

    /// <summary>Gửi tin nhắn (kể cả trả lời / chuyển tiếp). Idempotent theo Id do app sinh: gửi lại / bấm hai lần / mất mạng giữa chừng không tạo bản trùng.</summary>
    public async Task<MessageDto> SendAsync(Guid me, Guid conversationId, SendMessageRequest req, CancellationToken ct)
    {
        await EnsureMemberAsync(me, conversationId, ct);
        if (req.Id == Guid.Empty) throw AppException.Validation(new { id = "Bắt buộc" });

        // Đã có tin cùng Id: chỉ trả lại nếu đúng là tin của mình trong đúng phòng này (không để đoán Id đọc tin người khác)
        var existing = await db.Set<Message>().IgnoreQueryFilters().AsNoTracking().FirstOrDefaultAsync(m => m.Id == req.Id, ct);
        if (existing is not null) return await ExistingAsync(me, conversationId, existing, ct);

        await EnsureNotBlockedAsync(me, conversationId, ct);

        var type = req.Type;
        var content = req.Content;
        var forwarded = false;
        if (req.ForwardFromMessageId is { } srcId)
        {
            // Chuyển tiếp: nguồn phải là tin mình xem được (thành viên phòng nguồn, chưa thu hồi, chưa xoá phía mình)
            var src = await db.Set<Message>().AsNoTracking().FirstOrDefaultAsync(m => m.Id == srcId, ct)
                ?? throw AppException.NotFound("Không tìm thấy tin nhắn cần chuyển tiếp");
            await EnsureMemberAsync(me, src.ConversationId, ct);
            if (src.RecalledAt is not null) throw Conflict("Tin nhắn đã được thu hồi, không thể chuyển tiếp");
            if (await Hidden(me).AnyAsync(h => h.MessageId == src.Id, ct)) throw AppException.NotFound("Không tìm thấy tin nhắn cần chuyển tiếp");
            if (src.Type is not (MessageType.Text or MessageType.Image)) throw AppException.Validation(new { forwardFromMessageId = "Không chuyển tiếp được loại tin này" });
            type = src.Type;
            content = src.Content;
            forwarded = true;
        }
        if (string.IsNullOrWhiteSpace(content)) throw AppException.Validation(new { content = "Tin nhắn trống" });
        if (type is not (MessageType.Text or MessageType.Image)) throw AppException.Validation(new { type = "Loại tin không hợp lệ" });
        if (type == MessageType.Image)
        {
            // Ảnh gửi mới phải do chính mình tải lên (ảnh có thể đang chờ tải lên khi offline → chưa có bản ghi thì cho qua;
            // lúc tải lên server buộc chủ file là người tải). Không cho gắn mã ảnh riêng tư của người khác để "mượn" quyền xem.
            if (!Guid.TryParse(content, out var fid)) throw AppException.Validation(new { content = "Ảnh không hợp lệ" });
            if (!forwarded && await db.Set<StoredFile>().IgnoreQueryFilters().AnyAsync(f => f.Id == fid && f.UserId != me, ct))
                throw AppException.Forbidden("Không thể gửi ảnh này");
            content = fid.ToString();
        }

        if (req.ReplyToMessageId is { } replyId)
        {
            // Trả lời: tin gốc phải cùng phòng và chưa thu hồi
            var target = await db.Set<Message>().AsNoTracking().Where(m => m.Id == replyId)
                .Select(m => new { m.ConversationId, m.RecalledAt }).FirstOrDefaultAsync(ct);
            if (target is null || target.ConversationId != conversationId)
                throw AppException.Validation(new { replyToMessageId = "Tin được trả lời không thuộc cuộc trò chuyện này" });
            if (target.RecalledAt is not null) throw Conflict("Tin nhắn đã được thu hồi, không thể trả lời");
        }

        var now = DateTimeOffset.UtcNow;
        var msg = new Message
        {
            Id = req.Id, ConversationId = conversationId, SenderId = me, Type = type, Content = content,
            ReplyToMessageId = req.ReplyToMessageId, ClientSentAt = req.ClientSentAt ?? now, ServerReceivedAt = now, IsForwarded = forwarded,
        };
        db.Set<Message>().Add(msg);
        var conv = await db.Set<Conversation>().FirstAsync(c => c.Id == conversationId, ct);
        conv.LastMessageId = msg.Id;
        conv.LastMessageAt = now;
        var mine = await db.Set<ConversationMember>().FirstAsync(m => m.ConversationId == conversationId && m.MemberUserId == me, ct);
        mine.LastReadMessageId = msg.Id;
        try
        {
            await db.SaveChangesAsync(ct);
        }
        catch (DbUpdateException)
        {
            // Hai yêu cầu cùng Id chạy song song: bản kia đã ghi trước → trả lại đúng bản đó, không tạo trùng, không phát sự kiện lần hai
            db.ChangeTracker.Clear();
            var winner = await db.Set<Message>().IgnoreQueryFilters().AsNoTracking().FirstOrDefaultAsync(m => m.Id == req.Id, ct);
            if (winner is null) throw;
            return await ExistingAsync(me, conversationId, winner, ct);
        }

        var dto = (await MapAsync(me, [msg], ct))[0];
        var members = await MemberIdsAsync(conversationId, ct);
        // Bản phát cho mọi thành viên không mang trạng thái riêng của người gửi (ẩn phía tôi / cảm xúc của tôi)
        var shared = dto.ReplyTo is { IsHidden: true } ? (await MapAsync(Guid.Empty, [msg], ct))[0] : dto;
        await realtime.ToUsersChatAsync(members, "MessageReceived", shared, ct);

        var sender = await lookup.UserAsync(me, ct);
        var preview = msg.Type == MessageType.Image ? "[Hình ảnh]" : msg.Content;
        foreach (var uid in members.Where(u => u != me && !realtime.IsOnline(u)))
            await push.SendAsync(uid, conv.Name ?? sender.DisplayName, preview, new { conversationId }, ct);
        return dto;
    }

    /// <summary>Thu hồi với mọi người: chỉ người gửi. Gọi lại khi đã thu hồi → trả trạng thái hiện tại, không phát sự kiện trùng.</summary>
    public async Task<MessageDto> RecallAsync(Guid me, Guid conversationId, Guid messageId, CancellationToken ct)
    {
        await EnsureMemberAsync(me, conversationId, ct);
        var msg = await db.Set<Message>().FirstOrDefaultAsync(m => m.Id == messageId && m.ConversationId == conversationId, ct)
            ?? throw AppException.NotFound("Không tìm thấy tin nhắn");
        if (msg.SenderId != me) throw AppException.Forbidden("Chỉ người gửi mới thu hồi được tin nhắn");
        if (msg.RecalledAt is not null) return ToDto(msg);

        var now = DateTimeOffset.UtcNow;
        msg.RecalledAt = now;
        msg.Content = null; // không giữ nội dung cũ → API, realtime, trích dẫn, tìm kiếm đều không thể lộ lại
        var reactions = await db.Set<Reaction>().Where(r => r.TargetType == ReactionTarget.Message && r.TargetId == messageId).ToListAsync(ct);
        db.Set<Reaction>().RemoveRange(reactions);
        await db.SaveChangesAsync(ct);

        var dto = ToDto(msg);
        await realtime.ToUsersChatAsync(await MemberIdsAsync(conversationId, ct), "MessageUpdated", dto, ct);
        return dto;
    }

    /// <summary>Xoá phía tôi: chỉ ẩn với chính mình (mọi thiết bị của mình nhận sự kiện), người khác không bị ảnh hưởng.</summary>
    public async Task HideAsync(Guid me, Guid conversationId, Guid messageId, CancellationToken ct)
    {
        await EnsureMemberAsync(me, conversationId, ct);
        if (!await db.Set<Message>().AnyAsync(m => m.Id == messageId && m.ConversationId == conversationId, ct))
            throw AppException.NotFound("Không tìm thấy tin nhắn");
        if (!await Hidden(me).AnyAsync(h => h.MessageId == messageId, ct))
        {
            db.Set<MessageHide>().Add(new MessageHide { Id = Guid.CreateVersion7(), MessageId = messageId, UserId = me });
            try
            {
                await db.SaveChangesAsync(ct);
            }
            catch (DbUpdateException)
            {
                db.ChangeTracker.Clear(); // thiết bị khác của mình vừa ẩn cùng tin → đã đạt trạng thái mong muốn
            }
        }
        await realtime.ToUsersChatAsync([me], "MessageHidden", new { conversationId, messageId }, ct);
    }

    /// <summary>Thả / đổi / bỏ cảm xúc (kind = null). Một cảm xúc mỗi người mỗi tin.</summary>
    public async Task<MessageReactionsDto> ReactAsync(Guid me, Guid conversationId, Guid messageId, ReactionKind? kind, CancellationToken ct)
    {
        await EnsureMemberAsync(me, conversationId, ct);
        if (kind is { } k && !Enum.IsDefined(k)) throw AppException.Validation(new { kind = "Cảm xúc không hợp lệ" });
        var msg = await db.Set<Message>().AsNoTracking().FirstOrDefaultAsync(m => m.Id == messageId && m.ConversationId == conversationId, ct)
            ?? throw AppException.NotFound("Không tìm thấy tin nhắn");
        if (msg.RecalledAt is not null) throw Conflict("Tin nhắn đã được thu hồi");
        await EnsureNotBlockedAsync(me, conversationId, ct);

        for (var attempt = 0; ; attempt++)
        {
            var r = await db.Set<Reaction>().FirstOrDefaultAsync(x => x.TargetType == ReactionTarget.Message && x.TargetId == messageId && x.ReactorUserId == me, ct);
            if (kind is null) { if (r is not null) db.Set<Reaction>().Remove(r); }
            else if (r is null)
                db.Set<Reaction>().Add(new Reaction { Id = Guid.CreateVersion7(), TargetType = ReactionTarget.Message, TargetId = messageId, ReactorUserId = me, Kind = kind.Value });
            else r.Kind = kind.Value;
            try
            {
                await db.SaveChangesAsync(ct);
                break;
            }
            catch (DbUpdateException) when (attempt == 0)
            {
                // Hai thiết bị của mình cùng thả lần đầu: chỉ số duy nhất chặn bản trùng → đọc lại và cập nhật bản đã có
                db.ChangeTracker.Clear();
            }
        }

        var counts = await CountsAsync([messageId], ct);
        var list = counts.GetValueOrDefault(messageId) ?? [];
        await realtime.ToUsersChatAsync(await MemberIdsAsync(conversationId, ct), "MessageReactions",
            new { conversationId, messageId, reactions = list, userId = me, kind }, ct);
        return new MessageReactionsDto(conversationId, messageId, list, kind);
    }

    public async Task MarkReadAsync(Guid me, Guid conversationId, Guid messageId, CancellationToken ct)
    {
        var mine = await db.Set<ConversationMember>().FirstOrDefaultAsync(m => m.ConversationId == conversationId && m.MemberUserId == me, ct)
            ?? throw AppException.Forbidden();
        mine.LastReadMessageId = messageId;
        mine.LastDeliveredMessageId = messageId;
        await db.SaveChangesAsync(ct);
        var members = await MemberIdsAsync(conversationId, ct);
        await realtime.ToUsersChatAsync(members.Where(u => u != me), "MessageRead",
            new { conversationId, userId = me, messageId }, ct);
    }

    public async Task<List<Guid>> MemberIdsAsync(Guid conversationId, CancellationToken ct)
        => await db.Set<ConversationMember>().Where(m => m.ConversationId == conversationId).Select(m => m.MemberUserId).ToListAsync(ct);

    public async Task EnsureMemberAsync(Guid me, Guid conversationId, CancellationToken ct)
    {
        if (!await db.Set<ConversationMember>().AnyAsync(m => m.ConversationId == conversationId && m.MemberUserId == me, ct))
            throw AppException.Forbidden("Bạn không thuộc cuộc trò chuyện này");
    }

    /// <summary>Hội thoại 1-1 mà một trong hai đã chặn người kia (bất kỳ chiều nào) → không gửi / chuyển tiếp / thả cảm xúc được. Kiểm tra lúc ghi.</summary>
    private async Task EnsureNotBlockedAsync(Guid me, Guid conversationId, CancellationToken ct)
    {
        var isDirect = await db.Set<Conversation>().AnyAsync(c => c.Id == conversationId && c.Type == ConversationType.Direct, ct);
        if (!isDirect) return;
        var others = db.Set<ConversationMember>().Where(m => m.ConversationId == conversationId && m.MemberUserId != me).Select(m => m.MemberUserId);
        var blocked = await db.Set<Friendship>().AnyAsync(f => f.Status == FriendshipStatus.Blocked &&
            ((f.RequesterId == me && others.Contains(f.AddresseeId)) || (f.AddresseeId == me && others.Contains(f.RequesterId))), ct);
        if (blocked) throw AppException.Forbidden("Không thể nhắn tin cho người này");
    }

    private async Task<MessageDto> ExistingAsync(Guid me, Guid conversationId, Message existing, CancellationToken ct)
    {
        if (existing.SenderId != me || existing.ConversationId != conversationId || existing.DeletedAt is not null)
            throw Conflict("Mã tin nhắn đã được dùng");
        return (await MapAsync(me, [existing], ct))[0];
    }

    private static AppException Conflict(string message) => new(ErrorCodes.Conflict, message, 409);

    private IQueryable<MessageHide> Hidden(Guid me) => db.Set<MessageHide>().Where(h => h.UserId == me);

    private IQueryable<Message> Visible(Guid me, IQueryable<Message> q)
        => q.Where(m => !db.Set<MessageHide>().Any(h => h.MessageId == m.Id && h.UserId == me));

    /// <summary>Tổng cảm xúc theo loại cho nhiều tin — một truy vấn.</summary>
    private async Task<Dictionary<Guid, List<MessageReactionCount>>> CountsAsync(List<Guid> ids, CancellationToken ct)
    {
        var rows = await db.Set<Reaction>().AsNoTracking()
            .Where(r => r.TargetType == ReactionTarget.Message && ids.Contains(r.TargetId))
            .GroupBy(r => new { r.TargetId, r.Kind })
            .Select(g => new { g.Key.TargetId, g.Key.Kind, Count = g.Count() })
            .ToListAsync(ct);
        return rows.GroupBy(r => r.TargetId)
            .ToDictionary(g => g.Key, g => g.OrderBy(x => x.Kind).Select(x => new MessageReactionCount(x.Kind, x.Count)).ToList());
    }

    /// <summary>Dựng DTO cho cả trang: trích dẫn tin gốc, cảm xúc tổng + của mình — số truy vấn cố định, không phụ thuộc số tin.</summary>
    private async Task<List<MessageDto>> MapAsync(Guid me, List<Message> items, CancellationToken ct)
    {
        if (items.Count == 0) return [];
        var ids = items.Where(m => m.RecalledAt is null).Select(m => m.Id).ToList();
        var counts = ids.Count == 0 ? [] : await CountsAsync(ids, ct);
        var mine = ids.Count == 0 ? [] : await db.Set<Reaction>().AsNoTracking()
            .Where(r => r.TargetType == ReactionTarget.Message && ids.Contains(r.TargetId) && r.ReactorUserId == me)
            .ToDictionaryAsync(r => r.TargetId, r => r.Kind, ct);
        var replyIds = items.Where(m => m.ReplyToMessageId != null).Select(m => m.ReplyToMessageId!.Value).Distinct().ToList();
        var replies = replyIds.Count == 0 ? [] : await db.Set<Message>().IgnoreQueryFilters().AsNoTracking().Where(m => replyIds.Contains(m.Id)).ToDictionaryAsync(m => m.Id, ct);
        var hiddenReplies = replyIds.Count == 0 ? [] : await Hidden(me).Where(h => replyIds.Contains(h.MessageId)).Select(h => h.MessageId).ToListAsync(ct);

        return items.Select(m =>
        {
            if (m.RecalledAt is not null) return ToDto(m);
            MessageReplyPreview? reply = null;
            if (m.ReplyToMessageId is { } rid && replies.TryGetValue(rid, out var o) && o.ConversationId == m.ConversationId)
            {
                var gone = o.RecalledAt is not null || o.DeletedAt is not null;
                var hidden = hiddenReplies.Contains(rid);
                var text = gone || hidden ? null : o.Content is { Length: > ReplyPreviewMax } c ? c[..ReplyPreviewMax] : o.Content;
                reply = new MessageReplyPreview(o.Id, o.SenderId, gone ? MessageType.Text : o.Type, text, gone, hidden);
            }
            return ToDto(m) with
            {
                ReplyTo = reply,
                Reactions = counts.GetValueOrDefault(m.Id) ?? [],
                MyReaction = mine.TryGetValue(m.Id, out var k) ? k : null,
            };
        }).ToList();
    }

    private static MessageDto ToDto(Message m) => m.RecalledAt is not null
        ? new(m.Id, m.ConversationId, m.SenderId, MessageType.Text, RecalledText, null, m.ClientSentAt, m.ServerReceivedAt,
            IsRecalled: true, RecalledAt: m.RecalledAt, Reactions: [])
        : new(m.Id, m.ConversationId, m.SenderId, m.Type, m.Content, m.ReplyToMessageId, m.ClientSentAt, m.ServerReceivedAt,
            IsForwarded: m.IsForwarded);
}
