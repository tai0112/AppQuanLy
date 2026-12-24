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
public class ChatService(IAppDbContext db, SocialLookup lookup, IRealtimeNotifier realtime, IPushOutboxSignal? pushSignal = null,
    Microsoft.Extensions.Options.IOptionsMonitor<ContentLimitOptions>? contentLimits = null, TimeProvider? clock = null)
{
    /// <summary>Cột TenNhom nvarchar(100) (đơn vị UTF-16).</summary>
    private const int GroupNameColumn = 100;

    /// <summary>P1: tên nhóm ≤ GroupNameMaxChars ký tự hiển thị và ≤ độ rộng cột.</summary>
    private void CheckGroupName(string name)
    {
        ContentRules.MaxChars(name, Limits.GroupNameMaxChars, "name", "Tên nhóm");
        ContentRules.MaxColumn(name, GroupNameColumn, "name", "Tên nhóm");
    }

    private ContentLimitOptions Limits => ContentRules.Current(contentLimits);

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
        var groupMembersByConv = allMembers
            .GroupBy(m => m.ConversationId)
            .ToDictionary(
                g => g.Key,
                g => (IReadOnlyList<ConversationMemberDto>)g
                    .OrderBy(m => m.Role == MemberRole.Owner ? 0 : m.Role == MemberRole.Admin ? 1 : 2)
                    .Select(m =>
                    {
                        var u = users[m.MemberUserId];
                        return new ConversationMemberDto(u.Id, u.Username, u.DisplayName, u.AvatarFileId, u.IsOnline, u.LastSeenAt, m.Role);
                    })
                    .ToList());
        var mineByConv = myMemberships.ToDictionary(m => m.ConversationId);

        var result = new List<ConversationDto>(convs.Count);
        foreach (var c in convs)
        {
            Message? last = c.LastMessageId is { } li && lasts.TryGetValue(li, out var lm) ? lm : null;
            if (last is not null && hiddenLast.Contains(last.Id))
                last = fallbackLasts.GetValueOrDefault(c.Id);
            var unread = unreadMap.GetValueOrDefault(c.Id);
            var memberList = membersByConv.GetValueOrDefault(c.Id) ?? [];
            mineByConv.TryGetValue(c.Id, out var myMem);
            var gMembers = c.Type == ConversationType.Group ? groupMembersByConv.GetValueOrDefault(c.Id) : null;
            result.Add(new ConversationDto(
                c.Id, c.Type, c.Name, c.AvatarFileId, memberList, last is null ? null : ToDto(last), unread, c.LastMessageAt,
                MyRole: myMem?.Role, IsMuted: myMem?.IsMuted ?? false, GroupMembers: gMembers));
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
        const int maxGroupNameLen = GroupNameColumn;
        // P1: trần số người thêm mỗi lần (tính cả Id trùng) — trước mọi truy vấn
        ContentRules.MaxItems(req.MemberIds, Limits.GroupMaxMembersPerRequest, "memberIds", "Số thành viên thêm mỗi lần");
        var rawMembers = req.MemberIds?
            .Where(id => id != Guid.Empty && id != me)
            .Distinct()
            .ToList() ?? [];
        if (rawMembers.Count == 0)
            throw AppException.Validation(new { memberIds = "Chọn thêm bạn bè để tạo nhóm" });

        var friends = await lookup.FriendIdsAsync(me, ct);
        if (rawMembers.Any(id => !friends.Contains(id)))
            throw AppException.Validation(new { memberIds = "Một số thành viên không còn là bạn bè, vui lòng chọn lại" });

        var trimmedName = req.Name?.Trim();
        if (!string.IsNullOrEmpty(trimmedName)) CheckGroupName(trimmedName);

        if (string.IsNullOrWhiteSpace(trimmedName))
        {
            var users = await lookup.UsersAsync(rawMembers, ct);
            var names = rawMembers
                .Select(id => users.GetValueOrDefault(id)?.DisplayName?.Trim())
                .Where(n => !string.IsNullOrEmpty(n))
                .Cast<string>()
                .ToList();
            trimmedName = BuildDefaultGroupName(names, maxGroupNameLen);
        }

        var id = Guid.CreateVersion7();
        var conv = new Conversation { Id = id, Type = ConversationType.Group, Name = trimmedName, CreatedByUserId = me };
        var ownerMember = new ConversationMember { Id = Guid.CreateVersion7(), ConversationId = id, MemberUserId = me, Role = MemberRole.Owner };
        // P1: ≤ GroupsPerDay nhóm mới / ngày VN — đếm bền trong CSDL (kể cả nhóm đã giải tán), khoá theo người tạo để hai
        // request song song không cùng vượt.
        await InUserLockAsync($"groups:{me:N}", async () =>
        {
            var now = (clock ?? TimeProvider.System).GetUtcNow();
            var start = ContentRules.VnDayStart(now);
            var today = await db.Set<Conversation>().IgnoreQueryFilters()
                .CountAsync(c => c.CreatedByUserId == me && c.Type == ConversationType.Group && c.CreatedAt >= start, ct);
            if (today >= Limits.GroupsPerDay)
                throw ContentRules.DailyLimit("name", $"Mỗi ngày chỉ tạo được {Limits.GroupsPerDay} nhóm, vui lòng thử lại vào ngày mai", Limits.GroupsPerDay, now);
            db.Set<Conversation>().Add(conv);
            db.Set<ConversationMember>().Add(ownerMember);
            foreach (var m in rawMembers)
                db.Set<ConversationMember>().Add(new ConversationMember { Id = Guid.CreateVersion7(), ConversationId = id, MemberUserId = m });
            await db.SaveChangesAsync(ct);
        }, ct);

        var dto = (await BuildConversationDtosAsync(me, [conv], [ownerMember], ct))[0];
        try
        {
            await realtime.ToUsersChatAsync(rawMembers, "ConversationCreated", dto, ct);
        }
        catch
        {
            // DB đã commit thành công; lỗi realtime không làm fail kết quả tạo nhóm.
        }
        return dto;
    }

    private static string BuildDefaultGroupName(List<string> names, int maxLength)
    {
        if (names.Count == 0) return "Nhóm chat";
        var joined = string.Join(", ", names.Take(4));
        if (names.Count > 4) joined = $"{joined} +{names.Count - 4}";
        if (joined.Length <= maxLength) return joined;
        // Cắt an toàn theo Unicode text elements (không cắt giữa cặp surrogate/dấu)
        var si = new System.Globalization.StringInfo(joined);
        var take = Math.Min(si.LengthInTextElements, maxLength - 1);
        while (take > 0 && si.SubstringByTextElements(0, take).Length > maxLength - 1) take--;
        return take > 0 ? $"{si.SubstringByTextElements(0, take)}…" : "Nhóm chat";
    }

    /// <summary>Một trang tin (mới → cũ). Bỏ tin mình đã xoá phía mình và tin của người đã chặn; trích dẫn + cảm xúc nạp theo lô (không N+1).</summary>
    public Task<CursorPage<MessageDto>> MessagesAsync(Guid me, Guid conversationId, DateTimeOffset? before, int limit, CancellationToken ct)
        => MessagesAsync(me, conversationId, before, null, limit, ct);

    /// <param name="cursor">Con trỏ ổn định (NextKey của trang trước) — ưu tiên hơn <paramref name="before"/>; sai định dạng → dùng before.</param>
    public async Task<CursorPage<MessageDto>> MessagesAsync(Guid me, Guid conversationId, DateTimeOffset? before, string? cursor, int limit, CancellationToken ct)
    {
        await EnsureMemberAsync(me, conversationId, ct);
        limit = Math.Clamp(limit, 1, 100);
        var q = Visible(me, db.Set<Message>().AsNoTracking()).Where(m => m.ConversationId == conversationId);
        return await PageAsync(me, q, before, cursor, limit, ct);
    }

    public Task<CursorPage<MessageDto>> SearchMessagesAsync(Guid me, Guid conversationId, string query, DateTimeOffset? before, int limit, CancellationToken ct)
        => SearchMessagesAsync(me, conversationId, query, before, null, limit, ct);

    public async Task<CursorPage<MessageDto>> SearchMessagesAsync(Guid me, Guid conversationId, string query, DateTimeOffset? before, string? cursor, int limit, CancellationToken ct)
    {
        await EnsureMemberAsync(me, conversationId, ct);
        var trimmed = (query ?? "").Trim();
        // Trần 200 ký tự hiển thị (422); trong trần vẫn chỉ so khớp 100 ký tự đầu như trước (mặc định nhỏ hơn được giữ).
        ContentRules.MaxChars(trimmed, Limits.SearchMaxChars, "q", "Từ khoá tìm kiếm");
        if (trimmed.Length == 0) return new CursorPage<MessageDto>([], null);
        if (trimmed.Length > 100) trimmed = trimmed[..100];
        limit = Math.Clamp(limit, 1, 50);
        var q = Visible(me, db.Set<Message>().AsNoTracking())
            .Where(m => m.ConversationId == conversationId && m.RecalledAt == null && m.Type == MessageType.Text && m.Content != null && m.Content.Contains(trimmed));
        return await PageAsync(me, q, before, cursor, limit, ct);
    }

    public Task<CursorPage<MessageDto>> MediaAsync(Guid me, Guid conversationId, DateTimeOffset? before, int limit, CancellationToken ct)
        => MediaAsync(me, conversationId, before, null, limit, ct);

    public async Task<CursorPage<MessageDto>> MediaAsync(Guid me, Guid conversationId, DateTimeOffset? before, string? cursor, int limit, CancellationToken ct)
    {
        await EnsureMemberAsync(me, conversationId, ct);
        limit = Math.Clamp(limit, 1, 50);
        var q = Visible(me, db.Set<Message>().AsNoTracking())
            .Where(m => m.ConversationId == conversationId && m.RecalledAt == null && m.Type == MessageType.Image && m.Content != null);
        return await PageAsync(me, q, before, cursor, limit, ct);
    }

    /// <summary>
    /// Một trang tin: thời điểm nhận giảm dần rồi Id giảm dần (thứ tự SQL Server). Con trỏ mới (thời điểm + Id) không bỏ sót tin cùng thời điểm;
    /// <c>before</c> cũ giữ nguyên ngữ nghĩa cho app đã phát hành. NextCursor giữ định dạng ISO cũ, NextKey là con trỏ mới.
    /// </summary>
    private async Task<CursorPage<MessageDto>> PageAsync(Guid me, IQueryable<Message> q, DateTimeOffset? before, string? cursor, int limit, CancellationToken ct)
    {
        if (TimeIdCursor.TryParse(cursor, out var at, out var lastId))
            q = q.Where(m => m.ServerReceivedAt < at || (m.ServerReceivedAt == at && m.Id.CompareTo(lastId) < 0));
        else if (before is not null) q = q.Where(m => m.ServerReceivedAt < before);
        var items = await q.OrderByDescending(m => m.ServerReceivedAt).ThenByDescending(m => m.Id).Take(limit).ToListAsync(ct);
        var full = items.Count == limit;
        return new CursorPage<MessageDto>(await MapAsync(me, items, ct), full ? items[^1].ServerReceivedAt.ToString("O") : null,
            full ? TimeIdCursor.Encode(items[^1].ServerReceivedAt, items[^1].Id) : null);
    }

    /// <summary>Gửi tin nhắn (kể cả trả lời / chuyển tiếp). Idempotent theo Id do app sinh: gửi lại / bấm hai lần / mất mạng giữa chừng không tạo bản trùng.</summary>
    public async Task<MessageDto> SendAsync(Guid me, Guid conversationId, SendMessageRequest req, CancellationToken ct)
    {
        // Trần độ dài (không truy vấn) cho tin tự soạn; tin chuyển tiếp được kiểm tra lại trên nội dung CUỐI sau khi lấy nguồn.
        if (req.ForwardFromMessageId is null && req.Type == MessageType.Text) ContentRules.MaxChars(req.Content, Limits.MessageMaxChars, "content", "Tin nhắn");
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
            // Chuyển tiếp: nguồn phải là tin mình ĐỌC được — thành viên phòng nguồn, chưa thu hồi, chưa xoá phía mình, người gửi không chặn
            // nhau với mình (cùng điều kiện với danh sách tin). Không phải thành viên phòng nguồn → 403 (hợp đồng cũ), không trả nội dung.
            var srcConv = await db.Set<Message>().AsNoTracking().Where(m => m.Id == srcId).Select(m => (Guid?)m.ConversationId).FirstOrDefaultAsync(ct)
                ?? throw AppException.NotFound("Không tìm thấy tin nhắn cần chuyển tiếp");
            await EnsureMemberAsync(me, srcConv, ct);
            var src = await Visible(me, db.Set<Message>().AsNoTracking()).FirstOrDefaultAsync(m => m.Id == srcId, ct)
                ?? throw AppException.NotFound("Không tìm thấy tin nhắn cần chuyển tiếp");
            if (src.RecalledAt is not null) throw Conflict("Tin nhắn đã được thu hồi, không thể chuyển tiếp");
            if (src.Type is not (MessageType.Text or MessageType.Image)) throw AppException.Validation(new { forwardFromMessageId = "Không chuyển tiếp được loại tin này" });
            type = src.Type;
            content = src.Content;
            forwarded = true;
        }
        // Giới hạn áp trên nội dung CUỐI (tin cũ trước khi có trần có thể dài hơn → không chuyển tiếp được, không tự cắt).
        if (type == MessageType.Text) ContentRules.MaxChars(content, Limits.MessageMaxChars, "content", "Tin nhắn");
        if (string.IsNullOrWhiteSpace(content)) throw AppException.Validation(new { content = "Tin nhắn trống" });
        if (type is not (MessageType.Text or MessageType.Image)) throw AppException.Validation(new { type = "Loại tin không hợp lệ" });
        if (type == MessageType.Image)
        {
            // Ảnh gửi mới phải do chính mình tải lên (ảnh có thể đang chờ tải lên khi offline → chưa có bản ghi thì cho qua;
            // lúc tải lên server buộc chủ file là người tải). Không cho gắn mã ảnh riêng tư của người khác để "mượn" quyền xem.
            if (!Guid.TryParse(content, out var fid) || fid == Guid.Empty)
                throw new LimitException(ErrorCodes.AttachmentInvalid, "Ảnh không hợp lệ", 422, "content", retryable: false);
            var file = await db.Set<StoredFile>().IgnoreQueryFilters().AsNoTracking().Where(f => f.Id == fid)
                .Select(f => new { f.UserId, f.DeletedAt }).FirstOrDefaultAsync(ct);
            if (!forwarded && file is not null && file.UserId != me) throw AppException.Forbidden("Không thể gửi ảnh này");
            // Ảnh đã xoá; hoặc chuyển tiếp ảnh chưa có trên máy chủ (nguồn chỉ là liên kết chờ của người khác) → không nhận.
            // Ảnh tự gửi chưa tải xong (offline) vẫn nhận: liên kết chờ gắn với NGƯỜI GỬI — FileService chỉ mở ảnh qua tin này khi
            // chủ tệp sau khi tải lên đúng là người gửi (xem CanAccessAsync), nên Id bị người khác chiếm không lộ nội dung.
            if (file is { DeletedAt: not null } || (forwarded && file is null))
                throw new LimitException(ErrorCodes.AttachmentInvalid, "Ảnh không còn tồn tại", 422, "content", retryable: false);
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
        // Thông báo đẩy: ghi hàng đợi CÙNG giao dịch với tin (mất điện / API khởi động lại sau commit vẫn còn việc để gửi).
        // Tắt tiếng / chặn / cài đặt thông báo được xét lúc worker gửi.
        var members = await MemberIdsAsync(conversationId, ct);
        foreach (var uid in members.Where(u => u != me))
            db.Set<PushOutbox>().Add(new PushOutbox { Id = Guid.CreateVersion7(), MessageId = msg.Id, RecipientUserId = uid, NextAttemptAt = now });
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

        pushSignal?.Notify();
        var dto = (await MapAsync(me, [msg], ct))[0];
        // Bản phát cho mọi thành viên không mang trạng thái riêng của người gửi (ẩn phía tôi / cảm xúc của tôi)
        var shared = dto.ReplyTo is { IsHidden: true } ? (await MapAsync(Guid.Empty, [msg], ct))[0] : dto;
        await realtime.ToUsersChatAsync(members, "MessageReceived", shared, ct);
        return dto;
    }

    internal static (bool Enabled, bool HidePreview) ParseChatNotifyPrefs(string? json)
    {
        if (string.IsNullOrWhiteSpace(json)) return (true, false);
        try
        {
            using var doc = System.Text.Json.JsonDocument.Parse(json);
            var root = doc.RootElement;
            if (root.TryGetProperty("enabled", out var en) && en.ValueKind == System.Text.Json.JsonValueKind.False)
                return (false, false);
            if (root.TryGetProperty("kinds", out var kinds) && kinds.TryGetProperty("chat", out var chat) &&
                chat.TryGetProperty("enabled", out var chatEn) && chatEn.ValueKind == System.Text.Json.JsonValueKind.False)
                return (false, false);
            var hide = root.TryGetProperty("hideLockScreenPreview", out var hp) && hp.ValueKind == System.Text.Json.JsonValueKind.True;
            return (true, hide);
        }
        catch
        {
            return (true, false);
        }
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
        // Map V5: thu hồi tin địa điểm = thu hồi luôn địa điểm (bản đồ bạn bè, tải lại, kết nối lại đều không còn)
        var places = msg.Type == MessageType.Location ? await SharedPlaceService.RevokeForMessageAsync(db, messageId, ct) : [];
        await db.SaveChangesAsync(ct);

        var dto = ToDto(msg);
        var members = await MemberIdsAsync(conversationId, ct);
        await realtime.ToUsersChatAsync(members, "MessageUpdated", dto, ct);
        foreach (var p in places)
            await SafeRealtimeAsync(members, "SharedPlaceRemoved", new { id = p.Id, kind = p.Kind, conversationId, postId = (Guid?)null, messageId = (Guid?)messageId }, ct);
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

    // ----- Quản lý nhóm chat (GC05–GC09, GC13) -----

    public async Task<ConversationDto> GetAsync(Guid me, Guid conversationId, CancellationToken ct)
    {
        var mine = await db.Set<ConversationMember>().AsNoTracking()
            .FirstOrDefaultAsync(m => m.ConversationId == conversationId && m.MemberUserId == me, ct)
            ?? throw AppException.Forbidden("Không có quyền truy cập cuộc trò chuyện");
        var conv = await db.Set<Conversation>().AsNoTracking().FirstOrDefaultAsync(c => c.Id == conversationId, ct)
            ?? throw AppException.NotFound("Không tìm thấy cuộc trò chuyện");
        return (await BuildConversationDtosAsync(me, [conv], [mine], ct))[0];
    }

    public async Task<List<ConversationMemberDto>> MembersAsync(Guid me, Guid conversationId, CancellationToken ct)
    {
        var (_, _) = await RequireGroupMemberAsync(me, conversationId, ct);
        var members = await db.Set<ConversationMember>().AsNoTracking()
            .Where(m => m.ConversationId == conversationId)
            .ToListAsync(ct);
        var users = await lookup.UsersAsync(members.Select(m => m.MemberUserId), ct);
        return members
            .OrderBy(m => m.Role == MemberRole.Owner ? 0 : m.Role == MemberRole.Admin ? 1 : 2)
            .Select(m =>
            {
                var u = users[m.MemberUserId];
                return new ConversationMemberDto(u.Id, u.Username, u.DisplayName, u.AvatarFileId, u.IsOnline, u.LastSeenAt, m.Role);
            })
            .ToList();
    }

    /// <summary>Chạy [body] trong transaction giữ khoá ứng dụng [resource] (CSDL không quan hệ trong test: chạy thẳng).</summary>
    private async Task InUserLockAsync(string resource, Func<Task> body, CancellationToken ct)
    {
        if (!db.IsRelationalDatabase)
        {
            await body();
            return;
        }
        var strategy = db.Database.CreateExecutionStrategy();
        await strategy.ExecuteAsync(async () =>
        {
            await using var tx = await db.Database.BeginTransactionAsync(ct);
            await db.AcquireAppLockAsync(resource, ct);
            await body();
            await tx.CommitAsync(ct);
        });
    }

    public async Task<ConversationDto> UpdateGroupAsync(Guid me, Guid conversationId, UpdateGroupRequest req, CancellationToken ct)
    {
        var (conv, mine) = await RequireGroupMemberAsync(me, conversationId, ct, tracking: true);
        if (mine.Role is not (MemberRole.Owner or MemberRole.Admin))
            throw AppException.Forbidden("Chỉ trưởng nhóm hoặc quản trị viên mới được sửa thông tin nhóm");

        if (req.Name is not null)
        {
            var trimmed = req.Name.Trim();
            if (trimmed.Length == 0) throw AppException.Validation(new { name = "Tên nhóm không được để trống" });
            if (trimmed != conv.Name) CheckGroupName(trimmed);
            conv.Name = trimmed;
        }
        if (req.ClearAvatar)
        {
            conv.AvatarFileId = null;
        }
        else if (req.AvatarFileId is { } fid)
        {
            var ownsFile = await db.Set<StoredFile>().AsNoTracking().AnyAsync(f => f.Id == fid && f.UserId == me, ct);
            if (!ownsFile) throw AppException.Forbidden("Không thể sử dụng ảnh này");
            conv.AvatarFileId = fid;
        }

        await db.SaveChangesAsync(ct);
        var dto = (await BuildConversationDtosAsync(me, [conv], [mine], ct))[0];
        var memberIds = await db.Set<ConversationMember>().AsNoTracking()
            .Where(m => m.ConversationId == conversationId).Select(m => m.MemberUserId).ToListAsync(ct);
        await SafeRealtimeAsync(memberIds, "ConversationUpdated", dto, ct);
        return dto;
    }

    public async Task<ConversationDto> AddMembersAsync(Guid me, Guid conversationId, AddMembersRequest req, CancellationToken ct)
    {
        var (conv, mine) = await RequireGroupMemberAsync(me, conversationId, ct);
        if (mine.Role is not (MemberRole.Owner or MemberRole.Admin))
            throw AppException.Forbidden("Chỉ trưởng nhóm hoặc quản trị viên mới được thêm thành viên");

        ContentRules.MaxItems(req.MemberIds, Limits.GroupMaxMembersPerRequest, "memberIds", "Số thành viên thêm mỗi lần");
        var candidates = req.MemberIds?.Where(id => id != Guid.Empty && id != me).Distinct().ToList() ?? [];
        if (candidates.Count == 0) throw AppException.Validation(new { memberIds = "Chọn ít nhất 1 người bạn để thêm" });

        var friends = await lookup.FriendIdsAsync(me, ct);
        if (candidates.Any(id => !friends.Contains(id)))
            throw AppException.Validation(new { memberIds = "Một số người dùng không còn là bạn bè, vui lòng chọn lại" });

        var existingIds = (await db.Set<ConversationMember>().AsNoTracking()
            .Where(m => m.ConversationId == conversationId)
            .Select(m => m.MemberUserId)
            .ToListAsync(ct)).ToHashSet();

        var toAdd = candidates.Where(id => !existingIds.Contains(id)).ToList();
        if (toAdd.Count == 0) throw AppException.Validation(new { memberIds = "Các thành viên đã ở trong nhóm" });

        foreach (var uid in toAdd)
            db.Set<ConversationMember>().Add(new ConversationMember { Id = Guid.CreateVersion7(), ConversationId = conversationId, MemberUserId = uid, Role = MemberRole.Editor });

        try
        {
            await db.SaveChangesAsync(ct);
        }
        catch (DbUpdateException)
        {
            db.ChangeTracker.Clear();
        }

        var dto = (await BuildConversationDtosAsync(me, [conv], [mine], ct))[0];
        await SafeRealtimeAsync(toAdd, "ConversationCreated", dto, ct);
        await SafeRealtimeAsync(existingIds.ToList(), "ConversationMembersChanged", dto, ct);
        return dto;
    }

    public async Task<ConversationDto> RemoveMemberAsync(Guid me, Guid conversationId, Guid targetUserId, CancellationToken ct)
    {
        if (targetUserId == me) throw AppException.Validation(new { userId = "Dùng chức năng rời nhóm để tự rời" });
        var (conv, mine) = await RequireGroupMemberAsync(me, conversationId, ct);
        if (mine.Role is not (MemberRole.Owner or MemberRole.Admin))
            throw AppException.Forbidden("Chỉ trưởng nhóm hoặc quản trị viên mới được xoá thành viên");

        var target = await db.Set<ConversationMember>()
            .FirstOrDefaultAsync(m => m.ConversationId == conversationId && m.MemberUserId == targetUserId, ct)
            ?? throw AppException.NotFound("Thành viên không còn trong nhóm");
        if (target.Role == MemberRole.Owner)
            throw Conflict("Không thể xoá trưởng nhóm; cần chuyển quyền trưởng nhóm trước");
        if (mine.Role == MemberRole.Admin && target.Role == MemberRole.Admin)
            throw AppException.Forbidden("Quản trị viên không thể xoá quản trị viên khác");

        db.Set<ConversationMember>().Remove(target);
        await db.SaveChangesAsync(ct);

        var dto = (await BuildConversationDtosAsync(me, [conv], [mine], ct))[0];
        var remaining = await db.Set<ConversationMember>().AsNoTracking()
            .Where(m => m.ConversationId == conversationId).Select(m => m.MemberUserId).ToListAsync(ct);
        await SafeRemoveFromConversationAsync([targetUserId], conversationId, ct);
        await SafeRealtimeAsync([targetUserId], "ConversationRemoved", new { conversationId }, ct);
        await SafeRealtimeAsync(remaining, "ConversationMembersChanged", dto, ct);
        await LiveShareService.OnLeftConversationAsync(db, lookup, realtime, targetUserId, conversationId, ct); // Map V6: dừng / cắt vị trí trực tiếp
        return dto;
    }

    public async Task LeaveGroupAsync(Guid me, Guid conversationId, CancellationToken ct)
    {
        var (conv, mine) = await RequireGroupMemberAsync(me, conversationId, ct, tracking: true);
        var others = await db.Set<ConversationMember>()
            .Where(m => m.ConversationId == conversationId && m.MemberUserId != me)
            .ToListAsync(ct);

        if (mine.Role == MemberRole.Owner && others.Count > 0)
            throw Conflict("Bạn là trưởng nhóm; vui lòng chuyển quyền trưởng nhóm trước khi rời nhóm");

        var now = DateTimeOffset.UtcNow;
        mine.DeletedAt = now;
        if (others.Count == 0) conv.DeletedAt = now;
        await db.SaveChangesAsync(ct);

        await SafeRemoveFromConversationAsync([me], conversationId, ct);
        await SafeRealtimeAsync([me], "ConversationRemoved", new { conversationId }, ct);
        await LiveShareService.OnLeftConversationAsync(db, lookup, realtime, me, conversationId, ct); // Map V6: dừng / cắt vị trí trực tiếp
        if (others.Count > 0)
        {
            var firstOther = others[0];
            var dto = (await BuildConversationDtosAsync(firstOther.MemberUserId, [conv], [firstOther], ct))[0];
            await SafeRealtimeAsync(others.Select(x => x.MemberUserId).ToList(), "ConversationMembersChanged", dto, ct);
        }
    }

    public async Task<ConversationDto> TransferOwnerAsync(Guid me, Guid conversationId, TransferOwnerRequest req, CancellationToken ct)
    {
        if (req.NewOwnerUserId == Guid.Empty || req.NewOwnerUserId == me)
            throw AppException.Validation(new { newOwnerUserId = "Chọn thành viên khác để chuyển quyền" });

        var (conv, mine) = await RequireGroupMemberAsync(me, conversationId, ct, tracking: true);
        if (mine.Role != MemberRole.Owner)
            throw AppException.Forbidden("Chỉ trưởng nhóm mới có thể chuyển quyền trưởng nhóm");

        var target = await db.Set<ConversationMember>()
            .FirstOrDefaultAsync(m => m.ConversationId == conversationId && m.MemberUserId == req.NewOwnerUserId, ct)
            ?? throw AppException.NotFound("Thành viên không còn trong nhóm");

        mine.Role = MemberRole.Editor;
        target.Role = MemberRole.Owner;
        conv.CreatedByUserId = target.MemberUserId;
        await db.SaveChangesAsync(ct);

        var dto = (await BuildConversationDtosAsync(me, [conv], [mine], ct))[0];
        var memberIds = await db.Set<ConversationMember>().AsNoTracking()
            .Where(m => m.ConversationId == conversationId).Select(m => m.MemberUserId).ToListAsync(ct);
        await SafeRealtimeAsync(memberIds, "ConversationMembersChanged", dto, ct);
        return dto;
    }

    public async Task<ConversationDto> SetMemberRoleAsync(Guid me, Guid conversationId, Guid targetUserId, SetMemberRoleRequest req, CancellationToken ct)
    {
        if (targetUserId == me) throw AppException.Validation(new { userId = "Không thể tự đổi vai trò của chính mình" });
        if (req.Role is not (MemberRole.Admin or MemberRole.Editor))
            throw AppException.Validation(new { role = "Chỉ cấp hoặc thu hồi quyền quản trị viên" });

        var (conv, mine) = await RequireGroupMemberAsync(me, conversationId, ct);
        if (mine.Role != MemberRole.Owner)
            throw AppException.Forbidden("Chỉ trưởng nhóm mới được phân quyền quản trị viên");

        var target = await db.Set<ConversationMember>()
            .FirstOrDefaultAsync(m => m.ConversationId == conversationId && m.MemberUserId == targetUserId, ct)
            ?? throw AppException.NotFound("Thành viên không còn trong nhóm");
        if (target.Role == MemberRole.Owner) throw Conflict("Không thể đổi vai trò trưởng nhóm");

        target.Role = req.Role;
        await db.SaveChangesAsync(ct);

        var dto = (await BuildConversationDtosAsync(me, [conv], [mine], ct))[0];
        var memberIds = await db.Set<ConversationMember>().AsNoTracking()
            .Where(m => m.ConversationId == conversationId).Select(m => m.MemberUserId).ToListAsync(ct);
        await SafeRealtimeAsync(memberIds, "ConversationMembersChanged", dto, ct);
        return dto;
    }

    public async Task SetMuteAsync(Guid me, Guid conversationId, bool isMuted, CancellationToken ct)
    {
        var mine = await db.Set<ConversationMember>()
            .FirstOrDefaultAsync(m => m.ConversationId == conversationId && m.MemberUserId == me, ct)
            ?? throw AppException.Forbidden("Không có quyền truy cập cuộc trò chuyện");
        mine.IsMuted = isMuted;
        await db.SaveChangesAsync(ct);
    }

    public async Task DisbandGroupAsync(Guid me, Guid conversationId, CancellationToken ct)
    {
        var (conv, mine) = await RequireGroupMemberAsync(me, conversationId, ct, tracking: true);
        if (mine.Role != MemberRole.Owner)
            throw AppException.Forbidden("Chỉ trưởng nhóm mới được giải tán nhóm");

        var all = await db.Set<ConversationMember>().Where(m => m.ConversationId == conversationId).ToListAsync(ct);
        var ids = all.Select(m => m.MemberUserId).ToList();
        var now = DateTimeOffset.UtcNow;
        foreach (var m in all) m.DeletedAt = now;
        conv.DeletedAt = now;
        await db.SaveChangesAsync(ct);

        await SafeRemoveFromConversationAsync(ids, conversationId, ct);
        await SafeRealtimeAsync(ids, "ConversationRemoved", new { conversationId }, ct);
        await LiveShareService.OnConversationClosedAsync(db, lookup, realtime, conversationId, ids, ct); // Map V6
    }

    private async Task<(Conversation Conv, ConversationMember Mine)> RequireGroupMemberAsync(
        Guid me, Guid conversationId, CancellationToken ct, bool tracking = false)
    {
        var mq = db.Set<ConversationMember>().Where(m => m.ConversationId == conversationId && m.MemberUserId == me);
        var mine = await (tracking ? mq : mq.AsNoTracking()).FirstOrDefaultAsync(ct)
            ?? throw AppException.Forbidden("Không có quyền truy cập nhóm này");
        var cq = db.Set<Conversation>().Where(c => c.Id == conversationId);
        var conv = await (tracking ? cq : cq.AsNoTracking()).FirstOrDefaultAsync(ct)
            ?? throw AppException.NotFound("Không tìm thấy nhóm");
        if (conv.Type != ConversationType.Group) throw Conflict("Chỉ áp dụng cho nhóm chat");
        return (conv, mine);
    }

    private async Task SafeRealtimeAsync(IReadOnlyCollection<Guid> userIds, string method, object payload, CancellationToken ct)
    {
        if (userIds.Count == 0) return;
        try
        {
            await realtime.ToUsersChatAsync(userIds, method, payload, ct);
        }
        catch
        {
            // Lỗi SignalR không được làm thất bại thao tác đã commit xuống DB.
        }
    }

    /// <summary>Gỡ mọi kết nối SignalR của người không còn là thành viên khỏi nhóm realtime của phòng (không nhận / phát "đang gõ" nữa).</summary>
    private async Task SafeRemoveFromConversationAsync(IReadOnlyCollection<Guid> userIds, Guid conversationId, CancellationToken ct)
    {
        if (userIds.Count == 0) return;
        try
        {
            await realtime.RemoveFromConversationAsync(userIds, conversationId, ct);
        }
        catch
        {
            // Không làm thất bại thao tác đã commit; hub vẫn kiểm tra tư cách thành viên trước khi phát "đang gõ".
        }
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
        if (!await IsMemberAsync(me, conversationId, ct))
            throw AppException.Forbidden("Bạn không thuộc cuộc trò chuyện này");
    }

    /// <summary>Đang là thành viên (dòng thành viên chưa xoá mềm — rời / bị xoá / giải tán đều mất tư cách).</summary>
    public Task<bool> IsMemberAsync(Guid me, Guid conversationId, CancellationToken ct)
        => db.Set<ConversationMember>().AnyAsync(m => m.ConversationId == conversationId && m.MemberUserId == me, ct);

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
        => q.Where(m => !db.Set<MessageHide>().Any(h => h.MessageId == m.Id && h.UserId == me)
            && !db.Set<Friendship>().Any(f => f.Status == FriendshipStatus.Blocked &&
                ((f.RequesterId == me && f.AddresseeId == m.SenderId) || (f.AddresseeId == me && f.RequesterId == m.SenderId))));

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
        // Map V5: tin địa điểm → địa điểm theo quyền hiện tại của người xem (đã thu hồi → không có, app hiện "không còn được chia sẻ")
        var locIds = items.Where(m => m.Type == MessageType.Location && m.RecalledAt is null).Select(m => m.Id).ToList();
        var places = await SharedPlaceService.ForMessagesAsync(db, me, locIds, ct);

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
                SharedPlace = places.GetValueOrDefault(m.Id),
            };
        }).ToList();
    }

    internal static MessageDto ToDto(Message m) => m.RecalledAt is not null
        ? new(m.Id, m.ConversationId, m.SenderId, MessageType.Text, RecalledText, null, m.ClientSentAt, m.ServerReceivedAt,
            IsRecalled: true, RecalledAt: m.RecalledAt, Reactions: [])
        : new(m.Id, m.ConversationId, m.SenderId, m.Type, m.Content, m.ReplyToMessageId, m.ClientSentAt, m.ServerReceivedAt,
            IsForwarded: m.IsForwarded);
}
