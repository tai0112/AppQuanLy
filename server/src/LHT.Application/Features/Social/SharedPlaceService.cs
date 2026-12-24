using System.Data.SqlTypes;
using LHT.Application.Abstractions;
using LHT.Application.Common;
using LHT.Domain.Entities;
using LHT.Domain.Enums;
using Microsoft.EntityFrameworkCore;

namespace LHT.Application.Features.Social;

/// <summary>
/// Map V5 — địa điểm chia sẻ: ghim tĩnh / điểm hẹn / bình chọn trong phòng chat, địa điểm chung của nhóm, check-in gắn bài viết,
/// bản đồ bạn bè. Kho riêng (<see cref="SharedPlace"/>), chỉ tạo khi người dùng bấm gửi — không đọc giao dịch, nơi quen, chuyến đi, vùng.
///
/// Quyền (kiểm ở MỌI lối đọc / ghi / realtime, đọc lại CSDL mỗi lần nên rời nhóm / bị xoá / đổi quyền / chặn có hiệu lực ngay,
/// kể cả với client kết nối lại sau khi lỡ sự kiện):
///  - Phòng chat: phải đang là thành viên; người có chặn (bất kỳ chiều) với người gửi không thấy, không nhận sự kiện; 1-1 bị chặn → không gửi được.
///  - Check-in: theo đúng quyền xem bài hiện tại (<see cref="PostAccess"/>); xoá bài / đổi đối tượng / huỷ kết bạn → mất ngay.
///  - Sửa / đóng / thu hồi của người khác: người tạo, hoặc trưởng nhóm / quản trị viên của nhóm (đọc vai trò lúc thao tác).
///  - Người tạo luôn thu hồi được dữ liệu của mình (kể cả đã rời nhóm). Thu hồi = xoá mềm + thu hồi tin mang địa điểm.
/// Sự kiện realtime (<c>MessageReceived</c>, <c>SharedPlaceUpdated</c>, <c>SharedPlaceRemoved</c>) gửi riêng từng người nhận hợp lệ.
/// </summary>
public class SharedPlaceService(IAppDbContext db, SocialLookup lookup, IRealtimeNotifier realtime, IPushOutboxSignal? pushSignal = null, TimeProvider? clock = null)
{
    /// <summary>Câu dự phòng cho app cũ (hiện như tin chữ) và thông báo đẩy — KHÔNG chứa tên / toạ độ.</summary>
    public const string PinFallback = "📍 Đã chia sẻ một địa điểm · cập nhật LinTin để xem";
    public const string MeetingFallback = "📅 Đã tạo một điểm hẹn · cập nhật LinTin để xem";
    public const string VoteFallback = "🗳️ Đã tạo bình chọn địa điểm · cập nhật LinTin để xem";

    public const int NameMax = 150, AddressMax = 300, NoteMax = 500, OptionsMin = 2, OptionsMax = 10, GroupPlacesMax = 200, ListMax = 200, FriendMapMax = 500;

    private DateTimeOffset Now => (clock ?? TimeProvider.System).GetUtcNow();

    public static string FallbackText(SharedPlaceKind kind) => kind switch
    {
        SharedPlaceKind.Meeting => MeetingFallback,
        SharedPlaceKind.Vote => VoteFallback,
        _ => PinFallback,
    };

    // ───────────────────────────── Tạo trong phòng chat (mang tin nhắn)

    public Task<MessageDto> SharePinAsync(Guid me, Guid conversationId, SharePlaceRequest req, CancellationToken ct)
        => CreateInRoomAsync(me, conversationId, SharedPlaceKind.Pin, req, ct);

    public Task<MessageDto> CreateMeetingAsync(Guid me, Guid conversationId, SharePlaceRequest req, CancellationToken ct)
        => CreateInRoomAsync(me, conversationId, SharedPlaceKind.Meeting, req, ct);

    public Task<MessageDto> CreateVoteAsync(Guid me, Guid conversationId, SharePlaceRequest req, CancellationToken ct)
        => CreateInRoomAsync(me, conversationId, SharedPlaceKind.Vote, req, ct);

    private async Task<MessageDto> CreateInRoomAsync(Guid me, Guid conversationId, SharedPlaceKind kind, SharePlaceRequest req, CancellationToken ct)
    {
        if (req.Id == Guid.Empty) throw AppException.Validation(new { id = "Bắt buộc" });
        var input = Validate(kind, req, Now);
        await EnsureMemberAsync(me, conversationId, ct);

        var existing = await db.Set<SharedPlace>().IgnoreQueryFilters().AsNoTracking().FirstOrDefaultAsync(s => s.Id == req.Id, ct);
        if (existing is not null) return await ExistingMessageAsync(me, conversationId, kind, existing, ct);
        await EnsureNotBlockedDirectAsync(me, conversationId, ct);

        var now = Now;
        var message = new Message
        {
            Id = Guid.CreateVersion7(), ConversationId = conversationId, SenderId = me, Type = MessageType.Location, Content = FallbackText(kind),
            ClientSentAt = req.ClientSentAt ?? now, ServerReceivedAt = now,
        };
        var share = input.ToEntity(req.Id, me, kind);
        share.ConversationId = conversationId;
        share.MessageId = message.Id;
        db.Set<Message>().Add(message);
        db.Set<SharedPlace>().Add(share);
        var order = 0;
        foreach (var o in input.Options)
            db.Set<SharedPlaceOption>().Add(new SharedPlaceOption
            {
                Id = Guid.CreateVersion7(), SharedPlaceId = share.Id, ProposedByUserId = me, Name = o.Name, Address = o.Address,
                Latitude = o.Lat, Longitude = o.Lng, Precision = o.Precision, SortOrder = order++,
            });
        var conv = await db.Set<Conversation>().FirstAsync(c => c.Id == conversationId, ct);
        conv.LastMessageId = message.Id;
        conv.LastMessageAt = now;
        var mine = await db.Set<ConversationMember>().FirstAsync(m => m.ConversationId == conversationId && m.MemberUserId == me, ct);
        mine.LastReadMessageId = message.Id;
        // Người nhận = thành viên hiện tại trừ người có chặn với người gửi (không đẩy thông báo, không realtime tới / từ họ).
        var recipients = await RoomRecipientsAsync(conversationId, me, ct);
        foreach (var uid in recipients.Where(u => u != me))
            db.Set<PushOutbox>().Add(new PushOutbox { Id = Guid.CreateVersion7(), MessageId = message.Id, RecipientUserId = uid, NextAttemptAt = now });
        try
        {
            await db.SaveChangesAsync(ct);
        }
        catch (DbUpdateException)
        {
            // Hai yêu cầu cùng Id song song: bản kia đã ghi → trả đúng bản đó, không tạo trùng / không phát sự kiện lần hai.
            db.ChangeTracker.Clear();
            var winner = await db.Set<SharedPlace>().IgnoreQueryFilters().AsNoTracking().FirstOrDefaultAsync(s => s.Id == req.Id, ct);
            if (winner is null) throw;
            return await ExistingMessageAsync(me, conversationId, kind, winner, ct);
        }

        pushSignal?.Notify();
        var dtos = await BuildAsync(db, [share], recipients.Append(me).Distinct().ToList(), ct);
        foreach (var uid in recipients)
            await SafeChatAsync([uid], "MessageReceived", ToMessageDto(message, dtos.GetValueOrDefault((uid, share.Id))), ct);
        return ToMessageDto(message, dtos.GetValueOrDefault((me, share.Id)));
    }

    private async Task<MessageDto> ExistingMessageAsync(Guid me, Guid conversationId, SharedPlaceKind kind, SharedPlace existing, CancellationToken ct)
    {
        if (existing.UserId != me || existing.ConversationId != conversationId || existing.Kind != kind || existing.DeletedAt is not null || existing.MessageId is null)
            throw Conflict("Mã địa điểm đã được dùng");
        var msg = await db.Set<Message>().IgnoreQueryFilters().AsNoTracking().FirstAsync(m => m.Id == existing.MessageId, ct);
        var dtos = await BuildAsync(db, [existing], [me], ct);
        return ToMessageDto(msg, dtos.GetValueOrDefault((me, existing.Id)));
    }

    // ───────────────────────────── Địa điểm chung của nhóm (không mang tin nhắn)

    public async Task<SharedPlaceDto> AddGroupPlaceAsync(Guid me, Guid conversationId, SharePlaceRequest req, CancellationToken ct)
    {
        if (req.Id == Guid.Empty) throw AppException.Validation(new { id = "Bắt buộc" });
        var input = Validate(SharedPlaceKind.GroupPlace, req, Now);
        await EnsureMemberAsync(me, conversationId, ct);
        var existing = await db.Set<SharedPlace>().IgnoreQueryFilters().AsNoTracking().FirstOrDefaultAsync(s => s.Id == req.Id, ct);
        if (existing is not null)
        {
            if (existing.UserId != me || existing.ConversationId != conversationId || existing.Kind != SharedPlaceKind.GroupPlace || existing.DeletedAt is not null)
                throw Conflict("Mã địa điểm đã được dùng");
            return (await BuildAsync(db, [existing], [me], ct))[(me, existing.Id)];
        }
        await EnsureNotBlockedDirectAsync(me, conversationId, ct);
        var count = await db.Set<SharedPlace>().CountAsync(s => s.ConversationId == conversationId && s.Kind == SharedPlaceKind.GroupPlace, ct);
        if (count >= GroupPlacesMax)
            throw new LimitException(ErrorCodes.TooManyItems, $"Mỗi nhóm tối đa {GroupPlacesMax} địa điểm chung", 422, "id", GroupPlacesMax, "items", retryable: false);

        var share = input.ToEntity(req.Id, me, SharedPlaceKind.GroupPlace);
        share.ConversationId = conversationId;
        db.Set<SharedPlace>().Add(share);
        try
        {
            await db.SaveChangesAsync(ct);
        }
        catch (DbUpdateException)
        {
            db.ChangeTracker.Clear();
            var winner = await db.Set<SharedPlace>().IgnoreQueryFilters().AsNoTracking().FirstOrDefaultAsync(s => s.Id == req.Id, ct);
            if (winner is null || winner.UserId != me || winner.DeletedAt is not null) throw;
            return (await BuildAsync(db, [winner], [me], ct))[(me, winner.Id)];
        }
        return await BroadcastUpdatedAsync(me, share, ct);
    }

    // ───────────────────────────── Check-in gắn bài viết

    /// <summary>Gắn / đổi check-in của bài (chỉ tác giả; một check-in mỗi bài). Người xem = đúng quyền xem bài hiện tại.</summary>
    public async Task<SharedPlaceDto> SetCheckInAsync(Guid me, Guid postId, SharePlaceRequest req, CancellationToken ct)
    {
        if (req.Id == Guid.Empty) throw AppException.Validation(new { id = "Bắt buộc" });
        var input = Validate(SharedPlaceKind.CheckIn, req, Now);
        var post = await db.Set<Post>().AsNoTracking().FirstOrDefaultAsync(p => p.Id == postId, ct) ?? throw AppException.NotFound("Bài viết không còn tồn tại");
        if (post.AuthorId != me) throw AppException.Forbidden("Chỉ tác giả mới gắn check-in cho bài viết");

        var current = await db.Set<SharedPlace>().FirstOrDefaultAsync(s => s.PostId == postId && s.Kind == SharedPlaceKind.CheckIn, ct);
        if (current is null)
        {
            if (await db.Set<SharedPlace>().IgnoreQueryFilters().AnyAsync(s => s.Id == req.Id, ct)) throw Conflict("Mã địa điểm đã được dùng");
            current = input.ToEntity(req.Id, me, SharedPlaceKind.CheckIn);
            current.PostId = postId;
            db.Set<SharedPlace>().Add(current);
        }
        else
        {
            current.Name = input.Name;
            current.Address = input.Address;
            current.Latitude = input.Lat;
            current.Longitude = input.Lng;
            current.Precision = input.Precision;
            current.Note = input.Note;
        }
        if (db.ChangeTracker.HasChanges()) await db.SaveChangesAsync(ct);
        return await BroadcastUpdatedAsync(me, current, ct);
    }

    public async Task RemoveCheckInAsync(Guid me, Guid postId, CancellationToken ct)
    {
        var post = await db.Set<Post>().AsNoTracking().FirstOrDefaultAsync(p => p.Id == postId, ct) ?? throw AppException.NotFound("Bài viết không còn tồn tại");
        if (post.AuthorId != me) throw AppException.Forbidden("Chỉ tác giả mới gỡ được check-in");
        var current = await db.Set<SharedPlace>().FirstOrDefaultAsync(s => s.PostId == postId && s.Kind == SharedPlaceKind.CheckIn, ct);
        if (current is null) return;
        await RevokeCoreAsync(current, ct);
    }

    // ───────────────────────────── Đọc

    public async Task<SharedPlaceDto> GetAsync(Guid me, Guid id, CancellationToken ct)
    {
        var share = await LoadVisibleAsync(me, id, tracking: false, ct);
        return (await BuildAsync(db, [share], [me], ct))[(me, share.Id)];
    }

    /// <summary>Tải lại (sau khi mở phòng / kết nối lại): địa điểm còn hiệu lực trong phòng mà mình đang được xem. Không còn là thành viên → 403.</summary>
    public async Task<List<SharedPlaceDto>> ListForConversationAsync(Guid me, Guid conversationId, SharedPlaceKind? kind, CancellationToken ct)
    {
        await EnsureMemberAsync(me, conversationId, ct);
        var blocked = await lookup.BlockedIdsAsync(me, ct);
        var q = db.Set<SharedPlace>().AsNoTracking().Where(s => s.ConversationId == conversationId && !blocked.Contains(s.UserId));
        if (kind is { } k) q = q.Where(s => s.Kind == k);
        var rows = await q.OrderByDescending(s => s.CreatedAt).ThenByDescending(s => s.Id).Take(ListMax).ToListAsync(ct);
        var dtos = await BuildAsync(db, rows, [me], ct);
        return rows.Select(r => dtos[(me, r.Id)]).ToList();
    }

    /// <summary>
    /// Bản đồ bạn bè: CHỈ địa điểm có toạ độ do bạn bè hiện tại (không chặn nhau) chủ động chia sẻ — ghim / điểm hẹn / địa điểm chung trong
    /// phòng mình đang là thành viên, check-in trên bài mình đang được xem. Không đọc bất kỳ bảng tài chính / nơi quen / chuyến đi nào.
    /// </summary>
    public async Task<List<FriendMapItemDto>> FriendMapAsync(Guid me, CancellationToken ct)
    {
        var blocked = await lookup.BlockedIdsAsync(me, ct);
        var friends = (await lookup.FriendIdsAsync(me, ct)).Except(blocked).ToList();
        if (friends.Count == 0) return [];
        var myRooms = db.Set<ConversationMember>().Where(m => m.MemberUserId == me).Select(m => m.ConversationId);
        var room = await db.Set<SharedPlace>().AsNoTracking()
            .Where(s => s.ConversationId != null && myRooms.Contains(s.ConversationId.Value) && friends.Contains(s.UserId)
                && (s.Kind == SharedPlaceKind.Pin || s.Kind == SharedPlaceKind.Meeting || s.Kind == SharedPlaceKind.GroupPlace)
                && s.Latitude != null && s.Longitude != null)
            .OrderByDescending(s => s.CreatedAt).ThenByDescending(s => s.Id).Take(FriendMapMax).ToListAsync(ct);
        var checkIns = await (from s in db.Set<SharedPlace>().AsNoTracking()
                              join p in db.Set<Post>().AsNoTracking() on s.PostId equals p.Id
                              where s.Kind == SharedPlaceKind.CheckIn && p.AuthorId == s.UserId && friends.Contains(s.UserId)
                                  && s.Latitude != null && s.Longitude != null
                                  && (p.Visibility == PostVisibility.Friends ||
                                      (p.Visibility == PostVisibility.Custom && db.Set<PostAudience>().Any(a => a.PostId == p.Id && a.ViewerUserId == me)))
                              orderby s.CreatedAt descending, s.Id descending
                              select s).Take(FriendMapMax).ToListAsync(ct);
        // Cùng thời điểm thì xếp theo Id, đúng cách SQL Server so uniqueidentifier → chỗ cắt ở trần không đổi giữa các lần tải
        var all = room.Concat(checkIns).OrderByDescending(s => s.CreatedAt).ThenByDescending(s => new SqlGuid(s.Id)).Take(FriendMapMax).ToList();
        var users = await lookup.UsersAsync(all.Select(s => s.UserId), ct);
        return all.Select(s => new FriendMapItemDto(s.Id, s.Kind, users[s.UserId], s.Name, s.Address, s.Latitude!.Value, s.Longitude!.Value,
            s.Precision, s.MeetAt, s.CreatedAt, s.ConversationId, s.PostId)).ToList();
    }

    // ───────────────────────────── Điểm hẹn

    public async Task<SharedPlaceDto> UpdateMeetingAsync(Guid me, Guid id, UpdateMeetingRequest req, CancellationToken ct)
    {
        var share = await LoadVisibleAsync(me, id, tracking: true, ct);
        if (share.Kind != SharedPlaceKind.Meeting) throw Conflict("Chỉ sửa được điểm hẹn");
        await EnsureCanManageAsync(me, share, ct);
        if (req.Name is not null) share.Name = CheckName(req.Name, "name");
        if (req.Address is not null) share.Address = CheckText(req.Address, AddressMax, 300, "address", "Địa chỉ");
        if (req.Note is not null) share.Note = CheckText(req.Note, NoteMax, int.MaxValue, "note", "Ghi chú");
        if (req.Precision is { } p)
        {
            if (!Enum.IsDefined(p)) throw AppException.Validation(new { precision = "Mức chính xác không hợp lệ" });
            share.Precision = p;
        }
        if (req.ClearCoordinates) (share.Latitude, share.Longitude) = ((double?)null, (double?)null);
        else if (req.Latitude is not null || req.Longitude is not null)
            (share.Latitude, share.Longitude) = Coord(req.Latitude, req.Longitude, share.Precision, required: true, "latitude");
        else if (req.Precision is not null && share.Latitude is not null)
            (share.Latitude, share.Longitude) = Coord(share.Latitude, share.Longitude, share.Precision, required: true, "latitude");
        if (req.MeetAt is { } at) share.MeetAt = CheckMeetAt(at, Now);
        if (db.ChangeTracker.HasChanges()) await db.SaveChangesAsync(ct);
        return await BroadcastUpdatedAsync(me, share, ct);
    }

    public async Task<SharedPlaceDto> RsvpAsync(Guid me, Guid id, RsvpStatus? status, CancellationToken ct)
    {
        if (status is { } st && !Enum.IsDefined(st)) throw AppException.Validation(new { status = "Trả lời không hợp lệ" });
        var share = await LoadVisibleAsync(me, id, tracking: false, ct);
        if (share.Kind != SharedPlaceKind.Meeting) throw Conflict("Chỉ trả lời được điểm hẹn");
        for (var attempt = 0; ; attempt++)
        {
            var row = await db.Set<SharedPlaceRsvp>().FirstOrDefaultAsync(r => r.SharedPlaceId == id && r.ResponderUserId == me, ct);
            if (status is null) { if (row is not null) db.Set<SharedPlaceRsvp>().Remove(row); }
            else if (row is null) db.Set<SharedPlaceRsvp>().Add(new SharedPlaceRsvp { Id = Guid.CreateVersion7(), SharedPlaceId = id, ResponderUserId = me, Status = status.Value });
            else row.Status = status.Value;
            try
            {
                if (db.ChangeTracker.HasChanges()) await db.SaveChangesAsync(ct);
                break;
            }
            catch (DbUpdateException) when (attempt == 0)
            {
                db.ChangeTracker.Clear(); // hai máy của mình cùng trả lời lần đầu → đọc lại và sửa dòng đã có
            }
        }
        return await BroadcastUpdatedAsync(me, share, ct);
    }

    // ───────────────────────────── Bình chọn

    /// <summary>Bầu / đổi / rút phiếu. Mỗi thành viên một phiếu; bình chọn đã đóng → 409.</summary>
    public async Task<SharedPlaceDto> CastVoteAsync(Guid me, Guid id, Guid? optionId, CancellationToken ct)
    {
        var share = await LoadVisibleAsync(me, id, tracking: false, ct);
        if (share.Kind != SharedPlaceKind.Vote) throw Conflict("Không phải bình chọn");
        if (share.ClosedAt is not null) throw Conflict("Bình chọn đã đóng");
        if (optionId is { } oid && !await db.Set<SharedPlaceOption>().AnyAsync(o => o.Id == oid && o.SharedPlaceId == id, ct))
            throw AppException.Validation(new { optionId = "Lựa chọn không thuộc bình chọn này" });
        for (var attempt = 0; ; attempt++)
        {
            var row = await db.Set<SharedPlaceVote>().FirstOrDefaultAsync(v => v.SharedPlaceId == id && v.VoterUserId == me, ct);
            if (optionId is null) { if (row is not null) db.Set<SharedPlaceVote>().Remove(row); }
            else if (row is null) db.Set<SharedPlaceVote>().Add(new SharedPlaceVote { Id = Guid.CreateVersion7(), SharedPlaceId = id, OptionId = optionId.Value, VoterUserId = me });
            else row.OptionId = optionId.Value;
            try
            {
                if (db.ChangeTracker.HasChanges()) await db.SaveChangesAsync(ct);
                break;
            }
            catch (DbUpdateException) when (attempt == 0)
            {
                db.ChangeTracker.Clear(); // hai máy của mình bầu cùng lúc: chỉ số duy nhất giữ đúng một phiếu → đổi phiếu đã có
            }
        }
        return await BroadcastUpdatedAsync(me, share, ct);
    }

    public async Task<SharedPlaceDto> AddVoteOptionAsync(Guid me, Guid id, PlaceInput req, CancellationToken ct)
    {
        var option = ValidateOption(req, "name");
        var share = await LoadVisibleAsync(me, id, tracking: false, ct);
        if (share.Kind != SharedPlaceKind.Vote) throw Conflict("Không phải bình chọn");
        if (share.ClosedAt is not null) throw Conflict("Bình chọn đã đóng");
        var count = await db.Set<SharedPlaceOption>().CountAsync(o => o.SharedPlaceId == id, ct);
        if (count >= OptionsMax)
            throw new LimitException(ErrorCodes.TooManyItems, $"Bình chọn tối đa {OptionsMax} địa điểm", 422, "options", OptionsMax, "items", retryable: false);
        db.Set<SharedPlaceOption>().Add(new SharedPlaceOption
        {
            Id = Guid.CreateVersion7(), SharedPlaceId = id, ProposedByUserId = me, Name = option.Name, Address = option.Address,
            Latitude = option.Lat, Longitude = option.Lng, Precision = option.Precision, SortOrder = count,
        });
        await db.SaveChangesAsync(ct);
        return await BroadcastUpdatedAsync(me, share, ct);
    }

    public async Task<SharedPlaceDto> CloseVoteAsync(Guid me, Guid id, CancellationToken ct)
    {
        var share = await LoadVisibleAsync(me, id, tracking: true, ct);
        if (share.Kind != SharedPlaceKind.Vote) throw Conflict("Không phải bình chọn");
        await EnsureCanManageAsync(me, share, ct);
        if (share.ClosedAt is null)
        {
            share.ClosedAt = Now;
            await db.SaveChangesAsync(ct);
        }
        return await BroadcastUpdatedAsync(me, share, ct);
    }

    // ───────────────────────────── Thu hồi / xoá

    /// <summary>
    /// Thu hồi: người tạo (luôn được, kể cả đã rời nhóm) hoặc trưởng nhóm / quản trị viên của nhóm (vai trò đọc lúc thao tác).
    /// Người nhận mất ngay: API trả 404, tin mang địa điểm bị thu hồi, sự kiện <c>SharedPlaceRemoved</c>.
    /// </summary>
    public async Task RevokeAsync(Guid me, Guid id, CancellationToken ct)
    {
        var share = await db.Set<SharedPlace>().FirstOrDefaultAsync(s => s.Id == id, ct) ?? throw AppException.NotFound("Địa điểm không còn được chia sẻ");
        if (share.UserId != me)
        {
            if (!await CanSeeAsync(me, share, ct)) throw AppException.NotFound("Địa điểm không còn được chia sẻ");
            if (share.Kind == SharedPlaceKind.CheckIn) throw AppException.Forbidden("Chỉ tác giả mới gỡ được check-in");
            await EnsureCanManageAsync(me, share, ct);
        }
        await RevokeCoreAsync(share, ct);
    }

    private async Task RevokeCoreAsync(SharedPlace share, CancellationToken ct)
    {
        var now = Now;
        db.Set<SharedPlace>().Remove(share); // xoá mềm (AuditInterceptor)
        Message? msg = null;
        if (share.MessageId is { } mid)
        {
            msg = await db.Set<Message>().FirstOrDefaultAsync(m => m.Id == mid, ct);
            if (msg is not null && msg.RecalledAt is null)
            {
                msg.RecalledAt = now;
                msg.Content = null;
                var reactions = await db.Set<Reaction>().Where(r => r.TargetType == ReactionTarget.Message && r.TargetId == mid).ToListAsync(ct);
                db.Set<Reaction>().RemoveRange(reactions);
            }
        }
        await db.SaveChangesAsync(ct);
        var recipients = await RecipientsAsync(share, ct);
        await SafeChatAsync(recipients, "SharedPlaceRemoved",
            new { id = share.Id, kind = share.Kind, conversationId = share.ConversationId, postId = share.PostId, messageId = share.MessageId }, ct);
        if (msg is not null) await SafeChatAsync(recipients, "MessageUpdated", ChatService.ToDto(msg), ct);
    }

    /// <summary>Tin mang địa điểm bị thu hồi qua đường thu hồi tin thường (ChatService) → thu hồi luôn địa điểm (không còn đọc lại được).</summary>
    internal static async Task<List<SharedPlace>> RevokeForMessageAsync(IAppDbContext db, Guid messageId, CancellationToken ct)
    {
        var rows = await db.Set<SharedPlace>().Where(s => s.MessageId == messageId).ToListAsync(ct);
        db.Set<SharedPlace>().RemoveRange(rows);
        return rows;
    }

    // ───────────────────────────── Quyền

    private async Task<SharedPlace> LoadVisibleAsync(Guid me, Guid id, bool tracking, CancellationToken ct)
    {
        var q = db.Set<SharedPlace>().Where(s => s.Id == id);
        var share = await (tracking ? q : q.AsNoTracking()).FirstOrDefaultAsync(ct) ?? throw AppException.NotFound("Địa điểm không còn được chia sẻ");
        if (share.ConversationId is { } c && !await IsMemberAsync(me, c, ct)) throw AppException.Forbidden("Bạn không thuộc cuộc trò chuyện này");
        if (!await CanSeeAsync(me, share, ct)) throw AppException.NotFound("Địa điểm không còn được chia sẻ");
        return share;
    }

    /// <summary>Quyền xem một địa điểm tại THỜI ĐIỂM gọi (đọc lại thành viên / chặn / quyền xem bài từ CSDL).</summary>
    private async Task<bool> CanSeeAsync(Guid me, SharedPlace share, CancellationToken ct)
    {
        if (share.ConversationId is { } c)
        {
            if (!await IsMemberAsync(me, c, ct)) return false;
            return share.UserId == me || !await lookup.IsBlockedEitherWayAsync(me, share.UserId, ct);
        }
        if (share.PostId is { } pid)
        {
            var post = await db.Set<Post>().AsNoTracking().FirstOrDefaultAsync(p => p.Id == pid, ct);
            return post is not null && await PostAccess.CanViewAsync(db, lookup, me, post, ct);
        }
        return share.UserId == me;
    }

    private async Task EnsureCanManageAsync(Guid me, SharedPlace share, CancellationToken ct)
    {
        if (share.UserId == me) return;
        if (share.ConversationId is { } c)
        {
            var isGroup = await db.Set<Conversation>().AnyAsync(x => x.Id == c && x.Type == ConversationType.Group, ct);
            var role = await db.Set<ConversationMember>().Where(m => m.ConversationId == c && m.MemberUserId == me).Select(m => (MemberRole?)m.Role).FirstOrDefaultAsync(ct);
            if (isGroup && role is MemberRole.Owner or MemberRole.Admin) return;
        }
        throw AppException.Forbidden("Chỉ người tạo hoặc trưởng nhóm / quản trị viên mới làm được thao tác này");
    }

    private Task<bool> IsMemberAsync(Guid me, Guid conversationId, CancellationToken ct)
        => db.Set<ConversationMember>().AnyAsync(m => m.ConversationId == conversationId && m.MemberUserId == me, ct);

    private async Task EnsureMemberAsync(Guid me, Guid conversationId, CancellationToken ct)
    {
        if (!await IsMemberAsync(me, conversationId, ct)) throw AppException.Forbidden("Bạn không thuộc cuộc trò chuyện này");
    }

    /// <summary>Phòng 1-1 có chặn (bất kỳ chiều) → không gửi được (cùng quy tắc gửi tin).</summary>
    private async Task EnsureNotBlockedDirectAsync(Guid me, Guid conversationId, CancellationToken ct)
    {
        var isDirect = await db.Set<Conversation>().AnyAsync(c => c.Id == conversationId && c.Type == ConversationType.Direct, ct);
        if (!isDirect) return;
        var others = await db.Set<ConversationMember>().Where(m => m.ConversationId == conversationId && m.MemberUserId != me).Select(m => m.MemberUserId).ToListAsync(ct);
        foreach (var o in others)
            if (await lookup.IsBlockedEitherWayAsync(me, o, ct)) throw AppException.Forbidden("Không thể chia sẻ với người này");
    }

    /// <summary>Thành viên hiện tại của phòng trừ người có chặn (bất kỳ chiều) với chủ địa điểm.</summary>
    private async Task<List<Guid>> RoomRecipientsAsync(Guid conversationId, Guid ownerId, CancellationToken ct)
    {
        var members = await db.Set<ConversationMember>().AsNoTracking().Where(m => m.ConversationId == conversationId).Select(m => m.MemberUserId).ToListAsync(ct);
        var blocked = (await lookup.BlockedIdsAsync(ownerId, ct)).ToHashSet();
        return members.Where(u => !blocked.Contains(u)).ToList();
    }

    /// <summary>Người được nhận sự kiện của một địa điểm (tính lại từ CSDL lúc phát).</summary>
    private async Task<List<Guid>> RecipientsAsync(SharedPlace share, CancellationToken ct)
    {
        if (share.ConversationId is { } c) return await RoomRecipientsAsync(c, share.UserId, ct);
        if (share.PostId is { } pid)
        {
            var post = await db.Set<Post>().IgnoreQueryFilters().AsNoTracking().FirstOrDefaultAsync(p => p.Id == pid, ct);
            if (post is null) return [share.UserId];
            return [.. (await PostAccess.ViewersAsync(db, lookup, post, ct)).Append(post.AuthorId).Distinct()];
        }
        return [share.UserId];
    }

    private async Task<SharedPlaceDto> BroadcastUpdatedAsync(Guid me, SharedPlace share, CancellationToken ct)
    {
        var recipients = await RecipientsAsync(share, ct);
        var viewers = recipients.Append(me).Distinct().ToList();
        var dtos = await BuildAsync(db, [share], viewers, ct);
        foreach (var uid in recipients)
            await SafeChatAsync([uid], "SharedPlaceUpdated", dtos[(uid, share.Id)], ct);
        return dtos[(me, share.Id)];
    }

    private async Task SafeChatAsync(IReadOnlyCollection<Guid> userIds, string method, object payload, CancellationToken ct)
    {
        if (userIds.Count == 0) return;
        try
        {
            await realtime.ToUsersChatAsync(userIds, method, payload, ct);
        }
        catch
        {
            // Lỗi SignalR không làm thất bại thao tác đã commit; client tải lại qua API (kiểm quyền) khi kết nối lại.
        }
    }

    // ───────────────────────────── Dựng DTO theo người xem

    /// <summary>
    /// DTO cho từng (người xem, địa điểm) — số truy vấn cố định. Phiếu / trả lời chỉ tính thành viên HIỆN TẠI (người rời nhóm không còn
    /// được tính); danh sách trả lời bỏ người có chặn với người xem; quyền quản lý theo vai trò hiện tại.
    /// </summary>
    internal static async Task<Dictionary<(Guid Viewer, Guid Share), SharedPlaceDto>> BuildAsync(
        IAppDbContext db, IReadOnlyList<SharedPlace> shares, IReadOnlyCollection<Guid> viewers, CancellationToken ct)
    {
        var result = new Dictionary<(Guid, Guid), SharedPlaceDto>();
        if (shares.Count == 0 || viewers.Count == 0) return result;
        var voteIds = shares.Where(s => s.Kind == SharedPlaceKind.Vote).Select(s => s.Id).ToList();
        var meetIds = shares.Where(s => s.Kind == SharedPlaceKind.Meeting).Select(s => s.Id).ToList();
        var convIds = shares.Where(s => s.ConversationId != null).Select(s => s.ConversationId!.Value).Distinct().ToList();

        var options = voteIds.Count == 0 ? [] : await db.Set<SharedPlaceOption>().AsNoTracking()
            .Where(o => voteIds.Contains(o.SharedPlaceId)).OrderBy(o => o.SortOrder).ThenBy(o => o.CreatedAt).ToListAsync(ct);
        var votes = voteIds.Count == 0 ? [] : await db.Set<SharedPlaceVote>().AsNoTracking()
            .Where(v => voteIds.Contains(v.SharedPlaceId)).Select(v => new { v.SharedPlaceId, v.OptionId, v.VoterUserId }).ToListAsync(ct);
        var rsvps = meetIds.Count == 0 ? [] : await db.Set<SharedPlaceRsvp>().AsNoTracking()
            .Where(r => meetIds.Contains(r.SharedPlaceId)).OrderBy(r => r.CreatedAt).Select(r => new { r.SharedPlaceId, r.ResponderUserId, r.Status }).ToListAsync(ct);
        var members = convIds.Count == 0 ? [] : await db.Set<ConversationMember>().AsNoTracking()
            .Where(m => convIds.Contains(m.ConversationId)).Select(m => new { m.ConversationId, m.MemberUserId, m.Role }).ToListAsync(ct);
        var groups = convIds.Count == 0 ? [] : (await db.Set<Conversation>().AsNoTracking()
            .Where(c => convIds.Contains(c.Id) && c.Type == ConversationType.Group).Select(c => c.Id).ToListAsync(ct)).ToHashSet();
        var viewerList = viewers.ToList();
        var blockedRows = rsvps.Count == 0 ? [] : await db.Set<Friendship>().AsNoTracking()
            .Where(f => f.Status == FriendshipStatus.Blocked && (viewerList.Contains(f.RequesterId) || viewerList.Contains(f.AddresseeId)))
            .Select(f => new { f.RequesterId, f.AddresseeId }).ToListAsync(ct);
        var blocked = blockedRows.SelectMany(b => new[] { (b.RequesterId, b.AddresseeId), (b.AddresseeId, b.RequesterId) }).ToHashSet();
        var roleOf = members.ToDictionary(m => (m.ConversationId, m.MemberUserId), m => m.Role);
        var memberSets = members.GroupBy(m => m.ConversationId).ToDictionary(g => g.Key, g => g.Select(m => m.MemberUserId).ToHashSet());

        foreach (var s in shares)
        {
            var room = s.ConversationId is { } c ? memberSets.GetValueOrDefault(c) ?? [] : null;
            bool Counts(Guid u) => room is null || room.Contains(u);
            var opts = options.Where(o => o.SharedPlaceId == s.Id).ToList();
            var optIds = opts.Select(o => o.Id).ToHashSet();
            var sv = votes.Where(v => v.SharedPlaceId == s.Id && optIds.Contains(v.OptionId) && Counts(v.VoterUserId)).ToList();
            var optionDtos = s.Kind == SharedPlaceKind.Vote
                ? opts.Select(o => new SharedPlaceOptionDto(o.Id, o.Name, o.Address, o.Latitude, o.Longitude, o.Precision, sv.Count(v => v.OptionId == o.Id))).ToList()
                : null;
            var sr = rsvps.Where(r => r.SharedPlaceId == s.Id && Counts(r.ResponderUserId)).ToList();
            foreach (var viewer in viewers)
            {
                var canManage = s.UserId == viewer || (s.ConversationId is { } cid && groups.Contains(cid)
                    && roleOf.GetValueOrDefault((cid, viewer)) is MemberRole.Owner or MemberRole.Admin);
                result[(viewer, s.Id)] = new SharedPlaceDto(
                    s.Id, s.Kind, s.UserId, s.ConversationId, s.PostId, s.MessageId, s.Name, s.Address, s.Latitude, s.Longitude, s.Precision, s.Note,
                    s.MeetAt, s.ClosedAt, s.CreatedAt, s.UpdatedAt, canManage,
                    optionDtos, s.Kind == SharedPlaceKind.Vote ? sv.FirstOrDefault(v => v.VoterUserId == viewer)?.OptionId : null, sv.Count,
                    s.Kind == SharedPlaceKind.Meeting
                        ? sr.Where(r => r.ResponderUserId == viewer || !blocked.Contains((viewer, r.ResponderUserId))).Select(r => new SharedPlaceRsvpDto(r.ResponderUserId, r.Status)).ToList()
                        : null,
                    s.Kind == SharedPlaceKind.Meeting ? sr.FirstOrDefault(r => r.ResponderUserId == viewer)?.Status : null);
            }
        }
        return result;
    }

    /// <summary>Địa điểm của các tin địa điểm (người gọi đã kiểm thành viên + lọc tin người chặn). Đã thu hồi → không có trong kết quả.</summary>
    internal static async Task<Dictionary<Guid, SharedPlaceDto>> ForMessagesAsync(IAppDbContext db, Guid me, List<Guid> messageIds, CancellationToken ct)
    {
        if (messageIds.Count == 0) return [];
        var rows = await db.Set<SharedPlace>().AsNoTracking().Where(s => s.MessageId != null && messageIds.Contains(s.MessageId.Value)).ToListAsync(ct);
        var dtos = await BuildAsync(db, rows, [me], ct);
        return rows.ToDictionary(r => r.MessageId!.Value, r => dtos[(me, r.Id)]);
    }

    /// <summary>Check-in của các bài (người gọi đã lọc bài theo quyền xem). Không có phần riêng theo người xem.</summary>
    internal static async Task<Dictionary<Guid, SharedPlaceDto>> CheckInsForPostsAsync(IAppDbContext db, List<Guid> postIds, CancellationToken ct)
    {
        if (postIds.Count == 0) return [];
        var rows = await db.Set<SharedPlace>().AsNoTracking()
            .Where(s => s.Kind == SharedPlaceKind.CheckIn && s.PostId != null && postIds.Contains(s.PostId.Value)).ToListAsync(ct);
        return rows.GroupBy(r => r.PostId!.Value).ToDictionary(g => g.Key, g =>
        {
            var s = g.OrderByDescending(x => x.UpdatedAt).First();
            return new SharedPlaceDto(s.Id, s.Kind, s.UserId, null, s.PostId, null, s.Name, s.Address, s.Latitude, s.Longitude, s.Precision, s.Note,
                null, null, s.CreatedAt, s.UpdatedAt);
        });
    }

    private static MessageDto ToMessageDto(Message m, SharedPlaceDto? place)
        => m.RecalledAt is not null ? ChatService.ToDto(m) : ChatService.ToDto(m) with { SharedPlace = place, Reactions = [] };

    // ───────────────────────────── Kiểm tra đầu vào

    internal sealed record ValidOption(string Name, string? Address, double? Lat, double? Lng, PlacePrecision Precision);

    internal sealed record ValidInput(string Name, string? Address, double? Lat, double? Lng, PlacePrecision Precision, string? Note, DateTimeOffset? MeetAt, List<ValidOption> Options)
    {
        public SharedPlace ToEntity(Guid id, Guid owner, SharedPlaceKind kind) => new()
        {
            Id = id, UserId = owner, Kind = kind, Name = Name, Address = Address, Latitude = Lat, Longitude = Lng, Precision = Precision, Note = Note, MeetAt = MeetAt,
        };
    }

    internal static ValidInput Validate(SharedPlaceKind kind, SharePlaceRequest req, DateTimeOffset now)
    {
        var name = CheckName(req.Name, "name");
        var address = CheckText(req.Address, AddressMax, 300, "address", "Địa chỉ");
        var note = CheckText(req.Note, NoteMax, int.MaxValue, "note", "Ghi chú");
        if (!Enum.IsDefined(req.Precision)) throw AppException.Validation(new { precision = "Mức chính xác không hợp lệ" });
        var coordRequired = kind is SharedPlaceKind.Pin or SharedPlaceKind.CheckIn;
        var (lat, lng) = kind == SharedPlaceKind.Vote ? ((double?)null, (double?)null) : Coord(req.Latitude, req.Longitude, req.Precision, coordRequired, "latitude");
        DateTimeOffset? meetAt = null;
        if (kind == SharedPlaceKind.Meeting)
            meetAt = CheckMeetAt(req.MeetAt ?? throw AppException.Validation(new { meetAt = "Chọn thời gian hẹn" }), now);
        var options = new List<ValidOption>();
        if (kind == SharedPlaceKind.Vote)
        {
            ContentRules.MaxItems(req.Options, OptionsMax, "options", "Bình chọn");
            if (req.Options is null || req.Options.Count < OptionsMin)
                throw AppException.Validation(new { options = $"Cần ít nhất {OptionsMin} địa điểm để bình chọn" });
            for (var i = 0; i < req.Options.Count; i++) options.Add(ValidateOption(req.Options[i], $"options[{i}]"));
        }
        return new ValidInput(name, address, lat, lng, req.Precision, note, meetAt, options);
    }

    private static ValidOption ValidateOption(PlaceInput? o, string field)
    {
        if (o is null) throw AppException.Validation(new Dictionary<string, string> { [field] = "Thiếu địa điểm" });
        if (!Enum.IsDefined(o.Precision)) throw AppException.Validation(new Dictionary<string, string> { [field] = "Mức chính xác không hợp lệ" });
        var (lat, lng) = Coord(o.Latitude, o.Longitude, o.Precision, required: false, field);
        return new ValidOption(CheckName(o.Name, field), CheckText(o.Address, AddressMax, 300, field, "Địa chỉ"), lat, lng, o.Precision);
    }

    private static string CheckName(string? raw, string field)
    {
        var name = raw?.Trim() ?? "";
        if (name.Length == 0) throw AppException.Validation(new Dictionary<string, string> { [field] = "Nhập tên địa điểm" });
        ContentRules.MaxChars(name, NameMax, field, "Tên địa điểm");
        ContentRules.MaxColumn(name, 150, field, "Tên địa điểm");
        return name;
    }

    private static string? CheckText(string? raw, int maxChars, int column, string field, string label)
    {
        var s = raw?.Trim();
        if (string.IsNullOrEmpty(s)) return null;
        ContentRules.MaxChars(s, maxChars, field, label);
        ContentRules.MaxColumn(s, column, field, label);
        return s;
    }

    private static DateTimeOffset CheckMeetAt(DateTimeOffset at, DateTimeOffset now)
    {
        if (at < now.AddDays(-1) || at > now.AddDays(366))
            throw AppException.Validation(new { meetAt = "Thời gian hẹn phải trong khoảng hôm qua đến 1 năm tới" });
        return at.ToUniversalTime();
    }

    /// <summary>
    /// Toạ độ hợp lệ (không thiếu một trục, không NaN / ngoài phạm vi / (0,0)) rồi LÀM TRÒN tại máy chủ theo mức chính xác: chính xác 5 chữ số
    /// (~1 m), gần đúng 2 chữ số (~1 km) — client gửi số chi tiết hơn cũng không được lưu.
    /// </summary>
    internal static (double? Lat, double? Lng) Coord(double? lat, double? lng, PlacePrecision precision, bool required, string field)
    {
        if (lat is null && lng is null)
        {
            if (required) throw AppException.Validation(new Dictionary<string, string> { [field] = "Chọn vị trí trên bản đồ" });
            return (null, null);
        }
        if (lat is not { } a || lng is not { } b || double.IsNaN(a) || double.IsNaN(b) || double.IsInfinity(a) || double.IsInfinity(b)
            || a < -90 || a > 90 || b < -180 || b > 180 || (a == 0 && b == 0))
            throw AppException.Validation(new Dictionary<string, string> { [field] = "Toạ độ không hợp lệ" });
        var digits = precision == PlacePrecision.Approximate ? 2 : 5;
        return (Math.Round(a, digits, MidpointRounding.AwayFromZero), Math.Round(b, digits, MidpointRounding.AwayFromZero));
    }

    private static AppException Conflict(string message) => new(ErrorCodes.Conflict, message, 409);
}
